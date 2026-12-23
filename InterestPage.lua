-- EverlookDB Auctions: the High interest page (Interest.lua has the numbers). One item at a time:
--   the verdict    one plain line for a decision ("Cheap now: 22% under its usual price, lowest this week") and a
--                  quieter one (rising or falling)
--   the chart      Hour: a line through every point, a dot per point in its source's colour. Day to Year: candles
--                  (open, high, low and close of the lowest price per bucket), with the listed count as bars under
--                  them and the usual price as a flat line. Hover a column for its numbers and every source in it.
--   the buttons    the view (Hour, Day, Week, Month, Quarter, Year; Week to start, the last one kept), Refresh all and
--                  Check next (at the auction house only; one click each, nothing searches by itself)
--   the list       your items (up to 100), the price now and how far from usual; click one to chart it, Remove to
--                  take it off. Add with the box, /eah interest <item>, or Add my watched items.
local ADDON, ns = ...
local I = ns.interest
if not I then return end

local EUI, T
local page = {}
I.pageState = page   -- for the tests

local function db() return ns.db and ns.db() or nil end
local function money(c) return ns.money and ns.money(c) or tostring(c) end
local function rgba(c) return c[1], c[2], c[3], c[4] or 1 end
local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  local okCall, a, b = pcall(fn, ...)
  if okCall then return a, b end
end
local function now() return (GetServerTime and GetServerTime()) or time() end

-- source colours: your own in green, the feed in blue, day lows grey
local SRC_COLOR = {
  L = { 0.40, 0.85, 0.45 }, S = { 0.30, 0.70, 0.95 }, B = { 0.95, 0.80, 0.30 }, F = { 0.60, 0.55, 0.95 }, D = { 0.55, 0.55, 0.55 },
  P = { 0.85, 0.55, 0.85 }, Z = { 0.45, 0.80, 0.80 },
}
local UP, DOWN = { 0.40, 0.85, 0.45 }, { 0.93, 0.36, 0.36 }

local function viewId()
  local d = db()
  return (d and d.interestView) or "week"
end

function I.selected()
  local d = db()
  local id = d and d.interestSel
  if id and I.has(id) then return id end
  local first = I.list()[1]
  return first and first.id or nil
end

local function select(id)
  local d = db()
  if d then d.interestSel = id end
end

