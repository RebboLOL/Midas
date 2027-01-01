-- Midas – Core: namespace, constants, helpers, events, slash, init
local ADDON, M = ...
M.version = "1.4.15"
-- Folders of this Midas that may share the namespace. A folder gets M only
-- with the same version stamp: an old Midas_UI next to a new base stays off
-- instead of half-working. Asking again gives M again. A module folder (true
-- below) also needs the window: while Midas_UI has not linked (no M.Theme) it
-- stays off without a word - the note names only folders with another stamp.
-- The folders load before the login; with LOGIN the link closes: it answers
-- nil from then on, notes nothing, and the global name goes.
local LINKED = { Midas_UI = false, Midas_Ledger = true, Midas_Crafting = true }
M.linkMismatch = {}                  -- folder -> its stamp, for the login note
M.__midas = M                        -- one-folder install: the guard line finds M
local linkOpen = true
local function link(addon, build)
  if not linkOpen then return nil end
  if type(addon) ~= "string" or LINKED[addon] == nil then return nil end
  if build ~= M.version then M.linkMismatch[addon] = tostring(build); return nil end
  if LINKED[addon] and not M.Theme then return nil end
  return M
end
Midas_Link = link
-- community server: Help tab, the get-started tour, what's new and /midas discord
M.DISCORD_URL = "https://discord.gg/CfZgeyxAn5"

-- "/midas perf": what Midas did in the background over 15 seconds. The modules
-- only count (tooltip rebuilds, chart draws, analysis builds, sync merges).
-- runs = finished analysis builds (full: every item, part: the changed ones),
-- items = items a build worked out again, why = what asked for a rebuild
-- (M.DirtyAnalysis / M.DirtyItems, one count per call and reason).
M.perf = { tip = 0, tipMs = 0, build = 0, chart = 0, runs = 0, runMs = 0, sync = 0,
           full = 0, part = 0, items = 0, why = {} }
