-- Midas – Import: seed the price archive from OTHER addons' scan databases
-- (Auctionator, aux) at login, so a fresh install starts with real history and
-- Auctionator/aux-scanning users stay current without ever running /midas scan.
--
-- Design: pluggable sources normalize into { [itemKey] = { [day] = {low, qty} } },
-- a background coroutine merges them with the same MIN/MAX lattice as the
-- community sync (low = MIN, qty = MAX) -- idempotent, so it can run every login.
-- Imported rows carry NO cur/ts: the user's own scans stay authoritative, and
-- the sync layer never broadcasts a fabricated "current" price (Comm.lua only
-- attaches cur when ts exists). One DirtyAnalysis per productive batch.
local ADDON, M = ...

-- ===== source registry =======================================================
-- A source is { name, Available()->bool, Ready()->handle|nil,
--   Fingerprint(handle)->string, Keys(handle)->array (MUST run in one frame),
--   Rows(handle, key) -> itemKey, {[dayNumber]={low,qty}} | nil }.
-- Adding a future source (e.g. TSM once it has local data again) means
-- implementing exactly these five members -- driver, merge, fingerprint store,
-- chat line and Sync-tab status are shared.
-- Optional: Seen(handle) -> { [itemKey] = price seen last } of gear with a suffix,
-- the prices Rows hands over as the third value (M.ImportMarkSeen).
local sources = {}
function M.RegisterImportSource(def) sources[#sources + 1] = def end

-- ===== Auctionator ===========================================================
-- AUCTIONATOR_PRICE_DATABASE[realm] -- on disk a CBOR string, but Auctionator
-- deserializes the CURRENT realm into a plain table at login (State.Loaded).
-- Per item: { l={[dayStr]=lowestLow}, h={[dayStr]=highestLow}, a={[dayStr]=qty},
-- m=lastMin }. Day index and realm key are IDENTICAL to ours (same 2020-01-01
-- epoch, same "<Realm> <Faction>" key). Daily minimum = l[day] or h[day].
-- m has no timestamp: it becomes the cur of the newest day for gear with a
-- random suffix only (see Rows), in rows without a ts, which never enter the sync.
local function lastAuctionatorScan()
  local sv, t = AUCTIONATOR_SAVEDVARS, 0
  if type(sv) == "table" then
    for _, k in ipairs({ "TimeOfLastGetAllScan", "TimeOfLastReplicateScan", "TimeOfLastBrowseScan" }) do
      local v = tonumber(sv[k])
      if v and v > t then t = v end
    end
  end
  return t
end

M.RegisterImportSource({
  name = "Auctionator",
  Available = function()
    return type(Auctionator) == "table" and type(AUCTIONATOR_PRICE_DATABASE) == "table"
  end,
  Ready = function()
    local st = Auctionator.State
    if not (st and st.Loaded and st.CurrentRealm) then return nil end
    local rt = AUCTIONATOR_PRICE_DATABASE[st.CurrentRealm]
    if type(rt) ~= "table" then return nil end   -- still a CBOR string -> retry
    return rt
  end,
  Seen = function(rt)
    local out = {}
    for k, v in pairs(rt) do
      if type(k) == "string" and k:byte(1) == 103 and k:byte(2) == 114 and type(v) == "table" and type(v.m) == "number" then
        local key = M.GearKey(k)
        if not out[key] or v.m < out[key] then out[key] = v.m end
      end
    end
    return out
  end,
  Fingerprint = function(rt)
    -- catches: any Auctionator scan (timestamp: GetAll on the classic AH,
    -- snapshot / summary scan on the modern one), any never-seen item (count),
    -- and a new calendar day (at most one full re-walk per day). Same-day
    -- browse increments are picked up next day at the latest -- the 21-day
    -- window and the MIN/MAX merge make a skipped increment harmless. The price
    -- seen last of gear with a suffix (m, see Rows) counts on the same day.
    local n, seen = 0, 0
    for k, v in pairs(rt) do
      n = n + 1
      if type(v) == "table" and type(v.m) == "number" and type(k) == "string" and k:byte(1) == 103 and k:byte(2) == 114 then
        seen = seen + v.m
      end
    end
    local t = lastAuctionatorScan()
    return n .. ":" .. t .. ":" .. M.GetScanDay() .. (seen > 0 and (":" .. seen) or "")
  end,
  Keys = function(rt)
    local keys, n = {}, 0
    for k in pairs(rt) do n = n + 1; keys[n] = k end
    return keys
  end,
  Rows = function(rt, key)
    if type(key) ~= "string" and type(key) ~= "number" then return nil end
    key = tostring(key)
    -- "version" = realm-table meta entry; "p:" = battle pets (no Era market)
    if key == "version" or key:sub(1, 2) == "p:" then return nil end
    local v = rt[key]   -- re-read: the entry may have changed since the snapshot
    -- structural defense against future __dbversion drift: only consume entries
    -- that look like the documented shape
    if type(v) ~= "table" or (type(v.h) ~= "table" and type(v.l) ~= "table") then return nil end
    local today = M.GetScanDay()
    -- only days the archive keeps without an own scan (Core.lua M.KeepImportedDays):
    -- what the clean-up removed does not come back
    local minDay = today - (M.KeepImportedDays and M.KeepImportedDays() or M.C.PRUNE_DAYS or 730)
    local out, any = {}, false
    local function take(dayStr)
      local d = tonumber(dayStr)
      if not d or d <= minDay or d > today + 1 then return end
      local low = (type(v.l) == "table" and v.l[dayStr]) or (type(v.h) == "table" and v.h[dayStr])
      if type(low) ~= "number" or low <= 0 or low > 5e8 then return end
      local qty = (type(v.a) == "table" and tonumber(v.a[dayStr])) or 0
      if qty < 0 or qty > 1e5 then qty = 0 end
      local rec = out[d]
      if not rec then out[d] = { low, qty }; any = true
      else
        if low < rec[1] then rec[1] = low end
        if qty > rec[2] then rec[2] = qty end
      end
    end
    if type(v.h) == "table" then for dayStr in pairs(v.h) do take(dayStr) end end
    if type(v.l) == "table" then for dayStr in pairs(v.l) do take(dayStr) end end
    if not any then return nil end
    -- Gear with a random suffix has no scan of its own: besides the lowest
    -- price of a day Auctionator keeps the one it saw last (m). It belongs to
    -- the newest day and is what the variant costs now; without it a cheap
    -- auction that sold in the morning stayed "Current" for the rest of the day.
    local last = type(v.m) == "number" and v.m
    if last and last > 0 and last <= 5e8 and key:sub(1, 3) == "gr:" then
      local newest
      for d in pairs(out) do if not newest or d > newest then newest = d end end
      if last >= out[newest][1] then out[newest][3] = last end
    end
    -- WoW Forever: "gr:<id>:<suffix number>" is filed under the suffix text
    -- like on the classic auction house (Data.lua "Gear with a random suffix")
    return M.GearKey(key), out
  end,
})

-- ===== aux-addon =============================================================
-- aux.faction["<Realm>|<Faction>"].history[itemID..":"..suffixID] = a PLAIN
-- string "<next_push>#<daily_min_buyout>#<value>@<time>;<value>@<time>;...".
-- data_points[1] is newest (max 11); `time` is the unix stamp of the local
-- midnight that CLOSES the summarized day -> day = round((t-epoch)/86400) - 1.
-- The running day still sits in daily_min_buyout with next_push = the coming
-- midnight. We parse the raw strings ourselves -- aux's own read_record has a
-- write side effect (day roll-over) we must not trigger. Only suffix-":0" keys
-- are imported: numeric suffix ids don't map onto our "gr:<id>:<suffixString>"
-- keys, and folding suffixed gear into the base item would mix price levels.
M.RegisterImportSource({
  name = "aux",
  Available = function()
    return type(aux) == "table" and type(aux.faction) == "table"
  end,
  Ready = function()
    local fk = GetRealmName() .. "|" .. (UnitFactionGroup("player") or "")
    local fd = aux.faction[fk]
    if type(fd) ~= "table" or type(fd.history) ~= "table" then return nil end
    return fd.history
  end,
  Fingerprint = function(hist)
    local n = 0
    for _ in pairs(hist) do n = n + 1 end
    return n .. ":aux:" .. M.GetScanDay()
  end,
  Keys = function(hist)
    local keys, n = {}, 0
    for k in pairs(hist) do n = n + 1; keys[n] = k end
    return keys
  end,
  Rows = function(hist, key)
    if type(key) ~= "string" then return nil end
    local id = key:match("^(%d+):0$")
    if not id then return nil end
    local rec = hist[key]
    if type(rec) ~= "string" or rec == "" then return nil end
    local npRaw, dmbRaw, points = rec:match("^([^#]*)#([^#]*)#(.*)$")
    if not npRaw then return nil end
    local today = M.GetScanDay()
    local minDay = today - (M.KeepImportedDays and M.KeepImportedDays() or M.C.PRUNE_DAYS or 730)
    local D0 = M.C.SCAN_DAY_0
    local out, any = {}, false
    local function put(d, low)
      if not d or d <= minDay or d > today + 1 then return end
      if type(low) ~= "number" or low <= 0 or low > 5e8 then return end
      local r = out[d]
      if not r then out[d] = { low, 0 }; any = true
      elseif low < r[1] then r[1] = low end
    end
    if points and points ~= "" then
      for val, ts in points:gmatch("([^;@]*)@([^;]*)") do
        local v2, t2 = tonumber(val), tonumber(ts)
        if v2 and t2 then
          -- round, not floor: DST can shift local midnight by an hour
          put(math.floor((t2 - D0) / 86400 + 0.5) - 1, v2)
        end
      end
    end
    local np, dmb = tonumber(npRaw), tonumber(dmbRaw)
    if np and dmb then
      -- the not-yet-pushed running minimum belongs to the day next_push closes
      put(math.floor((np - D0) / 86400 + 0.5) - 1, dmb)
    end
    if not any then return nil end
    return id, out
  end,
})

-- Auctionator keeps no time with the price it saw last. Its scan clock is no
-- proof either: it runs for every realm, and a scan that no longer finds the
-- variant leaves the old price. So when Midas stores variants of its own
-- (Variants.lua) it notes what the source held at that moment; a price that
-- differs from the note later on was seen after the own scan, and only such a
-- one replaces the own price. After a /reload the note is gone and the own
-- price stays.
local seenAt = {}      -- source name -> { rk, map }
function M.ImportMarkSeen()
  seenAt = {}
  for _, src in ipairs(sources) do
    local ok, map = pcall(function()
      local h = src.Seen and src.Available() and src.Ready()
      return h and src.Seen(h)
    end)
    if ok and type(map) == "table" then seenAt[src.name] = { rk = M.RealmKey(), map = map } end
  end
end

-- ===== merge + coroutine driver =============================================
-- Mirrors the analysis pipeline's frame pump (Logic.lua EnsureAnalysis): one
-- resume per frame, IMPORT_CHUNK items per resume. 8.8k items x <=22 day-rows
-- finish in ~22 invisible frames -- a synchronous loop would trip WoW's
-- "script ran too long" watchdog. While an import runs, EnsureAnalysis
-- early-outs (stale-while-revalidate keeps the UI served), so the two
-- whole-archive jobs never interleave a pairs() walk with writes.
local function runImport(src, handle, fp, force)
  local store = M.Store()
  local wasEmpty = (next(store) == nil)
  local keys = src.Keys(handle)   -- synchronous snapshot: the SOURCE table can
                                  -- gain keys mid-import (Auctionator scans at
                                  -- the AH) and pairs() across frames is UB
  local CHUNK = M.C.IMPORT_CHUNK or 400
  local items, rows = 0, 0
  local dirty, newest = {}, -1   -- keys this import changed, newest day it added
  -- imported rows carry no scan time: only the days the archive keeps of such
  -- rows (Core.lua M.KeepImportedDays) - for every source, also one an addon
  -- registered through MidasAPI
  local minDay = M.GetScanDay() - (M.KeepImportedDays and M.KeepImportedDays() or M.C.PRUNE_DAYS or 730)
  -- the price seen last (suffix gear), written after the walk: two suffix
  -- numbers can carry the same text and share a row - the cheaper one counts
  local last, counted = {}, {}   -- counted: rows of these items the walk has counted already
  for i = 1, #keys do
    local okRow, itemKey, days = pcall(src.Rows, handle, keys[i])
    if okRow and itemKey and days then
      -- a suffix-number key written after the one-time move (an older Midas
      -- ran in between) joins its text key here
      if itemKey ~= keys[i] and store[keys[i]] ~= nil and M.GearKey(keys[i]) == itemKey then
        pcall(M.FoldGearKey, store, keys[i], itemKey)
        dirty[#dirty + 1] = keys[i]; dirty[#dirty + 1] = itemKey
      end
      local it = store[itemKey]
      if not it then it = {}; store[itemKey] = it end
      local touched = false
      for day, lq in pairs(days) do
        local rec = it[day]
        local old = type(day) == "number" and day <= minDay
        -- both addons file the neutral AH under the faction's key: a day low
        -- the neutral AH may have set stays out
        local neutral = M.NeutralBlocks and M.NeutralBlocks(itemKey, day, lq[1])
        -- a day row a spike repair removed stays out (Data.lua M.CutBlocksRow)
        if not neutral and not rec and M.CutBlocksRow and M.CutBlocksRow(itemKey, day, lq[1]) then
          neutral = true
        end
        -- a day older than the window: a scanned row may still take the lower
        -- price, a row without a scan is not made
        if old and not (rec and rec.ts) then neutral = true end
        if not neutral then
          if lq[3] and not (M.NeutralBlocks and M.NeutralBlocks(itemKey, day, lq[3])) then
            local l = last[itemKey]
            if not l then l = {}; last[itemKey] = l end
            if not l[day] or lq[3] < l[day] then l[day] = lq[3] end
          end
          if not rec then
            it[day] = { low = lq[1], qty = lq[2] }
            rows = rows + 1; touched = true
            if lq[3] then counted[itemKey] = counted[itemKey] or {}; counted[itemKey][day] = true end
            if type(day) == "number" and day > newest then newest = day end
          else
            local ch = false
            -- a day the source knows as well is history to keep (Variants.lua)
            rec.v = nil
            if lq[1] < rec.low then
              -- Midas' own price of a variant without cur: the newest one stays
              if rec.ts and not rec.cur then rec.cur = rec.low end
              rec.low = lq[1]; ch = true
            end
            if lq[2] > (rec.qty or 0) then rec.qty = lq[2]; ch = true end
            if ch then rows = rows + 1; touched = true end
          end
        end
      end
      if touched then items = items + 1; dirty[#dirty + 1] = itemKey end
      if next(it) == nil then store[itemKey] = nil end
    end
    if i % CHUNK == 0 then coroutine.yield() end
  end
  -- a scanned row keeps its own price, unless the source saw another one since
  local walked = 0
  local note = seenAt[src.name]
  if note and note.rk ~= M.RealmKey() then note = nil end
  for itemKey, l in pairs(last) do
    local ch = false
    walked = walked + 1
    if walked % CHUNK == 0 then coroutine.yield() end
    for day, cur in pairs(l) do
      local rec = store[itemKey] and store[itemKey][day]
      local newer = note and rec and rec.ts and note.map[itemKey] ~= cur and day == M.GetScanDay()
      if rec and (newer or not rec.ts) and (rec.cur or (rec.ts and rec.low)) ~= cur then
        rec.cur = cur; ch = true
        if newer then rec.ts = time(); note.map[itemKey] = cur end
        if not (counted[itemKey] and counted[itemKey][day]) then rows = rows + 1 end
      end
    end
    if ch and not counted[itemKey] then items = items + 1; dirty[#dirty + 1] = itemKey end
  end
  -- finalize (frame-atomic): remember the fingerprint, refresh once
  M.db.config.impSrc = M.db.config.impSrc or {}
  local per = M.db.config.impSrc[src.name] or {}
  M.db.config.impSrc[src.name] = per
  local prev = per[M.RealmKey()]
  per[M.RealmKey()] = { fp = fp, at = time(), items = items, rows = rows,
                        totItems = ((prev and prev.totItems) or 0) + items }
  -- only the items it touched are worked out again; a newer day it added
  -- raises the cached newest scan day (imported rows are full-scan rows)
  if dirty[1] then
    local ldc, rk = M._lastDayCache, M.RealmKey()
    if ldc and ldc[rk] and newest > ldc[rk] then ldc[rk] = newest end
    M.DirtyItems(dirty, "import")
  end
  if rows > 0 then
    local msg = string.format("imported %d items / %d day-rows from %s.", items, rows, src.name)
    if wasEmpty then msg = msg .. "  Open /midas to explore." end
    M.Print(msg)
    if M.FireAPIEvent then M.FireAPIEvent("IMPORT_COMPLETE", { source = src.name, items = items, rows = rows }) end
  elseif force == true then
    M.Print("import: nothing new from " .. src.name .. ".")
  end
end

local function ensureFrame()
  if M._importFrame then return M._importFrame end
  local fr = CreateFrame("Frame")
  fr:Hide()
  fr:SetScript("OnUpdate", function()
    local job = M._importJob
    if not job then fr:Hide(); return end
    local ok, err = coroutine.resume(job)
    -- a job of M.RunArchiveJob brings its own end (finish(ok, err))
    local fin = M._importFinish
    if not ok then
      M._importJob = nil; fr:Hide()
      M._importFinish, M._archiveJob = nil, nil
      if fin then
        local okF, errF = pcall(fin, false, err)
        if not okF then M.Print("archive job error: " .. tostring(errF)) end
      else
        M.Print("import error: " .. tostring(err))
      end
      if M._importNext then local nx = M._importNext; M._importNext = nil; nx() end
    elseif coroutine.status(job) == "dead" then
      M._importJob = nil; fr:Hide()
      M._importFinish, M._archiveJob = nil, nil
      if fin then
        local okF, errF = pcall(fin, true)
        if not okF then M.Print("archive job error: " .. tostring(errF)) end
      else
        if M.EnsureAnalysis then M.EnsureAnalysis() end   -- suppressed during import
        M.Fire("DATA_CHANGED", "prices", true)
      end
      if M._importNext then local nx = M._importNext; M._importNext = nil; nx() end
    end
  end)
  M._importFrame = fr
  return fr
end

-- Another job over the whole archive on this pump (Data.lua M.Prune): it starts
-- only while neither an import nor the analysis build walks the archive, and
-- both wait while it runs (EnsureAnalysis sees M._importJob, the import queue
-- below tries again). fn = coroutine body, finish(ok, err) runs when it ends.
-- Returns false when the pump is busy - the caller tries again later.
function M.RunArchiveJob(fn, finish)
  if not M.db or M._importJob or M._analysisJob then return false end
  M._importJob = coroutine.create(fn)
  M._importFinish = finish
  M._archiveJob = true
  ensureFrame():Show()
  return true
end

-- Walk the queue of available sources SEQUENTIALLY (one coroutine at a time).
-- Each source: poll Ready() (12 x 5 s, then give up silently this session),
-- fingerprint early-out, and never start while an analysis build is running.
local function runNext(q, i, force, tries)
  if i > #q or not M.db then M._importChain = nil; return end
  local src = q[i]
  local function nextSource() runNext(q, i + 1, force, 0) end
  local ok, handle = pcall(src.Ready)
  if not ok or not handle then
    if tries < 12 then
      C_Timer.After(5, function() runNext(q, i, force, tries + 1) end)
    else
      nextSource()
    end
    return
  end
  local okFp, fp = pcall(src.Fingerprint, handle)
  if not okFp then fp = "err:" .. M.GetScanDay() end
  -- a shorter window of what is kept belongs in it: keeping more again reads
  -- the source once more (the import takes only days the archive keeps). With
  -- the default the fingerprint stays as before, so nothing is read again.
  local kimp = M.KeepImportedDays and M.KeepImportedDays()
  if kimp and kimp < (M.C.PRUNE_DAYS or 730) then fp = tostring(fp) .. ":k" .. kimp end
  local per = M.db.config.impSrc and M.db.config.impSrc[src.name]
  local last = per and per[M.RealmKey()]
  if not force and last and last.fp == fp then nextSource(); return end
  if M._analysisJob then
    C_Timer.After(2, function() runNext(q, i, force, tries) end)
    return
  end
  if M._importJob then
    -- the archive clean-up runs (M.RunArchiveJob): wait for it
    if M._archiveJob then
      C_Timer.After(2, function() runNext(q, i, force, tries) end)
    else
      M._importChain = nil                  -- foreign job (shouldn't happen) -> bail
    end
    return
  end
  M._importNext = nextSource
  M._importJob = coroutine.create(function() runImport(src, handle, fp, force) end)
  ensureFrame():Show()
end

-- ===== gear keys with a suffix number -> suffix text (once) ===================
-- Data.lua "Gear with a random suffix". Runs on the frame pump above, ahead of
-- the sources: EnsureAnalysis waits while M._importJob is set, so nothing walks
-- the archive with pairs() while keys move. Per realm the number keys are
-- collected in one frame (a cheap walk: "gr..." ending in a digit) and moved a
-- few thousand per frame. Every step runs under pcall, a key that fails stays
-- where it is, and the stamp is set either way: one try, an error must not
-- come back at every login.
local function gearKeysOf(store)
  local keys, n = {}, 0
  if type(store) == "table" then
    for key in pairs(store) do
      if type(key) == "string" then
        local b1, b2 = key:byte(1, 2)
        local last = key:byte(-1)
        if b1 == 103 and b2 == 114 and last and last >= 48 and last <= 57 then   -- "gr" ... digit
          n = n + 1; keys[n] = key
        end
      end
    end
  end
  return keys
end

local function foldRange(store, keys, from, to)
  local moved = 0
  if type(store) ~= "table" then return 0 end
  for i = from, to do
    local key = keys[i]
    local target = M.GearKey(key)
    if target ~= key then
      local okKey, did = pcall(M.FoldGearKey, store, key, target)
      if okKey and did then moved = moved + 1 end
    end
  end
  return moved
end

local function foldGearKeys()
  local db = M.db
  local CHUNK = (M.C.IMPORT_CHUNK or 400) * 5
  local realms = {}
  for rk, store in pairs(db.realms or {}) do
    if type(store) == "table" then realms[#realms + 1] = rk end
  end
  local moved, ok = 0, true
  for _, rk in ipairs(realms) do
    local keys
    ok, keys = pcall(gearKeysOf, db.realms[rk])
    if not ok then break end
    if #keys > 0 then coroutine.yield() end
    local i, n = 1, #keys
    while i <= n do
      local to = math.min(n, i + CHUNK - 1)
      local okc, cnt = pcall(foldRange, db.realms[rk], keys, i, to)
      if not okc then ok = false; break end
      moved = moved + cnt
      i = to + 1
      if i <= n then coroutine.yield() end
    end
    if not ok then break end
  end
  pcall(M.FoldGearRefs)
  db.config.gearKeysFolded = 1
  if moved > 0 then
    M.DirtyAnalysis(false, false, "gear")
    M.Print(string.format("Gear with a random suffix (of the Eagle, of the Bear ...) carries its full name again: %d price histories put together.", moved))
  end
end

-- Login entry point AND "/midas import" (force = re-check despite fingerprint).
function M.ImportExternal(force)
  if not M.db then return end
  if M._importJob then
    -- the archive clean-up runs: the import follows it
    if M._archiveJob then
      M._importChain = true
      C_Timer.After(2, function() M.ImportExternal(force) end)
    end
    return
  end
  -- M._importChain: the imports of this call are under way (Data.lua M.PruneAuto
  -- waits for them); cleared when the queue is through
  M._importChain = true
  -- once, ahead of the sources: suffix numbers in the archive become text
  if not (M.db.config and M.db.config.gearKeysFolded) and not M._gearFoldRan then
    M.db.config = M.db.config or {}
    local any = false
    for _, store in pairs(M.db.realms or {}) do
      if type(store) == "table" and next(store) ~= nil then any = true; break end
    end
    if not any then
      -- empty archive (fresh install): nothing to move
      if M.FoldGearRefs then pcall(M.FoldGearRefs) end
      M.db.config.gearKeysFolded = 1
    else
      if M._analysisJob then
        C_Timer.After(2, function() M.ImportExternal(force) end)
        return
      end
      M._gearFoldRan = true
      M._importNext = function() M.ImportExternal(force) end
      M._importJob = coroutine.create(foldGearKeys)
      ensureFrame():Show()
      return
    end
  end
  local q = {}
  for i = 1, #sources do
    local ok, av = pcall(sources[i].Available)
    if ok and av then q[#q + 1] = sources[i] end
  end
  if #q == 0 then
    M._importChain = nil
    if force == true then M.Print("import: no other price-database addon found (Auctionator, aux).") end
    return
  end
  runNext(q, 1, force, 0)
end

-- After a scan another addon ran (ScannerModern.lua reads its list per item
-- ID): that addon files gear with a random suffix per variant, and those rows
-- reach the archive only through the import. So the import follows the scan
-- instead of waiting for the next login. Auctionator writes its prices over
-- many frames (Database.ticker): the import starts once it is through.
-- force = "scan": past the fingerprint, without the "nothing new" chat lines.
function M.ImportAfterScan()
  if not M.db or M._importAfter then return end
  M._importAfter = true
  local tries = 0
  local function go()
    tries = tries + 1
    local adb = type(Auctionator) == "table" and Auctionator.Database
    local tk = type(adb) == "table" and adb.ticker
    local busy = false
    if type(tk) == "table" and type(tk.IsCancelled) == "function" then
      local ok, done = pcall(tk.IsCancelled, tk)
      busy = ok and not done
    end
    if busy and tries < 30 then C_Timer.After(2, go); return end
    M._importAfter = nil
    M.ImportExternal("scan")
  end
  C_Timer.After(5, go)
end
