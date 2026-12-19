"""The invariant checks: every number the addon shows, recomputed here from the raw data (truth.py) and compared, and
the UI rules (messages that contradict the state, text that doesn't fit, panels under or through Blizzard's frames).
Each finding has a rule, a severity ("bug": wrong for sure; "suspicious": worth a look; "ui": layout and wording),
what it is about, the evidence (the numbers and the text on screen) and how to see it again."""
from truth import CUT, de_max, money

SEVERITY_ORDER = {"bug": 0, "suspicious": 1, "ui": 2}

RULES = {
    "craft.arith": "a crafting row's cost, sale or profit doesn't add up from its own parts",
    "craft.cheap-craft": "a material costed by crafting it at under 30% of its AH price (a cooldown craft costed at its materials)",
    "craft.cost-far-under": "a recipe's cost under half of buying every material, with a profit shown",
    "craft.hopeful-sale": "sells for 2x or more the item's usual price, without the usual-price handling",
    "craft.sale-vs-truth": "what a recipe sells for is 25% (and 50s) over the item's price in the data",
    "craft.buy-price": "a material bought at a price that isn't the item's price in the data (a wrong source)",
    "craft.vendor-not-sold": "a vendor price used for a material no unlimited vendor sells",
    "craft.vendor-price": "a vendor price that isn't what the vendor asks",
    "craft.vendor-far-below": "a vendor price far below the AH price (suspicious data)",
    "craft.paid-over-market": "what you paid used while the market is cheaper now",
    "flip.count-over-max": "a disenchant giving more of a material on average than one disenchant can",
    "flip.estimate-not-low": "estimated odds counted above the low end of their range",
    "flip.mat-price": "a disenchanting material priced far above its AH price",
    "flip.ev": "a flip's profit doesn't match the materials' worth at AH prices",
    "flip.impossible": "a flip shows a profit no disenchant can make: even the best outcome is worth less than the price",
    "flip.min-count": "a flip shows a profit while the materials at the low end of their counts are worth less than the price",
    "deal.vendor": "a below-vendor deal whose numbers don't match the vendor price",
    "deal.cheap": "a cheap deal whose resale profit doesn't hold at the item's usual price",
    "total.sum": "a money total that isn't the sum of its rows",
    "list.amount": "a shopping list amount or most-to-pay that doesn't fit the queue",
    "msg.contradiction": "a message that contradicts what is on screen",
    "msg.stuck": "a 'Searching...' or 'Checking' that never ends when the auction house stops answering",
    "skill.api": "a profession skill missed with one of the game's skill APIs",
    "ui.truncated": "text wider than its box (it gets cut off: '26g 99s 87...')",
    "ui.too-long": "a status text over 3 lines",
    "ui.under-blizzard": "an addon panel over the auction house at a frame level under Blizzard's own frames",
    "ui.translucent": "an addon panel over the auction house that isn't fully opaque",
    "lua.error": "a Lua error",
}


class Findings:
    def __init__(self):
        self.items = []
        self._seen = set()

    def add(self, rule, severity, what, evidence, repro):
        key = (rule, what)
        if key in self._seen:
            return
        self._seen.add(key)
        self.items.append(dict(rule=rule, severity=severity, what=what, evidence=evidence, repro=repro))

    def bugs(self):
        return [f for f in self.items if f["severity"] == "bug"]


def lt(t):
    """A Lua array as a Python list."""
    if t is None:
        return []
    out = []
    i = 1
    while True:
        try:
            v = t[i]
        except Exception:
            break
        if v is None:
            break
        out.append(v)
        i += 1
    return out


def near(a, b, rel=0.02, absolute=2):
    return abs(a - b) <= max(absolute, rel * max(abs(a), abs(b)))


# ---------------------------------------------------------------------------------------------------------------------
# Crafting profit rows

