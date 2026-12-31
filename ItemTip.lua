-- EverlookDB Auctions: the item tooltip of our own list rows (Buy, Quick sell, Advanced search, Gear upgrades, Crafting, Profit, AH log).
-- The hovered item's tooltip opens right next to the mouse, not at the far end of a wide row, and the "Equipped"
-- comparison shows only while the game's compare key (Shift) is held: GameTooltip.suppressAutomaticCompareItem
-- (honoured by Blizzard's TooltipUtil.ShouldDoItemComparison) is set while our tooltip is up and put back the moment
-- it hides or someone else takes the tooltip. The game's alwaysCompareItems setting is never changed, and tooltips
-- outside the auction house window keep the game's behaviour (Blizzard's own auction list gets the same: see the end).
-- Pressing or letting go of Shift (or Ctrl) while hovering fills the tooltip again, so the comparison comes and goes
-- at once. Setting db.compareShift (General: "Compare with what I wear: only while holding Shift", default on): off
-- leaves the comparison to the game.
local ADDON, ns = ...

local tip = { owner = nil, refresh = nil, prev = nil, active = false }
ns.itemTip = tip

local function onlyWithShift()
  local db = ns.db and ns.db()
  return not db or db.compareShift ~= false
end

-- Puts back what GameTooltip had before ours.
local function restore()
  if not tip.active then return end
  local gt = _G.GameTooltip
  if gt then gt.suppressAutomaticCompareItem = tip.prev end
  tip.active, tip.owner, tip.refresh, tip.prev = false, nil, nil, nil
  if tip.events then tip.events:UnregisterEvent("MODIFIER_STATE_CHANGED") end
end
tip.restore = restore

