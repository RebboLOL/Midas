-- Midas – Variants: prices per random suffix ("of the Eagle") from Midas' own full scan
-- An auction row of the full scan names its item id only; which suffix the piece
-- carries is in its item link. The scanners (Scanner.lua, ScannerModern.lua) hand
-- every weapon and armor row to a pass from here. It files the price under the
-- key the import uses as well (Data.lua "Gear with a random suffix"):
-- "gr:<id>:<suffix text>". The plain row of the item stays what it was, the
-- cheapest auction of any variant.
--
-- The client has a link only for items it has loaded; right after a scan most of
-- them are not. So the pass asks for the missing ones and reads their rows again
-- while the auction house is open. An item is stored once ALL its rows are read:
-- a variant's price is never "the cheapest of those I could see".
--
-- Kept is the last price: a day row made here carries v = 1, and the next one of
-- the same variant removes it. Rows of variants on the watchlist or with a price
-- alert carry no mark and add up to a history, and so do rows another source
-- brings (Import.lua takes the mark away).
local ADDON, M = ...

-- ===== the suffix in an item link ============================================
-- WoW Forever: a bonus id of the link (Data.lua GEAR_BONUS). Classic auction
-- house: the suffix id, the 7th field; positive ids are ItemRandomProperties,
-- negative ones ItemRandomSuffix (Burning Crusade items). { positive, negative }
local CLASSIC = not M.MODERN_AH and {
  ["of Agility"] = { "14 17-18 93 111 132 151 167-168 171-173 211-212 267 358-382 1279-1284", "18 63" },
  ["of Arcane Protection"] = { "", "31" },
  ["of Arcane Resistance"] = { "1307-1352", "324" },
  ["of Arcane Wrath"] = { "1799-1836", "21" },
  ["of Beast Slaying"] = { "49 64 76 91 110 130 149" },
  ["of Blocking"] = { "1647-1703", "47" },
  ["of Blood"] = { "2342" },
  ["of Concentration"] = { "2067-2104", "30" },
  ["of Critical Strike"] = { "51 78 116 156" },
  ["of Defense"] = { "48 62 74 89 108 128 147 1607-1637", "27" },
  ["of Dodge"] = { "", "325" },
  ["of Eluding"] = { "1742-1798", "29" },
  ["of Fevers"] = { "2341" },
  ["of Fiery Wrath"] = { "1875-1912", "22" },
  ["of Fire Protection"] = { "", "32" },
  ["of Fire Resistance"] = { "1399-1444", "326" },
  ["of Frost Protection"] = { "", "33" },
  ["of Frost Resistance"] = { "1353-1398", "327" },
  ["of Frozen Wrath"] = { "1951-1988", "23" },
  ["of Grasping"] = { "2339", "602" },
  ["of Healing"] = { "2027-2064", "26 61" },
  ["of Holy Wrath"] = { "1913-1950" },
  ["of Intellect"] = { "5 25-26 94 112 133 152 174-178 213-214 383-408 1285-1290", "19" },
  ["of Magic"] = { "", "65" },
  ["of Marksmanship"] = { "1704-1741" },
  ["of Nature Protection"] = { "", "34" },
  ["of Nature Resistance"] = { "1491-1536", "328" },
  ["of Nature's Wrath"] = { "1989-2026", "24" },
  ["of Obliteration"] = { "2343" },
  ["of Plagues"] = { "2340" },
  ["of Power"] = { "1547-1592", "20 64" },
  ["of Proficiency"] = { "39-47 52-54 56-60 63 66-73 75 81-88 90 100-107 109 120-127 129 139-146 148" },
  ["of Quality"] = { "32-34 80 99 119 138" },
  ["of Regeneration"] = { "2105-2142", "28" },
  ["of Restoration"] = { "2146-2148 2153 2156 2160 2162 2323 2326 2329 2333 2336", "330" },
  ["of Retaliation"] = { "50 65 77 92 131 150" },
  ["of Shadow Protection"] = { "", "35" },
  ["of Shadow Resistance"] = { "1445-1490", "329" },
  ["of Shadow Wrath"] = { "1837-1874", "25" },
  ["of Sorcery"] = { "2143-2145 2152 2155 2159 2161 2315 2325 2328 2332 2335", "332" },
  ["of Spirit"] = { "16 27-28 95 113 134 153 179-183 215-216 409-434 1291-1296", "15" },
  ["of Stamina"] = { "15 19 22 96 114 135 154 184-188 217-218 287 333-357 1267-1272", "16 84" },
  ["of Strangulation"] = { "2338" },
  ["of Strength"] = { "6 23-24 97 115 136 155 189-193 219-220 307-332 1273-1278", "17 62" },
  ["of Striking"] = { "2149-2151 2154 2157-2158 2163 2324 2327 2330 2334 2337", "331" },
  ["of Toughness"] = { "29-31 79 98 118 137 194-198 207 210" },
  ["of Twain"] = { "117" },
  ["of the Ancestor"] = { "", "54" },
  ["of the Bandit"] = { "", "40" },
  ["of the Battle"] = { "", "56" },
  ["of the Bear"] = { "1179-1263", "7 68" },
  ["of the Beast"] = { "", "41" },
  ["of the Boar"] = { "1094-1178", "12" },
  ["of the Champion"] = { "", "45" },
  ["of the Crusade"] = { "", "52" },
  ["of the Eagle"] = { "839-923", "6 69" },
  ["of the Elder"] = { "", "44" },
  ["of the Falcon"] = { "227 229 231-238 247-255 435-500", "11" },
  ["of the Gorilla"] = { "924-1008", "10" },
  ["of the Grove"] = { "", "49" },
  ["of the Hierophant"] = { "", "42" },
  ["of the Hunt"] = { "", "50" },
  ["of the Invoker"] = { "", "39" },
  ["of the Knight"] = { "", "66" },
  ["of the Mind"] = { "", "51" },
  ["of the Monkey"] = { "584-668", "5 78" },
  ["of the Moon"] = { "", "59" },
  ["of the Necromancer"] = { "", "601" },
  ["of the Nightmare"] = { "", "55" },
  ["of the Owl"] = { "754-838", "9" },
  ["of the Physician"] = { "", "37" },
  ["of the Prophet"] = { "", "38" },
  ["of the Shadow"] = { "", "57" },
  ["of the Soldier"] = { "", "43" },
  ["of the Sorcerer"] = { "", "36" },
  ["of the Sun"] = { "", "58" },
  ["of the Tiger"] = { "669-753", "14" },
  ["of the Vision"] = { "", "53" },
  ["of the Whale"] = { "1009-1093", "8 81" },
  ["of the Wild"] = { "", "60" },
  ["of the Wolf"] = { "228 256 501-583", "13" },
} or nil

