"""Every player action confirms it happened (2026-12-17): the action gate and queue (AHQuery.lua) replayed through
realistic event orders, the action log (went through / refused / no answer, saved, capped, never a secret value), the
"isn't reaching the auction house" line after three unanswered actions (or one post call that gave back nothing, the
client 71427 bug), the call-first order in every click (the post, confirm, cancel and buy calls go out before the
gate's listeners and panel refreshes run), the patch-day self-check and /eah status's Recent problems (Health.lua).

Called from tests/run.py (actions(source_of, setups))."""
from lupa import lua51

WALLCLOCK = """
WALL = 1800000000
function time() return WALL end
SECRETS = {}
function issecretvalue(v) return v ~= nil and SECRETS[v] == true end
"""

CLOCK = WALLCLOCK + """
NOW = 1000
TIMERS = {}
C_Timer = { After = function(s, fn) TIMERS[#TIMERS + 1] = { at = NOW + s, fn = fn } end }
function GetTime() return NOW end
function advance(s)
  local stop = NOW + s
  while true do
    local best
    for i, t in ipairs(TIMERS) do if t.at <= stop and (not best or t.at < TIMERS[best].at) then best = i end end
    if not best then break end
    local t = table.remove(TIMERS, best)
    if t.at > NOW then NOW = t.at end
    t.fn()
  end
  NOW = stop
end
"""

SELL_SETUP = """
MONEY = 100000
function GetMoney() return MONEY end
wipe = wipe or function(t) for k in pairs(t) do t[k] = nil end return t end
ERR_AUCTION_STARTED, ERR_AUCTION_REMOVED = "Auction created.", "Auction cancelled."
ORDER = {}
POST_RETURNS = false   -- what PostCommodity gives back: false when it works; nothing on client 71427
BAGS = 20
READY = true
LOC = { IsValid = function() return true end }
ItemLocation = { CreateFromBagAndSlot = function() return LOC end }
C_Item.GetItemID = function() return 2589 end
C_Item.GetItemLink = function() return nil end
C_Item.DoesItemExist = function() return true end
C_Item.GetItemCount = function() return BAGS end
local function note(name, ...) ORDER[#ORDER + 1] = name end
C_AuctionHouse = {
  SupportsCopperValues = function() return true end,
  PostCommodity = function() note("PostCommodity"); return POST_RETURNS end,
  ConfirmPostCommodity = function() note("ConfirmPostCommodity"); return true end,
  CancelAuction = function() note("CancelAuction") end,
  CanCancelAuction = function() return true end,
  GetCancelCost = function() return 100 end,
  CalculateCommodityDeposit = function(_, _, q) return 2 * q end,
  GetAvailablePostCount = function() return 20 end,
  GetItemCommodityStatus = function() return 2 end,
  GetItemKeyFromItem = function() return { itemID = 2589, itemLevel = 0, itemSuffix = 0 } end,
  IsThrottledMessageSystemReady = function() return READY end,
  SendSearchQuery = function() note("SendSearchQuery") end,
  GetItemKeyInfo = function() return {} end,
  GetNumCommoditySearchResults = function() return 0 end,
  GetCommoditySearchResultInfo = function() return nil end,
  HasFullCommoditySearchResults = function() return true end,
  QueryOwnedAuctions = function() note("QueryOwnedAuctions") end,
}
AuctionHouseUtil = { GetErrorText = function() return "You can't cancel that." end }
AuctionHouseFrame = CreateFrame("Frame", "AuctionHouseFrame")
"""


def actions(source_of, S):
    failures = []

    def check(cond, what):
        if not cond:
            failures.append("actions: " + what)

    failures += queue_replay(source_of, S, check)
    failures += sell_paths(source_of, S, check)
    failures += buy_paths(source_of, S, check)
    failures += health_paths(source_of, S, check)
    return failures


def new_lua(source_of):
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(source_of("tests/mock.lua"))
    run = lua.eval("function(src, name, ...) local f = assert(loadstring(src, name)); return f(...) end")
    return lua, run


