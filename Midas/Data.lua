-- Midas – Data: own persistent DB (MidasDB) + commit of self-scanned AH data
local ADDON, M = ...

-- Realm store inside MidasDB (create if needed)
local function Store(realm)
  realm = realm or M.RealmKey()
  if M.db.packed then M.NeedMarket(realm) end
  M.db.realms[realm] = M.db.realms[realm] or {}
  return M.db.realms[realm]
end
M.Store = Store

-- Unit buyouts are floor(buyout / count): ammo stacks priced under 1c per unit
-- come out as 0, which every ratio downstream divides by.
local function unitPrice(c)
  if c < 1 then return 1 end
  return c
end

-- ===== Neutral auction houses =================================================
-- Scans and prices seen at a neutral AH (Core.lua M.AtNeutralAH) land in
-- M.db.realms[M.NeutralKey()] - same daily rows (low = MIN, qty = MAX, cur/ts =
-- newest), but no list, alert or sync reads that key; only the big chart's
-- optional "Neutral AH" line shows it (M.NeutralSeries). It also keeps
-- neutral day lows out of the Auctionator/aux import (M.NeutralBlocks): both
-- addons file the neutral AH under the faction's key.
local NEUTRAL_KEEP = 60   -- days

local neutralTimer
local function noteNeutral(id, unit, qty, day, now)
  M._neuGen = (M._neuGen or 0) + 1   -- the lists built on neutral prices are stale
  -- the open window follows after a few seconds, once for a whole scan
  if not neutralTimer and C_Timer then
    neutralTimer = true
    C_Timer.After(4, function() neutralTimer = nil; M.Fire("DATA_CHANGED", "neutral") end)
  end
  local store = Store(M.NeutralKey())
  local key = tostring(id)
  local it = store[key]; if not it then it = {}; store[key] = it end
  local rec = it[day]
  if not rec then
    it[day] = { low = unit, qty = qty or 0, cur = unit, ts = now }
  else
    if unit < rec.low then rec.low = unit end
    if (qty or 0) > (rec.qty or 0) then rec.qty = qty end
    rec.cur, rec.ts = unit, now
  end
end

-- An imported day low that is not below what the neutral AH showed on that day
-- may well be the neutral price itself: it stays out.
function M.NeutralBlocks(key, day, low)
  local ns = M.db and M.db.realms and M.db.realms[M.NeutralKey()]
  if not ns or type(low) ~= "number" then return false end
  local it = ns[tostring(key)]
  if not it then
    local base = tostring(key):match("^%a+:(%d+)")
    it = base and ns[base]
  end
  local rec = it and it[day]
  return (rec and rec.low and low >= rec.low) and true or false
end

