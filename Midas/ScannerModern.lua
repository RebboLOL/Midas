-- Midas – ScannerModern: full auction-house scan on the modern client (WoW Forever)
-- C_AuctionHouse.ReplicateItems() delivers a snapshot of every auction (commodities
-- included) -> REPLICATE_ITEM_LIST_UPDATE -> rows 0..n-1 via GetReplicateItemInfo.
-- Same contract as Scanner.lua: acc[itemID] = { low = min unit buyout, qty = sum,
-- lv = { [unit] = { units, auctions } } }
-- -> M.CommitScan(acc). Only active when Compat detected the modern AH.
-- While the snapshot is slow (or on cooldown) a price scan reads every item's
-- price from an empty browse search (see "Price scan" below); where that is not
-- possible a quick scan fetches current prices for your own items. The
-- footer's "Quick Scan" button runs that quick scan for the items of the open
-- tab alone, whenever the AH is open (M.ItemsScan; M.WatchScan = watchlist).
local ADDON, M = ...
if not M.MODERN_AH then return end

-- M.scanning goes with M.scanKind: what the running scan is ("full", "quick",
-- "price"; a quick or price scan beside a pending snapshot stays "full"), nil
-- when none runs (API.lua reads it for MidasAPI.GetScanState and SCAN_STARTED)
local AH = C_AuctionHouse
local CHUNK = 3000           -- rows processed per frame at most
local READ_MS = 8            -- milliseconds of reading per frame, a look at the clock every READ_CHECK rows
local READ_CHECK = 50
local REPLICATE_CD = 900     -- server allows one replicate snapshot per ~15 min
local TIMEOUT = 300          -- wait this long for a snapshot (slow at busy hours)
local scanPending = false
local storing = false         -- a scan that was read is being stored (M.CommitScanSliced)
local driver, ticker

local function stopDriver()
  if driver then driver:SetScript("OnUpdate", nil) end
end

-- ===== Quick scan: current prices for YOUR items while the snapshot is slow ==
-- The full snapshot comes once per ~15 min per account and can take minutes in
-- the evening. Meanwhile Midas asks the AH directly for the items that matter to
-- you - own auctions, price alerts, watchlist, then stock that has been on this
-- AH before - with C_AuctionHouse.SearchForItemKeys, QUICK_BATCH items per
-- request. The answers are ordinary browse / item results, which Live.lua turns
-- into current prices (M.ObserveLive); at the end the items found get today's
-- daily row (Data.lua M.CommitQuick - the chart point), marked so that every
-- item the quick scan did not reach counts as "not scanned", not "not listed".
-- Recipe items are asked for by name, one search each: by item key the AH can
-- answer a recipe with the price of the item it teaches (Data.lua M.IsRecipeItem).
local QUICK_AFTER = 45      -- seconds without a snapshot before the quick scan starts
local QUICK_MAX = 200       -- items per quick scan
local QUICK_BATCH = 50      -- item keys per browse request
local QUICK_WAIT = 8        -- seconds to wait for one answer
local QUICK_FOLLOW = 30     -- item lists for stackable non-commodities
local QUICK_NAMES = 30      -- name searches (recipes) per automatic quick scan
local WATCH_MAX = 500       -- items per watchlist scan (Watchlist tab "Quick Scan")
local quick                 -- the running quick scan (nil = none)
local price                 -- the running price scan (nil = none, see "Price scan")
local passive              -- a whole-market list another addon asked for (see "Scans other addons run")

local function quickAvailable()
  return AH.SearchForItemKeys ~= nil and AH.GetBrowseResults ~= nil
    and not (M.db and M.db.config and M.db.config.quickScan == false)
end

local function isGear(id)
  local instant = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
  local classID = instant and select(6, instant(id))
  return classID == 2 or classID == 4
end

