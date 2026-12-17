-- Health self-test: what the game gives this addon right now, saved with the scans (EverlookAuctionsDB.health) so
-- EverlookDB.com can tell a game update that broke something apart from real prices, and its canary can warn early.
-- Only words, true/false and counts are kept: never a GUID, a name or a realm.
--   build, addon    the client build and this addon's version
--   day             the date of the last check
--   realm           "ok" or "empty": whether GetRealmName answers (WoW Forever answers "" since build 71037; the
--                   addon then finds the realm itself, see readRealm)
--   item            "ok", "slow" (not loaded within a few seconds) or "none" (no item API)
--   missing         auction APIs that are not there (a full scan can't work without them)
--   errors          how many different problems the addon caught and got past in the last 7 days (the error ledger,
--                   db.errors: where and the message are in the saved data, only the count is here)
--   scan            the full scan's counters (db.counters): how scans ended (done, noanswer, late, closed, stalled,
--                   empty, refused), unreadable rows, lists that grew, saved data reset; counts only
local _, ns = ...

-- what a full scan needs, on the auction API this client has
local MODERN = {
  "GetBuildInfo", "GetServerTime", "C_AuctionHouse.ReplicateItems", "C_AuctionHouse.GetNumReplicateItems",
  "C_AuctionHouse.GetReplicateItemInfo", "C_AuctionHouse.GetReplicateItemLink", "C_AuctionHouse.GetReplicateItemTimeLeft",
}
local CLASSIC = { "GetBuildInfo", "GetServerTime", "QueryAuctionItems", "GetAuctionItemInfo", "GetNumAuctionItems" }
local PROBE_ITEM = 2589  -- Linen Cloth: in every client

local function lookup(path)
  local t = _G
  for part in path:gmatch("[^.]+") do
    if type(t) ~= "table" then return nil end
    t = t[part]
  end
  return t
end

local function call(f, ...)
  if type(f) ~= "function" then return nil end
  local okCall, a, b = pcall(f, ...)
  if okCall then return a, b end
  return nil
end

local function itemName(id)
  local get = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if type(get) ~= "function" then return nil, false end
  local name = call(get, id)
  return type(name) == "string" and name ~= "" and name or nil, true
end

-- Run the test and return the health table (in `db`). Never throws: a broken API is what it reports.
function ns.HealthCheck(db, version)
  local v, b = call(GetBuildInfo)
  local h = {
    build = (type(v) == "string" and b) and (v .. "." .. tostring(b)) or "?",
    addon = version,
    day = call(date, "%Y-%m-%d"),
  }
  db.health = h
  -- the income log's own checks (counts only, no names)
  if ns.ledger and ns.ledger.audit then
    local okA, au = pcall(ns.ledger.audit)
    if okA and type(au) == "table" then
      h.ledger = { visits = au.visits, off = au.off, setAside = au.setAside, errors = au.errors,
        noInvoice = au.noInvoice, depFromPost = au.depFromPost, blocked = au.blocked }
    end
  end
  local missing = {}
  for _, name in ipairs((C_AuctionHouse or not QueryAuctionItems) and MODERN or CLASSIC) do
    if type(lookup(name)) ~= "function" then missing[#missing + 1] = name end
  end
  h.missing = #missing > 0 and missing or nil
  local realm = call(GetRealmName)
  h.realm = (type(realm) == "string" and realm ~= "") and "ok" or "empty"
  local name, api = itemName(PROBE_ITEM)
  if not api then
    h.item = "none"
  elseif name then
    h.item = "ok"
  else
    h.item = "slow"
    if C_Item and C_Item.RequestLoadItemDataByID then call(C_Item.RequestLoadItemDataByID, PROBE_ITEM) end
    if C_Timer and C_Timer.After then C_Timer.After(10, function() if itemName(PROBE_ITEM) then h.item = "ok" end end) end
  end
  local okE, errs = pcall(function() return ns.recentErrors and ns.recentErrors() end)
  h.errors = okE and type(errs) == "table" and #errs or 0
  if type(db.counters) == "table" then
    local scan
    for k, v in pairs(db.counters) do
      if type(k) == "string" and type(v) == "number" then scan = scan or {}; scan[k] = v end
    end
    h.scan = scan
  end
  return h
end

---------------------------------------------------------------------------------------------------------------------
-- Patch-day self-check: the client build is kept (db.patch); on a new one, at the first auction house visit, the
-- auction house functions the addon's buttons use are looked at once more (only whether they are there, and one
-- side-effect-free call). Never a search or a post just to test. Something gone: one line in chat, and /eah status
-- names it. db.patch = { build, at, missing = { names }, odd = { names } }: words only.

