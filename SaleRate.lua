-- EverlookDB Auctions: how fast an item sells on your auction house, from the auctions EverlookDB players posted there
-- in the last 30 days. The Price Feed addon (EverlookDBAuctions_Shared, filled by the EverlookDB App) may carry it as
-- SaleRates.lua:
--   EverlookDB_SaleRates = { v = 1, updated = <unix>, days = 30, houses = { [server key] = { realm, realmID, side,
--     items = { [itemID] = "sold per day,share sold 0-1,typical seconds to sell,typical price,auctions" } } } }
-- (an unknown field is empty). The site shows a house and item only when several players' auctions of it ended
-- there. It is a file on disk anyone could edit: everything is checked, and a missing or broken file is the same as
-- none. Shown as one short line in the item tooltip (under the auction house price) and in Quick sell.
local _, ns = ...

local R = {}
ns.saleRate = R

local SIDES = { Alliance = true, Horde = true, Neutral = true }
local houses   -- "realm-side" -> items, read once

local function load()
  if houses then return houses end
  houses = {}
  local d = rawget(_G, "EverlookDB_SaleRates")
  if type(d) ~= "table" or d.v ~= 1 or type(d.houses) ~= "table" then return houses end
  for _, h in pairs(d.houses) do
    if type(h) == "table" and type(h.realm) == "string" and h.realm ~= "" and SIDES[h.side] and type(h.items) == "table" then
      houses[h.realm .. "-" .. h.side] = h.items
    end
  end
  return houses
end

local function plain(x, hi)
  return type(x) == "number" and x == x and x >= 0 and x <= hi and x or nil
end

-- An item's numbers on a house ("realm-side"): { perDay, share (0-1), secs, price, n }, or nil.
function R.get(hk, id)
  if type(hk) ~= "string" or type(id) ~= "number" then return nil end
  local items = load()[hk]
  local text = items and items[id]
  if type(text) ~= "string" or #text > 80 then return nil end
  local a, b, c, d, e = text:match("^([%d%.]+),([%d%.]+),(%d*),(%d*),(%d+)$")
  local perDay, share, n = plain(tonumber(a), 1e6), plain(tonumber(b), 1), plain(tonumber(e), 1e9)
  if not (perDay and share and n and n >= 1) then return nil end
  return { perDay = perDay, share = share, secs = plain(tonumber(c), 7 * 86400), price = plain(tonumber(d), 99999999999), n = n }
end

local function short(x)
  if x >= 10 then return tostring(math.floor(x + 0.5)) end
  local s = ("%.1f"):format(x)
  return (s:gsub("%.0$", ""))
end

-- "Sells ~40/day · 70% of posts sell"; a slow one per week.
function R.text(r)
  if type(r) ~= "table" then return nil end
  local pace
  if r.perDay >= 1 then
    pace = "Sells ~" .. short(r.perDay) .. "/day"
  elseif r.perDay * 7 >= 0.5 then
    pace = "Sells ~" .. short(r.perDay * 7) .. "/week"
  else
    pace = "Rarely sells"
  end
  return pace .. " · " .. math.floor(r.share * 100 + 0.5) .. "% of posts sell"
end

-- The line for an item on a house, or nil.
function R.line(hk, id)
  return R.text(R.get(hk, id))
end

function R.reset() houses = nil end
