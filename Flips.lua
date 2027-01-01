-- EverlookDB Auctions: Shard flips. Gear on the auction house worth more as disenchanting materials than its price:
-- buy it, disenchant it, sell the shards, dust and essences.
--   Auctions   the newest full scan (yours or the Price Feed's), as Deals reads it. Never by asking the auction house
--              by itself: "Search now" (a click, the auction house open) sends one browse for green, blue and purple
--              weapons and armor through the addon's search queue (AHQuery.lua), and its prices replace the scan's.
--   Odds       what each item disenchants into: ns.deOdds (players' disenchants), else ns.deFallback (measured in
--              vanilla, estimates). Items nobody has measured are left out.
--   Mat prices the usual price of each material: with 3 days of daily lows or more its market value (as Deals),
--              else the scan's lowest price; a lesser essence at most a third of its greater one. A material without
--              any price counts nothing and makes the row unsure.
--   Profit     what the materials sell for after the auction house's cut (5%, 15% at a neutral house) minus the
--              buyout. The deposit doesn't count: a buyout has none, and the materials' deposit comes back on a sale.
--   How sure   the odds (players' or measured: good; estimates: so-so; rough: poor) and the material prices (many
--              steady days: good; a few days or only the scan: poor). A material without a price: unsure.
--   Filters    smallest profit, quality, only what your Enchanting skill can disenchant (the skill an item level
--              needs, Classic's table; off when this character has no Enchanting), unsure ones shown or not.
--   Buying     Buy (a row) and Buy all profitable save the list as the shopping list "Shard flips" (each item with a
--              most-to-pay that keeps the smallest profit) and start Buy this list on it (BuyList.lua): one item
--              at a time, and every purchase is your click on Buy.
--   Selling    Sell mats opens Quick sell's Sell all at the auction house, with a sell rule for the disenchanting
--              materials (added once, priced as Sell all prices: the 30-day median, else the scan's).
-- Shown on the Deals page under its "Disenchant flips" filter (Deals.lua); /eah flips opens it there.
local _, ns = ...

local F = { list = {}, hidden = { unsure = 0, skill = 0, quality = 0 }, live = nil, search = { state = "idle" } }
ns.flips = F

F.MAX = 200
F.SURE, F.LIKELY = 0.7, 0.45
F.LIST_NAME = "Shard flips"
F.RULE_NAME = "Disenchanting materials"
local DEFAULT_MIN = 1000   -- 10s

local DE_QUALITY = { uncommon = true, rare = true, epic = true }
F.QUALITIES = {
  { value = "all", text = "Green, blue and purple", set = { uncommon = true, rare = true, epic = true } },
  { value = "uncommon", text = "Green only", set = { uncommon = true } },
  { value = "rare", text = "Blue only", set = { rare = true } },
  { value = "epic", text = "Purple only", set = { epic = true } },
  { value = "rareup", text = "Blue and purple", set = { rare = true, epic = true } },
}

local function db() return ns.db and ns.db() or nil end
local function money(c) return ns.money and ns.money(c) or tostring(c) end
-- fn's results (all of them: GetProfessionInfo's skill line is its 7th), or nothing when it threw
local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  return (function(okCall, ...) if okCall then return ... end end)(pcall(fn, ...))
end

---------------------------------------------------------------------------------------------------------------------
-- The numbers (no frames: tests/run.py runs these offline)

-- The Enchanting skill an item of this item level needs to be disenchanted (Classic: 1 up to 20, then 25 more for
-- each 5 item levels, 225 from 61 up).
function F.skillFor(ilvl)
  ilvl = tonumber(ilvl) or 0
  if ilvl <= 20 then return 1 end
  if ilvl > 60 then return 225 end
  return (math.floor((ilvl - 21) / 5) + 1) * 25
end

-- How sure the chances are, by where they come from (ns.deMaterials' sources).
F.ODDS = { item = 1, kind = 1, measured = 1, estimate = 0.6, rough = 0.3 }
F.ODDS_TEXT = { item = "players' disenchants", kind = "players' disenchants", measured = "measured odds",
  estimate = "estimated odds", rough = "rough odds" }

-- How sure a material's price is: days of history (10 or more is best) and how steady they are; only the scan's
-- price (no history) is poor.
function F.priceScore(days, steady)
  if (days or 0) >= 3 then
    return 0.5 * math.min(1, days / 10) + 0.5 * math.max(0, math.min(1, steady or 0))
  end
  return 0.25
end

function F.sureText(c)
  if c >= F.SURE then return "sure" end
  if c >= F.LIKELY then return "likely" end
  return "unsure"
end

-- What the materials of one disenchant are worth. mats: { { material, chance %, min, max[, average] } };
-- priceOf(material) -> { price, days, steady } or nil; cut: the auction house's cut (0.05). Returns
-- { gross, net (after the cut), parts = { { id, chance, min, max, avg, price, worth } }, missing = { ids without a
-- price }, priceScore (the worth-weighted price sureness) }.
function F.value(mats, priceOf, cut)
  local out = { gross = 0, parts = {}, missing = {}, priceScore = 0 }
  local weighted = 0
  for _, m in ipairs(mats or {}) do
    local avg = m[5] or (m[3] + m[4]) / 2
    local p = priceOf(m[1])
    local part = { id = m[1], chance = m[2], min = m[3], max = m[4], avg = avg }
    if p and type(p.price) == "number" and p.price > 0 then
      part.price = p.price
      part.worth = m[2] / 100 * avg * p.price
      out.gross = out.gross + part.worth
      weighted = weighted + part.worth * F.priceScore(p.days, p.steady)
    elseif m[2] > 0 then
      out.missing[#out.missing + 1] = m[1]
    end
    out.parts[#out.parts + 1] = part
  end
  table.sort(out.parts, function(a, b) return a.chance > b.chance end)
  out.priceScore = out.gross > 0 and weighted / out.gross or 0
  out.net = math.floor(out.gross * (1 - (cut or 0.05)))
  out.gross = math.floor(out.gross + 0.5)
  return out
end

-- One scan row as a flip, or nil when it can't be one (not gear of green to purple, no buyout, nobody has measured
-- what it gives). o: matsOf(id) -> rows, source; priceOf; cut; price(row) (a fresher price, default row.price).
function F.flipOf(row, o, cache)
  if not row or row.quest or (row.stack or 1) > 1 or not DE_QUALITY[row.quality or ""] then return nil end
  local price = o.price and o.price(row)
  if price == nil then price = row.price end
  if type(price) ~= "number" or price <= 0 then return nil end
  local id = row.id
  local v = cache and cache[id]
  if v == nil then
    local mats, source = o.matsOf(id)
    if mats and #mats > 0 then
      v = F.value(mats, o.priceOf, o.cut)
      v.source = source
      -- as sure as the weaker of the two: the odds, the material prices
      v.conf = math.min(F.ODDS[source] or 0.3, v.priceScore)
      if #v.missing > 0 then v.conf = math.min(v.conf, F.LIKELY - 0.05) end
    else
      v = false
    end
    if cache and id ~= nil then cache[id] = v end
  end
  if not v then return nil end
  return { key = row.key, id = id, row = row, name = row.name or ("item " .. tostring(id)), icon = row.icon,
    quality = row.quality, ilvl = row.ilvl, skill = F.skillFor(row.ilvl), price = price, qty = row.qty,
    live = row.live, gross = v.gross, net = v.net, profit = v.net - price, parts = v.parts, missing = v.missing,
    source = v.source, priceScore = v.priceScore, conf = v.conf, sure = F.sureText(v.conf) }
end

-- The flips in a scan's rows, in slices like Deals (step(max) looks at up to max more rows; true, the list and what
-- was left out once all are done). o (besides F.flipOf's):
--   min      smallest profit (copper)            quality  { uncommon = true, ... } kept (default all three)
--   skill    your Enchanting skill (nil: no skill filter)                unsure  true: unsure ones are shown
--   override { [key] = row } fresher rows (Search now) used in place of the scan's, and the ones the scan hasn't
--            are added at the end
--   gone     { [name lowercased] = true } bought already
-- Returns the list, biggest profit first (then surer, then by name), and { unsure, skill, quality } counts of the
-- profitable ones the filters left out.
function F.builder(rows, o)
  o = o or {}
  rows = rows or {}
  local minP = o.min or DEFAULT_MIN
  local quality = o.quality
  local out, hidden = {}, { unsure = 0, skill = 0, quality = 0 }
  local cache, seen = {}, {}
  local at, extraDone = 1, false
  local override = o.override

  local function one(row)
    if override and row.key and override[row.key] and not row.live then row = override[row.key] end
    if row.key then
      if seen[row.key] then return end
      seen[row.key] = true
    end
    if o.gone and row.name and o.gone[tostring(row.name):lower()] then return end
    local f = F.flipOf(row, o, cache)
    if not f or f.profit < minP then return end
    if quality and not quality[f.quality or ""] then hidden.quality = hidden.quality + 1; return end
    if o.skill and f.skill > o.skill then hidden.skill = hidden.skill + 1; return end
    if f.sure == "unsure" and not o.unsure then hidden.unsure = hidden.unsure + 1; return end
    f.limit = math.max(f.price, f.net - minP)   -- the most to pay for it that still makes the smallest profit
    out[#out + 1] = f
  end

  local function step(max)
    local n = 0
    while at <= #rows do
      one(rows[at])
      at = at + 1
      n = n + 1
      if max and n >= max then break end
    end
    if at <= #rows then return false end
    if not extraDone then
      extraDone = true
      if override then
        local extra = {}
        for _, r in pairs(override) do extra[#extra + 1] = r end
        table.sort(extra, function(a, b) return tostring(a.key) < tostring(b.key) end)
        for _, r in ipairs(extra) do one(r) end
      end
    end
    table.sort(out, function(a, b)
      if a.profit ~= b.profit then return a.profit > b.profit end
      if a.conf ~= b.conf then return a.conf > b.conf end
      return a.name < b.name
    end)
    for k = #out, F.MAX + 1, -1 do out[k] = nil end
    return true, out, hidden
  end
  return step
end

function F.build(rows, o)
  local _, out, hidden = F.builder(rows, o)()
  return out, hidden
end

-- A material's price for flips: the usual price (with 3 days of daily lows or more: the market value where known,
-- else their middle; usualFor(mat) may give the usual-price function per material), else
-- the scan's lowest; a lesser essence at most a third of its greater one (unless the Disenchanting setting is off).
-- days(id) -> { [day] = copper }; low(id) -> copper or nil; today: day number; usualOf: Deals' D.usualOf.
function F.matPriceWith(id, days, low, today, usualOf, lesser, cap, usualFor)
  local function one(mat)
    local usual, n, steady = (usualFor and usualFor(mat) or usualOf)(days(mat), today)
    local l = low(mat)
    -- you sell the materials into today's market: when they list for less than usual now (Nexus Crystal 38g against
    -- a usual 49g), today's price counts
    if usual and type(l) == "number" and l > 0 and l < usual then usual = l end
    if usual then return { price = usual, days = n, steady = steady } end
    if type(l) == "number" and l > 0 then return { price = l, days = 0, steady = 0 } end
  end
  local p = one(id)
  local greater = lesser and lesser[id]
  if greater and cap ~= false then
    local g = one(greater)
    if g and g.price then
      local third = math.floor(g.price / 3)
      if not p then return { price = third, days = g.days, steady = g.steady }
      elseif p.price > third then p.price = third end
    end
  end
  return p
end

-- The shopping list for flips: one line per item name (an exact search), how many, its item ID and the most to pay
-- (the lowest limit of its rows). Returns { name, queries, want, items, max }.
function F.toList(list, name)
  local l = { name = name or F.LIST_NAME, queries = {}, want = {}, items = {}, max = {} }
  for _, f in ipairs(list or {}) do
    if f.name then
      local q = ('name is "%s"'):format((tostring(f.name):gsub('"', "")))
      if not l.want[q] then l.queries[#l.queries + 1] = q; l.want[q] = 0 end
      l.want[q] = l.want[q] + 1
      l.items[q] = f.id
      local lim = math.floor(f.limit or f.price or 0)
      if not l.max[q] or lim < l.max[q] then l.max[q] = lim end
    end
  end
  return l
end

function F.queryOf(f) return ('name is "%s"'):format((tostring(f.name or ""):gsub('"', ""))) end

-- Saves list l among the shopping lists in place of the one with its name. What the old one bought stays when both
-- are from the same scan (so Buy all doesn't buy the same auction twice). Returns l and its index.
function F.save(lists, l, info)
  local O = ns.listOrigin
  for i, x in ipairs(lists) do
    if x.name == l.name then
      if x.scanAt ~= nil and x.scanAt == l.scanAt and type(x.got) == "table" then l.got = x.got end
      if O then O.replaced(x, l, info) end
      lists[i] = l
      return l, i
    end
  end
  if O then O.made(l, info) end
  lists[#lists + 1] = l
  return l, #lists
end

-- The names bought from a saved flips list of this scan: { [name lowercased] = true }.
function F.boughtNames(lists, scanAt)
  local out = {}
  for _, x in ipairs(lists or {}) do
    if x.name == F.LIST_NAME and x.scanAt ~= nil and x.scanAt == scanAt and type(x.got) == "table" then
      for q, g in pairs(x.got) do
        local name = q:match('^name is "(.*)"$')
        if name and type(g) == "table" and (g.n or 0) >= (x.want and x.want[q] or 1) then out[name:lower()] = true end
      end
    end
  end
  return out
end

-- Rows from a live browse answer (AHQuery's entries: { itemKey, minPrice, totalQuantity }). infoOf(id) -> the item
-- cache's { name, quality index, ilvl, ..., icon (8), stack (10) } or nil while loading; nameOf(itemKey) -> the
-- version's name. Returns the rows by key and how many items were still loading.
local QUALITY = { [2] = "uncommon", [3] = "rare", [4] = "epic" }
function F.liveRows(entries, infoOf, nameOf, at)
  local out, loading = {}, 0
  for _, e in ipairs(entries or {}) do
    local k = e.itemKey
    local id = type(k) == "table" and k.itemID
    local price = e.minPrice
    if id and type(price) == "number" and price > 0 then
      local c = infoOf(id)
      if not c then
        loading = loading + 1
      else
        local suffix = k.itemSuffix or 0
        local key = id .. ":" .. suffix
        local name = (suffix ~= 0 and nameOf and nameOf(k)) or c[1]
        local prev = out[key]
        if not prev or price < prev.price then
          out[key] = { key = key, id = id, suffix = suffix, name = name, quality = QUALITY[c[2] or 0] or "common",
            ilvl = k.itemLevel and k.itemLevel > 0 and k.itemLevel or c[3], icon = c[8], stack = c[10] or 1,
            price = price, qty = e.totalQuantity, live = true, at = at }
        end
      end
    end
  end
  return out, loading
end

-- "Large Radiant Shard 1 (100%)  ·  Dream Dust 1-2 (17%, no price)": the materials, most likely first (three).
function F.matsText(f, nameOf)
  nameOf = nameOf or ns.deMatName or function(id) return "item " .. id end
  local bits = {}
  for i, p in ipairs(f.parts or {}) do
    if i > 3 then bits[#bits + 1] = ("+%d more"):format(#f.parts - 3); break end
    local count = ns.deCountText and ns.deCountText({ p.id, p.chance, p.min, p.max }) or tostring(p.min)
    local chance = ns.deChanceText and ns.deChanceText(p.chance) or (p.chance .. "%")
    bits[#bits + 1] = ("%s %s (%s%s)"):format(nameOf(p.id), count, chance, p.price and "" or ", no price")
  end
  return table.concat(bits, "  \194\183  ")
end

-- "measured odds, steady prices" / "rough odds, no price for Dream Dust"
function F.confText(f, nameOf)
  nameOf = nameOf or ns.deMatName or function(id) return "item " .. id end
  local odds = F.ODDS_TEXT[f.source or ""] or "estimated odds"
  local prices
  if f.missing and #f.missing > 0 then
    prices = "no price for " .. nameOf(f.missing[1])
  elseif (f.priceScore or 0) >= 0.7 then
    prices = "steady prices"
  elseif (f.priceScore or 0) > 0.25 then
    prices = "prices from a few days"
  else
    prices = "scan prices only"
  end
  return odds .. ", " .. prices
end

---------------------------------------------------------------------------------------------------------------------
-- Settings (EverlookAuctionsDB.flip*)

function F.settings()
  local d = db() or {}
  local q = d.flipQuality
  local set
  for _, x in ipairs(F.QUALITIES) do if x.value == q then set = x.set end end
  if not set then q, set = "all", F.QUALITIES[1].set end
  return { min = tonumber(d.flipMin) or DEFAULT_MIN, quality = q, qualitySet = set,
    skill = d.flipSkill ~= false, unsure = d.flipUnsure and true or false }
end

-- This character's Enchanting skill, or nil when it has none (or the game doesn't say).
-- Returns the rank, false when this character has no Enchanting, nil when the game won't say.
function F.enchantingSkill()
  local function num(v) v = ns.ok and ns.ok(v) or v; return type(v) == "number" and v or nil end
  -- the skill list (WoW Forever: C_SkillInfo, as EverlookDB Bar reads it); Enchanting is skill 333
  local S = C_SkillInfo
  if S and S.GetNumSkillLines and S.GetSkillLineInfo then
    local d = S.GetSkillLineInfoByID and try(S.GetSkillLineInfoByID, 333)
    if type(d) == "table" and (num(d.rank) or 0) > 0 then return num(d.rank) end
    local total = num(try(S.GetNumSkillLines)) or 0
    for i = 1, total do
      d = try(S.GetSkillLineInfo, i)
      if type(d) == "table" and num(d.skillID) == 333 and num(d.rank) then return num(d.rank) end
    end
    if total > 0 then return false end
  end
  -- the professions API: Enchanting is skill line 333
  if type(GetProfessions) == "function" and type(GetProfessionInfo) == "function" then
    local profs = { try(GetProfessions) }
    local any = false
    for i = 1, 2 do
      local idx = profs[i]
      if idx then
        any = true
        local _, _, rank, _, _, _, line = try(GetProfessionInfo, idx)
        if tonumber(line) == 333 then return tonumber(rank) end
      end
    end
    if any or type(GetNumSkillLines) ~= "function" then return false end
  end
  if type(GetNumSkillLines) ~= "function" or type(GetSkillLineInfo) ~= "function" then return nil end
  local want = { enchanting = true }
  local spell = type(GetSpellInfo) == "function" and try(GetSpellInfo, 7411)
  if type(spell) == "string" then want[spell:lower()] = true end
  for i = 1, (try(GetNumSkillLines) or 0) do
    local name, header, _, rank = try(GetSkillLineInfo, i)
    if type(name) == "string" and not header and want[name:lower()] then return tonumber(rank) end
  end
  return (try(GetNumSkillLines) or 0) > 0 and false or nil
end

---------------------------------------------------------------------------------------------------------------------
-- Working the list out from the game

local function cutNow()
  if ns.house and ns.house() and ns.ahCut then return ns.ahCut() end
  local key = ns.houseOrFaction and ns.houseOrFaction() or ""
  return tostring(key):match("%-Neutral$") and 0.15 or 0.05
end
F.cutNow = cutNow

local function matsOf(id)
  local mats, source = nil, nil
  if ns.deOdds then mats, source = ns.deOdds(id) end
  if not mats and ns.deFallback then
    mats, source = ns.deFallback(id)
    if source == "unmeasured" then return nil end
  end
  -- blue (rare) gear gives exactly one of whatever it gives: an average over 1 in old records (1.07 Large Brilliant
  -- Shards) is noise, never counted
  local k = mats and ns.deKindOf and ns.deKindOf(id)
  if k and k[2] == 3 then
    local one = {}
    for i, m in ipairs(mats) do
      local avg = m[5] or (m[3] + m[4]) / 2
      one[i] = avg > 1 and { m[1], m[2], 1, 1, 1 } or m
    end
    mats = one
  end
  -- nobody measured them (an estimate): a flip counts each material at the low end of its range, never the middle
  -- (an ilvl 61 epic's "1-2 Nexus Crystal" is one crystal until players' disenchants say more)
  if mats and (source == "estimate" or source == "rough") then
    local low = {}
    for i, m in ipairs(mats) do low[i] = { m[1], m[2], m[3], m[4], m[3] } end
    mats = low
  end
  return mats, source
end

function F.matPrice(id)
  local usualOf = ns.deals and ns.deals.usualOf
  if not usualOf then return nil end
  local d = db()
  -- with 3 days of history or more, the usual price is the material's market value (ns.marketValue) where known
  local mvUsual = function(mat)
    return function(days, today)
      local u, n, steady = usualOf(days, today)
      if u and ns.marketValue then
        local okV, v, vdays = pcall(ns.marketValue, mat)
        if okV and type(v) == "number" and v > 0 and (tonumber(vdays) or 0) >= 3 then u = v end
      end
      return u, n, steady
    end
  end
  return F.matPriceWith(id,
    function(mat) return ns.historyDays and ns.historyDays(mat) end,
    function(mat) local it = ns.itemFor and ns.itemFor(mat); return it and it[1] end,
    ns.today and ns.today() or nil, usualOf, ns.DE_LESSER, not (d and d.de and d.de.essenceCap == false), mvUsual)
end

function F.options()
  local s = F.settings()
  local o = { min = s.min, quality = s.qualitySet, unsure = s.unsure, cut = cutNow(), matsOf = matsOf }
  local prices = {}
  o.priceOf = function(mat)
    local p = prices[mat]
    if p == nil then p = F.matPrice(mat) or false; prices[mat] = p end
    return p or nil
  end
  o.price = ns.queryValue and function(r) return ns.queryValue(r, "price") end or nil
  F.skill = F.enchantingSkill()
  if s.skill and F.skill then o.skill = F.skill end
  o.override = F.live and F.live.rows or nil
  local d = db()
  o.gone = F.boughtNames(d and d.lists, F.scanAt)
  return o
end

local watchers = {}
function F.onChange(fn) watchers[#watchers + 1] = fn end
function F.changed() for _, fn in ipairs(watchers) do pcall(fn) end end

F.round = 0
local SLICE_ROWS = 1500
function F.compute()
  if not ns.queryDataset then return end
  F.round = F.round + 1
  local round = F.round
  F.busy = true
  local function with(rows, scanned)
    if round ~= F.round then return end
    if not rows or not scanned then
      F.list, F.scanAt, F.busy = {}, nil, false
      F.hidden = { unsure = 0, skill = 0, quality = 0 }
      F.changed()
      return
    end
    if F.scanAt ~= scanned.at and F.live and (F.live.at or 0) < (scanned.at or 0) then F.live = nil end
    F.scanAt, F.scanShared = scanned.at, scanned.shared and true or false
    local okO, o = pcall(F.options)
    if not okO then F.error, F.busy = o, false; return end
    local step = F.builder(rows, o)
    local function run()
      if round ~= F.round then return end
      local okB, done, list, hidden = pcall(step, C_Timer and SLICE_ROWS or nil)
      if not okB then F.error, F.busy = done, false; F.changed(); return end
      if not done then C_Timer.After(0, run); return end
      F.list, F.hidden, F.busy, F.error, F.at = list, hidden, false, nil, time()
      F.changed()
    end
    run()
  end
  if ns.queryDatasetSliced then
    ns.queryDatasetSliced(function(rows, scanned) with(rows, scanned) end)
  else
    with(ns.queryDataset())
  end
end

local soon = false
function F.computeSoon(delay)
  if soon or not C_Timer then return end
  soon = true
  C_Timer.After(delay or 0.2, function() soon = false; pcall(F.compute) end)
end

-- "From your full scan 12 min ago." (and the live search's time when there was one)
function F.sourceText()
  if not F.scanAt and not F.live then return "No full scan of this auction house yet." end
  local bits = {}
  if F.scanAt then
    local at = F.scanShared and ns.shared and ns.shared.localAt and ns.shared.localAt({ at = F.scanAt }) or F.scanAt
    bits[#bits + 1] = ("Prices from %s (%s)."):format(ns.ago and ns.ago(at) or "", F.scanShared and "other players' scan" or "your scan")
  end
  if F.live then bits[#bits + 1] = ("Updated %s: %d items."):format(ns.ago and ns.ago(F.live.at) or "", F.live.n or 0) end
  return table.concat(bits, "  ")
end

---------------------------------------------------------------------------------------------------------------------
-- Search now: one browse for disenchantable gear (a click, the auction house open)

local function ahOpen() return _G.AuctionHouseFrame and AuctionHouseFrame:IsShown() and true or false end

local function browseFilters()
  local E = Enum and Enum.AuctionHouseFilter
  local filters = {}
  if E then
    for _, k in ipairs({ "UncommonQuality", "RareQuality", "EpicQuality" }) do
      if E[k] then filters[#filters + 1] = E[k] end
    end
  end
  return filters, { { classID = 2 }, { classID = 4 } }
end

function F.searchNow()
  if F.search.state == "searching" then return false end
  if not ahOpen() then
    F.search = { state = "away", text = "Open the auction house to update prices." }
    F.changed()
    return false
  end
  if not (ns.ahq and ns.ahq.browse) then
    F.search = { state = "error", text = "This client can't search the auction house." }
    F.changed()
    return false
  end
  ns.ahq.cancel("flips")
  local filters, classes = browseFilters()
  local s = { state = "searching", text = "Searching the auction house for green, blue and purple gear..." }
  F.search = s
  F.changed()
  -- never stuck on "searching": the search queue gives up long before this
  C_Timer.After(90, function()
    if F.search == s then
      ns.ahq.cancel("flips")
      F.search = { state = "error", text = "The auction house stopped answering. Click Update prices to try again." }
      F.changed()
    end
  end)
  ns.ahq.browse("", nil, { owner = "flips", front = true, all = true, filters = filters, classes = classes,
    onProgress = function(n)
      if F.search ~= s then return end
      s.text = ("Searching the auction house: %d items so far..."):format(n)
      F.changed()
    end }, function(answer)
    if F.search ~= s then return end
    if not answer.ok then
      F.search = { state = "error", text = "The auction house didn't answer. Click Update prices to try again." }
      F.changed()
      return
    end
    local rows, loading = F.liveRows(answer.entries, ns.itemInfo, ns.ahq.nameOf, time())
    local n = 0
    for _ in pairs(rows) do n = n + 1 end
    F.live = { rows = rows, at = time(), n = n }
    F.search = { state = "done", text = (not answer.full or loading > 0) and ("Updated: %d items%s%s."):format(n,
      answer.full and "" or " (the auction house sent part of them)",
      loading > 0 and (", %d still loading"):format(loading) or "") or nil }
    F.compute()
  end)
  return true
end

---------------------------------------------------------------------------------------------------------------------
-- Buying and selling

local function saveList(list)
  local d = db()
  if not (d and ns.buyList) then return nil end
  local l = F.toList(list)
  l.scanAt = F.scanAt
  if #l.queries == 0 then return nil end
  d.lists = d.lists or {}
  local _, i = F.save(d.lists, l, { source = "EverlookDB Auctions \194\183 Deals",
    why = "Gear to disenchant: its shards sell for more than it costs" })
  d.listSel = i
  if ns.shoppingRefresh then pcall(ns.shoppingRefresh) end
  return l
end

-- Buy all profitable: every flip in the list, one item at a time (each purchase your click on Buy).
function F.buyAll()
  local l = saveList(F.list)
  if not l then return false end
  return ns.buyList.begin(l)
end

-- One row's Buy: the same list, only that item.
function F.buyOne(f)
  local l = saveList(F.list)
  if not l then return false end
  return ns.buyList.begin(l, F.queryOf(f))
end

-- The sell rule for the disenchanting materials (one exact-name search per material): added once, before
-- Everything, so rules of your own that come first still win.
function F.matsQuery()
  local names = {}
  for _, n in pairs(ns.DE_NAMES or {}) do names[#names + 1] = n end
  table.sort(names)
  local bits = {}
  for i, n in ipairs(names) do bits[i] = ('name is "%s"'):format(n) end
  return table.concat(bits, " or ")
end

function F.ensureRule(d)
  local R = ns.sellRules
  if not (R and d) then return nil end
  for _, r in ipairs(R.all(d)) do if r.name == F.RULE_NAME then return r, false end end
  local rule = R.newRule(F.RULE_NAME)
  rule.query = F.matsQuery()
  return R.add(d, rule), true
end

function F.sellMats()
  if not ahOpen() then
    if ns.say then ns.say("open the auction house, then Sell mats goes to Quick sell's Sell all with your shards, dust and essences.") end
    return false
  end
  local _, added = F.ensureRule(db())
  if ns.slash then pcall(ns.slash, "sell") end
  if ns.sellAll and ns.sellAll.show then
    C_Timer.After(0, function()
      pcall(ns.sellAll.show, true)
      if ns.sellAll.build then pcall(ns.sellAll.build) end
      if ns.sellAll.render then pcall(ns.sellAll.render) end
    end)
  end
  if added and ns.say then ns.say("added the sell rule \"" .. F.RULE_NAME .. "\" (Settings, Sell rules): the 30-day median, never under a vendor's price.") end
  return true
end

---------------------------------------------------------------------------------------------------------------------
-- On the Deals page (Deals.lua): its "Disenchant flips" filter shows this list, these buttons and filters. /eah flips
-- opens the Deals page on it.

local function qualityColor(q)
  local idx = ({ uncommon = 2, rare = 3, epic = 4 })[q or ""]
  local c = idx and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[idx]
  return c and { c.r, c.g, c.b } or nil
end
F.qualityColor = qualityColor

local SURE_HEX = { sure = "|cff6fd16f", likely = "|cff6fb7ff", unsure = "|cff8d94a3" }

-- Whether the Deals page shows the flips right now (then a new scan or the auction house works them out again).
function F.pageShown()
  local a = ns.app
  return a and a:IsShown() and a.current == "deals" and ns.deals and ns.deals.filter == "flips" or false
end

F.dirty = true   -- worked out again the next time the page shows
-- Works the list out again when something changed since (the Deals page calls this when it shows).
function F.refreshIfDirty()
  if F.dirty and not F.busy then F.dirty = false; F.computeSoon(0) end
end

function F.statusText()
  F.refreshIfDirty()
  local n = #F.list
  local bits = {}
  if F.busy then bits[#bits + 1] = "Working it out..."
  elseif n > 0 then
    local total = 0
    for _, f in ipairs(F.list) do total = total + f.profit end
    bits[#bits + 1] = ("%d %s, about %s profit in all."):format(n, n == 1 and "flip" or "flips", money(total))
  else bits[#bits + 1] = "Nothing worth flipping right now." end
  local h = F.hidden or {}
  local left = {}
  if (h.skill or 0) > 0 then left[#left + 1] = ("%d over your Enchanting skill (%s)"):format(h.skill, tostring(F.skill or "?")) end
  if (h.unsure or 0) > 0 then left[#left + 1] = ("%d unsure"):format(h.unsure) end
  if (h.quality or 0) > 0 then left[#left + 1] = ("%d of other qualities"):format(h.quality) end
  if #left > 0 then bits[#bits + 1] = "Left out: " .. table.concat(left, ", ") .. "." end
  local s = table.concat(bits, "  ")
  -- the second line: what is happening now, else where the prices are from
  local sk = F.settings().skill and F.enchantingSkill()
  local note = F.search.state ~= "done" and F.search.text or nil
  if not note and sk == false then note = "This character has no Enchanting, so gear of every level is shown." end
  s = s .. "\n|cff8d94a3" .. (note or F.search.text or F.sourceText()) .. "|r"
  return s
end

-- The Disenchant flips buttons: Buy all profitable (the page's one gold button), Search now, Sell mats, Disenchanting.
function F.buttons()
  return {
    { label = "Buy all profitable", width = 170, style = "accent", onClick = function() F.buyAll() end,
      desc = "Saves these as the shopping list \"Shard flips\" (each with a most-to-pay that keeps your smallest profit) and goes through it at the auction house, one item at a time. Every purchase is your click on Buy.",
      keywords = { "buy", "all", "flip", "shard" } },
    { label = "Update prices", width = 120, onClick = function() F.searchNow() end,
      desc = "Searches the open auction house now for green, blue and purple weapons and armor, so the flips use this minute's prices instead of the last scan's.",
      keywords = { "search", "live", "refresh", "scan" } },
    { label = "Sell mats", width = 100, onClick = function() F.sellMats() end,
      desc = "Quick sell's Sell all at the auction house, with a sell rule for disenchanting materials (added once).",
      keywords = { "sell", "mats", "materials", "shards", "dust", "essence" } },
    refresh = function(row)
      local b = row.buttons
      b[1]:SetUsable(#F.list > 0)
      b[1]:SetText(#F.list > 0 and ("Buy all profitable (%d)"):format(#F.list) or "Buy all profitable")
      local busy = F.search.state == "searching"
      b[2]:SetUsable(not busy)
      b[2]:SetText(busy and "Searching..." or "Update prices")
    end,
  }
end

-- One flip in the list: title, the grey line under it, and its tooltip.
function F.rowTitle(f)
  return ("%s  |cff8d94a3ilvl %s|r  |cffffffff%s|r  |cff6fd16f+%s|r"):format(f.name, tostring(f.ilvl or "?"), money(f.price), money(f.profit))
end
function F.rowDetail(f)
  return F.matsText(f) .. "  \194\183  " .. (SURE_HEX[f.sure] or "") .. f.sure .. "|r, " .. F.confText(f)
end
function F.rowTooltip(f, row)
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  pcall(GameTooltip.SetItemByID, GameTooltip, f.id)
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(("Disenchants into (%s):"):format(F.ODDS_TEXT[f.source or ""] or "estimate"), 1, 0.82, 0)
  for _, p in ipairs(f.parts or {}) do
    local count = ns.deCountText and ns.deCountText({ p.id, p.chance, p.min, p.max }) or tostring(p.min)
    local chance = ns.deChanceText and ns.deChanceText(p.chance) or (p.chance .. "%")
    GameTooltip:AddDoubleLine(("%s %s (%s)"):format(ns.deMatName and ns.deMatName(p.id) or p.id, count, chance),
      p.price and (money(p.price) .. " each") or "no price", 0.8, 0.8, 0.8, 0.8, 0.8, 0.8)
  end
  if f.source == "estimate" or f.source == "rough" then
    GameTooltip:AddLine("Nobody has measured these odds yet: each material counts at the low end of its range.", 0.55, 0.58, 0.64, true)
  end
  GameTooltip:AddDoubleLine("Materials after the AH cut", money(f.net), 0.8, 0.8, 0.8, 1, 1, 1)
  GameTooltip:AddDoubleLine("Price", money(f.price), 0.8, 0.8, 0.8, 1, 1, 1)
  GameTooltip:AddDoubleLine("Profit", money(f.profit), 0.8, 0.8, 0.8, 0.44, 0.82, 0.44)
  GameTooltip:AddLine(("Needs Enchanting %d. Buy pays at most %s for it."):format(f.skill or 1, money(f.limit or f.price)), 0.55, 0.58, 0.64, true)
  GameTooltip:Show()
end

-- Its settings (the Deal settings page lists them, and the Deals page's Disenchant flips filter shows them too).
function F.settingsFor(app)
  local function set(key, v) local d = db(); if d then d[key] = v end end
  local function after() F.computeSoon(0.1) end
  app:Setting({ key = "flipmin", type = "string", label = "Smallest profit for a shard flip", width = 120, placeholder = "10s",
    keywords = { "flip", "flips", "shard", "disenchant", "profit", "minimum" },
    desc = "A flip must make at least this much after the AH cut on the materials: 10s, 1g, 50c.",
    get = function() return money(F.settings().min) end,
    validate = function(v) if not (ns.parseMoney and ns.parseMoney(tostring(v or ""))) then return false, "money like 10s, 1g or 50c" end; return true end,
    set = function(v)
      local c = ns.parseMoney and ns.parseMoney(tostring(v or ""))
      if c then set("flipMin", c) end
    end, after = after })
  app:Setting({ key = "flipquality", type = "choice", label = "Which gear", width = 200,
    keywords = { "flip", "flips", "shard", "quality", "green", "blue", "purple", "epic", "rare", "uncommon" },
    choices = (function() local c = {} for i, x in ipairs(F.QUALITIES) do c[i] = { value = x.value, text = x.text } end return c end)(),
    get = function() return F.settings().quality end, set = function(v) set("flipQuality", v) end, after = after })
  app:Setting({ key = "flipskill", type = "bool", label = "Only what my Enchanting skill can disenchant",
    keywords = { "flip", "flips", "shard", "skill", "enchanting", "level" },
    desc = "Leaves out gear whose item level needs more Enchanting than this character has. A character without Enchanting sees everything.",
    get = function() return F.settings().skill end, set = function(v) set("flipSkill", v and true or false) end, after = after })
  app:Setting({ key = "flipunsure", type = "bool", label = "Show unsure flips too",
    keywords = { "flip", "flips", "shard", "unsure", "confidence", "rough" },
    desc = "Unsure: rough odds, a material price from the scan alone, or a material with no price at all (it counts nothing).",
    get = function() return F.settings().unsure end, set = function(v) set("flipUnsure", v and true or false) end, after = after })
end

---------------------------------------------------------------------------------------------------------------------
-- When it is worked out: a new scan while the page is up, the auction house opening or closing (another house's
-- prices), and each time the page opens.

local prevScan = ns.onScan
function ns.onScan(...)
  if prevScan then prevScan(...) end
  F.live = nil
  F.dirty = true
  if F.pageShown() then F.dirty = false; F.computeSoon(1.5) end
end

if CreateFrame then
  local ev = CreateFrame("Frame")
  for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" }) do pcall(ev.RegisterEvent, ev, e) end
  ev:SetScript("OnEvent", function(_, e)
    if e == "AUCTION_HOUSE_CLOSED" then
      if ns.ahq then ns.ahq.cancel("flips") end
      if F.search.state == "searching" then F.search = { state = "idle" } end
    end
    F.dirty = true
    if F.pageShown() then F.dirty = false; F.computeSoon(1) end
  end)
end
