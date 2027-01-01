-- EverlookDB Auctions: auction house prices for WoW Forever.
--   Full scan   Update prices on the bar along the auction house's bottom reads every auction at once (about
--               30 seconds, allowed about every 15 minutes, and automatic by default)
--   Searches    prices from the normal Blizzard search results are kept too, no scan needed
--   Tooltips    lowest buyout per item, how many are up, how old the price is, and the 30-day low
-- Prices are kept per realm and auction house (Alliance, Horde, or the neutral houses in Booty Bay, Gadgetzan and
-- Everlook). Each full scan is also kept as a summary for EverlookDB.com: region, realm, which auction house, the
-- server time, and per item version (item + random suffix) the lowest, 10th-percentile and median price per unit,
-- quantity, auctions, bid-only auctions, auctions with bids, time left, lowest bid and the scan's market value. Sellers, bidders and other
-- players are never kept. The scans of the last 7 days are kept (up to 60, about 6 MB), so few are lost while the
-- uploader or the site is down; all but the newest per house are packed into one compressed string each. Scans dropped
-- to stay under that size are counted, and /eah status says so.
-- The game writes saved variables only at /reload, logout or a character switch: the bar notes when scans wait for one.
-- /eah for status, /eah scan to start a full scan while the auction house is open.

local ADDON, ns = ...
-- The saved data's layout (db.version). A load runs every step of MIGRATIONS above the saved number, in order, then
-- writes this one; data saved by a newer version is kept as it is (and noted). 2: up to v0.46.5, 3: v0.47.
-- 4: scan rows end in ",name,market value" (the name empty for a plain item), see addRow.
local VERSION = 4
local SCAN_COOLDOWN = 15 * 60   -- the server allows one full scan about every 15 minutes
-- Automatic updates leave every other window free: other addons (Cheap Upgrades, Auctionator...) need the same full
-- scan, and the server allows one per 15 minutes for everyone, so ours runs every 30 and theirs fit in between.
local AUTO_EVERY = 30 * 60
local AUTO_DELAY = 8            -- seconds the auction house is open before an automatic update starts
-- Old prices ask first (db.autoAsk, on by default): the bar says "Update prices now?" with Yes / Not now, and nothing
-- scans until you say yes. "Not now" keeps it quiet on this house for AUTO_EVERY. db.autoAsk == false: scans start by
-- themselves as before; db.auto == false: never.
local asking = false
local declined = {}             -- [house] = time "Not now" was pressed (this session)
-- No answer by then: the server refused (throttled) or the AH closed. The list can take more than 5 minutes on a busy
-- server (players of other addons saw that), so the wait is long; a list that still comes after it, for the same
-- house within LATE_FOR of the request, is taken all the same.
local SCAN_TIMEOUT = 600
local LATE_FOR = SCAN_TIMEOUT + SCAN_COOLDOWN
-- A full scan with more unreadable auctions than this share (and at least UNREADABLE_MIN) is not saved: the prices stay
-- as they were, since every item it couldn't read would otherwise lose its price.
local UNREADABLE_SHARE = 0.2
local UNREADABLE_MIN = 5
local BATCH = 1000              -- auctions read per frame, so a big scan doesn't freeze the game
-- A slice of scan work also ends once it has used this much of its frame (milliseconds, by debugprofilestop): 1000
-- auctions with links to take apart can take far longer than a frame has. The counts above and below are the most
-- per frame, and all there is to go by where the game has no fine clock.
local READ_MS = 10              -- reading the list (the auction house is open: the list is safe)
local SLICE_MS = 6              -- everything after it
local FINISH_BATCH = 5000       -- auctions without a link counted per frame when the update finishes
local clock = debugprofilestop
local LOADS_PER_STEP = 15       -- item-detail requests per frame: a flood of them delays the player's own buys and posts
local YIELD_FOR = 4             -- seconds a running scan pauses after the player buys, bids, posts or cancels
local HISTORY_DAYS = 30
-- Full scans kept for upload to EverlookDB.com (it dedupes on house and time, so sending one twice is harmless): every
-- scan of the last KEEP_DAYS, up to MAX_SCANS and about MAX_SCAN_BYTES of saved text. Only the newest scan per house
-- keeps its rows as a table (Search, Below vendor and tooltips read it); older ones are packed into one string.
local KEEP_DAYS = 7
local MAX_SCANS = 60
-- (6 MB: about 10 packed scans beside the newest per house; the whole saved file stays under about 8 MB, which the
-- game reads at every login and writes at every reload)
local MAX_SCAN_BYTES = 6 * 1024 * 1024
local ROW_BYTES = 82            -- what one row of a scan still kept as a table takes in the saved file (measured)
local UNSAVED_AFTER = 30 * 60   -- scans not yet on disk this long: the bar quietly says they are saved at logout
local STALE = 24 * 3600         -- older prices are shown grey
-- Zones whose auction house is the neutral one (Classic UiMapIDs): Stranglethorn Vale, Tanaris, Winterspring
local NEUTRAL_ZONES = { [1434] = true, [1446] = true, [1452] = true }

local db
local house          -- the house key while an auction house is open, e.g. "Everlook-Alliance"
local houseSide      -- "Alliance", "Horde" or "Neutral" while an auction house is open
local panel          -- the bar along the bottom of the auction house
local scan = nil     -- { started = time, mode = "replicate"|"getall" } while a full scan runs

-- The player always goes first: while one of their auction house actions waits for the server, or for a few seconds
-- after it, a running scan stops reading and stops asking for item details.
local yieldUntil, awaiting, sentAt = 0, 0, 0
local function yielding()
  -- a reply that never comes stops counting after 5 seconds, so a lost one can't stall the scan
  return (awaiting > 0 and GetTime() - sentAt < 5) or GetTime() < yieldUntil
end
local function playerActed() yieldUntil = GetTime() + YIELD_FOR end
do
  local api = C_AuctionHouse or {}
  for _, name in ipairs({ "PlaceBid", "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "PostItem",
      "PostCommodity", "CancelAuction" }) do
    if api[name] then hooksecurefunc(api, name, playerActed) end
  end
  -- searches, a click on a column to sort (Blizzard asks the server again for every sort), More results: the scan
  -- stops reading and loading item details for a few seconds, so the answer you wait for isn't stuck behind it
  for _, name in ipairs({ "SendBrowseQuery", "SendSearchQuery", "SendSellSearchQuery", "SearchForFavorites",
      "SearchForItemKeys", "RefreshItemSearchResults", "RefreshCommoditySearchResults", "RequestMoreBrowseResults",
      "RequestMoreItemSearchResults", "RequestMoreCommoditySearchResults" }) do
    if api[name] then hooksecurefunc(api, name, playerActed) end
  end
  for _, name in ipairs({ "PlaceAuctionBid", "PostAuction", "StartAuction", "CancelAuction" }) do
    if _G[name] then hooksecurefunc(name, playerActed) end
  end
end

-- Forever hides some values from addons ("secret values"). Treat any of them as unknown.
local isSecret = issecretvalue or function() return false end
local function ok(v)
  if v == nil or isSecret(v) then return nil end
  return v
end

-- A price is a whole number of copper, 1 or more. Anything else (0, below 0, not a number, not a finite number) is
-- unknown: nil. Every place where a price comes in (scan rows, day lows, searches, the Price Feed) goes through this.
local function price(v)
  v = ok(v)
  if type(v) ~= "number" or v ~= v or v < 1 or v >= math.huge then return nil end
  return v
end
ns.price = price

---------------------------------------------------------------------------------------------------------------------
-- The realm. Since the WoW Forever client update of 2026-11-21 (1.60.1, build 71037) GetRealmName() and
-- GetNormalizedRealmName() return "" (every scan of that build: no realm name; EverlookDB Crafting saves realm "" for
-- every character too), and GetRealmID() can return 0 (report K46304), while the character's GUID
-- ("Player-6946-07376D91") still carries the realm ID. EverlookDB.com refused such scans ("This scan has a bad realm").
-- So the realm is read from every source there is and kept for the session once known:
--   id    GetRealmID(), else the realm in the character's GUID
--   name  GetRealmName(), else for that ID: the name remembered per account (db.realms[id] = { name, norm }), a saved
--         scan of ours that has both, or the Price Feed (the EverlookDB App's copy of the site's houses)
--   norm  GetNormalizedRealmName(), else the name without spaces
-- (UnitFullName("player")'s realm is not used: on this build it is part of the character's name, not the realm.)
local realmNow = {}   -- { name, id, norm } as far as known this session
local realmUnfixed = 0  -- saved scans that name no realm at all (/eah status); counted at login and per scan

local function textOnly(v) v = ok(v); return type(v) == "string" and v ~= "" and v or nil end
local function idOnly(v) v = ok(v); return type(v) == "number" and v > 0 and v or nil end
local function squash(s) return s and (s:gsub("[%s%-']", ""):lower()) or nil end

-- A realm name for this realm ID from what is saved: db.realms, our own scans, the Price Feed.
local function knownName(id)
  local known = db and type(db.realms) == "table" and db.realms or nil
  if known and type(known[id]) == "table" and textOnly(known[id].name) then return known[id].name end
  for i = #(db and db.scans or {}), 1, -1 do
    local sc = db.scans[i]
    if type(sc) == "table" and sc.realmID == id and textOnly(sc.realm) and sc.realm ~= "?" then return sc.realm end
  end
  local feed = rawget(_G, "EverlookDBAuctionsShared")
  if type(feed) == "table" and type(feed.houses) == "table" then
    for _, h in pairs(feed.houses) do
      if type(h) == "table" and h.realmID == id and textOnly(h.realm) then return h.realm end
    end
  end
  return nil
end

local function readRealm()
  if realmNow.name and realmNow.id then return realmNow.name, realmNow.id, realmNow.norm end
  local name = textOnly(GetRealmName and GetRealmName())
  local id = idOnly(GetRealmID and GetRealmID())
  if not id and UnitGUID then
    local guid = textOnly(UnitGUID("player"))
    id = guid and idOnly(tonumber(guid:match("^Player%-(%d+)%-")))
  end
  local norm = textOnly(GetNormalizedRealmName and GetNormalizedRealmName())
  -- known earlier this session
  name, id, norm = name or realmNow.name, id or realmNow.id, norm or realmNow.norm
  if id and not name then name = knownName(id) end
  if not id and name and db and type(db.realms) == "table" then
    for kid, r in pairs(db.realms) do
      if type(r) == "table" and r.name == name then id = kid; break end
    end
  end
  if not norm and name then norm = (name:gsub("[%s%-]", "")) end
  realmNow.name, realmNow.id, realmNow.norm = name, id, norm
  if db and name and id then
    db.realms = type(db.realms) == "table" and db.realms or {}
    db.realms[id] = { name = name, norm = norm }
  end
  return name, id, norm
end

-- The realm's name, or nil while nothing says it.
local function realmName() return (readRealm()) end
-- The realm part of a house key: the name, or "?" while it isn't known (put right at the next login, below).
local function realmKey() return realmName() or "?" end

local function say(msg) print("|cffffd100EverlookDB Auctions|r: " .. msg) end -- the prefix every EverlookDB addon uses

---------------------------------------------------------------------------------------------------------------------
-- Caught errors (the error ledger) and the scan's counters.
-- db.errors = { { where, msg, n, first, last, addon }, ... } newest first: at most ERR_KEEP different ones (where and
-- message), none older than ERR_DAYS days. Every pcall that matters goes through guard(), so a fault that the addon
-- survives still leaves a trace: /eah status says how many, /eah debug lists them, and the health record (Health.lua)
-- carries the count to EverlookDB.com. Before the saved data is loaded they wait in `early`.
-- db.counters = { [name] = count }: how full scans ended (done, noanswer, late, closed, stalled, empty, refused), rows
-- that couldn't be read, lists that grew, saved data that had to be reset. Only counts, never names or prices.
local ERR_KEEP, ERR_DAYS, ERR_LEN = 20, 7, 240
local early = {}

local function errText(err)
  if type(err) == "table" then err = err.query or err.msg or err[1] end
  local okS, s = pcall(tostring, err)
  s = okS and type(s) == "string" and s or "?"
  s = s:gsub("^[^\n]-AddOns[\\/]", ""):gsub("\n.*", "")
  return s:sub(1, ERR_LEN)
end

local function noteError(where, err)
  local msg, now = errText(err), time()
  where = tostring(where or "?"):sub(1, 60)
  if not db then
    if #early < ERR_KEEP then early[#early + 1] = { where, msg, now } end
    return
  end
  if type(db.errors) ~= "table" then db.errors = {} end
  local list = db.errors
  for i, e in ipairs(list) do
    if type(e) == "table" and e.where == where and e.msg == msg then
      e.n, e.last = (tonumber(e.n) or 1) + 1, now
      if i > 1 then table.remove(list, i); table.insert(list, 1, e) end
      return
    end
  end
  table.insert(list, 1, { where = where, msg = msg, n = 1, first = now, last = now, addon = ns.addonVersion and ns.addonVersion() or nil })
  local cutoff = now - ERR_DAYS * 86400
  for i = #list, 1, -1 do
    local e = list[i]
    if i > ERR_KEEP or type(e) ~= "table" or (tonumber(e.last) or 0) < cutoff then table.remove(list, i) end
  end
end
ns.noteError = noteError

-- Runs fn(...) protected: its results, or nothing when it threw (the error is noted under `where`).
local function pass(where, okCall, ...)
  if okCall then return ... end
  noteError(where, (...))
  return nil
end
local function guard(where, fn, ...) return pass(where, pcall(fn, ...)) end
ns.guard = guard

