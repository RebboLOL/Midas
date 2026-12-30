-- Midas – Kit: the drawing helpers the tabs share - text cells, the item
-- tooltip and item menu on a row, the jump to the chart, the timeframe switch,
-- the detail card with its mini chart and stats, item-row wiring. UI.lua and
-- the module tabs (LedgerTab.lua) take them from M.Kit. Nothing here reads the
-- window at load time: M.frame, M.panels, M.TAB and the chart range are looked
-- up when a helper runs.
local ADDON, M = ...
M = M.__midas; if not M then return end
local T = M.Theme
local C = T.C
local K = {}
M.Kit = K

-- small helpers --------------------------------------------------------------
local function cell(parent, x, y, w, just, size, colorKey, variant)
  local fs = T.Text(parent, size or T.SIZE.body, colorKey, variant)
  fs:SetPoint("TOPLEFT", x, y); fs:SetWidth(w); fs:SetJustifyH(just or "LEFT")
  if just and just ~= "LEFT" then T.FitFigure(fs) end
  return fs
end

local function colorize(fs, rgb) fs:SetTextColor(rgb[1], rgb[2], rgb[3]) end

-- faint vertical separator (replaces hard internal borders)
-- Extra vertical room the content panel has gained over the 980x560 baseline
-- window (panel = 426px there). Tabs use it to grow their charts and show more
-- list rows when the window is resized taller, instead of leaving empty space.
local function extraH(panel)
  local h = panel and panel:GetHeight()
  return math.max(0, math.floor((h or 426) - 426))
end

-- How many rows of rowH fit into the panel below `used` px of fixed content.
-- Unlike baseline+extra math this also uses the base layout's built-in slack.
-- Falls back to the 426px baseline before the first layout pass.
local function availRows(panel, used, rowH, minRows)
  local h = panel and panel:GetHeight()
  if not h or h < 100 then h = 426 end
  local n = math.floor((h - used) / rowH)
  if n < minRows then n = minRows end
  return n
end

local function vline(parent, x)
  local t = parent:CreateTexture(nil, "ARTWORK")
  t:SetColorTexture(C.border[1], C.border[2], C.border[3], 0.6)
  t:SetWidth(1); t:SetPoint("TOPLEFT", x, 0); t:SetPoint("BOTTOMLEFT", x, 0)
  return t
end

-- Show the real item tooltip just outside the window, with the Midas lines as
-- everywhere else. `full` adds the price chart (the start page's tiles and
-- short rows show none). Tooltip.lua reads M.tipFull.
-- An item you saw at a neutral auction house gets that price as one more line.
local function ShowItemTip(key, full)
  local id = M.BaseID and M.BaseID(key)
  if not id or not M.frame then GameTooltip:Hide(); return end
  GameTooltip:SetOwner(M.frame, "ANCHOR_NONE")
  M.tipFull = full and true or nil
  M.tipItemKey = key      -- a gear row knows its variant (Tooltip.lua)
  GameTooltip:ClearAllPoints()
  if (M.frame:GetRight() or 0) + 300 > GetScreenWidth() then
    GameTooltip:SetPoint("TOPRIGHT", M.frame, "TOPLEFT", -6, -2)
  else
    GameTooltip:SetPoint("TOPLEFT", M.frame, "TOPRIGHT", 6, -2)
  end
  -- a gear key asks for its variant (Data.lua M.ItemTipLink): the stats of
  -- "of the Eagle" instead of the bare item
  if M.SetTipItem then M.SetTipItem(GameTooltip, key) else GameTooltip:SetHyperlink("item:" .. id) end
  local nCur, nTs
  if M.NeutralPrice then nCur, nTs = M.NeutralPrice(key) end
  if nCur then
    local n = C.neutral
    GameTooltip:AddDoubleLine("Neutral AH", M.MoneyPlain(nCur) .. "  \194\183  " .. M.NeutralAge(nTs):gsub("d$", "d ago"),
      n[1], n[2], n[3], C.text[1], C.text[2], C.text[3])
  end
  GameTooltip:Show()
end
M.ShowItemTip = ShowItemTip
local function HideTip() M.tipFull, M.tipItemKey = nil, nil; GameTooltip:Hide() end
M.HideTip = HideTip

