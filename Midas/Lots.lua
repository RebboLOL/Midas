-- Midas – Lots: what the units you sell have cost you. Every purchase, every craft and
-- every find enters the stock as a lot with its own cost; crafting, using up and
-- selling take units out again, the oldest lot first. A crafted lot carries the lots its
-- materials came from, so a sale can name the purchases behind it.
--
-- One pool per realm + faction and item for all your characters: mail to an alt, the
-- bank and a listed auction move units, they do not change what you own. Units of one
-- item cannot be told apart, so "oldest first" is the rule that says which one was sold.
--
--   MidasDB.lots[realm] = { since = ts, p = { [itemID] = { lot, ... } }, gap = { [itemID] = { q, t } } }
--   lot = { k = kind, d = scan day, q = units, c = copper paid, e = copper estimated,
--           s = recipe spell, m = { part, ... },         (c, e and m cover all q units)
--           x = full name of a weapon or armor (its suffix: such units CAN be told apart) }
--   part = a lot taken out, plus i = its item (inside m)
--   kinds: b = auction house, v = vendor, t = trade window, c = cash on delivery, m = made, x = disenchanted or
--          prospected, f = found (looted, gathered, quest ...), u = owned before Midas watched,
--          a = lots of several kinds melted together
-- c is gold that really left the purse. e is what a found or unknown material would have
-- cost at the auction house that day.
--
-- Sources: TRADE_RECORDED and VENDOR_SALE (Trades.lua), LEDGER_FLOW (Ledger.lua: loot,
-- use, disenchanting) and the player's own profession casts. They reach us in any order
-- and the ledger may correct itself for 10 s, so everything waits until it has been quiet.
local ADDON, M = ...

local floor, min, max, abs = math.floor, math.min, math.max, math.abs

local QUIET_FLOW  = 11            -- s without a cast or an item flow (Ledger.lua REBOOK = 10)
local QUIET_TRADE = 1.5           -- s when only the mailbox or a vendor had news
local JUST        = 5             -- s a cast explains a change in the bags
local GAP_KEEP    = 35 * 86400    -- s a missing unit may still sit in an unread mail
local MAX_LOTS    = 60            -- per item; the two oldest melt together beyond
local MAX_PARTS   = 6             -- purchases named per sale or material
local MAX_DEPTH   = 3             -- materials of materials of materials

local function secret(v) return issecretvalue ~= nil and issecretvalue(v) == true end
local function round(v) return floor(v + 0.5) end
local function q2(v) return floor(v * 100 + 0.5) / 100 end

-- ===== Storage ==============================================================
local function store(realm, make)
  local db = M.db
  if not db then return nil end
  if type(db.lots) ~= "table" then
    if not make then return nil end
    db.lots = {}
  end
  local s = db.lots[realm]
  if not s and make then s = { since = time(), p = {} }; db.lots[realm] = s end
  if s and type(s.p) ~= "table" then s.p = {} end
  return s
end

-- grey loot and quest items would only fill the file. The recipe list decodes on
-- first use (tens of ms): never in the middle of a fight, see calm()
local decoded = false
local function calm() return decoded or not (InCombatLockdown and InCombatLockdown()) end
local function tracked(id)
  if M.GetSeries and M.GetSeries(tostring(id)) then return true end
  local R = M.Recipes and M.Recipes()
  decoded = true
  return R ~= nil and (R.byItem[id] ~= nil or R.usedIn[id] ~= nil) or false
end

local function poolQty(s, id)
  local n = 0
  for _, l in ipairs(s.p[id] or {}) do n = n + l.q end
  return n
end

-- ===== Lots =================================================================
local function sameUnit(a, b)
  return abs((a.c or 0) / max(a.q, 0.01) - (b.c or 0) / max(b.q, 0.01)) < 0.5
     and abs((a.e or 0) / max(a.q, 0.01) - (b.e or 0) / max(b.q, 0.01)) < 0.5
end

local compact

