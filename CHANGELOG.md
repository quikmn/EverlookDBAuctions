# EverlookDB Auctions

## v0.62.0 (2027-01-02)

- Where disenchant odds come from (/eah de status): "Players' disenchants (updated 2027-01-02), else odds measured in vanilla", without a count of items.

## v0.61.0 (2027-01-01)

- Item tooltips say less, and each fact once. Lesser Astral Essence with Shift went from 32 lines to 27, together with EverlookDB 0.19.2 and EverlookDB Inventory 0.4.3:
  - With Shift, the quantity is in the section's title, once: "Prices, stack of 20" (Ctrl: "Prices, your stack of 14"; without Shift: "Prices, each"). The lines under it no longer each say "for 20".
  - One line per auction house: "AH price  1,250 listed, 3 h old" with the price on the right. "Other players' scan" and "/reload for newer prices" are gone from tooltips; the price's age stays on the line. Why prices are old ("is the EverlookDB App running?") is said on the Price Feed's line and by /eah status, not on every tooltip.
  - The week's trend is on the AH price line ("up 35% this week") instead of a "Rising" line of its own. "Many listed" stays a line.
  - "You last paid  24 days ago" is a line of its own under the prices; before, it was indented under the neutral house as if it were that house's.
- The short tooltip (without Shift) shows the AH price with its age only ("AH price  each, 3 h old"); the number listed is Shift's. The neutral auction house shows only when it changes a decision, with by how much: "Neutral AH  each, 40% more after cut" (what selling there pays after its 15% cut against your side's after 5%) or "27% cheaper".
- Checked: a neutral price of "3" next to a 1g+ market value was 3 gold for a stack of 20 (15s each, 570 listed), the real lowest buyout at Booty Bay, Gadgetzan and Everlook then, not a per-item or per-stack mix-up.
- The shared tooltip layout is EverlookTooltip 8: an addon can word its section's header (t:Title).

## v0.60.1 (2027-01-01)

- Buy this list shows its figures as rows, with the label on the left and the amount on the right. Each amount sits on one line with its coins, so it never wraps and no coin comes loose from its number. The box is wider (340 px) and grows to fit its rows.
- For the item being bought: "Each" (or "8 at, each" for each price), "Total for 12", "Average each", "Planned each" and "vs usual (1g 4s each)", for example "5% over". Then one verdict line: "6% over the plan's price", "At the plan's price" or, without a plan, "About the usual price".
- For a list with a plan, right under those rows: "Bought so far", "Plan total", "Left, plan prices" and "Left, prices at 12:07", or "press Check prices" before a check. The empty gap between the item and the plan is gone.
- Before a search: "Whole list, usual prices", "Usual each", "This one, 12 at usual" and "Max each", each as a row. When done: "Bought 2 items" with the total, then each item with what it cost.

## v0.60.0 (2027-01-01)

- Item tooltips are short by default. Each topic gets one line with its verdict and the numbers behind it, and there are no section headers. Black Mageweave Leggings went from 38 added lines to 9:
  - Sell: "Sell to vendor  each, AH pays less  48s 32c", only for an item in your bags. The reason is on the line.
  - AH price: "AH price  each, 14 listed, 2 h old  48s 33c". It shows your side's house, or the neutral one when yours has no price.
  - Crafting, for items with a recipe: "Make it" and "Buying saves" or "Making saves". Who can make it shows only when making saves and you can't. "Crafting earns" shows only when crafting earns.
  - Disenchant: one line, "Disenchant  each, more than selling  ~70s 8c". It shows only when disenchanting pays more than selling, or when your Enchanting skill is high enough. An enchanter also sees "selling pays more".
  - Gear: "Upgrade  Demonology +20%, Affliction +19%" with "over Thistlefur Pants of Stamina" under it. It shows the two best specs, then "+1". Nothing shows when the item is not an upgrade for any of your specs.
  - The last line, in grey, says "Shift: details".
- Hold Shift for every detail, the same as before: reagents with prices, 30-day low and market value, the neutral house, who can make it, disenchant materials and odds, and each spec's upgrade. Pressing or releasing Shift switches between the two.
- New setting "Detailed tooltips always" (off) under Tooltips. It is shared with the other EverlookDB addons. The settings for each tooltip line stay as they were.
- "Item level" is left out when the game or an item level addon (TacoTip and similar) already shows it. In the short tooltip it is never shown.
- The tooltip lines are kept for 2 seconds per item, so the game's refresh of a hovered bag slot (5 times a second) builds nothing new. In UISandbox the short tooltip takes about a sixth of the time of the full one.

## v0.59.5 (2027-01-01)

- Buy this list opens as a box of its own in the middle of the screen, above the auction house. Drag its title bar to move it; it opens where you left it next time. Everything in it works as before.
- Each item bought shows a card at the top of the screen with a coin chime: "Bought 12 Mageroyal for 3s 48c" and "29c each, about the usual price". When the whole list is bought, one more card says so, for example "Alchemy skill-up: all 14 bought" and "9g 36s in total (plan 9g 50s)", and the box closes by itself. When something was skipped or couldn't be bought, the box stays open and says what is left.
- A shopping list shows the searches still to buy first. Searches bought in full come after them, dimmed, with "18 of 18 bought". Above the searches a summary says how many are left, what they cost at usual prices and how many are bought: "3 left to buy · about 1g 20s · 11 bought".
- A list with more rows than fit shows "7 more below" with an arrow at its bottom edge, over a fade of the last row, and "2 more above" at the top once scrolled. Click it to scroll a page. This works in every list in the addon.
- The Check prices and Open plan buttons have their own row under the list's reason, so they never cover it. A long plan line is cut short before it pushes the buttons past the edge.

## v0.59.4 (2027-01-01)

- Shopping lists shows the newest list first: the left column is sorted by when each list was last made or changed. Lists from before that was recorded come last, in their old order.
- Every list in the left column has a second line with who changed it, when and from where, for example "Brannoc · today 08:08 · Crafting" or "Brannoc · 5 min ago · by hand". Lists made or changed in the last 30 minutes, or since you logged in, have a gold "new" tag.
- Skill-up lists from EverlookDB Crafting are named after the plan and the character: "Tailoring 150–230 · Brannoc" instead of "Tailoring skill-up". Sending the same plan again updates that list. Another character or another range gets its own list.
- The header of a list says who made it, when and from which addon and page: "Made by Brannoc · 01 Jan 08:06 · EverlookDB Crafting (Skill-up planner)". "Changed 08:08" follows only when the list was changed later. A list from before this was recorded says "Made: not recorded (older list)".
- When another addon adds or updates a list while Shopping lists is open, that list is picked and its row flashes once.
- For addon authors: `addShoppingList` returns the name the list was saved under as a third value.

## v0.59.3 (2027-01-01)

- Guns and crossbows are in slot "ranged", like bows, and no longer in slot "wand". `slot is wand` finds only wands and `slot is ranged` finds bows, guns and crossbows, the same as on everlookdb.com. The game files all three under one slot; the search now tells them apart by weapon type.

## v0.59.2 (2027-01-01)

- Hovering something you can craft shows what it is made from. Under Crafting, a "Made from" list gives each reagent with its icon, how many, its name in its quality colour and what that many cost, for example "4 × Silk Cloth  1s 92c each  7s 68c". Reagents a vendor sells are marked "vendor" and use the vendor's price when it is cheaper. The most expensive reagents come first; after six the rest are one line, "+2 more", with what they cost. A recipe that makes several lists the reagents for one craft and gives every other figure per item.
- Make or buy in three lines: "Buy ready-made" (the lowest auction, or a vendor when cheaper), "Make it" (the reagents for one) and "Making saves" or "Buying saves", each per item. When none of your characters can make it yet, the line says "once learned".
- Who can make it: "You: learned" with your skill, or "You: not learned" with the profession and the skill it is learned at, then your alts and your guild. These need EverlookDB Crafting; its own "You can make this" and "Your alt can make this" lines are left out so nothing shows twice.
- Selling what you craft has its own small heading, "Craft to sell", over "Sells on AH for" and "Crafting earns". "Materials cost" is gone: "Make it" replaces it.
- The lines are worked out once per item and kept until a price changes, so hovering costs nothing extra.

## v0.59.1 (2027-01-01)

- Item tooltips are much narrower and easier to read. Our lines never make a tooltip wider than about 300 pixels; long facts go on their own line under the value. On Black Mageweave Gloves the tooltip went from about 500 to about 310 pixels wide.
- Our lines come in sections with a short header: Prices, Crafting, Disenchant, Gear, Who has it.
- Every price says its unit: "each", or "for 20" while Shift or Ctrl shows a stack. "Sell on AH" shows what you get after the cut, with "Vendor pays" on the line under it.
- The auction house line is "AH price" with its facts under it in words: "308 listed, 30 min old, other players' scan".
- Crafting is three aligned lines: Materials cost, Sells on AH for (after the cut) and Crafting earns or Crafting loses. This replaces "Craft" and "Craft and sell".
- Disenchant shows the value first, then the materials, then where the odds come from ("Odds from players' disenchants", "Odds from the original game's records") and how old the prices are. Your own results say how many disenchants they come from.
- Gear upgrades put "Instead of <your item>" and "Needs level 38" on their own lines under the upgrade.

## v0.59.0 (2027-01-01)

- Every shopping list shows where it came from. Under its name: who made it, when, and which addon and page made it (for example "Made by Why · 01 Jan 04:58 · EverlookDB Crafting · Merchant's Favor"), with the reason on its own line. Hovering a list on the left shows the same lines. Lists you make with New say "by hand", imported lists say "imported", and lists saved before this version say "Made before this was recorded". Adding searches later records who changed the list and when, and each search's tooltip says who added it.
- A list made from a plan, such as EverlookDB Crafting's skill-up planner, shows that plan: "Plan: 75g 01s for 8 materials, priced 01 Jan 04:58", with Open plan to go back to it.
- Check prices on a list prices every item still to buy and sets it against the plan in a table: Item, Need, Plan each, Now each, Now for the need, Change. At the open auction house it reads the live auctions item by item, with a progress bar and without freezing the game. Away from it, it uses the newest scan and says how old that scan is. A totals line gives Plan, Now and the difference. Items 30% or more over the plan are marked in orange with a line each, and Recalculate opens the plan again.
- Buy this list keeps count of what you spent against the plan and what is left, at the plan's prices and at the last check's. When an item costs 30% or more over its planned price, the Buy button turns orange and says how far over it is, for example "Buy for 14g 69s, 52% over plan".
- For addon authors: EverlookDBAuctionsAPI version 9. `addShoppingList(name, items, info)` takes a reason, a source and a plan (see API.md).

## v0.58.3 (2027-01-01)

- At the auction house the window moves again by dragging its empty space on every page, such as Shopping lists and Crafting profit, not only by its top bar. The whole auction house comes along, as with the top bar. The top bar also moves it when another addon has put its own drag on the auction house.

## v0.58.2 (2027-01-01)

- Shift-click on an item in EverlookDB Crafting's guide searches it at the auction house when it is open: the Buy page comes up with the name in its search box. For addon authors: EverlookDBAuctionsAPI version 8 adds `search(text, exact)`.

## v0.58.1 (2027-01-01)

- Mail on its way to one of your characters is named as such, with who sent it ("mail on its way from Bulbasaur"), instead of just "mail".
- Shopping lists: the New, Import and Consumables buttons fit inside the lists column. Consumables stuck out past its right edge.

## v0.58.0 (2026-12-31)

- Item lists work like the game's own item buttons: Shift-click puts the item's link in chat (it opens the chat box if none is open), and Ctrl-click or Shift-right-click shows it in the dressing room. This works in Advanced search, Buy, Deals, Quick sell, Sell all, Gear upgrades, Profit, the AH log, Raid kit and Leveling. In Quick sell's bag list, Shift-right-click still hides an item.
- Advanced search takes queries copied from everlookdb.com: the `| project ...` step is accepted (the list keeps its own columns), and a column the addon doesn't have, such as dodge or parry, is named in the message instead of "can't go here".

## v0.57.0 (2026-12-23)

