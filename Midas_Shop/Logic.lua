-- Midas Shopping Lists - decisions without the game: lists, limits, rows,
-- the disenchant rule. Pure functions over plain tables; Shop.lua and Page.lua
-- feed them and draw what they return.
local _, S = ...
local L = {}
S.Logic = L

local floor, abs = math.floor, math.abs

L.MAX_LISTS = 20
L.MAX_ITEMS = 200
L.NAME_MAX = 24
L.AH_CUT = 0.05
L.DE_MAX = 100          -- rows of the disenchant list

-- ===== money =================================================================
function L.Money(c)
  c = floor(tonumber(c) or 0)
  local neg = c < 0
  c = abs(c)
  local g, s, k = floor(c / 10000), floor(c / 100) % 100, c % 100
  local out = {}
  if g > 0 then out[#out + 1] = g .. "g" end
  if s > 0 then out[#out + 1] = s .. "s" end
  if k > 0 or #out == 0 then out[#out + 1] = k .. "c" end
  return (neg and "-" or "") .. table.concat(out, " ")
end

-- "12g 50s", "12g50s3c", "75s", "12.5" (gold), "12" (gold); "" = nil (no limit
-- of its own); false = not readable
function L.ParseMoney(text)
  if text == nil then return nil end
  text = tostring(text):lower():gsub("%s+", "")
  if text == "" then return nil end
  local plain = tonumber(text)
  if plain then
    if plain < 0 then return false end
    return floor(plain * 10000 + 0.5)
  end
  local total, rest = 0, text
  local any = false
  for _, unit in ipairs({ { "g", 10000 }, { "s", 100 }, { "c", 1 } }) do
    local num, after = rest:match("^(%d+%.?%d*)" .. unit[1] .. "(.*)$")
    if num then
      total = total + tonumber(num) * unit[2]
      rest, any = after, true
    end
  end
  if not any or rest ~= "" then return false end
  return floor(total + 0.5)
end

-- seconds -> "now", "5m", "3h", "2d"
function L.Age(sec)
  sec = tonumber(sec)
  if not sec then return "-" end
  if sec < 60 then return "now" end
  if sec < 3600 then return floor(sec / 60) .. "m" end
  if sec < 86400 then return floor(sec / 3600) .. "h" end
  return floor(sec / 86400) .. "d"
end

-- ===== items =================================================================
-- an item id from what the player gives: 1529, "1529", an item link, "item:1529"
function L.ItemID(v)
  if type(v) == "number" then
    return (v > 0 and v % 1 == 0) and v or nil
  end
  if type(v) ~= "string" then return nil end
  local id = tonumber(v:match("^%s*(%d+)%s*$")) or tonumber(v:match("item:(%d+)"))
  if id and id > 0 then return id end
  return nil
end

-- ===== lists =================================================================
-- st = { lists = { { name, items = { { key, limit, qty } } } }, active = index }
function L.Fresh()
  return { lists = { { name = "Shopping list", items = {} } }, active = 1 }
end

local function cleanName(name)
  name = type(name) == "string" and name:gsub("|", ""):match("^%s*(.-)%s*$") or ""
  if #name > L.NAME_MAX then name = name:sub(1, L.NAME_MAX):gsub("[\128-\191]+$", ""):gsub("[\192-\255]$", "") end
  return name
end
L.CleanName = cleanName

-- make the saved table whole again (old or damaged data)
function L.Repair(st)
  if type(st) ~= "table" then st = {} end
  if type(st.lists) ~= "table" then st.lists = {} end
  local keep = {}
  for _, l in ipairs(st.lists) do
    if type(l) == "table" and #keep < L.MAX_LISTS then
      l.name = cleanName(l.name)
      if l.name == "" then l.name = "List " .. (#keep + 1) end
      local items, seen = {}, {}
      for _, e in ipairs(type(l.items) == "table" and l.items or {}) do
        local id = type(e) == "table" and L.ItemID(e.key)
        if id and not seen[id] and #items < L.MAX_ITEMS then
          seen[id] = true
          local lim = tonumber(e.limit)
          local qty = tonumber(e.qty)
          items[#items + 1] = { key = tostring(id), limit = (lim and lim > 0) and floor(lim) or nil,
                                qty = (qty and qty > 0) and floor(qty) or nil }
        end
      end
      l.items = items
      keep[#keep + 1] = l
    end
  end
  st.lists = keep
  if #keep == 0 then st.lists[1] = { name = "Shopping list", items = {} } end
  local a = tonumber(st.active)
  if not a or a ~= floor(a) or a < 1 or a > #st.lists then st.active = 1 end
  return st
end

function L.Active(st)
  return st.lists[st.active] or st.lists[1]
end

function L.NewList(st, name)
  if #st.lists >= L.MAX_LISTS then return nil, "full" end
  name = cleanName(name)
  if name == "" then
    local n = #st.lists + 1
    name = "List " .. n
    local taken = {}
    for _, l in ipairs(st.lists) do taken[l.name:lower()] = true end
    while taken[name:lower()] do n = n + 1; name = "List " .. n end
  end
  st.lists[#st.lists + 1] = { name = name, items = {} }
  st.active = #st.lists
  return st.lists[#st.lists]
end

function L.Rename(st, i, name)
  local l = st.lists[i]
  name = cleanName(name)
  if not l or name == "" then return false end
  l.name = name
  return true
end

-- the last list stays (emptied instead)
function L.DeleteList(st, i)
  if not st.lists[i] then return false end
  if #st.lists == 1 then
    st.lists[1].items = {}
    return true
  end
  table.remove(st.lists, i)
  if st.active > #st.lists then st.active = #st.lists
  elseif st.active > i then st.active = st.active - 1 end
  return true
end

function L.IndexOf(list, key)
  key = tostring(key)
  for i, e in ipairs(list.items) do
    if e.key == key then return i end
  end
  return nil
end

-- add an item: true | false, "have" (on the list already) | "full" | "item"
function L.AddItem(list, item, limit, qty)
  local id = L.ItemID(item)
  if not id then return false, "item" end
  local key = tostring(id)
  if L.IndexOf(list, key) then return false, "have" end
  if #list.items >= L.MAX_ITEMS then return false, "full" end
  list.items[#list.items + 1] = { key = key, limit = (tonumber(limit) or 0) > 0 and floor(limit) or nil,
                                  qty = (tonumber(qty) or 0) > 0 and floor(qty) or nil }
  return true
end

function L.RemoveItem(list, item)
  local id = L.ItemID(item)
  local i = id and L.IndexOf(list, id)
  if not i then return false end
  table.remove(list.items, i)
  return true
end

-- the entry of an item on a list
function L.Entry(list, item)
  local id = L.ItemID(item)
  local i = id and L.IndexOf(list, id)
  return i and list.items[i] or nil
end

-- the lists an item is on (indexes, in list order)
function L.ListsOf(st, item)
  local id = L.ItemID(item)
  local out = {}
  if not id then return out end
  for i, l in ipairs(st.lists) do
    if L.IndexOf(l, id) then out[#out + 1] = i end
  end
  return out
end

-- ===== names =================================================================
-- index = { [lower-case name] = item id }
-- -> id | nil, matches: the item of that very name, else the only one whose
--    name holds the text; several = nil and their names (at most five)
function L.FindName(index, text)
  text = type(text) == "string" and text:match("^%s*(.-)%s*$"):lower() or ""
  if text == "" then return nil, {} end
  if index[text] then return index[text], {} end
  local hits, n, id = {}, 0, nil
  if #text >= 3 then
    for name, v in pairs(index) do
      if name:find(text, 1, true) then n = n + 1; id = v; hits[#hits + 1] = name end
    end
  end
  if n == 1 then return id, {} end
  table.sort(hits)
  for i = #hits, 6, -1 do hits[i] = nil end
  return nil, hits, n
end

-- ===== import and export =====================================================
-- The formats of Auctionator, so lists move between the two:
--   today:   List name^"Dream Dust"^"Heart of Fire";;;;;;;;;1.5;;#;;20
--            one list per line; an entry may carry a search with fields split by
--            ";": the 10th is the most to pay in gold, the 14th the quantity
--   earlier: *** List name, then one item per line
-- Lines without either are items of the list `fallback` (nil = no name).
-- -> { { name, items = { { text, limit, qty } } } }
local function entryOf(s)
  s = s:match("^%s*(.-)%s*$")
  if s == "" then return nil end
  local e = { text = s }
  if s:find(";", 1, true) and not s:find("|H", 1, true) then
    local f = {}
    for part in (s .. ";"):gmatch("([^;]*);") do f[#f + 1] = part end
    e.text = f[1]:match("^%s*(.-)%s*$")
    local gold, qty = tonumber(f[10]), tonumber(f[14])
    if gold and gold > 0 then e.limit = floor(gold * 10000 + 0.5) end
    if qty and qty > 0 then e.qty = floor(qty) end
  end
  e.text = e.text:match('^"(.*)"$') or e.text
  if e.text == "" then return nil end      -- a search by category names no item
  return e
end

function L.ParseImport(text)
  local out, cur = {}, nil
  local function open(name)
    name = cleanName(name)
    cur = { name = name ~= "" and name or nil, items = {} }
    out[#out + 1] = cur
  end
  text = type(text) == "string" and text:gsub("\r\n?", "\n") or ""
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    line = line:match("^%s*(.-)%s*$")
    if line == "" then
      -- nothing
    elseif line:match("^%*") then
      open(line:gsub("^%*+", ""))
    elseif line:find("^", 1, true) then
      local name, rest = line:match("^([^%^]*)%^(.*)$")
      open(name)
      for part in (rest .. "^"):gmatch("([^%^]*)%^") do
        cur.items[#cur.items + 1] = entryOf(part)
      end
      cur = nil                            -- the list ends with its line
    else
      if not cur then open("") end
      cur.items[#cur.items + 1] = entryOf(line)
    end
  end
  return out
end

-- Put parsed lists into the saved ones. A list of that name takes the items in
-- (nothing on it is lost), a new name makes a new list, no name = the active
-- one. resolve(text) -> item id or nil.
-- -> { added, have, lists, missing = { texts }, full = items or lists that had no room }
function L.Import(st, parsed, resolve)
  local res = { added = 0, have = 0, lists = 0, missing = {}, full = 0 }
  local first
  for _, p in ipairs(parsed) do
    local at
    if not p.name then at = st.active end
    for i, l in ipairs(st.lists) do
      if p.name and l.name:lower() == p.name:lower() then at = at or i end
    end
    local ids, any = {}, false
    for _, e in ipairs(p.items) do
      local id = L.ItemID(e.text) or resolve(e.text)
      if id then ids[#ids + 1] = { id, e }; any = true
      else res.missing[#res.missing + 1] = e.text end
    end
    -- a list of which no item is known is not made
    if not at and any then
      local was = st.active
      if L.NewList(st, p.name) then at = #st.lists end
      st.active = was
    end
    if at then
      if any then first = first or at; res.lists = res.lists + 1 end
      for _, v in ipairs(ids) do
        local ok, why = L.AddItem(st.lists[at], v[1], v[2].limit, v[2].qty)
        if ok then res.added = res.added + 1
        elseif why == "have" then res.have = res.have + 1
        else res.full = res.full + 1 end
      end
    else
      res.full = res.full + #ids
    end
  end
  if first then st.active = first end
  return res
end

-- a list in Auctionator's format; nameOf(id) -> its name, nil = not known yet
-- (then the entry is left out and counted)
function L.Export(list, nameOf)
  local out, left = { (list.name:gsub("[%^\n]", " ")) }, 0
  for _, e in ipairs(list.items) do
    local name = nameOf(tonumber(e.key))
    if name then
      local s = '"' .. name .. '"'
      if e.limit or e.qty then
        s = s .. ";;;;;;;;;" .. (e.limit and tostring(e.limit / 10000) or "") .. ";;#;;" .. (e.qty or "")
      end
      out[#out + 1] = s
    else
      left = left + 1
    end
  end
  return table.concat(out, "^"), left
end

-- ===== rows of a list ========================================================
-- priceOf(key) -> { now, fair, at }  (copper, copper, unix time of `now`)
-- A row: key, limit (the entry's own or Fair), own (true = the entry's own),
-- qty, now, fair, at, dist (now / limit - 1), under (now <= limit).
function L.Rows(list, priceOf)
  local rows = {}
  for _, e in ipairs(list.items) do
    local p = priceOf(e.key) or {}
    local r = { key = e.key, qty = e.qty, now = p.now, fair = p.fair, at = p.at, own = e.limit ~= nil }
    r.limit = e.limit or p.fair
    if r.now and r.limit and r.limit > 0 then
      r.dist = r.now / r.limit - 1
      r.under = r.now <= r.limit
    end
    rows[#rows + 1] = r
  end
  table.sort(rows, function(a, b)
    local ua, ub = a.under and 1 or 0, b.under and 1 or 0
    if ua ~= ub then return ua > ub end
    local da, db = a.dist, b.dist
    if (da ~= nil) ~= (db ~= nil) then return da ~= nil end
    if da and db and da ~= db then return da < db end
    return tonumber(a.key) < tonumber(b.key)
  end)
  return rows
end

-- the head cards: entries, how many are under their limit, what that saves
-- (limit - now, times the wanted amount or one)
function L.Summary(rows)
  local under, save = 0, 0
  for _, r in ipairs(rows) do
    if r.under then
      under = under + 1
      save = save + (r.limit - r.now) * (r.qty or 1)
    end
  end
  return #rows, under, save
end

-- ===== disenchant deals ======================================================
-- cands: { { id, price, de = GetDisenchantValue(id) } }
-- o: { minProfit (copper), minMargin (fraction), quality = { [2]=true, ... }, maxBuy (copper, 0 = any) }
-- A deal: id, price, value (the materials after the AH cut), profit, margin,
-- quality, best (the most likely result), chance.
function L.Deals(cands, o)
  o = o or {}
  local out = {}
  local minP, minM = tonumber(o.minProfit) or 0, tonumber(o.minMargin) or 0
  local maxB = tonumber(o.maxBuy) or 0
  local q = o.quality or { [2] = true, [3] = true }
  for _, c in ipairs(cands) do
    local de, price = c.de, tonumber(c.price)
    if type(de) == "table" and de.complete == true and price and price > 0
       and tonumber(de.now) and de.now > 0 and q[de.quality] and (maxB <= 0 or price <= maxB) then
      local value = floor(de.now * (1 - L.AH_CUT))
      local profit = value - price
      local margin = profit / price
      if profit > 0 and profit >= minP and margin >= minM then
        local top = type(de.results) == "table" and de.results[1] or nil
        out[#out + 1] = { id = c.id, price = price, value = value, profit = profit, margin = margin,
                          quality = de.quality, best = top and top.item, chance = top and top.chance }
      end
    end
  end
  table.sort(out, function(a, b)
    if a.profit ~= b.profit then return a.profit > b.profit end
    return a.id < b.id
  end)
  for i = #out, L.DE_MAX + 1, -1 do out[i] = nil end
  return out
end

-- ===== answers of the auction house =========================================
-- the cheapest unit of a commodity list, without the player's own units
function L.CheapestCommodity(rows)
  local best
  for _, r in ipairs(rows) do
    local free = (tonumber(r.qty) or 0) - (tonumber(r.own) or 0)
    if free > 0 and r.price and r.price > 0 and (not best or r.price < best) then best = r.price end
  end
  return best
end

-- an item list: on the modern AH a row of one price can stand for several
-- auctions (then the amount is the unit price), while a single stack auction
-- reads its stack total. Up to one stack the reading closer to the item's
-- known price (ref: Fair or Current) wins; without one the amount is the unit
-- price - rather too dear than wrongly green.
function L.ItemUnit(amount, qty, stack, ref)
  amount, qty, stack = tonumber(amount), tonumber(qty) or 1, tonumber(stack) or 1
  if not amount or amount <= 0 then return nil end
  if qty <= 1 or stack <= 1 or qty > stack then return amount end
  ref = tonumber(ref)
  if ref and ref > 0 then
    local asUnit = abs(math.log(amount / ref))
    local asTotal = abs(math.log((amount / qty) / ref))
    if asTotal < asUnit then return floor(amount / qty) end
  end
  return amount
end

function L.CheapestItem(rows, stack, ref)
  local best
  for _, r in ipairs(rows) do
    if not r.own then
      local u = L.ItemUnit(r.amount, r.qty, stack, ref)
      if u and (not best or u < best) then best = u end
    end
  end
  return best
end

-- the items of one live check, in order, without doubles, at most n
function L.Queue(keys, n)
  local out, seen = {}, {}
  n = tonumber(n) or #keys
  for _, k in ipairs(keys) do
    local id = L.ItemID(k)
    if id and not seen[id] and #out < n then
      seen[id] = true
      out[#out + 1] = id
    end
  end
  return out
end

