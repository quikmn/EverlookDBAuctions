-- EverlookDB Auctions: one queue for every auction house search the addon sends (the full scan, ReplicateItems, is
-- a separate system and stays out of it).
--
-- The auction house answers one search at a time and drops or delays searches sent while it is busy. So:
--   * one search in flight, sent only when IsThrottledMessageSystemReady says so;
--   * an answer only counts when it is for the search in flight (item results for the same ItemKey; browse results
--     while our browse is out). Anything else is ignored, never read as "nothing for sale";
--   * no answer in time is "no answer": it is asked again (after 1, 2, 4 s), and after that the caller hears
--     "no answer", never zero;
--   * "nobody is selling" is only believed from a complete answer (HasFull...Results) to the same search Blizzard's
--     own Search button sends: a browse by name. The ItemKeys come from that browse, never built by hand: random-stat
--     gear has one ItemKey per suffix ("Dwarven Magestaff of the Bear"), and a hand-made key finds nothing;
--   * our background searches (live prices) wait while the buy panel or Buy this list is open, or Blizzard's own
--     search is running;
--   * another addon's search (any C_AuctionHouse search call that isn't ours) is noticed, so its answer is never read
--     as ours;
--   * a search the server drops (AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED) is asked again at once, without using up a
--     try; a throttle that stays shut is reported (Q.statusText) and the waiting searches hear "stuck";
--   * the server takes about 100 searches a minute: they are counted, and over that the queue waits (soft);
--   * an item search waits (a few seconds at most) until the client knows its ItemKey, as it may ignore it before;
--   * when the auction house closes, every waiting search hears "closed".
-- The same file holds the action gate: a post, cancel, bid or commodity quote/confirm is one at a time, never while
-- one of our searches is out, and our searches wait while it is (Q.actBegin / Q.actEnd).

local _, ns = ...

local Q = { list = {}, busy = nil, pausedUntil = 0, waiters = {}, sends = {}, listeners = {} }
ns.ahq = Q

