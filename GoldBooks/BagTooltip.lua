local addonName, ns = ...

-- Hovering your bags' gold lists this ruleset and faction's characters and their
-- total. Off unless GoldBooksDB.bagTooltip is set.

local function AddGoldLines(tooltip)
	local label = ns.GetGroupLabel(ns.GetCurrentCharacter())
	local _, groups = ns.GetCharacterGroups(function(character)
		return character.money ~= nil and ns.GetGroupLabel(character) == label
	end)
	GameTooltip_AddNormalLine(tooltip, "Gold Books")
	GameTooltip_AddBlankLineToTooltip(tooltip)
	local total = 0
	for _, character in ipairs(groups[label] or {}) do
		GameTooltip_AddColoredDoubleLine(tooltip, ns.FormatCharacterName(character), ns.FormatMoney(character.money),
			HIGHLIGHT_FONT_COLOR, HIGHLIGHT_FONT_COLOR, false)
		total = total + character.money
	end
	GameTooltip_AddBlankLineToTooltip(tooltip)
	GameTooltip_AddColoredDoubleLine(tooltip, label .. " " .. TOTAL, ns.FormatMoney(total),
		NORMAL_FONT_COLOR, HIGHLIGHT_FONT_COLOR, false)
end

-- The backpack's and the combined bags'.
local function IsBagMoneyFrame(moneyFrame)
	return moneyFrame == ContainerFrame1.MoneyFrame or moneyFrame == ContainerFrameCombinedBags.MoneyFrame
end

-- Every coin button calls these. With showTooltip, Blizzard's tooltip is already up.
hooksecurefunc("MoneyFrame_OnEnter", function(moneyFrame)
	if not GoldBooksDB.bagTooltip or not IsBagMoneyFrame(moneyFrame) then
		return
	end
	if moneyFrame.showTooltip then
		GameTooltip_AddBlankLineToTooltip(GameTooltip) -- below Blizzard's line
	else
		GameTooltip:SetOwner(moneyFrame, "ANCHOR_RIGHT")
	end
	AddGoldLines(GameTooltip)
	GameTooltip:Show()
end)

hooksecurefunc("MoneyFrame_OnLeave", function(moneyFrame)
	if GameTooltip:GetOwner() == moneyFrame then
		GameTooltip:Hide()
	end
end)
