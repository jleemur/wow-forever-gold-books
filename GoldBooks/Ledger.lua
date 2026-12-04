local addonName, ns = ...

-- The ledger window (/gb or the minimap icon):
--   Auctions  every purchase and sale, with search, filters and a price chart
--   Net Worth net worth per day, plus what the auction house made and cost

-- The logo's coin, cropped to fill round icons (portrait, minimap button).
local ICON = "Interface\\AddOns\\GoldBooks\\Media\\Coin"
local KIND_LABELS = ns.KIND_LABELS
local KINDS = { "buy", "sell" }
-- Whole days, counting today.
local PERIODS = {
	{ key = "today", label = "Today", days = 1 },
	{ key = "week", label = "Last 7 Days", days = 7 },
	{ key = "month", label = "Last 30 Days", days = 30 },
	{ key = "all", label = "All Time" },
}

-- Midnight starting the period's first day, or 0 for All Time.
local function GetPeriodStart(key)
	local period = FindValueInTableIf(PERIODS, function(candidate)
		return candidate.key == key
	end)
	if not period or not period.days then
		return 0
	end
	return ns.GetDayStart(GetServerTime(), 1 - period.days)
end

-- Trades -------------------------------------------------------------------------

local GetAmount = ns.GetTradeAmount

-- Plus for a sale, minus for a purchase.
local function GetChange(transaction)
	local amount = GetAmount(transaction)
	return transaction.kind == "sell" and amount or -amount
end

-- Returns bought, boughtQuantity, sold, soldQuantity.
local function SumTrades(transactions)
	local bought, boughtQuantity, sold, soldQuantity = 0, 0, 0, 0
	for _, transaction in ipairs(transactions) do
		if transaction.kind == "sell" then
			sold = sold + GetAmount(transaction)
			soldQuantity = soldQuantity + transaction.quantity
		else
			bought = bought + GetAmount(transaction)
			boughtQuantity = boughtQuantity + transaction.quantity
		end
	end
	return bought, boughtQuantity, sold, soldQuantity
end

