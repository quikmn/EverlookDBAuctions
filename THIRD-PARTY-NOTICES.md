# Third-party notices

EverlookDB Auctions is GPL-3.0 (see LICENSE). Parts of it come from the works below, under their own licences.

## Disenchantry

Disenchantry 1.3.0 by x_Raven_x, https://www.curseforge.com/wow/addons/disenchantry. Based on Disenchant Helper by
Rakuga, https://www.curseforge.com/wow/addons/disenchant-helper.

Taken from it:
- the rough disenchant estimate for the rare item-level brackets WoW Forever added (item level 5-15 and 16-20), in
  `tools/disenchant_data.py` and the generated `Disenchant.lua` (source "d");
- the idea of the bag list with a material forecast and a one-click Disenchant button, in `DisenchantPreview.lua`
  (our own code).

```
MIT License

Copyright (c) 2026 x_Raven_x
Copyright (c) 2026 Rakuga

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

Disenchantry's NOTICE:

```
Disenchantry originally used code from Disenchant Helper by Rakuga,
distributed under the MIT License. The project has since been substantially
reworked and extended. Rakuga's copyright notice and the MIT License are
retained in LICENSE for the portions originating from Disenchant Helper.

Original project: https://www.curseforge.com/wow/addons/disenchant-helper

Original work: Copyright (c) 2026 Rakuga
Disenchantry modifications and additions: Copyright (c) 2026 x_Raven_x
```

## Quest data (QuestNeeds.lua)

Which items quests ask you to bring, in the generated `QuestNeeds.lua` (made by EverlookDB's
`tools/auction_quest_needs.py`), come from:
- classic-db (CMaNGOS, https://github.com/cmangos/classic-db), GPL-3.0;
- Efficient Games' EG Link (https://github.com/JIVESCORP/eg-link-output-wowf), licensed under CC BY 4.0
  (https://creativecommons.org/licenses/by/4.0/). Data from Efficient Games; changed by EverlookDB (selected fields,
  newest build per record, merged with classic-db, only items that trade).

## Income ledger ideas (Ledger.lua, LedgerWatch.lua)

The income ledger's own code takes ideas from these works; no code was copied as is.
- BeanCounter (part of the Auctioneer suite, Norganna's AddOns, GNU GPL version 2 or later): tying an auction mail
  to its posting by the invoice's deposit, buyout and count, a list of posts in flight, a check of the saved data.
- Ledger for WoW Forever (Eric, 2026, GNU GPL version 2 or later): comparing gold before and after a visit with what
  was booked, a sale of part of a posting lowering it.
- Accountant_Classic by DarhangeR (MIT, Copyright (c) 2023 DarhangeR): money that lands just after a window closed
  still counts for a moment when its sign fits.
- Journalator by plusmouse (MIT, Copyright (c) 2021-2023 plusmouse): flights, postage and trades read from the game
  when the call is made and written once the game confirms it.

```
MIT License

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
