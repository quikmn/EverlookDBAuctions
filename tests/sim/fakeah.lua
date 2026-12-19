-- The fake auction house. Its listings come from the real data: per item the scan's lowest price and how many are up
-- (this house's newest scan, or the Price Feed's when that is newer), and above it more listings at the prices the
-- item's history saw (its daily lows), so code that walks the listings to buy a whole amount meets dearer ones.
-- SIM.listings(id) -> { { unit, qty }, ... } cheapest first (made on first ask, then kept).
-- SIM.installAH(ns) puts fake searches in place of the search queue's (ns.ahq.browse / items / searchKeys / cancel):
-- each answers after a short wait on the game clock, or never while SIM.hang is set (a search that never answers).
-- Blizzard's auction house frame is a deep tree of frames, like the real one, so overlap checks have something to
-- compare against.

SIM.HOUSE = "CAMWOW EU5 Realm 4 PvP-Alliance"
SIM.FEED = "EU-6946-Alliance"
SIM.lists = {}
SIM.ANSWER_SECS = 0.5

local function houseRow(id)
  local h = type(EverlookAuctionsDB) == "table" and EverlookAuctionsDB.houses and EverlookAuctionsDB.houses[SIM.HOUSE]
  local mine = h and h.items and h.items[id]
  local feed = type(EverlookDBAuctionsShared) == "table" and EverlookDBAuctionsShared.houses and EverlookDBAuctionsShared.houses[SIM.FEED]
  local theirs = feed and feed.items and feed.items[id]
  if type(theirs) == "table" and (type(mine) ~= "table" or (tonumber(theirs[4]) or 0) > (tonumber(mine[4]) or 0)) then return theirs end
  return type(mine) == "table" and mine or nil
end
SIM.houseRow = houseRow

