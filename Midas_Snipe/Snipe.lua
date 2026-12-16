-- Midas Live Snipe
-- Author: Rebo
--
-- Watches the ONE item that is open in the auction house against a buy limit
-- and a sell limit. While the snipe runs the module asks the auction house for
-- that item again every few seconds and compares the answer with the limits.
-- It never buys or posts by itself: every purchase and every post is one press
-- of the player on the action button. That button stays at one place and
-- changes its function with the market (BUY / CONFIRM / SELL / watching).
--
-- The snipe ends when the auction house closes, when another item is opened or
-- another search is started, and with Stop.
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
local ACT_WAIT = 4          -- seconds to wait for the answer to a purchase or a post
local MISS_SHOW = 8         -- seconds the button names a purchase that did not happen
local MAX_ROWS = 60         -- rows read per list (cheapest first)
local DOCK_W, DOCK_H = 786, 96   -- the dock: a flat strip as wide as Midas' sell helper
local LIST_H = 144          -- the list of opportunities below it
local SELL_ZONE = 94        -- below the auction house: its tab row and Midas' sell helper
local SIDE_ZONE = 740       -- right of it: Midas' offer book and price chart
local LOG_MAX = 400         -- entries kept for the tab's sums of a day and a week
local FIND_CHECK = 12       -- candidates asked for at the auction house per search
local FIND_ROWS = 10        -- opportunities listed
local FIND_MIN_LISTED = 40  -- a common item: at least this many units of other sellers
local FIND_MIN_REF = 50     -- and a market level of at least this (copper)
local FIND_WAIT = 5         -- seconds to wait for one candidate's list

local ahOpen = false
local cand                  -- { id, key }: the item last opened in the auction house
local run                   -- the running snipe (nil = off)
local own = false           -- true while the module sends a search of its own
local panel
local stats = { bought = 0, spent = 0, posted = 0 }
local stopNote              -- why the snipe is off
local finder = { phase = "idle", found = {} }   -- the opportunity search
local flyout
local active = false        -- the master switch (MidasSnipeDB.enabled) as it stands

-- the version comes from the toc, which is written with the release
local VERSION = "?"
do
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  if type(get) == "function" then
    local ok, v = pcall(get, ADDON, "Version")
    if ok and type(v) == "string" and v ~= "" then VERSION = v end
  end
end

local redraw, stop, findStop, redrawFinder, placePanel

-- the tab in the Midas window shows what happens here
local function changed()
  if S.Page and S.Page.Changed then S.Page.Changed() end
end

-- ===== saved data ============================================================
-- MidasSnipeDB is loaded after this file has run: read it in callbacks only
-- enabled: the module ships switched off (Settings > Live Snipe switches it on)
local DEF = { enabled = false, interval = 3, duration = 3, sound = true, budget = 0, baitPct = 40, auto = true, wheel = false }
local function db()
  if type(MidasSnipeDB) ~= "table" then MidasSnipeDB = {} end
  local d = MidasSnipeDB
  if type(d.items) ~= "table" then d.items = {} end
  if type(d.log) ~= "table" then d.log = {} end
  if type(d.sum) ~= "table" then d.sum = {} end
  -- the dock's own place is an offset from the auction house window (0.2.0)
  if type(d.pos) == "table" and (type(d.pos[1]) ~= "number" or type(d.pos[2]) ~= "number") then d.pos = nil end
  for k, v in pairs(DEF) do
    if d[k] == nil then d[k] = v end
  end
  d.shown = nil   -- 0.1.0 let the x switch the panel off for good
  return d
end

local function limits(id)
  local e = id and db().items[id]
  return (e and e.buy) or 0, (e and e.sell) or 0
end

local function setLimit(id, field, copper)
  local items = db().items
  local e = items[id] or {}
  e[field] = (copper and copper > 0) and copper or nil
  items[id] = (e.buy or e.sell) and e or nil
end

-- ===== small helpers =========================================================
local function now() return GetTime() end

-- a purchase ("b") or a post ("p") that went through, for the tab's sums
local function record(kind, id, qty, total)
  if not time or (qty or 0) <= 0 then return end
  L.Record(db(), { t = time(), id = id, k = kind, q = qty, c = max(0, floor(total or 0)) }, LOG_MAX)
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

local function fairOf(id)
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

-- ===== the decision ==========================================================
local function funds()
  local f = GetMoney() or 0
  local b = db().budget or 0
  if b > 0 then f = min(f, max(0, b - stats.spent)) end
  return f
end

local function evaluate()
  local r = run
  if not r or not r.rows then return end
  if r.phase ~= "scan" and r.phase ~= "ready" then return end
  local have, loc = bagStock(r.id)
  local kind = have > 0 and sellKind(r.id, loc) or nil
  local plan = L.Decide({
    commodity = r.commodity, rows = r.rows, buyMax = r.buyMax, sellMin = r.sellMin,
    funds = funds(), have = have, canSell = kind ~= nil, fair = fairOf(r.id),
  })
  if plan.kind == "sell" then
    plan.sellKind = kind
    if kind == "item" then plan.qty = 1 end
  end
  local was = r.plan and r.plan.kind or "wait"
  r.plan = plan
  r.phase = (plan.kind == "wait") and "scan" or "ready"
  r.have = have
  r.low = plan.low or L.LowestForeign(r.rows, r.commodity)
  r.noSell = r.sellMin > 0 and have > 0 and kind == nil
  if plan.kind ~= "wait" then r.missed = nil end   -- the next chance is here
  if plan.kind ~= "wait" and was ~= plan.kind and db().sound and PlaySound then
    PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959, "Master")
  end
  redraw()
