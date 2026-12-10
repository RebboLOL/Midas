-- Midas – Theme: design tokens + flat UI component factory (2026 reskin)
-- One source of truth for colors, fonts and reusable widgets. Everything visual
-- (window, tabs, cards, rows, inputs, tooltip, minimap) is built from here.
local ADDON, M = ...
M = M.__midas; if not M then return end
local T = {}
M.Theme = T

local WHITE = "Interface\\Buttons\\WHITE8X8"

-- ---- Fonts (bundled Inter, graceful fallback to a built-in font) -----------
-- the folder this file loads from: Midas in one folder, Midas_UI when split
local FONT_DIR = "Interface\\AddOns\\" .. (ADDON or "Midas") .. "\\Fonts\\"
local probe = UIParent:CreateFontString(nil, "BACKGROUND")
local function norm(s) return s and s:lower():gsub("/", "\\") or "" end
local function loadable(path)
  probe:SetFont(path, 12, "")
  return norm(probe:GetFont()) == norm(path)
end
local function fontOr(file, fallback)
  local p = FONT_DIR .. file
  if loadable(p) then return p end
  return fallback
end
T.FONT      = fontOr("Inter-Regular.ttf",  "Fonts\\ARIALN.TTF")
T.FONT_MED  = fontOr("Inter-Medium.ttf",   T.FONT)
T.FONT_SEMI = fontOr("Inter-SemiBold.ttf", T.FONT_MED)
-- Inter has no Chinese/Korean glyphs: on those clients use the game's own
-- font so item and character names don't render as boxes (#cjk)
local LOCALE = GetLocale and GetLocale()
if LOCALE == "zhTW" or LOCALE == "zhCN" or LOCALE == "koKR" then
  local sys = STANDARD_TEXT_FONT or (GameFontNormal and GameFontNormal:GetFont())
  if sys then T.FONT, T.FONT_MED, T.FONT_SEMI = sys, sys, sys; T.CJK = true end
end

