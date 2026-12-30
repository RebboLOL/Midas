-- Midas Market map - Logic
-- Author: Rebo
--
-- The rules of the map without a frame: which group an item belongs to, how
-- many of its units are offered near the market, how its price moved, and where
-- each tile lies. Everything here works on plain tables.
local _, S = ...
local L = {}
S.Logic = L

local floor, max, min, abs, huge = math.floor, math.max, math.min, math.abs, math.huge

L.MIN_DAYS = 4       -- days with a price before an item is on the map
L.MIN_QTY = 5        -- units listed: below that a tile would stand for one offer
L.NEAR = 1.15        -- offers up to this share of Fair count (Midas' "within 15%")
L.DAMP = 0.75        -- the tile's area grows slower than its worth
L.LATE = 3           -- a day without a price: up to this many days before it

-- ===== groups =================================================================
-- key, name, extra = only with "+ Gear, recipes"
L.GROUPS = {
  { "consumables", "Consumables" },
  { "enchanting", "Enchanting" },
  { "metal", "Metal & stone" },
  { "cloth", "Cloth" },
  { "leather", "Leather" },
  { "herbs", "Herbs" },
  { "engineering", "Engineering" },
  { "elemental", "Elemental" },
  { "gems", "Gems" },
  { "cooking", "Cooking" },
  { "other", "Other" },
  { "gear", "Gear", true },
  { "recipes", "Recipes", true },
  { "misc", "Bags, quest & misc", true },
}
L.GROUP = {}
for i, g in ipairs(L.GROUPS) do L.GROUP[g[1]] = { key = g[1], name = g[2], extra = g[3] or false, order = i } end

local TRADE_SUB = { [1] = "engineering", [2] = "engineering", [3] = "engineering", [4] = "gems", [5] = "cloth",
  [6] = "leather", [7] = "metal", [8] = "cooking", [9] = "herbs", [10] = "elemental", [12] = "enchanting" }
local CLASS = { [0] = "consumables", [2] = "gear", [3] = "gems", [4] = "gear", [6] = "consumables", [9] = "recipes",
  [1] = "misc", [11] = "misc", [12] = "misc", [13] = "misc", [15] = "misc" }

local fixed
local function fixedGroup(id)
  if not fixed then
    fixed = {}
    for g, s in pairs(S.GROUP_IDS or {}) do
      for n in s:gmatch("%d+") do fixed[tonumber(n)] = g end
    end
  end
  return fixed[id]
end

-- the group of an item by the client's item class; forever = the client of WoW
-- Forever, which files bombs and gadgets under the consumables
function L.Group(id, class, sub, forever)
  if not class then return nil end
  local g = fixedGroup(id)
  if g then return g end
  if class == 7 then return TRADE_SUB[sub or 0] or "other" end
  if class == 5 then return "other" end
  if class == 0 and forever and (sub == 0 or sub == 14) then return "engineering" end
  return CLASS[class]
end

-- ===== the area: what is offered near the market ==============================
-- Offers far above the market do not sell, so they must not make a tile larger.
-- Units count up to 15% above Fair - or above the cheapest offer where even
-- that one is higher, so an item in a price spike keeps its place.
-- levels = { { price, qty } ... } ascending, cut = the ladder holds more prices
-- than it kept, listed = all units, spread = fn -> { p25, p50, p75, p95 } | nil
local SHARE = { 0, 0.25, 0.5, 0.75, 0.95 }
function L.Near(levels, listed, fair, cut, spread)
  local first = levels[1]
  if not first then return 0 end
  local lim = L.NEAR * max(fair, first.price) + 0.001   -- 1.15 x 100 is a hair below 115
  local n = 0
  for _, l in ipairs(levels) do
    if l.price > lim then return min(n, listed) end
    n = n + l.qty
  end
  if not cut or n >= listed then return min(n, listed) end
  -- the kept prices end below the limit: the rest from the spread of all units
  local q = spread and spread()
  if q then
    local at = { first.price, q.p25, q.p50, q.p75, q.p95 }
    local share = 0
    for i = 1, 5 do
      if at[i] > lim then break end
      share = SHARE[i]
      local nx = at[i + 1]
      if nx and nx > lim then share = share + (SHARE[i + 1] - share) * (lim - at[i]) / (nx - at[i]) end
    end
    n = max(n, floor(share * listed + 0.5))
  end
  return min(n, listed)
end

-- ===== the color: how the price moved =========================================
-- the price `back` days before `last`, else of up to LATE days before that;
-- hist = { { day, low, last } ... }
function L.PriceBack(hist, last, back)
  local want, best = last - back, nil
  for _, p in ipairs(hist) do
    if p.day <= want and p.day >= want - L.LATE and (not best or p.day > best.day) then best = p end
  end
  return best and (best.last or best.low) or nil
end

L.MODES = { d1 = { full = 0.20, dead = 0.01 }, d7 = { full = 0.20, dead = 0.01 }, fair = { full = 0.40, dead = 0.05 } }

-- the change shown for an item, a fraction; nil = no price to compare with
function L.Change(it, mode)
  local base = (mode == "fair" and it.fair) or (mode == "d7" and it.week) or (mode ~= "fair" and mode ~= "d7" and it.day) or nil
  if not (base and base > 0 and it.cur) then return nil end
  return it.cur / base - 1
end

-- 0 = unchanged, then four steps to 1; and whether it is cheaper
function L.Step(v, mode)
  if not v then return nil end
  local m = L.MODES[mode] or L.MODES.d1
  local a = abs(v)
  if a < m.dead then return 0, v < 0 end
  local k = a / m.full
  return (k < 0.25 and 0.3) or (k < 0.5 and 0.5) or (k < 0.8 and 0.75) or 1, v < 0
end

function L.Pct(v)
  if not v then return "\226\128\147" end
  local p = abs(v) * 100
  local s = p < 9.95 and ("%.1f"):format(p) or tostring(floor(p + 0.5))
  if s == "0.0" then return "0%" end
  return (v < 0 and "\226\136\146" or "+") .. s .. "%"
end

-- ===== the layout: a treemap in two levels ====================================
-- squarified: rows of tiles along the shorter side, each row as long as its
-- tiles get closer to squares. items = { { v = weight } ... } by weight, put(item, x, y, w, h)
function L.Squares(items, x, y, w, h, put)
  local tot = 0
  for _, it in ipairs(items) do tot = tot + it.v end
  if tot <= 0 or w <= 0 or h <= 0 then return end
  local scale = w * h / tot
  local i, n = 1, #items
  while i <= n do
    local side = min(w, h)
    if side <= 0 then return end
    local sum, best, j = 0, huge, i
    local hi = items[i].v * scale          -- sorted: the row's largest is its first
    while j <= n do
      local a = items[j].v * scale
      local ns = sum + a
      local worst = max(side * side * hi / (ns * ns), ns * ns / (side * side * a))
      if worst > best then break end
      best, sum, j = worst, ns, j + 1
    end
    local t, o = sum / side, 0
    for k = i, j - 1 do
      local len = items[k].v * scale / t
      if w >= h then put(items[k], x, y + o, t, len) else put(items[k], x + o, y, len, t) end
      o = o + len
    end
    if w >= h then x, w = x + t, w - t else y, h = y + t, h - t end
    i = j
  end
end

local function worth(it)
  return max(it.fair * max(it.near, 0.2), 1) ^ L.DAMP
end

local function byWeight(a, b)
  if a.v ~= b.v then return a.v > b.v end
  if a.worth ~= b.worth then return a.worth > b.worth end     -- Equal: the large markets first
  return a.id < b.id
end

-- items -> the groups with their items, both largest first
-- o = { all = with gear and recipes, size = "near" | "equal", zoom = group key }
function L.Sort(items, o)
  local by, out = {}, {}
  for _, it in ipairs(items) do
    local g = L.GROUP[it.group]
    if g and (o.all or not g.extra) and (not o.zoom or o.zoom == it.group) then
      local t = by[it.group]
      if not t then
        t = { key = it.group, name = g.name, order = g.order, v = 0, items = {} }
        by[it.group] = t
        out[#out + 1] = t
      end
      local w = worth(it)
      local v = o.size == "equal" and 1 or w
      t.v = t.v + v
      t.items[#t.items + 1] = { it = it, id = it.id, v = v, worth = w }
    end
  end
  for _, g in ipairs(out) do table.sort(g.items, byWeight) end
  table.sort(out, function(a, b) if a.v ~= b.v then return a.v > b.v end return a.order < b.order end)
  return out
end

-- where everything lies in w x h pixels
-- o = Sort's, and { head = height of a group's name, room = pixels one tile needs,
--     most = tiles per group }
-- -> { heads = { { key, name, x, y, w } }, cells = { { it, x, y, w, h } }, total = items on this map }
function L.Layout(items, w, h, o)
  local heads, cells, total = {}, {}, 0
  local groups = L.Sort(items, o)
  local function px(v) return floor(v + 0.5) end
  L.Squares(groups, 0, 0, w, h, function(g, x, y, gw, gh)
    total = total + #g.items
    local head = (gh > o.head * 2.4 and gw > 44) and o.head or 0
    if head > 0 then heads[#heads + 1] = { key = g.key, name = g.name, x = px(x), y = px(y), w = floor(gw) - 6 } end
    local iw, ih = gw - 4, gh - head - 4
    if iw < 4 or ih < 4 then return end
    local cap = max(1, min(o.most, floor(iw * ih / o.room)))
    local list = g.items
    if #list > cap then
      list = {}
      for i = 1, cap do list[i] = g.items[i] end
    end
    L.Squares(list, x, y + head, iw, ih, function(c, cx, cy, cw, ch)
      local x1, y1, x2, y2 = px(cx), px(cy), px(cx + cw), px(cy + ch)
      cells[#cells + 1] = { it = c.it, x = x1, y = y1, w = max(1, x2 - x1 - 1), h = max(1, y2 - y1 - 1) }
    end)
  end)
  return { heads = heads, cells = cells, total = total }
end
