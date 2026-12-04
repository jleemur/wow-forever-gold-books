local addonName, ns = ...

-- Each character's gold over time, for the Net Worth tab.
-- GoldBooksDB.history[character key][slot start] = copper at the end of that slot
-- (the current one: so far). Slots are SLOT long and only kept when gold changed in
-- them. Days before the last DETAILED_DAYS keep only their last slot.

local SLOT = 15 * SECONDS_PER_MIN
local DETAILED_DAYS = 7 -- matches the ledger's Last 7 Days

-- Local midnight starting timestamp's day, or the day `days` after it, or `hours` into that day.
function ns.GetDayStart(timestamp, days, hours)
	local day = date("*t", timestamp)
	day.day, day.hour, day.min, day.sec = day.day + (days or 0), hours or 0, 0, 0
	day.isdst = nil -- use that time's daylight saving, not timestamp's
	return time(day)
end

-- Start of the slot timestamp is in. Time zones are whole quarter hours off UTC.
function ns.GetSlotStart(timestamp)
	return timestamp - timestamp % SLOT
end

-- At login and whenever gold changes.
function ns.RecordMoney()
	local key, money, now = ns.GetCurrentCharacterKey(), GetMoney(), GetServerTime()
	GoldBooksDB.characters[key].money = money
	-- First seen: the gold it came with closed yesterday, so today's line starts there.
	local slots = GoldBooksDB.history[key] or { [ns.GetSlotStart(ns.GetDayStart(now) - 1)] = money }
	GoldBooksDB.history[key] = slots
	slots[ns.GetSlotStart(now)] = money
	EventRegistry:TriggerEvent("GoldBooks.MoneyChanged")
end

-- At login: days before the detailed ones keep only their closing slot.
function ns.FoldOldDays()
	local cutoff = ns.GetDayStart(GetServerTime(), 1 - DETAILED_DAYS)
	for _, slots in pairs(GoldBooksDB.history) do
		local days, closing = {}, {} -- each old slot's day start; each old day's last slot
		for slot in pairs(slots) do
			if slot < cutoff then
				local day = ns.GetDayStart(slot)
				days[slot], closing[day] = day, math.max(closing[day] or slot, slot)
			end
		end
		for slot, day in pairs(days) do
			if slot ~= closing[day] then
				slots[slot] = nil
			end
		end
	end
end

-- Records a point each midnight while logged in, and moves the ledger's periods on.
function ns.RecordEachMidnight()
	local now = GetServerTime()
	C_Timer.After(ns.GetDayStart(now, 1) - now + 1, function()
		ns.RecordMoney()
		EventRegistry:TriggerEvent("GoldBooks.DataChanged")
		ns.RecordEachMidnight()
	end)
end

-- These characters' total gold per slot since `since`, oldest first: { time, value }.
-- Starts with the slot before `since` when there's an earlier balance, so the
-- period's change counts from it. Each character carries its last balance forward
-- (and its first one back, so totals don't jump when it's first recorded).
function ns.GetGoldHistory(keys, since)
	local slots, changes, balances, total = {}, {}, {}, 0 -- changes[slot][key] = copper
	for _, key in ipairs(keys) do
		local firstSlot
		for slot, money in pairs(GoldBooksDB.history[key] or {}) do
			if not changes[slot] then
				changes[slot] = {}
				slots[#slots + 1] = slot
			end
			changes[slot][key] = money
			if not firstSlot or slot < firstSlot then
				firstSlot = slot
			end
		end
		balances[key] = firstSlot and changes[firstSlot][key] or GoldBooksDB.characters[key].money or 0
		total = total + balances[key]
	end
	table.sort(slots)

	local points, before = {}, nil
	for _, slot in ipairs(slots) do
		for key, money in pairs(changes[slot]) do
			total, balances[key] = total + money - balances[key], money
		end
		if slot < since then
			before = total
		else
			if before and #points == 0 then
				points[1] = { time = since - SLOT, value = before }
			end
			points[#points + 1] = { time = slot, value = total }
		end
	end
	if before and #points == 0 then
		points[1] = { time = since - SLOT, value = before }
		points[2] = { time = ns.GetSlotStart(GetServerTime()), value = before }
	end
	return points
end
