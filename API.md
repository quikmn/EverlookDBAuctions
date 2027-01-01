# EverlookDB Auctions for addon authors

A small API, read-only apart from adding shopping lists, so other addons can use these prices without reading the saved data. It reads what is already saved and never sends anything to the server.

```lua
local api = EverlookDBAuctionsAPI
if api and api.version >= 1 then
  local low, age, qty, auctions = api.price(itemID)
end
if api and api.version >= 3 then
  local low, age, qty, auctions, source = api.price(itemID)   -- source: "own" or "shared"
end
if api and api.version >= 2 then
  local ok, isNew = api.addShoppingList("Mageweave Bag", { { 4338, 8 }, { 2321, 2 } })
end
```

- `api.version`: a number that goes up by one whenever something is added. Nothing is ever removed or changed.
- `api.price(item[, suffix[, side]])` returns, or `nil` when there is no price:
  - the lowest buyout per unit, in copper
  - how old that price is, in seconds
  - how many are up
  - how many auctions (`nil` when only a normal search saw it)
  - (version 3) where it is from: `"own"` (this player's scans and searches) or `"shared"` (other players' newest scan, from the EverlookDB App; see the Price Feed in the README). Whichever is newer is returned.
- `api.history(item[, side])`: the lowest price per day for the last 30 days, oldest first: `{ { day = <unix time at the start of the day, UTC>, low = <copper> }, ... }`, own and shared scans together. It's an empty table when there is none.
- `api.disenchant(item)` returns, or `nil` when the item can't be disenchanted or a material has no price yet:
  - the estimated auction house value of disenchanting it, in copper
  - the age in seconds of the oldest material price it used
  - (version 5) where the chances are from: `"players"` (players' disenchants, from the Price Feed), `"measured"` (version 6: disenchants counted in vanilla) or `"estimate"`

- `api.addShoppingList(name, items)` (version 2) saves a shopping list in the auction house's Shopping tab: `items = { { itemID, count }, ... }`. A list with the same name is replaced, so pushing it again updates it. Returns `true` and whether the list is new, or `false` and why: `"no name"`, `"no items"`, `"loading"` (the game hasn't loaded every item's name yet: call again in a moment) or `"not ready"` (the addon hasn't loaded its saved data yet). It is the one call that writes, and it only adds or replaces a list.
- `api.addShoppingList(name, items, info)` (version 9): the list says where it is from and what it was planned to cost.
  - `info.why`: the reason, in a few words, shown on the list: `"Tailoring skill-up 168 to 225 on Brannoc: materials to buy"`. `info` can also be just that string.
  - `info.source`: the addon and page, shown on the list: `"EverlookDB Crafting · Skill-up guide"`. Without it, the calling addon's title (from its TOC) is used.
  - Each item can carry the price the plan used for one, in copper: `{ itemID, count, planned = { count, each, at } }` (also accepted: `{ itemID, count, each }` or `{ itemID = , count = , each = , at = <unix time it was priced> }`). It is saved per search as `planned = { count, each, at }`. The count saved is the list's count for that item.
  - The third argument can also be the plan itself: `addShoppingList(name, items, { total, at, source, openCmd = "/ecraft plan" })`. It is read as `info = { why = <its reason>, source = <its source>, plan = <it> }`: a `reason` field in it is the list's reason.
  - `info.plan = { total = <copper>, n = <materials>, at = <unix time>, openCmd = "/ecraft guide" }`: every field is optional. `total` is the sum of `count * each` when it is left out. `openCmd` is a slash command that opens the plan again; the list's Open plan button runs it.
  - The name it was saved under comes back as a third value. `"<Profession> skill-up"` with a range in `info.plan.reason` or `info.why` (`"Tailoring 150 to 230"`) is saved as `"Tailoring 150–230 · <character>"`, so every character and range has its own list and sending the same plan again updates it. Other names are kept as sent.
  - The list also keeps who made it (this character, `"Name-Realm"`) and when (server time). Pushing it again under the same name records who changed it and when, keeps who made it first, and replaces the plan. Without a new plan the old one is dropped, because it priced the old amounts.
  - With a plan, Shopping lists shows "Plan: 75g 01s for 8 materials, priced 01 Jan 04:58". Check prices compares each item with the auction house now, and Buy this list shows what was spent against the plan. Before buying an item whose price is 30% or more over its planned price, the Buy button turns orange and says how far over it is.

- `api.mail` (version 4): lets a mail addon tell the income ledger what it read and took from the mailbox, so every mail is counted once however it was opened. See the comments at the top of `API.lua`.

- `api.search(text[, exact])` (version 8): searches `text` at the open auction house: the window goes to its Buy page, the text goes in the search box and the search runs as pressing Search does. Returns `true` when it searched, `false` when the auction house is closed or the text is empty. `exact` says the text is a whole item name; Blizzard's search has no exact mode, so the same search runs and that item is among the results.
- `api.inventory` (version 7): what each of your characters on this realm and faction has, and where: bags, bank, mail (with mail on its way from another of your characters), auctions, worn gear, the guild bank, and gold. One store for every EverlookDB addon. With EverlookDB Inventory loaded the counts come from it (`EverlookInventoryAPI`, with your other WoW accounts' characters marked `other = true`). `count(item)`, `usable(item[, withAlts])`, `owned([withAlts])`, `bagsOf(name, realmID)`, `characters()`, `gold()`, `onChange(fn)`. See the comments at the top of `API.lua`.

`item` is an item ID or an item link. A link carries its random-stat version ("of the Bear"), and `price` then looks up that version. With an ID, pass the version's suffix ID as `suffix`. Prices are for the player's realm and their own faction's auction house, or for the one that is open now. Pass `side` (`"Alliance"`, `"Horde"` or `"Neutral"`) to pick one. Returned tables are copies, and the API table can't be written to.
