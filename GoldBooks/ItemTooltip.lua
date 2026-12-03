local addonName, ns = ...

-- Item tooltips show your recent trades of the item on this ruleset and faction.
-- Same kind, day and price are one line, e.g. "Dec 02  Bought 40   12s 50c each".

-- Each item's lines, newest first. Built on first hover, cleared when auctions change.
local linesByItem = {}

EventRegistry:RegisterCallback("GoldBooks.DataChanged", function()
	wipe(linesByItem)
end, linesByItem)

local function BuildLines(itemID)
	local groupLabel = ns.GetGroupLabel(ns.GetCurrentCharacter())
	local lines, byKey = {}, {}
	local transactions = GoldBooksDB.transactions
	for index = #transactions, 1, -1 do
		local transaction = transactions[index]
		local character = GoldBooksDB.characters[transaction.character]
		if transaction.itemID == itemID and character and ns.GetGroupLabel(character) == groupLabel then
			local each = Round(ns.GetTradeEach(transaction))
			local key = transaction.kind .. ns.GetDayStart(transaction.time) .. ":" .. each
			local line = byKey[key]
			if line then
				line.quantity = line.quantity + transaction.quantity
			else
				line = { time = transaction.time, kind = transaction.kind, quantity = transaction.quantity, each = each }
				byKey[key] = line
				lines[#lines + 1] = line
			end
		end
	end
	return lines
end

local function AddTradeLines(tooltip, data)
	local limits = { buy = GoldBooksDB.itemTooltipBought, sell = GoldBooksDB.itemTooltipSold }
	if limits.buy + limits.sell == 0 or (tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip) or not data.id then
		return -- off, or a comparison tooltip
	end
	local lines = GetOrCreateTableEntryByCallback(linesByItem, data.id, BuildLines)
	local shown, counts = 0, { buy = 0, sell = 0 }
	for _, line in ipairs(lines) do
		if counts[line.kind] < limits[line.kind] then
			counts[line.kind] = counts[line.kind] + 1
			if shown == 0 then
				GameTooltip_AddBlankLineToTooltip(tooltip)
				GameTooltip_AddNormalLine(tooltip, "Gold Books")
			end
			shown = shown + 1
			local color = ns.KIND_COLORS[line.kind]
			local left = date("%b %d", line.time) .. "  " .. ns.KIND_LABELS[line.kind] .. " " .. BreakUpLargeNumbers(line.quantity)
			local right = ns.FormatMoney(line.each) .. (line.quantity > 1 and " each" or "")
			GameTooltip_AddColoredDoubleLine(tooltip, left, right, color, color, false)
		end
	end
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, AddTradeLines)
