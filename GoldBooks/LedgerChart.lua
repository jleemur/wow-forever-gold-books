local addonName, ns = ...

-- The ledger's charts.
--
-- ns.CreateLineChart(parent, options): points fill the plot, with round values up
-- the side and times along the bottom; hovering shows the nearest point's tooltip.
-- A line's points in the same stretch of time share one: stretches are MIN_STRETCH
-- long, or longer when there are more than MAX_POINTS points in all, so no line has more.
--   options.FormatValue(value), options.AddTooltipLines(tooltip, point)
--   options.Merge(points): a new point for one line's points in a stretch, oldest
--   first. It gets a dot unless all of them had marked = false.
-- chart:SetPoints(points, reference) draws { time, value, series, color, marked } oldest first.
-- marked = false hides a point's dot and tooltip.
-- reference = { value, color } adds a dashed line across the plot at that value.
--
-- ns.CreatePriceChart(parent, onClose): one item's price of one per trade (sales
-- after the auction house's cut), plus Auctionator's latest price as picked in its
-- dropdown.
-- chart:SetItem({ name, link, itemID, points = { time, each, kind, quantity } oldest first })

local DOT_SIZE = 8
local DASH_LENGTH, DASH_GAP = 6, 4
local MAX_POINTS = 60 -- the most a line shows
local MIN_STRETCH = 60 -- seconds: points this close share one (like mail taken with Open All)
-- Keeps dots off the plot's edges.
local INSET_X, INSET_Y = 16, 8
-- Space around the plot: value labels sit left of it, dates below.
local PLOT_TOP, PLOT_RIGHT, PLOT_BOTTOM = 6, 16, 22
local LABEL_GAP = 6
-- At most this many gaps between value labels, each a 1, 2 or 5 step (times a power of ten).
local MAX_VALUE_GAPS = 5
local VALUE_STEPS = { 1, 2, 5, 10 }
-- At most this many time labels, using the shortest step (in hours) that fits.
local MAX_TIME_LABELS = 6
local HOUR_STEPS = { 1, 2, 3, 6, 12 }
for _, days in ipairs({ 1, 2, 7, 14, 30, 61, 91, 182, 365 }) do
	HOUR_STEPS[#HOUR_STEPS + 1] = days * 24
end
local LONG_SPAN = 180 * SECONDS_PER_DAY -- longer spans are labeled by month and year
-- How the Auctionator line is drawn: its price, or what selling at it brings in
-- after a faction (5%) or neutral (15%) auction house's cut.
local AUCTIONATOR_LINES = {
	{ key = "off", label = "Off" },
	{ key = "price", label = "Current Price", cut = 0 },
	{ key = "faction", label = "5% Cut (AH)", cut = 0.05 },
	{ key = "neutral", label = "15% Cut (Neutral AH)", cut = 0.15 },
}

-- Round values from at or below low to at or above high, and the step between them.
-- The axis spans at least a fifth of high, so tiny changes don't fill the plot.
local function GetValueAxis(low, high)
	local minSpan = math.max(high / 5, MAX_VALUE_GAPS)
	if high - low < minSpan then
		local middle = (low + high) / 2
		low, high = math.max(middle - minSpan / 2, 0), middle + minSpan / 2
	end
	local magnitude = 10 ^ math.max(math.floor(math.log10((high - low) / MAX_VALUE_GAPS)), 0) -- whole coppers
	local first, last, step
	for _, size in ipairs(VALUE_STEPS) do
		step = size * magnitude
		first, last = math.floor(low / step) * step, math.ceil(high / step) * step
		if (last - first) / step <= MAX_VALUE_GAPS then
			break
		end
	end
	return first, last, step
end

-- Times to label between firstTime and lastTime, counted from its first midnight.
local function GetTimeLabels(firstTime, lastTime)
	local step
	for _, hours in ipairs(HOUR_STEPS) do
		step = hours
		if (lastTime - firstTime) / (hours * SECONDS_PER_HOUR) <= MAX_TIME_LABELS then
			break
		end
	end
	local labelTimes = {}
	local hours = 0
	local labelTime = ns.GetDayStart(firstTime)
	while labelTime <= lastTime do
		if labelTime >= firstTime then
			labelTimes[#labelTimes + 1] = labelTime
		end
		hours = hours + step
		labelTime = ns.GetDayStart(firstTime, 0, hours)
	end
	return labelTimes
end

local function IsMarked(point)
	return point.marked ~= false
end

-- Each line's points in each stretch merged into one (see the top of the file). A
-- stretch ends at its last point, so the first point (the opening value) stays its own.
local function GroupPoints(points, merge)
	local firstTime = points[1].time
	local stretch = MIN_STRETCH
	if #points > MAX_POINTS then
		stretch = math.max((points[#points].time - firstTime) / (MAX_POINTS - 2), MIN_STRETCH)
	end
	local groups, open = {}, {} -- open[series]: the group being filled
	for _, point in ipairs(points) do
		local index = math.ceil((point.time - firstTime) / stretch)
		local group = open[point.series]
		if not group or group.index ~= index then
			group = { index = index, points = {} }
			open[point.series] = group
			groups[#groups + 1] = group
		end
		table.insert(group.points, point)
	end
	for position, group in ipairs(groups) do
		groups[position] = merge(group.points)
		groups[position].marked = ContainsIf(group.points, IsMarked)
	end
	return groups
end

function ns.CreateLineChart(parent, options)
	local chart = CreateFrame("Frame", nil, parent)

	local plot = CreateFrame("Frame", nil, chart)
	plot:SetPoint("TOPLEFT", 2 * LABEL_GAP, -PLOT_TOP) -- moved right of the value labels when drawn
	plot:SetPoint("BOTTOMRIGHT", -PLOT_RIGHT, PLOT_BOTTOM)

	local plotBackground = plot:CreateTexture(nil, "BACKGROUND")
	plotBackground:SetAllPoints()
	plotBackground:SetColorTexture(0, 0, 0, 0.25)

	local valueLabels = CreateFontStringPool(chart, "ARTWORK", nil, "GameFontDisableSmall")
	local timeLabels = CreateFontStringPool(chart, "ARTWORK", nil, "GameFontDisableSmall")
	local gridLines = CreateTexturePool(plot, "BORDER")
	local dashes = CreateTexturePool(plot, "BORDER", 1)
	local dots = CreateTexturePool(plot, "OVERLAY")
	local lines = CreateObjectPool(function()
		local line = plot:CreateLine(nil, "ARTWORK")
		line:SetThickness(1.5)
		return line
	end, Pool_HideAndClearAnchors)

	-- The hovered point: a white-ringed dot.
	local ring = plot:CreateTexture(nil, "OVERLAY", nil, 6)
	ring:SetSize(DOT_SIZE + 4, DOT_SIZE + 4)
	ring:SetColorTexture(1, 1, 1, 1)
	ring:Hide()
	local core = plot:CreateTexture(nil, "OVERLAY", nil, 7)
	core:SetSize(DOT_SIZE, DOT_SIZE)
	core:SetPoint("CENTER", ring)
	core:Hide()

	local shownPoints, shownReference = {}, nil -- for redrawing on resize
	local placed = {} -- { x, y, point } for hovering
	local hovered

	local function ClearHover()
		hovered = nil
		ring:Hide()
		core:Hide()
		if GameTooltip:GetOwner() == plot then
			GameTooltip:Hide()
		end
	end

	function chart:SetPoints(points, reference)
		shownPoints, shownReference = points, reference
		placed = {}
		ClearHover()
		for _, pool in ipairs({ valueLabels, timeLabels, gridLines, dashes, dots, lines }) do
			pool:ReleaseAll()
		end

		local chartWidth, chartHeight = chart:GetSize()
		if #points == 0 or chartWidth == 0 or chartHeight == 0 then
			return -- nothing to draw, or not laid out yet
		end

		points = GroupPoints(points, options.Merge)
		local firstTime, lastTime = math.huge, -math.huge
		local lowest, highest = math.huge, -math.huge
		for _, point in ipairs(points) do
			firstTime, lastTime = math.min(firstTime, point.time), math.max(lastTime, point.time)
			lowest, highest = math.min(lowest, point.value), math.max(highest, point.value)
		end
		if reference then
			lowest, highest = math.min(lowest, reference.value), math.max(highest, reference.value)
		end
		local bottom, top, step = GetValueAxis(lowest, highest)
		local height = chartHeight - PLOT_TOP - PLOT_BOTTOM
		local function GetY(value)
			return INSET_Y + (value - bottom) / (top - bottom) * (height - 2 * INSET_Y)
		end

		-- Round values up the side with faint lines across. The widest sets where the plot starts.
		local labelWidth = 0
		for value = bottom, top + step / 2, step do
			local y = GetY(value)
			local label = valueLabels:Acquire()
			label:SetText(options.FormatValue(value))
			label:SetPoint("RIGHT", plot, "BOTTOMLEFT", -LABEL_GAP, y)
			label:Show()
			labelWidth = math.max(labelWidth, label:GetUnboundedStringWidth())
			local gridLine = gridLines:Acquire()
			gridLine:SetHeight(1)
			gridLine:SetPoint("LEFT", plot, "BOTTOMLEFT", 0, y)
			gridLine:SetPoint("RIGHT", plot, "BOTTOMRIGHT", 0, y)
			gridLine:SetColorTexture(1, 1, 1, 0.08)
			gridLine:Show()
		end
		local left = labelWidth + 2 * LABEL_GAP
		plot:SetPoint("TOPLEFT", left, -PLOT_TOP)
		local width = chartWidth - left - PLOT_RIGHT

		local function GetX(time)
			if lastTime == firstTime then
				return width / 2
			end
			return INSET_X + (time - firstTime) / (lastTime - firstTime) * (width - 2 * INSET_X)
		end

		if reference then
			local y = GetY(reference.value)
			local r, g, b = reference.color:GetRGB()
			for x = 0, width - DASH_LENGTH, DASH_LENGTH + DASH_GAP do
				local dash = dashes:Acquire()
				dash:SetSize(DASH_LENGTH, 1.5)
				dash:SetPoint("LEFT", plot, "BOTTOMLEFT", x, y)
				dash:SetColorTexture(r, g, b, 0.9)
				dash:Show()
			end
		end

		-- Times below: hours on short spans (the day first and at midnight), days, or months.
		local longSpan = lastTime - firstTime > LONG_SPAN
		local labelTimes = GetTimeLabels(firstTime, lastTime)
		if #labelTimes == 0 then
			labelTimes[1] = firstTime
		end
		for index, labelTime in ipairs(labelTimes) do
			local label = timeLabels:Acquire()
			label:SetPoint("TOP", plot, "BOTTOMLEFT", GetX(labelTime), -4)
			if longSpan then
				label:SetText(date("%b %Y", labelTime))
			elseif index > 1 and labelTime ~= ns.GetDayStart(labelTime) then
				label:SetText(ns.FormatTime(labelTime))
			else
				label:SetText(ns.FormatDay(labelTime))
			end
			label:Show()
		end

		local previous = {} -- each series' last point
		for _, point in ipairs(points) do
			local x, y = GetX(point.time), GetY(point.value)
			local r, g, b = point.color:GetRGB()
			local marked = point.marked ~= false
			if marked then
				placed[#placed + 1] = { x = x, y = y, point = point }
			end

			local before = previous[point.series]
			if before then
				local line = lines:Acquire()
				line:SetStartPoint("BOTTOMLEFT", plot, before.x, before.y)
				line:SetEndPoint("BOTTOMLEFT", plot, x, y)
				line:SetColorTexture(r, g, b, 0.8)
				line:Show()
			end
			previous[point.series] = { x = x, y = y }

			if marked then
				local dot = dots:Acquire()
				dot:SetSize(DOT_SIZE, DOT_SIZE)
				dot:SetPoint("CENTER", plot, "BOTTOMLEFT", x, y)
				dot:SetColorTexture(r, g, b, 1)
				dot:Show()
			end
		end
	end

	chart:SetScript("OnSizeChanged", function()
		if chart:IsVisible() then
			chart:SetPoints(shownPoints, shownReference)
		end
	end)

	-- Hover the point nearest the cursor, tooltip away from the nearer edge.
	-- Among dots overlapping side to side, the one nearest the cursor up and down.
	local function UpdateHover()
		local cursorX, cursorY = GetCursorPosition()
		local scale = plot:GetEffectiveScale()
		cursorX, cursorY = cursorX / scale - plot:GetLeft(), cursorY / scale - plot:GetBottom()
		local closestX = math.huge
		for _, spot in ipairs(placed) do
			closestX = math.min(closestX, math.abs(spot.x - cursorX))
		end
		local nearest
		for _, spot in ipairs(placed) do
			if math.abs(spot.x - cursorX) <= closestX + DOT_SIZE / 2
				and (not nearest or math.abs(spot.y - cursorY) < math.abs(nearest.y - cursorY)) then
				nearest = spot
			end
		end
		if nearest == hovered then
			return
		end
		if not nearest then
			ClearHover()
			return
		end
		hovered = nearest

		ring:ClearAllPoints()
		ring:SetPoint("CENTER", plot, "BOTTOMLEFT", nearest.x, nearest.y)
		core:SetColorTexture(nearest.point.color:GetRGB())
		ring:Show()
		core:Show()

		GameTooltip:SetOwner(plot, "ANCHOR_NONE")
		GameTooltip:ClearAllPoints() -- SetOwner keeps old anchors
		if nearest.x < plot:GetWidth() / 2 then
			GameTooltip:SetPoint("BOTTOMLEFT", ring, "TOPRIGHT", 4, 4)
		else
			GameTooltip:SetPoint("BOTTOMRIGHT", ring, "TOPLEFT", -4, 4)
		end
		options.AddTooltipLines(GameTooltip, nearest.point)
		GameTooltip:Show()
	end

	plot:SetMouseMotionEnabled(true) -- clicks pass through
	plot:SetScript("OnEnter", function()
		plot:SetScript("OnUpdate", UpdateHover)
	end)
	plot:SetScript("OnLeave", function()
		plot:SetScript("OnUpdate", nil)
		ClearHover()
	end)

	return chart
end

-- Auctionator's latest price of one, and days since it was seen, when it has one.
local function GetAuctionatorPrice(itemID)
	local api = itemID and Auctionator and Auctionator.API and Auctionator.API.v1
	local price = api and api.GetAuctionPriceByItemID(addonName, itemID)
	if price then
		return price, api.GetAuctionAgeByItemID(addonName, itemID)
	end
end

-- "Today" or e.g. "Dec 2".
local function FormatScanDay(age)
	if age == 0 then
		return "Today"
	end
	return ns.FormatDay(ns.GetDayStart(GetServerTime(), -age))
end

function ns.CreatePriceChart(parent, onClose)
	local chart = CreateFrame("Frame", nil, parent, "InsetFrameTemplate")

	-- The item's icon and link: hover for its tooltip, shift-click to link it in chat.
	chart.Item = CreateFrame("Button", nil, chart)
	chart.Item:SetPoint("TOPLEFT", 8, -8)
	chart.Item:SetHeight(20)
	chart.Item.Icon = chart.Item:CreateTexture(nil, "ARTWORK")
	chart.Item.Icon:SetSize(20, 20)
	chart.Item.Icon:SetPoint("LEFT")
	chart.Item.Title = chart.Item:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	chart.Item.Title:SetPoint("LEFT", chart.Item.Icon, "RIGHT", 6, 0)
	chart.Item:SetScript("OnEnter", function(self)
		if chart.item.link then
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetHyperlink(chart.item.link)
			GameTooltip:Show()
		end
	end)
	chart.Item:SetScript("OnLeave", GameTooltip_Hide)
	chart.Item:SetScript("OnClick", function()
		if chart.item.link then
			HandleModifiedItemClick(chart.item.link)
		end
	end)

	chart.Close = CreateFrame("Button", nil, chart, "UIPanelCloseButton")
	chart.Close:SetPoint("TOPRIGHT", -2, -2)
	chart.Close:SetScript("OnClick", onClose)

	-- Picks the dashed line, labeled e.g. "Auctionator 19s, last scanned Today".
	-- GoldBooksDB.ledger.auctionatorLine: a key from AUCTIONATOR_LINES.
	chart.Auctionator = CreateFrame("DropdownButton", nil, chart, "WowStyle1DropdownTemplate")
	chart.Auctionator:SetWidth(170)
	chart.Auctionator:SetPoint("RIGHT", chart.Close, "LEFT", -4, 0)
	chart.Auctionator.Label = chart.Auctionator:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	chart.Auctionator.Label:SetPoint("RIGHT", chart.Auctionator, "LEFT", -8, 0)

	-- The menu reads saved data, so Ledger.lua sets it up at login.
	function chart:SetupAuctionatorMenu()
		chart.Auctionator:SetupMenu(function(_, rootDescription)
			local function IsSelected(key)
				return GoldBooksDB.ledger.auctionatorLine == key
			end
			local function SetSelected(key)
				GoldBooksDB.ledger.auctionatorLine = key
				chart:SetItem(chart.item)
			end
			for _, line in ipairs(AUCTIONATOR_LINES) do
				rootDescription:CreateRadio(line.label, IsSelected, SetSelected, line.key)
			end
		end)
	end

	chart.Lines = ns.CreateLineChart(chart, {
		FormatValue = function(value)
			return ns.FormatMoney(Round(value))
		end,
		-- e.g. "Sold Dec 2, 2026 at 2:05 PM" (or "... at 2:05 PM - 6:30 PM",or "Sold Nov 3 - Nov 8, 2026"),
		-- "18c each x 10" (or "Average 18c each x 10"), "Total: 1s 80c"
		AddTooltipLines = function(tooltip, point)
			local when = ns.FormatDate(point.time) .. " at " .. ns.FormatTime(point.time)
			if ns.GetDayStart(point.time) ~= ns.GetDayStart(point.lastTime) then
				when = ns.FormatDay(point.time) .. " - " .. ns.FormatDate(point.lastTime)
			elseif ns.FormatTime(point.time) ~= ns.FormatTime(point.lastTime) then
				when = when .. " - " .. ns.FormatTime(point.lastTime)
			end
			GameTooltip_SetTitle(tooltip, ns.KIND_LABELS[point.series] .. " " .. when, point.color)
			if point.quantity > 1 then
				local each = ns.FormatMoney(Round(point.value)) .. " each x " .. BreakUpLargeNumbers(point.quantity)
				GameTooltip_AddHighlightLine(tooltip, point.mixed and "Average " .. each or each)
			end
			GameTooltip_AddHighlightLine(tooltip, "Total: " .. ns.FormatMoney(Round(point.total)))
		end,
		-- Their price of one averaged over everything traded.
		Merge = function(points)
			local first = points[1]
			local merged = CreateFromMixins(first, {
				lastTime = points[#points].time,
				quantity = 0,
				total = 0,
				mixed = ContainsIf(points, function(point)
					return Round(point.value) ~= Round(first.value)
				end),
			})
			for _, point in ipairs(points) do
				merged.quantity, merged.total = merged.quantity + point.quantity, merged.total + point.total
			end
			merged.value = merged.total / merged.quantity
			return merged
		end,
	})
	chart.Lines:SetPoint("TOPLEFT", 4, -36)
	chart.Lines:SetPoint("BOTTOMRIGHT", -4, 4)

	function chart:SetItem(item)
		chart.item = item
		chart.Item.Icon:SetTexture(item.itemID and C_Item.GetItemIconByID(item.itemID))
		chart.Item.Title:SetText(item.link or item.name)
		chart.Item:SetWidth(26 + chart.Item.Title:GetStringWidth())

		local points = {}
		for _, trade in ipairs(item.points) do
			points[#points + 1] = {
				time = trade.time,
				value = trade.each,
				series = trade.kind,
				color = ns.KIND_COLORS[trade.kind],
				quantity = trade.quantity,
				total = trade.each * trade.quantity,
			}
		end

		local price, age = GetAuctionatorPrice(item.itemID)
		local line = FindValueInTableIf(AUCTIONATOR_LINES, function(candidate)
			return candidate.key == GoldBooksDB.ledger.auctionatorLine
		end)
		local value = price and line and line.cut and Round(price * (1 - line.cut))
		chart.Auctionator:SetShown(price ~= nil)
		if price then
			local text = GRAY_FONT_COLOR:WrapTextInColorCode("Auctionator")
			if value then
				-- Gray when nothing is taken off: no loss to flag.
				local cutText = line.cut > 0 and RED_FONT_COLOR:WrapTextInColorCode("(-" .. FormatPercentageRounded(line.cut) .. ")")
					or GRAY_FONT_COLOR:WrapTextInColorCode("(" .. FormatPercentageRounded(0) .. ")")
				text = text .. " " .. ns.FormatMoney(value) .. " " .. cutText
				if age then
					text = text .. ", last scanned " .. FormatScanDay(age)
				end
			end
			chart.Auctionator.Label:SetText(text)
		end
		chart.Lines:SetPoints(points, value and { value = value, color = GRAY_FONT_COLOR } or nil)
	end

	return chart
end
