-- EverlookTooltip: one tidy layout for the lines quikmn's addons add to item and unit tooltips.
--
-- Single source of truth: D:\Dev\EverlookUI\EverlookTooltip.lua. Each addon that adds tooltip lines carries a copy
-- in Libs\EverlookUI\ (sync.py writes it). Versioned with LibStub: when several addons carry it, the newest copy is
-- the one every addon uses, and there is still only one hook per tooltip type. Bump MINOR whenever this file changes.
-- The rules in words: TOOLTIP-STYLE.md next to this file.
--
--   local Tip = LibStub("EverlookTooltip-1")
--   Tip:Register({ id = "auctions.price", kind = "item", order = Tip.ORDER.auction, add = function(t, ctx)
--     t:Line("Auction house", Tip.Money(95), { note = "3,365 listed · 76 min ago" })
--     t:Detail("30-day low", Tip.Money(93))
--   end })
--
-- Layout, the same for every addon:
--   * our lines sit together in one block under Blizzard's, after a blank line, in a fixed order (Tip.ORDER), in
--     sections with a short header (Tip.GROUPS, EverlookTooltip 6): Prices, Crafting, Disenchant, Gear, Comes from,
--     Who has it, Notes. Unit tooltips keep a blank line between sections instead;
--   * never wider than Tip.MAXW (EverlookTooltip 6): a line whose label, note and value don't fit puts its note on a
--     wrapped line under it (then the label too); lines without a value always wrap. Blizzard's lines decide the rest;
--   * t:Line(label, value, opt): label left (light neutral), an optional softer note after it, the value right
--     (white). opt.tone = "good" | "bad" | "note" colours the value (green, red, the soft note tone); opt.stale = an
--     old value (muted); opt.color = { r, g, b } for the value; opt.labelColor = { r, g, b } colours the label too
--     (the whole line in one colour); opt.scale = 1.07 draws the line that much bigger (EverlookTooltip 4);
--   * t:Detail(label, value, opt): indented finer print. With Tip:SetDetail("shift") details show only while Shift
--     is held (default "always"); opt.always = true keeps a detail that its addon gates itself; opt.labelColor;
--     opt.wrap wraps a detail without a value (a sentence);
--   * t:List(items, opt): up to opt.max (4) indented rows, then "and N more"; an item is a string or
--     { text, right, color = { r, g, b } };
--   * t:Text(label, text, opt): label then wrapped text, for notes (opt.color = { r, g, b } for the text);
--   * money always through Tip.Money, always alone in the right column: coin icons, copper dropped from 1g up,
--     silver from 1,000g up. When drawn, the coins of every price in the block line up in columns.
-- ctx = { tooltip, data, kind, id, link }: id and link are nil when the game hid them (secret values).
-- Never does arithmetic on a secret value: Tip.Money, Tip.Count and the hook check issecretvalue first.
--
-- Solid background (Tip:SetSolid, on by default): an opaque layer under the game's own tooltip background, so
-- nothing shows through. Left alone when a tooltip or UI skin addon (TipTac, ElvUI, ...) is loaded.
--
-- Short item tooltips (EverlookTooltip 7, Tip:SetCompact, on by default): without Shift each contribution shows only
-- its verdict and the numbers behind it, with no section headers, and a muted "Shift: details" last. Holding Shift
-- (or the setting "Detailed tooltips always") shows the full sections. A contribution says how it takes part:
--   spec.brief = true   its add reads ctx.brief and writes the short version itself (t:More() when it left things out);
--   spec.brief = false  nothing in the short tooltip;
--   spec.brief = nil    (older addons) its lines with a value only: no details, lists or sub-headers.
-- The lines are kept per tooltip and item for Tip.CACHE_SECS, so the game's 5-per-second refresh of a hovered bag
-- slot costs nothing; pressing or letting go of Shift redraws the tooltip.
--
-- Section titles (EverlookTooltip 8): t:Title("Prices, stack of 20") words its section's header in the full tooltip,
-- so a fact every line shares (the quantity) is said once, there, and not in each line's note. The first title
-- given in a section wins; the short tooltip has no headers, so its lines keep their own unit.
local MAJOR, MINOR = "EverlookTooltip-1", 8
local Tip = LibStub:NewLibrary(MAJOR, MINOR)
if not Tip then return end
Tip.version = MINOR

local isSecret = issecretvalue or function() return false end
-- A value that is safe to read, compare and do sums with: nil for a secret value.
local function plain(v)
	if v == nil or isSecret(v) then return nil end
	return v
end
Tip.Plain = plain

------------------------------------------------------------------------
-- Style
------------------------------------------------------------------------
-- The order of the lines; the number also says the section (Tip.GroupOf).
Tip.ORDER = {
	auction = 10, history = 20, vendor = 40, verdict = 41, -- prices (0-24, 40-49)
	craftCost = 25,                                        -- crafting (25-29, 60-69): what it costs to make
	disenchant = 30, disenchantOwn = 35,                   -- disenchant (30-39)
	gear = 50,                                             -- gear (50-59)
	crafting = 60,                                         -- crafting: who can make it, what it's used in
	quest = 70, source = 75,                               -- where it comes from (70-79)
	alts = 85,                                             -- who has it (80-89)
	note = 90,                                             -- notes (90 on)
}
-- The sections, in the order they show, with their header.
Tip.GROUPS = {
	price = { 1, "Prices" }, crafting = { 2, "Crafting" }, disenchant = { 3, "Disenchant" }, gear = { 4, "Gear" },
	source = { 5, "Comes from" }, have = { 6, "Who has it" }, notes = { 7, "Notes" },
}
-- The section of an order number.
function Tip.GroupOf(order)
	order = tonumber(order) or 100
	if order < 25 then return "price" end
	if order < 30 then return "crafting" end
	if order < 40 then return "disenchant" end
	if order < 50 then return "price" end
	if order < 60 then return "gear" end
	if order < 70 then return "crafting" end
	if order < 80 then return "source" end
	if order < 90 then return "have" end
	return "notes"
