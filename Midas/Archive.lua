-- Midas – Archive: the older a price, the less room it takes
-- A chart over a year has a few hundred pixels for it, and every number Midas works out
-- (Fair, odds, sell speed) reads the last 60 days at most. So the history gets thinner
-- with its age, and what only a long chart reads stays packed:
--   up to 16 weeks    a value per day, plain tables (MidasDB.realms)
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
-- Days with a value per day / per week. 112: a chart over 90 days and the averages that
-- run into it (Floor MA 20 days, Fair 14) read nothing but days.
local DENSE, WEEKLY = 112, 365
local MIN_ROWS = 10                  -- an item's newest days that stay, however old
local AHEAD = 30                     -- a clock this far past the newest price is not believed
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

-- Today, as far as the prices bear it out: thinning is for good, and one login with the
-- clock a year ahead must not thin out this year.
local function sureDay()
  local today, last = M.GetScanDay(), M.LastScanDay()
  if last >= 0 and today - last > AHEAD then return last + AHEAD end
  return today
end

-- the first day that stays a plain table: a week moves once all of it is old enough
local function hotFrom()
  return floor((sureDay() - DENSE) / 7) * 7
end

-- written by a newer Midas: carried along, never touched
local function foreign()
  local c = M.db and M.db.cold
  return type(c) == "table" and c.v ~= nil and c.v ~= VER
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
local function middle(list)
  local lows, sum, own = {}, 0, false
  for i, r in ipairs(list) do
    lows[i] = r.low
    sum = sum + (r.qty or 0)
    if r.ts then own = true end
  end
  table.sort(lows)
  local n = #lows
  return { low = floor(lows[ceil(n / 2)]), qty = floor(sum / n + 0.5), ts = own or nil }
end

