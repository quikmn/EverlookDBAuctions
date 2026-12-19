-- The virtual game around the real addon: loaded after tests/mock.lua (its frames, items and timers) and before the
-- addon's TOC files. It makes the mock frames behave more like the real ones where the simulation looks (sizes,
-- fonts, frame levels, colours, tooltips, events), and adds the player (Isa), her skills, bags, the clock and a fake
-- auction house whose listings come from the real scan (SIM_AH, filled by sim.py).
-- Everything the scenarios and checks read is kept in SIM: SIM.tooltip (the lines of the last tooltip shown),
-- SIM.errors (Lua errors caught in scripts), SIM.searches (what the addon asked the auction house).

-- (the mock's profession window is for the crafting box tests: Isa stands at the auction house, not a profession window)
ProfessionsFrame = nil

SIM = { tooltip = {}, tips = {}, errors = {}, searches = {}, hang = false, skillApi = "modern" }
SIM_NOW = SIM_NOW or 1797720000
function time() return SIM_NOW end
function GetServerTime() return SIM_NOW end
SIM_CLOCK = 1000
function GetTime() return SIM_CLOCK end
function GetTimePreciseSec() return SIM_CLOCK end
debugprofilestop = function() return SIM_CLOCK * 1000 end
date = os.date

-- Timers wait for the clock (SIM.advance), so a search that never answers stays "searching" until time passes.
SIM.timers = {}
C_Timer = {
  After = function(s, fn) SIM.timers[#SIM.timers + 1] = { at = SIM_CLOCK + (tonumber(s) or 0), fn = fn } end,
  NewTimer = function(s, fn)
    local t = { at = SIM_CLOCK + (tonumber(s) or 0) }
    t.fn = function() if not t.cancelled then fn(t) end end
    function t.Cancel() t.cancelled = true end
    function t.IsCancelled() return t.cancelled end
    SIM.timers[#SIM.timers + 1] = t
    return t
  end,
  NewTicker = function(s, fn, n)
    local t = { left = n }
    function t.Cancel() t.cancelled = true end
    function t.IsCancelled() return t.cancelled end
    local function arm()
      SIM.timers[#SIM.timers + 1] = { at = SIM_CLOCK + (tonumber(s) or 0), fn = function()
        if t.cancelled then return end
        fn(t)
        if t.left then t.left = t.left - 1; if t.left <= 0 then return end end
        arm()
      end }
    end
    arm()
    return t
  end,
}
-- Runs every timer due within s seconds (a timer may add more), and every OnUpdate script once per 0.1 s step.
function SIM.advance(s)
  local stop = SIM_CLOCK + s
  local guard = 0
  while guard < 100000 do
    guard = guard + 1
    local best
    for i, t in ipairs(SIM.timers) do if t.at <= stop and (not best or t.at < SIM.timers[best].at) then best = i end end
    if not best then break end
    local t = table.remove(SIM.timers, best)
    if t.at > SIM_CLOCK then SIM_CLOCK = t.at end
    local okR, err = pcall(t.fn)
    if not okR then SIM.errors[#SIM.errors + 1] = "timer: " .. tostring(err) end
  end
  SIM_CLOCK = stop
end

---------------------------------------------------------------------------------------------------------------------
-- Frames: wrap the mock's frames with sizes, fonts, levels, colours and per-frame state.
local baseCreate = CreateFrame
local extra = {}
BLIZZ_FIELDS = {}
for k in ("Tabs AuctionsTab NineSlice Text TitleText Bg Background Border Inset CloseButton ScrollBar ScrollBox Left Right Middle "
  .. "Icon Name Count Highlight Portrait TitleContainer Selection Label"):gmatch("%S+") do BLIZZ_FIELDS[k] = true end
-- the simulation's own fields on a frame: unset means nil (the mock answers any unknown key with a function)
SIM_FIELDS = {}
for k in ("w h level strata alpha colorTex vertex backdropColor texture fontSize wrap maxLines justify points allPoints "
  .. "simEvents min max value vscroll scrollChild attrs id mouse enabled layer sublevel template fs onSetText owner "
  .. "lines"):gmatch("%S+") do SIM_FIELDS[k] = true end
local function upgrade(f)
  local mt = getmetatable(f)
  local old = mt.__index
  if type(rawget(f, "level")) ~= "number" then rawset(f, "level", 1) end
  setmetatable(f, { __index = function(t, k)
    local e = extra[k]
    if e then return e end
    if SIM_FIELDS[k] then return nil end
    -- a field the code reads (lowercase: rights, navButtons, edbX) or a Blizzard child frame (Tabs, NineSlice) is nil
    -- until set, as on a real frame; any other capitalised name is a method that does nothing
    if type(k) == "string" and (k:find("^[%l_]") or BLIZZ_FIELDS[k]) then return nil end
    return old(t, k)
  end })
  return f
end
SIM.upgrade = upgrade

function CreateFrame(kind, name, parent, template)
  local f = upgrade(baseCreate(kind, name, parent))
  f.template = template
  rawset(f, "gname", name)
  if type(parent) == "table" and type(rawget(parent, "level")) == "number" then f.level = parent.level + 1 end
  if type(parent) == "table" and type(rawget(parent, "strata")) == "string" then f.strata = parent.strata end
  return f
end
local function child(self, kind, layer)
  local c = CreateFrame(kind, nil, self)
  c.layer = layer
  return c
end
function extra.CreateTexture(self, _, layer, _, sub) local c = child(self, "Texture", layer); c.sublevel = sub; return c end
function extra.CreateFontString(self, _, layer, font)
  local c = child(self, "FontString", layer)
  c.fontSize = 12
  if type(font) == "table" and tonumber(rawget(font, "size")) then c.fontSize = rawget(font, "size") end
  return c
end
function extra.CreateMaskTexture(self) return child(self, "MaskTexture") end
function extra.CreateAnimationGroup(self)
  local g = child(self, "AnimationGroup")
  function g.CreateAnimation() return upgrade(baseCreate("Animation")) end
  return g
end
function extra.SetWidth(self, w) self.w = w end
function extra.SetHeight(self, h) self.h = h end
function extra.SetSize(self, w, h) self.w, self.h = w, h end
function extra.GetWidth(self)
  if self.w then return self.w end
  -- anchored left and right: as wide as the parent (good enough for "does it fit")
  local p = self.parent
  if type(p) == "table" and p.GetWidth and p ~= self then return p:GetWidth() end
  return 0
end
function extra.GetHeight(self) return self.h or 0 end
function extra.GetLeft(self) return rawget(self, "l") end
function extra.GetRight(self) return rawget(self, "r") end
function extra.GetTop(self) return rawget(self, "t") end
function extra.GetBottom(self) return rawget(self, "b") end
function extra.GetParent(self) return rawget(self, "parent") end
function extra.GetSize(self) return self:GetWidth(), self:GetHeight() end
function extra.SetPoint(self, ...)
  self.points = self.points or {}
  self.points[#self.points + 1] = { ... }
  self.point = { ... }
end
function extra.ClearAllPoints(self) self.points = nil; self.point = nil end
function extra.GetNumPoints(self) return self.points and #self.points or 0 end
function extra.GetPoint(self, i) local p = self.points and self.points[i or 1]; if p then return unpack(p) end end
function extra.SetAllPoints(self, to) self.allPoints = to or true end
function extra.SetFrameLevel(self, l) self.level = l end
function extra.GetFrameLevel(self) return self.level or 1 end
function extra.SetFrameStrata(self, s) self.strata = s end
function extra.GetFrameStrata(self) return self.strata or "MEDIUM" end
function extra.SetToplevel() end
function extra.Raise(self) self.level = (self.level or 1) + 1 end
function extra.SetAlpha(self, a) self.alpha = a end
function extra.GetAlpha(self) return self.alpha or 1 end
function extra.SetColorTexture(self, r, g, b, a) self.colorTex = { r, g, b, a or 1 } end
function extra.SetVertexColor(self, r, g, b, a) self.vertex = { r, g, b, a or 1 } end
function extra.SetBackdropColor(self, r, g, b, a) self.backdropColor = { r, g, b, a or 1 } end
function extra.SetTexture(self, t) self.texture = t end
function extra.SetFont(self, font, size, flags) self.fontSize = tonumber(size) or self.fontSize end
function extra.GetFont(self) return "Fonts\\FRIZQT__.TTF", self.fontSize or 12, "" end
function extra.SetFontObject(self, o)
  local n = type(o) == "table" and (tonumber(rawget(o, "fontSize")) or tonumber(rawget(o, "size")))
  if n then self.fontSize = n end
end
function extra.SetWordWrap(self, on) self.wrap = on and true or false end
function extra.SetNonSpaceWrap() end
function extra.SetMaxLines(self, n) self.maxLines = n end
function extra.SetJustifyH(self, j) self.justify = j end
function extra.SetText(self, t)
  self.text = t
  if self.onSetText then self.onSetText(self, t) end
end
function extra.SetFormattedText(self, fmt, ...) self:SetText(fmt:format(...)) end
-- Text as the player reads it: colour codes out, coin icons as g / s / c, other icons as a space.
function SIM.plain(t)
  if type(t) ~= "string" and type(t) ~= "number" then t = "" end
  t = tostring(t)
  t = t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T[^|]-GoldIcon.-|t", "g"):gsub("|T[^|]-SilverIcon.-|t", "s")
    :gsub("|T[^|]-CopperIcon.-|t", "c"):gsub("|T.-|t", " "):gsub("|A.-|a", " "):gsub("|n", "\n")
  return t
end
-- Text width, estimated per glyph of Friz Quadrata: most letters and digits 0.58 of the font size, narrow ones and
-- spaces 0.3, wide ones 0.85, an icon (a coin) the font size plus its 2 px offset and a little space. Good enough to
-- see "26g 99s 87c" (with its three coin icons) not fitting an 86-pixel column.
function SIM.textWidth(t, size)
  size = tonumber(size) or 12
  if type(t) ~= "string" and type(t) ~= "number" then t = "" end
  t = tostring(t):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "\1"):gsub("|A.-|a", "\1"):gsub("|n", "\n")
  local w = 0
  for line in (t .. "\n"):gmatch("(.-)\n") do
    local lw = 0
    for ch in line:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
      if ch == "\1" then lw = lw + size + 4
      elseif ch == " " or ch:find("^[il%.,:;'!|]$") then lw = lw + size * 0.3
      elseif ch:find("^[mwMW]$") then lw = lw + size * 0.85
      else lw = lw + size * 0.58 end
    end
    w = math.max(w, lw)
  end
  return w
end
function extra.GetStringWidth(self) return SIM.textWidth(rawget(self, "text"), rawget(self, "fontSize") or 12) end
function extra.GetUnboundedStringWidth(self) return SIM.textWidth(rawget(self, "text"), rawget(self, "fontSize") or 12) end
-- lines: explicit line breaks, plus wrapping when the string has a width and wraps
function SIM.lines(fs)
  local size = rawget(fs, "fontSize") or 12
  local w = fs.GetWidth and fs:GetWidth() or 0
  local n = 0
  for line in (SIM.plain(fs.text) .. "\n"):gmatch("(.-)\n") do
    local lw = SIM.textWidth(line, size)
    if w > 0 and fs.wrap ~= false and lw > w then n = n + math.ceil(lw / w) else n = n + 1 end
  end
  return n
end
function extra.GetStringHeight(self) return SIM.lines(self) * ((rawget(self, "fontSize") or 12) + 2) end
function extra.GetNumLines(self) return SIM.lines(self) end
function extra.IsTruncated(self) return false end
function extra.EnableMouse(self, on) self.mouse = on end
function extra.IsMouseEnabled(self) return self.mouse end
function extra.IsMouseOver() return false end
function extra.SetEnabled(self, on) self.enabled = on and true or false end
function extra.Enable(self) self.enabled = true end
function extra.Disable(self) self.enabled = false end
function extra.IsEnabled(self) return self.enabled ~= false end
function extra.GetObjectType(self) return self.kind end
function extra.IsObjectType(self, k) return self.kind == k end
function extra.GetScale() return 1 end
function extra.GetEffectiveScale() return 1 end
function extra.GetCenter() return 500, 400 end
function extra.GetRect() return 0, 0, 800, 600 end
function extra.GetRegions(self)
  local out = {}
  for _, c in ipairs(self.children or {}) do if c.kind == "Texture" or c.kind == "FontString" then out[#out + 1] = c end end
  return unpack(out)
end
function extra.GetChildren(self)
  local out = {}
  for _, c in ipairs(self.children or {}) do if c.kind ~= "Texture" and c.kind ~= "FontString" then out[#out + 1] = c end end
  return unpack(out)
end
function extra.RegisterEvent(self, e) self.simEvents = self.simEvents or {}; self.simEvents[e] = true end
function extra.UnregisterEvent(self, e) if self.simEvents then self.simEvents[e] = nil end end
function extra.UnregisterAllEvents(self) self.simEvents = {} end
function extra.RegisterUnitEvent(self, e) self.simEvents = self.simEvents or {}; self.simEvents[e] = true end
function extra.IsEventRegistered(self, e) return self.simEvents and self.simEvents[e] or false end
function extra.SetMinMaxValues(self, a, b) self.min, self.max = a, b end
function extra.GetMinMaxValues(self) return self.min or 0, self.max or 0 end
function extra.SetValue(self, v) self.value = v end
function extra.GetValue(self) return self.value or 0 end
function extra.SetVerticalScroll(self, v) self.vscroll = v end
function extra.GetVerticalScroll(self) return self.vscroll or 0 end
function extra.GetVerticalScrollRange() return 0 end
function extra.SetScrollChild(self, c) self.scrollChild = c end
function extra.GetScrollChild(self) return self.scrollChild end
function extra.GetNumChildren(self) return #(self.children or {}) end
function extra.SetCursorPosition() end
function extra.HighlightText() end
function extra.ClearFocus() end
function extra.SetFocus() end
function extra.HasFocus() return false end
function extra.GetCursorPosition() return 0 end
function extra.GetNumber(self) return tonumber(self.text) or 0 end
function extra.SetNumber(self, n) self.text = tostring(n) end
function extra.GetTextColor(self) local c = self.color or { 1, 1, 1 }; return c[1], c[2], c[3], 1 end
function extra.GetFontString(self)
  if not self.fs then self.fs = self:CreateFontString() end
  return self.fs
end
function extra.SetNormalFontObject() end
function extra.SetHighlightFontObject() end
function extra.SetDisabledFontObject() end
function extra.GetAttribute(self, k) return self.attrs and self.attrs[k] end
function extra.SetAttribute(self, k, v) self.attrs = self.attrs or {}; self.attrs[k] = v end
function extra.GetID(self) return self.id or 0 end
function extra.SetID(self, i) self.id = i end
function extra.GetName(self) return rawget(self, 'gname') end
function extra.IsProtected() return false end
function extra.CanChangeProtectedState() return true end
function extra.GetDebugName(self) return self.name or "?" end

-- the mock's UIParent / tooltip were made before the wrapper: upgrade them too
upgrade(UIParent); UIParent.w, UIParent.h, UIParent.level = 2560, 1080, 0
GetScreenWidth = function() return 2560 end
GetScreenHeight = function() return 1080 end

---------------------------------------------------------------------------------------------------------------------
-- Tooltips: GameTooltip records every line; each time one is shown the lines go to SIM.tips (with who showed it).
local function tooltip(name)
  local t = CreateFrame("GameTooltip", name, UIParent)
  t.lines = {}
  function t.SetOwner(self, owner) self.owner = owner; self.lines = {} end
  function t.ClearLines(self) self.lines = {} end
  function t.AddLine(self, text) self.lines[#self.lines + 1] = { tostring(text or "") } end
  function t.AddDoubleLine(self, l, r) self.lines[#self.lines + 1] = { tostring(l or ""), tostring(r or "") } end
  function t.SetText(self, text) self.lines = { { tostring(text or "") } } end
  function t.Show(self) self.shown = true; SIM.tooltip = self.lines; SIM.tips[#SIM.tips + 1] = { lines = self.lines, owner = self.owner } end
  function t.Hide(self) self.shown = false end
  function t.NumLines(self) return #self.lines end
  function t.IsOwned(self, o) return self.owner == o end
  function t.GetOwner(self) return self.owner end
  function t.SetItemByID() end
  function t.SetHyperlink() end
  function t.GetItem() return nil end
  function t.SetMinimumWidth() end
  function t.SetPadding() end
  function t.AddTexture() end
  return t
end
GameTooltip = tooltip("GameTooltip")
ItemRefTooltip = tooltip("ItemRefTooltip")
ShoppingTooltip1, ShoppingTooltip2 = tooltip("ShoppingTooltip1"), tooltip("ShoppingTooltip2")
TooltipDataProcessor = { AddTooltipPostCall = function() end }
Enum = Enum or {}
Enum.TooltipDataType = { Item = 0, Spell = 1, Unit = 2 }
Enum.ItemQuality = { Poor = 0, Common = 1, Uncommon = 2, Rare = 3, Epic = 4, Legendary = 5 }
Enum.AuctionHouseFilter = setmetatable({}, { __index = function(_, k) return k end })
Enum.AuctionHouseSortOrder = setmetatable({}, { __index = function(_, k) return k end })
Enum.AuctionHouseTimeLeftBand = { Short = 0, Medium = 1, Long = 2, VeryLong = 3 }
Enum.ItemClass = { Weapon = 2, Armor = 4, Tradegoods = 7, Recipe = 9, Consumable = 0, Reagent = 5, Questitem = 12 }
Enum.ItemCommodityStatus = { Unknown = 0, Item = 1, Commodity = 2 }

---------------------------------------------------------------------------------------------------------------------
-- Globals the addon's files expect from the game.
function GetLocale() return "enUS" end
function GetBuildInfo() return "1.60.1", "71427", "Dec 1 2026", 11507 end
function IsLoggedIn() return true end
function InCombatLockdown() return false end
function IsShiftKeyDown() return false end
function IsControlKeyDown() return false end
function IsAltKeyDown() return false end
function IsModifiedClick() return false end
function GetCursorPosition() return 0, 0 end
function PlaySound() end
function PlaySoundFile() end
function GetMoney() return SIM.money or 0 end
function UnitName(u) if u == "player" then return "Isa" end end
function UnitFullName(u) if u == "player" then return "Isa", "" end end
function UnitGUID(u) if u == "player" then return "Player-6946-07376D91" end end
function UnitClass(u) return "Priest", "PRIEST", 5 end
function UnitRace() return "Human", "Human", 1 end
function UnitLevel() return 60 end
function UnitFactionGroup() return "Alliance", "Alliance" end
function UnitExists(u) return u == "player" end
function UnitIsPlayer() return true end
function GetRealmName() return "" end   -- WoW Forever since 71037: empty
function GetNormalizedRealmName() return "" end
function GetRealmID() return 6946 end
function GetCurrentRegion() return 3 end
function GetCurrentRegionName() return "EU" end
function IsInGuild() return false end
function IsInGroup() return false end
function IsInRaid() return false end
function GetNumGroupMembers() return 0 end
function GetAddOnMetadata(_, k) if k == "Version" then return "sim" end end
C_AddOns = { GetAddOnMetadata = GetAddOnMetadata, IsAddOnLoaded = function(n) return SIM.loaded and SIM.loaded[n] or false end,
  LoadAddOn = function() return false end, GetAddOnInfo = function(n) return n end, DoesAddOnExist = function() return false end,
  GetAddOnEnableState = function() return 0 end }
IsAddOnLoaded = C_AddOns.IsAddOnLoaded
function securecallfunction(fn, ...) return fn(...) end
function geterrorhandler() return function(e) SIM.errors[#SIM.errors + 1] = tostring(e) end end
function seterrorhandler() end
function issecretvalue() return false end
function strsplit(sep, s, n)
  local out = {}
  for piece in (s .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do out[#out + 1] = piece end
  return unpack(out)
end
function strtrim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
function strjoin(sep, ...) return table.concat({ ... }, sep) end
strlower, strupper, strlen, strsub, strfind, strmatch, gsub, format, strrep = string.lower, string.upper, string.len,
  string.sub, string.find, string.match, string.gsub, string.format, string.rep
tinsert, tremove, tContains = table.insert, table.remove, function(t, v) for _, x in ipairs(t) do if x == v then return true end end return false end
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
floor, ceil, abs, min, max, mod = math.floor, math.ceil, math.abs, math.min, math.max, math.fmod
function CopyTable(t) local o = {}; for k, v in pairs(t) do o[k] = type(v) == "table" and CopyTable(v) or v end; return o end
function Mixin(o, ...) for _, m in ipairs({ ... }) do for k, v in pairs(m) do o[k] = v end end return o end
function CreateFromMixins(...) return Mixin({}, ...) end
function CreateColor(r, g, b, a) return { r = r, g = g, b = b, a = a, GetRGB = function() return r, g, b end,
  GetRGBA = function() return r, g, b, a end, WrapTextInColorCode = function(_, t) return t end,
  GenerateHexColor = function() return "ffffffff" end } end
function BreakUpLargeNumbers(n) return tostring(n) end
-- as the game draws it: each coin an icon after its number ("26[g] 99[s] 87[c]")
local COIN = { g = "|TInterface\MoneyFrame\UI-GoldIcon:0:0:2:0|t", s = "|TInterface\MoneyFrame\UI-SilverIcon:0:0:2:0|t",
  c = "|TInterface\MoneyFrame\UI-CopperIcon:0:0:2:0|t" }
function GetMoneyString(c)
  c = math.floor(c or 0)
  local g, s, k = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local out = {}
  if g > 0 then out[#out + 1] = g .. COIN.g end
  if s > 0 then out[#out + 1] = s .. COIN.s end
  if k > 0 or #out == 0 then out[#out + 1] = k .. COIN.c end
  return table.concat(out, " ")
end
function CreateFont(name)
  local f = upgrade(baseCreate("Font", name))
  rawset(f, "sim", true)
  return f
end
function GetCoinTextureString(c) return GetMoneyString(c) end
NORMAL_FONT_COLOR = CreateColor(1, 0.82, 0); HIGHLIGHT_FONT_COLOR = CreateColor(1, 1, 1); RED_FONT_COLOR = CreateColor(1, 0.1, 0.1)
GREEN_FONT_COLOR = CreateColor(0.1, 1, 0.1); GRAY_FONT_COLOR = CreateColor(0.5, 0.5, 0.5)
ITEM_QUALITY_COLORS = {}
for q = 0, 7 do ITEM_QUALITY_COLORS[q] = { r = 1, g = 1, b = 1, hex = "|cffffffff", color = CreateColor(1, 1, 1) } end
RAID_CLASS_COLORS = setmetatable({}, { __index = function() return { r = 1, g = 1, b = 1, colorStr = "ffffffff" } end })
UISpecialFrames = {}
SlashCmdList = {}
StaticPopupDialogs = {}
function StaticPopup_Show() end
function StaticPopup_Hide() end
DEFAULT_CHAT_FRAME = upgrade(baseCreate("Frame")); function DEFAULT_CHAT_FRAME.AddMessage() end
SIM.said = {}
function print(...) local t = {}; for i = 1, select("#", ...) do t[#t + 1] = tostring(select(i, ...)) end; SIM.said[#SIM.said + 1] = table.concat(t, " ") end
Settings = { RegisterCanvasLayoutCategory = function() return { GetID = function() return 1 end } end,
  RegisterAddOnCategory = function() end, OpenToCategory = function() end, RegisterVerticalLayoutCategory = function() return {} end }
MenuUtil = { CreateContextMenu = function() end }
EventRegistry = { RegisterCallback = function() end, RegisterFrameEventAndCallback = function() end }
ChatEdit_InsertLink = function() end
ChatFrame_OpenChat = function() end
IsAddOnLoadOnDemand = function() return false end
C_Container = {
  GetContainerNumSlots = function(bag) return bag >= 0 and bag <= 4 and 16 or 0 end,
  GetContainerItemInfo = function() return nil end,
  GetContainerItemID = function() return nil end,
  GetContainerItemLink = function() return nil end,
  GetContainerNumFreeSlots = function() return 10, 0 end,
  GetItemCooldown = function() return 0, 0, 0 end,
  UseContainerItem = function() end,
}
NUM_BAG_SLOTS = 4
BANK_CONTAINER = -1
C_Map = { GetBestMapForUnit = function() return 1453 end, GetMapInfo = function(id) return { mapID = id, mapType = 3, name = "Stormwind City" } end }
C_CVar = { GetCVar = function() return nil end, SetCVar = function() end, GetCVarBool = function() return false end }
GetCVar = C_CVar.GetCVar
C_ChatInfo = { RegisterAddonMessagePrefix = function() return true end, SendAddonMessage = function() end }
C_Spell = { GetSpellInfo = function(id) return { name = "spell " .. tostring(id), spellID = id } end, GetSpellName = function(id) return "spell " .. tostring(id) end }
function GetSpellInfo(id) if id == 7411 or id == 13262 then return "Enchanting" end return "spell " .. tostring(id) end
C_MerchantFrame = {}
function GetMerchantNumItems() return 0 end
C_Mail = { HasInboxMoney = function() return false end }
function GetInboxNumItems() return 0, 0 end
C_PlayerInfo = { GetClass = function() return "Priest", "PRIEST", 5 end }
C_QuestLog = { GetNumQuestLogEntries = function() return 0 end, GetInfo = function() return nil end, GetQuestIDForLogIndex = function() return nil end }
function GetNumQuestLogEntries() return 0, 0 end
C_Bank = {}
C_TooltipInfo = {}
ColorPickerFrame = upgrade(baseCreate("Frame", "ColorPickerFrame"))
Minimap = upgrade(baseCreate("Frame", "Minimap"))
SOUNDKIT = setmetatable({}, { __index = function() return 0 end })

-- WoW's bit library (Lua 5.1 has none): plain arithmetic on 32-bit unsigned numbers.
local function bits(fn)
  return function(a, b)
    a, b = (tonumber(a) or 0) % 4294967296, (tonumber(b) or 0) % 4294967296
    local r, p = 0, 1
    for _ = 1, 32 do
      local x, y = a % 2, b % 2
      if fn(x, y) then r = r + p end
      a, b, p = (a - x) / 2, (b - y) / 2, p * 2
    end
    return r
  end
end
local band2, bor2, bxor2 = bits(function(x, y) return x == 1 and y == 1 end), bits(function(x, y) return x == 1 or y == 1 end),
  bits(function(x, y) return x ~= y end)
local function fold(f2) return function(a, ...) local r = a; for i = 1, select("#", ...) do r = f2(r, (select(i, ...))) end; return r end end
bit = { band = fold(band2), bor = fold(bor2), bxor = fold(bxor2),
  bnot = function(a) return 4294967295 - (tonumber(a) or 0) % 4294967296 end,
  lshift = function(a, n) return ((tonumber(a) or 0) * 2 ^ n) % 4294967296 end,
  rshift = function(a, n) return math.floor(((tonumber(a) or 0) % 4294967296) / 2 ^ n) end }
bit.arshift = bit.rshift
PanelTemplates_SelectTab = function() end
PanelTemplates_DeselectTab = function() end
PanelTemplates_TabResize = function() end
PanelTemplates_SetNumTabs = function() end
-- hooks on Blizzard frames the fake auction house doesn't have (a list's ScrollBox) are skipped
do
  local hook = hooksecurefunc
  function hooksecurefunc(t, k, fn)
    if type(t) == "string" then return hook(t, k, fn) end
    if type(t) ~= "table" or type(t[k]) ~= "function" then return end
    return hook(t, k, fn)
  end
end