- At the auction house you can move the window by its top bar: hold the left mouse button and drag, and the whole auction house comes along. It opens where you left it. Reset spot in the General settings puts it back where the game opens it.
- High interest charts get every hourly price everlookdb.com has from the last 35 days (players' scans and Blizzard's hourly data), also hours nobody with the addon was online. It comes through the Price Feed and needs the EverlookDB App 0.10 or newer.
- High interest: the Check next button no longer runs over Refresh all when an item's name is long.
- High interest: adding items is easier. The box is at the top of the page and Enter adds what you typed. Several items at once work too, with commas between them (Flask of the Titans, Black Lotus). While the page is open, Shift-clicking an item in your bags adds it.

## v0.56.1 (2026-12-22)

- Item tooltips show Last bought: what you paid each the last time you bought the item at the auction house, and how long ago. It can be turned off with the other tooltip lines in the settings.

## v0.56.0 (2026-12-21)

- New: High interest (Plan & profit menu, or /eah interest <item>). Follow up to 100 items closely. Every price the addon sees for them is kept with its time and where it came from: your searches, your full scans, the Price Feed and the daily lows. Each item gets a chart by the hour, day, week, month, quarter or year, and one line that says if the price is cheap, normal or high right now. At the auction house, Refresh all checks the whole list in one request, and Check next looks one item up in full. The price points are kept in a small extra addon, EverlookDB Auctions: price history, which comes in the same download.
- Crafting profit: costs are the current price again. Using what you paid in the last 3 days (the blue costs) is now off unless you turn it on in the settings.
- The 30-day price charts get a price for every day through the Price Feed, also days nobody with the addon was online.

## v0.55.1 (2026-12-21)

- Fixed: Blinding Powder showed as "below vendor price", but vendors don't buy it. Items vendors refuse never count as below vendor price now. The addon also learns new ones itself: when a vendor refuses an item you try to sell, it is remembered.
- Deals no longer shows gray items, or items whose only deal is that a vendor pays more. Those are under Below vendor, now the last chip, as their own list.

## v0.55.0 (2026-12-21)

