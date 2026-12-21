-- Midas – Inventory: scan holdings (bags/bank/mail) & sell tips
-- Bags are read live; bank and mail only while their frame is open
-- (WoW API limitation) -> we cache them per character in MidasDB.chars.
local ADDON, M = ...

-- ===== Container API (C_Container with fallback to old globals) =============
local CT = C_Container

local function NumSlots(bag)
  if CT and CT.GetContainerNumSlots then return CT.GetContainerNumSlots(bag) or 0 end
  return (_G.GetContainerNumSlots and _G.GetContainerNumSlots(bag)) or 0
end

local function SlotItem(bag, slot)            -- -> itemID, stackCount, isBound
  if CT and CT.GetContainerItemInfo then
    local info = CT.GetContainerItemInfo(bag, slot)
    if info then return info.itemID, info.stackCount or 1, info.isBound end
    return nil
  end
  if _G.GetContainerItemInfo then
    local _, count, _, _, _, _, link, _, _, itemID = _G.GetContainerItemInfo(bag, slot)
    if not itemID and link then itemID = tonumber(link:match("item:(%d+)")) end
    return itemID, count or 1
  end
  return nil
end

-- ===== Container lists =======================================================
local BAGS = M.BagContainers()   -- Compat.lua: backpack + bags, plus the reagent bag (WoW Forever)

local BANK = M.BankContainers()   -- Compat.lua: classic bank bags or modern bank tabs

-- Detect soulbound items so equipped/looted BoP & BoE gear stays OUT of net
-- worth: a BoE only carries market value while it is still unbound. Once it has
-- been equipped (and is now soulbound) it can no longer be sold on the AH.
-- Uses the container isBound flag when the client provides it, else the tooltip.
local scanTip
local function slotSoulbound(bag, slot, isBound)
  if isBound ~= nil then return isBound end
  if not ITEM_SOULBOUND then return false end
  if not scanTip then
    scanTip = CreateFrame("GameTooltip", "MidasScanTip", nil, "GameTooltipTemplate")
  end
  scanTip:SetOwner(UIParent, "ANCHOR_NONE")
  scanTip:ClearLines()
  if not pcall(scanTip.SetBagItem, scanTip, bag, slot) then return false end
  for i = 2, math.min(scanTip:NumLines() or 0, 6) do
    local fs = _G["MidasScanTipTextLeft" .. i]
    if fs and fs:GetText() == ITEM_SOULBOUND then return true end
  end
  return false
end

local function scanBags(list, into)
  for _, bag in ipairs(list) do
    for slot = 1, NumSlots(bag) do
      local id, qty, isBound = SlotItem(bag, slot)
      if id and not slotSoulbound(bag, slot, isBound) then
        into[id] = (into[id] or 0) + (qty or 1)
      end
    end
  end
  return into
end

local function scanMail(into)
  local n = (GetInboxNumItems and GetInboxNumItems()) or 0
  local maxAtt = ATTACHMENTS_MAX_RECEIVE or 16
  local gold = 0
  for i = 1, n do
    -- attached money (auction proceeds, COD payouts): it is real wealth
    -- sitting in the inbox and must count before it is looted
    local money = select(5, GetInboxHeaderInfo(i))
    gold = gold + (money or 0)
    for j = 1, maxAtt do
      local link = GetInboxItemLink and GetInboxItemLink(i, j)
      if link then
        local id = tonumber(link:match("item:(%d+)"))
        if id then
          local _, _, _, count = GetInboxItem(i, j)
          into[id] = (into[id] or 0) + (count or 1)
        end
      end
    end
  end
  return into, gold
end

-- ===== Per-character cache (bank/mail) ======================================
local function CharKey()
  return (M.CharKey and M.CharKey())
    or (UnitName("player") or "?") .. "-" .. (GetRealmName() or "?")
end

