-- EverlookDB Auctions: Raid kit. A page of the main window (Hub.lua) with the consumables for one raid night and what
-- they cost at your auction house.
--   Inputs   class and spec (yours to start with), the raid (WoW Forever's three, RaidKitData.lua), hours, boss pulls,
--            deaths and a protection potion (fire for Onyxia's Lair; none elsewhere until Blizzard says what hits there).
--   Picks    per buff slot the item worth most to the spec at 60: the Consumables planner's catalog and stacking rules
--            (RaidKitData.lua, from tools/consumables_lua.py) scored with the spec's level-60 group weights
--            (UpgradesData.lua), as everlookdb.com's planner scores them. Two buffs that can't be up together never
--            both make the list; an item with fewer than MIN_LISTINGS auctions in the last scan is left out and the
--            next best for its slot takes its place.
--   Counts   elixirs, food, scrolls, drinks and stones or oils: enough to keep them up for the hours; a flask (one, the
--            strongest): the same; a death costs one more of each elixir, food, scroll and drink (a flask, stone or oil
--            stays). Potions share one 2-minute cooldown: POTIONS_PER_PULL uses a boss pull; a protection potion (one
--            at a time) takes the first of each pull, the spec's own potion (armor for tanks, rage, mana, else healing
--            for a bad moment, one a pull) the rest.
--   Rows     tick what you have; a click searches the item in Search (Back comes here); Copy shopping list gives the
--            unticked rows as text the Shopping lists' paste reads.
--   Yours    the x on a row takes it off, a click on its count changes it, the box under the list adds any item (its
--            name, or Shift-click it); saved per raid, class and spec (RK.edits), Reset to suggested drops them.
-- Nothing here buys, opens by itself or reads the combat log.
local ADDON, ns = ...
local EUI = LibStub and LibStub("EverlookUI-1", true)

local RK = {}
ns.raidKit = RK

RK.DEFAULTS = { hours = 2, pulls = 10, deaths = 2 }
RK.MIN_LISTINGS = 5        -- fewer auctions than this in the last scan: too thin to count on
RK.POTIONS_PER_PULL = 2    -- a boss pull of a few minutes: a potion at the pull and one 2 minutes in (the shared cooldown)
RK.WORTH = 0.1             -- a buff worth less than this share of the spec's best single buff is left out (as the planner)
RK.TICK_HOURS = 16         -- ticks are for one raid night: forgotten after this many hours
RK.SCHOOLS = { "none", "fire", "frost", "nature", "shadow", "arcane" }
RK.SCHOOL_NAME = { none = "None", fire = "Fire", frost = "Frost", nature = "Nature", shadow = "Shadow", arcane = "Arcane" }
local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
-- lost on death (a flask, stone or oil stays)
RK.LOST_ON_DEATH = { elixir = true, food = true, scroll = true, other = true }
-- the main list's slots; "other" (drinks like rum) only for tanks, as an extra for everyone else
local MAIN = { flask = true, elixir = true, food = true, scroll = true, weapon = true }
local KIND_NAME = { flask = "Flask", elixir = "Elixir", food = "Food", scroll = "Scroll", weapon = "Stone or oil",
  other = "Drink", zanza = "Zanza" }
local POTION_CD, RUNE_CD = 4, 1153
local HEALTH_PER_STA, MANA_PER_INT = 15, 15
local WEAPON_SPEED = 2.8
-- in a group a party buff replaces these scrolls (Power Word: Fortitude, Arcane Intellect, Divine Spirit)
local GROUP_REPLACED = { sta = true, int = true, spi = true }

local function data() return ns.RAIDKIT_DATA or { raids = {}, items = {}, protection = {}, zoneRaids = {} } end
local function db() return ns.db and ns.db() end

---------------------------------------------------------------------------------------------------------------------
-- The catalog (no frames: tests/run.py uses these directly)

local function parsePairs(text)
  local out = {}
  for k, v in tostring(text or ""):gmatch("([%w_]+)=([-%d%.]+)") do out[#out + 1] = { k, tonumber(v) } end
  return out
end

-- An item of the catalog, unpacked once: { id, kind, dur, spell, pf, stats, restore, keys, cd, cdl, w, zone }.
local cache = {}
function RK.item(id)
  if cache[id] ~= nil then return cache[id] or nil end
  local d = data().items[id]
  if not d then cache[id] = false; return nil end
  local it = { id = id, kind = d.k, dur = d.d or 0, spell = d.sp, pf = d.pf or false, stats = parsePairs(d.s),
    restore = parsePairs(d.r), keys = {}, cd = d.cd, cdl = d.cdl or 0, w = d.w, zone = d.zone and parsePairs(d.zone) or nil }
  for k in tostring(d.key or ""):gmatch("[^,]+") do it.keys[k] = true end
  cache[id] = it
  return it
end
function RK.forget() cache = {} end

function RK.raids() return data().raids end
function RK.raid(id)
  for _, r in ipairs(data().raids) do if r.id == id then return r end end
  return data().raids[1]
end
-- The protection potion a raid starts with: fire for Onyxia's Lair, none where Blizzard hasn't said.
function RK.defaultProtection(raidID)
  local r = RK.raid(raidID)
  return r and r.prot or "none"
end

-- Whether two buffs can't be up together (the planner's rules, consumables.rs `conflicts`).
function RK.conflicts(a, b)
  if a.spell == b.spell then return true end
  if a.kind == b.kind and (a.kind == "flask" or a.kind == "zanza" or a.kind == "food" or a.kind == "weapon") then return true end
  if a.cd and a.cd == b.cd and a.cdl >= math.min(a.dur, b.dur) then return true end
  if a.kind ~= b.kind then return false end
  for k in pairs(a.keys) do if b.keys[k] then return true end end
  return false
end

-- Whether a stone or oil fits a main-hand weapon of the given subclass (nil: unknown, fits).
function RK.fitsWeapon(it, sub)
  if it.kind ~= "weapon" or not it.w or it.w == 0 or not sub then return true end
  return math.floor(it.w / 2 ^ sub) % 2 == 1
end

---------------------------------------------------------------------------------------------------------------------
-- Who: the spec's level-60 group weights, as the planner adjusts them (consumables.rs `Who::new`)

local function unpackW(w)
  if type(w) == "table" then return w end
  local out = {}
  for k, v in tostring(w or ""):gmatch("([%w_]+)=([^/,]+)") do out[k] = tonumber(v) end
  return out
end

-- The spec (UpgradesData.lua) and its level-60 group bracket.
local function specOf(class, key)
  local c = ns.UP_DATA and ns.UP_DATA.classes and ns.UP_DATA.classes[class]
  for _, s in ipairs(c and c.specs or {}) do if s.key == key then return s end end
end
local function bracket60(spec)
  local pick
  for _, b in ipairs(spec.brackets or {}) do
    if b.upTo >= 60 and (b.scenario == "group" or not pick) then
      if b.scenario == "group" then return b end
      pick = pick or b
    end
  end
  return pick or (spec.brackets and spec.brackets[#spec.brackets])
end

function RK.who(class, key, raidID)
  local spec = specOf(class, key)
  if not spec then return nil end
  local br = bracket60(spec)
  local w = {}
  for k, v in pairs(unpackW(br and br.w)) do w[k] = v end
  local role = spec.role or "melee"
  -- tanks: survival plus half the threat, the threat's best attribute scaled to Stamina's worth
  local tps = br and br.tps and unpackW(br.tps)
  if role == "tank" and tps then
    local best = math.max(tps.str or 0, tps.agi or 0, tps.ap or 0)
    local sta = w.sta or 0
    if best > 0 and sta > 0 then
      for k, v in pairs(tps) do w[k] = (w[k] or 0) + 0.5 * v * sta / best end
    end
  end
  if role == "melee" or role == "ranged" or role == "tank" then
    local best = math.max(w.str or 0, w.agi or 0)
    local noMana = class == "WARRIOR" or class == "ROGUE" or (class == "DRUID" and (key == "feral" or key == "bear"))
    for k, cap in pairs({ int = 0.5, spi = 0.25, mp5 = 1 }) do
      if w[k] then w[k] = noMana and 0 or math.min(w[k], cap * best) end
    end
    if role ~= "tank" and best > 0 then w.sta = math.max(w.sta or 0, 0.1 * best) end
  end
  local ratings = ns.UP_DATA and ns.UP_DATA.ratings or {}
  local swing = WEAPON_SPEED
  if class == "DRUID" and key == "feral" then swing = 1.0 elseif class == "DRUID" and key == "bear" then swing = 2.5 end
  return { class = class, spec = key, role = role, w = w, ratings = ratings, swing = swing,
    inZone = data().zoneRaids[raidID] and true or false }
end

-- What one buff is worth to `who` (0: nothing it wants).
function RK.value(who, it)
  if it.kind == "weapon" and who.role == "ranged" then return 0 end
  for _, s in ipairs(it.stats) do
    if it.kind == "scroll" and GROUP_REPLACED[s[1]] then return 0 end
  end
  local physical = who.role ~= "caster" and who.role ~= "healer"
  local w, r = who.w, who.ratings
  local function wt(k) return w[k] or 0 end
  local function rating(k) return r[k] or 0 end
  local function one(s, a)
    if s == "crit_pct" then return physical and a * rating("crit") * wt("crit") or 0 end
    if s == "melee_crit_pct" then return (physical and who.role ~= "ranged") and a * rating("crit") * wt("crit") or 0 end
    if s == "spell_crit_pct" then return (not physical) and a * rating("crit") * wt("crit") or 0 end
    if s == "hit_pct" then return physical and a * rating("hit") * wt("hit") or 0 end
    if s == "spell_hit_pct" then return (not physical) and a * rating("hit") * wt("hit") or 0 end
    if s == "haste_pct" then return a * rating("haste") * wt("haste") end
    if s == "exp_pct" then return (physical and who.role ~= "ranged") and a * rating("exp") * wt("exp") or 0 end
    if s == "dodge_pct" then return a * rating("dodge") * wt("dodge") end
    if s == "parry_pct" then return a * rating("parry") * wt("parry") end
    if s == "health" then return a / HEALTH_PER_STA * wt("sta") end
    if s == "mana" then return (physical and 0.5 or 1) * a / MANA_PER_INT * wt("int") end
    if s == "wdmg" then return who.role ~= "ranged" and a / who.swing * wt("mhdps") or 0 end
    return a * wt(s)
  end
  local v = 0
  for _, s in ipairs(it.stats) do v = v + one(s[1], s[2]) end
  if it.zone and who.inZone then
    for _, s in ipairs(it.zone) do v = v + one(s[1], s[2]) end
  end
  return v
end

---------------------------------------------------------------------------------------------------------------------
-- Picking and counting

-- Whether only a quest hands an item out (the planner's flag in ConsumablesData.lua): never on the auction house.
function RK.questOnly(id)
  local c = ns.CONSUMABLES and ns.CONSUMABLES.items and ns.CONSUMABLES.items[id]
  return c and tostring(c[2]):find("q", 1, true) ~= nil or false
end
-- Without a scan: only what the planner has picked for someone (the catalog also has other seasons' and holiday
-- items that WoW Forever's auction houses don't list).
function RK.known(id)
  return ns.CONSUMABLES and ns.CONSUMABLES.items and ns.CONSUMABLES.items[id] ~= nil or false
end

-- A class may use it (the catalog's class limit; Consumables.lua reads it).
function RK.usable(id, class)
  local C = ns.consumables
  if C and C.usable then return C.usable(id, class) end
  return true
end

-- The buffs: per slot the one worth most, no two in conflict, and one flask (the strongest, however small); drinks
-- (the extras' rum) however small too.
-- thin(id): too few auctions (left out, the next best takes its place; nil: no scan, then only known items);
-- fits(it): a stone or oil fits the weapon. Returns the picks (best first) and the items left out for a thin market
-- (those that would have been picked).
function RK.pickBuffs(who, thin, fits)
  local cands, top = {}, 0
  for id in pairs(data().items) do
    local it = RK.item(id)
    if it and not it.pf and it.kind ~= "zanza" and not RK.questOnly(id) and (thin or RK.known(id)) and (not fits or fits(it))
      and RK.usable(id, who.class) then
      local v = RK.value(who, it)
      if v > 0 then
        cands[#cands + 1] = { it = it, v = v }
        if v > top then top = v end
      end
    end
  end
  table.sort(cands, function(a, b) if a.v ~= b.v then return a.v > b.v end return a.it.id < b.it.id end)
  local function greedy(skip)
    local out = {}
    for _, c in ipairs(cands) do
      if (c.v >= RK.WORTH * top or c.it.kind == "flask" or c.it.kind == "other") and not (skip and skip(c.it.id)) then
        local ok = true
        for _, p in ipairs(out) do if RK.conflicts(p.it, c.it) then ok = false; break end end
        if ok then out[#out + 1] = c end
      end
    end
    return out
  end
  local picks = greedy(thin)
  local missed = {}
  if thin then
    local have = {}
    for _, p in ipairs(picks) do have[p.it.id] = true end
    for _, p in ipairs(greedy(nil)) do
      if not have[p.it.id] and thin(p.it.id) then missed[#missed + 1] = p.it.id end
    end
  end
  return picks, missed
end

-- How many of a buff for `hours` and `deaths`: enough to keep it up, and one more per death for what a death takes.
function RK.count(it, hours, deaths)
  local secs = math.max(0, tonumber(hours) or RK.DEFAULTS.hours) * 3600
  local n = it.dur > 0 and math.ceil(secs / it.dur) or 0
  if secs > 0 then n = math.max(1, n) end
  local extra = RK.LOST_ON_DEATH[it.kind] and math.max(0, math.floor(tonumber(deaths) or 0)) or 0
  return n + extra, n, extra
end

-- What a spec wants from the potion cooldown, best first (consumables.rs `fight_wants`, without energy: no potion
-- gives it).
function RK.potionWants(who)
  local v = {}
  if who.role == "tank" then v[#v + 1] = "armor" end
  if who.class == "WARRIOR" or (who.class == "DRUID" and who.spec == "bear") then v[#v + 1] = "rage" end
  local c = who.class
  if c == "MAGE" or c == "PRIEST" or c == "WARLOCK" or c == "HUNTER" or c == "PALADIN" or c == "SHAMAN"
    or (c == "DRUID" and (who.role == "caster" or who.role == "healer")) then v[#v + 1] = "mana" end
  v[#v + 1] = "health"
  return v
end

local function gives(it, want)
  local n = 0
  for _, s in ipairs(want == "armor" and it.stats or it.restore) do
    if s[1] == want then n = n + s[2] end
  end
  return n
end

-- The best item of a shared cooldown for a want: the most it gives, thin markets left out. Returns item, want.
function RK.bestFor(cd, wants, thin, class)
  for _, want in ipairs(wants) do
    local list = {}
    for id in pairs(data().items) do
      local it = RK.item(id)
      if it and it.pf and it.cd == cd and gives(it, want) > 0 and not RK.questOnly(id) and (thin or RK.known(id))
        and RK.usable(id, class) then
        list[#list + 1] = it
      end
    end
    table.sort(list, function(a, b)
      local x, y = gives(a, want), gives(b, want)
      if x ~= y then return x > y end
      return a.id < b.id
    end)
    for _, it in ipairs(list) do
      if not (thin and thin(it.id)) then return it, want end
    end
  end
end

-- The protection potion of a school: the strongest without a thin market. Returns the id, and the strongest one when
-- it was left out for that.
function RK.protection(school, thin)
  local list = data().protection[school or "none"]
  if not list then return nil end
  for _, id in ipairs(list) do
    if not (thin and thin(id)) then return id, (id ~= list[1]) and list[1] or nil end
  end
  return nil, list[1]
end

local function plural(n, one, many) return n == 1 and one or (many or (one .. "s")) end
local function hoursText(h) return (h == math.floor(h) and tostring(h) or string.format("%.1f", h)) .. " h" end
local function durText(s)
  if s >= 3600 and s % 3600 == 0 then return (s / 3600) .. " h" end
  return math.floor(s / 60 + 0.5) .. " min"
end

-- The kit. o = { class, spec, raid, hours, pulls, deaths, prot, thin(id), fits(it) }. Returns
-- { main = rows, extras = rows, left = { ids left out for a thin market }, protMissing = id or nil, who }; a row is
-- { id, n, kind, slot, why }.
function RK.plan(o)
  local who = RK.who(o.class, o.spec, o.raid)
  local out = { main = {}, extras = {}, left = {}, who = who }
  if not who then return out end
  local hours = math.max(0, tonumber(o.hours) or RK.DEFAULTS.hours)
  local pulls = math.max(0, math.floor(tonumber(o.pulls) or RK.DEFAULTS.pulls))
  local deaths = math.max(0, math.floor(tonumber(o.deaths) or RK.DEFAULTS.deaths))
  local picks, missed = RK.pickBuffs(who, o.thin, o.fits)
  for _, id in ipairs(missed) do out.left[#out.left + 1] = id end
  local order = { flask = 1, elixir = 2, food = 3, scroll = 4, weapon = 5, other = 6 }
  table.sort(picks, function(a, b)
    local x, y = order[a.it.kind] or 9, order[b.it.kind] or 9
    if x ~= y then return x < y end
    if a.v ~= b.v then return a.v > b.v end
    return a.it.id < b.it.id
  end)
  for _, p in ipairs(picks) do
    local it = p.it
    local n, keep, extra = RK.count(it, hours, deaths)
    local why = ("%s, %s each: %d for %s"):format(KIND_NAME[it.kind] or "Buff", durText(it.dur), keep, hoursText(hours))
    if extra > 0 then why = why .. (" + %d for %s"):format(extra, plural(extra, "death")) end
    local row = { id = it.id, n = n, kind = it.kind, slot = KIND_NAME[it.kind], why = why, value = p.v }
    if MAIN[it.kind] or (it.kind == "other" and who.role == "tank") then
      out.main[#out.main + 1] = row
    else
      out.extras[#out.extras + 1] = row
    end
  end
  -- potions: one shared 2-minute cooldown
  local uses = RK.POTIONS_PER_PULL
  if o.prot and o.prot ~= "none" then
    local id, strongest = RK.protection(o.prot, o.thin)
    if id then
      uses = uses - 1
      out.main[#out.main + 1] = { id = id, n = pulls, kind = "protection", slot = "Protection potion",
        why = ("%s protection: one a pull, %d %s"):format(RK.SCHOOL_NAME[o.prot] or o.prot, pulls, plural(pulls, "pull")) }
    end
    if strongest then out.protMissing = strongest end
  end
  local pot, want = RK.bestFor(POTION_CD, RK.potionWants(who), o.thin, who.class)
  if pot and uses > 0 then
    local each = want == "health" and 1 or uses
    out.main[#out.main + 1] = { id = pot.id, n = pulls * each, kind = "potion", slot = "Potion",
      why = want == "health" and ("Potion for a bad moment: one a pull, %d %s"):format(pulls, plural(pulls, "pull"))
        or ("Potion: %d a pull (they share a 2-minute cooldown), %d %s"):format(each, pulls, plural(pulls, "pull")) }
  end
  -- extras: healing potions for a bad pull when the spec's own potion is another; a rune for mana users
  if want ~= "health" then
    local heal = RK.bestFor(POTION_CD, { "health" }, o.thin, who.class)
    if heal and pulls > 0 then
      local n = math.ceil(pulls / 2)
      out.extras[#out.extras + 1] = { id = heal.id, n = n, kind = "potion", slot = "Potion",
        why = ("Healing potion for a bad pull: one every second pull, %d"):format(n) }
    end
  end
  if want == "mana" or (pot and gives(pot, "mana") > 0) then
    local rune = RK.bestFor(RUNE_CD, { "mana" }, o.thin, who.class)
    if rune and pulls > 0 then
      out.extras[#out.extras + 1] = { id = rune.id, n = pulls, kind = "rune", slot = "Rune",
        why = ("Rune: its own cooldown, one a pull, %d %s"):format(pulls, plural(pulls, "pull")) }
    end
  end
  return out
end

-- The cost of rows: copper of the priced ones (ticked ones left out) and how many have no price.
function RK.total(rows, priceOf, ticked)
  local total, unpriced = 0, 0
  for _, r in ipairs(rows) do
    if r.n > 0 and not (ticked and ticked[r.id]) then
      local p = priceOf(r.id)
      if p then total = total + p * r.n else unpriced = unpriced + 1 end
    end
  end
  return total, unpriced
end

-- The rows as text the Shopping lists' paste reads: "# name", then "4 Elixir of the Mongoose #13452" per unticked row.
function RK.copyText(title, plan, nameOf, ticked)
  local lines = {}
  local function add(head, rows)
    local any = false
    for _, r in ipairs(rows) do
      if r.n > 0 and not (ticked and ticked[r.id]) then
        if not any then lines[#lines + 1] = "# " .. head; any = true end
        lines[#lines + 1] = ("%d %s #%d"):format(r.n, nameOf(r.id) or ("item " .. r.id), r.id)
      end
    end
  end
  add(title, plan.main)
  add(title .. " (extras)", plan.extras)
  return table.concat(lines, "\n")
end

-- The search for an item in Search: its exact name.
function RK.query(name)
  return ('name is "%s"'):format((tostring(name or ""):gsub('"', "")))
end

-- Too few auctions in the last scan (nil when there is no scan at all: nothing is thin then).
function RK.thinFrom(itemFor, scanned)
  if not scanned then return nil end
  return function(id)
    local it = itemFor(id)
    return not it or (tonumber(it[3]) or 0) < RK.MIN_LISTINGS
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Settings and who it is for

function RK.settings()
  local d = db()
  if not d then return {} end
  d.raidKit = d.raidKit or {}
  local s = d.raidKit
  s.prot = s.prot or {}
  s.ticks = s.ticks or {}
  return s
end

-- The ticks of this raid night (older ones forgotten).
function RK.ticked(now)
  local s = RK.settings()
  local out = {}
  now = now or time()
  for id, t in pairs(s.ticks or {}) do
    if type(t) == "number" and now - t < RK.TICK_HOURS * 3600 then out[id] = true else s.ticks[id] = nil end
  end
  return out
end
function RK.setTick(id, on, now)
  local s = RK.settings()
  s.ticks[id] = on and (now or time()) or nil
end

-- The specs the planner has for a class (as Consumables lists them).
function RK.specs(class)
  if ns.consumables and ns.consumables.specs then
    local l = ns.consumables.specs(class)
    if #l > 0 then return l end
  end
  local out = {}
  local c = ns.UP_DATA and ns.UP_DATA.classes and ns.UP_DATA.classes[class]
  for _, s in ipairs(c and c.specs or {}) do
    if not s.build then out[#out + 1] = { key = s.key, name = s.name } end
  end
  return out
end

-- The player's class and the spec picked for them (Gear upgrades), else the class's first.
function RK.mine()
  local class = UnitClass and select(2, UnitClass("player")) or "WARRIOR"
  local spec
  local C = ns.upChars
  local key = C and C.meKey and C.meKey()
  local shown = key and C.shown and C.shown(key)
  if type(shown) == "string" then spec = shown end
  if not spec and ns.upgradesView and ns.upgradesView.spec then
    local okS, s = pcall(ns.upgradesView.spec)
    if okS and type(s) == "table" then spec = s.key end
  end
  local specs = RK.specs(class)
  local ok = false
  for _, s in ipairs(specs) do if s.key == spec then ok = true end end
  if not ok then spec = specs[1] and specs[1].key end
  return class, spec
end

-- The inputs now: { class, spec, raid, hours, pulls, deaths, prot }.
local P = {}
RK.state = P
function RK.inputs()
  local s = RK.settings()
  if not P.class then P.class, P.spec = RK.mine() end
  local raid = RK.raid(s.raid)
  return {
    class = P.class, spec = P.spec, raid = raid and raid.id,
    hours = s.hours or RK.DEFAULTS.hours, pulls = s.pulls or RK.DEFAULTS.pulls, deaths = s.deaths or RK.DEFAULTS.deaths,
    prot = (raid and s.prot[raid.id]) or RK.defaultProtection(raid and raid.id),
  }
end

-- The main-hand weapon's subclass (for a stone or oil that fits it), when the kit is for your own class.
local function mainHandSub(class)
  if not (UnitClass and select(2, UnitClass("player")) == class) then return nil end
  local id = GetInventoryItemID and GetInventoryItemID("player", 16)
  if not (id and C_Item and C_Item.GetItemInfoInstant) then return nil end
  local okI, _, _, _, _, _, classID, subID = pcall(C_Item.GetItemInfoInstant, id)
  if okI and classID == 2 then return subID end
end

local function scanned() return ns.pricesAt and ns.pricesAt() ~= nil end
local function itemFor(id) return ns.itemFor and ns.itemFor(id) end
function RK.price(id)
  local it = itemFor(id)
  return it and it[1] and it[1] > 0 and it[1] or nil
end

---------------------------------------------------------------------------------------------------------------------
-- Your own kits: per raid, class and spec, what you took off, the counts you changed and the items you added (saved in
-- db.raidKit.kits[key] = { removed = { [id] = true }, counts = { [id] = n }, added = { { id, n } } }).

function RK.kitKey(i) return ("%s:%s:%s"):format(tostring(i.raid), tostring(i.class), tostring(i.spec)) end

-- The edits for the inputs i (nil when there are none and make is false).
function RK.edits(i, make)
  local s = RK.settings()
  s.kits = s.kits or {}
  local key = RK.kitKey(i)
  local e = s.kits[key]
  if not e and make then
    e = { removed = {}, counts = {}, added = {} }
    s.kits[key] = e
  end
  if e then e.removed, e.counts, e.added = e.removed or {}, e.counts or {}, e.added or {} end
  return e
end

-- How many changes a kit has: items taken off, counts changed, items added.
function RK.changes(e)
  if not e then return 0 end
  local n = 0
  for _ in pairs(e.removed or {}) do n = n + 1 end
  for _ in pairs(e.counts or {}) do n = n + 1 end
  return n + #(e.added or {})
end

-- The suggested plan with your edits on it: removed rows go, changed counts apply, added items join the main list
-- (row.mine = true). Sets plan.changes.
function RK.applyEdits(plan, e)
  plan.changes = RK.changes(e)
  if not e then return plan end
  local have = {}
  for _, sec in ipairs({ "main", "extras" }) do
    local keep = {}
    for _, r in ipairs(plan[sec]) do
      if not e.removed[r.id] then
        local n = tonumber(e.counts[r.id])
        if n then r.n, r.edited = n, true end
        keep[#keep + 1] = r
        have[r.id] = true
      end
    end
    plan[sec] = keep
  end
  for _, a in ipairs(e.added) do
    local id, n = tonumber(a[1]), tonumber(a[2]) or 1
    if id and not have[id] and not e.removed[id] then
      have[id] = true
      plan.main[#plan.main + 1] = { id = id, n = n, kind = "added", slot = "Yours", why = "Added by you", mine = true }
    end
  end
  return plan
end

local function addedIndex(e, id)
  for k, a in ipairs(e.added) do if tonumber(a[1]) == id then return k end end
end

-- Take an item off the kit for the inputs i.
function RK.removeItem(i, id)
  id = tonumber(id)
  local e = RK.edits(i, true)
  local k = addedIndex(e, id)
  if k then table.remove(e.added, k) else e.removed[id] = true end
  e.counts[id] = nil
end

-- A new count for an item of the kit; 0 or less takes it off.
function RK.setCount(i, id, n)
  id, n = tonumber(id), math.floor(tonumber(n) or 0)
  if n <= 0 then return RK.removeItem(i, id) end
  local e = RK.edits(i, true)
  local k = addedIndex(e, id)
  if k then e.added[k][2] = n else e.counts[id] = n end
end

-- How many of an item to start with: a catalog buff counted for the hours and deaths, a potion one a pull, else 1.
function RK.defaultCount(id, i)
  local it = RK.item(id)
  if not it then return 1 end
  if it.cd == POTION_CD or it.cd == RUNE_CD then return math.max(1, tonumber(i.pulls) or RK.DEFAULTS.pulls) end
  if it.dur and it.dur > 0 then
    local n = RK.count(it, tonumber(i.hours) or RK.DEFAULTS.hours, tonumber(i.deaths) or RK.DEFAULTS.deaths)
    return math.max(1, n or 1)
  end
  return 1
end

-- Add an item to the kit for the inputs i (back on, when you had taken it off). Returns the count it got.
function RK.addItem(i, id, n)
  id = tonumber(id)
  if not id then return nil end
  local e = RK.edits(i, true)
  if e.removed[id] then
    e.removed[id] = nil
    if n then e.counts[id] = n end
    return n
  end
  local k = addedIndex(e, id)
  n = n or RK.defaultCount(id, i)
  if k then e.added[k][2] = n else e.added[#e.added + 1] = { id, n } end
  return n
end

-- Back to the suggested kit for the inputs i.
function RK.resetEdits(i)
  local s = RK.settings()
  if s.kits then s.kits[RK.kitKey(i)] = nil end
end

-- Items whose name has `text` (any case): names starting with it first, then the rest; at most `max`. names is a
-- list of { id, name }.
function RK.matchNames(names, text, max)
  local q = tostring(text or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if q == "" then return {} end
  local starts, has, seen = {}, {}, {}
  for _, e in ipairs(names) do
    local id, n = e[1], e[2]
    if id and n and not seen[id] then
      local l = n:lower()
      local at = l:find(q, 1, true)
      if at then
        seen[id] = true
        if at == 1 then starts[#starts + 1] = e else has[#has + 1] = e end
      end
    end
  end
  local by = function(a, b) if #a[2] ~= #b[2] then return #a[2] < #b[2] end return a[2] < b[2] end
  table.sort(starts, by)
  table.sort(has, by)
  local out = {}
  for _, l in ipairs({ starts, has }) do
    for _, e in ipairs(l) do if #out < (max or 8) then out[#out + 1] = e end end
  end
  return out
end

-- The kit for the inputs now, with your edits.
function RK.current()
  local i = RK.inputs()
  local sub = mainHandSub(i.class)
  i.thin = RK.thinFrom(itemFor, scanned())
  i.fits = function(it) return RK.fitsWeapon(it, sub) end
  return RK.applyEdits(RK.plan(i), RK.edits(i)), i
end

---------------------------------------------------------------------------------------------------------------------
-- The page

local function nameOf(id)
  local info = ns.itemInfo and ns.itemInfo(id)
  if info and info[1] then return info[1] end
  return ns.listImport and ns.listImport.nameOf and ns.listImport.nameOf(id) or nil
end
local function money(c) return ns.money and ns.money(c) or tostring(c) end
local function rgba(c) return c[1], c[2], c[3], c[4] or 1 end

local V = {}   -- the page's frames
RK.view = V
local ROW_H, HEAD_H, PAD = 36, 24, 20

local function className(class)
  local n = LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class] or (class:sub(1, 1) .. class:sub(2):lower())
  return ns.upChars and ns.upChars.colored and ns.upChars.colored(n, class) or n
end
local function specName(class, key)
  for _, s in ipairs(RK.specs(class)) do if s.key == key then return s.name end end
  return key or "?"
end

-- Opens the page; Back goes to the page that was open (Home when none).
function RK.open()
  local H = ns.hub
  if not H then return false end
  local a = ns.app
  local shown = a and ((a.IsShown and a:IsShown()) or a.hostIn)
  RK.backTo = (shown and a.current and a.current ~= "raidkit") and a.current or nil
  return H.open("raidkit")
end
function RK.back()
  local H = ns.hub
  local to = RK.backTo or "home"
  RK.backTo = nil
  if H then H.open(to) end
end

-- A row's click: the item in Search, with a way back here.
function RK.search(id)
  local name = nameOf(id)
  if not name or not ns.hub then return false end
  ns.hub.searchPrices(RK.query(name), "raidkit")
  return true
end

local T
local function text(parent, size, color, justify)
  local fs = EUI.Text(parent, size, color)
  fs:SetJustifyH(justify or "LEFT")
  return fs
end

-- A number box: Enter keeps it, Escape (or leaving it empty) puts back what was there.
local function numberBox(parent, label, key, min, max, tip)
  local l = text(parent, T.font - 1, T.muted)
  l:SetText(label)
  local box = EUI.EditBox(parent, 38, 24)
  box:SetJustifyH("CENTER")
  box:SetNumeric(true)
  box:SetMaxLetters(3)
  box:SetPoint("LEFT", l, "RIGHT", 6, 0)
  local function shown() return tostring(RK.inputs()[key]) end
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  box:SetScript("OnEscapePressed", function(self) self.edbCancel = true; self:SetText(shown()); self:ClearFocus() end)
  box:HookScript("OnEditFocusLost", function(self)
    if self.edbCancel then self.edbCancel = nil; return end
    local v = tonumber(self:GetText())
    if v then RK.settings()[key] = math.max(min, math.min(max, math.floor(v))) end
    RK.render()
  end)
  box:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine(label)
    GameTooltip:AddLine(tip, 0.8, 0.8, 0.8, true)
    GameTooltip:AddLine("Enter keeps it, Esc puts it back.", 0.55, 0.58, 0.64, true)
    GameTooltip:Show()
  end)
  box:SetScript("OnLeave", function() GameTooltip:Hide() end)
  box.label = l
  box.key = key
  return box
end

local function drop(parent, width, onClick)
  local b, value = EUI.DropButton(parent, T, width)
  b:SetHeight(24)
  b.value = value
  b:SetScript("OnClick", onClick)
  return b
end

local function buildRow(list)
  local r = CreateFrame("Button", nil, list)
  r:SetHeight(ROW_H)
  r.bg = EUI.Util.Round(r, 4, "BACKGROUND")
  r.bg:SetAllPoints(r)
  r.bg:SetVertexColor(rgba(T.card))
  -- the tick box
  r.tick = CreateFrame("Button", nil, r)
  r.tick:SetSize(18, 18)
  r.tick:SetPoint("LEFT", 10, 0)
  r.tick.bg, r.tick.edge = EUI.Util.RoundBox(r.tick, 4, T.surface, T.border)
  r.tick.mark = r.tick:CreateTexture(nil, "OVERLAY")
  r.tick.mark:SetSize(12, 12)
  r.tick.mark:SetPoint("CENTER")
  if EUI.SetIcon(r.tick.mark, "check") then r.tick.mark:SetVertexColor(rgba(T.ok or T.accent)) end
  r.tick:SetScript("OnClick", function()
    local row = r.edbRow
    if not row then return end
    RK.setTick(row.id, not RK.ticked()[row.id])
    RK.render()
  end)
  r.tick:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Tick what you have")
    GameTooltip:AddLine("A ticked row is left out of the total and the copied list. Ticks are kept for the night.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  r.tick:SetScript("OnLeave", function() GameTooltip:Hide() end)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(22, 22)
  r.icon:SetPoint("LEFT", 36, 0)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.cost = text(r, T.font, T.text, "RIGHT")
  r.cost:SetPoint("TOPRIGHT", -12, -5)
  r.cost:SetWidth(92)
  r.each = text(r, T.fontSmall, T.muted, "RIGHT")
  r.each:SetPoint("BOTTOMRIGHT", -12, 6)
  r.each:SetWidth(120)
  r.n = text(r, T.fontTitle, T.text, "RIGHT")
  r.n:SetPoint("RIGHT", -136, 0)
  r.n:SetWidth(44)
  -- the count: click to change it (a number box in its place; Enter keeps it, Esc puts it back, 0 takes it off)
  r.nBtn = CreateFrame("Button", nil, r)
  r.nBtn:SetSize(50, 26)
  r.nBtn:SetPoint("RIGHT", -132, 0)
  r.nBtn.hl = EUI.Util.Round(r.nBtn, 4, "BACKGROUND", 1)
  r.nBtn.hl:SetAllPoints(r.nBtn)
  r.nBtn.hl:SetVertexColor(rgba(T.surfaceHi or T.surface))
  r.nBtn.hl:Hide()
  r.nBtn:SetScript("OnClick", function() RK.editCount(r) end)
  r.nBtn:SetScript("OnEnter", function(self)
    self.hl:Show()
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("How many")
    GameTooltip:AddLine("Click to change it for this kit. 0 takes it off.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  r.nBtn:SetScript("OnLeave", function(self) self.hl:Hide(); GameTooltip:Hide() end)
  r.nBox = EUI.EditBox(r, 46, 24)
  r.nBox:SetPoint("RIGHT", -134, 0)
  r.nBox:SetJustifyH("CENTER")
  r.nBox:SetNumeric(true)
  r.nBox:SetMaxLetters(3)
  r.nBox:Hide()
  r.nBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  r.nBox:SetScript("OnEscapePressed", function(self) self.edbCancel = true; self:ClearFocus() end)
  r.nBox:HookScript("OnEditFocusLost", function(self)
    local cancel = self.edbCancel
    self.edbCancel = nil
    self:Hide()
    r.n:Show()
    local row = r.edbRow
    local v = tonumber(self:GetText())
    if not cancel and row and v and v ~= row.n then RK.setCount(RK.inputs(), row.id, v) end
    RK.render()
  end)
  -- take it off this kit
  r.del = CreateFrame("Button", nil, r)
  r.del:SetSize(20, 20)
  r.del:SetPoint("RIGHT", -186, 0)
  r.del.icon = r.del:CreateTexture(nil, "OVERLAY")
  r.del.icon:SetSize(10, 10)
  r.del.icon:SetPoint("CENTER")
  if not EUI.SetIcon(r.del.icon, "close") then
    r.del.icon:Hide()
    r.del.x = text(r.del, T.font, T.muted, "CENTER")
    r.del.x:SetPoint("CENTER")
    r.del.x:SetText("x")
  end
  r.del.icon:SetVertexColor(rgba(T.muted))
  r.del:SetAlpha(0.5)
  r.del:SetScript("OnClick", function()
    local row = r.edbRow
    if not row then return end
    RK.removeItem(RK.inputs(), row.id)
    GameTooltip:Hide()
    RK.render()
  end)
  r.del:SetScript("OnEnter", function(self)
    self:SetAlpha(1)
    self.icon:SetVertexColor(rgba(T.danger or T.text))
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Take it off this kit")
    GameTooltip:AddLine("Saved for this raid and spec. Add it back with the box under the list, or Reset to suggested.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  r.del:SetScript("OnLeave", function(self)
    self:SetAlpha(0.5)
    self.icon:SetVertexColor(rgba(T.muted))
    GameTooltip:Hide()
  end)
  r.name = text(r, T.font, T.text)
  r.name:SetPoint("TOPLEFT", 66, -5)
  r.name:SetPoint("RIGHT", r.del, "LEFT", -6, 0)
  r.name:SetWordWrap(false)
  r.why = text(r, T.fontSmall, T.muted)
  r.why:SetPoint("BOTTOMLEFT", 66, 6)
  r.why:SetPoint("RIGHT", r.del, "LEFT", -6, 0)
  r.why:SetWordWrap(false)
  r.head = text(r, T.font - 1, T.gold or T.accent)
  r.head:SetPoint("BOTTOMLEFT", 4, 5)
  r.headNote = text(r, T.fontSmall, T.muted, "RIGHT")
  r.headNote:SetPoint("BOTTOMRIGHT", -12, 6)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  r:SetScript("OnClick", function(self, button)
    if not self.edbRow then return end
    if ns.itemClick and ns.itemClick(self.edbRow.id, button) then return end   -- Shift: link in chat; Ctrl: dressing room
    if button ~= "RightButton" then RK.search(self.edbRow.id) end
  end)
  r:SetScript("OnEnter", function(self)
    if not self.edbRow then return end
    self.bg:SetVertexColor(rgba(T.surface))
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    pcall(GameTooltip.SetItemByID, GameTooltip, self.edbRow.id)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Click: search it in Search (Back brings you here)", 0.35, 0.66, 1, true)
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", function(self)
    if self.edbRow then self.bg:SetVertexColor(rgba(T.card)) end
    GameTooltip:Hide()
  end)
  return r
end

function RK.hex(c) return ("%02x%02x%02x"):format(math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5)) end

-- A row's count becomes a number box (the row's click on the count).
function RK.editCount(r)
  local row = r.edbRow
  if not row then return end
  r.n:Hide()
  r.nBox:SetText(tostring(row.n))
  r.nBox:Show()
  r.nBox:SetFocus()
  r.nBox:HighlightText()
end

local function fillRow(r, row, ticked)
  r.edbRow = row.id and row or nil
  local isHead = row.head ~= nil
  r.head:SetShown(isHead)
  r.headNote:SetShown(isHead)
  r.bg:SetShown(not isHead)
  for _, w in ipairs({ r.tick, r.icon, r.cost, r.each, r.n, r.name, r.why, r.nBtn, r.del }) do w:SetShown(not isHead) end
  if r.nBox:HasFocus() then r.n:Hide() elseif r.nBox:IsShown() then r.nBox:Hide() end
  r:SetHeight(isHead and HEAD_H or ROW_H)
  r:EnableMouse(not isHead)
  if isHead then
    r.head:SetText(row.head:upper())
    r.headNote:SetText(row.note or "")
    return
  end
  local info = ns.itemInfo and ns.itemInfo(row.id)
  local q = info and info[2] or 1
  local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  local name = nameOf(row.id) or ("item " .. row.id)
  local got = ticked[row.id]
  r.name:SetText((got and "|cff8d94a3" or (c and c.hex or "")) .. name .. "|r")
  r.why:SetText(got and "Ticked: you have it" or (row.mine and ("|cff" .. RK.hex(T.accent) .. (row.why or "") .. "|r")) or row.why or "")
  local icon = (info and info[8]) or (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(row.id)) or 134400
  r.icon:SetTexture(icon)
  r.icon:SetDesaturated(got and true or false)
  r.tick.mark:SetShown(got and true or false)
  r.n:SetText(("|cff8d94a3x|r%s%d%s"):format(row.edited and ("|cff" .. RK.hex(T.accent)) or "", row.n, row.edited and "|r" or ""))
  local p = RK.price(row.id)
  r.cost:SetText(p and ((got and "|cff8d94a3" or "") .. money(p * row.n) .. (got and "|r" or "")) or "|cff8d94a3no price|r")
  r.each:SetText(p and (money(p) .. " each") or "")
  r:SetAlpha(got and 0.7 or 1)
end

-- The copy box: the unticked rows as text, selected, Ctrl+C; Esc or Done closes it.
local function openCopy()
  if not V.copy then
    local m = EUI.Modal(ns.app, { width = 420, height = 300, onCancel = function(self) self:Close() end })
    local t = text(m.box, T.fontTitle, T.text)
    t:SetPoint("TOPLEFT", 16, -14)
    t:SetText("Copy shopping list")
    local hint = text(m.box, T.font - 1, T.muted)
    hint:SetPoint("TOPLEFT", 16, -36)
    hint:SetPoint("RIGHT", m.box, "RIGHT", -16, 0)
    hint:SetWordWrap(true)
    hint:SetText("Ctrl+C copies it. Paste it into Shopping lists (Paste a list) or anywhere else.")
    local area = EUI.TextArea(m.box, 388, 180)
    area:SetPoint("TOPLEFT", 16, -60)
    area.box:SetScript("OnEscapePressed", function() m:Close() end)
    area.box:SetScript("OnTextChanged", function(self, user)
      if user and m.text then self:SetText(m.text); self:HighlightText() end
    end)
    local done = EUI.Button(m.box, "Done", function() m:Close() end, 80)
    done:SetPoint("BOTTOMRIGHT", -16, 12)
    local esc = text(m.box, T.fontSmall, T.muted)
    esc:SetPoint("BOTTOMLEFT", 16, 18)
    esc:SetText("Esc closes this")
    m.area = area
    V.copy = m
  end
  local plan, i = RK.current()
  local raid = RK.raid(i.raid)
  local m = V.copy
  m.text = RK.copyText("Raid kit: " .. (raid and raid.name or "raid"), plan, nameOf, RK.ticked())
  m:Open()
  m.area.box:SetText(m.text ~= "" and m.text or "Everything is ticked.")
  m.area.box:SetFocus()
  m.area.box:HighlightText()
end
RK.openCopy = openCopy

function RK.build(holder)
  T = ns.app and ns.app.T or (EUI and EUI.Theme)
  V.holder = holder
  local H = ns.hub
  V.head = H.head(holder, "shield", "Raid kit", "Consumables for one raid night, from your auction house's last scan.")
  V.head.sub:SetPoint("RIGHT", holder, "RIGHT", -110, 0)
  V.backBtn = EUI.Button(holder, "Back", function() RK.back() end, 76)
  V.backBtn:SetPoint("TOPRIGHT", -PAD, -10)

  -- the inputs: two compact lines on a card
  local card = CreateFrame("Frame", nil, holder)
  card:SetPoint("TOPLEFT", PAD, -60)
  card:SetPoint("RIGHT", holder, "RIGHT", -PAD, 0)
  card:SetHeight(76)
  card.bg = EUI.Util.Round(card, T.radius, "BACKGROUND")
  card.bg:SetAllPoints(card)
  card.bg:SetVertexColor(rgba(T.card))
  V.card = card

  V.raid = drop(card, 150, function(self)
    local items = {}
    for _, r in ipairs(RK.raids()) do items[#items + 1] = { value = r.id, text = r.name } end
    EUI.OpenPopup(self, items, RK.inputs().raid, function(v) RK.settings().raid = v; RK.render() end, { width = 170 })
  end)
  V.raid:SetPoint("TOPLEFT", 12, -10)
  V.class = drop(card, 110, function(self)
    local items = {}
    for _, c in ipairs(CLASSES) do items[#items + 1] = { value = c, text = className(c) } end
    EUI.OpenPopup(self, items, P.class, function(v)
      P.class = v
      local s = RK.specs(v)
      P.spec = s[1] and s[1].key
      RK.render()
    end, { width = 140 })
  end)
  V.class:SetPoint("LEFT", V.raid, "RIGHT", 8, 0)
  V.spec = drop(card, 140, function(self)
    local items = {}
    for _, s in ipairs(RK.specs(P.class)) do items[#items + 1] = { value = s.key, text = s.name } end
    EUI.OpenPopup(self, items, P.spec, function(v) P.spec = v; RK.render() end, { width = 180 })
  end)
  V.spec:SetPoint("LEFT", V.class, "RIGHT", 8, 0)
  V.mine = EUI.Button(card, "Me", function() P.class, P.spec = RK.mine(); RK.render() end, 40)
  V.mine:SetHeight(24)
  V.mine:SetPoint("LEFT", V.spec, "RIGHT", 8, 0)
  V.mine:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Your class and spec again")
    GameTooltip:Show()
  end)
  V.mine:HookScript("OnLeave", function() GameTooltip:Hide() end)

  V.hours = numberBox(card, "Hours", "hours", 1, 12, "How long the raid night lasts: elixirs, food, scrolls, a flask and stones are counted for it.")
  V.hours.label:SetPoint("TOPLEFT", 14, -46)
  V.pulls = numberBox(card, "Boss pulls", "pulls", 0, 99, "Pulls on bosses, wipes included: each gets a protection potion and the potions its cooldown allows.")
  V.pulls.label:SetPoint("LEFT", V.hours, "RIGHT", 14, 0)
  V.deaths = numberBox(card, "Deaths", "deaths", 0, 99, "A death takes your elixirs, food, scrolls and drinks: one more of each per death. A flask, stone or oil stays.")
  V.deaths.label:SetPoint("LEFT", V.pulls, "RIGHT", 14, 0)
  V.protLabel = text(card, T.font - 1, T.muted)
  V.protLabel:SetText("Protection")
  V.protLabel:SetPoint("LEFT", V.deaths, "RIGHT", 14, 0)
  V.prot = drop(card, 92, function(self)
    local items = {}
    for _, s in ipairs(RK.SCHOOLS) do items[#items + 1] = { value = s, text = RK.SCHOOL_NAME[s] } end
    EUI.OpenPopup(self, items, RK.inputs().prot, function(v)
      local i = RK.inputs()
      RK.settings().prot[i.raid] = v
      RK.render()
    end, { width = 110 })
  end)
  V.prot:SetPoint("LEFT", V.protLabel, "RIGHT", 6, 0)
  V.prot:SetScript("OnEnter", function(self)
    self.bg:SetVertexColor(rgba(T.surfaceHi))
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Protection potion")
    GameTooltip:AddLine("One a pull; only one can be up at a time, and it shares the potions' 2-minute cooldown. Fire for Onyxia's Lair; none for the other raids until Blizzard says what they need.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  V.prot:HookScript("OnLeave", function() GameTooltip:Hide() end)

  -- the list
  V.scroll = EUI.ScrollPage(holder)
  V.scroll:ClearAllPoints()
  V.scroll:SetPoint("TOPLEFT", PAD, -146)
  V.scroll:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -(PAD + 12), 86)
  V.rows = {}
  V.empty = text(holder, T.font, T.muted, "CENTER")
  V.empty:SetPoint("TOP", 0, -190)
  V.empty:SetPoint("LEFT", PAD, 0)
  V.empty:SetPoint("RIGHT", -PAD, 0)
  V.empty:SetWordWrap(true)

  -- the footer: the total, and the page's one gold button
  V.total = text(holder, T.font, T.text)
  V.total:SetPoint("BOTTOMLEFT", PAD, 22)
  V.total:SetPoint("RIGHT", holder, "RIGHT", -190, 0)
  V.total:SetWordWrap(false)
  V.note = text(holder, T.fontSmall, T.muted)
  V.note:SetPoint("BOTTOMLEFT", PAD, 8)
  V.note:SetPoint("RIGHT", holder, "RIGHT", -190, 0)
  V.note:SetWordWrap(false)
  V.copyBtn = EUI.Button(holder, "Copy shopping list", function() openCopy() end, 160, "accent")
  V.copyBtn:SetPoint("BOTTOMRIGHT", -PAD, 14)
  -- at the auction house the gold button buys the kit (Buy this list, item by item) and Copy is a plain one
  V.buyBtn = EUI.Button(holder, "Buy this kit", function() RK.buy() end, 120, "accent")
  V.buyBtn:SetPoint("BOTTOMRIGHT", -PAD, 14)
  V.copyPlain = EUI.Button(holder, "Copy shopping list", function() openCopy() end, 150)
  V.copyPlain:SetPoint("RIGHT", V.buyBtn, "LEFT", -8, 0)

  -- under the list: add an item (type its name, or Shift-click it in your bags or chat), and your kit's changes
  local add = EUI.EditBox(holder, 230, 24)
  add:SetPoint("BOTTOMLEFT", PAD, 52)
  add:SetTextInsets(8, 8, 0, 0)
  add.hint = text(add, T.font - 1, T.muted)
  add.hint:SetPoint("LEFT", 8, 0)
  add.hint:SetText("Add an item: type or Shift-click it")
  V.addBox = add
  V.addBtn = EUI.Button(holder, "Add", function() RK.addTyped() end, 56)
  V.addBtn:SetHeight(24)
  V.addBtn:SetPoint("LEFT", add, "RIGHT", 6, 0)
  V.reset = EUI.ConfirmButton(holder, "Reset to suggested", function()
    RK.resetEdits(RK.inputs())
    RK.render()
  end, 140, "plain")
  V.reset:SetHeight(24)
  V.reset:SetPoint("BOTTOMRIGHT", -PAD, 52)
  V.changes = text(holder, T.fontSmall, T.muted, "RIGHT")
  V.changes:SetPoint("RIGHT", V.reset, "LEFT", -10, 0)
  V.changes:SetPoint("LEFT", V.addBtn, "RIGHT", 10, 0)
  V.changes:SetWordWrap(false)

  -- the suggestions over the box: up to 6 names, a click adds one
  local sug = CreateFrame("Frame", nil, holder)
  sug:SetFrameStrata("DIALOG")
  sug:SetPoint("BOTTOMLEFT", add, "TOPLEFT", 0, 2)
  sug:SetWidth(290)
  sug.bg, sug.edge = EUI.Util.RoundBox(sug, 4, T.card or T.surface, T.border)
  sug:Hide()
  sug.rows = {}
  V.suggest = sug
  for k = 1, 6 do
    local b = CreateFrame("Button", nil, sug)
    b:SetHeight(22)
    b:SetPoint("TOPLEFT", 4, -4 - (k - 1) * 22)
    b:SetPoint("RIGHT", sug, "RIGHT", -4, 0)
    b.hl = b:CreateTexture(nil, "BACKGROUND")
    b.hl:SetAllPoints(b)
    b.hl:SetColorTexture(1, 1, 1, 0.08)
    b.hl:Hide()
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(16, 16)
    b.icon:SetPoint("LEFT", 4, 0)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.label = text(b, T.font - 1, T.text)
    b.label:SetPoint("LEFT", 26, 0)
    b.label:SetPoint("RIGHT", -4, 0)
    b.label:SetWordWrap(false)
    b:SetScript("OnEnter", function(self) self.hl:Show() end)
    b:SetScript("OnLeave", function(self) self.hl:Hide() end)
    b:SetScript("OnClick", function(self) RK.addPicked(self.edbID) end)
    sug.rows[k] = b
  end

  add:SetScript("OnTextChanged", function(self, user)
    local t = self:GetText() or ""
    self.hint:SetShown(t == "")
    if user then RK.showSuggestions(t) end
  end)
  add:SetScript("OnEditFocusGained", function(self)
    if self.border then self.border:SetColor(rgba(T.accent)) end
    V.names = nil   -- read the names again: new items may have loaded
  end)
  add:SetScript("OnEditFocusLost", function(self)
    if self.border then self.border:SetColor(rgba(T.border)) end
    -- a click on a suggestion lands after the box lets go
    C_Timer.After(0.2, function() if not add:HasFocus() then sug:Hide() end end)
  end)
  add:SetScript("OnEnterPressed", function() RK.addTyped() end)
  add:SetScript("OnEscapePressed", function(self)
    if sug:IsShown() then sug:Hide() return end
    self:SetText("")
    self:ClearFocus()
  end)
end

-- Every item name we know: the catalog's and the items the addon has seen ({ id, name }).
function RK.knownNames()
  if V.names then return V.names end
  local out, seen = {}, {}
  local function put(id, n)
    id = tonumber(id)
    if id and type(n) == "string" and n ~= "" and not seen[id] then seen[id] = true; out[#out + 1] = { id, n } end
  end
  for id in pairs(data().items) do put(id, nameOf(id)) end
  local d = db()
  for id, c in pairs(d and d.itemInfo or {}) do
    if type(c) == "table" then put(id, c[1])
    elseif type(c) == "string" then put(id, c:match("%^([^%^]*)$")) end
  end
  V.names = out
  return out
end

function RK.showSuggestions(t)
  local sug = V.suggest
  if not sug then return end
  local list = RK.matchNames(RK.knownNames(), t, #sug.rows)
  V.matches = list
  for k, b in ipairs(sug.rows) do
    local e = list[k]
    if e then
      b.edbID = e[1]
      b.label:SetText(e[2])
      local info = ns.itemInfo and ns.itemInfo(e[1])
      local q = info and info[2]
      local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
      if c and c.r then b.label:SetTextColor(c.r, c.g, c.b) else b.label:SetTextColor(rgba(T.text)) end
      b.icon:SetTexture((info and info[8]) or (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(e[1])) or 134400)
      b:Show()
    else
      b:Hide()
    end
  end
  sug:SetHeight(8 + #list * 22)
  sug:SetShown(#list > 0)
end

-- Add an item by id to the kit shown, then clear the box.
function RK.addPicked(id)
  id = tonumber(id)
  if not id then return end
  RK.addItem(RK.inputs(), id)
  if V.addBox then V.addBox:SetText(""); V.addBox:ClearFocus() end
  if V.suggest then V.suggest:Hide() end
  RK.render()
end

-- Enter or Add: an item id, else the first name that matches.
function RK.addTyped()
  local t = V.addBox and V.addBox:GetText() or ""
  local id = tonumber(t:match("^%s*(%d+)%s*$") or t:match("item:(%d+)"))
  if not id then
    local m = RK.matchNames(RK.knownNames(), t, 1)[1]
    id = m and m[1]
  end
  if id then RK.addPicked(id) return end
  if V.addBox and t ~= "" and V.note then
    V.note:SetText("|cffff6060No item by that name.|r Try fewer letters, or Shift-click the item in your bags.")
  end
end

-- Shift-click of an item while the add box has the focus: that item goes on the kit.
local function linked(link)
  if not (V.addBox and V.addBox:HasFocus()) then return end
  local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
  if id then RK.addPicked(id) end
end
RK.linked = linked
if ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", linked) end
if ChatFrameUtil and ChatFrameUtil.InsertLink then hooksecurefunc(ChatFrameUtil, "InsertLink", linked) end

-- The rows to draw: headings and items.
function RK.lines(plan, ticked, priceOf)
  local out = {}
  if #plan.main > 0 then
    out[#out + 1] = { head = "Shopping list", note = "click a row to search it" }
    for _, r in ipairs(plan.main) do out[#out + 1] = r end
  end
  if #plan.extras > 0 then
    local extra, unpriced = RK.total(plan.extras, priceOf, ticked)
    out[#out + 1] = { head = "If the gold is there", note = extra > 0 and ("+" .. money(extra) .. (unpriced > 0 and " and more" or "")) or "" }
    for _, r in ipairs(plan.extras) do out[#out + 1] = r end
  end
  return out
end

function RK.render()
  if not (V.holder and V.holder:IsVisible()) then return end
  local plan, i = RK.current()
  local raid = RK.raid(i.raid)
  V.raid.value:SetText(raid and raid.name or "?")
  V.class.value:SetText(className(i.class))
  V.spec.value:SetText(specName(i.class, i.spec))
  V.prot.value:SetText(RK.SCHOOL_NAME[i.prot] or "None")
  for _, b in ipairs({ V.hours, V.pulls, V.deaths }) do
    if not b:HasFocus() then b:SetText(tostring(i[b.key])) end
  end
  V.backBtn:SetText(RK.backTo and RK.backTo ~= "home" and "Back" or "Home")

  local ticked = RK.ticked()
  local lines = RK.lines(plan, ticked, RK.price)
  local child = V.scroll.child
  local y = 0
  for n, l in ipairs(lines) do
    local r = V.rows[n]
    if not r then r = buildRow(child); V.rows[n] = r end
    fillRow(r, l, ticked)
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
    r:SetPoint("RIGHT", child, "RIGHT", 0, 0)
    r:Show()
    y = y + (l.head and HEAD_H or ROW_H) + 4
  end
  for n = #lines + 1, #V.rows do V.rows[n]:Hide() end
  child:SetHeight(math.max(1, y))
  if V.scroll.UpdateBar then pcall(V.scroll.UpdateBar) end
  V.empty:SetShown(#lines == 0)
  V.empty:SetText(plan.who and "Nothing on the auction house for this spec right now (every pick has fewer than "
    .. RK.MIN_LISTINGS .. " auctions in the last scan)." or "No weights for this spec. Update the addon.")

  local total, unpriced = RK.total(plan.main, RK.price, ticked)
  local t
  if not scanned() then
    t = "No scan yet: open the auction house a moment for prices."
  else
    t = ("Total |cffffffff%s|r for %s"):format(money(total), raid and raid.name or "the raid")
    if unpriced > 0 then t = t .. ("  |cff8d94a3+%d without a price|r"):format(unpriced) end
  end
  V.total:SetText(t)
  local notes = {}
  if plan.protMissing then
    notes[#notes + 1] = ("%s has fewer than %d auctions"):format(nameOf(plan.protMissing) or "The protection potion", RK.MIN_LISTINGS)
  end
  if #plan.left > 0 then
    notes[#notes + 1] = ("%d left out: fewer than %d auctions, the next best instead"):format(#plan.left, RK.MIN_LISTINGS)
  end
  V.note:SetText(#notes > 0 and table.concat(notes, "  \194\183  ") or "Prices from the last scan. Tick what you have; Esc goes back.")
  local any = false
  for _, r in ipairs(plan.main) do if not ticked[r.id] then any = true end end
  for _, r in ipairs(plan.extras) do if not ticked[r.id] then any = true end end
  local atAH = RK.ahOpen()
  V.copyBtn:SetShown(not atAH)
  V.buyBtn:SetShown(atAH)
  V.copyPlain:SetShown(atAH)
  for _, b in ipairs({ V.copyBtn, V.buyBtn, V.copyPlain }) do b:SetUsable(any) end
  local room = atAH and (120 + 8 + 150 + 30) or 190
  V.total:SetPoint("RIGHT", V.holder, "RIGHT", -room, 0)
  V.note:SetPoint("RIGHT", V.holder, "RIGHT", -room, 0)
  local nc = plan.changes or 0
  V.changes:SetText(nc > 0 and ("Your %s kit: %d %s"):format(raid and raid.name or "raid", nc, plural(nc, "change")) or "")
  V.reset:SetShown(nc > 0)
end

function RK.show() RK.render() end

function RK.ahOpen() return _G.AuctionHouseFrame ~= nil and AuctionHouseFrame:IsShown() and true or false end

-- What is left to buy (every row not ticked, the extras too) as { { item, count } } for a shopping list.
function RK.buyItems(plan, ticked)
  local out, at = {}, {}
  for _, rows in ipairs({ plan and plan.main or {}, plan and plan.extras or {} }) do
    for _, r in ipairs(rows) do
      if (r.n or 0) > 0 and not (ticked and ticked[r.id]) then
        if at[r.id] then out[at[r.id]][2] = out[at[r.id]][2] + r.n
        else out[#out + 1] = { r.id, r.n }; at[r.id] = #out end
      end
    end
  end
  return out
end

-- Buy this kit (at the auction house): the kit saved as the shopping list "Raid kit: <raid>" and bought with Buy this
-- list, one item at a time (nothing is bought without your click on its Buy). True when buying started.
function RK.buy()
  if not (RK.ahOpen() and ns.buyList and ns.buyList.begin and ns.recipeList and ns.recipeList.saveCounts) then return false end
  local d = ns.db and ns.db()
  if not d then return false end
  local plan, i = RK.current()
  local raid = RK.raid(i.raid)
  d.lists = d.lists or {}
  local l, why, idx = ns.recipeList.saveCounts(d.lists, "Raid kit: " .. (raid and raid.name or "raid"), RK.buyItems(plan, RK.ticked()), nameOf,
    { source = "EverlookDB Auctions \194\183 Raid kit", why = "Consumables for a raid night in " .. (raid and raid.name or "a raid") .. ", the ones not ticked as had" })
  if not l then
    if V.note then V.note:SetText(why == "loading" and "Item names are still loading. Try again in a moment." or "Nothing to buy: everything is ticked.") end
    return false
  end
  d.listSel = idx
  if ns.shoppingRefresh then pcall(ns.shoppingRefresh) end
  return ns.buyList.begin(l) and true or false
end
function RK.hide()
  if V.copy and V.copy:IsShown() then V.copy:Close() end
end

-- Escape on the page: the copy box closes first, then Back (true: the key was used).
function RK.escape()
  if V.copy and V.copy:IsShown() then V.copy:Close(); return true end
  if V.suggest and V.suggest:IsShown() then V.suggest:Hide(); return true end
  if V.addBox and V.addBox:HasFocus() then V.addBox:SetText(""); V.addBox:ClearFocus(); return true end
  if EUI.DisarmConfirm and EUI.DisarmConfirm(V.holder) then return true end
  if RK.backTo then RK.back(); return true end
  return false
end

-- A new scan: new prices and counts.
local prevScan = ns.onScan
function ns.onScan(...)
  if prevScan then prevScan(...) end
  if V.holder and V.holder:IsVisible() then pcall(RK.render) end
end

local prevSlash, prevHelp = ns.slash, ns.help
function ns.slash(msg)
  if msg == "raid" or msg == "raidkit" or msg == "kit" then
    if not RK.open() and ns.say then ns.say("the main window isn't ready yet.") end
    return true
  end
  return prevSlash and prevSlash(msg) or false
end
function ns.help()
  if prevHelp then prevHelp() end
  print("  /eah raid  Raid kit: the consumables for a raid night and what they cost")
end