-- The game's CJK fonts lack some typographic signs Inter has (the chip arrow
-- among them): on those clients they are swapped for plain ASCII (#cjkglyph)
local GLYPH_SUB = {
  ["\226\128\186"] = ">",  ["\226\128\185"] = "<",    -- single guillemets
  ["\194\187"]     = ">",  ["\194\171"]     = "<",    -- double guillemets
  ["\226\137\164"] = "<=", ["\226\137\165"] = ">=",   -- less/greater or equal
  ["\226\134\148"] = "<>", ["\226\128\158"] = '"',    -- left-right arrow, low quote
  ["\226\136\146"] = "-",  ["\226\128\147"] = "-",    -- minus sign, en dash
  ["\226\128\148"] = "-",                             -- em dash
}
local function safeText(s)
  if type(s) ~= "string" or not s:find("[\194\226]") then return s end
  for k, v in pairs(GLYPH_SUB) do s = s:gsub(k, v) end -- keys hold no pattern magic
  return s
end
T.SafeText = T.CJK and safeText or function(s) return s end

-- ---- Color tokens (r, g, b [, a], range 0..1) ------------------------------
-- The Midas gold theme: everything the addon touches turns to gold. Warm, dark
-- treasury backgrounds, gold hairlines, and the price/value lines themselves in
-- gold ("teal" keeps its token name for compatibility but IS the Midas gold).
-- Cool blue is the counterweight for secondary statistics (floor MA, trimmed
-- days); green/red/purple keep their buy/sell/Fair semantics untouched.
T.C = {
  bg0      = { 0.070, 0.061, 0.045 }, -- app background (dark treasury)
  bg1      = { 0.096, 0.084, 0.061 }, -- card / panel
  bg2      = { 0.126, 0.110, 0.078 }, -- header / hover / button
  border   = { 0.27,  0.22,  0.13  }, -- gold hairline
  borderlt = { 0.45,  0.37,  0.20  }, -- brighter gold edge / scrollthumb
  accent   = { 0.91,  0.70,  0.29  }, -- gold brand / active / score
  green    = { 0.36,  0.82,  0.47  }, -- buy / cheap
  red      = { 0.94,  0.39,  0.35  }, -- sell / expensive
  blue     = { 0.44,  0.64,  0.92  }, -- cool contrast: floor MA, trimmed days, Gear class
  teal     = { 0.99,  0.80,  0.38  }, -- the Midas touch: price & value lines in gold
  mint     = { 0.20,  0.88,  0.74  }, -- Crafting asset class (the old teal)
  purple   = { 0.62,  0.55,  0.98  }, -- gold tied up in active auctions
  neutral  = { 0.95,  0.52,  0.80  }, -- rose: own scans at a neutral AH (chart line)
  -- brightened 1.2.14 after "everything too grey" feedback: the hierarchy
  -- keeps its three steps, each step just sits higher above the background
  text     = { 0.97,  0.95,  0.90  }, -- primary text (warm ivory)
  sub      = { 0.76,  0.72,  0.62  }, -- secondary text / labels
  muted    = { 0.52,  0.48,  0.39  }, -- tertiary / hints
}
T.SIZE = { h1 = 16, h2 = 12, body = 12, small = 11, tiny = 10 }

-- flat backdrop: solid fill + 1px solid border (set colors via SetBackdrop*)
T.FLAT = {
  bgFile = WHITE, edgeFile = WHITE, tile = false, edgeSize = 1,
  insets = { left = 1, right = 1, top = 1, bottom = 1 },
}

local function u(c) return c[1], c[2], c[3], c[4] or 1 end
T.Unpack = u

-- ---- Fonts on font strings --------------------------------------------------
-- The window resizes for real instead of scaling, so the layout keeps its
-- pixels; only the TEXT follows the "Text size" setting (config.fontScale,
-- 90-130 %). RegFont remembers each font string's base font and size, so a
-- new text size reaches everything already built (#fontscale). fixed = true
-- keeps the base size (texts that mirror the game's own tooltip font).
T.fontScale = 1
T.FONT_SCALE_MIN, T.FONT_SCALE_MAX = 0.9, 1.3
local fontReg = setmetatable({}, { __mode = "k" })
local relayout = {}
local function scaled(size)
  size = size or T.SIZE.body
  local k = T.fontScale
  if k == 1 then return size end
  local s = size * k
  if s < 9 and size >= 9 then s = 9 end   -- the 9 pt readability floor holds at any size
  return math.floor(s * 2 + 0.5) / 2      -- half-point steps
end
T.Scaled = scaled

function T.RegFont(fs, font, size, fixed)
  fs._mFont, fs._mSize = font, size
  if fixed then fontReg[fs] = nil else fontReg[fs] = true end
  fs:SetFont(font, fixed and size or scaled(size), "")
  -- CJK clients: this font string filters its own text (instance field only,
  -- the shared FontString methods stay untouched)
  if T.CJK and not fs._midasSafe and fs.GetObjectType and fs:GetObjectType() == "FontString" then
    fs._midasSafe = true
    local set = fs.SetText
    fs.SetText = function(self, s) return set(self, safeText(s)) end
  end
end

-- Widgets that size themselves from their text measure again after a new
-- text size; fn runs once the fonts carry it.
function T.OnFontScale(fn) relayout[#relayout + 1] = fn end

-- A one-line label with a fixed room (column header, tag): at a large text
-- size it steps back towards its 100 % size instead of running into its
-- neighbour. Call after SetText; it follows later text size changes itself.
local function fitNow(fs)
  local base, w = fs._mSize, fs._mFit
  local size = scaled(base)
  fs:SetFont(fs._mFont, size, "")
  if T.fontScale <= 1 or not w or w <= 0 then return end
  local nat = (fs.GetUnboundedStringWidth or fs.GetStringWidth)(fs) or 0
  if nat > w then fs:SetFont(fs._mFont, math.max(base, math.floor(size * w / nat * 2) / 2), "") end
end
function T.FitLabel(fs, w)
  if not fs._mSize then return end
  local first = fs._mFit == nil
  fs._mFit = w
  fitNow(fs)
  if first then T.OnFontScale(function() fitNow(fs) end) end
end

-- Set the text size (1 = 100 %, 5 % steps); returns true when it changed.
function T.SetFontScale(v)
  v = tonumber(v) or 1
  v = math.max(T.FONT_SCALE_MIN, math.min(T.FONT_SCALE_MAX, v))
  v = math.floor(v * 20 + 0.5) / 20
  if v == T.fontScale then return false end
  T.fontScale = v
  for fs in pairs(fontReg) do fs:SetFont(fs._mFont, scaled(fs._mSize), "") end
  for _, fn in ipairs(relayout) do
    local ok, err = pcall(fn)
    if not ok and geterrorhandler then geterrorhandler()(err) end
  end
  return true
end

-- ---- Text ------------------------------------------------------------------
function T.Text(parent, size, colorKey, variant, fixed)
  local fs = parent:CreateFontString(nil, "OVERLAY")
  T.RegFont(fs, variant or T.FONT, size or T.SIZE.body, fixed)
  fs:SetWordWrap(false)
  if colorKey then fs:SetTextColor(u(T.C[colorKey])) end
  return fs
end

-- ---- Flat surface / card ---------------------------------------------------
function T.Surface(parent, fillKey, borderKey)
  local fr = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  fr:SetBackdrop(T.FLAT)
  fr:SetBackdropColor(u(T.C[fillKey or "bg1"]))
  fr:SetBackdropBorderColor(u(T.C[borderKey or "border"]))
  return fr
end

-- ---- Borderless filled frame (soft panel, no hard outline) -----------------
function T.Fill(parent, fillKey)
  local fr = CreateFrame("Frame", nil, parent)
  local bg = fr:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints(); bg:SetColorTexture(u(T.C[fillKey or "bg1"]))
  fr.bg = bg
  return fr
end

-- ---- Flat button -----------------------------------------------------------
function T.Button(parent, text, w, h)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w or 100, h or 22)
  b:SetBackdrop(T.FLAT)
  b:SetBackdropColor(u(T.C.bg2))
  b:SetBackdropBorderColor(u(T.C.border))
  local fs = b:CreateFontString(nil, "OVERLAY")
  T.RegFont(fs, T.FONT_MED, T.SIZE.body); fs:SetPoint("CENTER", 0, 0)
  fs:SetTextColor(u(T.C.text)); fs:SetText(text or "")
  b.text = fs
  b:SetScript("OnEnter", function(self)
    self:SetBackdropColor(0.19, 0.165, 0.115, 1)
    self:SetBackdropBorderColor(u(T.C.accent))
    fs:SetTextColor(u(T.C.accent))
  end)
  b:SetScript("OnLeave", function(self)
    self:SetBackdropColor(u(T.C.bg2))
    self:SetBackdropBorderColor(u(T.C.border))
    fs:SetTextColor(u(T.C.text))
  end)
  return b
end

-- ---- Link chip: one page of an item ("Craft tree  ›") ----------------------
-- A compact pill in the destination's color: dot, label, an optional muted
-- count and the arrow. Tinted fill and hairline at rest, lit on hover. The
-- caller sets OnClick (both mouse buttons are registered) and may hook
-- OnEnter/OnLeave; chip:Set(label, extra, colorKey, noArrow) re-labels it and
-- returns the new width. compact = no dot, tighter padding (narrow cards).
local CHIP_DOT = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
function T.Chip(parent, h, compact)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetHeight(h or 20)
  b:SetBackdrop(T.FLAT)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  local dot = b:CreateTexture(nil, "OVERLAY")
  dot:SetTexture(CHIP_DOT); dot:SetSize(7, 7); dot:SetPoint("LEFT", 8, 0)
  local fs = b:CreateFontString(nil, "OVERLAY")
  T.RegFont(fs, T.FONT_MED, T.SIZE.small)
  if compact then dot:Hide(); fs:SetPoint("LEFT", 7, 0) else fs:SetPoint("LEFT", dot, "RIGHT", 6, 0) end
  local ex = b:CreateFontString(nil, "OVERLAY")
  T.RegFont(ex, T.FONT_MED, T.SIZE.tiny); ex:SetPoint("LEFT", fs, "RIGHT", 5, 0)
  local ar = b:CreateFontString(nil, "OVERLAY")
  T.RegFont(ar, T.FONT_SEMI, T.SIZE.body); ar:SetPoint("RIGHT", compact and -6 or -8, 1); ar:SetText("\226\128\186")
  b.dot, b.fs, b.ex, b.ar, b.compact = dot, fs, ex, ar, compact
  b.col = T.C.accent
  function b:Paint(hot)
    local c = self.col
    self:SetBackdropColor(c[1], c[2], c[3], hot and 0.24 or (self.filled and 0.16 or 0.08))
    self:SetBackdropBorderColor(c[1], c[2], c[3], hot and 1 or 0.5)
    dot:SetVertexColor(c[1], c[2], c[3], 1)
    if hot then fs:SetTextColor(c[1], c[2], c[3]) else fs:SetTextColor(u(T.C.text)) end
    ex:SetTextColor(u(hot and T.C.sub or T.C.muted))
    ar:SetTextColor(c[1], c[2], c[3], hot and 1 or 0.8)
  end
  function b:Set(label, extra, colorKey, noArrow)
    self.col = T.C[colorKey or "accent"] or T.C.accent
    fs:SetText(label or "")
    ex:SetText(extra or "")
    ex:SetShown(extra ~= nil and extra ~= "")
    ar:SetShown(not noArrow)
    local w = (self.compact and 7 or (8 + 7 + 6)) + (fs:GetStringWidth() or 0)
    if extra and extra ~= "" then w = w + 5 + (ex:GetStringWidth() or 0) end
    w = w + (noArrow and (self.compact and 7 or 10) or (self.compact and 17 or 20))
    w = math.floor(w + 0.5)
    self:SetWidth(w)
    self.w = w
    self:Paint(self:IsMouseOver())
    return w
  end
  b:SetScript("OnEnter", function(self) self:Paint(true) end)
  b:SetScript("OnLeave", function(self) self:Paint(false) end)
  return b
end

-- ---- Flat checkbox ---------------------------------------------------------
function T.Checkbox(parent, label, onToggle)
  local b = CreateFrame("Button", nil, parent)
  local box = CreateFrame("Frame", nil, b, "BackdropTemplate")
  box:SetSize(15, 15); box:SetPoint("LEFT", 0, 0)
  box:SetBackdrop(T.FLAT); box:SetBackdropColor(u(T.C.bg0)); box:SetBackdropBorderColor(u(T.C.borderlt))
  local check = box:CreateTexture(nil, "OVERLAY")
  check:SetColorTexture(u(T.C.accent)); check:SetSize(7, 7); check:SetPoint("CENTER"); check:Hide()
  local fs = b:CreateFontString(nil, "OVERLAY")
  T.RegFont(fs, T.FONT, T.SIZE.body); fs:SetPoint("LEFT", box, "RIGHT", 6, 0)
  fs:SetText(label or ""); fs:SetTextColor(u(T.C.sub))
  local function fit() b:SetSize(23 + math.floor(fs:GetStringWidth() + 0.5), 18) end
  fit()
  T.OnFontScale(fit)
  b.checked = false
  function b:SetChecked(v)
    self.checked = v and true or false
    check:SetShown(self.checked)
    if self.checked then fs:SetTextColor(u(T.C.text)) else fs:SetTextColor(u(T.C.sub)) end
  end
  b:SetScript("OnClick", function(self)
    self:SetChecked(not self.checked)
    if onToggle then onToggle(self.checked) end
  end)
  b:SetScript("OnEnter", function() box:SetBackdropBorderColor(u(T.C.accent)) end)
  b:SetScript("OnLeave", function() box:SetBackdropBorderColor(u(T.C.borderlt)) end)
  return b
end

-- ---- Segmented toggle (the active option is highlighted) -------------------
function T.Segment(parent, options, onSelect)
  local frame = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  frame:SetBackdrop(T.FLAT); frame:SetBackdropColor(u(T.C.bg0)); frame:SetBackdropBorderColor(u(T.C.border))
  local seg = { frame = frame, buttons = {}, current = nil }
  local h = 20
  for i, opt in ipairs(options) do
    local b = CreateFrame("Button", nil, frame)
    local fs = b:CreateFontString(nil, "OVERLAY")
    T.RegFont(fs, T.FONT_MED, T.SIZE.small); fs:SetPoint("CENTER", 0, 0); fs:SetText(opt.label)
    local bg = b:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints()
    bg:SetColorTexture(T.C.accent[1], T.C.accent[2], T.C.accent[3], 0.22); bg:Hide()
    b.fs, b.bg, b.key = fs, bg, opt.key
    b:SetScript("OnClick", function() seg:Select(opt.key); if onSelect then onSelect(opt.key) end end)
    b:SetScript("OnEnter", function() if seg.current ~= opt.key then fs:SetTextColor(u(T.C.text)) end end)
    b:SetScript("OnLeave", function() if seg.current ~= opt.key then fs:SetTextColor(u(T.C.sub)) end end)
    seg.buttons[i] = b
  end
  -- each option as wide as its label; again after a new text size
  function seg:Layout()
    local x = 2
    for _, b in ipairs(self.buttons) do
      local w = math.floor(b.fs:GetStringWidth() + 0.5) + 18
      b:SetSize(w, h); b:ClearAllPoints(); b:SetPoint("LEFT", x, 0)
      x = x + w
    end
    frame:SetSize(x + 2, h + 4)
  end
  seg:Layout()
  T.OnFontScale(function() seg:Layout() end)
  function seg:Select(key)
    self.current = key
    for _, b in ipairs(self.buttons) do
      if b.key == key then b.bg:Show(); b.fs:SetTextColor(u(T.C.accent))
      else b.bg:Hide(); b.fs:SetTextColor(u(T.C.sub)) end
    end
  end
  return seg
end

-- ---- Close (x) glyph -------------------------------------------------------
function T.Close(parent)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(24, 24)
  local fs = b:CreateFontString(nil, "OVERLAY")
  T.RegFont(fs, T.FONT_MED, 17); fs:SetPoint("CENTER", 0, 0)
  fs:SetText("\195\151") -- multiplication sign as a clean close glyph
  fs:SetTextColor(u(T.C.sub))
  b.text = fs
  b:SetScript("OnEnter", function() fs:SetTextColor(u(T.C.red)) end)
  b:SetScript("OnLeave", function() fs:SetTextColor(u(T.C.sub)) end)
  return b
end

-- ---- Divider (1px line); caller sets the two end points --------------------
function T.Divider(parent, colorKey)
  local t = parent:CreateTexture(nil, "ARTWORK")
  t:SetColorTexture(u(T.C[colorKey or "border"]))
  t:SetHeight(1)
  return t
end

-- ---- Tab bar (underline marks the active tab) ------------------------------
-- bar.buttons[i] is the button of tab i: the labels given here are tabs 1..n,
-- bar:SetTabs makes the buttons of later tabs. bar:Select(i) marks tab i.
-- Without SetTabs the bar shows tabs 1..n in index order and the extra
-- buttons (AddButton: "More") after them.
-- bar:SetTabs(list, moreAt, spill): the tabs the bar shows, in this order,
--   list = { { index = i, label = text, free = true|nil }, ... }; a tab not in
--   the list has no button in the bar. The extra buttons come after the first
--   moreAt entries (nil: after all of them). spill = true: where even the
--   tightest padding at 100 % text size is too wide, the last free tabs leave
--   the bar for the shown row only (bar.spilled[i] = true, then bar.onSpill()).
--   bar:SetTabs(nil) goes back to the index order.
-- bar.onRight(i, button): a right-click on tab i
-- bar.onLaid(): after the bar was laid out again (widths may have changed)
function T.TabBar(parent, labels, onSelect)
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetHeight(28)
  local bar = { frame = frame, buttons = {}, current = 1, spilled = {}, free = {} }
  local nCore = #labels
  local function newTab(i, label)
    local b = CreateFrame("Button", nil, frame)
    local fs = b:CreateFontString(nil, "OVERLAY")
    T.RegFont(fs, T.FONT_MED, 13); fs:SetPoint("CENTER", 0, 1); fs:SetText(label)
    local tw = math.floor(fs:GetStringWidth() + 0.5) + 22
    b:SetSize(tw, 28)
    local ul = b:CreateTexture(nil, "OVERLAY")
    ul:SetColorTexture(u(T.C.accent)); ul:SetHeight(2)
    ul:SetPoint("BOTTOMLEFT", 5, 2); ul:SetPoint("BOTTOMRIGHT", -5, 2); ul:Hide()
    b.fs, b.ul, b.textW, b.index, b._vis = fs, ul, tw - 22, i, true
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnClick", function(self, mouse)
      if mouse == "RightButton" then
        if bar.onRight then bar.onRight(i, self) end
        return
      end
      onSelect(i)
    end)
    b:SetScript("OnEnter", function() if not b.active then fs:SetTextColor(u(T.C.text)) end end)
    b:SetScript("OnLeave", function() if not b.active then fs:SetTextColor(u(T.C.sub)) end end)
    bar.buttons[i] = b
    return b, tw
  end
  local x = 0
  for i, label in ipairs(labels) do
    local b, tw = newTab(i, label)
    b:SetPoint("LEFT", x, 0)
    x = x + tw + 8
  end
  frame:SetWidth(math.max(x - 8, 1))
  -- extra buttons after the tabs (AddButton: "More"); they are no tabs and
  -- keep no index of their own
  bar.extra = {}
  -- the buttons the bar shows, in order: the tabs (index order, or the order
  -- of SetTabs) with the extras shown at their place
  local function laid(self)
    local out = {}
    local function extras()
      for _, b in ipairs(self.extra) do if not b.hidden then out[#out + 1] = b end end
    end
    if self.order then
      local at = self.moreAt or #self.order
      if at <= 0 then extras() end
      for k, i in ipairs(self.order) do
        local b = self.buttons[i]
        if b and not b.hidden and not self.spilled[i] then out[#out + 1] = b end
        if k == at then extras() end
      end
    else
      for i = 1, nCore do
        local b = self.buttons[i]
        if b and not b.hidden then out[#out + 1] = b end
      end
      extras()
    end
    return out
  end
  -- each tab button shown or hidden as the order says (not loaded, not in
  -- the order or spilled: hidden); only a change touches the button
  local function sync(self)
    local inOrder
    if self.order then
      inOrder = {}
      for _, i in ipairs(self.order) do inOrder[i] = true end
    end
    for i, b in pairs(self.buttons) do
      local vis
      if inOrder then vis = inOrder[i] == true else vis = i <= nCore end
      vis = vis and not b.hidden and not self.spilled[i]
      if b._vis ~= vis then b._vis = vis; b:SetShown(vis) end
    end
  end
  -- the tabs that leave the shown row when even 10 px padding, 3 px apart,
  -- at 100 % text size is too wide: the last free ones first. "More" (the
  -- first extra button) counts as shown once anything leaves. True when the
  -- set changed.
  local function spill(self, maxW)
    local was, now = self.spilled, {}
    if self.order and self.spill and maxW then
      local function w100(b)
        b.fs:SetFont(T.FONT_MED, 13, "")
        return math.floor(b.fs:GetStringWidth() + 0.5) + 10
      end
      local total, n, free = 0, 0, {}
      for _, i in ipairs(self.order) do
        local b = self.buttons[i]
        if b and not b.hidden then
          b._w100 = w100(b)
          total, n = total + b._w100, n + 1
          if self.free[i] then free[#free + 1] = i end
        end
      end
      local more = self.extra[1]
      for _, b in ipairs(self.extra) do
        if not b.hidden then total, n = total + w100(b), n + 1 end
      end
      local moreIn = not (more and more.hidden)
      local function wide() return total + 3 * (n - 1) > maxW end
      while wide() and #free > 0 do
        local i = table.remove(free)
        now[i] = true
        total, n = total - self.buttons[i]._w100, n - 1
        if not moreIn and more then
          moreIn = true
          total, n = total + w100(more), n + 1
        end
      end
    end
    self.spilled = now
    for i in pairs(was) do if not now[i] then return true end end
    for i in pairs(now) do if not was[i] then return true end end
    return false
  end
  -- squeeze the padding until the bar fits into maxW; only when even the
  -- tightest padding is too wide (a large text size) do the labels shrink,
  -- never below their 100 % size. Hidden tabs take no room.
  local function fitRow(self, maxW)
    local list = laid(self)
    local n = #list
    for _, b in ipairs(list) do
      b.fs:SetFont(T.FONT_MED, scaled(13), "")
      b.textW = math.floor(b.fs:GetStringWidth() + 0.5)
    end
    local function place(pad, gap)
      local bx = 0
      for _, b in ipairs(list) do
        b:SetWidth(b.textW + pad); b:ClearAllPoints(); b:SetPoint("LEFT", bx, 0)
        bx = bx + b.textW + pad + gap
      end
      self.frame:SetWidth(math.max(bx - gap, 1))
    end
    for _, pg in ipairs({ { 22, 8 }, { 18, 6 }, { 14, 5 }, { 12, 4 }, { 10, 3 } }) do
      local w = 0
      for _, b in ipairs(list) do w = w + b.textW + pg[1] end
      w = w + pg[2] * (n - 1)
      if w <= maxW or pg[1] == 10 then
        if w > maxW and T.fontScale > 1 then
          local text = w - 10 * n - 3 * (n - 1)
          local size = math.max(13, scaled(13) * (maxW - (w - text)) / text)
          for _, b in ipairs(list) do
            b.fs:SetFont(T.FONT_MED, math.floor(size * 2) / 2, "")
            b.textW = math.floor(b.fs:GetStringWidth() + 0.5)
          end
          w = 0
          for _, b in ipairs(list) do w = w + b.textW + 10 end
          w = w + 3 * (n - 1)
        end
        place(pg[1], pg[2])
        return w
      end
    end
  end
  function bar:Fit(maxW)
    self._maxW = maxW
    local moved = spill(self, maxW)
    sync(self)
    local w = fitRow(self, maxW)
    if self.onLaid then self.onLaid() end
    if moved and self.onSpill then self.onSpill() end
    return w
  end
  T.OnFontScale(function() bar:Fit(bar._maxW or math.huge) end)
  -- lay the bar out again after a tab or extra button came or went
  local function refit(self)
    if self._maxW then self:Fit(self._maxW); return end
    sync(self)
    local bx = 0
    for _, b in ipairs(laid(self)) do
      b:ClearAllPoints(); b:SetPoint("LEFT", bx, 0)
      bx = bx + b:GetWidth() + 8
    end
    self.frame:SetWidth(math.max(bx - 8, 1))
  end
  -- a tab whose file is not loaded: no button, no gap
  function bar:SetTabShown(i, shown)
    local b = self.buttons[i]
    if not b then return end
    local hidden = not shown
    if (b.hidden or false) == hidden then return end
    b.hidden = hidden or nil
    refit(self)
  end
  function bar:SetTabs(list, moreAt, spillOK)
    local sig
    if list then
      local parts = {}
      for _, e in ipairs(list) do
        parts[#parts + 1] = tostring(e.index) .. "=" .. tostring(e.label) .. (e.free and "*" or "")
      end
      sig = table.concat(parts, ",") .. "|" .. tostring(moreAt) .. "|" .. tostring(spillOK and true or false)
    end
    if sig == self._tabsSig then return false end
    self._tabsSig = sig
    if not list then
      self.order, self.moreAt, self.spill, self.free, self.spilled = nil, nil, nil, {}, {}
    else
      local order, free = {}, {}
      for _, e in ipairs(list) do
        local i = e.index
        local b = self.buttons[i]
        if not b then
          b = newTab(i, e.label or tostring(i))
          b.fs:SetTextColor(u(T.C.sub))
        elseif e.label and b.fs:GetText() ~= e.label then
          b.fs:SetText(e.label)
          b.textW = math.floor(b.fs:GetStringWidth() + 0.5)
          b:SetWidth(b.textW + 22)
        end
        order[#order + 1] = i
        free[i] = e.free and true or nil
      end
      self.order, self.moreAt, self.spill, self.free = order, moreAt, spillOK and true or nil, free
    end
    self:Select(self.current)
    refit(self)
    return true
  end
  function bar:Select(i)
    local sel = self.buttons[i]
    if sel and sel.hidden then return end
    self.current = i
    for j, b in pairs(self.buttons) do
      b.active = (j == i)
      if b.active then b.fs:SetTextColor(u(T.C.text)); b.ul:Show()
      else b.fs:SetTextColor(u(T.C.sub)); b.ul:Hide() end
    end
  end
  -- a button after the tabs (e.g. "More"): looks like a tab, keeps no index;
  -- b:SetLabel(text), b:SetActive(on) (underline), b:SetShownInBar(on)
  function bar:AddButton(label, onClick)
    local b = CreateFrame("Button", nil, frame)
    local fs = b:CreateFontString(nil, "OVERLAY")
    T.RegFont(fs, T.FONT_MED, 13); fs:SetPoint("CENTER", 0, 1); fs:SetText(label)
    local ul = b:CreateTexture(nil, "OVERLAY")
    ul:SetColorTexture(u(T.C.accent)); ul:SetHeight(2)
    ul:SetPoint("BOTTOMLEFT", 5, 2); ul:SetPoint("BOTTOMRIGHT", -5, 2); ul:Hide()
    b.fs, b.ul = fs, ul
    b.textW = math.floor(fs:GetStringWidth() + 0.5)
    b:SetSize(b.textW + 22, 28)
    fs:SetTextColor(u(T.C.sub))
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnClick", function(self, mouse) if onClick then onClick(self, mouse) end end)
    b:SetScript("OnEnter", function() if not b.active then fs:SetTextColor(u(T.C.text)) end end)
    b:SetScript("OnLeave", function() if not b.active then fs:SetTextColor(u(T.C.sub)) end end)
    local bar = self
    function b:SetLabel(text)
      if fs:GetText() == text then return end
      fs:SetText(text)
      b.textW = math.floor(fs:GetStringWidth() + 0.5)
      b:SetWidth(b.textW + 22)
      if not b.hidden then refit(bar) end
    end
    function b:SetActive(on)
      b.active = on and true or nil
      if on then fs:SetTextColor(u(T.C.text)); ul:Show()
      else fs:SetTextColor(u(T.C.sub)); ul:Hide() end
    end
    function b:SetShownInBar(on)
      local hidden = not on
      if (b.hidden or false) == hidden then return end
      b.hidden = hidden or nil
      b:SetShown(on)
      refit(bar)
    end
    self.extra[#self.extra + 1] = b
    refit(self)
    return b
  end
  bar:Select(1)
  return bar
end

-- ---- Search input (icon + placeholder, flat) -------------------------------
function T.Input(parent, w, h, placeholder, onChanged)
  local box = T.Surface(parent, "bg0", "border")
  box:SetSize(w or 220, h or 22)
  local icon = box:CreateTexture(nil, "OVERLAY")
  icon:SetTexture("Interface\\Common\\UI-Searchbox-Icon")
  icon:SetSize(14, 14); icon:SetPoint("LEFT", 7, -1)
  icon:SetVertexColor(0.78, 0.76, 0.70)
  local edit = CreateFrame("EditBox", nil, box)
  edit:SetPoint("LEFT", icon, "RIGHT", 6, 1); edit:SetPoint("RIGHT", -22, 0)
  edit:SetHeight((h or 22) - 2)
  T.RegFont(edit, T.FONT, T.SIZE.body); edit:SetTextColor(u(T.C.text))
  edit:SetAutoFocus(false)
  local ph = box:CreateFontString(nil, "OVERLAY")
  T.RegFont(ph, T.FONT, T.SIZE.body); ph:SetPoint("LEFT", edit, "LEFT", 1, 0)
  ph:SetPoint("RIGHT", edit, "RIGHT", 0, 0); ph:SetJustifyH("LEFT"); ph:SetWordWrap(false)
  ph:SetTextColor(u(T.C.muted)); ph:SetText(placeholder or "")
  -- clear (x) button, shown only while there is text
  local clear = CreateFrame("Button", nil, box)
  clear:SetSize(16, (h or 22) - 4); clear:SetPoint("RIGHT", -4, 0)
  local cx = clear:CreateFontString(nil, "OVERLAY")
  T.RegFont(cx, T.FONT_MED, 13); cx:SetPoint("CENTER", 0, 0)
  cx:SetText("\195\151"); cx:SetTextColor(u(T.C.muted))
  clear:Hide()
  clear:SetScript("OnEnter", function() cx:SetTextColor(u(T.C.red)) end)
  clear:SetScript("OnLeave", function() cx:SetTextColor(u(T.C.muted)) end)
  clear:SetScript("OnClick", function() edit:SetText("") end)
  box.clear = clear
  edit:SetScript("OnTextChanged", function(self)
    local txt = self:GetText() or ""
    ph:SetShown(txt == "")
    clear:SetShown(txt ~= "")
    if onChanged then onChanged(txt) end
  end)
  edit:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
  edit:SetScript("OnEditFocusGained", function() box:SetBackdropBorderColor(u(T.C.accent)) end)
  edit:SetScript("OnEditFocusLost", function() box:SetBackdropBorderColor(u(T.C.border)) end)
  box.edit = edit
  return box
end

-- ---- Horizontal slider (house style) ---------------------------------------
-- Thin track, accent fill, square knob; INTEGER steps in [minV, maxV].
-- onChange(value, done) fires per step while dragging (done = false) and once
-- more on release (done = true) - commit expensive work on done only.
function T.Slider(parent, width, minV, maxV, onChange)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(width, 18)
  f:EnableMouse(true)
  local track = f:CreateTexture(nil, "BACKGROUND")
  track:SetColorTexture(u(T.C.border))
  track:SetPoint("LEFT", 0, 0); track:SetPoint("RIGHT", 0, 0); track:SetHeight(2)
  -- one faint tick per step, so the scale reads at a glance
  if maxV - minV <= 24 then
    for v = minV, maxV do
      local tick = f:CreateTexture(nil, "BORDER")
      tick:SetColorTexture(u(T.C.borderlt))
      tick:SetSize(1, 5)
      tick:SetPoint("LEFT", (v - minV) / math.max(1, maxV - minV) * (width - 8) + 3.5, 0)
    end
  end
  local fill = f:CreateTexture(nil, "ARTWORK")
  fill:SetColorTexture(T.C.accent[1], T.C.accent[2], T.C.accent[3], 0.9)
  fill:SetPoint("LEFT", 0, 0); fill:SetHeight(2); fill:SetWidth(1)
  local knob = f:CreateTexture(nil, "OVERLAY")
  knob:SetColorTexture(u(T.C.text))
  knob:SetSize(8, 14)
  f.value = minV
  local function place()
    local frac = (f.value - minV) / math.max(1, maxV - minV)
    local x = frac * (width - 8)
    knob:ClearAllPoints()
    knob:SetPoint("LEFT", f, "LEFT", x, 0)
    fill:SetWidth(math.max(1, x + 4))
  end
  function f:Set(v, fire)
    v = math.max(minV, math.min(maxV, math.floor((tonumber(v) or minV) + 0.5)))
    local changed = v ~= self.value
    self.value = v
    place()
    if fire and changed and onChange then onChange(v, true) end
  end
  f:SetScript("OnMouseDown", function(self) self.dragging = true end)
  f:SetScript("OnUpdate", function(self)
    if not self.dragging then return end
    if not IsMouseButtonDown("LeftButton") then
      self.dragging = false
      if onChange then onChange(self.value, true) end
      return
    end
    local scale = self:GetEffectiveScale()
    local cx = GetCursorPosition() / scale - (self:GetLeft() or 0)
    local frac = math.max(0, math.min(1, cx / width))
    local v = math.floor(minV + frac * (maxV - minV) + 0.5)
    if v ~= self.value then
      self.value = v
      place()
      if onChange then onChange(v, false) end
    end
  end)
  place()
  return f
end

-- ---- Slim down a FauxScrollFrame scrollbar ---------------------------------
function T.StyleScrollbar(scrollName)
  local sb = _G[scrollName .. "ScrollBar"]
  if not sb then return end
  local up   = _G[scrollName .. "ScrollBarScrollUpButton"]
  local down = _G[scrollName .. "ScrollBarScrollDownButton"]
  if up   then up:SetAlpha(0);   up:EnableMouse(false)   end
  if down then down:SetAlpha(0); down:EnableMouse(false) end
  local thumb = sb.GetThumbTexture and sb:GetThumbTexture()
  if thumb then thumb:SetColorTexture(u(T.C.borderlt)); thumb:SetWidth(6) end
  sb:SetWidth(8)
end

-- ---- Methodology help tooltip ----------------------------------------------
-- Wire an explanatory GameTooltip onto any frame/button so users can see HOW a
-- number is derived: T.HelpTip(frame, "Title", { "line one", "line two" }).
-- Each entry in `lines` is a whole PARAGRAPH (no hand-placed breaks): the tooltip
-- wraps it at a fixed minimum width, so the text reads as clean flowing blocks.
-- An empty string renders as a paragraph spacer.
function T.HelpTip(owner, title, lines, anchor)
  if not (owner and owner.HookScript) then return owner end
  if owner.EnableMouse then owner:EnableMouse(true) end
  owner:HookScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, anchor or "ANCHOR_RIGHT")
    GameTooltip:SetMinimumWidth(300)
    GameTooltip:AddLine(T.SafeText(title or ""), u(T.C.accent))
    for _, ln in ipairs(lines or {}) do
      if ln == "" then
        GameTooltip:AddLine(" ")                     -- explicit paragraph spacer
      else
        GameTooltip:AddLine(T.SafeText(ln), T.C.sub[1], T.C.sub[2], T.C.sub[3], true) -- wrap
      end
    end
    GameTooltip:Show()
  end)
  owner:HookScript("OnLeave", function()
    GameTooltip:SetMinimumWidth(0)
    GameTooltip:Hide()
  end)
  return owner
end

-- Shared copy for the price-method tooltips (one source of truth, reused by UI).
T.HELP = {
  fair = { "Fair price", {
    "What the item is really worth right now: the average of the cheapest daily prices over the last 14 days, where recent days count more. Days on which only overpriced stock was listed are ignored - such asks sit in the AH without demand and must not inflate the value.",
    "",
    "When the measured sell odds prove that buyers pay more, Fair is lifted by up to 10% - real sold and expired auctions of items that sell as fast, refined by your own history (aiming for ~50% odds that one 48h auction sells) - but never far past where sales actually cleared. It is never pushed below the market level: if the odds stay low even at Fair, the item is oversupplied - post fewer, don't price lower." } },
  vsfair = { "vs Fair", {
    "Current lowest price vs the Fair price. Green = cheap (15% or more below Fair), red = expensive (15% or more above), grey = in between - the same line as the BUY / SELL signal." } },
  liq = { "Liquidity / sell speed", {
    "How fast the item moves, from market supply and your own sell rate. Rule of thumb: don't post more than ~N/day or auctions expire - low sell-through is usually oversupply, not price." } },
  quick = { "Quick-sell", {
    "2% under the lower of Current and Fair: sells faster than at Fair, at the cost of margin. For when you want gold now." } },
  rating = { "Sell rating", {
    "Share of your auctions that sold vs. expired (last 60 days)." } },
  odds = { "Sell odds", {
    "Estimated chance that one 48-hour listing sells at that price, learned from your real sold-vs-expired history plus market-wide calibration.",
    "",
    "Fair aims for ~50% odds where the market supports it; for oversupplied items Fair stays at the market level and these odds tell you the honest chance." } },
  current = { "Current price", {
    "The cheapest buyout in the newest scan - what the item costs right now." } },
  ma = { "Floor MA", {
    "The moving average of the daily CHEAPEST buyouts (the floor) over a trailing 20-day window.",
    "It is a floor statistic: sales clear at and above it, so Fair may legitimately sit slightly higher when your sales prove buyers pay more." } },
  score = { "Opportunity score", {
    "score = margin x liquidity x confidence.",
    "margin: the 25th-to-75th-percentile flip spread, capped at 150%. liquidity: average market quantity / 20, capped at 1. confidence: grows with days of data, full at 10.",
    "Higher = a bigger, more dependable flip." } },
  sellthrough = { "Sell-through", {
    "sold / (sold + returned) of your own auctions over the last 60 days - the measured share of posted auctions that actually sold." } },
}

-- One entry as flowing text (paragraphs joined by blank lines) for tooltips
-- that take a single string instead of a line table.
function T.HelpText(key)
  local e = T.HELP[key]
  if not e then return "" end
  local out = {}
  for _, l in ipairs(e[2]) do if l ~= "" then out[#out + 1] = l end end
  return table.concat(out, "\n\n")
end

-- text size (Settings): set as soon as the saved config is there, before the
-- login steps build any font string (Core.lua fires DB_READY)
M.On("DB_READY", function() T.SetFontScale((M.db.config.fontScale) or 1) end)