def craft_rows(F, T, rows, where, checked=False, addon_usual=None):
    """Every crafting row: its own arithmetic, then each material's and the sale's price against the data.
    checked: after Check prices (then prices come from the fresh listings, not the scan, so the source checks rest)."""
    for r in rows:
        iid = r.id
        name = r.name or T.name(iid)
        makes = r.makes or 1
        mats = lt(r.mats)
        tag = f"{name} ({iid})"
        # its own sums
        total, priced_all = 0, True
        for m in mats:
            if m.each is not None:
                total += m.each * (m.need or 1)
            else:
                priced_all = False
        if r.cost is not None and abs(round(total) - r.cost) > 1:
            F.add("craft.arith", "bug", f"{where}: {tag} cost", f"cost shown {money(r.cost)}, materials add up to {money(total)}",
                  f"{where}: hover {name}")
        if r.sale is not None and r.profit is not None and abs(r.sale - r.cost - r.profit) > 1:
            F.add("craft.arith", "bug", f"{where}: {tag} profit", f"sale {money(r.sale)} - cost {money(r.cost)} != profit {money(r.profit)}",
                  f"{where}: hover {name}")
        if r.sale is not None and r.low is not None and not r.toVendor:
            each = r.usual if r.usual else r.low
            want = round(each * makes * (1 - CUT))
            if abs(want - r.sale) > 2:
                F.add("craft.arith", "bug", f"{where}: {tag} sale", f"{makes} x {money(each)} after the 5% cut = {money(want)}, shown {money(r.sale)}",
                      f"{where}: hover {name}")
        # the sale against the data
        usual = T.usual(iid)
        if r.low and usual and r.low >= 2 * usual and r.low - usual >= 100 and not r.usual and not r.toVendor:
            # the addon's own usual price, for the evidence: a bug when even by that one the listing is hopeful (or it
            # has none) and the row still counts it; else the two only disagree on what "usual" is (suspicious)
            theirs = addon_usual(iid) if addon_usual else None
            sev = "bug" if not theirs or r.low >= 2 * theirs else "suspicious"
            F.add("craft.hopeful-sale", sev, f"{where}: {tag}",
                  f"sells for {money(r.low)} each, usually {money(usual)} (median daily low, 14 days); the row counts {money(r.low)}"
                  + (f" (the addon's usual price: {money(theirs)})" if theirs else " (the addon has no usual price for it)"),
                  f"{where}: find {name}")
        if not checked and r.sale is not None and not r.toVendor:
            worth = T.worth(iid)
            if worth:
                want = worth * makes * (1 - CUT)
                # only an overstated sale matters here (a profit that isn't there): 25% and 50s over
                if r.sale > want * 1.25 and r.sale - want >= 5000:
                    F.add("craft.sale-vs-truth", "suspicious", f"{where}: {tag}",
                          f"sale {money(r.sale)} for {makes}; the data says {money(worth)} each ({money(want)} after the cut)",
                          f"{where}: find {name}")
        # each material
        buy_all = 0
        for m in mats:
            mid = m.id
            mname = T.name(mid)
            low = T.low(mid)
            bp = T.buy_price(mid)
            buy_all += (bp or 0) * (m.need or 1)
            if m.each is None:
                continue
            if m.how == "craft" and low and m.each < 0.3 * low:
                F.add("craft.cheap-craft", "bug", f"{where}: {tag} <- {mname}",
                      f"{mname} ({mid}) costed by crafting at {money(m.each)} each; the AH has it at {money(low)} ({m.each / low:.0%})",
                      f"{where}: hover {name}, materials")
            if m.how == "vendor":
                v = T.vendor(mid)
                if not v:
                    F.add("craft.vendor-not-sold", "bug", f"{where}: {tag} <- {mname}",
                          f"{mname} ({mid}) at a vendor price {money(m.each)}, but no unlimited vendor sells it (AH {money(low)})",
                          f"{where}: hover {name}, materials")
                elif m.each > v + 1 or m.each < 0.5 * v:
                    # (a reputation discount takes up to a fifth off: under the list price is fine)
                    F.add("craft.vendor-price", "bug", f"{where}: {tag} <- {mname}",
                          f"{mname} at vendor price {money(m.each)}, the vendor's list price is {money(v)}", f"{where}: hover {name}")
                if low and m.each < 0.1 * low and low - m.each >= 1000:
                    F.add("craft.vendor-far-below", "suspicious", f"{mname}",
                          f"{mname} ({mid}) at a vendor's {money(m.each)}, the AH's lowest is {money(low)}",
                          f"{where}: hover {name}")
            if m.how == "buy" and not m.paid and not checked and low and not near(m.each, low, rel=0.01, absolute=1):
                F.add("craft.buy-price", "suspicious", f"{where}: {tag} <- {mname}",
                      f"{mname} ({mid}) bought at {money(m.each)} each; the data's lowest is {money(low)}", f"{where}: hover {name}")
            if m.paid and m.market and m.paid.unit and m.market < m.paid.unit:
                F.add("craft.paid-over-market", "bug", f"{where}: {tag} <- {mname}",
                      f"paid {money(m.paid.unit)} used while the market is {money(m.market)}", f"{where}: hover {name}")
        if priced_all and r.profit and r.profit > 0 and buy_all > 0 and r.cost < 0.5 * buy_all and not checked:
            F.add("craft.cost-far-under", "suspicious", f"{where}: {tag}",
                  f"cost {money(r.cost)}; buying every material would be {money(buy_all)}; profit shown {money(r.profit)}",
                  f"{where}: hover {name}")