end
-- The widest our lines may make a tooltip, in pixels of its own font (a label, its note and the value together).
Tip.MAXW = 300
Tip.GAP = 20   -- the room the game leaves between a double line's two texts

Tip.INDENT = "    "
-- A small palette, readable on the solid dark background.
Tip.COLOR = {
	label  = { 0.86, 0.87, 0.90 },   -- light neutral: what a line is
	note   = { 0.56, 0.66, 0.82 },   -- soft blue: how many, how old
	value  = { 1, 1, 1 },            -- the number that matters
	good   = { 0.36, 0.88, 0.44 },   -- profit, an upgrade, you can
	bad    = { 1.00, 0.45, 0.40 },   -- a loss, can't
	stale  = { 0.66, 0.68, 0.72 },   -- an old price, "not an upgrade"
	detail = { 0.78, 0.80, 0.85 },   -- indented finer print
	detailValue = { 0.92, 0.92, 0.94 },
	header = { 0.98, 0.80, 0.42 },   -- a section's header (Prices, Crafting, ...)
	bg     = { 0.05, 0.05, 0.10 },   -- the solid layer under the tooltip (the game's own tooltip colour)
}
local function hex(c)
	return ("|cff%02x%02x%02x"):format(math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end
function Tip.Hex(c) return hex(c) end
-- Text in a palette colour ("good", "bad", "note", ...) or an { r, g, b }.
function Tip.Color(text, c)
	if text == nil then return nil end
	c = type(c) == "string" and Tip.COLOR[c] or c
	if type(c) ~= "table" then return tostring(text) end
	return hex(c) .. tostring(text) .. "|r"
end
Tip.SEP = " \194\183 "   -- " · " between the parts of a note

Tip.settings = Tip.settings or { detail = "always", spacer = true }
if Tip.settings.solid == nil then Tip.settings.solid = true end
Tip.settings.solidAt = Tip.settings.solidAt or 0
-- "always" (default) or "shift": whether detail lines need Shift held.
function Tip:SetDetail(mode) self.settings.detail = (mode == "shift") and "shift" or "always"; self.cache = nil end
function Tip:GetDetail() return self.settings.detail end

-- Short item tooltips (EverlookTooltip 7): on by default. at works like SetSolid's: the newest choice made in any of
-- our addons wins, whatever order they load in.
if Tip.settings.compact == nil then Tip.settings.compact = true end
Tip.settings.compactAt = Tip.settings.compactAt or 0
function Tip:SetCompact(on, at)
	at = tonumber(at) or 0
	if at < (self.settings.compactAt or 0) then return end
	self.settings.compact = on ~= false
	self.settings.compactAt = at
	self.cache = nil
end
function Tip:GetCompact() return self.settings.compact ~= false end
-- Saved as tipFull (the setting "Detailed tooltips always") and tipFullAt in an addon's table.
function Tip:LoadCompact(saved)
	if type(saved) == "table" and saved.tipFull ~= nil then self:SetCompact(not saved.tipFull, saved.tipFullAt or 0) end
end
-- For an addon's settings window (EverlookUI app): the "Detailed tooltips always" switch, key "tipfull".
function Tip:CompactSetting(app, store)
	if not (app and app.Setting) then return end
	app:Setting({
		key = "tipfull", type = "bool", label = "Detailed tooltips always", default = false,
		desc = "Off: item tooltips show one short line per topic (price, make or buy, disenchant, upgrade) and the "
			.. "details while you hold Shift. On: every detail all the time. Shared by every EverlookDB addon.",
		keywords = { "tooltip", "short", "compact", "long", "detail", "details", "shift", "full", "verbose" },
		get = function() return not Tip:GetCompact() end,
		set = function(v)
			local at = math.max(time and time() or 0, Tip.settings.compactAt or 0)
			local s = store and store()
			if type(s) == "table" then s.tipFull = v and true or false; s.tipFullAt = at end
			Tip:SetCompact(not v, at)
		end,
	})
end

------------------------------------------------------------------------
-- Formatting
------------------------------------------------------------------------
local GOLD = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local SILVER = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
local COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"
local COIN = { GOLD, SILVER, COPPER }   -- by unit: 1 gold, 2 silver, 3 copper

local function group(n)
	local s = tostring(n)
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end

-- Whole numbers with thousands separators ("3,365"); nil for a secret or non-number.
function Tip.Count(n)
	n = plain(n)
	if type(n) ~= "number" then return nil end
	return group(math.floor(n + 0.5))
end

-- Money with coin icons, rounded the same way everywhere: exact below 1g, to the silver from 1g, to the gold from
-- 1,000g. opt.approx puts "~" in front; opt.sign puts "+" (or "-" for an amount below 0). Nil for a secret or
-- non-number.
function Tip.Money(copper, opt)
	copper = plain(copper)
	if type(copper) ~= "number" then return nil end
	copper = math.floor(copper + 0.5)
	local sign = ""
	if opt and opt.sign then
		sign = copper < 0 and "-" or "+"
		copper = math.abs(copper)
	elseif copper < 0 then
		copper = 0
	end
	if copper >= 10000000 then
		copper = math.floor(copper / 10000 + 0.5) * 10000
	elseif copper >= 10000 then
		copper = math.floor(copper / 100 + 0.5) * 100
	end
	local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
	local parts = {}
	if g > 0 then parts[#parts + 1] = group(g) .. GOLD end
	if s > 0 then parts[#parts + 1] = s .. SILVER end
	if c > 0 or #parts == 0 then parts[#parts + 1] = c .. COPPER end
	return ((opt and opt.approx) and "~" or "") .. sign .. table.concat(parts, " ")
end

-- The parts of a note joined with " · ", skipping empty ones.
function Tip.Join(...)
	local out = {}
	for i = 1, select("#", ...) do
		local p = select(i, ...)
		if type(p) == "string" and p ~= "" then out[#out + 1] = p end
	end
	return table.concat(out, Tip.SEP)
end

-- A player's name in their class colour (class = "MAGE", the class file name); plain when the class is unknown.
function Tip.ClassName(name, class)
	if not name then return nil end
	local cc
	if type(class) == "string" then
		if C_ClassColor and C_ClassColor.GetClassColor then
			local okC, c = pcall(C_ClassColor.GetClassColor, class)
			cc = okC and c or nil
		end
		cc = cc or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[class])
	end
	if type(cc) == "table" and cc.r then return hex({ cc.r, cc.g, cc.b }) .. name .. "|r" end
	return name
end

-- "Anna, Bob, Cid +2": names (coloured or not), at most max (4) of them; the rest as a muted count.
function Tip.Names(list, max)
	max = max or 4
	if #list == max + 1 then max = #list end
	local shown = {}
	for i = 1, math.min(#list, max) do shown[i] = list[i] end
	local s = table.concat(shown, ", ")
	if #list > max then s = s .. " " .. hex(Tip.COLOR.note) .. "+" .. (#list - max) .. "|r" end
	return s
end

------------------------------------------------------------------------
-- Registration
------------------------------------------------------------------------
Tip.contrib = Tip.contrib or { item = {}, unit = {} }

-- spec = { id, kind = "item" | "unit", order, add = function(t, ctx) }. The same id again replaces the earlier one,
-- so a reloaded or second copy of an addon never adds its lines twice.
function Tip:Register(spec)
	assert(type(spec) == "table" and spec.id and spec.add, "EverlookTooltip: Register needs id and add")
	local list = self.contrib[spec.kind or "item"]
	assert(list, "EverlookTooltip: kind is item or unit")
	for i, c in ipairs(list) do
		if c.id == spec.id then list[i] = spec; return spec end
	end
	list[#list + 1] = spec
	return spec
end

function Tip:Unregister(id)
	for _, list in pairs(self.contrib) do
		for i = #list, 1, -1 do if list[i].id == id then table.remove(list, i) end end
	end
end

------------------------------------------------------------------------
-- Collecting and drawing
------------------------------------------------------------------------
local Sink = {}
Sink.__index = Sink

function Sink:Line(label, value, opt)
	self.rows[#self.rows + 1] = { "line", label, value, opt or {} }
end
function Sink:Detail(label, value, opt)
	self.rows[#self.rows + 1] = { "detail", label, value, opt or {} }
end
function Sink:Text(label, text, opt)
	self.rows[#self.rows + 1] = { "text", label, text, opt or {} }
end
-- The short tooltip left something out that Shift shows (EverlookTooltip 7).
function Sink:More() self.more = true end
-- The header of this contribution's section in the full tooltip (EverlookTooltip 8), e.g. "Prices, stack of 20".
function Sink:Title(text) if type(text) == "string" and text ~= "" then self.title = text end end
-- Indented rows, at most opt.max (default 4), then "and N more" (opt.more = "more recipes" words it; never "and 1
-- more": that row is shown instead). Items are strings or { text, right, color = { r, g, b }, rightColor }. Finer
-- print, so behind Shift when details are, unless opt.always.
function Sink:List(items, opt)
	opt = opt or {}
	local n, max = #items, opt.max or 4
	if n == 0 then return end
	if n == max + 1 then max = n end
	for i = 1, math.min(n, max) do
		local it = items[i]
		if type(it) == "table" then
			self:Detail(it[1], it[2], { always = opt.always, labelColor = it.color, color = it.rightColor })
		else
			self:Detail(it, nil, { always = opt.always })
		end
	end
	if n > max then
		self:Detail(("and %d %s"):format(n - max, opt.more or "more"), nil, { always = opt.always, labelColor = Tip.COLOR.note })
	end
end

local function shiftDown() return IsShiftKeyDown and IsShiftKeyDown() and true or false end

-- What a contribution's rows become: { left, right or nil, lr, lg, lb, rr, rg, rb, wrap } per tooltip line.
function Tip:Render(rows, shift)
	local out = {}
	local C = self.COLOR
	local L, N = hex(C.label), hex(C.note)
	for _, row in ipairs(rows) do
		local kind, label, value, opt = row[1], row[2], row[3], row[4]
		if kind == "line" then
			local LL = opt.labelColor and hex(opt.labelColor) or L
			local base = LL .. tostring(label or "") .. "|r"
			local left, note = base, nil
			if opt.note and opt.note ~= "" then note = N .. opt.note .. "|r"; left = base .. "  " .. note end
			local c = opt.color or (opt.tone and C[opt.tone]) or (opt.stale and C.stale) or C.value
			if value ~= nil and value ~= "" then
				out[#out + 1] = { left, tostring(value), 1, 1, 1, c[1], c[2], c[3], base = base, note = note }
			else
				out[#out + 1] = { left, nil, 1, 1, 1, nil, nil, nil, true }
			end
			-- opt.big (EverlookTooltip 3): drawn in the tooltip's title font, a line nobody can miss
			if opt.big then out[#out].big = true end
			-- opt.scale (EverlookTooltip 4): the line's own font, that much bigger
			if type(opt.scale) == "number" and opt.scale > 0 and opt.scale ~= 1 then out[#out].scale = opt.scale end
		elseif kind == "detail" then
			if opt.always or self.settings.detail ~= "shift" or shift then
				local d = opt.labelColor or C.detail
				local dv = opt.color or (opt.tone and C[opt.tone]) or (opt.stale and C.stale) or C.detailValue
				local base = self.INDENT .. tostring(label or "")
				local left, note = base, nil
				if opt.note and opt.note ~= "" then note = N .. opt.note .. "|r"; left = base .. "  " .. note end
				if value ~= nil and value ~= "" then
					out[#out + 1] = { left, tostring(value), d[1], d[2], d[3], dv[1], dv[2], dv[3], base = base, note = note }
				else
					-- every line without a value wraps (EverlookTooltip 6): a long one never widens the tooltip
					out[#out + 1] = { left, nil, d[1], d[2], d[3], nil, nil, nil, true }
				end
			end
		elseif kind == "text" then
			local c = opt.color or C.value
			local left = (label and label ~= "") and (L .. label .. "|r  ") or ""
			out[#out + 1] = { left .. tostring(value or ""), nil, c[1], c[2], c[3], nil, nil, nil, true }
		end
	end
	return out
end

-- Every registered contribution for this tooltip, by section (Tip.GROUPS) and then Tip.ORDER, as tooltip lines (see
-- Render). Item tooltips get a header over each section, unit tooltips a blank line between two. Pure: no tooltip
-- is touched, so it can be tested and reused.
local function rankOf(order) local g = Tip.GROUPS[Tip.GroupOf(order)]; return g and g[1] or 99 end

-- The short tooltip's rows of a contribution that doesn't write one itself: its lines with a value, and text. Also
-- whether anything was left out.
function Tip.BriefRows(rows)
	local out, dropped = {}, false
	for _, row in ipairs(rows) do
		local kind, value = row[1], row[3]
		if kind == "text" or (kind == "line" and value ~= nil and value ~= "") then
			out[#out + 1] = row
		else
			dropped = true
		end
	end
	return out, dropped
end
Tip.MORE = "Shift: details"

function Tip:Collect(kind, ctx, shift)
	local list = self.contrib[kind]
	if not list or #list == 0 then return {} end
	local brief = kind == "item" and self:GetCompact() and not shift
	ctx.brief = brief
	local sorted = {}
	for i, c in ipairs(list) do sorted[i] = c end
	-- stable: equal orders keep their registration order
	local pos = {}
	for i, c in ipairs(sorted) do pos[c] = i end
	table.sort(sorted, function(a, b)
		local oa, ob = a.order or 100, b.order or 100
		local ra, rb = rankOf(oa), rankOf(ob)
		if ra ~= rb then return ra < rb end
		if oa ~= ob then return oa < ob end
		return pos[a] < pos[b]
	end)
	local H = self.COLOR.header
	local lines, lastGroup, more = {}, nil, false
	local parts, titles = {}, {}
	for _, c in ipairs(sorted) do
		local sink = setmetatable({ rows = {} }, Sink)
		local okAdd, err = true, nil
		if not (brief and c.brief == false) then okAdd, err = pcall(c.add, sink, ctx) end
		if not okAdd then
			local handler = geterrorhandler and geterrorhandler()
			if handler then handler(err) end
		end
		local rows = sink.rows
		if brief and c.brief ~= true then
			local dropped
			rows, dropped = Tip.BriefRows(rows)
			if dropped then more = true end
		end
		if sink.more then more = true end
		local rendered = self:Render(rows, shift)
		if #rendered > 0 then
			local g = Tip.GroupOf(c.order)
			parts[#parts + 1] = { g, rendered }
			if sink.title and not titles[g] then titles[g] = sink.title end
		end
	end
	for _, part in ipairs(parts) do
		local g, rendered = part[1], part[2]
		if brief then
			for _, l in ipairs(rendered) do lines[#lines + 1] = l end
		else
			if g ~= lastGroup then
				local title = kind == "item" and (titles[g] or (Tip.GROUPS[g] and Tip.GROUPS[g][2]))
				if title then
					lines[#lines + 1] = { title, nil, H[1], H[2], H[3], header = true }
				elseif lastGroup then
					lines[#lines + 1] = { " ", nil, 1, 1, 1, gap = true }
				end
			end
			lastGroup = g
			for _, l in ipairs(rendered) do lines[#lines + 1] = l end
		end
	end
	if brief and more and #lines > 0 then
		local S = self.COLOR.stale
		lines[#lines + 1] = { self.MORE, nil, S[1], S[2], S[3], more = true }
	end
	return lines
end

------------------------------------------------------------------------
-- Money in columns
------------------------------------------------------------------------
local UNIT = { Gold = 1, Silver = 2, Copper = 3 }
local COINPART = "^(.-)([%d,]+)|TInterface\\MoneyFrame\\UI%-(%a+)Icon:0:0:2:0|t$"

-- The money a right-column text ends with: its coin parts as { digits, unit } (1 gold, 2 silver, 3 copper), the
-- text before them ("+", "~") and the colour ends after them; nil when the text doesn't end in Tip.Money's coins.
local function moneyParts(text)
	if type(text) ~= "string" then return nil end
	local body, tail = text, ""
	while body:sub(-2) == "|r" do body, tail = body:sub(1, -3), tail .. "|r" end
	local parts, rest = {}, body
	while true do
		local before, digits, name = rest:match(COINPART)
		if not before or not UNIT[name] then break end
		table.insert(parts, 1, { digits, UNIT[name] })
		rest = before
		-- another coin right before, after one space
		local prev = rest:match("^(.-) $")
		if not (prev and prev:match(COINPART)) then break end
		rest = prev
	end
	if #parts == 0 then return nil end
	return parts, rest, tail
end
Tip.MoneyParts = moneyParts

-- An invisible gap w pixels wide (the transparent corner of the copper coin, stretched).
function Tip.Spacer(w)
	w = math.floor((tonumber(w) or 0) + 0.5)
	if w <= 0 then return "" end
	return ("|TInterface\\MoneyFrame\\UI-CopperIcon:1:%d:0:0:16:16:0:1:0:1|t"):format(w)
end

-- Lines up the coins of every price in the right column: silver and copper amounts take two digits' room, and a
-- price that stops at a bigger coin than the others gets the room of the missing coins after it. m = { digit,
-- space, icon }: pixel widths of one digit, a space and a coin. Changes lines in place.
function Tip:AlignMoney(lines, m)
	if type(m) ~= "table" or not m.digit or m.digit <= 0 then return lines end
	local found, smallest = {}, 1
	for i, l in ipairs(lines) do
		local parts, before, tail = moneyParts(l[2])
		if parts then
			found[i] = { parts, before, tail }
			if parts[#parts][2] > smallest then smallest = parts[#parts][2] end
		end
	end
	local coinW = (m.space or 0) + 2 * m.digit + (m.icon or 0)   -- the room of " 39c"
	for i, f in pairs(found) do
		local parts, before, tail = f[1], f[2], f[3]
		local out = {}
		for k, p in ipairs(parts) do
			local pad = (k > 1 and #p[1] == 1) and Tip.Spacer(m.digit) or ""
			out[k] = pad .. p[1] .. COIN[p[2]]
		end
		local missing = smallest - parts[#parts][2]
		lines[i][2] = before .. table.concat(out, " ") .. (missing > 0 and Tip.Spacer(missing * coinW) or "") .. tail
	end
	return lines
end

-- Pixel widths of a digit, a space and a coin in the tooltip's right-column font, measured once per font.
local measureFS
function Tip:Metrics(tooltip)
	local name = tooltip and tooltip.GetName and tooltip:GetName()
	local fs = name and _G[name .. "TextRight2"]
	local font, size, flags
	if fs and fs.GetFont then font, size, flags = fs:GetFont() end
	if not font and GameTooltipText and GameTooltipText.GetFont then font, size, flags = GameTooltipText:GetFont() end
	size = plain(size)
	if not font or type(size) ~= "number" or size <= 0 then return nil end
	self.metrics = self.metrics or {}
	local key = tostring(font) .. ":" .. size .. ":" .. tostring(flags)
	if self.metrics[key] then return self.metrics[key] end
	if not measureFS then
		if not (CreateFrame and UIParent) then return nil end
		local okF, holder = pcall(CreateFrame, "Frame", nil, UIParent)
		if not okF or type(holder) ~= "table" or not holder.CreateFontString then return nil end
		holder:Hide()
		measureFS = holder:CreateFontString(nil, "ARTWORK")
	end
	Tip.widthFont = nil   -- the measuring font changes here: Measurer sets its own again
	if not pcall(measureFS.SetFont, measureFS, font, size, flags or "") then return nil end
	local function width(s) measureFS:SetText(s); return plain(measureFS:GetStringWidth()) or 0 end
	local digit = width("0000000000") / 10
	if digit <= 0 then return nil end
	local m = { digit = digit, space = math.max(0, width("0 0") - width("00")), icon = size }
	self.metrics[key] = m
	return m
end

-- A function that gives a text's width in pixels in the tooltip's line font, or nil when the font can't be read.
-- Widths are remembered per font and text, so hovering the same item again measures nothing.
Tip.widths, Tip.widthCount = {}, 0
function Tip:Measurer(tooltip)
	local name = tooltip and tooltip.GetName and tooltip:GetName()
	local fs = name and _G[name .. "TextLeft2"]
	local font, size, flags
	if fs and fs.GetFont then font, size, flags = fs:GetFont() end
	if not font and GameTooltipText and GameTooltipText.GetFont then font, size, flags = GameTooltipText:GetFont() end
	size = plain(size)
	if not font or type(size) ~= "number" or size <= 0 then return nil end
	local key = tostring(font) .. ":" .. size .. ":" .. tostring(flags)
	if not measureFS then
		if not (CreateFrame and UIParent) then return nil end
		local okF, holder = pcall(CreateFrame, "Frame", nil, UIParent)
		if not okF or type(holder) ~= "table" or not holder.CreateFontString then return nil end
		holder:Hide()
		measureFS = holder:CreateFontString(nil, "ARTWORK")
	end
	if self.widthFont ~= key then
		if not pcall(measureFS.SetFont, measureFS, font, size, flags or "") then return nil end
		self.widthFont = key
	end
	local cache = self.widths[key]
	if not cache then cache = {}; self.widths[key] = cache end
	return function(text)
		local w = cache[text]
		if w then return w end
		if self.widthFont ~= key then
			pcall(measureFS.SetFont, measureFS, font, size, flags or "")
			self.widthFont = key
		end
		measureFS:SetText(text)
		w = plain(measureFS:GetStringWidth()) or 0
		-- a bounded memory: prices change, so old texts are dropped now and then
		self.widthCount = self.widthCount + 1
		if self.widthCount > 4000 then self.widths, self.widthCount = { [key] = {} }, 0; cache = self.widths[key] end
		cache[text] = w
		return w
	end
end

function Tip:Draw(tooltip, lines)
	if #lines == 0 then return end
	local okM, m = pcall(self.Metrics, self, tooltip)
	if okM and m then pcall(self.AlignMoney, self, lines, m) else m = nil end
	local okW, width = pcall(self.Measurer, self, tooltip)
	if not okW then width = nil end
	local indent, maxW, gap = #self.INDENT, self.MAXW, self.GAP
	local C = self.COLOR
	-- a wrapped line keeps its indent as a gap of the same width (spaces at the start of a wrapped line can go)
	local function wrapped(text, r, g, b)
		if m and m.space and text:sub(1, indent) == self.INDENT then
			text = Tip.Spacer(indent * m.space) .. text:sub(indent + 1)
		end
		tooltip:AddLine(text, r, g, b, true)
	end
	if self.settings.spacer then tooltip:AddLine(" ") end
	for _, l in ipairs(lines) do
		if l[2] then
			local left, note = l[1], nil
			if width then
				-- too wide: the note goes on its own wrapped line under it; still too wide: the label too, on the line above
				local scale = l.scale or (l.big and 1.2) or 1
				local rw = width(l[2])
				local function over(text) return (width(text) + gap + rw) * scale > maxW end
				if over(left) and l.base then left, note = l.base, l.note end
				if over(left) then
					wrapped(left, l[3], l[4], l[5])
					left = " "
				end
			end
			tooltip:AddDoubleLine(left, l[2], l[3], l[4], l[5], l[6], l[7], l[8])
			if l.big then pcall(self.Enlarge, self, tooltip) end
			if l.scale then pcall(self.Enlarge, self, tooltip, l.scale) end
			if note then wrapped(self.INDENT .. note, C.detail[1], C.detail[2], C.detail[3]) end
		elseif l[9] then
			wrapped(l[1], l[3], l[4], l[5])
		else
			tooltip:AddLine(l[1], l[3], l[4], l[5], false)
		end
	end
end

-- The tooltip's last line in its title font, or with scale its own font that much bigger. The game reuses its line
-- font strings, so the next time the tooltip is cleared they get their own font back.
function Tip:Enlarge(tooltip, scale)
	local name = tooltip.GetName and tooltip:GetName()
	local n = tooltip.NumLines and tooltip:NumLines()
	local font = _G.GameTooltipHeaderText
	if not name or not n or (not font and not scale) then return end
	tooltip.eluiBig = tooltip.eluiBig or {}
	for _, side in ipairs({ "TextLeft", "TextRight" }) do
		local fs = _G[name .. side .. n]
		if fs and fs.SetFontObject then
			-- the line's own font, remembered once per line: a line enlarged again (the tooltip refreshed without
			-- being cleared) or left enlarged must never grow from its already bigger size (0.36.1: a reused line grew
			-- 7% on every hover until it filled the screen)
			local orig = tooltip.eluiOrig and tooltip.eluiOrig[fs]
			if not orig then
				local obj = fs.GetFontObject and fs:GetFontObject() or _G.GameTooltipText
				local file, size, flags
				if obj and obj.GetFont then file, size, flags = obj:GetFont() end
				if not file then file, size, flags = fs:GetFont() end
				orig = { obj = obj, file = file, size = size, flags = flags or "" }
				tooltip.eluiOrig = tooltip.eluiOrig or {}
				tooltip.eluiOrig[fs] = orig
			end
			tooltip.eluiBig[#tooltip.eluiBig + 1] = fs
			if scale then
				if orig.file and orig.size then fs:SetFont(orig.file, orig.size * scale, orig.flags) end
			else
				fs:SetFontObject(font)
			end
		end
	end
	if not tooltip.eluiBigHooked and tooltip.HookScript then
		tooltip.eluiBigHooked = true
		tooltip:HookScript("OnTooltipCleared", function(tt)
			local list = tt.eluiBig
			if not list then return end
			tt.eluiBig = nil
			for _, fs in ipairs(list) do
				local o = tt.eluiOrig and tt.eluiOrig[fs]
				if o then
					if o.obj then pcall(fs.SetFontObject, fs, o.obj) end
					if o.file and o.size then pcall(fs.SetFont, fs, o.file, o.size, o.flags) end
				end
			end
		end)
	end
end

-- The item and unit a tooltip shows, as plain values (nil when the game hid them).
local function itemContext(tooltip, data)
	local ctx = { tooltip = tooltip, data = data, kind = "item" }
	local id = type(data) == "table" and plain(data.id) or nil
	ctx.id = type(id) == "number" and id or nil
	local link = type(data) == "table" and plain(data.hyperlink) or nil
	if not link and tooltip.GetItem then
		local okItem, _, l = pcall(tooltip.GetItem, tooltip)
		link = okItem and plain(l) or nil
	end
	ctx.link = type(link) == "string" and link or nil
	return ctx
end

local function unitContext(tooltip, data)
	local ctx = { tooltip = tooltip, data = data, kind = "unit" }
	ctx.guid = type(data) == "table" and plain(data.guid) or nil
	if tooltip.GetUnit then
		local okUnit, _, unit = pcall(tooltip.GetUnit, tooltip)
		ctx.unit = okUnit and plain(unit) or nil
	end
	return ctx
end

-- Item lines kept per tooltip for CACHE_SECS (EverlookTooltip 7): the game rebuilds a hovered bag slot's tooltip 5
-- times a second. The key holds everything the lines depend on that can change while hovering: the item, Shift,
-- Ctrl (the hovered stack's price), the owner and the settings.
Tip.CACHE_SECS = 2
local function clock() return (GetTime and GetTime()) or (time and time()) or 0 end
local function ctrlDown() return IsControlKeyDown and IsControlKeyDown() and true or false end
local function copyLines(lines)
	local out = {}
	for i, l in ipairs(lines) do
		local c = {}
		for k, v in pairs(l) do c[k] = v end
		out[i] = c
	end
	return out
end
function Tip:ItemLines(tooltip, data, shift)
	local ctx = itemContext(tooltip, data)
	local item = ctx.link or ctx.id
	if not item then return self:Collect("item", ctx, shift) end
	local owner
	if tooltip.GetOwner then
		local okO, o = pcall(tooltip.GetOwner, tooltip)
		owner = okO and o or nil
	end
	local key = table.concat({ tostring(item), tostring(shift), tostring(ctrlDown()), tostring(owner),
		tostring(self:GetCompact()), tostring(self.settings.detail), tostring(#self.contrib.item) }, "\31")
	self.cache = self.cache or setmetatable({}, { __mode = "k" })
	local c = self.cache[tooltip]
	local now = clock()
	if c and c.key == key and now - c.at < self.CACHE_SECS then return copyLines(c.lines) end
	local lines = self:Collect("item", ctx, shift)
	self.cache[tooltip] = { key = key, at = now, lines = copyLines(lines) }
	return lines
end
-- Drop the kept lines (an addon's data or settings changed and the tooltip should show it at once).
function Tip:Forget() self.cache = nil end

function Tip:Run(kind, tooltip, data)
	if not tooltip or (tooltip.IsForbidden and tooltip:IsForbidden()) then return end
	local list = self.contrib[kind]
	if not list or #list == 0 then return end
	local shift = shiftDown()
	if kind == "item" then
		tooltip.eluiShift = shift
		self:Draw(tooltip, self:ItemLines(tooltip, data, shift))
		return
	end
	self:Draw(tooltip, self:Collect(kind, unitContext(tooltip, data), shift))
end

-- Shift pressed or let go over an item tooltip we drew with the other state: redraw it (short <-> details). Bag slots
-- redraw by themselves within 0.2 s; links, loot and other addons' rows need this.
Tip.REDRAW = { "GameTooltip", "ItemRefTooltip" }
function Tip:OnModifier(key)
	if key ~= "LSHIFT" and key ~= "RSHIFT" then return end
	local shift = shiftDown()
	for _, name in ipairs(self.REDRAW) do
		local t = _G[name]
		if type(t) == "table" and t.eluiShift ~= nil and t.eluiShift ~= shift and t.IsShown and t:IsShown()
			and t.RefreshData and not (t.IsForbidden and t:IsForbidden()) then
			local okI, _, link = pcall(t.GetItem, t)
			if okI and link then
				t.eluiShift = shift
				pcall(t.RefreshData, t)
			end
		end
	end
end

------------------------------------------------------------------------
-- Solid background
------------------------------------------------------------------------
-- Addons that draw their own tooltip look: with one of them loaded the background is theirs.
Tip.SKINS = { "TipTac", "TinyTooltip", "TinyTooltip-Reforged", "ElvUI", "Tukui", "GW2_UI", "NDui", "KkthnxUI",
	"Aurora", "AuroraClassic", "RealUI", "SpartanUI", "LUI", "ShestakUI", "Skinner", "FreebTip", "CowTip", "TipTop",
	"TooltipsPlus", "BetterTooltips", "SuperVillain" }
-- The game's item and unit tooltips (the compare tooltips too, so they look the same side by side).
Tip.TOOLTIPS = { "GameTooltip", "ItemRefTooltip", "ShoppingTooltip1", "ShoppingTooltip2", "ItemRefShoppingTooltip1",
	"ItemRefShoppingTooltip2" }

local function addonLoaded(name)
	local f = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
	if not f then return false end
	local okL, loaded = pcall(f, name)
	return okL and plain(loaded) and true or false
end

-- The name of a loaded tooltip or UI skin addon, or nil. Asked again until the player is in the world, then kept.
function Tip:OtherSkin()
	if self.skinChecked then return self.skin end
	local found
	for _, name in ipairs(self.SKINS) do
		if addonLoaded(name) then found = name; break end
	end
	if IsLoggedIn and IsLoggedIn() then self.skinChecked = true end
	self.skin = found
	return found
end

-- on: true (default) or false. at: when the player chose it (time()); a choice older than the one in effect is
-- ignored, so the newest choice made in any of our addons wins, whatever order they load in.
function Tip:SetSolid(on, at)
	at = tonumber(at) or 0
	if at < (self.settings.solidAt or 0) then return end
	self.settings.solid = on ~= false
	self.settings.solidAt = at
	self:RefreshSolid()
end
function Tip:GetSolid() return self.settings.solid ~= false end

-- Puts the opaque layer under a tooltip's own background (same frame, lowest sublevel), or hides it.
function Tip:ApplySolid(tooltip)
	if type(tooltip) ~= "table" or (tooltip.IsForbidden and tooltip:IsForbidden()) then return end
	local layer = tooltip.EverlookSolid
	if not (self:GetSolid() and not self:OtherSkin()) then
		if layer then layer:Hide() end
		return
	end
	if not layer then
		local host = tooltip.NineSlice or tooltip
		if not host.CreateTexture then return end
		layer = host:CreateTexture(nil, "BACKGROUND", nil, -8)
		local center = tooltip.NineSlice and tooltip.NineSlice.Center
		if center then
			layer:SetAllPoints(center)
		else
			layer:SetPoint("TOPLEFT", tooltip, "TOPLEFT", 3, -3)
			layer:SetPoint("BOTTOMRIGHT", tooltip, "BOTTOMRIGHT", -3, 3)
		end
		tooltip.EverlookSolid = layer
	end
	local c = self.COLOR.bg
	layer:SetColorTexture(c[1], c[2], c[3], 1)
	layer:Show()
end

function Tip:RefreshSolid()
	for _, name in ipairs(self.TOOLTIPS) do
		local t = _G[name]
		if type(t) == "table" then pcall(self.ApplySolid, self, t) end
	end
end

-- For an addon's settings window (EverlookUI app): the "Solid tooltip background" switch, key "tipsolid". store()
-- returns the addon's saved table, where the choice is kept (tipSolid, tipSolidAt); Tip:LoadSolid(saved) at load.
function Tip:SolidSetting(app, store)
	if not (app and app.Setting) then return end
	app:Setting({
		key = "tipsolid", type = "bool", label = "Solid tooltip background", default = true,
		desc = "Item and unit tooltips get an opaque background, so nothing shows through them. Shared by every "
			.. "EverlookDB addon; left alone when a tooltip skin addon (TipTac, ElvUI and the like) is loaded.",
		keywords = { "tooltip", "opacity", "opaque", "transparent", "see-through", "background", "solid", "alpha" },
		get = function() return Tip:GetSolid() end,
		set = function(v)
			-- what the player picks now always applies (the clock can't make it older than the choice in effect)
			local at = math.max(time and time() or 0, Tip.settings.solidAt or 0)
			local s = store and store()
			if type(s) == "table" then s.tipSolid = v and true or false; s.tipSolidAt = at end
			Tip:SetSolid(v and true or false, at)
		end,
	})
end
function Tip:LoadSolid(saved)
	if type(saved) == "table" and saved.tipSolid ~= nil then self:SetSolid(saved.tipSolid, saved.tipSolidAt or 0) end
end

-- One hook per tooltip type, whichever copy loads first; it always calls the newest Run.
Tip.hooked = Tip.hooked or {}
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
	for kind, typ in pairs({ item = Enum.TooltipDataType.Item, unit = Enum.TooltipDataType.Unit }) do
		if typ ~= nil and not Tip.hooked[kind] then
			Tip.hooked[kind] = true
			TooltipDataProcessor.AddTooltipPostCall(typ, function(tooltip, data) Tip:Run(kind, tooltip, data) end)
		end
	end
end
if not Tip.hooked.modifier and CreateFrame then
	local okF, f = pcall(CreateFrame, "Frame")
	if okF and type(f) == "table" and f.RegisterEvent then
		Tip.hooked.modifier = true
		pcall(f.RegisterEvent, f, "MODIFIER_STATE_CHANGED")
		f:SetScript("OnEvent", function(_, _, key) pcall(Tip.OnModifier, Tip, key) end)
	end
end
-- The solid background, each time one of the game's tooltips shows.
Tip.hooked.solid = Tip.hooked.solid or {}
for _, name in ipairs(Tip.TOOLTIPS) do
	local t = _G[name]
	if type(t) == "table" and t.HookScript and not Tip.hooked.solid[name] then
		Tip.hooked.solid[name] = true
		pcall(t.HookScript, t, "OnShow", function(self) Tip:ApplySolid(self) end)
	end
end
