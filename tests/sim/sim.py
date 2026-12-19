"""The virtual game: EverlookDB Auctions played by code over the player's real auction data, so the bugs found by hand
in game (wrong profits, impossible flips, stuck searches, messages that contradict the screen) are found here.

    nice python tests/sim/sim.py [--data <dir>] [--skill-api all|modern|classic|professions] [--quiet]

Without --data it copies the real saved variables and the Price Feed out of the game folder (read only) into a scratch
folder and plays on the copy. It loads both addons as the game would (world.py), plays the scenarios (scenarios.py),
checks every number against its own working from the raw data (truth.py, checks.py), and prints a report (also
written to tests/sim/report.md, which is not committed: it holds item names and prices from the player's data).
Exit code 1 when a finding is marked "bug"."""
import argparse
import os
import sys
import tempfile
import time
import traceback
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import scenarios as sc  # noqa: E402
import world  # noqa: E402
from checks import RULES, SEVERITY_ORDER, Findings, lt  # noqa: E402
from truth import Truth  # noqa: E402


class Sim:
    def __init__(self, data: Path, skill_api="all", quiet=False):
        self.quiet = quiet
        self.F = Findings()
        self.W = world.World(data, skill_api=skill_api)
        self.lua, self.G, self.ns = self.W.lua, self.W.G, self.W.ns
        for e in self.W.load_errors:
            self.F.add("lua.error", "bug", "loading: " + e.split(":")[0], e[:400], "/reload")
        self.T = Truth(self.G, int(self.G.SIM_NOW))
        self.T.set_vendor_data(self.ns)
        # the fake auction house's listings come from the same data the checks use
        T, lua = self.T, self.lua

        def py_scan(iid):
            s = T.scan(int(iid))
            return (s[0], s[1]) if s else (None, None)
        self.G.SIM.pyScan = py_scan
        self.G.SIM.pyDays = lambda iid: lua.table_from(T.daily(int(iid)))
        ids = sorted(set(T.own) | set(T.feed))
        self.G.SIM.pyIds = lambda: lua.table_from(ids)
        self._pcall = lua.eval("function(fn, ...) return { pcall(fn, ...) } end")
        self.money = lambda c: self.ns.money(c)
        self.lines = []

    def log(self, msg):
        self.lines.append(msg)
        if not self.quiet:
            print("  " + msg)

    def call(self, where, fn, *args):
        """Calls fn (a Lua or Python function) protected; a Lua error is a finding. Returns its result (a tuple when
        it gave several), or None."""
        if fn is None:
            self.F.add("lua.error", "bug", where, "the function doesn't exist", where)
            return None
        t = self._pcall(fn, *args)
        n = self.lua.eval("function(t) return table.maxn(t) end")(t)
        vals = [t[i] for i in range(1, int(n) + 1)]
        self.last_ok = False
        if not vals or vals[0] is not True:
            err = vals[1] if len(vals) > 1 else "?"
            self.F.add("lua.error", "bug", where, str(err)[:400], where)
            return None
        self.last_ok = True
        vals = vals[1:]
        if not vals:
            return None
        return vals[0] if len(vals) == 1 else tuple(vals)

    def fire(self, event, *args):
        before = len(self.W.load_errors)
        self.W.fire(event, *args)
        for e in self.W.load_errors[before:]:
            self.F.add("lua.error", "bug", e.split(":")[0], e[:400], event)

    def advance(self, secs):
        self.W.advance(secs)
        errs = lt(self.G.SIM.errors)
        for e in errs:
            self.F.add("lua.error", "bug", "timer: " + str(e)[:80], str(e)[:400], "after a timer")
        self.lua.execute("SIM.errors = {}")

    def skill_rank(self, skill):
        p = self.G.SIM.me.profs
        x = p[skill] if p is not None else None
        return x.rank if x is not None else None


def play(data: Path, skill_api="all", quiet=False):
    t0 = time.time()
    S = Sim(data, skill_api=skill_api, quiet=quiet)
    S.log(f"loaded the game in {time.time() - t0:.1f} s (now: {time.strftime('%Y-%m-%d %H:%M', time.gmtime(S.T.now))} UTC)")

    def step(title, fn, *a):
        S.log(f"== {title}")
        try:
            return fn(S, *a)
        except Exception as e:  # a scenario that breaks is a finding too, the others still run
            S.F.add("lua.error", "bug", f"scenario {title}", f"{e.__class__.__name__}: {str(e)[:400]}\n{traceback.format_exc()[-600:]}", title)

    for title, fn in sc.SCENARIOS:
        step(title, fn)
    picked = step("Queue a known recipe and one you don't know", sc.queue_two)
    queue = picked[1] if picked else []
    S.log("== Open the auction house")
    sc.open_ah(S)
    step("Check prices", sc.check_prices, queue)
    step("Buy materials twice", sc.buy_materials, queue)
    step("Check prices with no answer", sc.check_hang)
    for title, fn in sc.AH_SCENARIOS:
        step(title, fn)
    return S


def report(S, out: Path):
    items = sorted(S.F.items, key=lambda f: (SEVERITY_ORDER[f["severity"]], f["rule"], f["what"]))
    by_rule = {}
    for f in items:
        by_rule.setdefault(f["rule"], []).append(f)
    order = sorted(by_rule, key=lambda r: (min(SEVERITY_ORDER[f["severity"]] for f in by_rule[r]), r))
    n_bug = sum(1 for f in items if f["severity"] == "bug")
    lines = ["# EverlookDB Auctions: virtual game report", "",
             f"{len(items)} findings ({n_bug} bugs) over {len(by_rule)} rules.", ""]
    for rule in order:
        fs = by_rule[rule]
        lines.append(f"## {rule} ({len(fs)}): {RULES.get(rule, '')}")
        lines.append("")
        for f in fs[:25]:
            lines.append(f"- **{f['severity']}** {f['what']}")
            lines.append(f"  - {f['evidence']}")
            lines.append(f"  - reproduce: {f['repro']}")
        if len(fs) > 25:
            lines.append(f"- ... and {len(fs) - 25} more")
        lines.append("")
    lines.append("## What the scenarios saw")
    lines.append("")
    lines += [f"    {l}" for l in S.lines]
    text = "\n".join(lines) + "\n"
    out.write_text(text, encoding="utf-8")
    return text, n_bug


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--data", help="a folder with copies of the saved variables (as world.DATA_FILES names them)")
    ap.add_argument("--skill-api", default="all", choices=["all", "modern", "classic", "professions"])
    ap.add_argument("--quiet", action="store_true")
    ap.add_argument("--report", default=str(HERE / "report.md"))
    a = ap.parse_args()
    if a.data:
        data = Path(a.data)
    else:
        data = Path(tempfile.gettempdir()) / "everlookdb-sim-data"
        world.copy_real_data(data)
    S = play(data, skill_api=a.skill_api, quiet=a.quiet)
    text, n_bug = report(S, Path(a.report))
    summary = text.split("## What the scenarios saw")[0]
    print(summary)
    return 1 if n_bug else 0


if __name__ == "__main__":
    sys.exit(main())
