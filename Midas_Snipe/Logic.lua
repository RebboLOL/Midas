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

-- ===== items by name =========================================================
-- an item id from what the player gives: 1529, "1529", an item link, "item:1529"
function L.ItemID(v)
  local id = tonumber(v)
  if not id and type(v) == "string" then id = tonumber(v:match("item:(%d+)")) end
  return (id and id > 0 and id % 1 == 0) and id or nil
end

-- The items whose name holds the text, the best match first: the very name,
-- then names that start with it, then a word that does, then any place; the
-- shorter name first (Silk Cloth before Abyssal Cloth Handwraps).
--   index: { { id, name, low = name in lower case } }, most: rows wanted
-- -> the matches (at most `most`), how many there are in all
function L.FindItems(index, text, most)
  text = tostring(text or ""):match("^%s*(.-)%s*$"):lower()
  if #text < 2 then return {}, 0 end
  local hits = {}
  for _, e in ipairs(index) do
    local at = e.low:find(text, 1, true)
    if at then
      local rank = 4
      if e.low == text then rank = 1
      elseif at == 1 then rank = 2
      elseif e.low:find(" " .. text, 1, true) then rank = 3 end
      hits[#hits + 1] = { id = e.id, name = e.name, low = e.low, rank = rank }
    end
  end
  table.sort(hits, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    if #a.low ~= #b.low then return #a.low < #b.low end
    if a.low ~= b.low then return a.low < b.low end
    return a.id < b.id
  end)
  local n = #hits
  for i = n, (most or 8) + 1, -1 do hits[i] = nil end
  return hits, n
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

-- The guard of a typed buy limit. A snipe buys what stands below the market; a
-- limit at or above the market's level - 4g typed for 4s - would buy the
-- market itself, as far as the gold goes. Such a limit buys nothing.
--   levels: the item's list as a price ladder (L.Levels), fair: its Fair price
--   minUnits: a market with fewer units of others names no level of its own
-- A limit up to Fair always stands: a market that dipped below Fair may be
-- bought. Above Fair (or with no Fair known) it has to stay below the market's
-- level, the price half of the listed units of other sellers are at or below.
-- A market of a few units has no such level: there the limit has to stay
-- below the dearest offer listed, so it never takes everything there is.
-- -> the normal price the limit runs into, or nil (the limit stands)
function L.BuyGuard(levels, buyMax, fair, minUnits)
  buyMax = tonumber(buyMax) or 0
  if buyMax <= 0 then return nil end
  fair = (type(fair) == "number" and fair > 0) and fair or nil
  if fair and buyMax <= fair then return nil end
  local level, total, sorted = L.LadderRef(levels or {})
  if not level then return nil end
  local cap = level
  if total < (tonumber(minUnits) or 10) then
    for _, l in ipairs(sorted) do
      if type(l.price) == "number" and l.price > cap and (l.qty or 0) - (l.own or 0) > 0 then cap = l.price end
    end
  end
  if buyMax < cap then return nil end
  return max(cap, fair or 0)
end

-- ===== buying ================================================================
-- Every unit of other sellers at or below the limit, as far as the money goes.
-- The list comes cheapest first: the first row above the limit ends it.
-- most: the units the snipe may still buy (nil = no such limit)
-- least: fewer units than this within the limit are left alone (nil = none
--        are too few) -> nil and the units that stand there
function L.PlanCommodityBuy(rows, buyMax, funds, most, least)
  if not (buyMax and buyMax > 0) then return nil end
  if least and least > 1 then
    -- what stands there counts, not what the money or Buy qty would take of it
    local there = 0
    for _, r in ipairs(rows) do
      local p = r.price
      if type(p) ~= "number" or p <= 0 or p > buyMax then break end
      there = there + max(0, (r.qty or 0) - (r.own or 0))
    end
    if there < least then return nil, there > 0 and there or nil end
  end
  local qty, total, top = 0, 0, nil
  for _, r in ipairs(rows) do
    local p = r.price
    if type(p) ~= "number" or p <= 0 or p > buyMax then break end
    local n = (r.qty or 0) - (r.own or 0)
    if n > 0 then
      if funds then n = min(n, floor((funds - total) / p)) end
      if most then n = min(n, most - qty) end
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

-- the price the answer to a commodity purchase may cost at most: what the list
-- showed. cap (an option): the buy limit per unit - then a dearer answer counts
-- as well, as long as the units cost no more than that on average.
-- A refused price still tells something: the auction house fills a question with
-- the cheapest units first, so what it asks for qty units shows how many of them
-- are within the limit. price: what one of those costs, about; the rest comes
-- from the offers above the limit as last seen. A price guessed too low only
-- makes the number smaller. nil: none, or no telling.
function L.CheapLeft(rows, limit, qty, total, price)
  if not (rows and limit and limit > 0 and qty and qty > 1 and type(total) == "number" and price and price > 0) then return nil end
  local c = min(price, limit)
  local cost, dear = qty * c, 0
  if total <= cost then return nil end
  for _, r in ipairs(rows) do
    local p, n = r.price, (r.qty or 0) - (r.own or 0)
    if type(p) == "number" and p > limit and n > 0 then
      local need = math.ceil((total - cost) / (p - c) - 0.000001)
      if need <= n then
        dear = dear + need
        return dear < qty and qty - dear or nil
      end
      dear, cost = dear + n, cost + n * (p - c)
      if dear >= qty then return nil end
    end
  end
  return nil
end

-- What is left of the offers seen last, when qty units now cost total: others
-- took the cheapest units first, so the list is cut from the front until the rest
-- costs that much. Back come the units still within the limit, what they cost by
-- the list, and the dearest of them. nil: none, or the list does not tell.
function L.RestOf(rows, limit, qty, total)
  if not (rows and limit and limit > 0 and qty and qty >= 1 and type(total) == "number") then return nil end
  local list, all, cheap = {}, 0, 0
  for _, r in ipairs(rows) do
    local p, n = r.price, (r.qty or 0) - (r.own or 0)
    if type(p) == "number" and p > 0 and n > 0 then
      list[#list + 1] = { price = p, qty = n }
      all = all + n
      if p <= limit then cheap = cheap + n end
    end
  end
  table.sort(list, function(a, b) return a.price < b.price end)
  local function cost(skip, want)
    local sum, top = 0, nil
    for _, l in ipairs(list) do
      local n = l.qty
      local cut = min(skip, n)
      skip, n = skip - cut, n - cut
      n = min(n, want)
      if n > 0 then sum, want, top = sum + n * l.price, want - n, l.price end
      if want <= 0 then break end
    end
    return sum, top
  end
  local lo, hi = 0, min(all - qty, cheap - 1)
  if hi < lo or cost(hi, qty) < total then return nil end
  while lo < hi do
    local mid = floor((lo + hi) / 2)
    if cost(mid, qty) >= total then hi = mid else lo = mid + 1 end
  end
  local left = min(qty, cheap - lo)
  local sum, top = cost(lo, left)
  return left, sum, top
end

-- How many units a price check asks for before anything cheap was seen: as many
-- as still average within the limit when a small batch (batch units at about
-- price) is there and the rest comes from the offers above the limit.
function L.CheckQty(rows, limit, price, batch, most)
  if not (rows and limit and limit > 0 and most and most >= 1) then return nil end
  local n = batch
  local spare = batch * (limit - min(price or limit, limit))
  local others = 0
  for _, r in ipairs(rows) do
    local p, q = r.price, (r.qty or 0) - (r.own or 0)
    if type(p) == "number" and p > limit and q > 0 then
      others = others + q
      local take = min(q, floor(spare / (p - limit)))
      n, spare = n + take, spare - take * (p - limit)
      if take < q then break end
    end
  end
  if others <= 0 then return nil end
  return min(n, most)
end

function L.QuoteOk(plan, total, cap)
  if type(plan) ~= "table" or type(total) ~= "number" or total <= 0 then return false end
  if total <= plan.total then return true end
  return type(cap) == "number" and cap > 0 and total <= cap * (plan.qty or 0)
end

-- What the price that came back leads to:
--   "late"  the answer to an earlier question: wait for the own one
--   "over"  dearer than allowed, nothing is bought
--   "short" gold or budget no longer cover it
--   "ask"   offered once more: the player confirms it with a second press
--   "buy"   the press that asked for it buys
-- The answer names no item, only the price of a unit and of all units. While
-- earlier questions stand unanswered (o.doubts = { { qty }, ... }) the number of
-- units those two make tells whose answer this is; what stays unclear is offered,
-- never bought. With "late" comes the place of the question it answers, else
-- whether the answer is surely the own one.
-- o: funds, cap, one (one press buys), dear (above Fair), doubts
function L.QuoteStep(plan, unit, total, o)
  local sure = true
  local d = o.doubts
  if d and d[1] and type(plan) == "table" and type(total) == "number" then
    local function fits(qty)
      return type(unit) == "number" and unit > 0 and type(qty) == "number"
        and math.abs(total / unit - qty) <= 0.5 + qty / unit
    end
    local mine, old = fits(plan.qty), nil
    for i, x in ipairs(d) do
      if fits(x.qty) then old = i; break end
    end
    if old and not mine then return "late", old end
    sure = mine and not old
  end
  if not L.QuoteOk(plan, total, o.cap) then return "over", sure end
  if type(o.funds) == "number" and total > o.funds then return "short", sure end
  return (o.one and sure and not o.dear) and "buy" or "ask", sure
end

-- ===== the pace of the questions =============================================
-- The game takes at most 100 searches a minute, whoever asks. times: when the
-- last ones went out, oldest first (pruned here). Up to `free` of them a minute
-- go out as they come; above that they are spread so the line never runs dry
-- before the oldest ones count no more; `cap` is never passed.
L.ASK_SPAN = 60
function L.MayAsk(times, t, cap, free)
  while times[1] and t - times[1] >= L.ASK_SPAN do table.remove(times, 1) end
  local n = #times
  if n < free then return true end
  if n >= cap then return false end
  local gap = 0
  for i = 1, n do
    local g = (times[i] + L.ASK_SPAN - t) / (i + cap - n - 1)
    if g > gap then gap = g end
  end
  return t - times[n] >= gap - 0.001
end

-- ===== how the presses went ==================================================
-- list: { t, r = "won" | "fast" | "silent" | "lapsed" | "failed" | "short" | "gone",
-- a = press after the button armed, w = the price came, b = the purchase was
-- answered, n = ping } - all in ms. "gone": the offers went before any press.
function L.TryStats(list, from)
  local out = { n = 0, won = 0, gone = 0, fast = 0, silent = 0, failed = 0, lapsed = 0, short = 0,
    checks = 0, found = 0, got = 0 }
  local ms = { a = {}, w = {}, b = {}, n = {} }
  for _, e in ipairs(list) do
    -- the price checks that came back empty stand with the next attempt
    if (e.t or 0) >= from then out.checks = out.checks + (tonumber(e.e) or 0) end
    if (e.t or 0) >= from and out[e.r] and e.p then
      -- a price check, or the press on what it found
      if e.p == 1 then out.checks = out.checks + 1 end
      if e.k or e.r == "won" or e.r == "failed" then out.found = out.found + (e.p == 1 and 1 or 0) end
      if e.r == "won" then out.got = out.got + 1 end
    elseif (e.t or 0) >= from and out[e.r] then
      out[e.r] = out[e.r] + 1
      if e.r ~= "gone" then
        out.n = out.n + 1
        for k, v in pairs(ms) do
          if type(e[k]) == "number" then v[#v + 1] = e[k] end
        end
      end
    end
  end
  for k, v in pairs(ms) do
    table.sort(v)
    out["ms_" .. k] = v[math.floor((#v + 1) / 2)]
  end
  return out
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
-- That holds for typed limits and for automatic ones alike: what stands
-- cheaper in front has to be bought up first.
-- lot: the units one post may hold at most (nil = everything in the bags).
-- match: ask the same price as the cheapest other offer instead of undercutting
-- it (stacked goods: the newest of the offers at one price is sold first).
function L.PlanSell(low, sellMin, have, fair, lot, match)
  if not (sellMin and sellMin > 0 and have and have > 0) then return nil end
  local price
  if low then
    if low < sellMin then return nil end
    price = max(sellMin, match and low or low - 1)
  else
    price = max(sellMin, floor(tonumber(fair) or 0))
  end
  lot = tonumber(lot)
  local qty = (lot and lot >= 1) and min(have, floor(lot)) or have
  return { kind = "sell", qty = qty, price = price }
end

-- the player's own units in the list (rows of an item list count one each)
function L.OwnListed(rows, commodity)
  local n = 0
  for _, r in ipairs(rows or {}) do
    if commodity then
      n = n + max(0, min(tonumber(r.own) or 0, r.qty or 0))
    elseif r.own then
      n = n + 1
    end
  end
  return n
end

-- The sell limit dragged in an offer book. prices: the unit prices of the
-- offers shown, cheapest first; n: how many of them lie above the place the
-- limit was dropped at. It lands one copper under the offer that follows
-- (below the last offer: one copper above it), and never at or below the buy
-- limit. -> the new sell limit, or nil where it cannot go
function L.DropSell(prices, n, buyMax)
  local count = #prices
  if count == 0 then return nil end
  n = max(0, min(count, floor(tonumber(n) or 0)))
  local at
  if n >= count then
    at = prices[count] + 1
  else
    local nxt = prices[n + 1]
    -- offers at one price stay together: the limit goes before the first
    while n > 0 and prices[n] >= nxt do n = n - 1 end
    at = nxt - 1
    if n > 0 and at <= prices[n] then at = nxt end
  end
  if at <= 0 or at <= (tonumber(buyMax) or 0) then return nil end
  return at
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

-- ===== the finder's filter ====================================================
-- What the player wants the finder to look at. Every condition left empty lets
-- everything through; the ones that are set must all hold.
--   text                 words of the name, all of them; -word keeps items with it out
--   ilvlMin, ilvlMax     item level
--   reqMin, reqMax       required level
--   priceMin, priceMax   the market level of one unit, in copper
--   listedMin            units of other sellers on the market
--   quality              the lowest quality (0 poor ... 4 epic)
--   hide                 { trade, use, other = true }: the kinds that stay out
--   spendMax, profitMin  of a find: what its cheap units cost, what they earn
L.FILTER_NUM = { "ilvlMin", "ilvlMax", "reqMin", "reqMax", "priceMin", "priceMax", "listedMin", "quality",
                 "spendMax", "profitMin" }
L.FILTER_PAIR = { { "ilvlMin", "ilvlMax" }, { "reqMin", "reqMax" }, { "priceMin", "priceMax" } }
L.KINDS = { "trade", "use", "other" }

-- the kind of an item by the game's item class: materials (trade goods, gems,
-- reagents), what is used up (consumables, item enhancements), the rest
function L.Kind(class)
  if type(class) ~= "number" then return nil end
  if class == 7 or class == 3 or class == 5 then return "trade" end
  if class == 0 or class == 8 then return "use" end
  return "other"
end

-- The saved filter, checked and ready to use: nil when no condition is set.
-- n = the conditions set, deep = it needs data the client loads on demand.
function L.FindFilter(raw)
  if type(raw) ~= "table" then return nil end
  local f = { n = 0, want = {}, avoid = {} }
  for _, k in ipairs(L.FILTER_NUM) do
    local v = tonumber(raw[k])
    if v and v == v and v > 0 and v < 1e12 then f[k] = floor(v) end
  end
  -- a range typed the wrong way round is meant the right way round
  for _, p in ipairs(L.FILTER_PAIR) do
    local a, b = f[p[1]], f[p[2]]
    if a and b and a > b then f[p[1]], f[p[2]] = b, a end
    if a or b then f.n = f.n + 1 end
  end
  for _, k in ipairs({ "listedMin", "quality", "spendMax", "profitMin" }) do
    if f[k] then f.n = f.n + 1 end
  end
  if type(raw.text) == "string" then
    for w in raw.text:lower():gmatch("%S+") do
      local no = w:match("^%-(.+)$")
      if no then f.avoid[#f.avoid + 1] = no
      elseif w ~= "-" then f.want[#f.want + 1] = w end
    end
    if #f.want + #f.avoid > 0 then f.n = f.n + 1 end
  end
  if type(raw.hide) == "table" then
    local hide, k = {}, 0
    for _, key in ipairs(L.KINDS) do
      if raw.hide[key] == true then hide[key] = true; k = k + 1 end
    end
    -- all three out would leave nothing to look for: that is no condition
    if k > 0 and k < #L.KINDS then f.hide = hide; f.n = f.n + 1 end
  end
  if f.n == 0 then return nil end
  f.deep = (f.ilvlMin or f.ilvlMax or f.reqMin or f.reqMax or f.quality or #f.want + #f.avoid > 0) and true or false
  return f
end

local function within(v, lo, hi)
  return not ((lo and v < lo) or (hi and v > hi))
end

-- Does the finder look at this item? it = { class, listed, ref }: known at
-- once; more() -> { name, ilvl, req, quality }, or nil while the client has not
-- loaded the item. -> true, false, or nil (not known yet)
function L.FilterItem(f, it, more)
  if not f then return true end
  if f.hide then
    local kind = L.Kind(it.class)
    if kind and f.hide[kind] then return false end
  end
  if f.listedMin and (it.listed or 0) < f.listedMin then return false end
  if (f.priceMin or f.priceMax) and not (type(it.ref) == "number" and within(it.ref, f.priceMin, f.priceMax)) then return false end
  if not f.deep then return true end
  local d = more and more()
  if type(d) ~= "table" then return nil end
  if not within(tonumber(d.ilvl) or 0, f.ilvlMin, f.ilvlMax) then return false end
  if not within(tonumber(d.req) or 0, f.reqMin, f.reqMax) then return false end
  if f.quality and (tonumber(d.quality) or 0) < f.quality then return false end
  local low = tostring(d.name or ""):lower()
  for _, w in ipairs(f.want) do if not low:find(w, 1, true) then return false end end
  for _, w in ipairs(f.avoid) do if low:find(w, 1, true) then return false end end
  return true
end

-- What the cheap units of a find earn when they sell at the next regular
-- price, after the auction house cut.
function L.FindProfit(b)
  if type(b) ~= "table" or not (b.qty and b.cost and b.wall) then return nil end
  return b.qty * L.Net(b.wall) - b.cost
end

-- the conditions on the find itself
function L.FilterFind(f, b)
  if not f then return true end
  if f.spendMax and (b.cost or 0) > f.spendMax then return false end
  if f.profitMin and (L.FindProfit(b) or 0) < f.profitMin then return false end
  return true
end

-- ===== automatic limits ======================================================
-- The limits of an item on Auto come from its market instead of from typing:
-- the buy limit lies a share below the normal price - or below the sell wall,
-- where that is lower - and the sell limit at the price the market sells at. Both follow the market as it moves,
-- but the normal price never stands above Fair: a spiked market is no reason to pay more.
--
-- the rows of a list as a price ladder: { price, qty, own } per unit price,
-- cheapest first. A row of an item list counts as one unit, as it does for
-- buying.
function L.Levels(rows, commodity)
  local out = {}
  for _, r in ipairs(rows or {}) do
    local p = commodity and r.price or r.amount
    if type(p) == "number" and p > 0 then
      if commodity then
        out[#out + 1] = { price = p, qty = r.qty or 0, own = r.own or 0 }
      else
        out[#out + 1] = { price = p, qty = 1, own = r.own and 1 or 0 }
      end
    end
  end
  table.sort(out, function(a, b) return a.price < b.price end)
  local merged = {}
  for _, l in ipairs(out) do
    local last = merged[#merged]
    if last and last.price == l.price then
      last.qty, last.own = last.qty + l.qty, last.own + l.own
    else
      merged[#merged + 1] = l
    end
  end
  return merged
end

-- a sell wall: the price at which the offers above the buy limit add up to this
-- share of the units listed. Added up, not per price: a deep market spreads its
-- units over many prices, and none of them would be a wall of its own
L.AUTO_WALL = 0.03
L.AUTO_WALL_MIN = 5     -- and to at least this many units

-- levels: L.Levels of the item's list.
-- o = { pct, base, sell, fair, ref, dt, trail, minUnits }
--   pct      how far below the normal price the buy limit lies (percent)
--   base     "market": the market's level, the price half of the listed units
--            are at or below (a few cheap units do not move it); "fair": Fair
--   sell     "wall": one copper under the price at which the offers above the
--            buy limit add up to L.AUTO_WALL of the units; "low": one copper under the cheapest regular offer;
--            "off": no sell limit
--   fair     the item's Fair price, if known: the most the normal price can be
--   ref      the normal price the limits stood on so far (nil = first look)
--   match    the sell limit is the price itself, not one copper under it
--   dt/trail seconds since then, and the seconds the limits take to follow a
--            market that moved: a jump of the market is a chance first
--   minUnits a market with fewer units of others names no level of its own
--            (Fair serves, or the price kept so far)
-- -> { ref, from, buy, sell, past, wall, regular, level, listed, capped }
--    capped = the buy limit goes by the sell wall, not by the normal price
--    from = "market" | "fair" | nil (nothing to go by yet: no limits)
--    past = the sell limit is the wall (the post still waits until the
--           cheaper offers in front of it are gone)
function L.AutoLimits(levels, o)
  o = o or {}
  local pct = max(1, min(90, tonumber(o.pct) or 30))
  local level, total, sorted = L.LadderRef(levels or {})
  local fair = (type(o.fair) == "number" and o.fair > 0) and o.fair or nil
  local thin = not level or total < (o.minUnits or 0)
  local raw, from
  if o.base == "fair" and fair then raw, from = fair, "fair" end
  if not raw and not thin then raw, from = level, "market" end
  if not raw and fair then raw, from = fair, "fair" end
  local ref = (type(o.ref) == "number" and o.ref > 0) and o.ref or nil
  if raw then
    if not ref then
      ref = raw
    else
      local k = min(1, max(0, (tonumber(o.dt) or 0) / (o.trail or 60)))
      ref = ref + (raw - ref) * k
    end
  end
  -- Fair is the ceiling. The list alone cannot tell a spike: dear offers behind
  -- a big cheap block lift its level, and the buy limit would clear the block
  if ref and fair and ref >= fair then ref, from = fair, "fair" end
  local out = { ref = ref, from = from, level = level, listed = total }
  if not ref then return out end
  local buy = floor(ref * (100 - pct) / 100)
  if buy <= 0 then return out end
  -- the offers above the buy limit: the cheapest of them, and the first wall
  local need = max(L.AUTO_WALL_MIN, total * L.AUTO_WALL)
  local function above(limit)
    local regular, stacked = nil, 0
    for _, l in ipairs(sorted) do
      local n = foreignUnits(l)
      if n > 0 and l.price > limit then
        regular = regular or l.price
        stacked = stacked + n
        if stacked >= need then return regular, l.price end
      end
    end
    return regular, nil
  end
  local regular, wall = above(buy)
  -- the share comes off what the units sell for: with dear offers behind the
  -- wall the normal price lies far above it, and a limit below that price alone
  -- would leave hardly anything between buying and selling. A lower limit can
  -- bring a lower wall into view, so both are looked at until they agree (the
  -- limit only ever falls)
  while wall do
    local b = floor(wall * (100 - pct) / 100)
    if b >= buy then break end
    if b <= 0 then return out end
    buy, out.capped = b, true
    regular, wall = above(buy)
  end
  out.buy = buy
  out.regular, out.wall = regular, wall
  if o.sell == "off" then return out end
  local target = (o.sell ~= "low" and wall) or regular
  -- an empty market sells at the normal price
  local sell = target and (o.match and target or target - 1) or floor(ref)
  -- never at a loss: what is left of the price after the cut is above the buy limit
  local least = floor((buy + 1) / (1 - L.CUT)) + 1
  if sell < least then sell = least end
  out.sell = sell
  out.past = (o.sell ~= "low" and wall ~= nil) or nil
  return out
end

-- A market can spike far above Fair; Auto then keeps its buy limit below Fair. How far
-- a price stands above Fair, in percent, once it is `from` times Fair or more
-- (nil = it is not, or no Fair is known).
L.WARN_MARKET = 1.25    -- the market as a whole
L.WARN_BUY = 1.1        -- the price of a purchase
function L.AboveFair(price, fair, from)
  if type(price) ~= "number" or type(fair) ~= "number" or fair <= 0 then return nil end
  if price < fair * (from or 1) then return nil end
  return floor((price / fair - 1) * 100 + 0.5)
end

-- ===== the decision ==========================================================
-- c = { commodity, rows, buyMax, sellMin, funds, have, canSell, fair, lot, most, least, unsure, match }
--   most: the units the snipe may still buy (nil = no such limit); at 0 it buys
--        nothing more: wait.full
--   least: a commodity purchase needs at least this many units within the
--        limit; fewer are bait and left alone: wait.small = units there
--   lot: units per post (nil = everything). With a lot, the next one waits
--        until the player's own offer is sold: wait.listed = units still up.
-- -> { kind = "buy" | "sell" | "wait", ... }; buying comes first.
function L.Decide(c)
  local rows = c.rows or {}
  local most = tonumber(c.most)
  local full = most ~= nil and most < 1
  local buy, small
  if full then
    buy = nil
  elseif c.commodity then
    buy, small = L.PlanCommodityBuy(rows, c.buyMax, c.funds, most, tonumber(c.least))
  else
    buy = L.PlanItemBuy(rows, c.buyMax, c.funds)
  end
  if buy then return buy end
  local low = L.LowestForeign(rows, c.commodity)
  if c.canSell then
    local sell = L.PlanSell(low, c.sellMin, c.have, c.fair, c.lot, c.match)
    -- no other offer in the list: an answer without rows is mostly one the game
    -- has not filled yet, so nothing is posted by it until it is confirmed
    if sell and not low and c.unsure then return { kind = "wait", unsure = true } end
    local lot = tonumber(c.lot)
    local mine = (sell and lot and lot >= 1) and L.OwnListed(rows, c.commodity) or 0
    if sell and mine > 0 then
      return { kind = "wait", low = low, listed = mine }
    end
    if sell then sell.low = low; return sell end
  end
  local wait = { kind = "wait", low = low }
  -- an offer within the buy limit that the money (or the budget) does not cover
  if full then wait.full = true
  elseif small then wait.small = small
  elseif (c.buyMax or 0) > 0 and low and low <= c.buyMax then wait.short = true end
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
-- store.days: the same per day, days[day][id] = { bq, bt, pq, pt }: the log
--   forgets after `cap` entries, a week or three months need all of them
-- store.sales: what Midas' trade record says was sold, sales[day][id] = { q, n }
--   (units, gold after the cut); kept here because that record ends after 75 days

-- Midas' day index: days since 2020-01-01, local time
L.DAY0 = (type(time) == "function" and time({ year = 2020, month = 1, day = 1, hour = 0 })) or 1577836800
function L.DayOf(t) return floor((t - L.DAY0) / 86400) end
L.BORN = 2536                 -- 2026-12-11, the module's first day

local function dayCell(store, day, id)
  local d = store.days[day]
  if not d then d = {}; store.days[day] = d end
  local c = d[id]
  if not c then c = { bq = 0, bt = 0, pq = 0, pt = 0 }; d[id] = c end
  return c
end

-- The days of a record from before they were kept: out of the log, and what the
-- log has forgotten goes to the module's first day.
function L.Ledger(store)
  if type(store.days) == "table" then return store.days end
  store.days = {}
  local seen, first = {}, L.BORN + 1
  for _, e in ipairs(store.log or {}) do
    if type(e) == "table" and e.id and e.t then
      local day = L.DayOf(e.t)
      first = min(first, day)
      local s = seen[e.id]
      if not s then s = { bq = 0, bt = 0, pq = 0, pt = 0 }; seen[e.id] = s end
      local q, t = "pq", "pt"
      if e.k == "b" then q, t = "bq", "bt" end
      for _, c in ipairs({ s, dayCell(store, day, e.id) }) do
        c[q], c[t] = c[q] + (e.q or 0), c[t] + (e.c or 0)
      end
    end
  end
  for id, s in pairs(store.sum or {}) do
    if type(s) == "table" then
      local k = seen[id] or { bq = 0, bt = 0, pq = 0, pt = 0 }
      local bq, pq = (s.bq or 0) - k.bq, (s.pq or 0) - k.pq
      if bq > 0 or pq > 0 then
        local c = dayCell(store, first - 1, id)
        if bq > 0 then c.bq, c.bt = c.bq + bq, c.bt + max(0, (s.bt or 0) - k.bt) end
        if pq > 0 then c.pq, c.pt = c.pq + pq, c.pt + max(0, (s.pt or 0) - k.pt) end
      end
    end
  end
  return store.days
end

function L.Record(store, e, cap)
  L.Ledger(store)
  local cell = dayCell(store, L.DayOf(e.t), e.id)
  if e.k == "b" then
    cell.bq, cell.bt = cell.bq + e.q, cell.bt + e.c
  else
    cell.pq, cell.pt = cell.pq + e.q, cell.pt + e.c
  end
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

-- the days from `from` on -> { bq, bt, pq, pt }
function L.Since(store, from)
  local t = { bq = 0, bt = 0, pq = 0, pt = 0 }
  for day, items in pairs(L.Ledger(store)) do
    if day >= from then
      for _, c in pairs(items) do
        addUp(t, "b", c.bq or 0, c.bt or 0)
        addUp(t, "p", c.pq or 0, c.pt or 0)
      end
    end
  end
  return t
end

-- Midas' trade record from day `from` on replaces what was kept of these days
-- (it may have learnt an item's name or a buyback since); older days stay.
function L.TakeSales(store, entries, from)
  if type(store.sales) ~= "table" then store.sales = {} end
  local sales = store.sales
  for day in pairs(sales) do
    if day >= from then sales[day] = nil end
  end
  for _, e in ipairs(entries or {}) do
    local id = tonumber(e.item)
    if id and e.day >= from and (e.kind == "sold" or e.kind == "vendor") and (e.count or 0) > 0 then
      local d = sales[e.day]
      if not d then d = {}; sales[e.day] = d end
      local s = d[id]
      if not s then s = { q = 0, n = 0 }; d[id] = s end
      s.q, s.n = s.q + e.count, s.n + (e.net or 0)
    end
  end
end

-- What became of the units bought from day `from` on (nil = all of them).
-- A sale takes the oldest units bought until that day; only so many units of
-- it count as were bought here. Of the rest, as many as the player has count
-- as held (the newest ones), at the price now after the cut; what is neither
-- sold nor there (used, given away) stays out of the profit with its cost.
-- info(id) -> { own, sold, soldGold, price }: units held, units sold whose gold
--   is on its way and that gold before the cut, the price of a unit (nil = none
--   known: held units count at what they cost)
-- -> totals and per item { bq, bt, sq, sn, hq, hv, uq, uc, profit }
function L.Profit(store, from, info)
  local lots = {}
  for day, items in pairs(L.Ledger(store)) do
    for id, c in pairs(items) do
      if (c.bq or 0) > 0 then
        local l = lots[id]
        if not l then l = {}; lots[id] = l end
        l[#l + 1] = { day = day, q = c.bq, c = c.bt or 0, left = c.bq, sq = 0, sn = 0, hq = 0 }
      end
    end
  end
  local days = {}
  for day in pairs(store.sales or {}) do days[#days + 1] = day end
  table.sort(days)
  local function sell(l, q, each, day)
    for _, lot in ipairs(l) do
      if q <= 0 or (day and lot.day > day) then break end
      local n = min(q, lot.left)
      q, lot.left, lot.sq, lot.sn = q - n, lot.left - n, lot.sq + n, lot.sn + n * each
    end
  end
  local function empty() return { bq = 0, bt = 0, sq = 0, sn = 0, hq = 0, hv = 0, uq = 0, uc = 0 } end
  local function close(r)
    for _, k in ipairs({ "sn", "hv", "uc" }) do r[k] = floor(r[k] + 0.5) end
    r.profit = r.sn + r.hv - (r.bt - r.uc)
  end
  local all, per = empty(), {}
  for id, l in pairs(lots) do
    table.sort(l, function(a, b) return a.day < b.day end)
    for _, day in ipairs(days) do
      local s = store.sales[day][id]
      if s and (s.q or 0) > 0 then sell(l, s.q, (s.n or 0) / s.q, day) end
    end
    local i = info and info(id) or {}
    if (i.sold or 0) > 0 then sell(l, i.sold, (i.soldGold or 0) * (1 - L.CUT) / i.sold) end
    local own = i.own or 0
    local r = empty()
    for k = #l, 1, -1 do
      local lot = l[k]
      local n = min(own, lot.left)
      own = own - n
      if not from or lot.day >= from then
        local cost, gone = lot.c / lot.q, lot.left - n
        r.bq, r.bt = r.bq + lot.q, r.bt + lot.c
        r.sq, r.sn = r.sq + lot.sq, r.sn + lot.sn
        r.hq, r.hv = r.hq + n, r.hv + n * (i.price and i.price * (1 - L.CUT) or cost)
        r.uq, r.uc = r.uq + gone, r.uc + gone * cost
      end
    end
    if r.bq > 0 then
      close(r)
      per[id] = r
      for k in pairs(all) do all[k] = all[k] + r[k] end
    end
  end
  close(all)
  return all, per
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

-- What is left of a unit's price once the auction house has taken its cut.
function L.Net(price)
  return floor(price * (1 - L.CUT) + 1e-6)
end

-- The lowest price at which a unit that cost `cost` is sold without a loss.
function L.BreakEven(cost)
  if type(cost) ~= "number" or cost <= 0 then return nil end
  local p = floor(cost / (1 - L.CUT))
  while L.Net(p) < cost do p = p + 1 end
  return p
end

-- What a unit in the bags cost: the newest purchases of the record that make
-- up the units held, averaged and rounded up; nil where none is on record.
function L.PaidFor(log, id, have, since)
  local left, qty, sum = tonumber(have) or 0, 0, 0
  for i = #(log or {}), 1, -1 do
    if left <= 0 then break end
    local e = log[i]
    if type(e) == "table" and e.id == id and e.k == "b" and (e.q or 0) > 0 and (e.t or 0) >= (since or 0) then
      local n = min(left, e.q)
      left, qty, sum = left - n, qty + n, sum + n * (e.c or 0) / e.q
    end
  end
  if qty <= 0 or sum <= 0 then return nil end
  return math.ceil(sum / qty - 1e-6)
end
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
