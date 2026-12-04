local addonName, ns = ...

-- Saved data (GoldBooksDB):
--   characters[guid]   { name, class, race, level, faction, ruleset, money }
--                      money is nil once deleted; kept while it has auctions
--   maxTransactions    auctions to keep, or false for all
--   bagTooltip         all characters' gold on bag hover (false = off)
--   itemTooltipBought, itemTooltipSold   recent trades on item tooltips (0 = off)
--   transactions, itemLinks, deposits: Transactions.lua. history: GoldHistory.lua.
-- Events: "GoldBooks.DataChanged" (characters or auctions changed) and
-- "GoldBooks.MoneyChanged" (gold or deposits recorded).

-- How each kind of trade is labeled and colored.
ns.KIND_LABELS = { buy = "Bought", sell = "Sold" }
ns.KIND_COLORS = { buy = RED_FONT_COLOR, sell = GREEN_FONT_COLOR }

local FACTION_LABELS = { Alliance = FACTION_ALLIANCE, Horde = FACTION_HORDE }

-- Forever characters have a surname, which UnitFullName returns second.
local function GetPlayerFullName()
	local first, surname = UnitFullName("player")
	if surname and surname ~= "" and not first:find(surname, 1, true) then
		local separatorConsts = Constants.CharacterNameSeparatorConsts
		local separator = separatorConsts and separatorConsts.CHARACTERNAME_SURNAME_SEPARATOR or " "
		return first .. separator .. surname
	end
	return first
end

local function GetRuleset()
	local IsActive = C_GameRules.IsGameRuleActive
	if IsActive(Enum.GameRule.HardcoreRuleset) then
		return "Hardcore"
	end
	local pvp, rp = IsActive(Enum.GameRule.PvPRuleset), IsActive(Enum.GameRule.RPRuleset)
	if pvp and rp then
		return "RP-PvP"
	elseif pvp then
		return "PvP"
	elseif rp then
		return "RP"
	end
	return "PvE"
end

function ns.GetCurrentCharacterKey()
	return UnitGUID("player")
end

-- Available from PLAYER_LOGIN on.
function ns.GetCurrentCharacter()
	return GoldBooksDB.characters[ns.GetCurrentCharacterKey()]
end

-- "<Ruleset> <Faction>", e.g. "PvP Horde".
function ns.GetGroupLabel(character)
	return (character.ruleset or UNKNOWN) .. " " .. (FACTION_LABELS[character.faction] or character.faction or UNKNOWN)
end

-- The ruleset and faction being played. Available from PLAYER_LOGIN on.
function ns.GetCurrentGroupLabel()
	return ns.GetGroupLabel(ns.GetCurrentCharacter())
end

-- Richest first, deleted last, then by name.
local function CompareCharacters(a, b)
	if (a.money or -1) ~= (b.money or -1) then
		return (a.money or -1) > (b.money or -1)
	end
	return a.name < b.name
end

-- Auctions per character key.
function ns.CountTransactionsByCharacter()
	local counts = {}
	for _, transaction in ipairs(GoldBooksDB.transactions) do
		counts[transaction.character] = (counts[transaction.character] or 0) + 1
	end
	return counts
end

