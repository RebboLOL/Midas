-- Midas – Ledger tab: every gold and item flow of Ledger.lua as one Sankey
-- (Sankey.lua draws it). The built-in module "ledger" brings the tab itself
-- through the tab registry (Modules.lua): its place 5 in the bar, its footer
-- hint, the way back of the Back pill, and the character list that closes on
-- every tab switch. Without this file the window has no Ledger tab; Ledger.lua
-- books on, and /midas ledger prints as before.
local ADDON, M = ...
M = M.__midas; if not M then return end
-- the tab registry and the kit come with the window files (a /reload into a
-- new version may lack them): no window, no tab
if not (M.RegisterTab and M.Kit and M.ModuleHandle and M.TAB) then return end
local T, C, K = M.Theme, M.Theme.C, M.Kit
local cell, colorize, ShowItemTip, HideTip, ItemMenuClick, GoChart, makeRangeSeg =
  K.cell, K.colorize, K.ShowItemTip, K.HideTip, K.ItemMenuClick, K.GoChart, K.makeRangeSeg

M.ModuleHandle("ledger", { name = "Ledger", builtin = true })

-- ===== Ledger tab: every gold and item flow as one Sankey ====================
-- Ledger.lua records the flows and builds the model, Sankey.lua draws it. The
-- diagram fills the left, the flows table the right; clicking a band, a node
-- or a row lists that flow's items (or its breakdown) in the table.
local LG_TABLE_W, LG_ROWH = 300, 18

local function ledgerQuery()
  local cfg = (M.db and M.db.config) or {}
  local days = M.ChartRangeDays and M.ChartRangeDays()
  local today = M.GetScanDay()
  return { realm = M.RealmKey(), char = cfg.ledgerChar,
           fromDay = days and (today - days + 1) or nil, toDay = today }
end

-- the side total a row's share is measured against
local SHARE_BASE = { gin = "goldIn", sale = "goldIn", gout = "goldOut", buy = "goldOut",
                     iin = "goodsIn", iout = "goodsOut" }

local function ledgerTitle(hit)
  if hit.node then return hit.node.label or "?" end
  local l = hit.link
  -- the title lands in GameTooltip, whose game font has no arrow glyphs: use a guillemet
  return (l and l.label) or (((hit.from and hit.from.label) or "?") .. "  \194\187  " .. ((hit.to and hit.to.label) or "?"))
end

