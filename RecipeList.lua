-- EverlookDB Auctions: shopping lists from a recipe (the logic, no frames).
--   The Add to shopping list button in the crafting box lists the recipe's materials with how many to buy (what the
--   crafts need minus what you have), ticked when you have too few. Add to shopping list there saves the ticked ones as a shopping list
--   named after the recipe, in the same lists as the Shopping tab: one search per material (name is "Copper Bar"),
--   and how many to buy of each in list.want[search]. Making the list again for the same recipe updates it.
-- Saved shape: db.lists = { { name = "Runed Copper Rod", queries = { 'name is "Copper Bar"', ... },
--   want = { ['name is "Copper Bar"'] = 4 }, items = { ['name is "Copper Bar"'] = 2840 } } }, and where it is from
--   (by, at, source, why: ns.listOrigin below), the one player name in it: the character that made it.
--   Saving it again replaces the amounts and forgets what Buy this list bought (list.got).
local _, ns = ...
local R = {}
ns.recipeList = R

---------------------------------------------------------------------------------------------------------------------
-- Where a list is from: who made it, when, why and from which addon or page. Every list and every search in it
-- carries this, so a list that turns up in Shopping lists always says where it came from.
--   l.by, l.at           the character that made it ("Why-Forever") and when (server time, unix seconds)
--   l.source             what made it: "You" (New), "Import", "EverlookDB Crafting · Merchant's Favor", ...
--   l.why                the reason, in words ("Merchant's Favor: Expert Fabrics crate, materials to buy")
--   l.updatedAt/By       the last change (searches added, the list made again with new amounts), and its source
--   l.added[query]       { by, at, source } for each search
--   l.planned[query]     what the addon that made the list planned for it: { count, each (copper), at }
--   l.plan               that plan in total: { total (copper), n (materials), at, source, openCmd ("/ecraft guide":
--                        the slash command that opens the plan again) }
--   l.check              the last Check prices: { at, how = "live" or "scan", dataAt, now = { [query] = copper each } }
-- Lists saved before this have none of it: they say "Made: not recorded (older list)".
local O = {}
ns.listOrigin = O
O.ADDON = "EverlookDB Auctions"

function O.me()
  local name, realm
  if UnitFullName then name, realm = UnitFullName("player") end
  if not name and UnitName then name = UnitName("player") end
  if not realm or realm == "" then realm = GetRealmName and GetRealmName() or "" end
  realm = tostring(realm or ""):gsub("%s", "")
  if not name or name == "" then return nil end
  return realm ~= "" and (name .. "-" .. realm) or name
end

function O.now() return (GetServerTime and GetServerTime()) or (time and time()) or (os and os.time and os.time()) or 0 end
local date = date or (os and os.date)

-- one line of text, at most max characters; nil when empty
local function clean(s, max)
  if type(s) ~= "string" then return nil end
  s = s:gsub("[\r\n\t]", " "):match("^%s*(.-)%s*$")
  if s == "" then return nil end
  if #s > (max or 160) then s = s:sub(1, max or 160) end
  return s
end
O.clean = clean

-- info: { why = "...", source = "..." }, or just the reason as a string
function O.info(info)
  if type(info) == "string" then return { why = info } end
  return type(info) == "table" and info or {}
end

-- a search was added to l (or made again with it)
function O.search(l, q, source, by, at)
  if type(l) ~= "table" or q == nil then return end
  l.added = type(l.added) == "table" and l.added or {}
  l.added[q] = { by = by or O.me(), at = at or O.now(), source = source }
end

-- l was just made: who, when, why, from where, and every search in it
function O.made(l, info)
  info = O.info(info)
  l.by, l.at = O.me(), O.now()
  l.source = clean(info.source) or O.ADDON
  l.why = clean(info.why)
  l.added = {}
  for _, q in ipairs(l.queries or {}) do O.search(l, q, l.source, l.by, l.at) end
  return l
end

-- l changed: searches added, or its contents made again. info.why, when given, is the reason from now on.
-- queries: the searches that are new (all of them when the list was made again)
function O.changed(l, info, queries)
  info = O.info(info)
  l.updatedBy, l.updatedAt = O.me(), O.now()
  l.updatedSource = clean(info.source) or O.ADDON
  local why = clean(info.why)
  if why then l.why = why end
  for _, q in ipairs(queries or {}) do O.search(l, q, l.updatedSource, l.updatedBy, l.updatedAt) end
  return l
