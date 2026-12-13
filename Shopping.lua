-- EverlookDB Auctions: shopping lists.
--   A Shopping tab with your saved lists. A list is a name and a few searches in the Advanced search language
--   (slot is trinket and price lt 5g, "*of the eagle", ...). Run a list to see every search's results one after
--   another in Advanced search, each under its query, with live prices; run a single search the same way.
--   Save in Advanced search adds the search you just ran to the picked list.
--   Lists go in and out as plain text (Import / Export), one list per "# name" line and one item or search per line,
--   so they can be shared in chat or on a forum. Import reads items to buy in any common form ("60 Light Leather",
--   "Light Leather x60", item links, "2318 60", everlookdb.com's copy; ListImport.lua) and says which lines it
--   couldn't use. Buy this list walks through a list's items one at a time (BuyList.lua).
-- db.lists = { { name = "...", queries = { "...", ... }, want = { [query] = how many to buy } }, ... },
-- db.listSel = index of the picked list. want is there for lists made from a recipe (Crafting.lua, RecipeList.lua).
-- Searching never buys anything: buy from the results as usual.

local _, ns = ...
local UI, T = ns.UI, ns.T
local num, money = ns.num, ns.money
local C_GOOD, C_MUTE = UI.hex(T.good), UI.hex(T.mute)

local SH = {}
local ROW = 24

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

local function newList(name, queries)
  local all = lists()
  local l = { name = uniqueName(name or "Shopping list"), queries = queries or {} }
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

local render

local function setStatus(text, color)
  if not SH.frame then return end
  SH.frame.status:SetText(text or "")
  SH.frame.status:SetTextColor(unpack(color or T.dim))
end

-- Runs a list (or one search) in Advanced search, on the Buy tab.
local function runList(l)
  if not l or #l.queries == 0 then setStatus("Add a search to the list first.", T.bad); return end
  if ns.openSearch then ns.openSearch() end
  if ns.queryList then ns.queryList(l) end
end

local function runOne(q)
  if ns.openSearch then ns.openSearch() end
  if ns.query then ns.query(q) end
end

local function buildListRow(L)
  local b = UI.row(L, ROW)
  b.name = UI.text(b, "body")
  b.name:SetPoint("LEFT", 10, 0)
  b.name:SetPoint("RIGHT", -40, 0)
  b.count = UI.text(b, "mute")
  b.count:SetPoint("RIGHT", -8, 0)
  b.count:SetJustifyH("RIGHT")
  b:SetScript("OnClick", function(self)
    if not self.index then return end
    ns.db().listSel = self.index
    SH.deleteArmed = nil
    SH.fresh = nil   -- picking a list keeps the one just made
    if ns.consumables then ns.consumables.close() end
    render()
  end)
  b:SetScript("OnDoubleClick", function(self) runList(self.item) end)
  UI.tip(b, function() return b.item and plain(b.item.name) end, "Click to open. Double-click to run it.")
  return b
end

local function fillListRow(b, l, i)
  local _, sel = picked()
  b.name:SetText(plain(l.name))
  b.count:SetText(num(#l.queries))
  b:EdbSelect(i == sel)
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
    if l and b.index then
      local at = b.index
      local q = table.remove(l.queries, at)
      local want = l.want and q and l.want[q]
      if l.want and q then l.want[q] = nil end
      if SH.editing and SH.editing.query == q then SH.editing = nil end
      -- Undo (the button at the bottom right) puts it back where it was, with its amount
      if q then
        SH.undo = { list = l, fn = function()
          table.insert(l.queries, math.min(at, #l.queries + 1), q)
          if want then l.want = l.want or {}; l.want[q] = want end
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

local function fillQueryRow(b, q)
  b.text:SetText(C_GOOD .. plain(q) .. "|r")
  local l = picked()
  local n = l and l.want and l.want[q]
  local g = l and l.got and l.got[q]
  if n and g and g.n > 0 then
    b.want:SetText((g.n >= n and C_GOOD or "") .. ("%s of %s bought"):format(num(g.n), num(n)) .. (g.n >= n and "|r" or ""))
  else
    local txt = n and ((l.countHave and "need " or "buy ") .. num(n)) or ""
    -- cheaper at a vendor (at your price there): say so on the row, not only in the tooltip
    local est = n and ns.buyList and ns.buyList.estimate and ns.buyList.estimate(l, ns.listImport and ns.listImport.idOf)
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
    GameTooltip:Show()
  end)
  b.run:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

function render()
  local f = SH.frame
  if not f or not f:IsShown() then return end
  local all = lists()
  f.lists.empty:SetText("No lists yet. Press New list on the right.")
  f.lists:SetItems(all)
  local l = picked()
  for _, w in ipairs(f.needList) do w:SetShown(l ~= nil) end
  f.none:SetShown(l == nil)
  if not l then f.undoBtn:Hide(); return end
  if f.name:HasFocus() and f.name.edbList ~= l then f.name:ClearFocus() end   -- saves the name for its own list
  if not f.name:HasFocus() then f.name:SetText(plain(l.name)) end
  f.queries.empty:SetText("No searches yet. Type one above and press Add.")
  f.queries:SetItems(l.queries)
  f.del:SetText(SH.deleteArmed and "Sure?" or "Delete")
  f.del:EdbActive(SH.deleteArmed and true or false)
  f.count:SetText(("%s searches"):format(num(#l.queries)))
  -- Buy this list is the gold button for a list with amounts to buy; Run list is then a plain one
  local items = ns.buyList and #ns.buyList.entries(l, ns.listImport.idOf) or 0
  f.buyBtn:SetShown(items > 0)
  f.runPrimary:SetShown(items == 0)
  f.runBtn:SetShown(items > 0)
  f.reset:SetShown(l.got ~= nil and next(l.got) ~= nil)
  f.estimate:ClearAllPoints()
  f.estimate:SetPoint("RIGHT", f.reset:IsShown() and f.reset or f.estimate:GetParent(), f.reset:IsShown() and "LEFT" or "RIGHT", -8, 0)
  local est = items > 0 and ns.buyList.estimate and ns.buyList.estimate(l, ns.listImport.idOf)
  if est and est.priced > 0 then
    f.estimate:SetText(("About |cffffffff%s|r at usual prices%s"):format(money(est.total),
      #est.unpriced > 0 and (" (+%d unpriced)"):format(#est.unpriced) or ""))
  elseif est and #est.unpriced > 0 then
    f.estimate:SetText("No usual prices for these yet")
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
        end
        return "saved"
      end
    end
  end
  for _, have in ipairs(l.queries) do if have == q then return "same" end end
  l.queries[#l.queries + 1] = q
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

-- /eah import: the Shopping tab with the import box open.
function SH.openImport()
  if ns.openShopping then ns.openShopping() end
  if SH.frame then showText("import") end
end

local function makeFrame()
  local ah = _G.AuctionHouseFrame
  if SH.frame or not ah then return SH.frame end
  local f = UI.own(CreateFrame("Frame", "EverlookAuctionsShopping", ah))
  f:SetPoint("TOPLEFT", ah, "TOPLEFT", 2, -24)
  f:SetPoint("BOTTOMRIGHT", ah, "BOTTOMRIGHT", -2, (ns.BAR_H or 0) + 2)   -- the bar along the bottom stays visible
  f:SetFrameLevel(ah:GetFrameLevel() + 150)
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
  left:SetWidth(256)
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
  local new = UI.button(left, "New", 76, 22, "small")
  new:SetPoint("TOPLEFT", 10, -34)
  new:SetScript("OnClick", startList)
  local imp = UI.button(left, "Import", 76, 22, "small")
  imp:SetPoint("LEFT", new, "RIGHT", 4, 0)
  imp:SetScript("OnClick", function() showText("import") end)
  -- Consumables (Consumables.lua): flasks, elixirs, food and potions for you or an alt, over the right side
  local cons = UI.button(left, "Consumables", 92, 22, "small")
  cons:SetPoint("LEFT", imp, "RIGHT", 4, 0)
  cons:SetScript("OnClick", function() if ns.shoppingConsumables then ns.shoppingConsumables() end end)
  UI.tip(cons, "Consumables", "Flasks, elixirs, food, scrolls and potions for you or one of your alts, all of which work together, bought in one go.")
  local sep = UI.line(left, true)
  sep:SetPoint("TOPLEFT", 1, -64)
  sep:SetPoint("TOPRIGHT", -1, -64)
  f.lists = UI.list(left, ROW, buildListRow, fillListRow)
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
  f.name = needs(UI.input(R, 170, 24, { max = 60 }))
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
    if ns.buyList then ns.buyList.begin(picked()) end
  end)
  UI.tip(buy, "Buy this list, item by item", "Asks about each item in turn, shows the cheapest way to get it, and buys it when you press Buy.")
  buy:Hide()
  f.buyBtn = buy

  local div = needs(UI.line(R, true))
  div:SetPoint("TOPLEFT", 1, -60)
  div:SetPoint("TOPRIGHT", -1, -60)

  local al = needs(UI.label(R, "ADD A SEARCH"))
  al:SetTextColor(unpack(PLACE))
  al:SetPoint("TOPLEFT", 12, -70)
  f.addLabel = al
  f.count = needs(UI.text(R, "mute"))
  f.count:SetPoint("TOPRIGHT", -12, -70)
  f.count:SetJustifyH("RIGHT")
  local addBtn = needs(UI.button(R, "Add", 56, 24))
  addBtn:SetPoint("TOPRIGHT", -12, -84)
  f.addBtn = addBtn
  f.add = needs(UI.input(R, 100, 24, { hint = "slot is trinket and price lt 5g sort by price", max = 400 }))
  f.add:SetPoint("TOPLEFT", 12, -84)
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
  bd:SetPoint("TOPLEFT", 1, -118)
  bd:SetPoint("TOPRIGHT", -1, -118)
  local ql = UI.label(bd, UI.hex(PLACE) .. "SEARCHES|r   click one to edit it in the box above")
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
  f.queries:SetPoint("TOPLEFT", 1, -138)
  f.queries:SetPoint("BOTTOMRIGHT", -3, 4)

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

local function closeShopping()
  if not SH.frame or not SH.frame:IsShown() then return end
  SH.frame:Hide()
  if SH.tab then pcall(PanelTemplates_DeselectTab, SH.tab) end
  if ns.blizzardTabs then ns.blizzardTabs(true) end
  if ns.ahTitle then ns.ahTitle(nil) end
end

local function openShopping()
  local f = makeFrame()
  if not f then return end
  if ns.closeSearch then ns.closeSearch() end
  if ns.closeSelling then ns.closeSelling() end
  if ns.closeOthers then ns.closeOthers("shopping") end   -- the Upgrades tab (UpgradesTab.lua)
  if ns.blizzardTabs then ns.blizzardTabs(false) end
  if SH.tab then pcall(PanelTemplates_SelectTab, SH.tab) end
  if ns.raise then ns.raise(f) end
  f:Show()
  if ns.ahTitle then ns.ahTitle("Shopping lists", T.places.shopping) end
  if ns.noteTab then ns.noteTab("shopping") end
  if PlaySound and SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_TAB then pcall(PlaySound, SOUNDKIT.IG_CHARACTER_INFO_TAB) end
end

ns.openShopping = openShopping

-- The Consumables panel over the right side of the Shopping tab (Consumables.lua).
function ns.shoppingConsumables()
  local f = SH.frame
  if not (f and f.right and ns.consumables) then return end
  f.io:Hide()
  ns.consumables.open(f.right)
end

-- The other tabs close this one.
function ns.closeOthers(except)
  if except ~= "shopping" then closeShopping() end
end

-- Save in Advanced search: add a search to the picked list (a new list when there is none).
function ns.saveToList(q)
  if not ns.db() then return end
  local l = picked() or newList("Shopping list")
  for _, have in ipairs(l.queries) do
    if have == q then ns.say(("already in %s."):format(plain(l.name))); return end
  end
  l.queries[#l.queries + 1] = q
  ns.say(("saved to %s (%d searches). The Shopping tab has your lists."):format(plain(l.name), #l.queries))
  render()
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("AUCTION_HOUSE_SHOW")
ev:RegisterEvent("AUCTION_HOUSE_CLOSED")
ev:SetScript("OnEvent", function(_, e)
  if e == "AUCTION_HOUSE_CLOSED" then
    closeShopping()   -- Blizzard's tab and title back for the next visit
    if SH.frame then SH.frame:Hide() end
    if SH.tab then pcall(PanelTemplates_DeselectTab, SH.tab) end
    return
  end
  -- after the Quick sell tab (made 0.2 s after the auction house opens)
  C_Timer.After(0.3, function()
    if not SH.tab and ns.makeTab then
      SH.tab = ns.makeTab("EverlookAuctionsShoppingTab", "Shopping", openShopping, closeShopping, "shopping")
    end
    makeFrame()
    -- every tab is made: open the one the settings ask for (Sell.lua)
    if ns.openStartTab then ns.openStartTab() end
  end)
end)

ns.shoppingStore = SH.store   -- for tests/run.py

-- Shopping lists, a page of the main window (/eah import away from the auction house): paste a list (a leveling
-- guide's shopping list, a chat message, an export) and save it anywhere; buying it needs the auction house.
local pg = { name = "", have = false }
function SH.page(app, UI)
  app:Section("shopping", "Shopping lists", function(stack)
    UI.Header(stack, "Shopping lists", "Paste a list of items to buy, like a leveling guide's shopping list, and save it. "
      .. "At the auction house, its Shopping tab buys it (or /eah run <list>).")
    local area = UI.TextArea(stack.parent, stack.width, 150)
    pg.box = area.box
    stack:Add(area, 158)
    UI.Input(stack, { label = "Save as", desc = "The list's name. An existing list gets the items added.", width = 220,
      placeholder = "Shopping list", set = function(v) pg.name = v or "" end })
    UI.Toggle(stack, { label = "Count what I already have", desc = "Bags, bank, mail and your other characters count against the amounts.",
      get = function() return pg.have end, set = function(on) pg.have = on and true or false end })
    UI.ButtonRow(stack, { { label = "Import", style = "accent", width = 120, onClick = function()
      local text = pg.box:GetText() or ""
      if not text:match("%S") then pg.report = "Paste one item per line first, like 90x Rough Stone."; pg.note:Refresh(); return end
      pg.report = "Reading..."
      pg.note:Refresh()
      SH.import(text, pg.name ~= "" and pg.name or nil, pg.have, 0, function(lines, left)
        pg.report = table.concat(lines, "\n")
        pg.box:SetText(left and plain(table.concat(left, "\n")) or "")
        if pg.note then pg.note:Refresh() end
        if pg.list then pg.list:Refresh() end
      end)
    end } })
    pg.note = UI.Note(stack, function() return pg.report or SH.HOW end)
    pg.list = UI.List(stack, {
      items = function() return lists() end,
      empty = "No lists yet.",
      rowHeight = 40,
      title = function(l) return plain(l.name) end,
      detail = function(l)
        local n = 0
        for _ in ipairs(l.queries or {}) do n = n + 1 end
        local est = ns.buyList and ns.buyList.estimate and ns.buyList.estimate(l, ns.listImport and ns.listImport.idOf)
        local cost = est and est.priced > 0 and ("  \194\183  about %s at usual prices"):format(money(est.total)) or ""
        return ("%d item%s or search%s"):format(n, n == 1 and "" or "s", n == 1 and "" or "es") .. cost
      end,
      icon = function() return "list" end,
      buttons = { { label = "Delete", width = 80, confirm = true, onClick = function(l)
        local all = lists()
        for k, x in ipairs(all) do if x == l then table.remove(all, k) break end end
        pg.list:Refresh()
        render()
      end } },
      max = 100,
    })
  end, { group = "main", icon = "list", desc = "Paste and save shopping lists anywhere; buy them at the auction house." })
end

ns.shopping = SH

-- A list made elsewhere (the profession window's Shopping list) shows at once if the tab is open.
function ns.shoppingRefresh() render() end

local prevSlash, prevHelp = ns.slash, ns.help
function ns.slash(msg)
  if msg == "import" then
    if _G.AuctionHouseFrame and AuctionHouseFrame:IsShown() then SH.openImport()
    elseif ns.hub then ns.hub.open("shopping") end
    return true
  end
  if msg == "shop" or msg == "shopping" or msg == "lists" then
    if _G.AuctionHouseFrame and AuctionHouseFrame:IsShown() then openShopping() elseif ns.hub then ns.hub.open("shopping") end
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
      or "Make one in the auction house's Shopping tab with New."))
    return true
  end
  return prevSlash and prevSlash(msg) or false
end
function ns.help()
  if prevHelp then prevHelp() end
  print("  /eah shop  open the Shopping tab;  /eah run <list>  run a shopping list")
end
