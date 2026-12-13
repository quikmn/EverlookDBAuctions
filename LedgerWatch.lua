-- EverlookDB Auctions: feeds the income ledger (Ledger.lua) from the game.
--   Posting: hooks on C_AuctionHouse.PostItem / PostCommodity / ConfirmPost* (whatever window posts: Quick sell,
--     Blizzard's Sell tab, another addon), one record per AUCTION_HOUSE_AUCTION_CREATED, the deposit from the auction
--     house's own calculation (or the money it took).
--   Outcomes: AUCTION_CANCELED after a CancelAuction call, the sale notification (Celebrate.lua passes its auction id),
--     the owned-auctions list (Purchases.noteOwned, every visit), and the mail: a scan at MAIL_SHOW / MAIL_INBOX_UPDATE
--     ties each auction house mail to its record; taking money or items (TakeInboxMoney, TakeInboxItem,
--     AutoLootMailItem: Blizzard's Open All, a click, EverlookDB Mail or any mail addon) ticks it off.
--   Other money: CHAT_MSG_MONEY (looted coins, through LootCards.lua and Purchases.noteLoot), money gained while a
--     merchant window is open (vendor sales), QUEST_TURNED_IN's money. Money spent while a merchant window is open
--     (a repair after Repair All or with the repair cursor, else a vendor buy) or a trainer window is open (training).
--     Money that lands just after a merchant or trainer window closed still counts when its sign fits (a sale brings
--     gold, training costs it), for W.GRACE seconds (idea from DarhangeR's Accountant_Classic, MIT). Flights (the
--     TakeTaxiNode call, written when exactly that cost leaves), postage (the SendMail call, written on
--     MAIL_SEND_SUCCESS) and gold a player gives you in a trade (written on "Trade complete") are hook-then-confirm,
--     as Journalator does it (MIT; our own code).
--   The gold check: per visit to the auction house or the mailbox, the change in gold against what was booked in that
--     time (Ledger.lua, L.auditAdd / L.audit).
-- Every game read is in pcall. db.logIncome = false (Settings > Logging) stops it all.
local _, ns = ...
local L = ns.ledger
local W = {}
L.watch = W

local AH = C_AuctionHouse or {}

function L.classifier() return (LibStub and LibStub("EverlookMailClassify-1", true)) end

local function okv(v)
  if v == nil or (issecretvalue and issecretvalue(v)) then return nil end
  return v
end
local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  local okCall, a, b, c = pcall(fn, ...)
  if okCall then return okv(a), okv(b), okv(c) end
end

local function db() return ns.db and ns.db() end
function L.get()
  local d = db()
  if not d or d.logIncome == false then return nil end
  return L.store(d)
end
local function charDB()
  EverlookAuctionsCharDB = EverlookAuctionsCharDB or {}
  return EverlookAuctionsCharDB
end

local me = {}   -- this character: ch (fingerprint of the GUID), fp (fingerprint of the name)
function L.ch()
  if me.ch then return me.ch end
  local C = L.classifier()
  local g = try(UnitGUID, "player")
  if C and type(g) == "string" and g ~= "" then me.ch = "c" .. C.hash(g) end
  return me.ch
end
local function house() return ns.house and ns.house() end

-- Your own characters, known by a fingerprint of their names (each one adds itself when it logs in), and EverlookDB
-- Mail's alt list when it is loaded.
function L.isAlt(name)
  if type(name) ~= "string" or name == "" then return false end
  local mail = rawget(_G, "EverlookDBMailAPI")
  if type(mail) == "table" and type(mail.isAlt) == "function" then
    local okA, yes = pcall(mail.isAlt, name)
    if okA and yes then return true end
  end
  local s, C = L.get(), L.classifier()
  local short = C and C.shortName(name)
  return (s and C and short and s.alts[C.hash(short)] and short ~= me.name) and true or false
end

local function refresh()
  if ns.purchases and ns.purchases.refresh then pcall(ns.purchases.refresh) end
end

---------------------------------------------------------------------------------------------------------------------
-- Posting

-- Posts in flight, oldest first: one per post call, taken off by AUCTION_HOUSE_AUCTION_CREATED (or a post error),
-- so a second post made before the first one's answer can't take its place (as BeanCounter's pending-post list).
-- Each: { item, name, link, dur, left (auctions still to come), q, unit, bid, buy, dep, money, at }.
local posts = {}
W.posts = posts
W.POST_WAIT = 60   -- seconds a post waits for its answer

local function itemOf(loc)
  if not loc or not C_Item then return nil end
  local id = try(C_Item.GetItemID, loc)
  local link = try(C_Item.GetItemLink, loc)
  local name = try(C_Item.GetItemName, loc) or (type(link) == "string" and link:match("%[(.-)%]")) or (id and try(C_Item.GetItemNameByID, id))
  return id, name, link
end

local function startPost(commodity, loc, dur, qty, bid, price, confirm)
  if not L.get() then return end
  local id, name, link = itemOf(loc)
  qty = tonumber(okv(qty)) or 1
  dur = tonumber(okv(dur))
  local dep
  if commodity then dep = id and try(AH.CalculateCommodityDeposit, id, dur, qty)
  else dep = try(AH.CalculateItemDeposit, loc, dur, qty) end
  price, bid = tonumber(okv(price)), tonumber(okv(bid))
  local p = { item = id, name = name, dur = dur, at = GetTime and GetTime() or 0, money = try(GetMoney),
    dep = tonumber(dep) }
  -- only a link that says more than the id (random stats: "of the Bear")
  if type(link) == "string" and link:match("|Hitem:%d+:[^|]*[1-9]") then p.link = link:match("|c%x+|Hitem:.-|h|r") or link end
  if commodity then
    p.left, p.q, p.unit = 1, qty, price
    p.buy = price and price * qty or nil
  else
    -- one auction per item (Blizzard's Sell tab and Quick sell alike); the buyout is per auction
    p.left, p.q, p.unit, p.buy, p.bid = qty, 1, price, price, bid
    if p.dep and qty > 1 then p.dep = math.floor(p.dep / qty + 0.5) end
  end
  -- a post that needed confirming is told twice (PostItem, then ConfirmPostItem after the dialog): one post
  local last = posts[#posts]
  if confirm and last and last.item == p.item and not last.got then
    posts[#posts] = p
    return
  end
  posts[#posts + 1] = p
end
W.startPost = startPost

for _, fn in ipairs({ "PostItem", "ConfirmPostItem" }) do
  if type(AH[fn]) == "function" then
    local confirm = fn:find("^Confirm") and true or false
    hooksecurefunc(AH, fn, function(loc, dur, qty, bid, buyout) pcall(startPost, false, loc, dur, qty, bid, buyout, confirm) end)
  end
end
for _, fn in ipairs({ "PostCommodity", "ConfirmPostCommodity" }) do
  if type(AH[fn]) == "function" then
    local confirm = fn:find("^Confirm") and true or false
    hooksecurefunc(AH, fn, function(loc, dur, qty, unit) pcall(startPost, true, loc, dur, qty, nil, unit, confirm) end)
  end
end

-- The oldest post still waiting. Posts older than W.POST_WAIT go, and so does one that never had an answer while a
-- newer post came more than 5 seconds after it (a confirmation dialog said no: it was never sent).
local function firstPost()
  local t = GetTime and GetTime() or 0
  while posts[1] and (t - (posts[1].at or 0) > W.POST_WAIT
      or (not posts[1].got and posts[2] and (posts[2].at or 0) - (posts[1].at or 0) > 5)) do
    table.remove(posts, 1)
  end
  return posts[1]
end

local function created(aid)
  local s = L.get()
  local p = firstPost()
  if not (p and s) then return end
  local dep = p.dep
  if not dep and p.money and #posts == 1 then
    local now = try(GetMoney)
    if now and p.money - now > 0 then dep = p.money - now end
  end
  L.post(s, { item = p.item, name = p.name, link = p.link, q = p.q, unit = p.unit, bid = p.bid, buy = p.buy,
    dur = p.dur, dep = dep, aid = okv(aid), ch = L.ch(), h = house() })
  if dep and W.expect then W.expect(-dep) end
  p.got = true
  p.left = (p.left or 1) - 1
  if p.left <= 0 then table.remove(posts, 1) end
  refresh()
end
W.created = created

-- The auction house refused a post: the oldest one waiting goes.
local function postError()
  if firstPost() then table.remove(posts, 1) end
end
W.postError = postError

-- Cancelling: the id asked for, then the auction house's answer.
local cancelAsk
if type(AH.CancelAuction) == "function" then
  hooksecurefunc(AH, "CancelAuction", function(aid) cancelAsk = { aid = okv(aid), at = GetTime and GetTime() or 0 } end)
end
local function cancelled(aid)
  local s = L.get()
  if not s then return end
  aid = okv(aid)
  if (not aid or aid == 0) and cancelAsk and GetTime and GetTime() - cancelAsk.at < 30 then aid = cancelAsk.aid end
  cancelAsk = nil
  if aid then L.cancelled(s, { aid = aid, ch = L.ch(), h = house() }) end
  refresh()
end
W.cancelled = cancelled

-- A sale the game told about (Celebrate.lua): by auction id when the notification has one, else by name.
function W.sold(name, est, count, aid)
  local s = L.get()
  if not s then return nil end
  local id
  if type(name) == "string" and name ~= "" and name ~= "An auction" then
    local okId, x = pcall(C_Item.GetItemInfoInstant, name)
    id = okId and type(x) == "number" and x or nil
  else
    name = nil
  end
  local r = L.sold(s, { aid = okv(aid), name = name, item = id, est = est, q = count, ch = L.ch(), h = house(),
    cut = ns.ahCut and ns.ahCut() or 0.05 })
  refresh()
  return r
end

-- Your auctions as the auction house listed them (Purchases.noteOwned, from Sell.lua's readOwned).
function W.owned(owned)
  local s = L.get()
  if not s then return end
  L.reconcile(s, owned, L.ch(), house())
end

---------------------------------------------------------------------------------------------------------------------
-- Mail

-- buyer names go to this character's own file, never the account file
local function keepBuyer(r)
  if r and r.buyer then
    local c = charDB()
    c.buyers = c.buyers or {}
    c.buyers[r.id] = r.buyer
    r.buyer = nil
  end
end
function L.buyerOf(r)
  local c = charDB()
  return r and c.buyers and c.buyers[r.id] or nil
end

-- How many mails the inbox holds in all (the second count: more than the 50 shown), nil when it can't be read.
local function inboxTotal()
  if type(GetInboxNumItems) ~= "function" then return nil end
  local okN, shown, total = pcall(GetInboxNumItems)
  if not okN then return nil end
  return tonumber(okv(total)) or tonumber(okv(shown))
end
W.inboxTotal = inboxTotal

function W.seen(list)
  local s = L.get()
  if not s or type(list) ~= "table" then return end
  local okS, touched = pcall(L.scanInbox, s, list, L.ch(), house())
  if okS then
    for _, r in ipairs(touched) do keepBuyer(r) end
  else
    L.fault(s, "mail scan", touched)
  end
  refresh()
end

local scanQueued
function W.scan()
  local C = L.classifier()
  if not (C and L.get()) then return end
  W.scanTotal = inboxTotal()
  local list = C.scan(L.isAlt)
  if W.keepTakes then pcall(W.keepTakes, list) end
  W.seen(list)
end
local function queueScan()
  if scanQueued then return end
  scanQueued = true
  local function go() scanQueued = nil; pcall(W.scan) end
  if C_Timer and C_Timer.After then C_Timer.After(0.3, go) else go() end
end

-- The same take told twice: by our hook and EverlookDB Mail's API, or a mail addon trying again before the server
-- answered. Keyed to the inbox entry: the same index, the same mail (everything that tells mails apart, with what is
-- still in it), the same part and attachment, while the inbox still holds as many mails. Taking one mail removes it
-- (or changes what is in it), so the next take of a look-alike mail is never mistaken for a repeat.
local recent = {}
W.REPEAT_SECS = 30
-- the mail as it is now (what tells it apart and what is still in it)
local function mailNow(m)
  local C = L.classifier()
  return table.concat({ C and C.key(m) or tostring(m.subject), tostring(m.money or 0), tostring(m.cod or 0),
    tostring(m.itemCount or (m.items and #m.items) or 0) }, "|")
end
function W.repeated(m, part, slot)
  local t = GetTime and GetTime() or 0
  local mk, total = mailNow(m), inboxTotal()
  local key = mk .. "|" .. tostring(part) .. "|" .. tostring(slot or "")
  local idx = tonumber(m.index)
  for i = #recent, 1, -1 do
    local g = recent[i]
    if t - g.at > W.REPEAT_SECS then
      table.remove(recent, i)
    elseif g.key == key and g.total == total and (not g.idx or not idx or g.idx == idx) then
      return true
    end
  end
  recent[#recent + 1] = { key = key, mk = mk, total = total, idx = idx, at = t }
  if #recent > 50 then table.remove(recent, 1) end
  return false
end
-- After a scan: a take whose mail the inbox no longer holds as it was is over (the next look-alike is a new take).
function W.keepTakes(list)
  local there = {}
  for _, m in ipairs(list) do
    if type(m) == "table" then there[mailNow(m)] = true end
  end
  for i = #recent, 1, -1 do
    if not there[recent[i].mk] then table.remove(recent, i) end
  end
end
function W.forgetTakes() recent = {} end

-- What was taken: read the mail as it is taken (the server hasn't removed anything yet).
function W.took(m, part, slot)
  local s = L.get()
  if not s or type(m) ~= "table" or not m.cat then return end
  if W.repeated(m, part, slot) then return end
  -- the inbox changed since the last scan (a mail went or came): count the look-alikes again first
  if m.index and W.scanTotal ~= nil and inboxTotal() ~= W.scanTotal then pcall(W.scan) end
  local ch, h = L.ch(), house()
  if part == "money" or part == "all" then
    if (m.money or 0) > 0 then
      local okT, out, moved = pcall(L.mailTaken, s, m, "money", nil, ch, h)
      if not okT then L.fault(s, "mail take", out)
      elseif out and moved and W.expect then W.expect(moved) end
    end
  end
  if part == "item" or part == "all" then
    if (m.itemCount or 0) > 0 or (m.items and #m.items > 0) then
      local okT, _, moved, won = pcall(L.mailTaken, s, m, "item", part == "item" and slot or nil, ch, h)
      if not okT then
        L.fault(s, "mail take", _)
      else
        if moved and W.expect then W.expect(moved) end
        -- once per mail (a mail is taken in several calls: each stack, Open All, a mail addon trying again); when the
        -- purchase can't be written yet (the item not readable), the next take of that mail tries again
        if won and ns.purchases and ns.purchases.noteWon then
          local okW, noted = pcall(ns.purchases.noteWon, m)
          if not (okW and noted ~= false) then L.wonNotNoted(s, m) end
        end
      end
    end
  end
  local e = L.mailEntry(s, m)
  if e and type(e.recs) == "table" then
    for _, id in ipairs(e.recs) do keepBuyer(L.byId(s, id)) end
  end
  refresh()
end

local function takeHook(part)
  return function(i, slot)
    local C = L.classifier()
    if not (C and L.get()) then return end
    local m = C.read(okv(i), L.isAlt)
    if m then W.took(m, part, okv(slot)) end
  end
end
for name, part in pairs({ TakeInboxMoney = "money", TakeInboxItem = "item", AutoLootMailItem = "all" }) do
  if type(_G[name]) == "function" then hooksecurefunc(name, takeHook(part)) end
end
W.takeHook = takeHook

---------------------------------------------------------------------------------------------------------------------
-- Other money: loot (Purchases.noteLoot), vendor sales, quests

function L.note(cat, c, extra)
  local s = L.get()
  if not s then return nil end
  extra = extra or {}
  extra.ch, extra.h = extra.ch or L.ch(), extra.h or house()
  local e = L.addMoney(s, cat, c, extra)
  if e then refresh() end
  return e
end

-- Money spent at a merchant: a repair (Repair All a moment ago, or the repair cursor is up) or a vendor buy.
local repairAt
if type(rawget(_G, "RepairAllItems")) == "function" then
  hooksecurefunc("RepairAllItems", function(guild)
    if not okv(guild) then repairAt = GetTime and GetTime() or 0 end
  end)
end
function W.merchantCost()
  local t = GetTime and GetTime() or 0
  if repairAt and t - repairAt < 5 then repairAt = nil; return "repair" end
  if try(rawget(_G, "InRepairMode")) then return "repair" end
  return "vendorbuy"
end

---------------------------------------------------------------------------------------------------------------------
-- Flights, postage, trades: the cost (or the gold) from the game when the call is made, written once the game
-- confirms it (idea from Journalator, MIT, Copyright (c) 2021-2023 plusmouse; our own code).

local taxi   -- { cost, money (before), at }
function W.taxiTaken(slot)
  local cost = tonumber(try(rawget(_G, "TaxiNodeCost"), okv(slot)))
  if cost and cost > 0 then taxi = { cost = cost, money = try(GetMoney), at = GetTime and GetTime() or 0 } end
end
if type(rawget(_G, "TakeTaxiNode")) == "function" then
  hooksecurefunc("TakeTaxiNode", function(slot) pcall(W.taxiTaken, slot) end)
end

local sending   -- { postage, money }
function W.mailSending()
  local money = tonumber(try(rawget(_G, "GetSendMailMoney"))) or 0
  local price = tonumber(try(rawget(_G, "GetSendMailPrice"))) or 0
  -- the price the game asks includes the gold sent with it (as Journalator reads it); needs an in-game check
  local postage = price > money and price - money or price
  sending = { postage = postage, money = money }
end
if type(rawget(_G, "SendMail")) == "function" then
  hooksecurefunc("SendMail", function() pcall(W.mailSending) end)
end
local function mailSent()
  local m = sending
  sending = nil
  if not m then return end
  if m.postage > 0 then L.note("postage", m.postage) end
  if W.expect then W.expect(-(m.postage + m.money)) end
end

local trade   -- { inMoney, outMoney, alt }
local function tradeRead()
  if not trade then return end
  trade.inMoney = tonumber(try(rawget(_G, "GetTargetTradeMoney"))) or trade.inMoney or 0
  trade.outMoney = tonumber(try(rawget(_G, "GetPlayerTradeMoney"))) or trade.outMoney or 0
end
function W.tradeShow()
  local name = try(UnitName, "NPC")
  trade = { inMoney = 0, outMoney = 0, alt = L.isAlt(name) }
  tradeRead()
end
function W.tradeDone(msg)
  if not trade then return end
  if msg == (rawget(_G, "ERR_TRADE_COMPLETE") or "Trade complete.") then
    tradeRead()
    if trade.inMoney > 0 then L.note(trade.alt and "alt" or "player", trade.inMoney, { via = "trade" }) end
    trade = nil
  elseif msg == (rawget(_G, "ERR_TRADE_CANCELLED") or "Trade cancelled.") then
    trade = nil
  end
end

---------------------------------------------------------------------------------------------------------------------
-- The gold check: one visit to the auction house or the mailbox, its gold before and after against what was booked
-- (W.expect: mail money taken, C.O.D. paid, purchases, bids, deposits of new posts, postage and gold sent). The visit
-- ends W.AUDIT_GRACE seconds after its window closed, so late money still counts.

W.AUDIT_GRACE = 4
W.VISIT_MAX = 30 * 60   -- a visit that never saw its window close (the event missing) is not measured after this
local visit
local function endVisit(v)
  if not v or visit ~= v then return end
  visit = nil
  local now = try(GetMoney)
  local s = L.get()
  local long = time and (time() - (v.t or 0)) > W.VISIT_MAX
  if s and v.money and now and not long then
    L.auditAdd(s, { kind = v.kind, t = v.t, change = now - v.money, booked = v.booked })
  end
end
-- Another window opened (a merchant, a trainer, a trade): an open visit ends here, whatever its close event did.
function W.visitCut()
  if visit then endVisit(visit) end
end
function W.visitStart(kind)
  if visit then endVisit(visit) end
  local money = try(GetMoney)
  if not money then return end
  visit = { kind = kind, money = money, booked = 0, t = time and time() or 0 }
end
function W.visitEnd(kind)
  local v = visit
  if not v or v.kind ~= kind or v.closing then return end
  v.closing = true
  local function go() pcall(endVisit, v) end
  if C_Timer and C_Timer.After then C_Timer.After(W.AUDIT_GRACE, go) else go() end
end
-- Gold that moved with something booked: + in, - out.
function W.expect(delta)
  delta = tonumber(delta)
  if visit and delta then visit.booked = visit.booked + delta end
end
function W.visit() return visit end

---------------------------------------------------------------------------------------------------------------------
-- Money events

W.GRACE = 2   -- seconds after a merchant or trainer window closed in which its money still counts
local atMerchant, lastMoney, atTrainer, trainerMoney
local grace   -- { kind = "merchant"|"trainer", money (before), at }

local function onMoney()
  local m = try(GetMoney)
  if not m then return end
  local t = GetTime and GetTime() or 0
  if taxi and t - taxi.at > 30 then taxi = nil end
  if taxi and taxi.money and taxi.money - m == taxi.cost then
    L.note("taxi", taxi.cost)
    taxi = nil
    if atMerchant then lastMoney = m elseif atTrainer then trainerMoney = m end
    return
  end
  if atMerchant then
    if lastMoney and m > lastMoney then L.note("vendor", m - lastMoney)
    elseif lastMoney and m < lastMoney then L.note(W.merchantCost(), lastMoney - m) end
    lastMoney = m
  elseif atTrainer then
    if trainerMoney and m < trainerMoney then L.note("training", trainerMoney - m) end
    trainerMoney = m
  elseif grace and grace.money and t - grace.at <= W.GRACE then
    -- just after closing: only when the sign fits (a sale brings gold, training costs it)
    local diff = m - grace.money
    if grace.kind == "merchant" and diff > 0 then L.note("vendor", diff)
    elseif grace.kind == "trainer" and diff < 0 then L.note("training", -diff) end
    if diff ~= 0 then grace = nil end
  end
end
W.onMoney = onMoney

local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_CANCELED", "AUCTION_HOUSE_POST_ERROR",
    "MAIL_SHOW", "MAIL_INBOX_UPDATE", "MERCHANT_SHOW", "MERCHANT_CLOSED", "PLAYER_MONEY", "QUEST_TURNED_IN",
    "TRAINER_SHOW", "TRAINER_CLOSED", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "MAIL_CLOSED",
    "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "MAIL_SEND_SUCCESS", "MAIL_FAILED", "TRADE_SHOW", "TRADE_MONEY_CHANGED",
    "TRADE_ACCEPT_UPDATE", "UI_INFO_MESSAGE" }) do
  pcall(ev.RegisterEvent, ev, e)
end
-- the window types of PLAYER_INTERACTION_MANAGER_FRAME_HIDE (MAIL_CLOSED no longer fires on some clients)
local function interaction(name, fallback)
  local E = rawget(_G, "Enum")
  local t = E and E.PlayerInteractionType
  return t and t[name] or fallback
end
ev:SetScript("OnEvent", function(_, e, a1, a2, a3)
  if e == "AUCTION_HOUSE_AUCTION_CREATED" then pcall(created, a1)
  elseif e == "AUCTION_HOUSE_POST_ERROR" then pcall(postError)
  elseif e == "AUCTION_CANCELED" then pcall(cancelled, a1)
  elseif e == "MAIL_SHOW" then pcall(W.visitStart, "mail"); queueScan()
  elseif e == "MAIL_INBOX_UPDATE" then queueScan()
  elseif e == "MAIL_CLOSED" then pcall(W.visitEnd, "mail")
  elseif e == "AUCTION_HOUSE_SHOW" then pcall(W.visitStart, "ah")
  elseif e == "AUCTION_HOUSE_CLOSED" then pcall(W.visitEnd, "ah")
  elseif e == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
    local kind = okv(a1)
    if kind ~= nil and kind == interaction("MailInfo", 17) then pcall(W.visitEnd, "mail")
    elseif kind ~= nil and kind == interaction("Auctioneer", 21) then pcall(W.visitEnd, "ah") end
  elseif e == "MERCHANT_SHOW" then pcall(W.visitCut); atMerchant, lastMoney, grace = true, try(GetMoney), nil
  elseif e == "MERCHANT_CLOSED" then
    if atMerchant then grace = { kind = "merchant", money = lastMoney, at = GetTime and GetTime() or 0 } end
    atMerchant, lastMoney = nil, nil
  elseif e == "TRAINER_SHOW" then pcall(W.visitCut); atTrainer, trainerMoney, grace = true, try(GetMoney), nil
  elseif e == "TRAINER_CLOSED" then
    if atTrainer then grace = { kind = "trainer", money = trainerMoney, at = GetTime and GetTime() or 0 } end
    atTrainer, trainerMoney = nil, nil
  elseif e == "PLAYER_MONEY" then pcall(onMoney)
  elseif e == "MAIL_SEND_SUCCESS" then pcall(mailSent)
  elseif e == "MAIL_FAILED" then sending = nil
  elseif e == "TRADE_SHOW" then pcall(W.visitCut); pcall(W.tradeShow)
  elseif e == "TRADE_MONEY_CHANGED" or e == "TRADE_ACCEPT_UPDATE" then pcall(tradeRead)
  elseif e == "UI_INFO_MESSAGE" then pcall(W.tradeDone, okv(a2))
  elseif e == "QUEST_TURNED_IN" then
    local c = tonumber(okv(a3))
    if c and c > 0 then L.note("quest", c, { quest = tonumber(okv(a1)) }) end
  elseif e == "PLAYER_LOGIN" then
    pcall(W.login)
  end
end)

-- At login: this character's fingerprints, a check of the saved ledger, the one-time moves of the old AH log, a tidy
-- up. Each step on its own: one that fails is counted (/eah status) and the others still run.
function W.login()
  local s, C = L.get(), L.classifier()
  if not s then return end
  local function step(name, fn, ...)
    local okS, err = pcall(fn, ...)
    if not okS then L.fault(s, name, err) end
  end
  step("name", function()
    local name = try(UnitName, "player")
    if C and type(name) == "string" and name ~= "" then
      me.name = name
      s.alts[C.hash(name)] = true
    end
  end)
  step("verify", L.verify, s)
  step("migrate", L.migrate, db(), s)
  local ch = L.ch()
  if ch then
    step("migrate for sale", L.migrateForSale, s, charDB().forSale, ch)
    step("migrate loot", L.migrateLoot, s, charDB().looted, ch)
  end
  step("prune", L.prune, s)
  step("tick", L.tick, s)
end

-- For EverlookDB Mail (API.lua, EverlookDBAuctionsAPI.mail): its scan of the inbox and what it took. Our own hooks see
-- the same takes; one take counts once.
L.api = {
  version = 1,
  scanned = function(list) local okS = pcall(W.seen, list); return okS end,
  taken = function(m, part, slot) local okT = pcall(W.took, m, part, slot); return okT end,
  classifier = function() return L.classifier() end,
}
