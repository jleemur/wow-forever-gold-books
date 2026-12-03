local addonName, ns = ...

-- The ledger's charts.
--
-- ns.CreateLineChart(parent, options): points fill the plot; hovering shows the
-- nearest point's tooltip.
--   options.FormatValue(value), options.AddTooltipLines(tooltip, point)
--   options.labelValues   label each dot when there are few
-- chart:SetPoints(points) draws { time, value, series, color, marked } oldest first.
-- marked = false hides a point's dot and tooltip.
--
-- ns.CreatePriceChart(parent, onClose): one item's price of one per trade.
-- chart:SetItem({ name, link, itemID, points = { time, each, kind } oldest first })

local DOT_SIZE = 8
local MAX_DOTS = 60 -- more points are drawn as lines only
local LABELED_POINTS = 12
-- Keeps dots off the plot's edges, with room on top for value labels.
local INSET_X, INSET_TOP, INSET_BOTTOM = 16, 22, 10
-- At most this many day labels, using the shortest step that fits.
local MAX_TIME_LABELS = 6
local DAY_STEPS = { 1, 2, 7, 14, 30, 61, 91, 182, 365 }
local LONG_SPAN = 180 * SECONDS_PER_DAY -- longer spans are labeled by month and year

-- Midnights to label between firstTime and lastTime.
local function GetTimeLabels(firstTime, lastTime)
	local step
	for _, days in ipairs(DAY_STEPS) do
		step = days
		if (lastTime - firstTime) / (days * SECONDS_PER_DAY) <= MAX_TIME_LABELS then
			break
		end
	end
	local labelTimes = {}
	local days = 0
	local labelTime = ns.GetDayStart(firstTime)
	while labelTime <= lastTime do
		if labelTime >= firstTime then
			labelTimes[#labelTimes + 1] = labelTime
		end
		days = days + step
		labelTime = ns.GetDayStart(firstTime, days)
	end
	return labelTimes
end

function ns.CreateLineChart(parent, options)
	local chart = CreateFrame("Frame", nil, parent)

	local plot = CreateFrame("Frame", nil, chart)
	plot:SetPoint("TOPLEFT", 110, 0) -- room for the value labels
	plot:SetPoint("BOTTOMRIGHT", -16, 22) -- room for the dates

	local plotBackground = plot:CreateTexture(nil, "BACKGROUND")
	plotBackground:SetAllPoints()
	plotBackground:SetColorTexture(0, 0, 0, 0.25)

	local function AddLabel(template)
		return chart:CreateFontString(nil, "ARTWORK", template)
	end
	local high, low = AddLabel("GameFontHighlightSmall"), AddLabel("GameFontHighlightSmall")
	local timeLabels = CreateFontStringPool(chart, "ARTWORK", nil, "GameFontDisableSmall")

	-- Faint lines at the highest and lowest value.
	local function AddGuide()
		local guide = plot:CreateTexture(nil, "BORDER")
		guide:SetHeight(1)
		guide:SetColorTexture(1, 1, 1, 0.1)
		return guide
	end
	local highGuide, lowGuide = AddGuide(), AddGuide()

	local dots = CreateTexturePool(plot, "OVERLAY")
	local labels = CreateFontStringPool(plot, "OVERLAY", nil, "GameFontHighlightSmall")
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

	local function PlaceValue(label, guide, y, value)
		label:ClearAllPoints()
		label:SetPoint("RIGHT", plot, "BOTTOMLEFT", -6, y)
		label:SetText(options.FormatValue(value))
		label:Show()
		guide:ClearAllPoints()
		guide:SetPoint("LEFT", plot, "BOTTOMLEFT", 0, y)
		guide:SetPoint("RIGHT", plot, "BOTTOMRIGHT", 0, y)
		guide:Show()
	end

	local shownPoints = {} -- for redrawing on resize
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

	function chart:SetPoints(points)
		shownPoints = points
		placed = {}
		ClearHover()
		dots:ReleaseAll()
		lines:ReleaseAll()
		labels:ReleaseAll()
		timeLabels:ReleaseAll()
		for _, region in ipairs({ high, low, highGuide, lowGuide }) do
			region:Hide()
		end

		local width, height = plot:GetSize()
		if #points == 0 or width == 0 or height == 0 then
			return -- nothing to draw, or not laid out yet
		end

		local firstTime, lastTime = points[1].time, points[#points].time
		local lowest, highest = math.huge, -math.huge
		for _, point in ipairs(points) do
			lowest, highest = math.min(lowest, point.value), math.max(highest, point.value)
		end
		local function GetX(time)
			if lastTime == firstTime then
				return width / 2
			end
			return INSET_X + (time - firstTime) / (lastTime - firstTime) * (width - 2 * INSET_X)
		end
		local function GetY(value)
			if highest == lowest then
				return height / 2
			end
			return INSET_BOTTOM + (value - lowest) / (highest - lowest) * (height - INSET_TOP - INSET_BOTTOM)
		end

		-- Highest and lowest value on the left, days below.
		PlaceValue(high, highGuide, GetY(highest), highest)
		if lowest ~= highest then
			PlaceValue(low, lowGuide, GetY(lowest), lowest)
		end
		local labelFormat = lastTime - firstTime > LONG_SPAN and "%b %Y" or "%b %d"
		local labelTimes = GetTimeLabels(firstTime, lastTime)
		if #labelTimes == 0 then
			labelTimes[1] = firstTime
		end
		for _, labelTime in ipairs(labelTimes) do
			local label = timeLabels:Acquire()
			label:SetPoint("TOP", plot, "BOTTOMLEFT", GetX(labelTime), -4)
			label:SetText(date(labelFormat, labelTime))
			label:Show()
		end

		local showDots = #points <= MAX_DOTS
		local labelValues = options.labelValues and #points <= LABELED_POINTS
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

			if showDots and marked then
				local dot = dots:Acquire()
				dot:SetSize(DOT_SIZE, DOT_SIZE)
				dot:SetPoint("CENTER", plot, "BOTTOMLEFT", x, y)
				dot:SetColorTexture(r, g, b, 1)
				dot:Show()
			end

			if labelValues and marked then
				local label = labels:Acquire()
				label:SetPoint("BOTTOM", plot, "BOTTOMLEFT", x, y + DOT_SIZE / 2 + 2)
				label:SetText(options.FormatValue(point.value))
				label:Show()
			end
		end
	end

	plot:SetScript("OnSizeChanged", function()
		if chart:IsVisible() then
			chart:SetPoints(shownPoints)
		end
	end)

	-- Hover the point nearest the cursor, tooltip away from the nearer edge.
	local function UpdateHover()
		local cursorX = GetCursorPosition() / plot:GetEffectiveScale() - plot:GetLeft()
		local nearest, distance
		for _, spot in ipairs(placed) do
			local spotDistance = math.abs(spot.x - cursorX)
			if not distance or spotDistance < distance then
				nearest, distance = spot, spotDistance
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

function ns.CreatePriceChart(parent, onClose)
	local chart = CreateFrame("Frame", nil, parent, "InsetFrameTemplate")

	chart.Icon = chart:CreateTexture(nil, "ARTWORK")
	chart.Icon:SetSize(20, 20)
	chart.Icon:SetPoint("TOPLEFT", 8, -8)
	chart.Title = chart:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	chart.Title:SetPoint("LEFT", chart.Icon, "RIGHT", 6, 0)

	chart.Close = CreateFrame("Button", nil, chart, "UIPanelCloseButton")
	chart.Close:SetPoint("TOPRIGHT", -2, -2)
	chart.Close:SetScript("OnClick", onClose)

	chart.Lines = ns.CreateLineChart(chart, {
		FormatValue = function(value)
			return ns.FormatMoney(Round(value))
		end,
		-- e.g. "Sold Wednesday, December 2, 2026 at 14:05"
		AddTooltipLines = function(tooltip, point)
			local title = ns.KIND_LABELS[point.series] .. " " .. ns.FormatDate(point.time) .. date(" at %H:%M", point.time)
			GameTooltip_SetTitle(tooltip, title, point.color)
			GameTooltip_AddNormalLine(tooltip, ns.FormatMoney(Round(point.value)) .. " each")
		end,
		labelValues = true,
	})
	chart.Lines:SetPoint("TOPLEFT", 4, -40)
	chart.Lines:SetPoint("BOTTOMRIGHT", -4, 4)

	function chart:SetItem(item)
		chart.Icon:SetTexture(item.itemID and C_Item.GetItemIconByID(item.itemID))
		chart.Title:SetText(item.link or item.name)
		local points = {}
		for _, trade in ipairs(item.points) do
			points[#points + 1] = { time = trade.time, value = trade.each, series = trade.kind, color = ns.KIND_COLORS[trade.kind] }
		end
		chart.Lines:SetPoints(points)
	end

	return chart
end
