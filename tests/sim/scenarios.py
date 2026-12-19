"""The scenarios: plain functions that play the addon as a player would (open a window, pick a scope, queue a recipe,
click Check prices, hover a row), each followed by the checks (checks.py) on what is on screen and on every row the
addon worked out. Each takes the Sim (sim.py) and adds to its findings."""
from checks import craft_rows, deals, flips, lt, ui
from truth import CUT, money


def frame_text(fs):
    try:
        t = fs.text
        return t if isinstance(t, str) else ""
    except Exception:
        return ""


def plain(lua, t):
    return lua.eval("SIM.plain")(t or "")


# ---------------------------------------------------------------------------------------------------------------------
# Crafting profit

def hover_rows(S, where, n=12):
    """Hovers the first n rows on screen (their OnEnter), so every tooltip is drawn; returns the tooltips' lines."""
    f = S.ns.profitWindow.frame
    tips = []
    for row in lt(f.rows)[:n] if f is not None else []:
        if row.shown is not False and row.data is not None:
            S.lua.execute("SIM.tooltip = {}")
            S.call(f"{where}: hover {row.data.name}", row.scripts.OnEnter, row)
            if S.last_ok:
                tips.append((row.data, [" | ".join(str(x) for x in lt(line)) for line in lt(S.G.SIM.tooltip)]))
    return tips


def crafting_scopes(S):
    W = S.ns.profitWindow
    S.call("Crafting profit: open", W.open)
    for scope in ("known", "easy", "all"):
        where = f"Crafting profit, {scope}"
        S.call(f"{where}: pick the scope", W.setScope, scope)
        S.advance(1)
        rows = lt(W.rows)
        S.log(f"{where}: {len(rows)} rows")
        if not rows:
            S.F.add("msg.contradiction", "bug", f"{where}: no rows", f"Isa knows recipes, the list is empty: {plain(S.lua, frame_text(W.frame.empty))[:200]}", where)
        craft_rows(S.F, S.T, rows, where, addon_usual=lambda i: W.usualPrice(i))
        for data, lines in hover_rows(S, where):
            tip = "\n".join(lines)
            # the tooltip's profit line must be the row's profit
            if data.profit is not None and data.sale is not None and "Profit" in tip:
                want = S.money(data.profit if data.profit >= 0 else -data.profit)
                if want not in tip:
                    S.F.add("msg.contradiction", "bug", f"{where}: {data.name} tooltip",
                            f"the row's profit is {S.money(data.profit)}, the tooltip says: {tip[:300]}", f"{where}: hover {data.name}")
        ui(S.F, S.lua, where, S.ns.profitWindow.frame)
    S.call("Crafting profit: back to known", W.setScope, "known")


def queue_two(S):
    """Queue 1 of a known recipe with a profit and 1 of an Easy-to-get recipe you don't know (the Ghostweave Hood case);
    returns the two rows."""
    W, api = S.ns.profitWindow, S.G.EverlookCraftAPI
    S.call("queue: clear", api.queueClear)
    W.setScope("known")
    S.advance(1)
    known = [r for r in lt(W.rows) if r.profit and r.profit > 0 and r.rid] or [r for r in lt(W.rows) if r.rid]
    W.setScope("easy")
    S.advance(1)
    easy_rows = lt(W.rows)
    known_ids = {r.id for r in lt(W.compute("known")[2])} if W.compute else set()
    learn = [r for r in easy_rows if r.rid and "Ghostweave Hood" in str(r.name)] or \
            [r for r in easy_rows if r.rid and r.id not in known_ids]
    picked = []
    for r, scope in ((known[0] if known else None, "known"), (learn[0] if learn else None, "easy")):
        if r is None:
            S.F.add("msg.contradiction", "suspicious", f"queue: no {scope} recipe to queue", "the list had none", "Crafting profit")
            continue
        S.call(f"queue 1 {r.name}", W.setPlanned, r, 1)
        picked.append(r)
    W.setScope("known")
    S.advance(1)
    S.call("Crafting profit: render", W.render)
    q = [e for e in lt(api.queue()) if (e.n or 0) > 0]
    S.log("queued: " + ", ".join(f"{e.name} x{e.n}" for e in q))
    check_queue_line(S, "Crafting profit, queued", q)
    # every queued recipe is worked out (a recipe you don't know yet too)
    W.compute("known")
    picks = lt(W.queuePicks(W.ctx)) if W.ctx is not None else []
    ids = {p.spell for p in picks}
    for e in q:
        if e.creates and e.spell not in ids:
            S.F.add("msg.contradiction", "bug", f"queue: {e.name} not worked out",
                    f"{e.name} is in the queue but Crafting profit's queue picks leave it out (Check prices and Buy materials skip it)",
                    "Crafting profit: queue a recipe you don't know from Easy to get, then Check prices")
    return picked, q


