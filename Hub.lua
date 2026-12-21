-- EverlookDB Auctions: the main window. One window holds everything the addon does: a Home page with one card per
-- area, the addon's own pages (Advanced search over the last scan and the Price Feed, the AH log, Crafting profit,
-- Gear upgrades, Merchant's Favor) and, under a Settings heading, every settings page. It is the EverlookUI window
-- /eah opens (Options.lua makes it); this file adds the pages and the ways in:
--   /eah (bare), the minimap button (MinimapButton.lua), Everlook Bar's launcher, a key binding (Bindings.xml) and
--   the "Open in EverlookDB Auctions" link on the auction house's price bar all open this one window.
-- The pages are the addon's existing views, moved in: the AH log (Purchases.lua), Crafting profit (ProfitWindow.lua),
-- Advanced search (Search.lua), Gear upgrades (UpgradesTab.lua), Quick sell (Sell.lua), Shopping lists (Shopping.lua)
-- and Quest items (Quests.lua) draw into the page instead of a window or tab of their own.
-- The menu is grouped (H.MENU): Home; AUCTION HOUSE (Buy, Sell, Quick sell, My auctions: they need the auction house
-- and say so away from it); PLAN & PROFIT; MY GOLD; then the settings. At the auction house this same window sits
-- inside it with the same menu and pages (AHDock.lua), so a page's state is the same in both places.
-- It opens on the page used last, but never on Gear upgrades by itself (that page reads the whole scan).
-- Nothing here opens by itself, takes focus or closes another window; the window moves and Escape closes it.
local ADDON, ns = ...
local EUI = LibStub and LibStub("EverlookUI-1", true)
local U = EUI and EUI.Util

local H = {}
ns.hub = H

-- The addon's own pages (the ones this file adds; Deals, Gold, Disenchanting and Characters add their own).
H.PAGES = {
  { id = "home", title = "Home", icon = "home" },
  { id = "buy", title = "Buy", icon = "bag" },
  { id = "sell", title = "Sell", icon = "share" },
  { id = "quicksell", title = "Quick sell", icon = "external" },
  { id = "auctions", title = "My auctions", icon = "flag" },
  { id = "search", title = "Advanced search", icon = "search" },
  { id = "shopping", title = "Shopping lists", icon = "list" },
  { id = "log", title = "AH log", icon = "coins" },
  { id = "crafts", title = "Crafting profit", icon = "hammer" },
  { id = "gear", title = "Gear upgrades", icon = "sword" },
  { id = "raidkit", title = "Raid kit", icon = "shield" },
  { id = "leveling", title = "Cheap consumables", icon = "flask" },
  { id = "quests", title = "Quest items", icon = "scroll" },
  { id = "favor", title = "Merchant's Favor", icon = "star" },
  { id = "skillup", title = "Level a profession", icon = "flask" },
}

