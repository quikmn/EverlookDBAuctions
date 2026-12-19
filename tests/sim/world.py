"""The virtual game: one Lua 5.1 state (lupa) with tests/mock.lua and tests/sim/game.lua as the game, the player's
saved variables (copies of the real ones), the Price Feed, and then both addons loaded file by file as their TOCs
list them: EverlookDB Auctions (this repo) and EverlookDB Crafting (its queue and recipes, through its real API).
Then the login events, and the fake auction house (fakeah.lua) put in place of the search queue's sending side."""
import shutil
import sys
from pathlib import Path

from lupa import lua51

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / "tests"))
from run import source_of  # noqa: E402  the test suite's loader: Skin.lua with its libraries, Search.lua with Formula.lua

GAME = Path("D:/World of Warcraft/_forever_")
ACCOUNT = GAME / "WTF/Account/DEKIS"
CHAR_DIR = ACCOUNT / "93/Isa-Insidejob/SavedVariables"
FEED_DIR = GAME / "Interface/AddOns/EverlookDBAuctions_Shared"
CRAFTING = Path("D:/Dev/EverlookDBCrafting")

# Which copied file is which: (name in the data folder, where it comes from)
DATA_FILES = [
    ("EverlookDBAuctions.lua", ACCOUNT / "SavedVariables/EverlookDBAuctions.lua"),
    ("EverlookDBCrafting.lua", ACCOUNT / "SavedVariables/EverlookDBCrafting.lua"),
    ("EverlookDBInventory.lua", ACCOUNT / "SavedVariables/EverlookDBInventory.lua"),
    ("char/EverlookDBAuctions.lua", CHAR_DIR / "EverlookDBAuctions.lua"),
    ("char/EverlookDBCrafting.lua", CHAR_DIR / "EverlookDBCrafting.lua"),
    ("feed/Shared.lua", FEED_DIR / "Shared.lua"),
    ("feed/EU-6946-Alliance.lua", FEED_DIR / "EU-6946-Alliance.lua"),
    ("feed/EU-6946-Neutral.lua", FEED_DIR / "EU-6946-Neutral.lua"),
    ("feed/DEOdds.lua", FEED_DIR / "DEOdds.lua"),
]


def copy_real_data(dest: Path) -> Path:
    """Copies the player's saved variables and the Price Feed into dest (read only from the game folder)."""
    for name, src in DATA_FILES:
        out = dest / name
        out.parent.mkdir(parents=True, exist_ok=True)
        if src.exists():
            shutil.copyfile(src, out)
    return dest


def toc_files(toc: Path):
    out = []
    for line in toc.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            out.append(line.replace("\\", "/"))
    return out


class World:
    """The loaded game. lua: the runtime; ns: EverlookDB Auctions' private table; cns: EverlookDB Crafting's;
    G: the Lua globals; load_errors: files that failed to load or events that threw (each a finding)."""

    def __init__(self, data: Path, skill_api="modern", now=None):
        self.data = data
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.G = self.lua.globals()
        self.load_errors = []
        self._run = self.lua.eval("""function(src, name, ...)
          local f, err = loadstring(src, name)
          if not f then return false, err end
          local ok, e = pcall(f, ...)
          return ok, e
        end""")
        self.lua.execute(source_of("tests/mock.lua"))
        if now:
            self.G.SIM_NOW = now
        self.exec_file(HERE / "game.lua", "sim/game.lua")
        self.G.SIM.skillApi = skill_api
        # saved variables, as the game reads them before ADDON_LOADED
        for name, _ in DATA_FILES:
            p = data / name
            if p.exists() and not name.startswith("feed/"):
                self.exec_file(p, name)
        self.exec_file(HERE / "player.lua", "sim/player.lua")
        self.exec_file(HERE / "fakeah.lua", "sim/fakeah.lua")
        # EverlookDB Auctions, then its Price Feed (an addon that depends on it), then EverlookDB Crafting
        self.ns = self.lua.table()
        self.load_addon("EverlookDBAuctions", ROOT, ROOT / "EverlookDBAuctions.toc", self.ns)
        for name in ["feed/Shared.lua", "feed/EU-6946-Alliance.lua", "feed/EU-6946-Neutral.lua", "feed/DEOdds.lua"]:
            if (data / name).exists():
                self.exec_file(data / name, name)
        self.cns = self.lua.table()
        if CRAFTING.exists():
            self.load_addon("EverlookDBCrafting", CRAFTING, CRAFTING / "EverlookDBCrafting.toc", self.cns)
        self.G.SIM.loaded = self.lua.eval("{ EverlookDBAuctions = true, EverlookDBCrafting = true, EverlookDBAuctions_Shared = true }")
        for addon in ["EverlookDBAuctions", "EverlookDBAuctions_Shared", "EverlookDBCrafting"]:
            self.fire("ADDON_LOADED", addon)
        for e in ["PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "SKILL_LINES_CHANGED", "BAG_UPDATE_DELAYED"]:
            self.fire(e)
        self.advance(1)
        self.lua.eval("function(ns) SIM.installAH(ns) end")(self.ns)

    def exec_file(self, path: Path, name: str):
        ok, err = self._run(path.read_text(encoding="utf-8"), name)
        if not ok:
            if name.startswith("sim/"):   # the virtual game itself is broken: nothing after it means anything
                raise RuntimeError(f"{name}: {err}")
            self.load_errors.append(f"{name}: {err}")

    def load_addon(self, addon, root: Path, toc: Path, ns):
        for rel in toc_files(toc):
            p = root / rel
            if not p.exists() or p.suffix != ".lua":
                continue
            text = (root / rel).read_text(encoding="utf-8")
            ok, err = self._run(text, f"{addon}/{rel}", addon, ns)
            if not ok:
                self.load_errors.append(f"{addon}/{rel}: {err}")

    def fire(self, event, *args):
        """Sends a game event to every frame that registered it (as the game does), errors noted."""
        errs = self.lua.eval("""function(e, ...)
          local errs = {}
          for _, f in ipairs(MOCK_FRAMES) do
            local h = f.scripts and f.scripts.OnEvent
            if h and (rawget(f, 'simEvents') == nil or f.simEvents[e]) then
              local ok, err = pcall(h, f, e, ...)
              if not ok then errs[#errs + 1] = tostring(err) end
            end
          end
          return errs
        end""")(event, *args)
        for i in range(1, len(errs) + 1):
            self.load_errors.append(f"event {event}: {errs[i]}")

    def advance(self, secs):
        self.G.SIM.advance(secs)