local hooked = false
local function hook(gt)
  if hooked then return end
  hooked = true
  gt:HookScript("OnHide", restore)
  -- someone else taking the tooltip (another frame's SetOwner without a hide in between) gets the game's behaviour
  if hooksecurefunc then
    hooksecurefunc(gt, "SetOwner", function(_, owner) if tip.active and owner ~= tip.owner then restore() end end)
  end
  tip.events = CreateFrame("Frame")
  tip.events:SetScript("OnEvent", function()
    local owner, refresh = tip.owner, tip.refresh
    if not (tip.active and owner and refresh and gt:IsShown()) then return end
    if gt.IsOwned and not gt:IsOwned(owner) then restore(); return end
    refresh(owner)
  end)
end

-- Instead of GameTooltip:SetOwner(row, "ANCHOR_RIGHT") on a row that shows an item: the tooltip opens just right of
-- the mouse. refresh(owner) fills it again when a modifier changes; it defaults to the row's OnEnter.
function ns.itemTipOwner(owner, refresh)
  local gt = _G.GameTooltip
  hook(gt)
  local prev = tip.active and tip.prev or gt.suppressAutomaticCompareItem
  restore()
  tip.ours = true
  gt:SetOwner(owner, "ANCHOR_CURSOR_RIGHT", 16, 0)
  tip.ours = false
  tip.prev = prev
  tip.owner = owner
  tip.refresh = refresh or (owner.GetScript and owner:GetScript("OnEnter")) or nil
  tip.active = true
  if onlyWithShift() then gt.suppressAutomaticCompareItem = true end
  tip.events:RegisterEvent("MODIFIER_STATE_CHANGED")
  return gt
end

-- A row's whole item tooltip: an item link ("item:..." or |H link) or an item ID, then fill(GameTooltip, shown) for
-- the row's own lines. Returns whether the item could be shown.
function ns.itemTooltip(owner, item, fill)
  local gt = ns.itemTipOwner(owner, function(o) ns.itemTooltip(o, item, fill) end)
  local ok = false
  if type(item) == "number" then
    ok = pcall(gt.SetItemByID, gt, item)
  elseif type(item) == "string" then
    ok = pcall(gt.SetHyperlink, gt, item)
  end
  if fill then fill(gt, ok) end
  gt:Show()
  return ok
end

-- The game's modified clicks on our list rows, as on its own item buttons: Shift + left click puts the item's link in
-- chat (it opens the chat box with the link when none is open), Ctrl + left click or Shift + right click shows it in
-- the dressing room. item: an item link ("item:..." or |H link) or an item ID. Call it first in a row's OnClick:
-- true means the click was one of these and is done; the row's own plain left and right clicks are left alone.
function ns.itemClick(item, button)
  local shift = IsShiftKeyDown and IsShiftKeyDown() or false
  local ctrl = IsControlKeyDown and IsControlKeyDown() or false
  local right = button == "RightButton"
  local chat = shift and not ctrl and not right
  local dress = (ctrl and not shift and not right) or (shift and not ctrl and right)
  if not (chat or dress) then return false end
  if not item then return true end
  -- a whole link for chat: the item's name and colour (the row's tooltip has loaded it)
  local link = type(item) == "string" and item:find("|H", 1, true) and item or nil
  if not link then
    local info = (_G.C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
    local ok, _, l = false, nil, nil
    if info then ok, _, l = pcall(info, type(item) == "number" and ("item:" .. item) or item) end
    link = ok and l or nil
  end
  if chat then
    if link and not (ChatEdit_InsertLink and ChatEdit_InsertLink(link)) and ChatFrame_OpenChat then ChatFrame_OpenChat(link) end
  elseif DressUpItemLink then
    pcall(DressUpItemLink, link or (type(item) == "number" and ("item:" .. item)) or item)
  end
  return true
end

-- Blizzard's own auction list too (user 2026-11-23: "I see my equipped item first, then off to the side the thing I'm
-- hovering"): its rows put the tooltip at the far end of the row, so the "Equipped" comparison lands nearer the mouse
-- and is read first. A tooltip owned by anything inside the auction house window opens next to the mouse like ours,
-- and (with the setting) compares only while Shift is held.
local function inAH(owner)
  local ah = _G.AuctionHouseFrame
  local f, n = owner, 0
  while ah and type(f) == "table" and n < 15 do
    if f == ah then return true end
    local ok, parent = pcall(function() return f:GetParent() end)
    f = ok and type(parent) == "table" and parent or nil
    n = n + 1
  end
  return false
end
tip.inAH = inAH

local function blizzardRow(gt, owner)
  if tip.ours or not owner or tip.active or not inAH(owner) then return end
  if gt.SetAnchorType then gt:SetAnchorType("ANCHOR_CURSOR_RIGHT", 16, 0) end
  if not onlyWithShift() then return end
  tip.prev = gt.suppressAutomaticCompareItem
  tip.owner = owner
  tip.refresh = owner.GetScript and owner:GetScript("OnEnter") or nil
  tip.active = true
  gt.suppressAutomaticCompareItem = true
  tip.events:RegisterEvent("MODIFIER_STATE_CHANGED")
end

local function hookBlizzard()
  local gt = _G.GameTooltip
  if not gt or tip.blizzardHooked or not hooksecurefunc then return end
  tip.blizzardHooked = true
  hook(gt)
  hooksecurefunc(gt, "SetOwner", blizzardRow)
end
tip.hookBlizzard = hookBlizzard
hookBlizzard()

-- Everywhere else too (bags, loot, other addons' windows): with "only while holding Shift" on, the game's own
-- "always compare items" setting (alwaysCompareItems) is switched off, so a tooltip shows the hovered item alone and
-- Shift shows what you wear. What you had is put back when the setting is turned off and at every logout (so with this
-- addon disabled the game behaves as before); the next login switches it off again.
local CMP = "alwaysCompareItems"
local function getCVar(k)
  local f = (_G.C_CVar and _G.C_CVar.GetCVar) or _G.GetCVar
  if not f then return nil end
  local ok, v = pcall(f, k)
  return ok and type(v) == "string" and v or nil
end
local function setCVar(k, v)
  local f = (_G.C_CVar and _G.C_CVar.SetCVar) or _G.SetCVar
  if f then pcall(f, k, v) end
end
function tip.applyCompare(leaving)
  local db = ns.db and ns.db()
  if not db then return end
  if leaving then
    if db.savedCompare ~= nil then setCVar(CMP, db.savedCompare) end
    return
  end
  local now = getCVar(CMP)
  if now == nil then return end
  if onlyWithShift() then
    if now ~= "0" then
      if db.savedCompare == nil then db.savedCompare = now end
      setCVar(CMP, "0")
    end
  elseif db.savedCompare ~= nil then
    setCVar(CMP, db.savedCompare)
    db.savedCompare = nil
  end
end
do
  local ev = CreateFrame("Frame")
  pcall(ev.RegisterEvent, ev, "PLAYER_LOGIN")
  pcall(ev.RegisterEvent, ev, "PLAYER_LOGOUT")
  ev:SetScript("OnEvent", function(_, e) tip.applyCompare(e == "PLAYER_LOGOUT") end)
end
