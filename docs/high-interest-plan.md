# High interest price graphs: plan (2026-12-21)

Goal: up to 100 "High interest" items, each with the most detailed price history possible, viewed by Hour / Day / Week / Month / Quarter / Year. Fewest clicks; a plain verdict above a clean chart, to decide when to buy and sell. Never throw a data point away; label where each one came from.

## What we found

1. Most data arrives without clicks. The full scan (automatic every 30 min at the AH) reads every auction of every item. finishScan (EverlookDBAuctions.lua ~1315-1405) has the whole price list per item (units, counts, time left, lowest bid) but squeezes it to one row. Keeping that depth for 100 items costs nothing.
2. One click can refresh all 100. Q.searchKeys (AHQuery.lua 505) asks for up to 100 items in one request (lowest price and quantity each). Nothing calls it today, so it is untested in the live client.
3. The site already has hourly history; the addon only gets 30 daily values through the Price Feed.

Data lost today:
- your searches read every price row (Sell.lua 657-686), but only the lowest price and quantity are saved
- day lows lose their time of day
- on the site, a second player scan in the same hour is left out of the history
- on the site, Blizzard hourly rows are folded to one per day after 14 days

## Sources (each point labelled)

| Label | Source | Time precision | Depth |
|---|---|---|---|
| L | your search of one item | second | full price ladder |
| S | your full scan | second | full ladder |
| B | your "Refresh all" | second | lowest price and quantity |
| F | Price Feed snapshot | second | aggregates |
| P | site, players' scans | hourly (exact second available) | aggregates |
| Z | site, Blizzard API | hourly (about :23), daily after 14 days | aggregates |
| D | old day lows | day only (drawn at noon, marked) | lowest price |

Points are keyed by time and source. Two sources at the same moment are both kept and both shown in the hover. For the drawn line the stronger one wins: L > S > B > F/P > Z > D.

## Storage

- The list: EverlookAuctionsDB.interest (tiny).
- Your raw points: a new LoadOnDemand addon, EverlookDBAuctions_History, with its own saved file, kept forever. The main saved files are already 7.7 and 9.1 MB, and the app uploads the whole file on every change.
- One text per item per month. Each point is one compact line; a repeated point is stored as its time only. Closed months are compressed (zlib + base64, the existing zip helper).
- Estimate: 100 items for a year is about 6-8 MB compressed, roughly double for heavy use. Measure after phase 2.
- The site's history is written by the EverlookDB app as a feed file (like SaleRates.lua), not into saved data.

## Views

| View | Span | Bucket | Data |
|---|---|---|---|
| Hour | 90 min | every point | yours |
| Day | 24 h | 15 min | yours + site hourly |
| Week (default) | 7 d | 2 h | yours + site hourly |
| Month | 30 d | 6 h | yours + site hourly |
| Quarter | 91 d | 1 day | site daily + yours |
| Year | 365 d | 1 week | site daily + yours |

Each bucket holds:
- open, high, low and close of the lowest price
- market value
- listed (min, max, last)
- point count and sources

## The page (addon)

"High interest" in the Hub, under Plan & profit; also /eah interest.

- Left: the list. Each row has the price now, the change today, a tiny 7-day line and the price's age. Sorted by "moved most".
- Right: the chosen item.
  - Verdict line, for example: "Cheap now: 22% under its usual price, lowest this week. 3 min old, your search." Or: "High now: 30% over usual, highest this month. Good time to sell."
  - A second line when known: "About 40 sell a day", and "You paid 1g 20s on average, sold at 1g 80s".
  - Chart: candles (Hour view: a line through every point, with dots coloured by source); listed-quantity bars underneath; flat lines for the usual price and your alert level; a hover with open, high, low and close, listed, the price ladder, and each source with its age.
  - View chips: Hour, Day, Week, Month, Quarter, Year. The last one used is remembered.
- Adding: a star in Quick sell, Buy, Deals and Advanced search; /eah interest <item>; "Add my watched items". Right-click a row to remove it.
- Fresh prices, by clicks:
  1. No clicks: full scans, the searches you already do, the feed at login.
  2. One click, "Refresh all": every item in one request; changed items light up.
  3. One click per item, "Check next" (key bindable): a full-depth search. Changed items go first, then the longest unchecked. The button names the next item.

Core: verdict, candles, hour line, listed bars, usual-price line, hover, view chips, Refresh all, Check next.

Later:
- buy and sell markers from the ledger
- a moving average
- a deal-threshold line
- a picture of the price ladder
- seller count
- CSV export
- comparing two items
- a chart page on the website

## Site

- New endpoint: GET /api/v1/auctions/house/{key}/history?ids=... (up to 100 ids).
  - hourly: last 35 days, with the exact scan second
  - daily: all time, with open/high/low/close, market value, listed
  - sales: sold per day
  - cached per house version
- The app reads the list from the saved file, fetches when a house updates, and writes Interest.lua into the feed folder. A newly starred item gets its site history after the next /reload.
- Also: llms.txt and OpenAPI, the API page in 7 languages, a What's new entry, deploy and a live check.

## Build order

1. The page from data that already exists: list, star, verdict, Month view from the 30 daily values. Addon only.
2. Keep every point of your own: History addon, scan/search/feed hooks, Hour/Day/Week views, Refresh all, Check next.
   - Risk: Q.searchKeys untested live.
   - Risk: random-stat gear needs one named search before Refresh all covers it.
   - Risk: two folders in the release zip.
3. The site's long history: endpoint, app feed file, Quarter/Year views, sales line.
4. The later list.

## Open questions

1. Blizzard hourly rows are folded to daily after 14 days on the site. Blizzard's API terms limit how long their data may be stored (the code cites 30 days, section 2(s)), so check the terms before keeping more.
2. Should a starred item also give price alerts, like a watched item (one concept)?
3. Is a second addon folder in the download fine?
4. Is the 100-item cap per account (assumed) or per auction house?
5. Should the site also keep second player scans within an hour?