end

-- l takes the place of old (a list made again under the same name): it keeps who made it first, and counts as
-- changed. With no old list it is new.
function O.replaced(old, l, info)
  if type(old) ~= "table" then return O.made(l, info) end
  l.by, l.at, l.source, l.why = old.by, old.at, old.source, old.why
  l.added = {}
  return O.changed(l, info, l.queries)
end

-- "Why" on your own realm, "Why-Other" elsewhere
function O.who(by)
  if type(by) ~= "string" then return "someone" end
  local name, realm = by:match("^(.-)%-(.+)$")
  if not name then return by end
  local mine = tostring(GetRealmName and GetRealmName() or ""):gsub("%s", "")
  return realm == mine and name or by
end

-- "01 Jan 04:58" (with the year when it isn't this year)
function O.when(at)
  at = tonumber(at)
  if not at then return "?" end
  local sameYear = date("%Y", at) == date("%Y", (time and time()) or O.now())
  return date(sameYear and "%d %b %H:%M" or "%d %b %Y %H:%M", at)
end

-- the source in words: "by hand" for New, "imported" for Import, else the addon and page
function O.from(source)
  if source == "You" then return "by hand" end
  if source == "Import" then return "imported" end
  return source
end

-- the source in the header: "EverlookDB Crafting (Skill-up planner)" for "EverlookDB Crafting · Skill-up planner"
function O.fromLong(source)
  local s = O.from(source)
  if type(s) ~= "string" then return s end
  local addon, page = s:match("^(.-) \194\183 (.+)$")
  return addon and (addon .. " (" .. page .. ")") or s
end

-- the source in a few letters, for the left list: "Crafting", "by hand", "imported", "Auctions"
function O.fromShort(source)
  local s = O.from(source)
  if type(s) ~= "string" then return nil end
  s = s:match("^(.-) \194\183 ") or s
  return (s:gsub("^EverlookDB ", ""))
end

-- when, near now: "just now", "5 min ago", "today 08:08", "yesterday 21:40", "30 Dec" (with the year when it isn't
-- this year). now: the time to count from (server time by default).
function O.ago(at, now)
  at = tonumber(at)
  if not at then return nil end
  now = tonumber(now) or O.now()
  local d = now - at
  if d >= 0 and d < 60 then return "just now" end
  if d >= 0 and d < 3600 then return ("%d min ago"):format(math.floor(d / 60)) end
  local day = date("%Y%m%d", at)
  if day == date("%Y%m%d", now) then return "today " .. date("%H:%M", at) end
  if day == date("%Y%m%d", now - 86400) then return "yesterday " .. date("%H:%M", at) end
  return date(date("%Y", at) == date("%Y", now) and "%d %b" or "%d %b %Y", at)
end

-- when the list was last made or changed (unix seconds), or nil for a list from before this was recorded
function O.touched(l)
  if type(l) ~= "table" then return nil end
  return tonumber(l.updatedAt) or tonumber(l.at) or tonumber(l.createdAt)
end

-- The lines Shopping lists shows for l, in the list view and in the left list's tooltip:
--   made:    "Made by Why · 01 Jan 04:58 · EverlookDB Crafting (Merchant's Favor)"
--            (or "Made: not recorded (older list)")
--   why:     the reason, or nil
--   changed: "Changed 05:10" (the same day, by the same character from the same place), "Changed 02 Jan 05:10 by Alt",
--            or nil when it wasn't changed after it was made. A list made again counts as changed.
function O.lines(l)
  if type(l) ~= "table" then return nil end
  local dot = " \194\183 "
  local made, at = nil, tonumber(l.at or l.createdAt)
  if at or l.by then
    made = "Made by " .. O.who(l.by) .. dot .. O.when(at) .. (l.source and (dot .. O.fromLong(l.source)) or "")
  else
    made = "Made: not recorded (older list)"
  end
  local changed
  local up = tonumber(l.updatedAt)
  if up and (not at or O.when(up) ~= O.when(at)) then
    if not at and not l.by then
      -- nothing else to compare with: say it all
      changed = "Changed by " .. O.who(l.updatedBy) .. dot .. O.when(up)
        .. (l.updatedSource and (dot .. O.fromLong(l.updatedSource)) or "")
    else
      local sameDay = at and date("%Y%m%d", up) == date("%Y%m%d", at)
      changed = "Changed " .. (sameDay and date("%H:%M", up) or O.when(up))
      if l.updatedBy and l.updatedBy ~= l.by then changed = changed .. " by " .. O.who(l.updatedBy) end
      if l.updatedSource and l.updatedSource ~= l.source then changed = changed .. dot .. O.fromLong(l.updatedSource) end
    end
  end
  return made, l.why, changed
end

-- The plan the list was made from, cleaned: { total, n, at, source, openCmd } or nil. Without a total it is the sum
-- of the planned searches. planned: l.planned.
function O.plan(p, planned, source)
  if type(p) ~= "table" and type(planned) ~= "table" then return nil end
  p = type(p) == "table" and p or {}
  local sum, n, at = 0, 0, nil
  for _, x in pairs(planned or {}) do
    n = n + 1
    if x.each then sum = sum + x.each * (x.count or 0) end
    at = at or x.at
  end
  local total = tonumber(p.total) or (sum > 0 and sum or nil)
  if not total then return nil end
  local cmd = clean(p.openCmd, 60)
  if cmd and not cmd:find("^/") then cmd = nil end
  return { total = math.floor(total + 0.5), n = tonumber(p.n) or (n > 0 and n or nil), at = tonumber(p.at) or at or O.now(),
    source = clean(p.source) or source, openCmd = cmd }
end

-- "Plan: 75g 01s for 8 materials, priced 01 Jan 04:58", or nil. money(copper) gives the coins.
function O.planLine(l, money)
  local p = type(l) == "table" and l.plan
  if type(p) ~= "table" or not p.total then return nil end
  money = money or ns.money or tostring
  local what = p.n and (" for %d %s"):format(p.n, p.n == 1 and "material" or "materials") or ""
  return ("Plan: %s%s, priced %s"):format(money(p.total), what, O.when(p.at))
end

-- Runs the plan's slash command ("/ecraft guide"): the addon that made the list opens its plan. true when it ran.
function O.openPlan(l)
  local p = type(l) == "table" and l.plan
  local cmd = type(p) == "table" and p.openCmd
  if type(cmd) ~= "string" then return false end
  local word, rest = cmd:match("^(/%S+)%s*(.-)$")
  if not word then return false end
  word = word:lower()
  for key, fn in pairs(SlashCmdList or {}) do
    local i = 1
    while true do
      local s = _G["SLASH_" .. key .. i]
      if not s then break end
      if s:lower() == word then return (pcall(fn, rest or "")) end
      i = i + 1
    end
  end
  return false
end

-- the line for one search: "Added by Why · 01 Jan 04:58 · imported", or nil when not recorded
function O.searchLine(l, q)
  local a = type(l) == "table" and type(l.added) == "table" and l.added[q]
  if type(a) ~= "table" then return nil end
  local dot = " \194\183 "
  return "Added by " .. O.who(a.by) .. dot .. O.when(a.at) .. (a.source and (dot .. O.from(a.source)) or "")
end

-- The one reply after "Add to shopping list", in every window (EverlookDB Crafting says the same): names the list.
-- updated: the list was there already and now holds these.
function ns.shoppingSaid(n, name, updated)
  local what = ("%d %s"):format(n or 0, n == 1 and "item" or "items")
  local line = updated and ("Updated your shopping list \"%s\": %s."):format(tostring(name or ""), what)
    or ("Added %s to your shopping list \"%s\"."):format(what, tostring(name or ""))
  return line .. " It's ready at the auction house."
end

-- How many to buy: what the crafts need minus what you have, never below 0.
function R.toBuy(need, have, crafts)
  local total = (tonumber(need) or 0) * math.max(1, math.floor(tonumber(crafts) or 1))
  return math.max(0, total - (tonumber(have) or 0))
end

-- The search for one item, in the Advanced search language: its exact name, in quotes.
function R.query(name)
  name = tostring(name or ""):gsub('"', "")
  return ('name is "%s"'):format(name)
end

-- One row per material: { id, name, need (for all crafts), have, buy, tick, price, at (when the price was seen) }.
--   mats = { { id, need per craft, price each, when seen }, ... } (as the crafting box works them out)
--   haveOf(id) and nameOf(id) come from the game.
function R.rows(mats, crafts, haveOf, nameOf)
  crafts = math.max(1, math.floor(tonumber(crafts) or 1))
  local out = {}
  for _, m in ipairs(mats or {}) do
    local have = haveOf and haveOf(m[1]) or 0
    local buy = R.toBuy(m[2], have, crafts)
    out[#out + 1] = { id = m[1], name = nameOf and nameOf(m[1]) or ("item " .. m[1]), need = m[2] * crafts,
      have = have, buy = buy, tick = buy > 0, price = m[3], at = m[4] }
  end
  return out
end

-- What the ticked rows cost at the lowest price: total copper and how many ticked rows have no price.
function R.total(rows)
  local sum, unpriced = 0, 0
  for _, r in ipairs(rows or {}) do
    if r.tick and (r.buy or 0) > 0 then
      if r.price then sum = sum + r.price * r.buy else unpriced = unpriced + 1 end
    end
  end
  return sum, unpriced
end

-- Saves the ticked rows (with something to buy) as a list named after the recipe, into lists (db.lists).
-- A list with the same name is updated in place. Returns the list and whether it was new, or nil when nothing is
-- ticked. info: { why, source } (ns.listOrigin): who made it and why, kept on the list.
function R.save(lists, recipeName, rows, info)
  local queries, want, items, planned = {}, {}, {}, nil
  for _, r in ipairs(rows or {}) do
    local n = math.floor(tonumber(r.buy) or 0)
    if r.tick and n > 0 then
      local q = R.query(r.name)
      if not want[q] then queries[#queries + 1] = q end
      want[q] = (want[q] or 0) + n
      if r.id then items[q] = r.id end   -- Buy this list goes by the item, not its name
      -- what the plan said one costs (another addon's estimate, through the API)
      local each = tonumber(r.each)
      if each and each > 0 then
        planned = planned or {}
        local p = planned[q] or { count = 0, each = math.floor(each + 0.5), at = tonumber(r.at) }
        p.count = p.count + n
        planned[q] = p
      end
    end
  end
  info = O.info(info)
  local plan = O.plan(info.plan, planned, O.clean(info.source))
  if #queries == 0 then return nil end
  local name = tostring(recipeName or ""):match("^%s*(.-)%s*$")
  if name == "" then name = "Shopping list" end
  for i, l in ipairs(lists) do
    if l.name == name then
      -- the new amounts are what to buy now: what was bought for the old ones no longer counts
      l.queries, l.want, l.items, l.got, l.countHave = queries, want, items, nil, nil
      -- a plan of the old amounts no longer fits: only the new one counts
      l.planned, l.plan, l.check = planned, plan, nil
      l.added = {}
      O.changed(l, info, queries)
      return l, false, i
    end
  end
  local l = { name = name, queries = queries, want = want, items = items, planned = planned, plan = plan }
  O.made(l, info)
  lists[#lists + 1] = l
  return l, true, #lists
end

-- A list from item counts (the profit finder, and other addons through EverlookDBAuctionsAPI.addShoppingList):
-- items = { { itemID, count[, each] }, ... } (or { itemID =, count =, each =, at = }: each is the planned price of one,
-- in copper); the same item twice adds up. nameOf(id) gives the item's name, or nil while
-- the game hasn't loaded it. Returns the list, whether it was new and its index, or nil and why: "no name",
-- "no items", or "loading" plus the ids whose names aren't known yet (try again in a moment). info: as R.save.
function R.saveCounts(lists, listName, items, nameOf, info)
  if type(lists) ~= "table" then return nil, "no lists" end
  local name = tostring(listName or ""):match("^%s*(.-)%s*$")
  if name == "" then return nil, "no name" end
  local rows, loading = {}, {}
  for _, it in ipairs(type(items) == "table" and items or {}) do
    local id = type(it) == "table" and math.floor(tonumber(it[1] or it.itemID or it.id) or 0) or 0
    local n = type(it) == "table" and math.floor(tonumber(it[2] or it.count) or 0) or 0
    if id > 0 and n > 0 then
      local itemName = nameOf and nameOf(id)
      if not itemName or itemName == "" then
        loading[#loading + 1] = id
      else
        local pl = type(it) == "table" and type(it.planned) == "table" and it.planned or nil
        local each = type(it) == "table" and tonumber(it[3] or it.each or (pl and pl.each)) or nil
        rows[#rows + 1] = { id = id, name = itemName, buy = n, tick = true, each = each,
          at = type(it) == "table" and tonumber(it.at or (pl and pl.at)) or nil }
      end
    end
  end
  if #loading > 0 then return nil, "loading", loading end
  if #rows == 0 then return nil, "no items" end
  return R.save(lists, name, rows, info)
end
