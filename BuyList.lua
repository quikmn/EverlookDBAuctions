-- EverlookDB Auctions: Buy this list. A guided walk through a shopping list at the open auction house, one item at a
-- time, in a small box of its own in the middle of the screen (move it by its title bar; it stays where you put it):
--   "Buy 60 Light Leather?"  [Yes] [Skip]
--   Yes looks at the live auctions and shows the cheapest way to get that many: how many at which price, the total
--   and the price each, and a warning when that is far above the usual price, when fewer are listed than wanted, or
--   when your max price leaves some out.
--   [Buy for 1g 32s]  one click buys it. Stackable goods: the auction house is asked for the exact price first (a
--   price quote buys nothing), and the button shows that price. Single items: each click buys one.
--   Then the next item, until the list is done, with what was bought, skipped and spent. Each item bought shows a card at
--   the top of the screen with a coin chime ("Bought 12 Mageroyal for 3s 48c"), and a list bought in full shows one
--   more ("Alchemy skill-up: all 14 bought") and closes the box by itself.
-- Nothing is ever bought without your click on Buy, and every Buy click buys once.
-- What is still needed: the list's amount minus what was bought on earlier runs (list.got) and, for lists that count
-- what you have (list.countHave: imported lists), minus what is in your bags and bank (and on your alts when
-- EverlookDB Crafting counts them).
-- Saved: list.got[query] = { n = bought so far, base = what you had when buying started }, list.max[query] = the
-- most to pay for one, in copper. Only items and amounts, never a player name.

local _, ns = ...
local UI, T = ns.UI, ns.T
local money, num = ns.money, ns.num

local W = {}
ns.buyList = W

local QUOTE_WAIT = 8      -- seconds to wait for a price quote
local BUY_WAIT = 8        -- seconds to wait for word about a purchase
local PRICEY = 1.5        -- an average this many times the usual price is "far above"
local MAX_REQUOTES = 3    -- price quotes asked again on their own for one item, before Get the price takes a click

local function AH() return C_AuctionHouse or {} end

local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  local okCall, a = pcall(fn, ...)
  if okCall then return a end
end

local function okv(v)
  if ns.ok then return ns.ok(v) end
  return v
end

local function plain(text) return (tostring(text or ""):gsub("|", "||")) end

---------------------------------------------------------------------------------------------------------------------
-- The logic (no frames; tests/run.py uses these directly)

