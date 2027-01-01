-- Midas – Tooltip: median & price signal right on the item
local ADDON, M = ...
M = M.__midas; if not M then return end
local P = M.perf   -- counters for "/midas perf" (Core.lua)

-- Is our line already in the current tooltip? Prevents duplicates but still
-- allows re-adding after other addons (Auctionator/Bagnon/vendor) rebuilt the
-- tooltip and stripped our lines in the process.
local function hasMidas(tooltip)
  local name = tooltip.GetName and tooltip:GetName()
  if not name then return false end
  for i = 1, tooltip:NumLines() do
    local fs = _G[name .. "TextLeft" .. i]
    local t = fs and fs:GetText()
    if t and t:find("Midas", 1, true) then return true end
  end
  return false
end

-- The client rebuilds an item tooltip several times a second while it stays
-- open (bag items, data updates). The lines are therefore built once into a
-- recorder and replayed on every rebuild; the recorder offers just the two
-- calls the line builders use.
local Rec = {}
Rec.__index = Rec
function Rec:AddLine(t, r, g, b, wrap)
  self[#self + 1] = { t, r, g, b, wrap }
end
function Rec:AddDoubleLine(l, rt, r1, g1, b1, r2, g2, b2)
  self[#self + 1] = { l, rt, r1, g1, b1, r2, g2, b2, dbl = true }
end

local function replay(tooltip, lines)
  for i = 1, #lines do
    local L = lines[i]
    if L.dbl then tooltip:AddDoubleLine(L[1], L[2], L[3], L[4], L[5], L[6], L[7], L[8])
    else tooltip:AddLine(L[1], L[2], L[3], L[4], L[5]) end
  end
end

-- adds the craft / disenchant / payoff / used-in lines (Crafting.lua
-- M.CraftTipRows); `header` puts the Midas title first (items without market
-- data); returns true when it added anything
function M.CraftTipLines(tip, id, mode, header)
  local rows = M.CraftTipRows and M.CraftTipRows(id, mode, header)
  if not rows then return false end
  for i = 1, #rows do
    local row = rows[i]
    if row[1] == "double" then tip:AddDoubleLine(unpack(row, 2))
    else tip:AddLine(unpack(row, 2)) end
  end
  return true
end

-- Settings > "Vendor price" (opt-in, config.tooltipVendor): what a merchant
-- pays for one unit. With a current AH price the right side shows what the
-- auction house leaves after its cut, amber when that is no more than the
-- merchant pays. Returns the texts and the right side's color, or nil.
local VENDOR_AH_CUT = 0.05
-- With a count (the stack of Settings > "Stack price") the same two sides
-- for that many units.
local function vendorTexts(itemID, cur, n)
  local cfg = M.db and M.db.config
  if not (cfg and cfg.tooltipVendor == true) then return nil end
  local sell = select(11, M.GetItemInfo(itemID))
  if type(sell) ~= "number" or sell <= 0 then return nil end
  local left = "Vendor  " .. M.MoneyTip(sell)
  if n then left = string.format("Vendor x%d  %s", n, M.MoneyTip(sell * n)) end
  if not cur or cur <= 0 then return left end
  local net = math.floor(cur * (1 - VENDOR_AH_CUT))
  if n then
    local rightN = "AH after cut  " .. M.MoneyTip(net * n)
    if net <= sell then return left, rightN, 0.91, 0.70, 0.29 end
    return left, rightN, 0.78, 0.76, 0.70
  end
  local right = "AH after cut  " .. M.MoneyTip(net)
  if net <= sell then return left, right, 0.91, 0.70, 0.29 end
  return left, right, 0.78, 0.76, 0.70
end

-- Settings > "TSM values" (opt-in, config.tooltipTSM): what TradeSkillMaster
-- holds for the item, asked through its public TSM_API at the moment the
-- tooltip is built. The values are TSM's own data: they are shown and never
-- stored, so nothing of them reaches the archive, the guild sync or an upload.
-- The two rates come as decimals; TSM itself asks for them times 1000.
local function tsmValue(src, itemID, scale)
  local api = rawget(_G, "TSM_API")
  local fn = type(api) == "table" and api.GetCustomPriceValue
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, scale and (src .. " * " .. scale) or src, "i:" .. tostring(itemID))
  if not ok or type(v) ~= "number" or v <= 0 then return nil end
  return scale and (v / scale) or v
end

function M.TSMLoaded()
  local api = rawget(_G, "TSM_API")
  return type(api) == "table" and type(api.GetCustomPriceValue) == "function"
end

-- the TSM lines of one item as { left, right } pairs (right may be nil), or nil
local function tsmTexts(itemID)
  local cfg = M.db and M.db.config
  if not (cfg and cfg.tooltipTSM == true) then return nil end
  if not M.TSMLoaded() then return nil end
  local market = tsmValue("DBMarket", itemID)
  local minBuy = tsmValue("DBMinBuyout", itemID)
  local region = tsmValue("DBRegionMarketAvg", itemID)
  local rate = tsmValue("DBRegionSaleRate", itemID, 1000)
  local sold = tsmValue("DBRegionSoldPerDay", itemID, 1000)
  local rows = {}
  local function row(a, b)
    if a and b then rows[#rows + 1] = { "TSM  " .. a, b }
    elseif a or b then rows[#rows + 1] = { "TSM  " .. (a or b) } end
  end
  row(minBuy and ("Min buyout  " .. M.MoneyTip(minBuy)), market and ("Market  " .. M.MoneyTip(market)))
  local sales
  if rate and sold then sales = string.format("Sale rate  %.3f  \194\183  %.3f/day", rate, sold)
  elseif rate then sales = string.format("Sale rate  %.3f", rate)
  elseif sold then sales = string.format("Sold  %.3f/day", sold) end
  row(region and ("Region  " .. M.MoneyTip(region)), sales)
  if #rows == 0 then return nil end
  return rows
end

local function tsmLines(tooltip, itemID)
  local rows = tsmTexts(itemID)
  if not rows then return false end
  for i = 1, #rows do
    local a, b = rows[i][1], rows[i][2]
    if b then tooltip:AddDoubleLine(a, b, 0.78, 0.76, 0.70, 0.78, 0.76, 0.70)
    else tooltip:AddLine(a, 0.78, 0.76, 0.70) end
  end
  return true
end

-- Settings > "Show on key" (config.tooltipKey: nil = always, "SHIFT" / "CTRL" /
-- "ALT"): the hover tooltip gets the Midas lines and the docked chart only
-- while that key is held. The window a clicked chat link opens always carries
-- the lines: it stays open, nobody holds a key for it.
local HELD = { SHIFT = "IsShiftKeyDown", CTRL = "IsControlKeyDown", ALT = "IsAltKeyDown" }
local function tipKey()
  local cfg = M.db and M.db.config
  local k = cfg and cfg.tooltipKey
  return HELD[k] and k or nil
end
local function tipHeld()
  local k = tipKey()
  if not k then return true end
  local down = rawget(_G, HELD[k])
  return (down and down()) and true or false
end

-- Settings > "Without the key" (opt-in, config.tooltipShort): until the key of
-- "Show on key" is down the hover tooltip shows two lines, what the item costs
-- at the auction house and what a merchant pays for it. The key brings the
-- lines of "Tooltip lines" and the chart in their place.
local function tipShort()
  local cfg = M.db and M.db.config
  return cfg and cfg.tooltipShort == true and tipKey() ~= nil
end

-- Settings > "Tooltip lines" (config.tooltipMode): "full" and "reduced" are
-- fixed sets of the market lines, "custom" reads the set the player switched
-- together (config.tipLines, one boolean per line), "off" writes nothing.
-- The craft lines, the disenchant results, the vendor price and the stack
-- price have switches of their own and show in every mode but "off".
local TIP_LINES = { "price", "sells", "supply", "odds", "paid" }
local TIP_PRESET = {
  full    = { price = true, sells = true, supply = true, odds = true, paid = true },
  reduced = { price = true },
  off     = {},
}
M.TIP_LINES = TIP_LINES

local function tipMode()
  local cfg = M.db and M.db.config
  local mode = (cfg and cfg.tooltipMode) or "full"
  if mode ~= "custom" and not TIP_PRESET[mode] then mode = "full" end
  return mode
end

-- is this market line part of the tooltip right now
function M.TipLineOn(key)
  local mode = tipMode()
  if mode == "custom" then
    local t = M.db.config.tipLines
    return type(t) == "table" and t[key] == true
  end
  return TIP_PRESET[mode][key] == true
end

-- the custom set starts as a copy of the set on screen
function M.TipSeed(force)
  local cfg = M.db and M.db.config
  if not cfg then return end
  if type(cfg.tipLines) == "table" and not force then return end
  local from = TIP_PRESET[tipMode()] or TIP_PRESET.full
  local t = {}
  for _, k in ipairs(TIP_LINES) do t[k] = from[k] == true end
  cfg.tipLines = t
end

-- one line on or off: leaves the fixed sets for "custom", starting from the
-- set that was showing
function M.SetTipLine(key, on)
  local cfg = M.db and M.db.config
  if not cfg or TIP_PRESET.full[key] == nil then return end
  if tipMode() ~= "custom" then
    M.TipSeed(true)
    cfg.tooltipMode = "custom"
  elseif type(cfg.tipLines) ~= "table" then
    cfg.tipLines = {}
  end
  cfg.tipLines[key] = on and true or false
  -- a set that equals Full or Reduced is that choice again
  for _, name in ipairs({ "full", "reduced" }) do
    local same = true
    for _, k in ipairs(TIP_LINES) do
      if (cfg.tipLines[k] == true) ~= (TIP_PRESET[name][k] == true) then same = false end
    end
    if same then cfg.tooltipMode = (name ~= "full") and name or nil end
  end
end

-- Settings > "You paid shows" (config.tooltipPaid): nil = your average, "last" =
-- the price of your last buy, "both" = one next to the other
local function paidKind()
  local cfg = M.db and M.db.config
  local k = cfg and cfg.tooltipPaid
  return (k == "last" or k == "both") and k or "avg"
end

local function lineSig()
  local s = tipMode()
  if s ~= "custom" then return s end
  for _, k in ipairs(TIP_LINES) do s = s .. (M.TipLineOn(k) and "1" or "0") end
  return s
end

-- Settings > "Stack price" (opt-in, config.tooltipStack): the price of the
-- stack under the pointer, or of a full stack where the tooltip names no
-- count. Returns the count, or nil for an item that does not stack.
-- config.tooltipStack is true (always) or "SHIFT" / "CTRL" / "ALT": then the
-- stack lines show only while that key is held. config.tooltipStackHide
-- turns the key around: the lines show unless it is held.
-- config.tooltipStackBags counts what all bags hold of the item instead of
-- the one stack (second value true); with one or none in the bags the stack
-- counts as before.
local function stackKey()
  local cfg = M.db and M.db.config
  local k = cfg and cfg.tooltipStack
  return (type(k) == "string" and HELD[k]) and k or nil
end
local function stackCount(tooltip, itemID)
  local cfg = M.db and M.db.config
  if not cfg then return nil end
  local sk = stackKey()
  if sk then
    local down = rawget(_G, HELD[sk])
    local held = (down and down()) and true or false
    if held == (cfg.tooltipStackHide == true) then return nil end
  elseif cfg.tooltipStack ~= true then
    return nil
  end
  if cfg.tooltipStackBags == true then
    local count = (C_Item and C_Item.GetItemCount) or rawget(_G, "GetItemCount")
    local have = count and count(itemID)
    if type(have) == "number" and have > 1 then return have, true end
  end
  local owner = tooltip and tooltip.GetOwner and tooltip:GetOwner()
  local held = type(owner) == "table" and rawget(owner, "count")
  if type(held) == "number" and held > 1 then return held end
  local max = select(8, M.GetItemInfo(itemID))
  if type(max) == "number" and max > 1 then return max end
  return nil
end

-- Gear with a random suffix: the archive key of the piece the tooltip shows.
-- link = its item link, when the client gives one; inside the Midas window the
-- row knows its key itself (Kit.lua ShowItemTip). Second value true = the piece
-- carries a suffix nobody has a price for yet, so the plain row stands in.
-- Third value: the suffix text of the piece, nil without one.
local function tipKeyOf(tooltip, itemID, link)
  local plain = tostring(itemID)
  if not M.db or not M.GearLinkKey then return plain, false end
  local key
  local owner = tooltip and tooltip.GetOwner and tooltip:GetOwner()
  if M.tipItemKey and M.frame and owner == M.frame and M.BaseID(M.tipItemKey) == itemID then
    key = M.tipItemKey
  else
    if link == nil and tooltip and tooltip.GetItem then link = select(2, tooltip:GetItem()) end
    if issecretvalue and issecretvalue(link) then link = nil end   -- modern client: restricted in combat
    key = M.GearLinkKey(link)
  end
  if not key or key == plain then return plain, false end
  local suffix = tostring(key):match("^gr:%d+:(.+)$")
  if M.GetSeries(key) then return key, false, suffix end
  return plain, true, suffix
end

-- behind the name of what the plain row of such an item holds: the cheapest
-- auction of any variant (Data.lua M.GearAnyKey), as on the Charts tab
local ANY = "(any suffix)"
local function anySuffix(key, unknown)
  return unknown or (M.GearAnyKey and M.IsGearItem and M.GearAnyKey(key)) or false
end

-- what YOU paid per unit for this item: the average of all your buys, the last
-- one with its age, or both on one line
local function paidLine(tooltip, itemID, suffix)
  local kind = paidKind()
  local avg, last
  if kind ~= "last" then
    local paid, units = M.RealizedBuy(tostring(itemID))
    if paid and units > 0 then avg = string.format("You paid  %s avg  (%d bought)", M.MoneyTip(paid), units) end
  end
  if kind ~= "avg" and M.LastBuy then
    local unit, at, other = M.LastBuy(tostring(itemID), suffix)
    if unit then
      local age = M.NeutralAge(at)
      last = string.format("%s  %s  (%s)", avg and "Last" or "Last paid", M.MoneyTip(unit), age == "today" and age or age .. " ago")
      if other then last = last .. "  |cff8C8A82" .. ANY .. "|r" end
    end
  end
  if avg and last then tooltip:AddDoubleLine(avg, last, 0.78, 0.76, 0.70, 0.78, 0.76, 0.70)
  elseif avg or last then tooltip:AddLine(avg or last, 0.78, 0.76, 0.70) end
end

-- all Midas lines of one item, in order (empty = nothing to show)
-- key, unknown, suffix: tipKeyOf
local function buildLines(itemID, mode, stackN, bags, key, unknown, suffix)
  local tooltip = setmetatable({}, Rec)
  local craftMode = (mode == "reduced") and "reduced" or "full"
  local series = M.GetSeries(key)
  local m = series and M.Metrics(series, key)
  local title = "|cffE8B44AMidas|r"
  if not m or not m.fair or m.fair <= 0 then
    -- no market data: a craftable or disenchantable item still gets its lines
    local had = M.CraftTipLines and M.CraftTipLines(tooltip, itemID, craftMode, true)
    local vl = vendorTexts(itemID)
    if vl and had then
      tooltip:AddLine(vl, 0.78, 0.76, 0.70)
    elseif vl then
      -- nothing else to say: the title and the price share one line
      tooltip:AddLine(" ")
      tooltip:AddDoubleLine("|cffE8B44AMidas|r", vl, 0.91, 0.70, 0.29, 0.78, 0.76, 0.70)
    end
    -- the stack at the merchant needs no market data
    local vs = stackN and vendorTexts(itemID, nil, stackN)
    if vs then tooltip:AddLine(vs, 0.78, 0.76, 0.70) end
    -- no price of Midas' own: what TSM holds stands in, under its name
    if #tooltip == 0 then
      local own = setmetatable({}, Rec)
      if tsmLines(own, itemID) then
        tooltip:AddLine(" ")
        tooltip:AddLine("|cffE8B44AMidas|r", 0.91, 0.70, 0.29)
        for i = 1, #own do tooltip[#tooltip + 1] = own[i] end
      end
    else
      tsmLines(tooltip, itemID)
    end
    return tooltip
  end

  if anySuffix(key, unknown) then title = title .. "  |cff8C8A82" .. ANY .. "|r" end
  local cur = m.cur
  local notListed = M.NotListed(m)
  -- units in the AH at the newest scan: the daily row keeps the day's PEAK, so
  -- prefer the last own scan when it is from that day; nothing is listed when
  -- the newest scan did not see the item
  local curQty = (series[m.lastDay] and series[m.lastDay].qty) or 0
  local st
  if M.IntraList then st = M.IntraList(key)
  else
    local ist = M.db.intra and M.db.intra[M.RealmKey()]
    st = ist and ist[key]
  end
  local lp = st and st[#st]
  if lp and math.floor((lp.ts - M.C.SCAN_DAY_0) / 86400) == m.lastDay then curQty = lp.qty or 0 end
  -- a newer live price from the AH brings its own count (when the source had one)
  if m.liveTs and m.liveQty then curQty = m.liveQty end
  if notListed then curQty = 0 end
  local avgQty = math.floor(m.avgQty + 0.5)
  -- the signal colors like everywhere else (under Fair = buy green, over Fair =
  -- sell red); a price last seen days ago carries no signal at all
  local delta = m.delta
  local pick = M.C.PICK_DELTA or 0.15
  local sig
  if delta >= pick then sig = string.format("+%.0f%% above fair", delta * 100)
  elseif delta <= -pick then sig = string.format("%.0f%% below fair", delta * 100)
  else sig = string.format("%+.0f%% ~ fair", delta * 100) end
  local sc = M.Theme and M.Theme.C[notListed and "sub" or M.DeltaColor(delta)]
  local r, g, b = 0.78, 0.80, 0.85
  if sc then r, g, b = sc[1], sc[2], sc[3] end
  local curTxt = "Current  " .. M.MoneyTip(cur)
  if notListed then
    sig = "last seen " .. M.DayLabel(M.SeenDay(m))
    -- the newest scan did not read the variants: no word on whether it is listed
    if M.VariantUnread and M.VariantUnread(key) then curTxt = "Last price  " .. M.MoneyTip(cur)
    else curTxt = "Not listed  \194\183  last " .. M.MoneyTip(cur) end
  end
  local liqTxt = m.liqLabel or ""
  if m.speed then liqTxt = M.PerDay(m.speed) .. " \194\183 " .. (m.liqLabel or "") end
  -- Fair carries its meaning: the sell chance it is calibrated to (lower if capped)
  local fairTxt = "Fair  " .. M.MoneyTipGold(m.fair)
  if m.oddsAtFair then fairTxt = string.format("Fair (~%.0f%%)  %s", m.oddsAtFair * 100, M.MoneyTipGold(m.fair)) end

  -- the lines go into a list of their own: the title is written only when
  -- one of them is there, and without the price line it stands alone
  local head = tooltip
  tooltip = setmetatable({}, Rec)
  local function done()
    if #tooltip == 0 then return head end
    head:AddLine(" ")
    if M.TipLineOn("price") then head:AddDoubleLine(title, sig, 0.91, 0.70, 0.29, r, g, b)
    else head:AddLine(title, 0.91, 0.70, 0.29) end
    for i = 1, #tooltip do head[#head + 1] = tooltip[i] end
    return head
  end
  if M.TipLineOn("price") then
    tooltip:AddDoubleLine(curTxt, fairTxt, r, g, b, 0.78, 0.76, 0.70)
  end
  if stackN then
    local sl = string.format("%s x%d  %s%s", bags and "Bags" or "Stack", stackN, notListed and "last " or "", M.MoneyTip(cur * stackN))
    tooltip:AddDoubleLine(sl, "Fair  " .. M.MoneyTipGold(m.fair * stackN), 0.78, 0.76, 0.70, 0.78, 0.76, 0.70)
  end
  do
    local vl, vr, vr1, vr2, vr3 = vendorTexts(itemID, (not notListed) and cur or nil)
    if vl and vr then tooltip:AddDoubleLine(vl, vr, 0.78, 0.76, 0.70, vr1, vr2, vr3)
    elseif vl then tooltip:AddLine(vl, 0.78, 0.76, 0.70) end
    -- with the stack price on: the same comparison for the whole stack
    if stackN then
      local sl, sr, s1, s2, s3 = vendorTexts(itemID, (not notListed) and cur or nil, stackN)
      if sl and sr then tooltip:AddDoubleLine(sl, sr, 0.78, 0.76, 0.70, s1, s2, s3)
      elseif sl then tooltip:AddLine(sl, 0.78, 0.76, 0.70) end
    end
  end
  tsmLines(tooltip, itemID)
  if M.CraftTipLines then M.CraftTipLines(tooltip, itemID, craftMode) end
  if mode == "reduced" then return done() end
  if M.TipLineOn("sells") then
    tooltip:AddDoubleLine("Sells  " .. liqTxt, "Quick-sell  " .. M.MoneyTip(m.quick), 0.78, 0.76, 0.70, 0.78, 0.76, 0.70)
  end
  if M.TipLineOn("supply") then
    tooltip:AddDoubleLine("In AH now:  " .. curQty, "Avg in AH:  " .. avgQty, 0.78, 0.76, 0.70, 0.78, 0.76, 0.70)
  end
  -- supply ladder of the newest scan: how much sits within 10% of the floor
  -- (kept per item id: not for one variant)
  local dp = M.TipLineOn("supply") and key == tostring(itemID) and M.GetDepth and M.GetDepth(itemID)
  -- (left out once a live price moved the floor away from that scan's ladder)
  if dp and dp.levels[1] and (time() - (dp.ts or 0)) < 86400
     and not (m.liveTs and dp.levels[1].price ~= cur) then
    local cap, near = dp.levels[1].price * 1.10, 0
    for _, l in ipairs(dp.levels) do
      if l.price <= cap then near = l.qty + near end
    end
    tooltip:AddDoubleLine("Up to +10%:  " .. near, "Listed:  " .. (dp.listed or dp.units), 0.78, 0.76, 0.70, 0.78, 0.76, 0.70)
  end
  -- sell chance of a 48h listing at the CURRENT price (the transparency line)
  if m.odds and not notListed and M.TipLineOn("odds") then
    local o = m.odds
    local or_, og, ob
    if o >= 0.60 then or_, og, ob = 0.36, 0.82, 0.47
    elseif o < 0.35 then or_, og, ob = 0.94, 0.39, 0.35
    else or_, og, ob = 0.78, 0.80, 0.85 end
    local capTxt = ""
    if m.fairCapped then
      capTxt = (m.liqLabel == "Illiquid") and "  \194\183  thin market: sells rarely"
                                          or  "  \194\183  oversupplied: post less"
    end
    tooltip:AddLine(string.format("Sell odds at current price  ~%.0f%%%s", o * 100, capTxt), or_, og, ob)
  end
  if M.RealizedBuy and M.TipLineOn("paid") then paidLine(tooltip, itemID, suffix) end
  return done()
end

-- the two lines of "Without the key" (empty = neither price is known)
local function buildShort(itemID, key, unknown)
  local tooltip = setmetatable({}, Rec)
  local series = M.GetSeries(key)
  local m = series and M.Metrics(series, key)
  local cur = m and m.cur
  local sell = select(11, M.GetItemInfo(itemID))
  local rows = {}
  if type(cur) == "number" and cur > 0 then
    local txt = M.MoneyTip(cur)
    if M.NotListed(m) then
      txt = (M.VariantUnread and M.VariantUnread(key) and "last " or "not listed  \194\183  last ") .. txt
    end
    rows[#rows + 1] = { anySuffix(key, unknown) and ("AH price " .. ANY) or "AH price", txt }
  end
  if type(sell) == "number" and sell > 0 then rows[#rows + 1] = { "Vendor price", M.MoneyTip(sell) } end
  for i, row in ipairs(rows) do
    if i == 1 then tooltip:AddLine(" ") end
    local left = (i == 1) and ("|cffE8B44AMidas|r  " .. row[1]) or row[1]
    tooltip:AddDoubleLine(left, row[2], 0.78, 0.76, 0.70, 1, 1, 1)
  end
  return tooltip
end

-- the lines of the item last shown: valid while the data generation and the
-- settings stand, and for LINES_TTL seconds at most (stock ladder, live
-- prices and "last seen" move without a new generation)
local LINES_TTL = 2
local last = {}
-- the hover tooltip carries the two short lines, not the full set
local shortOn = false

local function annotate(tooltip, itemID, key, unknown, suffix)
  if not itemID or not M.db then return end
  -- Settings > Item tooltip: "full" (default) / "reduced" / "off"
  local cfg = M.db.config
  local mode = tipMode()
  if mode == "off" then return end
  -- Settings > Show on key: the hover tooltip stays plain until the key is
  -- down, or shows the two prices of "Without the key"
  local short = false
  if tooltip == GameTooltip and not tipHeld() then
    if not tipShort() then return end
    short = true
  end
  -- the key went down on a tooltip that could not be filled again: the full
  -- lines join the two short ones
  local join = shortOn and not short and tooltip == GameTooltip
  if hasMidas(tooltip) and not join then return end
  local now = GetTime()
  local gen = M._analysisGen or 0
  local craft = cfg and cfg.tooltipCraft
  local coins = cfg and cfg.coinIcons
  local vendor = cfg and cfg.tooltipVendor
  local deRes = cfg and (tostring(cfg.tooltipDE) .. ":" .. tostring(cfg.deBonus))
  local memo = M._mCache and M._mCache.items
  local hit = memo and memo[key]
  local stackN, bags
  if not short then stackN, bags = stackCount(tooltip, itemID) end
  local sig = (short and "short:" or "") .. lineSig() .. ":" .. tostring(stackN) .. (bags and "b" or "") .. ":" .. tostring(cfg and cfg.tooltipTSM) .. (unknown and ":any" or "")
    .. ":" .. paidKind() .. ":" .. tostring(suffix)
  if not (last.lines and last.id == key and last.mode == sig and last.gen == gen
          and last.craft == craft and last.coins == coins and last.vendor == vendor and last.deRes == deRes and last.hit == hit
          and now - last.t < LINES_TTL) then
    last.lines = short and buildShort(itemID, key, unknown) or buildLines(itemID, mode, stackN, bags, key, unknown, suffix)
    if P then P.build = P.build + 1 end
    -- read after the build: that is the metrics entry these lines came from
    memo = M._mCache and M._mCache.items
    last.id, last.mode, last.gen, last.craft, last.coins, last.t = key, sig, gen, craft, coins, now
    last.vendor = vendor
    last.deRes = deRes
    last.hit = memo and memo[key]
  end
  if tooltip == GameTooltip then shortOn = short and #last.lines > 0 end
  if #last.lines == 0 then return end
  replay(tooltip, last.lines)
  tooltip:Show()
end

-- ===== Mini price chart docked to the item tooltip ==========================
-- Settings > "Tooltip chart" picks its timeframe ("7"/"30"/"90"/"all") or "off".
-- A tooltip cannot host textures, so the chart lives in its own small panel
-- glued to the tooltip's bottom edge (top edge near the screen bottom).
local tt   -- the docked panel, built lazily
local follow   -- places the chart while a tooltip skin is loaded, see startFollow
local TT_RANGE_LBL = { ["7"] = "1W", ["30"] = "1M", ["90"] = "3M", all = "ALL" }

local function chartPanel()
  if tt then return tt end
  local T = M.Theme
  tt = CreateFrame("Frame", "MidasTooltipChart", UIParent, "BackdropTemplate")
  tt:SetBackdrop(T.FLAT)
  tt:SetBackdropColor(T.C.bg0[1], T.C.bg0[2], T.C.bg0[3], 0.97)
  tt:SetBackdropBorderColor(T.C.border[1], T.C.border[2], T.C.border[3], 1)
  tt:SetSize(250, 104)
  tt:SetFrameStrata("TOOLTIP")
  tt:EnableMouse(false)
  tt.head = T.Text(tt, T.SIZE.tiny, "muted", T.FONT_MED)
  tt.head:SetPoint("TOPLEFT", 10, -7)
  tt.canvas = CreateFrame("Frame", nil, tt)
  -- EXPLICIT size, no bottom-right anchor: anchor-derived child rects are laid
  -- out lazily, so the very first render saw width 0 and collapsed the chart
  -- into the corner (and the render cache then kept the broken picture)
  tt.canvas:SetPoint("TOPLEFT", 6, -20)
  tt.canvas:SetSize(238, 80)
  -- the size the chart is drawn at (Charts.lua canvasSize): docked to the item
  -- tooltip, the measured size can be a value the modern client keeps from addons
  tt.canvas._w, tt.canvas._h = 238, 80
  tt.canvas._compact = true
  -- no crosshair/read-out on the tooltip chart: SetupHover's OnUpdate keys on
  -- IsMouseOver() (pure geometry, ignores EnableMouse), so pre-marking the
  -- canvas as wired is the one switch that really turns it off
  tt.canvas._hoverWired = true
  tt.canvas:EnableMouse(false)
  GameTooltip:HookScript("OnHide", function()
    if follow and follow:IsShown() then return end   -- the follower takes the chart away
    tt:Hide(); tt._cur = nil
  end)
  return tt
end

-- ===== A tooltip skin that draws a panel of its own (PrettyTooltip) ==========
-- PrettyTooltip keeps the game's tooltip shown but invisible (alpha 0) and
-- draws its own panel in its place, in another size. The chart docks to what
-- the player sees, so with that addon loaded it follows the panel. The addon
-- has no call that hands the panel out; it is known by its build: a child of
-- an unnamed frame under UIParent, pointing back at that frame (panel.host)
-- and carrying a row pool (panel.pool). Not found = no chart, rather than one
-- docked to a frame nobody sees.
local SKIN_ADDON = "PrettyTooltip"
local SKIN_RESCAN = 1              -- seconds between two searches through UIParent
local SKIN_KIDS = 8                -- a panel's holder has one child today; frames with more than this are not looked into
local skinPanels, skinScanAt = {}, nil

local function skinLoaded()
  local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or rawget(_G, "IsAddOnLoaded")
  if not loaded then return false end
  local ok, on = pcall(loaded, SKIN_ADDON)
  return ok and on and true or false
end

local function panelIn(host, ...)
  for i = 1, select("#", ...) do
    local p = select(i, ...)
    if type(p) == "table" and rawget(p, "host") == host and type(rawget(p, "pool")) == "table"
       and not (p.IsForbidden and p:IsForbidden()) then
      return p
    end
  end
end

-- every panel of the skin: one per tooltip it has drawn so far
local function scanSkinPanels()
  skinPanels = {}
  for _, host in ipairs({ UIParent:GetChildren() }) do
    if not (host.IsForbidden and host:IsForbidden()) and not host:GetName() then
      local n = host:GetNumChildren() or 0
      if n >= 1 and n <= SKIN_KIDS then
        local p = panelIn(host, host:GetChildren())
        if p then skinPanels[#skinPanels + 1] = p end
      end
    end
  end
end

local function isSkinPanel(fr)
  for _, p in ipairs(skinPanels) do if p == fr then return true end end
  return false
end

-- Is the panel anchored like the tooltip? The skin replays the tooltip's own
-- anchors on its panel, or hangs the panel on the tooltip itself.
local function anchoredLike(p, tooltip)
  for i = 1, p:GetNumPoints() or 0 do
    local _, rel, relPoint = p:GetPoint(i)
    if rel == tooltip then return true end
    for j = 1, tooltip:GetNumPoints() or 0 do
      local _, tRel, tRelPoint = tooltip:GetPoint(j)
      if rel and rel == tRel and relPoint == tRelPoint then return true end
    end
  end
  return false
end

-- The panel on screen for this tooltip: visible, not a comparison (those hang on
-- another panel) and not a link window (those carry a close button). Several
-- left over: the one anchored like the tooltip; none like it = unknown.
local function pickSkinPanel(tooltip)
  local only, n, like = nil, 0, nil
  for _, p in ipairs(skinPanels) do
    local close = rawget(p, "close")
    -- visible, not just shown: the skin hides the holder, not the panel
    if p:IsVisible() and not (close and close:IsShown()) then
      local _, rel = p:GetPoint(1)
      if not isSkinPanel(rel) then
        only, n = p, n + 1
        if not like and anchoredLike(p, tooltip) then like = p end
      end
    end
  end
  if like then return like, true end
  return (n == 1 and only) or nil, false
end

local function skinPanelFor(tooltip)
  local ok, p, sure = pcall(pickSkinPanel, tooltip)
  if ok and p and sure then return p end
  -- A tooltip gets its panel the first time the skin draws it, so the list
  -- may miss the right one: without a sure match look again, but not on
  -- every frame.
  local now = GetTime()
  if skinScanAt and now - skinScanAt < SKIN_RESCAN then return ok and p or nil end
  skinScanAt = now
  if not pcall(scanSkinPanels) then skinPanels = {} return nil end
  ok, p = pcall(pickSkinPanel, tooltip)
  return ok and p or nil
end

-- What the chart docks to, with its width and bottom edge in the chart's own
-- units: the tooltip, or the skin's panel while the tooltip is invisible.
-- nil = nothing on screen to dock to.
local function skinDock(tooltip)
  local alpha = tooltip:GetAlpha()
  if type(alpha) ~= "number" or alpha > 0 then return tooltip end   -- the tooltip itself is on screen
  local p = skinPanelFor(tooltip)
  if not p then return nil end
  local ratio = p:GetEffectiveScale() / UIParent:GetEffectiveScale()
  return p, p:GetWidth() * ratio, p:GetBottom() * ratio
end

local function chartDock(tooltip, skinned)
  if skinned then
    -- a value the client keeps from addons (combat) ends in an error: no chart
    local ok, dock, w, b = pcall(skinDock, tooltip)
    if not ok or not dock then return nil end
    if dock ~= tooltip then return dock, w, b end
  end
  local w, b = tooltip.GetWidth and tooltip:GetWidth() or 0, tooltip.GetBottom and tooltip:GetBottom()
  -- a width or edge the modern client keeps from addons: standard width, below the tooltip
  if issecretvalue and (issecretvalue(w) or issecretvalue(b)) then w, b = nil, nil end
  return tooltip, w, b
end

-- With the skin loaded the chart is placed by a follower instead of the
-- tooltip's own fill: the skin hides the tooltip and sizes its panel after that
-- fill, and may redraw the panel while the tooltip stays as it is.
local FOLLOW_STEP = 0.05
local showChart

local function dropChart()
  if tt then tt:Hide(); tt._cur = nil end
end

local function stopFollow()
  if follow then follow:Hide(); follow.id, follow.gone = nil, nil end
end

local function tipShown() return GameTooltip:IsShown() and true or false end
local function followDraw() showChart(GameTooltip, follow.id, true) end

-- itemID here and in showChart: an item id or the archive key of a gear variant
local function startFollow(itemID)
  if not follow then
    follow = CreateFrame("Frame")
    follow:Hide()
    follow:SetScript("OnUpdate", function(self, elapsed)
      self.t = (self.t or 0) + (elapsed or 0)
      if self.t < FOLLOW_STEP then return end
      self.t = 0
      -- in combat the client may keep the answer from addons: an error counts as closed
      local okShown, shown = pcall(tipShown)
      if self.gone or not self.id or not (okShown and shown) then
        dropChart(); stopFollow()
        return
      end
      local ok, err = pcall(followDraw)
      if not ok then
        dropChart(); stopFollow()
        if tt then tt._key = nil end   -- no picture: the next fill draws again
        if geterrorhandler then geterrorhandler()(err) end
      end
    end)
    -- The tooltip closing leaves the chart to the next step: the client hides
    -- and refills a tooltip within one frame (auction rows do, several times a
    -- second) and the skin keeps its panel through that, so the chart stays
    -- too. Closed and not filled again by then = gone; the chart leaves one
    -- frame after the tooltip.
    GameTooltip:HookScript("OnHide", function()
      if follow:IsShown() then follow.gone = true; follow.t = FOLLOW_STEP end
    end)
  end
  -- a new item is placed on the next frame, once the skin has drawn it
  if follow.id ~= itemID or not follow:IsShown() then follow.t = FOLLOW_STEP end
  follow.id, follow.gone = itemID, nil
  follow:Show()
end

-- no chart for what the tooltip shows now
local function hidePanel()
  dropChart()
  stopFollow()
end

-- The pointer sweeping over items (the next item within SWEEP_GAP seconds of
-- the one before) draws no chart per item: the chart waits until the pointer
-- has rested on an item for SWEEP_REST seconds.
local SWEEP_GAP, SWEEP_REST = 0.30, 0.15

-- days with a price, counted up to 2 (a chart needs two)
local function chartDays(key)
  local series, days = M.GetSeries(key), 0
  if series then for _ in pairs(series) do days = days + 1; if days >= 2 then break end end end
  return days
end

-- placed = the follower's call (tooltip skin loaded), see startFollow
showChart = function(tooltip, itemID, placed)
  if tooltip ~= GameTooltip or not M.db then return end
  local rng = (M.db.config and M.db.config.tooltipRange) or "30"
  if rng == "off" or not itemID then hidePanel() return end
  if not tipHeld() then hidePanel() return end   -- Settings > Show on key
  -- inside the Midas window the big chart is one click away: the tooltip there
  -- carries the lines, not the chart (the start page asks for it with
  -- M.ShowItemTip(key, true): its tiles carry no chart)
  local owner = tooltip.GetOwner and tooltip:GetOwner()
  if owner and M.frame and owner == M.frame and not M.tipFull then hidePanel() return end
  local key = tostring(itemID)
  if chartDays(key) < 2 then
    -- a variant with its last price only: the chart of the item, named as such
    key = M.BaseID and tostring(M.BaseID(key)) or key
    if key == tostring(itemID) or chartDays(key) < 2 then hidePanel() return end
  end
  local skinned = skinLoaded()
  if skinned and not placed then startFollow(itemID) return end

  local f = chartPanel()
  local now = GetTime()
  local newHover = f._cur ~= key
  local sweeping = newHover and now - (f._ht or -9) < SWEEP_GAP
  if newHover then f._cur, f._ht = key, now end
  if (f._key ~= key or f._rng ~= rng) and f._force ~= key and (sweeping or f._wait == key) then
    f:Hide()
    if f._wait ~= key then
      f._wait = key
      local tok = (f._tok or 0) + 1
      f._tok = tok
      C_Timer.After(SWEEP_REST, function()
        if f._tok ~= tok then return end
        f._wait = nil
        -- not for a tooltip that closed and shows something else by now
        if f._cur == key and GameTooltip:IsShown() and not (follow and follow.gone) then
          f._force = key
          showChart(GameTooltip, itemID)
        end
      end)
    end
    return
  end
  f._force = nil
  if f._wait then f._wait = nil; f._tok = (f._tok or 0) + 1 end
  -- match the tooltip's width (it has laid out by post-call time); a width
  -- change invalidates the render cache so the plot fills the new frame
  local dock, w, b = chartDock(tooltip, skinned)
  -- the tooltip is invisible and its stand-in not (yet) on screen
  if not dock then f:Hide() return end
  -- follow the tooltip's full width (some tooltips run wide); 600 is only a
  -- safety cap against freak addon tooltips
  w = (w and w >= 120) and math.min(600, math.max(220, math.floor(w + 0.5))) or 250
  f:ClearAllPoints()
  if b and b < 118 then
    f:SetPoint("BOTTOMLEFT", dock, "TOPLEFT", 0, 2)
  else
    f:SetPoint("TOPLEFT", dock, "BOTTOMLEFT", 0, -2)
  end
  -- re-render only when the item, the timeframe, the data generation (own
  -- scans, sync merges, trades) or what the chart draws changed
  local gen = table.concat({ M._analysisGen or 0, tostring(M.chartFair ~= false), tostring(M.chartMA and true or false),
    M.FairHalflife and M.FairHalflife() or 7 }, ":")
  local dirty = f._key ~= key or f._rng ~= rng or f._w2 ~= w
  local recent = f._key == key and f._rng == rng and now - (f._rt or 0) < 1
  -- a width that flips back to the one before (the tooltip rebuilding itself
  -- several times a second) keeps the picture instead of redrawing each time
  if dirty and recent and f._w2 ~= w and w == f._wPrev then dirty = false end
  -- new data for the item on screen (sync merges trickle in): once a second
  if not dirty and f._gen ~= gen and not recent then dirty = true end
  if dirty then
    if f._w2 ~= w then
      f._wPrev = f._w2; f._w2 = w; f:SetWidth(w); f.canvas:SetSize(w - 12, 80)
      f.canvas._w, f.canvas._h = w - 12, 80
    end
    f._key, f._rng, f._gen, f._rt = key, rng, gen, now
    f.head:SetText("MIDAS  \194\183  PRICE  \194\183  " .. (TT_RANGE_LBL[rng] or rng)
      .. (anySuffix(key) and "  \194\183  ANY SUFFIX" or ""))
    f.canvas._rangeOverride = rng
    M.RenderAllTime(f.canvas, key)
    f.canvas:EnableMouse(false)   -- belt and braces; _hoverWired skips SetupHover
    if P then P.chart = P.chart + 1 end
  end
  f:Show()
end

-- one item tooltip (re)built by the client; counted and timed for "/midas perf"
local clock = rawget(_G, "debugprofilestop")
local function onItem(tooltip, id, link)
  local t0 = clock and clock()
  local key, unknown, suffix
  if id then
    key, unknown, suffix = tipKeyOf(tooltip, id, link)
    annotate(tooltip, id, key, unknown, suffix)
  end
  showChart(tooltip, key)
  if P then
    P.tip = P.tip + 1
    if t0 then P.tipMs = P.tipMs + (clock() - t0) end
  end
end

-- The hover tooltip and the window an item link clicked in chat opens
-- (ItemRefTooltip). The clicked one gets the lines only: the chart panel is
-- docked to the hover tooltip (showChart) and both can be open at once.
local itemRef = rawget(_G, "ItemRefTooltip")

-- Settings > "Mob value" (opt-in, config.tooltipMob): the value of a kill on
-- the tooltip of a creature you can attack, from the loot of your own kills
-- (Mobs.lua M.MobTipRows). Follows "Show on key" like the item lines.
local function onUnit(tooltip, data)
  if tooltip ~= GameTooltip or not M.db or not (M.MobsOn and M.MobsOn()) then return end
  if not tipHeld() or hasMidas(tooltip) then return end
  local unit
  if tooltip.GetUnit then unit = select(2, tooltip:GetUnit()) end
  local guid = unit and UnitGUID and UnitGUID(unit) or (data and data.guid)
  if issecretvalue and issecretvalue(guid) then return end   -- modern client: restricted in combat
  local npc = M.MobID(guid)
  if not npc then return end
  if unit and UnitCanAttack and not UnitCanAttack("player", unit) then return end
  local rows = M.MobTipRows(npc)
  if not rows then return end
  for i = 1, #rows do
    local row = rows[i]
    if row[1] == "double" then tooltip:AddDoubleLine(unpack(row, 2))
    else tooltip:AddLine(unpack(row, 2)) end
  end
  tooltip:Show()
end

do
  local hooked = false
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType
     and Enum.TooltipDataType.Unit then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip, data)
      pcall(onUnit, tooltip, data)
    end)
    hooked = true
  end
  if not hooked and GameTooltip.HookScript then
    GameTooltip:HookScript("OnTooltipSetUnit", function(self) pcall(onUnit, self) end)
  end
end

local ok = false
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
    if not data or (tooltip ~= GameTooltip and (not itemRef or tooltip ~= itemRef)) then return end
    if issecretvalue and issecretvalue(data.id) then return end   -- modern client: restricted in combat
    local link = data.hyperlink
    if issecretvalue and issecretvalue(link) then link = nil end
    onItem(tooltip, data.id, link)
  end)
  ok = true
end
if not ok then
  local function onSetItem(self)
    if self.GetItem then
      local _, link = self:GetItem()
      local id = link and tonumber(link:match("item:(%d+)"))
      onItem(self, id, link)
    end
  end
  if GameTooltip.HookScript then GameTooltip:HookScript("OnTooltipSetItem", onSetItem) end
  if itemRef and itemRef.HookScript then itemRef:HookScript("OnTooltipSetItem", onSetItem) end
end

-- Settings > Show on key: pressing or letting go of the key redraws the open
-- hover tooltip, so the lines come and go with the key and not with the next
-- item. The tooltip is filled again from its source (the client's own refresh,
-- else the owner's); a tooltip that offers neither gets the lines added on the
-- press and keeps them until it closes.
local function tipItem(tooltip)
  if not tooltip.GetItem then return nil end
  local _, link = tooltip:GetItem()
  return link and tonumber(tostring(link):match("item:(%d+)")) or nil
end

local function refill(tooltip)
  if tooltip.RefreshData then tooltip:RefreshData() return end
  local owner = tooltip.GetOwner and tooltip:GetOwner()
  if not owner then return end
  if owner.UpdateTooltip then owner:UpdateTooltip(tooltip) return end
  -- the owner's own hover script; never for a protected frame or in combat
  local inCombat = rawget(_G, "InCombatLockdown")
  if (inCombat and inCombat()) or (owner.IsProtected and owner:IsProtected()) then return end
  local enter = owner.GetScript and owner:GetScript("OnEnter")
  if enter then enter(owner) end
end

local function onTipKey(key)
  -- the key of "Show on key" or the one the stack price waits for
  local k, sk = tipKey(), stackKey()
  if type(key) ~= "string" then return end
  if not ((k and key:find(k, 1, true)) or (sk and key:find(sk, 1, true))) then return end
  local tooltip = GameTooltip
  if not (tooltip.IsShown and tooltip:IsShown()) or not M.db then return end
  local id = tipItem(tooltip)
  if not id then return end
  refill(tooltip)
  if tipHeld() then
    if tipItem(tooltip) == id then onItem(tooltip, id) end   -- no-op when the refill wrote the lines
  else
    hidePanel()
  end
end

if CreateFrame then
  local keys = CreateFrame("Frame")
  keys:RegisterEvent("MODIFIER_STATE_CHANGED")
  keys:SetScript("OnEvent", function(_, _, key)
    -- in combat the client may keep tooltip values from addons: then nothing moves
    pcall(onTipKey, key)
  end)
end

-- "/midas ttchart": self-test. Renders the panel mid-screen for the first
-- scanned item and prints why it would not show on hover - separates a
-- renderer problem from a hover-context one without scriptErrors.
function M.TooltipChartTest()
  if not M.db then M.Print("tooltip chart: no DB yet") return end
  local rng = (M.db.config and M.db.config.tooltipRange) or "30"
  M.Print("tooltip chart: timeframe = " .. tostring(rng))
  if rng == "off" then M.Print("tooltip chart: set to OFF in Settings - nothing will show on hover") return end
  local key
  local store = M.db.realms and M.db.realms[M.RealmKey()]
  if store then
    for k, it in pairs(store) do
      local days = 0
      for _ in pairs(it) do days = days + 1; if days >= 2 then break end end
      if days >= 2 then key = k; break end
    end
  end
  if not key then M.Print("tooltip chart: no item with 2+ scan days on this realm - scan first") return end
  local f = chartPanel()
  if not f then M.Print("tooltip chart: panel build FAILED") return end
  f._key = nil
  f:ClearAllPoints()
  f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  f._w2 = 300; f:SetWidth(300); f.canvas:SetSize(288, 80)
  f.head:SetText("MIDAS  \194\183  SELF-TEST  \194\183  " .. (TT_RANGE_LBL[rng] or rng))
  f.canvas._rangeOverride = rng
  local ok2, err2 = pcall(M.RenderAllTime, f.canvas, key)
  if not ok2 then M.Print("tooltip chart: render ERROR: " .. tostring(err2)) return end
  f.canvas:EnableMouse(false)
  f:Show()
  M.Print("tooltip chart: shown mid-screen for item " .. tostring(key) .. " (hides in 5 s). If you can see it, the renderer is fine and only the hover context matters.")
  C_Timer.After(5, function() f:Hide(); f._key = nil end)
end
M.RegisterSlash("ttchart", function(rest)
  if rest ~= "" then return false end
  if M.TooltipChartTest then M.TooltipChartTest() end
end, nil, { owner = "ui" })