function SIM.listings(id)
  id = tonumber(id)
  if not id then return {} end
  local l = SIM.lists[id]
  if l then return l end
  l = {}
  local low, qty
  if SIM.pyScan then low, qty = SIM.pyScan(id) else
    local row = houseRow(id)
    low, qty = row and tonumber(row[1]), row and tonumber(row[2]) or 1
  end
  qty = tonumber(qty) or 1
  if low and low > 0 then
    qty = math.max(1, math.floor(qty or 1))
    -- the cheapest: a fifth of what is up (at least one), at the scan's price
    local first = math.max(1, math.floor(qty / 5))
    l[#l + 1] = { low, first }
    local left = qty - first
    -- the rest at the history's daily lows above it (dearest last), else 10%, 25%, 60% above the lowest
    local h = EverlookAuctionsDB.houses[SIM.HOUSE]
    local days = SIM.pyDays and SIM.pyDays(id) or (h and h.days and h.days[id])
    local prices = {}
    if type(days) == "table" then
      for _, p in pairs(days) do if type(p) == "number" and p > low then prices[#prices + 1] = p end end
    end
    table.sort(prices)
    if #prices == 0 then prices = { math.floor(low * 1.1), math.floor(low * 1.25), math.floor(low * 1.6) } end
    local steps = math.min(#prices, 4)
    for i = 1, steps do
      local p = prices[math.max(1, math.floor(i * #prices / steps))]
      local n = (i == steps) and left or math.floor(left / (steps - i + 1))
      if n > 0 then l[#l + 1] = { p, n }; left = left - n end
    end
    if left > 0 then l[#l][2] = l[#l][2] + left end
  end
  SIM.lists[id] = l
  return l
end

-- commodities: stackable trade goods and consumables; gear is one auction per item
function SIM.isCommodity(id)
  local it = SIM.item(id)
  if not it then return true end
  return (it.stack or 1) > 1
end

local function entry(id)
  local l = SIM.listings(id)
  if #l == 0 then return nil end
  local q = 0
  for _, x in ipairs(l) do q = q + x[2] end
  return { itemKey = { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }, minPrice = l[1][1], totalQuantity = q,
    containsOwnerItem = false }
end

-- every item that has listings (from this house's scan and the Price Feed)
function SIM.allIds()
  if SIM.ids then return SIM.ids end
  if SIM.pyIds then SIM.ids = SIM.pyIds(); return SIM.ids end
  local seen, out = {}, {}
  local h = EverlookAuctionsDB.houses[SIM.HOUSE]
  for id in pairs(h and h.items or {}) do if not seen[id] then seen[id] = true; out[#out + 1] = id end end
  local feed = EverlookDBAuctionsShared and EverlookDBAuctionsShared.houses and EverlookDBAuctionsShared.houses[SIM.FEED]
  for id in pairs(feed and feed.items or {}) do if type(id) == "number" and not seen[id] then seen[id] = true; out[#out + 1] = id end end
  table.sort(out)
  SIM.ids = out
  return out
end

local function later(fn)
  if SIM.hang then return end
  C_Timer.After(SIM.ANSWER_SECS, fn)
end

local QUALITY = { UncommonQuality = 2, RareQuality = 3, EpicQuality = 4, PoorQuality = 0, CommonQuality = 1 }

function SIM.installAH(ns)
  local Q = ns.ahq
  if not Q then return end
  SIM.Q = Q
  SIM.realQ = { browse = Q.browse, items = Q.items, searchKeys = Q.searchKeys, cancel = Q.cancel, owned = Q.owned }
  Q.browse = function(text, id, opts, cb)
    opts = opts or {}
    SIM.searches[#SIM.searches + 1] = { kind = "browse", text = text, id = id, owner = opts.owner }
    local job = { owner = opts.owner }
    later(function()
      if job.cancelled then return end
      local entries = {}
      if id then
        local e = entry(id)
        if e then entries[1] = e end
      elseif opts.all then
        local quality, classes = {}, {}
        for _, f in ipairs(opts.filters or {}) do if QUALITY[f] then quality[QUALITY[f]] = true end end
        for _, c in ipairs(opts.classes or {}) do classes[c.classID] = true end
        local want = text and text ~= "" and text:lower() or nil
        for _, x in ipairs(SIM.allIds()) do
          local it = SIM.item(x)
          if it and (not next(quality) or quality[it.quality]) and (not next(classes) or classes[it.classID])
            and (not want or it.name:lower():find(want, 1, true)) then
            local e = entry(x)
            if e then entries[#entries + 1] = e end
          end
        end
        if opts.onProgress then pcall(opts.onProgress, math.floor(#entries / 2)) end
      else
        local x = SIM.idByName(text or "")
        local e = x and entry(x)
        if e then entries[1] = e end
      end
      cb({ ok = true, full = true, entries = entries })
    end)
    return job
  end
  Q.searchKeys = function(keys, opts, cb)
    SIM.searches[#SIM.searches + 1] = { kind = "keys", n = #(keys or {}), owner = opts and opts.owner }
    later(function()
      local entries = {}
      for _, k in ipairs(keys or {}) do local e = entry(k.itemID); if e then entries[#entries + 1] = e end end
      cb({ ok = true, full = true, entries = entries })
    end)
    return {}
  end
  Q.items = function(key, opts, cb)
    opts = opts or {}
    SIM.searches[#SIM.searches + 1] = { kind = "items", id = key and key.itemID, owner = opts.owner }
    local job = { owner = opts.owner }
    later(function() if not job.cancelled then cb(key, true, true) end end)
    return job
  end
  Q.cancel = function() end
  Q.owned = function(_, cb) later(function() if cb then cb(true) end end) end
  SIM.fakeQ = { browse = Q.browse, items = Q.items, searchKeys = Q.searchKeys, cancel = Q.cancel, owned = Q.owned }
end

-- The auction house stops answering: the addon's real search queue (AHQuery.lua) sends its searches and no event
-- ever comes back, so its own give-up rules are what end a search. SIM.silentAH(false) puts the fake answers back.
function SIM.silentAH(on)
  local Q = SIM.Q
  if not Q then return end
  for k, fn in pairs(on and SIM.realQ or SIM.fakeQ) do Q[k] = fn end
end

-- The results the addon reads after an items search.
C_AuctionHouse = C_AuctionHouse or {}
local A = C_AuctionHouse
A.GetItemKeyInfo = function(key) local it = SIM.item(key.itemID); return { itemID = key.itemID, itemName = it and it.name, isCommodity = SIM.isCommodity(key.itemID), quality = it and it.quality } end
A.GetNumCommoditySearchResults = function(id) return #SIM.listings(id) end
A.GetCommoditySearchResultInfo = function(id, i)
  local l = SIM.listings(id)[i]
  if l then return { itemID = id, unitPrice = l[1], quantity = l[2], numOwnerItems = 0, auctionID = id * 100 + i } end
end
A.HasFullCommoditySearchResults = function() return true end
A.GetNumItemSearchResults = function(key)
  local n = 0
  for _, l in ipairs(SIM.listings(key.itemID)) do n = n + l[2] end
  return math.min(n, 200)
end
-- gear: one auction per item, so a listing of qty n is n auctions at that price
A.GetItemSearchResultInfo = function(key, i)
  local k = 0
  for j, l in ipairs(SIM.listings(key.itemID)) do
    for _ = 1, l[2] do
      k = k + 1
      if k == i then return { itemKey = key, auctionID = key.itemID * 1000 + k, buyoutAmount = l[1], quantity = 1, owners = {} } end
    end
  end
end
A.HasFullItemSearchResults = function() return true end
A.GetItemSearchResultsQuantity = function(key) return A.GetNumItemSearchResults(key) end
A.IsThrottledMessageSystemReady = function() return true end
A.SupportsCopperValues = function() return true end
A.GetBrowseResults = function() return {} end
A.HasFullBrowseResults = function() return true end
A.GetItemCommodityStatus = function() return 2 end
A.ReplicateItems = A.ReplicateItems or function() end
A.GetNumReplicateItems = function() return 0 end
A.SendBrowseQuery = function() end
A.SendSearchQuery = function() end
A.SearchForItemKeys = function() end
A.QueryOwnedAuctions = function() end
A.GetNumOwnedAuctions = function() return 0 end
A.GetOwnedAuctionInfo = function() return nil end
A.MakeItemKey = function(id) return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 } end
A.GetAuctionItemSubClasses = function() return {} end
A.CalculateCommodityDeposit = function() return 100 end
A.CalculateItemDeposit = function() return 100 end

-- Blizzard's auction house window: hidden until a scenario opens it. Its children go 9 levels deep (a result row's
-- favourite star sits 6 down), the deepest at frame level 60, as in the real one.
do
  local ah = CreateFrame("Frame", "AuctionHouseFrame", UIParent)
  ah.w, ah.h, ah.level, ah.strata = 800, 600, 10, "HIGH"
  ah.shown = false
  local p = ah
  for depth = 1, 9 do
    local c = CreateFrame("Frame", nil, p)
    rawset(c, "sim", true)
    c.level = 10 + depth * 5 + (depth == 9 and 5 or 0)
    c.w, c.h = 760, 500
    p = c
  end
  SIM.ahDeepest = p.level
  AuctionHouseFrame.CategoriesList = CreateFrame("Frame", nil, ah)
  AuctionHouseFrame.BrowseResultsFrame = CreateFrame("Frame", nil, ah)
  AuctionHouseFrame.SearchBar = CreateFrame("Frame", nil, ah)
  AuctionHouseFrame.SearchBar.SearchBox = CreateFrame("EditBox", nil, AuctionHouseFrame.SearchBar)
  AuctionHouseFrame.SearchBar.SearchButton = CreateFrame("Button", nil, AuctionHouseFrame.SearchBar)
  AuctionHouseFrame.ItemBuyFrame = CreateFrame("Frame", nil, ah)
  AuctionHouseFrame.CommoditiesBuyFrame = CreateFrame("Frame", nil, ah)
  AuctionHouseFrame.ItemSellFrame = CreateFrame("Frame", nil, ah)
  AuctionHouseFrame.CommoditiesSellFrame = CreateFrame("Frame", nil, ah)
  AuctionHouseFrame.AuctionsFrame = CreateFrame("Frame", nil, ah)
  AuctionHouseFrame.CategoriesList.shown = true
  for _, k in ipairs({ "CategoriesList", "BrowseResultsFrame", "SearchBar", "ItemBuyFrame", "CommoditiesBuyFrame", "ItemSellFrame", "CommoditiesSellFrame", "AuctionsFrame" }) do rawset(AuctionHouseFrame[k], "sim", true) end
  -- Blizzard's three tabs along the bottom: Buy, Sell, Auctions
  ah.Tabs = {}
  for i = 1, 3 do
    local t = CreateFrame("Button", "AuctionHouseFrameTab" .. i, ah)
    rawset(t, "sim", true)
    t.id, t.w, t.h = i, 100, 32
    ah.Tabs[i] = t
  end
  ah.BuyTab, ah.SellTab, ah.AuctionsTab = ah.Tabs[1], ah.Tabs[2], ah.Tabs[3]
  ah.selectedTab = 1
  function AuctionHouseFrame.SetDisplayMode() end
  function AuctionHouseFrame.GetDisplayMode() return "Buy" end
  AuctionHouseFrameDisplayMode = { Buy = "Buy", ItemBuy = "ItemBuy", CommoditiesBuy = "CommoditiesBuy", ItemSell = "ItemSell", CommoditiesSell = "CommoditiesSell", Auctions = "Auctions" }
end
function SIM.openAH()
  AuctionHouseFrame.shown = true
end
function SIM.closeAH()
  AuctionHouseFrame.shown = false
end