local FIELD = ":[^:|]*"
local P_MODERN = "item:%d+" .. FIELD:rep(11) .. ":(%d+):([%d:]+)"
local P_CLASSIC = "item:%d+" .. FIELD:rep(5) .. ":(%-?%d+)"
local labelOf          -- bonus id / suffix id -> suffix text

local function labels()
  if labelOf then return labelOf end
  labelOf = {}
  if CLASSIC then
    for text, ids in pairs(CLASSIC) do
      for side = 1, 2 do
        local sign = side == 1 and 1 or -1
        for a, b in (ids[side] or ""):gmatch("(%d+)%-?(%d*)") do
          for id = tonumber(a), tonumber(b) or tonumber(a) do labelOf[sign * id] = text end
        end
      end
    end
    CLASSIC = nil
  else
    local n = 1
    while M.GearBonusID(n) do
      labelOf[M.GearBonusID(n)] = M.GearSuffixLabel(n)
      n = n + 1
    end
  end
  return labelOf
end

-- the suffix text of an item link, nil = the piece carries none (or one nobody
-- knows). The name does not decide: "Ring of Defense" is a plain item.
function M.GearLinkSuffix(link)
  if type(link) ~= "string" then return nil end
  if M.MODERN_AH then
    local n, rest = link:match(P_MODERN)
    n = tonumber(n)
    if not n then return nil end
    local by = labels()
    for bonus in rest:gmatch("%d+") do
      if n <= 0 then break end
      n = n - 1
      local s = by[tonumber(bonus)]
      if s then return s end
    end
    return nil
  end
  local id = tonumber(link:match(P_CLASSIC))
  return id and id ~= 0 and labels()[id] or nil