-- The errors of the last ERR_DAYS days, newest first.
local function recentErrors()
  local out = {}
  local cutoff = time() - ERR_DAYS * 86400
  for _, e in ipairs(db and type(db.errors) == "table" and db.errors or {}) do
    if type(e) == "table" and (tonumber(e.last) or 0) >= cutoff then out[#out + 1] = e end
  end
  return out
end
ns.recentErrors = recentErrors

local function bump(name, n)
  if not db then return end
  if type(db.counters) ~= "table" then db.counters = {} end
  db.counters[name] = (tonumber(db.counters[name]) or 0) + (n or 1)
end
ns.bumpCounter = bump

-- Text the player typed or named (a command, a list name), safe to print: a lone | starts a WoW escape code and
-- garbles what follows, so it is doubled.
local function plain(text) return (tostring(text or ""):gsub("|", "||")) end

local function money(copper)
  copper = math.floor(copper or 0)
  if GetMoneyString then return GetMoneyString(copper, true) end
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  return (g > 0 and g .. "g " or "") .. ((g > 0 or s > 0) and s .. "s " or "") .. c .. "c"
end

local function num(n) return BreakUpLargeNumbers and BreakUpLargeNumbers(n or 0) or tostring(n or 0) end

local function ago(t)
  local d = time() - (t or 0)
  if d < 90 then return "just now" end
  if d < 5400 then return math.floor(d / 60 + 0.5) .. " min ago" end
  if d < 129600 then return math.floor(d / 3600 + 0.5) .. " h ago" end
  return math.floor(d / 86400 + 0.5) .. " days ago"
end

-- Which auction API this client has: "modern" (C_AuctionHouse, retail UI) or "classic" (QueryAuctionItems).
local function apiKind()
  if C_AuctionHouse and C_AuctionHouse.ReplicateItems then return "modern" end
  if QueryAuctionItems then return "classic" end
  return nil
end

---------------------------------------------------------------------------------------------------------------------
-- Saved data
--   db.houses[key] = {
--     scanned = time of the last complete full scan,
--     tried   = time of the last full-scan request (for the cooldown),
--     items   = { [itemID] = { unit buyout (copper, lowest), quantity up, auctions (nil from searches), time } },
--     days    = { [itemID] = { [day number] = lowest unit buyout that day } },
--     mkt     = { [itemID] = { [day number] = the day's market value (the average of its full scans' values, see
--               scanValue) } }, saved packed as mktp = "id=day:copper,...,day:copper:scans" lines (the count of
--               scans only on an item's newest day, while more may come), read back on first use
--   }
--   db.scans = { oldest first: { region, realm, side, at (server time), ..., and either rows = { ["id:suffix"] = row }
--     (the newest per house, with deals) or, packed, z = base64 zlib text (zm = "zlib-b64") or packed = text, and nrows;
--     the newest of a house this character isn't at is packed at logout too: lazy = true, deals in dealsPacked } }
--   db.version (the layout, see MIGRATIONS), db.errors (the error ledger), db.counters (the full scan's counters)
-- A price is 1 copper or more everywhere (price()): 0, below 0 or not a number is unknown and never saved.

local function zoneMapID()
  local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  local info = map and C_Map.GetMapInfo(map)
  -- walk up from towns and caves (map type 4+) to the zone
  while info and (info.mapType or 0) > 3 and (info.parentMapID or 0) > 0 do
    info = C_Map.GetMapInfo(info.parentMapID)
  end
  return info and info.mapID
end

local function factionKey()
  return realmKey() .. "-" .. (UnitFactionGroup("player") or "?")
end

local function currentHouseKey()
  local side = UnitFactionGroup("player") or "?"
  if NEUTRAL_ZONES[zoneMapID() or 0] then side = "Neutral" end
  return realmKey() .. "-" .. side, side
end

local function getHouse(key)
  local h = db.houses[key]
  if not h then
    h = { items = {}, days = {} }
    db.houses[key] = h
  end
  return h
end

local function today() return math.floor(time() / 86400) end

local function noteDay(h, id, unit, day)
  unit = price(unit)
  if not unit then return end   -- 0, below 0 or not a number: unknown, never a day low
  local d = h.days[id]
  if type(d) ~= "table" then d = {}; h.days[id] = d end
  if not d[day] or unit < d[day] then d[day] = unit end
end

-- Day series ({ [itemID] = { [day] = copper } }) older than HISTORY_DAYS go; a broken entry goes too.
local function pruneSeries(t)
  if type(t) ~= "table" then return end
  local oldest = today() - HISTORY_DAYS
  for id, d in pairs(t) do
    local any = false
    if type(d) == "table" then
      for day in pairs(d) do
        if type(day) ~= "number" or day < oldest then d[day] = nil else any = true end
      end
    end
    if not any then t[id] = nil end
  end
end

local function pruneDays(h) pruneSeries(h.days) end

-- The day's market value per item (h.mkt, beside the day lows in h.days): the average of the market values of the
-- day's full scans (scanValue: the cheap end of the listings without bait and outliers), over every listed unit of
-- the item. A bait listing or a single mistake sets the day low but not this, so the market value (ns.marketValue)
-- and the 30-day median don't follow it. Only full scans write it (a search sees the cheapest only).
-- Saved packed into one text per house (h.mktp: "id=day:copper,day:copper" lines), read back on first use. An item's
-- newest day carries how many scans it averages ("day:copper:scans", from 2 on) so a later scan that day adds in with
-- the right weight; versions before v0.48 read past that third number. The counts live beside the house's table in
-- mktCounts and are never saved as a table (one entry per item would bloat the saved file).
local mktCounts = setmetatable({}, { __mode = "k" })   -- [h.mkt] = { [itemID] = { day, scans } }

local function unpackSeries(text)
  local out, counts = {}, {}
  if type(text) ~= "string" then return out, counts end
  for id, list in text:gmatch("(%d+)=([^\n]*)") do
    local d
    id = tonumber(id)
    for day, p, n in list:gmatch("(%d+):(%d+):?(%d*)") do
      day, p, n = tonumber(day), price(tonumber(p)), tonumber(n)
      if day and p then
        d = d or {}
        d[day] = p
        if n and n > 1 then counts[id] = { day, n } end
      end
    end
    if d then out[id] = d end
  end
  return out, counts
end

local function packSeries(t, counts)
  counts = counts or mktCounts[t] or {}
  local ids = {}
  for id, d in pairs(t) do if type(id) == "number" and type(d) == "table" then ids[#ids + 1] = id end end
  table.sort(ids)
  local lines = {}
  for _, id in ipairs(ids) do
    local days = {}
    for day in pairs(t[id]) do if type(day) == "number" and price(t[id][day]) then days[#days + 1] = day end end
    table.sort(days)
    if #days > 0 then
      local parts = {}
      local c = counts[id]
      for k, day in ipairs(days) do
        parts[k] = day .. ":" .. math.floor(t[id][day])
        if k == #days and type(c) == "table" and c[1] == day and (c[2] or 1) > 1 then
          parts[k] = parts[k] .. ":" .. math.floor(c[2])
        end
      end
      lines[#lines + 1] = id .. "=" .. table.concat(parts, ",")
    end
  end
  return table.concat(lines, "\n")
end
ns.packSeries, ns.unpackSeries = packSeries, unpackSeries

local function mktOf(h)
  if type(h) ~= "table" then return nil end
  if type(h.mkt) ~= "table" then
    local t, counts
    if type(h.mktp) == "string" then t, counts = guard("market values", unpackSeries, h.mktp) end
    h.mkt = type(t) == "table" and t or {}
    mktCounts[h.mkt] = type(counts) == "table" and counts or {}
    h.mktp = nil
  end
  return h.mkt
end
ns.mktOf = mktOf

-- A full scan's market value for an item adds into its day: the day's value is the average of the day's scans.
local function noteMkt(h, id, unit, day)
  unit = price(unit)
  if not unit then return end
  local t = mktOf(h)
  local counts = mktCounts[t]
  if not counts then counts = {}; mktCounts[t] = counts end
  local d = t[id]
  if type(d) ~= "table" then d = {}; t[id] = d end
  local c = counts[id]
  local n = (c and c[1] == day and c[2]) or (price(d[day]) and 1) or 0
  if n > 0 then
    d[day] = math.floor((d[day] * n + unit) / (n + 1) + 0.5)
  else
    d[day] = unit
  end
  counts[id] = { day, n + 1 }
end
ns.noteMkt = noteMkt

-- The market value of one full scan from its listings (units[k] = price per unit, counts[k] = units at that price),
-- after TSM's: the cheap end of the market, what a seller can count on, steady against one odd listing.
--   1. bait out: the cheapest listings are left out while they are few units (2, or 5% of all), under 60% of the
--      median and with at least twice as many units above them (Quick sell's rule: a 1c troll listing never counts)
--   2. the cheapest 15% of the units (at least one listing), then on up to 30% while each next price is at most 20%
--      over the one before
--   3. units more than 1.5 times off the average of that set (above or below) go; the rest's average is the value
--      (all of them gone: the set's middle price)
-- Every unit counts (a stack of 20 is 20). nil without a price.
local MV_FIRST, MV_MORE, MV_STEP, MV_OFF = 0.15, 0.30, 1.2, 1.5
local BAIT_UNITS, BAIT_SHARE, BAIT_UNDER = 2, 0.05, 0.6
local function scanValue(units, counts)
  local n = type(units) == "table" and #units or 0
  if n == 0 then return nil end
  local list = {}
  for k = 1, n do
    local p, c = price(units[k]), tonumber(counts and counts[k]) or 1
    if p and c and c >= 1 then list[#list + 1] = { p, c } end
  end
  if #list == 0 then return nil end
  table.sort(list, function(a, b) return a[1] < b[1] end)
  local total = 0
  for _, e in ipairs(list) do total = total + e[2] end
  local med, acc = list[#list][1], 0
  for _, e in ipairs(list) do
    acc = acc + e[2]
    if acc >= total / 2 then med = e[1]; break end
  end
  -- 1. bait
  local first, bait = 1, 0
  local limit = math.max(BAIT_UNITS, math.floor(total * BAIT_SHARE))
  for i, e in ipairs(list) do
    local b = bait + e[2]
    if e[1] < med * BAIT_UNDER and b <= limit and total - b >= math.max(2, 2 * b) then
      bait, first = b, i + 1
    else
      break
    end
  end
  local left = total - bait
  -- 2. the set
  local set, got, prev = {}, 0, nil
  for i = first, #list do
    local e = list[i]
    if got < left * MV_FIRST or (got < left * MV_MORE and prev and e[1] <= prev * MV_STEP) then
      set[#set + 1] = e
      got, prev = got + e[2], e[1]
    else
      break
    end
  end
  -- 3. outliers
  local sum = 0
  for _, e in ipairs(set) do sum = sum + e[1] * e[2] end
  local mean = sum / got
  local keptSum, kept = 0, 0
  for _, e in ipairs(set) do
    if e[1] <= mean * MV_OFF and e[1] * MV_OFF >= mean then keptSum, kept = keptSum + e[1] * e[2], kept + e[2] end
  end
  if kept == 0 then
    acc = 0
    for _, e in ipairs(set) do
      acc = acc + e[2]
      if acc >= got / 2 then return e[1] end
    end
  end
  return price(math.floor(keptSum / kept + 0.5))
end
ns.scanValue = scanValue

---------------------------------------------------------------------------------------------------------------------
-- The bar along the bottom of the auction house, beside the money: which house, how many items are priced, how old
-- the prices are, and the Update prices button (a gold progress bar while an update runs). Blizzard's window grows
-- by BAR_H to make room, so its lists keep their height; the addon's own tabs stop above the bar (ns.BAR_H).

local BAR_H = 28
ns.BAR_H = BAR_H
local FLASH_FOR = 6             -- seconds a message ("Prices updated", an error) stays on the bar
local flash                     -- { text, color, till }

local function setStatus(text, color)
  flash = text and text ~= "" and { text = text, color = color, till = GetTime() + FLASH_FOR } or nil
end


-- An update was started but never finished (UI reloaded, auction house closed, or no answer from the server).
-- The last 20 price updates on this house and how each ended, for /eah status: { at, how, secs }.
local function logScan(h, how)
  h.log = h.log or {}
  table.insert(h.log, 1, { at = time(), how = how, secs = h.tried and (time() - h.tried) or nil })
  while #h.log > 20 do table.remove(h.log) end
end
ns.logScan = logScan

-- How many items have a saved price on a house: counted once, then kept up as prices come in (the bar shows it every
-- second while the auction house is open). Keyed by the items table, so a new one (a full scan) is counted afresh.
local itemCounts = setmetatable({}, { __mode = "k" })
function ns.countItems(h)
  local n = itemCounts[h.items]
  if not n then
    n = 0
    for _ in pairs(h.items) do n = n + 1 end
    itemCounts[h.items] = n
  end
  return n
end

-- Saves an item's price on a house, keeping its count.
local function setItem(h, id, v)
  local n = itemCounts[h.items]
  if n and h.items[id] == nil then itemCounts[h.items] = n + 1 end
  h.items[id] = v
  ns.priceGen = (ns.priceGen or 0) + 1   -- the tooltip's kept crafting lines (CraftTip.lua) are built again
end

local function unfinished(h)
  return not scan and h.tried ~= nil and (not h.scanned or h.scanned < h.tried)
end

-- Seconds until Update prices may be used again.
local function scanWait(h)
  if not h.tried then return 0 end
  -- the server counts every request against its 15 minutes, answered or not: asking again sooner only gets ignored
  -- (that is how one cut-off update turned into "no answer" after "no answer")
  return h.tried + SCAN_COOLDOWN - time()
end

-- How long an update should take: as long as the last one on this house, else about 30 seconds.
local function expected(h)
  return math.min(math.max(h.took or 30, 10), 120)
end

-- What the bar says about an update that didn't finish: why, when that is known (h.why is set where it stopped; none
-- means a reload cut it off), and that the prices are as they were.
function ns.unfinishedText(h)
  local why = h.why == "noanswer" and "got no answer from the server"
    or h.why == "empty" and "got an empty list from the server"
    or h.why == "closed" and "stopped when the AH closed"
    or h.why == "stalled" and "stopped partway"
    or h.why == "unreadable" and "couldn't read too many auctions"
    or "was cut off by a reload"
  return ("The last price update %s. Prices are unchanged."):format(why)
end

-- The bar's line in the body size, one size down when it would be cut off (the line beside the money is about 440 px;
-- "The last price update got no answer from the server. Prices are unchanged." is about that long).
local function fitBarText()
  local fs = panel.text
  fs:SetFontObject(ns.UI.fontObject("body"))
  local w = fs:GetWidth() or 0
  local need = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth() or 0
  if w > 0 and need > w then fs:SetFontObject(ns.UI.fontObject("small")) end
end

-- The Price Feed's line under the bar's own (SharedPrices.lua): "Price Feed: Alliance · other players' scan, 12 min
-- old", or why there is none.
local function refreshFeedLine()
  if not panel.feed then return end
  local function feedLine(short)
    local ok, l = pcall(function()
      return ns.shared and ns.shared.feedLine(house, house:match("%-(%a+)$"), short) or nil
    end)
    return ok and l or nil
  end
  local line = feedLine()
  -- the Price Feed may have newer prices than this session read: a quiet Reload beside Update prices (FeedNudge.lua)
  local okS, stale = pcall(function() return ns.feedNudge and ns.feedNudge.stale() end)
  stale = okS and stale or nil
  if line and stale then line = line .. " · newer may be ready" end
  -- the quiet "4 deals" button (Deals.lua), left of Reload or Update prices
  local dealsText = ns.deals and ns.deals.countText and ns.deals.countText() or nil
  local dealsOn = panel.deals and dealsText ~= nil
  if panel.deals and dealsOn and panel.deals:GetText() ~= dealsText then panel.deals:SetText(dealsText) end
  local want = (stale and "r" or "") .. (dealsOn and "d" or "")
  if panel.reload and panel.layout ~= want then
    panel.layout = want
    panel.reload:SetShown(stale ~= nil)
    local right = stale and panel.reload or panel.button
    if panel.deals then
      panel.deals:SetShown(dealsOn and true or false)
      panel.deals:ClearAllPoints()
      panel.deals:SetPoint("RIGHT", right, "LEFT", -6, 0)
      if dealsOn then right = panel.deals end
    end
    for _, t in ipairs({ panel.text, panel.feed }) do
      local y = t == panel.text and 6 or -7
      t:ClearAllPoints()
      t:SetPoint("LEFT", panel.mark, "RIGHT", 8, y)
      t:SetPoint("RIGHT", right, "LEFT", -12, y)
    end
  end
  local fs = panel.feed
  fs:SetText(line or "")
  -- one size down when it would be cut off ("Price Feed: off · the EverlookDB App brings..." is about the width);
  -- still too long (the Deals and Reload buttons take room): the short line, which says the same
  local function need() return fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth() or 0 end
  fs:SetFontObject(ns.UI.fontObject("mute"))
  local w = fs:GetWidth() or 0
  if w > 0 and need() > w then fs:SetFontObject(ns.UI.fontObject("head")) end
  if w > 0 and need() > w then
    local s = feedLine(true)
    if s and stale then s = s .. " · newer ready" end
    fs:SetText(s or "")
  end
end

local function refreshPanel()
  if not panel or not house then return end
  local T = ns.T
  local h = getHouse(house)
  refreshFeedLine()
  if scan then
    local took = time() - scan.started
    local pct = scan.total and scan.total > 0 and math.min(0.99, (scan.done or 0) / scan.total) or 0
    local text
    if not scan.reading then
      -- nothing has come back yet: say so, with the time waited, not a made-up percentage
      -- (short enough for the bar beside the money: the rest is in the tooltip)
      text = ("Step 1 of 2: the server is gathering every auction for you… %d:%02d · this can take a few minutes, it's running")
        :format(math.floor(took / 60), took % 60)
    elseif yielding() then
      text = "Updating prices… paused while you buy, post or cancel"
    elseif (scan.done or 0) >= (scan.total or 0) then
      -- every auction read; the ones whose item wasn't loaded yet are read again for a few seconds
      text = ("Step 2 of 2: read all %s auctions, loading item details"):format(num(scan.total or 0))
    else
      text = ("Step 2 of 2: reading %s of %s auctions · keep browsing"):format(num(scan.done or 0), num(scan.total or 0))
    end
    panel.text:SetText(text)
    fitBarText()
    panel.text:SetTextColor(unpack(T.text))
    panel.button:Hide()
    panel.no:Hide()
    local bar = panel.bar
    bar:Show()
    bar.fill:SetWidth(math.max(1, (bar:GetWidth() - 2) * pct))
    bar.fill:SetShown(scan.reading and true or false)
    bar.sweep:SetShown(not scan.reading)
    bar.label:SetText(scan.reading and ("%d%%"):format(pct * 100) or "gathering")
    bar.label:SetTextColor(unpack(pct >= 0.5 and T.onAccent or T.text))
    return
  end
  panel.bar:Hide()
  panel.bar.sweep:Hide()
  panel.button:Show()
  local wait0 = scanWait(h)
  if asking and wait0 <= 0 then
    panel.button:ClearAllPoints()
    panel.button:SetPoint("RIGHT", panel.no, "LEFT", -6, 0)
    panel.no:Show()
    local when = h.scanned and ("Your prices are from " .. ago(h.scanned) .. ".") or "No prices for this auction house yet."
    panel.text:SetText(when .. " Update them now?")
    fitBarText()
    panel.text:SetTextColor(unpack(T.places.prices))
    panel.button:Enable()
    panel.button:SetText("Yes, update")
    return
  end
  asking = false
  panel.no:Hide()
  panel.button:ClearAllPoints()
  panel.button:SetPoint("RIGHT", -2, 0)
  local bad = unfinished(h)
  -- (each branch below sets the text, then fitBarText; the colour after, as a font change resets it)
  if flash and GetTime() < flash.till then
    panel.text:SetText(flash.text)
    fitBarText()
    panel.text:SetTextColor(unpack(flash.color or T.text))
  elseif bad then
    -- not alarm red: nothing is lost, the prices are as they were; red is kept for real problems. Says why when that
    -- is known (h.why, set where the update stopped); none known means a reload cut it off.
    panel.text:SetText(ns.unfinishedText(h))
    fitBarText()
    panel.text:SetTextColor(unpack(T.places.prices))
  else
    flash = nil
    local n = ns.countItems(h)
    local side = ("%s%s|r"):format(ns.UI.hex(T.places.prices), house:match("%-(%a+)$") or "?")
    local updated = h.scanned and ("updated " .. ago(h.scanned)) or "no update yet"
    local waiting = ns.unsavedText()
    if waiting then
      -- scans the game hasn't written to disk yet: a quiet note in place of the item count, so the line still fits
      panel.text:SetText(("%s · %s · %s%s|r"):format(side, updated, ns.UI.hex(T.mute), waiting))
    else
      panel.text:SetText(("%s · %s items priced · %s"):format(side, num(n), updated))
    end
    fitBarText()
    panel.text:SetTextColor(unpack(T.text))
  end
  local wait = scanWait(h)
  if wait > 0 then
    panel.button:Disable()
    -- the manual button's wait (15 minutes); the automatic one comes later (30), so this is when you may start one
    local lead = bad and "Try again in" or "Allowed in"
    panel.button:SetText(("%s %d:%02d"):format(lead, math.floor(wait / 60), wait % 60))
  else
    panel.button:Enable()
    panel.button:SetText(bad and "Try again" or "Update prices")
  end
end

local startScan

-- Once: Blizzard's window and its category list grow by BAR_H (Buy's results and the commodity view follow the list),
-- and the item view, which reaches the window's bottom, stops above the bar.
local grown = false
local function grow(ah)
  if grown then return end
  grown = true
  pcall(function()
    ah:SetHeight(ah:GetHeight() + BAR_H)
    if ah.CategoriesList then ah.CategoriesList:SetHeight(ah.CategoriesList:GetHeight() + BAR_H) end
    -- Blizzard's Auctions view ends at the money display and hangs its Cancel Auction button 22 px below that, in the
    -- bottom strip where our bar now sits; lift the views that end at the money display above the bar instead
    -- (by the button's 22 px plus a gap; Blizzard's Sell view keeps its place: its Post button sits inside it)
    for _, key in ipairs({ "AuctionsFrame" }) do
      local v = ah[key]
      if v then
        local pts = {}
        for i = 1, v:GetNumPoints() do pts[i] = { v:GetPoint(i) } end
        v:ClearAllPoints()
        for _, p in ipairs(pts) do
          if p[1] == "BOTTOM" and (p[2] == ah.MoneyFrameBorder or p[2] == ah) then p[5] = (p[5] or 0) + 24 end
          v:SetPoint(unpack(p))
        end
      end
    end
    local f = ah.ItemBuyFrame
    if f then
      local points = {}
      for i = 1, f:GetNumPoints() do points[i] = { f:GetPoint(i) } end
      f:ClearAllPoints()
      for _, p in ipairs(points) do
        if p[1] == "BOTTOM" and p[2] == ah then p[5] = (p[5] or 0) + BAR_H end
        f:SetPoint(unpack(p))
      end
    end
  end)
end

local function tipText()
  local h = house and getHouse(house)
  local secs = h and expected(h) or 30
  if db.auto ~= false and db.autoAsk ~= false then
    return ("When your prices are 30 minutes old or more, this bar asks before updating them. An update reads every auction on this auction house in about %d seconds, and you can keep buying and selling meanwhile. The server allows one about every 15 minutes. /eah auto on: update without asking."):format(secs)
  end
  if db.auto == false then
    return ("Automatic updates are off: press Update prices, or type /eah auto on. An update reads every auction on this auction house in about %d seconds, and you can keep buying and selling meanwhile. The server allows one about every 15 minutes."):format(secs)
  end
  return ("Prices update by themselves when you open the auction house and every 30 minutes while it is open, which leaves other addons room for their own scans in between. An update reads every auction in about %d seconds, and you can keep buying and selling meanwhile."):format(secs)
end

local function makePanel(parent)
  local UI, T = ns.UI, ns.T
  local modern = parent == _G.AuctionHouseFrame
  local f = UI.own(CreateFrame("Frame", "EverlookAuctionsBar", parent))
  f:SetHeight(BAR_H)
  if modern then
    grow(parent)
    -- a raised band across the window's bottom with a line on top in the price updates' colour; the money display
    -- sits on it, the bar's content to its right
    local EUI = rawget(UI, "EUI")
    local band
    if EUI then
      -- rounded bottom corners, inside the window's own
      band = EUI.Util.Round(parent, 7, "BACKGROUND", -6, { bl = true, br = true })
    else
      band = parent:CreateTexture(nil, "BACKGROUND", nil, -6)
    end
    band:SetPoint("BOTTOMLEFT", 1, 1)
    band:SetPoint("BOTTOMRIGHT", -1, 1)
    band:SetHeight(BAR_H + 2)
    UI.shade(band, T.raised, UI.LIFT)
    local line = UI.line(parent, true, T.places.prices, "BORDER")
    line:SetPoint("BOTTOMLEFT", band.box or band, "TOPLEFT")
    line:SetPoint("BOTTOMRIGHT", band.box or band, "TOPRIGHT")
    f:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 182, 2)
    f:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -6, 2)
  else
    -- the old auction house window: the bar hangs under it
    f:SetPoint("TOPLEFT", parent, "BOTTOMLEFT", 14, -4)
    f:SetPoint("TOPRIGHT", parent, "BOTTOMRIGHT", -40, -4)
    UI.panel(f, T.bg, T.edge)
  end
  UI.place(f, "prices")   -- the bar's own colour: price updates, not buying or posting
  f:SetFrameLevel(parent:GetFrameLevel() + 200)
  f:EnableMouse(true)

  local mark = f:CreateTexture(nil, "ARTWORK")
  mark:SetSize(16, 16)
  mark:SetPoint("LEFT", 4, 0)
  mark:SetTexture("Interface\\AddOns\\" .. ADDON .. "\\Media\\icon")

  -- a small quiet button: updating prices is housekeeping, not a money action like Buy or Post
  f.button = UI.button(f, "Update prices", 128, 18, "quiet")
  f.button:SetPoint("RIGHT", -2, 0)
  f.button:SetScript("OnClick", function() asking = false; startScan() end)
  UI.tip(f.button, "Update prices", tipText)
  -- "Not now" beside it while the bar asks
  f.no = UI.button(f, "Not now", 70, 18, "quiet")
  f.no:SetPoint("RIGHT", -2, 0)
  f.no:SetScript("OnClick", function()
    asking = false
    if house then declined[house] = time() end
    refreshPanel()
  end)
  UI.tip(f.no, "Not now", "Keeps your prices as they are. The bar asks again in 30 minutes, or press Update prices any time.")
  f.no:Hide()
  f.mark = mark

  -- the Price Feed may hold newer prices than the game read at login: one click reloads (shown by refreshFeedLine)
  f.reload = UI.button(f, "Reload (1 s)", 84, 18, "quiet")
  f.reload:SetPoint("RIGHT", f.button, "LEFT", -6, 0)
  f.reload:SetScript("OnClick", function() if ns.feedNudge then ns.feedNudge.reload() end end)
  UI.tip(f.reload, "Reload for newer prices", "The EverlookDB App usually brings new prices every hour, but the game only reads them at login or /reload. This reloads the interface (about a second).")
  f.reload:Hide()

  -- the Deals (Deals.lua): a quiet "4 deals" when there are any; a click opens the Deals view over Buy's list
  f.deals = UI.button(f, "", 70, 18, "quiet")
  f.deals:SetPoint("RIGHT", f.button, "LEFT", -6, 0)
  f.deals:SetScript("OnClick", function() if ns.deals then ns.deals.open() end end)
  UI.tip(f.deals, "Deals", "Cheap auctions in the newest scan: under the usual price, below what a vendor pays, below what disenchanting is worth, under a shopping list's max, and what your Deal searches find. Look again checks one per click.")
  f.deals:Hide()

  local bar = CreateFrame("Frame", nil, f)
  bar:SetAllPoints(f.button)
  UI.panel(bar, T.input, T.edge)
  bar.edbRadius = 4
  local EUIb = rawget(UI, "EUI")
  if EUIb then
    bar.fill = EUIb.Util.Round(bar, 3, "ARTWORK")   -- rounded, inside the bar's rounded edge
    bar.fill:SetVertexColor(unpack(T.places.prices))
  else
    bar.fill = bar:CreateTexture(nil, "ARTWORK")
    bar.fill:SetColorTexture(unpack(T.places.prices))
  end
  bar.fill:SetPoint("TOPLEFT", 1, -1)
  bar.fill:SetPoint("BOTTOMLEFT", 1, 1)
  bar.fill:SetWidth(1)
  -- while the server hasn't answered yet: a block that slides to and fro, so it is plain the scan is under way
  bar.sweep = bar:CreateTexture(nil, "ARTWORK")
  bar.sweep:SetColorTexture(unpack(T.places.prices))
  bar.sweep:SetAlpha(0.75)
  bar.sweep:SetPoint("TOP", 0, -1)
  bar.sweep:SetPoint("BOTTOM", 0, 1)
  bar.sweep:Hide()
  bar.sweepT = 0
  bar:SetScript("OnUpdate", function(self, elapsed)
    if not self.sweep:IsShown() then return end
    self.sweepT = (self.sweepT + (elapsed or 0)) % 2.4
    local inner = math.max(10, self:GetWidth() - 2)
    local w = math.max(8, inner * 0.28)
    local t = self.sweepT / 1.2
    if t > 1 then t = 2 - t end                       -- to and fro
    t = t * t * (3 - 2 * t)                           -- eased at the ends
    self.sweep:SetWidth(w)
    self.sweep:ClearAllPoints()
    self.sweep:SetPoint("TOPLEFT", 1 + (inner - w) * t, -1)
    self.sweep:SetPoint("BOTTOMLEFT", 1 + (inner - w) * t, 1)
  end)
  bar.label = UI.text(bar, "small", "OVERLAY")
  bar.label:SetPoint("CENTER")
  bar.label:SetShadowOffset(0, 0)
  bar:EnableMouse(true)
  UI.tip(bar, "Updating prices", tipText)
  bar:Hide()
  f.bar = bar

  -- two lines: the house's prices, and under it the Price Feed's (quieter, smaller)
  f.text = UI.text(f, "body")
  f.text:SetPoint("LEFT", mark, "RIGHT", 8, 6)
  f.text:SetPoint("RIGHT", f.button, "LEFT", -12, 6)
  f.text:SetJustifyH("LEFT")
  f.text:SetWordWrap(false)
  f.feed = UI.text(f, "mute")
  f.feed:SetPoint("LEFT", mark, "RIGHT", 8, -7)
  f.feed:SetPoint("RIGHT", f.button, "LEFT", -12, -7)
  f.feed:SetJustifyH("LEFT")
  f.feed:SetWordWrap(false)
  UI.tip(f, "Auction prices", tipText)

  -- the countdown on the button and the progress bar, and a fresh update every 30 minutes while the auction house
  -- is open (this only runs while the bar, and so the auction house, is shown)
  local acc = 0
  local function tick()
    if ns.dropStalled then ns.dropStalled() end
    refreshPanel()
    if db.auto ~= false and not scan and house and not asking then
      local h = getHouse(house)
      if h.tried and time() - h.tried >= AUTO_EVERY and time() - (declined[house] or 0) >= AUTO_EVERY then
        if db.autoAsk ~= false then
          if scanWait(h) <= 0 then asking = true; refreshPanel() end
        else
          startScan(true)
        end
      end
    end
  end
  f:SetScript("OnUpdate", function(_, dt)
    acc = acc + dt
    if acc < (scan and 0.2 or 1) then return end
    acc = 0
    -- an error here would repeat every second: it is noted once (with a count) instead
    guard("price bar", tick)
  end)
  return f
end

local function ahFrame()
  return _G.AuctionHouseFrame or _G.AuctionFrame
end

---------------------------------------------------------------------------------------------------------------------
-- Full scan

-- Reads auction i the same way for both APIs: count, buyout, itemID, minimum bid, current bid, item link, time-left
-- band (0 short .. 3 very long). Seller and bidder come back from the same call; they are skipped, never kept.
-- Only plain numbers and strings count: anything else (a hidden value, a broken row) is unknown.
local function numOnly(v) v = ok(v); return type(v) == "number" and v or nil end
local function strOnly(v) v = ok(v); return type(v) == "string" and v or nil end

local function readModern(i)
  local okCall, _, _, count, _, _, _, _, minBid, _, buyout, bid, _, _, _, _, _, itemID = pcall(C_AuctionHouse.GetReplicateItemInfo, i)
  if not okCall then return nil end
  local okLink, link = pcall(C_AuctionHouse.GetReplicateItemLink, i)
  local okLeft, left = pcall(C_AuctionHouse.GetReplicateItemTimeLeft, i)
  return numOnly(count), numOnly(buyout), numOnly(itemID), numOnly(minBid), numOnly(bid), okLink and strOnly(link) or nil, okLeft and numOnly(left) or nil
end

local function readClassic(i)
  local okCall, _, _, count, _, _, _, _, minBid, _, buyout, bid, _, _, _, _, _, itemID = pcall(GetAuctionItemInfo, "list", i)
  if not okCall then return nil end
  local okLink, link = pcall(GetAuctionItemLink, "list", i)
  local okLeft, left = pcall(GetAuctionItemTimeLeft, "list", i)
  left = okLeft and numOnly(left)
  return numOnly(count), numOnly(buyout), numOnly(itemID), numOnly(minBid), numOnly(bid), okLink and strOnly(link) or nil, left and (left - 1) or nil
end

-- The item's own name ("Bandit Cloak"), when the game has it loaded.
local function baseName(id)
  local get = (C_Item and C_Item.GetItemNameByID) or GetItemInfo
  local okName, n = pcall(get, id)
  return okName and n or nil
end

local linkSamples   -- set while a scan is read: a few links of random-stat items, so the format can be checked

-- "item:ID:enchant:gem1:gem2:gem3:gem4:suffix:unique:level:spec:mods:context:numBonus:bonus1:..."
-- -> variant key "ID:suffix", the suffix, and the shown name. Random stats ("of the Bear") are the old suffix field,
-- or, when that is empty and the shown name differs from the item's own name, the first bonus ID.
local function variantOf(id, link)
  if type(link) ~= "string" then return nil end
  local rest, name = link:match("|Hitem:%-?%d+:([^|]*)|h%[(.-)%]|h")
  if not rest then return nil end
  local f = { strsplit(":", rest) }
  local suffix = tonumber(f[6]) or 0
  if suffix == 0 then
    local base = baseName(id)
    if base and name and name ~= base then
      local nb = tonumber(f[12]) or 0
      if nb > 0 then suffix = tonumber(f[13]) or 0 end
      if linkSamples and #linkSamples < 30 then
        -- unique ID, level and spec say nothing about the item; blank them
        f[7], f[8], f[9] = "", "", ""
        linkSamples[#linkSamples + 1] = id .. ":" .. table.concat(f, ":") .. " [" .. name .. "]"
      end
    end
  end
  return id .. ":" .. suffix, suffix, name
end

-- Lowest, 10th-percentile and median price per unit, counting every item in a stack (not every auction).
local function summarize(v)
  local n = #v.units
  if n == 0 then return nil end
  local idx = {}
  for k = 1, n do idx[k] = k end
  local units, counts = v.units, v.counts
  table.sort(idx, function(a, b) return units[a] < units[b] end)
  local total = 0
  for k = 1, n do total = total + counts[k] end
  local acc, p10, med = 0, nil, nil
  for _, k in ipairs(idx) do
    acc = acc + counts[k]
    if not p10 and acc >= total * 0.1 then p10 = units[k] end
    if acc >= total * 0.5 then med = units[k]; break end
  end
  return units[idx[1]], p10, med
end

local function addonVersion()
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  local v = get and get(ADDON, "Version")
  return (v and not v:find("@")) and v or "dev"
end
ns.addonVersion = addonVersion

-- Turns the variants into saved rows (a slice per frame), then stores the scan and the tooltip prices.
local function topUnlinked(unlinked)
  local list = {}
  for id, n in pairs(unlinked or {}) do list[#list + 1] = { id, n } end
  table.sort(list, function(a, b) return a[2] > b[2] end)
  local out = {}
  for k = 1, math.min(50, #list) do out[k] = list[k][1] .. ":" .. list[k][2] end
  return out
end

-- Older scans, packed: one line per item version, "id:suffix=row" (the row exactly as saved), sorted by key. Stored
-- zlib-compressed in base64 (sc.z, sc.zm = "zlib-b64") when the game can compress and the round trip gives the same
-- text back, else as the plain text (sc.packed). The newest scan per house keeps its rows table.
local function packRows(rows)
  local keys = {}
  for key in pairs(rows) do keys[#keys + 1] = key end
  table.sort(keys)
  local lines = {}
  for i, key in ipairs(keys) do lines[i] = key .. "=" .. rows[key] end
  return table.concat(lines, "\n"), #keys
end

local function zip(packed)
  local E = C_EncodingUtil
  local method = Enum and Enum.CompressionMethod and Enum.CompressionMethod.Zlib
  if not (E and method and E.CompressString and E.DecompressString and E.EncodeBase64 and E.DecodeBase64) then return nil end
  local level = Enum.CompressionLevel and Enum.CompressionLevel.OptimizeForSize
  local fine, z = pcall(function()
    local raw
    if level then raw = E.CompressString(packed, method, level) else raw = E.CompressString(packed, method) end
    return E.EncodeBase64(raw)
  end)
  if not fine or type(z) ~= "string" or z == "" then return nil end
  local same, back = pcall(function() return E.DecompressString(E.DecodeBase64(z), method) end)
  if not same or back ~= packed then return nil end
  return z
end

local function compactScan(sc)
  sc.lazy, sc.dealsPacked = nil, nil   -- an older scan is never read again by the addon, only uploaded
  if not sc.rows then return end
  local packed, n = packRows(sc.rows)
  local z = zip(packed)
  if z then sc.z, sc.zm, sc.packed = z, "zlib-b64", nil else sc.packed, sc.z, sc.zm = packed, nil, nil end
  sc.nrows = n
  sc.rows, sc.deals, sc.linkSamples = nil, nil, nil
end
ns.compactScan = compactScan

-- The newest scan of a house this character isn't at is packed at logout too (sc.lazy = true, its rows as above, its
-- below-vendor deals in sc.dealsPacked): every row kept as a table adds to the saved file's count of distinct values,
-- which the game can only read up to a limit (about 262,000; one busy house's rows are about 55,000), and past it the
-- whole file is lost. Read back the first time something asks for its rows (ns.scanRows), and at login for the
-- houses of this character's realm and side.
local function unzipText(sc)
  if type(sc.z) == "string" and sc.zm == "zlib-b64" then
    local E = C_EncodingUtil
    local method = Enum and Enum.CompressionMethod and Enum.CompressionMethod.Zlib
    if not (E and method and E.DecompressString and E.DecodeBase64) then return nil end
    local fine, text = pcall(function() return E.DecompressString(E.DecodeBase64(sc.z), method) end)
    return fine and type(text) == "string" and text or nil
  end
  return type(sc.packed) == "string" and sc.packed or nil
end

local function unpackRows(text)
  local rows = {}
  for line in text:gmatch("[^\n]+") do
    local k, v = line:match("^([^=]+)=(.*)$")
    if k then rows[k] = v end
  end
  return rows
end

-- A scan's rows table ({ ["id:suffix"] = row text }), read back first when it was packed at logout; nil for an older
-- (packed) scan or one whose text can't be read.
function ns.scanRows(sc)
  if type(sc) ~= "table" then return nil end
  if sc.rows then return sc.rows end
  if not sc.lazy then return nil end
  local text = unzipText(sc)
  if not text then
    if not sc.unreadable then sc.unreadable = true; noteError("saved scan", "a packed scan couldn't be read back") end
    return nil
  end
  sc.rows = unpackRows(text)
  sc.deals = type(sc.dealsPacked) == "string" and unpackRows(sc.dealsPacked) or {}
  return sc.rows
end

local function packAway(sc)
  if not sc.rows then return end
  if not (sc.lazy and (sc.z or sc.packed)) then
    local packed, n = packRows(sc.rows)
    local z = zip(packed)
    if z then sc.z, sc.zm, sc.packed = z, "zlib-b64", nil else sc.packed, sc.z, sc.zm = packed, nil, nil end
    sc.nrows = n
    sc.dealsPacked = sc.deals and next(sc.deals) and (packRows(sc.deals)) or nil
  end
  sc.rows, sc.deals, sc.lazy = nil, nil, true
end
ns.packAway = packAway

-- A scan packed at logout and read back: saved as a table again (the house is this character's).
local function keepAsTable(sc)
  if sc.lazy and ns.scanRows(sc) then sc.z, sc.zm, sc.packed, sc.dealsPacked, sc.lazy = nil, nil, nil, nil, nil end
end

-- The same over two frames (sorting and joining 20,000 rows, then compressing them: each takes a good part of a
-- frame, together they are a visible hitch), then done().
local function compactScanSoon(sc, done)
  if not sc.rows then sc.lazy, sc.dealsPacked = nil, nil; done(); return end
  local rows = sc.rows
  local packed, n = packRows(rows)
  C_Timer.After(0, function()
    if sc.rows == rows then   -- not packed by anything else meanwhile
      local z = zip(packed)
      if z then sc.z, sc.zm, sc.packed = z, "zlib-b64", nil else sc.packed, sc.z, sc.zm = packed, nil, nil end
      sc.lazy, sc.dealsPacked = nil, nil
      sc.nrows = n
      sc.rows, sc.deals, sc.linkSamples = nil, nil, nil
    end
    done()
  end)
end

-- A scan's house for trimming: realm ID and side (a scan saved without its realm name is still the same house; on
-- 2026-11-21 one such scan kept two unpacked "newest" scans of one house and pushed five older ones out for room).
local function houseOf(sc)
  local id = type(sc.realmID) == "number" and sc.realmID > 0 and sc.realmID
  return (id and ("#" .. id) or tostring(sc.realm)) .. "-" .. tostring(sc.side)
end

-- The newest scan of each house: { [scan] = true }.
local function newestPerHouse(scans)
  local keep, seen = {}, {}
  for i = #scans, 1, -1 do
    local key = houseOf(scans[i])
    if not seen[key] then seen[key], keep[scans[i]] = true, true end
  end
  return keep
end

local function scanBytes(sc)
  if sc.z then return #sc.z end
  if sc.packed then return #sc.packed end
  local n = sc.nrows
  if not n then n = 0; for _ in pairs(sc.rows or {}) do n = n + 1 end end
  return n * ROW_BYTES
end

-- Packs every scan but the newest per house, then drops scans older than KEEP_DAYS (server time); over MAX_SCANS or
-- MAX_SCAN_BYTES it drops a scan with a newer one of its house in the same server hour first (the site keeps one per
-- hour), oldest first, then the oldest. The newest scan per house is never dropped. Returns how many were dropped,
-- and how many of those went for room (younger than KEEP_DAYS: the uploader may not have sent them yet).
local function trimScans(scans, now)
  local keep = newestPerHouse(scans)
  for _, sc in ipairs(scans) do if not keep[sc] then compactScan(sc) end end
  local dropped = 0
  local cutoff = now - KEEP_DAYS * 86400
  for i = #scans, 1, -1 do
    local sc = scans[i]
    if not keep[sc] and (sc.at or 0) < cutoff then table.remove(scans, i); dropped = dropped + 1 end
  end
  local bytes, forRoom = 0, 0
  for _, sc in ipairs(scans) do bytes = bytes + scanBytes(sc) end
  while #scans > MAX_SCANS or bytes > MAX_SCAN_BYTES do
    local pick
    for i, sc in ipairs(scans) do
      if not keep[sc] then
        local hour, key = math.floor((sc.at or 0) / 3600), houseOf(sc)
        for j = i + 1, #scans do
          local o = scans[j]
          if houseOf(o) == key and (o.at or 0) > (sc.at or 0) and math.floor((o.at or 0) / 3600) == hour then
            pick = i
            break
          end
        end
        if pick then break end
      end
    end
    if not pick then
      for i, sc in ipairs(scans) do if not keep[sc] then pick = i; break end end
    end
    if not pick then break end
    bytes = bytes - scanBytes(scans[pick])
    table.remove(scans, pick)
    dropped, forRoom = dropped + 1, forRoom + 1
  end
  return dropped, forRoom
end
ns.trimScans = trimScans

-- Scans finished this session are only in memory until the game writes saved variables (/reload, logout, character
-- switch): { { scan = scan, finished = server time } }, oldest first.
local unsavedScans = {}

-- How many scans wait for a /reload, and the server time the oldest of them finished (only scans still kept count).
local function unsavedInfo()
  local kept = {}
  for _, sc in ipairs(db and db.scans or {}) do kept[sc] = true end
  local n, oldest = 0, nil
  for _, u in ipairs(unsavedScans) do
    if kept[u.scan] then
      n = n + 1
      if not oldest or u.finished < oldest then oldest = u.finished end
    end
  end
  return n, oldest
end
ns.unsavedInfo = unsavedInfo

-- The bar's quiet note once the oldest unsaved scan is UNSAVED_AFTER old, else nil.
function ns.unsavedText(now)
  local n, oldest = unsavedInfo()
  if n == 0 or (now or GetServerTime()) - oldest <= UNSAVED_AFTER then return nil end
  -- a quiet note, not a call to reload mid-session: logging out saves them just as well
  return ("%d %s waiting to upload · saved at logout"):format(n, n == 1 and "scan" or "scans")
end
-- Scans dropped to keep the saved file small (db.dropped: server times, the last KEEP_DAYS), and the line /eah status
-- shows for them.
function ns.noteDropped(n, now)
  db.dropped = db.dropped or {}
  for _ = 1, n or 0 do db.dropped[#db.dropped + 1] = now end
  local cutoff = now - KEEP_DAYS * 86400
  for i = #db.dropped, 1, -1 do if db.dropped[i] < cutoff then table.remove(db.dropped, i) end end
  if #db.dropped == 0 then db.dropped = nil end
end
function ns.droppedText()
  local n = db.dropped and #db.dropped or 0
  if n == 0 then return nil end
  return ("%d older %s dropped in the last %d days to keep the saved file small; any the uploader hadn't sent are lost"
    .. " (run it more often to keep them)"):format(n, n == 1 and "scan was" or "scans were", KEEP_DAYS)
end
function ns.noteUnsaved(sc, finished) unsavedScans[#unsavedScans + 1] = { scan = sc, finished = finished } end

-- A step of the scan on a later frame, protected: an error is noted (the error ledger) and kept on the scan, so the
-- stall watchdog can say what stopped it.
local function later(secs, fn)
  C_Timer.After(secs, function()
    local okRun, err = pcall(fn)
    if not okRun then
      noteError("full scan", err)
      if scan then scan.err = errText(err) end
    end
  end)
end

-- Too many auctions that couldn't be read (no item, no count, or a read that threw): the scan is not saved, the
-- prices stay as they were, and the bar and /eah status say why. Returns true when it refused.
local function refuseUnreadable(h, total, unreadable)
  local bad = (unreadable or 0) + ((scan and scan.badRows) or 0)
  if bad <= math.max(UNREADABLE_MIN, total * UNREADABLE_SHARE) then return false end
  local auto = scan and scan.auto
  scan = nil
  h.why = "unreadable"
  logScan(h, ("not saved: %s of %s auctions unreadable"):format(num(bad), num(total)))
  bump("refused")
  noteError("full scan", ("%d of %d auctions unreadable; not saved"):format(bad, total))
  setStatus("Couldn't read too many auctions. Prices were left as they were.", ns.T.bad)
  if not auto then say(("the full scan couldn't read %s of %s auctions, so it wasn't saved; prices were left as they were."):format(num(bad), num(total))) end
  refreshPanel()
  return true
end
ns.refuseUnreadable = refuseUnreadable

-- The scan's market value of an item over every version of it (scanValue): one version's own, else worked out over
-- all their units.
local function itemValue(it)
  if not it.vs[2] then return it.mv end
  local units, counts = {}, {}
  for _, v in ipairs(it.vs) do
    for k = 1, #v.units do units[#units + 1] = v.units[k]; counts[#counts + 1] = v.counts[k] end
  end
  return scanValue(units, counts)
end

local function finishScan(h, vars, total, noLink, linkRounds, unlinked, extra)
  extra = extra or {}
  if refuseUnreadable(h, total, extra.unreadable) then return end
  local list = {}
  for key in pairs(vars) do list[#list + 1] = key end
  local rows, items = {}, {}
  local deals = {}   -- below vendor price: "unit:count,..." per item version (Vendor.lua), worked out once here
  local ench, enchanted = {}, 0   -- enchanted gear: per item version its enchants (kept with the house, not uploaded)
  local i = 1
  local badRows = (scan and scan.badRows) or 0
  local function addRow(key)
    local v = vars[key]
    local low, p10, med = summarize(v)
    local okV, mv = pcall(scanValue, v.units, v.counts)
    mv = okV and mv or nil
    -- low,p10,median,quantity,auctions,bid-only,with bids,short,medium,long,very long,lowest bid,suffix name,market
    -- value (layout 4: the name is empty for a plain item; rows saved before have 12 or 13 fields, see rowValue)
    local row = table.concat({ low or "", p10 or "", med or "", v.qty, v.n, v.bidOnly, v.withBids,
      v.tl[1], v.tl[2], v.tl[3], v.tl[4], v.minBid or "",
      (v.suffix ~= 0 and v.name and (v.name:gsub(",", ""))) or "", mv or "" }, ",")
    rows[key] = row
    if v.ench then
      ench[key] = ns.packEnchants(v.ench)
      for _, e in pairs(v.ench) do enchanted = enchanted + e[2] end
    end
    if ns.vendor and ns.vendor.scanDeals then
      local okDeal, d = pcall(ns.vendor.scanDeals, v.id, v.units, v.counts)
      if okDeal and d then deals[key] = d end
    end
    local it = items[v.id]
    if not it then it = { nil, 0, 0, vs = {} }; items[v.id] = it end
    if low and (not it[1] or low < it[1]) then it[1] = low end
    it[2] = it[2] + v.qty
    it[3] = it[3] + v.n
    if p10 then it.vs[#it.vs + 1] = v; it.mv = mv end
  end
  local mine = scan

  -- The end, a part per frame: each alone is a short frame, together they were a hitch whenever an update finished
  -- (right as the auction house closed, when it was closed during the update).
  -- 3. everything that shows prices hears about it
  local function tell()
    if not mine or scan ~= mine then return end
    linkSamples = nil
    if ns.onScan then ns.onScan() end
    if db.reloadAfterScan then
      -- test mode (/eah test, one scan): reload so the game writes the scan to disk right away
      db.reloadAfterScan = nil
      say("test mode: reloading in 3 seconds so the scan is saved.")
      C_Timer.After(3, function() if not scan then ReloadUI() end end)
    end
    h.took = time() - scan.started
    -- automatic updates are quiet: the price bar says how they went; an update asked for answers in chat too
    local auto = scan.auto
    scan = nil
    setStatus(("Prices updated · %s auctions, %s items"):format(num(total), num(#list)), ns.T.good)
    if not auto then say(("full scan done: %s auctions, %s item versions."):format(num(total), num(#list))) end
    refreshPanel()
  end
  -- 2. packs the house's previous scan (one a frame), drops what is past keeping; drops for room are noted for
  -- /eah status
  local function trim(sc)
    if not mine or scan ~= mine then return end
    mine.beat = GetTime()
    local keep = newestPerHouse(db.scans)
    for _, old in ipairs(db.scans) do
      if not keep[old] and old.rows then
        compactScanSoon(old, function() later(0, function() trim(sc) end) end)
        return
      end
    end
    local _, forRoom = trimScans(db.scans, GetServerTime())
    ns.noteDropped(forRoom, GetServerTime())
    ns.noteUnsaved(sc, GetServerTime())
    later(0, tell)
  end
  -- 1. the tooltip prices, the day lows and the scan itself
  local function store()
    if not mine or scan ~= mine then return end
    mine.beat = GetTime()
    local now, day = time(), today()
    h.items = {}
    ns.priceGen = (ns.priceGen or 0) + 1
    local noteQty = ns.market and ns.market.noteQty   -- the usual count per item, for the tooltip's market hint
    for id, it in pairs(items) do
      h.items[id] = { it[1], it[2], it[3], now }
      if it[1] then noteDay(h, id, it[1], day) end
      if it.vs[1] then
        local okV, mv = pcall(itemValue, it)
        if okV then noteMkt(h, id, mv, day) end
      end
      if noteQty and it[2] then noteQty(h, id, it[2], day) end
    end
    if ns.market then pcall(ns.market.prune, h, day); pcall(ns.market.forget) end
    -- High interest (Interest.lua): a point with every price step for each followed item
    if ns.interest and ns.interest.noteScan then pcall(ns.interest.noteScan, items, now) end
    h.scanned = now
    h.ench, h.enchanted = ench, enchanted
    logScan(h, scan.aborted and "done (AH closed; item details skipped)" or "done")
    pruneDays(h)
    pruneSeries(h.mkt)
    bump("done")
    if scan.late then bump("late") end
    if (extra.unreadable or 0) > 0 then bump("unreadableRows", extra.unreadable) end
    if (extra.grew or 0) > 0 then bump("grew") end
    local build = select(2, GetBuildInfo())
    -- never an empty realm when any source names it; when none does, the scan is marked and put right at a login
    local realm, realmID, realmNorm = readRealm()
    local sc = {
      region = textOnly(GetCurrentRegionName and GetCurrentRegionName()),
      regionID = ok(GetCurrentRegion and GetCurrentRegion()),
      realm = realm,
      realmID = realmID,
      realmNormalized = realmNorm,
      needsRealm = (not realm or not realmID) or nil,
      side = scan.side,
      at = scan.at,                       -- server time the scan was requested (same clock for every player)
      took = GetServerTime() - scan.at,   -- seconds until the list was read
      build = build,
      addon = addonVersion(),
      auctions = total,
      noLink = noLink,                    -- auctions whose item link wasn't loaded (counted under suffix 0)
      linkRounds = linkRounds,            -- auctions still without a link after the first read and each retry
      noLinkItems = topUnlinked(unlinked), -- the 50 items with the most auctions that never got a link: "ID:auctions"
      linkSamples = linkSamples,          -- up to 30 links of random-stat items (unique ID, level and spec blanked)
      rows = rows,
      deals = deals,                      -- auctions under vendor price, or the cheapest ones of items not loaded
      badRows = badRows > 0 and badRows or nil, -- auctions or items skipped because they couldn't be read
      unreadable = (extra.unreadable or 0) > 0 and extra.unreadable or nil, -- auctions without an item or count
      grew = (extra.grew or 0) > 0 and extra.grew or nil, -- auctions the list gained after it first arrived
      late = scan.late or nil,            -- the list came after the wait for it was over
    }
    table.insert(db.scans, sc)
    if not realm and not realmID then realmUnfixed = realmUnfixed + 1 end
    later(0, function() trim(sc) end)
  end

  local function step()
    if not mine or scan ~= mine then return end   -- thrown away meanwhile
    mine.beat = GetTime()
    local t0 = clock and clock()
    local stop = math.min(i + 499, #list)
    local k = i
    while k <= stop do
      -- one odd item never costs the whole update: it is skipped and counted
      if not pcall(addRow, list[k]) then badRows = badRows + 1 end
      k = k + 1
      -- an item with thousands of auctions takes a while to sort: look at the clock often
      if t0 and k % 8 == 0 and clock() - t0 >= SLICE_MS then break end
    end
    i = k
    if i <= #list then later(0, step); return end
    later(0, store)
  end
  step()
end

-- The enchant a player put on a weapon or a piece of armor: the link's first field after the item ID
-- ("item:2244:803:..." is Fiery Weapon). nil for anything else, or when there is none.
local function enchantOf(id, link)
  if type(link) ~= "string" then return nil end
  local e = tonumber(link:match("|Hitem:%-?%d+:(%d+)"))
  if not e or e <= 0 then return nil end
  local okI, _, _, _, _, _, class = pcall(C_Item.GetItemInfoInstant, id)
  if not okI or (class ~= 2 and class ~= 4) then return nil end
  return e
end
ns.enchantOf = enchantOf

-- An item version's enchants as saved: "803:1200:2;1900:90000:1" (enchant ID, lowest buyout each, how many up).
function ns.packEnchants(t)
  local ids = {}
  for e in pairs(t) do ids[#ids + 1] = e end
  table.sort(ids)
  local out = {}
  for i, e in ipairs(ids) do out[i] = e .. ":" .. (t[e][1] or "") .. ":" .. t[e][2] end
  return table.concat(out, ";")
end

-- An enchant's name: the client's table (EnchantData.lua), else its number.
function ns.enchantName(e)
  return ns.ENCHANTS and ns.ENCHANTS[e] or ("Enchant " .. tostring(e))
end

-- Adds one auction to its item version.
local function addOne(vars, id, count, buyout, minBid, bid, link, left)
  local key, suffix, name = variantOf(id, link)
  if not key then key, suffix = id .. ":0", 0 end
  local v = vars[key]
  if not v then
    v = { id = id, suffix = suffix, units = {}, counts = {}, qty = 0, n = 0, bidOnly = 0, withBids = 0, tl = { 0, 0, 0, 0 } }
    vars[key] = v
  end
  if suffix ~= 0 and name and not v.name then v.name = name end
  v.qty = v.qty + count
  v.n = v.n + 1
  -- a price per unit under 1 copper (a buyout smaller than the stack) is unknown, never a price of 0
  local each = buyout and buyout > 0 and price(math.floor(buyout / count))
  if each then
    v.units[#v.units + 1] = each
    v.counts[#v.counts + 1] = count
  elseif not (buyout and buyout > 0) then
    v.bidOnly = v.bidOnly + 1
  end
  if bid and bid > 0 then v.withBids = v.withBids + 1 end
  local ench = enchantOf(id, link)
  if ench then
    v.ench = v.ench or {}
    local e = v.ench[ench] or { nil, 0 }
    v.ench[ench] = e
    e[2] = e[2] + count
    if each and (not e[1] or each < e[1]) then e[1] = each end
  end
  local mb = minBid and minBid > 0 and price(math.floor(minBid / count))
  if mb and (not v.minBid or mb < v.minBid) then v.minBid = mb end
  local band = left and v.tl[left + 1]
  if band then v.tl[left + 1] = band + 1 end
end

-- The same, but an auction that can't be read is skipped and counted (scan.badRows), never the end of the update.
local function addAuction(vars, ...)
  if not pcall(addOne, vars, ...) and scan then scan.badRows = (scan.badRows or 0) + 1 end
end

local RETRY_WAITS = { 2, 3, 5 }   -- seconds before each re-read of auctions whose item wasn't loaded yet

-- Reads the whole list a slice per frame. Auctions whose item isn't loaded yet have no link (so no random suffix):
-- their numbers are kept from the first read, the game is asked to load those items, and they are read again up to
-- three times for the link before counting as suffix 0 (their plain version).
-- Once the list has arrived the update always finishes: when the auction house closes, the retries are skipped and
-- the auctions still without a link count from the numbers kept, so nothing more is needed from the auction house.
local function processList(total, first, read, count)
  local mine = scan
  if total <= 0 then
    -- an empty answer (refused or not loaded): never let it wipe the saved prices
    scan = nil
    if house then getHouse(house).why = "empty"; logScan(getHouse(house), "empty list") end
    bump("empty")
    setStatus("The server sent an empty list. Prices were left as they were.", ns.T.bad)
    if not mine.auto then say("the server sent an empty auction list; prices were left as they were.") end
    refreshPanel()
    return
  end
  local h = getHouse(house)
  scan.total, scan.done = total, 0
  local vars, requested = {}, {}
  local unlinked = {}   -- item ID -> auctions that never got a link
  linkSamples = {}
  local load = C_Item and C_Item.RequestLoadItemDataByID
  local queue, qi = {}, 1   -- item IDs waiting to be asked for, a few per frame

  local function pump()
    local stop = math.min(qi + LOADS_PER_STEP - 1, #queue)
    for k = qi, stop do pcall(load, queue[k]) end
    qi = stop + 1
  end
  local function ask(id)
    if load and not requested[id] then requested[id] = true; queue[#queue + 1] = id end
  end

  local function gone() return scan ~= mine end        -- finished, or thrown away
  local function closed() return mine.aborted end      -- the auction house closed after the list arrived

  -- read position, auctions lost to the AH closing, unreadable ones, and how much the list grew after it arrived
  local nextIdx, lost, unreadable, grew = 1, 0, 0, 0

  -- every auction without a link counts under its plain version (suffix 0), from the numbers kept at the first read
  local rounds = {}
  -- A slice per frame: there can be 80,000 of them, and closing the auction house lands here at once.
  local function finish(missing)
    local i, noLinkN = 1, 0
    local function step()
      if gone() then return end
      mine.beat = GetTime()
      local t0 = clock and clock()
      local stop = math.min(i + FINISH_BATCH - 1, #missing)
      local j = i
      while j <= stop do
        local r = missing[j]
        if r[2] then
          addAuction(vars, r[2], r[3], r[4], r[5], r[6], nil, r[7])
          unlinked[r[2]] = (unlinked[r[2]] or 0) + 1
          noLinkN = noLinkN + 1
        else
          unreadable = unreadable + 1
        end
        j = j + 1
        if t0 and j % 32 == 0 and clock() - t0 >= SLICE_MS then break end
      end
      i = j
      if i <= #missing then later(0, step); return end
      finishScan(h, vars, total, noLinkN, rounds, unlinked, { unreadable = unreadable, grew = grew })
    end
    step()
  end

  -- The first read, first..first+total-1. An auction without a link is kept as { index, id, count, buyout, minBid,
  -- bid, time left }. Should the auction house close before every auction is read and the list go with it, the
  -- update is thrown away (half a scan would drop the prices of everything not read). An auction without an item or
  -- a count while the list is still there is unreadable: counted, and too many of them stop the scan being saved
  -- (finishScan). When the end is reached, the list's length is asked again: should it have grown meanwhile (it may
  -- come in batches), the new auctions are read too, and how many is kept with the scan.
  local function grown()
    if closed() or not count then return false end
    local okN, n = pcall(count)
    n = okN and numOnly(n) or nil
    if n and n > total then
      grew = grew + (n - total)
      total = n
      scan.total = n
      return true
    end
    return false
  end
  local function readNew(done)
    local missing = {}
    local function step()
      if gone() then return end
      mine.beat = GetTime()
      if not closed() and yielding() then
        later(0.25, step)
        return
      end
      if load and not closed() then pump() end
      local stop = math.min(nextIdx + BATCH - 1, total)
      -- with the auction house closed the list may go any moment: then as many as ever, whatever the frame takes
      local t0 = clock and not closed() and clock()
      local j = nextIdx
      while j <= stop do
        local k = first + j - 1
        local count, buyout, id, minBid, bid, link, left = read(k)
        if id and count and count > 0 then
          if link then
            addAuction(vars, id, count, buyout, minBid, bid, link, left)
          else
            missing[#missing + 1] = { k, id, count, buyout, minBid, bid, left }
            ask(id)
          end
        elseif closed() then
          lost = lost + 1
        else
          -- no item or count yet: read again with the auctions waiting for their link (an item not loaded yet may
          -- answer later); still nothing by the end, and it counts as unreadable
          missing[#missing + 1] = { k }
        end
        j = j + 1
        if t0 and j % 32 == 0 and clock() - t0 >= READ_MS then break end
      end
      stop = j - 1
      if lost > math.max(10, total * 0.01) then
        scan = nil
        h.why = "closed"
        logScan(h, "AH closed while reading")
        bump("closed")
        if not mine.auto then say("the full scan stopped because the auction house closed; prices were left as they were.") end
        return
      end
      nextIdx = stop + 1
      scan.done = math.min(stop, total)
      if nextIdx <= total or grown() then later(0, step) else done(missing) end
    end
    step()
  end
  local function firstPass(done) readNew(done) end

  -- A re-read of the auctions still without a link; the auction house closing ends it at once with the rest unread.
  local function retry(missing, done)
    local i, still = 1, {}
    local function step()
      if gone() then return end
      mine.beat = GetTime()
      if closed() then
        for j = i, #missing do still[#still + 1] = missing[j] end
        done(still)
        return
      end
      if yielding() then
        later(0.25, step)
        return
      end
      if load then pump() end
      local stop = math.min(i + BATCH - 1, #missing)
      local t0 = clock and clock()
      local j = i
      while j <= stop do
        local r = missing[j]
        local count, buyout, id, minBid, bid, link, left = read(r[1])
        local readable = id and count and count > 0
        if readable and link and (r[2] == nil or id == r[2]) then
          addAuction(vars, id, count, buyout, minBid, bid, link, left)
        else
          if readable and r[2] == nil then
            -- unreadable at first, readable now: kept like any auction waiting for its link
            r[2], r[3], r[4], r[5], r[6], r[7] = id, count, buyout, minBid, bid, left
          end
          still[#still + 1] = r
          if r[2] then ask(r[2]) end
        end
        j = j + 1
        if t0 and j % 32 == 0 and clock() - t0 >= READ_MS then break end
      end
      i = j
      if i > #missing then done(still) else later(0, step) end
    end
    step()
  end

  local round = 0
  local function after(missing)
    rounds[#rounds + 1] = #missing
    if #missing == 0 or round >= #RETRY_WAITS or closed() then
      -- one last look at the list's length: auctions it gained during the retries are read before it ends
      if grown() then
        readNew(function(more)
          for _, r in ipairs(more) do missing[#missing + 1] = r end
          finish(missing)
        end)
        return
      end
      finish(missing)
      return
    end
    round = round + 1
    local function drain()
      if gone() then return end
      mine.beat = GetTime()
      if closed() then finish(missing); return end
      if load and qi <= #queue then
        if not yielding() then pump() end
        later(0, drain)
        return
      end
      requested, queue, qi = {}, {}, 1   -- ask again next round: some loads fail or get dropped
      -- the wait ends early when the auction house closes (AUCTION_HOUSE_CLOSED calls scan.wake)
      local woke = false
      local function wake()
        if woke or gone() then return end
        woke, mine.wake = true, nil
        if closed() then finish(missing) else retry(missing, after) end
      end
      mine.wake = wake
      later(RETRY_WAITS[round], wake)
    end
    drain()
  end
  firstPass(after)
end

-- A running update that has made no progress for STALL_AFTER seconds (an error stopped it): let it go, so the next
-- update can start instead of waiting for a /reload. The prices stay as they were.
local STALL_AFTER = 120
-- A request whose wait ran out, or that the auction house closing cut off: its list is still taken if it comes
-- (same house, within LATE_FOR of the request).
local lateScan

local function dropStalled()
  if not scan or not scan.reading or GetTime() - (scan.beat or GetTime()) < STALL_AFTER then return false end
  local err = scan.err
  scan = nil
  bump("stalled")
  noteError("full scan", "stopped (no progress)" .. (err and (": " .. err) or ""))
  if house then
    local h = getHouse(house)
    h.why = "stalled"
    logScan(h, "stopped (no progress)" .. (err and (": " .. err) or ""))
  end
  return true
end
ns.dropStalled = dropStalled

function startScan(auto)
  dropStalled()
  if scan then return end
  if not house or not ahFrame() or not ahFrame():IsShown() then say("open the auction house first."); return end
  local h = getHouse(house)
  local wait = scanWait(h)
  if wait > 0 then
    if auto then return end
    say(("the server allows one price update about every 15 minutes; try again in %d:%02d."):format(math.floor(wait / 60), wait % 60))
    return
  end
  local kind = apiKind()
  lateScan = nil
  if kind == "modern" then
    scan = { started = time(), mode = "replicate", side = houseSide, at = GetServerTime(), auto = auto, house = house }
    C_AuctionHouse.ReplicateItems()
  elseif kind == "classic" then
    local _, canAll = CanSendAuctionQuery()
    if not canAll then
      -- the automatic update asks every second while the window is open: only a press of the button gets a reply
      if not auto then say("the server doesn't allow a price update right now; try again in a minute.") end
      return
    end
    scan = { started = time(), mode = "getall", side = houseSide, at = GetServerTime(), auto = auto, house = house }
    QueryAuctionItems("", nil, nil, 0, nil, nil, true, false, nil)
  else
    if not auto then say("this client has no auction house API I know. Type /eah status and send that to EverlookDB.") end
    return
  end
  h.tried, h.why = time(), nil
  setStatus(nil)
  refreshPanel()
  local mine = scan
  C_Timer.After(SCAN_TIMEOUT, function()
    if scan == mine and not mine.reading then
      scan = nil
      h.why = "noanswer"
      logScan(h, "no answer")
      bump("noanswer")
      -- the list may still come: taken for this house until LATE_FOR after the request (REPLICATE_ITEM_LIST_UPDATE)
      lateScan = mine
      setStatus("No answer from the server. Prices were left as they were.", ns.T.bad)
      if not mine.auto then say("the server didn't send the auction list (it may limit full scans). Try again later.") end
      refreshPanel()
    end
  end)
end

---------------------------------------------------------------------------------------------------------------------
-- Prices from normal searches (modern auction house only: its browse results carry each item's lowest price)

local function captureBrowse()
  if scan or not house or not (C_AuctionHouse and C_AuctionHouse.GetBrowseResults) then return end
  local okCall, results = pcall(C_AuctionHouse.GetBrowseResults)
  if not okCall or type(results) ~= "table" then return end
  local h = getHouse(house)
  local now, day = time(), today()
  local seen = {}
  for _, r in ipairs(results) do
    local key = r.itemKey
    local id = key and ok(key.itemID)
    local each, qty = price(r.minPrice), numOnly(r.totalQuantity)
    if id and each then
      local s = seen[id]
      -- one item can show as several rows (random suffixes): keep its lowest price and add up the quantities
      if not s then
        s = { each, qty or 0 }
        seen[id] = s
      else
        if each < s[1] then s[1] = each end
        s[2] = s[2] + (qty or 0)
      end
    end
  end
  for id, s in pairs(seen) do
    setItem(h, id, { s[1], s[2], nil, now })
    noteDay(h, id, s[1], day)
  end
end

-- One item's live auctions, looked up by Quick sell or Buy: the newest lowest price, so the tooltip and the 30-day
-- low follow what was just seen instead of the last full scan. rows = { { unit = copper each, qty = n }, ... }, every
-- variant of the item (one random-suffix variant alone says nothing about the item's lowest price).
function ns.noteLivePrice(id, rows)
  if scan or not house or not id or type(rows) ~= "table" then return end
  local low, qty = nil, 0
  for _, r in ipairs(rows) do
    local each = type(r) == "table" and price(r.unit)
    if each and (not low or each < low) then low = each end
    if type(r) == "table" and type(r.qty) == "number" then qty = qty + r.qty end
  end
  if not low then return end   -- nothing up with a buyout: keep the last known price
  local h = getHouse(house)
  setItem(h, id, { low, qty, nil, time() })
  noteDay(h, id, low, today())
end

---------------------------------------------------------------------------------------------------------------------
-- Tooltips

-- Which tooltip lines to show (db.tip, set in the options): auction price, 30-day low and market value, vendor price,
-- and with Shift held, the price of a full stack.
local function tipOn(key)
  local t = db and db.tip
  if not t or t[key] == nil then return true end   -- all on by default (the vendor line hides itself where the game shows one)
  return t[key]
end
ns.tipOn = tipOn

local function stackSize(id)
  local okGet, n = pcall(C_Item.GetItemMaxStackSizeByID or function() return nil end, id)
  if okGet and n then return n end
  local info = { pcall(C_Item.GetItemInfo, id) }
  return info[1] and info[9] or 1
end

-- The shared tooltip layout (Libs/EverlookUI/EverlookTooltip.lua): labels left, prices right, one order for every
-- EverlookDB addon's lines.
local Tip = LibStub and LibStub("EverlookTooltip-1", true)

-- The parts of a note joined with " · ", skipping empty ones.
local function join(...)
  local out = {}
  for i = 1, select("#", ...) do
    local p = select(i, ...)
    if type(p) == "string" and p ~= "" then out[#out + 1] = p end
  end
  return table.concat(out, " \194\183 ")
end
-- Tooltip notes are short on purpose (the owner: "a fuckton shorter"): "2,255 · 4h", not "2,255 listed · 4 h ago".
local function listed(n) return (n and (Tip and Tip.Count(n) or num(n)) or "?") end
local function tago(t)
  local d = time() - (t or 0)
  if d < 90 then return "now" end
  if d < 5400 then return math.floor(d / 60 + 0.5) .. "m" end
  if d < 129600 then return math.floor(d / 3600 + 0.5) .. "h" end
  return math.floor(d / 86400 + 0.5) .. "d"
end
ns.tago = tago
-- How old something is, in words for a tooltip: "just now", "30 min", "4 h", "3 days".
local function ageText(t)
  local d = time() - (t or 0)
  if d < 90 then return "just now" end
  if d < 5400 then return math.floor(d / 60 + 0.5) .. " min" end
  if d < 129600 then return math.floor(d / 3600 + 0.5) .. " h" end
  local n = math.floor(d / 86400 + 0.5)
  return n .. (n == 1 and " day" or " days")
end
ns.ageText = ageText
-- "30 min old" (or "just now"): the age of a price.
local function oldText(t)
  local a = ageText(t)
  return a == "just now" and "just now" or (a .. " old")
end
ns.oldText = oldText
-- Parts of a sentence joined with ", ", skipping empty ones.
local function comma(...)
  local out = {}
  for i = 1, select("#", ...) do
    local p = select(i, ...)
    if type(p) == "string" and p ~= "" then out[#out + 1] = p end
  end
  return table.concat(out, ", ")
end
ns.comma = comma
-- The unit a tooltip price is for: "each", or "for 20" while Shift or Ctrl shows a stack.
local function unitText(stack) return (stack or 1) > 1 and ("for " .. stack) or "each" end
ns.unitText = unitText

-- What the tooltip's auction line says for one auction house. it = the saved price { low, quantity, auctions, time }
-- or nil; row = the newest full scan's row for this random-stat version ("of the Bear") or nil; scanned = when the
-- last full scan finished. Returns the label, the sentence under it ("308 listed, 30 min old"), the price (nil for a
-- line without one), whether it is current, for a line without a price the word on the right, and the age alone
-- ("3 h old", what the short tooltip shows). The unit of the price ("each", "for 20") is the caller's note or its
-- section's title. Every line says how old it is: a price is never shown as if it were live. Whose scan it is (yours
-- or the Price Feed's) is left to the Price Feed's own line: on a tooltip the age is what matters (0.61.0).
function ns.auctionLine(label, stack, it, row, scanned, now, serverNow)
  if row and row.low then
    local at = now - (serverNow - (row.at or serverNow))
    return label, comma(listed(row.qty) .. " listed of this roll", oldText(at)), row.low, now - at < STALE, nil, oldText(at)
  end
  if it and it[1] then
    return label, comma(listed(it[2]) .. " listed" .. (row == false and " of any roll" or ""), oldText(it[4])),
      it[1], now - (it[4] or 0) < STALE, nil, oldText(it[4])
  end
  if it and (it[2] or 0) > 0 then
    -- the last full scan found some, but only with a bid and no buyout
    local about = comma(listed(it[2]) .. " listed with bids only", oldText(it[4]))
    return label, about, nil, false, "no buyout", about
  end
  if scanned then
    local about = comma("none listed", "scan " .. oldText(scanned))
    return label, about, nil, false, "none", about
  end
end

-- How many are in the stack the mouse is over (a bag or bank slot), or nil: from the slot itself, else the count the
-- button shows.
local function hoveredCount(tooltip)
  if not tooltip or not tooltip.GetOwner then return nil end
  local okO, owner = pcall(tooltip.GetOwner, tooltip)
  if not okO or type(owner) ~= "table" then return nil end
  if owner.GetBagID and owner.GetID and C_Container and C_Container.GetContainerItemInfo then
    local okB, bag = pcall(owner.GetBagID, owner)
    local okS, slot = pcall(owner.GetID, owner)
    if okB and okS and bag and slot then
      local okI, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
      local n = okI and info and ok(info.stackCount)
      if type(n) == "number" and n > 0 then return n end
    end
  end
  if type(owner.count) == "number" and owner.count > 0 then return owner.count end
  local fs = owner.Count or (owner.GetName and owner:GetName() and _G[owner:GetName() .. "Count"])
  local n = fs and fs.GetText and tonumber(ok(fs:GetText()) or "")
  return n and n > 0 and n or nil
end

-- How many the price lines are for: Ctrl = the stack under the mouse (14 flowers), Shift = a full stack, else one.
-- Also which of them: "hovered", "stack" or nil.
local function tipMultiplier(id, tooltip)
  if IsControlKeyDown and IsControlKeyDown() and tipOn("stack") then
    local n = hoveredCount(tooltip)
    if n then return n, "hovered" end
  end
  if IsShiftKeyDown() and tipOn("stack") then
    local n = stackSize(id) or 1
    return n, n > 1 and "stack" or nil
  end
  return 1, nil
end

-- The Prices section's title in the full tooltip (EverlookTooltip 8): the quantity every price line is for, said once
-- there instead of "for 20" on each line (0.61.0). "Prices, stack of 20", "Prices, your stack of 14", "Prices, each".
function ns.priceTitle(stack, how)
  stack = stack or 1
  if stack <= 1 then return "Prices, each" end
  if how == "hovered" then return "Prices, your stack of " .. stack end
  return "Prices, stack of " .. stack
end
-- The unit a price line's note carries: in the short tooltip "each" / "for 20" on the line; in the full one nil, with
-- the quantity in the section's title (t.Title: EverlookTooltip 8; with an older copy of the library the lines keep
-- their unit).
function ns.priceUnit(t, stack, how, brief)
  if not brief and t.Title then
    t:Title(ns.priceTitle(stack, how))
    return nil
  end
  return unitText(stack)
end

-- The auction house lines and their 30-day low and market value, for the tooltip's item id.
-- Full tooltip (Shift): per house one line, "AH price  1,250 listed, 3 h old, up 35% this week", its 30-day low and
-- market value under it, then "You last paid". The quantity is in the section's title.
-- Short tooltip (EverlookTooltip 7): your side's house (else the neutral one) with its age, and the neutral house
-- only when it matters: cheaper to buy by NEUTRAL_DIFF, or paying that much more after its 15% cut (0.61.0).
ns.NEUTRAL_DIFF = 0.2
-- Why the short tooltip shows the neutral house (its price against your side's, both each), or nil: "36% cheaper",
-- or "40% more after cut" (what selling there pays after its 15% cut against your side's 5%).
function ns.neutralWhy(neutral, mine)
  if type(neutral) ~= "number" or type(mine) ~= "number" or neutral <= 0 or mine <= 0 then return nil end
  if neutral <= mine * (1 - ns.NEUTRAL_DIFF) then
    return math.floor((1 - neutral / mine) * 100 + 0.5) .. "% cheaper"
  end
  local more = (neutral * 0.85) / (mine * 0.95) - 1
  if more >= ns.NEUTRAL_DIFF then return math.floor(more * 100 + 0.5) .. "% more after cut" end
end
local function auctionLines(t, id, tooltip, brief)
  if not db then return end
  local stack, how = tipMultiplier(id, tooltip)
  local function each(p) return stack > 1 and (p * stack) or p end
  local unit = ns.priceUnit(t, stack, how, brief)
  local keys = { factionKey() }
  local neutral = realmKey() .. "-Neutral"
  if db.houses[neutral] or (ns.shared and ns.shared.house(neutral)) then keys[#keys + 1] = neutral end
  -- random-stat gear: the tooltip's own version ("of the Bear") has its own price in the full scan
  local vkey
  if tooltip and tooltip.GetItem then
    local okItem, _, link = pcall(tooltip.GetItem, tooltip)
    local key, sfx = variantOf(id, okItem and ok(link) or nil)
    if key and sfx and sfx ~= 0 then vkey = key end
  end
  -- the week's trend on your side's house (Market.lua), said on its price line
  local trend
  if ns.market and ns.market.trendText then
    local okT, tt = pcall(ns.market.trendText, id)
    trend = okT and tt or nil
  end
  local shown, first = false, nil   -- the short tooltip: whether a house line is written, and its price
  for _, key in ipairs(keys) do
    local h = db.houses[key]
    local side = key:match("%-(%a+)$")
    local isNeutral = side == "Neutral"
    -- our own prices and other players' shared scan, the newer of the two (ns.itemFor)
    local it = ns.itemFor(id, side)
    local d = ns.historyDays(id, side)
    local label = isNeutral and "Neutral AH price" or "AH price"
    if tipOn("auction") and (h or (ns.shared and ns.shared.house(key))) then
      -- false: a version that isn't in the newest scan, so the line says the price is for any version
      local row = vkey and (ns.scanRowFor(vkey, side) or false) or nil
      local left, about, price, fresh, word, old = ns.auctionLine(label, "", it, row, d and ns.pricesAt(side),
        time(), GetServerTime and GetServerTime() or time())
      local tr = not isNeutral and trend or nil
      if left and brief then
        if not shown then
          -- the age only: the count and the week's trend are Shift's (the line must fit on one row)
          t:Line(left, price and Tip.Money(each(price)) or word,
            { note = price and comma(unit, old) or about, stale = not fresh })
          shown, first = true, price
        elseif price and first and fresh then
          -- the neutral house, only when it changes a decision, by how much: cheaper to buy there, or it pays more
          -- after its 15% cut than your side's does after 5%
          local why = ns.neutralWhy(price, first)
          if why then t:Line("Neutral AH", Tip.Money(each(price)), { note = comma(unit, why) }) end
        end
        t:More()
      elseif left then
        t:Line(left, price and Tip.Money(each(price)) or word,
          { note = comma(about, price and tr or nil), stale = not fresh })
        -- how fast it sells here, from EverlookDB players' auctions (SaleRate.lua, the Price Feed's SaleRates.lua)
        if ns.saleRate then
          local okS, sl = pcall(ns.saleRate.line, key, id)
          if okS and sl then t:Detail(sl, nil, { always = true }) end
        end
        -- (why prices are old, "is the EverlookDB App running?", is the Price Feed line's to say, not every
        -- tooltip's: the age on this line is enough here, 0.61.0)
      end
    end
    if d and tipOn("history") and not brief then
      local list = {}
      for _, p in pairs(d) do list[#list + 1] = p end
      table.sort(list)
      if #list > 0 then
        -- one price per line, so every price sits in the right-hand column. The low is the real lowest; the market
        -- value is what it usually goes for (ns.marketValue: two weeks of full scans, bait and spikes damped). Without
        -- full scans (prices from searches only): the middle of the day lows, as before.
        local note = unit ~= "each" and unit or nil
        t:Detail(HISTORY_DAYS .. "-day low", Tip.Money(each(list[1])), { note = note })
        local mv = ns.marketValue(id, side)
        if mv then
          t:Detail("Market value", Tip.Money(each(mv)), { note = note })
        elseif #list > 2 then
          t:Detail(HISTORY_DAYS .. "-day median", Tip.Money(each(list[math.floor((#list + 1) / 2)])), { note = note })
        end
      end
    end
  end
  -- what you paid the last time you bought it at an auction house (the AH log), and how long ago: a line of its own,
  -- not a detail that reads as the neutral house's
  if brief then return end
  if tipOn("bought") then
    local e = ns.lastBought(id)
    if e then t:Line("You last paid", Tip.Money(each(e.unit)), { note = comma(unit, ageText(e.t) .. " ago") }) end
  end
end

-- Your newest auction house purchase of an item (the AH log, db.bought, every character on this account):
-- { unit = copper each, q, t, h } or nil.
function ns.lastBought(id)
  local list = db and db.bought
  if type(list) ~= "table" or not id then return nil end
  local best
  for k = #list, 1, -1 do
    local e = list[k]
    if type(e) == "table" and tonumber(e.id) == id and tonumber(e.q) and e.q > 0 and tonumber(e.c) and e.c > 0
        and (not best or (tonumber(e.t) or 0) > best.t) then
      best = { unit = e.c / e.q, q = e.q, t = tonumber(e.t) or 0, h = e.h }
    end
  end
  return best
end

-- Where an item's disenchant chances come from, in a few words.
function ns.deSourceText(source)
  return (source == "item" or source == "kind") and "players' disenchants" or source == "measured" and "original game's records"
    or source == "rough" and "rough estimate" or "estimate"
end
-- The sentence under the disenchant value: where the odds come from and how old the prices are.
function ns.deSourceLine(source, oldest)
  local from = (source == "item" or source == "kind") and "Odds from players' disenchants"
    or source == "measured" and "Odds from the original game's records"
    or source == "rough" and "Odds roughly estimated" or "Odds estimated"
  return comma(from, oldest and ("prices " .. oldText(time() - oldest)) or nil)
end

-- "|T..|t Strange Dust  1-2 (75%)": a disenchant material as the tooltip and the preview show it.
function ns.deMatText(m, noIcon)
  local okI, icon = pcall(C_Item.GetItemIconByID, m[1])
  local name = ns.deMatName and ns.deMatName(m[1]) or ("item " .. m[1])
  return ((not noIcon and okI and icon) and ("|T" .. icon .. ":0|t ") or "") .. name .. "  " .. ns.deCountText(m)
    .. " (" .. ns.deChanceText(m[2]) .. ")"
end

-- The disenchant section of an item tooltip (under the "Disenchant" header). With the materials shown (the setting
-- "debreakdown", on by default):
--   Disenchant value  each                          17s 30c
--       [icon] Strange Dust  1-2 (75%)              12s 30c
--       [icon] Lesser Magic Essence  1-2 (20%)       5s
--       Odds from players' disenchants, prices 10 min old
-- each material's worth (chance x average count x its price) right, nothing when it has no price; the value green when
-- it pays more than selling the item would, red when less. Without them, the value and the sentence only.
-- brief (the short tooltip): the value line alone, and only for an enchanter who can disenchant it or when it pays
-- more than selling; its note says which way it goes.
local function disenchantLine(t, id, tt, brief)
  if not db or not tipOn("disenchant") or not ns.deMaterials then return end
  local mats, value, oldest, source = ns.deMaterials(id)
  if not mats then
    if source == "unmeasured" and not brief then t:Line("Disenchant value", "not measured yet", { stale = true }) end
    return
  end
  -- where the chances are from, and how old the oldest material price is, so an old estimate doesn't pass for today's
  local stale = value ~= nil and (oldest or 0) >= STALE
  local about = ns.deSourceLine(source, value and (oldest or 0) or nil)
  local tone
  local best = value and not stale and ns.bestSale(id)
  if best then tone = value > best and "good" or value < best and "bad" or nil end
  if brief then
    t:More()
    if not value then return end
    local more = best and value > best
    if not more and not ns.canDisenchant(id) then return end
    local note = best and (value > best and "each, more than selling" or value < best and "each, selling pays more") or "each"
    t:Line("Disenchant", Tip.Money(value, { approx = true }), { note = note, stale = stale, tone = tone })
    return
  end
  t:Line("Disenchant value", value and Tip.Money(value) or "some unpriced", { note = value and "each" or nil, stale = stale or not value, tone = tone })
  if ns.deLog and ns.deLog.showMaterials and ns.deLog.showMaterials() then
    for _, m in ipairs(mats) do
      t:Detail(ns.deMatText(m), m[7] and Tip.Money(m[7]) or nil, { always = true })
    end
  end
  t:Detail(about, nil, { always = true })
end

-- What buying the materials, crafting one and selling it on the AH makes, in copper (below 0: a loss): the lowest
-- auction after the house's cut (5%, 15% at the neutral houses; the deposit comes back) minus cost, what the
-- materials cost for one. Also whether a price in it is old. nil while the item has no auction price.
function ns.craftProfit(id, cost, oldest)
  local it = ns.itemFor and ns.itemFor(id)
  local ah = it and it[1]
  if type(ah) ~= "number" or ah <= 0 or type(cost) ~= "number" or cost <= 0 then return nil end
  local cut = tostring(ns.houseOrFaction and ns.houseOrFaction() or ""):match("%-Neutral$") and 15 or 5
  local old = time() - (it[4] or 0) >= STALE or (oldest ~= nil and time() - oldest >= STALE)
  return math.floor(ah * (1 - cut / 100)) - cost, old
end

-- The Crafting section (CraftTip.lua): what the item is made from with each reagent's price, buy ready-made or make
-- it and which saves, who of you can make it, and what crafting it to sell earns.
local function craftLine(t, id, brief)
  if not db or not tipOn("craft") then
    if ns.craftTip then ns.craftTip.whoFor = nil end
    return
  end
  if ns.craftTip then ns.craftTip.lines(t, id, brief) end
end

-- Whether the game already put its own "Sell Price" on this tooltip (it does in bags, not on quest rewards, loot or links)
local tipDebug   -- /eah tipdebug: the next item tooltip prints what the vendor line saw
local function gameShowsSellPrice(tt)
  if not tt then return false end
  -- a money frame that is really on this tooltip (the count alone can be left over from an earlier tooltip)
  local tname = tt.GetName and tt:GetName()
  for i = 1, (tt.shownMoneyFrames or 0) do
    local mf = tname and _G[tname .. "MoneyFrame" .. i]
    if mf and mf.IsShown and mf:IsShown() and (not mf.GetParent or mf:GetParent() == tt) then return true end
  end
  local name, label = tt.GetName and tt:GetName(), SELL_PRICE
  if not name or not label then return false end
  for i = 1, (tt.NumLines and tt:NumLines() or 0) do
    local fs = _G[name .. "TextLeft" .. i]
    local text = fs and fs.GetText and fs:GetText()
    if text and text:find(label, 1, true) == 1 then return true end
  end
  return false
end

-- Whether the item on this tooltip is yours to sell: it sits in a bag or bank slot, or you carry one.
function ns.tipOwned(id, tt)
  local owner = tt and tt.GetOwner and select(2, pcall(tt.GetOwner, tt))
  if type(owner) == "table" and owner.GetBagID then return true end
  local count = (C_Item and C_Item.GetItemCount) or GetItemCount
  local okC, n = pcall(count or error, id)
  n = okC and ok(n) or nil
  return type(n) == "number" and n > 0
end

local function vendorLine(t, id, tt, brief)
  if tipDebug and tt then
    tipDebug = nil
    local info = { pcall(C_Item.GetItemInfo, id) }
    print(("|cff4fc3f7EverlookDB Auctions|r tooltip: item %s, sell price %s, setting %s, game shows a sell price: %s (money frames %s)"):format(
      tostring(id), tostring(info[1] and info[12]), tostring(tipOn("vendor")), tostring(gameShowsSellPrice(tt)),
      tostring(tt.shownMoneyFrames)))
  end
  -- always shown, first and in large print, even where the game has its own Sell Price further up (the owner's ask:
  -- "vendor price at the top of all, large, a can't-miss signal"; the game's line is small and easy to overlook)
  if not db or not tipOn("vendor") then return end
  -- 0.46.1: one Sell line and one Buy line (the owner: "buy from ah, sell to ah, most profit ah but also vendor ... a
  -- mess"). The Sell line is the verdict's (verdictLine) when it has one; this is only the plain vendor price without it.
  if ns.tipVerdict and ns.tipVerdict(id, tt) and not (brief and not ns.tipOwned(id, tt)) then return end
  local stack, how = tipMultiplier(id, tt)
  local info = { pcall(C_Item.GetItemInfo, id) }
  local sell = ok(info[1] and info[12])
  if sell and sell > 0 then
    t:Line("|cffffd100Sell to vendor|r", Tip.Money(sell * stack), { big = true, note = ns.priceUnit(t, stack, how, brief) })
  end
end

-- Buy: the cheapest place, the other one as a note. Only for an item a vendor sells (ns.VENDORBUY, from EverlookDB), at
-- your price there (VendorPrice.lua: reputation and other discounts). A vendor item dearer on the AH says by how much.
local function buyLine(t, id, tt, brief)
  if not db or not tipOn("vendor") then return end
  if brief then
    -- the line alone; the other place's price and the reason behind Shift
    local sink = t
    t = setmetatable({ Detail = function() sink:More() end }, { __index = sink })
  end
  local stack, how = tipMultiplier(id, tt)
  local buy = ns.VENDORBUY and ns.VENDORBUY[id]
  -- what you pay there: your reputation and other discounts (VendorPrice.lua), else the list price
  local yours, yhow = nil, nil
  if ns.vendorPrice then yours, yhow = ns.vendorPrice.of(id) end
  if yours and yours > 0 then buy = yours end
  if not (type(buy) == "number" and buy > 0) then return end
  local unit = ns.priceUnit(t, stack, how, brief)
  local it = ns.itemFor and ns.itemFor(id)
  local ah = it and it[1]
  if type(ah) == "number" and ah > 0 and ah < buy then
    t:Line("|cffffd100Buy on AH|r", Tip.Money(ah * stack), { big = true, note = unit })
    t:Detail("Vendor asks", Tip.Money(buy * stack), { always = true, note = unit ~= "each" and unit or nil })
    return
  end
  local why = yhow == "seen" and "What you paid there" or yhow == "about" and "With your discount" or nil
  if type(ah) == "number" and ah > buy * 1.1 and ah - buy >= 10 then
    local times = ah / buy
    why = times >= 2 and ("The AH asks %dx as much"):format(math.floor(times + 0.5)) or "The AH asks more"
  end
  t:Line("|cffffd100Buy from vendor|r", Tip.Money(buy * stack), { big = true, note = unit })
  if why then t:Detail(why, nil, { always = true }) end
end

-- "Item level  22" in green, on weapons and armor only: the tooltip's own version (a scaled or upgraded item has its
-- own level in its link), else the item's base level. First of the gear group, above "Upgrade for ...".
-- Addons that put the item level on the tooltip themselves: ours is then left out, so it never shows twice.
ns.ILVL_ADDONS = { "TacoTip", "SimpleItemLevel", "iLvLr", "ItemLevelTooltip" }
local ilvlAddon
local function otherShowsItemLevel(tt)
  if ilvlAddon == nil and IsLoggedIn and IsLoggedIn() then
    ilvlAddon = false
    local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    for _, name in ipairs(ns.ILVL_ADDONS) do
      local okL, on = pcall(loaded or error, name)
      if okL and ok(on) then ilvlAddon = true; break end
    end
  end
  if ilvlAddon then return true end
  -- the game's own line (or an addon's that drew before us)
  local name = tt and tt.GetName and tt:GetName()
  if not name then return false end
  for i = 2, math.min(12, tt.NumLines and tt:NumLines() or 0) do
    local fs = _G[name .. "TextLeft" .. i]
    local text = fs and fs.GetText and ok(fs:GetText())
    if type(text) == "string" and text:lower():find("^item level") then return true end
  end
  return false
end

local function ilvlLine(t, id, tt)
  if not db or not tipOn("ilvl") then return end
  local okI, _, _, _, base, _, _, _, _, _, _, _, classID = pcall(C_Item.GetItemInfo, id)
  if not okI then return end
  classID = ok(classID)
  if classID ~= 2 and classID ~= 4 then return end
  if otherShowsItemLevel(tt) then return end
  local level = ok(base)
  if tt and tt.GetItem and C_Item.GetDetailedItemLevelInfo then
    local okL, _, link = pcall(tt.GetItem, tt)
    link = okL and ok(link) or nil
    if link then
      local okD, lv = pcall(C_Item.GetDetailedItemLevelInfo, link)
      lv = okD and ok(lv) or nil
      if type(lv) == "number" and lv > 0 then level = lv end
    end
  end
  if type(level) ~= "number" or level <= 0 then return end
  t:Line("Item level", tostring(level), { tone = "good" })
end

-- "Most profit: Vendor" or "Most profit: Auction": which pays more for this item, the vendor or the auction house after its
-- cut (5%, or 15% at the neutral houses in Booty Bay, Gadgetzan and Everlook; the deposit is left out: it comes back
-- when the item sells). Only when both prices are known; an old auction price makes the line grey.
-- Returns "auction" or "vendor", the difference per item in copper, whether the price is old, and the cut in percent.
function ns.sellVerdict(id)
  local it = ns.itemFor(id)
  local ah = it and it[1]
  local info = { pcall(C_Item.GetItemInfo, id) }
  local sell = ok(info[1] and info[12])
  if type(ah) ~= "number" or ah <= 0 or type(sell) ~= "number" or sell <= 0 then return nil end
  local cut = tostring(ns.houseOrFaction and ns.houseOrFaction() or ""):match("%-Neutral$") and 15 or 5
  local net = math.floor(ah * (1 - cut / 100))
  -- The auction house only wins when it's clearly worth the bother (listing, waiting, the deposit, being undercut):
  -- at least 20% and 50 copper more than the vendor, after the cut. Anything closer is "vendor": the sure, instant money.
  -- The difference is how much more the winner pays; 0 when the vendor wins only because the AH isn't worth it.
  if net >= sell * 1.2 and net - sell >= 50 then return "auction", net - sell, time() - (it[4] or 0) >= STALE, cut end
  return "vendor", math.max(0, sell - net), time() - (it[4] or 0) >= STALE, cut
end

-- Whether the item on this tooltip is bound to you (so it can't go on the auction house): bind on pickup, or a
-- "Soulbound" line on the tooltip.
local function tipBound(id, tt)
  local okI, _, _, _, _, _, _, _, _, _, _, _, _, _, bindType = pcall(C_Item.GetItemInfo, id)
  if okI and ok(bindType) == 1 then return true end
  local name = tt and tt.GetName and tt:GetName()
  if not name then return false end
  local words = {}
  for _, w in ipairs({ ITEM_SOULBOUND, ITEM_ACCOUNTBOUND, ITEM_BNETACCOUNTBOUND }) do
    if type(w) == "string" then words[w] = true end
  end
  for i = 1, math.min(6, tt.NumLines and tt:NumLines() or 0) do
    local fs = _G[name .. "TextLeft" .. i]
    local text = fs and fs.GetText and ok(fs:GetText())
    if text and words[text] then return true end
  end
  return false
end
ns.tipBound = tipBound

-- The best thing to do with an item: "vendor", "auction" or "disenchant", how much more it pays than the next best
-- (copper, per item), whether a price in it is old, and the AH cut in percent. Like ns.sellVerdict, plus:
--   * a bound item can't be auctioned, so the auction house is left out;
--   * with your Enchanting skill high enough for the item (canDE), disenchanting it and selling the materials (after
--     the AH cut) wins whenever it pays more than the best sale.
-- nil when nothing is known.
function ns.sellChoice(id, bound, canDE)
  local which, diff, stale, cut = ns.sellVerdict(id)
  local info = { pcall(C_Item.GetItemInfo, id) }
  local sell = ok(info[1] and info[12])
  sell = type(sell) == "number" and sell > 0 and sell or nil
  if bound and which == "auction" or bound and not which then
    which, diff, stale = sell and "vendor" or nil, 0, false
  end
  cut = cut or (tostring(ns.houseOrFaction and ns.houseOrFaction() or ""):match("%-Neutral$") and 15 or 5)
  if not canDE or not ns.deMaterials then
    if not which then return nil end
    return which, diff, stale, cut
  end
  local _, value, oldest = ns.deMaterials(id)
  if not value or value <= 0 then
    if not which then return nil end
    return which, diff, stale, cut
  end
  local deNet = math.floor(value * (1 - cut / 100))
  local deStale = (oldest or 0) >= STALE
  -- what the best sale pays per item
  local best = sell or 0
  if which == "auction" then best = best + diff end
  if deNet > best then
    return "disenchant", deNet - best, deStale or (which == "auction" and stale) or false, cut
  end
  if not which then return nil end
  return which, diff, stale, cut
end

-- Whether your Enchanting skill is high enough to disenchant the item.
function ns.canDisenchant(id)
  local skill = ns.flips and ns.flips.enchantingSkill and ns.flips.enchantingSkill()
  if not skill then return false end
  local okI, _, _, _, ilvl = pcall(C_Item.GetItemInfo, id)
  ilvl = okI and ok(ilvl) or nil
  return type(ilvl) == "number" and ns.flips.skillFor and skill >= ns.flips.skillFor(ilvl) or false
end

-- The verdict for this tooltip (nil when there is none to show): which, diff, stale, cut
function ns.tipVerdict(id, tt)
  if not db or not tipOn("verdict") then return nil end
  return ns.sellChoice(id, tipBound(id, tt), ns.canDisenchant(id))
end

-- brief (the short tooltip): only for an item that is yours to sell, the reason on the line, nothing under it.
local function verdictLine(t, id, tt, brief)
  if not db or not tipOn("verdict") then return end
  if brief and not ns.tipOwned(id, tt) then return end
  local which, diff, stale, cut = ns.tipVerdict(id, tt)
  if not which then return end
  local stack, how = tipMultiplier(id, tt)
  local unit = ns.priceUnit(t, stack, how, brief)
  local info = { pcall(C_Item.GetItemInfo, id) }
  local sell = ok(info[1] and info[12])
  sell = type(sell) == "number" and sell > 0 and sell or 0
  -- One Sell line, top of our block: where to sell it, what you get there, the other place as a note. In the winner's
  -- colour (Auction green, Vendor gold, Disenchant purple) and 7% bigger; an old price makes it grey.
  local AUCTION, VENDOR, DISENCHANT = { 0.36, 0.88, 0.44 }, { 1, 0.82, 0 }, { 0.78, 0.55, 1 }
  local c = stale and Tip.COLOR.stale or (which == "auction" and AUCTION or which == "disenchant" and DISENCHANT or VENDOR)
  local opt = { labelColor = c, color = c, scale = 1.07, stale = stale }
  if which == "disenchant" then
    opt.note = comma(unit, "over selling")
    t:Line("Disenchant it", Tip.Money(diff * stack, { sign = true }), opt)
  elseif which == "auction" then
    -- the vendor's price under it, always: the game's own Sell Price is for the whole hovered stack, ours per item
    -- (or per stack with Shift/Ctrl), so the note says which
    opt.note = comma(unit, "after " .. (cut or 5) .. "% cut")
    t:Line("Sell on AH", Tip.Money((sell + diff) * stack), opt)
    if sell > 0 and brief then t:More()
    elseif sell > 0 then t:Detail("Vendor pays", Tip.Money(sell * stack), { always = true, note = unit ~= "each" and unit or nil }) end
  else
    local why = diff <= 0 and not tipBound(id, tt)
    -- the short tooltip says why on the line: the vendor pays more, or the AH no more (and the vendor pays now)
    local because = brief and (why and "same as AH, no wait" or diff > 0 and "AH pays less") or nil
    opt.note = comma(unit, because)
    t:Line("Sell to vendor", Tip.Money(sell * stack), opt)
    if why and not brief then t:Detail("The AH pays too little more after its cut", nil, { always = true }) end
  end
end

-- Whether 30-day lows and medians need Shift held (db.tip.detail = "shift"; shown always by default). The setting is
-- shared by every EverlookDB addon's detail lines on the tooltip.
function ns.tipDetail(mode)
  if mode ~= nil and db then
    db.tip = db.tip or {}
    db.tip.detail = mode == "shift" and "shift" or nil
  end
  local m = db and db.tip and db.tip.detail or "always"
  if Tip then Tip:SetDetail(m) end
  return m
end

local function hookTooltips()
  if not Tip then return end
  ns.tipDetail()
  if Tip.LoadSolid then Tip:LoadSolid(db and db.tip) end
  if Tip.LoadCompact then Tip:LoadCompact(db and db.tip) end
  -- brief = true: each writes its own short version (ctx.brief, EverlookTooltip 7); the item level is detail only
  Tip:Register({ id = "EverlookDBAuctions.auction", kind = "item", order = Tip.ORDER.auction, brief = true,
    add = function(t, ctx) if ctx.id then auctionLines(t, ctx.id, ctx.tooltip, ctx.brief) end end })
  Tip:Register({ id = "EverlookDBAuctions.disenchant", kind = "item", order = Tip.ORDER.disenchant, brief = true,
    add = function(t, ctx) if ctx.id then disenchantLine(t, ctx.id, ctx.tooltip, ctx.brief) end end })
  Tip:Register({ id = "EverlookDBAuctions.craft", kind = "item", order = Tip.ORDER.craftCost or (Tip.ORDER.disenchant + 2),
    brief = true, add = function(t, ctx) if ctx.id then craftLine(t, ctx.id, ctx.brief) end end })
  Tip:Register({ id = "EverlookDBAuctions.vendor", kind = "item", order = 0, brief = true, -- the plain vendor price, when there is no Sell verdict
    add = function(t, ctx) if ctx.id then vendorLine(t, ctx.id, ctx.tooltip, ctx.brief) end end })
  Tip:Register({ id = "EverlookDBAuctions.ilvl", kind = "item", order = Tip.ORDER.gear or 50, brief = false, -- first of the gear group
    add = function(t, ctx) if ctx.id then ilvlLine(t, ctx.id, ctx.tooltip) end end })
  Tip:Register({ id = "EverlookDBAuctions.verdict", kind = "item", order = 1, brief = true, -- first: the Sell line tops our block
    add = function(t, ctx) if ctx.id then verdictLine(t, ctx.id, ctx.tooltip, ctx.brief) end end })
  Tip:Register({ id = "EverlookDBAuctions.buy", kind = "item", order = 2, brief = true, -- then the Buy line
    add = function(t, ctx) if ctx.id then buyLine(t, ctx.id, ctx.tooltip, ctx.brief) end end })
end
ns.tooltipLines = { auction = auctionLines, disenchant = disenchantLine, vendor = vendorLine, craft = craftLine, ilvl = ilvlLine }

---------------------------------------------------------------------------------------------------------------------
-- Events and commands

local visits = 0   -- counts auction house visits, so a timer from an earlier visit does nothing

local function onShow(retried)
  if not retried then visits = visits + 1 end
  house, houseSide = currentHouseKey()
  local parent = ahFrame()
  -- Blizzard loads the auction house UI on this same event; if it isn't there yet, look again next frame
  if not parent and not retried then C_Timer.After(0, function() if house then onShow(true) end end); return end
  if parent and not panel then panel = makePanel(parent) end
  asking = false
  setStatus(nil)
  refreshPanel()
  -- once per account, without the Price Feed's data: one quiet chat line saying where it comes from
  if ns.shared and ns.shared.hintOnce then pcall(ns.shared.hintOnce) end
  -- Automatic full scan when the last one is 30+ minutes old (db.auto, on by default; /eah auto off).
  -- AUTO_DELAY seconds after opening first: a quick visit (buy one thing, close) doesn't spend the server's one scan
  -- per 15 minutes on a list nobody waits for, and the window finishes opening before the list comes in.
  if db.auto ~= false and not scan then
    local h = getHouse(house)
    local quiet = time() - (declined[house] or 0) < AUTO_EVERY
    if db.autoAsk ~= false then
      -- ask at once; nothing starts until you press Yes
      if not quiet and (not h.tried or time() - h.tried >= AUTO_EVERY) and scanWait(h) <= 0 then
        asking = true
        refreshPanel()
      end
    elseif not h.tried or time() - h.tried >= AUTO_EVERY then
      local visit = visits
      C_Timer.After(AUTO_DELAY, function()
        if visit == visits and house and not scan and ahFrame() and ahFrame():IsShown() then startScan(true) end
      end)
    end
  end
end

local FIX_FROM = 20773   -- 2026-11-16 (days since 1970, UTC): the day before v0.10.0 shipped
local FIX_MEMORY_FROM = 20771   -- 2026-11-14: Quick sell suggested the divided price from its first version
local function maxStackOf(id)
  -- the addon's own saved item details first (there at login), then the game
  local info = db and db.itemInfo and db.itemInfo[id]
  if type(info) == "table" and type(info[10]) == "number" then return info[10] end
  if type(info) == "string" then   -- packed "quality^ilvl^req^category^type^equip^icon^sell^stack^name" (Search.lua)
    local n = 0
    for part in (info .. "^"):gmatch("([^%^]*)%^") do
      n = n + 1
      if n == 9 then local v = tonumber(part); if v then return v end; break end
    end
  end
  local okS, n = pcall(C_Item.GetItemMaxStackSizeByID or function() return nil end, id)
  if okS and type(n) == "number" then return n end
  return nil
end

-- Scans and houses saved while the game didn't say the realm (v0.16.0 and older on client build 71037 saved realm ""
-- and realm ID 0 or the real ID, and the house "-Alliance"; this version saves "?" and marks the scan needsRealm). At each login, once the realm is known,
-- they get this realm, but only when that is certain:
--   - the scan names its realm in part (its ID, name or normalized name) and that part is this realm's, or
--   - nothing in it names a realm, it is of this character's side (or Neutral), and the account's saved data names
--     no other realm (houses, scans, realms seen).
-- Everything else stays as it is and /eah status says so. The scan's file changes, so the app sends it again.
local function noRealm(s) return s == nil or s == "" or s == "?" end
local function noRealmID(n) return type(n) ~= "number" or n <= 0 end

local function otherRealmKnown(name, id)
  for key in pairs(db.houses) do
    local r = tostring(key):match("^(.*)%-%a+$")
    if r and not noRealm(r) and r ~= name then return true end
  end
  for _, sc in ipairs(db.scans) do
    if not noRealm(sc.realm) and sc.realm ~= name then return true end
    if not noRealmID(sc.realmID) and sc.realmID ~= id then return true end
  end
  for kid in pairs(type(db.realms) == "table" and db.realms or {}) do if kid ~= id then return true end end
  return false
end

local function mergeHouse(from, to)
  to.items, to.days = to.items or {}, to.days or {}
  for id, v in pairs(from.items or {}) do
    local w = to.items[id]
    if type(v) == "table" and (type(w) ~= "table" or (v[4] or 0) > (w[4] or 0)) then to.items[id] = v end
  end
  for id, d in pairs(from.days or {}) do
    if type(d) == "table" then
      local t = to.days[id] or {}
      to.days[id] = t
      for day, low in pairs(d) do if not t[day] or low < t[day] then t[day] = low end end
    end
  end
  if (from.scanned or 0) > (to.scanned or 0) then to.scanned, to.took = from.scanned, from.took end
  for k, v in pairs(from) do if to[k] == nil then to[k] = v end end
end

local function repairRealms()
  if not db then return end
  local name, id, norm = readRealm()
  local pending = {}
  for _, sc in ipairs(db.scans) do
    if type(sc) == "table" and (noRealm(sc.realm) or noRealmID(sc.realmID) or sc.needsRealm) then pending[#pending + 1] = sc end
  end
  local houseKeys = {}
  for key in pairs(db.houses) do
    local r, side = tostring(key):match("^(.*)%-(%a+)$")
    if r and noRealm(r) then houseKeys[#houseKeys + 1] = { key = key, side = side } end
  end
  -- /eah status counts the scans that name no realm at all (one with its name or ID the site places by itself)
  local function count()
    realmUnfixed = 0
    for _, sc in ipairs(pending) do
      if noRealm(sc.realm) and noRealmID(sc.realmID) then realmUnfixed = realmUnfixed + 1 end
    end
  end
  count()
  -- the ID is enough for a scan (the site names the realm from its ID); a house key needs the name
  if not id or (#pending == 0 and #houseKeys == 0) then return end
  local faction = ok(UnitFactionGroup and UnitFactionGroup("player"))
  local others = otherRealmKnown(name, id)
  local function mySide(side) return side == "Neutral" or (faction ~= nil and side == faction) end
  local region = textOnly(GetCurrentRegionName and GetCurrentRegionName())
  for _, sc in ipairs(pending) do
    local same
    if not noRealmID(sc.realmID) then same = sc.realmID == id
    elseif not noRealm(sc.realm) then same = name ~= nil and sc.realm == name
    elseif textOnly(sc.realmNormalized) and norm then same = squash(sc.realmNormalized) == squash(norm)
    else same = not others and mySide(sc.side) end
    if same and ((noRealm(sc.realm) and name) or noRealmID(sc.realmID)) then
      if noRealm(sc.realm) then sc.realm = name end
      if noRealmID(sc.realmID) then sc.realmID = id end
      sc.realmNormalized = norm or textOnly(sc.realmNormalized)
      sc.region = textOnly(sc.region) or region
      sc.realmFixed = true
    end
    if not noRealm(sc.realm) and not noRealmID(sc.realmID) then sc.needsRealm = nil end
  end
  count()
  if others or not name then return end
  for _, k in ipairs(houseKeys) do
    if mySide(k.side) then
      local from, to = db.houses[k.key], name .. "-" .. k.side
      db.houses[k.key] = nil
      if type(from) == "table" then
        if type(db.houses[to]) == "table" then mergeHouse(from, db.houses[to]) else db.houses[to] = from end
      end
    end
  end
end
ns.repairRealms = repairRealms

local events = {}

-- Whether a scan is of an auction house this character uses: its realm and side, or the neutral one. nil while the
-- realm isn't known at all (then nothing is packed or read back on a guess).
local function isHere(sc)
  local realm, realmID = readRealm()
  if not realm and not realmID then return nil end
  if not ((realm and sc.realm == realm) or (realmID and sc.realmID == realmID)) then return false end
  local faction = ok(UnitFactionGroup and UnitFactionGroup("player"))
  return sc.side == "Neutral" or sc.side == faction or faction == nil
end

-- At login: the newest scans of this character's houses as tables again, for everything that reads them.
local unpackedHere = false
local function unpackHere()
  local realm, realmID = readRealm()
  if unpackedHere or not db or (not realm and not realmID) then return end
  unpackedHere = true
  local keep = newestPerHouse(db.scans)
  for _, sc in ipairs(db.scans) do
    if keep[sc] and sc.lazy and isHere(sc) then ns.scanRows(sc) end
  end
  -- the market values of the houses tooltips read, now rather than at the first tooltip
  for _, key in ipairs({ factionKey(), realmKey() .. "-Neutral" }) do
    if type(db.houses[key]) == "table" then mktOf(db.houses[key]) end
  end
end

-- At logout (and /reload), just before the game writes the file: the newest scans of other houses are packed, this
-- character's are tables, and every house's market values are packed into their text.
local function beforeSave()
  if not db then return end
  local keep = newestPerHouse(db.scans)
  for _, sc in ipairs(db.scans) do
    local here = keep[sc] and isHere(sc)
    if here == true then guard("logout: scans", keepAsTable, sc)
    elseif here == false then guard("logout: scans", packAway, sc) end
  end
  for key, h in pairs(db.houses) do
    if type(h) == "table" and type(h.mkt) == "table" then
      guard("logout: " .. key, function()
        pruneSeries(h.mkt)
        local text = packSeries(h.mkt)
        h.mktp, h.mkt = text ~= "" and text or nil, nil
      end)
    end
  end
end
ns.beforeSave = beforeSave

-- the realm is surely known by the time the character is in the world: put old scans right then
function events.PLAYER_LOGIN() repairRealms(); guard("login: scans", unpackHere) end
function events.PLAYER_ENTERING_WORLD() repairRealms(); guard("login: scans", unpackHere) end
function events.PLAYER_LOGOUT() beforeSave() end

---------------------------------------------------------------------------------------------------------------------
-- Loading the saved data. The file is checked before use, a part at a time: a part that isn't what it must be (a hand
-- edit, a half-written file, a bug in an older version) is reset or dropped on its own, noted in the error ledger with
-- what it was, and everything else loads as usual. Each step runs on its own guard, so one that fails never stops the
-- next (tooltips, the realm repair, the health record).

local function isTable(v) return type(v) == "table" end

-- Reset when it isn't a table: "what" is noted. Returns the (new) table.
local function tableAt(t, key, what)
  local v = t[key]
  if isTable(v) then return v end
  if v ~= nil then noteError("saved data", what .. " was unreadable and was reset"); bump("resets") end
  t[key] = {}
  return t[key]
end

-- One day series ({ [itemID] = { [day] = price } }): drops what isn't one. Returns how many entries went.
local function checkSeries(t)
  local bad = 0
  for id, d in pairs(t) do
    if type(id) ~= "number" or not isTable(d) then
      t[id] = nil
      bad = bad + 1
    else
      for day, p in pairs(d) do
        if type(day) ~= "number" or not price(p) then d[day] = nil; bad = bad + 1 end
      end
      if next(d) == nil then t[id] = nil end
    end
  end
  return bad
end

local function checkHouse(key, h)
  local items = tableAt(h, "items", key .. " prices")
  local days = tableAt(h, "days", key .. " day lows")
  local bad = 0
  for id, v in pairs(items) do
    -- { lowest price or nil (bids only), quantity, auctions, time }: a price of 0 or less, or a time that isn't a
    -- number, makes the entry unusable
    if type(id) ~= "number" or not isTable(v) or (v[1] ~= nil and not price(v[1]))
        or (v[4] ~= nil and type(v[4]) ~= "number") or (v[2] ~= nil and type(v[2]) ~= "number") then
      items[id] = nil
      bad = bad + 1
    end
  end
  bad = bad + checkSeries(days)
  if h.mkt ~= nil then
    if isTable(h.mkt) then bad = bad + checkSeries(h.mkt) else h.mkt = nil; bad = bad + 1 end
  end
  if h.mktp ~= nil and type(h.mktp) ~= "string" then h.mktp = nil; bad = bad + 1 end
  for _, k in ipairs({ "tried", "scanned", "took", "enchanted" }) do
    if h[k] ~= nil and type(h[k]) ~= "number" then h[k] = nil; bad = bad + 1 end
  end
  if h.why ~= nil and type(h.why) ~= "string" then h.why = nil end
  if h.log ~= nil then
    if isTable(h.log) then
      for i = #h.log, 1, -1 do
        local e = h.log[i]
        if not isTable(e) or type(e.how) ~= "string" or type(e.at) ~= "number" then table.remove(h.log, i); bad = bad + 1 end
      end
    else
      h.log = nil
      bad = bad + 1
    end
  end
  if h.ench ~= nil then
    if isTable(h.ench) then
      for k, v in pairs(h.ench) do if type(v) ~= "string" then h.ench[k] = nil; bad = bad + 1 end end
    else
      h.ench = nil
      bad = bad + 1
    end
  end
  if h.qty ~= nil and not isTable(h.qty) then h.qty = nil; bad = bad + 1 end
  if bad > 0 then
    noteError("saved data", ("%s: %d unreadable entries dropped"):format(key, bad))
    bump("resets")
  end
end

local function checkScans()
  local scans = tableAt(db, "scans", "the saved scans")
  local kept, dropped, badRows = {}, 0, 0
  for i = 1, #scans do
    local sc = scans[i]
    if isTable(sc) and type(sc.at) == "number" then
      if sc.rows ~= nil and not isTable(sc.rows) then sc.rows = nil; badRows = badRows + 1 end
      for k, v in pairs(sc.rows or {}) do
        if type(k) ~= "string" or type(v) ~= "string" then sc.rows[k] = nil; badRows = badRows + 1 end
      end
      if sc.deals ~= nil and not isTable(sc.deals) then sc.deals = nil end
      for _, f in ipairs({ "z", "packed", "dealsPacked" }) do
        if sc[f] ~= nil and type(sc[f]) ~= "string" then sc[f] = nil; badRows = badRows + 1 end
      end
      kept[#kept + 1] = sc
    else
      dropped = dropped + 1
    end
  end
  -- anything that isn't a plain list (holes, other keys) goes too
  for k in pairs(scans) do
    if type(k) ~= "number" or k < 1 or k > #scans or math.floor(k) ~= k then dropped = dropped + 1 end
  end
  if dropped > 0 or badRows > 0 then
    db.scans = kept
    noteError("saved data", ("scans: %d unreadable dropped, %d unreadable rows dropped"):format(dropped, badRows))
    bump("resets")
  end
end

-- The whole check: top-level tables, every house, every scan, the small lists the core reads.
local function checkSaved()
  local houses = tableAt(db, "houses", "the saved prices")
  for key, h in pairs(houses) do
    if type(key) ~= "string" or not isTable(h) then
      houses[key] = nil
      noteError("saved data", ("auction house %s was unreadable and was dropped"):format(tostring(key)))
      bump("resets")
    else
      guard("load: " .. key, checkHouse, key, h)
    end
  end
  guard("load: scans", checkScans)
  if db.realms ~= nil and not isTable(db.realms) then db.realms = nil end
  if db.tip ~= nil and not isTable(db.tip) then db.tip = nil; noteError("saved data", "tooltip settings were unreadable and were reset") end
  if db.dropped ~= nil then
    if isTable(db.dropped) then
      for i = #db.dropped, 1, -1 do if type(db.dropped[i]) ~= "number" then table.remove(db.dropped, i) end end
    else
      db.dropped = nil
    end
  end
  if db.counters ~= nil and not isTable(db.counters) then db.counters = nil end
end
ns.checkSaved = function() return checkSaved() end

-- Steps from one layout of the saved data to the next, by the number they lead to. Each runs once (db.version says
-- how far a file got); a step that fails is noted and tried again at the next load, and the steps after it wait.
local MIGRATIONS = {
  -- 4 (v0.48): scan rows gain the scan's market value as their last field (",name,value"); older rows read as
  -- before, without one. Nothing to convert.
  [4] = function() end,
  -- 3 (v0.47): the error ledger and the counters start; and the one-off repair of v0.10.0-v0.12.0's prices (once
  -- db.fixedLiveUnit2, which every file of v0.13.0 and later already has).
  [3] = function()
    if db.fixedLiveUnit2 then return end
    for _, h in pairs(db.houses) do
      -- v0.10.0-v0.12.0 divided an item's live price by how many were up (39s with 19 up became 2s 5c) and saved that
      -- as the item's price and day low. Dropped: search-saved prices and day lows since then for items that don't
      -- stack (those are never commodities, so they're the ones affected); the next update puts the real ones back.
      for id, v in pairs(h.items) do
        if type(v) == "table" and v[3] == nil and (v[4] or 0) >= FIX_FROM * 86400 and (maxStackOf(id) or 1) == 1 then h.items[id] = nil end
      end
      for id, d in pairs(h.days) do
        if (maxStackOf(id) or 1) == 1 then   -- not known yet counts too: better a lost day than a wrong low
          for day in pairs(d) do if day >= FIX_FROM then d[day] = nil end end
          if next(d) == nil then h.days[id] = nil end
        end
      end
    end
    -- the prices you posted at in those versions were the wrong suggestion too: forget them for items that don't stack
    if type(db.sell) == "table" and type(db.sell.memory) == "table" then
      for key, m in pairs(db.sell.memory) do
        local id = tonumber(tostring(key):match("^(%d+)"))
        if type(m) == "table" and (tonumber(m.at) or 0) >= FIX_MEMORY_FROM * 86400 and id and (maxStackOf(id) or 1) == 1 then db.sell.memory[key] = nil end
      end
    end
    db.fixedLiveUnit2 = true
  end,
}
ns.MIGRATIONS = MIGRATIONS

local function migrate()
  local from = tonumber(db.version) or 0
  if from > VERSION then
    -- saved by a newer version of the addon: kept as it is (the checks above made it safe to read)
    noteError("saved data", ("saved by a newer version (layout %d, this one reads %d)"):format(from, VERSION))
    db.version = VERSION
    return
  end
  for v = math.max(from, 2) + 1, VERSION do
    local step = MIGRATIONS[v]
    if step then
      local okStep, err = pcall(step)
      if not okStep then noteError("saved data: step " .. v, err); return end
    end
    db.version = v
  end
  db.version = VERSION
end

local function loadHouses()
  -- day lows older than 30 days go at every load too: with automatic updates off they would otherwise pile up from
  -- searches alone (they used to be cut only when a full scan finished)
  for key, h in pairs(db.houses) do
    guard("load: " .. key, pruneDays, h)
    -- an update that was running when the UI reloaded or the game closed ended without a word: log it once
    if h.tried and (not h.scanned or h.scanned < h.tried) and not h.why then
      h.why = "reload"
      h.log = h.log or {}
      table.insert(h.log, 1, { at = h.tried, how = "cut off by a reload or logout" })
      while #h.log > 20 do table.remove(h.log) end
    end
  end
end

function events.ADDON_LOADED(name)
  if name ~= ADDON then return end
  if type(EverlookAuctionsDB) ~= "table" then
    if EverlookAuctionsDB ~= nil then noteError("saved data", "the saved data was unreadable and was reset") end
    EverlookAuctionsDB = {}
  end
  db = EverlookAuctionsDB
  if type(db.errors) ~= "table" then db.errors = nil end
  -- errors from before the saved data was there
  for _, e in ipairs(early) do noteError(e[1], e[2]) end
  early = {}
  guard("load: check", checkSaved)
  guard("load: migrate", migrate)
  guard("load: houses", loadHouses)
  -- what the game gives us on this build, for EverlookDB.com's canary (Health.lua); a failing test never stops loading
  if ns.HealthCheck then guard("load: health", ns.HealthCheck, db, addonVersion()) end
  guard("load: realm", repairRealms)
  guard("load: tooltips", hookTooltips)
end

function events.AUCTION_HOUSE_SHOW() onShow() end

function events.AUCTION_HOUSE_CLOSED()
  if scan then
    if scan.reading then
      -- the list is here: the update finishes without the auction house (processList), at once if it is waiting
      scan.aborted = true
      if scan.wake then scan.wake() end
    else
      -- nothing answered yet. The server counts the request against its 15 minutes all the same (asking again
      -- sooner is ignored), so the wait stays; should the list still come on a later visit, it is taken.
      lateScan = scan
      scan = nil
      bump("closed")
      if house then
        local h = getHouse(house)
        h.why = "closed"
        logScan(h, "AH closed while waiting")
      end
    end
  end
  house = nil
  awaiting = 0
end

-- The list of a request that is no longer waited for (lateScan), arriving at the same house in time: taken up again.
local function resumeLate(mode)
  local l = lateScan
  -- (the full scan only: the old API's list event also answers every normal search)
  if scan or not l or mode ~= "replicate" or l.mode ~= mode or not house or l.house ~= house or time() - l.started > LATE_FOR then return false end
  lateScan = nil
  scan = l
  l.late, l.aborted, l.reading = true, nil, nil
  getHouse(house).why = nil
  return true
end

local function readModernCount()
  return C_AuctionHouse.GetNumReplicateItems()
end

function events.REPLICATE_ITEM_LIST_UPDATE()
  if not scan then resumeLate("replicate") end
  if not scan or scan.mode ~= "replicate" or scan.reading then return end
  scan.reading, scan.beat = true, GetTime()
  local total = numOnly(C_AuctionHouse.GetNumReplicateItems()) or 0
  processList(total, 0, readModern, readModernCount)   -- the replicate list counts from 0
end

function events.AUCTION_ITEM_LIST_UPDATE()
  if not scan then resumeLate("getall") end
  if not scan or scan.mode ~= "getall" or scan.reading then return end
  scan.reading, scan.beat = true, GetTime()
  local _, total = GetNumAuctionItems("list")
  processList(numOnly(total) or 0, 1, readClassic, function() return select(2, GetNumAuctionItems("list")) end)
end

function events.AUCTION_HOUSE_THROTTLED_MESSAGE_SENT() awaiting = awaiting + 1; sentAt = GetTime() end
local function answered() awaiting = math.max(0, awaiting - 1) end
events.AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED = answered
events.AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED = answered
function events.AUCTION_HOUSE_THROTTLED_SYSTEM_READY() awaiting = 0 end

function events.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED() captureBrowse() end
function events.AUCTION_HOUSE_BROWSE_RESULTS_ADDED() captureBrowse() end

local frame = CreateFrame("Frame")
for e in pairs(events) do pcall(frame.RegisterEvent, frame, e) end  -- some events exist only on one API
-- each event on its own guard: an error in one is noted (the error ledger) and never stops the next
frame:SetScript("OnEvent", function(_, e, ...)
  local fn = events[e]
  if fn then guard(e, fn, ...) end
end)

local showStatus   -- /eah status (below)

-- /eah debug: what is shown where, for bug reports about tabs and panels ("I click Selling and nothing changes"),
-- and the technical side of price updates: the auction API, each house's update log, the scans kept.
function ns.debugReport()
  local ah = _G.AuctionHouseFrame
  say(("debug: version %s; auction API: %s; frame: %s"):format(addonVersion(), apiKind() or "none found",
    _G.AuctionHouseFrame and "AuctionHouseFrame (modern)" or _G.AuctionFrame and "AuctionFrame (classic)" or "not loaded yet"))
  for key, h in pairs(db.houses) do
    print(("  %s: %s items priced, %s"):format(key, num(ns.countItems(h)), h.scanned and ("last full scan " .. ago(h.scanned)) or "no full scan yet"))
    if h.enchanted then print(("    enchanted gear at the last full scan: %s"):format(num(h.enchanted))) end
    for i, e in ipairs(h.log or {}) do
      if i > 8 then break end
      print(("    %s: %s%s"):format(ago(e.at), e.how, e.secs and (" after " .. e.secs .. " s") or ""))
    end
  end
  local packed = 0
  for _, sc in ipairs(db.scans) do if not sc.rows then packed = packed + 1 end end
  print(("  full scans kept for EverlookDB.com: %d (%d packed); the last %d days, up to %d"):format(#db.scans, packed,
    KEEP_DAYS, MAX_SCANS))
  local n, oldest = unsavedInfo()
  if n > 0 then
    print(("  %d %s from this session not on disk yet (oldest %d min)"):format(n, n == 1 and "scan" or "scans",
      math.floor((GetServerTime() - oldest) / 60)))
  end
  print(("  test mode (/eah test, reload after every full scan): %s"):format(db.reloadAfterScan and "on" or "off"))
  local c = type(db.counters) == "table" and db.counters or {}
  local names = {}
  for k in pairs(c) do names[#names + 1] = k end
  table.sort(names)
  local parts = {}
  for _, k in ipairs(names) do parts[#parts + 1] = k .. " " .. tostring(c[k]) end
  print("  full scan counters: " .. (#parts > 0 and table.concat(parts, ", ") or "none yet"))
  local errs = recentErrors()
  print(("  caught problems, last %d days: %d"):format(ERR_DAYS, #errs))
  for i = 1, math.min(10, #errs) do
    local e = errs[i]
    print(("    %s: %s (%dx, %s)"):format(plain(e.where), plain(e.msg), tonumber(e.n) or 1, ago(e.last)))
  end
  print(("  AuctionHouseFrame %s, mode %s, tab %s"):format(ah and (ah:IsShown() and "shown" or "hidden") or "missing",
    tostring(ah and ah.GetDisplayMode and select(2, pcall(ah.GetDisplayMode, ah))), tostring(ah and ah.selectedTab)))
  for _, name in ipairs({ "EverlookAuctionsBar", "EverlookAuctionsSelling", "EverlookAuctionsShopping", "EverlookAuctionsQueryResults",
      "EverlookAuctionsSellingTab", "EverlookAuctionsShoppingTab", "EverlookAuctionsCrafting", "EverlookAuctionsRecipeList" }) do
    local f = _G[name]
    if not f then
      print(("  %s: not made"):format(name))
    else
      local w, h = f:GetSize()
      print(("  %s: %s (visible %s), %dx%d, strata %s level %d, alpha %.2f, parent %s"):format(name,
        f:IsShown() and "shown" or "hidden", tostring(f:IsVisible()), w or 0, h or 0, f:GetFrameStrata(),
        f:GetFrameLevel(), f:GetEffectiveAlpha(), tostring(f:GetParent() and f:GetParent():GetName())))
    end
  end
  if ns.ahq then for _, line in ipairs(ns.ahq.debugLines()) do print("  " .. line) end end
  if ns.craftDebug and ns.craftDebug() then
    print(("  crafting box: %d px right of the profession window (clear of its tab buttons)"):format(ns.craftDebug()))
  end
  for i, t in ipairs(ah and ah.Tabs or {}) do
    print(("  Blizzard tab %d: %s, id %s"):format(i, plain(t:GetText()), tostring(t:GetID())))
  end
  -- labels on screen that don't fit their button or tag
  local cut = ns.UI and ns.UI.cutOff and ns.UI.cutOff() or {}
  print(#cut == 0 and "  no cut-off labels on screen" or ("  %d cut-off labels on screen:"):format(#cut))
  for i = 1, math.min(15, #cut) do print("    " .. cut[i]) end
end

-- /eah test: reload after every full scan, so it is saved at once
function ns.toggleTestMode()
  db.reloadAfterScan = not db.reloadAfterScan
  say(db.reloadAfterScan and "test mode on: the UI reloads after the next full scan, so it is saved at once. /eah test again turns it off."
    or "test mode off.")
end
ns.testMode = function() return db.reloadAfterScan and true or false end

-- /eah: the shared EverlookDB command pattern (EverlookUI, set up in Options.lua): help, get/set, search, status,
-- version and suggestions; the commands below are registered there. Without the options (they failed to build) the
-- old handling below still answers.
SLASH_EVERLOOKAUCTIONS1 = "/eah"
SlashCmdList.EVERLOOKAUCTIONS = function(msg)
  msg = (msg or ""):lower():match("^%s*(.-)%s*$")
  if ns.app then ns.app:HandleSlash(msg) return end
  if ns.slash and ns.slash(msg) then return end
  if msg == "scan" then startScan(); return end
  if msg == "bought" or msg == "purchases" then if ns.purchases then ns.purchases.toggle() end return end
  if msg == "debug" then ns.debugReport() return end
  if msg == "tipdebug" then tipDebug = true; print("|cff4fc3f7EverlookDB Auctions|r: hover an item; its tooltip prints what the vendor line saw.") return end
  if msg == "test" then ns.toggleTestMode() return end
  if msg == "auto off" or msg == "auto on" or msg == "auto ask" then
    db.auto = msg ~= "auto off"
    db.autoAsk = msg == "auto ask"
    if ns.optionsRefresh then ns.optionsRefresh() end   -- the options window shows the change if it is open
    say(msg == "auto ask" and "when your prices are old, the price bar asks before updating them."
      or db.auto and "prices update by themselves (when you open the auction house, then every 30 minutes while it is open)."
      or "automatic price updates are off. Press Update prices or type /eah scan when you want one.")
    return
  end
  if msg == "auto" then
    say(("price updates: %s. Set them with /eah auto ask, /eah auto on or /eah auto off."):format(ns.autoMode()))
    return
  end
  if msg == "" then
    -- bare /eah: the options (Options.lua says so itself, or why they didn't open)
    if not (ns.slash and ns.slash("options")) then say("the options aren't loaded. /eah help lists the commands.") end
    return
  end
  if msg == "status" then
    say("version " .. addonVersion())
    showStatus()
    return
  end
  if msg == "help" or msg == "?" or msg == "commands" then
    say("commands")
    print("  /eah  open the options")
    print("  /eah status  which auction houses have prices, and how old")
    print("  /eah scan  update prices now (auction house open)")
    if ns.help then ns.help() end
    print(("  /eah auto ask, on or off  ask before updating old prices, update without asking, or never (now %s)"):format(ns.autoMode()))
    return
  end
  say(("unknown command \"%s\". /eah help lists the commands, for example /eah scan or /eah undercut 1s."):format(plain(msg)))
end

-- /eah status, for players: one line per auction house with prices ("Alliance: 8,123 prices, updated 12 min ago"),
-- then the scans waiting to be saved for upload. The version comes first (EverlookUI prints it; the old path below
-- says it itself). The technical lines are in /eah debug.
local function houseName(key)
  local realm, side = key:match("^(.*)%-(%a+)$")
  if not realm then return key end
  return realm == realmName() and side or (side .. " (" .. realm .. ")")
end

function ns.statusLines()
  local out = {}
  local keys = {}
  for key in pairs(db.houses) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b) return houseName(a) < houseName(b) end)
  for _, key in ipairs(keys) do
    local h = db.houses[key]
    out[#out + 1] = ("%s: %s prices, %s"):format(houseName(key), num(ns.countItems(h)),
      h.scanned and ("updated " .. ago(h.scanned)) or "no full update yet")
  end
  local shared = ns.shared and ns.shared.statusLines() or {}
  for _, l in ipairs(shared) do out[#out + 1] = l end
  if #keys == 0 and #shared == 0 then out[#out + 1] = "No prices yet: open the auction house and let it update prices, or just search." end
  local n = unsavedInfo()
  if n > 0 then
    out[#out + 1] = ("%d %s waiting to upload: saved for EverlookDB.com when you log out or reload"):format(n,
      n == 1 and "scan" or "scans")
  end
  if ns.droppedText then
    local dropped = ns.droppedText()
    if dropped then out[#out + 1] = dropped end
  end
  -- problems the addon caught and got past (the error ledger): how many, and the newest; /eah debug lists them all
  local errs = recentErrors()
  if #errs > 0 then
    local e = errs[1]
    out[#out + 1] = ("%d %s caught in the last %d days, the addon kept going (newest: %s, %s). /eah debug lists them."):format(
      #errs, #errs == 1 and "problem" or "problems", ERR_DAYS, plain(e.where), ago(e.last))
  end
  if realmUnfixed > 0 then
    out[#out + 1] = ("%d %s saved without the realm it is from, so EverlookDB.com can't take %s yet. %s put right when"
      .. " you log in on that realm, unless this account has played on other realms too: then it can't be told which.")
      :format(realmUnfixed, realmUnfixed == 1 and "scan was" or "scans were", realmUnfixed == 1 and "it" or "them",
        realmUnfixed == 1 and "It is" or "They are")
  end
  if ns.ledger and ns.ledger.statusLines then
    local okL, lines = pcall(ns.ledger.statusLines)
    if okL and type(lines) == "table" then for _, l in ipairs(lines) do out[#out + 1] = l end end
  end
  return out
end

function showStatus()
  for _, line in ipairs(ns.statusLines()) do print("  " .. line) end
end
ns.showStatus = function() showStatus() end

-- The full scan, for Advanced search's Below vendor: how old the last one is, whether one can start now (else in how
-- many seconds), and starting one.
ns.scanAge = function()
  local h = house and db.houses[house]
  return h and h.scanned and (time() - h.scanned) or nil
end
ns.scanWaitLeft = function() return house and math.max(0, scanWait(getHouse(house))) or nil end
ns.scanning = function() return scan ~= nil end
-- How far the running full scan is (0 to 0.99, as the price bar shows it), nil when none runs (the Upgrades tab).
ns.scanProgress = function()
  if not scan then return nil end
  if not scan.reading or not scan.total or scan.total <= 0 then return 0 end
  return math.min(0.99, (scan.done or 0) / scan.total)
end
ns.startScan = function() asking = false; startScan() end
-- "ask" (default), "on" or "off"
function ns.autoMode()
  if db.auto == false then return "off" end
  return db.autoAsk == false and "on" or "ask"
end

-- Shared with Sell.lua, Search.lua and Skin.lua
ns.db = function() return db end
ns.house = function() return house end
ns.money, ns.num, ns.ago, ns.say, ns.variantOf, ns.ahFrame, ns.ok = money, num, ago, say, variantOf, ahFrame, ok
ns.plain = plain
ns.realmName = realmName   -- the realm's name, or nil while nothing says it
ns.realmInfo = readRealm    -- name, ID, normalized name (each nil while unknown)

-- Which saved auction house to read: the one given ("Alliance", "Horde" or "Neutral" on this realm), else the one
-- that is open, else the player's own faction's.
local function keyFor(side)
  if side then return realmKey() .. "-" .. side end
  return house or factionKey()
end
-- the open auction house, else your faction's (what tooltips use), for searches away from the auction house
ns.houseOrFaction = function() return keyFor() end
-- A house's saved data (prices, daily lows, counts): the open one, else your faction's; nil before its first price.
ns.houseData = function(side) return db and db.houses[keyFor(side)] end

-- The Price Feed (SharedPrices.lua): other players' newest scan, from the EverlookDB App. It is never written into
-- db; each lookup below takes whichever is newer, our own or the shared one, per item and per item version.

-- A scan row's market value (its 14th and last field, layout 4), or nil: rows saved before (12 fields, 13 with a
-- suffix name) have none. Takes the row text.
local function rowValue(text)
  if type(text) ~= "string" then return nil end
  local n = select(2, text:gsub(",", ","))
  if n < 13 then return nil end
  return price(tonumber(text:match(",(%d*)$")))
end
ns.rowValue = rowValue

-- The newest full scan's row for "id:suffix": { low, p10, med, qty, n, mv, at } (at is server time; mv the scan's
-- market value, nil in rows from before v0.48), or nil. A row from the shared scan has shared = true.
function ns.scanRowFor(key, side)
  if not db then return nil end
  local hk = keyFor(side)
  local realm, want = hk:match("^(.*)%-(%a+)$")
  local mine, mineAt
  for k = #db.scans, 1, -1 do
    local sc = db.scans[k]
    if sc.realm == realm and sc.side == want then
      mineAt = sc.at or 0
      local rows = ns.scanRows(sc)
      local row = rows and rows[key]
      if row then
        local f = { strsplit(",", row) }
        mine = { low = price(tonumber(f[1])), p10 = price(tonumber(f[2])), med = price(tonumber(f[3])), qty = tonumber(f[4]),
          n = tonumber(f[5]), mv = rowValue(row), at = sc.at }
      end
      break
    end
  end
  local sh = ns.shared and ns.shared.house(hk)
  if sh and (not mineAt or sh.at > mineAt) then
    -- the newer full scan is the shared one: what it doesn't list wasn't up
    return ns.shared.row(hk, key) or nil
  end
  return mine
end

-- Lowest price per day for an item over the last 30 days, ours and the shared scans' together (the lower of the
-- two each day): { [day number] = copper } or nil.
function ns.historyDays(id, side)
  local hk = keyFor(side)
  local h = db and db.houses[hk]
  local mine = h and h.days[id]
  local theirs = ns.shared and ns.shared.days(hk, id)
  if not theirs then return mine end
  local oldest = today() - HISTORY_DAYS
  local out = {}
  for day, p in pairs(theirs) do if day >= oldest and price(p) then out[day] = p end end
  for day, p in pairs(mine or {}) do if price(p) and (not out[day] or p < out[day]) then out[day] = p end end
  return next(out) and out or mine
end

-- The usual price per day for an item over the last 30 days: the day's market value (h.mkt, from full scans: a bait
-- listing doesn't set it) where there is one, else the day low (ns.historyDays). { [day number] = copper } or nil.
-- The 30-day median comes from this; the 30-day low stays the real low.
function ns.marketDays(id, side)
  local hk = keyFor(side)
  local lows = ns.historyDays(id, side)
  local h = db and db.houses[hk]
  local mkt = h and mktOf(h)
  local m = mkt and mkt[id]
  -- the Price Feed's, once EverlookDB.com sends them: for the days we have none of our own
  local theirs = ns.shared and ns.shared.mktDays and ns.shared.mktDays(hk, id)
  if type(m) ~= "table" and not theirs then return lows end
  local oldest = today() - HISTORY_DAYS
  local out = {}
  for day, p in pairs(lows or {}) do if day >= oldest then out[day] = p end end
  for day, p in pairs(theirs or {}) do if day >= oldest and price(p) then out[day] = p end end
  for day, p in pairs(type(m) == "table" and m or {}) do if day >= oldest and price(p) then out[day] = p end end
  return next(out) and out or lows
end

-- The days' market values of an item (last 30 days, full scans only, no day lows): ours, and the Price Feed's for the
-- days we have none of. { [day number] = copper } or nil.
function ns.valueDays(id, side)
  local hk = keyFor(side)
  local h = db and db.houses[hk]
  local mkt = h and mktOf(h)
  local m = mkt and mkt[id]
  local theirs = ns.shared and ns.shared.mktDays and ns.shared.mktDays(hk, id)
  if not theirs then return type(m) == "table" and next(m) and m or nil end
  local oldest = today() - HISTORY_DAYS
  local out = {}
  for day, p in pairs(theirs) do if day >= oldest and price(p) then out[day] = p end end
  for day, p in pairs(type(m) == "table" and m or {}) do if price(p) then out[day] = p end end
  return next(out) and out or nil
end

-- The market value of an item: the days' market values (ns.valueDays) of the last MV_DAYS days, averaged with the
-- newer days counting more (today 14, yesterday 13, ... two weeks ago 1), so one odd day moves it only a little.
-- Without any: the newest scan's market value of it, else that scan's median. `what` is an item ID or "id:suffix":
-- a random-stat version ("of the Bear", suffix not 0) takes its own value from the newest scan first, as its
-- versions sell for very different prices. Returns copper and how many days it rests on (0: the newest scan alone),
-- or nil.
local MV_DAYS = 14
ns.MV_DAYS = MV_DAYS
function ns.marketValue(what, side)
  if not db then return nil end
  local id, suffix
  if type(what) == "number" then
    id, suffix = what, 0
  else
    id, suffix = tostring(what or ""):match("^(%d+):?(%-?%d*)$")
    id, suffix = tonumber(id), tonumber(suffix) or 0
  end
  if not id then return nil end
  if suffix ~= 0 then
    local row = ns.scanRowFor(id .. ":" .. suffix, side)
    local p = row and (row.mv or row.med)
    if p then return p, 0 end
  end
  local days = ns.valueDays(id, side)
  local now = today()
  local sum, weights, n = 0, 0, 0
  for day, p in pairs(days or {}) do
    local age = now - day
    if age >= 0 and age < MV_DAYS and price(p) then
      local w = MV_DAYS - age
      sum, weights, n = sum + p * w, weights + w, n + 1
    end
  end
  if weights > 0 then return math.floor(sum / weights + 0.5), n end
  local row = ns.scanRowFor(id .. ":0", side)
  local p = row and (row.mv or row.med)
  if p then return p, 0 end
  return nil
end

-- Lowest price per day for an item (last 30 days), oldest first: { { day, price }, ... }.
function ns.historyFor(id, side)
  local out = {}
  local d = db and ns.historyDays(id, side)
  if d then for day, p in pairs(d) do out[#out + 1] = { day, p } end end
  table.sort(out, function(a, b) return a[1] < b[1] end)
  return out
end

-- The price for an item: { lowest unit buyout, quantity, auctions, time } or nil: our own saved one, or the shared
-- scan's (with shared = true) when that is newer. Callers only read it.
function ns.itemFor(id, side)
  local hk = keyFor(side)
  local h = db and db.houses[hk]
  local mine = h and h.items[id]
  local theirs = ns.shared and ns.shared.item(hk, id)
  if theirs and (not mine or theirs[4] > (mine[4] or 0)) then return theirs end
  return mine
end

-- The enchants seen on an item version ("id:suffix") at the last full scan of the house: { { id, name, low, n } },
-- cheapest first, or nil. Only this player's own scans know them.
function ns.enchantsFor(key, side)
  local h = db and db.houses[keyFor(side)]
  local text = h and h.ench and h.ench[key]
  if not text then return nil end
  local out = {}
  for e, low, n in text:gmatch("(%d+):(%d*):(%d+)") do
    e = tonumber(e)
    out[#out + 1] = { id = e, name = ns.enchantName(e), low = tonumber(low), n = tonumber(n) }
  end
  table.sort(out, function(a, b) return (a.low or math.huge) < (b.low or math.huge) end)
  return #out > 0 and out or nil
end

-- How old a house's prices are and whose they are: the newer of our last full scan and the shared scan (local
-- time), and true when it is the shared one. nil when there is neither.
function ns.pricesAt(side)
  local hk = keyFor(side)
  local h = db and db.houses[hk]
  local mine = h and h.scanned
  local sh = ns.shared and ns.shared.house(hk)
  local theirs = sh and ns.shared.localAt(sh)
  if theirs and (not mine or theirs > mine) then return theirs, true end
  return mine, false
end

-- A disenchant material's price, { lowest saved price, time }: a lesser essence is worth no more than a third of its
-- greater one (three combine into one), and a third of it when only the greater has a price (setting "deessencecap").
function ns.deMatPrice(id, side)
  local it = ns.itemFor(id, side)
  local each, at = it and price(it[1]), it and it[4]
  local greater = ns.DE_LESSER and ns.DE_LESSER[id]
  local de = db and db.de
  if greater and not (de and de.essenceCap == false) then
    local g = ns.itemFor(greater, side)
    local gp = g and price(g[1])
    if gp and gp >= 3 and (not each or each * 3 > gp) then return math.floor(gp / 3), g[4] end
  end
  return each, each and at or nil
end

-- What an item disenchants into, priced: every material { itemID, chance %, min, max, average count, price or nil,
-- worth or nil (chance x average count x price) }, most likely first; the value in copper (the sum of the worths; nil
-- while a material that counts has no price: any material of an estimate, else one of 5% or more), the age in
-- seconds of the oldest material price, where the chances are from ("item": players' disenchants of this item,
-- "kind": of items like it, "measured": measured in vanilla, "estimate": classic-db, "rough": a rough estimate for
-- WoW Forever's new rare brackets) and how many disenchants they are from (nil for a bracket's). The chances are
-- players' disenchants when there are enough of them (DisenchantOdds.lua, from the Price Feed), else Disenchant.lua's.
-- nil when the item can't be disenchanted; nil, nil, nil, "unmeasured" when nobody has measured what it gives.
function ns.deMaterials(id, side)
  local mats, source, n
  if ns.deOdds then mats, source, n = ns.deOdds(id) end
  if not mats and ns.deFallback then
    mats, source, n = ns.deFallback(id)
    if source == "unmeasured" then return nil, nil, nil, source end
  end
  if not mats then return nil end
  local value, oldest, out, missing = 0, 0, {}, false
  for _, m in ipairs(mats) do
    local avg = ns.deAvg and ns.deAvg(m) or (m[3] + m[4]) / 2
    local price, at = ns.deMatPrice(m[1], side)
    local worth
    if price then
      worth = m[2] / 100 * avg * price
      value = value + worth
      oldest = math.max(oldest, time() - (at or 0))
    elseif source == "estimate" or source == "rough" or m[2] >= 5 then
      missing = true
    end
    out[#out + 1] = { m[1], m[2], m[3], m[4], avg, price, worth }
  end
  if #out == 0 then return nil end
  return out, (not missing and value > 0) and math.floor(value + 0.5) or nil, oldest, source, n
end

-- What disenchanting an item is worth (see ns.deMaterials): the value in copper, the age in seconds of the oldest
-- material price, the priced materials { { itemID, chance %, min, max, price, average count }, ... }, where the
-- chances are from and how many disenchants they are from; nil when the item can't be disenchanted or a material that
-- counts has no price yet. An item that can be disenchanted but that nobody has measured gives nil, nil, nil,
-- "unmeasured".
function ns.disenchantValue(id, side)
  local mats, value, oldest, source, n = ns.deMaterials(id, side)
  if source == "unmeasured" then return nil, nil, nil, source end
  if not value then return nil end
  local out = {}
  for _, m in ipairs(mats) do
    if m[6] then out[#out + 1] = { m[1], m[2], m[3], m[4], m[6], m[5] } end
  end
  return value, oldest, out, source, n
end

-- What selling an item pays at best: the vendor's price, or the lowest auction after the house's cut (5%, 15% at the
-- neutral houses; not for an item that can't be auctioned, bound = true); nil when neither is known.
-- Returns the copper and where: "ah" or "vendor". On the AH: the lowest listing, or its usual price (market value
-- over 3 days or more) when that is lower, since one hopeful listing isn't what it sells for; after the cut.
function ns.bestSale(id, bound)
  local info = { pcall(C_Item.GetItemInfo, id) }
  local sell = ok(info[1] and info[12])
  local best = type(sell) == "number" and sell > 0 and sell or nil
  local how = best and "vendor" or nil
  if not bound then
    local it = ns.itemFor(id)
    local ah = it and it[1]
    if type(ah) == "number" and ah > 0 then
      local okV, mv, days = pcall(ns.marketValue, id)
      if okV and type(mv) == "number" and mv > 0 and (tonumber(days) or 0) >= 3 and mv < ah then ah = mv end
      local cut = tostring(ns.houseOrFaction and ns.houseOrFaction() or ""):match("%-Neutral$") and 15 or 5
      local net = math.floor(ah * (1 - cut / 100))
      if not best or net > best then best, how = net, "ah" end
    end
  end
  return best, how
end

-- The same three for the open auction house only (nil while it is closed).
function ns.latestRow(key) return house and ns.scanRowFor(key) end
function ns.history(id) return house and ns.historyFor(id) or {} end
function ns.houseItem(id) return house and ns.itemFor(id) end
-- What the auction house keeps of a sale: 5%, or 15% at the neutral houses (Booty Bay, Gadgetzan, Everlook).
function ns.ahCut() return houseSide == "Neutral" and 0.15 or 0.05 end
ns.today = today