-- The menu, in both places (here and inside the auction house): the groups and their pages in order. The settings
-- pages follow under SETTINGS (Options.lua's groups name these).
H.GROUPS = { { id = "main" }, { id = "ah", title = "Auction house" }, { id = "plan", title = "Plan & profit" },
  { id = "gold", title = "My gold" }, { id = "settings", title = "Settings" } }
H.MENU = {
  { "main", { "home" } },
  { "ah", { "buy", "sell", "quicksell", "auctions" } },
  { "plan", { "search", "deals", "interest", "shopping", "crafts", "skillup", "gear", "leveling", "raidkit", "quests", "disenchant", "favor" } },
  { "gold", { "log", "gold", "where" } },
}

-- Puts the pages in H.MENU's groups and order; any other page (the settings) keeps its place after them.
function H.arrange(a)
  if not (a and a.sections and a.order) then return end
  local order, seen = {}, {}
  for _, g in ipairs(H.MENU) do
    for _, id in ipairs(g[2]) do
      local s = a.sections[id]
      if s and not seen[id] then
        s.group = g[1]
        order[#order + 1] = id
        seen[id] = true
      end
    end
  end
  for _, id in ipairs(a.order) do
    if not seen[id] then order[#order + 1] = id; seen[id] = true end
  end
  a.order = order
end
H.FAVOR_CURRENCY = 3402   -- Merchant's Favor (WoW Forever)

local function rgba(c) return c[1], c[2], c[3], c[4] or 1 end
local function db() return ns.db and ns.db() end
local function money(c) return ns.money and ns.money(c) or tostring(c) end
local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  local okT, a, b, c, d = pcall(fn, ...)
  if okT then return a, b, c, d end
end

---------------------------------------------------------------------------------------------------------------------
-- Words and numbers (no frames: the tests run these offline)

-- The page to open when none is asked for: the one used last, except Gear upgrades (never by itself) and pages that
-- don't exist (any more).
H.MOVED = { flips = "deals" }   -- pages that became part of another (Shard flips is a filter of Deals now)
function H.startPage(last, known)
  if type(last) ~= "string" or last == "gear" then return "home" end
  last = H.MOVED[last] or last
  if known and not known[last] then return "home" end
  return last
end

-- Local midnight of the day `now` is in.
function H.dayStart(now)
  local t = date("*t", now)
  return time({ year = t.year, month = t.month, day = t.day, hour = 0, min = 0, sec = 0 })
end

-- Copper taken from the mail today and in the last 7 days (the AH log's Income), and the sales waiting in the mail.
function H.income(list, pending, now)
  now = now or time()
  -- the income ledger (Ledger.lua): real gains only, sales waiting from the auctions' records
  local LG = ns.ledger
  local s = LG and LG.get and LG.get()
  if s then return LG.hubNumbers(s, db() and db().bought, now) end
  local since, week = H.dayStart(now), now - 7 * 86400
  local today, sevenDays = 0, 0
  for _, e in ipairs(list or {}) do
    local t, c = tonumber(e.t) or 0, tonumber(e.c) or 0
    if t >= week then sevenDays = sevenDays + c end
    if t >= since then today = today + c end
  end
  local waiting, est = 0, 0
  for _, e in ipairs(pending or {}) do
    waiting = waiting + 1
    est = est + (tonumber(e.est) or 0)
  end
  return today, sevenDays, waiting, est
end

-- "12 min old", "3 h old", "2 days old"
function H.age(t, now)
  local d = math.max(0, (now or time()) - (t or 0))
  if d < 90 then return "just now" end
  if d < 5400 then return math.floor(d / 60 + 0.5) .. " min old" end
  if d < 129600 then return math.floor(d / 3600 + 0.5) .. " h old" end
  return math.floor(d / 86400 + 0.5) .. " days old"
end

-- Where the newest prices of this realm's (your faction's) auction house come from and how old they are:
-- "Alliance: 8,123 prices, 12 min old", "Price Feed: other players' scan, 5 min old", or why there are none.
function H.priceLines(now)
  local out = {}
  local key = ns.houseOrFaction and ns.houseOrFaction()
  local d = db()
  local h = key and d and d.houses and d.houses[key]
  local side = key and key:match("%-(%a+)$") or "This auction house"
  if h and h.scanned then
    local n = ns.countItems and ns.countItems(h) or 0
    out[#out + 1] = ("%s: %s prices, your scan %s"):format(side, ns.num and ns.num(n) or n, H.age(h.scanned, now))
  else
    out[#out + 1] = side .. ": no scan of your own yet (open the auction house once)"
  end
  local sh = ns.shared and key and ns.shared.house(key)
  if sh and ns.shared.localAt then
    out[#out + 1] = "Price Feed: other players' scan, " .. H.age(ns.shared.localAt(sh), now)
  elseif ns.shared and ns.shared.state then
    local st = ns.shared.state()
    out[#out + 1] = st == "none" and "Price Feed: off (the EverlookDB App brings it)" or "Price Feed: no scan of this house yet"
  end
  return out
end

-- The age of the newest prices, own or the Price Feed's: seconds, and whether they are the feed's.
function H.newestPrices(now)
  local at, shared = nil, false
  if ns.pricesAt then at, shared = ns.pricesAt() end
  if not at then return nil end
  return math.max(0, (now or time()) - at), shared
end

-- Bags: what sells for more at the auction house than at a vendor (not soulbound), and grey items for a vendor.
-- Returns { auction = n, auctionWorth = copper, junk = n, junkWorth = copper }.
function H.bagAdvice()
  local out = { auction = 0, auctionWorth = 0, junk = 0, junkWorth = 0 }
  local C = C_Container
  if not C or not C.GetContainerNumSlots then return out end
  for bag = 0, 5 do
    for slot = 1, (try(C.GetContainerNumSlots, bag) or 0) do
      local info = try(C.GetContainerItemInfo, bag, slot)
      local id = info and info.itemID
      if id then
        local n = info.stackCount or 1
        if info.quality == 0 then
          local okI, _, _, _, _, _, _, _, _, _, _, sell = pcall(C_Item.GetItemInfo, id)
          if okI and type(sell) == "number" and sell > 0 then
            out.junk, out.junkWorth = out.junk + 1, out.junkWorth + sell * n
          end
        elseif not info.isBound and ns.sellVerdict then
          local which = ns.sellVerdict(id)
          local it = which == "auction" and ns.itemFor and ns.itemFor(id)
          if it and it[1] then
            out.auction, out.auctionWorth = out.auction + 1, out.auctionWorth + it[1] * n
          end
        end
      end
    end
  end
  return out
end

-- Merchant's Favor you have (nil when the game doesn't say).
function H.favorHave()
  local C = C_CurrencyInfo
  local info = C and try(C.GetCurrencyInfo, H.FAVOR_CURRENCY)
  return info and tonumber(info.quantity) or nil
end

-- EverlookDB Crafting's best crates (its API, version 4), or nil when it isn't loaded or is older.
function H.favorBest(n)
  local api = rawget(_G, "EverlookCraftAPI")
  if not api or (api.version or 0) < 4 or not api.favorBest then return nil end
  return try(api.favorBest, n or 3)
end

-- The minimap button's place on the edge: x, y from the minimap's centre for an angle (degrees). Round minimaps put
-- it on the circle; square corners push it out to the square's edge. shape is GetMinimapShape()'s answer.
local QUADRANTS = {
  ROUND = { true, true, true, true }, SQUARE = { false, false, false, false },
  ["CORNER-TOPLEFT"] = { false, false, false, true }, ["CORNER-TOPRIGHT"] = { false, false, true, false },
  ["CORNER-BOTTOMLEFT"] = { false, true, false, false }, ["CORNER-BOTTOMRIGHT"] = { true, false, false, false },
  ["SIDE-LEFT"] = { false, true, false, true }, ["SIDE-RIGHT"] = { true, false, true, false },
  ["SIDE-TOP"] = { false, false, true, true }, ["SIDE-BOTTOM"] = { true, true, false, false },
  ["TRICORNER-TOPLEFT"] = { false, true, true, true }, ["TRICORNER-TOPRIGHT"] = { true, false, true, true },
  ["TRICORNER-BOTTOMLEFT"] = { true, true, false, true }, ["TRICORNER-BOTTOMRIGHT"] = { true, true, true, false },
}
-- quadrants: 1 bottom right, 2 bottom left, 3 top right, 4 top left; true = round there
function H.minimapOffset(angle, shape, radius)
  local a = math.rad(angle or 0)
  local x, y = math.cos(a), math.sin(a)
  local q = 1
  if x < 0 then q = q + 1 end
  if y > 0 then q = q + 2 end
  local round = (QUADRANTS[shape or "ROUND"] or QUADRANTS.ROUND)[q]
  if round then return x * radius, y * radius end
  local diag = math.sqrt(2 * radius * radius) - 10
  return math.max(-radius, math.min(x * diag, radius)), math.max(-radius, math.min(y * diag, radius))
end

---------------------------------------------------------------------------------------------------------------------
-- Opening the window

local function app() return ns.app end

-- Opens the window on a page (default: the page used last, never Gear upgrades). True when it opened. While the
-- auction house is open the window opens inside it (AHDock.lua).
function H.open(page)
  local a = app()
  if not a or not a.sections or not H.ready then return false end
  -- Shard flips is the Deals page's Disenchant flips filter now
  if page == "flips" and ns.deals and ns.deals.openPage and a.sections.deals then ns.deals.openPage("flips"); return true end
  if page and not a.sections[page] then page = nil end
  local D = ns.ahDock
  if D and D.wants() and D.open(page) then return true end
  a:Open(page)
  return true
end

function H.close() local a = app(); if a then a:Close() end end
function H.isOpen(page)
  local a = app()
  if not a or not a:IsShown() then return false end
  return page == nil or a.current == page
end
-- Open, or close when that page is already up. In the auction house, the window leaves it (Blizzard's own auction
-- house for this visit) and comes back.
function H.toggle(page)
  local D = ns.ahDock
  if not page and D and (D.isDocked() or D.wants()) and D.toggle() then return end
  if H.isOpen(page) then H.close(); return end
  H.open(page)
end

-- The key binding (Bindings.xml)
function EverlookDBAuctions_ToggleMain() H.toggle() end
BINDING_HEADER_EVERLOOKDBAUCTIONS = "EverlookDB Auctions"
BINDING_NAME_EVERLOOKDBAUCTIONS_TOGGLE = "Open or close EverlookDB Auctions"

-- Moves one of the addon's own windows into a page: no window edge, close button, dragging or keys of its own (the
-- main window has them), at holder's top left.
function H.dock(f, holder, x, y)
  if f:GetParent() ~= holder then f:SetParent(holder) end
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", holder, "TOPLEFT", x or 0, y or 0)
  f.edbDocked = holder
  if f.SetMovable then f:SetMovable(false) end
  f:SetScript("OnDragStart", nil)
  f:SetScript("OnDragStop", nil)
  -- its empty space moves the main window, like the page around it
  if ns.UI and ns.UI.dragsWindow then ns.UI.dragsWindow(f) elseif f.RegisterForDrag then f:RegisterForDrag() end
  f:SetScript("OnKeyDown", nil)
  if f.EnableKeyboard then f:EnableKeyboard(false) end
  if f.SetToplevel then f:SetToplevel(false) end
  f:SetFrameStrata(holder:GetFrameStrata())
  f:SetFrameLevel((holder:GetFrameLevel() or 1) + 2)
  for _, k in ipairs({ "bgFill", "bgEdge", "accentLine", "closeButton", "grip", "titleBar" }) do
    local part = rawget(f, k)
    if part and part.Hide then part:Hide() end
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Drawing helpers: the same title row as the AH log and Crafting profit (icon, title, one grey line under it)

local T
local PAD = 20

local function text(parent, size, color, justify)
  local fs = EUI.Text(parent, size, color)
  fs:SetJustifyH(justify or "LEFT")
  return fs
end

function H.head(holder, icon, title, sub)
  T = T or (ns.app and ns.app.T) or EUI.Theme
  local h = {}
  h.icon = holder:CreateTexture(nil, "ARTWORK")
  h.icon:SetSize(18, 18)
  h.icon:SetPoint("TOPLEFT", PAD, -10)
  if EUI.SetIcon(h.icon, icon) then h.icon:SetVertexColor(rgba(T.accent)) end
  h.title = text(holder, T.fontHuge, T.text)
  h.title:SetPoint("LEFT", h.icon, "RIGHT", 8, 0)
  h.title:SetText(title)
  h.sub = text(holder, T.font - 1, T.muted)
  h.sub:SetPoint("TOPLEFT", PAD, -38)
  h.sub:SetPoint("RIGHT", holder, "RIGHT", -PAD, 0)
  h.sub:SetWordWrap(false)
  h.sub:SetText(sub or "")
  return h
end

-- A page body under the title row, inset like the AH log's card.
local function body(holder, top)
  local b = CreateFrame("Frame", nil, holder)
  b:SetPoint("TOPLEFT", holder, "TOPLEFT", 16, -(top or 60))
  b:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -16, 16)
  return b
end

-- A note behind a moved-in view, for when the auction house has it right now.
local function awayNote(holder, what)
  local n = text(holder, T.font, T.muted, "CENTER")
  n:SetPoint("CENTER", 0, 20)
  n:SetText(what .. " is open at the auction house right now.\nClose it there, or pick this page again.")
  return n
end

-- A home card: a line icon, a title, two lines, and the whole card a button into its page (a chevron on the right).
local CARD_H = 84
local function card(parent, icon, title, onOpen)
  local c = CreateFrame("Button", nil, parent)
  c:SetHeight(CARD_H)
  c.bg = U.Round(c, T.radius, "BACKGROUND")
  c.bg:SetAllPoints(c)
  c.bg:SetVertexColor(rgba(T.card))
  c.edge = U.RoundOutline and U.RoundOutline(c, T.radius, "BORDER") or nil
  if c.edge then c.edge:SetAllPoints(c); c.edge:SetVertexColor(rgba(T.divider)) end
  c.icon = c:CreateTexture(nil, "ARTWORK")
  c.icon:SetSize(20, 20)
  c.icon:SetPoint("TOPLEFT", 16, -16)
  if EUI.SetIcon(c.icon, icon) then c.icon:SetVertexColor(rgba(T.accent)) end
  c.title = text(c, T.fontTitle, T.text)
  c.title:SetPoint("TOPLEFT", 48, -16)
  c.title:SetText(title)
  c.line1 = text(c, T.font, T.text)
  c.line1:SetPoint("TOPLEFT", 48, -38)
  c.line1:SetPoint("RIGHT", -36, 0)
  c.line1:SetWordWrap(false)
  c.line2 = text(c, T.font - 1, T.muted)
  c.line2:SetPoint("TOPLEFT", 48, -57)
  c.line2:SetPoint("RIGHT", -36, 0)
  c.line2:SetWordWrap(false)
  if onOpen then
    c.chev = c:CreateTexture(nil, "ARTWORK")
    c.chev:SetSize(10, 10)
    c.chev:SetPoint("RIGHT", -16, 0)
    if EUI.SetIcon(c.chev, "chevron") then c.chev:SetVertexColor(rgba(T.muted)) end
    -- the chevron atlas points down; turned a quarter it points right, "go there"
    if c.chev.SetRotation then c.chev:SetRotation(math.pi / 2) end
    c:SetScript("OnClick", onOpen)
    c:SetScript("OnEnter", function(self)
      self.bg:SetVertexColor(rgba(T.surface))
      if self.chev then self.chev:SetVertexColor(rgba(T.accent)) end
    end)
    c:SetScript("OnLeave", function(self)
      self.bg:SetVertexColor(rgba(T.card))
      if self.chev then self.chev:SetVertexColor(rgba(T.muted)) end
    end)
  else
    c:EnableMouse(false)
  end
  function c:Set(l1, l2)
    self.line1:SetText(l1 or "")
    self.line2:SetText(l2 or "")
  end
  return c
end

---------------------------------------------------------------------------------------------------------------------
-- Home

local home = {}

-- Search the last scan and the Price Feed from Home: Advanced search with the words in it. backTo: the page a Back
-- button on Search returns to (the Raid kit's rows), nil for none.
function H.searchPrices(words, backTo)
  words = tostring(words or ""):gsub("^%s+", ""):gsub("%s+$", "")
  H.pendingQuery = words ~= "" and words or nil
  H.searchBack = backTo
  H.open("search")
end

H.HOME_SUB = "Everything EverlookDB Auctions keeps for you. At the auction house this window sits inside it, with the same pages."

-- Home's line about the Deals: "4 deals in the newest scan: Silk Cloth first (38% of usual). See the Deals page.", or nil.
function H.dealsLine()
  local D = ns.deals
  local n = D and (D.mainCount and D.mainCount() or #D.list) or 0
  if n == 0 then return nil end
  local top = D.list[1]
  local why = top.reasons and top.reasons[1] and top.reasons[1].text
  return ("%s in the newest scan: %s first%s. See the Deals page."):format(D.countText(n), top.name, why and (" (" .. why .. ")") or "")
end

local function buildHome(holder)
  home.frame = holder
  local head = H.head(holder, "home", "Home", H.HOME_SUB)
  home.head = head
  -- the night market behind the title (EverlookUI 25): the line under the title keeps to its darker left side
  local top = 66
  if EUI.BannerBackdrop then
    home.banner = EUI.BannerBackdrop(holder, 100, T)
    local bh = home.banner:Set("Interface\\AddOns\\" .. ADDON .. "\\Media\\AuctionsBanner")
    if bh > 0 then
      top = math.max(top, bh + 10)
      head.sub:SetPoint("RIGHT", holder, "LEFT", 380, 0)
      head.sub:SetWordWrap(true)
    end
  end
  home.top = top

  -- Prices anywhere: the remote auction house, a search box on Home
  local p = card(holder, "search", "Prices anywhere", nil)
  p:SetPoint("TOPLEFT", PAD, -top)
  p:SetPoint("RIGHT", holder, "RIGHT", -PAD, 0)
  p:SetHeight(104)
  p:EnableMouse(true)
  if ns.UI and ns.UI.dragsWindow then ns.UI.dragsWindow(p) end   -- nothing to click on the card itself
  p.line1:SetPoint("RIGHT", -16, 0)
  p.line2:SetPoint("RIGHT", -16, 0)
  local box = EUI.EditBox(p, 360, 26)
  box:SetPoint("TOPLEFT", 48, -70)
  box:SetPoint("RIGHT", p, "RIGHT", -112, 0)
  box:SetTextInsets(10, 10, 0, 0)
  box.hint = text(box, T.font, T.muted)
  box.hint:SetPoint("LEFT", 10, 0)
  box.hint:SetText("An item's name, or a query like  slot is trinket and price lt 5g")
  box:HookScript("OnTextChanged", function(self) self.hint:SetShown((self:GetText() or "") == "") end)
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus(); H.searchPrices(self:GetText()) end)
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  home.box = box
  -- the page's one gold button
  local go = EUI.Button(p, "Search", function() box:ClearFocus(); H.searchPrices(box:GetText()) end, 84, "accent")
  go:SetPoint("LEFT", box, "RIGHT", 12, 0)
  home.prices = p

  -- the cards, two columns
  local cards = {
    { "income", "bars", "Gold and income", function() if ns.gold and H.open("gold") then return end
      if ns.purchases then ns.purchases.mode = "income" end; H.open("log") end },
    { "loot", "bag", "Looted today", function() if ns.purchases then ns.purchases.mode = "looted" end; H.open("log") end },
    { "favor", "star", "Merchant's Favor", function() H.open("favor") end },
    { "gear", "sword", "Gear upgrades", function() H.open("gear") end },
    { "crafts", "hammer", "Crafting profit", function() H.open("crafts") end },
    { "chars", "user", "Your characters", function() H.open("where") end },
  }
  home.cards = {}
  for i, d in ipairs(cards) do
    local c = card(holder, d[2], d[3], d[4])
    home.cards[d[1]] = c
    c.slotIndex = i
  end
  local function layout()
    local w = holder:GetWidth() or 0
    if w <= 0 then return end
    local cw = math.floor((w - PAD * 2 - 12) / 2)
    for _, c in pairs(home.cards) do
      local i = c.slotIndex - 1
      local col, row = i % 2, math.floor(i / 2)
      c:ClearAllPoints()
      c:SetPoint("TOPLEFT", holder, "TOPLEFT", PAD + col * (cw + 12), -(top + 104 + 12 + row * (CARD_H + 12)))
      c:SetWidth(cw)
    end
  end
  holder:SetScript("OnSizeChanged", layout)
  layout()
  home.layout = layout

  home.foot = text(holder, T.fontSmall, T.muted)
  home.foot:SetPoint("BOTTOMLEFT", PAD, 14)
  home.foot:SetText("/eah opens this window  \194\183  right-click the minimap button for settings  \194\183  set a key in Key Bindings, AddOns")
end

local function fillHome()
  if not home.frame then return end
  local now = time()
  home.layout()

  -- prices
  local lines = H.priceLines(now)
  home.prices:Set(lines[1], lines[2])

  -- the Deals (Deals.lua): one quiet line under the title when there are any
  home.head.sub:SetText(H.dealsLine() or H.HOME_SUB)

  -- income
  local d = db() or {}
  local today, week, waiting, est = H.income(d.income, d.soldPending, now)
  -- the Gold page's numbers (Gold.lua): gold on all characters, this week's income and costs
  local g1, g2
  if ns.gold and ns.gold.homeLines then g1, g2 = try(ns.gold.homeLines, now) end
  home.cards.income:Set(g1 or ("Income today %s  \194\183  last 7 days %s"):format(money(today), money(week)),
    waiting > 0 and (("%d sold, waiting in your mail%s"):format(waiting, est > 0 and (" (about " .. money(est) .. ")") or ""))
      or g2 or "Sales and other gold you take from the mail")

  -- loot: today's, and what to do with what is in the bags
  local n, worth, coins = 0, 0, 0
  if ns.purchases and ns.purchases.lootToday then n, worth, coins = ns.purchases.lootToday() end
  local advice = H.bagAdvice()
  local tip
  if advice.auction > 0 then
    tip = ("%d %s in your bags sell for more at the auction house (about %s)"):format(advice.auction,
      advice.auction == 1 and "item" or "items", money(advice.auctionWorth))
  elseif advice.junk > 0 then
    tip = ("%d grey %s to sell to a vendor (%s)"):format(advice.junk, advice.junk == 1 and "item" or "items", money(advice.junkWorth))
  else
    tip = "Each pick-up gets a card with what it is worth"
  end
  home.cards.loot:Set(("Today %d %s, about %s"):format(n, n == 1 and "item" or "items", money(worth + coins)), tip)

  -- Merchant's Favor
  local have = H.favorHave()
  local best = H.favorBest(1)
  local first = best and best[1]
  local l1 = have and ("You have %s Merchant's Favor"):format(ns.num and ns.num(have) or have) or "Waylaid Crates for Merchant's Favor"
  local l2
  if first then
    l2 = ("Best crate now: %s, %s"):format(first.name or "?", first.perFavorText or "")
  elseif rawget(_G, "EverlookCraftAPI") then
    l2 = "Ranked by gold per Favor in EverlookDB Crafting (/ecraft favor)"
  else
    l2 = "EverlookDB Crafting ranks crates by gold per Favor"
  end
  home.cards.favor:Set(l1, l2)

  -- gear upgrades (the last reading of the scan; never started from here)
  local up = ns.up
  local r = up and up.result
  local view = ns.upgradesView
  local spec = view and view.spec and try(view.spec)
  if r and r.done and not r.none and spec and r.spec == spec then
    if r.whoName then spec = { name = tostring(r.whoName) .. ", " .. spec.name } end   -- an alt's upgrades (UpgradesTab.lua)
    local bestE, bestPct
    for _, slot in pairs(r.slots or {}) do
      local e = slot.best
      local pct = e and e.cmp and e.cmp.pct
      if pct and (not bestPct or pct > bestPct) then bestE, bestPct = e, pct end
    end
    if (r.count or 0) > 0 then
      home.cards.gear:Set(("%s: %d %s on the auction house"):format(spec.name, r.count, r.count == 1 and "slot has an upgrade" or "slots have upgrades"),
        bestE and ("Best: %s, %s (%s)"):format(bestE.name or "?", up.pctText and up.pctText(bestE.cmp) or "", money(bestE.price)) or "")
    else
      home.cards.gear:Set(spec.name .. ": nothing better on the auction house right now", "From the last scan, within your max price")
    end
  else
    home.cards.gear:Set(spec and (spec.name .. ": the best upgrade per slot from the last scan") or "The best upgrade per slot from the last scan",
      "Open to read the newest scan for your spec")
  end

  -- crafting profit
  local W = ns.profitWindow
  local okC, _, rows = false, nil, nil
  if W and W.compute then okC, _, rows = pcall(W.compute) end
  if okC and type(rows) == "table" and #rows > 0 then
    local b = rows[1]
    local name = b.name or (b.out and C_Item and try(C_Item.GetItemNameByID, b.out)) or "?"
    home.cards.crafts:Set(("%d %s for more than %s materials"):format(#rows, #rows == 1 and "recipe sells" or "recipes sell", #rows == 1 and "its" or "their"),
      b.profit and ("Best: %s, %s profit each"):format(name, money(b.profit)) or "")
  else
    home.cards.crafts:Set("Recipes you know that sell for more than they cost", "Open each profession window once so the addon knows them")
  end

  -- your characters: gold on all of them (Where.lua), and the Characters page's search
  local l1g, l2g = nil, nil
  if ns.where and ns.where.goldLines then l1g, l2g = ns.where.goldLines(3) end
  home.cards.chars:Set(l1g and ("Gold: " .. l1g) or "Gold and items on every character",
    l2g or "Find any item on any of them")
end
H.fillHome = fillHome

---------------------------------------------------------------------------------------------------------------------
-- Merchant's Favor (EverlookDB Crafting has the crates and their costs; this page shows the best and opens it)

local favor = {}
local function buildFavor(holder)
  favor.head = H.head(holder, "star", "Merchant's Favor", "Waylaid Crates, ranked by gold per Favor at your auction house's prices.")
  -- EverlookDB Crafting's whole crate list lives here (it fills this frame itself)
  favor.body = CreateFrame("Frame", nil, holder)
  favor.body:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, -60)
  favor.body:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 0, 4)
  -- without a Crafting that can do that: the three best crates and a note
  favor.have = card(holder, "star", "Your Favor", nil)
  favor.have:SetPoint("TOPLEFT", PAD, -66)
  favor.have:SetPoint("RIGHT", holder, "RIGHT", -PAD, 0)
  favor.rows = {}
  for i = 1, 3 do
    local c = card(holder, "check", "", nil)
    c:SetPoint("TOPLEFT", PAD, -(66 + (CARD_H + 12) * i))
    c:SetPoint("RIGHT", holder, "RIGHT", -PAD, 0)
    favor.rows[i] = c
  end
  favor.note = text(holder, T.font - 1, T.muted)
  favor.note:SetPoint("BOTTOMLEFT", PAD, 22)
  favor.note:SetPoint("RIGHT", holder, "RIGHT", -PAD, 0)
  favor.note:SetWordWrap(true)
end

local function fillFavor()
  local have = H.favorHave()
  local haveText = have and (ns.num and ns.num(have) or tostring(have)) .. " Merchant's Favor" or nil
  local api = rawget(_G, "EverlookCraftAPI")
  local embed = api and (api.version or 0) >= 5 and api.embedFavor
  favor.head.sub:SetText((haveText and ("You have " .. haveText .. ".  ") or "")
    .. "Fill a Waylaid Crate with one bundle, seal it and hand it to your faction's Inventory Intake clerk.")
  favor.body:SetShown(embed and true or false)
  favor.have:SetShown(not embed)
  favor.note:SetShown(not embed)
  if embed then
    for _, c in ipairs(favor.rows) do c:Hide() end
    pcall(embed, favor.body)
    return
  end
  favor.have:Set(haveText or "Merchant's Favor: the game hasn't said how much you have",
    "Fill a Waylaid Crate with one bundle, seal it and hand it to your faction's Inventory Intake clerk")
  local best = H.favorBest(3)
  for i, c in ipairs(favor.rows) do
    local b = best and best[i]
    c:SetShown(b ~= nil)
    if b then
      c.title:SetText(("%d. %s"):format(i, b.name or "?"))
      c:Set(b.perFavorText or "", b.fill or "")
    end
  end
  if api then
    favor.note:SetText("Update EverlookDB Crafting to see every crate here.")
  else
    favor.note:SetText("EverlookDB Crafting ranks every Waylaid Crate by gold per Favor with these prices. Get it on CurseForge or with the EverlookDB App.")
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Level a profession: a button per profession, each opening EverlookDB Crafting's Skill-up planner on it (next to
-- this window), where you pick from and to and press Calculate. Yours first, with your skill; then the others.

-- The buttons' words: "Leatherworking", and "150 / 225" for one you have, "not yours" for one you don't.
function H.profButtons(list)
  local out = {}
  for i, p in ipairs(list or {}) do
    out[i] = { id = p.id, title = p.name or "?",
      sub = p.rank and (("yours: %s / %s"):format(p.rank, p.max or "?")) or "not yours" }
  end
  return out
end

-- Buy materials (at the auction house): what the crafting queue still needs, bought with Crafting profit's check,
-- then buy. The planner's "Queue next steps" puts the route's steps in that queue. Returns the state and how many
-- items the queue needs from the auction house: "none" (no EverlookDB Crafting with a queue), "empty" (nothing to
-- buy), "away" (the auction house is closed) or "ready".
function H.skillBuyState()
  local api = rawget(_G, "EverlookCraftAPI")
  if not (api and (api.version or 0) >= 8 and api.queueMissing) then return "none", 0 end
  local n = 0
  for _, m in ipairs(try(api.queueMissing) or {}) do
    if type(m) == "table" and not m.vendor and (tonumber(m[2]) or 0) > 0 then n = n + 1 end
  end
  if n == 0 then return "empty", 0 end
  if not (ns.ahDock and ns.ahDock.ahOpen()) then return "away", n end
  return "ready", n
end

H.SKILL_BUY = {
  empty = "Plan a route, then Queue next steps in the planner: Buy materials buys what the queue needs.",
  away = "Your crafting queue needs %d %s from the auction house. Open it to buy them.",
  ready = "Your crafting queue needs %d %s from the auction house. Buy materials checks their prices first, then buys.",
}
function H.skillBuyLine(state, n)
  local t = H.SKILL_BUY[state]
  if not t then return nil end
  return t:format(n or 0, n == 1 and "item" or "items")
end

-- Crafting profit's own flow, on its page: the check first, then its Buy materials buys.
function H.buySkillMaterials()
  if H.skillBuyState() ~= "ready" then return false end
  local W = ns.profitWindow
  if not (W and W.buyMaterials) then return false end
  H.open("crafts")
  W.buyMaterials()
  return true
end

local skill = { buttons = {} }
local SKILL_COLS, SKILL_W, SKILL_H = 3, 196, 44
local function buildSkill(holder)
  skill.head = H.head(holder, "flask", "Level a profession",
    "The cheapest way to level a profession at your auction house's prices, any profession, yours or not.")
  skill.note = text(holder, T.font, T.muted)
  skill.note:SetPoint("TOPLEFT", PAD, -66)
  skill.note:SetPoint("RIGHT", holder, "RIGHT", -PAD, 0)
  skill.note:SetWordWrap(true)
  skill.holder = holder
  -- the page's one gold button, bottom right, with what it would buy beside it
  skill.buy = EUI.Button(holder, "Buy materials", function() H.buySkillMaterials() end, 150, "accent")
  skill.buy:SetPoint("BOTTOMRIGHT", -PAD, 14)
  skill.buyNote = text(holder, T.font - 1, T.muted)
  skill.buyNote:SetPoint("RIGHT", skill.buy, "LEFT", -12, 0)
  skill.buyNote:SetPoint("LEFT", holder, "LEFT", PAD, 0)
  skill.buyNote:SetWordWrap(true)
end

local function fillSkillBuy()
  local state, n = H.skillBuyState()
  local line = H.skillBuyLine(state, n)
  skill.buy:SetShown(state ~= "none")
  if skill.buy.SetUsable then skill.buy:SetUsable(state == "ready") end
  skill.buyNote:SetText(line or "")
end

local function fillSkill()
  local api = rawget(_G, "EverlookCraftAPI")
  local list = api and (api.version or 0) >= 9 and api.professions and H.profButtons(try(api.professions)) or nil
  for _, b in ipairs(skill.buttons) do b:Hide() end
  fillSkillBuy()
  if not list then
    skill.note:SetText(api and "Update EverlookDB Crafting to plan from here."
      or "The planner is in EverlookDB Crafting. Get it on CurseForge or with the EverlookDB App.")
    return
  end
  skill.note:SetText("Pick a profession: the planner opens next to this window. Set From skill and Target skill, then press Calculate for the route, its shopping list and what it costs.")
  for i, d in ipairs(list) do
    local b = skill.buttons[i]
    if not b then
      b = card(skill.holder, nil, "", function(self)
        local a = rawget(_G, "EverlookCraftAPI")
        if self.profId and a then try(a.openPlanner, self.profId) end
      end)
      b:SetSize(SKILL_W, SKILL_H)
      b.title:ClearAllPoints(); b.title:SetPoint("TOPLEFT", 14, -7)
      b.line1:ClearAllPoints(); b.line1:SetPoint("TOPLEFT", 14, -25); b.line1:SetPoint("RIGHT", -28, 0)
      b.line2:Hide()
      skill.buttons[i] = b
    end
    local col, row = (i - 1) % SKILL_COLS, math.floor((i - 1) / SKILL_COLS)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", skill.holder, "TOPLEFT", PAD + col * (SKILL_W + 8), -108 - row * (SKILL_H + 8))
    b.profId = d.id
    b.title:SetText(d.title)
    b.line1:SetText(d.sub)
    b:Show()
  end
end

---------------------------------------------------------------------------------------------------------------------
-- The pages that are the addon's existing views

local search, gear = {}, {}

local function buildSearch(holder)
  search.head = H.head(holder, "search", "Advanced search",
    "Every item in the last full scan or the Price Feed, anywhere. Live prices and buying need the auction house.")
  search.body = body(holder, 60)
  search.note = awayNote(search.body, "Advanced search")
  -- Back to the page that sent a search here (the Raid kit's rows)
  search.back = EUI.Button(holder, "Back", function()
    local to = H.searchBack
    H.searchBack = nil
    if to then H.open(to) end
  end, 76)
  search.back:SetPoint("TOPRIGHT", -PAD, -10)
  search.back:Hide()
end
local function showSearch()
  if search.back then
    search.back:SetShown(H.searchBack ~= nil)
    search.head.sub:SetPoint("RIGHT", search.back:GetParent(), "RIGHT", H.searchBack and -110 or -PAD, 0)
  end
  if ns.openSearchIn then ns.openSearchIn(search.body, H.pendingQuery) end
  H.pendingQuery = nil
  local q = rawget(_G, "EverlookAuctionsQueryResults")
  search.note:SetShown(not (q and q:GetParent() == search.body and q:IsShown()))
end
local function hideSearch()
  H.searchBack = nil   -- the Back is for the visit a row sent you on
  if ns.closeSearchIn then ns.closeSearchIn(search.body) end
end
-- Escape on Search after a row of another page sent you here: back there.
local function escapeSearch()
  local to = H.searchBack
  if not to then return false end
  H.searchBack = nil
  H.open(to)
  return true
end

local function buildGear(holder)
  gear.head = H.head(holder, "sword", "Gear upgrades",
    "The best upgrade for your spec in every slot, from the last full scan. Buying needs the auction house.")
  gear.body = body(holder, 60)
  gear.body:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -16, 8)   -- the slot grid needs the height
  gear.note = awayNote(gear.body, "Gear upgrades")
end
local function showGear()
  if ns.upgradesView and ns.upgradesView.dock then ns.upgradesView.dock(gear.body) end
  local v = rawget(_G, "EverlookAuctionsUpgrades")
  gear.note:SetShown(not (v and v:GetParent() == gear.body and v:IsShown()))
  -- the spec question (once per character) sits over this page, not somewhere behind the window
  local ask = rawget(_G, "EverlookAuctionsUpgradesAsk")
  if ask and ask:IsShown() then
    ask:ClearAllPoints()
    ask:SetPoint("CENTER", gear.body, "CENTER", 0, 40)
    ask:SetFrameStrata("FULLSCREEN_DIALOG")
  end
end
local function hideGear() if ns.upgradesView and ns.upgradesView.undock then ns.upgradesView.undock(gear.body) end end

local function showLog(holder) if ns.purchases and ns.purchases.dock then ns.purchases.dock(holder) end end
local function hideLog() if ns.purchases and ns.purchases.undock then ns.purchases.undock() end end
local crafts = {}
local function buildCrafts(holder)
  crafts.holder = holder
  crafts.note = awayNote(holder, "Crafting profit")
  crafts.note:Hide()
end
-- The note behind the page while the auction house's Crafting tab has the view (it says where it went).
function H.away()
  local W = ns.profitWindow
  if crafts.note then crafts.note:SetShown(not (W and W.frame and W.frame:GetParent() == crafts.holder and W.frame:IsShown())) end
end
local function showCrafts(holder)
  if ns.profitWindow and ns.profitWindow.dock then ns.profitWindow.dock(holder) end
  H.away()
end
local function hideCrafts() if ns.profitWindow and ns.profitWindow.undock then ns.profitWindow.undock() end end

---------------------------------------------------------------------------------------------------------------------
-- The auction house's own pages: Buy, Sell and My auctions are Blizzard's views (AHDock.lua shows them beside the
-- menu), Quick sell is the addon's (Sell.lua). Away from the auction house each says so, calmly.

H.AWAY = "Open the auction house to use this."
H.AH_PAGES = {
  buy = { icon = "bag", title = "Buy", sub = "Blizzard's Buy, with Advanced search and the Deals on its search row." },
  sell = { icon = "share", title = "Sell", sub = "Blizzard's Sell, with your undercut filled in." },
  quicksell = { icon = "external", title = "Quick sell", sub = "Sell anything from your bags, priced just under the cheapest auction." },
  auctions = { icon = "flag", title = "My auctions", sub = "Your auctions up for sale, to cancel or post again." },
}
-- The note a page of the auction house shows: away from it, or (at it, with the window outside) where its view is.
function H.ahNote(id, atAH)
  if not atAH then return H.AWAY end
  local d = H.AH_PAGES[id]
  return ("Blizzard's %s is open in the auction house."):format(d and d.title or "view")
end

local ahp = {}
H.ahView = ahp   -- each page's parts (its note), for the tests
local function buildAH(id, holder)
  local d = H.AH_PAGES[id]
  local p = {}
  p.head = H.head(holder, d.icon, d.title, d.sub)
  p.note = text(holder, T.fontTitle, T.text, "CENTER")
  p.note:SetPoint("CENTER", 0, 30)
  p.note:SetPoint("LEFT", PAD, 0)
  p.note:SetPoint("RIGHT", -PAD, 0)
  p.line = text(holder, T.font, T.muted, "CENTER")
  p.line:SetPoint("TOP", p.note, "BOTTOM", 0, -10)
  p.line:SetPoint("LEFT", PAD, 0)
  p.line:SetPoint("RIGHT", -PAD, 0)
  p.line:SetWordWrap(true)
  -- Quick sell's own view docks in here (Sell.lua)
  p.body = CreateFrame("Frame", nil, holder)
  p.body:SetAllPoints(holder)
  ahp[id] = p
end

-- What the page shows now: nil when its view is up (at the auction house), else the note.
local function showAH(id)
  local p = ahp[id]
  if not p then return end
  local D = ns.ahDock
  local at = D and D.ahOpen() or false
  local up = false
  if at then
    if id == "quicksell" then
      up = ns.quickSell and ns.quickSell.dock and ns.quickSell.dock(p.body) or false
    elseif D then
      up = D.showBlizzard(id) and D.isDocked()
    end
  end
  local away = not up
  for _, w in ipairs({ p.head.icon, p.head.title, p.head.sub, p.note, p.line }) do w:SetShown(away) end
  if away then
    p.note:SetText(H.ahNote(id, at))
    p.line:SetText(at and "" or H.AH_PAGES[id].sub)
  end
end

local function hideAH(id)
  if id == "quicksell" then
    local p = ahp[id]
    if ns.quickSell and ns.quickSell.undock and p then ns.quickSell.undock(p.body) end
  elseif ns.ahDock then
    ns.ahDock.blizzardOff()
  end
end

-- Shopping lists and Quest items: their views, in the page (the same views at the auction house and away from it).
local function viewPage(mod)
  return function(holder)
    local M = ns[mod]
    if M and M.dock then M.dock(holder) end
  end, function(holder)
    local M = ns[mod]
    if M and M.undock then M.undock(holder) end
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Adding the pages to the window (Options.lua made it on ADDON_LOADED, before this file's turn)

function H.addPages(a)
  if not a or H.ready or not EUI then return end
  T = a.T
  local function page(id, build, show, hide, opts)
    local p
    for _, d in ipairs(H.PAGES) do if d.id == id then p = d end end
    local o = { group = "main", panel = true, icon = p.icon, show = show, hide = hide }
    for k, v in pairs(opts or {}) do o[k] = v end
    a:Section(id, p.title, build, o)
  end
  page("home", buildHome, function() fillHome() end)
  for _, id in ipairs({ "buy", "sell", "quicksell", "auctions" }) do
    page(id, function(holder) buildAH(id, holder) end, function() showAH(id) end, function() hideAH(id) end)
  end
  page("search", buildSearch, showSearch, hideSearch, { escape = escapeSearch })
  -- Deals (Deals.lua): bargains in the newest scan, with Shard flips (Flips.lua) as one of its filters
  local d0 = db()
  if d0 and d0.hubPage == "flips" then d0.dealFilter = "flips" end   -- Shard flips used last: Deals on its filter
  if ns.deals and ns.deals.page then ns.deals.page(a, EUI) end
  page("log", function() end, showLog, hideLog)
  -- Gold (Gold.lua): gold per day on all characters, income and costs per week, best sellers, flips
  if ns.gold and ns.gold.page then ns.gold.page(a, EUI) end
  -- High interest (Interest.lua, InterestPage.lua): items you follow closely, charted by the hour to the year
  if ns.interest and ns.interest.page then ns.interest.page(a, EUI) end
  -- Shopping lists (Shopping.lua): its lists view, the same at the auction house and away from it
  local shopShow, shopHide = viewPage("shopping")
  page("shopping", function() end, shopShow, shopHide, { escape = function() return ns.shopping and ns.shopping.escape and ns.shopping.escape() end })
  page("crafts", buildCrafts, showCrafts, hideCrafts)
  page("gear", buildGear, showGear, hideGear)
  -- Raid kit (RaidKit.lua): a raid night's consumables and their cost
  local RK = ns.raidKit
  if RK then page("raidkit", RK.build, RK.show, RK.hide, { escape = function() return RK.escape() end }) end
  -- Cheap consumables (Leveling.lua): the cheap leveling consumables for a class and level
  local LV = ns.leveling
  if LV then page("leveling", LV.build, LV.show, LV.hide, { escape = function() return LV.escape() end }) end
  page("favor", buildFavor, function() fillFavor() end)
  page("skillup", buildSkill, function() fillSkill() end)
  -- Quest items (Quests.lua): what the quests in your log need from the auction house
  local questShow, questHide = viewPage("quests")
  page("quests", function() end, questShow, questHide)
  -- Disenchanting (DisenchantLog.lua): a page of cards like the settings pages, listed with the addon's own pages
  if ns.deLog and ns.deLog.page then ns.deLog.page(a, EUI) end
  -- Characters (Where.lua): what your characters have, and their gold
  if ns.where and ns.where.page then ns.where.page(a, EUI) end
  -- the menu's groups and order (H.MENU), the same here and inside the auction house
  H.arrange(a)
  -- open on the page used last (never Gear upgrades by itself)
  local d = db()
  local known = {}
  for id in pairs(a.sections) do known[id] = true end
  a.current = H.startPage(d and d.hubPage, known)
  local open = a.Open
  function a:Open(id)
    if not id then id = H.startPage(self.current, self.sections) end
    return open(self, id)
  end
  H.ready = true
end

-- Remembers the page (spec.onPage, Options.lua): inside the auction house as the page it opens on next time
-- (AHDock.lua), else as the window's page.
function H.onPage(_, id)
  if ns.ahDock and ns.ahDock.onPage(id) then return end
  local d = db()
  if d and not (ns.ahDock and ns.ahDock.AH_ONLY[id]) then d.hubPage = id end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:SetScript("OnEvent", function(_, _, name)
  if name ~= ADDON then return end
  ev:UnregisterEvent("ADDON_LOADED")
  if ns.app then H.addPages(ns.app) else C_Timer.After(0, function() H.addPages(ns.app) end) end
end)

---------------------------------------------------------------------------------------------------------------------
-- Its page in the EverlookDB window (/edb): how old the prices are, the main pages one click away, Search prices

-- The status line: this auction house's prices and their age (the Price Feed's when there is no scan of your own).
function H.homeStatus(now)
  local lines = H.priceLines(now)
  if lines[1] and lines[1]:find("no scan of your own", 1, true) and lines[2] and lines[2]:find("other players' scan", 1, true) then
    return lines[2]
  end
  return lines[1]
end

-- The nav badge: the prices' age, only once they are a day old ("2d"), else nil.
function H.homeBadge(now)
  local age = H.newestPrices(now)
  if not age or age < 86400 then return nil end
  return math.floor(age / 86400) .. "d"
end

local function has(id)
  return function()
    local a = app()
    return not (a and a.sections and H.ready) or a.sections[id] ~= nil
  end
end

function H.homePage()
  return {
    addon = ADDON,
    status = function() return H.homeStatus() end,
    badge = function() return H.homeBadge() end,
    rows = {
      { label = "Search", icon = "search", desc = "Every price in the last scan, anywhere, with filters and your saved searches.",
        page = true, onClick = function() H.searchPrices("") end },
      { label = "Gold and income", icon = "bars", desc = "Gold on all your characters, income and costs per week.",
        onClick = function()
          if ns.gold and H.open("gold") then return end
          if ns.purchases then ns.purchases.mode = "income" end
          H.open("log")
        end },
      { label = "Looted today", icon = "bag", desc = "What you picked up today and what it is worth.",
        value = function()
          local n = ns.purchases and ns.purchases.lootToday and ns.purchases.lootToday() or 0
          return n > 0 and (n == 1 and "1 item" or (n .. " items")) or nil
        end,
        onClick = function() if ns.purchases then ns.purchases.mode = "looted" end; H.open("log") end },
      { label = "Gear upgrades", icon = "sword", desc = "The best upgrade per slot in the last scan.", onClick = function() H.open("gear") end },
      { label = "Crafting profit", icon = "hammer", desc = "Recipes you know that sell for more than they cost.", onClick = function() H.open("crafts") end },
      { label = "Deals", icon = "coins", desc = "Bargains in the newest scan: under the usual price, below vendor, disenchant flips.", shown = has("deals"),
        value = function()
          local D = ns.deals
          local n = D and D.list and (D.mainCount and D.mainCount() or #D.list) or 0
          return n > 0 and D.countText and D.countText(n) or nil
        end,
        onClick = function() H.open("deals") end },
      { label = "Shopping lists", icon = "list", desc = "Your lists, ready to buy at the auction house.", shown = has("shopping"),
        onClick = function() H.open("shopping") end },
      { label = "Cheap consumables", icon = "flask", desc = "The cheap consumables worth using while leveling, for a class and level.", shown = has("leveling"),
        onClick = function() if ns.leveling then ns.leveling.open() else H.open("leveling") end end },
      { label = "Raid kit", icon = "shield", desc = "Consumables for a raid night: what to buy and what it costs.", shown = has("raidkit"),
        onClick = function() if ns.raidKit then ns.raidKit.open() else H.open("raidkit") end end },
    },
    open = function() H.open() end,
    settings = function() H.open("general") end,
  }
end

if EUI and EUI.RegisterHomePage then EUI.RegisterHomePage(H.homePage()) end
