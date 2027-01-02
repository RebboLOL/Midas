-- Midas - Home: the Start tab as a command center, four cards on a 12-column
-- grid: NET WORTH (where it stands, why it moved) | TRADING (what trading
-- earned) over WATCHLIST MAP (the watchlist as an inventory grid tinted by
-- price vs Fair) | NEXT MOVES (concrete steps, most urgent first).
-- M.HomeModel() computes every number without touching the UI (tests use it);
-- the cards are laid out from the window size and draw from widget pools that
-- only grow.
-- The cards are tiles of a registry (M.RegisterTile): a row is three units
-- wide (S 1, M 2, L 3; 2x2 and 2x3 are M and L over two rows), the tiles
-- flow in their order, and the player may
-- arrange them (M.TilesUnlock; MidasDB.config.homeTiles). Without a saved
-- layout the page is the four cards above, exactly where they always were.
local ADDON, M = ...
M = M.__midas; if not M then return end
local T = M.Theme
local C = T.C
local floor, abs, max, min = math.floor, math.abs, math.max, math.min

local GUT, PAD = 8, 12                    -- grid gutter, card padding
local BASE_W, BASE_H = 952, 426           -- content panel at the 980x560 minimum
local HEAD = 30                           -- card header (title row)
local QMARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"   -- round dot (tinted)
local COIN = "Interface\\Icons\\INV_Misc_Coin_01"
local MINUS = "\226\136\146"              -- typographic minus (font strings only)
local LEQ = "\226\137\164"                -- "<=" (font strings only)
local DOT = "  \194\183  "
local ARROW = "  \226\128\186"
local CUT = 0.95                          -- the AH keeps 5% of a sale
local HIT_FRESH = 24 * 3600               -- a fired alert counts as news this long
local SZ_HERO, SZ_VALUE, SZ_ROW, SZ_LABEL = 28, 17, 12, 11
local R2_MIN = BASE_H - 150 - GUT         -- a tall row at the 980x560 minimum
local ROW_FIT = 136                       -- no row gets lower than this to spare the scroll bar (at 100 % text)
local TRAY_H = 32                         -- the tray of hidden tiles while the tiles are unlocked
local arranging = false                   -- the tiles are unlocked (never saved)
-- TRADING card geometry by text size (Settings > Text size); 100 %: the
-- label/figure/note blocks put their note at -13-20, the trade rows start at
-- 84 and come every 19 px
local function trGeo()
  local Ts = M.Theme.Scaled
  local vy = -max(13, math.ceil(Ts(SZ_LABEL) * 1.15))
  local sy = vy - max(20, math.ceil(Ts(SZ_VALUE) * 1.15))
  local top = max(84, 32 - sy + math.ceil(Ts(SZ_LABEL) * 1.2) + 4)
  local pitch = max(19, math.ceil(Ts(SZ_ROW) * 1.55))
  return vy, sy, top, pitch
end

-- ===== small helpers ==========================================================
local function colorize(fs, rgb, a) fs:SetTextColor(rgb[1], rgb[2], rgb[3], a or 1) end
local function hex(rgb)
  return string.format("|cff%02x%02x%02x", floor(rgb[1] * 255 + 0.5), floor(rgb[2] * 255 + 0.5), floor(rgb[3] * 255 + 0.5))
end
local function mix(a, b, k)
  return { a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k, a[3] + (b[3] - a[3]) * k }
end
local function short(c) return M.MoneyShort and M.MoneyShort(c) or M.MoneyPlain(c) end
local function pickD() return (M.C and M.C.PICK_DELTA) or 0.15 end

-- "+12g" / "-3s"; zero reads "no change" (never "+0c"). plain = Latin-1 (tooltips)
local function signedMoney(c, compact, plain)
  c = floor((c or 0) + 0.5)
  if c == 0 then return "no change" end
  local body = compact and short(abs(c)) or M.MoneyPlain(abs(c))
  return ((c > 0) and "+" or (plain and "-" or MINUS)) .. body
end

-- "+38%" / "-43%"; under half a percent reads "0%" (never "-0%").
-- trunc: cut toward zero - next to a threshold the label never rounds past it
local function pct(d, plain, unsigned, trunc)
  local v = (d or 0) * 100
  if trunc then v = (v >= 0) and floor(v) or -floor(-v) end
  if abs(v) < 0.5 then return "0%" end
  local s = unsigned and string.format("%.0f%%", abs(v)) or string.format("%+.0f%%", v)
  if not plain then s = s:gsub("^%-", MINUS) end
  return s
end

local function itemIcon(key)
  local id = M.BaseID and M.BaseID(key)
  return (id and M.GetItemIcon and M.GetItemIcon(id)) or QMARK
end

local function setName(fs, key, fallback)
  if key then
    fs:SetText(M.ItemName(key) or fallback or "?")
    local qc = M.ItemQualityColor(key)
    fs:SetTextColor(qc.r, qc.g, qc.b)
  else
    fs:SetText(fallback or ""); colorize(fs, C.text)
  end
end

local function place(fr, x, y, w, hgt)
  fr:ClearAllPoints()
  fr:SetPoint("TOPLEFT", fr:GetParent(), "TOPLEFT", floor(x + 0.5), -floor(y + 0.5))
  fr:SetSize(max(1, floor(w + 0.5)), max(1, floor(hgt + 0.5)))
end

local function inScope(c)
  return c and not c.dead and ((not M.CharInScope) or M.CharInScope(c))
end

-- tooltip lines are game-font: Latin-1 only (no arrows, no math signs)
local function tipOpen(owner, title, rgb, anchor)
  local c = rgb or C.accent
  GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
  GameTooltip:SetMinimumWidth(240)
  GameTooltip:AddLine(title or "", c[1], c[2], c[3])
end
local function tipLine(text, rgb, wrap)
  local c = rgb or C.sub
  GameTooltip:AddLine(text, c[1], c[2], c[3], wrap and true or false)
end
local function tipKV(k, v, vrgb)
  local c = vrgb or C.text
  GameTooltip:AddDoubleLine(k, v, C.sub[1], C.sub[2], C.sub[3], c[1], c[2], c[3])
end
local function tipClose()
  GameTooltip:SetMinimumWidth(0)
  GameTooltip:Hide()
end
local function tipHelp(lines)
  for _, ln in ipairs(lines or {}) do
    if ln == "" then GameTooltip:AddLine(" ") else tipLine(ln, C.sub, true) end
  end
end

-- ===== model ==================================================================
-- items the living characters of this realm + faction hold (bags, bank, mail)
-- and the ids with an active or pending auction of their own
local function ownership()
  local hold, listed = {}, {}
  for ck, c in pairs((M.db and M.db.chars) or {}) do
    if inScope(c) then
      local name = c.name or ck:match("^(.-)%-") or ck
      -- by field name: an ipairs over a table built from the three caches ends
      -- at the first missing one (no bank visit = no mail either)
      for _, field in ipairs({ "bags", "bank", "mail" }) do
        local src = c[field]
        if type(src) == "table" then
          for id, q in pairs(src) do
            local nid = tonumber(id)
            if nid and type(q) == "number" and q > 0 then
              local e = hold[nid]
              if not e then e = { qty = 0, who = {} }; hold[nid] = e end
              e.qty = e.qty + q
              e.who[name] = (e.who[name] or 0) + q
            end
          end
        end
      end
      for _, field in ipairs({ "auctions", "pending" }) do
        local src = c[field]
        if type(src) == "table" then
          for id, a in pairs(src) do
            local nid = tonumber(id)
            -- a pending entry whose items are all back in the inbox is no listing
            local back = field == "pending" and type(a) == "table" and (a.inMail or 0) >= (a.qty or 0)
            if nid and not back then listed[nid] = true end
          end
        end
      end
    end
  end
  return hold, listed
end

-- row of the newest scan day - or a newer quick-scan row of the item (those
-- never move the newest scan day, Data.lua M.CommitQuick) - and its day
local function newestRec(key, lastDay)
  local s = M.GetSeries(key)
  if not (s and lastDay) then return nil end
  local today = M.GetScanDay()
  for d = today, math.max(lastDay + 1, today - 14), -1 do
    if s[d] then return s[d], d end
  end
  return s[lastDay], lastDay
end

-- price + timestamp in the newest scan, or a newer live price the AH showed
-- since (Data.lua) while it is listed
local function newestCur(key, lastDay)
  local rec, day = newestRec(key, lastDay)
  local cur, ts = rec and (rec.cur or rec.low), rec and rec.ts
  local lv = M.FreshLive and M.FreshLive(key, rec, day or lastDay)
  if lv and M.LiveListed(lv) then cur, ts = lv.p, lv.ts end
  return cur, ts
end

-- SELL: held, not listed, >= PICK_DELTA over Fair, listed in the newest scan,
-- enough history, a real market item. Suggested ask X = min(cur - 1c, Fair x
-- (1 + PICK_DELTA)); margin = (X x 0.95 - Fair) x min(qty, avgQty)
local function sellIdeas(hold, listed)
  local pd = pickD()
  local minDays = (M.C and M.C.MIN_DAYS) or 4
  local out = {}
  for id, e in pairs(hold) do
    if not listed[id] then
      local key = tostring(id)
      local series = M.GetSeries(key)
      if series and (not M.IsTradeable or M.IsTradeable(key) == true) then
        local m = M.Metrics(series, key)
        if m and m.fair and m.fair > 0 and m.cur and (m.days or 0) >= minDays
           and not (M.NotListed and M.NotListed(m)) and (m.cur / m.fair - 1) >= pd then
          local x = min(m.cur - 1, floor(m.fair * (1 + pd)))
          if x > m.fair then
            local units = min(e.qty, max(1, floor((m.avgQty or e.qty) + 0.5)))
            out[#out + 1] = { kind = "sell", key = key, qty = e.qty, who = e.who, m = m, ask = x,
                              prem = m.cur / m.fair - 1, margin = (x * CUT - m.fair) * units }
          end
        end
      end
    end
  end
  table.sort(out, function(a, b)
    if a.margin ~= b.margin then return a.margin > b.margin end
    return a.key < b.key
  end)
  return out
end

-- BUY: watchlist items and the market's own picks clearly under Fair today.
-- Picks you do not watch must be liquid (Fast / Steady) and within 60% (a lone
-- lowball listing is not a market); beyond 60% only one unit counts. Every
-- margin is weighted by how fast the item moves, so a slow 700g gear piece
-- does not outrank a steady mat flip; what costs more than all your gold is out
local LIQ_W = { Fast = 1, Steady = 0.75, Slow = 0.4, Illiquid = 0.15 }
local function buyIdeas(wlist, lastDay, money)
  local pd = pickD()
  local out, seen = {}, {}
  local function add(key, m, watched)
    local id = (M.BaseID and M.BaseID(key)) or key
    if seen[id] or not (m and m.fair and m.fair > 0 and m.cur and m.delta) then return end
    if m.delta > -pd or (M.NotListed and M.NotListed(m)) then return end
    if not watched and (not (m.liqLabel == "Fast" or m.liqLabel == "Steady") or m.delta < -0.60) then return end
    if money and money > 0 and m.cur > money then return end
    local unit = m.fair * CUT - m.cur
    if unit <= 0 then return end
    seen[id] = true
    local units = (m.delta < -0.60) and 1 or min(20, max(1, floor((m.avgQty or 1) + 0.5)))
    out[#out + 1] = { kind = "buy", key = key, m = m, unit = unit, new = not watched,
                      margin = unit * units * (LIQ_W[m.liqLabel or ""] or 0.4) }
  end
  for _, e in ipairs(wlist) do add(e.key, e.m, true) end
  local buys, _, lastPick = M.TopPicks()
  for _, rec in ipairs(buys or {}) do
    local s = M.GetSeries(rec.key)
    add(rec.key, s and M.Metrics(s, rec.key), M.IsWatched and M.IsWatched(rec.key))
  end
  for i, e in ipairs((M.RankAll and M.RankAll()) or {}) do
    if #out >= 12 or i > 300 then break end
    if e.m and lastPick and e.m.lastDay == lastPick then add(e.key, e.m, M.IsWatched and M.IsWatched(e.key)) end
  end
  table.sort(out, function(a, b)
    if a.margin ~= b.margin then return a.margin > b.margin end
    return a.key < b.key
  end)
  return out
end

