local addonName, ns = ...

-- Interface > AddOns > Gold Books.

local panel = CreateFrame("Frame")

local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
title:SetPoint("TOPLEFT", 16, -16)
title:SetText("Gold Books")

-- Bag tooltip -------------------------------------------------------------------------

local bagTooltipCheckbox = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
bagTooltipCheckbox:SetPoint("TOPLEFT", title, "BOTTOMLEFT", -4, -8)
bagTooltipCheckbox.Text:SetFontObject("GameFontHighlight")
bagTooltipCheckbox.Text:SetText("Show all characters' gold on bag hover")
bagTooltipCheckbox:SetScript("OnClick", function(self)
	GoldBooksDB.bagTooltip = self:GetChecked() or nil
end)

-- A titled slider over whole steps, 1 to steps + 1 (or 0 to steps with fromZero).
local function CreateSlider(text, anchor, steps, fromZero, FormatStep, OnStep)
	local sliderTitle = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	sliderTitle:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 4, -16)
	sliderTitle:SetText(text)
	local slider = CreateFrame("Frame", nil, panel, "MinimalSliderWithSteppersTemplate")
	slider:SetWidth(300)
	slider:SetPoint("TOPLEFT", sliderTitle, "BOTTOMLEFT", -4, -4)
	local first = fromZero and 0 or 1
	slider:Init(first, first, first + steps, steps, {
		[MinimalSliderWithSteppersMixin.Label.Right] = function(value)
			return FormatStep(Round(value))
		end,
	})
	slider:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
		OnStep(Round(value))
	end, panel)
	return slider
end

-- Item tooltips ----------------------------------------------------------------------

local MAX_TOOLTIP_LINES = 10

local function CreateTooltipSlider(text, field, anchor)
	return CreateSlider(text, anchor, MAX_TOOLTIP_LINES, true, function(count)
		return count == 0 and "Off" or tostring(count)
	end, function(count)
		GoldBooksDB[field] = count
	end)
end

local boughtSlider = CreateTooltipSlider("Recent Purchases on Item Tooltips", "itemTooltipBought", bagTooltipCheckbox)
local soldSlider = CreateTooltipSlider("Recent Sales on Item Tooltips", "itemTooltipSold", boughtSlider)

-- Ledger size ------------------------------------------------------------------------
-- Only auctions are trimmed, never daily gold. Trimming waits until settings close.

local LIMITS = { 1000, 2500, 5000, 10000, 25000, 50000, 100000 }
local NEVER = #LIMITS + 1

local function GetLimitStep()
	return tIndexOf(LIMITS, GoldBooksDB.maxTransactions) or NEVER
end

local limitStatus = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")

local function UpdateLimitStatus()
	local rows = #GoldBooksDB.transactions
	local limit = GoldBooksDB.maxTransactions
	local text = BreakUpLargeNumbers(rows) .. " auctions recorded."
	if limit and rows > limit then
		text = text .. " " .. RED_FONT_COLOR:WrapTextInColorCode("The oldest past "
			.. BreakUpLargeNumbers(limit) .. " will be deleted when you close settings.")
	end
	limitStatus:SetText(text)
end

local limitSlider = CreateSlider("Automatically Clear Auction Rows After", soldSlider, #LIMITS, false, function(step)
	local limit = LIMITS[step]
	return limit and limit / 1000 .. "K" or "Never"
end, function(step)
	GoldBooksDB.maxTransactions = LIMITS[step] or false
	UpdateLimitStatus()
end)

limitStatus:SetPoint("TOPLEFT", limitSlider, "BOTTOMLEFT", 4, -2)

-- Tracked Characters ----------------------------------------------------------------

local subtitle = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
subtitle:SetPoint("TOPLEFT", limitStatus, "BOTTOMLEFT", 0, -24)
subtitle:SetText("Tracked Characters")

