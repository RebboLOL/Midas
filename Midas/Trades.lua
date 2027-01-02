-- Midas – Trades: trading history (buys / sells / returns) and a "sellability"
-- rating per item. Auction trades come from the auction-house mail you receive
-- (the mailbox is the only reliable source of *realized* auctions); vendor buys
-- and the player trade window are booked once they completed. Persisted in
-- SavedVariables.
--
--   sold mail      -> your auction sold     (money in mail, no attachment)
--   expired mail   -> auction came back     (item attached, no money)
--   won mail       -> you bought an item    (item attached)
--   outbid mail    -> your bid refunded     (money back)
--
-- Sell-through (sold / (sold + returned)) tells us how well the price was set:
--   ~all sold      -> probably too cheap
--   some / some    -> price well chosen
--   ~all returned  -> too expensive
local ADDON, M = ...

-- ===== Storage ==============================================================
local function tradeDB()
  if not M.db then return nil end
  M.db.trade = M.db.trade or {}
  local t = M.db.trade
  t.log = t.log or {}
  t.seen = t.seen or {}
  t.mail = t.mail or {}
  t.nameIndex = t.nameIndex or {}
  return t
end

-- every new entry of the trade log goes through here: the bus hears about it
-- (TRADE_RECORDED, the public event of API.lua) before any trimming of the log
local function logTrade(t, e)
  t.log[#t.log + 1] = e
  M.Fire("TRADE_RECORDED", e)
end

local function charKey()
  return (M.CharKey and M.CharKey())
    or (UnitName("player") or "?") .. "-" .. (GetRealmName() or "?")
end

-- Everything derived from the log. The windowed aggregates also go stale when
-- the scan day rolls over, not only when the log changes.
local function dropCaches()
  M._tradeStats, M._realizedCache, M._outcomeById, M._boughtCache = nil, nil, nil, nil
  M._tradeIdx, M._tradeCosts = nil, nil
end

local function syncDay()
  local d = M.GetScanDay()
  if M._tradeDay == d then return end
  local rolled = M._tradeDay ~= nil
  M._tradeDay = d
  dropCaches()
  -- deferred: this runs inside Metrics via RealizedSell/OutcomeCounts
  if rolled and M.DirtyAnalysis then
    C_Timer.After(0, function() M.DirtyAnalysis(true, false, "day") end)
  end
end

-- Where the realized-sales window of the realm starts (M.RealizedSell: sales
-- per day count only the days the log covers, from its oldest entry on).
local function windowStart(t, realm)
  local cutoff = M.GetScanDay() - (M.C.SELL_WINDOW or 60)
  local oldest
  for _, e in ipairs(t.log) do
    if e.realm == realm and e.day and (not oldest or e.day < oldest) then oldest = e.day end
  end
  return math.max(cutoff, oldest or cutoff)
end

-- After the log changed: ids = set of the item ids whose entries came or went
-- (their sell-through and realized sales), ws0 = windowStart before the change.
-- A moved window changes the sales per day of every item that sold: all again.
-- The liquidity classes the sell-odds curve took in (M.CurveNote) follow.
local function logChanged(t, ws0, ids, why)
  dropCaches()
  local cls = M._curveTouched
  M._curveTouched = nil
  if not M.DirtyItems then return end
  if ws0 and windowStart(t, M.RealmKey()) ~= ws0 then
    M.DirtyAnalysis(true, false, why)   -- the archive did not move: keep the newest day
    return
  end
  local keys = {}
  for id in pairs(ids) do keys[#keys + 1] = tostring(id) end
  if keys[1] then M.DirtyItems(keys, why, false, true) end
  if cls then M.DirtyClasses(cls, why) end
end

-- drop the oldest entries over the hard cap; their ids go into `ids`
local function capLog(t, ids)
  local max = M.C.TRADE_LOG_MAX or 20000   -- hard cap: runaway backstop only
  local n = #t.log - max
  if n <= 0 then return false end
  for i = 1, n do
    local e = t.log[i]
    if e.id then ids[e.id] = true end
  end
  local keep = {}
  for i = n + 1, #t.log do keep[#keep + 1] = t.log[i] end
  t.log = keep
  return true
end

-- Strip the trailing "(N)" stack size the AH puts in mail subjects, so a name is
-- the same regardless of how big the stack was ("Iron Bar (20)" -> "Iron Bar").
local function cleanItemName(nm)
  if not nm or nm == "" then return nm end
  return (nm:gsub("%s*%(%d+%)%s*$", ""))
end
M.CleanItemName = cleanItemName

-- Grouping key for the By-Item view: the cleaned item name, so the same item is
-- always ONE group regardless of stack size or whether its id has resolved yet
-- (item info is cold right after login, so an id-based key would fragment). Done
-- live here too, so grouping is correct even before the one-time data migration.
local function tradeKey(e)
  local nm = e.name
  if (not nm or nm == "") and e.id then nm = M.ItemName(tostring(e.id)) end
  if nm and nm ~= "" and not nm:find("^Item #") then return cleanItemName(nm):lower() end
  return e.id and ("id:" .. e.id) or "?"
end
M.TradeKey = tradeKey

-- ===== Locale-safe subject classification ===================================
-- WoW ships the AH mail subjects as global format strings ("Auction successful:
-- %s"). We match on the literal text *before* the %s, so this works in every
-- client language without hard-coding strings.
local SUBJ
local function prefixOf(fmt)
  if type(fmt) ~= "string" then return nil end
  local i = fmt:find("%%s")        -- position of the "%s" token
  if i then return fmt:sub(1, i - 1) end
  return fmt
end

local function ensureSubjects()
  if SUBJ then return SUBJ end
  SUBJ = {
    sold      = prefixOf(AUCTION_SOLD_MAIL_SUBJECT),     -- "Auction successful: %s"
    expired   = prefixOf(AUCTION_EXPIRED_MAIL_SUBJECT),  -- "Auction expired: %s"
    removed   = prefixOf(AUCTION_REMOVED_MAIL_SUBJECT),  -- "Auction cancelled: %s"
    won       = prefixOf(AUCTION_WON_MAIL_SUBJECT),      -- "Auction won: %s"
    outbid    = prefixOf(AUCTION_OUTBID_MAIL_SUBJECT),   -- "Outbid on: %s"
  }
  return SUBJ
end

local function startsWith(s, p)
  return p and p ~= "" and s:sub(1, #p) == p
end

-- subject -> kind, itemName (name captured from the part after the prefix)
local function classify(subject)
  if not subject then return nil end
  local S = ensureSubjects()
  if startsWith(subject, S.sold)    then return "sold",      subject:sub(#S.sold + 1) end
  if startsWith(subject, S.won)     then return "bought",    subject:sub(#S.won + 1) end
  if startsWith(subject, S.expired) then return "returned",  subject:sub(#S.expired + 1) end
  if startsWith(subject, S.removed) then return "cancelled", subject:sub(#S.removed + 1) end
  if startsWith(subject, S.outbid)  then return "outbid",    subject:sub(#S.outbid + 1) end
  return nil
end

-- Best guess at the buyout a now-expired auction was listed at, from the active
-- listings we cached while the AH Auctions tab was open (the expired mail itself
-- carries no price). Prefer entries with the same stack size; median of recent buyouts.
local function estListPrice(t, id, count)
  local arr = t and t.listings and t.listings[id]
  if not arr or #arr == 0 then return nil end
  local units = {}
  for _, l in ipairs(arr) do
    if (not count) or count == 0 or l.count == count then units[#units + 1] = l.buyout end
  end
  if #units == 0 then for _, l in ipairs(arr) do units[#units + 1] = l.buyout end end
  table.sort(units)
  return units[math.floor((#units + 1) / 2)]
end

-- ===== Mail identity ========================================================
-- A mail carries no id we can read. Per character it is identified by kind,
-- item, money (bought: the invoice price) and its expiry; identical mails are
-- matched one-to-one. AH mails live 30 days, so the expiry also dates the trade.
local MAIL_LIFE  = 30 * 86400
local MAIL_TOL   = 30    -- s: the same mail's expiry estimate wobbles by a few seconds between passes
local LEGACY_TOL = 300   -- s: t.seen expiries were taken from a stale daysLeft, so they run late

-- daysLeft only moves when the server resends the inbox, so "now + daysLeft"
-- creeps forward with the clock in between. Each daysLeft value is anchored to
-- the moment it was first read, which keeps one expiry per mail across passes.
local dlAnchor = {}

local function mailKey(kind, name, id, money, gross)
  local who = (name and name ~= "" and name:lower()) or id or "?"
  return kind .. "|" .. who .. "|" .. money .. "|" .. ((kind == "bought") and gross or 0)
end

-- nearest unclaimed stored expiry within MAIL_TOL
local function takeSlot(slots, claimed, expiry)
  local best, bestD
  for j = 1, #slots do
    if not claimed[j] then
      local d = math.abs(slots[j] - expiry)
      if d <= MAIL_TOL and (not bestD or d < bestD) then best, bestD = j, d end
    end
  end
  return best
end

-- t.seen holds "kind|id-or-name|money|hour#n" -> expiry, without the character.
-- Mails logged under that scheme must not be logged again; each entry is used
-- up by at most one mail and then dropped.
local function legacyIndex(t)
  if not next(t.seen) then return nil end
  local idx = {}
  for h, exp in pairs(t.seen) do
    local base = h:match("^(.*)|%-?%d+#%d+$")
    if base then
      local arr = idx[base]; if not arr then arr = {}; idx[base] = arr end
      arr[#arr + 1] = { h = h, exp = exp }
    end
  end
  return idx
end

local function takeLegacy(t, idx, base, expiry)
  local arr = idx[base]
  if not arr then return false end
  local best, bestD
  for j, o in ipairs(arr) do
    local d = o.exp - expiry
    if d >= -MAIL_TOL and d <= LEGACY_TOL and (not bestD or math.abs(d) < bestD) then
      best, bestD = j, math.abs(d)
    end
  end
  if not best then return false end
  t.seen[arr[best].h] = nil
  table.remove(arr, best)
  return true
end

-- ===== Which auction house, and what the listing cost =======================
-- A mail names neither the auction house in a way every client shares nor the
-- deposit a returned auction lost. So what this character posts and bids is noted
-- as it happens, with the house it happened at, and matched to the mail later:
--   trade.posts[char] = { { id, q, left, unit, dep, ts, h }, ... }
--   trade.buys[char]  = { { id, q, amt, ts, h }, ... }
-- h = "n" at a neutral auction house, "f" at the faction's; run = the duration as
-- the client was told. Where several notes fit a mail and differ, the mail stays
-- without that value and the notes stay for the mails still to come.
local NOTE_KEEP = 32 * 86400   -- s: an auction runs up to 2 days, its mail waits 30
local NOTE_MAX  = 600          -- per character
local RUN_MAX   = 49 * 3600    -- s: longest auction plus the hour a sale's gold travels
local RUN_SLACK = 120          -- s: the arrival worked out from daysLeft wobbles
-- hours an auction runs by the choice made (the clients differ: 2/8/24 or 12/24/48)
local RUNS      = { { 2, 12 }, { 8, 24 }, { 24, 48 } }
local RUN_ANY   = { 2, 8, 12, 24, 48 }
local RUN_NEAR  = 900          -- s: an expired auction's mail comes this close to its end
local NOTE_WAIT = 10           -- s a post or a bid waits for its gold to leave

local function clean(v) return v ~= nil and not (issecretvalue and issecretvalue(v)) end
local function int(v) return clean(v) and type(v) == "number" and v or nil end

-- notes of every character past their time go once per session: a character
-- that never logs in again would keep its own for good
local notesPruned
local function pruneNotes(t)
  notesPruned = true
  local cut = time() - NOTE_KEEP
  for _, field in ipairs({ "posts", "buys" }) do
    for char, list in pairs(type(t[field]) == "table" and t[field] or {}) do
      for i = #list, 1, -1 do if (list[i].ts or 0) < cut then table.remove(list, i) end end
      if not list[1] then t[field][char] = nil end
    end
  end
end

local function storeNote(field, o)
  local t = tradeDB(); if not t then return end
  if not notesPruned then pruneNotes(t) end
  if type(t[field]) ~= "table" then t[field] = {} end
  local char = charKey()
  local list = t[field][char]
  if not list then list = {}; t[field][char] = list end
  while list[1] and (#list >= NOTE_MAX or time() - (list[1].ts or 0) > NOTE_KEEP) do table.remove(list, 1) end
  list[#list + 1] = o
end

-- The hooks run when the client asks, and the server may still refuse. A note
-- counts once gold has left: the deposit of a post, the price of a bid.
local waiting, purse = {}, nil
local function myGold() return GetMoney and int(GetMoney()) or nil end

local function addNote(field, o, cost, wait)
  o.ts, o.h = time(), M.AtNeutralAH() and "n" or "f"
  local gold = myGold()
  if not cost or not gold then storeNote(field, o) return end
  purse = purse or gold
  local now = GetTime()
  for i = #waiting, 1, -1 do if now > waiting[i].to then table.remove(waiting, i) end end
  waiting[#waiting + 1] = { field = field, o = o, cost = cost, to = now + (wait or NOTE_WAIT) }
end

local function onPurse()
  local gold = myGold(); if not gold then return end
  local spent = (purse or gold) - gold
  purse = gold
  if spent <= 0 or not waiting[1] then return end
  local now = GetTime()
  local function take(i)
    local w = table.remove(waiting, i)
    storeNote(w.field, w.o)
    return w.cost
  end
  for i = #waiting, 1, -1 do if now > waiting[i].to then table.remove(waiting, i) end end
  -- the newest that cost just this
  for i = #waiting, 1, -1 do
    if math.abs(waiting[i].cost - spent) <= 1 then take(i) return end
  end
  -- a purchase whose price is not known (cost 0) accounts for any sum
  for i = #waiting, 1, -1 do
    if waiting[i].cost == 0 then take(i) return end
  end
  -- several answers in one update, or a deposit the client estimated a little
  -- high: newest first, as far as the sum goes
  for i = #waiting, 1, -1 do
    if waiting[i].cost <= spent * 1.1 + 1 then spent = spent - take(i) end
  end
end
do
  local ev = CreateFrame("Frame")
  M.SafeRegister(ev, "PLAYER_MONEY")
  ev:SetScript("OnEvent", onPurse)
end

-- q units of one item at `unit` copper each; dep = deposit paid for all of them
local function notePost(id, q, unit, dep, run, wait)
  id, q, unit, dep = int(id), int(q), int(unit), int(dep)
  if not id or not q or q <= 0 then return end
  dep = (dep and dep > 0) and dep or nil
  addNote("posts", { id = id, q = q, left = q, unit = unit, dep = dep, run = int(run) }, dep, wait)
end

local function noteBuy(id, q, amt)
  id, q, amt = int(id), int(q), int(amt)
  if not (id or amt) then return end
  addNote("buys", { id = id, q = q, amt = amt }, amt or 0)
end

-- The note a mail belongs to. fits(o, age) = nil (another auction) or a score;
-- the best score wins, and of several with that score the oldest. Second value:
-- all notes with that score.
local function findNote(list, arrived, fits)
  local best, bestS, tier
  for i = 1, #(list or {}) do
    local o = list[i]
    local age = arrived and arrived - (o.ts or 0)
    if not age or (age >= -RUN_SLACK and age <= RUN_MAX + RUN_SLACK) then
      local s = fits(o, age)
      if s then
        if age and age < 0 then s = s - 8 end   -- posted after the mail: only the wobble allows it
        if not bestS or s > bestS then best, bestS, tier = i, s, { o }
        elseif s == bestS then tier[#tier + 1] = o end
      end
    end
  end
  return best, tier
end

-- what all notes of a tier agree on (numbers within a copper), nil when not
local function agreed(tier, value)
  local v = value(tier[1])
  for i = 2, #tier do
    local x = value(tier[i])
    if v == nil or x == nil then return nil end
    if type(v) == "number" then
      if math.abs(x - v) > 1 then return nil end
    elseif x ~= v then return nil end
  end
  return v
end

-- How an age stands to the end of a posting: true at its end (one of the ends
-- the choice can mean), false once it must be over, nil while it may still run.
local function atEnd(o, age)
  local run = o.run
  local hours = run and RUNS[run] or RUN_ANY
  if run and run > 48 then hours = { run / 60 } end   -- minutes on old clients
  for _, h in ipairs(hours) do
    if math.abs(age - h * 3600) <= RUN_NEAR then return true end
  end
  if age > hours[#hours] * 3600 + RUN_NEAR then return false end
  return nil
end

-- The sender of an auction mail: "Horde Auction House" / "Blackwater Auction
-- House" on Classic, those say it for certain. WoW Forever writes just "Horde",
-- and whether a neutral auction house there does the same is not known: a sale
-- shows its house by the cut, so sales teach which sender stands for which
-- house (trade.senders, "x" = both). A learned name counts only when another
-- name was learned for the other house. Second value: certain.
local function senderHouse(t, sender)
  if not clean(sender) or type(sender) ~= "string" or sender == "" then return nil end
  local known = t.senders and t.senders[sender]
  if sender:find("Blackwater", 1, true) and (known or "n") == "n" then return "n", true end
  for _, w in ipairs({ "Alliance", "Horde", FACTION_ALLIANCE or false, FACTION_HORDE or false }) do
    if type(w) == "string" and w ~= "" and sender ~= w and sender:find(w, 1, true)
       and (known or "f") == "f" then return "f", true end
  end
  if known and known ~= "x" then
    for _, h in pairs(t.senders) do
      if h ~= "x" and h ~= known then return known, false end
    end
  end
  return nil
end

local function learnSender(t, sender, house)
  if not clean(sender) or type(sender) ~= "string" or sender == "" then return end
  t.senders = t.senders or {}
  -- a faction's bare name on a neutral sale: that client signs both with it
  if house == "n" and (sender == "Alliance" or sender == "Horde"
     or sender == FACTION_ALLIANCE or sender == FACTION_HORDE) then house = "x" end
  local known = t.senders[sender]
  if known == nil then t.senders[sender] = house
  elseif known ~= house then t.senders[sender] = "x" end
end

-- One newly logged mail: its auction house, and for an auction that came back
-- the lost deposit and the price that was asked (both nil when it was posted
-- without Midas watching, or when several postings fit and differ). Uses up the
-- units of the matching note when it is the only one that fits.
-- sized: the mail told how many units sold.
local function settleNote(t, char, e, sender, arrived, sized)
  local bySender, certain = senderHouse(t, sender)
  local n = (e.count and e.count > 0) and e.count or 1
  local function house(o) return o.h end
  if e.kind == "bought" then
    local list = t.buys and t.buys[char]
    local i, tier = findNote(list, arrived, function(o, age)
      if o.id and e.id and o.id ~= e.id then return nil end
      if certain and o.h and o.h ~= bySender then return nil end
      -- a buyout's mail comes at once, a won bid's at the end of the auction
      local s = (age and age <= 600) and 4 or 0
      if o.amt then return math.abs(o.amt - (e.gross or 0)) <= 1 and s + 2 or nil end
      return (o.id and o.id == e.id and o.q == n) and s + 1 or nil
    end)
    local h = i and agreed(tier, house)
    if i and #tier == 1 then table.remove(list, i) end
    e.house = certain and bySender or h or bySender
    return
  end
  if e.kind ~= "sold" and e.kind ~= "returned" and e.kind ~= "cancelled" then
    e.house = bySender
    return
  end
  local byCut
  if e.kind == "sold" and (e.gross or 0) >= 100 then
    byCut = M.NeutralSale(e) and "n" or "f"
    learnSender(t, sender, byCut)
  end
  local want = byCut or (certain and bySender) or nil
  local list = t.posts and t.posts[char]
  local i, tier = findNote(list, arrived, function(o, age)
    if not e.id or o.id ~= e.id then return nil end
    if want and o.h and o.h ~= want then return nil end
    local left = o.left or 0
    if e.kind == "sold" and not sized then   -- only the whole rest at its price proves itself
      return (o.unit and math.abs(o.unit * left - (e.gross or 0)) <= left) and 2 or nil
    end
    if left < n then return nil end
    local s = (left == n) and 1 or 0
    if e.kind == "sold" and o.unit and math.abs(o.unit * n - (e.gross or 0)) <= n then s = s + 2 end
    if age then
      local ends = atEnd(o, age)
      if e.kind == "returned" then
        -- it comes back when its time is up. Until one mail has shown that the
        -- ends work out on this client, another age is let through.
        if ends then s = s + 4
        elseif ends == false or t.runSeen then return nil end
      elseif ends == false and (e.kind ~= "sold" or age > RUN_MAX) then return nil end
    end
    return s
  end)
  local h
  if i then
    local o = list[i]
    local used = (e.kind == "sold" and not sized) and o.left or n
    if e.kind == "returned" and arrived and atEnd(o, arrived - o.ts) then t.runSeen = true end
    h = agreed(tier, house)
    if e.kind ~= "sold" then
      local dep = agreed(tier, function(x) return x.dep and x.dep * n / x.q end)
      local ask = agreed(tier, function(x) return x.unit and x.unit * n end)
      if dep then e.dep = math.floor(dep + 0.5) end
      if ask and ask > 0 then e.ask = math.floor(ask + 0.5) end
    end
    if #tier == 1 then
      o.left = o.left - used
      if o.left <= 0 then table.remove(list, i) end
    end
  end
  e.house = want or h or bySender
end

-- ===== Scan the inbox and append new trade events ===========================
function M.ScanTradeMail()
  local t = tradeDB(); if not t then return end
  local n, onServer = 0, nil
  if GetInboxNumItems then n, onServer = GetInboxNumItems() end
  n = n or 0
  -- an empty list is also what the client reports before the inbox has loaded,
  -- so it proves nothing about collected mail
  if n == 0 then return end
  local now, day = time(), M.GetScanDay()
  local realm, char = M.RealmKey(), charKey()
  local added = 0
  local store = t.mail[char]
  if not store then store = {}; t.mail[char] = store end
  local claimed = {}        -- key -> { [slot] = true }: stored mails present in this pass
  local complete = (onServer == nil) or n >= onServer   -- the inbox shows at most 50 mails
  local legacy = legacyIndex(t)
  t.mailSince = t.mailSince or now
  local anchors = {}
  -- for the analysis: the window start before the first change, the item ids
  -- whose entries came or went
  local ws0, ids = nil, {}
  local news = {}           -- the entries of this pass, still without their house

  for i = 1, n do
    local _, _, sender, subject, money, _, daysLeft = GetInboxHeaderInfo(i)
    local at = now
    if daysLeft then
      at = dlAnchor[daysLeft] or now
      anchors[daysLeft] = at
    end
    local kind, capName = classify(subject)
    if kind then
      money = money or 0
      -- the subject carries the stack size as a trailing "(N)" (e.g. "Iron Bar (20)");
      -- pull it out and strip it so the name stays clean -- otherwise the same item
      -- splits into one group per stack size.
      local subjCount
      if capName then
        subjCount = tonumber(capName:match("%((%d+)%)%s*$"))
        capName = (capName:gsub("%s*%(%d+%)%s*$", ""))
      end
      -- resolve item id / name / count
      local id, name, count, suffix
      if kind == "returned" or kind == "cancelled" or kind == "bought" then
        local link = GetInboxItemLink and GetInboxItemLink(i, 1)
        if link then id = tonumber(link:match("item:(%d+)")) end
        if link and kind == "bought" and M.GearLinkSuffix then suffix = M.GearLinkSuffix(link) end
        local nm, _, _, cnt = GetInboxItem(i, 1)
        name = capName or nm
        -- a multi-stack buy/return arrives as ONE mail with one attachment per
        -- stack (43 scraps = 20 + 20 + 3): sum every slot, not just the first
        local total = cnt or 0
        for a = 2, (ATTACHMENTS_MAX_RECEIVE or 16) do
          local _, _, _, c = GetInboxItem(i, a)
          if c then total = total + c end
        end
        count = math.max(total, subjCount or 0)
        if count == 0 then count = 1 end
        id = id or (name and (t.nameIndex[name:lower()] or M.NameToID(name)))
        if id and name then t.nameIndex[name:lower()] = id end
      else
        name = capName
        count = subjCount or 0   -- stack size now comes from the subject "(N)"
        id = name and (t.nameIndex[name:lower()] or M.NameToID(name)) or nil
      end

      -- money breakdown via invoice (may be nil); mail money = net ground truth
      local gross, fee, net = 0, 0, 0
      local sized = true
      local _, _, _, bid, buyout, deposit, consignment
      if GetInboxInvoiceInfo then
        _, _, _, bid, buyout, deposit, consignment = GetInboxInvoiceInfo(i)
      end
      if kind == "sold" then
        -- the sale mail also refunds the listing deposit: that is our own money
        -- coming back, not sale proceeds (verified 18.09.: 14 Linen sold for 350c
        -- -> mail 433c = 350 - 17 cut + 100 deposit)
        deposit = (deposit and deposit > 0 and deposit < money) and deposit or 0
        net   = money - deposit
        fee   = consignment or 0
        gross = net + fee     -- sale price = proceeds + AH cut; robust (invoice buyout is unreliable, gross >= net)
        if not count or count == 0 then
          count = id and gross > 0 and M.AuctionSize(id, gross) or nil
          sized = count ~= nil
          count = count or 1
        end
      elseif kind == "bought" then
        local paid = bid or buyout or money or 0
        gross, net = paid, -paid
      elseif kind == "outbid" then
        net = money     -- refund coming back to you
      end

      -- estimate the listed price of a failed auction (the expired mail has no price);
      -- kept for future price-vs-outcome calibration, not used for pricing yet
      local listPrice
      if kind == "returned" and id then listPrice = estListPrice(t, id, count) end
      -- don't log a money-bearing mail until its gold/invoice has loaded, else we'd
      -- store a phantom 0c entry (a later inbox update catches the complete one)
      local incomplete = ((kind == "sold" or kind == "outbid") and money <= 0)
                      or (kind == "bought" and (gross or 0) <= 0)
      if incomplete then complete = false end   -- unmatched stored mails may be this one
      if incomplete and not M._mailRescan then
        -- a won mail's price lives only in its invoice, which the server loads
        -- lazily -- if the player loots the mail before another inbox pass runs,
        -- the buy would be lost forever. One debounced re-scan shortly after
        -- gives the invoice time to arrive while the mail is still there.
        M._mailRescan = true
        C_Timer.After(2, function() M._mailRescan = nil; M.ScanTradeMail() end)
      end
      if not incomplete then
        -- a mail stays in the inbox until collected: log it the first time only
        local expiry = math.floor(at + (daysLeft or 0) * 86400)
        local key = mailKey(kind, name, id, money, gross)
        local slots = store[key]; if not slots then slots = {}; store[key] = slots end
        local cl = claimed[key]; if not cl then cl = {}; claimed[key] = cl end
        local slot = takeSlot(slots, cl, expiry)
        local fresh = not slot
        if fresh then
          slots[#slots + 1] = expiry
          cl[#slots] = true
          if legacy and expiry - MAIL_LIFE <= t.mailSince + MAIL_TOL then
            local tail = "|" .. money
            fresh = not ((id and takeLegacy(t, legacy, kind .. "|" .. id .. tail, expiry))
                      or (name and takeLegacy(t, legacy, kind .. "|" .. name .. tail, expiry))
                      or ((not id and not name) and takeLegacy(t, legacy, kind .. "|?" .. tail, expiry)))
          end
        else
          cl[slot] = true
        end
        if fresh then
          -- the trade happened when the mail arrived, not when it was collected
          local tday, arrived = day, nil
          if daysLeft and daysLeft > 0 and daysLeft <= 30 then
            arrived = expiry - MAIL_LIFE
            tday = math.floor((arrived - M.C.SCAN_DAY_0) / 86400)
          end
          ws0 = ws0 or windowStart(t, realm)
          if id then ids[id] = true end
          local entry = {
            ts = now, day = tday, kind = kind,
            id = id, name = name, count = count,
            gross = gross, fee = fee, net = net,
            listPrice = listPrice,
            char = char, realm = realm,
          }
          -- a whole inbox is logged in one second: the minutes the mail had waited tell
          -- which buy was the last one (M.LastBuy). Minutes, not the time itself: the
          -- saved file holds only so many different numbers, and these repeat.
          -- suffix: the variant of gear with a random suffix
          if kind == "bought" then
            entry.wait = arrived and math.max(0, math.floor((now - arrived) / 60)) or nil
            entry.suffix = suffix
          end
          news[#news + 1] = { e = entry, n = #news, sender = sender, at = arrived, day = tday, sized = sized }
          logTrade(t, entry)
          added = added + 1
          -- this mail proves the listing ended: drop it from the still-cached
          -- owner list, or the inbox content and the stale auction row would
          -- both count toward net worth (Inventory.lua owns the cache)
          if M.AuctionSettled and id
             and (kind == "sold" or kind == "returned" or kind == "cancelled") then
            M.AuctionSettled(id, (count and count > 0) and count or 1, kind)
          end
        end
      end
    end
  end

  -- The inbox may show the newest mail first; the notes are used up in the order
  -- the auctions ended. A cancelled one proves nothing by its time or price: it
  -- comes last and finds what the others left.
  table.sort(news, function(a, b)
    local ca, cb = a.e.kind == "cancelled", b.e.kind == "cancelled"
    if ca ~= cb then return cb end
    local x, y = a.at or math.huge, b.at or math.huge
    if x ~= y then return x < y end
    return a.n < b.n
  end)
  for _, m in ipairs(news) do
    local e = m.e
    settleNote(t, char, e, m.sender, m.at, m.sized)
    -- feed the sell-odds calibration (Fair price v2). A sold outcome only
    -- counts while the listings cache could also have priced an expiry of
    -- this item -- same observability for both outcomes keeps the measured
    -- sell-through honest (else sales would be over-counted).
    -- (an auction at a neutral AH says nothing about your own market)
    local id, calPrice = e.id, nil
    if e.kind == "sold" then
      if t.listings and id and t.listings[id] and #t.listings[id] > 0
         and e.house ~= "n" then calPrice = e.gross end
    elseif e.kind == "returned" and e.house ~= "n" then
      calPrice = e.listPrice
    end
    if M.CurveNote and id and calPrice and calPrice > 0 then
      local cnt = (e.count and e.count > 0) and e.count or 1
      local s = M.GetSeries(tostring(id))
      local f7 = s and M.Floor7 and M.Floor7(s, m.day)
      if f7 and f7 > 0 then
        M.CurveNote(M.LiqClass(s), (calPrice / cnt) / f7, e.kind == "sold")
      end
    end
  end
  dlAnchor = anchors

  -- a complete pass saw every mail of this character: stored mails it did not
  -- see were collected, and an identical mail arriving later is a new one
  if complete then
    for key, slots in pairs(store) do
      local cl = claimed[key]
      local keep = {}
      if cl then
        for j = 1, #slots do if cl[j] then keep[#keep + 1] = slots[j] end end
      end
      store[key] = (#keep > 0) and keep or nil
    end
  end
  for ck, st in pairs(t.mail) do
    for key, slots in pairs(st) do
      for j = #slots, 1, -1 do if slots[j] < now then table.remove(slots, j) end end
      if #slots == 0 then st[key] = nil end
    end
    if next(st) == nil then t.mail[ck] = nil end
  end

  -- prune dedup memory + trim the log by AGE, not by a fixed entry count: the
  -- old 3000-entry FIFO rolled a busy trader's buys out after ~2 weeks, silently
  -- starving the chart dots, Avg Buy, sell-through and the Fair anchor of the
  -- 60-day window they are supposed to see. Keep SELL_WINDOW plus slack.
  for h, exp in pairs(t.seen) do if exp < now then t.seen[h] = nil end end
  local cutoff = now - (M.C.TRADE_LOG_DAYS or 75) * 86400
  local drop = 0
  for i = 1, #t.log do
    if (t.log[i].ts or 0) < cutoff then drop = drop + 1 else break end
  end
  local removed = false
  if drop > 0 then
    ws0 = ws0 or windowStart(t, realm)
    local keep, n = {}, 0
    for i = 1, drop do local e = t.log[i]; if e.id then ids[e.id] = true end end
    for i = drop + 1, #t.log do n = n + 1; keep[n] = t.log[i] end
    t.log = keep
    removed = true
  end
  if #t.log > (M.C.TRADE_LOG_MAX or 20000) then
    ws0 = ws0 or windowStart(t, realm)
    removed = capLog(t, ids) or removed
  end

  -- Fair depends on trade outcomes: the items of these mails (and the classes
  -- of the sell-odds curve they fed) are worked out again
  if added > 0 or removed then logChanged(t, ws0, ids, "mail") end
  if added > 0 then
    M.Fire("DATA_CHANGED", "trades", true)
  end
end

-- ===== History slice (newest first) for the log view ========================
function M.TradeLog(realm, limit)
  local out = {}
  local t = tradeDB(); if not t then return out end
  for i = #t.log, 1, -1 do
    local e = t.log[i]
    if not realm or e.realm == realm then
      out[#out + 1] = e
      if limit and #out >= limit then break end
    end
  end
  return out
end

-- ===== Individual transactions for one item (newest first) ==================
-- Used by the By-Item expand row: returns every sell/buy/return for an item key
-- so the UI can show the per-transaction price, not just the aggregate net.
function M.ItemTradeLog(key, realm)
  realm = realm or M.RealmKey()
  local out = {}
  local t = tradeDB(); if not t then return out end
  for i = #t.log, 1, -1 do
    local e = t.log[i]
    if e.realm == realm and tradeKey(e) == key then out[#out + 1] = e end
  end
  return out
end

-- Reverse item-name -> id from the market archive. "Sold" mails carry no
-- attachment (so no id); without this they'd never link to market data, leaving
-- the vs-median column and the price chart empty. Built lazily, cached per session.
local nameToId, bySuffix
local noSuffix = {}

-- Random-suffix gear ("Revenant Boots of the Bear") is archived as
-- "gr:<id>:of the Bear", never under its full name: split at each " of " and
-- accept the base id only when exactly that archive key exists.
local function suffixedID(name)
  local unsure = false
  local from = 1
  while true do
    local s = name:find(" of ", from, true)
    if not s then break end
    local base = name:sub(1, s - 1):lower()
    for _, id in ipairs(bySuffix[name:sub(s + 1)] or {}) do
      local nm = M.GetItemInfo(id)
      if nm then
        if nm:lower() == base then return id end
      else
        unsure = true
      end
    end
    from = s + 1
  end
  if not unsure then noSuffix[name] = true end
  return nil
end

function M.NameToID(name)
  if not name or name == "" then return nil end
  if not nameToId then
    nameToId, bySuffix = {}, {}
    for key in pairs(M.IterItems()) do
      local id = tonumber(key)
      if id then
        local nm = M.ItemName(key)
        if nm and not nm:find("^Item #") and not nm:find("^#") and not nm:find("^Pet ") then
          nameToId[nm:lower()] = id
        end
      elseif type(key) == "string" then
        local gid, suffix = key:match("^gr:(%d+):(.+)$")
        -- a suffix number not moved to its text yet (Data.lua M.GearKey)
        if gid and suffix:find("^%d+$") then suffix = M.GearSuffixLabel and M.GearSuffixLabel(suffix) end
        if gid and suffix then
          local arr = bySuffix[suffix]; if not arr then arr = {}; bySuffix[suffix] = arr end
          arr[#arr + 1] = tonumber(gid)
        end
      end
    end
  end
  local lname = name:lower()
  local id = nameToId[lname]
  if id or noSuffix[name] or not name:find(" of ", 1, true) then return id end
  id = suffixedID(name)
  if id then nameToId[lname] = id end
  return id
end

-- ===== Own-auction stack sizes (to recover sell unit prices) =================
-- "Sold" mails don't carry the stack size. We cache it from your own active
-- auctions (id|buyout -> count) whenever the AH Auctions tab is open, then match a
-- sold mail's buyout back to its stack size to get the per-unit sale price.
function M.RememberAuctionSize(id, buyout, count)
  local t = tradeDB(); if not t then return end
  if not (id and buyout and buyout > 0 and count and count > 0) then return end
  t.sizes = t.sizes or {}
  local key = id .. "|" .. buyout
  if t.sizes[key] == nil then
    t.sizesN = (t.sizesN or 0) + 1
    if t.sizesN > 4000 then t.sizes = {}; t.sizesN = 1 end  -- soft cap; sizes re-learn
  end
  t.sizes[key] = count
end

function M.AuctionSize(id, buyout)
  local t = tradeDB()
  if not t or not t.sizes or not id or not buyout or buyout <= 0 then return nil end
  return t.sizes[id .. "|" .. buyout]
end

-- Remember an active listing's buyout (from the AH Auctions tab) so a later
-- expired mail can be attributed a listed price (see estListPrice above).
function M.RememberListing(id, buyout, count)
  local t = tradeDB(); if not t then return end
  if not (id and buyout and buyout > 0) then return end
  t.listings = t.listings or {}
  local arr = t.listings[id]; if not arr then arr = {}; t.listings[id] = arr end
  arr[#arr + 1] = { buyout = buyout, count = count or 1, ts = time() }
  while #arr > 20 do table.remove(arr, 1) end   -- keep the most recent per item
end

-- ===== Sell-odds outcome counters (Fair price v2 calibration) ================
-- Rolling per-class counters of the user's auction outcomes by price ratio
-- (ask / 7-day floor at the time). Two ~CURVE_DAYS buckets rotate so the curve
-- follows the market and survives the raw log cap. Read by classAnchor (Logic.lua).
local function curveDB()
  local t = tradeDB(); if not t then return nil end
  t.curve = t.curve or {}
  local realm = M.RealmKey()
  local c = t.curve[realm]
  local day = M.GetScanDay()
  if not c then c = { epoch = day, cur = {}, prev = {} }; t.curve[realm] = c end
  if day - (c.epoch or 0) >= (M.C.CURVE_DAYS or 30) then
    c.prev, c.cur, c.epoch = c.cur, {}, day
    -- every class's counters moved
    local ct = M._curveTouched
    if not ct then ct = {}; M._curveTouched = ct end
    ct.all = true
  end
  return c
end

-- note one outcome: liquidity class, ask ratio r (unit ask / floor7), sold yes/no
function M.CurveNote(class, r, wasSold)
  if not class or not r or r <= 0.2 or r >= 8 then return end
  local c = curveDB(); if not c then return end
  local b = c.cur[class]
  if not b then b = { s = 0, n = 0, sr = 0, ssr = 0 }; c.cur[class] = b end
  b.n = b.n + 1
  b.sr = b.sr + r
  if wasSold then
    b.s = b.s + 1
    -- ratio stats of SOLD listings only (reality brake); sn tracks how many solds
    -- carry a ratio here, since buckets written by older builds lack the field
    b.ssr = (b.ssr or 0) + r
    b.sn  = (b.sn or 0) + 1
  end
  M._curveAnchor = nil
  -- the analysis redoes the items of this class (Trades logChanged, M.DirtyClasses)
  local ct = M._curveTouched
  if not ct then ct = {}; M._curveTouched = ct end
  ct[class] = true
end

-- merged counters for a class (cur + prev bucket): sold, total, sum-of-ratios,
-- plus ratio sum & count of the SOLD listings only
function M.CurveCounts(class)
  local t = tradeDB()
  local c = t and t.curve and t.curve[M.RealmKey()]
  local s, n, sr, ssr, sn = 0, 0, 0, 0, 0
  if c then
    local b = c.cur and c.cur[class]
    if b then s, n, sr, ssr, sn = s + b.s, n + b.n, sr + b.sr, ssr + (b.ssr or 0), sn + (b.sn or 0) end
    b = c.prev and c.prev[class]
    if b then s, n, sr, ssr, sn = s + b.s, n + b.n, sr + b.sr, ssr + (b.ssr or 0), sn + (b.sn or 0) end
  end
  return s, n, sr, ssr, sn
end

-- One-shot seed from the already-logged history (called stamp-gated from OnLogin).
-- Only the period where BOTH outcomes are observable is used: expired mails carry a
-- price only since listPrice stamping exists, so counting all-time sales against
-- few priced expiries would fake a high sell-through (survivor bias).
function M.SeedCurve()
  local t = tradeDB(); if not t then return 0 end
  local realm = M.RealmKey()
  local t0 = nil
  for _, e in ipairs(t.log) do
    if e.kind == "returned" and e.realm == realm and (e.listPrice or 0) > 0 then
      if not t0 or e.day < t0 then t0 = e.day end
    end
  end
  if not t0 then return 0 end
  local n = 0
  for _, e in ipairs(t.log) do
    if e.realm == realm and e.id and (e.day or 0) >= t0 and e.src ~= "trade" and M.TradeHouse(e) ~= "n"
       and (e.kind == "sold" or (e.kind == "returned" and (e.listPrice or 0) > 0)) then
      local cnt = (e.count and e.count > 0) and e.count or 1
      local unit = ((e.kind == "sold") and (e.gross or 0) or e.listPrice) / cnt
      local s = M.GetSeries(tostring(math.floor(e.id)))
      local f7 = s and M.Floor7 and M.Floor7(s, e.day)
      if unit > 0 and f7 and f7 > 0 then
        M.CurveNote(M.LiqClass(s), unit / f7, e.kind == "sold")
        n = n + 1
      end
    end
  end
  local ct = M._curveTouched
  M._curveTouched = nil
  if ct and M.DirtyClasses then M.DirtyClasses(ct, "curve") end
  return n
end

-- sold / returned auction counts per item id within SELL_WINDOW (per-item
-- refinement of the sell-odds curve). Cached per realm.
function M.OutcomeCounts(key, realm)
  realm = realm or M.RealmKey()
  local id = (M.BaseID and M.BaseID(key)) or tonumber(key)
  if not id then return 0, 0 end
  syncDay()
  M._outcomeById = M._outcomeById or {}
  local cache = M._outcomeById[realm]
  if not cache then
    cache = {}
    local t = tradeDB()
    if t then
      local cutoff = M.GetScanDay() - (M.C.SELL_WINDOW or 60)
      for _, e in ipairs(t.log) do
        -- auction outcomes only: a trade-window sale says nothing about how
        -- an ask fares at the AH, nor does an auction at a neutral AH
        if e.realm == realm and e.id and (e.day or 0) >= cutoff and e.src ~= "trade" and M.TradeHouse(e) ~= "n" then
          if e.kind == "sold" or e.kind == "returned" then
            local r = cache[e.id]
            if not r then r = { s = 0, n = 0 }; cache[e.id] = r end
            r.n = r.n + 1
            if e.kind == "sold" then r.s = r.s + 1 end
          end
        end
      end
    end
    M._outcomeById[realm] = cache
  end
  local c = cache[id]
  if not c then return 0, 0 end
  return c.s, c.n - c.s
end

-- When a buy happened. Older entries of the mailbox know only the day their mail
-- arrived; ts is when it was seen, which can be days later.
local function boughtAt(e)
  local ts = e.ts or 0
  if e.wait then return ts - e.wait * 60 end
  return e.day and math.min(ts, (e.day + 1) * 86400 + M.C.SCAN_DAY_0 - 1) or ts
end

-- What you bought of every item id, one walk through the log per change of it:
--   paid, units  over the whole log
--   unit, at     the last buy. Of equal times the first entry counts: the inbox
--                shows the newest mail first.
--   by           the last buy per variant of gear with a random suffix, under the
--                suffix text or, in older entries, the full item name
-- Every buy with a price counts: auctions (the neutral houses too), merchants,
-- trade window.
local function boughtOf(key, realm)
  realm = realm or M.RealmKey()
  local id = (M.BaseID and M.BaseID(key)) or tonumber(key)
  if not id then return nil end
  syncDay()
  M._boughtCache = M._boughtCache or {}
  local cache = M._boughtCache[realm]
  if not cache then
    cache = {}
    local t = tradeDB()
    if t then
      for _, e in ipairs(t.log) do
        if e.kind == "bought" and e.realm == realm and e.id and (e.gross or 0) > 0 then
          local cnt = (e.count and e.count > 0) and e.count or 1
          local r = cache[e.id]
          if not r then r = { paid = 0, units = 0 }; cache[e.id] = r end
          r.paid = r.paid + e.gross
          r.units = r.units + cnt
          local at = boughtAt(e)
          if not r.at or at > r.at then r.unit, r.at = e.gross / cnt, at end
          local v = e.suffix or (e.name and e.name:find(" of ", 1, true) and e.name)
          if v then
            r.by = r.by or {}
            local o = r.by[v]
            if not o then r.by[v] = { unit = e.gross / cnt, at = at }
            elseif at > o.at then o.unit, o.at = e.gross / cnt, at end
          end
        end
      end
    end
    M._boughtCache[realm] = cache
  end
  local c = cache[id]
  return c and c.units > 0 and c or nil
end

-- Your own average BUY price per unit: volume-weighted (total paid / total
-- units) over the whole log. For the item tooltip.
function M.RealizedBuy(key, realm)
  local c = boughtOf(key, realm)
  if not c then return nil, 0 end
  return c.paid / c.units, c.units
end

-- The unit price of your last buy and when it was. suffix = the variant asked
-- for ("of the Bear"); third value true = that one was never bought, the price
-- is the last one paid for any variant of the item.
function M.LastBuy(key, suffix, realm)
  local c = boughtOf(key, realm)
  if not c then return nil end
  if not suffix then return c.unit, c.at, false end
  local hit
  local tail = " " .. suffix
  for v, o in pairs(c.by or {}) do
    if (v == suffix or v:sub(-#tail) == tail) and (not hit or o.at > hit.at) then hit = o end
  end
  if hit then return hit.unit, hit.at, false end
  return c.unit, c.at, true
end

-- ===== Realized sale price per item (the Fair-price anchor) ==================
-- Median of your realized sale UNIT prices (gross/count) within SELL_WINDOW for an
-- item id, plus sale count, your sales (auctions) per day over the part of the
-- window the log actually covers (MidasAPI soldPerDay), and the median RATIO of each sale vs the 7-day
-- floor on its sale day (what this item really clears at, price-level-free -- the
-- reality brake for the Fair lift). Cached per realm; invalidated with
-- _tradeStats whenever the log changes.
local function medianOf(arr)
  local n = #arr; if n == 0 then return nil end
  table.sort(arr)
  if n % 2 == 1 then return arr[(n + 1) / 2] end
  return (arr[n / 2] + arr[n / 2 + 1]) / 2
end

-- "~3.2/day" for every place that shows the units sold per day
function M.PerDay(v)
  if v <= 0 then return "0/day" end
  return string.format((v < 10) and "~%.1f/day" or "~%.0f/day", v)
end

-- fifth value: the UNITS sold per day over the last SPEED_DAYS (or the part of them
-- the log covers; 0 = none lately) -- what the windows show as "~N/day"
function M.RealizedSell(key, realm)
  realm = realm or M.RealmKey()
  local id = (M.BaseID and M.BaseID(key)) or tonumber(key)
  if not id then return nil, 0, 0 end
  syncDay()
  M._realizedCache = M._realizedCache or {}
  local cache = M._realizedCache[realm]
  if not cache then
    cache = {}
    local t = tradeDB()
    if t then
      local today = M.GetScanDay()
      local cutoff = today - (M.C.SELL_WINDOW or 60)
      local recent = today - (M.C.SPEED_DAYS or 14) + 1
      local tmp, oldest = {}, nil
      for _, e in ipairs(t.log) do
        if e.realm == realm and e.day and (not oldest or e.day < oldest) then oldest = e.day end
        if e.kind == "sold" and e.src ~= "trade" and e.realm == realm and e.id and (e.day or 0) >= cutoff
           and M.TradeHouse(e) ~= "n" then
          local cnt = (e.count and e.count > 0) and e.count or 1
          local unit = (e.gross or 0) / cnt
          if unit > 0 then
            local r = tmp[e.id]
            if not r then r = { units = {}, ratios = {}, lately = 0 }; tmp[e.id] = r end
            if e.day >= recent then r.lately = r.lately + cnt end
            r.units[#r.units + 1] = unit
            local s = M.GetSeries and M.GetSeries(tostring(e.id), realm)
            local f7 = s and M.Floor7 and M.Floor7(s, e.day)
            if f7 and f7 > 0 then r.ratios[#r.ratios + 1] = unit / f7 end
          end
        end
      end
      local observed = math.max(1, today - math.max(cutoff, oldest or cutoff) + 1)
      local seen = math.max(1, today - math.max(recent, oldest or recent) + 1)
      for iid, r in pairs(tmp) do
        cache[iid] = { med = medianOf(r.units), n = #r.units, perDay = #r.units / observed, speed = r.lately / seen,
                       rmed = medianOf(r.ratios) }
      end
    end
    M._realizedCache[realm] = cache
  end
  local c = cache[id]
  if not c then return nil, 0, 0 end
  return c.med, c.n, c.perDay, c.rmed, c.speed
end

-- One-shot cleanup of entries logged by older builds: drop phantom money-mails
-- (a "sold" with no proceeds, a "bought" with no cost) and recompute each sale's
-- gross as proceeds + AH cut so it is always >= net. Returns how many it touched.
function M.RepairTrades()
  local t = tradeDB(); if not t then return 0 end
  local kept, touched = {}, 0
  for _, e in ipairs(t.log) do
    -- strip a trailing "(N)" stack size older builds kept in the name (it split one
    -- item into several groups); recover the count and resolve the id from the name
    if e.name then
      local c = tonumber(e.name:match("%((%d+)%)%s*$"))
      if c then
        e.name = (e.name:gsub("%s*%(%d+%)%s*$", ""))
        if not e.count or e.count == 0 then e.count = c end
        e.id = e.id or M.NameToID(e.name)
        touched = touched + 1
      end
    end
    local drop = false
    if e.kind == "sold" then
      if not e.net or e.net <= 0 then drop = true
      else
        local g = e.net + (e.fee or 0)
        if e.gross ~= g then e.gross = g; touched = touched + 1 end
      end
    elseif e.kind == "bought" then
      if not e.gross or e.gross <= 0 then drop = true end
    elseif e.kind == "outbid" then
      if not e.net or e.net <= 0 then drop = true end
    end
    if drop then touched = touched + 1 else kept[#kept + 1] = e end
  end
  if touched > 0 then
    t.log = kept
    dropCaches()
    if M.DirtyAnalysis then M.DirtyAnalysis(true, false, "trades") end
  end
  return touched
end

-- ===== Traded items =========================================================
-- Per realm: which ids you ever SOLD (anything you only buy at a vendor is own
-- use, not trading stock) and the By-Item key of each id.
local function tradeIndex(realm)
  syncDay()
  M._tradeIdx = M._tradeIdx or {}
  local x = M._tradeIdx[realm]
  if x then return x end
  x = { sold = {}, key = {} }
  local t = tradeDB()
  if t then
    for i = #t.log, 1, -1 do
      local e = t.log[i]
      if e.realm == realm and (e.id or e.name) then
        local id = e.id or (e.name and (t.nameIndex[e.name:lower()] or M.NameToID(e.name)))
        if id then
          if e.kind == "sold" then x.sold[id] = true end
          if x.key[id] == nil then x.key[id] = tradeKey(e) end
        end
      end
    end
  end
  M._tradeIdx[realm] = x
  return x
end

local function asID(id)
  if id == nil then return nil end
  return (M.BaseID and M.BaseID(id)) or tonumber(id)
end

function M.IsTradedID(id, realm)
  local n = asID(id)
  return n ~= nil and tradeIndex(realm or M.RealmKey()).sold[n] == true
end

function M.TradeKeyForID(id, realm)
  local n = asID(id)
  return n and tradeIndex(realm or M.RealmKey()).key[n] or nil
end

-- a vendor purchase of something you never sell: consumption, not a trade
local function ownUse(e, realm)
  return e.kind == "bought" and e.src == "vendor"
     and not (e.id and tradeIndex(realm).sold[e.id])
end

-- ===== Sales to a vendor ====================================================
-- Kept beside the log, summed per realm, day and item:
--   trade.vend[realm][day][id] = { q = units, g = copper }
-- A vendor pays a fixed price: such a sale says nothing about the auction
-- market, so it must not reach Avg Sell, sell-through, the sell odds or Fair.
-- It only explains where bought units and their gold went.
local VEND_KEEP = 400   -- days

-- units and gold per item over the days fromDay..today
function M.VendorSales(realm, fromDay)
  local out = {}
  local v = M.db and M.db.trade and M.db.trade.vend
  local days = type(v) == "table" and v[realm or M.RealmKey()]
  if type(days) ~= "table" then return out end
  for day, items in pairs(days) do
    if not fromDay or day >= fromDay then
      for id, r in pairs(items) do
        local o = out[id]
        if not o then o = { q = 0, g = 0 }; out[id] = o end
        o.q, o.g = o.q + (r.q or 0), o.g + (r.g or 0)
      end
    end
  end
  -- bought back what an earlier day sold: no sale of this window
  for id, o in pairs(out) do if o.q <= 0 or o.g <= 0 then out[id] = nil end end
  return out
end

-- the part of a vendor sale that returned gold paid for bought units; the rest
-- of it was loot, which is no trade
local function vendorBack(sale, boughtUnits)
  if not sale or (boughtUnits or 0) <= 0 then return 0 end
  return math.floor(sale.g * math.min(1, boughtUnits / sale.q) + 0.5)
end

-- ===== Per-item aggregate (cached, rebuilt from the log) ====================
-- Everything over SELL_WINDOW, so every column of an item row covers the same
-- days as its sellability rating. Own-use vendor buys are not trades and an
-- outbid mail only returns your own bid, so neither touches net. Bought units
-- that went to a vendor bring their gold back into net. An auction that came back
-- costs its deposit (deps, part of net); a sale's deposit is refunded.
function M.TradeStats(realm)
  realm = realm or M.RealmKey()
  syncDay()
  M._tradeStats = M._tradeStats or {}
  if M._tradeStats[realm] then return M._tradeStats[realm] end

  local stats = {}
  local t = tradeDB()
  if t then
    local cutoff = M.GetScanDay() - (M.C.SELL_WINDOW or 60)
    for _, e in ipairs(t.log) do
      if e.realm == realm and (e.id or e.name) and (e.day or 0) >= cutoff and not ownUse(e, realm)
         and e.kind ~= "given" and e.kind ~= "received" then
        local key = tradeKey(e)
        -- resolve an id for market data (chart / vs-median); grouping itself is by name
        local id = e.id or (e.name and (t.nameIndex[e.name:lower()] or M.NameToID(e.name)))
        local s = stats[key]
        if not s then
          s = { soldStacks = 0, retStacks = 0, soldUnits = 0, retUnits = 0,
                boughtUnits = 0, gross = 0, fees = 0, deps = 0, net = 0, lastTs = 0,
                soldW = 0, retW = 0, id = id, name = cleanItemName(e.name) }
          stats[key] = s
        end
        if e.kind == "sold" then
          -- a trade-window sale is money and units, but no AUCTION: it stays
          -- out of the sold/returned counts and the sell-through rating
          if e.src ~= "trade" then
            s.soldStacks = s.soldStacks + 1
            s.soldW = s.soldW + 1
          end
          s.soldUnits  = s.soldUnits + (e.count or 0)
          s.gross = s.gross + (e.gross or 0)
          s.fees  = s.fees + (e.fee or 0)
          s.net   = s.net + (e.net or 0)
        elseif e.kind == "returned" then
          s.retStacks = s.retStacks + 1
          s.retUnits  = s.retUnits + (e.count or 0)
          s.retW = s.retW + 1
        elseif e.kind == "bought" then
          s.boughtUnits = s.boughtUnits + (e.count or 0)
          s.net = s.net + (e.net or 0)
        end
        if e.dep then
          s.deps = s.deps + e.dep
          s.net  = s.net - e.dep
        end
        if not s.id and id then s.id = id end
        if not s.name and e.name then s.name = cleanItemName(e.name) end
        if (e.ts or 0) > s.lastTs then s.lastTs = e.ts end
      end
    end
    for id, sale in pairs(M.VendorSales(realm, cutoff)) do
      local key = M.TradeKeyForID(id, realm)
      local s = key and stats[key]
      if s then s.net = s.net + vendorBack(sale, s.boughtUnits) end
    end
  end
  M._tradeStats = M._tradeStats or {}   -- a day rollover inside the loop drops the caches
  M._tradeStats[realm] = stats
  return stats
end

-- ===== Sellability rating (over the rolling window) =========================
-- tone names the colour of the label (a key of the theme's colour table); the
-- window picks the colour, so the rating works without the window files too.
-- rate is nil below SELL_MIN_N auctions; share is sold / n from the first one on
function M.Sellability(itemKey, realm)
  local C = M.C
  local stats = M.TradeStats(realm)
  local s = stats[itemKey]
  local sold = (s and s.soldW) or 0
  local ret  = (s and s.retW) or 0
  local n = sold + ret
  local share = n > 0 and sold / n or nil
  if n < (C.SELL_MIN_N or 3) then
    return { n = n, rate = nil, share = share, label = "Too few", tone = "muted", sold = sold, ret = ret }
  end
  local rate = share
  if rate >= (C.SELL_HOT or 0.85) then
    return { n = n, rate = rate, share = share, label = "Underpriced", tone = "accent", sold = sold, ret = ret }
  elseif rate < (C.SELL_COLD or 0.34) then
    return { n = n, rate = rate, share = share, label = "Overpriced", tone = "red", sold = sold, ret = ret }
  end
  return { n = n, rate = rate, share = share, label = "Well priced", tone = "green", sold = sold, ret = ret }
end

-- ===== Window summary for the header strip ==================================
-- afterDay: only trades AFTER that day (pairs with a net-worth snapshot taken at
-- the end of afterDay). days = calendar days the window spans, today included.
-- Outbid refunds and own-use vendor buys (ownUse = their cost) stay out of net.
-- vendorBack = what a vendor paid for units bought in the window, part of net.
-- deposits = lost with auctions that came back unsold, part of net.
function M.TradeSummary(realm, windowDays, afterDay)
  realm = realm or M.RealmKey()
  local today = M.GetScanDay()
  local cutoff, days = -math.huge, nil
  if afterDay then
    cutoff, days = afterDay + 1, today - afterDay
  elseif windowDays then
    cutoff, days = today - windowDays, windowDays + 1
  end
  local s = { grossSells = 0, fees = 0, buyCost = 0, net = 0, sold = 0, ret = 0, bought = 0,
              ownUse = 0, vendorBack = 0, deposits = 0, days = days }
  local t = tradeDB()
  if t then
    local units = {}
    for _, e in ipairs(t.log) do
      if e.realm == realm and (e.day or 0) >= cutoff then
        if e.kind == "sold" then
          s.grossSells = s.grossSells + (e.gross or 0)
          s.fees = s.fees + (e.fee or 0)
          s.net  = s.net + (e.net or 0)
          if e.src ~= "trade" then s.sold = s.sold + 1 end   -- sold/returned count AUCTIONS
        elseif e.kind == "returned" then
          s.ret = s.ret + 1
        elseif e.kind == "bought" then
          if ownUse(e, realm) then
            s.ownUse = s.ownUse + (e.gross or 0)
          else
            s.buyCost = s.buyCost + (e.gross or 0)
            s.net = s.net + (e.net or 0)
            s.bought = s.bought + 1
            if e.id then units[e.id] = (units[e.id] or 0) + (e.count or 0) end
          end
        end
        if e.dep then
          s.deposits = s.deposits + e.dep
          s.net = s.net - e.dep
        end
      end
    end
    for id, sale in pairs(M.VendorSales(realm, cutoff)) do
      s.vendorBack = s.vendorBack + vendorBack(sale, units[id])
    end
    s.net = s.net + s.vendorBack
  end
  local denom = s.sold + s.ret
  s.sellThrough = denom > 0 and (s.sold / denom) or nil
  return s
end

-- ===== Chat diagnostic (/midas trades) ======================================
function M.PrintTrades()
  local win = M.C.SELL_WINDOW or 60
  local s = M.TradeSummary(M.RealmKey(), win)
  M.Print(string.format("Trades (last %dd): net %s%s   \194\183   sold %d, returned %d, bought %d",
    win, s.net >= 0 and "+" or "-", M.MoneyPlain(math.abs(s.net)), s.sold, s.ret, s.bought))
  if s.sellThrough then
    M.Print(string.format("sell-through %.0f%%   \194\183   gross sells %s, AH fees %s",
      s.sellThrough * 100, M.MoneyPlain(s.grossSells), M.MoneyPlain(s.fees + s.deposits)))
  else
    M.Print("No completed sales/returns recorded yet - collect your AH mail.")
  end
end

-- ===== Notes on own auctions and bids =======================================
-- see "Which auction house, and what the listing cost" above
do
  local function guard(fn)   -- a note must never break the call it follows
    return function(...) pcall(fn, ...) end
  end
  local function hookG(name, fn)
    if type(_G[name]) == "function" then hooksecurefunc(name, guard(fn)) end
  end
  local AH = C_AuctionHouse
  local function hookAH(name, fn)
    if AH and type(AH[name]) == "function" then hooksecurefunc(AH, name, guard(fn)) end
  end
  local function itemOf(loc)
    if not (C_Item and C_Item.GetItemID) then return nil end
    local ok, id = pcall(C_Item.GetItemID, loc)
    return ok and int(id) or nil
  end
  local function deposit(fn, ...)
    if not fn then return nil end
    local ok, v = pcall(fn, ...)
    return ok and int(v) or nil
  end

  hookAH("PostItem", function(item, duration, quantity, bid, buyout)
    notePost(itemOf(item), quantity, int(buyout) or bid, deposit(AH.CalculateItemDeposit, item, duration, quantity), duration)
  end)
  hookAH("PostCommodity", function(item, duration, quantity, unitPrice)
    local id = itemOf(item)
    notePost(id, quantity, unitPrice, id and deposit(AH.CalculateCommodityDeposit, id, duration, quantity), duration)
  end)
  hookAH("PlaceBid", function(auctionID, bid)
    local info = AH.GetAuctionInfoByID and AH.GetAuctionInfoByID(auctionID)
    local ik = type(info) == "table" and clean(info) and info.itemKey
    noteBuy(type(ik) == "table" and ik.itemID or nil, nil, bid)
  end)
  hookAH("ConfirmCommoditiesPurchase", function(itemID, quantity) noteBuy(itemID, quantity, nil) end)

  -- classic auction house: the posted stack is still in the sell slot here
  hookG("PostAuction", function(minBid, buyout, runTime, stackSize, numStacks)
    if not GetAuctionSellItemInfo then return end
    local name, _, count, _, _, _, _, _, _, id = GetAuctionSellItemInfo()
    id = int(id) or (clean(name) and M.NameToID(name)) or nil
    stackSize = int(stackSize) or int(count) or 1
    if stackSize <= 0 then return end
    local price = (int(buyout) and buyout > 0) and buyout or int(minBid)
    local dep = deposit(_G.GetAuctionDeposit, runTime, minBid, buyout, stackSize, 1)
             or deposit(_G.CalculateAuctionDeposit, runTime, stackSize, 1)
    local stacks = math.min(math.max(int(numStacks) or 1, 1), 100)
    for _ = 1, stacks do   -- the client posts them one after the other
      notePost(id, stackSize, price and price / stackSize, dep, runTime, NOTE_WAIT + 3 * stacks)
    end
  end)
  hookG("PlaceAuctionBid", function(listType, index, bid)
    local id, count
    if M.AuctionRowPrice then
      local _, _, rid, rc = M.AuctionRowPrice(listType, index)
      id, count = rid, rc
    end
    noteBuy(id, count, bid)
  end)
end

-- ===== Vendor purchases =====================================================
-- Flips like the Chronoboon Displacer are BOUGHT at a vendor (1g) and sold at the
-- AH. Only auction-won mails used to be logged, so those buys were missing and the
-- Avg-Buy / net-P&L statistics looked too rosy. Hook the merchant buy call and log
-- a "bought" event with src="vendor" -- same shape as an AH buy, so Avg Buy,
-- realized net and the History view all account for the real cost basis.
-- The hook fires before the server answers and a buy can still fail (bags
-- full, not enough gold), so it is only booked once its gold has left.
local BUY_WAIT = 10        -- s an unconfirmed buy waits for its money change
local pendingBuys, lastMoney = {}, nil
local pendingSells = {}

local vendorNews
local function bookVendorSale(id, count, gold)
  local t = tradeDB(); if not t then return end
  if type(t.vend) ~= "table" then t.vend = {} end
  local realm, day = M.RealmKey(), M.GetScanDay()
  local days = t.vend[realm]
  if not days then days = {}; t.vend[realm] = days end
  local items = days[day]
  if not items then
    items = {}; days[day] = items
    for d in pairs(days) do if d < day - VEND_KEEP then days[d] = nil end end
  end
  local r = items[id]
  if not r then r = { q = 0, g = 0 }; items[id] = r end
  r.q, r.g = r.q + count, r.g + gold
  if r.q == 0 and r.g == 0 then items[id] = nil end
  M._tradeStats = nil
  M.Fire("VENDOR_SALE", id, count, gold)
  -- emptying the bags books dozens of stacks: tell the windows once
  if not vendorNews then
    vendorNews = true
    C_Timer.After(0.5, function() vendorNews = nil; M.Fire("DATA_CHANGED", "trades") end)
  end
end

local function bookVendorBuy(p, cost)
  if p.back then bookVendorSale(p.id, -p.count, -cost) return end
  local t = tradeDB(); if not t then return end
  if p.id and p.name then t.nameIndex[p.name:lower()] = p.id end
  local ws0, ids = windowStart(t, M.RealmKey()), {}
  logTrade(t, {
    ts = time(), day = M.GetScanDay(), kind = "bought", src = "vendor",
    id = p.id, name = p.name, count = p.count,
    gross = cost, fee = 0, net = -cost,
    char = charKey(), realm = M.RealmKey(),
  })
  capLog(t, ids)
  -- vendor buys change cost stats, not the sell-odds curve; Fair only hears of
  -- them when they move the start of the sales window or push sales out
  logChanged(t, ws0, ids, "trade")
  M.Fire("DATA_CHANGED", "trades")
end

local function costMatches(cost, spent)
  return math.abs(cost - spent) <= math.max(1, cost * 0.01)
end

-- Gold came in: which of the waiting stacks did the vendor pay for? One, or
-- several in a row when their answers land in one money update. A worn item
-- brings less than its full price.
local function onVendorGold(gain)
  for i, p in ipairs(pendingSells) do
    if p.gold == gain then
      table.remove(pendingSells, i)
      bookVendorSale(p.id, p.count, gain)
      return
    end
  end
  for i = 1, #pendingSells - 1 do
    local sum = 0
    for k = i, #pendingSells do
      sum = sum + pendingSells[k].gold
      if sum == gain then
        for _ = i, k do
          local p = table.remove(pendingSells, i)
          bookVendorSale(p.id, p.count, p.gold)
        end
        return
      end
      if sum > gain then break end
    end
  end
  for i, p in ipairs(pendingSells) do
    if p.worn and gain < p.gold then
      table.remove(pendingSells, i)
      bookVendorSale(p.id, p.count, gain)
      return
    end
  end
end

local function onMoney()
  local money = GetMoney()
  local spent = (lastMoney or money) - money
  lastMoney = money
  local now = GetTime()
  while pendingBuys[1] and now - pendingBuys[1].at > BUY_WAIT do table.remove(pendingBuys, 1) end
  while pendingSells[1] and now - pendingSells[1].at > BUY_WAIT do table.remove(pendingSells, 1) end
  if spent < 0 and pendingSells[1] then onVendorGold(-spent) return end
  if spent <= 0 or not pendingBuys[1] then return end
  for i, p in ipairs(pendingBuys) do
    if costMatches(p.cost, spent) then
      table.remove(pendingBuys, i)
      bookVendorBuy(p, spent)
      return
    end
  end
  -- several answers can land in one money update
  local sum, k = 0, 0
  for i, p in ipairs(pendingBuys) do
    sum = sum + p.cost
    if costMatches(sum, spent) then k = i; break end
    if sum > spent then break end
  end
  for _ = 1, k do
    local p = table.remove(pendingBuys, 1)
    bookVendorBuy(p, p.cost)
  end
end

local function noteVendorBuy(index, amount)
  if not tradeDB() or not index then return end
  local name, _, price, batch = M.GetMerchantItemInfo(index)
  if not name or not price or price <= 0 then return end   -- extended-cost items etc.
  batch = (batch and batch > 0) and batch or 1
  amount = (amount and amount > 0) and amount or batch     -- right-click buys one batch
  local cost = math.floor(price * (amount / batch) + 0.5)
  if cost <= 0 then return end
  local link = GetMerchantItemLink and GetMerchantItemLink(index)
  local id = link and tonumber(link:match("item:(%d+)"))
  if not pendingBuys[1] and not pendingSells[1] then lastMoney = GetMoney() end
  pendingBuys[#pendingBuys + 1] = { at = GetTime(), cost = cost, id = id, name = name, count = amount }
end

-- ===== Vendor sales =========================================================
-- A stack used at an open merchant window, or dropped onto it, is on sale; like
-- a buy it is only booked once its gold has arrived.
local CT = C_Container
local atMerchant, carried = false, nil

local function readable(v) return not (issecretvalue and issecretvalue(v)) end

local function bagItem(bag, slot)
  if not (bag and slot) then return nil end
  if CT and CT.GetContainerItemInfo then
    local i = CT.GetContainerItemInfo(bag, slot)
    if type(i) == "table" and readable(i.itemID) and readable(i.stackCount) then return i.itemID, i.stackCount or 1 end
  elseif _G.GetContainerItemInfo then
    local _, count, _, _, _, _, link, _, _, id = _G.GetContainerItemInfo(bag, slot)
    return id or (type(link) == "string" and tonumber(link:match("item:(%d+)"))) or nil, count or 1
  end
end

local function sellOffer(bag, slot, count)
  local id, n = bagItem(bag, slot)
  local price = id and select(11, M.GetItemInfo(id))
  if type(price) ~= "number" or price <= 0 then return nil end   -- no vendor takes it
  n = count or n
  local fn = (CT and CT.GetContainerItemDurability) or _G.GetContainerItemDurability
  local cur, max
  if fn then cur, max = fn(bag, slot) end
  return { id = id, count = n, gold = price * n, slot = bag .. ":" .. slot,
           worn = (cur and max and cur < max) or nil }
end

local function noteVendorSale(p)
  if not (p and tradeDB()) then return end
  if not pendingBuys[1] and not pendingSells[1] then lastMoney = GetMoney() end
  p.at = GetTime()
  -- a second click on a stack the server has not answered yet is one sale
  for i, o in ipairs(pendingSells) do
    if o.slot == p.slot and o.id == p.id then table.remove(pendingSells, i); break end
  end
  pendingSells[#pendingSells + 1] = p
end

local function onBagUse(bag, slot)
  if atMerchant and not (InRepairMode and InRepairMode()) then noteVendorSale(sellOffer(bag, slot)) end
end
local function onBagPickup(bag, slot)
  carried = atMerchant and sellOffer(bag, slot) or nil
end
local function onBagSplit(bag, slot, count)
  carried = atMerchant and count and sellOffer(bag, slot, count) or nil
end
-- a click on the merchant window with a stack on the cursor sells the stack
local function onMerchantDrop()
  local p = carried
  carried = nil
  if atMerchant and p then noteVendorSale(p) end
end
local function onBuyback(index)
  if not (index and tradeDB() and GetBuybackItemInfo) then return end
  local name, _, price, count = GetBuybackItemInfo(index)
  local link = GetBuybackItemLink and GetBuybackItemLink(index)
  local id = (type(link) == "string" and tonumber(link:match("item:(%d+)")))
    or (name and M.NameToID and M.NameToID(name))
  if not (id and price and price > 0) then return end
  if not pendingBuys[1] and not pendingSells[1] then lastMoney = GetMoney() end
  pendingBuys[#pendingBuys + 1] = { at = GetTime(), cost = price, id = id, name = name,
                                    count = (count and count > 0) and count or 1, back = true }
end

do
  local function hook(name, fn, own)
    if own and type(own[name]) == "function" then hooksecurefunc(own, name, fn) end
    if type(_G[name]) == "function" then hooksecurefunc(name, fn) end
  end
  hook("UseContainerItem", onBagUse, CT)
  hook("PickupContainerItem", onBagPickup, CT)
  hook("SplitContainerItem", onBagSplit, CT)
  hook("PickupMerchantItem", onMerchantDrop)
  hook("BuybackItem", onBuyback)
  local ev = CreateFrame("Frame")
  M.SafeRegister(ev, "MERCHANT_SHOW")
  M.SafeRegister(ev, "MERCHANT_CLOSED")
  ev:SetScript("OnEvent", function(_, event)
    atMerchant, carried = event == "MERCHANT_SHOW", nil
  end)
end

if type(BuyMerchantItem) == "function" then
  hooksecurefunc("BuyMerchantItem", noteVendorBuy)
  local moneyEv = CreateFrame("Frame")
  M.SafeRegister(moneyEv, "PLAYER_MONEY")
  moneyEv:SetScript("OnEvent", onMoney)
end

-- ===== Player-to-player trades ==============================================
-- The trade window moves items and gold both ways. It is booked when the
-- server says "Trade complete", from the last state both sides accepted:
--   items one way, gold the other -> "sold"/"bought" with src = "trade" (the
--     gold is split over several item types by their Fair value)
--   items both ways, or no gold   -> "given"/"received" without a price (a swap
--     or a gift must not move Avg Buy or the P/L)
--   gold only                     -> nothing to book (a gift or a loan)
-- Trades with your own characters are transfers, not trades: never logged.
local TRADE_SLOTS = 6   -- slot 7 is "will not be traded" (enchanting)
local tradeSnap, tradeSnapAt

local function isOwnChar(name)
  local chars = M.db and M.db.chars
  if not (name and name ~= "" and chars) then return false end
  local short, realm = name:match("^(.-)%-(.+)$")
  if chars[(short or name) .. "-" .. (realm or M.RealmName())] ~= nil then return true end
  -- WoW Forever hides the realm (20.11.2026): Midas names it per character, so
  -- another character of the account can be stored under another realm name.
  -- Full names are unique per region there - the name alone settles it.
  if not realm and M.SurnameClient and M.SurnameClient() and not (M.ClientRealm and M.ClientRealm()) then
    local pre = name .. "-"
    for ck in pairs(chars) do
      if type(ck) == "string" and ck:sub(1, #pre) == pre then return true end
    end
  end
  return false
end
M.IsOwnChar = isOwnChar

local function readTradeSide(infoFn, linkFn)
  local byKey, list = {}, {}
  for slot = 1, TRADE_SLOTS do
    local name, _, qty = infoFn(slot)
    if name and name ~= "" then
      local link = linkFn and linkFn(slot)
      local id = link and tonumber(link:match("item:(%d+)"))
      local k = id or name
      local it = byKey[k]
      if not it then
        it = { id = id, name = name, count = 0 }
        byKey[k] = it; list[#list + 1] = it
      end
      it.count = it.count + ((qty and qty > 0) and qty or 1)
    end
  end
  return list
end

local function snapTrade()
  tradeSnap = {
    partner = UnitName and UnitName("NPC") or nil,
    mine = readTradeSide(GetTradePlayerItemInfo, GetTradePlayerItemLink),
    theirs = readTradeSide(GetTradeTargetItemInfo, GetTradeTargetItemLink),
    myGold = (GetPlayerTradeMoney and GetPlayerTradeMoney()) or 0,
    theirGold = (GetTargetTradeMoney and GetTargetTradeMoney()) or 0,
  }
  tradeSnapAt = GetTime()
end

local function unitValue(id)
  if not id then return 0 end
  local key = tostring(id)
  local s = M.GetSeries and M.GetSeries(key)
  local m = s and M.Metrics(s, key)
  if m and m.fair and m.fair > 0 then return m.fair end
  return (M.ItemValue and M.ItemValue(id)) or 0
end

-- gold over several item types, by Fair value (by units when none is priced)
local function splitTradeGold(list, gold)
  local vals, sum, units = {}, 0, 0
  for i, it in ipairs(list) do
    vals[i] = unitValue(it.id) * it.count
    sum = sum + vals[i]; units = units + it.count
  end
  local out, left = {}, gold
  for i, it in ipairs(list) do
    local share = left
    if i < #list then
      local w = (sum > 0) and (vals[i] / sum) or (it.count / units)
      share = math.min(left, math.floor(gold * w + 0.5))
    end
    out[i] = share
    left = left - share
  end
  return out
end

local function bookTrade(snap)
  local t = tradeDB(); if not t then return end
  -- the ledger books every completed trade, own characters included (transfers)
  if M.LedgerTrade then M.LedgerTrade(snap) end
  if isOwnChar(snap.partner) then return end
  local mine, theirs = snap.mine or {}, snap.theirs or {}
  if #mine == 0 and #theirs == 0 then return end
  local goldIn = (snap.theirGold or 0) - (snap.myGold or 0)
  local now, day, char, realm = time(), M.GetScanDay(), charKey(), M.RealmKey()
  local ws0, ids = windowStart(t, realm), {}
  local function add(kind, it, gross)
    if it.id and it.name then t.nameIndex[it.name:lower()] = it.id end
    logTrade(t, {
      ts = now, day = day, kind = kind, src = "trade", partner = snap.partner,
      id = it.id, name = it.name, count = it.count,
      gross = gross, fee = 0,
      net = (kind == "sold" and gross) or (kind == "bought" and -gross) or 0,
      char = char, realm = realm,
    })
  end
  if #theirs == 0 and goldIn > 0 then
    local g = splitTradeGold(mine, goldIn)
    for i, it in ipairs(mine) do add("sold", it, g[i]) end
  elseif #mine == 0 and goldIn < 0 then
    local g = splitTradeGold(theirs, -goldIn)
    for i, it in ipairs(theirs) do add("bought", it, g[i]) end
  else
    for _, it in ipairs(mine) do add("given", it, 0) end
    for _, it in ipairs(theirs) do add("received", it, 0) end
  end
  -- trade-window sales stay out of Fair (src = "trade"): only a moved window
  -- start or sales pushed out of the log reach it
  capLog(t, ids)
  logChanged(t, ws0, ids, "trade")
  M.Fire("DATA_CHANGED", "trades")
end
M.BookTrade = bookTrade

if type(GetTradePlayerItemInfo) == "function" and type(GetTradeTargetItemInfo) == "function" then
  local tradeEv = CreateFrame("Frame")
  for _, ev in ipairs({ "TRADE_SHOW", "TRADE_ACCEPT_UPDATE", "TRADE_PLAYER_ITEM_CHANGED",
                        "TRADE_TARGET_ITEM_CHANGED", "TRADE_MONEY_CHANGED", "PLAYER_TRADE_MONEY",
                        "UI_INFO_MESSAGE" }) do
    M.SafeRegister(tradeEv, ev)
  end
  tradeEv:SetScript("OnEvent", function(_, event, a1, a2)
    if event == "TRADE_SHOW" then
      tradeSnap = nil
    elseif event == "UI_INFO_MESSAGE" then
      -- (messageType, message) on current clients, (message) on older ones;
      -- the window may already be closed here, so the snapshot carries it
      local msg = (type(a1) == "string") and a1 or a2
      if msg and msg == ERR_TRADE_COMPLETE and tradeSnap and GetTime() - (tradeSnapAt or 0) < 60 then
        local snap = tradeSnap
        tradeSnap = nil
        bookTrade(snap)
      end
    elseif tradeDB() then
      snapTrade()
    end
  end)
end