-- Right-click on an item row: the item menu with every page Midas has for it
-- (Nav.lua). Returns true when it handled the click.
local function ItemMenuClick(mouse, key)
  if mouse ~= "RightButton" or not key then return false end
  -- a click shortcut on the right button goes first (Settings > Interface)
  if (M.ModPostDown and M.ModPostDown(mouse)) or (M.ModSearchDown and M.ModSearchDown(mouse)) then return false end
  HideTip()
  if M.ItemMenu then M.ItemMenu(key) end
  return true
end

-- the one jump to another tab's page (Nav.lua M.Go leaves a Back pill)
local function GoChart(key)
  if not key then return end
  if M.Go then M.Go("chart", key) else M.SetChartKey(key); M.SelectTab(M.TAB.Charts) end
end

-- ===== Chart timeframe switch (1D / 1W / 1M / 3M / All) ===================
-- one segment per host; every copy follows M.SetChartRange (UI.lua)
local function makeRangeSeg(parent)
  local seg = T.Segment(parent, {
    { key = "1",   label = "1D" },
    { key = "7",   label = "1W" },
    { key = "30",  label = "1M" },
    { key = "90",  label = "3M" },
    { key = "all", label = "All" },
  }, M.SetChartRange)
  seg:Select((M.db and M.db.config and M.db.config.chartRange) or "all")
  M.rangeSegs[#M.rangeSegs + 1] = seg
  if T.HelpTip then
    T.HelpTip(seg.frame, "Chart timeframe", {
      "How far back the big charts look: the last day, week, month, three months, or everything recorded. One setting for all big charts; the small preview cards have their own timeframe in Settings.",
      "1D shows every scan of the last 24 hours. Charts without per-scan points (holdings, a single character) show yesterday against today." })
  end
  return seg
end

-- ===== Reusable detail card (mini chart + stats), borderless ================
local function CreateChartCard(parent, x0, w, h, opts)
  local card = CreateFrame("Frame", nil, parent)
  -- fully elastic: pinned between the table's right edge (x0) and the parent's
  -- bottom-right corner, so a wider/taller window all goes into the preview
  -- chart instead of a dead gap (w/h kept for call compatibility; at the
  -- 980x560 baseline the size works out to exactly the old w x h)
  card:SetPoint("TOPLEFT", x0, 0); card:SetPoint("BOTTOMRIGHT", 0, 0)
  local obj = { frame = card }

  local title = T.Text(card, T.SIZE.h2 + 1, "text", T.FONT_SEMI)
  title:SetPoint("TOPLEFT", 10, -12); title:SetPoint("TOPRIGHT", -26, -12)
  title:SetJustifyH("LEFT"); title:SetText("Hover an item for details")
  obj.title = title

  -- "?" methodology help so the price basis is transparent, on every detail card
  local help = CreateFrame("Button", nil, card)
  help:SetSize(16, 16); help:SetPoint("TOPRIGHT", -6, -11)
  local hq = help:CreateFontString(nil, "OVERLAY")
  T.RegFont(hq, T.FONT_MED, T.SIZE.body); hq:SetPoint("CENTER"); hq:SetText("?")
  hq:SetTextColor(T.Unpack(C.muted))
  help:SetScript("OnEnter", function() hq:SetTextColor(T.Unpack(C.accent)) end)
  help:SetScript("OnLeave", function() hq:SetTextColor(T.Unpack(C.muted)) end)
  if T.HelpTip then
    -- method text comes from the shared source (Theme.T.HELP) + one line about
    -- what the card-specific numbers mean
    local L = {}
    for _, ln in ipairs(T.HELP.fair[2]) do L[#L + 1] = ln end
    L[#L + 1] = ""
    L[#L + 1] = "The % next to Fair is its estimated sell chance; the odds after 'vs fair' are the chance at the CURRENT price. Quick-sell: at/just below the current floor - near-certain, less margin."
    T.HelpTip(help, "How Midas prices", L)
  end

  local cat = T.Text(card, T.SIZE.small, "sub"); cat:SetJustifyH("LEFT")
  cat:SetPoint("TOPLEFT", 10, -30); cat:SetPoint("TOPRIGHT", -8, -30); cat:SetText("")
  obj.cat = cat

  local canvas = CreateFrame("Frame", nil, card) -- transparent plot (Scalable: line on dark bg)
  -- elastic height: the preview chart absorbs the card's extra room; 142px at
  -- the bottom stay reserved for the bottom-anchored stat block + hint
  canvas:SetPoint("TOPLEFT", 8, -48); canvas:SetPoint("BOTTOMRIGHT", -8, 142)
  canvas._compact = true   -- small preview: hover shows ONE compact read-out, not per-series boxes
  obj.canvas = canvas

  -- Watchlist and Trades cards (opts.craft): the preview chart draws the mint
  -- Crafted line too, behind the header's "Crafted" toggle (config.watchCraft)
  if opts and opts.craft then canvas._craft = true end

  obj.stats = {}
  for i = 1, 5 do
    local y = 118 - (i - 1) * 22          -- bottom-anchored under the elastic chart
    local lbl = T.Text(card, T.SIZE.body, "sub")
    lbl:SetPoint("BOTTOMLEFT", 12, y)
    local val = T.Text(card, T.SIZE.body, "text", T.FONT_MED)
    val:SetPoint("BOTTOMRIGHT", -12, y); val:SetJustifyH("RIGHT")
    obj.stats[i] = { lbl = lbl, val = val }
  end

  local hint = T.Text(card, T.SIZE.small, "muted")
  hint:SetPoint("BOTTOMLEFT", 10, 8); hint:SetPoint("BOTTOMRIGHT", -8, 8)
  hint:SetJustifyH("LEFT"); hint:SetText("Hover: preview   \194\183   Click: full chart")
  obj.hint = hint
  -- the hovered item's pages as chips in place of the hint (Nav.lua); what
  -- does not fit the card stays in the right-click menu
  if M.LinkBar then
    obj.links = M.LinkBar(card, { short = true })
    obj.links:SetPoint("BOTTOMLEFT", 10, 5)
    obj.links:Hide()
  end
  M.detailCards = M.detailCards or {}
  M.detailCards[#M.detailCards + 1] = obj
  return obj
end

local function setStat(obj, i, label, value, rgb)
  local st = obj.stats[i]
  st.lbl:SetText(label)
  st.val:SetText(value)
  if rgb then colorize(st.val, rgb) else colorize(st.val, C.text) end
  -- the label ends before the value (cut, never under it at large text sizes)
  local cw = obj.frame:GetWidth() or 0
  if cw > 0 then
    st.lbl:SetJustifyH("LEFT")
    st.lbl:SetWidth(math.max(40, cw - 24 - (st.val:GetStringWidth() or 0) - 4))
  end
end

-- Re-fills only when the item OR the data generation changed: a scan, sync,
-- trade mail or the Fair slider bumps M._analysisGen, so the card follows the
-- table rows next to it instead of keeping the numbers of its first fill.
local function cardLinks(obj, key)
  if not obj.links then return end
  if key then
    local w = obj.frame:GetWidth() or 0
    if w < 120 then w = 240 end
    obj.links:SetItem(key, w - 20)
  else
    obj.links:SetItem(nil)
  end
  if obj.hint then obj.hint:SetShown(not obj.links:IsShown()) end
end

function M.FillChartCard(obj, key)
  if not obj then return end
  local gen = M._analysisGen or 0
  if obj.shownKey == key and obj.shownGen == gen then return end
  obj.shownKey, obj.shownGen = key, gen
  cardLinks(obj, key)
  if not key then
    obj.title:SetText("No data"); colorize(obj.title, C.sub); obj.cat:SetText("")
    for i = 1, 5 do obj.stats[i].lbl:SetText(""); obj.stats[i].lbl:SetWidth(0); obj.stats[i].val:SetText("") end
    if M.RenderItemChart then M.RenderItemChart(obj.canvas, nil) end
    return
  end
  local qc = M.ItemQualityColor(key)
  obj.title:SetText(M.ItemName(key)); obj.title:SetTextColor(qc.r, qc.g, qc.b)
  obj.cat:SetText(M.ItemCategory(key)); colorize(obj.cat, C.sub)
  local series = M.GetSeries(key)
  local m = series and M.Metrics(series, key)
  if not m then
    for i = 1, 5 do obj.stats[i].lbl:SetText(""); obj.stats[i].lbl:SetWidth(0); obj.stats[i].val:SetText("") end
    obj.stats[1].lbl:SetText("No price data on this realm yet"); colorize(obj.stats[1].lbl, C.muted)
    if M.RenderItemChart then M.RenderItemChart(obj.canvas, nil) end
    return
  end
  local cur = m.cur
  local delta = m.delta
  obj.cat:SetText(M.ItemCategory(key) .. "   \194\183   " .. m.days .. " days"); colorize(obj.cat, C.sub)
  local sells = m.liqLabel or "?"
  if m.speed then sells = M.PerDay(m.speed) .. " \194\183 " .. (m.liqLabel or "?") end
  local gone = M.NotListed and M.NotListed(m)
  if gone then
    setStat(obj, 1, "Last seen", M.MoneyPlain(cur) .. "  \194\183  " .. M.DayLabel(M.SeenDay(m)), C.muted)
  else
    setStat(obj, 1, "Current", M.MoneyPlain(cur))
  end
  -- Fair carries its calibrated sell chance; oversupplied = even the trimmed
  -- market level stays below the target odds (post less, don't price lower)
  local fairLbl = "Fair"
  if m.oddsAtFair then fairLbl = string.format("Fair (~%.0f%% odds)", m.oddsAtFair * 100) end
  if m.fairCapped then fairLbl = fairLbl .. " \194\183 oversupplied" end
  setStat(obj, 2, fairLbl, M.MoneyPlain(m.fair))
  local drgb = C[M.DeltaColor and M.DeltaColor(delta) or "sub"] or C.sub
  local vsTxt = string.format("%+.0f%%", delta * 100)
  if m.odds then vsTxt = string.format("%+.0f%%  \194\183  ~%.0f%% odds", delta * 100, m.odds * 100) end
  if gone then
    vsTxt, drgb = "not listed in the newest scan", C.muted
    if M.VariantUnread and M.VariantUnread(key) then vsTxt = "suffixes not in the newest scan" end
  end
  setStat(obj, 3, "vs fair", vsTxt, drgb)
  setStat(obj, 4, "Sells", sells)
  setStat(obj, 5, "Quick-sell", M.MoneyPlain(m.quick))
  if M.RenderItemChart then M.RenderItemChart(obj.canvas, key) end
end

-- ===== Shared item-row helpers ==============================================
-- (the Start tab itself lives in Home.lua)
local function wireItemBtn(b)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetScript("OnEnter", function() if b.key then ShowItemTip(b.key) end end)
  b:SetScript("OnLeave", HideTip)
  b:SetScript("OnClick", function(_, mouse)
    if not b.key then return end
    if M.ModPostDown(mouse) then M.PostItemStats(b.key); return end
    if M.ModSearchDown(mouse) then M.ItemShiftAction(b.key); return end
    if mouse == "RightButton" then
      -- the item menu, as on every page (it adds to and removes from the watchlist)
      HideTip()
      if M.ItemMenu then M.ItemMenu(b.key) end
    else
      GoChart(b.key)
    end
  end)
end

local function setItemName(fs, key, fallbackText)
  if key then
    fs:SetText(M.ItemName(key))
    local qc = M.ItemQualityColor(key); fs:SetTextColor(qc.r, qc.g, qc.b)
  else
    fs:SetText(fallbackText or ""); colorize(fs, C.text)
  end
end

-- ===== The kit ===============================================================
K.cell, K.colorize, K.extraH, K.availRows, K.vline = cell, colorize, extraH, availRows, vline
K.ShowItemTip, K.HideTip, K.ItemMenuClick, K.GoChart = ShowItemTip, HideTip, ItemMenuClick, GoChart
K.makeRangeSeg, K.CreateChartCard, K.setStat, K.cardLinks = makeRangeSeg, CreateChartCard, setStat, cardLinks
K.wireItemBtn, K.setItemName = wireItemBtn, setItemName
