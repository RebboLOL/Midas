-- Midas Live Snipe - Logic
-- Author: Rebo
--
-- The decisions of the module, free of the game's API: what to buy, what to
-- post, and when to do neither. Snipe.lua reads the auction house, hands the
-- rows in and carries out the plan on the player's press.
--
-- Rows of a commodity list (cheapest first):
--   { price = unit price, qty = units in the row, own = units of the player }
-- Rows of an item list:
--   { amount = buyout of the row, qty = units shown, own = boolean, auctionID = id }
-- All prices are copper.
local ADDON, S = ...
local L = {}
S.Logic = L

local floor, max, min = math.floor, math.max, math.min

-- ===== money =================================================================
function L.Copper(g, s, c)
  g, s, c = tonumber(g) or 0, tonumber(s) or 0, tonumber(c) or 0
  if g < 0 or s < 0 or c < 0 then return 0 end
  return floor(g) * 10000 + floor(s) * 100 + floor(c)
end

function L.Split(copper)
  copper = max(0, floor(tonumber(copper) or 0))
  return floor(copper / 10000), floor(copper % 10000 / 100), copper % 100
end

function L.Money(copper)
  local g, s, c = L.Split(copper)
  local out = {}
  if g > 0 then out[#out + 1] = g .. "g" end
  if s > 0 then out[#out + 1] = s .. "s" end
  if c > 0 or #out == 0 then out[#out + 1] = c .. "c" end
  return table.concat(out, " ")
end

-- ===== limits ================================================================
-- A snipe needs a buy limit or a sell limit; with both, the sell limit lies
-- above the buy limit - otherwise the module would buy what it just posted.
function L.Check(buyMax, sellMin)
  buyMax, sellMin = tonumber(buyMax) or 0, tonumber(sellMin) or 0
  if buyMax <= 0 and sellMin <= 0 then return false, "Set a buy limit or a sell limit first." end
  if buyMax > 0 and sellMin > 0 and sellMin <= buyMax then
    return false, "The sell limit must be above the buy limit."
  end
  return true
end

-- ===== buying ================================================================
-- Every unit of other sellers at or below the limit, as far as the money goes.
-- The list comes cheapest first: the first row above the limit ends it.
function L.PlanCommodityBuy(rows, buyMax, funds)
  if not (buyMax and buyMax > 0) then return nil end
  local qty, total, top = 0, 0, nil
  for _, r in ipairs(rows) do
    local p = r.price
    if type(p) ~= "number" or p <= 0 or p > buyMax then break end
    local n = (r.qty or 0) - (r.own or 0)
    if n > 0 then
      if funds then n = min(n, floor((funds - total) / p)) end
      if n <= 0 then break end
      qty, total, top = qty + n, total + n * p, p
    end
  end
  if qty <= 0 then return nil end
  return { kind = "buy", commodity = true, qty = qty, total = total, top = top }
end

-- One auction per press. The row's buyout is what the press pays; whether it
-- brings one unit or a stack is not known for every client, so the row counts
-- as ONE unit: a row is bought only when its whole buyout is within the limit.
-- That never pays more than the limit per unit.
function L.PlanItemBuy(rows, buyMax, funds)
  if not (buyMax and buyMax > 0) then return nil end
  local best
  for _, r in ipairs(rows) do
    local a = r.amount
    if not r.own and r.auctionID and type(a) == "number" and a > 0 and a <= buyMax
        and (not funds or a <= funds) and (not best or a < best.amount) then
      best = r
    end
  end
  if not best then return nil end
  return { kind = "buy", commodity = false, qty = 1, rowQty = best.qty or 1,
           total = best.amount, top = best.amount, auctionID = best.auctionID }
end

-- the price the answer to a commodity purchase may cost at most
function L.QuoteOk(plan, total)
  return type(plan) == "table" and type(total) == "number" and total > 0 and total <= plan.total
end

-- ===== selling ===============================================================
-- the cheapest offer of another seller (nil = none listed)
function L.LowestForeign(rows, commodity)
  local low
  for _, r in ipairs(rows) do
    if commodity then
      if type(r.price) == "number" and r.price > 0 and (r.qty or 0) - (r.own or 0) > 0 then
        if not low or r.price < low then low = r.price end
      end
    elseif not r.own and type(r.amount) == "number" and r.amount > 0 then
      if not low or r.amount < low then low = r.amount end
    end
  end
  return low
end

-- Post only while nobody else is below the sell limit: one copper under the
-- cheapest other offer, never under the limit. An empty market takes the
-- higher of the limit and the item's Fair price.
function L.PlanSell(low, sellMin, have, fair)
  if not (sellMin and sellMin > 0 and have and have > 0) then return nil end
  local price
  if low then
    if low < sellMin then return nil end
    price = max(sellMin, low - 1)
  else
    price = max(sellMin, floor(tonumber(fair) or 0))
  end
  return { kind = "sell", qty = have, price = price }
end

-- ===== finding bait ==========================================================
-- A bait is a small offer far below the market: one unit at 1s while the
-- market stands at 5s, posted so that others undercut it unseen. In a price
-- ladder it shows as a few cheap units, then a jump to the wall of regular
-- offers. Markets whose prices are merely spread wide have no such jump.
--
-- levels: { price, qty, own? } per unit price (own = units of the player).
-- From the cheapest level up, the first step where a price is at or below
-- ratio x the next one ends the cheap part. It counts as bait when
--   * the cheap part is small: at most 5 units or `share` of all units,
--   * the next price (the wall) is the real market: at least half the
--     market's level, the price half of all units are at or below.
-- -> { low, top, qty, cost, ref, wall, listed, score } or nil
--    low/top = cheapest / dearest cheap price, qty/cost = the cheap units and
--    what they cost, wall = the first regular price, ref = the market's level,
--    listed = units of other sellers
local function ascending(levels)
  local last = 0
  for _, l in ipairs(levels) do
    if type(l.price) ~= "number" then return false end
    if l.price < last then return false end
    last = l.price
  end
  return true
end

local function foreignUnits(l)
  if type(l.price) ~= "number" or l.price <= 0 then return 0 end
  return max(0, (l.qty or 0) - (l.own or 0))
end

-- -> the market's level, the units of other sellers, the ladder sorted
function L.LadderRef(levels)
  if not ascending(levels) then
    local copy = {}
    for _, l in ipairs(levels) do
      if type(l.price) == "number" then copy[#copy + 1] = l end
    end
    table.sort(copy, function(a, b) return a.price < b.price end)
    levels = copy
  end
  local total = 0
  for _, l in ipairs(levels) do total = total + foreignUnits(l) end
  if total <= 0 then return nil, 0, levels end
  local cum = 0
  for _, l in ipairs(levels) do
    cum = cum + foreignUnits(l)
    if cum >= total / 2 then return l.price, total, levels end
  end
  return nil, total, levels
end

local function baitScore(wall, low, listed)
  return (wall - low) * min(listed, 500)
end

function L.Bait(levels, ratio, minListed, minRef, share)
  local ref, total, sorted = L.LadderRef(levels)
  if not ref or total < (minListed or 0) or ref < (minRef or 0) then return nil end
  ratio = ratio or 0.4
  local limit = max(5, total * (share or 0.2))
  local qty, cost, low, prev = 0, 0, nil, nil
  for _, l in ipairs(sorted) do
    local n = foreignUnits(l)
    if n > 0 then
      -- the step from the level before to this one
      if prev and prev <= ratio * l.price and l.price >= ref * 0.5 then
        return { low = low, top = prev, qty = qty, cost = cost, ref = ref, wall = l.price,
                 listed = total, score = baitScore(l.price, low, total) }
      end
      qty, cost = qty + n, cost + n * l.price
      if qty > limit then return nil end
      low, prev = low or l.price, l.price
    end
  end
  return nil
end

-- The price a newer scan's cheapest offer is measured against: the wall behind
-- a bait the ladder already shows, else the ladder's cheapest regular price.
function L.LadderBase(levels, ratio, minListed, minRef, share)
  local old = L.Bait(levels, ratio, minListed, minRef, share)
  if old then return old.wall end
  local ref, _, sorted = L.LadderRef(levels)
  if not ref then return nil end
  for _, l in ipairs(sorted) do
    if foreignUnits(l) > 0 then
      return (l.price >= ref * 0.5) and l.price or nil
    end
  end
  return nil
end

-- The same question for a scan that knows only the cheapest price and the
-- units listed: a hint to look closer, not a finding (qty stays unknown).
-- base = L.LadderBase of the item's last full ladder.
function L.BaitFromLow(low, listed, base, ratio, minListed, minRef)
  if type(low) ~= "number" or low <= 0 or type(base) ~= "number" then return nil end
  listed = tonumber(listed) or 0
  if listed < (minListed or 0) or base < (minRef or 0) then return nil end
  if low > floor(base * (ratio or 0.4)) then return nil end
  return { low = low, top = low, ref = base, wall = base, listed = listed,
           score = baitScore(base, low, listed) }
end

-- ===== the decision ==========================================================
-- c = { commodity, rows, buyMax, sellMin, funds, have, canSell, fair }
-- -> { kind = "buy" | "sell" | "wait", ... }; buying comes first.
function L.Decide(c)
  local rows = c.rows or {}
  local buy
  if c.commodity then
    buy = L.PlanCommodityBuy(rows, c.buyMax, c.funds)
  else
    buy = L.PlanItemBuy(rows, c.buyMax, c.funds)
  end
  if buy then return buy end
  local low = L.LowestForeign(rows, c.commodity)
  if c.canSell then
    local sell = L.PlanSell(low, c.sellMin, c.have, c.fair)
    if sell then sell.low = low; return sell end
  end
  local wait = { kind = "wait", low = low }
  -- an offer within the buy limit that the money (or the budget) does not cover
  if (c.buyMax or 0) > 0 and low and low <= c.buyMax then wait.short = true end
  return wait
end

-- ===== a free place on the screen ============================================
-- Rectangles are { l, r, t, b } with y growing upwards, as the game measures.
function L.Overlaps(a, b)
  return a.l < b.r and b.l < a.r and a.b < b.t and b.b < a.t
end

-- -> index, candidate: the first candidate that lies inside `screen` (when
-- given) and on none of `blocks`; nil when there is none
function L.PickSlot(cands, blocks, screen)
  for i, c in ipairs(cands) do
    local free = not screen
      or (c.l >= screen.l and c.r <= screen.r and c.b >= screen.b and c.t <= screen.t)
    if free then
      for _, b in ipairs(blocks) do
        if L.Overlaps(c, b) then free = false; break end
      end
    end
    if free then return i, c end
  end
  return nil
end

-- ===== the record ============================================================
-- What the player's presses came to, for the module's tab.
-- store.log: the newest entries { t, id, k, q, c } - time, item, "b" bought or
--   "p" posted, units, copper paid or asked - at most `cap` of them
-- store.sum: per item the sums of all time { bq, bt, pq, pt, last }
function L.Record(store, e, cap)
  local log, sum = store.log, store.sum
  log[#log + 1] = e
  while #log > (cap or 400) do table.remove(log, 1) end
  local s = sum[e.id]
  if type(s) ~= "table" then
    s = { bq = 0, bt = 0, pq = 0, pt = 0 }
    sum[e.id] = s
  end
  if e.k == "b" then
    s.bq, s.bt = (s.bq or 0) + e.q, (s.bt or 0) + e.c
  else
    s.pq, s.pt = (s.pq or 0) + e.q, (s.pt or 0) + e.c
  end
  s.last = e.t
end

local function addUp(t, k, q, c)
  if k == "b" then
    t.bq, t.bt = t.bq + q, t.bt + c
  else
    t.pq, t.pt = t.pq + q, t.pt + c
  end
end

-- the entries since a point in time -> { bq, bt, pq, pt }
function L.Totals(log, since)
  local t = { bq = 0, bt = 0, pq = 0, pt = 0 }
  for _, e in ipairs(log or {}) do
    if type(e) == "table" and (e.t or 0) >= (since or 0) then
      addUp(t, e.k, e.q or 0, e.c or 0)
    end
  end
  return t
end

function L.AllTime(sum)
  local t = { bq = 0, bt = 0, pq = 0, pt = 0 }
  for _, s in pairs(sum or {}) do
    if type(s) == "table" then
      addUp(t, "b", s.bq or 0, s.bt or 0)
      addUp(t, "p", s.pq or 0, s.pt or 0)
    end
  end
  return t
end

-- Per item, the newest first: average prices, and what a unit earns once the
-- auction house has taken its cut (only where units were bought and posted;
-- a post is an asking price, not a sale).
L.CUT = 0.05
function L.ItemRows(sum)
  local out = {}
  for id, s in pairs(sum or {}) do
    if type(s) == "table" then
      local r = { id = id, bq = s.bq or 0, bt = s.bt or 0, pq = s.pq or 0, pt = s.pt or 0, last = s.last or 0 }
      if r.bq > 0 then r.avgBuy = floor(r.bt / r.bq + 0.5) end
      if r.pq > 0 then r.avgAsk = floor(r.pt / r.pq + 0.5) end
      if r.avgBuy and r.avgAsk then r.margin = floor(r.avgAsk * (1 - L.CUT)) - r.avgBuy end
      out[#out + 1] = r
    end
  end
  table.sort(out, function(a, b)
    if a.last ~= b.last then return a.last > b.last end
    return tostring(a.id) < tostring(b.id)
  end)
  return out
end