local function CharCache()
  if not M.db then return nil end
  M.db.chars = M.db.chars or {}
  local k = CharKey()
  M.db.chars[k] = M.db.chars[k] or {}
  local c = M.db.chars[k]
  -- auto-revive ONLY on a LIVING login: an HC corpse can still log in as a
  -- ghost, and that must not pull it off the graveyard. A character playing
  -- alive, though, is demonstrably not dead (accidental move, or the name was
  -- reused for a new character) -- bring it back.
  -- Hardcore wording only (M.HCMode): without it the character was set aside
  -- on purpose and stays out of the total until it is counted again by hand.
  if c.dead and M.HCMode and M.HCMode() and UnitIsDeadOrGhost and not UnitIsDeadOrGhost("player") then
    c.dead, c.deadTs, c.deadWorth = nil, nil, nil
    if M.Print then M.Print((c.name or k) .. " returned from the graveyard - counting toward the total again.") end
  end
  -- which auction house this character trades on: its items are only worth what
  -- THIS realm+faction pays, so net worth counts it only in that scope
  local rk = M.RealmKey()
  -- a scope from an Auctionator-named key (up to 1.2.25): move that history
  -- home BEFORE the stamp below erases the last pointer to it
  if c.scope and c.scope ~= rk and M.AdoptBorrowedKeys then M.AdoptBorrowedKeys() end
  c.scope = rk
  local fac = UnitFactionGroup and UnitFactionGroup("player")
  if fac and fac ~= "Neutral" then c.faction = fac end
  return c
end

function M.CacheBank()
  local c = CharCache(); if not c then return end
  c.bank = scanBags(BANK, {})
  c.bankTs = time()
  M.Fire("DATA_CHANGED", "inventory")   -- net worth reads this
end

-- The last move before the bank closes (take an item, walk away) is still on
-- its debounce when the frame is gone: read once more while the close event
-- runs. A read that comes back empty proves nothing here - the client may
-- have let go of the bank already - and never replaces a filled cache.
local function cacheBankOnClose()
  local c = CharCache(); if not c then return end
  local scan = scanBags(BANK, {})
  if next(scan) == nil and c.bank and next(c.bank) ~= nil then return end
  c.bank = scan
  c.bankTs = time()
  M.Fire("DATA_CHANGED", "inventory")
end

-- Classic holds sale proceeds for an hour before the mail goes out (plus a
-- little clock slack): a listing that left the owner list longer ago than this
-- has its mail in the inbox by now.
local SALE_MAIL_DELAY = 3600 + 120

-- The longest an auction can run (48 h on every client Midas supports).
local AUCTION_MAX_RUN = 48 * 3600

-- Expired and cancelled listings come back as inbox items, and their mail is
-- not always read in time (19.11.2026 on WoW Forever: two expired Elixirs of
-- the Mongoose were taken from the mailbox before Midas had read the mail, so
-- the bridge kept valuing them next to the bags). Returns therefore settle by
-- their items, not by their mail:
-- * while a pending entry's items sit in the inbox they count as mail there
--   (p.inMail), so the bridge stops valuing those units;
-- * items of a pending entry that land in the bags during a mailbox visit
--   settle it for good.
-- Items of purchases (buyer invoice), COD parcels and mails from your own
-- characters are no returns: what the visit saw of them is remembered, so
-- taking them out settles nothing.
local mailOpen, mailUntil, notReturn = false, 0, {}
local bankOpen = false

function M.MailSession(open)
  if open then
    mailOpen, notReturn = true, {}
  else
    -- bags still fill from the last take for a moment after the frame closes
    mailOpen, mailUntil = false, (GetTime and GetTime() or 0) + 3
  end
end

local function atMailbox()
  return (mailOpen or (GetTime and GetTime() or 0) < mailUntil) and not bankOpen
end

-- a window is open (or just closed) at which the bags can lose their last item
local function emptiedHere()
  if mailOpen or bankOpen or M.AHOpen then return true end
  if (GetTime and GetTime() or 0) < mailUntil then return true end
  local mf = _G.MerchantFrame
  return (mf and mf.IsShown and mf:IsShown()) and true or false
end

local function inboxItems()
  local back, other = {}, {}
  local n = (GetInboxNumItems and GetInboxNumItems()) or 0
  local maxAtt = ATTACHMENTS_MAX_RECEIVE or 16
  for i = 1, n do
    local _, _, sender, _, _, cod = GetInboxHeaderInfo(i)
    local inv = GetInboxInvoiceInfo and GetInboxInvoiceInfo(i)
    local own = M.IsOwnChar and M.IsOwnChar(sender)
    local into = (inv == "buyer" or (cod or 0) > 0 or own) and other or back
    for j = 1, maxAtt do
      local link = GetInboxItemLink and GetInboxItemLink(i, j)
      local id = link and tonumber(link:match("item:(%d+)"))
      if id then
        local _, _, _, count = GetInboxItem(i, j)
        into[id] = (into[id] or 0) + (count or 1)
      end
    end
  end
  return back, other
end