local function sortedIds(t)
  local out = {}
  for k in pairs(t or {}) do local id = tonumber(k); if id then out[#out + 1] = id end end
  table.sort(out)
  return out
end

-- The items worth a quick look, most urgent first, at most QUICK_MAX.
-- Gear is left out (Live.lua never prices a single random suffix).
function M.QuickItemKeys()
  local out, seen = {}, {}
  local db = M.db
  if not db then return out end
  local function add(id)
    id = tonumber(id)
    if not id or id <= 0 or seen[id] or #out >= QUICK_MAX or isGear(id) then return end
    seen[id] = true
    out[#out + 1] = id
  end
  local chars = {}
  for ck, c in pairs(db.chars or {}) do
    if type(c) == "table" and not c.dead and ((not M.CharInScope) or M.CharInScope(c)) then
      chars[#chars + 1] = ck
    end
  end
  table.sort(chars)
  local now = time()
  -- 1) own auctions (UNDERCUT); a listing older than 48 h has ended anyway
  for _, ck in ipairs(chars) do
    local c = db.chars[ck]
    if type(c.auctions) == "table" and c.auctionsTs and (now - c.auctionsTs) <= 48 * 3600 then
      for _, id in ipairs(sortedIds(c.auctions)) do add(id) end
    end
  end
  -- 2) price alerts of this auction house
  local realm = M.RealmKey and M.RealmKey()
  for _, id in ipairs(sortedIds(realm and db.alerts and db.alerts[realm])) do add(id) end
  -- 3) watchlist
  local watch = {}
  for k, v in pairs(db.watch or {}) do if v == true then watch[k] = true end end
  for _, id in ipairs(sortedIds(watch)) do add(id) end
  -- 4) stock (bags, bank, mail) that this AH has listed before, most valuable first
  local stock = {}
  for _, ck in ipairs(chars) do
    local c = db.chars[ck]
    for _, part in ipairs({ "bags", "bank", "mail" }) do
      if type(c[part]) == "table" then
        for k, q in pairs(c[part]) do
          local id = tonumber(k)
          if id and type(q) == "number" then stock[id] = (stock[id] or 0) + q end
        end
      end
    end
  end
  local list = {}
  for id, q in pairs(stock) do
    if not seen[id] and M.GetSeries and M.GetSeries(tostring(id)) then
      local v = (M.ItemValue and M.ItemValue(id)) or 0
      list[#list + 1] = { id = id, v = v * q }
    end
  end
  table.sort(list, function(a, b) if a.v ~= b.v then return a.v > b.v end return a.id < b.id end)
  for _, e in ipairs(list) do add(e.id) end
  return out
end

-- The watchlist items for the Watchlist tab's "Quick Scan", in ID order, at
-- most WATCH_MAX. Gear is left out here too; the second value counts it.
function M.WatchItemKeys()
  local out, gear, ids = {}, 0, {}
  for k, v in pairs((M.db and M.db.watch) or {}) do
    local id = (v == true) and tonumber(k)
    if id and id > 0 then ids[#ids + 1] = id end
  end
  table.sort(ids)
  for _, id in ipairs(ids) do
    if isGear(id) then gear = gear + 1
    elseif #out < WATCH_MAX then out[#out + 1] = id end
  end
  return out, gear
end

local function itemKey(id)
  if AH.MakeItemKey then
    local ok, k = pcall(AH.MakeItemKey, id)
    if ok and type(k) == "table" then return k end
  end
  return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
end

local function priceSort()
  local E = Enum and Enum.AuctionHouseSortOrder
  return { { sortOrder = (E and E.Price) or 0, reverseSort = false } }
end

local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end return n end

-- progress 0..1 of the running quick scan (browse batches + follow-ups)
local function quickProgress(q)
  local total = q.total + q.followN
  if total <= 0 then return 1 end
  return math.min(1, (q.doneN) / total)
end

local function quickLabel(q)
  return string.format("%s %d/%d", q.watch and (q.label or "Watchlist") or "Your items", count(q.updated), #q.keys)
end

-- the Watchlist tab's button follows a running watchlist scan (bus: SCAN_WATCH)
local function watchState(q, on)
  if q and q.watch then M.Fire("SCAN_WATCH", on) end
end

-- Store what the quick scan found as today's rows (Data.lua M.CommitQuick: the
-- chart gets the point, the other items count as "not scanned"). The prices are
-- the ones Live.lua took from the answers since the quick scan started.
local function quickCommit(q)
  if q.committed then return q.stored or 0 end
  q.committed = true
  local acc, n = {}, 0
  for id in pairs(q.updated) do
    local e = M.LivePrice and M.LivePrice(id)
    if e and e.p and e.ts and e.ts >= q.t0 then
      acc[id] = { low = e.p, qty = e.q or 0 }
      n = n + 1
    end
  end
  if n > 0 and M.CommitQuick then n = M.CommitQuick(acc) or n end
  q.stored = n
  M._quickLast = { updated = n, listed = count(q.listed), asked = #q.keys }
  return n
end

-- end the running quick scan; keep = store what it found so far
local function quickStop(keep)
  local q = quick
  quick = nil
  watchState(q, false)
  if q and keep then return quickCommit(q) end
  return 0
end

local quickNext

local function quickDone()
  local q = quick
  if not q then return end
  quick = nil
  watchState(q, false)
  local n = quickCommit(q)
  local gone = #q.keys - count(q.listed)
  local rest = gone > 0 and string.format(" (%d not listed right now)", gone) or ""
  if q.watch then
    M.scanning = false
    M.scanKind = nil
    M.Fire("SCAN_STATE", false)
    if q.single and #q.keys == 1 then
      -- one item (Charts tab "Refresh item")
      local nm = M.ItemName and M.ItemName(tostring(q.keys[1])) or tostring(q.keys[1])
      if n > 0 then
        M.Print("Quick Scan: today's price for " .. nm .. " stored.")
      elseif gone > 0 then
        M.Print("Quick Scan: " .. nm .. " is not listed right now - its chart keeps the last scan.")
      else
        M.Print("Quick Scan: the auction house sent no price for " .. nm .. " - please try again in a moment.")
      end
      return
    end
    M.Print(string.format("Quick Scan: today's prices for %d of %d %s stored%s.", n, #q.keys, q.what or "watchlist items", rest)
      .. (q.gear > 0 and string.format(" %d weapons and armor are left out - the full scan prices them.", q.gear) or "")
      .. (q.pets > 0 and string.format(" %d battle pets are left out too - the full scan prices them.", q.pets) or "")
      .. ((q.unnamed or 0) == 1 and " 1 recipe is left out until the game has loaded its name - please try again in a moment." or "")
      .. ((q.unnamed or 0) > 1 and string.format(" %d recipes are left out until the game has loaded their names - please try again in a moment.", q.unnamed) or ""))
    return
  end
  local what = string.format("Quick scan: today's prices for %d of your items stored%s", n, rest)
  if q.standalone then
    M.scanning = false
    M.scanKind = nil
    M.Fire("SCAN_STATE", false)
    local left = M.ScanCooldown()
    M.Print(what .. "." .. (left > 0 and string.format(" Full scan possible again in %d min.", math.ceil(left / 60)) or ""))
  else
    M.Print(what .. " - still waiting for the full snapshot.")
  end
end

local function quickSend()
  local q = quick
  if not q or not q.job then return end
  if not M.AHOpen then quickStop(true); return end
  -- the AH queues its own queries; a request sent while it is busy is lost
  if AH.IsThrottledMessageSystemReady and not AH.IsThrottledMessageSystemReady() and q.readyWait < 20 then
    q.readyWait = q.readyWait + 1
    C_Timer.After(0.5, function() if quick == q then quickSend() end end)
    return
  end
  q.readyWait = 0
  local job = q.job
  job.tries = (job.tries or 0) + 1
  job.more = 0
  local token = {}
  job.token = token
  q.own = true
  if job.kind == "browse" then
    local keys = {}
    for i, id in ipairs(job.ids) do keys[i] = itemKey(id) end
    pcall(AH.SearchForItemKeys, keys, priceSort())
  elseif job.kind == "name" then
    pcall(AH.SendBrowseQuery, { searchString = job.name, sorts = priceSort(), filters = {}, itemClassFilters = {} })
  else
    pcall(AH.SendSearchQuery, itemKey(job.id), priceSort(), false)
  end
  q.own = false
  C_Timer.After(QUICK_WAIT, function()
    if quick ~= q or q.job ~= job or job.token ~= token then return end
    -- three unanswered requests in a row: the AH is not answering searches now
    q.fails = q.fails + 1
    if q.fails >= 3 then
      local n = quickStop(true)
      if q.standalone then
        M.scanning = false
        M.scanKind = nil
        M.Fire("SCAN_STATE", false)
      end
      M.Print("Quick scan: the auction house is not answering searches right now"
        .. (n > 0 and string.format(" (%d items stored).", n) or "."))
      return
    end
    if job.kind == "browse" and #job.ids > 10 and job.tries < 2 then
      -- no answer: maybe too many keys for one request - split and go on
      local half = math.floor(#job.ids / 2)
      local a, b = {}, {}
      for i, id in ipairs(job.ids) do if i <= half then a[#a + 1] = id else b[#b + 1] = id end end
      table.insert(q.jobs, 1, { kind = "browse", ids = b })
      table.insert(q.jobs, 1, { kind = "browse", ids = a })
      q.total = q.total + 1   -- one batch became two
    elseif job.tries < 2 then
      quickSend()
      return
    else
      q.doneN = q.doneN + 1
    end
    q.job = nil
    quickNext()
  end)
end

quickNext = function()
  local q = quick
  if not q then return end
  if not M.AHOpen then quickStop(true); return end
  local job = table.remove(q.jobs, 1)
  if not job then quickDone(); return end
  q.job = job
  quickSend()
end

-- a job's answer is in: book it and move on
local function quickAdvance(q)
  q.fails = 0
  q.doneN = q.doneN + 1
  q.job = nil
  C_Timer.After(0.1, function() if quick == q then quickNext() end end)
end

-- the answer to a recipe's name search: the rows of exactly this item. Rows
-- of other items whose names hold the searched text belong to the same
-- answer; a list without any of them is an older request's (keep waiting).
-- An empty list counts only as the first answer (UPDATED) to a search: an
-- older request's late ADDED can be empty too.
local function onQuickName(q, job, event)
  if AH.HasFullBrowseResults and AH.RequestMoreBrowseResults and not AH.HasFullBrowseResults() and job.more < 5 then
    job.more = job.more + 1
    q.own = true; pcall(AH.RequestMoreBrowseResults); q.own = false
    return
  end
  local ok, res = pcall(AH.GetBrowseResults)
  if not ok or type(res) ~= "table" then return end
  local want = job.name:lower()
  local found, low, units = false, nil, 0
  local ours = #res == 0 and event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"
  for _, r in ipairs(res) do
    local k = type(r) == "table" and r.itemKey
    local id = k and k.itemID
    if id == job.id and (k.battlePetSpeciesID or 0) == 0 then
      found, ours = true, true
      if type(r.minPrice) == "number" and r.minPrice > 0 and (not low or r.minPrice < low) then low = r.minPrice end
      units = units + (tonumber(r.totalQuantity) or 0)
    elseif id and not ours then
      local nm = M.GetItemInfo and M.GetItemInfo(id)
      if type(nm) == "string" and nm:lower():find(want, 1, true) then ours = true end
    end
  end
  if not ours then return end
  if found then
    q.listed[job.id] = true
    -- a recipe never stacks: the browse price is its unit price
    if low and M.ObserveLive then
      M.ObserveLive(job.id, low, units > 0 and units or nil)
      q.updated[job.id] = true
    end
  end
  quickAdvance(q)
end

local function onQuickBrowse(event)
  local q = quick
  local job = q and q.job
  if job and job.kind == "name" then onQuickName(q, job, event); return end
  if not (job and job.kind == "browse") then return end
  if AH.HasFullBrowseResults and AH.RequestMoreBrowseResults and not AH.HasFullBrowseResults() and job.more < 5 then
    job.more = job.more + 1
    q.own = true; pcall(AH.RequestMoreBrowseResults); q.own = false
    return
  end
  local ok, res = pcall(AH.GetBrowseResults)
  if not ok or type(res) ~= "table" then return end
  local mine, back, foreign = {}, {}, false
  for _, id in ipairs(job.ids) do mine[id] = true end
  for _, r in ipairs(res) do
    local id = type(r) == "table" and r.itemKey and r.itemKey.itemID
    if id then
      if mine[id] then back[id] = true else foreign = true end
    end
  end
  -- results of an older request (a resend after a drop): keep waiting for ours
  if foreign and next(back) == nil then return end
  local unit = M.BrowseIsUnit
  for id in pairs(back) do
    q.listed[id] = true
    if not unit or unit(id) then
      q.updated[id] = true
    elseif q.followN < q.followMax then
      -- browse shows a stack price here: the item list has the unit price
      q.followN = q.followN + 1
      q.jobs[#q.jobs + 1] = { kind = "item", id = id }
    end
  end
  quickAdvance(q)
end

local function onQuickItem(event, arg1)
  local q = quick
  local job = q and q.job
  if not (job and job.kind == "item") then return end
  if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
    if arg1 ~= job.id then return end
    q.updated[job.id] = true   -- Live.lua read the cheapest unit price
    quickAdvance(q)
    return
  end
  if type(arg1) ~= "table" or arg1.itemID ~= job.id then return end
  local okF, full = true, true
  if AH.HasFullItemSearchResults then okF, full = pcall(AH.HasFullItemSearchResults, arg1) end
  if okF and not full and AH.RequestMoreItemSearchResults and job.more < 3 then
    job.more = job.more + 1
    q.own = true; pcall(AH.RequestMoreItemSearchResults, arg1); q.own = false
    return
  end
  if okF and full then
    -- Live.lua only listens to UPDATED: a list completed by ADDED is read here
    if event == "ITEM_SEARCH_RESULTS_ADDED" and M._live and M._live.item then M._live.item(arg1) end
    q.updated[job.id] = true
  end
  quickAdvance(q)
end

-- the client's name of a recipe for its name search (nil = not known yet)
local function recipeName(id)
  local nm = M.GetItemInfo and M.GetItemInfo(id)
  if (not nm or nm == "") and C_Item and C_Item.GetItemNameByID then nm = C_Item.GetItemNameByID(id) end
  if not nm or nm == "" then
    nm = M.db and M.db.names and M.db.names[id]
    if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
  end
  return (type(nm) == "string" and nm ~= "") and nm or nil
end

-- opts.watch: a scan from the footer button (Watchlist or another tab; opts.gear
-- = gear items left out, opts.label / opts.what / opts.single name it); it asks
-- for every item list a stack price needs, not just QUICK_FOLLOW of them
local function quickStart(keys, standalone, opts)
  opts = opts or {}
  -- recipes go by name, one search each (see the top). A recipe whose name the
  -- client has not loaded yet stays out this time; the automatic quick scan
  -- asks for QUICK_NAMES of them at most (every one is a search of its own).
  local plain, named, unnamed = {}, {}, 0
  local nameMax = opts.watch and #keys or QUICK_NAMES
  for _, id in ipairs(keys) do
    if AH.SendBrowseQuery and M.IsRecipeItem and M.IsRecipeItem(id) then
      if #named < nameMax then
        local nm = recipeName(id)
        if nm then named[#named + 1] = { id = id, name = nm } else unnamed = unnamed + 1 end
      end
    else
      plain[#plain + 1] = id
    end
  end
  local kept = {}
  for _, id in ipairs(plain) do kept[#kept + 1] = id end
  for _, r in ipairs(named) do kept[#kept + 1] = r.id end
  if #kept == 0 then
    -- a click says why; the automatic quick scan and other addons' requests stay quiet
    if unnamed > 0 and opts.watch and not opts.quiet then
      M.Print("Quick Scan: the game has not loaded the " .. (unnamed == 1 and "recipe's name" or "recipes' names")
        .. " yet - please try again in a moment.")
    end
    return false
  end
  passive = nil   -- the quick scan's own searches replace the list
  local q = { keys = kept, jobs = {}, updated = {}, listed = {}, readyWait = 0, fails = 0, t0 = time(),
              total = 0, doneN = 0, followN = 0, standalone = standalone and true or false,
              watch = opts.watch and true or false, gear = opts.gear or 0, pets = opts.pets or 0,
              label = opts.label, what = opts.what, single = opts.single and true or false,
              unnamed = unnamed, followMax = opts.watch and #kept or QUICK_FOLLOW }
  for i = 1, #plain, QUICK_BATCH do
    local ids = {}
    for j = i, math.min(i + QUICK_BATCH - 1, #plain) do ids[#ids + 1] = plain[j] end
    q.jobs[#q.jobs + 1] = { kind = "browse", ids = ids }
    q.total = q.total + 1
  end
  for _, r in ipairs(named) do
    q.jobs[#q.jobs + 1] = { kind = "name", id = r.id, name = r.name }
    q.total = q.total + 1
  end
  -- the item whose offer book is open: its list too, the browse answer has only
  -- the cheapest price (Live.lua turns the list into the live book)
  for _, id in ipairs(opts.book and plain or {}) do
    if id == opts.book then
      q.jobs[#q.jobs + 1] = { kind = "item", id = id }
      q.total = q.total + 1
      break
    end
  end
  quick = q
  if standalone then
    M.scanning = true
    M.scanKind = "quick"
    M.Fire("SCAN_STATE", true)
    M.Fire("SCAN_PROGRESS", 0, quickLabel(q))
    -- standalone: the bar follows the quick scan itself
    local function step()
      if quick ~= q then return end
      M.Fire("SCAN_PROGRESS", quickProgress(q), quickLabel(q))
      C_Timer.After(0.5, step)
    end
    C_Timer.After(0.5, step)
  end
  watchState(q, true)
  quickNext()
  return true
end

-- Start a quick scan. standalone = on its own (full scan on cooldown), else it
-- runs beside a pending full snapshot. Returns true when it started.
function M.QuickItemScan(standalone)
  if quick or not M.AHOpen or not quickAvailable() then return false end
  local keys = M.QuickItemKeys()
  if #keys == 0 then return false end
  return quickStart(keys, standalone)
end

-- ===== Watchlist scan: the Watchlist tab's "Quick Scan" button ===============
-- Current prices of the watchlist items only, with the quick scan's searches:
-- no snapshot, no cooldown, any time the AH is open. A click asks for it, so
-- /midas quick (the automatic price / quick scan) does not switch it off.
-- Stored as quick rows (M.CommitQuick): today's chart point for every item
-- found, the rest of the market keeps its last scan. Returns true when it started.
-- the checks every button scan shares; true = it may start, else false and why.
-- quiet (a request of another addon, MidasAPI.RequestScan): no chat line.
local function buttonScanReady(quiet)
  if not (AH.SearchForItemKeys and AH.GetBrowseResults) then
    if not quiet then M.Print("Quick Scan: this auction house does not answer item searches.") end
    return false, "unsupported"
  end
  if not M.AHOpen then
    if not quiet then M.Print("Open the auction house first, then use Quick Scan.") end
    return false, "closed"
  end
  -- the price list read for other addons after a full scan stores nothing:
  -- it steps aside (what priceStop(false) does for it, without a word)
  if price and price.echo and not M.scanning then price = nil; M._priceScan = nil end
  if M.scanning or quick or price then
    if not quiet then M.Print("Quick Scan: a scan is still running - try again once it is done.") end
    return false, "busy"
  end
  return true
end

function M.WatchScan()
  if not buttonScanReady() then return false end
  local keys, gear = M.WatchItemKeys()
  if #keys == 0 then
    M.Print(gear > 0 and "Quick Scan: your watchlist holds only weapons and armor - the full scan prices them."
      or "Quick Scan: your watchlist is empty - add items first.")
    return false
  end
  return quickStart(keys, true, { watch = true, gear = gear })
end

-- ===== Tab scan: the footer button on every item tab ========================
-- The same scan for the items the current tab is about (UI.lua M.TabScan asks
-- the tab): the Watchlist rows on view, the crafts on screen with their
-- materials, the item on the Charts tab ... `keys` are item keys or IDs in the
-- tab's order; duplicates go, gear is counted and left out, at most WATCH_MAX.
-- opts.label = progress bar label, opts.what = plural for the summary line,
-- opts.single = one item ("Refresh item"), opts.none = line for an empty list.
-- opts.book = the item of keys whose whole list is asked for as well (offer book).
-- opts.quiet = a request of another addon: a refusal prints nothing and comes
-- back as the second value ("unsupported", "closed", "busy", "empty").
function M.ItemsScan(keys, opts)
  opts = opts or {}
  local quiet = opts.quiet and true or false
  local ready, why = buttonScanReady(quiet)
  if not ready then
    if quiet then return false, why end
    return false
  end
  local out, seen, gear, pets = {}, {}, 0, 0
  for _, k in ipairs(keys or {}) do
    local id = tonumber(k)
    if not id then
      if type(k) == "string" and k:find("^gr?:") then gear = gear + 1      -- gear base keys
      elseif type(k) == "string" and k:find("^p:") then pets = pets + 1 end -- battle pets
    elseif id > 0 and not seen[id] then
      seen[id] = true
      if isGear(id) then gear = gear + 1
      elseif #out < WATCH_MAX then out[#out + 1] = id end
    end
  end
  if #out == 0 then
    if quiet then return false, "empty" end
    if gear > 0 then
      M.Print(opts.single and "Quick Scan: weapons and armor need the full scan (a search sees one random suffix only)."
        or "Quick Scan: here are only weapons and armor - the full scan prices them.")
    elseif pets > 0 then
      M.Print("Quick Scan: battle pets need the full scan.")
    else
      M.Print(opts.none or "Quick Scan: no items to scan here.")
    end
    return false
  end
  local started = quickStart(out, true, { watch = true, gear = gear, pets = pets, label = opts.label or "Items",
                                          what = opts.what or "items", single = opts.single, quiet = quiet,
                                          book = tonumber(opts.book) })
  if quiet and not started then return false, "empty" end
  return started
end

-- What you hold, for the Net Worth tab: own auctions, then bags, bank and mail
-- of every character in scope that this AH has listed before, most valuable
-- first (item keys as strings).
function M.HeldItemKeys()
  local db, qty = M.db, {}
  if not db then return {} end
  local now = time()
  for _, c in pairs(db.chars or {}) do
    if type(c) == "table" and not c.dead and ((not M.CharInScope) or M.CharInScope(c)) then
      if type(c.auctions) == "table" and c.auctionsTs and (now - c.auctionsTs) <= 48 * 3600 then
        for k in pairs(c.auctions) do
          local id = tonumber(k); if id then qty[id] = (qty[id] or 0) + 1 end
        end
      end
      for _, part in ipairs({ "bags", "bank", "mail" }) do
        if type(c[part]) == "table" then
          for k, q in pairs(c[part]) do
            local id = tonumber(k)
            if id and type(q) == "number" then qty[id] = (qty[id] or 0) + q end
          end
        end
      end
    end
  end
  local list = {}
  for id, q in pairs(qty) do
    if M.GetSeries and M.GetSeries(tostring(id)) then
      list[#list + 1] = { id = id, v = ((M.ItemValue and M.ItemValue(id)) or 0) * q }
    end
  end
  table.sort(list, function(a, b) if a.v ~= b.v then return a.v > b.v end return a.id < b.id end)
  local out = {}
  for i, e in ipairs(list) do out[i] = tostring(e.id) end
  return out
end

-- ===== Price scan: every item's price without the snapshot ===================
-- The snapshot comes once per ~15 min; an empty browse search has no such
-- limit. The AH answers it with one row per item - cheapest unit buyout and
-- units listed - in batches (RequestMoreBrowseResults until
-- HasFullBrowseResults). That is all a daily row needs, so a complete price
-- scan is stored like a full scan (M.CommitScan with noDepth: charts, newest
-- scan day, sync). Only the offer book needs the snapshot's single auctions:
-- it stays as the last snapshot left it. A price scan that ends early, or
-- holds far fewer items than the newest full scan day, is stored as quick rows
-- (M.CommitQuick): the items it did not reach count as "not scanned".
local PRICE_WAIT = 15       -- seconds without an answer before asking again
local PRICE_TRIES = 3       -- unanswered requests in a row before giving up
local PRICE_GAP = 60        -- seconds between two price scans
local PRICE_MIN = 0.5       -- share of the newest full scan day a full market holds at least
local lastPrice = 0        -- time() of the last complete price scan

local function priceAvailable()
  return AH.SendBrowseQuery ~= nil and AH.RequestMoreBrowseResults ~= nil
    and AH.GetBrowseResults ~= nil and AH.HasFullBrowseResults ~= nil
    and not (M.db and M.db.config and M.db.config.quickScan == false)
end

-- items in the newest full scan day (0 = unknown): the size a full market has
local function marketSize()
  if not (M.Store and M.LastScanDay and M.db and M.db.realms) then return 0 end
  local ok, day = pcall(M.LastScanDay)
  if not ok or type(day) ~= "number" then return 0 end
  local n = 0
  -- item ids only: a price scan knows no suffixes, their rows (Variants.lua) are
  -- no part of what it has to reach
  for key, it in pairs(M.Store()) do
    if type(it) == "table" and it[day] and tostring(key):match("^%d+$") then n = n + 1 end
  end
  return n
end

-- browse rows -> { [itemID] = { low = cheapest unit buyout, qty = units listed } }
local function priceRows(res)
  local acc, n = {}, 0
  for _, r in ipairs(res or {}) do
    local k = type(r) == "table" and r.itemKey
    local id = k and k.itemID
    local units = type(r) == "table" and tonumber(r.totalQuantity) or 0
    if id and (k.battlePetSpeciesID or 0) == 0 and units > 0
        and type(r.minPrice) == "number" and r.minPrice > 0 then
      local a = acc[id]
      if not a then a = { low = r.minPrice, qty = 0 }; acc[id] = a; n = n + 1 end
      if r.minPrice < a.low then a.low = r.minPrice end
      a.qty = a.qty + units
    end
  end
  return acc, n
end

local function priceProgress(p)
  if p.est > 0 then return math.min(0.95, p.got / p.est) end
  return p.got > 0 and 0.5 or 0.1
end

local function priceLabel(p)
  return string.format("Prices: %d items", p.got)
end

local function priceIdle(p)
  if p.standalone then
    M.scanning = false
    M.scanKind = nil
    M.Fire("SCAN_STATE", false)
  end
end

-- end the running price scan; keep = store what it has as quick rows
local function priceStop(keep)
  local p = price
  if not p then return 0 end
  price = nil
  M._priceScan = nil
  local n = 0
  if keep and p.rows and not p.echo and M.CommitQuick then
    local acc, cnt = priceRows(p.rows)
    if cnt > 0 then n = M.CommitQuick(acc) or cnt end
  end
  priceIdle(p)
  return n
end

local function priceDone(res)
  local p = price
  price = nil
  -- Live.lua may see this last answer after us: the mark falls a frame later
  C_Timer.After(0, function() if not price then M._priceScan = nil end end)
  if p.echo then priceIdle(p); return end   -- read for other addons only: the snapshot is stored already
  local acc, n = priceRows(res)
  if n == 0 then
    priceIdle(p)
    M.Print("Price scan: the auction house sent no prices - please try again in a moment. The archive keeps your last good scan.")
    return
  end
  if p.est > 0 and n < p.est * PRICE_MIN and not (M.AtNeutralAH and M.AtNeutralAH()) then
    -- not the whole market (a search of yours answered, or a short answer):
    -- nothing may count as "not listed" because of it
    priceIdle(p)
    local stored = (M.CommitQuick and M.CommitQuick(acc)) or n
    M.Print(string.format("Price scan: the auction house sent only %d items - their prices are stored, every other item keeps its last scan.", stored))
    return
  end
  lastPrice = time()
  M._priceLast = { items = n }
  local note
  if p.standalone then
    local left = M.ScanCooldown()
    note = left > 0 and string.format(" Full scan with the offer book possible again in %d min.", math.ceil(left / 60)) or ""
  else
    note = " Still waiting for the full snapshot - it adds the offer book."
  end
  -- on its own it runs until its prices are stored
  storing = p.standalone
  local function ended() if p.standalone then storing = false; priceIdle(p) end end
  M.CommitScanSliced(acc, { noDepth = true, note = note }, ended, nil, ended)
end

local priceStep

-- ask for the first batch, or for the next one
priceStep = function()
  local p = price
  if not p then return end
  if not M.AHOpen then priceStop(true); return end
  -- the AH queues its own queries; a request sent while it is busy is lost
  if AH.IsThrottledMessageSystemReady and not AH.IsThrottledMessageSystemReady() and p.readyWait < 20 then
    p.readyWait = p.readyWait + 1
    C_Timer.After(0.5, function() if price == p then priceStep() end end)
    return
  end
  p.readyWait = 0
  local token = {}
  p.token = token
  p.own = true
  if p.answered then
    pcall(AH.RequestMoreBrowseResults)
  else
    pcall(AH.SendBrowseQuery, { searchString = "", sorts = {}, filters = {}, itemClassFilters = {} })
  end
  p.own = false
  p.sent = true
  C_Timer.After(PRICE_WAIT, function()
    if price ~= p or p.token ~= token then return end
    p.fails = p.fails + 1
    if p.fails >= PRICE_TRIES then
      local n = priceStop(true)
      if not p.echo then
        M.Print("Price scan: the auction house is not answering right now"
          .. (n > 0 and string.format(" (%d items stored).", n) or "."))
      end
      return
    end
    priceStep()
  end)
end

local function onPriceBrowse(event, added)
  local p = price
  if not (p and p.sent) then return end
  -- a new search answers with UPDATED first; ADDED before it is an older one's
  if not p.answered and event ~= "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then return end
  local okF, full = pcall(AH.HasFullBrowseResults)
  full = okF and full and true or false
  -- GetBrowseResults copies the whole list each time: the batches in between
  -- come with their own rows (ADDED), the whole list is read at the end - and
  -- not at all when the scan stores nothing
  local res
  if event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" and type(added) == "table" and p.rows and (p.echo or not full) then
    res = p.rows
    if not p.mine then           -- a list of its own to add to
      p.mine, res = true, {}
      for k = 1, #p.rows do res[k] = p.rows[k] end
    end
    for k = 1, #added do res[#res + 1] = added[k] end
  else
    local ok, all = pcall(AH.GetBrowseResults)
    if not ok or type(all) ~= "table" then return end
    res, p.mine = all, nil
  end
  -- the AH refreshing a row fires UPDATED too: no new rows, no answer
  if p.answered and #res <= p.got and not full then return end
  p.answered, p.got, p.rows, p.fails, p.token = true, #res, res, 0, nil
  if full then priceDone(res); return end
  C_Timer.After(0.1, function() if price == p then priceStep() end end)
end

-- Start a price scan. standalone = on its own (full scan on cooldown), else it
-- runs beside a pending full snapshot. Returns true when it started; false,
-- "fresh" when the last one is less than PRICE_GAP seconds old.
function M.PriceScan(standalone)
  if price or quick or not M.AHOpen or not priceAvailable() then return false end
  if time() - lastPrice < PRICE_GAP then return false, "fresh" end
  local p = { standalone = standalone and true or false, got = 0, fails = 0, drops = 0, readyWait = 0,
              est = marketSize() }
  price = p
  passive = nil   -- Midas reads the list itself now
  M._priceScan = true
  if p.standalone then
    M.scanning = true
    M.scanKind = "price"
    M.Fire("SCAN_STATE", true)
    M.Fire("SCAN_PROGRESS", 0, "Querying AH...")
    local function step()
      if price ~= p then return end
      M.Fire("SCAN_PROGRESS", priceProgress(p), priceLabel(p))
      C_Timer.After(0.5, step)
    end
    C_Timer.After(0.5, step)
  end
  priceStep()
  return true
end

-- ===== Price list for other addons ============================================
-- Midas' full scan is a snapshot, and other addons do not read a snapshot they
-- did not ask for. The price list of an empty browse search they do read
-- (Auctionator, and through its prices the addons built on them). So after an
-- own full scan Midas asks for that list once more - a price scan that stores
-- nothing: the snapshot stored a moment ago holds every row of it and more.
-- /run MidasDB.config.shareScan = false turns it off.
local function echoScan()
  if price or quick or not M.AHOpen or not priceAvailable() then return false end
  if M.db and M.db.config and M.db.config.shareScan == false then return false end
  local p = { standalone = false, echo = true, got = 0, fails = 0, drops = 0, readyWait = 0, est = 0 }
  price = p
  passive = nil
  M._priceScan = true   -- Live.lua leaves these rows alone, as in every price scan
  priceStep()
  return true
end

-- your own search in the AH window would mix with the scan's answers: the
-- price scan / quick scan steps aside (prices from your search count all the same).
-- Only another whole-market search leaves the price scan running.
-- An empty search without filters lists the whole auction house, exactly like
-- the price scan's own request (another addon's price scan sends it). A level
-- range (minLevel / maxLevel set and not 0) narrows the list like a filter.
local function wholeMarket(query)
  return type(query) == "table" and (query.searchString or "") == ""
    and not (type(query.filters) == "table" and #query.filters > 0)
    and not (type(query.itemClassFilters) == "table" and #query.itemClassFilters > 0)
    and (tonumber(query.minLevel) or 0) == 0 and (tonumber(query.maxLevel) or 0) == 0
end

-- ===== Scans other addons run ================================================
-- A whole-market search another addon sends (its own price scan) fills the
-- same list a Midas price scan reads. Midas follows it without asking for
-- anything itself: once the AH holds the complete list, it is stored like a
-- price scan (M.CommitScan with noDepth). A list narrowed by quality filters
-- only, or one far smaller than the market, is stored as quick rows: prices,
-- but no item counts as "not listed" because of it.
-- /run MidasDB.config.captureScans = false turns this and the snapshot
-- takeover below off.
local PASSIVE_MIN = 500     -- items a list needs to pass as a market while no full scan day is known
local LIST_QUERY = { SendBrowseQuery = true, SearchForFavorites = true, SearchForItemKeys = true }

local function captureOn()
  return not (M.db and M.db.config and M.db.config.captureScans == false)
end

-- no search text and no item class filter: every item, at most narrowed by quality
local function allItems(query)
  return type(query) == "table" and (query.searchString or "") == ""
    and not (type(query.itemClassFilters) == "table" and #query.itemClassFilters > 0)
end

local function passiveStart(fn, query)
  passive = nil
  if fn ~= "SendBrowseQuery" or not allItems(query) then return end
  if not M.AHOpen or not captureOn() or not priceAvailable() then return end
  passive = { exact = wholeMarket(query), answered = false }
end

local function onPassiveBrowse(event)
  local s = passive
  if not s then return end
  -- a new search answers with UPDATED first; ADDED before it is an older one's
  if not s.answered and event ~= "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then return end
  s.answered = true
  local okF, full = pcall(AH.HasFullBrowseResults)
  if not (okF and full) then return end
  local ok, res = pcall(AH.GetBrowseResults)
  if not ok or type(res) ~= "table" then return end
  passive = nil
  local acc, n = priceRows(res)
  if n == 0 then return end
  local est = marketSize()
  local market = s.exact and ((est > 0 and n >= est * PRICE_MIN) or (est == 0 and n >= PASSIVE_MIN))
  if market or (s.exact and M.AtNeutralAH and M.AtNeutralAH()) then
    lastPrice = time()
    if scanPending then M._priceLast = { items = n } end
    -- its rows per gear variant follow through the import (Import.lua)
    M.CommitScanSliced(acc, { noDepth = true, note = " Read from another addon's scan." }, nil,
      function() if M.ImportAfterScan then M.ImportAfterScan() end end)
  elseif M.CommitQuick then
    M.CommitQuick(acc)
  end
end

-- M._userSearchAt / M._userAbortAt (GetTime): when a search not sent by Midas
-- went out, and when one stopped a scan - MidasAPI.RequestScan waits after it
local function nowT() return (GetTime and GetTime()) or time() end
local function onForeignQuery(fn, query)
  local p, q = price, quick
  if (p and p.own) or (q and q.own) then return end
  M._userSearchAt = nowT()
  if p then
    if fn == "SendBrowseQuery" and wholeMarket(query) then
      -- the same list starts over: read it again from its first batch
      p.answered, p.got, p.rows = false, 0, nil
      return
    end
    M._userAbortAt = nowT()
    local n = priceStop(true)
    if not p.echo then
      M.Print("Price scan stopped - you searched the auction house yourself"
        .. (n > 0 and string.format(" (%d items stored).", n) or "."))
    end
  elseif q then
    M._userAbortAt = nowT()
    local n = quickStop(true)
    if q.standalone then
      M.scanning = false
      M.scanKind = nil
      M.Fire("SCAN_STATE", false)
    end
    M.Print("Quick scan stopped - you searched the auction house yourself"
      .. (n > 0 and string.format(" (%d items stored).", n) or "."))
  end
  -- a new list replaces the one being followed; a search for one item leaves it
  if LIST_QUERY[fn] then passiveStart(fn, query) end
end
if hooksecurefunc and AH then
  for _, fn in ipairs({ "SendBrowseQuery", "SearchForFavorites", "SendSearchQuery", "SearchForItemKeys" }) do
    if type(AH[fn]) == "function" then
      pcall(hooksecurefunc, AH, fn, function(query) onForeignQuery(fn, query) end)
    end
  end
end

local function abort(msg)
  stopDriver()
  if ticker then ticker:Cancel(); ticker = nil end
  M.scanning = false
  M.scanKind = nil
  scanPending = false
  quickStop(true)   -- keeps what a quick scan found so far
  priceStop(true)   -- and what a price scan has received
  M.Fire("SCAN_STATE", false)
  if msg then M.Print(msg) end
end
M.AbortScan = abort

local function lastReplicate()
  return (M.db and M.db.config and M.db.config.lastReplicate) or 0
end

-- seconds until the next snapshot may be requested (0 = now)
function M.ScanCooldown()
  local left = REPLICATE_CD - (time() - lastReplicate())
  return left > 0 and left or 0
end

-- 40 item ids of the snapshot the client holds: the same = still the same one
-- (Variants.lua reads rows again after the scan was stored)
local function rowIds()
  local num = AH.GetNumReplicateItems() or 0
  local h = num
  for k = 0, num > 0 and 39 or -1 do
    h = (h * 31 + (tonumber((select(17, AH.GetReplicateItemInfo(math.floor(k * (num - 1) / 39))))) or 0)) % 2147483647
  end
  return h
end

local function replicateLink(i)
  local link = AH.GetReplicateItemLink and AH.GetReplicateItemLink(i)
  return type(link) == "string" and link ~= "" and link or nil
end

-- foreign: a snapshot another addon asked for - an empty or unreadable one is
-- that addon's matter, Midas stays quiet about it
local function processSnapshot(foreign)
  local num = AH.GetNumReplicateItems() or 0
  if num == 0 then
    abort(not foreign and "Scan: the server sent an empty snapshot - please try again in a moment. The archive keeps your last good scan." or nil)
    return
  end
  local acc, i = {}, 0
  -- weapons and armor also by random suffix (Variants.lua)
  local ids = M.VariantPass and rowIds()
  local pass = ids and M.VariantPass({
    read = function(row)
      local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = AH.GetReplicateItemInfo(row)
      return itemID, count, buyout, replicateLink(row)
    end,
    valid = function() return rowIds() == ids end,
  })
  driver = driver or CreateFrame("Frame")
  driver:SetScript("OnUpdate", function(self)
    if not M.AHOpen then abort("Scan aborted (auction house closed)."); return end
    local stop = i + CHUNK; if stop > num then stop = num end
    local clock = debugprofilestop
    local t0 = clock and clock()
    while i < stop do
      if clock and i % READ_CHECK == 0 and clock() - t0 >= READ_MS then break end
      -- replicate rows are 0-based
      local name, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = AH.GetReplicateItemInfo(i)
      i = i + 1
      count = count or 1
      if itemID and count > 0 then
        local a = acc[itemID]
        if not a then a = { qty = 0 }; acc[itemID] = a end
        a.name = a.name or (name ~= "" and name or nil)   -- remembered account-wide (Charts search; uncached items report "")
        a.qty = a.qty + count
        if buyout and buyout > 0 then        -- buyout is the whole row (stack) price
          local unit = math.floor(buyout / count)
          if not a.low or unit < a.low then a.low = unit end
          -- supply ladder: units + auctions per unit price (Data.lua keeps the cheapest)
          local lv = a.lv; if not lv then lv = {}; a.lv = lv end
          local st = lv[unit]; if not st then st = { 0, 0 }; lv[unit] = st end
          st[1] = st[1] + count; st[2] = st[2] + 1
        end
        if pass and pass.isGear(itemID) then pass.add(i - 1, itemID, count, buyout, replicateLink(i - 1)) end
      end
    end
    M.Fire("SCAN_PROGRESS", i / num, string.format("Scanning %d%%", math.floor(i / num * 100)))
    if i >= num then
      self:SetScript("OnUpdate", nil)
      local function ended()
        storing = false
        M.scanning = false
        M.scanKind = nil
        M.Fire("SCAN_STATE", false)
      end
      if next(acc) == nil then
        ended()
        -- rows arrived but none were readable: never commit (an empty commit
        -- would wipe the offer-book depth) - say what happened instead
        if not foreign then M.Print(string.format("Scan: %d rows received but none were readable - please try again later. The archive keeps your last good scan.", num)) end
        return
      end
      -- the scan runs until it is stored (several frames)
      storing = true
      M.Fire("SCAN_PROGRESS", 1, "Storing prices")
      M.CommitScanSliced(acc, pass and pass.open > 0 and { note = " " .. M.VARIANT_NOTE } or nil, ended, function(stored, day, now)
        if stored and pass then pass.start(day, now) end
        -- an own full scan: let the other addons have its prices too
        if not foreign then echoScan()
        elseif M.ImportAfterScan then M.ImportAfterScan() end
      end, ended)
    end
  end)
end

-- Asking for a snapshot. The server answers within seconds to minutes (it is
-- slowest in the evening) and now and then loses a request. So: wait until
-- the AH's throttled message system is ready, ask, ask again at RETRY_AT if
-- nothing came, keep waiting up to TIMEOUT - and a snapshot that still
-- arrives after that (within LATE, AH open) is stored all the same.
local RETRY_AT = { 45, 120 }   -- seconds after the click
local MAX_TRIES = #RETRY_AT + 1
local SLOW_NOTE = 90           -- one chat note when the server takes this long
local LATE = 600
local tries, readyWait, started, noted, waitingReady = 0, 0, 0, false, false
local lateUntil, quickTried, quickRan

-- A snapshot another addon asks for (its own full scan) is the same snapshot
-- Midas would get, and it uses up the ~15 min the server allows per account.
-- Midas notes the request and stores the answer like its own full scan.
-- A request inside the ~15 min after the last snapshot (Midas' own or one
-- taken over) gets no new snapshot from the server: it is not noted, so the
-- rows still in the client are never stored again as a scan of "now".
-- Midas counts the ~15 min from the answer, other addons count from their
-- request (Auctionator does). After a slow answer their next request therefore
-- comes while Midas still counts. Such a request is noted too, and its answer
-- stored when the rows are not those of the last snapshot (snapshotSig).
local ownAsk = false
local foreignAsk            -- time() another addon asked for a snapshot (nil = none)
local foreignEarly = false  -- it asked 15 min after the last request, not yet after the answer
local askedAt               -- time() of the first request still without an answer
if hooksecurefunc and type(AH.ReplicateItems) == "function" then
  pcall(hooksecurefunc, AH, "ReplicateItems", function()
    local t = time()
    if not askedAt or t - askedAt > LATE then askedAt = t end
    if ownAsk then return end
    foreignEarly = false
    if M.ScanCooldown() == 0 then foreignAsk = t; return end
    local last = M.db and M.db.config and M.db.config.lastSnapshot
    if type(last) == "table" and last.at == lastReplicate() and t - (last.ask or t) >= REPLICATE_CD then
      foreignAsk, foreignEarly = t, true
    else
      foreignAsk, askedAt = nil, nil
    end
  end)
end

-- a short mark of the snapshot the client holds: its size and 40 rows of it
local function snapshotSig()
  local num = AH.GetNumReplicateItems() or 0
  local h = num
  for k = 0, num > 0 and 39 or -1 do
    local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID =
      AH.GetReplicateItemInfo(math.floor(k * (num - 1) / 39))
    h = (h * 31 + (tonumber(count) or 0) * 7 + (tonumber(buyout) or 0) % 1000003 + (tonumber(itemID) or 0)) % 2147483647
  end
  return h
end

-- the server answered: NOW the ~15-min cooldown is real, for the whole account
local function stampSnapshot()
  local c = M.db and M.db.config
  if c then
    c.lastReplicate = time()
    c.lastSnapshot = { at = c.lastReplicate, ask = askedAt or c.lastReplicate, sig = snapshotSig() }
  end
  askedAt = nil
end

local function send()
  if not (scanPending and M.AHOpen) or waitingReady or tries >= MAX_TRIES then return end
  -- the AH queues its own queries; a request sent while it is busy is lost
  if AH.IsThrottledMessageSystemReady and not AH.IsThrottledMessageSystemReady() and readyWait < 20 then
    readyWait = readyWait + 1
    waitingReady = true
    C_Timer.After(0.5, function() waitingReady = false; send() end)
    return
  end
  tries = tries + 1
  ownAsk = true
  AH.ReplicateItems()
  ownAsk = false
end

local function tick()
  if not scanPending then
    if ticker then ticker:Cancel(); ticker = nil end
    return
  end
  local t = GetTime() - started
  local clock = string.format("%d:%02d", math.floor(t / 60), math.floor(t % 60))
  if price and not price.standalone then
    M.Fire("SCAN_PROGRESS", priceProgress(price), priceLabel(price) .. "  \194\183  " .. clock)
  elseif quick and not quick.standalone then
    M.Fire("SCAN_PROGRESS", quickProgress(quick), quickLabel(quick) .. "  \194\183  " .. clock)
  elseif quickRan then
    M.Fire("SCAN_PROGRESS", 0, "Waiting for the full scan  " .. clock)
  else
    M.Fire("SCAN_PROGRESS", 0, "Waiting for the server  " .. clock)
  end
  if not noted and t >= SLOW_NOTE then
    noted = true
    M.Print("Scan: the server is slow to send its snapshot right now (busy hours) - Midas keeps waiting up to 5 minutes while the AH is open.")
  end
  local nextAt = RETRY_AT[tries]
  if nextAt and t >= nextAt then send() end
  -- no snapshot yet: read every price from a browse search in the meantime,
  -- or at least the items that matter to you
  if not quickTried and t >= QUICK_AFTER then
    quickTried = true
    quickRan = M.PriceScan(false) or M.QuickItemScan(false)
  end
  if t >= TIMEOUT then
    lateUntil = time() + LATE
    local last = M._quickLast
    local pl = M._priceLast
    if pl and pl.items > 0 then
      abort("Scan: no full snapshot after 5 minutes (busy hours). The price scan stored today's prices for " .. pl.items .. " items - if the snapshot still comes while the AH is open, Midas stores it.")
    elseif quickRan and last and last.updated > 0 then
      abort("Scan: no full snapshot after 5 minutes (busy hours). The quick scan updated " .. last.updated .. " of your items - if the snapshot still comes while the AH is open, Midas stores it.")
    else
      abort("Scan: no snapshot after 5 minutes (asked " .. tries .. " times). The server sends one full snapshot per ~15 minutes per account and is slow at busy hours - if it still comes while the AH is open, Midas stores it. The archive keeps your last good scan.")
    end
  end
end

-- Trigger a full snapshot. Needs the AH open and the replicate cooldown free.
function M.Scan(verbose)
  if M.scanning then if verbose then M.Print("Scan already running.") end return end
  if not M.AHOpen then if verbose then M.Print("Open the auction house first, then scan.") end return end
  local left = M.ScanCooldown()
  if left > 0 then
    if verbose then
      local started, why = M.PriceScan(true)
      if started then
        M.Print(string.format("Full scan on cooldown (%d min) - price scan of the whole auction house instead.", math.ceil(left / 60)))
      elseif why == "fresh" then
        M.Print(string.format("Prices were scanned less than a minute ago. Full scan with the offer book possible again in %d min.", math.ceil(left / 60)))
      elseif M.QuickItemScan(true) then
        M.Print(string.format("Full scan on cooldown (%d min) - quick scan of your items instead.", math.ceil(left / 60)))
      else
        M.Print(string.format("Full scan on cooldown - try again in %d min.", math.ceil(left / 60)))
      end
    end
    return
  end
  M.scanning = true
  M.scanKind = "full"
  scanPending = true
  tries, readyWait, noted, waitingReady, lateUntil = 0, 0, false, false, nil
  quickTried, quickRan, M._quickLast, M._priceLast = false, false, nil, nil
  started = GetTime()
  -- the cooldown stamp is set when the server actually ANSWERS (REPLICATE
  -- event below): a failed request must not lock the button for 15 minutes
  M.Fire("SCAN_STATE", true)
  M.Fire("SCAN_PROGRESS", 0, "Querying AH...")
  if verbose then M.Print("Starting full scan...") end
  if ticker then ticker:Cancel() end
  ticker = C_Timer.NewTicker(1, tick)
  send()
end
M.Ingest = M.Scan   -- backwards-compatible alias for older call sites

local function onReplicate()
  -- ours (or a late answer to ours after Midas stopped waiting), or the
  -- answer to another addon's request; a snapshot nobody was seen asking
  -- for is left alone
  -- a quick / price scan of its own (Watchlist Quick Scan) steps aside for it
  local late = not scanPending and lateUntil and time() <= lateUntil and M.AHOpen
    and not (M.scanning and not (price or quick))
  if scanPending or late then
    scanPending, lateUntil, foreignAsk = false, nil, nil
    if ticker then ticker:Cancel(); ticker = nil end
    quickStop()   -- the full snapshot covers every item
    priceStop()
    if late then
      M.scanning = true
      M.scanKind = "full"
      M.Fire("SCAN_STATE", true)
      M.Print("Scan: the server's snapshot arrived late - storing it now.")
    end
    stampSnapshot()
    processSnapshot()
  elseif foreignAsk and time() - foreignAsk <= LATE and M.AHOpen and captureOn()
      and not (M.scanning and not (price or quick)) then   -- not while a snapshot is being read
    foreignAsk = nil
    -- asked a little early: rows Midas has stored already are no new scan
    if foreignEarly then
      foreignEarly = false
      local last = M.db and M.db.config and M.db.config.lastSnapshot
      if last and last.sig == snapshotSig() then return end
    end
    quickStop()   -- the full snapshot covers every item
    priceStop()
    M.scanning = true
    M.scanKind = "full"
    M.Fire("SCAN_STATE", true)
    stampSnapshot()        -- used up for ~15 min, whoever asked
    M.Print("Scan: another addon asked for a full snapshot - Midas stores it too.")
    processSnapshot(true)
  end
end

-- AH events ------------------------------------------------------------------
local ev = CreateFrame("Frame")
M.SafeRegister(ev, "AUCTION_HOUSE_SHOW")
M.SafeRegister(ev, "AUCTION_HOUSE_CLOSED")
M.SafeRegister(ev, "REPLICATE_ITEM_LIST_UPDATE")
-- a request the AH could not send: ask again in a second (counts as a try)
M.SafeRegister(ev, "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
-- answers to the quick scan
M.SafeRegister(ev, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
M.SafeRegister(ev, "AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
M.SafeRegister(ev, "ITEM_SEARCH_RESULTS_UPDATED")
M.SafeRegister(ev, "ITEM_SEARCH_RESULTS_ADDED")
M.SafeRegister(ev, "COMMODITY_SEARCH_RESULTS_UPDATED")
ev:SetScript("OnEvent", function(_, event, arg1)
  if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
    if price then onPriceBrowse(event, arg1) elseif quick then onQuickBrowse(event) elseif passive then onPassiveBrowse(event) end
    return
  elseif event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED"
      or event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
    if quick then onQuickItem(event, arg1) end
    return
  end
  if event == "AUCTION_HOUSE_SHOW" then
    M.AHOpen = true
    M.Fire("AH_SHOW")
    if M.db and M.db.config and M.db.config.autoScan == true then
      C_Timer.After(2, function() M.Scan(false) end)
    end
  elseif event == "AUCTION_HOUSE_CLOSED" then
    M.AHOpen = false
    M.Fire("AH_CLOSED")
    lateUntil = nil   -- the snapshot rows cannot be read once the AH is closed
    foreignAsk, passive = nil, nil
    -- a scan that is being stored needs the auction house no more
    if scanPending or (M.scanning and not storing) then abort("Scan aborted (auction house closed).") end
    quickStop(true)
    priceStop(true)
  elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
    if scanPending then C_Timer.After(1, send) end
    -- the dropped one may have been the price scan's: ask once more
    local p = price
    if p and p.sent and p.drops < 5 then
      p.drops = p.drops + 1
      C_Timer.After(1, function() if price == p then priceStep() end end)
    end
    -- the dropped one may have been the quick scan's: send it once more
    local q = quick
    local job = q and q.job
    if job and (job.tries or 0) < 3 then
      C_Timer.After(1, function() if quick == q and q.job == job then quickSend() end end)
    end
  elseif event == "REPLICATE_ITEM_LIST_UPDATE" then
    -- while a scan is being stored: right after it
    if storing then M.Work(onReplicate) else onReplicate() end
  end
end)