-- One item's neutral day rows ({ [day] = { low, qty, cur, ts } }) for the
-- "Neutral AH" line of the big chart (Charts.lua, Settings "Neutral AH line in
-- charts"): this realm's own neutral scans only, nothing shared or downloaded.
-- Plain gear ("g:<id>") falls back to its base item; gear with a random suffix
-- ("gr:") and pets ("p:") stay without - their base rows are another price level.
function M.NeutralSeries(key)
  local ns = M.db and M.db.realms and M.db.realms[M.NeutralKey()]
  if type(ns) ~= "table" or key == nil then return nil end
  local it = ns[tostring(key)]
  if not it then
    local base = tostring(key):match("^g:(%d+)")
    it = base and ns[base]
  end
  if type(it) ~= "table" or next(it) == nil then return nil end
  return it
end

-- The newest price seen at a neutral AH: cur, ts, qty (that day), day, days with
-- a neutral scan; nil without any. For the watchlist's neutral view and the
-- opportunity rows.
function M.NeutralPrice(key)
  local it = M.NeutralSeries(key)
  if not it then return nil end
  local best, days = nil, 0
  for day, r in pairs(it) do
    if type(day) == "number" and (r.cur or 0) > 0 then
      days = days + 1
      if not best or day > best then best = day end
    end
  end
  if not best then return nil end
  local r = it[best]
  return r.cur, r.ts or 0, r.qty or 0, best, days
end

-- how old a neutral price is, in days: "today", "1d", "12d"
function M.NeutralAge(ts)
  local d = math.floor(math.max(0, time() - (ts or 0)) / 86400)
  return d == 0 and "today" or (d .. "d"), d
end

function M.PruneNeutral()
  local ns = M.db and M.db.realms and M.db.realms[M.NeutralKey()]
  if not ns then return end
  local cut = M.GetScanDay() - NEUTRAL_KEEP
  for key, it in pairs(ns) do
    for day in pairs(it) do
      if type(day) ~= "number" or day < cut then it[day] = nil end
    end
    if next(it) == nil then ns[key] = nil end
  end
end

-- ===== Compact stores (1.3.8) ================================================
-- The intraday tails and the offer book are written as one short string per
-- item (base-36 numbers) instead of a table per point: the SavedVariables
-- writer puts every table field on a line of its own, which made the tails the
-- biggest block of the file. New fields, so an older Midas finds nothing it
-- cannot read: MidasDB.intra2 (tails) and MidasDB.book (offer book). The old
-- MidasDB.intra / MidasDB.depth are still read and move over at login
-- (M.MigrateStores, a few hundred items per frame).
local B36 = "0123456789abcdefghijklmnopqrstuvwxyz"
local function enc36(n)
  n = math.floor((tonumber(n) or 0) + 0.5)
  if n <= 0 then return "0" end
  local t = {}
  while n > 0 do
    local d = n % 36
    t[#t + 1] = B36:sub(d + 1, d + 1)
    n = (n - d) / 36
  end
  return string.reverse(table.concat(t))
end
local function dec36(s) return tonumber(s, 36) end
M.Enc36, M.Dec36 = enc36, dec36

-- One item's tail: "<base>|", then the points ascending by ts with ";"
-- between them, each
--   <ts - base>,<low>,<qty>[,w<w0>.<wm>]
-- base = a ts at or before the first point. A scan only appends or replaces
-- the last point and drops the oldest as plain string operations (pushIntra),
-- so a full scan of 15,000 items does not decode and re-encode every tail.
-- w = the 3-hour windows of a run at an unchanged price (heat map); other
-- fields (",b" price bands of the 1.3.8 test builds) are skipped, and they
-- leave a tail as its points are rewritten or age out. Strings without "|"
-- (the first 1.3.8 builds) count each ts from the point before.
local function segOf(e, base)
  local p = enc36((tonumber(e.ts) or base) - base) .. "," .. enc36(e.low or 1) .. "," .. enc36(e.qty or 0)
  if e.w0 and type(e.wm) == "string" and e.wm:find("^[01]+$") then p = p .. ",w" .. enc36(e.w0) .. "." .. e.wm end
  return p
end

-- one point; ts counts from `from` (the base, or the point before)
local function segParse(seg, from)
  local o, lo, q, rest = seg:match("^(%w+),(%w+),(%w+)(.*)$")
  if not o then return nil end
  local low = dec36(lo)
  if not low or low < 1 then low = 1 end     -- a price is at least 1c
  local e = { ts = from + (dec36(o) or 0), low = low, qty = dec36(q) or 0 }
  for v in rest:gmatch(",w([^,]*)") do
    local w0, wm = v:match("^(%w+)%.([01]+)$")
    if w0 then e.w0, e.wm = dec36(w0), wm end
  end
  return e
end

local function decodeIntra(s)
  local list = {}
  local b, body = s:match("^(%w+)|(.*)$")
  local base = b and dec36(b)
  if not base then body = s end
  local prev = 0
  for seg in body:gmatch("[^;]+") do
    local e = segParse(seg, base or prev)
    if e then list[#list + 1] = e; prev = e.ts end
  end
  return list
end

local function encodeIntra(list)
  local base = list[1] and math.floor(tonumber(list[1].ts) or 0) or 0
  local out, prev = {}, base
  for _, e in ipairs(list) do
    local ts = math.floor(tonumber(e.ts) or 0)
    if ts < prev then ts = prev end
    out[#out + 1] = segOf({ ts = ts, low = e.low, qty = e.qty, w0 = e.w0, wm = e.wm }, base)
    prev = ts
  end
  return enc36(base) .. "|" .. table.concat(out, ";")
end
M.DecodeIntra, M.EncodeIntra = decodeIntra, encodeIntra

-- the intraday tail of an item (ascending { ts, low, qty, w0?, wm? }),
-- read only; nil when there is none. Decoded lists are kept per string.
local tailCache, tailCacheN = {}, 0
function M.IntraList(key, rk)
  if key == nil or not M.db then return nil end
  key = tostring(key)
  rk = rk or M.RealmKey()
  local s2 = M.db.intra2 and M.db.intra2[rk]
  local s = s2 and s2[key]
  if type(s) == "string" then
    local ck = rk .. "\1" .. key
    local c = tailCache[ck]
    if c and c.s == s then return c.list end
    if tailCacheN > 6000 then tailCache, tailCacheN = {}, 0 end
    local list = decodeIntra(s)
    if not c then tailCacheN = tailCacheN + 1 end
    tailCache[ck] = { s = s, list = list }
    return list
  end
  local leg = M.db.intra and M.db.intra[rk]
  local t = leg and leg[key]
  return type(t) == "table" and t or nil
end

-- intraday tail (1W chart): last scans per item, own top-level store so the
-- daily rows (and the community sync built on them) stay byte-identical.
-- A repeat of the same low+qty only slides the newest point's ts forward and
-- marks its 3-hour window (heat map).
local INTRA_KEEP, INTRA_MAX = 8 * 86400, 16
local INTRA_REBASE = 20 * 86400        -- a base older than this is renewed

-- the 3-hour windows an unchanged run was scanned in, for the heat map
-- (Heatmap.lua): w0 = the run's first window, wm = "1" scanned / "0" not, one
-- character per window from w0, the newest 56 (7 days) kept
local function markWindow(e, now)
  local w = math.floor(now / 10800)
  if not e.w0 then e.w0, e.wm = math.floor(e.ts / 10800), "1" end
  local off, n = w - e.w0, #e.wm
  if off >= n then
    e.wm = e.wm .. string.rep("0", off - n) .. "1"
    if #e.wm > 56 then
      local cut = #e.wm - 56
      e.wm, e.w0 = e.wm:sub(cut + 1), e.w0 + cut
    end
  end
end

-- a repeat of point e's run at `now` (the chart reads ts only)
local function slide(e, now)
  markWindow(e, now)
  e.ts = now
  return true
end

local function repeats(e, low, qty)
  return e and e.low == low and e.qty == qty
end

-- a decoded tail + an old table tail (not moved yet, or written by an older
-- Midas after a downgrade): the table's points newer than the tail join it
local function joinOld(st, old)
  if type(old) ~= "table" then return st end
  local lastTs = st[#st] and st[#st].ts or -math.huge
  for _, oe in ipairs(old) do
    if type(oe) == "table" and tonumber(oe.ts) and tonumber(oe.low) and oe.ts > lastTs then
      st[#st + 1] = { ts = oe.ts, low = oe.low, qty = oe.qty, w0 = oe.w0, wm = oe.wm }
      lastTs = oe.ts
    end
  end
  return st
end

local function pushIntra(rk, key, low, qty, now)
  M.db.intra2 = M.db.intra2 or {}
  local dst = M.db.intra2[rk]
  if not dst then dst = {}; M.db.intra2[rk] = dst end
  local s = dst[key]
  local leg = M.db.intra and M.db.intra[rk]
  local old = leg and leg[key]
  local bs = type(s) == "string" and s:match("^(%w+)|")
  local base = bs and dec36(bs)
  local icut = now - INTRA_KEEP
  if base and old == nil and now - base <= INTRA_REBASE then
    -- the fast way: only the last point and the oldest ones are touched
    local hp = #bs + 1                          -- the "|"
    local sc = s:match(".*();")                 -- the last ";"
    local p = (sc and sc > hp) and (sc + 1) or (hp + 1)
    local e = segParse(s:sub(p), base)
    -- a clock set back: never before the newest point (the tail stays ascending)
    if e and now < e.ts then now = e.ts end
    if repeats(e, low, qty) and slide(e, now) then
      s = s:sub(1, p - 1) .. segOf(e, base)
    else
      s = s .. ((s:sub(-1) == "|") and "" or ";") .. segOf({ ts = now, low = low, qty = qty }, base)
    end
    -- the oldest points go: older than INTRA_KEEP or past the newest INTRA_MAX
    local n = select(2, s:gsub(";", ";")) + 1
    while s do
      local first = s:match("^%w+|(%w+)")
      local fts = first and (base + (dec36(first) or 0))
      if not fts or not (n > INTRA_MAX or fts < icut) then break end
      local cut = s:find(";", hp + 1, true)
      if cut then s = s:sub(1, hp) .. s:sub(cut + 1); n = n - 1 else s = nil end
    end
    dst[key] = s
    return
  end
  -- the full way: a first point, an old table tail, the older string format
  -- or a base that lies far back (renewed here)
  local st = joinOld((type(s) == "string") and decodeIntra(s) or {}, old)
  if old ~= nil and leg then leg[key] = nil end
  local lp = st[#st]
  if lp and now < lp.ts then now = lp.ts end     -- a clock set back (see above)
  if not (repeats(lp, low, qty) and slide(lp, now)) then
    st[#st + 1] = { ts = now, low = low, qty = qty }
  end
  while st[1] and (st[1].ts < icut or #st > INTRA_MAX) do table.remove(st, 1) end
  dst[key] = st[1] and encodeIntra(st) or nil
end
M._PushIntra = pushIntra   -- for the tests

-- Chart timeframe: config.chartRange ("1" / "7" / "30" / "90" / "all"; unset =
-- all) trims every BIG chart to the last N days before its newest data point
-- (Charts.lua); Net Worth reads the same setting for its reference day.
function M.ChartRangeDays()
  local v = M.db and M.db.config and M.db.config.chartRange
  return tonumber(v)   -- nil for "all" / unset
end

-- Single outliers of an intraday point list (ascending by ts), the server's
-- rule for its intraday prices: a point with a neighbour on each side, both at
-- most 6 h away, goes when it lies below min(neighbours) / FAIR_TRIM (one cheap
-- offer, bought out by the next scan) or above max(neighbours) x FAIR_TRIM (a
-- single spike). Judged against the original neighbours (no cascade); the
-- newest point always stays. Returns a new list (the same one when nothing goes).
local TRIM_GAP = 6 * 3600
function M.IntraTrim(list)
  local n = list and #list or 0
  if n < 3 then return list end
  local f = M.C.FAIR_TRIM or 1.5
  local out, drop = {}, false
  for i = 1, n do
    local e, go = list[i], false
    if i > 1 and i < n then
      local a, c = list[i - 1], list[i + 1]
      if e.ts - a.ts <= TRIM_GAP and c.ts - e.ts <= TRIM_GAP then
        local lo = (a.low < c.low) and a.low or c.low
        local hi = (a.low > c.low) and a.low or c.low
        go = e.low * f < lo or e.low > f * hi
      end
    end
    if go then drop = true else out[#out + 1] = e end
  end
  return drop and out or list
end

-- ===== Price spike repair =====================================================
-- Settings > Advanced > Repair a price spike (Settings.lua): an item, a window
-- (the last 24 hours or 7 days, up to the moment of the cut) and a limit. What
-- the window holds above the limit leaves the item's history:
--   * own scans of the 1W / 1D line (the intraday tail) above the limit;
--   * a day row of a window day whose LOW lies above the limit (every scan of
--     that day was part of the spike);
--   * a day row's newest price (cur) above the limit becomes that day's newest
--     kept scan, else the day's low;
--   * a live price of the window above the limit.
-- Scans after the cut are never touched. Each cut is kept per realm and item,
-- MidasDB.cuts[realm][key] = { { t0, t1, above, at, pts?, rows?, curs?, live? } },
-- with what it removed (Undo puts it back), and it keeps the spike out:
--   * the server's intraday points (Datalink.lua M.ServerIntra) of the window
--     above the limit stay hidden (M.CutFilter);
--   * the guild sync, the price imports (Auctionator, aux, Midas Server) and a
--     shipped import never bring back a day row above the limit of a window
--     day (M.CutBlocksRow), and a synced newest price of the window above it
--     is not taken (M.CutHides).
-- A record is dropped CUT_KEEP after its window (sync: 60 days, server
-- history: 90 days); CUT_MAX per item, the oldest goes.
local CUT_KEEP = 120 * 86400
local CUT_MAX = 8

-- the cuts of one item (list), its realm table and the root; nil without
local function cutsOf(key, rk, make)
  local db = M.db
  if not db or key == nil then return nil end
  local root = db.cuts
  if type(root) ~= "table" then
    if not make then return nil end
    root = {}; db.cuts = root
  end
  rk = rk or M.RealmKey()
  local per = root[rk]
  if type(per) ~= "table" then
    if not make then return nil end
    per = {}; root[rk] = per
  end
  key = tostring(key)
  local list = per[key]
  if type(list) ~= "table" then
    if not make then return nil end
    list = {}; per[key] = list
  end
  return list, per, root
end

local function cutDay(ts) return math.floor((ts - M.C.SCAN_DAY_0) / 86400) end
-- the first day a cut removes rows of: the first day that starts inside the
-- window (a row of a day that began before it holds scans outside the window)
local function cutDay0(t0) return math.ceil((t0 - M.C.SCAN_DAY_0) / 86400) end

-- a usable record (SavedVariables may hold anything)
local function cutOK(c)
  return type(c) == "table" and type(c.t0) == "number" and type(c.t1) == "number"
    and type(c.above) == "number"
end

-- the item's cuts, oldest first (read only; empty table without)
function M.CutsOf(key, rk)
  local list = cutsOf(key, rk)
  return list or {}
end

-- true when a cut of this item hides a price `low` seen at time `ts`
function M.CutHides(key, ts, low, rk)
  if type(ts) ~= "number" or type(low) ~= "number" then return false end
  local list = cutsOf(key, rk)
  if not list then return false end
  for _, c in ipairs(list) do
    if cutOK(c) and ts >= c.t0 and ts <= c.t1 and low > c.above then return true end
  end
  return false
end

-- true when a day row with this low may not (re)enter the archive: the day
-- lies in a cut's window and the low above its limit
function M.CutBlocksRow(key, day, low, rk)
  if type(day) ~= "number" or type(low) ~= "number" then return false end
  local list = cutsOf(key, rk)
  if not list then return false end
  for _, c in ipairs(list) do
    if cutOK(c) and day >= cutDay0(c.t0) and day <= cutDay(c.t1) and low > c.above then return true end
  end
  return false
end

-- a point list ({ ts, low, ... } ascending) without what the item's cuts hide:
-- the same list when nothing goes, nil when nothing stays
function M.CutFilter(key, list, rk)
  if type(list) ~= "table" or not list[1] then return list end
  local cl = cutsOf(key, rk)
  if not (cl and cl[1]) then return list end
  local out, drop = {}, false
  for _, e in ipairs(list) do
    if M.CutHides(key, e.ts, e.low, rk) then drop = true else out[#out + 1] = e end
  end
  if not drop then return list end
  return out[1] and out or nil
end

-- the prices of a window, for the limit control: own scans, the server's
-- points and the day rows of the window days (their low, and their newest
-- price where it differs). Ascending; nil without any.
function M.CutPrices(key, t0, t1)
  if key == nil or not M.db then return nil end
  key = tostring(key)
  local out = {}
  for _, e in ipairs(M.IntraList(key) or {}) do
    if e.ts >= t0 and e.ts <= t1 then out[#out + 1] = e.low end
  end
  for _, e in ipairs((M.ServerIntra and M.ServerIntra(key)) or {}) do
    if e.ts >= t0 and e.ts <= t1 then out[#out + 1] = e.low end
  end
  local d0, d1 = cutDay(t0), cutDay(t1)
  for day, r in pairs(M.GetSeries(key) or {}) do
    if type(day) == "number" and day >= d0 and day <= d1 and type(r) == "table" and type(r.low) == "number" then
      out[#out + 1] = r.low
      if type(r.cur) == "number" and r.cur ~= r.low then out[#out + 1] = r.cur end
    end
  end
  if not out[1] then return nil end
  table.sort(out)
  return out
end

-- what a cut would do, without doing it:
-- { scans, rows, curs, srv, live } = own scans removed, day rows removed,
-- newest prices corrected, server points hidden, live price dropped
function M.CutPlan(key, t0, t1, above)
  local p = { scans = 0, rows = 0, curs = 0, srv = 0, live = false }
  if key == nil or not M.db or type(t0) ~= "number" or type(t1) ~= "number" or type(above) ~= "number" then return p end
  key = tostring(key)
  for _, e in ipairs(M.IntraList(key) or {}) do
    if e.ts >= t0 and e.ts <= t1 and e.low > above then p.scans = p.scans + 1 end
  end
  for _, e in ipairs((M.ServerIntra and M.ServerIntra(key)) or {}) do
    if e.ts >= t0 and e.ts <= t1 and e.low > above then p.srv = p.srv + 1 end
  end
  local d0, d1, w0 = cutDay(t0), cutDay(t1), cutDay0(t0)
  for day, r in pairs(M.GetSeries(key) or {}) do
    if type(day) == "number" and day >= d0 and day <= d1 and type(r) == "table" and type(r.low) == "number" then
      if r.low > above and day >= w0 then p.rows = p.rows + 1
      elseif type(r.cur) == "number" and r.cur > above then p.curs = p.curs + 1 end
    end
  end
  local lv = M.LivePrice and M.LivePrice(key)
  if type(lv) == "table" and type(lv.ts) == "number" and type(lv.p) == "number"
     and lv.ts >= t0 and lv.ts <= t1 and lv.p > above then
    p.live = true
  end
  return p
end

local function copyPoint(e)
  return { ts = e.ts, low = e.low, qty = e.qty, w0 = e.w0, wm = e.wm }
end

-- Cut what the window [t0, t1] holds above `above` (copper) from the item's
-- history and record it. Returns what it did (the fields of M.CutPlan), or
-- nil when the arguments do not make a cut.
function M.CutSpikes(key, t0, t1, above)
  if key == nil or not M.db then return nil end
  t0, t1, above = tonumber(t0), tonumber(t1), tonumber(above)
  if not (t0 and t1 and above) or t0 >= t1 or above < 1 then return nil end
  key = tostring(key)
  local rk = M.RealmKey()
  local c = { t0 = math.floor(t0), t1 = math.ceil(t1), above = math.floor(above), at = time() }
  local done = { scans = 0, rows = 0, curs = 0, srv = 0, live = false }
  -- the server points the record will hide (counted before it exists)
  for _, e in ipairs((M.ServerIntra and M.ServerIntra(key)) or {}) do
    if e.ts >= c.t0 and e.ts <= c.t1 and e.low > c.above then done.srv = done.srv + 1 end
  end
  -- own scans: the compact tail, and an old table tail not moved yet
  local kept, gone = {}, {}
  local tails = M.db.intra2 and M.db.intra2[rk]
  local s = tails and tails[key]
  if type(s) == "string" then
    local st, keep = decodeIntra(s), {}
    for _, e in ipairs(st) do
      if e.ts >= c.t0 and e.ts <= c.t1 and e.low > c.above then gone[#gone + 1] = copyPoint(e)
      else keep[#keep + 1] = e end
    end
    if #keep < #st then tails[key] = keep[1] and encodeIntra(keep) or nil end
    for _, e in ipairs(keep) do kept[#kept + 1] = e end
  end
  local leg = M.db.intra and M.db.intra[rk]
  local lt = leg and leg[key]
  if type(lt) == "table" then
    for i = #lt, 1, -1 do
      local e = lt[i]
      if type(e) == "table" and type(e.ts) == "number" and type(e.low) == "number" then
        if e.ts >= c.t0 and e.ts <= c.t1 and e.low > c.above then
          gone[#gone + 1] = copyPoint(e)
          table.remove(lt, i)
        else
          kept[#kept + 1] = e
        end
      end
    end
    if not lt[1] then leg[key] = nil end
  end
  if gone[1] then
    table.sort(gone, function(a, b) return a.ts < b.ts end)
    c.pts = gone
    done.scans = #gone
  end
  -- day rows of the window days
  local store = Store(rk)
  local it = store[key]
  if type(it) == "table" then
    local d0, d1, w0 = cutDay(c.t0), cutDay(c.t1), cutDay0(c.t0)
    for day, r in pairs(it) do
      if type(day) == "number" and day >= d0 and day <= d1 and type(r) == "table" and type(r.low) == "number" then
        if r.low > c.above and day >= w0 then
          c.rows = c.rows or {}
          c.rows[day] = { low = r.low, qty = r.qty, cur = r.cur, ts = r.ts, quick = r.quick }
          it[day] = nil
          done.rows = done.rows + 1
        elseif type(r.cur) == "number" and r.cur > c.above then
          -- that day's newest kept own scan, else the day's low
          local best
          for _, e in ipairs(kept) do
            if cutDay(e.ts) == day and e.low <= c.above and (not best or e.ts >= best.ts) then best = e end
          end
          local to = best and best.low or r.low
          c.curs = c.curs or {}
          c.curs[day] = { cur = r.cur, ts = r.ts, to = to }
          r.cur = to
          done.curs = done.curs + 1
        end
      end
    end
    if next(it) == nil then store[key] = nil end
  end
  -- a live price of the window
  local ls = M.db.live and M.db.live[rk]
  local lv = ls and ls[key]
  if type(lv) == "table" and type(lv.ts) == "number" and type(lv.p) == "number"
     and lv.ts >= c.t0 and lv.ts <= c.t1 and lv.p > c.above then
    ls[key] = nil
    c.live = true
    done.live = true
  end
  local list = cutsOf(key, rk, true)
  list[#list + 1] = c
  while #list > CUT_MAX do table.remove(list, 1) end
  -- the newest full-scan day only moves when a full-scan row of that day went
  local ldc = M._lastDayCache
  if ldc and ldc[rk] and c.rows then
    for day, r in pairs(c.rows) do
      if day >= ldc[rk] and not r.quick then ldc[rk] = nil; break end
    end
  end
  M.DirtyItems({ key }, "cut")
  M.Print(string.format("%s: removed %d scan%s and %d day%s above %s%s.", M.ItemName and M.ItemName(key) or key,
    done.scans, done.scans == 1 and "" or "s", done.rows, done.rows == 1 and "" or "s", M.MoneyPlain(c.above),
    done.srv > 0 and string.format(", %d server point%s hidden", done.srv, done.srv == 1 and "" or "s") or ""))
  M.Fire("DATA_CHANGED", "prices", true)
  return done
end

-- Undo cut number i of the item: its record goes, what it removed comes back
-- (scans still inside the 1W tail span; day rows merged like an import: low
-- = MIN, qty = MAX; a corrected newest price where no newer price came since).
function M.UndoCut(key, i)
  if key == nil or not M.db then return false end
  key = tostring(key)
  local rk = M.RealmKey()
  local list, per = cutsOf(key, rk)
  local c = list and list[i]
  if c == nil then return false end
  table.remove(list, i)
  if not list[1] then per[key] = nil end
  if not cutOK(c) then return false end
  if type(c.pts) == "table" and c.pts[1] then
    M.db.intra2 = M.db.intra2 or {}
    local dst = M.db.intra2[rk]
    if not dst then dst = {}; M.db.intra2[rk] = dst end
    local st = (type(dst[key]) == "string") and decodeIntra(dst[key]) or {}
    local icut, have = time() - INTRA_KEEP, {}
    for _, e in ipairs(st) do have[e.ts] = true end
    for _, e in ipairs(c.pts) do
      if type(e) == "table" and type(e.ts) == "number" and type(e.low) == "number"
         and e.ts >= icut and not have[e.ts] then
        st[#st + 1] = copyPoint(e)
      end
    end
    table.sort(st, function(a, b) return a.ts < b.ts end)
    while #st > INTRA_MAX do table.remove(st, 1) end
    dst[key] = st[1] and encodeIntra(st) or nil
  end
  local store = Store(rk)
  if type(c.rows) == "table" then
    local it = store[key]
    if not it then it = {}; store[key] = it end
    for day, r in pairs(c.rows) do
      if type(day) == "number" and type(r) == "table" and type(r.low) == "number" then
        local rec = it[day]
        if not rec and M.ColdCovers and M.ColdCovers(key, day, rk) then
          -- months ago: the value of its week was made without it (Archive.lua)
        elseif not rec then
          it[day] = { low = r.low, qty = r.qty or 0, cur = r.cur, ts = r.ts, quick = r.quick }
          -- a full-scan day back: raise the newest one instead of the walk
          local ldc = M._lastDayCache
          if ldc and ldc[rk] and not r.quick and day > ldc[rk] then ldc[rk] = day end
        else
          if r.low < rec.low then rec.low = r.low end
          if (r.qty or 0) > (rec.qty or 0) then rec.qty = r.qty end
        end
      end
    end
    if next(it) == nil then store[key] = nil end
  end
  if type(c.curs) == "table" then
    local it = store[key]
    for day, v in pairs(c.curs) do
      local rec = it and it[day]
      if type(rec) == "table" and type(v) == "table" and rec.ts == v.ts and rec.cur == v.to then rec.cur = v.cur end
    end
  end
  M.DirtyItems({ key }, "undo")
  M.Fire("DATA_CHANGED", "prices", true)
  return true
end

-- at login: records CUT_KEEP past their window go, broken ones too
function M.PruneCuts()
  local root = M.db and M.db.cuts
  if root == nil then return end
  if type(root) ~= "table" then M.db.cuts = nil; return end
  local old = time() - CUT_KEEP
  for rk, per in pairs(root) do
    if type(per) ~= "table" then
      root[rk] = nil
    else
      for key, list in pairs(per) do
        if type(list) == "table" then
          for i = #list, 1, -1 do
            if not cutOK(list[i]) or list[i].t1 < old then table.remove(list, i) end
          end
        end
        if type(list) ~= "table" or not list[1] then per[key] = nil end
      end
      if next(per) == nil then root[rk] = nil end
    end
  end
  if next(root) == nil then M.db.cuts = nil end
end

-- the offer book of one item as stored in MidasDB.book:
--   <auctions>,<listed>,<p1>:<q1>:<n1>,<p2 - p1>:<q2>:<n2>,...
-- (unit prices ascending, each after the first as the step from the one
-- before). flat = { N, p1, q1, n1, ... } as the old table format had it.
local function encodeBook(flat, listed)
  local out, prev = { enc36(flat[1] or 0), enc36(listed or 0) }, 0
  for i = 2, #flat, 3 do
    local p = math.floor((tonumber(flat[i]) or 0) + 0.5)
    out[#out + 1] = enc36(p - prev) .. ":" .. enc36(flat[i + 1]) .. ":" .. enc36(flat[i + 2])
    prev = p
  end
  return table.concat(out, ",")
end

local function decodeBook(s)
  local flat, listed, p, k = {}, nil, 0, 0
  for part in s:gmatch("[^,]+") do
    k = k + 1
    if k == 1 then flat[1] = dec36(part) or 0
    elseif k == 2 then
      listed = dec36(part)
      if listed == 0 then listed = nil end   -- not known (an item on the AH has units)
    else
      local dp, q, n = part:match("^(%w+):(%w+):(%w+)$")
      if dp then
        p = p + (dec36(dp) or 0)
        flat[#flat + 1] = p; flat[#flat + 1] = dec36(q) or 0; flat[#flat + 1] = dec36(n) or 0
      end
    end
  end
  return flat, listed
end
M.EncodeBook, M.DecodeBook = encodeBook, decodeBook

-- the stored book of this realm (MidasDB.book, else until the next full scan
-- the old MidasDB.depth): { ts, market, items = { [id] = string or flat },
-- qty = { [id] = listed } }. A full scan writes tables (no encoding in the
-- frame that commits 15,000 items), the logout packs them into strings
-- (M.CompactBook); an item is read in either form.
local function bookOf(rk)
  rk = rk or M.RealmKey()
  local b = M.db and M.db.book and M.db.book[rk]
  if b and b.items then return b, true end
  local d = M.db and M.db.depth and M.db.depth[rk]
  if d and d.items then return d, false end
  return nil
end
M.BookOf = bookOf

-- flat { N, p1, q1, n1, ... } + listed of one item of the stored book
function M.BookFlat(itemID, rk)
  local b = bookOf(rk)
  local id = tonumber(itemID)
  local v = b and id and b.items[id]
  if type(v) == "string" then return decodeBook(v) end
  if type(v) ~= "table" then return nil end
  return v, b.qty and b.qty[id]
end

-- every book still in tables -> compact strings (PLAYER_LOGOUT, before the
-- client writes the SavedVariables; a /reload counts as a logout)
function M.CompactBook()
  local db = M.db
  if not (db and type(db.book) == "table") then return end
  for _, d in pairs(db.book) do
    if type(d) == "table" and type(d.items) == "table" then
      local q = type(d.qty) == "table" and d.qty or nil
      for id, v in pairs(d.items) do
        if type(v) == "table" then d.items[id] = encodeBook(v, q and q[id]) end
      end
      d.qty = nil
    end
  end
end
do
  local lf = CreateFrame("Frame")
  if M.SafeRegister then M.SafeRegister(lf, "PLAYER_LOGOUT") else lf:RegisterEvent("PLAYER_LOGOUT") end
  lf:SetScript("OnEvent", function() M.CompactBook() end)
end

-- ===== Packed archive (1.4.15) ===============================================
-- The client reads the SavedVariables file as ONE Lua chunk, and a chunk holds at
-- most 262,142 different numbers and strings. Past that the whole file fails to
-- load ("constant table overflow"): the prices, and with them trades, net worth
-- and watchlist. Two busy markets with a few weeks of history get there.
-- So at the logout the three big stores - daily rows (MidasDB.realms), intraday
-- tails (MidasDB.intra2) and offer books (MidasDB.book) - go into the file as a
-- few hundred long strings in MidasDB.packed, and come back as the plain tables at
-- the login. While the game runs nothing else sees a difference. Only a file that
-- gets near the limit is packed (PACK_AT), and it stays packed from then on.
--   MidasDB.packed = { v = 1, realms = { [realmKey] = { blob, ... } },
--     intra2 = { [realmKey] = { blob, ... } }, book = { [realmKey] = { ts = , blob, ... } } }
--   blob = "<entries>;<ts>,<ts>,...#" then "<item key>=<content>#" per item
--   content of a daily store = "<day>,<low>,<qty>[,<n>[,<cur>]][flags];" per row
--   n = the row's ts as its place in the list at the top of the blob, 0 = no ts
--   flags: c = cur is the low, q = quick, v = v is 1
-- A row with anything else in it stays a plain table in its old place. A blob that
-- does not read back in full is left where it is and written again as it was.
-- An older Midas does not know MidasDB.packed: it starts with empty prices and keeps
-- the field, and what it scans meanwhile is merged at the next login with this one.
local PACK_V, PACK_AT, PACK_BLOB = 1, 150000, 50000
local FILE_MAX = 230000              -- above this, packed, the oldest waiting uploads go
local WHOLE_MAX = 2 ^ 53

local function whole(n)
  return type(n) == "number" and n >= 0 and n < WHOLE_MAX and n % 1 == 0
end

-- more than `limit` different numbers and strings in what the file will hold?
function M.ArchiveCrowded(limit, db)
  local seen, n = {}, 0
  local function walk(t)
    for k, v in pairs(t) do
      if not seen[k] then seen[k] = true; n = n + 1 end
      local ty = type(v)
      if ty == "table" then
        if walk(v) then return true end
      elseif (ty == "number" or ty == "string") and v == v and not seen[v] then
        seen[v] = true; n = n + 1
      end
      if n > limit then return true end
    end
    return false
  end
  local over = walk(db or M.db or {}) or (type(MidasUplinkDB) == "table" and walk(MidasUplinkDB)) or false
  return over, n
end

-- collects the items of one store into blobs
local function blobWriter()
  local w = { list = {} }
  local buf, n, size, count, tix, tl = {}, 0, 0, 0, {}, {}
  local fmt = string.format
  local function flush()
    if count > 0 then
      w.list[#w.list + 1] = count .. ";" .. table.concat(tl, ",") .. "#" .. table.concat(buf, "", 1, n)
    end
    n, size, count, tix, tl = 0, 0, 0, {}, {}
  end
  w.flush = flush
  -- one value that is a string already; false = it cannot be packed
  function w.text(key, s)
    if key == "" or type(s) ~= "string" or s:find("[=#]") then return false end
    n = n + 1; buf[n] = key .. "=" .. s .. "#"
    size, count = size + #buf[n], count + 1
    if size >= PACK_BLOB then flush() end
    return true
  end
  -- one item's daily rows; returns what has to stay plain (nil = nothing)
  function w.rows(key, it)
    if type(key) ~= "string" or key == "" or key:find("[=#]") or type(it) ~= "table" then return it end
    local from, sz, rows, odd = n, #key + 2, 0, nil
    n = n + 1; buf[n] = key .. "="
    for day, r in pairs(it) do
      local low, qty, cur, ts, fl, ok = nil, nil, nil, nil, "", type(r) == "table" and whole(day)
      if ok then
        for k, v in pairs(r) do
          if k == "low" then low = v
          elseif k == "qty" then qty = v
          elseif k == "cur" then cur = v
          elseif k == "ts" then ts = v
          elseif k == "quick" and v == true then fl = fl .. "q"
          elseif k == "v" and v == 1 then fl = fl .. "v"
          else ok = false; break end
        end
        -- the usual row without six calls: a million rows wait for this at the logout
        ok = ok and type(low) == "number" and type(qty) == "number" and low % 1 == 0 and qty % 1 == 0
          and low >= 0 and qty >= 0 and low < WHOLE_MAX and qty < WHOLE_MAX
          and (ts == nil or tix[ts] or whole(ts)) and (cur == nil or cur == low or whole(cur))
      end
      local s
      if not ok then
        odd = odd or {}
        odd[day] = r
      elseif ts or cur then                  -- an import can know a price without its time
        local i = ts and tix[ts] or 0
        if ts and i == 0 then i = #tl + 1; tl[i] = fmt("%.0f", ts); tix[ts] = i end
        if cur == low then s = fmt("%.0f,%.0f,%.0f,%dc%s;", day, low, qty, i, fl)
        elseif cur then s = fmt("%.0f,%.0f,%.0f,%d,%.0f%s;", day, low, qty, i, cur, fl)
        else s = fmt("%.0f,%.0f,%.0f,%d%s;", day, low, qty, i, fl) end
      else
        s = fmt("%.0f,%.0f,%.0f%s;", day, low, qty, fl)
      end
      if s then
        n = n + 1; buf[n] = s
        sz, rows = sz + #s, rows + 1
      end
    end
    if odd and rows == 0 then n = from; return odd end
    n = n + 1; buf[n] = "#"
    size, count = size + sz, count + rows
    if rows == 0 then count = count + 1 end       -- an item without a day counts as one entry
    if size >= PACK_BLOB then flush() end
    return odd
  end
  return w
end

-- the content of one item of a daily store -> { [day] = row }, number of rows
local function readRows(content, tl)
  local it, rows = {}, 0
  for day, low, qty, i, cur, fl in content:gmatch("(%d+),(%d+),(%d+),?(%d*),?(%d*)(%a*);") do
    local r = { low = tonumber(low), qty = tonumber(qty) }
    if i ~= "" then
      if i ~= "0" then r.ts = assert(tl[tonumber(i)], "no time") end
      if cur ~= "" then r.cur = tonumber(cur) end
    end
    if fl ~= "" then
      if fl:find("c", 1, true) then r.cur = r.low end
      if fl:find("q", 1, true) then r.quick = true end
      if fl:find("v", 1, true) then r.v = 1 end
    end
    it[tonumber(day)] = r
    rows = rows + 1
  end
  return it, rows
end

-- one blob -> { key, content, key, content, ... }; an error when it is not complete
local function readBlob(b, daily)
  local count, head, body = b:match("^(%d+);([%d,]*)#(.*)$")
  assert(count, "no head")
  local tl, out, n, got = {}, {}, 0, 0
  for t in head:gmatch("%d+") do tl[#tl + 1] = tonumber(t) end
  for key, content in body:gmatch("([^=#]+)=([^#]*)#") do
    if daily then
      local it, rows = readRows(content, tl)
      got = got + (rows == 0 and 1 or rows)
      content = it
    else
      got = got + 1
    end
    out[n + 1], out[n + 2] = key, content
    n = n + 2
  end
  assert(got == tonumber(count), "incomplete")
  return out
end

-- daily rows an older Midas wrote meanwhile: lowest low, highest qty, newest price
local function mergeRows(dst, it)
  for day, v in pairs(it) do
    local r = dst[day]
    if type(r) ~= "table" then
      dst[day] = v
    else
      if v.low and (not r.low or v.low < r.low) then r.low = v.low end
      if (v.qty or 0) > (r.qty or 0) then r.qty = v.qty end
      if (v.ts or 0) > (r.ts or 0) then r.cur, r.ts = v.cur or r.cur, v.ts
      elseif r.cur == nil then r.cur = v.cur end
      if not v.quick then r.quick = nil end
      if not v.v then r.v = nil end
    end
  end
end

-- the format, for the older prices (Archive.lua)
M.Blob = { writer = blobWriter, read = readBlob, rows = readRows, merge = mergeRows }

local PUT = {
  realms = function(db, rk, key, it)
    local s = db.realms[rk]; if type(s) ~= "table" then s = {}; db.realms[rk] = s end
    if type(s[key]) == "table" then mergeRows(s[key], it) else s[key] = it end
  end,
  intra2 = function(db, rk, key, tail)
    local s = db.intra2[rk]; if type(s) ~= "table" then s = {}; db.intra2[rk] = s end
    local cur = s[key]
    if type(cur) == "string" then
      local st = joinOld(decodeIntra(tail), decodeIntra(cur))
      while st[INTRA_MAX + 1] do table.remove(st, 1) end
      tail = encodeIntra(st)
    end
    s[key] = tail
  end,
  book = function(db, rk, key, v, ts)
    local b = db.book[rk]                    -- a newer full scan has replaced it: nothing to do
    if type(b) ~= "table" or b.ts ~= ts then return end
    if type(b.items) ~= "table" then b.items = {} end
    local id = tonumber(key)
    if id and b.items[id] == nil then b.items[id] = v end
  end,
}

-- MidasDB.packed -> the plain tables (login, before anything reads the prices).
-- Returns the number of blobs that could not be read; they stay in MidasDB.packed.
-- Each blob leaves MidasDB.packed only once its items are in the tables, so an error
-- at any point (the client stops a script that runs too long) loses nothing.
-- only: { [realmKey] = true }, the markets to unpack; nil = all of them. The others
-- stay packed, go into the file again as they are and cost no table until something
-- asks for them (M.NeedMarket).
function M.UnpackArchive(only)
  local db = M.db
  local pk = db and db.packed
  if type(pk) ~= "table" then return 0 end
  M._archivePacked = true                    -- this file stays packed
  if pk.v ~= PACK_V then return 0 end        -- a newer Midas wrote it: carried along
  local left, kept = 0, false
  for store, put in pairs(PUT) do
    if type(db[store]) ~= "table" then db[store] = {} end
    for rk, blobs in pairs(type(pk[store]) == "table" and pk[store] or {}) do
      local now = not only or only[rk]
      if not now then kept = true end
      for i = now and #blobs or 0, 1, -1 do
        local ok = pcall(function()
          local list = readBlob(blobs[i], store == "realms")
          for j = 1, #list, 2 do put(db, rk, list[j], list[j + 1], blobs.ts) end
        end)
        if ok then table.remove(blobs, i) end
      end
      if now then left = left + #blobs end
      if not blobs[1] then pk[store][rk] = nil end
    end
  end
  if left == 0 and not kept then db.packed = nil end
  return left
end

-- A market the login left packed is asked for (its history moves to a renamed
-- realm, the character's faction or realm key changed): it unpacks now, once.
local asked = {}
function M.NeedMarket(rk)
  local db = M.db
  local pk = db and db.packed
  if type(pk) ~= "table" or rk == nil or asked[rk] then return end
  asked[rk] = true
  local has = false
  for store in pairs(PUT) do
    if type(pk[store]) == "table" and pk[store][rk] then has = true end
  end
  if not has then return end
  M.UnpackArchive({ [rk] = true })
  if M._lastDayCache then M._lastDayCache[rk] = nil end
  if M.FoldFutureRows then M.FoldFutureRows(rk) end
end

-- items and daily values of a market that is still packed (0, 0 = it is not)
function M.PackedCount(rk)
  local pk = M.db and M.db.packed
  local list = type(pk) == "table" and type(pk.realms) == "table" and pk.realms[rk]
  local items, rows = 0, 0
  for _, b in ipairs(type(list) == "table" and list or {}) do
    rows = rows + (tonumber(b:match("^%d+")) or 0)
    items = items + select(2, b:gsub("=", ""))
  end
  return items, rows
end

-- The plain tables -> MidasDB.packed (PLAYER_LOGOUT). MidasDB becomes a new top
-- table for the client to write; M.db and its stores stay whole, so whatever else
-- runs at the logout still reads every price. force: pack a small file too (tests).
function M.PackArchive(force)
  local db = M.db
  if type(db) ~= "table" or MidasDB ~= db then return false end
  if type(db.packed) == "table" and db.packed.v ~= PACK_V then return false end
  M.CompactBook()
  if not (force or M._archivePacked or M.ArchiveCrowded(PACK_AT)) then return false end
  local out, pk = {}, { v = PACK_V }
  for k, v in pairs(db) do out[k] = v end
  out.packed = pk
  for store in pairs(PUT) do
    out[store], pk[store] = {}, {}
    for rk, s in pairs(type(db[store]) == "table" and db[store] or {}) do out[store][rk] = s end
    -- blobs the login could not read
    local old = type(db.packed) == "table" and db.packed[store]
    for rk, blobs in pairs(type(old) == "table" and old or {}) do pk[store][rk] = blobs end
  end
  MidasDB = out
  -- blob by blob: what is not in a finished one when an error stops it stays plain
  local stopped
  local ok, err = pcall(function()
    for store in pairs(PUT) do
      for rk, s in pairs(type(db[store]) == "table" and db[store] or {}) do
        local isBook = store == "book"
        local items = s
        if isBook then items = type(s) == "table" and s.items end
        if type(items) == "table" then
          local w, rest = blobWriter(), {}
          local safe, wait, blobs = {}, {}, 0     -- keys in finished blobs / in the open one
          stopped = function()
            local list = pk[store][rk] or {}
            if isBook and list.ts ~= s.ts then list = {} end
            for _, b in ipairs(w.list) do list[#list + 1] = b end
            local plain = {}
            for key, v in pairs(items) do
              if safe[key] then plain[key] = rest[key] else plain[key] = v end
            end
            if isBook then
              list.ts = s.ts
              local b = {}
              for k, v in pairs(s) do b[k] = v end
              b.items = plain
              plain = b
            end
            pk[store][rk], out[store][rk] = list[1] and list or nil, plain
          end
          for key, v in pairs(items) do
            if store == "realms" then
              rest[key] = w.rows(key, v)
            elseif type(key) ~= (isBook and "number" or "string") or tostring(key):find("[=#]")
                or not w.text(tostring(key), v) then
              rest[key] = v
            end
            wait[#wait + 1] = key
            if #w.list > blobs then
              for i = 1, #wait do safe[wait[i]] = true end
              wait, blobs = {}, #w.list
            end
          end
          w.flush()
          local list = w.list
          for _, b in ipairs(pk[store][rk] or {}) do
            if not isBook or pk[store][rk].ts == s.ts then list[#list + 1] = b end
          end
          if isBook then
            list.ts = s.ts
            local b = {}
            for k, v in pairs(s) do b[k] = v end
            b.items = rest
            rest = b
          end
          stopped = nil
          pk[store][rk], out[store][rk] = list[1] and list or nil, rest
        end
      end
    end
  end)
  if not ok and stopped then pcall(stopped) end
  -- the rest of the file: uploads waiting for the companion app can hold 130,000
  -- values of their own. The oldest go first, prepared price histories last.
  local up = MidasUplinkDB
  for _, name in ipairs(type(up) == "table" and { "queue", "pqueue", "history" } or {}) do
    local t = up[name]
    while type(t) == "table" and (name == "history" and next(t) or t[1]) ~= nil and M.ArchiveCrowded(FILE_MAX, out) do
      if name == "history" then
        local old, at
        for k, b in pairs(t) do
          local c = type(b) == "table" and tonumber(b.created) or 0
          if not at or c < at then old, at = k, c end
        end
        t[old] = nil
        if type(up.histDone) == "table" then up.histDone[old] = nil end    -- it is prepared again
      else
        table.remove(t, 1)
      end
    end
  end
  return ok, err
end

-- ===== Saved data that did not load ==========================================
-- MidasGuardDB (saved per character, so in a file of its own) remembers that there
-- was data. Nothing in MidasDB although the guard knows of some = the client
-- could not read Midas.lua. The file is still whole on the disk then, until the next
-- /reload or logout writes the empty tables over it: the player is told right away.
function M.SavedDataLost()
  local g = MidasGuardDB
  return MidasDB == nil and type(g) == "table" and (tonumber(g.at) or 0) > 0
end

function M.GuardSaved()
  if M.db then MidasGuardDB = { at = time(), version = M.version } end
end

-- The login's part. Armed before the unpacking: whatever stops that, the logout still
-- packs, and what is left in MidasDB.packed gets further tries in frames of its own.
-- Unpacked are this character's two markets, its own and the neutral one. The markets of
-- other factions and realms wait until a character of theirs logs in - unless one of
-- the one-time repairs, which walk every market, has not run yet.
function M.LoadArchive()
  M.ArmLogout()
  asked = {}
  if type(M.db.packed) ~= "table" then return end
  local tries = 0
  local c, only = type(M.db.config) == "table" and M.db.config or {}, nil
  if c.gearKeysFolded and c.zeroPriceFix and (not M.MODERN_AH or (c.recipeRowsFixed and c.groupRowsFixed)) then
    only = { [M.RealmKey()] = true, [M.NeutralKey()] = true }
  end
  for rk in pairs(only or {}) do asked[rk] = true end
  local function again()
    if type(M.db.packed) ~= "table" or M.db.packed.v ~= PACK_V then return end
    tries = tries + 1
    local before = M._archiveLeft
    local left = M.UnpackArchive(only)
    if before == 0 and left == 0 then return end
    M.DirtyAnalysis(false, false, "import")
    M.Fire("DATA_CHANGED", "prices", true)
    if left > 0 and tries < 3 then C_Timer.After(1, again)
    elseif left > 0 then
      M.Print("Archive: " .. left .. " blocks of stored prices could not be read. They stay in the file, nothing is deleted.")
    end
  end
  C_Timer.After(1, again)
  M._archiveLeft = nil
  M._archiveLeft = M.UnpackArchive(only)
end

-- called at the login, when every other frame has its events: the last to run at the logout
function M.ArmLogout()
  if M._packFrame then return end
  local fr = CreateFrame("Frame")
  M._packFrame = fr
  fr:RegisterEvent("PLAYER_LOGOUT")
  fr:SetScript("OnEvent", function() M.GuardSaved(); M.PackArchive() end)
end

-- Old tables -> compact strings, a few hundred items per frame (a 50 MB
-- SavedVariables file holds 150,000 tail points; one frame doing them all
-- could hit the client's script time limit). Readers use whichever store
-- holds an item meanwhile.
local MIGRATE_CHUNK = 300
function M.MigrateStores()
  local db = M.db
  if not db then return end
  db.intra2 = db.intra2 or {}
  db.book = db.book or {}
  local function step()
    -- the offer books: one realm per frame
    for rk, d in pairs(db.depth or {}) do
      if type(d) == "table" then
        local nb = db.book[rk]
        if type(d.items) == "table" and not (nb and (tonumber(nb.ts) or 0) >= (tonumber(d.ts) or 0)) then
          -- moved as it is; the logout packs it (M.CompactBook)
          db.book[rk] = { ts = d.ts, market = d.market, items = d.items, qty = d.qty }
        end
      end
      db.depth[rk] = nil
      C_Timer.After(0, step)
      return
    end
    -- the tails: MIGRATE_CHUNK items per frame
    for rk, leg in pairs(db.intra or {}) do
      if type(leg) ~= "table" then
        db.intra[rk] = nil
      else
        local dst = db.intra2[rk]
        if not dst then dst = {}; db.intra2[rk] = dst end
        local n = 0
        for key, list in pairs(leg) do
          if type(list) == "table" then
            -- a compact tail already there (written before a downgrade):
            -- the table's newer points join it
            local cur = dst[key]
            local st = joinOld((type(cur) == "string") and decodeIntra(cur) or {}, list)
            while st[INTRA_MAX + 1] do table.remove(st, 1) end
            if st[1] then dst[key] = encodeIntra(st) end
          end
          leg[key] = nil
          n = n + 1
          if n >= MIGRATE_CHUNK then break end
        end
        if next(leg) == nil then db.intra[rk] = nil end
      end
      C_Timer.After(0, step)
      return
    end
  end
  step()
end

-- A scan that does not look like this faction's auction house: far fewer items
-- than your own scans of today/yesterday hold AND many prices well away from
-- your newest ones. The thresholds match the server's quarantine (SPEC 4):
-- ordinary scans stay at >= 0.92 of the size with at most 40 % such prices,
-- neutral auction house scans came in at 0.57-0.65 with 53-54 %.
local FOREIGN_SIZE, FOREIGN_FACTOR, FOREIGN_SHARE = 0.80, 1.5, 0.45
local FOREIGN_MIN_REF, FOREIGN_MIN_COMMON = 500, 50

function M.LooksForeignScan(acc)
  local store = M.db and M.db.realms and M.db.realms[M.RealmKey()]
  if type(store) ~= "table" or type(acc) ~= "table" then return false end
  local today = M.GetScanDay()
  local size, ref = { [today] = 0, [today - 1] = 0 }, {}
  for key, it in pairs(store) do
    if type(it) == "table" and type(key) == "string" and key:match("^%d+$") then
      local newest
      for d = today - 1, today do
        local rec = it[d]
        -- scanned rows only (a scan time, not a quick scan): imports carry none
        if type(rec) == "table" and rec.ts and not rec.quick then
          size[d] = size[d] + 1
          if rec.cur then newest = rec.cur end
        end
      end
      if newest then ref[key] = newest end
    end
  end
  local refSize = math.max(size[today], size[today - 1])
  if refSize < FOREIGN_MIN_REF then return false end
  local n, common, off = 0, 0, 0
  for itemID, a in pairs(acc) do
    if type(a) == "table" and a.low then
      n = n + 1
      local cur = ref[tostring(itemID)]
      if cur and cur > 0 then
        common = common + 1
        local low = unitPrice(a.low)
        if low >= cur * FOREIGN_FACTOR or cur >= low * FOREIGN_FACTOR then off = off + 1 end
      end
    end
  end
  return n < refSize * FOREIGN_SIZE and common >= FOREIGN_MIN_COMMON and off > common * FOREIGN_SHARE
end

-- Commit a scan snapshot {itemID = {low=copper, qty=n}} into MidasDB.
-- One bucket per scan day; idempotent merge (low = MIN, qty = MAX). Each record
-- also carries cur (latest scan price, last-write-wins) and ts (scan timestamp,
-- the tie-breaker that keeps cur consistent across community sync). Rows the
-- scan actually changed are handed to Comm.lua for broadcasting.
-- A scan at a neutral AH is stored apart and touches nothing else.
-- opts.noDepth: a price scan (ScannerModern.lua) - every item's cheapest unit
-- price and units, but no single auctions. Rows, newest scan day and sync as
-- for a full scan; the offer book stays as the last snapshot left it.
-- opts.note: text appended to the chat line.
-- Returns true when the scan went into this market's archive.
function M.CommitScan(acc, opts)
  if not M.db or type(acc) ~= "table" then return end
  local noDepth = opts and opts.noDepth and true or false
  local neutral = M.ScanFromNeutralAH()
  local foreign = not neutral and M.LooksForeignScan(acc)
  if foreign then
    -- the zone and the auctioneer said "faction AH", the scan says otherwise:
    -- keep it apart, and the rest of this visit with it
    neutral = true
    M._visitNeutral = true
    if M.AHOpen then M._ahNeutral = true end
  end
  if neutral then
    local day, now, items = M.GetScanDay(), time(), 0
    for itemID, a in pairs(acc) do
      if a.low then items = items + 1; noteNeutral(itemID, unitPrice(a.low), a.qty, day, now) end
    end
    if foreign then
      M.Print(string.format("This scan does not look like your %s auction house (%d items, many prices unlike your last scans) - stored apart like a neutral auction house scan. If this was your faction's auction house, please type /midas market here and post the lines in #bug-reports.",
        UnitFactionGroup("player") or "faction", items))
    else
      M.Print(string.format("Neutral auction house scan stored apart: %d items, day %s - your %s prices stay as they were.",
        items, M.DayLabel(day), UnitFactionGroup("player") or "faction"))
    end
    return
  end
  local day = M.GetScanDay()
  local now = time()
  local store = Store()
  local rk = M.RealmKey()
  M.db.names = M.db.names or {}
  local names = M.db.names
  local items, changed = 0, {}
  for itemID, a in pairs(acc) do
    -- remember scanned names for the Charts search - but never for weapons and
    -- armor (class 2/4): their auction names carry a RANDOM suffix ("of the
    -- Whale"), and the gr:-keyed chart titles would append their own on top.
    -- (M.IsGearItem: the modern client has no global GetItemInfoInstant - asked
    -- through it, every gear name was stored there and "Ritual Belt of Holy
    -- Wrath of Intellect" came out)
    if a.name and a.name ~= "" and not names[itemID] then
      if not M.IsGearItem(itemID) then names[itemID] = a.name end
    end
    if a.low then
      items = items + 1
      local key = tostring(itemID)
      local low = unitPrice(a.low)
      local it = store[key]; if not it then it = {}; store[key] = it end
      pushIntra(rk, key, low, a.qty or 0, now)
      local rec = it[day]
      if not rec then
        it[day] = { low = low, qty = a.qty or 0, cur = low, ts = now }
        changed[#changed + 1] = { id = itemID, low = low, qty = a.qty or 0, cur = low }
      else
        local ch = false
        if low < rec.low then rec.low = low; ch = true end
        if (a.qty or 0) > (rec.qty or 0) then rec.qty = a.qty; ch = true end
        if rec.cur ~= low then rec.cur = low; ch = true end -- latest scan wins
        -- a quick-scan row of today is a full-scan row now (and may be shared)
        if rec.quick then rec.quick = nil; ch = true end
        rec.ts = now
        if ch then changed[#changed + 1] = { id = itemID, low = rec.low, qty = rec.qty, cur = rec.cur } end
      end
    end
  end
  -- onboarding milestones count DAYS with at least one own scan - ten scans on
  -- one day are one step, not ten (UI.lua OB_STAGES). lastIngest still holds
  -- the PREVIOUS own scan right here, so it hands us the new-day test for
  -- free. The next onboarding card goes out with SCAN_COMMITTED (bus, UI.lua),
  -- shortly delayed there so the scan-stored chat line and the dock re-fill
  -- land first.
  local newDay = false
  if items > 0 then
    local prev = M.db.config.lastIngest
    if not prev or math.floor((prev - M.C.SCAN_DAY_0) / 86400) ~= day then
      M.db.config.scanDays = (M.db.config.scanDays or 0) + 1
      newDay = true
    end
  end
  M.db.config.lastIngest = now
  -- the rows of a price scan stay readable until the next full scan (API.lua
  -- GetLastScanRows, Datalink.lua); a full scan has its offer book for that
  M._lastScanRows = noDepth and { ts = now, market = M.MarketInfo(), acc = acc } or nil
  -- a full scan is newer than every price the AH showed before it
  if M.db.live then M.db.live[rk] = nil end
  if not noDepth then M.CommitDepth(acc, now) end
  -- today is a full-scan day now: raise the cached newest day instead of
  -- dropping it (the next reader would walk the whole archive for it)
  local ldc = M._lastDayCache
  if items > 0 and ldc and ldc[rk] and day > ldc[rk] then ldc[rk] = day end
  -- every item again: thousands of rows changed and the realm's live prices went
  M.DirtyAnalysis(items == 0 or (ldc and ldc[rk]) ~= nil, false, "scan")
  M.Print(string.format("%s stored: %d items, day %s.%s", noDepth and "Price scan" or "Full scan",
    items, M.DayLabel(day), (opts and opts.note) or ""))
  if M.CheckAlerts then M.CheckAlerts() end
  -- the sell helper at the AH ranks bags by these prices: re-fill it in place
  M.Fire("SCAN_COMMITTED", noDepth and "price" or "full", day, items, newDay)
  if M.OnScanCommitted then M.OnScanCommitted(day, changed, now) end
  -- depth = false: a price scan, the offer book is still the last snapshot's
  if M.FireAPIEvent then M.FireAPIEvent("SCAN_COMPLETE", { day = day, items = items, ts = now, market = M.MarketInfo(), depth = not noDepth }) end
  M.Fire("DATA_CHANGED", "prices", true)
  return true
end

-- Commit a quick scan (ScannerModern: only YOUR items, while the full snapshot
-- is slow or on cooldown) {itemID = {low, qty}}. The items it found get today's
-- daily row just like a full scan's - charts, Fair price, alerts and the 1W
-- intraday line all see them. A row only a quick scan wrote carries quick =
-- true: it never moves the newest scan day (M.LastScanDay), so every item the
-- quick scan did not reach counts as "not scanned" instead of "not listed", and
-- the community sync never offers it (a peer's newest day would jump the same
-- way). The next full scan - own or synced - of that day drops the mark.
-- Returns the number of items stored.
function M.CommitQuick(acc)
  if not M.db or type(acc) ~= "table" then return 0 end
  local day, now, items = M.GetScanDay(), time(), 0
  if M.ScanFromNeutralAH() then
    for itemID, a in pairs(acc) do
      if a.low then items = items + 1; noteNeutral(itemID, unitPrice(a.low), a.qty, day, now) end
    end
    return items
  end
  local store = Store()
  local rk = M.RealmKey()
  local touched = {}
  for itemID, a in pairs(acc) do
    if type(a) == "table" and type(a.low) == "number" and a.low > 0 then
      items = items + 1
      local key = tostring(itemID)
      touched[#touched + 1] = key
      local low, qty = unitPrice(math.floor(a.low)), a.qty or 0
      local it = store[key]; if not it then it = {}; store[key] = it end
      pushIntra(rk, key, low, qty, now)
      local rec = it[day]
      if not rec then
        it[day] = { low = low, qty = qty, cur = low, ts = now, quick = true }
      else
        -- a full-scan row of today stays one: same merge rules, no mark
        if low < rec.low then rec.low = low end
        if qty > (rec.qty or 0) then rec.qty = qty end
        rec.cur, rec.ts = low, now
      end
    end
  end
  if items == 0 then return 0 end
  M.DirtyItems(touched, "quick", true)   -- quick rows never move the newest scan day, only touch today
  if M.CheckAlerts then M.CheckAlerts() end
  M.Fire("SCAN_COMMITTED", "quick", day, items, false)
  M.Fire("DATA_CHANGED", "prices", true)
  return items
end

-- ===== Live prices ==========================================================
-- What the auction house itself showed after the newest full scan: the default
-- AH's search results and Auctionator's searches and scans (Live.lua). One
-- entry per item, the newest observation wins. Metrics (Logic.lua) takes it as
-- the current price whenever it is newer than the item's newest daily row; the
-- daily archive and the community sync stay scan-only, and the next own full
-- scan replaces every entry (CommitScan clears the realm's table).
-- MidasDB.live[realmKey][key] = { p = unit copper, q = units listed or nil, ts }
local LIVE_KEEP = 3 * 86400   -- older entries are dropped at login
local LIVE_SETTLE = 4         -- seconds of quiet before the whole-archive refresh

function M.LivePrice(key)
  local ls = M.db and M.db.live and M.db.live[M.RealmKey()]
  return ls and ls[tostring(key)] or nil
end

-- The live entry of an item when it is newer than the daily row `rec` of `day`
-- (rows without a timestamp - imports - count from the start of their day).
function M.FreshLive(key, rec, day)
  local e = M.LivePrice(key)
  if not (e and e.ts) then return nil end
  local rts = (rec and rec.ts) or (day and (M.C.SCAN_DAY_0 + day * 86400)) or 0
  if e.ts > rts then return e end
  return nil
end

-- scan day of a timestamp
function M.DayOf(ts)
  return math.floor((ts - M.C.SCAN_DAY_0) / 86400)
end

-- A live price is "listed now" unless a newer scan day went by without the item.
function M.LiveListed(e)
  return (e and e.ts and M.DayOf(e.ts) >= M.LastScanDay()) and true or false
end

local liveTimer, liveKeys = false, {}
local function liveSettled()
  liveTimer = false
  local keys = liveKeys
  liveKeys = {}
  M.DirtyItems(keys, "live", true)   -- live prices stay out of the archive
  if M.CheckAlerts then M.CheckAlerts() end
  M.Fire("DATA_CHANGED", "live", true)
end

-- One observation: cheapest unit buyout the AH shows right now (+ units listed
-- when the source knows them). The item's own numbers update at once; lists,
-- alerts and the open window follow after a few quiet seconds.
function M.ObserveLive(itemID, unit, qty)
  if not M.db or type(unit) ~= "number" or unit <= 0 or unit > 5e9 then return end
  local id = tonumber(itemID)
  if not id then return end
  unit = unitPrice(math.floor(unit))
  if type(qty) ~= "number" or qty < 0 then qty = nil end
  -- the neutral AH's own prices never become the current price
  if M.ScanFromNeutralAH() then noteNeutral(id, unit, qty, M.GetScanDay(), time()); return end
  local rk = M.RealmKey()
  M.db.live = M.db.live or {}
  local ls = M.db.live[rk]; if not ls then ls = {}; M.db.live[rk] = ls end
  local key = tostring(id)
  local old = ls[key]
  if M._mCache and M._mCache.items then M._mCache.items[key] = nil end
  -- the same price again (an Auctionator scan writes thousands): only its
  -- time moves, no new table and no whole-archive refresh
  if old and old.p == unit and old.q == qty then old.ts = time(); M.DirtySoft(key); return end
  ls[key] = { p = unit, q = qty, ts = time() }
  liveKeys[key] = true
  if not liveTimer then
    liveTimer = true
    C_Timer.After(LIVE_SETTLE, liveSettled)
  end
end

function M.PruneLive()
  if not (M.db and M.db.live) then return end
  local cut = time() - LIVE_KEEP
  for rk, ls in pairs(M.db.live) do
    for key, e in pairs(ls) do
      if type(e) ~= "table" or not e.ts or e.ts < cut then ls[key] = nil end
    end
    if next(ls) == nil then M.db.live[rk] = nil end
  end
end

-- ===== Gear with a random suffix =============================================
-- Auctionator files gear with a random suffix under "gr:<id>:<suffix>". On the
-- classic auction house the suffix is its text ("of the Eagle"); on WoW Forever
-- it is a number since the end of November 2026 (the place in Auctionator's
-- suffix list), and the import took those keys as they came: the Charts search
-- listed one row per variant with the bare item name ("Ritual Belt" twenty
-- times), and the history of a variant broke off under its text key. Midas
-- keeps ONE form, the text: the import translates the number (Import.lua), and
-- what is stored under a number moves over once (M.FoldGearKey; the import's
-- frame pump drives it). The list is Auctionator's (Data_Forever/Suffixes.lua,
-- 1-3 and 14-16 carry the same three names); a number beyond it is asked from
-- the loaded Auctionator.
local GEAR_SUFFIX = {
  "of Intellect", "of Spirit", "of Stamina", "of the Owl", "of the Eagle",
  "of the Whale", "of the Bear", "of the Gorilla", "of the Falcon", "of the Boar",
  "of the Wolf", "of the Tiger", "of Agility", "of Intellect", "of Spirit",
  "of Stamina", "of Strength", "of Power", "of Magic", "of Healing",
  "of Defense", "of Regeneration", "of Concentration", "of Eluding", "of Arcane Protection",
  "of Fire Protection", "of Frost Protection", "of Nature Protection", "of Shadow Protection", "of the Sorcerer",
  "of the Elder", "of the Channeler", "of the Physician", "of the Hierophant", "of the Bandit",
  "of the Beast", "of the Champion", "of the Defender", "of the Knight", "of Arcane Wrath",
  "of Fiery Wrath", "of Frozen Wrath", "of Holy Wrath", "of Nature's Wrath", "of Shadow Wrath",
  "of Arcane Resistance", "of Fire Resistance", "of Frost Resistance", "of Nature Resistance", "of Shadow Resistance",
  "of the Monkey", "of the Prophet",
}

-- the text of a suffix number ("5" -> "of the Eagle"), nil when nobody knows it
function M.GearSuffixLabel(n)
  n = tonumber(n)
  if not n then return nil end
  local s = GEAR_SUFFIX[n]
  if not s then
    local A = rawget(_G, "Auctionator")
    local t = type(A) == "table" and type(A.Utilities) == "table" and A.Utilities.SuffixLabels
    s = type(t) == "table" and t[n] or nil
    if type(s) ~= "string" or s == "" then s = nil end
  end
  return s
end

-- "gr:<id>:<number>" -> "gr:<id>:<text>"; every other key, and a number nobody
-- knows, comes back as it is
function M.GearKey(key)
  if type(key) ~= "string" then return key end
  local id, n = key:match("^gr:(%d+):(%d+)$")
  if not id then return key end
  local s = M.GearSuffixLabel(n)
  return s and ("gr:" .. id .. ":" .. s) or key
end

-- A gear name without the suffix it may carry ("Ritual Belt of Holy Wrath" ->
-- "Ritual Belt"). For names remembered from an auction row or a mail, which
-- name the variant that was on sale; M.ItemName appends the suffix of the key.
function M.GearBaseName(name)
  if type(name) ~= "string" then return name end
  local list = M.GearLabels and M.GearLabels() or GEAR_SUFFIX
  for i = 1, #list do
    local s = list[i]
    if #name > #s + 1 and name:sub(-#s - 1) == " " .. s then
      return name:sub(1, -#s - 2)
    end
  end
  return name
end

-- The bonus id behind each suffix number on WoW Forever (Auctionator's
-- SuffixBonusIDs turned round). With it an item link shows the variant - its
-- stats - instead of the bare item.
local GEAR_BONUS = {
  12688, 12689, 12690, 12691, 12718, 12719, 12722, 12723, 12724, 12725,
  12726, 12727, 12728, 12729, 12730, 12731, 12732, 12733, 12734, 12735,
  12736, 12737, 12738, 12739, 12740, 12741, 12742, 12743, 12744, 12745,
  12746, 12747, 12748, 12750, 12751, 12752, 12753, 12754, 12755, 12756,
  12757, 12758, 12759, 12760, 12761, 12963, 12989, 12986, 12987, 12988,
  12721, 12749,
}
local bonusOfLabel   -- suffix text -> bonus id (the first of two same-named ones)

function M.GearBonusID(suffix)
  if suffix == nil then return nil end
  local n = tonumber(suffix)
  if n then return GEAR_BONUS[n] end
  if not bonusOfLabel then
    bonusOfLabel = {}
    for i = 1, #GEAR_SUFFIX do
      if bonusOfLabel[GEAR_SUFFIX[i]] == nil then bonusOfLabel[GEAR_SUFFIX[i]] = GEAR_BONUS[i] end
    end
  end
  return bonusOfLabel[suffix]
end

-- The link the item tooltip of a key is asked with. On the modern client the
-- suffix of a gear key rides along as its bonus id, so the tooltip of "Ritual
-- Belt of the Eagle" shows its stats; everywhere else the plain item.
function M.ItemTipLink(key)
  local id = M.BaseID and M.BaseID(key)
  if not id then return nil end
  if M.MODERN_AH and type(key) == "string" then
    local bonus = M.GearBonusID(key:match("^gr:%d+:(.+)$"))
    if bonus then return "item:" .. id .. string.rep(":", 12) .. "1:" .. bonus end
  end
  return "item:" .. id
end

-- GameTooltip:SetHyperlink for a key; falls back to the plain item when the
-- client turns the link with the bonus id down.
function M.SetTipItem(tooltip, key)
  local id = M.BaseID and M.BaseID(key)
  if not (tooltip and id) then return false end
  local link = M.ItemTipLink(key)
  if link and link ~= "item:" .. id and pcall(tooltip.SetHyperlink, tooltip, link) then return true end
  tooltip:SetHyperlink("item:" .. id)
  return true
end

-- true for the plain key of an item whose suffix variants are in the archive
-- as well. Its row holds the cheapest auction of ANY variant (the scans file
-- every auction of the item under its id); the Charts tab says so next to the
-- name, or the row reads like a variant that lost its suffix.
function M.GearAnyKey(key, realm)
  key = tostring(key)
  if not key:match("^%d+$") then return false end
  if M.IsGearItem(tonumber(key)) == false then return false end
  local store = M.IterItems(realm)
  local pre = "gr:" .. key .. ":"
  local list = M.GearLabels and M.GearLabels() or GEAR_SUFFIX
  for i = 1, #list do
    if store[pre .. list[i]] ~= nil then return true end
  end
  return false
end

-- Move the day rows of store[key] into store[target]: the same lattice as the
-- import and the sync (low = MIN, qty = MAX, the newer cur wins). Must not run
-- inside a pairs() walk over the store - target can be a new key.
function M.FoldGearKey(store, key, target)
  local src = store[key]
  if type(src) ~= "table" or key == target then return false end
  local dst = store[target]
  if type(dst) ~= "table" then
    store[target] = src
  else
    for day, rec in pairs(src) do
      if type(rec) == "table" then
        local d = dst[day]
        if type(d) ~= "table" then
          dst[day] = rec
        else
          -- a row of the own scan may carry its price in low alone (Variants.lua)
          if d.ts and not d.cur then d.cur = d.low end
          local rcur = rec.cur or (rec.ts and rec.low) or nil
          d.v = nil      -- a day two sources know is history to keep
          if rec.low and (not d.low or rec.low < d.low) then d.low = rec.low end
          if (rec.qty or 0) > (d.qty or 0) then d.qty = rec.qty end
          if rec.ts and (not d.ts or rec.ts > d.ts) then d.ts = rec.ts; d.cur = rcur end
        end
      end
    end
  end
  store[key] = nil
  return true
end

-- What points at a number key from outside the archive follows it: watchlist
-- and its groups, price alerts, the recently viewed / recently removed lists,
-- the open chart. Small tables, one frame.
function M.FoldGearRefs()
  local db = M.db
  if not db then return end
  local function map(t)
    if type(t) ~= "table" then return end
    local old
    for k in pairs(t) do
      if M.GearKey(k) ~= k then old = old or {}; old[#old + 1] = k end
    end
    for _, k in ipairs(old or {}) do
      local nk = M.GearKey(k)
      if t[nk] == nil then t[nk] = t[k] end
      t[k] = nil
    end
  end
  local function list(l)
    if type(l) ~= "table" then return end
    local out, seen, changed = {}, {}, false
    for i = 1, #l do
      local k = M.GearKey(l[i])
      if k ~= l[i] then changed = true end
      if not seen[k] then seen[k] = true; out[#out + 1] = k end
    end
    if not changed then return end
    for i = #l, 1, -1 do l[i] = nil end
    for i = 1, #out do l[i] = out[i] end
  end
  local cfg = db.config or {}
  map(db.watch); map(cfg.watchGroupOf)
  if type(db.alerts) == "table" then for _, al in pairs(db.alerts) do map(al) end end
  list(cfg.recentCharts); list(cfg.watchRemoved)
  M.Fire("KEYS_REMAPPED", M.GearKey)
end

-- ===== Recipe items ==========================================================
-- A recipe item (Recipe:, Pattern:, Plans: ...; item class 9). Asked for by its
-- item key, the modern auction house can answer a recipe with the price of the
-- item it teaches (Discord: "Recipe: Flask of Supreme Power" stored at the
-- flask's 29g, a search for its name showed 89g). So the quick scan asks for
-- recipes by name (ScannerModern.lua) and Live.lua leaves recipe rows of
-- item-key searches alone.
local RECIPE_CLASS = (Enum and Enum.ItemClass and Enum.ItemClass.Recipe) or 9
function M.IsRecipeItem(id)
  id = tonumber(id)
  if not id then return false end
  local instant = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
  return (instant and select(6, instant(id))) == RECIPE_CLASS
end

-- 1.3.12, once: the prices the quick scan stored for a recipe before it asked
-- by name. Only a price that IS the taught item's price of the same day (its
-- daily low or newest price, one of its intraday points of that day, its live
-- price) counts as wrong, and only for a recipe a quick scan can have reached:
-- watchlist, price alert, own auction, bags / bank / mail of a character, or
-- a quick row. A wrong low goes back to the row's newest price (cur), a wrong
-- cur back to low, a row with both wrong goes; matching points of the recipe's
-- intraday tail and a matching live price go too. Every other row - quick rows
-- of a price scan or a followed scan included - stays as it is. The stamp is
-- set once the walk is done. Returns the number of prices removed or put right.
function M.RepairRecipeRows()
  local db = M.db
  if not (db and M.MODERN_AH and type(db.realms) == "table") then return 0 end
  db.config = db.config or {}
  if db.config.recipeRowsFixed then return 0 end
  -- what a quick scan can have asked for (ScannerModern M.QuickItemKeys, the
  -- Watchlist / tab button): the watchlist, alerts, what the characters hold
  local held = {}
  for k, v in pairs(db.watch or {}) do if v == true then held[tostring(k)] = true end end
  for _, c in pairs(db.chars or {}) do
    if type(c) == "table" then
      for _, part in ipairs({ "auctions", "bags", "bank", "mail" }) do
        if type(c[part]) == "table" then for k in pairs(c[part]) do held[tostring(k)] = true end end
      end
    end
  end
  local teach
  local changed, items = 0, 0
  for rk, store in pairs(db.realms) do
    if type(store) == "table" then
      local al = db.alerts and db.alerts[rk]
      local tails = db.intra2 and db.intra2[rk]
      local ls = db.live and db.live[rk]
      for key, it in pairs(store) do
        if type(it) == "table" and M.IsRecipeItem(key) then
          local reached = held[key] or (type(al) == "table" and al[key] ~= nil)
          if not reached then
            for _, row in pairs(it) do
              if type(row) == "table" and row.quick then reached = true; break end
            end
          end
          if reached and teach == nil then
            local R = M.Recipes and M.Recipes()
            teach = (R and type(R.teach) == "table" and R.teach) or false
          end
          local rec = reached and teach and teach[tonumber(key)]
          local pkey = rec and rec.item and tostring(rec.item)
          if pkey then
            local prod = type(store[pkey]) == "table" and store[pkey] or nil
            local ptail = tails and type(tails[pkey]) == "string" and decodeIntra(tails[pkey]) or {}
            local plive = ls and type(ls[pkey]) == "table" and ls[pkey].p or nil
            local seen = {}
            -- the taught item's prices of one day
            local function taughtOn(day)
              local s = seen[day]
              if s then return s end
              s = {}
              local pr = prod and prod[day]
              if type(pr) == "table" then
                if pr.low then s[pr.low] = true end
                if pr.cur then s[pr.cur] = true end
              end
              for _, e in ipairs(ptail) do if M.DayOf(e.ts) == day then s[e.low] = true end end
              seen[day] = s
              return s
            end
            local n = 0
            for day, row in pairs(it) do
              if type(row) == "table" and type(day) == "number" then
                local s = taughtOn(day)
                local lowBad, curBad = row.low ~= nil and s[row.low], row.cur ~= nil and s[row.cur]
                if lowBad and (curBad or not row.cur) then it[day] = nil; n = n + 1
                elseif lowBad then row.low = row.cur; n = n + 1
                elseif curBad then row.cur = row.low; n = n + 1 end
              end
            end
            -- the recipe's intraday points with the taught item's price
            local own = tails and type(tails[key]) == "string" and decodeIntra(tails[key])
            if own then
              local keep = {}
              for _, e in ipairs(own) do
                if taughtOn(M.DayOf(e.ts))[e.low] then n = n + 1 else keep[#keep + 1] = e end
              end
              if #keep < #own then tails[key] = keep[1] and encodeIntra(keep) or nil end
            end
            local lv = ls and type(ls[key]) == "table" and ls[key]
            if lv and lv.p and (lv.p == plive or (lv.ts and taughtOn(M.DayOf(lv.ts))[lv.p])) then
              ls[key] = nil; n = n + 1
            end
            if n > 0 then
              changed, items = changed + n, items + 1
              if next(it) == nil then store[key] = nil end
            end
          end
        end
      end
    end
  end
  db.config.recipeRowsFixed = 1
  if changed > 0 then
    M.DirtyAnalysis(false, false, "repair")
    M.Print(string.format("Recipe prices: %d stored prices of %d recipes were the price of the item they teach (an old Quick Scan mix-up) and are corrected.",
      changed, items))
  end
  return changed
end

-- 1.3.15, once on the modern client: prices taken from grouped item-list rows
-- before Live.lua read them as unit prices (2g x18 stored as 11s 11c). They
-- reached the live prices and, through the quick scan, the day rows: a quick
-- row of their own, or - a full or price scan later that day - the low of a
-- full-scan row (low = MIN, the quick mark goes). Every live price goes first
-- (the next look at the AH brings them back). Reference = the item's median
-- low of the other days (+-30 days, at least 3) from full-scan rows only.
-- A quick row below half of it goes. A full-scan row below half of it whose
-- newest price (cur) is not, goes back to cur - only for items a quick scan
-- asks for (watchlist, price alert, auctions / bags / bank / mail of a
-- character): on every item the rule would take thousands of real dips (a
-- classic archive: ~6,000). Intraday points of such a day below half the
-- median go too. Only days since the quick scan exists (1.2.23, 10.11.2026)
-- count. A full-scan row whose low is at most half its newest price enters
-- the median with that newest price. A peer that got such a low earlier can
-- send it again (sync: low = MIN); a guard against that would keep the day's
-- checksums apart and the sync asking for the day forever, so it is accepted.
-- The stamp is set once the walk is done. Returns the number of day rows
-- removed or put right.
local GROUP_FIX_SPAN, GROUP_FIX_MIN = 30, 3
local GROUP_FIX_FROM = 2505   -- scan day of 10.11.2026: the first quick scan (1.2.23)
function M.RepairGroupedRows()
  local db = M.db
  if not (db and M.MODERN_AH and type(db.realms) == "table") then return 0 end
  db.config = db.config or {}
  if db.config.groupRowsFixed then return 0 end
  db.live = nil
  local held = {}
  for k, v in pairs(db.watch or {}) do if v == true then held[tostring(k)] = true end end
  for _, c in pairs(db.chars or {}) do
    if type(c) == "table" then
      for _, part in ipairs({ "auctions", "bags", "bank", "mail" }) do
        if type(c[part]) == "table" then for k in pairs(c[part]) do held[tostring(k)] = true end end
      end
    end
  end
  local fixed = 0
  for rk, store in pairs(db.realms) do
    if type(store) == "table" then
      local tails = db.intra2 and db.intra2[rk]
      local al = db.alerts and db.alerts[rk]
      for key, it in pairs(store) do
        if type(it) == "table" then
          local asked = held[key] or (type(al) == "table" and al[key] ~= nil)
          -- candidates first (cheap): quick rows, and for asked items full-scan
          -- rows whose low is at most half their newest price
          local cand
          for day, row in pairs(it) do
            if type(day) == "number" and day >= GROUP_FIX_FROM and type(row) == "table" and type(row.low) == "number"
                and (row.quick or (asked and type(row.cur) == "number" and row.low * 2 <= row.cur)) then
              cand = cand or {}
              cand[#cand + 1] = day
            end
          end
          if cand then
            local ref = {}   -- full-scan lows: { day, low }
            for d, r in pairs(it) do
              if type(d) == "number" and type(r) == "table" and not r.quick and type(r.low) == "number" then
                ref[#ref + 1] = { d, (type(r.cur) == "number" and r.low * 2 <= r.cur) and r.cur or r.low }
              end
            end
            local cut = {}   -- day -> half the median: the line under which a price was read wrong
            for _, day in ipairs(cand) do
              local row, others = it[day], {}
              for _, e in ipairs(ref) do
                if e[1] ~= day and math.abs(e[1] - day) <= GROUP_FIX_SPAN then others[#others + 1] = e[2] end
              end
              if #others >= GROUP_FIX_MIN then
                table.sort(others)
                local m = #others
                local half = 0.5 * ((m % 2 == 1) and others[(m + 1) / 2] or (others[m / 2] + others[m / 2 + 1]) / 2)
                if row.low < half then
                  if row.quick then
                    it[day] = nil; fixed = fixed + 1; cut[day] = half
                  elseif row.cur >= half then
                    row.low = row.cur; fixed = fixed + 1; cut[day] = half
                  end
                end
              end
            end
            local s = next(cut) and tails and type(tails[key]) == "string" and tails[key]
            if s then
              local keep, list = {}, decodeIntra(s)
              for _, e in ipairs(list) do
                local h = cut[M.DayOf(e.ts)]
                if not (h and e.low < h) then keep[#keep + 1] = e end
              end
              if #keep < #list then tails[key] = keep[1] and encodeIntra(keep) or nil end
            end
            if next(it) == nil then store[key] = nil end
          end
        end
      end
    end
  end
  db.config.groupRowsFixed = 1
  M.DirtyAnalysis(false, false, "repair")
  if M.CheckAlerts then M.CheckAlerts() end   -- alerts fired by a wrong live price re-arm
  if fixed > 0 then
    M.Print(string.format("Prices: put right %d day prices that were read too low from the auction house's item list.", fixed))
  end
  return fixed
end

-- Supply ladder of the NEWEST scan only (no history, keeps the SV small):
-- MidasDB.book[realmKey] = { ts, market, items = { [itemID] = { N, p1, q1, n1,
-- p2, ... } }, qty = { [itemID] = listed } } while the session runs, packed
-- into one string per item at the logout (M.CompactBook, encodeBook above).
-- N = buyout auctions over ALL prices; p = unit buyout (copper, ascending),
-- q = units, n = auctions at that price (cheapest DEPTH_LEVELS prices only);
-- listed = ALL units on the AH. A new scan replaces the whole realm entry, so
-- sold-out items drop out (and an old MidasDB.depth entry of the realm with it).
local DEPTH_LEVELS = 20

-- ===== Price spread by quantity (Charts > Spread) ============================
-- How the units on offer spread over the prices, one entry per item and day:
-- the prices up to which 25, 50, 75 and 95 % of the units with a buyout are
-- listed. The dearest 5 % stay out: one mistyped auction is no spread.
--   MidasDB.spread[realmKey][day] = ";<id>:<p25>,<p50 - p25>,<p75 - p50>,<p95 - p75>;..."
-- (base 36). One string per day and market on purpose: a table entry per item
-- and day would cost several times the memory. The last full scan of a day
-- counts; price scans, quick scans and the neutral auction house write none.
-- The daily rows (and the sync built on them) stay as they are.
local SPREAD_KEEP = 90                 -- days; less when Keep history is shorter
local SPREAD_AT = { 0.25, 0.50, 0.75, 0.95 }

-- the four prices of a ladder: at(i) = price and units of level i (ascending)
local function spreadOf(n, units, at)
  if n < 1 or units <= 0 then return nil end
  local out, k, cum = {}, 1, 0
  for i = 1, n do
    local p, q = at(i)
    cum = cum + q
    while SPREAD_AT[k] and cum >= SPREAD_AT[k] * units - 1e-6 do out[k] = p; k = k + 1 end
  end
  return out[4] and out or nil           -- a cut ladder may not reach 95 %
end

local function spreadSeg(itemID, prices, lv, units)
  local s = spreadOf(#prices, units, function(i) return unitPrice(prices[i]), lv[prices[i]][1] end)
  if not s then return nil end
  return ";" .. enc36(itemID) .. ":" .. enc36(s[1]) .. "," .. enc36(s[2] - s[1]) .. ","
    .. enc36(s[3] - s[2]) .. "," .. enc36(s[4] - s[3])
end

local spreadCache, spreadCacheN = {}, 0
function M.SpreadDrop() spreadCache, spreadCacheN = {}, 0 end

function M.StoreSpread(rk, now, segs)
  local db = M.db
  if type(db.spread) ~= "table" then db.spread = {} end
  local day = M.DayOf(now)
  if segs[1] then
    if type(db.spread[rk]) ~= "table" then db.spread[rk] = {} end
    db.spread[rk][day] = table.concat(segs)
  end
  -- every market of this file: days past the horizon go
  local cut = day - math.min(SPREAD_KEEP, M.KeepDays())
  for r, days in pairs(db.spread) do
    for d in pairs(days) do
      if type(d) ~= "number" or d <= cut then days[d] = nil end
    end
    if next(days) == nil then db.spread[r] = nil end
  end
  M.SpreadDrop()
end

-- The offer book of the newest full scan as a spread: its four prices, the book
-- itself (flat, see M.BookFlat) and all units on offer. nil when the item was
-- not listed or the stored prices end below 95 % of the units.
function M.BookSpread(itemID)
  local flat, listed = M.BookFlat(itemID, M.RealmKey())
  local n = flat and math.floor((#flat - 1) / 3) or 0
  local units = 0
  for i = 1, n do units = units + flat[i * 3] end
  -- a ladder of all DEPTH_LEVELS prices may be cut: measured on all units then
  if n >= DEPTH_LEVELS then units = math.max(units, listed or 0) end
  local q = spreadOf(n, units, function(i) return flat[i * 3 - 1], flat[i * 3] end)
  if not q then return nil end
  return q, flat, units
end

-- { [day] = { p25, p50, p75, p95 } } of one item on this realm (copper), nil
-- without any. A day whose scan came before this store existed reads the offer
-- book, as long as that is still the newest scan. Read only, kept per item.
function M.SpreadDays(itemID)
  local id = tonumber(itemID)
  if not id or not M.db then return nil end
  local rk = M.RealmKey()
  local ck = rk .. "\1" .. id
  local book = bookOf(rk)
  local bts = book and tonumber(book.ts)
  local c = spreadCache[ck]
  if c and c.bts == bts then return c.days end
  local days = {}
  local store = type(M.db.spread) == "table" and M.db.spread[rk]
  local key = ";" .. enc36(id) .. ":"
  for day, s in pairs(type(store) == "table" and store or {}) do
    local _, e = s:find(key, 1, true)
    if e then
      local a, b, d, f = s:match("^(%w+),(%w+),(%w+),(%w+)", e + 1)
      a, b, d, f = a and dec36(a), b and dec36(b), d and dec36(d), f and dec36(f)
      if a and b and d and f then days[day] = { a, a + b, a + b + d, a + b + d + f } end
    end
  end
  local bday = bts and M.DayOf(bts)
  if bday and not days[bday] and not (type(store) == "table" and store[bday]) then
    days[bday] = (M.BookSpread(id))
  end
  if next(days) == nil then days = nil end
  if spreadCacheN >= 200 then spreadCache, spreadCacheN = {}, 0 end
  spreadCache[ck] = { bts = bts, days = days }; spreadCacheN = spreadCacheN + 1
  return days
end

-- { p25, p50, p75, p95 } of the day of the offer book alone, and that day: one
-- day is read instead of up to 90, so a walk over many items can ask for it
function M.SpreadOfBook(itemID)
  local id = tonumber(itemID)
  local book = id and M.db and bookOf(M.RealmKey())
  local bts = book and tonumber(book.ts)
  if not bts then return nil end
  local day = M.DayOf(bts)
  local store = type(M.db.spread) == "table" and M.db.spread[M.RealmKey()]
  local s = type(store) == "table" and store[day]
  if type(s) == "string" then
    local _, e = s:find(";" .. enc36(id) .. ":", 1, true)
    if not e then return nil end
    local a, b, d, f = s:match("^(%w+),(%w+),(%w+),(%w+)", e + 1)
    a, b, d, f = a and dec36(a), b and dec36(b), d and dec36(d), f and dec36(f)
    if not (a and b and d and f) then return nil end
    return { a, a + b, a + b + d, a + b + d + f }, day
  end
  return (M.BookSpread(id)), day
end

function M.CommitDepth(acc, now)
  M.db.book = M.db.book or {}
  local items, qty, spread = {}, {}, {}
  for itemID, a in pairs(acc) do
    if a.lv then
      local prices, total, units = {}, 0, 0
      for p, st in pairs(a.lv) do prices[#prices + 1] = p; total = total + st[2]; units = units + st[1] end
      table.sort(prices)
      spread[#spread + 1] = spreadSeg(itemID, prices, a.lv, units)   -- over ALL prices
      local flat = { total }
      for i = 1, math.min(#prices, DEPTH_LEVELS) do
        local st = a.lv[prices[i]]
        local p, n = unitPrice(prices[i]), #flat
        if n > 1 and flat[n - 2] == p then          -- 0c folded into the 1c level
          flat[n - 1] = flat[n - 1] + st[1]; flat[n] = flat[n] + st[2]
        else
          flat[n + 1] = p; flat[n + 2] = st[1]; flat[n + 3] = st[2]
        end
      end
      items[itemID] = flat
      qty[itemID] = a.qty          -- ALL listed units, not only the stored levels
    end
  end
  -- tables now, strings at the logout (M.CompactBook)
  local rk = M.RealmKey()
  M.db.book[rk] = { ts = now, market = M.MarketInfo(), items = items, qty = qty }
  if M.db.depth then M.db.depth[rk] = nil end
  M.StoreSpread(rk, now, spread)
end

-- Depth of one item on the current realm: levels = { {price, qty, auctions, cum}, ... },
-- plus ts of the scan it comes from and the item's total auction count.
-- nil when the newest scan did not list it.
function M.GetDepth(itemID)
  local d = bookOf()
  local flat, listed = M.BookFlat(itemID)
  if not (d and flat) then return nil end
  local levels, cum = {}, 0
  for i = 2, #flat, 3 do
    cum = cum + flat[i + 1]
    levels[#levels + 1] = { price = flat[i], qty = flat[i + 1], auctions = flat[i + 2], cum = cum }
  end
  -- listed = every unit on the AH (scans before 1.2.3 final: the stored levels only)
  return { ts = d.ts, levels = levels, units = cum, auctions = flat[1], listed = listed or cum }
end

-- The ladder the open AH list shows right now (modern client, Live.lua), one per
-- item, this session only: nothing of it is saved, shared or handed to modules
-- (M.GetDepth and the API stay the newest full scan). byPrice = { [unit] = units },
-- listed = units the list holds, full = false when the AH has more than it sent.
local liveBook = {}   -- [realmKey][itemID] = { ts, levels, units, auctions, listed, more, live }
function M.NoteLiveBook(itemID, byPrice, listed, full)
  if not M.db or M.ScanFromNeutralAH() then return false end
  local id = tonumber(itemID)
  if not id or type(byPrice) ~= "table" then return false end
  local units = {}
  for p, q in pairs(byPrice) do
    local u = unitPrice(math.floor(p))
    units[u] = (units[u] or 0) + q
  end
  local prices = {}
  for p in pairs(units) do prices[#prices + 1] = p end
  if #prices == 0 then return false end
  table.sort(prices)
  local levels, cum = {}, 0
  for i = 1, math.min(#prices, DEPTH_LEVELS) do
    local p = prices[i]
    cum = cum + units[p]
    -- the list names no auction counts: 0 = not known
    levels[i] = { price = p, qty = units[p], auctions = 0, cum = cum }
  end
  local rk = M.RealmKey()
  local lb = liveBook[rk]; if not lb then lb = {}; liveBook[rk] = lb end
  lb[id] = { ts = time(), levels = levels, units = cum, auctions = 0,
             listed = math.max(listed or 0, cum), more = not full, live = true }
  M.Fire("BOOK_LIVE", id)
  return true
end

-- The book to show: the ladder of the open AH list when it is newer than the
-- last full scan's (.live = true), else M.GetDepth.
function M.GetBook(itemID)
  local d = M.GetDepth(itemID)
  local lb = liveBook[M.RealmKey()]
  local l = lb and lb[tonumber(itemID) or 0]
  if not l then return d end
  local b = bookOf()
  if b and (b.ts or 0) > l.ts then return d end
  return l
end

-- A buyout the player just made thins the stored ladder immediately - the
-- snapshot itself is only replaced by the next full scan. Returns true when
-- the bought price level was found and reduced (then the open books refresh).
function M.DepthBuyout(itemID, unit, units)
  if M.AtNeutralAH() then return false end   -- the stored ladder is your own market's
  local d = bookOf()
  local id = tonumber(itemID)
  local flat, listed = M.BookFlat(id)
  if not (d and flat) or not unit then return false end
  local packed = type(d.items[id]) == "string"
  unit = unitPrice(unit)
  for i = 2, #flat, 3 do
    if flat[i] == unit then
      flat[i + 1] = flat[i + 1] - (units or 1)
      flat[i + 2] = flat[i + 2] - 1
      flat[1] = math.max(0, (flat[1] or 1) - 1)
      if listed then listed = math.max(0, listed - (units or 1)) end
      if flat[i + 1] <= 0 or flat[i + 2] <= 0 then
        table.remove(flat, i); table.remove(flat, i); table.remove(flat, i)
      end
      if packed then
        d.items[id] = encodeBook(flat, listed)    -- a decoded copy: pack it back
      elseif d.qty and d.qty[id] then
        d.qty[id] = listed                         -- the table itself was thinned
      end
      return true
    end
  end
  return false
end

-- Merge rows received from other Midas users (Comm.lua). Same lattice rules as
-- CommitScan (low = MIN, qty = MAX) plus last-write-wins for cur via ts, so all
-- clients converge to the same DB regardless of message order or duplicates.
-- fromGuild relaxes the low-ball poison guard. Returns how many records improved.
-- Sync rows trickle in message by message. A changed item's own numbers update
-- at once (its metrics entry is dropped); the whole-archive refresh - ranked
-- lists, craft costs, every other cached item - follows once per burst.
local syncTimer, syncKeys = false, {}
local function syncSettled()
  syncTimer = false
  local keys = syncKeys
  syncKeys = {}
  M.DirtyItems(keys, "sync")   -- MergeSharedRows raised the newest scan day itself
end

function M.MergeSharedRows(day, rows, fromGuild)
  if not M.db or type(rows) ~= "table" then return 0 end
  local store = Store()
  local frac = M.C.SHARE_MIN_FRAC or 0.05
  local improved, moved = 0, false
  local memo = M._mCache and M._mCache.items
  local impCut = M.KeepImportedDays and (M.GetScanDay() - M.KeepImportedDays())
  for i = 1, #rows do
    local r = rows[i]
    local key = tostring(r.id)
    local low, cur = unitPrice(r.low), r.cur and unitPrice(r.cur)
    local it = store[key]
    local ref
    if it then
      ref = it[day]
      if not ref then local nk = next(it); ref = nk and it[nk] end
    end
    -- poison guard: an absurd undercut from outside the guild is dropped;
    -- a day row a spike repair removed (M.CutBlocksRow) does not come back;
    -- a row without a scan time (the other player's import) older than what
    -- the archive keeps of such rows (M.KeepImportedDays) stays out unless it
    -- only adds to a scanned row
    local rec0 = it and it[day]
    if not ((not fromGuild) and ref and ref.low and low < ref.low * frac)
       and not (not rec0 and M.CutBlocksRow(key, day, low))
       and not (not r.ts and impCut and day <= impCut and not (rec0 and rec0.ts)) then
      if not it then it = {}; store[key] = it end
      local rec = it[day]
      if not rec then
        -- a newest price a spike repair hides: the row ends on its low
        if cur and M.CutHides(key, r.ts, cur) then cur = low end
        it[day] = { low = low, qty = r.qty or 0, cur = cur, ts = r.ts }
        improved = improved + 1
        syncKeys[key] = true
        if memo then memo[key] = nil end
      else
        local ch = false
        if low < rec.low then rec.low = low; ch = true end
        if (r.qty or 0) > (rec.qty or 0) then rec.qty = r.qty; ch = true end
        if cur and r.ts and r.ts > (rec.ts or 0) and not M.CutHides(key, r.ts, cur) then
          if rec.cur ~= cur then ch = true end
          rec.cur, rec.ts = cur, r.ts
          -- a newer row time also decides whether a live price is still newer
          -- (M.FreshLive): the item is worked out again even without a change
          moved = true
          if not syncKeys[key] then syncKeys[key] = true; if memo then memo[key] = nil end end
        end
        -- a peer's full scan covered this item on that day: no quick row any more
        if rec.quick then rec.quick = nil; ch = true end
        if ch then
          improved = improved + 1
          syncKeys[key] = true
          if memo then memo[key] = nil end
        end
      end
    end
  end
  if M.perf then M.perf.sync = M.perf.sync + 1 end
  if (improved > 0 or moved) and not syncTimer then
    syncTimer = true
    C_Timer.After(LIVE_SETTLE, syncSettled)
  end
  if improved > 0 then
    -- a newer scan day is known at once, without the walk over the archive
    local ldc = M._lastDayCache
    local rk = M.RealmKey()
    if ldc and ldc[rk] and day > ldc[rk] then ldc[rk] = day end
    -- price alerts also watch synced prices (debounced; sync rows trickle in)
    if M.CheckAlerts and not M._alertCheck then
      M._alertCheck = true
      C_Timer.After(2, function()
        M._alertCheck = nil
        if M.CheckAlerts then M.CheckAlerts() end
      end)
    end
    M.Fire("DATA_CHANGED", "sync")
  end
  return improved
end

-- ===== Price alerts =========================================================
-- MidasDB.alerts[realm][itemKey] = { below = copper, above = copper }, set in
-- the Charts tab. Checked after every own scan and (debounced) sync merge
-- against the newest scan day's price (cur, else low). Each side fires ONCE and
-- re-arms when the price leaves the limit again. The chat line is printed here;
-- the banner and the sound follow PRICE_ALERT (UI.lua, Bus subscribers).
function M.AlertFire(name, cur, limit, isBelow, key)
  local msg = string.format("Midas alert: %s %s %s  (limit %s)", name,
    isBelow and "down at" or "up at", M.MoneyPlain(cur), M.MoneyPlain(limit))
  M.Print(msg)
  M.Fire("PRICE_ALERT", key, cur, limit, isBelow and true or false, name)
end

function M.CheckAlerts()
  local realm = M.RealmKey()
  local al = M.db and M.db.alerts and M.db.alerts[realm]
  if not al or not next(al) then return end
  local store = M.db.realms and M.db.realms[realm]
  if not store then return end
  -- an item missing from the newest scan day has no live price: its last-seen
  -- one must neither fire nor re-arm an alert
  local newest = M.LastScanDay(realm)
  for key, a in pairs(al) do
    local it = store[key]
    local lastDay
    if it then
      for d in pairs(it) do if not lastDay or d > lastDay then lastDay = d end end
    end
    local rec = lastDay and lastDay >= newest and it[lastDay]
    local cur = rec and (rec.cur or rec.low)
    -- a newer price the AH showed since (Live.lua) counts while it is listed
    local lv = M.FreshLive(key, it and lastDay and it[lastDay], lastDay)
    if lv and M.LiveListed(lv) then cur = lv.p end
    if cur then
      local name = (M.ItemName and M.ItemName(key)) or tostring(key)
      -- bTs / aTs: when it fired (the Start page pins only fresh hits)
      if a.below and cur <= a.below then
        if not a.bFired then a.bFired = true; a.bTs = time(); M.AlertFire(name, cur, a.below, true, key) end
      else a.bFired, a.bTs = nil, nil end
      if a.above and cur >= a.above then
        if not a.aFired then a.aFired = true; a.aTs = time(); M.AlertFire(name, cur, a.above, false, key) end
      else a.aFired, a.aTs = nil, nil end
    end
  end
end

-- One-shot merge of a shipped price-data blob (MidasImport.lua) into our archive.
-- Lets us fold in shared scans (e.g. a guildmate's Auctionator export) without
-- touching the SavedVariables by hand. Idempotent (low = MIN, qty = MAX) and
-- guarded by a stamp so it runs exactly once per distinct import.
function M.MergeImport()
  if type(MidasImport) ~= "table" or type(MidasImport.items) ~= "table" then return end
  if not M.db then return end
  M.db.config = M.db.config or {}
  if M.db.config.importStamp == MidasImport.stamp then MidasImport = nil; return end
  local store = Store(MidasImport.realm or M.RealmKey())
  local newItems, rows = 0, 0
  -- days the archive would not keep without a scan stay out (M.KeepImportedDays)
  local cutOf = M.ImportCut
  local minDay = M.GetScanDay() - (M.KeepImportedDays and M.KeepImportedDays() or M.C.PRUNE_DAYS)
  for key, days in pairs(MidasImport.items) do
    if cutOf then minDay = cutOf(key, MidasImport.realm) end
    local it = store[key]
    local fresh = not it
    if fresh then it = {}; store[key] = it; newItems = newItems + 1 end
    for day, lq in pairs(days) do
      local low, qty = lq[1], lq[2] or 0
      if type(low) == "number" and (tonumber(day) or minDay + 1) > minDay then
        low = unitPrice(low)
        local cur = it[day]
        if not cur then
          if not M.CutBlocksRow(key, day, low, MidasImport.realm) then
            it[day] = { low = low, qty = qty }; rows = rows + 1
          end
        else
          if low < cur.low then cur.low = low end
          if qty > (cur.qty or 0) then cur.qty = qty end
        end
      end
    end
    if fresh and next(it) == nil then store[key] = nil; newItems = newItems - 1 end
  end
  M.db.config.importStamp = MidasImport.stamp
  M.DirtyAnalysis(false, false, "import")
  MidasImport = nil   -- free the ~1 MB blob from memory after merging
  M.Print(string.format("Imported shared prices: %d new items, %d day-rows merged.", newItems, rows))
  M.Fire("DATA_CHANGED", "prices", true)
end

-- Day rows of tomorrow without a scan time: server prices filed a day ahead
-- (Datalink.lua priceRows up to 1.4.3, away from UTC). Such a row was the
-- item's newest one until midnight - its day minimum read as the current
-- price, and no scan or live price of today got past it. At every login they
-- move into today's row (low = MIN, qty = MAX, like every import). Rows with a
-- scan time (a guild member's scan in a time zone ahead) stay. Returns how
-- many rows moved.
-- only: one market, when it was unpacked later than the login
function M.FoldFutureRows(only)
  if not (M.db and type(M.db.realms) == "table") then return 0 end
  local today, n = M.GetScanDay(), 0
  local ahead = today + 1
  for rk, store in pairs(M.db.realms) do
    if type(store) == "table" and (only == nil or rk == only) then
      for _, it in pairs(store) do
        local r = type(it) == "table" and it[ahead]
        if type(r) == "table" and not r.ts and type(r.low) == "number" then
          local t = it[today]
          if t == nil then
            it[today] = r
          elseif type(t) == "table" and type(t.low) == "number" then
            if r.low < t.low then t.low = r.low end
            if (r.qty or 0) > (t.qty or 0) then t.qty = r.qty end
          end
          it[ahead] = nil
          n = n + 1
        end
      end
    end
  end
  if n > 0 then M._lastDayCache = nil end
  return n
end

-- One-shot cleanup: drop every daily value before a cutoff day. Used to purge an
-- old, sparse external import (a guildmate's Auctionator history) that polluted the
-- early archive. Stamp-guarded so it runs exactly once per distinct cutoff.
function M.TrimBefore(cutoffDay, stamp)
  if not M.db or type(cutoffDay) ~= "number" then return end
  M.db.config = M.db.config or {}
  if stamp and M.db.config.trimStamp == stamp then return end
  local rows, items = 0, 0
  for _, store in pairs(M.db.realms) do
    for key, it in pairs(store) do
      for day in pairs(it) do
        if type(day) == "number" and day < cutoffDay then it[day] = nil; rows = rows + 1 end
      end
      if next(it) == nil then store[key] = nil; items = items + 1 end
    end
  end
  if stamp then M.db.config.trimStamp = stamp end
  M.DirtyAnalysis(false, false, "trim")
  M.Print(string.format("Trimmed %d old daily values (%d items dropped) before %s.", rows, items, M.DayLabel(cutoffDay)))
  M.Fire("DATA_CHANGED", "prices", true)
end

-- One-shot cleanup: stored 0c unit prices (daily rows and intraday tails) become 1c,
-- the same floor unitPrice() applies to new data. Stamp-guarded.
function M.RepairZeroPrices()
  if not M.db then return 0 end
  M.db.config = M.db.config or {}
  if M.db.config.zeroPriceFix == "20261018" then return 0 end
  M.db.config.zeroPriceFix = "20261018"
  local n = 0
  for _, store in pairs(M.db.realms or {}) do
    for _, it in pairs(store) do
      for _, v in pairs(it) do
        if type(v) == "table" then
          if v.low and v.low < 1 then v.low = 1; n = n + 1 end
          if v.cur and v.cur < 1 then v.cur = 1; n = n + 1 end
        end
      end
    end
  end
  for _, istore in pairs(M.db.intra or {}) do
    for _, st in pairs(istore) do
      for i = 1, #st do
        if st[i].low and st[i].low < 1 then st[i].low = 1; n = n + 1 end
      end
    end
  end
  if n > 0 then M.DirtyAnalysis(false, false, "repair") end
  return n
end

-- One-shot per market (1.3.4): up to 23.11.2026 the server filed RP-PvP realms
-- ("... RP PvP") under PvP, and so did Midas. Server prices loaded since then
-- were wrong in both directions, and the import keeps the lowest price of a
-- day, so a wrong low stays until it is removed:
-- * RP-PvP realms got the prices of the PvP auction house: the last 90 days
--   (what the server hands out) are cleaned - rows no scan wrote (no time) go,
--   and a day low below the day's last scanned price returns to that price;
-- * three PvP markets carried RP-PvP scans (exports before and after the move
--   compared: EU Horde, US Horde, EU Alliance, days 4.-22.11.): there only
--   those days are cleaned, and only lows more than 20% below the day's last
--   scanned price return to it (a normal day keeps its own low).
-- Only where server prices were loaded. The import marks are dropped, so the
-- clean server prices (Datalink.lua: never from a Prices.lua written before
-- the move) and Auctionator / aux rows come back. Returns the values changed.
local SERVER_DAYS = 90
local TAINTED_PVP = { ["EU Horde"] = true, ["US Horde"] = true, ["EU Alliance"] = true }
local function dayOf(y, m, d)
  return math.floor((time({ year = y, month = m, day = d, hour = 12 }) - M.C.SCAN_DAY_0) / 86400)
end
function M.RepairServerPrices()
  if not (M.db and M.RealmRuleset and M.RealmName and M.MODERN_AH) then return 0 end
  local rs = M.RealmRuleset(M.RealmName())
  local from, to, gap
  if rs == "RPPvP" then
    from, to, gap = M.GetScanDay() - SERVER_DAYS, math.huge, 1
  elseif rs == "PvP" then
    local mk = M.MarketInfo and M.MarketInfo()
    if not (mk and TAINTED_PVP[tostring(mk.region) .. " " .. tostring(mk.faction)]) then return 0 end
    from, to, gap = dayOf(2026, 11, 3), dayOf(2026, 11, 23), 1.25
  else
    return 0
  end
  M.db.config = M.db.config or {}
  local cfg, rk = M.db.config, M.RealmKey()
  cfg.srvFix = cfg.srvFix or {}
  if cfg.srvFix[rk] then return 0 end
  cfg.srvFix[rk] = 1
  local imp = cfg.impSrc
  local srv = type(imp) == "table" and type(imp["Midas Server"]) == "table" and imp["Midas Server"][rk]
  local store = M.db.realms and M.db.realms[rk]
  if not srv or type(store) ~= "table" then return 0 end
  local n = 0
  for key, it in pairs(store) do
    for day, rec in pairs(it) do
      if type(day) == "number" and day >= from and day <= to and type(rec) == "table" then
        if not rec.ts then
          it[day] = nil; n = n + 1
        elseif rec.cur and rec.low and rec.low * gap < rec.cur then
          rec.low = rec.cur; n = n + 1
        end
      end
    end
    if next(it) == nil then store[key] = nil end
  end
  for _, per in pairs(imp) do
    if type(per) == "table" then per[rk] = nil end
  end
  if n > 0 then
    if M.DirtyAnalysis then M.DirtyAnalysis(false, false, "repair") end
    M.Print(string.format("Server prices: midasmarket.app mixed RP-PvP and PvP auction houses until 23 November. Cleaned %d daily values of that time - your own scans stay, the corrected prices load again.", n))
  end
  return n
end

-- ===== Archive clean-up (1.4.2) =============================================
-- Every daily value is a table of its own, and the server prices, Auctionator and
-- aux fill up to 90 days per item: a busy market grows past a million of them -
-- memory, a slow login and stutter. The clean-up removes, in every market of
-- M.db.realms (the neutral stores too):
--   (a) each daily value older than M.KeepDays(),
--   (b) each daily value without an own scan (no ts) older than M.KeepImportedDays(),
-- drops items left without a day and counts what stays. It walks the archive a
-- slice per frame on the import pump (Import.lua M.RunArchiveJob): never next to
-- an import or the analysis build, and those wait for it in turn.
-- Rows with a ts count as scans: your own, and a guild mate's scan of the same
-- market that came over the sync (it carries the scan time) - the archive cannot
-- tell them apart and both are observed prices. A synced row without a ts is the
-- other player's import and goes like yours.
-- Side stores keyed by item stay as they are: intraday tails (MidasDB.intra2,
-- 8 days, trimmed on the next scan), the price spread (MidasDB.spread, 90 days,
-- the same), spike repairs (M.PruneCuts), live prices
-- (M.PruneLive), names, watchlist and alerts are the user's or keep their own time.

-- "1,018,000"
function M.CountText(n)
  local s = string.format("%d", math.floor((tonumber(n) or 0) + 0.5))
  local neg, digits = s:match("^(%-?)(%d+)$")
  if not digits then return s end
  local out = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse()
  if out:sub(1, 1) == "," then out = out:sub(2) end
  return neg .. out
end

-- The walk itself (a coroutine body; yields every M.C.PRUNE_CHUNK daily values).
-- res: filled in place - removed, removedImp (of them without a scan), dropped
-- (items left without a day), rows, noScan (what stays, all markets), markets = { [realm] =
-- { rows, noScan, removed } }, keep, keepImp, at.
function M.PruneWalk(res)
  res = res or {}
  local db = M.db
  local keep, keepImp = M.KeepDays(), M.KeepImportedDays()
  local today = M.GetScanDay()
  local cutAll, cutImp = today - keep, today - keepImp
  res.keep, res.keepImp, res.today = keep, keepImp, today
  res.removed, res.removedImp, res.dropped, res.rows, res.noScan = 0, 0, 0, 0, 0
  res.markets = {}
  local chunk = (M.C.PRUNE_CHUNK or 20000)
  local seen = 0
  local realms = {}
  for rk, store in pairs(db.realms or {}) do
    if type(store) == "table" then realms[#realms + 1] = rk end
  end
  for _, rk in ipairs(realms) do
    -- keys of this market in one frame: scans and the sync may add items while
    -- the walk waits for the next frame, and pairs() across that is undefined
    local store = db.realms[rk]
    local keys, n = {}, 0
    if type(store) == "table" then
      for key in pairs(store) do n = n + 1; keys[n] = key end
    end
    local mk = { rows = 0, noScan = 0, removed = 0 }
    res.markets[rk] = mk
    for i = 1, n do
      store = db.realms[rk]
      if type(store) ~= "table" then break end      -- the market went (realm merge)
      local key = keys[i]
      local it = store[key]
      if type(it) == "table" then
        for day, rec in pairs(it) do
          seen = seen + 1
          if type(day) == "number" then
            local scanned = type(rec) == "table" and rec.ts ~= nil
            if day <= cutAll or (day <= cutImp and not scanned) then
              it[day] = nil
              mk.removed = mk.removed + 1
              if not scanned then res.removedImp = res.removedImp + 1 end
            else
              mk.rows = mk.rows + 1
              if not scanned then mk.noScan = mk.noScan + 1 end
            end
          end
        end
        if next(it) == nil then store[key] = nil; res.dropped = res.dropped + 1 end
      end
      if seen >= chunk then seen = 0; coroutine.yield() end
    end
    res.removed = res.removed + mk.removed
    res.rows = res.rows + mk.rows
    res.noScan = res.noScan + mk.noScan
  end
  -- what is older than three months, thinner and packed (Archive.lua)
  if M.TierWalk then M.TierWalk(res) end
  res.at = time()
  return res
end

-- the chat line of a clean-up started by hand
local function pruneSay(res)
  local what = "older than " .. M.KeepLabel(res.keep)
  if res.keepImp < res.keep then
    what = what .. ", prices you did not scan older than " .. M.KeepLabel(res.keepImp)
  end
  local var = res.removedVar or 0
  local did = {}
  if res.removed > var then did[1] = string.format("removed %s prices (%s)", M.CountText(res.removed - var), what) end
  if var > 0 then did[#did + 1] = string.format("removed %s imported prices of gear variants", M.CountText(var)) end
  if (res.moved or 0) > 0 then
    did[#did + 1] = string.format("%s %s older days", M.ThinOld() and "thinned out" or "packed", M.CountText(res.moved))
  end
  if not did[1] then did[1] = "nothing " .. what end
  M.Print(string.format("Archive cleanup: %s. The archive holds %s prices%s.", table.concat(did, ", "), M.CountText(res.rows),
    res.noScan and string.format(", %s of them not your own scans", M.CountText(res.noScan)) or ""))
end

local function pruneDone(res, quiet)
  M._pruneRunning = nil
  M.lastPrune = res   -- the count for the settings row (Settings > Advanced > Archive cleanup)
  if res.removed > 0 or (res.moved or 0) > 0 then
    M.DirtyAnalysis(false, false, "prune")
    M.Fire("DATA_CHANGED", "prices", true)
  end
  -- an analysis asked for while the walk ran starts now
  if M.EnsureAnalysis then M.EnsureAnalysis() end
  if not quiet then pruneSay(res) end
end

-- M.Prune(quiet) -> true when the clean-up runs or waits for its turn, false
-- without data. quiet: no chat line (the run after the login). The result goes
-- to M.lastPrune (this session only). One run at a time; while an import
-- or the analysis build walks the archive it waits.
function M.Prune(quiet)
  if not (M.db and type(M.db.realms) == "table") then return false end
  if M._pruneRunning then
    if not quiet then M.Print("Archive cleanup: already running.") end
    return true
  end
  M._pruneRunning = true
  local function start()
    if not M.db then M._pruneRunning, M._pruneWaiting = nil, nil; return end
    local res = { hand = not quiet or nil }
    local function body() M.PruneWalk(res) end
    local function finish(ok, err)
      if ok then
        pruneDone(res, quiet)
      else
        M._pruneRunning = nil
        M.Print("Archive cleanup error: " .. tostring(err))
      end
    end
    if M.RunArchiveJob then
      if not M.RunArchiveJob(body, finish) then
        -- an import or the analysis walks the archive: try again shortly
        M._pruneWaiting = true
        C_Timer.After(1, start)
        return
      end
      M._pruneWaiting = nil
    else
      -- no pump (Import.lua missing): one go
      M._pruneWaiting = nil
      local co = coroutine.create(body)
      local ok, err = true, nil
      while ok and coroutine.status(co) ~= "dead" do ok, err = coroutine.resume(co) end
      finish(ok, err)
    end
  end
  start()
  return true
end

-- Once per session after the login (Core.lua): waits until the imports of the
-- login are through, then the same clean-up, silently. Only where Settings keep
-- less than the default (Keep history under 2 years, or prices you did not scan
-- kept shorter) - and once a week, when another week of prices got older than
-- three months (Archive.lua M.TierDue). Otherwise nothing walks the archive.
function M.PruneAuto(tries)
  if M._pruneAutoDone or not M.db then return end
  if M.KeepDays() >= (M.C.PRUNE_DAYS or 730) and M.KeepImportedDays() >= M.KeepDays()
     and not (M.TierDue and M.TierDue()) then
    M._pruneAutoDone = true
    return
  end
  tries = tonumber(tries) or 0
  if M._importChain and tries < 150 then
    C_Timer.After(2, function() M.PruneAuto(tries + 1) end)
    return
  end
  M._pruneAutoDone = true
  M.Prune(true)
end

-- Access ---------------------------------------------------------------------
-- {day = {low,qty}} or nil: the days of the last three months (everything the metrics
-- read). M.GetHistory (Archive.lua) adds the older, thinned out ones for a chart.
function M.GetSeries(key, realm)
  local db = M.db
  if not db then return nil end
  realm = realm or M.RealmKey()
  if db.packed then M.NeedMarket(realm) end
  local store = db.realms[realm]
  return store and store[key]
end

function M.IterItems(realm)             -- returns the store table
  local db = M.db
  if not db then return {} end
  realm = realm or M.RealmKey()
  if db.packed then M.NeedMarket(realm) end
  return db.realms[realm] or {}
end

-- highest day in the archive (cached). Quick-scan rows (M.CommitQuick) do not
-- count: a day only a quick scan reached is no scan day for the other items.
function M.LastScanDay(realm)
  realm = realm or M.RealmKey()
  M._lastDayCache = M._lastDayCache or {}
  local cached = M._lastDayCache[realm]
  if cached ~= nil then return cached end
  local last = -1
  for _, it in pairs(M.IterItems(realm)) do
    for day, rec in pairs(it) do
      if day > last and not (type(rec) == "table" and rec.quick) then last = day end
    end
  end
  -- writers that only add rows raise the cached day (CommitScan, MergeSharedRows,
  -- imports, UndoCut); only a writer that removes rows drops it, through
  -- M.DirtyAnalysis or CutSpikes, and the next reader walks the archive again
  M._lastDayCache = M._lastDayCache or {}        -- unpacking the market dropped it
  M._lastDayCache[realm] = last
  return last
end

function M.PrintStatus()
  local realm = M.RealmKey()
  local items, rows = 0, 0
  for _, it in pairs(M.IterItems(realm)) do
    items = items + 1
    for _ in pairs(it) do rows = rows + 1 end
  end
  local last = M.LastScanDay(realm)
  local cold = type(M.db.cold) == "table" and type(M.db.cold.r) == "table" and M.db.cold.r[realm]
  for _, p in pairs(type(cold) == "table" and cold or {}) do rows = rows + (tonumber(p.n) or 0) end
  M.Print(string.format("Realm %s: %d items, %d prices. Last scan day: %s.",
    realm, items, rows, last >= 0 and M.DayLabel(last) or "-"))
  if M.db.config.lastIngest then
    M.Print("Last scan: " .. date("%Y-%m-%d ", M.db.config.lastIngest) .. M.Clock(M.db.config.lastIngest))
  end
end

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function(self)
  self:UnregisterEvent("PLAYER_LOGIN")
  -- one frame later: M.db is created by Core's own PLAYER_LOGIN handler
  C_Timer.After(0, function()
    M.RepairZeroPrices()
    M.PruneLive()
    M.PruneNeutral()
  end)
end)
