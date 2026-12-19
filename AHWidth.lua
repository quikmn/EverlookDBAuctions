-- How wide Blizzard's auction house window is. Wider gives the Name column the room (the other columns keep their
-- width), so long names like "Formula: Enchant 2H Weapon - Major Intellect" fit. Only the window's width changes:
-- the auction house keeps doing everything underneath. The setting is ahwidth (/eah ahwidth 1100).
local _, ns = ...

local W = {}
ns.ahWidth = W
W.DEFAULT, W.MIN, W.MAX = 1000, 800, 1500
local gameWidth -- the window's own width, before we change it

local function db() return ns.db and ns.db() or {} end

function W.get()
  local v = tonumber(db().ahWidth)
  if not v then return W.DEFAULT end
  return math.max(W.MIN, math.min(W.MAX, v))
end

function W.apply()
  local f = AuctionHouseFrame
  if not f or (InCombatLockdown and InCombatLockdown()) then return end
  gameWidth = gameWidth or f:GetWidth()
  -- the main window's menu inside the auction house adds its width (AHDock.lua): Blizzard's lists keep theirs
  local extra = ns.ahDock and ns.ahDock.extraWidth() or 0
  local w = math.max(W.get(), gameWidth or 0) + extra
  if math.abs((f:GetWidth() or 0) - w) >= 1 then
    f:SetWidth(w)
    if f:IsShown() and UpdateUIPanelPositions then pcall(UpdateUIPanelPositions, f) end
  end
end

function W.set(v)
  db().ahWidth = math.max(W.MIN, math.min(W.MAX, math.floor((tonumber(v) or W.DEFAULT) + 0.5)))
  W.apply()
end

local hooked
local ev = CreateFrame("Frame")
ev:RegisterEvent("AUCTION_HOUSE_SHOW")
ev:SetScript("OnEvent", function()
  if not hooked and AuctionHouseFrame then
    hooked = true
    AuctionHouseFrame:HookScript("OnShow", W.apply)
  end
  W.apply()
end)
