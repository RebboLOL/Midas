-- Midas Shopping Lists
-- Author: Rebo
--
-- Lists of items to buy, each with a price limit of its own (or Midas' Fair),
-- and one fixed list that is a rule: gear of the newest scan that is worth more
-- disenchanted than it costs. The tab shows what is under its limit now; at the
-- modern auction house "Check now" asks for the shown items once, one after
-- another, without getting in the way of the player's own searches. Weapons and
-- armor are never asked for: the auction house answers for them per variant
-- (suffix, item level), so their prices come from the scans.
--
-- Nothing here buys. A click on an item opens it in the auction house window;
-- every purchase is the player's own click there.
local ADDON, S = ...
if not (MidasAPI and MidasAPI.Has and MidasAPI.Has("modules")) then return end

local L = S.Logic
local floor, min = math.floor, math.min

local AH = C_AuctionHouse
-- the item searches of the modern auction house; without them the tab works
-- on scan data alone
local MODERN = type(AH) == "table" and type(AH.SendSearchQuery) == "function"

local ID = "shop"
local TICK = 0.2            -- the live check's pace
local GAP = 0.6             -- at least this long between two of its questions
local WAIT = 5              -- an unanswered question is given up after this
local QUIET = 1.5           -- after a search of the player or of another addon
local GIVE_UP = 30          -- a check that could not ask for this long ends
local PRICE_KEEP = 10       -- seconds a looked-up price is drawn again unchanged
local SETTLE = 0.3          -- settings changes in a row: one computation after this
local ITEM_WAIT = 5         -- the longest wait for item data the client loads
local LOAD_MAX = 300        -- item data asked for in one round at most

-- the version is the toc's (written with Midas' own when the release is built)
local VERSION = "?"
do
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  if get then
    local ok, v = pcall(get, ADDON, "Version")
    if ok and type(v) == "string" and v ~= "" then VERSION = v end
  end
end

local function now() return GetTime() end
local function say(text) print("Midas Shopping Lists: " .. text) end

local function has(feature)
  local ok, v = pcall(MidasAPI.Has, feature)
  return ok and v == true
end

local function api(name, ...)
  local f = MidasAPI[name]
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, ...)
  if ok then return v end
  return nil
end

-- ===== saved data ============================================================
local DEF = {
  profit = 5000,      -- copper
  margin = 20,        -- percent
  q2 = true, q3 = true, q4 = false,
  maxBuy = 0,         -- copper, 0 = any price
}

local repaired          -- the table repaired last (the game swaps it in when it loads)
local function db()
  local d = MidasShopDB
  if type(d) ~= "table" then
    d = L.Fresh()
    MidasShopDB = d
  end
  if repaired ~= d then
    repaired = d
    L.Repair(d)
    if type(d.de) ~= "table" then d.de = {} end
  end
  return d
end

local function opt(key)
  local d = db().de
  local v = d[key]
  if v == nil then v = DEF[key] end
  return v
end

local function setOpt(key, v)
  db().de[key] = v
end

