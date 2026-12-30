-- Midas Shopping Lists - Page
-- Author: Rebo
--
-- The module's tab: the lists on the left, the shown list on the right with
-- three head cards, a field to add an item and the rows. Rows are drawn from
-- what Shop.lua has made already; drawing never searches the auction house and
-- never walks a whole scan.
local _, S = ...
local L = S.Logic
local P = {}
S.Page = P

local floor, max, min = math.floor, math.max, math.min

local PAD, GAP = 8, 10
local SIDE_W = 210
local HEAD_H = 26
local CARD_H = 62
local TOOL_H = 24
local ROW_H, SIDE_ROW = 22, 22
local TABLE_TOP = 28         -- the column heads, then the rows
local TABLE_FOOT = 20
local DOT = "  \194\183  "
local ELLIPSIS = "\226\128\166"
local BTN_PAD = 24           -- room left and right of a button's label
local NOTE_SHOW = 8          -- seconds a note of the player's last step stays

-- the columns: key, head, width (right to left, from the table's right edge)
local LIST_COLS = {
  { "del",   "",          18 },
  { "age",   "AGE",       40 },
  { "fair",  "FAIR",      92 },
  { "dist",  "VS LIMIT",  60 },
  { "now",   "PRICE NOW", 92 },
  { "qty",   "QTY",       46 },
  { "limit", "LIMIT",    128 },
}
local DE_COLS = {
  { "likely", "MOST LIKELY", 150 },
  { "margin", "MARGIN",       56 },
  { "profit", "PROFIT",       92 },
  { "value",  "DE VALUE",     92 },
  { "now",    "SCAN PRICE",   92 },
}
local COL_GAP = 6

local ui, root
local shown = false
local side, head, cards, tools, tbl = nil, nil, {}, nil, nil
local sideOff, rowOff = 0, 0
local editing = 0            -- fields with the cursor in them: the rows hold still

local function core() return S.core end

local function label(parent, size, color, weight, x, y, str)
  local fs = ui.Text(parent, size, color, weight)
  fs:SetPoint("TOPLEFT", x, y)
  fs:SetJustifyH("LEFT")
  fs:SetWordWrap(false)
  if str then fs:SetText(str) end
  return fs
end

-- the theme's colors, fetched once per showing of the tab
local colors
local function rgb(key, alpha)
  colors = colors or ui.Colors()
  local c = colors[key] or { 1, 1, 1 }
  return c[1], c[2], c[3], alpha or 1
end

-- a text that does not fit its room ends in an ellipsis
local function fitText(fs, text, w)
  text = text or ""
  fs:SetText(text)
  local sw = fs:GetStringWidth()
  if type(sw) ~= "number" or not w or w <= 0 or sw <= w then return end
  local chars = {}
  for ch in text:gmatch("[%z\1-\127\192-\255][\128-\191]*") do chars[#chars + 1] = ch end
  for n = #chars - 1, 1, -1 do
    chars[n + 1] = nil
    local s = table.concat(chars):gsub("%s+$", "") .. ELLIPSIS
    fs:SetText(s)
    sw = fs:GetStringWidth()
    if type(sw) ~= "number" or sw <= w then return end
  end
end

-- a button as wide as its label needs (never narrower than minW)
local function fitButton(b, minW)
  local sw = b.text and b.text:GetStringWidth()
  local w = max(minW, (type(sw) == "number" and sw or 0) + BTN_PAD)
  b:SetWidth(w)
  return w
end

local function area()
  local w, h = root:GetWidth(), root:GetHeight()
  if type(w) ~= "number" or w < 600 then w = 952 end
  if type(h) ~= "number" or h < 300 then h = 440 end
  return w, h
end

local function qualityColor(fs, id)
  local q = core().itemQuality(id)
  local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  if c and c.r then fs:SetTextColor(c.r, c.g, c.b, 1) else fs:SetTextColor(rgb("text")) end
end

local function pct(f)
  if not f then return "-" end
  local v = floor(f * 100 + 0.5)
  return (v > 0 and "+" or "") .. v .. "%"
end

-- ===== a field of a row: one value, taken with Enter or when it is left =====
local function field(parent, w, placeholder, maxLetters, onCommit)
  local box = ui.Surface(parent, "bg0", "border")
  box:SetSize(w, 18)
  box:EnableMouse(true)
  local probe = ui.Text(box, "small", "text")
  probe:Hide()
  local font, size, flags = probe:GetFont()
  local ph = ui.Text(box, "small", "muted")
  ph:SetPoint("RIGHT", -5, 0)
  ph:SetJustifyH("RIGHT")
  ph:SetText(placeholder or "")
  local eb = CreateFrame("EditBox", nil, box)
  eb:SetPoint("LEFT", 4, 0)
  eb:SetPoint("RIGHT", -4, 0)
  eb:SetHeight(16)
  if font then eb:SetFont(font, size or 11, flags or "") else eb:SetFontObject("GameFontHighlightSmall") end
  eb:SetTextColor(rgb("text"))
  eb:SetJustifyH("RIGHT")
  eb:SetAutoFocus(false)
  eb:SetMaxLetters(maxLetters or 20)
  box.edit, box.ph = eb, ph
  local function commit()
    if not box.dirty then return end
    box.dirty = false
    onCommit(box.key, eb:GetText() or "", box)
  end
  function box:Fill(key, text)
    self.key = key
    if eb:HasFocus() then return end
    self.dirty, self.filling = false, true
    eb:SetText(text or "")
    self.filling = false
    ph:SetShown((text or "") == "")
  end
  eb:SetScript("OnTextChanged", function(self, user)
    ph:SetShown((self:GetText() or "") == "")
    if user and not box.filling then box.dirty = true end
  end)
  eb:SetScript("OnEnterPressed", function(self) commit(); self:ClearFocus() end)
  eb:SetScript("OnEscapePressed", function(self)
    box.dirty = false
    self:SetText(box.old or "")
    self:ClearFocus()
  end)
  eb:SetScript("OnEditFocusGained", function(self)
    box.old = self:GetText() or ""
    self:HighlightText()
    box:SetBackdropBorderColor(rgb("accent"))
    editing = editing + 1
  end)
  eb:SetScript("OnEditFocusLost", function(self)
    self:HighlightText(0, 0)
    box:SetBackdropBorderColor(rgb("border"))
    editing = max(0, editing - 1)
    commit()
    P.Refresh()
  end)
  box:SetScript("OnMouseDown", function() eb:SetFocus() end)
  return box
end

-- ===== item clicks: as everywhere in Midas ===================================
local function itemEnter(self)
  self.bg:SetColorTexture(1, 1, 1, 0.05)
  if self.item then ui.ShowItemTip(self, self.item) end
end

local function itemLeave(self)
  self.bg:SetColorTexture(1, 1, 1, 0)
  ui.HideTip()
end

local function itemClick(self, mouse)
  local item, ui = self.item, self.kit or ui   -- kit: a row of the Start tile
  if not item or core().modClick(item) then return end
  if mouse == "RightButton" then
    ui.ItemMenu(item)
  elseif not (core().ahOpen() and core().openAtAH(item)) then
    ui.OpenChart(item)
  end
end

-- ===== the lists on the left =================================================
local function buildSide(panel)
  side = ui.Surface(panel, "bg1", "border")
  side.title = label(side, "tiny", "muted", "medium", 10, -10, "LISTS")
  side.rows = {}
  side.new = ui.Button(side, "+ New list", SIDE_W - 20, 22)
  side.new:SetPoint("BOTTOMLEFT", 10, 10)
  side.new:SetScript("OnClick", function()
    local l = core().newList()
    if not l then
      core().say("20 lists is the most - delete one first.")
      return
    end
    P.StartRename()
  end)
  side:EnableMouseWheel(true)
  side:SetScript("OnMouseWheel", function(_, delta)
    sideOff = max(0, sideOff - delta)
    P.Refresh()
  end)
end

local function sideRow(i)
  local b = side.rows[i]
  if b then return b end
  b = CreateFrame("Button", nil, side)
  b:SetHeight(SIDE_ROW - 2)
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  b.bg:SetColorTexture(1, 1, 1, 0)
  b.strip = b:CreateTexture(nil, "ARTWORK")
  b.strip:SetPoint("TOPLEFT", 0, 0)
  b.strip:SetPoint("BOTTOMLEFT", 0, 0)
  b.strip:SetWidth(2)
  b.strip:SetColorTexture(rgb("accent"))
  b.count = ui.Text(b, "tiny", "muted")
  b.count:SetPoint("RIGHT", -6, 0)
  b.count:SetJustifyH("RIGHT")
  b.count:SetWidth(26)
  b.name = ui.Text(b, "small", "text")
  b.name:SetPoint("LEFT", 8, 0)
  b.name:SetPoint("RIGHT", b.count, "LEFT", -4, 0)
  b.name:SetJustifyH("LEFT")
  b.name:SetWordWrap(false)
  b:SetScript("OnEnter", function(self) if not self.on then self.bg:SetColorTexture(1, 1, 1, 0.05) end end)
  b:SetScript("OnLeave", function(self) if not self.on then self.bg:SetColorTexture(1, 1, 1, 0) end end)
  b:SetScript("OnClick", function(self)
    rowOff = 0
    core().selectList(self.list)
  end)
  side.rows[i] = b
  return b
end

local function layoutSide(h)
  side:ClearAllPoints()
  side:SetPoint("TOPLEFT", PAD, -PAD)
  side:SetSize(SIDE_W, h - 2 * PAD)
  local c = core()
  local d = c.db()
  local entries = {}
  if c.deOn() then
    entries[#entries + 1] = { list = "de", name = "Disenchant deals", count = c.deals() and #c.deals() or nil,
                              on = c.view() == "de", fixed = true }
  end
  for i, l in ipairs(d.lists) do
    entries[#entries + 1] = { list = i, name = l.name, count = #l.items, on = c.view() == "list" and d.active == i }
  end
  local fit = max(1, floor((h - 2 * PAD - 28 - 42) / SIDE_ROW))
  sideOff = max(0, min(sideOff, #entries - fit))
  for i = 1, max(#side.rows, min(fit, #entries)) do
    local e = entries[i + sideOff]
    local b = sideRow(i)
    if e and i <= fit then
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", 6, -28 - (i - 1) * SIDE_ROW)
      b:SetPoint("TOPRIGHT", -6, -28 - (i - 1) * SIDE_ROW)
      b.list, b.on = e.list, e.on
      fitText(b.name, e.name, SIDE_W - 12 - 8 - 26 - 4 - 6)
      b.name:SetTextColor(rgb(e.fixed and "accent" or "text"))
      b.count:SetText(e.count and tostring(e.count) or "")
      b.bg:SetColorTexture(1, 1, 1, e.on and 0.08 or 0)
      b.strip:SetShown(e.on)
      b:Show()
    else
      b:Hide()
    end
  end
  side.title:SetText(#entries > fit and ("LISTS" .. DOT .. (sideOff + 1) .. "-" .. min(#entries, sideOff + fit) .. " of " .. #entries) or "LISTS")
  side.new:SetShown(#d.lists < L.MAX_LISTS)
end

-- ===== the head: title and buttons ===========================================
local function buildHead(panel)
  head = CreateFrame("Frame", nil, panel)
  head:SetHeight(HEAD_H)
  head.title = label(head, "h1", "text", "semi", 0, -2)
  head.check = ui.Button(head, "Check now", 92, 22)
  head.check:SetPoint("TOPRIGHT", 0, -2)
  head.check:SetScript("OnClick", function()
    local c = core()
    local p = c.pass()
    if p and p.running then c.stopCheck(); return end
    local ok, why = c.check()
    if not ok then head.why, head.whyAt = why, GetTime(); P.Refresh() end
  end)
  ui.HelpTip(head.check, "Check now", {
    "Asks the auction house for the items of this list once, one after another.",
    "Weapons and armor keep their scan prices. Your own searches go first. A check never buys anything.",
  })
  head.del = ui.Button(head, "Delete", 70, 22)
  head.del:SetPoint("RIGHT", head.check, "LEFT", -6, 0)
  head.del:SetScript("OnClick", function(self)
    if not self.armed then
      self.armed = true
      self.text:SetText("Sure?")
      return
    end
    self.armed = false
    self.text:SetText("Delete")
    rowOff = 0
    core().deleteList(core().db().active)
  end)
  head.del:HookScript("OnLeave", function(self)
    if self.armed then self.armed = false; self.text:SetText("Delete") end
  end)
  head.ren = ui.Button(head, "Rename", 70, 22)
  head.ren:SetPoint("RIGHT", head.del, "LEFT", -6, 0)
  head.ren:SetScript("OnClick", function() P.StartRename() end)
  head.io = ui.Button(head, "Import / Export", 112, 22)
  head.io:SetPoint("RIGHT", head.ren, "LEFT", -6, 0)
  head.io:SetScript("OnClick", function() if P.IOShown() then P.CloseIO() else P.OpenIO() end end)
  ui.HelpTip(head.io, "Import / Export", {
    "Shows this list as text, in the format of Auctionator. Copy it, or paste lists over it and press Import.",
  })
  head.watch = ui.Button(head, "Watch all", 76, 22)
  head.watch:SetPoint("RIGHT", head.io, "LEFT", -6, 0)
  head.watch:SetScript("OnClick", function()
    tools.note, tools.noteAt = core().toWatchlist(), GetTime()
    P.Refresh()
  end)
  ui.HelpTip(head.watch, "Watch all", {
    "Puts every item of this list on your Midas watchlist, in a group with the name of the list.",
    "Items you watch already stay in the group they have. The list itself does not change.",
  })
  head.redo = ui.Button(head, "Recompute", 92, 22)
  head.redo:SetPoint("RIGHT", head.check, "LEFT", -6, 0)
  head.redo:SetScript("OnClick", function() core().computeDeals() end)
  -- the name field while renaming
  head.name = ui.Input(head, 240, 24, "Name of the list")
  head.name:SetPoint("TOPLEFT", 0, -1)
  head.name:Hide()
  local eb = head.name.edit
  eb:SetMaxLetters(L.NAME_MAX)
  local function done(save)
    if not head.name:IsShown() then return end
    head.name:Hide()
    if save then core().renameList(core().db().active, eb:GetText() or "") end
    P.Refresh()
  end
  eb:HookScript("OnEnterPressed", function(self) done(true); self:ClearFocus() end)
  -- Esc: the old name stays. The field's own Esc empties it and leaves it, so
  -- the rename ends here first - before the focus goes and would save it.
  local esc = eb:GetScript("OnEscapePressed")
  eb:SetScript("OnEscapePressed", function(self, ...)
    done(false)
    if esc then esc(self, ...) end
    self:ClearFocus()
  end)
  eb:HookScript("OnEditFocusLost", function() done(true) end)
end

function P.StartRename()
  if not head then return end
  local l = L.Active(core().db())
  head.name:Show()
  head.name.edit:SetText(l.name)
  head.name.edit:SetFocus()
  head.name.edit:HighlightText()
end

-- ===== the head cards ========================================================
local function buildCards(panel)
  for i = 1, 3 do
    local c = ui.Surface(panel, "bg1", "border")
    c:SetHeight(CARD_H)
    c.title = label(c, "tiny", "muted", "medium", 12, -9)
    c.big = label(c, "body", "text", "semi", 12, -24)
    c.l1 = label(c, "tiny", "sub", nil, 12, -44)
    cards[i] = c
  end
end

-- ===== adding an item, the conditions, the state of the check ================
local function buildTools(panel)
  tools = CreateFrame("Frame", nil, panel)
  tools:SetHeight(TOOL_H)
  tools.input = ui.Input(tools, 280, TOOL_H, "Item name, ID or shift-click")
  tools.input:SetPoint("TOPLEFT", 0, 0)
  local eb = tools.input.edit
  local function add()
    local text = eb:GetText() or ""
    if text:match("^%s*$") then return end
    local ok, why, list, id, hits, n = core().addItem(text)
    if ok or why == "have" then eb:SetText("") end
    tools.note, tools.noteAt = core().addLine(ok, why, text, list, id, hits, n), GetTime()
    P.Refresh()
  end
  eb:HookScript("OnEnterPressed", function(self) add(); self:ClearFocus() end)
  tools.add = ui.Button(tools, "Add", 56, TOOL_H)
  tools.add:SetPoint("LEFT", tools.input, "RIGHT", 6, 0)
  tools.add:SetScript("OnClick", add)
  tools.cond = label(tools, "small", "sub", nil, 0, -6)
  tools.status = ui.Text(tools, "small", "sub")
  tools.status:SetPoint("RIGHT", 0, 0)
  tools.status:SetJustifyH("RIGHT")
  tools.status:SetWordWrap(false)
  -- a shift-clicked item goes into the field while it has the cursor
  if hooksecurefunc and ChatEdit_InsertLink then
    hooksecurefunc("ChatEdit_InsertLink", function(link)
      if type(link) == "string" and eb:HasFocus() then eb:Insert(link) end
    end)
  end
end

-- ===== import and export: a text field in the place of the table =============
local io
local function buildIO(panel)
  io = ui.Surface(panel, "bg1", "border")
  io:Hide()
  io.title = label(io, "tiny", "muted", "medium", 12, -9, "THIS LIST AS TEXT")
  io.hint = label(io, "small", "sub", nil, 12, -26)
  io.box = ui.Surface(io, "bg0", "border")
  io.box:SetPoint("TOPLEFT", 12, -46)
  io.box:SetPoint("BOTTOMRIGHT", -12, 42)
  io.box:EnableMouse(true)
  local sf = CreateFrame("ScrollFrame", nil, io.box)
  sf:SetPoint("TOPLEFT", 6, -6)
  sf:SetPoint("BOTTOMRIGHT", -6, 6)
  local probe = ui.Text(io, "small", "text")
  probe:Hide()
  local font, size, flags = probe:GetFont()
  local eb = CreateFrame("EditBox", nil, sf)
  io.edit, io.scroll = eb, sf
  eb:SetMultiLine(true)
  eb:SetAutoFocus(false)
  eb:SetMaxLetters(0)
  if font then eb:SetFont(font, size or 11, flags or "") else eb:SetFontObject("GameFontHighlightSmall") end
  eb:SetTextColor(rgb("text"))
  eb:SetWidth(600)
  sf:SetScrollChild(eb)
  local function scrollTo(v)
    local top = sf:GetVerticalScrollRange()
    sf:SetVerticalScroll(max(0, min(type(top) == "number" and top or 0, v)))
  end
  sf:EnableMouseWheel(true)
  sf:SetScript("OnMouseWheel", function(_, delta) scrollTo((sf:GetVerticalScroll() or 0) - delta * 36) end)
  -- the line with the cursor stays in sight
  eb:SetScript("OnCursorChanged", function(_, _, y, _, lh)
    local h, at = sf:GetHeight(), sf:GetVerticalScroll()
    if type(y) ~= "number" or type(h) ~= "number" or type(at) ~= "number" then return end
    y = -y
    if y < at then scrollTo(y) elseif y + (lh or 12) > at + h then scrollTo(y + (lh or 12) - h) end
  end)
  eb:SetScript("OnEscapePressed", function(self) self:ClearFocus(); P.CloseIO() end)
  io.box:SetScript("OnMouseDown", function() eb:SetFocus() end)
  io.go = ui.Button(io, "Import", 80, 22)
  io.go:SetPoint("BOTTOMRIGHT", -12, 10)
  io.go:SetScript("OnClick", function()
    local line, all = core().import(eb:GetText() or "")
    tools.note, tools.noteAt = line, GetTime()
    io.hint:SetText(line)
    if all then rowOff = 0; P.CloseIO() else P.Refresh() end
  end)
  io.close = ui.Button(io, "Close", 70, 22)
  io.close:SetPoint("RIGHT", io.go, "LEFT", -6, 0)
  io.close:SetScript("OnClick", function() P.CloseIO() end)
end

function P.IOShown() return io ~= nil and io:IsShown() end

function P.OpenIO()
  if not io then return end
  local text, left = core().export()
  io.list = L.Active(core().db())
  io.hint:SetText(left > 0 and (left .. " items without a name yet are left out - open this again in a moment.")
    or "Ctrl+C copies it. To import, paste lists over it (Auctionator's export, or one item per line) and press Import.")
  io:Show()
  P.Refresh()
  io.edit:SetText(text)
  io.edit:SetFocus()
  io.edit:HighlightText()
end

function P.CloseIO()
  if not io then return end
  io.edit:ClearFocus()
  io:Hide()
  P.Refresh()
end

-- ===== the table =============================================================
local function buildTable(panel)
  tbl = ui.Surface(panel, "bg1", "border")
  tbl.heads = { name = label(tbl, "tiny", "muted", "medium", 12, -9, "ITEM") }
  tbl.cols = {}
  tbl.empty = label(tbl, "small", "sub", nil, 12, -34)
  tbl.empty:SetWordWrap(true)
  tbl.foot = ui.Text(tbl, "tiny", "muted")
  tbl.foot:SetPoint("BOTTOMLEFT", 12, 6)
  tbl.foot:SetJustifyH("LEFT")
  tbl.foot:SetWordWrap(false)
  tbl.rows = {}
  tbl:EnableMouseWheel(true)
  tbl:SetScript("OnMouseWheel", function(_, delta)
    rowOff = max(0, rowOff - delta * 3)
    P.Refresh()
  end)
end

local function headCol(key, text)
  local fs = tbl.cols[key]
  if not fs then
    fs = ui.Text(tbl, "tiny", "muted", "medium")
    fs:SetJustifyH("RIGHT")
    fs:SetWordWrap(false)
    tbl.cols[key] = fs
  end
  fs:SetText(text)
  return fs
end

local function makeRow(i)
  local b = CreateFrame("Button", nil, tbl)
  b:SetHeight(ROW_H)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  b.bg:SetColorTexture(1, 1, 1, 0)
  b.mark = b:CreateTexture(nil, "BORDER")
  b.mark:SetPoint("TOPLEFT", 0, 0)
  b.mark:SetPoint("BOTTOMLEFT", 0, 0)
  b.mark:SetWidth(2)
  b.mark:SetColorTexture(rgb("green"))
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetSize(14, 14)
  b.icon:SetPoint("LEFT", 6, 0)
  b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  b.name = ui.Text(b, "small", "text")
  b.name:SetPoint("LEFT", 26, 0)
  b.name:SetJustifyH("LEFT")
  b.name:SetWordWrap(false)
  b.t = {}
  for _, k in ipairs({ "now", "dist", "fair", "age", "value", "profit", "margin", "likely" }) do
    local fs = ui.Text(b, "small", "text")
    fs:SetJustifyH(k == "likely" and "LEFT" or "RIGHT")
    fs:SetWordWrap(false)
    b.t[k] = fs
  end
  b.limit = field(b, 128, "Fair", 20, function(key, text, box)
    local v = L.ParseMoney(text)
    if v == false then box:Fill(key, box.old); return end
    core().setLimit(key, v)
  end)
  b.qty = field(b, 46, "-", 4, function(key, text, box)
    local n = tonumber(text)
    if text ~= "" and not n then box:Fill(key, box.old); return end
    core().setQty(key, n)
  end)
  b.qty.edit:SetNumeric(true)
  b.del = CreateFrame("Button", nil, b)
  b.del:SetSize(18, 18)
  b.del.text = ui.Text(b.del, "body", "muted", "medium")
  b.del.text:SetPoint("CENTER", 0, 0)
  b.del.text:SetText("\195\151")
  b.del:SetScript("OnEnter", function(self) self.text:SetTextColor(rgb("red")) end)
  b.del:SetScript("OnLeave", function(self) self.text:SetTextColor(rgb("muted")) end)
  b.del:SetScript("OnClick", function(self)
    local item = self:GetParent().item
    if item then core().removeItem(item) end
  end)
  ui.HelpTip(b.del, "Remove", { "Takes the item off this list." })
  b:SetScript("OnEnter", itemEnter)
  b:SetScript("OnLeave", itemLeave)
  b:SetScript("OnClick", itemClick)
  tbl.rows[i] = b
  return b
end

-- place the columns of a row (or the heads) from the right edge
local function placeCols(cols, at)
  local x = 8
  for _, col in ipairs(cols) do
    at(col[1], x, col[3])
    x = x + col[3] + COL_GAP
  end
  return x
end

local function fillListRow(b, r)
  local id = tonumber(r.key)
  b.item = r.key
  b.icon:SetTexture(core().itemIcon(id))
  fitText(b.name, core().itemName(id), b.nameW)
  qualityColor(b.name, id)
  b.limit:Fill(r.key, r.own and L.Money(r.limit) or "")
  b.qty:Fill(r.key, r.qty and tostring(r.qty) or "")
  local t = b.t
  if r.gone then
    t.now:SetText("none listed")
    t.now:SetTextColor(rgb("muted"))
  else
    t.now:SetText(r.now and L.Money(r.now) or "-")
    t.now:SetTextColor(rgb(r.under and "green" or "text"))
  end
  t.dist:SetText(pct(r.dist))
  t.dist:SetTextColor(rgb(r.under and "green" or (r.dist and "red" or "muted")))
  t.fair:SetText(r.fair and L.Money(r.fair) or "-")
  t.fair:SetTextColor(rgb("purple"))
  -- weapons and armor: the price of the scan (a check leaves them out)
  local age = r.at and (r.dayOnly and (max(1, floor((time() - r.at) / 86400)) .. "d") or L.Age(time() - r.at))
  t.age:SetText(age and ((r.gear and "scan " or "") .. age) or "-")
  t.age:SetTextColor(rgb("muted"))
  b.mark:SetShown(r.under == true)
end

local function fillDealRow(b, v)
  b.item = tostring(v.id)
  b.icon:SetTexture(core().itemIcon(v.id))
  fitText(b.name, core().itemName(v.id), b.nameW)
  qualityColor(b.name, v.id)
  local t = b.t
  t.now:SetText(L.Money(v.price))
  t.now:SetTextColor(rgb("text"))
  t.value:SetText(L.Money(v.value))
  t.value:SetTextColor(rgb("sub"))
  local good = v.profit and v.profit > 0
  t.profit:SetText(v.profit and L.Money(v.profit) or "-")
  t.profit:SetTextColor(rgb(good and "green" or (v.profit and "red" or "muted")))
  t.margin:SetText(v.margin and pct(v.margin) or "-")
  t.margin:SetTextColor(rgb(good and "green" or "muted"))
  if v.best then
    local odds = " " .. floor((v.chance or 0) * 100 + 0.5) .. "%"
    t.likely:SetText(odds)
    local ow = t.likely:GetStringWidth()
    fitText(t.likely, core().itemName(tonumber(v.best)), (b.likelyW or 140) - (type(ow) == "number" and ow or 30))
    t.likely:SetText(t.likely:GetText() .. odds)
  else
    t.likely:SetText("")
  end
  t.likely:SetTextColor(rgb("sub"))
  b.mark:SetShown(good == true)
end

local function layoutTable(x, y, w, h, de)
  tbl:ClearAllPoints()
  tbl:SetPoint("TOPLEFT", x, y)
  tbl:SetSize(w, h)
  local c = core()
  local cols = de and DE_COLS or LIST_COLS
  for _, fs in pairs(tbl.cols) do fs:Hide() end
  local used = placeCols(cols, function(k, cx, cw)
    local fs = headCol(k, (function() for _, col in ipairs(cols) do if col[1] == k then return col[2] end end end)())
    fs:ClearAllPoints()
    fs:SetPoint("TOPRIGHT", -(cx + 6), -9)
    fs:SetWidth(k == "likely" and cw - 10 or cw)
    fs:SetJustifyH(k == "likely" and "LEFT" or "RIGHT")
    fs:Show()
  end)
  local nameW = max(60, w - 12 - 26 - used - 6)

  local list = de and (c.deals() or {}) or c.rows()
  local fit = max(1, floor((h - TABLE_TOP - TABLE_FOOT) / ROW_H))
  rowOff = max(0, min(rowOff, #list - fit))
  for i = 1, max(#tbl.rows, min(fit, #list)) do
    local b = tbl.rows[i] or makeRow(i)
    local e = list[i + rowOff]
    if e and i <= fit then
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", 6, -TABLE_TOP - (i - 1) * ROW_H)
      b:SetPoint("TOPRIGHT", -6, -TABLE_TOP - (i - 1) * ROW_H)
      b.name:SetWidth(nameW)
      b.nameW = nameW
      for _, fs in pairs(b.t) do fs:Hide() end
      b.limit:Hide(); b.qty:Hide(); b.del:Hide()
      placeCols(cols, function(k, cx, cw)
        local o = b.t[k] or b[k]
        o:ClearAllPoints()
        if o == b.limit or o == b.qty or o == b.del then
          o:SetPoint("RIGHT", -cx, 0)
        else
          o:SetPoint("RIGHT", -cx, 0)
          o:SetWidth(k == "likely" and cw - 10 or cw)
          if k == "likely" then b.likelyW = cw - 10 end
        end
        o:Show()
      end)
      if de then fillDealRow(b, e) else fillListRow(b, e) end
      b:Show()
    else
      b.item = nil
      b:Hide()
    end
  end

  -- the empty states: one sentence that says why and what to do
  local why
  if #list == 0 then
    if de then
      local info = c.dealInfo()
      if not info.ts then
        why = "No scan yet. After a full scan of the auction house this list shows gear that is worth more disenchanted than it costs."
      else
        why = "Nothing in the last scan meets your conditions - Settings > Shopping Lists sets the minimum profit, margin and qualities."
      end
    else
      why = "This list is empty. Type a name or an item ID or shift-click an item into the field above, import a list, or right-click any item in Midas: Add to shopping list."
    end
  end
  tbl.empty:SetWidth(w - 24)
  tbl.empty:SetText(why or "")
  tbl.empty:SetShown(why ~= nil)
  tbl.heads.name:SetShown(why == nil)
  for _, fs in pairs(tbl.cols) do if why then fs:Hide() end end
  local foot = "click: open at the auction house, else its chart" .. DOT .. "right-click: menu"
  if #list > fit then
    foot = (rowOff + 1) .. "-" .. min(#list, rowOff + fit) .. " of " .. #list .. DOT .. "wheel scrolls" .. DOT .. foot
  end
  tbl.foot:SetWidth(w - 24)
  tbl.foot:SetText(foot)
  tbl.foot:SetShown(why == nil)
end

-- ===== the state of the live check ===========================================
local function checkLine()
  local c = core()
  local p = c.pass()
  if p and p.running then
    return "checking " .. min(#p.ids, max(1, p.idx)) .. " of " .. #p.ids
      .. (p.wait and (DOT .. p.wait) or " ...")
  end
  if head.why and GetTime() - (head.whyAt or 0) < NOTE_SHOW then return head.why end
  if c.view() == "de" then
    local info = c.dealInfo()
    return info.ts and ("prices of the scan " .. L.Age(time() - info.ts) .. " ago" .. DOT .. "rescan for fresh") or ""
  end
  if not c.modern() then return "prices from your scans" end
  if p and p.note then return p.note .. ", " .. L.Age(time() - (p.at or time())) .. " ago" end
  if not c.ahOpen() then return "open the auction house to check live" end
  return ""
end

-- ===== draw ==================================================================
function P.Refresh()
  if not (root and shown) then return end
  if editing > 0 then return end
  local c = core()
  local w, h = area()
  local de = c.view() == "de" and c.deOn()
  layoutSide(h)

  local x0 = PAD + SIDE_W + GAP
  local mw = w - x0 - PAD
  head:ClearAllPoints()
  head:SetPoint("TOPLEFT", x0, -PAD)
  head:SetWidth(mw)
  local d = c.db()
  local p = c.pass()
  head.check.text:SetText((p and p.running) and "Stop" or "Check now")
  head.check:SetShown(not de)
  head.del:SetShown(not de)
  head.ren:SetShown(not de)
  head.io:SetShown(not de)
  local canWatch = not de and c.canWatch()
  head.watch:SetShown(canWatch)
  head.redo:SetShown(de)
  -- right to left; each button as wide as its label needs
  local btnW
  head.redo:ClearAllPoints()
  head.redo:SetPoint("TOPRIGHT", 0, -2)
  if de then
    btnW = fitButton(head.redo, 92)
  else
    btnW = fitButton(head.check, 92) + 6 + fitButton(head.del, 70) + 6 + fitButton(head.ren, 70)
      + 6 + fitButton(head.io, 112)
    if canWatch then btnW = btnW + 6 + fitButton(head.watch, 76) end
  end
  head.title:SetWidth(max(80, mw - btnW - 12))
  head.title:SetText(de and "Disenchant deals" or L.Active(d).name)
  head.title:SetShown(not head.name:IsShown())

  -- cards
  local cw = floor((mw - 2 * GAP) / 3)
  local cy = -(PAD + HEAD_H + 6)
  for i, card in ipairs(cards) do
    card:ClearAllPoints()
    card:SetPoint("TOPLEFT", x0 + (i - 1) * (cw + GAP), cy)
    card:SetWidth(i == 3 and (mw - 2 * (cw + GAP)) or cw)
    card.big:SetWidth(cw - 24)
    card.l1:SetWidth(cw - 24)
    card.big:SetTextColor(rgb("text"))
  end
  if de then
    local list, info = c.deals() or {}, c.dealInfo()
    cards[1].title:SetText("DEALS")
    cards[1].big:SetText(tostring(#list))
    fitText(cards[1].l1, info.ts and ("of " .. (info.gear or 0) .. " weapons and armor priced") or "no scan yet", cw - 24)
    cards[2].title:SetText("BEST PROFIT")
    local best = list[1]
    cards[2].big:SetText(best and L.Money(best.profit) or "-")
    if best then cards[2].big:SetTextColor(rgb("green")) end
    fitText(cards[2].l1, best and c.itemName(best.id) or "", cw - 24)
    cards[3].title:SetText("SCAN")
    cards[3].big:SetText(info.ts and (L.Age(time() - info.ts) .. " ago") or "-")
    -- items the client still loads come in with one more computation
    local l3 = "scan again for fresh prices"
    if info.noData then l3 = info.missing .. " without item data - Recompute"
    elseif (info.missing or 0) > 0 then l3 = info.missing .. " not loaded yet - they follow" end
    fitText(cards[3].l1, l3, cw - 24)
  else
    local n, under, save = L.Summary(c.rows())
    cards[1].title:SetText("ENTRIES")
    cards[1].big:SetText(n .. " of " .. L.MAX_ITEMS)
    cards[1].l1:SetText("on this list")
    cards[2].title:SetText("UNDER LIMIT")
    cards[2].big:SetText(tostring(under))
    if under > 0 then cards[2].big:SetTextColor(rgb("green")) end
    cards[2].l1:SetText("at or below your limit now")
    cards[3].title:SetText("POSSIBLE SAVING")
    cards[3].big:SetText(L.Money(save))
    cards[3].l1:SetText("(limit - price) x amount")
  end

  -- the tools row
  local ty = cy - CARD_H - GAP
  tools:ClearAllPoints()
  tools:SetPoint("TOPLEFT", x0, ty)
  tools:SetWidth(mw)
  tools.input:SetShown(not de)
  tools.add:SetShown(not de)
  tools.cond:SetShown(de)
  local left
  if de then
    tools.cond:ClearAllPoints()
    tools.cond:SetPoint("LEFT", 0, 0)
    tools.cond:SetText("Conditions: " .. c.condText())
    local cwid = tools.cond:GetStringWidth()
    left = min((type(cwid) == "number" and cwid or 300) + 2, mw - 170)
    tools.cond:SetWidth(left)
  else
    left = 280 + 6 + 56
  end
  local t = GetTime()
  local status = (tools.note and t - (tools.noteAt or 0) < NOTE_SHOW) and tools.note or checkLine()
  local sw = max(40, mw - left - 12)
  tools.status:SetWidth(sw)
  fitText(tools.status, status, sw)

  -- the rows
  local yt = ty - TOOL_H - GAP
  layoutTable(x0, yt, mw, h + yt - PAD, de)
  -- the text field belongs to the list it was opened on
  if io:IsShown() and (de or io.list ~= L.Active(d)) then io.edit:ClearFocus(); io:Hide() end
  if io:IsShown() then
    io:ClearAllPoints()
    io:SetPoint("TOPLEFT", x0, yt)
    io:SetSize(mw, h + yt - PAD)
    io.hint:SetWidth(mw - 24)
    io.edit:SetWidth(mw - 40)
  end
  tbl:SetShown(not io:IsShown())
end

function P.Build(panel, kit)
  ui, root = kit, panel
  buildSide(panel)
  buildHead(panel)
  buildCards(panel)
  buildTools(panel)
  buildTable(panel)
  buildIO(panel)
end

function P.OnShow()
  shown = true
  colors = nil
  P.Refresh()
end

function P.OnHide()
  shown = false
end

-- ===== the tile on Midas' Start page =========================================
-- Reads only: what of the active list is at or below its limit, the closest
-- ones behind it, then the best disenchant deals of the last full scan.
do
  local TROW = 20
  local tile, tileW, tileH, queued

  local function tcol(fs, key)
    local c = tile.ui.Colors()[key]
    fs:SetTextColor(c[1], c[2], c[3])
  end

  local function text(parent, size, color, weight)
    local fs = tile.ui.Text(parent, size, color, weight)
    fs:SetWordWrap(false); fs:SetJustifyH("LEFT")
    return fs
  end

  -- a sum for a small place: from 1g on without the copper
  local function brief(c)
    local a = math.abs(c)
    if a >= 10000 then a = floor(a / 100 + 0.5) * 100 end
    return L.Money(a)
  end

  local function row(i)
    local b = tile.rows[i]
    if b then return b end
    b = CreateFrame("Button", nil, tile)
    b:SetHeight(TROW - 1)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(16, 16); b.icon:SetPoint("LEFT", 0, 0); b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.val = text(b, "body", "text", "medium"); b.val:SetPoint("RIGHT", 0, 0); b.val:SetJustifyH("RIGHT")
    b.name = text(b, "body", "text"); b.name:SetPoint("LEFT", 22, 0); b.name:SetPoint("RIGHT", b.val, "LEFT", -8, 0)
    b:SetScript("OnEnter", function(self) if self.item then tile.ui.ShowItemTip(self, self.item) end end)
    b:SetScript("OnLeave", function() tile.ui.HideTip() end)
    b.kit = tile.ui
    b:SetScript("OnClick", itemClick)
    tile.rows[i] = b
    return b
  end

  function P.TileBuild(frame, kit)
    tile = frame
    tile.ui, tile.rows, tile.heads = kit, {}, {}
    for i = 1, 2 do
      tile.heads[i] = { l = text(tile, "small", "muted", "medium"), r = text(tile, "small", "sub") }
      tile.heads[i].r:SetJustifyH("RIGHT")
    end
    tile.note = text(tile, "body", "sub")
    tile.note:SetWordWrap(true); tile.note:SetJustifyV("TOP"); tile.note:SetSpacing(3)
    tile.note:SetPoint("TOPLEFT", 0, -4)
  end

  function P.TileRefresh(frame, w, h)
    tileW, tileH = w, h
    local c = core()
    local list = c.rows()
    local _, under, save = L.Summary(list)
    local deals = c.deOn() and c.deals() or nil
    -- the deals are worked out once, after this drawing
    if c.deOn() and deals == nil then c.dealsSoon() end
    local nD = deals and #deals or 0
    -- a wide tile puts the two parts side by side
    local wide = w >= 560 and #list > 0 and nD > 0
    local colW = wide and floor((w - 24) / 2) or w
    local n, nh = 0, 0
    local function head(x, y, l, r)
      nh = nh + 1
      local t = tile.heads[nh]
      t.r:ClearAllPoints(); t.r:SetPoint("TOPRIGHT", tile, "TOPLEFT", x + colW, -y)
      t.l:ClearAllPoints(); t.l:SetPoint("TOPLEFT", x, -y); t.l:SetPoint("RIGHT", t.r, "LEFT", -8, 0)
      t.l:SetText(l); t.r:SetText(r)
      t.l:Show(); t.r:Show()
    end
    local function put(x, y, id, str, key)
      n = n + 1
      local b = row(n)
      b.item = tostring(id)
      b:ClearAllPoints(); b:SetPoint("TOPLEFT", x, -y); b:SetWidth(colW)
      b.icon:SetTexture(c.itemIcon(id)); b.name:SetText(c.itemName(id))
      b.val:SetText(str); tcol(b.val, key)
      b:Show()
    end
    -- the rows each part gets: the list first, the deals at least one
    local room = floor((h - 18) / TROW)
    local a, d
    if wide or #list == 0 or nD == 0 then a, d = min(#list, room), min(nD, room)
    else
      room = floor((h - 36) / TROW)
      a = min(#list, max(1, room - min(nD, max(1, floor(room / 2)))))
      d = min(nD, max(0, room - a))
    end
    if a > 0 then
      head(0, 2, L.Active(c.db()).name:upper(), under > 0 and (under .. " under your limit" .. DOT .. "save " .. brief(save))
        or "none under your limit yet")
      for i = 1, a do
        local r = list[i]
        local id = tonumber(r.key) or r.key
        if r.gone then put(0, 18 + (i - 1) * TROW, id, "gone", "muted")
        elseif not r.now then put(0, 18 + (i - 1) * TROW, id, "no price", "muted")
        else
          local s = brief(r.now)
          if r.dist and not r.under then s = s .. DOT .. "+" .. floor(r.dist * 100 + 0.5) .. "%" end
          put(0, 18 + (i - 1) * TROW, id, s, r.under and "green" or "sub")
        end
      end
    end
    if d > 0 then
      local x, y = wide and colW + 24 or 0, (wide or a == 0) and 0 or 18 + a * TROW
      head(x, y + 2, "DISENCHANT DEALS", nD .. (nD == 1 and " deal" or " deals"))
      for i = 1, d do put(x, y + 18 + (i - 1) * TROW, deals[i].id, "+" .. brief(deals[i].profit), "green") end
    end
    for i = n + 1, #tile.rows do tile.rows[i]:Hide(); tile.rows[i].item = nil end
    for i = nh + 1, 2 do tile.heads[i].l:Hide(); tile.heads[i].r:Hide() end
    tile.note:SetShown(n == 0)
    tile.note:SetWidth(w); tile.note:SetHeight(max(14, h - 4))
    tile.note:SetText("Your list is empty. Right-click any item in Midas and pick Add to shopping list, then set the most you want to pay.")
  end

  -- the tile alone is drawn again, shortly after a change and only while it is seen
  function P.TileChanged()
    if queued or not (tile and tileW and tile:IsVisible()) then return end
    queued = core().later(0.3, function()
      queued = nil
      if tile:IsVisible() then pcall(P.TileRefresh, tile, tileW, tileH) end
    end)
  end
end

-- the module's data changed: the open tab is drawn again
function P.Changed()
  if shown and ui then pcall(ui.RequestRefresh) end
  P.TileChanged()
end

function P.Shown() return shown end

-- the parts the tests reach
P._parts = function()
  return { side = side, head = head, cards = cards, tools = tools, tbl = tbl, io = io }
end