def check_queue_line(S, where, q):
    f = S.ns.profitWindow.frame
    text = plain(S.lua, frame_text(f.sum))
    recipes, crafts = len(q), sum(e.n for e in q)
    if q and ("queue some crafts" in text.lower() or "click a recipe to queue" in text.lower()):
        S.F.add("msg.contradiction", "bug", f"{where}: queue line", f"{recipes} queued, the line says: {text}", where)
    import re
    m = re.search(r"(\d+) recipes?, (\d+) crafts?", text)
    if m and (int(m.group(1)), int(m.group(2))) != (recipes, crafts):
        S.F.add("msg.contradiction", "bug", f"{where}: queue counts", f"queue has {recipes} recipes, {crafts} crafts; the line: {text}", where)
    if not m and q and len(q) <= 3:
        for e in q:
            if f"x{e.n}" not in text:
                S.F.add("msg.contradiction", "bug", f"{where}: queue line misses {e.name}", f"the line: {text}", where)
    S.log(f"{where}: {text}")


def open_ah(S):
    S.lua.execute("SIM.openAH()")
    S.fire("AUCTION_HOUSE_SHOW")
    S.advance(1)


def wait_check(S, secs=120):
    W = S.ns.profitWindow
    waited = 0
    while W.check is not None and waited < secs:
        S.advance(1)
        waited += 1
    return W.check is None


def check_prices(S, queue):
    W = S.ns.profitWindow
    where = "Crafting profit at the AH: Check prices"
    S.call("Crafting profit: open the AH tab", W.openTab)
    S.advance(1)
    ui(S.F, S.lua, "Crafting profit at the AH", W.frame)
    S.lua.execute("SIM.searches = {}")
    S.call(where, W.checkPrices)
    if not wait_check(S):
        S.F.add("msg.stuck", "bug", where, f"still checking after 120 s: {frame_text(W.frame.check.label)}", where)
        return
    st = W.status
    text = plain(S.lua, st[1]) if st is not None else ""
    S.log(f"{where}: {text[:400]}")
    searched = {s.id for s in lt(S.G.SIM.searches) if s.id}
    # every queued recipe's materials and result were looked at
    for e in queue:
        for m in lt(e.mats):
            if m[1] not in searched:
                S.F.add("msg.contradiction", "bug", f"{where}: {e.name}'s {S.T.name(m[1])} not checked",
                        f"searched {len(searched)} items, not {S.T.name(m[1])} ({m[1]})", where)
    if "queue some crafts" in text.lower() and queue:
        S.F.add("msg.contradiction", "bug", where, f"{len(queue)} queued, it says: {text}", where)
    items = lt(st.result) if st is not None and st.result is not None else []
    if queue and not items:
        S.F.add("msg.contradiction", "bug", f"{where}: no result table", f"queued {len(queue)}; status: {text}", where)
    total_cost = total_sale = total_profit = 0
    all_priced, good = True, 0
    for it in items:
        if it.profit is not None and it.sale is not None and it.costNow is not None and abs(it.sale - it.costNow - it.profit) > 1:
            S.F.add("total.sum", "bug", f"{where}: {it.name}",
                    f"sells for {S.money(it.sale)} - materials {S.money(it.costNow)} != profit {S.money(it.profit)}", where)
        if not it.verdict:
            good += 1
            if it.costNow is not None and it.sale is not None and it.profit is not None:
                total_cost, total_sale, total_profit = total_cost + it.costNow, total_sale + it.sale, total_profit + it.profit
            else:
                all_priced = False
        # a result's materials at the listings just checked, worked out here from the fake auction house
        lv_rows = [p for p in lt(W.queuePicks(W.ctx)) if p.row.id == it.id] if W.ctx is not None else []
        for p in lv_rows:
            mine = 0
            ok = True
            for m in lt(p.row.mats):
                avg = walk_price(S, m.id, m.need * p.n)
                if avg is None:
                    ok = False
                    break
                mine += avg * m.need * p.n
            if ok and it.costNow is not None and abs(mine - it.costNow) > max(100, 0.1 * mine):
                S.F.add("total.sum", "suspicious", f"{where}: {it.name} materials",
                        f"materials for {p.n} at the listings: {S.money(mine)} (walking each listing up); the table says {S.money(it.costNow)}", where)
    # the table's total line
    res = W.frame.res
    if res is not None and good > 1:
        for line in lt(res.lines):
            t = frame_text(line.name)
            if t.startswith("Total"):
                for col, want in (("mats", total_cost), ("sale", total_sale)):
                    shown = frame_text(getattr(line, col))
                    if shown and shown != S.money(want):
                        S.F.add("total.sum", "bug", f"{where}: total {col}", f"rows add up to {S.money(want)}, the total says {shown}", where)
    ui(S.F, S.lua, where, W.frame)
    craft_rows(S.F, S.T, lt(W.rows), "Crafting profit after Check prices", checked=True, addon_usual=lambda i: W.usualPrice(i))