# ---------------------------------------------------------------------------------------------------------------------
# Disenchanting flips

def flips(F, T, rows, where):
    for f in rows:
        iid, name, price = f.id, f.name or T.name(f.id), f.price
        q = f.quality
        tag = f"{name} ({iid}, {q}, ilvl {f.ilvl})"
        parts = lt(f.parts)
        ev = ev_min = 0
        best = 0
        known = True
        lines = []
        for p in parts:
            mid = p.id
            mname = T.name(mid)
            chance = (p.chance or 0) / 100
            avg = p.avg if p.avg is not None else ((p.min or 0) + (p.max or 0)) / 2
            mx = de_max(q, mid)
            if mx is not None and avg > mx + 0.25:
                F.add("flip.count-over-max", "bug", f"{where}: {tag} -> {mname}",
                      f"counts {avg:g} {mname} per disenchant; a {q} item gives at most {mx}", f"{where}: hover {name}")
            if f.source in ("estimate", "rough") and p.min is not None and avg > p.min + 1e-9:
                F.add("flip.estimate-not-low", "bug", f"{where}: {tag} -> {mname}",
                      f"{f.source} odds: counted {avg:g}, range {p.min}-{p.max}: should be the low end", f"{where}: hover {name}")
            value = T.mat_value(mid)
            if p.price and value and p.price > 1.25 * value and p.price - value >= 2000:
                F.add("flip.mat-price", "bug", f"{mname}",
                      f"{mname} ({mid}) priced at {money(p.price)} in flips; the AH's lowest / usual is {money(value)}",
                      f"{where}: hover {name}")
            if value is None:
                known = False
                continue
            ev += chance * avg * value
            ev_min += chance * (p.min or avg) * value
            best = max(best, (mx or p.max or avg) * value)
            lines.append(f"{p.chance:g}% x {avg:g} {mname} at {money(value)}")
        if not parts or not known:
            continue
        net = ev * (1 - CUT)
        mine = net - price
        detail = "; ".join(lines)
        if f.profit > 0 and best * (1 - CUT) < price:
            F.add("flip.impossible", "bug", f"{where}: {tag}",
                  f"price {money(price)}, best possible disenchant worth {money(best * (1 - CUT))} after the cut; shows +{money(f.profit)} ({detail})",
                  f"{where}: find {name}")
        elif f.profit > 0 and mine < 0 and f.profit - mine >= 10000:
            F.add("flip.ev", "bug", f"{where}: {tag}",
                  f"shows +{money(f.profit)}; at AH prices it is {money(mine)} ({detail}, after the cut, minus {money(price)})",
                  f"{where}: hover {name}")
        elif f.profit > 0 and f.profit - mine >= max(10000, 0.5 * abs(mine)):
            F.add("flip.ev", "suspicious", f"{where}: {tag}",
                  f"shows +{money(f.profit)}; at AH prices +{money(mine)} ({detail})", f"{where}: hover {name}")
        if f.profit > 0 and ev_min * (1 - CUT) < price and f.source in ("estimate", "rough"):
            F.add("flip.min-count", "bug", f"{where}: {tag}",
                  f"{f.source} odds; at the low end of each count the materials are worth {money(ev_min * (1 - CUT))}, the price is {money(price)}",
                  f"{where}: hover {name}")


# ---------------------------------------------------------------------------------------------------------------------
# Deals: below vendor and cheap

def deals(F, T, rows, where):
    for d in rows:
        iid, name, price = d.id, d.name or T.name(d.id), d.price
        for r in lt(d.reasons):
            if r.kind == "vendor":
                info = T.info.get(iid)
                sell = info["sell"] if info else None
                if not sell:
                    F.add("deal.vendor", "bug", f"{where}: {name} ({iid})", f"a below-vendor deal, but the item's vendor price isn't known",
                          f"{where}: find {name}")
                    continue
                if price >= sell:
                    F.add("deal.vendor", "bug", f"{where}: {name} ({iid})", f"price {money(price)} is not under the vendor's {money(sell)}",
                          f"{where}: find {name}")
                units = r.units or 1
                if r.profit > (sell - price) * units + 1 and units == 1:
                    F.add("deal.vendor", "bug", f"{where}: {name} ({iid})",
                          f"profit {money(r.profit)} for {units}; vendor {money(sell)} - price {money(price)} = {money(sell - price)}",
                          f"{where}: find {name}")
            if r.kind == "cheap":
                usual = T.usual(iid, span=30)
                if usual and r.profit > 0 and usual * (1 - CUT) < price:
                    F.add("deal.cheap", "suspicious", f"{where}: {name} ({iid})",
                          f"cheap deal +{money(r.profit)} at {money(price)}; its median daily low (30 days) is {money(usual)}, "
                          f"so it resells for less than it costs (the addon's usual: {money(d.usual)})", f"{where}: find {name}")