-- ===== the index: which items are on which list ==============================
local index = {}         -- [itemKey] = { list indexes }
local function reindex()
  index = {}
  for i, l in ipairs(db().lists) do
    for _, e in ipairs(l.items) do
      local t = index[e.key]
      if not t then t = {}; index[e.key] = t end
      t[#t + 1] = i
    end
  end
end

-- ===== what the page shows ===================================================
local view = "list"      -- "list" (the active list) or "de"
local ahOpen = false
-- the tab was open in this session: until then a scan computes nothing, so the
-- module costs nothing to whoever does not use it
local seen = false
local checked = {}       -- [itemID] = { low, at (unix), gone } - answers of the live check
local deals              -- the disenchant list of the last computation (nil = not yet)
local dealInfo = { ts = nil, gear = 0, at = nil, missing = 0 }
local rowsCache          -- the rows of the active list, nil = to be made
local rowsAt = 0
local prices = {}        -- [key] = { p = price, t = GetTime() }: looked up a short while ago

-- the open tab is drawn again (the rows stay as they are)
local function redraw()
  if S.Page and S.Page.Changed then S.Page.Changed() end
end

-- the rows are sorted again from the prices at hand
local function changed()
  rowsCache = nil
  redraw()
end

-- one item's price is looked up again, the others stay
local function touch(key)
  prices[tostring(key)] = nil
  changed()
end

-- every price is looked up again (a scan, the auction house opened or closed)
local function pricesDirty()
  prices = {}
  changed()
end

local function deOn() return has("disenchant") end

-- weapon or armor: true, false, or nil when the client cannot tell
local function gearClass(id)
  local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not f then return nil end
  local ok, _, _, _, _, _, classID = pcall(f, id)
  if not ok or classID == nil then return nil end
  return classID == 2 or classID == 4
end

local function isGearKey(key)
  if type(key) == "string" and key:match("^gr?:") then return true end
  local id = tonumber(key)
  return id ~= nil and gearClass(id) == true
end

-- the newest price of an item: the scan, Midas' live price or the live check,
-- whichever is newest
local function priceOf(key)
  local id = tonumber(key)
  if not id then return {} end
  local p = { fair = api("GetFairPrice", id), gear = gearClass(id) == true }
  local cur = api("GetCurrentPrice", id)
  if cur then
    -- lastSeen is the start of the scan day only: on the day of the last scan
    -- its time is that scan's; an older day shows its age in days
    local info = api("GetMarketInfo", id)
    local day = type(info) == "table" and tonumber(info.lastDay)
    local seen = type(info) == "table" and tonumber(info.lastSeen)
    local scanDay, scanTime = tonumber(api("GetLastScanDay")), tonumber(api("GetLastScanTime"))
    p.now = cur
    if day and scanDay and day == scanDay and scanTime then
      p.at = scanTime
    elseif seen then
      p.at, p.dayOnly = seen, true
    else
      p.at = scanTime or 0
    end
  end
  local live = api("GetLivePrice", id)
  if type(live) == "table" and tonumber(live.low) and tonumber(live.time) and (not p.at or live.time >= p.at) then
    p.now, p.at, p.dayOnly = live.low, live.time, nil
  end
  local c = checked[id]
  if c and (not p.at or c.at >= p.at) then
    p.now, p.at, p.gone, p.dayOnly = c.low, c.at, c.gone, nil
  end
  return p
end

-- a looked-up price is used again for PRICE_KEEP seconds: drawing does not ask
-- Midas for every entry each time
local function cachedPrice(key)
  local t = now()
  local c = prices[key]
  if not c or t - c.t > PRICE_KEEP then
    c = { p = priceOf(key), t = t }
    prices[key] = c
  end
  return c.p
end

local function listRows()
  if rowsCache and now() - rowsAt > PRICE_KEEP then rowsCache = nil end
  if not rowsCache then
    rowsAt = now()
    rowsCache = L.Rows(L.Active(db()), cachedPrice)
    for _, r in ipairs(rowsCache) do
      local p = prices[r.key] and prices[r.key].p or {}
      r.gone, r.gear, r.dayOnly = p.gone, p.gear, p.dayOnly
    end
  end
  return rowsCache
end

-- ===== the disenchant deals ==================================================
local function isGear(id)
  local g = gearClass(id)
  if g == nil then return true end          -- the getter answers nil for the rest
  return g
end

-- the client knows the item (name, quality); without it the getter answers nil
local function itemCached(id)
  if C_Item and C_Item.IsItemDataCachedByID then
    local ok, v = pcall(C_Item.IsItemDataCachedByID, id)
    if ok and v ~= nil then return v and true or false end
  end
  if GetItemInfo then return GetItemInfo(id) ~= nil end
  return true
end

local function dealOpts()
  return {
    minProfit = tonumber(opt("profit")) or DEF.profit,
    minMargin = (tonumber(opt("margin")) or DEF.margin) / 100,
    quality = { [2] = opt("q2") == true, [3] = opt("q3") == true, [4] = opt("q4") == true },
    maxBuy = tonumber(opt("maxBuy")) or 0,
  }
end

-- items the client is loading for the deals: one computation once they are here
local waiting, waitN, waitToken = {}, 0, 0
local computeDeals, scanDeals
local ev                 -- the frame of the game's events (below)

local function waitDone(token)
  if token ~= waitToken or waitN < 0 then return end
  waitN = -1
  waiting = {}
  -- item data is only listened to while the deals wait for it
  if ev then ev:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
  scanDeals(true)
  changed()
  local ui = MidasAPI.UI
  if ui and ui.RequestRefresh then pcall(ui.RequestRefresh) end
end

local function waitFor(ids)
  waiting, waitN = {}, 0
  waitToken = waitToken + 1
  local token = waitToken
  if ev then ev:RegisterEvent("GET_ITEM_INFO_RECEIVED") end
  local req = C_Item and C_Item.RequestLoadItemDataByID
  for i, id in ipairs(ids) do
    if i > LOAD_MAX then break end      -- the rest waits for the next computation
    waiting[id] = true
    waitN = waitN + 1
    if req then pcall(req, id) end
  end
  if C_Timer and C_Timer.After then C_Timer.After(ITEM_WAIT, function() waitDone(token) end) end
end

local function itemArrived(id)
  id = tonumber(id)
  if not (id and waiting[id]) then return end
  waiting[id] = nil
  waitN = waitN - 1
  if waitN == 0 then
    local token = waitToken
    -- the rest of a burst comes in the same moment: one computation after it
    if C_Timer and C_Timer.After then C_Timer.After(0.5, function() waitDone(token) end) end
  end
end

-- The heavy part: every item of the newest scan once. Runs after a full scan,
-- on the player's click, after a change of the conditions and the first time
-- the list is opened - never while drawing. retry: the second round after the
-- client loaded missing items (it asks for none again).
-- After a scan the same work is spread over frames (scanDeals): tick hands a
-- frame back, and the book is read item by item instead of as a whole.
local dealJob
local function bookPrices(price, tick)
  local ts
  if tick then
    for _, key in ipairs(api("GetItemKeys", true) or {}) do
      local id = tonumber(key)
      if id and isGear(id) then
        local d = api("GetDepth", id)
        local lv = type(d) == "table" and type(d.levels) == "table" and d.levels[1]
        if lv and tonumber(lv.price) then price[id], ts = lv.price, d.ts end
      end
      tick()
    end
    return ts
  end
  local snap = api("GetDepthSnapshot")
  if type(snap) == "table" and type(snap.items) == "table" then
    for id, it in pairs(snap.items) do
      local lv = type(it) == "table" and type(it.levels) == "table" and it.levels[1]
      if type(id) == "number" and lv and tonumber(lv.price) then price[id] = lv.price end
    end
    ts = snap.ts
  end
  return ts
end

computeDeals = function(retry, tick)
  if not tick then dealJob = nil end      -- this one is newer than a job still open
  if not deOn() then deals = nil; return end
  local price = {}
  local ts = bookPrices(price, tick)
  -- the rows of a price scan after it are newer
  local rows = api("GetLastScanRows")
  if type(rows) == "table" and type(rows.items) == "table" and (not ts or (rows.ts or 0) >= ts) then
    for id, r in pairs(rows.items) do
      if type(id) == "number" and type(r) == "table" and tonumber(r.low) then price[id] = r.low end
    end
    ts = rows.ts or ts
  end
  local cands, gear, missing = {}, 0, {}
  for id, p in pairs(price) do
    if tick then tick() end
    if isGear(id) then
      local de = api("GetDisenchantValue", id)
      if type(de) == "table" then
        gear = gear + 1
        if de.complete then cands[#cands + 1] = { id = id, price = p, de = de } end
      elseif not itemCached(id) then
        missing[#missing + 1] = id
      end
    end
  end
  deals = L.Deals(cands, dealOpts())
  -- noData: the second round, and items still without data
  dealInfo = { ts = ts, gear = gear, at = time(), missing = #missing, noData = retry and #missing > 0 }
  if #missing > 0 and not retry then
    table.sort(missing)
    waitFor(missing)
  end
end

-- behind a full scan and once missing items are loaded: DEAL_MS per frame, the list shows the old deals until then
local DEAL_MS, DEAL_BLIND = 4, 200        -- DEAL_BLIND: items per frame without a clock
local worker = CreateFrame("Frame")
worker:Hide()
local function dealStep()
  local job = dealJob
  if not job then worker:Hide(); return end
  job.t0, job.n = debugprofilestop and debugprofilestop(), 0
  local ok, err = coroutine.resume(job.co)
  if ok and coroutine.status(job.co) ~= "dead" then return end
  if dealJob == job then dealJob = nil end
  worker:Hide()
  if not ok then geterrorhandler()(err); return end
  changed()
  local ui = MidasAPI.UI
  if ui and ui.RequestRefresh then pcall(ui.RequestRefresh) end
end
worker:SetScript("OnUpdate", dealStep)
scanDeals = function(retry)
  if type(MidasAPI.GetDepth) ~= "function" then computeDeals(retry); return end
  if not retry then                         -- a wait of the deals before is over
    waiting, waitN, waitToken = {}, -1, waitToken + 1
    if ev then ev:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
  end
  local job = { n = 0 }
  job.co = coroutine.create(function()
    computeDeals(retry, function()
      job.n = job.n + 1
      if job.t0 then
        if job.n % 10 ~= 0 or debugprofilestop() - job.t0 < DEAL_MS then return end
      elseif job.n < DEAL_BLIND then return end
      coroutine.yield()
    end)
  end)
  dealJob = job
  worker:Show()
end

-- the conditions changed: one computation once the player stops clicking
local settleToken = 0
local function recomputeSoon()
  settleToken = settleToken + 1
  local token = settleToken
  local function run()
    if token ~= settleToken then return end
    if deals ~= nil or view == "de" then computeDeals() end
    changed()
  end
  if C_Timer and C_Timer.After then C_Timer.After(SETTLE, run) else run() end
end

-- ===== the auction house =====================================================
local function makeKey(id)
  if AH and AH.MakeItemKey then
    local ok, k = pcall(AH.MakeItemKey, id)
    if ok and type(k) == "table" then return k end
  end
  return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
end

local function priceSort()
  local E = Enum and Enum.AuctionHouseSortOrder
  return { { sortOrder = (E and E.Price) or 0, reverseSort = false } }
end

-- Midas keeps its offer book and chart on the player's item while the answer to
-- this search comes in
local function announce(id)
  if has("search.background") then pcall(MidasAPI.BackgroundSearch, id) end
end

local function throttleReady()
  if not (AH and AH.IsThrottledMessageSystemReady) then return true end
  local ok, v = pcall(AH.IsThrottledMessageSystemReady)
  return not ok or v ~= false
end

local function midasScans()
  local st = api("GetScanState")
  return type(st) == "table" and st.active == true
end

local function maxStack(id)
  if C_Item and C_Item.GetItemMaxStackSizeByID then
    local ok, n = pcall(C_Item.GetItemMaxStackSizeByID, id)
    if ok and tonumber(n) then return n end
  end
  if GetItemInfo then
    local n = select(8, GetItemInfo(id))
    if tonumber(n) then return n end
  end
  return 1
end

-- what the item is worth to Midas: tells a stack total from a unit price
local function refOf(id)
  local v = api("GetFairPrice", id)
  if not (tonumber(v) and v > 0) then v = api("GetCurrentPrice", id) end
  return tonumber(v)
end

local function readCommodity(id)
  local rows = {}
  local okN, n = pcall(AH.GetNumCommoditySearchResults, id)
  if not okN or type(n) ~= "number" then return rows end
  for i = 1, min(n, 50) do
    local ok, r = pcall(AH.GetCommoditySearchResultInfo, id, i)
    if ok and type(r) == "table" and type(r.unitPrice) == "number" then
      if type(r.itemID) == "number" and r.itemID ~= id then return {} end
      local qty = tonumber(r.quantity) or 0
      rows[#rows + 1] = { price = r.unitPrice, qty = qty,
                          own = tonumber(r.numOwnerItems) or (r.containsOwnerItem and qty) or 0 }
    end
  end
  return rows
end

local function readItems(key)
  local rows = {}
  local okN, n = pcall(AH.GetNumItemSearchResults, key)
  if not okN or type(n) ~= "number" then return rows end
  for i = 1, min(n, 50) do
    local ok, r = pcall(AH.GetItemSearchResultInfo, key, i)
    if ok and type(r) == "table" and type(r.buyoutAmount) == "number" and r.buyoutAmount > 0 then
      local lid = type(r.itemLink) == "string" and tonumber(r.itemLink:match("item:(%d+)"))
      if not lid or lid == key.itemID then
        rows[#rows + 1] = { amount = r.buyoutAmount, qty = tonumber(r.quantity) or 1,
                            own = r.containsOwnerItem and true or false }
      end
    end
  end
  return rows
end

-- ===== the live check ========================================================
-- One pass per click: the items of the shown list, one question at a time. The
-- player's searches, other addons' searches and Midas' scans go first; the
-- pass ends with the last item or when the auction house closes.
local quietUntil = 0
local own = false
local pass               -- { ids, idx, cur, sentAt, got, missed, gear, running, note, at, wait, progress }

local function passStop(note)
  if not pass then return end
  if pass.ticker then pass.ticker:Cancel(); pass.ticker = nil end
  pass.running, pass.cur = false, nil
  pass.note, pass.at, pass.wait = note, time(), nil
  redraw()
end

local function passTick()
  local p = pass
  if not (p and p.running) then return end
  if not ahOpen then passStop("stopped - the auction house closed"); return end
  local t = now()
  if p.cur then
    if t - p.sentAt <= WAIT then return end
    p.cur = nil
    p.missed = p.missed + 1
  end
  if p.idx >= #p.ids then
    local line = p.missed > 0 and string.format("checked %d, %d without answer", p.got, p.missed)
      or string.format("checked %d", p.got)
    if p.gear > 0 then line = line .. string.format(" (%d weapons/armor: scan prices)", p.gear) end
    passStop(line)
    return
  end
  -- others go first; a check that cannot ask for long gives up
  local wait
  if t < quietUntil then wait = "waiting for other searches"
  elseif not throttleReady() then wait = "waiting for the auction house"
  elseif midasScans() then wait = "waiting for Midas' scan" end
  if wait then
    if t - p.progress > GIVE_UP then
      passStop(string.format("gave up - the auction house was busy for %d s", GIVE_UP))
    elseif p.wait ~= wait then
      p.wait = wait
      redraw()
    end
    return
  end
  if t - p.sentAt < GAP then return end
  p.wait = nil
  p.idx = p.idx + 1
  p.cur, p.sentAt, p.progress = p.ids[p.idx], t, t
  own = true
  announce(p.cur)
  pcall(AH.SendSearchQuery, makeKey(p.cur), priceSort(), false)
  own = false
  redraw()
end

local function passAnswer(id, low)
  local p = pass
  if not (p and p.running and p.cur == id) then return end
  p.cur = nil
  p.got = p.got + 1
  p.progress = now()
  checked[id] = { low = low, at = time(), gone = low == nil }
  touch(id)
end

-- the items of the active list a check asks for: never weapons or armor
local function liveKeys()
  local keys, gear = {}, 0
  for _, e in ipairs(L.Active(db()).items) do
    if isGearKey(e.key) then gear = gear + 1 else keys[#keys + 1] = e.key end
  end
  return L.Queue(keys), gear
end

local armCheck           -- hooks and answers of the auction house, set below

-- true | false, why
local function passStart()
  if view == "de" then return false, "Disenchant deals use the prices of your last scan - scan again for fresh ones" end
  if not MODERN then return false, "this auction house cannot be asked item by item - prices are from your scans" end
  if not ahOpen then return false, "open the auction house first" end
  if pass and pass.running then return false, "a check runs already" end
  local ids, gear = liveKeys()
  if #ids == 0 then
    return false, gear > 0 and "weapons and armor are not checked live - their prices come from your scans"
      or "nothing to check"
  end
  armCheck()
  pass = { ids = ids, idx = 0, got = 0, missed = 0, gear = gear, running = true, sentAt = 0, progress = now() }
  pass.ticker = C_Timer.NewTicker(TICK, passTick)
  passTick()
  redraw()
  return true
end

-- searches of the player or of another addon: the check waits a moment
local function onForeign()
  if pass and pass.running then quietUntil = now() + QUIET end
end

local hooked = false
local function hookAH()
  if hooked or not (MODERN and hooksecurefunc) then return end
  hooked = true
  for _, fn in ipairs({ "SendSearchQuery", "SendSellSearchQuery", "SendBrowseQuery",
                        "SearchForItemKeys", "SearchForFavorites" }) do
    if type(AH[fn]) == "function" then
      hooksecurefunc(AH, fn, function() if not own then onForeign() end end)
    end
  end
end

-- The first Check now: from here on the module hears the auction house's
-- answers and the other searches. Before, it hears nothing of them.
local armed = false
armCheck = function()
  if armed then return end
  armed = true
  hookAH()
  if ev and MODERN then
    ev:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
    ev:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
  end
end

-- ===== items =================================================================
local function itemName(id)
  local nm
  if C_Item and C_Item.GetItemNameByID then nm = C_Item.GetItemNameByID(id) end
  if (not nm or nm == "") and GetItemInfo then nm = GetItemInfo(id) end
  if (not nm or nm == "") and MidasAPI.UI and MidasAPI.UI.ItemName then
    local ok, v = pcall(MidasAPI.UI.ItemName, tostring(id))
    if ok then nm = v end
  end
  return (type(nm) == "string" and nm ~= "") and nm or ("Item #" .. tostring(id))
end

local function itemIcon(id)
  if C_Item and C_Item.GetItemIconByID then
    local ok, v = pcall(C_Item.GetItemIconByID, id)
    if ok and v then return v end
  end
  if GetItemIcon then return GetItemIcon(id) end
  return nil
end

local function itemQuality(id)
  if not GetItemInfo then return nil end
  local q = select(3, GetItemInfo(id))
  return tonumber(q)
end

local function itemLink(id)
  local link = GetItemInfo and select(2, GetItemInfo(id))
  return link or ("item:" .. id)
end

-- Shift, Ctrl or Alt held: the game's own item click (link to chat, dressing room)
local function modClick(item)
  local id = tonumber(item)
  if not id then return false end
  local shift = IsShiftKeyDown and IsShiftKeyDown()
  local ctrl = IsControlKeyDown and IsControlKeyDown()
  local alt = IsAltKeyDown and IsAltKeyDown()
  if not (shift or ctrl or alt) then return false end
  if HandleModifiedItemClick then pcall(HandleModifiedItemClick, itemLink(id)) end
  return true
end

-- the item in the auction house window, as if the player had picked it there
local function openAtAH(item)
  local id = tonumber(item)
  local ahf = AuctionHouseFrame
  if not (id and ahOpen and MODERN and type(ahf) == "table") then return false end
  local bar = ahf.SearchBar
  if type(bar) == "table" and bar.SetSearchText then pcall(bar.SetSearchText, bar, itemName(id)) end
  if type(ahf.SelectBrowseResult) == "function" then
    own = true
    local ok = pcall(ahf.SelectBrowseResult, ahf, { itemKey = makeKey(id) })
    own = false
    if ok then return true end
  end
  if type(bar) == "table" and bar.StartSearch then
    own = true
    local ok = pcall(bar.StartSearch, bar)
    own = false
    return ok and true or false
  end
  return false
end

-- ===== changes of the player =================================================
-- Items by name: the names Midas knows from its scans, in the client's
-- language. Made on the player's step only, and again after a scan.
local names
local function realName(id)
  local nm = itemName(id)
  if nm == "Item #" .. tostring(id) or nm:match("^#") then return nil end
  return nm
end
local function nameIndex()
  if names then return names end
  names = {}
  local ui = MidasAPI.UI
  for _, key in ipairs(api("GetItemKeys") or {}) do
    local id = tonumber(key) or tonumber(tostring(key):match("^gr?:(%d+)"))
    local nm
    if id and ui and ui.ItemName then
      local ok, v = pcall(ui.ItemName, tostring(id))
      nm = ok and v or nil
    end
    if type(nm) == "string" and nm ~= "" and not nm:match("^#") and not nm:match("^Item #") then
      nm = nm:lower()
      if not names[nm] or id < names[nm] then names[nm] = id end
    end
  end
  return names
end

-- -> id | nil, the names that also match, how many
local function byName(text)
  -- the client answers for the items it has loaded
  local link = GetItemInfo and select(2, GetItemInfo(text))
  local id = type(link) == "string" and L.ItemID(link)
  if id then return id, {} end
  return L.FindName(nameIndex(), text)
end

local function addItem(item, list)
  local d = db()
  list = list or L.Active(d)
  if type(item) == "string" and not L.ItemID(item) then
    local id, hits, n = byName(item)
    if not id then return false, "name", list, nil, hits, n end
    item = id
  end
  local ok, why = L.AddItem(list, item)
  if ok then reindex(); changed() end
  return ok, why, list, L.ItemID(item)
end

local function removeItem(item, list)
  list = list or L.Active(db())
  local ok = L.RemoveItem(list, item)
  if ok then reindex(); changed() end
  return ok
end

local function setLimit(key, copper)
  local e = L.Entry(L.Active(db()), key)
  if not e then return end
  e.limit = (tonumber(copper) or 0) > 0 and floor(copper) or nil
  changed()
end

local function setQty(key, n)
  local e = L.Entry(L.Active(db()), key)
  if not e then return end
  n = tonumber(n)
  e.qty = (n and n > 0) and min(9999, floor(n)) or nil
  changed()
end

local function selectList(i)
  local d = db()
  if i == "de" then
    if not deOn() then return end
    -- the deals have no live check: a running one ends here
    if pass and pass.running then passStop("stopped") end
    view = "de"
    if deals == nil then computeDeals() end
  elseif d.lists[i] then
    d.active, view = i, "list"
  end
  changed()
end

local function newList()
  local l, why = L.NewList(db())
  if l then view = "list"; reindex(); changed() end
  return l, why
end

local function renameList(i, name)
  local ok = L.Rename(db(), i, name)
  if ok then changed() end
  return ok
end

local function deleteList(i)
  local ok = L.DeleteList(db(), i)
  if ok then reindex(); changed() end
  return ok
end

-- what an import did, in one sentence; the items not found by name in the chat
local function importText(text)
  local parsed = L.ParseImport(text)
  if #parsed == 0 then return "nothing to import - paste a list first.", false end
  -- a paste may name many items the client has not loaded: the index alone
  local ix = nameIndex()
  local res = L.Import(db(), parsed, function(t)
    local id = ix[t:lower()]
    if id then return id end
    local link = GetItemInfo and select(2, GetItemInfo(t))
    return type(link) == "string" and L.ItemID(link) or nil
  end)
  if res.added > 0 or res.lists > 0 then view = "list" end
  reindex(); changed()
  local line = res.added .. (res.added == 1 and " item added" or " items added")
  if res.have > 0 then line = line .. ", " .. res.have .. " already there" end
  if res.full > 0 then line = line .. ", " .. res.full .. " without room" end
  if #res.missing > 0 then
    line = line .. ", " .. #res.missing .. " not found"
    local some = {}
    for i = 1, min(20, #res.missing) do some[i] = res.missing[i] end
    say("not found by name: " .. table.concat(some, ", ")
      .. (#res.missing > 20 and (" and " .. (#res.missing - 20) .. " more") or "")
      .. ". Midas knows the names of items it has seen in a scan, in the language of your game.")
  end
  return line .. ".", #res.missing == 0 and res.full == 0
end

-- every item of the list you look at onto Midas' watchlist, in a group with
-- the name of the list; says in one sentence what happened
local function toWatchlist()
  local list = L.Active(db())
  local keys = {}
  for _, it in ipairs(list.items) do keys[#keys + 1] = it.key end
  if #keys == 0 then return "this list is empty - add an item first." end
  local ok, added, known, group = pcall(MidasAPI.AddToWatchlist, keys, list.name)
  if not (ok and added) then return "the watchlist did not take the list." end
  local line = added .. (added == 1 and " item" or " items") .. " added to your watchlist"
  if group then line = line .. ", group " .. group end
  if known > 0 then line = line .. " (" .. known .. " already there)" end
  if not group then line = line .. ". No room for another group" end
  return line .. "."
end

local function exportText()
  return L.Export(L.Active(db()), realName)
end

local function addLine(ok, why, item, list, id, hits, n)
  if why == "name" then
    if hits and #hits > 0 then
      return n .. " items match: " .. table.concat(hits, ", ") .. (n > #hits and ", ..." or "") .. " - type more of the name."
    end
    return "no item of that name in your scans - try its ID or shift-click it."
  end
  item = id or item
  local nm = L.ItemID(item) and itemName(L.ItemID(item)) or tostring(item)
  if ok then return nm .. " is on " .. list.name .. " now." end
  if why == "have" then return nm .. " is on " .. list.name .. " already." end
  if why == "full" then return list.name .. " is full (" .. L.MAX_ITEMS .. " items)." end
  return "that is not an item - type a name or an item ID, or shift-click an item."
end

-- ===== events of the game ====================================================
-- Only whether the auction house is open is followed from the start; item data
-- while the deals wait for it (waitFor), the search answers after the first
-- Check now (armCheck).
ev = CreateFrame("Frame")
ev:RegisterEvent("AUCTION_HOUSE_SHOW")
ev:RegisterEvent("AUCTION_HOUSE_CLOSED")
ev:SetScript("OnEvent", function(_, event, a1)
  if event == "GET_ITEM_INFO_RECEIVED" then
    if waitN > 0 then itemArrived(a1) end
  elseif event == "AUCTION_HOUSE_SHOW" then
    ahOpen = true
    if seen then pricesDirty() end
  elseif event == "AUCTION_HOUSE_CLOSED" then
    ahOpen = false
    if pass and pass.running then passStop("stopped - the auction house closed") end
    if seen then pricesDirty() end
  elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
    if pass and pass.running and pass.cur == a1 then
      passAnswer(a1, L.CheapestCommodity(readCommodity(a1)))
    end
  elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
    local id = type(a1) == "table" and a1.itemID
    if id and pass and pass.running and pass.cur == id then
      -- only a complete list is an answer (a long one comes in parts)
      if AH.HasFullItemSearchResults then
        local okF, full = pcall(AH.HasFullItemSearchResults, a1)
        if okF and full == false then return end
      end
      passAnswer(id, L.CheapestItem(readItems(a1), maxStack(id), refOf(id)))
    end
  end
end)

-- ===== the module ============================================================
local function openTab()
  local ui = MidasAPI.UI
  if not (ui and ui.OpenTab) then
    say("the Midas window is not loaded (Midas_UI).")
    return
  end
  ui.OpenTab(ID)
end

local Q_NAMES = { [2] = "Uncommon", [3] = "Rare", [4] = "Epic" }

local function condText()
  local o = dealOpts()
  local q = {}
  for i = 2, 4 do if o.quality[i] then q[#q + 1] = Q_NAMES[i] end end
  local parts = {
    "profit " .. (o.minProfit > 0 and L.Money(o.minProfit) or "any"),
    "margin " .. floor(o.minMargin * 100 + 0.5) .. "%",
    #q > 0 and table.concat(q, ", ") or "no quality picked",
  }
  if o.maxBuy > 0 then parts[#parts + 1] = "up to " .. L.Money(o.maxBuy) end
  return table.concat(parts, "  \194\183  ")
end

local PROFITS = { { key = 0, label = "Any" }, { key = 1000, label = "10s" }, { key = 5000, label = "50s" },
                  { key = 10000, label = "1g" }, { key = 50000, label = "5g" }, { key = 100000, label = "10g" },
                  { key = 500000, label = "50g" } }
local MARGINS = { { key = 0, label = "Any" }, { key = 10, label = "10%" }, { key = 20, label = "20%" },
                  { key = 50, label = "50%" }, { key = 100, label = "100%" } }
local BUYS = { { key = 0, label = "Any" }, { key = 10000, label = "1g" }, { key = 50000, label = "5g" },
               { key = 100000, label = "10g" }, { key = 500000, label = "50g" }, { key = 1000000, label = "100g" },
               { key = 5000000, label = "500g" } }

local function seg(id, title, desc, list, key, tags)
  return { id = id, kind = "seg", title = title, desc = desc, sec = "Disenchant deals", opts = list,
           def = DEF[key], tags = tags,
           get = function()
             local v = opt(key)
             for _, o in ipairs(list) do if o.key == v then return v end end
             return DEF[key]
           end,
           set = function(v) setOpt(key, v); recomputeSoon() end }
end

local function qswitch(id, title, key)
  return { id = id, kind = "switch", title = title, sec = "Disenchant deals", def = DEF[key],
           desc = "Gear of this quality counts for Disenchant deals.",
           tags = { "quality", "disenchant", "greens" },
           get = function() return opt(key) == true end,
           set = function(v) setOpt(key, v and true or false); recomputeSoon() end }
end

local desc = {
  id = ID,
  name = "Shopping Lists",
  version = VERSION,
  author = "Rebo",
  api = 3,

  tab = {
    label = "Shopping",
    Build = function(panel, ui) S.Page.Build(panel, ui) end,
    Refresh = function() S.Page.Refresh() end,
    OnShow = function() seen = true; S.Page.OnShow() end,
    OnHide = function() S.Page.OnHide() end,
    Hint = function()
      return "Click: open at the AH (else chart)  \194\183  Right-click: menu  \194\183  Never buys for you"
    end,
  },

  -- the tile on the Start page (Midas from 1.4.0 on)
  tile = has("tiles") and {
    title = "SHOPPING LISTS", sizes = { 1, 2, 3 }, high = true, size = 1,
    Build = function(frame, ui) S.Page.TileBuild(frame, ui) end,
    Refresh = function(frame, w, h) S.Page.TileRefresh(frame, w, h) end,
  } or nil,

  settings = {
    group = { name = "Shopping Lists",
              blurb = "Lists of items to buy below a limit of yours, and Disenchant deals: gear of the last scan that is worth more disenchanted than it costs." },
    options = {
      seg("de_profit", "Minimum profit", "A deal earns at least this much: the materials at today's prices after the 5% auction house cut, minus the price of the item.",
        PROFITS, "profit", { "disenchant", "profit", "deals" }),
      seg("de_margin", "Minimum margin", "The profit as a share of the price you pay.", MARGINS, "margin",
        { "disenchant", "margin", "percent" }),
      qswitch("de_q2", "Uncommon (green)", "q2"),
      qswitch("de_q3", "Rare (blue)", "q3"),
      qswitch("de_q4", "Epic (purple)", "q4"),
      seg("de_maxbuy", "Most to pay", "Gear above this price is left out.", BUYS, "maxBuy",
        { "disenchant", "price", "budget" }),
    },
  },

  help = {
    { id = "about", title = "Shopping Lists",
      tags = { "shopping list", "buy", "limit", "disenchant" },
      body = "Lists of items you want to buy, each with a price limit - your own, or Midas' Fair price when you leave it empty. "
        .. "The tab shows the cheapest price Midas knows for each item, how far it is from your limit and how old that price is; "
        .. "items at or below their limit stand at the top in green.\n\n"
        .. "Add an item from its item menu (right-click any item in Midas: Add to shopping list), by its name, its ID or a shift-clicked link "
        .. "in the field of the tab, or with /midas shop-add. Up to 20 lists of 200 items each. "
        .. "Names are those of items Midas has seen in a scan, in the language of your game; a part of the name is enough when only one item fits.\n\n"
        .. "Import / Export opens a text field with the shown list in the format of Auctionator: copy it with Ctrl+C, or paste lists over it and press Import. "
        .. "Imported items join a list of the same name, price limits and quantities come along, and nothing on your lists is removed.\n\n"
        .. "Watch all puts every item of the shown list on your watchlist, in a group named after the list.\n\n"
        .. "The module never buys anything. A click on an item opens it in the auction house window; buying it is your own click there.",
      go = { { "Open the tab", { tab = ID } } } },
    { id = "deals", title = "Disenchant deals",
      tags = { "disenchant", "greens", "enchanting", "dust", "deals" },
      body = "A list that fills itself after every scan: weapons and armor whose cheapest price is below what disenchanting them is worth. "
        .. "The worth is the expected value of the materials at today's prices, after the 5% cut when you sell them; "
        .. "only items whose materials all have a price count. The odds are the known table of the game, so a single item can give less. "
        .. "The prices are those of your last full scan, with its age on the page - scan again for fresh ones; "
        .. "a click on an item opens its offers in the auction house window. "
        .. "Settings set the minimum profit and margin, the qualities and the most to pay.",
      go = { { "Conditions", { setting = "de_profit" } } } },
    { id = "check", title = "Check now",
      tags = { "live", "check", "search", "auction house" },
      body = "At the modern auction house, Check now asks for the items of the shown list once, one after another, "
        .. "and shows the price of right now - or that the offer is gone. Your own searches, other addons' searches and Midas' scans go first; "
        .. "a check that cannot ask for 30 seconds gives up. It ends with the last item or when you close the auction house. "
        .. "Weapons and armor are not checked: the auction house answers for them per variant, so their prices come from your scans. "
        .. "On the classic auction house all prices come from your scans.",
      go = { { "Open the tab", { tab = ID } } } },
    { id = "cmd", title = "/midas shop", kind = "cmd", cmd = "/midas shop",
      body = "Opens the Shopping tab. /midas shop-add followed by an item ID or a shift-clicked item puts the item on the active list." },
  },

  slash = {
    { verb = "shop", help = "/midas shop  -  open the Shopping Lists tab",
      run = function(rest)
        rest = type(rest) == "string" and rest:match("^%s*(.-)%s*$") or ""
        if rest ~= "" then return false end
        openTab()
      end },
    { verb = "shop-add", help = "/midas shop-add <name, item id or link>  -  put an item on the active shopping list",
      run = function(rest)
        local item = type(rest) == "string" and rest:match("^%s*(.-)%s*$") or ""
        if item == "" then say("type /midas shop-add and an item's name or ID, or shift-click an item after it."); return end
        local ok, why, list, id, hits, n = addItem(item)
        say(addLine(ok, why, item, list, id, hits, n))
      end },
  },

  events = {
    SCAN_COMPLETE = function(payload)
      names = nil               -- a scan may bring new items
      -- a price scan leaves the offer book as it was: the deals stay
      local full = not (type(payload) == "table" and payload.depth == false)
      if full then
        -- answers of the live check older than this scan are history now
        for k in pairs(checked) do checked[k] = nil end
        -- nothing to compute for whoever has not opened the tab in this session
        if seen and deOn() then scanDeals() end
      end
      pricesDirty()
      local ui = MidasAPI.UI
      if ui and ui.RequestRefresh then pcall(ui.RequestRefresh) end
    end,
  },

  itemMenu = {
    { label = "Add to shopping list",
      shown = function(item) return tonumber(item) ~= nil and not L.Entry(L.Active(db()), item) end,
      run = function(item)
        local ok, why, list, id, hits, n = addItem(item)
        say(addLine(ok, why, item, list, id, hits, n))
      end },
    { label = "Remove from shopping list",
      shown = function(item) return tonumber(item) ~= nil and L.Entry(L.Active(db()), item) ~= nil end,
      run = function(item)
        if removeItem(item) then say(itemName(tonumber(item)) .. " is off " .. L.Active(db()).name .. " now.") end
      end },
  },

  itemPages = {
    { label = "Shopping", short = "Shop", color = "green",
      tip = "On a shopping list - the limit you set there, or Fair.",
      shown = function(item) return index[item] ~= nil end,
      extra = function(item)
        local t = index[item]
        local l = t and db().lists[t[1]]
        local e = l and L.Entry(l, item)
        if not e then return nil end
        return e.limit and L.Money(e.limit) or "Fair"
      end,
      run = function(item)
        local t = index[item]
        if t then
          local d = db()
          local here = false
          for _, i in ipairs(t) do if i == d.active then here = true end end
          if not here then d.active = t[1] end
          view = "list"
        end
        changed()
        openTab()
      end },
  },
}

-- the lists are read from the saved data the first time anything asks
local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, _, name)
  if name ~= ADDON then return end
  self:UnregisterEvent("ADDON_LOADED")
  db()
  reindex()
end)

local ok, err, field = MidasAPI.RegisterModule(desc)
if not ok then say("could not join Midas (" .. tostring(err) .. ", " .. tostring(field) .. ").") end

-- ===== for the page ==========================================================
S.core = {
  db = db,
  view = function() return view end,
  selectList = selectList,
  newList = newList,
  renameList = renameList,
  deleteList = deleteList,
  addItem = addItem,
  removeItem = removeItem,
  addLine = addLine,
  import = importText,
  export = exportText,
  toWatchlist = toWatchlist,
  canWatch = function() return has("watchlist.add") end,
  setLimit = setLimit,
  setQty = setQty,
  rows = listRows,
  deals = function() return deals end,
  dealInfo = function() return dealInfo end,
  computeDeals = function() computeDeals(); changed() end,
  -- a drawing put off for a moment; true when it will come
  later = function(sec, fn)
    if not (C_Timer and C_Timer.After) then return nil end
    C_Timer.After(sec, fn)
    return true
  end,
  -- the Start tile asks for the deals: worked out once and not while it draws;
  -- from then on every full scan renews them, as after a look at the tab
  dealsSoon = function()
    if seen or not (C_Timer and C_Timer.After) then return end
    seen = true
    C_Timer.After(0.5, function() if deals == nil and deOn() then computeDeals(); changed() end end)
  end,
  condText = condText,
  deOn = deOn,
  modern = function() return MODERN end,
  ahOpen = function() return ahOpen end,
  pass = function() return pass end,
  check = passStart,
  stopCheck = function() passStop("stopped") end,
  openAtAH = openAtAH,
  modClick = modClick,
  itemName = itemName,
  itemIcon = itemIcon,
  itemQuality = itemQuality,
  say = say,
}

-- the parts of the module the tests reach
S._test = {
  pass = function() return pass end,
  checked = checked,
  index = function() return index end,
  setView = function(v) view = v end,
  quiet = function() return quietUntil end,
  reset = function() checked = {}; S._test.checked = checked; deals = nil; pass = nil; rowsCache = nil; prices = {} end,
  seen = function() return seen end,
  armed = function() return armed end,
  prices = function() pricesDirty() end,
  touch = function(key) touch(key) end,
  isGearKey = isGearKey,
  desc = desc,
}