def walk_price(S, iid, n):
    """The average price each for n of an item, walking the fake auction house's listings cheapest first."""
    lst = lt(S.G.SIM.listings(iid))
    left, cost = n, 0
    for l in lst:
        take = min(left, l[2])
        cost += take * l[1]
        left -= take
        if left <= 0:
            break
    if not lst:
        return None
    if left > 0:
        cost += left * lst[-1][1]
    return cost / n if n else None


def buy_materials(S, queue):
    W = S.ns.profitWindow
    where = "Crafting profit at the AH: Buy materials"
    begun = []
    S.ns.buyList.begin = lambda l: begun.append(l) or True
    W.lastCheck = None
    S.call(where + " (1st click)", W.buyMaterials)
    if not wait_check(S):
        S.F.add("msg.stuck", "bug", where, "the check before buying never ended", where)
        return
    text = plain(S.lua, W.status[1]) if W.status is not None else ""
    S.log(f"{where} (1st): {text[:300]}")
    if begun:
        S.F.add("msg.contradiction", "bug", where, "the first click bought without showing the checked prices first", where)
    S.call(where + " (2nd click)", W.buyMaterials)
    S.advance(1)
    if not begun:
        missing = lt(S.G.EverlookCraftAPI.queueMissing())
        if missing:
            S.F.add("msg.contradiction", "bug", where, f"the second click bought nothing; the queue still needs {len(missing)} items; status: "
                    + plain(S.lua, W.status[1] if W.status is not None else ""), where)
        return
    l = begun[0]
    need = {m[1]: m[2] for m in lt(S.G.EverlookCraftAPI.queueMissing())}
    for q in lt(l.queries):
        iid = l["items"][q] if l["items"] is not None else None
        want = l.want[q] if l.want is not None else None
        mx = l.max[q] if l.max is not None else None
        name = S.T.name(iid) if iid else q
        if iid in need and want is not None and want != need[iid]:
            S.F.add("list.amount", "bug", f"{where}: {name}", f"the list buys {want}, the queue still needs {need[iid]}", where)
        if iid and want:
            avg = walk_price(S, iid, want)
            lows = lt(S.G.SIM.listings(iid))
            dearest = None
            left = want
            for x in lows:
                dearest = x[1]
                left -= x[2]
                if left <= 0:
                    break
            if mx is not None and dearest is not None and mx < dearest:
                S.F.add("list.amount", "suspicious", f"{where}: {name} most to pay",
                        f"at most {S.money(mx)} each, but buying {want} needs listings up to {S.money(dearest)} (average {S.money(avg)})", where)
    S.log(f"{where} (2nd): list \"{l.name}\" with {len(lt(l.queries))} items")


