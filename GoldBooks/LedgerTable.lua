local addonName, ns = ...

-- The ledger's sortable table, styled like the auction house's.
--
-- ns.CreateLedgerTable(parent, options):
--   columns   { key, label, width, justify, icon, money, signed, alphabetical,
--             text(entry), value(entry) }. One column has no width and fills the rest.
--             text is shown (icon columns also return the item ID), value sorts.
--   sortKey, descending, SetTooltip(tooltip, entry), GetColor(entry), OnClick(entry)
-- table:SetEntries(entries, emptyMessage) sorts in place and shows them.

local HEADER_HEIGHT = 19
local SCROLLBAR_SPACE = 24
local CELL_PADDING = 8 -- matches the header button's text inset

-- Each column's edges, from the left before the filling column, from the right after.
local function GetEdges(columns)
	local fill
	for index, column in ipairs(columns) do
		if not column.width then
			fill = index
		end
	end
	assert(fill, "One ledger column must fill the remaining width.")

	local edges = {}
	local fromLeft = 0
	for index = 1, fill - 1 do
		local width = columns[index].width
		edges[index] = { left = { "LEFT", fromLeft }, right = { "LEFT", fromLeft + width } }
		fromLeft = fromLeft + width
	end
	local fromRight = 0
	for index = #columns, fill + 1, -1 do
		local width = columns[index].width
		edges[index] = { left = { "RIGHT", -(fromRight + width) }, right = { "RIGHT", -fromRight } }
		fromRight = fromRight + width
	end
	edges[fill] = { left = { "LEFT", fromLeft }, right = { "RIGHT", -fromRight } }
	return edges
end

local function PlaceInColumn(region, container, edge, leftPadding, rightPadding)
	region:SetPoint("LEFT", container, edge.left[1], edge.left[2] + leftPadding, 0)
	region:SetPoint("RIGHT", container, edge.right[1], edge.right[2] - rightPadding, 0)
end

function ns.CreateLedgerTable(parent, options)
	local columns = options.columns
	local edges = GetEdges(columns)
	local sort = { key = options.sortKey, descending = options.descending }
	local tbl = {}
	local shownEntries, shownMessage = {}, ""

	-- Headers ---------------------------------------------------------------------

	local header = CreateFrame("Frame", nil, parent)
	header:SetPoint("TOPLEFT", 6, -6)
	header:SetPoint("TOPRIGHT", -6 - SCROLLBAR_SPACE, -6)
	header:SetHeight(HEADER_HEIGHT)

	local headerButtons = {}

	local function UpdateArrows()
		for key, button in pairs(headerButtons) do
			button.Arrow:SetShown(sort.key == key)
			-- The auction house's arrow, flipped when ascending.
			if sort.descending then
				button.Arrow:SetTexCoord(0, 1, 0, 1)
			else
				button.Arrow:SetTexCoord(0, 1, 1, 0)
			end
		end
	end

	for index, column in ipairs(columns) do
		local button = CreateFrame("Button", nil, header, "ColumnDisplayButtonShortTemplate")
		button:SetHeight(HEADER_HEIGHT)
		PlaceInColumn(button, header, edges[index], 0, 0)
		button:SetText(column.label)
		button.Arrow = button:CreateTexture(nil, "OVERLAY")
		button.Arrow:SetAtlas("auctionhouse-ui-sortarrow", true)
		local label = button:GetFontString()
		if column.money or column.justify == "RIGHT" then
			-- Right-aligned over numbers.
			label:ClearAllPoints()
			label:SetPoint("RIGHT", -CELL_PADDING, 0)
			button.Arrow:SetPoint("RIGHT", label, "LEFT", -3, 0)
		else
			button.Arrow:SetPoint("LEFT", label, "RIGHT", 3, 0)
		end
		button:SetScript("OnClick", function()
			if sort.key == column.key then
				sort.descending = not sort.descending
			else
				sort.key = column.key
				sort.descending = not column.alphabetical
			end
			PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
			tbl:SetEntries(shownEntries, shownMessage)
		end)
		headerButtons[column.key] = button
	end

	-- Rows ------------------------------------------------------------------------

	local function ShowTooltip(row)
		GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
		options.SetTooltip(GameTooltip, row.entry)
		GameTooltip:Show()
	end

	local function InitializeRow(row, entry)
		if not row.Cells then
			row.Background = row:CreateTexture(nil, "BACKGROUND")
			row.Background:SetAllPoints()
			local highlight = row:CreateTexture(nil, "HIGHLIGHT")
			highlight:SetAllPoints()
			highlight:SetColorTexture(1, 1, 1, 0.08)

			row.Cells = {}
			for index, column in ipairs(columns) do
				local cell
				if column.money then
					cell = ns.CreateMoneyDisplay(row)
				else
					cell = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
					cell:SetWordWrap(false)
					cell:SetJustifyH(column.justify or "LEFT")
				end
				if column.icon then
					cell.Icon = row:CreateTexture(nil, "ARTWORK")
					cell.Icon:SetSize(20, 20)
					cell.Icon:SetPoint("LEFT", row, edges[index].left[1], edges[index].left[2] + CELL_PADDING, 0)
					PlaceInColumn(cell, row, edges[index], CELL_PADDING + 26, CELL_PADDING)
				else
					PlaceInColumn(cell, row, edges[index], CELL_PADDING, CELL_PADDING)
				end
				row.Cells[column.key] = cell
			end

			row:SetScript("OnEnter", ShowTooltip)
			row:SetScript("OnLeave", GameTooltip_Hide)
			row:SetScript("OnClick", function(self)
				PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
				options.OnClick(self.entry)
			end)
		end

		row.entry = entry
		local r, g, b = options.GetColor(entry):GetRGB()
		row.Background:SetColorTexture(r, g, b, 0.12)

		for _, column in ipairs(columns) do
			local cell = row.Cells[column.key]
			local text, itemID = column.text(entry)
			if column.money then
				cell:SetShown(text ~= nil)
				if text then
					cell:SetMoney(text, column.signed)
				end
			else
				cell:SetText(text or "")
			end
			if column.icon then
				cell.Icon:SetTexture(itemID and C_Item.GetItemIconByID(itemID))
			end
		end
	end

	local list = ns.CreateScrollList(parent, InitializeRow, "Button")
	list:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -2)
	list:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -6 - SCROLLBAR_SPACE, 6)

	-- Sorting ---------------------------------------------------------------------

	local function SortEntries(entries)
		local column = FindValueInTableIf(columns, function(candidate)
			return candidate.key == sort.key
		end)
		-- Sort values computed once; ties keep their original order.
		local values, order = {}, {}
		for index, entry in ipairs(entries) do
			values[entry], order[entry] = column.value(entry), index
		end
		table.sort(entries, function(a, b)
			local aValue, bValue = values[a], values[b]
			if aValue == bValue then
				return order[a] < order[b]
			elseif aValue == nil or bValue == nil then
				return bValue == nil -- missing values last
			elseif sort.descending then
				return aValue > bValue
			end
			return aValue < bValue
		end)
	end

	function tbl:SetEntries(entries, emptyMessage)
		shownEntries, shownMessage = entries, emptyMessage
		SortEntries(entries)
		UpdateArrows()
		list:SetEntries(entries, emptyMessage)
	end

	return tbl
end