end

-- back to watching; asks the auction house again at once. The rows read
-- before go: after a purchase or a post they no longer show the market.
-- why: a purchase that did not happen ("fast", "silent", "lapsed", "failed");
-- the button names it for a few seconds, so a miss never looks like a hang.
local function rescan(why)
  local r = run
  if not r then return end
  r.phase, r.phaseAt, r.plan, r.due = "scan", now(), nil, 0
  r.missed = why and { at = now(), why = why } or nil
  r.rows, r.rowsAt, r.pending = nil, nil, false
  redraw()
end

local function cancelQuote()
  if AH.CancelCommoditiesPurchase then pcall(AH.CancelCommoditiesPurchase) end
end

-- ===== asking the auction house ==============================================
local function sendQuery()
  local r = run
  r.sentAt, r.pending = now(), true
  own = true
  announce(r.id)
  pcall(AH.SendSearchQuery, r.key, priceSort(), false)
  own = false
end

local function tick()
  local r = run
  if not r then return end
  if not ahOpen then stop("The auction house was closed."); return end
  local t = now()
  if r.phase == "quote" and t - r.phaseAt > QUOTE_WAIT then
    cancelQuote(); rescan("silent")
  elseif r.phase == "confirm" and t - r.phaseAt > CONFIRM_HOLD then
    cancelQuote(); rescan("lapsed")
  elseif (r.phase == "buying" or r.phase == "posting") and t - r.phaseAt > ACT_WAIT then
    rescan()
  end
  if r.phase ~= "scan" and r.phase ~= "ready" then return end
  local every = max(2, tonumber(db().interval) or DEF.interval)
  if r.pending and t - r.sentAt > ANSWER_WAIT then r.pending = false end
  if not r.pending and t >= r.due and throttleReady() then
    r.due = t + every
    sendQuery()
  end
  -- an armed button rests on a fresh answer only
  if r.phase == "ready" and r.rowsAt and t - r.rowsAt > every * 2 + 3 then
    r.phase, r.plan = "scan", nil
    redraw()
  end
end

-- ===== the mouse wheel =======================================================
-- An option, off by default. While a snipe runs, one notch of the wheel is one
-- press on the action button: a key binding of the game that lasts as long as
-- the run. The notch is the player's, and each one does one step, like a click.
local wheelOwner = CreateFrame("Frame")
local wheelOn = false
local function syncWheel()
  local want = run ~= nil and panel ~= nil and db().wheel == true
  if want == wheelOn then return end
  -- the game changes no binding in combat: ask again when the fight is over
  if type(InCombatLockdown) == "function" and InCombatLockdown() then
    pcall(wheelOwner.RegisterEvent, wheelOwner, "PLAYER_REGEN_ENABLED")
    return
  end
  if want then
    if type(SetOverrideBindingClick) ~= "function" then return end
    SetOverrideBindingClick(wheelOwner, true, "MOUSEWHEELUP", "MidasSnipeAction", "LeftButton")
    SetOverrideBindingClick(wheelOwner, true, "MOUSEWHEELDOWN", "MidasSnipeAction", "LeftButton")
  elseif type(ClearOverrideBindings) == "function" then
    ClearOverrideBindings(wheelOwner)
  end
  wheelOn = want
end
wheelOwner:SetScript("OnEvent", function(self)
  pcall(self.UnregisterEvent, self, "PLAYER_REGEN_ENABLED")
  syncWheel()
  redraw()
end)

-- ===== start and stop ========================================================
stop = function(note)
  local r = run
  if not r then
    if note then stopNote = note; redraw() end
    return
  end
  if r.phase == "quote" or r.phase == "confirm" then cancelQuote() end
  if r.ticker then r.ticker:Cancel() end
  run = nil
  stopNote = note
  syncWheel()
  redraw()
end

local function start()
  if run then return end
  if not ahOpen then stopNote = "Open the auction house first."; redraw(); return end
  if not cand then stopNote = "Open an item in the auction house first."; redraw(); return end
  local buy, sell = limits(cand.id)
  local ok, why = L.Check(buy, sell)
  if not ok then stopNote = why; redraw(); return end
  stats = { bought = 0, spent = 0, posted = 0 }
  stopNote = nil
  findStop()
  run = { id = cand.id, key = cand.key, buyMax = buy, sellMin = sell,
          phase = "scan", phaseAt = now(), due = 0, pending = false }
  run.ticker = C_Timer.NewTicker(TICK, tick)
  tick()
  if run then syncWheel() end
  redraw()
end

-- a limit was typed in the panel
local function limitChanged(field, copper)
  local it = run or cand
  if not it then return end
  setLimit(it.id, field, copper)
  local r = run
  if not r then
    stopNote = nil
    redraw()
    return
  end
  local buy, sell = limits(r.id)
  local ok, why = L.Check(buy, sell)
  if not ok then stop(why); return end
  r.buyMax, r.sellMin = buy, sell
  if r.phase == "quote" or r.phase == "confirm" then cancelQuote() end
  if r.phase ~= "buying" and r.phase ~= "posting" then
    r.phase, r.plan = "scan", nil
    evaluate()
  end
end