local function markReturns(c)
  local back, other = inboxItems()
  for id, q in pairs(other) do
    if q > (notReturn[id] or 0) then notReturn[id] = q end
  end
  if not c.pending then return end
  for id, p in pairs(c.pending) do
    local seen = math.min(back[id] or 0, p.qty or 0)
    p.inMail = (seen > 0) and seen or nil
  end
end

local function settleFromBags(c, old, new)
  if not (c.pending and old and atMailbox()) then return end
  local settled = false
  for id, p in pairs(c.pending) do
    local gain = (new[id] or 0) - (old[id] or 0)
    local credit = math.min(math.max(gain, 0), notReturn[id] or 0)
    if credit > 0 then notReturn[id] = notReturn[id] - credit end
    local take = math.min(gain - credit, p.qty or 0)
    if take > 0 then
      p.gold = math.max(0, (p.gold or 0) - math.floor((p.gold or 0) * take / p.qty + 0.5))
      p.qty = p.qty - take
      if p.inMail and p.inMail > p.qty then p.inMail = (p.qty > 0) and p.qty or nil end
      if p.qty <= 0 then c.pending[id] = nil end
      settled = true
    end
  end
  if next(c.pending) == nil then c.pending, c.pendingTs = nil, nil end
  if settled then M.Fire("DATA_CHANGED", "inventory") end   -- net worth reads this
end

function M.CacheMail()
  local c = CharCache(); if not c then return end
  c.mail, c.mailGold = scanMail({})
  c.mailTs = time()
  markReturns(c)
  -- the inbox is the ground truth for pending entries older than the sale-mail
  -- delay; younger ones may still be in transit and stay until their mail
  -- resolves them (M.AuctionSettled)
  local now = time()
  if c.pending then
    for id, p in pairs(c.pending) do
      if now - (p.ts or c.pendingTs or 0) >= SALE_MAIL_DELAY then c.pending[id] = nil end
    end
    if next(c.pending) == nil then c.pending, c.pendingTs = nil, nil end
  end
  -- sold rows: what left the owner list has its mail in this inbox (or was
  -- taken from it), and so has a row first seen longer ago than the delay
  c.soldMail = nil
  if c.sold then
    for id, s in pairs(c.sold) do
      if now - (s.ts or 0) >= SALE_MAIL_DELAY then c.sold[id] = nil end
    end
    if next(c.sold) == nil then c.sold = nil end
  end
  -- the same holds for an owner list read longer ago than the longest listing
  -- runs: every auction on it has ended, and its gold or its item is in this
  -- inbox (or was taken from it). Kept, it counts a returned item a second
  -- time - next to the bags it went to, or to the alt it was mailed to.
  if c.auctions and now - (c.auctionsTs or 0) >= AUCTION_MAX_RUN + SALE_MAIL_DELAY then
    c.auctions = {}
  end
  M.Fire("DATA_CHANGED", "inventory")   -- net worth reads this
end

-- Bags + money for the CURRENT character (needed for cross-character net worth)
function M.CacheBags()
  local c = CharCache(); if not c then return end
  local scan = scanBags(BAGS, {})
  -- A scan during a loading screen / logout can come back empty. Never let that
  -- wipe a previously captured snapshot of this character's bags (that bug made
  -- every offline character read as 0c after their last clean logout).
  -- Bags do empty out for real, though - the last item mailed to an alt, put
  -- up for auction, banked or sold: an empty read at one of those windows,
  -- with the backpack readable, is the truth. Kept back, the item counted
  -- twice (here and where it went).
  if next(scan) == nil and c.bags and next(c.bags) ~= nil
     and not (emptiedHere() and NumSlots(0) > 0) then return end
  settleFromBags(c, c.bags, scan)
  c.bags = scan
  c.bagsTs = time()
end

