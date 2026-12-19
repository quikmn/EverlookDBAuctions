"""Proves the simulation catches the bugs it was built for: for each fix, a scratch copy of the addon with that fix
undone, the simulation run on it, and the rule that should fire looked for (it must not fire on the code as it is).
Nothing in the repo is changed.

    nice python tests/sim/prove.py --data <dir with copies of the saved variables> [--only name,name]

A revert whose text no longer matches the code says so (the code moved on: update the revert). The UI reverts (Quest
items' background and column width, the panel's frame level, Update prices' 90-second give-up) are left out while the
auction house panels are being docked into the AH: their rules need the new entry points first."""
import argparse
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]

# name: (file, old text, new text, the rule that must fire, what the bug was)
REVERTS = {
    "cooldown": ("Profit.lua", "-- Whether recipe r (making item id) is a cooldown craft.",
                 "Pr.COOLDOWN, Pr.COOLDOWN_SPELL = {}, {}\n-- Whether recipe r (making item id) is a cooldown craft.",
                 "craft.cheap-craft", "Mooncloth costed at Felcloth's price (no cooldown list)"),
    "hopeful": ("Profit.lua", "Pr.HOPEFUL = 2 ", "Pr.HOPEFUL = 1e9 ",
                "craft.hopeful-sale", "a hopeful listing counted as the sale price"),
    "usual-1day": ("ProfitWindow.lua", "and (tonumber(days) or 0) >= 3 then return v end", "then return v end",
                   "craft.hopeful-sale", "a one-day market value (today's hopeful listing) used as the usual price"),
    "plausible": ("DisenchantOdds.lua", "local function plausible(k, mat, avg)\n",
                  "local function plausible(k, mat, avg)\n  do return true end\n",
                  "flip.count-over-max", "5.9 Large Brilliant Shards from blue gloves"),
    "estimate-low": ("Flips.lua", 'if mats and (source == "estimate" or source == "rough") then',
                     "if false then", "flip.estimate-not-low", "estimated odds counted at the middle of their range"),
    "unknown-recipes": ("ProfitWindow.lua", "(recipes[e.creates] or toLearn(e.creates))", "recipes[e.creates]",
                        "msg.contradiction", "Check prices skipped a queued recipe you don't know (Ghostweave Hood)"),
    "skill-classic": ("Flips.lua", "function F.enchantingSkill()\n",
                      "function F.enchantingSkill()\n  do\n    if type(GetNumSkillLines) ~= \"function\" or type(GetSkillLineInfo) ~= \"function\" then return nil end\n"
                      "    for i = 1, GetNumSkillLines() do\n      local name, header, _, rank = GetSkillLineInfo(i)\n"
                      "      if type(name) == \"string\" and not header and name:lower() == \"enchanting\" then return tonumber(rank) end\n"
                      "    end\n    return nil\n  end\n",
                      "skill.api", "Flips read Enchanting only from the Classic skill list"),
    "skill-try": ("Flips.lua", "return (function(okCall, ...) if okCall then return ... end end)(pcall(fn, ...))",
                  "local okCall, a, b, c, d = pcall(fn, ...)\n  if okCall then return a, b, c, d end",
                  "skill.api", "GetProfessionInfo's skill line (7th value) cut off"),
    "vendor-limited": ("VendorPrice.lua", [("  if not list then return nil end\n  local d = cdb()", "  local d = cdb()"),
                                           ("  local r = V.ratio()", "  if not list then return nil end\n  local r = V.ratio()")],
                       None, "craft.vendor-not-sold", "a limited-stock vendor price used as a material's cost"),
}


def run_sim(root: Path, data: str, report: Path):
    cmd = [sys.executable, str(root / "tests/sim/sim.py"), "--quiet", "--data", data, "--report", str(report)]
    subprocess.run(cmd, capture_output=True, text=True, timeout=900)
    text = report.read_text(encoding="utf-8") if report.exists() else ""
    return {m.group(1): int(m.group(2)) for m in re.finditer(r"^## (\S+) \((\d+)\)", text, re.M)}, text


def copy_tree(dest: Path):
    def ignore(d, names):
        return [n for n in names if n in (".git", "__pycache__", "screenshots", "curseforge", ".release", "report.md")]
    shutil.copytree(ROOT, dest, ignore=ignore)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", required=True)
    ap.add_argument("--only")
    a = ap.parse_args()
    names = a.only.split(",") if a.only else list(REVERTS)
    scratch = Path(tempfile.mkdtemp(prefix="everlookdb-prove-"))
    try:
        base_dir = scratch / "base"
        copy_tree(base_dir)
        base, _ = run_sim(base_dir, a.data, scratch / "base.md")
        print("as it is:", ", ".join(f"{k} {v}" for k, v in sorted(base.items())) or "no findings")
        ok_all = True
        for name in names:
            file, old, new, rule, what = REVERTS[name]
            d = scratch / name
            copy_tree(d)
            p = d / file
            src = p.read_text(encoding="utf-8").replace("\r\n", "\n")
            # one (old, new), or several as a list in place of old
            subs = old if isinstance(old, list) else [(old, new)]
            if any(src.count(o) != 1 for o, _ in subs):
                print(f"{name:18} REVERT NO LONGER APPLIES ({file}: the text isn't there once)")
                ok_all = False
                continue
            for o, n_ in subs:
                src = src.replace(o, n_)
            p.write_text(src, encoding="utf-8")
            got, text = run_sim(d, a.data, scratch / f"{name}.md")
            n, b = got.get(rule, 0), base.get(rule, 0)
            caught = n > b
            ok_all = ok_all and caught
            ex = ""
            if caught:
                m = re.search(r"^## " + re.escape(rule) + r".*?\n\n- (.*?)\n  - (.*?)\n", text, re.M | re.S)
                ex = f": {m.group(1)[:90]} / {m.group(2)[:140]}" if m else ""
            print(f"{name:18} {'CAUGHT' if caught else 'MISSED'}  {rule} {b} -> {n}  ({what}){ex}")
        return 0 if ok_all else 1
    finally:
        shutil.rmtree(scratch, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