-- What you have of an item: bags and bank (the game's count, right now), what waits in your mail, and your alts'
-- bags, bank and mail (Inventory.lua), unless EverlookDB Crafting's "Don't count my alts' materials" is on.
function W.haveOf(id)
  local n = try(C_Item and C_Item.GetItemCount, id, true, false, true) or 0
  local api, cdb = rawget(_G, "EverlookCraftAPI"), rawget(_G, "EverlookCraftDB")
  local noAlts = type(cdb) == "table" and type(cdb.settings) == "table" and cdb.settings.noAlts
  local I = ns.inventory
  if I and I.count and I.store() then
    local r = I.count(id)
    for _, e in ipairs(r and r.chars or {}) do
      if e.me then n = n + e.mail
      elseif not noAlts then n = n + e.bags + e.bank + e.mail end
    end
  elseif api and type(api.stock) == "function" and not noAlts then
    local s = try(api.stock, id)
    if type(s) == "table" and tonumber(s.alts) then n = n + s.alts end
  end
  return n
end

-- How many of a list's item are still to buy, and how many it wants. have: what you have now.
function W.need(l, q, have)
  local want = math.floor(tonumber(l.want and l.want[q]) or 0)
  local g = l.got and l.got[q]
  local got = g and g.n or 0
  if l.countHave then
    local base = g and g.base or have or 0
    return math.max(0, want - math.max(have or 0, base + got)), want
  end
  return math.max(0, want - got), want
end

-- The item behind a random-stat name ("Bandit Cloak of the Bear" is a Bandit Cloak): the name before an " of ",
-- trying the last one first ("Robe of the Archmage of Power"). nil when no part is an item.
function W.baseOf(name, idOf)
  if not idOf or type(name) ~= "string" then return nil end
  local cuts, from = {}, 1
  while true do
    local s = name:find(" of ", from, true)
    if not s then break end
    cuts[#cuts + 1] = s
    from = s + 1
  end
  for i = #cuts, 1, -1 do
    local id = idOf(name:sub(1, cuts[i] - 1))
    if id then return id end
  end
end

-- The list's items to buy, in its order: { { q, id, name, max } } (searches without an amount are left out).
function W.entries(l, idOf)
  local out = {}
  for _, q in ipairs(l.queries or {}) do
    local want = l.want and l.want[q]
    local name = q:match('^name is "(.*)"$')
    if want and want > 0 and name then
      local id = l.items and l.items[q] or (idOf and (idOf(name) or W.baseOf(name, idOf)))
      if id then
        local max, maxText = l.max and l.max[q], nil
        -- a price formula ("80% of median"): worked out for this item now; one that isn't known pays nothing
        if type(max) == "string" then
          maxText = max
          max = ns.formulaFor and ns.formulaFor(max, id)
          max = max and math.floor(max) or 0
        end
        out[#out + 1] = { q = q, id = id, name = name, max = max, maxText = maxText }
      end
    end
  end
  return out
end

-- Is the entry one version of an item (its name isn't the item's own: "Bandit Cloak of the Bear")? Unknown names
-- count as a version, so nothing else is ever bought in its place.
function W.versioned(e)
  local info = ns.itemInfo and ns.itemInfo(e.id)
  local base = info and info[1]
  if not base and C_Item and C_Item.GetItemNameByID then base = try(C_Item.GetItemNameByID, e.id) end
  return not base or tostring(base):lower() ~= tostring(e.name):lower()
end

-- The cheapest way to get `want` from the live auctions (rows cheapest first: { unit, qty or others, mine }).
-- Returns { take = { { unit, n, row } }, got, cost, avg, avail (listed by others within max), overMax (listed above
-- it) }.
function W.plan(rows, want, commodity, max)
  local sorted = {}
  for _, r in ipairs(rows or {}) do sorted[#sorted + 1] = r end
  table.sort(sorted, function(a, b) return (a.unit or math.huge) < (b.unit or math.huge) end)
  local p = { take = {}, got = 0, cost = 0, avail = 0, overMax = 0 }
  for _, r in ipairs(sorted) do
    local n
    if commodity then n = r.others or r.qty or 0 else n = (r.mine or not r.auctionID) and 0 or (r.qty or 1) end
    if r.unit and r.unit > 0 and n > 0 then
      if max and r.unit > max then
        p.overMax = p.overMax + n
      else
        p.avail = p.avail + n
        local t = math.min(n, want - p.got)
        if t > 0 then
          p.take[#p.take + 1] = { unit = r.unit, n = t, row = r }
          p.got, p.cost = p.got + t, p.cost + t * r.unit
        end
      end
    end
  end
  p.avg = p.got > 0 and math.floor(p.cost / p.got + 0.5) or nil
  return p
end

-- The usual price of one: its market value (ns.marketValue: two weeks of full scans), else the middle of the last 30
-- days' daily lows (3 days or more), else the last scan's median, else its lowest price. nil when nothing is known.
function W.usual(id)
  local okV, v = pcall(ns.marketValue or function() end, id)
  if okV and type(v) == "number" and v > 0 then return v end
  local h = ns.historyFor and ns.historyFor(id) or {}
  if #h >= 3 then
    local lows = {}
    for i, d in ipairs(h) do lows[i] = d[2] end
    table.sort(lows)
    return lows[math.floor((#lows + 1) / 2)]
  end
  local row = ns.scanRowFor and ns.scanRowFor(id .. ":0")
  if row and row.med then return row.med end
  local it = ns.itemFor and ns.itemFor(id)
  return it and it[1] or nil
end

-- What a list should cost at usual prices (W.usual): for what is
-- still needed. Returns { total, priced = n, unpriced = { names }, each = { [query] = { need, usual, cost } } }.
function W.estimate(l, idOf)
  local out = { total = 0, priced = 0, unpriced = {}, each = {} }
  if not l then return out end
  for _, e in ipairs(W.entries(l, idOf)) do
    local need = W.need(l, e.q, W.haveOf(e.id))
    if need > 0 then
      local usual = W.usual(e.id)
      -- a vendor that sells it for less, at your price (your reputation and other discounts, VendorPrice.lua)
      local vend, how = nil, nil
      if ns.vendorPrice then vend, how = ns.vendorPrice.of(e.id) end
      if vend and vend > 0 and not (usual and usual <= vend) then usual = vend else vend, how = nil, nil end
      if usual and usual > 0 then
        local cost = math.floor(usual * need + 0.5)
        out.total, out.priced = out.total + cost, out.priced + 1
        out.each[e.q] = { need = need, usual = usual, cost = cost, vendor = how }
      else
        out.unpriced[#out.unpriced + 1] = e.name
        out.each[e.q] = { need = need }
      end
    end
  end
  return out
end

-- "26% over the usual price" (red from PRICEY's share up), "8% under the usual price" (green), "about the usual price"
function W.vsUsual(avg, usual)
  if not (avg and usual and usual > 0) then return nil end
  local pct = math.floor((avg / usual - 1) * 100 + 0.5)
  if pct >= 5 then
    local c = avg > usual * PRICEY and "|cffef5d5d" or "|cffffd100"
    return ("%s%d%% over the usual price|r (usually %s each)"):format(c, pct, money(usual))
  elseif pct <= -5 then
    return ("|cff6fd16f%d%% under the usual price|r (usually %s each)"):format(-pct, money(usual))
  end
  return ("About the usual price (%s each)"):format(money(usual))
end

-- The same in a few words, for the purchase card: "about the usual price", "12% over the usual price", nil unknown
function W.vsUsualShort(avg, usual)
  if not (avg and usual and usual > 0) then return nil end
  local pct = math.floor((avg / usual - 1) * 100 + 0.5)
  if pct >= 5 then return ("%d%% over the usual price"):format(pct) end
  if pct <= -5 then return ("%d%% under the usual price"):format(-pct) end
  return "about the usual price"
end

-- The purchase card's lines for one item: "Bought 12 Mageroyal for 3s 48c", "29c each, about the usual price"
function W.boughtCard(name, n, cost, usual)
  local each = n > 0 and math.floor(cost / n + 0.5) or 0
  local vs = W.vsUsualShort(each, usual)
  return ("Bought %s %s for %s"):format(num(n), plain(name), money(cost)),
    ("%s each%s"):format(money(each), vs and (", " .. vs) or "")
end

-- The card when a list is done: "Alchemy skill-up: all 14 bought", "9g 36s in total (plan 9g 50s)", and a note.
-- t: the tally; total: the materials in the walk; spent: copper; plan: the plan's total or nil.
-- Returns title, line, note and whether every material was bought or already there (the box may then close).
function W.doneCard(listName, t, total, spent, plan)
  local full = #t.skipped == 0 and #t.none == 0
  for _, b in ipairs(t.bought) do if b.want and b.n < b.want then full = false end end
  local got = #t.bought + #t.enough
  local title
  if full and #t.enough == 0 then title = ("%s: all %d bought"):format(plain(listName), total)
  elseif full then title = ("%s: all %d done"):format(plain(listName), total)
  else title = ("%s: %d of %d done"):format(plain(listName), got, total) end
  local line = ("%s in total"):format(money(spent)) .. (plan and (" (plan %s)"):format(money(plan)) or "")
  local notes = {}
  if #t.enough > 0 then notes[#notes + 1] = ("%d you had already."):format(#t.enough) end
  if not full then notes[#notes + 1] = "What's left is in the box." end
  if #t.bought > 0 then notes[#notes + 1] = "Everything bought is in your mailbox." end
  return title, line, table.concat(notes, " "), full
end

-- The lines that explain a plan: how many at which price (the first few prices), then the total.
function W.planLines(p)
  local lines, shown = {}, 0
  local groups = {}
  for _, t in ipairs(p.take) do
    local g = groups[#groups]
    if g and g.unit == t.unit then g.n = g.n + t.n else groups[#groups + 1] = { unit = t.unit, n = t.n } end
  end
  for _, g in ipairs(groups) do
    shown = shown + 1
    if shown <= 4 then
      lines[#lines + 1] = ("%s at %s each"):format(num(g.n), money(g.unit))
    end
  end
  if #groups > 4 then lines[#lines + 1] = ("and %d more prices"):format(#groups - 4) end
  if p.got > 1 then lines[#lines + 1] = ("Total %s, about %s each"):format(money(p.cost), money(p.avg)) end
  return lines
end

-- The box's figures as rows, label left and amount right, one amount per row (0.60.1: amounts in sentences wrapped
-- in the middle and their coins came loose). A row is { label, value, tone } (tone "good", "warn", "bad" or nil);
-- { gap = true } is a small space.
--   Each                       1g 7s 17c       (several prices: "8 at, each" per price, then "Average each")
--   Total for 12               12g 86s
--   Planned each               1g 5s
--   vs usual (1g 2s each)      5% over
function W.planRows(p, planEach, usual)
  local rows = {}
  local groups = {}
  for _, t in ipairs(p.take) do
    local g = groups[#groups]
    if g and g.unit == t.unit then g.n = g.n + t.n else groups[#groups + 1] = { unit = t.unit, n = t.n } end
  end
  if #groups == 1 then
    rows[#rows + 1] = { "Each", money(groups[1].unit) }
  else
    for i = 1, math.min(4, #groups) do rows[#rows + 1] = { ("%s at, each"):format(num(groups[i].n)), money(groups[i].unit) } end
    if #groups > 4 then rows[#rows + 1] = { ("and %d more prices"):format(#groups - 4), "" } end
  end
  if p.got > 1 then rows[#rows + 1] = { ("Total for %s"):format(num(p.got)), money(p.cost) } end
  if #groups > 1 and p.avg then rows[#rows + 1] = { "Average each", money(p.avg) } end
  if planEach then rows[#rows + 1] = { "Planned each", money(planEach) } end
  if usual and usual > 0 and p.avg then
    local pct = math.floor((p.avg / usual - 1) * 100 + 0.5)
    local v, tone = "about the same", nil
    if pct >= 5 then v, tone = ("%d%% over"):format(pct), p.avg > usual * PRICEY and "bad" or "warn"
    elseif pct <= -5 then v, tone = ("%d%% under"):format(-pct), "good" end
    rows[#rows + 1] = { ("vs usual (%s each)"):format(money(usual)), v, tone }
  end
  return rows
end

-- The one verdict line under a plan: against the plan's price when the list has one, else the usual price.
-- Returns the text and its tone, or nil.
function W.planVerdict(avg, planEach, usual)
  if not avg then return nil end
  if planEach and planEach > 0 then
    local pct = math.floor((avg / planEach - 1) * 100 + 0.5)
    if pct >= 1 then return ("%d%% over the plan's price"):format(pct), pct >= 30 and "warn" or nil end
    if pct <= -1 then return ("%d%% under the plan's price"):format(-pct), "good" end
    return "At the plan's price", "good"
  end
  local vs = W.vsUsualShort(avg, usual)
  if not vs then return nil end
  local tone = avg > usual * PRICEY and "bad" or (avg < usual * 0.95 and "good") or nil
  return (vs:gsub("^%l", string.upper)), tone
end

-- A list with a plan: what was spent against it and what is left, as rows.
--   Bought so far              2g 24s 25c
--   Plan total                 8g 93s 66c
--   Left, plan prices          ~6g 93s 66c
--   Left, prices at 05:12      ~7g 10s        ("Left, prices now  press Check prices" before a check)
function W.progressRows(l, idOf, haveOf)
  if not (l and type(l.plan) == "table" and l.plan.total) then return nil end
  local p = W.progress(l, idOf, haveOf)
  local rows = { { "Bought so far", money(p.spent) }, { "Plan total", money(p.plan) },
    { "Left, plan prices", "~" .. money(p.leftPlan) } }
  if p.leftNow then
    local d = date or (os and os.date)
    local at = l.check.at and d and (d("%Y%m%d", l.check.at) == d("%Y%m%d") and d("%H:%M", l.check.at)
      or ns.listOrigin and ns.listOrigin.when(l.check.at)) or "?"
    rows[#rows + 1] = { ("Left, prices at %s"):format(at), "~" .. money(p.leftNow) }
  else
    rows[#rows + 1] = { "Left, prices now", "press Check prices", "dim" }
  end
  return rows
end

-- What was bought, as rows: the total, then each item with what it cost.
function W.summaryRows(t)
  local rows, spent, n = {}, 0, 0
  for _, b in ipairs(t.bought) do spent, n = spent + b.cost, n + 1 end
  rows[#rows + 1] = { ("Bought %d item%s"):format(n, n == 1 and "" or "s"), money(spent) }
  for _, b in ipairs(t.bought) do
    local short = b.want and b.n < b.want and (" (of %s)"):format(num(b.want)) or ""
    rows[#rows + 1] = { ("  %s %s%s"):format(num(b.n), plain(b.name), short), money(b.cost), "dim" }
  end
  return rows, spent
end

-- Warnings for a plan: fewer than wanted (and why), far above the usual price.
function W.warnings(p, want, usual, max)
  local out = {}
  if p.got == 0 then
    if p.overMax > 0 then
      out[#out + 1] = ("None under your max of %s each (%s listed above it)."):format(money(max), num(p.overMax))
    else
      out[#out + 1] = "None for sale right now."
    end
    return out
  end
  if p.got < want then
    if p.overMax > 0 then
      out[#out + 1] = ("Only %s under your max of %s (you want %s)."):format(num(p.got), money(max), num(want))
    else
      out[#out + 1] = ("Only %s listed (you want %s)."):format(num(p.got), num(want))
    end
  end
  if usual and usual > 0 and p.avg and p.avg > usual * PRICEY and p.avg - usual >= 50 then
    out[#out + 1] = ("Far above the usual price: about %s each, %d%% over the usual %s."):format(money(p.avg),
      math.floor((p.avg / usual - 1) * 100 + 0.5), money(usual))
  end
  return out
end

-- The end: what was bought, skipped and spent.
function W.summaryLines(t)
  local lines = {}
  local spent, n = 0, 0
  for _, b in ipairs(t.bought) do spent, n = spent + b.cost, n + 1 end
  lines[#lines + 1] = ("Bought %d item%s for %s."):format(n, n == 1 and "" or "s", money(spent))
  for _, b in ipairs(t.bought) do
    local short = b.want and b.n < b.want and (" (of %s)"):format(num(b.want)) or ""
    lines[#lines + 1] = ("  %s %s%s  %s"):format(num(b.n), plain(b.name), short, money(b.cost))
  end
  local function names(list) local o = {} for k, v in ipairs(list) do o[k] = plain(v) end return table.concat(o, ", ") end
  if #t.skipped > 0 then lines[#lines + 1] = "Skipped: " .. names(t.skipped) end
  if #t.none > 0 then lines[#lines + 1] = "None to buy: " .. names(t.none) end
  if #t.enough > 0 then lines[#lines + 1] = "Had enough: " .. names(t.enough) end
  return lines, spent
end

---------------------------------------------------------------------------------------------------------------------
-- The walk

local run          -- the walk going on: { list, entries, i, step, tally, cur }
local render, search, ask, finishItem, requestQuote, cancelQuote
local events = {}
W.events = events

local function db() return ns.db and ns.db() end

local function setStatus(text, color)
  if run then run.status, run.statusColor = text, color end
end

local function after(secs, fn)
  local r, c = run, run and run.cur
  C_Timer.After(secs, function() if run == r and run and run.cur == c then fn() end end)
end

-- Notes a purchase in the list (bought so far, and what you had when buying started).
local function noteBought(l, q, n, have, cost)
  l.got = l.got or {}
  local g = l.got[q]
  if not g then
    g = { n = 0, base = l.countHave and have or nil }
    l.got[q] = g
  end
  g.n = g.n + n
  if cost then g.cost = (g.cost or 0) + cost end   -- what it cost (0.59): Buy this list's "Bought so far"
end

function ask(i)
  local r = run
  if not r then return end
  cancelQuote()
  while i <= #r.entries do
    local e = r.entries[i]
    local have = W.haveOf(e.id)
    local need, want = W.need(r.list, e.q, have)
    if need > 0 then
      r.i, r.step = i, "ask"
      r.cur = { e = e, need = need, want = want, have = have, max = e.max, maxText = e.maxText, n = 0, cost = 0, requotes = 0 }
      render()
      return
    end
    r.tally.enough[#r.tally.enough + 1] = e.name
    i = i + 1
  end
  r.i, r.step, r.cur = #r.entries + 1, "done", nil
  ns.listBuying = nil
  if ns.ahq then ns.ahq.cancel("buylist") end
  if ns.shoppingRefresh then pcall(ns.shoppingRefresh) end
  -- the list done: a card at the top, and the box closes by itself when everything was bought. One row's Buy (a
  -- walk of one item) already had its item card.
  if #r.tally.bought > 0 and W.toast then
    local _, spentNow = W.summaryLines(r.tally)
    local full
    if #r.entries > 1 then
      local p = type(r.list.plan) == "table" and r.list.plan.total and W.progress(r.list) or nil
      local title, line, note
      title, line, note, full = W.doneCard(r.list.name, r.tally, #r.entries, p and p.spent or spentNow, p and p.plan)
      W.toast({ title = title, line = line, note = note, done = true })
    else
      full = #r.tally.skipped == 0 and #r.tally.none == 0
    end
    if full then run = nil; if W.frame then W.frame:Hide() end; return end
  end
  render()
end

local function nextItem() if run then ask(run.i + 1) end end

-- The item's live auctions, read the way the buy panel reads them (Buy.lua).
local function commodityRows(id)
  local rows = {}
  for i = 1, (try(AH().GetNumCommoditySearchResults, id) or 0) do
    local x = try(AH().GetCommoditySearchResultInfo, id, i)
    if x then
      local q = okv(x.quantity) or 0
      local mine = okv(x.numOwnerItems) or 0
      rows[#rows + 1] = { unit = okv(x.unitPrice), qty = q, others = q - mine }
    end
  end
  return rows
end

local function itemRows(key)
  local rows = {}
  for i = 1, (try(AH().GetNumItemSearchResults, key) or 0) do
    local x = try(AH().GetItemSearchResultInfo, key, i)
    if x then
      local buy = okv(x.buyoutAmount)
      if buy and buy <= 0 then buy = nil end
      -- yours or your account's other characters' (where the game says so): never bought
      rows[#rows + 1] = { auctionID = okv(x.auctionID), unit = buy, qty = okv(x.quantity) or 1,
        mine = okv(x.containsOwnerItem) == true or okv(x.containsAccountItem) == true }
    end
  end
  return rows
end

W.commodityRows, W.itemRows = commodityRows, itemRows

---------------------------------------------------------------------------------------------------------------------
-- The plan against now (a list made with a plan: list.planned, list.plan; RecipeList.lua's ns.listOrigin)

W.OVER_PLAN = 0.30   -- 30% or more over the planned price of one: the row is marked, the Buy button turns orange

-- The planned price of one for a search, or nil.
function W.planEach(l, q)
  local p = l and type(l.planned) == "table" and l.planned[q]
  return type(p) == "table" and tonumber(p.each) or nil
end

-- How far each is over the plan, in whole percent, when it is W.OVER_PLAN or more; else nil.
function W.overPlan(l, q, each)
  local plan = W.planEach(l, q)
  if not (plan and plan > 0 and each) then return nil end
  if each < plan * (1 + W.OVER_PLAN) then return nil end
  return math.floor((each / plan - 1) * 100 + 0.5)
end

-- "+7g 39s (+10%)" or "-1g 02s (-3%)": the difference between two totals, with its sign.
-- whole percent, rounded half away from zero (-4.5 is -5, 4.5 is 5)
local function pctOf(x) return x >= 0 and math.floor(x + 0.5) or -math.floor(-x + 0.5) end

function W.diffText(now, plan)
  if not (now and plan) then return nil end
  local d = now - plan
  local pct = plan > 0 and pctOf(d / plan * 100) or 0
  if d == 0 then return "the same (0%)" end
  return ("%s%s (%s%d%%)"):format(d > 0 and "+" or "-", money(math.abs(d)), d > 0 and "+" or "-", math.abs(pct))
end

-- Every item of the list still to buy, the plan against now. nowOf(e, need) gives { each, cost, listed } (cost: for
-- the whole need, listed: how many are up) or nil when there is no price now. Returns
-- { rows = { { q, id, name, need, planEach, planCost, nowEach, nowCost, listed, pct, over } }, plan, now (the totals
-- over the rows that have both prices), both (how many rows have both), noPlan, noNow (names) }.
function W.compare(l, idOf, nowOf, haveOf)
  local out = { rows = {}, plan = 0, now = 0, both = 0, noPlan = {}, noNow = {} }
  if not l then return out end
  haveOf = haveOf or W.haveOf
  for _, e in ipairs(W.entries(l, idOf)) do
    local need = W.need(l, e.q, haveOf(e.id))
    if need > 0 then
      local r = { q = e.q, id = e.id, name = e.name, need = need, planEach = W.planEach(l, e.q) }
      r.planCost = r.planEach and math.floor(r.planEach * need + 0.5) or nil
      local now = nowOf and nowOf(e, need)
      if type(now) == "table" and tonumber(now.each) then
        r.nowEach = math.floor(now.each + 0.5)
        r.nowCost = math.floor((tonumber(now.cost) or r.nowEach * need) + 0.5)
        r.listed = tonumber(now.listed)
      end
      if r.planEach and r.nowEach and r.planEach > 0 then
        r.pct = pctOf((r.nowEach / r.planEach - 1) * 100)
        r.over = r.nowEach >= r.planEach * (1 + W.OVER_PLAN)
        out.plan, out.now, out.both = out.plan + r.planCost, out.now + r.nowCost, out.both + 1
      end
      if not r.planEach then out.noPlan[#out.noPlan + 1] = e.name end
      if not r.nowEach then out.noNow[#out.noNow + 1] = e.name end
      out.rows[#out.rows + 1] = r
    end
  end
  return out
end

-- The line under the table: "Plan 75g 01s · Now 82g 40s · +7g 39s (+10%)" over the items with both prices.
function W.totalsLine(cmp)
  if not cmp or cmp.both == 0 then return nil end
  return ("Plan %s  \194\183  Now %s  \194\183  %s"):format(money(cmp.plan), money(cmp.now), W.diffText(cmp.now, cmp.plan))
end

-- One line per item up 30% or more: "Bolt of Runecloth: +200%, 29s 99c each now vs 9s 90c planned".
function W.overLines(cmp)
  local out = {}
  for _, r in ipairs(cmp and cmp.rows or {}) do
    if r.over then
      out[#out + 1] = ("%s: +%d%%, %s each now vs %s planned"):format(plain(r.name), r.pct, money(r.nowEach), money(r.planEach))
    end
  end
  return out
end

-- What was spent on the list so far (list.got[q].cost, from 0.59) and what is left at the plan and at the last check:
-- { spent, plan (the plan's total), leftPlan, leftNow, unplanned (items still to buy without a plan) }.
function W.progress(l, idOf, haveOf)
  local out = { spent = 0, leftPlan = 0, leftNow = nil, unplanned = 0 }
  if not l then return out end
  haveOf = haveOf or W.haveOf
  for _, g in pairs(l.got or {}) do out.spent = out.spent + (tonumber(g.cost) or 0) end
  out.plan = type(l.plan) == "table" and l.plan.total or nil
  local now = type(l.check) == "table" and type(l.check.now) == "table" and l.check.now or nil
  if now then out.leftNow = 0 end
  for _, e in ipairs(W.entries(l, idOf)) do
    local need = W.need(l, e.q, haveOf(e.id))
    if need > 0 then
      local each = W.planEach(l, e.q)
      if each then out.leftPlan = out.leftPlan + each * need else out.unplanned = out.unplanned + 1 end
      local n = now and now[e.q]
      local nowEach = type(n) == "table" and tonumber(n.each) or tonumber(n)
      if out.leftNow and nowEach then out.leftNow = out.leftNow + nowEach * need
      elseif out.leftNow and each then out.leftNow = out.leftNow + each * need end
    end
  end
  out.leftPlan = math.floor(out.leftPlan + 0.5)
  if out.leftNow then out.leftNow = math.floor(out.leftNow + 0.5) end
  return out
end

-- The lines Buy this list shows for a list with a plan, one figure each:
--   "Bought so far   14g 69s of the plan's 75g 01s"
--   "Left at plan    about 60g 32s"
--   "Left at now     about 67g 10s (checked 05:12)"
function W.progressLines(l, idOf, haveOf)
  if not (l and type(l.plan) == "table" and l.plan.total) then return nil end
  local p = W.progress(l, idOf, haveOf)
  local lines = { ("Bought so far: %s of the plan's %s"):format(money(p.spent), money(p.plan)),
    ("Left, at the plan's prices: about %s"):format(money(p.leftPlan)) }
  if p.leftNow then
    local d = date or (os and os.date)
    local at = l.check.at and d and (d("%Y%m%d", l.check.at) == d("%Y%m%d") and d("%H:%M", l.check.at)
      or ns.listOrigin and ns.listOrigin.when(l.check.at)) or "?"
    lines[#lines + 1] = ("Left, at prices checked %s: about %s"):format(at, money(p.leftNow))
  else
    lines[#lines + 1] = "Left, at prices now: press Check prices on the list"
  end
  return lines
end

---------------------------------------------------------------------------------------------------------------------
-- Check prices: every item of a list priced now. At the open auction house: its live auctions, item by item
-- through the addon's search queue (AHQuery.lua: paced, never more than the server allows, nothing bought); away
-- from it: the lowest price of the newest scan, with the scan's age. Saved as list.check.

-- The newest scan's price for one: { each = lowest, cost = each * need, listed, at } or nil.
function W.scanNow(e, need)
  local it = ns.itemFor and ns.itemFor(e.id)
  if not (it and it[1]) then return nil end
  return { each = it[1], cost = it[1] * need, listed = it[2], at = it[4] }
end

local checking   -- { list, entries, i, now = {}, onStep, onDone }

function W.checking(l) return checking ~= nil and (l == nil or checking.list == l) end

local function checkFinish(how, dataAt)
  local c = checking
  checking = nil
  if not c then return end
  c.list.check = { at = (GetServerTime and GetServerTime()) or time(), how = how, dataAt = dataAt, now = c.now }
  if ns.ahq then ns.ahq.cancel("listcheck") end
  if c.onDone then pcall(c.onDone, c.list.check) end
end

-- The live auctions of one entry, cheapest way to get `need`: cb({ each, cost, listed }) or cb(nil).
local function liveOne(e, need, done)
  local Q = ns.ahq
  local said = false
  local function cb(x) if not said then said = true; done(x) end end
  Q.browse(e.name, e.id, { owner = "listcheck", confirmEmpty = true }, function(answer)
    if not (answer and answer.ok) then cb(nil); return end
    if #answer.entries == 0 then cb({ none = true }); return end
    local keys = Q.pickKeys(answer.entries, e.name, Q.nameOf)
    if not keys or #keys == 0 then cb(nil); return end
    local info = try(AH().GetItemKeyInfo, keys[1])
    local stack = ns.itemInfo and ns.itemInfo(e.id)
    local commodity = (stack and (stack[10] or 1) or 1) > 1
    if info and okv(info.isCommodity) ~= nil then commodity = okv(info.isCommodity) and true or false end
    local got, left = {}, #keys
    for _, key in ipairs(keys) do
      Q.items(key, { owner = "listcheck", commodity = commodity, onFail = function() left = -1; cb(nil) end },
        function(k, _, final)
          if not final or left < 0 then return end
          got[#got + 1] = commodity and W.commodityRows(e.id) or W.itemRows(k)
          left = left - 1
          if left > 0 then return end
          local rows = {}
          for _, list in ipairs(got) do for _, x in ipairs(list) do rows[#rows + 1] = x end end
          local p = W.plan(rows, need, commodity, nil)
          if p.got == 0 then cb({ none = true }); return end
          -- fewer listed than needed: the rest at the dearest price taken, so the figure is never too low
          local cost = p.cost
          if p.got < need then cost = cost + (need - p.got) * p.take[#p.take].unit end
          cb({ each = math.floor(cost / need + 0.5), cost = cost, listed = p.avail })
        end)
    end
  end)
end

local function checkStep()
  local c = checking
  if not c then return end
  c.i = c.i + 1
  local e = c.entries[c.i]
  if not e then checkFinish("live"); return end
  if c.onStep then pcall(c.onStep, c.i, #c.entries, e.name) end
  liveOne(e, e.need, function(now)
    if checking ~= c then return end
    if now and now.each then c.now[e.q] = now
    elseif now and now.none then c.now[e.q] = { none = true } end
    checkStep()
  end)
end

-- Prices every item of l still to buy. onStep(i, n, name) as each item is asked for (live only), onDone(check).
-- Returns "live" (under way) or "scan" (done at once), or nil and why ("busy": buying or checking already).
function W.checkPrices(l, onStep, onDone)
  if not l then return nil, "no list" end
  if checking or (run and run.list == l and run.step ~= "done") then return nil, "busy" end
  local idOf = ns.listImport and ns.listImport.idOf
  local entries = {}
  for _, e in ipairs(W.entries(l, idOf)) do
    local need = W.need(l, e.q, W.haveOf(e.id))
    if need > 0 then e.need = need; entries[#entries + 1] = e end
  end
  checking = { list = l, entries = entries, i = 0, now = {}, onStep = onStep, onDone = onDone }
  local open = _G.AuctionHouseFrame and AuctionHouseFrame:IsShown() and ns.ahq and ns.ahq.browse
  if open and #entries > 0 then
    checkStep()
    return "live"
  end
  local oldest
  for _, e in ipairs(entries) do
    local now = W.scanNow(e, e.need)
    if now then
      checking.now[e.q] = { each = now.each, cost = now.cost, listed = now.listed }
      if now.at and (not oldest or now.at < oldest) then oldest = now.at end
    end
  end
  checkFinish("scan", oldest)
  return "scan"
end

function W.stopCheck() if checking then checkFinish("live") end end

-- The saved check as nowOf for W.compare.
function W.checkedNow(l)
  local now = l and type(l.check) == "table" and l.check.now or {}
  return function(e)
    local n = now[e.q]
    if type(n) == "table" and n.each then return n end
  end
end

local function makePlan()
  local c = run and run.cur
  if not c then return end
  c.plan = W.plan(c.rows, c.need - c.n, c.commodity, c.max)
  c.usual = c.usual or W.usual(c.e.id)
  c.warn = W.warnings(c.plan, c.need - c.n, c.usual, c.max)
  run.step = "plan"
  if c.commodity and c.plan.got > 0 then
    local d = db()
    -- asking for a price needs a click on WoW Forever (the game blocks it from code: ADDON_ACTION_BLOCKED, a BugSack
    -- error): only ask by itself where a client has shown it allows that (quoteByClick == false)
    if d and d.quoteByClick == false then requestQuote() end
  end
  render()
end

function search()
  local r = run
  local c = r and r.cur
  if not c then return end
  cancelQuote()
  r.step, c.err, c.plan = "search", nil, nil
  if not ns.ahq then c.err = "This client can't search the auction house."; r.step = "plan"; render(); return end
  ns.ahq.cancel("buylist")
  local stack = ns.itemInfo and ns.itemInfo(c.e.id)
  c.commodity = (stack and (stack[10] or 1) or 1) > 1   -- until the auction house's own key says
  local function noAnswer()
    if run ~= r or r.cur ~= c then return end
    c.err = "The auction house didn't answer."
    r.step = "plan"
    render()
  end
  ns.ahq.browse(c.e.name, c.e.id, { owner = "buylist", front = true, confirmEmpty = true }, function(answer)
    if run ~= r or r.cur ~= c then return end
    if not answer.ok then noAnswer(); return end
    if #answer.entries == 0 then
      c.rows = {}
      makePlan()
      return
    end
    local keys, unnamed = ns.ahq.pickKeys(answer.entries, c.e.name, ns.ahq.nameOf)
    -- a random-stat version ("of the Bear") that no listing is named as: never buy another version instead
    if unnamed and W.versioned(c.e) then
      c.err = ("No %s found: not listed right now, or the auction house hasn't named its versions yet."):format(c.e.name)
      r.step = "plan"
      render()
      return
    end
    local info = try(AH().GetItemKeyInfo, keys[1])
    if info and okv(info.isCommodity) ~= nil then c.commodity = okv(info.isCommodity) and true or false end
    local got, left = {}, #keys
    for _, key in ipairs(keys) do
      ns.ahq.items(key, { owner = "buylist", front = true, commodity = c.commodity, onFail = noAnswer },
        function(k, _, final)
          if run ~= r or r.cur ~= c then return end
          got[ns.ahq.keyText(k)] = c.commodity and commodityRows(c.e.id) or itemRows(k)
          if not final then return end
          left = left - 1
          if left > 0 then return end
          local rows = {}
          for _, list in pairs(got) do for _, x in ipairs(list) do rows[#rows + 1] = x end end
          c.rows = rows
          makePlan()
        end)
    end
  end)
  render()
end

-- The action gate (AHQuery.lua): a price quote or a purchase is one auction house action at a time, never while a
-- search of ours is out.
local gateAct
local function gateFree()
  local Q = ns.ahq
  if Q and Q.actFree then return (Q.actFree()) and true or false end
  return true
end
local function gateEnd()
  local a = gateAct
  gateAct = nil
  if a and ns.ahq and ns.ahq.actEnd then ns.ahq.actEnd(a) end
end
local dropped   -- below
-- Whether the auction house takes an action now; false (and says why) when it can't. Only looks: the call goes out
-- first, and the gate (with its listeners and panel updates) is taken after it (gateBegin).
local function gateCheck()
  local Q = ns.ahq
  if not (Q and Q.actFree) then return true end
  local free, why = Q.actFree()
  if free then return true end
  setStatus(Q.actText(why), T.mute)
  render()
  return false
end
-- Takes the gate for an action of `kind` whose call just went out.
local function gateBegin(kind)
  gateEnd()
  local Q = ns.ahq
  if not (Q and Q.actBegin) then return true end
  gateAct = Q.actBegin(kind, { onDropped = function() if dropped then dropped() end end, sent = true })
  return true
end

-- The action log (AHQuery.lua): every price request and purchase says how it ended. When they keep getting no
-- answer the status line says so (and chat, once): logEnd goes after the status line the outcome sets.
local logRec
local function logStart(kind, what, okCall, ret)
  local Q = ns.ahq
  if logRec and Q and Q.logEnd then pcall(Q.logEnd, logRec, "stopped") end
  logRec = nil
  if not (Q and Q.logStart) then return end
  local okL, e = pcall(Q.logStart, kind, what, { ok = okCall and true or false, ret = ret })
  if okL then logRec = e end
end
local function logEnd(how, why, rec)
  rec = rec or logRec
  local Q = ns.ahq
  if not (rec and Q and Q.logEnd) then return end
  local okL, warn = pcall(Q.logEnd, rec, how, why)
  if okL and warn then setStatus(warn, T.bad) end
end

function cancelQuote()
  local c = run and run.cur
  if c and (c.quote or c.quoting) and AH().CancelCommoditiesPurchase then pcall(AH().CancelCommoditiesPurchase) end
  if c and c.quoting then gateEnd() end
  if c then c.quote, c.quoting, c.waitReady = nil, nil, nil end
end

-- Asks the auction house for the exact price of the planned amount (buys nothing).
local quoteCall, quoteBlocked = false, false

function requestQuote()
  local c = run and run.cur
  if not (c and c.plan and c.plan.got > 0) or c.pending then return end
  if c.quoting or c.waitReady then return end   -- one on its way: another click would cancel it and start over
  -- right after a search the auction house drops anything else sent to it: wait until it says it's ready
  local ready = AH().IsThrottledMessageSystemReady
  if ready then
    local okR, isReady = pcall(ready)
    if okR and isReady == false then
      c.waitReady = true
      setStatus(nil)
      render()
      return
    end
  end
  cancelQuote()
  if not AH().StartCommoditiesPurchase then c.quoteFailed = true; return end
  if not gateCheck() then return end
  -- the game can block this without a click; it then says so while the call runs, naming the call or just "UNKNOWN()"
  quoteCall, quoteBlocked = true, false
  local okCall, err = pcall(AH().StartCommoditiesPurchase, c.e.id, c.plan.got)
  quoteCall = false
  if quoteBlocked then
    logStart("quote", c.e.name, false, "blocked by the game")
    c.quoteFailed = true; render(); return
  end
  logStart("quote", c.e.name, okCall, err)
  if not okCall then c.quoteFailed = true; return end
  gateBegin("quote")
  -- what the plan said this amount costs: the quote is checked against it, and against your max
  local ask = { qty = c.plan.got, cost = c.plan.cost }
  c.quoting, c.quoteFailed = ask, nil
  after(QUOTE_WAIT, function()
    if c.quoting == ask then
      cancelQuote()
      gateEnd()
      -- dropped because the auction house was busy (another search went out): ask again by itself once it's ready
      local ready = AH().IsThrottledMessageSystemReady
      local okR, isReady = pcall(ready or function() return true end)
      if okR and isReady == false and (c.requotes or 0) < MAX_REQUOTES then
        c.requotes = (c.requotes or 0) + 1
        c.waitReady = true
        logEnd("dropped", "busy: asked again")
        render()
        return
      end
      c.quoteFailed = true
      setStatus("The auction house didn't send a price. Press Get the price to ask again.", T.mute)
      logEnd("noanswer")
      render()
    end
  end)
end

local function buyNow()
  local r = run
  local c = r and r.cur
  if not (c and c.plan) or c.pending then return end
  if c.commodity then
    local quote = c.quote
    if not quote then requestQuote(); render(); return end   -- Get the price: asking for a price buys nothing
    local left = try(AH().GetQuoteDurationRemaining)
    if (type(left) == "number" and left <= 0) or (quote.endsAt and GetTime() >= quote.endsAt) then
      cancelQuote()
      c.quoteFailed = true
      setStatus("The price ran out, so nothing was bought. Press Get the price to ask again.", T.mute)
      render()
      return
    end
    if GetMoney() < quote.total then render(); return end
    if not AH().ConfirmCommoditiesPurchase then return end
    if not gateCheck() then return end
    local okCall, err = pcall(AH().ConfirmCommoditiesPurchase, c.e.id, quote.qty)
    c.quote = nil
    logStart("buy", c.e.name, okCall, err)
    if not okCall then setStatus("Couldn't buy: " .. tostring(err), T.bad); render(); return end
    gateBegin("confirm")
    c.pending, c.buying = "commodity", { qty = quote.qty, cost = quote.total }
  else
    local t = c.plan.take[1]
    local row = t and t.row
    if not (row and row.auctionID and row.unit) then return end
    if GetMoney() < row.unit then render(); return end
    if not AH().PlaceBid then return end
    if not gateCheck() then return end
    local okCall, err = pcall(AH().PlaceBid, row.auctionID, row.unit)
    logStart("buy", c.e.name, okCall, err)
    if not okCall then setStatus("Couldn't buy: " .. tostring(err), T.bad); render(); return end
    gateBegin("bid")
    c.pending, c.buying = row.auctionID, { qty = 1, cost = row.unit, row = row }
  end
  r.step = "buying"
  setStatus(nil)
  local mine, rec = c.pending, logRec
  after(BUY_WAIT, function()
    if c.pending == mine then
      gateEnd()
      c.pending, c.late, c.lateBuying, c.lateRec = nil, mine, c.buying, rec
      c.buying = nil
      setStatus("No word from the auction house about that purchase yet: check your mailbox before buying it again. Looking at the auctions again.", T.bad)
      logEnd("noanswer", nil, rec)
      search()
    end
  end)
  render()
end

-- A purchase went through: count it, then the next item (or the next one of the same item).
local function bought(b)
  local r = run
  local c = r and r.cur
  if not c or not b then return end
  gateEnd()
  logEnd("ok", nil, (not c.pending and c.lateRec) or nil)
  c.pending, c.buying, c.late, c.lateBuying, c.lateRec = nil, nil, nil, nil, nil
  c.n, c.cost = c.n + b.qty, c.cost + b.cost
  r.tally.spentNow = (r.tally.spentNow or 0) + b.cost
  noteBought(r.list, c.e.q, b.qty, c.have, b.cost)
  if ns.shoppingRefresh then pcall(ns.shoppingRefresh) end
  if b.row then
    -- one item of an auction: the rest of it is still up
    b.row.qty = (b.row.qty or 1) - 1
    if c.n < c.need then
      local p = W.plan(c.rows, c.need - c.n, false, c.max)
      if p.got > 0 then
        setStatus(("Bought %s of %s %s for %s so far."):format(num(c.n), num(c.need), plain(c.e.name), money(c.cost)), T.good)
        makePlan()
        return
      end
    end
  end
  setStatus(("Bought %s %s for %s."):format(num(c.n), plain(c.e.name), money(c.cost)), T.good)
  finishItem()
end

-- the card at the top of the screen for an item bought (W.toast)
local function itemCard(c)
  if not (c and c.n > 0 and W.toast) then return end
  local title, line = W.boughtCard(c.e.name, c.n, c.cost, W.usual(c.e.id))
  W.toast({ title = title, line = line, icon = try(C_Item and C_Item.GetItemIconByID, c.e.id) })
end

function finishItem()
  local r = run
  local c = r and r.cur
  if not c then return end
  if c.n > 0 then
    r.tally.bought[#r.tally.bought + 1] = { name = c.e.name, n = c.n, want = c.need, cost = c.cost }
    itemCard(c)
  end
  nextItem()
end

local function failed(text, why)
  local c = run and run.cur
  if not c then return end
  gateEnd()
  local rec = (not c.pending and c.lateRec) or nil
  c.pending, c.buying = nil, nil
  if c.late then c.late, c.lateBuying, c.lateRec = nil, nil, nil end
  setStatus(text, T.bad)
  logEnd("refused", why, rec)
  C_Timer.After(0.5, function() if run and run.cur == c then search() end end)
  render()
end

function W.yes()
  if not run or not run.cur then return end
  setStatus(nil)
  search()
end

function W.skip()
  local r = run
  if not r or not r.cur or r.cur.pending then return end
  local c = r.cur
  if c.n > 0 then
    r.tally.bought[#r.tally.bought + 1] = { name = c.e.name, n = c.n, want = c.need, cost = c.cost }
    itemCard(c)
  elseif c.plan and c.plan.got == 0 then
    r.tally.none[#r.tally.none + 1] = c.e.name
  else
    r.tally.skipped[#r.tally.skipped + 1] = c.e.name
  end
  setStatus(nil)
  nextItem()
end

-- The one gold button: what it does depends on the step.
function W.primary()
  local r = run
  if not r then return end
  local c = r.cur
  if r.step == "done" then W.stop(); return end
  if not c then return end
  if r.step == "ask" then W.yes(); return end
  if r.step == "plan" then
    if c.err then search(); return end
    if c.plan and c.plan.got == 0 then W.skip(); return end
    buyNow()
  end
end

-- The most to pay for one, from the box: saved in the list, and the plan worked out again.
function W.setMax(text)
  local c = run and run.cur
  if not c then return end
  text = tostring(text or ""):match("^%s*(.-)%s*$")
  local m = (text ~= "" and text:lower() ~= "any") and ns.listImport.money(text) or nil
  local formula
  if text ~= "" and text:lower() ~= "any" and not m then
    -- a price formula: 80% of median, max(vendor, low30), myfloor
    local v, why = ns.formulaFor and ns.formulaFor(text, c.e.id)
    if why then
      setStatus("Type a price like 25s or 1g 50s, or a price formula like 80% of median (empty: any price). " .. why, T.bad)
      render()
      return
    end
    formula, m = text, v and math.floor(v) or 0
  end
  c.max, c.maxText = m, formula
  local l = run.list
  l.max = l.max or {}
  l.max[c.e.q] = formula or m
  if run.step == "plan" and c.rows and not c.pending then makePlan() else render() end
end

-- only: one search of the list (a row's Buy button): just that item, with the same price check and Buy click
function W.start(l, only)
  if not l then return false, "no list" end
  if not (_G.AuctionHouseFrame and AuctionHouseFrame:IsShown()) then return false, "closed" end
  local entries = W.entries(l, ns.listImport and ns.listImport.idOf)
  if only then
    local one = {}
    for _, e in ipairs(entries) do if e.q == only then one[1] = e end end
    entries = one
  end
  if #entries == 0 then return false, "empty" end
  if ns.closeBuy then pcall(ns.closeBuy) end
  if run then cancelQuote() end
  run = { list = l, entries = entries, i = 0, tally = { bought = {}, skipped = {}, none = {}, enough = {} } }
  ns.listBuying = true
  W.show()
  ask(1)
  -- one row's Buy: that click was the Yes, so it looks at the auctions at once
  if only and run and run.step == "ask" then W.yes() end
  return true
end

function W.stop()
  local r = run
  if not r then if W.frame then W.frame:Hide() end return end
  if r.cur and r.cur.pending then return end   -- a purchase is on its way: wait for its answer
  cancelQuote()
  if r.step ~= "done" and r.cur then
    if r.cur.n > 0 then
      r.tally.bought[#r.tally.bought + 1] = { name = r.cur.e.name, n = r.cur.n, want = r.cur.need, cost = r.cur.cost }
    end
    r.cur = nil
    r.step = "done"
    r.stopped = true
    ns.listBuying = nil
    if ns.ahq then ns.ahq.cancel("buylist") end
    render()
    return
  end
  run = nil
  ns.listBuying = nil
  if ns.ahq then ns.ahq.cancel("buylist") end
  if W.frame then W.frame:Hide() end
end

W.state = function() return run end   -- for tests

---------------------------------------------------------------------------------------------------------------------
-- Events

function events.COMMODITY_PRICE_UPDATED(unit, total)
  local c = run and run.cur
  if not (c and c.quoting) then return end
  gateEnd()   -- the server answered: the quote is held, nothing is out
  logEnd("ok")
  total = okv(total)
  local ask = c.quoting
  c.quoting = nil
  if type(total) ~= "number" or total <= 0 then
    cancelQuote()
    c.quoteFailed = true
    setStatus("The auction house's price couldn't be read. Press Get the price to ask again.", T.bad)
    render()
    return
  end
  local secs = try(AH().GetQuoteDurationRemaining)
  if type(secs) ~= "number" or secs <= 0 then secs = 30 end
  local quote = { qty = ask.qty, total = total, unit = okv(unit), endsAt = GetTime() + math.max(1, secs - 1) }
  -- over the plan (some sold meanwhile), over your max, or the answer to an earlier request: never shown on the
  -- button, never paid. The quote is let go and the auctions looked at again (the buy panel does the same:
  -- ns.quoteVerdict in AHQuery.lua).
  local verdict = ns.quoteVerdict and ns.quoteVerdict(total, ask.qty, { listed = ask.cost, max = c.max })
  if verdict then
    c.quote = quote
    cancelQuote()
    c.requotes = (c.requotes or 0) + 1
    setStatus(verdict.text .. " Looking at the auctions again.", T.bad)
    if c.requotes >= MAX_REQUOTES then c.quoteFailed = true end
    search()
    return
  end
  c.quote = quote
  after(math.max(1, secs - 1), function()
    if c.quote == quote then
      cancelQuote()
      c.quoteFailed = true
      setStatus("The price ran out, so nothing was bought. Press Get the price to ask again.", T.mute)
      render()
    end
  end)
  render()
end

function events.COMMODITY_PRICE_UNAVAILABLE()
  local c = run and run.cur
  if not (c and (c.quoting or c.quote)) then return end
  cancelQuote()   -- the purchase is let go on the server too
  gateEnd()
  c.requotes = c.requotes + 1
  setStatus("That many aren't for sale any more (some sold meanwhile). Looking at the auctions again.", T.bad)
  logEnd("refused", "not that many for sale")
  if c.requotes >= MAX_REQUOTES then c.quoteFailed = true; render(); return end
  search()
end

function events.COMMODITY_PURCHASE_SUCCEEDED()
  local c = run and run.cur
  if not c then return end
  if c.pending == "commodity" then bought(c.buying)
  elseif c.late == "commodity" then bought(c.lateBuying) end
end

function events.COMMODITY_PURCHASE_FAILED()
  local c = run and run.cur
  if not (c and (c.pending == "commodity" or c.late == "commodity")) then return end
  failed("That purchase didn't go through, so nothing was paid (the auctions changed). Looking at them again.")
end

function events.AUCTION_HOUSE_PURCHASE_COMPLETED(auctionID)
  local c = run and run.cur
  if not c or auctionID == nil then return end
  if c.pending == auctionID then bought(c.buying)
  elseif c.late == auctionID then bought(c.lateBuying) end
end

function events.AUCTION_HOUSE_SHOW_ERROR(err)
  local c = run and run.cur
  if not (c and type(c.pending) == "number") then return end
  local row = c.buying and c.buying.row
  if row then row.qty = 0 end   -- gone or refused: not offered again
  local why = _G.AuctionHouseUtil and AuctionHouseUtil.GetErrorText and try(AuctionHouseUtil.GetErrorText, err)
  failed("The auction house refused it" .. ((why and why ~= "") and (": " .. why) or "") ..
    ". Nothing was paid. Looking at the auctions again.", why)
end

function events.PLAYER_MONEY() if run then render() end end

-- The server dropped the message (too busy): a quote or a purchase that was out wasn't sent, so nothing was bought.
dropped = function()
  local c = run and run.cur
  if not c then return end
  if c.quoting then
    cancelQuote()
    gateEnd()
    c.quoteFailed = true
    setStatus("The auction house was too busy to answer. Press Get the price again.", T.mute)
    logEnd("dropped")
    render()
  elseif c.pending then
    -- most likely not taken; its word still counts if it comes (the late slot)
    gateEnd()
    c.late, c.lateBuying, c.lateRec = c.pending, c.buying, logRec
    c.pending, c.buying = nil, nil
    setStatus("The auction house was too busy and may not have taken that: check your mailbox before buying it again. Looking at the auctions again.", T.bad)
    logEnd("dropped")
    search()
  end
end

-- the auction house is ready for the next message: a price quote that waited for it goes now
function events.AUCTION_HOUSE_THROTTLED_SYSTEM_READY()
  local c = run and run.cur
  if c and c.waitReady then
    c.waitReady = nil
    -- this event is no click: asking for the price from here is blocked by the game (2026-11-27, a BugSack
    -- "ADDON_ACTION_BLOCKED ... UNKNOWN()"). Ask again only where code may; else the button asks with the next click.
    local d = db()
    if d and d.quoteByClick == false then
      requestQuote()
    else
      setStatus("The auction house is ready: press Get the price.", T.mute)
    end
    render()
  end
end

-- Asking for a price can need a click on some clients: then Get the price takes one, from now on.
function events.ADDON_ACTION_BLOCKED(addon, fn)
  if addon ~= "EverlookDBAuctions" then return end
  if not (quoteCall or tostring(fn or ""):find("StartCommoditiesPurchase")) then return end
  quoteBlocked = true
  local d = db()
  if d then d.quoteByClick = true end
  local c = run and run.cur
  if c then c.quoting, c.quoteFailed = nil, true; render() end
end

function events.AUCTION_HOUSE_CLOSED()
  gateEnd()
  local r = run
  if not r then return end
  if r.cur and r.cur.n > 0 and r.step ~= "done" then
    r.tally.bought[#r.tally.bought + 1] = { name = r.cur.e.name, n = r.cur.n, want = r.cur.need, cost = r.cur.cost }
  end
  local lines = W.summaryLines(r.tally)
  if #r.tally.bought > 0 and ns.say then
    ns.say(("buying %s stopped: the auction house closed. %s"):format(plain(r.list.name), lines[1]))
  end
  run = nil
  ns.listBuying = nil
  if W.frame then W.frame:Hide() end
end

local ev = CreateFrame("Frame")
for e in pairs(events) do pcall(ev.RegisterEvent, ev, e) end
ev:SetScript("OnEvent", function(_, e, ...) local h = events[e]; if h then h(...) end end)
-- the one button turns on again once the auction house is free for an action
if ns.ahq and ns.ahq.onChange then ns.ahq.onChange(function() if run then render() end end) end

---------------------------------------------------------------------------------------------------------------------
-- The panel, docked to the right of the auction house window

local function makeFrame()
  if W.frame then return W.frame end
  local f = UI.own(CreateFrame("Frame", "EverlookAuctionsBuyList", UIParent))
  f:SetSize(W.WIDTH, W.HEIGHT)
  f:SetFrameStrata("DIALOG")   -- above the auction house
  f:SetToplevel(true)
  f:SetClampedToScreen(true)
  local d = db()
  local pos = d and type(d.buyListPos) == "table" and d.buyListPos
  if pos and tonumber(pos[3]) and tonumber(pos[4]) then
    f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos[3], pos[4])
  else
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
  end
  f:EnableMouse(true)
  -- moved by its title bar with the family's mover (EverlookUI), and kept there: by its top left corner
  local lib = LibStub and LibStub("EverlookUI-1", true)
  if lib and lib.Movable then
    lib.Movable(f, { name = "Auctions: Buy this list", onMoved = function(self)
      local dd = db()
      if dd and self:GetLeft() then dd.buyListPos = { "TOPLEFT", "BOTTOMLEFT", self:GetLeft(), self:GetTop() } end
    end })
  end
  local PLACE = T.places.shopping
  UI.panel(f, T.bg, T.edge)
  f:Hide()
  W.frame = f

  -- the title bar: the name, how far it got, Stop and close (close stops too). Dragging it moves the box.
  local bar = UI.titleBar and UI.titleBar(f, { title = "Buy this list", icon = "list", place = PLACE, iconColor = PLACE,
    onClose = function()
      W.stop()
      local r = W.state()
      if r and r.step == "done" and f:IsShown() then W.stop() end
    end })
  if not bar then
    UI.placeEdge(f, PLACE)
    f.title = UI.label(f, "BUY THIS LIST")
    f.title:SetTextColor(unpack(PLACE))
    f.title:SetPoint("TOPLEFT", 12, -12)
  end
  f.stopBtn = UI.button(f, "Stop", 50, 18, "small quiet")
  f.stopBtn:SetPoint("TOPRIGHT", -8, -8)
  f.stopBtn:SetScript("OnClick", function() W.stop() end)
  UI.tip(f.stopBtn, "Stop buying", "What was bought so far stays ticked off on the list.")
  f.progress = UI.text(f, "mute")
  f.progress:SetPoint("RIGHT", f.stopBtn, "LEFT", -8, 0)
  f.progress:SetJustifyH("RIGHT")
  if bar then
    bar:AddRight(f.stopBtn, 6)
    bar:AddRight(f.progress, 8)
  end
  f.listName = UI.text(f, "dim")
  f.listName:SetPoint("TOPLEFT", 12, bar and -34 or -28)
  f.listName:SetPoint("RIGHT", f, "RIGHT", -12, 0)

  f.icon = UI.icon(f, 32)
  f.icon:SetPoint("TOPLEFT", 12, -50)
  f.head = UI.text(f, "big")
  f.head:SetPoint("TOPLEFT", f.icon, "TOPRIGHT", 10, 0)
  f.head:SetPoint("RIGHT", f, "RIGHT", -12, 0)
  f.head:SetWordWrap(true)
  f.sub = UI.text(f, "dim")
  f.sub:SetPoint("TOPLEFT", f.head, "BOTTOMLEFT", 0, -4)
  f.sub:SetPoint("RIGHT", f, "RIGHT", -12, 0)

  -- the figures: rows with the label left and the amount right, never wrapped (W.setRows)
  f.grid = CreateFrame("Frame", nil, f)
  f.grid:SetPoint("TOPLEFT", 12, -96)
  f.grid:SetPoint("RIGHT", f, "RIGHT", -12, 0)
  f.grid:SetHeight(1)
  f.grid.rows = {}
  -- under them: the verdict and sentences, then warnings
  f.body = UI.text(f, "body")
  f.body:SetPoint("TOPLEFT", f.grid, "BOTTOMLEFT", 0, -6)
  f.body:SetPoint("RIGHT", f, "RIGHT", -12, 0)
  f.body:SetWordWrap(true)
  f.body:SetJustifyV("TOP")
  f.warn = UI.text(f, "body")
  f.warn:SetPoint("TOPLEFT", f.body, "BOTTOMLEFT", 0, -6)
  f.warn:SetPoint("RIGHT", f, "RIGHT", -12, 0)
  f.warn:SetWordWrap(true)
  f.warn:SetTextColor(unpack(T.bad))

  f.maxLabel = UI.label(f, "MAX EACH")
  f.maxLabel:SetPoint("BOTTOMLEFT", 12, 82)
  f.max = UI.input(f, 90, 22, { hint = "any price", max = 60 })
  f.max:SetPoint("LEFT", f.maxLabel, "RIGHT", 8, 0)
  f.max:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  f.max:HookScript("OnEditFocusLost", function(self) W.setMax(self:GetText()) end)
  UI.tip(f.max, "The most to pay for one", "Like 25s or 1g 50s, or a price formula like 80% of median or one of your My prices (myfloor). Empty: any price. Saved in the list.")

  f.status = UI.text(f, "dim")
  f.status:SetPoint("BOTTOMLEFT", 12, 44)
  f.status:SetPoint("RIGHT", f, "RIGHT", -12, 0)
  f.status:SetWordWrap(true)
  f.status:SetJustifyV("BOTTOM")
  if f.status.SetMaxLines then f.status:SetMaxLines(3) end

  f.go = UI.button(f, "Yes", 200, 28, "primary")
  f.go:SetPoint("BOTTOMRIGHT", -10, 10)
  f.go:SetScript("OnClick", function() W.primary() end)
  f.skip = UI.button(f, "Skip", 74, 28)
  f.skip:SetPoint("RIGHT", f.go, "LEFT", -6, 0)
  f.skip:SetScript("OnClick", function() W.skip() end)
  UI.tip(f.skip, "Skip this item", "Go on with the next item of the list.")
  return f
end

function W.show()
  local f = makeFrame()
  if not f then return end
  f:SetFrameStrata("DIALOG")
  f:Show()
  f:Raise()
end

---------------------------------------------------------------------------------------------------------------------
-- The purchase card: a small card at the top of the screen with a coin chime, like EverlookDB Crafting's pin card
-- (EverlookUI window chrome). Stays 5 seconds (longer while the mouse is on it), then fades.
-- c = { title, line, note, icon, done }. EverlookUI has no shared card yet; this is Auctions' own.
W.TOAST_SECS = 5
local toast, lastChime = nil, 0
local function makeToast()
  if toast then return toast end
  local lib = LibStub and LibStub("EverlookUI-1", true)
  local f = CreateFrame("Frame", "EverlookAuctionsBuyToast", UIParent)
  f:SetSize(380, 74)
  f:SetFrameStrata("FULLSCREEN_DIALOG")
  f:SetPoint("TOP", UIParent, "TOP", 0, -150)
  if lib and lib.WindowChrome and lib.MakeTheme then
    f.eluiTheme = lib.MakeTheme(T.accent)
    lib.WindowChrome(f, f.eluiTheme)
  else
    UI.panel(f, T.bg, T.edge)
  end
  f.icon = UI.icon(f, 32)
  f.icon:SetPoint("TOPLEFT", 14, -14)
  f.title = UI.text(f, "title")
  f.title:SetPoint("TOPLEFT", f.icon, "TOPRIGHT", 10, 0)
  f.title:SetPoint("RIGHT", -14, 0)
  f.line = UI.text(f, "accent")
  f.line:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -5)
  f.line:SetPoint("RIGHT", -14, 0)
  f.note = UI.text(f, "mute")
  f.note:SetPoint("TOPLEFT", f.line, "BOTTOMLEFT", 0, -5)
  f.note:SetPoint("RIGHT", -14, 0)
  f:EnableMouse(true)
  f.gen = 0
  local function later(secs)
    f.gen = f.gen + 1
    local g = f.gen
    C_Timer.After(secs, function()
      if g ~= f.gen or not f:IsShown() then return end
      if f:IsMouseOver() then later(2) return end
      if UIFrameFadeOut then
        UIFrameFadeOut(f, 0.6, 1, 0)
        C_Timer.After(0.65, function() if g == f.gen then f:Hide(); f:SetAlpha(1) end end)
      else
        f:Hide()
      end
    end)
  end
  f.later = later
  f:SetScript("OnEnter", function() f.gen = f.gen + 1; f:SetAlpha(1) end)
  f:SetScript("OnLeave", function() later(2) end)
  f:Hide()
  toast = f
  return f
end

function W.toast(c)
  local f = makeToast()
  f.icon:EdbSet(c.icon or (c.done and 133784) or 134400)
  f.title:SetText(c.title or "")
  f.line:SetText(c.line or "")
  f.note:SetText(c.note or "")
  f:SetHeight((c.note and c.note ~= "") and 90 or 74)
  f:SetAlpha(1)
  f:Show()
  -- the coin chime, once for cards that come together (the last item and the list done)
  local now = GetTime and GetTime() or 0
  if now - lastChime > 0.5 and PlaySound and SOUNDKIT then
    pcall(PlaySound, SOUNDKIT.LOOT_WINDOW_COIN_SOUND or 120, "Master")
    lastChime = now
  end
  f.later(W.TOAST_SECS)
  return f
end

W.WIDTH, W.HEIGHT = 340, 400
W.ROW_H, W.GAP_H = 16, 8
local TONES = { good = "good", warn = "warn", bad = "bad", dim = "dim" }

-- Fills the grid with rows ({ label, value, tone } or { gap = true }); returns its height.
function W.setRows(grid, rows)
  local y = 0
  local used = 0
  for _, row in ipairs(rows) do
    if row.gap then
      y = y + W.GAP_H
    else
      used = used + 1
      local r = grid.rows[used]
      if not r then
        r = {}
        r.v = UI.text(grid, "body")
        r.v:SetJustifyH("RIGHT")
        r.l = UI.text(grid, "body")
        r.l:SetJustifyH("LEFT")
        r.l:SetPoint("RIGHT", r.v, "LEFT", -8, 0)
        grid.rows[used] = r
      end
      r.v:ClearAllPoints()
      r.v:SetPoint("TOPRIGHT", grid, "TOPRIGHT", 0, -y)
      r.l:SetPoint("TOPLEFT", grid, "TOPLEFT", 0, -y)
      r.l:SetText(row[1] or "")
      r.v:SetText(row[2] or "")
      local tone = TONES[row[3] or ""]
      r.l:SetTextColor(unpack(row[3] == "dim" and T.dim or T.text))
      r.v:SetTextColor(unpack(tone and T[tone] or T.text))
      r.l:Show(); r.v:Show()
      y = y + W.ROW_H
    end
  end
  for i = used + 1, #grid.rows do grid.rows[i].l:Hide(); grid.rows[i].v:Hide() end
  grid:SetHeight(math.max(1, y))
  return y
end

function render()
  local f = W.frame
  local r = run
  if not f then return end
  if not r then f:Hide(); return end
  if not f:IsShown() then f:Show() end
  f.listName:SetText(plain(r.list.name))
  local c = r.cur
  local total = #r.entries
  f.progress:SetText(r.step == "done" and "" or ("%d of %d"):format(math.min(r.i, total), total))
  f.stopBtn:SetShown(r.step ~= "done")
  local go, skip = f.go, f.skip
  local body, warn, sub = {}, {}, ""
  local rows = {}
  local function toned(text, tone)
    local c = tone and T[tone]
    if not c then return text end
    return ("|cff%02x%02x%02x%s|r"):format(c[1] * 255, c[2] * 255, c[3] * 255, text)
  end
  local showMax = false
  local over   -- how far over the plan the price about to be paid is, in percent (the button turns orange)
  go:SetEnabled(true)
  skip:SetShown(true)

  if r.step == "done" or not c then
    f.icon:EdbSet(nil)
    f.head:SetText(r.stopped and "Stopped" or "Done")
    sub = (#r.tally.bought > 0) and "Everything bought is in your mailbox." or ""
    for _, row in ipairs((W.summaryRows(r.tally))) do rows[#rows + 1] = row end   -- names already made safe
    local t = r.tally
    local function names(list) local o = {} for k, v in ipairs(list) do o[k] = plain(v) end return table.concat(o, ", ") end
    if #t.skipped > 0 then body[#body + 1] = "Skipped: " .. names(t.skipped) end
    if #t.none > 0 then body[#body + 1] = "None to buy: " .. names(t.none) end
    if #t.enough > 0 then body[#body + 1] = "Had enough: " .. names(t.enough) end
    go:SetText("Close")
    skip:SetShown(false)
  else
    local e = c.e
    local qty = try(C_Item and C_Item.GetItemQualityByID, e.id)
    f.icon:EdbSet(try(C_Item and C_Item.GetItemIconByID, e.id) or 134400, qty)
    local left = c.need - c.n
    f.head:SetText(r.step == "ask" and ("Buy %s %s?"):format(num(left), plain(e.name)) or ("%s %s"):format(num(left), plain(e.name)))
    if r.list.countHave then
      sub = ("The list wants %s, you have %s"):format(num(c.want), num(c.have))
    elseif c.want > c.need then
      sub = ("%s of %s bought before"):format(num(c.want - c.need), num(c.want))
    else
      sub = ("The list wants %s"):format(num(c.want))
    end
    if c.n > 0 then sub = sub .. (", bought %s now"):format(num(c.n)) end
    showMax = r.step == "ask" or r.step == "plan"
    if r.step == "ask" then
      go:SetText("Yes")
      if r.i == 1 or not r.estimate then
        r.estimate = r.estimate or W.estimate(r.list, ns.listImport and ns.listImport.idOf)
        local est = r.estimate
        if est.priced > 1 then
          rows[#rows + 1] = { "Whole list, usual prices", "~" .. money(est.total) }
          if #est.unpriced > 0 then body[#body + 1] = ("%d without a price yet, not in the whole list's figure."):format(#est.unpriced) end
        end
      end
      local usual = c.usual or W.usual(e.id)
      c.usual = usual
      if usual and usual > 0 then
        rows[#rows + 1] = { "Usual each", money(usual) }
        rows[#rows + 1] = { ("This one, %s at usual"):format(num(left)), "~" .. money(math.floor(usual * left + 0.5)) }
      else
        body[#body + 1] = "No usual price for this one yet: the auctions will tell."
      end
      if c.maxText and c.max == 0 then
        body[#body + 1] = ("Paying at most %s each: not known for this item yet, so nothing is bought."):format(c.maxText)
      elseif c.maxText then
        rows[#rows + 1] = { ("Max each (%s)"):format(c.maxText), money(c.max) }
      elseif c.max then
        rows[#rows + 1] = { "Max each", money(c.max) }
      end
    elseif r.step == "search" then
      body[#body + 1] = "Looking at the auctions..."
      go:SetText("Looking...")
      go:SetEnabled(false)
    elseif r.step == "buying" then
      for _, row in ipairs(W.planRows(c.plan)) do rows[#rows + 1] = row end
      go:SetText("Buying...")
      go:SetEnabled(false)
      skip:SetShown(false)
    elseif r.step == "plan" then
      local p = c.plan
      if c.err then
        body[#body + 1] = c.err
        go:SetText("Try again")
      elseif p and p.got == 0 then
        for _, w in ipairs(c.warn or {}) do warn[#warn + 1] = w end
        go:SetText("Next item")
        skip:SetShown(false)
      elseif p then
        -- each, total, planned, vs usual; then one verdict line (the warning below says it when far above usual)
        local planEach = W.planEach(r.list, e.q)
        for _, row in ipairs(W.planRows(p, planEach, c.usual)) do rows[#rows + 1] = row end
        local v, tone = W.planVerdict(p.avg, planEach, c.usual)
        if v and not (not planEach and c.usual and p.avg > c.usual * PRICEY) then body[#body + 1] = toned(v, tone) end
        for _, w in ipairs(c.warn or {}) do warn[#warn + 1] = w end
        if c.commodity then
          if c.quote then
            over = W.overPlan(r.list, e.q, c.quote.qty and c.quote.qty > 0 and c.quote.total / c.quote.qty or nil)
            go:SetText("Buy for " .. money(c.quote.total) .. (over and (", %d%% over plan"):format(over) or ""))
            if GetMoney() < c.quote.total then
              go:SetEnabled(false)
              warn[#warn + 1] = ("Not enough money: you have %s."):format(money(GetMoney()))
            end
          elseif c.quoting or c.waitReady then
            go:SetText(c.waitReady and "Waiting for the auction house..." or "Getting the price...")
            go:SetEnabled(false)
          else
            go:SetText("Get the price")
          end
        else
          local t = p.take[1]
          over = W.overPlan(r.list, e.q, t.unit)
          go:SetText(("Buy 1 for %s"):format(money(t.unit)) .. (over and (", %d%% over plan"):format(over) or ""))
          if p.got > 1 then body[#body + 1] = ("One click buys one: %d to go."):format(p.got) end
          if GetMoney() < t.unit then
            go:SetEnabled(false)
            warn[#warn + 1] = ("Not enough money: you have %s."):format(money(GetMoney()))
          end
        end
        -- one auction house action at a time: off while a search or the last action is out
        if not gateFree() then go:SetEnabled(false) end
      end
    end
  end
  go:EdbWarn(over ~= nil)
  -- a list with a plan (EverlookDB Crafting's): what was spent against it and what is left, under the item's rows
  local pl = W.progressRows(r.list, ns.listImport and ns.listImport.idOf)
  if pl then
    if #rows > 0 then rows[#rows + 1] = { gap = true } end
    for _, row in ipairs(pl) do rows[#rows + 1] = row end
  end
  local gridH = W.setRows(f.grid, rows)
  f.sub:SetText(sub)
  f.body:SetText(table.concat(body, "\n"))
  f.warn:SetText(table.concat(warn, "\n"))
  -- the box grows to fit: rows, the verdict and warnings above the max field, status and buttons (120 px)
  local bodyH = (#body > 0 and (f.body:GetStringHeight() or 0) + 6 or 6)
  local warnH = (#warn > 0 and (f.warn:GetStringHeight() or 0) + 6 or 0)
  f:SetHeight(math.max(W.HEIGHT, math.ceil(96 + gridH + bodyH + warnH + 124)))
  f.maxLabel:SetShown(showMax)
  f.max:SetShown(showMax)
  if showMax and not f.max:HasFocus() then
    f.max:SetText(c and (c.maxText or c.max and ns.listImport.moneyText(c.max)) or "")
  end
  f.status:SetText(r.status or "")
  f.status:SetTextColor(unpack(r.statusColor or T.dim))
end
W.render = function() render() end

---------------------------------------------------------------------------------------------------------------------
-- /eah buy [list]

local function lists()
  local d = db()
  return d and d.lists or {}
end

-- Starts buying a list and says why when it can't.
function W.begin(l, only)
  local okStart, why = W.start(l, only)
  if okStart then return true end
  if why == "closed" then
    ns.say("open the auction house first, then press Buy this list on the Shopping tab (or /eah buy " .. plain(l and l.name:lower() or "<list>") .. ").")
  elseif why == "empty" then
    ns.say(("%s has no items with an amount to buy. Import a list (Shopping tab, Import) with amounts like \"60 Light Leather\"."):format(plain(l and l.name or "That list")))
  end
  return false
end

local prevSlash, prevHelp = ns.slash, ns.help
function ns.slash(msg)
  local name = msg:match("^buy%s+(.+)$")
  if msg == "buy" then
    local d = db()
    local all = lists()
    local l = all[math.max(1, math.min(d and d.listSel or 1, #all))]
    if not l then ns.say("no shopping lists yet. Import one: /eah import (auction house open)."); return true end
    W.begin(l)
    return true
  end
  if name then
    for _, l in ipairs(lists()) do
      if l.name:lower() == name then W.begin(l); return true end
    end
    local names = {}
    for i, l in ipairs(lists()) do if i <= 5 then names[#names + 1] = plain(l.name:lower()) end end
    ns.say(("no list called \"%s\". %s"):format(plain(name), #names > 0 and ("Your lists: " .. table.concat(names, ", ") .. ".") or "Import one with /eah import."))
    return true
  end
  return prevSlash and prevSlash(msg) or false
end
function ns.help()
  if prevHelp then prevHelp() end
  print("  /eah buy [list]  buy a shopping list item by item;  /eah import  paste a list of items to buy")
end
