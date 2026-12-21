-- EverlookDB Auctions: price history. Holds EverlookAuctionsHistoryDB, the High interest price points, in its own
-- saved file so EverlookDB Auctions' main file doesn't grow with them. EverlookDB Auctions (Interest.lua) reads and
-- writes it; this addon only loads it.
EverlookAuctionsHistoryDB = EverlookAuctionsHistoryDB or { v = 1, houses = {} }