-- changed = true: called for a PLAYER_MONEY event, i.e. the balance really moved
function M.CacheMoney(changed)
  local c = CharCache(); if not c then return end
  -- keep the stored two-part name when the client reports only its first word
  local nm = (M.PlayerFullName and M.PlayerFullName()) or UnitName("player")
  if nm and not (c.name and c.name ~= nm and c.name:sub(1, #nm + 1) == nm .. " ") then c.name = nm end
  local m = GetMoney() or 0
  -- GetMoney() can read 0 during logout/loading; keep the known balance instead
  -- of clobbering it with a transient zero. A zero right after the balance
  -- moved is real (everything spent or mailed away) and is stored.
  if m == 0 and (c.money or 0) > 0 and changed ~= true then return end
  c.money = m
end

-- Active auctions for the CURRENT character. Readable only at the AH once the
-- owner list has loaded (we cache opportunistically, like bank/mail). Aggregated
-- per item: total quantity + total asking price (buyout, else min bid).
-- Modern client (C_AuctionHouse): same output shape from the owned-auction list.
-- buyoutAmount / bidAmount are the TOTAL price of a normal row (in-game check 18.09.:
-- 14 Linen Cloth listed for 3s50c read buyoutAmount = 350), like classic buyouts.
-- Merged commodity rows are the exception (user report 23.09.: 69 Chunk of Boar Meat
-- at 39c each read buyoutAmount = 39): there the amount is the UNIT price.
-- A row larger than one stack can only be such a commodity row -> unit price.
-- Otherwise pick the reading whose unit price is closer to the item's value.
local function rowTotal(id, amount, count)
  if count <= 1 then return amount end
  local maxStack = select(8, M.GetItemInfo(id))
  if maxStack and maxStack > 0 and count > maxStack then return amount * count end
  local ref = M.ItemValue and M.ItemValue(id) or 0
  if ref > 0 then
    local asTotal = math.abs(math.log((amount / count) / ref))
    local asUnit  = math.abs(math.log(amount / ref))
    if asUnit < asTotal then return amount * count end
  end
  return amount
end

-- Pending bridge: whatever just LEFT the owner list is now travelling by mail
-- (sold = gold, expired/cancelled = the item) but is invisible until the
-- mailbox is opened - without this, net worth dips by exactly that value the
-- moment the AH refreshes the owner list. Remember the lost quantity with its
-- proportional ask; CharAssets keeps valuing it like the auction it was, until
-- its mail resolves it (M.AuctionSettled) or the inbox is the ground truth
-- (M.CacheMail).
-- A listing that comes back on the owner list was never gone: an empty or
-- partial read (Auctions tab still loading, a post in progress) had booked it
-- as pending. Units regained within this window leave the bridge again -
-- otherwise they count twice, as auction and as pending, until the next
-- mailbox visit of that character.
local PENDING_REGAIN = 600

-- take q units (with their share of the gold) out of t[id]; returns the units taken
local function shrink(t, id, q)
  local e = t and t[id]
  if not e or (e.qty or 0) <= 0 or (q or 0) <= 0 then return 0 end
  local take = math.min(q, e.qty)
  e.gold = math.max(0, (e.gold or 0) - math.floor((e.gold or 0) * take / e.qty + 0.5))
  e.qty = e.qty - take
  if e.inMail and e.inMail > e.qty then e.inMail = (e.qty > 0) and e.qty or nil end
  if e.qty <= 0 then t[id] = nil end
  return take
end

-- Sold rows: a sold auction stays on the owner list ("Sold - incoming amount")
-- until its mail goes out. That gold is certain, so it is read as what it is
-- instead of going through the pending bridge:
-- * c.sold[id]     = { qty, gold, ts }  rows on the list right now (gold = the
--                    amount the list shows, before the cut);
-- * c.soldMail[id] = rows that left the list again: their mail is delivered and
--                    counts here until the mailbox visit (M.CacheMail).
-- A row that comes back within the regain window was never gone (partial read).
-- Returns per item the units that are newly sold, for notePending.
local function noteSold(c, sold)
  local old, now, gain = c.sold or {}, time(), {}
  for id, s in pairs(sold) do
    local o = old[id]
    local g = s.qty - ((o and o.qty) or 0)
    if g > 0 then
      local m = c.soldMail and c.soldMail[id]
      if m and now - (m.ts or 0) <= PENDING_REGAIN then g = g - shrink(c.soldMail, id, g) end
    end
    if g > 0 then gain[id] = g end
    s.ts = (g > 0 or not (o and o.ts)) and now or o.ts
  end
  for id, o in pairs(old) do
    local lost = (o.qty or 0) - ((sold[id] and sold[id].qty) or 0)
    if lost > 0 and (o.qty or 0) > 0 then
      c.soldMail = c.soldMail or {}
      local m = c.soldMail[id]
      if not m then m = { qty = 0, gold = 0 }; c.soldMail[id] = m end
      m.qty = m.qty + lost
      m.gold = m.gold + math.floor((o.gold or 0) * lost / o.qty + 0.5)
      m.ts = now
    end
  end
  c.sold = (next(sold) ~= nil) and sold or nil
  if c.soldMail and next(c.soldMail) == nil then c.soldMail = nil end
  return gain
end

local function notePending(c, au, soldGain)
  local old = c.auctions or {}
  local now = time()
  -- units that moved from active to sold are on the list as sold rows, not in
  -- the bridge; sold rows that explain no such move settle what the bridge
  -- still holds of that item (a listing booked as pending before it showed
  -- as sold)
  local toSold = {}
  for id, g in pairs(soldGain or {}) do
    local a = old[id]
    local lost = a and math.max(0, (a.qty or 0) - ((au[id] and au[id].qty) or 0)) or 0
    toSold[id] = math.min(lost, g)
    if g > toSold[id] and c.pending then shrink(c.pending, id, g - toSold[id]) end
  end
  for id, a in pairs(old) do
    local nq = (au[id] and au[id].qty) or 0
    local lost = (a.qty or 0) - nq - (toSold[id] or 0)
    if lost > 0 and (a.qty or 0) > 0 and (a.gold or 0) > 0 then
      c.pending = c.pending or {}
      local p = c.pending[id]
      if not p then p = { qty = 0, gold = 0 }; c.pending[id] = p end
      p.qty = p.qty + lost
      p.gold = p.gold + math.floor(a.gold * lost / a.qty + 0.5)
      p.ts = now
      c.pendingTs = p.ts
    end
  end
  if not c.pending then return end
  for id, p in pairs(c.pending) do
    local gain = ((au[id] and au[id].qty) or 0) - ((old[id] and old[id].qty) or 0)
    if gain > 0 and (p.qty or 0) > 0 and now - (p.ts or c.pendingTs or 0) <= PENDING_REGAIN then
      local take = math.min(gain, p.qty)
      p.gold = math.max(0, (p.gold or 0) - math.floor((p.gold or 0) * take / p.qty + 0.5))
      p.qty = p.qty - take
      if p.inMail and p.inMail > p.qty then p.inMail = (p.qty > 0) and p.qty or nil end
      if p.qty <= 0 then c.pending[id] = nil end
    end
  end
  if next(c.pending) == nil then c.pending, c.pendingTs = nil, nil end
end

-- An auction mail just told us a listing ended (sold / returned / cancelled):
-- take it out of the pending bridge and the still-cached owner list, so the
-- mail content and the old auction value are never counted twice. The next
-- real owner-list refresh overwrites the whole auction cache anyway.
-- A returned listing (kind "returned" / "cancelled") brings its items: pending
-- units stay until those land in the bags (settleFromBags) and count as mail
-- meanwhile (p.inMail) - settling them here as well would take them twice.
function M.AuctionSettled(id, count, kind)
  local c = CharCache(); if not c then return end
  local q = count or 1
  -- a sale's mail settles sold rows first: those whose mail is out, then
  -- those still on the list
  if kind ~= "returned" and kind ~= "cancelled" then
    q = q - shrink(c.soldMail, id, q)
    q = q - shrink(c.sold, id, q)
    if c.soldMail and next(c.soldMail) == nil then c.soldMail = nil end
    if c.sold and next(c.sold) == nil then c.sold = nil end
    if q <= 0 then return end
  end
  -- pending units left the owner list first, so the mail settles them first
  local p = c.pending and c.pending[id]
  if p and (p.qty or 0) > 0 and q > 0 then
    local take = math.min(q, p.qty)
    if kind ~= "returned" and kind ~= "cancelled" then
      local punit = (p.gold or 0) / p.qty
      p.qty = p.qty - take
      p.gold = math.max(0, (p.gold or 0) - math.floor(punit * take + 0.5))
      if p.inMail and p.inMail > p.qty then p.inMail = (p.qty > 0) and p.qty or nil end
      if p.qty <= 0 then c.pending[id] = nil end
      if next(c.pending) == nil then c.pending, c.pendingTs = nil, nil end
    end
    q = q - take
  end
  local a = c.auctions and c.auctions[id]; if not a then return end
  q = math.min(q, a.qty or 0)
  if q <= 0 then return end
  local unit = a.gold / a.qty
  a.qty = a.qty - q
  a.gold = math.max(0, a.gold - math.floor(unit * q + 0.5))
  if a.qty <= 0 then c.auctions[id] = nil end
end

local function cacheAuctionsModern(c)
  local AH = C_AuctionHouse
  local n = AH.GetNumOwnedAuctions() or 0
  local au, sold = {}, {}
  for i = 1, n do
    local info = AH.GetOwnedAuctionInfo(i)
    local id = info and info.itemKey and info.itemKey.itemID
    if id and info.status == 1 then                     -- sold, money pending: the amount is the row's total
      local amt = (info.buyoutAmount and info.buyoutAmount > 0 and info.buyoutAmount)
               or (info.bidAmount and info.bidAmount > 0 and info.bidAmount) or 0
      if amt > 0 then
        local s = sold[id]; if not s then s = { qty = 0, gold = 0 }; sold[id] = s end
        s.qty = s.qty + (info.quantity or 1)
        s.gold = s.gold + amt
      end
    elseif id and info.status == 0 then                 -- 0 = active
      local count = info.quantity or 1
      local buyout = (info.buyoutAmount and info.buyoutAmount > 0) and rowTotal(id, info.buyoutAmount, count) or nil
      local price = buyout
                 or (info.bidAmount and info.bidAmount > 0 and rowTotal(id, info.bidAmount, count)) or 0
      if price <= 0 and M.ItemValue then price = M.ItemValue(id) * count end
      if price > 0 then
        local a = au[id]; if not a then a = { qty = 0, gold = 0, lv = {} }; au[id] = a end
        a.qty = a.qty + count
        a.gold = a.gold + price
        -- unit-price clusters (copper -> units), so the offer book can mark
        -- each ask level instead of one volume-weighted average
        local u = math.floor(price / count + 0.5)
        a.lv = a.lv or {}
        a.lv[u] = (a.lv[u] or 0) + count
      end
      if buyout then
        if M.RememberAuctionSize then M.RememberAuctionSize(id, buyout, count) end
        if M.RememberListing then M.RememberListing(id, buyout, count) end
      end
    end
  end
  notePending(c, au, noteSold(c, sold))
  c.auctions = au
  c.auctionsTs = time()
  M.Fire("DATA_CHANGED", "inventory")   -- YOUR-ASK clusters + net worth read this
end

function M.CacheAuctions()
  local c = CharCache(); if not c then return end
  -- a neutral AH lists only its own auctions: they must neither replace the
  -- cached faction listings (net worth, undercut alerts, your ask) nor set
  -- listed prices for the sell odds
  if M.ScanFromNeutralAH and M.ScanFromNeutralAH() then return end
  if M.MODERN_AH then return cacheAuctionsModern(c) end
  local n = (GetNumAuctionItems and GetNumAuctionItems("owner")) or 0
  local au, sold = {}, {}
  for i = 1, n do
    local _, _, count, _, _, _, _, minBid, _, buyout, bidAmount, _, _, _, _, saleStatus, itemID = GetAuctionItemInfo("owner", i)
    local link = GetAuctionItemLink and GetAuctionItemLink("owner", i)
    local id = (link and tonumber(link:match("item:(%d+)"))) or itemID
    if id and saleStatus == 1 then                          -- sold, money pending
      local amt = (bidAmount and bidAmount > 0 and bidAmount) or (buyout and buyout > 0 and buyout) or 0
      if amt > 0 then
        local s = sold[id]; if not s then s = { qty = 0, gold = 0 }; sold[id] = s end
        s.qty = s.qty + (count or 1)
        s.gold = s.gold + amt
      end
    elseif id and (saleStatus == nil or saleStatus == 0) then   -- 0 = still active
      count = count or 1
      local price = (buyout and buyout > 0 and buyout) or (minBid and minBid > 0 and minBid) or 0
      if price <= 0 and M.ItemValue then price = M.ItemValue(id) * count end
      if price > 0 then
        local a = au[id]; if not a then a = { qty = 0, gold = 0, lv = {} }; au[id] = a end
        a.qty = a.qty + count
        a.gold = a.gold + price
        local u = math.floor(price / count + 0.5)
        a.lv = a.lv or {}
        a.lv[u] = (a.lv[u] or 0) + count
      end
      -- remember this auction's stack size so a later "sold" mail can show unit price,
      -- and its buyout so a later expired mail can be attributed a listed price
      if buyout and buyout > 0 then
        if M.RememberAuctionSize then M.RememberAuctionSize(id, buyout, count) end
        if M.RememberListing then M.RememberListing(id, buyout, count) end
      end
    end
  end
  notePending(c, au, noteSold(c, sold))
  c.auctions = au
  c.auctionsTs = time()
  M.Fire("DATA_CHANGED", "inventory")   -- YOUR-ASK clusters + net worth read this
end

-- Total holdings: bags (live) + bank/mail (cache) -> {itemID = qty}
function M.Holdings()
  local h = scanBags(BAGS, {})
  local c = M.db and M.db.chars and M.db.chars[CharKey()]
  if c then
    if c.bank then for id, q in pairs(c.bank) do h[id] = (h[id] or 0) + q end end
    if c.mail then for id, q in pairs(c.mail) do h[id] = (h[id] or 0) + q end end
  end
  return h
end

-- ===== Sell tips =============================================================
-- Items from your holdings whose current price is above the median, weighted
-- by liquidity and data confidence. Same scoring idea as elsewhere in the addon.
function M.BestSells(limit)
  limit = limit or 4
  local C = M.C
  if not M.db then return {} end
  local out = {}
  for id, qty in pairs(M.Holdings()) do
    local key = tostring(id)
    local series = M.GetSeries(key)
    -- same quality filter as Top Picks: no vendor items (e.g. Alterac Swiss),
    -- no grey junk / BoP / quest -- only real, sellable market items.
    if series and M.IsTradeable(key) == true then
      local m = M.Metrics(series, key)
      if m and m.fair > 0 and m.days >= C.MIN_DAYS then
        local premium = m.cur / m.fair - 1
        if premium > 0 then
          local liqW  = 0.25 + 0.75 * m.liq        -- never weight liquidity fully to 0
          local score = math.min(premium, C.MARGIN_CAP) * liqW * m.conf
          out[#out + 1] = {
            id = id, qty = qty, cur = m.cur, fair = m.fair, premium = premium,
            avgQty = m.avgQty, days = m.days, score = score,
            liqLabel = m.liqLabel, speed = m.speed, quick = m.quick,
          }
        end
      end
    end
  end
  table.sort(out, function(a, b) return a.score > b.score end)
  for i = #out, limit + 1, -1 do out[i] = nil end
  return out
end

-- Chat output (quick test without the minimap hover)
function M.PrintSells()
  local picks = M.BestSells(6)
  if #picks == 0 then
    M.Print("No sell tips: nothing above fair or too few scan days (>=4 needed).")
    return
  end
  M.Print("Top sells from your holdings:")
  for _, p in ipairs(picks) do
    print(string.format("  %s x%d  Price %s  +%.0f%% above fair  \194\183  %s (avg %d in AH, %dd)",
      M.ItemName(tostring(p.id)), p.qty, M.MoneyPlain(p.cur),
      p.premium * 100, p.liqLabel or "?", math.floor(p.avgQty + 0.5), p.days))
  end
end

-- ===== Units held ===========================================================
-- Units held by your characters of this realm + faction: bags, bank, mail and
-- your own auctions (the same scope as Net Worth, fallen characters excluded).
function M.OwnedBy(id)
  id = tonumber(id)
  local list, total = {}, 0
  if not (id and M.db and M.db.chars) then return list, 0 end
  for ck, c in pairs(M.db.chars) do
    if not c.dead and (not M.CharInScope or M.CharInScope(c)) then
      local q = ((c.bags and c.bags[id]) or 0) + ((c.bank and c.bank[id]) or 0) + ((c.mail and c.mail[id]) or 0)
      local a = c.auctions and c.auctions[id]
      if a then q = q + (a.qty or 0) end
      if q > 0 then
        list[#list + 1] = { ck = ck, name = c.name or ck:match("^(.-)%-") or ck, qty = q }
        total = total + q
      end
    end
  end
  table.sort(list, function(a, b) return a.qty > b.qty end)
  return list, total
end

function M.OwnedQty(id)
  local _, total = M.OwnedBy(id)
  return total
end

-- ===== Events: cache bank/mail when their frame opens (debounced) ===========
local pending = {}
local function debounce(key, fn, delay)
  if pending[key] then return end
  pending[key] = true
  C_Timer.After(delay or 0.3, function() pending[key] = nil; fn() end)
end

-- bank contents are only readable while the bank is open: a debounced scan
-- that lands after closing would read it as empty and wipe the cache
-- (bankOpen is declared with the mailbox state above)
local function cacheBankIfOpen()
  if bankOpen then M.CacheBank() end
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED", "MAIL_SHOW",
                     "MAIL_INBOX_UPDATE", "MAIL_CLOSED", "BAG_UPDATE_DELAYED", "PLAYER_MONEY",
                     "PLAYER_ENTERING_WORLD", "PLAYER_LOGOUT" }) do
  M.SafeRegister(ev, e)
end
if M.MODERN_AH then
  M.SafeRegister(ev, "OWNED_AUCTIONS_UPDATED")
  M.SafeRegister(ev, "AUCTION_HOUSE_SHOW")
  M.SafeRegister(ev, "AUCTION_HOUSE_AUCTION_CREATED")
  M.SafeRegister(ev, "AUCTION_CANCELED")
  M.SafeRegister(ev, "CHAT_MSG_SYSTEM")
else
  M.SafeRegister(ev, "AUCTION_OWNED_LIST_UPDATE")
end

-- Modern client: the owned list is only sent on request. A post, a cancel or
-- a sale while the auction house is open changes it, so it is asked for again
-- - one request for a burst, and at most one per 30 s while a background
-- search (Live Snipe) is running, whose queries go first.
local ownedAt, ownedWait = 0, false
local function requeryOwned()
  ownedWait = false
  if not (M.AHOpen and C_AuctionHouse and C_AuctionHouse.QueryOwnedAuctions) then return end
  ownedAt = GetTime()
  pcall(C_AuctionHouse.QueryOwnedAuctions, {})
end
local function ownedChanged()
  if ownedWait or not M.AHOpen then return end
  local busy = M.BackgroundBusy and M.BackgroundBusy()
  ownedWait = true
  C_Timer.After(math.max(2, (busy and 30 or 0) - (GetTime() - ownedAt)), requeryOwned)
end
local SOLD_MSG = ERR_AUCTION_SOLD_S
  and ("^" .. ERR_AUCTION_SOLD_S:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%s", ".+") .. "$")

ev:SetScript("OnEvent", function(_, event, msg)
  if event == "AUCTION_HOUSE_AUCTION_CREATED" or event == "AUCTION_CANCELED" then
    return ownedChanged()
  elseif event == "CHAT_MSG_SYSTEM" then
    if SOLD_MSG and M.AHOpen and type(msg) == "string" and msg:find(SOLD_MSG) then ownedChanged() end
    return
  end
  if event == "BANKFRAME_OPENED" then
    bankOpen = true
    debounce("bank", cacheBankIfOpen, 0.3)
  elseif event == "BANKFRAME_CLOSED" then
    if bankOpen then cacheBankOnClose() end
    bankOpen = false
  elseif event == "PLAYERBANKSLOTS_CHANGED" then
    debounce("bank", cacheBankIfOpen, 0.3)
  elseif event == "MAIL_SHOW" then
    M.MailSession(true)
    if CheckInbox then CheckInbox() end
    debounce("mail", M.CacheMail, 0.5)
    if M.ScanTradeMail then debounce("trademail", M.ScanTradeMail, 0.7) end
  elseif event == "MAIL_CLOSED" then
    M.MailSession(false)
  elseif event == "MAIL_INBOX_UPDATE" then
    debounce("mail", M.CacheMail, 0.3)
    if M.ScanTradeMail then debounce("trademail", M.ScanTradeMail, 0.5) end
  elseif event == "AUCTION_OWNED_LIST_UPDATE" or event == "OWNED_AUCTIONS_UPDATED" then
    debounce("auctions", M.CacheAuctions, 0.3)
  elseif event == "AUCTION_HOUSE_SHOW" then
    -- modern client: the owned list is only sent on request
    C_Timer.After(1, function()
      if M.AHOpen and C_AuctionHouse.QueryOwnedAuctions then pcall(C_AuctionHouse.QueryOwnedAuctions, {}) end
    end)
  elseif event == "BAG_UPDATE_DELAYED" then
    debounce("bags", M.CacheBags, 0.5)
    -- bank bags only report BAG_UPDATE, never PLAYERBANKSLOTS_CHANGED
    if bankOpen then debounce("bank", cacheBankIfOpen, 0.3) end
  elseif event == "PLAYER_MONEY" then
    debounce("money", function() M.CacheMoney(true) end, 0.2)
  elseif event == "PLAYER_ENTERING_WORLD" then
    -- every login / reload / zone: make sure this character is captured
    debounce("bags", M.CacheBags, 1.0)
    debounce("money", M.CacheMoney, 1.0)
  elseif event == "PLAYER_LOGOUT" then
    M.CacheBags(); M.CacheMoney()
  end
end)
