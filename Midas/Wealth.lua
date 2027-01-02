-- Midas – Wealth: account-wide net worth (gold + item value + active auctions),
-- broken down by asset class, with a daily historical snapshot per market scope
-- (realm + faction) in MidasDB.nw.
--
-- Methodology: every character caches its bags + money (Inventory.lua) while you
-- play it (bank/mail/auctions when their window is open). NetWorth() sums those
-- caches across ALL characters, values each item at its market median (or the
-- vendor price), and adds the value still tied up in active auctions -- each
-- auction discounted by how likely it is to actually sell (high-volume mats keep
-- most of their value, expensive BoE gear is discounted hard), but never below
-- what the same units count for in the bags. A snapshot is
-- written once per day so a net-worth history builds up and can be charted.
local ADDON, M = ...

-- Value of one unit, in copper: market Fair if we have AH data, otherwise the
-- item's vendor sell price (what a vendor pays you) so every item still counts.
-- If the client has not loaded the item yet, request it -- the value resolves on
-- the next refresh (Core fires ITEM_INFO on GET_ITEM_INFO_RECEIVED; the window
-- refreshes on it).
--
-- Vendor-purchasable items (learned in MidasDB.vendor) are the exception: anyone
-- can buy them from an NPC in unlimited supply, so their AH asks are almost always
-- fantasy prices that never sell -- a stack of vendor throwing knives "worth" 2g
-- apiece would fake hundreds of gold of net worth. Their market Fair only counts
-- when YOUR OWN sales prove it (limited-stock vendor items really do flip above
-- vendor price); otherwise they are worth what an NPC pays, like unpriced items.
-- A merchant who sells above the AH (Black Market caps on WoW Forever) does not
-- set the price: there the AH Fair counts as for any other item (M.VendorPins).
function M.ItemValue(id)
  local series = M.GetSeries(tostring(id))
  if series then
    local trusted = not (M.VendorPins and M.VendorPins(id))
    if not trusted and M.RealizedSell then
      local _, rn = M.RealizedSell(tostring(id))
      trusted = (rn or 0) >= (M.C.SELL_MIN_N or 3)
    end
    if trusted then
      local m = M.Metrics(series, tostring(id))
      if m and m.fair and m.fair > 0 then return m.fair end
    end
  end
  local base = (M.BaseID and M.BaseID(id)) or tonumber(id)
  if base then
    local name, _, _, _, _, _, _, _, _, _, sell = M.GetItemInfo(base)
    if sell and sell > 0 then return sell end
    if not name and C_Item and C_Item.RequestLoadItemDataByID then
      C_Item.RequestLoadItemDataByID(base)
    end
  end
  return 0
end

-- Asset-class bucket from the item's class id (GetItemInfo).
local ASSET = {
  [0]  = "Consumables", -- consumables
  [1]  = "Other",       -- containers / bags
  [2]  = "Gear",        -- weapons
  [4]  = "Gear",        -- armor
  [5]  = "Crafting",    -- reagents
  [6]  = "Consumables", -- projectiles / ammo
  [7]  = "Crafting",    -- trade goods
  [9]  = "Recipes",     -- recipes
  [11] = "Other",       -- quivers
}
function M.AssetClass(id)
  local base = (M.BaseID and M.BaseID(id)) or tonumber(id)
  if not base then return "Other" end
  -- GetItemInfoInstant answers from the client's static item table, so the
  -- class never depends on whether this session has loaded the item yet
  local instant = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
  local classID = instant and select(6, instant(base))
  if not classID then classID = select(12, M.GetItemInfo(base)) end
  if not classID then
    if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(base) end
    return "Other"
  end
  return ASSET[classID] or "Other"
end

M.ASSET_ORDER = { "Money", "Crafting", "Consumables", "Gear", "Recipes", "Auctions", "Other" }

-- Realized fraction of an auction's asking price (0..1): how likely the listing
-- actually sells. High-volume mats sell readily (small discount); expensive BoE
-- gear sells slowly (large discount). Base by class, steeper for pricey items.
local AUCTION_FACTOR = {
  Crafting = 0.90, Consumables = 0.86, Recipes = 0.62, Gear = 0.45, Other = 0.60,
}
function M.SellChance(id, unitAsk)
  local f = AUCTION_FACTOR[M.AssetClass(id)] or 0.60
  unitAsk = unitAsk or 0
  if unitAsk >= 1000000 then f = f * 0.55        -- >= 100g / unit: slow mover
  elseif unitAsk >= 200000 then f = f * 0.70     -- >= 20g
  elseif unitAsk >= 50000 then f = f * 0.85      -- >= 5g
  end
  return f
end

-- Fully valued assets for one character (reused by NetWorth and the hover tips).
-- ===== Market scope (realm + faction) =======================================
-- A PvE realm can host characters of BOTH factions on one account, and each
-- auction house only pays for its own faction. Net worth is therefore kept per
-- M.RealmKey() ("<Realm> <Faction>"): characters of the other faction are not
-- counted, and the daily history is stored per scope.
function M.CharScope()
  return (M.CharKey and M.CharKey())
    or (UnitName("player") or "?") .. "-" .. (GetRealmName() or "?")
end

function M.CharInScope(c)
  local cs = c and c.scope
  if cs then return cs == M.RealmKey() end
  -- no scope yet (recorded before 1.2.1): such characters belong to the scope that
  -- owns the migrated history, so a new character of the OTHER faction never
  -- inherits them. They get their own stamp the next time they log in.
  local home = M.db and M.db.config and M.db.config.nwHome
  if home then return home == M.RealmKey() end
  return true
end

function M.NWHist()
  if not M.db then return {} end
  M.db.nw = M.db.nw or {}
  local s = M.RealmKey()
  M.db.nw[s] = M.db.nw[s] or {}
  return M.db.nw[s]
end

-- Intraday net-worth tail (1W chart): sorted array of { ts, t } points,
-- self-retaining (15-min buckets, 8-day window) — see RecordNetWorth.
function M.NWIntra()
  if not M.db then return {} end
  M.db.nwi = M.db.nwi or {}
  local s = M.RealmKey()
  M.db.nwi[s] = M.db.nwi[s] or {}
  return M.db.nwi[s]
end

