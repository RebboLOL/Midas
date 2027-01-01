-- Midas Live Snipe
-- Author: Rebo
--
-- Watches items at the auction house against a buy limit and a sell limit,
-- several at a time. While a snipe runs the module asks the auction house for
-- its item again every few seconds and compares the answer with the limits.
-- It never buys or posts by itself: every purchase and every post is one press
-- of the player on an action button. The dock's button stays at one place and
-- changes its function with the market (BUY / SELL / watching); each terminal on
-- the Live Snipe tab carries a button of its own.
--
-- A commodity purchase is two calls to the game: ask for the price, then buy at
-- it. The one press on BUY covers both - the second goes out by itself only as
-- the answer to that press, once, and only if the price is no higher than the
-- list showed. Settings > Confirm before buying asks for a second press.
--
-- Speed comes first: an armed BUY and a purchase under way go before every
-- other question, and the offer books are drawn a moment after the buttons.
--
-- A snipe ends when the auction house closes and with Stop. The player's own
-- searches only make the snipes wait a moment.
--
-- The module ships switched off (MidasSnipeDB.enabled): until the player
-- switches it on it puts no hook on the auction house and listens to nothing.
--
-- Module of Midas (MidasAPI.RegisterModule): a tab in the Midas window
-- (Page.lua), settings, help, /midas snipe and a row in the item menu. The
-- dock at the auction house is a frame of this addon; it looks for a free
-- place of its own and never lies on Midas' Scan button or docks.
-- Midas missing, too old, or without modules: stay quiet
if not (MidasAPI and MidasAPI.Has and MidasAPI.Has("modules")) then return end

local ADDON, S = ...
local L = S.Logic
local AH = C_AuctionHouse
-- the classic auction house has no item lists of this kind
if type(AH) ~= "table" or not (AH.SendSearchQuery and AH.GetCommoditySearchResultInfo) then return end

local floor, max, min = math.floor, math.max, math.min

local TICK = 0.2            -- seconds between two looks at the clock
local ANSWER_WAIT = 6       -- an unanswered search counts as lost after this
local QUOTE_WAIT = 4        -- seconds to wait for the price of a commodity purchase
local CONFIRM_HOLD = 8      -- a confirmed price is offered this long
local BARE_LOOKS = 3        -- so many answers in a row without another offer make a market empty
local BARE_TIME = 10        -- over at least this many seconds
local BARE_SEEN = 30        -- and this many when other offers were there before
local ACT_WAIT = 4          -- seconds to wait for the answer to a purchase or a post
local MISS_SHOW = 8         -- seconds the button names a purchase that did not happen
local MAX_ROWS = 60         -- rows read per list (cheapest first)
local DOCK_W, DOCK_H = 786, 96   -- the dock: a flat strip as wide as Midas' sell helper
local LIST_H = 144          -- the list of opportunities below it
local SELL_ZONE = 94        -- below the auction house: its tab row and Midas' sell helper
local SIDE_ZONE = 740       -- right of it: Midas' offer book and price chart
local LOG_MAX = 400         -- entries kept for the tab's sums of a day and a week
local FIND_CHECK = 12       -- items the finder's net holds in its first round
local FIND_GROW = 8         -- items the net takes on with every further round
local FIND_NET = 150        -- and the most it holds
local FIND_GAP = 0.6        -- seconds between two questions of the finder
local FIND_ROWS = 10        -- opportunities listed
local FIND_MIN_LISTED = 40  -- a common item: at least this many units of other sellers
local FIND_MIN_REF = 50     -- and a market level of at least this (copper)
local FIND_WAIT = 5         -- seconds to wait for one candidate's list