- Quick sell: "Post anyway?" no longer ends in "Interface action failed because of an AddOn". When you have already said yes to our own price check, the auction house's second ask is confirmed in the same click, so Blizzard's confirm box (whose button failed) is never needed.
- Loot cards are now slim bars: about half as tall and a bit narrower, one line with the icon, the name in its quality colour and the price on the right, on a see-through shade instead of a solid grey card. The small > on the right still opens the Loot log.
- New page in the menu: Cheap consumables. Pick a class, spec and level and it lists the cheap consumables worth using while leveling (the planner's Value picks for that level), with what they cost on your auction house. It starts as your own character; Me puts you back.
- Cheap consumables also suggests one enchant per slot for that level: an enchanter's enchant (bring the reagents; it shows which) or an armor kit or scope you use yourself, including WoW Forever's Mystic (spell power) and Forceful (attack power) armor kits. Each is the one worth most to your spec while leveling, within what an enchanter of about your level can make and what's cheap at that level.
- At the auction house, Buy these goes through them one item at a time, like Raid kit, reagents and kits included. Click a row to search the item.
- Also on the Home page, and /eah leveling.
- Gear upgrades: add a test character from the character list (Add a test character...: a class, then a level). It has nothing on, so every slot shows the best gear for that level; pick its spec as usual, change its level in the box beside it, and Forget it like an alt.
- Fixed: Cheap consumables and Raid kit could suggest an item your class can't use, such as Scroll of Rat Familiar (mages only) for a hunter, or Rage Potions and Thistle Tea for other classes. Items limited to some classes now show only for those classes.
- Fixed: at the auction house, after My auctions or Sell, Blizzard's view could show through Deals and the other pages (its Auctions and Bids tabs, list and Cancel Auction button). The addon's pages now put Blizzard's Buy view back under them.

## v0.54.2 (2026-12-20)

- Disenchanting page: your bags first, as a plain "Sell it: 1g 19s on the AH" or "Disenchant it: about 17s" per item, with the other option in grey. The log of what you've disenchanted is below it.
- Gear you keep isn't listed: anything in an equipment set, and anything Gear upgrades marks as an upgrade.
- What an item sells for on the AH counts its usual price when one hopeful listing asks more.

## v0.54.1 (2026-12-20)

- Disenchant flips count each material at today's price when it sells for less than usual: Nexus Crystals at 38g now, not the 49g they used to go for. No more flips that only pay off at last month's prices.
- Blue gear gives exactly one shard, and flips count it that way. Old records said 1.07, which made some blues look slightly profitable when they weren't.
- Below vendor only lists an item once the game confirms what a vendor pays for it. Golem Heart (WoW Forever lowered it from 2g 50s to 50s) no longer shows as a 1g 99s deal.

## v0.54.0 (2026-12-20)

- The auction house and the main window are one now. At the auction house, the /eah window sits right inside it, with the same menu on the left: Buy, Sell, Quick sell and My auctions, then Deals, Shopping lists, Crafting profit, Level a profession, Gear upgrades, Raid kit, Quest items and the rest. Pick anything and it opens in place, no extra tabs along the bottom.
- Blizzard's Buy, Sell and Auctions are still there: pick them in the menu or use Blizzard's own tabs.
- The auction house opens on the page you used there last (or Buy, or Quick sell: your choice in General settings).
- Away from the auction house, Buy, Sell, Quick sell and My auctions stay in the menu and say "Open the auction house to use this".
- Level a profession has a Buy materials button: it buys what your crafting queue still needs, checking the prices first, just like Crafting profit.
- Raid kit has a Buy this kit button at the auction house. Gear upgrades buys the upgrades one by one there too.
- Prefer Blizzard's auction house as it comes? Turn off "Show this window inside the auction house" in General settings.
- Deals, Disenchant flips and Crafting profit only trust an item's "usual price" once it rests on 3 days of prices. A brand-new item's one hopeful listing no longer makes cheap gear look like a bargain.
- Devout Gloves and the other impossible disenchant records are now really left out, and Disenchant flips reads your Enchanting skill however the game reports it.
- Materials from vendors with only a few in stock (like Coarse Blasting Powder) no longer count as cheap vendor buys.
- Vendor prices now also include what players saw in vendor windows.

## v0.53.0 (2026-12-19)

- Check prices answers with a clear table. For each queued recipe it shows what the materials cost now, what it sells for, the profit and a coloured verdict: Good, Thin or Not worth it. Short notes underneath say what changed, and a total covers several recipes. It also says what learning a recipe you don't know yet costs, and after how many crafts that pays back.
- Check prices and Buy materials work for recipes you don't know yet. Queue one from Easy to get or All recipes and check it, instead of getting "queue some crafts first".
- The queue line names what is queued ("Ghostweave Hood x1"), not just "2 recipes, 2 crafts".
- Vendor prices are real now. Crafting profit only counts a material at a vendor's price when a vendor really sells it without a stock limit, at what that vendor charges for one. Black Lotus, Arcane Crystal and Fel Crystal no longer look like vendor items worth a few silver, and some recipes' profits are much lower and honest.

## v0.52.1 (2026-12-19)

- Disenchant flips are honest about what gear gives. A few old disenchant records were impossible (Devout Gloves "giving" 5.9 Large Brilliant Shards, when blue gear gives one). Those are never used now, and the item counts its bracket's odds. Where nobody has measured the odds yet, like 1-2 Nexus Crystals from level 61+ purple gear, a flip counts the low end, so it no longer promises profit from the lucky case.
- Disenchant flips knows your Enchanting skill on WoW Forever. It used to say "this character has no Enchanting" and show gear of every level. Item tooltips also tell you again when you can disenchant something yourself.
- The Disenchant flips box is shorter: a line with the flips and their profit, a line with where the prices are from or what is happening. Search now is now Update prices, and it shows "Searching..." and how many items have come in so far. It never stays stuck. The Disenchanting button is gone; it's in the menu on the left.
- Quest items no longer lets the auction house's own list show through (the stray star and faint prices behind it), and its price column fits big prices.

## v0.52.0 (2026-12-19)

- Crafting profit is more honest about what you make. When the cheapest listing is far above what an item usually sells for, the row counts the usual price and says "usual price", so one hopeful 999g auction no longer shows as a 745g profit.
- More cooldown crafts count at their AH price when another recipe needs them: Legionite Bar, Elemental Fire, Refined Scale of Onyxia, and gold and truesilver bars from transmutes. When an item has a normal recipe too, like Smelt Gold, that one is used.
- A material you paid more for than it costs now counts at today's price.
- Enchants no longer add a blank recipe to the list.

## v0.51.2 (2026-12-19)

- The price check before Buy materials now reads every listing of each material, also items sold one at a time, and works out the real price for the whole amount you need, not just the cheapest one.

## v0.51.1 (2026-12-19)

- Crafting profit no longer prices Mooncloth, Arcanite Bars, transmuted essences or Refined Deeprock Salt at their crafting cost when another recipe needs them. You can only make those once every few days, so they now cost their AH price, and Mooncloth gear shows its real cost. Their own rows say "cooldown".

## v0.51.0 (2026-12-19)

- Buy materials in Crafting profit checks every price first. It shows what the materials cost and what you make at today's prices, and buys only on your next click. Each item is then bought for at most 10% over the price just checked, so a price that jumped while you were buying is never paid by surprise.

## v0.50.0 (2026-12-19)

- Raid kit is yours to change: the x on a row takes it off, a click on its count changes how many, and the box under the list adds any item (type its name or Shift-click it). Each raid keeps its own kit for your class and spec, and Reset to suggested starts over.
- Type vendor in Crafting profit's search to see only recipes that sell to a vendor for more than their materials cost.

## v0.49.1 (2026-12-19)

- Below vendor no longer lists items whose vendor price WoW Forever lowered, like Essence of Anarchy and Golem Heart (2g 50s before, 50s now). The addon remembered the old price; it now checks it against the game and updates it.

## v0.49.0 (2026-12-19)

- Crafting profit now finds vendor flips: recipes whose materials cost less than a vendor pays for what you make. When a vendor pays more than the auction house brings after the cut, or nobody sells it there, the row sells to the vendor. Its price shows in green with "vendor", and the tooltip compares both.
- Materials a vendor sells (spices, flour, thread) now count at the vendor price when that is cheaper, so cooking and other recipes with vendor goods get a real cost. The shopping list leaves them for the vendor.

## v0.48.0 (2026-12-17)

- How fast does it sell? Item tooltips and Quick sell show a short line like "Sells ~40/day · 70% of posts sell" for your auction house, from the auctions EverlookDB players posted there in the last 30 days. It needs the Price Feed and the EverlookDB App, and shows once enough players have sold the item.
- New: a market value for every item, the price it usually sells for. It comes from your price updates over the last two weeks, with recent days counting more, and a 1c listing or one odd day hardly moves it. Tooltips show it under the 30-day low. Deals, price alerts, Quick sell's "far under the usual" check, shopping list estimates and Shard flips go by it.
- New: a short tour the first time you open the auction house. Three steps point at Quick sell, your prices and Deals; Skip tour or Esc closes it, and it shows once. Want it again? General settings or /eah tour.
- Deals, Shard flips and Below vendor are now one Deals page, with filters along the top: All, Under usual price, Below vendor, Disenchant flips and Watch list. Everything they did is still there: Search now, Buy all profitable, Sell mats, Look again, and the full below-vendor list with Start buying.
- The Deals view at the auction house has the same filters.
- /eah flips and /eah deals open the Deals page on the right filter, and the new /eah vendor opens it on Below vendor.
- The flips' filters (smallest profit, which gear, Enchanting skill, unsure ones) are on the Deal settings page too, with a Back to Deals button.
- Posting, cancelling and buying now always tell you how it went. If the auction house stops answering, the addon says so and suggests Blizzard's own tabs until it's fixed.
- After a game update, the addon checks at your first auction house visit that everything it needs is still there, and tells you if something is missing.
- /eah status lists recent problems, and /eah problems gives you them in one line to copy into a bug report.

## v0.47.1 (2026-12-16)

- Quick sell posts again. Since the last update, Post could say "No word from the auction house" and nothing went up.
- Quick sell's bag list shows the price from live auctions once you've looked at an item (or Sell all has), and keeps it for 30 minutes. The list order follows it too.

## v0.47.0 (2026-12-13)

- Gold check: /eah status tells you whether your gold at each auction house and mailbox visit matches the income log.
- Price updates wait up to 10 minutes for a busy server, and a list that arrives late is still used instead of thrown away.
- A price update that can't read a big part of the auctions keeps your old prices and says so, instead of saving a half-empty update.
- Closing the auction house before the server answers keeps the 15-minute wait, so the next update isn't sent just to be ignored.
- A price of 0 copper is never saved or shown as a price anymore.
- The 30-day median and the Rising/Falling hint now follow each day's typical price, so one very cheap listing doesn't drag them down. The 30-day low is still the lowest.
- If part of your saved data is damaged, only that part is reset and everything else loads as usual. /eah status says when the addon caught and got past a problem.
- Your saved data stays smaller when you have prices for several auction houses.
- With the new EverlookDB Inventory addon installed, the "where you have it" tooltip line comes from it (still only while you hold Shift), and shopping lists, Sell all and the Characters page count your characters on your other WoW account too, marked "other account". Without it, everything works as before.
- Income log: two sale mails that look exactly alike are now both counted, and taking a mail twice still counts it once.
- Sales are tied to the right auction, also when you list the same item at different prices. No more made-up extra auctions.
- Cloth, herbs and other stacks that sell in parts stay listed until the last part sells, and only the deposit of what comes back counts as lost.
- Sales count on the day they sold, not the day you took the money.
- A sale taken from the mail before its details loaded no longer counts its deposit as income.
- A refunded bid no longer marks your own auction of that item as cancelled.
- AH purchases: a mail with many stacks counts all of them, and a purchase from several sellers is logged once.
- Vendor and training money that arrives just after you close the window is counted. Flights, postage and gold you get in a trade are logged too.
- Posting several auctions quickly records each one with the right item and price.
- Old entries that make room for new ones stay in the totals, so "All" stays right.
- A damaged entry in the saved income log no longer breaks the log.
- Buying: if the price goes up between asking and buying, or above your list's max, nothing is bought; the addon looks at the auctions again instead.
- Buying: a warning when the amount you want reaches into much dearer auctions.
- Posting, cancelling and bidding happen one at a time, and never while a search is out, so a slow server can't make you post twice.
- Quick sell: Post first checks the live price if it's over a minute old, asks once before posting far under the market or under the vendor price, and stays off when you can't pay the deposit.
- Cancel undercut leaves auctions with a bid alone, shows the cancel fee, and no longer cancels because of one or two cheap bait listings.
- Your alts' auctions on the same account count as yours.
- Searches are steadier: a dropped search is sent again at once, a stuck auction house is shown in the status line, and long browses read past 8 pages.
- Deals no longer shows an item as cheap when most of its listings are at that price.
- Imported shopping lists read the amount and max price correctly.

## v0.46.5 (2026-12-13)

- The "Hurray! Sold" card no longer claims you sold your whole post (like 23x) when a buyer takes part of a stack. For items that stack it shows the price each.

## v0.46.4 (2026-12-13)

- Tooltips: the Sell and Buy lines show the vendor's price per item, "(vendor pays 10s each)", so it's clear next to the game's Sell Price, which is for the whole stack.

## v0.46.3 (2026-12-13)

- Tooltips: the Sell line no longer repeats the vendor price when the game already shows its Sell Price; elsewhere it reads "(vendor pays 5s)".

## v0.46.2 (2026-12-13)

- Tooltips: where you and your alts have an item now shows only while you hold Shift.

## v0.46.1 (2026-12-13)

- Tooltips: price advice is now one Sell line and one Buy line. Sell shows the best place and what you get there (the other place beside it); Buy shows the cheapest place, at your vendor price. Gone: separate "Most profit", "Sell to vendor", "Buy from vendor" and "Buying? Get it from a vendor" lines.

## v0.46.0 (2026-12-13)

- Vendor prices are now what you pay: every vendor window you open teaches the addon your prices there, reputation and other discounts included. Item tooltips and shopping lists use them, and items you haven't seen yet get your usual discount.
- Shopping lists: a row says "vendor" and the price when a vendor sells it cheaper than the auction house.

## v0.45.5 (2026-12-13)
- Advanced search: shadowdmg and the other schools now find items like the "of Shadow Wrath" bracers. They read the game's own item stats (Shadow Damage, Spell Power, Spell Damage), so they no longer come up empty.

## v0.45.4 (2026-12-13)
- Advanced search: spell damage by school. shadowdmg, firedmg, frostdmg, arcanedmg, naturedmg and holydmg count that school's own bonus plus spell damage for every school, read from the tooltip: `slot is wrist sort by shadowdmg desc`. Shadow damage and healing bracers are new examples in the Guide.

## v0.45.3 (2026-12-12)
- Tooltips: the line for items a vendor sells for less than the AH now reads "Buying? Get it from a vendor · AH is 4x the price". It used to say "Don't buy it on the AH", which looked like it contradicted "Most profit: Auction" (that one is about selling yours).

## v0.45.2 (2026-12-12)
- A price update now says what it's doing. Step 1 of 2: the server is gathering every auction for you, which takes up to a minute, with the time so far and a sliding "gathering" bar. Step 2 of 2: reading them in, with the count and a filling bar.

## v0.45.1 (2026-12-12)
- While a price update waits for the server's first answer, its bar now shows a block sliding back and forth instead of a still "waiting", so you can see it's working. Once auctions start coming in, it fills up as before.

## v0.45.0 (2026-12-12)
- Advanced search's Guide button now starts with how a search is built, then about 25 examples in groups: healers and casters, weapons and damage, words on the tooltip, odd ways to sort, and money. Click one to run it; it stays in the box so you can change it. The full word list is below the examples.
- New search words for weapons: `maxdmg` (the top end of its damage), `mindmg` and `speed`. For example `slot is twohand sort by maxdmg desc`, or `type has dagger and speed le 1.6`.
- When a search names a stat or weapon value, the list shows it in place of Req lvl, so `sort by healing desc` shows each item's healing.

## v0.44.0 (2026-12-12)
- New: Raid kit, a shopping list for a raid night. Open it from the main window (`/eah raid`, or Auctions in /edb). Pick Onyxia's Lair, Hyjal Summit or the Barrow Deeps. Your class and spec are already filled in, along with 2 hours, 10 boss pulls and 2 deaths, and you can change any of them.
- It picks the best flask, elixirs, food, scrolls, weapon stone or oil and potions for your spec. It counts how many you need for the night, with one more elixir, food and scroll for each death, and shows the price of each from your last scan and the total.
- Protection potions: Fire is already picked for Onyxia. You can choose Nature, Frost, Shadow or Arcane for the other raids. You get one per pull, and the rest of each pull's potion cooldown goes to your mana, rage, Stoneshield or healing potions.
- Anything with fewer than 5 auctions is skipped, and the next best takes its place. "If the gold is there" lists optional extras, like Stamina rum.
- Tick what you already have. Click a row to search for it (Back brings you to the kit), and Copy shopping list gives you a list to paste into Shopping lists.

## v0.43.6 (2026-12-12)
- The Consumables planner's picks are fresh: they count Stamina at 15 health a point, as the game does since the December 1 hotfix, and use the newest stat weights. While levelling it now suggests Stamina food and drinks like Rumsey Rum Dark more often, plus healing potions and newer foods such as Bear Bruscitti, Clam Linguine and Plain Ol' Paletusk.

## v0.43.5 (2026-12-08)
- Gear upgrades while levelling now weigh Stamina, armor and dodge for the harder-hitting outdoor mobs and your bigger health from Stamina. It counts the pulls that go wrong too, like an extra mob joining when you're already hurt, so gear that keeps you alive ranks higher.

## v0.43.4 (2026-12-08)
- Windows no longer jump when you drag them. Search, the AH log, Crafting profit and Gear upgrades follow your mouse and stay where you put them, also when their list gets longer or shorter afterwards.

## v0.43.3 (2026-12-08)
- In /edb, Search is now the first tab of Auctions and the page it opens on: every price from the last scan, with filters and your saved searches, wherever you are.

## v0.43.2 (2026-12-08)
- Gear upgrades: an item you bought is no longer recommended again while it waits in your mailbox or bags, not even a second copy for your other ring or trinket slot.

## v0.43.1 (2026-12-08)
- Gear upgrades for Feral druids now count a weapon's DPS. In Cat and Bear Form your attacks hit with your weapon's damage, so a staff or mace that hits harder is a real upgrade for cat and bear (for a bear it shows as more threat at 60).
- Weapons that give an extra attack are valued with your form's own swing speed in Cat and Bear Form.

## v0.43.0 (2026-12-08)
- Shopping lists: pressing New no longer leaves you stuck with a list you didn't want. Esc in the name box takes the new list away and brings back the one you had open; Enter keeps it. The hint is right above the box.
- Shopping lists: a search you removed, or Reset bought, can be put back with Undo (bottom right). While you change a search, the tab says "Enter: save, Esc: cancel".
- Esc in a number or filter box drops what you typed and puts back what was there (quantity, max price, level, hours, Crafting profit's filters and crafts). Enter keeps it.
- Deals: a deal you took off with a right-click can be put back with Undo.
- Moving the loot cards: Esc puts them back where they were; right-click keeps the new spot.
- A dropdown list in Consumables or Crafting profit closes on Esc, instead of the whole auction house closing behind it.
- The Prices window: Esc closes the Guide first, then the window.
- Removing a watched item (Price alerts) asks for a second click.
- Gear upgrades: gear you bought counts as yours for its slot while it waits in your mailbox or bags. The slot shows it with a tick ("Bought", in mail or in bags) instead of recommending it again, and only recommends something when an auction is better than what you bought. Once you put it on, or it has left your bags, the slot works as before.
- Gear upgrades: the price on a slot card no longer covers the slot's name. The price now sits on the second line beside the item's name.
- Gear upgrades: the picked spec and the picked Best value / Biggest button have a soft gold tint with gold text, in place of an outline that looked cut off at the top. "Other..." is a plain button, marked only while a build or weights from its list are shown; its lists close on Esc.
- AH log: a purchase was logged again each time its mail was taken in steps (so the Bought list and the spending totals showed it twice or more). It is now logged once, and the extra copies already saved are taken out.
- AH log: Clear marks asks for a second click; Esc closes an open list first and clears the search.

## v0.42.1 (2026-12-08)
- Home, and the Auctions page in the EverlookDB window (/edb), have a picture at the top: a lantern-lit market stall at dusk.

## v0.42.0 (2026-12-08)
- Crafting profit names the EverlookDB Crafting plan your recipes go to, when you have more than one.

## v0.41.0 (2026-12-08)
- Every window has the same slim title bar: drag it, or any empty space, to move the window; the gear and close sit on the right. The main window's pages start a little higher, with no wasted room at the top.

## v0.40.0 (2026-12-08)
- Has its own page in the EverlookDB window (/edb): how fresh your prices are, and Gold and income, Looted today, Gear upgrades, Crafting profit, Deals and Shopping lists in one click, with Search prices right there.

## v0.39.1 (2026-12-08)
- Every button that fills a shopping list now says "Add to shopping list", and the reply names the list.
- Clearer names: the Home card "Loot" is now "Looted today", the "Where is it?" page is now "Characters", and the settings pages "Deal settings", "Disenchant settings" and "Crafting cost and profit" no longer share a name with a main page.

## v0.39.0 (2026-12-08)
- Quests: a new tab at the auction house lists what the quests in your log ask you to bring that the auction house sells, like Lean Wolf Flank for Seasoned Wolf Kabobs or a Bronze Tube. Each row shows what you have in your bags and bank, what the quest needs, the price and what the rest costs. The tab says how many are missing ("Quests (2)") as soon as the auction house opens. Buy on a row, or Buy all missing, goes through them one at a time; nothing is bought without your click. `/eah quests` opens it; turn the tab off in the settings (General).

## v0.38.6 (2026-12-08)
- The crafting cost box beside the profession window is off. Want it back? Switch on "Crafting cost beside the profession window" in the settings (General). An item's crafting cost still shows in its tooltip.

## v0.38.5 (2026-12-07)
- The auction house window is wider, so long item names fit in its lists. Set the width you like in the settings (General, "Auction house window width") or with `/eah ahwidth 1100`; 800 is the game's own width.

## v0.38.4 (2026-12-07)
- Upgrades for Feral (bear) no longer count a weapon's damage: in Cat and Bear Form only a weapon's stats matter, so a staff or mace with higher damage no longer looks like a bear upgrade.

## v0.38.3 (2026-12-06)
- Most profit on the tooltip now says Disenchant whenever disenchanting pays more than selling (for an enchanter with enough skill for the item), even by a little.

## v0.38.2 (2026-12-06)
- /eah consumables works again (it said "unknown command"). Open the auction house first; /eah cons works too.

## v0.38.1 (2026-12-06)
- Most profit on the tooltip now weighs disenchanting too, if you're an enchanter with enough skill for the item: "Most profit: Disenchant" (consider disenchanting) when the materials sell for at least 10% and 50 copper more than the best sale, after the auction house's cut. When a disenchant pays only a little more, the note says by how much.
- Items bound to you no longer show "Most profit: Auction": they can only go to a vendor (or be disenchanted).

## v0.38.0 (2026-12-05)
- Shard flips: a new page that finds gear worth more disenchanted than its price. Each one shows what it disenchants into, what the shards, dust and essences sell for after the auction house's cut, your profit and how sure that is. Filter by smallest profit, quality and what your Enchanting skill can disenchant. Search now checks the auction house live; Buy all profitable goes through them one by one (nothing is bought without your click), and Sell mats takes you to Sell all for the materials. `/eah flips` opens it.

## v0.37.0 (2026-12-05)
- Consumables: on the Shopping tab, the Consumables button lists the flasks, elixirs, food, scrolls, weapon stones and potions for you or one of your alts, all of which work together. Pick a character (or any class, spec and level), then Value, Normal or Sweat, and how many hours it should last. Each item shows its price; change any amount. Buy all goes through them one by one, and nothing is bought without your click. `/eah consumables` opens it at the auction house.

## v0.36.25 (2026-12-05)
- Gear upgrades before you've picked a spec: the tooltip now follows the gear you wear. A druid in agility gear sees what an item does for Feral, not for Balance and Restoration (and a caster the other way round). Pick your spec any time with /eah up spec.

## v0.36.24 (2026-12-04)
- "Compare with what I wear: only while holding Shift" now works everywhere: bags, loot and other addons' windows show the item you hover on its own, and Shift shows what you wear beside it. Turn the setting off and the game's own "always compare items" choice is back.

## v0.36.23 (2026-12-03)
- Upgrades checks its picks on the auction house: while it's open, each slot's best upgrade is looked up live. One that sold since the scan (or now costs more than your max price) gives way to the next best, which is checked too, until every slot shows something you can buy now, at today's price. The status line says how far the check is and how many were replaced; sold ones show greyed out in the list.
- Best value or Biggest: two buttons in place of Rich mode. Best value picks the most upgrade for your gold, Biggest the biggest upgrade; MAX PRICE caps what one slot may cost either way.

## v0.36.22 (2026-12-03)
- Upgrades: a new Bought card (under Ranged) lists the gear you bought at the auction house, newest first, with what you paid and when.
- Right-click an upgrade to buy it: Advanced search shows a Back to upgrades button, and once you've bought it you're taken back to Upgrades, on the Bought list.
- Upgrades keeps reading items the game is still loading for as long as more of them load, instead of giving up after three tries. Items like Gloves of the Fang no longer go missing from the list.

## v0.36.21 (2026-12-03)
- Upgrades: a Refresh button next to Make shopping list reads the upgrades again right away.

## v0.36.20 (2026-12-03)
- Buying an item: hover its icon at the top of the auctions for its tooltip.

## v0.36.19 (2026-12-03)
- Shopping lists: random-stat items ("Bandit Cloak of the Bear", what Upgrades' Make shopping list puts in) get a Buy button like any material, and Buy this list buys them one by one. Lists made earlier work too. It only ever buys the exact version on the list, never another one in its place.

## v0.36.18 (2026-12-03)
- Where is it? and enchants: with Syndicator (Baganator's bag data) installed, every character's enchanted gear is found at once, also in the mail and on the auction house, without logging in on each one.

## v0.36.17 (2026-12-03)
- Where is it? finds your enchanted gear: `enchant has "fiery blaze"` lists every item with that enchant on any of your characters (any realm), and says who has it where ("Fiery Blaze on Mara (worn)"). Each character is remembered the next time you log in on it; open the bank once for what's in it. `has` on enchants now also matches part of the name in the auction search.

## v0.36.16 (2026-12-03)
- New page "Level a profession" in the main window: a button for every profession, yours (with your skill) and the ones you don't have. A click opens EverlookDB Crafting's Skill-up planner on it, next to the window: set from and to, press Calculate. Needs EverlookDB Crafting 0.11.8.

## v0.36.15 (2026-12-03)
- Tooltips: "Craft and sell" under the Craft line: what buying the materials, crafting one and selling it on the AH makes, after the AH cut. Green when it pays, red (with a minus) when it loses.

## v0.36.14 (2026-12-03)
- Selling grey items at a vendor (/eah up junk, or on its own when turned on) now keeps enchanted grey items.

## v0.36.13 (2026-12-03)
- Advanced search: find what to disenchant. New columns: `deinto` (or `de`: every material it disenchants into), `demain` (the most likely one), `dechance` (its chance) and `permat` (what one of that material costs you: the price divided by how many a disenchant gives on average). Example: `demain is "Greater Eternal Essence" and dechance ge 60 sort by permat`. Results then show a "DE %" column.

## v0.36.12 (2026-12-01)
- Price updates ask first: when your prices are 30 minutes old or more, the bar at the bottom of the auction house asks "Update them now?" with Yes, update / Not now, instead of scanning by itself. "Not now" keeps it quiet for 30 minutes. Options: Ask first (new default), Update by themselves, or Never; also /eah auto ask, on or off.

## v0.36.11 (2026-12-01)
- Tooltips: for items vendors sell, a clear "Don't buy it on the AH" warning when auctions ask more than the vendor price (for example "29x the vendor price"), and "AH is cheaper" when they ask less. The confusing "AH pays more" note is gone.

## v0.36.10 (2026-11-28)
- The window is about 20% shorter: the list of pages on the left scrolls when it doesn't fit, instead of making the window taller. The window opens at its new size once; drag its corner to resize it as before.

## v0.36.9 (2026-11-28)
- Search: items new characters start with now say so. `source is starter` (or `source has "starting gear"`) finds them, as on everlookdb.com.

## v0.36.8 (2026-11-27)
- Disenchanting: more of your disenchants get logged. The addon now also tells the item by the one under your cursor, by the lock the game puts on it, or by what left your bags once you took the materials. `/dv status` says which way it was told, or what the cast was on when it couldn't tell.

## v0.36.7 (2026-11-27)
- Your other characters' bags, gear and gold are no longer lost when you log out or switch characters. The game empties them as you leave, and the addon saved that. Now it keeps what it saw while you played. Log in once on each alt to fill in what was lost; the Gold page drops the wrong 0-gold days it saved for them.
- Gear upgrades: "Adjust weights to my talents" now really reads your talents on WoW Forever. Before, it never saw any. If your talents can't be read, or an alt's talents aren't saved yet, the stat weights say so.

## v0.36.6 (2026-11-27)
- Disenchanting: your disenchants are now logged. The addon didn't always notice which item you were disenchanting, so nothing got logged and your own results never showed on tooltips. `/dv status` now also says how many disenchants it has seen.

## v0.36.5 (2026-11-27)
- Buy this list: fixed an error (shown by BugSack) when the auction house was busy as you pressed Get the price. The game only lets the price be asked with a click, so once the auction house is ready the panel says so and the next click asks.

## v0.36.4 (2026-11-27)
- Quick sell: opened while prices were updating, Your bags could list only a few items, because the auction house turns most items away during an update. It now reads your bags again as soon as the update ends.

## v0.36.3 (2026-11-27)
- Fixed: since 0.36.1 a tooltip line could grow a little on every hover until it filled the screen. Every line now keeps its normal size, and "Most profit" stays just a little bigger.

## v0.36.2 (2026-11-26)
- Price Feed: when its prices are already hours old as you log in, the addon now says so, and why: the EverlookDB App isn't running, or everlookdb.com has no newer scan of that auction house yet. You see it in one chat line (at most twice a day), on the auction house's bar, in /eah status and in the item tooltip.

## v0.36.1 (2026-11-26)
- Tooltips: the "Most profit" line now stands out. The whole line is green for Auction and gold for Vendor, and a little bigger.

## v0.36.0 (2026-11-26)
- AH log: new Results tab (/eah results). It shows how your auctions did, item by item, over 7 or 30 days: how many sold and expired, how fast they sold, and what they made after the cut and lost deposits. Each item gets a plain tip, like "Keeps expiring: 6 of 8 expired. Try a lower price or a longer duration." Click a column to sort.
- Quick sell: the picked item shows how it sold for you lately, like "Sold 5 of 8 here, within 4 h".
- Price alerts: watch an item with /eah watch <item> (a name or a shift-clicked link), or Ctrl+right-click it in Quick sell. When a price update or a quick search finds it clearly under its usual price, you get one chat line and it's marked "watched" in Deals. You get one alert per price level, so no spam. Materials your crafting queue still needs can count too. Settings, Price alerts lists your watched items, each with a Remove button.
- Tooltips: one quiet line when something stands out, like "Rising: up 40% this week", "Falling: down 30% this week" or "Many listed: 400, about 4x the usual". It only shows with enough days of prices. You can turn it off in the tooltip settings.

## v0.35.8 (2026-11-26)
- Auction lengths now show what they really are on WoW Forever: 2, 8 and 24 hours. Quick sell, Sell all and the settings said 12, 24 and 48 hours, so "12h" posted for only 2 hours. The default is now 8 hours, and items you had set to "12h" now post for 8 hours.

## v0.35.7 (2026-11-26)
- Opening and closing the auction house no longer freezes the game for a few seconds. The Deals list and price updates now do their work a little at a time in the background, and searches after a price update are quicker.

## v0.35.6 (2026-11-26)
- Blizzard's Sell tab: an item you put in starts at your undercut under the cheapest auction instead of the same price. When the cheapest auction is only yours, it matches it. Clicking a row that has your auction and someone else's at that price now undercuts too.

## v0.35.5 (2026-11-26)
- Crafting profit: the "Saved as ... in the Shopping tab" note shows after you press Make shopping list, then fades away after a few seconds.

## v0.35.4 (2026-11-26)
- Sell tab: Create Auction no longer stays greyed out after a price update finishes. You don't have to put the item back in the slot any more.

## v0.35.3 (2026-11-26)
- Tooltips: "Item level" in green on weapons and armor, just above the gear upgrade line. Turn it off in the tooltip settings.

## v0.35.2 (2026-11-26)
- Tooltips: "Sell to vendor" and "Buy from vendor" at the top in large print. Buy from vendor shows what a vendor sells the item for (about 2,500 items, recipes too), with "AH pays more" when reselling it on the auction house pays clearly more.

## v0.35.1 (2026-11-26)
- Crafting profit, Check prices: warns when something sells far above its usual 30-day price, so a short-lived high price doesn't pass for a sure profit.

## v0.35.0 (2026-11-26)
- Tooltips: the vendor price is now the first line of our tooltip block, in large print, on every item (also where the game shows its own sell price), so you can't miss it.
- Crafting profit: materials you bought in the last 3 days count at what you paid. Those costs show in blue with a "paid" tag, and the tooltip shows what you paid next to today's price. Profit, margin and the queue line follow.
- Crafting profit: new Check prices button next to Make shopping list (auction house open). It looks at what's listed right now for your queued recipes and gives each one a verdict: good, thin, or not worth it. Recipes that aren't worth it come out of the queue, with Undo. It also shows what the materials for the whole queue really cost at today's listings, and warns when you'd make far more than is listed.
- Crafting profit: the page now says plainly that its profits are estimates from the last scan, and reminds you to check prices before you buy.

## v0.34.7 (2026-11-26)
- Windows: whichever window you click comes to the front. Click the auction house (or bags, spellbook...) and it shows over this window; click this window to bring it back.

## v0.34.6 (2026-11-26)
- Buying a shopping list: no more "blocked action" error when the price is fetched. When the game wants a click for it, the button says "Get the price" right away instead of waiting.

## v0.34.5 (2026-11-26)
- Gear upgrades: a long spec name like "Protection (levelling)" no longer pushes the "Other..." button over the max price box; the other spec buttons move into "Other..." when there is no room.

## v0.34.4 (2026-11-26)
- Auction house bar: the Price Feed line no longer gets cut off when the "deals" button is showing; it uses a shorter wording when space is tight.
- Settings search: the sidebar lights the page of the top result while you search.

## v0.34.3 (2026-11-26)
- A much smaller download: 0.34.2 accidentally included pictures meant for the addon's web page.

## v0.34.2 (2026-11-26)
- Shopping lists show what they should cost: "about 6g 76s at usual prices" for what you still need, on the Shopping tab and on the Shopping lists page, and per item on its Buy button.
- Buying a list: it starts with what the whole list should cost and what this item should cost, and once it has looked at the auctions it says how the price compares, like "26% over the usual price".
- Settings: the Sell rules line "When the price is under the floor" and the Deal searches example are shorter, so neither is cut off.

## v0.34.1 (2026-11-26)
- Shopping lists: each item with an amount now has its own Buy button. It goes straight to that item, shows the cheapest way to get what you still need and its price, and one more click buys it. Searches without an amount keep Run.
- Buying from a shopping list: a row's Buy looks at the auctions straight away (no extra Yes). Getting the price no longer stalls: it waits until the auction house is ready instead of asking too early, and clicking again while it waits doesn't start over. The summary at the end shows coins again instead of garbled text.
- Shopping lists page: Import is now the page's gold button, and items a guide marks "(vendor)" are named plainly in the note ("12 Coarse Thread"), without the guide's check box.
- Deals at the auction house: the note under the list is shorter, so it is no longer cut off.
- Home: the Gold and income card's week line rounds to whole gold ("income 12g, costs 5g, net +7g"), so it fits the card.

## v0.34.0 (2026-11-25)
- New: a Shopping lists page in the main window (/eah import or /eah shop, anywhere). Paste a list, like a leveling guide's shopping list, save it, and see or delete your lists without going to the auction house. Buying a list still happens at the auction house.

## v0.33.3 (2026-11-25)
- Shopping lists: paste a leveling guide's shopping list straight from the web page into Import. Check boxes and the table's heading are skipped, and items marked "(vendor)" are left out with a note to buy them at a vendor.

## v0.33.2 (2026-11-25)
- Deals: stacks of goods now read "15s each, +36g for 397", so the price and the profit no longer look mismatched. The list is in order of the profit it shows, biggest first.

## v0.33.1 (2026-11-25)
- Hundreds more items now say where they come from, for searches like `source is quest` and in tooltips: quest rewards WoW Forever added, items you make by using another one, and more crate contents and fishing catches. Season of Discovery recipes that are not in WoW Forever no longer show up in Crafting profit.
- New source word: `source is class`, for things a class ability makes (like Conjured Bread).

## v0.33.0 (2026-11-25)
- New: the Gold page (`/eah gold`). A line chart of your gold on all your characters on this realm and faction, day by day, over 7 days, 30 days or everything. Show the total or each character in its class colour, and hover a day to see what each one had. Each character adds one point a day when it logs in, logs out or its gold changes.
- This week and last week, side by side: what came in (AH sales, vendor sales, looted coins, quest gold, mail from other players) and what went out (AH purchases, the auction house's cut, lost deposits, repairs, vendor buys, training), and the net. Gold you move between your own characters isn't counted.
- Your best sellers by profit and by how many sold, with the average price, what you paid when you bought them and how many expired. Also your biggest buys, your flips (items you both buy and sell: average buy against average sell after the cut) and how much gold sits in your auctions right now.
- Export any of these as CSV to paste into a spreadsheet.
- Repairs, vendor buys and training are now counted in the AH log's Income too, from this version on.
- Home's income card is now "Gold and income": your gold on all characters and this week's net, and a click opens the Gold page.

## v0.32.1 (2026-11-25)
- Over 100 more items now say where they come from, for searches like `source is drop` and in tooltips: mostly recipes and other drops that only one or two players have seen so far.

## v0.32.0 (2026-11-25)
- Crafting profit and EverlookDB Crafting now share one crafting queue. With EverlookDB Crafting installed, click a recipe to queue 5 (or type how many in its box), and it shows up in Crafting's queue, where Craft next in your profession window crafts it.
- Make shopping list and Buy materials at the auction house buy what the whole queue still needs, after what you have on all your characters and in the mail. Vendor goods stay off the list.
- Without EverlookDB Crafting, planned crafts work as before.

## v0.31.0 (2026-11-25)
- New: Deals. After every price update, and when the Price Feed comes in, the addon looks for bargains: auctions under 60% of the usual price, below what a vendor pays, below what disenchanting is worth, under a shopping list's max, and whatever your own Deal searches find (like `price lt 50% of median30 and quality ge rare`, the same words as Advanced search).
- The price bar at the auction house and Home quietly say how many there are, like "4 deals". No popups, and no sound unless you turn it on.
- The Deals page (and at the auction house the Deals view, a click on "4 deals") lists them best profit first, with why ("38% of usual", "vendor pays 1g more", "disenchants for 2g") and how sure each one is: a usual price from many steady days and several auctions is sure, one from a few days or a jumpy price is not, and unsure ones stay hidden unless you want them.
- Look again: one click looks up one deal live. Still there at that price? It's picked, then Buy and Confirm as always. Gone? It drops off the list. It never searches or buys by itself, and the list says how old its prices are.
- Settings, Deals: how cheap counts (60%), the smallest profit (10s), which kinds, unsure deals, a sound, and your Deal searches. `/eah deals` opens them.

## v0.30.0 (2026-11-25)
- New: Sell all. The Sell all button on Quick sell lines up everything in your bags and posts it one click at a time. One button says what comes next, like "Post 20 Linen Cloth · 12s each (3 of 14)": each click posts one at the price its rule picks and moves on. Each item says why it gets its price (just under the cheapest, your normal price, or kept at your lowest price), Skip leaves one out for this visit, and a line says what your alts have that you could mail over and sell.
- Cancel undercut in Sell all: your auctions someone undercut, most undercut first, "Cancel Silk Cloth · undercut by 5s (1 of 4)", one click per cancel. An auction stays up when posting it again would go under your lowest price.
- Sell rules (`/eah rules`): with no setup everything is posted just under the cheapest auction and never under what a vendor pays plus the deposit. Add your own rules for some items (a search like `name has cloth`) with their lowest price, the price when nobody else sells (formulas like `80% of median` work), the undercut, how many to keep in your bags, at most how many up at once, how many per post, the duration, and what to do when the price is too low: don't post, post at the lowest price, or leave it for a vendor.
- Nothing is ever posted or cancelled without your click. When the price check is over a minute old the button says Check price first.

## v0.29.0 (2026-11-25)
- Price formulas in Advanced search, the same as on EverlookDB.com: do sums with prices, like `price lt 60% of median`, `price lt devalue - 50s` (cheaper than disenchanting it is worth) or `sort by median - price desc` (the biggest bargain first). Use + - * / and ( ), min(...), max(...), first(...) (the first price that is known), money like 5g or 2g50s, and "80% of".
- New prices to search and sort by: `low30` and `median30` (the lowest and the middle daily price of the last 30 days), `craftcost` (what the materials of the cheapest recipe cost), `devalue` (what disenchanting it is worth), and from your own log `avgbuy` and `avgsell` (what you paid and got for one on average). `now` means `price`.
- My prices: save a formula under a name in Settings, Selling (or `/eah myprices myfloor = max(vendor * 1.5, 80% of low30)`), then search with it like any price: `price lt myfloor`, `sort by myfloor`.
- Shopping lists take a formula as the most to pay for one: type `80% of median` or `myfloor` in the max box, or paste "60 Light Leather max 80% of median". It is worked out for each item when buying starts; when it can't be worked out yet, nothing is bought.

## v0.28.0 (2026-11-24)
- Your items on every character: item tooltips show how many you have and where your alts keep theirs, like "You have 52  Mara 40 (bank) · Thorn 12 (mail)", with the total on the right. Hold Shift to see every character's bags, bank, mail, auctions and worn gear. It counts the characters on this realm and faction, the mailbox, mail you sent to an alt that hasn't been picked up yet, your auctions and your guild bank (once you open it). Turn it off under Settings, Tooltips.
- New "Where is it?" page: search everything your characters have, with the same words as Advanced search: an item's name, or `have gt 20 and name has cloth`, `char is Mara`, `place is bank`, `mail gt 0`. Each item shows who has it and where. `/eah where linen` answers in chat too. Advanced search knows the same words (`have gt 0 and price gt 1g`).
- Home has a "Your characters" card with your gold on all of them; the Where is it? page lists each character's gold and what waits in their mail.
- Buy this list and Crafting profit's shopping list now take off what waits in your mailbox and what your alts have in their bags, bank and mail.
- Each alt is counted once it logs in with this version; its bank, mailbox and guild bank once you open them.
## v0.27.0 (2026-11-24)
- Fresher Price Feed prices: the EverlookDB App brings new prices about every hour, but the game only reads them when you log in or /reload. When the prices you see are over 90 minutes old, a small line under the minimap offers "Prices: 2 h old · Reload (1 s)". It only comes at a quiet moment: resting in a city or inn, or right after a mailbox, a vendor, a flight or a loading screen. Never in a fight, a dungeon or a battleground, or while you type or cast; at most once an hour, and the x keeps it away for 2 hours. Click it to reload.
- The minimap button gets a small yellow dot while newer prices may be ready; Shift-click it to reload. At the auction house a Reload button sits next to Update prices, and item tooltips say "/reload for newer prices" while you hold Shift.
- Settings, General: "Offer to reload for newer prices" (on) and how old prices must be first (90 minutes). In chat: `/eah reloadhint off`, `/eah reloadafter 120`.

## v0.26.0 (2026-11-24)
- New Crafting tab at the auction house: your crafting profit list right where you buy and sell. Plan your crafts, then Buy materials walks you through buying everything they need. Right-click a recipe you've made to sell it in Quick sell. `/eah profit` opens it while you're at the auction house.
- Crafting profit has three views at the top: Recipes I know, Easy to get (recipes you can learn now from a trainer, a vendor or the auction house, close to your skill) and All recipes (every profession, to find the best margins anywhere). Each new recipe shows how to learn it and what that costs, the skill it needs against yours, and after how many crafts it pays for itself. Tick "Only recipes on the AH now" to see the ones you can buy today, and type a price in "Recipe under" (like 5g or 2g50s) to see only recipes that cost at most that to learn (remembered per character); right-click one at the auction house to find its recipe in Buy. Easy to get and All recipes need EverlookDB Crafting.

## v0.25.1 (2026-11-23)
- Gear upgrades for alts: gear the game is still loading at login no longer counts as an empty slot.

## v0.25.0 (2026-11-23)
- Gear upgrades for your alts: pick a character in the new dropdown at the top of the Gear upgrades page, click one of its specs, and see the best upgrades for it on your auction house, for its class, its level and the gear it wore when you last played it. Each character's spec is remembered, and the shopping list gets the alt's name. Log in once on each alt to add it; "Forget a character..." removes one.
- The spec buttons now show every spec of the class; "Other..." has the levelling builds and your own weights.

## v0.24.0 (2026-11-23)
- Disenchant preview: item tooltips list what the item disenchants into, like "Strange Dust 1-2 (75%)", each with its icon and what it's worth at your auction house, then the disenchant value. It's green when disenchanting pays more than selling the item, red when less. Works everywhere you see an item: bags, the auction house, chat links, shopping lists.
- The Disenchanting page (`/eah de`) lists the gear in your bags that can be disenchanted, with what each piece gives and whether that beats selling it. Click one to preview it, then one click on Disenchant disenchants it. Never in combat, never on its own.
- New rare gear of item level 5-20 now shows a rough disenchant estimate instead of "not measured yet".

## v0.23.0 (2026-11-23)
- Advanced search finds enchanted gear: `enchant is "Fiery Weapon"`, `enchant like "*crusader*"` or `has enchant`. Results show the enchant and its price, the tooltip lists every enchant seen with its cheapest price, and clicking a result picks the cheapest auction with that enchant. It works from your next full scan.

## v0.22.1 (2026-11-23)
- The auction house's own list: the item you hover opens next to the mouse and comes first; what you wear shows next to it while you hold Shift.

## v0.22.0 (2026-11-22)
- New: Buy this list. At the auction house, a small panel goes through a shopping list one item at a time: "Buy 60 Light Leather?", then the cheapest way to get them with the total, and one Buy button with the exact price on it. Then the next item, until you see what you bought, skipped and spent. It warns when a price is far above the usual one or fewer are listed than you want, takes off what you already have, and ticks off what you bought. Nothing is bought until you press Buy. `/eah buy [list]` starts it too.
- Import a list: paste what you want to buy, one item per line, in almost any form ("60 Light Leather", "Light Leather x60", "Light Leather, 60", item links, "2318 60"). Add "max 25s" to a line to pay at most that for one. Lines it can't read are shown and stay in the box to fix. `/eah import` opens it.
- Export now writes a list's amounts too, so a shared list imports with them.

## v0.21.1 (2026-11-22)
- Loot cards share their spot with EverlookDB Crafting's new skill-up cards: those sit right under the loot cards and never cover them.
- `/eah lootmove` shows the box to drag on the first try.

## v0.21.0 (2026-11-22)
- Crafting profit shows cost, sale price and profit as gold, silver and copper coins in lined-up columns. Click any heading to sort, and filter by name, skill, profit, margin, cost or only what you can make right now; your filters are remembered.
- Crafting profit can include your alts' recipes (needs EverlookDB Crafting): tick them under Alts and each recipe shows who can make it.

## v0.20.1 (2026-11-22)
- The auction house's status line no longer has an "Open in EverlookDB Auctions" button: you're already there.

## v0.20.0 (2026-11-22)
- Better disenchant values where players haven't measured an item yet: real disenchant counts from vanilla ("measured in vanilla"), Greater Magic Essence from uncommon weapons of item level 21-30, and shields and off-hands count as armor.

## v0.19.0 (2026-11-22)
- Merchant's Favor in the main window now shows every crate with its filters and "Send missing to Auctions", right on the page (needs the latest EverlookDB Crafting).
- DisenchantValue is now part of EverlookDB Auctions: every disenchant on all your characters is logged, tooltips show your own results (hold Shift for each material), and the new Disenchanting page lists them with a search. `/dv` still works, and your old log comes along.
- Disenchant values now use what players really got from their disenchants (from the Price Feed) when there are enough; the tooltip says "players' disenchants" or "estimate".

## v0.18.0 (2026-11-22)
- Income is now a ledger (`/eah income`): every auction you post is followed to sold, expired or cancelled, and only real gains count as income (auction sales after the cut, vendor sales, looted money, quest rewards). Gold from players and your alts, and outbid refunds, are listed apart; lost deposits, C.O.D. and AH purchases are costs.
- Fixed: returned deposits, outbid refunds and gold from your alts counted as income; "Auction canceled" mail wasn't recognised; items back from expired auctions showed as loot. Your old Income entries move into the ledger once.
- Works with EverlookDB Mail and other mail addons: mail opened any way is counted once.
- Shorter price tooltips, topped by "Most profit: Auction" or "Vendor", with a tidier look shared by every EverlookDB addon. New setting: solid tooltip background (on by default).
- One main window for everything (minimap button, `/eah`, a key binding, Everlook Bar), with a Home page of cards: income, loot, Merchant's Favor, gear upgrades and crafting profit. The AH log, Advanced search, Crafting profit and Gear upgrades are pages in it.
- New Merchant's Favor page: your Favor and, with EverlookDB Crafting, the cheapest Waylaid Crates per Favor.
- New minimap button: click for the main window, right-click for settings. Hide it with `/eah minimap`.
- Settings pages renamed so they don't clash with the main pages (Logging, Specs and weights, Crafting).
- Fixed: gear upgrades ignored school damage like "+16 Shadow damage", so a Shadow priest could be told a weaker off-hand was an upgrade.

## v0.17.0 (2026-11-21)
- Gear upgrades use our own simulated stat weights for every spec and level; estimates are marked.
- A small check at login notes whether the game still gives the addon what a price scan needs, so EverlookDB.com can spot quickly when a game update breaks scanning. Nothing about you or your characters is saved.

## v0.16.1 (2026-11-21)
- Fixed: after today's game update, scans were refused by EverlookDB.com because the realm was missing. Scans saved since then get their realm back at your next login.
- Gear upgrades: the auction house no longer opens on the Upgrades tab; it shows a calm "Updating prices…" while prices load, and only says "No upgrades within your filters" when your filters really hide some.
- Item tooltips in our lists open next to the mouse; what you wear only shows while you hold Shift (a setting on the General page).

## v0.16.0 (2026-11-21)
- Price Feed: other players' newest prices now come in their own small addon, "EverlookDB Auctions: Price Feed", filled by the EverlookDB App. The auction house bar and `/eah feed` say how it is.
- New: Gear upgrades. An Upgrades tab at the auction house shows the best upgrade for your spec in every slot, within your max price, and `/eah up` opens it anywhere.
- Pick your specs or levelling builds the first time you open the auction house; items are scored with stat weights for your spec, level and talents, and only clear gains count as upgrades.
- Upgrades show on gear tooltips, as a "+6.5%" badge on bag slots, and as a star on the best quest reward. Make your own weight profiles or import a Pawn scale.
- Optional: sell your grey items when you open a vendor.

## v0.15.0 (2026-11-21)
- Shared prices: with the EverlookDB App running, you get the newest prices other players uploaded, even out in the world. Prices from it say "other players' scan". Turn it off on the General page.
- For addon authors: API version 3 says whether a price is your own or shared.
- Fixed: posting on the Sell tab could bounce the item back into your bags.
- Loot log: mail, trades and merchant buys are no longer counted as loot, and other players' names are never saved.
- Prices window: drag it anywhere, and it opens with a search so it's never empty.
- Tooltips count the 15% cut at the neutral auction houses.

## v0.14.1 (2026-11-20)
- Tooltips: "More to vendor" or "More to auction" says where an item earns more, and by how much: the vendor's price against the last scan's lowest price after the auction house's 5% cut. Grey when that price is over a day old. Shift and Ctrl work on it like the other prices. A setting turns it off.

## v0.14.0 (2026-11-20)
- Tooltips: hold Ctrl over a stack in your bags for the price of that stack (14 flowers: 14 x the price). Shift is still a full stack, nothing held is one.
- New: Crafting profit (`/eah profit`, works anywhere): every recipe you know whose result sells on the auction house for more than its materials cost, after the cut, best profit first, with the skill it needs, the cost, what it sells for, the profit and the margin. A material counts at the cheaper of its AH price and crafting it yourself (bolts, bars). Filter by skill and a minimum profit, type how many crafts you plan, and Make shopping list saves what they need, materials broken down and minus what you have, in the Shopping tab. Nothing is guessed: a material without an AH price shows ≈ (the real profit is lower), recipes whose result has no price are counted under the list, and old prices are grey. Settings on the new Crafting profit page in /eah.
- For addon authors: EverlookDBAuctionsAPI version 2 adds `addShoppingList(name, { { itemID, count }, ... })`, so other addons can make shopping lists.
- Prices anywhere: /eah prices opens Advanced search in a window of its own when you're away from the auction house. It searches everything in your faction's last full scan (by name or with the site's query language, e.g. `type has wand and reqlevel le 29 sort by price`). Live prices and buying still need the auction house.
- AH log: drag its bottom right corner to resize, down to 340 wide. Narrow shows only the essentials (time, item, how many, total), wide gives names and sources more room, taller shows more rows (3 to 40). A little more room after the date.
- Loot cards: everything you loot shows as a card at the top of the screen for 5 seconds: icon, name in its quality colour, how many, and roughly what it's worth (last AH scan, else a vendor). Money too. Looting more of the same adds to its card. Settings: on/off, money on/off, lowest quality (Logging section). /eah loottest shows a few. They sit on the right, under your buffs; /eah lootmove (or Move cards in settings) to drag them anywhere.
- Loot log: a new Looted tab (/eah loot) lists everything you picked up on this character, newest first, with date and time, where, how many and what it's worth today. The last 5000 loots are kept. Each item and coin says where it came from: the mob, the node you gathered (with Mining, Herb Gathering, Skinning or Fishing) or the container you opened; search finds those too. The Looted tab is just when, item (with how many), where it came from and its total; the zone only shows ("in Desolace", grey) when the source isn't known.
- Everlook Bar (or any data-broker bar): a new Loot plugin shows what you looted today. Click opens the loot log, Shift-click Income, right-click your purchases.
- AH log, new For sale tab (/eah forsale): your auctions as the auction house showed them on your last visit, soonest to end first, with time left, price and what crafting one costs now. A sale takes its auction off the list.
- AH log, Income: sales the game told you about while you played show at the top as "in your mail", with roughly what they bring, until you take the money from the mailbox. Sales while you were logged off only show once you open the mail.

## v0.13.1 (2026-11-20)
- AH log: item names have the room they need. In Bought there is no empty craft column any more, and the window is a little wider.

## v0.13.0 (2026-11-20)
- New: AH purchases (`/eah bought`, or Your buys in the crafting box beside the profession window). It's a log of everything you buy at the auction house, through our Buy panel, Blizzard's window or another addon, and it opens anywhere. Click the purchases you crafted with to mark them, pick a recipe, and it shows the cost per craft at what you actually paid (the average of the marked purchases of each material), how many crafts they cover, and the profit at today's price. Materials you haven't marked use the lowest AH price, in grey. Buyouts are logged once the auction house confirms them; bids aren't logged.
- New: Income in the same window (`/eah income`): money you take from the mail. That covers every auction you sold (the item, how many, what you got after the cut, and what the buyer paid) and any other gold, plus what you earned, spent and netted in the last 7 days. A sold item you can craft shows what one costs to craft again at the latest AH prices, green when you sold above it. Open your profession window once so the addon learns your recipes.
- New: shift-click a recipe in the profession window, or an item you can craft, while AH log is open: it shows that recipe's cost per craft.
- New tooltip line (Tooltips page, on by default): Craft cost, what crafting one costs at the latest AH prices, for items you can craft.
- New: Hurray! When one of your auctions sells, a card with fireworks at the top of the screen shows the item's icon, what sold and roughly for how much (the price you last posted it at with Quick sell). Turn it off on the General page or with `/eah cheer off`.
- The auction house has the EverlookDB look of the settings window: the same slate colours, rounded corners on the window, panels, buttons, boxes and tabs, a thin gold line along the window's top, and the softer gold on Buy, Post and Search.
- Quick sell, Shopping and Advanced search no longer have a coloured frame and tint: each shows its colour as a thin line along its top, in its tab and in its title, so the screens look like one family.
- Hurray! now also works where the game tells you about a sale through the auction house's own notice instead of a plain chat message (you saw "A buyer has been found..." in chat but no card).
- Searching and sorting while prices update: a search, a click on a column to sort, or More results pauses the price update for a few seconds, so Blizzard's answer isn't stuck behind it. Blizzard's own lists ask the server again for every sort, so they can still take a moment.
- Buy panel: click a column heading (Price each, Whole auction, Available, Time left) to sort by it, and again for the other way round. It sorts the auctions already loaded at once, without asking the server.
- AH log has the EverlookDB look of the settings window: rounded slate window and cards, line icons, Bought and Income tabs, a search box, and a gear that opens its settings.
- New settings page, AH log: window opacity (30-100%, solid by default), how many rows the list shows, switches for logging purchases and income, the sale celebration, and buttons to open the log.
- Switches, buttons and sliders use a softer gold, and a switch's knob is dark when it's on, so it stands out on the gold.
- The sale card has the same rounded window look.
- Quick sell: a search that finds nothing says why when the item is in your bags: hidden (Hidden tab), soulbound, or refused by the auction house.

## v0.12.3 (2026-11-19)
- The vendor price line only steps aside when the game's own Sell Price is really on the tooltip (a leftover from an earlier tooltip could hide it on quest rewards). `/eah tipdebug` prints what the next item tooltip saw.

## v0.12.2 (2026-11-19)
- Quick sell: a single listing far under everyone else's (a troll auction at 1c among 5g ones) no longer sets your price: it undercuts the next cheapest and says it skipped the lone one.
- Quick sell and Blizzard's Sell tab only offer the last full scan's price when that scan saw at least 3 auctions in the last 3 days; otherwise it says so and leaves the price to you.
- Quick sell: an undercut bigger than 5% of the price now goes one copper under instead (1s under an 80c auction suggested 1c; now 79c).
- Quick sell: prices you posted at in v0.10.0 to v0.12.0 for items that don't stack are forgotten once, since they came from the wrong suggestion.
- Quick sell: when the auction house asks you to confirm a post, the bar says exactly what will go up, and if you changed the price, quantity or item since, nothing is posted until you press Post again.
- Quick sell: after your last one of an item is posted and the next item is picked for you, Post waits for that item's live price, so a late click can't post it at an old price. Post also pauses for a second after each post.
- Quick sell only remembers a price once the post actually went up.
- Buy: an item whose version you picked ("of the Bear") never lists another version as if it were that one; every other version is named.
- Buy: a price quote meant for a different quantity is never shown or paid, and Confirm ignores clicks for half a second after it appears, so a double click can't pay a price you didn't see.
- Cancel undercut only cancels on a live price under a minute old, and doesn't count stackable goods as undercut until it knows how this server reports their price.

## v0.12.1 (2026-11-19)
- Fixed wrong prices for items that don't stack (recipes, gear): Quick sell and Buy divided an auction's price by how many were up, so a recipe at 39s with 19 up showed as 2s 5c and Quick sell suggested posting at that. Prices are right again, wrong lows saved since v0.10.0 are cleared once, and the Below vendor marks on the auction list use the real price.

## v0.12.0 (2026-11-19)
- Quick sell lists what's in your reagent bag (WoW Forever's extra bag slot, where herb and other profession bags go), so you can sell from it.
- Item tooltips now show what a vendor pays wherever the game leaves its Sell Price out: quest rewards, loot and links. In bags the game's own line stays and ours doesn't repeat it.
- Closing the auction house during a price update no longer throws the update away: once the server has sent the auction list, the update finishes even with the auction house closed (items whose details hadn't loaded yet count as their plain version, without "of the Bear"). Closing before the server answered gives the 15-minute wait back, so you can update again right away.
- The automatic price update starts 8 seconds after you open the auction house, so a quick visit doesn't use up the server's one update per 15 minutes.
- Automatic price updates no longer write to chat ("full scan done: ..."); the price bar shows how they went. Updates you start yourself (Update prices, `/eah scan`) still say so in chat.
- Advanced search: while the Buy panel is open, Search is a plain button, so Buy is the only gold one.
- New setting (General page): open the auction house on Browse, Quick sell, or the tab you used last (the default). Also `/eah openon sell`, and the settings search finds it under "tab".
- `/eah status` is short and readable: the version, one line per auction house ("Alliance: 8,123 prices, updated 12 min ago"), and how many scans wait to upload. The technical details (auction API, update log, scans kept) moved to `/eah debug`; `/eah help` no longer lists `test` and `debug` (they still work).
- Quick sell no longer hides Blizzard's own confirm box when the auction house asks you to confirm a post (hiding it from an addon could make other confirm boxes stop working). Quick sell's own confirm shows as before; if you confirm in Blizzard's box instead, Quick sell counts the post and its box goes away.
- Quick sell: when a post fails, the message says why in the game's own words, for example "The post didn't go through: You don't have enough money."
- A smaller saved file, so logins and reloads stay quick: full scans kept for EverlookDB.com now take up to about 6 MB instead of 20 MB (the oldest go first, still at most 7 days), and the item details Advanced search keeps take about a quarter less space. When scans are dropped to make room, `/eah status` says how many, since the uploader may not have sent them yet.
- Buying cloth, herbs and other commodities: a price quote ends a second before the auction house's does, and Confirm checks the quote is still good before paying, so a late click never goes to a quote that has run out.
- Quick sell remembers the item you picked when you close the auction house, and picks it again next time you open Quick sell (until you log out), if it is still in your bags.
- The price bar no longer asks you to /reload when scans wait to upload; it notes quietly "3 scans waiting to upload · saved at logout".

## v0.11.0 (2026-11-19)

- Automatic price updates now run every 30 minutes instead of 15 (still when you open the auction house). Update prices can still be pressed after 15 minutes.
- Quick sell and Shopping tabs now sit after every other tab at the bottom of the auction house, other addons' tabs too.

## v0.10.1 (2026-11-18)

- Settings: an AI help button copies a description of every setting for an AI assistant, and `/eah apply` runs the commands it gives back.

## v0.10.0 (2026-11-18)

- Blizzard's commodity list (cloth, herbs, ore): clicking a row there sets Quantity to everything at or below that price and marks all those rows, because commodities always sell cheapest first. When a click picks more than one row, a line under Buy now says so: "Quantity set to 655: every one up to 4s 99c each, from 9 rows, about 32g 28s." Typing another quantity takes it away.
- Chat commands now follow one pattern across all EverlookDB addons: `/eah help` (or `?`) lists them in the same format as the others; `get` and `set <setting> <value>`; `search <words>`; `status` now starts with the version; `version`; a mistyped command suggests the nearest one. Every old command still works.
- Tooltip lines now share one tidy layout with the other EverlookDB addons: labels left, prices right, in a fixed order (auction house, 30-day low and median, disenchant, vendor), after a blank line. The auction line reads "Auction house  3,365 listed · 76 min ago" instead of "AH (3365 up, 76 min ago)"; the 30-day line sits indented under it. Money everywhere rounds the same way: copper dropped from 1g, silver from 1,000g.
- New option, Tooltips page: show tooltip details (the 30-day low and median) always, as before, or only while Shift is held.
- The settings window has a search box at the top: type to find any setting.

## v0.9.0 (2026-11-17)

- Full scans for EverlookDB.com are kept for 7 days instead of only the newest 4, so none are lost when they can't be uploaded for a while (up to 60 scans, about 20 MB). Only the newest scan of each auction house is kept as it was; older ones are packed into a compressed line of text, about a quarter of the size.
- The price bar says when scans wait to be saved: the game only writes them to disk at /reload, logout or a character switch, so after half an hour it shows "3 scans waiting to upload · /reload saves them". /eah status lists them too, and how many scans are kept.

## v0.8.0 (2026-11-17)

- The AH price in tooltips now updates when Quick sell or Buy looks an item up, so it shows the lowest price just seen instead of the last full scan (which could be half an hour old). The 30-day low counts it too.
- Advanced search: `source is vendor` now finds every item a vendor sells, also ones you can get other ways too (it only found items whose only way was a vendor), as on EverlookDB.com. `is`, `has`, `in` and `is not` compare whole ways, so `source has drop` no longer finds world drops (`source is "world drop"` does). The guide lists all 13 ways; `from` is another word for source, `worlddrop` means world drop and `profession` means crafted, and a way that isn't one (`source is trainer`) says which ways there are.
- The item data covers more ways to get an item: fishing, herbalism, mining, object, world drop, container and disenchant are new.
- Quick sell: when a vendor pays exactly what the auction house gets you after its cut, the Sells to vendor box says so instead of "pays more than the AH".
- Quick sell: a long item name beside the Sells to vendor and 30-day low boxes steps down a font size or two before it is cut off.
- Price bar: the waiting line is short enough to read whole ("Asking the server for every auction… 0:42 · usually within a minute"), a line that would still be cut off drops one font size, and after every auction is read it says it is loading item details instead of sitting at "read 45,000 of 45,000".
- /eah status: an update cut off by a reload or logout shows in the update log too.
- Advanced search: a tooltip search next to a cheaper condition (`has "fire damage" and slot is trinket`) reads only the tooltips of items the other condition leaves open, so the first such search over a whole scan no longer stalls the game while it reads every tooltip.
- Fixed a Lua error when hovering a button whose tooltip had nothing to say (for example Buy with nothing picked).

- Advanced search finds what an item does, like EverlookDB.com: `effect` holds every Equip:, Use: and Chance on hit: line (`slot is feet and effect has "speed"`, `effect has "chance on hit" and category is Weapon top 10 by dps`), and `text` everything on the item's tooltip: name, stats, binds, effects, set bonuses, flavour text. `has` without a column searches the tooltip: `has "fire damage" and slot is trinket`, also after and, or, not and (, and with `has any (a, b)`. A quoted word on its own still searches names. The guide lists the new columns with examples.
- Effect lines come with the addon (from EverlookDB.com, English) so effect searches need nothing from the game; the tooltip text is read from the game once per item while Advanced search is open and kept until you log out. On a non-English client effect lines are read from the game's tooltips too, so they are in your language.

## v0.7.0 (2026-11-17)

- Quick sell's post panel is sectioned into three bands with one look: the item on a raised strip with two matching stat blocks (Sells to vendor, 30-day low with its chart under it); Your auction as a two-column grid (Quantity and Unit price left, Duration and Undercut by right, labels lined up with their boxes, where the price comes from right under it); and a summary strip with Deposit, Total price and You get (after the AH cut) as three equal blocks beside Post. Big amounts shrink to fit instead of being cut off; a long item name ends in "..." (its tooltip has all of it).
- Quick sell: hovering the picked item's icon or name shows its tooltip; a big "Sells to vendor" box next to the 30-day low shows what a vendor pays and whether the auction house pays more after its cut.

- Tab text stays in the middle of the tab when the tab is selected (it dropped to the bottom edge).

- Price updates: the server allows one about every 15 minutes and counts every request, answered or not; Try again now waits those 15 minutes instead of 1 (asking sooner was ignored, so one cut-off update led to "no answer" after "no answer").
- The price bar no longer shows a made-up percentage while waiting: it says it is asking the server and for how long, then counts the auctions actually read.
- /eah status lists the last price updates and how each ended.
- Your money at the bottom left: the whole box, gold edge included, is now tall enough for the coins.

- Blizzard's Cancel Auction button no longer sits on top of the price bar's button: Blizzard's Auctions and Sell views now end above the bar.
- Quick sell, Shopping and Advanced search are washed in their own colour (green, violet, blue) with a thicker coloured border and a coloured window title, so you always see where you are.

- `/eah` opens a real settings window in the same look as Lattice and the other EverlookDB addons (it is also in the game's Settings under AddOns). Every setting is a command too: `/eah settings` lists them and `/eah duration 24`, `/eah tipvendor on` or `/eah skin off` changes one, says so in chat and updates the open window. `/eah undercut` updates the open window and Quick sell's price as well.
- Quick sell and Shopping tabs are as wide as Blizzard's tabs, so their names no longer run to the edges, and the window's title says where you are (Quick sell, Shopping lists) instead of keeping the last Blizzard tab's title.
- Closing the auction house with Quick sell or Shopping open no longer leaves the next visit with no tab selected.
- The bar says why the last price update didn't finish: no answer from the server, an empty list, the auction house closed, or a reload. It used to blame a reload every time.
- Quick sell: "Usual price at the last full scan" (was "Typical"); what you get after the cut has its own line and no longer runs off the panel; the 30-day strip shows the low (the median and highest are in its tooltip) so it isn't cut off; a post or cancel the auction house doesn't answer says so; Your auctions says it is asking instead of "You have no auctions up" until the auction house answers.
- Shopping: a list's new name is kept when you click elsewhere (it was only kept with Enter, so New list, type a name, click Add a search lost it); Escape puts the old name back. List names show `|` as typed.

- Quick sell shows what you actually get when it sells: the total minus the auction house's cut (5%, or 15% at the neutral houses), with the deposit back. The vendor and disenchant comparisons and the crafting box's profit use the same cut.
- Each place has its own colour so you can tell where you are: Advanced search and its buy panel blue, Quick sell green, Shopping violet, the price-update bar cyan-grey. It shows in the panel's border, its title, its tab, its section headers and the box you're typing in. Gold stays for the one main action (Buy, Post, Search, New list); Blizzard's own views keep their look.
- The bar's Update prices / Try again is a small quiet button in the bar's colour, and "the last price update was cut off" is no longer alarm red: red is kept for real problems. The progress bar is in the bar's colour too.
- Quick sell's post block is laid out like Blizzard's Sell frame: Quantity with Max, Unit price in separate gold, silver and copper boxes with the coin inside each, Duration, Deposit, Total price, Post. No Suggest button: the price is set for you (the cheapest live auction minus your undercut), a click on a live auction undercuts that one, and an Undercut cheapest link brings the automatic price back after you type your own. The line under Quantity only says "Buyers can buy any amount." for stackable goods.
- Your money at the bottom left of the auction house sits inside its box again: the box is taller and the coins are centred in it.
- Quick sell (was Selling) and Shopping tabs now open when clicked: each click used to open and close the panel at once. Quick sell has a title, says how many you're selling and how, shows the undercut, takes copper prices, and warns when the deposit is more than the sale brings (on Blizzard's Sell tab too).
- One gold button per screen: Update prices and Advanced search are plain buttons now, so the main action (Buy, Post, Search) is the only gold one.
- Advanced search: a missing answer from the auction house is never shown as "sold out"; Now and Last scan columns; money like 1g 50s, slot words like cloak, quality words like blue.
- Buy panel: during Start buying only the auction it picked is bought in one click, and it only picks auctions that make at least 10s (like the list); refused or unanswered purchases say so; commodity quotes run out like Blizzard's, and one more than 5% above the listed price is refused; the status line no longer covers the list. A live look in the buy panel also updates the item's row in Advanced search.
- The Shopping tab explains itself when you have no lists yet: what lists are for, in big plain words, with a New list button in the middle.
- Clicking a search in a shopping list puts it in the box to change, and Save now changes it in place. It used to add a second copy.
- Tooltips no longer say "none up" for an item whose only auctions have bids and no buyout; they say so. "None up" and the disenchant estimate now say how old the scan or prices are.
- Random-stat gear ("of the Bear") shows the price of its own version from your last full scan. When that version wasn't in the scan, the line says the price is for any version.
- The crafting box says how old its prices are, and prices over a day old are grey. Its price columns fit prices in the thousands of gold. The recipe shopping list updates how many you have when your bags change, keeping amounts you typed.
- Tags like "vendor +1g 23s 45c" grow to fit their text instead of spilling over their neighbours. `/eah debug` lists any labels that are cut off on screen.
- `/eah` says when the options couldn't open and why. Durations in the options read 12 hours, 24 hours, 48 hours. `/eah auto on` and `off` show in the options at once.
- `/eah run <list>` says to open the auction house first when it's closed, and a list name it doesn't know gets your list names and an example.
- With automatic updates off, the button reads "Allowed in 12:34" instead of "Next update", since none starts by itself.
- Day-by-day prices older than 30 days are cut every time you log in, not only after a full scan.
- Text you type (a command, a list name, a search) shows in chat and lists exactly as typed, `|` included.
- Scroll bars you can use: every list (Buy, Selling, Shopping, search results), the Advanced search guide and the import box have a wider scroll bar you can grab and drag with the left mouse button, or click above or below it to jump a page. Search results had no scroll bar before. The mouse wheel works over the bar too.
- `/eah feedback` and a Feedback button in the options show a link for reporting bugs and ideas.
- The box beside the auction house is gone. Its contents are on a bar along the bottom of the auction house window instead, beside your money: which house, how many items have prices, and how old they are. The window is a little taller to make room, so the lists keep their size.
- Price updates show a progress bar with the time left, worked out from how long your last update took. The bar says when an update waits for your purchase, and shows "Prices updated" when it's done. Hover it to see how updates work.
- Update prices sits on the bar and is always there. During the 15-minute wait it shows when the next update is.
- Advanced search is a gold button on the Buy tab's search row.
- Advanced search has a much wider query box: it spans the whole top of the panel, two lines tall, and long searches wrap. Enter searches. The status line and the buttons sit on the row under it.
- `/eah` on its own opens the options. `/eah help` lists the commands and `/eah status` shows what's saved. A command typed wrong gets a reply with an example.
- `/eah undercut 1c` undercuts by one copper. Prices used to be rounded to whole silver, so a 1c undercut posted a whole silver lower; this auction house takes copper prices. The help line for it shows properly in chat.
- Below vendor is quick: the list is worked out from every single auction when a price update finishes, so it opens at once. It only lists auctions that make at least 10s each (name a profit in the search to see smaller ones), shows how many such auctions each item has and what they make together, and no longer checks hundreds of rows live one by one; prices are from the update, and the item you open is checked live. When the last update is over 5 minutes old and the server allows a new one, the Below vendor button starts it and the list fills when it's done.
- Start buying: on a Below vendor list the button becomes Start buying. It opens the top item with its cheapest auction under vendor price picked; one click on Buy buys it (stackable goods: Buy, then Confirm the quote, which is refused if it costs more than a vendor pays), then the next auction or item comes up. Items with nothing left under vendor price drop out, and a running total shows what you bought, its vendor value and the profit.
- You can always tell which search is active. While Advanced search is open it has a gold edge and its name at the top left ("Advanced search > item" while buying, Back goes up one level), the Advanced search button lights up and reads "Close advanced search", and Blizzard's search box, Filter and Search are dimmed and switched off. Closing it puts them back. The buy panel's Blizzard's list button is now "Show in Blizzard search".
- Live auctions are looked up the way Blizzard's own Search button does it: a search by name, then the auctions of each version the auction house lists. Random-stat gear ("of the Bear") showed "Nobody is selling this right now" while Blizzard's list had dozens; it now finds them. When the auction house doesn't answer, the panel says so and asks again instead of claiming nobody sells it, and a result is only marked sold out from a complete answer.
- The addon sends one auction house search at a time and waits while Blizzard's own search runs, so Blizzard's list button no longer comes back with "No items found". It searches the item's base name, so every version shows.
- `/eah debug` lists the addon's waiting searches and the auction house keys the buy panel used.
- Advanced search takes a search the way you'd say it, with no `|` before a step: `type has wand and reqlevel le 29 sort by price`. `sort` without a column sorts by price (`sort asc`, `sort desc`). `lvlreq` and `levelreq` mean reqlevel too. A search that's missing something says what, with an example, such as "reqlvl le what? e.g. reqlvl le 29".
- The Selling tab no longer shows a second copy of your money.
- The crafting cost box looks like part of the game now: the game's tooltip frame and fonts, item icons, lined-up columns and prices in gold, silver and copper. It sits right of the profession window's tab buttons instead of over them. A material without a price says "no AH price" in grey, with a short note under the totals, and the profit line only shows once everything has a price. Recipes that make no item (enchants) skip "Sells for".
- Shopping list from a recipe: the Shopping list button in the crafting box lists the recipe's materials with how many you have and how many to buy, ticked when you have too few. Change an amount or the number of crafts, then Create list saves the ticked ones as a list named after the recipe in the auction house's Shopping tab. Press Run beside an item there to search for it. Making the list again for the same recipe updates it.
- Shopping lists show how many to buy beside each search made from a recipe, and in the results.
- Below vendor price: auctions cheaper than what a vendor pays for the item, so you can buy them and sell them to a vendor. The Below vendor button in Advanced search (or the search `belowvendor`, or `price lt vendor`) lists them from your last price update with the profit each and for a full stack, biggest profit first. Vendors take no cut. Advanced search results, the buy panel and Blizzard's own lists mark such auctions in green. Quest items and items vendors don't buy never count.

## v0.6.0 (2026-11-14)

- Crafting cost beside the profession window, for the recipe you pick. It shows each material with its lowest auction price, what all the materials cost, what the result sells for (and what disenchanting it is worth, for gear), and your profit after the 5% auction house cut. It uses your saved prices, so it works anywhere. Materials without a price are counted and shown. You can turn it off in the options.

## v0.5.0 (2026-11-14)

- Your auctions: a new button cancels your next undercut auction. Each click cancels one auction, and the next click waits for the server's answer. The button shows how many of your auctions are undercut, and its tooltip shows what the next cancel costs.
- Selling tab: when you post the last of an item, the next item in your list is picked, ready to post.
- Selling tab: when the cheapest auction is a single one far below the usual price (often bait), the price line tells you the usual price.
- Shopping lists: each search shows what one of each result costs at the lowest price, which is handy for lists of materials.

## v0.4.0 (2026-11-14)

- Buttons now look like what they do. The main action on each panel (Post, Buy, Search, Run list) is solid gold. Cancel, Remove and Delete are red. Everything else is a quiet grey.
- Hover and press fade in smoothly instead of snapping. Buttons and header bands have a slight raised look.
- A focused text box gets a soft gold ring. So does an armed Confirm button, so you can see it is waiting for your second click.
- Your auctions: Undercut, Lowest and Sold are shown as small coloured tags.
- Selling tab: the total is larger. Hover the 30-day chart to see each day's lowest price.
- Grey labels are a little brighter, so small text is easier to read.
- Blizzard's own main buttons (Search, Buyout, Post) get the same gold look when the EverlookDB look is on.

## v0.3.0 (2026-11-14)

- Disenchant value in tooltips: for gear that can be disenchanted, what its materials are worth on your auction house, from each material's chance (classic-db) and its lowest price. You can turn it off in the options.
- Selling tab: the item line shows what disenchanting is worth. A red line warns you when a vendor, or disenchanting, would pay more than your price brings in after the auction house's 5% cut.
- Posting several of one item (they go up as single auctions, one after another) shows "Posting 2 / 5". Post stays off until the last one is up, so a second click can't post them twice.
- When the server asks you to confirm a post, the Selling tab's own Confirm shows right away.
- Your auctions: the price of a commodity auction is read the right way, learned from your own posts.
- For addon authors: EverlookDBAuctionsAPI, a small read-only API with price, 30-day history and disenchant value (see the README).

## v0.2.1 (2026-11-14)

- The full scan now steps aside for you: while a buy, bid, post or cancel waits for the server (and for 4 seconds after), the scan pauses. Before, a big scan could make the buyout popup spin for a long time.
- The scan asks the server for item details a few at a time instead of thousands at once.

## v0.2.0 (2026-11-14)

- Darker, cleaner look for the whole auction house and the addon's own panels: one palette, flat fills with 1 px borders, clear hover and selected states, larger text.
- New Selling tab: your sellable bags on the left (filter by name, favourites with right-click, hide with Shift+right-click), a post panel with quantity (Stack and All), price each, total, deposit and 12/24/48h, a price just under the cheapest auction someone else has up (or your last price, or the scan price), the live auctions for the item (click one to price under it), and your own auctions with a Cancel button each. Each item's last price, quantity and duration are remembered. One click posts once; one click cancels one auction.
- Your auctions are checked against the live auctions and marked Undercut, Lowest or Sold.
- 30-day price chart (lowest per day) for the item you're selling.
- The bag list beside the auction house is gone; the Selling tab replaces it.
- Tooltips: 30-day median next to the 30-day low, vendor price (off by default), and the price of a full stack while Shift is held.
- New Shopping tab: named lists of searches in the Advanced search language. Run a whole list in one click (results grouped under each search, with live prices), run one search, add, edit and remove searches, rename and delete lists, and import or export lists as plain text. Save in Advanced search adds the current search to the picked list. /eah run <list> runs one.
- Buy from Advanced search and shopping lists: click a result for its live auctions. Items: pick one, Buy, then Confirm. Commodities: type how many, Buy, the server quotes the total, then Confirm. Two clicks per purchase.
- Options in the game's Settings under AddOns (or /eah options): undercut, default duration, which tooltip lines to show, automatic full scan, and the auction house look.

## [v0.1.0](https://github.com/quikmn/EverlookDBAuctions/tree/v0.1.0) (2026-11-13)

- First release: full auction house scans, prices from normal searches, and prices in tooltips.
- Automatic price update when you open the auction house (at most every 15 minutes; `/eah auto off`).
