-- Midas – Archive: the older a price, the less room it takes
-- A chart over a year has a few hundred pixels for it, and every number Midas works out
-- (Fair, odds, sell speed) reads the last 60 days at most. So the history gets thinner
-- with its age, and what only a long chart reads stays packed:
--   up to 3 months    a value per day, plain tables (MidasDB.realms)
--   up to a year      a value per week, packed
--   older             a value per four weeks, packed, until Keep history ends it
-- A thinned value is the median of its days' lows with the average quantity, filed
-- under the middle of its period. The packed part is never unpacked as a whole, not at
-- the login either: M.GetHistory looks one item up when a chart asks for it.
-- Variants of gear ("of the Eagle") that an import brought in go after 30 days, unless
-- they are on the watchlist or have a price alert.
-- Settings > Advanced > Archive switches both off (config.thinOld = false: a value per
-- day for good, packed all the same; config.keepVariants = "all").
--
--   MidasDB.cold = { v = 1, done = { [realmKey] = stamp },
--     r = { [realmKey] = { [week] = { d = 1 | 7 | 28, n = rows, imp = true?, blob, ... } } } }
--   week = floor(day / 7), a four-week part sits under its first one (a multiple of 4)
--   blob = the format of MidasDB.packed (Data.lua M.Blob); first the plain item ids in
--   rising order, then the other keys in blobs of their own
-- The work is done by the archive clean-up (Data.lua M.PruneWalk), once a week after the
-- login, a slice per frame. An older Midas leaves the field alone.
local ADDON, M = ...

local VER = 1
local DENSE, WEEKLY = 90, 365        -- days with a value per day / per week
local VARIANT_DAYS = 30
local STATS_SPAN = 60                -- what the metrics read before an item's newest day
local GRACE = 7                      -- days between the chat note and the first thinning
local floor, ceil = math.floor, math.ceil

-- ===== settings ==============================================================
local function cfg()
  local c = M.db and M.db.config
  return type(c) == "table" and c or {}
end

function M.ThinOld() return cfg().thinOld ~= false end

-- how long a variant nobody tracks keeps the days no scan of yours brought in
function M.KeepVariantDays()
  local imp = M.KeepImportedDays()
  if cfg().keepVariants == "all" then return imp end
  return math.min(imp, VARIANT_DAYS)
end

local function isVariant(key) return type(key) == "string" and key:sub(1, 3) == "gr:" end

-- on the watchlist or with a price alert: its history is kept (Variants.lua too)
function M.VariantTracked(key, rk)
  local db = M.db
  local al = db.alerts and db.alerts[rk or M.RealmKey()]
  return ((db.watch and db.watch[key]) or (al and al[key])) and true or false
end

-- the first day that stays a plain table: a week moves once all of it is old enough
local function hotFrom()
  return floor((M.GetScanDay() - DENSE) / 7) * 7
end

local function coldOf(rk)
  local c = M.db and M.db.cold
  return type(c) == "table" and c.v == VER and type(c.r) == "table" and c.r[rk] or nil
end

-- A day without a scan at or before this one stays out of an import. Once old prices of
-- the market are packed, the imports bring none of that age again at every login.
function M.ImportCut(key, rk)
  rk = rk or M.RealmKey()
  local today = M.GetScanDay()
  local cut = today - M.KeepImportedDays()
  if isVariant(key) and not M.VariantTracked(key, rk) then cut = today - M.KeepVariantDays() end
  if coldOf(rk) and cut < hotFrom() - 1 then cut = hotFrom() - 1 end
  return cut
end

