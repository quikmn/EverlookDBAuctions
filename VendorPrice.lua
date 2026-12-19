-- EverlookDB Auctions: what YOU pay at vendors. The vendor list prices we ship (ns.VENDORBUY, from EverlookDB) are
-- before discounts; the game takes reputation and other discounts off in the vendor window. So every time a vendor
-- window opens, the prices this character actually pays are written down (EverlookAuctionsCharDB.vendorPaid: per
-- item, per unit), and from them this character's usual discount (paid / list price, the middle of the last 30
-- vendor visits). An item's price for you is then:
--   seen    what you paid for it at a vendor (the cheapest of the last 30 days), exact
--   about   its list price times your usual discount, for an item you haven't seen at a vendor yet
--   list    the list price, before any vendor was seen on this character
-- ns.vendorPrice.of(id) -> each (copper), how ("seen" | "about" | "list"), the list price; nil when no vendor sells it.
local _, ns = ...
local V = {}
ns.vendorPrice = V

local KEEP = 30 * 86400
local function clock() return (GetServerTime or time)() end
local VISITS = 30

local function cdb()
  EverlookAuctionsCharDB = EverlookAuctionsCharDB or {}
  local d = EverlookAuctionsCharDB
  if type(d.vendorPaid) ~= "table" then d.vendorPaid = {} end
  if type(d.vendorRatios) ~= "table" then d.vendorRatios = {} end
  return d
end

local isSecret = issecretvalue or function() return false end
local function num(v) if type(v) == "number" and not isSecret(v) then return v end end

local function median(t)
  if #t == 0 then return nil end
  local s = {}
  for i, v in ipairs(t) do s[i] = v end
  table.sort(s)
  return s[math.floor((#s + 1) / 2)]
end

local function listPrice(id)
  local b = ns.VENDORBUY and ns.VENDORBUY[id]
  return type(b) == "number" and b > 0 and b or nil
end

-- This character's usual discount: what it pays / the list price (1 = none, 0.9 = 10% off), or nil before any visit.
function V.ratio()
  local r = median(cdb().vendorRatios)
  if r and r > 0 and r <= 1.5 then return r end
  return nil
end

function V.of(id)
  id = tonumber(id)
  local list = id and listPrice(id)
  -- no vendor without a stock limit sells it (the data's list): one seen at a vendor was a few in limited stock,
  -- not a price to count on (Coarse Blasting Powder at 44c)
  if not list then return nil end
  local d = cdb()
  local seen = d.vendorPaid[id]
  if type(seen) == "table" and seen.each and seen.t and clock() - seen.t < KEEP then
    return seen.each, "seen", list
  end
  local r = V.ratio()
  if r and r ~= 1 then return math.floor(list * r + 0.5), "about", list end
  return list, "list", list
end

-- Read the open vendor window: every item it sells for plain money.
function V.read(visit)
  if not (GetMerchantNumItems and GetMerchantItemID) then return end
  local okN, n = pcall(GetMerchantNumItems)
  n = okN and num(n) or 0
  local d, now, ratios = cdb(), clock(), {}
  for i = 1, n do
    local okI, id = pcall(GetMerchantItemID, i)
    id = okI and num(id)
    local price, stack, extended, avail
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
      local ok, info = pcall(C_MerchantFrame.GetItemInfo, i)
      if ok and type(info) == "table" then
        price, stack, extended, avail = num(info.price), num(info.stackCount), info.hasExtendedCost, num(info.numAvailable)
      end
    elseif GetMerchantItemInfo then
      local ok, _, _, p, q, n, _, _, ext = pcall(GetMerchantItemInfo, i)
      if ok then price, stack, extended, avail = num(p), num(q), ext, num(n) end
    end
    -- a few in limited stock (numAvailable 0 or more; -1 is no limit) is no price to count on
    if id and price and price > 0 and not extended and not (avail and avail >= 0) then
      local each = price / math.max(stack or 1, 1)
      local old = d.vendorPaid[id]
      if type(old) ~= "table" or not old.t or now - old.t >= KEEP or each <= old.each then
        d.vendorPaid[id] = { each = each, t = now }
      else
        old.t = now
      end
      local list = listPrice(id)
      if list then ratios[#ratios + 1] = each / list end
    end
  end
  local r = visit and median(ratios)
  if r then
    local t = d.vendorRatios
    t[#t + 1] = math.floor(r * 1000 + 0.5) / 1000
    while #t > VISITS do table.remove(t, 1) end
  end
end

local f = CreateFrame("Frame")
f:RegisterEvent("MERCHANT_SHOW")
pcall(f.RegisterEvent, f, "MERCHANT_UPDATE")
local pending
local visit = false
f:SetScript("OnEvent", function(_, e)
  -- one discount sample per vendor visit; later updates of the same window only refresh the prices
  if e == "MERCHANT_SHOW" then visit = true end
  if pending then return end
  pending = true
  C_Timer.After(0.5, function() pending = false; pcall(V.read, visit); visit = false end)
end)
