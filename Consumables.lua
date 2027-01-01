-- EverlookDB Auctions: Consumables. Flasks, elixirs, food, scrolls, weapon stones and potions for you or one of your
-- alts, bought in one go at the auction house.
--   Who      a character of the account (UpgradesChars.lua) fills class, spec and level; each can be picked by hand.
--   Tier     Value (cheap essentials), Normal (a regular raid night) or Sweat (everything).
--   Picks    ConsumablesData.lua, made from everlookdb.com's Consumables planner (its stacking rules and stat weights):
--            the always-on buffs and the per-fight items for the class, spec, tier and the level band at or below the
--            level (every 5 levels). This file has no rules of its own about what to pick.
--   Amounts  enough for a few hours (2 by default, the box above the list): a buff that lasts 30 minutes, 4; a
--            per-fight item, FIGHTS_PER_HOUR an hour. Each amount can be changed. Items only a quest gives (jujus,
--            Zanza, the Blasted Lands goods) are listed but never bought: they are not on the auction house.
--   Prices   this addon's own: the last scan's lowest price, else the usual price (BuyList.lua).
--   Buy all  saves the rows as the shopping list "Consumables: <name>" and starts Buy this list on it (BuyList.lua):
--            one item at a time, and nothing is bought without your click on Buy.
-- A panel on the Shopping tab (its Consumables button), and /eah consumables at the auction house.

local _, ns = ...
local UI, T = ns.UI, ns.T
local money, num = ns.money, ns.num

local C = {}
ns.consumables = C

local TIERS = { "value", "normal", "sweat" }
local TIER_NAME = { value = "Value", normal = "Normal", sweat = "Sweat" }
local TIER_NOTE = {
  value = "Cheap essentials: food, scrolls and the elixirs that give the most for the gold.",
  normal = "A normal raid night: good elixirs, food, scrolls and a stone or oil. No flask, nothing to farm.",
  sweat = "Everything: flask, Zanza, jujus, Blasted Lands buffs and the strongest elixirs and potions.",
}
local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
local HOURS = 2              -- default: one raid night
local FIGHTS_PER_HOUR = 3    -- per-fight items (a potion or rune each pull that needs one)
local ROW = 24

local function data() return ns.CONSUMABLES or { levels = {}, items = {}, picks = {} } end
local function plain(text) return (tostring(text or ""):gsub("|", "||")) end

---------------------------------------------------------------------------------------------------------------------
-- The logic (no frames; tests/run.py uses these directly)

-- The level band for a level: the highest one at or below it (the lowest when it is below them all).
function C.band(level)
  local levels = data().levels
  local best = levels[1]
  for _, l in ipairs(levels) do
    if l <= (tonumber(level) or 60) then best = l end
  end
  return best
end