-- The characters include(character, rows) keeps, grouped by "<Ruleset> <Faction>"
-- (labels sorted). Each is a copy with key and rows added, richest first.
function ns.GetCharacterGroups(include)
	local counts = ns.CountTransactionsByCharacter()
	local labels, groups = {}, {}
	for key, character in pairs(GoldBooksDB.characters) do
		local rows = counts[key] or 0
		if include(character, rows) then
			local label = ns.GetGroupLabel(character)
			if not groups[label] then
				groups[label] = {}
				labels[#labels + 1] = label
			end
			table.insert(groups[label], CreateFromMixins(character, { key = key, rows = rows }))
		end
	end
	table.sort(labels)
	for _, label in ipairs(labels) do
		table.sort(groups[label], CompareCharacters)
	end
	return labels, groups
end

-- Forget characters with no gold or auctions left, and their history and deposits.
local function PruneCharacters()
	local counts = ns.CountTransactionsByCharacter()
	for key, character in pairs(GoldBooksDB.characters) do
		if not character.money and not counts[key] then
			GoldBooksDB.characters[key] = nil
			GoldBooksDB.history[key] = nil
			GoldBooksDB.deposits[key] = nil
		end
	end
end

-- Keep only the newest maxTransactions auctions. Runs at login and when settings close.
function ns.TrimTransactions()
	local limit = GoldBooksDB.maxTransactions
	local transactions = GoldBooksDB.transactions
	if not limit or #transactions <= limit then
		return
	end
	local kept = {}
	for index = #transactions - limit + 1, #transactions do
		kept[#kept + 1] = transactions[index]
	end
	GoldBooksDB.transactions = kept
	-- Deposits from before then go too, as their sales (and returned deposits) are gone.
	local since = ns.GetDayStart(kept[1].time)
	for key, deposits in pairs(GoldBooksDB.deposits) do
		GoldBooksDB.deposits[key] = tFilter(deposits, function(deposit)
			return deposit.day >= since
		end, true)
	end
	PruneCharacters()
	EventRegistry:TriggerEvent("GoldBooks.DataChanged")
end

-- Drop a character's gold from the totals. Its auctions stay.
function ns.DeleteGold(key)
	GoldBooksDB.characters[key].money = nil
	PruneCharacters()
	EventRegistry:TriggerEvent("GoldBooks.DataChanged")
end

-- Delete everything a character bought and sold, and its deposits.
function ns.DeleteAuctions(key)
	GoldBooksDB.transactions = tFilter(GoldBooksDB.transactions, function(transaction)
		return transaction.character ~= key
	end, true)
	GoldBooksDB.deposits[key] = nil
	PruneCharacters()
	EventRegistry:TriggerEvent("GoldBooks.DataChanged")
end

-- The name in its class color, or gray with "(deleted)" once its gold is deleted.
function ns.FormatCharacterName(character)
	if not character.money then
		return DISABLED_FONT_COLOR:WrapTextInColorCode(character.name .. " (deleted)")
	end
	local color = character.class and C_ClassColor.GetClassColor(character.class)
	return color and color:WrapTextInColorCode(character.name) or character.name
end

local function RecordCurrentCharacter()
	local _, classFile = UnitClass("player")
	GoldBooksDB.characters[ns.GetCurrentCharacterKey()] = {
		name = GetPlayerFullName(),
		class = classFile,
		race = UnitRace("player"),
		level = UnitLevel("player"),
		faction = UnitFactionGroup("player"),
		ruleset = GetRuleset(),
	}
	-- 0.1.0 keyed characters by "Name-Realm"; drop this character's old entry.
	GoldBooksDB.characters[UnitName("player") .. "-" .. GetNormalizedRealmName()] = nil
end

-- Saved data versions -----------------------------------------------------------
-- Add a step whenever the saved data's shape changes.

local DATA_VERSION = 19
local DEFAULT_MAX_TRANSACTIONS = 10000

local function MigrateSavedData()
	local version = GoldBooksDB.version or 0

	if version < 1 then
		-- Before 0.7.0: purchases were kept apart, and vendor trades were recorded too.
		local transactions = GoldBooksDB.transactions
		for _, purchase in ipairs(GoldBooksDB.purchases or {}) do
			transactions[#transactions + 1] = purchase
		end
		GoldBooksDB.purchases = nil
		for index = #transactions, 1, -1 do
			local transaction = transactions[index]
			if transaction.source == "vendor" then
				table.remove(transactions, index)
			else
				transaction.kind = transaction.kind or "buy"
				transaction.source = nil
				if transaction.item and transaction.item:find("|H") then
					transaction.itemID = C_Item.GetItemInfoInstant(transaction.item)
				end
			end
		end
	end

	if version < 2 then
		-- 0.7.0 to 0.9.0 recorded listings. Keep their links, drop the rows.
		local kept = {}
		for _, transaction in ipairs(GoldBooksDB.transactions) do
			if transaction.kind == "list" then
				local itemName = transaction.item and transaction.item:match("%[(.-)%]")
				if itemName then
					GoldBooksDB.itemLinks[itemName] = transaction.item
				end
			else
				kept[#kept + 1] = transaction
			end
		end
		GoldBooksDB.transactions = kept
	end

	if version < 3 then
		-- Up to 0.10.0 item qualities could be skipped.
		GoldBooksDB.ignoredQualities = nil
	end

	if version < 4 then
		-- 0.15.0 flagged deleted characters instead of dropping their gold.
		for _, character in pairs(GoldBooksDB.characters) do
			if character.deleted then
				character.money, character.deleted = nil, nil
			end
		end
		PruneCharacters()
	end

	if version < 5 then
		-- 0.12.0 and 0.13.0 saved the selected tab here.
		GoldBooksDB.ledger.tab = nil
	end

	if version < 10 then
		-- Up to 0.20.0 gold changes were labeled by source and logged. Now a day
		-- keeps only its closing balance, and old filters go.
		for _, days in pairs(GoldBooksDB.history) do
			for day, record in pairs(days) do
				days[day] = record.money
			end
		end
		GoldBooksDB.goldLog = nil
		local ledger = GoldBooksDB.ledger
		ledger.hiddenSources, ledger.hiddenGroups, ledger.hiddenTrackerCharacters = nil, nil, nil
		ledger.hiddenCharacters = nil
		ledger.trackerPeriod = "month"
	end

	if version < 11 then
		-- Default to 10,000 auctions, unless that would delete some (then keep all).
		if GoldBooksDB.maxTransactions == nil then
			GoldBooksDB.maxTransactions = #GoldBooksDB.transactions <= DEFAULT_MAX_TRANSACTIONS
				and DEFAULT_MAX_TRANSACTIONS or false
		end
	end

	if version < 12 then
		-- Rows appended by the first step are out of order; the ledger needs time order.
		table.sort(GoldBooksDB.transactions, function(a, b)
			return a.time < b.time
		end)

		-- Up to 0.20.0, daylight saving days were saved an hour off midnight.
		-- Move them back onto their day.
		for _, days in pairs(GoldBooksDB.history) do
			local moved = {}
			for day, money in pairs(days) do
				local start = ns.GetDayStart(day + SECONDS_PER_DAY / 2) -- the day around its noon
				if start ~= day then
					moved[start], days[day] = money, nil
				end
			end
			for day, money in pairs(moved) do
				days[day] = money
			end
		end
	end

	if version < 13 then
		-- Up to 1.0.0 deposits weren't recorded when paid. Take them out of older
		-- sales, so only deposits paid from now on count as coming back.
		for _, transaction in ipairs(GoldBooksDB.transactions) do
			if transaction.deposit then
				transaction.price, transaction.deposit = ns.GetTradeAmount(transaction), nil
			end
		end
	end

	if version < 14 then
		-- Deposits were totals per day. Now each stays until its sale returns it,
		-- so take off the ones already returned.
		for key, days in pairs(GoldBooksDB.deposits) do
			local deposits = {}
			for day, amount in pairs(days) do
				deposits[#deposits + 1] = { day = day, amount = amount }
			end
			table.sort(deposits, function(a, b)
				return a.day < b.day
			end)
			GoldBooksDB.deposits[key] = deposits
		end
		for _, transaction in ipairs(GoldBooksDB.transactions) do
			ns.ReturnDeposit(transaction.character, nil, transaction.deposit)
		end
	end

	if version < 15 then
		-- Sales are now dated when they sold, with the gold's arrival kept apart.
		-- Older sales were dated when their gold was taken, so that's when it arrived.
		for _, transaction in ipairs(GoldBooksDB.transactions) do
			if transaction.kind == "sell" then
				transaction.collected = transaction.time
			end
		end
	end

	if version < 16 then
		-- The Auctionator line's checkbox became a dropdown.
		if GoldBooksDB.ledger.hideAuctionator then
			GoldBooksDB.ledger.auctionatorLine = "off"
		end
		GoldBooksDB.ledger.hideAuctionator = nil
	end

	if version < 17 then
		-- Net Worth always shows the current ruleset and faction, so no group is picked.
		-- Both tabs now share one character and period, kept from the Auctions tab.
		local ledger = GoldBooksDB.ledger
		ledger.goldSelection = nil
		ledger.character = ledger.auctionsCharacter
		ledger.auctionsCharacter, ledger.trackerCharacter, ledger.trackerPeriod = nil, nil, nil
	end

	if version < 18 then
		-- Up to 1.1.2 gold was kept per day, at its start. Move each day's closing
		-- balance to its last 15-minute slot (today's: the current one).
		local now = GetServerTime()
		for key, days in pairs(GoldBooksDB.history) do
			local slots = {}
			for day, money in pairs(days) do
				slots[ns.GetSlotStart(math.min(ns.GetDayStart(day, 1) - 1, now))] = money
			end
			GoldBooksDB.history[key] = slots
		end
	end

	if version < 19 then
		-- Gold on bag hover was off unless set (nil). Now it's on unless turned off (false).
		if GoldBooksDB.bagTooltip == nil then
			GoldBooksDB.bagTooltip = true
		end
	end

	GoldBooksDB.version = DATA_VERSION
end

-- Shared UI -----------------------------------------------------------------

-- OnEnter for a frame with tooltipTitle and tooltipText.
function ns.ShowTooltip(frame)
	GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, frame.tooltipTitle)
	GameTooltip_AddNormalLine(GameTooltip, frame.tooltipText)
	GameTooltip:Show()
end

-- Gold the way Blizzard shows it, always with copper.
function ns.FormatMoney(copper)
	return GetMoneyString(copper, true, false) -- separate thousands, don't check the gold threshold
end

-- A day, e.g. "Dec 2".
function ns.FormatDay(timestamp)
	return date("%b ", timestamp) .. tonumber(date("%d", timestamp))
end

-- A day with its year, e.g. "Dec 2, 2026".
function ns.FormatDate(timestamp)
	return ns.FormatDay(timestamp) .. date(", %Y", timestamp)
end

-- A time of day as the game clock shows it, e.g. "6:15 PM" or "18:15".
function ns.FormatTime(timestamp)
	return GameTime_GetFormattedTime(tonumber(date("%H", timestamp)), tonumber(date("%M", timestamp)), true)
end

-- Gains green with +, losses red with -.
local GAIN = { sign = "+", color = GREEN_FONT_COLOR, font = "PriceFontGreen" }
local LOSS = { sign = "-", color = RED_FONT_COLOR, font = "PriceFontRed" }
local PLAIN = { sign = "", font = "PriceFontWhite" }

local function GetChangeStyle(copper)
	return copper > 0 and GAIN or copper < 0 and LOSS or PLAIN
end

-- e.g. "+1g 20s" in green.
function ns.FormatChange(copper)
	local style = GetChangeStyle(copper)
	local text = style.sign .. ns.FormatMoney(math.abs(copper))
	return style.color and style.color:WrapTextInColorCode(text) or text
end

-- The auction house's money display, so amounts line up down a column. Signed
-- amounts are styled like ns.FormatChange.
function ns.CreateMoneyDisplay(parent)
	local display = CreateFrame("Frame", nil, parent, "MoneyDisplayFrameTemplate")
	display.Sign = display:CreateFontString(nil, "ARTWORK", "PriceFont")

	function display:SetMoney(copper, signed)
		local style = signed and GetChangeStyle(copper) or PLAIN
		self:SetAmount(math.abs(copper))
		self:SetFontObject(style.font)
		-- The sign sits left of the largest coin shown.
		local largest = self.GoldDisplay:IsShown() and self.GoldDisplay
			or self.SilverDisplay:IsShown() and self.SilverDisplay or self.CopperDisplay
		self.Sign:ClearAllPoints()
		self.Sign:SetPoint("RIGHT", largest, "LEFT", -1, 0)
		self.Sign:SetFontObject(style.font)
		self.Sign:SetText(style.sign)
	end

	return display
end

-- A scroll list filled with list:SetEntries(entries, emptyMessage). initializeRow
-- fills one row; rows are Frames unless rowType says otherwise.
function ns.CreateScrollList(parent, initializeRow, rowType)
	local scrollBox = CreateFrame("Frame", nil, parent, "WowScrollBoxList")

	local scrollBar = CreateFrame("EventFrame", nil, parent, "MinimalScrollBar")
	scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 8, 0)
	scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 8, 0)

	local emptyText = scrollBox:CreateFontString(nil, "ARTWORK", "GameFontDisable")
	emptyText:SetPoint("TOPLEFT", 4, -4)

	local view = CreateScrollBoxListLinearView()
	view:SetElementExtent(26)
	view:SetElementInitializer(rowType or "Frame", initializeRow)
	ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)

	function scrollBox:SetEntries(entries, message)
		self:SetDataProvider(CreateDataProvider(entries), ScrollBoxConstants.RetainScrollPosition)
		emptyText:SetText(message)
		emptyText:SetShown(#entries == 0)
	end

	return scrollBox
end

-- Events --------------------------------------------------------------------

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:RegisterEvent("PLAYER_MONEY")
eventFrame:RegisterEvent("PLAYER_LEVEL_UP")
eventFrame:SetScript("OnEvent", function(_, event, ...)
	if event == "ADDON_LOADED" and ... == addonName then
		GoldBooksDB = GoldBooksDB or {}
		GoldBooksDB.characters = GoldBooksDB.characters or {}
		GoldBooksDB.minimap = GoldBooksDB.minimap or {}
		GoldBooksDB.itemTooltipBought = GoldBooksDB.itemTooltipBought or 1
		GoldBooksDB.itemTooltipSold = GoldBooksDB.itemTooltipSold or 1
		GoldBooksDB.ledger = GoldBooksDB.ledger or {}
		GoldBooksDB.ledger.view = GoldBooksDB.ledger.view or "auctions"
		GoldBooksDB.ledger.period = GoldBooksDB.ledger.period or "week"
		GoldBooksDB.ledger.hiddenKinds = GoldBooksDB.ledger.hiddenKinds or {}
		GoldBooksDB.ledger.auctionatorLine = GoldBooksDB.ledger.auctionatorLine or "faction"

		GoldBooksDB.transactions = GoldBooksDB.transactions or {}
		GoldBooksDB.itemLinks = GoldBooksDB.itemLinks or {}
		GoldBooksDB.history = GoldBooksDB.history or {}
		GoldBooksDB.deposits = GoldBooksDB.deposits or {}
		MigrateSavedData()
	elseif event == "PLAYER_LOGIN" then
		RecordCurrentCharacter()
		ns.FoldOldDays()
		ns.RecordMoney()
		ns.RecordEachMidnight()
		ns.TrimTransactions()
	elseif event == "PLAYER_MONEY" then
		ns.RecordMoney()
	elseif event == "PLAYER_LEVEL_UP" then
		ns.GetCurrentCharacter().level = ...
	end
end)
