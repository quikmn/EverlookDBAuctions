-- EverlookDB Auctions: a short tour of the auction house, once. The first time you open the auction house with the
-- addon (and once for everyone who had it before the tour came), a small card points at three things in turn:
--   1  Quick sell     its place in the menu (the main window sits inside the auction house): sell anything from
--                     your bags, priced just under the cheapest auction
--   2  Your prices    the bar along the bottom: how old the prices are; they update by themselves
--   3  Deals          the bar's "4 deals" (or where it shows up when there are any)
-- Each step lights the real control and sits beside it (under the auction house; Quick sell's beside the menu), with Next and
-- Skip tour; Escape closes it. It never takes clicks from the auction house, never takes the keyboard from a text box
-- and never moves or closes anything. Once it has shown, it stays away for good; the General page's "Show the
-- auction house tour again" and /eah tour bring it back.
local _, ns = ...

local Tour = {}
ns.tour = Tour

Tour.VERSION = 1      -- raise to show a new tour once more to everyone
Tour.WAIT, Tour.TRIES = 1.5, 30

local function db() return ns.db and ns.db() or nil end
local function ahShown() return _G.AuctionHouseFrame and AuctionHouseFrame:IsShown() and true or false end

---------------------------------------------------------------------------------------------------------------------
-- The state (no frames: the tests run these offline). EverlookAuctionsDB.tourSeen = the version last shown.

function Tour.shouldShow(d)
  if type(d) ~= "table" then return false end
  return (tonumber(d.tourSeen) or 0) < Tour.VERSION
end

function Tour.markSeen(d)
  if type(d) == "table" then d.tourSeen = Tour.VERSION end
end

function Tour.reset(d)
  if type(d) == "table" then d.tourSeen = nil end
end

-- The steps for what is on screen: has = { sell = Quick sell is in the menu, bar = the price bar is there,
-- deals = the bar's "4 deals" text when it shows, else nil }. Each { id, title, text, target = "sell" | "bar" |
-- "deals" }. A step whose control isn't there is left out.
function Tour.steps(has)
  has = has or {}
  local out = {}
  if has.sell then
    out[#out + 1] = { id = "sell", target = "sell", title = "Quick sell",
      text = "Sell anything from your bags, here in the menu. Pick an item and its price is set just under the cheapest auction. Then one click on Post." }
  end
  if has.bar then
    out[#out + 1] = { id = "prices", target = "bar", title = "Your prices",
      text = "This bar shows how old your prices are. They update by themselves when you open the auction house, and every 30 minutes while it's open." }
    if has.deals then
      out[#out + 1] = { id = "deals", target = "deals", title = "Deals",
        text = ("Bargains in your prices: under the usual price, below what a vendor pays, worth more disenchanted. Click \"%s\" to see them."):format(has.deals) }
    else
      out[#out + 1] = { id = "deals", target = "bar", title = "Deals",
        text = "When your prices have bargains, \"4 deals\" shows up on this bar. Click it to see them: under the usual price, below what a vendor pays, worth more disenchanted." }
    end
  end
  return out
end

---------------------------------------------------------------------------------------------------------------------
-- The card and the light around the control

local card, glow
Tour.steps_, Tour.at = nil, 0

-- Quick sell in the menu of the main window, while it sits inside the auction house (AHDock.lua).
local function sellButton()
  local D, a = ns.ahDock, ns.app
  if not (D and D.isDocked() and a and a.window and a.window.navButtons) then return nil end
  return a.window.navButtons.quicksell
end

local function targetOf(step)
  local bar = rawget(_G, "EverlookAuctionsBar")
  if step.target == "sell" then return sellButton() end
  if step.target == "deals" then return bar and bar.deals end
  return bar
end

-- What is on screen now, for Tour.steps.
function Tour.has()
  local tab = sellButton()
  local bar = rawget(_G, "EverlookAuctionsBar")
  local deals = bar and bar.deals
  return {
    sell = tab ~= nil and tab:IsVisible() and true or false,
    bar = bar ~= nil and bar:IsVisible() and true or false,
    deals = deals and deals:IsVisible() and (deals:GetText() or "") ~= "" and deals:GetText() or nil,
  }
end

local function makeGlow(ah)
  local UI, T = ns.UI, ns.T
  local g = CreateFrame("Frame", nil, ah)
  g:EnableMouse(false)
  local EUI = UI and rawget(UI, "EUI")
  local c = T.info
  if EUI and EUI.Util and EUI.Util.RoundOutline then
    g.ring = EUI.Util.RoundOutline(g, 6, "OVERLAY")
    g.ring:SetAllPoints(g)
    g.ring:SetVertexColor(c[1], c[2], c[3], 1)
    g.ring2 = EUI.Util.RoundOutline(g, 6, "OVERLAY")
    g.ring2:SetPoint("TOPLEFT", g, "TOPLEFT", 1, -1)
    g.ring2:SetPoint("BOTTOMRIGHT", g, "BOTTOMRIGHT", -1, 1)
    g.ring2:SetVertexColor(c[1], c[2], c[3], 0.7)
  else
    for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
      local t = g:CreateTexture(nil, "OVERLAY")
      t:SetColorTexture(c[1], c[2], c[3], 1)
      if side == "TOP" or side == "BOTTOM" then
        t:SetPoint(side .. "LEFT"); t:SetPoint(side .. "RIGHT"); t:SetHeight(2)
      else
        t:SetPoint("TOP" .. side); t:SetPoint("BOTTOM" .. side); t:SetWidth(2)
      end
    end
  end
  -- a slow, quiet pulse
  local t = 0
  g:SetScript("OnUpdate", function(self, dt)
    t = (t + dt) % 2
    self:SetAlpha(0.65 + 0.35 * math.abs(1 - t))
  end)
  g:Hide()
  return g
end

local W = 300
local function makeCard(ah)
  local UI, T = ns.UI, ns.T
  local f = UI.own(CreateFrame("Frame", "EverlookAuctionsTour", ah))
  f:SetWidth(W)
  f:SetFrameLevel((ah:GetFrameLevel() or 1) + 300)
  if f.SetClampedToScreen then f:SetClampedToScreen(true) end
  f.edbRadius = 6
  UI.panel(f, T.surface, T.edge)
  f:EnableMouse(true)   -- its own buttons; it sits beside the auction house, never over it
  -- the blue line along the top, like the main window's
  f.accent = f:CreateTexture(nil, "ARTWORK")
  f.accent:SetPoint("TOPLEFT", 6, -1)
  f.accent:SetPoint("TOPRIGHT", -6, -1)
  f.accent:SetHeight(2)
  f.accent:SetColorTexture(T.info[1], T.info[2], T.info[3], 1)
  -- the arrow towards the control
  f.arrow = f:CreateTexture(nil, "ARTWORK")
  f.arrow:SetSize(14, 14)
  local EUI = rawget(UI, "EUI")
  if EUI and EUI.SetIcon and EUI.SetIcon(f.arrow, "chevron") then
    if f.arrow.SetRotation then f.arrow:SetRotation(math.pi) end   -- the chevron points down; turned, it points up
    f.arrow:SetVertexColor(T.info[1], T.info[2], T.info[3], 1)
  else
    f.arrow:SetColorTexture(T.info[1], T.info[2], T.info[3], 1)
    f.arrow:SetSize(10, 4)
  end

  f.step = UI.text(f, "mute")
  f.step:SetPoint("TOPRIGHT", -14, -12)
  f.title = UI.text(f, "body")
  f.title:SetPoint("TOPLEFT", 14, -12)
  f.title:SetPoint("RIGHT", f.step, "LEFT", -8, 0)
  f.title:SetTextColor(T.text[1], T.text[2], T.text[3])
  f.body = UI.text(f, "dim")
  f.body:SetPoint("TOPLEFT", 14, -34)
  f.body:SetWidth(W - 28)
  f.body:SetWordWrap(true)
  f.body:SetJustifyV("TOP")

  -- Next is plain: the auction house's own gold button (Post, Search...) stays the one main action on screen
  f.next = UI.button(f, "Next", 76, 22)
  f.next:SetPoint("BOTTOMRIGHT", -12, 12)
  f.next:SetScript("OnClick", function() Tour.next() end)
  f.skip = UI.button(f, "Skip tour", 84, 22, "quiet")
  f.skip:SetPoint("RIGHT", f.next, "LEFT", -6, 0)
  f.skip:SetScript("OnClick", function() Tour.stop() end)
  UI.tip(f.skip, "Skip tour", "It won't show again. General settings or /eah tour bring it back.")

  -- Escape closes it, and only it (other keys go on to the game; a text box keeps its keys)
  local EUIlib = LibStub and LibStub("EverlookUI-1", true)
  if EUIlib and EUIlib.CloseOnEscape then
    EUIlib.CloseOnEscape(f)
  end
  f:SetScript("OnHide", function() Tour.stop() end)
  f:Hide()
  return f
end

local function place(step)
  local target = targetOf(step)
  local ah = _G.AuctionHouseFrame
  if not (target and ah) then return false end
  card:ClearAllPoints()
  card.arrow:ClearAllPoints()
  if step.target == "sell" then
    -- beside the menu's Quick sell, the arrow pointing left at it
    card:SetPoint("TOPLEFT", target, "TOPRIGHT", 18, 12)
    card.arrow:SetPoint("RIGHT", card, "TOPLEFT", -1, -24)
    if card.arrow.SetRotation then card.arrow:SetRotation(-math.pi / 2) end
  else
    if card.arrow.SetRotation then card.arrow:SetRotation(math.pi) end
    -- under the auction house, right-aligned with the bar, clear of the tabs below it
    card:SetPoint("TOPRIGHT", ah, "BOTTOMRIGHT", 0, -44)
    card.arrow:SetPoint("BOTTOM", card, "TOPRIGHT", step.target == "deals" and -60 or -140, 1)
  end
  glow:ClearAllPoints()
  glow:SetPoint("TOPLEFT", target, "TOPLEFT", -3, 3)
  glow:SetPoint("BOTTOMRIGHT", target, "BOTTOMRIGHT", 3, -3)
  glow:SetFrameLevel((target:GetFrameLevel() or 1) + 20)
  glow:Show()
  return true
end

local function render()
  local steps = Tour.steps_
  local step = steps and steps[Tour.at]
  if not step then Tour.stop(); return end
  card.step:SetText(("%d of %d"):format(Tour.at, #steps))
  card.title:SetText(step.title)
  local text = step.text
  if Tour.at == #steps then text = text .. "\n\n|cff8d94a3See this again any time: /eah tour|r" end
  card.body:SetText(text)
  card.next:SetText(Tour.at == #steps and "Done" or "Next")
  local h = card.body:GetStringHeight() or 40
  card:SetHeight(math.floor(34 + h + 14 + 22 + 12 + 0.5))
  if not place(step) then Tour.next(); return end
  card:Show()
end

-- Starts the tour now (the auction house open). True when it showed. Marks it seen at once: it shows once.
function Tour.start()
  if not ahShown() or not ns.UI then return false end
  local steps = Tour.steps(Tour.has())
  if #steps == 0 then return false end
  local ah = _G.AuctionHouseFrame
  card = card or makeCard(ah)
  glow = glow or makeGlow(ah)
  Tour.markSeen(db())
  Tour.steps_, Tour.at = steps, 1
  Tour.running = true
  render()
  return true
end

function Tour.next()
  if not Tour.running then return end
  Tour.at = Tour.at + 1
  if Tour.at > #(Tour.steps_ or {}) then Tour.stop(); return end
  render()
end

function Tour.stop()
  Tour.running = false
  Tour.steps_, Tour.at = nil, 0
  if glow then glow:Hide() end
  if card and card:IsShown() then card:Hide() end
end

---------------------------------------------------------------------------------------------------------------------
-- When it shows: a moment after the auction house opens, once nothing else is asking (the spec question of Gear
-- upgrades, a Blizzard popup) and the tab and the bar are there. Tried again every couple of seconds for a minute.

local tries, pending = 0, false
local function busy()
  local ask = rawget(_G, "EverlookAuctionsUpgradesAsk")
  if ask and ask:IsShown() then return true end
  if InCombatLockdown and InCombatLockdown() then return true end
  for i = 1, 4 do
    local p = rawget(_G, "StaticPopup" .. i)
    if p and p:IsShown() then return true end
  end
  return false
end

function Tour.try()
  pending = false
  if Tour.running or not ahShown() or not Tour.shouldShow(db()) then return false end
  local has = Tour.has()
  if busy() or not (has.sell and has.bar) then
    tries = tries + 1
    if tries < Tour.TRIES and C_Timer then
      pending = true
      C_Timer.After(2, Tour.try)
    end
    return false
  end
  return Tour.start()
end

-- /eah tour (and the setting): now at the auction house, else the next time it opens.
function Tour.again()
  Tour.reset(db())
  if ahShown() then
    tries = 0
    if Tour.try() then return "now" end
  end
  return "later"
end

function Tour.settingsFor(app)
  app:Setting({ key = "tour", type = "bool", label = "Show the auction house tour again (three short steps)",
    chatLabel = "Auction house tour", keywords = { "tour", "help", "intro", "introduction", "guide", "tips", "first", "start", "new" },
    desc = "On: it shows the next time you open the auction house (at once if it's open). It points at Quick sell, your prices and Deals.",
    get = function() return Tour.shouldShow(db()) end,
    set = function(v)
      if v then Tour.reset(db()) else Tour.markSeen(db()); Tour.stop() end
    end,
    after = function(v) if v and ahShown() and C_Timer then C_Timer.After(0.2, function() tries = 0; Tour.try() end) end end })
  app:Command("tour", "tour [off]", "a short tour of the auction house: Quick sell, your prices, Deals", function(rest)
    rest = tostring(rest or ""):lower():match("^%s*(.-)%s*$")
    if rest == "off" or rest == "no" or rest == "false" then
      Tour.markSeen(db())
      Tour.stop()
      if ns.say then ns.say("the auction house tour won't show.") end
      return
    end
    local when = Tour.again()
    if when ~= "now" and ns.say then ns.say("the tour shows the next time you open the auction house.") end
  end, { "intro" })
end

if CreateFrame then
  local ev = CreateFrame("Frame")
  for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" }) do pcall(ev.RegisterEvent, ev, e) end
  ev:SetScript("OnEvent", function(_, e)
    if e == "AUCTION_HOUSE_CLOSED" then
      Tour.stop()
      return
    end
    tries = 0
    if not pending and Tour.shouldShow(db()) and C_Timer then
      pending = true
      C_Timer.After(Tour.WAIT, Tour.try)
    end
  end)
end