def queue_replay(source_of, S, check):
    """The gate and the queue through the orders the auction house really answers in."""
    lua, run = new_lua(source_of)
    lua.execute(S["QUEUE_SETUP"])
    lua.execute(WALLCLOCK)
    ns = lua.table()
    said = []
    ns.say = lambda m: said.append(m)
    run(source_of("AHQuery.lua"), "AHQuery.lua", "EverlookDBAuctions", ns)
    Q = ns.ahq
    G = lua.globals()
    key = G.KEY
    results = lua.eval("function(...) return { ... } end")
    entry = lua.eval("function(k, p, q) return { itemKey = k, minPrice = p, totalQuantity = q } end")

    def sent():
        return [G.SENT[i].kind for i in range(1, len(G.SENT) + 1)]

    def reset():
        G.advance(2)
        G.SENT = lua.table()
        G.READY = True

    # a slow answer (4.9 s, just inside the wait) is taken: asked once, no retry
    reset()
    got, retries = [], []
    Q["items"](key(80), lua.table(owner="buy", front=True, onRetry=lambda n: retries.append(n)),
               lambda k, full, final: got.append(final))
    G.advance(0.1)
    G.advance(4.8)
    Q.onEvent("ITEM_SEARCH_RESULTS_UPDATED", key(80))
    G.advance(10)
    check(got == [True] and retries == [] and sent() == ["items"], f"slow answer taken once: {got} {retries} {sent()}")

    # an answer after we gave up on it (it came during the pause before asking again) is not taken; the search is
    # asked again and that answer counts, once
    reset()
    got.clear()
    retries.clear()
    Q["items"](key(81), lua.table(owner="buy", front=True, onRetry=lambda n: retries.append(n)),
               lambda k, full, final: got.append(final))
    G.advance(0.1)
    G.advance(5.0)   # timed out: a retry after 1 s
    check(retries == [1] and Q.busy is None, f"gave up on the first try: {retries}")
    Q.onEvent("ITEM_SEARCH_RESULTS_UPDATED", key(81))   # the late answer
    check(got == [], f"a late answer while nothing is out is not read: {got}")
    G.advance(1.5)
    check(sent() == ["items", "items"], f"asked again: {sent()}")
    Q.onEvent("ITEM_SEARCH_RESULTS_UPDATED", key(81))
    G.advance(10)
    check(got == [True], f"then answered once: {got}")

    # dropped messages: the search in flight is asked again at once (no try used), twice, then answered
    reset()
    answers = []
    G.BROWSE.results = results(entry(key(82), 10, 1))
    G.BROWSE.full = True
    Q.browse("Drops", 82, lua.table(owner="buy", front=True), lambda a: answers.append(a))
    G.advance(0.1)
    Q.dropped()
    G.advance(0.1)
    Q.dropped()
    G.advance(0.1)
    check(sent() == ["browse", "browse", "browse"] and Q.busy.tries == 1, f"dropped twice: sent again, same try: {sent()}")
    Q.onEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    check(len(answers) == 1 and answers[0].ok, "then answered")

    # a post goes out while a search is out: the gate says no (and why), nothing is taken; once answered, it is free
    reset()
    Q["items"](key(83), lua.table(owner="live", background=True), lambda *a: None)
    G.advance(0.1)
    free, why = Q.actFree()
    check(free is False and why == "search", f"a search is out: {why}")
    check(Q.actBegin("post") == (None, "search"), "no gate while a search is out")
    Q.onEvent("ITEM_SEARCH_RESULTS_UPDATED", key(83))
    check(Q.actFree() is True, "free once the search is answered")

    # the call already went: the gate is taken even though the throttle is busy right after it (a post just sent);
    # a plain actBegin isn't
    reset()
    G.READY = False
    check(Q.actBegin("post") == (None, "busy"), "not free while the throttle is busy")
    a = Q.actBegin("post", lua.table(sent=True))
    check(a is not None and lua.eval("rawequal")(Q.action, a), "taken after the call even with the throttle busy")
    G.READY = True
    # a search waits while the action is out; a dropped message tells the action, not the waiting search
    heard = []
    a.onDropped = lambda: heard.append(1)
    Q.browse("Behind", 84, lua.table(owner="buy", front=True), lambda x: None)
    G.advance(1)
    Q.dropped()
    check(sent() == [] and heard == [1], f"the action hears the drop; the search still waits: {sent()} {heard}")
    # no answer ever and nobody ends it: the gate lets go after 30 s and the search goes
    G.advance(30)
    check(Q.action is None and sent() == ["browse"], f"a forgotten action lets go, then the search goes: {sent()}")
    Q.onEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")

    # the action log: three without an answer in a row give the line, chat once; an answer resets it
    said.clear()
    ws = []
    for i in range(3):
        e = Q.logStart("post", f"Linen Cloth x{i}", lua.table(ok=True, ret=False, expect=True))
        ws.append(Q.logEnd(e, "noanswer"))
    check(ws[0] is None and ws[1] is None and ws[2] is not None and "Posting isn't reaching the auction house" in ws[2],
          f"the third no answer gives the line: {ws}")
    check("Blizzard's Sell tab" in ws[2] and "/eah status" in ws[2], f"says what to do: {ws[2]}")
    check(len(said) == 1 and said[0].startswith("posting isn't reaching"), f"said once in chat: {said}")
    e = Q.logStart("post", "Wool Cloth", lua.table(ok=True, ret=False, expect=True))
    check(Q.logEnd(e, "noanswer") is not None and len(said) == 1, "a fourth: the line again, chat not again")
    check(Q.logWarning("post") is not None and Q.logWarning("buy") is None, "only posting is flagged")
    # an answer after we gave up: the entry turns into went through (late), the run of no answers ends
    check(Q.logEnd(e, "ok") is None and e.how == "ok" and e.late is True, f"late answer: {e.how} {e.late}")
    check(Q.logWarning("post") is None, "an answer clears the line")
    # a refused one is an answer too
    for i in range(2):
        Q.logEnd(Q.logStart("cancel", "Thing", lua.table(ok=True)), "noanswer")
    Q.logEnd(Q.logStart("cancel", "Thing", lua.table(ok=True)), "refused", "Not enough money")
    check(Q.logEnd(Q.logStart("cancel", "Thing", lua.table(ok=True)), "noanswer") is None, "refused breaks the run")
    # a buy and a price request share one run; one that is let go (stopped) or cut by closing doesn't count either way
    for k in ("quote", "buy"):
        Q.logEnd(Q.logStart(k, "Linen Cloth", lua.table(ok=True)), "noanswer")
    Q.logEnd(Q.logStart("buy", "Linen Cloth", lua.table(ok=True)), "stopped")
    w = Q.logEnd(Q.logStart("quote", "Linen Cloth", lua.table(ok=True)), "noanswer")
    check(w is not None and "Buying isn't reaching" in w and "Buy tab" in w, f"buying: {w}")
    # a call that threw: refused with its error, at once
    e = Q.logStart("post", "Bad", lua.table(ok=False, ret="bad argument #1"))
    check(e.how == "refused" and e.ret == "error" and e.why == "bad argument #1", f"error: {e.how} {e.why}")
    # one silent post (the call gave back nothing where it answers true or false) that gets no answer: at once
    Q.logEnd(Q.logStart("post", "Ok", lua.table(ok=True, ret=False, expect=True)), "ok")
    e = Q.logStart("post", "Linen Cloth", lua.table(ok=True, ret=None, expect=True))
    check(e.silent is True and e.ret == "nil", "nothing given back: marked")
    w = Q.logEnd(e, "noanswer")
    check(w is not None and "Posting" in w, f"one silent post without an answer is enough: {w}")
    check("the game sent nothing" in Q.logText(e), Q.logText(e))
    # secrets never reach the log; it keeps the last 50
    lua.execute('SECRETS["Secret Sword"] = true')
    e = Q.logStart("post", "Secret Sword", lua.table(ok=True, ret="Secret Sword"))
    check(e.what == "?" and e.ret == "?", f"a secret is '?': {e.what} {e.ret}")
    for i in range(60):
        Q.logStart("cancel", f"n{i}", lua.table(ok=True))
    check(len(Q.logList()) == 50, f"capped at 50: {len(Q.logList())}")
    # the auction house closes: what still waits for its word is closed, not no answer
    e = Q.logStart("buy", "Waiting", lua.table(ok=True))
    Q.closed()
    check(e.how == "closed", f"closed: {e.how}")
    Q.logEnd(Q.logStart("post", "Refused one", lua.table(ok=True)), "refused", "Not enough money")
    Q.logEnd(Q.logStart("buy", "Silent one", lua.table(ok=True)), "noanswer")
    probs = [p.what for p in Q.logProblems(5).values()]
    check(probs[:2] == ["Silent one", "Refused one"] and "Waiting" not in probs, f"problems: newest that went wrong: {probs}")
    return []