function M.BuildLedger(panel)
  local lg = { rows = {}, popBtns = {}, panel = panel }
  M.ledgerUI = lg

  -- character filter: a button with a small pick list (account-wide by default)
  local charBtn = T.Button(panel, "All characters", 180, 22)
  charBtn:SetPoint("TOPLEFT", 0, -2)
  lg.charBtn = charBtn
  local pop = T.Surface(panel, "bg1", "borderlt")
  pop:SetFrameStrata("DIALOG")
  pop:SetPoint("TOPLEFT", charBtn, "BOTTOMLEFT", 0, -2)
  pop:SetSize(180, 24)
  pop:Hide()
  lg.pop = pop
  local function pick(ck)
    if M.db and M.db.config then M.db.config.ledgerChar = ck end
    pop:Hide()
    lg.focus = nil
    M.RefreshLedger()
  end
  charBtn:SetScript("OnClick", function()
    if pop:IsShown() then pop:Hide(); return end
    local list = { { key = nil, name = "All characters" } }
    for _, c in ipairs((M.LedgerChars and M.LedgerChars(M.RealmKey())) or {}) do list[#list + 1] = c end
    local cur = M.db and M.db.config and M.db.config.ledgerChar
    for i, e in ipairs(list) do
      local b = lg.popBtns[i]
      if not b then
        b = CreateFrame("Button", nil, pop)
        b:SetSize(176, 18); b:SetPoint("TOPLEFT", 2, -2 - (i - 1) * 18)
        local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.06)
        b.fs = cell(b, 6, -3, 166, "LEFT", T.SIZE.body)
        lg.popBtns[i] = b
      end
      b.fs:SetText(e.name)
      colorize(b.fs, (cur == e.key) and C.accent or C.text)
      b:SetScript("OnClick", function() pick(e.key) end)
      b:Show()
    end
    for i = #list + 1, #lg.popBtns do lg.popBtns[i]:Hide() end
    pop:SetHeight(#list * 18 + 4)
    pop:Show()
  end)

  -- recording switch right where the numbers are (the same setting as
  -- Settings > "Record ledger"); off stops new bookings, the history stays
  local recCb = T.Checkbox(panel, "Record ledger", function(on)
    if M.db and M.db.config then M.db.config.ledgerOff = (not on) and true or nil end
    M.RefreshLedger()
  end)
  recCb:SetPoint("LEFT", charBtn, "RIGHT", 16, 0)
  lg.recCb = recCb
  if T.HelpTip then
    T.HelpTip(recCb, "Record ledger (beta)", {
      "On: every gold and item flow is booked for this tab. Off: nothing new is booked; what is already recorded stays.",
      "The same switch sits in Settings." })
  end
  local beta = T.Surface(panel, "bg0", "accent")
  beta:SetSize(44, 18)
  beta:SetPoint("LEFT", recCb, "RIGHT", 16, 0)
  local betaTx = T.Text(beta, T.SIZE.tiny, "accent", T.FONT_SEMI)
  betaTx:SetPoint("CENTER", 0, 0); betaTx:SetText("BETA")
  local betaNote = T.Text(panel, T.SIZE.small, "muted")
  betaNote:SetPoint("LEFT", beta, "RIGHT", 8, 0)
  betaNote:SetText("bookings are still being tuned \226\128\148 feedback welcome on the Discord")

  local rangeSeg = makeRangeSeg(panel)
  rangeSeg.frame:SetPoint("TOPRIGHT", 0, -1)
  -- the note ends before the range switch (cut at large text sizes; the
  -- width follows in RefreshLedger, once both are laid out)
  betaNote:SetJustifyH("LEFT")
  lg.betaNote, lg.rangeSegFrame = betaNote, rangeSeg.frame

  -- summary strip
  local function stat(x, w, label, tip)
    local lbl = T.Text(panel, T.SIZE.tiny, "muted", T.FONT_MED)
    lbl:SetPoint("TOPLEFT", x, -34); lbl:SetWidth(w); lbl:SetText(label)
    local val = T.Text(panel, T.SIZE.h2 + 2, "text", T.FONT_SEMI)
    val:SetPoint("TOPLEFT", x, -47); val:SetWidth(w)
    T.Dense(lbl, val)
    if tip and T.HelpTip then
      local hb = CreateFrame("Button", nil, panel)
      hb:SetPoint("TOPLEFT", x, -34); hb:SetSize(w, 32)
      T.HelpTip(hb, label, tip)
    end
    return val
  end
  lg.sIn = stat(0, 120, "GOLD IN",
    { "Every copper that reached your bags in the timeframe: loot, quests, sales, mail and trades.",
      "Gold counts the moment it lands in your bags - a sale still waiting in the mailbox is not in yet." })
  lg.sOut = stat(128, 120, "GOLD OUT",
    { "Every copper that left: repairs, flights, training, AH deposits and cuts, postage, purchases." })
  lg.sNet = stat(256, 120, "NET GOLD", { "Gold in minus gold out - the change of the gold you carry." })
  lg.sGin = stat(384, 120, "GOODS IN",
    { "Items that joined your stock (looted, gathered, crafted, quest rewards, bought), valued at Fair when they arrived." })
  lg.sGout = stat(512, 120, "GOODS OUT",
    { "Items that left your stock (sold, consumed, used in crafting, destroyed, given away). Sales count at the gold they brought in." })
  lg.sUna = stat(640, 110, "UNMATCHED",
    { "Share of gold moves Midas could not tie to a cause (booked as Other income / Other spending).",
      "Low single digits are normal - quest NPCs and addons that bypass the usual calls leave a little behind." })
  lg.sSince = stat(760, 180, "RECORDING SINCE",
    { "The ledger starts with this version - loot, quests and repairs before it were never recorded anywhere." })

  -- the diagram
  local canvas = CreateFrame("Frame", nil, panel)
  canvas:SetPoint("TOPLEFT", 0, -80)
  canvas:SetPoint("BOTTOMRIGHT", -(LG_TABLE_W + 18), 0)
  lg.canvas = canvas

  -- the flows table
  local tbl = CreateFrame("Frame", nil, panel)
  tbl:SetPoint("TOPRIGHT", 0, -80); tbl:SetPoint("BOTTOMRIGHT", 0, 0); tbl:SetWidth(LG_TABLE_W)
  lg.tbl = tbl
  local sep = tbl:CreateTexture(nil, "ARTWORK")
  sep:SetColorTexture(C.border[1], C.border[2], C.border[3], 0.6)
  sep:SetPoint("TOPLEFT", -9, 0); sep:SetPoint("BOTTOMLEFT", -9, 0); sep:SetWidth(1)
  lg.tHead = cell(tbl, 0, -2, 296, "LEFT", T.SIZE.small, "text", T.FONT_SEMI)
  local back = CreateFrame("Button", nil, tbl)
  back:SetAllPoints(lg.tHead)
  back:SetScript("OnClick", function() if lg.focus then lg.focus = nil; M.RefreshLedger() end end)
  lg.h1 = cell(tbl, 0, -22, 160, "LEFT", T.SIZE.tiny, "muted", T.FONT_MED)
  lg.h2 = cell(tbl, 164, -22, 84, "RIGHT", T.SIZE.tiny, "muted", T.FONT_MED)
  lg.h3 = cell(tbl, 252, -22, 44, "RIGHT", T.SIZE.tiny, "muted", T.FONT_MED)
  local scroll = CreateFrame("ScrollFrame", "MidasLedgerScroll", tbl, "FauxScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 0, -38); scroll:SetPoint("BOTTOMRIGHT", -2, 0)
  local function wheel(_, delta)
    local sb = _G["MidasLedgerScrollScrollBar"]
    if sb then sb:SetValue(sb:GetValue() - delta * LG_ROWH * 2) end
  end
  scroll:EnableMouseWheel(true); scroll:SetScript("OnMouseWheel", wheel)
  scroll:SetScript("OnVerticalScroll", function(self, offset)
    FauxScrollFrame_OnVerticalScroll(self, offset, LG_ROWH, lg.FillTable)
  end)
  T.StyleScrollbar("MidasLedgerScroll")
  lg.scroll = scroll

  local function mkRow(r)
    local btn = CreateFrame("Button", nil, tbl)
    btn:SetSize(282, LG_ROWH); btn:SetPoint("TOPLEFT", 0, -38 - (r - 1) * LG_ROWH)
    local zb = btn:CreateTexture(nil, "BACKGROUND"); zb:SetAllPoints(); zb:SetColorTexture(1, 1, 1, T.LOOK.zebra); zb:Hide(); btn.zb = zb
    local hl = btn:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.05)
    btn.c1 = cell(btn, 2, -3, 158, "LEFT", T.SIZE.body)
    btn.c2 = cell(btn, 164, -3, 84, "RIGHT", T.SIZE.body, "text", T.FONT_MED)
    btn.c3 = cell(btn, 238, -3, 44, "RIGHT", T.SIZE.small, "muted")
    btn:EnableMouseWheel(true); btn:SetScript("OnMouseWheel", wheel)
    btn:SetScript("OnEnter", function() if btn.itemKey then ShowItemTip(btn.itemKey) end end)
    btn:SetScript("OnLeave", HideTip)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:SetScript("OnClick", function(_, mouse)
      local d = btn.data
      if not d then return end
      if d.itemKey then
        if ItemMenuClick(mouse, d.itemKey) then return end
        if M.ModPostDown(mouse) then M.PostItemStats(d.itemKey); return end
        if M.ModSearchDown(mouse) then M.ItemShiftAction(d.itemKey); return end
        GoChart(d.itemKey)
      elseif mouse == "RightButton" then
        return
      elseif d.focus then
        lg.focus = d.focus; M.RefreshLedger()
      end
    end)
    lg.rows[r] = btn
  end

  function lg.FillTable()
    local data = lg.tableData or {}
    local vis = math.max(4, math.floor(((tbl:GetHeight() or 0) > 60 and (tbl:GetHeight() - 40) or 300) / LG_ROWH))
    for r = #lg.rows + 1, vis do mkRow(r) end
    FauxScrollFrame_Update(scroll, #data, vis, LG_ROWH)
    local off = math.min(FauxScrollFrame_GetOffset(scroll), math.max(0, #data - vis))
    for r = 1, #lg.rows do
      local btn = lg.rows[r]
      local d = (r <= vis) and data[r + off] or nil
      btn.data, btn.itemKey = d, d and d.itemKey or nil
      if d then
        btn.zb:SetShown((r % 2) == 0)
        btn.c1:SetText(d.label)
        if d.qc then btn.c1:SetTextColor(d.qc.r, d.qc.g, d.qc.b) else colorize(btn.c1, d.rgb or C.text) end
        btn.c2:SetText(d.amount or "")
        btn.c3:SetText(d.extra or "")
        btn:Show()
      else
        btn:Hide()
      end
    end
  end

  -- band / node hover: amount, breakdown, top items
  local function hitTip(hit)
    if not hit then GameTooltip:Hide(); return end
    local ref = hit.node or hit.link or {}
    GameTooltip:SetOwner(canvas, "ANCHOR_CURSOR")
    GameTooltip:SetText(ledgerTitle(hit), 1, 1, 1)
    GameTooltip:AddDoubleLine("Amount", M.MoneyPlain(hit.value or 0), 0.65, 0.65, 0.65, 1, 1, 1)
    for _, s in ipairs(ref.sub or {}) do
      GameTooltip:AddDoubleLine("   " .. (s.label or "?"), M.MoneyPlain(s.value or 0), 0.65, 0.65, 0.65, 0.85, 0.85, 0.85)
    end
    local items = ref.items
    if items and #items > 0 then
      GameTooltip:AddLine(" ")
      for i = 1, math.min(5, #items) do
        local it = items[i]
        local nm = (it.id and M.ItemName(tostring(it.id))) or "?"
        GameTooltip:AddDoubleLine(nm .. "  \195\151" .. (it.qty or 0), M.MoneyPlain(it.value or 0), 0.85, 0.85, 0.85, 0.85, 0.85, 0.85)
      end
    end
    if ref.note then GameTooltip:AddLine(ref.note, 0.55, 0.55, 0.55, true) end
    if (items and #items > 0) or ref.sub then GameTooltip:AddLine("click: list it in the table", 0.45, 0.45, 0.45) end
    GameTooltip:Show()
  end
  lg.onHover = hitTip
  lg.onClick = function(hit)
    if not hit then return end
    local ref = hit.node or hit.link or {}
    if (ref.items and #ref.items > 0) or ref.sub then
      lg.focus = { label = ledgerTitle(hit), items = ref.items, sub = ref.sub, total = hit.value }
      M.RefreshLedger()
    end
  end
end

function M.RefreshLedger()
  local lg = M.ledgerUI
  if not (lg and lg.panel and lg.panel:IsShown()) then return end
  local cfg = (M.db and M.db.config) or {}
  local ck = cfg.ledgerChar
  lg.charBtn.text:SetText(ck and (ck:match("^(.-)%-") or ck) or "All characters")
  if lg.recCb then lg.recCb:SetChecked(cfg.ledgerOff ~= true) end
  if lg.betaNote then
    local l, r = lg.betaNote:GetLeft(), lg.rangeSegFrame:GetLeft()
    if l and r then lg.betaNote:SetWidth(math.max(40, r - 12 - l)) end
  end
  -- the canvas has no size before the first layout pass: draw one frame later
  if (lg.canvas:GetWidth() or 0) < 50 and not lg.waited then
    lg.waited = true
    C_Timer.After(0, M.RefreshLedger)
    return
  end
  lg.waited = nil

  local model = M.LedgerModel and M.LedgerModel(ledgerQuery()) or nil
  local sum = (model and model.summary) or {}
  local function money(fs, v, rgb)
    fs:SetText(M.MoneyPlain(math.abs(v or 0))); colorize(fs, rgb)
  end
  money(lg.sIn, sum.goldIn, C.green)
  money(lg.sOut, sum.goldOut, C.red)
  local net = sum.goldNet or 0
  lg.sNet:SetText((net >= 0 and "+" or "-") .. M.MoneyPlain(math.abs(net)))
  colorize(lg.sNet, (net >= 0) and C.green or C.red)
  money(lg.sGin, sum.goodsIn, C.mint or C.text)
  money(lg.sGout, sum.goodsOut, C.sub)
  local share = sum.unattributedShare
  lg.sUna:SetText(share and string.format("%.0f%%", share * 100) or "\226\128\147")
  colorize(lg.sUna, (share and share > 0.10) and C.red or C.sub)
  lg.sSince:SetText(sum.since and date("%b %d, %Y", sum.since) or "\226\128\147")
  colorize(lg.sSince, C.sub)

  local empty = (cfg.ledgerOff == true)
    and "Recording is off  \194\183  tick \"Record ledger\" above to start booking"
    or "Nothing recorded in this timeframe yet \226\128\148 every gold and item flow is booked from now on."
  if M.RenderSankey then
    M.RenderSankey(lg.canvas, model or { nodes = {}, links = {} },
      { onHover = lg.onHover, onClick = lg.onClick, emptyText = empty })
  end

  -- table: all flows, or the items / breakdown of the clicked one
  local data = {}
  if lg.focus then
    lg.tHead:SetText("\226\128\185  all flows   \194\183   " .. (lg.focus.label or ""))
    colorize(lg.tHead, C.accent)
    lg.h1:SetText("ITEM"); lg.h2:SetText("VALUE"); lg.h3:SetText("QTY")
    local listed = 0
    for _, it in ipairs(lg.focus.items or {}) do
      listed = listed + (it.value or 0)
      local key = it.id and tostring(it.id)
      data[#data + 1] = { label = (key and M.ItemName(key)) or "?", itemKey = key,
                          qc = key and M.ItemQualityColor(key) or nil,
                          amount = M.MoneyPlain(it.value or 0), extra = tostring(it.qty or "") }
    end
    -- what the flow holds beyond its items: days older than the daily detail,
    -- items over the cap of a day, sales without a known item
    local rest = (lg.focus.total or 0) - listed
    if listed > 0 and rest >= 1 then
      data[#data + 1] = { label = "Not recorded per item", rgb = C.muted, amount = M.MoneyPlain(rest) }
    end
    for _, s in ipairs(lg.focus.sub or {}) do
      data[#data + 1] = { label = s.label or "?", rgb = C.sub, amount = M.MoneyPlain(s.value or 0) }
    end
  else
    lg.tHead:SetText("FLOWS")
    colorize(lg.tHead, C.text)
    lg.h1:SetText("FLOW"); lg.h2:SetText("AMOUNT"); lg.h3:SetText("SHARE")
    for _, r in ipairs((model and model.rows) or {}) do
      local cat = M.LEDGER_CATS and M.LEDGER_CATS[r.key]
      local base = SHARE_BASE[r.side] and sum[SHARE_BASE[r.side]]
      data[#data + 1] = {
        label = r.label or r.key, rgb = (cat and C[cat.color]) or C.text,
        amount = M.MoneyPlain(r.value or 0),
        extra = (base and base > 0) and string.format("%.0f%%", (r.value or 0) / base * 100) or "",
        focus = ((r.items and #r.items > 0) and { label = r.label, items = r.items, total = r.value }) or nil,
      }
    end
  end
  lg.tableData = data
  -- back to the top only when WHAT is listed changed, not on every data refresh
  local viewKey = tostring(ck) .. "|" .. tostring(cfg.chartRange) .. "|" .. tostring(lg.focus and lg.focus.label)
  if lg.viewKey ~= viewKey then
    lg.viewKey = viewKey
    FauxScrollFrame_SetOffset(lg.scroll, 0)
  end
  lg.FillTable()
end

-- ===== The tab ===============================================================
-- Place 5 of the bar. The character list stands over the panel: it closes on
-- every tab switch, also from and to another tab (hideOnSwitch). The Back pill
-- remembers the clicked flow the table lists.
M.RegisterTab({ id = "Ledger", index = M.TAB.Ledger, label = "Ledger (beta)", module = "ledger",
  build = function(panel) M.BuildLedger(panel) end,
  refresh = function() if M.RefreshLedger then M.RefreshLedger() end end,
  onHide = function() if M.ledgerUI and M.ledgerUI.pop then M.ledgerUI.pop:Hide() end end,
  hideOnSwitch = true,
  hint = "beta: every gold and item flow   \194\183   hover a band for details   \194\183   click lists its items   \194\183   right-click an item: all its pages",
  nav = {
    capture = function() local lg = M.ledgerUI; return { focus = lg and lg.focus or nil } end,
    restore = function(st) if M.ledgerUI then M.ledgerUI.focus = st and st.focus or nil end end,
    title = function(st) local f = st and st.focus; return f and f.label or nil end,
  } })

-- ===== The Start tile =========================================================
-- LEDGER on the Start page (off until the player puts it on): gold in, gold
-- out and the balance of the last seven days, every character of the realm.
local TL_PAD, TL_HEAD, TL_ROWH = 12, 30, 20
local TL_ROWS = { { "goldIn", "Gold in", "green" }, { "goldOut", "Gold out", "red" }, { "goldNet", "Balance" } }

local function tileBuild(c)
  c.rows = {}
  for i, r in ipairs(TL_ROWS) do
    local lbl = T.Text(c, T.SIZE.small, "sub")
    lbl:SetPoint("TOPLEFT", TL_PAD, -(TL_HEAD + 4 + (i - 1) * TL_ROWH))
    lbl:SetJustifyH("LEFT"); lbl:SetText(r[2])
    local val = T.Text(c, T.SIZE.body, "text", T.FONT_SEMI)
    val:SetPoint("TOPRIGHT", -TL_PAD, -(TL_HEAD + 3 + (i - 1) * TL_ROWH))
    val:SetJustifyH("RIGHT"); val:SetWordWrap(false)
    c.rows[i] = { lbl = lbl, val = val }
  end
  c.foot = T.Text(c, T.SIZE.tiny, "muted")
  c.foot:SetPoint("TOPLEFT", TL_PAD, -(TL_HEAD + 8 + #TL_ROWS * TL_ROWH))
  c.foot:SetJustifyH("LEFT"); c.foot:SetWordWrap(false)
  c.empty = T.Text(c, T.SIZE.body, "sub")
  c.empty:SetPoint("TOPLEFT", TL_PAD, -(TL_HEAD + 6))
  c.empty:SetJustifyH("LEFT"); c.empty:SetWordWrap(true); c.empty:SetSpacing(3)
end

local function tileRefresh(c, w)
  local cfg = (M.db and M.db.config) or {}
  local inner = w - 2 * TL_PAD
  local s
  if cfg.ledgerOff ~= true and M.LedgerModel and M.GetScanDay then
    local today = M.GetScanDay()
    local mo = M.LedgerModel({ realm = M.RealmKey(), fromDay = today - 6, toDay = today })
    s = mo and mo.summary
  end
  local has = s and ((s.goldIn or 0) ~= 0 or (s.goldOut or 0) ~= 0)
  for _, r in ipairs(c.rows) do r.lbl:SetShown(has); r.val:SetShown(has) end
  c.foot:SetShown(has)
  c.empty:SetShown(not has)
  c.ctx:SetText(has and "last 7 days" or "")
  if not has then
    c.empty:SetWidth(inner)
    c.empty:SetText((cfg.ledgerOff == true)
      and "The ledger is switched off - turn it on in the Ledger tab to see your gold flows here."
      or "Nothing booked in the last 7 days - the ledger records your gold as you play.")
    return
  end
  for i, r in ipairs(TL_ROWS) do
    local row, v = c.rows[i], s[r[1]] or 0
    local txt = M.MoneyPlain(math.abs(v))
    if r[1] == "goldNet" and v ~= 0 then txt = ((v > 0) and "+" or "\226\136\146") .. txt end
    row.val:SetText(txt)
    local key = r[3] or ((v > 0) and "green" or (v < 0) and "red" or "text")
    local rgb = C[key] or C.text
    row.val:SetTextColor(rgb[1], rgb[2], rgb[3])
    row.val:SetWidth(math.max(20, inner - math.ceil(row.lbl:GetStringWidth() or 0) - 10))
  end
  c.foot:SetWidth(inner)
  c.foot:SetText("every character of the realm")
end

if M.RegisterTile then
  M.RegisterTile({ id = "ledger", module = "ledger", title = "LEDGER", colorKey = "green",
    sizes = { 1, 2 }, size = 1, order = 70, tab = "Ledger",
    origin = "Ledger",
    help = { "Ledger", { "Gold in and out over the last seven days, from the ledger's records.",
                         "Click: the Ledger tab." } },
    build = function(c) tileBuild(c) end,
    refresh = function(c, w) tileRefresh(c, w) end })
end