local TIMEOUT = 5          -- seconds to wait for an answer
local BACKOFF = { 1, 2, 4 } -- seconds before asking again
local MAX_TRIES = 3
local MAX_PAGES = 8        -- "more results" requests per item search (sorted by price: the cheapest come first)
-- a browse (a name, or Shard flips' whole categories) reads page after page until the list is whole, up to these
Q.limits = { browsePages = 100, browseRows = 50000 }
local BLIZZARD_PAUSE = 6   -- longest wait for Blizzard's own search to be answered
local KEY_WAIT = 3         -- longest wait for the client to know an ItemKey before its search goes anyway
local STUCK_AFTER = 10     -- seconds the auction house may refuse messages, with searches waiting, before "stuck"
local BUDGET, BUDGET_SECS = 100, 60   -- searches the server takes in a minute
local MAX_DROPS = 5        -- dropped sends of one search asked again at once; after that they count as tries
local ACT_SAFETY = 30      -- an action nobody ends lets go of the gate after this long

local function AH() return C_AuctionHouse or {} end
local function now() return GetTime() end
local function okv(v) if ns.ok then return ns.ok(v) end return v end

local function call(name, ...)
  local f = AH()[name]
  if type(f) ~= "function" then return nil end
  local okCall, a, b = pcall(f, ...)
  if okCall then return a, b end
end

-- One of our own calls to the auction house: the hooks below know it isn't another addon's.
local function own(name, ...)
  Q.own = true
  local okCall, a, b = pcall(call, name, ...)
  Q.own = nil
  if okCall then return a, b end
end

-- A callback that throws never stops the queue: the error is shown (as any addon error) and the queue goes on.
local function report(err)
  Q.lastError = tostring(err)
  local h = rawget(_G, "geterrorhandler")
  if type(h) == "function" then pcall(h(), err) end
end
local function safe(fn, ...)
  if fn == nil then return nil end
  local okCall, a = pcall(fn, ...)
  if not okCall then report(a); return nil end
  return a
end

local function ready()
  local f = AH().IsThrottledMessageSystemReady
  if type(f) ~= "function" then return true end
  local okCall, r = pcall(f)
  return not okCall or r ~= false
end

local function sortOrder(name, fallback)
  return Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder[name] or fallback
end
-- what Blizzard's browse sends: by price, then name; item searches: by price
local function browseSorts()
  return { { sortOrder = sortOrder("Price", 0), reverseSort = false }, { sortOrder = sortOrder("Name", 1), reverseSort = false } }
end
local function itemSorts() return { { sortOrder = sortOrder("Price", 0), reverseSort = false } } end

function Q.sameKey(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  return a.itemID == b.itemID and (a.itemLevel or 0) == (b.itemLevel or 0) and (a.itemSuffix or 0) == (b.itemSuffix or 0)
    and (a.battlePetSpeciesID or 0) == (b.battlePetSpeciesID or 0)
end

function Q.keyText(k)
  if type(k) ~= "table" then return "none" end
  return ("item %s level %s suffix %s"):format(tostring(k.itemID), tostring(k.itemLevel or 0), tostring(k.itemSuffix or 0))
end

-- The name the game gives an ItemKey ("Dwarven Magestaff of the Bear"), or nil while it isn't loaded.
function Q.nameOf(key)
  local info = call("GetItemKeyInfo", key)
  return info and okv(info.itemName) or nil
end

---------------------------------------------------------------------------------------------------------------------
-- Who else wants to know: panels whose buttons depend on the gate or the status line (Q.onChange(fn)). Told only when
-- something they show changes.

local lastShown
function Q.onChange(fn) Q.listeners[#Q.listeners + 1] = fn end
local function notify()
  local free = Q.actFree and Q.actFree() and true or false
  local shown = tostring(free) .. "|" .. tostring(Q.statusText and Q.statusText() or "")
  if shown == lastShown then return end
  lastShown = shown
  for _, fn in ipairs(Q.listeners) do safe(fn) end
end
Q.notify = notify

-- The search budget: send times of the last minute, ours and everyone else's (counted in the hooks below).
function Q.noteSend()
  local t = now()
  local keep = {}
  for _, at in ipairs(Q.sends) do if t - at < BUDGET_SECS then keep[#keep + 1] = at end end
  keep[#keep + 1] = t
  Q.sends = keep
end
-- Seconds until the server takes another search (0: now).
function Q.budgetWait()
  local t = now()
  local n, oldest = 0, nil
  for _, at in ipairs(Q.sends) do
    if t - at < BUDGET_SECS then
      n = n + 1
      if not oldest or at < oldest then oldest = at end
    end
  end
  if n < BUDGET or not oldest then return 0 end
  return math.max(0.1, oldest + BUDGET_SECS - t)
end

-- What other code can show about the queue, or nil when all is well.
function Q.statusText()
  if Q.stuck then
    return "The auction house has stopped taking searches. Close it and open it again."
  end
  if Q.budgetUntil and now() < Q.budgetUntil then
    return ("Waiting for the auction house (%d s): many searches this minute."):format(math.ceil(Q.budgetUntil - now()))
  end
  return nil
end

---------------------------------------------------------------------------------------------------------------------
-- The queue

local pumpQueued
local function later(secs)
  if pumpQueued then return end
  pumpQueued = true
  C_Timer.After(secs, function() pumpQueued = false; Q.pump() end)
end

-- Blizzard's Sell tab with an item on it: posting shares the server's message throttle with searches, and a post
-- sent while one of ours is out can be refused (the item just goes back to the bags). Background searches wait then.
local function blizzardSelling()
  local ah = _G.AuctionHouseFrame
  if not (ah and ah.IsShown and ah:IsShown()) then return false end
  for _, k in ipairs({ "ItemSellFrame", "CommoditiesSellFrame" }) do
    local fr = ah[k]
    if fr and fr.IsVisible and fr:IsVisible() and fr.GetItem then
      local okCall, loc = pcall(fr.GetItem, fr)
      if okCall and loc then return true end
    end
  end
  return false
end
Q.blizzardSelling = blizzardSelling

local function allowed(job)
  return not (job.background and (ns.buyOpen or ns.listBuying or Q.blizzard or blizzardSelling()))
end

-- A post is going out: nothing of ours is sent for a few seconds, so the server answers the post first.
function Q.holdForPost(secs)
  Q.pausedUntil = math.max(Q.pausedUntil, now() + (secs or 4))
end

-- front: ahead of background searches (after other front ones, so they keep their order)
function Q.add(job, front)
  job.tries = job.tries or 0
  job.front = front and true or nil
  if front then
    local at = 1
    while Q.list[at] and Q.list[at].front do at = at + 1 end
    table.insert(Q.list, at, job)
  else
    Q.list[#Q.list + 1] = job
  end
  Q.pump()
  return job
end

-- Drops an owner's waiting searches. One already sent is still waited for (one at a time), then its answer dropped.
function Q.cancel(owner)
  for i = #Q.list, 1, -1 do
    if Q.list[i].owner == owner then Q.list[i].cancelled = true; table.remove(Q.list, i) end
  end
  if Q.busy and Q.busy.owner == owner then Q.busy.cancelled = true end
end

-- Runs fn once nothing of ours is in flight and the auction house takes searches (before any queued search).
function Q.whenIdle(fn)
  Q.waiters[#Q.waiters + 1] = fn
  Q.pump()
end

local function finish(job)
  if Q.busy == job then Q.busy = nil end
  job.token = nil
  later(0.05)
  notify()
end

local function startTimer(job)
  local token = {}
  job.token = token
  C_Timer.After(job.timeout or TIMEOUT, function()
    if Q.busy == job and job.token == token then Q.noAnswer(job) end
  end)
end

-- No answer (or a failure): ask again after a pause; after MAX_TRIES tell the caller "no answer".
function Q.noAnswer(job)
  finish(job)
  if job.cancelled then return end
  if job.tries < MAX_TRIES then
    safe(job.onRetry, job.tries)
    C_Timer.After(BACKOFF[job.tries] or BACKOFF[#BACKOFF], function()
      if job.cancelled then return end
      if job.reset then job.reset() end
      Q.add(job, job.front)
    end)
  else
    safe(job.onFail, "noanswer")
  end
end

local function again(job)
  finish(job)
  job.tries = job.tries - 1
  if job.reset then job.reset() end
  Q.add(job, true)
end

-- An item search waits until the client knows its ItemKey (asking for it loads it): the server may ignore a search
-- for a key the client hasn't got yet. At most KEY_WAIT seconds; the wait uses up no try.
local function keyReady(job)
  if job.kind ~= "items" or job.keyKnown then return true end
  local f = AH().GetItemKeyInfo
  if type(f) ~= "function" then job.keyKnown = true; return true end
  local okCall, info = pcall(f, job.key)
  if not okCall or info ~= nil then job.keyKnown = true; return true end
  job.keyDeadline = job.keyDeadline or (now() + KEY_WAIT)
  if now() >= job.keyDeadline then job.keyKnown = true; return true end
  return false
end

-- The throttle has stayed shut with searches waiting: say so once, and every waiting search hears "stuck".
local function setStuck(on)
  if (Q.stuck and true or false) == on then return end
  Q.stuck = on or nil
  if on then
    Q.stuckCount = (Q.stuckCount or 0) + 1
    local list = Q.list
    Q.list = {}
    for _, job in ipairs(list) do
      job.cancelled = true
      safe(job.onFail, "stuck")
    end
  end
  notify()
end

function Q.pump()
  if Q.busy then return end
  if Q.blizzard and now() >= (Q.blizzardUntil or 0) then Q.blizzard = nil end
  local pending = #Q.list > 0 or #Q.waiters > 0
  if not pending then return end
  if Q.action then later(0.3); return end   -- a post, cancel or purchase is out: it is answered first
  if not ready() then
    -- a full scan keeps the server busy for a while: that is no stuck throttle
    if ns.scanning and ns.scanning() then Q.notReadySince = nil end
    Q.notReadySince = Q.notReadySince or now()
    if #Q.list > 0 and now() - Q.notReadySince >= STUCK_AFTER then setStuck(true) end
    later(0.3)
    return
  end
  Q.notReadySince = nil
  if Q.stuck then setStuck(false) end
  if now() < Q.pausedUntil then later(0.3); return end
  if #Q.waiters > 0 then
    local fn = table.remove(Q.waiters, 1)
    safe(fn)
    later(0.3)
    return
  end
  local wait = Q.budgetWait()
  if wait > 0 then
    local was = Q.budgetUntil
    Q.budgetUntil = now() + wait
    if not was or now() >= was then notify() end
    later(math.min(wait, 1))
    return
  end
  if Q.budgetUntil then Q.budgetUntil = nil; notify() end
  local pick, held
  for i, job in ipairs(Q.list) do
    if allowed(job) then
      if keyReady(job) then pick = table.remove(Q.list, i); break end
      held = true
    end
  end
  if not pick then later(held and 0.3 or 0.5); return end   -- background searches must wait, or a key is loading
  pick.tries = pick.tries + 1
  Q.busy = pick
  Q.sentAt = now()
  Q.own = true
  local okSend, err = pcall(pick.send)
  Q.own = nil
  if not okSend then report(err); Q.noAnswer(pick); return end
  startTimer(pick)
  notify()
end

-- The server dropped a message (too many at once). Our search in flight is asked again as soon as it may go, without
-- using up a try; an action (a post, a purchase) hears it too: it wasn't sent.
function Q.dropped()
  Q.lastDrop = now()
  Q.drops = (Q.drops or 0) + 1
  local a = Q.action
  if a and a.onDropped then safe(a.onDropped) end
  local job = Q.busy
  if not job then return end
  job.drops = (job.drops or 0) + 1
  if job.drops > MAX_DROPS then Q.noAnswer(job); return end
  finish(job)
  job.tries = job.tries - 1
  if job.reset then job.reset() end
  if not job.cancelled then Q.add(job, true) end
end

-- Every auction house search event comes through here.
function Q.onEvent(e, ...)
  if e == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or e == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED"
      or e == "AUCTION_HOUSE_BROWSE_FAILURE" then
    Q.lastBrowseEvent = now()
    if Q.blizzard then
      -- the answer to Blizzard's own search: theirs, not ours
      Q.blizzard = nil
      Q.pausedUntil = now() + 0.5
      later(0.6)
      return
    end
  end
  local job = Q.busy
  if not job or not job.handles(e, ...) then return end   -- not the answer to our search: ignored
  if job.cancelled then finish(job); return end
  local okE, r = pcall(job.onEvent, e, ...)
  if not okE then report(r); finish(job); return end
  if r == true then finish(job)
  elseif r == "again" then again(job)
  elseif r == "fail" then Q.noAnswer(job)
  else startTimer(job) end   -- asked for more: wait again
end

-- Blizzard's own search started: our browse in flight would be mixed up with theirs, so it goes back in the queue,
-- and background searches wait until theirs is answered.
function Q.blizzardSearch(isBrowse)
  Q.blizzardUntil = now() + (isBrowse and BLIZZARD_PAUSE or 2)
  Q.pausedUntil = math.max(Q.pausedUntil, Q.blizzardUntil)
  if isBrowse then Q.blizzard = true end
  local job = Q.busy
  if isBrowse and job and job.kind == "browse" then
    Q.busy, job.token = nil, nil
    job.tries = job.tries - 1
    if not job.cancelled then
      if job.reset then job.reset() end
      table.insert(Q.list, 1, job)
    end
  end
  later(0.3)
end

-- Every C_AuctionHouse search, whoever sends it: counted for the budget, and one that isn't ours (another addon's,
-- or Blizzard's own) is handled like Blizzard's search, so its answer is never read as ours.
local SEARCH_CALLS = {
  SendBrowseQuery = "browse", SearchForFavorites = "browse", SearchForItemKeys = "browse",
  RequestMoreBrowseResults = "more", SendSearchQuery = "search", SendSellSearchQuery = "search",
  RequestMoreItemSearchResults = "more", RequestMoreCommoditySearchResults = "more",
}
local COUNTED = { SendBrowseQuery = true, SearchForFavorites = true, SearchForItemKeys = true, SendSearchQuery = true,
  SendSellSearchQuery = true }
function Q.onCall(name)
  if COUNTED[name] then Q.noteSend() end
  if Q.own then return end
  local kind = SEARCH_CALLS[name]
  if not kind then return end
  Q.foreign = (Q.foreign or 0) + 1
  Q.blizzardSearch(kind == "browse" or (name == "RequestMoreBrowseResults"))
end
local hookedCalls
function Q.hookCalls()
  local api = rawget(_G, "C_AuctionHouse")
  if hookedCalls or type(api) ~= "table" or type(hooksecurefunc) ~= "function" then return end
  hookedCalls = true
  for name in pairs(SEARCH_CALLS) do
    if type(api[name]) == "function" then
      pcall(hooksecurefunc, api, name, function() Q.onCall(name) end)
    end
  end
end
Q.hookCalls()

---------------------------------------------------------------------------------------------------------------------
-- Searches

-- The rows of a browse answer, page after page. send() sends the first request; the rows kept are item `id`'s, or
-- all of them with opts.all. Each "more" page only reads what it added, never the whole list again.
local function browseJob(job, id, opts, cb, send)
  local entries, pages, readN, stall
  function job.reset() entries, pages, readN, stall = {}, 0, 0, 0 end
  job.reset()
  job.send = send
  function job.handles(e)
    return e == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or e == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED"
      or e == "AUCTION_HOUSE_BROWSE_FAILURE"
  end
  function job.onEvent(e, added)
    if e == "AUCTION_HOUSE_BROWSE_FAILURE" then return "fail" end
    local list, from
    if e == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" and type(added) == "table" then
      list, from = added, 1
      readN = readN + #added
    else
      list = call("GetBrowseResults") or {}
      if pages > 0 and #list >= readN then
        from = readN + 1   -- the list grew by the page asked for: only the new rows
      else
        entries, from = {}, 1
      end
      readN = #list
    end
    local before = #entries
    for i = from, #list do
      local r = list[i]
      local key = r and r.itemKey
      if type(key) == "table" and (opts.all or okv(key.itemID) == id) then
        entries[#entries + 1] = { itemKey = key, minPrice = okv(r.minPrice), totalQuantity = okv(r.totalQuantity) }
      end
    end
    if pages > 0 and #list < from and #entries == before then stall = stall + 1 else stall = 0 end
    local full = call("HasFullBrowseResults") == true
    if not full and pages < Q.limits.browsePages and readN < Q.limits.browseRows and stall < 2 then
      pages = pages + 1
      if opts.onProgress then pcall(opts.onProgress, #entries) end
      own("RequestMoreBrowseResults")
      return false
    end
    if #entries == 0 and full and opts.confirmEmpty and not job.confirmed then
      job.confirmed = true
      return "again"
    end
    Q.lastBrowse = { text = job.text, id = id, full = full, n = #entries, pages = pages }
    cb({ ok = true, full = full, entries = entries })
    return true
  end
  function job.onFail(why) cb({ ok = false, why = why }) end
  return Q.add(job, opts.front)
end

-- A browse by name, as Blizzard's Search button sends it, keeping the rows of item `id`.
-- cb({ ok = true, full = all pages came, entries = { { itemKey, minPrice, totalQuantity } } }) or cb({ ok = false,
-- why = "noanswer" | "stuck" | "closed" }).
-- opts: owner, front, background, confirmEmpty (ask once more before believing "none"), onRetry; all (keep every
-- row, not only item `id`'s) and filters / classes (the quality and item class filters to send, as Blizzard's own
-- filter menu does: Shard flips' Search now); onProgress(rows so far) as each further page is asked for.
function Q.browse(text, id, opts, cb)
  opts = opts or {}
  local job = { kind = "browse", owner = opts.owner, background = opts.background, onRetry = opts.onRetry, text = text,
    what = ('browse "%s" for item %s'):format(tostring(text), tostring(id)) }
  return browseJob(job, id, opts, cb, function()
    AH().SendBrowseQuery({ searchString = text, minLevel = 0, maxLevel = 0, filters = opts.filters or {},
      itemClassFilters = opts.classes, sorts = browseSorts() })
  end)
end

-- Many items in one request (C_AuctionHouse.SearchForItemKeys, up to 100 ItemKeys each): the answer is browse rows,
-- the lowest price and how many are up per key. The keys must come from a browse or a scan, never be made by hand.
-- Only a function: nothing calls it by itself (nothing searches without a click). cb as Q.browse's, once, with
-- every request's rows; a request without an answer makes the whole answer { ok = false }.
Q.KEYS_PER_SEARCH = 100
function Q.searchKeys(itemKeys, opts, cb)
  opts = opts or {}
  local chunks, cur = {}, nil
  for _, k in ipairs(itemKeys or {}) do
    if not cur or #cur >= Q.KEYS_PER_SEARCH then cur = {}; chunks[#chunks + 1] = cur end
    cur[#cur + 1] = k
  end
  if #chunks == 0 then cb({ ok = true, full = true, entries = {} }); return nil end
  local all, full, left, failed = {}, true, #chunks, false
  local jobs = {}
  for i, keys in ipairs(chunks) do
    local job = { kind = "browse", owner = opts.owner, background = opts.background, onRetry = opts.onRetry,
      text = "", what = ("%d ItemKeys (part %d of %d)"):format(#keys, i, #chunks) }
    jobs[i] = browseJob(job, nil, { all = true, front = opts.front }, function(answer)
      if failed then return end
      if not answer.ok then
        failed = true
        for _, j in ipairs(jobs) do if j ~= job then j.cancelled = true end end
        cb({ ok = false, why = answer.why })
        return
      end
      for _, e in ipairs(answer.entries) do all[#all + 1] = e end
      if not answer.full then full = false end
      left = left - 1
      if left == 0 then cb({ ok = true, full = full, entries = all }) end
    end, function() AH().SearchForItemKeys(keys, browseSorts()) end)
  end
  return jobs
end

-- The auctions of one ItemKey (from a browse). cb(key, full, final) each time results arrive; read them with
-- GetNumItemSearchResults(key) / GetNumCommoditySearchResults(key.itemID). opts: owner, front, commodity,
-- onRetry, onFail.
function Q.items(key, opts, cb)
  opts = opts or {}
  local job = { kind = "items", owner = opts.owner, background = opts.background, onRetry = opts.onRetry, key = key,
    what = (opts.commodity and "commodity " or "items ") .. Q.keyText(key) }
  local pages
  function job.reset() pages = 0 end
  job.reset()
  function job.send() AH().SendSearchQuery(key, itemSorts(), true) end
  function job.handles(e, arg)
    if opts.commodity then
      return (e == "COMMODITY_SEARCH_RESULTS_UPDATED" or e == "COMMODITY_SEARCH_RESULTS_ADDED") and arg == key.itemID
    end
    return (e == "ITEM_SEARCH_RESULTS_UPDATED" or e == "ITEM_SEARCH_RESULTS_ADDED") and Q.sameKey(arg, key)
  end
  function job.onEvent()
    local full
    if opts.commodity then full = call("HasFullCommoditySearchResults", key.itemID) == true
    else full = call("HasFullItemSearchResults", key) == true end
    if not full and pages < MAX_PAGES then
      pages = pages + 1
      if opts.commodity then own("RequestMoreCommoditySearchResults", key.itemID)
      else own("RequestMoreItemSearchResults", key) end
      cb(key, false, false)
      return false
    end
    cb(key, full, true)
    return true
  end
  function job.onFail(why) if opts.onFail then opts.onFail(why) end end
  return Q.add(job, opts.front)
end

-- Your auctions (QueryOwnedAuctions), through the queue like any search: the server throttles it the same way, and
-- one sent beside one of ours can be dropped. One waiting at a time (a second ask moves it ahead if it is front).
-- cb(true) when OWNED_AUCTIONS_UPDATED came, cb(false, why) when it didn't. opts: front, sorts.
function Q.owned(opts, cb)
  opts = opts or {}
  for i, j in ipairs(Q.list) do
    if j.kind == "owned" and not j.cancelled then
      if opts.front and not j.front then table.remove(Q.list, i); Q.add(j, true) end
      if cb then j.cbs[#j.cbs + 1] = cb end
      return j
    end
  end
  local job = { kind = "owned", owner = opts.owner or "owned", what = "your auctions", cbs = { cb } }
  function job.send() AH().QueryOwnedAuctions(opts.sorts or itemSorts()) end
  function job.handles(e) return e == "OWNED_AUCTIONS_UPDATED" end
  function job.onEvent()
    for _, f in ipairs(job.cbs) do safe(f, true) end
    return true
  end
  function job.onFail(why) for _, f in ipairs(job.cbs) do safe(f, false, why) end end
  return Q.add(job, opts.front)
end

---------------------------------------------------------------------------------------------------------------------
-- The action gate: a post, a cancel, a bid or buyout, a commodity price quote or its confirm. One at a time, never
-- while one of our searches is out or the server refuses messages; our searches wait while one is out. The caller
-- ends it (Q.actEnd) when the answer came or it gave up waiting; a forgotten one lets go after ACT_SAFETY seconds.

local ACT_WHY = {
  action = "Waiting for the auction house to answer the last action.",
  search = "The auction house is answering a search: try again in a moment.",
  busy = "The auction house is busy: try again in a moment.",
}
function Q.actText(why) return ACT_WHY[why] or ACT_WHY.busy end

-- true, or false and why ("action", "search", "busy").
function Q.actFree()
  if Q.action then return false, "action" end
  if Q.busy then return false, "search" end
  if not ready() then return false, "busy" end
  return true
end

-- Starts an action of `kind`: the gate, or nil and why. opts.onDropped runs when the server drops a message while it
-- is out (it wasn't sent). opts.sent: the call already went out (straight from the click, before this): the gate is
-- taken whatever the throttle says now (a post just sent makes it busy), and its listeners run only now. Look with
-- Q.actFree before the call instead.
function Q.actBegin(kind, opts)
  opts = opts or {}
  local free, why = Q.actFree()
  if not free and not (opts.sent and why ~= "action") then return nil, why end
  local a = { kind = kind, at = now(), onDropped = opts.onDropped }
  Q.action = a
  C_Timer.After(opts.safety or ACT_SAFETY, function()
    if Q.action == a then Q.action = nil; a.expired = true; later(0.05); notify() end
  end)
  notify()
  return a
end

function Q.actEnd(a)
  if a ~= nil and Q.action == a then
    Q.action = nil
    later(0.05)
    notify()
  end
end

---------------------------------------------------------------------------------------------------------------------
-- The action log: every post, cancel, purchase and price request we send, and how it ended, so nothing fails without
-- a word (a post that silently did nothing went unseen for ten days on client 71427). Kept in the saved data
-- (db.actionLog, newest first, the last LOG_KEEP): only words, numbers and true/false, never a secret value.
--   kind  "post", "cancel", "buy" (a buyout, a bid or a commodity purchase) or "quote" (a commodity price request)
--   how   "waiting", "ok" (the auction house answered: it went through, or asked to confirm), "refused" (it said
--         no, why says why), "dropped" (too busy, not sent), "noanswer" (no word in time), "closed" (the auction
--         house closed first), "stopped" (we let go of it: another one started), "cut" (a reload came first)
--   ret   what the call returned ("nil", "true", "false"); silent: a call that answers with a value when it works
--         (PostItem, PostCommodity) gave nothing back, the sign the game didn't send it
--   late  the answer came after we had stopped waiting
-- Three of a kind in a row without an answer (or one silent one): Q.logEnd hands back one plain line for the panel's
-- status line, and says it once in chat.

local LOG_KEEP, LOG_DAYS, SILENT_AFTER = 50, 7, 3
local GROUP = { post = "post", cancel = "cancel", buy = "buy", quote = "buy" }
local WARN = {
  post = "Posting isn't reaching the auction house right now. Use Blizzard's Sell tab meanwhile; /eah status has details.",
  cancel = "Cancelling isn't reaching the auction house right now. Cancel in Blizzard's Auctions tab meanwhile; /eah status has details.",
  buy = "Buying isn't reaching the auction house right now. Use Blizzard's Buy tab meanwhile; /eah status has details.",
}
Q.silent, Q.warned = {}, {}   -- kind group -> no answers in a row; said in chat for this run of them

-- A value fit for the saved data: text (cut short), or a number or true/false as text. A secret is "?".
local function wall() local t = rawget(_G, "time"); return type(t) == "function" and t() or 0 end

local function clean(v, len)
  if v == nil then return nil end
  local secret = rawget(_G, "issecretvalue")
  if type(secret) == "function" then
    local okS, s = pcall(secret, v)
    if not okS or s then return "?" end
  end
  local t = type(v)
  if t == "string" then return v:sub(1, len or 80) end
  if t == "number" or t == "boolean" then return tostring(v) end
  return t
end
Q.clean = clean

local swept
local function logList()
  local d = ns.db and ns.db()
  local list
  if type(d) == "table" then
    if type(d.actionLog) ~= "table" then d.actionLog = {} end
    list = d.actionLog
  else
    Q.memLog = Q.memLog or {}
    list = Q.memLog
  end
  if not swept then
    -- one still waiting from before a reload never got its answer here
    swept = true
    for i = #list, 1, -1 do
      local e = list[i]
      if type(e) ~= "table" then table.remove(list, i) elseif e.how == "waiting" then e.how = "cut" end
    end
  end
  return list
end
Q.logList = logList

-- Notes an action just sent (after its call). o = { ok = the call didn't throw, ret = what it returned (or its error),
-- expect = the call returns a value when it works, qty, note (our own words) }. Returns the entry for Q.logEnd.
function Q.logStart(kind, what, o)
  o = o or {}
  local list = logList()
  local e = { at = wall(), kind = kind, what = clean(what, 60) or "?", how = "waiting" }
  if o.qty ~= nil then e.what = e.what .. " x" .. (clean(o.qty, 10) or "?") end
  if o.note then e.what = e.what .. " (" .. o.note .. ")" end
  if o.ok == false then
    e.ret = "error"
    e.how, e.why = "refused", clean(o.ret, 120)
  else
    e.ret = o.ret == nil and "nil" or clean(o.ret, 20)
    if o.expect and o.ret == nil then e.silent = true end
  end
  table.insert(list, 1, e)
  while #list > LOG_KEEP do table.remove(list) end
  if e.how == "refused" then Q.silent[GROUP[kind] or kind] = 0 end
  return e
end

-- How an action ended. Returns the line to show in the panel's status line when that kind keeps getting no answer,
-- else nil. Only the first ending counts, except an answer that comes after "no answer" or "dropped" (late).
function Q.logEnd(e, how, why)
  if type(e) ~= "table" then return nil end
  local g = GROUP[e.kind] or e.kind
  if e.how ~= "waiting" then
    if (how == "ok" or how == "refused") and (e.how == "noanswer" or e.how == "dropped") then
      e.how, e.late = how, true
      if why ~= nil then e.why = clean(why, 120) end
      Q.silent[g], Q.warned[g] = 0, nil
    end
    return nil
  end
  e.how = how
  if why ~= nil then e.why = clean(why, 120) end
  if how == "noanswer" then
    Q.silent[g] = (Q.silent[g] or 0) + (e.silent and SILENT_AFTER or 1)
    if Q.silent[g] >= SILENT_AFTER and WARN[g] then
      if not Q.warned[g] then
        Q.warned[g] = true
        local say = ns.say
        if say then pcall(say, WARN[g]:sub(1, 1):lower() .. WARN[g]:sub(2)) end
      end
      return WARN[g]
    end
  elseif how ~= "closed" and how ~= "stopped" and how ~= "cut" then
    Q.silent[g], Q.warned[g] = 0, nil
  end
  return nil
end

-- The line for a kind that keeps getting no answer, else nil (a panel shows it when it opens).
function Q.logWarning(kind)
  local g = GROUP[kind] or kind
  if (Q.silent[g] or 0) >= SILENT_AFTER then return WARN[g] end
  return nil
end

-- The last actions that went wrong (refused, dropped, no answer, a silent call), newest first, at most n, from the
-- last LOG_DAYS days.
function Q.logProblems(n)
  local out, cutoff = {}, wall() - LOG_DAYS * 86400
  for _, e in ipairs(logList()) do
    if #out >= (n or 5) then break end
    if type(e) == "table" and (tonumber(e.at) or 0) >= cutoff and (e.silent or (e.how ~= "ok" and e.how ~= "waiting"
        and e.how ~= "stopped" and e.how ~= "closed")) then
      out[#out + 1] = e
    end
  end
  return out
end

-- An entry as one line ("post Linen Cloth: no answer, the call gave nothing back").
local HOW = { ok = "went through", refused = "refused", dropped = "the auction house was too busy", noanswer = "no answer",
  closed = "auction house closed first", stopped = "let go", cut = "cut off by a reload", waiting = "waiting" }
function Q.logText(e)
  local s = ("%s %s: %s"):format(tostring(e.kind), tostring(e.what or "?"), HOW[e.how] or tostring(e.how))
  if e.why and e.why ~= "" then s = s .. " (" .. tostring(e.why) .. ")" end
  if e.late then s = s .. ", answer came late" end
  if e.silent then s = s .. ", the game sent nothing (the call gave back nothing)" end
  return s
end

---------------------------------------------------------------------------------------------------------------------
-- Reading answers (no game calls: the offline tests use these directly)

-- The verdict on a commodity price quote (the server's total for qty) before it can be paid, for the buy panel and
-- Buy this list alike. o = { listed = what the listed auctions cost for qty (nil or 0: not known), max = the most to
-- pay for one (nil: any) }. nil: fine to show and pay. Else { why, text }:
--   stale  far under the listed cost: the answer to an earlier, smaller request (Confirm would buy the new amount)
--   up     more than 5% over the listed cost: the cheapest sold meanwhile
--   max    more than your most for one
function ns.quoteVerdict(total, qty, o)
  o = o or {}
  local money = ns.money or tostring
  qty = math.max(1, qty or 1)
  local listed = o.listed
  if listed and listed > 0 and total < listed * 0.8 then
    return { why = "stale", text = "The quantity changed while the price was on its way, so nothing was bought." }
  end
  if o.max and o.max > 0 and total > o.max * qty then
    return { why = "max", text = ("The price is %s (%s each), over your max of %s each, so nothing was bought."):format(
      money(total), money(math.ceil(total / qty)), money(o.max)) }
  end
  if listed and listed > 0 and total > listed * 1.05 then
    return { why = "up", text = ("The price went up to %s (from %s), so nothing was bought."):format(money(total), money(listed)) }
  end
  return nil
end

-- How far a quantity reaches into dearer auctions (rows cheapest first: { unit, others or qty }): the cheapest and
-- the dearest unit price it takes, and whether the dearest is far above (half again or more) the cheapest.
function ns.quoteSpread(rows, qty)
  local left, low, high = qty or 0, nil, nil
  for _, r in ipairs(rows or {}) do
    if left <= 0 then break end
    local n = r.others or r.qty or 0
    if r.unit and n > 0 then
      low = low or r.unit
      high = r.unit
      left = left - n
    end
  end
  return low, high, (low and high and high >= low * 1.5) and true or false
end

-- Which of an item's ItemKeys to open for a result named wantName: the ones the game names the same, else all of
-- them (then showAll is true and the panel names each auction's version).
function Q.pickKeys(entries, wantName, nameOf)
  local all, match = {}, {}
  local want = wantName and wantName:lower()
  for _, e in ipairs(entries or {}) do
    all[#all + 1] = e.itemKey
    local n = nameOf(e.itemKey)
    if want and n and n:lower() == want then match[#match + 1] = e.itemKey end
  end
  -- third value: whether these are all of the item's versions (only then is their lowest the item's own price)
  if #match > 0 then return match, false, #match == #all end
  -- nothing named the same (or names not loaded): every version, each named, even when there is only one other
  return all, #all > 1 or want ~= nil, true
end

-- Live prices for the result rows of one item ({ name, suffix }) from a browse answer: per row { price, qty },
-- { gone = true } (nobody sells it: only from a complete answer that can tell the versions apart), or nil (can't
-- tell; the row keeps its scan price).
function Q.liveFromBrowse(rows, answer, nameOf)
  local out = {}
  if not answer or not answer.ok then return out end
  local entries = answer.entries or {}
  if #entries == 0 then
    if answer.full then for i in ipairs(rows) do out[i] = { gone = true } end end
    return out
  end
  local function add(acc, e)
    acc = acc or { qty = 0 }
    if e.minPrice and e.minPrice > 0 and (not acc.price or e.minPrice < acc.price) then acc.price = e.minPrice end
    acc.qty = acc.qty + (e.totalQuantity or 0)
    return acc
  end
  local versions = false
  for _, r in ipairs(rows) do if (r.suffix or 0) ~= 0 then versions = true end end
  if not versions then
    local acc
    for _, e in ipairs(entries) do acc = add(acc, e) end
    for i in ipairs(rows) do out[i] = acc end
    return out
  end
  local byName, allNamed = {}, true
  for _, e in ipairs(entries) do
    local n = nameOf(e.itemKey)
    if n then n = n:lower(); byName[n] = add(byName[n], e) else allNamed = false end
  end
  for i, r in ipairs(rows) do
    local hit = r.name and byName[r.name:lower()]
    if hit then out[i] = hit
    elseif allNamed and answer.full then out[i] = { gone = true } end
  end
  return out
end

---------------------------------------------------------------------------------------------------------------------
-- Blizzard's list

-- Shows a name in Blizzard's own search: closes our panels, waits until the auction house takes searches and none
-- of ours is out, then does what pressing Blizzard's Search does (SearchBar:StartSearch). Asks once more when no
-- answer comes. Our panel's closing used to fire a live-price search in the same frame, so Blizzard's search went
-- out while the auction house was busy and came back "No items found".
function Q.showInBlizzard(name)
  if ns.closeBuy then ns.closeBuy() end
  if ns.closeSearch then ns.closeSearch() end
  Q.cancel("buy")
  Q.cancel("live")
  local bar = _G.AuctionHouseFrame and AuctionHouseFrame.SearchBar
  if not bar or not name then return end
  bar:SetSearchText(name)
  Q.whenIdle(function()
    -- a category picked on the left would limit the search to it ("No items found" for a sword under Consumables)
    local cats = AuctionHouseFrame.GetCategoriesList and AuctionHouseFrame:GetCategoriesList()
    if cats and cats.GetSelectedCategory and cats:GetSelectedCategory() and cats.SetSelectedCategory then
      pcall(cats.SetSelectedCategory, cats, nil)
    end
    local sentAt = now()
    bar:SetSearchText(name)
    bar:StartSearch()
    C_Timer.After(3, function()
      if (Q.lastBrowseEvent or 0) < sentAt and AuctionHouseFrame:IsShown() then
        bar:SetSearchText(name)
        bar:StartSearch()
      end
    end)
  end)
end

---------------------------------------------------------------------------------------------------------------------
-- /eah debug

function Q.debugLines()
  local out = {}
  out[#out + 1] = ("search queue: %s in flight, %d waiting%s%s"):format(Q.busy and Q.busy.what or "nothing", #Q.list,
    Q.blizzard and ", Blizzard's search running" or "", now() < Q.pausedUntil and ", paused" or "")
  local _, budgetN = Q.budgetWait(), 0
  for _, at in ipairs(Q.sends) do if now() - at < BUDGET_SECS then budgetN = budgetN + 1 end end
  out[#out + 1] = ("searches this minute: %d of %d; dropped: %d; others' searches seen: %d; stuck: %s (%d times)%s"):format(
    budgetN, BUDGET, Q.drops or 0, Q.foreign or 0, Q.stuck and "yes" or "no", Q.stuckCount or 0,
    Q.action and (", action out: " .. tostring(Q.action.kind)) or "")
  if Q.lastError then out[#out + 1] = "last error in a search callback: " .. Q.lastError end
  for i, job in ipairs(Q.list) do
    if i > 5 then out[#out + 1] = "    ..."; break end
    out[#out + 1] = ("    %d. %s%s"):format(i, job.what or "?", job.background and " (background)" or "")
  end
  if Q.lastBrowse then
    local b = Q.lastBrowse
    out[#out + 1] = ('last browse: "%s" item %s: %d rows%s'):format(b.text, tostring(b.id), b.n, b.full and "" or " (incomplete)")
  end
  if ns.buyKeys then
    local keys, showAll = ns.buyKeys()
    if keys then
      out[#out + 1] = ("buy panel ItemKeys%s:"):format(showAll and " (every version)" or "")
      for _, k in ipairs(keys) do out[#out + 1] = ("    %s  %s"):format(Q.keyText(k), tostring(Q.nameOf(k) or "?")) end
    else
      out[#out + 1] = "buy panel ItemKeys: none yet"
    end
  end
  return out
end

---------------------------------------------------------------------------------------------------------------------
-- Events

local hooked
local function hook()
  local ah = _G.AuctionHouseFrame
  if hooked or not ah then return end
  hooked = true
  if ah.SendBrowseQueryInternal then hooksecurefunc(ah, "SendBrowseQueryInternal", function() Q.blizzardSearch(true) end) end
  if ah.QueryItem then hooksecurefunc(ah, "QueryItem", function() Q.blizzardSearch(false) end) end
  -- the favourites star (and opening the auction house with favourites) sends a browse that isn't a
  -- SendBrowseQueryInternal; its answer is a browse answer too and must not be read as ours
  if ah.QueryAll then
    hooksecurefunc(ah, "QueryAll", function(_, context)
      local fav = _G.AuctionHouseSearchContext and AuctionHouseSearchContext.AllFavorites
      Q.blizzardSearch(fav ~= nil and context == fav)
    end)
  end
end

-- The auction house closed: every waiting search, and the one out, hears "closed" (so nobody waits for ever), and
-- whatever they queue in answer is let go too.
function Q.closed()
  local list, busy = Q.list, Q.busy
  Q.list, Q.busy, Q.waiters, Q.blizzard, Q.action = {}, nil, {}, nil, nil
  Q.notReadySince, Q.stuck, Q.budgetUntil = nil, nil, nil
  if busy then busy.token = nil; table.insert(list, 1, busy) end
  for _, job in ipairs(list) do
    if not job.cancelled then
      job.cancelled = true
      safe(job.onFail, "closed")
    end
  end
  for _, job in ipairs(Q.list) do job.cancelled = true end
  Q.list, Q.busy = {}, nil
  -- an action still waiting for its word won't get it now
  for _, e in ipairs(logList()) do if type(e) == "table" and e.how == "waiting" then e.how = "closed" end end
  notify()
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
    "AUCTION_HOUSE_BROWSE_FAILURE", "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED",
    "COMMODITY_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_ADDED", "OWNED_AUCTIONS_UPDATED",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "ITEM_KEY_ITEM_INFO_RECEIVED",
    "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" }) do
  pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function(_, e, ...)
  if e == "AUCTION_HOUSE_SHOW" then hook(); Q.hookCalls(); return end
  if e == "AUCTION_HOUSE_CLOSED" then Q.closed(); return end
  if e == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then Q.dropped(); return end
  if e == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" or e == "ITEM_KEY_ITEM_INFO_RECEIVED" then later(0); notify(); return end
  Q.onEvent(e, ...)
end)