def check_hang(S):
    """The auction house stops answering: Check prices must not stay "Checking" for ever."""
    W = S.ns.profitWindow
    where = "Crafting profit at the AH: Check prices, no answer"
    S.G.SIM.silentAH(True)
    W.lastCheck = None
    S.call(where, W.checkPrices)
    S.advance(180)
    label = frame_text(W.frame.check.label)
    st = plain(S.lua, W.status[1]) if W.status is not None else ""
    if W.check is not None or label.startswith("Checking") or st.lower().startswith("checking"):
        S.F.add("msg.stuck", "bug", where, f"3 minutes without an answer: button \"{label}\", status \"{st[:120]}\"",
                "Crafting profit at the AH: Check prices while the auction house doesn't answer")
    S.G.SIM.silentAH(False)
    if W.check is not None:
        S.call("stop the check", W.checkStopped, "test")


# ---------------------------------------------------------------------------------------------------------------------
# Disenchant flips and Deals

def flip_tooltips(S, rows, where, n=10):
    F = S.ns.flips
    for f in rows[:n]:
        S.lua.execute("SIM.tooltip = {}; GameTooltip:SetOwner(UIParent)")
        holder = S.lua.eval("CreateFrame('Frame')")
        S.call(f"{where}: hover {f.name}", F.rowTooltip, f, holder)
        tip = "\n".join(" | ".join(str(x) for x in lt(line)) for line in lt(S.G.GameTooltip.lines))
        if "Profit" in tip and S.money(f.profit) not in tip:
            S.F.add("msg.contradiction", "bug", f"{where}: {f.name} tooltip", f"row profit {S.money(f.profit)}; tooltip: {tip[:300]}", where)


def flips_page(S):
    F = S.ns.flips
    where = "Deals, Disenchant flips"
    S.call(f"{where}: compute", F.compute)
    for _ in range(60):
        if not F.busy:
            break
        S.advance(1)
    rows = lt(F.list)
    S.log(f"{where}: {len(rows)} flips")
    flips(S.F, S.T, rows, where)
    flip_tooltips(S, rows, where)
    status(S, where, F)
    # Update prices with the auction house open
    S.call(f"{where}: Update prices", F.searchNow)
    for _ in range(30):
        if F.search.state != "searching":
            break
        S.advance(1)
    if F.search.state == "searching":
        S.F.add("msg.stuck", "bug", f"{where}: Update prices", f"still searching after 30 s: {F.search.text}", where)
    for _ in range(60):
        if not F.busy:
            break
        S.advance(1)
    rows = lt(F.list)
    S.log(f"{where} after Update prices: {len(rows)} flips")
    flips(S.F, S.T, rows, where + " after Update prices")
    status(S, where + " after Update prices", F)
    # no answer at all
    S.G.SIM.silentAH(True)
    S.call(f"{where}: Update prices, no answer", F.searchNow)
    S.advance(200)
    if F.search.state == "searching":
        S.F.add("msg.stuck", "bug", f"{where}: Update prices, no answer", f"3 minutes on: \"{F.search.text}\"", where)
    S.G.SIM.silentAH(False)
    status(S, where + ", no answer", F)


def status(S, where, F):
    text = plain(S.lua, S.call(f"{where}: status", F.statusText) or "")
    lines = [l for l in text.split("\n") if l.strip()]
    if len(lines) > 3:
        S.F.add("ui.too-long", "ui", f"{where}: status", f"{len(lines)} lines: {text[:300]}", where)
    rank = S.skill_rank(333)
    if rank and "no enchanting" in text.lower():
        S.F.add("msg.contradiction", "bug", f"{where}: status", f"Enchanting {rank}, the page says: {text[:200]}", where)
    S.log(f"{where}: {text[:200]}")


def skill_apis(S):
    """Flips' Enchanting skill with each of the game's skill APIs on its own."""
    F = S.ns.flips
    rank = S.skill_rank(333)
    for mode in ("all", "modern", "classic", "professions"):
        S.G.SIM.skillApi = mode
        got = S.call(f"Enchanting skill ({mode} API)", F.enchantingSkill)
        if rank and got != rank:
            S.F.add("skill.api", "bug" if got is False or got is None else "suspicious", f"Flips' Enchanting skill with the {mode} API",
                    f"the character has Enchanting {rank}; F.enchantingSkill() says {got!r}"
                    + (" (no Enchanting: every item level shown, 'no Enchanting' said)" if got is False else ""),
                    f"a client whose skill API is {mode} only")
    S.G.SIM.skillApi = "all"