local MAX_SLOTS = 12        -- terminals on the tab, and so snipes at a time
local HOT_HOLD = 10         -- seconds an armed BUY keeps the other questions back
local QUIET = 1.5           -- seconds the snipes wait after a search of the player
local BOOK_DELAY = 0.25     -- the offer books follow the buttons by this
local FOCUS_HOLD = 6        -- seconds an item has the line to itself after its price triggered
local FOCUS_GAP = 0.25      -- seconds between two looks at it while it waits for the next offer
local FOCUS_ARMED = 1       -- and while its button waits for the press: the press finds the line free
local FOCUS_WAIT = 2        -- a look at it that stays unanswered is asked again after this (the first time: A.RETRY)
-- Automatic limits (one table: the file is near the game's limit of local names)
local A = {
  TRAIL = 60,       -- seconds the automatic limits take to follow a market that moved
  MIN_UNITS = 10,   -- a market with fewer units of others names no price level of its own
  RETRY = 0.8,      -- the first look that stays unanswered is asked again after this: the one right
                    -- after a failed purchase mostly gets no answer
  AFTER = 10,       -- seconds an item is watched closely once its bait was seen last
  MISSES = 3,       -- offers missed in a row that make an item hand its focus on
  REST = 4,         -- and for this long at least, until every other snipe was asked for
  -- the game takes 100 searches a minute (its own documentation), whoever asks
  asked = {},       -- when the last ones went out, those of others as well
  PACE = 88,        -- the most a round of the snipes uses in a minute
  FREE = 45,        -- up to here a round is not slowed down
  PACE_HOT = 98,    -- the most with an item in focus
  PACE_FIND = 70,   -- the finder leaves room for the snipes ...
  FIND_SHARE = 6,   -- ... but gets a question every so many seconds next to many of them
  CHECK = 60,       -- the most units a price check asks for
  BATCH = 10,       -- it reckons with so many cheap ones
  KNOWN = 5,        -- seconds the offers above the limit are good for that
  LEFT = 2.5,       -- seconds the rest named by a refused price stays on the button
  CALM = 0.5,       -- an armed button keeps the line free this much longer: the press comes now
  SETTLE = 1.5,     -- seconds after a failed purchase without a price check, unless a fresh list is in
  TROUBLE = 0.8,    -- seconds a price may still come after the game dropped a request
  GLANCE = 0.2,     -- the button's rest when it turns from watching to another item's BUY
  DOUBT = 10,       -- an unanswered price question may still be answered this long
  BRIEF = 4,        -- one that perhaps was answered already: this long
  asks = {},        -- those questions: { qty, from, till }
  pays = {},        -- purchases whose gold has not left yet: { r, p, reserve, till, won }
  TRIES = 300,      -- attempts kept for /midas snipe stats
}

local ahOpen = false
local cand                  -- { id, key }: the item last opened in the auction house
local runs = {}             -- the running snipes, in the order they were started
local ticker                -- one clock for all of them
local quietUntil = 0        -- no question to the auction house before this
local notes = {}            -- per item: why its snipe is off
local own = false           -- true while the module sends a search of its own
local panel
local stats = { bought = 0, spent = 0, posted = 0 }
local stopNote              -- what the dock says while nothing runs
local finder = { phase = "idle", found = {} }   -- the opportunity search
local flyout
local active = false        -- the master switch (MidasSnipeDB.enabled) as it stands
local LEAD_GUARD = 0.35    -- seconds the dock's button rests after it turned to another item
local lead, leadId, leadAt = nil, nil, nil   -- the snipe the one action button serves, its item, when it changed
local typing = 0            -- fields of the dock that hold the cursor
local watchChecked = false  -- the saved list of terminals was looked through

-- the version comes from the toc, which is written with the release
local VERSION = "?"
do
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  if type(get) == "function" then
    local ok, v = pcall(get, ADDON, "Version")
    if ok and type(v) == "string" and v ~= "" then VERSION = v end
  end
end

local redraw, stop, findStop, redrawFinder, placePanel, tick

-- the tab in the Midas window shows what happens here
local function changed()
  if S.Page and S.Page.Changed then S.Page.Changed() end
  if A.way then A.way.sync() end
end

-- ===== saved data ============================================================
-- MidasSnipeDB is loaded after this file has run: read it in callbacks only
-- enabled: the module ships switched off (Settings > Live Snipe switches it on)
local DEF = { enabled = false, interval = 3, duration = 2, sound = true, budget = 0, baitPct = 40, auto = true, wheel = false,
              autoPct = 30, autoBase = "market", autoSell = "wall", guard = true, range = "all" }
local function db()
  if type(MidasSnipeDB) ~= "table" then MidasSnipeDB = {} end
  local d = MidasSnipeDB
  if type(d.items) ~= "table" then d.items = {} end
  if type(d.log) ~= "table" then d.log = {} end
  if type(d.sum) ~= "table" then d.sum = {} end
  -- the terminals of the tab: item ids, each one once
  if type(d.watch) ~= "table" then d.watch = {}; watchChecked = true end
  if not watchChecked then
    watchChecked = true
    local seen, list = {}, {}
    for _, v in ipairs(d.watch) do
      if type(v) == "number" and not seen[v] and #list < MAX_SLOTS then
        seen[v] = true
        list[#list + 1] = v
      end
    end
    d.watch = list
  end
  -- Long was the preset until 1.4.10 and stands in every record, chosen or not:
  -- it goes to the new preset once (a deposit grows with the duration)
  if not d.durSet then
    d.durSet = true
    if d.duration == 3 then d.duration = DEF.duration end
  end
  -- the dock's own place is an offset from the auction house window (0.2.0)
  if type(d.pos) == "table" and (type(d.pos[1]) ~= "number" or type(d.pos[2]) ~= "number") then d.pos = nil end
  for k, v in pairs(DEF) do
    if d[k] == nil then d[k] = v end
  end
  d.shown = nil   -- 0.1.0 let the x switch the panel off for good
  return d
end

-- The alert: one of the game's own sounds, by sound kit id (the name in
-- SOUNDKIT wins where the client has it). The first entry is the default and
-- the sound of every version before the choice existed.
local SOUNDS = {
  { key = "warning", label = "Warning", kit = "RAID_WARNING", id = 8959 },
  { key = "ready", label = "Ready check", kit = "READY_CHECK", id = 8960 },
  { key = "alarm", label = "Alarm", kit = "ALARM_CLOCK_WARNING_3", id = 12889 },
  { key = "horn", label = "Horn", kit = "PVP_THROUGH_QUEUE", id = 8459 },
  { key = "coins", label = "Coins", kit = "LOOT_WINDOW_COIN_SOUND", id = 120 },
}
local function soundPick(key)
  for _, s in ipairs(SOUNDS) do
    if s.key == key then return s end
  end
  return SOUNDS[1]
end
-- force: the preview of the Settings choice plays with the alert switched off too
local function alert(force)
  local d = db()
  if not PlaySound or not (force or d.sound) then return end
  local s = soundPick(d.soundPick)
  pcall(PlaySound, (SOUNDKIT and SOUNDKIT[s.kit]) or s.id, "Master")
end

-- The record (log and sums) belongs to an auction house: each realm and
-- faction keeps its own in MidasSnipeDB.markets["<realm> <faction>"], so the
-- tab and the live log show what happened where the character stands.
-- Records from before this split carried no market: the first auction house
-- seen takes them over. Without a market from Midas the old place serves.
local function marketKey()
  if not MidasAPI.GetMarket then return nil end
  local ok, mk = pcall(MidasAPI.GetMarket)
  if not ok or type(mk) ~= "table" or type(mk.realm) ~= "string" or mk.realm == "" then return nil end
  if type(mk.faction) == "string" and mk.faction ~= "" then return mk.realm .. " " .. mk.faction end
  return mk.realm
end

local function book()
  local d = db()
  local key = marketKey()
  if not key then return d end
  if type(d.markets) ~= "table" then d.markets = {} end
  local m = d.markets[key]
  if type(m) ~= "table" then
    m = {}
    if not d.split then
      m.log, m.sum, m.days, m.sales = d.log, d.sum, d.days, d.sales
      d.log, d.sum, d.days, d.sales = {}, {}, nil, nil
    end
    d.markets[key] = m
  end
  d.split = true
  if type(m.log) ~= "table" then m.log = {} end
  if type(m.sum) ~= "table" then m.sum = {} end
  return m
end

local function limits(id)
  local e = id and db().items[id]
  return (e and e.buy) or 0, (e and e.sell) or 0
end

local function setLimit(id, field, copper)
  local items = db().items
  local e = items[id] or {}
  e[field] = (copper and copper > 0) and copper or nil
  items[id] = (e.buy or e.sell or e.auto or e.lot or e.most or e.least) and e or nil
end

-- the item's limits are on Auto: they come from its market (see A.apply)
function A.is(id)
  local e = id and db().items[id]
  return (e and e.auto == true) or false
end

-- the units one post of the item may hold (nil = everything in the bags)
function A.lot(id)
  local e = id and db().items[id]
  local n = e and tonumber(e.lot) or 0
  return n >= 1 and floor(n) or nil
end

-- the most units a snipe of the item buys, counted from its start (nil = no limit)
function A.most(id)
  local e = id and db().items[id]
  local n = e and tonumber(e.most) or 0
  return n >= 1 and floor(n) or nil
end

-- the fewest units within the buy limit that are worth a purchase (nil = any)
function A.least(id)
  local e = id and db().items[id]
  local n = e and tonumber(e.least) or 0
  return n >= 2 and floor(n) or nil
end

-- What a unit of a snipe's item cost: what the units in the bags were bought
-- for (the last 30 days), else the buy limit - the most a purchase of this snipe
-- pays. -> cost, true when it is a price paid
-- A purchase comes by mail: what still waits there is not among the units in the
-- bags. Midas logs a purchase when its mail is read, so its log names the ones
-- that arrived; without it the module's own record has to do. Kept for a few
-- seconds, the book asks for it with every drawing.
A.PAID_FOR, A.PAID_DAYS = 5, 30
A.paidKept = {}
function A.paid(id, have)
  if (have or 0) <= 0 then return nil end
  local store, t = book(), GetTime()
  local k = A.paidKept[id]
  if k and k.store == store and k.have == have and t - k.at < A.PAID_FOR then return k.cost end
  local got = {}
  if MidasAPI.GetTradeLog then
    local ok, list = pcall(MidasAPI.GetTradeLog, id, A.PAID_DAYS)
    for _, e in ipairs(ok and type(list) == "table" and list or {}) do
      if e.kind == "bought" and (e.gross or 0) > 0 then got[#got + 1] = { id = id, k = "b", q = e.count, c = e.gross } end
    end
  end
  local cost
  if got[1] then cost = L.PaidFor(got, id, have)
  else cost = L.PaidFor(store.log, id, have, (time and time() or 0) - A.PAID_DAYS * 86400) end
  A.paidKept[id] = { store = store, have = have, at = t, cost = cost }
  return cost
end
function A.cost(r)
  if not r then return nil end
  local paid = A.paid(r.id, r.have)
  if paid then return paid, true end
  if (r.buyMax or 0) > 0 then return r.buyMax, false end
  return nil
end
-- What the BREAK EVEN line and the marker of a dragged SELL FROM start from: the
-- buy limit, so that the line moves with it; without one what the units cost.
-- The loss SELL names goes by A.cost, the units it posts have been paid for.
function A.basis(r)
  if r and (r.buyMax or 0) > 0 then return r.buyMax end
  return (A.cost(r))
end

-- what a merchant pays for one unit (Settings: Vendor price in the offer book)
function A.vendor(id)
  if db().vendor ~= true then return nil end
  local get = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if not get then return nil end
  local v = select(11, get(id))
  return type(v) == "number" and v > 0 and v or nil
end

-- the loss of a unit sold at this price, after the auction house cut; nil = none
function A.loss(r, price)
  local cost = A.cost(r)
  local d = cost and price and (cost - L.Net(price)) or 0
  return d > 0 and d or nil
end

-- ===== small helpers =========================================================
local function now() return GetTime() end

-- a purchase ("b") or a post ("p") that went through, for the tab's sums
local function record(kind, id, qty, total)
  if not time or (qty or 0) <= 0 then return end
  L.Record(book(), { t = time(), id = id, k = kind, q = qty, c = max(0, floor(total or 0)) }, LOG_MAX)
  A.known = nil
  changed()
end

-- What Midas knows of the items bought here: its sales go into the record, what
-- the characters hold and the prices are kept for a few seconds (one refresh of
-- the tab follows the other). nil: this Midas does not hand them out.
A.KNOWN_FOR, A.SALES_DAYS = 5, 70
function A.sync()
  if not (time and MidasAPI.GetTradeLog and MidasAPI.GetOwned) then return nil end
  local store = book()
  local k = A.known
  if k and k.store == store and now() - k.at < A.KNOWN_FOR then return k end
  local ids = {}
  for id, s in pairs(store.sum) do
    if type(id) == "number" and type(s) == "table" and (s.bq or 0) > 0 then ids[#ids + 1] = id end
  end
  k = { store = store, at = now(), items = {} }
  if ids[1] then
    local ok, list = pcall(MidasAPI.GetTradeLog, ids, A.SALES_DAYS)
    if not ok or type(list) ~= "table" then return nil end
    L.TakeSales(store, list, L.DayOf(time()) - A.SALES_DAYS + 1)
    for _, id in ipairs(ids) do
      local okO, o = pcall(MidasAPI.GetOwned, id)
      o = okO and type(o) == "table" and o or {}
      local own = o.total or 0
      -- purchases come by mail: what was bought since the mailbox was read is
      -- not in Midas' count yet
      for _, e in ipairs(store.log) do
        if e.id == id and e.k == "b" and (e.t or 0) > (o.mailTime or 0) then own = own + (e.q or 0) end
      end
      local price
      for _, get in ipairs({ "GetFairPrice", "GetCurrentPrice" }) do
        if not price and MidasAPI[get] then
          local okP, v = pcall(MidasAPI[get], tostring(id))
          if okP and type(v) == "number" and v > 0 then price = v end
        end
      end
      k.items[id] = { own = own, sold = o.sold, soldGold = o.soldGold, price = price }
    end
  end
  A.known = k
  return k
end

-- the profit of the units bought in the range ("1", "7", "30", "90" days, today
-- included, or "all") -> totals, per item; nil without Midas' trade record
function A.profit(range)
  local k = A.sync()
  if not k then return nil end
  local n = tonumber(range)
  return L.Profit(k.store, n and L.DayOf(time()) - n + 1 or nil, function(id) return k.items[id] end)
end

local function say(text) print("Midas Live Snipe: " .. text) end
local OFF_NOTE = "switched off. /midas snipe on switches it on (or Settings > Live Snipe)."

local function itemName(id)
  local nm
  if C_Item and C_Item.GetItemNameByID then nm = C_Item.GetItemNameByID(id) end
  if (not nm or nm == "") and GetItemInfo then nm = GetItemInfo(id) end
  return (type(nm) == "string" and nm ~= "") and nm or ("Item " .. tostring(id))
end

local function itemIcon(id)
  if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(id) end
  if GetItemIcon then return GetItemIcon(id) end
end

local function maxStack(id)
  local n
  if C_Item and C_Item.GetItemMaxStackSizeByID then
    local ok, v = pcall(C_Item.GetItemMaxStackSizeByID, id)
    if ok then n = v end
  end
  if not n and GetItemInfo then n = select(8, GetItemInfo(id)) end
  return type(n) == "number" and n or nil
end

-- Items by name for the field on the tab: the names Midas knows from its scans,
-- in the client's language. Read anew each time the field is opened.
function A.readNames()
  local out, seen = {}, {}
  local named = MidasAPI.UI and MidasAPI.UI.ItemName
  local ok, keys = pcall(function() return MidasAPI.GetItemKeys() end)
  for _, key in ipairs(ok and type(keys) == "table" and keys or {}) do
    local id = tonumber(key) or tonumber(tostring(key):match("^gr?:(%d+)"))
    if id and not seen[id] then
      seen[id] = true
      local nm
      if named then
        local good, v = pcall(named, tostring(id))
        nm = good and v or nil
      end
      if type(nm) == "string" and nm ~= "" and not nm:match("^#") and not nm:match("^Item #") then
        out[#out + 1] = { id = id, name = nm, low = nm:lower() }
      end
    end
  end
  A.names = out
end
-- -> the items for a typed name, ID or link (best first), how many in all
function A.find(text, most)
  local id = L.ItemID(text)
  if id then
    local known = C_Item and C_Item.GetItemInfoInstant
    if known then
      local ok, v = pcall(known, id)
      if ok and not v then return {}, 0 end
    end
    return { { id = id, name = itemName(id) } }, 1
  end
  if not A.names then A.readNames() end
  local hits, n = L.FindItems(A.names, text, most)
  -- a full name Midas has not scanned yet: the client knows the items it has loaded
  if n == 0 and GetItemInfo and #tostring(text) >= 2 then
    local ok, nm, link = pcall(GetItemInfo, text)
    id = ok and type(link) == "string" and L.ItemID(link)
    if id then return { { id = id, name = nm } }, 1 end
  end
  return hits, n
end

local fairKept = {}
local fairOf
-- Fair as Midas named it when the item was first shown in this visit of the
-- auction house: the looks of the snipes never move this value
local function fairFixed(id)
  local v = fairKept[id]
  if v == nil then
    v = fairOf(id) or false
    fairKept[id] = v
  end
  return v or nil
end

fairOf = function(id)
  local ok, v = pcall(MidasAPI.GetFairPrice, tostring(id))
  return ok and type(v) == "number" and v > 0 and v or nil
end

local function makeKey(id)
  if AH.MakeItemKey then
    local ok, k = pcall(AH.MakeItemKey, id)
    if ok and type(k) == "table" then return k end
  end
  return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
end

local function copyKey(k)
  return { itemID = k.itemID, itemLevel = k.itemLevel or 0, itemSuffix = k.itemSuffix or 0,
           battlePetSpeciesID = k.battlePetSpeciesID or 0 }
end

local function priceSort()
  local E = Enum and Enum.AuctionHouseSortOrder
  return { { sortOrder = (E and E.Price) or 0, reverseSort = false } }
end

-- The module's own searches are announced to Midas (1.4.2 on): their answers
-- do not move the offer book and the price chart off the player's item.
local function announce(id)
  if MidasAPI.BackgroundSearch then pcall(MidasAPI.BackgroundSearch, id) end
end

local function throttleReady()
  if not AH.IsThrottledMessageSystemReady then return true end
  local ok, v = pcall(AH.IsThrottledMessageSystemReady)
  return (not ok) or v == true
end

-- ===== the player's bags =====================================================
-- units of the item that can be posted, and the first slot holding them
local function bagStock(id)
  local C = C_Container
  if not (C and C.GetContainerNumSlots and C.GetContainerItemID and ItemLocation) then return 0 end
  local count, loc = 0, nil
  for bag = 0, (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do
    for slot = 1, (C.GetContainerNumSlots(bag) or 0) do
      if C.GetContainerItemID(bag, slot) == id then
        local info = C.GetContainerItemInfo and C.GetContainerItemInfo(bag, slot)
        if not (info and info.isLocked) then
          local l = ItemLocation:CreateFromBagAndSlot(bag, slot)
          local okV, valid = true, true
          if AH.IsSellItemValid then okV, valid = pcall(AH.IsSellItemValid, l, false) end
          if okV and valid then
            count = count + ((info and info.stackCount) or 1)
            loc = loc or l
          end
        end
      end
    end
  end
  return count, loc
end

-- How the item is posted: "commodity", "item" (never stacks: one auction per
-- press) or nil. Stacking items that are no commodity are left alone: what
-- their post price means has not been checked in the game yet.
local function sellKind(id, loc)
  local st
  if AH.GetItemCommodityStatus then
    local ok, v = pcall(AH.GetItemCommodityStatus, loc or id)
    if ok then st = v end
  end
  local E = Enum and Enum.ItemCommodityStatus
  if st == ((E and E.Commodity) or 2) then return "commodity" end
  if st == ((E and E.Item) or 1) and maxStack(id) == 1 then return "item" end
  return nil
end

-- ===== reading the lists =====================================================
local function readCommodity(id)
  local rows = {}
  local okN, n = pcall(AH.GetNumCommoditySearchResults, id)
  if not okN or type(n) ~= "number" then return rows end
  for i = 1, min(n, MAX_ROWS) do
    local ok, r = pcall(AH.GetCommoditySearchResultInfo, id, i)
    if ok and type(r) == "table" and type(r.unitPrice) == "number" then
      -- a list of another item is not this item's market
      if type(r.itemID) == "number" and r.itemID ~= id then return {} end
      local qty = tonumber(r.quantity) or 0
      local mine = tonumber(r.numOwnerItems) or (r.containsOwnerItem and qty) or 0
      rows[#rows + 1] = { price = r.unitPrice, qty = qty, own = mine }
    end
  end
  return rows
end

local function readItems(key)
  local rows = {}
  local okN, n = pcall(AH.GetNumItemSearchResults, key)
  if not okN or type(n) ~= "number" then return rows end
  for i = 1, min(n, MAX_ROWS) do
    local ok, r = pcall(AH.GetItemSearchResultInfo, key, i)
    if ok and type(r) == "table" and type(r.buyoutAmount) == "number" and r.buyoutAmount > 0 then
      local lid = type(r.itemLink) == "string" and tonumber(r.itemLink:match("item:(%d+)"))
      if not lid or lid == key.itemID then
        rows[#rows + 1] = { amount = r.buyoutAmount, qty = tonumber(r.quantity) or 1,
                            own = r.containsOwnerItem and true or false, auctionID = r.auctionID }
      end
    end
  end
  return rows
end

-- ===== the running snipes ====================================================
local function runOf(id)
  for _, r in ipairs(runs) do
    if r.id == id then return r end
  end
  return nil
end

-- the snipe in the middle of a purchase or a post: one at a time
local function busyRun()
  for _, r in ipairs(runs) do
    local ph = r.phase
    if ph == "quote" or ph == "confirm" or ph == "buying" or ph == "posting" then return r end
  end
  return nil
end

local function armedBuy(r)
  return r.phase == "ready" and r.plan ~= nil and r.plan.kind == "buy"
end

function A.armed(r) return r.phase == "ready" and r.plan ~= nil end

-- the order of the armed snipes: buying before selling, then who armed first
function A.ahead(a, b)
  local x, y = armedBuy(a), armedBuy(b)
  if x ~= y then return x end
  return (a.armedAt or 0) < (b.armedAt or 0)
end

-- The item the player picked from the line beside the button goes first until
-- its step is done. A BUY that arms after the pick still goes before a SELL.
function A.picked()
  local k = A.first
  if not k then return nil end
  local gone = not (k.r.live and A.armed(k.r))
  if not gone and not armedBuy(k.r) then
    for _, r in ipairs(runs) do
      if armedBuy(r) and (r.armedAt or 0) > k.at then gone = true; break end
    end
  end
  if gone then A.first = nil; return nil end
  return k.r
end

-- The snipe the dock's button serves: the one in the middle of a step, else
-- the one picked, else the one whose button armed first (buying before
-- selling), else the snipe of the item the dock shows.
local function leadRun()
  local b = busyRun() or A.picked()
  if b then return b end
  local best
  for _, r in ipairs(runs) do
    if A.armed(r) and (not best or A.ahead(r, best)) then best = r end
  end
  if best then return best end
  -- with price checks the button stays with the item in focus
  local f = db().probe == true and A.focused() or nil
  if f then return f end
  -- an item just opened is shown, running or not; one the player stopped does
  -- not hide the snipes that still run
  if cand and not (cand.left and not runOf(cand.id)) then return runOf(cand.id) end
  return runs[1]
end

-- ===== the focus =============================================================
-- A price that triggers is seldom alone: who undercuts a bait posts more at
-- that price within seconds. So the item whose BUY armed has the line to
-- itself for a few seconds: no other snipe and no finder is asked for, and
-- this one as fast as its answers come. Every further trigger, every press
-- and every purchase of the item starts the time anew. The other terminals
-- keep what they showed, nothing tells of their pause; the item's own terminal
-- glows and counts the seconds (Page.lua). The focus only looks faster - buying
-- stays a press.
local focus                 -- { r = the snipe, till = until when }
local focusEnded = false    -- it ran out since the last look at the clock
local focusClock = CreateFrame("Frame")
focusClock:Hide()

-- the snipe that has the line to itself right now
local function focusRun(t)
  local f = focus
  if not f then return nil end
  if f.r.live and (t or now()) <= f.till then return f.r end
  focus, focusEnded = nil, true
  focusClock:Hide()
  -- the round the others sat out is no measure of how long a round takes
  for _, x in ipairs(runs) do
    if x ~= f.r then x.skipLap = true end
  end
  return nil
end

-- The rest: a fast item can be missed over and over while new offers keep coming,
-- and each miss would start its focus anew - the other snipes were never asked
-- for. After A.MISSES offers missed in a row (gone before the press, or a press
-- that came too late) it hands the line on: no focus
-- and no precedence for A.REST seconds, and until every other snipe was asked
-- for once. Its button works on meanwhile, but a press on it neither ends nor
-- extends the rest, nor does a further miss. A purchase that goes through ends
-- it, and so does picking the item from the line beside the button.
function A.resting(r, t)
  local at = r.restAt
  if not at then return false end
  local others, waits = false, (t or now()) - at < A.REST
  for _, x in ipairs(runs) do
    if x ~= r then
      others = true
      if (x.sentAt or 0) <= at then waits = true end
    end
  end
  if others and waits then return true end
  r.restAt, r.misses = nil, nil
  return false
end
function A.missed(r)
  if A.resting(r) then return end
  r.misses = (r.misses or 0) + 1
  -- a snipe on its own keeps nobody waiting
  if r.misses < A.MISSES or #runs < 2 then return end
  local t = now()
  r.restAt = t
  if focus and focus.r == r then focus.till = t - 1; focusRun(t) end
end
function A.fresh(r) r.misses, r.restAt = nil, nil end
A.focused = focusRun

-- take: a press or a purchase moves the focus to this item; a trigger alone
-- leaves it with the item that has it
local function focusOn(r, take)
  if not r or not r.live then return end
  local t = now()
  if A.resting(r, t) then return end
  local cur = focusRun(t)
  if cur and cur ~= r and not take then return end
  focus = { r = r, till = t + FOCUS_HOLD }
  focusClock:Show()
end

-- the whole seconds an item still has the focus for (nil = it has none)
function A.focusLeft(id)
  local r = focusRun()
  if not r or r.id ~= id then return nil end
  return max(1, min(FOCUS_HOLD, math.ceil(focus.till - now() - 0.001)))
end
-- its terminal counts them: drawn when the number changes, not with every frame
function A.countDown()
  local id = focus and focus.r.id
  local n = id and A.focusLeft(id) or nil
  if n == A.counted then return end
  A.counted = n
  if n and S.Page and S.Page.Focus then S.Page.Focus(id) end
end
-- why the terminal glows, for the tooltip: lines of text
function A.focusTip(id)
  local n = A.focusLeft(id)
  if not n then return nil end
  local out = {
    "This item is being undercut: it was just offered at or below your buy limit, and more offers often follow.",
    string.format("For %d more second%s the auction house is asked for this item alone, so the next offer shows at once.",
      n, n == 1 and "" or "s"),
  }
  if #runs > 1 then
    out[3] = string.format("After %d offers in a row that went to others the other terminals get their turn first.", A.MISSES)
  end
  return out
end

-- the clock looks five times a second; in focus every frame does
focusClock:SetScript("OnUpdate", function(self)
  if focusRun() or A.lurking() then tick(); A.countDown() else self:Hide() end
end)

-- A bait left alone (fewer units than Min qty) is what others undercut to: the
-- offers worth a press come while it stands and in the seconds after it went.
-- So its item gets every second question of the line, as fast as the answers
-- come; the other snipes share the rest and are never shut out.
function A.lurks(r, t) return r.baitTill ~= nil and not r.restAt and (t or now()) <= r.baitTill end
function A.lurking()
  local t = now()
  for _, r in ipairs(runs) do
    if A.lurks(r, t) then return true end
  end
  return false
end

-- ===== the terminals =========================================================
-- The items kept on the Live Snipe tab, each with its limits. A snipe runs on
-- an item of this list only; the list outlives the visit, the snipes do not.
local function slotOf(id)
  for i, v in ipairs(db().watch) do
    if v == id then return i end
  end
  return nil
end

local function slotAdd(id)
  if type(id) ~= "number" then return false end
  if slotOf(id) then return true end
  local w = db().watch
  if #w >= MAX_SLOTS then return false end
  w[#w + 1] = id
  return true
end

-- ===== the budget ============================================================
-- The budget runs down with every purchase and stays down: what was spent
-- against it is saved (used), so leaving the auction house does not fill it up
-- again. With the end of a visit, and when the game starts, what is left
-- becomes the budget. A budget used up stays used up until a new one is set -
-- it never turns into 0, which would mean no budget at all.
local function budgetSet(c)
  local d = db()
  d.budget = c
  d.used = 0
end
local function budgetRoll()
  local d = db()
  local b, u = d.budget or 0, d.used or 0
  if b <= 0 or u <= 0 then d.used = 0; return end
  if u < b then
    d.budget, d.used = b - u, 0
  else
    d.used = b
  end
end

-- posts ask the price of the cheapest other offer instead of one copper less,
-- unless the setting is switched off: only for stacked goods
function A.match(r) return (r.commodity and db().match ~= false) or nil end

-- ===== automatic limits ======================================================
-- An item on Auto has no typed limits: with every answer of the auction house
-- they are set anew from its market (Logic.lua L.AutoLimits) - the buy limit a
-- share below the normal price, the sell limit at the first sell wall or just
-- under the cheapest regular offer. The normal price follows the market slowly
-- (A.TRAIL), so a sudden cheap offer is a chance before it is the new
-- normal. It never stands above Fair, so a spike does not lift the buy limit.
-- The limits are saved like typed ones, the fields show them.
-- Auto only sets limits: buying and posting stay a press.
-- The Fair price its limits and warnings go by: the FAIR line of the offer book.
function A.fair(id) return fairFixed(id) or fairOf(id) end
-- percent above Fair: of the market, and of a purchase at this price per unit
-- (nil = nothing to warn of). Typed limits are the player's own call.
function A.hot(r) return r.auto and r.hot or nil end
function A.dear(r, price)
  return r.auto and L.AboveFair(price, A.fair(r.id), L.WARN_BUY) or nil
end
function A.apply(r)
  if not r or not r.live or not r.auto or not r.rows then return end
  local d, t = db(), now()
  local a = L.AutoLimits(L.Levels(r.rows, r.commodity), {
    pct = d.autoPct, base = d.autoBase, sell = d.autoSell, fair = A.fair(r.id),
    ref = r.autoRef, dt = r.autoAt and (t - r.autoAt) or nil,
    trail = A.TRAIL, minUnits = A.MIN_UNITS, match = A.match(r),
  })
  if a.from then r.autoAt = t end
  r.autoRef, r.autoFrom, r.autoPast, r.autoWall = a.ref, a.from or r.autoFrom, a.past, a.wall
  r.autoCap = a.capped
  -- the market itself far above Fair: said once per run, shown as long as it lasts
  local market = a.level and (a.listed or 0) >= A.MIN_UNITS and min(a.level, a.wall or a.level) or nil
  r.hot = L.AboveFair(market, A.fair(r.id), L.WARN_MARKET)
  if r.hot and not r.hotSaid then
    r.hotSaid = true
    say(string.format("%s: the market stands %d %% above Fair (%s, Fair %s). Auto keeps Buy to "
      .. "below Fair and waits for cheaper offers.",
      itemName(r.id), r.hot, L.Money(market), L.Money(A.fair(r.id))))
  end
  local buy, sell = a.buy or 0, a.sell or 0
  if buy ~= r.buyMax then r.buyMax = buy; setLimit(r.id, "buy", buy) end
  if sell ~= r.sellMin then r.sellMin = sell; setLimit(r.id, "sell", sell) end
end

-- ===== the decision ==========================================================
local function funds()
  local held = A.held()
  local f = max(0, (GetMoney() or 0) - held)
  local b = db().budget or 0
  if b > 0 then f = min(f, max(0, b - (db().used or 0) - held)) end
  return f
end

-- The guard: a typed buy limit at or above the item's normal price is a slip
-- (4g for 4s) and buys nothing - no plan is made, so no button arms for it.
-- Limits on Auto stay below the market and below Fair and need none.
function A.guarded(r, rows)
  if (r.buyMax or 0) <= 0 or r.auto or db().guard == false then return nil end
  return L.BuyGuard(L.Levels(rows, r.commodity), r.buyMax, fairOf(r.id), A.MIN_UNITS)
end
-- a rest on the button (A.rest) has no list behind it: does it still fit what
-- the player set, and the gold?
function A.still(r)
  local p, k = r.plan, r.known
  local most = A.most(r.id)
  return k ~= nil and p.limit == r.buyMax and not A.guarded(r, k.rows) and p.qty >= (A.least(r.id) or 1)
    and (not most or p.qty <= most - (r.got or 0)) and p.total <= funds()
end

-- answer: called with the item's fresh list (in focus only its own tile is drawn)
local function evaluate(r, answer)
  if not r or not r.live then return end
  if not r.rows then
    if r.phase == "ready" and r.plan and r.plan.left and not A.still(r) then
      r.phase, r.plan = "scan", nil
      redraw()
    end
    return
  end
  if r.phase ~= "scan" and r.phase ~= "ready" then return end
  local have, loc = bagStock(r.id)
  local kind = have > 0 and sellKind(r.id, loc) or nil
  local fair = fairOf(r.id)
  local buyMax, over = r.buyMax, A.guarded(r, r.rows)
  if over then buyMax = 0 end
  r.over = over
  if not over then
    r.overSaid = nil
  elseif r.overSaid ~= r.buyMax then
    r.overSaid = r.buyMax
    say(string.format("the buy limit %s for %s is at or above its normal price (%s). Nothing is bought - lower the limit. "
      .. "(Settings > Live Snipe > Buy limit guard switches this check off.)",
      L.Money(r.buyMax), itemName(r.id), L.Money(over)))
  end
  local most = A.most(r.id)
  local plan = L.Decide({
    commodity = r.commodity, rows = r.rows, buyMax = buyMax, sellMin = r.sellMin,
    funds = funds(), have = have, canSell = kind ~= nil, fair = fair,
    lot = A.lot(r.id), match = A.match(r), most = most and max(0, most - (r.got or 0)) or nil,
    least = A.least(r.id),
    unsure = r.bareAt ~= nil and (r.bare < BARE_LOOKS
      or now() - r.bareAt < (r.seen and BARE_SEEN or BARE_TIME)) or nil,
  })
  if plan.kind == "sell" then
    plan.sellKind = kind
    if kind == "item" then plan.qty = 1 end
  end
  local was = r.plan and r.plan.kind or "wait"
  local units = was == "buy" and (r.plan.qty or 0) or 0
  local rest = was == "buy" and r.plan.left and not r.plan.check   -- its miss was counted with the purchase before
  r.plan = plan
  r.phase = (plan.kind == "wait") and "scan" or "ready"
  r.have = have
  r.low = plan.low or L.LowestForeign(r.rows, r.commodity)
  -- the lowest price of others seen since this snipe started
  if r.low and (not r.seen or r.low < r.seen) then r.seen, r.seenAt = r.low, now() end
  r.noSell = r.sellMin > 0 and have > 0 and kind == nil
  if plan.kind ~= "wait" then r.missed = nil end   -- the next chance is here
  -- the offers went before the player pressed: others bought them (an empty
  -- answer proves nothing yet)
  if answer and was == "buy" and not rest and plan.kind ~= "buy" and not r.bareAt then
    A.note({ id = r.id, q = units, r = "gone", a = A.ms(r.hitAt) })
    A.missed(r)
  end
  if plan.small then
    r.baitTill = now() + A.AFTER
    r.due = min(r.due or 0, (r.sentAt or 0) + FOCUS_GAP)
    focusClock:Show()
  end
  if plan.kind ~= "wait" and was ~= plan.kind then
    r.armedAt = now()
    alert()
  end
  -- the price triggered, or more came at it: the line is this item's now
  if plan.kind == "buy" and plan.commodity then r.cheap = plan.total / plan.qty end
  if plan.kind == "buy" and (was ~= "buy" or (plan.qty or 0) > units) then
    r.hitAt = now()
    focusOn(r)
  end
  redraw(answer and focus ~= nil and focus.r == r and r.id or nil)
end

-- gold or budget changed: every plan made before is made again, so no button
-- stays armed for a purchase the money no longer covers
local function reweigh()
  for _, r in ipairs(runs) do evaluate(r) end
end

-- ===== how the presses went: /midas snipe stats ==============================
function A.ms(from) return from and floor((now() - from) * 1000 + 0.5) or nil end
function A.note(e)
  local d = db()
  if type(d.tries) ~= "table" then d.tries = {} end
  e.t = time()
  if type(GetNetStats) == "function" then
    local ok, _, _, _, world = pcall(GetNetStats)
    if ok and type(world) == "number" then e.n = world end
  end
  d.tries[#d.tries + 1] = e
  while #d.tries > A.TRIES do table.remove(d.tries, 1) end
end
-- the attempt a press began is over
function A.tried(r, how)
  local y = r.try
  r.try = nil
  if not y then return end
  -- a price check that found nothing is no attempt: they are counted, no more
  if y.p == 1 and how == "fast" and not y.k then A.empty = (A.empty or 0) + 1; return end
  -- s, g: what the button showed and what the game asked; k: units still within
  -- the limit; l: the press was for such a rest; x, z: when the two calls left
  A.note({ id = r.id, q = y.q, r = how, a = y.a, w = y.w, b = A.ms(y.paidAt),
    s = y.s, g = y.g, k = y.k, l = y.l, p = y.p, x = y.x, z = y.z, e = A.empty })
  A.empty = nil
end
function A.stats()
  local list = type(db().tries) == "table" and db().tries or {}
  local any = false
  for _, x in ipairs({ { "last hour", 3600 }, { "last 24 hours", 86400 }, { "last 7 days", 604800 } }) do
    local st = L.TryStats(list, time() - x[2])
    if st.n + st.gone + st.checks > 0 then
      any = true
      local function sec(v) return v and string.format("%.1f s", v / 1000) or "-" end
      say(string.format("%s: %d presses on BUY, %d bought (%d %%). Someone was faster %d, no answer %d, failed %d, not confirmed %d. %d offers were gone before a press.",
        x[1], st.n, st.won, st.n > 0 and floor(st.won / st.n * 100 + 0.5) or 0,
        st.fast, st.silent, st.failed + st.short, st.lapsed, st.gone))
      if st.n > 0 then
        say(string.format("  typical times: your press %s after BUY, the price %s later, the purchase %s after that; ping %s ms.",
          sec(st.ms_a), sec(st.ms_w), sec(st.ms_b), st.ms_n and tostring(st.ms_n) or "-"))
      end
      if st.checks > 0 then
        say(string.format("  price checks: %d, cheap offers found %d times, %d purchases.", st.checks, st.found, st.got))
      end
    end
  end
  if not any then say("no presses on BUY recorded yet.") end
end

-- back to watching; asks the auction house again at once. The rows read
-- before go: after a purchase or a post they no longer show the market.
-- why: a purchase that did not happen ("fast", "silent", "lapsed", "failed");
-- the button names it for a few seconds, so a miss never looks like a hang.
-- through: the purchase went through. Every other end of a purchase is a miss,
-- but for a price the player did not confirm: that was no race lost.
local function rescan(r, why, through)
  if not r or not r.live then return end
  local bought = r.plan ~= nil and r.plan.kind == "buy"
  -- a price check without a find is no missed purchase: no note, and the focus
  -- runs out as it would have
  local empty = bought and r.plan.probe and why == "fast"
  -- the rest of an offer went as well: that is one miss, not two
  -- (an empty price check was not counted, so its rest is)
  local again = bought and r.plan.left and not r.plan.check and why == "fast"
  A.tried(r, through and "won" or why or "failed")
  r.trouble, r.again, r.sent = nil, nil, nil
  r.phase, r.phaseAt, r.plan, r.due = "scan", now(), nil, 0
  r.missed = why and not empty and { at = now(), why = why } or nil
  -- the tile keeps showing the last answer, greyed, until the next one is in;
  -- decisions never read it
  r.seenRows = r.rows or r.seenRows
  r.rows, r.rowsAt, r.pending = nil, nil, false
  r.bare, r.bareAt, r.asked = nil, nil, nil
  -- a purchase, made or missed: what comes next at this price is due first
  if bought and not empty then
    if through then A.fresh(r) elseif why ~= "lapsed" and not again then A.missed(r) end
    focusOn(r, true)
  end
  -- the next press is a price check: no search in front of it
  if bought and A.checkQty(r) then A.hold = now() + A.CALM end
  redraw()
end

-- A price question given up before its answer came may still be answered: that
-- answer must not count for the next one (L.QuoteStep).
-- brief: only perhaps open. One of as many units it may be mixed up with stands for
-- both, and not much longer than it would have: one lost answer must not keep
-- asking for CONFIRM.
function A.doubt(qty, brief)
  local t = now()
  if brief then
    for _, x in ipairs(A.asks) do
      if x.qty == qty then
        x.till = max(x.till, min(t + A.BRIEF, x.from + A.DOUBT + 2))
        return
      end
    end
  end
  A.asks[#A.asks + 1] = { qty = qty, from = t, till = t + (brief and A.BRIEF or A.DOUBT) }
end
function A.doubts()
  for i = #A.asks, 1, -1 do
    if now() > A.asks[i].till then table.remove(A.asks, i) end
  end
  return A.asks
end
-- an answer nobody waits for: the question it belongs to is settled
function A.settle(unit, total)
  local _, i = L.QuoteStep({ qty = -1, total = 0 }, unit, total, { doubts = A.doubts() })
  if type(i) == "number" then table.remove(A.asks, i) end
end
local function cancelQuote(r)
  if r and r.phase == "quote" and r.plan then A.doubt(r.plan.qty) end
  if AH.CancelCommoditiesPurchase then
    A.calling = true
    pcall(AH.CancelCommoditiesPurchase)
    A.calling = nil
  end
end

-- ===== the purchase ==========================================================
-- While the call itself runs (A.calling) a dropped request is an older one that
-- made room for it.
function A.send(fn, r)
  A.calling = true
  local ok = pcall(AH[fn], r.id, r.plan.qty)
  A.calling = nil
  return ok
end

-- The game's answers in between: A.line (is the request on its way?), A.quoted
-- (the price), A.denied (the game wants a press for the second call as well).
function A.confirm(r, byItself)
  local p, t = r.plan, now()
  focusOn(r, true)
  r.phase, r.phaseAt = "buying", t
  r.byItself, r.sent, r.again, r.resent = byItself or nil, nil, nil, nil
  if r.try then r.try.paidAt = t end
  A.owe(r, p)
  if not A.send("ConfirmCommoditiesPurchase", r) then A.unowe(p); rescan(r, "failed") end
end

-- The gold of a purchase leaves a moment after it went through, that of two in a
-- row perhaps together. Until then it counts as spent (A.held), so the next
-- purchase never uses it again. p: the plan that is being bought.
function A.owe(r, p, won)
  if #A.pays == 0 then A.purse = GetMoney() or 0 end
  A.pays[#A.pays + 1] = { r = r, p = p, reserve = p.quote or p.total or 0, till = now() + (won and 30 or 10), won = won }
end
function A.spend(sum)
  stats.spent = stats.spent + sum
  if (db().budget or 0) > 0 then db().used = (db().used or 0) + sum end
end
function A.held()
  local sum, t = 0, now()
  for i = #A.pays, 1, -1 do
    local e = A.pays[i]
    if t > e.till then
      table.remove(A.pays, i)
      -- bought, but its gold was not seen leaving (it met a payment coming in)
      if e.won then A.spend(e.reserve) end
    else
      sum = sum + e.reserve
    end
  end
  return sum
end
function A.owed(p)
  for i, e in ipairs(A.pays) do
    if e.p == p then return e, i end
  end
end
function A.unowe(p)
  local e, i = A.owed(p)
  if e and not e.won then table.remove(A.pays, i) end
end
function A.won(r, p)
  local e = A.owed(p)
  if e then e.won, e.till = true, now() + 30 elseif not p.paid then A.owe(r, p, true) end
end
-- gold left: how much, and whose purchase it was. Less than any of them costs is
-- something else: a deposit, a repair. A single auction costs exactly its buyout.
function A.paidOut()
  A.held()
  if #A.pays == 0 then return 0 end
  local m = GetMoney() or 0
  local paid = (A.purse or m) - m
  A.purse = m
  if paid <= 0 then return 0 end
  -- the same sum twice: one that went through for sure, else the newer one, as the
  -- older may have come to nothing
  local at
  for i, e in ipairs(A.pays) do
    if e.reserve == paid then
      at = i
      if e.won then break end
    end
  end
  for i, e in ipairs(A.pays) do
    if not at and e.reserve < paid and e.p.commodity then at = i end
  end
  if not at then return 0 end
  local e = table.remove(A.pays, at)
  e.p.paid = true
  local rest = paid - e.reserve
  while A.pays[1] and rest > 0 and rest >= A.pays[1].reserve do
    local x = table.remove(A.pays, 1)
    x.p.paid, rest = true, rest - x.reserve
  end
  return paid - rest, e.r, e.p
end

-- a purchase of a commodity went through
function A.booked(r, p)
  A.won(r, p)
  -- the game may name it only after telling of it
  A.last = not p.named and { id = r.id, qty = p.qty, at = now() } or nil
  stats.bought = stats.bought + (p.qty or 0)
  r.got = (r.got or 0) + (p.qty or 0)
  record("b", r.id, p.qty or 0, p.quote or p.total)
  say(string.format("bought %d x %s for %s.", p.qty or 0, itemName(r.id), L.Money(p.quote or p.total)))
end
-- a single auction was bought: told by the game or by its gold, counted once
function A.bookedItem(r, p)
  if p.counted then return end
  p.counted = true
  stats.bought = stats.bought + 1
  r.got = (r.got or 0) + 1
  record("b", r.id, 1, p.total)
  say(string.format("bought %s for %s.", itemName(r.id), L.Money(p.total)))
  if r.live and r.phase == "buying" and r.plan == p then rescan(r, nil, true) end
end
-- Purchases whose answer had not come when their snipe went on or was stopped:
-- they count when it comes after all.
A.hung = {}
function A.hangs(r)
  if r.phase == "buying" and r.plan and r.plan.commodity then
    A.hung[#A.hung + 1] = { r = r, p = r.plan, at = now() }
  end
end
-- over, as it seems: its gold is held back only a moment longer
function A.doubtful(r)
  local e = r.plan and A.owed(r.plan)
  if e then e.till = min(e.till, now() + 2) end
  A.hangs(r)
end
-- The answer names no item. With one of those still open it belongs to the
-- purchase the game named (COMMODITY_PURCHASED) or whose gold left, else to the
-- one under way (cur), else to the oldest.
function A.whose(cur, won)
  while A.hung[1] and now() - A.hung[1].at > 20 do table.remove(A.hung, 1) end
  if won then
    for _, key in ipairs({ "named", "paid" }) do
      if cur and cur.plan[key] then return nil end
      for i, h in ipairs(A.hung) do
        if h.p[key] then return table.remove(A.hung, i) end
      end
    end
  elseif cur and (cur.plan.named or cur.plan.paid) then
    return table.remove(A.hung, 1)
  end
  if cur then return nil end
  return table.remove(A.hung, 1)
end
function A.named(cur, id, qty)
  if cur and cur.id == id and cur.plan.qty == qty then cur.plan.named = true; return end
  local l = A.last
  if l and l.id == id and l.qty == qty and now() - l.at <= 2 then A.last = nil; return end
  for _, h in ipairs(A.hung) do
    if h.r.id == id and h.p.qty == qty and not h.p.named then h.p.named = true; return end
  end
end
-- the answer to one of those: true if it was
function A.lateEnd(cur, won)
  local h = A.whose(cur, won)
  if not h then return false end
  if won then
    A.booked(h.r, h.p)
    A.fresh(h.r)
    if h.r.live and h.r ~= cur and h.r.phase ~= "posting" then
      if h.r.phase == "quote" or h.r.phase == "confirm" then cancelQuote(h.r) end
      rescan(h.r, nil, true)
    end
    changed()
  else
    A.unowe(h.p)
  end
  reweigh()
  return true
end

-- one press buys; the game may refuse that (A.denied) or the player not want it
-- What a refused price left within the limit goes on the button at once, without
-- a search in between. It is bought like anything else: by a press, and for no
-- more than the button says.
function A.rest(r, qty, total, from)
  local t = now()
  if not r.live or r.phase ~= "scan" then return end
  r.plan = { kind = "buy", commodity = true, qty = qty, total = total, top = math.ceil(total / qty),
    left = true, limit = r.buyMax, check = from.probe or from.check }
  if not A.still(r) then r.plan = nil; return end
  r.phase, r.missed = "ready", nil
  r.armedAt, r.hitAt, r.rowsAt = t, t, t
  focusOn(r)
  redraw()
end

-- Price checks (Settings, off by default). While the item has the focus and
-- nothing is armed, a press asks for the price of a batch right away instead of
-- waiting for a search to show it: one message less until the purchase. nil: a
-- press is a look at the market as usual.
function A.checkQty(r)
  local t, k = now(), r.known
  if db().probe ~= true or not A.onePress() or not r.live or r.phase ~= "scan" or not r.commodity then return nil end
  -- Min qty leaves small bait alone, and an average cannot tell bait from an offer
  if A.least(r.id) then return nil end
  if (r.buyMax or 0) <= 0 or not k or t - k.at > A.KNOWN or t < quietUntil then return nil end
  if #runs > 1 and focusRun(t) ~= r then return nil end
  -- the answer names no item: with an older question open it could not be told apart
  if A.doubts()[1] or A.hung[1] or A.scans() then return nil end
  -- the game loses a price question sent right behind a failed purchase: the list first
  if A.failedAt and k.at <= A.failedAt and t - A.failedAt < A.SETTLE then return nil end
  local most = min(A.CHECK, floor(funds() / r.buyMax))
  local cap = A.most(r.id)
  if cap then most = min(most, cap - (r.got or 0)) end
  if most < 1 or A.guarded(r, k.rows) then return nil end
  return L.CheckQty(k.rows, r.buyMax, r.cheap, A.BATCH, most)
end
function A.check(r)
  -- only what the button says, and never more units
  local n = r.check and A.checkQty(r)
  if not n then return false end
  n = min(n, r.check)
  r.plan = { kind = "buy", commodity = true, qty = n, total = n * r.buyMax, top = r.buyMax, probe = true }
  r.try = { q = n, p = 1 }
  r.phase, r.phaseAt = "quote", now()
  r.one, r.sent, r.trouble = true, nil, nil
  if not A.send("StartCommoditiesPurchase", r) then rescan(r) end
  return true
end

function A.onePress() return not A.refused and db().confirm ~= true end

-- Also while CONFIRM is offered: a second answer may be the one that counts.
function A.quoted(r, unit, total)
  local p, asked = r.plan, r.phase == "quote"
  local step, sure = L.QuoteStep(p, unit, total, {
    funds = funds(), cap = p.cap, one = asked and r.one and A.onePress(), doubts = A.doubts(),
    dear = type(total) == "number" and A.dear(r, total / max(1, p.qty)) and true or nil,
  })
  if step == "late" then table.remove(A.asks, sure); return end
  -- it may have been another question's: then the own one is still open
  if asked and not sure then A.doubt(p.qty, true) end
  if r.try and asked then r.try.w, r.try.s, r.try.g = A.ms(r.phaseAt), p.total, total end
  if step == "over" or step == "short" then
    -- The market moved since the list. Nothing was agreed on, so there is nothing
    -- to cancel: that would only be one more message ahead of the next question.
    local left, sum
    if step == "over" and asked and sure and not p.left and p.commodity and type(total) == "number" and total > 0
        and r.known and now() - r.known.at <= A.KNOWN then
      if p.probe then
        left = L.CheapLeft(r.known.rows, r.buyMax, p.qty, total, r.cheap or r.buyMax * 0.9)
        sum = left and left * r.buyMax
      else
        left, sum = L.RestOf(r.known.rows, r.buyMax, p.qty, total)
      end
    end
    -- the rest was gone as well: what is known of the offers is out of date
    if p.left then r.known = nil end
    if r.try then r.try.k = left end
    rescan(r, step == "over" and "fast" or "short")
    if left then A.rest(r, left, sum, p) end
    return
  end
  p.quote = total
  if step == "buy" then
    A.confirm(r, true)
  else
    r.phase, r.phaseAt = "confirm", now()
  end
  redraw()
end

-- The game refused the call that came without a press of its own: from now on
-- (until the next login) CONFIRM is offered as a second press.
function A.denied(who, what)
  if who ~= ADDON then return end
  if not A.calling and type(what) == "string" and not what:find("CommoditiesPurchase", 1, true) then return end
  local r = busyRun()
  if not r or r.phase ~= "buying" or not r.byItself then return end
  A.refused, r.byItself = true, nil
  A.unowe(r.plan)
  r.phase, r.phaseAt = "confirm", now()
  say("the game asks for a second press on every purchase: BUY, then CONFIRM.")
  redraw()
end

-- The game keeps one request waiting; a newer one, of any addon, throws it out.
A.LINE = {
  AUCTION_HOUSE_THROTTLED_MESSAGE_SENT = "sent",
  AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED = "dropped",
  AUCTION_HOUSE_THROTTLED_SYSTEM_READY = "ready",
}
function A.line(what)
  local r = busyRun()
  local ph = r and r.phase
  if ph == "quote" or ph == "buying" then
    if what == "sent" and not own then      -- own: a search of the module is just going out
      r.sent, r.again = true, nil
      if r.try then
        local k = ph == "quote" and "x" or "z"
        r.try[k] = r.try[k] or A.ms(r.phaseAt)
      end
    elseif what == "dropped" and not r.sent and not A.calling then
      if ph == "quote" then
        r.trouble = r.trouble or now()
      elseif r.plan and r.plan.commodity and not r.resent then
        r.again, r.resent = true, true
      end
    end
  end
  -- not from within a call of the module: the next look at the clock is near
  if what == "ready" and not own and not A.calling then tick() end
end
-- a purchase that never left goes out again, once, as soon as the line is free -
-- while the game still holds the price for it (none left: it was bought)
function A.nudge(r, t)
  if not r.again or r.phase ~= "buying" or not throttleReady() then return end
  r.again = nil
  if r.plan.paid or r.plan.named then return end
  if AH.GetQuoteDurationRemaining then
    local ok, left = pcall(AH.GetQuoteDurationRemaining)
    if ok and type(left) == "number" and left <= 0 then return end
  end
  r.phaseAt = t
  A.unowe(r.plan)
  A.owe(r, r.plan)
  A.send("ConfirmCommoditiesPurchase", r)
end

-- may a search go out now? hot: for the item in focus
function A.may(hot)
  if hot then return L.MayAsk(A.asked, now(), A.PACE_HOT, A.PACE) end
  return L.MayAsk(A.asked, now(), A.PACE, A.FREE)
end

-- ===== asking the auction house ==============================================
local function sendQuery(r)
  r.sentAt, r.pending, r.asked = now(), true, (r.asked or 0) + 1
  own = true
  announce(r.id)
  pcall(AH.SendSearchQuery, r.key, priceSort(), false)
  own = false
end

-- a scan of Midas has the line to itself
local function midasScans()
  if not MidasAPI.GetScanState then return false end
  local ok, st = pcall(MidasAPI.GetScanState)
  return ok and type(st) == "table" and st.active == true
end
A.scans = midasScans

-- One clock for all snipes, one question per look at it. Speed comes first:
--   * a purchase or a post under way has the line to itself,
--   * while a BUY is armed only armed items are asked for again, so the press
--     never waits behind the questions for the other items,
--   * the player's own searches and Midas' scans go before every question,
--   * an item in focus (its price just triggered, see above) is the only one
--     asked for, and that as fast as its answers come,
--   * an item that rests after missed purchases (A.resting) comes last, armed or
--     not,
--   * an item with bait left alone (A.lurks) takes every second question.
-- Otherwise the snipe that has waited longest is asked for next.
tick = function()
  if A.pays[1] then A.held() end      -- closes what is over
  if #runs == 0 then return end
  if not ahOpen then stop("The auction house was closed."); return end
  local t = now()
  local every = max(2, tonumber(db().interval) or DEF.interval)
  local fr = focusRun(t)
  local busy, hot, dirty = false, false, false
  for _, r in ipairs(runs) do
    local ph = r.phase
    A.nudge(r, t)
    if ph == "quote" and (t - r.phaseAt > QUOTE_WAIT or (r.trouble and t - r.trouble > A.TROUBLE)) then
      cancelQuote(r); rescan(r, "silent")
    elseif ph == "confirm" and t - r.phaseAt > CONFIRM_HOLD then
      cancelQuote(r); rescan(r, "lapsed")
    elseif (ph == "buying" or ph == "posting") and t - r.phaseAt > ACT_WAIT then
      A.hangs(r)
      rescan(r)
    end
    ph = r.phase
    if ph ~= "scan" and ph ~= "ready" then busy = true end
    if r.pending then
      local wait = ANSWER_WAIT
      if r == fr or A.lurks(r, t) then wait = (r.asked or 0) > 1 and FOCUS_WAIT or A.RETRY end
      if t - r.sentAt > wait then r.pending = false end
    end
    -- what a refused price left is a guess about right now
    if ph == "ready" and r.plan and r.plan.left and t - (r.hitAt or 0) > A.LEFT then
      r.phase, r.plan, ph = "scan", nil, "scan"
      dirty = true
    end
    -- an armed button rests on a fresh answer only
    if ph == "ready" and r.rowsAt and t - r.rowsAt > max(every, r.lap or 0) * 2 + 3 then
      r.phase, r.plan = "scan", nil
      dirty = true
    end
    if not A.resting(r, t) and armedBuy(r) and t - (r.armedAt or 0) <= HOT_HOLD then hot = true end
  end
  fr = focusRun(t)            -- a purchase that timed out above has moved it
  -- the focus ran out: everything is drawn once, the others take their turns again
  if focusEnded then focusEnded = false; dirty = true end
  -- the button says what a press does now
  if lead and lead.live and (A.checkQty(lead) ~= nil) ~= (lead.check ~= nil) then dirty = true end
  if dirty then redraw() end
  if busy or t < quietUntil or not throttleReady() or midasScans() then return end
  -- a press is about to come: no question of the module in its way, whichever
  -- item has the focus
  if t < (A.hold or 0) then return end
  for _, r in ipairs(runs) do
    if armedBuy(r) and r.hitAt and t - r.hitAt < A.CALM - 0.001 then return end
  end
  if fr then
    -- asked again as soon as its answer is in; an armed button gets more room
    local gap = (fr.phase == "ready") and FOCUS_ARMED or FOCUS_GAP
    local from = fr.sentAt
    -- the press follows the BUY within a second: no question of the module in its way
    if fr.phase == "ready" and fr.hitAt then from = max(from, fr.hitAt + A.CALM) end
    if not fr.pending and t - from >= gap - 0.001 and (fr.phase == "scan" or fr.phase == "ready") and A.may(true) then
      fr.due = t + every      -- its place in the round once the focus is over
      sendQuery(fr)
    end
    return
  end
  if not A.may() then return end
  local nextUp, bait
  for _, r in ipairs(runs) do
    if not r.pending and t >= r.due and (r.phase == "scan" or r.phase == "ready")
        and (not hot or (armedBuy(r) and not r.restAt)) then
      -- an item that rests waits behind all others that are due
      local mine, theirs = r.restAt ~= nil, nextUp ~= nil and nextUp.restAt ~= nil
      if not nextUp or (theirs and not mine) or (mine == theirs and r.sentAt < nextUp.sentAt) then nextUp = r end
      if A.lurks(r, t) and (not bait or r.sentAt < bait.sentAt) then bait = r end
    end
  end
  -- an item with bait takes every second question
  if bait and not A.baitAsked then nextUp = bait end
  if nextUp then
    A.baitAsked = A.lurks(nextUp, t)
    nextUp.due = t + (A.baitAsked and FOCUS_GAP or every)
    sendQuery(nextUp)
  end
end

-- ===== the mouse wheel =======================================================
-- An option, off by default. While a snipe runs, one notch of the wheel is one
-- press on the action button: a key binding of the game that lasts as long as
-- the run. The notch is the player's, and each one does one step, like a click.
-- The notch goes to a button of its own that is on no window: a press on the
-- dock's button would bring the auction house and its docks to the front, over
-- the Midas window the player is looking at.
-- A key of the player's choice (db().key, none by default) works the same way
-- on the same button: one press of the key, one step.
local WHEEL_BTN = "MidasSnipeWheel"
local wheelOwner = CreateFrame("Frame")
local wheelOn = false     -- the name of the button the wheel presses, or false
local wheelPress          -- the press of the action button, set further down
local wheelBtn
A.bound = "|"             -- what is bound now: "wheel|key", each part may be empty
function A.key()
  local k = db().key
  return type(k) == "string" and k ~= "" and k or nil
end
local function syncWheel()
  local want = false
  local wheel, key = db().wheel == true, A.key()
  if #runs > 0 and (wheel or key) and not A.fight then
    -- only while an action button is on screen: the dock's or the terminals'
    if (panel ~= nil and panel:IsShown()) or (S.Page and S.Page.ButtonShown and S.Page.ButtonShown()) then
      want = WHEEL_BTN
    end
  end
  if want and not wheelBtn then
    wheelBtn = CreateFrame("Button", WHEEL_BTN, UIParent)
    wheelBtn:SetSize(1, 1)
    wheelBtn:EnableMouse(false)
    wheelBtn:RegisterForClicks("LeftButtonDown")
    wheelBtn:SetScript("OnClick", function() if wheelPress then wheelPress() end end)
  end
  local bind = want and ((wheel and "wheel" or "") .. "|" .. (key or "")) or "|"
  if bind == A.bound then return end
  -- the game changes no binding in combat: ask again when the fight is over
  if type(InCombatLockdown) == "function" and InCombatLockdown() then
    pcall(wheelOwner.RegisterEvent, wheelOwner, "PLAYER_REGEN_ENABLED")
    return
  end
  if want then
    if type(SetOverrideBindingClick) ~= "function" then return end
    if A.bound ~= "|" and type(ClearOverrideBindings) == "function" then ClearOverrideBindings(wheelOwner) end
    if wheel then
      SetOverrideBindingClick(wheelOwner, true, "MOUSEWHEELUP", want, "LeftButton")
      SetOverrideBindingClick(wheelOwner, true, "MOUSEWHEELDOWN", want, "LeftButton")
    end
    if key then SetOverrideBindingClick(wheelOwner, true, key, want, "LeftButton") end
  elseif type(ClearOverrideBindings) == "function" then
    ClearOverrideBindings(wheelOwner)
  end
  A.bound = bind
  -- a fight begins: wheel and key go back to their usual job before the game locks them
  pcall(want and wheelOwner.RegisterEvent or wheelOwner.UnregisterEvent, wheelOwner, "PLAYER_REGEN_DISABLED")
  wheelOn = want and wheel and want or false
  A.keyOn = want and key or nil
end
wheelOwner:SetScript("OnEvent", function(self, event)
  A.fight = event == "PLAYER_REGEN_DISABLED" or nil
  pcall(A.fight and self.RegisterEvent or self.UnregisterEvent, self, "PLAYER_REGEN_ENABLED")
  syncWheel()
  redraw()
end)

-- ===== start and stop ========================================================
local function drop(r, note)
  if r.phase == "quote" or r.phase == "confirm" then cancelQuote(r) end
  A.hangs(r)
  r.live = false
  for i, x in ipairs(runs) do
    if x == r then table.remove(runs, i); break end
  end
  notes[r.id] = note
  if #runs == 0 and ticker then ticker:Cancel(); ticker = nil end
end

-- one snipe ends, the others go on
local function stopRun(r, note)
  if not r or not r.live then return end
  drop(r, note)
  if note == "Stopped." then
    A.stopAt = now()
    if cand and cand.id == r.id then cand.left = true end
  end
  syncWheel()
  redraw()
  changed()
end

-- all snipes end
stop = function(note)
  if #runs == 0 then
    if note then stopNote = note; redraw() end
    return
  end
  for i = #runs, 1, -1 do drop(runs[i], note) end
  stopNote = note
  syncWheel()
  redraw()
  changed()
end

-- id: the item to watch (nil = the item the dock shows)
local function start(id, later)
  id = id or (cand and cand.id)
  if id and runOf(id) then return end
  if not ahOpen then stopNote = "Open the auction house first."; redraw(); return end
  if not id then stopNote = "Open an item in the auction house first."; redraw(); return end
  local buy, sell = limits(id)
  local auto = A.is(id)
  if auto then
    buy, sell = 0, 0            -- nothing counts before the first look at the market
  else
    local ok, why = L.Check(buy, sell)
    if not ok then notes[id] = why; stopNote = nil; redraw(); return end
  end
  if not slotAdd(id) then notes[id] = "All terminals are in use."; stopNote = nil; redraw(); return end
  if #runs == 0 then stats = { bought = 0, spent = 0, posted = 0 } end
  stopNote, notes[id] = nil, nil
  if cand and cand.id == id then cand.left = nil end
  local key = (cand and cand.id == id and cand.key) or makeKey(id)
  runs[#runs + 1] = { id = id, key = key, buyMax = buy, sellMin = sell, live = true, auto = auto,
                      phase = "scan", phaseAt = now(), due = 0, sentAt = 0, pending = false }
  if not ticker then ticker = C_Timer.NewTicker(TICK, tick) end
  if not later then tick() end
  syncWheel()
  redraw()
  changed()
end

-- every terminal with usable limits
local function startAll()
  for _, id in ipairs(db().watch) do
    if not runOf(id) then start(id, true) end
  end
  tick()
end

-- a terminal goes; its snipe ends with it, its limits stay saved
local function slotRemove(id)
  stopRun(runOf(id))
  local i = slotOf(id)
  if i then table.remove(db().watch, i) end
  notes[id] = nil
  redraw()
  changed()
end

-- A terminal takes another place on the board; those between move up by one.
-- The order of the running snipes and whose turn it is stay as they are.
function A.move(id, to)
  local w, from = db().watch, slotOf(id)
  to = tonumber(to)
  if not from or not to then return false end
  to = max(1, min(#w, floor(to)))
  if to == from then return false end
  table.remove(w, from)
  table.insert(w, to, id)
  changed()
  return true
end

-- A limit was typed. id: the item (nil = the item the dock shows); elsewhere:
-- typed on a terminal, so the dock's fields follow.
local function limitChanged(field, copper, id, elsewhere)
  id = id or (panel and panel.shownId) or (cand and cand.id)
  if not id then return end
  -- a typed limit is the player's: the item leaves Auto and keeps what it has
  if A.is(id) then db().items[id].auto = nil end
  setLimit(id, field, copper)
  if elsewhere and panel and panel.shownId == id then panel.shownId = nil end
  local r = runOf(id)
  if r then r.auto, r.autoPast = false, nil end
  if not r then
    stopNote, notes[id] = nil, nil
    redraw()
    return
  end
  local buy, sell = limits(id)
  local ok, why = L.Check(buy, sell)
  if not ok then stopRun(r, why); return end
  r.buyMax, r.sellMin = buy, sell
  if r.phase == "quote" or r.phase == "confirm" then cancelQuote(r) end
  if r.phase ~= "buying" and r.phase ~= "posting" then
    r.phase, r.plan, r.try = "scan", nil, nil
    evaluate(r)
  end
  redraw()
  if not elsewhere then changed() end
end

-- The units per post were typed (0 or empty = everything in the bags). id: the
-- item (nil = the item the dock shows); elsewhere: typed on a terminal.
function A.setLot(id, n, elsewhere)
  id = id or (panel and panel.shownId) or (cand and cand.id)
  if not id then return end
  n = floor(tonumber(n) or 0)
  local items = db().items
  local e = items[id] or {}
  e.lot = n >= 1 and n or nil
  items[id] = (e.buy or e.sell or e.auto or e.lot or e.most or e.least) and e or nil
  if elsewhere and panel and panel.shownId == id then panel.shownId = nil end
  local r = runOf(id)
  if r then evaluate(r) end
  redraw()
end

-- The most units to buy were typed (0 or empty = no limit). The count starts
-- anew with the number, as it does with Start. A price asked for or offered
-- falls: it may be for more units than the number allows now.
function A.setMost(id, n, elsewhere)
  id = id or (panel and panel.shownId) or (cand and cand.id)
  if not id then return end
  n = floor(tonumber(n) or 0)
  local items = db().items
  local e = items[id] or {}
  e.most = n >= 1 and n or nil
  items[id] = (e.buy or e.sell or e.auto or e.lot or e.most or e.least) and e or nil
  if elsewhere and panel and panel.shownId == id then panel.shownId = nil end
  local r = runOf(id)
  if r then
    r.got = 0
    if r.phase == "quote" or r.phase == "confirm" then
      cancelQuote(r)
      r.phase, r.plan, r.try = "scan", nil, nil
    end
    evaluate(r)
  end
  redraw()
end

-- The fewest units worth a purchase were typed (0, 1 or empty = any number).
function A.setLeast(id, n)
  if not id then return end
  n = floor(tonumber(n) or 0)
  local items = db().items
  local e = items[id] or {}
  e.least = n >= 2 and n or nil
  items[id] = (e.buy or e.sell or e.auto or e.lot or e.most or e.least) and e or nil
  local r = runOf(id)
  if r then
    r.baitTill = nil
    if r.phase == "quote" or r.phase == "confirm" then
      cancelQuote(r)
      r.phase, r.plan, r.try = "scan", nil, nil
    end
    evaluate(r)
  end
  redraw()
end

-- Auto for one item, on or off. Off, the limits stay as Auto left them.
function A.set(id, on)
  id = id or (panel and panel.shownId) or (cand and cand.id)
  if not id then return end
  on = on and true or false
  local items = db().items
  local e = items[id] or {}
  e.auto = on or nil
  items[id] = (e.buy or e.sell or e.auto or e.lot or e.most or e.least) and e or nil
  stopNote, notes[id] = nil, nil
  local r = runOf(id)
  if r then
    r.auto, r.autoRef, r.autoAt, r.autoPast, r.autoFrom, r.autoWall = on, nil, nil, nil, nil, nil
    -- typed limits do not count on Auto: nothing is bought before its first look
    if on and not r.rows then r.buyMax, r.sellMin = 0, 0 end
    if not on then
      local ok, why = L.Check(r.buyMax, r.sellMin)
      if not ok then stopRun(r, why); changed(); return end
    end
    if r.phase == "quote" or r.phase == "confirm" then cancelQuote(r) end
    if r.phase ~= "buying" and r.phase ~= "posting" then
      r.phase, r.plan, r.try = "scan", nil, nil
      A.apply(r)
      evaluate(r)
    end
  end
  redraw()
  changed()
end

-- the settings of Auto changed: every item on Auto is weighed anew
function A.again()
  -- a rest or a price check goes by the limit of before: without a list there is no new one
  for _, r in ipairs(runs) do
    if r.auto and not r.rows then
      r.known = nil
      if r.phase == "ready" then evaluate(r) end
    end
  end
  for _, r in ipairs(runs) do
    if r.auto and (r.phase == "scan" or r.phase == "ready") then
      r.autoRef, r.autoAt = nil, nil
      A.apply(r)
      evaluate(r)
    end
  end
  redraw()
end

-- what Auto goes by for an item right now, for tooltips: lines of text
function A.lines(id)
  local d = db()
  local out = {}
  local r = runOf(id)
  if r and r.auto and r.autoRef then
    out[#out + 1] = string.format("Normal price now: %s (%s).", L.Money(floor(r.autoRef)),
      r.autoFrom == "fair" and "Fair" or "market level")
    if r.buyMax > 0 then
      out[#out + 1] = string.format("Buy to %s - %d %% below %s.", L.Money(r.buyMax), floor(tonumber(d.autoPct) or DEF.autoPct),
        (r.autoCap and r.autoWall) and ("the sell wall at " .. L.Money(r.autoWall)) or "it")
    end
    if r.sellMin > 0 then
      out[#out + 1] = string.format("Sell from %s%s.", L.Money(r.sellMin),
        r.autoPast and (A.match(r) and " - the price of the sell wall" or " - just under the sell wall") or "")
      out[#out + 1] = "A post waits until the cheaper offers in front are gone."
    end
    if A.hot(r) then
      out[#out + 1] = string.format("The market stands %d %% above Fair (%s).", A.hot(r), L.Money(A.fair(id)))
    end
  elseif r and r.auto then
    out[#out + 1] = "No market price to go by yet."
  end
  return out
end

-- ===== the opportunity finder ================================================
-- Runs until it is stopped. It takes the common, stacking items of Midas'
-- newest scan - those with a bait there first (Logic.lua L.Bait), then the
-- rest by the size of their market - and asks the auction house for them one
-- by one, round after round. A scan alone sees a bait only if it stood there at
-- that moment; the finder sees it when it comes. The net starts small and takes
-- on more items with every round. The snipes go first: the finder asks only
-- when none of them is waiting for its turn. It only searches: a row of the
-- list puts the item on a terminal, nothing more.
--
-- The filter (MidasSnipeDB.find, Logic.lua L.FindFilter) decides which items get
-- into the net, and which finds are worth the list.
A.PEND = 6                    -- times the finder looks again for items the client had not loaded
function A.filter() return L.FindFilter(db().find) end

-- does the item pass? listed, ref = its market; nil = the client loads it first
function A.passes(flt, id, listed, ref)
  if not flt then return true end
  local class
  if flt.hide then
    local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if instant then
      local ok, _, _, _, _, _, c = pcall(instant, id)
      if ok then class = c end
    end
  end
  return L.FilterItem(flt, { class = class, listed = listed, ref = ref }, function()
    local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not info then return nil end
    -- asking for an item the client does not hold makes it load it
    local ok, name, _, quality, ilvl, req = pcall(info, id)
    if not ok or type(name) ~= "string" then return nil end
    return { name = name, quality = quality, ilvl = ilvl, req = req }
  end)
end

local function collect()
  local okS, snap = pcall(MidasAPI.GetDepthSnapshot)
  if not okS or type(snap) ~= "table" or type(snap.items) ~= "table" then
    return nil, "No scan yet - press Midas Scan first."
  end
  -- a price scan after the snapshot knows the newer cheapest prices
  local rows
  if MidasAPI.GetLastScanRows then
    local okR, r = pcall(MidasAPI.GetLastScanRows)
    if okR and type(r) == "table" and type(r.items) == "table" and (r.ts or 0) > (snap.ts or 0) then rows = r end
  end
  local ratio = (tonumber(db().baitPct) or DEF.baitPct) / 100
  local flt, missing = A.filter(), 0
  local list, rest, seen = {}, {}, 0
  for id, it in pairs(snap.items) do
    if type(id) == "number" and type(it) == "table" and type(it.levels) == "table"
        and (it.listed or 0) >= FIND_MIN_LISTED then
      seen = seen + 1
      local b
      local newer = rows and rows.items[id]
      if newer then
        local base = L.LadderBase(it.levels, ratio, FIND_MIN_LISTED, FIND_MIN_REF)
        b = L.BaitFromLow(newer.low, newer.qty, base, ratio, FIND_MIN_LISTED, FIND_MIN_REF)
      else
        b = L.Bait(it.levels, ratio, FIND_MIN_LISTED, FIND_MIN_REF)
      end
      if (maxStack(id) or 0) > 1 then
        local ref = L.LadderRef(it.levels)
        local pass = A.passes(flt, id, it.listed, ref or (b and b.ref))
        if pass == nil then missing = missing + 1 end
        if not pass then
          -- the filter keeps it out, or its data is still on the way
        elseif b then
          b.id = id
          list[#list + 1] = b
        else
          -- no bait in the scan: worth a look all the same, the bigger its market the sooner
          if type(ref) == "number" and ref >= FIND_MIN_REF then
            rest[#rest + 1] = { id = id, weight = ref * min(it.listed or 0, 5000) }
          end
        end
      end
    end
  end
  table.sort(list, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.id < b.id
  end)
  table.sort(rest, function(a, b)
    if a.weight ~= b.weight then return a.weight > b.weight end
    return a.id < b.id
  end)
  local hints = #list
  for _, c in ipairs(rest) do list[#list + 1] = c end
  return list, nil, (rows and rows.ts) or snap.ts, seen, hints, missing
end

-- items the client had not loaded: the net is put together again in a moment
function A.pending(missing)
  local f = finder
  f.cut = A.filter() ~= nil
  if missing and missing > 0 and (f.tries or 0) < A.PEND then
    f.tries = (f.tries or 0) + 1
    f.again = now() + 2
  else
    f.again = nil
  end
end

findStop = function(note)
  local f = finder
  if f.phase ~= "verify" then return end
  if f.ticker then f.ticker:Cancel(); f.ticker = nil end
  f.phase, f.cur, f.note = "done", nil, note
  redrawFinder()
end

local function findDone()
  local f = finder
  if f.ticker then f.ticker:Cancel(); f.ticker = nil end
  f.phase, f.cur = "done", nil
  if #f.found > 0 then alert() end
  redrawFinder()
end

-- a new round: what was found is looked at again first, then the net, which
-- takes on more items from the second round on
local function findLap()
  local f = finder
  if f.fresh then            -- Midas scanned meanwhile: its prices order the net anew
    f.fresh = nil
    local list, _, ts, seen, _, missing = collect()
    -- a filter may leave nothing; a scan without items is no reason to stop
    if list and (#list > 0 or A.filter()) then
      f.order, f.ts, f.seen = list, ts, seen or 0
      f.net = max(min(#list, FIND_CHECK), min(#list, f.net or 0))
    end
    A.pending(missing)
  end
  f.lap = (f.lap or 0) + 1
  if f.lap > 1 then f.net = min(#f.order, FIND_NET, f.net + FIND_GROW) end
  local q, have = {}, {}
  for _, b in ipairs(f.found) do
    if not have[b.id] then have[b.id] = true; q[#q + 1] = { id = b.id } end
  end
  for i = 1, min(f.net, #f.order) do
    local c = f.order[i]
    if not have[c.id] then have[c.id] = true; q[#q + 1] = c end
  end
  f.queue, f.idx = q, 0
end

local function findTick()
  local f = finder
  if f.phase ~= "verify" then return end
  if not ahOpen then findStop(); return end
  local t = now()
  if f.cur then
    if t - f.sentAt <= FIND_WAIT then return end
    f.cur = nil               -- no answer: on to the next
  end
  if f.idx >= #f.queue then
    if f.again and t >= f.again then f.fresh = true end
    if #f.order == 0 and not f.fresh then
      if not f.again then findDone() end
      return
    end
    findLap()
    redrawFinder()
  end
  -- the player's searches, Midas' scans and every snipe go first
  if t - (f.sentAt or 0) < FIND_GAP or t < quietUntil or not throttleReady() then return end
  local share = t - (f.sentAt or 0) >= A.FIND_SHARE and L.MayAsk(A.asked, t, A.PACE, A.PACE)
  if not share and not L.MayAsk(A.asked, t, A.PACE_FIND, A.FREE) then return end
  if busyRun() or midasScans() or focusRun(t) or t < (A.hold or 0) then return end
  for _, r in ipairs(runs) do
    if r.pending or armedBuy(r) or (t >= r.due and not share) then return end
  end
  -- an item a snipe watches needs no second look
  while f.idx < #f.queue and runOf(f.queue[f.idx + 1].id) do f.idx = f.idx + 1 end
  if f.idx >= #f.queue then return end
  f.idx = f.idx + 1
  f.cur, f.sentAt = f.queue[f.idx], t
  f.asked = (f.asked or 0) + 1
  own = true
  announce(f.cur.id)
  pcall(AH.SendSearchQuery, makeKey(f.cur.id), priceSort(), false)
  own = false
end

-- the list of one candidate arrived
local function findAnswer(id, rows)
  local f = finder
  if f.phase ~= "verify" or not f.cur or f.cur.id ~= id then return end
  f.cur = nil
  local b
  if rows then
    local ratio = (tonumber(db().baitPct) or DEF.baitPct) / 100
    b = L.Bait(rows, ratio, FIND_MIN_LISTED, FIND_MIN_REF)
    local flt = b and A.filter()
    if flt and not (L.FilterFind(flt, b) and A.passes(flt, id, b.listed, b.ref)) then b = nil end
  end
  local at
  for i, x in ipairs(f.found) do
    if x.id == id then at = i; break end
  end
  if b then
    b.id = id
    if at then
      f.found[at] = b
    else
      f.found[#f.found + 1] = b
      alert()
    end
    table.sort(f.found, function(a, c)
      if a.score ~= c.score then return a.score > c.score end
      return a.id < c.id
    end)
  elseif at then
    table.remove(f.found, at)   -- the bait is gone
  else
    return                      -- nothing there, nothing changed
  end
  redrawFinder()
end

local function findStart()
  local f = finder
  if f.phase == "verify" then return end   -- it runs already
  if f.ticker then f.ticker:Cancel(); f.ticker = nil end
  f.phase, f.cur, f.note, f.found, f.queue, f.idx = "done", nil, nil, {}, {}, 0
  f.order, f.net, f.lap, f.asked, f.sentAt, f.fresh = {}, 0, 0, 0, 0, nil
  f.tries, f.again = 0, nil
  if not ahOpen then
    f.note = "Open the auction house first."
  else
    local list, why, ts, seen, _, missing = collect()
    f.ts, f.seen = ts, seen or 0
    A.pending(missing)
    if not list then
      f.note = why
    elseif #list > 0 or f.again then
      f.order, f.net = list, min(#list, FIND_CHECK)
      f.phase = "verify"
      f.ticker = C_Timer.NewTicker(TICK, findTick)
      findTick()
    end
  end
  redrawFinder()
end

-- The filter from the tab: key and value (nil = no condition). It counts at
-- once: finds that no longer pass go, and a running finder casts its net anew.
function A.setFilter(key, value)
  local d = db()
  if key == nil then
    d.find = nil
  else
    if type(d.find) ~= "table" then d.find = {} end
    d.find[key] = value
    if next(d.find) == nil then d.find = nil end
  end
  local f, flt = finder, A.filter()
  if flt then
    for i = #f.found, 1, -1 do
      local b = f.found[i]
      if not (L.FilterFind(flt, b) and A.passes(flt, b.id, b.listed, b.ref)) then table.remove(f.found, i) end
    end
  end
  if f.phase == "verify" then
    f.queue, f.idx, f.cur, f.fresh, f.tries, f.again = {}, 0, nil, true, 0, nil
  end
  redrawFinder()
end

-- how many of the scan's items the net would hold now: passing, all, still loading
function A.filterCount()
  local list, why, _, _, _, missing = collect()
  if not list then return nil, why end
  return #list, nil, missing or 0
end

-- ===== the item in the auction house window ==================================
-- A click on the dock's item or on a find opens the item in the auction house
-- window too: its name goes into the search box and its offers into the buy
-- view, as if the player had picked it from a search of their own. Only inside
-- a click of the player. The search counts as the module's own, so a running
-- snipe and the finder go on; it is not announced as a background search, so
-- Midas' offer book and price chart follow it.
local function openAtAH(id)
  id = tonumber(id)
  local ahf = AuctionHouseFrame
  if not (id and ahOpen and type(ahf) == "table") then return false end
  local bar = ahf.SearchBar
  local name = itemName(id)
  if type(bar) == "table" and bar.SetSearchText then pcall(bar.SetSearchText, bar, name) end
  if type(ahf.SelectBrowseResult) == "function" then
    own = true
    local ok = pcall(ahf.SelectBrowseResult, ahf, { itemKey = makeKey(id) })
    own = false
    if ok then return true end
  end
  -- a window without that view: the search of the box itself; it holds the
  -- running snipes back like every search of the player, so only without one
  if #runs == 0 and type(bar) == "table" and bar.StartSearch then
    own = true
    local ok = pcall(bar.StartSearch, bar)
    own = false
    return ok and true or false
  end
  return false
end

-- a row of the list: the item goes into the dock and onto a terminal; its buy
-- limit is filled in only when the item has no limits of its own yet
local function pick(b)
  cand = { id = b.id, key = makeKey(b.id) }
  stopNote = nil
  if not runOf(b.id) then
    local buy, sell = limits(b.id)
    if buy <= 0 and sell <= 0 then setLimit(b.id, "buy", b.top) end
  end
  slotAdd(b.id)
  if panel then panel.shownId = nil end
  redraw()
  changed()
end

-- ===== the player's press ====================================================
-- One press, one step: buy at the price shown (a commodity is asked for and
-- bought at once, see A.quoted), confirm where a second press is wanted, buy one
-- auction, or post. Nothing here runs without the press.
-- r: the snipe to take the step for (nil = the one the action button shows).
local function act(r)
  if r == nil then r = lead end
  if not r or not r.live or not ahOpen then return end
  -- the game takes one purchase at a time
  local b = busyRun()
  if b and b ~= r then
    -- an offered price gives way to the press on an armed button only
    if b.phase ~= "confirm" or r.phase ~= "ready" or not r.plan then return end
    cancelQuote(b); rescan(b, "lapsed")
  end
  local p, t = r.plan, now()
  if r.phase == "ready" and p and p.kind == "buy" then
    -- the plan is as old as its answer: gold and budget are asked again now
    if (p.total or 0) > funds() or (p.left and not A.still(r)) then evaluate(r); return end
    focusOn(r, true)          -- the press names the item that counts now
    r.try = { q = p.qty, a = A.ms(r.hitAt), l = p.left and 1 or nil, p = p.check and 2 or nil }
    if p.commodity then
      r.phase, r.phaseAt = "quote", t
      r.one, r.sent, r.trouble = A.onePress(), nil, nil
      p.cap = db().drift == true and not p.left and r.buyMax or nil
      if not A.send("StartCommoditiesPurchase", r) then rescan(r) end
    else
      r.phase, r.phaseAt = "buying", t
      r.try.paidAt = t
      A.owe(r, p)
      if not pcall(AH.PlaceBid, p.auctionID, p.total) then A.unowe(p); rescan(r) end
    end
  elseif r.phase == "confirm" and p then
    if (p.quote or p.total or 0) > funds() then cancelQuote(r); rescan(r, "short"); return end
    A.confirm(r)
  elseif r.phase == "ready" and p and p.kind == "sell" then
    -- the bags as they are now, not as they were when the plan was made
    local have, loc = bagStock(r.id)
    if have <= 0 or not loc then evaluate(r); return end
    local qty = min(p.qty, have)
    if p.sellKind == "commodity" and AH.GetAvailablePostCount then
      local ok, n = pcall(AH.GetAvailablePostCount, loc)
      if ok and type(n) == "number" and n > 0 then qty = min(qty, n) end
    end
    local dur = tonumber(db().duration) or DEF.duration
    r.phase, r.phaseAt = "posting", t
    p.posted = qty
    local ok
    if p.sellKind == "commodity" then
      ok = pcall(AH.PostCommodity, loc, dur, qty, p.price)
    else
      p.posted = 1
      ok = pcall(AH.PostItem, loc, dur, 1, nil, p.price)
    end
    if not ok then rescan(r) end
  elseif r.phase == "scan" and not b and A.check(r) then
    -- the price of a batch is asked for
  elseif r.phase == "scan" and not b then
    -- Nothing to buy or post: the press is a look at the market, now. The item
    -- shown is asked for at once - one question per press, never while an
    -- answer is still open - and the others follow as fast as the line allows.
    local every = max(2, tonumber(db().interval) or DEF.interval)
    if not focusRun(t) then
      for _, x in ipairs(runs) do
        if x ~= r then x.due = 0 end
      end
    end
    -- while the item rests the others go first, so its question waits for its turn;
    -- so it does in a busy minute, or presses in a row would use up the searches
    -- of the other items
    if not r.pending and t - r.sentAt >= FOCUS_GAP and t >= quietUntil and throttleReady() and not midasScans()
        and not A.resting(r, t) and L.MayAsk(A.asked, t, A.FREE, A.FREE) then
      r.due = t + every
      sendQuery(r)
    else
      r.due = min(r.due, r.sentAt + FOCUS_GAP)   -- with the next look that may ask
    end
  end
  redraw()
end

-- The press on the action button - the dock's or the one of the terminals, both
-- are the same button at two places. It rests for a moment after it turned to
-- another item: a press already under way was not meant for that one.
local function press()
  if leadAt and now() - leadAt < LEAD_GUARD then return end
  act()
end
wheelPress = press

-- ===== what the player opens =================================================
-- The item the player opens is the one the dock offers to watch. Snipes that
-- run go on: they ask for their own items and need no window for it.
local function onUserSearch(key)
  if type(key) ~= "table" or type(key.itemID) ~= "number" then return end
  if not cand or cand.id ~= key.itemID then stopNote = nil end
  cand = { id = key.itemID, key = copyKey(key) }
  if #runs > 0 or finder.phase == "verify" then quietUntil = now() + QUIET end
  redraw()
  changed()
end

-- a search of the player or of another addon goes first: the snipes wait a moment
local function onUserBrowse()
  if #runs > 0 or finder.phase == "verify" then quietUntil = now() + QUIET end
end


-- The hooks go on the first time the module is switched on. A hook cannot come
-- off again, so each one looks at the switch itself.
local hooked = false
local function hookAH()
  if hooked or not hooksecurefunc then return end
  hooked = true
  for _, fn in ipairs({ "SendSearchQuery", "SendSellSearchQuery" }) do
    if type(AH[fn]) == "function" then
      hooksecurefunc(AH, fn, function(key)
        if not active then return end
        A.asked[#A.asked + 1] = now()     -- every search counts against the game's limit
        if #A.asked > 200 then table.remove(A.asked, 1) end
        if not own then onUserSearch(key) end
      end)
    end
  end
  -- a purchase begun elsewhere (the game's own window, another addon) gets an
  -- answer that looks like the module's: then the price is shown before it is paid
  if type(AH.StartCommoditiesPurchase) == "function" then
    hooksecurefunc(AH, "StartCommoditiesPurchase", function(id, qty)
      if not active or A.calling then return end
      A.doubt(qty)
      local r = busyRun()
      if r and r.phase == "quote" then r.one = false end
    end)
    -- its answers are not those of a purchase of the module that came to nothing
    if type(AH.ConfirmCommoditiesPurchase) == "function" then
      hooksecurefunc(AH, "ConfirmCommoditiesPurchase", function() if active and not A.calling then A.hung = {} end end)
    end
  end
  for _, fn in ipairs({ "SendBrowseQuery", "SearchForItemKeys", "SearchForFavorites" }) do
    if type(AH[fn]) == "function" then
      hooksecurefunc(AH, fn, function() if active and not own then onUserBrowse() end end)
    end
  end
end

-- ===== the look ==============================================================
-- The dock is drawn like Midas' own docks at the auction house: with Midas'
-- building blocks while its window files are loaded (MidasAPI.UI), with plain
-- ones in the same colours otherwise.
local FLAT = { bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8",
               tile = false, edgeSize = 1, insets = { left = 1, right = 1, top = 1, bottom = 1 } }
local PLAIN = {
  bg0 = { 0.070, 0.061, 0.045 }, bg1 = { 0.096, 0.084, 0.061 }, bg2 = { 0.126, 0.110, 0.078 },
  border = { 0.27, 0.22, 0.13 }, borderlt = { 0.45, 0.37, 0.20 }, accent = { 0.91, 0.70, 0.29 },
  green = { 0.36, 0.82, 0.47 }, red = { 0.94, 0.39, 0.35 },
  text = { 0.97, 0.95, 0.90 }, sub = { 0.76, 0.72, 0.62 }, muted = { 0.52, 0.48, 0.39 },
  hover = { 0.19, 0.165, 0.115 },
}
local C = PLAIN
local kit                   -- MidasAPI.UI, false without the window files

local function look()
  if kit ~= nil then return end
  kit = false
  if MidasAPI.Has("modules.ui") and type(MidasAPI.UI) == "table" then
    kit = MidasAPI.UI
    local okC, cols = pcall(kit.Colors)
    if okC and type(cols) == "table" then C = cols end
  end
end

local function rgb(key, alpha)
  local c = C[key] or PLAIN[key] or PLAIN.text
  return c[1], c[2], c[3], alpha or 1
end

local function mkText(parent, size, color, weight)
  local fs
  if kit then
    local okT, v = pcall(kit.Text, parent, size, color, weight)
    if okT then fs = v end
  end
  if not fs then
    local large = size == "h1" or (type(size) == "number" and size >= 14)
    fs = parent:CreateFontString(nil, "OVERLAY", large and "GameFontNormalLarge" or "GameFontHighlightSmall")
    fs:SetTextColor(rgb(color or "text"))
    fs:SetWordWrap(false)
  end
  return fs
end

local function mkSurface(parent, fillKey, borderKey, kind, name)
  local fr = CreateFrame(kind or "Frame", name, parent, "BackdropTemplate")
  fr:SetBackdrop(FLAT)
  fr:SetBackdropColor(rgb(fillKey or "bg1"))
  fr:SetBackdropBorderColor(rgb(borderKey or "border"))
  return fr
end

local function mkButton(parent, label, w, h)
  if kit then
    local okB, b = pcall(kit.Button, parent, label, w, h)
    if okB and b then return b end
  end
  local b = mkSurface(parent, "bg2", "border", "Button")
  b:SetSize(w, h)
  b.text = mkText(b, "body", "text", "medium")
  b.text:SetPoint("CENTER", 0, 0)
  b.text:SetText(label)
  b:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(rgb("accent"))
    self.text:SetTextColor(rgb("accent"))
  end)
  b:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(rgb("border"))
    self.text:SetTextColor(rgb("text"))
  end)
  return b
end

local function tipOn(owner, title, lines)
  owner:HookScript("OnEnter", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(title, 1, 1, 1)
    for _, line in ipairs(lines) do GameTooltip:AddLine(line, 0.82, 0.85, 0.92, true) end
    GameTooltip:Show()
  end)
  owner:HookScript("OnLeave", function(self)
    if GameTooltip and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)
end

-- the small x of Midas' docks: grey, red under the mouse
local function mkClose(parent, onClick)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(20, 20)
  b.text = mkText(b, 17, "sub", "medium")
  b.text:SetPoint("CENTER", 0, 0)
  b.text:SetText("\195\151")
  b:SetScript("OnEnter", function(self) self.text:SetTextColor(rgb("red")) end)
  b:SetScript("OnLeave", function(self) self.text:SetTextColor(rgb("sub")) end)
  b:SetScript("OnClick", onClick)
  return b
end

-- ===== the key of the action button ==========================================
-- A window over the whole screen that waits for one key and stores it. It takes
-- the keyboard only while it is open; Esc or a left click leaves it.
do
  local ask
  local ALONE = { LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true,
                  LMETA = true, RMETA = true, UNKNOWN = true }
  local function store(k)
    db().key = k
    ask:Hide()
    syncWheel()
    redraw()
    changed()
  end
  local function take(k)
    store((IsAltKeyDown() and "ALT-" or "") .. (IsControlKeyDown() and "CTRL-" or "")
      .. (IsShiftKeyDown() and "SHIFT-" or "") .. k)
  end
  function A.askKey()
    look()
    if not ask then
      ask = CreateFrame("Frame", "MidasSnipeKey", UIParent)
      ask:Hide()
      ask:SetAllPoints(UIParent)
      ask:SetFrameStrata("FULLSCREEN_DIALOG")
      ask:EnableMouse(true)
      local box = mkSurface(ask, "bg0", "accent")
      box:SetSize(460, 96)
      box:SetPoint("CENTER", 0, 80)
      ask.big = mkText(box, 15, "text", "semi")
      ask.big:SetPoint("TOP", 0, -18)
      ask.big:SetText("Press the key for the action button")
      ask.small = mkText(box, "small", "sub")
      ask.small:SetPoint("TOP", 0, -46)
      ask.now = mkText(box, "small", "muted")
      ask.now:SetPoint("TOP", 0, -66)
      ask.now:SetText("Backspace: no key  \194\183  Esc: leave it as it is")
      ask:SetScript("OnKeyDown", function(self, k)
        if ALONE[k] then return end
        if k == "ESCAPE" then self:Hide()
        elseif k == "BACKSPACE" then store(nil)
        elseif k == "ENTER" then self.small:SetText("Enter stays with the chat - pick another key.")
        else take(k) end
      end)
      ask:SetScript("OnMouseDown", function(self, b)
        if b == "LeftButton" or b == "RightButton" then self:Hide(); return end
        local n = b == "MiddleButton" and "3" or tostring(b):match("^Button(%d+)$")
        if n then take("BUTTON" .. n) end
      end)
      ask:EnableKeyboard(true)
    end
    ask.small:SetText("Now: " .. (A.key() or "no key") .. ". Shift, Ctrl and Alt can be part of it.")
    ask:Show()
  end
end

-- ===== the dock ==============================================================
-- A flat strip docked to the auction house window, like Midas' sell helper.
-- It looks for a free place of its own (placePanel): it never lies on the
-- auction house window, on Midas' Scan button, its docks or their places.
local HEAD = "LIVE SNIPE"
A.TIP = {
  "Sets Buy to and Sell from for this item by itself and keeps them moving with the market while its snipe runs.",
  "Buy to lies a share below the normal price or the sell wall, whichever is lower, Sell from at the first sell wall or just under the cheapest regular offer - Settings > Live Snipe says which.",
  "Typing a limit switches Auto off for the item. Buying and posting stay your press.",
}
local CLOSE_TIP = "Hides the dock until your next auction house visit. "
  .. "Settings > Live Snipe > Dock at the auction house turns it off for good."

-- one note in the chat the first time the x is used (as Midas' docks do)
A.LEAST_TIP = {
  "BUY arms only when at least this many units stand within your buy limit. Empty: any number.",
  "Bait is mostly a single unit. Buying it takes the button several seconds, and the big offers of those who undercut it come in just that time. Left alone, the item is asked for more often while the bait stands.",
  "SELL waits as long as the bait stands below your sell limit.",
}
A.MOST_TIP = {
  "The most units this snipe buys, counted from Start. Empty: as many as your limit, your gold and the budget allow.",
  "Once they are bought, BUY rests. Start or a new number counts from zero. Selling goes on.",
}
A.LOT_TIP = {
  "How many units one press on SELL posts. Empty: everything in your bags.",
  "With a number set, the next lot is offered only when your last post is sold.",
}

local function closeHint()
  local d = db()
  if d.closeHint then return end
  d.closeHint = true
  say("dock hidden until your next auction house visit; running snipes go on, see the Live Snipe tab. Settings > Live Snipe turns the dock off for good.")
end

-- ===== items behave as on every Midas page ===================================
-- Hover: the item's tooltip (Midas adds its lines to it). Click: its chart.
-- Right-click: Midas' item menu. A click with Shift, Ctrl or Alt goes to the
-- game's own item click - the chat link, and with it Midas' click shortcuts.
local function itemLink(id)
  id = tonumber(id)
  if not id then return nil end
  local link
  if C_Item and C_Item.GetItemInfo then link = select(2, C_Item.GetItemInfo(id)) end
  if not link and GetItemInfo then link = select(2, GetItemInfo(id)) end
  return type(link) == "string" and link or nil
end

-- At the item's icon in the tab: beside it on the left, so the row stays
-- readable; without room there below it, and near the screen's bottom above it.
local TIP_ROOM_W, TIP_ROOM_H = 360, 420
local function tipAtIcon(owner, icon)
  local k = owner:GetEffectiveScale() / GameTooltip:GetEffectiveScale()
  local left, bottom = icon:GetLeft(), icon:GetBottom()
  GameTooltip:ClearAllPoints()
  if left and left * k >= TIP_ROOM_W then
    GameTooltip:SetPoint("TOPRIGHT", icon, "TOPLEFT", -6, 0)
  elseif bottom and bottom * k < TIP_ROOM_H then
    GameTooltip:SetPoint("BOTTOMLEFT", icon, "TOPRIGHT", 4, 4)
  else
    GameTooltip:SetPoint("TOPLEFT", icon, "BOTTOMRIGHT", 4, -4)
  end
end

-- The owner is the hovered button, never the Midas window: Midas leaves its
-- lines and the price chart off a tooltip that belongs to its window.
local function itemTipAt(owner, id, anchor, icon)
  id = tonumber(id)
  if not (GameTooltip and id) then return false end
  GameTooltip:SetOwner(owner, icon and "ANCHOR_NONE" or anchor or "ANCHOR_RIGHT")
  if icon then tipAtIcon(owner, icon) end
  local shown = false
  if GameTooltip.SetItemByID then shown = pcall(GameTooltip.SetItemByID, GameTooltip, id) end
  if not shown and GameTooltip.SetHyperlink then
    shown = pcall(GameTooltip.SetHyperlink, GameTooltip, "item:" .. id)
  end
  if not shown then GameTooltip:SetText(itemName(id)) end
  GameTooltip:Show()
  return true
end

local function modDown()
  return (IsShiftKeyDown and IsShiftKeyDown()) or (IsControlKeyDown and IsControlKeyDown())
    or (IsAltKeyDown and IsAltKeyDown()) or false
end

-- true: the click carried a modifier and went to the game's item click
local function modClick(id)
  if not modDown() then return false end
  local link = itemLink(id)
  if link and HandleModifiedItemClick then HandleModifiedItemClick(link) end
  return true
end

-- The chart and the item menu are Midas' own: asked for through this module's
-- command, inside the player's click (never from a timer).
local function ask(what, id)
  local cmd = SlashCmdList and SlashCmdList.MIDAS
  if cmd and tonumber(id) then cmd("snipe " .. what .. " " .. tonumber(id)) end
end

local function itemClick(id, mouse, plain)
  if not id or modClick(id) then return end
  if GameTooltip then GameTooltip:Hide() end
  if mouse == "RightButton" then
    ask("menu", id)
  elseif plain then
    plain()
  else
    ask("chart", id)
  end
end

-- a line "title   [ g ][ s ][ c ]"; onChange(copper) on the player's typing
local BOX_H = 22
-- spec (optional): label = width of the title, boxes = { g, s, c } widths,
-- track = the dock's fields (the dock keeps its item while one holds the cursor)
-- A click anywhere outside an open money field closes it, and closing takes
-- its value over. The game itself leaves a field open until another one is
-- clicked; the watcher listens only while a field is open.
local openRows, clickAway = {}, nil
local function watchClicks()
  local any = next(openRows) ~= nil
  if any and not clickAway then
    clickAway = CreateFrame("Frame")
    clickAway:SetScript("OnEvent", function()
      for row in pairs(openRows) do
        local over
        for _, eb in ipairs(row.boxes) do
          local box = eb:GetParent()
          if box and box.IsMouseOver and box:IsMouseOver() then over = true end
        end
        if not over then row:Unfocus() end
      end
    end)
  end
  if clickAway then
    if any then pcall(clickAway.RegisterEvent, clickAway, "GLOBAL_MOUSE_DOWN")
    else pcall(clickAway.UnregisterEvent, clickAway, "GLOBAL_MOUSE_DOWN") end
  end
end

local function moneyRow(parent, x, y, title, onChange, spec)
  local row = { focus = 0 }
  -- Typing changes nothing yet: the value counts with Enter or when the field
  -- is left. Esc puts the old value back. Half an entry (14 on its way to 24)
  -- must never reach a running snipe.
  local function commit()
    if not row.dirty then return end
    row.dirty = false
    local v = row.read()
    row.value = v
    onChange(v)
  end
  local labelW = spec and spec.label or 96
  local wide = spec and spec.boxes or { 62, 42, 42 }
  local track = spec and spec.track or false
  local t = mkText(parent, "small", "sub")
  t:SetPoint("TOPLEFT", x, y - 5)
  t:SetWidth(labelW - 2)
  t:SetJustifyH("LEFT")
  t:SetText(title)
  row.label, row.labelW = t, labelW - 2
  local boxes = {}
  -- spec.qty: one box holding a number of units instead of gold, silver, copper
  local units = spec and spec.qty or false
  local function read()
    if units then return floor(tonumber(boxes[1]:GetText()) or 0) end
    return L.Copper(boxes[1]:GetText(), boxes[2]:GetText(), boxes[3]:GetText())
  end
  row.read = read
  -- the numbers in the size of Midas' body text; two digits fit with room
  local probe = mkText(parent, "body", "text", "medium")
  probe:Hide()
  local font, size, flags = probe:GetFont()
  local bx = x + labelW
  local defs = { { "g", wide[1], 5 }, { "s", wide[2], 2 }, { "c", wide[3], 2 } }
  if units then defs = { { spec.bare and "" or "x", wide[1], 5 } } end
  for i, def in ipairs(defs) do
    local box = mkSurface(parent, "bg0", "border")
    box:SetSize(def[2], BOX_H)
    box:SetPoint("TOPLEFT", bx, y)
    box:EnableMouse(true)
    local unit = mkText(box, "small", "muted")
    unit:SetPoint("RIGHT", -5, 0)
    unit:SetText(def[1])
    local eb = CreateFrame("EditBox", nil, box)
    eb:SetPoint("LEFT", 5, 0)
    eb:SetPoint("RIGHT", (spec and spec.bare) and -5 or -15, 0)
    eb:SetHeight(BOX_H - 2)
    if font then eb:SetFont(font, size or 12, flags or "") else eb:SetFontObject("GameFontHighlight") end
    eb.room = (spec and spec.bare) and 11 or 21      -- the field's width less the room for its digits
    eb.digits = units and 3 or min(4, def[3])        -- so many shall fit; a longer entry scrolls
    eb:SetTextColor(rgb("text"))
    eb:SetJustifyH("RIGHT")
    eb:SetAutoFocus(false)
    eb:SetNumeric(true)
    eb:SetMaxLetters(def[3])
    eb:SetScript("OnEnterPressed", function(self) self:ClearFocus(); commit() end)
    eb:SetScript("OnEscapePressed", function(self)
      if row.dirty then row:Set(row.value) end
      self:ClearFocus()
    end)
    eb:SetScript("OnTabPressed", function() boxes[i % #defs + 1]:SetFocus() end)
    -- only the player's typing counts, never the filling in of row:Set
    eb:SetScript("OnTextChanged", function(_, user) if user and not row.filling then row.dirty = true end end)
    -- the click that opens a field marks its whole entry, so typing replaces
    -- it; a further click into the open field sets the cursor as usual
    eb:SetScript("OnEditFocusGained", function(self)
      self:HighlightText()
      box:SetBackdropBorderColor(rgb("accent"))
      row.focus = row.focus + 1
      openRows[row] = true
      watchClicks()
      if track then typing = typing + 1 end
    end)
    eb:SetScript("OnEditFocusLost", function(self)
      self:HighlightText(0, 0)
      box:SetBackdropBorderColor(rgb("border"))
      row.focus = max(0, row.focus - 1)
      if row.focus == 0 then openRows[row] = nil; watchClicks() end
      commit()
      if track then typing = max(0, typing - 1) end
    end)
    -- a click anywhere in the field, also on its unit letter, starts typing
    box:SetScript("OnMouseDown", function() eb:SetFocus() end)
    boxes[i] = eb
    row.box, row.unit = row.box or box, row.unit or unit
    bx = bx + def[2] + 3
  end
  function row:Set(copper)
    row.value, row.dirty = copper, false
    if units then
      row.filling = true
      boxes[1]:SetText((copper or 0) >= 1 and tostring(floor(copper)) or "")
      row.filling = false
      return
    end
    local g, s, c = L.Split(copper)
    local empty = (copper or 0) <= 0
    row.filling = true
    boxes[1]:SetText((empty or g == 0) and "" or tostring(g))
    boxes[2]:SetText((empty or (g == 0 and s == 0)) and "" or tostring(s))
    boxes[3]:SetText(empty and "" or tostring(c))
    row.filling = false
  end
  function row:Unfocus()
    for _, eb in ipairs(boxes) do eb:ClearFocus() end
    commit()
  end
  row.boxes = boxes
  -- An EditBox does not follow the text size by itself: its digits take the size
  -- of the probe, as far as the fields of the line have room for it.
  function row:Fit()
    local file, full, fl = probe:GetFont()
    if not file or type(full) ~= "number" then return end
    local s = full
    for _, eb in ipairs(boxes) do
      probe:SetText(("8"):rep(eb.digits))
      local w, bw = probe:GetStringWidth(), eb:GetParent():GetWidth()
      if type(w) == "number" and type(bw) == "number" and w > bw - eb.room then
        s = min(s, floor(full * (bw - eb.room) / w * 2) / 2)
      end
    end
    s = max(s, min(full, 12))
    for _, eb in ipairs(boxes) do eb:SetFont(file, s, fl or "") end
    -- the dock's names step back in size before they are cut off (a terminal's: Page.lua fitLabel)
    if not track then return end
    local tf, ts, tl = t:GetFont()
    local tw = (t.GetUnboundedStringWidth or t.GetStringWidth)(t)
    if tf and type(ts) == "number" and type(tw) == "number" and tw > row.labelW then
      t:SetFont(tf, max(min(ts, 11), floor(ts * row.labelW / tw * 2) / 2), tl or "")
    end
  end
  if kit and kit.OnTextSize then kit.OnTextSize(function() row:Fit() end) end
  row:Fit()
  return row
end

-- The free place. Blocked are the auction house window, everything of it that
-- sticks out (tabs, buttons of Midas and of other addons) and the places Midas
-- keeps for its own docks, shown or not. All rectangles in the window's units.
local function dockBlocks(host, hl, hr, ht, hb)
  local hs = host:GetEffectiveScale()
  if type(hs) ~= "number" or hs <= 0 then hs = 1 end
  local screen
  local ul, ur, ut, ub = UIParent:GetLeft(), UIParent:GetRight(), UIParent:GetTop(), UIParent:GetBottom()
  local us = UIParent:GetEffectiveScale()
  if ur and ut and type(us) == "number" then
    local k = us / hs
    screen = { l = (ul or 0) * k, r = ur * k, t = ut * k, b = (ub or 0) * k }
  end
  local blocks = {
    { l = hl, r = hr, t = ht, b = hb },                       -- the auction house window
    { l = hl, r = hr, t = hb, b = hb - SELL_ZONE },           -- its tabs, Midas' sell helper
    { l = hr - 2, r = hr + SIDE_ZONE, t = ht, b = hb },       -- Midas' offer book and price chart
    { l = hr - 182, r = hr, t = ht + 44, b = ht },            -- the Midas Scan button
  }
  for _, ch in ipairs({ host:GetChildren() }) do
    if ch ~= panel and ch.IsShown and ch:IsShown() and ch.GetLeft then
      local l, r, t, b = ch:GetLeft(), ch:GetRight(), ch:GetTop(), ch:GetBottom()
      if l and r and t and b then
        local cs = ch:GetEffectiveScale()
        local k = (type(cs) == "number" and cs > 0) and cs / hs or 1
        l, r, t, b = l * k, r * k, t * k, b * k
        local sticksOut = l < hl or r > hr or t > ht or b < hb
        local wholeScreen = screen and (r - l) >= (screen.r - screen.l) * 0.9
          and (t - b) >= (screen.t - screen.b) * 0.9
        if sticksOut and not wholeScreen then blocks[#blocks + 1] = { l = l, r = r, t = t, b = b } end
      end
    end
  end
  return blocks, screen
end

-- The dock follows Midas' "Text size" as a whole: fields, buttons and texts grow
-- together, so nothing is cut off. These are the scales to try, the setting
-- first; where there is no room for it the dock stays smaller.
function A.dockScales()
  local want = kit and kit.SetTextSize and kit.TextSize() or 1
  local out, k = { want }, want
  while k > 1 do
    k = max(1, floor((k - 0.05) * 20 + 0.5) / 20)
    out[#out + 1] = k
  end
  return out, want
end

-- In a dock smaller than the setting the texts make up for it, up to the 130 %
-- its lines have room for.
function A.scaleDock(k, want)
  local f = panel
  f.k, f.want = k, want
  f:SetScale(k)
  f.small = k * 1.3 < want
  if kit and kit.SetTextSize then
    kit.SetTextSize(f, k >= want and 1 or min(1.3, want / k))
    for _, row in ipairs({ f.buy, f.sell, f.budget, f.most, f.lot }) do row:Fit() end
    local fs = f.find.text
    local file, size, fl = fs:GetFont()
    local w = fs:GetStringWidth()
    if file and type(size) == "number" and type(w) == "number" and w > 110 then
      fs:SetFont(file, max(min(size, 12), floor(size * 110 / w * 2) / 2), fl or "")
    end
  end
end

local function freeSlot(host, hl, hr, ht, hb)
  local blocks, screen = dockBlocks(host, hl, hr, ht, hb)
  -- first with room for the list of opportunities, then the strip alone
  for pass = 1, 2 do
    for _, k in ipairs((A.dockScales())) do
      local w, h, noList = DOCK_W * k, ((pass == 1) and (DOCK_H + LIST_H) or DOCK_H) * k, pass == 2
      local cands = {}
      local function add(l, t) cands[#cands + 1] = { l = l, r = l + w, t = t, b = t - h, noList = noList, k = k } end
      add(hl + 12, hb - SELL_ZONE - 4)               -- below the auction house
      add(hr + SIDE_ZONE + 2, ht - 12)               -- right of Midas' docks
      add(hl - 2 - w, ht - 12)                       -- left of the auction house
      add(hl, ht + 4 + h)                            -- above it
      local _, slot = L.PickSlot(cands, blocks, screen)
      if slot then return slot end
    end
  end
  return nil
end

-- At the player's own place: the largest scale that stays on the screen and
-- covers nothing the dock does not cover at 100 % as well.
function A.ownScale(host, x, y)
  local scales, want = A.dockScales()
  local hl, hr, ht, hb = host:GetLeft(), host:GetRight(), host:GetTop(), host:GetBottom()
  if want <= 1 or not (hl and hr and ht and hb) then return want end
  local blocks, screen = dockBlocks(host, hl, hr, ht, hb)
  local function rect(k) return { l = hl + x, r = hl + x + DOCK_W * k, t = ht + y, b = ht + y - DOCK_H * k } end
  local real = {}
  for i, b in ipairs(blocks) do
    -- 2 to 4 are places kept free for Midas' docks, not docks that are there
    if (i == 1 or i > 4) and not L.Overlaps(rect(1), b) then real[#real + 1] = b end
  end
  for _, k in ipairs(scales) do
    if L.PickSlot({ rect(k) }, real, screen) then return k end
  end
  return 1
end

placePanel = function()
  local f = panel
  if not f then return end
  local host = f.host
  f:ClearAllPoints()
  f.tight = false
  local _, want = A.dockScales()
  local pos = db().pos
  if type(pos) == "table" and type(pos[1]) == "number" and type(pos[2]) == "number" then
    -- the player's own place, kept relative to the auction house window
    local k = A.ownScale(host, pos[1], pos[2])
    A.scaleDock(k, want)
    f:SetPoint("TOPLEFT", host, "TOPLEFT", pos[1] / k, pos[2] / k)   -- offsets count in the dock's own units
    f.noList = false
    return
  end
  local hl, hr, ht, hb = host:GetLeft(), host:GetRight(), host:GetTop(), host:GetBottom()
  local slot
  if hl and hr and ht and hb then slot = freeSlot(host, hl, hr, ht, hb) end
  if slot then
    A.scaleDock(slot.k, want)
    f:SetPoint("TOPLEFT", host, "TOPLEFT", floor(slot.l - hl + 0.5) / slot.k, floor(slot.t - ht + 0.5) / slot.k)
    f.noList = slot.noList and true or false
  else
    local k = min(1, want)
    A.scaleDock(k, want)
    f:SetPoint("TOPLEFT", host, "BOTTOMLEFT", 12 / k, -(SELL_ZONE + 4) / k)
    f.noList = false
    f.tight = (hl and hr and ht and hb) and true or false
  end
end

-- The item the dock shows and its snipe (nil = it does not run). While the
-- player types in the dock's fields the item stays, whatever arms elsewhere.
local function dockItem()
  if typing > 0 and panel and panel.shownId then return panel.shownId, runOf(panel.shownId) end
  local r = leadRun()
  if r then return r.id, r end
  if cand then return cand.id, nil end
  return nil, nil
end

-- the armed snipes the button does not serve yet, in the order it will
function A.queue()
  local out = {}
  for _, r in ipairs(runs) do
    if r ~= lead and A.armed(r) then out[#out + 1] = r end
  end
  table.sort(out, A.ahead)
  return out
end

-- The player picks an armed item: the button turns to it. Nothing is bought or
-- posted by the pick, and a purchase under way is finished first.
function A.serve(id)
  local r = runOf(id)
  if not (r and A.armed(r)) then return false end
  A.first = { r = r, at = now() }
  -- its offers are asked for first, so they stay fresh; the pick ends a rest
  if armedBuy(r) then A.fresh(r); focusOn(r, true) end
  redraw()
  return true
end

-- an action button: one place, the function follows the market
local DOCK_ROW = { track = true }
local function mkAction(parent, name, w, h)
  local a = mkSurface(parent, "bg1", "border", "Button", name)
  a:SetSize(w, h)
  a:RegisterForClicks("LeftButtonDown")
  local tall = h >= 60
  a.big = mkText(a, tall and 18 or 15, "muted", "semi")
  a.big:SetPoint("CENTER", 0, tall and 14 or 8)
  a.small = mkText(a, "tiny", "sub")
  a.small:SetPoint("TOP", a, "CENTER", 0, tall and 0 or -3)
  a.small:SetWidth(w - 10)
  a.small:SetWordWrap(tall)
  a.small:SetJustifyH("CENTER")
  return a
end
local function buildPanel(host)
  look()
  local f = mkSurface(host, "bg0", "border", "Frame", "MidasSnipeFrame")
  panel = f
  f.host = host
  f:SetBackdropColor(rgb("bg0", 0.97))
  f:SetSize(DOCK_W, DOCK_H)
  f:SetFrameLevel((host:GetFrameLevel() or 0) + 10)
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self) self:StartMoving() end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local l, t, hl, ht = self:GetLeft(), self:GetTop(), host:GetLeft(), host:GetTop()
    local k = self.k or 1
    if l and t and hl and ht then db().pos = { floor(l * k - hl + 0.5), floor(t * k - ht + 0.5) } end
    placePanel()
    redraw()
  end)
  f:Hide()

  f.head = mkText(f, "tiny", "muted", "medium")
  f.head:SetPoint("TOPLEFT", 10, -7)
  f.head:SetText(HEAD)
  f.note = mkText(f, "tiny", "muted")
  f.note:SetPoint("TOPRIGHT", -28, -7)
  f.note:SetText("x hides the dock until your next visit  \194\183  Settings > Live Snipe turns it off")
  local close = mkClose(f, function()
    f:Hide()
    syncWheel()
    closeHint()
    redraw()
    changed()
  end)
  close:SetPoint("TOPRIGHT", -3, -1)
  close:SetFrameLevel((f:GetFrameLevel() or 0) + 5)
  tipOn(close, "Close", { CLOSE_TIP })
  f.close = close

  -- the item
  f.icon = f:CreateTexture(nil, "ARTWORK")
  f.icon:SetSize(28, 28)
  f.icon:SetPoint("TOPLEFT", 10, -24)
  f.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  f.name = mkText(f, "body", "text", "semi")
  f.name:SetPoint("TOPLEFT", 44, -24)
  f.name:SetWidth(156)
  f.name:SetJustifyH("LEFT")
  f.market = mkText(f, "small", "sub")
  f.market:SetPoint("TOPLEFT", 44, -40)
  f.market:SetWidth(156)
  f.market:SetJustifyH("LEFT")
  f.session = mkText(f, "tiny", "sub")
  f.session:SetPoint("TOPLEFT", 10, -60)
  f.session:SetWidth(190)
  f.session:SetJustifyH("LEFT")
  f.hint = mkText(f, "tiny", "muted")
  f.hint:SetPoint("TOPLEFT", 10, -76)
  f.hint:SetWidth(190)
  f.hint:SetJustifyH("LEFT")

  -- icon and name are the item, as on every Midas page: tooltip, menu, click
  -- shortcuts; a plain click opens it in the auction house window (search box
  -- and offers), and the chart where that window has no such view
  local ib = CreateFrame("Button", nil, f)
  f.item = ib
  ib:SetPoint("TOPLEFT", 8, -22)
  ib:SetSize(194, 32)
  ib:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  ib.glow = ib:CreateTexture(nil, "HIGHLIGHT")
  ib.glow:SetPoint("TOPLEFT", 2, -2)
  ib.glow:SetSize(28, 28)
  ib.glow:SetColorTexture(1, 1, 1, 0.18)
  ib:SetScript("OnEnter", function(self)
    local id = dockItem()
    if id then itemTipAt(self, id, "ANCHOR_TOPLEFT") end
  end)
  ib:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  ib:SetScript("OnClick", function(_, mouse)
    local id = dockItem()
    if id then
      itemClick(id, mouse, function() if not openAtAH(id) then ask("chart", id) end end)
    end
  end)

  -- the limits
  f.buy = moneyRow(f, 210, -22, "Buy at or below", function(c) limitChanged("buy", c) end, DOCK_ROW)
  f.sell = moneyRow(f, 210, -46, "Sell at or above", function(c) limitChanged("sell", c) end, DOCK_ROW)
  f.budget = moneyRow(f, 210, -70, "Budget (0 = off)", function(c)
    budgetSet(c)
    for _, r in ipairs(runs) do evaluate(r) end
  end, DOCK_ROW)

  f.toggle = mkButton(f, "Start", 74, 22)
  f.toggle:SetPoint("TOPLEFT", 466, -22)
  f.toggle:SetScript("OnClick", function()
    f.buy:Unfocus(); f.sell:Unfocus(); f.budget:Unfocus(); f.lot:Unfocus(); f.most:Unfocus()
    local r = f.lead
    -- after a stop the dock may show the next snipe: a double click stops one only
    if r and r.live and A.stopAt and now() - A.stopAt < 0.6 then return end
    if r and r.live then stopRun(r, "Stopped.") else start(f.shownId or nil) end
  end)

  -- Auto: the limits of the item shown come from its market
  f.auto = mkButton(f, "Auto", 40, 22)
  f.auto:SetPoint("TOPLEFT", 544, -22)
  f.auto:SetScript("OnClick", function()
    f.buy:Unfocus(); f.sell:Unfocus()
    local id = f.shownId or (cand and cand.id)
    if id then A.set(id, not A.is(id)) end
  end)
  f.auto:HookScript("OnEnter", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Automatic limits", 1, 1, 1)
    for _, line in ipairs(A.TIP) do GameTooltip:AddLine(line, 0.82, 0.85, 0.92, true) end
    local id = f.shownId or (cand and cand.id)
    for _, line in ipairs(id and A.lines(id) or {}) do GameTooltip:AddLine(line, 1, 1, 1, true) end
    GameTooltip:Show()
  end)
  f.auto:HookScript("OnLeave", function(self)
    if GameTooltip and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    f.autoOn = nil            -- the hover painted the label: paint its state again
    redraw()
  end)

  -- the units to buy at most, and the units one post holds
  f.most = moneyRow(f, 466, -46, "Buy", function(n) A.setMost(nil, n) end,
    { track = true, label = 22, boxes = { 34 }, qty = true, bare = true })
  tipOn(f.most.box, "Units to buy", A.MOST_TIP)
  f.lot = moneyRow(f, 524, -46, "Post", function(n) A.setLot(nil, n) end,
    { track = true, label = 27, boxes = { 33 }, qty = true, bare = true })
  tipOn(f.lot.box, "Units per post", A.LOT_TIP)

  f.find = mkButton(f, "Opportunity Finder", 118, 22)
  f.find:SetPoint("TOPLEFT", 466, -70)
  f.find:SetScript("OnClick", function()
    if not f.noList then flyout:Show() end
    findStart()
  end)
  tipOn(f.find, "Snipe Opportunity Finder", {
    "Watches the common items of your newest Midas scan for bait - a few units far below the market - round after round, and takes on more items with every round.",
    "It runs until you close its list or the auction house, and lets the snipes go first. It only searches. A click on a find puts the item on a terminal." })

  -- the action button: one place, the function follows the market
  local a = mkAction(f, "MidasSnipeAction", 186, 70)
  f.action = a
  a:SetPoint("TOPLEFT", 590, -22)
  a:SetScript("OnClick", press)

  -- the list of opportunities, below the dock
  local fl = mkSurface(f, "bg0", "border", "Frame", "MidasSnipeFinder")
  flyout = fl
  fl:SetBackdropColor(rgb("bg0", 0.97))
  fl:SetSize(DOCK_W, LIST_H)
  fl:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 0, 1)
  fl:EnableMouse(true)
  fl.head = mkText(fl, "tiny", "muted", "medium")
  fl.head:SetPoint("TOPLEFT", 10, -7)
  fl.head:SetText("SNIPE OPPORTUNITIES  \194\183  cheap units / next regular price  \194\183  click: into the dock")
  local fclose = mkClose(fl, function() findStop(); fl:Hide() end)
  fclose:SetPoint("TOPRIGHT", -3, -1)
  fl.close = fclose
  fclose:SetFrameLevel((fl:GetFrameLevel() or 0) + 5)
  if kit then
    fl.filter = mkButton(fl, "Filter", 74, 18)
    fl.filter:SetPoint("TOPRIGHT", -26, -3)
    fl.filter:SetScript("OnClick", function(self) if S.Page and S.Page.Filter then S.Page.Filter(self) end end)
  end
  fl.status = mkText(fl, "small", "sub")
  fl.status:SetPoint("TOPLEFT", 10, -23)
  fl.status:SetWidth(DOCK_W - 20)
  fl.status:SetJustifyH("LEFT")
  fl.rows = {}
  local rowW = (DOCK_W - 20 - 8) / 2
  for i = 1, FIND_ROWS do
    local b = CreateFrame("Button", nil, fl)
    b:SetSize(rowW, 18)
    local colX = (i > FIND_ROWS / 2) and (10 + rowW + 8) or 10
    local line = (i - 1) % (FIND_ROWS / 2)
    b:SetPoint("TOPLEFT", colX, -42 - line * 19)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.bg:SetColorTexture(rgb("bg2", 0))
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(14, 14)
    b.icon:SetPoint("LEFT", 2, 0)
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.wall = mkText(b, "small", "sub")
    b.wall:SetPoint("RIGHT", -6, 0)
    b.cheap = mkText(b, "small", "green", "medium")
    b.cheap:SetPoint("RIGHT", b.wall, "LEFT", -5, 0)
    b.name = mkText(b, "small", "text")
    b.name:SetPoint("LEFT", 22, 0)
    b.name:SetPoint("RIGHT", b.cheap, "LEFT", -8, 0)
    b.name:SetJustifyH("LEFT")
    b:SetScript("OnEnter", function(self)
      self.bg:SetColorTexture(rgb("bg2", 1))
      local d = self.data
      if d and itemTipAt(self, d.id, "ANCHOR_RIGHT") then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(string.format("%d unit(s) at up to %s, %s in all", d.qty, L.Money(d.top), L.Money(d.cost)), 1, 1, 1)
        GameTooltip:AddLine("Next regular offer " .. L.Money(d.wall) .. ", market level " .. L.Money(d.ref), 1, 1, 1)
        GameTooltip:AddLine(d.listed .. " units of other sellers listed", 1, 1, 1)
        local gain = L.FindProfit(d)
        if gain then GameTooltip:AddLine("Sold at the next regular price: " .. (gain < 0 and "-" or "+") .. L.Money(math.abs(gain)) .. " after the 5% cut", 1, 1, 1) end
        GameTooltip:AddLine("Click: into the dock and the search  \194\183  right-click: Midas menu", 0.6, 0.6, 0.6)
        GameTooltip:Show()
      end
    end)
    b:SetScript("OnLeave", function(self)
      self.bg:SetColorTexture(rgb("bg2", 0))
      if GameTooltip then GameTooltip:Hide() end
    end)
    b:SetScript("OnClick", function(self, mouse)
      local d = self.data
      if d then itemClick(d.id, mouse, function() pick(d); openAtAH(d.id) end) end
    end)
    b:Hide()
    fl.rows[i] = b
  end
  fl:Hide()
  if kit and kit.OnTextSize then
    kit.OnTextSize(function() placePanel(); if f:IsShown() then redraw() end end)
  end
end

local function ageText(ts)
  if not ts or not time then return "" end
  local m = floor(max(0, time() - ts) / 60)
  if m < 1 then return "scan under a minute old" end
  if m < 120 then return "scan " .. m .. " min old" end
  return "scan " .. floor(m / 60) .. " h old"
end

-- what the finder has to say, for the list at the dock and for the tab
-- (brief: for the narrow tile on the board)
local function finderLine(brief)
  local f = finder
  local line
  local flt = A.filter()
  local cut = f.cut or false        -- the net was put together with a filter
  local what = cut and "filtered" or "common"
  if f.phase == "verify" and #(f.order or {}) == 0 then
    line = "Loading the items for the filter ..."
  elseif f.phase == "verify" then
    line = string.format("Watching %d of %d %s items, round %d - %d found.",
      min(f.net or 0, #(f.order or {})), #(f.order or {}), what, max(1, f.lap or 0), #f.found)
    if not brief then line = line .. " The net grows with every round." end
  elseif f.note then
    line = f.note
  elseif f.phase == "idle" then
    line = ""
  elseif #f.found > 0 then
    line = string.format("%d found among %d %s items, %s.", #f.found, cut and #(f.order or {}) or f.seen or 0, what, ageText(f.ts))
  elseif flt and cut and #(f.order or {}) == 0 then
    line = string.format("None of the %d common items passes your filter, %s.", f.seen or 0, ageText(f.ts))
  else
    line = string.format("No bait among %d %s items, %s.", cut and #(f.order or {}) or f.seen or 0, what, ageText(f.ts))
  end
  if f.phase == "done" and not f.note and f.ts and time and time() - f.ts > 1200 then
    line = line .. " Press Midas Scan for fresh prices - the list follows."
  end
  return line
end

redrawFinder = function()
  local fl, f = flyout, finder
  if fl then
    fl.status:SetText(finderLine())
    if fl.filter and S.Page and S.Page.FilterFace then S.Page.FilterFace(fl.filter) end
    for i, b in ipairs(fl.rows) do
      local d = f.found[i]
      b.data = d
      if d then
        b.icon:SetTexture(itemIcon(d.id))
        b.name:SetText(itemName(d.id))
        b.cheap:SetText(d.qty .. " x " .. L.Money(d.top))
        b.wall:SetText("/ " .. L.Money(d.wall))
        b:Show()
      else
        b:Hide()
      end
    end
  end
  if panel and panel:IsShown() then redraw() end
  changed()
end

-- the action button's faces: Midas' green for buying, its red for selling
local FACES = {
  off  = { fill = "bg1", edge = "border", big = "muted" },
  wait = { fill = "bg2", edge = "borderlt", big = "sub" },
  busy = { fill = "hover", edge = "accent", big = "accent" },
  buy  = { rgb = { 0.09, 0.33, 0.16 }, edge = "green", big = "text" },
  dear = { rgb = { 0.42, 0.23, 0.03 }, edge = "accent", big = "text" },   -- a BUY above Fair
  sell = { rgb = { 0.42, 0.14, 0.11 }, edge = "red", big = "text" },
}

-- a: an action button (the dock's or a terminal's)
local function paintButton(a, mode, big, small)
  local f = FACES[mode] or FACES.off
  if f.rgb then
    a:SetBackdropColor(f.rgb[1], f.rgb[2], f.rgb[3], 1)
  else
    a:SetBackdropColor(rgb(f.fill))
  end
  a:SetBackdropBorderColor(rgb(f.edge))
  a.big:SetTextColor(rgb(f.big))
  a.big:SetText(big)
  a.small:SetText(small or "")
  a.mode = mode
end

-- the limits the run works with, so that the market's price on the line above
-- is never read as the limit
local function limitsLine(r)
  if r.auto and (r.buyMax or 0) <= 0 and (r.sellMin or 0) <= 0 then return "auto: no market price to go by yet" end
  local parts = {}
  if (r.buyMax or 0) > 0 then parts[#parts + 1] = "buy up to " .. L.Money(r.buyMax) end
  if (r.sellMin or 0) > 0 then parts[#parts + 1] = "sell from " .. L.Money(r.sellMin) end
  return (r.auto and "auto: " or "your limits: ") .. table.concat(parts, ", ")
end

-- a purchase that did not happen: the reason, and what the market shows now
local MISS_TEXT = {
  -- one line of the button each: about 30 letters
  fast = "missed - someone was faster",
  silent = "missed - no price came back",
  lapsed = "missed - price not confirmed",
  failed = "missed - purchase failed",
  short = "missed - gold or budget short",
}
local function missLine(r)
  local m = r.missed
  if not m then return nil end
  if now() - m.at > MISS_SHOW then r.missed = nil; return nil end
  local market = "asking the auction house again ..."
  if r.rows then
    market = r.low and ("cheapest other offer now " .. L.Money(r.low)) or "no other offers now"
  end
  return (MISS_TEXT[m.why] or MISS_TEXT.failed) .. "\n" .. market
end

local function waitLine(r)
  local miss = missLine(r)
  if miss then return miss end
  if not r.rows then
    if now() < quietUntil then return "waiting - your own search goes first" end
    return "waiting for the auction house ..."
  end
  if r.over then
    return "buy limit " .. L.Money(r.buyMax) .. " is too high - nothing is bought\nnormal price " .. L.Money(r.over) .. ": lower the limit"
  end
  if r.plan and r.plan.small then
    return r.plan.small .. " within the limit - your Min qty is " .. (A.least(r.id) or 0) .. "\n" .. limitsLine(r)
  end
  if r.noSell then return "selling this kind of item is not supported yet" end
  if r.plan and r.plan.full and (r.have or 0) <= 0 then
    return "bought " .. (r.got or 0) .. " - that is your Buy qty\nStart again or a new number buys more"
  end
  if r.plan and r.plan.short then return "an offer is within the limit, but money or budget is short" end
  if r.plan and r.plan.unsure then
    return "no other offers in the list\nlooking again before anything is posted"
  end
  if r.plan and r.plan.listed then
    return "holding " .. (r.have or 0) .. " - your last post is not sold yet"
  end
  if r.sellMin > 0 and (r.have or 0) > 0 and r.low and r.low < r.sellMin then
    return "holding " .. r.have .. " - others are below your sell limit"
  end
  if r.plan and r.plan.full then return "bought " .. (r.got or 0) .. " - that is your Buy qty\n" .. limitsLine(r) end
  local hot = A.hot(r)
  if hot then return "market " .. hot .. " % above Fair\n" .. limitsLine(r) end
  return (r.low and ("cheapest other offer " .. L.Money(r.low)) or "no other offers") .. "\n" .. limitsLine(r)
end

-- What the button of a snipe says: face, big line, small line. Without a
-- snipe the item's note (why it is off), if there is one.
local function face(r, id)
  if not r then return "off", "OFF", id and notes[id] or nil end
  local p, ph = r.plan, r.phase
  if ph == "ready" and p and p.kind == "buy" then
    local over = A.dear(r, p.top)
    if over then
      return "dear", p.commodity and "BUY " .. p.qty or "BUY",
        over .. " % above Fair - " .. L.Money(p.total) .. " in all"
        .. (p.commodity and "\nup to " .. L.Money(p.top) .. " each" or "")
    end
    if p.left then
      return "buy", "BUY " .. p.qty, L.Money(p.total) .. " in all, " .. L.Money(p.top) .. " each on average"
    end
    if p.commodity then
      return "buy", "BUY " .. p.qty, L.Money(p.total) .. " in all, up to " .. L.Money(p.top) .. " each"
    end
    return "buy", "BUY", "one auction for " .. L.Money(p.total)
      .. ((p.rowQty or 1) > 1 and ("  (row of " .. p.rowQty .. ")") or "")
  elseif ph == "quote" then
    return "busy", "PRICE CHECK", "asking the auction house ..."
  elseif ph == "confirm" and p then
    local over = A.dear(r, (p.quote or p.total) / max(1, p.qty))
    if over then
      return "dear", "CONFIRM " .. p.qty, over .. " % above Fair - " .. L.Money(p.quote or p.total) .. " in all"
    end
    return "buy", "CONFIRM " .. p.qty, L.Money(p.quote or p.total) .. " in all"
  elseif ph == "buying" then
    return "busy", "BUYING ...", ""
  elseif ph == "posting" then
    return "busy", "POSTING ...", ""
  elseif ph == "ready" and p and p.kind == "sell" then
    local loss = A.loss(r, p.price)
    return "sell", "SELL " .. p.qty, L.Money(p.price) .. " each" .. (loss and (", a loss of " .. L.Money(loss)) or "")
  end
  local n = r == lead and r.phase == "scan" and r.check
  if n then
    return "wait", "CHECK " .. n, "buys if all average " .. L.Money(r.buyMax) .. " or less\n" .. limitsLine(r)
  end
  local small = waitLine(r)
  -- the guard holds a typed buy limit back: the big line says so
  if r.over and small:find("^buy limit ") then return "wait", "CHECK LIMIT", small end
  return "wait", "WATCHING", small
end

local function drawDock()
  local id, r = leadId, lead
  panel.lead = r
  if id then
    panel.icon:SetTexture(itemIcon(id))
    panel.name:SetText(itemName(id))
    local parts = {}
    local fair = fairOf(id)
    if r and r.low then parts[#parts + 1] = "Lowest " .. L.Money(r.low) end
    if fair then parts[#parts + 1] = "Fair " .. L.Money(fair) end
    panel.market:SetText(table.concat(parts, "  \194\183  "))
  else
    panel.icon:SetTexture(nil)
    panel.name:SetText("No item yet")
    panel.market:SetText("Open an item to begin.")
  end
  -- the fields follow the item shown, never the typing
  local shown = id or false
  if panel.shownId ~= shown then
    panel.shownId = shown
    local buy, sell = limits(id)
    panel.buy:Set(buy)
    panel.sell:Set(sell)
    panel.budget:Set(db().budget)
    panel.lot:Set(A.lot(id) or 0)
    panel.most:Set(A.most(id) or 0)
  end
  panel.toggle.text:SetText(r and "Stop" or "Start")
  -- on Auto the fields follow the market, never the typing
  local auto = id ~= nil and A.is(id)
  if auto and r and typing == 0 then
    if panel.buy.value ~= r.buyMax then panel.buy:Set(r.buyMax) end
    if panel.sell.value ~= r.sellMin then panel.sell:Set(r.sellMin) end
  end
  if panel.autoOn ~= auto then
    panel.autoOn = auto
    panel.auto.text:SetTextColor(rgb(auto and "green" or "sub"))
  end

  local mode, big, small = face(r, id)
  if not r then small = small or stopNote or (auto and "Auto sets the limits - press Start.") or "Set the limits, then Start." end
  paintButton(panel.action, mode, big, small)
  panel.session:SetText(string.format("This run: bought %d for %s, posted %d",
    stats.bought, L.Money(stats.spent), stats.posted))
  local hint = "One press per purchase and post."
  local others = #runs - (r and 1 or 0)
  if A.keyOn then hint = (#A.keyOn <= 12 and "Hotkey " .. A.keyOn or "Hotkey on") .. ": one press, one step." end
  if wheelOn then hint = "Mouse wheel: one notch per purchase and post." end
  if panel.small then hint = "Larger text needs room - drag this dock." end
  if others > 0 then hint = others .. " more running - see the Live Snipe tab." end
  if panel.tight then
    hint = "No free place beside the auction house - drag this dock."
  elseif panel.noList and finder.phase ~= "idle" then
    hint = "Finder: see the Live Snipe tab of Midas."
  end
  panel.hint:SetText(hint)
end

-- The offer books of the terminals follow a moment after the answer: the
-- buttons are painted first, so nothing stands between an answer and a press.
-- only: the one item whose book is due (an answer in focus), nil = all of them.
local booksDue, booksOnly = false, nil
local function booksSoon(only)
  if not (S.Page and S.Page.Books) then return end
  if booksDue then
    if booksOnly ~= only then booksOnly = nil end   -- two wishes: all books
    return
  end
  booksDue, booksOnly = true, only
  C_Timer.After(BOOK_DELAY, function()
    local one = booksOnly
    booksDue, booksOnly = false, nil
    S.Page.Books(one)
  end)
end

-- only: the item whose answer came while it has the focus - the dock, the
-- action button and this item's tile are drawn, the rest stands as it is.
redraw = function(only)
  local id, r = dockItem()
  -- the button turned to another item: a press already under way is not for it
  -- (if it had nothing to do before and now turns to a commodity BUY, every tenth
  -- of a second counts: no rest where the press only asks for the price, a short
  -- one - nobody reacts that fast - where it buys)
  if r and lead and lead ~= r then
    leadAt = now()
    if A.leadIdle and armedBuy(r) and r.plan.commodity then
      leadAt = A.onePress() and leadAt - LEAD_GUARD + A.GLANCE or nil
    end
  end
  lead, leadId = r, id
  A.leadIdle = r ~= nil and r.phase == "scan"
  if r then r.check = A.checkQty(r) end
  if panel then drawDock() end
  if S.Page and S.Page.Paint then S.Page.Paint(only) end
  booksSoon(only)
end


-- the dock comes with the auction house window, which the game builds when
-- the auction house first opens: ask again a moment later until it is there
local function showPanel(try)
  if not active then say(OFF_NOTE); return end
  if not ahOpen then say("open the auction house first."); return end
  local host = AuctionHouseFrame
  if not host then
    try = (try or 0) + 1
    if try <= 6 then
      C_Timer.After(0.5, function()
        if ahOpen and not (panel and panel:IsShown()) then showPanel(try) end
      end)
    end
    return
  end
  if not panel then buildPanel(host) end
  placePanel()
  panel:Show()
  syncWheel()
  redraw()
  -- once more when everything of the auction house is in its place; a running
  -- snipe keeps its place: the button must not move under the mouse
  C_Timer.After(0.6, function()
    if panel:IsShown() and #runs == 0 then placePanel(); redraw() end
  end)
end

-- show the hidden dock, hide the shown one (hiding ends a running snipe)
local function togglePanel()
  if panel and panel:IsShown() then
    stop("Stopped.")
    panel:Hide()
    syncWheel()
  else
    showPanel()
  end
end

-- ===== the way back to the auction house =====================================
-- A play button at the edge of the minimap (Settings, off until switched on)
-- as long as no snipe runs. With the auction house open it is a plain button:
-- a click starts the snipes and turns to the tab. While the auction house is
-- closed it stands on the maps where the player has opened one before. The game lets no addon speak to an
-- NPC, but outside of combat an addon may lay the game's own command for it
-- ("Interact With Target") on a key or a mouse button. So the left mouse button
-- carries that command as long as the mouse rests on this button, and the
-- button lets the click through to the game. The click is the player's and
-- opens the auction house; the module follows with the tab, the full screen if
-- that was the player's choice, and the snipes that ran before. The button stands
-- on the rim of the map, and the map takes no click while the mouse rests on it.
-- (a function of its own: the file is near the game's limit of local names)
function A.buildWay()
  local W = { WAIT = 5, bound = false, SIZE = 30 }   -- WAIT: seconds the auction house has to answer the click
  A.way = W
  local btn, dragging
  local owner = CreateFrame("Frame")
  local EV = { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD",
               "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "GLOBAL_MOUSE_DOWN" }

  -- the map the player is on, as a key of the saved list
  local function here()
    if C_Map and C_Map.GetBestMapForUnit then
      local okM, id = pcall(C_Map.GetBestMapForUnit, "player")
      if okM and type(id) == "number" then return id end
    end
    local zone = GetRealZoneText and GetRealZoneText()
    return type(zone) == "string" and zone ~= "" and zone or nil
  end

  -- Someone to speak to: the NPC the game picked as the nearest one, or the
  -- player's target. -> found, name (nil where the game keeps it secret)
  local function reach()
    for _, unit in ipairs({ "softinteract", "target" }) do
      local okG, guid = pcall(UnitGUID, unit)
      if okG and issecretvalue and issecretvalue(guid) then return true end
      local okF, foe = pcall(UnitCanAttack, "player", unit)
      if okF and issecretvalue and issecretvalue(foe) then foe = nil end
      if okG and type(guid) == "string" and guid:match("^Creature") and not (okF and foe) then
        local okN, name = pcall(UnitName, unit)
        if not okN or (issecretvalue and issecretvalue(name)) then name = nil end
        return true, name
      end
    end
    return false
  end

  -- the game picks an NPC nearby by itself only with its Interact Key option on
  local function picksAlone()
    local get = (C_CVar and C_CVar.GetCVar) or GetCVar
    local okC, v = pcall(get, "SoftTargetInteract")
    v = okC and tonumber(v) or 0
    return v >= 2
  end

  local function fighting() return W.fight or (InCombatLockdown and InCombatLockdown()) or false end

  -- a map below the button would answer the click with a ping: it takes none
  -- as long as the left mouse button carries the command, then gets it back
  local quiet = {}
  local function mapClicks(on)
    if on then
      for f in pairs(quiet) do pcall(f.SetMouseClickEnabled, f, true); quiet[f] = nil end
      return
    end
    for _, name in ipairs({ "Minimap", "MinimapCluster" }) do
      local f = _G[name]
      if f and f.IsMouseClickEnabled and f:IsMouseClickEnabled() then
        if pcall(f.SetMouseClickEnabled, f, false) then quiet[f] = true end
      end
    end
  end

  -- the left mouse button: the game's interact command, or back to its usual job
  local function bind(on)
    if on == W.bound or type(SetOverrideBinding) ~= "function" then return end
    if InCombatLockdown and InCombatLockdown() then return end   -- PLAYER_REGEN_ENABLED asks again
    if on then SetOverrideBinding(owner, true, "BUTTON1", "INTERACTTARGET")
    else ClearOverrideBindings(owner) end
    mapClicks(not on)
    W.bound = on
  end

  local function tip()
    if not (GameTooltip and btn:IsMouseOver()) then return end
    GameTooltip:SetOwner(btn, "ANCHOR_LEFT")
    GameTooltip:SetText("Live Snipe", 1, 1, 1)
    GameTooltip:AddLine(W.line or "", rgb(not ahOpen and W.miss and now() < W.miss and "red" or W.ready and "green" or "sub"))
    GameTooltip:AddLine(ahOpen and "One click starts your snipes and shows their tab."
      or "One click next to an auctioneer opens the auction house and starts your snipes.", 0.82, 0.85, 0.92, true)
    GameTooltip:AddLine("Shift-drag moves the button around the minimap.", 0.52, 0.48, 0.39, true)
    GameTooltip:Show()
  end

  local function paint(ready, name)
    local line
    if ahOpen then ready, line = true, "Click to start"
    elseif W.miss and now() < W.miss then line = "Nothing opened - go closer to the auctioneer"
    elseif ready then line = name and ("Click: " .. name) or "Click to open"
    elseif picksAlone() then line = "Go to the auctioneer"
    else line = "Target the auctioneer" end
    if ready == W.ready and line == W.line then return end
    W.ready, W.line = ready, line
    local r, g, b = rgb(ready and "green" or "muted")
    for _, t in ipairs(btn.arrow) do t:SetVertexColor(r, g, b, 1) end
    btn.ring:SetVertexColor(rgb(ready and "green" or "border"))
    if W.over then tip() end
  end

  -- offset from the middle of the map for an angle: on the line of the other
  -- buttons (Midas' coin, LibDBIcon), along the circle of a round map or the edge
  -- of a square one
  local function spot(deg)
    local k = Minimap:GetEffectiveScale() / btn:GetEffectiveScale()
    local w, h = (Minimap:GetWidth() / 2 + 6) * k, (Minimap:GetHeight() / 2 + 6) * k
    local x, y = math.cos(math.rad(deg)), math.sin(math.rad(deg))
    local okS, shape = pcall(GetMinimapShape or function() end)
    if okS and type(shape) == "string" and shape ~= "ROUND" then
      local far = max(math.abs(x), math.abs(y))
      x, y = x / far, y / far
    end
    return x * w, y * h
  end

  -- without a place of the player's own: the first one at the left of the map
  -- where no other button stands
  local FIRST = 170
  local function free()
    local k = btn:GetEffectiveScale()
    local mx, my = Minimap:GetCenter()
    local mk = Minimap:GetEffectiveScale()
    mx, my = mx * mk, my * mk
    local taken = {}
    for _, host in ipairs({ Minimap, MinimapCluster or false }) do
      for _, f in ipairs(host and { host:GetChildren() } or {}) do
        local l, b, w, h = f:GetRect()
        -- what spans the map is a layer of it, not a neighbour
        if l and f ~= Minimap and f:IsVisible() and w * f:GetEffectiveScale() < Minimap:GetWidth() * mk * 0.9 then
          local fk = f:GetEffectiveScale()
          taken[#taken + 1] = { l * fk, b * fk, (l + w) * fk, (b + h) * fk }
        end
      end
    end
    local wide, high = UIParent:GetWidth() * UIParent:GetEffectiveScale(), UIParent:GetHeight() * UIParent:GetEffectiveScale()
    for _, turn in ipairs({ 0, -20, 20, 40, -40, 60, -60, 80, -80, 100, -100, 120, -120, 140, -140, 160, -160, 180 }) do
      local x, y = spot(FIRST + turn)
      local half = W.SIZE / 2 * k
      x, y = mx + x * k, my + y * k
      local ok = x - half >= 0 and y - half >= 0 and x + half <= wide and y + half <= high
      for _, o in ipairs(taken) do
        if x - half < o[3] and x + half > o[1] and y - half < o[4] and y + half > o[2] then ok = false; break end
      end
      if ok then return FIRST + turn end
    end
    return FIRST
  end

  -- where the map is now: it may move, change its size or be hidden
  local function put()
    local up = Minimap:IsVisible() and true or false
    if up ~= W.up then W.up = up; btn:SetAlpha(up and 1 or 0) end
    if not up then return end
    local own = db().wayAngle
    if type(own) ~= "number" and not W.angle then
      local okF, a = pcall(free)
      W.angle = okF and a or FIRST
    end
    local x, y = spot(type(own) == "number" and own or W.angle)
    if W.x and math.abs(x - W.x) < 0.5 and math.abs(y - W.y) < 0.5 then return end
    W.x, W.y = x, y
    btn:ClearAllPoints()
    btn:SetPoint("CENTER", Minimap, "CENTER", x, y)
  end

  -- every frame while the button is shown: whose click is the next one
  function W.look()
    local t = now()
    if dragging then
      local mx, my = Minimap:GetCenter()
      local k = Minimap:GetEffectiveScale()
      local cx, cy = GetCursorPosition()
      if mx and cx then
        db().wayAngle = floor(math.deg((math.atan2 or math.atan)(cy / k - my, cx / k - mx)) + 0.5)
        put()
      end
    elseif not W.next or t >= W.next then
      W.next = t + 0.1
      put()
      paint(reach())
    end
    -- auction house open, not ready, or Shift held to drag it: the button keeps the click
    local through = not ahOpen and W.up == true and W.ready == true and not dragging and not IsShiftKeyDown()
    if through ~= W.through then
      W.through = through
      btn:SetMouseClickEnabled(not through)
    end
    bind(through and btn:IsMouseOver() and not fighting() or false)
  end

  -- a round piece of the button
  local function round(layer, size, key)
    local t = btn:CreateTexture(nil, layer)
    t:SetTexture("Interface\\Buttons\\WHITE8X8")
    t:SetVertexColor(rgb(key))
    t:SetSize(size, size)
    t:SetPoint("CENTER")
    local m = btn:CreateMaskTexture()
    m:SetAllPoints(t)
    m:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    t:AddMaskTexture(m)
    return t
  end

  local launch

  local function build()
    look()
    -- not a child of the map: addons that collect the map's buttons would move
    -- it, and in their drawer the click would not get through
    btn = CreateFrame("Frame", "MidasSnipeWay", UIParent)
    btn:Hide()
    btn:SetSize(W.SIZE, W.SIZE)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(20)
    btn:EnableMouse(true)
    btn:RegisterForDrag("LeftButton")
    btn.ring = round("BACKGROUND", 28, "border")
    round("BORDER", 25, "bg1")
    -- the play arrow: a square whose two right corners meet in the middle, and
    -- a thin line along each edge, which smooths the slopes
    local AW, AH = 11, 13
    local x0, y0 = -AW / 3, AH / 2      -- its weight, not its box, sits in the middle
    local fill = btn:CreateTexture(nil, "ARTWORK")
    fill:SetTexture("Interface\\Buttons\\WHITE8X8")
    fill:SetSize(AW, AH)
    fill:SetPoint("TOPLEFT", btn, "CENTER", x0, y0)
    fill:SetVertexOffset(UPPER_RIGHT_VERTEX or 3, 0, -AH / 2)
    fill:SetVertexOffset(LOWER_RIGHT_VERTEX or 4, 0, AH / 2)
    btn.arrow = { fill }
    for _, e in ipairs({ { x0, y0, x0 + AW, 0 }, { x0 + AW, 0, x0, -y0 }, { x0, -y0, x0, y0 } }) do
      local ln = btn:CreateLine(nil, "ARTWORK")
      -- the soft line of Midas' charts, where the window files are there
      ln:SetTexture(kit and "Interface\\AddOns\\Midas_UI\\Media\\AALine" or "Interface\\Buttons\\WHITE8X8")
      ln:SetThickness(kit and 2.5 or 1)
      ln:SetStartPoint("CENTER", btn, e[1], e[2])
      ln:SetEndPoint("CENTER", btn, e[3], e[4])
      btn.arrow[#btn.arrow + 1] = ln
    end
    btn:SetScript("OnEnter", function() W.over = true; tip() end)
    btn:SetScript("OnLeave", function(self)
      W.over = nil
      if GameTooltip and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    btn:SetScript("OnUpdate", W.look)
    -- with the auction house open a click that slips a little is still a click
    btn:SetScript("OnDragStart", function()
      if ahOpen and not IsShiftKeyDown() then return end
      dragging, W.down = true, nil
    end)
    btn:SetScript("OnDragStop", function() dragging = nil end)
    btn:SetScript("OnMouseDown", function(_, mouse)
      W.down = mouse == "LeftButton" and ahOpen and W.up == true and not IsShiftKeyDown() or nil
    end)
    btn:SetScript("OnMouseUp", function(self, mouse)
      if mouse ~= "LeftButton" then return end
      local down = W.down
      W.down = nil
      if down and self:IsMouseOver() then launch() end
    end)
    btn:SetScript("OnHide", function() dragging, W.down = nil, nil; bind(false) end)
    put()
  end

  function W.reset()
    db().wayAngle, W.angle = nil, nil
    if btn then put() end
  end

  -- shown or not; called whenever something of it may have changed
  function W.sync()
    local on = active and db().way == true
    if on ~= (W.listening or false) then
      W.listening = on
      W.fight = on and InCombatLockdown and InCombatLockdown() or nil
      for _, name in ipairs(EV) do
        pcall(on and owner.RegisterEvent or owner.UnregisterEvent, owner, name)
      end
    end
    -- the auction house opened or closed: the click has another job from now on
    if W.inside ~= ahOpen then
      W.inside, W.next, W.down = ahOpen, nil, nil
      bind(false)
    end
    local want = on and Minimap and #runs == 0 and #db().watch > 0 and not W.starting
    if want and not ahOpen then
      local maps, at = db().ahMaps, here()
      want = not W.fight and type(maps) == "table" and at ~= nil and maps[at] == true
    end
    want = want
      and not (S.Page and S.Page.Full and S.Page.Full())
    if want then
      if not btn then build() end
      if not btn:IsShown() then
        W.next, W.miss = nil, nil
        btn:Show()
        -- other addons place their buttons a moment after the login
        C_Timer.After(2, function() if not btn:IsMouseOver() then W.angle = nil end end)
      end
    elseif btn and btn:IsShown() then
      btn:Hide()
      bind(false)
    end
  end

  -- the auction house closes: the snipes of this moment are the ones to go on with
  function W.leave()
    W.ran = nil
    if #runs == 0 then return end
    W.ran = {}
    for _, r in ipairs(runs) do W.ran[#W.ran + 1] = r.id end
  end

  -- one time per click, and only as its answer: the snipes first, then the tab
  function launch()
    W.starting = nil
    if not (active and ahOpen) then W.sync(); return end
    local n = 0
    for _, id in ipairs(W.ran or {}) do
      if slotOf(id) and not runOf(id) then start(id, true); n = n + 1 end
    end
    W.ran = nil   -- a later click of this visit starts every terminal
    if n > 0 then tick() else startAll() end
    local cmd = SlashCmdList and SlashCmdList.MIDAS
    if cmd then cmd("snipe board") end
    if db().full == true and S.Page and S.Page.SetFull then S.Page.SetFull(true) end
    W.sync()
  end

  -- the auction house opened
  function W.open()
    local d, at = db(), here()
    if type(d.ahMaps) ~= "table" then d.ahMaps = {} end
    if at then d.ahMaps[at] = true end
    local mine = W.at and now() - W.at <= W.WAIT
    W.at = nil
    W.starting = mine or nil   -- the click has the snipes started: no button in between
    W.sync()
    if mine then C_Timer.After(0, launch) end
  end

  owner:SetScript("OnEvent", function(_, event, mouse)
    if event == "GLOBAL_MOUSE_DOWN" then
      if mouse ~= "LeftButton" or not W.bound then return end
      local t = now()
      W.at = t
      C_Timer.After(W.WAIT, function()
        if W.at ~= t or now() - t < W.WAIT - 0.1 then return end
        W.at = nil
        if not ahOpen then W.miss = now() + 6 end
      end)
      return
    end
    if event == "PLAYER_REGEN_DISABLED" then W.fight = true
    elseif event == "PLAYER_REGEN_ENABLED" then W.fight = nil; bind(false) end
    W.sync()
  end)
end
A.buildWay()

-- ===== events ================================================================
local ev = CreateFrame("Frame")
local EVENTS = {
  "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED",
  "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED",
  "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE",
  "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED", "COMMODITY_PURCHASED",
  "AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_AUCTION_CREATED",
  "AUCTION_HOUSE_POST_ERROR", "AUCTION_HOUSE_SHOW_ERROR",
  "PLAYER_MONEY", "BAG_UPDATE_DELAYED",
  "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
  "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN",
}
-- the game's events reach the module only while it is switched on
local function listen(on)
  local fn = on and ev.RegisterEvent or ev.UnregisterEvent
  if type(fn) ~= "function" then return end
  for _, name in ipairs(EVENTS) do
    pcall(fn, ev, name)   -- a client that lacks an event raises an error here
  end
end
pcall(ev.RegisterEvent, ev, "ADDON_LOADED")   -- the saved switch is readable from then on

-- ===== the master switch =====================================================
-- Live Snipe ships switched off. Off means: no dock, no hooks at work, no
-- events. The tab, the settings and /midas snipe stay, to switch it on.
local function activate(on, probe)
  on = on and true or false
  if on == active then return end
  if on then
    active = true
    hookAH()
    listen(true)
    -- switched on with the auction house open: the dock comes at once
    local host = probe and AuctionHouseFrame
    if host and host.IsShown and host:IsShown() then
      ahOpen = true
      if db().auto ~= false then showPanel() end
    end
  else
    findStop()
    stop()
    cand, stopNote = nil, nil
    if panel then panel.shownId = nil; panel:Hide() end
    listen(false)
    ahOpen = false
    active = false
  end
  changed()
end

local function setEnabled(on)
  db().enabled = on and true or false
  activate(on, true)
end

local function gotRows(r, commodity, rows)
  local t = now()
  -- how long this item's turn took to come round again (a round that waited
  -- for another item's focus does not count)
  if r.skipLap then
    r.skipLap = nil
  elseif r.rowsAt then
    r.lap = min(30, t - r.rowsAt)
  end
  r.commodity, r.rows, r.rowsAt, r.pending, r.asked = commodity, rows, t, false, nil
  r.known = { rows = rows, at = t }
  r.seenRows = nil
  -- An empty answer is not an empty market yet: after a post or on a slow
  -- server the list can come back without rows, and SELL would then ask Fair
  -- although hundreds of cheaper offers stand there.
  if L.LowestForeign(rows, commodity) then
    r.bare, r.bareAt = nil, nil
  else
    r.bare, r.bareAt = (r.bare or 0) + 1, r.bareAt or t
  end
  if r.phase == "scan" or r.phase == "ready" then
    A.apply(r)       -- limits on Auto follow the market before the decision
    evaluate(r, true)  -- the button first
  else
    booksSoon()
  end
end

ev:SetScript("OnEvent", function(_, event, a1, a2)
  if event == "ADDON_LOADED" then
    if a1 == ADDON then
      pcall(ev.UnregisterEvent, ev, "ADDON_LOADED")
      budgetRoll()
      if db().enabled == true then activate(true) end
    end
    return
  end
  if not active then return end
  if event == "AUCTION_HOUSE_SHOW" then
    ahOpen = true
    if db().auto ~= false then showPanel() end
    A.way.open()
    pcall(A.sync)      -- the sales of now, before Midas' own record forgets them
    changed()
    return
  elseif event == "AUCTION_HOUSE_CLOSED" then
    if ahOpen then A.way.leave() end   -- the game may say it twice: the second time nothing runs any more
    ahOpen = false
    findStop()
    stop("The auction house was closed.")
    budgetRoll()
    cand = nil
    if panel then panel.shownId = nil; panel:Hide() end
    changed()
    return
  end
  if finder.phase == "verify" and finder.cur then
    if event == "COMMODITY_SEARCH_RESULTS_UPDATED" and a1 == finder.cur.id then
      findAnswer(a1, readCommodity(a1))
    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" and type(a1) == "table" and a1.itemID == finder.cur.id then
      findAnswer(a1.itemID, nil)   -- no commodity: not an item for the snipe yet
    end
  end
  -- without a snipe only the end of a purchase that was under way still counts
  if #runs == 0 and not (event == "PLAYER_MONEY" and A.pays[1])
      and not (A.hung[1] and (event == "COMMODITY_PURCHASE_SUCCEEDED" or event == "COMMODITY_PURCHASE_FAILED"
        or event == "COMMODITY_PURCHASED")) then return end
  if A.LINE[event] then
    A.line(A.LINE[event])
    return
  elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
    A.denied(a1, a2)
    return
  elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
    local r = runOf(a1)
    if r then gotRows(r, true, readCommodity(r.id)) end
    return
  elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
    local r = type(a1) == "table" and runOf(a1.itemID) or nil
    if r then gotRows(r, false, readItems(a1)) end
    return
  elseif event == "BAG_UPDATE_DELAYED" then
    for _, r in ipairs(runs) do evaluate(r) end
    redraw()
    return
  elseif event == "PLAYER_MONEY" then
    -- what a purchase really cost counts against the budget
    local paid, r, p = A.paidOut()
    if paid > 0 then
      A.spend(paid)
      A.fresh(r)       -- gold left: no miss, however late the answer came
      -- an item purchase is through when the gold has left
      if not p.commodity then A.bookedItem(r, p) end
    end
    reweigh()
    redraw()
    return
  end
  -- the answers to a purchase or a post belong to the one snipe that asked
  local r = busyRun()
  if event == "COMMODITY_PRICE_UPDATED" then
    if r and (r.phase == "quote" or r.phase == "confirm") then A.quoted(r, a1, a2) else A.settle(a1, a2) end
    return
  end
  if event == "COMMODITY_PURCHASED" or event == "COMMODITY_PURCHASE_SUCCEEDED" or event == "COMMODITY_PURCHASE_FAILED" then
    local cur = r and r.phase == "buying" and r.plan and r.plan.commodity and r or nil
    if event == "COMMODITY_PURCHASED" then A.named(cur, a1, a2); return end
    if A.hung[1] and A.lateEnd(cur, event == "COMMODITY_PURCHASE_SUCCEEDED") then return end
  end
  if not r then return end
  if event == "COMMODITY_PRICE_UNAVAILABLE" then
    -- the units are gone: nothing is left to cancel
    if r.phase == "quote" and A.doubts()[1] then A.doubt(r.plan.qty, true) end    -- or it told of an earlier question
    if r.phase == "quote" or r.phase == "confirm" then rescan(r, "fast") end
  elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
    if r.phase == "buying" and r.plan and r.plan.commodity then
      A.booked(r, r.plan)
      rescan(r, nil, true)
      reweigh()
    end
  elseif event == "COMMODITY_PURCHASE_FAILED" then
    if r.phase == "buying" and r.plan and r.plan.commodity then
      -- with an older one still open it may have been that one's: both stay open
      if A.hung[1] then A.doubtful(r) else A.unowe(r.plan) end
      A.failedAt = now()
      rescan(r, "failed")
      reweigh()
    end
  elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
    if r.phase == "buying" and r.plan and not r.plan.commodity then
      A.won(r, r.plan)
      A.bookedItem(r, r.plan)
      reweigh()
    end
  elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
    if r.phase == "posting" and r.plan then
      stats.posted = stats.posted + (r.plan.posted or 0)
      record("p", r.id, r.plan.posted or 0, (r.plan.posted or 0) * (r.plan.price or 0))
      say(string.format("posted %d x %s at %s each.", r.plan.posted or 0, itemName(r.id), L.Money(r.plan.price)))
      rescan(r)
    end
  elseif event == "AUCTION_HOUSE_POST_ERROR" or event == "AUCTION_HOUSE_SHOW_ERROR" then
    if r.phase == "posting" or r.phase == "buying" then
      -- it may belong to another request: a purchase that goes through all the same counts
      A.doubtful(r)
      rescan(r)
      reweigh()
    elseif r.phase == "quote" then
      r.trouble = r.trouble or now()   -- it may belong to another request: the price still has a moment
    end
  end
end)


-- ===== /midas snipe dump: the raw rows, for checking a client ================
local function dump()
  local it = leadRun() or cand
  if not it then say("open an item in the auction house first."); return end
  local st = "?"
  if AH.GetItemCommodityStatus then
    local ok, v = pcall(AH.GetItemCommodityStatus, it.id)
    if ok then st = tostring(v) end
  end
  say(string.format("%s (%d), commodity status %s, max stack %s", itemName(it.id), it.id, st, tostring(maxStack(it.id))))
  local okC, nC = pcall(AH.GetNumCommoditySearchResults, it.id)
  if okC and type(nC) == "number" and nC > 0 then
    for i = 1, min(nC, 8) do
      local ok, r = pcall(AH.GetCommoditySearchResultInfo, it.id, i)
      if ok and type(r) == "table" then
        print(string.format("  commodity %d: unitPrice %s, quantity %s, numOwnerItems %s",
          i, tostring(r.unitPrice), tostring(r.quantity), tostring(r.numOwnerItems)))
      end
    end
  end
  local okI, nI = pcall(AH.GetNumItemSearchResults, it.key)
  if okI and type(nI) == "number" and nI > 0 then
    for i = 1, min(nI, 8) do
      local ok, r = pcall(AH.GetItemSearchResultInfo, it.key, i)
      if ok and type(r) == "table" then
        print(string.format("  item %d: buyoutAmount %s, bidAmount %s, quantity %s, own %s, auctionID %s",
          i, tostring(r.buyoutAmount), tostring(r.bidAmount), tostring(r.quantity),
          tostring(r.containsOwnerItem), tostring(r.auctionID)))
      end
    end
  end
  if not ((okC and (nC or 0) > 0) or (okI and (nI or 0) > 0)) then print("  no rows loaded for this item.") end
end

-- ===== the module ============================================================
local ok, err, field = MidasAPI.RegisterModule({
  id = "snipe",
  name = "Live Snipe",
  version = VERSION,
  author = "Rebo",
  api = 3,

  tab = {
    label = "Live Snipe",
    order = 50,
    Build = function(page, ui) S.Page.Build(page, ui) end,
    Refresh = function() S.Page.Refresh() end,
    OnShow = function() S.Page.Shown(true) end,
    OnHide = function() S.Page.Shown(false) end,
    Hint = "Every purchase and post is one press of yours on the action button. The finder only searches.",
  },

  -- the tile on the Start page (Midas from 1.4.0 on)
  tile = MidasAPI.Has and MidasAPI.Has("tiles") and {
    title = "LIVE SNIPE", sizes = { 1, 2, 3 }, high = true, size = 1,
    Build = function(frame, ui) S.Page.TileBuild(frame, ui) end,
    Refresh = function(frame, w, h) S.Page.TileRefresh(frame, w, h) end,
  } or nil,

  settings = {
    group = { name = "Live Snipe",
      blurb = "Watches items at the auction house against your limits, several at a time. You press for every purchase and every post." },
    options = {
      { id = "enabled", kind = "switch", title = "Live Snipe", def = false,
        desc = "Switches the module on. Off, it does nothing at the auction house: no dock, no searches. On, the Live Snipe dock comes with the auction house window (WoW Forever), and every purchase and every post stays one press of yours.",
        cmd = "/midas snipe on",
        tags = { "snipe", "module", "switch on", "enable" },
        get = function() return db().enabled == true end,
        set = function(v) setEnabled(v) end },
      { id = "interval", kind = "slider", title = "Seconds between two looks", def = 3, min = 2, max = 10,
        desc = "How often a running snipe asks the auction house for its item again. Several snipes take turns, so each item's turn can take longer than this.",
        fmt = function(v) return floor(v) .. " s" end,
        get = function() return db().interval end,
        set = function(v) db().interval = max(2, min(10, floor(tonumber(v) or 3))) end },
      { id = "duration", kind = "seg", title = "Auction duration", def = 2,
        desc = "How long an auction posted with the SELL button runs. A longer auction costs a higher deposit.",
        opts = { { key = 1, label = "Short" }, { key = 2, label = "Medium" }, { key = 3, label = "Long" } },
        get = function() return db().duration end,
        set = function(v) db().duration = v end },
      { id = "auto", kind = "switch", title = "Dock at the auction house", def = true,
        desc = "The Live Snipe dock comes with every auction house visit; its x hides it for that visit only. Off: it stays away until you type /midas snipe or press Show the dock on the Live Snipe tab.",
        cmd = "/midas snipe",
        get = function() return db().auto ~= false end,
        set = function(v) db().auto = v and true or false end },
      { id = "way", kind = "switch", title = "Play button at the minimap", def = false,
        desc = "One click to start sniping. As long as no snipe runs, a play arrow stands at the minimap. With the auction house open, a click starts your snipes and shows the Live Snipe tab. While it is closed, the arrow stands in cities where you have opened it before and turns green next to an auctioneer: one click opens the auction house and the tab and starts the snipes that ran when you left - in full screen if you used the Full screen button last. It needs at least one terminal and hides in combat while the auction house is closed. Shift-drag moves it around the map.",
        tags = { "shortcut", "button", "minimap", "play", "arrow", "open auction house", "auctioneer", "mailbox", "full screen", "one click" },
        get = function() return db().way == true end,
        set = function(v) db().way = v and true or false; A.way.sync() end },
      { id = "sound", kind = "switch", title = "Sound when the button arms", def = true,
        desc = "Plays a sound when BUY or SELL appears. Alert sound below picks which one.",
        get = function() return db().sound == true end,
        set = function(v) db().sound = v and true or false end },
      { id = "soundpick", kind = "seg", title = "Alert sound", def = "warning",
        desc = "Which sound plays when BUY or SELL appears and when the finder has a new find. Picking one plays it.",
        tags = { "sound", "alert", "audio", "effect" },
        opts = SOUNDS,
        get = function() return soundPick(db().soundPick).key end,
        set = function(v)
          local d = db()
          local was = soundPick(d.soundPick).key
          d.soundPick = soundPick(v).key
          if d.soundPick ~= was then alert(true) end
        end },
      { id = "wheel", kind = "switch", title = "Mouse wheel presses the button", def = false,
        desc = "While a snipe runs, one notch of the mouse wheel is one press on the action button: BUY or SELL, one purchase or post per notch. The wheel does this with the mouse away from lists that scroll, and gets its usual job back when the snipe stops and in combat. Watch the button: a notch takes whatever it shows.",
        tags = { "scroll wheel", "mouse wheel", "fast", "confirm" },
        get = function() return db().wheel == true end,
        set = function(v)
          db().wheel = v and true or false
          syncWheel()
          redraw()
        end },
      { id = "key", kind = "button", title = "Hotkey for the button", btn = "Set key",
        desc = "While a snipe runs, this key is one press on the action button: BUY or SELL, one purchase or post per press. The key gets its usual job back when the snipe stops and in combat. Shift, Ctrl, Alt and the extra mouse buttons work too. Watch the button: a press takes whatever it shows.",
        tags = { "hotkey", "keybind", "key binding", "shortcut", "keyboard", "fast", "confirm" },
        get = function() return A.key() or "" end,
        status = function() return A.key() or "no key" end,
        run = function() A.askKey() end },
      { id = "confirm", kind = "switch", title = "Confirm before buying", def = false,
        desc = "Off: one press on BUY buys goods that stack. The module asks for the price and takes it at once if it is no higher than what the button showed; otherwise nothing is bought. On: the price is shown first and a second press on CONFIRM buys, which is slower. An item on Auto clearly above Fair always asks for the second press.",
        tags = { "confirm", "two presses", "one press", "second press", "fast", "safety", "double click" },
        get = function() return db().confirm == true end,
        set = function(v) db().confirm = v and true or false; redraw() end },
      { id = "drift", kind = "switch", title = "Buy when the price moved", def = false,
        desc = "Someone often takes a few of the cheap units before your press arrives, and the rest costs more. Off: nothing is bought above the price the button showed. On: the purchase still goes through as long as all units together cost no more than Buy to on average - single units can then cost more than Buy to.",
        tags = { "price moved", "average", "faster", "missed", "success", "tolerance" },
        get = function() return db().drift == true end,
        set = function(v) db().drift = v and true or false end },
      { id = "probe", kind = "switch", title = "Price checks after a hit", def = false,
        desc = "On: for six seconds after an item triggered - with a single snipe all the time - the button shows CHECK instead of WATCHING. A press then asks for the price of a batch right away and buys it if all units together cost no more than Buy to on average; single units can cost more. That saves the search, so new cheap offers are bought about a second sooner. If only some are cheap, the button shows BUY with that number. Keep pressing, best with the mouse wheel. Off: a press while watching only looks at the market. Not together with Confirm before buying, and not for an item with a Min qty.",
        tags = { "price check", "probe", "faster", "success", "wheel", "spam", "check" },
        get = function() return db().probe == true end,
        set = function(v) db().probe = v and true or false; redraw() end },
      { id = "guard", kind = "switch", title = "Buy limit guard", def = true,
        desc = "A typed buy limit at or above the item's normal price buys nothing: the button shows CHECK LIMIT instead of BUY until the limit is lowered. So a slip - 4g typed for 4s - cannot buy the whole market. The normal price is the market level, the price half of the units listed are at or below (with only a few units listed: the most expensive of them); a limit up to the Fair price of Midas always counts. Limits set by Auto are not checked. Off: every typed limit counts as it stands.",
        tags = { "guard", "safety", "typo", "buy limit", "too high", "protect" },
        get = function() return db().guard ~= false end,
        set = function(v)
          db().guard = v and true or false
          -- a price asked for under the old rule falls
          for _, r in ipairs(runs) do
            if v and (r.phase == "quote" or r.phase == "confirm") then
              cancelQuote(r)
              r.phase, r.plan, r.try = "scan", nil, nil
            end
          end
          reweigh()
          redraw()
        end },
      { id = "vendor", kind = "switch", title = "Vendor price in the offer book", def = false,
        desc = "Adds a VENDOR line to the offer book of every running terminal: what a merchant pays for one unit. While the SELL FROM line is dragged, it also says when a merchant would pay more than the auction house leaves you after its cut.",
        tags = { "vendor", "merchant", "sell price", "offer book" },
        get = function() return db().vendor == true end,
        set = function(v) db().vendor = v and true or false; redraw() end },
      { id = "match", kind = "switch", title = "Post at the same price", def = true,
        desc = "On: a post asks the price of the cheapest other offer, and Auto puts Sell from on the sell wall itself. Off: both go one copper under it. Switch it off if your posts wait behind older offers at the same price. Only for goods that stack; weapons and armor always go one copper under. Never below your sell limit either way.",
        tags = { "undercut", "same price", "match", "sell wall", "one copper", "auto" },
        get = function() return db().match ~= false end,
        set = function(v)
          db().match = v and true or false
          A.again()
          reweigh()
          redraw()
        end },
      { id = "autopct", kind = "slider", title = "Auto: buy this far below normal", def = 30, min = 5, max = 80,
        desc = "For items on Auto (the Auto button on the dock and on every terminal): Buy to lies this far below the item's normal price - or below the sell wall where that is lower, so the share stays between buying and selling - and follows it while the snipe runs.",
        tags = { "auto", "automatic", "limit", "percent", "below fair" },
        fmt = function(v) return floor(v) .. " %" end,
        get = function() return db().autoPct end,
        set = function(v) db().autoPct = max(5, min(80, floor(tonumber(v) or 30))); A.again() end },
      { id = "autobase", kind = "seg", title = "Auto: normal price", def = "market",
        desc = "What Auto takes as the normal price. Market level: the price half of the units listed right now are at or below - a few cheap units do not move it. Fair: the Fair price of Midas. The normal price is never above Fair, so Auto does not follow a price spike, and a market with hardly any offers goes by Fair either way.",
        tags = { "auto", "fair", "market", "normal price" },
        opts = { { key = "market", label = "Market level" }, { key = "fair", label = "Fair" } },
        get = function() return db().autoBase == "fair" and "fair" or "market" end,
        set = function(v) db().autoBase = (v == "fair") and "fair" or "market"; A.again() end },
      { id = "autosell", kind = "seg", title = "Auto: sell at", def = "wall",
        desc = "Where Auto puts Sell from. Sell wall: the price at which the offers above the buy limit add up to 3 % of the units listed; the post waits until the cheaper units in front of it are gone. Cheapest regular: the price of the cheapest offer above the buy limit. With Post at the same price switched off, both are one copper less. Off: Auto sets a buy limit only. It never asks less than what you paid plus the auction house cut.",
        tags = { "auto", "sell wall", "undercut", "sell limit" },
        opts = { { key = "wall", label = "Sell wall" }, { key = "low", label = "Cheapest regular" }, { key = "off", label = "Off" } },
        get = function() local v = db().autoSell; return (v == "low" or v == "off") and v or "wall" end,
        set = function(v) db().autoSell = (v == "low" or v == "off") and v or "wall"; A.again() end },
      { id = "baitpct", kind = "slider", title = "Finder: how far below the market", def = 40, min = 10, max = 70,
        desc = "The Snipe Opportunity Finder lists an item when a few units are offered at or below this share of the next regular price.",
        fmt = function(v) return floor(v) .. " %" end,
        get = function() return db().baitPct end,
        set = function(v) db().baitPct = max(10, min(70, floor(tonumber(v) or 40))) end },
      { id = "findfilter", kind = "button", title = "Finder: filter", btn = "Clear",
        desc = "The Filter button beside Start finder narrows what the finder looks at: name, item level, required level, market price, quality, kind, and what a find costs and earns. This button clears it.",
        tags = { "filter", "level", "item level", "quality", "profit", "price", "finder", "opportunity", "search" },
        run = function() A.setFilter() end },
      { id = "resetpos", kind = "button", title = "Dock position", btn = "Reset",
        desc = "The dock looks for a free place below the auction house window by itself. Drag it to give it a place of your own; this button gives the choice back to the dock. The play button at the minimap goes back to its first place too.",
        run = function()
          db().pos = nil
          A.way.reset()
          if panel then placePanel(); redraw() end
        end },
    },
  },

  help = {
    { id = "about", title = "Live Snipe",
      body = "Live Snipe comes switched off: switch it on in Settings > Live Snipe, on the Live Snipe tab or with /midas snipe on. "
        .. "Then open an item in the auction house, set a buy limit and, if you like, a sell limit on the Live Snipe dock, and press Start. "
        .. "The module then asks the auction house for this item every few seconds. Open the next item and start it too: several snipes run side by side. "
        .. "When other sellers offer it at or below the buy limit, the action button turns to BUY; "
        .. "while nobody else is below the sell limit and you hold the item in your bags, it turns to SELL. "
        .. "The button stays at one place and nothing happens without your press: one press per step. "
        .. "One press on BUY buys: the module asks for the price of now and takes it only if it is no higher than what the button showed. "
        .. "Confirm before buying in Settings shows the price first and asks for a second press. "
        .. "Buy when the price moved also accepts a higher price, as long as the units cost no more than Buy to on average. "
        .. "With Mouse wheel presses the button switched on in Settings, a notch of the wheel is such a press while the snipe runs; "
        .. "Hotkey for the button does the same with a key of your choice. "
        .. "A snipe stops when you close the auction house or press Stop; a search of your own only makes the snipes wait a moment. "
        .. "The dock shows the item you opened last, and switches to the item whose button arms. "
        .. "With both limits set, the sell limit must be above the buy limit. "
        .. "A typed buy limit at or above the item's normal price buys nothing: the button shows CHECK LIMIT until the limit is lowered. "
        .. "That is the Buy limit guard of Settings, there so that a slip like 4g for 4s does not buy the whole market. "
        .. "Post qty is how many units one press on SELL posts; empty posts everything in your bags. "
        .. "With a number set, the next lot is offered only when your last post is sold. "
        .. "Buy qty is the most units a snipe buys, counted from Start; empty sets no such limit. On the dock the two fields are called Buy and Post. "
        .. "Min qty on a terminal is the fewest units worth a purchase: with 3 typed, one or two cheap units do not arm BUY. Such bait costs the button several seconds, "
        .. "and the big offers that undercut it come in that time; left alone, the item is asked for more often instead. On a narrow terminal the three fields are called Post, Buy and Min. "
        .. "Budget is the most a run may spend; 0 means your gold is the only limit. "
        .. "The Live Snipe tab of the Midas window shows every running item as a terminal and adds up what your presses bought and posted.",
      tags = { "snipe", "undercut", "buy limit", "sell limit", "quantity", "max quantity", "min quantity", "buy qty", "min qty", "bait", "post qty", "hotkey", "keybind" },
      go = { { "Switch it on", { setting = "enabled" } }, { "Mouse wheel", { setting = "wheel" } }, { "Hotkey", { setting = "key" } },
             { "Buy limit guard", { setting = "guard" } } } },
    { id = "terminals", title = "Live Snipe terminals",
      body = "The Live Snipe tab of the Midas window is a board of terminals: one tile per item, each with its own buy limit, sell limit, "
        .. "the cheapest offers of the auction house and a sign of what its snipe is about to do. "
        .. "To add an item, type a part of its name (or its ID) into the field above the tiles and click it in the list; Enter takes the first one. "
        .. "Shift-clicking an item while the field is open, or dropping one on it, works too. The auction house may be closed for that. "
        .. "Add open item takes the item that is open in the auction house, Live Snipe this item stands in any item's menu. "
        .. "To change the order, hold the left mouse button on an item's name and drop it on another terminal: it takes that place, and the order is saved. "
        .. "In the offer book of a running terminal the SELL FROM line can be dragged: drop it between two offers and the sell limit goes one copper under the offer below it. "
        .. "The BREAK EVEN line is the lowest price without a loss for a unit bought at Buy to, once the auction house has taken its 5 % cut. "
        .. "It moves with Buy to; without a Buy to it goes by what you paid for the units in your bags. The deposit is not counted. "
        .. "While you drag, the marker names the profit or loss per unit bought at Buy to. "
        .. "SELL names a loss before you press, measured by what you paid for the units in your bags. "
        .. "Start runs one terminal, Start all every terminal with limits; the auction house has to be open. "
        .. "The snipes take turns asking the auction house, so with more items each one's turn comes later - the bar above the tiles says how long a round takes. "
        .. "Speed goes to the purchase: while a BUY is armed only that item is asked for again, a purchase under way has the line to itself, "
        .. "and the offer books follow a moment after the buttons. "
        .. "A glowing terminal with FOCUS and a number of seconds is being undercut: only its item is asked for until the time is over, so the next offer shows at once. "
        .. "The button keeps serving the item that armed first. After three offers in a row that went to others it lets the other terminals go first for a round. "
        .. "There is one action button for all items, below the tiles (the dock at the auction house shows the same button): "
        .. "it serves the item that armed first, then the next, so the mouse stays where it is. "
        .. "The strip shows the item it serves at the left and the armed items that wait at the right, under Next in line: "
        .. "a click on one of them turns the button to it. A BUY that arms after that still goes before a SELL you picked. "
        .. "The terminals need no dock - its x only hides it. Full screen gives the board the whole screen. "
        .. "Nothing is bought or posted without your press.",
      tags = { "terminal", "tiles", "order", "sort", "arrange", "move", "drag", "add item", "new terminal", "several items", "multi", "watch list", "break even", "loss", "profit", "cut", "vendor", "next in line", "queue", "focus", "glow", "missed", "stuck on one item" },
      go = { { "Vendor price", { setting = "vendor" } } } },
    { id = "way", title = "Live Snipe: back from the mailbox",
      body = "Settings > Live Snipe > Play button at the minimap switches it on. As long as no snipe runs, a play arrow stands at the edge of the minimap. "
        .. "With the auction house open, a click starts your snipes and turns to the Live Snipe tab, whatever tab of Midas you are on. "
        .. "While it is closed, the arrow stands in cities where you have opened the auction house before. Next to an auctioneer it turns green, and its tooltip names who the click speaks to. One click opens the auction house and the Live Snipe tab "
        .. "and starts the snipes that ran when you left; if none ran, every terminal with limits. "
        .. "Midas remembers whether you use the full screen: the Full screen button of the tab is the choice, Esc leaves it only for the moment. "
        .. "The game finds the auctioneer next to you by itself when its Interact Key option is on (Options > Gameplay > Controls); without it, target the auctioneer first. "
        .. "Shift-drag moves it around the map; keep it off other buttons and windows, they would take the click. "
        .. "Starting a snipe only watches - every purchase and every post is still your press.",
      tags = { "shortcut", "minimap", "play", "arrow", "mailbox", "one click", "open", "auctioneer", "full screen", "interact" },
      go = { { "Play button", { setting = "way" } } } },
    { id = "auto", title = "Live Snipe: automatic limits",
      body = "The Auto button on the dock and on every terminal hands the two limits of an item to the module. "
        .. "With every answer of the auction house it sets Buy to a share below the item's normal price - or below the sell wall, where that is lower - and Sell from at the price the market sells at, "
        .. "writes both into the fields and keeps them moving with the market. "
        .. "The normal price is the market level - the price half of the listed units are at or below, so a few cheap units do not move it - or the Fair price of Midas. "
        .. "It follows a market that moved over about a minute: a sudden cheap offer is a chance to buy first and the new normal only later. "
        .. "Sell from is the price of the first sell wall: going up from Buy to, the price at which the offers add up to 3 % of all units listed, so a few cheap units do not move it. "
        .. "With no such wall in the list it is the price of the cheapest offer above Buy to; "
        .. "it never asks less than the buy limit plus the auction house cut. "
        .. "With Post at the same price switched off in Settings it goes one copper under that price. "
        .. "Out of the box Buy to lies 30 % below the lower of the two and Sell from goes by the sell wall; both can be changed in Settings > Live Snipe. "
        .. "SELL arms only when nobody else stands below Sell from: the cheaper offers in front are bought up first. "
        .. "An item on Auto starts without typed limits. Typing a limit switches Auto off for that item, and the limits stay where Auto left them. "
        .. "The normal price is never above Fair: in a price spike Buy to stays below Fair and Auto waits for cheaper offers. "
        .. "When the market stands 25 % or more above Fair, the terminal and a chat line say so. "
        .. "Auto sets limits and nothing else: every purchase and every post is still your press, and the budget counts as always.",
      tags = { "auto", "automatic", "spike", "above fair", "warning", "orange", "trailing", "sell wall", "below fair", "percent", "default", "sell from", "calculate" },
      go = { { "How far below", { setting = "autopct" } }, { "Normal price", { setting = "autobase" } }, { "Sell at", { setting = "autosell" } } } },
    { id = "finder", title = "Snipe Opportunity Finder",
      body = "The Opportunity Finder button on the Live Snipe dock looks for bait: a few units of a common, stacking item "
        .. "offered far below its market level, the kind of offer others undercut unseen. "
        .. "A scan sees a bait only if it stood there at that moment, so the finder keeps running: it takes the common items of your newest Midas scan, "
        .. "asks the auction house for them one by one, round after round, and takes on more items with every round - a net that widens with time. "
        .. "It lists what is there now, with the cheap units and their price beside the next regular offer, and drops a find when its bait is gone. "
        .. "Snipes go first: the finder asks only when none of them is waiting. It runs until you stop it or close the auction house. "
        .. "A click on a find puts the item on the dock and fills in the buy limit if the item has none yet; "
        .. "the sell limit and Start stay yours. The finder only searches - it never buys. "
        .. "After a Midas scan the net is ordered anew. "
        .. "Filter narrows what it looks at: words of the name (-word keeps items out), item level, required level, market price, "
        .. "units listed, quality and kind; of a find what it costs and what it earns at the next regular price after the 5% cut. "
        .. "It works on stacking goods, as the finder does; weapons and armor are not part of it. "
        .. "The Live Snipe tab shows the same finds.",
      tags = { "finder", "bait", "opportunity", "scammer", "filter", "level", "quality", "profit" },
      go = { { "How far below the market", { setting = "baitpct" } } } },
    { id = "cmd", title = "/midas snipe", kind = "cmd", cmd = "/midas snipe",
      body = "Shows or hides the Live Snipe dock at the auction house. "
        .. "/midas snipe on and /midas snipe off switch the whole module. "
        .. "The x of the dock hides it until your next visit; Settings turns it off for good. /midas snipe stop ends every running snipe, "
        .. "/midas snipe stats tells how your presses on BUY went: bought, too late, unanswered, and how long each step took. "
        .. "/midas snipe dump prints the raw rows of the open item." },
  },

  slash = {
    { verb = "snipe", help = "/midas snipe  -  show or hide the Live Snipe dock (on, off, stop, stats, dump)",
      run = function(rest)
        rest = type(rest) == "string" and rest:lower():match("^%s*(.-)%s*$") or ""
        if rest == "on" or rest == "off" then
          setEnabled(rest == "on")
          say(active and "switched on. The dock comes with the auction house window."
            or "switched off.")
          return
        end
        if not active then
          if rest == "" or rest == "stop" or rest == "stats" or rest == "dump" or rest:match("^%a+%s+%d+$") then
            say(OFF_NOTE)
            return
          end
          return false
        end
        -- the dock's item clicks: Midas' chart and item menu of an item
        local what, idText = rest:match("^(%a+)%s+(%d+)$")
        if what == "chart" or what == "menu" then
          local ui = MidasAPI.UI
          local id = tonumber(idText)
          if not (ui and ui.OpenChart and ui.ItemMenu) then
            say("the Midas window is not loaded (Midas_UI).")
          elseif what == "menu" then
            ui.ItemMenu(id)
          elseif not ui.OpenChart(id) then
            say("no chart for " .. itemName(id) .. " yet - scan the auction house first.")
          end
          return
        end
        if rest == "board" then
          local ui = MidasAPI.UI
          if ui and ui.OpenTab and ui.OpenTab("snipe") and S.Page then S.Page.SetView("term") end
        elseif rest == "stop" then
          stop("Stopped.")
        elseif rest == "stats" then
          A.stats()
        elseif rest == "dump" then
          dump()
        elseif rest == "" then
          togglePanel()
        else
          return false
        end
      end },
  },

  events = {
    -- a sale mail was read: the results count it
    TRADE_RECORDED = function()
      if not active then return end
      A.known = nil
      changed()
    end,
    -- new prices: the open list is searched again (a search, never a purchase)
    SCAN_COMPLETE = function()
      if not active or not ahOpen then return end
      -- a running finder orders its net anew with the next round
      if finder.phase == "verify" then finder.fresh = true; return end
      if not (flyout and flyout:IsShown()) then return end
      C_Timer.After(2, function()
        if flyout:IsShown() and ahOpen and finder.phase ~= "verify" then findStart() end
      end)
    end,
  },

  itemMenu = {
    { label = "Live Snipe this item",
      shown = function(item) return active and ahOpen and tonumber(item) ~= nil end,
      run = function(item)
        local id = tonumber(item)
        if not id then return end
        cand = { id = id, key = makeKey(id) }
        stopNote = nil
        slotAdd(id)
        if panel then panel.shownId = nil end
        showPanel()
        changed()
      end },
  },
})

if not ok then
  say("not registered (" .. tostring(err) .. (field and (", " .. field) or "") .. ")")
end

-- what the tab (Page.lua) reads and may ask for
S.core = {
  db = db, book = book, itemName = itemName, itemIcon = itemIcon, modClick = modClick,
  itemTip = function(owner, id, icon) return itemTipAt(owner, id, nil, icon) end,
  enabled = function() return active end,
  setEnabled = function(on) setEnabled(on) end,
  ahOpen = function() return ahOpen end,
  running = function() return leadRun() or runs[1] end,
  cand = function() return cand end,
  finder = function() return finder end,
  finderLine = finderLine,
  -- the finder's filter: as saved, how many conditions, one of them set, what passes
  filter = function() return type(db().find) == "table" and db().find or {} end,
  filterOn = function() local f = A.filter(); return f and f.n or 0 end,
  setFilter = A.setFilter, filterCount = A.filterCount,
  dockShown = function() return panel ~= nil and panel:IsShown() end,
  show = function() if not (panel and panel:IsShown()) then showPanel() end end,
  stop = function(note) stop(note) end,
  findStart = function() findStart() end,
  findStop = function() findStop("Stopped.") end,
  pick = function(b) pick(b); openAtAH(b.id) end,

  -- the terminals
  maxSlots = MAX_SLOTS,
  slots = function() return db().watch end,
  move = A.move,
  runs = function() return runs end,
  runOf = runOf,
  fairFixed = fairFixed,
  cost = A.cost, basis = A.basis, vendor = A.vendor, profit = A.profit,
  -- the character's gold, the budget set (0 = none), what this visit's
  -- purchases cost and what a BUY may still spend
  -- and what was spent against the budget since it was set
  purse = function() return GetMoney() or 0, db().budget or 0, stats.spent or 0, funds(), db().used or 0 end,
  -- the budget from the board: counts at once for every running snipe
  setBudget = function(c)
    budgetSet(c)
    if panel and panel.budget and (panel.budget.focus or 0) == 0 then panel.budget:Set(c) end
    for _, r in ipairs(runs) do evaluate(r) end
    redraw()
  end,
  -- What lies in the bags, as the game counts it, asked anew with every
  -- repaint: a count kept from the last change of the bags went stale after
  -- mail and posts.
  bagStock = function(id)
    local count = (C_Item and C_Item.GetItemCount) or GetItemCount
    if count then
      local ok, n = pcall(count, id)
      if ok and type(n) == "number" then return n end
    end
    return (bagStock(id)) or 0
  end,
  limits = limits,
  setLimit = function(id, field, copper) limitChanged(field, copper, id, true) end,
  -- the units per post of an item (nil = everything)
  lot = A.lot,
  setLot = function(id, n) A.setLot(id, n, true) end,
  -- the most units a snipe of the item buys (nil = no limit)
  most = A.most,
  setMost = function(id, n) A.setMost(id, n, true) end,
  mostTip = A.MOST_TIP,
  least = A.least,
  setLeast = function(id, n) A.setLeast(id, n) end,
  leastTip = A.LEAST_TIP,
  -- the item in focus: its whole seconds (nil = not this one), why
  focusLeft = A.focusLeft, focusTip = A.focusTip,
  -- Auto: the limits of an item come from its market
  auto = A.is,
  setAuto = function(id, on) A.set(id, on) end,
  autoTip = function(id)
    local out = {}
    for _, line in ipairs(A.TIP) do out[#out + 1] = line end
    for _, line in ipairs(A.lines(id)) do out[#out + 1] = line end
    return out
  end,
  start = function(id) start(id) end,
  startAll = function() startAll() end,
  stopItem = function(id) stopRun(runOf(id), "Stopped.") end,
  add = function(id)
    local okAdd = slotAdd(tonumber(id))
    changed()
    return okAdd
  end,
  -- the field on the tab: items by name, and one of them onto a terminal
  -- (false and why: "have" = it has one already, "full" = none is free)
  readNames = A.readNames, find = A.find,
  put = function(id)
    if slotOf(id) then return false, "have" end
    if not slotAdd(id) then return false, "full" end
    changed()
    return true
  end,
  -- a click elsewhere closes the field, as it does the money fields
  watchField = function(row, on)
    openRows[row] = on and true or nil
    watchClicks()
  end,
  remove = function(id) slotRemove(id) end,
  face = function(id) return face(runOf(id), id) end,
  actionButton = function(parent, w, h, name) look(); return mkAction(parent, name, w, h) end,
  -- the one action button: its press, and what it shows (item, face, big, small)
  press = press,
  leadFace = function()
    local mode, big, small = face(lead, leadId)
    return lead and lead.id or nil, mode, big, small
  end,
  queue = A.queue, serve = A.serve,
  syncWheel = function() syncWheel(); A.way.sync() end,
  wheel = function() return wheelOn end,
  key = function() return A.keyOn end,
  paintButton = paintButton,
  moneyRow = function(...) look(); return moneyRow(...) end,
  color = function(key, alpha) look(); return rgb(key, alpha) end,
  -- the item of a terminal: as on every Midas page
  itemClick = function(id, mouse)
    itemClick(id, mouse, function() if not openAtAH(id) then ask("chart", id) end end)
  end,
  -- seconds between two answers for one item, the slowest of the running ones
  lap = function()
    local slow
    for _, r in ipairs(runs) do
      if r.lap and (not slow or r.lap > slow) then slow = r.lap end
    end
    return slow
  end,
  waiting = function() return #runs > 0 and now() < quietUntil end,
}

-- entry points for offline tests
S._test = {
  state = function() return (cand and runOf(cand.id)) or runs[1], cand, stats, stopNote, panel end,
  runs = function() return runs end,
  runOf = runOf,
  lead = function() return leadRun() end,
  hooked = function() return hooked end,
  registered = function(name) return ev.IsEventRegistered ~= nil and ev:IsEventRegistered(name) == true end,
  start = function(id) start(id) end, stop = stop,
  act = function(id)
    if not id then act(); return end
    local r = runOf(id)
    if r then act(r) end
  end,
  askKey = A.askKey, way = A.way,
  tick = tick, limitChanged = limitChanged, setAuto = A.set, isAuto = A.is, setLot = A.setLot, lot = A.lot,
  setMost = A.setMost, most = A.most, setLeast = A.setLeast, least = A.least,
  AUTO = { trail = A.TRAIL, minUnits = A.MIN_UNITS },
  finder = function() return finder end, findStart = findStart, pick = pick,
  place = function() placePanel() end,
  event = function(name, ...) ev:GetScript("OnEvent")(ev, name, ...) end,
  redrawFinder = function() redrawFinder() end,
  wheel = function() return wheelOn end,
  -- the item in focus, the seconds it has left, one frame of its clock
  focus = function() local r = focusRun(); return r and r.id or nil end,
  focusLeft = function() return focusRun() and (focus.till - now()) or 0 end,
  frame = function() focusClock:GetScript("OnUpdate")(focusClock, 0) end,
  FOCUS = { hold = FOCUS_HOLD, gap = FOCUS_GAP, armed = FOCUS_ARMED, wait = FOCUS_WAIT },
  resting = function(id) local r = runOf(id); return r ~= nil and A.resting(r) end,
  A = A, funds = funds,
}