-- b's units join a (same item)
local function join(a, b)
  a.q = q2(a.q + b.q)
  a.c = (a.c or 0) + (b.c or 0)
  local e = (a.e or 0) + (b.e or 0)
  a.e = (e > 0) and e or nil
  local da, db = a.d or b.d, b.d or a.d
  local ea, eb = a.d2 or da, b.d2 or db
  if da and db then
    a.d = min(da, db)
    local last = max(ea, eb)
    a.d2 = (last ~= a.d) and last or nil
  end
  if a.k ~= b.k then a.k, a.s = "a", nil end
  if a.s ~= b.s then a.s = nil end
  if a.x ~= b.x then a.x = nil end
  if b.m then
    a.m = a.m or {}
    for _, p in ipairs(b.m) do a.m[#a.m + 1] = p end
    compact(a.m)
  end
end

-- the same thing from the same day at the same price is one line; beyond
-- MAX_PARTS an item's oldest ones melt together
compact = function(list)
  local i = 1
  while list[i] do
    local a, j = list[i], i + 1
    while list[j] do
      local b = list[j]
      if a.i == b.i and a.k == b.k and a.s == b.s and a.d == b.d and a.d2 == b.d2 and a.x == b.x
         and (a.k == "f" or sameUnit(a, b)) then
        join(a, b)
        table.remove(list, j)
      else
        j = j + 1
      end
    end
    i = i + 1
  end
  local n = {}
  for _, a in ipairs(list) do n[a.i or 0] = (n[a.i or 0] or 0) + 1 end
  for it, cnt in pairs(n) do
    while cnt > MAX_PARTS do
      -- two neighbours of one kind first, any two otherwise
      local a, b
      for x = 1, #list do
        if (list[x].i or 0) == it then
          for y = x + 1, #list do
            if (list[y].i or 0) == it and list[y].k == list[x].k then a, b = x, y; break end
          end
          if a then break end
        end
      end
      if not a then
        for x = 1, #list do
          if (list[x].i or 0) == it then if not a then a = x elseif not b then b = x end end
        end
      end
      join(list[a], list[b])
      table.remove(list, b)
      cnt = cnt - 1
    end
  end
  return list
end

-- x of the lot's units: their share of its cost and materials leaves with them.
-- Copper stays whole; what is left keeps the rest, so nothing gets lost.
local function split(l, x)
  if x >= l.q then
    local all = {}
    for k, v in pairs(l) do all[k] = v end
    l.q, l.c, l.e, l.m = 0, nil, nil, nil
    return all
  end
  local f = x / l.q
  local o = { i = l.i, k = l.k, d = l.d, d2 = l.d2, s = l.s, x = l.x, q = x }
  for _, fld in ipairs({ "c", "e" }) do
    local v = l[fld]
    if v then
      local part = round(v * f)
      o[fld] = part
      l[fld] = v - part
    end
  end
  if l.m then
    local mine, rest = {}, {}
    for _, p in ipairs(l.m) do
      local take = q2(p.q * f)
      if take > 0 then mine[#mine + 1] = split(p, take) end
      if p.q > 0 then rest[#rest + 1] = p end
    end
    o.m = mine[1] and mine or nil
    l.m = rest[1] and rest or nil
  end
  l.q = q2(l.q - x)
  return o
end

local function addLot(s, id, lot)
  if not lot.q or lot.q <= 0 then return end
  local list = s.p[id]
  if not list then list = {}; s.p[id] = list end
  local last = list[#list]
  if last and last.k == lot.k and last.d == lot.d and not last.d2 and last.s == lot.s and last.x == lot.x
     and (lot.k == "f" or sameUnit(last, lot)) then
    join(last, lot)
  else
    list[#list + 1] = lot
  end
  while #list > MAX_LOTS do
    -- the oldest two of one kind, whatever stands first where no neighbours match
    local at = 1
    for i = 1, #list - 1 do
      if list[i].k == list[i + 1].k and list[i].x == list[i + 1].x then at = i; break end
    end
    join(list[at], list[at + 1])
    table.remove(list, at + 1)
  end
end

-- ===== Costs nobody saw =====================================================
-- (one look at the known recipes serves a whole pass over the trade log)
local known, knownAt
local function canMake(id)
  local R = M.Recipes and M.Recipes()
  if not (R and R.byItem[id]) then return false end
  if not knownAt or GetTime() - knownAt > 5 then
    known, knownAt = M.CraftKnownItems and M.CraftKnownItems() or nil, GetTime()
  end
  return known == nil or known[id] == true
end

local function makeUnit(id, day)
  if not (M.CraftCostOn and canMake(id)) then return nil end
  local c, ok = M.CraftCostOn(id, day)
  return (ok and c and c > 0) and c or nil
end

-- one unit of a material nobody paid for as far as Midas knows: your usual
-- price, else the auction house, or making it where that is cheaper
local function estUnit(id, day)
  local b = M.RealizedBuy and M.RealizedBuy(tostring(id))
  if b and b > 0 then return b end
  local v = (M.VendorPrice and M.VendorPrice(id)) or nil
  local a = M.ItemValue and M.ItemValue(id) or 0
  if a <= 0 then a = nil end
  if v and v > 0 and (not a or v < a) then a = v end
  local mk = makeUnit(id, day)
  if mk and (not a or mk < a) then a = mk end
  return a or 0
end

-- n units out of the pool, oldest first. More than there is: units of unknown
-- origin. x = the name of a weapon or armor: another suffix is not it.
-- Returns the list of parts.
local function take(s, id, n, day, x)
  local out, list = {}, s.p[id]
  for pass = 1, x and 2 or 1 do
    local i = 1
    while n > 0.004 and list and list[i] do
      local l = list[i]
      if not x or (pass == 1 and l.x == x) or (pass == 2 and not l.x) then
        local p = split(l, min(n, l.q))
        n = q2(n - p.q)
        out[#out + 1] = p
        if l.q <= 0 then table.remove(list, i) else i = i + 1 end
      else
        i = i + 1
      end
    end
  end
  if list and not list[1] then s.p[id] = nil end
  if n > 0.004 then out[#out + 1] = { k = "u", q = n, d = day } end
  return out
end

-- ... as a material: a unit without a cost counts at what it was worth
local function takeMat(s, id, n, day)
  local out = compact(take(s, id, n, day))
  for _, p in ipairs(out) do
    p.i = id
    if (p.k == "u" or p.k == "f") and (p.c or 0) + (p.e or 0) <= 0 then
      p.e = round(estUnit(id, day) * p.q)
    end
  end
  return out
end

-- newest units back out: a correction of the ledger
local function untake(s, id, n)
  local list = s.p[id]
  while n > 0 and list and list[#list] do
    local l = list[#list]
    local x = min(n, l.q)
    split(l, x)
    n = n - x
    if l.q <= 0 then list[#list] = nil end
  end
  if list and not list[1] then s.p[id] = nil end
end

local function sums(parts)
  local c, e = 0, 0
  for _, p in ipairs(parts) do c, e = c + (p.c or 0), e + (p.e or 0) end
  return c, e
end

local function trim(parts, depth)
  for _, p in ipairs(parts) do
    if p.m then
      if depth >= MAX_DEPTH then p.m = nil else trim(p.m, depth + 1) end
    end
  end
  return parts
end

-- ===== Waiting news =========================================================
local P = { flow = {}, casts = {}, trades = {}, vendor = {}, codGold = 0 }
local made = {}                  -- [itemID] = { t = GetTime(), out = units made at most, use = units used up }
local shop = {}                  -- [itemID] = lots sold to a vendor this session, for a buyback
local lastFlow, lastTrade, armed = 0, 0, false
local settle

local function waiting()
  if next(P.flow) or P.casts[1] then return QUIET_FLOW, lastFlow end
  if P.trades[1] or P.vendor[1] then return QUIET_TRADE, lastTrade end
  return nil
end

local function arm()
  if armed then return end
  local quiet, since = waiting()
  if not quiet then return end
  armed = true
  C_Timer.After(max(0.1, since + quiet - GetTime()), function()
    armed = false
    local q, at = waiting()
    if not q then return end
    if GetTime() - at < q - 0.05 then arm()
    elseif calm() then settle()
    else armed = true; C_Timer.After(5, function() armed = false; arm() end) end
  end)
end

-- what a sale or purchase is booked under
local function tradeID(e)
  local id = e.id
  if not id and e.name then
    local idx = M.db.trade and M.db.trade.nameIndex
    id = (idx and idx[e.name:lower()]) or (M.NameToID and M.NameToID(e.name))
  end
  return tonumber(id)
end

local KIND = { vendor = "v", trade = "t" }

-- weapons and armor go by their full name: "of the Bear" is not "of the Owl"
local function suffixed(id, name)
  if type(name) ~= "string" then return nil end
  local fn = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  local cls = fn and select(6, fn(id))
  return (cls == 2 or cls == 4) and name:lower() or nil
end

-- e.inlot marks a purchase the stock knows (after a time with an older Midas
-- bookLate finds the others)
local function bookBuy(e)
  local s, id = store(e.realm, true), tradeID(e)
  if not (s and id) then return end
  local n = (e.count and e.count > 0) and e.count or 1
  addLot(s, id, { k = KIND[e.src] or "b", d = e.day, q = n, c = e.gross or 0, x = suffixed(id, e.name) })
  e.inlot = 1
end

-- e.lot = { q = units whose cost is known, c = paid, e = estimated, p = parts }.
-- A unit you found has no cost of its own: q leaves it out, p still names it.
local function bookSale(e, late)
  local s, id = store(e.realm, true), tradeID(e)
  if not (s and id) then return false end
  local n = (e.count and e.count > 0) and e.count or 1
  local x = suffixed(id, e.name)
  if not late then
    local have = 0
    for _, l in ipairs(s.p[id] or {}) do if not x or not l.x or l.x == x then have = have + l.q end end
    if have < n then return false end
  end
  local parts = compact(take(s, id, n, e.day, x))
  local known = 0
  for _, p in ipairs(parts) do
    p.x = nil                       -- the sale carries the name already
    if p.k == "f" then
      p.e = nil
    elseif (p.k == "u") and (p.c or 0) + (p.e or 0) <= 0 then
      -- owned before Midas watched: your average price (not across suffixes),
      -- else what making it cost
      local paid = not x and M.RealizedBuy and M.RealizedBuy(tostring(id), e.realm)
      local u = (paid and paid > 0) and paid or makeUnit(id, e.day)
      p.e = u and round(u * p.q) or nil
      if u then known = known + p.q end
    else
      known = known + p.q
    end
  end
  local c, est = sums(parts)
  e.lot = { q = q2(known), c = c, e = (est > 0) and est or nil, p = trim(parts, 1) }
  -- units missing from the bags since the last login may have been these
  local g = s.gap and s.gap[id]
  if g then
    g.q = g.q - n
    if g.q <= 0 then s.gap[id] = nil end
  end
  return true
end

-- ===== Crafts ===============================================================
local function bookCasts(s, day)
  -- a cast that changed nothing in the bags made nothing
  local casts = {}
  local function moved(id) local f = P.flow[id]; return f and (f.ic or f.xk) end
  for _, c in ipairs(P.casts) do
    local hit = moved(c.rec.item)
    for _, mt in ipairs(c.rec.mats) do hit = hit or moved(mt.id) end
    if hit then casts[#casts + 1] = c end
  end
  P.casts = casts
  if not casts[1] then return end
  local used, want = {}, {}       -- by the recipes: materials, expected products
  for _, c in ipairs(P.casts) do
    for _, mt in ipairs(c.rec.mats) do used[mt.id] = (used[mt.id] or 0) + mt.n * c.n end
    want[c.rec.item] = (want[c.rec.item] or 0) + c.rec.yield * c.n
  end
  -- how many came out: the change in the bags plus what the next recipe used up
  -- again
  local got = {}
  local net = {}
  for id in pairs(want) do net[id] = 0 end
  for id in pairs(used) do net[id] = 0 end
  for id in pairs(net) do
    local f = P.flow[id]
    if f and (f.ic or f.xk) then
      net[id] = (f.ic or 0) + (f.xk or 0)
    end
  end
  for id, avg in pairs(want) do
    local n = net[id] + (used[id] or 0)
    got[id] = (n > 0) and n or round(max(avg, 1))
  end
  for id, n in pairs(net) do
    local f = P.flow[id]
    if f then
      f.ic, f.xk = nil, nil
      -- more left than the recipes take: an enchant used the rest
      local rest = n + (used[id] or 0) - (got[id] or 0)
      if rest < 0 and not want[id] then f.xk = rest end
      if next(f) == nil then P.flow[id] = nil end
    end
  end
  local left, open = {}, {}
  for id in pairs(want) do left[id], open[id] = got[id], want[id] end
  for _, c in ipairs(P.casts) do
    local rec = c.rec
    local share = rec.yield * c.n
    local n = left[rec.item]
    if open[rec.item] > share + 0.001 then n = min(n, round(n * share / open[rec.item])) end
    open[rec.item] = open[rec.item] - share
    left[rec.item] = left[rec.item] - n
    local mats = {}
    for _, mt in ipairs(rec.mats) do
      for _, p in ipairs(takeMat(s, mt.id, mt.n * c.n, day)) do mats[#mats + 1] = p end
    end
    if n > 0 then
      local paid, est = sums(mats)
      addLot(s, rec.item, { k = "m", s = rec.spell, d = day, q = n, c = paid,
                            e = (est > 0) and est or nil, m = trim(mats, 2) })
    end
  end
  P.casts = {}
end

-- items that turned into others (disenchanting, prospecting, a recipe Midas does
-- not know): their cost goes over to what came out, by its value
local function convert(s, day, outCat, inCat, kind)
  local mats, res, sum, units = {}, {}, 0, 0
  for id, f in pairs(P.flow) do
    if f[inCat] and f[inCat] > 0 then
      local v = max(1, (M.ItemValue and M.ItemValue(id)) or 0) * f[inCat]
      res[#res + 1] = { id = id, n = f[inCat], v = v }
      sum, units = sum + v, units + f[inCat]
    end
  end
  if not res[1] then return end
  for id, f in pairs(P.flow) do
    if f[outCat] and f[outCat] < 0 then
      for _, p in ipairs(takeMat(s, id, -f[outCat], day)) do mats[#mats + 1] = p end
      f[outCat] = nil
    end
  end
  if not mats[1] then return end
  table.sort(res, function(a, b) return a.id < b.id end)
  for i, r in ipairs(res) do
    P.flow[r.id][inCat] = nil
    local parts = {}
    for _, p in ipairs(mats) do
      if p.q > 0 then
        local x = (i == #res) and p.q or q2(p.q * r.v / sum)
        if x > 0 then parts[#parts + 1] = split(p, x) end
      end
    end
    sum = sum - r.v
    local paid, est = sums(parts)
    addLot(s, r.id, { k = kind, d = day, q = r.n, c = paid, e = (est > 0) and est or nil, m = trim(compact(parts), 2) })
  end
end

-- the other flows of the ledger. Bought, sold, listed, returned and moved between
-- your characters is either booked above or no change of the pool.
local FOUND = { il = true, ig = true, iq = true, io = true, ir = true, ix = true, ie = true, ic = true }
local GONE  = { xk = true, xd = true, xc = true, xa = true, xr = true, xo = true, xq = true, xx = true,
                xg = true, xu = true }

local function bookFound(s, day)
  for id, f in pairs(P.flow) do
    for cat, d in pairs(f) do
      if FOUND[cat] and d > 0 and tracked(id) then
        addLot(s, id, { k = "f", d = day, q = d, e = round(((M.ItemValue and M.ItemValue(id)) or 0) * d) })
      end
    end
  end
end

local function bookGone(s, day)
  for id, f in pairs(P.flow) do
    for cat, d in pairs(f) do
      if GONE[cat] and d < 0 then
        if s.p[id] then take(s, id, min(-d, poolQty(s, id)), day) end
      elseif GONE[cat] and d > 0 and tracked(id) then
        addLot(s, id, { k = "u", d = day, q = d })
      elseif FOUND[cat] and d < 0 then
        untake(s, id, -d)
      end
    end
  end
end

-- cash on delivery: the gold of the mails goes over to what was in them, by value
local function bookCod(s, day)
  local list, sum = {}, 0
  for id, f in pairs(P.flow) do
    if f.cod and f.cod > 0 then
      local v = max(1, (M.ItemValue and M.ItemValue(id)) or 0) * f.cod
      list[#list + 1] = { id = id, q = f.cod, v = v }
      sum = sum + v
    end
    f.cod = nil
  end
  table.sort(list, function(a, b) return a.id < b.id end)
  local left = P.codGold
  for i, r in ipairs(list) do
    local c = (i == #list) and left or min(left, round(P.codGold * r.v / sum))
    left = left - c
    addLot(s, r.id, { k = "c", d = day, q = r.q, c = c })
  end
  P.codGold = 0
end

settle = function()
  if not M.db then return end
  local realm, day = M.RealmKey(), M.GetScanDay()
  local s = store(realm, true)
  if not s then return end
  local sold = false
  local wait = {}
  -- what a mail says was sold left the bags before the purchases beside it came in
  for _, e in ipairs(P.trades) do
    if e.kind == "sold" then
      sold = true
      if not bookSale(e) then wait[#wait + 1] = e end
    end
  end
  for _, e in ipairs(P.trades) do if e.kind == "bought" then bookBuy(e) end end
  P.trades = {}
  bookCod(s, day)
  -- the loot first: its materials may be in the crafts of the same minute. What
  -- crafting and disenchanting made waits for its cost
  local made2 = {}
  for id, f in pairs(P.flow) do
    if f.ic or f.ie then made2[id] = { ic = f.ic, ie = f.ie }; f.ic, f.ie = nil, nil end
  end
  bookFound(s, day)
  for id, f in pairs(P.flow) do
    for cat, d in pairs(f) do if FOUND[cat] and d > 0 then f[cat] = nil end end
    if next(f) == nil and not made2[id] then P.flow[id] = nil end
  end
  for id, v in pairs(made2) do P.flow[id].ic, P.flow[id].ie = v.ic, v.ie end
  if P.casts[1] then bookCasts(s, day) end
  convert(s, day, "xd", "ie", "x")
  convert(s, day, "xk", "ic", "m")
  bookFound(s, day)
  for _, e in ipairs(wait) do bookSale(e, true) end
  for _, v in ipairs(P.vendor) do
    if v.n > 0 then
      shop[v.id] = shop[v.id] or {}
      if s.p[v.id] then
        for _, p in ipairs(take(s, v.id, min(v.n, poolQty(s, v.id)), day)) do table.insert(shop[v.id], p) end
      end
    else
      -- bought back: the very lots return with the cost they had, to the front
      local n, all, mem = -v.n, -v.n, shop[v.id] or {}
      while n > 0 and mem[#mem] do
        local l = mem[#mem]
        local p = split(l, min(n, l.q))
        if l.q <= 0 then mem[#mem] = nil end
        n = q2(n - p.q)
        s.p[v.id] = s.p[v.id] or {}
        table.insert(s.p[v.id], 1, p)
      end
      if s.p[v.id] then compact(s.p[v.id]) end
      if n > 0 then addLot(s, v.id, { k = "v", d = day, q = n, c = round(v.g * n / all) }) end
    end
  end
  P.vendor = {}
  bookGone(s, day)
  P.flow = {}
  if sold then
    M._tradeCosts = nil
    M.Fire("DATA_CHANGED", "trades")
  end
end
M.SettleLots = function() settle() end

-- ===== Listening ============================================================
M.On("TRADE_RECORDED", function(e)
  if type(e) ~= "table" or (e.kind ~= "sold" and e.kind ~= "bought") then return end
  P.trades[#P.trades + 1] = e
  lastTrade = GetTime()
  arm()
end)

-- count and gold of a sale to a vendor, both below 0 for a buyback (Trades.lua)
M.On("VENDOR_SALE", function(id, count, gold)
  id = tonumber(id)
  if not id or not count or count == 0 then return end
  P.vendor[#P.vendor + 1] = { id = id, n = count, g = abs(gold or 0) }
  lastTrade = GetTime()
  arm()
end)

M.On("LEDGER_FLOW", function(kind, cat, d, id, _, from)
  local post = from == "mail" or from == "ctx:mail" or from == "cod"
  if kind == "g" and cat == "bp" and from == "cod" then
    P.codGold = P.codGold - d
    return
  end
  -- cash on delivery; the trade window's purchases and sales are in the trade log
  if kind == "i" and post then
    if cat == "sp" then cat = "xg" elseif cat == "bp" then cat = "cod" end
  end
  if kind ~= "i" or not id or not d or not (FOUND[cat] or GONE[cat] or cat == "cod") then return end
  local f = P.flow[id]
  if not f then f = {}; P.flow[id] = f end
  f[cat] = (f[cat] or 0) + d
  if f[cat] == 0 then f[cat] = nil end
  if next(f) == nil then P.flow[id] = nil end
  lastFlow = GetTime()
  arm()
end)

-- the bags are watched for the stock too when the Ledger tab records nothing
if M.SetWants then M.SetWants("ledger", function() return true end) end

-- A finished profession cast names its recipe. The ledger asks how much of a change
-- in the bags (d) the casts just now explain: an open auction house or mailbox
-- would claim it otherwise. No more than the recipes use, the rest may be a listing.
function M.JustCrafted(id, d)
  local r = made[id]
  if not r or GetTime() - r.t > JUST then return 0 end
  if d > 0 then
    local x = min(d, r.out)
    r.out = r.out - x
    return x
  end
  local x = min(-d, r.use)
  r.use = r.use - x
  return -x
end

local function onCast(_, _, unit, _, spell)
  if unit ~= "player" or secret(spell) or type(spell) ~= "number" or not M.db then return end
  -- the recipe list decodes on first use: not in the middle of a fight
  if not calm() then return end
  decoded = true
  local R = M.Recipes and M.Recipes()
  local rec = R and R.bySpell[spell]
  local ench = not rec and R and R.enchBySpell[spell]
  if not rec and not ench then return end
  local t = GetTime()
  local function note(id, fld, n)
    local r = made[id]
    if not r or t - r.t > JUST then r = { out = 0, use = 0 }; made[id] = r end
    r.t, r[fld] = t, r[fld] + n
  end
  for _, mt in ipairs((rec or ench).mats) do note(mt.id, "use", mt.n) end
  if not rec then return end       -- an enchant uses materials up, the ledger books that
  note(rec.item, "out", max(rec.hi or 1, rec.yield or 1))
  local last = P.casts[#P.casts]
  if last and last.rec == rec then last.n = last.n + 1
  else P.casts[#P.casts + 1] = { rec = rec, n = 1 } end
  lastFlow = t
  arm()
end

-- ===== Session ==============================================================
-- What each character of the realm holds: { [charKey] = { [itemID] = q } }. Those
-- excluded from Net Worth still trade, so they count; on Hardcore the fallen do not.
local function fallen(c) return c.dead and M.HCMode and M.HCMode() or false end
local function holdings()
  local out, total = {}, {}
  for ck, c in pairs(M.db.chars or {}) do
    if type(c) == "table" and (not M.CharInScope or M.CharInScope(c)) then
      local h = {}
      for _, place in ipairs({ "bags", "bank", "mail", "auctions" }) do
        for id, v in pairs(type(c[place]) == "table" and c[place] or {}) do
          local q = type(v) == "table" and v.qty or v
          if type(id) == "number" and type(q) == "number" and q > 0 then h[id] = (h[id] or 0) + q end
        end
      end
      out[ck] = h
      if not fallen(c) then for id, q in pairs(h) do total[id] = (total[id] or 0) + q end end
    end
  end
  return total, out
end

-- First run on a realm: what you hold now is older than anything bought from here
-- on. Its newest units take the prices of the newest purchases in the trade log.
local function seed(realm)
  local s = store(realm, true)
  if s.seeded or not M.db.chars then return end
  s.seeded = 1
  s.fallen = {}
  for ck, c in pairs(M.db.chars) do if type(c) == "table" and fallen(c) then s.fallen[ck] = {} end end
  local ids = holdings()
  local buys = {}
  for _, e in ipairs((M.db.trade and M.db.trade.log) or {}) do
    if e.kind == "bought" and e.realm == realm and e.id and ids[e.id] and (e.gross or 0) > 0 then
      local b = buys[e.id]
      if not b then b = {}; buys[e.id] = b end
      b[#b + 1] = e
    end
  end
  for id in pairs(ids) do
    local q = tracked(id) and ids[id] or 0
    local lots, b = {}, buys[id]
    for i = b and #b or 0, 1, -1 do
      if q <= 0 then break end
      local e = b[i]
      local n = (e.count and e.count > 0) and e.count or 1
      local x = min(n, q)
      table.insert(lots, 1, { k = KIND[e.src] or "b", d = e.day, q = x, c = round(e.gross * x / n), x = suffixed(id, e.name) })
      q = q - x
    end
    if q > 0 then table.insert(lots, 1, { k = "u", q = q }) end
    for _, l in ipairs(lots) do addLot(s, id, l) end
  end
end

-- A character fell (Hardcore): what they held is gone with its cost. Brought back,
-- it returns.
local function buryLots(realm)
  local s = store(realm)
  if not s then return end
  s.fallen = s.fallen or {}
  local _, by = holdings()
  for ck, h in pairs(by) do
    local gone, f = fallen(M.db.chars[ck]), s.fallen[ck]
    if gone and not f then
      f = {}
      for id, q in pairs(h) do
        if s.p[id] then f[id] = compact(take(s, id, min(q, poolQty(s, id)), nil)) end
      end
      s.fallen[ck] = f
    elseif f and not gone then
      for id, parts in pairs(f) do
        s.p[id] = s.p[id] or {}
        for i = #parts, 1, -1 do table.insert(s.p[id], 1, parts[i]) end
      end
      s.fallen[ck] = nil
    end
  end
end

-- Units that left while Midas was not watching (addon off, another computer) would
-- lend their cost to later sales. A unit missing for longer than any mail can
-- wait is gone: the oldest ones go.
local function closeGaps(realm)
  local s = store(realm)
  if not s then return end
  s.gap = s.gap or {}
  local now, have = time(), holdings()
  for id in pairs(s.gap) do if not s.p[id] then s.gap[id] = nil end end
  local ids = {}
  for id in pairs(s.p) do ids[#ids + 1] = id end
  for _, id in ipairs(ids) do
    local miss = poolQty(s, id) - (have[id] or 0)
    local g = s.gap[id]
    if miss <= 0 then
      s.gap[id] = nil
    elseif not g then
      s.gap[id] = { q = miss, t = now }
    else
      g.q = min(g.q, miss)
      if now - g.t > GAP_KEEP then
        take(s, id, g.q, nil)
        s.gap[id] = nil
      end
    end
  end
end

-- what the log knows and the stock does not: an item that had no id yet when its
-- mail was read, or a time with an older version of Midas
local function bookLate(realm)
  local s = store(realm)
  if not s then return end
  local got = false
  for _, e in ipairs((M.db.trade and M.db.trade.log) or {}) do
    if e.realm == realm and (e.ts or 0) >= s.since then
      if e.kind == "bought" and not e.inlot then bookBuy(e)
      elseif e.kind == "sold" and not e.lot then got = bookSale(e, true) or got end
    end
  end
  if got then M._tradeCosts = nil end
end

M.On("LOGIN", function()
  local realm = M.RealmKey()
  if not realm then return end
  seed(realm)
  buryLots(realm)
  bookLate(realm)
  closeGaps(realm)
end)

do
  local ev = CreateFrame("Frame")
  if ev.RegisterUnitEvent then
    if not pcall(ev.RegisterUnitEvent, ev, "UNIT_SPELLCAST_SUCCEEDED", "player") then
      M.SafeRegister(ev, "UNIT_SPELLCAST_SUCCEEDED")
    end
  else
    M.SafeRegister(ev, "UNIT_SPELLCAST_SUCCEEDED")
  end
  M.SafeRegister(ev, "PLAYER_LOGOUT")   -- after Ledger.lua, which books what it still holds
  ev:SetScript("OnEvent", function(self, event, ...)
    if event == "PLAYER_LOGOUT" then
      if waiting() then settle() end
    else
      onCast(self, event, ...)
    end
  end)
end

-- the realm key changed its name (Core.lua M.MergeRealm)
function M.MergeLots(old, new)
  local db = M.db and M.db.lots
  if type(db) ~= "table" or not db[old] or old == new then return end
  local o, n = db[old], db[new]
  if not n then
    db[new] = o
  else
    n.since = max(n.since or 0, o.since or 0)   -- before it the log is in the lots already
    n.gap = nil
    n.fallen = n.fallen or {}
    for ck, f in pairs(o.fallen or {}) do n.fallen[ck] = n.fallen[ck] or f end
    for id, list in pairs(o.p or {}) do
      local all = {}
      for _, l in ipairs(list) do all[#all + 1] = l end
      for _, l in ipairs(n.p[id] or {}) do all[#all + 1] = l end
      table.sort(all, function(a, b) return (a.d or 0) < (b.d or 0) end)
      n.p[id] = nil
      for _, l in ipairs(all) do addLot(n, id, l) end
    end
  end
  db[old] = nil
  M._tradeCosts = nil
end

-- ===== What the window asks =================================================
-- The cost of one sale: { q = units with a known cost, c = paid, e = estimated,
-- p = parts } or nil. A sale from before the lots: what making the item cost on
-- that day, when you never bought it (guess = true).
function M.SaleCost(e)
  if type(e) ~= "table" or e.kind ~= "sold" then return nil end
  if type(e.lot) == "table" then return e.lot end
  local id = M.db and tradeID(e)
  if not id or not e.day then return nil end
  if M.RealizedBuy and M.RealizedBuy(tostring(id), e.realm) then return nil end
  local u = makeUnit(id, e.day)
  if not u then return nil end
  local n = (e.count and e.count > 0) and e.count or 1
  return { q = n, c = 0, e = round(u * n), guess = true }
end

-- Units owned before Midas watched stand at the average of what you paid for the
-- item: real purchases, no guess.
function M.LotAverage(p, id)
  id = p.i or id
  if p.k ~= "u" or not id or (p.e or 0) <= 0 then return false end
  local b = M.RealizedBuy and M.RealizedBuy(tostring(id))
  return b ~= nil and b > 0
end

-- is a part of this cost a guess ("~")? market value of what you found, or what
-- making it would have cost
local function guessed(parts, id)
  for _, p in ipairs(parts) do
    if (p.e or 0) > 0 then
      if p.m then
        if guessed(p.m, p.i or id) then return true end
      elseif not M.LotAverage(p, id) then
        return true
      end
    end
  end
  return false
end
function M.LotGuessed(e, lot)
  if (lot.e or 0) <= 0 then return false end
  if lot.guess or not lot.p then return true end
  return guessed(lot.p, tradeID(e))
end

-- gold after the cut for the units whose cost is known
function M.SaleNet(e, lot)
  local n = (e.count and e.count > 0) and e.count or 1
  return round((e.net or 0) * min(1, (lot.q or 0) / n))
end

-- per By-Item key (M.TradeStats) over the same window:
-- { u = units with a cost, net = their gold, c, e, madeU, madeC = units you made
-- and what they cost, rest = units of sales without lots, restNet = their gold,
-- free = units you found, about = a part of the cost is a guess }
function M.TradeCosts(realm)
  realm = realm or M.RealmKey()
  local day = M.GetScanDay()
  local tag = day .. ":" .. tostring(M._pastGen or 0)
  local hit = M._tradeCosts
  local log = M.db and M.db.trade and M.db.trade.log
  if hit and hit.realm == realm and hit.tag == tag and hit.log == log and hit.n == #(log or {}) then return hit.by end
  local by = {}
  local cutoff = day - (M.C.SELL_WINDOW or 60)
  for _, e in ipairs(log or {}) do
    if e.kind == "sold" and e.realm == realm and (e.day or 0) >= cutoff and (e.id or e.name) then
      local key = M.TradeKey(e)
      local r = by[key]
      if not r then
        r = { u = 0, net = 0, c = 0, e = 0, madeU = 0, madeC = 0, rest = 0, restNet = 0, free = 0 }
        by[key] = r
      end
      local n = (e.count and e.count > 0) and e.count or 1
      local lot = M.SaleCost(e)
      if lot then
        r.u, r.free = r.u + lot.q, r.free + max(0, n - lot.q)
        r.c, r.e = r.c + (lot.c or 0), r.e + (lot.e or 0)
        r.net = r.net + M.SaleNet(e, lot)
        r.about = r.about or M.LotGuessed(e, lot)
        if lot.guess then
          r.madeU, r.madeC = r.madeU + n, r.madeC + lot.e
        else
          for _, p in ipairs(lot.p or {}) do
            if p.k == "m" or p.k == "x" then
              r.madeU, r.madeC = r.madeU + p.q, r.madeC + (p.c or 0) + (p.e or 0)
            end
          end
        end
      else
        r.rest, r.restNet = r.rest + n, r.restNet + (e.net or 0)
      end
    end
  end
  M._tradeCosts = { realm = realm, tag = tag, log = log, n = #(log or {}), by = by }
  return by
end
