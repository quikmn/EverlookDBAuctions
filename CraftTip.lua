-- EverlookDB Auctions: the Crafting section of an item tooltip for anything with a known recipe, so make or buy is
-- decided on the spot (the player at the auction house: "I don't remember how many cloth per bolt, and this character
-- hasn't learned it yet"). Under the shared "Crafting" header (EverlookTooltip, Tip.ORDER.craftCost):
--   Made from
--       [icon] 4 × Silk Cloth  1s 92c each           7s 68c
--       [icon] 1 × Coarse Thread  vendor                10c
--   Buy ready-made  each                              8s 58c
--   Make it  each                                     7s 78c
--   Making saves  each                                   80c
--   You  Tailoring 87, learn at 125              not learned
--   Your alt can make it                                 Isa
--   Guild can make this                          Anna, Bob
--   Craft to sell
--   Sells on AH for  after 5% cut                     8s 15c
--   Crafting earns  each                                +37c
-- Reagents most expensive first, six at most, then "+2 more" with what the rest cost. A recipe that makes several
-- gives the reagents per craft and every other figure per item. Each reagent at the cheaper of the auction house
-- (its lowest buyout) and a vendor (your price there, VendorPrice.lua), marked "vendor". Buy ready-made is the item's
-- lowest buyout (or a vendor's, when cheaper), not the after-cut sell price.
-- Recipes: EverlookDB Crafting's data (api.allRecipes, v7) when it is loaded, else the recipes this account read from
-- its profession windows (Purchases.lua, db.crafts). Who can make it: EverlookDB Crafting's record of your characters
-- (api.characters and api.recipesOf, v6) and guild sharing (api.guildKnows, v2); Crafting's own "You can make this",
-- "Your alt(s) can make this" and "Guild can make this" lines are then left out, so nothing shows twice.
-- The short tooltip (EverlookTooltip 7, without Shift) keeps the decision only:
--   Make it  each                                     7s 78c
--   Making saves  each                                   80c
--   Your alt can make it                                 Isa   (only when making saves and you can't)
--   Crafting earns  each                                +37c   (only when it earns)
-- the ready-made price is the AH price line above it.
-- Performance: the lines are built once per item and kept until a price, the house, your recipes or the minute change;
-- a hover replays the kept lines. The recipe index is built once, a few seconds after login.
local _, ns = ...

local Tip = LibStub and LibStub("EverlookTooltip-1", true)
local CT = {}
ns.craftTip = CT

local STALE = 24 * 3600
local MAX_MATS = 6
local TIMES = " \195\151 "   -- " × "

local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  local okCall, a, b, c = pcall(fn, ...)
  if okCall then return a, b, c end
end
local function plain(v)
  if v == nil or (issecretvalue and issecretvalue(v)) then return nil end
  return v
end
local function num(v) v = plain(v); return type(v) == "number" and v or nil end
local function db() return ns.db and ns.db() end

local function craftAPI(v)
  local api = rawget(_G, "EverlookCraftAPI")
  if type(api) == "table" and (tonumber(api.version) or 0) >= (v or 7) then return api end
end

---------------------------------------------------------------------------------------------------------------------
-- Recipes: what makes an item

CT.gen = 0        -- bumped when your recipes may have changed (a profession window)
local index       -- { [item made] = { recipe rows } } from EverlookDB Crafting
local who         -- { [spell] = { me = { rank }, alts = { { name, class } } } }
local whoGen = -1

-- full: the recipe index too (a profession window can change a recipe's reagents); else only who knows what
function CT.reset(full)
  if full then index = nil end
  who = nil
  CT.gen = CT.gen + 1
end

local function buildIndex()
  local api = craftAPI(7)
  if not (api and api.allRecipes) then return nil end
  local rows = try(api.allRecipes)
  if type(rows) ~= "table" then return nil end
  local out = {}
  for _, r in ipairs(rows) do
    local id = num(r.creates)
    if id and id > 0 and type(r.mats) == "table" and #r.mats > 0 then
      local l = out[id]
      if not l then l = {}; out[id] = l end
      l[#l + 1] = r
    end
  end
  return out
end
function CT.index()
  if not index then index = buildIndex() or false end
  return index or nil
end

-- Which of your characters know which recipe: api.characters (you first) and each one's api.recipesOf.
local function buildWho()
  local api = craftAPI(6)
  if not (api and api.characters and api.recipesOf) then return nil end
  local out = {}
  for _, c in ipairs(try(api.characters) or {}) do
    local ranks = {}
    for _, p in ipairs(c.profs or {}) do ranks[p.skill] = num(p.rank) end
    for _, r in ipairs(try(api.recipesOf, c.key) or {}) do
      local s = num(r.spell)
      if s then
        local e = out[s]
        if not e then e = { alts = {} }; out[s] = e end
        if c.me then e.me = { rank = ranks[r.skill] }
        else e.alts[#e.alts + 1] = { name = c.name or "?", class = c.class } end
      end
    end
  end
  return out
end
local function whoOf(spell)
  if whoGen ~= CT.gen then who, whoGen = buildWho() or false, CT.gen end
  return who and who[spell] or nil
end

-- Your own skill in each profession EverlookDB Crafting has seen: { [skill line] = rank }, and whether it has seen you.
local function myRanks()
  local api = craftAPI(6)
  local out, seen = {}, false
  for _, c in ipairs(api and try(api.characters) or {}) do
    if c.me then
      seen = true
      for _, p in ipairs(c.profs or {}) do out[p.skill] = num(p.rank) end
    end
  end
  return out, seen
end

-- Whether the game says you have a profession (by name); nil when it can't tell.
local function haveProfession(name)
  if type(name) ~= "string" then return nil end
  if GetProfessions and GetProfessionInfo then
    local list = { try(GetProfessions) }
    local any = false
    for i = 1, 6 do
      local idx = list[i]
      if idx then
        any = true
        local n = try(GetProfessionInfo, idx)
        if n == name then return true end
      end
    end
    if any or #list == 0 then return false end
  end
  if GetNumSkillLines and GetSkillLineInfo then
    local n = try(GetNumSkillLines)
    if type(n) == "number" and n > 0 then
      for i = 1, n do
        if try(GetSkillLineInfo, i) == name then return true end
      end
      return false
    end
  end
  return nil
end

-- The recipe for an item: the one you know, else one an alt knows, else the one learned lowest.
-- { mats = { { item, n } }, yield, spell, skill, prof, learn, learnKnown } or nil.
function CT.recipe(id)
  local list = CT.index() and index[id]
  if list and #list > 0 then
    local best, bestRank
    for _, r in ipairs(list) do
      local w = whoOf(r.spell)
      local rank = (w and w.me) and 0 or (w and #w.alts > 0) and 1 or 2
      if not best or rank < bestRank or (rank == bestRank and (num(r.learn) or 0) < (num(best.learn) or 0)) then
        best, bestRank = r, rank
      end
    end
    return { mats = best.mats, yield = num(best.yield) or 1, spell = best.spell, skill = best.skill, prof = best.prof,
      learn = num(best.learn), learnKnown = best.learnKnown }
  end
  local d = db()
  local r = d and type(d.crafts) == "table" and d.crafts[id]
  if type(r) == "table" and type(r.mats) == "table" and #r.mats > 0 then
    return { mats = r.mats, yield = num(r.makes) or 1 }
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Prices

-- A reagent or item each: the cheaper of its lowest auction and a vendor. Returns copper, when the auction price was
-- seen (nil for a vendor price), and true when it is the vendor's.
function CT.priceOf(id)
  local it = ns.itemFor and ns.itemFor(id)
  local ah = it and num(it[1])
  if ah and ah <= 0 then ah = nil end
  local vend
  if ns.vendorPrice and ns.vendorPrice.of then vend = num((try(ns.vendorPrice.of, id))) end
  if not vend and ns.VENDORBUY then vend = num(ns.VENDORBUY[id]) end
  if vend and vend <= 0 then vend = nil end
  if vend and (not ah or vend <= ah) then return vend, nil, true end
  if ah then return ah, num(it[4]) or 0, false end
  return nil
end

local function itemName(id)
  local n = try(C_Item.GetItemNameByID, id)
  if not n and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
  return n
end
local function qualityHex(id)
  local q = try(C_Item.GetItemQualityByID, id)
  local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  if type(c) == "table" and c.r then return Tip.Hex({ c.r, c.g, c.b }) end
  return Tip.Hex({ 1, 1, 1 })
end
local function countText(n)
  if n == math.floor(n) then return tostring(n) end
  return ("%.1f"):format(n)
end

---------------------------------------------------------------------------------------------------------------------
-- The lines

-- sub-headers inside the section ("Made from", "Craft to sell"): the soft note blue, so they read as headings
local function sub() return Tip.COLOR.note end

-- Builds the rows (as { method, label, value, opt }) for an item, whether it showed who can make it, and whether the
-- rows may be kept (every name was loaded).
function CT.build(id)
  local r = CT.recipe(id)
  if not r then return nil end
  local rows, keep = {}, true
  local function add(m, label, value, opt) rows[#rows + 1] = { m, label, value, opt or {} } end
  local yield = (r.yield and r.yield > 0) and r.yield or 1

  -- reagents, most expensive first
  local mats, total, missing, oldest = {}, 0, 0, nil
  for _, m in ipairs(r.mats) do
    local mid, n = num(m[1]), num(m[2]) or 1
    if mid then
      local each, at, vendor = CT.priceOf(mid)
      if at and at > 0 and (not oldest or at < oldest) then oldest = at end
      local name = itemName(mid)
      if not name then keep = false end
      mats[#mats + 1] = { id = mid, n = n, each = each, cost = each and each * n or nil, vendor = vendor, name = name }
      if each then total = total + each * n else missing = missing + 1 end
    end
  end
  table.sort(mats, function(a, b)
    if (a.cost ~= nil) ~= (b.cost ~= nil) then return a.cost ~= nil end
    if a.cost and a.cost ~= b.cost then return a.cost > b.cost end
    return a.id < b.id
  end)
  local matsOld = oldest ~= nil and time() - oldest >= STALE
  add("Line", "Made from", nil, { labelColor = sub(), note = yield ~= 1 and ("per craft, makes " .. countText(yield)) or nil })
  local shown = #mats <= MAX_MATS + 1 and #mats or MAX_MATS
  local W = Tip.Hex(Tip.COLOR.value)
  for i = 1, shown do
    local m = mats[i]
    local okI, icon = pcall(C_Item.GetItemIconByID, m.id)
    local label = ((okI and icon) and ("|T" .. icon .. ":0|t ") or "") .. W .. countText(m.n) .. "|r" .. TIMES
      .. qualityHex(m.id) .. (m.name or ("item " .. m.id)) .. "|r"
    local note
    if m.vendor then
      note = m.n ~= 1 and ("vendor, " .. Tip.Money(m.each) .. " each") or "vendor"
    elseif m.each and m.n ~= 1 then
      note = Tip.Money(m.each) .. " each"
    end
    add("Detail", label, m.cost and Tip.Money(m.cost) or "no price",
      { always = true, note = note, stale = (not m.cost) or (matsOld and not m.vendor) })
  end
  if #mats > shown then
    local rest, restMissing = 0, false
    for i = shown + 1, #mats do
      if mats[i].cost then rest = rest + mats[i].cost else restMissing = true end
    end
    add("Detail", "+" .. (#mats - shown) .. " more", (rest > 0 and not restMissing) and Tip.Money(rest) or nil,
      { always = true, labelColor = Tip.COLOR.note })
  end

  -- buy or make, per item
  local make = missing == 0 and math.floor(total / yield + 0.5) or nil
  local buy, buyAt, buyVendor = CT.priceOf(id)
  local buyOld = buyAt ~= nil and buyAt > 0 and time() - buyAt >= STALE
  if buyAt and buyAt > 0 and (not oldest or buyAt < oldest) then oldest = buyAt end
  -- the short tooltip's rows (CT.lines with brief)
  local brief = {}
  local function short(row) brief[#brief + 1] = row end
  if buy then
    add("Line", "Buy ready-made", Tip.Money(buy), { note = buyVendor and "each, vendor" or "each", stale = buyOld })
  end
  if make then
    add("Line", "Make it", Tip.Money(make), { note = "each", stale = matsOld })
  else
    add("Line", "Make it", missing .. (missing == 1 and " reagent" or " reagents") .. " unpriced", { stale = true })
  end
  short(rows[#rows])

  -- who can make it (EverlookDB Crafting)
  local whoShown = false
  local whoRows = {}
  local function whoAdd(m, label, value, opt) whoRows[#whoRows + 1] = { m, label, value, opt or {} } end
  local canMake = nil   -- nil: not known
  if r.spell and craftAPI(6) then
    whoShown = true
    local w = whoOf(r.spell)
    local ranks, seenMe = myRanks()
    local prof = r.prof or "?"
    local learnAt = r.learn and ((r.learnKnown == false and "about " or "") .. r.learn) or nil
    if w and w.me then
      canMake = true
      whoAdd("Line", "You", "learned", { tone = "good", note = w.me.rank and (prof .. " " .. w.me.rank) or prof })
    else
      local rank = ranks[r.skill]
      local has = rank ~= nil or haveProfession(r.prof)
      if has == nil and not seenMe then
        whoAdd("Line", "You", "not known yet", { stale = true, note = "open " .. prof .. " once" })
      else
        local note = rank and (prof .. " " .. rank) or prof
        if learnAt then note = note .. ", learn at " .. learnAt end
        whoAdd("Line", "You", "not learned", { tone = "bad", note = note })
      end
    end
    if w and #w.alts > 0 then
      canMake = true
      local names = {}
      for i, a in ipairs(w.alts) do names[i] = Tip.ClassName(a.name, a.class) end
      whoAdd("Line", #w.alts == 1 and "Your alt can make it" or "Your alts can make it", Tip.Names(names, 4))
    end
    local api = craftAPI(2)
    local guild = api and api.guildKnows and try(api.guildKnows, r.spell)
    if type(guild) == "table" and #guild > 0 then
      whoAdd("Line", "Guild can make this", Tip.Names(guild, 4))
    end
    if canMake == nil then canMake = false end
  end

  -- the verdict right under the two options
  local makingSaves = false
  if buy and make then
    local diff = buy - make
    local stale = buyOld or matsOld
    if diff > 0 then
      makingSaves = true
      -- cheaper to make, but none of you can make it: the reason on the same line
      add("Line", "Making saves", Tip.Money(diff), { note = canMake == false and "each, once learned" or "each",
        tone = not stale and canMake ~= false and "good" or nil, stale = stale })
    elseif diff < 0 then
      add("Line", "Buying saves", Tip.Money(-diff), { note = "each", tone = not stale and "good" or nil, stale = stale })
    else
      add("Line", "Same cost either way", "", {})
    end
    short(rows[#rows])
  end

  for _, row in ipairs(whoRows) do rows[#rows + 1] = row end
  -- who can make it, in the short tooltip only when making saves and you can't: the first of your alts or the guild
  if makingSaves then
    local meKnows = false
    for _, row in ipairs(whoRows) do if row[2] == "You" and row[3] == "learned" then meKnows = true end end
    if not meKnows then
      for _, row in ipairs(whoRows) do
        if row[2] ~= "You" then short(row); break end
      end
    end
  end

  -- selling what you make: the lowest auction after the cut, minus making it
  if make and ns.craftProfit then
    local profit, pold = ns.craftProfit(id, make, oldest)
    if profit then
      local cut = tostring(ns.houseOrFaction and ns.houseOrFaction() or ""):match("%-Neutral$") and 15 or 5
      add("Line", "Craft to sell", nil, { labelColor = sub() })
      add("Line", "Sells on AH for", Tip.Money(profit + make), { note = "each, after " .. cut .. "% cut", stale = pold })
      add("Line", profit >= 0 and "Crafting earns" or "Crafting loses", Tip.Money(profit, { sign = true }),
        { note = "each", stale = pold, tone = profit > 0 and "good" or profit < 0 and "bad" or nil })
      if profit > 0 then short(rows[#rows]) end
    end
  end
  if oldest and time() - oldest >= STALE then
    add("Detail", "Prices " .. (ns.oldText and ns.oldText(oldest) or "old"), nil, { always = true })
  end
  return rows, whoShown, keep, brief
end

-- The rows kept per item until a price, the house, your recipes or the minute change.
local cache = {}
local function stamp()
  local at = ns.pricesAt and (try(ns.pricesAt)) or 0
  local hk = ns.houseOrFaction and ns.houseOrFaction() or ""
  return (ns.priceGen or 0) .. ":" .. tostring(at) .. ":" .. tostring(hk) .. ":" .. CT.gen .. ":" .. math.floor(time() / 60)
end
CT.cache = cache

CT.whoFor = nil   -- the item whose who-can-make lines this addon drew on the tooltip being built

-- The section's lines for one tooltip (called by EverlookDBAuctions.lua's craft contribution); brief: the short
-- tooltip's.
function CT.lines(t, id, brief)
  CT.whoFor = nil
  if not (Tip and id) then return end
  CT.wrapCrafting()
  local s = stamp()
  local c = cache[id]
  if not c or c.stamp ~= s then
    local rows, whoShown, keep, short = CT.build(id)
    c = { stamp = s, rows = rows, who = whoShown, brief = short }
    if keep ~= false then cache[id] = c else cache[id] = nil end
  end
  if not c.rows then return end
  if c.who then CT.whoFor = id end
  if brief then
    for _, row in ipairs(c.brief or {}) do t[row[1]](t, row[2], row[3], row[4]) end
    if t.More then t:More() end
    return
  end
  for _, row in ipairs(c.rows) do t[row[1]](t, row[2], row[3], row[4]) end
end

-- EverlookDB Crafting's contribution without its who-can-make lines on an item whose lines this addon drew: those
-- labels and the indented rows under them (each alt's skill) are dropped; everything else (Used in, Skill-up route,
-- recipes) passes through unchanged.
local DROP = { ["You can make this"] = true, ["Your alt can make this"] = true, ["Your alts can make this"] = true,
  ["Guild can make this"] = true }
CT.DROP = DROP
function CT.filterSink(t)
  local skipping = false
  local p = {}
  function p:Line(label, ...)
    skipping = DROP[label] == true
    if not skipping then return t:Line(label, ...) end
  end
  function p:Detail(...) if not skipping then return t:Detail(...) end end
  function p:Text(...) skipping = false; return t:Text(...) end
  function p:List(...) if not skipping then return t:List(...) end end
  return setmetatable(p, { __index = t })
end
function CT.wrapCrafting()
  local list = Tip and Tip.contrib and Tip.contrib.item
  if not list then return end
  for _, spec in ipairs(list) do
    if spec.id == "EverlookDBCrafting.crafting" and not spec.eahFiltered then
      local orig = spec.add
      spec.eahFiltered = true
      spec.add = function(t, ctx)
        if ctx and ctx.id and CT.whoFor == ctx.id then return orig(CT.filterSink(t), ctx) end
        return orig(t, ctx)
      end
    end
  end
end

-- A profession window can change your recipes (who knows what) and the reagents (the index). The index is built
-- right after login and after a profession window opens (about 20 ms, once), never on a hover; a craft only makes the
-- small who-knows-what list be read again.
if CreateFrame then
  local f = CreateFrame("Frame")
  for _, e in ipairs({ "PLAYER_LOGIN", "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "SKILL_LINES_CHANGED" }) do
    pcall(f.RegisterEvent, f, e)
  end
  local queued, full
  f:SetScript("OnEvent", function(_, e)
    if e == "PLAYER_LOGIN" or e == "TRADE_SKILL_SHOW" then full = true end
    if queued then return end
    queued = true
    C_Timer.After(e == "PLAYER_LOGIN" and 5 or 2, function()
      local rebuild = full
      queued, full = nil, nil
      CT.reset(rebuild)
      if rebuild then pcall(CT.index) end
    end)
  end)
end