def sell_paths(source_of, S, check):
    """Quick sell and Sell all (Sell.lua's postJob, confirmJob, cancelAuction): the call first, then the gate and its
    listeners; every outcome logged; the line after three unanswered posts, or one silent post."""
    lua, run = new_lua(source_of)
    lua.execute(CLOCK)
    lua.execute(SELL_SETUP)
    ns = lua.table()
    db = run(S["CRAFT_SETUP"], "setup", ns)
    said = []
    ns.say = lambda m: said.append(m)
    ns.num = lua.eval("tostring")
    ns.ago = lua.eval("function() return 'a while ago' end")
    ns.variantOf = lua.eval("function(id) return id .. ':0' end")
    ns.latestRow = lua.eval("function() return nil end")
    for name in ["AHQuery.lua", "Skin.lua", "Sell.lua"]:
        run(source_of(name), name, "EverlookDBAuctions", ns)
    G = lua.globals()
    ev = G.MOCK_FRAMES[len(G.MOCK_FRAMES)]   # Sell.lua's event frame, made last
    C, St, Q = ns.sellCore, ns.sellState, ns.ahq
    f = C.makeFrame()
    f.Show(f)
    lua.eval("function(f) for _, k in ipairs({'cur', 'owned', 'own', 'bags', 'list'}) do if type(f[k]) == 'table' then f[k].SetItems = function() end end end end")(f)
    g = lua.table(key="2589:0", id=2589, name="Linen Cloth", count=20, commodity=True,
                  slots=lua.table_from([lua.table_from([0, 1])]))
    C.prepare(g)
    St.sel, St.avail, St.qty, St.unit, St.dur = g, 20, 5, 99, 2
    Q.onChange(lambda: G.ORDER.__setitem__(len(G.ORDER) + 1, "listener"))

    def fire(e, *args):
        ev.scripts.OnEvent(ev, e, *args)

    def order():
        return [G.ORDER[i] for i in range(1, len(G.ORDER) + 1)]

    def fresh():
        G.advance(60)   # past every wait and the rest after a post
        G.ORDER = lua.table()

    def log():
        return db.actionLog

    # the regression: the post call goes out first; the gate's listeners (and Sell's panel refresh) only after it
    fresh()
    job = C.postJob(g, G.LOC, 5, 99, 2)
    o = order()
    check(job is not None and o[:2] == ["PostCommodity", "listener"], f"post call first, then the listeners: {o}")
    check(Q.action is not None, "the gate is held while the post waits")
    e = log()[1]
    check(e.kind == "post" and e.how == "waiting" and e.ret == "false" and not e.silent, f"logged as sent: {e.how} {e.ret}")
    St.systemLine("Auction created.")
    check(e.how == "ok" and Q.action is None, f"the chat line: went through: {e.how}")

    # no answer three times in a row: the third one's status line says so, and chat once
    said.clear()
    lines = []
    for _ in range(3):
        fresh()
        C.postJob(g, G.LOC, 5, 99, 2)
        G.advance(16)
        lines.append(f.status.text)
    check("No word from the auction house" in lines[0] and "isn't reaching" not in lines[1],
          f"the first two say no word: {lines[:2]}")
    check(lines[2].startswith("Posting isn't reaching the auction house"), f"the third: the line: {lines[2]}")
    check(len(said) == 1 and "Blizzard's Sell tab" in said[0], f"once in chat: {said}")
    check(log()[1].how == "noanswer", "logged no answer")
    # the word still comes within 30 s: late, went through, the line is gone
    St.systemLine("Auction created.")
    check(log()[1].how == "ok" and log()[1].late is True and Q.logWarning("post") is None, "a late word counts")

    # client 71427: the post call gives back nothing and the game sends nothing. One is enough for the line.
    fresh()
    said.clear()
    G.POST_RETURNS = None
    C.postJob(g, G.LOC, 5, 99, 2)
    check(log()[1].silent is True and log()[1].ret == "nil", "the silent call is noted")
    G.advance(16)
    check(f.status.text.startswith("Posting isn't reaching"), f"at once: {f.status.text}")
    check(len(said) == 1, f"chat once: {said}")
    G.POST_RETURNS = False

    # a post while one of our searches is out: nothing sent, the status line says why
    fresh()
    Q["items"](lua.table(itemID=7, itemLevel=0, itemSuffix=0), lua.table(owner="live", commodity=True), lambda *a: None)
    G.advance(0.5)
    n = len(log())
    check(C.postJob(g, G.LOC, 5, 99, 2) is None and "PostCommodity" not in order(), f"not posted: {order()}")
    check("answering a search" in f.status.text and len(log()) == n, f"says why, logs nothing: {f.status.text}")
    Q.onEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 7)

    # a dropped message while the post is out and the item still in the bags: too busy, logged as dropped
    fresh()
    C.postJob(g, G.LOC, 5, 99, 2)
    Q.dropped()
    G.advance(1.5)
    check(log()[1].how == "dropped" and "too busy" in f.status.text, f"dropped: {log()[1].how} {f.status.text}")

    # the auction house refuses the post, with its reason
    fresh()
    C.postJob(g, G.LOC, 5, 99, 2)
    fire("UI_ERROR_MESSAGE", 1, "Not enough money")
    fire("AUCTION_HOUSE_POST_ERROR")
    check(log()[1].how == "refused" and log()[1].why == "Not enough money", f"refused: {log()[1].how} {log()[1].why}")

    # after our own "Post anyway?" (sure), the auction house's own ask is confirmed in the same click
    fresh()
    G.POST_RETURNS = True
    job = C.postJob(g, G.LOC, 5, 99, 2, lua.table(sure=True))
    G.POST_RETURNS = False
    check(order()[:2] == ["PostCommodity", "ConfirmPostCommodity"], f"confirmed in the same click: {order()}")
    check(not St.warned, "no second confirm asked")
    St.systemLine("Auction created.")
    check(log()[1].how == "ok", "and went through")
    # without our yes first, the auction house's ask still shows our confirm
    fresh()
    G.POST_RETURNS = True
    C.postJob(g, G.LOC, 5, 99, 2)
    G.POST_RETURNS = False
    check("ConfirmPostCommodity" not in order() and St.warned, f"asks first: {order()}")
    St.warned = None

    # the confirm call goes out first too
    fresh()
    cj = lua.table(name="Linen Cloth", qty=5, unit=10, commodity=True, loc=G.LOC, dur=2, id=2589, key="2589:0")
    check(C.confirmJob(cj) is True, "confirm sent")
    check(order()[:2] == ["ConfirmPostCommodity", "listener"], f"confirm call first: {order()}")
    check(log()[1].kind == "post" and log()[1].ret == "true", "the confirm is logged")
    St.systemLine("Auction created.")
    check(log()[1].how == "ok", "and went through")

    # cancel: the call first; a refusal with its reason; no answer; a late word still counts
    fresh()
    a = lua.table(id=31, name="Linen Cloth")
    check(C.cancelAuction(a) is True and order()[:2] == ["CancelAuction", "listener"], f"cancel call first: {order()}")
    fire("AUCTION_HOUSE_SHOW_ERROR", 5)
    check(log()[1].kind == "cancel" and log()[1].how == "refused" and "can't cancel" in (log()[1].why or ""),
          f"cancel refused: {log()[1].how} {log()[1].why}")
    check(St.cancelPending is None and Q.action is None and "Couldn't cancel" in f.status.text, f.status.text)
    fresh()
    b = lua.table(id=32, name="Wool Cloth")
    C.cancelAuction(b)
    G.advance(6)
    check(log()[1].how == "noanswer" and "No word" in f.status.text, f"cancel no answer: {log()[1].how}")
    fire("AUCTION_CANCELED", 32)
    check(log()[1].how == "ok" and log()[1].late is True, f"late cancel word: {log()[1].how}")

    # the guard Post looks at is worked out without redrawing the panel before the post call
    fresh()
    St.holdLive = None
    lua.execute("C_AuctionHouse.GetNumCommoditySearchResults = function() return 1 end;"
                "C_AuctionHouse.GetCommoditySearchResultInfo = function() return { unitPrice = 100, quantity = 10, numOwnerItems = 0 } end")
    St.sel, St.qty, St.unit = g, 5, 0
    C.request(g.itemKey, True, True)
    G.advance(0.5)
    Q.onEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
    G.advance(2)
    G.ORDER = lua.table()
    marks = []
    real = f.post.SetText
    f.post.SetText = lambda self, t: (marks.append(("text", len(G.ORDER))), real(self, t))
    f.post.scripts.OnClick(f.post)
    posted_at = order().index("PostCommodity") if "PostCommodity" in order() else -1
    check(posted_at == 0, f"Post: the call is the first thing: {order()}")
    check(all(m[1] >= 1 for m in marks), f"no panel redraw before the post call: {marks}")
    return []


