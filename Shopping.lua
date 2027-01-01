-- EverlookDB Auctions: shopping lists.
--   The Shopping lists page of the main window (Hub.lua), the same at the auction house and away from it, with your
--   saved lists. A list is a name and a few searches in the Advanced search language
--   (slot is trinket and price lt 5g, "*of the eagle", ...). Run a list to see every search's results one after
--   another in Advanced search, each under its query, with live prices; run a single search the same way.
--   Save in Advanced search adds the search you just ran to the picked list.
--   Lists go in and out as plain text (Import / Export), one list per "# name" line and one item or search per line,
--   so they can be shared in chat or on a forum. Import reads items to buy in any common form ("60 Light Leather",
--   "Light Leather x60", item links, "2318 60", everlookdb.com's copy; ListImport.lua) and says which lines it
--   couldn't use. Buy this list walks through a list's items one at a time (BuyList.lua).
-- db.lists = { { name = "...", queries = { "...", ... }, want = { [query] = how many to buy } }, ... },
-- db.listSel = index of the picked list. want is there for lists made from a recipe (Crafting.lua, RecipeList.lua).
-- Every list says who made it, when, from where and why (by, at, source, why: RecipeList.lua's ns.listOrigin), under
-- its name and in the left list's tooltip. A list made with a plan (another addon's estimate) shows the plan, and
-- Check prices compares it with the auction house now (BuyList.lua's W.checkPrices and W.compare).
-- Searching never buys anything: buy from the results as usual.

local _, ns = ...
local UI, T = ns.UI, ns.T
local num, money = ns.num, ns.money
local C_GOOD, C_MUTE = UI.hex(T.good), UI.hex(T.mute)

local SH = {}
local ROW = 24
local LIST_ROW = 36        -- a list in the left column: its name, and who made or changed it when, from where
local NEW_FOR = 30 * 60    -- a list made or changed this long ago (or since login) is marked new
local FLASH_FOR = 0.9      -- seconds a row flashes when another addon adds or updates its list
-- when this session started (server time): lists made or changed since then are new
local SESSION = (GetServerTime and GetServerTime()) or (time and time()) or 0

-- Text with any | doubled, so a list name or search shows as typed (a lone | starts a WoW escape code).
local function plain(text) return (tostring(text or ""):gsub("|", "||")) end

local function lists()
  local db = ns.db()
  if not db then return {} end
  db.lists = db.lists or {}
  return db.lists
end

local function picked()
  local db = ns.db()
  local all = lists()
  if #all == 0 then return nil end
  db.listSel = math.max(1, math.min(db.listSel or 1, #all))
  return all[db.listSel], db.listSel
end

local function uniqueName(name)
  local taken = {}
  for _, l in ipairs(lists()) do taken[l.name] = true end
  if not taken[name] then return name end
  local n = 2
  while taken[name .. " (" .. n .. ")"] do n = n + 1 end
  return name .. " (" .. n .. ")"
end

local function newList(name, queries, info)
  local all = lists()
  local l = { name = uniqueName(name or "Shopping list"), queries = queries or {} }
  if ns.listOrigin then ns.listOrigin.made(l, info or { source = "You", why = "Made with New in Shopping lists" }) end
  all[#all + 1] = l
  ns.db().listSel = #all
  return l
end

---------------------------------------------------------------------------------------------------------------------
-- Plain text: "# name" starts a list, every other line that isn't empty is a search.

local function exportText(l)
  return ns.listImport.export(l, ns.listImport.moneyText)
end

---------------------------------------------------------------------------------------------------------------------
-- The tab

local render, renderCheck

local function setStatus(text, color)
  if not SH.frame then return end
  SH.frame.status:SetText(text or "")
  SH.frame.status:SetTextColor(unpack(color or T.dim))
end

-- Runs a list (or one search) in Advanced search: on Buy at the auction house, over the last scan away from it.
local function runList(l)
  if not l or #l.queries == 0 then setStatus("Add a search to the list first.", T.bad); return end
  if ns.openSearch then ns.openSearch() end
  if ns.queryList then ns.queryList(l) end
end

local function runOne(q)
  if ns.openSearch then ns.openSearch() end
  if ns.query then ns.query(q) end
end

-- The left column shows the lists newest first: by when they were last made or changed; lists from before that was
-- recorded at the bottom, in their saved order. SH.at[l] is each list's place in db.lists (db.listSel counts there).
local function sorted(all)
  local O = ns.listOrigin
  local out, at, when = {}, {}, {}
  for i, l in ipairs(all) do
    out[i], at[l] = l, i
    when[l] = O and O.touched(l) or nil
  end
  table.sort(out, function(a, b)
    local ta, tb = when[a], when[b]
    if ta and tb and ta ~= tb then return ta > tb end
    if (ta ~= nil) ~= (tb ~= nil) then return ta ~= nil end
    return at[a] < at[b]
  end)
  SH.at = at
  return out
end

-- made or changed in the last 30 minutes, or since login
local function isNew(l)
  local O = ns.listOrigin
  local t = O and O.touched(l)
  return t ~= nil and (t >= SESSION or O.now() - t < NEW_FOR)
end
SH.isNew = isNew   -- for the tests

-- the second line of a list's row: "Why · today 08:08 · Crafting" (the last change, else when it was made)
function SH.subLine(l)
  local O = ns.listOrigin
  if not O then return "" end
  local up = tonumber(l.updatedAt)
  local at = up or tonumber(l.at or l.createdAt)
  if not at then return "older list, not dated" end
  local by = up and l.updatedBy or l.by
  local src = O.fromShort(up and l.updatedSource or l.source)
  local dot = " \194\183 "
  return (by and (O.who(by) .. dot) or "") .. O.ago(at) .. (src and (dot .. src) or "")
end

local function buildListRow(L)
  local b = UI.row(L, LIST_ROW)
  b.count = UI.text(b, "mute")
  b.count:SetPoint("RIGHT", -8, 0)
  b.count:SetJustifyH("RIGHT")
  b.new = UI.badge(b, 30, 14)
  b.new:SetPoint("TOPRIGHT", -34, -4)
  b.name = UI.text(b, "body")
  b.name:SetPoint("TOPLEFT", 10, -5)
  b.name:SetPoint("RIGHT", -40, 0)
  b.sub = UI.text(b, "mute")
  b.sub:SetPoint("TOPLEFT", 10, -20)
  b.sub:SetPoint("RIGHT", -40, 0)
  -- the flash when another addon adds or updates this list (SH.flash)
  b.flash = b:CreateTexture(nil, "ARTWORK", nil, 1)
  b.flash:SetAllPoints()
  b.flash:SetColorTexture(T.accent[1], T.accent[2], T.accent[3], 1)
  b.flash:SetAlpha(0)
  b:SetScript("OnClick", function(self)
    if not self.real then return end
    ns.db().listSel = self.real
    SH.deleteArmed = nil
    SH.fresh = nil   -- picking a list keeps the one just made
    if ns.consumables then ns.consumables.close() end
    render()
  end)
  b:SetScript("OnDoubleClick", function(self) runList(self.item) end)
  UI.tip(b, function() return b.item and plain(b.item.name) end, function()
    local lines = {}
    local O, l = ns.listOrigin, b.item
    if O and l then
      local made, why, changed = O.lines(l)
      lines[#lines + 1] = plain(made)
      if why then lines[#lines + 1] = plain(why) end
      local pl = O.planLine(l, money)
      if pl then lines[#lines + 1] = pl end
      if changed then lines[#lines + 1] = plain(changed) end
      lines[#lines + 1] = ""
    end
    lines[#lines + 1] = "Click to open. Double-click to run it."
    return table.concat(lines, "\n")
  end)
  return b
end

local function fillListRow(b, l)
  local _, sel = picked()
  b.real = SH.at and SH.at[l]
  local new = isNew(l)
  b.new:SetShown(new)
  if new then b.new:EdbSet("new", T.accent) end
  b.name:SetPoint("RIGHT", new and b.new or b, new and "LEFT" or "RIGHT", new and -4 or -40, 0)
  b.name:SetText(plain(l.name))
  b.sub:SetText(plain(SH.subLine(l)))
  b.count:SetText(num(#l.queries))
  b.flash:SetAlpha(0)
  b:EdbSelect(b.real ~= nil and b.real == sel)
end

-- One flash over the row of list l, fading out (the only per-frame work, and only for FLASH_FOR seconds).
function SH.flash(l)
  local f = SH.frame
  if not (f and f:IsShown()) then return end
  SH.flashing, SH.flashT = l, 0
  local drv = SH.flasher or CreateFrame("Frame", nil, f)
  SH.flasher = drv
  drv:SetScript("OnUpdate", function(self, dt)
    SH.flashT = SH.flashT + (dt or 0)
    local a = SH.flashT >= FLASH_FOR and 0 or 0.28 * (1 - SH.flashT / FLASH_FOR)
    for _, row in ipairs(f.lists.rows or {}) do
      row.flash:SetAlpha(row:IsShown() and row.item == SH.flashing and a or 0)
    end
    if a == 0 then self:SetScript("OnUpdate", nil); SH.flashing = nil end
  end)
end

local function buildQueryRow(L)
  local b = UI.row(L, ROW)
  b.remove = UI.button(b, "Remove", 64, 18, "small danger")
  b.remove:SetPoint("RIGHT", -2, 0)
  b.run = UI.button(b, "Run", 44, 18, "small")
  b.run:SetPoint("RIGHT", b.remove, "LEFT", -4, 0)
  b.want = UI.text(b, "mute")
  b.want:SetPoint("RIGHT", b.run, "LEFT", -10, 0)
  b.want:SetJustifyH("RIGHT")
  b.text = UI.text(b, "body")
  b.text:SetPoint("LEFT", 10, 0)
  b.text:SetPoint("RIGHT", b.want, "LEFT", -8, 0)
  -- an item with an amount to buy: Buy (the item's price check, then one click buys what is still needed);
  -- a search without an amount: Run (its results in Advanced search)
  b.run:SetScript("OnClick", function()
    if not b.item then return end
    if b.buys and ns.buyList then ns.buyList.begin(picked(), b.item) else runOne(b.item) end
  end)
  b.remove:SetScript("OnClick", function()
    local l = picked()
    local at
    for i, x in ipairs(l and l.queries or {}) do if x == b.item then at = i end end
    if l and at then
      local q = table.remove(l.queries, at)
      local want = l.want and q and l.want[q]
      if l.want and q then l.want[q] = nil end
      local added = l.added and q and l.added[q]
      if added then l.added[q] = nil end
      if ns.listOrigin then ns.listOrigin.changed(l, { source = "You" }) end
      if SH.editing and SH.editing.query == q then SH.editing = nil end
      -- Undo (the button at the bottom right) puts it back where it was, with its amount
      if q then
        SH.undo = { list = l, fn = function()
          table.insert(l.queries, math.min(at, #l.queries + 1), q)
          if want then l.want = l.want or {}; l.want[q] = want end
          if added then l.added = l.added or {}; l.added[q] = added end
          return "Put back " .. plain(q) .. "."
        end }
        setStatus("Removed " .. plain(q) .. ". Undo puts it back.", T.dim)
      end
      render()
    end
  end)
  b:SetScript("OnClick", function(self)
    -- put it in the box to change it: Save then replaces it in place (Add while nothing is being changed)
    if self.item then
      SH.editing = { list = picked(), query = self.item }
      SH.frame.add:SetText(plain(self.item))
      SH.frame.add:SetFocus()
      render()
    end
  end)
  return b
end

-- A search with an amount that is bought in full (list.got): shown after the rest, dimmed.
local function boughtAll(l, q)
  local n = l.want and l.want[q]
  local g = l.got and l.got[q]
  return n ~= nil and g ~= nil and (g.n or 0) >= n
end

-- The searches in the order shown: still to buy first, then searches without an amount, then those bought in full;
-- each group in the list's own order (the saved order doesn't change). Also counts them for the summary.
function SH.queryOrder(l)
  local buy, plainQ, done = {}, {}, {}
  for _, q in ipairs(l.queries or {}) do
    if boughtAll(l, q) then done[#done + 1] = q
    elseif l.want and l.want[q] then buy[#buy + 1] = q
    else plainQ[#plainQ + 1] = q end
  end
  local out = {}
  for _, g in ipairs({ buy, plainQ, done }) do for _, q in ipairs(g) do out[#out + 1] = q end end
  return out, #buy, #done
end

local function fillQueryRow(b, q)
  local l = picked()
  local done = l and boughtAll(l, q)
  b.text:SetText(done and (C_MUTE .. plain(q) .. "|r") or (C_GOOD .. plain(q) .. "|r"))
  local n = l and l.want and l.want[q]
  local g = l and l.got and l.got[q]
  if n and g and g.n > 0 then
    b.want:SetText((g.n >= n and C_GOOD or "") .. ("%s of %s bought"):format(num(g.n), num(n)) .. (g.n >= n and "|r" or ""))
  else
    local txt = n and ((l.countHave and "need " or "buy ") .. num(n)) or ""
    -- cheaper at a vendor (at your price there): say so on the row, not only in the tooltip
    local est = n and SH.est
    local one = est and est.each[q]
    if one and one.vendor then txt = "|cff6fd16fvendor " .. money(one.usual) .. "|r  " .. txt end
    b.want:SetText(txt)
  end
  -- Buy when this row is an item with something still to buy, else Run
  local buys = false
  if l and n and ns.buyList then
    for _, e in ipairs(ns.buyList.entries(l, ns.listImport and ns.listImport.idOf)) do
      if e.q == q then buys = not (g and g.n >= n); break end
    end
  end
  b.buys = buys
  b.run:SetText(buys and "Buy" or "Run")
  b.run:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if buys then
      GameTooltip:SetText("Buy " .. num(n) .. " " .. plain(q:match('^name is "(.*)"$') or q))
      local est = ns.buyList.estimate and ns.buyList.estimate(l, ns.listImport and ns.listImport.idOf)
      local one = est and est.each[q]
      if one and one.cost and one.vendor then
        GameTooltip:AddLine(("Cheaper at a vendor: %s (%s each%s)."):format(money(one.cost), money(one.usual),
          one.vendor == "seen" and ", what you paid there" or one.vendor == "about" and ", with your usual vendor discount"
          or ", list price"), 0.4, 0.85, 0.4)
        GameTooltip:AddLine("Buy here buys from the auction house; get these at the vendor instead.", 1, 1, 1, true)
      elseif one and one.cost then
        GameTooltip:AddLine(("About %s at usual prices (%s each)."):format(money(one.cost), money(one.usual)), 1, 0.82, 0)
      end
      GameTooltip:AddLine("Shows the cheapest way to get what you still need and its price. Nothing is bought until you press Buy.", 1, 1, 1, true)
    else
      GameTooltip:SetText("Run this search")
      GameTooltip:AddLine("Its results show in Advanced search.", 1, 1, 1, true)
    end
    local added = ns.listOrigin and ns.listOrigin.searchLine(l, q)
    if added then GameTooltip:AddLine(plain(added), T.dim[1], T.dim[2], T.dim[3], true) end
    GameTooltip:Show()
  end)
  b.run:SetScript("OnLeave", function() GameTooltip:Hide() end)
end


-- The Check prices table for the picked list: live progress while it runs, else the last check's result.
function renderCheck(l)
  local f = SH.frame
  local c = f and f.cmp
  if not c then return end
  local B = ns.buyList
  local running = B and B.checking(l)
  local st = SH.checkStep
  for _, row in ipairs(c.rows) do for _, t in ipairs(row) do t:SetText("") end end
  c.total:SetText("")
  c.notes:SetText("")
  c.recalc:Hide()
  local showBar = running and st ~= nil
  c.barBg:SetShown(showBar)
  c.bar:SetShown(showBar)
  c.step:SetShown(showBar)
  for _, t in ipairs(c.head) do t:SetShown(not running) end
  if running then
    c.when:SetText("checking the auction house now...")
    if st then
      local w = c.barBg:GetWidth() or 0
      c.bar:SetWidth(math.max(1, w * (st.i - 1) / math.max(1, st.n)))
      c.step:SetText(("%d of %d: %s"):format(st.i, st.n, plain(st.name)))
    end
    return
  end
  local k = l and l.check
  if type(k) ~= "table" then c.when:SetText(""); return end
  local O = ns.listOrigin
  if k.how == "live" then
    c.when:SetText(("checked %s at the auction house (live auctions)"):format(O and O.when(k.at) or ""))
  else
    local age = k.dataAt and ns.ago and ns.ago(k.dataAt) or nil
    c.when:SetText(k.dataAt and ("the newest scan's lowest prices, from %s (%s)"):format(O and O.when(k.dataAt) or "?", age or "")
      or "no scan has these items: open the auction house and press Check prices")
  end
  local cmp = B.compare(l, ns.listImport and ns.listImport.idOf, B.checkedNow(l))
  local dash = C_MUTE .. "-|r"
  for i, r in ipairs(cmp.rows) do
    local row = c.rows[i]
    if not row then break end
    local hot = r.over and UI.hex(T.warn) or ""
    row[1]:SetText(hot .. plain(r.name) .. (hot ~= "" and "|r" or ""))
    row[2]:SetText(num(r.need))
    row[3]:SetText(r.planEach and money(r.planEach) or dash)
    row[4]:SetText(r.nowEach and money(r.nowEach) or (C_MUTE .. "none up|r"))
    row[5]:SetText(r.nowCost and money(r.nowCost) or dash)
    row[6]:SetText(r.pct and (hot .. (r.pct > 0 and "+" or "") .. r.pct .. "%" .. (hot ~= "" and "|r" or "")) or dash)
  end
  c.total:ClearAllPoints()
  c.total:SetPoint("TOPLEFT", 12, -34 - (math.min(#cmp.rows, #c.rows) + 1) * 17 - 8)
  c.total:SetPoint("RIGHT", c, "RIGHT", -12, 0)
  local notes = {}
  if #cmp.rows > #c.rows then notes[#notes + 1] = ("and %d more items (in the totals)"):format(#cmp.rows - #c.rows) end
  local line = B.totalsLine(cmp)
  if line then
    c.total:SetText(line .. (cmp.both < #cmp.rows and ("   " .. C_MUTE .. "(%d of %d items: those with both prices)|r"):format(cmp.both, #cmp.rows) or ""))
  elseif #cmp.rows == 0 then
    c.total:SetText("Nothing left to buy on this list.")
  else
    local sum = 0
    for _, r in ipairs(cmp.rows) do sum = sum + (r.nowCost or 0) end
    c.total:SetText(("Now %s for what is left%s"):format(money(sum), #cmp.noNow > 0 and (" (%d without a price now)"):format(#cmp.noNow) or ""))
  end
  for _, o in ipairs(B.overLines(cmp)) do notes[#notes + 1] = UI.hex(T.warn) .. o .. "|r" end
  for _, r in ipairs(cmp.rows) do
    if r.listed and r.listed < r.need then
      notes[#notes + 1] = ("%s: only %s up, %s needed: the rest will cost more or come later"):format(plain(r.name), num(r.listed), num(r.need))
    end
  end
  if #cmp.noPlan > 0 and l.plan then notes[#notes + 1] = ("Not in the plan: %s"):format(plain(table.concat(cmp.noPlan, ", "))) end
  local anyOver = #B.overLines(cmp) > 0
  if l.plan and l.plan.openCmd then
    c.recalc:Show()
    if anyOver then notes[#notes + 1] = "Prices went up: recalculate the route with these prices in EverlookDB Crafting." end
  end
  c.notes:SetText(table.concat(notes, "\n"))
end
SH.renderCheck = renderCheck

-- Check prices: the plan against now for the picked list (live at the open auction house, else the newest scan).
function SH.checkPrices()
  local l = picked()
  local B = ns.buyList
  if not (l and B and B.checkPrices) then return end
  SH.checkStep = nil
  SH.frame.cmp:Show()
  local how, why = B.checkPrices(l, function(i, n, name)
    SH.checkStep = { i = i, n = n, name = name }
    render()
  end, function()
    SH.checkStep = nil
    render()
  end)
  if not how and why == "busy" then setStatus("Buying or checking is under way: wait for it to finish.", T.dim) end
  render()
end

function render()
  local f = SH.frame
  if not f or not f:IsShown() then return end
  local all = lists()
  f.lists.empty:SetText("No lists yet. Press New list on the right.")
  f.lists:SetItems(sorted(all))
  local l = picked()
  for _, w in ipairs(f.needList) do w:SetShown(l ~= nil) end
  f.none:SetShown(l == nil)
  if not l then f.undoBtn:Hide(); f.cmp:Hide(); f.checkBtn:Hide(); return end
  if f.name:HasFocus() and f.name.edbList ~= l then f.name:ClearFocus() end   -- saves the name for its own list
  if not f.name:HasFocus() then f.name:SetText(plain(l.name)) end
  -- where the list is from, under its name: who made it, when, from where; the reason; the plan; the last change
  local O = ns.listOrigin
  if O then
    local made, why, changed = O.lines(l)
    f.made:SetText(plain(made))
    f.changed:SetText(changed and plain(changed) or "")
    f.why:SetText(why and plain(why) or "")
    local pl = O.planLine(l, money)
    f.planLine:SetText(pl or "")
    f.openPlan:SetShown(pl ~= nil and type(l.plan) == "table" and l.plan.openCmd ~= nil)
    -- the line as wide as its text, but never so wide that the buttons after it leave the row
    local rowW = f.planRow:GetWidth() or 0
    if rowW < 100 then rowW = 2000 end   -- not laid out yet: OnSizeChanged renders again
    local room = rowW - 100 - (f.openPlan:IsShown() and 86 or 0)
    f.planLine:SetWidth(0)   -- measured unbounded: a width set before would cut the measure short
    local fs = f.planLine
    local textW = (fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth()) or fs:GetStringWidth() or 0
    fs:SetWidth(math.max(1, math.min(math.ceil(textW) + 1, room)))
    f.checkBtn:ClearAllPoints()
    f.checkBtn:SetPoint("LEFT", f.planLine, "RIGHT", pl and 10 or -1, 0)
  end
  f.queries.empty:SetText("No searches yet. Type one above and press Add.")
  -- what the list costs at usual prices (worked out once here, the rows read it)
  local items = ns.buyList and #ns.buyList.entries(l, ns.listImport.idOf) or 0
  local est = items > 0 and ns.buyList.estimate and ns.buyList.estimate(l, ns.listImport.idOf) or nil
  SH.est = est
  local order, nLeft, nDone = SH.queryOrder(l)
  f.queries:SetItems(order)
  f.del:SetText(SH.deleteArmed and "Sure?" or "Delete")
  f.del:EdbActive(SH.deleteArmed and true or false)
  f.count:SetText(("%s searches"):format(num(#l.queries)))
  -- Buy this list is the gold button for a list with amounts to buy; Run list is then a plain one
  f.buyBtn:SetShown(items > 0)
  f.checkBtn:SetShown(items > 0)
  f.checkBtn:SetEnabled(not (ns.buyList and ns.buyList.checking()))
  if f.cmp:IsShown() and (items == 0 or f.cmp.list ~= l) then f.cmp:Hide() end
  f.cmp.list = l
  if f.cmp:IsShown() then renderCheck(l) end
  f.runPrimary:SetShown(items == 0)
  f.runBtn:SetShown(items > 0)
  f.reset:SetShown(l.got ~= nil and next(l.got) ~= nil)
  f.estimate:ClearAllPoints()
  f.estimate:SetPoint("RIGHT", f.reset:IsShown() and f.reset or f.estimate:GetParent(), f.reset:IsShown() and "LEFT" or "RIGHT", -8, 0)
  -- the summary over the searches: "3 left to buy · about 1g 20s · 11 bought"
  if items > 0 then
    local parts = { nLeft > 0 and ("|cffffffff%d left to buy|r"):format(nLeft) or (C_GOOD .. "all bought|r") }
    if nLeft > 0 and est and est.priced > 0 then
      parts[#parts + 1] = ("about %s%s"):format(money(est.total), #est.unpriced > 0 and (" (+%d unpriced)"):format(#est.unpriced) or "")
    elseif nLeft > 0 and est and #est.unpriced > 0 then
      parts[#parts + 1] = "no usual prices yet"
    end
    if nDone > 0 then parts[#parts + 1] = ("%d bought"):format(nDone) end
    f.estimate:SetText(table.concat(parts, " \194\183 "))
  else
    f.estimate:SetText("")
  end
  -- the search being changed: still in this list?
  local e = SH.editing
  if e and e.list ~= l then SH.editing, e = nil, nil end
  f.addBtn:SetText(e and "Save" or "Add")
  -- the way out of what a click started, in words: a list just made, a search being changed
  local fresh = SH.fresh and SH.fresh.list == l
  f.nameLabel:SetText(fresh and ("LIST NAME   " .. C_MUTE .. "Enter: keep it \194\183 Esc: cancel|r") or "LIST NAME")
  f.addLabel:SetText(e and ("CHANGE THE SEARCH   " .. C_MUTE .. "Enter: save \194\183 Esc: cancel|r") or "ADD A SEARCH")
  f.undoBtn:SetShown(SH.undo ~= nil and SH.undo.list == l)
end

-- Cancels New: the list just made goes again (while it is still empty) and the list picked before comes back.
-- Returns true when a list was taken away.
function SH.cancelNew()
  local fr = SH.fresh
  SH.fresh = nil
  if not fr then return false end
  local all = lists()
  for i, x in ipairs(all) do
    if x == fr.list then
      if #x.queries > 0 then return false end
      table.remove(all, i)
      ns.db().listSel = fr.before and math.max(1, math.min(fr.before, #all)) or nil
      setStatus("No list made.", T.dim)
      render()
      return true
    end
  end
  return false
end

-- Undo for the last thing taken away in the picked list (a removed search, Reset bought).
function SH.undoLast()
  local u = SH.undo
  SH.undo = nil
  if not u then return false end
  local still = false
  for _, x in ipairs(lists()) do if x == u.list then still = true end end
  if still then setStatus(u.fn(), T.good) end
  render()
  return still
end

-- Saves a typed search into list l: a new one, or in place of the search being changed (keeping its amount to
-- buy). Returns what happened: "added", "saved", "same" (already there) or nil (nothing typed).
function SH.store(l, q, editing)
  if not l or q == "" then return nil end
  if editing and editing.list == l then
    for i, have in ipairs(l.queries) do
      if have == editing.query then
        if q ~= have then
          for _, other in ipairs(l.queries) do if other == q then return "same" end end
          l.queries[i] = q
          if l.want and l.want[have] then l.want[q], l.want[have] = l.want[have], nil end
          if l.added then l.added[have] = nil end
          if ns.listOrigin then ns.listOrigin.changed(l, { source = "You" }, { q }) end
        end
        return "saved"
      end
    end
  end
  for _, have in ipairs(l.queries) do if have == q then return "same" end end
  l.queries[#l.queries + 1] = q
  if ns.listOrigin then ns.listOrigin.changed(l, { source = "You" }, { q }) end
  return "added"
end

local function showText(mode)
  local f = SH.frame
  local l = picked()
  f.io.mode = mode
  f.io.title:SetText(mode == "export" and "Export: copy this text (Ctrl+C)" or "Import: paste items to buy (Ctrl+V), one per line")
  f.io.box:SetText(mode == "export" and l and plain(exportText(l)) or "")   -- Import turns || back into |
  f.io.go:SetShown(mode == "import")
  for _, w in ipairs(f.io.importOnly) do w:SetShown(mode == "import") end
  f.io.report:SetText(mode == "import" and SH.HOW or "")
  f.io.report:SetTextColor(unpack(T.dim))
  if mode == "import" then f.io.saveAs:SetText("") end
  f.io:Show()
  f.io.box:SetFocus()
  if mode == "export" then f.io.box:HighlightText() end
end

SH.HOW = 'One item per line: "60 Light Leather", "Light Leather x60", "Light Leather, 60", item links, or an item ID and '
  .. 'how many ("2318 60"). Add "max 25s" to pay at most that for one. A line like "slot is trinket" stays a search. '
  .. "A leveling guide's shopping list pastes as it is; items it marks (vendor) are left out."

local WHY = {
  unknown = "no item by that name (check the spelling, or paste its item link)",
  loading = "the game didn't send this item's name",
  ["nothing to read"] = "no item in it",
}

-- Import: reads the box, waits a moment for item names the game hasn't sent yet, saves, and says what it did. Lines
-- it couldn't use stay in the box (with the list's name in Save as), to fix and import again.
function SH.import(text, saveAs, countHave, tries, onReport)
  local f = SH.frame
  local I = ns.listImport
  local res = I.read(text, I.lookup, saveAs)
  local io = (not onReport) and f and f.io or nil   -- the Shopping lists page says it itself (onReport)
  if #res.loading > 0 and (tries or 0) < 5 then
    for _, id in ipairs(res.loading) do
      if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
    end
    if io then io.report:SetText("Waiting for the game to send some item names...") end
    C_Timer.After(1, function() SH.import(text, saveAs, countHave, (tries or 0) + 1, onReport) end)
    return res
  end
  local done = I.save(lists(), res, countHave)
  if done[1] and done[1].index then ns.db().listSel = done[1].index end
  local parts = {}
  for _, d in ipairs(done) do
    local what = {}
    if d.items > 0 then what[#what + 1] = ("%d item%s"):format(d.items, d.items == 1 and "" or "s") end
    if d.searches > 0 then what[#what + 1] = ("%d search%s"):format(d.searches, d.searches == 1 and "" or "es") end
    parts[#parts + 1] = ("%s %s %s"):format(table.concat(what, " and "), d.new and "in the new list" or "added to", plain(d.list.name))
  end
  local lines = {}
  if #parts > 0 then lines[1] = C_GOOD .. "Saved " .. table.concat(parts, "; ") .. ".|r" end
  if res.vendor then
    lines[#lines + 1] = "Left out, buy these at a vendor: " .. plain(table.concat(res.vendor, ", "))
  end
  if res.asSearch then
    lines[#lines + 1] = "Kept as searches (no item by that name, and no amount): " .. plain(table.concat(res.asSearch, ", "))
  end
  for _, line in ipairs(res.maxBad) do
    lines[#lines + 1] = ('"%s": the max price needs g, s or c (like 25s), so it has none.'):format(plain(line))
  end
  local left = {}
  if #res.bad > 0 then
    lines[#lines + 1] = UI.hex(T.bad) .. ("%d line%s couldn't be used and %s still in the box: fix %s and press Import again."):format(
      #res.bad, #res.bad == 1 and "" or "s", #res.bad == 1 and "is" or "are", #res.bad == 1 and "it" or "them") .. "|r"
    for k, b in ipairs(res.bad) do
      if k <= 4 then lines[#lines + 1] = ("  %s: %s"):format(plain(b.line), WHY[b.why] or b.why) end
      left[#left + 1] = b.line
    end
    if #res.bad > 4 then lines[#lines + 1] = ("  and %d more"):format(#res.bad - 4) end
  end
  if #parts == 0 and #res.bad == 0 then lines[1] = UI.hex(T.bad) .. "Nothing to import: paste one item per line.|r" end
  if onReport then onReport(lines, #res.bad > 0 and left or nil) end
  if io then
    io.report:SetText(table.concat(lines, "\n"))
    io.report:SetTextColor(unpack(T.dim))
    if #res.bad > 0 then
      -- the lines to fix, saved into the same list when imported again
      local first = res.lists[1] and res.lists[1].name or saveAs
      io.saveAs:SetText(plain(first or ""))
      io.box:SetText(plain(table.concat(left, "\n")))
    elseif #parts > 0 then
      io:Hide()
      setStatus(table.concat(lines, "  "), T.good)
    end
  end
  render()
  return res, done
end

-- /eah import: Shopping lists with the import box open.
function SH.openImport()
  if ns.openShopping then ns.openShopping() end
  if SH.frame and SH.frame:IsShown() then showText("import") end
end

-- Made once, anywhere: the Shopping lists page docks it (SH.dock).
local function makeFrame()
  if SH.frame then return SH.frame end
  local f = UI.own(CreateFrame("Frame", "EverlookAuctionsShopping", UIParent))
  f:SetSize(980, 480)
  f:SetPoint("CENTER")
  f:EnableMouse(true)
  local PLACE = UI.place(f, "shopping")   -- Shopping's colour: where you are
  UI.panel(f, T.bg, T.edge)
  UI.placeEdge(f, PLACE)
  f:Hide()
  SH.frame = f

  -- lists (left)
  local left = UI.panel(CreateFrame("Frame", nil, f), UI.tint(T.surface, PLACE, UI.WASH_INNER), UI.tint(T.edge, PLACE, UI.WASH_EDGE))
  left:SetPoint("TOPLEFT", 8, -8)
  left:SetPoint("BOTTOMLEFT", 8, 30)
  left:SetWidth(272)
  local title = UI.text(left, "title")
  title:SetPoint("TOPLEFT", 10, -10)
  title:SetText("Shopping lists")
  title:SetTextColor(unpack(PLACE))
  local function startList()
    local _, before = picked()
    SH.fresh = { list = newList("Shopping list"), before = before }   -- Escape in the name box takes it away again
    SH.deleteArmed = nil
    render()
    f.name:SetFocus()
    f.name:HighlightText()
    setStatus("New list made. Type its name and press Enter, then add a search. Esc: no new list.", T.good)
  end
  -- the three buttons fill the column's inner width exactly (256 - 2 * 10 padding - 2 * 4 gaps = 228)
  local new = UI.button(left, "New", 62, 22, "small")
  new:SetPoint("TOPLEFT", 10, -34)
  new:SetScript("OnClick", startList)
  local imp = UI.button(left, "Import", 70, 22, "small")
  imp:SetPoint("LEFT", new, "RIGHT", 4, 0)
  imp:SetScript("OnClick", function() showText("import") end)
  -- Consumables (Consumables.lua): flasks, elixirs, food and potions for you or an alt, over the right side
  local cons = UI.button(left, "Consumables", 96, 22, "small")
  cons:SetPoint("LEFT", imp, "RIGHT", 4, 0)
  cons:SetScript("OnClick", function() if ns.shoppingConsumables then ns.shoppingConsumables() end end)
  UI.tip(cons, "Consumables", "Flasks, elixirs, food, scrolls and potions for you or one of your alts, all of which work together, bought in one go.")
  local sep = UI.line(left, true)
  sep:SetPoint("TOPLEFT", 1, -64)
  sep:SetPoint("TOPRIGHT", -1, -64)
  f.lists = UI.list(left, LIST_ROW, buildListRow, fillListRow)
  f.lists:SetPoint("TOPLEFT", 1, -65)
  f.lists:SetPoint("BOTTOMRIGHT", -3, 4)

  -- the picked list (right)
  local R = UI.panel(CreateFrame("Frame", nil, f), UI.tint(T.surface, PLACE, UI.WASH_INNER), UI.tint(T.edge, PLACE, UI.WASH_EDGE))
  R:SetPoint("TOPLEFT", left, "TOPRIGHT", 8, 0)
  R:SetPoint("BOTTOMRIGHT", -8, 30)
  f.right = R
  f.needList = {}
  local function needs(w) f.needList[#f.needList + 1] = w; return w end

  -- no lists yet: what the tab is for, in big plain words, and the button to start, front and centre
  local none = CreateFrame("Frame", nil, R)
  none:SetPoint("TOPLEFT", 24, -24)
  none:SetPoint("BOTTOMRIGHT", -24, 24)
  f.none = none
  local block = CreateFrame("Frame", nil, none)
  block:SetSize(440, 300)
  block:SetPoint("CENTER", 0, 10)
  local head = UI.text(block, "big")
  head:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 20, "")
  head:SetTextColor(unpack(PLACE))
  head:SetPoint("TOP", 0, 0)
  head:SetJustifyH("CENTER")
  head:SetText("Shopping lists: searches you run often")
  local body = UI.text(block, "body")
  body:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 14, "")
  body:SetTextColor(unpack(T.text))
  body:SetWidth(440)
  body:SetWordWrap(true)
  body:SetJustifyH("CENTER")
  body:SetPoint("TOP", head, "BOTTOM", 0, -16)
  body:SetText("Keep the things you shop for in a list, like Linen Cloth or trinkets under 5 gold. "
    .. "Run the whole list with one click and the results of every search show one after another, "
    .. "with live prices. Nothing is bought until you click Buy.")
  local go = UI.button(block, "New list", 170, 34, "primary")
  go:SetPoint("TOP", body, "BOTTOM", -70, -24)
  go:SetScript("OnClick", startList)
  local imp2 = UI.button(block, "Import a list", 130, 34)
  imp2:SetPoint("LEFT", go, "RIGHT", 10, 0)
  imp2:SetScript("OnClick", function() showText("import") end)
  local how = UI.text(block, "dim")
  how:SetWidth(440)
  how:SetWordWrap(true)
  how:SetJustifyH("CENTER")
  how:SetPoint("TOP", go, "BOTTOM", 70, -20)
  how:SetText("You can also press Save in Advanced search to add the search you just ran, or make a list of a "
    .. "recipe's materials with Shopping list beside the profession window.")

  local nl = needs(UI.label(R, "LIST NAME"))
  nl:SetPoint("TOPLEFT", 12, -10)
  f.nameLabel = nl
  f.name = needs(UI.input(R, 210, 24, { max = 60 }))
  f.name:SetPoint("TOPLEFT", 12, -24)
  -- the name is kept when you press Enter or click elsewhere (New list puts you straight in here, and the next
  -- thing you do is type a search below); Escape puts the old name back
  local function saveName(self)
    local l = self.edbList   -- the list whose name was in the box, even when another one got picked meanwhile
    self.edbList = nil
    local newName = self:GetText():gsub("||", "|"):match("^%s*(.-)%s*$")
    local still = false
    for _, x in ipairs(lists()) do if x == l then still = true end end
    if still and newName ~= "" and newName ~= l.name then l.name = uniqueName(newName) end
  end
  f.name:HookScript("OnEditFocusGained", function(self) self.edbList = picked() end)
  f.name:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  f.name:SetScript("OnEscapePressed", function(self)
    self.edbUndo = true
    local fresh = SH.fresh
    self:ClearFocus()
    -- a list New just made: Escape takes it away again, back to the list from before
    SH.fresh = fresh
    SH.cancelNew()
  end)
  f.name:HookScript("OnEditFocusLost", function(self)
    if self.edbUndo then self.edbUndo = nil else saveName(self) end
    SH.fresh = nil   -- named (Enter, or a click elsewhere): the new list stays
    render()
  end)

  -- where the list is from (ns.listOrigin): "Made by Why · 01 Jan 04:58 · EverlookDB Crafting · Merchant's Favor",
  -- the reason on its own line, then the plan it was made from with Open plan
  f.made = needs(UI.text(R, "dim"))
  f.made:SetPoint("TOPLEFT", 12, -54)
  f.made:SetWordWrap(false)
  f.changed = needs(UI.text(R, "mute"))
  f.changed:SetPoint("TOPRIGHT", -12, -54)
  f.changed:SetJustifyH("RIGHT")
  f.changed:SetWordWrap(false)
  f.made:SetPoint("RIGHT", f.changed, "LEFT", -12, 0)
  f.why = needs(UI.text(R, "body"))
  f.why:SetPoint("TOPLEFT", 12, -68)
  f.why:SetPoint("RIGHT", R, "RIGHT", -12, 0)
  f.why:SetWordWrap(false)
  -- the plan's own row, under the reason: the line, then Check prices and Open plan, centred on the row so a button
  -- never covers the reason above, and the line cut short (render) before it pushes them past the edge
  f.planRow = CreateFrame("Frame", nil, R)
  f.planRow:SetPoint("TOPLEFT", 12, -82)
  f.planRow:SetPoint("RIGHT", R, "RIGHT", -12, 0)
  f.planRow:SetHeight(18)
  f.planRow:SetScript("OnSizeChanged", function() if SH.frame and SH.frame:IsShown() then render() end end)
  f.planLine = needs(UI.text(f.planRow, "body"))
  f.planLine:SetPoint("LEFT", f.planRow, "LEFT", 0, 0)
  f.openPlan = needs(UI.button(R, "Open plan", 80, 18, "small"))
  f.openPlan:SetScript("OnClick", function()
    if not (ns.listOrigin and ns.listOrigin.openPlan(picked())) then setStatus("The addon that made this plan didn't open it.", T.bad) end
  end)
  UI.tip(f.openPlan, "Open the plan", "Opens the plan this list came from, in the addon that made it.")
  f.openPlan:Hide()

  f.del = needs(UI.button(R, "Delete", 64, 24, "small danger"))
  f.del:SetPoint("TOPRIGHT", -12, -24)
  f.del:SetScript("OnClick", function()
    local l, i = picked()
    if not l then return end
    if not SH.deleteArmed then
      -- armed for 3 seconds; a timer from an earlier press doesn't disarm a newer one
      local armed = {}
      SH.deleteArmed = armed
      render()
      C_Timer.After(3, function() if SH.deleteArmed == armed then SH.deleteArmed = nil; render() end end)
      return
    end
    SH.deleteArmed = nil
    table.remove(lists(), i)
    SH.editing = nil
    setStatus("Deleted " .. plain(l.name) .. ".", T.dim)
    render()
  end)
  UI.tip(f.del, "Delete this list", "Click twice.")
  local exp = needs(UI.button(R, "Export", 64, 24, "small"))
  exp:SetPoint("RIGHT", f.del, "LEFT", -4, 0)
  exp:SetScript("OnClick", function() showText("export") end)
  -- Run list: gold while the list has nothing to buy item by item; else a plain Run, and Buy this list is the gold one
  local run = needs(UI.button(R, "Run list", 96, 24, "primary"))
  run:SetPoint("RIGHT", exp, "LEFT", -8, 0)
  run:SetScript("OnClick", function() runList(picked()) end)
  UI.tip(run, "Run every search in this list", "Results show in Advanced search, one search after another.")
  f.runPrimary = run
  local runPlain = UI.button(R, "Run", 56, 24, "small")
  runPlain:SetPoint("RIGHT", exp, "LEFT", -4, 0)
  runPlain:SetScript("OnClick", function() runList(picked()) end)
  UI.tip(runPlain, "Run every search in this list", "Results show in Advanced search, one search after another.")
  runPlain:Hide()
  f.runBtn = runPlain
  local buy = UI.button(R, "Buy this list", 110, 24, "primary")
  buy:SetPoint("RIGHT", runPlain, "LEFT", -8, 0)
  buy:SetScript("OnClick", function()
    if not (_G.AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
      setStatus("Open the auction house to buy this list.", T.dim)
      return
    end
    if ns.buyList then ns.buyList.begin(picked()) end
  end)
  UI.tip(buy, "Buy this list, item by item", "Asks about each item in turn, shows the cheapest way to get it, and buys it when you press Buy.")
  buy:Hide()
  f.buyBtn = buy
  -- beside the plan it checks (or alone on that line for a list without a plan)
  local check = UI.button(R, "Check prices", 90, 18, "small")
  check:SetPoint("LEFT", f.planLine, "RIGHT", 10, 0)
  f.openPlan:SetPoint("LEFT", check, "RIGHT", 6, 0)
  check:SetScript("OnClick", function() SH.checkPrices() end)
  UI.tip(check, "Check prices", "Prices every item still to buy now and sets it against the plan: at the open auction house from its live auctions, else from the newest scan. Buys nothing.")
  check:Hide()
  f.checkBtn = check

  local div = needs(UI.line(R, true))
  div:SetPoint("TOPLEFT", 1, -100)
  div:SetPoint("TOPRIGHT", -1, -100)

  local al = needs(UI.label(R, "ADD A SEARCH"))
  al:SetTextColor(unpack(PLACE))
  al:SetPoint("TOPLEFT", 12, -110)
  f.addLabel = al
  f.count = needs(UI.text(R, "mute"))
  f.count:SetPoint("TOPRIGHT", -12, -110)
  f.count:SetJustifyH("RIGHT")
  local addBtn = needs(UI.button(R, "Add", 56, 24))
  addBtn:SetPoint("TOPRIGHT", -12, -124)
  f.addBtn = addBtn
  f.add = needs(UI.input(R, 100, 24, { hint = "slot is trinket and price lt 5g sort by price", max = 400 }))
  f.add:SetPoint("TOPLEFT", 12, -124)
  f.add:SetPoint("RIGHT", addBtn, "LEFT", -6, 0)
  local function add()
    local l = picked()
    local q = f.add:GetText():gsub("||", "|"):match("^%s*(.-)%s*$")
    local done = SH.store(l, q, SH.editing)
    if not done then return end
    if done == "same" then
      setStatus("That search is already in the list.", T.dim)
    else
      setStatus(done == "saved" and "Search changed." or "Search added.", T.good)
    end
    SH.editing = nil
    f.add:SetText("")
    f.add:ClearFocus()
    render()
  end
  f.add:SetScript("OnEnterPressed", add)
  -- Escape, or emptying the box, stops changing a search: Add adds a new one again
  f.add:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
    if SH.editing then SH.editing = nil; self:SetText(""); render() end
  end)
  f.add:HookScript("OnTextChanged", function(self)
    if SH.editing and self:GetText() == "" then SH.editing = nil; render() end
  end)
  addBtn:SetScript("OnClick", add)

  local bd = needs(UI.headerBand(R, 20))
  bd:SetPoint("TOPLEFT", 1, -158)
  bd:SetPoint("TOPRIGHT", -1, -158)
  local ql = UI.label(bd, UI.hex(PLACE) .. "SEARCHES|r   click one to edit it")
  ql:SetPoint("LEFT", 12, 0)
  f.reset = UI.button(bd, "Reset bought", 90, 16, "small quiet")
  f.reset:SetPoint("RIGHT", -6, 0)
  f.reset:SetScript("OnClick", function()
    local l = picked()
    if not l then return end
    local got = l.got
    l.got = nil
    SH.undo = { list = l, fn = function() l.got = got; return "What was bought counts again." end }
    setStatus("What was bought is no longer counted: Buy this list asks for the whole amounts again. Undo puts it back.", T.dim)
    render()
  end)
  UI.tip(f.reset, "Forget what was bought", "Buy this list counts what it bought, so it never buys the same twice. This starts the list over.")
  f.reset:Hide()
  -- what the list should cost at usual prices, for what is still needed (BuyList.lua's estimate)
  f.estimate = UI.text(bd, "dim")
  f.estimate:SetJustifyH("RIGHT")
  f.queries = needs(UI.list(R, ROW, buildQueryRow, fillQueryRow))
  f.queries:SetPoint("TOPLEFT", 1, -178)
  f.queries:SetPoint("BOTTOMRIGHT", -3, 4)


  -- Check prices: the plan against the auction house now, over the searches (BuyList.lua's W.compare)
  local cmp = UI.panel(CreateFrame("Frame", nil, R), T.raised, T.edgeHi)
  cmp:SetPoint("TOPLEFT", 8, -104)
  cmp:SetPoint("BOTTOMRIGHT", -8, 8)
  cmp:SetFrameLevel(R:GetFrameLevel() + 15)
  cmp:EnableMouse(true)
  cmp:Hide()
  f.cmp = cmp
  cmp.title = UI.label(cmp, UI.hex(PLACE) .. "PRICES NOW|r")
  cmp.title:SetPoint("TOPLEFT", 12, -10)
  cmp.when = UI.text(cmp, "dim")
  cmp.when:SetPoint("LEFT", cmp.title, "RIGHT", 10, 0)
  cmp.back = UI.button(cmp, "Back to the searches", 140, 20, "small")
  cmp.back:SetPoint("TOPRIGHT", -8, -6)
  cmp.back:SetScript("OnClick", function() cmp:Hide(); if ns.buyList then ns.buyList.stopCheck() end; render() end)
  -- the progress of a live check: a bar and "3 of 8: Bolt of Runecloth"
  cmp.barBg = cmp:CreateTexture(nil, "ARTWORK")
  cmp.barBg:SetColorTexture(unpack(T.input))
  cmp.barBg:SetPoint("TOPLEFT", 12, -34)
  cmp.barBg:SetPoint("TOPRIGHT", -12, -34)
  cmp.barBg:SetHeight(6)
  cmp.bar = cmp:CreateTexture(nil, "OVERLAY")
  cmp.bar:SetColorTexture(PLACE[1], PLACE[2], PLACE[3], 1)
  cmp.bar:SetPoint("TOPLEFT", cmp.barBg, "TOPLEFT")
  cmp.bar:SetHeight(6)
  cmp.step = UI.text(cmp, "dim")
  cmp.step:SetPoint("TOPLEFT", 12, -46)
  -- the table: Item | Need | Plan each | Now each | Now for the need | Change (numbers right-aligned)
  cmp.COLS = { { "Item", 0, "LEFT" }, { "Need", 40, "RIGHT" }, { "Plan each", 76, "RIGHT" }, { "Now each", 76, "RIGHT" },
    { "Now for the need", 100, "RIGHT" }, { "Change", 52, "RIGHT" } }
  local function cells(y, font)
    local row, right = {}, -12
    for k = #cmp.COLS, 2, -1 do
      local c = cmp.COLS[k]
      local t = UI.text(cmp, font)
      t:SetJustifyH("RIGHT")
      t:SetPoint("TOPRIGHT", right, y)
      t:SetWidth(c[2])
      t:SetWordWrap(false)
      right = right - c[2] - 6
      row[k] = t
    end
    local t = UI.text(cmp, font)
    t:SetPoint("TOPLEFT", 12, y)
    t:SetPoint("RIGHT", row[2], "LEFT", -8, 0)
    t:SetJustifyH("LEFT")
    t:SetWordWrap(false)
    row[1] = t
    return row
  end
  cmp.head = cells(-34, "mute")
  for k, c in ipairs(cmp.COLS) do cmp.head[k]:SetText(c[1]) end
  cmp.rows = {}
  for i = 1, 10 do cmp.rows[i] = cells(-34 - i * 17, "body") end
  cmp.total = UI.text(cmp, "body")
  cmp.total:SetPoint("TOPLEFT", 12, -34 - 11 * 17 - 4)   -- moved up under the last row in renderCheck
  cmp.total:SetPoint("RIGHT", cmp, "RIGHT", -12, 0)
  cmp.notes = UI.text(cmp, "dim")
  cmp.notes:SetPoint("TOPLEFT", cmp.total, "BOTTOMLEFT", 0, -6)
  cmp.notes:SetPoint("RIGHT", cmp, "RIGHT", -12, 0)
  cmp.notes:SetWordWrap(true)
  cmp.notes:SetJustifyV("TOP")
  cmp.recalc = UI.button(cmp, "Recalculate in EverlookDB Crafting", 230, 22)
  cmp.recalc:SetPoint("BOTTOMLEFT", 10, 10)
  cmp.recalc:SetScript("OnClick", function()
    local l = picked()
    if not (ns.listOrigin and ns.listOrigin.openPlan(l)) then setStatus("The addon that made this plan didn't open it.", T.bad) end
  end)
  UI.tip(cmp.recalc, "Open the plan again", "Opens the plan this list came from, to work it out again with today's prices.")

  -- import / export text
  local io = UI.panel(CreateFrame("Frame", nil, R), T.raised, T.edgeHi)
  io:SetPoint("TOPLEFT", 8, -8)
  io:SetPoint("BOTTOMRIGHT", -8, 8)
  io:SetFrameLevel(R:GetFrameLevel() + 20)
  io:EnableMouse(true)
  io:Hide()
  io.title = UI.text(io, "title")
  io.title:SetTextColor(unpack(PLACE))
  io.title:SetPoint("TOPLEFT", 12, -12)
  local close = UI.button(io, "Close", 64, 24)
  close:SetPoint("BOTTOMRIGHT", -10, 10)
  close:SetScript("OnClick", function() io:Hide() end)
  io.go = UI.button(io, "Import", 80, 24, "primary")
  io.go:SetPoint("RIGHT", close, "LEFT", -6, 0)
  local saveLabel = UI.label(io, "SAVE AS")
  saveLabel:SetPoint("TOPLEFT", 12, -42)
  io.saveAs = UI.input(io, 170, 22, { hint = "Shopping list", max = 60 })
  io.saveAs:SetPoint("LEFT", saveLabel, "RIGHT", 8, 0)
  UI.tip(io.saveAs, "The list to save into", 'A list with this name gets these items added (the same item adds up). A "# Name" line in the text starts a list of that name.')
  io.countHave = UI.check(io, "Count what I already have", function(_, on)
    local d = ns.db()
    if d then d.importCountHave = on end
  end)
  io.countHave:SetPoint("LEFT", io.saveAs, "RIGHT", 14, 0)
  UI.tip(io.countHave, "Count what I already have", "On: amounts are what you want in all, and what is in your bags and bank (and on your alts, when EverlookDB Crafting counts them) is taken off when buying. Off: amounts are what to buy.")
  io.importOnly = { saveLabel, io.saveAs, io.countHave }
  io.report = UI.text(io, "dim")
  io.report:SetPoint("BOTTOMLEFT", 12, 44)
  io.report:SetPoint("RIGHT", io, "RIGHT", -12, 0)
  io.report:SetWordWrap(true)
  io.report:SetJustifyV("BOTTOM")
  if io.report.SetMaxLines then io.report:SetMaxLines(6) end
  local well = UI.panel(CreateFrame("Frame", nil, io), T.input, T.edge)
  io.well = well
  well:SetPoint("TOPLEFT", 10, -70)
  well:SetPoint("BOTTOMRIGHT", -10, 124)
  local scroll
  local box = CreateFrame("EditBox")
  box:SetMultiLine(true)
  box:SetAutoFocus(false)
  box:SetFontObject(UI.fontObject("body"))
  box:SetWidth(400)
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  box:SetScript("OnCursorChanged", function(_, _, y, _, h)
    -- keep the cursor in view
    local top = scroll:GetVerticalScroll()
    local bottom = top + scroll:GetHeight()
    y = -y
    if y < top then
      scroll:SetVerticalScroll(math.floor(y))
    elseif y + h > bottom then
      scroll:SetVerticalScroll(math.ceil(y + h - scroll:GetHeight()))
    end
  end)
  -- the mouse wheel or the scroll bar on the right (drag it, or click above or below the thumb) scrolls the text
  scroll = UI.scrollFrame(well, box)
  scroll:SetPoint("TOPLEFT", 8, -8)
  scroll:SetPoint("BOTTOMRIGHT", -(UI.BAR_W + 10), 8)
  scroll:HookScript("OnSizeChanged", function(_, w) box:SetWidth(w) end)
  well:EnableMouse(true)
  well:SetScript("OnMouseDown", function() box:SetFocus() end)
  io.box = box
  io.go:SetScript("OnClick", function()
    SH.import(box:GetText(), (io.saveAs:GetText():gsub("||", "|")), io.countHave.checked)
  end)
  f.io = io

  -- Undo, beside the status line: shown after a search was removed or Reset bought was pressed
  f.undoBtn = UI.button(f, "Undo", 56, 18, "small")
  f.undoBtn:SetPoint("BOTTOMRIGHT", -10, 6)
  f.undoBtn:SetScript("OnClick", function() SH.undoLast() end)
  UI.tip(f.undoBtn, "Undo", "Puts back what you just removed from this list.")
  f.undoBtn:Hide()
  f.status = UI.text(f, "dim")
  f.status:SetPoint("BOTTOMLEFT", 12, 9)
  f.status:SetPoint("RIGHT", f.undoBtn, "LEFT", -8, 0)

  f:SetScript("OnShow", function()
    f.io:Hide()
    SH.fresh, SH.undo = nil, nil
    local d = ns.db()
    f.io.countHave:EdbChecked(not (d and d.importCountHave == false))
    render()
  end)
  return f
end

-- The Shopping lists page (Hub.lua): the view fills it, here and at the auction house.
function SH.dock(holder)
  local f = makeFrame()
  if not f or not holder then return false end
  if ns.hub and ns.hub.dock then ns.hub.dock(f, holder, 0, 0) else f:SetParent(holder); f:ClearAllPoints(); f:SetPoint("TOPLEFT") end
  f:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 0, 0)
  SH.inHub = holder
  f:Show()
  return true
end
function SH.undock(holder)
  if SH.inHub ~= holder then return end
  SH.inHub = nil
  if SH.frame then SH.frame:Hide() end
end
-- Escape on the page: the import or export box closes first.
function SH.escape()
  local f = SH.frame
  if f and f.io and f.io:IsShown() then f.io:Hide(); return true end
  return false
end

local function openShopping()
  if ns.hub and ns.hub.open then ns.hub.open("shopping") end
end

ns.openShopping = openShopping

-- The Consumables panel over the right side of the Shopping tab (Consumables.lua).
function ns.shoppingConsumables()
  local f = SH.frame
  if not (f and f.right and ns.consumables) then return end
  f.io:Hide()
  ns.consumables.open(f.right)
end

-- Called when another view takes the auction house's area (Search.lua); the pages of the main window hide their
-- own views, so nothing of the old tabs is left to close.
function ns.closeOthers() end

-- Save in Advanced search: add a search to the picked list (a new list when there is none).
function ns.saveToList(q)
  if not ns.db() then return end
  local l = picked() or newList("Shopping list", nil, { source = "You", why = "Saved from Advanced search" })
  for _, have in ipairs(l.queries) do
    if have == q then ns.say(("already in %s."):format(plain(l.name))); return end
  end
  l.queries[#l.queries + 1] = q
  if ns.listOrigin then ns.listOrigin.changed(l, { source = "You" }, { q }) end
  ns.say(("saved to %s (%d searches). Shopping lists has your lists."):format(plain(l.name), #l.queries))
  render()
end

ns.shoppingStore = SH.store   -- for tests/run.py

ns.shopping = SH

-- A list made elsewhere (the profession window's Shopping list) shows at once if the tab is open.
function ns.shoppingRefresh() render() end

-- Another addon added or updated list l (index: its place in db.lists; API.lua): with the window open it is picked,
-- scrolled into view and its row flashes once, so it's clear which list that was. A list being named (New) stays.
function ns.shoppingAdded(l, index)
  local f = SH.frame
  if not (f and f:IsShown()) or SH.fresh then render(); return end
  local all = lists()
  if not (index and all[index] == l) then
    index = nil
    for i, x in ipairs(all) do if x == l then index = i end end
  end
  if not index then render(); return end
  ns.db().listSel = index
  SH.deleteArmed = nil
  if ns.consumables then ns.consumables.close() end
  render()
  -- its row in view (newest first, so normally the top)
  local L = f.lists
  for pos, x in ipairs(L.items or {}) do
    if x == l then
      local n = L.count or 0
      if pos <= L.offset or pos > L.offset + n then L.offset = math.max(0, pos - 1); L:Refresh() end
      break
    end
  end
  SH.flash(l)
end

local prevSlash, prevHelp = ns.slash, ns.help
function ns.slash(msg)
  if msg == "import" then
    SH.openImport()
    return true
  end
  if msg == "shop" or msg == "shopping" or msg == "lists" then
    openShopping()
    return true
  end
  local listName = msg:match("^run%s+(.+)$")
  if msg == "run" then
    ns.say("which list? For example /eah run " .. plain(lists()[1] and lists()[1].name:lower() or "shopping list") .. ".")
    return true
  end
  if listName then
    if not (_G.AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
      ns.say("open the auction house first, then /eah run " .. plain(listName) .. ".")
      return true
    end
    for _, l in ipairs(lists()) do
      if l.name:lower() == listName then runList(l); return true end
    end
    local names = {}
    for i, l in ipairs(lists()) do if i <= 5 then names[#names + 1] = plain(l.name:lower()) end end
    ns.say(("no list called \"%s\". %s"):format(plain(listName), #names > 0
      and ("Your lists: " .. table.concat(names, ", ") .. ". For example /eah run " .. names[1] .. ".")
      or "Make one in Shopping lists with New (/eah shop)."))
    return true
  end
  return prevSlash and prevSlash(msg) or false
end
function ns.help()
  if prevHelp then prevHelp() end
  print("  /eah shop  open Shopping lists;  /eah run <list>  run a shopping list")
end