-- A header per "<Ruleset> <Faction>" with its total, then its characters.
local function BuildCharacterEntries()
	local labels, groups = ns.GetCharacterGroups(function(character, rows)
		return character.money ~= nil or rows > 0
	end)
	local entries = {}
	for _, label in ipairs(labels) do
		local header = { header = label, money = 0 }
		entries[#entries + 1] = header
		for _, character in ipairs(groups[label]) do
			header.money = header.money + (character.money or 0)
			entries[#entries + 1] = character
		end
	end
	return entries
end

local function ShowDeleteTooltip(button)
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, button.tooltipTitle)
	GameTooltip_AddNormalLine(GameTooltip, button.tooltipText)
	GameTooltip:Show()
end

-- Blizzard's red X button, with a tooltip.
local function CreateDeleteButton(row)
	local button = CreateFrame("Button", nil, row, "UIResetButtonTemplate")
	button:SetSize(20, 20)
	button:SetMotionScriptsWhileDisabled(true) -- tooltip says why it's disabled
	button:SetScript("OnEnter", ShowDeleteTooltip)
	button:SetScript("OnLeave", GameTooltip_Hide)
	return button
end

-- Rows are recycled between headers and characters, so set every part.
local function InitializeCharacterRow(row, entry)
	if not row.Name then
		row.DeleteRows = CreateDeleteButton(row)
		row.DeleteRows:SetPoint("RIGHT", -4, 0)
		row.Rows = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		row.Rows:SetWidth(130)
		row.Rows:SetJustifyH("RIGHT")
		row.Rows:SetPoint("RIGHT", row.DeleteRows, "LEFT", -6, 0)

		row.DeleteGold = CreateDeleteButton(row)
		row.DeleteGold:SetPoint("RIGHT", row.Rows, "LEFT", -24, 0)
		row.Money = ns.CreateMoneyDisplay(row)
		row.Money:SetWidth(170)
		row.Money:SetPoint("RIGHT", row.DeleteGold, "LEFT", -6, 0)

		row.Name = row:CreateFontString(nil, "ARTWORK")
		row.Name:SetJustifyH("LEFT")
		row.Details = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
		row.Details:SetPoint("LEFT", row.Name, "RIGHT", 8, 0)
	end

	-- Anchored to the (maybe hidden) buttons, so header totals line up.
	row.Money:SetShown(entry.money ~= nil)
	if entry.money then
		row.Money:SetMoney(entry.money)
	end

	if entry.header then
		row.Name:SetFontObject("GameFontNormal")
		row.Name:SetPoint("LEFT", 4, 0)
		row.Name:SetText(entry.header)
		row.Details:SetText("")
		row.Rows:SetText("")
		row.DeleteGold:Hide()
		row.DeleteRows:Hide()
		return
	end

	local displayName = ns.FormatCharacterName(entry)
	row.Name:SetFontObject("GameFontHighlight")
	row.Name:SetPoint("LEFT", 16, 0)
	row.Name:SetText(displayName)
	row.Details:SetText(entry.level and entry.race and (LEVEL .. " " .. entry.level .. " " .. entry.race) or "")
	local rowsLabel = entry.rows == 1 and " auction" or " auctions"
	row.Rows:SetText(entry.rows > 0 and AbbreviateNumbers(entry.rows) .. rowsLabel or "")
	local rows = BreakUpLargeNumbers(entry.rows) .. rowsLabel -- exact, for the popup

	-- The logged-in character's gold would just come back.
	local isCurrent = entry.key == ns.GetCurrentCharacterKey()
	row.DeleteGold:SetShown(entry.money ~= nil)
	row.DeleteGold:SetEnabled(not isCurrent)
	row.DeleteGold:GetNormalTexture():SetDesaturated(isCurrent)
	row.DeleteGold.tooltipTitle = "Delete Gold"
	row.DeleteGold.tooltipText = isCurrent and "You can't delete the gold of the character you're logged in to."
		or "Stop counting this character's gold in your totals. Logging in to it counts it again."
	row.DeleteGold:SetScript("OnClick", function()
		StaticPopup_Show("GOLDBOOKS_DELETE_GOLD", entry.name, nil, entry.key)
	end)

	row.DeleteRows:SetShown(entry.rows > 0)
	row.DeleteRows.tooltipTitle = "Delete Auctions"
	row.DeleteRows.tooltipText = "Delete everything this character bought and sold on the auction house."
	row.DeleteRows:SetScript("OnClick", function()
		StaticPopup_Show("GOLDBOOKS_DELETE_AUCTIONS", entry.name, rows, entry.key)
	end)
end

local list = ns.CreateScrollList(panel, InitializeCharacterRow)
list:SetPoint("TOPLEFT", subtitle, "BOTTOMLEFT", 0, -12)
list:SetPoint("BOTTOMRIGHT", -36, 16)

local function Refresh()
	boughtSlider:SetValue(GoldBooksDB.itemTooltipBought)
	soldSlider:SetValue(GoldBooksDB.itemTooltipSold)
	limitSlider:SetValue(GetLimitStep())
	UpdateLimitStatus()
	bagTooltipCheckbox:SetChecked(GoldBooksDB.bagTooltip == true)
	list:SetEntries(BuildCharacterEntries(), "No characters tracked yet.")
end
panel:SetScript("OnShow", Refresh)
panel:SetScript("OnHide", ns.TrimTransactions)
local function RefreshIfShown()
	if panel:IsVisible() then
		Refresh()
	end
end
EventRegistry:RegisterCallback("GoldBooks.DataChanged", RefreshIfShown, panel)
EventRegistry:RegisterCallback("GoldBooks.MoneyChanged", RefreshIfShown, panel)

StaticPopupDialogs["GOLDBOOKS_DELETE_GOLD"] = {
	text = "Delete %s's gold?\nIt leaves your totals until you log in to them again. Their auctions are kept.",
	button1 = DELETE,
	button2 = CANCEL,
	OnAccept = function(_, key)
		ns.DeleteGold(key)
	end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
}

StaticPopupDialogs["GOLDBOOKS_DELETE_AUCTIONS"] = {
	text = "Delete %s's %s?\nThis can't be undone.",
	button1 = DELETE,
	button2 = CANCEL,
	OnAccept = function(_, key)
		ns.DeleteAuctions(key)
	end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	showAlert = true,
}

local category = Settings.RegisterCanvasLayoutCategory(panel, "Gold Books")
Settings.RegisterAddOnCategory(category)

function ns.OpenSettings()
	Settings.OpenToCategory(category:GetID())
end