-- Trades since `since` that keep() accepts, newest first.
local function GetTrades(since, keep)
	local entries = {}
	local transactions = GoldBooksDB.transactions
	for index = #transactions, 1, -1 do
		local transaction = transactions[index]
		if transaction.time < since then
			break -- rows are in time order
		end
		if keep(transaction) then
			entries[#entries + 1] = transaction
		end
	end
	return entries
end

local function GetItemName(transaction)
	local item = transaction.item or ""
	return item:match("%[(.-)%]") or item
end

-- Lowercased item names for search and sort, cached per item.
local searchNames = {}
local function GetSearchName(transaction)
	local item = transaction.item or ""
	local name = searchNames[item]
	if not name then
		name = GetItemName(transaction):lower()
		searchNames[item] = name
	end
	return name
end

local FormatChange = ns.FormatChange

-- Window ---------------------------------------------------------------------------

local frame = CreateFrame("Frame", "GoldBooksLedgerFrame", UIParent, "ButtonFrameTemplate")
frame:SetSize(940, 560)
frame:SetPoint("CENTER")
frame:SetTitle("Gold Books")
frame:SetPortraitTextureRaw(ICON)
frame:SetToplevel(true)
frame:SetClampedToScreen(true)
frame:SetMovable(true)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
frame:SetScript("OnDragStart", frame.StartMoving)
frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
frame:Hide()
tinsert(UISpecialFrames, frame:GetName()) -- Escape closes it

local Refresh -- defined below

-- Space between inset boxes and the window's edges.
local BOX_GAP = 6

-- One view per tab, covering the window.
local function CreateView()
	local view = CreateFrame("Frame", nil, frame.Inset) -- drawn over the inset
	view:SetAllPoints(frame)
	view:Hide()
	return view
end

-- Filters ============================================================================
-- The character and period every tab shows: GoldBooksDB.ledger.character (a key, or
-- nil for all) and GoldBooksDB.ledger.period. Menus are set up at login (end of file).

local ALL_CHARACTERS = "All Characters"

local characterDropdown = CreateFrame("DropdownButton", nil, frame, "WowStyle1DropdownTemplate")
characterDropdown:SetWidth(180)
characterDropdown:SetPoint("TOPLEFT", 76, -33)

local periodDropdown = CreateFrame("DropdownButton", nil, frame, "WowStyle1DropdownTemplate")
periodDropdown:SetWidth(140)
periodDropdown:SetPoint("LEFT", characterDropdown, "RIGHT", 12, 0)

-- The current ruleset and faction's characters with gold or auctions, richest first.
local function GetGroupCharacters()
	local label = ns.GetCurrentGroupLabel()
	local _, groups = ns.GetCharacterGroups(function(character, rows)
		return (character.money ~= nil or rows > 0) and ns.GetGroupLabel(character) == label
	end)
	return groups[label] or {}
end

-- The chosen character among these, or nil for all.
local function GetChosenCharacter(characters)
	return FindValueInTableIf(characters, function(character)
		return character.key == GoldBooksDB.ledger.character
	end)
end

local function GenerateCharacterMenu(_, rootDescription)
	local characters = GetGroupCharacters()
	local chosen = GetChosenCharacter(characters)
	local function IsSelected(key)
		return (chosen and chosen.key or false) == key
	end
	local function SetSelected(key)
		GoldBooksDB.ledger.character = key or nil
		Refresh()
	end
	rootDescription:CreateTitle(ns.GetCurrentGroupLabel())
	rootDescription:CreateRadio(ALL_CHARACTERS, IsSelected, SetSelected, false)
	for _, character in ipairs(characters) do
		rootDescription:CreateRadio(ns.FormatCharacterName(character), IsSelected, SetSelected, character.key)
	end
end

local function GeneratePeriodMenu(_, rootDescription)
	local function IsSelected(key)
		return GoldBooksDB.ledger.period == key
	end
	local function SetSelected(key)
		GoldBooksDB.ledger.period = key
		Refresh()
	end
	for _, period in ipairs(PERIODS) do
		rootDescription:CreateRadio(period.label, IsSelected, SetSelected, period.key)
	end
end

-- Auctions ===========================================================================

local auctionsView = CreateView()
local search -- the item search box, below
-- The clicked item's name, lowercased, while the search box still shows it.
local selectedItem

-- List ---------------------------------------------------------------------------

local function GetLink(transaction)
	-- Some sales only have the item's name.
	return transaction.item and transaction.item:find("|H") and transaction.item or nil
end

local GetEach = ns.GetTradeEach

local function GetCharacter(transaction)
	return GoldBooksDB.characters[transaction.character]
end

-- Fills the inset, or sits above the price chart.
local listPanel = CreateFrame("Frame", nil, auctionsView, "InsetFrameTemplate")

local ledgerTable = ns.CreateLedgerTable(listPanel, {
	sortKey = "date",
	descending = true,
	columns = {
		{ key = "date", label = "Date", width = 70,
			text = function(t) return ns.FormatDay(t.time) end,
			value = function(t) return t.time end },
		{ key = "character", label = "Character", width = 140, alphabetical = true,
			text = function(t)
				local character = GetCharacter(t)
				return character and ns.FormatCharacterName(character) or UNKNOWN
			end,
			value = function(t)
				local character = GetCharacter(t)
				return character and character.name:lower() or ""
			end },
		{ key = "item", label = "Item", icon = true, alphabetical = true,
			text = function(t) return t.item or UNKNOWN, t.itemID end,
			value = GetSearchName },
		{ key = "kind", label = "Kind", width = 60, alphabetical = true,
			text = function(t) return KIND_LABELS[t.kind] end,
			value = function(t) return KIND_LABELS[t.kind] end },
		{ key = "quantity", label = "Qty", width = 60, justify = "RIGHT",
			text = function(t) return AbbreviateNumbers(t.quantity) end,
			value = function(t) return t.quantity end },
		{ key = "each", label = "Each", width = 120, money = true,
			text = function(t) return Round(GetEach(t)) end,
			value = GetEach },
		{ key = "total", label = "Total", width = 140, money = true, signed = true,
			text = GetChange,
			value = GetChange },
	},
	SetTooltip = function(tooltip, t)
		local link = GetLink(t)
		if link then
			tooltip:SetHyperlink(link)
		else
			GameTooltip_SetTitle(tooltip, GetItemName(t))
		end
	end,
	GetColor = function(t)
		return ns.KIND_COLORS[t.kind]
	end,
	-- Search for exactly the clicked item.
	OnClick = function(t)
		local name = GetItemName(t)
		selectedItem = name:lower()
		search:SetText(name)
	end,
})

-- Price chart ----------------------------------------------------------------------
-- Shown while an item is selected. Closing it clears the search.

local CHART_HEIGHT = 180

local chart = ns.CreatePriceChart(auctionsView, function()
	search:SetText("")
end)
chart:SetPoint("BOTTOMLEFT", frame.Inset, BOX_GAP, BOX_GAP)
chart:SetPoint("BOTTOMRIGHT", frame.Inset, -BOX_GAP, BOX_GAP)
chart:SetHeight(CHART_HEIGHT)

-- entries are newest first; the chart wants oldest first.
local function UpdateChart(entries)
	local shown = selectedItem ~= nil and #entries > 0
	chart:SetShown(shown)
	listPanel:ClearAllPoints()
	listPanel:SetPoint("TOPLEFT", frame.Inset, BOX_GAP, -BOX_GAP)
	listPanel:SetPoint("TOPRIGHT", frame.Inset, -BOX_GAP, -BOX_GAP)
	if not shown then
		listPanel:SetPoint("BOTTOM", frame.Inset, 0, BOX_GAP)
		return
	end
	listPanel:SetPoint("BOTTOM", chart, "TOP", 0, BOX_GAP)

	local item = { name = GetItemName(entries[1]), itemID = entries[1].itemID, points = {} }
	for index = #entries, 1, -1 do
		local transaction = entries[index]
		item.link = GetLink(transaction) or item.link -- the newest link wins
		item.itemID = item.itemID or transaction.itemID
		item.points[#item.points + 1] = { time = transaction.time, each = GetEach(transaction), kind = transaction.kind, quantity = transaction.quantity }
	end
	chart:SetItem(item)
end

-- Controls -------------------------------------------------------------------------

search = CreateFrame("EditBox", nil, auctionsView, "SearchBoxTemplate")
search:SetSize(200, 20)
search:SetPoint("LEFT", periodDropdown, "RIGHT", 16, 0)
search.Instructions:SetText("Search items")
search:HookScript("OnTextChanged", function()
	Refresh()
end)

local filterDropdown = CreateFrame("DropdownButton", nil, auctionsView, "WowStyle1FilterDropdownTemplate")
filterDropdown:SetPoint("TOPRIGHT", -16, -33)

local function GenerateFilterMenu(_, rootDescription)
	local hidden = GoldBooksDB.ledger.hiddenKinds
	local function IsKindShown(kind)
		return not hidden[kind]
	end
	local function ToggleKind(kind)
		hidden[kind] = not hidden[kind] or nil
		Refresh()
	end
	for _, kind in ipairs(KINDS) do
		rootDescription:CreateCheckbox(KIND_LABELS[kind], IsKindShown, ToggleKind, kind)
	end
end

filterDropdown:SetIsDefaultCallback(function()
	return next(GoldBooksDB.ledger.hiddenKinds) == nil
end)
filterDropdown:SetDefaultCallback(function()
	wipe(GoldBooksDB.ledger.hiddenKinds)
	Refresh()
end)

-- Stats ----------------------------------------------------------------------------
-- Totals for the rows shown. While searching, hovering Bought or Sold shows the
-- quantity and average price.

local stats = CreateFrame("Frame", nil, auctionsView)
stats:SetPoint("BOTTOMLEFT", 12, 4)
stats:SetPoint("BOTTOMRIGHT", -12, 4)
stats:SetHeight(20)

local function AddStat(justify)
	local text = stats:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	text:SetJustifyH(justify)
	return text
end

local function AddTooltipAmount(label, text)
	GameTooltip_AddColoredDoubleLine(GameTooltip, label, text, NORMAL_FONT_COLOR, HIGHLIGHT_FONT_COLOR, false)
end

local function ShowAverage(stat)
	if not stat.showAverage then
		return
	end
	GameTooltip:SetOwner(stat, "ANCHOR_TOP")
	GameTooltip_SetTitle(GameTooltip, KIND_LABELS[stat.kind], ns.KIND_COLORS[stat.kind])
	AddTooltipAmount("Quantity", BreakUpLargeNumbers(stat.quantity))
	AddTooltipAmount("Average", ns.FormatMoney(Round(stat.total / stat.quantity)) .. " each")
	GameTooltip:Show()
end

-- Bought or Sold: a total with its quantity and average price on hover.
local function AddTradeStat(kind, anchor)
	local stat = CreateFrame("Frame", nil, stats)
	stat:SetPoint("LEFT", anchor, "RIGHT", 24, 0)
	stat:SetHeight(20)
	stat.kind = kind
	stat.Text = stat:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	stat.Text:SetPoint("LEFT")
	stat:SetMouseMotionEnabled(true)
	stat:SetScript("OnEnter", ShowAverage)
	stat:SetScript("OnLeave", GameTooltip_Hide)
	return stat
end

stats.Count = AddStat("LEFT")
stats.Count:SetPoint("LEFT")
stats.Bought = AddTradeStat("buy", stats.Count)
stats.Sold = AddTradeStat("sell", stats.Bought)
stats.Net = AddStat("RIGHT")
stats.Net:SetPoint("RIGHT")

local function SetTradeStat(stat, total, quantity, isSearching)
	local change = stat.kind == "buy" and -total or total
	stat.Text:SetText(NORMAL_FONT_COLOR:WrapTextInColorCode(KIND_LABELS[stat.kind]) .. " " .. FormatChange(change))
	stat:SetWidth(stat.Text:GetUnboundedStringWidth())
	stat.total, stat.quantity = total, quantity
	stat.showAverage = isSearching and quantity > 0
	if GameTooltip:GetOwner() == stat then -- hovered while the totals changed
		GameTooltip:Hide()
		ShowAverage(stat)
	end
end

local function UpdateStats(entries, isSearching, countText)
	local bought, boughtQuantity, sold, soldQuantity = SumTrades(entries)
	stats.Count:SetText(countText)
	SetTradeStat(stats.Bought, bought, boughtQuantity, isSearching)
	SetTradeStat(stats.Sold, sold, soldQuantity, isSearching)
	stats.Net:SetText(NORMAL_FONT_COLOR:WrapTextInColorCode("Net") .. " " .. FormatChange(sold - bought))
end

-- Rows of the wanted character keys passing every filter, newest first. A clicked
-- item matches exactly, typed text matches any part of a name.
local function GetShownTransactions(searchText, wanted, since)
	local exact = searchText == selectedItem
	local hiddenKinds = GoldBooksDB.ledger.hiddenKinds
	return GetTrades(since, function(transaction)
		local name = GetSearchName(transaction)
		return not hiddenKinds[transaction.kind]
			and wanted[transaction.character]
			and (searchText == "" or (exact and name == searchText)
				or (not exact and name:find(searchText, 1, true)))
	end)
end

local function RefreshAuctions(characters, since)
	local searchText = strtrim(search:GetText()):lower()
	if searchText ~= selectedItem then
		selectedItem = nil -- the search changed
	end
	local wanted = CopyTransformedValuesAsKeys(characters, function(character)
		return character.key
	end)
	local entries = GetShownTransactions(searchText, wanted, since)
	local traded = ContainsIf(characters, function(character)
		return character.rows > 0
	end)
	local emptyMessage = not traded and "Nothing bought or sold yet."
		or "No auctions match the search and filters."
	ledgerTable:SetEntries(entries, emptyMessage)
	UpdateChart(entries)
	local countText = AbbreviateNumbers(#entries) .. (#entries == 1 and " auction" or " auctions")
	UpdateStats(entries, searchText ~= "", countText)
	filterDropdown:ValidateResetState()
end

-- Net Worth ==========================================================================

local trackerView = CreateView()

local SUMMARY_WIDTH = 210

-- Summary --------------------------------------------------------------------------

local summary = CreateFrame("Frame", nil, trackerView, "InsetFrameTemplate")
summary:SetPoint("TOPRIGHT", frame.Inset, -BOX_GAP, -BOX_GAP)
summary:SetPoint("BOTTOMRIGHT", frame.Inset, -BOX_GAP, BOX_GAP)
summary:SetWidth(SUMMARY_WIDTH)

-- y is the offset from the summary's top.
local function AddSummaryHeading(text, y)
	local heading = summary:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	heading:SetPoint("TOP", 0, -y)
	heading:SetText(text)
	local divider = summary:CreateTexture(nil, "ARTWORK")
	divider:SetHeight(1)
	divider:SetPoint("TOPLEFT", 10, -(y + 24))
	divider:SetPoint("TOPRIGHT", -10, -(y + 24))
	divider:SetColorTexture(1, 1, 1, 0.15)
end

local function AddSummaryLine(label, y)
	local line = CreateFrame("Frame", nil, summary)
	line:SetHeight(20)
	line:SetPoint("TOPLEFT", 10, -y)
	line:SetPoint("TOPRIGHT", -10, -y)
	line.Label = line:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	line.Label:SetPoint("LEFT")
	line.Label:SetText(label)
	line.Amount = line:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	line.Amount:SetPoint("RIGHT")
	return line
end

AddSummaryHeading("Net Worth", 12)
summary.Gold = AddSummaryLine("Gold", 44)
summary.Change = AddSummaryLine("Change", 64)
AddSummaryHeading("Auction House", 100)
summary.Bought = AddSummaryLine("Bought", 132)
summary.Sold = AddSummaryLine("Sold", 152)
summary.Deposits = AddSummaryLine("Deposits", 172)
summary.Net = AddSummaryLine("Net", 192)

-- Chart ----------------------------------------------------------------------------

local chartBox = CreateFrame("Frame", nil, trackerView, "InsetFrameTemplate")
chartBox:SetPoint("TOPLEFT", frame.Inset, BOX_GAP, -BOX_GAP)
chartBox:SetPoint("BOTTOMRIGHT", summary, "BOTTOMLEFT", -BOX_GAP, 0)

local trackerChart = ns.CreateLineChart(chartBox, {
	FormatValue = ns.FormatMoney,
	AddTooltipLines = function(tooltip, point)
		GameTooltip_SetTitle(tooltip, ns.FormatDate(point.time) .. " " .. ns.FormatTime(point.time))
		GameTooltip_AddBlankLineToTooltip(tooltip)
		GameTooltip_AddHighlightLine(tooltip, ns.FormatMoney(point.value))
	end,
	-- The stretch's closing balance.
	Merge = function(points)
		return CreateFromMixins(points[#points])
	end,
})
trackerChart:SetPoint("TOPLEFT", 4, -8)
trackerChart:SetPoint("BOTTOMRIGHT", -4, 4)

chartBox.Empty = chartBox:CreateFontString(nil, "ARTWORK", "GameFontDisable")
chartBox.Empty:SetPoint("CENTER")
chartBox.Empty:SetText("No gold recorded in this period.")

-- Refresh --------------------------------------------------------------------------

local function RefreshTracker(characters, since)
	local keys, gold = {}, 0
	for _, character in ipairs(characters) do
		if character.money then -- not deleted
			keys[#keys + 1] = character.key
			gold = gold + character.money
		end
	end

	-- Trades whose gold reached the bags in the period: a sale can be collected up
	-- to ns.MAIL_DAYS after it sold.
	local wanted = CopyValuesAsKeys(keys)
	local trades = GetTrades(since - ns.MAIL_DAYS * SECONDS_PER_DAY, function(transaction)
		return wanted[transaction.character] and ns.GetTradeBagTime(transaction) >= since
	end)

	local points = ns.GetGoldHistory(keys, since)
	for index, point in ipairs(points) do
		point.series, point.color = "gold", NORMAL_FONT_COLOR
		point.marked = index == 1 or point.value ~= points[index - 1].value -- no dot where nothing changed
	end
	trackerChart:SetPoints(points)
	chartBox.Empty:SetShown(#points == 0)

	summary.Gold.Amount:SetText(ns.FormatMoney(gold))
	summary.Change.Amount:SetText(FormatChange(#points > 0 and points[#points].value - points[1].value or 0))
	local bought, _, sold = SumTrades(trades)
	summary.Bought.Amount:SetText(FormatChange(-bought))
	summary.Sold.Amount:SetText(FormatChange(sold))
	local lost = ns.GetDepositsLost(keys, since)
	summary.Deposits.Amount:SetText(FormatChange(-lost))
	summary.Net.Amount:SetText(FormatChange(sold - bought - lost))
end

-- Tabs ===============================================================================

-- The Net Worth tab's saved key is "gold" for older saved data.
local VIEWS = {
	{ key = "auctions", label = "Auctions", view = auctionsView, Refresh = RefreshAuctions },
	{ key = "gold", label = "Net Worth", view = trackerView, Refresh = RefreshTracker },
}

local function GetSelectedView()
	for index, view in ipairs(VIEWS) do
		if view.key == GoldBooksDB.ledger.view then
			return view, index
		end
	end
	return VIEWS[1], 1
end

local function ShowSelectedView()
	local selected, index = GetSelectedView()
	for _, view in ipairs(VIEWS) do
		view.view:SetShown(view == selected)
	end
	PanelTemplates_SetTab(frame, index)
end

frame.Tabs = {}
for index, view in ipairs(VIEWS) do
	local tab = CreateFrame("Button", nil, frame, "PanelTabButtonTemplate")
	tab:SetText(view.label)
	tab:SetScript("OnClick", function()
		PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
		GoldBooksDB.ledger.view = view.key
		ShowSelectedView()
		Refresh()
	end)
	frame.Tabs[index] = tab
end
frame.Tabs[1]:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 12, 2)
PanelTemplates_SetNumTabs(frame, #VIEWS) -- anchors the other tabs

-- Refresh ============================================================================

-- Each tab's Refresh(characters, since) shows the filters' characters from `since` on.
function Refresh()
	if frame:IsShown() then
		local characters = GetGroupCharacters()
		local chosen = GetChosenCharacter(characters)
		characterDropdown:OverrideText(chosen and ns.FormatCharacterName(chosen) or ALL_CHARACTERS)
		GetSelectedView().Refresh(chosen and { chosen } or characters, GetPeriodStart(GoldBooksDB.ledger.period))
	end
end

frame:SetScript("OnShow", function()
	ShowSelectedView()
	periodDropdown:GenerateMenu() -- show the saved period
	Refresh()
end)

-- Redraw once per frame. Gold changes only matter to the Net Worth tab.
local refreshQueued = false
local function QueueRefresh()
	if not refreshQueued then
		refreshQueued = true
		RunNextFrame(function()
			refreshQueued = false
			Refresh()
		end)
	end
end
EventRegistry:RegisterCallback("GoldBooks.DataChanged", QueueRefresh, frame)
EventRegistry:RegisterCallback("GoldBooks.MoneyChanged", function()
	if GetSelectedView().key == "gold" then
		QueueRefresh()
	end
end, frame)

function ns.ToggleLedger()
	frame:SetShown(not frame:IsShown())
end

-- Minimap icon ----------------------------------------------------------------------

local launcher = LibStub("LibDataBroker-1.1"):NewDataObject(addonName, {
	type = "launcher",
	label = "Gold Books",
	icon = ICON,
	OnClick = function(_, button)
		if button == "RightButton" then
			ns.OpenSettings()
		else
			ns.ToggleLedger()
		end
	end,
	OnTooltipShow = function(tooltip)
		GameTooltip_SetTitle(tooltip, "Gold Books")
		GameTooltip_AddHighlightLine(tooltip, "Left-click to open the ledger.")
		GameTooltip_AddHighlightLine(tooltip, "Right-click to open settings.")
	end,
})

-- Saved data (menu choices, minimap position) is ready at login.
local loginFrame = CreateFrame("Frame")
loginFrame:RegisterEvent("PLAYER_LOGIN")
loginFrame:SetScript("OnEvent", function()
	characterDropdown:SetupMenu(GenerateCharacterMenu)
	periodDropdown:SetupMenu(GeneratePeriodMenu)
	filterDropdown:SetupMenu(GenerateFilterMenu)
	chart:SetupAuctionatorMenu()

	local icon = LibStub("LibDBIcon-1.0")
	icon:Register(addonName, launcher, GoldBooksDB.minimap)
	icon:AddButtonToCompartment(addonName)
end)

-- Slash commands --------------------------------------------------------------------

SLASH_GOLDBOOKS1 = "/gb"
SLASH_GOLDBOOKS2 = "/goldbooks"
SlashCmdList.GOLDBOOKS = function(message)
	if strtrim(message):lower() == "settings" then
		ns.OpenSettings()
	else
		ns.ToggleLedger()
	end
end