-- ===== thinning ==============================================================
-- The low of a day is its MINIMUM over every scan, so a minimum per week would sink below
-- the market with the number of days in it. The median of the lows stays on the line, and
-- one bait offer or one spike of the week leaves it alone.
local function squeeze(rows, week, span)
  local lows, sum, own = {}, 0, false
  for _, r in pairs(rows) do
    lows[#lows + 1] = r.low
    sum = sum + (r.qty or 0)
    if r.ts then own = true end
  end
  table.sort(lows)
  local n = #lows
  local day = week * 7 + (span == 28 and 14 or 3)
  return day, {
    low = floor(lows[ceil(n / 2)]), qty = floor(sum / n + 0.5),
    ts = own and (M.C.SCAN_DAY_0 + day * 86400 + 43200) or nil,
  }
end

-- the limits of one run
local function limits()
  local today = M.GetScanDay()
  return {
    hot = hotFrom(),
    all = today - M.KeepDays(), imp = today - M.KeepImportedDays(), var = today - M.KeepVariantDays(),
    month = today - WEEKLY, thin = M.ThinOld(),
  }
end

local function stampOf(c)
  return table.concat({ c.hot, M.KeepDays(), M.KeepImportedDays(), M.KeepVariantDays(), c.thin and 1 or 0 }, ":")
end

-- what week a row belongs to and how many days a value of it covers
local function target(week, c)
  if not c.thin then return week, 1 end
  local first = week - week % 4
  if first * 7 + 28 <= c.month then return first, 28 end
  return week, 7
end

-- One item: the imported days of an untracked variant go at once (returns how many), the
-- days old enough for the packed part are handed to take(key, day, row) and stay.
local function sift(rk, key, it, c, take)
  local newest, oldest = -1, math.huge
  for day in pairs(it) do
    if type(day) == "number" then
      if day > newest then newest = day end
      if day < oldest then oldest = day end
    end
  end
  if newest < 0 then return 0 end
  local gone = 0
  if oldest <= c.var and c.var > c.imp and isVariant(key) and not M.VariantTracked(key, rk) then
    for day, r in pairs(it) do
      if type(day) == "number" and day <= c.var and type(r) == "table" and not r.ts then
        it[day] = nil; gone = gone + 1
      end
    end
  end
  -- an item long gone from the auction house keeps the days its last numbers came from
  local from = math.min(c.hot, floor((newest - STATS_SPAN) / 7) * 7)
  if oldest < from and type(key) == "string" and not key:find("[=#]") then
    for day, r in pairs(it) do
      if type(day) == "number" and day < from and day >= 0 and day % 1 == 0
         and type(r) == "table" and type(r.low) == "number" and r.low >= 0 then
        take(key, day, r)
      end
    end
  end
  return gone
end

local function byId(a, b) return tonumber(a) < tonumber(b) end

-- { key -> rows } -> a part; stay[row] = true for what the format cannot hold
local function writePart(items, span, stay, pause)
  local ids, others, n, imp = {}, {}, 0, false
  for key in pairs(items) do
    if key:find("^[1-9]%d*$") then ids[#ids + 1] = key else others[#others + 1] = key end
  end
  table.sort(ids, byId)
  local w = M.Blob.writer()
  for _, list in ipairs({ ids, others }) do
    for i, key in ipairs(list) do
      local rows = items[key]
      local odd = w.rows(key, rows)
      for day, r in pairs(rows) do
        if odd and odd[day] then stay[r] = true
        else
          n = n + 1
          if not r.ts then imp = true end
        end
      end
      if i % 400 == 0 then pause() end
    end
    w.flush()
  end
  local part = w.list
  if not part[1] then return nil end
  part.d, part.n, part.imp = span, n, imp or nil
  return part
end

-- The packed parts of a market with new rows in them (cold[week][key][day] = row), the
-- thinner steps of what got older and without what Keep history ends. Nothing changes
-- until commit() runs: the new parts, and the function that puts them in place.
-- An error in one part (it does not read back) leaves that part and its rows alone.
local function rebuild(rk, cold, c, pause)
  local parts = coldOf(rk) or {}
  local want, dead, stay = {}, {}, {}
  local function wanted(week, span)
    local w = want[week]
    if not w then w = { span = span, from = {}, new = {} }; want[week] = w end
    if span > w.span then w.span = span end
    return w
  end
  for week, p in pairs(parts) do
    local last = week * 7 + (p.d == 28 and 28 or 7) - 1
    if last <= c.all then dead[#dead + 1] = week
    else
      local to, span = target(week, c)
      if p.d > span then to, span = week, p.d end      -- thinned once, thinned for good
      local w = wanted(to, span)
      w.from[#w.from + 1] = week
      if p.d ~= span or (p.imp and last <= c.imp) then w.work = true end
    end
  end
  for week, items in pairs(cold) do
    local to, span = target(week, c)
    local first = week - week % 4
    for _, at in ipairs({ week, first }) do
      local p = parts[at]
      if p and p.d > span and (at == week or p.d == 28) then to, span = at, p.d end
    end
    local w = wanted(to, span)
    w.new[#w.new + 1] = items
    w.work = true
  end
  local made = {}
  for week, w in pairs(want) do
    if w.work then
      local span = w.span
      local items = {}
      local ok = pcall(function()
        for _, from in ipairs(w.from) do
          for _, b in ipairs(parts[from]) do
            local list = M.Blob.read(b, true)
            for i = 1, #list, 2 do
              local it = items[list[i]]
              if not it then it = {}; items[list[i]] = it end
              for day, r in pairs(list[i + 1]) do it[day] = r; if parts[from].d == span then it.done = day end end
            end
          end
        end
      end)
      pause()
      if ok then
        for _, new in ipairs(w.new) do
          for key, rows in pairs(new) do
            local it = items[key]
            if not it then it = {}; items[key] = it end
            -- a value already thinned stands: it was made of these days
            if span == 1 or not it.done then M.Blob.merge(it, rows) end
          end
          pause()
        end
        local count = 0
        for key, it in pairs(items) do
          local done = it.done
          it.done = nil
          if done and span > 1 then it = { [done] = it[done] }; items[key] = it end
          local last = week * 7 + (span == 28 and 28 or 7) - 1
          if last <= c.imp then
            for day, r in pairs(it) do if not r.ts then it[day] = nil end end
          end
          if next(it) == nil then items[key] = nil
          elseif span > 1 and not done then
            local day, r = squeeze(it, week, span)
            items[key] = { [day] = r }
          end
          count = count + 1
          if count % 4000 == 0 then pause() end
        end
        made[#made + 1] = { week = week, from = w.from, part = writePart(items, span, stay, pause) }
      else
        for _, new in ipairs(w.new) do
          for _, rows in pairs(new) do for _, r in pairs(rows) do stay[r] = true end end
        end
      end
      pause()
    end
  end
  return function()
    local root = M.db.cold
    if type(root) ~= "table" or root.v ~= VER then root = { v = VER }; M.db.cold = root end
    root.r = type(root.r) == "table" and root.r or {}
    root.done = type(root.done) == "table" and root.done or {}
    for _, week in ipairs(dead) do parts[week] = nil end
    for _, m in ipairs(made) do
      for _, week in ipairs(m.from) do parts[week] = nil end
    end
    for _, m in ipairs(made) do parts[m.week] = m.part end
    root.r[rk] = next(parts) and parts or nil
    M.ColdDrop()
  end, stay
end

local function collector()
  local cold, n = {}, 0
  return cold, function(key, day, r)
    local week = floor(day / 7)
    local items = cold[week]
    if not items then items = {}; cold[week] = items end
    local it = items[key]
    if not it then it = {}; items[key] = it end
    it[day] = r
    n = n + 1
  end
end

-- a market whose prices are plain tables now
local function tierPlain(rk, c, res, pause)
  local store = M.db.realms[rk]
  local cold, take = collector()
  local keys, n = {}, 0
  for key in pairs(store) do n = n + 1; keys[n] = key end
  for i = 1, n do
    local it = store[keys[i]]
    if type(it) == "table" then
      local gone = sift(rk, keys[i], it, c, take)
      if gone > 0 then
        res.removed = res.removed + gone; res.removedImp = res.removedImp + gone
        res.rows = res.rows - gone; res.noScan = res.noScan - gone
        if next(it) == nil then store[keys[i]] = nil; res.dropped = res.dropped + 1 end
      end
    end
    if i % 800 == 0 then pause() end
  end
  local commit, stay = rebuild(rk, cold, c, pause)
  if M.db.realms[rk] ~= store then return false end       -- merged into another market meanwhile
  commit()
  for _, items in pairs(cold) do
    for key, rows in pairs(items) do
      local it = store[key]
      for day, r in pairs(rows) do
        if it and it[day] == r and not stay[r] then
          it[day] = nil
          res.moved = res.moved + 1
          res.rows = res.rows - 1
          if not r.ts then res.noScan = res.noScan - 1 end
        end
      end
    end
  end
  return true
end

-- a market the login left packed: blob by blob, without a table for all of it
local function tierPacked(rk, c, res, pause)
  local pk = M.db.packed
  local blobs = pk.realms[rk]
  local cold, take = collector()
  local w, removed, imp, moved = M.Blob.writer(), 0, 0, 0
  for i = 1, #blobs do
    local ok, list = pcall(M.Blob.read, blobs[i], true)
    if not ok then return false end
    pause()
    for j = 1, #list, 2 do
      local key, it = list[j], list[j + 1]
      for day, r in pairs(it) do
        if day <= c.all or (day <= c.imp and not r.ts) then
          it[day] = nil; removed = removed + 1
          if not r.ts then imp = imp + 1 end
        end
      end
      local out = {}
      local gone = sift(rk, key, it, c, function(k, day, r) out[day] = r; take(k, day, r) end)
      removed, imp = removed + gone, imp + gone
      for day in pairs(out) do it[day] = nil; moved = moved + 1 end
      if next(it) ~= nil then w.rows(key, it) end
    end
    pause()
  end
  w.flush()
  local commit, stay = rebuild(rk, cold, c, pause)
  -- unpacked meanwhile, or a part that did not read: all stays as it was
  if M.db.packed ~= pk or pk.realms[rk] ~= blobs or not blobs[1] or next(stay) ~= nil then return false end
  commit()
  pk.realms[rk] = w.list[1] and w.list or nil
  res.removed, res.removedImp, res.moved = res.removed + removed, res.removedImp + imp, res.moved + moved
  return true
end

-- ===== the run ===============================================================
-- Thinning cannot be undone, so an archive that exists already gets a week: a chat note
-- first (M.TierNote, at the login), the first run GRACE days later. "Clean up" in the
-- settings does not wait.
function M.TierNote()
  local c = cfg()
  if c.tierFrom or not M.db then return end
  local old, hot, var = false, hotFrom(), M.GetScanDay() - VARIANT_DAYS
  for rk, store in pairs(M.db.realms or {}) do
    if select(2, M.PackedCount(rk)) > 0 then old = true end
    for key, it in pairs(old and {} or store) do
      for day, r in pairs(type(it) == "table" and it or {}) do
        if type(day) == "number" and (day < hot or (day <= var and isVariant(key) and type(r) == "table" and not r.ts)) then
          old = true; break
        end
      end
      if old then break end
    end
    if old then break end
  end
  c.tierFrom = M.GetScanDay() + (old and GRACE or 0)
  if old then
    M.Print("From " .. M.DayLabel(c.tierFrom) .. " Midas thins out old prices to stay fast: one per week after three months, one per four weeks after a year. "
      .. "Gear variants (\"of the Eagle\") that an import brought in go after 30 days, unless you watch them. Settings > Advanced > Archive switches either off.")
  end
end

local function markets()
  local out, seen = {}, {}
  local pk = M.db.packed
  local packed = type(pk) == "table" and type(pk.realms) == "table" and pk.realms or {}
  for rk, s in pairs(M.db.realms or {}) do
    if type(s) == "table" and not seen[rk] then seen[rk] = true; out[#out + 1] = { rk, type(packed[rk]) == "table" and packed[rk][1] ~= nil } end
  end
  for rk, l in pairs(packed) do
    if not seen[rk] and type(l) == "table" and l[1] then out[#out + 1] = { rk, true } end
  end
  return out
end

-- does a market wait for its weekly run?
function M.TierDue()
  local c = cfg()
  if not M.db or not c.tierFrom or M.GetScanDay() < c.tierFrom then return false end
  local now = stampOf(limits())
  local done = type(M.db.cold) == "table" and type(M.db.cold.done) == "table" and M.db.cold.done or {}
  for _, m in ipairs(markets()) do
    if done[m[1]] ~= now and (m[2] or next(M.db.realms[m[1]]) ~= nil) then return true end
  end
  return false
end

-- called inside the clean-up's coroutine, after its own walk. res.moved = days that left
-- the plain tables, res.old = values in the packed part, res.rows with everything.
function M.TierWalk(res)
  res.moved = 0
  local pause = coroutine.running() and coroutine.yield or function() end
  local c = limits()
  local stamp = stampOf(c)
  local now = res.hand or (cfg().tierFrom and M.GetScanDay() >= cfg().tierFrom)
  if now then
    for _, m in ipairs(markets()) do
      local rk = m[1]
      local cold = M.db.cold
      if not (type(cold) == "table" and type(cold.done) == "table" and cold.done[rk] == stamp) then
        -- a coroutine of its own: an error ends this market's turn only, and Lua 5.1
        -- cannot pause inside pcall. It gets its next try in a week.
        local co = coroutine.create(m[2] and tierPacked or tierPlain)
        local ok, did = coroutine.resume(co, rk, c, res, coroutine.yield)
        while ok and coroutine.status(co) ~= "dead" do
          pause()
          ok, did = coroutine.resume(co)
        end
        if not ok then M.Print("Archive cleanup error: " .. tostring(did)) end
        if did then
          if type(M.db.cold) ~= "table" then M.db.cold = { v = VER } end
          if type(M.db.cold.done) ~= "table" then M.db.cold.done = {} end
          M.db.cold.done[rk] = stamp
        end
      end
      pause()
    end
  end
  res.old = 0
  for _, parts in pairs(type(M.db.cold) == "table" and M.db.cold.r or {}) do
    for _, p in pairs(parts) do res.old = res.old + (p.n or 0) end
  end
  res.rows = res.rows + res.old
  for _, m in ipairs(markets()) do
    if m[2] then res.rows = res.rows + select(2, M.PackedCount(m[1])) end
  end
end

-- ===== reading ===============================================================
-- The older days of one item, { [day] = row } with row.w = the days a value covers (nil =
-- one), or nil. Shared and remembered: read only.
local memo, memoN, MEMO_MAX = {}, 0, 300
local heads = setmetatable({}, { __mode = "k" })

function M.ColdDrop() memo, memoN = {}, 0 end

-- the first item id of each blob, false for the blobs of other keys
local function headsOf(p)
  local h = heads[p]
  if not h then
    h = {}
    for i, b in ipairs(p) do h[i] = tonumber(b:match("#([^=#]+)=")) or false end
    heads[p] = h
  end
  return h
end

function M.ColdRows(key, rk)
  rk = rk or M.RealmKey()
  local parts = coldOf(rk)
  if not parts or key == nil then return nil end
  key = tostring(key)
  local mk = rk .. "\1" .. key
  local hit = memo[mk]
  if hit ~= nil then return hit or nil end
  local id = key:find("^[1-9]%d*$") and tonumber(key)
  local pat, out = "#" .. key .. "=", nil
  local function look(p, b)
    local _, e = b:find(pat, 1, true)
    if not e then return false end
    local tl = {}
    for t in b:match("^%d+;([%d,]*)#"):gmatch("%d+") do tl[#tl + 1] = tonumber(t) end
    for day, r in pairs((M.Blob.rows(b:sub(e + 1, b:find("#", e + 1, true) - 1), tl))) do
      if p.d > 1 then r.w = p.d end
      out = out or {}
      out[day] = r
    end
    return true
  end
  for _, p in pairs(parts) do
    local h = headsOf(p)
    if id then
      local at
      for i = 1, #p do if h[i] and h[i] <= id then at = i end end
      if at then pcall(look, p, p[at]) end
    else
      for i = 1, #p do
        if not h[i] then
          local ok, found = pcall(look, p, p[i])
          if ok and found then break end
        end
      end
    end
  end
  if memoN >= MEMO_MAX then M.ColdDrop() end
  memo[mk], memoN = out or false, memoN + 1
  return out
end

-- The whole history of one item: M.GetSeries plus the older days. A new table when there
-- are any (the rows are the stored ones): for reading only.
function M.GetHistory(key, rk)
  local hot = M.GetSeries(key, rk)
  local cold = hot and M.ColdRows(key, rk)
  if not cold then return hot end
  local out = {}
  for day, r in pairs(cold) do out[day] = r end
  for day, r in pairs(hot) do out[day] = r end
  return out
end

-- for a reader that wants a certain day: the series that holds the days from it on
function M.SeriesFrom(key, day)
  if type(day) == "number" and day < hotFrom() + 7 then return M.GetHistory(key) end
  return M.GetSeries(key)
end

-- ===== a realm was renamed (Core.lua M.MergeRealm) ===========================
function M.MergeCold(old, new)
  local from = coldOf(old)
  if not from then return end
  local root = M.db.cold
  local parts = coldOf(new)
  if not parts then
    root.r[new] = from
  else
    local cold, take = collector()
    for week, p in pairs(from) do
      if not parts[week] and not (parts[week - week % 4] or {}).d then
        parts[week] = p
      else
        for _, b in ipairs(p) do
          local ok, list = pcall(M.Blob.read, b, true)
          for i = 1, ok and #list or 0, 2 do
            for day, r in pairs(list[i + 1]) do take(list[i], day, r) end
          end
        end
      end
    end
    if next(cold) then rebuild(new, cold, limits(), function() end)() end
  end
  root.r[old] = nil
  if type(root.done) == "table" then root.done[old], root.done[new] = nil, nil end
  M.ColdDrop()
end
