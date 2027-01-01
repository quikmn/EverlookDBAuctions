-- EverlookDB Auctions: Cheap consumables. A page of the main window (Hub.lua): the cheap consumables and enchants worth
-- using while leveling, for a class, spec and level, with what they cost at your auction house.
--   Inputs   class, spec and level (you to start with; Me puts you back). Saved, so the page opens on your last pick.
--   Picks    the Consumables planner's Value tier (ConsumablesData.lua through Consumables.lua) for the level band at
--            or below the level (every 5 levels): the always-on buffs, then the per-fight items. This file has no
--            rules of its own about what to pick.
--   Enchants one per slot (see "Enchants" below): an enchanter's recipe or an armor kit you use yourself.
--   Amounts  enough for HOURS of play (Consumables.lua's C.amount): a 30-minute buff twice, a per-fight item 3 times.
--   Prices   the last scan's lowest, else the usual price (C.price). Quest-only items are listed but never bought.
--   Buy      at the auction house: the rows as the shopping list "Cheap consumables: <class> <level>", bought with Buy
--            this list, one item at a time (nothing is bought without your click on its Buy).
-- A row's click searches the item in Search (Back comes here).
local ADDON, ns = ...
local EUI = LibStub and LibStub("EverlookUI-1", true)

local LV = {}
ns.leveling = LV

LV.HOURS = 1
local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
local TIER = "value"

local function C() return ns.consumables end
local function db() return ns.db and ns.db() end

---------------------------------------------------------------------------------------------------------------------
-- The logic (no frames: tests/run.py uses these directly)

-- The page's inputs: saved ones, else you. { class, spec, level }
function LV.settings()
  local d = db()
  if not d then return {} end
  d.leveling = d.leveling or {}
  return d.leveling
end

function LV.specs(class)
  local c = C()
  return c and c.specs and c.specs(class) or {}
end

-- Your class, spec (the one Gear upgrades shows for you, else the class's first) and level.
function LV.mine()
  local class = UnitClass and select(2, UnitClass("player")) or "WARRIOR"
  local spec
  if ns.raidKit and ns.raidKit.mine then
    local okM, c, s = pcall(ns.raidKit.mine)
    if okM and c == class then spec = s end
  end
  local level = UnitLevel and UnitLevel("player") or 60
  return class, LV.fixSpec(class, spec), level
end

-- spec when the class has it, else the class's first.
function LV.fixSpec(class, spec)
  local specs = LV.specs(class)
  for _, s in ipairs(specs) do if s.key == spec then return spec end end
  return specs[1] and specs[1].key
end

function LV.clampLevel(v)
  v = tonumber(v)
  if not v then return nil end
  return math.max(1, math.min(60, math.floor(v)))
end

-- The inputs in use: the saved ones, filled from you where missing.
function LV.inputs()
  local s = LV.settings()
  if not (s.class and s.level) then
    local class, spec, level = LV.mine()
    s.class, s.spec, s.level = s.class or class, s.spec or spec, s.level or level
  end
  s.spec = LV.fixSpec(s.class, s.spec)
  return s
end

-- The rows: headings, then { id, n, fight, quest } per item (Consumables.lua's C.rows, Value tier).
function LV.rows(class, spec, level, hours)
  local c = C()
  if not (c and c.rows and spec) then return {} end
  return c.rows(class, spec, level, TIER, hours or LV.HOURS)
end

function LV.price(id)
  local c = C()
  return c and c.price and c.price(id) or nil
end

-- What to buy: { { id, n } } for the rows the auction house has (quest-only ones left out): an enchant's kit, or its
-- reagents. The same item twice is added up.
function LV.buyItems(rows)
  local out, at = {}, {}
  local function add(id, n)
    if at[id] then out[at[id]][2] = out[at[id]][2] + n
    else out[#out + 1] = { id, n }; at[id] = #out end
  end
  for _, r in ipairs(rows or {}) do
    if r.ench then
      local e = r.ench.e
      if e.item then add(e.item, 1) else for _, m in ipairs(e.mats or {}) do add(m[1], m[2]) end end
    elseif r.id and not r.quest and (r.n or 0) > 0 then
      add(r.id, r.n)
    end
  end
  return out
end

-- The rows' cost: total copper of the priced ones and how many have no price (enchants as their kit or reagents).
function LV.total(rows, priceOf)
  local total, unpriced = 0, 0
  for _, r in ipairs(rows or {}) do
    if r.ench then
      local c = LV.enchantCost(r.ench.e, priceOf)
      if c then total = total + c else unpriced = unpriced + 1 end
    elseif r.id and not r.quest and (r.n or 0) > 0 then
      local p = priceOf(r.id)
      if p then total = total + p * r.n else unpriced = unpriced + 1 end
    end
  end
  return total, unpriced
end

---------------------------------------------------------------------------------------------------------------------
-- Enchants: one per slot, the one worth most to the spec that a leveling character can get cheaply.
--   Candidates  LevelingEnchantsData.lua (tools/enchants_lua.py on the site): Enchanting recipes a trainer teaches (an
--               enchanter puts them on; you bring the reagents) and items you use yourself (armor kits, scopes).
--   Level       a recipe counts when its skill is at most SKILL_PER_LEVEL x your level (an enchanter about your level
--               can make it); an item when you meet its required level.
--   Cheap       its reagents or the item cost at most ENCHANT_CAP x level² copper at your auction house (40s at 20,
--               1g60 at 40, 3g60 at 60); one without a price yet still counts.
--   Worth       the spec's leveling (solo) weights for the level, as Gear upgrades uses them (Upgrades.lua); weapon
--               damage per hit as DPS on a WEAPON_SPEED weapon.
LV.ENCHANT_CAP = 10
LV.SKILL_PER_LEVEL = 5
LV.WEAPON_SPEED = 2.8
LV.SLOTS = { "weapon", "twohand", "shield", "ranged", "chest", "back", "wrist", "hands", "legs", "feet" }
LV.SLOT_NAME = { weapon = "Weapon", twohand = "Two-hand weapon", shield = "Shield", ranged = "Ranged", chest = "Chest",
  back = "Cloak", wrist = "Bracers", hands = "Gloves", legs = "Legs", feet = "Boots" }
-- slots only some classes use
local SLOT_CLASSES = {
  shield = { WARRIOR = true, PALADIN = true, SHAMAN = true },
  ranged = { HUNTER = true },
  twohand = { WARRIOR = true, PALADIN = true, HUNTER = true, PRIEST = true, SHAMAN = true, MAGE = true, WARLOCK = true, DRUID = true },
}

function LV.slots(class)
  local out = {}
  for _, s in ipairs(LV.SLOTS) do
    if not SLOT_CLASSES[s] or SLOT_CLASSES[s][class] then out[#out + 1] = s end
  end
  return out
end

-- The spec's leveling weights at a level ({} when unknown).
function LV.weights(class, spec, level)
  local U = ns.up
  local s = U and U.spec and U.spec(spec, class)
  if not s then return {} end
  local ok, w = pcall(U.bracket, s, level, "solo")
  return ok and type(w) == "table" and w or {}
end

-- An enchant's worth with weights w, on slot.
function LV.worth(e, w, slot)
  local v = 0
  for k, x in tostring(e.s or ""):gmatch("([%w_]+)=([-%d%.]+)") do
    x = tonumber(x) or 0
    if k == "wdmg" then
      v = v + x / LV.WEAPON_SPEED * (w[slot == "ranged" and "rdps" or "mhdps"] or 0)
    else
      v = v + x * (w[k] or 0)
    end
  end
  return v
end

-- What an enchant costs: the item, or its reagents (nil while one has no price).
function LV.enchantCost(e, priceOf)
  if e.item then return priceOf(e.item) end
  local total = 0
  for _, m in ipairs(e.mats or {}) do
    local p = priceOf(m[1])
    if not p then return nil end
    total = total + p * m[2]
  end
  return total
end

function LV.cap(level) return LV.ENCHANT_CAP * level * level end

-- Whether a leveling character of this level can get it (see the top).
function LV.reachable(e, level)
  if e.item then return (e.req or 0) <= level end
  return (e.skill or 0) <= LV.SKILL_PER_LEVEL * level
end

local function onSlot(e, slot)
  for s in tostring(e.slot or ""):gmatch("[^,]+") do if s == slot then return true end end
  return false
end

-- The picks: { { slot, e, worth, cost } } in LV.SLOTS order; slots with nothing worth having are left out.
function LV.enchants(class, spec, level, priceOf, w)
  local list = ns.LEVEL_ENCHANTS and ns.LEVEL_ENCHANTS.list or {}
  w = w or LV.weights(class, spec, level)
  local cap = LV.cap(level)
  local out = {}
  for _, slot in ipairs(LV.slots(class)) do
    local best
    for _, e in ipairs(list) do
      if onSlot(e, slot) and LV.reachable(e, level) then
        local v = LV.worth(e, w, slot)
        local c = LV.enchantCost(e, priceOf)
        if v > 0 and not (c and c > cap) then
          if not best or v > best.worth or (v == best.worth and (c or math.huge) < (best.cost or math.huge)) then
            best = { slot = slot, e = e, worth = v, cost = c }
          end
        end
      end
    end
    if best then out[#out + 1] = best end
  end
  return out
end

-- The enchants as rows after a heading: { ench = pick, id = item to show and search (the kit, or the first reagent) }.
function LV.enchantRows(picks)
  local out = {}
  if #picks == 0 then return out end
  out[#out + 1] = { head = "Enchants" }
  for _, p in ipairs(picks) do
    out[#out + 1] = { ench = p, id = p.e.item or (p.e.mats and p.e.mats[1] and p.e.mats[1][1]), n = 1 }
  end
  return out
end

-- The level band the picks come from ("levels 20-24"; at 60: "level 60").
function LV.bandText(level)
  local c = C()
  local band = c and c.band and c.band(level) or level
  if band >= 60 then return "level 60" end
  return ("levels %d-%d"):format(math.min(band, tonumber(level) or band), band + 4)   -- below the lowest band: from your level
end

---------------------------------------------------------------------------------------------------------------------
-- The page

local T
local V = {}   -- the page's frames
LV.view = V
local ROW_H, HEAD_H, PAD = 36, 24, 20

local function rgba(c) return c[1], c[2], c[3], c[4] or 1 end
local function money(c) return ns.money and ns.money(c) or tostring(c) end
local function nameOf(id)
  local info = ns.itemInfo and ns.itemInfo(id)
  if info and info[1] then return info[1] end
  return ns.listImport and ns.listImport.nameOf and ns.listImport.nameOf(id) or nil
end
local function className(class)
  local n = LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class] or (class:sub(1, 1) .. class:sub(2):lower())
  return ns.upChars and ns.upChars.colored and ns.upChars.colored(n, class) or n
end
local function plainClass(class)
  return LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class] or (class:sub(1, 1) .. class:sub(2):lower())
end
local function specName(class, key)
  for _, s in ipairs(LV.specs(class)) do if s.key == key then return s.name end end
  return key or "?"
end
local function text(parent, size, color, justify)
  local fs = EUI.Text(parent, size, color)
  fs:SetJustifyH(justify or "LEFT")
  return fs
end
local function drop(parent, width, onClick)
  local b, value = EUI.DropButton(parent, T, width)
  b:SetHeight(24)
  b.value = value
  b:SetScript("OnClick", onClick)
  return b
end

function LV.ahOpen() return _G.AuctionHouseFrame ~= nil and AuctionHouseFrame:IsShown() and true or false end

-- Opens the page; Back goes to the page that was open (Home when none).
function LV.open()
  local H = ns.hub
  if not H then return false end
  local a = ns.app
  local shown = a and ((a.IsShown and a:IsShown()) or a.hostIn)
  LV.backTo = (shown and a.current and a.current ~= "leveling") and a.current or nil
  return H.open("leveling")
end

-- "2 Strange Dust, Lesser Magic Essence"
function LV.matsText(e)
  local parts = {}
  for _, m in ipairs(e.mats or {}) do
    local n = nameOf(m[1]) or ("item " .. m[1])
    parts[#parts + 1] = m[2] > 1 and (m[2] .. " " .. n) or n
  end
  return table.concat(parts, ", ")
end

local function buildRow(list)
  local r = CreateFrame("Button", nil, list)
  r:SetHeight(ROW_H)
  r.bg = EUI.Util.Round(r, 4, "BACKGROUND")
  r.bg:SetAllPoints(r)
  r.bg:SetVertexColor(rgba(T.card))
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(22, 22)
  r.icon:SetPoint("LEFT", 10, 0)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.cost = text(r, T.font, T.text, "RIGHT")
  r.cost:SetPoint("TOPRIGHT", -12, -5)
  r.cost:SetWidth(110)
  r.each = text(r, T.fontSmall, T.muted, "RIGHT")
  r.each:SetPoint("BOTTOMRIGHT", -12, 6)
  r.each:SetWidth(140)
  r.n = text(r, T.fontTitle, T.text, "RIGHT")
  r.n:SetPoint("RIGHT", -136, 0)
  r.n:SetWidth(44)
  r.name = text(r, T.font, T.text)
  r.name:SetPoint("TOPLEFT", 40, -5)
  r.name:SetPoint("RIGHT", r.n, "LEFT", -8, 0)
  r.name:SetWordWrap(false)
  r.why = text(r, T.fontSmall, T.muted)
  r.why:SetPoint("BOTTOMLEFT", 40, 6)
  r.why:SetPoint("RIGHT", r.n, "LEFT", -8, 0)
  r.why:SetWordWrap(false)
  r.head = text(r, T.font - 1, T.gold or T.accent)
  r.head:SetPoint("BOTTOMLEFT", 4, 5)
  r.headNote = text(r, T.fontSmall, T.muted, "RIGHT")
  r.headNote:SetPoint("BOTTOMRIGHT", -12, 6)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  r:SetScript("OnClick", function(self, button)
    local row = self.edbRow
    if row and ns.itemClick and ns.itemClick(row.id, button) then return end   -- Shift: link in chat; Ctrl: dressing room
    if button == "RightButton" then return end
    local name = row and nameOf(row.id)
    if name and ns.hub and ns.hub.searchPrices then
      ns.hub.searchPrices(ns.raidKit and ns.raidKit.query and ns.raidKit.query(name) or name, "leveling")
    end
  end)
  r:SetScript("OnEnter", function(self)
    if not self.edbRow then return end
    self.bg:SetVertexColor(rgba(T.surface))
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    local e = self.edbRow.ench and self.edbRow.ench.e
    if e and not e.item then
      if not (e.spell and pcall(GameTooltip.SetSpellByID, GameTooltip, e.spell) and GameTooltip:NumLines() > 0) then
        GameTooltip:AddLine(e.name)
      end
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("An enchanter puts it on (Enchanting " .. (e.skill or 0) .. "). Bring:", 1, 0.82, 0, true)
      for _, m in ipairs(e.mats or {}) do
        local p = LV.price(m[1])
        GameTooltip:AddDoubleLine(m[2] .. " x " .. (nameOf(m[1]) or ("item " .. m[1])), p and money(p * m[2]) or "no price", 1, 1, 1, 0.8, 0.8, 0.8)
      end
    else
      pcall(GameTooltip.SetItemByID, GameTooltip, self.edbRow.id)
    end
    GameTooltip:AddLine(" ")
    if self.edbRow.quest then
      GameTooltip:AddLine("Not on the auction house: a quest gives it. Buy leaves it out.", 1, 0.82, 0, true)
    end
    GameTooltip:AddLine("Click: search it in Search (Back brings you here)", 0.35, 0.66, 1, true)
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", function(self)
    if self.edbRow then self.bg:SetVertexColor(rgba(T.card)) end
    GameTooltip:Hide()
  end)
  return r
end

local function fillRow(r, row)
  r.edbRow = row.id and row or nil
  local isHead = row.head ~= nil
  r.head:SetShown(isHead)
  r.headNote:SetShown(isHead)
  r.bg:SetShown(not isHead)
  for _, w in ipairs({ r.icon, r.cost, r.each, r.n, r.name, r.why }) do w:SetShown(not isHead) end
  r:SetHeight(isHead and HEAD_H or ROW_H)
  r:EnableMouse(not isHead)
  if isHead then
    r.head:SetText(row.head:upper())
    r.headNote:SetText(row.head == "Per fight" and "one at a time: potions share a cooldown"
      or row.head == "Enchants" and "one per slot; they last until you replace the gear" or "")
    return
  end
  local info = ns.itemInfo and ns.itemInfo(row.id)
  local q = info and info[2] or 1
  local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  if row.ench then
    local p, e = row.ench, row.ench.e
    r.name:SetText(LV.SLOT_NAME[p.slot] .. ": |cffffffff" .. e.name .. "|r")
    r.why:SetText(e.item and ("use " .. (nameOf(e.item) or "it") .. " yourself")
      or ("an enchanter puts it on: " .. LV.matsText(e)))
    r.icon:SetTexture((info and info[8]) or (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(row.id)) or 134400)
    r.n:SetText(e.item and "|cff8d94a3x|r1" or "")
    r.cost:SetText(p.cost and money(p.cost) or "|cff8d94a3no price|r")
    r.each:SetText("")
    return
  end
  r.name:SetText((c and c.hex or "") .. (nameOf(row.id) or ("item " .. row.id)) .. "|r")
  r.why:SetText(row.quest and "a quest gives it, not on the auction house" or "")
  r.icon:SetTexture((info and info[8]) or (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(row.id)) or 134400)
  r.n:SetText(("|cff8d94a3x|r%d"):format(row.n))
  local p = not row.quest and LV.price(row.id) or nil
  r.cost:SetText(row.quest and "" or (p and money(p * row.n) or "|cff8d94a3no price|r"))
  r.each:SetText(p and (money(p) .. " each") or "")
end

function LV.build(holder)
  T = ns.app and ns.app.T or (EUI and EUI.Theme)
  V.holder = holder
  local H = ns.hub
  V.head = H.head(holder, "flask", "Cheap consumables",
    "The cheap consumables and enchants worth using while leveling, and what they cost on your auction house.")
  V.head.sub:SetPoint("RIGHT", holder, "RIGHT", -110, 0)
  V.backBtn = EUI.Button(holder, "Home", function()
    local to = LV.backTo or "home"
    LV.backTo = nil
    H.open(to)
  end, 76)
  V.backBtn:SetPoint("TOPRIGHT", -PAD, -10)

  local card = CreateFrame("Frame", nil, holder)
  card:SetPoint("TOPLEFT", PAD, -60)
  card:SetPoint("RIGHT", holder, "RIGHT", -PAD, 0)
  card:SetHeight(44)
  card.bg = EUI.Util.Round(card, T.radius, "BACKGROUND")
  card.bg:SetAllPoints(card)
  card.bg:SetVertexColor(rgba(T.card))

  V.class = drop(card, 120, function(self)
    local items = {}
    for _, c in ipairs(CLASSES) do items[#items + 1] = { value = c, text = className(c) } end
    EUI.OpenPopup(self, items, LV.inputs().class, function(v)
      local s = LV.settings()
      s.class, s.spec = v, LV.fixSpec(v, nil)
      LV.render()
    end, { width = 150 })
  end)
  V.class:SetPoint("LEFT", 10, 0)
  V.spec = drop(card, 140, function(self)
    local i = LV.inputs()
    local items = {}
    for _, s in ipairs(LV.specs(i.class)) do items[#items + 1] = { value = s.key, text = s.name } end
    EUI.OpenPopup(self, items, i.spec, function(v) LV.settings().spec = v; LV.render() end, { width = 170 })
  end)
  V.spec:SetPoint("LEFT", V.class, "RIGHT", 8, 0)

  local ll = text(card, T.font - 1, T.muted)
  ll:SetText("Level")
  ll:SetPoint("LEFT", V.spec, "RIGHT", 14, 0)
  local box = EUI.EditBox(card, 40, 24)
  box:SetJustifyH("CENTER")
  box:SetNumeric(true)
  box:SetMaxLetters(2)
  box:SetPoint("LEFT", ll, "RIGHT", 6, 0)
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  box:SetScript("OnEscapePressed", function(self)
    self.edbCancel = true
    self:SetText(tostring(LV.inputs().level))
    self:ClearFocus()
  end)
  box:HookScript("OnEditFocusLost", function(self)
    if self.edbCancel then self.edbCancel = nil; return end
    local v = LV.clampLevel(self:GetText())
    if v then LV.settings().level = v end
    LV.render()
  end)
  V.level = box

  V.mine = EUI.Button(card, "Me", function()
    local s = LV.settings()
    s.class, s.spec, s.level = LV.mine()
    LV.render()
  end, 40)
  V.mine:SetHeight(24)
  V.mine:SetPoint("LEFT", box, "RIGHT", 10, 0)
  V.mine:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Me")
    GameTooltip:AddLine("Your class, spec and level.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  V.mine:SetScript("OnLeave", function() GameTooltip:Hide() end)

  V.band = text(card, T.fontSmall, T.muted, "RIGHT")
  V.band:SetPoint("RIGHT", -12, 0)

  V.scroll = EUI.ScrollPage(holder)
  V.scroll:ClearAllPoints()
  V.scroll:SetPoint("TOPLEFT", PAD, -114)
  V.scroll:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -(PAD + 12), 56)
  V.rows = {}
  V.empty = text(holder, T.font, T.muted, "CENTER")
  V.empty:SetPoint("TOP", 0, -160)
  V.empty:SetPoint("LEFT", PAD, 0)
  V.empty:SetPoint("RIGHT", -PAD, 0)
  V.empty:SetWordWrap(true)

  V.total = text(holder, T.font, T.text)
  V.total:SetPoint("BOTTOMLEFT", PAD, 22)
  V.total:SetPoint("RIGHT", holder, "RIGHT", -160, 0)
  V.total:SetWordWrap(false)
  V.note = text(holder, T.fontSmall, T.muted)
  V.note:SetPoint("BOTTOMLEFT", PAD, 8)
  V.note:SetPoint("RIGHT", holder, "RIGHT", -160, 0)
  V.note:SetWordWrap(false)
  V.buyBtn = EUI.Button(holder, "Buy these", function() LV.buy() end, 120, "accent")
  V.buyBtn:SetPoint("BOTTOMRIGHT", -PAD, 14)
end

function LV.render()
  if not (V.holder and V.holder:IsVisible()) then return end
  local i = LV.inputs()
  V.class.value:SetText(className(i.class))
  V.spec.value:SetText(specName(i.class, i.spec))
  if not V.level:HasFocus() then V.level:SetText(tostring(i.level)) end
  V.band:SetText("Picks for " .. LV.bandText(i.level))
  V.backBtn:SetText(LV.backTo and LV.backTo ~= "home" and "Back" or "Home")

  local rows = LV.rows(i.class, i.spec, i.level)
  for _, r in ipairs(LV.enchantRows(LV.enchants(i.class, i.spec, i.level, LV.price))) do rows[#rows + 1] = r end
  V.lines = rows
  local child = V.scroll.child
  local y = 0
  for n, l in ipairs(rows) do
    local r = V.rows[n]
    if not r then r = buildRow(child); V.rows[n] = r end
    fillRow(r, l)
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
    r:SetPoint("RIGHT", child, "RIGHT", 0, 0)
    r:Show()
    y = y + (l.head and HEAD_H or ROW_H) + 4
  end
  for n = #rows + 1, #V.rows do V.rows[n]:Hide() end
  child:SetHeight(math.max(1, y))
  if V.scroll.UpdateBar then pcall(V.scroll.UpdateBar) end
  V.empty:SetShown(#rows == 0)
  V.empty:SetText(ns.CONSUMABLES and "Nothing to suggest for this level." or "No consumables data. Update the addon.")

  local total, unpriced = LV.total(rows, LV.price)
  local scanned = ns.pricesAt and ns.pricesAt() ~= nil
  local t
  if not scanned then
    t = "No scan yet: open the auction house a moment for prices."
  else
    t = ("About |cffffffff%s|r: an hour of consumables and the enchants"):format(money(total))
    if unpriced > 0 then t = t .. ("  |cff8d94a3+%d without a price|r"):format(unpriced) end
  end
  V.total:SetText(t)
  local atAH = LV.ahOpen()
  V.note:SetText(atAH and "Buy these goes through them one at a time; nothing is bought without your click on Buy."
    or "Prices from the last scan. Click a row to search it.")
  V.buyBtn:SetShown(atAH)
  V.buyBtn:SetUsable(#LV.buyItems(rows) > 0)
end

function LV.show() LV.render() end
function LV.hide() end

-- Escape on the page: Back when it was opened from another page (true: the key was used).
function LV.escape()
  if LV.backTo then
    local to = LV.backTo
    LV.backTo = nil
    if ns.hub then ns.hub.open(to) end
    return true
  end
  return false
end

-- Buy these (at the auction house): the rows as a shopping list, bought with Buy this list. True when buying started.
function LV.buy()
  if not (LV.ahOpen() and ns.buyList and ns.buyList.begin and ns.recipeList and ns.recipeList.saveCounts) then return false end
  local d = db()
  if not d then return false end
  local i = LV.inputs()
  d.lists = d.lists or {}
  local name = ("Cheap consumables: %s %d"):format(plainClass(i.class), i.level)
  local l, why, idx = ns.recipeList.saveCounts(d.lists, name, LV.buyItems(V.lines), nameOf, { source = "EverlookDB Auctions \194\183 Cheap consumables",
    why = ("Cheap consumables for a level %d %s"):format(i.level or 0, plainClass(i.class)) })
  if not l then
    if V.note then V.note:SetText(why == "loading" and "Item names are still loading. Try again in a moment." or "Nothing to buy.") end
    return false
  end
  d.listSel = idx
  if ns.shoppingRefresh then pcall(ns.shoppingRefresh) end
  return ns.buyList.begin(l) and true or false
end

-- A new scan: new prices.
local prevScan = ns.onScan
function ns.onScan(...)
  if prevScan then prevScan(...) end
  if V.holder and V.holder:IsVisible() then pcall(LV.render) end
end

local prevSlash, prevHelp = ns.slash, ns.help
function ns.slash(msg)
  if msg == "leveling" or msg == "cheap" then
    if not LV.open() and ns.say then ns.say("the main window isn't ready yet.") end
    return true
  end
  return prevSlash and prevSlash(msg) or false
end
function ns.help()
  if prevHelp then prevHelp() end
  print("  /eah leveling  Cheap consumables: what's worth using while leveling, for a class and level")
end