-- The rows of one item in one part -> its one value (day, row). Four weeks are the median
-- of their weeks. held = a value of four weeks stored before: it stands for the weeks the
-- rows do not bring (an item that was gone for a year had the rest as plain days).
local function squeeze(rows, week, span, held)
  local weeks, list = {}, {}
  for day, r in pairs(rows) do
    local w = floor(day / 7)
    if not weeks[w] then weeks[w] = {}; list[#list + 1] = w end
    weeks[w][#weeks[w] + 1] = r
  end
  for i, w in ipairs(list) do list[i] = middle(weeks[w]) end
  for _ = #list + 1, held and 4 or 0 do list[#list + 1] = held end
  local day = week * 7 + (span == 28 and 14 or 3)
  local r = #list == 1 and list[1] or middle(list)
  r.ts = r.ts and (M.C.SCAN_DAY_0 + day * 86400 + 43200) or nil
  return day, r
end

-- the limits of one run
local function limits()
  local today = M.GetScanDay()
  return {
    hot = hotFrom(),
    all = today - M.KeepDays(), imp = today - M.KeepImportedDays(), var = today - M.KeepVariantDays(),
    month = sureDay() - WEEKLY, thin = M.ThinOld(),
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
  local variant = isVariant(key) and not M.VariantTracked(key, rk)
  local oldest, gone = math.huge, 0
  for day, r in pairs(it) do
    if type(day) == "number" then
      if variant and day <= c.var and type(r) == "table" and not r.ts then
        it[day] = nil; gone = gone + 1
      elseif day < oldest then oldest = day end
    end
  end
  if oldest >= c.hot or type(key) ~= "string" or key:find("[=#]") then return gone end
  -- An item long gone from the auction house keeps the days its last numbers came from,
  -- and a rare one its last MIN_ROWS days (the metrics count them). Days that go before
  -- your own do not count: the packed part needs an item in the plain tables.
  local days, all = {}, {}
  local short = variant or c.imp > c.all
  for day, r in pairs(it) do
    if type(day) == "number" then
      all[#all + 1] = day
      if not short or (type(r) == "table" and r.ts) then days[#days + 1] = day end
    end
  end
  if not days[1] then days = all end
  table.sort(days)
  local n = #days
  local from = math.min(days[n] - STATS_SPAN, days[math.max(1, n - MIN_ROWS + 1)])
  -- whole four-week parts, so that none is packed in halves
  from = from >= c.hot and c.hot or floor(from / 28) * 28
  for day, r in pairs(it) do
    if type(day) == "number" and day < from and day >= 0 and day % 1 == 0
       and type(r) == "table" and type(r.low) == "number" and r.low >= 0 then
      take(key, day, r)
    end
  end
  return gone
end

-- { key -> rows } -> a part; stay[row] = true for what the format cannot hold
local function writePart(items, span, stay, pause)
  local ids, others, n, imp = {}, {}, 0, 0
  for key in pairs(items) do
    if key:find("^[1-9]%d*$") then ids[#ids + 1] = tonumber(key) else others[#others + 1] = key end
  end
  table.sort(ids)                       -- numbers: no comparing function, no long frame
  pause()
  for i, id in ipairs(ids) do ids[i] = string.format("%.0f", id) end
  local w = M.Blob.writer()
  for _, list in ipairs({ ids, others }) do
    for i, key in ipairs(list) do
      local rows = items[key]
      local odd = w.rows(key, rows)
      for day, r in pairs(rows) do
        if odd and odd[day] then stay[r] = true
        else
          n = n + 1
          if not r.ts then imp = imp + 1 end
        end
      end
      if i % 400 == 0 then pause() end
    end
    w.flush()
  end
  local part = w.list
  if not part[1] then return nil end
  part.d, part.n, part.imp = span, n, imp > 0 and imp or nil
  return part
end

-- a realm merge changes the packed parts of a market: a run that began before it
-- must not put its own in place
local turn = {}

-- The packed parts of a market with new rows in them (cold[week][key][day] = row), the
-- thinner steps of what got older and without what Keep history ends. Nothing changes
-- until commit() runs: the new parts, and the function that puts them in place (false:
-- the market changed meanwhile, nothing happened).
-- A part that does not read back is left alone, and its new rows with it (stay).
local function rebuild(rk, cold, c, pause)
  local parts = coldOf(rk) or {}
  local mine = turn[rk]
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
      local items, held, ok = {}, {}, true
      for _, from in ipairs(w.from) do
        local p = parts[from]
        local done = span > 1 and p.d == span
        for i = 1, #p do
          local read, list = pcall(M.Blob.read, p[i], true)
          ok = ok and read
          for j = 1, ok and #list or 0, 2 do
            local key, rows = list[j], list[j + 1]
            local it = items[key]
            if not it then it = {}; items[key] = it end
            if done then held[key] = select(2, next(rows))
            else for day, r in pairs(rows) do it[day] = r end end
          end
          pause()
          if not ok then break end
        end
      end
      if ok then
        local count = 0
        for _, new in ipairs(w.new) do
          for key, rows in pairs(new) do
            local it = items[key]
            if not it then it = {}; items[key] = it end
            M.Blob.merge(it, rows)
            count = count + 1
            if count % 1000 == 0 then pause() end
          end
        end
        local late = week * 7 + (span == 28 and 28 or 7) - 1 <= c.imp
        for key, it in pairs(items) do
          local h = held[key]
          if late then
            for day, r in pairs(it) do if not r.ts then it[day] = nil end end
            if h and not h.ts then h = nil end
          end
          if next(it) == nil then it = nil end
          if span > 1 and (it or h) then
            local day, r = squeeze(it or {}, week, span, h)
            -- a week stored before stands: it was made of these days
            if h and span == 7 then r = h end
            it = { [day] = r }
          end
          items[key] = it
          count = count + 1
          if count % 1000 == 0 then pause() end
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
    if turn[rk] ~= mine or foreign() then return false end
    local root = M.db.cold
    if type(root) ~= "table" then root = { v = VER }; M.db.cold = root end
    root.v = VER
    root.r = type(root.r) == "table" and root.r or {}
    root.done = type(root.done) == "table" and root.done or {}
    for _, week in ipairs(dead) do parts[week] = nil end
    for _, m in ipairs(made) do
      for _, week in ipairs(m.from) do parts[week] = nil end
    end
    for _, m in ipairs(made) do parts[m.week] = m.part end
    root.r[rk] = next(parts) and parts or nil
    M.ColdDrop()
    return true
  end, stay
end

local function collector()
  local cold = {}
  return cold, function(key, day, r)
    local week = floor(day / 7)
    local items = cold[week]
    if not items then items = {}; cold[week] = items end
    local it = items[key]
    if not it then it = {}; items[key] = it end
    -- the same day in two blobs of a packed market (an older Midas wrote it in between)
    if it[day] then M.Blob.merge(it, { [day] = r }) else it[day] = r end
  end
end

-- a market whose prices are plain tables now
local function tierPlain(rk, c, res, pause)
  local store = M.db.realms[rk]
  local plain = type(store) == "table" and store or {}
  local cold, take = collector()
  local keys, n = {}, 0
  for key in pairs(plain) do n = n + 1; keys[n] = key end
  for i = 1, n do
    local it = plain[keys[i]]
    if type(it) == "table" then
      local gone = sift(rk, keys[i], it, c, take)
      if gone > 0 then
        res.removed = res.removed + gone; res.removedVar = res.removedVar + gone
        res.rows = res.rows - gone; res.noScan = res.noScan - gone
        if next(it) == nil then plain[keys[i]] = nil; res.dropped = res.dropped + 1 end
      end
    end
    if i % 800 == 0 then pause() end
  end
  local commit, stay = rebuild(rk, cold, c, pause)
  if M.db.realms[rk] ~= store or not commit() then return false end    -- a realm merge meanwhile
  -- packed: out of the plain tables. Stopped in the middle the next run does the rest.
  local count = 0
  for _, items in pairs(cold) do
    for key, rows in pairs(items) do
      local it = plain[key]
      for day, r in pairs(rows) do
        if it and it[day] == r and not stay[r] then
          it[day] = nil
          res.moved = res.moved + 1
          res.rows = res.rows - 1
          if not r.ts then res.noScan = res.noScan - 1 end
        end
      end
      count = count + 1
      if count % 1000 == 0 then pause() end
    end
  end
  return true
end

-- a market the login left packed: blob by blob, without a table for all of it
local function tierPacked(rk, c, res, pause)
  local pk = M.db.packed
  local blobs = type(pk) == "table" and pk.realms[rk]
  if not blobs then return false end             -- unpacked before its turn
  local cold, take = collector()
  local w, removed, imp, var, moved = M.Blob.writer(), 0, 0, 0, 0
  for i = 1, #blobs do
    local ok, list = pcall(M.Blob.read, blobs[i], true)
    -- unpacked meanwhile: again at the next chance; broken: stays, the next try in a week
    if not ok then return blobs[i] ~= nil end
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
      removed, var = removed + gone, var + gone
      for day in pairs(out) do it[day] = nil; moved = moved + 1 end
      if next(it) ~= nil then w.rows(key, it) end
    end
    pause()
  end
  w.flush()
  local commit, stay = rebuild(rk, cold, c, pause)
  if next(stay) ~= nil then return true end      -- a part did not read: all stays as it was
  -- unpacked or merged meanwhile
  if M.db.packed ~= pk or pk.realms[rk] ~= blobs or not blobs[1] or not commit() then return false end
  pk.realms[rk] = w.list[1] and w.list or nil
  res.removed, res.removedImp, res.removedVar = res.removed + removed, res.removedImp + imp, res.removedVar + var
  res.moved = res.moved + moved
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
    M.Print("From " .. M.DayLabel(c.tierFrom) .. " Midas thins out old prices to stay fast: one per week after about four months, one per four weeks after a year. "
      .. "Gear variants (\"of the Eagle\") that an import brought in go after 30 days, unless you watch them. Settings > Advanced > Archive switches either off.")
  end
end

-- { market, packed? }: packed = nothing of it is in the plain tables
local function markets()
  local out, seen = {}, {}
  local pk = M.db.packed
  local function add(list, isPacked)
    for rk, l in pairs(type(list) == "table" and list or {}) do
      if type(l) == "table" and not seen[rk] and next(l) ~= nil then
        seen[rk] = true
        out[#out + 1] = { rk, isPacked }
      end
    end
  end
  add(M.db.realms, false)
  add(type(pk) == "table" and pk.realms, true)
  add(type(M.db.cold) == "table" and M.db.cold.r, false)      -- only old prices left
  return out
end

-- does a market wait for its weekly run?
function M.TierDue()
  local c = cfg()
  if not M.db or foreign() or not c.tierFrom or M.GetScanDay() < c.tierFrom then return false end
  local now = stampOf(limits())
  local done = type(M.db.cold) == "table" and type(M.db.cold.done) == "table" and M.db.cold.done or {}
  for _, m in ipairs(markets()) do
    if done[m[1]] ~= now then return true end
  end
  return false
end

-- called inside the clean-up's coroutine, after its own walk. res.moved = days that left
-- the plain tables, res.old = values in the packed part, res.rows with everything.
function M.TierWalk(res)
  res.moved, res.removedVar = 0, 0
  local pause = coroutine.running() and coroutine.yield or function() end
  local c = limits()
  local stamp = stampOf(c)
  local now = not foreign() and (res.hand or (cfg().tierFrom and M.GetScanDay() >= cfg().tierFrom))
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
  for _, parts in pairs(not foreign() and type(M.db.cold) == "table" and M.db.cold.r or {}) do
    for _, p in pairs(parts) do
      res.old = res.old + (p.n or 0)
      res.noScan = res.noScan + (p.imp or 0)
    end
  end
  res.rows = res.rows + res.old
  for _, m in ipairs(markets()) do
    -- a packed market does not tell its own scans apart: then that number stays away
    if m[2] then res.rows = res.rows + select(2, M.PackedCount(m[1])); res.partly = true end
  end
  if res.partly then res.noScan = nil end
end

-- ===== reading ===============================================================
-- The older days of one item, { [day] = row } with row.w = the days a value covers (nil =
-- one), or nil. Shared and remembered: read only.
local memo, memoN, MEMO_MAX = {}, 0, 1500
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

-- one day of an item, without a table of its whole history (Crafting.lua: every
-- material on every day of a chart)
function M.RowOn(key, day)
  local hot = M.GetSeries(key)
  local r = hot and hot[day]
  if r or day >= hotFrom() + 7 then return r end
  local cold = hot and M.ColdRows(key)
  return cold and cold[day]
end

-- is a day part of a value of a week or of four?
function M.ColdCovers(key, day, rk)
  local cold = M.ColdRows(key, rk)
  for d, r in pairs(cold or {}) do
    local from = d - (r.w == 28 and 14 or r.w == 7 and 3 or 0)
    if day >= from and day < from + (r.w or 1) then return true end
  end
  return false
end

-- for a reader that wants a certain day: the series that holds the days from it on
function M.SeriesFrom(key, day)
  if type(day) == "number" and day < hotFrom() + 7 then return M.GetHistory(key) end
  return M.GetSeries(key)
end

-- ===== a realm was renamed (Core.lua M.MergeRealm) ===========================
function M.MergeCold(old, new)
  turn[old], turn[new] = (turn[old] or 0) + 1, (turn[new] or 0) + 1
  local from = coldOf(old)
  if not from then return end
  local root = M.db.cold
  local parts = coldOf(new) or {}
  root.r[new] = parts
  local cold, take = collector()
  for week, p in pairs(from) do
    -- a part moves as a whole where the other market has none of its days
    local first, free = week - week % 4, true
    for w = first, first + 3 do
      if parts[w] and (w == week or p.d == 28 or parts[w].d == 28) then free = false end
    end
    if free then
      parts[week], from[week] = p, nil
    else
      local lists, ok = {}, true
      for i, b in ipairs(p) do
        local read, list = pcall(M.Blob.read, b, true)
        ok = ok and read
        lists[i] = list
      end
      if ok then
        for _, list in ipairs(lists) do
          for i = 1, #list, 2 do
            for day, r in pairs(list[i + 1]) do take(list[i], day, r) end
          end
        end
        from[week] = nil
      end
    end
  end
  if next(cold) then
    local commit, stay = rebuild(new, cold, limits(), function() end)
    commit()
    -- the week of a part that does not read: its rows wait in the plain tables
    if next(stay) then
      local store = M.db.realms[new]
      if type(store) ~= "table" then store = {}; M.db.realms[new] = store end
      for _, items in pairs(cold) do
        for key, rows in pairs(items) do
          for day, r in pairs(rows) do
            if stay[r] then
              store[key] = store[key] or {}
              if not store[key][day] then store[key][day] = r end
            end
          end
        end
      end
    end
  end
  if root.r[new] and next(root.r[new]) == nil then root.r[new] = nil end
  if next(from) == nil then root.r[old] = nil end      -- else: what does not read
  if type(root.done) == "table" then root.done[old], root.done[new] = nil, nil end
  M.ColdDrop()
end