def buy_paths(source_of, S, check):
    """The buy panel (Buy.lua) and Buy this list (BuyList.lua) with the real gate: the buy calls go out before the
    gate's listeners run, and every purchase and price request is logged with how it ended."""
    lua, run = new_lua(source_of)
    ns = lua.table()
    run(S["VENDOR_SETUP"], "setup", ns)
    lua.execute(S["BUY_SETUP"])
    run(source_of("AHQuery.lua"), "AHQuery.lua", "EverlookDBAuctions", ns)
    Q = ns.ahq
    run(S["AHQ_FAKE"], "ahq", ns)
    for k in ("cancel", "keyText", "nameOf", "pickKeys", "browse", "items"):
        Q[k] = ns.ahq[k]
    ns.ahq = Q
    for name in ["Skin.lua", "Vendor.lua", "Buy.lua"]:
        run(source_of(name), name, "EverlookDBAuctions", ns)
    ns.calmSecs = 0
    G = lua.globals()
    ev = G.MOCK_FRAMES[len(G.MOCK_FRAMES)]
    tbl = lua.eval("function(...) return { ... } end")
    browse_answer = lua.eval("function(id) return { ok = true, full = true, entries = { { itemKey = { itemID = id } } } } end")
    G.ORDER = lua.table()
    lua.execute("""
      for _, k in ipairs({ "PlaceBid", "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase" }) do
        local was = C_AuctionHouse[k]
        C_AuctionHouse[k] = function(...) ORDER[#ORDER + 1] = k; return was(...) end
      end
    """)
    Q.onChange(lambda: G.ORDER.__setitem__(len(G.ORDER) + 1, "listener"))

    def order():
        return [G.ORDER[i] for i in range(1, len(G.ORDER) + 1)]

    def answer(item_id):
        G.AHQ.browse(browse_answer(item_id))
        G.AHQ["items"](G.AHQ.key, True, True)

    def log():
        return ns.db().actionLog

    G.ITEMS = tbl(lua.table(auctionID=7, buyoutAmount=900, quantity=1, containsOwnerItem=False, timeLeft=3))
    ns.openBuy(lua.table(id=3000, name="Old Sword", quality="uncommon"))
    answer(3000)
    f = G.EverlookAuctionsQueryResults.children[1]
    row = f.list.build(f.list, 1)
    row.item = f.list["items"][1]
    row.scripts.OnClick(row)
    f.buy.scripts.OnClick(f.buy)   # Buy arms Confirm
    G.ORDER = lua.table()
    f.buy.scripts.OnClick(f.buy)   # Confirm
    check(order()[:2] == ["PlaceBid", "listener"], f"buyout call first, then the listeners: {order()}")
    check(log()[1].kind == "buy" and log()[1].what == "Old Sword" and log()[1].how == "waiting", "the purchase is logged")
    G.advance(6)
    check(log()[1].how == "noanswer", f"no word in time: {log()[1].how}")
    ev.scripts.OnEvent(ev, "AUCTION_HOUSE_PURCHASE_COMPLETED", 7)
    check(log()[1].how == "ok" and log()[1].late is True, "the late word counts")

    # a price request (commodities): the call first; answered
    G.IS_COMMODITY = True
    G.ITEMS = tbl()
    G.COMMS = tbl(lua.table(unitPrice=10, quantity=20, numOwnerItems=0))
    G.advance(2)
    ns.openBuy(lua.table(id=2589, name="Linen Cloth", quality="common"))
    answer(2589)
    f.qty.text = "5"
    f.qty.scripts.OnTextChanged(f.qty, True)
    G.ORDER = lua.table()
    f.buy.scripts.OnClick(f.buy)
    check(order()[:2] == ["StartCommoditiesPurchase", "listener"], f"price request first: {order()}")
    check(log()[1].kind == "quote", "the price request is logged")
    ev.scripts.OnEvent(ev, "COMMODITY_PRICE_UPDATED", 10, 50)
    check(log()[1].how == "ok", "answered")
    G.ORDER = lua.table()
    f.buy.scripts.OnClick(f.buy)   # Confirm 50c
    check(order()[:2] == ["ConfirmCommoditiesPurchase", "listener"], f"confirm first: {order()}")
    ev.scripts.OnEvent(ev, "COMMODITY_PURCHASE_FAILED")
    check(log()[1].how == "refused", f"failed purchase: refused: {log()[1].how}")
    f.scripts.OnHide(f)

    # Buy this list: the price request goes out before the listeners as well
    lua, run = new_lua(source_of)
    ns = lua.table()
    run(S["VENDOR_SETUP"], "setup", ns)
    lua.execute(S["BUY_SETUP"])
    run(source_of("AHQuery.lua"), "AHQuery.lua", "EverlookDBAuctions", ns)
    Q = ns.ahq
    run(S["AHQ_FAKE"], "ahq", ns)
    for k in ("cancel", "keyText", "nameOf", "pickKeys", "browse", "items"):
        Q[k] = ns.ahq[k]
    ns.ahq = Q
    run(S["BUYLIST_SETUP"], "buylist", ns)
    for name in ["Skin.lua", "ListImport.lua", "BuyList.lua"]:
        run(source_of(name), name, "EverlookDBAuctions", ns)
    G = lua.globals()
    W = ns.buyList
    ns.db().quoteByClick = False
    G.ORDER = lua.table()
    lua.execute("""
      for _, k in ipairs({ "PlaceBid", "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase" }) do
        local was = C_AuctionHouse[k]
        C_AuctionHouse[k] = function(...) ORDER[#ORDER + 1] = k; return was(...) end
      end
    """)
    Q.onChange(lambda: G.ORDER.__setitem__(len(G.ORDER) + 1, "listener"))
    tbl = lua.eval("function(...) return { ... } end")
    browse_answer = lua.eval("function(id) return { ok = true, full = true, entries = { { itemKey = { itemID = id } } } } end")
    I = ns.listImport
    res = I.read("25 Linen Cloth", I.lookup, "Mats")
    lists = ns.db().lists = lua.table()
    I.save(lists, res, True)
    G.IS_COMMODITY = True
    G.COMMS = tbl(lua.table(unitPrice=10, quantity=30, numOwnerItems=0))
    W.begin(lists[1])
    fw = W.frame
    fw.go.scripts.OnClick(fw.go)
    G.ORDER = lua.table()
    G.AHQ.browse(browse_answer(2589))
    G.AHQ["items"](G.AHQ.key, True, True)
    o = [G.ORDER[i] for i in range(1, len(G.ORDER) + 1)]
    check(o[:2] == ["StartCommoditiesPurchase", "listener"], f"Buy this list: price request first: {o}")
    log = ns.db().actionLog
    check(log[1].kind == "quote" and log[1].how == "waiting", "Buy this list: logged")
    G.advance(30)
    check(log[1].how in ("noanswer", "dropped"), f"Buy this list: no price in time: {log[1].how}")
    W.stop()
    return []


