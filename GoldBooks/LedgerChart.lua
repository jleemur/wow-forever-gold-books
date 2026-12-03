local addonName, ns = ...

-- The ledger's charts.
--
-- ns.CreateLineChart(parent, options): points fill the plot, with round values up
-- the side and days along the bottom; hovering shows the nearest point's tooltip.
--   options.FormatValue(value), options.AddTooltipLines(tooltip, point)
-- chart:SetPoints(points, reference) draws { time, value, series, color, marked } oldest first.
-- marked = false hides a point's dot and tooltip.
-- reference = { value, color } adds a dashed line across the plot at that value.
--
-- ns.CreatePriceChart(parent, onClose): one item's price of one per trade (sales
-- after the auction house's cut), plus Auctionator's latest price after the cut.
-- Trades of the same kind and price that follow within a minute (like mail taken
-- with Open All) share one dot.
-- chart:SetItem({ name, link, itemID, points = { time, each, kind, quantity } oldest first })

local DOT_SIZE = 8
local DASH_LENGTH, DASH_GAP = 6, 4
local MAX_DOTS = 60 -- more points are drawn as lines only
-- Keeps dots off the plot's edges.
local INSET_X, INSET_Y = 16, 8
-- At most this many gaps between value labels, each a 1, 2 or 5 step (times a power of ten).
local MAX_VALUE_GAPS = 5
local VALUE_STEPS = { 1, 2, 5, 10 }
-- At most this many day labels, using the shortest step that fits.
local MAX_TIME_LABELS = 6
local DAY_STEPS = { 1, 2, 7, 14, 30, 61, 91, 182, 365 }
local LONG_SPAN = 180 * SECONDS_PER_DAY -- longer spans are labeled by month and year
local GROUP_SECONDS = 60 -- price chart: same-price trades this close share a dot
-- Auction houses keep part of a sale: faction ones 5% (the chart assumes these), neutral 15%.
local FACTION_CUT, NEUTRAL_CUT = 0.05, 0.15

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
	plot:SetPoint("TOPLEFT", 110, -6) -- room for the value labels
	plot:SetPoint("BOTTOMRIGHT", -16, 22) -- room for the dates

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

	local shownPoints, shownReference = {} -- for redrawing on resize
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

		local width, height = plot:GetSize()
		if #points == 0 or width == 0 or height == 0 then
			return -- nothing to draw, or not laid out yet
		end

		local firstTime, lastTime = points[1].time, points[#points].time
		local lowest, highest = math.huge, -math.huge
		for _, point in ipairs(points) do
			lowest, highest = math.min(lowest, point.value), math.max(highest, point.value)
		end
		if reference then
			lowest, highest = math.min(lowest, reference.value), math.max(highest, reference.value)
		end
		local bottom, top, step = GetValueAxis(lowest, highest)

		local function GetX(time)
			if lastTime == firstTime then
				return width / 2
			end
			return INSET_X + (time - firstTime) / (lastTime - firstTime) * (width - 2 * INSET_X)
		end
		local function GetY(value)
			return INSET_Y + (value - bottom) / (top - bottom) * (height - 2 * INSET_Y)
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

		-- Round values up the side with faint lines across, days below.
		for value = bottom, top + step / 2, step do
			local y = GetY(value)
			local label = valueLabels:Acquire()
			label:SetPoint("RIGHT", plot, "BOTTOMLEFT", -6, y)
			label:SetText(options.FormatValue(value))
			label:Show()
			local gridLine = gridLines:Acquire()
			gridLine:SetHeight(1)
			gridLine:SetPoint("LEFT", plot, "BOTTOMLEFT", 0, y)
			gridLine:SetPoint("RIGHT", plot, "BOTTOMRIGHT", 0, y)
			gridLine:SetColorTexture(1, 1, 1, 0.08)
			gridLine:Show()
		end
		local longSpan = lastTime - firstTime > LONG_SPAN
		local labelTimes = GetTimeLabels(firstTime, lastTime)
		if #labelTimes == 0 then
			labelTimes[1] = firstTime
		end
		for _, labelTime in ipairs(labelTimes) do
			local label = timeLabels:Acquire()
			label:SetPoint("TOP", plot, "BOTTOMLEFT", GetX(labelTime), -4)
			label:SetText(longSpan and date("%b %Y", labelTime) or ns.FormatDay(labelTime))
			label:Show()
		end

		local showDots = #points <= MAX_DOTS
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
		end
	end

	plot:SetScript("OnSizeChanged", function()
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

-- What selling at this price brings in.
local function AfterCut(copper, cut)
	return Round(copper * (1 - cut))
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

	-- Shows or hides the dashed line, e.g. "Auctionator 19s, last scanned Today" (after
	-- the cut; hover for Auctionator's own price). GoldBooksDB.ledger.hideAuctionator:
	-- true while unchecked.
	chart.Auctionator = CreateFrame("CheckButton", nil, chart, "UICheckButtonTemplate")
	chart.Auctionator:SetSize(24, 24)
	chart.Auctionator.Text:SetFontObject("GameFontHighlightSmall")
	chart.Auctionator.Text:ClearAllPoints()
	chart.Auctionator.Text:SetPoint("RIGHT", chart.Close, "LEFT", -4, 0)
	chart.Auctionator:SetPoint("RIGHT", chart.Auctionator.Text, "LEFT", 0, 0)
	chart.Auctionator:SetScript("OnClick", function(self)
		PlaySound(self:GetChecked() and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
		GoldBooksDB.ledger.hideAuctionator = not self:GetChecked() or nil
		chart:SetItem(chart.item)
	end)
	chart.Auctionator:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
		GameTooltip_SetTitle(GameTooltip, "Auctionator")
		local price = chart.auctionatorPrice
		GameTooltip_AddHighlightLine(GameTooltip, "Price: " .. ns.FormatMoney(price))
		GameTooltip_AddHighlightLine(GameTooltip, format("%d%% cut: %s", FACTION_CUT * 100, ns.FormatMoney(AfterCut(price, FACTION_CUT))))
		GameTooltip_AddHighlightLine(GameTooltip, format("%d%% cut (neutral): %s", NEUTRAL_CUT * 100, ns.FormatMoney(AfterCut(price, NEUTRAL_CUT))))
		GameTooltip:Show()
	end)
	chart.Auctionator:SetScript("OnLeave", GameTooltip_Hide)

	chart.Lines = ns.CreateLineChart(chart, {
		FormatValue = function(value)
			return ns.FormatMoney(Round(value))
		end,
		-- e.g. "Sold Dec 2, 2026 at 14:05", "18c each x 10", "Total: 1s 80c"
		AddTooltipLines = function(tooltip, point)
			local title = ns.KIND_LABELS[point.series] .. " " .. ns.FormatDate(point.time) .. date(" at %H:%M", point.time)
			GameTooltip_SetTitle(tooltip, title, point.color)
			if point.quantity > 1 then
				GameTooltip_AddHighlightLine(tooltip, ns.FormatMoney(Round(point.value)) .. " each x " .. BreakUpLargeNumbers(point.quantity))
			end
			GameTooltip_AddHighlightLine(tooltip, "Total: " .. ns.FormatMoney(Round(point.total)))
		end,
	})
	chart.Lines:SetPoint("TOPLEFT", 4, -36)
	chart.Lines:SetPoint("BOTTOMRIGHT", -4, 4)

	function chart:SetItem(item)
		chart.item = item
		chart.Item.Icon:SetTexture(item.itemID and C_Item.GetItemIconByID(item.itemID))
		chart.Item.Title:SetText(item.link or item.name)
		chart.Item:SetWidth(26 + chart.Item.Title:GetStringWidth())

		local points, groups = {}, {} -- groups[kind .. price]: the newest point at that price
		for _, trade in ipairs(item.points) do
			local key = trade.kind .. Round(trade.each)
			local point = groups[key]
			if point and trade.time - point.lastTime < GROUP_SECONDS then
				point.quantity = point.quantity + trade.quantity
				point.total = point.total + trade.each * trade.quantity
				point.lastTime = trade.time
			else
				point = {
					time = trade.time,
					lastTime = trade.time,
					value = trade.each,
					series = trade.kind,
					color = ns.KIND_COLORS[trade.kind],
					quantity = trade.quantity,
					total = trade.each * trade.quantity,
				}
				points[#points + 1] = point
				groups[key] = point
			end
		end

		local price, age = GetAuctionatorPrice(item.itemID)
		local afterCut = price and AfterCut(price, FACTION_CUT)
		local shown = price and not GoldBooksDB.ledger.hideAuctionator
		chart.auctionatorPrice = price
		chart.Auctionator:SetShown(price ~= nil)
		if price then
			local text = GRAY_FONT_COLOR:WrapTextInColorCode("Auctionator") .. " " .. ns.FormatMoney(afterCut)
			if age then
				text = text .. ", last scanned " .. FormatScanDay(age)
			end
			chart.Auctionator.Text:SetText(text)
			chart.Auctionator:SetChecked(shown)
			chart.Auctionator:SetHitRectInsets(0, -chart.Auctionator.Text:GetStringWidth(), 0, 0)
		end
		chart.Lines:SetPoints(points, shown and { value = afterCut, color = GRAY_FONT_COLOR } or nil)
	end

	return chart
end
