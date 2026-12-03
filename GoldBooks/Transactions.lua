local addonName, ns = ...

-- Records what each character buys and sells on the auction house.
--
-- GoldBooksDB.transactions, oldest first:
--   time       when it happened (sales: when the gold was taken from the mail)
--   character  key into GoldBooksDB.characters
--   kind       "buy" or "sell"
--   itemID     nil for a sale of an unknown item
--   item       item link, or just the name
--   quantity
--   price      copper paid, or received (after the cut, plus any deposit)
--   deposit    sales only: the deposit returned (nil for untracked older sales)
--   cut        old sales only, unused
-- GoldBooksDB.itemLinks[item name] = link, for items you've listed
-- GoldBooksDB.deposits[character key][day start] = copper paid in deposits

-- Gold made or spent. A returned deposit isn't earnings, so it's left out.
function ns.GetTradeAmount(transaction)
	if transaction.kind == "sell" then
		return transaction.price - (transaction.deposit or 0)
	end
	return transaction.price
end

-- Price of one.
function ns.GetTradeEach(transaction)
	return ns.GetTradeAmount(transaction) / transaction.quantity
end

local function Record(transaction)
	transaction.time = GetServerTime()
	transaction.character = ns.GetCurrentCharacterKey()
	local transactions = GoldBooksDB.transactions
	transactions[#transactions + 1] = transaction
	EventRegistry:TriggerEvent("GoldBooks.DataChanged")
end

-- Purchases ----------------------------------------------------------------------
-- Forever's auction house is buyout-only, so every PlaceBid is a purchase.

local pendingAuctions = {}

local function FindSearchResult(itemKey, auctionID)
	for index = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) do
		local result = C_AuctionHouse.GetItemSearchResultInfo(itemKey, index)
		if result and result.auctionID == auctionID then
			return result
		end
	end
end

hooksecurefunc(C_AuctionHouse, "PlaceBid", function(auctionID, price)
	local info = C_AuctionHouse.GetAuctionInfoByID(auctionID)
	if not info then
		return
	end
	local result = FindSearchResult(info.itemKey, auctionID)
	pendingAuctions[auctionID] = {
		kind = "buy",
		itemID = info.itemKey.itemID,
		item = info.itemLink or (result and result.itemLink),
		quantity = result and result.quantity or 1,
		price = price,
	}
end)

-- Commodities: priced by COMMODITY_PRICE_UPDATED, like Blizzard's buy dialog.

local commodityTotalPrice
local pendingCommodity

hooksecurefunc(C_AuctionHouse, "ConfirmCommoditiesPurchase", function(itemID, quantity)
	pendingCommodity = { kind = "buy", itemID = itemID, quantity = quantity, price = commodityTotalPrice }
end)

-- Listings ------------------------------------------------------------------------
-- Sale mail only names the item, so remember the link of everything listed.
-- Deposits are worked out like Blizzard's sell frame.

local pendingDeposit

local function OnPost(item)
	local itemName, itemLink = C_Item.GetItemName(item), C_Item.GetItemLink(item)
	if itemName and itemLink then
		GoldBooksDB.itemLinks[itemName] = itemLink
	end
end

hooksecurefunc(C_AuctionHouse, "PostItem", function(item, duration, quantity)
	OnPost(item)
	pendingDeposit = C_AuctionHouse.CalculateItemDeposit(item, duration, quantity)
end)
hooksecurefunc(C_AuctionHouse, "PostCommodity", function(item, duration, quantity)
	OnPost(item)
	pendingDeposit = C_AuctionHouse.CalculateCommodityDeposit(C_Item.GetItemID(item), duration, quantity)
end)

-- These characters' deposits paid since `since`: per day start, and in total.
function ns.GetDepositsPaid(keys, since)
	local byDay, total = {}, 0
	for _, key in ipairs(keys) do
		for day, paid in pairs(GoldBooksDB.deposits[key] or {}) do
			if day >= since then
				byDay[day] = (byDay[day] or 0) + paid
				total = total + paid
			end
		end
	end
	return byDay, total
end