-- What each part of the addon needs; the player hears the part's name, /eah status the function's.
local RELY = {
  { "posting", { "C_AuctionHouse.PostItem", "C_AuctionHouse.PostCommodity", "C_AuctionHouse.ConfirmPostItem",
      "C_AuctionHouse.ConfirmPostCommodity", "C_AuctionHouse.CalculateItemDeposit", "C_AuctionHouse.CalculateCommodityDeposit",
      "C_AuctionHouse.GetAvailablePostCount", "C_AuctionHouse.GetItemKeyFromItem", "ItemLocation.CreateFromBagAndSlot" } },
  { "cancelling", { "C_AuctionHouse.CancelAuction", "C_AuctionHouse.CanCancelAuction", "C_AuctionHouse.GetCancelCost",
      "C_AuctionHouse.QueryOwnedAuctions", "C_AuctionHouse.GetNumOwnedAuctions", "C_AuctionHouse.GetOwnedAuctionInfo" } },
  { "buying", { "C_AuctionHouse.PlaceBid", "C_AuctionHouse.StartCommoditiesPurchase",
      "C_AuctionHouse.ConfirmCommoditiesPurchase", "C_AuctionHouse.CancelCommoditiesPurchase",
      "C_AuctionHouse.GetQuoteDurationRemaining" } },
  { "live prices", { "C_AuctionHouse.SendBrowseQuery", "C_AuctionHouse.SendSearchQuery", "C_AuctionHouse.GetBrowseResults",
      "C_AuctionHouse.HasFullBrowseResults", "C_AuctionHouse.RequestMoreBrowseResults", "C_AuctionHouse.GetItemKeyInfo",
      "C_AuctionHouse.GetNumItemSearchResults", "C_AuctionHouse.GetItemSearchResultInfo",
      "C_AuctionHouse.HasFullItemSearchResults", "C_AuctionHouse.RequestMoreItemSearchResults",
      "C_AuctionHouse.GetNumCommoditySearchResults", "C_AuctionHouse.GetCommoditySearchResultInfo",
      "C_AuctionHouse.HasFullCommoditySearchResults", "C_AuctionHouse.RequestMoreCommoditySearchResults",
      "C_AuctionHouse.IsThrottledMessageSystemReady" } },
  { "price updates", { "C_AuctionHouse.ReplicateItems", "C_AuctionHouse.GetNumReplicateItems",
      "C_AuctionHouse.GetReplicateItemInfo", "C_AuctionHouse.GetReplicateItemLink" } },
}
ns.patchRely = RELY

local function isSecret(v)
  local f = rawget(_G, "issecretvalue")
  if type(f) ~= "function" then return false end
  local okS, s = pcall(f, v)
  return not okS or s and true or false
end

-- The client build as text ("1.16.1.71427"), or nil when the game doesn't say.
local function buildText()
  local v, b = call(rawget(_G, "GetBuildInfo"))
  if isSecret(v) or isSecret(b) or type(v) ~= "string" then return nil end
  return v .. "." .. tostring(b)
end
ns.buildText = buildText

