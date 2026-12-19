-- The player in the virtual game: Isa (GUID from EverlookDB Crafting's saved characters), her professions and ranks,
-- what is in her bags and bank, and the item information the game would give (names, quality, item level, class,
-- vendor price), all from the saved variables loaded before this file.
--
-- SIM.skillApi picks which of the game's skill APIs answer, to catch code that reads only one of them:
--   "all"         C_SkillInfo, GetProfessions and the Classic GetSkillLineInfo list
--   "modern"      C_SkillInfo and GetProfessions only (the Classic list is empty)
--   "classic"     the Classic GetSkillLineInfo list only
--   "professions" GetProfessions / GetProfessionInfo only

local ME_NAME = "Isa"
SIM.me = nil
for key, c in pairs(type(EverlookCraftDB) == "table" and EverlookCraftDB.chars or {}) do
  if type(c) == "table" and c.name == ME_NAME then SIM.me = c; SIM.meKey = key end
end
SIM.me = SIM.me or { name = ME_NAME, profs = {}, bags = {}, bank = {} }
SIM.meKey = SIM.meKey or "Player-6946-01520AA7"
function UnitGUID(u) if u == "player" then return SIM.meKey end end
function UnitName(u) if u == "player" then return ME_NAME end end
function UnitFullName(u) if u == "player" then return ME_NAME, "" end end
function UnitClass() return "Priest", SIM.me.class or "PRIEST", 5 end
function UnitLevel() return SIM.me.level or 60 end
SIM.money = 5000000

local PROF_NAMES = { [129] = "First Aid", [164] = "Blacksmithing", [165] = "Leatherworking", [171] = "Alchemy", [182] = "Herbalism",
  [185] = "Cooking", [186] = "Mining", [197] = "Tailoring", [202] = "Engineering", [333] = "Enchanting", [356] = "Fishing", [393] = "Skinning" }
local PRIMARY = { [164] = true, [165] = true, [171] = true, [182] = true, [186] = true, [197] = true, [202] = true, [333] = true, [393] = true }
-- the skill lines: { skillID, name, rank, max }
function SIM.skills()
  local out = {}
  for skill, p in pairs(SIM.me.profs or {}) do
    if type(p) == "table" and tonumber(p.rank) then
      out[#out + 1] = { id = skill, name = PROF_NAMES[skill] or ("skill " .. skill), rank = p.rank, max = p.max or 300 }
    end
  end
  table.sort(out, function(a, b) return a.id < b.id end)
  return out
end
local function api(kind) return SIM.skillApi == "all" or SIM.skillApi == kind end

C_SkillInfo = {
  GetNumSkillLines = function() return api("modern") and #SIM.skills() or 0 end,
  GetSkillLineInfo = function(i)
    if not api("modern") then return nil end
    local s = SIM.skills()[i]
    return s and { skillID = s.id, name = s.name, rank = s.rank, maxRank = s.max, modifier = 0, isHeader = false } or nil
  end,
  GetSkillLineInfoByID = function(id)
    if not api("modern") then return nil end
    for _, s in ipairs(SIM.skills()) do
      if s.id == id then return { skillID = s.id, name = s.name, rank = s.rank, maxRank = s.max, modifier = 0 } end
    end
    return { skillID = id, rank = 0, maxRank = 0, modifier = 0 }
  end,
}
-- the Classic list: a header, then the lines (name, isHeader, isExpanded, rank, numTempPoints, modifier, maxRank)
function GetNumSkillLines()
  if not api("classic") then return 0 end
  return #SIM.skills() + 1
end
function GetSkillLineInfo(i)
  if not api("classic") then return nil end
  if i == 1 then return "Professions", true, true, 0, 0, 0, 0 end
  local s = SIM.skills()[i - 1]
  if s then return s.name, false, false, s.rank, 0, 0, s.max end
end
-- the professions API: indexes 1..n, each with name, icon, rank, max, numSpells, offset, skillLine
function GetProfessions()
  if not (SIM.skillApi == "all" or SIM.skillApi == "modern" or SIM.skillApi == "professions") then return end
  local prim = {}
  local cook, aid
  for i, s in ipairs(SIM.skills()) do
    if PRIMARY[s.id] then prim[#prim + 1] = i end
    if s.id == 185 then cook = i end
    if s.id == 129 then aid = i end
  end
  return prim[1], prim[2], nil, nil, cook, aid
end
function GetProfessionInfo(i)
  if not (SIM.skillApi == "all" or SIM.skillApi == "modern" or SIM.skillApi == "professions") then return end
  local s = SIM.skills()[i]
  if s then return s.name, 136240, s.rank, s.max, 0, 0, s.id, 0, 0, 0 end
end

---------------------------------------------------------------------------------------------------------------------
-- Items: the addon's own saved item info ("quality^ilvl^req^class^subclass^equipLoc^icon^sell^stack^name"), then
-- EverlookDB Crafting's item names.
local CLASS_ID = { ["Consumable"] = 0, ["Container"] = 1, ["Weapon"] = 2, ["Gem"] = 3, ["Armor"] = 4, ["Reagent"] = 5,
  ["Projectile"] = 6, ["Trade Goods"] = 7, ["Recipe"] = 9, ["Quiver"] = 11, ["Quest"] = 12, ["Key"] = 13, ["Miscellaneous"] = 15 }
SIM.itemCache = {}
function SIM.item(id)
  id = tonumber(id)
  if not id then return nil end
  local c = SIM.itemCache[id]
  if c ~= nil then return c or nil end
  local s = type(EverlookAuctionsDB) == "table" and type(EverlookAuctionsDB.itemInfo) == "table" and EverlookAuctionsDB.itemInfo[id]
  if type(s) == "string" then
    local f = {}
    for piece in (s .. "^"):gmatch("(.-)%^") do f[#f + 1] = piece end
    c = { id = id, quality = tonumber(f[1]) or 1, ilvl = tonumber(f[2]) or 0, req = tonumber(f[3]) or 0, class = f[4] or "Miscellaneous",
      subclass = f[5] or "", equip = (f[6] ~= "" and f[6] ~= "NON_EQUIP_IGNORE") and ("INVTYPE_" .. f[6]) or "", icon = tonumber(f[7]) or 134400,
      sell = tonumber(f[8]) or 0, stack = tonumber(f[9]) or 1, name = table.concat(f, "^", 10) }
  end
  if not c and SIM.craftItemName then
    local n = SIM.craftItemName(id)
    if n then c = { id = id, quality = 1, ilvl = 1, req = 0, class = "Trade Goods", subclass = "", equip = "", icon = 134400, sell = 0, stack = 20, name = n } end
  end
  if not c and MOCK_ITEMS[id] then
    c = { id = id, quality = 1, ilvl = 1, req = 0, class = "Trade Goods", subclass = "", equip = "", icon = 134400, sell = 0, stack = 20, name = MOCK_ITEMS[id] }
  end
  if c then c.classID = CLASS_ID[c.class] or 15 end
  SIM.itemCache[id] = c or false
  return c
end
local function idOf(x)
  if type(x) == "number" then return x end
  if type(x) == "string" then return tonumber(x:match("item:(%d+)")) or tonumber(x) or SIM.idByName(x) end
end
function SIM.idByName(name)
  if not SIM.byName then
    SIM.byName = {}
    for id in pairs(type(EverlookAuctionsDB) == "table" and EverlookAuctionsDB.itemInfo or {}) do
      local it = SIM.item(id)
      if it then SIM.byName[it.name:lower()] = id end
    end
  end
  return SIM.byName[tostring(name):lower()]
end
function SIM.link(it) return ("|cffffffff|Hitem:%d::::::::60:::::|h[%s]|h|r"):format(it.id, it.name) end
function GetItemInfo(x)
  local it = SIM.item(idOf(x))
  if not it then return nil end
  return it.name, SIM.link(it), it.quality, it.ilvl, it.req, it.class, it.subclass, it.stack, it.equip, it.icon, it.sell, it.classID, 0, 0
end
function GetItemInfoInstant(x)
  local it = SIM.item(idOf(x))
  if not it then return nil end
  return it.id, it.class, it.subclass, it.equip, it.icon, it.classID, 0
end
-- bag and bank counts: this character's saved bags and bank (EverlookDB Crafting's copy)
function SIM.count(id, bank)
  local b = (SIM.me.bags or {})[id] or 0
  if bank then b = b + ((SIM.me.bank or {})[id] or 0) end
  return b
end
function GetItemCount(x, bank) return SIM.count(idOf(x), bank) end
C_Item.GetItemInfo = GetItemInfo
C_Item.GetItemInfoInstant = GetItemInfoInstant
C_Item.GetItemCount = function(x, bank) return SIM.count(idOf(x), bank) end
C_Item.GetItemNameByID = function(x) local it = SIM.item(idOf(x)); return it and it.name end
C_Item.GetItemQualityByID = function(x) local it = SIM.item(idOf(x)); return it and it.quality end
C_Item.GetItemIconByID = function(x) local it = SIM.item(idOf(x)); return it and it.icon or 134400 end
C_Item.GetItemMaxStackSizeByID = function(x) local it = SIM.item(idOf(x)); return it and it.stack end
C_Item.IsItemDataCachedByID = function(x) return SIM.item(idOf(x)) ~= nil end
C_Item.RequestLoadItemDataByID = function() end
C_Item.GetDetailedItemLevelInfo = function(x) local it = SIM.item(idOf(x)); return it and it.ilvl end
C_Item.GetItemStats = function() return {} end
C_Item.DoesItemExistByID = function(x) return SIM.item(idOf(x)) ~= nil end
C_Item.GetItemName = function() return nil end
C_Item.GetItemLink = function() return nil end
C_Item.GetItemID = function() return nil end
C_Item.DoesItemExist = function() return false end
GetItemStats = function() return {} end

-- the bags: each saved stack in its own slot of bags 0-4 (16 slots each)
SIM.slots = {}
do
  local ids = {}
  for id, n in pairs(SIM.me.bags or {}) do if tonumber(id) and (tonumber(n) or 0) > 0 then ids[#ids + 1] = id end end
  table.sort(ids)
  for i, id in ipairs(ids) do
    local bag, slot = math.floor((i - 1) / 16), (i - 1) % 16 + 1
    if bag <= 4 then SIM.slots[bag .. ":" .. slot] = { id = id, n = SIM.me.bags[id] } end
  end
end
C_Container.GetContainerNumSlots = function(bag) return (bag >= 0 and bag <= 4) and 16 or 0 end
C_Container.GetContainerItemID = function(bag, slot) local s = SIM.slots[bag .. ":" .. slot]; return s and s.id end
C_Container.GetContainerItemLink = function(bag, slot)
  local s = SIM.slots[bag .. ":" .. slot]
  local it = s and SIM.item(s.id)
  return it and SIM.link(it)
end
C_Container.GetContainerItemInfo = function(bag, slot)
  local s = SIM.slots[bag .. ":" .. slot]
  if not s then return nil end
  local it = SIM.item(s.id) or { quality = 1, icon = 134400, name = "item " .. s.id }
  return { itemID = s.id, stackCount = s.n, quality = it.quality, iconFileID = it.icon, hyperlink = it.name and SIM.link({ id = s.id, name = it.name }),
    isLocked = false, isBound = false, hasNoValue = (it.sell or 0) == 0 }
end

-- The quest log: SIM.quests = { { id, title } } (a scenario fills it)
SIM.quests = {}
C_QuestLog = C_QuestLog or {}
C_QuestLog.GetNumQuestLogEntries = function() return #SIM.quests end
C_QuestLog.GetInfo = function(i) local q = SIM.quests[i]; return q and { questID = q.id, title = q.title, isHeader = false } end
C_QuestLog.GetQuestObjectives = function() return {} end
