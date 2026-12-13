-- EverlookDB Auctions: the income ledger (the logic and the saved shape, no frames and no events: LedgerWatch.lua
-- feeds it from the game, Purchases.lua draws it as the AH log's Income view, /eah income).
--
-- Every auction you post has one lifecycle record: posted (item, how many, bid/buyout, duration, deposit, when), then
-- exactly one outcome: sold (the money net of the cut, the buyer, when the money's mail came and when you took it),
-- expired (the item back by mail) or cancelled (the item back by mail, the deposit lost). Money is a list of entries,
-- each in one category: real gains (income), money that isn't a gain (from players, your alts, refunds), costs, or
-- "unsorted" with the reason when it can't be placed (a click on it in the window picks the right one).
--
-- Saved shape: EverlookAuctionsDB.ledger = {
--   v, seq,
--   auctions = { oldest first: { id, ch (character fingerprint), h (house), t (posted, nil when adopted), item (id),
--     name, link (random stats only), q (items in the auction), unit, bid, buy (buyout of the whole auction), dur
--     (1/2/3 = 12/24/48 h), dep (deposit), aid (the auction house's id), ends, st = "listed"|"ended"|"sold"|"expired"|
--     "cancelled", at (when st was set), gross, cut, net (sold: gross - cut), est (a guess before the mail), eta,
--     mailAt (its mail seen), done (the money or the item taken from the mail), why (adopted: how we know of it) } },
--   money = { oldest first: { t, cat, c (copper, always positive), ch, h, item, name, q, rec (record id), gross, cut,
--     dep, why, fixed (picked by hand) } },
--   mails = { { kv = 2, key, exp, cat, inv, n, gone, paid, won, back, cods, items, recs = { record ids }, applied,
--     took = { money = t, items = n, cod = t } } },   -- mails already seen (see the Mail section): one take counts once
--   alts = { [fingerprint] = true },   -- your characters, as a short hash of the name (never the name)
--   months = { ["2026-12"] = { [ch or "-"] = { [cat] = { c, n } } } },   -- money entries trimmed off the list, summed
--   audit = { visits, off, list = { newest last: { t, kind, change, booked, gap } } },   -- books against the purse
--   health = { setAside, errors, lastError, noInvoice, depFromPost, blocked },   -- counters for /eah status
--   migrated = { at, income, pending, forSale = { [ch] = n } } }
-- Records may also carry, for an auction that sold in parts or whose mails came one by one: mailQ (items its mails
-- accounted for), soldQ (items sold), wait (its mails not taken yet), parts (sale mails of part of it), pending (only a
-- "sale pending" notice seen so far). Money entries of a sale carry when (the sale's own time, from its mail).
-- Buyer names are kept per character only (EverlookAuctionsCharDB.buyers[record id]), never in this account file.
local _, ns = ...
local L = {}
ns.ledger = L

L.VERSION = 1
L.MAX_MONEY, L.MAX_AUCTIONS, L.MAX_MAILS = 6000, 4000, 400
L.MAX_AUDIT = 30           -- visits kept for the books-against-purse check
L.AUDIT_OFF = 100          -- a gap of 1 silver or more is worth saying
L.KEEP_DAYS = 120          -- closed records older than this go (money entries stay until MAX_MONEY)
L.MAIL_DAYS = 30           -- auction house mail lasts 30 days
L.HOURS = { 2, 8, 24 }   -- durations 1, 2, 3 on WoW Forever

-- categories, in the order the window lists them
L.GROUPS = {
  { id = "income", title = "Income", cats = { "sale", "vendor", "loot", "quest", "npc" } },
  { id = "other", title = "Not income", cats = { "player", "alt", "refund" } },
  { id = "cost", title = "Costs", cats = { "bought", "deposit", "cod", "repair", "vendorbuy", "training", "taxi", "postage" } },
}
L.LABEL = {
  sale = "AH sales", vendor = "Vendor sales", loot = "Looted money", quest = "Quest rewards", npc = "NPC mail",
  player = "From players", alt = "From your alts", refund = "Outbid refunds",
  bought = "AH purchases", deposit = "Deposits lost", cod = "C.O.D. paid", repair = "Repairs", vendorbuy = "Vendor buys",
  training = "Training", taxi = "Flights", postage = "Postage", unsorted = "Unsorted",
}
L.SHORT = {
  sale = "AH sale", vendor = "Vendor", loot = "Loot", quest = "Quest", npc = "NPC mail", player = "From player",
  alt = "From alt", refund = "Refund", bought = "AH buy", deposit = "Deposit lost", cod = "C.O.D.", repair = "Repair",
  vendorbuy = "Vendor buy", training = "Training", taxi = "Flight", postage = "Postage", unsorted = "Unsorted",
}
L.GROUP_OF = {}
for _, g in ipairs(L.GROUPS) do for _, c in ipairs(g.cats) do L.GROUP_OF[c] = g.id end end
L.GROUP_OF.unsorted = "unsorted"
-- the categories a money entry can be set to by hand (purchases are their own log)
L.PICKABLE = { "sale", "vendor", "loot", "quest", "npc", "player", "alt", "refund", "deposit", "cod" }

L.STATE = {
  listed = "Listed", ended = "Ended, waiting for mail", sold = "Sold, money waiting", expired = "Expired, item in mail",
  cancelled = "Cancelled, item in mail",
}

local function now_(t) return t or (time and time()) or 0 end

function L.store(db)
  if type(db) ~= "table" then return nil end
  local s = db.ledger
  if type(s) ~= "table" then s = {}; db.ledger = s end
  s.v = s.v or L.VERSION
  s.seq = tonumber(s.seq) or 0
  for _, k in ipairs({ "auctions", "money", "mails", "alts" }) do
    if type(s[k]) ~= "table" then s[k] = {} end
  end
  return s
end

local function nextId(s)
  s.seq = (tonumber(s.seq) or 0) + 1
  return s.seq
end

local function trim(list, max)
  while #list > max do table.remove(list, 1) end
end

-- Counters for /eah status and the health record: how often something odd happened.
function L.health(s)
  if type(s) ~= "table" then return {} end
  if type(s.health) ~= "table" then s.health = {} end
  return s.health
end
function L.count(s, what, n)
  local hl = L.health(s)
  hl[what] = (tonumber(hl[what]) or 0) + (n or 1)
end
-- Something threw: counted with its message (short), never raised.
function L.fault(s, where, err)
  local hl = L.health(s)
  hl.errors = (tonumber(hl.errors) or 0) + 1
  hl.lastError = (tostring(where) .. ": " .. tostring(err)):sub(1, 160)
end

-- The month a money entry counts in ("2026-12"), by its sale time when it has one.
local function monthOf(e)
  local t = tonumber(e.when) or tonumber(e.t) or 0
  return date and date("%Y-%m", t) or "?"
end
L.monthOf = monthOf

-- An entry about to be trimmed off a list goes into its month's total first, so "All" stays true.
function L.rollup(s, cat, e)
  if type(s) ~= "table" or type(e) ~= "table" or type(cat) ~= "string" then return end
  local c = tonumber(e.c)
  if not c or c <= 0 then return end
  if type(s.months) ~= "table" then s.months = {} end
  local ym = monthOf(e)
  local m = s.months[ym] or {}
  s.months[ym] = m
  local ch = type(e.ch) == "string" and e.ch or "-"
  m[ch] = m[ch] or {}
  local x = m[ch][cat] or { c = 0, n = 0 }
  x.c, x.n = x.c + c, x.n + 1
  m[ch][cat] = x
end

local function trimMoney(s)
  while #s.money > L.MAX_MONEY do
    local e = table.remove(s.money, 1)
    if type(e) == "table" then pcall(L.rollup, s, e.cat, e) end
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Money

-- Adds a money entry; returns it (nil for no money).
function L.addMoney(s, cat, c, extra, t)
  c = tonumber(c)
  if not s or not c or c <= 0 or type(cat) ~= "string" then return nil end
  local e = { t = now_(t), cat = L.LABEL[cat] and cat or "unsorted", c = math.floor(c + 0.5) }
  if not L.LABEL[cat] then e.why = "unknown category " .. tostring(cat) end
  for k, v in pairs(extra or {}) do if e[k] == nil then e[k] = v end end
  s.money[#s.money + 1] = e
  trimMoney(s)
  return e
end

-- Puts a money entry in another category (by hand).
function L.setCategory(e, cat)
  if type(e) ~= "table" or not L.LABEL[cat] then return false end
  e.cat, e.fixed = cat, cat ~= "unsorted" or nil
  if e.fixed then e.wasWhy, e.why = e.why or e.wasWhy, nil end
  return true
end

---------------------------------------------------------------------------------------------------------------------
-- Auctions

local OPEN = { listed = true, ended = true }
function L.isOpen(r)
  if type(r) ~= "table" then return false end
  if OPEN[r.st] then return true end
  return (r.st == "sold" or r.st == "expired" or r.st == "cancelled") and not r.done
end

-- The state words for the window: "Listed", "Sold, money waiting", ...
function L.stateText(r)
  if not r then return "" end
  if r.done then
    return r.st == "sold" and "Sold, money taken" or (r.st == "expired" and "Expired, item back") or
      (r.st == "cancelled" and "Cancelled, item back") or (L.STATE[r.st] or r.st)
  end
  if r.st == "sold" and not r.mailAt then return "Sold, money on its way" end
  local soldQ = tonumber(r.soldQ)
  if soldQ and soldQ > 0 and soldQ < (tonumber(r.q) or 1) then
    -- part of it sold (a commodity bought in parts)
    if r.st == "listed" then return ("Listed, %d of %d sold"):format(soldQ, r.q) end
    if r.st == "ended" then return ("%d of %d sold, ended"):format(soldQ, r.q) end
    if r.st == "expired" or r.st == "cancelled" then return ("%d of %d sold, rest in mail"):format(soldQ, r.q) end
  end
  return L.STATE[r.st] or tostring(r.st)
end

-- A new auction (one per auction the auction house created). p = { item, name, link, q, unit, bid, buy, dur, dep, aid,
-- ch, h }.
function L.post(s, p, t)
  if not s or type(p) ~= "table" or not (p.item or p.name) then return nil end
  t = now_(t)
  local q = math.max(1, tonumber(p.q) or 1)
  local r = { id = nextId(s), ch = p.ch, h = p.h, t = t, item = p.item, name = p.name, link = p.link, q = q,
    unit = p.unit, bid = p.bid, buy = p.buy or (p.unit and p.unit * q) or nil, dur = p.dur, dep = p.dep, aid = p.aid,
    st = "listed", at = t }
  local hours = p.dur and L.HOURS[p.dur]
  if hours then r.ends = t + hours * 3600 end
  s.auctions[#s.auctions + 1] = r
  return r
end

function L.byAid(s, aid)
  if not s or not aid then return nil end
  for i = #s.auctions, 1, -1 do
    local r = s.auctions[i]
    if type(r) == "table" and r.aid == aid then return r end
  end
end

function L.byId(s, id)
  if not s or not id then return nil end
  for i = #s.auctions, 1, -1 do
    local r = s.auctions[i]
    if type(r) == "table" and r.id == id then return r end
  end
end

-- Same item: by id when both know it, else by name.
local function sameItem(r, id, name)
  if id and r.item then return r.item == id end
  return name ~= nil and r.name == name
end

-- How many items of a record no mail has accounted for yet. A record from before 0.47 whose mail was seen counts as
-- all accounted for; a "sale pending" notice accounts for nothing (the real mail follows).
local function remaining(r)
  local q = tonumber(r.q) or 1
  local done = tonumber(r.mailQ)
  if not done then done = (r.mailAt and not r.pending) and q or 0 end
  return q - done
end
L.remaining = remaining

-- The record of this character and item in one of these states (and not done) that fits best.
-- Without opts (a sale the game told about, a cancel): the same count first, else the oldest.
-- With opts (a mail: { kind = "sold"|"expired"|"cancelled", inv = the invoice, when = the mail's own time, pending }):
-- records whose items are all accounted for by earlier mails are skipped, and the candidates are scored as BeanCounter
-- ties a mail to a posting (deposit equal to the invoice's, buyout, count, end time near the mail's time; idea from
-- BeanCounter's BeanCounterMail.lua, GPL-2.0-or-later, written our way). A sale of fewer than the record holds is a
-- part of it (a commodity bought in parts); the oldest wins a tie.
function L.match(s, ch, id, name, count, states, opts)
  if not s then return nil end
  local best, bestScore
  for _, r in ipairs(s.auctions) do
    if type(r) == "table" and states[r.st] and not r.done and (not ch or not r.ch or r.ch == ch) and sameItem(r, id, name) then
      local score
      if not opts then
        score = (count and r.q == count) and 1 or 0
      else
        local rem = remaining(r)
        local pend = r.pending and opts.kind == "sold" and not opts.pending
        if pend then rem = tonumber(r.q) or 1 end
        if rem > 0 and not (count and count > rem) then
          score = 0
          if pend then score = score + 16 end
          if count and count == rem then score = score + 4 end
          local q = tonumber(r.q) or 1
          local share = (count and count < q) and count / q or 1
          local inv = opts.inv
          if type(inv) == "table" and (tonumber(inv.bid) or 0) > 0 then
            local dep, buy = tonumber(inv.deposit) or 0, tonumber(inv.buyout) or 0
            if dep > 0 and tonumber(r.dep) and math.abs(r.dep * share - dep) <= 1 then score = score + 8 end
            if tonumber(r.buy) then
              if buy > 0 and math.abs(r.buy * share - buy) <= 1 then score = score + 4 end
              -- nobody pays more than the buyout: not this auction
              if inv.bid > r.buy * share + 1 then score = score - 8 end
            end
          end
          if opts.when and tonumber(r.ends) then
            local d = math.abs(r.ends - opts.when)
            if d <= 35 * 60 then score = score + 2 elseif d <= 3 * 3600 then score = score + 1 end
          end
        end
      end
      if score and (not bestScore or score > bestScore) then best, bestScore = r, score end
    end
  end
  return best
end

-- A record of an auction we never saw posted (posted elsewhere, or before the ledger): known from the auction house
-- or its mail.
local function adopt(s, info, st, why, t)
  t = now_(t)
  local r = { id = nextId(s), ch = info.ch, h = info.h, item = info.item, name = info.name, link = info.link,
    q = math.max(1, tonumber(info.q) or 1), unit = info.unit, buy = info.buy, aid = info.aid, ends = info.ends,
    st = st, at = t, why = why }
  s.auctions[#s.auctions + 1] = r
  return r
end
L.adopt = adopt

-- A deposit lost (cancelled or expired): one cost entry per record, only on what came back when part of it sold.
local function depositLost(s, r, t)
  if r.depLost or not tonumber(r.dep) or r.dep <= 0 then return end
  r.depLost = true
  local q = tonumber(r.q) or 1
  local sold = math.min(tonumber(r.soldQ) or 0, q)
  local dep = r.dep
  if sold > 0 then dep = math.floor(r.dep * (q - sold) / q + 0.5) end
  L.addMoney(s, "deposit", dep, { ch = r.ch, h = r.h, item = r.item, name = r.name, q = q - sold, rec = r.id }, t)
end

local function settle(s, r, st, t)
  if r.st == st then return r end
  r.st, r.at = st, now_(t)
  if st == "cancelled" or st == "expired" then depositLost(s, r, t) end
  return r
end

-- The auction house says one of yours sold: info = { aid, item, name, est, q, ch, h }.
function L.sold(s, info, t)
  if not s or type(info) ~= "table" then return nil end
  t = now_(t)
  local r = info.aid and L.byAid(s, info.aid)
  local guessed = false
  if r then
    -- told again with the auction id: a record marked sold by name a moment ago, if another one, was a guess
    for _, x in ipairs(s.auctions) do
      if type(x) == "table" and x ~= r and x.guess and x.st == "sold" and not x.mailAt and (x.at or 0) >= t - 10 and sameItem(x, r.item, r.name) then
        x.st, x.at, x.est, x.guess = "listed", t, nil, nil
      end
    end
    r.guess = nil
  else
    r = L.match(s, info.ch, info.item, info.name, info.q, OPEN)
    guessed = r ~= nil
  end
  if not r then
    if not (info.item or info.name) then return nil end
    r = adopt(s, info, "sold", "sold: the ledger didn't see it posted", t)
  end
  if r.st ~= "sold" and guessed then r.guess = true end
  return L.markSold(s, r, info, t)
end

-- A record is sold: its state, and about what it brings after the cut until the mail says exactly.
function L.markSold(s, r, info, t)
  if r.st ~= "sold" then settle(s, r, "sold", t) end
  if not r.est and not r.net then
    local cut = (info and info.cut) or 0.05
    local gross = r.buy or (info and info.est)
    if gross then r.est = math.floor(gross * (1 - cut) + 0.5) end
  end
  return r
end

-- Cancelled (AUCTION_CANCELED, or its mail).
function L.cancelled(s, info, t)
  if not s or type(info) ~= "table" then return nil end
  local r = info.aid and L.byAid(s, info.aid)
  if not r then r = L.match(s, info.ch, info.item, info.name, info.q, OPEN) end
  if not r then
    if not (info.item or info.name) then return nil end
    r = adopt(s, info, "cancelled", "cancelled: the ledger didn't see it posted", t)
  end
  if r.st == "listed" or r.st == "ended" then settle(s, r, "cancelled", t) end
  return r
end

-- Expired (its mail).
function L.expired(s, info, t)
  if not s or type(info) ~= "table" then return nil end
  local r = info.aid and L.byAid(s, info.aid)
  if not r then r = L.match(s, info.ch, info.item, info.name, info.q, OPEN) end
  if not r then
    if not (info.item or info.name) then return nil end
    r = adopt(s, info, "expired", "expired: the ledger didn't see it posted", t)
  end
  if r.st == "listed" or r.st == "ended" then settle(s, r, "expired", t) end
  return r
end

-- Your auctions as the auction house lists them now (Sell.lua's readOwned rows: { id = auctionID, itemID, name, link,
-- qty, unit, sold, left }). New ones are adopted, sold ones marked, records the list no longer has are "ended" (the
-- mail will say how), and a record wrongly marked sold by name goes back to listed.
function L.reconcile(s, owned, ch, h, t)
  if not s or type(owned) ~= "table" then return end
  t = now_(t)
  local seen = {}
  for _, a in ipairs(owned) do
    if type(a) ~= "table" then a = {} end
    local aid = a.id
    local r = aid and L.byAid(s, aid)
    if not r then
      -- a record without its auction id yet (posted before the id came, or migrated): same item, same count
      for _, x in ipairs(s.auctions) do
        if type(x) == "table" and not x.aid and OPEN[x.st] and (not x.ch or x.ch == ch) and sameItem(x, a.itemID, a.name) and x.q == (a.qty or 1) then
          r = x; r.aid = aid; break
        end
      end
    end
    if not r and a.sold then
      -- a sale told by name before (the chat line): the same item, sold, its mail not seen yet
      for _, x in ipairs(s.auctions) do
        if type(x) == "table" and not x.aid and x.st == "sold" and not x.mailAt and not x.done and (not x.ch or x.ch == ch)
          and sameItem(x, a.itemID, a.name) and (not x.q or x.q == (a.qty or 1) or x.why) then
          r = x; r.aid = aid; r.q = a.qty or r.q; break
        end
      end
    end
    if not r then
      r = adopt(s, { ch = ch, h = h, item = a.itemID, name = a.name, link = a.link, q = a.qty or 1, unit = a.unit,
        buy = a.unit and a.unit * (a.qty or 1) or nil, aid = aid, ends = a.left and (t + a.left) or nil },
        a.sold and "sold" or "listed", "listed: found in your auctions", t)
    end
    if aid then seen[aid] = true end
    r.ch = r.ch or ch
    if a.left and r.st == "listed" then r.ends = t + a.left end
    r.item = r.item or a.itemID
    if a.sold then
      if r.st ~= "sold" then L.markSold(s, r, nil, t) end
    elseif r.st == "sold" and not r.done and (not r.mailAt
        or ((tonumber(r.soldQ) or 0) > 0 and r.soldQ < (tonumber(r.q) or 1))) then
      -- still up (all of it, or the rest after a part sold): "sold" was a guess
      r.st, r.at, r.est = "listed", t, nil
    elseif r.st == "ended" then
      r.st, r.at = "listed", t
    end
  end
  for _, r in ipairs(s.auctions) do
    if type(r) == "table" and r.st == "listed" and r.aid and not seen[r.aid] and (not r.ch or r.ch == ch) then
      r.st, r.at = "ended", t
    end
  end
end

-- Listed auctions past their end time are "ended" (the auction house took them down; their mail will say how).
function L.tick(s, t)
  if not s then return end
  t = now_(t)
  for _, r in ipairs(s.auctions) do
    if type(r) == "table" and r.st == "listed" and tonumber(r.ends) and r.ends < t - 60 then r.st, r.at = "ended", t end
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Mail. m is a mail as EverlookMailClassify reads it (MailClassify.lua).
--
-- One seen-mail entry per distinct mail. Its key: subject, sender (fingerprint), C.O.D. and money; beside it the
-- invoice's bid, buyout, deposit, cut and count (inv), which can load after the first look, so a mail without an
-- invoice fits an entry with one. Mails alike in all of that whose expiries are within C.SAME_MAIL seconds are one
-- entry that counts them: n (the most of them known: still in the inbox plus gone from it), paid (money takes
-- booked), won / back / cods (first item takes of won, returned and C.O.D. mails), recs (the auction records tied,
-- one per mail). A take is booked while fewer than n were: two sale mails alike are two sales, and a take told
-- twice, or tried again after a reload, is booked once. The same take told twice in one session (two hooks, a mail
-- addon) is also caught by LedgerWatch's guard, keyed to the inbox entry.
-- Entries from before 0.47 (no kv) keep their key without the money; they count as one mail.

L.MAIL_KV = 2
local AUCTION_MAIL = { ah_sold = true, ah_expired = true, ah_cancelled = true }

local function classifier() return L.classifier and L.classifier() end

-- The key without the money (as before 0.47) and with it.
local function mailKeys(m)
  local C = classifier()
  local old = C and C.key(m) or tostring(m.subject)
  return old, old .. "|" .. tostring(math.floor(tonumber(m.money) or 0))
end

-- An invoice the game has finished loading (it has the price), as text: "bid:buyout:deposit:cut:count".
local function invSig(inv)
  if type(inv) ~= "table" or not (tonumber(inv.bid) and inv.bid > 0) then return nil end
  return table.concat({ inv.bid, tonumber(inv.buyout) or 0, tonumber(inv.deposit) or 0, tonumber(inv.cut) or 0,
    tonumber(inv.count) or 0 }, ":")
end
L.invSig = invSig
local function invFromSig(sig)
  if type(sig) ~= "string" then return nil end
  local bid, buyout, dep, cut, count = sig:match("^(%d+):(%d+):(%d+):(%d+):(%d+)$")
  if not bid then return nil end
  count = tonumber(count)
  return { bid = tonumber(bid), buyout = tonumber(buyout), deposit = tonumber(dep), cut = tonumber(cut),
    count = count and count > 0 and count or nil }
end

-- A mail with money but nothing attached and a "cancelled" subject: your bid back because the seller cancelled. It is
-- a refund and never one of your own auctions.
local function isBidRefund(m)
  return m.cat == "ah_cancelled" and (tonumber(m.money) or 0) > 0 and (tonumber(m.itemCount) or 0) == 0
    and not (m.items and m.items[1])
end
L.isBidRefund = isBidRefund

-- When the mail was sent (its sale, its expiry): auction house mail lasts L.MAIL_DAYS.
local function mailTime(m)
  return tonumber(m.exp) and (m.exp - L.MAIL_DAYS * 86400) or nil
end

-- An entry from before 0.47: one mail, its record, its money taken or not.
local function upgradeEntry(e)
  if e.kv then return e end
  e.took = type(e.took) == "table" and e.took or {}
  e.n = tonumber(e.n) or 1
  e.recs = type(e.recs) == "table" and e.recs or (e.rec and { e.rec }) or {}
  e.paid = tonumber(e.paid) or (e.took.money and 1) or 0
  e.won = tonumber(e.won) or (e.wonNoted and 1) or 0
  e.back = tonumber(e.back) or ((tonumber(e.took.items) or 0) > 0 and 1) or 0
  e.cods = tonumber(e.cods) or (e.took.cod and 1) or 0
  e.applied = tonumber(e.applied) or #e.recs
  return e
end

-- The seen-mail entry of this mail (made when new).
local function mailEntry(s, m, make)
  local C = classifier()
  local old, key = mailKeys(m)
  local sig = invSig(m.invoice)
  local slack = C and C.SAME_MAIL or 180
  local best, bestD
  for _, e in ipairs(s.mails) do
    if type(e) == "table" and ((e.kv and e.key == key) or (not e.kv and e.key == old))
        and (not sig or not e.inv or e.inv == sig) then
      local d = (m.exp and tonumber(e.exp)) and math.abs(m.exp - e.exp) or 0
      if d <= slack then
        if sig and e.inv ~= sig then d = d + slack + 1 end   -- the same invoice first
        if not bestD or d < bestD then best, bestD = e, d end
      end
    end
  end
  if best then
    upgradeEntry(best)
    if sig and not best.inv then best.inv = sig end
    return best
  end
  if not make then return nil end
  best = { kv = L.MAIL_KV, key = key, exp = m.exp, cat = m.cat, inv = sig, n = 0, paid = 0, won = 0, back = 0,
    cods = 0, applied = 0, recs = {}, took = {} }
  s.mails[#s.mails + 1] = best
  trim(s.mails, L.MAX_MAILS)
  return best
end
L.mailEntry = function(s, m, make) return s and type(m) == "table" and mailEntry(s, m, make) or nil end

-- All attachments of the mail's item: one "won" mail can hold up to 16 stacks.
local function attachedCount(m)
  local first = m.items and m.items[1]
  if not first then return nil end
  local n = 0
  for _, it in ipairs(m.items) do
    if type(it) == "table" and ((first.id and it.id == first.id) or (not first.id and it.name == first.name)) then
      n = n + (tonumber(it.count) or 1)
    end
  end
  return n > 0 and n or nil
end
L.attachedCount = attachedCount

local function info(m, ch, h)
  local first = m.items and m.items[1]
  local inv = m.invoice
  return { ch = ch, h = h, item = first and first.id or nil, name = m.item or (first and first.name),
    q = (inv and tonumber(inv.count)) or m.count or attachedCount(m), link = first and first.link, when = mailTime(m) }
end

-- A sale's mail tied to its record. A sale of part of it (a commodity bought in parts) adds to what sold and leaves
-- the record listed; the last part closes it.
local function tieSale(s, r, q, m, t)
  t = now_(t)
  local rem = remaining(r)   -- before mailAt is set: a record from before 0.47 with mailAt counts as all accounted for
  r.mailAt = r.mailAt or t
  local inv = m.invoice
  if m.pending then
    -- "sale pending": the money comes later in the real mail, which ties to this record again
    r.pending = true
    if type(inv) == "table" and inv.type == "seller_temp_invoice" and tonumber(inv.delay) then r.eta = t + inv.delay end
    if not q or q >= rem then settle(s, r, "sold", t) end
    return
  end
  if r.pending then rem = (tonumber(r.q) or 1) - (tonumber(r.mailQ) or 0) end
  local n = math.max(1, math.min(rem, q or rem))
  r.pending = nil
  r.mailQ = (tonumber(r.mailQ) or 0) + n
  r.soldQ = (tonumber(r.soldQ) or 0) + n
  r.wait = (tonumber(r.wait) or 0) + 1
  if n < (tonumber(r.q) or 1) then r.parts = (tonumber(r.parts) or 0) + 1 end
  if r.soldQ >= (tonumber(r.q) or 1) then
    settle(s, r, "sold", t)
  elseif r.st == "sold" then
    -- the game said "sold" (or the owned list did) for what was only a part: the rest is still up
    r.st, r.at, r.est = (tonumber(r.ends) and r.ends < t - 60) and "ended" or "listed", t, nil
  end
end

-- An expired or cancelled auction's mail tied to its record (only the rest of it, when part of it sold).
local function tieBack(s, r, st, q, t)
  local rem = remaining(r)
  local n = math.max(1, math.min(rem, q or rem))
  r.mailAt = r.mailAt or now_(t)
  r.mailQ = (tonumber(r.mailQ) or 0) + n
  r.wait = (tonumber(r.wait) or 0) + 1
  settle(s, r, st, t)
end

-- One more record for this mail: the best fit, else one adopted from the mail.
local function tieOne(s, m, ch, h, t)
  local i = info(m, ch, h)
  local r
  if m.cat == "ah_sold" then
    r = L.match(s, ch, i.item, i.name, i.q, { listed = true, ended = true, sold = true },
      { kind = "sold", inv = m.invoice, when = i.when, pending = m.pending })
    r = r or adopt(s, i, "sold", "sold: known from its mail", t)
    tieSale(s, r, i.q, m, t)
  else
    local st = m.cat == "ah_expired" and "expired" or "cancelled"
    r = L.match(s, ch, i.item, i.name, i.q, { listed = true, ended = true, [st] = true }, { kind = st, when = i.when })
    r = r or adopt(s, i, st, st .. ": known from its mail", t)
    tieBack(s, r, st, i.q, t)
  end
  return r
end

-- What a sale's invoice says, onto the records of its mails: the money net of the cut, the deposit, the buyer. A whole
-- sale sets them; a part adds to them, once per mail.
local function applyInvoices(s, e, m, t)
  if m.cat ~= "ah_sold" then return end
  local inv = (invSig(m.invoice) and m.invoice) or invFromSig(e.inv)
  local applied = tonumber(e.applied) or 0
  for k, id in ipairs(e.recs) do
    local r = L.byId(s, id)
    if r and inv then
      local count = tonumber(inv.count) or m.count
      local q = tonumber(r.q) or 1
      local bid, cut = inv.bid, tonumber(inv.cut) or 0
      if count and count < q then
        if k > applied then
          r.gross, r.cut = (tonumber(r.gross) or 0) + bid, (tonumber(r.cut) or 0) + cut
          r.net = (tonumber(r.net) or 0) + bid - cut
        end
      else
        r.gross, r.cut, r.net = bid, cut, bid - cut
        if (tonumber(inv.deposit) or 0) > 0 then r.dep = r.dep or inv.deposit end
      end
    end
    local live = m.invoice
    if r and type(live) == "table" and live.buyer then r.buyer = live.buyer end   -- LedgerWatch.lua moves it
  end
  if inv then e.applied = #e.recs end
end

-- Records for every mail of this entry (n of them), and the invoice onto them. Returns the entry's records.
local function tieAll(s, e, m, ch, h, t)
  if AUCTION_MAIL[m.cat] and not isBidRefund(m) then
    local guard = 0
    while #e.recs < math.max(tonumber(e.n) or 0, 1) and guard < 50 do
      guard = guard + 1
      local r = tieOne(s, m, ch, h, t)
      if not r then break end
      e.recs[#e.recs + 1] = r.id
    end
    applyInvoices(s, e, m, t)
  end
  local out = {}
  for _, id in ipairs(e.recs) do out[#out + 1] = L.byId(s, id) end
  return out
end

-- How many mails of each entry the last scan saw (this session only): a drop means mails went.
L.session = { last = {} }

-- A scan of the whole inbox: every mail's entry, how many alike, their records. Returns the records it touched.
function L.scanInbox(s, list, ch, h, t)
  if not s or type(list) ~= "table" then return {} end
  local counts, first, order = {}, {}, {}
  for _, m in ipairs(list) do
    if type(m) == "table" and m.cat then
      local okE, e = pcall(mailEntry, s, m, true)
      if okE and e then
        if not counts[e] then order[#order + 1] = e end
        counts[e] = (counts[e] or 0) + 1
        if not first[e] or (invSig(m.invoice) and not invSig(first[e].invoice)) then first[e] = m end
        e.cat = e.cat or m.cat
        local items = tonumber(m.itemCount) or (m.items and #m.items) or 0
        e.items = math.max(tonumber(e.items) or 0, items)
      elseif not okE then
        L.fault(s, "mail", e)
      end
    end
  end
  local last = L.session.last
  for e, k in pairs(last) do
    if not counts[e] and k > 0 then e.gone = (tonumber(e.gone) or 0) + k; last[e] = 0 end
  end
  local touched = {}
  for _, e in ipairs(order) do
    local k = counts[e]
    local was = last[e]
    if was and k < was then e.gone = (tonumber(e.gone) or 0) + (was - k) end
    last[e] = k
    e.n = math.max(tonumber(e.n) or 0, (tonumber(e.gone) or 0) + k)
    local okT, recs = pcall(tieAll, s, e, first[e], ch, h, t)
    if okT then
      for _, r in ipairs(recs) do touched[#touched + 1] = r end
    else
      L.fault(s, "mail", recs)
    end
  end
  return touched
end

-- One mail seen (also when it is taken without a scan before). Returns its first record, if any, and its entry.
function L.mailSeen(s, m, ch, h, t)
  if not s or type(m) ~= "table" or not m.cat then return nil end
  local e = mailEntry(s, m, true)
  e.cat = e.cat or m.cat
  e.n = math.max(tonumber(e.n) or 0, 1)
  local items = tonumber(m.itemCount) or (m.items and #m.items) or 0
  e.items = math.max(tonumber(e.items) or 0, items)
  local recs = tieAll(s, e, m, ch, h, t)
  return recs[1], e
end

-- A record's mail was taken: one less waiting; done when it has its outcome and nothing waits.
local function tookFor(r, t)
  if not r then return end
  r.wait = math.max(0, (tonumber(r.wait) or 1) - 1)
  if r.wait == 0 and (r.st == "sold" or r.st == "expired" or r.st == "cancelled") then r.done = r.done or t end
end

-- Something was taken from a mail: part = "money" (all of m.money) or "item" (slot = the attachment, nil for all).
-- Returns the money entry written (if any), the gold that moved with what was booked (+ in, - out), and true when
-- this was the first take from an "Auction won" mail (its purchase to be logged).
function L.mailTaken(s, m, part, slot, ch, h, t)
  if not s or type(m) ~= "table" or not m.cat then return nil end
  t = now_(t)
  local _, e = L.mailSeen(s, m, ch, h, t)
  if not e then return nil end
  e.took = e.took or {}
  local cap = math.max(tonumber(e.n) or 0, 1)
  local out
  if part == "money" then
    if (tonumber(m.money) or 0) <= 0 then return nil end
    if (tonumber(e.paid) or 0) >= cap then L.count(s, "blocked"); return nil end
    e.paid = (tonumber(e.paid) or 0) + 1
    e.took.money = t
    local c = m.money
    local base = { ch = ch, h = h, name = m.item, q = m.count }
    if m.cat == "ah_sold" then
      local r = L.byId(s, e.recs[e.paid] or e.recs[#e.recs])
      local inv = (invSig(m.invoice) and m.invoice) or invFromSig(e.inv)
      base.rec = r and r.id or nil
      base.item = r and r.item or nil
      base.when = mailTime(m)
      if inv then
        local dep = tonumber(inv.deposit) or 0
        base.gross, base.cut, base.dep = inv.bid, inv.cut, dep
        c = c - dep
      elseif r and tonumber(r.dep) and r.dep > 0 then
        -- the invoice isn't loaded yet: the deposit back is the one paid at posting (its share for a part)
        local q = tonumber(r.q) or 1
        local n = tonumber(m.count) or q
        local dep = math.floor(r.dep * math.min(n, q) / q + 0.5)
        base.dep = dep
        base.why = "taken before its invoice loaded: the deposit back is the one paid when it was posted"
        c = c - dep
        L.count(s, "depFromPost")
      else
        base.why = "no invoice: the deposit back may be included"
        L.count(s, "noInvoice")
      end
      out = L.addMoney(s, "sale", c, base, t)
      if r then
        if not r.parts and not r.net then r.net = c end
        tookFor(r, t)
      end
    elseif m.cat == "ah_outbid" or isBidRefund(m) then
      out = L.addMoney(s, "refund", c, base, t)
    elseif m.cat == "player" or m.cat == "alt" or m.cat == "npc" then
      out = L.addMoney(s, m.cat, c, base, t)
    elseif m.cat == "ah_expired" or m.cat == "ah_cancelled" or m.cat == "ah_won" then
      base.why = "money on an auction house mail that brings an item (" .. m.cat .. ")"
      out = L.addMoney(s, "unsorted", c, base, t)
      if out then out.why = base.why end
    else
      out = L.addMoney(s, "unsorted", c, base, t)
      if out then out.why = "gold from a mail of unknown kind" .. (m.subject and (": " .. m.subject) or "") end
    end
    return out, m.money
  end
  -- items: the first take from a mail is when nothing was taken from it yet (all its attachments are there)
  local n = slot and 1 or math.max(1, #(m.items or {}))
  e.took.items = (tonumber(e.took.items) or 0) + n
  local items = tonumber(m.itemCount) or (m.items and #m.items) or 0
  local firstTake = items >= (tonumber(e.items) or 0)
  e.items = math.max(tonumber(e.items) or 0, items)
  local moved
  if firstTake and (tonumber(m.cod) or 0) > 0 and (tonumber(e.cods) or 0) < cap then
    e.cods = (tonumber(e.cods) or 0) + 1
    e.took.cod = t
    out = L.addMoney(s, "cod", m.cod, { ch = ch, h = h, name = m.items and m.items[1] and m.items[1].name or m.subject }, t)
    moved = -m.cod
  end
  local won
  if m.cat == "ah_won" and e.wonRetry then
    e.wonRetry, won = nil, true
  elseif m.cat == "ah_won" and firstTake and (tonumber(e.won) or 0) < cap then
    e.won = (tonumber(e.won) or 0) + 1
    won = true
  end
  if firstTake and (m.cat == "ah_expired" or m.cat == "ah_cancelled") and (tonumber(e.back) or 0) < cap then
    e.back = (tonumber(e.back) or 0) + 1
    tookFor(L.byId(s, e.recs[e.back] or e.recs[#e.recs]), t)
  end
  return out, moved, won
end

-- The purchase of a first take could not be logged (the item not readable yet): the next take tries again.
function L.wonNotNoted(s, m)
  local e = s and type(m) == "table" and mailEntry(s, m, false)
  if e then e.wonRetry = true end
end

---------------------------------------------------------------------------------------------------------------------
-- Sums

function L.dayStart(t)
  local d = date("*t", t)
  return time({ year = d.year, month = d.month, day = d.day, hour = 0, min = 0, sec = 0 })
end

-- Since when a period starts: "today", "week" (7 days), "month" (30 days), "all".
function L.since(period, t)
  t = now_(t)
  if period == "today" then return L.dayStart(t) end
  if period == "week" then return t - 7 * 86400 end
  if period == "month" then return t - 30 * 86400 end
  return nil
end

-- Sums per category since a time: { [cat] = copper, income = , other = , cost = , unsorted = , net = , n = { [cat] = } }.
-- bought: the AH purchases log (db.bought) for the "AH purchases" cost. ch: one character only (nil: all).
-- A sale counts when it sold (its mail's own time), everything else when it was booked.
function L.when(e)
  return tonumber(e.when) or tonumber(e.t) or 0
end
function L.summary(s, since, bought, ch)
  local out = { n = {}, income = 0, other = 0, cost = 0, unsorted = 0 }
  for c in pairs(L.LABEL) do out[c] = 0; out.n[c] = 0 end
  for _, e in ipairs(s and s.money or {}) do
    if type(e) == "table" and (not since or L.when(e) >= since) and (not ch or e.ch == ch) and out[e.cat] then
      out[e.cat] = out[e.cat] + (tonumber(e.c) or 0)
      out.n[e.cat] = out.n[e.cat] + 1
    end
  end
  for _, e in ipairs(bought or {}) do
    if type(e) == "table" and (not since or (tonumber(e.t) or 0) >= since) then
      out.bought = out.bought + (tonumber(e.c) or 0)
      out.n.bought = out.n.bought + 1
    end
  end
  -- entries trimmed off the lists, by month (only whole months inside the period)
  if type(s) == "table" and type(s.months) == "table" then
    for ym, m in pairs(s.months) do
      local y, mo = tostring(ym):match("^(%d+)%-(%d+)$")
      local start = y and time and time({ year = tonumber(y), month = tonumber(mo), day = 1, hour = 0, min = 0, sec = 0 })
      if type(m) == "table" and (not since or (start and start >= since)) then
        for who, cats in pairs(m) do
          if type(cats) == "table" and (not ch or who == ch) then
            for cat, x in pairs(cats) do
              if out[cat] and type(x) == "table" then
                out[cat] = out[cat] + (tonumber(x.c) or 0)
                out.n[cat] = out.n[cat] + (tonumber(x.n) or 0)
              end
            end
          end
        end
      end
    end
  end
  for c, g in pairs(L.GROUP_OF) do
    if g ~= "unsorted" then out[g] = out[g] + (out[c] or 0) end   -- "unsorted" is both a category and its group
  end
  out.net = out.income - out.cost
  -- items that came back (expired, cancelled) in the period
  out.back = 0
  for _, r in ipairs(s and s.auctions or {}) do
    if type(r) == "table" and (r.st == "expired" or r.st == "cancelled") and (not since or (tonumber(r.at) or 0) >= since)
        and (not ch or r.ch == ch) then
      out.back = out.back + 1
    end
  end
  return out
end

-- The open auctions of a character (all with nil), in the order the window shows them: money waiting, items
-- waiting, ended, listed; then the oldest first.
local RANK = { sold = 1, expired = 2, cancelled = 2, ended = 3, listed = 4 }
function L.openList(s, ch)
  local out = {}
  for _, r in ipairs(s and s.auctions or {}) do
    if type(r) == "table" and L.isOpen(r) and (not ch or not r.ch or r.ch == ch) then out[#out + 1] = r end
  end
  table.sort(out, function(a, b)
    local ra, rb = RANK[a.st] or 9, RANK[b.st] or 9
    if ra ~= rb then return ra < rb end
    return (tonumber(a.at) or 0) < (tonumber(b.at) or 0)
  end)
  return out
end

-- How many are open in each state, and what the sold ones bring (about): listed, ended, sold, back, soldCopper.
function L.openCounts(s, ch)
  local c = { listed = 0, ended = 0, sold = 0, back = 0, soldCopper = 0, other = 0 }
  for _, r in ipairs(s and s.auctions or {}) do
    if L.isOpen(r) then
      if ch and r.ch and r.ch ~= ch then
        c.other = c.other + 1
      elseif r.st == "sold" then
        c.sold = c.sold + 1
        c.soldCopper = c.soldCopper + (tonumber(r.net) or tonumber(r.est) or 0)
      elseif r.st == "expired" or r.st == "cancelled" then
        c.back = c.back + 1
      elseif r.st == "ended" then
        c.ended = c.ended + 1
      else
        c.listed = c.listed + 1
      end
    end
  end
  return c
end

-- What the Home card and the minimap tooltip show: income today and in the last 7 days, sales waiting and about what
-- they bring (every character).
function L.hubNumbers(s, bought, t)
  t = now_(t)
  local today = L.summary(s, L.since("today", t), bought).income
  local week = L.summary(s, L.since("week", t), bought).income
  local c = L.openCounts(s)
  return today, week, c.sold, c.soldCopper
end

---------------------------------------------------------------------------------------------------------------------
-- Keeping it small: closed records older than KEEP_DAYS go. An outcome whose mail can no longer be in the mailbox
-- (more than 31 days ago) and was never taken is closed as "lapsed" (the mail went back or was deleted).
function L.prune(s, t)
  if not s then return end
  t = now_(t)
  local keep = {}
  for _, r in ipairs(s.auctions) do
    -- one row at a time: a damaged one is kept as it is and counted, the others go on
    local okR, stays = pcall(function()
      local closed = not L.isOpen(r)
      local at = tonumber(r.at) or t
      if not closed and (r.st ~= "listed") and at < t - (L.MAIL_DAYS + 1) * 86400 then
        r.done, r.lapsed = r.done or t, true
        closed = true
      end
      return not (closed and at < t - L.KEEP_DAYS * 86400)
    end)
    if not okR then L.fault(s, "prune", stays); stays = true end
    if stays then keep[#keep + 1] = r end
  end
  s.auctions = keep
  trim(s.auctions, L.MAX_AUCTIONS)
  local mails = {}
  for _, e in ipairs(s.mails) do
    if type(e) == "table" and (not tonumber(e.exp) or e.exp > t - 86400) then mails[#mails + 1] = e end
  end
  s.mails = mails
end

-- A check of the saved ledger (at login): rows that aren't what they must be are put right where that is clear, set
-- aside (s.setAside, the last 50) where it isn't, and counted. Each row on its own, so one bad row breaks nothing.
-- Idea from BeanCounter's integrity check (BeanCounter.lua, GPL-2.0-or-later), written our way.
local ST = { listed = true, ended = true, sold = true, expired = true, cancelled = true }
local function fixAuction(s, r)
  if type(r) ~= "table" then return false end
  if type(r.id) ~= "number" then r.id = nextId(s) end
  if not (r.item or r.name) then return false end
  local q = tonumber(r.q)
  r.q = (q and q >= 1) and math.floor(q) or 1
  if not ST[r.st] then r.st = "ended" end
  for _, k in ipairs({ "t", "at", "ends", "dep", "buy", "unit", "bid", "gross", "cut", "net", "est", "mailQ", "soldQ", "wait" }) do
    if r[k] ~= nil and type(r[k]) ~= "number" then r[k] = tonumber(r[k]) end
  end
  return true
end
local function fixMoney(e)
  if type(e) ~= "table" then return false end
  local c = tonumber(e.c)
  if not c or c <= 0 then return false end
  e.c = c
  e.t = tonumber(e.t) or 0
  if e.when ~= nil then e.when = tonumber(e.when) end
  if type(e.cat) ~= "string" or not L.LABEL[e.cat] then
    e.why = e.why or ("unknown category " .. tostring(e.cat))
    e.cat = "unsorted"
  end
  return true
end
local function fixMail(e)
  return type(e) == "table" and type(e.key) == "string"
end
function L.verify(s)
  if type(s) ~= "table" then return 0 end
  local bad = 0
  local function clean(name, fix)
    local list = s[name]
    if type(list) ~= "table" then s[name] = {}; return end
    local keep = {}
    for i = 1, table.maxn(list) do
      local x = list[i]
      local okF, good = pcall(fix, x)
      if okF and good then
        keep[#keep + 1] = x
      else
        bad = bad + 1
        if type(x) == "table" and name ~= "mails" then
          s.setAside = type(s.setAside) == "table" and s.setAside or {}
          s.setAside[#s.setAside + 1] = { from = name, row = x }
          trim(s.setAside, 50)
        end
      end
    end
    s[name] = keep
  end
  clean("auctions", function(r) return fixAuction(s, r) end)
  clean("money", fixMoney)
  clean("mails", fixMail)
  if type(s.alts) ~= "table" then s.alts = {} end
  if s.months ~= nil and type(s.months) ~= "table" then s.months = nil end
  if bad > 0 then L.count(s, "setAside", bad) end
  return bad
end

---------------------------------------------------------------------------------------------------------------------
-- Books against the purse: per visit to the auction house or the mailbox, the change in gold against what the ledger
-- and the purchases log booked in that time (LedgerWatch.lua measures; idea from the Ledger fork's audit, GPL-2.0-or-
-- later, written our way). A gap of L.AUDIT_OFF or more means something was missed or counted twice.

-- One visit measured: v = { kind = "ah"|"mail", t, change (gold after - before), booked (what the books explain) }.
function L.auditAdd(s, v)
  if type(s) ~= "table" or type(v) ~= "table" or not tonumber(v.change) or not tonumber(v.booked) then return nil end
  if type(s.audit) ~= "table" then s.audit = { visits = 0, off = 0, list = {} } end
  local a = s.audit
  a.list = type(a.list) == "table" and a.list or {}
  local row = { t = tonumber(v.t) or now_(), kind = v.kind, change = v.change, booked = v.booked, gap = v.change - v.booked }
  a.visits = (tonumber(a.visits) or 0) + 1
  if math.abs(row.gap) >= L.AUDIT_OFF then a.off = (tonumber(a.off) or 0) + 1; row.off = true end
  a.list[#a.list + 1] = row
  trim(a.list, L.MAX_AUDIT)
  return row
end

-- What the check found: { visits, off (visits that didn't add up, all time), recent (visits kept), recentOff, last,
-- lastOff (the newest that didn't add up), health counters }. s: the ledger (nil: this account's).
function L.audit(s)
  s = s or (L.get and L.get())
  local out = { visits = 0, off = 0, recent = 0, recentOff = 0 }
  if type(s) ~= "table" then return out end
  local a = type(s.audit) == "table" and s.audit or {}
  out.visits, out.off = tonumber(a.visits) or 0, tonumber(a.off) or 0
  for _, row in ipairs(type(a.list) == "table" and a.list or {}) do
    if type(row) == "table" then
      out.recent = out.recent + 1
      out.last = row
      if row.off then out.recentOff = out.recentOff + 1; out.lastOff = row end
    end
  end
  local hl = type(s.health) == "table" and s.health or {}
  out.setAside, out.errors, out.noInvoice = tonumber(hl.setAside) or 0, tonumber(hl.errors) or 0, tonumber(hl.noInvoice) or 0
  out.depFromPost, out.blocked = tonumber(hl.depFromPost) or 0, tonumber(hl.blocked) or 0
  return out
end

-- Lines for /eah status (players read them: short, no internals).
local PLACE = { ah = "auction house", mail = "mailbox" }
function L.statusLines(s)
  local a = L.audit(s)
  local out = {}
  local money = (ns.money and function(c) return ns.money(c) end) or function(c) return tostring(c) .. "c" end
  if a.recent > 0 then
    local row = a.lastOff
    if not row then
      out[#out + 1] = ("Gold check: your last %d %s to the auction house and mailbox add up."):format(a.recent,
        a.recent == 1 and "visit" or "visits")
    else
      local when = date and date("%d %b %H:%M", row.t) or ""
      out[#out + 1] = ("Gold check: at the %s on %s your gold changed by %s %s than the income log shows."):format(
        PLACE[row.kind] or "auction house", when, money(math.abs(row.gap)), row.gap > 0 and "more" or "less")
    end
  end
  if a.setAside > 0 then
    out[#out + 1] = ("Income log: %d damaged %s set aside."):format(a.setAside, a.setAside == 1 and "entry was" or "entries were")
  end
  return out
end

---------------------------------------------------------------------------------------------------------------------
-- Migration of what the AH log kept before the ledger (once; the old tables stay where they are).

function L.migrate(db, s, t)
  if not s or s.migrated then return nil end
  t = now_(t)
  local m = { at = t, income = 0, pending = 0, forSale = {} }
  for _, e in ipairs(type(db.income) == "table" and db.income or {}) do
    local c = tonumber(e.c)
    if c and c > 0 then
      local extra = { h = e.h, name = e.name, item = e.id, q = e.q, gross = e.gross, migrated = true }
      local x
      if e.kind == "sale" then
        extra.why = "from before the ledger: the deposit back may be included"
        x = L.addMoney(s, "sale", c, extra, e.t)
      elseif e.kind == "ah" then
        x = L.addMoney(s, "refund", c, extra, e.t)
      else
        x = L.addMoney(s, "unsorted", c, extra, e.t)
        if x then x.why = "from before the ledger: gold from the mail, its sender wasn't kept (a player, your alt or an NPC?)" end
      end
      if x then x.t = tonumber(e.t) or t; m.income = m.income + 1 end
    end
  end
  for _, e in ipairs(type(db.soldPending) == "table" and db.soldPending or {}) do
    if type(e.name) == "string" and e.name ~= "" then
      local r = adopt(s, { h = e.h, name = e.name, q = e.q }, "sold", "sold before the ledger (from the old waiting list)", e.t)
      r.est = tonumber(e.est)
      m.pending = m.pending + 1
    end
  end
  -- oldest first, as everything else
  table.sort(s.money, function(a, b) return (a.t or 0) < (b.t or 0) end)
  s.migrated = m
  return m
end

-- A character's For sale snapshot (EverlookAuctionsCharDB.forSale) as listed records, once per character.
function L.migrateForSale(s, forSale, ch, t)
  if not s or not ch or type(forSale) ~= "table" or type(forSale.list) ~= "table" then return 0 end
  s.migrated = s.migrated or { at = now_(t) }
  s.migrated.forSale = s.migrated.forSale or {}
  if s.migrated.forSale[ch] then return 0 end
  local n = 0
  for _, a in ipairs(forSale.list) do
    if a.name or a.id then
      adopt(s, { ch = ch, item = a.id, name = a.name, link = a.link, q = a.q, buy = a.c,
        unit = a.c and math.floor(a.c / math.max(1, a.q or 1)) or nil, ends = a.ends }, "listed",
        "listed: from the AH log's For sale list", forSale.at or t)
      n = n + 1
    end
  end
  s.migrated.forSale[ch] = n
  return n
end

-- A character's looted coins from the loot log (EverlookAuctionsCharDB.looted) as "Looted money", once per character.
-- Only real loot (e.loot, not items or gold from the mail).
function L.migrateLoot(s, looted, ch, t)
  if not s or not ch or type(looted) ~= "table" then return 0 end
  s.migrated = s.migrated or { at = now_(t) }
  s.migrated.loot = s.migrated.loot or {}
  if s.migrated.loot[ch] then return 0 end
  local n = 0
  for _, e in ipairs(looted) do
    local c = type(e) == "table" and tonumber(e.copper)
    if c and c > 0 and e.loot and not e.got then
      local x = L.addMoney(s, "loot", c, { ch = ch, zone = e.zone, migrated = true }, e.t)
      if x then x.t = tonumber(e.t) or x.t; n = n + 1 end
    end
  end
  table.sort(s.money, function(a, b) return (a.t or 0) < (b.t or 0) end)
  s.migrated.loot[ch] = n
  return n
end

-- The item ID of a record or entry that only has a name: from another record or entry with the same name.
function L.itemByName(s, name)
  if not s or type(name) ~= "string" then return nil end
  for i = #s.auctions, 1, -1 do
    local r = s.auctions[i]
    if type(r) == "table" and r.item and r.name == name then return r.item end
  end
  for i = #s.money, 1, -1 do
    local e = s.money[i]
    if type(e) == "table" and e.item and e.name == name then return e.item end
  end
end

return L