function M.PerfReport()
  if M._perfRun then M.Print("perf: already measuring.") return end
  M._perfRun = true
  local secs, P, was, wasWhy = 15, M.perf, {}, {}
  for k, v in pairs(P) do if type(v) == "number" then was[k] = v end end
  for k, v in pairs(P.why) do wasWhy[k] = v end
  M.Print("perf: measuring for " .. secs .. " seconds - hover a few items now.")
  C_Timer.After(secs, function()
    M._perfRun = nil
    local function d(k) return P[k] - was[k] end
    M.Print(string.format("perf: item tooltips rebuilt %d times (%.1f per second), Midas lines built %d times, chart drawn %d times, %.1f ms in total",
      d("tip"), d("tip") / secs, d("build"), d("chart"), d("tipMs")))
    M.Print(string.format("perf: market analysis rebuilt %d times (%d full, %d partial, %d items recalculated, %.0f ms), sync messages merged %d, frame rate now %.0f",
      d("runs"), d("full"), d("part"), d("items"), d("runMs"), d("sync"), (GetFramerate and GetFramerate()) or 0))
    local why = {}
    for k, v in pairs(P.why) do
      local n = v - (wasWhy[k] or 0)
      if n > 0 then why[#why + 1] = k .. " " .. n end
    end
    table.sort(why)
    M.Print("perf: changes " .. (why[1] and table.concat(why, ", ") or "none"))
  end)
end

-- Parameters (identical to the Excel analysis) -------------------------------
M.C = {
  SCAN_DAY_0 = time({ year = 2020, month = 1, day = 1, hour = 0 }), -- day-0 epoch
  QTY_REF    = 20,    -- average qty at which liquidity counts as "full"
  DAYS_REF   = 10,    -- days of data needed for full confidence
  MARGIN_CAP = 1.5,   -- cap the margin in the score (150%)
  MIN_DAYS   = 4,     -- minimum scans before an item gets rated
  -- Fair price v3: trimmed market base + bounded sell-odds lift.
  -- Base = recency-weighted average of the daily lowest buyouts over the last
  -- FAIR_BASE_DAYS, EXCLUDING up-outlier days (low > median x FAIR_TRIM): those are
  -- asks that sit in the AH without meeting demand and must not inflate Fair.
  -- The sell-odds curve (logistic in ln(ask / 7-day floor), anchored per liquidity
  -- class at MEASURED sell-through of real outcomes: shipped prior + own log) may
  -- then LIFT Fair up to FAIR_LIFT_MAX when sales prove buyers pay more -- but it
  -- never cuts Fair below the trimmed base (oversupply is fixed by posting less,
  -- not by fire-sale pricing; the displayed odds carry that truth instead).
  FAIR_TARGET    = 0.50,  -- target sell chance per listing for the odds lift
  FAIR_SLOPE     = 3.0,   -- logit slope per ln(price ratio); prior until enough own data
  FAIR_BASE_DAYS = 14,    -- window of the trimmed short-term average
  FAIR_TRIM      = 1.50,  -- drop days with low > median x this (no-demand ask spikes)
  FAIR_SHIFT_DAYS = 3,    -- that many scan days in a row above the line, up to the
                          -- newest one, are a new price level and stay in the base
  FAIR_LIFT_MAX  = 1.10,  -- odds may lift Fair at most this far above the base: Fair
                          -- must hug the (spike-cleaned) market level, not ride a cap
  FAIR_OVER_REALIZED = 1.10, -- reality brake: MAX headroom above the MEASURED clearing
                          -- ratio (own sales, else class). Scaled by record strength in
                          -- Logic.lua -- a record at ~target odds pins Fair AT the
                          -- clearing level; only a much stronger one earns the full
                          -- headroom. The logistic curve must never extrapolate a
                          -- "50% odds" price far beyond anything that ever sold.
  FAIR_PRIOR_N   = 24,    -- weight (pseudo-listings) of the shipped prior per class
  FAIR_PRIOR = {          -- measured on real Soulseeker data, 2026-07: sell-through S
    Fast     = { S = 0.41, r = 1.31, rs = 1.31 }, -- at typical ask ratio r (ask/floor7);
    Steady   = { S = 0.50, r = 1.03, rs = 1.03 }, -- rs = median ratio of SOLD listings
    Slow     = { S = 0.24, r = 1.25, rs = 1.25 }, --      (where sales really cleared)
    Illiquid = { S = 0.10, r = 1.18, rs = 1.18 },
  },
  CURVE_DAYS     = 30,    -- outcome-counter bucket size (cur+prev spans ~30-60 days)
  QUICK_UNDERCUT = 0.02,  -- quick-sell price = min(cur, fair) undercut by this
  LIQ_FAST   = 300,       -- avg market qty -> Fast / Steady / Slow / Illiquid liquidity label
  LIQ_STEADY = 100,
  LIQ_SLOW   = 20,
  -- Top Picks today
  PICK_MIN_QTY   = 20,
  PICK_MIN_PRICE = 1000,  -- 0.10g in copper
  PICK_MIN_MOVE  = 500,   -- 0.05g in copper
  PICK_DELTA     = 0.15,  -- +/- 15%
  PICK_MAX       = 20,    -- max entries per side
  PICK_TRADEABLE_ONLY = true, -- only mats/consumables/recipes/ammo/bags/BoE gear (no junk)
  -- Ranking / filter (like opportunities.rank)
  RANK_MIN_QTY   = 5,
  RANK_MIN_PRICE = 100,   -- 0.01g
  RANK_TOP       = 100,
  PRUNE_DAYS     = 730,   -- history horizon: the default of "Keep history" (M.KeepDays)
  PRUNE_CHUNK    = 20000, -- daily values the archive clean-up looks at per frame (Data.lua M.Prune)
  -- Trades / sellability (mail-based)
  SELL_WINDOW    = 60,    -- rolling days used for the sellability rating
  SPEED_DAYS     = 14,    -- rolling days behind "~N/day", the units you sell per day
  SELL_MIN_N     = 3,     -- min sold+returned auctions before we rate an item
  SELL_HOT       = 0.85,  -- >= this sell-through -> "Underpriced" (probably too cheap)
  SELL_COLD      = 0.34,  -- <  this sell-through -> "Overpriced" (too expensive)
  TRADE_LOG_MAX  = 20000, -- hard cap on stored trade events (runaway backstop; the normal trim is TRADE_LOG_DAYS)
  -- Community sync (Comm.lua, invisible addon messages between Midas users)
  COMM_BPS       = 400,   -- outgoing byte budget per second (conservative; avoids the server throttle)
  COMM_MPS       = 2,     -- max outgoing messages per second
  COMM_PAYLOAD   = 240,   -- max payload bytes per message (255 hard limit)
  SYNC_DAYS      = 60,    -- manifest/backfill horizon in days
  SYNC_MIN_ROWS  = 200,   -- a day must look like a real scan to be pulled/served (orphan-day gate)
  SHARE_MIN_FRAC = 0.05,  -- drop non-guild lows below 5% of the known low (poison guard)
  ANALYSIS_CHUNK = 300,   -- items processed per frame by the background analyzer (Logic.lua) without a clock
  ANALYSIS_SLICE_MS = 6,  -- ...with debugprofilestop: milliseconds of analysis per frame
  IMPORT_CHUNK = 400,     -- items merged per frame by the foreign-addon import (Import.lua)
  TRADE_LOG_DAYS = 75,    -- trade-mail log retention: full SELL_WINDOW (60d) + slack
}

-- How long the price archive keeps a daily value (Settings > Advanced > Archive).
-- config.keepDays: 365, 180, 90 or 60 days; nil = PRUNE_DAYS (2 years).
-- config.keepImported: a daily value without an own scan (no ts: the server prices
-- of the companion app, Auctionator, aux and other imports) goes after 90, 30 or
-- 14 days; nil = as long as the rest. Any other value in the SavedVariables reads
-- as the default. Every window over the archive asks these two: the imports, the
-- guild sync and the clean-up (Data.lua M.Prune).
M.KEEP_DAYS = { 730, 365, 180, 90, 60 }
M.KEEP_IMPORTED = { 90, 30, 14 }
local function keepOf(v, list)
  for _, x in ipairs(list) do if v == x then return x end end
  return nil
end
function M.KeepDays()
  local c = M.db and M.db.config
  return (type(c) == "table" and keepOf(c.keepDays, M.KEEP_DAYS)) or M.C.PRUNE_DAYS
end
-- never longer than KeepDays: a row without a scan does not outlive the rest
function M.KeepImportedDays()
  local keep = M.KeepDays()
  local c = M.db and M.db.config
  local imp = type(c) == "table" and keepOf(c.keepImported, M.KEEP_IMPORTED)
  if imp and imp < keep then return imp end
  return keep
end
-- "2 years", "6 months", "14 days" (settings, chat lines)
local KEEP_LABEL = { [730] = "2 years", [365] = "1 year", [180] = "6 months", [90] = "3 months", [60] = "2 months" }
function M.KeepLabel(days)
  return KEEP_LABEL[days] or (tostring(days) .. " days")
end

local WD ={ "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
M.WD = WD

-- Output ---------------------------------------------------------------------
function M.Print(...)
  print("|cffFFD700Midas|r:", ...)
end

-- Internal bus ---------------------------------------------------------------
-- The data files say what happened, the window files listen: M.Fire names an
-- event, M.On subscribes to it. Subscribers run in the order they registered,
-- each on its own: an error goes to the error handler and the others still
-- run. A round calls the subscribers it started with; M.On and M.Off inside a
-- round count from the next one. A sticky event (DB_READY, LOGIN) reaches a
-- late subscriber at once, with the arguments it was fired with.
-- M.Wants(what) asks the listeners a yes/no question ("is anybody looking at
-- the analysis?"): M.SetWants registers an answer, any yes counts.
-- Events: DB_READY (M.db is set, before the login steps build anything),
-- LOGIN (fresh) (last step of the login; fresh = new install),
-- DATA_CHANGED (scope, now), BOOK_LIVE (id) (the open AH list brought a newer
-- offer book, Data.lua M.NoteLiveBook), ITEM_INFO (id), AH_SHOW, AH_CLOSED,
-- SCAN_STATE (active), SCAN_PROGRESS (frac, label), SCAN_WATCH (on),
-- SCAN_COMMITTED (kind, day, items, newDay), WEALTH_CHANGED (reset),
-- LEDGER_FLOW (kind, cat, d, id, unit, src), VENDOR_SALE (id, count, gold) (below 0 =
-- bought back), CONFIG_CHANGED (key), RECIPES_CHANGED,
-- DATALINK_CHANGED, SYNC_LOG (entry), KEYS_REMAPPED (fn),
-- PRICE_ALERT (key, cur, limit, below, name), MODULE_REGISTERED (id) (API.lua:
-- MidasAPI.RegisterModule queued a module, Modules.lua builds it),
-- MODULE_DISABLED (id), MODULE_ENABLED (id) (/midas modules reset).
local bus = { subs = {}, sticky = { LOGIN = true, DB_READY = true }, fired = {}, wants = {} }

local function busCall(fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then
    local h = geterrorhandler and geterrorhandler()
    -- a handler that throws itself must not end the round
    if h then pcall(h, err) end
  end
  return ok, err
end

function M.On(ev, fn)
  if type(ev) ~= "string" or type(fn) ~= "function" then return end
  local old, list = bus.subs[ev], {}
  if old then
    for i = 1, #old do
      if old[i] == fn then return end
      list[i] = old[i]
    end
  end
  list[#list + 1] = fn
  bus.subs[ev] = list
  local f = bus.fired[ev]
  if f then busCall(fn, unpack(f, 1, f.n)) end
end

function M.Off(ev, fn)
  local old = bus.subs[ev]
  if not old then return end
  local list = {}
  for i = 1, #old do
    if old[i] ~= fn then list[#list + 1] = old[i] end
  end
  bus.subs[ev] = (#list > 0) and list or nil
end

function M.Fire(ev, ...)
  if bus.sticky[ev] then bus.fired[ev] = { n = select("#", ...), ... } end
  local list = bus.subs[ev]
  if not list then return end
  for i = 1, #list do busCall(list[i], ...) end
end

function M.SetWants(what, fn)
  if type(what) ~= "string" or type(fn) ~= "function" then return end
  local list = bus.wants[what] or {}
  bus.wants[what] = list
  for i = 1, #list do
    if list[i] == fn then return end
  end
  list[#list + 1] = fn
end

function M.Wants(what)
  local list = bus.wants[what]
  if not list then return false end
  for i = 1, #list do
    local ok, yes = busCall(list[i])
    if ok and yes then return true end
  end
  return false
end

-- Work in slices ---------------------------------------------------------------
-- Long loops behind a scan (storing it, the copy for the companion app, the
-- rows for the guild) run here, WORK_MS per frame, one job after the other in
-- the order they came. M.Work(fn, fail): fn(tick) runs as a coroutine and calls
-- tick(n) after every n steps of its loop; tick hands the frame back when its
-- time is up. Never call it inside a pairs() walk over a table others write
-- to. The first slice runs at once, so a small job is done when M.Work returns.
-- fail(err) runs when fn breaks off with an error. A logout or /reload finishes
-- every open job before anything else is saved.
local WORK_MS = 6          -- milliseconds per frame
local WORK_CHECK = 10      -- steps between two looks at the clock
local WORK_BLIND = 400     -- steps per frame where the client has no clock
do
  local jobs, running, rush, from, steps = {}, false, false, 0, 0
  local function now() local c = rawget(_G, "debugprofilestop"); return c and c() end

  local function tick(n)
    steps = steps + (n or 1)
    if rush or steps < WORK_CHECK then return end
    local t = from and now()
    if t then
      steps = 0
      if t - from < WORK_MS then return end
    elseif steps < WORK_BLIND then return end
    coroutine.yield()
  end

  -- one slice of the first job; false = nothing left
  local function slice()
    local job = jobs[1]
    if not job then return false end
    running, from, steps = true, now(), 0
    local ok, err = coroutine.resume(job.co)
    running = false
    if ok and coroutine.status(job.co) ~= "dead" then return true end
    table.remove(jobs, 1)
    if not ok then
      if job.fail then busCall(job.fail, err) end
      busCall(error, err, 0)     -- reported like any other error
    end
    return jobs[1] ~= nil
  end

  local fr = CreateFrame("Frame")
  fr:Hide()
  fr:SetScript("OnUpdate", function(self) if not slice() then self:Hide() end end)
  fr:RegisterEvent("PLAYER_LOGOUT")
  fr:SetScript("OnEvent", function()
    rush, M._loggingOut = true, true
    if M.VariantStop then M.VariantStop("closed") end   -- what it has read needs no auction house
    while slice() do end
  end)

  function M.Work(fn, fail)
    jobs[#jobs + 1] = { co = coroutine.create(function() fn(tick) end), fail = fail }
    if rush and not running then while slice() do end return end
    if #jobs == 1 and not running then slice() end
    if jobs[1] then fr:Show() end
  end

  -- true while a job is open: the market analysis waits for it (Logic.lua)
  function M.Working() return jobs[1] ~= nil end
end

-- Folder notes -----------------------------------------------------------------
-- Once per session, 3 s after the login (the window folder has loaded by then
-- or not at all):
-- 1. folders that Midas_Link turned away for another version stamp. One stamp
--    for all: "A, B is from another version (1.4.0) than ...", different
--    stamps: "A (1.4.0), B (1.4.1) is from another version than ...".
-- 2. the window is not loaded, but the config shows it was used here before
--    (keys only the window writes). Said once at all (config.noUiNote); the
--    flag goes again as soon as the window loads. A profile that never had the
--    window gets no note.
local UI_TRACES = { "newsSeen", "uiX", "uiW", "minimapAngle" }

local function folderNotes()
  local mm = M.linkMismatch
  if next(mm) then
    local names = {}
    for name in pairs(mm) do names[#names + 1] = tostring(name) end
    table.sort(names)
    local same = true
    for i = 2, #names do
      if mm[names[i]] ~= mm[names[1]] then same = false; break end
    end
    local what
    if same then
      what = table.concat(names, ", ") .. " is from another version (" .. tostring(mm[names[1]]) .. ")"
    else
      local parts = {}
      for i = 1, #names do parts[i] = names[i] .. " (" .. tostring(mm[names[i]]) .. ")" end
      what = table.concat(parts, ", ") .. " is from another version"
    end
    M.Print(what .. " than Midas " .. M.version .. " and stays off. Please update all Midas folders together.")
  end
  local cfg = M.db and M.db.config
  if type(cfg) ~= "table" then return end
  if M.Theme then
    if cfg.noUiNote ~= nil then cfg.noUiNote = nil end
    return
  end
  if mm.Midas_UI or cfg.noUiNote then return end
  for _, k in ipairs(UI_TRACES) do
    if cfg[k] ~= nil then
      cfg.noUiNote = 1
      M.Print("the window (Midas_UI) is not loaded - prices are still recorded. Enable or reinstall Midas_UI to get the window back.")
      return
    end
  end
end

local folderNoted
M.On("LOGIN", function()
  -- every folder of this Midas has loaded: the link closes
  linkOpen = false
  if rawget(_G, "Midas_Link") == link then _G.Midas_Link = nil end
  if folderNoted then return end
  folderNoted = true
  C_Timer.After(3, folderNotes)
end)

-- Module handles -------------------------------------------------------------
-- A module (built in or another addon) is known by its handle. The registries
-- (tabs, settings, help, verbs, events) note in it what the module brought,
-- and every call into module code runs through M.ModuleCall: an error goes to
-- the error handler and counts, ten errors stop the module for the session.
-- M.ModuleHandle(id, def) -> handle | nil, err   id: [a-z][a-z0-9_]{1,23}, unique; "core", "ui", "midas" reserved,
--   "ledger" and "crafting" only for the built-in modules (def.builtin)
--   def = { name, version, author, builtin }
--   handle = { id, name, version, author, builtin, errors = 0, disabled = false,
--              tabs = {}, settings = {}, help = {}, verbs = {}, events = {} }
-- M.ModuleCall(handle, fn, ...) -> ok, ...        xpcall; error -> geterrorhandler, handle.errors + 1,
--   at 10 errors handle.disabled = true, one chat line "Midas: module <id> stopped after 10 errors
--   (/midas modules reset <id>).", M.Fire("MODULE_DISABLED", id); a disabled handle is not called
--   (returns false). A built-in module is never stopped: its errors count and reach the error
--   handler, the same error text at most once in 10 s. A call that works resets nothing.
-- M.ModuleReset(id) -> true | false   /midas modules reset <id>: errors 0, running again,
--   M.Fire("MODULE_ENABLED", id)
-- M.ModuleAct(handle, fn, ...) -> ok, ...   the same for a callback that answers the player (command,
--   menu row, link, click); only such a callback may switch the tab
-- M.ModuleCaller() -> owner, act   see below
-- M.Modules() -> handles in registration order;  M.Module(id) -> handle | nil
local MODULE_MAX_ERRORS = 10
local BUILTIN_REPORT_GAP = 10        -- seconds between two reports of the same built-in error
local modules = { list = {}, byId = {}, reserved = { core = true, ui = true, midas = true },
                  builtinOnly = { ledger = true, crafting = true } }

function M.ModuleHandle(id, def)
  if type(id) ~= "string" or #id > 24 or not id:match("^[a-z][a-z0-9_]+$") then return nil, "id" end
  if modules.reserved[id] then return nil, "reserved" end
  if modules.builtinOnly[id] and not (type(def) == "table" and def.builtin) then return nil, "reserved" end
  if modules.byId[id] then return nil, "taken" end
  if def ~= nil and type(def) ~= "table" then return nil, "def" end
  def = def or {}
  local h = { id = id, name = (type(def.name) == "string" and def.name ~= "") and def.name or id,
              version = def.version ~= nil and tostring(def.version) or nil,
              author = def.author ~= nil and tostring(def.author) or nil,
              builtin = def.builtin and true or false,
              errors = 0, disabled = false,
              tabs = {}, settings = {}, help = {}, verbs = {}, events = {} }
  modules.byId[id] = h
  modules.list[#modules.list + 1] = h
  return h
end

function M.Module(id) return modules.byId[id] end

function M.Modules()
  local out = {}
  for i = 1, #modules.list do out[i] = modules.list[i] end
  return out
end

-- xpcall handler: the installed error handler sees the error while the stack
-- of the failing code still stands (BugSack shows where it broke); a handler
-- that throws itself is caught
local function reportError(err)
  local eh = geterrorhandler and geterrorhandler()
  if eh then pcall(eh, err) end
  return err
end

local function clockNow() return (GetTime and GetTime()) or time() end

-- the xpcall handler of a built-in module: a lasting data fault (a broken
-- saved row hit by every refresh) reaches the error handler once in 10 s
local function builtinReporter(h)
  return function(err)
    local okS, key = pcall(tostring, err)
    if not okS then key = "?" end
    local now = clockNow()
    local seen = h._reported
    if not seen then seen = {}; h._reported, h._nReported = seen, 0 end
    local last = seen[key]
    if last and now - last < BUILTIN_REPORT_GAP then return err end
    if not last then
      h._nReported = h._nReported + 1
      if h._nReported > 64 then seen = {}; h._reported, h._nReported = seen, 1 end
    end
    seen[key] = now
    return reportError(err)
  end
end

-- an error as text: an error object whose __tostring fails gives a stand-in
local function errText(err)
  local ok, s = pcall(tostring, err)
  if ok and type(s) == "string" then return s end
  return "error object (" .. type(err) .. ")"
end

local function moduleDone(h, ok, ...)
  if ok then return true, ... end
  local err = errText((...))
  h.errors = h.errors + 1
  h.lastError = err
  if h.errors >= MODULE_MAX_ERRORS and not h.disabled and not h.builtin then
    h.disabled = true
    M.Print("module " .. h.id .. " stopped after " .. MODULE_MAX_ERRORS .. " errors (/midas modules reset " .. h.id .. ").")
    M.Fire("MODULE_DISABLED", h.id)
  end
  return false, err
end

-- the modules whose callbacks run right now, innermost last (a callback of
-- module A may call into module B); M.ModuleCaller names the innermost.
-- acts[i] = true: that callback answers something the player did (a command,
-- a click, a menu row) and may switch the tab; every other callback only reads.
-- An action never starts inside reading: M.ModuleAct called while a reading
-- callback (of any module) runs reads too - a refresh that runs a command or
-- clicks a widget of its own does not become the player's action.
local callers, acts = {}, {}

local function callDone(depth, ...)
  for i = #callers, depth, -1 do callers[i], acts[i] = nil, nil end
  return ...
end

local function moduleRun(act, h, fn, ...)
  if type(h) ~= "table" or h.disabled then return false, "disabled" end
  local n, args = select("#", ...), { ... }
  local depth = #callers + 1
  callers[depth], acts[depth] = h, (act and (depth == 1 or acts[depth - 1] == true)) and true or false
  local handler = reportError
  if h.builtin then
    h._reporter = h._reporter or builtinReporter(h)
    handler = h._reporter
  end
  return moduleDone(h, callDone(depth, xpcall(function() return fn(unpack(args, 1, n)) end, handler)))
end

-- M.ModuleCall(h, fn, ...) -> ok, ...: a callback that reads (build, refresh,
-- get, body, events, ...)
function M.ModuleCall(h, fn, ...) return moduleRun(false, h, fn, ...) end

-- M.ModuleAct(h, fn, ...) -> ok, ...: the same for a callback that answers the
-- player (command, menu row, link, click, setting changed by the player)
function M.ModuleAct(h, fn, ...) return moduleRun(true, h, fn, ...) end

-- /midas modules reset <id>: the module runs again with a clean count
function M.ModuleReset(id)
  local h = type(id) == "string" and modules.byId[id]
  if not h then return false end
  local was = h.disabled
  h.errors, h.disabled, h.lastError, h._reported, h._nReported = 0, false, nil, nil, nil
  h.stoppedSaid = nil
  if was then M.Fire("MODULE_ENABLED", h.id) end
  return true
end

-- M.ModuleCaller() -> owner, act: owner = the handle of the innermost module
-- callback that runs right now, act = it answers the player (M.ModuleAct);
-- without a callback: true, false while a navigating function of MidasAPI.UI
-- runs (OpenTab, OpenChart, ItemMenu raise M._apiNav around their call - a
-- timer or a frame script of another addon has no callback). Such a call is
-- no action: only the kit handed to a module's Build may move the window
-- from there, and only while the open window shows that module's own tab
-- (M.APINavOwner; UI.lua M.SelectTab, Nav.lua M.ModuleMayNavigate).
-- nil for the core and the player. The innermost callback decides: a reading
-- one that calls OpenTab stays handle, false.
M._apiNav = 0
function M.ModuleCaller()
  local depth = #callers
  local h = callers[depth]
  if h then return h, acts[depth] == true end
  if (tonumber(M._apiNav) or 0) > 0 then return true, false end
  return nil
end

-- M.APINav(fn, ...) -> ok: fn(...) with M._apiNav raised, taken down again
-- after an error too (the error goes to the error handler with its stack).
-- M.APINavFor(handle, fn, ...) the same for the kit bound to a module (the
-- one its Build got): M.APINavOwner() names that module while fn runs.
local navOwners = {}
local function apiNav(owner, fn, ...)
  local n, args = select("#", ...), { ... }
  M._apiNav = (tonumber(M._apiNav) or 0) + 1
  navOwners[#navOwners + 1] = owner
  local ok = xpcall(function() return fn(unpack(args, 1, n)) end, reportError)
  navOwners[#navOwners] = nil
  M._apiNav = math.max(0, M._apiNav - 1)
  return ok and true or false
end
function M.APINav(fn, ...) return apiNav(false, fn, ...) end
function M.APINavFor(h, fn, ...) return apiNav(type(h) == "table" and h or false, fn, ...) end
function M.APINavOwner()
  local h = navOwners[#navOwners]
  return h or nil
end

-- /midas modules: every module with what it brought, its errors and its state
-- (built-in ones first, then by id - the same list whatever the load order)
function M.PrintModules()
  if #modules.list == 0 then M.Print("no modules registered"); return end
  M.Print("modules:")
  local list = {}
  for i, h in ipairs(modules.list) do list[i] = h end
  table.sort(list, function(a, b)
    if a.builtin ~= b.builtin then return a.builtin end
    return a.id < b.id
  end)
  for _, h in ipairs(list) do
    -- an error text shows as it is: "|" doubled (no color codes; the texts of
    -- a module's table come escaped from MidasAPI.RegisterModule)
    print(string.format("   %s %s%s  -  tabs %d, options %d, help %d, verbs %d, errors %d, %s",
      h.id, h.version or "-", h.builtin and " (built in)" or "", #h.tabs, #h.settings, #h.help, #h.verbs,
      h.errors, h.disabled and "disabled" or "ok"))
    if h.lastError then
      print("      last error: " .. ((h.lastError:match("^[^\n]*") or ""):gsub("|", "||")))
    end
  end
end

-- Invalidate all derived, whole-archive analysis (ranked table, Top Picks, cached
-- last-scan-day). Called wherever the price archive or trade log changes. The last
-- finished analysis is KEPT and only marked stale (stale-while-revalidate): at the
-- AH, community sync merges arrive continuously, and dropping the tables on every
-- batch left Top Picks / Opportunities empty and "refreshing" forever. The next
-- TopPicks/RankAll call rebuilds in the background and swaps the result in.
-- Defined here in Core so the early-loading data/comm/vendor modules can call it.
-- keepLastDay: the caller did not move the newest full-scan day (or raised the
-- cached one itself), so M.LastScanDay keeps its answer instead of walking the
-- whole archive again.
-- pastSame: the change left every earlier day's row alone (live prices, quick
-- rows of today), so what was built from past days only - the Crafted line's
-- day costs (Crafting.lua M.CraftCostOn) - stays valid; M._pastGen counts the rest.
-- why: a short word for /midas perf ("scan", "sync", ...), "all" when not given.
--
-- This is the "everything" path: the next build works out every item again.
-- A change that touches known items goes through M.DirtyItems instead (below),
-- and the next build only redoes those. Which writer takes which path:
--   every item     own full / price scan (CommitScan: thousands of rows and the
--                  live prices of the realm go), archive clean-up (Prune), the
--                  one-off repairs, MergeImport, TrimBefore, the realm merge, the
--                  gear-key move, RepairTrades, SeedVendor, the Fair settings,
--                  the scan day rolling over, a trade log whose window moved
--   some items     quick scan, live prices, sync merges, foreign imports, spike
--                  cut and undo, new trade mail (its item ids, and the classes
--                  of the sell-odds curve it fed: M.DirtyClasses), vendor prices
--                  seen at a merchant, trade-window and vendor buys
function M.DirtyAnalysis(keepLastDay, pastSame, why)
  M._analysisStale = true   -- keep M._analysis on screen until the rebuild lands
  M._anFull       = true    -- the next build redoes every item (Logic.lua)
  M._anDirty      = nil
  M._anSoft       = nil
  M._anClasses    = nil
  M._rankCache    = nil
  if not keepLastDay then M._lastDayCache = nil end
  M._curveAnchor  = nil   -- sell-odds class anchors (Logic.lua) depend on trade data
  M._mCache       = nil   -- per-item metrics memo (Logic.lua)
  M._analysisGen  = (M._analysisGen or 0) + 1
  if not pastSame then M._pastGen = (M._pastGen or 0) + 1 end
  local P = M.perf
  if P then local w = (type(why) == "string") and why or "all"; P.why[w] = (P.why[w] or 0) + 1 end
end

-- What one item's numbers (M.Metrics and its place in the lists) read, so what
-- has to mark it here when it changes:
--   its own daily rows ...... Floor7, DemandBase (FAIR_* constants and the Fair
--                             half-life setting: those go through DirtyAnalysis)
--   its live price .......... M.FreshLive (MidasDB.live, when newer than its rows)
--   its trade outcomes ...... M.OutcomeCounts / M.RealizedSell by item id; the
--                             realized ratio also reads Floor7 of the plain id's
--                             rows, units per day the oldest day of the log
--   the class anchor ........ sell-odds counters of its liquidity class
--                             (M.CurveNote) -> M.DirtyClasses
--   Top Picks only .......... M.IsTradeable: item info and M.VendorPins (vendor
--                             price + Fair of the plain id)
--   today ................... the trade windows: a new scan day rebuilds all
-- A plain item id passes the mark on to its variants (gear "gr:id:..." keys),
-- which read its rows through VendorPins and the realized ratio.
-- keys: array of keys or set (key -> true). deep: the variants' own numbers
-- changed as well (trade outcomes by id), not only their Top Picks check.
-- pastSame as for DirtyAnalysis. Nothing in the analysis is thrown away: the
-- last lists stay on screen and the next build redoes just these items.
function M.DirtyItems(keys, why, pastSame, deep)
  if type(keys) ~= "table" then return end
  local d = M._anDirty
  local memo = M._mCache and M._mCache.items
  local idKeys = M._anIdKeys
  local rc = M._realizedCache and M._realizedCache[M.RealmKey()]
  local n = 0
  for k, v in pairs(keys) do
    local key = (v == true) and k or v
    if key ~= nil then
      key = tostring(key)
      if not d then d = {}; M._anDirty = d end
      d[key] = true
      n = n + 1
      if memo then memo[key] = nil end
      local id = tonumber(key)
      if id and tostring(id) == key then
        -- a realized ratio reads this id's rows: the sales cache is rebuilt.
        -- No sales cache right now (a trade booking drops it without naming
        -- items) = the id may have sold: its variants' numbers go as well.
        local sold = (not rc) or (rc[id] and true or false)
        if rc and rc[id] then M._realizedCache = nil; rc = nil end
        local vk = idKeys and idKeys[id]
        if vk then
          for k2 in pairs(vk) do
            d[k2] = true
            if memo and (deep or sold) then memo[k2] = nil end
          end
        elseif memo and (deep or sold) and not idKeys then
          M._mCache = nil; memo = nil      -- variants unknown yet: all go
        end
      end
    end
  end
  if n == 0 then return end
  M._analysisStale = true
  M._rankCache    = nil
  M._analysisGen  = (M._analysisGen or 0) + 1
  if not pastSame then M._pastGen = (M._pastGen or 0) + 1 end
  local P = M.perf
  if P then local w = why or "item"; P.why[w] = (P.why[w] or 0) + 1 end
end

-- The sell-odds counters of these liquidity classes moved (Trades.lua
-- M.CurveNote): every item of the class reads that anchor. classes = set
-- (class -> true); classes.all = the counters rolled over, every class.
-- Nothing is walked here: the class counter (M._classGen) makes every memo
-- entry of the class stale (Logic.lua M.Metrics), and the next build looks
-- the class's items up in its own slices (M._anClasses).
function M.DirtyClasses(classes, why)
  if type(classes) ~= "table" or next(classes) == nil then return end
  if classes.all then M.DirtyAnalysis(true, false, why); return end
  M._curveAnchor = nil
  local cg = M._classGen
  if not cg then cg = {}; M._classGen = cg end
  local ac = M._anClasses
  if not ac then ac = {}; M._anClasses = ac end
  for c in pairs(classes) do
    cg[c] = (cg[c] or 0) + 1
    ac[c] = true
  end
  M._analysisStale = true
  M._rankCache    = nil
  M._analysisGen  = (M._analysisGen or 0) + 1
  M._pastGen      = (M._pastGen or 0) + 1
  local P = M.perf
  if P then local w = why or "class"; P.why[w] = (P.why[w] or 0) + 1 end
end

-- Same price again from the auction house (Data.lua M.ObserveLive): only its
-- time moved. Not worth a build of its own - the next build of any kind takes
-- these items along.
function M.DirtySoft(key)
  local s = M._anSoft
  if not s then s = {}; M._anSoft = s end
  key = tostring(key)
  s[key] = true
  -- the variants' Top Picks check reads this item's Fair (M.VendorPins)
  local id = tonumber(key)
  local vk = id and M._anIdKeys and M._anIdKeys[id]
  if vk then for k2 in pairs(vk) do s[k2] = true end end
end

-- Money: copper -> short text ------------------------------------------------
function M.Money(copper)
  copper = math.floor((copper or 0) + 0.5)
  local g = math.floor(copper / 10000)
  local s = math.floor((copper % 10000) / 100)
  local c = copper % 100
  if g > 0 then return string.format("|cffffd70a%d|rg %02ds", g, s) end
  if s > 0 then return string.format("%ds %02dc", s, c) end
  return string.format("%dc", c)
end

-- like Money, but WITHOUT embedded color codes (so the cell/text color wins)
function M.MoneyPlain(copper)
  copper = math.floor((copper or 0) + 0.5)
  local g = math.floor(copper / 10000)
  local s = math.floor((copper % 10000) / 100)
  local c = copper % 100
  if g > 0 then return string.format("%dg %02ds", g, s) end
  if s > 0 then return string.format("%ds %02dc", s, c) end
  return string.format("%dc", c)
end

-- Settings > "Coin icons": item tooltips show the game's gold/silver/copper
-- icons instead of the g/s/c letters (opt-in, config.coinIcons). CoinIcons
-- turns every "12g 05s" in a text into "12[gold] 5[silver]".
local COIN_ICON = {
  g = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t",
  s = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t",
  c = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t",
}
function M.CoinIcons(txt)
  -- a color code's hex digits may run straight into the amount ("|cffFDCC619g"):
  -- mark the code's end so only the amount itself gets matched
  txt = txt:gsub("(|c%x%x%x%x%x%x%x%x)", "%1\001")
  txt = txt:gsub("%f[%w](%d+)([gsc])%f[%A]", function(n, u)
    return tonumber(n) .. COIN_ICON[u]
  end)
  return (txt:gsub("\001", ""))
end
function M.CoinIconsOn()
  return M.db and M.db.config and M.db.config.coinIcons == true
end
-- tooltip money: MoneyPlain, or the coin icons when switched on
function M.MoneyTip(copper)
  if M.CoinIconsOn() then return M.CoinIcons(M.MoneyPlain(copper)) end
  return M.MoneyPlain(copper)
end
-- tooltip money with gold-tinted gold (like Money); icons need no tint
function M.MoneyTipGold(copper)
  if M.CoinIconsOn() then return M.CoinIcons(M.MoneyPlain(copper)) end
  return M.Money(copper)
end

-- Time / days ----------------------------------------------------------------
function M.GetScanDay()
  return math.floor((time() - M.C.SCAN_DAY_0) / 86400)
end

-- "4g50s" / "4.5" (bare number = gold) / "120s" / "45000c" -> copper, nil on junk.
-- A trailing number after the last unit means the NEXT SMALLER unit:
-- "7g50" = 7g 50s, "7s50" = 7s 50c (it used to be swallowed silently).
function M.ParseMoney(txt)
  if type(txt) ~= "string" then return nil end
  txt = txt:lower():gsub("%s+", ""):gsub(",", ".")
  if txt == "" then return nil end
  local g = tonumber(txt:match("([%d%.]+)g"))
  local s = tonumber(txt:match("(%d+)s"))
  local c = tonumber(txt:match("(%d+)c"))
  if not (g or s or c) then
    local plain = tonumber(txt)
    if not plain or plain <= 0 then return nil end
    return math.floor(plain * 10000 + 0.5)
  end
  local tail = tonumber(txt:match("[gsc](%d+%.?%d*)$"))
  if tail then
    if c then                                   -- nothing smaller than copper
    elseif s then c = tail
    elseif g then s = tail end
  end
  local v = math.floor((g or 0) * 10000 + (s or 0) * 100 + (c or 0) + 0.5)
  return v > 0 and v or nil
end

function M.DayLabel(day) -- e.g. "Jun 05"
  return date("%b %d", day * 86400 + M.C.SCAN_DAY_0)
end

-- the same day with its weekday, e.g. "Wed Dec 02" (item price chart: date
-- axis and hover read-outs; texts and chat lines keep M.DayLabel)
function M.DayLabelW(day)
  return date("%a %b %d", day * 86400 + M.C.SCAN_DAY_0)
end

-- The time of day the way the game's own clock shows it (its "24 hour mode",
-- a click on the clock at the minimap): "14:05" or "2:05 PM". sec = with
-- seconds, tight = "2:05pm" for a narrow column. A client that does not answer
-- keeps the 24 hours.
function M.Clock24()
  local get = (C_CVar and C_CVar.GetCVar) or GetCVar
  if not get then return true end
  local ok, v = pcall(get, "timeMgrUseMilitaryTime")
  return not ok or v ~= "0"
end

function M.Clock(ts, sec, tight)
  if M.Clock24() then return date(sec and "%H:%M:%S" or "%H:%M", ts) end
  if tight then return (date("%I:%M%p", ts):gsub("^0", ""):lower()) end
  return (date(sec and "%I:%M:%S %p" or "%I:%M %p", ts):gsub("^0", ""))
end

-- From-to: "14:00-17:00" or "2:00-5:00 PM" (AM / PM once when both ends share
-- it). short drops the minutes of a full hour: "14-17", "2-5 PM".
function M.ClockSpan(a, b, short)
  local h24 = M.Clock24()
  local function part(t, mark)
    local full = short and date("%M", t) == "00"
    if h24 then return date(full and "%H" or "%H:%M", t) end
    local s = date(full and "%I" or "%I:%M", t):gsub("^0", "")
    return mark and (s .. " " .. date("%p", t)) or s
  end
  local both = h24 or date("%p", a) ~= date("%p", b)
  return part(a, both) .. "\226\128\147" .. part(b, true)
end

-- ===== Realm name ============================================================
-- WoW Forever hides the realm since its hotfix of 20.11.2026: GetRealmName()
-- and GetNormalizedRealmName() answer "" and GetRealmID() 0. Every store keys
-- by realm, so Midas names it itself: the client's answer while there is one
-- (kept per character in MidasDB.realmSeen, by player GUID), else the realm
-- this character is stored under, else the realm of its ruleset the account
-- played on last (one auction house per ruleset; a Forever beta realm may hold
-- more characters, but not the latest). Without any of these: "Forever
-- <region> <ruleset>", which ends in its ruleset like the client's own names
-- ("CAMWOW EU5 Realm 7 PvE"). The character's entry, stored under that realm
-- at login, keeps the answer the same from then on.
local function secret(v) return issecretvalue and issecretvalue(v) end

-- the realm the client names, or nil when it names none
function M.ClientRealm()
  local r = GetRealmName and GetRealmName()
  if type(r) ~= "string" or secret(r) or not r:find("%S") then return nil end
  return r
end

-- the ruleset a realm name ends in, any case ("... PvE", "... PVP"), or nil.
-- RP-PvP realms spell theirs in two words ("CAMWOW EU4 Realm 9 RP PvP"): up to
-- 1.3.3 only the last one was read, which made them PvP realms - their scans
-- went to the PvP market of midasmarket.app and its prices came back.
local RULESET_WORDS = { pve = "PvE", pvp = "PvP", rp = "RP", rppvp = "RPPvP", hardcore = "Hardcore" }
function M.RealmRuleset(realm)
  if type(realm) ~= "string" then return nil end
  local a, b = realm:match("(%a+)[%s%-]+(%a+)%s*$")
  if a and a:lower() == "rp" and b:lower() == "pvp" then return "RPPvP" end
  local tail = realm:match("(%a+)%s*$")
  return tail and RULESET_WORDS[tail:lower()] or nil
end

-- the ruleset from the game rules (WoW Forever), nil when the client cannot tell
local function rulesRuleset()
  local GR, E = C_GameRules, Enum and Enum.GameRule
  if not (GR and GR.IsGameRuleActive and E) then return nil end
  local function on(rule)
    if rule == nil then return nil end
    local ok, v = pcall(GR.IsGameRuleActive, rule)
    if ok and not secret(v) and type(v) == "boolean" then return v end
  end
  if on(E.HardcoreRuleset) then return "Hardcore" end
  local pvp, rp = on(E.PvPRuleset), on(E.RPRuleset)
  if pvp == nil or rp == nil then return nil end
  if rp then return pvp and "RPPvP" or "RP" end
  return pvp and "PvP" or "PvE"
end

local REGIONS = { "US", "KR", "EU", "TW", "CN" }
local function regionCode()
  return GetCurrentRegion and REGIONS[GetCurrentRegion()] or "?"
end

local function playerGUID()
  local g = UnitGUID and UnitGUID("player")
  if type(g) == "string" and not secret(g) and g ~= "" then return g end
end

-- realm part of a stored character key "<name>-<realm>" ("" in the keys
-- Midas 1.3.2 wrote while the realm was hidden), nil for anything else
local function keyRealm(ck)
  return type(ck) == "string" and ck:match("^[^%-]*%-(.*)$") or nil
end
M.KeyRealm = keyRealm

-- newest bag, bank, mail or auction reading of a stored character (0 = none)
local CHAR_TS = { "bagsTs", "bankTs", "mailTs", "auctionsTs", "pendingTs" }
local function charLast(c)
  local t = 0
  if type(c) == "table" then
    for _, f in ipairs(CHAR_TS) do t = math.max(t, tonumber(c[f]) or 0) end
  end
  return t
end

-- the realm a character is stored under ("<full name>-<realm>"); with several
-- (an old entry of the same name on a Forever beta realm), the one of its
-- ruleset, then the one it played on last
local function storedRealm(chars, full, ruleset)
  local pre, cands = full .. "-", {}
  for ck, c in pairs(chars) do
    if type(ck) == "string" and #ck > #pre and ck:sub(1, #pre) == pre then
      local r = ck:sub(#pre + 1)
      if r:find("%S") then cands[#cands + 1] = { r = r, t = charLast(c) } end
    end
  end
  if #cands <= 1 then return cands[1] and cands[1].r end
  if ruleset then
    local keep = {}
    for _, x in ipairs(cands) do if M.RealmRuleset(x.r) == ruleset then keep[#keep + 1] = x end end
    if #keep > 0 then cands = keep end
  end
  local best, bt
  for _, x in ipairs(cands) do
    if not best or x.t > bt or (x.t == bt and x.r < best) then best, bt = x.r, x.t end
  end
  return best
end
M.StoredRealm = storedRealm

-- the realm of this ruleset the account played on last: the newest reading of
-- its characters or offer-book scan there; ties go to the realm with more
-- characters. A Forever beta realm can hold the most characters, never the
-- latest activity.
local function realmOfRuleset(db, chars, ruleset)
  if not ruleset then return nil end
  local last, count = {}, {}
  for ck, c in pairs(chars) do
    local r = keyRealm(ck)
    if r and r:find("%S") and M.RealmRuleset(r) == ruleset then
      count[r] = (count[r] or 0) + 1
      last[r] = math.max(last[r] or 0, charLast(c))
    end
  end
  -- the offer books, old (depth) and compact (book, 1.3.8) alike
  for _, depth in ipairs({ db and type(db.depth) == "table" and db.depth or {},
                           db and type(db.book) == "table" and db.book or {} }) do
    for key, d in pairs(depth) do
      local r = type(key) == "string" and key:match("^(.-) %a+$")   -- "<realm> <Faction>"
      if r and last[r] and type(d) == "table" then last[r] = math.max(last[r], tonumber(d.ts) or 0) end
    end
  end
  local best, bt, bn
  for r, t in pairs(last) do
    local n = count[r]
    if not best or t > bt or (t == bt and (n > bn or (n == bn and r < best))) then best, bt, bn = r, t, n end
  end
  return best
end

-- The realm every store keys by. Second value: where the name comes from -
-- "client", "kept" (the client's last answer), "char" (own entry),
-- "ruleset" or "new".
local realmCache, realmKept
function M.RealmName()
  local r = M.ClientRealm()
  local db = type(MidasDB) == "table" and MidasDB or nil
  if r then
    if db and r ~= realmKept then
      local g = playerGUID()
      if g then
        if type(db.realmSeen) ~= "table" then db.realmSeen = {} end
        db.realmSeen[g] = r
        realmKept = r
      end
    end
    return r, "client"
  end
  if realmCache then return realmCache[1], realmCache[2] end
  local g = playerGUID()
  local kept = db and g and type(db.realmSeen) == "table" and db.realmSeen[g]
  local name, src
  if type(kept) == "string" and kept:find("%S") then
    name, src = kept, "kept"
  else
    local chars = db and type(db.chars) == "table" and db.chars or {}
    local rs = rulesRuleset()
    name, src = storedRealm(chars, M.PlayerFullName(), rs), "char"
    if not name then name, src = realmOfRuleset(db, chars, rs), "ruleset" end
    if not name then
      name = (M.CLIENT_FLAVOR == "forever" and "Forever " or "Classic ") .. regionCode() .. (rs and (" " .. rs) or "")
      src = "new"
    end
  end
  -- answered once per session (the saved data is there from login on)
  if db then realmCache = { name, src } end
  return name, src
end

-- Current realm key: realm + faction (every faction has its own auction house).
-- Always built from Midas' own realm name (M.RealmName). Up to 1.2.25 a loaded Auctionator
-- supplied the key instead ("PvP" on WoW Forever), which split one account's
-- characters as soon as Auctionator was on for some and off for others -
-- M.AdoptBorrowedKeys moves data stored under such a key home.
function M.RealmKey()
  local realm = M.RealmName()
  local faction = UnitFactionGroup("player")
  if faction and faction ~= "Neutral" then
    return realm .. " " .. faction
  end
  return realm
end

-- Neutral auction houses (Booty Bay, Gadgetzan, Everlook) are a market of their
-- own: other prices and a 15% cut instead of 5%. Their scans and prices are kept
-- under a separate key that no list, chart or sync ever reads. Detected by the
-- zone the player stands in while the AH is open - no faction AH shares one.
local NEUTRAL_MAPS = {
  [1434] = true, [1446] = true, [1452] = true,               -- Era: Stranglethorn Vale, Tanaris, Winterspring
  [224] = true, [210] = true, [71] = true, [83] = true,      -- modern maps: Stranglethorn, Cape, Tanaris, Winterspring
}
function M.InNeutralZone()
  if not (C_Map and C_Map.GetBestMapForUnit) then return false end
  local ok, id = pcall(C_Map.GetBestMapForUnit, "player")
  local hops = 0
  while ok and type(id) == "number" and hops < 6 do
    if NEUTRAL_MAPS[id] then return true end
    local info = C_Map.GetMapInfo and C_Map.GetMapInfo(id)
    id = info and info.parentMapID
    hops = hops + 1
  end
  return false
end

-- Second sign: the auctioneer. Faction auction houses are run by Horde or
-- Alliance NPCs, the neutral ones by the Steamwheedle Cartel (no faction group).
-- nil = no auctioneer to ask (no "npc" unit). The zone check alone missed some
-- neutral visits on WoW Forever (their scans landed in the Horde market, 22./23.11.2026).
function M.NeutralAuctioneer()
  if not (UnitExists and UnitFactionGroup and UnitExists("npc")) then return nil end
  local fg = UnitFactionGroup("npc")
  return fg ~= "Horde" and fg ~= "Alliance"
end

-- true while a neutral auction house is open (looked up once per visit)
function M.AtNeutralAH()
  if not M.AHOpen then return false end
  if M._ahNeutral == nil then
    M._ahNeutral = M.InNeutralZone() or M.NeutralAuctioneer() == true
    M._visitNeutral = M._ahNeutral
  end
  return M._ahNeutral
end

-- Where a scan being stored comes from. With the AH open: this AH. With it
-- closed: the last one visited - a quick or price scan cut short by closing the
-- AH is stored right after AUCTION_HOUSE_CLOSED and belongs to that visit.
function M.ScanFromNeutralAH()
  if M.AtNeutralAH() then return true end
  if M.AHOpen then return false end
  return M._visitNeutral == true
end

function M.NeutralKey() return M.RealmName() .. " Neutral" end
function M.IsNeutralKey(k) return type(k) == "string" and k:sub(-8) == " Neutral" end

-- An auction sale that paid the neutral 15% cut (the faction AH keeps 5%).
-- Below 1s the 1c rounding of the cut blurs the two rates.
function M.NeutralSale(e)
  return e.kind == "sold" and (e.gross or 0) >= 100 and (e.fee or 0) > e.gross * 0.10
end

-- Which auction house a trade of the log ran at: "f" = the faction AH, "n" = a
-- neutral one, nil = unknown (or no auction at all: vendor, trade window).
-- Trades.lua stamps e.house since 1.4.12; an older sale still shows it by its cut.
function M.TradeHouse(e)
  if e.src then return nil end
  if e.house then return e.house end
  if e.kind ~= "sold" or (e.gross or 0) < 100 then return nil end
  return M.NeutralSale(e) and "n" or "f"
end

-- WoW Forever characters carry a surname, which UnitName hands back as its
-- SECOND value (Era: the realm, nil for yourself). UnitNameUnmodified ignores
-- the "show my surname" display setting. Returns the full name and, when a
-- surname was found, the first name alone.
function M.PlayerFullName()
  local name, sur = (UnitNameUnmodified or UnitName)("player")
  if type(name) ~= "string" or name == "" or secret(name) then
    return UnitName("player") or "?", nil
  end
  if type(sur) ~= "string" or sur == "" or secret(sur)
     or sur == GetRealmName() or (GetNormalizedRealmName and sur == GetNormalizedRealmName()) then
    return name, nil
  end
  local tail = " " .. sur
  if name:sub(-#tail) == tail then return name, name:sub(1, #name - #tail) end
  return name .. tail, name
end

-- The client speaks surnames (WoW Forever): first names alone are not unique.
function M.SurnameClient()
  return (C_PlayerInfo and C_PlayerInfo.ShouldDisplaySurname) and true
    or (Constants and Constants.CharacterNameSeparatorConsts) and true or false
end

-- One canonical "<Name>-<Realm>" key per character, with the full two-part
-- name on WoW Forever. Without a surname from the client, a reported first
-- name that matches exactly ONE stored two-part character of this realm
-- reuses that key (the 1.2.4 beta-client fork guard).
function M.CharKey()
  local name, first = M.PlayerFullName()
  local realm = M.RealmName()
  local exact = name .. "-" .. realm
  local chars = M.db and M.db.chars
  if not chars or chars[exact] or first then return exact end
  local suffix, hit, n = "-" .. realm, nil, 0
  for key in pairs(chars) do
    if key:sub(-#suffix) == suffix then
      local kn = key:sub(1, #key - #suffix)
      if kn:sub(1, #name + 1) == name .. " " or name:sub(1, #kn + 1) == kn .. " " then
        hit = key; n = n + 1
      end
    end
  end
  if n == 1 then return hit end
  return exact
end

-- Where the scanned market lives, for exports/uploads: Era markets are per
-- realm + faction; Forever mega-realms are grouped by region + ruleset later.
function M.MarketInfo()
  local realm, src = M.RealmName()
  -- Forever realm names end in their ruleset ("CAMWOW EU5 Realm 7 PvE"); while
  -- the client hides the realm (20.11.2026) the game rules can tell it too
  local ruleset = M.RealmRuleset(realm) or (src ~= "client" and rulesRuleset()) or "Normal"
  if C_GameRules and C_GameRules.IsHardcoreActive then
    local ok, hc = pcall(C_GameRules.IsHardcoreActive)
    if ok and hc then ruleset = "Hardcore" end
  end
  return {
    client = M.MODERN_AH and "forever" or "era",
    region = regionCode(),
    realm = realm,
    faction = UnitFactionGroup("player") or "Neutral",
    ruleset = ruleset,
  }
end

-- Hardcore wording for characters kept out of the total (graveyard, fallen,
-- died) and the revive on a living login: on by itself on Hardcore realms,
-- opt-in elsewhere (Settings) for players who play hardcore by their own
-- rules. Without it the same list reads neutral ("not counted").
function M.HCMode()
  if M.db and M.db.config and M.db.config.hcMode == true then return true end
  if C_GameRules and C_GameRules.IsHardcoreActive then
    local ok, hc = pcall(C_GameRules.IsHardcoreActive)
    if ok and hc then return true end
  end
  return M.RealmRuleset(M.RealmName()) == "Hardcore"
end

-- /midas market: what Midas detects as this character's market, plus the raw
-- client answers behind it (realm/region/game-rules APIs). Printed AND kept in
-- MidasDB.config.marketProbe[char] so the values can be read after a /reload.
function M.PrintMarketProbe()
  local mk = M.MarketInfo()
  local raw = {}
  local function put(k, v) raw[#raw + 1] = { k, tostring(v) } end
  put("GetRealmName", GetRealmName and GetRealmName())
  put("GetNormalizedRealmName", GetNormalizedRealmName and GetNormalizedRealmName())
  local rn, rsrc = M.RealmName()
  put("Midas realm", rn .. " (" .. rsrc .. ")")
  put("ruleset from game rules", rulesRuleset())
  put("GetCurrentRegion", GetCurrentRegion and GetCurrentRegion())
  put("GetCurrentRegionName", GetCurrentRegionName and GetCurrentRegionName())
  put("WOW_PROJECT_ID", WOW_PROJECT_ID)
  -- neutral auction house signs (only meaningful with the AH open)
  local okMap, mapID = false, nil
  if C_Map and C_Map.GetBestMapForUnit then okMap, mapID = pcall(C_Map.GetBestMapForUnit, "player") end
  put("map", okMap and mapID or "none")
  put("auctioneer faction", (UnitExists and UnitExists("npc")) and (UnitFactionGroup("npc") or "none") or "no auctioneer")
  put("neutral AH", M.AHOpen and tostring(M.AtNeutralAH()) .. " (zone " .. tostring(M.InNeutralZone())
    .. ", auctioneer " .. tostring(M.NeutralAuctioneer()) .. ")" or "AH closed")
  -- every zero-argument Is*/Get*/Has* getter the game-rules / seasons APIs offer
  for _, ns in ipairs({ "C_GameRules", "C_Seasons" }) do
    local t = _G[ns]
    if type(t) == "table" then
      local names = {}
      for name, fn in pairs(t) do
        if type(fn) == "function" and (name:match("^Is") or name:match("^Get") or name:match("^Has")) then
          names[#names + 1] = name
        end
      end
      table.sort(names)
      for _, name in ipairs(names) do
        local ok, a, b = pcall(t[name])
        put(ns .. "." .. name, ok and (tostring(a) .. (b ~= nil and (", " .. tostring(b)) or "")) or "error")
      end
    else
      put(ns, "missing")
    end
  end
  local d = M.BookOf and M.BookOf() or (M.db and M.db.depth and M.db.depth[M.RealmKey()])
  local n = 0
  if d and d.items then for _ in pairs(d.items) do n = n + 1 end end
  M.Print(string.format("market: %s / %s / %s / %s / %s   (realm key \"%s\")",
    mk.client, mk.region, mk.realm, mk.faction, mk.ruleset, M.RealmKey()))
  M.Print(string.format("last offer-book scan: %s, %d items",
    (d and d.ts) and date("%Y-%m-%d ", d.ts) .. M.Clock(d.ts) or "none", n))
  for _, r in ipairs(raw) do print("   " .. r[1] .. " = " .. r[2]) end
  if M.db and M.db.config then
    M.db.config.marketProbe = M.db.config.marketProbe or {}
    M.db.config.marketProbe[M.RealmKey() .. " / " .. (UnitName("player") or "?")] =
      { ts = time(), market = mk, raw = raw, scanTs = d and d.ts, scanItems = n }
  end
  M.Print("saved - /reload or log out so the values reach the saved-variables file.")
end

-- Events ---------------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("GET_ITEM_INFO_RECEIVED")
f:RegisterEvent("AUCTION_HOUSE_SHOW")
f:RegisterEvent("AUCTION_HOUSE_CLOSED")
f:SetScript("OnEvent", function(_, event, ...)
  if event == "PLAYER_LOGIN" then
    M.OnLogin()
  elseif event == "GET_ITEM_INFO_RECEIVED" then
    M.OnItemInfo(...)
  elseif event == "AUCTION_HOUSE_SHOW" or event == "AUCTION_HOUSE_CLOSED" then
    M._ahNeutral = nil
    if event == "AUCTION_HOUSE_SHOW" then
      -- decide right away, while the auctioneer is the "npc" unit; it holds for
      -- this visit and for what is stored once it closes (M.ScanFromNeutralAH)
      local zone, npc = M.InNeutralZone(), M.NeutralAuctioneer()
      M._visitNeutral = zone or npc == true
      M._ahNeutral = M._visitNeutral
      -- the zone said "faction AH", the auctioneer "neutral": keep the last few
      -- such visits for bug reports (why the zone check misses some)
      if not zone and npc == true and M.db and M.db.config then
        local okM, mapID = false, nil
        if C_Map and C_Map.GetBestMapForUnit then okM, mapID = pcall(C_Map.GetBestMapForUnit, "player") end
        local guid = UnitGUID and UnitGUID("npc")
        local log = M.db.config.neutralProbe or {}
        M.db.config.neutralProbe = log
        log[#log + 1] = { ts = time(), map = okM and mapID or nil,
          -- Creature-0-server-instance-zone-npcID-spawn
          npc = type(guid) == "string" and tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)")) or nil }
        while #log > 5 do table.remove(log, 1) end
      end
    end
    -- once per session: say why the Midas numbers don't follow this AH
    if event == "AUCTION_HOUSE_SHOW" and not M._neutralNoted then
      C_Timer.After(1, function()
        if M.AtNeutralAH() and not M._neutralNoted then
          M._neutralNoted = true
          M.Print("Neutral auction house: Midas keeps its prices apart - a scan here is stored separately and never changes your "
            .. (UnitFactionGroup("player") or "faction") .. " prices.")
        end
      end)
    end
  end
end)

function M.OnLogin()
  MidasDB = MidasDB or { version = 1, realms = {}, config = {} }
  MidasDB.realms = MidasDB.realms or {}
  MidasDB.config = MidasDB.config or {}
  MidasDB.chars = MidasDB.chars or {}
  MidasDB.vendor = MidasDB.vendor or {}
  MidasDB.watch = MidasDB.watch or {}
  MidasDB.nw = MidasDB.nw or {}
  MidasDB.nwi = MidasDB.nwi or {}      -- intraday net-worth tail per realm (1W chart)
  MidasDB.intra = MidasDB.intra or {}  -- intraday price tails per realm (1W chart)
  MidasDB.alerts = MidasDB.alerts or {}  -- price alerts per realm (Charts tab)
  -- item names remembered from scans, so the Charts search covers the whole
  -- archive instead of only items the game client happens to have cached
  MidasDB.names = MidasDB.names or {}
  do
    -- heal "" names older scans stored for uncached items (blank rows in the
    -- browse view); the bootstrap below refills them where the trade log knows.
    -- Weapons/armor are purged too: scanned gear names carry a random suffix
    -- ("of the Whale") that doubled up on gr:-keyed chart titles - the client
    -- cache serves gear names instead (CommitScan no longer stores them).
    -- M.IsGearItem asks C_Item on the modern client: with the global
    -- GetItemInfoInstant alone, gear names were never purged on WoW Forever.
    -- Purged once (gearNamesClean): from then on the only gear names in here
    -- are the ones the client gave for the item id (Logic.lua M.ItemName).
    local clean = MidasDB.config.gearNamesClean
    for id, nm in pairs(MidasDB.names) do
      if nm == "" or (not clean and M.IsGearItem(id)) then MidasDB.names[id] = nil end
    end
    MidasDB.config.gearNamesClean = 1
    local idx = MidasDB.trade and MidasDB.trade.nameIndex
    if idx then
      for nm, id in pairs(idx) do
        -- gear stays out here too: a mail names it with its suffix
        if type(id) == "number" and type(nm) == "string" and not MidasDB.names[id]
           and not M.IsGearItem(id) then
          MidasDB.names[id] = nm
        end
      end
    end
  end
  MidasDB.depth = MidasDB.depth or {}
  MidasDB.trade = MidasDB.trade or { log = {}, seen = {}, nameIndex = {} }
  -- every gold + item flow per character and day (Ledger.lua owns the layout)
  MidasDB.ledger = MidasDB.ledger or { v = 1 }
  -- recipes each character knows (Crafting.lua reads the profession windows)
  MidasDB.crafts = MidasDB.crafts or {}
  if MidasDB.config.share == nil then MidasDB.config.share = true end  -- community sync (opt-out)
  MidasDB.config.shareTrust = MidasDB.config.shareTrust or "all"
  -- cross-guild vicinity sync (SAY/YELL at the AH). Default on ("yell"); the hardened
  -- send pump keeps it under the client throttle. "/midas vicinity off" opts out.
  if MidasDB.config.vicinity == nil then MidasDB.config.vicinity = "yell" end
  M.db = MidasDB
  -- text size (Settings): before anything builds its font strings
  M.Fire("DB_READY")
  -- WoW Forever hides the realm since 20.11.2026: what 1.3.2 filed under an
  -- empty realm moves to the realm Midas names now, before anything else writes
  if M.AdoptHiddenRealm then M.AdoptHiddenRealm() end
  MidasDB.realmOf = nil   -- the first 1.3.3 test build kept guessed realms here
  -- 1.3.8: intraday tails and offer books as compact strings (Data.lua) - the
  -- old tables move over a few hundred items per frame, after the realm moves
  MidasDB.intra2 = MidasDB.intra2 or {}
  MidasDB.book = MidasDB.book or {}
  if M.MigrateStores then M.MigrateStores() end
  -- 1.3.12, once: recipe rows a quick scan stored with the crafted item's price
  -- (a few seconds after the login: the recipe data decodes on demand)
  if M.RepairRecipeRows then
    C_Timer.After(5, function()
      -- one try: an error must not come back at every login
      if M.db and not pcall(M.RepairRecipeRows) and M.db.config then
        M.db.config.recipeRowsFixed = 1
        if M.DirtyAnalysis then M.DirtyAnalysis(false, false, "repair") end   -- what it put right before the error
      end
      -- 1.3.15, once: prices read too low from grouped item-list rows (Live.lua)
      if M.db and M.RepairGroupedRows and not pcall(M.RepairGroupedRows) and M.db.config then
        M.db.config.groupRowsFixed = 1
        if M.DirtyAnalysis then M.DirtyAnalysis(false, false, "repair") end
      end
    end)
  end
  -- spike repairs (Data.lua): records past their keep time go
  if M.PruneCuts then pcall(M.PruneCuts) end
  if M.NWMigrate then M.NWMigrate() end   -- net worth history per realm+faction (1.2.1)
  if M.MergeForkedChars then M.MergeForkedChars() end   -- Forever short-name fork (1.2.4)
  -- server prices filed under tomorrow (Data.lua) hid today's scans
  if M.FoldFutureRows then pcall(M.FoldFutureRows) end
  if M.MergeImport then M.MergeImport() end
  -- One-shot: drop the old, sparse external import (guildmate data) by deleting
  -- every daily value before 27 May 2026; keeps the dense self-scanned history.
  if M.TrimBefore then
    M.TrimBefore(math.floor((time({ year = 2026, month = 5, day = 27, hour = 12 }) - M.C.SCAN_DAY_0) / 86400),
                 "20260611-drop-before-0527")
  end
  -- one-shot: clean phantom/incomplete trade entries logged by older builds
  if M.RepairTrades and M.db.config.tradeFix ~= "20260617" then
    M.db.config.tradeFix = "20260617"
    local fixed = M.RepairTrades()
    if fixed > 0 then M.Print("Trades: cleaned up " .. fixed .. " incomplete entries from older versions.") end
  end
  -- one-shot (v1.0.6): seed the sell-odds calibration from already-logged outcomes
  if M.SeedCurve and M.db.config.curveSeed ~= "20260723" then
    M.db.config.curveSeed = "20260723"
    local n = M.SeedCurve()
    if n > 0 then M.Print("Fair price calibrated from " .. n .. " of your logged auctions.") end
  end
  -- starter watchlist (1.2.7): one-shot seed for an EMPTY watchlist, so a new
  -- user starts from a proven base instead of a blank page. The set lives in
  -- Logic.lua (M.STARTER_WATCH); the Settings checkbox adds/removes it anytime.
  -- "fresh" = a genuinely new install (no news history, no price data): it gets
  -- the get-started tour below instead of the whole what's-new backlog.
  local fresh = (MidasDB.config.newsSeen == nil) and (next(MidasDB.realms) == nil)
  -- the Alt/Shift item shortcuts (UI.lua M.ModKey) start OFF on a new install;
  -- existing setups keep theirs (nil = on). One-shot: "fresh" stays true until
  -- the first scan, and a later login must not undo a user who switched them on.
  if MidasDB.config.modClicksInit == nil then
    if fresh and MidasDB.config.modClicks == nil then MidasDB.config.modClicks = false end
    MidasDB.config.modClicksInit = 1
  end
  if not MidasDB.config.starterDone then
    MidasDB.config.starterDone = 1
    if MidasDB.config.starterWatch ~= false and next(MidasDB.watch) == nil
       and M.ApplyStarterWatch then
      local n = M.ApplyStarterWatch(true)
      if n > 0 then
        M.Print("Watchlist: started you off with " .. n .. " proven items. Settings > \"Starter watchlist\" removes them again.")
      end
    end
  end
  -- onboarding milestones (1.2.13): one-shot cards keyed to the own-scan-DAY
  -- counter (UI.lua OB_STAGES; Data.lua bumps scanDays once per day with a
  -- stored scan). obStage = highest card index shown (0 = none yet). Accounts
  -- that pre-date the system are marked done (99): the cards must never fire
  -- retroactively.
  MidasDB.config.scanDays = MidasDB.config.scanDays or 0
  if MidasDB.config.obStage == nil then
    MidasDB.config.obStage = fresh and 0 or 99
  end
  -- beta servers rename realms; every store keys by realm+faction, so history
  -- then LOOKS gone (it sits under the old key). Say it once per YOUNG key -
  -- empty, or scanned for less than two weeks (the user may have scanned on
  -- the renamed realm before noticing) - while other realms hold data.
  if M.AdoptBorrowedKeys then M.AdoptBorrowedKeys() end   -- before the note: it may fill this key
  -- RP-PvP realms were read as PvP realms up to 1.3.3 (Midas and server):
  -- clean the server prices of that time, before the import below runs again
  if M.RepairServerPrices then M.RepairServerPrices() end
  do
    local rk = M.RealmKey and M.RealmKey()
    local cur = rk and MidasDB.realms[rk]
    local young, cutoff = true, (M.GetScanDay and M.GetScanDay() or 0) - 14
    if cur then
      for _, ser in pairs(cur) do          -- early exit: one old day disproves it
        for day in pairs(ser) do
          if type(day) == "number" and day < cutoff then young = false; break end
        end
        if not young then break end
      end
    end
    if rk and young then
      local others = false
      for k, st in pairs(MidasDB.realms) do
        if k ~= rk and not M.IsNeutralKey(k) and type(st) == "table" and next(st) then others = true; break end
      end
      MidasDB.config.realmHint = MidasDB.config.realmHint or {}
      if others and not MidasDB.config.realmHint[rk] then
        MidasDB.config.realmHint[rk] = 1
        M.Print("Little market data for this realm yet, but other realms are stored. Realm RENAMED? \"/midas realms\" lists them, \"/midas realmmerge <old name>\" moves that history here (works even after new scans).")
      end
    end
  end
  if M.SeedVendor then C_Timer.After(5, M.SeedVendor) end
  -- seed/refresh the archive from other addons' scan databases (Auctionator,
  -- aux) -- fingerprint-gated, background-chunked, idempotent (Import.lua)
  if M.ImportExternal then C_Timer.After(6, M.ImportExternal) end
  -- archive upkeep (Data.lua M.PruneAuto): once per session, silently, after the
  -- imports above, and only where Settings keep less than the default - it waits
  -- for them and never runs next to the analysis
  if M.PruneAuto then C_Timer.After(15, M.PruneAuto) end
  -- build the whole-archive analysis (Top Picks, ranking) in the background
  -- soon after login: the first open - usually together with the AH - then
  -- shows it at once instead of "analyzing market data..." for a second or
  -- two. A running import defers it; the import's end starts it anyway.
  if M.EnsureAnalysis then C_Timer.After(10, function() M.EnsureAnalysis() end) end
  M.Print("loaded. Open the auction house to run a full scan.  /midas = window.  v" .. M.version .. (M.MODERN_AH and "  (modern AH)" or ""))
  -- one-time privacy note (v1.1): the sync defaults are opt-out and were never
  -- announced anywhere -- say it once, then never again
  if M.db.config.privacyNote ~= 1 then
    M.db.config.privacyNote = 1
    M.Print("Midas shares scan data with guildmates & nearby Midas users at the AH (addon messages - invisible to other players). Toggle it in the Settings tab, or /midas share off.")
  end
  -- WoW Forever is live (05.11.2026): the beta's lost-save-data popup is gone
  M.db.config.foreverNote = nil
  -- the window files take it from here (minimap coin, what's new, onboarding)
  M.Fire("LOGIN", fresh)
end

-- Item info arrived later -> drop the name cache and tell the listeners (the
-- window refreshes, debounced: UI.lua, Bus subscribers).
function M.OnItemInfo(itemID)
  if M.NameCacheDrop then M.NameCacheDrop(itemID) end
  M.Fire("ITEM_INFO", itemID)
end

-- ===== Realm rename migration ================================================
-- Beta servers rename realms; every store keys by realm+faction, so history
-- "disappears" under the old key (the data is intact). Merges ONE old key into
-- the current realm: price archive, trade log, net worth, alerts, char scopes.
function M.MergeRealm(old)
  local db = MidasDB
  local new = M.RealmKey()
  if not old or not old:find("%S") then return false, "same" end
  -- accept any case and outer spaces (the empty-realm keys of 1.3.2 on WoW
  -- Forever, " Alliance", are typed as "Alliance"); resolve against the keys
  -- that actually exist
  local want = old:lower():match("^%s*(.-)%s*$")
  local function resolve(tbl)
    if type(tbl) ~= "table" then return nil end
    if tbl[old] then return old end
    for k in pairs(tbl) do
      if type(k) == "string" and k:lower():match("^%s*(.-)%s*$") == want then return k end
    end
  end
  local oldKey = resolve(db.realms) or resolve(db.nw) or resolve(db.depth) or resolve(db.book) or resolve(db.alerts)
    or (type(db.ledger) == "table" and resolve(db.ledger.d))
  if not oldKey then return false, "notfound" end
  if oldKey == new then return false, "same" end
  if M.IsNeutralKey(oldKey) then return false, "neutral" end   -- kept apart on purpose
  local moved = { items = 0, trades = 0, days = 0 }
  -- price archive: fill gaps; on a day collision keep min low / max qty, newer cur
  if db.realms and db.realms[oldKey] then
    local dst = db.realms[new]; if not dst then dst = {}; db.realms[new] = dst end
    for key, ser in pairs(db.realms[oldKey]) do
      moved.items = moved.items + 1
      local d2 = dst[key]
      if not d2 then dst[key] = ser
      else
        for day, v in pairs(ser) do
          local r = d2[day]
          if not r then d2[day] = v
          else
            if v.low and (not r.low or v.low < r.low) then r.low = v.low end
            if (v.qty or 0) > (r.qty or 0) then r.qty = v.qty end
            if (v.ts or 0) > (r.ts or 0) then r.cur = v.cur or r.cur; r.ts = v.ts end
          end
        end
      end
    end
    db.realms[oldKey] = nil
  end
  -- price spread per day (Data.lua M.StoreSpread): fill missing days
  if type(db.spread) == "table" and type(db.spread[oldKey]) == "table" then
    local dst = db.spread[new]; if type(dst) ~= "table" then dst = {}; db.spread[new] = dst end
    for day, s in pairs(db.spread[oldKey]) do if dst[day] == nil then dst[day] = s end end
    db.spread[oldKey] = nil
    if M.SpreadDrop then M.SpreadDrop() end
  end
  -- trade log: retag (the Trades UI filters on e.realm)
  if db.trade and db.trade.log then
    for _, e in ipairs(db.trade.log) do
      if e.realm == oldKey then e.realm = new; moved.trades = moved.trades + 1 end
    end
  end
  -- net worth: fill missing days; where both keys hold a day, the snapshot
  -- with the larger total stays (it counted more of the account)
  if db.nw and db.nw[oldKey] then
    local dst = db.nw[new]; if not dst then dst = {}; db.nw[new] = dst end
    for day, v in pairs(db.nw[oldKey]) do
      local cur = dst[day]
      if cur == nil then dst[day] = v; moved.days = moved.days + 1
      elseif type(v) == "table" and type(cur) == "table" and (v.t or 0) > (cur.t or 0) then dst[day] = v end
    end
    db.nw[oldKey] = nil
  end
  if db.config and db.config.nwHome == oldKey then db.config.nwHome = new end
  -- ledger: days and months per character; a character booked under both
  -- keys in one span (the day a realm went hidden) gets both bookings summed
  local function addTo(dst, src)
    for k, v in pairs(src) do
      if type(v) == "table" then
        if type(dst[k]) ~= "table" then dst[k] = {} end
        addTo(dst[k], v)
      elseif type(v) == "number" then
        local nv = (tonumber(dst[k]) or 0) + v
        if nv == 0 then dst[k] = nil else dst[k] = nv end
      end
    end
  end
  local L = db.ledger
  if type(L) == "table" then
    for _, fld in ipairs({ "d", "mo" }) do
      local t = L[fld]
      if type(t) == "table" and t[oldKey] then
        local dst = t[new]; if not dst then dst = {}; t[new] = dst end
        for span, chars in pairs(t[oldKey]) do
          local d2 = dst[span]
          if d2 == nil then dst[span] = chars
          elseif type(chars) == "table" and type(d2) == "table" then
            for ck, rec in pairs(chars) do
              if d2[ck] == nil then d2[ck] = rec
              elseif type(rec) == "table" and type(d2[ck]) == "table" then addTo(d2[ck], rec) end
            end
          end
        end
        t[oldKey] = nil
      end
    end
  end
  -- sales to a vendor: days of both keys add up
  local vend = db.trade and db.trade.vend
  if type(vend) == "table" and vend[oldKey] then
    if vend[new] == nil then vend[new] = vend[oldKey] else addTo(vend[new], vend[oldKey]) end
    vend[oldKey] = nil
  end
  if M.MergeLots then M.MergeLots(oldKey, new) end   -- what the stock cost (Lots.lua)
  -- sell-odds calibration: move where the new key has none; live prices: the
  -- newer reading of an item stays
  if db.trade and type(db.trade.curve) == "table" and db.trade.curve[oldKey] then
    if db.trade.curve[new] == nil then db.trade.curve[new] = db.trade.curve[oldKey] end
    db.trade.curve[oldKey] = nil
  end
  if type(db.live) == "table" and db.live[oldKey] then
    local o, n = db.live[oldKey], db.live[new]
    if n == nil then db.live[new] = o
    elseif type(o) == "table" and type(n) == "table" then
      for key, v in pairs(o) do
        local w = n[key]
        if w == nil or (type(v) == "table" and type(w) == "table" and (tonumber(v.ts) or 0) > (tonumber(w.ts) or 0)) then
          n[key] = v
        end
      end
    end
    db.live[oldKey] = nil
  end
  -- alerts: keep the new realm's own limits, adopt the rest
  if db.alerts and db.alerts[oldKey] then
    local dst = db.alerts[new]; if not dst then dst = {}; db.alerts[new] = dst end
    for key, a in pairs(db.alerts[oldKey]) do
      if dst[key] == nil then dst[key] = a end
    end
    db.alerts[oldKey] = nil
  end
  -- short-lived per-realm tails: move only where the new key has nothing yet
  -- (the offer book: the newer scan stays)
  for _, fld in ipairs({ "nwi", "intra", "intra2", "depth", "book" }) do
    local t = db[fld]
    if t and t[oldKey] then
      local o, n = t[oldKey], t[new]
      if n == nil or ((fld == "depth" or fld == "book") and type(o) == "table" and type(n) == "table"
                      and (tonumber(o.ts) or 0) > (tonumber(n.ts) or 0)) then
        t[new] = o
      end
      t[oldKey] = nil
    end
  end
  -- characters: their net-worth scope follows the rename
  if db.chars then
    for _, ch in pairs(db.chars) do
      if type(ch) == "table" and ch.scope == oldKey then ch.scope = new end
    end
  end
  if M.DirtyAnalysis then M.DirtyAnalysis(false, false, "realm") end
  M.Fire("DATA_CHANGED", "realm")
  return true, moved, oldKey
end

-- ===== Borrowed realm keys ===================================================
-- Up to 1.2.25 a loaded Auctionator named the realm key. A character of THIS
-- realm whose scope is neither this realm's own key nor the other faction's
-- still points at such a borrowed key: its history is merged into the own key,
-- once, with or without Auctionator installed today. Left alone (a chat note
-- names the manual merge) when the borrowed key also holds characters of
-- another realm or of the other faction - that data cannot be told apart.
function M.AdoptBorrowedKeys()
  local db = MidasDB
  if not (db and type(db.chars) == "table" and UnitFactionGroup) then return 0 end
  local realm, faction = M.RealmName(), UnitFactionGroup("player")
  if not realm or not faction or faction == "Neutral" then return 0 end
  local own = M.RealmKey()
  local suffix = "-" .. realm
  local function here(ck) return type(ck) == "string" and ck:sub(-#suffix) == suffix end
  -- "<realm> <Faction>" of a realm characters are stored under is Midas' own
  -- key of that realm, not a borrowed one: a character that carries it while
  -- stored here (the realm Midas names for it changed, WoW Forever 20.11.2026)
  -- gets its stamp at login - merging that market into this one would mix two
  -- auction houses
  local function ownKeyElsewhere(s)
    local r = s:match("^(.+) Alliance$") or s:match("^(.+) Horde$")
    if not r then return false end
    for ck in pairs(db.chars) do
      if keyRealm(ck) == r then return true end
    end
    return false
  end
  local cand = {}
  for ck, c in pairs(db.chars) do
    local s = type(c) == "table" and c.scope
    -- keys of an empty realm (" Alliance", 1.3.2 on WoW Forever): M.AdoptHiddenRealm
    if type(s) == "string" and here(ck) and s ~= own and s:find("^%S")
       and s ~= realm .. " Alliance" and s ~= realm .. " Horde" and not M.IsNeutralKey(s)
       and not ownKeyElsewhere(s) then
      cand[s] = true
    end
  end
  local n = 0
  for key in pairs(cand) do
    local safe = true
    for ck, c in pairs(db.chars) do
      if type(c) == "table" and c.scope == key
         and (not here(ck) or (c.faction and c.faction ~= faction)) then
        safe = false; break
      end
    end
    if safe then
      local ok, info = M.MergeRealm(key)
      -- a key without market data of its own still names characters
      for _, c in pairs(db.chars) do
        if type(c) == "table" and c.scope == key then c.scope = own end
      end
      n = n + 1
      if ok then
        M.Print(string.format('Moved your history from "%s" to "%s": %d items, %d trade entries, %d net-worth days. Midas no longer takes its realm name from Auctionator, so all your characters here count together with or without it.',
          key, own, info.items or 0, info.trades or 0, info.days or 0))
      end
    else
      db.config = db.config or {}
      db.config.borrowHint = db.config.borrowHint or {}
      if not db.config.borrowHint[key] then
        db.config.borrowHint[key] = 1
        M.Print(string.format('Earlier data is stored under "%s", shared with characters of another realm or faction. "/midas realmmerge %s" moves it to "%s" - run it on the realm and faction it belongs to.',
          key, key, own))
      end
    end
  end
  return n
end

-- ===== Hidden realm (WoW Forever, 20.11.2026) ================================
-- Up to 1.3.2 Midas filed everything after the hotfix under an empty realm:
-- markets " Alliance" / " Horde", characters "<name>-". At login, while the
-- client hides the realm: every such character entry moves to its realm (this
-- character's to M.RealmName, any other one to the realm its own stored entry
-- names, the latest played of several) and this faction's market to
-- M.RealmKey() - unless a character of another realm wrote into it too: a
-- chat note then names the manual merge.
function M.AdoptHiddenRealm()
  local db = MidasDB
  if M.ClientRealm() or not (db and type(db.chars) == "table" and M.FoldChars) then return end
  local realm = M.RealmName()
  local chars = db.chars
  local mine = M.PlayerFullName() .. "-"
  local moves, n = {}, 0
  for ck, c in pairs(chars) do
    if type(c) == "table" and keyRealm(ck) == "" then
      local r = (ck == mine) and realm or storedRealm(chars, ck:sub(1, -2), nil)
      if r then moves[ck] = ck .. r; n = n + 1 end
    end
  end
  -- the empty-realm entry is the live one: its balances win
  if n > 0 then
    M.FoldChars(moves, false, true)
    M.Print(string.format("WoW Forever no longer names the realm: %d character entr%s moved back to %s realm.",
      n, n == 1 and "y" or "ies", n == 1 and "its" or "their"))
  end
  local faction = UnitFactionGroup and UnitFactionGroup("player")
  if not faction or faction == "Neutral" then return end
  local old, own = " " .. faction, M.RealmKey()
  if old == own then return end
  -- characters of another realm counted under the empty key: its data cannot be told apart
  local other
  for ck, c in pairs(chars) do
    local r = keyRealm(ck)
    if type(c) == "table" and c.scope == old and r and r ~= "" and r ~= realm then other = r; break end
  end
  -- every character of a known realm counts under its own key again (the fold
  -- above handed the empty key on to it)
  for ck, c in pairs(chars) do
    local r = keyRealm(ck)
    if type(c) == "table" and c.scope == old and r and r ~= "" then c.scope = r .. " " .. faction end
  end
  if not other then
    local ok, info = M.MergeRealm(old)
    if ok then
      M.Print(string.format('WoW Forever no longer names the realm: what Midas stored since then moved back to "%s" - %d items, %d trade entries, %d net-worth days.',
        own, info.items or 0, info.trades or 0, info.days or 0))
    end
  else
    db.config = db.config or {}
    db.config.hiddenHint = db.config.hiddenHint or {}
    local any = false
    for _, fld in ipairs({ "realms", "nw", "depth", "book", "alerts" }) do
      if type(db[fld]) == "table" and db[fld][old] ~= nil then any = true; break end
    end
    if any and not db.config.hiddenHint[old] then
      db.config.hiddenHint[old] = 1
      M.Print(string.format('Data from the days WoW Forever stopped naming the realm is stored under "%s" for characters of several realms ("%s" too). "/midas realmmerge %s" moves it to "%s" - run it on a character of the realm it belongs to.',
        faction, other, faction, own))
    end
  end
end

-- Slash ----------------------------------------------------------------------
-- Every /midas verb is registered here or in the file that owns it; the
-- handler below only trims the input, looks the verb up and calls it.
-- M.RegisterSlash(verb, fn, help, opts) -> true | false, err
--   verb  lower-case word without spaces; "" = /midas without an argument
--   fn(rest, raw, msg)  rest = text after the verb, trimmed, original case;
--                       raw = whole input trimmed; msg = raw:lower().
--                       Returning false = "not mine" -> Unknown command + help.
--   help  one help line ("/midas x  -  what it does") or nil (hidden verb)
--   opts  { aliases = { "ingest" }, order = number, replace = true, owner = "core"|"ui"|<moduleId> }
--         owner defaults to "core". order = place in M.PrintHelp; a replacement
--         keeps the order (and the aliases) of the entry it replaces unless it
--         names its own. fallback = true: a stand-in until the real handler
--         loads - the same owner may replace it. prefix = true: also matches a
--         first word that starts with the verb ("realmmergex").
-- A verb is taken once. replace is allowed for owner "ui" over a core or ui
-- verb (and for a fallback by its own owner); modules never replace core or
-- ui verbs. Verbs with a dot are left to modules, and a module registers only
-- <moduleId> or <moduleId>-... (the built-in Crafting module keeps "tree").
-- M.SlashVerbs() -> sorted list of { verb, owner, help, alias }.
SLASH_MIDAS1 = "/midas"
SLASH_MIDAS2 = "/mid"

local slash = { verbs = {}, list = {}, seq = 0 }
local MODULE_VERBS = { tree = "crafting" }   -- verbs a built-in module brought along

local function slashName(v)
  return type(v) == "string" and v == v:lower() and not v:find("%s")
end

local function slashOwnerMay(verb, owner)
  if owner == "core" or owner == "ui" then
    if verb:find(".", 1, true) then return false end
    -- the name space of a registered module (<id>, <id>-...) is the module's
    if modules.byId[verb] or modules.byId[verb:match("^(.-)%-") or ""] then return false end
    return true
  end
  if verb == "" then return false end
  if MODULE_VERBS[verb] then return MODULE_VERBS[verb] == owner end
  return verb == owner or verb:sub(1, #owner + 1) == owner .. "-"
    or verb:sub(1, #owner + 1) == owner .. "."
end

local function slashMayReplace(old, owner)
  if old.fallback and old.owner == owner then return true end
  return owner == "ui" and (old.owner == "core" or old.owner == "ui")
end

function M.RegisterSlash(verb, fn, help, opts)
  if opts ~= nil and type(opts) ~= "table" then return false, "opts" end
  opts = opts or {}
  if opts.aliases ~= nil then
    if type(opts.aliases) ~= "table" then return false, "alias" end
    for _, a in ipairs(opts.aliases) do
      if type(a) ~= "string" then return false, "alias" end
    end
  end
  local owner = opts.owner or "core"
  if not slashName(verb) then return false, "verb" end
  if type(fn) ~= "function" then return false, "fn" end
  if help ~= nil and type(help) ~= "string" then return false, "help" end
  if type(owner) ~= "string" or owner == "" or owner:find("%s") then return false, "owner" end
  if not slashOwnerMay(verb, owner) then return false, "reserved" end
  local old = slash.verbs[verb]
  local aliases = opts.aliases or (old and opts.replace and old.aliases) or {}
  local names = { verb }
  for _, a in ipairs(aliases) do
    if not slashName(a) or a == "" or a == verb then return false, "alias" end
    if not slashOwnerMay(a, owner) then return false, "reserved" end
    names[#names + 1] = a
  end
  -- every name must be free, or belong to an entry this one may replace
  local gone = {}
  for _, nm in ipairs(names) do
    local o = slash.verbs[nm]
    if o and not gone[o] then
      if not (opts.replace and slashMayReplace(o, owner)) then return false, "taken" end
      gone[o] = true
    end
  end
  local order = tonumber(opts.order) or (old and gone[old] and old.order)
  for o in pairs(gone) do
    for _, nm in ipairs(o.names) do
      if slash.verbs[nm] == o then slash.verbs[nm] = nil end
    end
    for i = #slash.list, 1, -1 do
      if slash.list[i] == o then table.remove(slash.list, i) end
    end
  end
  slash.seq = slash.seq + 1
  if not order then
    order = ((owner == "core" or owner == "ui") and 900 or 1000) + slash.seq
  end
  local e = { verb = verb, fn = fn, help = help, owner = owner, order = order, seq = slash.seq,
              names = names, aliases = aliases, fallback = opts.fallback and true or nil,
              prefix = opts.prefix and true or nil }
  for _, nm in ipairs(names) do slash.verbs[nm] = e end
  slash.list[#slash.list + 1] = e
  -- a module's handle lists its verbs (/midas modules)
  local mh = modules.byId[owner]
  if mh then mh.verbs[#mh.verbs + 1] = verb end
  return true
end

function M.SlashVerbs()
  local out = {}
  for nm, e in pairs(slash.verbs) do
    out[#out + 1] = { verb = nm, owner = e.owner, help = (nm == e.verb) and e.help or nil,
                      alias = (nm ~= e.verb) and e.verb or nil }
  end
  table.sort(out, function(a, b) return a.verb < b.verb end)
  return out
end

-- /midas help: every user-facing command in one place (the README mirrors this)
function M.PrintHelp()
  M.Print("commands:")
  local list = {}
  for _, e in ipairs(slash.list) do
    if e.help then list[#list + 1] = e end
  end
  table.sort(list, function(a, b)
    if a.order ~= b.order then return a.order < b.order end
    return a.seq < b.seq
  end)
  for _, e in ipairs(list) do print("   " .. e.help) end
end

SlashCmdList["MIDAS"] = function(msg)
  local raw = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
  msg = raw:lower()
  local e, rest = slash.verbs[msg], ""
  if not e then
    local first = msg:match("^(%S+)")
    if first then
      rest = raw:sub(#first + 1):match("^%s*(.-)$")
      e = slash.verbs[first]
      if not e then
        -- verbs that also take a word they start ("realmmergex")
        for _, p in ipairs(slash.list) do
          if p.prefix and first:sub(1, #p.verb) == p.verb then e = p; break end
        end
      end
    end
  end
  if e then
    -- an error goes to the error handler with the stack of the failing command
    local ok, res = xpcall(function() return e.fn(rest, raw, msg) end, reportError)
    if not ok then return end
    if res ~= false then return end
  end
  -- a typo used to silently toggle the window; print the command list instead
  M.Print("Unknown command \"" .. msg .. "\".")
  M.PrintHelp()
end

-- Verbs of the data layer. Order = place in the command list (10, 20, ...);
-- the window files and modules fill the gaps with their own lines.
M.RegisterSlash("", function()
  -- without the window files the bare command lists the commands
  M.PrintHelp()
  M.Print("The Midas window is not loaded (Midas_UI).")
end, nil, { order = 10, fallback = true })
M.RegisterSlash("help", function(rest)
  if rest ~= "" then return false end
  M.PrintHelp()
end, nil, { order = 20 })
M.RegisterSlash("scan", function(rest)
  if rest ~= "" then return false end
  M.Scan(true)
end, "/midas scan  -  full AH scan (auction house must be open)", { order = 40, aliases = { "ingest" } })
M.RegisterSlash("auto", function(rest)
  if rest ~= "" then return false end
  M.db.config.autoScan = not (M.db.config.autoScan == true)
  M.Print("Auto-scan on AH open: " .. (M.db.config.autoScan and "ON" or "OFF") .. " (default OFF - use the Midas Scan button)")
end, "/midas auto  -  toggle auto-scan when the AH opens", { order = 50 })
M.RegisterSlash("quick", function(rest)
  if rest ~= "" then return false end
  if M.db.config.quickScan == false then M.db.config.quickScan = nil else M.db.config.quickScan = false end
  M.Print("Price scan and quick scan while the full scan is slow or on cooldown (WoW Forever): "
    .. (M.db.config.quickScan == false and "OFF" or "ON") .. " (default ON)")
end, "/midas quick  -  toggle the price scan / quick scan while the full scan is slow or on cooldown (WoW Forever)", { order = 60 })
-- ScanButton.lua replaces this; a /reload after the update does not load a new file
M.RegisterSlash("scanbtn", function()
  M.Print("Restart the game once to load the new Midas Scan button - /reload does not load new addon files.")
end, "/midas scanbtn on|off|move|lock|reset  -  the Midas Scan button at the auction house", { order = 70, fallback = true })
M.RegisterSlash("status", function(rest)
  if rest ~= "" then return false end
  M.PrintStatus()
end, "/midas status  -  archive status (items, days, last scan)", { order = 80 })
M.RegisterSlash("import", function(rest)
  if rest ~= "" then return false end
  if M.ImportExternal then M.ImportExternal(true) end
end, "/midas import  -  re-check the Auctionator / aux price databases", { order = 90 })
M.RegisterSlash("sells", function(rest)
  if rest ~= "" then return false end
  M.PrintSells()
end, "/midas sells  -  top sell tips from your bags, bank & mail", { order = 100 })
M.RegisterSlash("worth", function(rest)
  if rest ~= "" then return false end
  if M.PrintWorth then M.PrintWorth() end
end, "/midas worth  -  net worth per character (also stores today's snapshot)", { order = 110 })
M.RegisterSlash("trades", function(rest)
  if rest ~= "" then return false end
  if M.PrintTrades then M.PrintTrades() end
end, "/midas trades  -  trade summary of the last 60 days", { order = 120 })
M.RegisterSlash("ledger", function(_, _, msg)
  if M.LedgerSlash then M.LedgerSlash(msg:match("^ledger%s+(.-)%s*$") or "") end
end, "/midas ledger  -  (beta) gold in/out summary   (recent: last bookings, check: session balance, debug: live)", { order = 130 })
M.RegisterSlash("lines", function(rest)
  if rest ~= "" then return false end
  -- smooth (soft-edged) chart lines are the default; crisp = plain pixels
  M.db.config.crispLines = (not M.db.config.crispLines) and true or nil
  M.Print("Chart lines: " .. (M.db.config.crispLines and "crisp (plain pixel lines)" or "smooth (default)"))
  M.Fire("CONFIG_CHANGED", "crispLines")
end, "/midas lines  -  chart lines smooth (default) or crisp", { order = 160 })
M.RegisterSlash("alerts", function(rest)
  if rest ~= "" then return false end
  local al = M.db and M.db.alerts and M.db.alerts[M.RealmKey()]
  local n = 0
  if al then
    for key, a in pairs(al) do
      n = n + 1
      M.Print(string.format("alert: %s   %s%s", (M.ItemName and M.ItemName(key)) or key,
        a.below and ("below " .. M.MoneyPlain(a.below)) or "",
        a.above and ((a.below and "   " or "") .. "above " .. M.MoneyPlain(a.above)) or ""))
    end
  end
  if n == 0 then M.Print("alerts: none - set them in the Charts tab (ALERT below / above)") end
end, "/midas alerts  -  list your price alerts (set them in the Charts tab)", { order = 170 })
M.RegisterSlash("realms", function(rest)
  if rest ~= "" then return false end
  local rk = M.RealmKey()
  local any = false
  for k, st in pairs(MidasDB.realms or {}) do
    if type(st) == "table" then
      local n = 0
      for _ in pairs(st) do n = n + 1 end
      any = true
      M.Print(string.format("%s%s   \194\183   %d items", k,
        (k == rk) and "  (current)" or (M.IsNeutralKey(k) and "  (neutral auction houses, kept apart)" or ""), n))
    end
  end
  if not any then M.Print("No stored realms yet.") end
  M.Print('"/midas realmmerge <old name>" moves a renamed realm\'s history into the current one.')
end, "/midas realms  -  every stored market (realm + faction)", { order = 190 })
-- the old name keeps its case: raw, not msg
M.RegisterSlash("realmmerge", function(_, raw)
  local arg = raw:match("^%S+%s+(.+)$")
  if not arg or arg == "" then
    M.Print('Usage: /midas realmmerge <old realm name>   ("/midas realms" lists them)')
  else
    local ok2, info, oldKey = M.MergeRealm(arg)
    if ok2 then
      M.Print(string.format('Merged "%s" into "%s": %d items, %d trade entries, %d net-worth days.',
        oldKey, M.RealmKey(), info.items or 0, info.trades or 0, info.days or 0))
    elseif info == "same" then
      M.Print("That IS the current realm - nothing to merge.")
    elseif info == "neutral" then
      M.Print("Neutral auction house prices stay apart - they would distort your own market.")
    else
      M.Print('No stored realm called "' .. arg .. '" - "/midas realms" lists them.')
    end
  end
end, "/midas realmmerge <old name>  -  move a renamed realm's history into the current one", { order = 200, prefix = true })
M.RegisterSlash("perf", function(rest)
  if rest ~= "" then return false end
  M.PerfReport()
end, "/midas perf  -  measure for 15 seconds what Midas does in the background", { order = 210 })
M.RegisterSlash("vendor", function(rest)
  if rest ~= "" then return false end
  M.Print("Vendor items known: " .. (M.VendorCount and M.VendorCount() or 0))
end, "/midas vendor  -  number of known vendor-sold items", { order = 220 })
M.RegisterSlash("prune", function(rest)
  if rest ~= "" then return false end
  M.Prune()
end, "/midas prune  -  clean up the price archive now (Settings > Advanced > Archive sets how long it keeps prices)", { order = 230 })
M.RegisterSlash("share", function(_, _, msg)
  if not (msg == "share" or msg == "share on" or msg == "share off") then return false end
  if msg == "share on" then M.db.config.share = true
  elseif msg == "share off" then M.db.config.share = false
  else M.db.config.share = not (M.db.config.share == true) end
  M.Print("Community sync: " .. (M.db.config.share and "ON" or "OFF"))
  if M.CommStatus then M.CommStatus() end
end, "/midas share on|off  -  community sync (guild)", { order = 240 })
-- Datalink (midasmarket.app companion app, Datalink.lua)
local function datalinkSlash(_, _, msg)
  if M.DatalinkSlash then M.DatalinkSlash(msg) end
  M.Fire("CONFIG_CHANGED", "datalink")
end
M.RegisterSlash("datalink", datalinkSlash,
  "/midas datalink on|off|status|now|clear  -  Datalink: share your scans with midasmarket.app (off by default)", { order = 250 })
M.RegisterSlash("prices", datalinkSlash,
  "/midas prices on|off|status  -  Datalink: server prices from the companion app", { order = 260 })
M.RegisterSlash("history", function(rest, raw, msg)
  if rest ~= "" then return false end
  datalinkSlash(rest, raw, msg)
end, "/midas history  -  Datalink: state of the one-time price history upload", { order = 270 })
M.RegisterSlash("trust", function(rest)
  if rest ~= "" then return false end
  M.db.config.shareTrust = (M.db.config.shareTrust == "guild") and "all" or "guild"
  M.Print("Sync trust: " .. (M.db.config.shareTrust == "guild" and "GUILD ONLY" or "everyone (with sanity guards)"))
end, "/midas trust  -  accept synced data from everyone / guild only", { order = 280 })
M.RegisterSlash("vicinity", function(_, _, msg)
  if not (msg == "vicinity" or msg == "vicinity say" or msg == "vicinity yell" or msg == "vicinity off") then
    return false
  end
  if msg == "vicinity say" then M.db.config.vicinity = "say"
  elseif msg == "vicinity yell" then M.db.config.vicinity = "yell"
  elseif msg == "vicinity off" then M.db.config.vicinity = "off"
  else  -- bare "/midas vicinity" cycles off -> say -> yell -> off
    local v = M.db.config.vicinity
    M.db.config.vicinity = (v == "off" or v == nil) and "say" or (v == "say" and "yell" or "off")
  end
  M.Print("Cross-guild vicinity sync: " .. string.upper(M.db.config.vicinity)
    .. (M.db.config.vicinity ~= "off" and "  (nearby players at the auction house)" or ""))
  M.Fire("CONFIG_CHANGED", "vicinity")
end, "/midas vicinity say|yell|off  -  cross-guild sync at the AH", { order = 290 })
M.RegisterSlash("sync", function(rest)
  if rest ~= "" then return false end
  if M.CommSync then M.CommSync() end
end, "/midas sync  -  send a sync manifest now", { order = 300 })
M.RegisterSlash("syncstatus", function(rest)
  if rest ~= "" then return false end
  if M.CommStatus then M.CommStatus() end
end, "/midas syncstatus  -  sync status in the chat", { order = 310, aliases = { "commstatus" } })
M.RegisterSlash("api", function(rest)
  if rest ~= "" then return false end
  if M.PrintAPIInfo then M.PrintAPIInfo() end
end, "/midas api  -  public API info for other addons", { order = 320 })
M.RegisterSlash("modules", function(rest)
  if rest == "" then M.PrintModules(); return end
  local id = rest:lower():match("^reset%s+(%S+)$")
  if not id then return false end
  if M.ModuleReset(id) then
    M.Print("module " .. id .. " runs again, its errors are cleared.")
  else
    M.Print('no module "' .. id .. '" - /midas modules lists them.')
  end
end, "/midas modules  -  modules and their errors", { order = 325 })
-- CraftTree.lua replaces this; without it one line instead of the command list
M.RegisterSlash("tree", function()
  M.Print("The craft tree is not loaded (Midas_Crafting).")
end, nil, { owner = "crafting", fallback = true })
-- UI.lua replaces this with the copy box
M.RegisterSlash("discord", function(rest)
  if rest ~= "" then return false end
  M.Print("Midas Discord: " .. M.DISCORD_URL)
end, "/midas discord  -  invite link to the Midas Discord (help, bugs, ideas)", { order = 340, fallback = true })
M.RegisterSlash("commprobe", function(rest)
  if rest ~= "" then return false end
  if M.CommProbe then M.CommProbe() end
end, "diagnostics:  /midas commprobe  -  sync transport test   \194\183   /midas market  -  detected market (realm, faction, ruleset)", { order = 350 })
M.RegisterSlash("market", function(rest)
  if rest ~= "" then return false end
  M.PrintMarketProbe()
end)
M.RegisterSlash("band", function(rest)
  if rest ~= "" then return false end
  if M.BandDebug then M.BandDebug() end
end)
