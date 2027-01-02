-- Midas – Logic: names/category, metrics, Top Picks, ranking
local ADDON, M = ...

-- ===== Names & category (via GetItemInfo, cached) ===========================
local nameCache, catCache, tradeCache = {}, {}, {}

local function BaseID(key)
  key = tostring(key)
  if key:match("^%d+$") then return tonumber(key) end
  local id = key:match("^gr:(%d+)") or key:match("^g:(%d+)")
  if id then return tonumber(id) end
  return nil
end
M.BaseID = BaseID

-- the gear keys named for an item id (one "gr:14131:<suffix>" per variant):
-- the name cache is keyed by key, the item info event names an id
local nameKeys = {}
-- item id -> when its data was last asked from the server. One search walks
-- every variant of an item; without it each of them asked again.
local asked = {}
local ASK_AGAIN = 10

function M.NameCacheDrop(itemID)
  local id = tonumber(itemID)
  if id then
    nameCache[tostring(id)] = nil
    local ks = nameKeys[id]
    if ks then
      for i = 1, #ks do nameCache[ks[i]] = nil end
      nameKeys[id] = nil
    end
  end
  catCache[itemID] = nil; tradeCache[itemID] = nil
end

-- Search boxes: a query of several words matches when every word is in the
-- text, in any order ("goblin fuel" finds Goblin Rocket Fuel). One word is the
-- plain substring search it always was. Both arguments in lower case.
local tmQ, tmWords
function M.TextMatch(text, q)
  if not q or q == "" then return true end
  if type(text) ~= "string" then return false end
  if text:find(q, 1, true) then return true end
  if q ~= tmQ then
    tmQ, tmWords = q, {}
    for w in q:gmatch("%S+") do tmWords[#tmWords + 1] = w end
  end
  if #tmWords == 0 then return false end
  for i = 1, #tmWords do
    if not text:find(tmWords[i], 1, true) then return false end
  end
  return true
end

function M.ItemName(key)
  key = tostring(key)
  if nameCache[key] then return nameCache[key] end
  if key:match("^p:") then return "Pet " .. key end
  local id = BaseID(key)
  if not id then return "#" .. key end
  local name = M.GetItemInfo(id)
  -- client cache miss: fall back to the name remembered from our own scans.
  -- "" guards: scans of uncached items could store an empty name (shows as a
  -- blank, unsearchable row) - treat it like no name at all
  if not name or name == "" then
    local nm = M.db and M.db.names and M.db.names[id]
    name = (nm and nm ~= "" and nm) or nil
    -- a remembered gear name can carry the suffix of the auction it was read
    -- from; the suffix of the key follows below, so that one comes off
    if name and M.GearBaseName and key:find("^gr:") then name = M.GearBaseName(name) end
  else
    -- gear: scans do not remember its names (an auction row names one variant,
    -- suffix included). What the client says for the item id carries none, so
    -- that is kept - the search finds gear before the client has loaded it.
    local names = M.db and M.db.names
    if names and names[id] ~= name and M.IsGearItem and M.IsGearItem(id) then names[id] = name end
  end
  if not name then
    if C_Item and C_Item.RequestLoadItemDataByID then
      local now = GetTime and GetTime() or 0
      if not asked[id] or now - asked[id] > ASK_AGAIN or now < asked[id] then
        asked[id] = now
        C_Item.RequestLoadItemDataByID(id)
      end
    end
    return "Item #" .. id
  end
  -- append gear suffix; a suffix NUMBER (Auctionator on WoW Forever, Data.lua
  -- "Gear with a random suffix") is named too - without it every variant of an
  -- item carried the bare item name in the Charts search
  local suffix = key:match("^gr:%d+:(.+)")
  if suffix and suffix:match("^%d+$") then suffix = M.GearSuffixLabel and M.GearSuffixLabel(suffix) end
  if suffix then name = name .. " " .. suffix end
  nameCache[key] = name
  if suffix or key:find("^g") then
    local ks = nameKeys[id]
    if not ks then ks = {}; nameKeys[id] = ks end
    ks[#ks + 1] = key
  end
  return name
end

function M.ItemCategory(key)
  if catCache[key] then return catCache[key] end
  local id = BaseID(key)
  if not id then return "" end
  local _, _, _, _, _, itemType, itemSubType = M.GetItemInfo(id)
  if not itemType then return "" end
  local cat = itemType
  if itemSubType and itemSubType ~= "" and itemSubType ~= itemType then
    cat = itemType .. " \194\183 " .. itemSubType
  end
  catCache[key] = cat
  return cat
end

function M.ItemQualityColor(key)
  local id = BaseID(key)
  if id then
    local q = select(3, M.GetItemInfo(id))
    if q and ITEM_QUALITY_COLORS[q] then return ITEM_QUALITY_COLORS[q] end
  end
  return ITEM_QUALITY_COLORS[1]
end

-- Only "real market" items belong in Top Picks: crafting mats, consumables,
-- recipes, ammo, bags/quivers, and BoE/BoU gear. No grey junk, no BoP/quest.
local TRADE_CLASS = { [0] = true, [1] = true, [5] = true, [6] = true, [7] = true, [9] = true, [11] = true }
local EQUIP_CLASS = { [2] = true, [4] = true }             -- weapons, armor
local BIND_OK     = { [0] = true, [2] = true, [3] = true } -- none / BoE / BoU

-- true = tradeable, false = junk/BoP, nil = item info not loaded yet (retry later)
function M.IsTradeable(key)
  local id = BaseID(key)
  if not id then return false end          -- pets etc. are not on the Classic AH
  if M.VendorPins and M.VendorPins(id) then return false end -- unlimited vendor supply sets the price
  local cached = tradeCache[key]
  if cached ~= nil then return cached end
  local _, _, quality, _, _, _, _, _, _, _, _, classID, _, bindType = M.GetItemInfo(id)
  if not classID then
    if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
    return nil
  end
  local ok
  if quality and quality <= 0 then ok = false              -- grey vendor trash
  elseif TRADE_CLASS[classID] then ok = true
  elseif EQUIP_CLASS[classID] then ok = (BIND_OK[bindType or 0] == true)
  else ok = false end
  tradeCache[key] = ok
  return ok
end

-- ===== Metrics ==============================================================
local function percentile(sorted, q)
  local n = #sorted
  if n == 0 then return 0 end
  if n == 1 then return sorted[1] end
  local pos = q * (n - 1)
  local lo = math.floor(pos)
  local frac = pos - lo
  if lo + 2 > n then return sorted[n] end
  return sorted[lo + 1] + frac * (sorted[lo + 2] - sorted[lo + 1])
end

local function median(sorted)
  local n = #sorted
  if n == 0 then return 0 end
  if n % 2 == 1 then return sorted[(n + 1) / 2] end
  return (sorted[n / 2] + sorted[n / 2 + 1]) / 2
end

-- ===== Sell-odds machinery (Fair price v2) ==================================
local function logit(p) return math.log(p / (1 - p)) end
local function sigmoid(z)
  if z > 30 then return 1 elseif z < -30 then return 0 end
  return 1 / (1 + math.exp(-z))
end
local function clampNum(v, lo, hi)
  if v < lo then return lo elseif v > hi then return hi end
  return v
end

local function liqLabelOf(avgQty)
  local C = M.C
  if avgQty >= (C.LIQ_FAST or 300) then return "Fast"
  elseif avgQty >= (C.LIQ_STEADY or 100) then return "Steady"
  elseif avgQty >= (C.LIQ_SLOW or 20) then return "Slow"
  else return "Illiquid" end
end

-- 7-day floor: median of the daily lowest buyouts over the 7 calendar days ending
-- at uptoDay (default: the item's newest day). Falls back to a 14-day window, then
-- to the last known low. The reference every ask is compared against.
function M.Floor7(series, uptoDay)
  if not series then return nil end
  local last = uptoDay
  if not last then
    last = -1
    for d in pairs(series) do if d > last then last = d end end
  end
  if not last or last < 0 then return nil end
  for _, span in ipairs({ 7, 14 }) do
    local lows = {}
    for d, v in pairs(series) do
      if v.low and d > last - span and d <= last then lows[#lows + 1] = v.low end
    end
    if #lows >= 2 then
      table.sort(lows)
      return median(lows)
    end
  end
  local bestD, bestL = -1, nil
  for d, v in pairs(series) do
    if v.low and d <= last and d > bestD then bestD, bestL = d, v.low end
  end
  return bestL
end

-- Trimmed short-term market base: recency-weighted average of the daily lowest
-- buyouts over the last FAIR_BASE_DAYS, EXCLUDING the days M.DemandWindow drops:
-- up-outliers above the window median x FAIR_TRIM (on thin days the "daily low"
-- can be a single overpriced ask that met no demand) and one-scan dips below
-- median / FAIR_TRIM. The recency HALF-LIFE is user-tunable (Settings > Fair price,
-- config.fairHalflife, default 7 days): shorter = Fair follows the last days,
-- longer = it smooths over the whole window.
function M.FairHalflife()
  local hl = M.db and M.db.config and tonumber(M.db.config.fairHalflife)
  if not hl or hl < 2 or hl > 14 then return 7 end
  return hl
end

local function newestDay(series, uptoDay)
  if uptoDay then return uptoDay end
  local last = -1
  for d in pairs(series) do if d > last then last = d end end
  return last
end

-- The FAIR_BASE_DAYS window behind DemandBase, ascending by day: { day, low, keep }.
-- keep = false for a no-demand spike (low > median x FAIR_TRIM) and for a one-scan
-- dip (low < median / FAIR_TRIM while the day's last scan was back above that
-- line): the daily low is the MIN over every scan and peer of the day, so one
-- sniped lowball would otherwise define it. A day whose last scan stayed low is a
-- real drop and is kept. nil with fewer than 4 days (DemandBase uses Floor7 then).
-- A price that STAYS above the line is no spike but a new level (an event, a
-- patch, a material running short), and Fair follows it instead of waiting
-- until the new level fills half the window and tips the median:
--   * the run: scan days in a row above the line, counted back from the
--     window's newest day. A day whose low was normal but whose last scan
--     ended above the line (one cheap offer inside the new level) neither
--     counts nor ends the run; any other day ends it.
--   * the level: the run's days within its OWN median x / FAIR_TRIM. A peak
--     inside the run, the way up to the level and a price already falling
--     again lie outside and stay trimmed.
--   * FAIR_SHIFT_DAYS days on the level stay in the base (keep and shift =
--     true). A single item listed at the price of the day before is the same
--     unsold auction seen again (48 hours show on three days): it stays, but
--     does not count.
--   * win.cap: the base never lies above what the market holds - the level's
--     lowest day, the run's newest day when the price is falling again, and
--     the newest day's last scan when that is lower still. M.Metrics holds
--     the base at the price of right now as well (a live price). Fair then
--     sits at most FAIR_LIFT_MAX over it, so the rule alone never makes the
--     current price look cheap - and never puts the base under the one
--     without the level's days (M.DemandBase).
-- Once the price is back under the line the run is over and its days are
-- spikes again.
function M.DemandWindow(series, uptoDay)
  if not series then return nil end
  local C = M.C
  local last = newestDay(series, uptoDay)
  if last < 0 then return nil end
  local span = C.FAIR_BASE_DAYS or 14
  local win, lows = {}, {}
  for d, v in pairs(series) do
    if v.low and d > last - span and d <= last then
      win[#win + 1] = { day = d, low = v.low }
      lows[#lows + 1] = v.low
    end
  end
  if #win < 4 then return nil end
  table.sort(lows)
  table.sort(win, function(a, b) return a.day < b.day end)
  local med = median(lows)
  local trim = C.FAIR_TRIM or 1.5
  local hiCap, loCap = med * trim, med / trim
  for i = 1, #win do
    local e = win[i]
    local cur = series[e.day].cur
    e.keep = e.low <= hiCap and not (e.low < loCap and cur and cur >= loCap)
  end
  -- the run above the line that ends on the newest day (most windows leave
  -- this loop on its first row)
  local run, j = 0, #win
  while j >= 1 do
    local e = win[j]
    if e.low > hiCap then
      run = run + 1
    else
      local cur = series[e.day].cur
      if not (cur and cur > hiCap) then break end
    end
    j = j - 1
  end
  local need = C.FAIR_SHIFT_DAYS or 3
  if run >= need then
    local rl = {}
    for k = j + 1, #win do
      if win[k].low > hiCap then rl[#rl + 1] = win[k].low end
    end
    table.sort(rl)
    local rmed = median(rl)
    local rHi, rLo = rmed * trim, rmed / trim
    local cnt, prev, floorLow, newest = 0, nil, nil, nil
    for k = j + 1, #win do
      local low = win[k].low
      if low > hiCap then
        newest = low
        if low >= rLo and low <= rHi then
          local q = series[win[k].day].qty
          if not (low == prev and type(q) == "number" and q <= 1) then cnt = cnt + 1 end
          prev = low
          if not floorLow or low < floorLow then floorLow = low end
        end
      end
    end
    if cnt >= need then
      for k = j + 1, #win do
        local e = win[k]
        if e.low > hiCap and e.low >= rLo and e.low <= rHi then e.keep, e.shift = true, true end
      end
      local cap = (newest < floorLow) and newest or floorLow
      local cur = series[win[#win].day].cur
      if type(cur) == "number" and cur < cap then cap = cur end
      win.cap = cap
    end
  end
  return win, hiCap, loCap
end

function M.DemandBase(series, uptoDay)
  if not series then return nil end
  local last = newestDay(series, uptoDay)
  if last < 0 then return nil end
  local win = M.DemandWindow(series, last)
  if not win then return M.Floor7(series, last) end
  local hl = M.FairHalflife()
  local wsum, vsum, wold, vold = 0, 0, 0, 0
  for i = 1, #win do
    local e = win[i]
    if e.keep then
      local w = 0.5 ^ ((last - e.day) / hl)
      wsum = wsum + w
      vsum = vsum + w * e.low
      if not e.shift then wold = wold + w; vold = vold + w * e.low end
    end
  end
  if wsum <= 0 then return M.Floor7(series, last) end
  local base = vsum / wsum
  -- a new level (DemandWindow): never above what the market holds there, and
  -- never under the base without the level's days. Returns the cap and that
  -- base as well, for M.Metrics and the price of right now.
  if win.cap then
    local old = (wold > 0) and (vold / wold) or nil
    if base > win.cap then base = win.cap end
    if old and base < old then base = old end
    return base, win.cap, old
  end
  return base
end

-- Merged class anchor: shipped market prior + the user's own logged outcomes
-- (Trades.lua counters). S = sell-through observed at typical ask ratio r.
local function classAnchor(class)
  M._curveAnchor = M._curveAnchor or {}
  local a = M._curveAnchor[class]
  if a then return a end
  local C = M.C
  local pr = (C.FAIR_PRIOR and C.FAIR_PRIOR[class]) or { S = 0.40, r = 1.10, rs = 1.10 }
  local pn = C.FAIR_PRIOR_N or 24
  local s, n, sr = pr.S * pn, pn, pr.r * pn
  -- clearing level: mean ratio of SOLD listings only (prior weighted by its pseudo-
  -- sold count; counters contribute only solds that carry a ratio, see CurveCounts)
  local pnS = (pr.S * pn)
  local rsSum, rsN = (pr.rs or pr.r) * pnS, pnS
  if M.CurveCounts then
    local cs, cn, csr, ssr, sn = M.CurveCounts(class)
    s, n, sr = s + cs, n + cn, sr + csr
    rsSum, rsN = rsSum + ssr, rsN + sn
  end
  a = { S = clampNum(s / n, 0.02, 0.98), r = sr / n, n = n,
        rSold = (rsN > 0) and (rsSum / rsN) or nil }
  a.logitS = logit(a.S)
  M._curveAnchor[class] = a
  return a
end

-- Price percentiles, average quantity and the liquidity class describe the market of
-- the last STATS_DAYS before the item's newest day; `days` stays the all-time count.
local STATS_DAYS = 60

-- Cheap pre-scan: all-time day count, newest day and the STATS_DAYS average market
-- qty, with no sorting and no pow(). The whole-archive sweeps (RankAll/TopPicks) use
-- it to skip the expensive full Metrics for items that can't pass their day/qty gate
-- anyway. Without this, every refresh sorts and recency-weights every item in the
-- archive -- on a large database that trips WoW's "script ran too long" watchdog
-- (Logic.lua Metrics). M.Metrics takes days/lastDay/avgQty from here, so gating on
-- them yields an identical result set.
local function quickScan(series)
  local days, lastDay = 0, -1
  for day, v in pairs(series) do
    if v.low then
      days = days + 1
      if day > lastDay then lastDay = day end
    end
  end
  local n, qtySum, from = 0, 0, lastDay - STATS_DAYS
  for day, v in pairs(series) do
    if v.low and day > from then n = n + 1; qtySum = qtySum + (v.qty or 0) end
  end
  return days, lastDay, (n > 0 and qtySum / n or 0)
end
M.QuickScan = quickScan

-- Liquidity class of a series (the same label as Metrics')
function M.LiqClass(series)
  local _, _, avgQty = quickScan(series)
  return liqLabelOf(avgQty)
end

-- series = {day = {low,qty}}, key = item key (optional, enables the per-item
-- refinement) -> metrics (prices in copper).
--
-- Fair price v3 (trimmed market base + bounded sell-odds lift): the value anchor is
-- M.DemandBase -- the recency-weighted short-term average of daily lows with the
-- no-demand ask spikes trimmed out. The sell-odds curve (real outcomes: your sales
-- AND expired auctions vs the 7-day floor, per liquidity class + per-item record)
-- is inverted at FAIR_TARGET (~50%) and may LIFT Fair up to FAIR_LIFT_MAX above the
-- base when sales prove buyers pay more -- but never beyond ~FAIR_OVER_REALIZED x the
-- MEASURED clearing ratio (reality brake; the inversion must not extrapolate past
-- observed sales). It never cuts below the base: when even the
-- trimmed level can't reach the target odds, `fairCapped` is set -- the item is
-- oversupplied, so post less instead of pricing lower; the displayed odds
-- (`odds`/`oddsAtFair`) say so honestly. This replaced the old nudged decay-average
-- (survivor bias, sat ~8-15% too high) and the pure odds inversion (dragged the
-- illiquid mass to a fire-sale clamp ~15% below the floor).
function M.Metrics(series, key)
  -- memo: v3 metrics are not cheap (two window scans, a sort, odds maths), and some
  -- UI paths ask for many items in one frame. Results are pure functions of the
  -- archive, the live prices and the trade log: every writer drops the entries it
  -- touched (M.DirtyItems, Core.lua) or the whole memo (M.DirtyAnalysis); an
  -- entry whose liquidity class's sell-odds anchor moved since (M.DirtyClasses
  -- counts M._classGen up) is worked out again; a new scan day (the trade
  -- windows count from today) or another market starts a fresh memo.
  -- `false` = "no data".
  local memo
  if key then
    memo = M._mCache
    local today, realm = M.GetScanDay(), M.RealmKey()
    if not (memo and memo.day == today and memo.realm == realm) then
      memo = { gen = M._analysisGen or 0, day = today, realm = realm, items = {} }
      M._mCache = memo
    end
    local hit = memo.items[key]
    if hit ~= nil then
      if hit == false then return nil end
      local cg = M._classGen
      if hit._cg == ((cg and cg[hit.liqLabel]) or 0) then return hit end
    end
  end
  local days, lastDay, avgQty = quickScan(series)
  if days == 0 then
    if memo then memo.items[key] = false end
    return nil
  end
  local lows, from = {}, lastDay - STATS_DAYS
  local minDay, minLow   -- day of the window low (the newest one on a tie)
  for day, v in pairs(series) do
    if v.low and day > from then
      lows[#lows + 1] = v.low
      if not minLow or v.low < minLow or (v.low == minLow and day > minDay) then
        minLow, minDay = v.low, day
      end
    end
  end
  table.sort(lows)
  local C = M.C
  local buy  = percentile(lows, 0.25)
  local sell = percentile(lows, 0.75)
  local med  = median(lows)
  local margin = buy > 0 and (sell / buy - 1) or 0
  local liq  = math.min(1, avgQty / C.QTY_REF)
  local conf = math.max(0, math.min(1, (days - 3) / (C.DAYS_REF - 3)))
  local score = math.min(margin, C.MARGIN_CAP) * liq * conf
  local lastRec = series[lastDay]
  local cur = (lastRec and (lastRec.cur or lastRec.low)) or lows[#lows]
  -- the AH showed a newer price since the newest scan (search results,
  -- Auctionator; Data.lua live prices): that one is current
  local live = key and M.FreshLive and M.FreshLive(key, lastRec, lastDay)
  if live then cur = live.p end

  -- Fair price v2: invert the sell-odds curve at the class anchor (see header).
  local liqLabel = liqLabelOf(avgQty)
  local floor7 = M.Floor7(series, lastDay) or med
  local anchor = classAnchor(liqLabel)
  local a = anchor.logitS
  local speed, maxPerDay, realizedR
  if key then
    -- per-item refinement: this item's own sold/expired record shifts the class
    -- anchor in logit space, shrunk by n/(n+6) so a few outcomes nudge, many decide
    if M.OutcomeCounts then
      local soldN, retN = M.OutcomeCounts(key)
      local ni = soldN + retN
      if ni >= (C.SELL_MIN_N or 3) then
        local si = clampNum(soldN / ni, 0.02, 0.98)
        a = a + (logit(si) - a) * (ni / (ni + 6))
      end
    end
    if M.RealizedSell then
      local _, rn, rperday, rmed, rspeed = M.RealizedSell(key)
      if rn and rn >= (C.SELL_MIN_N or 3) then
        speed, maxPerDay = rspeed, rperday   -- units lately for the windows, auctions over 60 days for MidasAPI
        realizedR = rmed                  -- where THIS item's sales really cleared
      end
    end
  end
  local slope = C.FAIR_SLOPE or 3
  local rstar = anchor.r * math.exp((a - logit(C.FAIR_TARGET or 0.50)) / slope)
  -- reality brake: a strong sell record raises the odds anchor, and the logistic
  -- inversion then EXTRAPOLATES a "target odds" price far beyond any observed sale
  -- (e.g. 85% sold at 1.1x floor -> "50% at 2x floor"). Cap the lift at the MEASURED
  -- clearing ratio (the item's own realized sales, else the class's), with headroom
  -- that scales with how far the record beats the target: a record at ~target odds
  -- pins Fair AT the clearing level, only a much stronger one earns the full +10%.
  local rCap = realizedR or anchor.rSold
  if rCap then
    local sEv = sigmoid(a)                 -- evidence sell rate at the anchor ratio
    local tol = 1 + ((C.FAIR_OVER_REALIZED or 1.10) - 1)
                * math.min(1, math.max(0, (sEv - (C.FAIR_TARGET or 0.5)) / 0.35))
    rstar = math.min(rstar, rCap * tol)
  end
  local base, shiftCap, baseOld = M.DemandBase(series, lastDay)
  base = base or floor7
  -- on a new level the base stays at or under the price of right now (a live
  -- price can lie under every scan of the day), but not under the old base
  if shiftCap and base and cur and cur > 0 and base > cur then
    base = (baseOld and baseOld > cur) and baseOld or cur
  end
  local fair, fairCapped = med, false
  if base and base > 0 and floor7 and floor7 > 0 then
    local adj = (floor7 * rstar) / base   -- odds-optimal price as a multiple of the base
    fairCapped = adj < 1                  -- odds below target even at the trimmed level
    fair = base * clampNum(adj, 1, C.FAIR_LIFT_MAX or 1.10)
  end
  if not (fair and fair > 0) then fair = med end

  -- estimated sell chance of one 48h listing at a given price (transparency)
  local lnAnchorR = math.log(anchor.r)
  local function oddsAt(price)
    if not (floor7 and floor7 > 0 and price and price > 0) then return nil end
    return sigmoid(a - slope * (math.log(price / floor7) - lnAnchorR))
  end

  local quick = math.floor(math.min(cur, fair) * (1 - (C.QUICK_UNDERCUT or 0.02)))
  if quick < 1 then quick = math.floor(fair) end

  local m = {
    min = lows[1], minDay = minDay, max = lows[#lows], med = med, buy = buy, sell = sell,
    fair = fair, quick = quick, liqLabel = liqLabel, speed = speed, maxPerDay = maxPerDay,
    floor7 = floor7, base = base, fairCapped = fairCapped, rstar = rstar,
    odds = oddsAt(cur), oddsAtFair = oddsAt(fair), oddsAtQuick = oddsAt(quick),
    avgQty = avgQty, days = days, lastDay = lastDay,
    margin = margin, liq = liq, conf = conf, score = score,
    cur = cur, delta = (fair > 0) and (cur / fair - 1) or 0,
    liveTs = live and live.ts or nil, liveQty = live and live.q or nil,
    _cg = (M._classGen and M._classGen[liqLabel]) or 0,   -- class anchor counter it was built with
  }
  if memo then memo.items[key] = m end
  return m
end

-- Trailing Fair-price series for the chart: today's odds ratio (rstar) applied to
-- each scan day's OWN trimmed base and floor -- i.e. the same clamp maths as Metrics,
-- evaluated per day. The line hugs the spike-cleaned market level historically
-- instead of carrying today's lift back through the whole history (which painted a
-- constant offset above the market). The newest point matches Metrics' fair.
local function fairOnDay(series, day, rstar)
  local b = M.DemandBase(series, day)
  local f7 = M.Floor7(series, day)
  if not (b and b > 0 and f7 and f7 > 0) then return nil end
  return b * clampNum((f7 * rstar) / b, 1, M.C.FAIR_LIFT_MAX or 1.10)
end

-- Only called for the one charted item.
function M.FairSeries(series, key)
  local out = {}
  if not series then return out end
  local m = M.Metrics(series, key)
  if not (m and m.rstar and m.fair and m.fair > 0) then return out end
  local days = {}
  for d, v in pairs(series) do if v.low then days[#days + 1] = d end end
  table.sort(days)
  -- Each day's Fair only reads the rows of its own trailing window (base span,
  -- 14-day floor fallback), so the days slide through a small window table
  -- instead of every day scanning the whole history - same numbers, and a
  -- two-year archive costs days x window instead of days x days.
  local span = math.max(14, M.C.FAIR_BASE_DAYS or 14)
  local win, from = {}, 1
  for i = 1, #days do
    local day = days[i]
    win[day] = series[day]
    while days[from] <= day - span do win[days[from]] = nil; from = from + 1 end
    local f = fairOnDay(win, day, m.rstar)
    if f then out[#out + 1] = { day = day, fair = f } end
  end
  return out
end

-- One point of FairSeries: Fair as it stood on a historic day. nil when not computable.
function M.FairAt(series, key, day)
  local m = series and day and M.Metrics(series, key)
  if not (m and m.rstar) then return nil end
  return fairOnDay(series, day, m.rstar)
end

-- Theme color key for a vs-Fair delta: below Fair = buy, above Fair = sell.
function M.DeltaColor(delta)
  local t = M.C.PICK_DELTA or 0.15
  if delta and delta <= -t then return "green" end
  if delta and delta >= t then return "red" end
  return "sub"
end

-- The item is missing from the newest scan day: its Current is a last-seen price.
function M.NotListed(m)
  if not (m and m.lastDay) then return false end
  -- a live price (seen in the AH after the item's newest scan) decides by its own day
  if m.liveTs then return M.DayOf(m.liveTs) < M.LastScanDay() end
  return m.lastDay < M.LastScanDay()
end

-- Day the item was last seen in the AH (scan or live price), for "last seen" labels.
function M.SeenDay(m)
  if m and m.liveTs then return M.DayOf(m.liveTs) end
  return m and m.lastDay
end

-- Newest days first: list {day, low, qty}, optionally capped at n
function M.RecentDays(series, n)
  local arr = {}
  for day, v in pairs(series) do
    arr[#arr + 1] = { day = day, low = v.low, qty = v.qty or 0 }
  end
  table.sort(arr, function(a, b) return a.day > b.day end)
  if n then
    for i = #arr, n + 1, -1 do arr[i] = nil end
  end
  return arr
end

-- ===== Background whole-archive analysis ====================================
-- The ranked table (Opportunities) and Top Picks both need metrics for EVERY item in
-- the archive. With thousands of items and 100k+ daily rows that is far too much for a
-- single frame -- it trips WoW's "script ran too long" watchdog (the more so since the
-- 1.15.9 client tightened the script budget). So both are computed in the BACKGROUND, a
-- few hundred items per frame via a coroutine, then cached.
--
-- STALE-WHILE-REVALIDATE: at the AH, community sync merges arrive continuously and
-- each one invalidates the analysis (M.DirtyAnalysis). An earlier version dropped
-- the tables and ABORTED the in-flight build on every change -- under steady sync
-- traffic the build never finished and Top Picks / Opportunities refreshed
-- ("analyzing...") forever. Now the last finished result stays on screen (marked
-- stale), the build always runs to completion, and if data changed underneath it
-- exactly ONE deferred follow-up build catches up.

local CHUNK = M.C.ANALYSIS_CHUNK or 300
-- Where the client has a millisecond clock (debugprofilestop), a slice ends by
-- TIME instead of by item count: 300 items took a mere 1-3 ms, so a 5,000-item
-- archive spread over ~20 frames and the start page said "analyzing market
-- data..." for a second or two at the AH. The time cap also keeps a slow PC
-- inside the client's script budget. Without the clock: the fixed CHUNK.
local SLICE_MS = M.C.ANALYSIS_SLICE_MS or 6
local SLICE_CHECK = 25   -- items between two clock reads

-- One build: the ranked list (Opportunities), Top Picks and the browse list.
--
-- STEP BY STEP: what a build worked out per item stays in RAM (M._anState, never
-- in the SavedVariables) and the next build redoes only the items a writer marked
-- (M.DirtyItems / M.DirtyClasses, Core.lua; the dependencies are listed there).
-- Every item again on: the first build, M.DirtyAnalysis (M._anFull), another
-- realm, a new scan day, or a stale mark that named no items. Every long loop
-- runs in slices - the lists are put together again from the kept entries and
-- swapped in at the end; a published list is never changed afterwards. Equal
-- scores and deltas sort by item key, so a step-by-step build and a build from
-- scratch give the same order.
--
-- M._anState = {
--   realm, day,
--   E      = { [key] = entry }  the entry of the browse list: key, m (the full
--            metrics, else a thin shell), _f (newest full-scan day of the item),
--            _rent (its entry of the ranked list), _pk (its Top Picks record)
--   list   = the browse list (published as M._analysis.all)
--   last   = the newest full-scan day of the realm (the highest _f)
--   cands  = { [key] = entry }  Top Picks candidates (before the newest-day test)
--   pend   = { [key] = true }   item info not loaded yet: asked again next build
--   idKeys = { [id] = { [key] = true } }  variant keys of an item id (M._anIdKeys)
--   ranked = the last ranked list (sorted)
-- }
local function rankBefore(a, b)
  local sa, sb = a.m.score, b.m.score
  if sa ~= sb then return sa > sb end
  return a.key < b.key
end
local function buyBefore(a, b)
  if a.delta ~= b.delta then return a.delta < b.delta end
  return a.key < b.key
end
local function sellBefore(a, b)
  if a.delta ~= b.delta then return a.delta > b.delta end
  return a.key < b.key
end

-- Sort in slices: blocks of SORT_BLOCK sorted one by one, then merged pair by
-- pair; tick(n) after every block and every element merged. `less` is a strict
-- total order (ties broken by the key), so the result is the one order a single
-- table.sort of the whole array gives.
local SORT_BLOCK = 256
local function sliceSort(a, less, tick)
  local n = #a
  if n <= SORT_BLOCK then table.sort(a, less); return a end
  local src = {}
  for lo = 1, n, SORT_BLOCK do
    local blk, bn = {}, 0
    for k = lo, math.min(lo + SORT_BLOCK - 1, n) do bn = bn + 1; blk[bn] = a[k] end
    table.sort(blk, less)
    for k = 1, bn do src[lo + k - 1] = blk[k] end
    tick(SORT_BLOCK)
  end
  local width = SORT_BLOCK
  while width < n do
    local dst = {}
    for lo = 1, n, 2 * width do
      local mid = math.min(lo + width, n + 1)
      local hi = math.min(lo + 2 * width, n + 1)
      local i, j, k = lo, mid, lo
      while i < mid and j < hi do
        if less(src[j], src[i]) then dst[k] = src[j]; j = j + 1 else dst[k] = src[i]; i = i + 1 end
        k = k + 1; tick(1)
      end
      while i < mid do dst[k] = src[i]; i = i + 1; k = k + 1; tick(1) end
      while j < hi do dst[k] = src[j]; j = j + 1; k = k + 1; tick(1) end
    end
    src = dst
    width = width * 2
  end
  return src
end

local function runAnalysis()
  local C = M.C
  local clock = rawget(_G, "debugprofilestop")
  local sliceAt = clock and clock()
  local genAtStart = M._analysisGen or 0
  local realm = M.RealmKey()
  local today = M.GetScanDay()
  local store = M.IterItems(realm)
  local S = M._anState
  local dirty, soft, classes = M._anDirty, M._anSoft, M._anClasses
  local full = M._anFull or not S or S.realm ~= realm or S.day ~= today
               or not (M._analysis and M._analysis.ready)
               or (dirty == nil and soft == nil and classes == nil)   -- stale, but no items named
  M._anDirty, M._anSoft, M._anFull, M._anClasses = nil, nil, nil, nil
  if full then
    S = { realm = realm, day = today, E = {}, list = {}, last = -1, cands = {},
          pend = {}, idKeys = {}, ranked = {} }
  end
  -- published at once: a writer marking items while this build runs finds the
  -- ones already done (the variants of M.DirtyItems)
  M._anState, M._anIdKeys = S, S.idKeys
  local E, cands, pend, idKeys = S.E, S.cands, S.pend, S.idKeys
  -- the newest full-scan day: raised along the way; an item that held it and
  -- lost it sends the build once over the list for the new one
  local last, recount = S.last, false

  -- long loops: a clock check every LIST_CHECK steps (tick(n) counts n steps)
  local LIST_CHECK, step, nextAt, checks = 500, 0, 500, 0
  local function tick(w)
    step = step + (w or 1)
    if step < nextAt then return end
    nextAt = step + LIST_CHECK
    if clock then
      if clock() - sliceAt >= SLICE_MS then coroutine.yield(); sliceAt = clock() end
    else
      checks = checks + 1
      if checks % 8 == 0 then coroutine.yield() end
    end
  end

  -- Snapshot the key list in ONE synchronous pass (no yield): iterating the live
  -- store across frames is unsafe -- a sync merge may insert new items between
  -- chunks, and adding keys during a pairs() traversal is undefined behavior in
  -- Lua. The per-item work below re-reads the series fresh (one item is always
  -- processed within a single frame, so its day-table cannot mutate mid-iteration).
  -- A full build gives the walk a slice of its own.
  local keys, kn, work = {}, 0, nil
  if full then
    for key in pairs(store) do kn = kn + 1; keys[kn] = key end
    coroutine.yield()
    sliceAt = clock and clock()
  else
    work = {}
    for _, set in ipairs({ dirty or {}, soft or {}, pend }) do
      for key in pairs(set) do
        if not work[key] then kn = kn + 1; keys[kn] = key; work[key] = true end
      end
    end
    if classes then
      -- the items of these liquidity classes: their sell-odds anchor moved
      -- (the published list does not change while this build runs)
      local old = S.list
      for i = 1, #old do
        local e = old[i]
        local lbl = e.m.liqLabel
        if lbl and classes[lbl] and not work[e.key] then kn = kn + 1; keys[kn] = e.key; work[e.key] = true end
        tick()
      end
    end
  end
  local prog = { done = 0, total = kn }   -- the start page counts along (M.AnalysisProgress)
  M._analysisProgress = prog
  local P = M.perf
  if P then
    if full then P.full = P.full + 1 else P.part = P.part + 1 end
    P.items = P.items + kn
  end

  local newRanked, nr = {}, 0
  local added, na, gone = {}, 0, nil
  for i = 1, kn do
    local key = keys[i]
    local e = E[key]
    local was = e and e._f
    local series = store[key]
    local days, lastDay, avgQty = 0, -1, 0
    if series then days, lastDay, avgQty = quickScan(series) end   -- cheap gate before full Metrics
    if days == 0 then
      if e then
        -- gone from the archive: out of the browse list
        E[key], cands[key] = nil, nil
        gone = gone or {}
        gone[key] = true
        if was == last then recount = true end
      end
      pend[key] = nil
    else
      -- the newest FULL scan day (like M.LastScanDay): a row only a quick scan
      -- wrote must not make every other item "not listed"
      local fullDay = lastDay
      local lr = series[lastDay]
      if lr and lr.quick then
        fullDay = -1
        for d, v in pairs(series) do
          if v.low and not v.quick and d > fullDay then fullDay = d end
        end
      end
      local m, rk, cd, tp
      if days >= C.MIN_DAYS and avgQty >= C.RANK_MIN_QTY then
        m = M.Metrics(series, key)
        rk = m and m.buy >= C.RANK_MIN_PRICE and m.margin > 0
        -- Top-Picks candidate: qty >= PICK_MIN_QTY (>= RANK_MIN_QTY, so m is already
        -- computed); the latest-scan-day test is applied after the pass, once the
        -- newest day is known.
        if m and avgQty >= C.PICK_MIN_QTY and m.fair >= C.PICK_MIN_PRICE then
          if not C.PICK_TRADEABLE_ONLY then cd = true
          else
            local t = M.IsTradeable(key)
            cd = (t == true)
            tp = (t == nil)               -- item info still loading: ask again next build
          end
        end
      end
      -- browse list ("all items" view): full metrics where the ranking computed
      -- them, otherwise a thin shell (fair/score render as "-"). RAM only.
      local em = m
      if not em then
        local le = series[lastDay]
        em = { cur = le and (le.cur or le.low), days = days, avgQty = avgQty, lastDay = lastDay }
      end
      if e then
        e.m, e._f, e._pk = em, fullDay, nil
      else
        e = { key = key, m = em, _f = fullDay }
        E[key] = e
        na = na + 1; added[na] = e
        if not tonumber(key) then
          local id = tonumber(key:match("^gr?:(%d+)"))   -- BaseID of a gear key
          if id then
            local vk = idKeys[id]
            if not vk then vk = {}; idKeys[id] = vk end
            vk[key] = true
          end
        end
      end
      if fullDay > last then last = fullDay; recount = false
      elseif was == last and fullDay < last then recount = true end
      if rk then
        local r = e._rent
        if not (r and r.m == m) then r = { key = key, m = m }; e._rent = r end
        nr = nr + 1; newRanked[nr] = r
      else
        e._rent = nil
      end
      if cd then cands[key] = e else cands[key] = nil end
      if tp then pend[key] = true else pend[key] = nil end
    end
    if clock then
      if i % SLICE_CHECK == 0 and clock() - sliceAt >= SLICE_MS then
        prog.done = i
        coroutine.yield()
        sliceAt = clock()
      end
    elseif i % CHUNK == 0 then
      prog.done = i
      coroutine.yield()
    end
  end
  prog.done = kn

  -- the browse list: a new table each build (the window caches its sorted view
  -- per list), the kept entries in their order and the new ones behind them
  local list
  if full then
    list = added
  else
    list = {}
    local old, n = S.list, 0
    for i = 1, #old do
      local e = old[i]
      if not (gone and gone[e.key]) then
        n = n + 1; list[n] = e
        -- names and categories the client had not loaded at the last build
        -- (UI.lua keeps them on the entry while sorting)
        local nm = e._nm
        if nm and nm:byte(1) == 105 and nm:sub(1, 6) == "item #" then e._nm = nil end
        if e._ct == "" then e._ct = nil end
      end
      tick()
    end
    for i = 1, na do n = n + 1; list[n] = added[i] end
  end
  S.list = list

  -- the newest full scan day of the realm
  if recount then
    last = -1
    for i = 1, #list do
      local f = list[i]._f
      if f > last then last = f end
      tick()
    end
  end
  S.last = last

  -- ranked: the kept part of the last list (already in order) merged with the
  -- items done now
  newRanked = sliceSort(newRanked, rankBefore, tick)
  local ranked
  if full then
    ranked = newRanked
  else
    local old, rn, j = S.ranked, 0, 1
    ranked = {}
    for i = 1, #old do
      local r = old[i]
      if not work[r.key] then
        while j <= nr and rankBefore(newRanked[j], r) do rn = rn + 1; ranked[rn] = newRanked[j]; j = j + 1 end
        rn = rn + 1; ranked[rn] = r
      end
      tick()
    end
    while j <= nr do rn = rn + 1; ranked[rn] = newRanked[j]; j = j + 1 end
  end
  S.ranked = ranked

  -- Finalize Top Picks: only items on the newest scan day, with a real move.
  local buys, sells = {}, {}
  for key, e in pairs(cands) do   -- only this build changes cands
    local m = e.m
    if m.lastDay >= last and math.abs(m.cur - m.fair) >= C.PICK_MIN_MOVE then   -- seen in the newest full scan, or by a quick scan since
      local p = e._pk
      if not p then
        p = { key = key, cur = m.cur, fair = m.fair, delta = m.delta,
              qty = math.floor(m.avgQty + 0.5), days = m.days,
              liqLabel = m.liqLabel, speed = m.speed, quick = m.quick }
        e._pk = p
      end
      if m.delta <= -C.PICK_DELTA then buys[#buys + 1] = p
      elseif m.delta >= C.PICK_DELTA then sells[#sells + 1] = p end
    end
    tick()
  end
  buys = sliceSort(buys, buyBefore, tick)
  sells = sliceSort(sells, sellBefore, tick)
  -- ALWAYS publish (a near-fresh result beats an empty tab). If the archive moved
  -- while we built, stay marked stale so the driver schedules ONE follow-up pass.
  local all = list
  M._analysis = { ready = true, ranked = ranked, buys = buys, sells = sells, all = all, last = last }
  M._analysisStale = (M._analysisGen or 0) ~= genAtStart
  if not M._analysisStale then
    M._lastDayCache = M._lastDayCache or {}
    M._lastDayCache[realm] = last
  end
end

-- Items done / in all of the running build; nothing while none runs.
function M.AnalysisProgress()
  local p = M._analysisJob and M._analysisProgress
  if p then return p.done, p.total end
end

-- Kick / drive the background build (one slice per frame). Refresh the open window
-- when a build finishes so the "analyzing..." state is replaced with real data.
function M.EnsureAnalysis()
  if M._importJob then return end                          -- foreign import is writing the
                                                           -- store: no pairs() walks now
  if M._pruneWaiting then return end                       -- the archive clean-up goes first
                                                           -- (Data.lua M.Prune), then this
  if M._analysisJob then return end                        -- already building
  if M._analysis and not M._analysisStale then return end  -- fresh, nothing to do
  M._analysisJob = coroutine.create(runAnalysis)
  if not M._analysisFrame then
    local fr = CreateFrame("Frame")
    fr:SetScript("OnUpdate", function()
      local job = M._analysisJob
      if not job then fr:Hide(); return end
      if M.Working and M.Working() then return end   -- a scan is being stored: its frames first
      local P, clock = M.perf, rawget(_G, "debugprofilestop")
      local t0 = P and clock and clock()
      local ok, err = coroutine.resume(job)
      if t0 then P.runMs = P.runMs + (clock() - t0) end
      if not ok then
        M._analysisJob = nil; fr:Hide()
        if M.Print then M.Print("analysis error: " .. tostring(err)) end
        -- the window left its redraw to this run (UI.lua): once, a redraw asks for the next
        local gen = M._analysisGen or 0
        if M._analysisErrGen ~= gen then
          M._analysisErrGen = gen
          M.Fire("DATA_CHANGED", "analysis", true)
        end
      elseif coroutine.status(job) == "dead" then
        M._analysisJob = nil; fr:Hide()
        if P then P.runs = P.runs + 1 end
        if M.FireAPIEvent then M.FireAPIEvent("ANALYSIS_COMPLETE", {}) end
        M.Fire("DATA_CHANGED", "analysis", true)
        -- data changed while building: catch up with ONE deferred rebuild. The
        -- delay batches rapid sync merges instead of rebuilding per message.
        -- Only where somebody looks at the result (the window, or the AH where
        -- it opens next): out in the world the stale lists wait for the next
        -- reader instead of rebuilding behind every sync burst.
        if M._analysisStale and (M.Wants("analysis") or M.AHOpen) then
          C_Timer.After(2, function() if M.EnsureAnalysis then M.EnsureAnalysis() end end)
        end
      end
    end)
    M._analysisFrame = fr
  end
  M._analysisFrame:Show()
end

-- ===== Ranking (whole archive) ==============================================
function M.RankAll()
  M.EnsureAnalysis()                    -- rebuilds in the background when stale
  if M._analysis then return M._analysis.ranked end
  return {}                             -- empty only until the very first build lands
end

-- Every item with scan data on this realm, for the Watchlist tab's "all items"
-- browse view: served from the same background analysis cache as RankAll.
function M.BrowseAll()
  M.EnsureAnalysis()
  if M._analysis then return M._analysis.all or {} end
  return {}
end

-- ===== Watchlist (account-wide, shared across all your characters) ==========
function M.IsWatched(key)
  return (M.db and M.db.watch and M.db.watch[tostring(key)]) == true
end

function M.ToggleWatch(key)
  key = tostring(key)
  if not M.db then return false end
  M.db.watch = M.db.watch or {}
  M.db.config = M.db.config or {}
  local rem = M.db.config.watchRemoved or {}
  M.db.config.watchRemoved = rem
  for i = #rem, 1, -1 do if rem[i] == key then table.remove(rem, i) end end -- de-dupe
  if M.db.watch[key] then
    M.db.watch[key] = nil
    table.insert(rem, 1, key)             -- remember as recently removed (front)
    for i = #rem, 21, -1 do rem[i] = nil end
    return false
  else
    M.db.watch[key] = true                -- (re)added -> no longer "removed"
    return true
  end
end

-- Recently removed watchlist items (most recent first), for quick re-adding.
function M.RecentlyRemoved()
  return (M.db and M.db.config and M.db.config.watchRemoved) or {}
end

-- ===== Starter watchlist ====================================================
-- A curated baseline for new installs: consumables, trade goods and flip
-- classics that move on most realms. The names also seed MidasDB.names, so a
-- fresh install shows real item names before its first scan (M.ItemName falls
-- back to that store; the client's own cache catches up on its own).
M.STARTER_WATCH = {
  { 2592, "Wool Cloth" },              { 2772, "Iron Ore" },
  { 2841, "Bronze Bar" },              { 3355, "Wild Steelbloom" },
  { 3356, "Kingsblood" },              { 3387, "Limited Invulnerability Potion" },
  { 3575, "Iron Bar" },                { 3576, "Tin Bar" },
  { 3820, "Stranglekelp" },            { 3821, "Goldthorn" },
  { 3824, "Shadow Oil" },              { 3825, "Elixir of Fortitude" },
  { 3829, "Frost Oil" },               { 3860, "Mithril Bar" },
  { 3864, "Citrine" },                 { 4306, "Silk Cloth" },
  { 4338, "Mageweave Cloth" },         { 4366, "Target Dummy" },
  { 4392, "Advanced Target Dummy" },   { 5267, "Scarlet Kris" },
  { 5633, "Great Rage Potion" },       { 5634, "Free Action Potion" },
  { 6370, "Blackmouth Oil" },          { 7067, "Elemental Earth" },
  { 7068, "Elemental Fire" },          { 7076, "Essence of Earth" },
  { 8393, "Scorpok Pincer" },          { 8394, "Basilisk Brain" },
  { 8396, "Vulture Gizzard" },         { 8838, "Sungrass" },
  { 8839, "Blindweed" },               { 8845, "Ghost Mushroom" },
  { 9088, "Gift of Arthas" },          { 9172, "Invisibility Potion" },
  { 9264, "Elixir of Shadow Power" },  { 10620, "Thorium Ore" },
  { 11176, "Dream Dust" },             { 12359, "Thorium Bar" },
  { 12360, "Arcanite Bar" },           { 12363, "Arcane Crystal" },
  { 12365, "Dense Stone" },            { 12404, "Dense Sharpening Stone" },
  { 12431, "Winterfall E'ko" },        { 12436, "Frostmaul E'ko" },
  { 12811, "Righteous Orb" },          { 12820, "Winterfall Firewater" },
  { 13423, "Stonescale Oil" },         { 13442, "Mighty Rage Potion" },
  { 13444, "Major Mana Potion" },      { 13445, "Elixir of Superior Defense" },
  { 13452, "Elixir of the Mongoose" }, { 13455, "Greater Stoneshield Potion" },
  { 13457, "Greater Fire Protection Potion" },
  { 13458, "Greater Nature Protection Potion" },
  { 13463, "Dreamfoil" },              { 13467, "Icecap" },
  { 13506, "Flask of Petrification" }, { 13510, "Flask of the Titans" },
  { 13759, "Raw Nightfin Snapper" },   { 13931, "Nightfin Soup" },
  { 14047, "Runecloth" },              { 14344, "Large Brilliant Shard" },
  { 14551, "Edgemaster's Handguards" },{ 15062, "Devilsaur Leggings" },
  { 15063, "Devilsaur Gauntlets" },    { 15994, "Thorium Widget" },
  { 16023, "Masterwork Target Dummy" },{ 18262, "Elemental Sharpening Stone" },
  { 19707, "Red Hakkari Bijou" },      { 19708, "Blue Hakkari Bijou" },
  { 19709, "Yellow Hakkari Bijou" },   { 19710, "Orange Hakkari Bijou" },
  { 19711, "Green Hakkari Bijou" },    { 19712, "Purple Hakkari Bijou" },
  { 19713, "Bronze Hakkari Bijou" },   { 19714, "Silver Hakkari Bijou" },
  { 19715, "Gold Hakkari Bijou" },     { 20007, "Mageblood Potion" },
  { 20424, "Sandworm Meat" },          { 20452, "Smoked Desert Dumplings" },
  { 21023, "Dirge's Kickin' Chimaerok Chops" },
  { 184937, "Chronoboon Displacer" },
}

-- Adds the starter set to the watchlist (on=true) or removes exactly the
-- entries it added earlier (on=false) -- the user's own picks always stay.
-- Returns how many items changed. Used by the Settings checkbox and the
-- one-shot first-login seed (Core.lua).
function M.ApplyStarterWatch(on)
  local db = M.db
  if not db then return 0 end
  db.watch = db.watch or {}
  db.config = db.config or {}
  local n = 0
  if on then
    local tag = db.config.starterAdded or {}
    db.config.starterAdded = tag
    db.names = db.names or {}
    local rem = db.config.watchRemoved
    for _, it in ipairs(M.STARTER_WATCH) do
      local id, nm = it[1], it[2]
      local key = tostring(id)
      if not db.names[id] then db.names[id] = nm end
      if not db.watch[key] then
        db.watch[key] = true
        tag[key] = true
        n = n + 1
        if rem then  -- no longer "recently removed" (same de-dupe as ToggleWatch)
          for i = #rem, 1, -1 do if rem[i] == key then table.remove(rem, i) end end
        end
      end
    end
  else
    local tag = db.config.starterAdded
    if tag then
      for key in pairs(tag) do
        if db.watch[key] then db.watch[key] = nil; n = n + 1 end
      end
    end
    db.config.starterAdded = nil
  end
  return n
end

-- ===== Watchlist groups =====================================================
-- config.watchGroups = ordered array of group names; config.watchGroupOf maps
-- itemKey -> group name (absent = ungrouped); config.watchGroupFold remembers
-- folded headers. Account-wide, like the list itself. An item keeps its group
-- assignment even while off the list, so re-adding files it back in.
-- Order: the array order is what the list shows. config.watchGroupSort = "az"
-- keeps it sorted by name (new and renamed groups land in place); nil = manual,
-- set by dragging a chip or header or by the group menu's Move rows.
-- by name, case ignored (strcmputf8i also folds accented and non-Latin letters
-- where the client has it); names that differ only in case stay in a fixed order
local function groupLess(a, b)
  if strcmputf8i then
    local c = strcmputf8i(a, b)
    if c ~= 0 then return c < 0 end
  else
    local la, lb = a:lower(), b:lower()
    if la ~= lb then return la < lb end
  end
  return a < b
end

local function keepGroupOrder(cfg)
  if cfg.watchGroupSort == "az" and cfg.watchGroups then table.sort(cfg.watchGroups, groupLess) end
end

local groupsChecked   -- A-Z applied once per session (groups an older version added)
function M.WatchGroups()
  local cfg = M.db and M.db.config
  if cfg and not groupsChecked then groupsChecked = true; keepGroupOrder(cfg) end
  return (cfg and cfg.watchGroups) or {}
end

function M.WatchGroupSortMode()
  local cfg = M.db and M.db.config
  return (cfg and cfg.watchGroupSort == "az") and "az" or "manual"
end

-- "az" sorts now and keeps it sorted; anything else = manual, the order stays as it is
function M.SetWatchGroupSort(mode)
  local cfg = M.db.config
  if mode == "az" then
    cfg.watchGroupSort = "az"
    keepGroupOrder(cfg)
  else
    cfg.watchGroupSort = nil
  end
end

-- move a group to position `to` (1 = top, clamped to the list). Moving by hand
-- ends the A-Z order: the list keeps what you see. Returns changed, wasAZ.
function M.WatchGroupMove(name, to)
  local cfg = M.db.config
  local gs = cfg.watchGroups or {}
  local from
  for i, g in ipairs(gs) do if g == name then from = i; break end end
  if not from then return false end
  to = math.floor(tonumber(to) or from)
  if to < 1 then to = 1 elseif to > #gs then to = #gs end
  if to == from then return false end
  table.remove(gs, from)
  table.insert(gs, to, name)
  local wasAZ = cfg.watchGroupSort == "az"
  cfg.watchGroupSort = nil
  return true, wasAZ
end

-- items of a group that are on the list right now
function M.WatchGroupCount(name)
  local cfg = M.db and M.db.config
  local of, watch = cfg and cfg.watchGroupOf, M.db and M.db.watch
  if not (of and watch) then return 0 end
  local n = 0
  for k, g in pairs(of) do
    if g == name and watch[k] == true then n = n + 1 end
  end
  return n
end

-- cut to at most n bytes without splitting a multi-byte (e.g. Chinese) character
local function cutUtf8(s, n)
  if #s <= n then return s end
  local b = s:byte(n + 1)
  while n > 0 and b and b >= 128 and b < 192 do n = n - 1; b = s:byte(n + 1) end
  return s:sub(1, n)
end

function M.WatchGroupAdd(name)
  name = name and name:gsub("^%s+", ""):gsub("%s+$", "")
  if not name or name == "" then return false end
  name = cutUtf8(name, 24)
  local cfg = M.db.config
  cfg.watchGroups = cfg.watchGroups or {}
  if #cfg.watchGroups >= 20 then return false end
  for _, g in ipairs(cfg.watchGroups) do
    if g:lower() == name:lower() then return false end
  end
  table.insert(cfg.watchGroups, name)
  keepGroupOrder(cfg)
  return true
end

function M.WatchGroupRename(old, new)
  new = new and new:gsub("^%s+", ""):gsub("%s+$", "")
  if not new or new == "" or new == old then return false end
  new = cutUtf8(new, 24)
  local cfg = M.db.config
  local gs = cfg.watchGroups or {}
  for _, g in ipairs(gs) do if g:lower() == new:lower() then return false end end
  for i, g in ipairs(gs) do
    if g == old then
      gs[i] = new
      if cfg.watchGroupOf then
        for k, v in pairs(cfg.watchGroupOf) do if v == old then cfg.watchGroupOf[k] = new end end
      end
      if cfg.watchGroupFold and cfg.watchGroupFold[old] then
        cfg.watchGroupFold[old] = nil; cfg.watchGroupFold[new] = true
      end
      keepGroupOrder(cfg)
      return true
    end
  end
  return false
end

function M.WatchGroupDelete(name)
  local cfg = M.db.config
  local gs = cfg.watchGroups or {}
  for i, g in ipairs(gs) do
    if g == name then
      table.remove(gs, i)
      if cfg.watchGroupOf then
        for k, v in pairs(cfg.watchGroupOf) do if v == name then cfg.watchGroupOf[k] = nil end end
      end
      if cfg.watchGroupFold then cfg.watchGroupFold[name] = nil end
      return true
    end
  end
  return false
end

-- assign an item to a group (nil = back to ungrouped)
function M.WatchGroupSet(key, group)
  local cfg = M.db.config
  cfg.watchGroupOf = cfg.watchGroupOf or {}
  cfg.watchGroupOf[tostring(key)] = group
end

-- Many items at once (a shopping list), into one group: made when it is
-- missing, found without regard to upper and lower case. An item that sits in
-- a group stays there. Returns how many are new, how many were watched before,
-- and the group's name (nil = none asked for, or no room for one more).
function M.WatchAddAll(keys, group)
  local cfg = M.db.config
  local name
  if type(group) == "string" and group:find("%S") then
    local want = cutUtf8(group:gsub("^%s+", ""), 24):gsub("%s+$", "")
    local function find()
      for _, g in ipairs(cfg.watchGroups or {}) do
        if g:lower() == want:lower() then return g end
      end
    end
    name = find()
    if not name and #keys > 0 and M.WatchGroupAdd(want) then name = find() end
  end
  local added, known = 0, 0
  local of = cfg.watchGroupOf
  for _, key in ipairs(keys) do
    key = tostring(key)
    if M.IsWatched(key) then known = known + 1
    else M.ToggleWatch(key); added = added + 1 end
    if name and not (of and of[key]) then
      M.WatchGroupSet(key, name)
      of = cfg.watchGroupOf
    end
  end
  return added, known, name
end

-- Every watched item with its metrics (m = nil if no data on this realm yet)
function M.RankWatch()
  local out = {}
  local watch = M.db and M.db.watch
  if not watch then return out end
  for key in pairs(watch) do
    local series = M.GetSeries(key)
    out[#out + 1] = { key = key, m = series and M.Metrics(series, key) or nil }
  end
  table.sort(out, function(a, b)
    local as = a.m and a.m.score or -1
    local bs = b.m and b.m.score or -1
    return as > bs
  end)
  return out
end

-- ===== Top Picks today ======================================================
-- Served from the background analysis cache (see runAnalysis). Returns
-- buys, sells, lastScanDay, pending -- pending=true while the first build is running.
function M.TopPicks()
  M.EnsureAnalysis()                    -- rebuilds in the background when stale
  local a = M._analysis
  if a then return a.buys, a.sells, a.last end
  return {}, {}, M.LastScanDay(), true
end
