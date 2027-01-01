-- EverlookDB Auctions: a small read-only API for other addons.
--
--   local api = EverlookDBAuctionsAPI
--   if api and api.version >= 1 then
--     local low, age, qty, auctions = api.price(itemID)
--   end
--
--   api.version                           number: goes up by one whenever something is added; nothing is ever removed
--   api.price(item[, suffix[, side]])     lowest buyout per unit in copper, its age in seconds, how many are up, how
--                                         many auctions (nil when only a search saw it), and (version 3) where it is
--                                         from: "own" (this player's scans and searches) or "shared" (other players'
--                                         newest scan, from the EverlookDB App); nil when there is no price
--   api.history(item[, side])             the lowest price per day for the last 30 days, oldest first:
--                                         { { day = unix time at the start of that day (UTC), low = copper }, ... }
--                                         (own and shared scans together: the lower of the two each day)
--   api.disenchant(item)                  what disenchanting the item is worth on the auction house, in copper, an
--                                         estimate from the drop chances and today's material prices,
--                                         and how old the oldest material price is; nil when it can't be disenchanted
--                                         or a material has no price. (version 5) A third value says where the
--                                         chances are from: "players" (players' disenchants, from the Price Feed)
--                                         or "estimate" (classic-db). Version 5 also means this addon keeps the
--                                         disenchant log, your results on tooltips and /dv (DisenchantLog.lua).
--                                         (version 6) "measured": disenchants counted in vanilla (Enchantrix).
--   api.addShoppingList(name, items)      (version 2) saves a shopping list in the auction house's Shopping tab:
--                                         items = { { itemID, count }, ... }. A list with the same name is
--                                         replaced, so pushing it again updates it. Returns true and whether the list
--                                         is new, or false and why: "no name", "no items", "loading" (the game hasn't
--                                         loaded every item's name yet: call again in a moment) or "not ready" (before
--                                         the addon has loaded its saved data). Only item names and counts are saved.
--   api.addShoppingList(name, items, info) (version 9) info says where the list is from, shown on it in Shopping
--                                         lists: { why = "Tailoring skill-up 168 to 225: materials to buy",
--                                         source = "EverlookDB Crafting · Skill-up guide" }, or just the reason as
--                                         a string. Without source, the calling addon's title is used. The list
--                                         also keeps who made it (this character) and when; pushing it again
--                                         records the change (who and when) and keeps who made it first.
--                                         The plan the list comes from (version 9): each item may carry what the
--                                         plan priced one at: { itemID, count, each } (copper; or the keys itemID,
--                                         count, each, at; or planned = { count, each, at }), and info.plan =
--                                         { total = copper, n = materials,
--                                         at = when it was priced, openCmd = "/ecraft guide" } (all optional; total
--                                         defaults to the sum of count * each). Shopping lists then shows "Plan: 75g
--                                         for 8 materials, priced 01 Jan 04:58" with an Open plan button that runs
--                                         openCmd, Check prices compares the plan with the auction house now, and
--                                         Buy this list keeps count of what was spent against the plan.
--                                         A third value comes back: the name the list was saved under.
--                                         "<Profession> skill-up" with a range in info.plan.reason or info.why
--                                         ("Tailoring 150 to 230") is saved as "Tailoring 150–230 · <character>":
--                                         every character and range gets its own list, the same one sent again
--                                         updates it.
--                                         The third argument may also be the plan itself: { total, at, source,
--                                         openCmd } (then its source is the list's source).
--   api.search(text[, exact])             (version 8) searches text at the open auction house: the window goes to its
--                                         Buy page, text goes in the search box and the search runs as pressing
--                                         Search does. True when it searched; false when the auction house is closed
--                                         or text is empty. exact: text is a whole item name (Blizzard's search has
--                                         no exact mode, so the same search runs; the name's own item is among the
--                                         results).
--
--   api.mail                              (version 4) for EverlookDB Mail, the income ledger's door for the mailbox:
--     api.mail.scanned(list)              the inbox as a mail addon read it, every mail at once: a list of mails in
--                                         the shape EverlookMailClassify reads them (MailClassify.lua: sender,
--                                         subject, money, cod, exp, items, invoice, cat). Auction house mails tie to
--                                         their auctions: "sold, money waiting", "item back in the mail".
--     api.mail.taken(mail, part, slot)    something was taken from that mail just now (read before the take):
--                                         part = "money", "item" (slot = the attachment) or "all". The ledger counts
--                                         each take once, so a take this addon's own hooks also saw is not doubled.
--     api.mail.classifier()               the shared classifier (LibStub "EverlookMailClassify-1"), newest copy
--     All three return quietly (false, never an error) when the ledger is off or not loaded yet.
--
--   api.inventory                         (version 7) what every character of the account has, and where: one store
--                                         for every EverlookDB addon (Inventory.lua). Only the characters that share
--                                         this auction house (this realm and faction) are counted. Copies, as always.
--                                         With the EverlookDB Inventory addon loaded it reads from there (its own API:
--                                         EverlookInventoryAPI), and characters on your other WoW accounts count too:
--                                         their entries have other = true and account = that account's name.
--     .count(item)                        { total (your characters), mine, alts, guild (guild bank), chars = { { key,
--                                         name, class, me, total, bags, bank, mail, listed, worn } } (you first, then
--                                         the most), guilds = { { name, n } } }; nil for no item
--     .usable(item[, withAlts])           how many count for crafting and buying: bags, bank and mail (with mail on
--                                         its way from another of your characters); your alts' too unless withAlts
--                                         is false
--     .owned([withAlts])                  { [item] = n } of the same, for every item
--     .bagsOf(name, realmID)              that character's bags as last seen: { [item] = n }, or nil when unknown
--     .characters()                       { { key, name, class, me, money, at } } (you first)
--     .gold()                             gold on all of them (with what waits in their mail), and the list: { { name,
--                                         class, me, money, mail } }
--     .onChange(fn)                       fn() after the counts change (a batch of reads: never per frame)
--
-- `item` is an item ID or an item link (a link carries its random-stat version, "of the Bear", so price() then
-- looks that version up; with an ID, pass the version's suffix ID as the second argument). Prices are for the player's
-- realm and their own faction's auction house, or the one that is open right now; `side` ("Alliance", "Horde" or
-- "Neutral") picks one. Every call reads what is already saved: nothing is sent to the server, and the tables
-- returned are copies. addShoppingList is the one call that writes: it only adds or replaces a list.
local _, ns = ...

local api = { version = 9 }

local function idOf(item)
  if type(item) == "number" then return item end
  if type(item) == "string" then return tonumber(item:match("item:(%-?%d+)") or item) end
end

function api.price(item, suffix, side)
  local id = idOf(item)
  if not id then return nil end
  if type(item) == "string" and suffix == nil then
    local _, s = ns.variantOf(id, item)
    if s and s ~= 0 then suffix = s end
  end
  if suffix and suffix ~= 0 then
    local row = ns.scanRowFor(id .. ":" .. suffix, side)
    if not row or not row.low then return nil end
    return row.low, math.max(0, GetServerTime() - row.at), row.qty, row.n, row.shared and "shared" or "own"
  end
  local it = ns.itemFor(id, side)
  if not it or not it[1] then return nil end
  return it[1], math.max(0, time() - (it[4] or 0)), it[2], it[3], it.shared and "shared" or "own"
end

function api.history(item, side)
  local id = idOf(item)
  local out = {}
  if not id then return out end
  for _, d in ipairs(ns.historyFor(id, side)) do out[#out + 1] = { day = d[1] * 86400, low = d[2] } end
  return out
end

function api.disenchant(item)
  local id = idOf(item)
  if not id or not ns.disenchantValue then return nil end
  local value, age, _, source = ns.disenchantValue(id)
  if not value then return nil end
  return value, age, (source == "item" or source == "kind") and "players" or source == "measured" and "measured" or "estimate"
end

-- The addon that called: its title from its TOC ("EverlookDB Crafting"), found in the call stack; nil when unknown.
local function callerTitle()
  if not debugstack then return nil end
  local ok, stack = pcall(debugstack, 3, 8, 0)
  if not ok or type(stack) ~= "string" then return nil end
  for folder in stack:gmatch("[Aa][Dd][Dd][Oo][Nn][Ss][/\\]([^/\\]+)[/\\]") do
    if folder ~= "EverlookDBAuctions" then
      local get = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
      local okT, title = pcall(get or function() end, folder, "Title")
      title = okT and type(title) == "string" and title:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") or nil
      return (title and title ~= "") and title or folder
    end
  end
end
api._callerTitle = callerTitle   -- for the tests

-- The name a list from another addon is saved under. "<Profession> skill-up" (EverlookDB Crafting's guide and planner)
-- with a range in its plan or reason becomes "Tailoring 150–230 · Why": each character and range its own list, and the
-- same plan sent again updates that list. Other names are kept as sent.
local function listName(name, info)
  if type(name) ~= "string" then return name end
  local prof = name:match("^%s*(.-) [Ss]kill%-up%s*$")
  if not prof or prof == "" then return name end
  local p = type(info.plan) == "table" and info.plan or {}
  local a, b = tostring(p.reason or ""):match("(%d+) to (%d+)")
  if not a then a, b = tostring(info.why or ""):match("(%d+) to (%d+)") end
  local O = ns.listOrigin
  if not a or not O then return name end
  return ("%s %d\226\128\147%d \194\183 %s"):format(prof, tonumber(a), tonumber(b), O.who(O.me()))
end
api._listName = listName   -- for the tests

function api.addShoppingList(name, items, info)
  local d = ns.db and ns.db()
  if type(d) ~= "table" or not ns.recipeList then return false, "not ready" end
  d.lists = d.lists or {}
  info = ns.listOrigin and ns.listOrigin.info(info) or {}
  -- the plan itself as the third argument ({ total, at, source, openCmd }, as EverlookDB Crafting sends it)
  if info.plan == nil and (info.total ~= nil or info.openCmd ~= nil) then
    info = { why = info.why or info.reason, source = info.source, plan = info }
  end
  info = { why = info.why, source = info.source or callerTitle() or "Another addon", plan = info.plan }
  name = listName(name, info)
  local l, why, index = ns.recipeList.saveCounts(d.lists, name, items, function(id)
    local okName, n = pcall(C_Item.GetItemNameByID, id)
    if not (okName and n) and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
    return okName and n or nil
  end, info)
  if not l then return false, why end
  -- Shopping lists picks it and flashes its row when the window is open, else just refreshes
  if ns.shoppingAdded then pcall(ns.shoppingAdded, l, index)
  elseif ns.shoppingRefresh then pcall(ns.shoppingRefresh) end
  return true, why and true or false, l.name
end

-- version 8: a search at the open auction house, as the player would type it (AHQuery.lua's showInBlizzard runs it)
function api.search(text, exact)
  if type(text) ~= "string" then return false end
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  local D, Q = ns.ahDock, ns.ahq
  if text == "" or not (D and D.ahOpen() and Q and Q.showInBlizzard) then return false end
  local a = ns.app
  if D.docked then
    if a and a.current ~= "buy" and a.sections and a.sections.buy then pcall(a.ShowSection, a, "buy") end
  else
    D.showBlizzard("buy")
  end
  Q.showInBlizzard(text)
  return true
end

-- version 4: the mailbox's door into the income ledger (LedgerWatch.lua does the work)
local function ledgerApi() return ns.ledger and ns.ledger.api end
api.mail = setmetatable({}, {
  __index = {
    version = 1,
    scanned = function(list) local a = ledgerApi(); return a and a.scanned(list) or false end,
    taken = function(m, part, slot) local a = ledgerApi(); return a and a.taken(m, part, slot) or false end,
    classifier = function() return (LibStub and LibStub("EverlookMailClassify-1", true)) end,
  },
  __newindex = function() error("EverlookDBAuctionsAPI.mail is read-only", 2) end,
  __metatable = false,
})

-- version 7: the inventory of your characters (Inventory.lua does the work)
local function copy(t)
  if type(t) ~= "table" then return t end
  local o = {}
  for k, v in pairs(t) do o[k] = copy(v) end
  return o
end
local function inv() return ns.inventory and ns.inventory.store() and ns.inventory or nil end
api.inventory = setmetatable({}, {
  __index = {
    version = 1,
    count = function(item) local I = inv(); local id = idOf(item); return I and id and copy(I.count(id)) or nil end,
    usable = function(item, withAlts) local I = inv(); local id = idOf(item); return I and id and I.usable(id, withAlts) or 0 end,
    owned = function(withAlts) local I = inv(); return I and I.owned(withAlts) or {} end,
    bagsOf = function(name, realmID)
      local I = inv()
      local key = I and I.keyOf(name, nil, realmID)
      local rec = key and I.store().chars[key]
      if type(rec) ~= "table" or not rec.bagsAt and not rec.bags then return nil end
      return copy(rec.bags or {})
    end,
    characters = function()
      local I = inv()
      local out = {}
      for _, c in ipairs(I and I.chars() or {}) do
        out[#out + 1] = { key = c.key, name = c.rec.name, class = c.rec.class, me = c.me, money = c.rec.money, at = c.rec.at }
      end
      return out
    end,
    gold = function() local I = inv(); if not I then return 0, {} end; local t, l = I.gold(); return t, copy(l) end,
    onChange = function(fn) if ns.inventory then ns.inventory.onChange(fn) end end,
  },
  __newindex = function() error("EverlookDBAuctionsAPI.inventory is read-only", 2) end,
  __metatable = false,
})

-- Read-only: writes to the table are refused, so one addon can't break it for another.
EverlookDBAuctionsAPI = setmetatable({}, {
  __index = api,
  __newindex = function() error("EverlookDBAuctionsAPI is read-only", 2) end,
  __metatable = false,
})
