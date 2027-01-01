-- EverlookDB Auctions: the main window inside the auction house. When the auction house opens, the /eah window moves
-- into it: its menu down the left, its pages over the auction house's own area. It is the same window with the same
-- pages (one Shopping lists, one Crafting profit, one Quick sell), so whatever you pick, filter or queue is the same
-- at the auction house and away from it. The menu's first group is the auction house itself:
--   Buy, Sell, My auctions  Blizzard's own views (its Buy, Sell and Auctions tabs); the window shows only its menu
--                           then, and Blizzard's view sits beside it, moved right by the menu's width
--   Quick sell              the addon's own selling page
-- Blizzard's tabs under the window keep working: a click on one picks its page in the menu. Away from the auction
-- house the four auction house pages say "Open the auction house to use this".
-- The window opens on the page used last at the auction house (or Buy; the General setting "Open the auction house
-- on" can say Buy or Quick sell). When the auction house closes, the window leaves it: back where it was if it was
-- open before, else closed. The setting "Show this window inside the auction house" (General) turns all of this
-- off: Blizzard's auction house as it comes, and /eah as a window of its own beside it.
-- Inside the auction house the window is part of it: dragging its top bar (or its empty space) moves the whole auction
-- house, which stays where you leave it (db.ahSpot). It doesn't resize by itself, never hands its place to another
-- window, and its close button and Escape close the auction house, as Blizzard's would.
local ADDON, ns = ...

local D = {}
ns.ahDock = D

D.TAB_OF = { buy = 1, sell = 2, auctions = 3 }                   -- Blizzard's tab for each of its pages
D.PAGE_OF_TAB = { [1] = "buy", [2] = "sell", [3] = "auctions" }
D.AH_ONLY = { buy = true, sell = true, quicksell = true, auctions = true }
-- Blizzard's parts of the window that stay where they are when its views move right: its edge, portrait, title,
-- close button, background, and the money display on the bar along the bottom (the tabs hang under it anyway)
D.KEEP = { NineSlice = true, PortraitContainer = true, portrait = true, Portrait = true, CloseButton = true,
  TitleContainer = true, TitleBg = true, Bg = true, Background = true, TopTileStreaks = true, MoneyFrameBorder = true,
  MoneyFrameInset = true }

local function db() return ns.db and ns.db() end
local function ahFrame() return rawget(_G, "AuctionHouseFrame") end
local function app() return ns.app end
local function report(err) local h = geterrorhandler and geterrorhandler(); if h then pcall(h, err) end end

function D.ahOpen()
  local ah = ahFrame()
  return ah ~= nil and ah:IsShown() and true or false
end
function D.enabled()
  local d = db()
  return not (d and d.ahDock == false)
end
function D.isDocked() return D.docked ~= nil end
-- The window belongs in the auction house now (it is open, and the setting is on).
function D.wants() return D.enabled() and D.ahOpen() and ns.hub ~= nil and ns.hub.ready == true end

---------------------------------------------------------------------------------------------------------------------
-- Words and numbers (no frames: the tests run these offline)

-- The page the auction house opens on. d.openOn: "sell" (Quick sell), "browse" (Buy) or "last" (the default: the
-- page used last at the auction house, d.ahPage). Gear upgrades never by itself (it reads the whole scan); a page
-- that isn't there (any more) is Buy. Before 0.54 the last tab was d.lastTab: "sell", "shopping" or Blizzard's tab.
function D.landing(d, known)
  d = type(d) == "table" and d or {}
  local want = d.openOn or "last"
  if want == "sell" then return "quicksell" end
  if want ~= "last" then return "buy" end
  local p = d.ahPage
  if p == nil then
    local t = d.lastTab
    p = t == "sell" and "quicksell" or t == "shopping" and "shopping" or (type(t) == "number" and D.PAGE_OF_TAB[t]) or nil
  end
  if type(p) ~= "string" or p == "gear" then return "buy" end
  if known and not known[p] then return "buy" end
  return p
end

-- How far a point anchored to the auction house window must move when the window grows by `side` to make room for
-- the menu on its left: a point on its left edge by all of it, one in its middle by half (the window grows on the
-- right, which moves the middle by the other half), one on its right edge not at all.
function D.shiftX(relPoint, side)
  relPoint = tostring(relPoint or "CENTER")
  if relPoint:find("LEFT", 1, true) then return side end
  if relPoint:find("RIGHT", 1, true) then return 0 end
  return side / 2
end

-- What Blizzard's tab with this ID becomes in the menu: its page, or "other" for another addon's tab.
function D.pageOfTab(id) return D.PAGE_OF_TAB[id] or "other" end

-- How much wider the auction house window is while the menu sits in it (AHWidth.lua adds it).
function D.extraWidth() return D.docked and D.side or 0 end

-- The menu as the window lists it: { { group = id, title = text or nil, pages = { id, ... } } } in order. The same
-- window lists it in both places, so this is what the auction house shows and what /eah shows.
function D.menu(a)
  a = a or app()
  local out = {}
  if not a or not a.NavOrder then return out end
  local last
  for _, id in ipairs(a:NavOrder()) do
    local g = a.GroupOf and a:GroupOf(id)
    local gid = g and g.id or "main"
    if not last or last.group ~= gid then
      last = { group = gid, title = g and g.title or nil, pages = {} }
      out[#out + 1] = last
    end
    last.pages[#last.pages + 1] = id
  end
  return out
end

---------------------------------------------------------------------------------------------------------------------
-- Making room: Blizzard's views move right by the menu's width and the window grows by as much, so every list keeps
-- its width. Only the window's direct parts anchored to the window itself move (the rest hang off those).

local moved = {}          -- frame -> its points before
local hidden = {}         -- Blizzard's parts hidden while docked (the portrait, which would poke out of our corner)

local function ours(c)
  local name = c.GetName and c:GetName()
  if type(name) == "string" and name:find("^EverlookAuctions") then return true end
  if rawget(c, "eluiTheme") or rawget(c, "app") or rawget(c, "edbDocked") then return true end
  return false
end

local function makeRoom(ah, side)
  local keep = {}
  for k, v in pairs(ah) do
    if type(k) == "string" and D.KEEP[k] and type(v) == "table" then keep[v] = true end
  end
  for _, t in ipairs(ah.Tabs or {}) do keep[t] = true end
  for _, c in ipairs({ ah:GetChildren() }) do
    if not keep[c] and not moved[c] and not ours(c) and c.GetNumPoints then
      local pts, any = {}, false
      for i = 1, c:GetNumPoints() do
        local p = { c:GetPoint(i) }
        pts[i] = p
        if p[2] == ah then any = true end
      end
      if any then
        moved[c] = pts
        c:ClearAllPoints()
        for _, p in ipairs(pts) do
          local x = p[4] or 0
          if p[2] == ah then x = x + D.shiftX(p[3], side) end
          pcall(c.SetPoint, c, p[1], p[2], p[3], x, p[5] or 0)
        end
      end
    end
  end
  for _, k in ipairs({ "PortraitContainer", "portrait" }) do
    local part = rawget(ah, k)
    if type(part) == "table" and part.IsShown and part:IsShown() then part:Hide(); hidden[#hidden + 1] = part end
  end
end

local function giveRoomBack()
  for c, pts in pairs(moved) do
    pcall(function()
      c:ClearAllPoints()
      for _, p in ipairs(pts) do c:SetPoint(p[1], p[2], p[3], p[4] or 0, p[5] or 0) end
    end)
  end
  wipe(moved)
  for _, part in ipairs(hidden) do part:Show() end
  wipe(hidden)
end

---------------------------------------------------------------------------------------------------------------------
-- Blizzard's own views (Buy, Sell, My auctions): the window shows its menu only, and lets the mouse through beside it

-- on: only the menu (and the title row) shows and takes the mouse; off: the whole window, opaque.
function D.passthrough(on)
  local a = app()
  local f = a and a.window
  if not (f and D.docked) then return end
  on = on and true or false
  D.through = on
  for _, k in ipairs({ "bgFill", "bgEdge" }) do
    local part = rawget(f, k)
    if type(part) == "table" and part.SetShown then part:SetShown(not on) end
  end
  if f.edbDockBg then f.edbDockBg:SetShown(not on) end
  if on then
    if f.panelArea then f.panelArea:Hide() end
    if f.content then f.content:Hide() end
    if f.footerBar then f.footerBar:Hide() end
    if f.pageTitle then f.pageTitle:Hide() end
    if f.pageDesc then f.pageDesc:Hide() end
  end
  if f.EnableMouse then f:EnableMouse(not on) end
  -- back over Blizzard's views: above whatever of theirs came up meanwhile
  if not on and ns.raise then ns.raise(f) end
end

-- Blizzard's tab, clicked as the player would: its view comes up (under the window when one of ours is shown).
local function clickTab(i)
  local ah = ahFrame()
  for _, t in ipairs(ah and ah.Tabs or {}) do
    if t.GetID and t:GetID() == i then
      D.clicking = true
      pcall(t.Click, t)
      D.clicking = nil
      return true
    end
  end
  return false
end

-- The Buy, Sell or My auctions page shows: Blizzard's view for it. True when it is up (the page then has nothing of
-- its own to show).
function D.showBlizzard(id)
  local i = D.TAB_OF[id]
  if not (i and D.ahOpen()) then return false end
  local ah = ahFrame()
  local cur = ah and rawget(ah, "selectedTab")
  if cur ~= i or not D.docked then clickTab(i) end
  if D.docked then D.passthrough(true) end
  return true
end
-- One of our pages replaces Blizzard's view. Blizzard's Sell and Auctions views could draw over our pages, so
-- Blizzard's Buy view goes back under the window: our pages and the Deals and search views are built over that one.
-- The window is raised again on the next frame too, in case Blizzard raised parts of its views after the switch.
function D.blizzardOff()
  if D.docked and D.ahOpen() then
    local ah = ahFrame()
    local cur = ah and rawget(ah, "selectedTab")
    if cur ~= nil and cur ~= D.TAB_OF.buy then clickTab(D.TAB_OF.buy) end
  end
  D.passthrough(false)
  if C_Timer and C_Timer.After then
    C_Timer.After(0, function()
      local a = app()
      local f = a and a.window
      if f and D.docked and not D.through and ns.raise then ns.raise(f) end
    end)
  end
end

-- Another addon's tab under the auction house: its view shows beside the menu, with no page of ours lit.
local function reveal()
  local a = app()
  if not (a and D.docked) then return end
  for _, s in pairs(a.sections or {}) do if s.scroll then s.scroll:Hide() end end
  if a.HidePanels then a:HidePanels(nil) end
  a.current = nil
  if a.PaintNav then a:PaintNav() end
  D.passthrough(true)
end

-- A click on one of the auction house's tabs while the window is in it: the menu follows.
local hookedTabs = {}
local function onTab(self)
  if D.clicking or not D.docked then return end
  local id = self.GetID and self:GetID()
  local page = D.pageOfTab(id)
  local a = app()
  if not a then return end
  if page == "other" then reveal()
  elseif a.current ~= page then a:ShowSection(page) end
end
local function hookTabs(ah)
  for _, t in ipairs(ah.Tabs or {}) do
    if not hookedTabs[t] and t.HookScript then
      hookedTabs[t] = true
      t:HookScript("OnClick", onTab)
    end
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Moving the auction house. The window's top bar covers Blizzard's, and Blizzard's auction house can't be dragged, so
-- the bar moves the auction house itself. Blizzard's window manager puts its windows back in their place whenever one
-- opens or changes its width; the place you dragged the auction house to goes back on after it, each time. With the
-- setting off (no window of ours in it) the auction house is where Blizzard puts it.

D.TABS_H = 32                 -- the tabs hanging under the auction house stay on the screen too
local moving, placing         -- the drag under way; true while we place it ourselves
local mover                   -- follows the mouse while you drag

-- Where the auction house goes for a wished place (x from the screen's left, y from its top, 0 or less): all of it on
-- the screen when it fits, else its top left corner, so the bar is always in reach.
function D.keepOn(x, y, w, h, sw, sh)
  x = math.max(0, math.min(x, math.max(0, sw - w)))
  y = math.min(0, math.max(y, -math.max(0, sh - h)))
  return x, y
end

-- the auction house's scale against the screen's, and the screen's own
local function scales(ah)
  local a = ah.GetEffectiveScale and ah:GetEffectiveScale() or 1
  local u = UIParent.GetEffectiveScale and UIParent:GetEffectiveScale() or 1
  if not a or a <= 0 then a = 1 end
  if not u or u <= 0 then u = 1 end
  return a / u, u
end

-- the game lets no addon move a protected window in combat
local function heldByCombat(ah)
  return InCombatLockdown and InCombatLockdown() and ah.IsProtected and ah:IsProtected() and true or false
end

local function put(ah, x, y)
  local k = scales(ah)
  x, y = D.keepOn(x, y, (ah:GetWidth() or 0) * k, ((ah:GetHeight() or 0) + D.TABS_H) * k,
    UIParent:GetWidth() or 0, UIParent:GetHeight() or 0)
  placing = true
  local okP, err = pcall(function()
    ah:ClearAllPoints()
    ah:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x / k, y / k)
  end)
  placing = nil
  if not okP then report(err) end
  return x, y
end

-- The auction house back where you dragged it. False when you never did, or the setting is off.
function D.placeAH()
  local ah, d = ahFrame(), db()
  local p = d and d.ahSpot
  if not ah or type(p) ~= "table" or type(p.x) ~= "number" or type(p.y) ~= "number" then return false end
  if moving or not D.enabled() or heldByCombat(ah) then return false end
  put(ah, p.x, p.y)
  return true
end

-- Blizzard's own place for it, now.
local function blizzardPlace()
  local ah = ahFrame()
  if ah and ah:IsShown() and UpdateUIPanelPositions and not heldByCombat(ah) then pcall(UpdateUIPanelPositions, ah) end
end

-- Forgets where you dragged it (General: Reset spot).
function D.resetSpot()
  local d = db()
  if d then d.ahSpot = nil end
  blizzardPlace()
end

function D.stopMove()
  local m = moving
  if not m then return end
  moving = nil
  if mover then mover:Hide() end
  local d = db()
  if d and m.nx then d.ahSpot = { x = math.floor(m.nx + 0.5), y = math.floor(m.ny + 0.5) } end
end

function D.moveTick()
  local m, ah = moving, ahFrame()
  if not m then if mover then mover:Hide() end return end
  if not (ah and ah:IsShown() and D.docked) or heldByCombat(ah) or (IsMouseButtonDown and not IsMouseButtonDown("LeftButton")) then
    D.stopMove()
    return
  end
  local cx, cy = GetCursorPosition()
  if not (cx and cy) or (cx == m.lx and cy == m.ly) then return end
  m.lx, m.ly = cx, cy
  m.nx, m.ny = put(ah, m.x + (cx - m.cx) / m.u, m.y + (cy - m.cy) / m.u)
end

function D.startMove()
  local ah = ahFrame()
  if moving or not (ah and D.docked) or heldByCombat(ah) then return end
  local l, t = ah:GetLeft(), ah:GetTop()
  local cx, cy = GetCursorPosition()
  if not (l and t and cx and cy) then return end
  local k, u = scales(ah)
  moving = { cx = cx, cy = cy, lx = cx, ly = cy, u = u, x = l * k, y = t * k - (UIParent:GetHeight() or 0) }
  if not mover then
    mover = CreateFrame("Frame")
    mover:Hide()
    mover:SetScript("OnUpdate", D.moveTick)
  end
  mover:Show()
end

-- After Blizzard places the auction house: back to your place, in the same moment.
local placeHooked
local function hookPlace()
  local ah = ahFrame()
  if placeHooked or not (ah and hooksecurefunc) then return end
  placeHooked = true
  hooksecurefunc(ah, "SetPoint", function()
    if not placing and not moving then D.placeAH() end
  end)
end

---------------------------------------------------------------------------------------------------------------------
-- In and out

local function closeAH()
  local ah = ahFrame()
  if not ah then return end
  if HideUIPanel then
    local okH = pcall(HideUIPanel, ah)
    if okH and not ah:IsShown() then return end
  end
  ah:Hide()
end
D.closeAH = closeAH

-- Our window keeps the auction house's strata, just above everything Blizzard shows in it; it never jumps to the
-- front on a click (EverlookUI's click-to-front is for windows of their own).
local function settle(f)
  local ah = ahFrame()
  if not ah then return end
  if f.eluiClicks then f.eluiClicks:UnregisterEvent("GLOBAL_MOUSE_DOWN") end
  if ns.raise then ns.raise(f) else f:SetFrameStrata(ah:GetFrameStrata()) end
  -- the parts EverlookUI set above the window when it was made follow it (the title bar over the pages)
  local lvl = f:GetFrameLevel() or 1
  if f.titleBar and f.titleBar.SetFrameLevel then f.titleBar:SetFrameLevel(lvl + 10) end
end

local hooked
local function hookWindow(f)
  if hooked then return end
  hooked = true
  f:HookScript("OnShow", function(self) if D.docked then settle(self) end end)
  -- hidden while in the auction house: by the auction house closing (it takes the window along), or by something
  -- else (the window leaves the auction house, which goes back to Blizzard's own)
  f:HookScript("OnHide", function()
    if not D.docked or D.busy then return end
    D.release(D.ahOpen() and "hidden" or "closed")
  end)
end

-- Moves the window into the auction house and shows `page` (default: the landing page). True when it is there.
function D.dock(page)
  local a = app()
  local ah = ahFrame()
  if not (a and ah and D.wants()) then return false end
  if not a.window then a:CreateWindow() end
  local f = a.window
  if D.docked then
    if page and a.sections[page] then a:ShowSection(page) end
    return true
  end
  if a.hostIn and a.Unhost then a:Unhost() end
  hookWindow(f)
  -- the addon's own: the auction house's skin (Skin.lua) never restyles it
  if ns.UI and ns.UI.own then ns.UI.own(f) end
  local saved = { shown = f:IsShown(), page = a.current, parent = f:GetParent(), points = {}, hidden = {},
    w = f:GetWidth(), h = f:GetHeight(), scale = f:GetScale(), strata = f:GetFrameStrata(),
    drag = f:GetScript("OnDragStart"), dragStop = f:GetScript("OnDragStop"), escape = f.eluiEscape,
    clamped = f.IsClampedToScreen and f:IsClampedToScreen() or nil }
  for i = 1, (f.GetNumPoints and f:GetNumPoints() or 0) do saved.points[i] = { f:GetPoint(i) } end
  D.busy = true
  local okDock, err = pcall(function()
    if f:IsShown() then f:Hide() end
    D.docked = saved
    D.side = math.floor((a.sideW or 180) + 1)
    -- EverlookUI reads this as "drawn inside another window": never handed off, moved, sized or kept on screen
    f.eluiHosted = saved
    f:SetParent(ah)
    f:SetScale(1)
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", ah, "TOPLEFT", 0, 0)
    f:SetPoint("BOTTOMRIGHT", ah, "BOTTOMRIGHT", 0, (ns.BAR_H or 0) + 2)   -- the money and the price bar stay
    -- the window's empty space, and its top bar (EverlookUI's bar drags the outermost window: the auction house)
    f:SetScript("OnDragStart", D.startMove)
    f:SetScript("OnDragStop", D.stopMove)
    -- the title bar drags the outermost window (the auction house) through its drag scripts: ours while docked,
    -- even when another addon set its own there (put back when the window leaves)
    if ah.GetScript and ah.SetScript then
      saved.ahDrag = { start = ah:GetScript("OnDragStart"), stop = ah:GetScript("OnDragStop") }
      ah:SetScript("OnDragStart", D.startMove)
      ah:SetScript("OnDragStop", D.stopMove)
    end
    if f.resizeGrip then f.resizeGrip:Hide(); saved.hidden[#saved.hidden + 1] = f.resizeGrip end
    -- the close button and Escape close the auction house, as Blizzard's own would (ours sits over its title)
    local close = f.close
    if close and close.GetScript then
      saved.closeClick = close:GetScript("OnClick")
      close:SetScript("OnClick", function() GameTooltip:Hide(); closeAH() end)
      close.tip = "Close the auction house"
    end
    f.eluiEscape = function(self)
      if saved.escape and saved.escape(self) then return true end
      closeAH()
      return true
    end
    -- opaque under the pages: the window's own background lets a little through, and Blizzard's views are under it
    if not f.edbDockBg then
      local T = a.T or {}
      local c = T.bg or { 0.08, 0.09, 0.11 }
      f.edbDockBg = f:CreateTexture(nil, "BACKGROUND", nil, -8)
      f.edbDockBg:SetPoint("TOPLEFT", 1, -1)
      f.edbDockBg:SetPoint("BOTTOMRIGHT", -1, 1)
      f.edbDockBg:SetColorTexture(c[1], c[2], c[3], 1)
    end
    f.edbDockBg:Show()
    -- the menu is opaque too while Blizzard's Buy, Sell or Auctions shows beside it (the rest lets their view through)
    if not f.edbDockSide then
      local T = a.T or {}
      local c = T.bg or { 0.08, 0.09, 0.11 }
      f.edbDockSide = f:CreateTexture(nil, "BACKGROUND", nil, -8)
      f.edbDockSide:SetPoint("TOPLEFT", 1, -1)
      f.edbDockSide:SetPoint("BOTTOMLEFT", 1, 1)
      f.edbDockSide:SetColorTexture(c[1], c[2], c[3], 1)
    end
    f.edbDockSide:SetWidth(D.side - 1)
    f.edbDockSide:Show()
    makeRoom(ah, D.side)
    if ns.ahWidth and ns.ahWidth.apply then ns.ahWidth.apply() end
    hookTabs(ah)
    hookPlace()
    D.placeAH()
    f:Show()
    settle(f)
  end)
  D.busy = nil
  if not okDock then
    report(err)
    D.release("failed")
    return false
  end
  local known = {}
  for id in pairs(a.sections) do known[id] = true end
  page = (page and a.sections[page]) and page or D.landing(db(), known)
  a:ShowSection(page)
  return true
end

-- Takes the window out of the auction house (it closed, the setting went off, or something hid the window): the
-- auction house's own layout comes back, and the window is where it was before, open again if it was open.
function D.release(why)
  local s = D.docked
  if not s then return end
  local a = app()
  local f = a and a.window
  D.stopMove()
  D.busy = true
  pcall(D.passthrough, false)
  D.docked, D.through = nil, nil
  pcall(giveRoomBack)
  if ns.ahWidth and ns.ahWidth.apply then pcall(ns.ahWidth.apply) end
  local ah = ahFrame()
  if type(s.ahDrag) == "table" and ah then
    ah:SetScript("OnDragStart", s.ahDrag.start)
    ah:SetScript("OnDragStop", s.ahDrag.stop)
  end
  if f then
    pcall(function()
      if a.HidePanels then a:HidePanels(nil) end
      f:Hide()
      f.eluiHosted = nil
      if f.edbDockBg then f.edbDockBg:Hide() end
      if f.edbDockSide then f.edbDockSide:Hide() end
      if f.EnableMouse then f:EnableMouse(true) end
      f:SetParent(s.parent or UIParent)
      f:SetScale(s.scale or 1)
      if s.strata then f:SetFrameStrata(s.strata) end
      f:ClearAllPoints()
      for _, p in ipairs(s.points) do f:SetPoint(unpack(p)) end
      if #s.points == 0 then f:SetPoint("CENTER") end
      if s.w and s.h then f:SetSize(s.w, s.h) end
      f:SetScript("OnDragStart", s.drag)
      f:SetScript("OnDragStop", s.dragStop)
      f.eluiEscape = s.escape
      if f.close and s.closeClick then f.close:SetScript("OnClick", s.closeClick); f.close.tip = "Close" end
      for _, part in ipairs(s.hidden) do part:Show() end
    end)
  end
  D.busy = nil
  if not a then return end
  -- the page away from the auction house: the one it showed before, else the page used last there
  local d = db()
  local back = s.page
  if not back or D.AH_ONLY[back] then back = ns.hub and ns.hub.startPage(d and d.hubPage, a.sections) or "home" end
  a.current = back
  if why == "closed" and s.shown and f then
    pcall(a.Open, a, back)
  end
end

-- The page the window shows: remembered as the auction house's last page while it is there (Hub.lua's onPage).
function D.onPage(id)
  if not D.docked then return false end
  local d = db()
  if d and id then d.ahPage = id end
  return true
end

-- /eah, the minimap button, a page link while the auction house is open: the window in it, on that page.
function D.open(page)
  if not D.wants() then return false end
  return D.dock(page)
end

-- The key binding or the minimap button again while the window is in the auction house: Blizzard's own auction
-- house for this visit (the window leaves it); pressed once more, it comes back.
function D.toggle()
  if D.docked then
    D.release("hidden")
    return true
  end
  return D.open()
end

-- Advanced search, the Deals view and shopping lists run on Blizzard's Buy view (Search.lua): Buy comes up first.
local prevOpenSearch = ns.openSearch
if prevOpenSearch then
  function ns.openSearch(...)
    local a = app()
    if D.docked and D.ahOpen() and a and a.current ~= "buy" and a.sections.buy then pcall(a.ShowSection, a, "buy") end
    return prevOpenSearch(...)
  end
end

-- The setting changed (General): in or out now.
function D.apply()
  if D.enabled() then
    if D.ahOpen() then D.dock() end
  else
    D.release("closed")
    blizzardPlace()
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Events

if CreateFrame then
  local ev = CreateFrame("Frame")
  ev:RegisterEvent("AUCTION_HOUSE_SHOW")
  ev:RegisterEvent("AUCTION_HOUSE_CLOSED")
  ev:SetScript("OnEvent", function(_, e)
    if e == "AUCTION_HOUSE_CLOSED" then
      D.release("closed")
      -- an auction house page shown in the window away from it: its "open the auction house" note
      local a = app()
      if a and a:IsShown() and a.current and D.AH_ONLY[a.current] then pcall(a.ShowSection, a, a.current) end
      return
    end
    -- where you left it, from the first moment
    hookPlace()
    D.placeAH()
    -- after the auction house's own frames and the addon's views are made (0.2 to 0.5 s after it opens)
    C_Timer.After(0.6, function()
      if not D.ahOpen() then return end
      if D.wants() then
        D.dock()
      else
        local a = app()
        if a and a:IsShown() and a.current and D.AH_ONLY[a.current] then pcall(a.ShowSection, a, a.current) end
      end
    end)
  end)
end