-- one-shot: the old account-wide history belongs to the scope that wrote it. We
-- only claim it while logged in on a character that actually appears in it, so a
-- first login on the other faction cannot mislabel the whole history.
function M.NWMigrate()
  if not M.db or M.db.config.nwSplit == "20260920" then return end
  local old = M.db.networth
  if type(old) ~= "table" or next(old) == nil then
    M.db.config.nwSplit = "20260920"
    M.db.networth = nil
    return
  end
  local me, mine = M.CharScope(), false
  for _, snap in pairs(old) do
    if type(snap) == "table" and type(snap.chars) == "table" and snap.chars[me] then mine = true; break end
  end
  if not mine then return end          -- try again on a character that belongs to it
  M.db.config.nwSplit = "20260920"
  M.db.nw = M.db.nw or {}
  local key = M.RealmKey()
  local dst = M.db.nw[key] or {}
  for day, snap in pairs(old) do if dst[day] == nil then dst[day] = snap end end
  M.db.nw[key] = dst
  M.db.config.nwHome = key     -- characters without a scope belong here
  M.db.networth = nil
end

-- WoW Forever's beta client began reporting only the FIRST word of two-part
-- character names ("Deputy Willem" -> "Deputy"): such characters forked into
-- a second, history-less entry and were double-counted in the daily
-- snapshots. Fold every unambiguous short/full pair back into the full key.
-- A pair that coexists across MANY snapshot days is two real characters and
-- is left alone; the fork only ever overlaps for a few days.
function M.MergeForkedChars()
  local chars = M.db and M.db.chars
  if not chars then return end
  -- a client that reports surnames keys every character by its full name
  -- (M.CharKey): a first-name entry is then no fork but an old record --
  -- M.ClaimShortChar hands it to the character it belongs to
  if M.SurnameClient and M.SurnameClient() then return end
  local moves = {}
  for sk in pairs(chars) do
    local sn, sr = sk:match("^(.-)%-(.*)$")
    if sn and sn ~= "" and not sn:find(" ", 1, true) then
      local hit, n = nil, 0
      for fk in pairs(chars) do
        if fk ~= sk then
          local fn, fr = fk:match("^(.-)%-(.*)$")
          if fn and fr == sr and fn:sub(1, #sn + 1) == sn .. " " then
            hit = fk; n = n + 1
          end
        end
      end
      if n == 1 then
        local both = 0
        for _, hist in pairs(M.db.nw or {}) do
          for _, s in pairs(hist) do
            if type(s) == "table" and type(s.chars) == "table"
               and s.chars[sk] ~= nil and s.chars[hit] ~= nil then both = both + 1 end
          end
        end
        if both <= 10 then moves[sk] = hit end
      end
    end
  end
  if next(moves) == nil then return end
  M.FoldChars(moves, false)
end

-- WoW Forever: up to 1.2.20 Midas keyed characters by their first name alone,
-- so two characters sharing a first name shared ONE entry. Every character
-- now has its full-name key; the old first-name entry moves to the character
-- it belongs to, recognized by its gold (which cannot change while the
-- character is offline). Another character's entry stays where it is until
-- its owner logs in.
function M.ClaimShortChar()
  if not (M.PlayerFullName and M.db and M.db.chars) then return end
  local full, first = M.PlayerFullName()
  if not first then return end
  local realm = M.RealmName()
  local fk, sk = full .. "-" .. realm, first .. "-" .. realm
  local sc = M.db.chars[sk]
  if fk == sk or type(sc) ~= "table" then return end
  local money = GetMoney and GetMoney()
  if type(sc.money) == "number" and money ~= sc.money then return end
  M.FoldChars({ [sk] = fk }, true)
end

-- Fold character entries into others: moves[from] = to. Trade log, ledger,
-- recipes and daily snapshots follow. keepTarget = the TARGET is the live
-- entry (its balances win; on days where both were counted the source was
-- the double). Otherwise the SOURCE is the live one (the 1.2.4 fork merge).
-- quiet = no chat line per character (the caller sums it up).
function M.FoldChars(moves, keepTarget, quiet)
  local chars = M.db.chars
  for sk, fk in pairs(moves) do
    local sc, fc = chars[sk], chars[fk]
    if sc and not fc then
      chars[fk] = sc
    elseif sc then
      -- 1.2.4: the short entry is the one the client writes NOW, so its
      -- balances are current; the full entry keeps its display name and
      -- everything the short one never recorded. Claim: the other way round,
      -- and a living character never takes over a graveyard flag.
      for _, f in ipairs({ "money", "bags", "bank", "mail", "auctions",
                           "bagsTs", "bankTs", "mailTs", "auctionsTs", "mailGold",
                           "pending", "pendingTs", "sold", "soldMail", "scope",
                           "dead", "deadTs", "deadWorth" }) do
        if sc[f] ~= nil then
          if not keepTarget then fc[f] = sc[f]
          elseif fc[f] == nil and f ~= "dead" and f ~= "deadTs" and f ~= "deadWorth" then fc[f] = sc[f] end
        end
      end
    end
    chars[sk] = nil
    local cr = M.db.crafts
    if type(cr) == "table" and cr[sk] ~= nil then
      if cr[fk] == nil then cr[fk] = cr[sk] end
      cr[sk] = nil
      if M.CraftCacheReset then M.CraftCacheReset() end   -- the known recipes may have changed
    end
    if M.Print and not quiet then
      M.Print(keepTarget and ("this character's data moved from '" .. sk .. "' to its full name '" .. fk .. "'.")
        or ("merged duplicate character '" .. sk .. "' into '" .. fk .. "'."))
    end
  end
  if M.db.trade and M.db.trade.log then
    for _, e in ipairs(M.db.trade.log) do
      if e.char and moves[e.char] then e.char = moves[e.char] end
    end
  end
  -- ledger: per-day and per-month records merge into the full key (summed),
  -- markers and recent events follow it
  local lg = M.db.ledger
  if type(lg) == "table" then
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
    for _, store in ipairs({ lg.d, lg.mo }) do
      if type(store) == "table" then
        for _, periods in pairs(store) do
          for _, chars in pairs(periods) do
            if type(chars) == "table" then
              for sk, fk in pairs(moves) do
                if type(chars[sk]) == "table" then
                  if type(chars[fk]) ~= "table" then chars[fk] = {} end
                  addTo(chars[fk], chars[sk])
                  chars[sk] = nil
                end
              end
            end
          end
        end
      end
    end
    for sk, fk in pairs(moves) do
      if lg.since and lg.since[sk] then
        lg.since[fk] = math.min(lg.since[fk] or lg.since[sk], lg.since[sk])
        lg.since[sk] = nil
      end
      if lg.last and lg.last[sk] then
        local a, b = lg.last[sk], lg.last[fk]
        if not b or (a.t or 0) >= (b.t or 0) then lg.last[fk] = a end
        lg.last[sk] = nil
      end
    end
    for _, e in ipairs(lg.recent or {}) do
      if e.ck and moves[e.ck] then e.ck = moves[e.ck] end
    end
  end
  -- daily snapshots: on days where BOTH keys were counted, the stale one was
  -- pure double counting -- remove it from the totals, then point the target
  -- key at the live reading (fork merge: the source; claim: the target)
  for _, hist in pairs(M.db.nw or {}) do
    for _, s in pairs(hist) do
      if type(s) == "table" and type(s.chars) == "table" then
        for sk, fk in pairs(moves) do
          local sv = s.chars[sk]
          if sv ~= nil then
            local fv = s.chars[fk]
            local dropK = keepTarget and sk or fk
            if fv ~= nil then
              s.t = math.max(0, (s.t or 0) - (keepTarget and sv or fv))
              local dcc = type(s.cc) == "table" and type(s.cc[dropK]) == "table" and s.cc[dropK] or nil
              if dcc and type(s.c) == "table" then
                for cls, v in pairs(dcc) do
                  if s.c[cls] then s.c[cls] = math.max(0, s.c[cls] - v) end
                end
              end
              -- the per-item quantities (iq) carry no per-character split and
              -- stay as recorded; the gold total can be corrected exactly
              if dcc and type(s.m) == "number" and dcc.Money then
                s.m = math.max(0, s.m - dcc.Money)
              end
            end
            if not (keepTarget and fv ~= nil) then s.chars[fk] = sv end
            s.chars[sk] = nil
            if type(s.cc) == "table" then
              if fv ~= nil then s.cc[dropK] = nil end
              if s.cc[sk] ~= nil then s.cc[fk] = s.cc[sk]; s.cc[sk] = nil end
            end
          end
        end
      end
    end
  end
end

function M.CharAssets(ck)
  local c = M.db and M.db.chars and M.db.chars[ck]
  if not c then return nil end
  local money = c.money or 0
  local hold = {}
  if c.bags then for id, q in pairs(c.bags) do hold[id] = (hold[id] or 0) + q end end
  if c.bank then for id, q in pairs(c.bank) do hold[id] = (hold[id] or 0) + q end end
  if c.mail then for id, q in pairs(c.mail) do hold[id] = (hold[id] or 0) + q end end
  local items, itemsTotal = {}, 0
  for id, q in pairs(hold) do
    local val = M.ItemValue(id) * q
    if val > 0 then
      items[#items + 1] = { id = id, qty = q, value = val, cls = M.AssetClass(id) }
      itemsTotal = itemsTotal + val
    end
  end
  -- gold attached to unread mail (auction proceeds): real wealth, counted
  -- until the loot moves it into c.money (both update on the mailbox visit)
  money = money + (c.mailGold or 0)
  local auctions, auctionsTotal = {}, 0
  local function addAuction(id, a)
    local qty, gold = a.qty or 0, a.gold or 0
    local unit = (qty > 0) and (gold / qty) or gold
    -- never less than the same units in the bags: an auction that does not sell
    -- comes back, so listing something must not lower the net worth
    local val = math.floor(math.max(gold * M.SellChance(id, unit), M.ItemValue(id) * qty))
    if val > 0 then
      auctions[#auctions + 1] = { id = id, qty = qty, value = val, ask = gold }
      auctionsTotal = auctionsTotal + val
    end
  end
  if c.auctions then
    for id, a in pairs(c.auctions) do addAuction(id, a) end
  end
  -- the pending bridge (Inventory.lua): listings that left the owner list but
  -- whose mail is still unread keep their auction valuation - no dip between
  -- the AH refresh and the mailbox visit. 30-day cap = the mail's own lifetime.
  -- Units whose items are back in the inbox (a.inMail) count as mail instead.
  if c.pending and (not c.pendingTs or (time() - c.pendingTs) < 30 * 86400) then
    for id, a in pairs(c.pending) do
      local qty = a.qty or 0
      local q = qty - math.min(a.inMail or 0, qty)
      if q > 0 then
        addAuction(id, (q == qty) and a or { qty = q, gold = math.floor((a.gold or 0) * q / qty + 0.5) })
      end
    end
  end
  -- sold auctions whose gold is still on its way (Inventory.lua: rows of the
  -- owner list, and rows whose mail is out but unread): certain money, valued
  -- at the sale price after the auction house cut
  local nowT = time()
  for _, src in ipairs({ c.sold or false, c.soldMail or false }) do
    if src then
      for id, s in pairs(src) do
        local val = math.floor((s.gold or 0) * 0.95)
        if val > 0 and (nowT - (s.ts or nowT)) < 30 * 86400 then
          auctions[#auctions + 1] = { id = id, qty = s.qty or 0, value = val, ask = s.gold, sold = true }
          auctionsTotal = auctionsTotal + val
        end
      end
    end
  end
  table.sort(items, function(a, b) return a.value > b.value end)
  table.sort(auctions, function(a, b) return a.value > b.value end)
  return {
    name = c.name or ck:match("^(.-)%-") or ck,
    money = money, items = items, auctions = auctions,
    itemsTotal = itemsTotal, auctionsTotal = auctionsTotal,
    total = money + itemsTotal + auctionsTotal,
    seen = (c.money ~= nil) or (c.bags ~= nil) or (c.auctions ~= nil),
  }
end

-- What is held, item by item, with the place and the holder of every unit - for
-- the item list of the Net Worth tab. ck = one character, or M.ALL_CHARS for
-- every counted character of this realm + faction. place = "bags" / "bank" /
-- "mail" narrows it to that place (auctions sit in none of them); nil = all.
-- Valued like CharAssets. Returns items, auctions (each { id, qty, value, cls,
-- owners = { { ck, name, qty, bags, bank, mail, ah } } }, most units first) and
-- the value of both lists together.
M.ALL_CHARS = "*"
local PLACES = { "bags", "bank", "mail" }
function M.HeldItems(ck, place)
  local items, auctions, total = {}, {}, 0
  local chars = M.db and M.db.chars
  if not chars then return items, auctions, total end
  local byItem, byAuction = {}, {}
  local function add(map, list, id, key, name, field, qty, value)
    local e = map[id]
    if not e then
      e = { id = id, qty = 0, value = 0, cls = M.AssetClass(id), owners = {}, by = {} }
      map[id] = e; list[#list + 1] = e
    end
    local o = e.by[key]
    if not o then o = { ck = key, name = name, qty = 0 }; e.by[key] = o; e.owners[#e.owners + 1] = o end
    o[field] = (o[field] or 0) + qty
    o.qty = o.qty + qty
    e.qty, e.value, total = e.qty + qty, e.value + value, total + value
  end
  local function addChar(key, c)
    local name = c.name or key:match("^(.-)%-") or key
    for _, p in ipairs(PLACES) do
      if type(c[p]) == "table" and (not place or place == p) then
        for id, q in pairs(c[p]) do
          local val = M.ItemValue(id) * q
          if val > 0 then add(byItem, items, id, key, name, p, q, val) end
        end
      end
    end
    if not place then
      for _, a in ipairs(M.CharAssets(key).auctions) do
        add(byAuction, auctions, a.id, key, name, "ah", a.qty, a.value)
      end
    end
  end
  if ck == M.ALL_CHARS then
    for key, c in pairs(chars) do
      if not c.dead and M.CharInScope(c) then addChar(key, c) end
    end
  elseif chars[ck] then
    addChar(ck, chars[ck])
  end
  for _, list in ipairs({ items, auctions }) do
    for _, e in ipairs(list) do
      e.by = nil
      table.sort(e.owners, function(a, b)
        if a.qty ~= b.qty then return a.qty > b.qty end
        return a.ck < b.ck
      end)
    end
  end
  return items, auctions, total
end

-- Account-wide net worth, with per-class item lists for the breakdown tooltips.
function M.NetWorth()
  if not M.db then return nil end
  local classes = {}
  for _, name in ipairs(M.ASSET_ORDER) do classes[name] = 0 end
  local clsItems, perChar = {}, {}
  local money, itemsTotal, auctionsTotal = 0, 0, 0
  local itemQty, itemVal = {}, {}   -- account-wide per-item totals (for iq snapshots)
  local function bucket(cls, id, qty, value)
    classes[cls] = (classes[cls] or 0) + value
    itemQty[id] = (itemQty[id] or 0) + qty
    itemVal[id] = (itemVal[id] or 0) + value
    local b = clsItems[cls]; if not b then b = {}; clsItems[cls] = b end
    local e = b[id]; if not e then e = { id = id, qty = 0, value = 0 }; b[id] = e end
    e.qty = e.qty + qty; e.value = e.value + value
  end
  local grave, graveTotal = {}, 0
  for ck, c in pairs(M.db.chars or {}) do
    local a = nil
    if M.CharInScope(c) then a = M.CharAssets(ck) end
    if a and c.dead then
      -- graveyard: fallen (HC) characters rest OUTSIDE the account total, in
      -- their own sum. Everything is kept, so their items stay browsable.
      grave[#grave + 1] = { key = ck, name = a.name, total = a.total,
                            deadTs = c.deadTs, deadWorth = c.deadWorth }
      graveTotal = graveTotal + a.total
    elseif a then
      -- per-character class split (for the character-level stacked worth chart)
      local ccls = { Money = a.money }
      for _, it in ipairs(a.items) do
        local cl = it.cls or "Other"
        ccls[cl] = (ccls[cl] or 0) + it.value
      end
      if a.auctionsTotal > 0 then ccls.Auctions = a.auctionsTotal end
      perChar[ck] = { key = ck, name = a.name, total = a.total, money = a.money,
                      items = a.itemsTotal, auctions = a.auctionsTotal, seen = a.seen,
                      cls = ccls }
      money = money + a.money
      itemsTotal = itemsTotal + a.itemsTotal
      auctionsTotal = auctionsTotal + a.auctionsTotal
      classes.Money = classes.Money + a.money
      for _, it in ipairs(a.items) do bucket(it.cls or "Other", it.id, it.qty, it.value) end
      for _, it in ipairs(a.auctions) do bucket("Auctions", it.id, it.qty, it.value) end
    end
  end
  local classItems = {}
  for cls, b in pairs(clsItems) do
    local arr = {}
    for _, e in pairs(b) do arr[#arr + 1] = e end
    table.sort(arr, function(x, y) return x.value > y.value end)
    for i = #arr, 25, -1 do arr[i] = nil end   -- keep the top 24 per class (tall windows show ~20 rows)
    classItems[cls] = arr
  end
  table.sort(grave, function(x, y) return x.total > y.total end)
  return {
    total = money + itemsTotal + auctionsTotal,
    money = money, itemsTotal = itemsTotal, auctionsTotal = auctionsTotal,
    classes = classes, classItems = classItems, chars = perChar,
    itemQty = itemQty, itemVal = itemVal,
    grave = grave, graveTotal = graveTotal, graveCount = #grave,
  }
end

-- snapshot gate for the per-item quantities (iq): at most IQ_MAX holdings,
-- each worth at least IQ_GATE copper. WorthAttribution relies on both.
local IQ_MAX, IQ_GATE = 200, 5000

-- Store today's snapshot (one bucket per day, latest computation wins).
-- Refresh the CURRENT character's bags + money first, so the live character is
-- always accurate (other characters are as fresh as you last played them).
function M.RecordNetWorth()
  M.ClaimShortChar()    -- before today's snapshot can count an old first-name entry twice
  if M.CacheBags then M.CacheBags() end
  if M.CacheMoney then M.CacheMoney() end
  local nw = M.NetWorth()
  if not nw then return nil end
  local hist = M.NWHist()
  local pc, pcc = {}, {}
  for ck, info in pairs(nw.chars or {}) do
    pc[ck] = info.total
    pcc[ck] = info.cls          -- per-char class split (character-level stacked chart)
  end
  -- per-item quantities of the most valuable holdings (top 200 worth >= 0.5g):
  -- powers TRUE per-day quantities in the item holding chart from now on, while
  -- keeping the snapshot size bounded
  local iq = {}
  do
    local ids = {}
    for id, val in pairs(nw.itemVal or {}) do
      if val >= IQ_GATE then ids[#ids + 1] = id end
    end
    table.sort(ids, function(a, b) return (nw.itemVal[a] or 0) > (nw.itemVal[b] or 0) end)
    for i = 1, math.min(#ids, IQ_MAX) do iq[ids[i]] = nw.itemQty[ids[i]] end
  end
  hist[M.GetScanDay()] = { t = nw.total, m = nw.money, c = nw.classes,
                                    chars = pc, cc = pcc, iq = iq,
                                    g = (nw.graveTotal or 0) > 0 and nw.graveTotal or nil }
  -- intraday tail (1W chart): 15-min bucket, latest wins inside the bucket.
  -- The bucket anchor is the FIRST write's ts — refreshes fire every minute,
  -- so moving ts on replace would keep one point sliding forever.
  local ni, nowT = M.NWIntra(), time()
  local lastP = ni[#ni]
  if lastP and (nowT - lastP.ts) < 900 then
    lastP.t, lastP.c = nw.total, nw.classes   -- class split powers intraday stack bars
  else
    ni[#ni + 1] = { ts = nowT, t = nw.total, c = nw.classes }
  end
  local icut = nowT - 8 * 86400
  while ni[1] and ni[1].ts < icut do table.remove(ni, 1) end
  return nw
end

-- Move a character to the graveyard (HC characters die...). Unlike the old
-- permanent delete, NOTHING is removed: the character just stops counting
-- toward the account total and rests in the graveyard sum instead. Logging in
-- on the character (Inventory.lua) or the Restore button brings it back.
-- The words for it follow M.HCMode(): graveyard / fallen / died on Hardcore
-- realms and with the Settings switch, neutral "not counted" everywhere else.
local GRAVE_HC = {
  tag = "graveyard", kv = "Graveyard", homeKV = "Graveyard (not counted)",
  hint = "GRAVEYARD  \194\183  worth at market  \194\183  died",
  empty = "the graveyard is empty",
  move = "Move to graveyard\226\128\166", restore = "Restore from graveyard",
  popup = "Move %s to the graveyard?\n\nA fallen character stops counting toward the account total and rests in the graveyard sum instead. Nothing is deleted: its items stay browsable, and Restore (or logging in alive) brings it back.",
  moved = " rests in the graveyard now - its worth no longer counts toward the total.",
  back = " returned from the graveyard - counting toward the total again.",
}
local GRAVE_PLAIN = {
  tag = "not counted", kv = "Not counted", homeKV = "Not counted",
  hint = "NOT COUNTED  \194\183  worth at market  \194\183  since",
  empty = "every character counts",
  move = "Exclude from total\226\128\166", restore = "Count again",
  popup = "Exclude %s from the total?\n\nThe character stops counting toward the account total and is listed under \"not counted\" instead. Nothing is deleted: its items stay browsable, and \"Count again\" brings it back.",
  moved = " no longer counts toward the total.",
  back = " counts toward the total again.",
}
function M.GraveWords() return M.HCMode() and GRAVE_HC or GRAVE_PLAIN end
function M.GraveRowLabel(n)
  if M.HCMode() then return string.format("GRAVEYARD  \194\183  %d fallen", n) end
  return string.format("NOT COUNTED  \194\183  %d character%s", n, n == 1 and "" or "s")
end

function M.GraveyardChar(ck)
  local c = M.db and M.db.chars and ck and M.db.chars[ck]
  if not c or c.dead then return false end
  local a = M.CharAssets(ck)
  c.dead = true
  c.deadTs = time()
  c.deadWorth = (a and a.total) or 0    -- worth at the time of death, for the record
  M.Print(tostring((a and a.name) or ck) .. M.GraveWords().moved)
  M.Fire("WEALTH_CHANGED", true)   -- reset: close the whole drill-down stack
  return true
end

-- Delete daily net-worth snapshots of this realm: one day, or that day and
-- every earlier one (e.g. WoW Forever beta days that ended up in the live
-- history). Characters, items, trades and the ledger stay as they are.
-- Today's snapshot comes straight back with the next refresh.
function M.ForgetWorthDays(day, andBefore)
  if not (M.db and type(day) == "number") then return 0 end
  local hist, n = M.NWHist(), 0
  for d in pairs(hist) do
    if d == day or (andBefore and d < day) then hist[d] = nil; n = n + 1 end
  end
  local ni = M.NWIntra()
  for i = #ni, 1, -1 do
    local d = M.DayOf and ni[i].ts and M.DayOf(ni[i].ts)
    if d and (d == day or (andBefore and d < day)) then table.remove(ni, i) end
  end
  M._nwAttrib = nil
  M.Print(string.format("deleted %d day%s of net worth history%s.", n, n == 1 and "" or "s",
    andBefore and (" up to " .. M.DayLabel(day)) or (" (" .. M.DayLabel(day) .. ")")))
  M.Fire("WEALTH_CHANGED", true)
  return n
end

function M.ReviveChar(ck)
  local c = M.db and M.db.chars and ck and M.db.chars[ck]
  if not c or not c.dead then return false end
  c.dead, c.deadTs, c.deadWorth = nil, nil, nil
  M.Print(tostring(c.name or ck) .. M.GraveWords().back)
  M.Fire("WEALTH_CHANGED")
  return true
end

-- Change in a character's net worth vs a reference snapshot. With refDay the
-- comparison uses exactly that day (the tab's shared timeframe); without it,
-- the most recent PRIOR daily snapshot that recorded the character.
-- Returns (deltaCopper, refDay), or nil if there's no usable reference yet.
function M.CharDeltaSince(ck, currentTotal, refDay)
  local hist = M.NWHist()
  if not hist then return nil end
  if refDay then
    local s = hist[refDay]
    local v = s and s.chars and s.chars[ck]
    if v == nil then return nil end
    return (currentTotal or 0) - v, refDay
  end
  local today = M.GetScanDay()
  local bestDay, bestVal
  for day, s in pairs(hist) do
    if day < today and s.chars and s.chars[ck] ~= nil then
      if not bestDay or day > bestDay then bestDay, bestVal = day, s.chars[ck] end
    end
  end
  if not bestDay then return nil end
  return (currentTotal or 0) - bestVal, bestDay
end

-- ===== Net-worth attribution ("what moved it") ==============================
-- Decomposes the account total's change between a reference snapshot R (picked
-- from the shared chart timeframe, config.chartRange) and NOW into per-item
-- stock and market effects plus gold and an honest residual, and aggregates
-- realized trading per item over the same window. A pure read-model over
-- existing data (snapshots, price archive, trade log) -- nothing is persisted.

-- Reference day for the current chart range.
--   "t"  -> oldest snapshot inside the window (the chart's first visible
--           point, so the hero delta equals the chart's endpoints); fallback:
--           the newest snapshot BEFORE the window (labels name the real day)
--   "iq" -> same, but only snapshots carrying per-item quantities (recorded
--           since v1.0.9) -- the base for the item movers
function M.AttribRefDay(kind)
  local hist = M.NWHist()
  if not hist then return nil end
  local today = M.GetScanDay()
  local days = M.ChartRangeDays and M.ChartRangeDays() or nil
  local minDay = days and (today - days + 1) or nil
  local inWin, before
  for day, s in pairs(hist) do
    if type(s) == "table" and day < today
       and (kind ~= "iq" or (type(s.iq) == "table" and next(s.iq) ~= nil)) then
      if not minDay or day >= minDay then
        if not inWin or day < inWin then inWin = day end
      elseif not before or day > before then
        before = day
      end
    end
  end
  return inWin or before
end

-- Value change of everything you HOLD (items only, gold excluded) over the
-- last `win` days: today's holdings value minus the snapshot's, both from the
-- frozen daily snapshots (no price reconstruction involved). Falls back to
-- the oldest snapshot when the history is younger. Returns delta, refDay.
function M.HoldingsDelta(nw, win)
  nw = nw or (M.NetWorth and M.NetWorth())
  local hist = nw and M.NWHist and M.NWHist()
  if not (nw and hist) then return nil end
  local want = M.GetScanDay() - (win or (M.C and M.C.SELL_WINDOW) or 60)
  local best, oldest
  for day, s in pairs(hist) do
    if type(s.t) == "number" and type(s.m) == "number" then
      if day <= want and (not best or day > best) then best = day end
      if not oldest or day < oldest then oldest = day end
    end
  end
  local refDay = best or oldest
  local snap = refDay and hist[refDay]
  if not snap then return nil end
  return ((nw.total or 0) - (nw.money or 0)) - ((snap.t or 0) - (snap.m or 0)), refDay
end

-- Bought for own use over the window: units bought that were neither resold
-- nor are still held (equips put on, mats used up), valued at their actual
-- buy price. qR comes from the reference snapshot's iq; items below its gate
-- read conservatively as zero consumption.
function M.ConsumedCost(nw, win)
  nw = nw or (M.NetWorth and M.NetWorth())
  local hist = nw and M.NWHist and M.NWHist()
  if not (nw and hist and M.db and M.db.trade) then return nil end
  local want = M.GetScanDay() - (win or (M.C and M.C.SELL_WINDOW) or 60)
  local best, oldest
  for day, s in pairs(hist) do
    if type(s.iq) == "table" and next(s.iq) then
      if day <= want and (not best or day > best) then best = day end
      if not oldest or day < oldest then oldest = day end
    end
  end
  local refDay = best or oldest
  local snap = refDay and hist[refDay]
  if not snap then return nil end
  local realm = M.RealmKey()
  local buyQ, buyC, sellQ = {}, {}, {}
  for _, e in ipairs(M.db.trade.log or {}) do
    if e.realm == realm and e.day and e.day > refDay and e.id then
      -- a vendor purchase of an item you never sell is supply for your own
      -- use, not a trading cost
      local ownUse = e.src == "vendor" and M.IsTradedID and not M.IsTradedID(e.id)
      if e.kind == "bought" and not ownUse then
        buyQ[e.id] = (buyQ[e.id] or 0) + (e.count or 0)
        buyC[e.id] = (buyC[e.id] or 0) + (e.gross or 0)
      elseif e.kind == "sold" then
        sellQ[e.id] = (sellQ[e.id] or 0) + (e.count or 0)
      end
    end
  end
  local vend = M.VendorSales and M.VendorSales(realm, refDay + 1) or {}
  local total = 0
  for id, bq in pairs(buyQ) do
    if bq > 0 then
      local qH = (nw.itemQty and nw.itemQty[id]) or 0
      local qR = (snap.iq and snap.iq[id]) or 0
      local gone = qR + bq - qH               -- units that left the stock
      local left = (sellQ[id] or 0) + (vend[id] and vend[id].q or 0)   -- sold on, auction or vendor
      local consumed = math.min(bq, math.max(0, gone - left))
      if consumed > 0 then
        total = total + consumed * (buyC[id] / bq)
      end
    end
  end
  return total, refDay
end

-- "/midas band": dump the Trades-band HOLDINGS number and the attribution to
-- chat, so a wrong-looking value can be dissected in the state that made it.
function M.BandDebug()
  local nw = M.NetWorth and M.NetWorth()
  if not nw then M.Print("band: no net worth") return end
  local win = (M.C and M.C.SELL_WINDOW) or 60
  local function pm(v) return ((v or 0) >= 0 and "+" or "-") .. M.MoneyPlain(math.abs(v or 0)) end
  -- direct call: an `x and f()` chain would truncate the (delta, refDay) pair
  local hd, hrd = M.HoldingsDelta(nw, win)
  if hd then
    M.Print(string.format("band: holdings %s since day %s (%s)  itemsNow %s",
      pm(hd), tostring(hrd), M.DayLabel(hrd),
      M.MoneyPlain((nw.total or 0) - (nw.money or 0))))
    -- the bridge to the net-worth change: dNW = holdings + gold flow, and the
    -- gold flow splits into realized trading and everything else (repairs,
    -- flights, lost deposits, quest gold)
    local snap = M.NWHist and M.NWHist()[hrd]
    local sm = M.TradeSummary and M.TradeSummary(M.RealmKey(), win)
    if snap and sm then
      local dNW = (nw.total or 0) - (snap.t or 0)
      local dGold = (nw.money or 0) - (snap.m or 0)
      M.Print(string.format("band: bridge  nw %s = holdings %s + gold %s;  gold = trades %s + non-trading %s",
        pm(dNW), pm(hd), pm(dGold), pm(sm.net), pm(dGold - (sm.net or 0))))
    end
    local cons = M.ConsumedCost and M.ConsumedCost(nw, win)
    if cons and cons > 0 then
      M.Print("band: consumed " .. M.MoneyPlain(cons) .. " (bought, neither resold nor in stock)")
    end
  end
  local at = M.WorthAttribution and M.WorthAttribution(nw, M.GetScanDay() - win)
  if not at then M.Print("band: no attribution (no item snapshots yet)") return end
  M.Print(string.format("band: refDay %s (%s)  market %s  stock %s  gold %s  residual %s  nwTotal %s",
    tostring(at.refDay), M.DayLabel(at.refDay), pm(at.market), pm(at.stock),
    pm(at.gold), pm(at.residual), M.MoneyPlain(nw.total or 0)))
  local items = {}
  for i = 1, #at.items do items[i] = at.items[i] end
  table.sort(items, function(a, b) return math.abs(a.dMarket or 0) > math.abs(b.dMarket or 0) end)
  for i = 1, math.min(6, #items) do
    local e = items[i]
    M.Print(string.format("  %s   q %d \194\187 %d   pR %s   pH %s   mkt %s",
      (M.ItemName and M.ItemName(tostring(e.id))) or tostring(e.id),
      e.qR or 0, e.qH or 0, M.MoneyPlain(e.pR or 0), M.MoneyPlain(e.pH or 0), pm(e.dMarket)))
  end
end

-- Full attribution result. nw = a fresh M.NetWorth()/RecordNetWorth() table
-- (the live side is never cached, so the latest-wins snapshot design can't
-- serve stale numbers). Per item, with R->H the reference and current state:
--   dStock  = (qH - qR) * pR   -- bought/sold/crafted/consumed
--   dMarket = qH * (pH - pR)   -- the market moved under what you hold
--   trade   = realized gold from AH/vendor trades of the item in the window
--   pnl     = dStock + dMarket + trade  -- true P&L since R (ranks the list)
--   buyQ/buyC, sellQ/sellN = the window's buys and sells per side
--   vendQ/vendG = units a vendor took and the gold paid for them (in trade)
--   cons/consCost = own consumption: bought, neither resold nor still held
-- Reference prices are cached per (analysis generation, refDay) -- the only
-- expensive side (DemandBase/Floor7 per item).
function M.WorthAttribution(nw, refDayOverride)
  nw = nw or (M.NetWorth and M.NetWorth())
  if not nw then return nil end
  local hist = M.NWHist()
  -- refDayOverride: attribute against an explicitly picked snapshot day (the
  -- day-view's "what moved since that day?") instead of the chart timeframe.
  -- Falls back to the nearest EARLIER iq snapshot if the picked day has none.
  local refDay
  if refDayOverride and hist then
    local best, oldest
    for day, s in pairs(hist) do
      if type(s.iq) == "table" and next(s.iq) then
        if day <= refDayOverride and (not best or day > best) then best = day end
        if not oldest or day < oldest then oldest = day end
      end
    end
    -- no snapshot reaches back that far: measure from the oldest one instead
    -- of silently falling back to the chart timeframe
    refDay = best or oldest
  end
  refDay = refDay or M.AttribRefDay("iq")
  local snap = refDay and hist and hist[refDay]
  if not snap then return nil end
  local realm = M.RealmKey()

  local cache = M._nwAttrib
  if not (cache and cache.gen == (M._analysisGen or 0) and cache.refDay == refDay) then
    cache = { gen = M._analysisGen or 0, refDay = refDay, p = {} }
    M._nwAttrib = cache
  end
  local pcache = cache.p

  -- realized trading + quantity deltas over (refDay, today], one log pass.
  -- buy/sell quantities and gold are kept per side too: the hover itemizes the
  -- window (bought x avg, sold net, consumed) so the Total can be re-checked.
  local tradeBy, qDelta = {}, {}
  local buyQ, buyC, sellQ, sellN = {}, {}, {}, {}
  local soldSum, boughtSum, lostSum = 0, 0, 0
  for _, e in ipairs((M.db.trade and M.db.trade.log) or {}) do
    -- a trade-window swap or gift moves units without gold: quantity only
    if e.realm == realm and e.day and e.day > refDay and e.id
       and (e.kind == "given" or e.kind == "received") then
      qDelta[e.id] = (qDelta[e.id] or 0) + ((e.kind == "received") and 1 or -1) * (e.count or 0)
    end
    -- the deposit an unsold auction lost, as the Trades tab counts it
    if e.dep and e.realm == realm and e.day and e.day > refDay then
      lostSum = lostSum + e.dep
      if e.id then tradeBy[e.id] = (tradeBy[e.id] or 0) - e.dep end
    end
    if e.realm == realm and e.day and e.day > refDay
       and (e.kind == "sold" or e.kind == "bought") then
      local id = e.id or (M.NameToID and e.name and M.NameToID(e.name)) or nil
      if e.kind == "sold" then
        soldSum = soldSum + (e.net or 0)
        if id then
          tradeBy[id] = (tradeBy[id] or 0) + (e.net or 0)
          qDelta[id] = (qDelta[id] or 0) - (e.count or 0)
          sellQ[id] = (sellQ[id] or 0) + (e.count or 0)
          sellN[id] = (sellN[id] or 0) + (e.net or 0)
        end
      else
        boughtSum = boughtSum + (e.gross or 0)
        if id then
          tradeBy[id] = (tradeBy[id] or 0) - (e.gross or 0)
          qDelta[id] = (qDelta[id] or 0) + (e.count or 0)
          buyQ[id] = (buyQ[id] or 0) + (e.count or 0)
          buyC[id] = (buyC[id] or 0) + (e.gross or 0)
        end
      end
    end
  end

  local vend = M.VendorSales and M.VendorSales(realm, refDay + 1) or {}
  for id, v in pairs(vend) do
    soldSum = soldSum + v.g
    tradeBy[id] = (tradeBy[id] or 0) + v.g
    qDelta[id] = (qDelta[id] or 0) - v.q
  end

  -- union of ids: reference holdings + today's holdings (sold-out items with
  -- qH = 0 must appear as losers) + everything traded in the window (bought
  -- and used up, or farmed and sold, without ever showing in a snapshot)
  local ids, iqN = {}, 0
  for id in pairs(snap.iq or {}) do ids[id] = true; iqN = iqN + 1 end
  for id in pairs(nw.itemQty or {}) do ids[id] = true end
  for id in pairs(tradeBy) do ids[id] = true end
  -- a snapshot below its size cap holds EVERY item worth the gate: an item
  -- missing from it was worth less than the gate at R
  local iqComplete = iqN < IQ_MAX

  local items, market, stock = {}, 0, 0
  for id in pairs(ids) do
    local key = tostring(id)
    local qH = (nw.itemQty and nw.itemQty[id]) or 0
    -- per-unit Fair, also for units listed on the AH: their sell-chance
    -- discount is a valuation choice, not a market move (it stays in the residual)
    local pH = (M.ItemValue and M.ItemValue(id)) or 0
    if pH <= 0 and qH > 0 and nw.itemVal and nw.itemVal[id] then
      pH = nw.itemVal[id] / qH
    end
    local pR = pcache[id]
    if pR == nil then
      local series = M.SeriesFrom and M.SeriesFrom(key, refDay - 14)
      pR = (series and M.FairAt and M.FairAt(series, key, refDay)) or false
      pcache[id] = pR
    end
    if not pR or pR <= 0 then pR = pH end         -- vendor/no data: quantity effect only
    -- reconstruction sanity: a junk scan history (vendor ammo listed at gold
    -- prices) can hand FairAt a reference price hundreds of times today's
    -- valuation and blow the split up by thousands of gold. With no valuation
    -- today the position cannot carry a market/quantity split at all (the
    -- difference stays in the residual, honestly unexplained); otherwise the
    -- reference may not leave a x10 band around today's price - real moves
    -- keep their direction and a big (capped) contribution, junk gets tamed.
    if not pH or pH <= 0 then pR, pH = 0, 0
    elseif pR > pH * 10 then pR = pH * 10
    elseif pR < pH / 10 then pR = pH / 10 end
    local qR = snap.iq and snap.iq[id]
    if qR == nil then
      -- not in the snapshot: reconstruct from trades, else assume unchanged
      local d = qDelta[id]
      qR = d and math.max(0, qH - d) or qH
      -- a complete snapshot proves the stack was worth less than the gate,
      -- so farmed/crafted units count as stock gained instead of a phantom
      -- start holding
      if iqComplete and pR > 0 then
        local cap = math.floor((IQ_GATE - 1) / pR)
        if qR > cap then qR = cap end
      end
    end
    local dStock = (qH - qR) * pR
    local dMarket = qH * (pH - pR)
    stock = stock + dStock
    market = market + dMarket
    local dTot = dStock + dMarket
    local trade = tradeBy[id] or 0
    -- true P&L of the position: holdings change PLUS the realized cash of its
    -- trades. An at-market buy nets ~0 (stack value in, purchase cost out), a
    -- bargain buy is an immediate gain, consumption stays a loss.
    local pnl = dTot + trade
    -- own consumption (the ConsumedCost rule): bought units that neither sold
    -- on nor sit in the stock were used up - priced at the window's avg buy
    local bq, sq = buyQ[id] or 0, sellQ[id] or 0
    local vq = vend[id] and vend[id].q or 0
    local cons = math.min(bq, math.max(0, qR + bq - sq - vq - qH))
    local consCost = cons > 0 and math.floor(cons * (buyC[id] or 0) / bq) or 0
    if math.abs(pnl) >= 1000 or math.abs(trade) >= 1000 then
      items[#items + 1] = { id = id, qR = qR, qH = qH, pR = pR, pH = pH,
                            dStock = dStock, dMarket = dMarket,
                            trade = trade, dTotal = dTot, pnl = pnl,
                            buyQ = bq, buyC = buyC[id] or 0, sellQ = sq,
                            sellN = sellN[id] or 0, cons = cons, consCost = consCost,
                            vendQ = vq, vendG = vend[id] and vend[id].g or 0 }
    end
  end
  table.sort(items, function(a, b) return math.abs(a.pnl) > math.abs(b.pnl) end)

  local dTotal = (nw.total or 0) - (snap.t or 0)
  local gold = (nw.money or 0) - (snap.m or 0)
  -- rest: exactly what the listed rows leave unexplained (non-trading gold,
  -- unnamed trades, the AH discount, rows under the keep-gate)
  local listed = 0
  for _, e in ipairs(items) do listed = listed + e.pnl end
  return {
    refDay = refDay,
    tRefDay = M.AttribRefDay("t") or refDay,
    dTotal = dTotal, market = market, stock = stock, gold = gold,
    residual = dTotal - market - stock - gold,
    rest = dTotal - listed,
    trading = { sold = soldSum, bought = boughtSum, lost = lostSum, net = soldSum - boughtSum - lostSum },
    items = items,
  }
end

-- Chat diagnostic / manual refresh: /midas worth
function M.PrintWorth()
  local nw = M.RecordNetWorth()
  if not nw then return end
  M.Print("Net worth (" .. M.RealmKey() .. " characters): " .. M.MoneyPlain(nw.total))
  M.Print(string.format("   gold %s   \194\183   items %s   \194\183   auctions %s",
    M.MoneyPlain(nw.money), M.MoneyPlain(nw.itemsTotal), M.MoneyPlain(nw.auctionsTotal)))
  local chars = {}
  for _, info in pairs(nw.chars) do chars[#chars + 1] = info end
  table.sort(chars, function(a, b) return a.total > b.total end)
  for _, info in ipairs(chars) do
    if info.seen or info.total > 0 then
      print(string.format("   %s  %s", info.name, M.MoneyPlain(info.total)))
    else
      print(string.format("   %s  |cff808080not cached yet - log in on it once|r", info.name))
    end
  end
  if (nw.graveCount or 0) > 0 then
    M.Print(string.format("%s  \194\183  %s  (not in the total)",
      M.GraveRowLabel(nw.graveCount):lower(), M.MoneyPlain(nw.graveTotal or 0)))
  end
end

-- Daily snapshot on login (after data has loaded) and on logout.
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_LOGOUT")
ev:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then
    C_Timer.After(5, function() if M.RecordNetWorth then M.RecordNetWorth() end end)
  elseif M.RecordNetWorth then
    M.RecordNetWorth()
  end
end)