-- What the chart draws for the picked item and view: { view, from, to, buckets, points, usual }.
function I.chartData(id, vid, t)
  t = t or now()
  local v = I.view(vid)
  local from = t - v.span
  local pts = I.points(id, from, t)
  -- Hour: every point; else candles. Day lows count only in views of a day or more per candle.
  local use = {}
  for _, p in ipairs(pts) do
    if not p.dayOnly or v.bucket >= 86400 or v.id == "month" then use[#use + 1] = p end
  end
  local buckets = I.buckets(use, from, t, v.bucket)
  local usual = I.usual(id)
  return { view = v, from = from, to = t, buckets = buckets, points = use, usual = usual }
end

---------------------------------------------------------------------------------------------------------------------
-- The chart

local CHART_H, LEFT, BOTTOM, BARS = 240, 64, 22, 36

local function short(c)
  if not c then return "" end
  if c >= 10000 then
    local g = c / 10000
    return (g >= 100 and ("%dg"):format(math.floor(g + 0.5))) or (("%.1fg"):format(g):gsub("%.0g", "g"))
  end
  if c >= 100 then return ("%ds"):format(math.floor(c / 100 + 0.5)) end
  return ("%dc"):format(c)
end

local function timeLabel(t, v)
  if v.span <= 86400 then return date("%H:%M", t) end
  if v.span <= 31 * 86400 then return date("%b %d", t) end
  return date("%b %d", t)
end

local function pool(f, key, make)
  f.pools[key] = f.pools[key] or {}
  f.used[key] = (f.used[key] or 0) + 1
  local p = f.pools[key][f.used[key]]
  if not p then p = make(); f.pools[key][f.used[key]] = p end
  p:Show()
  return p
end

local function tex(f, layer)
  return function()
    local t0 = f.plot:CreateTexture(nil, layer or "ARTWORK")
    t0:SetTexture(EUI.Util.WHITE)
    return t0
  end
end

local function drawChart(f)
  for _, list in pairs(f.pools) do for _, o in ipairs(list) do o:Hide() end end
  f.used = {}
  f.hover:Hide()
  local w = f:GetWidth() or 0
  if w <= 1 then w = f.stackWidth or 600 end
  local pw, ph = w - LEFT - 10, CHART_H - BOTTOM - 10
  if pw < 40 then return end
  f.plot:SetSize(pw, ph)
  local id = I.selected()
  f.drawn = nil
  if not id then
    f.empty:SetText("Add an item below to follow its price.")
    f.empty:Show()
    return
  end
  local cd = I.chartData(id, viewId())
  page.cd = cd
  local bs = cd.buckets
  if #bs == 0 then
    f.empty:SetText("No prices for this item in this view yet. Pick a longer view, or Refresh all at the auction house.")
    f.empty:Show()
    return
  end
  f.empty:Hide()
  local priceH = ph - BARS - 6
  local lo, hi, qmax = math.huge, 0, 0
  for _, b in ipairs(bs) do
    lo, hi = math.min(lo, b.l), math.max(hi, b.h)
    if b.qmax then qmax = math.max(qmax, b.qmax) end
  end
  if cd.usual then lo, hi = math.min(lo, cd.usual), math.max(hi, cd.usual) end
  local span = hi - lo
  if span <= 0 then span = math.max(1, hi * 0.1) end
  lo, hi = math.max(0, lo - span * 0.1), hi + span * 0.1
  local v = cd.view
  local function X(t) return (t - cd.from) / math.max(1, cd.to - cd.from) * pw end
  local function Y(p) return BARS + 6 + (p - lo) / (hi - lo) * priceH end
  -- grid with prices
  for gi = 0, 3 do
    local frac = gi / 3
    local line = pool(f, "grid", tex(f, "BACKGROUND"))
    line:SetVertexColor(rgba(T.divider))
    line:ClearAllPoints()
    line:SetPoint("BOTTOMLEFT", f.plot, "BOTTOMLEFT", 0, BARS + 6 + frac * priceH)
    line:SetSize(pw, 1)
    local lab = pool(f, "glabel", function() local s = EUI.Text(f, T.fontSmall, T.muted); s:SetJustifyH("RIGHT"); s:SetWidth(LEFT - 8); return s end)
    lab:ClearAllPoints()
    lab:SetPoint("RIGHT", f.plot, "BOTTOMLEFT", -8, BARS + 6 + frac * priceH)
    lab:SetText(short(math.floor(lo + frac * (hi - lo) + 0.5)))
  end
  -- three times under it
  for k = 0, 2 do
    local t = cd.from + (cd.to - cd.from) * k / 2
    local lab = pool(f, "xlabel", function() return EUI.Text(f, T.fontSmall, T.muted) end)
    lab:ClearAllPoints()
    lab:SetPoint("TOP", f.plot, "BOTTOMLEFT", X(t), -6)
    lab:SetText(k == 2 and "now" or timeLabel(t, v))
  end
  -- the usual price
  if cd.usual then
    local u = pool(f, "usual", tex(f, "BORDER"))
    u:SetVertexColor(rgba(T.accent))
    u:SetAlpha(0.6)
    u:ClearAllPoints()
    u:SetPoint("BOTTOMLEFT", f.plot, "BOTTOMLEFT", 0, Y(cd.usual))
    u:SetSize(pw, 1)
  end
  local slot = v.bucket > 0 and math.max(2, v.bucket / math.max(1, cd.to - cd.from) * pw) or 6
  local bodyW = math.max(1, math.min(12, slot * 0.7))
  local lines, dots, candles = 0, 0, 0
  local canLine = f.plot.CreateLine ~= nil and not f.noLines
  local px, py
  for _, b in ipairs(bs) do
    local x = X(b.t + (v.bucket > 0 and v.bucket / 2 or 0))
    -- the listed count, a bar at the bottom
    if b.qty and qmax > 0 then
      local bar = pool(f, "qty", tex(f, "BORDER"))
      bar:SetVertexColor(rgba(T.muted))
      bar:SetAlpha(0.35)
      bar:ClearAllPoints()
      bar:SetPoint("BOTTOM", f.plot, "BOTTOMLEFT", x, 0)
      bar:SetSize(math.max(1, bodyW), math.max(1, b.qty / qmax * BARS))
    end
    if v.bucket == 0 then
      -- Hour: a line through every point and a dot in its source's colour
      local y = Y(b.c)
      if px and canLine then
        local l = pool(f, "line", function()
          local ln = f.plot:CreateLine(nil, "ARTWORK")
          if ln and ln.SetThickness then ln:SetThickness(2) end
          return ln
        end)
        l:SetColorTexture(rgba(T.text))
        l:SetStartPoint("BOTTOMLEFT", f.plot, px, py)
        l:SetEndPoint("BOTTOMLEFT", f.plot, x, y)
        lines = lines + 1
      end
      local d = pool(f, "dot", tex(f, "OVERLAY"))
      local c = SRC_COLOR[b.last and b.last.src or "L"] or SRC_COLOR.L
      d:SetVertexColor(c[1], c[2], c[3], 1)
      d:ClearAllPoints()
      d:SetPoint("CENTER", f.plot, "BOTTOMLEFT", x, y)
      d:SetSize(5, 5)
      dots = dots + 1
      px, py = x, y
    else
      -- a candle: the wick from low to high, the body from open to close (green when it closed lower: cheaper)
      local col = b.c <= b.o and UP or DOWN
      local wick = pool(f, "wick", tex(f, "ARTWORK"))
      wick:SetVertexColor(col[1], col[2], col[3], 0.9)
      wick:ClearAllPoints()
      wick:SetPoint("BOTTOM", f.plot, "BOTTOMLEFT", x, Y(b.l))
      wick:SetSize(1, math.max(1, Y(b.h) - Y(b.l)))
      local body = pool(f, "body", tex(f, "OVERLAY"))
      body:SetVertexColor(col[1], col[2], col[3], 1)
      body:ClearAllPoints()
      body:SetPoint("BOTTOM", f.plot, "BOTTOMLEFT", x, Y(math.min(b.o, b.c)))
      body:SetSize(bodyW, math.max(1, math.abs(Y(b.c) - Y(b.o))))
      candles = candles + 1
    end
    -- hover: one invisible column per bucket
    local hit = pool(f, "hit", function()
      local btn = CreateFrame("Button", nil, f.plot)
      btn:SetScript("OnEnter", function(self) I.hoverTip(self, f) end)
      btn:SetScript("OnLeave", function() f.hover:Hide(); GameTooltip:Hide() end)
      return btn
    end)
    hit.bucket, hit.x = b, x
    hit:ClearAllPoints()
    hit:SetPoint("BOTTOM", f.plot, "BOTTOMLEFT", x, 0)
    hit:SetSize(math.max(3, slot), ph)
  end
  f.drawn = { buckets = #bs, lines = lines, dots = dots, candles = candles, lo = lo, hi = hi }
end

function I.hoverTip(self, f)
  local b = self.bucket
  if not b then return end
  f.hover:ClearAllPoints()
  f.hover:SetPoint("BOTTOM", f.plot, "BOTTOMLEFT", self.x, 0)
  f.hover:SetSize(1, f.plot:GetHeight() or 100)
  f.hover:Show()
  local v = page.cd and page.cd.view
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  if v and v.bucket > 0 then
    GameTooltip:AddLine(date("%a %d %b %H:%M", b.t) .. " to " .. date(v.bucket >= 86400 and "%a %d %b" or "%H:%M", b.t + v.bucket), 1, 0.82, 0)
    GameTooltip:AddDoubleLine("Open, close", money(b.o) .. "  " .. money(b.c), 1, 1, 1, 1, 1, 1)
    GameTooltip:AddDoubleLine("Low, high", money(b.l) .. "  " .. money(b.h), 1, 1, 1, 1, 1, 1)
  else
    GameTooltip:AddLine(date("%a %d %b %H:%M:%S", b.t), 1, 0.82, 0)
    GameTooltip:AddDoubleLine("Lowest price", money(b.c), 1, 1, 1, 1, 1, 1)
  end
  if b.qty then
    local q = b.qmin and b.qmax and b.qmin ~= b.qmax and (b.qmin .. " to " .. b.qmax) or tostring(b.qty)
    GameTooltip:AddDoubleLine("Listed", q, 1, 1, 1, 1, 1, 1)
  end
  if b.mv then GameTooltip:AddDoubleLine("Market value", money(b.mv), 1, 1, 1, 1, 1, 1) end
  local last = b.last
  if last and last.ladder and #last.ladder > 0 then
    GameTooltip:AddLine("Cheapest price steps", 0.8, 0.82, 0.86)
    for _, s in ipairs(last.ladder) do GameTooltip:AddDoubleLine("  " .. money(s[1]), s[2] .. " up", 0.9, 0.9, 0.9, 0.9, 0.9, 0.9) end
  end
  -- every point in it, newest first, with its source and time (at most 8)
  local shown = 0
  GameTooltip:AddLine("Points", 0.8, 0.82, 0.86)
  for k = #(b.points or {}), 1, -1 do
    local p = b.points[k]
    local c = SRC_COLOR[p.src] or SRC_COLOR.L
    GameTooltip:AddDoubleLine(("  %s  %s"):format(p.dayOnly and date("%d %b", p.t) or date("%H:%M:%S", p.t), I.SOURCES[p.src] or p.src),
      p.low and money(p.low) or "none up", c[1], c[2], c[3], 0.9, 0.9, 0.9)
    shown = shown + 1
    if shown >= 8 then
      if k > 1 then GameTooltip:AddLine(("  and %d more"):format(k - 1), 0.6, 0.6, 0.6) end
      break
    end
  end
  GameTooltip:Show()
end

local function buildChart(stack)
  local f = CreateFrame("Frame")
  f:SetParent(stack.parent)
  f.pools, f.used = {}, {}
  f.stackWidth = stack.width
  f.plot = CreateFrame("Frame", nil, f)
  f.plot:SetPoint("TOPLEFT", f, "TOPLEFT", LEFT, -10)
  f.hover = f.plot:CreateTexture(nil, "OVERLAY")
  f.hover:SetTexture(EUI.Util.WHITE)
  f.hover:SetVertexColor(rgba(T.muted))
  f.hover:SetAlpha(0.5)
  f.hover:Hide()
  f.empty = EUI.Text(f, T.font, T.muted)
  f.empty:SetPoint("CENTER", 0, 0)
  f.empty:Hide()
  function f:Refresh()
    local okD, err = pcall(drawChart, f)
    f.drawError = not okD and tostring(err) or false
  end
  f:SetScript("OnSizeChanged", function(self) self:Refresh() end)
  stack:Add(f, CHART_H, 8)
  f:Refresh()
  return f
end

---------------------------------------------------------------------------------------------------------------------
-- The page

local function refresh()
  if page.stack then page.stack:RefreshAll() end
end
I.refreshPage = refresh

local function itemName(id)
  for _, e in ipairs(I.list()) do if e.id == id then return e.name end end
  return "item " .. tostring(id)
end

local function qualityColor(id)
  local q = id and C_Item and C_Item.GetItemQualityByID and try(C_Item.GetItemQualityByID, id)
  local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  if c then return { c.r, c.g, c.b, 1 } end
end

-- The list's rows, with each item's verdict worked out once per refresh; the biggest move from usual first.
function I.rows(t)
  local out = {}
  for _, e in ipairs(I.list()) do
    local okV, line, p, usual = pcall(I.verdictFor, e.id, t)
    local r = { id = e.id, name = e.name, line = okV and line or nil, p = okV and p or nil, usual = okV and usual or nil }
    r.diff = (r.p and r.usual and r.usual > 0) and (r.p.low / r.usual - 1) or 0
    out[#out + 1] = r
  end
  table.sort(out, function(a, b)
    if math.abs(a.diff) ~= math.abs(b.diff) then return math.abs(a.diff) > math.abs(b.diff) end
    return a.name < b.name
  end)
  return out
end

function I.page(app, UI)
  EUI, T = UI, app.T or UI.Theme
  app:Section("interest", "High interest", function(stack)
    page.stack = stack
    UI.Header(stack, "High interest", ("Up to %d items you follow closely: every price the addon sees, kept with its time and where it came from."):format(I.MAX))
    -- add items: type names (several with commas), IDs, or Shift-click items into the box; Enter or Add
    local function addText(text, box)
      if not (text or ""):match("%S") then return end
      local n = I.addMany(text)
      if box and box.SetText then box:SetText("") end
      -- the newest one added is the one charted
      if n > 0 then
        local newest, at
        for _, e in ipairs(I.list()) do if not at or (e.at or 0) > at then newest, at = e, e.at or 0 end end
        if newest then select(newest.id) end
      end
      refresh()
    end
    page.add = UI.Input(stack, { placeholder = "Add items: type names (commas between them), or Shift-click items in your bags", width = 420,
      onEnter = addText, button = { label = "Add", width = 80, onClick = addText } })
    I.addText = addText
    -- the verdict for the picked item
    page.verdict = UI.Note(stack, function()
      local id = I.selected()
      if not id then return "Nothing followed yet. Add an item below, or type /eah interest <item>." end
      local name = itemName(id)
      local okV, main, _, _, second = pcall(I.verdictAndTrend, id)
      if not okV then return name end
      return ("|cffffffff%s|r\n%s%s"):format(name, main or "", second and ("\n" .. second) or "")
    end, T.text)
    -- the views
    local defs = {}
    for i, v in ipairs(I.VIEWS) do
      defs[i] = { label = v.label, width = 74, onClick = function()
        local d = db()
        if d then d.interestView = v.id end
        refresh()
      end }
    end
    defs.keywords = { "chart", "graph", "hour", "day", "week", "month", "quarter", "year" }
    defs.refresh = function(row)
      for i, v in ipairs(I.VIEWS) do
        local b = row.buttons[i]
        if b and b.label then b.label:SetTextColor(rgba(viewId() == v.id and T.accent or T.text)) end
      end
    end
    UI.ButtonRow(stack, defs)
    page.chart = buildChart(stack)
    page.legend = UI.Note(stack, function()
      local parts = {}
      for _, k in ipairs({ "L", "S", "B", "F", "P", "Z", "D" }) do
        local c = SRC_COLOR[k]
        parts[#parts + 1] = ("|cff%02x%02x%02x%s|r"):format(c[1] * 255, c[2] * 255, c[3] * 255, I.SOURCES[k])
      end
      local s = "Sources: " .. table.concat(parts, "  ") .. ".  The gold line is the usual price; grey bars are how many are listed."
      if I.saved == false then s = s .. "\n|cffffb84dThe EverlookDBAuctions_History addon isn't installed or is off, so points are kept until /reload only.|r" end
      return s
    end)
    -- fresh prices
    page.fresh = UI.ButtonRow(stack, {
      { label = "Refresh all", width = 130, style = "accent", onClick = function()
          if not I.atAH() then I.status = "Refresh all works at the auction house." ; refresh(); return end
          if not I.refreshAll() then refresh() end
        end, desc = "One request for every item on the list: the lowest price and how many are up. At the auction house." },
      { label = "Check next", width = 330, onClick = function()
          if not I.atAH() then I.status = "Check next works at the auction house."; refresh(); return end
          if not I.checkNext() then refresh() end
        end, desc = "Looks up one item in full (every price step): the one that changed at the last Refresh all, else the one unchecked longest. The number in brackets: how many changed at the last Refresh all." },
      refresh = function(row)
        local b = row.buttons[2]
        local e = I.nextItem()
        if b and b.SetText then
          local moved = I.movedCount()
          -- the name shortened so the label always fits the button
          local nm = e and e.name or ""
          if #nm > 22 then nm = nm:sub(1, 20) .. "..." end
          b:SetText(e and (("Check next: %s"):format(nm) .. (moved > 0 and (" (%d)"):format(moved) or "")) or "Check next")
        end
        for _, btn in ipairs(row.buttons) do if btn.SetUsable then btn:SetUsable(I.busy == nil) end end
      end,
      keywords = { "refresh", "update", "search", "check", "next", "live" },
    })
    page.status = UI.Note(stack, function()
      return I.status or (I.atAH() and "Every search you do of these items adds a point by itself." or
        "At the auction house: Refresh all and Check next. Full scans and the Price Feed add points by themselves.")
    end)

    UI.Header(stack, "Your items", "Click one to chart it. The biggest move from its usual price is at the top.")
    UI.ButtonRow(stack, {
      { label = "Add my watched items", width = 180, onClick = function()
          local W, n = ns.watch, 0
          for _, e in ipairs(W and W.list and W.list() or {}) do if I.add(e.id, e.name) then n = n + 1 end end
          I.status = n > 0 and ("Added %d watched items."):format(n) or "No watched items to add."
          refresh()
        end, desc = "Adds every item on your price alerts list." },
    })
    page.count = UI.Note(stack, function() return ("%d of %d items."):format(I.count(), I.MAX) end)
    page.list = UI.List(stack, {
      items = function() page.rows = I.rows(); return page.rows end,
      empty = "Nothing followed yet.",
      rowHeight = 40, max = I.MAX,
      title = function(r)
        local mark = r.id == I.selected() and "> " or ""
        local d = r.diff ~= 0 and (" |cff%s%+d%%|r"):format(r.diff < 0 and "6fd16f" or "ef5d5d", math.floor(r.diff * 100 + 0.5)) or ""
        return ("%s%s  |cffffffff%s|r%s"):format(mark, r.name, r.p and money(r.p.low) or "-", d)
      end,
      detail = function(r)
        if not r.p then return "No price yet." end
        return ("%s, %s"):format(I.ago(now() - r.p.t), I.SOURCES[r.p.src] or r.p.src)
      end,
      color = function(r) return qualityColor(r.id) end,
      icon = function(r) return r.id and C_Item and C_Item.GetItemIconByID and try(C_Item.GetItemIconByID, r.id) or nil end,
      onClick = function(r) select(r.id); refresh() end,
      buttons = { { label = "Remove", width = 80, onClick = function(r) I.remove(r.id); refresh() end } },
    })
  end, { group = "main", icon = "bars", desc = "Up to 100 items you follow: every price point with its time and source, as a chart by the hour, day, week, month, quarter or year." })

  app:Command("interest", "interest <item>", "High interest: follow an item's price closely (on its own: the page)",
    function(rest) I.command(rest) end, { "track", "follow", "chart", "graph" })

  table.insert(I.listeners, function()
    if page.stack and page.stack.parent and page.stack.parent:IsVisible() then refresh() end
  end)
end

-- Shift-click of an item (bags, chat, the auction house): added at once while the add box has the focus, or while the
-- page is open and you aren't typing in the chat.
local function linked(link)
  local box = page.add and page.add.box
  local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
  if not id then return end
  local focused = box and box.HasFocus and box:HasFocus()
  local open = page.stack and page.stack.parent and page.stack.parent.IsVisible and page.stack.parent:IsVisible()
  local chat = ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow()
  if not (focused or (open and not chat)) then return end
  if focused and box.SetText then
    -- the game may have put the link in the box too: the box is cleared, the item is added once
    C_Timer.After(0, function() if box:GetText():find("|Hitem:") then box:SetText("") end end)
  end
  if I.addText then I.addText(link) end
end
I.linked = linked
if ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", linked) end
if ChatFrameUtil and ChatFrameUtil.InsertLink then hooksecurefunc(ChatFrameUtil, "InsertLink", linked) end