-- ===== the opportunity finder ================================================
-- Looks through the prices Midas holds from its newest scan for common,
-- stacking items with a bait (Logic.lua L.Bait), asks the auction house for the
-- best candidates one by one and lists what is still there. It only searches:
-- a row of the list picks the item for the panel, nothing more.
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
  local list, seen = {}, 0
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
      if b and (maxStack(id) or 0) > 1 then
        b.id = id
        list[#list + 1] = b
      end
    end
  end
  table.sort(list, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.id < b.id
  end)
  return list, nil, (rows and rows.ts) or snap.ts, seen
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
  if #f.found > 0 and db().sound and PlaySound then
    PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959, "Master")
  end
  redrawFinder()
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
  if f.idx >= #f.queue then findDone(); return end
  if not throttleReady() then return end
  f.idx = f.idx + 1
  f.cur, f.sentAt = f.queue[f.idx], t
  own = true
  announce(f.cur.id)
  pcall(AH.SendSearchQuery, makeKey(f.cur.id), priceSort(), false)
  own = false
  redrawFinder()
end

-- the list of one candidate arrived
local function findAnswer(id, rows)
  local f = finder
  if f.phase ~= "verify" or not f.cur or f.cur.id ~= id then return end
  f.cur = nil
  if rows then
    local ratio = (tonumber(db().baitPct) or DEF.baitPct) / 100
    local b = L.Bait(rows, ratio, FIND_MIN_LISTED, FIND_MIN_REF)
    if b then
      b.id = id
      f.found[#f.found + 1] = b
      table.sort(f.found, function(a, c) return a.score > c.score end)
    end
  end
  redrawFinder()
end

local function findStart()
  local f = finder
  if f.ticker then f.ticker:Cancel(); f.ticker = nil end
  f.phase, f.cur, f.note, f.found, f.queue, f.idx = "done", nil, nil, {}, {}, 0
  if run then
    f.note = "Stop the running snipe first."
  elseif not ahOpen then
    f.note = "Open the auction house first."
  else
    local list, why, ts, seen = collect()
    f.ts, f.seen = ts, seen or 0
    if not list then
      f.note = why
    else
      for i = 1, min(#list, FIND_CHECK) do f.queue[i] = list[i] end
      if #f.queue > 0 then
        f.phase = "verify"
        f.ticker = C_Timer.NewTicker(TICK, findTick)
        findTick()
      end
    end
  end
  redrawFinder()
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
  -- a window without that view: the search of the box itself; it ends a
  -- running snipe like every search of the player, so only without one
  if not run and type(bar) == "table" and bar.StartSearch then
    own = true
    local ok = pcall(bar.StartSearch, bar)
    own = false
    return ok and true or false
  end
  return false
end

-- a row of the list: the item goes into the panel; its buy limit is filled in
-- only when the item has no limits of its own yet
local function pick(b)
  if run and run.id ~= b.id then stop("Stopped: another item was chosen.") end
  if not run then
    cand = { id = b.id, key = makeKey(b.id) }
    stopNote = nil
    local buy, sell = limits(b.id)
    if buy <= 0 and sell <= 0 then setLimit(b.id, "buy", b.top) end
    if panel then panel.shownId = nil end
  end
  redraw()
end

-- ===== the player's press ====================================================
-- One press, one step: ask for the price of a commodity purchase, confirm it,
-- buy one auction, or post. Nothing here runs without the press.
local function act()
  local r = run
  if not r or not ahOpen then return end
  local p, t = r.plan, now()
  if r.phase == "ready" and p and p.kind == "buy" then
    if p.commodity then
      r.phase, r.phaseAt = "quote", t
      if not pcall(AH.StartCommoditiesPurchase, r.id, p.qty) then rescan() end
    else
      r.phase, r.phaseAt = "buying", t
      r.moneyAt, r.moneyUntil = GetMoney(), t + 10
      if not pcall(AH.PlaceBid, p.auctionID, p.total) then rescan() end
    end
  elseif r.phase == "confirm" and p then
    r.phase, r.phaseAt = "buying", t
    r.moneyAt, r.moneyUntil = GetMoney(), t + 10
    if not pcall(AH.ConfirmCommoditiesPurchase, r.id, p.qty) then rescan() end
  elseif r.phase == "ready" and p and p.kind == "sell" then
    -- the bags as they are now, not as they were when the plan was made
    local have, loc = bagStock(r.id)
    if have <= 0 or not loc then evaluate(); return end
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
    if not ok then rescan() end
  end
  redraw()
end

-- ===== what the player opens =================================================
local function onUserSearch(key)
  if type(key) ~= "table" or type(key.itemID) ~= "number" then return end
  findStop("Stopped: you searched yourself.")
  if run and run.id ~= key.itemID then stop("Stopped: another item was opened.") end
  if not run then
    if not cand or cand.id ~= key.itemID then stopNote = nil end
    cand = { id = key.itemID, key = copyKey(key) }
  end
  redraw()
end

local function onUserBrowse()
  findStop("Stopped: you searched yourself.")
  if run then stop("Stopped: another search was started.") end
end

-- The hooks go on the first time the module is switched on. A hook cannot come
-- off again, so each one looks at the switch itself.
local hooked = false
local function hookAH()
  if hooked or not hooksecurefunc then return end
  hooked = true
  for _, fn in ipairs({ "SendSearchQuery", "SendSellSearchQuery" }) do
    if type(AH[fn]) == "function" then
      hooksecurefunc(AH, fn, function(key) if active and not own then onUserSearch(key) end end)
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

-- ===== the dock ==============================================================
-- A flat strip docked to the auction house window, like Midas' sell helper.
-- It looks for a free place of its own (placePanel): it never lies on the
-- auction house window, on Midas' Scan button, its docks or their places.
local HEAD = "LIVE SNIPE"
local CLOSE_TIP = "Hides the dock until your next auction house visit. "
  .. "Settings > Live Snipe > Dock at the auction house turns it off for good."

-- one note in the chat the first time the x is used (as Midas' docks do)
local function closeHint()
  local d = db()
  if d.closeHint then return end
  d.closeHint = true
  say("dock hidden until your next auction house visit. Settings > Live Snipe turns it off for good.")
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

local function itemTipAt(owner, id, anchor)
  if not (GameTooltip and id) then return false end
  GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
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
local function moneyRow(parent, x, y, title, onChange)
  local row = {}
  local t = mkText(parent, "small", "sub")
  t:SetPoint("TOPLEFT", x, y - 5)
  t:SetWidth(94)
  t:SetJustifyH("LEFT")
  t:SetText(title)
  local boxes = {}
  local function read()
    return L.Copper(boxes[1]:GetText(), boxes[2]:GetText(), boxes[3]:GetText())
  end
  -- the numbers in the size of Midas' body text; two digits fit with room
  local probe = mkText(parent, "body", "text", "medium")
  probe:Hide()
  local font, size, flags = probe:GetFont()
  local bx = x + 96
  for i, spec in ipairs({ { "g", 62, 5 }, { "s", 42, 2 }, { "c", 42, 2 } }) do
    local box = mkSurface(parent, "bg0", "border")
    box:SetSize(spec[2], BOX_H)
    box:SetPoint("TOPLEFT", bx, y)
    box:EnableMouse(true)
    local unit = mkText(box, "small", "muted")
    unit:SetPoint("RIGHT", -5, 0)
    unit:SetText(spec[1])
    local eb = CreateFrame("EditBox", nil, box)
    eb:SetPoint("LEFT", 5, 0)
    eb:SetPoint("RIGHT", -15, 0)
    eb:SetHeight(BOX_H - 2)
    if font then eb:SetFont(font, size or 12, flags or "") else eb:SetFontObject("GameFontHighlight") end
    eb:SetTextColor(rgb("text"))
    eb:SetJustifyH("RIGHT")
    eb:SetAutoFocus(false)
    eb:SetNumeric(true)
    eb:SetMaxLetters(spec[3])
    eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    eb:SetScript("OnTabPressed", function() boxes[i % 3 + 1]:SetFocus() end)
    eb:SetScript("OnTextChanged", function(_, user) if user then onChange(read()) end end)
    eb:SetScript("OnEditFocusGained", function() box:SetBackdropBorderColor(rgb("accent")) end)
    eb:SetScript("OnEditFocusLost", function() box:SetBackdropBorderColor(rgb("border")) end)
    -- a click anywhere in the field, also on its unit letter, starts typing
    box:SetScript("OnMouseDown", function() eb:SetFocus() end)
    boxes[i] = eb
    bx = bx + spec[2] + 3
  end
  function row:Set(copper)
    local g, s, c = L.Split(copper)
    local empty = (copper or 0) <= 0
    boxes[1]:SetText((empty or g == 0) and "" or tostring(g))
    boxes[2]:SetText((empty or (g == 0 and s == 0)) and "" or tostring(s))
    boxes[3]:SetText(empty and "" or tostring(c))
  end
  function row:Unfocus()
    for _, eb in ipairs(boxes) do eb:ClearFocus() end
  end
  row.boxes = boxes
  return row
end

-- The free place. Blocked are the auction house window, everything of it that
-- sticks out (tabs, buttons of Midas and of other addons) and the places Midas
-- keeps for its own docks, shown or not. All rectangles in the window's units.
local function freeSlot(host, hl, hr, ht, hb)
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
  local cands = {}
  local function add(l, t, h, noList)
    cands[#cands + 1] = { l = l, r = l + DOCK_W, t = t, b = t - h, noList = noList }
  end
  -- first with room for the list of opportunities, then the strip alone
  for pass = 1, 2 do
    local h, noList = (pass == 1) and (DOCK_H + LIST_H) or DOCK_H, pass == 2
    add(hl + 12, hb - SELL_ZONE - 4, h, noList)               -- below the auction house
    add(hr + SIDE_ZONE + 2, ht - 12, h, noList)               -- right of Midas' docks
    add(hl - 2 - DOCK_W, ht - 12, h, noList)                  -- left of the auction house
    add(hl, ht + 4 + h, h, noList)                            -- above it
  end
  local _, slot = L.PickSlot(cands, blocks, screen)
  return slot
end

placePanel = function()
  local f = panel
  if not f then return end
  local host = f.host
  f:ClearAllPoints()
  f.tight = false
  local pos = db().pos
  if type(pos) == "table" and type(pos[1]) == "number" and type(pos[2]) == "number" then
    -- the player's own place, kept relative to the auction house window
    f:SetPoint("TOPLEFT", host, "TOPLEFT", pos[1], pos[2])
    f.noList = false
    return
  end
  local hl, hr, ht, hb = host:GetLeft(), host:GetRight(), host:GetTop(), host:GetBottom()
  local slot
  if hl and hr and ht and hb then slot = freeSlot(host, hl, hr, ht, hb) end
  if slot then
    f:SetPoint("TOPLEFT", host, "TOPLEFT", floor(slot.l - hl + 0.5), floor(slot.t - ht + 0.5))
    f.noList = slot.noList and true or false
  else
    f:SetPoint("TOPLEFT", host, "BOTTOMLEFT", 12, -(SELL_ZONE + 4))
    f.noList = false
    f.tight = (hl and hr and ht and hb) and true or false
  end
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
    if l and t and hl and ht then db().pos = { floor(l - hl + 0.5), floor(t - ht + 0.5) } end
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
    stop("Stopped.")
    f:Hide()
    closeHint()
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
    local it = run or cand
    if it then itemTipAt(self, it.id, "ANCHOR_TOPLEFT") end
  end)
  ib:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  ib:SetScript("OnClick", function(_, mouse)
    local it = run or cand
    if it then
      local id = it.id
      itemClick(id, mouse, function() if not openAtAH(id) then ask("chart", id) end end)
    end
  end)

  -- the limits
  f.buy = moneyRow(f, 210, -22, "Buy at or below", function(c) limitChanged("buy", c) end)
  f.sell = moneyRow(f, 210, -46, "Sell at or above", function(c) limitChanged("sell", c) end)
  f.budget = moneyRow(f, 210, -70, "Budget (0 = off)", function(c)
    db().budget = c
    if run and (run.phase == "scan" or run.phase == "ready") then evaluate() end
  end)

  f.toggle = mkButton(f, "Start", 118, 30)
  f.toggle:SetPoint("TOPLEFT", 466, -22)
  f.toggle:SetScript("OnClick", function()
    f.buy:Unfocus(); f.sell:Unfocus(); f.budget:Unfocus()
    if run then stop("Stopped.") else start() end
  end)

  f.find = mkButton(f, "Opportunity Finder", 118, 30)
  f.find:SetPoint("TOPLEFT", 466, -62)
  f.find:SetScript("OnClick", function()
    if not f.noList then flyout:Show() end
    findStart()
  end)
  tipOn(f.find, "Snipe Opportunity Finder", {
    "Looks through your newest Midas scan for bait - a few units far below the market - and checks the best finds at the auction house.",
    "It only searches. A click on a find puts the item into this dock." })

  -- the action button: one place, the function follows the market
  local a = mkSurface(f, "bg1", "border", "Button", "MidasSnipeAction")
  f.action = a
  a:SetSize(186, 70)
  a:SetPoint("TOPLEFT", 590, -22)
  a:RegisterForClicks("LeftButtonDown")
  a.big = mkText(a, 18, "muted", "semi")
  a.big:SetPoint("CENTER", 0, 14)
  a.small = mkText(a, "tiny", "sub")
  a.small:SetPoint("TOP", a, "CENTER", 0, 0)
  a.small:SetWidth(176)
  a.small:SetWordWrap(true)
  a.small:SetJustifyH("CENTER")
  a:SetScript("OnClick", act)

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
  fclose:SetFrameLevel((fl:GetFrameLevel() or 0) + 5)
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
end

local function ageText(ts)
  if not ts or not time then return "" end
  local m = floor(max(0, time() - ts) / 60)
  if m < 1 then return "scan under a minute old" end
  if m < 120 then return "scan " .. m .. " min old" end
  return "scan " .. floor(m / 60) .. " h old"
end

-- what the finder has to say, for the list at the dock and for the tab
local function finderLine()
  local f = finder
  local line
  if f.phase == "verify" then
    line = string.format("Checking %d of %d at the auction house ...", f.idx, #f.queue)
  elseif f.note then
    line = f.note
  elseif f.phase == "idle" then
    line = ""
  elseif #f.found > 0 then
    line = string.format("%d found among %d common items, %s.", #f.found, f.seen or 0, ageText(f.ts))
  else
    line = string.format("No bait among %d common items, %s.", f.seen or 0, ageText(f.ts))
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
  busy = { rgb = { 0.19, 0.165, 0.115 }, edge = "accent", big = "accent" },
  buy  = { rgb = { 0.09, 0.33, 0.16 }, edge = "green", big = "text" },
  sell = { rgb = { 0.42, 0.14, 0.11 }, edge = "red", big = "text" },
}

local function paint(mode, big, small)
  local a, face = panel.action, FACES[mode]
  if face.rgb then
    a:SetBackdropColor(face.rgb[1], face.rgb[2], face.rgb[3], 1)
  else
    a:SetBackdropColor(rgb(face.fill))
  end
  a:SetBackdropBorderColor(rgb(face.edge))
  a.big:SetTextColor(rgb(face.big))
  a.big:SetText(big)
  a.small:SetText(small or "")
end

-- the limits the run works with, so that the market's price on the line above
-- is never read as the limit
local function limitsLine(r)
  local parts = {}
  if (r.buyMax or 0) > 0 then parts[#parts + 1] = "buy up to " .. L.Money(r.buyMax) end
  if (r.sellMin or 0) > 0 then parts[#parts + 1] = "sell from " .. L.Money(r.sellMin) end
  return "your limits: " .. table.concat(parts, ", ")
end

-- a purchase that did not happen: the reason, and what the market shows now
local MISS_TEXT = {
  -- one line of the button each: about 30 letters
  fast = "missed - someone was faster",
  silent = "missed - no price came back",
  lapsed = "missed - price not confirmed",
  failed = "missed - purchase failed",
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
  if not r.rows then return "waiting for the auction house ..." end
  if r.noSell then return "selling this kind of item is not supported yet" end
  if r.plan and r.plan.short then return "an offer is within the limit, but money or budget is short" end
  if r.sellMin > 0 and (r.have or 0) > 0 and r.low and r.low < r.sellMin then
    return "holding " .. r.have .. " - others are below your sell limit"
  end
  return (r.low and ("cheapest other offer " .. L.Money(r.low)) or "no other offers") .. "\n" .. limitsLine(r)
end

redraw = function()
  if not panel then return end
  local it = run or cand
  if it then
    panel.icon:SetTexture(itemIcon(it.id))
    panel.name:SetText(itemName(it.id))
    local parts = {}
    local fair = fairOf(it.id)
    if run and run.low then parts[#parts + 1] = "Lowest " .. L.Money(run.low) end
    if fair then parts[#parts + 1] = "Fair " .. L.Money(fair) end
    panel.market:SetText(table.concat(parts, "  \194\183  "))
  else
    panel.icon:SetTexture(nil)
    panel.name:SetText("No item yet")
    panel.market:SetText("Open an item to begin.")
  end
  -- the fields follow the item shown, never the typing
  local id = it and it.id or false
  if panel.shownId ~= id then
    panel.shownId = id
    local buy, sell = limits(id or nil)
    panel.buy:Set(buy)
    panel.sell:Set(sell)
    panel.budget:Set(db().budget)
  end
  panel.toggle.text:SetText(run and "Stop" or "Start")

  local r = run
  if not r then
    paint("off", "OFF", stopNote or "Set the limits, then Start.")
  else
    local p, ph = r.plan, r.phase
    if ph == "ready" and p and p.kind == "buy" then
      if p.commodity then
        paint("buy", "BUY " .. p.qty, L.Money(p.total) .. " in all, up to " .. L.Money(p.top) .. " each")
      else
        paint("buy", "BUY", "one auction for " .. L.Money(p.total)
          .. ((p.rowQty or 1) > 1 and ("  (row of " .. p.rowQty .. ")") or ""))
      end
    elseif ph == "quote" then
      paint("busy", "PRICE CHECK", "asking the auction house ...")
    elseif ph == "confirm" and p then
      paint("buy", "CONFIRM " .. p.qty, L.Money(p.quote or p.total) .. " in all")
    elseif ph == "buying" then
      paint("busy", "BUYING ...", "")
    elseif ph == "posting" then
      paint("busy", "POSTING ...", "")
    elseif ph == "ready" and p and p.kind == "sell" then
      paint("sell", "SELL " .. p.qty, L.Money(p.price) .. " each")
    else
      paint("wait", "WATCHING", waitLine(r))
    end
  end
  panel.session:SetText(string.format("This run: bought %d for %s, posted %d",
    stats.bought, L.Money(stats.spent), stats.posted))
  local hint = "One press per purchase and post."
  if wheelOn then hint = "Mouse wheel: one notch per purchase and post." end
  if panel.tight then
    hint = "No free place beside the auction house - drag this dock."
  elseif panel.noList and finder.phase ~= "idle" then
    hint = "Finder: see the Live Snipe tab of Midas."
  end
  panel.hint:SetText(hint)
  changed()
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
  redraw()
  -- once more when everything of the auction house is in its place; a running
  -- snipe keeps its place: the button must not move under the mouse
  C_Timer.After(0.6, function()
    if panel:IsShown() and not run then placePanel(); redraw() end
  end)
end

-- show the hidden dock, hide the shown one (hiding ends a running snipe)
local function togglePanel()
  if panel and panel:IsShown() then
    stop("Stopped.")
    panel:Hide()
  else
    showPanel()
  end
end

-- ===== events ================================================================
local ev = CreateFrame("Frame")
local EVENTS = {
  "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED",
  "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED",
  "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE",
  "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED",
  "AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_AUCTION_CREATED",
  "AUCTION_HOUSE_POST_ERROR", "AUCTION_HOUSE_SHOW_ERROR",
  "PLAYER_MONEY", "BAG_UPDATE_DELAYED",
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

local function gotRows(commodity, rows)
  local r = run
  r.commodity, r.rows, r.rowsAt, r.pending = commodity, rows, now(), false
  evaluate()
end

ev:SetScript("OnEvent", function(_, event, a1, a2)
  if event == "ADDON_LOADED" then
    if a1 == ADDON then
      pcall(ev.UnregisterEvent, ev, "ADDON_LOADED")
      if db().enabled == true then activate(true) end
    end
    return
  end
  if not active then return end
  if event == "AUCTION_HOUSE_SHOW" then
    ahOpen = true
    if db().auto ~= false then showPanel() end
    changed()
    return
  elseif event == "AUCTION_HOUSE_CLOSED" then
    ahOpen = false
    findStop()
    stop("The auction house was closed.")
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
  local r = run
  if not r then return end
  if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
    if a1 == r.id then gotRows(true, readCommodity(r.id)) end
  elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
    if type(a1) == "table" and a1.itemID == r.id then gotRows(false, readItems(a1)) end
  elseif event == "COMMODITY_PRICE_UPDATED" then
    if r.phase == "quote" then
      if L.QuoteOk(r.plan, a2) then
        r.plan.quote = a2
        r.phase, r.phaseAt = "confirm", now()
        redraw()
      else
        -- the market moved since the list: nothing is bought above the plan
        cancelQuote(); rescan("fast")
      end
    end
  elseif event == "COMMODITY_PRICE_UNAVAILABLE" then
    if r.phase == "quote" or r.phase == "confirm" then cancelQuote(); rescan("fast") end
  elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
    if r.phase == "buying" and r.plan then
      stats.bought = stats.bought + (r.plan.qty or 0)
      record("b", r.id, r.plan.qty or 0, r.plan.quote or r.plan.total)
      say(string.format("bought %d x %s for %s.", r.plan.qty or 0, itemName(r.id),
        L.Money(r.plan.quote or r.plan.total)))
      rescan()
    end
  elseif event == "COMMODITY_PURCHASE_FAILED" then
    if r.phase == "buying" then rescan("failed") end
  elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
    if r.phase == "buying" and r.plan and not r.plan.commodity then
      stats.bought = stats.bought + 1
      record("b", r.id, 1, r.plan.total)
      say(string.format("bought %s for %s.", itemName(r.id), L.Money(r.plan.total)))
      rescan()
    end
  elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
    if r.phase == "posting" and r.plan then
      stats.posted = stats.posted + (r.plan.posted or 0)
      record("p", r.id, r.plan.posted or 0, (r.plan.posted or 0) * (r.plan.price or 0))
      say(string.format("posted %d x %s at %s each.", r.plan.posted or 0, itemName(r.id), L.Money(r.plan.price)))
      rescan()
    end
  elseif event == "AUCTION_HOUSE_POST_ERROR" or event == "AUCTION_HOUSE_SHOW_ERROR" then
    if r.phase == "posting" or r.phase == "buying" then rescan() end
  elseif event == "PLAYER_MONEY" then
    -- what a purchase really cost counts against the budget
    if r.moneyAt and now() <= (r.moneyUntil or 0) then
      local paid = r.moneyAt - (GetMoney() or 0)
      if paid > 0 then
        stats.spent = stats.spent + paid
        r.moneyAt = nil
        -- an item purchase is through when the gold has left
        if r.phase == "buying" and r.plan and not r.plan.commodity then
          stats.bought = stats.bought + 1
          record("b", r.id, 1, paid)
          say(string.format("bought %s for %s.", itemName(r.id), L.Money(paid)))
          rescan()
        else
          redraw()
        end
      end
    end
  elseif event == "BAG_UPDATE_DELAYED" then
    evaluate()
  end
end)

-- ===== /midas snipe dump: the raw rows, for checking a client ================
local function dump()
  local it = run or cand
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
    Hint = "Every purchase and post is one press of yours on the dock at the auction house. The finder only searches.",
  },

  settings = {
    group = { name = "Live Snipe",
      blurb = "Watches the item open in the auction house against your limits. You press for every purchase and every post." },
    options = {
      { id = "enabled", kind = "switch", title = "Live Snipe", def = false,
        desc = "Switches the module on. Off, it does nothing at the auction house: no dock, no searches. On, the Live Snipe dock comes with the auction house window (WoW Forever), and every purchase and every post stays one press of yours.",
        cmd = "/midas snipe on",
        tags = { "snipe", "module", "switch on", "enable" },
        get = function() return db().enabled == true end,
        set = function(v) setEnabled(v) end },
      { id = "interval", kind = "slider", title = "Seconds between two looks", def = 3, min = 2, max = 10,
        desc = "How often the running snipe asks the auction house for the item again.",
        fmt = function(v) return floor(v) .. " s" end,
        get = function() return db().interval end,
        set = function(v) db().interval = max(2, min(10, floor(tonumber(v) or 3))) end },
      { id = "duration", kind = "seg", title = "Auction duration", def = 3,
        desc = "How long an auction posted with the SELL button runs.",
        opts = { { key = 1, label = "Short" }, { key = 2, label = "Medium" }, { key = 3, label = "Long" } },
        get = function() return db().duration end,
        set = function(v) db().duration = v end },
      { id = "auto", kind = "switch", title = "Dock at the auction house", def = true,
        desc = "The Live Snipe dock comes with every auction house visit; its x hides it for that visit only. Off: it stays away until you type /midas snipe or press Show the dock on the Live Snipe tab.",
        cmd = "/midas snipe",
        get = function() return db().auto ~= false end,
        set = function(v) db().auto = v and true or false end },
      { id = "sound", kind = "switch", title = "Sound when the button arms", def = true,
        desc = "Plays a sound when BUY or SELL appears.",
        get = function() return db().sound == true end,
        set = function(v) db().sound = v and true or false end },
      { id = "wheel", kind = "switch", title = "Mouse wheel presses the button", def = false,
        desc = "While a snipe runs, one notch of the mouse wheel is one press on the action button: BUY, CONFIRM or SELL, one step per notch. The wheel does this with the mouse away from lists that scroll, and gets its usual job back when the snipe stops. Watch the button: a notch takes whatever it shows.",
        tags = { "scroll wheel", "mouse wheel", "fast", "confirm" },
        get = function() return db().wheel == true end,
        set = function(v)
          db().wheel = v and true or false
          syncWheel()
          redraw()
        end },
      { id = "baitpct", kind = "slider", title = "Finder: how far below the market", def = 40, min = 10, max = 70,
        desc = "The Snipe Opportunity Finder lists an item when a few units are offered at or below this share of the next regular price.",
        fmt = function(v) return floor(v) .. " %" end,
        get = function() return db().baitPct end,
        set = function(v) db().baitPct = max(10, min(70, floor(tonumber(v) or 40))) end },
      { id = "resetpos", kind = "button", title = "Dock position", btn = "Reset",
        desc = "The dock looks for a free place below the auction house window by itself. Drag it to give it a place of your own; this button gives the choice back to the dock.",
        run = function()
          db().pos = nil
          if panel then placePanel(); redraw() end
        end },
    },
  },

  help = {
    { id = "about", title = "Live Snipe",
      body = "Live Snipe comes switched off: switch it on in Settings > Live Snipe, on the Live Snipe tab or with /midas snipe on. "
        .. "Then open one item in the auction house, set a buy limit and, if you like, a sell limit on the Live Snipe dock, and press Start. "
        .. "The module then asks the auction house for this item every few seconds. "
        .. "When other sellers offer it at or below the buy limit, the action button turns to BUY; "
        .. "while nobody else is below the sell limit and you hold the item in your bags, it turns to SELL. "
        .. "The button stays at one place and nothing happens without your press: one press per step. "
        .. "A commodity purchase takes two presses - the first asks for the price, the second confirms it, "
        .. "and nothing is bought if the price is above what the list showed. "
        .. "With Mouse wheel presses the button switched on in Settings, a notch of the wheel is such a press while the snipe runs. "
        .. "The snipe stops when you close the auction house, open another item or start another search. "
        .. "With both limits set, the sell limit must be above the buy limit. "
        .. "Budget is the most a run may spend; 0 means your gold is the only limit. "
        .. "The Live Snipe tab of the Midas window adds up what your presses bought and posted.",
      tags = { "snipe", "undercut", "buy limit", "sell limit" },
      go = { { "Switch it on", { setting = "enabled" } }, { "Mouse wheel", { setting = "wheel" } } } },
    { id = "finder", title = "Snipe Opportunity Finder",
      body = "The Opportunity Finder button on the Live Snipe dock looks for bait: a few units of a common, stacking item "
        .. "offered far below its market level, the kind of offer others undercut unseen. "
        .. "It reads the prices of your newest Midas scan, asks the auction house for the best candidates one by one "
        .. "and lists what is still there, with the cheap units and their price beside the next regular offer. "
        .. "A click on a find puts the item on the dock and fills in the buy limit if the item has none yet; "
        .. "the sell limit and Start stay yours. The finder only searches - it never buys. "
        .. "After every Midas scan the open list is searched again. An old scan finds old bait: scan first. "
        .. "The Live Snipe tab shows the same finds.",
      tags = { "finder", "bait", "opportunity", "scammer" },
      go = { { "How far below the market", { setting = "baitpct" } } } },
    { id = "cmd", title = "/midas snipe", kind = "cmd", cmd = "/midas snipe",
      body = "Shows or hides the Live Snipe dock at the auction house. "
        .. "/midas snipe on and /midas snipe off switch the whole module. "
        .. "The x of the dock hides it until your next visit; Settings turns it off for good. /midas snipe stop ends a running snipe, "
        .. "/midas snipe dump prints the raw rows of the open item." },
  },

  slash = {
    { verb = "snipe", help = "/midas snipe  -  show or hide the Live Snipe dock (on, off, stop, dump)",
      run = function(rest)
        rest = type(rest) == "string" and rest:lower():match("^%s*(.-)%s*$") or ""
        if rest == "on" or rest == "off" then
          setEnabled(rest == "on")
          say(active and "switched on. The dock comes with the auction house window."
            or "switched off.")
          return
        end
        if not active then
          if rest == "" or rest == "stop" or rest == "dump" or rest:match("^%a+%s+%d+$") then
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
        if rest == "stop" then
          stop("Stopped.")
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
    -- new prices: the open list is searched again (a search, never a purchase)
    SCAN_COMPLETE = function()
      if not active or not (flyout and flyout:IsShown()) or run or not ahOpen then return end
      C_Timer.After(2, function()
        if flyout:IsShown() and not run and ahOpen and finder.phase ~= "verify" then findStart() end
      end)
    end,
  },

  itemMenu = {
    { label = "Live Snipe this item",
      shown = function(item) return active and ahOpen and tonumber(item) ~= nil end,
      run = function(item)
        local id = tonumber(item)
        if not id then return end
        if run and run.id ~= id then stop("Stopped: another item was chosen.") end
        if not run then
          cand = { id = id, key = makeKey(id) }
          stopNote = nil
        end
        showPanel()
      end },
  },
})

if not ok then
  say("not registered (" .. tostring(err) .. (field and (", " .. field) or "") .. ")")
end

-- what the tab (Page.lua) reads and may ask for
S.core = {
  db = db, itemName = itemName, itemIcon = itemIcon, modClick = modClick,
  enabled = function() return active end,
  setEnabled = function(on) setEnabled(on) end,
  ahOpen = function() return ahOpen end,
  running = function() return run end,
  cand = function() return cand end,
  finder = function() return finder end,
  finderLine = finderLine,
  dockShown = function() return panel ~= nil and panel:IsShown() end,
  show = function() if not (panel and panel:IsShown()) then showPanel() end end,
  stop = function(note) stop(note) end,
  findStart = function() findStart() end,
  pick = function(b) pick(b); openAtAH(b.id) end,
}

-- entry points for offline tests
S._test = {
  state = function() return run, cand, stats, stopNote, panel end,
  hooked = function() return hooked end,
  registered = function(name) return ev.IsEventRegistered ~= nil and ev:IsEventRegistered(name) == true end,
  start = start, stop = stop, act = act, tick = tick, limitChanged = limitChanged,
  finder = function() return finder end, findStart = findStart, pick = pick,
  place = function() placePanel() end,
  event = function(name, ...) ev:GetScript("OnEvent")(ev, name, ...) end,
  redrawFinder = function() redrawFinder() end,
  wheel = function() return wheelOn end,
}
