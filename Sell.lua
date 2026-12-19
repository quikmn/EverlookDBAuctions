-- EverlookDB Auctions: selling.
--   Quick sell   a tab on the auction house (named apart from Blizzard's own Sell tab) with everything in your bags you can sell on the left, a post panel
--                (quantity, unit price, total, duration, deposit, 30-day price chart) and the live auctions for the
--                picked item, and your own auctions with a Cancel button each. Each item's last price, quantity
--                and duration are remembered. Right-click an item to make it a favourite (kept at the top);
--                Shift+right-click hides it.
--   Price        the cheapest auction someone else has up, lowered by your undercut (1 silver unless you set
--                another, in the tab or with /eah undercut). Your own auctions are matched, never undercut. When
--                nobody else is selling, your last price for the item, or else the usual price at the last
--                full scan.
--   Your auctions  each is checked against the live auctions and marked Undercut when someone else is cheaper.
--   Blizzard's own Sell tab gets the same undercut when you pick an auction in its list.
-- Every post and every cancel is one click of yours on one button: nothing is posted or cancelled on its own.
-- Sellers, bidders and other players are never read into anything kept.

local _, ns = ...
local UI, T = ns.UI, ns.T
local AH = C_AuctionHouse or {}
local money, num = ns.money, ns.num
local C_MUTE = UI.hex(T.mute)

local SORTS = { { sortOrder = 0, reverseSort = false } }   -- by price (Enum.AuctionHouseSortOrder.Price)
-- WoW Forever's auction lengths: 1 = 2 hours, 2 = 8 hours, 3 = 24 hours (not retail's 12, 24 and 48)
local DURATIONS = { { 1, "2h" }, { 2, "8h" }, { 3, "24h" } }
local BAG_ROW, LIST_ROW = 26, 22
local SPARK_PITCH, SPARK_H = 4, 12   -- the 30-day chart: a 3 px bar every 4 px, at most 12 px tall
local CHECK_AGAIN = 120          -- seconds before an item's live auctions are looked up again for Your auctions

local S = { groups = {}, mode = "all", filter = "", view = "cur", owned = {} }

-- Calls an API function that might not exist in this client, or might error: the result, or nil.
local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  local okCall, a, b = pcall(fn, ...)
  if okCall then return a, b end
  return nil
end
ns.try = try

-- Values the game hides from addons count as unknown.
local function okv(v)
  if ns.ok then return ns.ok(v) end
  return v
end

local function clamp(n, lo, hi) return math.max(lo, math.min(hi, n)) end

---------------------------------------------------------------------------------------------------------------------
-- Settings: db.sell = { duration, memory = { [item key] = { p = unit price, d = duration, q = quantity, at } },
-- fav = { [key] = true }, hidden = { [key] = true } }. db.undercut is shared with /eah undercut.

local MEMORY_DAYS = 180          -- an item's remembered price is forgotten after this long without a post

-- Drops remembered prices not used for MEMORY_DAYS (they would only grow the saved file). Returns how many went.
local function pruneMemory(memory, now)
  local gone = 0
  for k, m in pairs(memory) do
    if type(m) ~= "table" or (now - (m.at or 0)) > MEMORY_DAYS * 86400 then memory[k] = nil; gone = gone + 1 end
  end
  return gone
end
ns.pruneSellMemory = pruneMemory

local function sdb()
  local db = ns.db()
  if not db then return nil end
  db.sell = db.sell or {}
  local s = db.sell
  s.memory = s.memory or {}
  s.fav = s.fav or {}
  s.hidden = s.hidden or {}
  if not S.pruned then
    S.pruned = true
    pruneMemory(s.memory, time())
  end
  -- Up to 0.35.7 duration 1 was labelled 12 hours, but here it is 2 hours: what was picked as "12h" becomes 8 hours
  if not s.durFixed then
    s.durFixed = true
    if s.duration == 1 then s.duration = 2 end
    for _, m in pairs(s.memory) do if type(m) == "table" and m.d == 1 then m.d = 2 end end
    local rs = ns.sellRules and ns.sellRules.store and ns.sellRules.store(db)
    if rs then
      for _, r in ipairs(rs.list or {}) do if r.duration == 1 then r.duration = 2 end end
      if rs.base and rs.base.duration == 1 then rs.base.duration = 2 end
    end
  end
  return s
end
ns.sellSettings = sdb

---------------------------------------------------------------------------------------------------------------------
-- Prices

-- "1g50s", "75s", "20c", "1g" -> copper
local function parseMoney(text)
  local total, any = 0, false
  for n, unit in text:gmatch("(%d+)%s*([gsc])") do
    total = total + tonumber(n) * (unit == "g" and 10000 or unit == "s" and 100 or 1)
    any = true
  end
  return any and total or nil
end
ns.parseMoney = parseMoney

-- The undercut setting: { copper = n } or { pct = n }. Default 1 silver.
local function undercut()
  local db = ns.db()
  return db and db.undercut or { copper = 100 }
end

-- 1g50s style, for the undercut box
local function shortMoney(c)
  local g, s, cc = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local out = (g > 0 and g .. "g" or "") .. (s > 0 and s .. "s" or "") .. (cc > 0 and cc .. "c" or "")
  return out ~= "" and out or "0"
end

local function undercutShort()
  local u = undercut()
  if u.pct then return u.pct .. "%" end
  return shortMoney(u.copper or 0)
end

local function undercutText()
  local u = undercut()
  if u.pct then return u.pct .. "%" end
  if (u.copper or 0) == 0 then return "none (match the cheapest)" end
  return money(u.copper)
end

-- Sets the undercut from "1s", "50c", "1g", "5%" or "0". Returns true, or false and why.
local function setUndercut(arg)
  local db = ns.db()
  if not db then return false, "not loaded yet" end
  arg = (arg or ""):lower():gsub("%s+", "")
  local pct = tonumber(arg:match("^(%d+%.?%d*)%%$") or "")
  if pct and pct < 100 then
    db.undercut = { pct = pct }
  elseif arg == "0" then
    db.undercut = { copper = 0 }
  else
    -- only gold, silver and copper amounts: "1.5s" or "1s banana" are not quietly read as 5s or 1s
    local copper = arg:gsub("%d+[gsc]", "") == "" and parseMoney(arg) or nil
    if not copper then return false, ("\"%s\" isn't an undercut. Use 1s, 50c, 1g, 5%% or 0, for example /eah undercut 1c."):format(arg) end
    db.undercut = { copper = copper }
  end
  return true
end
ns.setUndercut, ns.undercutShort = setUndercut, undercutShort

-- The smallest price step this auction house takes: copper when C_AuctionHouse.SupportsCopperValues() says so
-- (WoW Forever does, for items and stackable goods alike: Blizzard's own sell frame asks the same function), else
-- whole silver.
local function priceStep()
  local f = AH.SupportsCopperValues
  if type(f) == "function" then
    local okCall, v = pcall(f)
    if okCall and v then return 1 end
  end
  return 100
end
ns.priceStep = priceStep

local scanTrusted   -- defined below
local function roundPrice(copper)
  local step = priceStep()
  return math.max(step, math.floor(copper / step) * step)
end

-- A full scan's price is only a suggestion when it saw at least 3 auctions in the last 3 days: one listing (a troll
-- at 2s for a 50g item) or a week-old price is no "usual price".
scanTrusted = function(n, at)
  return (n or 0) >= 3 and at ~= nil and time() - at <= 3 * 86400
end

-- The price to post at when someone else's cheapest auction is `p`.
local function undercutPrice(p)
  local u = undercut()
  local step = priceStep()
  local new
  if u.pct then
    new = p * (1 - u.pct / 100)
  else
    new = p - (u.copper or 100)
    -- a fixed undercut never takes more than 5% off: 1s under an 80c auction would be 1c (it once was)
    if p - new > p * 0.05 then new = p - step end
  end
  new = math.floor(new / step) * step
  local wantsBelow = u.pct and u.pct > 0 or (u.copper or 0) > 0
  if wantsBelow and new >= p then new = math.floor((p - 1) / step) * step end
  return math.max(step, new)
end
ns.undercutPrice = undercutPrice

-- How the suggested price relates to the cheapest auction: "1c under the cheapest auction, 1s 21c."
local function underText(cheapest, what)
  local u = undercut()
  what = what or "the cheapest auction"
  if (u.pct and u.pct == 0) or (not u.pct and (u.copper or 0) == 0) then
    return ("Matches %s, %s."):format(what, money(cheapest))
  end
  -- the real gap (a fixed undercut over 5% of the price is cut to one step)
  local gap = cheapest - undercutPrice(cheapest)
  return ("%s under %s, %s."):format(u.pct and (u.pct .. "%") or money(gap), what, money(cheapest))
end
ns.underText = underText

-- The short line under Quantity: only for commodities (stackable goods on this auction house), which go up as one
-- listing that buyers take any amount of. Other items go up as that many auctions of one, as the Post button says.
local function qtyNote(commodity, qty)
  if not commodity or not qty or qty < 1 then return "" end
  return "Buyers can buy any amount."
end
ns.sellQtyNote = qtyNote

-- The price for a click on a row of Current auctions: your undercut under it, or the same price when it's your own
-- auction (you never undercut yourself). Returns the price and the line saying where it comes from.
local function rowPrice(r)
  if r.others == 0 then
    return roundPrice(r.unit), ("Matches your auction, %s."):format(money(r.unit))
  end
  return undercutPrice(r.unit), underText(r.unit, "the auction you picked")
end
ns.sellRowPrice = rowPrice

-- A deposit bigger than the sale brings: what to say, or nil. vendorTotal is what a vendor pays for the same amount.
local function depositWarning(deposit, total, vendorTotal)
  if not deposit or deposit <= 0 or not total or total <= 0 or deposit <= total then return nil end
  local out = ("The deposit (%s) is more than this sells for (%s). If it doesn't sell you lose %s."):format(
    money(deposit), money(total), money(deposit))
  if vendorTotal and vendorTotal > total then
    return out .. (" A vendor pays %s for them."):format(money(vendorTotal))
  end
  return out .. " Selling more at once spreads the deposit."
end
ns.depositWarning = depositWarning

-- Said after the undercut is set: when this auction house only takes whole silver, a copper undercut can't be exact.
local function stepNote()
  local u = undercut()
  if priceStep() > 1 and not u.pct and (u.copper or 0) % 100 ~= 0 then
    return " (this auction house only takes whole silver, so prices round down to it)"
  end
  return ""
end

-- The last full scan's numbers for the item at `loc` (its random-stat version when it has one).
local function scanRow(loc)
  if not loc or not loc:IsValid() then return nil end
  local id = C_Item.GetItemID(loc)
  local link = C_Item.GetItemLink(loc)
  if not id then return nil end
  local key = ns.variantOf(id, link) or (id .. ":0")
  return ns.latestRow(key)
end

---------------------------------------------------------------------------------------------------------------------
-- Blizzard's own Sell tab: the same undercut when you pick an auction in its list, and the scan price when nobody
-- is selling.

-- Nobody is selling it right now: fill in the scan's usual price (only over Blizzard's default guess).
local function fallback(frame, commodity)
  local loc = frame:GetItem()
  if not loc or not loc:IsValid() then return end
  if frame.PriceInput:GetAmount() ~= frame:GetDefaultPrice() then return end
  local n, full
  if commodity then
    local id = C_Item.GetItemID(loc)
    n, full = AH.GetNumCommoditySearchResults(id), AH.HasFullCommoditySearchResults(id)
  else
    local key = frame.listDisplayedItemKey
    if not key then return end
    n, full = AH.GetNumItemSearchResults(key), AH.HasFullItemSearchResults(key)
  end
  if (n or 0) > 0 or not full then return end
  local row = scanRow(loc)
  local p = row and (row.med or row.low)
  if p and scanTrusted(row.n, row.at) then frame.PriceInput:SetAmount(roundPrice(p)) end
end

-- A row of Blizzard's Sell tab list that is only your own auctions (no one else at that price).
local function onlyMine(r)
  local own, qty = okv(r.numOwnerItems), okv(r.quantity)
  if type(own) == "number" and type(qty) == "number" then return own > 0 and own >= qty end
  return okv(r.containsOwnerItem) == true or okv(r.containsAccountItem) == true
end

-- The cheapest auction listed for what's on Blizzard's Sell tab: its price, and whether it is only yours.
local function cheapestListed(frame, commodity, loc)
  local r
  if commodity then
    local id = C_Item.GetItemID(loc)
    if not id or (AH.GetNumCommoditySearchResults and (AH.GetNumCommoditySearchResults(id) or 0) == 0) then return nil end
    r = try(AH.GetCommoditySearchResultInfo, id, 1)
  else
    local key = frame.listDisplayedItemKey
    if not key or (AH.GetNumItemSearchResults and (AH.GetNumItemSearchResults(key) or 0) == 0) then return nil end
    r = try(AH.GetItemSearchResultInfo, key, 1)
  end
  if type(r) ~= "table" then return nil end
  local p = okv(commodity and r.unitPrice or r.buyoutAmount)
  if type(p) ~= "number" or p <= 0 then return nil end
  return p, onlyMine(r)
end

-- An item just put on Blizzard's Sell tab: its price starts at your undercut under the cheapest auction (matched
-- when that cheapest one is only yours), instead of Blizzard's same-as-cheapest. Once per item put there: a price you
-- type or a row you click afterwards is left alone.
local function itemTag(loc)
  local guid = C_Item.GetItemGUID and try(C_Item.GetItemGUID, loc)
  if guid then return guid end
  local okCall, bag, slot = pcall(loc.GetBagAndSlot, loc)
  return tostring(C_Item.GetItemID(loc)) .. ":" .. tostring(okCall and bag) .. ":" .. tostring(okCall and slot)
end
local function startUndercut(frame, commodity)
  local loc = frame:GetItem()
  if not loc or not loc:IsValid() then frame.edbUndercutFor = nil; return end
  local tag = itemTag(loc)
  if frame.edbUndercutFor == tag then return end
  local p, mine = cheapestListed(frame, commodity, loc)
  if not p then return end                       -- results not in yet: try again on the next update
  frame.edbUndercutFor = tag
  local now = frame.PriceInput:GetAmount()
  local default = frame.GetDefaultPrice and frame:GetDefaultPrice()
  if now ~= p and now ~= default then return end  -- not Blizzard's own pick: someone typed it
  local want = mine and roundPrice(p) or undercutPrice(p)
  if want ~= now then frame.PriceInput:SetAmount(want) end
end
ns.sellStartUndercut = startUndercut

-- Blizzard's Sell tab: the deposit warning, in a line of ours under its Post button.
local function blizzardDepositLine(frame)
  if not frame.edbDepositLine then
    local anchor = frame.PostButton
    if not anchor then return end
    local fs = frame:CreateFontString(nil, "OVERLAY", "GameFontRedSmall")
    fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", -74, -10)
    fs:SetWidth(330)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(true)
    frame.edbDepositLine = fs
  end
  local text
  local loc = frame:GetItem()
  if loc and loc:IsValid() then
    local deposit, total = frame:GetDepositAmount(), frame:GetTotalPrice()
    local qty = frame.GetQuantity and frame:GetQuantity() or 1
    local id = C_Item.GetItemID(loc)
    local sell = id and select(11, C_Item.GetItemInfo(id))
    text = depositWarning(deposit, total, (sell or 0) * qty)
  end
  frame.edbDepositLine:SetText(text or "")
end