end

-- every suffix text there is, one entry each (Data.lua's list and, on the
-- classic auction house, those only its items carry)
local all
function M.GearLabels()
  if all then return all end
  local list, seen = {}, {}
  local function add(s) if s and not seen[s] then seen[s] = true; list[#list + 1] = s end end
  local n = 1
  while M.GearSuffixLabel(n) do add(M.GearSuffixLabel(n)); n = n + 1 end
  for _, s in pairs(labels()) do add(s) end
  all = list
  return all
end

-- "gr:<id>:<suffix text>" for the link of a piece with a random suffix, else nil
function M.GearLinkKey(link)
  local s = M.GearLinkSuffix(link)
  local id = s and link:match("item:(%d+)")
  return id and ("gr:" .. id .. ":" .. s) or nil
end

-- true = a variant missing from the newest scan day, but nobody read the
-- variants of its item that day (a price scan or a guild mate's scan names the
-- item id only). "Not listed" would be a guess then; its last price has an age.
function M.VariantUnread(key)
  local id = type(key) == "string" and key:match("^gr:(%d+):")
  local store = id and M.IterItems()
  local base = store and store[id]
  if not base then return false end
  local newest = -1
  for day, rec in pairs(base) do
    if day > newest and not rec.quick then newest = day end
  end
  if newest < M.LastScanDay() then return false end   -- the whole item is gone
  local pre = "gr:" .. id .. ":"
  for _, s in ipairs(M.GearLabels()) do
    local it = store[pre .. s]
    if it and it[newest] then return false end
  end
  return true
end

-- ===== storing ===============================================================
-- Variants whose daily history is kept
local function tracked(key, rk)
  local db = M.db
  local al = db.alerts and db.alerts[rk]
  return ((db.watch and db.watch[key]) or (al and al[key])) and true or false
end

-- vars = { [suffix text] = { low, qty } } of one item, seen at `now` on `day`.
-- Same lattice as every scan row (low = MIN, qty = MAX, cur = the newest).
-- Changed keys are appended to `touched`; returns how many were stored.
function M.CommitVariants(id, vars, day, now, touched)
  local store, rk, n = M.Store(), M.RealmKey(), 0
  for s, a in pairs(vars) do
    if a.low then
      local key = "gr:" .. id .. ":" .. s
      local low = a.low < 1 and 1 or a.low
      local keep = tracked(key, rk)
      local it = store[key]
      if not it then it = {}; store[key] = it end
      local rec = it[day]
      if not rec then
        -- cur only when it differs from low: thousands of rows, one field less
        it[day] = { low = low, qty = a.qty, ts = now, v = (not keep) and 1 or nil }
      else
        if low < rec.low then rec.low = low end
        if a.qty > (rec.qty or 0) then rec.qty = a.qty end
        rec.cur = (low ~= rec.low) and low or nil
        rec.ts = now
        if keep then rec.v = nil end
      end
      if not keep then
        for d, r in pairs(it) do
          if d ~= day and type(r) == "table" and r.v then it[d] = nil end
        end
      end
      n = n + 1
      touched[#touched + 1] = key
      -- lists follow when the pass ends (M.DirtyItems); a tooltip asks earlier
      if M._mCache and M._mCache.items then M._mCache.items[key] = nil end
    end
  end
  return n
end

-- ===== the pass ==============================================================
-- One at a time. src = {
--   read(i)  -> item id, count, buyout, link   (row i of the list, live)
--   valid()  -> false once the list is no longer this scan's }
local ASK_STEP, ASK_MAX = 0.1, 50    -- 50 items asked for every 0.1 s
local READ_MAX = 1500                -- rows read again per frame
local STORE_MAX = 400                -- items stored per frame
local PASS_MS = 4                    -- milliseconds per frame for both
local WAIT, TRIES = 4, 3             -- seconds until an item is asked for again
local CHECK = 0.5                    -- seconds between two looks at the list
local LIMIT = 180                    -- seconds a pass may run

-- behind "Full scan stored" while rows are still missing
-- (the classic list is gone with your next search)
M.VARIANT_NOTE = M.MODERN_AH and "Prices per random suffix follow - keep the auction house open for a moment."
  or "Prices per random suffix follow - keep the auction house open and wait with your next search for a moment."

local active, driver

-- the row of a piece with link: into the price of its variant
local function put(e, count, buyout, link)
  local s = M.GearLinkSuffix(link)
  if not s then return end
  local a = e.v[s]
  if not a then a = { qty = 0 }; e.v[s] = a end
  a.qty = a.qty + count
  if buyout and buyout > 0 then
    local unit = math.floor(buyout / count)
    if not a.low or unit < a.low then a.low = unit end
  end
end

local function request(id)
  if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id)
  else M.GetItemInfo(id) end          -- asking for it loads it
end

local store
local function finish(p, why)
  if active ~= p then return end
  active = nil
  driver:SetScript("OnUpdate", nil)
  driver:UnregisterAllEvents()
  local left = p.dropped + p.open
  -- tens of thousands of variants: in slices
  M.Work(function(tick)
    if why ~= "newer" then
      -- pieces whose rows were all read need neither the list nor the auction house
      local ids = {}
      for id, e in pairs(p.list) do
        if not e.miss and next(e.v) then ids[#ids + 1] = id end
      end
      for i = 1, #ids do store(p, ids[i], p.list[ids[i]]); tick() end
    end
    if p.stored > 0 then
      local part, n = {}, 0
      for i = 1, #p.touched do
        n = n + 1; part[n] = p.touched[i]
        if n == 500 then M.DirtyItems(part, "scan", true); part, n = {}, 0; tick(10) end
      end
      if n > 0 then M.DirtyItems(part, "scan", true) end
      if M.CheckAlerts then M.CheckAlerts() end
      M.Fire("DATA_CHANGED", "prices", true, "scan")
    end
    if p.stored > 0 or left > 0 then
      local msg = string.format("Suffix prices stored: %s variants of %s items.", M.CountText(p.stored), M.CountText(p.items))
      if left > 0 then
        msg = msg .. string.format(" %s weapons and armor pieces could not be read%s, they keep their last prices.",
          M.CountText(left), why == "closed" and " before the auction house closed" or "")
      end
      M.Print(msg)
    end
  end)
end

-- the open rows of an item once more; all read = ready to be stored
local function reread(p, id, e)
  local miss, still = e.miss, nil
  for k = 1, #miss do
    local rid, count, buyout, link = p.src.read(miss[k])
    if rid ~= id then return nil end                 -- another list by now
    if link then put(e, count or 1, buyout, link)
    else still = still or {}; still[#still + 1] = miss[k] end
  end
  e.miss = still
  return true
end

store = function(p, id, e)
  local n = M.CommitVariants(id, e.v, p.day, p.ts, p.touched)
  if n > 0 then p.items = p.items + 1; p.stored = p.stored + n end
  p.list[id] = nil
end

local function onUpdate(_, elapsed)
  local p = active
  if not p then return end
  if not M.AHOpen then finish(p, "closed"); return end
  local t = GetTime()
  p.checkIn = p.checkIn - (elapsed or 0)
  if p.checkIn <= 0 then
    p.checkIn = CHECK
    if t - p.t0 > LIMIT or not p.src.valid() then finish(p); return end
    -- asked, no answer: read it anyway, then ask again or let it go
    for id, at in pairs(p.asked) do
      if t - at > WAIT then
        p.asked[id] = nil
        local e = p.list[id]
        if e and e.again then e.again = nil; p.queue[#p.queue + 1] = id
        else p.ready[#p.ready + 1] = id end
      end
    end
  end
  -- 1) rows of items that are loaded by now
  local rows, items = 0, 0
  local clock = debugprofilestop
  local t0 = clock and clock()
  while p.readyAt <= #p.ready and rows < READ_MAX and items < STORE_MAX
      and not (clock and items > 0 and clock() - t0 >= PASS_MS) do
    local id = p.ready[p.readyAt]
    p.readyAt = p.readyAt + 1
    local e = p.list[id]
    if e then
      items = items + 1
      if e.miss then
        rows = rows + #e.miss
        if not reread(p, id, e) then finish(p); return end
        if not e.miss then p.open = p.open - 1 end
      end
      if not e.miss then store(p, id, e)
      elseif (e.tries or 0) < TRIES then
        -- still no link: the next event of the item reads it again, else it is
        -- asked for once more after WAIT
        e.again = true
        p.asked[id] = t
      else p.list[id] = nil; p.open = p.open - 1; p.dropped = p.dropped + 1 end
    end
  end
  -- 2) ask for the next ones
  p.askIn = p.askIn - (elapsed or 0)
  if p.askIn <= 0 then
    p.askIn = ASK_STEP
    for _ = 1, ASK_MAX do
      local id = p.queue[p.queueAt]
      if not id then break end
      p.queueAt = p.queueAt + 1
      local e = p.list[id]
      if e then
        e.tries = (e.tries or 0) + 1
        p.asked[id] = t
        request(id)
      end
    end
  end
  if p.readyAt > #p.ready and p.queueAt > #p.queue and next(p.asked) == nil then finish(p) end
end

local function onEvent(_, _, id)
  local p = active
  if p and p.asked[id] then
    p.asked[id] = nil
    p.ready[#p.ready + 1] = id
  end
end

-- A pass for the scan that is being read. add(i, id, count, buyout, link) for
-- every row; items that are neither weapon nor armor are skipped at once.
-- start() after the scan was stored for this market.
function M.VariantPass(src)
  local p = { src = src, list = {}, gear = {}, open = 0, dropped = 0, items = 0, stored = 0 }
  function p.isGear(id)
    local g = p.gear[id]
    if g == nil then g = M.IsGearItem(id) == true; p.gear[id] = g end
    return g
  end
  function p.add(i, id, count, buyout, link)
    local e = p.list[id]
    if not e then e = { v = {} }; p.list[id] = e end
    if link then put(e, count, buyout, link)
    else
      local miss = e.miss
      if not miss then miss = {}; e.miss = miss; p.open = p.open + 1 end
      miss[#miss + 1] = i
    end
  end
  -- day, now: what the scan was stored under
  function p.start(day, now)
    M.VariantStop("newer")
    p.day, p.ts, p.t0 = day or M.GetScanDay(), now or time(), GetTime()
    if M.ImportMarkSeen then M.ImportMarkSeen() end
    p.touched, p.asked = {}, {}
    p.ready, p.readyAt, p.queue, p.queueAt = {}, 1, {}, 1
    p.askIn, p.checkIn = 0, CHECK
    -- variants you follow first, in case the auction house closes early
    local first, rest = {}, {}
    local mine = {}
    local function own(t)
      for key in pairs(t or {}) do
        local id = type(key) == "string" and tonumber(key:match("^gr:(%d+):"))
        if id then mine[id] = true end
      end
    end
    own(M.db.watch); own(M.db.alerts and M.db.alerts[M.RealmKey()])
    for id, e in pairs(p.list) do
      if not e.miss then
        if next(e.v) then p.ready[#p.ready + 1] = id end
      elseif mine[id] then first[#first + 1] = id
      else rest[#rest + 1] = id end
    end
    for i = 1, #first do p.queue[i] = first[i] end
    for i = 1, #rest do p.queue[#p.queue + 1] = rest[i] end
    active = p
    driver = driver or CreateFrame("Frame")
    M.SafeRegister(driver, "ITEM_DATA_LOAD_RESULT")
    M.SafeRegister(driver, "GET_ITEM_INFO_RECEIVED")
    driver:SetScript("OnEvent", onEvent)
    driver:SetScript("OnUpdate", onUpdate)
    -- closed or logged out while the scan was being stored
    if M._loggingOut or not M.AHOpen then finish(p, "closed") end
  end
  return p
end

-- ends the running pass; what it has read is stored already
function M.VariantStop(why)
  if active then finish(active, why) end
end
