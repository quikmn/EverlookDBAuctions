"""What things are worth, worked out here in Python straight from the raw saved data, without calling the addon's
code: the checks compare every number the addon shows against these, so a wrong formula or a wrong data source in
the addon shows up as a disagreement instead of checking itself.

Sources (raw tables only):
  this house's scan     EverlookAuctionsDB.houses[house].items[id] = { low, qty, _, at } and .days[id] = { [day] = low }
  the Price Feed        EverlookDBAuctionsShared.houses[feed].rows["id:suffix"] = "low,p10,med,qty,n,..." (at = scan time),
                        .lows[id] = "28,,30" (a daily low per day from firstDay on)
  item info             EverlookAuctionsDB.itemInfo[id] = "quality^ilvl^req^class^subclass^slot^icon^sell^stack^name"
  vendors               the addon's data ns.VENDORBUY[id] (what vendors with no stock limit ask, per unit)
"""
import statistics

HOUSE = "CAMWOW EU5 Realm 4 PvP-Alliance"
FEED = "EU-6946-Alliance"
CUT = 0.05


def lua_items(t):
    """A Lua table's (key, value) pairs, or none."""
    if t is None:
        return []
    try:
        return list(t.items())
    except Exception:
        return []


class Truth:
    def __init__(self, G, now):
        self.now = now
        self.today = now // 86400
        db = G.EverlookAuctionsDB
        house = db.houses[HOUSE] if db and db.houses else None
        self.own = {}      # id -> (low, qty, at)
        self.days = {}     # id -> { day: low }
        if house is not None:
            for k, row in lua_items(house["items"]):
                try:
                    low, qty, at = row[1], row[2], row[4]
                except Exception:
                    continue
                if isinstance(low, (int, float)) and low >= 1:
                    self.own[int(k)] = (low, qty or 0, at or 0)
            for k, d in lua_items(house["days"]):
                if d is not None and not isinstance(d, (int, float, str)):
                    self.days[int(k)] = {int(day): p for day, p in lua_items(d) if isinstance(p, (int, float)) and p >= 1}
        self.feed = {}     # id -> (low, qty, at): the lowest over all versions, quantities added
        self.feed_days = {}
        shared = G.EverlookDBAuctionsShared
        fh = shared.houses[FEED] if shared is not None and shared.houses is not None else None
        if fh is not None:
            at = fh.at or 0
            for key, text in lua_items(fh.rows):
                if not isinstance(key, str) or not isinstance(text, str):
                    continue
                parts = text.split(",")
                if len(parts) < 5 or not parts[3].isdigit():
                    continue
                iid = int(key.split(":")[0])
                low = int(parts[0]) if parts[0].isdigit() and int(parts[0]) >= 1 else None
                qty = int(parts[3])
                old = self.feed.get(iid)
                if old:
                    lo = min(x for x in (old[0], low) if x) if (old[0] or low) else None
                    self.feed[iid] = (lo, old[1] + qty, at)
                else:
                    self.feed[iid] = (low, qty, at)
            first = fh.firstDay
            if first:
                for k, text in lua_items(fh.lows):
                    if isinstance(text, str):
                        d = {}
                        for i, p in enumerate(text.split(",")):
                            if p.isdigit() and int(p) >= 1:
                                d[first + i] = int(p)
                        self.feed_days[int(k)] = d
        self.info = {}
        for k, s in lua_items(db.itemInfo):
            if isinstance(s, str):
                f = s.split("^")
                if len(f) >= 10:
                    self.info[int(k)] = dict(quality=int(f[0] or 0), ilvl=int(f[1] or 0), cls=f[3], slot=f[5],
                                             sell=float(f[7] or 0), stack=int(f[8] or 1), name="^".join(f[9:]))
        self.vendorbuy = {}

    def set_vendor_data(self, ns):
        self.vendorbuy = {int(k): v for k, v in lua_items(ns.VENDORBUY)}

    def name(self, iid):
        i = self.info.get(iid)
        return i["name"] if i else f"item {iid}"

    def scan(self, iid):
        """(low, qty, at): the newer of this house's scan and the Price Feed's."""
        a, b = self.own.get(iid), self.feed.get(iid)
        if a and b:
            return b if (b[2] or 0) > (a[2] or 0) and b[0] else a
        return a or (b if b and b[0] else None)

    def low(self, iid):
        s = self.scan(iid)
        return s[0] if s else None

    def daily(self, iid, span=30):
        """Daily lows of the last span days, own and the feed's (own wins on a day both have)."""
        d = dict(self.feed_days.get(iid, {}))
        d.update(self.days.get(iid, {}))
        return [p for day, p in d.items() if self.today - day < span]

    def usual(self, iid, span=14):
        """The median daily low of the last two weeks (3 days or more), else None."""
        lows = self.daily(iid, span)
        if len(lows) < 3:
            return None
        return statistics.median_low(sorted(lows))

    def vendor(self, iid):
        v = self.vendorbuy.get(iid)
        return v if v and v > 0 else None

    def buy_price(self, iid):
        """The cheapest real way to buy one: the AH's lowest or an unlimited vendor."""
        c = [x for x in (self.low(iid), self.vendor(iid)) if x]
        return min(c) if c else None

    def worth(self, iid):
        """What one is worth to sell: the lowest listing, unless that is a hopeful 2x the usual: then the usual."""
        low, usual = self.low(iid), self.usual(iid)
        if low and usual and low >= 2 * usual:
            return usual
        return low or usual

    def mat_value(self, iid):
        """A disenchanting material's value: the lower of its lowest listing and its usual price."""
        c = [x for x in (self.low(iid), self.usual(iid)) if x]
        return min(c) if c else None


def money(c):
    if c is None:
        return "?"
    c = int(round(c))
    neg = c < 0
    c = abs(c)
    g, s, k = c // 10000, (c // 100) % 100, c % 100
    out = (f"{g}g " if g else "") + (f"{s}s " if g or s else "") + f"{k}c"
    return ("-" if neg else "") + out


# Classic disenchanting (independent of the addon's tables): the most of each material one disenchant can give, by
# the item's quality. Greens give dust (up to 5, Strange Dust up to 6), essences (up to 3) or a shard (1); blues one
# shard (or one Nexus Crystal at the top); purples 2-4 shards or 1-2 Nexus Crystals.
DUST = {10940, 11083, 11137, 11176, 16204}
ESSENCE = {10938, 10939, 10998, 11082, 11134, 11135, 11174, 11175, 16202, 16203}
SHARD = {10978, 11084, 11138, 11139, 11177, 11178, 14343, 14344}
NEXUS = {20725}
QUALITY_OF = {"uncommon": 2, "rare": 3, "epic": 4, 2: 2, 3: 3, 4: 4}


def de_max(quality, mat):
    q = QUALITY_OF.get(quality, quality)
    if q == 2:
        if mat in DUST:
            return 6 if mat == 10940 else 5
        if mat in ESSENCE:
            return 3
        if mat in SHARD or mat in NEXUS:
            return 1
    if q == 3:
        if mat in SHARD or mat in NEXUS:
            return 1
        if mat in DUST:
            return 5
        if mat in ESSENCE:
            return 3
    if q == 4:
        if mat in SHARD:
            return 4
        if mat in NEXUS:
            return 2
    return None