-- price alerts: fresh hits, stale hits ("past limit"), distance of the rest
local function alertState(realm, lastDay, now)
  local hits, rest, armed = {}, {}, 0
  local al = M.db and M.db.alerts and M.db.alerts[realm]
  for key, a in pairs(al or {}) do
    if type(a) == "table" and (a.below or a.above) then
      local cur = newestCur(key, lastDay)
      local e = { kind = "alert", key = key, below = a.below, above = a.above, cur = cur, listed = cur ~= nil }
      local fired = (a.bFired and "below") or (a.aFired and "above") or nil
      if fired then
        local ts = (fired == "below") and a.bTs or a.aTs
        e.side, e.limit = fired, (fired == "below") and a.below or a.above
        if ts and (now - ts) <= HIT_FRESH then
          e.hit, e.ts = true, ts
          hits[#hits + 1] = e
        else
          e.past = true
          rest[#rest + 1] = e
        end
      else
        armed = armed + 1
        if cur and cur > 0 then
          local db = a.below and (cur / a.below - 1) or math.huge
          local da = a.above and (1 - cur / a.above) or math.huge
          if db <= da then e.dist, e.side, e.limit = db, "below", a.below
          else e.dist, e.side, e.limit = da, "above", a.above end
          rest[#rest + 1] = e
        end
      end
    end
  end
  table.sort(hits, function(x, y)
    if (x.ts or 0) ~= (y.ts or 0) then return (x.ts or 0) > (y.ts or 0) end
    return x.key < y.key
  end)
  table.sort(rest, function(x, y)
    if (x.past and true or false) ~= (y.past and true or false) then return x.past and true or false end
    if (x.dist or 0) ~= (y.dist or 0) then return (x.dist or 0) < (y.dist or 0) end
    return x.key < y.key
  end)
  return hits, rest, armed
end

-- UNDERCUT: your live listing asks more than the cheapest in a NEWER scan.
-- Listings older than the longest auction run (24h; 48h on TBC Anniversary)
-- have sold or expired already. all = every lower price (the pop-up), not only
-- those worth a line here; a cheaper listing of your own is no undercut there
local function undercuts(lastDay, now, all)
  local maxAge = ((M.CLIENT_FLAVOR == "tbc") and 48 or 24) * 3600
  local out, byKey = {}, {}
  for ck, c in pairs((M.db and M.db.chars) or {}) do
    if inScope(c) and type(c.auctions) == "table" and c.auctionsTs and (now - c.auctionsTs) <= maxAge then
      for id, a in pairs(c.auctions) do
        local ask
        for u in pairs(a.lv or {}) do if not ask or u < ask then ask = u end end
        if not ask and (a.qty or 0) > 0 then ask = floor((a.gold or 0) / a.qty) end
        local key = tostring(id)
        local cur, curTs = newestCur(key, lastDay)
        local units = ask and ((a.lv and a.lv[ask]) or a.qty or 1) or 0
        -- a newer scan, a cheaper ask, and enough at stake to be worth a repost
        if ask and cur and curTs and curTs > c.auctionsTs and cur < ask
             and (all or ((ask - cur) * units >= 1000 and ask * units >= 10000)) then
          local e = byKey[key]
          if not e or (ask - cur) * units > e.margin then
            e = { kind = "undercut", key = key, ask = ask, cur = cur, units = units, seenH = (now - c.auctionsTs) / 3600,
                  who = c.name or ck:match("^(.-)%-") or ck, margin = (ask - cur) * units }
            if not byKey[key] then out[#out + 1] = e end
            byKey[key] = e
          end
        end
      end
    end
  end
  for i, e in ipairs(out) do out[i] = byKey[e.key] end
  if all then
    local mine = {}
    for _, c in pairs((M.db and M.db.chars) or {}) do
      if inScope(c) and type(c.auctions) == "table" and c.auctionsTs and (now - c.auctionsTs) <= maxAge then
        for id, a in pairs(c.auctions) do
          for u in pairs(a.lv or {}) do mine[tostring(id) .. ":" .. u] = true end
        end
      end
    end
    for i = #out, 1, -1 do
      if mine[out[i].key .. ":" .. out[i].cur] then table.remove(out, i) end
    end
  end
  table.sort(out, function(a, b)
    if a.margin ~= b.margin then return a.margin > b.margin end
    return a.key < b.key
  end)
  return out
end

-- the latest sales and buys, one line per (day, kind, item); auctions that
-- came back are counted in SELL-THROUGH already
local KIND = { sold = true, bought = true }
local function latestTrades(realm, n, perDay)
  local log = (M.TradeLog and M.TradeLog(realm, 2000)) or {}
  local out, byKey = {}, {}
  for i = 1, #log do
    local e = log[i]
    if KIND[e.kind] then
      local gk = e.kind .. "|" .. (perDay and (e.day or 0) or "") .. "|" .. tostring(e.id or e.name)
      local g = byKey[gk]
      local amt = (e.kind == "sold") and (e.net or e.gross or 0) or (e.gross or 0)
      if g then
        g.count = g.count + (e.count or 1); g.amt = g.amt + amt
      elseif #out < n then
        g = { kind = e.kind, day = e.day, id = e.id, name = e.name, count = e.count or 1, amt = amt, n = #out }
        byKey[gk] = g
        out[#out + 1] = g
      end
    end
  end
  -- with their dates shown the days stand in order (the log goes by the mail)
  if perDay then
    table.sort(out, function(a, b)
      local da, db = a.day or 0, b.day or 0
      if da ~= db then return da > db end
      return a.n < b.n
    end)
  end
  return out
end

function M.HomeModel(opts)
  opts = opts or {}
  local realm, today = M.RealmKey(), M.GetScanDay()
  local lastDay = M.LastScanDay and M.LastScanDay(realm) or -1
  local now = time()
  local nw = M.NetWorth and M.NetWorth()
  local hist = (M.NWHist and M.NWHist()) or {}
  local mo = { realm = realm, today = today, lastDay = lastDay, now = now, nw = nw }

  -- one reference day for the hero pill, the attribution and TRADING
  local at
  if nw and M.WorthAttribution then at = M.WorthAttribution(nw, today - 7) end
  local ref = at and at.refDay
  -- a reference of today (first day of a new install) compares nothing
  if ref and ref >= today then ref, at = nil, nil end
  if not ref then
    for day, s in pairs(hist) do
      if type(s) == "table" and s.t and day <= today - 7 and (not ref or day > ref) then ref = day end
    end
  end
  local prevDay
  for day, s in pairs(hist) do
    if type(s) == "table" and s.t and day < today and (not prevDay or day > prevDay) then prevDay = day end
  end
  local nChars, top = 0, nil
  for ck, info in pairs((nw and nw.chars) or {}) do
    nChars = nChars + 1
    if M.CharDeltaSince then
      local d, refDay = M.CharDeltaSince(ck, info.total)   -- direct call: keep both returns
      if d and refDay and d ~= 0 and (not top or abs(d) > abs(top.d)) then top = { name = info.name or ck, d = d } end
    end
  end
  mo.hero = { total = (nw and nw.total) or 0, prevDay = prevDay, prev = prevDay and hist[prevDay].t,
              ref = ref, refT = ref and hist[ref] and hist[ref].t, at = at, chars = nChars, top = top,
              grave = nw and nw.graveTotal or 0 }

  -- trading over the same window as the hero; without a reference snapshot
  -- (a young install) the last 7 calendar days. Sell-through as the Trades tab
  -- shows it - unless its snapshot is from today or yesterday, then the plain
  -- window (an afterDay of today would drop today's own sales)
  local sm, smDays
  if M.TradeSummary then
    if ref then sm, smDays = M.TradeSummary(realm, nil, ref), today - ref
    else sm, smDays = M.TradeSummary(realm, 6), 7 end
  end
  local win = (M.C and M.C.SELL_WINDOW) or 60
  local ref60
  if nw and M.HoldingsDelta then
    local _, r60 = M.HoldingsDelta(nw, win)
    ref60 = r60
  end
  if ref60 and ref60 >= today - 1 then ref60 = nil end
  local s60 = M.TradeSummary and M.TradeSummary(realm, win, ref60)
  local okN = s60 and (s60.sold + s60.ret) >= ((M.C and M.C.SELL_MIN_N) or 3)
  mo.trading = { sm = sm, days = smDays or 7, s60 = s60, s60days = ref60 and (today - ref60) or win,
                 rate = okN and s60.sellThrough or nil, trades = latestTrades(realm, opts.trades or 3, opts.tradeDays ~= false) }

  -- watchlist + ownership; "to sell" on the map = exactly the SELL filter
  local hold, listed = ownership()
  mo.hold, mo.listed = hold, listed
  local sells = sellIdeas(hold, listed)
  local sellKey = {}
  for _, e in ipairs(sells) do sellKey[e.key] = true end
  local wlist = (M.RankWatch and M.RankWatch()) or {}
  mo.wlist = wlist
  local pd = pickD()
  local items, cheap, toSell, notListed = {}, 0, 0, 0
  local seenKey = {}
  local function addItem(key, m, unwatched)
    local isL = m and m.delta and not (M.NotListed and M.NotListed(m))
    local d = isL and m.delta or nil
    local id = M.BaseID and M.BaseID(key)
    local owned = sellKey[tostring(id or key)] and true or false
    if d and d <= -pd then cheap = cheap + 1 elseif d and d >= pd and owned then toSell = toSell + 1 end
    if not d then notListed = notListed + 1 end
    items[#items + 1] = { key = key, d = d, owned = owned, m = m, unwatched = unwatched }
    seenKey[key] = true
  end
  for _, e in ipairs(wlist) do addItem(e.key, e.m) end
  for key in pairs(opts.unwatched or {}) do
    if not seenKey[key] then
      local s = M.GetSeries(key)
      addItem(key, s and M.Metrics(s, key), true)
    end
  end
  mo.map = { items = items, cheap = cheap, toSell = toSell, notListed = notListed }

  -- next moves
  local hits, rest, armed = alertState(realm, lastDay, now)
  local uc = undercuts(lastDay, now)
  local buys = buyIdeas(wlist, lastDay, nw and nw.money)
  local rows = opts.rows or 6
  -- tier sizes: the base 6 rows hold 2 + 2 + 3/3 + 2; a taller card lets
  -- the trade ideas and the alert tail grow with it
  local capT = max(3, floor(rows * 0.4))
  local capN = max(2, floor(rows * 0.2))
  local list = {}
  for i = 1, min(2, #hits) do list[#list + 1] = hits[i] end
  for i = 1, min(2, #uc) do if #list < rows then list[#list + 1] = uc[i] end end
  local trade, si, bi = {}, 1, 1
  while (si <= min(capT, #sells) or bi <= min(capT, #buys)) do
    local s, b = (si <= capT) and sells[si] or nil, (bi <= capT) and buys[bi] or nil
    if s and (not b or s.margin >= b.margin) then trade[#trade + 1] = s; si = si + 1
    elseif b then trade[#trade + 1] = b; bi = bi + 1 else break end
  end
  local tailN = min(capN, #rest)
  for _, e in ipairs(trade) do if #list < rows - tailN then list[#list + 1] = e end end
  for i = 1, tailN do if #list < rows then list[#list + 1] = rest[i] end end
  -- leftover room after a short alert list: more trade ideas
  for _, e in ipairs(trade) do
    if #list >= rows then break end
    local dup = false
    for _, x in ipairs(list) do if x == e then dup = true break end end
    if not dup then list[#list + 1] = e end
  end
  local collect, collectWho = 0, {}
  for ck, c in pairs((M.db and M.db.chars) or {}) do
    if inScope(c) and (c.mailGold or 0) >= 10000 then
      collect = collect + c.mailGold
      collectWho[#collectWho + 1] = { name = c.name or ck:match("^(.-)%-") or ck, g = c.mailGold }
    end
  end
  table.sort(collectWho, function(a, b)
    if a.g ~= b.g then return a.g > b.g end
    return a.name < b.name
  end)
  local stale = (lastDay and lastDay >= 0 and today - lastDay >= 2) and (today - lastDay) or nil
  mo.moves = { list = list, hits = hits, rest = rest, armed = armed, extraHits = max(0, #hits - 2),
               undercuts = uc, sells = sells, buys = buys, stale = stale, noScan = (not lastDay or lastDay < 0) }
  -- buy ideas wait for the whole-archive analysis: until its first result the
  -- card keeps its loading layer (Loading.lua) instead of a half list
  mo.moves.pending = (M.TopPicks and select(4, M.TopPicks())) and true or nil
  mo.hero.mail, mo.hero.mailWho = collect, collectWho
  return mo
end

-- ===== card ===================================================================
-- flat surface, a faint three-step sheen on top, a colour square + caps
-- title, optional context after the title, the "tab >" jump on the right.
-- The whole card opens its tab; hovering the title explains the numbers.
local function newCard(h, key, title, colorKey, opts)
  opts = opts or {}
  local c = T.Surface(h.panel, "bg1", "border")
  for i, a in ipairs(T.LOOK.sheen and { 0.020, 0.013, 0.007 } or {}) do
    local sh = c:CreateTexture(nil, "BACKGROUND", nil, 2)
    sh:SetColorTexture(1, 1, 1, a)
    sh:SetPoint("TOPLEFT", 1, -1 - (i - 1) * 8); sh:SetPoint("TOPRIGHT", -1, -1 - (i - 1) * 8); sh:SetHeight(8)
  end
  local rgb = C[colorKey] or C.accent
  local dot = c:CreateTexture(nil, "ARTWORK")
  dot:SetColorTexture(rgb[1], rgb[2], rgb[3], 1)
  dot:SetSize(6, 6); dot:SetPoint("TOPLEFT", PAD, -13)
  local t = T.Text(c, SZ_LABEL, "sub", T.FONT_MED)
  t:SetPoint("LEFT", dot, "RIGHT", 6, 0); t:SetText(title)
  c.title, c.dot = t, dot
  c.ctx = T.Text(c, SZ_LABEL, "muted")
  c.ctx:SetPoint("LEFT", t, "RIGHT", 10, 0)
  if opts.tab then
    local b = CreateFrame("Button", nil, c)
    b:SetAllPoints(); b:SetFrameLevel(c:GetFrameLevel() + 1)
    local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.012)
    b:SetScript("OnClick", function()
      if arranging then return end
      if opts.click then opts.click() elseif M.TAB[opts.tab] then M.SelectTab(M.TAB[opts.tab]) end
    end)
    c.btn = b
    local go = T.Text(c, SZ_LABEL, "muted")
    go:SetPoint("TOPRIGHT", -PAD, -11); go:SetJustifyH("RIGHT")
    go:SetText((opts.go or opts.tab:lower()) .. ARROW)
    T.Dense(go)
    c.go = go
  end
  -- the explanation lives on the title row, above the card's click button
  local hz = CreateFrame("Frame", nil, c)
  hz:SetPoint("TOPLEFT", c, "TOPLEFT", 4, -4)
  hz:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", 6, -5)
  hz:SetFrameLevel(c:GetFrameLevel() + 6)
  hz:EnableMouse(true)
  hz:SetScript("OnEnter", function(self)
    tipOpen(self, opts.help and opts.help[1] or title, C.accent, "ANCHOR_CURSOR")
    tipHelp(opts.help and opts.help[2])
    if opts.helpFn then opts.helpFn() end
    GameTooltip:Show()
  end)
  hz:SetScript("OnLeave", tipClose)
  -- right-click: the tile's menu (Arrange tiles, widths, Hide tile); a tile
  -- without a card-wide button opens its tab from the title row
  hz:SetScript("OnMouseUp", function(_, mouse)
    if mouse == "RightButton" then
      if M.TileMenu then M.TileMenu(key) end
    elseif opts.jump and not arranging then
      opts.jump()
    end
  end)
  c.helpZone = hz
  h.cards[key] = c
  return c
end

-- small tinted label ("today +9g", "SELL"); returns its width
local function newPill(parent)
  local p = CreateFrame("Frame", nil, parent)
  p:SetHeight(18)
  p.bg = p:CreateTexture(nil, "BACKGROUND"); p.bg:SetAllPoints()
  p.fs = T.Text(p, SZ_LABEL, "text", T.FONT_MED); p.fs:SetPoint("CENTER", 0, 0)
  function p:Set(text, rgb, fixedW, alpha)
    self.fs:SetText(text or ""); colorize(self.fs, rgb)
    self.bg:SetColorTexture(rgb[1], rgb[2], rgb[3], alpha or 0.15)
    local w = fixedW or floor(self.fs:GetStringWidth() + 14.5)
    self:SetWidth(w)
    return w
  end
  return p
end

-- item buttons: hover = tooltip, click = chart, right-click = the item menu
-- (with watch / unwatch), the configurable Alt/Shift shortcuts first (as
-- everywhere in Midas)
local function itemClick(self, mouse)
  local key = self.key
  if not key or arranging then return end
  if M.ModPostDown and M.ModPostDown(mouse) then M.PostItemStats(key); return end
  if M.ModSearchDown and M.ModSearchDown(mouse) then M.ItemShiftAction(key); return end
  if mouse == "RightButton" then
    if M.HideTip then M.HideTip() end
    tipClose()
    if M.ItemMenu then M.ItemMenu(key) end
  elseif M.Go then
    M.Go("chart", key)
  end
end
local function wireItem(b, tipFn)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetScript("OnEnter", function(self)
    if not self.key then return end
    if tipFn then tipFn(self) elseif M.ShowItemTip then M.ShowItemTip(self.key, true) end
  end)
  b:SetScript("OnLeave", function(self)
    if M.HideTip then M.HideTip() end
    tipClose()
    if self.onLeave then self.onLeave(self) end
  end)
  b:SetScript("OnClick", itemClick)
  local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.06)
end

-- a clickable text strip (attribution line, footer chips)
local function linkText(parent, size, colorKey)
  local fs = T.Text(parent, size or SZ_LABEL, colorKey or "sub")
  local b = CreateFrame("Button", nil, parent)
  b:SetFrameLevel(parent:GetFrameLevel() + 5)
  b:SetAllPoints(fs)
  b:SetScript("OnLeave", tipClose)
  fs.btn = b
  return fs
end

-- ===== tiles ==================================================================
-- M.RegisterTile(desc) -> true | nil, err. desc:
--   id        string, once
--   title     the card title (caps)
--   module    "core" or the id of the module the tile belongs to; a stopped
--             module's tile leaves the page (its place is kept)
--   colorKey  the title dot (theme colour key)
--   sizes     the widths it allows: a list of 1 (S), 2 (M), 3 (L)
--   high      true: also 2x2 (code 4) and 2x3 (code 5), its widths M and L
--             over two rows
--   size      its size without a saved layout; tall = true: a tall row
--   on        on the page without a saved layout
--   tab, go   the card opens that tab ("go ›" names it); click = own action
--   jump      the title row opens it instead (no card-wide button)
--   origin    where it comes from (Settings, the unlocked tile)
--   order     its place without a saved layout (lower first)
--   build(card, h)               once, the first time it is shown
--   refresh(card, w, h, model)   every fill, with the card's own size
--   help, helpFn                 the title row's explanation
--   safe      its callbacks trap their own errors (module tiles)
-- The callbacks of a module's tile run through the module (M.ModuleCall).
local tileDefs, tileSeq = {}, 0
local CORE_TILES = { "hero", "trading", "map", "moves" }
-- a size is a code: 1-3 the widths S, M, L; 4 and 5 are M and L two rows high
local NSIZE = 5
local SPAN, HIGH = { 1, 2, 3, 2, 3 }, { 1, 1, 1, 2, 2 }
local SIZE_LABEL = { "S", "M", "L", "2x2", "2x3" }
local SIZE_WORD = { "small", "medium", "large", "medium, two rows high", "large, two rows high" }
local relayout   -- marks the page for a new layout and fills it when it shows (below)

function M.RegisterTile(desc)
  if type(desc) ~= "table" then return nil, "desc" end
  local id = desc.id
  if type(id) ~= "string" or id == "" then return nil, "id" end
  if tileDefs[id] then return nil, "duplicate" end
  local module = desc.module or "core"
  if type(module) ~= "string" or module == "" then return nil, "module" end
  if type(desc.title) ~= "string" then return nil, "title" end
  if type(desc.build) ~= "function" then return nil, "build" end
  if desc.refresh ~= nil and type(desc.refresh) ~= "function" then return nil, "refresh" end
  local sizes, first = {}, nil
  for _, n in ipairs(type(desc.sizes) == "table" and desc.sizes or { 1, 2, 3 }) do
    if n == 1 or n == 2 or n == 3 then sizes[n] = true end
  end
  for n = 1, 3 do if sizes[n] and not first then first = n end end
  if not first then return nil, "sizes" end
  if desc.high == true then sizes[4], sizes[5] = sizes[2], sizes[3] end
  local size = desc.size
  if size ~= nil and not sizes[size] then return nil, "size" end
  tileSeq = tileSeq + 1
  tileDefs[id] = {
    id = id, title = desc.title, module = module, colorKey = desc.colorKey or "accent",
    sizes = sizes, size = size or first, tall = desc.tall == true, on = desc.on == true,
    tab = desc.tab, go = desc.go, click = desc.click, jump = desc.jump, help = desc.help, helpFn = desc.helpFn,
    origin = type(desc.origin) == "string" and desc.origin or nil,
    order = tonumber(desc.order) or (1000 + tileSeq), seq = tileSeq,
    build = desc.build, refresh = desc.refresh, safe = desc.safe == true,
  }
  if relayout then relayout() end
  return true
end

local function conf() return M.db and M.db.config end

-- a tile counts while its module runs (core always)
local function avail(def)
  if def.module == "core" then return true end
  local hd = M.Module and M.Module(def.module)
  return hd ~= nil and not hd.disabled
end

-- the saved layout, cleaned: { order, size, on } or nil (none, or not one we
-- read). On disk `size` stays a width and `high` names the tiles over two rows:
-- a Midas that does not know them reads the width alone.
local function readStore()
  local c = conf()
  local t = c and c.homeTiles
  if type(t) ~= "table" or t.v ~= 1 then return nil end
  local order, seen, size, on = {}, {}, {}, {}
  if type(t.order) == "table" then
    for _, id in ipairs(t.order) do
      if type(id) == "string" and id ~= "" and not seen[id] then seen[id] = true; order[#order + 1] = id end
    end
  end
  if type(t.size) == "table" then
    -- a width is 1, 2 or 3, for any id (also one nothing registered now);
    -- anything else is dropped here and so never written back
    for id, n in pairs(t.size) do
      if type(id) == "string" and type(n) == "number" and (n == 1 or n == 2 or n == 3) then size[id] = n end
    end
  end
  if type(t.high) == "table" then
    for id, v in pairs(t.high) do
      if v == true and size[id] and size[id] > 1 then size[id] = size[id] + 2 end
    end
  end
  if type(t.on) == "table" then
    for id, v in pairs(t.on) do
      if type(id) == "string" and type(v) == "boolean" then on[id] = v end
    end
  end
  return { order = order, size = size, on = on }
end

local function byOrder()
  local list = {}
  for _, def in pairs(tileDefs) do list[#list + 1] = def end
  table.sort(list, function(a, b)
    if a.order ~= b.order then return a.order < b.order end
    return a.seq < b.seq
  end)
  return list
end

-- every tile that counts, in its order: { id, def, on, size, tall } (fresh
-- tables); the saved order first, tiles it does not name after it in their
-- own order; an id the store names but nothing registered is skipped
local function arrange()
  local st = readStore()
  local list, used = {}, {}
  local function add(id)
    local def = tileDefs[id]
    if not def or used[id] or not avail(def) then return end
    used[id] = true
    local size = st and st.size[id]
    if size and size > 3 and not def.sizes[size] then size = SPAN[size] end
    if not (size and def.sizes[size]) then size = def.size end   -- a width it does not allow: its own
    local on = def.on
    if st and st.on[id] ~= nil then on = st.on[id] end
    list[#list + 1] = { id = id, def = def, on = on, size = size, tall = def.tall }
  end
  if st then for _, id in ipairs(st.order) do add(id) end end
  for _, def in ipairs(byOrder()) do add(def.id) end
  return list, st
end

-- order, switch and size of every tile (a hidden tile keeps its size too)
local function sigOf(list)
  local p = {}
  for i, e in ipairs(list) do p[i] = e.id .. "=" .. (e.on and "+" or "-") .. e.size end
  return table.concat(p, ",")
end

-- a list written as the saved layout; ids the store names that do not count
-- now (unknown, a stopped module) stay behind the id they followed, with
-- their width and switch
local function save(list)
  local c = conf()
  if not c then return false end
  local old = readStore()
  local known = {}
  for _, e in ipairs(list) do known[e.id] = true end
  local after, lead = {}, {}
  if old then
    local prev
    for _, id in ipairs(old.order) do
      if known[id] then prev = id
      elseif prev then after[prev] = after[prev] or {}; table.insert(after[prev], id)
      else lead[#lead + 1] = id end
    end
  end
  local order, size, on = {}, {}, {}
  for _, id in ipairs(lead) do order[#order + 1] = id end
  for _, e in ipairs(list) do
    order[#order + 1] = e.id
    size[e.id], on[e.id] = e.size, e.on and true or false
    for _, id in ipairs(after[e.id] or {}) do order[#order + 1] = id end
  end
  if old then
    for _, id in ipairs(order) do
      if not known[id] then size[id], on[id] = old.size[id], old.on[id] end
    end
  end
  local high
  for id, n in pairs(size) do
    if n > 3 then high = high or {}; high[id] = true end
  end
  for id in pairs(high or {}) do size[id] = SPAN[size[id]] end
  c.homeTiles = { v = 1, order = order, size = size, on = on, high = high }
  return true
end

-- saved (and announced) only when the page really changes
local function change(list)
  if sigOf(list) == sigOf((arrange())) then return false end
  if not save(list) then return false end
  M.Fire("CONFIG_CHANGED", "homeTiles")
  return true
end

local function find(list, id)
  for i, e in ipairs(list) do if e.id == id then return i, e end end
end

local function originOf(def)
  if def.origin then return def.origin end
  return (def.module == "core") and "Built in" or def.module
end

-- M.TileLayout() -> { { id, title, on, size, sizes = { n, ... }, tall, module, origin }, ... } in order
function M.TileLayout()
  local out = {}
  for i, e in ipairs((arrange())) do
    local sz = {}
    for n = 1, NSIZE do if e.def.sizes[n] then sz[#sz + 1] = n end end
    out[i] = { id = e.id, title = e.def.title, on = e.on, size = e.size, sizes = sz, tall = e.tall,
               module = e.def.module, origin = originOf(e.def) }
  end
  return out
end

-- the layout as one text (Settings; equal texts = the same page)
function M.TilesSig() return sigOf((arrange())) end

-- M.TileMove(id, before, show) -> changed: the tile in front of `before`, or
-- (before = nil) right behind the last tile on the page; show = it comes onto
-- the page too. On itself or on its own place nothing changes.
function M.TileMove(id, before, show)
  if before ~= nil and before == id then return false end
  local list = arrange()
  local i, e = find(list, id)
  if not i then return false end
  table.remove(list, i)
  local at
  if before ~= nil then
    at = find(list, before)
    if not at then return false end
  else
    at = 1
    for k, x in ipairs(list) do if x.on then at = k + 1 end end
  end
  table.insert(list, at, e)
  if show then e.on = true end
  return change(list)
end

-- one place up (-1) or down (1) in the whole list (Settings)
function M.TileStep(id, dir)
  local list = arrange()
  local i = find(list, id)
  local j = i and i + ((dir or 0) < 0 and -1 or 1)
  if not (i and list[j]) then return false end
  list[i], list[j] = list[j], list[i]
  return change(list)
end

function M.TileSetSize(id, n)
  local list = arrange()
  local _, e = find(list, id)
  if not (e and e.def.sizes[n]) then return false end
  e.size = n
  return change(list)
end

function M.TileSetOn(id, on)
  local list = arrange()
  local _, e = find(list, id)
  if not e then return false end
  e.on = on and true or false
  return change(list)
end

-- the page of a fresh install; false when it is that already
function M.TilesReset()
  local c = conf()
  if not (c and c.homeTiles ~= nil) then return false end
  c.homeTiles = nil
  M.Fire("CONFIG_CHANGED", "homeTiles")
  return true
end

function M.TilesUnlocked() return arranging end

-- the shown tiles in rows: { { tall, high, [k] = { e, u } }, ... } (u = first
-- unit). Each tile takes the first free place behind the one before it; a tile
-- over two rows stands in its upper row and marks both as high, so the tiles
-- after it fill the room beside it row by row.
local function flow(list)
  local rows, taken, r, u = {}, {}, 1, 0
  local function free(n, hi)
    for k = r, r + hi - 1 do
      for x = u, u + n - 1 do if taken[k] and taken[k][x] then return false end end
    end
    return true
  end
  for _, e in ipairs(list) do
    if e.on then
      local n, hi = SPAN[e.size], HIGH[e.size]
      while u + n > 3 or not free(n, hi) do
        u = u + 1
        if u + n > 3 then r, u = r + 1, 0 end
      end
      for k = r, r + hi - 1 do
        rows[k] = rows[k] or { tall = false, high = false }
        taken[k] = taken[k] or {}
        for x = u, u + n - 1 do taken[k][x] = true end
        if hi > 1 then rows[k].high = true end
      end
      rows[r][#rows[r] + 1] = { e = e, u = u }
      if e.tall and hi == 1 then rows[r].tall = true end
      u = u + n
    end
  end
  return rows
end

-- the right-click menu of a tile (title row; a chip in the tray)
function M.TileMenu(id)
  local _, e = find((arrange()), id)
  local rows = { { label = "Arrange tiles", on = arranging, fn = function() M.TilesUnlock(not arranging) end } }
  if e then
    for n = 1, NSIZE do
      if e.def.sizes[n] then
        rows[#rows + 1] = { label = (n > 3 and "Size " or "Width ") .. SIZE_LABEL[n] .. " (" .. SIZE_WORD[n] .. ")", on = e.on and e.size == n,
          fn = function() M.TileSetSize(id, n) end }
      end
    end
    if e.on then rows[#rows + 1] = { label = "Hide tile", fn = function() M.TileSetOn(id, false) end }
    else rows[#rows + 1] = { label = "Show on Start", fn = function() M.TileMove(id, nil, true) end } end
  end
  if M.ActionMenu then return M.ActionMenu(e and e.def.title or "Tiles", rows) end
end

-- ===== build ==================================================================
local HELP = {
  hero = { "Net worth", {
    "Gold + item value (Fair) + active auctions (valued at their chance to sell) of your living characters on this realm and faction.",
    "today / 7 days: change against the newest daily snapshot before today and the snapshot a week back. The line under them splits the week into market moves, stock bought or sold, and gold - click it for the item list.",
    "The bar shows what the total is made of (colours as in the Net Worth tab)." } },
  trading = { "Trading", {
    "NET P/L: your logged trades over the same week as the net-worth change - sales after the AH cut minus AH buys, exactly as the Trades tab counts it.",
    "SELL-THROUGH: share of your auctions that sold rather than came back over the last " .. ((M.C and M.C.SELL_WINDOW) or 60) .. " days.",
    "Below: your latest trades, one line per item and day." } },
  map = { "Watchlist map", {
    "Every watched item as a tile, cheapest first: green = under Fair, red = over Fair, the stronger the further. A gold dot marks what you hold and could sell now (the SELL ideas of Next moves).",
    "Plain tiles sit within 15% of Fair; dimmed tiles have no listing in the newest scan.",
    "Hover for the item, click for its chart, right-click for the item menu (it removes the item from the watchlist too)." } },
  moves = { "Next moves", {
    "Most urgent first: price alerts that fired in the last 24 hours, your listings that a newer scan undercuts, then SELL and BUY ideas by the gold they move, then alerts close to their limit.",
    "SELL: things you hold (bags, bank, mail - not listed yet) that trade at least 15% over Fair; list at or under the shown price. BUY: watched items, or liquid market picks marked new, at least 15% under Fair.",
    "Bound BoE items cannot be told apart in the bag cache - skip those." } },
}

-- ===== Classic start page ====================================================
-- The 1.2.19 start page, one switch away: the segment in the window header
-- (Start tab only) sets config.homeView = "classic". Its code is kept as it
-- was, on its own root frame next to the dashboard's.
local buildClassic, refreshClassic
do
  local TAB = M.TAB
  local function cell(parent, x, y, w, just, size, colorKey, variant)
    local fs = T.Text(parent, size or T.SIZE.body, colorKey, variant)
    fs:SetPoint("TOPLEFT", x, y); fs:SetWidth(w); fs:SetJustifyH(just or "LEFT")
    return fs
  end
  local function extraH(panel)
    local hh = panel and panel:GetHeight()
    return math.max(0, math.floor((hh or 426) - 426))
  end
  local function ShowItemTip(key) if M.ShowItemTip then M.ShowItemTip(key, true) end end
  local function HideTip() if M.HideTip then M.HideTip() end end
  local function GoChart(key)
    if not key then return end
    if M.Go then M.Go("chart", key) else M.SetChartKey(key); M.SelectTab(TAB.Charts) end
  end

  -- The account at a glance, in three rows: net-worth hero + MARKET TODAY (the
  -- best buy/sell signals - today's picks merged with the archive-wide
  -- opportunity ranking), the WATCHLIST across the full width (the focus), and
  -- the biggest character movers + your trading highlights. Item rows behave
  -- like everywhere else: hover = tooltip, left-click = chart, right-click = watch.
  local HOME_ROWH = 17

  local function homeCard(panel, titleText, rgb, tabName, clickFn, goText)
    local card = T.Surface(panel, "bg1", "border")
    local head = T.Text(card, T.SIZE.small, nil, T.FONT_MED)
    head:SetPoint("TOPLEFT", 12, -10); head:SetText(titleText); colorize(head, rgb or C.sub)
    local ur = rgb or C.sub
    local ul = card:CreateTexture(nil, "ARTWORK")
    ul:SetColorTexture(ur[1], ur[2], ur[3], 0.45)
    ul:SetHeight(2); ul:SetPoint("TOPLEFT", 12, -26); ul:SetWidth(head:GetStringWidth() + 2)
    T.OnFontScale(function() ul:SetWidth(head:GetStringWidth() + 2) end)
    card.head = head
    if tabName then
      local b = CreateFrame("Button", nil, card)
      b:SetAllPoints(); b:SetFrameLevel(card:GetFrameLevel() + 1)
      local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.02)
      b:SetScript("OnClick", function()
        if clickFn then clickFn() elseif TAB[tabName] then M.SelectTab(TAB[tabName]) end
      end)
      local go = T.Text(card, T.SIZE.tiny, "muted")
      go:SetPoint("TOPRIGHT", -12, -11); go:SetText((goText or tabName:lower()) .. " \226\134\146")
    end
    return card
  end

  local function wireItemBtn(b)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnEnter", function() if b.key then ShowItemTip(b.key) end end)
    b:SetScript("OnLeave", HideTip)
    b:SetScript("OnClick", function(_, mouse)
      if not b.key then return end
      if M.ModPostDown(mouse) then M.PostItemStats(b.key); return end
      if M.ModSearchDown(mouse) then M.ItemShiftAction(b.key); return end
      if mouse == "RightButton" then
        HideTip()
        if M.ItemMenu then M.ItemMenu(b.key) end
      else
        GoChart(b.key)
      end
    end)
  end

  -- character rows (biggest movers): hover = the rich character card of the
  -- Net Worth tab, click = that character's items there
  local function wireCharBtn(b)
    b:SetScript("OnEnter", function(self)
      if self.ck and M.wealth and M.wealth.charTip then M.wealth.charTip(self) end
    end)
    b:SetScript("OnLeave", HideTip)
    b:SetScript("OnClick", function(self)
      if not self.ck then return end
      HideTip()
      if M.Go then M.Go("char", self.ck) end
    end)
  end

  -- rows of aligned cells inside a card region; row.btn covers the line (hover
  -- tooltip, click-to-chart, right-click-to-watch). rows.mk adds more on demand.
  -- inert = display-only rows: no mouse, no hover promise; inert = "char" makes
  -- character rows that open the character in Net Worth instead.
  local function homeRows(parent, x0, y0, cols, n, rowW, inert)
    local rows = {}
    local function mkRow(r)
      local y = y0 - (r - 1) * HOME_ROWH
      local row, cx = {}, x0
      for i, d in ipairs(cols) do
        row[i] = cell(parent, cx, y, d.w, d.just or "LEFT", T.SIZE.body)
        cx = cx + d.w + 6
      end
      local b = CreateFrame("Button", nil, parent)
      b:SetPoint("TOPLEFT", x0 - 2, y + 2); b:SetSize(rowW, HOME_ROWH - 1)
      b:SetFrameLevel(parent:GetFrameLevel() + 5)
      if inert == "char" then
        local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.05)
        wireCharBtn(b)
      elseif inert then
        b:EnableMouse(false)
      else
        local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.05)
        wireItemBtn(b)
      end
      row.btn = b
      rows[r] = row
    end
    for r = 1, n do mkRow(r) end
    rows.mk = mkRow
    return rows
  end

  local function setItemName(fs, key, fallbackText)
    if key then
      fs:SetText(M.ItemName(key))
      local qc = M.ItemQualityColor(key); fs:SetTextColor(qc.r, qc.g, qc.b)
    else
      fs:SetText(fallbackText or ""); colorize(fs, C.text)
    end
  end

  local function clearHomeRow(row)
    for i = 1, #row do row[i]:SetText("") end
    if row.btn then row.btn.key = nil; row.btn.ck = nil end
  end

  local W_COLS  = { { w = 170 }, { w = 70, just = "RIGHT" }, { w = 70, just = "RIGHT" }, { w = 50, just = "RIGHT" } }
  local MT_COLS = { { w = 190 }, { w = 48, just = "RIGHT" } }
  local MV_COLS = { { w = 150 }, { w = 100, just = "RIGHT" }, { w = 84, just = "RIGHT" } }
  local AL_COLS = { { w = 150 }, { w = 94, just = "RIGHT" }, { w = 90, just = "RIGHT" } }
  local LT_COLS = { { w = 44 }, { w = 46 }, { w = 150 }, { w = 84, just = "RIGHT" } }

  buildClassic = function(panel)
    local h = {}
    M.homeClassic = h
    h.panel = panel
    local R1H, R2H = 146, 136
    local R2Y, R3Y = -(146 + 8), -(146 + 8 + 136 + 8)

    -- NET WORTH hero + sparkline ----------------------------------------------
    local nwc = homeCard(panel, "NET WORTH", C.accent, "Net Worth")
    nwc:SetPoint("TOPLEFT", 0, 0); nwc:SetSize(380, R1H)
    h.nwTotal = T.Text(nwc, 25, "accent", T.FONT_SEMI)
    h.nwTotal:SetPoint("TOPLEFT", 12, -36)
    h.nwD1 = T.Text(nwc, T.SIZE.body, "sub"); h.nwD1:SetPoint("TOPLEFT", 12, -74)
    h.nwD7 = T.Text(nwc, T.SIZE.body, "sub"); h.nwD7:SetPoint("TOPLEFT", 12, -93)
    h.nwSub = T.Text(nwc, T.SIZE.tiny, "muted"); h.nwSub:SetPoint("BOTTOMLEFT", 12, 10)
    h.spark = CreateFrame("Frame", nil, nwc)
    h.spark:SetPoint("TOPLEFT", 196, -34); h.spark:SetPoint("BOTTOMRIGHT", -10, 8)
    h.spark:SetFrameLevel(nwc:GetFrameLevel() + 5)
    h.spark._compact = true
    if T.HelpTip then
      T.HelpTip(nwc, "Net worth", {
        "Gold + item value + active auctions across all your living characters. A snapshot is stored once a day; the line shows how it develops.",
        "Click for the full Net Worth tab with the per-character and per-item breakdown." }, "ANCHOR_CURSOR")
    end

    -- MARKET TODAY (today's picks + top opportunities, merged) ----------------
    local mt = homeCard(panel, "MARKET TODAY", C.sub, "Watchlist",
      function() if M.OpenBrowse then M.OpenBrowse() else M.SelectTab(TAB.Watchlist) end end,
      "all items")
    mt:SetPoint("TOPLEFT", 388, 0); mt:SetPoint("TOPRIGHT", 0, 0); mt:SetHeight(R1H)
    h.mtDay = T.Text(mt, T.SIZE.tiny, "muted")
    h.mtDay:SetPoint("TOPRIGHT", -84, -11); h.mtDay:SetJustifyH("RIGHT")   -- left of "all items >"
    local mbh = T.Text(mt, T.SIZE.tiny, "green", T.FONT_MED)
    mbh:SetPoint("TOPLEFT", 12, -32); mbh:SetText("BUY")
    local msh = T.Text(mt, T.SIZE.tiny, "red", T.FONT_MED)
    msh:SetPoint("TOPLEFT", mt, "TOP", 8, -32); msh:SetText("SELL")
    local ml = CreateFrame("Frame", nil, mt)
    ml:SetPoint("TOPLEFT", 12, -46); ml:SetPoint("BOTTOMRIGHT", mt, "BOTTOM", -8, 8)
    local mr = CreateFrame("Frame", nil, mt)
    mr:SetPoint("TOPLEFT", mt, "TOP", 8, -46); mr:SetPoint("BOTTOMRIGHT", -12, 8)
    h.mtBuy  = homeRows(ml, 0, 0, MT_COLS, 4, 250)
    h.mtSell = homeRows(mr, 0, 0, MT_COLS, 4, 250)
    if T.HelpTip then
      T.HelpTip(mt, "Market today", {
        "BUY: the best flip candidates right now - items trading clearly under Fair on the newest scan day, merged with the highest-scoring opportunities from your whole archive (score = margin x liquidity x confidence).",
        "SELL: highly liquid items trading clearly above Fair today. Vendor goods are excluded.",
        "Right-click an item to put it on your watchlist - the Watchlist is the working view." }, "ANCHOR_CURSOR")
    end

    -- WATCHLIST (the focus: a full-width row of its own) ----------------------
    local wc = homeCard(panel, "WATCHLIST", C.accent, "Watchlist")
    wc:SetPoint("TOPLEFT", 0, R2Y); wc:SetPoint("TOPRIGHT", 0, R2Y); wc:SetHeight(R2H)
    h.wCard = wc
    local wbh = T.Text(wc, T.SIZE.tiny, "green", T.FONT_MED)
    wbh:SetPoint("TOPLEFT", 12, -32); wbh:SetText("BUY LOW")
    local wsh = T.Text(wc, T.SIZE.tiny, "red", T.FONT_MED)
    wsh:SetPoint("TOPLEFT", wc, "TOP", 8, -32); wsh:SetText("SELL HIGH")
    h.wHeadL, h.wHeadR = wbh, wsh
    local wl = CreateFrame("Frame", nil, wc)
    wl:SetPoint("TOPLEFT", 12, -46); wl:SetPoint("BOTTOMRIGHT", wc, "BOTTOM", -8, 8)
    local wr = CreateFrame("Frame", nil, wc)
    wr:SetPoint("TOPLEFT", wc, "TOP", 8, -46); wr:SetPoint("BOTTOMRIGHT", -12, 8)
    h.wBuy  = homeRows(wl, 0, 0, W_COLS, 4, 440)
    h.wSell = homeRows(wr, 0, 0, W_COLS, 4, 440)
    h.wCount = T.Text(wc, T.SIZE.tiny, "muted")
    h.wCount:SetPoint("BOTTOMRIGHT", -12, 10); h.wCount:SetJustifyH("RIGHT")
    h.wEmpty = T.Text(wc, T.SIZE.body, "sub")
    h.wEmpty:SetPoint("LEFT", 24, 0); h.wEmpty:SetPoint("RIGHT", -24, 0)
    h.wEmpty:SetJustifyH("CENTER"); h.wEmpty:SetWordWrap(true); h.wEmpty:SetSpacing(4)
    h.wEmpty:SetText("Your watchlist is empty.\nOpen the Watchlist tab to search & add items \226\128\148 or right-click any item on this page to watch it.")
    h.wEmpty:Hide()

    -- BIGGEST MOVERS + PRICE ALERTS (one card, two compact sections) ----------
    local mv = homeCard(panel, "BIGGEST MOVERS", C.sub, "Net Worth")
    mv:SetPoint("TOPLEFT", 0, R3Y); mv:SetPoint("BOTTOMLEFT", 0, 0); mv:SetWidth(380)
    h.mvCard = mv
    -- character rows, not item rows: hover shows the character, click opens it
    -- in the Net Worth tab
    h.mvRows = homeRows(mv, 12, -32, MV_COLS, 2, 348, "char")
    -- the card's lower half: this realm's active price alerts, click = chart
    local alh = T.Text(mv, T.SIZE.tiny, "accent", T.FONT_MED)
    alh:SetPoint("TOPLEFT", 12, -74); alh:SetText("PRICE ALERTS")
    h.alMore = T.Text(mv, T.SIZE.tiny, "muted")
    h.alMore:SetPoint("LEFT", alh, "RIGHT", 8, 0)
    h.alRows = homeRows(mv, 12, -88, AL_COLS, 2, 348)
    if T.HelpTip then
      T.HelpTip(mv, "Movers & alerts", {
        "MOVERS: which characters gained or lost the most net worth since the previous daily snapshot - click one for its items in the Net Worth tab.",
        "PRICE ALERTS: this realm's active below/above limits. Click one to open its chart - the Charts tab sets and clears them." }, "ANCHOR_CURSOR")
    end

    -- YOUR TRADES -------------------------------------------------------------
    local tc = homeCard(panel, "YOUR TRADES", C.sub, "Trades")
    tc:SetPoint("TOPLEFT", 388, R3Y); tc:SetPoint("BOTTOMRIGHT", 0, 0)
    h.tcCard = tc
    local bs = T.Text(tc, T.SIZE.tiny, "muted", T.FONT_MED)
    bs:SetPoint("TOPLEFT", 12, -32); bs:SetText("BEST SALE \194\183 ALL TIME")
    h.tSale  = cell(tc, 12, -48, 182, "LEFT", T.SIZE.body)
    h.tSale2 = cell(tc, 12, -65, 182, "LEFT", T.SIZE.small)
    local bb = T.Text(tc, T.SIZE.tiny, "muted", T.FONT_MED)
    bb:SetPoint("TOPLEFT", 12, -84); bb:SetText("BEST BARGAIN \194\183 60 DAYS")
    h.tBuy  = cell(tc, 12, -99, 182, "LEFT", T.SIZE.body)
    h.tBuy2 = cell(tc, 12, -114, 182, "LEFT", T.SIZE.small)
    h.tSaleBtn = CreateFrame("Button", nil, tc)
    h.tSaleBtn:SetPoint("TOPLEFT", 10, -46); h.tSaleBtn:SetSize(188, 36)
    h.tSaleBtn:SetFrameLevel(tc:GetFrameLevel() + 5)
    local hl1 = h.tSaleBtn:CreateTexture(nil, "HIGHLIGHT"); hl1:SetAllPoints(); hl1:SetColorTexture(1, 1, 1, 0.05)
    wireItemBtn(h.tSaleBtn)
    h.tBuyBtn = CreateFrame("Button", nil, tc)
    h.tBuyBtn:SetPoint("TOPLEFT", 10, -97); h.tBuyBtn:SetSize(188, 36)
    h.tBuyBtn:SetFrameLevel(tc:GetFrameLevel() + 5)
    local hl2 = h.tBuyBtn:CreateTexture(nil, "HIGHLIGHT"); hl2:SetAllPoints(); hl2:SetColorTexture(1, 1, 1, 0.05)
    wireItemBtn(h.tBuyBtn)
    local lh = T.Text(tc, T.SIZE.tiny, "muted", T.FONT_MED)
    lh:SetPoint("TOPLEFT", 206, -32); lh:SetText("LATEST")
    h.ltRows = homeRows(tc, 206, -48, LT_COLS, 4, 336)
    if T.HelpTip then
      T.HelpTip(tc, "Your trades", {
        "Highlights from your mail-based trade log: the biggest sale you ever booked, the best bargain of the last 60 days (bought furthest under today's Fair) and your latest trades.",
        "Click for the full Trades tab with history, per-item sellability and P/L." }, "ANCHOR_CURSOR")
    end
  end

  refreshClassic = function()
    local h = M.homeClassic
    if not h then return end
    local realm = M.RealmKey()
    local today = M.GetScanDay()

    -- net worth hero ----------------------------------------------------------
    local nw = M.NetWorth and M.NetWorth()
    h.nwTotal:SetText(nw and M.MoneyPlain(nw.total) or "\226\128\148")
    local hist = M.NWHist()
    local dPrevDay, dPrev, d7Day, d7
    for day, s in pairs(hist) do
      if type(s) == "table" and s.t then
        if day < today and (not dPrevDay or day > dPrevDay) then dPrevDay, dPrev = day, s.t end
        if day <= today - 7 and (not d7Day or day > d7Day) then d7Day, d7 = day, s.t end
      end
    end
    local function deltaLine(fs, ref, suffix)
      if not (nw and ref) then fs:SetText(""); return end
      local d = nw.total - ref
      local rgb = (d > 0) and C.green or (d < 0) and C.red or C.sub
      fs:SetText((d >= 0 and "+" or "-") .. M.MoneyPlain(math.abs(d)) .. "  " .. suffix)
      colorize(fs, rgb)
    end
    if dPrev then
      local since = (dPrevDay == today - 1) and "since yesterday" or ("since " .. M.DayLabel(dPrevDay))
      deltaLine(h.nwD1, dPrev, since)
    else
      h.nwD1:SetText("snapshots build up daily"); colorize(h.nwD1, C.muted)
    end
    if d7 and d7Day ~= dPrevDay then deltaLine(h.nwD7, d7, "vs " .. M.DayLabel(d7Day)) else h.nwD7:SetText("") end
    local nChars = 0
    if nw then for _ in pairs(nw.chars or {}) do nChars = nChars + 1 end end
    local subT = nChars .. ((nChars == 1) and " character" or " characters")
    if nw and (nw.graveTotal or 0) > 0 then
      subT = subT .. "   \194\183   " .. M.GraveWords().tag .. " " .. M.MoneyPlain(nw.graveTotal)
    end
    h.nwSub:SetText(subT)
    if M.RenderWorthSpark then M.RenderWorthSpark(h.spark) end

    -- layout: the watchlist row (R2) soaks up ~half of any extra window height,
    -- the bottom row (R3) slides down and keeps the rest
    local r2h = 136 + math.floor(extraH(h.panel) * 0.45)
    h.wCard:SetHeight(r2h)
    local r3y = -(146 + 8 + r2h + 8)
    h.mvCard:ClearAllPoints()
    h.mvCard:SetPoint("TOPLEFT", 0, r3y); h.mvCard:SetPoint("BOTTOMLEFT", 0, 0); h.mvCard:SetWidth(380)
    h.tcCard:ClearAllPoints()
    h.tcCard:SetPoint("TOPLEFT", 388, r3y); h.tcCard:SetPoint("BOTTOMRIGHT", 0, 0)

    -- watchlist ---------------------------------------------------------------
    local wlist = (M.RankWatch and M.RankWatch()) or {}
    local wBuys, wSells = {}, {}
    for _, e in ipairs(wlist) do
      -- an item missing from the newest scan has no current price to signal on
      if e.m and e.m.delta and not (M.NotListed and M.NotListed(e.m)) then
        if e.m.delta < 0 then wBuys[#wBuys + 1] = e
        elseif e.m.delta > 0 then wSells[#wSells + 1] = e end
      end
    end
    table.sort(wBuys, function(a, b) return a.m.delta < b.m.delta end)
    table.sort(wSells, function(a, b) return a.m.delta > b.m.delta end)
    local wEmpty = (#wlist == 0)
    h.wEmpty:SetShown(wEmpty)
    h.wHeadL:SetShown(not wEmpty); h.wHeadR:SetShown(not wEmpty)
    local wN = math.max(4, math.floor((r2h - 56) / HOME_ROWH))
    for r = #h.wBuy + 1, wN do h.wBuy.mk(r) end
    for r = #h.wSell + 1, wN do h.wSell.mk(r) end
    local function fillWatchRow(row, e)
      setItemName(row[1], e.key)
      row[2]:SetText(M.MoneyPlain(e.m.cur)); colorize(row[2], C.text)
      row[3]:SetText(M.MoneyPlain(e.m.fair)); colorize(row[3], C.sub)
      row[4]:SetText(string.format("%+.0f%%", e.m.delta * 100))
      colorize(row[4], C[M.DeltaColor and M.DeltaColor(e.m.delta) or "sub"] or C.sub)
      row.btn.key = e.key
    end
    for r = 1, #h.wBuy do
      local okRow = (r <= wN) and not wEmpty
      if okRow and wBuys[r] then fillWatchRow(h.wBuy[r], wBuys[r]) else clearHomeRow(h.wBuy[r]) end
      if okRow and wSells[r] then fillWatchRow(h.wSell[r], wSells[r]) else clearHomeRow(h.wSell[r]) end
    end
    if not wEmpty then
      if #wBuys == 0 then h.wBuy[1][1]:SetText("nothing under Fair right now"); colorize(h.wBuy[1][1], C.muted) end
      if #wSells == 0 then h.wSell[1][1]:SetText("nothing over Fair right now"); colorize(h.wSell[1][1], C.muted) end
    end
    h.wCount:SetText(wEmpty and "" or (#wlist .. " watched"))

    -- market today: today's picks merged with the best archive-wide flips ------
    local buys, sells, lastPick, pending = M.TopPicks()
    h.mtDay:SetText((lastPick and lastPick >= 0) and ("scan day " .. M.DayLabel(lastPick)) or "")
    local mtBuys, seen = {}, {}
    for _, rec in ipairs(buys) do
      local id = (M.BaseID and M.BaseID(rec.key)) or rec.key
      if not seen[id] then seen[id] = true; mtBuys[#mtBuys + 1] = rec end
    end
    if #mtBuys < #h.mtBuy then
      -- top up with the highest-scoring opportunities that are ALSO a buy signal
      -- on the same scan day (same gate as the picks themselves)
      for _, e in ipairs((M.RankAll and M.RankAll()) or {}) do
        if e.m and (e.m.delta or 0) <= -M.C.PICK_DELTA and lastPick and e.m.lastDay == lastPick then
          local id = (M.BaseID and M.BaseID(e.key)) or e.key
          if not seen[id] then
            seen[id] = true
            mtBuys[#mtBuys + 1] = { key = e.key, delta = e.m.delta }
            if #mtBuys >= #h.mtBuy then break end
          end
        end
      end
    end
    local function fillMT(row, rec)
      setItemName(row[1], rec.key)
      row[2]:SetText(string.format("%+.0f%%", rec.delta * 100))
      colorize(row[2], C[M.DeltaColor and M.DeltaColor(rec.delta) or "sub"] or C.sub)
      row.btn.key = rec.key
    end
    for r = 1, #h.mtBuy do
      if mtBuys[r] then fillMT(h.mtBuy[r], mtBuys[r]) else clearHomeRow(h.mtBuy[r]) end
      if sells[r] then fillMT(h.mtSell[r], sells[r]) else clearHomeRow(h.mtSell[r]) end
    end
    local mtEmpty = pending and "analyzing market data\226\128\166" or "no signals today"
    if #mtBuys == 0 then h.mtBuy[1][1]:SetText(mtEmpty); colorize(h.mtBuy[1][1], C.muted) end
    if #sells == 0 then h.mtSell[1][1]:SetText(mtEmpty); colorize(h.mtSell[1][1], C.muted) end

    -- biggest movers ----------------------------------------------------------
    local movers = {}
    if nw and M.CharDeltaSince then
      for ck, info in pairs(nw.chars or {}) do
        -- direct call: an `x and f()` chain would truncate the (delta, refDay) pair
        local d, refDay = M.CharDeltaSince(ck, info.total)
        if d and d ~= 0 and refDay then movers[#movers + 1] = { ck = ck, name = info.name or ck, d = d, refDay = refDay } end
      end
    end
    table.sort(movers, function(a, b) return math.abs(a.d) > math.abs(b.d) end)
    -- fixed two rows: the card's lower half carries the price alerts
    local mvN = #h.mvRows
    for r = 1, #h.mvRows do
      local e = (r <= mvN) and movers[r] or nil
      local row = h.mvRows[r]
      if e then
        row[1]:SetText(e.name); colorize(row[1], C.text)
        row[2]:SetText((e.d >= 0 and "+" or "-") .. M.MoneyPlain(math.abs(e.d)))
        colorize(row[2], (e.d > 0) and C.green or C.red)
        row[3]:SetText(e.refDay and ("since " .. M.DayLabel(e.refDay)) or ""); colorize(row[3], C.muted)
        row.btn.key = nil
        row.btn.ck = e.ck
      else
        clearHomeRow(row)
      end
    end
    if #movers == 0 then
      h.mvRows[1][1]:SetText(dPrev and "no changes since the last snapshot" or "snapshots build up daily")
      colorize(h.mvRows[1][1], C.muted)
    end

    -- price alerts (lower half of the movers card) -----------------------------
    if h.alRows then
      local al = M.db.alerts and M.db.alerts[realm]
      local alist = {}
      if al then
        for key, a in pairs(al) do
          if type(a) == "table" and (a.below or a.above) then
            alist[#alist + 1] = { key = key, below = a.below, above = a.above }
          end
        end
      end
      table.sort(alist, function(a, b)
        return (M.ItemName(a.key) or tostring(a.key)) < (M.ItemName(b.key) or tostring(b.key))
      end)
      -- the card bottom is elastic (the window resizes for real): grow the
      -- alert rows into whatever height is actually there
      local alN = math.max(2, math.floor((((h.mvCard and h.mvCard:GetHeight()) or 128) - 90) / HOME_ROWH))
      for r = #h.alRows + 1, alN do h.alRows.mk(r) end
      for r = 1, #h.alRows do
        local e, row = (r <= alN) and alist[r] or nil, h.alRows[r]
        if e then
          setItemName(row[1], e.key)
          row[2]:SetText(e.below and ("\226\137\164 " .. M.MoneyPlain(e.below)) or "")
          colorize(row[2], C.green)
          row[3]:SetText(e.above and ("\226\137\165 " .. M.MoneyPlain(e.above)) or "")
          colorize(row[3], C.accent)
          row.btn.key = e.key
        else
          clearHomeRow(row)
        end
      end
      h.alMore:SetText(#alist > alN and ("+" .. (#alist - alN) .. " more") or "")
      if #alist == 0 then
        h.alRows[1][1]:SetText("none set - see Charts")
        colorize(h.alRows[1][1], C.muted)
      end
    end

    -- your trades -------------------------------------------------------------
    local ltN = math.max(4, math.floor((((h.tcCard and h.tcCard:GetHeight()) or 128) - 56) / HOME_ROWH))
    for r = #h.ltRows + 1, ltN do h.ltRows.mk(r) end
    local log = (M.TradeLog and M.TradeLog(realm)) or {}
    local latest, bestSale, bestBuy, bestBuySave = {}, nil, nil, nil
    local cutoff60 = today - 60
    for i = 1, #log do
      local e = log[i]
      if #latest < ltN and (e.kind == "sold" or e.kind == "bought" or e.kind == "returned") then
        latest[#latest + 1] = e
      end
      if e.kind == "sold" and (e.gross or 0) > ((bestSale and bestSale.gross) or 0) then bestSale = e end
      if e.kind == "bought" and e.src ~= "vendor" and e.id and (e.day or 0) >= cutoff60
         and (e.gross or 0) > 0 and (e.count or 0) > 0 then
        local key = tostring(e.id)
        local s = M.GetSeries(key)
        local m = s and M.Metrics(s, key)
        if m and m.fair and m.fair > 0 then
          local save = 1 - (e.gross / e.count) / m.fair
          if save > (bestBuySave or 0.05) then bestBuySave, bestBuy = save, e end
        end
      end
    end
    local function tradeName(e) return (e.id and M.ItemName(tostring(e.id))) or e.name or "?" end
    if bestSale then
      local key = bestSale.id and tostring(bestSale.id)
      setItemName(h.tSale, key, tradeName(bestSale))
      local cnt = (bestSale.count and bestSale.count > 1) and (" x" .. bestSale.count) or ""
      h.tSale2:SetText(M.MoneyPlain(bestSale.gross) .. cnt .. "   \194\183   " .. M.DayLabel(bestSale.day or today))
      colorize(h.tSale2, C.green)
      h.tSaleBtn.key = key
    else
      h.tSale:SetText("no sales logged yet"); colorize(h.tSale, C.muted)
      h.tSale2:SetText("open your mailbox after selling"); colorize(h.tSale2, C.muted)
      h.tSaleBtn.key = nil
    end
    if bestBuy then
      local key = tostring(bestBuy.id)
      setItemName(h.tBuy, key)
      h.tBuy2:SetText(string.format("paid %s \194\183 %.0f%% under Fair",
        M.MoneyPlain(bestBuy.gross / bestBuy.count), bestBuySave * 100))
      colorize(h.tBuy2, C.green)
      h.tBuyBtn.key = key
    else
      h.tBuy:SetText("no AH bargain in the window"); colorize(h.tBuy, C.muted)
      h.tBuy2:SetText(""); h.tBuyBtn.key = nil
    end
    for r = 1, #h.ltRows do
      local e = (r <= ltN) and latest[r] or nil
      local row = h.ltRows[r]
      if e then
        row[1]:SetText(M.DayLabel(e.day or today)); colorize(row[1], C.muted)
        local kind, krgb = "sold", C.green
        if e.kind == "bought" then kind, krgb = "bought", C.red
        elseif e.kind == "returned" then kind, krgb = "back", C.sub end
        row[2]:SetText(kind); colorize(row[2], krgb)
        local key = e.id and tostring(e.id)
        setItemName(row[3], key, tradeName(e))
        if e.kind == "returned" then
          row[4]:SetText("x" .. (e.count or 1)); colorize(row[4], C.sub)
        else
          row[4]:SetText(((e.kind == "sold") and "+" or "-") .. M.MoneyPlain(e.gross or 0))
          colorize(row[4], krgb)
        end
        row.btn.key = key
      else
        clearHomeRow(row)
      end
    end
    if #latest == 0 then
      h.ltRows[1][1]:SetText("\226\128\148"); colorize(h.ltRows[1][1], C.muted)
      h.ltRows[1][3]:SetText("no trades logged yet"); colorize(h.ltRows[1][3], C.muted)
    end
  end
end

-- the four cards of the dashboard: what each builds into its card
local function heroHelp()
  local h = M.home
  local hm = h and h.model and h.model.hero
  if not hm then return end
  GameTooltip:AddLine(" ")
  tipKV("Characters", tostring(hm.chars))
  if hm.top then tipKV("Biggest change today", hm.top.name .. " " .. signedMoney(hm.top.d, true, true),
    (hm.top.d > 0) and C.green or C.red) end
  if (hm.grave or 0) > 0 then tipKV(M.GraveWords().homeKV,M.MoneyPlain(hm.grave), C.muted) end
end

local function buildHeroTile(hero, h)
  -- NET WORTH ---------------------------------------------------------------
  h.nwTotal = T.Text(hero, SZ_HERO, "accent", T.FONT_SEMI)
  h.nwTotal:SetPoint("TOPLEFT", PAD, -33)
  h.nwPill1 = newPill(hero); h.nwPill1:SetPoint("TOPLEFT", PAD, -70)
  h.nwPill2 = newPill(hero); h.nwPill2:SetPoint("LEFT", h.nwPill1, "RIGHT", 6, 0)
  T.Dense(h.nwTotal, h.nwPill1.fs, h.nwPill2.fs)
  h.attr = linkText(hero, SZ_LABEL, "sub")
  h.attr:SetPoint("TOPLEFT", PAD, -96)
  h.attr.btn:SetScript("OnClick", function()
    if arranging then return end
    local hm = h.model and h.model.hero
    if hm and hm.ref and M.Go then M.Go("movers", hm.ref) end
  end)
  h.attr.btn:SetScript("OnEnter", function(self)
    local at = h.model and h.model.hero and h.model.hero.at
    if not at then return end
    tipOpen(self, "What moved it", C.accent)
    tipKV("Market (prices of what you hold)", signedMoney(at.market, false, true), (at.market >= 0) and C.green or C.red)
    tipKV("Stock (bought, sold, used)", signedMoney(at.stock, false, true), (at.stock >= 0) and C.green or C.red)
    tipKV("Gold", signedMoney(at.gold, false, true), (at.gold >= 0) and C.green or C.red)
    if abs(at.residual or 0) >= 1000 then tipKV("Other", signedMoney(at.residual, false, true)) end
    if at.items and #at.items > 0 then
      GameTooltip:AddLine(" ")
      tipLine("Biggest items", C.muted)
      for i = 1, min(3, #at.items) do
        local it = at.items[i]
        local key = tostring(it.id)
        local qc = M.ItemQualityColor(key)
        GameTooltip:AddDoubleLine(M.ItemName(key) or key, signedMoney(it.pnl, true, true), qc.r, qc.g, qc.b,
          (it.pnl >= 0) and C.green[1] or C.red[1], (it.pnl >= 0) and C.green[2] or C.red[2], (it.pnl >= 0) and C.green[3] or C.red[3])
      end
    end
    tipLine("Click: every item that moved", C.muted)
    GameTooltip:Show()
  end)
  h.compBg = hero:CreateTexture(nil, "ARTWORK")
  h.compBg:SetColorTexture(C.bg0[1], C.bg0[2], C.bg0[3], 1)
  h.compSeg, h.compLeg = {}, {}
  h.spark = CreateFrame("Frame", nil, hero)
  h.spark:SetFrameLevel(hero:GetFrameLevel() + 5)
  h.spark._compact = true
  h.spark._fontSize = SZ_LABEL      -- the chart's own labels at the dashboard's floor
  h.spark:SetScript("OnMouseUp", function() if not arranging then M.SelectTab(M.TAB["Net Worth"]) end end)
end

local function buildTradingTile(tr, h)
  -- TRADING -----------------------------------------------------------------
  h.tr = { rows = {} }
  local function block(parent)
    local b = CreateFrame("Button", nil, parent)
    b:SetFrameLevel(parent:GetFrameLevel() + 3)
    b.lbl = T.Text(b, SZ_LABEL, "muted", T.FONT_MED); b.lbl:SetJustifyH("LEFT")
    b.val = T.Text(b, SZ_VALUE, "text", T.FONT_SEMI)
    b.sub = T.Text(b, SZ_LABEL, "sub"); b.sub:SetJustifyH("LEFT")
    -- label / figure / note stacked by text size (100 %: at 0, -13, -33) and
    -- held to the block's width, so the two blocks never run into each other
    local function lay()
      local vy, sy = trGeo()
      b.lbl:ClearAllPoints(); b.lbl:SetPoint("TOPLEFT", 0, 0); b.lbl:SetPoint("TOPRIGHT", 0, 0)
      b.val:ClearAllPoints(); b.val:SetPoint("TOPLEFT", 0, vy)
      b.sub:ClearAllPoints(); b.sub:SetPoint("TOPLEFT", 0, sy); b.sub:SetPoint("TOPRIGHT", 0, sy)
    end
    lay()
    T.OnFontScale(lay)
    b:SetScript("OnLeave", tipClose)
    b:SetScript("OnClick", function() if not arranging then M.SelectTab(M.TAB.Trades) end end)
    return b
  end
  h.tr.pnl = block(tr)
  h.tr.st = block(tr)
  h.tr.empty = T.Text(tr, SZ_ROW, "muted")
  h.tr.empty:SetWordWrap(true); h.tr.empty:SetJustifyH("LEFT"); h.tr.empty:SetSpacing(3)
  h.tr.empty:SetText("No trades yet - Midas logs them when you collect your auction mail.")
  h.tr.empty:Hide()
  h.tr.barBg = h.tr.st:CreateTexture(nil, "ARTWORK")
  h.tr.barBg:SetColorTexture(C.border[1], C.border[2], C.border[3], 1)
  h.tr.bar = h.tr.st:CreateTexture(nil, "OVERLAY")
  h.tr.pnl:SetScript("OnEnter", function(self)
    local mo = h.model
    if not (mo and mo.trading.sm) then return end
    local sm, hm = mo.trading.sm, mo.hero
    tipOpen(self, "Trading, last " .. mo.trading.days .. " days")
    local function amount(v) return (v and v > 0) and M.MoneyPlain(v) or "none" end
    tipKV("Sales after AH cut", amount(sm.grossSells - sm.fees), C.green)
    tipKV("AH buys", amount(sm.buyCost), C.red)
    if (sm.vendorBack or 0) > 0 then tipKV("Sold back to vendors", M.MoneyPlain(sm.vendorBack), C.green) end
    if (sm.deposits or 0) > 0 then tipKV("Deposits lost (returned auctions)", M.MoneyPlain(sm.deposits), C.red) end
    tipKV("Net P/L", signedMoney(sm.net, false, true))
    if hm.at then
      -- the same window as the net-worth pill: every line adds up exactly
      local at = hm.at
      GameTooltip:AddLine(" ")
      tipLine("How it fits the net-worth change", C.muted)
      tipKV("Net worth", signedMoney(at.dTotal, false, true))
      tipKV("  items", signedMoney(at.dTotal - at.gold, false, true))
      tipKV("    market", signedMoney(at.market, false, true))
      tipKV("    stock", signedMoney(at.stock, false, true))
      tipKV("    other (AH discount, small items)", signedMoney(at.dTotal - at.gold - at.market - at.stock, false, true))
      tipKV("  gold", signedMoney(at.gold, false, true))
      tipKV("    trading", signedMoney(sm.net, false, true))
      tipKV("    outside trading", signedMoney(at.gold - sm.net, false, true))
    end
    if (sm.ownUse or 0) > 0 then tipLine("Vendor buys for own use (" .. M.MoneyPlain(sm.ownUse) .. ") are left out.", C.muted, true) end
    GameTooltip:Show()
  end)
  h.tr.st:SetScript("OnEnter", function(self)
    local s60 = h.model and h.model.trading.s60
    if not s60 then return end
    tipOpen(self, "Sell-through, last " .. h.model.trading.s60days .. " days")
    tipKV("Sold", tostring(s60.sold), C.green)
    tipKV("Came back", tostring(s60.ret), C.red)
    tipLine("Low sell-through is usually oversupply, not price: post fewer at a time.", C.muted, true)
    GameTooltip:Show()
  end)
end

local function buildMapTile(map, h)
  -- WATCHLIST MAP -------------------------------------------------------------
  h.map = { tiles = {}, leg = {} }
  for i = 1, 5 do
    local sw = map:CreateTexture(nil, "ARTWORK")
    sw:SetSize(12, 6)
    h.map.leg[i] = sw
  end
  h.map.legL = T.Text(map, SZ_LABEL, "muted"); h.map.legL:SetText("under Fair")
  h.map.legR = T.Text(map, SZ_LABEL, "muted"); h.map.legR:SetText("over")
  h.map.legDot = map:CreateTexture(nil, "ARTWORK"); h.map.legDot:SetTexture(CIRCLE)
  h.map.legDot:SetVertexColor(C.accent[1], C.accent[2], C.accent[3], 1); h.map.legDot:SetSize(7, 7)
  h.map.legSell = T.Text(map, SZ_LABEL, "muted"); h.map.legSell:SetText("to sell"); T.Dense(h.map.legSell)
  h.map.empty = T.Text(map, SZ_ROW, "sub")
  h.map.empty:SetWordWrap(true); h.map.empty:SetJustifyH("CENTER"); h.map.empty:SetSpacing(4)
  h.map.empty:SetText("Your watchlist is empty. Right-click any item in Midas to watch it - this map then tints every watched item by its price against Fair.")
  h.map.empty:Hide()
end

local function buildMovesTile(moves, h)
  -- NEXT MOVES ----------------------------------------------------------------
  h.mv = { rows = {}, chips = {} }
  h.mv.empty = T.Text(moves, SZ_ROW, "sub")
  h.mv.empty:SetWordWrap(true); h.mv.empty:SetJustifyH("LEFT"); h.mv.empty:SetSpacing(3)
end

-- a tile's callback: core directly, a module's through the module (its errors
-- count there and never break the page)
local function runTile(def, fn, ...)
  if def.module == "core" or def.safe then return true, fn(...) end
  local hd = M.Module and M.Module(def.module)
  if hd and M.ModuleCall then return M.ModuleCall(hd, fn, ...) end
  return pcall(fn, ...)
end

-- the card of a tile and what it builds into it
local function makeTile(h, def)
  local c = newCard(h, def.id, def.title, def.colorKey, { tab = def.tab, go = def.go, help = def.help,
    helpFn = def.helpFn, click = def.click, jump = def.jump })
  c.def = def
  runTile(def, def.build, c, h)
  return c
end

local layout   -- card geometry (===== layout below); BuildHome places the cards up front

function M.BuildHome(panel)
  -- two views on the Start tab: the dashboard (cards on root) and the classic
  -- page (its own root); RefreshHome shows one of them
  local root = CreateFrame("Frame", nil, panel); root:SetAllPoints()
  local classicRoot = CreateFrame("Frame", nil, panel); classicRoot:SetAllPoints(); classicRoot:Hide()
  local h = { panel = root, startPanel = panel, root = root, classicRoot = classicRoot, cards = {}, unwatched = {} }
  M.home = h
  -- leaving the tab ends the undo window of the map
  panel:HookScript("OnHide", function() h.unwatched = {} end)
  buildClassic(classicRoot)
  -- the view switch sits in the header row (the chart toggles' place, which
  -- the Start tab does not use) and shows with the Start tab only
  if M.frame then
    local seg = T.Segment(M.frame, { { key = "new", label = "Dashboard" }, { key = "classic", label = "Classic" } },
      function(key)
        if M.db and M.db.config then M.db.config.homeView = (key == "classic") and "classic" or nil end
        if key == "classic" and M.TilesUnlock then M.TilesUnlock(false) end
        -- the whole window: the footer hint belongs to the view
        if M.RefreshUI then M.RefreshUI() else M.RefreshHome() end
      end)
    seg.frame:SetPoint("RIGHT", M.frame, "TOPRIGHT", -14, -62)
    if T.HelpTip then
      for _, b in ipairs(seg.buttons) do
        T.HelpTip(b, "Start page", {
          "Dashboard: net worth and why it moved, your trading, the watchlist map and your next moves.",
          "Classic: the earlier start page - net worth, market today, the watchlist split into buy low / sell high, character movers with price alerts, and your trades.",
          "Midas remembers your choice." })
      end
    end
    seg.frame:SetShown(panel:IsShown())
    panel:HookScript("OnShow", function() seg.frame:Show() end)
    panel:HookScript("OnHide", function() seg.frame:Hide() end)
    h.viewSeg = seg
  end

  -- the four cards are built up front (their loading layers cover them
  -- from the first frame); every other tile the first time it shows
  for _, id in ipairs(CORE_TILES) do
    if tileDefs[id] then makeTile(h, tileDefs[id]) end
  end

  -- the cards stand in place from the first frame - the fill follows one frame
  -- later - and their loading layers cover them until it lands (Loading.lua)
  local classic = (M.db and M.db.config and M.db.config.homeView == "classic") and true or false
  root:SetShown(not classic); classicRoot:SetShown(classic)
  layout(h)
  if M.HomeLoadingInit then M.HomeLoadingInit(h) end
end

-- ===== layout =================================================================
-- the content panel as the window defines it (14px insets, 92 top, 42 bottom)
local function dims()
  local f = M.frame
  local W = (f and f:GetWidth()) or 980
  local Hh = (f and f:GetHeight()) or 560
  return max(BASE_W, floor(W - 28 + 0.5)), max(BASE_H, floor(Hh - 134 + 0.5))
end

-- the inner geometry of the hero and trading cards, from their own size
local function layHero(h, w, hgt)
  -- number, pills, why-line and composition on the left, chart right
  local lw = max(268, floor(w * 0.42))
  h.compW = lw - PAD
  -- a row below its usual height: the lower lines move up, the legend stays inside
  local up = max(0, min(14, 150 - hgt))
  h.compBg:ClearAllPoints(); h.compBg:SetPoint("TOPLEFT", PAD, -(118 - up)); h.compBg:SetSize(h.compW, 6)
  h.attr:ClearAllPoints(); h.attr:SetPoint("TOPLEFT", PAD, -(96 - floor(up * 0.4)))
  h.nwPill1:ClearAllPoints(); h.nwPill1:SetPoint("TOPLEFT", PAD, -(70 - floor(up / 4)))
  h.attr:SetWidth(h.compW)
  h.attr:SetJustifyH("LEFT")
  local chartX = lw + PAD + 8
  place(h.spark, chartX, HEAD, w - chartX - PAD, hgt - HEAD - 12)
end

local function layTrading(h, w)
  -- two figures side by side, trades below
  local half = floor((w - 2 * PAD) / 2)
  place(h.tr.pnl, PAD, 32, half - 6, 46)
  place(h.tr.st, PAD + half + 6, 32, half - 6, 46)
  h.tr.barBg:ClearAllPoints(); h.tr.barBg:SetPoint("TOPLEFT", h.tr.st, "TOPLEFT", 50, -20); h.tr.barBg:SetSize(half - 6 - 50, 4)
end
local LAY = { hero = layHero, trading = layTrading }

-- the scroll bar of a page taller than the panel (mouse wheel)
local SCROLL_W, SCROLL_STEP = 10, 48
local function scrollBar(h)
  local sb = h.sb
  if sb then return sb end
  sb = CreateFrame("Frame", nil, h.root)
  sb:SetFrameLevel((h.root:GetFrameLevel() or 1) + 40)
  sb:SetWidth(4)
  sb.track = sb:CreateTexture(nil, "BACKGROUND"); sb.track:SetAllPoints()
  sb.track:SetColorTexture(C.border[1], C.border[2], C.border[3], 0.6)
  sb.thumb = sb:CreateTexture(nil, "ARTWORK")
  sb.thumb:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.7)
  sb.thumb:SetWidth(4)
  h.sb = sb
  return sb
end

-- every shown card at its place in the page, moved up by the scroll offset
local function placeAll(h)
  local off = h.scroll or 0
  for _, row in ipairs(h.rows or {}) do
    for _, cell in ipairs(row) do
      local c = h.cards[cell.id]
      if c then place(c, cell.x, cell.y - off, cell.w, cell.h) end
    end
  end
  local sb = h.sb
  if not sb then return end
  local need = (h.pageH or 0) > (h.viewH or 0)
  sb:SetShown(need)
  if not need then return end
  sb:ClearAllPoints(); sb:SetPoint("TOPRIGHT", h.root, "TOPRIGHT", -2, 0); sb:SetHeight(h.viewH)
  local th = max(24, floor(h.viewH * h.viewH / h.pageH))
  local span = h.pageH - h.viewH
  sb.thumb:ClearAllPoints()
  sb.thumb:SetPoint("TOPLEFT", sb, "TOPLEFT", 0, -floor((h.viewH - th) * off / span + 0.5))
  sb.thumb:SetHeight(th)
end

local function scrollBy(h, d)
  local span = max(0, (h.pageH or 0) - (h.viewH or 0))
  local off = max(0, min(span, (h.scroll or 0) - d * SCROLL_STEP))
  if off == (h.scroll or 0) then return end
  h.scroll = off
  placeAll(h)
end
M.HomeScroll = function(d) if M.home then scrollBy(M.home, d) end end

-- no tile on the page (locked): one line with the way back and the button
-- that unlocks; made only when it is needed
local function noTiles(h, show)
  local e = h.noTiles
  if not show then
    if e and e:IsShown() then e:Hide() end
    return
  end
  if not e then
    e = CreateFrame("Frame", nil, h.root)
    e:SetSize(440, 80)
    e.text = T.Text(e, SZ_ROW, "sub")
    e.text:SetWordWrap(true); e.text:SetJustifyH("CENTER"); e.text:SetSpacing(4)
    e.text:SetPoint("TOP", 0, 0); e.text:SetWidth(440)
    e.text:SetText("Every tile is off the Start page - arrange the tiles and drag them back from the tray, or put the page back with /midas tiles reset.")
    e.btn = T.Button(e, "Arrange tiles", 110, 22)
    e.btn:SetPoint("TOP", e.text, "BOTTOM", 0, -12)
    e.btn:SetScript("OnClick", function() M.TilesUnlock(true) end)
    h.noTiles = e
  end
  e:ClearAllPoints(); e:SetPoint("CENTER", h.root, "CENTER", 0, 0)
  e:Show()
end

-- The rows of the page: a row is 3 units of 4 grid columns; a low row has the
-- height of the top row of the four cards (r1), the tall rows share what is
-- left of the panel, each at least as tall as the bottom row at the window's
-- minimum size. Without a tall row the rows of a tile over two rows share it.
-- More than that (a third row): every row gives up height, the
-- tall ones stay 1.4 times a low one, down to ROW_FIT; only a page that is too
-- high even then gets a scroll bar (mouse wheel). Unlocked, the tray of hidden
-- tiles takes the bottom of the panel.
layout = function(h)
  local W, Hh = dims()
  local list = arrange()
  local sig = W .. "x" .. Hh .. (arranging and "u" or "") .. "@" .. (M.Theme.fontScale or 1) .. ":" .. sigOf(list)
  if h._lsig == sig then return end
  h._lsig, h.geoSig = sig, sig
  h._lw, h._lh = W, Hh
  local rows = flow(list)
  local view = Hh - (arranging and (TRAY_H + GUT) or 0)
  local ex = Hh - BASE_H
  local r1 = 150 + floor(ex * 0.25)
  local nT, nL, nH, lastTall, lastHigh = 0, 0, 0, nil, nil
  for k, row in ipairs(rows) do
    if row.tall then nT = nT + 1; lastTall = k else nL = nL + 1 end
    if row.high then nH = nH + 1; lastHigh = k end
  end
  local gaps = GUT * max(0, #rows - 1)
  local tallMin = R2_MIN - (arranging and (TRAY_H + GUT) or 0)
  local tallH, rest = 0, 0
  if nT > 0 then
    local free = view - nL * r1 - gaps
    tallH = max(tallMin, floor(free / nT))
    if tallH * nT < free then rest = free - tallH * nT end   -- the last tall row takes the odd pixels
  end
  local highH, highRest = r1, 0                       -- no tall row: the high ones grow
  if nT == 0 and nH > 0 then
    local free = view - (nL - nH) * r1 - gaps
    if free > nH * r1 then highH = floor(free / nH); highRest = free - highH * nH end
  end
  local pageH = nL * r1 + nT * tallH + rest + nH * (highH - r1) + highRest + gaps
  local avail = view - gaps
  -- larger text needs its lines: then a row keeps up to its usual 150
  local fit = max(ROW_FIT, min(150, floor(ROW_FIT * (M.Theme.fontScale or 1))))
  if pageH > view and avail >= #rows * fit then
    r1 = min(r1, max(fit, floor(avail / (nL + nT * 1.4))))
    highH, highRest = r1, 0
    if nT > 0 then
      tallH = floor((avail - nL * r1) / nT)
      rest = avail - nL * r1 - nT * tallH
    end
    pageH = nL * r1 + nT * tallH + rest + gaps
  end
  local scroll = pageH > view
  local Wc = scroll and (W - SCROLL_W) or W
  local col = (Wc - 11 * GUT) / 12
  local function cx(i) return floor(i * (col + GUT) + 0.5) end
  local function cw(i, n) return floor((i + n) * (col + GUT) - GUT + 0.5) - cx(i) end
  local out, shown, geo, y = {}, {}, {}, 0
  local hs = {}
  for k, row in ipairs(rows) do
    hs[k] = row.tall and (tallH + ((k == lastTall) and rest or 0))
      or row.high and (highH + ((k == lastHigh) and highRest or 0)) or r1
  end
  for k, row in ipairs(rows) do
    local cells = { y = y, h = hs[k] }
    for i, cell in ipairs(row) do
      local e = cell.e
      local rh = hs[k] + ((HIGH[e.size] > 1) and GUT + hs[k + 1] or 0)
      if not h.cards[e.id] then makeTile(h, e.def) end
      local x, w = cx(cell.u * 4), cw(cell.u * 4, SPAN[e.size] * 4)
      cells[i] = { id = e.id, x = x, w = w, y = y, h = rh }
      shown[e.id] = true
      geo[e.id] = { w = w, h = rh }
      if LAY[e.id] then LAY[e.id](h, w, rh) end
    end
    out[k] = cells
    y = y + hs[k] + GUT
  end
  for id, c in pairs(h.cards) do
    local want = shown[id] == true
    if c:IsShown() ~= want then c:SetShown(want) end
  end
  h.rows, h.tileGeo, h.pageH, h.viewH = out, {}, pageH, view
  for id, g in pairs(geo) do
    h.tileGeo[id] = { heroW = g.w, trW = g.w, mapW = g.w, mvW = g.w, r1 = g.h, r2 = g.h, w = g.w, h = g.h }
  end
  -- the four cards' sizes in one table (the loading layers; a hidden card
  -- keeps the place it would have without a layout)
  local function gw(id, n) return geo[id] and geo[id].w or cw(0, n) end
  h.geo = { heroW = gw("hero", 8), r1 = (geo.hero and geo.hero.h) or (geo.trading and geo.trading.h) or r1,
            trW = gw("trading", 4), mapW = gw("map", 8),
            r2 = (geo.map and geo.map.h) or (geo.moves and geo.moves.h) or max(tallMin, view - r1 - GUT),
            mvW = gw("moves", 4) }
  -- scrolling: the wheel on the page, the cards cut at its edges
  if scroll then
    scrollBar(h)
    h.scroll = min(h.scroll or 0, pageH - view)
  else
    h.scroll = 0
  end
  local root = h.root
  if (h._clip or false) ~= scroll then
    h._clip = scroll
    if root.SetClipsChildren then root:SetClipsChildren(scroll) end
    if root.EnableMouseWheel then root:EnableMouseWheel(scroll) end
    if scroll and not h._wheel then
      h._wheel = true
      root:SetScript("OnMouseWheel", function(_, d) scrollBy(h, d) end)
    end
  end
  noTiles(h, #rows == 0 and not arranging)
  placeAll(h)
end

-- ===== refresh: hero ==========================================================
local LEG_LABEL = { Money = "Gold", Auctions = "On AH" }

local function refreshHero(h, mo)
  local hm = mo.hero
  local total = hm.total
  if total > 0 then
    h.nwTotal:SetText(M.MoneyPlain(total)); colorize(h.nwTotal, C.accent)
  else
    h.nwTotal:SetText(MINUS); colorize(h.nwTotal, C.muted)
  end
  local function pill(p, ref, label)
    if not (ref and total > 0) then p:Hide(); return 0 end
    local d = total - ref
    local rgb = (d > 0) and C.green or (d < 0) and C.red or C.sub
    local txt = label .. "  " .. signedMoney(d, true)
    if ref > 0 and abs(d / ref) >= 0.005 then txt = txt .. "  " .. pct(d / ref) end
    p:Show()
    return p:Set(txt, rgb)
  end
  local today = mo.today
  local n1 = pill(h.nwPill1, hm.prev,
    (hm.prevDay == today - 1) and "today" or ("since " .. (hm.prevDay and M.DayLabel(hm.prevDay) or "")))
  local span = hm.ref and (today - hm.ref) or 7
  if hm.refT and hm.prevDay and hm.ref < hm.prevDay then pill(h.nwPill2, hm.refT, span .. " days") else h.nwPill2:Hide() end
  if n1 == 0 then
    h.nwPill2:Hide()
    if total > 0 then h.nwPill1:Show(); h.nwPill1:Set("first snapshot today", C.sub, nil, 0.08) end
  end

  -- why it moved
  local at = hm.at
  if at then
    local function part(label, v)
      local rgb = (v > 0) and C.green or (v < 0) and C.red or C.sub
      return label .. " " .. hex(rgb) .. signedMoney(v, true) .. "|r"
    end
    local parts = { part("market", at.market), part("stock", at.stock), part("gold", at.gold) }
    local tailTxt = ""
    if abs(at.residual or 0) >= 1000 and abs(at.residual) >= 0.05 * max(1, abs(at.dTotal)) then
      parts[#parts + 1] = part("other", at.residual)
    end
    h.attr:SetText(table.concat(parts, " \194\183 ") .. tailTxt)
    -- "other" is the first to go when the line runs out of room (the hover has it)
    if #parts == 4 and h.attr:GetStringWidth() > h.compW then
      parts[4] = nil
      h.attr:SetText(table.concat(parts, " \194\183 ") .. tailTxt)
    end
    h.attr:Show(); h.attr.btn:Show()
  else
    h.attr:SetText(""); h.attr.btn:Hide()
  end

  -- composition: always gold and the AH, plus the biggest other class
  local nw = mo.nw
  local cls = (nw and nw.classes) or {}
  local cc = M.CLASS_COLOR or {}
  local segs, x = {}, 0
  for _, name in ipairs(M.ASSET_ORDER or { "Money" }) do
    local v = cls[name] or 0
    if v > 0 and total > 0 then segs[#segs + 1] = { name = name, v = v } end
  end
  for i, s in ipairs(segs) do
    local t = h.compSeg[i]
    if not t then t = h.cards.hero:CreateTexture(nil, "OVERLAY"); h.compSeg[i] = t end
    local w = (i == #segs) and (h.compW - x) or floor(h.compW * s.v / total + 0.5)
    w = max(0, min(w, h.compW - x))
    local rgb = C[cc[s.name] or "muted"] or C.muted
    t:SetColorTexture(rgb[1], rgb[2], rgb[3], 0.95)
    t:ClearAllPoints(); t:SetPoint("TOPLEFT", h.compBg, "TOPLEFT", x, 0); t:SetSize(max(1, w), 6)
    t:SetShown(w >= 1)
    x = x + w
  end
  for i = #segs + 1, #h.compSeg do h.compSeg[i]:Hide() end
  h.compBg:SetShown(#segs > 0)
  -- the biggest other class first, then gold and the AH (what is left out
  -- for room is in the bar and the Net Worth tab)
  local leg = {}
  local best
  for _, s in ipairs(segs) do
    if s.name ~= "Money" and s.name ~= "Auctions" and (not best or s.v > best.v) then best = s end
  end
  if best then leg[#leg + 1] = best end
  if (cls.Money or 0) > 0 then leg[#leg + 1] = { name = "Money", v = cls.Money } end
  if (cls.Auctions or 0) > 0 then leg[#leg + 1] = { name = "Auctions", v = cls.Auctions } end
  local lx = 0
  for i = 1, 3 do
    local L = h.compLeg[i]
    if not L then
      L = { sw = h.cards.hero:CreateTexture(nil, "ARTWORK"), fs = T.Text(h.cards.hero, SZ_LABEL, "sub") }
      L.sw:SetSize(6, 6)
      h.compLeg[i] = L
    end
    local s = leg[i]
    local shown = false
    if s then
      local rgb = C[cc[s.name] or "muted"] or C.muted
      L.sw:SetColorTexture(rgb[1], rgb[2], rgb[3], 1)
      local extra = ""
      if s.name == "Money" and (hm.mail or 0) >= 10000 then
        extra = " " .. hex(C.muted) .. "(" .. short(hm.mail) .. " in mail)|r"
      end
      L.fs:SetText((LEG_LABEL[s.name] or s.name) .. " " .. hex(C.text) .. short(s.v) .. "|r" .. extra)
      local w = 10 + L.fs:GetStringWidth()
      if lx + w <= h.compW then
        L.sw:ClearAllPoints(); L.sw:SetPoint("TOPLEFT", h.compBg, "BOTTOMLEFT", lx, -9)
        L.fs:ClearAllPoints(); L.fs:SetPoint("LEFT", L.sw, "RIGHT", 4, 0)
        lx = lx + w + 12
        shown = true
      end
    end
    L.sw:SetShown(shown); L.fs:SetShown(shown)
  end
  if M.RenderWorthSpark then M.RenderWorthSpark(h.spark) end
  local d0, d1 = h.spark._d0, h.spark._d1
  h.cards.hero.ctx:SetText((d0 and d1 and d1 > d0) and ("chart " .. (d1 - d0 + 1) .. " days") or "")
end

-- ===== refresh: trading =======================================================
local KINDV = { sold = { "sold", "green" }, bought = { "bought", "red" }, returned = { "back", "sub" } }

local function trRow(h, i)
  local r = h.tr.rows[i]
  if r then return r end
  local card = h.cards.trading
  r = CreateFrame("Button", nil, card)
  r:SetFrameLevel(card:GetFrameLevel() + 4)
  r.date = T.Text(r, SZ_ROW, "muted"); r.date:SetPoint("LEFT", 0, 0); T.Dense(r.date)
  r.pill = newPill(r); r.pill:SetPoint("LEFT", 44, 0)
  r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(14, 14); r.icon:SetPoint("LEFT", 96, 0)
  r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  r.val = T.Text(r, SZ_ROW, "text", T.FONT_MED); r.val:SetPoint("RIGHT", 0, 0); r.val:SetJustifyH("RIGHT")
  r.val:SetWidth(56)
  -- the count has its own field: a long name gets cut, the count never
  r.cnt = T.Text(r, SZ_ROW, "muted"); r.cnt:SetPoint("RIGHT", r.val, "LEFT", -6, 0); r.cnt:SetJustifyH("RIGHT")
  r.name = T.Text(r, SZ_ROW, "text")
  r.name:SetPoint("LEFT", r.icon, "RIGHT", 5, 0); r.name:SetPoint("RIGHT", r.cnt, "LEFT", -4, 0)
  r.name:SetJustifyH("LEFT")
  wireItem(r)
  h.tr.rows[i] = r
  return r
end

local function refreshTrading(h, mo, w, hgt)
  local td = mo.trading
  local sm = td.sm
  local p = h.tr.pnl
  p.lbl:SetText("NET P/L \194\183 " .. td.days .. "D")
  if sm and (sm.sold + sm.bought) > 0 then
    p.val:SetText(signedMoney(sm.net, true)); colorize(p.val, (sm.net > 0) and C.green or (sm.net < 0) and C.red or C.sub)
    p.sub:SetText(sm.sold .. " sold" .. DOT .. sm.bought .. " bought")
  else
    p.val:SetText(MINUS); colorize(p.val, C.muted)
    p.sub:SetText("no trades in the window")
  end
  local s = h.tr.st
  s.lbl:SetText("SELL-THROUGH \194\183 " .. td.s60days .. "D")
  if td.rate then
    local rgb = (td.rate >= 0.6) and C.green or (td.rate >= 0.35) and C.accent or C.red
    s.val:SetText(string.format("%.0f%%", td.rate * 100)); colorize(s.val, rgb)
    s.sub:SetText(td.s60.sold .. " sold" .. DOT .. td.s60.ret .. " back")
    local bw = h.tr.barBg:GetWidth()
    h.tr.barBg:Show(); h.tr.bar:Show()
    h.tr.bar:ClearAllPoints(); h.tr.bar:SetPoint("TOPLEFT", h.tr.barBg, "TOPLEFT", 0, 0)
    h.tr.bar:SetSize(max(1, floor(bw * min(1, td.rate) + 0.5)), 4)
    h.tr.bar:SetColorTexture(rgb[1], rgb[2], rgb[3], 1)
  else
    s.val:SetText(MINUS); colorize(s.val, C.muted)
    s.sub:SetText("too few auctions yet")
    h.tr.barBg:Hide(); h.tr.bar:Hide()
  end
  -- latest trades
  local _, _, rTop, rP = trGeo()
  local nRows = max(1, floor((hgt - rTop - 6) / rP))
  local list = td.trades
  local rowW = w - 2 * PAD
  for i = 1, max(nRows, #h.tr.rows) do
    local e = (i <= nRows) and list[i] or nil
    if i <= nRows then
      local r = trRow(h, i)
      place(r, PAD, rTop + (i - 1) * rP, rowW, rP - 1)
      -- a narrow card gives the item name the room of the date column
      local showDate = rowW >= 330
      r.pill:ClearAllPoints(); r.pill:SetPoint("LEFT", showDate and 44 or 0, 0)
      r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", showDate and 96 or 52, 0)
      if e then
        local k = KINDV[e.kind]
        r.date:SetText(M.DayLabel(e.day or mo.today)); r.date:SetShown(showDate)
        r.pill:Set(k[1], C[k[2]], 46); r.pill:Show()
        local key = e.id and tostring(e.id) or nil
        r.icon:SetTexture(key and itemIcon(key) or QMARK); r.icon:Show()
        setName(r.name, key, e.name)
        r.cnt:SetText(((e.count or 1) > 1) and ("\195\151" .. e.count) or "")
        if e.kind == "returned" then r.val:SetText("")
        else
          r.val:SetText(((e.kind == "sold") and "+" or MINUS) .. short(e.amt)); colorize(r.val, C[k[2]])
        end
        r.key = key
        r:Show()
      else
        r:Hide(); r.key = nil
      end
    elseif h.tr.rows[i] then
      h.tr.rows[i]:Hide(); h.tr.rows[i].key = nil
    end
  end
  h.tr.empty:ClearAllPoints()
  h.tr.empty:SetPoint("TOPLEFT", h.cards.trading, "TOPLEFT", PAD, -(rTop + 2)); h.tr.empty:SetWidth(rowW)
  h.tr.empty:SetShown(#list == 0)
end

-- ===== refresh: watchlist map =================================================
local TILE_W, TILE_H, TGAP = 44, 50, 4

-- fill colour + alpha and the label colour of one tile
local function tileLook(it)
  local pd = pickD()
  if it.unwatched then return C.bg2, 0.45, C.muted end
  if not it.d then return C.bg2, 0.55, C.muted end
  local a = abs(it.d)
  if a < pd then return mix(C.bg2, C.sub, 0.08), 1, C.sub end
  if it.d < 0 then return mix(C.bg2, C.green, 0.24 + 0.46 * min(1, (a - pd) / 0.40)), 1, C.text end
  -- over Fair: one tint per distance for every tile (the same +35% must look
  -- the same); what you own and could sell carries the gold dot instead
  return mix(C.bg2, C.red, 0.14 + 0.28 * min(1, (a - pd) / 0.60)), 1, C.text
end

local function mapTip(self)
  local it = self.item
  if not it then return end
  local h = M.home
  -- the full tooltip (Midas lines + price chart): a tile shows only a percent
  if M.ShowItemTip then M.ShowItemTip(it.key, true) end
  -- the card header reads the hovered item, names without the tooltip
  local card = h.cards.map
  local qc = M.ItemQualityColor(it.key)
  local nm = string.format("|cff%02x%02x%02x%s|r", floor(qc.r * 255), floor(qc.g * 255), floor(qc.b * 255), M.ItemName(it.key) or "?")
  -- numbers first: a long name is what gets cut
  local s
  if it.unwatched then s = "removed - click to undo" .. DOT .. nm
  elseif it.m and it.m.cur and it.m.fair and it.d then
    local rgb = (abs(it.d) < pickD()) and C.sub or ((it.d < 0) and C.green or C.red)
    s = hex(rgb) .. pct(it.d, false, false, true) .. "|r" .. DOT .. "now " .. short(it.m.cur) .. DOT .. "Fair "
      .. short(it.m.fair) .. DOT .. nm
  else s = "not in the newest scan" .. DOT .. nm end
  card.ctx:SetText(s)
  h.map.hovering = true
end
local function mapLeave()
  local h = M.home
  if h and h.map.hovering then
    h.map.hovering = nil
    h.cards.map.ctx:SetText(h.map.ctxText or "")
  end
end

local function mapTile(h, i)
  local tl = h.map.tiles[i]
  if tl then return tl end
  local card = h.cards.map
  tl = CreateFrame("Button", nil, card)
  tl:SetFrameLevel(card:GetFrameLevel() + 4)
  tl.bg = tl:CreateTexture(nil, "BACKGROUND"); tl.bg:SetAllPoints()
  tl.rim = tl:CreateTexture(nil, "BORDER")
  tl.icon = tl:CreateTexture(nil, "ARTWORK")
  tl.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  tl.fs = T.Text(tl, SZ_LABEL, "text", T.FONT_SEMI)
  tl.fs:SetPoint("BOTTOM", 0, 5); tl.fs:SetJustifyH("CENTER")
  tl.more = T.Text(tl, SZ_ROW, "sub", T.FONT_SEMI); tl.more:SetPoint("CENTER", 0, 5)
  tl.cap = T.Text(tl, SZ_LABEL, "muted"); tl.cap:SetPoint("BOTTOM", 0, 5)
  T.Dense(tl.fs, tl.more, tl.cap)
  -- the gold dot: you hold this and it trades well over Fair (= SELL)
  tl.dotBg = tl:CreateTexture(nil, "OVERLAY", nil, 1); tl.dotBg:SetTexture(CIRCLE)
  tl.dotBg:SetVertexColor(C.bg0[1], C.bg0[2], C.bg0[3], 1); tl.dotBg:SetSize(10, 10); tl.dotBg:SetPoint("TOPRIGHT", -1, -1)
  tl.dot = tl:CreateTexture(nil, "OVERLAY", nil, 2); tl.dot:SetTexture(CIRCLE)
  tl.dot:SetVertexColor(C.accent[1], C.accent[2], C.accent[3], 1); tl.dot:SetSize(6, 6); tl.dot:SetPoint("CENTER", tl.dotBg, "CENTER", 0, 0)
  wireItem(tl, mapTip)
  tl.onLeave = mapLeave
  h.map.tiles[i] = tl
  return tl
end

local function tileClick(self, mouse)
  local it = self.item
  if arranging then return end
  if it and it.unwatched then
    -- undo: the item goes back on the watchlist, in the same place
    M.ToggleWatch(it.key)
    M.home.unwatched[it.key] = nil
    M.RefreshHome()
    return
  end
  -- a right-click opens the item menu like on every item (itemClick); Remove
  -- from watchlist there takes the tile off the map
  itemClick(self, mouse)
end

local function refreshMap(h, mo, w, hgt)
  local card = h.cards.map
  local mp = mo.map
  local items = {}
  for i, it in ipairs(mp.items) do items[i] = it end
  local n = #items
  local ctx
  if n == 0 then ctx = ""
  elseif mo.moves.noScan then ctx = n .. " items" .. DOT .. "no prices yet - scan the AH"
  elseif mo.moves.stale then
    ctx = hex(C.red) .. "scan " .. mo.moves.stale .. " days old|r" .. DOT .. hex(C.green) .. mp.cheap .. " cheap|r"
      .. DOT .. hex(C.accent) .. mp.toSell .. " to sell|r"
  else
    ctx = n .. " items" .. DOT .. hex(C.green) .. mp.cheap .. " cheap|r" .. DOT .. hex(C.accent) .. mp.toSell .. " to sell|r"
    if mp.notListed > 0 then ctx = ctx .. DOT .. mp.notListed .. " not listed" end
  end
  -- legend: under Fair .. over Fair on something you own
  local stops = { -0.55, -0.30, 0, 0.30, 0.55 }
  h.map.legSell:ClearAllPoints(); h.map.legSell:SetPoint("RIGHT", card, "TOPRIGHT", -(PAD + 80), -16)
  h.map.legDot:ClearAllPoints(); h.map.legDot:SetPoint("RIGHT", h.map.legSell, "LEFT", -4, 0)
  h.map.legR:ClearAllPoints(); h.map.legR:SetPoint("RIGHT", h.map.legDot, "LEFT", -12, 0)
  h.map.legDot:SetShown(n > 0); h.map.legSell:SetShown(n > 0)
  for i = 5, 1, -1 do
    local sw = h.map.leg[i]
    local rgb = tileLook({ d = stops[i] })
    sw:SetColorTexture(rgb[1], rgb[2], rgb[3], 1)
    sw:ClearAllPoints()
    if i == 5 then sw:SetPoint("RIGHT", h.map.legR, "LEFT", -5, 0)
    else sw:SetPoint("RIGHT", h.map.leg[i + 1], "LEFT", -1, 0) end
    sw:SetShown(n > 0)
  end
  h.map.legL:ClearAllPoints(); h.map.legL:SetPoint("RIGHT", h.map.leg[1], "LEFT", -5, 0)
  h.map.legL:SetShown(n > 0); h.map.legR:SetShown(n > 0)
  -- the context stops short of the legend
  local legLeft = w - (PAD + 80) - h.map.legSell:GetStringWidth() - 4 - 7 - 12 - h.map.legR:GetStringWidth()
    - 5 - 5 * 13 - 5 - h.map.legL:GetStringWidth()
  local titleEnd = PAD + 12 + card.title:GetStringWidth() + 10
  -- a narrow card has no room for the legend: the context takes the row
  if n > 0 and legLeft - titleEnd < 60 then
    h.map.legDot:Hide(); h.map.legSell:Hide(); h.map.legL:Hide(); h.map.legR:Hide()
    for i = 1, 5 do h.map.leg[i]:Hide() end
    -- the context then stops 8 px short of the link at the right end of the row
    legLeft = w - PAD - (card.go and card.go:GetStringWidth() or 0) + 4
  end
  local ctxMax = legLeft - titleEnd - 12
  card.ctx:SetText(ctx)
  if card.ctx:GetStringWidth() > ctxMax then
    local short = hex(C.green) .. mp.cheap .. " cheap|r" .. DOT .. hex(C.accent) .. mp.toSell .. " to sell|r"
    if mo.moves.stale then ctx = hex(C.red) .. "scan " .. mo.moves.stale .. " days old|r" .. DOT .. short
    else ctx = n .. " items" .. DOT .. short end
    card.ctx:SetText(ctx)
    -- still too long (a small tile): the counts only
    if card.ctx:GetStringWidth() > ctxMax then
      ctx = short
      card.ctx:SetText(ctx)
    end
  end
  card.ctx:SetWidth(max(40, ctxMax))
  card.ctx:SetJustifyH("LEFT")
  h.map.ctxText = ctx

  -- grid: tiles grow (up to 1.45x) while everything still fits
  local aw = w - 2 * PAD
  local ah = hgt - HEAD - 8
  local s, cols, rows = 1, 1, 1
  for _, sc in ipairs({ 1.45, 1.35, 1.25, 1.15, 1.05, 1 }) do
    cols = max(1, floor((aw + TGAP) / (TILE_W * sc + TGAP)))
    rows = max(1, floor((ah + TGAP) / (TILE_H * sc + TGAP)))
    s = sc
    if cols * rows >= n then break end
  end
  local tw = floor((aw - (cols - 1) * TGAP) / cols)
  local th = floor(TILE_H * s)
  local cap = cols * rows
  -- too many: keep the strongest signals of both ends (>= 3 a side when
  -- there are), collapse the rest into "+N more" and "+N not listed" tiles
  local tail = {}
  if n > cap then
    local listedI, unl = {}, {}
    for _, it in ipairs(items) do if it.d or it.unwatched then listedI[#listedI + 1] = it else unl[#unl + 1] = it end end
    -- a stable pick of the unlisted ones (the watchlist comes in pairs() order)
    table.sort(unl, function(a, b)
      local an, bn = tostring(M.ItemName(a.key)), tostring(M.ItemName(b.key))
      if an ~= bn then return an < bn end
      return a.key < b.key
    end)
    local slots = cap - ((#unl > 0) and 1 or 0) - 1
    local pd = pickD()
    local function strength(it) return it.unwatched and 9 or (it.d and abs(it.d) or 0) end
    local lo, hi = {}, {}
    for _, it in ipairs(listedI) do
      if it.d and it.d <= -pd then lo[#lo + 1] = it elseif it.d and it.d >= pd then hi[#hi + 1] = it end
    end
    table.sort(lo, function(a, b)
      if a.d ~= b.d then return a.d < b.d end
      return a.key < b.key
    end)
    table.sort(hi, function(a, b)
      if a.owned ~= b.owned then return a.owned and true or false end
      if a.d ~= b.d then return a.d > b.d end
      return a.key < b.key
    end)
    local keep, kept = {}, 0
    for i = 1, min(3, #lo) do keep[lo[i]] = true; kept = kept + 1 end
    for i = 1, min(3, #hi) do keep[hi[i]] = true; kept = kept + 1 end
    table.sort(listedI, function(a, b)
      if strength(a) ~= strength(b) then return strength(a) > strength(b) end
      return a.key < b.key
    end)
    for _, it in ipairs(listedI) do
      if kept >= slots then break end
      if not keep[it] then keep[it] = true; kept = kept + 1 end
    end
    local sel, more = {}, 0
    for _, it in ipairs(items) do
      if keep[it] then sel[#sel + 1] = it elseif it.d or it.unwatched then more = more + 1 end
    end
    -- room left (few priced items, e.g. before the first scan): show unlisted
    -- items as dimmed icons too, only the rest goes into the collector
    local free = cap - #sel - ((more > 0) and 1 or 0)
    local unlLeft = #unl
    if unlLeft > free then free = free - 1 end
    for i = 1, min(free, #unl) do sel[#sel + 1] = unl[i]; unlLeft = unlLeft - 1 end
    items = sel
    if more > 0 then tail[#tail + 1] = { more = more, cap = "more", tab = true } end
    if unlLeft > 0 then tail[#tail + 1] = { more = unlLeft, cap = "not listed", tab = true } end
  end
  table.sort(items, function(a, b)
    local ad, bd = a.d, b.d
    if (ad ~= nil) ~= (bd ~= nil) then return ad ~= nil end
    if ad and bd and ad ~= bd then return ad < bd end
    local an, bn = tostring(M.ItemName(a.key)), tostring(M.ItemName(b.key))
    if an ~= bn then return an < bn end
    return a.key < b.key
  end)
  for _, t in ipairs(tail) do items[#items + 1] = t end
  local iconS = floor(26 * s + 0.5)
  local shown = #items
  for i = 1, max(shown, #h.map.tiles) do
    local it = items[i]
    if it then
      local tl = mapTile(h, i)
      place(tl, PAD + ((i - 1) % cols) * (tw + TGAP), HEAD + floor((i - 1) / cols) * (th + TGAP), tw, th)
      if it.more then
        tl.bg:SetColorTexture(C.bg2[1], C.bg2[2], C.bg2[3], 0.8)
        tl.rim:Hide(); tl.icon:Hide(); tl.fs:Hide(); tl.dot:Hide(); tl.dotBg:Hide()
        tl.more:SetText("+" .. it.more); tl.more:Show()
        tl.cap:SetText(it.cap); tl.cap:Show()
        tl.key, tl.item = nil, nil
        tl:SetAlpha(1)
        tl:SetScript("OnClick", function() if not arranging then M.SelectTab(M.TAB.Watchlist) end end)
      else
        local bg, ba, lc = tileLook(it)
        tl.bg:SetColorTexture(bg[1], bg[2], bg[3], ba)
        local qc = M.ItemQualityColor(it.key)
        tl.rim:SetColorTexture(qc.r, qc.g, qc.b, (it.d and not it.unwatched) and 0.85 or 0.30)
        tl.rim:ClearAllPoints(); tl.rim:SetPoint("TOP", 0, -4); tl.rim:SetSize(iconS + 2, iconS + 2)
        tl.icon:ClearAllPoints(); tl.icon:SetPoint("TOP", 0, -5); tl.icon:SetSize(iconS, iconS)
        tl.icon:SetTexture(itemIcon(it.key))
        tl.icon:SetVertexColor(1, 1, 1, (it.d and not it.unwatched) and 1 or 0.4)
        tl.icon:Show(); tl.rim:Show()
        if it.unwatched then tl.fs:SetText("undo")
        elseif it.d then tl.fs:SetText(pct(it.d, false, false, true))
        else tl.fs:SetText(MINUS) end
        local dot = it.owned and not it.unwatched and it.d ~= nil
        tl.dot:SetShown(dot); tl.dotBg:SetShown(dot)
        colorize(tl.fs, lc)
        tl.fs:Show(); tl.more:Hide(); tl.cap:Hide()
        tl.key, tl.item = it.key, it
        tl:SetAlpha(mo.moves.stale and 0.55 or 1)
        tl:SetScript("OnClick", tileClick)
      end
      tl:Show()
    elseif h.map.tiles[i] then
      h.map.tiles[i]:Hide(); h.map.tiles[i].key, h.map.tiles[i].item = nil, nil
    end
  end
  h.map.empty:ClearAllPoints()
  h.map.empty:SetPoint("TOPLEFT", card, "TOPLEFT", 40, -(HEAD + 24)); h.map.empty:SetWidth(w - 80)
  h.map.empty:SetShown(n == 0)
end

-- ===== refresh: next moves ====================================================
local VERB = { sell = { "SELL", "red" }, buy = { "BUY", "green" }, undercut = { "UNDERCUT", "purple" },
               alert = { "ALERT", "accent" } }
local MV_ROWH = 32

-- the item's price at a neutral auction house, from your own scans there;
-- older than two weeks it is no help for a decision today
local NEUTRAL_FRESH = 14
local function neutralNow(key)
  if not M.NeutralPrice then return nil end
  local cur, ts = M.NeutralPrice(key)
  if not cur then return nil end
  local txt, days = M.NeutralAge(ts)
  if days > NEUTRAL_FRESH then return nil end
  return cur, txt
end
local function neutralTip(key)
  local cur, age = neutralNow(key)
  if cur then tipKV("Neutral AH (" .. (age == "today" and age or age .. " ago") .. ")", M.MoneyPlain(cur), C.neutral) end
end

local function moveTip(self)
  local e = self.move
  if not e then return end
  local qc = M.ItemQualityColor(e.key)
  tipOpen(self, M.ItemName(e.key) or e.key, { qc.r, qc.g, qc.b })
  if e.kind == "sell" then
    tipKV("You hold", tostring(e.qty))
    local who = {}
    for name, q in pairs(e.who or {}) do who[#who + 1] = name .. " " .. q end
    table.sort(who)
    if #who > 0 then tipLine(table.concat(who, ", "), C.muted, true) end
    tipKV("Now / Fair", M.MoneyPlain(e.m.cur) .. " / " .. M.MoneyPlain(e.m.fair))
    neutralTip(e.key)
    tipKV("List at or under", M.MoneyPlain(e.ask), C.accent)
    if e.m.liqLabel then tipKV("Moves", e.m.liqLabel) end
    tipLine("Asks far above Fair rarely sell; at most 15% over Fair keeps the odds up. Post what the market takes per day.", C.muted, true)
  elseif e.kind == "buy" then
    tipKV("Now / Fair", M.MoneyPlain(e.m.cur) .. " / " .. M.MoneyPlain(e.m.fair))
    neutralTip(e.key)
    tipKV("Margin per unit (after cut)", M.MoneyPlain(e.unit), C.green)
    if e.m.liqLabel then tipKV("Moves", e.m.liqLabel) end
    if e.new then tipLine("Not on your watchlist yet - right-click to add it.", C.muted, true) end
  elseif e.kind == "undercut" then
    tipKV("Your ask", M.MoneyPlain(e.ask))
    tipKV("Cheapest now", M.MoneyPlain(e.cur), C.red)
    tipKV("Listing of", e.who .. string.format(" (as of %.0fh ago)", e.seenH))
    tipLine("Cancel and repost at or under the new price, or wait it out if it sells slowly anyway.", C.muted, true)
  else
    tipKV("Limit", ((e.side == "below") and "below " or "above ") .. M.MoneyPlain(e.limit or 0))
    tipKV("Now", e.cur and M.MoneyPlain(e.cur) or "not in the newest scan")
    if e.hit then tipLine("Fired " .. date("%b %d ", e.ts) .. M.Clock(e.ts) .. ".", C.accent)
    elseif e.past then tipLine("Fired earlier and still past the limit.", C.sub)
    elseif e.dist then tipLine(string.format("%.0f%% away from the limit.", e.dist * 100), C.sub) end
  end
  tipLine("Click: chart    Right-click: item menu", C.muted)
  GameTooltip:Show()
end

local function moveRow(h, i)
  local r = h.mv.rows[i]
  if r then return r end
  local card = h.cards.moves
  r = CreateFrame("Button", nil, card)
  r:SetFrameLevel(card:GetFrameLevel() + 4)
  r.pill = newPill(r); r.pill:SetPoint("TOPLEFT", 0, -1)
  r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(16, 16); r.icon:SetPoint("TOPLEFT", 64, -1)
  r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  r.val = T.Text(r, SZ_ROW, "text", T.FONT_MED); r.val:SetPoint("TOPRIGHT", 0, -3); r.val:SetJustifyH("RIGHT")
  -- both anchors on the top edge: the height stays the text's own
  r.name = T.Text(r, SZ_ROW, "text")
  r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, -2); r.name:SetPoint("TOPRIGHT", r.val, "TOPLEFT", -8, 0)
  r.name:SetJustifyH("LEFT")
  r.why = T.Text(r, SZ_LABEL, "muted")
  r.why:SetPoint("TOPLEFT", 64, -19); r.why:SetPoint("TOPRIGHT", 0, -19); r.why:SetJustifyH("LEFT")
  T.Dense(r.val, r.name, r.why)
  wireItem(r, moveTip)
  h.mv.rows[i] = r
  return r
end

local function chip(h, i)
  local c = h.mv.chips[i]
  if c then return c end
  c = linkText(h.cards.moves, SZ_LABEL, "muted")
  h.mv.chips[i] = c
  return c
end

local function neutralWhy(key)
  local cur = neutralNow(key)
  return cur and DOT .. hex(C.neutral) .. "neutral " .. short(cur) .. "|r" or ""
end

-- the longest of the texts that fits the row (the hover has it all)
local function setFitting(fs, w, ...)
  for i = 1, select("#", ...) do
    fs:SetText((select(i, ...)))
    if ((fs.GetUnboundedStringWidth or fs.GetStringWidth)(fs) or 0) <= w then return end
  end
end

local function refreshMoves(h, mo, w)
  local card = h.cards.moves
  local mv = mo.moves
  local rowW = w - 2 * PAD
  local stale = mv.stale
  for i = 1, max(#mv.list, #h.mv.rows) do
    local e = mv.list[i]
    if e then
      local r = moveRow(h, i)
      place(r, PAD, HEAD + (i - 1) * MV_ROWH, rowW, MV_ROWH - 2)
      local v = VERB[e.kind]
      r.pill:Set(v[1], C[v[2]], 58)
      r.icon:SetTexture(itemIcon(e.key))
      setName(r.name, e.key)
      local why, val, vrgb = "", "", C.text
      local why2, why3
      if e.kind == "sell" then
        val, vrgb = LEQ .. " " .. short(e.ask), C.accent
        local over, neu = pct(e.prem, false, true, true) .. " over Fair", neutralWhy(e.key)
        why = e.qty .. " held" .. DOT .. over .. neu
        if neu ~= "" then why2, why3 = over .. neu, neu:sub(#DOT + 1) end
      elseif e.kind == "buy" then
        val, vrgb = "+" .. short(e.unit) .. " ea", C.green
        local under, neu = pct(e.m.delta, false, true, true) .. " under Fair", neutralWhy(e.key)
        why = under .. neu
        if neu ~= "" then why2, why3 = why, neu:sub(#DOT + 1) end
        if e.m.liqLabel == "Slow" or e.m.liqLabel == "Illiquid" then why = why .. DOT .. e.m.liqLabel:lower() end
        if e.new then why = why .. DOT .. "new" end
      elseif e.kind == "undercut" then
        val, vrgb = "by " .. short(e.ask - e.cur), C.purple
        why = string.format("seen %.0fh ago", e.seenH) .. DOT .. "now " .. short(e.cur)
      else
        why = ((e.side == "below") and "below " or "above ") .. short(e.limit or 0)
        if e.hit then val, vrgb = "hit", C.accent
        elseif e.past then val, vrgb = "past limit", C.sub
        else val, vrgb = pct(e.dist, true, true) .. " away", C.sub end
      end
      r.val:SetText(val); colorize(r.val, vrgb)
      setFitting(r.why, rowW - 64, why, why2 or why, why3 or why)
      local dim = stale and (e.kind == "sell" or e.kind == "buy" or e.kind == "undercut")
      r:SetAlpha(dim and 0.5 or 1)
      r.key, r.move = e.key, e
      r:Show()
    elseif h.mv.rows[i] then
      h.mv.rows[i]:Hide(); h.mv.rows[i].key, h.mv.rows[i].move = nil, nil
    end
  end
  -- footer: at most two notes - scan age, more hits, the alert list
  local chips = {}
  if stale then chips[#chips + 1] = { "scan " .. stale .. " days old", C.red } end
  if mv.extraHits > 0 then chips[#chips + 1] = { "+" .. mv.extraHits .. " hits  \226\128\186", C.accent, nil, true } end
  local alertTxt
  if mv.armed > 0 then alertTxt = (mv.armed == 1) and "1 alert armed" or (mv.armed .. " alerts armed")
  elseif #mv.hits + #mv.rest > 0 then alertTxt = "all alerts"
  else alertTxt = "set a price alert" end
  chips[#chips + 1] = { alertTxt .. "  \226\128\186", C.muted, nil, true }
  for i = #chips, 3, -1 do chips[i] = nil end
  local x = PAD
  for i = 1, max(#chips, #h.mv.chips) do
    local d = chips[i]
    local c = (d or h.mv.chips[i]) and chip(h, i)
    if d then
      c:SetText(d[1]); colorize(c, d[2])
      c:ClearAllPoints(); c:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", x, 9)
      x = x + c:GetStringWidth() + 14
      c.btn:SetScript("OnEnter", d[3])
      c.btn:SetScript("OnClick", d[4] and function() if M.Go and not arranging then M.Go("alerts") end end or nil)
      c:Show(); c.btn:Show()
    elseif c then
      c:Hide(); c.btn:Hide()
    end
  end
  -- empty states
  h.mv.empty:ClearAllPoints()
  h.mv.empty:SetPoint("TOPLEFT", card, "TOPLEFT", PAD, -(HEAD + 4)); h.mv.empty:SetWidth(rowW)
  if #mv.list == 0 then
    if mv.noScan then
      h.mv.empty:SetText("Scan the auction house once - sell ideas from your bags, bargains on your watchlist and your price alerts line up here.")
    else
      h.mv.empty:SetText("Nothing urgent - nothing you hold trades well over Fair, no watched item is a bargain and no alert is close.")
    end
    h.mv.empty:Show()
  else
    h.mv.empty:Hide()
  end
end

-- ===== the CHART tile =========================================================
-- the item whose chart was opened last: name, price now and Fair, a small chart
local function lastChart()
  local r = M.db and M.db.config and M.db.config.recentCharts
  local key = type(r) == "table" and r[1] or nil
  if key == nil or key == false or key == "" then return nil end
  return tostring(key)
end

local function buildChartTile(c)
  c.icon = c:CreateTexture(nil, "ARTWORK")
  c.icon:SetSize(26, 26); c.icon:SetPoint("TOPLEFT", PAD, -(HEAD + 2))
  c.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  c.name = T.Text(c, SZ_ROW, "text", T.FONT_MED)
  c.name:SetPoint("TOPLEFT", c.icon, "TOPRIGHT", 8, 1)
  c.name:SetJustifyH("LEFT"); c.name:SetWordWrap(false)
  c.vals = T.Text(c, SZ_LABEL, "sub")
  c.vals:SetPoint("TOPLEFT", c.icon, "TOPRIGHT", 8, -15)
  c.vals:SetJustifyH("LEFT"); c.vals:SetWordWrap(false)
  c.canvas = CreateFrame("Frame", nil, c)
  c.canvas:SetFrameLevel(c:GetFrameLevel() + 3)
  c.canvas._compact = true
  c.canvas._fontSize = SZ_LABEL
  c.canvas._hoverWired = true        -- no crosshair: a click opens the full chart
  c.canvas:EnableMouse(false)
  c.empty = T.Text(c, SZ_ROW, "sub")
  c.empty:SetWordWrap(true); c.empty:SetJustifyH("LEFT"); c.empty:SetSpacing(3)
  c.empty:SetText("Open the chart of any item and it shows here.")
  c.empty:SetPoint("TOPLEFT", PAD, -(HEAD + 6))
end

local function refreshChartTile(c, w, hgt)
  local key = lastChart()
  local inner = w - 2 * PAD
  c.empty:SetWidth(inner)
  local has = key ~= nil
  c.empty:SetShown(not has)
  c.icon:SetShown(has); c.name:SetShown(has); c.vals:SetShown(has)
  if not has then c.canvas:Hide(); c.ctx:SetText(""); return end
  c.icon:SetTexture(itemIcon(key))
  local nm = (M.ChartName and M.ChartName(key)) or M.ItemName(key) or "?"
  c.name:SetText(nm)
  local qc = M.ItemQualityColor(key)
  c.name:SetTextColor(qc.r, qc.g, qc.b)
  c.name:SetWidth(inner - 34)
  local s = M.GetSeries and M.GetSeries(key)
  local m = s and M.Metrics(s, key)
  if m and m.cur then
    local v = "Now " .. M.MoneyPlain(m.cur)
    if m.fair and m.fair > 0 then
      v = v .. DOT .. "Fair " .. M.MoneyPlain(m.fair) .. DOT .. pct(m.delta)
    end
    c.vals:SetText(v)
  else
    c.vals:SetText("no prices yet")
  end
  c.vals:SetWidth(inner - 34)
  c.ctx:SetText("")
  local ch = hgt - (HEAD + 36) - 10
  if ch < 30 or not s then c.canvas:Hide(); return end
  place(c.canvas, PAD, HEAD + 36, inner, ch)
  c.canvas:Show()
  if M.RenderItemChart then M.RenderItemChart(c.canvas, key) end
end

-- ===== the tiles of the dashboard ===============================================
local function core(id, d)
  d.id, d.module = id, "core"
  return M.RegisterTile(d)
end
core("hero", { title = "NET WORTH", colorKey = "accent", sizes = { 2, 3 }, size = 2, on = true, order = 10,
  tab = "Net Worth", go = "net worth", help = HELP.hero, helpFn = heroHelp,
  build = function(c, h) buildHeroTile(c, h) end,
  refresh = function(c, w, hgt, mo) refreshHero(M.home, mo) end })
core("trading", { title = "TRADING", colorKey = "accent", sizes = { 1, 2 }, high = true, size = 1, on = true, order = 20,
  tab = "Trades", help = HELP.trading,
  build = function(c, h) buildTradingTile(c, h) end,
  refresh = function(c, w, hgt, mo) refreshTrading(M.home, mo, w, hgt) end })
core("map", { title = "WATCHLIST", colorKey = "accent", sizes = { 1, 2, 3 }, high = true, size = 2, tall = true, on = true,
  order = 30, tab = "Watchlist", help = HELP.map,
  build = function(c, h) buildMapTile(c, h) end,
  refresh = function(c, w, hgt, mo) refreshMap(M.home, mo, w, hgt) end })
core("moves", { title = "NEXT MOVES", colorKey = "accent", sizes = { 1, 2, 3 }, high = true, size = 1, tall = true, on = true,
  order = 40, help = HELP.moves,
  build = function(c, h) buildMovesTile(c, h) end,
  refresh = function(c, w, hgt, mo) refreshMoves(M.home, mo, w) end })
core("charts", { title = "CHART", colorKey = "blue", sizes = { 1, 2, 3 }, high = true, size = 1, order = 50,
  tab = "Charts", go = "chart",
  click = function()
    local key = lastChart()
    if key and M.Go then M.Go("chart", key) elseif M.TAB.Charts then M.SelectTab(M.TAB.Charts) end
  end,
  help = { "Last chart", { "The item whose chart you opened last: its price now, its Fair price and the last days.",
                           "Click: its full chart." } },
  build = function(c) buildChartTile(c) end,
  refresh = function(c, w, hgt) refreshChartTile(c, w, hgt) end })

-- ===== the TIPS tile ==========================================================
-- One tip at a time: first what fits the player's latest steps of this session
-- (a sale, a scan, an opened chart ...) or the state of the page (no scan yet),
-- else a random one; none comes twice before all have been shown. It turns by
-- itself while the tile is seen and the pointer is elsewhere; the arrows leaf,
-- a click opens the Help page or the setting behind the tip. Nothing is saved.
do
  -- help / set = where a click leads (Help.lua M.HELP_ENTRIES, Settings.lua OPT);
  -- on = the steps it fits; need = the module it is about
  local TIPS = {
    { help = "s_scan", on = "noscan", title = "Start with a scan",
      text = "Open the auction house and click Midas Scan at its top right. Every scan is kept and makes Fair, the odds and the charts sharper." },
    { help = "d_import", on = "noscan", title = "Already using Auctionator or aux?",
      text = "Midas takes over their price history when you log in, so your charts do not start empty." },
    { help = "s_watch", on = "nowatch", title = "Watch what you trade",
      text = "Right-click any item in Midas to watch it. The Watchlist ranks your items by how far they are from Fair." },
    { help = "sellthrough", on = "sold", title = "How much of it sells?",
      text = "Sell-through is the share of your own auctions that sold in the last 60 days. Trades > By Item shows it for every item." },
    { help = "tab_trades", on = "sold", title = "What did you earn on it?",
      text = "Hover a sale in Trades to see the purchases behind it, the oldest units first, and what is left as profit." },
    { set = "popSold", on = "sold", title = "Hear about a sale at once",
      text = "Midas can show a small pop-up the moment one of your auctions sells. It is off until you switch it on." },
    { help = "fx_missing", on = "sold", title = "Sales come by mail",
      text = "Trades reads your auction mail while the mailbox is open. The Ledger counts the gold once you take it." },
    { help = "fair", on = "bought", title = "What is it worth?",
      text = "Fair is the price an item really clears at on your realm. Below it you buy well, above it you sell well." },
    { help = "s_alert", on = "bought", title = "Let an alert tell you when to sell",
      text = "Set an ALERT above under the item's chart: Midas rings when a scan sees the price cross your limit." },
    { help = "oversupply", on = "returned", title = "It came back: post fewer, not cheaper",
      text = "Most auctions that return were not too expensive, there were too many of them. List no more than the market takes in a day." },
    { help = "odds", on = "returned", title = "Check the sell odds first",
      text = "The tooltip shows how likely one auction sells at the current price. Low odds even at Fair mean too much is listed." },
    { help = "quick", on = "returned", title = "Need the gold now?",
      text = "Quick-sell is 2% under the lower of Current and Fair: it sells faster and costs you a little margin." },
    { help = "s_book", on = "scan", title = "Look at the offer book before you price",
      text = "It lists every price an item is offered at, with the supply up to each one: the wall you would sit behind." },
    { help = "sp_bar", on = "scan", title = "Your scan drew a new bar",
      text = "With Spread on, the chart shows one bar per day: how the units on offer were spread over the prices." },
    { set = "autoScan", on = "scan", title = "Let the scan start itself",
      text = "With Auto-scan on, Midas scans when you open the auction house, as often as the server allows." },
    { help = "p_heat", on = "scan", title = "When is it cheapest?",
      text = "The heat map of an item shows the days and hours at which your scans saw it cheap or expensive." },
    { help = "alerts", on = "alert", title = "Alerts on the chart",
      text = "Every price alert is a line on the item's chart. Change or clear it in the ALERT fields below the chart." },
    { help = "lines", on = "chart", title = "What the lines mean",
      text = "Gold is the cheapest price of each day, purple is Fair, blue the Floor MA. The dots are your own buys and sales." },
    { help = "chips", on = "chart", title = "One click to the other pages",
      text = "The chips next to an item's name open its craft tree, offer book, heat map, your trades and your stock." },
    { help = "ranges", on = "chart", title = "Zoom the chart",
      text = "1D, 1W, 1M, 3M and All zoom every big chart at once, Net Worth included." },
    { help = "selldock", on = "undercut", title = "Undercut? Post the best sale first",
      text = "Under the sell tab, the Sell helper lists the items in your bags, the best sale first." },
    { set = "popUndercut", on = "undercut", title = "Know when you are undercut",
      text = "Midas can show a small pop-up when it sees a price below yours. It is off until you switch it on." },
    { help = "signal", title = "BUY and SELL",
      text = "BUY shows from 15% under Fair, SELL from 15% over it. In between an item is neutral, in every table, chart and tooltip." },
    { help = "score", title = "What the score says",
      text = "Score is margin x liquidity x confidence: a wide spread counts little when hardly anything is listed." },
    { help = "speed", title = "Fast, Steady, Slow",
      text = "Sell speed comes from how many units the market lists on average. For items you trade, ~N/day says how many you sold." },
    { help = "menu", title = "Right-click any item",
      text = "The item menu leads to all its pages, watches it, posts its price to chat and searches it at the auction house." },
    { help = "pricecard", title = "Somebody asks for a price?",
      text = "With click shortcuts on, Alt-click an item to post its price card to chat." },
    { help = "back", title = "Back to where you were",
      text = "After a jump to another tab, the Back pill at the top returns to exactly the place you came from." },
    { help = "tab_nw", title = "Who holds what?",
      text = "\"All items\" on the Net Worth tab lists what each of your characters holds, by bags, bank and mail." },
    { help = "dockmove", title = "Move the helpers at the auction house",
      text = "Offer book, price chart and sell helper can be unlocked, dragged anywhere and resized." },
    { help = "tab_arrange", title = "Your own tab order",
      text = "Right-click a tab and pick Arrange tabs: move the ones you use to the front and hide the rest." },
    { help = "tile_arrange", title = "Your own Start page",
      text = "Right-click a card title and pick Arrange tiles: drag them around, change their size or take them off." },
    { set = "tooltipMode", title = "Tooltips the way you like",
      text = "Full, reduced or only the lines you pick, always there or only while you hold a key." },
    { help = "g_timer", title = "Gold per hour",
      text = "Right-click the coin at the minimap to start the gold timer: gold and loot per hour from that moment on." },
    { help = "tab_craft", need = "Crafting", title = "What is worth crafting?",
      text = "Top crafts ranks your recipes by profit. Click one to see its materials and whether to make or buy each." },
    { help = "tab_ledger", need = "Ledger", title = "Where did the gold go?",
      text = "The Ledger draws every gold flow as a band. Hover one for its amount, click it for its items." },
    { help = "snipe.about", need = "snipe", title = "Watch several items live",
      text = "Live Snipe watches items against your limits and gets the button ready. Every purchase is one press of yours." },
    { help = "shop.about", need = "shop", title = "A list with price limits",
      text = "Put items on a shopping list with the most you want to pay: what falls to your limit moves to the top." },
    { help = "shop.deals", need = "shop", title = "Worth more in pieces",
      text = "Disenchant deals lists gear of your last full scan that costs less than its materials bring." },
    { help = "marketmap.about", need = "marketmap", title = "The market at a glance",
      text = "The Market map draws every item as a tile: green got cheaper, red got more expensive. Click one for its chart." },
  }
  M.HOME_TIPS = TIPS
  local REASON = { noscan = "to get going", nowatch = "your watchlist is empty", undercut = "you were undercut",
                   sold = "after a sale", bought = "after a purchase", returned = "after a return",
                   scan = "after your scan", alert = "an alert fired", chart = "after a chart" }
  local STAY, FRESH = 15, 1800     -- seconds a tip stays; how long a step counts as recent
  local steps = {}                 -- [step] = GetTime() of the last one
  local seen, trail, at = {}, {}, 0
  local chart0
  local function clock() return GetTime and GetTime() or time() end

  M.On("TRADE_RECORDED", function(e)
    local k = type(e) == "table" and e.kind
    if k == "sold" or k == "bought" or k == "returned" then steps[k] = clock() end
  end)
  M.On("SCAN_COMMITTED", function() steps.scan = clock() end)
  M.On("PRICE_ALERT", function() steps.alert = clock() end)

  local function usable(t)
    if t.need and not ((M.TAB and M.TAB[t.need]) or (M.Module and M.Module(t.need))) then return false end
    local hd = t.need and M.Module and M.Module(t.need)
    if hd and hd.disabled then return false end
    -- a page the Help tab does not have (a module without it) gets no tip
    if t.help then
      for _, e in ipairs(M.HELP_ENTRIES or {}) do if e.id == t.help then return true end end
      return false
    end
    return true
  end

  -- the steps and states that hold now, the most pressing first
  local function reasons(mo)
    local out = {}
    if mo and mo.moves and mo.moves.noScan then out[#out + 1] = "noscan" end
    local key = lastChart()
    if chart0 == nil then chart0 = key or false
    elseif key and key ~= chart0 then chart0 = key; steps.chart = clock() end
    local rec, t = {}, clock()
    for k, v in pairs(steps) do if t - v <= FRESH then rec[#rec + 1] = k end end
    table.sort(rec, function(a, b)
      if steps[a] ~= steps[b] then return steps[a] > steps[b] end
      return a < b
    end)
    for _, k in ipairs(rec) do out[#out + 1] = k end
    for _, m in ipairs(mo and mo.moves and mo.moves.list or {}) do
      if m.kind == "undercut" then out[#out + 1] = "undercut"; break end
    end
    if mo and mo.map and #mo.map.items == 0 then out[#out + 1] = "nowatch" end
    return out
  end

  -- -> tip, why (nil = by chance)
  local function pick(mo)
    for _, why in ipairs(reasons(mo)) do
      for _, t in ipairs(TIPS) do
        if t.on == why and not seen[t] and usable(t) then return t, why end
      end
    end
    local last = trail[#trail] and trail[#trail].tip
    for round = 1, 2 do
      local pool = {}
      for _, t in ipairs(TIPS) do
        if not seen[t] and t ~= last and t.on ~= "noscan" and usable(t) then pool[#pool + 1] = t end
      end
      if #pool > 0 then return pool[math.random(#pool)] end
      if round == 1 then for k in pairs(seen) do seen[k] = nil end end
    end
    return last or TIPS[1]
  end

  local function step(c, d)
    if d < 0 then at = max(1, at - 1)
    elseif at < #trail then at = at + 1
    else
      local t, why = pick(M.home and M.home.model)
      seen[t] = true
      trail[#trail + 1] = { tip = t, why = why }
      if #trail > 60 then table.remove(trail, 1) end
      at = #trail
    end
    c.age = 0
  end

  local function draw(c, w, hgt)
    local e = trail[at]
    if not e then return end
    local inner = w - 2 * PAD
    c.head:SetWidth(inner - 44); c.head:SetText(e.tip.title)
    local top = HEAD + 6 + math.ceil(c.head:GetStringHeight() or 14)
    c.text:ClearAllPoints(); c.text:SetPoint("TOPLEFT", PAD, -top)
    c.text:SetWidth(inner); c.text:SetHeight(max(14, hgt - top - 8))
    c.text:SetText(e.tip.text)
    c.go:SetText((e.tip.set and "setting" or "read more") .. ARROW)
    c.ctx:SetWidth(max(20, w - 2 * PAD - 22 - (c.title:GetStringWidth() or 0) - (c.go:GetStringWidth() or 0) - 10))
    c.ctx:SetText(e.why and REASON[e.why] or "")
    c.prev:SetAlpha(at > 1 and 1 or 0.35)
  end

  local function turn(c, d)
    if arranging then return end
    step(c, d)
    if c.tw then draw(c, c.tw, c.th) end
  end
  M.HomeTipStep = function(d)
    local c = M.home and M.home.cards.tips
    if c then turn(c, d or 1) end
  end
  M.HomeTipNow = function() local e = trail[at]; return e and e.tip, e and e.why end

  core("tips", { title = "TIPS", colorKey = "green", sizes = { 1, 2, 3 }, size = 1, order = 80,
    tab = "Help", go = "read more",
    click = function()
      local e = trail[at]
      if not e then return end
      if e.tip.set then M.OpenSettings(e.tip.set) else M.OpenHelp(e.tip.help) end
    end,
    help = { "Tips", { "What Midas can do, one tip at a time: first what fits your latest steps, then a random one.",
                       "It turns every " .. STAY .. " seconds and waits while the pointer is on it. Click: the page or setting behind it." } },
    build = function(c)
      c.ctx:SetJustifyH("LEFT"); c.ctx:SetWordWrap(false)
      c.head = T.Text(c, SZ_ROW, "text", T.FONT_SEMI)
      c.head:SetPoint("TOPLEFT", PAD, -(HEAD + 2)); c.head:SetJustifyH("LEFT"); c.head:SetWordWrap(false)
      c.text = T.Text(c, SZ_ROW, "sub")
      c.text:SetJustifyH("LEFT"); c.text:SetJustifyV("TOP"); c.text:SetWordWrap(true); c.text:SetSpacing(3)
      local function arrow(x, str, d)
        local b = CreateFrame("Button", nil, c)
        b:SetFrameLevel(c:GetFrameLevel() + 5)
        b:SetSize(20, 20); b:SetPoint("TOPRIGHT", x, -(HEAD - 2))
        b.fs = T.Text(b, 14, "sub", T.FONT_SEMI); b.fs:SetPoint("CENTER", 0, 0); b.fs:SetText(str)
        b:SetScript("OnEnter", function() colorize(b.fs, C.accent) end)
        b:SetScript("OnLeave", function() colorize(b.fs, C.sub) end)
        b:SetScript("OnClick", function() turn(c, d) end)
        return b
      end
      c.nxt = arrow(-(PAD - 6), "\226\128\186", 1)
      c.prev = arrow(-(PAD + 14), "\226\128\185", -1)
      c.age = 0
      -- the clock runs with the tile only: a hidden frame gets no OnUpdate
      local tick = CreateFrame("Frame", nil, c)
      tick:SetScript("OnUpdate", function(_, dt)
        if arranging or c:IsMouseOver() then return end
        c.age = c.age + (dt or 0)
        if c.age >= STAY then turn(c, 1) end
      end)
      c.tick = tick
    end,
    -- a refresh of the page keeps the tip that is being read
    refresh = function(c, w, hgt)
      c.tw, c.th = w, hgt
      if at == 0 then step(c, 1) else reasons(M.home and M.home.model) end
      draw(c, w, hgt)
    end })
end

-- ===== the QUICK SETTINGS tile ================================================
-- the switches players flip most, right on the page; the name opens the setting
do
  local LIST = { "popSold", "popUndercut", "autoScan", "openWithAH", "ahBook", "ahChart", "sellDock", "vendorLine",
                 "chartSpread", "chartNeutral", "craftLines", "quickScan", "scanBtn", "minimap", "ledger" }
  M.HOME_SWITCHES = LIST
  local ROW = 23
  local function usable(o) return o and o.kind == "switch" and o.get and o.set and not (o.hidden and o.hidden()) end

  local function rowOf(c, i)
    local r = c.rows[i]
    if r then return r end
    r = CreateFrame("Button", nil, c)
    r:SetFrameLevel(c:GetFrameLevel() + 4)
    r:SetHeight(ROW - 1)
    r.sw = M.SettingsSwitch(r, function(on)
      local o = r.opt
      if arranging or not o then r.sw:SetChecked(not on); return end
      o.set(on)
      if M.RefreshSettings then M.RefreshSettings() end
      M.RefreshHome()
    end)
    r.sw:SetPoint("LEFT", 0, 0)
    r.sw:SetFrameLevel(r:GetFrameLevel() + 1)
    r.fs = T.Text(r, SZ_ROW, "text"); r.fs:SetPoint("LEFT", 42, 0); r.fs:SetPoint("RIGHT", -4, 0)
    r.fs:SetJustifyH("LEFT"); r.fs:SetWordWrap(false)
    r:SetScript("OnEnter", function(self)
      if not self.opt then return end
      colorize(self.fs, C.accent)
      tipOpen(self, self.opt.title, C.accent)
      if type(self.opt.desc) == "string" then tipLine(self.opt.desc, C.sub, true) end
      tipLine("Click the name: this setting", C.muted)
      GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function(self) colorize(self.fs, C.text); tipClose() end)
    r:SetScript("OnClick", function(self) if self.opt and not arranging then M.OpenSettings(self.opt.id) end end)
    c.rows[i] = r
    return r
  end

  core("settings", { title = "QUICK SETTINGS", colorKey = "sub", sizes = { 1, 2, 3 }, size = 1, order = 90,
    tab = "Settings", go = "settings",
    help = { "Quick settings", { "The switches players use most. They work right here; a wider or taller tile shows more of them.",
                                 "Click a name: the setting with its explanation." } },
    build = function(c) c.rows = {} end,
    refresh = function(c, w, hgt)
      local by, n = {}, 0
      for _, o in ipairs(M.SETTINGS_OPTS or {}) do by[o.id] = o end
      local cols = max(1, floor((w - 2 * PAD) / 260))
      local colW = floor((w - 2 * PAD) / cols)
      local cap = cols * max(1, floor((hgt - HEAD - 8) / ROW))
      for _, id in ipairs(M.SettingsSwitch and LIST or {}) do
        local o = by[id]
        if n < cap and usable(o) then
          n = n + 1
          local r = rowOf(c, n)
          r.opt = o
          r.fs:SetText(o.title)
          r.sw:SetChecked(o.get() == true)
          place(r, PAD + ((n - 1) % cols) * colW, HEAD + 2 + floor((n - 1) / cols) * ROW, colW - 8, ROW - 1)
          r:Show()
        end
      end
      for i = n + 1, #c.rows do c.rows[i]:Hide(); c.rows[i].opt = nil end
    end })
end

-- ===== refresh ================================================================
local paintTiles   -- the unlocked page (below)

function M.RefreshHome()
  local h = M.home
  if not h then return end
  local classic = (M.db and M.db.config and M.db.config.homeView == "classic") and true or false
  if h.viewSeg then h.viewSeg:Select(classic and "classic" or "new") end
  h.root:SetShown(not classic)
  h.classicRoot:SetShown(classic)
  if classic then
    refreshClassic()
    return
  end
  layout(h)
  local g, tg = h.geo, h.tileGeo or {}
  local mvH = tg.moves and tg.moves.h or g.r2
  local trH = tg.trading and tg.trading.h or g.r1
  local trW = tg.trading and tg.trading.w or g.trW
  local rows = max(1, floor((mvH - HEAD - 26) / MV_ROWH))
  local _, _, rTop, rP = trGeo()
  local trades = max(1, floor((trH - rTop - 6) / rP))
  local mo = M.HomeModel({ rows = rows, trades = trades, unwatched = h.unwatched,
                          tradeDays = (trW - 2 * PAD) >= 330 })
  h.model = mo
  -- every tile on the page, with its own size; a module's tile through the module
  for _, row in ipairs(h.rows or {}) do
    for _, cell in ipairs(row) do
      local c = h.cards[cell.id]
      local def = c and c.def
      if def and def.refresh then runTile(def, def.refresh, c, cell.w, cell.h, mo) end
    end
  end
  if M.HomeLoadingSet then
    -- a card that is not on the page has nothing to wait for
    M.HomeLoadingSet(h, { hero = true, trading = true, map = true,
                          moves = not (tg.moves and mo.moves.pending) })
  end
  if arranging and paintTiles then paintTiles(h) end
end

-- ===== the unlocked page ========================================================
-- Unlocked (M.TilesUnlock(true); /midas tiles; Settings; a title row's menu):
-- every tile gets a grip, a dashed frame, its sizes and x in its title row,
-- the tiles it hides wait in a tray at the bottom; a tile dragged onto another
-- goes in front of it, into a gap in front of the gap's right neighbour, past
-- the end of a row behind the row's last tile, onto the tray off the page.
-- Unlocked, a click on a tile neither jumps nor acts on an item.
local DASH, DGAP = 6, 4
local XMARK = "\195\151"                  -- the multiplication sign (font strings only)
local drag                                -- { id, tray } while a tile is dragged
local ui = {}                             -- tray, mark and ghost of the unlocked page

local function textW(fs) return math.ceil(fs:GetStringWidth() or 0) end

-- the pointer in page coordinates (x from the left, y down from the top of the
-- scrolled page); nil where the window does not say where the page is
local function cursorIn(h)
  if not GetCursorPosition then return nil end
  local x, y = GetCursorPosition()
  local s = UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale() or 1
  local l, t = h.root:GetLeft(), h.root:GetTop()
  if not (x and y and l and t) then return nil end
  return x / (s or 1) - l, t - y / (s or 1) + (h.scroll or 0)
end

-- a drop in front of this tile
local function before(cell)
  return { before = cell.id, mx = cell.x - GUT / 2, y = cell.y, h = cell.h }
end

-- where a drop lands: { off = true } (the tray), { before = id | nil (behind
-- the last tile), mx, y, h } or nil (nowhere); mx, y, h = the landing mark
local function dropTarget(h)
  if ui.tray and ui.tray:IsShown() and ui.tray:IsMouseOver() then return { off = true } end
  if not h.root:IsMouseOver() then return nil end
  local rows = h.rows or {}
  local px, py = cursorIn(h)
  if px then
    local edge, last = 0, nil
    for k, row in ipairs(rows) do
      if py < row.y + row.h + GUT then
        -- a tile that reaches down into this row
        for _, cell in ipairs(k > 1 and rows[k - 1] or {}) do
          if cell.y + cell.h > row.y then
            if px >= cell.x - GUT and px < cell.x + cell.w then return before(cell) end
            edge = max(edge, cell.x + cell.w)
          end
        end
        for _, cell in ipairs(row) do
          if px < cell.x + cell.w then return before(cell) end
          edge = max(edge, cell.x + cell.w)
        end
        -- behind the row's last tile: in front of the first tile further down
        local nxt
        for j = k + 1, #rows do nxt = nxt or rows[j][1] end
        return { before = nxt and nxt.id or nil, mx = edge + GUT / 2, y = row.y, h = row.h }
      end
      last = row[#row] or last
    end
    if not last then return { before = nil } end
    return { before = nil, mx = last.x + last.w + GUT / 2, y = last.y, h = last.h }
  end
  -- no geometry: the tile under the pointer
  for _, row in ipairs(rows) do
    for _, cell in ipairs(row) do
      local c = h.cards[cell.id]
      if c and c:IsMouseOver() then return before(cell) end
    end
  end
  return nil
end

local function showMark(h, t)
  if ui.tray then ui.tray.lit:SetShown(t ~= nil and t.off == true) end
  local mk = ui.mark
  if not mk then return end
  if not (t and t.y and t.mx) then mk:Hide(); return end
  mk:ClearAllPoints()
  mk:SetPoint("TOPLEFT", h.root, "TOPLEFT", floor(t.mx - 1 + 0.5), -floor(t.y - (h.scroll or 0) + 0.5))
  mk:SetSize(2, t.h)
  mk:Show()
end

local function dragEnd()
  drag = nil
  if ui.ghost then ui.ghost:Hide() end
  if ui.mark then ui.mark:Hide() end
  if ui.tray then ui.tray.lit:Hide() end
end

local function dragStart(id, fromTray)
  local h = M.home
  if not (arranging and h and ui.ghost) then return end
  local def = tileDefs[id]
  if not def then return end
  drag = { id = id, tray = fromTray == true }
  local g = ui.ghost
  g.fs:SetText(def.title)
  g:SetWidth(textW(g.fs) + 20)
  g.up = 0
  g:Show()
end

local function dragStop()
  local d = drag
  if not d then return end
  local h = M.home
  local t = h and dropTarget(h)
  dragEnd()
  if not t then return end
  if t.off then
    if not d.tray then M.TileSetOn(d.id, false) end
    return
  end
  M.TileMove(d.id, t.before, d.tray)
end

local function makeUI(h)
  if ui.tray then return end
  local root = h.root
  local lvl = (root:GetFrameLevel() or 1) + 60
  -- the tray: the bottom of the page
  local tray = T.Surface(root, "bg1", "borderlt")
  tray:SetFrameLevel(lvl)
  tray:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", 0, 0)
  tray:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", 0, 0)
  tray:SetHeight(TRAY_H)
  tray:EnableMouse(true)
  tray.lit = tray:CreateTexture(nil, "BACKGROUND")
  tray.lit:SetAllPoints()
  tray.lit:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.16)
  tray.lit:Hide()
  tray.label = T.Text(tray, T.SIZE.tiny, "muted", T.FONT_SEMI)
  tray.label:SetPoint("LEFT", 10, 0)
  tray.label:SetText("NOT ON START")
  tray.empty = T.Text(tray, T.SIZE.tiny, "muted")
  tray.empty:SetText("Every tile is on Start - drag one here to take it off.")
  tray.extra = T.Text(tray, T.SIZE.tiny, "sub", T.FONT_MED)
  tray.chips = {}
  tray:Hide()
  ui.tray = tray
  -- the landing mark
  local mf = CreateFrame("Frame", nil, root)
  mf:SetFrameLevel(lvl + 10)
  mf:SetAllPoints()
  local mk = mf:CreateTexture(nil, "OVERLAY")
  mk:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
  mk:Hide()
  ui.mark = mk
  -- the picture of the dragged tile follows the pointer; a drag that ends
  -- without OnDragStop is dropped after the mouse button has been up a moment
  local g = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
  g:SetFrameStrata("TOOLTIP")
  g:SetSize(60, 24)
  g:SetBackdrop(T.FLAT)
  g:SetBackdropColor(C.bg2[1], C.bg2[2], C.bg2[3], 0.92)
  g:SetBackdropBorderColor(C.accent[1], C.accent[2], C.accent[3], 1)
  g.fs = T.Text(g, T.SIZE.body, "text", T.FONT_MED)
  g.fs:SetPoint("CENTER", 0, 0)
  g:Hide()
  g:SetScript("OnUpdate", function(self, el)
    if not drag then self:Hide(); return end
    if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
      self.up = (self.up or 0) + (el or 0)
      if self.up > 0.3 then dragEnd(); return end
    else
      self.up = 0
    end
    local x, y = GetCursorPosition()
    local s = UIParent:GetEffectiveScale() or 1
    self:ClearAllPoints()
    self:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", (x or 0) / s + 12, (y or 0) / s - 10)
    if M.home then showMark(M.home, dropTarget(M.home)) end
  end)
  ui.ghost = g
end

-- the chips of the tray: the tiles that are not on the page
local function fillTray(list)
  local tray = ui.tray
  local w = tray:GetWidth() or 0
  if w < 50 then w = BASE_W end
  local x = 10 + textW(tray.label) + 10
  local off, shown = {}, 0
  for _, e in ipairs(list) do if not e.on then off[#off + 1] = e end end
  for k, e in ipairs(off) do
    local c = tray.chips[k]
    if not c then
      c = T.Chip(tray, 20, true)
      c:SetFrameLevel((tray:GetFrameLevel() or 1) + 1)
      c:RegisterForDrag("LeftButton")
      c:SetScript("OnClick", function(self, mouse)
        if not self.tileId then return end
        if mouse == "RightButton" then M.TileMenu(self.tileId) else M.TileMove(self.tileId, nil, true) end
      end)
      c:SetScript("OnDragStart", function(self) dragStart(self.tileId, true) end)
      c:SetScript("OnDragStop", dragStop)
      tray.chips[k] = c
    end
    c.tileId = e.id
    local origin = (e.def.module ~= "core") and originOf(e.def) or nil
    local cw = c:Set(e.def.title, origin, "accent", true)
    c:ClearAllPoints(); c:SetPoint("LEFT", tray, "LEFT", x, 0)
    local fits = x + cw <= w - 34
    c:SetShown(fits)
    if fits then shown = shown + 1; x = x + cw + 6 end
  end
  for k = #off + 1, #tray.chips do tray.chips[k]:Hide(); tray.chips[k].tileId = nil end
  tray.empty:SetShown(#off == 0)
  tray.empty:ClearAllPoints(); tray.empty:SetPoint("LEFT", tray, "LEFT", 10 + textW(tray.label) + 10, 0)
  local rest = #off - shown
  tray.extra:SetShown(rest > 0)
  tray.extra:SetText("+" .. rest)
  tray.extra:ClearAllPoints(); tray.extra:SetPoint("RIGHT", tray, "RIGHT", -10, 0)
end

-- a dashed frame along the edges of the cover (pooled dashes)
local function dashes(cv, w, hgt)
  cv.dash = cv.dash or {}
  local n = 0
  local function put(x, y, dw, dh)
    n = n + 1
    local t = cv.dash[n]
    if not t then
      t = cv:CreateTexture(nil, "OVERLAY")
      t:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.7)
      cv.dash[n] = t
    end
    t:ClearAllPoints(); t:SetPoint("TOPLEFT", cv, "TOPLEFT", x, -y); t:SetSize(dw, dh); t:Show()
  end
  w, hgt = floor(w), floor(hgt)
  for x = 0, w - 1, DASH + DGAP do local dw = min(DASH, w - x); put(x, 0, dw, 1); put(x, hgt - 1, dw, 1) end
  for y = DASH + DGAP, hgt - 1, DASH + DGAP do local dh = min(DASH, hgt - y); put(0, y, 1, dh); put(w - 1, y, 1, dh) end
  for k = n + 1, #cv.dash do cv.dash[k]:Hide() end
end

local SB_W, SB_GAP = 18, 2               -- a size button, the room between two
local function sizeButton(cv, n)
  local b = CreateFrame("Button", nil, cv)
  b:SetFrameLevel(cv:GetFrameLevel() + 2)
  b:SetSize(SB_W, 16)
  b.bg = b:CreateTexture(nil, "BACKGROUND"); b.bg:SetAllPoints()
  b.fs = T.Text(b, T.SIZE.tiny, "sub", T.FONT_SEMI); b.fs:SetPoint("CENTER", 0, 0)
  b.fs:SetText(SIZE_LABEL[n])
  b:SetScript("OnClick", function() if cv.tileId then M.TileSetSize(cv.tileId, n) end end)
  b:SetScript("OnEnter", function(self)
    tipOpen(self, (n > 3 and "Size: " or "Width: ") .. SIZE_WORD[n], C.accent)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", tipClose)
  return b
end

-- the cover of a card while the page is unlocked: takes the drag and the
-- right-click, veils the body and carries the tile's own title row
local function cover(c)
  if c.cov then return c.cov end
  local cv = CreateFrame("Button", nil, c)
  cv:SetAllPoints()
  cv:SetFrameLevel(c:GetFrameLevel() + 20)
  cv:RegisterForClicks("RightButtonUp")
  cv:RegisterForDrag("LeftButton")
  cv:EnableMouse(true)
  cv.veil = cv:CreateTexture(nil, "BACKGROUND")
  cv.veil:SetPoint("TOPLEFT", 1, -HEAD); cv.veil:SetPoint("BOTTOMRIGHT", -1, 1)
  cv.veil:SetColorTexture(C.bg0[1], C.bg0[2], C.bg0[3], 0.35)
  cv.grip = {}
  for k = 1, 6 do
    local t = cv:CreateTexture(nil, "OVERLAY")
    t:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.8)
    t:SetSize(2, 2)
    t:SetPoint("TOPLEFT", cv, "TOPLEFT", PAD + ((k - 1) % 2) * 3, -11 - floor((k - 1) / 2) * 4)
    cv.grip[k] = t
  end
  cv.dot = cv:CreateTexture(nil, "ARTWORK"); cv.dot:SetSize(6, 6)
  cv.title = T.Text(cv, SZ_LABEL, "text", T.FONT_MED)
  cv.title:SetJustifyH("LEFT"); cv.title:SetWordWrap(false)
  cv.origin = T.Text(cv, SZ_LABEL, "muted")
  cv.origin:SetJustifyH("LEFT"); cv.origin:SetWordWrap(false)
  cv.sz = {}
  for n = 1, NSIZE do cv.sz[n] = sizeButton(cv, n) end
  cv.x = CreateFrame("Button", nil, cv)
  cv.x:SetFrameLevel(cv:GetFrameLevel() + 2)
  cv.x:SetSize(16, 16)
  cv.x.fs = T.Text(cv.x, SZ_VALUE, "sub"); cv.x.fs:SetPoint("CENTER", 0, 1); cv.x.fs:SetText(XMARK)
  cv.x:SetScript("OnClick", function() if cv.tileId then M.TileSetOn(cv.tileId, false) end end)
  cv.x:SetScript("OnEnter", function(self) tipOpen(self, "Hide tile", C.accent); GameTooltip:Show() end)
  cv.x:SetScript("OnLeave", tipClose)
  cv:SetScript("OnClick", function(self, mouse)
    if mouse == "RightButton" and self.tileId then M.TileMenu(self.tileId) end
  end)
  cv:SetScript("OnDragStart", function(self) dragStart(self.tileId) end)
  cv:SetScript("OnDragStop", dragStop)
  c.cov = cv
  return cv
end

-- the cover's title row: x and the sizes at the right, grip, dot, title and
-- origin at the left; a narrow tile drops the grip first, then the origin,
-- and the controls never lie over the title
local function dressCover(cv, e, w, hgt)
  local def = e.def
  cv.tileId = e.id
  local x = w - PAD + 2
  cv.x:ClearAllPoints(); cv.x:SetPoint("TOPRIGHT", cv, "TOPRIGHT", -(PAD - 2), -7)
  x = x - 16 - 6
  local nAllowed = 0
  for k = 1, NSIZE do if def.sizes[k] then nAllowed = nAllowed + 1 end end
  for n = NSIZE, 1, -1 do
    local b = cv.sz[n]
    local allowed = def.sizes[n] == true
    b:SetShown(allowed and nAllowed > 1)
    if allowed and nAllowed > 1 then
      local bw = (n > 3) and max(26, min(34, textW(b.fs) + 6)) or SB_W
      b:SetWidth(bw)
      x = x - bw
      b:ClearAllPoints(); b:SetPoint("TOPLEFT", cv, "TOPLEFT", x, -7)
      x = x - SB_GAP
      local on = e.size == n
      b.bg:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], on and 0.30 or 0.08)
      colorize(b.fs, on and C.accent or C.sub)
    end
  end
  local avail = x - 8 - PAD
  local rgb = C[def.colorKey] or C.accent
  cv.dot:SetColorTexture(rgb[1], rgb[2], rgb[3], 1)
  cv.title:SetText(def.title)
  cv.origin:SetText(originOf(def))
  cv.title:SetWidth(0); cv.origin:SetWidth(0)
  local tw, ow = textW(cv.title), textW(cv.origin)
  local GRIP, DOTW = 12, 12
  local grip = GRIP + DOTW + tw + 8 + ow <= avail
  local origin = grip or (DOTW + tw + 8 + ow <= avail)
  for _, t in ipairs(cv.grip) do t:SetShown(grip) end
  local lx = PAD + (grip and GRIP or 0)
  cv.dot:ClearAllPoints(); cv.dot:SetPoint("TOPLEFT", cv, "TOPLEFT", lx, -13)
  cv.title:ClearAllPoints(); cv.title:SetPoint("LEFT", cv.dot, "RIGHT", 6, 0)
  if not origin then cv.title:SetWidth(max(20, min(tw, avail - DOTW))) end
  cv.origin:SetShown(origin)
  cv.origin:ClearAllPoints(); cv.origin:SetPoint("LEFT", cv.title, "RIGHT", 8, 0)
  dashes(cv, w, hgt)
end

-- the card's own title row steps back while its cover shows
local function headParts(h, c)
  local p = { c.title, c.dot, c.ctx, c.go }
  if c.def and c.def.id == "map" and h.map then
    p[#p + 1] = h.map.legL; p[#p + 1] = h.map.legR; p[#p + 1] = h.map.legDot; p[#p + 1] = h.map.legSell
    for i = 1, 5 do p[#p + 1] = h.map.leg[i] end
  end
  if c.modName then p[#p + 1] = c.modName end
  return p
end

paintTiles = function(h)
  h = h or M.home
  if not h then return end
  if arranging then makeUI(h) end
  local list = arrange()
  local on = {}
  for _, row in ipairs(h.rows or {}) do
    for _, cell in ipairs(row) do on[cell.id] = cell end
  end
  local byId = {}
  for _, e in ipairs(list) do byId[e.id] = e end
  for id, c in pairs(h.cards) do
    local at = arranging and on[id] and byId[id]
    if at then
      local cv = cover(c)
      dressCover(cv, byId[id], on[id].w, on[id].h)
      cv:Show()
      for _, r in pairs(headParts(h, c)) do r:Hide() end
    elseif c.cov and c.cov:IsShown() then
      c.cov:Hide()
      c.title:Show(); c.dot:Show(); c.ctx:Show()
      if c.go then c.go:Show() end
      if c.modName then c.modName:Show() end
    end
  end
  if ui.tray then
    ui.tray:SetShown(arranging)
    if arranging then fillTray(list) end
  end
end

-- ===== unlocking ===============================================================
local TILES_BAND = { title = "Tiles unlocked", note = "Drag a tile to its place or onto the tray below.",
  reset = "Reset layout", onReset = function() M.TilesReset() end, onDone = function() M.TilesUnlock(false) end }

local function startShown()
  return M.frame and M.frame:IsShown() and M.TAB and M.curTab == M.TAB.Start
end

-- M.TilesUnlock(on) -> unlocked: the Start tiles take drags (needs the window
-- and the dashboard; the tabs lock first). Done, Esc, another tab and closing
-- the window lock them again; the state is never saved.
function M.TilesUnlock(on)
  on = on and true or false
  if not on then dragEnd() end
  if on == arranging then return arranging end
  if on then
    local cfg = conf()
    if not M.frame or (cfg and cfg.homeView == "classic") then return arranging end
    if M.TabsUnlocked and M.TabsUnlocked() then M.TabsUnlock(false) end
    if M.TAB and M.TAB.Start and M.curTab ~= M.TAB.Start and M.SelectTab then M.SelectTab(M.TAB.Start) end
    -- only on the Start page in an open window; elsewhere it stays locked
    if not (M.home and startShown()) then return arranging end
  end
  arranging = on
  if M.UnlockBand then M.UnlockBand("tiles", on and TILES_BAND or nil) end
  local h = M.home
  if h then
    if startShown() then M.RefreshHome() else layout(h) end
    paintTiles(h)
  end
  if M.RefreshSettings then M.RefreshSettings() end
  return arranging
end

-- a new layout (or a new tile): the page lays itself out again where it shows
relayout = function()
  local h = M.home
  if not h then return end
  h._lsig = nil
  if startShown() then M.RefreshHome() elseif arranging then paintTiles(h) end
end

M.On("CONFIG_CHANGED", function(key)
  if key ~= "homeTiles" then return end
  relayout()
  if M.RefreshSettings then M.RefreshSettings() end
end)

-- a stopped or restarted module takes its tile off the page or brings it back
M.On("MODULE_DISABLED", function() relayout() end)
M.On("MODULE_ENABLED", function() relayout() end)

-- /midas tiles: unlocks the Start tiles (or locks them again) and opens the
-- window on Start; /midas tiles reset: the page of a fresh install
M.RegisterSlash("tiles", function(rest)
  local w = (rest or ""):lower()
  if w == "reset" then
    if M.TilesReset() then M.Print("Start tiles: back to the default page.")
    else M.Print("Start tiles: the page is the default already.") end
    return
  end
  if w ~= "" then return false end
  if M.EnsureUI then M.EnsureUI() end
  if not M.frame then return end
  local cfg = conf()
  if cfg and cfg.homeView == "classic" then
    M.Print("Start tiles: switch the Start page to Dashboard first (the Classic view has no tiles).")
    return
  end
  if not M.frame:IsShown() then
    if M.Toggle then M.Toggle() else M.frame:Show() end
    M.TilesUnlock(true)
  else
    M.TilesUnlock(not arranging)
  end
end, "/midas tiles  -  arrange the Start page: drag its tiles, change their size; /midas tiles reset puts it back",
  { owner = "ui", order = 33 })

-- ===== Pop-ups: an auction sold, an auction undercut (Settings > Auction house) =====
-- Both off by default. Sold: the game says so anywhere in the world - the
-- classic auction house by a line in the chat, the modern one by an event of its
-- own; both are heard until the event came once, from then on only the event. Undercut: only a newer
-- price can tell, any price below yours (undercuts above, all). Weapons and armor stay out there: the
-- newest price of an item with random suffixes is the cheapest of any suffix.
do
  local MAXN, FADE = 3, 0.6
  local W, H = 290, 50
  local pops = {}
  local anchor

  -- Settings > Auction house > Pop-ups, nil = default: popScale (1 = 100 %),
  -- popAlpha (1 = solid), popHold (seconds), popFont (a key of T.FaceList, nil =
  -- the font of Midas). try: values under the slider, shown but not stored yet.
  local LOOK = { popScale = { 0.7, 2, 1 }, popAlpha = { 0.3, 1, 1 }, popHold = { 3, 30, 7 } }
  local try
  function M.PopupLook(key)
    local v = try and try[key]
    if v == nil then v = conf() and conf()[key] end
    local r = LOOK[key]
    if not r then return v end
    v = tonumber(v)
    if not v or v ~= v then return r[3] end
    return max(r[1], min(r[2], v))
  end

  function M.PopupPlace()
    if not anchor then return end
    local k = M.PopupLook("popScale")
    anchor:SetSize(W * k, H * k)   -- the anchor itself keeps the scale of the screen, and so does popPos
    local pos = conf() and conf().popPos
    anchor:ClearAllPoints()
    if type(pos) == "table" and tonumber(pos[1]) and tonumber(pos[2]) then
      anchor:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos[1], pos[2])
    else
      anchor:SetPoint("TOP", UIParent, "TOP", 0, -150)
    end
  end

  local function stack()
    local y = 0
    for _, p in ipairs(pops) do
      if p:IsShown() then
        p:ClearAllPoints(); p:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, -y)
        y = y + p:GetHeight() + 6
      end
    end
  end

  -- size, opacity and font of the settings; the rows follow the text size
  local function dress(p)
    local face = M.PopupLook("popFont")
    for _, fs in ipairs({ p.tag, p.name, p.line }) do T.SetFace(fs, face) end
    p.alpha = M.PopupLook("popAlpha")
    p:SetScale(M.PopupLook("popScale")); p:SetAlpha(p.alpha)
    local a, b = math.ceil(T.Scaled(T.SIZE.tiny) * 1.25), math.ceil(T.Scaled(T.SIZE.body) * 1.25)
    local h = 7 + a + b + math.ceil(T.Scaled(T.SIZE.small) * 1.25) + 7
    p:SetSize(W, max(H, h))
    p.tag:ClearAllPoints(); p.tag:SetPoint("TOPLEFT", 50, -7)
    p.name:ClearAllPoints(); p.name:SetPoint("TOPLEFT", 50, -7 - a)
    p.line:ClearAllPoints(); p.line:SetPoint("TOPLEFT", 50, -7 - a - b)
  end

  local function make()
    if not anchor then
      anchor = CreateFrame("Frame", "MidasPopupAnchor", UIParent)
      anchor:SetMovable(true); anchor:SetClampedToScreen(true)
      M.PopupPlace()
    end
    local p = T.Surface(UIParent, "bg1", "borderlt")
    p:SetFrameStrata("HIGH"); p:EnableMouse(true)
    p:SetFrameLevel(900)   -- above a moved Midas Scan button (ScanButton.lua, SCAN_LIFT)
    p:RegisterForDrag("LeftButton")
    p.bar = p:CreateTexture(nil, "ARTWORK"); p.bar:SetPoint("TOPLEFT", 1, -1); p.bar:SetPoint("BOTTOMLEFT", 1, 1); p.bar:SetWidth(2)
    p.icon = p:CreateTexture(nil, "ARTWORK"); p.icon:SetPoint("LEFT", 11, 0); p.icon:SetSize(30, 30)
    p.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    p.tag = T.Text(p, T.SIZE.tiny, nil, T.FONT_SEMI)
    p.name = T.Text(p, T.SIZE.body, "text", T.FONT_MED)
    p.line = T.Text(p, T.SIZE.small, "sub")
    for _, fs in ipairs({ p.tag, p.name, p.line }) do fs:SetJustifyH("LEFT"); fs:SetWidth(W - 60) end
    p:SetScript("OnDragStart", function(self)
      self.dragged = GetTime() + 3600
      anchor:StartMoving()
    end)
    p:SetScript("OnDragStop", function(self)
      anchor:StopMovingOrSizing()
      local x, y = anchor:GetLeft(), anchor:GetTop()
      if x and y and conf() then conf().popPos = { floor(x + 0.5), floor(y + 0.5) } end
      M.PopupPlace()
      self.dragged = GetTime() + 0.2   -- the release that ends the drag is no click
    end)
    p:SetScript("OnMouseUp", function(self, btn)
      if self.dragged and GetTime() < self.dragged then return end
      local key, go = self.key, self.go
      self:Hide(); stack()
      if btn == "RightButton" or self.demo then return end
      if not key then M.Go("tab", (go == "trades") and M.TAB.Trades or M.TAB.Start)
      else M.Go(go, key) end
    end)
    p:SetScript("OnUpdate", function(self, el)
      if self:IsMouseOver() then self.left = max(self.left, 2); self:SetAlpha(1); return end
      self.left = self.left - el
      if self.left <= 0 then self:Hide(); stack()
      else self:SetAlpha(self.alpha * min(1, self.left / FADE)) end   -- solid under the mouse, see above
    end)
    p:SetScript("OnHide", function(self)   -- gone while dragged: never leave the stack at the pointer
      if self.dragged and GetTime() < self.dragged then anchor:StopMovingOrSizing(); self.dragged = nil end
    end)
    p:Hide()
    return p
  end

  -- one pop-up; the same kind and item again counts up in the one on screen
  local function show(kind, key, name, line, demo)
    local p
    for _, q in ipairs(pops) do
      if q:IsShown() and q.kind == kind and q.what == name and not q.demo == not demo then
        p = q; p.n = demo and 1 or p.n + 1
      end
    end
    if not p then
      for _, q in ipairs(pops) do if not q:IsShown() then p = q; break end end
      if not p and #pops < MAXN then p = make(); pops[#pops + 1] = p end
      if not p then
        p = pops[1]
        for _, q in ipairs(pops) do if q.left < p.left then p = q end end
      end
      p.n = 1
    end
    p.kind, p.what, p.key, p.demo, p.left = kind, name, key, demo, M.PopupLook("popHold")
    p.go = (kind == "sold") and "trades" or "chart"
    local c = (kind == "sold") and C.green or C.purple
    p.bar:SetColorTexture(c[1], c[2], c[3], 1)
    p.tag:SetTextColor(c[1], c[2], c[3])
    p.tag:SetText(((kind == "sold") and "SOLD" or "UNDERCUT") .. (p.n > 1 and ("  x" .. p.n) or ""))
    p.name:SetText(name); p.line:SetText(line or "")
    local id = key and M.BaseID and M.BaseID(key)
    p.icon:SetTexture((id and M.GetItemIcon and M.GetItemIcon(id)) or COIN)
    dress(p); p:Show(); stack()
    return p
  end

  -- switched on in Settings: what it looks like, and where to put it
  function M.PopupDemo(kind)
    show(kind, nil, (kind == "sold") and "This is how a sale shows" or "This is how an undercut shows",
      "Drag it to where you want it.", true)
  end

  -- a new look for the pop-ups on screen. preview: put an example there as well;
  -- key, v: the value under a slider that is still being dragged
  function M.PopupRestyle(preview, key, v)
    try = key and { [key] = v } or nil
    M.PopupPlace()
    for _, p in ipairs(pops) do if p:IsShown() then dress(p) end end
    stack()
    if preview then
      local cfg = conf()
      M.PopupDemo((cfg and cfg.popUndercut == true and cfg.popSold ~= true) and "undercut" or "sold")
    end
    try = nil
  end

  -- the item a message names: among the auctions of this character (the game
  -- tells nobody else), for icon and price - the price only when it is certain
  local function ownByName(name)
    local c = M.db and M.db.chars and M.db.chars[M.CharKey()]
    for id, a in pairs((c and type(c.auctions) == "table" and c.auctions) or {}) do
      if M.ItemName and M.ItemName(tostring(id)) == name then
        local ask = a.lv and next(a.lv)
        if ask and next(a.lv, ask) then ask = nil end
        return tostring(id), ask
      end
    end
  end

  local SOLD = ERR_AUCTION_SOLD_S
    and ("^" .. ERR_AUCTION_SOLD_S:gsub("%%%d+%$s", "%%s"):gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%s", "(.+)") .. "$")
  local ev = CreateFrame("Frame")
  local NOTE = "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION"
  if SOLD then M.SafeRegister(ev, "CHAT_MSG_SYSTEM") end
  M.SafeRegister(ev, NOTE)
  local function secret(v) return issecretvalue and issecretvalue(v) end
  local byEvent, told, toldBy, toldAt
  ev:SetScript("OnEvent", function(_, event, a, b)
    local cfg = conf()
    if not (cfg and cfg.popSold == true) then return end
    local name
    if event == NOTE then
      local kinds = Enum and Enum.AuctionHouseNotification
      if secret(a) or secret(b) or not kinds or a ~= kinds.AuctionSold then return end
      name, byEvent = b, true
    elseif not byEvent and not secret(a) and type(a) == "string" then
      name = a:match(SOLD)
    end
    if type(name) ~= "string" or name == "" then return end
    name = name:match("|h%[(.-)%]|h") or name
    -- the first sale of a session, told by the chat line and then by the event
    if told == name and toldBy ~= event and GetTime() - toldAt < 2 then told, toldBy = nil, event; return end
    told, toldBy, toldAt = name, event, GetTime()
    local key, ask = ownByName(name)
    show("sold", key, name, ask and ("You asked " .. M.MoneyPlain(ask) .. " each.") or nil)
  end)

  -- cfg.popSeen: what has been shown already, { [itemKey] = your price }. It
  -- keeps only what is undercut right now, so a new price of yours, or a rival
  -- who went away and came back, shows again.
  function M.CheckUndercuts()
    local cfg = conf()
    if not (cfg and cfg.popUndercut == true) then return end
    local seen, now, fresh = type(cfg.popSeen) == "table" and cfg.popSeen or {}, {}, {}
    local realm = M.RealmKey()
    for _, e in ipairs(undercuts(M.LastScanDay(realm), time(), true)) do
      if M.IsGearItem(tonumber(e.key)) ~= true then
        local k = realm .. "|" .. e.key
        now[k] = e.ask
        if seen[k] ~= e.ask then fresh[#fresh + 1] = e end
      end
    end
    for k, v in pairs(seen) do
      if k:sub(1, #realm + 1) ~= realm .. "|" then now[k] = v end   -- another realm's stay
    end
    cfg.popSeen = next(now) and now or nil
    if #fresh > MAXN then
      local names = {}
      for i = 1, #fresh do names[i] = M.ItemName(fresh[i].key) end
      show("undercut", nil, #fresh .. " of your items", table.concat(names, ", "))
      return
    end
    for _, e in ipairs(fresh) do
      show("undercut", e.key, M.ItemName(e.key), "Now " .. M.MoneyPlain(e.cur) .. ", you ask " .. M.MoneyPlain(e.ask))
    end
  end

  local waiting
  M.On("DATA_CHANGED", function(scope)
    if waiting or not (scope == "prices" or scope == "live" or scope == "sync" or scope == "inventory") then return end
    local cfg = conf()
    if not (cfg and cfg.popUndercut == true) then return end
    waiting = true
    C_Timer.After(1.5, function() waiting = nil; M.CheckUndercuts() end)
  end)

  M._popups = pops   -- for the tests
end

-- tab 1 of the window (the tab registry is missing only after a /reload into a new version)
if M.RegisterTab then
  M.RegisterTab({ id = "Start", index = 1, module = "core",
    build = function(panel) M.BuildHome(panel) end,
    refresh = function() if M.RefreshHome then M.RefreshHome() end end,
    onHide = function() M.TilesUnlock(false) end,
    hint = function()
      if M.db and M.db.config and M.db.config.homeView == "classic" then
        return "click a card for its tab   \194\183   right-click an item to watch it   \194\183   alt: post stats to chat"
      end
      if arranging then
        return "drag a tile to its place   \194\183   S / M / L: its width   \194\183   " .. XMARK .. ": off the page   \194\183   Done locks the page"
      end
      return "click an item for its chart   \194\183   right-click: item menu   \194\183   hover a card title for how it is computed"
    end })
end