-- Runs the check (when the build is new, or force). Returns the parts that lost something (names), or nil when it
-- didn't run. Says it once in chat when something is gone.
function ns.PatchCheck(db, force)
  if type(db) ~= "table" then return nil end
  local build = buildText() or "?"
  local p = type(db.patch) == "table" and db.patch or nil
  if p and p.build == build and p.at and not force then return nil end
  local missing, parts = {}, {}
  for _, part in ipairs(RELY) do
    local lost = false
    for _, name in ipairs(part[2]) do
      if type(lookup(name)) ~= "function" then missing[#missing + 1] = name; lost = true end
    end
    if lost then parts[#parts + 1] = part[1] end
  end
  -- changed, not gone: what the answers look like (side-effect free calls and Blizzard's own frames)
  local odd = {}
  local AH = rawget(_G, "C_AuctionHouse")
  if type(AH) == "table" and type(AH.IsThrottledMessageSystemReady) == "function" then
    local okR, r = pcall(AH.IsThrottledMessageSystemReady)
    if not okR or (type(r) ~= "boolean" and not isSecret(r)) then odd[#odd + 1] = "IsThrottledMessageSystemReady answers " .. (okR and type(r) or "an error") end
  end
  local sorts = rawget(_G, "Enum") and Enum.AuctionHouseSortOrder
  if type(sorts) ~= "table" or sorts.Price == nil then odd[#odd + 1] = "Enum.AuctionHouseSortOrder.Price" end
  for _, g in ipairs({ "ERR_AUCTION_STARTED", "ERR_AUCTION_REMOVED" }) do
    if type(rawget(_G, g)) ~= "string" then odd[#odd + 1] = g end
  end
  local ah = rawget(_G, "AuctionHouseFrame")
  if type(ah) == "table" then
    for _, k in ipairs({ "ItemSellFrame", "CommoditiesSellFrame", "SearchBar" }) do
      if type(ah[k]) ~= "table" then odd[#odd + 1] = "AuctionHouseFrame." .. k end
    end
  end
  local was = p and p.build
  db.patch = { build = build, at = time and time() or 0, was = was, missing = #missing > 0 and missing or nil,
    odd = #odd > 0 and odd or nil }
  if #parts > 0 or #odd > 0 then
    local say = ns.say or function(m) print("EverlookDB Auctions: " .. m) end
    local what = #parts > 0 and table.concat(parts, ", ") or "a few small things"
    pcall(say, ("the game changed something this addon uses at the auction house (%s). Blizzard's own tabs still work; /eah status has details."):format(what))
  end
  return parts
end

---------------------------------------------------------------------------------------------------------------------
-- /eah status: Recent problems. The last actions that went wrong (AHQuery.lua's action log), price updates that
-- didn't finish (each house's update log), problems the addon caught (the error ledger) and the patch-day check.
-- The same lines, joined, go in the copy box on the General settings page (ns.problemsText).

local DAYS = 7
local function ago(t) return ns.ago and ns.ago(t) or "" end
local function plainText(s) return ns.plain and ns.plain(s) or tostring(s) end

function ns.problemLines()
  local out = {}
  local Q = ns.ahq
  if Q and Q.logProblems then
    for _, g in ipairs({ "post", "cancel", "buy" }) do
      local w = Q.logWarning and Q.logWarning(g)
      if w then out[#out + 1] = w end
    end
    for _, e in ipairs(Q.logProblems(5)) do
      out[#out + 1] = ("%s (%s)"):format(plainText(Q.logText(e)), ago(e.at))
    end
  end
  local db = ns.db and ns.db()
  local cutoff = (time and time() or 0) - DAYS * 86400
  if type(db) == "table" and type(db.houses) == "table" then
    local scans = {}
    for key, h in pairs(db.houses) do
      for _, e in ipairs(type(h) == "table" and type(h.log) == "table" and h.log or {}) do
        if type(e) == "table" and type(e.how) == "string" and (tonumber(e.at) or 0) >= cutoff and not e.how:find("^done") then
          scans[#scans + 1] = { at = e.at, text = ("price update on %s: %s"):format(tostring(key), e.how) }
        end
      end
    end
    table.sort(scans, function(a, b) return a.at > b.at end)
    for i = 1, math.min(3, #scans) do out[#out + 1] = ("%s (%s)"):format(plainText(scans[i].text), ago(scans[i].at)) end
  end
  local errs = ns.recentErrors and ns.recentErrors() or {}
  for i = 1, math.min(3, #errs) do
    local e = errs[i]
    out[#out + 1] = ("caught: %s: %s (%dx, %s)"):format(plainText(e.where), plainText(e.msg), tonumber(e.n) or 1, ago(e.last))
  end
  local p = type(db) == "table" and type(db.patch) == "table" and db.patch or nil
  if p and (p.missing or p.odd) then
    local names = {}
    for _, n in ipairs(p.missing or {}) do names[#names + 1] = tostring(n) end
    for _, n in ipairs(p.odd or {}) do names[#names + 1] = tostring(n) end
    out[#out + 1] = ("game build %s: missing or changed: %s"):format(tostring(p.build), table.concat(names, ", "))
  end
  return out
end

-- All of it in one line, for the copy box (a bug report).
function ns.problemsText()
  local lines = ns.problemLines()
  local head = ("EverlookDB Auctions %s, game %s"):format(tostring(ns.addonVersion and ns.addonVersion() or "?"), tostring(buildText() or "?"))
  if #lines == 0 then return head .. ": no recent problems" end
  return head .. ": " .. table.concat(lines, " | ")
end

-- /eah status keeps what it said and adds the block (Health.lua loads after the core's ns.statusLines)
local baseStatus = ns.statusLines
if type(baseStatus) == "function" then
  function ns.statusLines()
    local out = baseStatus() or {}
    local okP, lines = pcall(ns.problemLines)
    if not okP or type(lines) ~= "table" then return out end
    if #lines == 0 then
      out[#out + 1] = "Recent problems: none."
    else
      out[#out + 1] = "Recent problems (to copy them: /eah problems):"
      for _, l in ipairs(lines) do out[#out + 1] = "  " .. l end
    end
    return out
  end
end

-- the first auction house visit on a new build
if type(CreateFrame) == "function" then
  local f = CreateFrame("Frame")
  pcall(f.RegisterEvent, f, "AUCTION_HOUSE_SHOW")
  f:SetScript("OnEvent", function()
    local function run()
      local db = ns.db and ns.db()
      if db then
        if ns.guard then ns.guard("patch check", ns.PatchCheck, db) else pcall(ns.PatchCheck, db) end
      end
    end
    -- Blizzard's auction house frames are made on this same event
    if C_Timer and C_Timer.After then C_Timer.After(1, run) else run() end
  end)
end