def health_paths(source_of, S, check):
    """The patch-day self-check and /eah status's Recent problems (Health.lua)."""
    lua, run = new_lua(source_of)
    lua.execute(CLOCK)
    lua.execute("""
      BUILD = "71427"
      GetBuildInfo = function() return "1.16.1", BUILD end
      date = os.date
      ERR_AUCTION_STARTED, ERR_AUCTION_REMOVED = "Auction created.", "Auction cancelled."
      Enum = { AuctionHouseSortOrder = { Price = 0, Name = 1 } }
      ItemLocation = { CreateFromBagAndSlot = function() end }
      CALLS = 0
      local fn = function() CALLS = CALLS + 1 end
      C_AuctionHouse = setmetatable({}, { __index = function(_, k) if k == "IsThrottledMessageSystemReady" then return function() return true end end return fn end })
    """)
    ns = lua.table()
    db = lua.table()
    said = []
    ns.say = lambda m: said.append(m)
    ns.db = lambda: db
    ns.ago = lua.eval("function() return '2 h ago' end")
    ns.plain = lua.eval("function(s) return tostring(s) end")
    ns.statusLines = lua.eval("function() return { 'Alliance: 10 prices, updated just now' } end")
    ns.recentErrors = lua.eval("function() return { { where = 'saved data', msg = 'reset', n = 2, last = 0 } } end")
    run(source_of("Health.lua"), "Health.lua", "EverlookDBAuctions", ns)
    G = lua.globals()

    # a new build (the first ever counts): checked quietly when all is there; the same build isn't checked again
    parts = ns.PatchCheck(db)
    check(parts is not None and len(parts) == 0 and said == [], f"all there: quiet: {said}")
    check(db.patch.build == "1.16.1.71427" and db.patch.missing is None, f"build kept: {db.patch.build}")
    check(ns.PatchCheck(db) is None, "same build: not checked again")
    check(G.CALLS == 0, "nothing called but the side-effect-free ready check")
    # the next build loses a function: one chat line naming the part, the function in status
    lua.execute('BUILD = "71500"; local mt = getmetatable(C_AuctionHouse); local old = mt.__index;'
                'mt.__index = function(t, k) if k == "PostCommodity" or k == "PlaceBid" then return nil end return old(t, k) end')
    parts = ns.PatchCheck(db)
    check(list(parts.values()) == ["posting", "buying"], f"parts named: {list(parts.values()) if parts else parts}")
    check(len(said) == 1 and "posting, buying" in said[0] and "Blizzard's own tabs" in said[0], f"one chat line: {said}")
    check(db.patch.was == "1.16.1.71427" and "C_AuctionHouse.PostCommodity" in list(db.patch.missing.values()),
          "the missing function kept")
    check(ns.PatchCheck(db) is None and len(said) == 1, "said once per build")
    # a changed answer is noticed too
    lua.execute('BUILD = "71501"; ERR_AUCTION_STARTED = nil')
    ns.PatchCheck(db)
    check("ERR_AUCTION_STARTED" in list(db.patch.odd.values()), "a changed global noticed")

    # /eah status keeps its lines and adds Recent problems; the copy text is one line
    lines = list(ns.statusLines().values())
    check(lines[0] == "Alliance: 10 prices, updated just now", f"the old lines stay: {lines[0]}")
    check(any(l.startswith("Recent problems") for l in lines), f"the block: {lines}")
    check(any("caught: saved data: reset (2x" in l for l in lines), "caught errors listed")
    check(any("missing or changed" in l and "PostCommodity" in l for l in lines), "the patch check listed")
    db.houses = lua.eval("{ ['Test-Alliance'] = { log = { { at = WALL - 60, how = 'no answer' }, { at = WALL - 120, how = 'done' } } } }")
    lines = list(ns.statusLines().values())
    check(any("price update on Test-Alliance: no answer" in l for l in lines), f"unfinished price update: {lines}")
    check(not any("done" in l for l in lines), "finished ones aren't problems")
    text = ns.problemsText()
    check("\n" not in text and " | " in text and "game 1.16.1.71501" in text, f"one copyable line: {text}")
    return []