-- The specs the picks have for a class, in the order Upgrades lists them (its names), else by key.
function C.specs(class)
  local have = data().picks[class] or {}
  local out = {}
  local U = ns.up
  for _, s in ipairs(U and U.specs and U.specs(class) or {}) do
    if have[s.key] then out[#out + 1] = { key = s.key, name = s.name } end
  end
  if #out == 0 then
    for key in pairs(have) do out[#out + 1] = { key = key, name = key:sub(1, 1):upper() .. key:sub(2) } end
    table.sort(out, function(a, b) return a.key < b.key end)
  end
  return out
end

-- The picks: { buffs = { ids }, fight = { ids } } (empty lists when there are none).
-- The class IDs of the class tokens (an item's class limit has one bit per class ID - 1).
C.CLASS_ID = { WARRIOR = 1, PALADIN = 2, HUNTER = 3, ROGUE = 4, PRIEST = 5, SHAMAN = 7, MAGE = 8, WARLOCK = 9, DRUID = 11 }

-- Whether a class may use an item: the catalog's class limit (RaidKitData.lua's c), none = everyone. Scroll of Rat
-- Familiar is for mages only.
function C.usable(id, class)
  local kit = ns.RAIDKIT_DATA and ns.RAIDKIT_DATA.items
  local mask = kit and kit[id] and kit[id].c
  local cid = C.CLASS_ID[class or ""]
  if not mask or not cid then return true end
  return math.floor(mask / 2 ^ (cid - 1)) % 2 == 1
end

local function forClass(ids, class)
  local out = {}
  for _, id in ipairs(ids or {}) do
    if C.usable(id, class) then out[#out + 1] = id end
  end
  return out
end

function C.picks(class, spec, level, tier)
  local e = ((data().picks[class] or {})[spec] or {})[C.band(level)]
  if not e then return { buffs = {}, fight = {} } end
  return { buffs = forClass(e[tier], class), fight = forClass(e[tier .. "_fight"], class) }
end

-- How many of an item for `hours` of play: a buff, enough to keep it up (rounded up); a per-fight item,
-- FIGHTS_PER_HOUR an hour.
function C.amount(id, hours)
  hours = math.max(0, tonumber(hours) or HOURS)
  local it = data().items[id]
  local dur = it and it[1] or 0
  if dur <= 0 then return math.ceil(FIGHTS_PER_HOUR * hours) end
  return math.max(1, math.ceil(hours * 3600 / dur))
end

-- Whether only a quest hands it out (not on the auction house).
function C.questOnly(id)
  local it = data().items[id]
  return it and it[2]:find("q", 1, true) ~= nil or false
end

-- The rows to show: a heading, then { id, n, fight, quest } per item. amounts: changed amounts by item ID.
function C.rows(class, spec, level, tier, hours, amounts)
  local p = C.picks(class, spec, level, tier)
  local out = {}
  local function add(ids, fight, head)
    if #ids == 0 then return end
    out[#out + 1] = { head = head }
    for _, id in ipairs(ids) do
      local n = amounts and amounts[id] or C.amount(id, hours)
      out[#out + 1] = { id = id, n = n, fight = fight, quest = C.questOnly(id) }
    end
  end
  add(p.buffs, false, "Always on")
  add(p.fight, true, "Per fight")
  return out
end

-- The price of one: the last scan's lowest, else the usual price. nil when unknown.
function C.price(id)
  local it = ns.itemFor and ns.itemFor(id)
  if it and it[1] and it[1] > 0 then return it[1] end
  return ns.buyList and ns.buyList.usual and ns.buyList.usual(id) or nil
end

-- What the rows cost: total copper of the priced ones, and how many have no price (quest-only ones left out).
function C.total(rows, priceOf)
  priceOf = priceOf or C.price
  local total, unpriced = 0, 0
  for _, r in ipairs(rows) do
    if r.id and not r.quest and r.n > 0 then
      local p = priceOf(r.id)
      if p then total = total + p * r.n else unpriced = unpriced + 1 end
    end
  end
  return total, unpriced
end

-- The rows as a shopping list (ListImport.lua's shape): { name, queries, want, items }. nameOf(id) gives an item's
-- name (nil while the game hasn't sent it: that item is left out and counted in the second result).
function C.toList(rows, name, nameOf)
  local l = { name = name, queries = {}, want = {}, items = {} }
  local missing = 0
  for _, r in ipairs(rows) do
    if r.id and not r.quest and r.n > 0 then
      local n = nameOf(r.id)
      if n then
        local q = ('name is "%s"'):format((n:gsub('"', "")))
        if not l.want[q] then l.queries[#l.queries + 1] = q end
        l.want[q] = (l.want[q] or 0) + r.n
        l.items[q] = r.id
      else
        missing = missing + 1
      end
    end
  end
  return l, missing
end

-- Puts list l into the saved lists in place of one with the same name (what it bought is forgotten). Returns it.
function C.save(lists, l, info)
  local O = ns.listOrigin
  for i, x in ipairs(lists) do
    if x.name == l.name then
      if O then O.replaced(x, l, info) end
      lists[i] = l
      return l, i
    end
  end
  if O then O.made(l, info) end
  lists[#lists + 1] = l
  return l, #lists
end

---------------------------------------------------------------------------------------------------------------------
-- Who it is for

local P = { tier = "normal" }   -- the panel's picks: who (character key or nil), class, spec, level, tier, amounts
C.state = P

local function settings()
  local d = ns.db and ns.db()
  if not d then return {} end
  d.consumables = d.consumables or {}
  return d.consumables
end

local function chars() return ns.upChars and ns.upChars.list() or {} end

-- Fills class, spec and level from a character (nil: you).
function C.pickChar(key)
  local me
  for _, c in ipairs(chars()) do
    if (key and c.key == key) or (not key and c.me) then me = c end
  end
  P.who = me and not me.me and me.key or nil
  if me then
    P.class, P.level = me.class, me.level or 60
    local shown = ns.upChars.shown and ns.upChars.shown(me.key)
    P.spec = type(shown) == "string" and shown or nil
  else
    P.class = select(2, UnitClass("player"))
    P.level = UnitLevel("player") or 60
  end
  if not P.class then P.class = "WARRIOR" end
  local specs = C.specs(P.class)
  local ok = false
  for _, s in ipairs(specs) do if s.key == P.spec then ok = true end end
  if not ok then P.spec = specs[1] and specs[1].key end
  P.amounts = {}
end

local function whoName()
  for _, c in ipairs(chars()) do
    if (P.who and c.key == P.who) or (not P.who and c.me) then return c.name end
  end
  return UnitName and UnitName("player") or "you"
end

---------------------------------------------------------------------------------------------------------------------
-- The panel

local EUI = LibStub and LibStub("EverlookUI-1", true)
local F

local function className(class)
  local n = LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class] or (class:sub(1, 1) .. class:sub(2):lower())
  return ns.upChars and ns.upChars.colored and ns.upChars.colored(n, class) or n
end

local function specName(key)
  for _, s in ipairs(C.specs(P.class)) do if s.key == key then return s.name end end
  return key or "?"
end

local function popup(owner, items, cur, onPick, width)
  UI.popup(owner, items, cur, onPick, { width = width or 200 })   -- Escape closes the list, not the auction house
end

local function buildRow(L)
  local b = UI.row(L, ROW)
  b.icon = UI.icon(b, 18)
  b.icon:SetPoint("LEFT", 8, 0)
  b.cost = UI.text(b, "body")
  b.cost:SetPoint("RIGHT", -10, 0)
  b.cost:SetWidth(90)
  b.cost:SetJustifyH("RIGHT")
  b.n = UI.input(b, 44, 18, { numeric = true, right = true, max = 3 })
  b.n:SetPoint("RIGHT", b.cost, "LEFT", -12, 0)
  b.each = UI.text(b, "mute")
  b.each:SetPoint("RIGHT", b.n, "LEFT", -12, 0)
  b.each:SetWidth(80)
  b.each:SetJustifyH("RIGHT")
  b.name = UI.text(b, "body")
  b.name:SetPoint("LEFT", b.icon, "RIGHT", 8, 0)
  b.name:SetPoint("RIGHT", b.each, "LEFT", -8, 0)
  b.head = UI.label(b, "")
  b.head:SetPoint("LEFT", 10, 0)
  local function save(self)
    local r = b.item
    if not (r and r.id) then return end
    local v = tonumber(self:GetText())
    if v then P.amounts[r.id] = math.max(0, math.floor(v)) end
    C.render()
  end
  b.n:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  b.n:HookScript("OnEditFocusLost", save)
  b:SetScript("OnEnter", function(self)
    if not (self.item and self.item.id) then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    pcall(GameTooltip.SetItemByID, GameTooltip, self.item.id)
    if self.item.quest then GameTooltip:AddLine("Not on the auction house: a repeatable quest gives it. Buy all leaves it out.", 1, 0.82, 0, true) end
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

local function fillRow(b, r)
  local isHead = r.head ~= nil
  b.head:SetShown(isHead)
  for _, w in ipairs({ b.icon, b.name, b.each, b.n, b.cost }) do w:SetShown(not isHead) end
  if isHead then
    b.head:SetText(UI.hex(T.places and T.places.shopping or T.accent) .. r.head:upper() .. "|r" ..
      (r.head == "Per fight" and "   one of each at a time: they share a cooldown" or ""))
    return
  end
  local info = ns.itemInfo and ns.itemInfo(r.id)
  local name = info and info[1] or (ns.listImport and ns.listImport.nameOf(r.id)) or ("item " .. r.id)
  local q = info and info[2] or 1
  local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  b.name:SetText((c and c.hex or "") .. plain(name) .. (c and "|r" or ""))
  b.icon:EdbSet(info and info[8] or (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(r.id)) or 134400, q)
  if not b.n:HasFocus() then b.n:SetText(tostring(r.n)) end
  if r.quest then
    b.each:SetText("quest")
    b.cost:SetText(UI.hex(T.mute) .. "not on the AH|r")
    b.n:SetAlpha(0.4)
    return
  end
  b.n:SetAlpha(1)
  local p = C.price(r.id)
  b.each:SetText(p and money(p) or "no price")
  b.cost:SetText(p and money(p * r.n) or "")
end

local function make(parent)
  if F then return F end
  local PLACE = T.places and T.places.shopping or T.accent
  local f = UI.panel(CreateFrame("Frame", nil, parent), { T.raised[1], T.raised[2], T.raised[3], 1 }, T.edgeHi)
  f:SetPoint("TOPLEFT", 8, -8)
  f:SetPoint("BOTTOMRIGHT", -8, 8)
  f:SetFrameLevel(parent:GetFrameLevel() + 30)
  f:EnableMouse(true)
  f:Hide()
  F = f

  local title = UI.text(f, "title")
  title:SetTextColor(unpack(PLACE))
  title:SetPoint("TOPLEFT", 12, -12)
  title:SetText("Consumables")
  local sub = UI.text(f, "dim")
  sub:SetPoint("LEFT", title, "RIGHT", 10, 0)
  sub:SetText("for you or an alt, all of which work together")

  local theme = EUI and EUI.MakeTheme and EUI.MakeTheme(T.accent or { 1, 0.82, 0 })
  local function drop(w)
    if EUI and EUI.DropButton and theme then
      local b, t = EUI.DropButton(f, theme, w)
      b:SetHeight(22)
      b.edbText = t
      return b
    end
    local b = UI.button(f, "", w, 22, "small")
    b.edbText = b
    return b
  end
  local function setText(b, text)
    if b.edbText.SetText then b.edbText:SetText(text) end
  end
  f.setText = setText

  local wl = UI.label(f, "FOR")
  wl:SetPoint("TOPLEFT", 12, -42)
  f.char = drop(150)
  f.char:SetPoint("TOPLEFT", 12, -56)
  f.char:SetScript("OnClick", function(self)
    local items = {}
    for _, c in ipairs(chars()) do
      local t = (ns.upChars.colored and ns.upChars.colored(c.name, c.class) or c.name) .. " |cff8d94a3" .. tostring(c.level or "?") .. (c.me and " (you)" or "") .. "|r"
      items[#items + 1] = { value = c.me and "" or c.key, text = t }
    end
    items[#items + 1] = { title = true, text = "|cff8d94a3Log in once on an alt to add it|r" }
    popup(self, items, P.who or "", function(v) C.pickChar(v ~= "" and v or nil); C.render() end, 220)
  end)
  UI.tip(f.char, "Character", "Fills in class, spec and level from you or one of your alts. Change any of them by hand.")

  local cl = UI.label(f, "CLASS")
  cl:SetPoint("TOPLEFT", f.char, "TOPRIGHT", 10, 14)
  f.class = drop(110)
  f.class:SetPoint("LEFT", f.char, "RIGHT", 10, 0)
  f.class:SetScript("OnClick", function(self)
    local items = {}
    for _, c in ipairs(CLASSES) do items[#items + 1] = { value = c, text = className(c) } end
    popup(self, items, P.class, function(v)
      P.class = v
      local s = C.specs(v)
      P.spec = s[1] and s[1].key
      P.amounts = {}
      C.render()
    end, 160)
  end)

  local sl = UI.label(f, "SPEC")
  sl:SetPoint("TOPLEFT", f.class, "TOPRIGHT", 10, 14)
  f.spec = drop(130)
  f.spec:SetPoint("LEFT", f.class, "RIGHT", 10, 0)
  f.spec:SetScript("OnClick", function(self)
    local items = {}
    for _, s in ipairs(C.specs(P.class)) do items[#items + 1] = { value = s.key, text = s.name } end
    popup(self, items, P.spec, function(v) P.spec = v; P.amounts = {}; C.render() end, 170)
  end)

  local ll = UI.label(f, "LEVEL")
  ll:SetPoint("TOPLEFT", f.spec, "TOPRIGHT", 10, 14)
  f.level = UI.input(f, 40, 22, { numeric = true, right = true, max = 2 })
  f.level:SetPoint("LEFT", f.spec, "RIGHT", 10, 0)
  local function setLevel(self)
    local v = tonumber(self:GetText())
    if v then P.level = math.max(1, math.min(60, math.floor(v))); P.amounts = {} end
    C.render()
  end
  f.level:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  f.level:HookScript("OnEditFocusLost", setLevel)

  local tl = UI.label(f, "TIER")
  tl:SetPoint("TOPLEFT", f.level, "TOPRIGHT", 12, 14)
  f.tiers = {}
  local prev
  for _, t in ipairs(TIERS) do
    local b = UI.button(f, TIER_NAME[t], 64, 22, "small")
    if prev then b:SetPoint("LEFT", prev, "RIGHT", 2, 0) else b:SetPoint("LEFT", f.level, "RIGHT", 12, 0) end
    b:SetScript("OnClick", function()
      P.tier = t
      settings().tier = t
      P.amounts = {}
      C.render()
    end)
    UI.tip(b, TIER_NAME[t], TIER_NOTE[t])
    f.tiers[t] = b
    prev = b
  end

  f.note = UI.text(f, "dim")
  f.note:SetPoint("TOPLEFT", 12, -86)
  f.note:SetPoint("RIGHT", f, "RIGHT", -190, 0)
  f.note:SetJustifyH("LEFT")
  f.note:SetWordWrap(false)
  local hl = UI.text(f, "dim")
  hl:SetText("hours")
  hl:SetPoint("TOPRIGHT", -12, -86)
  f.hours = UI.input(f, 34, 20, { numeric = true, right = true, max = 2 })
  f.hours:SetPoint("RIGHT", hl, "LEFT", -6, 0)
  local el = UI.text(f, "dim")
  el:SetText("Enough for")
  el:SetPoint("RIGHT", f.hours, "LEFT", -6, 0)
  local function setHours(self)
    local v = tonumber(self:GetText())
    if v and v >= 1 then settings().hours = math.min(24, math.floor(v)); P.amounts = {} end
    C.render()
  end
  f.hours:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  f.hours:HookScript("OnEditFocusLost", setHours)
  UI.tip(f.hours, "How long it should last", "Amounts are enough for this many hours of play: a 30-minute elixir 4 times for 2 hours; potions and runes " .. FIGHTS_PER_HOUR .. " an hour. Change any amount in its row.")

  local bd = UI.headerBand(f, 20)
  bd:SetPoint("TOPLEFT", 1, -110)
  bd:SetPoint("TOPRIGHT", -1, -110)
  local h1 = UI.label(bd, "ITEM")
  h1:SetPoint("LEFT", 34, 0)
  local h4 = UI.label(bd, "COST")
  h4:SetPoint("RIGHT", -(UI.BAR_W + 10), 0)
  local h3 = UI.label(bd, "HOW MANY")
  h3:SetPoint("RIGHT", -(UI.BAR_W + 112), 0)
  local h2 = UI.label(bd, "EACH")
  h2:SetPoint("RIGHT", -(UI.BAR_W + 170), 0)

  f.list = UI.list(f, ROW, buildRow, fillRow)
  f.list:SetPoint("TOPLEFT", 1, -131)
  f.list:SetPoint("BOTTOMRIGHT", -3, 44)

  local close = UI.button(f, "Close", 64, 24)
  close:SetPoint("BOTTOMRIGHT", -10, 10)
  close:SetScript("OnClick", function() C.close() end)
  f.buy = UI.button(f, "Buy all", 110, 24, "primary")
  f.buy:SetPoint("RIGHT", close, "LEFT", -8, 0)
  f.buy:SetScript("OnClick", function() C.buyAll() end)
  UI.tip(f.buy, "Buy all, item by item", "Saves these as a shopping list and goes through it one item at a time: the cheapest way to get each, and one click on Buy to buy it. Nothing is bought without that click.")
  f.total = UI.text(f, "body")
  f.total:SetPoint("BOTTOMLEFT", 12, 16)
  f.total:SetPoint("RIGHT", f.buy, "LEFT", -12, 0)
  f.total:SetJustifyH("LEFT")
  return f
end

C.make = make

function C.render()
  local f = F
  if not (f and f:IsShown()) then return end
  local s = settings()
  local hours = s.hours or HOURS
  f.setText(f.char, (ns.upChars and ns.upChars.colored and P.class and ns.upChars.colored(whoName(), P.class)) or whoName())
  f.setText(f.class, className(P.class))
  f.setText(f.spec, specName(P.spec))
  if not f.level:HasFocus() then f.level:SetText(tostring(P.level)) end
  if not f.hours:HasFocus() then f.hours:SetText(tostring(hours)) end
  for t, b in pairs(f.tiers) do b:EdbActive(t == P.tier) end
  f.note:SetText(TIER_NOTE[P.tier])
  local rows = C.rows(P.class, P.spec, P.level, P.tier, hours, P.amounts)
  P.rows = rows
  f.list.empty:SetText(next(data().picks) and "Nothing to pick for this level." or "No consumables data. Update the addon.")
  f.list:SetItems(rows)
  local total, unpriced = C.total(rows)
  local text = total > 0 and ("About |cffffffff%s|r for %s %s"):format(money(total), num(hours), hours == 1 and "hour" or "hours") or "No prices yet: open the auction house a moment to scan."
  if unpriced > 0 then text = text .. ("  |cff8d94a3(+%d without a price)|r"):format(unpriced) end
  f.total:SetText(text)
  local any = false
  for _, r in ipairs(rows) do if r.id and not r.quest and r.n > 0 then any = true end end
  f.buy:SetEnabled(any)
end

-- Buy all: the rows as the list "Consumables: <name>", then Buy this list on it.
function C.buyAll()
  local d = ns.db and ns.db()
  if not (d and ns.buyList) then return end
  local nameOf = ns.listImport and ns.listImport.nameOf or function() return nil end
  local l, missing = C.toList(P.rows or {}, "Consumables: " .. whoName(), nameOf)
  if missing > 0 and not C.retried then
    -- the game is still sending some item names: once more in a moment
    C.retried = true
    C_Timer.After(1, function() C.buyAll() end)
    return
  end
  C.retried = nil
  if #l.queries == 0 then return end
  d.lists = d.lists or {}
  local _, i = C.save(d.lists, l, { source = "EverlookDB Auctions \194\183 Consumables",
    why = "Flasks, elixirs, food and potions for " .. whoName() })
  d.listSel = i
  if ns.shoppingRefresh then ns.shoppingRefresh() end
  C.close()
  ns.buyList.begin(l)
end

-- Opens the panel over the Shopping tab's right side (parent), for you unless someone was picked before.
function C.open(parent)
  local f = make(parent)
  if not f then return end
  if not P.class then
    C.pickChar(nil)
    P.tier = settings().tier or "normal"
  end
  f:Show()
  C.render()
end

function C.close()
  if F then F:Hide() end
end

function C.shown() return F and F:IsShown() or false end
function C.frame() return F end

local prevSlash, prevHelp = ns.slash, ns.help
function ns.slash(msg)
  if msg == "consumables" or msg == "cons" then
    if not (_G.AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
      ns.say("open the auction house first: Consumables is on the Shopping tab.")
      return true
    end
    if ns.openShopping then ns.openShopping() end
    if ns.shoppingConsumables then ns.shoppingConsumables() end
    return true
  end
  return prevSlash and prevSlash(msg) or false
end
function ns.help()
  if prevHelp then prevHelp() end
  print("  /eah consumables  flasks, elixirs, food and potions for you or an alt, bought in one go (auction house)")
end
