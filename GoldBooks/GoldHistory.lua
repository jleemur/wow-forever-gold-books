local addonName, ns = ...

-- Each character's gold at the end of each day, for the Net Worth tab.
-- GoldBooksDB.history[character key][day start] = copper (today: so far)

-- Local midnight starting timestamp's day, or the day `days` after it.
function ns.GetDayStart(timestamp, days)
	local day = date("*t", timestamp)
	day.day, day.hour, day.min, day.sec = day.day + (days or 0), 0, 0, 0
	day.isdst = nil -- use that day's daylight saving, not timestamp's
	return time(day)
end

-- At login and whenever gold changes.
function ns.RecordMoney()
	local key, money = ns.GetCurrentCharacterKey(), GetMoney()
	GoldBooksDB.characters[key].money = money
	local today = ns.GetDayStart(GetServerTime())
	-- First seen: the gold it came with closed yesterday, so today's line starts there.
	local days = GoldBooksDB.history[key] or { [ns.GetDayStart(today, -1)] = money }
	GoldBooksDB.history[key] = days
	days[today] = money
	EventRegistry:TriggerEvent("GoldBooks.MoneyChanged")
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

-- These characters' total gold per day since `since`, oldest first: { time, value }.
-- Starts with the day before `since` when there's an earlier balance, so the
-- period's change counts from it. Each character carries its last balance forward
-- (and its first one back, so totals don't jump when it's first recorded).
function ns.GetGoldHistory(keys, since)
	local history = GoldBooksDB.history
	local days, seen, balances = {}, {}, {}
	for _, key in ipairs(keys) do
		local firstDay
		for day in pairs(history[key] or {}) do
			if not seen[day] then
				seen[day] = true
				days[#days + 1] = day
			end
			if not firstDay or day < firstDay then
				firstDay = day
			end
		end
		balances[key] = firstDay and history[key][firstDay] or GoldBooksDB.characters[key].money or 0
	end
	table.sort(days)

	local points, before = {}, nil
	for _, day in ipairs(days) do
		local total = 0
		for _, key in ipairs(keys) do
			local money = history[key] and history[key][day]
			if money then
				balances[key] = money
			end
			total = total + balances[key]
		end
		if day < since then
			before = total
		else
			if before and #points == 0 then
				points[1] = { time = ns.GetDayStart(since, -1), value = before }
			end
			points[#points + 1] = { time = day, value = total }
		end
	end
	if before and #points == 0 then
		points[1] = { time = ns.GetDayStart(since, -1), value = before }
		points[2] = { time = ns.GetDayStart(GetServerTime()), value = before }
	end
	return points
end