-- Watch one post for a few seconds: the auction house answers with "auction created" or an error line. A refusal
-- is said in chat (the game only flashes it, and Blizzard's frame has already put the item back in your bags).
local postWatch = CreateFrame("Frame")
local watchingUntil = 0
local function stopWatch() watchingUntil = 0; postWatch:UnregisterAllEvents() end
postWatch:SetScript("OnEvent", function(_, event, a1, a2)
  if GetTime() > watchingUntil then stopWatch(); return end
  if event == "AUCTION_HOUSE_AUCTION_CREATED" or event == "AUCTION_HOUSE_AUCTIONS_CREATED" then stopWatch(); return end
  if event == "UI_ERROR_MESSAGE" or event == "AUCTION_HOUSE_POST_ERROR" then
    local msg = type(a2) == "string" and a2 or (type(a1) == "string" and a1) or nil
    msg = okv(msg)
    stopWatch()
    local text = "the auction house refused that post" .. (msg and (": " .. msg) or "") ..
      ". The item is back in your bags; wait a moment and post it again."
    print("|cffffd100EverlookDB Auctions|r: " .. text)
    S.lastPostError = { at = time(), msg = msg }
  end
end)
function ns.watchPost()
  if ns.ahq then ns.ahq.holdForPost(4) end
  watchingUntil = GetTime() + 5
  for _, e in ipairs({ "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_AUCTIONS_CREATED", "UI_ERROR_MESSAGE", "AUCTION_HOUSE_POST_ERROR" }) do
    pcall(postWatch.RegisterEvent, postWatch, e)
  end
end

local function hookSellFrames()
  local ah = _G.AuctionHouseFrame
  if S.hooked or not ah or not ah.ItemSellFrame or not ah.CommoditiesSellFrame then return end
  S.hooked = true
  local items, goods = ah.ItemSellFrame, ah.CommoditiesSellFrame

  -- (a price the game hides, or a row without one, leaves Blizzard's own price alone)
  -- a row with your auction and someone else's at that price is still undercut; only a row of yours alone is matched
  hooksecurefunc(items, "OnSearchResultSelected", function(self, r)
    local p = type(r) == "table" and okv(r.buyoutAmount)
    if type(p) ~= "number" or r == self.noneAvailableEntry then return end
    pcall(function() self.PriceInput:SetAmount(onlyMine(r) and roundPrice(p) or undercutPrice(p)) end)
  end)
  hooksecurefunc(goods, "OnAuctionSelected", function(self, r)
    local p = type(r) == "table" and okv(r.unitPrice)
    if type(p) ~= "number" then return end
    pcall(function() self.PriceInput:SetAmount(onlyMine(r) and roundPrice(p) or undercutPrice(p)) end)
  end)
  -- posting: our searches hold off, and a refused post says why instead of the item silently going back to the bags
  for _, fr in ipairs({ items, goods }) do
    if fr.PostItem then hooksecurefunc(fr, "PostItem", function() pcall(ns.watchPost) end) end
    if fr.ConfirmPost then hooksecurefunc(fr, "ConfirmPost", function() pcall(ns.watchPost) end) end
  end
  if ah.SetPostItem then
    hooksecurefunc(ah, "SetPostItem", function() if ns.ahq then ns.ahq.holdForPost(2) end end)
  end
  hooksecurefunc(items, "UpdatePriceSelection", function(self) pcall(fallback, self, false); pcall(startUndercut, self, false) end)
  hooksecurefunc(goods, "UpdatePriceSelection", function(self) pcall(fallback, self, true); pcall(startUndercut, self, true) end)
  -- a red line under Post when the deposit is more than the sale brings
  for _, fr in ipairs({ items, goods }) do
    if fr.UpdateDeposit then hooksecurefunc(fr, "UpdateDeposit", function(self) pcall(blizzardDepositLine, self) end) end
    if fr.UpdateTotalPrice then hooksecurefunc(fr, "UpdateTotalPrice", function(self) pcall(blizzardDepositLine, self) end) end
  end
end

-- Blizzard greys out Create Auction while the auction house is busy (a price scan, a search) and only checks again
-- when the item, price or quantity changes, so the button stayed grey after the scan until the item was put back.
-- Once the auction house is free again, ask the open Sell tab to check its button once more.
local function stuckPostFrames()
  local ah = _G.AuctionHouseFrame
  if not (ah and ah.IsShown and ah:IsShown()) then return {} end
  local out = {}
  for _, k in ipairs({ "ItemSellFrame", "CommoditiesSellFrame" }) do
    local fr = ah[k]
    if fr and fr.IsVisible and fr:IsVisible() and fr.UpdatePostState and fr.PostButton and fr.GetItem then
      local okItem, loc = pcall(fr.GetItem, fr)
      local okOn, on = pcall(fr.PostButton.IsEnabled, fr.PostButton)
      if okItem and loc and okOn and not on then out[#out + 1] = fr end
    end
  end
  return out
end
local function ahFree()
  if ns.scanning and ns.scanning() then return false end
  local f = AH.IsThrottledMessageSystemReady
  if type(f) ~= "function" then return true end
  local okCall, r = pcall(f)
  return not okCall or r ~= false
end
function S.recheckPost()
  if not ahFree() then return end
  for _, fr in ipairs(stuckPostFrames()) do pcall(fr.UpdatePostState, fr) end
  -- Your bags was read while the auction house was busy (a price update): the game then refuses most items, so read
  -- the bags again now that it's free (0.36.3: only a few items listed, a 95g pattern missing, after a price update)
  if S.readWhileBusy and S.refreshBags then S.refreshBags() end
end
do
  local watch, wasBusy, elapsed = CreateFrame("Frame"), false, 0
  pcall(watch.RegisterEvent, watch, "AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
  watch:SetScript("OnEvent", function() C_Timer.After(0.2, S.recheckPost) end)
  -- the end of a price scan sends no event Blizzard listens to: look twice a second while the auction house is open
  watch:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 0.5 then return end
    elapsed = 0
    local ah = _G.AuctionHouseFrame
    if not (ah and ah.IsShown and ah:IsShown()) then wasBusy = false; return end
    local busy = not ahFree()
    if wasBusy and not busy then S.recheckPost(); C_Timer.After(1, S.recheckPost) end
    wasBusy = busy
  end)
end
ns.recheckPost = function() S.recheckPost() end
ns.sellState = S   -- tests

---------------------------------------------------------------------------------------------------------------------
-- Your bags: everything you can sell here, one entry per item version, stacks added up

local function maxStack(id)
  local n = try(C_Item.GetItemMaxStackSizeByID, id)
  if n then return n end
  local info = { pcall(C_Item.GetItemInfo, id) }
  return (info[1] and info[9]) or 1
end

-- What an item in your bags goes for, for the bag list (and its order): the price a post would take from live auctions
-- checked in the last LIVE_LIST seconds, else your last price for it, else the scan's. Set below, once liveFor is.
local bagPrice
local LIVE_LIST = 30 * 60

local function collect()
  local s = sdb()
  local groups, byKey = {}, {}
  -- items left out, by name, with why: a search that finds nothing says so instead of "Nothing matches."
  local refused = {}
  S.readWhileBusy = not ahFree()
  for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do   -- the reagent bag (bag 5) too
    for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local name = info and info.hyperlink and info.hyperlink:match("%[(.-)%]")
      if info and info.itemID and info.isBound then
        if name then refused[name] = "soulbound" end
      elseif info and info.itemID then
        local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
        local okValid, valid = pcall(AH.IsSellItemValid, loc, false)
        if not (okValid and valid) and name then refused[name] = "refused" end
        if okValid and valid then
          local key = ns.variantOf(info.itemID, info.hyperlink) or (info.itemID .. ":0")
          local g = byKey[key]
          if not g then
            local row = ns.latestRow(key)
            g = {
              key = key, id = info.itemID, link = info.hyperlink, icon = info.iconFileID, quality = info.quality,
              name = info.hyperlink and info.hyperlink:match("%[(.-)%]") or ("item " .. info.itemID),
              count = 0, slots = {}, scan = row and (row.med or row.low), scanAt = row and row.at, scanN = row and row.n,
              scanShared = row and row.shared,
            }
            byKey[key] = g
            groups[#groups + 1] = g
          end
          g.count = g.count + (info.stackCount or 1)
          g.slots[#g.slots + 1] = { bag, slot }
        end
      end
    end
  end
  -- favourites first, then the most valuable, then by name
  local fav = s and s.fav or {}
  local mem = s and s.memory or {}
  local function value(g)
    local p = bagPrice(g, mem[g.key])
    return p and p * g.count
  end
  table.sort(groups, function(a, b)
    local fa, fb = fav[a.key] and 1 or 0, fav[b.key] and 1 or 0
    if fa ~= fb then return fa > fb end
    local va, vb = value(a), value(b)
    if va and vb and va ~= vb then return va > vb end
    if (va ~= nil) ~= (vb ~= nil) then return va ~= nil end
    return a.name < b.name
  end)
  S.groups = groups
  S.refused = refused
end

-- A bag slot that still holds this item version.
local function locate(g)
  for _, bs in ipairs(g.slots) do
    local loc = ItemLocation:CreateFromBagAndSlot(bs[1], bs[2])
    if loc:IsValid() and C_Item.GetItemID(loc) == g.id then
      local link = C_Item.GetItemLink(loc)
      if (ns.variantOf(g.id, link) or (g.id .. ":0")) == g.key then return loc end
    end
  end
end

local function ckey(k)
  return type(k) == "table" and ((k.itemID or 0) .. ":" .. (k.itemLevel or 0) .. ":" .. (k.itemSuffix or 0)) or nil
end

-- What the auction house needs to know about the picked item: where it is, commodity or not, its item key.
local function prepare(g)
  g.loc = locate(g)
  g.maxStack = maxStack(g.id)
  local status = g.loc and try(AH.GetItemCommodityStatus, g.loc)
  if status == 2 then g.commodity = true
  elseif status == 1 then g.commodity = false
  else g.commodity = g.maxStack > 1 end       -- not known yet: stackable things are commodities on this auction house
  -- the key from the item itself; a hand-made one (suffix 0) finds nothing for random-stat gear, so only plain items
  -- get one
  g.itemKey = (g.loc and try(AH.GetItemKeyFromItem, g.loc))
    or (g.key == g.id .. ":0" and try(AH.MakeItemKey, g.id, 0, 0, 0)) or nil
  g.ckey = ckey(g.itemKey)
  local info = ns.itemInfo and ns.itemInfo(g.id)
  g.vendor = info and info[9] or nil   -- nil: not loaded yet (shown as …), 0: vendors don't buy it
  g.de = ns.disenchantValue and ns.disenchantValue(g.id)
end

local function available(g)
  local n = g.loc and try(AH.GetAvailablePostCount, g.loc)
  return (n and n > 0) and n or g.count
end

---------------------------------------------------------------------------------------------------------------------
-- Live auctions, one item at a time, through the addon's one search queue (AHQuery.lua): it waits for Blizzard's own
-- searches, asks again when no answer comes, fetches every page, and says "no answer" instead of "nobody".
-- cache[ckey] = { rows = { { unit, qty, others (not yours), mine, left, band } }, full, lowestOther, lowestMine, at }
-- jobs[ckey] = the search out for it; failed[ckey] = when the auction house last gave no answer for it.

local Live = { cache = {}, byId = {}, jobs = {}, failed = {} }
local onLive          -- runs when an item's results came in (set further down)

local BAIT_UNITS, BAIT_SHARE, BAIT_PRICE = 2, 0.05, 0.6
local function summarize(e)
  table.sort(e.rows, function(a, b)
    if a.unit and b.unit then return a.unit < b.unit end
    return a.unit ~= nil and b.unit == nil
  end)
  local others = 0
  for _, r in ipairs(e.rows) do
    if r.unit then
      if r.others > 0 and not e.lowestOther then e.lowestOther = r.unit end
      if r.mine and not e.lowestMine then e.lowestMine = r.unit end
      others = others + r.others
    end
  end
  -- the median price per unit of everyone else's
  local acc = 0
  for _, r in ipairs(e.rows) do
    if r.unit and r.others > 0 then
      acc = acc + r.others
      if acc >= others / 2 then e.usual = r.unit; break end
    end
  end
  -- bait: the cheapest auctions are skipped (a troll listing at 1c never sets your price) while they are few units
  -- (2, or 5% of everyone else's), under 60% of the usual price (e.mv, the item's market value, when known: steadier
  -- than the median of a few auctions), with at least twice as many units above them. e.lone
  -- says some were skipped (e.baitN units), e.second is the price after them: what Quick sell, Sell all and Cancel
  -- undercut go by instead.
  e.lone, e.second, e.baitN = false, nil, 0
  local ref = e.mv or e.usual
  if ref then
    local limit = math.max(BAIT_UNITS, math.floor(others * BAIT_SHARE))
    local bait = 0
    for _, r in ipairs(e.rows) do
      if r.unit and r.others > 0 then
        local n = bait + r.others
        if r.unit < ref * BAIT_PRICE and n <= limit and others - n >= math.max(2, 2 * n) then
          bait = n
        else
          if bait > 0 then e.second = r.unit end
          break
        end
      end
    end
    if bait > 0 and e.second then e.lone, e.baitN = true, bait end
  end
end
ns.sellSummarize = summarize

-- An answer we can go by: complete, or (sorted by price) at least showing a priced auction. A part answer with no
-- price in it says nothing about who is selling.
local function usable(e)
  return type(e) == "table" and (e.full == true or e.lowestOther ~= nil or e.lowestMine ~= nil)
end
ns.sellUsable = usable

local function liveFor(c, itemID, commodity)
  local e = c and Live.cache[c] or nil
  if not e and commodity and itemID then e = Live.byId[itemID] end
  return usable(e) and e or nil
end

-- Live auctions found for an item version (g.key), whichever search found them: the picked item's, Sell all's.
Live.byKey = {}
bagPrice = function(g, mem)
  local e = Live.byKey[g.key] or (g.id and Live.byId[g.id]) or nil
  if usable(e) and time() - (e.at or 0) < LIVE_LIST then
    if e.lowestOther and (not e.lowestMine or e.lowestOther < e.lowestMine) then
      return undercutPrice((e.lone and e.second) or e.lowestOther)
    end
    if e.lowestMine then return e.lowestMine end
  end
  return (mem and mem.p) or g.scan
end

local function readCommodity(id)
  local rows = {}
  for i = 1, (try(AH.GetNumCommoditySearchResults, id) or 0) do
    local r = try(AH.GetCommoditySearchResultInfo, id, i)
    if r then
      local q = okv(r.quantity) or 0
      local mine = okv(r.numOwnerItems) or (okv(r.containsOwnerItem) and q or 0)
      rows[#rows + 1] = { unit = okv(r.unitPrice), qty = q, others = q - mine, mine = mine > 0, left = okv(r.timeLeftSeconds) }
    end
  end
  return rows, try(AH.HasFullCommoditySearchResults, id) == true
end

local function readItems(k)
  local rows = {}
  for i = 1, (try(AH.GetNumItemSearchResults, k) or 0) do
    local r = try(AH.GetItemSearchResultInfo, k, i)
    if r then
      local q = okv(r.quantity) or 1
      local buy = okv(r.buyoutAmount)
      -- yours, or your account's other characters' where the game says so: never undercut
      local mine = okv(r.containsOwnerItem) == true or okv(r.containsAccountItem) == true
      rows[#rows + 1] = {
        -- buyoutAmount is per item here: quantity is how many are up at that price (WoW Forever posts one per auction)
        unit = (buy and buy > 0) and buy or nil, qty = q, others = mine and 0 or q,
        mine = mine, left = okv(r.timeLeftSeconds), band = okv(r.timeLeft),
      }
    end
  end
  return rows, try(AH.HasFullItemSearchResults, k) == true
end

local function store(k, c, commodity)
  local rows, full
  if commodity then rows, full = readCommodity(k.itemID) else rows, full = readItems(k) end
  local e = { rows = rows, full = full, at = time() }
  -- the market value to tell bait by (a plain item or commodity: the item's; a random-stat version: its own)
  if ns.marketValue then
    local okV, mv = pcall(ns.marketValue, commodity and k.itemID or (k.itemID .. ":" .. (k.itemSuffix or 0)))
    e.mv = okV and type(mv) == "number" and mv > 0 and mv or nil
  end
  summarize(e)
  Live.cache[c] = e
  if commodity then Live.byId[k.itemID] = e end
  -- the tooltip's AH price follows this fresh answer (an item with random suffixes is searched one variant at a time,
  -- so only plain items and commodities count)
  if ns.noteLivePrice and (commodity or (k.itemSuffix or 0) == 0) and (full or #rows > 0) then ns.noteLivePrice(k.itemID, rows) end
  return e
end

-- Looks up an item's live auctions (searches only: nothing is bought or posted). `front` puts it ahead of the
-- background checks of your other auctions.
local function request(k, commodity, front)
  local c = ckey(k)
  local Q = ns.ahq
  if not c or not Q or not Q.items then return end
  local j = Live.jobs[c]
  if j and not j.cancelled then
    -- already asked: a waiting background one moves to the front
    if front and not j.front then
      for i, x in ipairs(Q.list) do
        if x == j then table.remove(Q.list, i); j.background = nil; Q.add(j, true); break end
      end
    end
    return
  end
  Live.failed[c] = nil
  local job
  job = Q.items(k, {
    owner = "sell", front = front, background = not front, commodity = commodity,
    onFail = function()
      if Live.jobs[c] == job then Live.jobs[c] = nil end
      Live.failed[c] = time()
      if onLive then onLive(c) end
    end,
  }, function(_, _, final)
    store(k, c, commodity)
    if final then
      if Live.jobs[c] == job then Live.jobs[c] = nil end
      -- the last page came and still says nothing (incomplete, no price in it): as good as no answer
      if not usable(Live.cache[c]) then Live.failed[c] = time() end
    end
    if onLive then onLive(c) end
  end)
  Live.jobs[c] = job   -- answers only come with events, never inside Q.items itself
end
ns.sellLive, ns.sellRequest = Live, request   -- for the offline tests

---------------------------------------------------------------------------------------------------------------------
-- Your auctions

-- Asked through the search queue (AHQuery.lua): the server throttles it like a search.
local function queryOwned()
  local Q = ns.ahq
  if Q and Q.owned then Q.owned({ front = true, sorts = SORTS }); return end
  if AH.QueryOwnedAuctions then pcall(AH.QueryOwnedAuctions, SORTS) end
end
ns.sellQueryOwned = queryOwned

-- Whether an owned commodity auction's buyoutAmount is the price of the whole auction or of one: learned from your
-- own posts (the price you posted at is remembered), kept in db.sell.ownedTotal. Until then, one (as on retail).
local function learnOwnedPrice(itemID, qty, buy)
  local s = sdb()
  if not s or s.ownedTotal ~= nil or qty < 2 or not itemID then return end
  local mem = s.memory[itemID .. ":0"]
  if not mem or not mem.p then return end
  if buy == mem.p * qty then s.ownedTotal = true elseif buy == mem.p then s.ownedTotal = false end
end

local function ownedUnit(commodity, qty, buy)
  if not buy or buy <= 0 then return nil end
  local s = sdb()
  if commodity and not (s and s.ownedTotal) then return buy end
  return math.floor(buy / math.max(1, qty))
end

local function readOwned()
  local list = {}
  for i = 1, (try(AH.GetNumOwnedAuctions) or 0) do
    local a = try(AH.GetOwnedAuctionInfo, i)
    local id = a and okv(a.auctionID)
    if id then
      local k = a.itemKey
      local itemID = k and k.itemID
      local info = k and try(AH.GetItemKeyInfo, k)
      local link = okv(a.itemLink)
      local qty = okv(a.quantity) or 1
      local buy = okv(a.buyoutAmount)
      local commodity = info and info.isCommodity
      if commodity then learnOwnedPrice(itemID, qty, buy) end
      list[#list + 1] = {
        id = id, key = k, ckey = ckey(k), itemID = itemID, link = link, commodity = commodity,
        name = (link and link:match("%[(.-)%]")) or (info and info.itemName) or (itemID and try(C_Item.GetItemNameByID, itemID)) or "?",
        quality = (info and info.quality) or (itemID and try(C_Item.GetItemQualityByID, itemID)),
        icon = (info and info.iconFileID) or (itemID and try(C_Item.GetItemIconByID, itemID)),
        qty = qty, unit = ownedUnit(commodity, qty, buy),
        sold = okv(a.status) == 1, left = okv(a.timeLeftSeconds), band = okv(a.timeLeft),
        hasBid = (okv(a.bidAmount) or 0) > 0,
      }
    end
  end
  table.sort(list, function(x, y)
    if x.sold ~= y.sold then return y.sold end
    if x.name ~= y.name then return x.name < y.name end
    return (x.unit or 0) < (y.unit or 0)
  end)
  S.owned = list
end

-- "Undercut" (someone else is cheaper now), "Lowest", "Sold", "No answer" (the live check got none), or from saved
-- prices only "Maybe". The fourth value is where the third (a cheaper price) comes from: "live" or "saved".
local function ownedState(a)
  if a.sold then return "Sold", T.good end
  local e = liveFor(a.ckey, a.itemID, a.commodity)
  if e then
    -- a commodity's own price is only sure once we know how this server reports it (whole auction or each)
    local sure = not a.commodity or (sdb() and sdb().ownedTotal ~= nil)
    -- a bait listing under yours (Sell all's rule, summarize above) doesn't make it undercut
    local target = (e.lone and e.second) or e.lowestOther
    if target and a.unit and target < a.unit then
      if not sure then return "Maybe", T.accent, target, "live" end
      return "Undercut", T.bad, target, "live"
    end
    if e.lowestOther and a.unit and e.lowestOther < a.unit then return "Lowest", T.good, nil, "bait" end
    return "Lowest", T.good
  end
  local it = ns.houseItem and ns.houseItem(a.itemID)
  if it and it[1] and a.unit and it[1] < a.unit then return "Maybe", T.accent, it[1], "saved" end
  if a.ckey and Live.failed[a.ckey] and not Live.jobs[a.ckey] then return "No answer", T.mute end
  return "Checking", T.mute
end
ns.ownedState = ownedState

-- Looks up the live auctions of everything you have up (one search at a time, behind the picked item).
local function checkOwned()
  local seen, now = {}, time()
  for _, a in ipairs(S.owned) do
    if not a.sold and a.ckey and not seen[a.ckey] then
      seen[a.ckey] = true
      local e = Live.cache[a.ckey]
      if (not e or now - e.at > CHECK_AGAIN) and not (Live.failed[a.ckey] and now - Live.failed[a.ckey] < CHECK_AGAIN) then
        request(a.key, a.commodity, false)
      end
    end
  end
end

---------------------------------------------------------------------------------------------------------------------
-- The Quick sell tab

local BANDS = { [0] = "< 30m", [1] = "30m - 2h", [2] = "2 - 8h", [3] = "8 - 24h" }
local function fmtLeft(secs, band)
  if secs then
    if secs >= 3600 then return math.floor(secs / 3600 + 0.5) .. "h" end
    return math.max(1, math.floor(secs / 60)) .. "m"
  end
  return band and BANDS[band] or ""
end

local function qualityHex(q)
  local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  return c and c.hex or "|cffffffff"
end
ns.qualityHex = qualityHex

local function setStatus(text, color)
  local f = S.frame
  if not f then return end
  f.status:SetText(text or "")
  f.status:SetTextColor(unpack(color or T.dim))
end

-- The action gate (AHQuery.lua): a post, a confirm or a cancel is one auction house action at a time, never while a
-- search of ours is out, and our searches wait while it is.
local function gateFree()
  local Q = ns.ahq
  if Q and Q.actFree then return (Q.actFree()) and true or false end
  return true
end
local function gateEnd(a)
  if a and ns.ahq and ns.ahq.actEnd then ns.ahq.actEnd(a) end
end
-- The gate for an action of `kind` whose call already went out (straight from the click: nothing heavy runs before
-- a protected call, see postJob). onDropped: the server dropped a message.
local function gateBegin(kind, onDropped)
  local Q = ns.ahq
  if not (Q and Q.actBegin) then return {} end
  return Q.actBegin(kind, { onDropped = onDropped, sent = true }) or {}
end
-- Whether an action may go now; if not, the status line says why. Only looks (no listeners run).
local function gateCheck()
  local Q = ns.ahq
  if not (Q and Q.actFree) then return true end
  local free, why = Q.actFree()
  if not free then setStatus(Q.actText(why), T.mute) end
  return free and true or false
end
S.gateFree = gateFree

-- The action log (AHQuery.lua): every post and cancel says how it ended. When posts keep getting no answer, the
-- status line says so (and chat, once): logEnd goes after the status line the outcome sets.
local function logStart(kind, what, okCall, ret, expect, qty, note)
  local Q = ns.ahq
  if not (Q and Q.logStart) then return nil end
  local okL, e = pcall(Q.logStart, kind, what, { ok = okCall and true or false, ret = ret, expect = expect, qty = qty, note = note })
  return okL and e or nil
end
local function logEnd(rec, how, why)
  local Q = ns.ahq
  if not (rec and Q and Q.logEnd) then return end
  local okL, warn = pcall(Q.logEnd, rec, how, why)
  if okL and warn then setStatus(warn, T.bad) end
end
S.logEnd = logEnd

-- How many of an item are in your bags (all its versions): a post that took them is a post that went up.
local function bagCount(id)
  local n = id and try(C_Item.GetItemCount, id)
  return type(n) == "number" and n or nil
end

-- Whether Quick sell's Post may post now. o = { unit, qty, net (the price after the AH cut), vendor (what a vendor
-- pays for one; nil: not known), deposit (for the whole post; nil: not known), money, liveAt (when the live answer
-- came; nil: none), now, fresh (seconds a live price is good for), searchable (the item can be looked up), market
-- (what others usually ask for one: nil when nobody else sells it), free (the auction house takes an action now) }.
-- Returns state, why:
--   "wait"     the auction house is busy (a search or the last action): Post is off for a moment
--   "nomoney"  not enough money for the deposit: Post is off
--   "check"    no live price from the last minute: a click looks it up (one search), never posts
--   "confirm"  under the floor (a vendor pays more, or the deposit is more than it sells for) or under half of what
--              others ask: a click asks once more, why says why
--   "post"     a click posts
function S.postGate(o)
  if o.free == false then return "wait", "The auction house is busy for a moment." end
  if o.deposit and o.money and o.deposit > o.money then
    return "nomoney", ("Not enough money for the deposit (%s)."):format(money(o.deposit))
  end
  if o.searchable and (not o.liveAt or (o.now or 0) - o.liveAt > (o.fresh or 60)) then
    return "check", o.liveAt and "The live price is over a minute old: Check price looks again before you post."
      or "No live price yet: Check price looks it up."
  end
  local qty = math.max(1, o.qty or 1)
  if o.vendor and o.vendor > 0 and (o.net or 0) < o.vendor then
    return "confirm", ("A vendor pays %s each, more than this gets you after the AH cut."):format(money(o.vendor))
  end
  if o.deposit and o.deposit > 0 and (o.net or 0) * qty < o.deposit then
    return "confirm", ("The deposit (%s) is more than this sells for: if it doesn't sell, you lose it."):format(money(o.deposit))
  end
  if o.market and o.market > 0 and (o.unit or 0) < o.market * 0.5 then
    return "confirm", ("%s each is under half of what others ask (%s each)."):format(money(o.unit or 0), money(o.market))
  end
  return "post"
end

local function writePrice(unit)
  local f = S.frame
  if not unit or unit <= 0 then
    f.gold:SetText("")
    f.silver:SetText("")
    f.copper:SetText("")
    return
  end
  f.gold:SetText(tostring(math.floor(unit / 10000)))
  f.silver:SetText(tostring(math.floor(unit / 100) % 100))
  f.copper:SetText(tostring(unit % 100))
end

-- The copper box shows only where the auction house takes copper.
local function showCopper(on)
  local f = S.frame
  f.copper:SetShown(on)
end

-- Total, deposit, the price's source and the Post button.
local hold   -- defined with the post code below
local gateNow   -- below
local function updateTotals()
  local f, g = S.frame, S.sel
  if not f then return end
  local qty, unit = S.qty or 0, S.unit or 0
  if not g then
    f.total:SetText("-")
    if f.net then f.net:SetText("") end
    f.deposit:SetText("-")
    f.source:SetText("")
    f.qtyNote:SetText("")
    f.suggest:Hide()
    f.post:Disable()
    f.post:SetText("Post")
    return
  end
  f.total:SetText((unit > 0 and qty > 0) and money(unit * qty) or "-")
  f.qtyNote:SetText(qtyNote(g.commodity, qty))
  f.suggest:SetShown(S.userPrice and true or false)   -- "Undercut cheapest": back from your own price
  local dep
  if g.commodity then dep = try(AH.CalculateCommodityDeposit, g.id, S.dur, qty)
  elseif g.loc then dep = try(AH.CalculateItemDeposit, g.loc, S.dur, qty) end
  f.deposit:SetText(dep and money(dep) or "-")
  -- the auction house keeps 5% of a sale (15% at a neutral house): show what you get, and say so when a vendor or
  -- disenchanting pays more
  local cut = ns.ahCut and ns.ahCut() or 0.05
  local net = math.floor(unit * (1 - cut))
  if f.net then
    f.net:SetText((unit > 0 and qty > 0) and money(net * qty) or "-")
    f.netNote:SetText(("after the %d%% AH cut"):format(cut * 100))
  end
  if f.vendorPrice then
    local v = g.vendor
    if v == nil then
      f.vendorPrice:SetText("…")
      f.vendorNote:SetText("")
    elseif v <= 0 then
      f.vendorPrice:SetText(UI.hex(T.dim) .. "Can't|r")
      f.vendorNote:SetText(UI.hex(T.dim) .. "vendors won't buy it|r")
    else
      f.vendorPrice:SetText(money(v))
      if unit <= 0 then
        f.vendorNote:SetText("")
      elseif v > net then
        f.vendorNote:SetText(UI.hex(T.bad) .. "pays more than the AH|r")
      elseif v == net then
        f.vendorNote:SetText(UI.hex(T.dim) .. "same as the AH after its cut|r")
      else
        f.vendorNote:SetText(UI.hex(T.good) .. "AH pays " .. money(net - v) .. " more|r")
      end
    end
  end
  local warn = (unit > 0 and qty > 0) and depositWarning(dep, unit * qty, (g.vendor or 0) * qty) or nil
  if warn then
    -- said first: the deposit is lost when it doesn't sell
  elseif unit > 0 and (g.vendor or 0) > net then
    warn = ("A vendor pays %s each, more than this gets you after the AH's %d%% cut."):format(money(g.vendor), cut * 100)
  elseif unit > 0 and g.de and g.de > net then
    warn = ("Disenchanting is worth about %s, more than this gets you after the AH's %d%% cut."):format(money(g.de), cut * 100)
  end
  f.source:SetText(warn and (UI.hex(T.bad) .. warn .. "|r") or S.source or "")
  local held = GetTime() < (S.holdUntil or 0) or (S.holdLive ~= nil and S.sel and S.holdLive == S.sel.key)
  local gate, why = S.postGateFor(g, unit, qty, dep, net)
  S.gate, S.gateWhy = gate, why
  local checking = (gate == "check" or gate == "wait") and g.ckey and Live.jobs[g.ckey] ~= nil
  local idle = not held and not S.posting and not S.warned and not S.precheck
  local ok = idle and qty >= 1 and qty <= (S.avail or 0) and unit >= priceStep()
  -- Check price works without a price yet (it is what finds one)
  f.post:SetEnabled((gate == "check" and idle and not checking) or (ok and gate ~= "wait" and gate ~= "nomoney" and not checking))
  if gate == "nomoney" and not S.posting then f.source:SetText(UI.hex(T.bad) .. why .. "|r") end
  local m = S.posting and S.posting.multi
  f.post:SetText(m and ("Posting %d / %d"):format(m[1], m[2]) or S.posting and "Posting..."
    or checking and "Checking..." or gate == "check" and "Check price"
    or (qty > 1 and ("Post " .. num(qty)) or "Post"))
end

-- The guard for what is set now (S.postGate), without drawing anything: Post asks it right before the post call.
function gateNow()
  local g = S.sel
  if not g then return nil end
  local qty, unit = S.qty or 0, S.unit or 0
  local dep
  if g.commodity then dep = try(AH.CalculateCommodityDeposit, g.id, S.dur, qty)
  elseif g.loc then dep = try(AH.CalculateItemDeposit, g.loc, S.dur, qty) end
  local cut = ns.ahCut and ns.ahCut() or 0.05
  return S.postGateFor(g, unit, qty, dep, math.floor(unit * (1 - cut)))
end

-- The guard's numbers for the picked item (S.postGate).
function S.postGateFor(g, unit, qty, dep, net)
  local e = g.ckey and Live.cache[g.ckey]
  local market = e and (e.usual or e.lowestOther)
  if not market and not (e and e.full) and g.scan and scanTrusted(g.scanN, g.scanAt) then market = g.scan end
  local R = ns.sellRules
  return S.postGate({
    unit = unit, qty = qty, net = net, vendor = g.vendor, deposit = dep, money = GetMoney and GetMoney() or nil,
    liveAt = e and usable(e) and e.at or nil, now = time(), fresh = R and R.FRESH or 60,
    -- (a full scan running is no reason: it stops for your actions)
    searchable = g.itemKey ~= nil, market = market, free = gateFree(),
  })
end

local function setQty(n)
  S.qty = clamp(math.floor(tonumber(n) or 1), 1, math.max(1, S.avail or 1))
  if S.frame then S.frame.qty:SetText(tostring(S.qty)) end
  updateTotals()
end

local function setDur(d)
  S.dur = d
  for _, b in ipairs(S.frame.durs) do b:EdbActive(b.dur == d) end
  updateTotals()
end

-- The price to suggest for the picked item, and where it comes from.
local function suggest()
  local g = S.sel
  if not g then return nil end
  local s = sdb()
  local mem = s and s.memory[g.key]
  local e = liveFor(g.ckey)
  -- live auctions older than a minute and a half say when they were checked
  local age = (e and time() - e.at >= 90) and (" Checked " .. ns.ago(e.at) .. ".") or ""
  if e and e.lowestOther and (not e.lowestMine or e.lowestOther < e.lowestMine) then
    if e.lone and e.second then
      local skipped = (e.baitN or 1) > 1 and ("Skipped %d cheap ones from %s"):format(e.baitN, money(e.lowestOther))
        or ("Skipped a lone one at %s"):format(money(e.lowestOther))
      return undercutPrice(e.second), underText(e.second, "the next cheapest auction") ..
        (" %s, far under the usual %s."):format(skipped, money(e.mv or e.usual)) .. age
    end
    return undercutPrice(e.lowestOther), underText(e.lowestOther) .. age
  end
  if e and e.lowestMine then
    return e.lowestMine, ("Matches your own cheapest auction, %s."):format(money(e.lowestMine)) .. age
  end
  local failed = not e and g.ckey and Live.failed[g.ckey] and not Live.jobs[g.ckey]
  local lead = e and "Nobody else is selling this." .. age .. " " or ""
  local tail = e and "" or failed and " The auction house didn't answer; Refresh asks again." or " Checking live auctions..."
  if mem and mem.p then return mem.p, lead .. "Your last price (" .. ns.ago(mem.at) .. ")." .. tail end
  if g.scan and scanTrusted(g.scanN, g.scanAt) then
    local when = g.scanAt and (", " .. ns.ago(g.scanAt)) or ""
    return roundPrice(g.scan), lead .. (g.scanShared and "Usual price in other players' scan" or "Usual price at the last full scan")
      .. when .. "." .. tail
  end
  if g.scan then
    return nil, lead .. ((g.scanShared and "Other players' scan saw only %d at %s, %s: too few to go by. Set a price."
      or "The last full scan saw only %d at %s, %s: too few to go by. Set a price.")):format(
      g.scanN or 0, money(g.scan), g.scanAt and ns.ago(g.scanAt) or "a while ago") .. tail
  end
  if e then return nil, "Nobody is selling this." .. age .. " Set a price." end
  return nil, failed and "The auction house didn't answer. Click Refresh to ask again, or set a price." or "Checking live auctions..."
end

local function applySuggestion()
  if not S.frame then return end
  if not S.userPrice then
    local p, src = suggest()
    S.unit = p and roundPrice(p) or 0
    writePrice(S.unit)
    S.source = src
  end
  updateTotals()
end

-- Why a search finds nothing although the item is in your bags: hidden (the Hidden tab), soulbound, or the auction
-- house itself won't take it (an empty bag only: a bag with items in it, a quest item...).
local function whyNot(s)
  local hits = {}
  for _, g in ipairs(S.groups) do
    if s.hidden[g.key] and g.name:lower():find(S.filter, 1, true) then
      return ("%s is hidden. It's in the Hidden tab; shift+right-click it there to show it again."):format(g.name)
    end
  end
  for name, why in pairs(S.refused or {}) do
    if name:lower():find(S.filter, 1, true) then hits[#hits + 1] = { name, why } end
  end
  table.sort(hits, function(a, b) return a[1] < b[1] end)
  local h = hits[1]
  if not h then return "Nothing matches." end
  if h[2] == "soulbound" then return ("%s is soulbound, so it can't be sold."):format(h[1]) end
  return ("The auction house won't take %s right now. A bag has to be empty and not equipped; Blizzard's Sell tab says the exact reason if you drag it there."):format(h[1])
end

local function renderBags()
  local f = S.frame
  if not f then return end
  local s = sdb() or { fav = {}, hidden = {} }
  local out = {}
  for _, g in ipairs(S.groups) do
    local hid, fav = s.hidden[g.key], s.fav[g.key]
    local pass = (S.mode == "hidden" and hid) or (S.mode == "fav" and fav and not hid) or (S.mode == "all" and not hid)
    if pass and (S.filter == "" or g.name:lower():find(S.filter, 1, true)) then out[#out + 1] = g end
  end
  f.bags.empty:SetText(S.mode == "fav" and "No favourites in your bags. Right-click an item to make it one."
    or S.mode == "hidden" and "Nothing hidden. Shift+right-click an item to hide it."
    or S.filter ~= "" and (#out == 0 and whyNot(s) or "Nothing matches.") or "Nothing in your bags can be sold here.")
  f.bags:SetItems(out)
  S.visible = out
  f.bagCount:SetText(num(#S.groups) .. " items")
  for _, b in ipairs(f.modes) do b:EdbActive(b.mode == S.mode) end
end

local function renderCurrent()
  local f = S.frame
  if not f then return end
  local g = S.sel
  local raw = g and g.ckey and Live.cache[g.ckey]
  local e = g and liveFor(g.ckey)
  if not g then
    f.cur.empty:SetText("Pick an item from your bags to see its auctions.")
  elseif not e then
    local failed = Live.failed[g.ckey] and not Live.jobs[g.ckey]
    f.cur.empty:SetText(failed and "The auction house didn't answer. Click Refresh to ask again." or "Checking live auctions...")
  else
    f.cur.empty:SetText("Nobody is selling this right now.")
  end
  f.cur:SetItems(raw and raw.rows or {})
  if S.view == "cur" then
    local up = 0
    for _, r in ipairs(raw and raw.rows or {}) do up = up + r.qty end
    f.info:SetText(raw and ("%s auctions, %s up%s"):format(num(#raw.rows), num(up), raw.full and "" or " so far") or "")
  end
end

-- The first of your auctions someone else is cheaper than, or nil.
-- Cancel undercut only acts on a live answer under a minute old (a cancel costs the deposit): older ones are asked again
local CANCEL_FRESH = 60
local function nextUndercut()
  local now = time()
  for _, a in ipairs(S.owned) do
    if not a.sold and not a.cancelling and not a.hasBid and ownedState(a) == "Undercut" then
      local e = Live.cache[a.ckey]
      if e and now - e.at <= CANCEL_FRESH then return a end
      if not Live.jobs[a.ckey] then request(a.key, a.commodity, false) end
    end
  end
end

local function renderOwned()
  local f = S.frame
  if not f then return end
  -- "none" only once the auction house has sent the list for this visit; until then it is being asked
  f.own.empty:SetText(S.ownedLoaded and "You have no auctions up." or "Asking the auction house for your auctions...")
  f.own:SetItems(S.owned)
  if S.view == "own" then
    local n, under = 0, 0
    for _, a in ipairs(S.owned) do
      if not a.sold then
        n = n + 1
        if not a.hasBid and ownedState(a) == "Undercut" then under = under + 1 end
      end
    end
    f.info:SetText(S.ownedLoaded and ("%s up"):format(num(n)) or "")
    f.cutNext:SetText(under > 0 and ("Cancel undercut (%d)"):format(under) or "None undercut")
    f.cutNext:SetEnabled(under > 0 and not S.cancelPending and gateFree() and nextUndercut() ~= nil)
  end
  f.cutNext:SetShown(S.view == "own")
end

local function setView(v)
  local f = S.frame
  S.view = v
  f.curBtn:EdbActive(v == "cur")
  f.ownBtn:EdbActive(v == "own")
  f.curBand:SetShown(v == "cur")
  f.cur:SetShown(v == "cur")
  f.ownBand:SetShown(v == "own")
  f.own:SetShown(v == "own")
  if v == "own" then
    queryOwned()
    renderOwned()
  else
    renderCurrent()
  end
end

-- The 30-day chart: one bar per day with a price, the lowest of that day.
local function drawHistory()
  local sp = S.frame.spark
  for _, b in ipairs(sp.bars) do b:Hide() end
  local g = S.sel
  local hist = g and ns.history(g.id) or {}
  sp.data = hist
  if #hist == 0 then
    sp.stats:SetText(g and (C_MUTE .. "no price history yet|r") or "")
    return
  end
  local lo, hi = math.huge, 0
  local prices = {}
  for _, h in ipairs(hist) do
    lo, hi = math.min(lo, h[2]), math.max(hi, h[2])
    prices[#prices + 1] = h[2]
  end
  table.sort(prices)
  local med = prices[math.floor((#prices + 1) / 2)]
  sp.lo, sp.hi, sp.med = lo, hi, med
  local today = ns.today()
  local first = today - 29
  for _, h in ipairs(hist) do
    local b = sp.bars[h[1] - first + 1]
    if b then
      local frac = hi > lo and (h[2] - lo) / (hi - lo) or 0.5
      b:SetHeight(2 + math.floor(frac * (SPARK_H - 2) + 0.5))
      b:SetColorTexture(unpack(h[1] == today and T.accent or T.edgeHi))
      b:Show()
    end
  end
  sp.stats:SetText(money(lo))   -- under "30-DAY LOW"; the median and highest are in the tooltip
end

local function updatePost()
  local f = S.frame
  local g = S.sel
  f.icon:SetShown(g ~= nil)
  for _, w in ipairs(f.needItem) do w:SetShown(g ~= nil) end
  if not g then
    f.name:SetText("Pick an item from your bags")
    f.name:SetTextColor(unpack(T.dim))
    f.sub:SetText("Its live auctions show below, with a price just under the cheapest.")
    S.unit, S.qty = 0, 0
    writePrice(0)
    showCopper(false)
    f.qty:SetText("")
    drawHistory()
    updateTotals()
    return
  end
  f.icon:EdbSet(g.icon, g.quality)
  f.name:SetText(qualityHex(g.quality) .. g.name .. "|r")
  f.name:SetTextColor(unpack(T.text))
  local bits = { num(g.count) .. " in your bags" }
  local s = sdb()
  local mem = s and s.memory[g.key]
  if mem and mem.p then bits[#bits + 1] = "last posted at " .. money(mem.p) end
  if g.de then bits[#bits + 1] = "disenchant ~" .. money(g.de) end
  if ns.watch and ns.watch.has(g.id) then bits[#bits + 1] = "watched" end
  local text = table.concat(bits, "   ")
  -- how your own auctions of it did here lately (Results.lua): "Sold 5 of 8 here, within 4 h"
  local L = ns.ledger
  local okR, line, tone = pcall(function()
    return ns.results.quickLine(L.get(), g.id, ns.house and ns.house())
  end)
  if okR and line then
    text = text .. "\n" .. UI.hex(tone == "ok" and T.good or tone == "danger" and T.bad or T.dim) .. line .. "|r"
  end
  -- how fast it sells here for EverlookDB players (SaleRate.lua), when the Price Feed has it
  local okS, rate = pcall(function() return ns.saleRate and ns.saleRate.line(ns.house and ns.house(), g.id) end)
  if okS and rate then text = text .. "\n" .. UI.hex(T.dim) .. rate .. "|r" end
  f.sub:SetText(text)
  f.qty:SetText(tostring(S.qty or 1))
  showCopper(priceStep() == 1)
  for _, b in ipairs(f.durs) do b:EdbActive(b.dur == S.dur) end
  drawHistory()
  applySuggestion()
end

local function selectGroup(g)
  local s = sdb()
  prepare(g)
  S.sel = g
  S.userPrice = false
  S.avail = available(g)
  local mem = s and s.memory[g.key]
  S.dur = (mem and mem.d) or (s and s.duration) or 2   -- 8 hours unless set in the options
  S.qty = clamp((mem and mem.q) or (g.commodity and S.avail or 1), 1, math.max(1, S.avail))
  if S.frame.confirm:IsShown() then S.frame.confirm:Hide(); S.warned = nil end
  S.precheck = nil
  updatePost()
  renderBags()
  if S.view ~= "cur" then setView("cur") else renderCurrent() end
  request(g.itemKey, g.commodity, true)
end

-- Bags changed: read them again and keep the picked item (or let go of it when it's gone).
local refreshBags
function S.refreshBags() if refreshBags then refreshBags() end end
function refreshBags()
  if not S.frame or not S.frame:IsShown() then return end
  local g = S.sel
  local was
  for i, v in ipairs(S.visible or {}) do if g and v.key == g.key then was = i; break end end
  collect()
  if g then
    local again
    for _, n in ipairs(S.groups) do if n.key == g.key then again = n; break end end
    if again then
      prepare(again)
      S.sel = again
      S.avail = available(again)
      S.qty = clamp(S.qty or 1, 1, math.max(1, S.avail))
      updatePost()
    else
      S.sel = nil
      updatePost()
      renderCurrent()
    end
  end
  renderBags()
  -- you just posted the last of the picked item: pick the one that took its place in the list
  if g and not S.sel and S.advance == g.key and was then
    S.advance = nil
    local nxt = S.visible[was] or S.visible[#S.visible]
    if nxt then
      -- picked for you, not by a click: Post waits for its live price (at most 5 s), so a late second click on Post
      -- can't post the next item at an old remembered price
      hold(1)
      S.holdLive = nxt.key
      C_Timer.After(5, function() if S.holdLive == nxt.key then S.holdLive = nil; updateTotals() end end)
      selectGroup(nxt)
    end
  end
end

function onLive(c)
  if not S.frame or not S.frame:IsShown() then return end
  if ns.sellAllEvent then pcall(ns.sellAllEvent, "live", c) end
  -- the bag list shows the price these live auctions give (for the picked item, and any other of yours they are for)
  local e = Live.cache[c]
  if e then
    local cid, csuf = (c or ""):match("^(%d+):%-?%d+:(%-?%d+)$")
    for _, g in ipairs(S.groups or {}) do
      if g.ckey == c or (cid and g.key == cid .. ":" .. csuf) then Live.byKey[g.key] = e end
    end
    renderBags()
  end
  if S.sel and S.sel.ckey == c then
    if S.holdLive == S.sel.key then S.holdLive = nil end
    applySuggestion()
    renderCurrent()
  end
  if S.view == "own" then renderOwned() end
end

-- Post stays off for `secs` (after an automatic pick, or right after a post went up): a double click or a click that
-- lands as the panel changes doesn't post again.
hold = function(secs)
  S.holdUntil = GetTime() + secs
  C_Timer.After(secs + 0.05, function() if S.frame and S.frame:IsShown() then updateTotals() end end)
end

-- A post was sent: wait for the server. Several of an item (not a commodity) go up as that many auctions of one, one
-- after another (the game's "multisell"); Post stays off until the last one is up or it stops. The answer is the
-- game's event, else its chat line ("Auction created."), else the bags: the item gone from them went up. No word after
-- POST_GIVE_UP seconds and the bags unchanged: it is let go, and a word that still comes in the next LATE_FOR seconds
-- counts for it (never for another post).
local POST_WAIT, POST_GIVE_UP, LATE_FOR, OWED_FOR = 5, 15, 30, 2
local posted   -- below
local function waitForPost(job)
  S.posting, S.late = job, nil
  job.sentAt, job.heard = GetTime(), GetTime()
  setStatus(("Posting %s x %s..."):format(num(job.qty), job.name), T.dim)
  updateTotals()
  local function check()
    if S.posting ~= job then return end
    -- a multisell that is still moving gets more time
    if job.multi and GetTime() - (job.heard or 0) < 5 then C_Timer.After(1, check); return end
    -- no word: the bags say whether it went up
    local now = bagCount(job.id)
    local gone = (job.bag0 and now) and (job.bag0 - now) or 0
    if gone >= job.qty then posted(job, "bags"); return end
    if job.multi and gone > 0 then
      job.multi[1] = math.max(job.multi[1], math.min(gone, job.multi[2]))
      S.posting = nil
      gateEnd(job.act)
      setStatus(("Posted %d of %d; the auction house said nothing about the rest. Check Your auctions before posting again."):format(
        job.multi[1], job.multi[2]), T.bad)
      logEnd(job.rec, "ok", ("%d of %d up (bags)"):format(job.multi[1], job.multi[2]))
      queryOwned()
      updateTotals()
      return
    end
    if GetTime() - job.sentAt < POST_GIVE_UP then
      setStatus(("Still waiting for word from the auction house about %s..."):format(job.name), T.dim)
      C_Timer.After(2, check)
      return
    end
    S.posting = nil
    gateEnd(job.act)
    S.late = { job = job, untilT = GetTime() + LATE_FOR }
    -- no word back: say so (it may still have gone up), and look at Your auctions again
    local done = job.multi and job.multi[1] or 0
    setStatus(done > 0 and ("No word from the auction house after %d of %d. Check Your auctions before posting again."):format(done, job.multi[2])
      or "No word from the auction house about the post. Check Your auctions before posting again.", T.bad)
    if done > 0 then logEnd(job.rec, "ok", ("%d of %d up"):format(done, job.multi[2])) else logEnd(job.rec, "noanswer") end
    queryOwned()
    updateTotals()
  end
  C_Timer.After(POST_WAIT, check)
end

-- The server dropped a message while the post was out: if the item is still in the bags a moment later, the post
-- wasn't sent (else it went up, and its word is still waited for).
local function postDropped(job)
  C_Timer.After(1, function()
    if S.posting ~= job then return end
    local now = bagCount(job.id)
    if job.bag0 and now and now >= job.bag0 then
      S.posting = nil
      gateEnd(job.act)
      setStatus("The auction house was too busy to take the post, so nothing was posted. Press Post again.", T.bad)
      logEnd(job.rec, "dropped")
      updateTotals()
    end
  end)
end

-- The server wants a confirm for this post (an unusual price): show our own, which posts exactly what is set here.
-- Blizzard's own confirm may show as well; it is left alone (hiding a Blizzard popup from addon code taints the popup
-- system, and then other popups' buttons can be blocked).
local function askConfirm(job)
  S.posting, S.warned = nil, job
  gateEnd(job.act)   -- the server answered: nothing is out until the confirm
  logEnd(job.rec, "ok", "asked to confirm")
  if job.onConfirm then job.onConfirm(job); return end   -- Sell all asks in its own panel
  S.precheck = nil
  S.frame.confirm.text:SetText("The auction house asks you to confirm this post.")
  S.frame.confirm:Show()
  setStatus(("Confirm: post %s x %s at %s each, or don't."):format(num(job.qty), job.name, money(job.unit)), T.accent)
  updateTotals()
end

-- The post log: the last 10 posts with what was sent and every auction house event in the 20 seconds after it, kept
-- in the saved data (sell.postLog) so a post that got no answer can be looked into after a /reload.
local LOG_EVENTS = { "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_AUCTIONS_CREATED", "AUCTION_HOUSE_POST_ERROR",
  "AUCTION_HOUSE_POST_WARNING", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_SHOW_NOTIFICATION",
  "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
  "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED", "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED",
  "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_MULTISELL_START",
  "AUCTION_MULTISELL_UPDATE", "AUCTION_MULTISELL_FAILURE", "OWNED_AUCTIONS_UPDATED", "UI_ERROR_MESSAGE",
  "CHAT_MSG_SYSTEM", "BAG_UPDATE_DELAYED", "AUCTION_HOUSE_CLOSED", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }
local logFrame, logEntry, logUntil
local function plain(v)
  if v == nil then return "nil" end
  if issecretvalue and issecretvalue(v) then return "?" end
  if type(v) == "table" then return "{}" end
  return tostring(v):sub(1, 80)
end
local function logPost(job, loc, okCall, ret)
  local s = sdb()
  if not s then return end
  s.postLog = s.postLog or {}
  local bag, slot
  if loc and loc.GetBagAndSlot then bag, slot = loc:GetBagAndSlot() end
  local readyFn = AH.IsThrottledMessageSystemReady
  local e = { at = time(), item = job.id, name = job.name, qty = job.qty, unit = job.unit, dur = job.dur,
    commodity = job.commodity and 1 or 0, status = plain(loc and try(AH.GetItemCommodityStatus, loc)),
    avail = plain(loc and try(AH.GetAvailablePostCount, loc)), bag = plain(bag), slot = plain(slot),
    ready = plain(readyFn and try(readyFn)), ok = plain(okCall), ret = plain(ret), build = plain(select(2, GetBuildInfo())),
    bag0 = plain(job.bag0), ev = {} }
  table.insert(s.postLog, 1, e)
  while #s.postLog > 10 do table.remove(s.postLog) end
  job.log = e
  logEntry, logUntil = e, GetTime() + 20
  if not logFrame then
    logFrame = CreateFrame("Frame")
    for _, ev in ipairs(LOG_EVENTS) do pcall(logFrame.RegisterEvent, logFrame, ev) end
    logFrame:SetScript("OnEvent", function(_, ev, ...)
      if not logEntry or GetTime() > logUntil or #logEntry.ev >= 40 then return end
      if ev == "CHAT_MSG_SYSTEM" or ev == "UI_ERROR_MESSAGE" or ev:find("AUCTION", 1, true) or ev:find("ADDON_ACTION", 1, true) or ev == "BAG_UPDATE_DELAYED" then
        local a, b, c = ...
        logEntry.ev[#logEntry.ev + 1] = ("%.1f %s %s %s %s"):format(GetTime() - (logUntil - 20), ev, plain(a), plain(b), plain(c))
      end
    end)
  end
end

-- One post to the auction house (one call): g is the item, loc where it is in the bags. `extra` goes into the job
-- (Sell all's callbacks: onDone, onConfirm, owner). Returns the job, or nil when nothing was sent.
local function postJob(g, loc, qty, unit, dur, extra)
  if g.commodity and not AH.PostCommodity then setStatus("This client can't post commodities.", T.bad); return end
  if not g.commodity and not AH.PostItem then setStatus("This client can't post items.", T.bad); return end
  local job = { name = g.name, qty = qty, unit = unit, commodity = g.commodity, loc = loc, dur = dur, id = g.id, key = g.key }
  for k, v in pairs(extra or {}) do job[k] = v end
  -- one action at a time, never while a search of ours is out (a post sent then can be refused). Only looked at here:
  -- the post call goes out first, straight from the click, and the gate is taken after it (taking it first, with its
  -- listeners and panel updates, left the game refusing the post without a word on client 71427).
  local Q = ns.ahq
  if not gateCheck() then return end
  job.bag0 = bagCount(g.id)
  local okCall, needsConfirm
  if g.commodity then
    okCall, needsConfirm = pcall(AH.PostCommodity, loc, dur, qty, unit)
  else
    -- quantity is how many auctions of one; the buyout is per auction, so per item (as Blizzard's own Sell tab does)
    okCall, needsConfirm = pcall(AH.PostItem, loc, dur, qty, nil, unit)
  end
  if Q and Q.holdForPost then Q.holdForPost(4) end
  local act = gateBegin("post", function() postDropped(job) end)
  job.act = act
  -- a working post call answers true (confirm first) or false; nothing at all means the game didn't send it
  job.rec = logStart("post", g.name, okCall, needsConfirm, true, qty)
  pcall(logPost, job, loc, okCall, needsConfirm)
  if not okCall then
    gateEnd(act)
    setStatus("Couldn't post: " .. tostring(needsConfirm), T.bad)
    return
  end
  -- several of an item go up one auction at a time; count them until the last one is up
  if not g.commodity and qty > 1 then job.multi = { 0, qty } end
  if needsConfirm == true then askConfirm(job) else waitForPost(job) end
  return job
end

-- Post: one click, one post (or, without a fresh live price, one search for it). The price, quantity and duration
-- are remembered for this item. A price under the floor or far under what others ask takes one more click (the
-- confirm under Post); `sure` is that click.
local function post(sure)
  local g = S.sel
  if not g or S.posting or S.warned then return end
  if GetTime() < (S.holdUntil or 0) or (S.holdLive ~= nil and S.holdLive == g.key) then return end
  local loc = locate(g)
  if not loc then
    setStatus("That item is no longer in your bags.", T.bad)
    refreshBags()
    return
  end
  local qty, unit, dur = S.qty or 0, S.unit or 0, S.dur or 2
  -- the guard as updateTotals works it out, without redrawing the panel: nothing heavy before the post call
  local gate, why = gateNow()
  S.gate, S.gateWhy = gate, why
  if gate == "wait" or gate == "nomoney" then setStatus(why, T.mute); return end
  if gate == "check" then
    -- the live price first: one search, nothing posted
    if g.ckey and Live.jobs[g.ckey] then return end
    Live.failed[g.ckey or ""] = nil
    request(g.itemKey, g.commodity, true)
    setStatus("Checking the live price first: press Post once it's in.", T.dim)
    updateTotals()
    renderCurrent()
    return
  end
  if qty < 1 or unit < priceStep() or qty > (S.avail or 0) then return end
  local p = S.precheck
  local confirmed = sure and p and p.key == g.key and p.unit == unit and p.qty == qty and p.dur == dur
  if gate == "confirm" and not confirmed then
    S.precheck = { key = g.key, unit = unit, qty = qty, dur = dur }
    S.frame.confirm.text:SetText(why .. " Post anyway?")
    S.frame.confirm:Show()
    setStatus(why, T.accent)
    updateTotals()
    return
  end
  S.precheck = nil
  if S.frame.confirm:IsShown() then S.frame.confirm:Hide() end
  postJob(g, loc, qty, unit, dur)
end

local confirmJob   -- below
-- The confirm: one more click posts it.
local function confirmPost()
  if S.precheck and not S.warned then
    -- our own check (a low price): the post itself, now that it was confirmed
    S.frame.confirm:Hide()
    post(true)
    S.precheck = nil
    updateTotals()
    return
  end
  local job = S.warned
  S.frame.confirm:Hide()
  S.warned = nil
  if not job then return end
  -- what is set now must still be what the server asked about, and the item still in that bag slot
  local g = S.sel
  local same = g and g.key == job.key and S.unit == job.unit and S.qty == job.qty and S.dur == job.dur
  local there = job.loc and C_Item and C_Item.DoesItemExist and C_Item.DoesItemExist(job.loc)
    and C_Item.GetItemID and C_Item.GetItemID(job.loc) == job.id
  if not same or not there then
    setStatus(not same and "The price, quantity or item changed since: nothing was posted. Press Post again."
      or "That item moved in your bags: nothing was posted. Press Post again.", T.bad)
    updateTotals()
    return
  end
  confirmJob(job)
end

-- The confirm call for a post the auction house asked about (one call). True when it was sent.
confirmJob = function(job)
  local there = job.loc and C_Item and C_Item.DoesItemExist and C_Item.DoesItemExist(job.loc)
    and C_Item.GetItemID and C_Item.GetItemID(job.loc) == job.id
  if not there then
    S.warned = nil
    setStatus("That item moved in your bags: nothing was posted.", T.bad)
    return false
  end
  -- as Post: only looked at first; the confirm call goes out straight from the click, the gate is taken after it
  if not gateCheck() then S.warned = job; return false end
  S.warned = nil
  job.bag0 = bagCount(job.id)
  local okCall, ret = false, "this client can't confirm posts"
  if job.commodity and AH.ConfirmPostCommodity then
    okCall, ret = pcall(AH.ConfirmPostCommodity, job.loc, job.dur, job.qty, job.unit)
  elseif not job.commodity and AH.ConfirmPostItem then
    okCall, ret = pcall(AH.ConfirmPostItem, job.loc, job.dur, job.qty, nil, job.unit)
  end
  local Q = ns.ahq
  if okCall and Q and Q.holdForPost then Q.holdForPost(4) end
  local act = okCall and gateBegin("post", function() postDropped(job) end) or {}
  job.act = act
  job.rec = logStart("post", job.name, okCall, ret, nil, job.qty, "confirmed")
  if okCall then
    waitForPost(job)
  else
    gateEnd(act)
    setStatus("Couldn't confirm the post.", T.bad)
    updateTotals()
  end
  return okCall and true or false
end

-- Cancel: one click, one auction, one at a time. Never one with a bid, never one you can't pay the cancel fee for.
-- True when the cancel was sent.
local function cancelAuction(a)
  if not a or a.sold or a.cancelling then return end
  if S.cancelPending then
    setStatus("One cancel at a time: waiting for the auction house to answer the last one.", T.mute)
    return
  end
  if a.hasBid then setStatus(("%s has a bid, so it isn't cancelled."):format(a.name), T.bad); return end
  if not AH.CancelAuction then setStatus("This client can't cancel auctions.", T.bad); return end
  if AH.CanCancelAuction then
    local okCan, can = pcall(AH.CanCancelAuction, a.id)
    if okCan and not can then setStatus("This auction can't be cancelled (it may have a bid).", T.bad); return end
  end
  local cost = try(AH.GetCancelCost, a.id)
  cost = type(cost) == "number" and cost > 0 and cost or nil
  if cost and GetMoney and cost > GetMoney() then
    setStatus(("Cancelling %s costs %s, more than you have."):format(a.name, money(cost)), T.bad)
    return
  end
  local mine = { id = a.id, a = a }
  -- only looked at first: the cancel call goes out straight from the click, the gate is taken after it
  if not gateCheck() then return end
  local okCall, err = pcall(AH.CancelAuction, a.id)
  local act = okCall and gateBegin("cancel") or {}
  mine.act = act
  mine.rec = logStart("cancel", a.name, okCall, err)
  if okCall then
    S.lastCancel = mine
    a.cancelling = true
    -- one cancel at a time: the next waits for the server's answer (or 5 seconds)
    S.cancelPending = mine
    C_Timer.After(5, function()
      if S.cancelPending ~= mine then return end
      S.cancelPending = nil
      gateEnd(act)
      a.cancelling = nil
      setStatus(("No word from the auction house about cancelling %s. Your auctions shows whether it went."):format(a.name), T.bad)
      logEnd(mine.rec, "noanswer")
      queryOwned()
      renderOwned()
    end)
    setStatus(("Cancelling %s%s..."):format(a.name, cost and (" (costs " .. money(cost) .. ")") or ""), T.dim)
    renderOwned()
    return true
  else
    gateEnd(act)
    setStatus("Couldn't cancel: " .. tostring(err), T.bad)
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Building the tab

local function buildBagRow(L)
  local b = UI.row(L, BAG_ROW)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetSize(20, 20)
  b.icon:SetPoint("LEFT", 8, 0)
  b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  b.star = b:CreateTexture(nil, "OVERLAY")
  b.star:SetSize(13, 13)
  b.star:SetPoint("CENTER", b.icon, "TOPLEFT", 1, -1)
  if not pcall(b.star.SetAtlas, b.star, "auctionhouse-icon-favorite") then
    b.star:SetSize(6, 6)
    b.star:SetColorTexture(unpack(T.accent))
  end
  b.price = UI.text(b, "dim")
  b.price:SetPoint("RIGHT", -6, 0)
  b.price:SetJustifyH("RIGHT")
  b.name = UI.text(b, "body")
  b.name:SetPoint("LEFT", b.icon, "RIGHT", 8, 0)
  b.name:SetPoint("RIGHT", b.price, "LEFT", -6, 0)
  b:SetScript("OnClick", function(self, button)
    local g = self.item
    if not g then return end
    local s = sdb()
    if button == "RightButton" and IsControlKeyDown and IsControlKeyDown() and ns.watch then
      ns.watch.toggle(g.id, g.name, true)   -- a price alert for it (Watch.lua)
      if S.sel and S.sel.id == g.id then updatePost() end
      return
    end
    if button == "RightButton" and s then
      if IsShiftKeyDown() then s.hidden[g.key] = (not s.hidden[g.key]) or nil
      else s.fav[g.key] = (not s.fav[g.key]) or nil end
      collect()
      renderBags()
      return
    end
    selectGroup(g)
  end)
  b:SetScript("OnEnter", function(self)
    local g = self.item
    if not g or not g.slots[1] then return end
    ns.itemTipOwner(self)   -- next to the mouse; "Equipped" only with Shift (ItemTip.lua)
    -- the item's own tooltip, so a name cut short in the row is shown in full; when it has moved in the bags since,
    -- its link, or at least its name
    local shown = pcall(GameTooltip.SetBagItem, GameTooltip, g.slots[1][1], g.slots[1][2])
      and C_Container.GetContainerItemID and C_Container.GetContainerItemID(g.slots[1][1], g.slots[1][2]) == g.id
    if not shown then
      GameTooltip:ClearLines()
      if not (g.link and pcall(GameTooltip.SetHyperlink, GameTooltip, g.link)) then
        GameTooltip:SetText(qualityHex(g.quality) .. g.name .. "|r", 1, 1, 1, 1, true)
      end
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Click to sell. Right-click: favourite. Shift+right-click: hide. Ctrl+right-click: "
      .. ((ns.watch and ns.watch.has(g.id)) and "stop watching its price." or "watch its price."), T.info[1], T.info[2], T.info[3], true)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

local function fillBagRow(b, g)
  local s = sdb()
  b.icon:SetTexture(g.icon)
  b.star:SetShown(s and s.fav[g.key] and true or false)
  local hid = s and s.hidden[g.key]
  b.name:SetText((hid and C_MUTE or qualityHex(g.quality)) .. g.name .. "|r" .. (g.count > 1 and (C_MUTE .. "  x" .. g.count .. "|r") or ""))
  local p = bagPrice(g, s and s.memory[g.key])
  b.price:SetText(p and money(p) or (C_MUTE .. "-|r"))
  b:EdbSelect(S.sel and S.sel.key == g.key)
end

local function buildCurRow(L)
  local b = UI.row(L, LIST_ROW)
  b.price = UI.text(b, "body")
  b.price:SetPoint("LEFT", 12, 0)
  b.tag = UI.text(b, "small")
  b.tag:SetPoint("LEFT", b.price, "RIGHT", 10, 0)
  b.tag:SetTextColor(unpack(T.accent))
  b.left = UI.text(b, "dim")
  b.left:SetPoint("RIGHT", -10, 0)
  b.left:SetWidth(80)
  b.left:SetJustifyH("RIGHT")
  b.qty = UI.text(b, "body")
  b.qty:SetPoint("RIGHT", b.left, "LEFT", -10, 0)
  b.qty:SetWidth(80)
  b.qty:SetJustifyH("RIGHT")
  b:SetScript("OnClick", function(self)
    local r = self.item
    if not r or not r.unit or not S.sel then return end
    S.userPrice = true
    S.unit, S.source = rowPrice(r)
    writePrice(S.unit)
    updateTotals()
  end)
  UI.tip(b, function() return b.item and b.item.unit and "Click to price under this auction" or nil end,
    function() return b.item and b.item.others == 0 and "It's yours, so the price matches it." or nil end)
  return b
end

local function fillCurRow(b, r)
  b.price:SetText(r.unit and money(r.unit) or (C_MUTE .. "bids only|r"))
  b.tag:SetText(r.mine and (r.others > 0 and "incl. yours" or "yours") or "")
  b.qty:SetText(num(r.qty))
  b.left:SetText(fmtLeft(r.left, r.band))
end

local function buildOwnRow(L)
  local b = UI.row(L, LIST_ROW)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetSize(16, 16)
  b.icon:SetPoint("LEFT", 8, 0)
  b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  b.cancel = UI.button(b, "Cancel", 58, 18, "small danger")
  b.cancel:SetPoint("RIGHT", -2, 0)
  b.cancel:SetScript("OnClick", function() cancelAuction(b.item) end)
  b.state = UI.badge(b, 70, 16)
  b.state:SetPoint("RIGHT", b.cancel, "LEFT", -6, 0)
  b.price = UI.text(b, "body")
  b.price:SetPoint("RIGHT", b.state, "LEFT", -8, 0)
  b.price:SetWidth(130)   -- room for thousands of gold with silver and copper
  b.price:SetJustifyH("RIGHT")
  b.qty = UI.text(b, "dim")
  b.qty:SetPoint("RIGHT", b.price, "LEFT", -8, 0)
  b.qty:SetWidth(44)
  b.qty:SetJustifyH("RIGHT")
  b.name = UI.text(b, "body")
  b.name:SetPoint("LEFT", b.icon, "RIGHT", 6, 0)
  b.name:SetPoint("RIGHT", b.qty, "LEFT", -6, 0)
  b:SetScript("OnClick", function(self)
    local a = self.item
    if a and not a.sold then
      request(a.key, a.commodity, true)
      setStatus(("Checking the live auctions for %s..."):format(a.name), T.dim)
    end
  end)
  b:SetScript("OnEnter", function(self)
    local a = self.item
    if not a then return end
    ns.itemTipOwner(self)   -- next to the mouse; "Equipped" only with Shift (ItemTip.lua)
    if a.link then pcall(GameTooltip.SetHyperlink, GameTooltip, a.link)
    elseif a.itemID then pcall(GameTooltip.SetItemByID, GameTooltip, a.itemID) end
    local state, _, lower, from = ownedState(a)
    local e = liveFor(a.ckey, a.itemID, a.commodity)
    if lower and from == "live" then
      GameTooltip:AddLine(("Cheapest other auction: %s"):format(money(lower)), T.bad[1], T.bad[2], T.bad[3])
    elseif lower then
      local it = ns.houseItem and ns.houseItem(a.itemID)
      GameTooltip:AddLine(("Your last scan or search saw one at %s (%s), maybe yours. Not checked live yet."):format(
        money(lower), ns.ago(it and it[4])), T.accent[1], T.accent[2], T.accent[3], true)
    elseif state == "No answer" then
      GameTooltip:AddLine("The auction house didn't answer the live check.", T.mute[1], T.mute[2], T.mute[3], true)
    end
    if e then GameTooltip:AddLine("Live auctions checked " .. ns.ago(e.at) .. ".", T.mute[1], T.mute[2], T.mute[3]) end
    if state ~= "Sold" then
      GameTooltip:AddLine(("Time left: %s"):format(fmtLeft(a.left, a.band)), T.dim[1], T.dim[2], T.dim[3])
      if a.hasBid then GameTooltip:AddLine("Has a bid", T.accent[1], T.accent[2], T.accent[3]) end
      GameTooltip:AddLine("Click to check its live auctions again.", T.info[1], T.info[2], T.info[3], true)
    end
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  UI.tip(b.cancel, "Cancel this auction", function()
    local a = b.item
    local cost = a and try(AH.GetCancelCost, a.id)
    return (cost and cost > 0) and ("Costs " .. money(cost) .. ". One click cancels one auction.") or "One click cancels one auction."
  end)
  return b
end

local function fillOwnRow(b, a)
  b.icon:SetTexture(a.icon)
  b.name:SetText(qualityHex(a.quality) .. a.name .. "|r")
  b.qty:SetText(num(a.qty))
  b.price:SetText(a.unit and money(a.unit) or (C_MUTE .. "-|r"))
  local state, color = ownedState(a)
  b.state:EdbSet(a.cancelling and "Cancelling" or state, a.cancelling and T.mute or color)
  b.cancel:SetShown(not a.sold)
  b.cancel:SetEnabled(not a.cancelling)
end

local function makeFrame()
  local ah = _G.AuctionHouseFrame
  if S.frame or not ah then return S.frame end
  local f = UI.own(CreateFrame("Frame", "EverlookAuctionsSelling", ah))
  f:SetPoint("TOPLEFT", ah, "TOPLEFT", 2, -24)
  f:SetPoint("BOTTOMRIGHT", ah, "BOTTOMRIGHT", -2, (ns.BAR_H or 0) + 2)   -- the bar along the bottom stays visible
  f:SetFrameLevel(ah:GetFrameLevel() + 150)
  f:EnableMouse(true)
  local PLACE = UI.place(f, "sell")   -- Quick sell's colour: where you are
  UI.panel(f, T.bg, T.edge)
  UI.placeEdge(f, PLACE)
  f:Hide()
  S.frame = f

  -- a title strip, so this is never mistaken for Blizzard's own Sell tab
  local head = UI.text(f, "title")
  head:SetPoint("TOPLEFT", 12, -8)
  head:SetText(UI.hex(PLACE) .. "Quick sell|r")
  local headNote = UI.text(f, "mute")
  headNote:SetPoint("LEFT", head, "RIGHT", 10, 0)
  headNote:SetPoint("RIGHT", f, "RIGHT", -112, 0)
  headNote:SetWordWrap(false)
  headNote:SetText("EverlookDB's selling: everything in your bags, priced from the live auctions. Blizzard's Sell tab is separate.")
  -- Sell all (SellAll.lua): the whole bag through your sell rules, one click per post
  f.sellAllBtn = UI.button(f, "Sell all", 92, 20, "small")
  UI.place(f.sellAllBtn, "sell")
  f.sellAllBtn:SetPoint("TOPRIGHT", -10, -5)
  f.sellAllBtn:SetScript("OnClick", function() if ns.sellAll then ns.sellAll.toggle() end end)
  UI.tip(f.sellAllBtn, "Sell all", "Everything in your bags your sell rules cover, one after the other: one click posts one, at the price the rule picks. Cancel undercut is there too.")
  f.mainParts = {}

  ------------------------------------------------------------------------------------------------ bags (left)
  local left = UI.panel(CreateFrame("Frame", nil, f), UI.tint(T.surface, PLACE, UI.WASH_INNER), UI.tint(T.edge, PLACE, UI.WASH_EDGE))
  left:SetPoint("TOPLEFT", 8, -28)
  left:SetPoint("BOTTOMLEFT", 8, 30)
  left:SetWidth(256)
  f.mainParts[#f.mainParts + 1] = left
  local title = UI.text(left, "title")
  title:SetPoint("TOPLEFT", 10, -10)
  title:SetText("Your bags")
  title:SetTextColor(unpack(PLACE))
  f.bagCount = UI.text(left, "mute")
  f.bagCount:SetPoint("TOPRIGHT", -10, -11)
  f.bagCount:SetJustifyH("RIGHT")

  local filter = UI.input(left, 236, 24, { hint = "Filter by name" })
  filter:SetPoint("TOPLEFT", 10, -32)
  filter:HookScript("OnTextChanged", function(self)
    S.filter = self:GetText():lower()
    renderBags()
  end)

  f.modes = {}
  for k, m in ipairs({ { "all", "All" }, { "fav", "Favourites" }, { "hidden", "Hidden" } }) do
    local b = UI.button(left, m[2], 76, 22, "small")
    b:SetPoint("TOPLEFT", 10 + (k - 1) * 80, -62)
    b.mode = m[1]
    b:SetScript("OnClick", function()
      S.mode = m[1]
      f.bags:ScrollToTop()
      renderBags()
    end)
    f.modes[k] = b
  end

  local sep = UI.line(left, true)
  sep:SetPoint("TOPLEFT", 1, -92)
  sep:SetPoint("TOPRIGHT", -1, -92)
  f.bags = UI.list(left, BAG_ROW, buildBagRow, fillBagRow)
  f.bags:SetPoint("TOPLEFT", 1, -93)
  f.bags:SetPoint("BOTTOMRIGHT", -3, 4)

  ------------------------------------------------------------------------------------------------ post panel
  -- Three bands in one visual language. On top, the item on a raised strip: what it is, and two stat blocks (what a
  -- vendor pays, the 30-day low). In the middle, your auction: a two-column grid, labels left of their controls.
  -- At the bottom, the summary on a raised strip: Deposit, Total price and You get as stat blocks, then Post.
  -- A stat block is always the same: a small grey caps label, a big value, a small note under it.
  local P = UI.panel(CreateFrame("Frame", nil, f), UI.tint(T.surface, PLACE, UI.WASH_INNER), UI.tint(T.edge, PLACE, UI.WASH_EDGE))
  P:SetPoint("TOPLEFT", left, "TOPRIGHT", 8, 0)
  P:SetPoint("TOPRIGHT", -8, -28)
  local TOP_H, FOOT_H = 76, 62               -- the item band and the summary band
  local SECT, ROW1, ROW2 = -86, -102, -146   -- the section title, then the tops of the two rows of 24 px controls
  local LAB_X, CTL_X = 12, 84                -- left column: labels, then controls
  local RLAB_W = 80                          -- right column: its labels start this far left of its controls
  local STAT_W, FOOT_W = 136, 112            -- stat blocks in the item band and in the summary band
  P:SetHeight(280)
  f.mainParts[#f.mainParts + 1] = P
  f.needItem = {}
  local function needs(w) f.needItem[#f.needItem + 1] = w; return w end

  -- the two raised strips, a touch of Quick sell's green in them like the panel, each with a line on its inner side
  local bandFill = UI.tint(T.raised, PLACE, UI.WASH_INNER)
  local topBand = P:CreateTexture(nil, "BACKGROUND", nil, -7)
  topBand:SetPoint("TOPLEFT", 1, -1)
  topBand:SetPoint("TOPRIGHT", -1, -1)
  topBand:SetHeight(TOP_H - 1)
  UI.shade(topBand, bandFill, UI.LIFT)
  local topLine = UI.line(P, true)
  topLine:SetPoint("TOPLEFT", 1, -TOP_H)
  topLine:SetPoint("TOPRIGHT", -1, -TOP_H)
  local footBand = P:CreateTexture(nil, "BACKGROUND", nil, -7)
  footBand:SetPoint("BOTTOMLEFT", 1, 1)
  footBand:SetPoint("BOTTOMRIGHT", -1, 1)
  footBand:SetHeight(FOOT_H - 1)
  UI.shade(footBand, bandFill, UI.LIFT)
  local footLine = UI.line(P, true)
  footLine:SetPoint("BOTTOMLEFT", 1, FOOT_H)
  footLine:SetPoint("BOTTOMRIGHT", -1, FOOT_H)

  -- A money value starts big and steps down a size until all of it fits its block: never cut off, even in
  -- thousands of gold.
  local FIT = { "big", "title", "body", "small" }
  local function fit(fs)
    for _, kind in ipairs(FIT) do
      fs:SetFontObject(UI.fontObject(kind))
      local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
      if (w or 0) <= fs.edbFitW then return end
    end
  end
  -- label 10 px at the top, value 15 px from 14 px down, note 11 px from 34 px down (two lines at most)
  local function stat(text, w)
    local b = CreateFrame("Frame", nil, P)
    b:SetSize(w, 58)
    b.label = UI.label(b, text)
    b.label:SetPoint("TOPLEFT", 0, 0)
    b.value = UI.text(b, "big")
    b.value:SetPoint("TOPLEFT", 0, -14)
    b.value:SetWidth(w)
    b.value.edbFitW = w
    hooksecurefunc(b.value, "SetText", fit)
    b.note = UI.text(b, "mute")
    b.note:SetPoint("TOPLEFT", 0, -34)
    b.note:SetWidth(w)
    b.note:SetWordWrap(true)
    if b.note.SetMaxLines then b.note:SetMaxLines(2) end
    return b
  end

  ---------------------------------------------------------------- the item band
  -- the 30-day low at the right edge, what a vendor pays left of it: the first two things to weigh before posting
  local sp = needs(stat("30-DAY LOW", STAT_W))
  sp:SetPoint("TOPRIGHT", -12, -12)
  local vb = needs(stat("SELLS TO VENDOR", STAT_W))
  vb:SetPoint("TOPRIGHT", sp, "TOPLEFT", -12, 0)
  f.vendorPrice, f.vendorNote = vb.value, vb.note
  vb:EnableMouse(true)
  UI.tip(vb, "Sells to vendor", "What a vendor pays for one, right now and with no fee. If it is close to what the "
    .. "auction house gets you after its cut, selling to a vendor is the safer choice: no deposit to lose, no wait.")

  f.icon = UI.icon(P, 40)
  f.icon:SetPoint("TOPLEFT", 12, -14)
  f.name = UI.text(P, "big")   -- one line: a long name ends in "...", the tooltip has all of it
  f.name:SetPoint("TOPLEFT", 62, -15)
  f.name:SetWordWrap(false)
  -- beside the two stat blocks the name has about 145 px: a longer one ("Elixir of the Mongoose", "Bandit Cloak of the
  -- Monkey") steps down to the body size before it is cut off
  hooksecurefunc(f.name, "SetText", function(fs)
    for _, kind in ipairs({ "big", "title", "body" }) do
      fs:SetFontObject(UI.fontObject(kind))
      local w = fs:GetWidth() or 0
      local need = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth() or 0
      if w <= 0 or need <= w then return end
    end
  end)
  f.sub = UI.text(P, "dim")
  f.sub:SetPoint("TOPLEFT", f.name, "BOTTOMLEFT", 0, -6)
  f.sub:SetWordWrap(true)
  if f.sub.SetMaxLines then f.sub:SetMaxLines(3) end
  -- the name and the line under it stop before the stat blocks, or run the whole width when there's no item
  local function nameRoom(on)
    f.name:SetPoint("RIGHT", on and vb or P, on and "LEFT" or "RIGHT", -12, 0)
    f.sub:SetPoint("RIGHT", on and vb or P, on and "LEFT" or "RIGHT", -12, 0)
  end
  nameRoom(true)
  hooksecurefunc(vb, "SetShown", function(_, on) nameRoom(on) end)

  -- the picked item's tooltip on the icon and the name, like anywhere else in the game (vendor price included)
  local hover = needs(CreateFrame("Frame", nil, P))
  hover:SetPoint("TOPLEFT", f.icon, "TOPLEFT")
  hover:SetPoint("BOTTOMRIGHT", f.sub, "BOTTOMRIGHT")
  hover:EnableMouse(true)
  hover:SetScript("OnEnter", function(self)
    local g = S.sel
    if not g then return end
    ns.itemTipOwner(self)   -- next to the mouse; "Equipped" only with Shift (ItemTip.lua)
    if not (g.link and pcall(GameTooltip.SetHyperlink, GameTooltip, g.link)) then pcall(GameTooltip.SetItemByID, GameTooltip, g.id) end
    GameTooltip:Show()
  end)
  hover:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- the 30-day chart is the low's note: one 3 px bar per day on a base line, in the note's 12 px
  local base = UI.line(sp, true)
  base:SetPoint("TOPLEFT", 0, -46)
  base:SetWidth(30 * SPARK_PITCH - 1)
  sp.bars = {}
  for i = 1, 30 do
    local b = sp:CreateTexture(nil, "ARTWORK")
    b:SetWidth(SPARK_PITCH - 1)
    b:SetPoint("BOTTOMLEFT", sp, "TOPLEFT", (i - 1) * SPARK_PITCH, -46)
    b:Hide()
    sp.bars[i] = b
  end
  sp.stats = sp.value
  sp:EnableMouse(true)
  -- hovering shows the day under the pointer (its bar lights up) and the 30-day low, median and high
  local function hovered(self)
    local x = GetCursorPosition() / self:GetEffectiveScale() - (self:GetLeft() or 0)
    local i = math.floor(x / SPARK_PITCH) + 1
    local first = ns.today() - 29
    for _, h in ipairs(self.data or {}) do
      if h[1] - first + 1 == i then return h, i end
    end
  end
  local function showTip(self)
    local h, i = hovered(self)
    if h == self.tipDay and self.tipShown then return end
    self.tipDay, self.tipShown = h, true
    for k, bar in ipairs(self.bars) do
      if bar:IsShown() then bar:SetColorTexture(unpack(k == i and T.text or k == 30 and T.accent or T.edgeHi)) end
    end
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    if h then
      local d = ns.today() - h[1]
      GameTooltip:SetText(money(h[2]), 1, 1, 1)
      GameTooltip:AddLine(d == 0 and "Lowest today" or d == 1 and "Lowest yesterday" or ("Lowest %d days ago"):format(d),
        T.dim[1], T.dim[2], T.dim[3])
    else
      GameTooltip:SetText("Lowest price per day", 1, 1, 1)
    end
    GameTooltip:AddDoubleLine("30-day low", money(self.lo), T.dim[1], T.dim[2], T.dim[3], 1, 1, 1)
    GameTooltip:AddDoubleLine("Median", money(self.med), T.dim[1], T.dim[2], T.dim[3], 1, 1, 1)
    GameTooltip:AddDoubleLine("Highest", money(self.hi), T.dim[1], T.dim[2], T.dim[3], 1, 1, 1)
    GameTooltip:AddLine(("%d of the last 30 days, from your scans and searches."):format(#self.data), T.mute[1], T.mute[2], T.mute[3], true)
    GameTooltip:Show()
  end
  sp:SetScript("OnEnter", function(self)
    if not self.data or #self.data == 0 then return end
    self.tipShown = false
    showTip(self)
    self:SetScript("OnUpdate", showTip)
  end)
  sp:SetScript("OnLeave", function(self)
    self:SetScript("OnUpdate", nil)
    GameTooltip:Hide()
    drawHistory()
  end)
  f.spark = sp

  ---------------------------------------------------------------- your auction
  -- In the order of Blizzard's own Sell frame, as a grid: Quantity and Unit price on the left, Duration and Undercut
  -- by on the right. Every label is the same dim text, centred on its control's row.
  local section = needs(UI.label(P, "YOUR AUCTION"))
  section:SetPoint("TOPLEFT", LAB_X, SECT)
  section:SetTextColor(unpack(PLACE))
  local function lab(text, anchor, x, y)
    local l = needs(UI.text(P, "dim"))
    l:SetPoint("LEFT", anchor, anchor == P and "TOPLEFT" or "LEFT", x, y or 0)
    l:SetText(text)
    return l
  end

  -- quantity: a box and Max (everything of it in your bags)
  lab("Quantity", P, LAB_X, ROW1 - 12)
  f.qty = needs(UI.input(P, 64, 24, { numeric = true, right = true, max = 6 }))
  f.qty:SetPoint("TOPLEFT", CTL_X, ROW1)
  f.qty:HookScript("OnTextChanged", function(self, user)
    if not user then return end
    local n = tonumber(self:GetText())
    if n then
      S.qty = clamp(n, 0, S.avail or 0)
      updateTotals()
    end
  end)
  f.qty:HookScript("OnEditFocusLost", function(self) setQty(tonumber(self:GetText()) or 1) end)
  f.all = needs(UI.button(P, "Max", 52, 24, "small"))
  f.all:SetPoint("LEFT", f.qty, "RIGHT", 4, 0)
  f.all:SetScript("OnClick", function() setQty(S.avail or 1) end)
  UI.tip(f.all, "Max", function() return ("Sell all %s in your bags."):format(num(S.avail or 0)) end)
  -- one short line, for stackable goods only: they go up as one listing that buyers take any amount of
  f.qtyNote = UI.text(P, "mute")
  f.qtyNote:SetPoint("TOPLEFT", CTL_X, ROW1 - 28)

  -- unit price: gold, silver and copper boxes, each with its coin inside, like Blizzard's money input
  lab("Unit price", P, LAB_X, ROW2 - 12)
  local function coinBox(w, max, file)
    -- keep: the price is set as you type; "Undercut cheapest" is the way back to the automatic price
    local e = needs(UI.input(P, w, 24, { numeric = true, right = true, max = max, keep = true }))
    e:SetTextInsets(7, 22, 0, 0)   -- the digits stop short of the coin
    local icon = e:CreateTexture(nil, "OVERLAY")
    icon:SetSize(13, 13)
    icon:SetPoint("RIGHT", -6, 0)
    icon:SetTexture(file)
    return e
  end
  f.gold = coinBox(84, 7, "Interface\\MoneyFrame\\UI-GoldIcon")
  f.gold:SetPoint("TOPLEFT", CTL_X, ROW2)
  f.silver = coinBox(50, 2, "Interface\\MoneyFrame\\UI-SilverIcon")
  f.silver:SetPoint("LEFT", f.gold, "RIGHT", 4, 0)
  -- copper: shown only where the auction house takes copper (showCopper); not in needs, showCopper decides
  f.copper = coinBox(50, 2, "Interface\\MoneyFrame\\UI-CopperIcon")
  f.needItem[#f.needItem] = nil
  f.copper:SetPoint("LEFT", f.silver, "RIGHT", 4, 0)
  local function typed(_, user)
    if not user then return end
    S.userPrice = true
    S.unit = (tonumber(f.gold:GetText()) or 0) * 10000 + math.min(99, tonumber(f.silver:GetText()) or 0) * 100
      + (f.copper:IsShown() and math.min(99, tonumber(f.copper:GetText()) or 0) or 0)
    S.source = "Your price."
    updateTotals()
  end
  f.gold:HookScript("OnTextChanged", typed)
  f.silver:HookScript("OnTextChanged", typed)
  f.copper:HookScript("OnTextChanged", typed)
  f.gold:SetScript("OnTabPressed", function() f.silver:SetFocus() end)
  f.silver:SetScript("OnTabPressed", function() if f.copper:IsShown() then f.copper:SetFocus() else f.gold:SetFocus() end end)
  f.copper:SetScript("OnTabPressed", function() f.gold:SetFocus() end)

  -- where the price comes from, right under it: up to three lines (a deposit warning is long), red when it warns
  f.source = needs(UI.text(P, "mute"))
  f.source:SetPoint("TOPLEFT", CTL_X, ROW2 - 29)
  f.source:SetPoint("RIGHT", P, "RIGHT", -12, 0)
  f.source:SetWordWrap(true)
  if f.source.SetMaxLines then f.source:SetMaxLines(3) end

  -- duration: three buttons ending at the right edge; the picked one lights up in Quick sell's colour (a choice, not
  -- a money action)
  f.durs = {}
  for k, d in ipairs(DURATIONS) do
    local b = needs(UI.button(P, d[2], 40, 24, "small"))
    b:SetPoint("TOPRIGHT", -12 - (#DURATIONS - k) * 44, ROW1)
    UI.place(b, "sell")
    b.dur = d[1]
    b:SetScript("OnClick", function() setDur(d[1]) end)
    f.durs[k] = b
  end
  lab("Duration", f.durs[1], -RLAB_W)

  -- undercut, under the first duration button
  f.cut = needs(UI.input(P, 76, 24, { hint = "1s or 5%", max = 10 }))
  f.cut:SetPoint("TOPLEFT", f.durs[1], "TOPLEFT", 0, ROW2 - ROW1)
  lab("Undercut by", f.cut, -RLAB_W)
  f.cut:SetText(undercutShort())
  f.cut:SetScript("OnEnterPressed", function(self)
    local okSet, why = setUndercut(self:GetText())
    if okSet then
      setStatus("Undercut set to " .. undercutText() .. stepNote() .. ".", T.good)
      S.userPrice = false
      applySuggestion()
      if ns.optionsRefresh then ns.optionsRefresh() end
    else
      setStatus(why, T.bad)
    end
    self:ClearFocus()
  end)
  f.cut:HookScript("OnEditFocusLost", function(self) self:SetText(undercutShort()) end)
  UI.tip(f.cut, "How far under the cheapest auction", function()
    return "1s, 50c, 1c, 1g, 5%, or 0 to match it. Press Enter to keep it."
      .. (priceStep() > 1 and " This auction house only takes whole silver, so prices round down to it." or "")
  end)

  -- back to the automatic price: a small text link at the right of the section's title, shown only once you've set
  -- your own (updateTotals)
  local back = CreateFrame("Button", nil, P)
  back:SetPoint("RIGHT", P, "TOPRIGHT", -12, SECT - 5)
  back:SetHeight(14)
  back.text = UI.text(back, "small")
  back.text:SetPoint("RIGHT")
  back.text:SetJustifyH("RIGHT")
  back.text:SetText("Undercut cheapest")
  back.text:SetTextColor(unpack(PLACE))
  back:SetWidth(math.max(60, math.ceil(back.text:GetStringWidth() or 0) + 2))
  back:SetScript("OnClick", function()
    S.userPrice = false
    applySuggestion()
  end)
  back:HookScript("OnEnter", function() back.text:SetTextColor(unpack(T.text)) end)
  back:HookScript("OnLeave", function() back.text:SetTextColor(unpack(PLACE)) end)
  UI.tip(back, "Undercut cheapest", function()
    return ("Sets the price to the cheapest live auction minus your undercut (%s)."):format(undercutText())
  end)
  back:Hide()
  f.suggest = back

  ---------------------------------------------------------------- the summary band
  -- Deposit, Total price and You get as three equal stat blocks, Post at the right, all centred in the band
  local function summary(text, k)
    local b = needs(stat(text, FOOT_W))
    b:SetPoint("TOPLEFT", P, "BOTTOMLEFT", 12 + (k - 1) * (FOOT_W + 12), FOOT_H / 2 + 23)
    return b
  end
  f.deposit = summary("DEPOSIT", 1).value
  f.total = summary("TOTAL PRICE", 2).value
  -- what you actually get when it sells: the total minus the auction house's cut, the cut in the note
  local net = summary("YOU GET", 3)
  f.net, f.netNote = net.value, net.note

  f.post = UI.button(P, "Post", 120, 30, "primary")
  f.post:SetPoint("RIGHT", P, "BOTTOMRIGHT", -12, FOOT_H / 2)
  f.post:SetScript("OnClick", function() post(false) end)

  -- the server's "are you sure" about a post
  local cf = UI.panel(CreateFrame("Frame", nil, P), T.raised, T.accent)
  cf:SetPoint("BOTTOMLEFT", 8, 8)
  cf:SetPoint("BOTTOMRIGHT", -8, 8)
  cf:SetHeight(38)
  cf:SetFrameLevel(P:GetFrameLevel() + 10)
  cf:EnableMouse(true)
  cf:Hide()
  local ct = UI.text(cf, "small")
  ct:SetPoint("LEFT", 10, 0)
  ct:SetText("The auction house asks you to confirm this post.")
  cf.text = ct
  local yes = UI.button(cf, "Post anyway", 100, 24, "primary")
  yes:SetPoint("RIGHT", -8, 0)
  yes:SetScript("OnClick", confirmPost)
  local no = UI.button(cf, "Don't", 60, 24)
  no:SetPoint("RIGHT", yes, "LEFT", -6, 0)
  no:SetScript("OnClick", function()
    S.warned, S.precheck = nil, nil
    cf:Hide()
    setStatus("Not posted.", T.dim)
    updateTotals()
  end)
  f.confirm = cf

  ------------------------------------------------------------------------------------------------ lists (lower right)
  local Lw = UI.panel(CreateFrame("Frame", nil, f), UI.tint(T.surface, PLACE, UI.WASH_INNER), UI.tint(T.edge, PLACE, UI.WASH_EDGE))
  Lw:SetPoint("TOPLEFT", P, "BOTTOMLEFT", 0, -8)
  Lw:SetPoint("BOTTOMRIGHT", -8, 30)
  f.mainParts[#f.mainParts + 1] = Lw
  f.curBtn = UI.button(Lw, "Current auctions", 128, 22, "small")
  UI.place(f.curBtn, "sell")   -- the view toggles light up in Quick sell's colour, not the gold of an action
  f.curBtn:SetPoint("TOPLEFT", 10, -8)
  f.curBtn:SetScript("OnClick", function() setView("cur") end)
  f.ownBtn = UI.button(Lw, "Your auctions", 112, 22, "small")
  UI.place(f.ownBtn, "sell")
  f.ownBtn:SetPoint("LEFT", f.curBtn, "RIGHT", 4, 0)
  f.ownBtn:SetScript("OnClick", function() setView("own") end)
  local refresh = UI.button(Lw, "Refresh", 70, 22, "small")
  refresh:SetPoint("TOPRIGHT", -10, -8)
  refresh:SetScript("OnClick", function()
    if S.view == "own" then
      wipe(Live.cache)
      wipe(Live.byId)
      wipe(Live.failed)
      queryOwned()
    elseif S.sel then
      Live.cache[S.sel.ckey or ""] = nil
      Live.failed[S.sel.ckey or ""] = nil
      renderCurrent()
      request(S.sel.itemKey, S.sel.commodity, true)
    end
  end)
  f.cutNext = UI.button(Lw, "Cancel undercut", 140, 22, "small danger")
  f.cutNext:SetPoint("LEFT", f.ownBtn, "RIGHT", 12, 0)
  f.cutNext:SetScript("OnClick", function() cancelAuction(nextUndercut()) end)
  UI.tip(f.cutNext, "Cancel your next undercut auction", function()
    local a = nextUndercut()
    if not a then return "None of your auctions is undercut right now." end
    local cost = try(AH.GetCancelCost, a.id)
    return ("%s, at %s.%s One click cancels one auction."):format(a.name, a.unit and money(a.unit) or "-",
      (cost and cost > 0) and (" Costs " .. money(cost) .. ".") or "")
  end)
  f.cutNext:Hide()
  f.info = UI.text(Lw, "mute")
  f.info:SetPoint("RIGHT", refresh, "LEFT", -10, 0)
  f.info:SetJustifyH("RIGHT")

  local function band(cols)
    local bd = UI.headerBand(Lw, 20)
    bd:SetPoint("TOPLEFT", 1, -38)
    bd:SetPoint("TOPRIGHT", -1, -38)
    for _, c in ipairs(cols) do
      local l = UI.label(bd, c[1])
      if c[3] then
        l:SetPoint("RIGHT", bd, "RIGHT", c[2], 0)
        l:SetJustifyH("RIGHT")
      else
        l:SetPoint("LEFT", bd, "LEFT", c[2], 0)
      end
    end
    return bd
  end
  f.curBand = band({ { "PRICE EACH", 12 }, { "AVAILABLE", -116, true }, { "TIME LEFT", -26, true } })
  f.cur = UI.list(Lw, LIST_ROW, buildCurRow, fillCurRow)
  f.cur:SetPoint("TOPLEFT", 1, -58)
  f.cur:SetPoint("BOTTOMRIGHT", -3, 4)
  -- rows stop 18 px short of the band (the scroll bar): the labels sit over the columns' right edges
  f.ownBand = band({ { "ITEM", 30 }, { "QUANTITY", -300, true }, { "PRICE EACH", -180, true }, { "STATUS", -98, true } })
  f.own = UI.list(Lw, LIST_ROW, buildOwnRow, fillOwnRow)
  f.own:SetPoint("TOPLEFT", 1, -58)
  f.own:SetPoint("BOTTOMRIGHT", -3, 4)

  ------------------------------------------------------------------------------------------------ footer
  f.status = UI.text(f, "dim")
  f.status:SetPoint("BOTTOMLEFT", 12, 9)
  f.status:SetPoint("RIGHT", f, "RIGHT", -12, 0)

  f:SetScript("OnShow", function()
    if ns.sellAll then ns.sellAll.onShow() end
    f.cut:SetText(undercutShort())
    collect()
    renderBags()
    updatePost()
    setView(S.view)
    queryOwned()
    -- the item picked before the auction house closed is picked again (this session), while it is still in the bags
    local keep = S.keep
    S.keep = nil
    if keep and not S.sel then
      for _, g in ipairs(S.groups or {}) do
        if g.key == keep.key then
          selectGroup(g)
          if keep.qty and S.avail and S.avail >= 1 then
            S.qty = clamp(keep.qty, 1, S.avail)
            f.qty:SetText(tostring(S.qty))
            updateTotals()
          end
          break
        end
      end
    end
  end)
  return f
end

-- What Sell all (SellAll.lua) uses of Quick sell: the same bags, live prices, posts, cancels and your auctions.
ns.sellCore = {
  S = S, Live = Live, request = request, liveFor = liveFor, collect = collect, prepare = prepare, locate = locate,
  available = available, priceStep = priceStep, undercut = undercut, queryOwned = queryOwned, ownedState = ownedState,
  ownedUnit = ownedUnit, cancelAuction = cancelAuction, postJob = postJob, confirmJob = confirmJob, sdb = sdb,
  setStatus = setStatus, makeFrame = makeFrame, open = function() return ns.openSelling() end,
  qualityHex = qualityHex, buildOwnRow = buildOwnRow, checkOwned = checkOwned,
}

---------------------------------------------------------------------------------------------------------------------
-- The tab under the auction house, after Blizzard's tabs

local function blizzardTabs(selectCurrent)
  local ah = _G.AuctionHouseFrame
  for _, t in ipairs(ah and ah.Tabs or {}) do
    if selectCurrent and ah.selectedTab and t.GetID and t:GetID() == ah.selectedTab then
      pcall(PanelTemplates_SelectTab, t)
    else
      pcall(PanelTemplates_DeselectTab, t)
    end
  end
end

ns.blizzardTabs = blizzardTabs

-- The window's title while one of our tabs is open ("Quick sell", "Shopping"), and Blizzard's own back when it closes
-- (its tab click doesn't set the title again when its view didn't change underneath ours).
function ns.ahTitle(text, color)
  local ah = _G.AuctionHouseFrame
  if not ah then return end
  if text then
    if ah.SetTitle then pcall(ah.SetTitle, ah, color and (ns.UI.hex(color) .. text .. "|r") or text) end
  elseif ah.UpdateTitle then
    pcall(ah.UpdateTitle, ah)
  end
end

local function closeSelling()
  if not S.frame or not S.frame:IsShown() then return end
  S.frame:Hide()
  if S.tab then pcall(PanelTemplates_DeselectTab, S.tab) end
  blizzardTabs(true)
  ns.ahTitle(nil)
end
ns.closeSelling = closeSelling

local function openSelling()
  local f = makeFrame()
  if not f then return end
  if ns.closeSearch then ns.closeSearch() end
  if ns.closeOthers then ns.closeOthers("selling") end
  blizzardTabs(false)
  if S.tab then pcall(PanelTemplates_SelectTab, S.tab) end
  ns.raise(f)
  f:Show()
  ns.ahTitle("Quick sell", ns.T.places.sell)
  ns.noteTab("sell")
  if PlaySound and SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_TAB then pcall(PlaySound, SOUNDKIT.IG_CHARACTER_INFO_TAB) end
end
ns.openSelling = openSelling

-- Quick sell with an item picked (the Crafting tab's right-click on a recipe): true when it is in your bags and the
-- auction house takes it.
function ns.sellItemID(id)
  if not (_G.AuctionHouseFrame and AuctionHouseFrame:IsShown()) then return false end
  openSelling()
  if not S.frame then return false end
  collect()
  for _, g in ipairs(S.groups or {}) do
    if g.id == id then
      selectGroup(g)
      return true
    end
  end
  renderBags()
  return false
end

-- Puts one of our full panels above everything Blizzard shows in the auction house (its buy and sell views sit at
-- high frame levels, and a panel under them opens invisibly). Called on every open, since Blizzard's levels change.
function ns.raise(f)
  local ah = _G.AuctionHouseFrame
  if not (f and ah) then return end
  local top = ah:GetFrameLevel()
  local function walk(frame, depth)
    for _, c in ipairs({ frame:GetChildren() }) do
      if c ~= f and c:IsShown() then
        top = math.max(top, c:GetFrameLevel())
        if depth < 8 then walk(c, depth + 1) end   -- a result row's favorite star sits 6 deep
      end
    end
  end
  walk(ah, 1)
  f:SetFrameStrata(ah:GetFrameStrata())
  f:SetFrameLevel(math.min(top + 20, 9000))
end

-- Our tabs sit after every other tab in the auction house's tab row: Blizzard's and other addons' (Cheap Upgrades puts
-- its tabs after the last one in AuctionHouseFrame.Tabs, so ours leave that list, or both would claim the same spot).
-- Placed by where the other tabs are on screen, so it works whichever addon made its tabs first.
local function bottomRowRight(ah, ours)
  local bottom, best, bestRight = ah:GetBottom(), nil, nil
  if not bottom then return nil end
  local function consider(f)
    if ours[f] or not f.IsShown or not f:IsShown() or not (f.IsObjectType and f:IsObjectType("Button")) then return end
    local top, right = f:GetTop(), f:GetRight()
    -- a tab hangs under the window: its top is at the window's bottom edge
    if top and right and math.abs(top - bottom) <= 12 and (not bestRight or right > bestRight) then best, bestRight = f, right end
  end
  local function walk(f, depth)
    for _, c in ipairs({ f:GetChildren() }) do
      consider(c)
      if depth < 3 then walk(c, depth + 1) end
    end
  end
  walk(ah, 1)
  return best, bestRight
end

function ns.layoutTabs()
  local ah = _G.AuctionHouseFrame
  local list = ns.tabOrder
  if not ah or not list or not list[1] or not ah:IsShown() then return end
  local ours = ns.ourTabs or {}
  local blizz = ah.AuctionsTab or (ah.Tabs and ah.Tabs[#ah.Tabs])
  local after, right = bottomRowRight(ah, ours)
  local first = list[1]
  first:ClearAllPoints()
  if after and right and blizz and blizz:GetTop() then
    -- by position, not by anchoring to another addon's frame (it might anchor to ours: a loop)
    local scale = first:GetEffectiveScale() / ah:GetEffectiveScale()
    first:SetPoint("TOPLEFT", ah, "BOTTOMLEFT", (right - ah:GetLeft()) / scale + (first.templated and -15 or 4),
      (blizz:GetTop() - ah:GetBottom()) / scale)
  elseif blizz then
    first:SetPoint("LEFT", blizz, "RIGHT", first.templated and -15 or 4, 0)
  end
  for i = 2, #list do
    list[i]:ClearAllPoints()
    list[i]:SetPoint("LEFT", list[i - 1], "RIGHT", list[i].templated and -15 or 4, 0)
  end
end

-- Lay out again when the auction house opens (other addons add their tabs then too).
local layoutHooked
local function hookLayout(ah)
  if layoutHooked then return end
  layoutHooked = true
  ah:HookScript("OnShow", function()
    C_Timer.After(0, ns.layoutTabs)
    C_Timer.After(0.5, ns.layoutTabs)
    C_Timer.After(2, ns.layoutTabs)
  end)
end

-- A tab in the auction house's tab row (see layoutTabs), selected in its place's colour. Shared with Shopping.lua.
function ns.makeTab(name, text, onClick, onBlizzard, place)
  local ah = _G.AuctionHouseFrame
  if not ah then return nil end
  local tabsList = ah.Tabs or {}
  local last = ns.lastTab or tabsList[#tabsList] or ah.AuctionsTab
  if not last then return nil end
  local okTab, tab = pcall(CreateFrame, "Button", name, ah, "PanelTabButtonTemplate")
  local templated = okTab and tab ~= nil
  if not templated then tab = UI.button(ah, text, 90, 26) end
  tab:SetID(100)
  if place then UI.place(tab, place) end
  tab:SetText(text)
  if templated then
    -- sized like Blizzard's own auction house tabs (their padding and smallest width), also when the template sizes
    -- it again on show or a screen size change, so the name never runs to the tab's edges
    local function size(self) pcall(PanelTemplates_TabResize, self, 20, nil, 70) end
    size(tab)
    tab:HookScript("OnShow", size)
    tab:HookScript("OnEvent", size)
  end
  tab.templated = templated
  tab:SetPoint("LEFT", last, "RIGHT", templated and -15 or 4, 0)
  tab:SetScript("OnClick", onClick)
  if templated then pcall(PanelTemplates_DeselectTab, tab) end
  ns.lastTab = tab
  -- Blizzard's tabs (and anything that switches its view) close ours. The tab template adds every new tab, ours too,
  -- to ah.Tabs, so only tabs that aren't ours get the hook: hooking our own made each click open and close at once.
  ns.ourTabs = ns.ourTabs or {}
  ns.ourTabs[tab] = true
  ns.tabOrder = ns.tabOrder or {}
  ns.tabOrder[#ns.tabOrder + 1] = tab
  for i = #tabsList, 1, -1 do
    if tabsList[i] == tab then table.remove(tabsList, i) end   -- out of the list other addons place their tabs after
  end
  for _, t in ipairs(tabsList) do
    if not ns.ourTabs[t] then t:HookScript("OnClick", onBlizzard) end
  end
  hookLayout(ah)
  ns.layoutTabs()
  if ah.SetDisplayMode then hooksecurefunc(ah, "SetDisplayMode", onBlizzard) end
  if ns.applySkin then ns.applySkin() end
  return tab
end

-- Which tab the auction house opens on (db.openOn): "browse" (Blizzard's own choice, its Browse tab), "sell" (Quick
-- sell) or "last" (the default: the tab used last, kept in db.lastTab as "sell", "shopping" or Blizzard's tab ID).
-- Only the core tabs are remembered (Buy, Sell, Auctions, Quick sell, Shopping): Gear upgrades and other addons'
-- tabs open only when clicked, never on their own when the auction house opens.
local CORE_TABS = { sell = true, shopping = true, [1] = true, [2] = true, [3] = true }
function ns.isCoreTab(tab) return tab ~= nil and CORE_TABS[tab] == true end
function ns.noteTab(tab)
  local db = ns.db()
  if db and ns.isCoreTab(tab) then db.lastTab = tab end
end

local blizzHooked = {}
local function hookBlizzardTabs()
  local ah = _G.AuctionHouseFrame
  for _, t in ipairs(ah and ah.Tabs or {}) do
    if not blizzHooked[t] and not (ns.ourTabs and ns.ourTabs[t]) and t.GetID then
      blizzHooked[t] = true
      t:HookScript("OnClick", function(self) ns.noteTab(self:GetID()) end)
    end
  end
end

local function makeTab()
  if S.tab then return end
  S.tab = ns.makeTab("EverlookAuctionsSellingTab", "Quick sell", openSelling, closeSelling, "sell")
end

-- Opens the tab db.openOn asks for; called once our tabs are made (Shopping.lua, after the auction house opens).
function ns.openStartTab()
  local db, ah = ns.db(), _G.AuctionHouseFrame
  hookBlizzardTabs()
  if not db or not ah or not ah:IsShown() then return end
  -- a tab remembered by an older version that isn't a core one ("upgrades") is forgotten: the AH opens on Buy
  if db.lastTab ~= nil and not ns.isCoreTab(db.lastTab) then db.lastTab = nil end
  local want = db.openOn or "last"
  local tab = want == "sell" and "sell" or want == "last" and db.lastTab or nil
  if tab == "sell" then
    makeTab()
    openSelling()
  elseif tab == "shopping" then
    if ns.openShopping then ns.openShopping() end
  elseif type(tab) == "number" and tab ~= 1 then
    -- Blizzard's Sell or Auctions tab: clicked as the player would (Browse is where Blizzard opens anyway)
    for _, t in ipairs(ah.Tabs or {}) do
      if not (ns.ourTabs and ns.ourTabs[t]) and t.GetID and t:GetID() == tab and t:IsShown() then
        pcall(t.Click, t)
        break
      end
    end
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Events and commands

local events = {}

function events.AUCTION_HOUSE_SHOW()
  -- the auction house UI is made on this same event (sometimes a frame later)
  C_Timer.After(0.2, function()
    hookSellFrames()
    makeTab()
    makeFrame()
  end)
end

function events.AUCTION_HOUSE_CLOSED()
  -- closed with Quick sell open: put Blizzard's tab and title back, or the next visit opens with no tab selected
  -- (Blizzard doesn't select its tab again when its view is still the same one)
  closeSelling()
  if S.frame then S.frame:Hide() end
  if S.tab then pcall(PanelTemplates_DeselectTab, S.tab) end
  -- live prices are only shown while fresh: the next visit asks again
  wipe(Live.cache)
  wipe(Live.byId)
  wipe(Live.jobs)
  wipe(Live.failed)
  -- the picked item is remembered for the next visit this session (picked again when Quick sell shows)
  if S.sel then S.keep = { key = S.sel.key, qty = S.qty } end
  if S.posting then gateEnd(S.posting.act) end
  if S.cancelPending then gateEnd(S.cancelPending.act) end
  S.posting, S.warned, S.sel, S.cancelPending, S.advance = nil, nil, nil, nil, nil
  S.late, S.owed, S.precheck = nil, nil, nil
  -- your auctions are asked for again next visit; until the answer the list says so instead of showing old ones
  S.owned, S.ownedLoaded = {}, nil
  if S.frame then S.frame.confirm:Hide() end
end

function events.BAG_UPDATE_DELAYED() refreshBags() end


function events.OWNED_AUCTIONS_UPDATED()
  -- the AH log's For sale tab keeps what is up, whichever screen asked
  if ns.purchases and ns.purchases.noteOwned then
    readOwned()
    pcall(ns.purchases.noteOwned, S.owned)
  end
  if not S.frame or not S.frame:IsShown() then return end
  S.ownedLoaded = true
  readOwned()
  renderOwned()
  checkOwned()
end

-- The post went up (via: "event", "chat" or "bags"; late: the word came after we stopped waiting).
posted = function(job, via, late)
  S.posting = nil
  if S.late and S.late.job == job then S.late = nil end
  gateEnd(job.act)
  logEnd(job.rec, "ok", via)
  -- the other ways of hearing about this post may still come: they are this post's, never the next one's
  local n = job.multi and job.multi[2] or 1
  S.owed = { event = math.max(0, n - (job.evN or 0)), chat = math.max(0, n - (job.chatN or 0)), at = GetTime() }
  hold(1)
  -- remembered only once it went up (not on a refused or cancelled post)
  local s = sdb()
  if s and job.key then s.memory[job.key] = { p = job.unit, d = job.dur, q = job.qty, at = time() } end
  if job.onDone then pcall(job.onDone, job) else S.advance = job.key end   -- when that was the last of it, the next item in the list gets picked
  setStatus(("Posted %s x %s at %s each.%s"):format(num(job.qty), job.name, money(job.unit),
    late and " (The auction house's word came late.)" or ""), T.good)
  updateTotals()
  queryOwned()
  -- the new auction shows in the list after a moment
  C_Timer.After(0.5, function()
    if S.sel and S.sel.id == job.id and S.frame:IsShown() then request(S.sel.itemKey, S.sel.commodity, true) end
  end)
end

-- Our confirm is up but the post went through anyway (confirmed in Blizzard's own box): ours goes, the post counts.
local function adoptWarned()
  if S.warned and not S.posting then
    S.posting, S.warned = S.warned, nil
    if S.frame then S.frame.confirm:Hide() end
  end
end

-- A word that belongs to a post already counted (its event after its chat line, or the other way round).
local function owed(via)
  local o = S.owed
  if not o or GetTime() - o.at > OWED_FOR or (o[via] or 0) <= 0 then return false end
  o[via] = o[via] - 1
  return true
end

-- An auction went up: the game's event, or its chat line ("Auction created."). Counted for the post out, else for a
-- post we stopped waiting for a moment ago.
local function created(via)
  adoptWarned()
  if owed(via) then return end
  local job = S.posting
  if not job then
    local l = S.late
    if l and GetTime() <= l.untilT then posted(l.job, via, true) end
    return
  end
  if via == "chat" then job.chatN = (job.chatN or 0) + 1 else job.evN = (job.evN or 0) + 1 end
  if not job.multi then posted(job, via); return end
  -- one auction of a multisell is up; AUCTION_MULTISELL_UPDATE counts them when the client sends it
  job.heard, job.created = GetTime(), math.max(job.evN or 0, job.chatN or 0)
  if not job.counted then
    job.multi[1] = math.min(job.created, job.multi[2])
    if job.multi[1] >= job.multi[2] then posted(job, via); return end
  end
  updateTotals()
end
S.created = created

function events.AUCTION_HOUSE_AUCTION_CREATED() created("event") end

function events.AUCTION_MULTISELL_START(total)
  adoptWarned()
  local job = S.posting
  if not job then return end
  job.multi, job.heard, job.counted = { 0, tonumber(total) or job.qty }, GetTime(), true
  updateTotals()
end

function events.AUCTION_MULTISELL_UPDATE(done, total)
  local job = S.posting
  if not job then return end
  job.multi, job.heard, job.counted = { tonumber(done) or 0, tonumber(total) or job.qty }, GetTime(), true
  if job.multi[1] >= job.multi[2] then posted(job, "event") else updateTotals() end
end

function events.AUCTION_MULTISELL_FAILURE()
  local job = S.posting
  if not job then return end
  S.posting = nil
  gateEnd(job.act)
  local done = job.multi and job.multi[1] or 0
  setStatus(("Posting stopped after %d of %d."):format(done, job.qty), T.bad)
  logEnd(job.rec, "refused", ("stopped after %d of %d"):format(done, job.qty))
  updateTotals()
  queryOwned()
end

function events.AUCTION_HOUSE_POST_WARNING()
  if S.posting and S.frame and S.frame:IsShown() then askConfirm(S.posting) end
end

-- The game's own words for why something failed ("Not enough money for the deposit"), for a second: a failed post
-- gets them appended. Both the auction house's error event and the red text at the top of the screen count.
local lastError   -- { text, at }
local function noteError(text)
  if type(text) ~= "string" or text == "" or (issecretvalue and issecretvalue(text)) then return end
  lastError = { text = text, at = GetTime() }
  if S.postFailed and GetTime() - S.postFailed.at <= 1 then
    local rec = S.postFailed.rec
    S.postFailed = nil
    setStatus("The post didn't go through: " .. text, T.bad)
    if rec and ns.ahq and ns.ahq.clean then rec.why = ns.ahq.clean(text, 120) end
  end
end
function events.UI_ERROR_MESSAGE(_, text) noteError(text) end

-- The auction house refused something with no post out: a cancel waiting for its word is the one it refused.
local function cancelRefused(text)
  local p = S.cancelPending
  if not p or S.posting then return end
  S.cancelPending = nil
  gateEnd(p.act)
  if p.a then p.a.cancelling = nil end
  setStatus("Couldn't cancel" .. ((text and text ~= "") and (": " .. text) or ".") , T.bad)
  logEnd(p.rec, "refused", text)
  queryOwned()
  renderOwned()
end
function events.AUCTION_HOUSE_SHOW_ERROR(err)
  local get = _G.AuctionHouseUtil and AuctionHouseUtil.GetErrorText
  local okText, text = false, nil
  if get then okText, text = pcall(get, err) end
  if not okText or type(text) ~= "string" or (issecretvalue and issecretvalue(text)) then text = nil end
  if text then noteError(text) end
  cancelRefused(text)
end

function events.AUCTION_HOUSE_POST_ERROR()
  local job = S.posting
  if not job then return end
  gateEnd(job.act)
  S.posting = nil
  -- the reason may come just before or just after this event
  if lastError and GetTime() - lastError.at <= 1 then
    setStatus("The post didn't go through: " .. lastError.text, T.bad)
    logEnd(job.rec, "refused", lastError.text)
  else
    setStatus("The post didn't go through.", T.bad)
    S.postFailed = { at = GetTime(), rec = job.rec }
    logEnd(job.rec, "refused")
  end
  updateTotals()
end

-- A cancel went through: the game's event (with the auction's ID), or its chat line. Another auction's cancel (from
-- Blizzard's own list) doesn't answer ours.
local function cancelled(id)
  local p = S.cancelPending
  if p and id and p.id and id ~= p.id then return end
  if p then gateEnd(p.act); logEnd(p.rec, "ok") end
  -- the word about a cancel we stopped waiting for: it did reach the auction house
  local l = S.lastCancel
  if not p and l and l.rec and (id == nil or id == l.id) then logEnd(l.rec, "ok", "late") end
  S.cancelPending = nil
  if not S.frame or not S.frame:IsShown() then return end
  setStatus("Auction cancelled.", T.good)
  queryOwned()
end
S.cancelled = cancelled
function events.AUCTION_CANCELED(auctionID) cancelled(okv(auctionID)) end

-- The chat lines the game prints for a post or a cancel: some clients send them when the events don't come.
local function systemLine(text)
  if type(text) ~= "string" or (issecretvalue and issecretvalue(text)) then return end
  local started, removed = rawget(_G, "ERR_AUCTION_STARTED"), rawget(_G, "ERR_AUCTION_REMOVED")
  if started and text == started and (S.posting or S.late or S.owed) then
    created("chat")
    if ns.sellAllEvent then pcall(ns.sellAllEvent, "AUCTION_HOUSE_AUCTION_CREATED") end
  elseif removed and text == removed and S.cancelPending then
    cancelled(nil)
    if ns.sellAllEvent then pcall(ns.sellAllEvent, "AUCTION_CANCELED") end
  end
end
S.systemLine = systemLine
local chat = CreateFrame("Frame")
pcall(chat.RegisterEvent, chat, "CHAT_MSG_SYSTEM")
chat:SetScript("OnEvent", function(_, _, text) systemLine(text) end)

-- The auction house's gate or status changed: Post and Cancel undercut follow it, and a stuck auction house says so.
if ns.ahq and ns.ahq.onChange then
  ns.ahq.onChange(function()
    if not (S.frame and S.frame:IsShown()) then return end
    updateTotals()
    renderOwned()
    if ns.sellAllEvent then pcall(ns.sellAllEvent, "AHQ_CHANGED") end   -- Sell all's button follows it too
    local t = ns.ahq.statusText and ns.ahq.statusText()
    if t then setStatus(t, T.bad) end
  end)
end

local ev = CreateFrame("Frame")
for e in pairs(events) do pcall(ev.RegisterEvent, ev, e) end   -- some events may not exist in this client
ev:SetScript("OnEvent", function(_, e, ...)
  events[e](...)
  -- Sell all (SellAll.lua) shows the same posts, cancels, bags and auctions
  if ns.sellAllEvent then pcall(ns.sellAllEvent, e) end
end)

local prevSlash, prevHelp = ns.slash, ns.help
function ns.slash(msg)
  if msg == "sell" or msg == "selling" or msg == "quicksell" or msg == "quick sell" then
    if _G.AuctionHouseFrame and AuctionHouseFrame:IsShown() then
      makeTab()
      openSelling()
    else
      ns.say("open the auction house first.")
    end
    return true
  end
  local arg = msg:match("^undercut%s*(.*)$")
  if not arg then return prevSlash and prevSlash(msg) or false end
  if arg == "" then
    ns.say("undercut is " .. undercutText() .. stepNote() .. ". Set it with /eah undercut 1s, 50c, 1g, 5% or 0, for example /eah undercut 1c.")
    return true
  end
  local okSet, why = setUndercut(arg)
  if not okSet then
    ns.say(why)
    return true
  end
  if ns.undercutChanged then ns.undercutChanged() end
  ns.say("undercut set to " .. undercutText() .. stepNote() .. ".")
  return true
end

-- The undercut changed (here, by /eah undercut or in the options): the open Quick sell and options show it, and a
-- price that wasn't typed by hand follows it.
function ns.undercutChanged()
  if S.frame then
    S.frame.cut:SetText(undercutShort())
    if S.frame:IsShown() then applySuggestion() end
  end
  if ns.optionsRefresh then ns.optionsRefresh() end
end

function ns.help()
  if prevHelp then prevHelp() end
  print("  /eah sell  open the Quick sell tab (auction house open)")
  print(("  /eah undercut 1s, 50c, 5%% or 0  how far under the cheapest auction to price (now %s)"):format(undercutText()))
end