-- From a listing, else from the game's item cache.
local function FindItemByName(itemName)
	local itemLink = GoldBooksDB.itemLinks[itemName] or select(2, C_Item.GetItemInfo(itemName))
	return itemLink, itemLink and C_Item.GetItemInfoInstant(itemLink)
end

-- Sales ----------------------------------------------------------------------------
-- A sale is recorded when its mail's gold is taken (MAIL_SUCCESS). Until the inbox
-- updates, Open All can take the same mail again, so the last one is remembered.

local pendingMail -- { identity, sale } while a take is in flight
local takenMail -- identity of the last mail taken

local function GetMailIdentity(index)
	local _, _, sender, subject, money = GetInboxHeaderInfo(index)
	return { index = index, sender = sender, subject = subject, money = money }
end

local function OnTakeMailMoney(index)
	if pendingMail then
		return -- the server takes one mail command at a time
	end
	local identity = GetMailIdentity(index)
	if identity.money == 0 or (takenMail and tCompare(takenMail, identity)) then
		return
	end
	local invoiceType, itemName, _, _, _, deposit, _, _, _, _, count = GetInboxInvoiceInfo(index)
	local sale
	if invoiceType == "seller" then
		local itemLink, itemID = FindItemByName(itemName)
		sale = {
			kind = "sell",
			itemID = itemID,
			item = itemLink or itemName,
			quantity = count,
			price = identity.money,
			deposit = deposit,
		}
	end
	pendingMail = { identity = identity, sale = sale }
end

hooksecurefunc("TakeInboxMoney", OnTakeMailMoney)
hooksecurefunc("AutoLootMailItem", OnTakeMailMoney)

-- Events ---------------------------------------------------------------------------

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("MAIL_SUCCESS")
eventFrame:RegisterEvent("MAIL_FAILED")
eventFrame:RegisterEvent("MAIL_CLOSED")
eventFrame:RegisterEvent("MAIL_INBOX_UPDATE")
eventFrame:RegisterEvent("AUCTION_HOUSE_AUCTION_CREATED")
eventFrame:RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED")
eventFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")
eventFrame:RegisterEvent("COMMODITY_PRICE_UPDATED")
eventFrame:RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED")
eventFrame:RegisterEvent("COMMODITY_PURCHASE_FAILED")

eventFrame:SetScript("OnEvent", function(_, event, ...)
	if event == "MAIL_SUCCESS" then
		if pendingMail then
			takenMail = pendingMail.identity
			if pendingMail.sale then
				Record(pendingMail.sale)
			end
			pendingMail = nil
		end
	elseif event == "MAIL_INBOX_UPDATE" then
		takenMail = nil
	elseif event == "MAIL_FAILED" or event == "MAIL_CLOSED" then
		pendingMail, takenMail = nil, nil
	elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
		-- Posting several of an item makes several auctions; the deposit covers all.
		if pendingDeposit and pendingDeposit > 0 then
			local days = GetOrCreateTableEntry(GoldBooksDB.deposits, ns.GetCurrentCharacterKey())
			local day = ns.GetDayStart(GetServerTime())
			days[day] = (days[day] or 0) + pendingDeposit
			EventRegistry:TriggerEvent("GoldBooks.MoneyChanged") -- only the Tracker shows deposits
		end
		pendingDeposit = nil
	elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
		local auctionID = ...
		local purchase = pendingAuctions[auctionID]
		if purchase then
			pendingAuctions[auctionID] = nil
			Record(purchase)
		end
	elseif event == "AUCTION_HOUSE_CLOSED" then
		wipe(pendingAuctions)
		pendingCommodity, commodityTotalPrice, pendingDeposit = nil, nil, nil
	elseif event == "COMMODITY_PRICE_UPDATED" then
		local _, totalPrice = ...
		commodityTotalPrice = totalPrice
	elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
		if pendingCommodity and pendingCommodity.price then
			local _, itemLink = C_Item.GetItemInfo(pendingCommodity.itemID)
			pendingCommodity.item = itemLink
			Record(pendingCommodity)
		end
		pendingCommodity = nil
	elseif event == "COMMODITY_PURCHASE_FAILED" then
		pendingCommodity = nil
	end
end)