# ---------------------------------------------------------------------------------------------------------------------
# The screen

def ui(F, lua, where, root=None):
    """Text that doesn't fit its box, status texts over 3 lines, panels over the auction house under its frames or
    see-through. root: the text checks look only at what is shown under this frame (the page the scenario is on)."""
    info = lua.eval("""function(root)
      local out = {}
      if not root then return out end
      local function shownUp(f)
        local n, under = 0, false
        while f and n < 40 do
          if rawget(f, 'shown') == false then return false end
          if f == root then under = true end
          f = rawget(f, 'parent'); n = n + 1
        end
        return under
      end
      for _, f in ipairs(MOCK_FRAMES) do
        if f.kind == 'FontString' and not rawget(f, 'sim') and shownUp(f) and type(rawget(f, 'text')) == 'string' and f.text ~= '' then
          local w = rawget(f, 'w')
          local tw = SIM.textWidth(f.text, rawget(f, 'fontSize') or 12)
          local lines = SIM.lines(f)
          out[#out + 1] = { text = SIM.plain(f.text), w = w or 0, tw = tw, wrap = rawget(f, 'wrap'), lines = lines,
            maxLines = rawget(f, 'maxLines') or 0 }
        end
      end
      return out
    end""")(root)
    for x in lt(info):
        t = x.text
        if x.w and x.w > 0 and x.wrap is not True and x.tw > x.w + 2 and "\n" not in t:
            F.add("ui.truncated", "ui", f"{where}: \"{t[:60]}\"", f"about {x.tw:.0f} px of text in a {x.w:.0f} px box", f"{where}: look at the text")
        if x.lines > 3 and len(t) > 120:
            F.add("ui.too-long", "ui", f"{where}: \"{t[:60]}...\"", f"{x.lines} lines: {t[:300]}", f"{where}")
    panels = lua.eval("""function()
      local out = {}
      local ah = AuctionHouseFrame
      if not ah or not ah.shown then return out end
      -- a panel over the auction house's content: all of it, a large fixed size, or anchored at two opposite corners
      local function covers(f)
        if rawget(f, 'allPoints') then return true end
        if (rawget(f, 'w') or 0) >= 400 and (rawget(f, 'h') or 0) >= 300 then return true end
        local tl, br = false, false
        for _, p in ipairs(rawget(f, 'points') or {}) do
          if p[1] == 'TOPLEFT' then tl = true end
          if p[1] == 'BOTTOMRIGHT' then br = true end
        end
        return tl and br
      end
      for _, f in ipairs(MOCK_FRAMES) do
        if rawget(f, 'parent') == ah and not rawget(f, 'sim') and f.kind ~= 'Texture' and f.kind ~= 'FontString'
            and rawget(f, 'shown') ~= false and covers(f) then
          local alpha = 0
          for _, c in ipairs(f.children or {}) do
            if c.kind == 'Texture' and rawget(c, 'shown') ~= false then
              local col = rawget(c, 'colorTex') or (rawget(c, 'texture') and rawget(c, 'vertex'))
              if col and (rawget(c, 'allPoints') or (rawget(c, 'layer') == 'BACKGROUND')) then alpha = math.max(alpha, col[4] or 1) end
            end
          end
          local bd = rawget(f, 'backdropColor')
          if bd then alpha = math.max(alpha, bd[4] or 1) end
          out[#out + 1] = { name = rawget(f, 'gname') or rawget(f, 'simName') or '?', level = f.level or 0, alpha = alpha }
        end
      end
      return out
    end""")()
    deepest = lua.eval("SIM.ahDeepest")
    for p in lt(panels):
        if p.level <= deepest:
            F.add("ui.under-blizzard", "ui", f"panel {p.name}", f"frame level {p.level}, Blizzard's deepest is {deepest}", where)
        if p.alpha < 0.99:
            F.add("ui.translucent", "ui", f"panel {p.name}", f"most opaque background {p.alpha:.2f}", where)