def deals_page(S):
    D = S.ns.deals
    where = "Deals"
    S.call(f"{where}: compute", D.compute)
    S.advance(5)
    rows = lt(D.list)
    S.log(f"{where}: {len(rows)} deals")
    deals(S.F, S.T, rows, where)
    S.call("Below vendor: open", S.ns.deals.openBelowVendor)
    S.advance(3)
    ui(S.F, S.lua, "Below vendor")


# ---------------------------------------------------------------------------------------------------------------------
# Quest items and Raid kit

def quest_items(S):
    Q = S.ns.quests
    where = "Quest items"
    needs = S.ns.QUEST_NEEDS
    quests = []
    for qid, _ in sorted(needs.items())[:15] if needs is not None else []:
        quests.append(S.lua.eval("function(id) return { id = id, title = 'Quest ' .. id } end")(qid))
    # the same quests in the quest log, for the tab
    S.G.SIM.quests = S.lua.table_from(quests)
    rows = lt(S.call(f"{where}: rows", Q.rows, S.lua.table_from(quests)) or S.lua.table())
    total = 0
    for r in rows:
        if r.price is not None and r.cost is not None and r.cost != r.price * r.missing:
            S.F.add("total.sum", "bug", f"{where}: {S.T.name(r.id)}", f"{r.missing} x {S.money(r.price)} != {S.money(r.cost)}", where)
        low = S.T.low(r.id)
        if r.price is not None and low and abs(r.price - low) > 1:
            S.F.add("craft.buy-price", "suspicious", f"{where}: {S.T.name(r.id)}", f"price {S.money(r.price)}, the data's lowest {S.money(low)}", where)
        total += r.cost or 0
    n, cost = S.call(f"{where}: missing", Q.missing, S.lua.table_from(rows)) or (None, None)
    if isinstance(cost, (int, float)) and abs(cost - total) > 1:
        S.F.add("total.sum", "bug", f"{where}: total", f"rows add up to {S.money(total)}, the total is {S.money(cost)}", where)
    S.log(f"{where}: {len(rows)} rows, {S.money(total)}")
    S.call(f"{where}: open the tab", Q.openTab)
    S.advance(1)
    ui(S.F, S.lua, where, S.G.EverlookAuctionsQuests)


def raid_kit(S):
    RK = S.ns.raidKit
    where = "Raid kit"
    plan = S.call(f"{where}: plan", RK.current)
    rows = []
    if plan is not None:
        p = plan[0] if isinstance(plan, tuple) else plan
        rows = (lt(p.main) + lt(p.extras)) if p is not None else []
    mine, unpriced = 0, 0
    for r in rows:
        try:
            iid, n = r.id, r.n
        except Exception:
            continue
        if not iid or not n:
            continue
        low = S.T.low(iid)
        if low:
            mine += low * n
        else:
            unpriced += 1
    if rows:
        res = S.call(f"{where}: total", RK.total, S.lua.table_from(rows), RK.price)
        total = res[0] if isinstance(res, tuple) else res
        if isinstance(total, (int, float)) and abs(total - mine) > max(2, 0.001 * mine):
            S.F.add("total.sum", "bug", f"{where}: total", f"rows at the data's prices add up to {S.money(mine)}, the kit says {S.money(total)}", where)
    S.log(f"{where}: {len(rows)} rows, {S.money(mine)}")
    S.call(f"{where}: open", RK.open)
    S.advance(1)
    ui(S.F, S.lua, where)


SCENARIOS = [
    ("Crafting profit in each scope", crafting_scopes),
    ("Flips' Enchanting skill with each skill API", skill_apis),
]
AH_SCENARIOS = [
    ("Disenchant flips and Update prices", flips_page),
    ("Deals and Below vendor", deals_page),
    ("Quest items", quest_items),
    ("Raid kit", raid_kit),
]
