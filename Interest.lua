-- EverlookDB Auctions: High interest. Up to 100 items you follow closely, each with every price point the addon can
-- place in time, drawn as a chart you can see by the hour, day, week, month, quarter or year (InterestPage.lua).
--   Points     every observation of a followed item is kept, with where it came from:
--                L  your search of the item (Quick sell, Buy, Crafting check, Check next): every price step
--                S  your full scan: every price step
--                B  Refresh all (one request for the whole list): the lowest price and how many are up
--                F  the Price Feed (other players' newest scan, from everlookdb.com): its time, to the second
--                D  a day's lowest price (your scans and the Price Feed's, 30 days): the day only, drawn at noon
--                P  everlookdb.com's hourly history of players' scans of your auction house, Z its hourly Blizzard
--                   data (35 days, through the EverlookDB App's Interest.lua): a point at each scan's second
--              Two sources at the same moment both stay. Nothing is merged away or dropped.
--   Saved      the list in EverlookAuctionsDB.interest; the points in EverlookAuctionsHistoryDB, the saved file of the
--              small EverlookDBAuctions_History addon (loaded when needed), so the main saved file doesn't grow. One
--              line per point, one text per item per month. Without that addon the points live until /reload.
--   Clicks     no clicks: full scans, the searches you already do and the Price Feed add points by themselves.
--              One click: Refresh all asks for the whole list at once. One click per item: Check next looks one
--              item up in full, the one that changed or waited longest first. Nothing searches without a click.
local ADDON, ns = ...

local I = {}
ns.interest = I

I.MAX = 100
I.LADDER = 5                 -- price steps kept per point (the cheapest ones)
I.HISTORY = "EverlookDBAuctions_History"
I.SOURCES = {
  L = "your search", S = "your full scan", B = "Refresh all", F = "Price Feed", D = "day low",
  P = "site: players' scans", Z = "site: Blizzard hourly",
}
I.RANK = { L = 6, S = 5, B = 4, F = 3, P = 3, Z = 2, D = 1 }   -- the drawn line takes the strongest source at one moment
I.VIEWS = {
  { id = "hour", label = "Hour", span = 90 * 60, bucket = 0 },
  { id = "day", label = "Day", span = 86400, bucket = 15 * 60 },
  { id = "week", label = "Week", span = 7 * 86400, bucket = 2 * 3600 },
  { id = "month", label = "Month", span = 30 * 86400, bucket = 6 * 3600 },
  { id = "quarter", label = "Quarter", span = 91 * 86400, bucket = 86400 },
  { id = "year", label = "Year", span = 365 * 86400, bucket = 7 * 86400 },
}

local function db() return ns.db and ns.db() or nil end
local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  local okCall, a, b, c = pcall(fn, ...)
  if okCall then return a, b, c end
end
local function okv(v) if ns.ok then return ns.ok(v) end return v end
local function now() return (GetServerTime and GetServerTime()) or time() end
local function money(c) return ns.money and ns.money(c) or tostring(c) end
local function say(msg) if ns.say then ns.say(msg) else print(msg) end end
local function num(v) return type(v) == "number" and v == v and v < math.huge and v or nil end

---------------------------------------------------------------------------------------------------------------------
-- The list

function I.store()
  local d = db()
  if not d then return nil end
  if type(d.interest) ~= "table" then d.interest = {} end
  return d.interest
end

function I.has(id)
  local s = I.store()
  return id and s and s[id] ~= nil or false
end

function I.count()
  local n = 0
  for _ in pairs(I.store() or {}) do n = n + 1 end
  return n
end

local function nameOf(id)
  local c = ns.itemInfo and ns.itemInfo(id)
  if c and c[1] then return c[1] end
  if C_Item and C_Item.GetItemNameByID then return try(C_Item.GetItemNameByID, id) end
end

-- Adds an item: true, or false and why ("full", "have").
function I.add(id, name)
  local s = I.store()
  if not (s and id) then return false, "none" end
  if s[id] then return false, "have" end
  if I.count() >= I.MAX then return false, "full" end
  s[id] = { name = name or nameOf(id), at = now() }
  I.changed()
  return true
end

function I.remove(id)
  local s = I.store()
  if not (s and id and s[id]) then return false end
  s[id] = nil
  I.changed()
  return true
end

function I.toggle(id, name)
  if I.has(id) then I.remove(id); return false end
  local okA, why = I.add(id, name)
  if not okA and why == "full" then say(("High interest holds %d items. Remove one first."):format(I.MAX)) end
  return okA
end

-- The list: { { id, name, at } }, by name.
function I.list()
  local out = {}
  for id, e in pairs(I.store() or {}) do
    out[#out + 1] = { id = id, name = (type(e) == "table" and e.name) or nameOf(id) or ("item " .. id), at = type(e) == "table" and e.at or 0 }
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

I.listeners = {}
function I.changed()
  for _, fn in ipairs(I.listeners) do pcall(fn) end
end

---------------------------------------------------------------------------------------------------------------------
-- Points: one line each, "t,src,low,qty,n,p10,med,mv,ladder" (ladder "price:units;..."). A point with the same numbers
-- as the one before it from the same source is "t,src,=": the moment is kept, the numbers aren't written twice.

local FIELDS = { "low", "qty", "n", "p10", "med", "mv" }

function I.encode(p)
  local parts = { tostring(math.floor(p.t)), p.src }
  for _, k in ipairs(FIELDS) do
    local v = num(p[k])
    parts[#parts + 1] = v and tostring(math.floor(v + 0.5)) or ""
  end
  local lad = {}
  for _, step in ipairs(p.ladder or {}) do lad[#lad + 1] = math.floor(step[1]) .. ":" .. math.floor(step[2]) end
  parts[#parts + 1] = table.concat(lad, ";")
  return table.concat(parts, ",")
end

-- The numbers of a line, without its time and source: the key for "same as before".
local function body(line) return line:match("^[^,]*,[^,]*,(.*)$") end

function I.decode(line, prev)
  local t, src, rest = line:match("^(%d+),(%a),(.*)$")
  if not t then return nil end
  local p = { t = tonumber(t), src = src }
  if rest == "=" then
    if not prev then return nil end
    for _, k in ipairs(FIELDS) do p[k] = prev[k] end
    p.ladder, p.same = prev.ladder, true
    return p
  end
  local f, i = {}, 0
  for v in (rest .. ","):gmatch("([^,]*),") do i = i + 1; f[i] = v end
  for k, name in ipairs(FIELDS) do p[name] = tonumber(f[k] or "") end
  local lad = {}
  for pr, u in (f[7] or ""):gmatch("(%d+):(%d+)") do lad[#lad + 1] = { tonumber(pr), tonumber(u) } end
  p.ladder = lad
  return p
end

-- The history file (EverlookDBAuctions_History's saved data), loaded on first use. Without it: a table for this
-- session only.
local session
function I.hist()
  if type(_G.EverlookAuctionsHistoryDB) ~= "table" and not I.triedLoad then
    I.triedLoad = true
    local load = (C_AddOns and C_AddOns.LoadAddOn) or rawget(_G, "LoadAddOn")
    if load then pcall(load, I.HISTORY) end
  end
  local h = _G.EverlookAuctionsHistoryDB
  if type(h) == "table" then
    if type(h.houses) ~= "table" then h.houses = {} end
    h.v = h.v or 1
    I.saved = true
    -- points kept before the file was there (this session) move into it
    if session then
      for hk, items in pairs(session.houses) do
        h.houses[hk] = h.houses[hk] or {}
        for id, ms in pairs(items) do
          local it = h.houses[hk][id] or {}
          h.houses[hk][id] = it
          for m, text in pairs(ms) do it[m] = (type(it[m]) == "string" and it[m] ~= "") and (it[m] .. "\n" .. text) or text end
        end
      end
      session = nil
    end
    return h
  end
  I.saved = false
  session = session or { v = 1, houses = {} }
  return session
end

local function houseKey() return ns.houseOrFaction and ns.houseOrFaction() or "?" end
local function monthOf(t) return tonumber(date("!%Y%m", t)) end

-- An item's months in a house: { [YYYYMM] = text }.
local function months(hk, id, make)
  local h = I.hist()
  local hs = h.houses[hk]
  if not hs then
    if not make then return nil end
    hs = {}
    h.houses[hk] = hs
  end
  local it = hs[id]
  if not it and make then it = {}; hs[id] = it end
  return it
end

-- The last line per item and source, so "same as before" needs no read of the month.
local lastOf = {}

-- Keeps one point. p = { t, src, low, qty, n, p10, med, mv, ladder }; only followed items, only real numbers.
function I.note(id, p, hk)
  if not (id and p and p.src and I.has(id)) then return false end
  if not num(p.low) and not num(p.qty) then return false end
  p.t = p.t or now()
  hk = hk or houseKey()
  local it = months(hk, id, true)
  local m = monthOf(p.t)
  local line = I.encode(p)
  local key = hk .. "|" .. id .. "|" .. p.src
  local prev = lastOf[key]
  if prev and body(prev) == body(line) then line = math.floor(p.t) .. "," .. p.src .. ",=" else lastOf[key] = line end
  local text = it[m]
  it[m] = (type(text) == "string" and text ~= "") and (text .. "\n" .. line) or line
  if I.onPoint then pcall(I.onPoint, id, p) end
  return true
end

-- Every kept point of an item between from and to (seconds), oldest first.
function I.kept(id, from, to, hk)
  local it = months(hk or houseKey(), id, false)
  local out = {}
  if not it then return out end
  local keys = {}
  for m in pairs(it) do
    if (not from or m >= monthOf(from)) and (not to or m <= monthOf(to)) then keys[#keys + 1] = m end
  end
  table.sort(keys)
  for _, m in ipairs(keys) do
    local prevBy = {}
    for line in tostring(it[m]):gmatch("[^\n]+") do
      local src = line:match("^%d+,(%a),")
      local p = I.decode(line, prevBy[src or ""])
      if p then
        if not p.same then prevBy[p.src] = p end
        if (not from or p.t >= from) and (not to or p.t <= to) then out[#out + 1] = p end
      end
    end
  end
  table.sort(out, function(a, b) return a.t < b.t end)
  return out
end

-- The site's hourly history of an item (Interest.lua, written by the EverlookDB App): a point at every scan, from the
-- row in effect at that hour. { { t, src = "P"|"Z", low, qty, n, p10, med } }, read once per item.
local siteCache = {}
function I.sitePoints(id, from, to, hk)
  local f = _G.EverlookDB_Interest
  hk = hk or houseKey()
  local h = type(f) == "table" and type(f.houses) == "table" and f.houses[hk]
  if type(h) ~= "table" or type(h.items) ~= "table" then return {} end
  local key = hk .. "|" .. id .. "|" .. tostring(f.updated)
  local all = siteCache[key]
  if not all then
    all = {}
    local e = h.items[id]
    for src, letter in pairs({ own = "P", api = "Z" }) do
      local text = type(e) == "table" and e[src]
      local scans = type(h.scans) == "table" and h.scans[src]
      if type(text) == "string" and type(scans) == "string" then
        local rows = {}
        for row in text:gmatch("[^;]+") do
          local hr, low, p10, med, qty, n = row:match("^(%-?%d+),(%d*),(%d*),(%d*),(%d*),(%d*)$")
          if hr then rows[#rows + 1] = { tonumber(hr), tonumber(low), tonumber(p10), tonumber(med), tonumber(qty), tonumber(n) } end
        end
        local k = 0
        for ts in scans:gmatch("%d+") do
          local t = tonumber(ts)
          local hour = math.floor(t / 3600)
          while rows[k + 1] and rows[k + 1][1] <= hour do k = k + 1 end
          local r = rows[k]
          if r then
            if (r[5] or 0) > 0 and r[2] then
              all[#all + 1] = { t = t, src = letter, low = r[2], p10 = r[3], med = r[4], qty = r[5], n = r[6] }
            else
              all[#all + 1] = { t = t, src = letter, qty = 0 }
            end
          end
        end
      end
    end
    table.sort(all, function(a, b) return a.t < b.t end)
    siteCache[key] = all
  end
  local out = {}
  for _, p in ipairs(all) do
    if (not from or p.t >= from) and (not to or p.t <= to) then out[#out + 1] = p end
  end
  return out
end

-- Every point to draw: the kept ones, the site's hourly ones, the Price Feed's newest (when newer than any kept one from it), and the day
-- lows of the last 30 days (yours and the Price Feed's), each at noon of its day.
function I.points(id, from, to)
  local out = I.kept(id, from, to)
  for _, p in ipairs(I.sitePoints(id, from, to)) do out[#out + 1] = p end
  local lastF
  for _, p in ipairs(out) do if p.src == "F" then lastF = p.t end end
  local it = ns.itemFor and ns.itemFor(id)
  if type(it) == "table" and it.shared ~= false and num(it[1]) and num(it[4]) and (not lastF or it[4] > lastF)
      and (not from or it[4] >= from) then
    -- the newest price we know of, when it is the Price Feed's (ns.itemFor marks it) or newer than every kept point
    local last = out[#out]
    if not last or it[4] > last.t then out[#out + 1] = { t = it[4], src = it.shared and "F" or "S", low = it[1], qty = it[2], n = it[3] } end
  end
  local days = ns.historyDays and ns.historyDays(id)
  if type(days) == "table" then
    for day, low in pairs(days) do
      local t = day * 86400 + 43200
      if num(low) and (not from or t >= from) and (not to or t <= to) then
        out[#out + 1] = { t = t, src = "D", low = low, dayOnly = true }
      end
    end
  end
  table.sort(out, function(a, b) return a.t < b.t end)
  return out
end

---------------------------------------------------------------------------------------------------------------------
-- What one search's rows say: the lowest price, how many are up, the cheapest price steps, the 10th percentile and
-- the middle price (by units). rows = { { unit = copper each, qty = n }, ... }.
function I.fromRows(rows)
  local by, prices, total = {}, {}, 0
  for _, r in ipairs(rows or {}) do
    local u, q = num(r.unit), num(r.qty) or 1
    if u and u > 0 and q > 0 then
      if not by[u] then by[u] = 0; prices[#prices + 1] = u end
      by[u] = by[u] + q
      total = total + q
    end
  end
  if #prices == 0 then return nil end
  table.sort(prices)
  local p = { low = prices[1], qty = total, ladder = {} }
  for i = 1, math.min(I.LADDER, #prices) do p.ladder[i] = { prices[i], by[prices[i]] } end
  local seen, p10at, medat = 0, total * 0.1, total * 0.5
  for _, u in ipairs(prices) do
    seen = seen + by[u]
    if not p.p10 and seen >= p10at then p.p10 = u end
    if not p.med and seen >= medat then p.med = u; break end
  end
  return p
end

-- A full scan's item (the scan's own table: low, quantity, auctions and every version's prices).
function I.fromScan(it)
  local rows = {}
  for _, v in ipairs(it.vs or {}) do
    for k = 1, #(v.units or {}) do rows[#rows + 1] = { unit = v.units[k], qty = v.counts and v.counts[k] or 1 } end
  end
  local p = I.fromRows(rows) or {}
  p.low = num(it[1]) or p.low
  p.qty = num(it[2]) or p.qty
  p.n = num(it[3])
  p.mv = num(it.mv)
  return p
end

-- A full scan finished: a point for each followed item in it (EverlookDBAuctions.lua calls this).
function I.noteScan(items, t)
  if not next(I.store() or {}) then return end
  t = t or now()
  for id in pairs(I.store()) do
    local it = items[id]
    if it then
      local p = I.fromScan(it)
      p.t, p.src = t, "S"
      I.note(id, p)
    end
  end
end

-- A search of one item came back (ns.noteLivePrice, wrapped below): a point with every price step.
function I.noteLive(id, rows, src)
  if not I.has(id) then return end
  local p = I.fromRows(rows)
  if not p then return end
  p.n = #rows
  p.t, p.src = now(), src or "L"
  I.note(id, p)
  I.checked(id)
end

---------------------------------------------------------------------------------------------------------------------
-- Candles: points in buckets of `size` seconds from `from`; size 0 is every point on its own.
-- Each: { t (start), o, h, l, c (the lowest price's open, high, low, close), qty (last), qmin, qmax, n, src = { L = 2 } }.
-- At one moment the strongest source's point is the one drawn; all of them count in src.
function I.buckets(points, from, to, size)
  local out, cur = {}, nil
  local function strongest(list, i)
    -- points at the same second: the strongest one
    local best = list[i]
    local j = i + 1
    while list[j] and list[j].t == best.t do
      if (I.RANK[list[j].src] or 0) > (I.RANK[best.src] or 0) then best = list[j] end
      j = j + 1
    end
    return best, j
  end
  local i = 1
  while i <= #points do
    local p, nexti = strongest(points, i)
    for k = i, nexti - 1 do
      local q = points[k]
      if cur and q ~= p then cur.src[q.src] = (cur.src[q.src] or 0) + 1 end
    end
    if p.t >= from and p.t <= to and num(p.low) then
      local start = size > 0 and (from + math.floor((p.t - from) / size) * size) or p.t
      if not cur or cur.t ~= start then
        cur = { t = start, o = p.low, h = p.low, l = p.low, c = p.low, n = 0, src = {}, points = {} }
        out[#out + 1] = cur
      end
      cur.h, cur.l, cur.c = math.max(cur.h, p.low), math.min(cur.l, p.low), p.low
      if num(p.qty) then
        cur.qty = p.qty
        cur.qmin = math.min(cur.qmin or p.qty, p.qty)
        cur.qmax = math.max(cur.qmax or p.qty, p.qty)
      end
      if num(p.mv) then cur.mv = p.mv end
      cur.n = cur.n + 1
      cur.src[p.src] = (cur.src[p.src] or 0) + 1
      cur.last = p
      for k = i, nexti - 1 do cur.points[#cur.points + 1] = points[k] end
    end
    i = nexti
  end
  return out
end

function I.view(id)
  for _, v in ipairs(I.VIEWS) do if v.id == id then return v end end
  return I.VIEWS[3]
end

---------------------------------------------------------------------------------------------------------------------
-- The verdict: one plain line for a decision, and a quieter second one.

local function ago(sec)
  sec = math.max(0, math.floor(sec or 0))
  if sec < 90 then return "just now" end
  if sec < 3600 then return math.floor(sec / 60 + 0.5) .. " min old" end
  if sec < 86400 then return math.floor(sec / 3600 + 0.5) .. " h old" end
  return math.floor(sec / 86400 + 0.5) .. " days old"
end
I.ago = ago

-- The newest real point (not a day low): its price, time and source.
function I.latest(points)
  for k = #points, 1, -1 do
    local p = points[k]
    if not p.dayOnly and num(p.low) then return p end
  end
  return nil
end

-- usual: the usual price (median of the daily lows); lows: the points' prices of the last week and month.
function I.verdict(p, usual, weekLow, monthLow, weekHigh, monthHigh, trend, t)
  if not p then return "No price yet. Refresh all or Check next at the auction house looks it up.", nil end
  local price = p.low
  local tail = (" %s, %s."):format(ago((t or now()) - p.t), I.SOURCES[p.src] or p.src)
  local where = ""
  if monthLow and price <= monthLow then where = ", lowest this month"
  elseif weekLow and price <= weekLow then where = ", lowest this week"
  elseif monthHigh and price >= monthHigh then where = ", highest this month"
  elseif weekHigh and price >= weekHigh then where = ", highest this week" end
  local line
  if usual and usual > 0 then
    local d = price / usual - 1
    local pct = math.floor(math.abs(d) * 100 + 0.5)
    if d <= -0.15 then
      line = ("Cheap now: %s, %d%% under its usual price%s."):format(money(price), pct, where)
    elseif d >= 0.15 then
      line = ("High now: %s, %d%% over its usual price%s. A good time to sell."):format(money(price), pct, where)
    else
      line = ("Normal price: %s, usual is %s%s."):format(money(price), money(usual), where)
    end
  else
    line = ("%s now%s. Not enough days yet for a usual price."):format(money(price), where)
  end
  local second
  if trend and math.abs(trend) >= 0.05 then
    second = (trend < 0 and "Falling: down %d%% this week." or "Rising: up %d%% this week."):format(math.floor(math.abs(trend) * 100 + 0.5))
  end
  return line .. tail, second
end

-- The usual price: Deals' (the daily lows' middle, as Deals reads it), else the middle of the daily lows here, else
-- the market value.
function I.usual(id)
  local days = ns.historyDays and ns.historyDays(id)
  local u = ns.deals and ns.deals.usualOf and ns.deals.usualOf(days, ns.today and ns.today())
  if not u and type(days) == "table" then
    local lows = {}
    for _, low in pairs(days) do if num(low) then lows[#lows + 1] = low end end
    if #lows >= 3 then
      table.sort(lows)
      u = lows[math.floor((#lows + 1) / 2)]
    end
  end
  return u or (ns.marketValue and ns.marketValue(id))
end

-- An item's verdict from what the addon knows.
function I.verdictFor(id, t)
  t = t or now()
  local pts = I.points(id, t - 31 * 86400, t)
  local p = I.latest(pts)
  local usual = I.usual(id)
  local wl, ml, wh, mh
  for _, q in ipairs(pts) do
    if num(q.low) and q ~= p then
      if q.t >= t - 30 * 86400 then ml, mh = math.min(ml or q.low, q.low), math.max(mh or q.low, q.low) end
      if q.t >= t - 7 * 86400 then wl, wh = math.min(wl or q.low, q.low), math.max(wh or q.low, q.low) end
    end
  end
  -- the week's change: the newest price against the middle of the lows 6 to 10 days ago
  local trend
  if p then
    local old = {}
    for _, q in ipairs(pts) do
      if num(q.low) and q.t <= t - 6 * 86400 and q.t >= t - 10 * 86400 then old[#old + 1] = q.low end
    end
    if #old > 0 then
      table.sort(old)
      local mid = old[math.floor((#old + 1) / 2)]
      if mid > 0 then trend = p.low / mid - 1 end
    end
  end
  local line, second = I.verdict(p, usual, wl, ml, wh, mh, trend, t)
  return line, p, usual, second
end

-- The verdict's two lines for the page: main, p, usual, (unused), second.
function I.verdictAndTrend(id, t)
  local line, p, usual, second = I.verdictFor(id, t)
  return line, p, usual, nil, second
end

---------------------------------------------------------------------------------------------------------------------
-- Fresh prices at the auction house: Refresh all (one request for the whole list) and Check next (one item in full).

I.keys = {}          -- itemKey per item, from a browse (Check next) or made for a plain item
I.lastCheck = {}     -- when each item was last looked up in full (this session)
I.moved = {}         -- items whose price changed at the last Refresh all
I.busy = nil         -- "refresh" or "check" while one is out

function I.checked(id) I.lastCheck[id] = GetTime and GetTime() or 0; I.moved[id] = nil end

local function keyOf(id)
  if I.keys[id] then return I.keys[id] end
  local AH = C_AuctionHouse
  local k = AH and AH.MakeItemKey and try(AH.MakeItemKey, id, 0, 0, 0)
  return k
end

-- Which item Check next looks up: one that moved at the last Refresh all, else the one unchecked longest.
function I.nextItem()
  local best, bestAt
  for _, e in ipairs(I.list()) do
    if I.moved[e.id] then return e end
    local at = I.lastCheck[e.id] or -1
    if not best or at < bestAt then best, bestAt = e, at end
  end
  return best
end

function I.movedCount()
  local n = 0
  for id in pairs(I.moved) do if I.has(id) then n = n + 1 end end
  return n
end

local function atAH() return ns.ahDock and ns.ahDock.ahOpen and ns.ahDock.ahOpen() or false end
I.atAH = atAH

-- One click: the whole list in one request. A point for each item that came back ("B").
function I.refreshAll(done)
  local Q = ns.ahq
  if I.busy or not (Q and Q.searchKeys) or not atAH() then return false end
  local keys, ids = {}, {}
  for _, e in ipairs(I.list()) do
    local k = keyOf(e.id)
    if k then keys[#keys + 1] = k; ids[#ids + 1] = e.id end
  end
  if #keys == 0 then return false end
  I.busy = "refresh"
  I.status = ("Asking for %d items..."):format(#keys)
  I.changed()
  Q.searchKeys(keys, { owner = "interest", front = true }, function(answer)
    I.busy = nil
    if not answer.ok then
      I.status = "The auction house didn't answer. Try again in a moment."
      I.changed()
      if done then pcall(done, false) end
      return
    end
    local t, got = now(), {}
    for _, e in ipairs(answer.entries or {}) do
      local id = e.itemKey and okv(e.itemKey.itemID)
      local low, qty = num(okv(e.minPrice)), num(okv(e.totalQuantity))
      if id and I.has(id) and (low or qty) then
        local g = got[id]
        if not g then got[id] = { low = low, qty = qty or 0 } else
          if low and (not g.low or low < g.low) then g.low = low end
          g.qty = g.qty + (qty or 0)
        end
      end
    end
    local n, moved = 0, 0
    for id, g in pairs(got) do
      local before = I.latest(I.kept(id, t - 86400 * 2, t))
      I.note(id, { t = t, src = "B", low = g.low, qty = g.qty })
      if before and (before.low ~= g.low or before.qty ~= g.qty) then I.moved[id] = true; moved = moved + 1 end
      n = n + 1
    end
    -- the items nobody sells now: a point saying none are up
    for _, id in ipairs(ids) do
      if not got[id] and answer.full then I.note(id, { t = t, src = "B", qty = 0 }) end
    end
    I.status = ("Refreshed %d of %d items%s."):format(n, #ids, moved > 0 and (", %d changed"):format(moved) or "")
    I.changed()
    if done then pcall(done, true) end
  end)
  return true
end

-- The live rows of a search (as Quick sell reads them).
local function commodityRows(id)
  local AH, rows = C_AuctionHouse, {}
  for i = 1, (try(AH.GetNumCommoditySearchResults, id) or 0) do
    local r = try(AH.GetCommoditySearchResultInfo, id, i)
    if r then rows[#rows + 1] = { unit = okv(r.unitPrice), qty = okv(r.quantity) or 0, mine = (okv(r.numOwnerItems) or 0) > 0 } end
  end
  return rows
end
local function itemRows(k)
  local AH, rows = C_AuctionHouse, {}
  for i = 1, (try(AH.GetNumItemSearchResults, k) or 0) do
    local r = try(AH.GetItemSearchResultInfo, k, i)
    if r then
      local buy = okv(r.buyoutAmount)
      rows[#rows + 1] = { unit = (buy and buy > 0) and buy or nil, qty = okv(r.quantity) or 1, mine = okv(r.containsOwnerItem) == true }
    end
  end
  return rows
end

-- One click: the next item looked up in full (every price step), through the search queue like any search.
function I.checkNext(done)
  local Q = ns.ahq
  if I.busy or not (Q and Q.browse and Q.items) or not atAH() then return false end
  local e = I.nextItem()
  if not e then return false end
  local id, name = e.id, e.name
  I.busy, I.checking = "check", id
  I.status = ("Looking up %s..."):format(name)
  I.changed()
  local function finish(okF, why)
    I.busy, I.checking = nil, nil
    I.checked(id)
    I.status = okF and ("Looked up %s."):format(name) or why or ("The auction house didn't answer about %s."):format(name)
    I.changed()
    if done then pcall(done, okF) end
  end
  Q.browse(name, id, { owner = "interest", front = true, confirmEmpty = true }, function(answer)
    if not answer.ok then return finish(false) end
    local entries = {}
    for _, en in ipairs(answer.entries or {}) do
      if en.itemKey and (okv(en.itemKey.itemID) == nil or okv(en.itemKey.itemID) == id) then entries[#entries + 1] = en end
    end
    if #entries == 0 then
      I.note(id, { t = now(), src = "L", qty = 0 })
      return finish(true, ("None of %s up right now."):format(name))
    end
    local info = C_AuctionHouse.GetItemKeyInfo and try(C_AuctionHouse.GetItemKeyInfo, entries[1].itemKey)
    local commodity = info and okv(info.isCommodity) and true or false
    if commodity or not entries[2] then I.keys[id] = entries[1].itemKey end
    local keys = {}
    if commodity then keys[1] = entries[1].itemKey else for _, en in ipairs(entries) do keys[#keys + 1] = en.itemKey end end
    local rows, left, failed = {}, #keys, false
    for _, key in ipairs(keys) do
      Q.items(key, { owner = "interest", front = true, commodity = commodity, onFail = function()
        if failed then return end
        failed = true
        finish(false)
      end }, function(k, _full, final)
        if not final or failed then return end
        local got = commodity and commodityRows(id) or itemRows(k)
        for _, r in ipairs(got) do rows[#rows + 1] = r end
        left = left - 1
        if left == 0 then
          -- every version came in: the tooltip's price follows it, and the point is kept through ns.noteLivePrice
          if ns.noteLivePrice then pcall(ns.noteLivePrice, id, rows) else I.noteLive(id, rows) end
          if not I.has(id) or (I.lastCheck[id] or 0) < (GetTime and GetTime() or 0) - 1 then I.noteLive(id, rows) end
          finish(true)
        end
      end)
    end
  end)
  return true
end

---------------------------------------------------------------------------------------------------------------------
-- Hooks: every search of a followed item keeps a point (Watch.lua wraps ns.noteLivePrice the same way).

local wrapped
function I.hook()
  if wrapped or not ns.noteLivePrice then return end
  wrapped = true
  local orig = ns.noteLivePrice
  ns.noteLivePrice = function(id, rows, ...)
    local r = orig(id, rows, ...)
    if id and I.has(id) and type(rows) == "table" then pcall(I.noteLive, id, rows) end
    return r
  end
end

-- Several items at once: shift-clicked links, IDs or names, separated by commas, semicolons or new lines.
-- Returns how many were added, and the texts that weren't items. Says what happened in the page's status line.
function I.addMany(text)
  text = tostring(text or "")
  local W = ns.watch
  local parts = {}
  -- links first (a name in a link can hold a comma), then the rest split up
  local rest = text:gsub("|c%x+|Hitem:[^|]+|h%[[^%]]*%]|h|r", function(link) parts[#parts + 1] = link; return "," end)
  rest = rest:gsub("|Hitem:[^|]+|h%[[^%]]*%]|h", function(link) parts[#parts + 1] = link; return "," end)
  for piece in (rest .. ","):gmatch("([^,;\n]*)[,;\n]") do
    if piece:match("%S") then parts[#parts + 1] = piece end
  end
  local added, have, unknown, full = {}, 0, {}, false
  for _, piece in ipairs(parts) do
    local id, name
    if W and W.resolve then id, name = W.resolve(piece) end
    if not id then
      unknown[#unknown + 1] = (piece:match("^%s*(.-)%s*$"))
    elseif I.has(id) then
      have = have + 1
    else
      local okA, why = I.add(id, name)
      if okA then added[#added + 1] = name or ("item " .. id) elseif why == "full" then full = true end
    end
  end
  local msg = {}
  if #added > 0 then msg[#msg + 1] = ("Added %s."):format(table.concat(added, ", ")) end
  if have > 0 then msg[#msg + 1] = ("%d already on the list."):format(have) end
  if #unknown > 0 then msg[#msg + 1] = ("Not found: %s. Check the spelling, or Shift-click the item."):format(table.concat(unknown, ", ")) end
  if full then msg[#msg + 1] = ("The list is full (%d items)."):format(I.MAX) end
  if #msg > 0 then I.status = table.concat(msg, " ") end
  I.changed()
  return #added, unknown
end

-- "/eah interest <item>": adds it (or says the list); "/eah interest" on its own opens the page.
function I.command(rest)
  local W = ns.watch
  local id, name
  if (rest or ""):find("[,;]") or select(2, (rest or ""):gsub("|Hitem:", "")) > 1 then
    local n = I.addMany(rest)
    say(I.status or ("added %d items to High interest."):format(n))
    return
  end
  if W and W.resolve then id, name = W.resolve(rest) end
  if not id then
    if (rest or ""):match("%S") then
      say(("couldn't find an item called %s. Shift-click it into the chat line, or use its ID."):format(rest))
      return
    end
    if ns.hub then ns.hub.open("interest") end
    return
  end
  if I.has(id) then
    say(("%s is already in High interest. Right-click it on the page to remove it."):format(name or ("item " .. id)))
    return
  end
  local okA, why = I.add(id, name)
  if okA then
    say(("added %s to High interest (%d of %d)."):format(name or ("item " .. id), I.count(), I.MAX))
  elseif why == "full" then
    say(("High interest holds %d items. Remove one first."):format(I.MAX))
  end
end

if CreateFrame then
  local ev = CreateFrame("Frame")
  ev:RegisterEvent("PLAYER_LOGIN")
  ev:RegisterEvent("AUCTION_HOUSE_SHOW")
  ev:SetScript("OnEvent", function(_, e)
    I.hook()
    -- the history file loads when it is needed: at the auction house, with items to follow
    if e == "AUCTION_HOUSE_SHOW" and next(I.store() or {}) then I.hist() end
  end)
end

return I
