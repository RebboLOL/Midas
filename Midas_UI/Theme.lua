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

-- Settings > Interface > "Font" (config.fontFace, nil = Inter). T.FONT,
-- T.FONT_MED and T.FONT_SEMI stay the names of the three weights everywhere;
-- T.Face puts the chosen font behind them at the moment one is set. A font the
-- client cannot load is not offered. No choice on Chinese / Korean clients.
local FACES = {
  { key = "inter", label = "Inter", T.FONT, T.FONT_MED, T.FONT_SEMI },
  { key = "game", label = "Game", STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF" },
  { key = "narrow", label = "Narrow", "Fonts\\ARIALN.TTF" },
}
T.fontFace = "inter"
local faceNow = FACES[1]
function T.FaceList()
  local out = {}
  if T.CJK then return out end
  for i, f in ipairs(FACES) do
    if i == 1 or loadable(f[1]) then out[#out + 1] = { key = f.key, label = f.label } end
  end
  return out
end
local function faceByKey(key)
  for i, f in ipairs(FACES) do
    if f.key == key and (i == 1 or loadable(f[1])) then return f end
  end
end
-- key: a font of its own instead of the chosen one (T.SetFace)
function T.Face(font, key)
  local face = key and faceByKey(key) or faceNow
  if face == FACES[1] or T.CJK then return font end
  if font == T.FONT_SEMI and font ~= T.FONT then return face[3] or face[1] end
  if font == T.FONT_MED and font ~= T.FONT then return face[2] or face[1] end
  if font == T.FONT then return face[1] end
  return font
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
-- what the palette alone does not reach
T.C.hover = { 0.19, 0.165, 0.115 }      -- a button under the mouse
T.LOOK = {
  zebra = 0.02, zebra2 = 0.03,          -- every second table row (white, alpha)
  sheen = true,                         -- faint light on the top edge of a Start card
  solid = 0.97,                         -- fill of the window and the docks
  glyph = { 0.78, 0.76, 0.70 },         -- plain icons
  cross = { 0.84, 0.79, 0.66, 0.40 },   -- the chart's hover line
  skel  = { 0.133, 0.114, 0.082 },      -- loading layer: bars, tiles (rest, lit), chart, icons
  tile0 = { 0.118, 0.102, 0.075 }, tile1 = { 0.180, 0.149, 0.086 },
  ghost = { 0.141, 0.118, 0.082 }, tileIcon = { 0.165, 0.141, 0.106 },
}

-- Settings > Interface > "Theme" (config.theme, nil = gold). A widget takes its
-- colours once, when it is built, so a theme is chosen here while the files
-- load and a new choice needs a /reload. The saved data is there already:
-- Midas_UI loads after Midas. A theme only changes grounds, lines, the three
-- text steps and the gold; green, red and the chart and class colours keep
-- their values in every theme.
-- line = opacity of the Fair and average lines (nil = each chart's own)
local THEMES = {
  { key = "gold", label = "Gold" },
  { key = "contrast", label = "High contrast",
    C = {
      bg0 = { 0.020, 0.018, 0.014 }, bg1 = { 0.043, 0.038, 0.029 }, bg2 = { 0.105, 0.092, 0.066 },
      border = { 0.43, 0.36, 0.22 }, borderlt = { 0.66, 0.55, 0.32 }, accent = { 1.00, 0.79, 0.33 },
      text = { 1.00, 0.99, 0.96 }, sub = { 0.90, 0.87, 0.79 }, muted = { 0.69, 0.65, 0.56 },
      hover = { 0.20, 0.175, 0.12 },
    },
    LOOK = {
      zebra = 0.05, zebra2 = 0.06, sheen = false, solid = 1, line = 1,
      glyph = { 0.90, 0.87, 0.79 }, cross = { 1, 0.96, 0.84, 0.60 },
      skel = { 0.110, 0.096, 0.070 }, tile0 = { 0.105, 0.092, 0.066 }, tile1 = { 0.190, 0.160, 0.095 },
      ghost = { 0.110, 0.096, 0.070 }, tileIcon = { 0.160, 0.140, 0.105 },
    } },
  { key = "flat", label = "Flat dark",
    C = {
      bg0 = { 0.043, 0.047, 0.055 }, bg1 = { 0.078, 0.086, 0.102 }, bg2 = { 0.125, 0.137, 0.161 },
      border = { 0.17, 0.188, 0.22 }, borderlt = { 0.34, 0.37, 0.43 }, accent = { 1.00, 0.78, 0.30 },
      text = { 0.98, 0.985, 1.00 }, sub = { 0.80, 0.83, 0.88 }, muted = { 0.60, 0.64, 0.70 },
      hover = { 0.18, 0.198, 0.232 },
    },
    LOOK = {
      zebra = 0.035, zebra2 = 0.045, sheen = false, solid = 1, line = 1,
      glyph = { 0.80, 0.83, 0.88 }, cross = { 0.80, 0.84, 0.92, 0.55 },
      skel = { 0.130, 0.142, 0.166 }, tile0 = { 0.115, 0.126, 0.148 }, tile1 = { 0.195, 0.195, 0.185 },
      ghost = { 0.135, 0.147, 0.172 }, tileIcon = { 0.165, 0.180, 0.210 },
    } },
}
local function themeByKey(key)
  for _, t in ipairs(THEMES) do if t.key == key then return t end end
  return THEMES[1]
end
-- the theme the saved settings ask for (an unknown one reads as gold)
function T.ThemeChosen()
  local db = rawget(_G, "MidasDB")
  local cf = type(db) == "table" and db.config
  return themeByKey(type(cf) == "table" and cf.theme or nil).key
end
function T.ThemeList()
  local out = {}
  for i, t in ipairs(THEMES) do out[i] = { key = t.key, label = t.label } end
  return out
end
do
  local t = themeByKey(T.ThemeChosen())
  T.theme = t.key                       -- the theme on screen until the next /reload
  for k, c in pairs(t.C or {}) do T.C[k] = c end
  for k, v in pairs(t.LOOK or {}) do T.LOOK[k] = v end
end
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
-- 90-150 %). RegFont remembers each font string's base font and size, so a
-- new text size reaches everything already built (#fontscale). fixed = true
-- keeps the base size (texts that mirror the game's own tooltip font).
T.fontScale = 1
T.FONT_SCALE_MIN, T.FONT_SCALE_MAX = 0.9, 1.5
-- Lines at a fixed distance from their neighbours (figures under their labels,
-- two-line rows, chart labels) stop growing here, see T.Dense.
T.FONT_SCALE_DENSE = 1.3
local fontReg = setmetatable({}, { __mode = "k" })
local relayout = {}
-- own: a size of the text's own instead of the setting (T.SetTextScale)
local function scaled(size, dense, own)
  size = size or T.SIZE.body
  local k = own or T.fontScale
  if dense and k > T.FONT_SCALE_DENSE then k = T.FONT_SCALE_DENSE end
  if k == 1 then return size end
  local s = size * k
  if s < 9 and size >= 9 then s = 9 end   -- the 9 pt readability floor holds at any size
  return math.floor(s * 2 + 0.5) / 2      -- half-point steps
end
T.Scaled = scaled

function T.RegFont(fs, font, size, fixed)
  fs._mFont, fs._mSize = font, size
  if fixed then fontReg[fs] = nil else fontReg[fs] = true end
  fs:SetFont(fixed and font or T.Face(font, fs._mFace), fixed and size or scaled(size, fs._mDense, fs._mOwn), "")
  -- CJK clients: this font string filters its own text (instance field only,
  -- the shared FontString methods stay untouched)
  if T.CJK and not fs._midasSafe and fs.GetObjectType and fs:GetObjectType() == "FontString" then
    fs._midasSafe = true
    local set = fs.SetText
    fs.SetText = function(self, s) return set(self, safeText(s)) end
  end
end

-- One font string with a font of its own (a key of T.FaceList); nil or a font
-- the client cannot load follows the "Font" setting again.
function T.SetFace(fs, key)
  if not fs._mSize or fs._mFace == key then return end
  fs._mFace = key
  T.RegFont(fs, fs._mFont, fs._mSize)
end

-- These font strings have no room for the largest text sizes: they follow the
-- setting up to FONT_SCALE_DENSE and keep that size above it.
function T.Dense(...)
  for i = 1, select("#", ...) do
    local fs = select(i, ...)
    fs._mDense = true
    if fontReg[fs] then fs:SetFont(T.Face(fs._mFont, fs._mFace), scaled(fs._mSize, true, fs._mOwn), "") end
  end
end
-- A frame that follows the text size as a whole (SetScale, the Live Snipe dock)
-- must not enlarge its texts a second time: every text in it is drawn at k
-- times its base size instead of the setting; nil gives it back to the setting.
-- The font itself still follows. Texts added to the frame later need a new call.
function T.SetTextScale(frame, k)
  for _, r in ipairs({ frame:GetRegions() }) do
    if fontReg[r] and r._mOwn ~= k then
      r._mOwn = k
      T.RegFont(r, r._mFont, r._mSize)
    end
  end
  for _, c in ipairs({ frame:GetChildren() }) do T.SetTextScale(c, k) end
end
-- A figure in a table column of fixed width: above FONT_SCALE_DENSE it steps
-- back until it fits (never below that size), so no price loses its digits.
local function fitFigure(fs)
  local full = scaled(fs._mSize, nil, fs._mOwn)
  if fs._mNow ~= full then fs:SetFont(T.Face(fs._mFont, fs._mFace), full, ""); fs._mNow = full end
  if (fs._mOwn or T.fontScale) <= T.FONT_SCALE_DENSE then return end
  local w = fs:GetWidth() or 0
  local nat = (fs.GetUnboundedStringWidth or fs.GetStringWidth)(fs) or 0
  if w <= 0 or nat <= w then return end
  local size = math.max(scaled(fs._mSize, true, fs._mOwn), math.floor(full * w / nat * 2) / 2)
  fs:SetFont(T.Face(fs._mFont, fs._mFace), size, ""); fs._mNow = size
end
function T.FitFigure(fs)
  if fs._mFigure or not fs._mSize then return end
  fs._mFigure, fs._mNow = true, scaled(fs._mSize, nil, fs._mOwn)
  local set = fs.SetText
  fs.SetText = function(self, s) set(self, s); fitFigure(self) end
end
function T.DenseScale() return math.min(T.fontScale, T.FONT_SCALE_DENSE) end

-- Another addon can park a window out of sight at a scale near zero
-- (TradeSkillMaster does that to the auction house while its own tab is open).
-- Text on it then measures thousands of units wide.
function T.Parked(fr)
  local s = fr and fr.GetEffectiveScale and fr:GetEffectiveScale()
  local issecret = rawget(_G, "issecretvalue")
  if type(s) ~= "number" or (issecret and issecret(s)) then return false end
  return s < 0.05
end
-- The width of a font string's text, for widgets that size themselves from it:
-- on a parked window the same text is measured on the screen itself.
local ruler
function T.TextWidth(fs)
  if not T.Parked(fs:GetParent()) then return fs:GetStringWidth() or 0 end
  if not ruler then ruler = UIParent:CreateFontString(nil, "OVERLAY"); ruler:Hide() end
  ruler:SetFont(fs:GetFont())
  ruler:SetText(fs:GetText() or "")
  return ruler:GetStringWidth() or 0
end

-- Widgets that size themselves from their text measure again after a new
-- text size; fn runs once the fonts carry it.
function T.OnFontScale(fn) relayout[#relayout + 1] = fn end

-- A one-line label with a fixed room (column header, tag): at a large text
-- size it steps back towards its 100 % size instead of running into its
-- neighbour. Call after SetText; it follows later text size changes itself.
local function fitNow(fs)
  local base, w = fs._mSize, fs._mFit
  local size = scaled(base, fs._mDense, fs._mOwn)
  fs._mNow = nil
  fs:SetFont(T.Face(fs._mFont, fs._mFace), size, "")
  if (fs._mOwn or T.fontScale) <= 1 or not w or w <= 0 then return end
  local nat = (fs.GetUnboundedStringWidth or fs.GetStringWidth)(fs) or 0
  if nat > w then fs:SetFont(T.Face(fs._mFont, fs._mFace), math.max(base, math.floor(size * w / nat * 2) / 2), "") end
end
function T.FitLabel(fs, w)
  if not fs._mSize then return end
  local first = fs._mFit == nil
  fs._mFit = w
  fitNow(fs)
  if first then T.OnFontScale(function() fitNow(fs) end) end
end

local function refont()
  for fs in pairs(fontReg) do fs:SetFont(T.Face(fs._mFont, fs._mFace), scaled(fs._mSize, fs._mDense, fs._mOwn), "")
    if fs._mFigure then fs._mNow = scaled(fs._mSize, nil, fs._mOwn); fitFigure(fs) end
  end
  for _, fn in ipairs(relayout) do
    local ok, err = pcall(fn)
    if not ok and geterrorhandler then geterrorhandler()(err) end
  end
end

-- Set the font (a key of T.FaceList, nil = Inter); returns true when it changed.
function T.SetFontFace(key)
  local to = key and not T.CJK and faceByKey(key) or FACES[1]
  if to == faceNow then return false end
  faceNow, T.fontFace = to, to.key
  refont()
  return true
end

-- Set the text size (1 = 100 %, 5 % steps); returns true when it changed.
function T.SetFontScale(v)
  v = tonumber(v) or 1
  v = math.max(T.FONT_SCALE_MIN, math.min(T.FONT_SCALE_MAX, v))
  v = math.floor(v * 20 + 0.5) / 20
  if v == T.fontScale then return false end
  T.fontScale = v
  refont()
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
    self:SetBackdropColor(u(T.C.hover))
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
  function b:Dense() T.Dense(fs); fit() end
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
      local w = math.floor(T.TextWidth(b.fs) + 0.5) + 18
      b:SetSize(w, h); b:ClearAllPoints(); b:SetPoint("LEFT", x, 0)
      x = x + w
    end
    frame:SetSize(x + 2, h + 4)
  end
  function seg:Dense()
    for _, b in ipairs(self.buttons) do T.Dense(b.fs) end
    self:Layout()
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
--   moreAt entries (nil: after all of them). bar:SetTabs(nil) goes back to
--   the index order.
-- A row too wide for bar:Fit(maxW) even at the tightest padding turns into a
-- carousel: the buttons keep a roomy padding and run round under the bar as
-- a ring without an end - behind the last tab a mark (bar.seam), then the
-- first tab again (bar.carousel, bar.scroll 0 .. bar.period). The mouse wheel
-- over the bar moves it, a faded edge says that more tabs wait there, and a
-- selected tab slides into view. bar:ScrollTo(x, instant), bar:ScrollBy(d,
-- instant), bar:Reveal(i, instant), bar:EdgeScroll(x, elapsed) (a drag near an
-- edge). No tab leaves the bar for want of room (bar.spilled stays empty).
-- bar.onRight(i, button): a right-click on tab i
-- bar.onLaid(): after the bar was laid out again (widths may have changed)
function T.TabBar(parent, labels, onSelect)
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetHeight(28)
  -- the strip carries the buttons and the seam of the carousel
  local strip = CreateFrame("Frame", nil, frame)
  strip:SetHeight(28)
  strip:SetPoint("LEFT", frame, "LEFT", 0, 0)
  local bar = { frame = frame, strip = strip, buttons = {}, current = 1, spilled = {}, free = {},
    scroll = 0, row = {} }
  local nCore = #labels
  local WHEEL, EDGE, CAR_PAD, CAR_GAP = 140, 26, 18, 6
  local function onWheel(_, delta)
    if bar.carousel then bar:ScrollBy(-(delta or 0) * WHEEL) end
  end
  local function newTab(i, label)
    local b = CreateFrame("Button", nil, strip)
    b:EnableMouseWheel(true); b:SetScript("OnMouseWheel", onWheel)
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
    b._x = x
    bar.row[#bar.row + 1] = b
    x = x + tw + 8
  end
  frame:SetWidth(math.max(x - 8, 1))
  strip:SetWidth(math.max(x - 8, 1))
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
        if b and not b.hidden then out[#out + 1] = b end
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
      vis = vis and not b.hidden
      if b._vis ~= vis then b._vis = vis; b._in = nil; b:SetShown(vis) end
    end
  end
  -- ---- carousel ------------------------------------------------------------
  -- the faded edges: window colour over the first and last pixels of the bar
  -- while tabs wait on that side (no gradient API: no fade)
  local hint = CreateFrame("Frame", nil, frame)
  hint:SetAllPoints(frame)
  hint:SetFrameLevel((frame:GetFrameLevel() or 1) + 6)
  local function fade(left)
    local t = hint:CreateTexture(nil, "OVERLAY")
    t:SetWidth(EDGE)
    if left then
      t:SetPoint("TOPLEFT", hint, "TOPLEFT", 0, 0); t:SetPoint("BOTTOMLEFT", hint, "BOTTOMLEFT", 0, 0)
    else
      t:SetPoint("TOPRIGHT", hint, "TOPRIGHT", 0, 0); t:SetPoint("BOTTOMRIGHT", hint, "BOTTOMRIGHT", 0, 0)
    end
    t:SetColorTexture(1, 1, 1, 1)
    local c = T.C.bg0
    local ok = false
    if t.SetGradient and CreateColor then
      ok = pcall(t.SetGradient, t, "HORIZONTAL", CreateColor(c[1], c[2], c[3], left and 1 or 0),
        CreateColor(c[1], c[2], c[3], left and 0 or 1))
    end
    t._ok = ok
    t:Hide()
    return t
  end
  local fadeL, fadeR = fade(true), fade(false)
  -- the seam of the ring: a mark between the last tab and the first, so the
  -- eye finds where the row starts again
  local SEAM = 30
  local seam = CreateFrame("Frame", nil, strip)
  seam:SetSize(SEAM, 28)
  seam:Hide()
  do
    local a = T.C.accent
    local function half(top)
      local t = seam:CreateTexture(nil, "ARTWORK")
      t:SetSize(2, 10)
      if top then t:SetPoint("BOTTOM", seam, "CENTER", 0, 0) else t:SetPoint("TOP", seam, "CENTER", 0, 0) end
      t:SetColorTexture(1, 1, 1, 1)
      local ok = false
      if t.SetGradient and CreateColor then
        ok = pcall(t.SetGradient, t, "VERTICAL", CreateColor(a[1], a[2], a[3], top and 0.9 or 0),
          CreateColor(a[1], a[2], a[3], top and 0 or 0.9))
      end
      if not ok then t:SetColorTexture(a[1], a[2], a[3], 0.5) end
    end
    half(true); half(false)
    local dot = seam:CreateTexture(nil, "OVERLAY")
    dot:SetSize(4, 4); dot:SetPoint("CENTER", seam, "CENTER", 0, 0)
    dot:SetColorTexture(a[1], a[2], a[3], 1)
  end
  bar.seam = seam
  -- the left edge in the bar of something w wide at x on the ring (a piece
  -- that crosses the left edge of the bar comes back negative)
  local function ringLeft(self, x, w, s)
    local P = self.period
    local l = (x - (s or self.scroll)) % P
    if l + w > P then l = l - P end
    return l
  end
  -- the row at bar.scroll: a button outside the bar is hidden, one cut by
  -- an edge takes clicks only on the part the bar shows. The row is a ring:
  -- behind the last tab comes the seam, then the first tab again.
  local function applyScroll(self)
    local car = self.carousel
    local vw = car and self.viewW or nil
    for _, b in ipairs(self.row) do
      local w = b:GetWidth() or 0
      local l = b._x or 0
      if car then l = ringLeft(self, l, w) end
      local r = l + w
      local inView = (not vw) or (r > 0 and l < vw)
      if b._in ~= inView then b._in = inView; b:SetShown(inView) end
      if car and inView then b:ClearAllPoints(); b:SetPoint("LEFT", l, 0) end
      b._l = l
      if b.SetHitRectInsets then
        local il, ir = 0, 0
        if vw and inView then il, ir = math.max(0, -l), math.max(0, r - vw) end
        if b._il ~= il or b._ir ~= ir then b._il, b._ir = il, ir; b:SetHitRectInsets(il, ir, 0, 0) end
      end
    end
    local seamOn = false
    if car then
      local l = ringLeft(self, self.contentW, SEAM)
      seamOn = l + SEAM > 0 and l < vw
      if seamOn then seam:ClearAllPoints(); seam:SetPoint("LEFT", l, 0) end
      seam._l = l
    end
    seam:SetShown(seamOn)
    -- at rest the first tab stands flush left: no fade over it
    local s = car and (self.scroll % self.period) or 0
    fadeL:SetShown(fadeL._ok and car == true and s > 0.5 and s < self.period - 0.5)
    fadeR:SetShown(fadeR._ok and car == true)
  end
  local anim = CreateFrame("Frame", nil, frame)
  anim:Hide()
  anim:SetScript("OnUpdate", function(_, el)
    local to = bar.scrollTo
    if to and bar.carousel then
      local d = to - bar.scroll
      if math.abs(d) < 0.5 then bar.scroll, bar.scrollTo = to % bar.period, nil
      else bar.scroll = bar.scroll + d * math.min(1, (el or 0) * 14) end
      applyScroll(bar)
    else
      bar.scrollTo = nil
    end
    if not bar.scrollTo then anim:Hide() end
  end)
  -- x is a place on the ring: any number, also below 0 or beyond one round
  function bar:ScrollTo(x, instant)
    if not self.carousel then return end
    x = x or 0
    if instant or not (frame.IsVisible and frame:IsVisible()) then
      self.scroll, self.scrollTo = x % self.period, nil
      anim:Hide()
      applyScroll(self)
      return
    end
    if math.abs(x - self.scroll) < 0.5 then self.scrollTo = nil; anim:Hide(); return end
    self.scrollTo = x
    anim:Show()
  end
  function bar:ScrollBy(d, instant) self:ScrollTo((self.scrollTo or self.scroll) + (d or 0), instant) end
  -- the button b (a tab or an extra of the shown row) fully into view, clear
  -- of the faded edge, on the shorter way round the ring; the first tab
  -- coming in from the left rests flush left
  local function reveal(self, b, instant)
    if not (self.carousel and b and b._x) then return end
    local inRow = false
    for _, r in ipairs(self.row) do if r == b then inRow = true break end end
    if not inRow then return end
    local w = b:GetWidth() or 0
    local P, vw = self.period, self.viewW
    local s = self.scrollTo or self.scroll
    local l = ringLeft(self, b._x, w, s)
    local m = (b._x == 0) and 0 or EDGE
    local want
    if l < m then
      want = s + (l - m)
    elseif l + w > vw - EDGE then
      local on = l + w + EDGE - vw
      local back = P - l + m
      want = (on <= back) and (s + on) or (s - back)
    end
    if want then self:ScrollTo(want, instant) end
  end
  function bar:Reveal(i, instant) reveal(self, self.buttons[i], instant) end
  -- a drag held near an edge of the bar moves the row (x: the pointer in
  -- the bar's own units)
  function bar:EdgeScroll(x, el)
    if not (self.carousel and x) then return end
    local l, r = frame:GetLeft(), frame:GetRight()
    if not (l and r) then return end
    local d = (x < l + 30) and -1 or ((x > r - 30) and 1 or 0)
    if d ~= 0 then self:ScrollTo(self.scroll + d * 480 * (el or 0), true) end
  end
  frame:SetScript("OnMouseWheel", onWheel)
  -- after a layout: the bar as wide as its row, or as wide as it may be with
  -- the row running round under it
  local function settle(self, rowW, maxW)
    local car = (maxW ~= nil and rowW > maxW) and true or nil
    self.carousel = car
    self.contentW = rowW
    self.viewW = car and maxW or rowW
    self.period = car and (rowW + SEAM) or nil
    strip:SetWidth(math.max(self.viewW, 1))
    frame:SetWidth(math.max(self.viewW, 1))
    if frame.SetClipsChildren then frame:SetClipsChildren(car and true or false) end
    frame:EnableMouseWheel(car and true or false)
    self.scrollTo = nil
    anim:Hide()
    self.scroll = car and ((self.scroll or 0) % self.period) or 0
    applyScroll(self)
  end
  -- squeeze the padding until the bar fits into maxW; where even the tightest
  -- padding is too wide at a large text size the labels shrink, never below
  -- their 100 % size. A row still too wide becomes a carousel: full text
  -- size, a roomy padding, the bar maxW wide. Hidden tabs take no room.
  -- Returns the width the row asked for (above maxW: a carousel).
  local function fitRow(self, maxW)
    local list = laid(self)
    self.row = list
    local n = #list
    local function measure(size)
      for _, b in ipairs(list) do
        b.fs:SetFont(T.Face(T.FONT_MED), size, "")
        b.textW = math.floor(b.fs:GetStringWidth() + 0.5)
      end
    end
    measure(scaled(13))
    local function place(pad, gap)
      local bx = 0
      for _, b in ipairs(list) do
        b:SetWidth(b.textW + pad); b:ClearAllPoints(); b:SetPoint("LEFT", bx, 0)
        b._x = bx
        bx = bx + b.textW + pad + gap
      end
      return math.max(bx - gap, 1)
    end
    for _, pg in ipairs({ { 22, 8 }, { 18, 6 }, { 14, 5 }, { 12, 4 }, { 10, 3 } }) do
      local w = 0
      for _, b in ipairs(list) do w = w + b.textW + pg[1] end
      w = w + pg[2] * (n - 1)
      if w <= maxW or pg[1] == 10 then
        if w > maxW and T.fontScale > 1 then
          local text = w - 10 * n - 3 * (n - 1)
          local size = math.max(13, scaled(13) * (maxW - (w - text)) / text)
          measure(math.floor(size * 2) / 2)
          w = 0
          for _, b in ipairs(list) do w = w + b.textW + 10 end
          w = w + 3 * (n - 1)
        end
        if w > maxW then
          measure(scaled(13))
          settle(self, place(CAR_PAD, CAR_GAP), maxW)
          return w
        end
        settle(self, place(pg[1], pg[2]), nil)
        return w
      end
    end
  end
  function bar:Fit(maxW)
    self._maxW = maxW
    sync(self)
    local w = fitRow(self, maxW)
    if self.onLaid then self.onLaid() end
    return w
  end
  T.OnFontScale(function() bar:Fit(bar._maxW or math.huge) end)
  -- lay the bar out again after a tab or extra button came or went
  local function refit(self)
    if self._maxW then self:Fit(self._maxW); return end
    sync(self)
    local list = laid(self)
    self.row = list
    local bx = 0
    for _, b in ipairs(list) do
      b:ClearAllPoints(); b:SetPoint("LEFT", bx, 0)
      b._x = bx
      bx = bx + b:GetWidth() + 8
    end
    settle(self, math.max(bx - 8, 1), nil)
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
      self.order, self.moreAt, self.free = nil, nil, {}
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
      self.order, self.moreAt, self.free = order, moreAt, free
    end
    self:Select(self.current)
    refit(self)
    reveal(self, self.buttons[self.current], true)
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
    reveal(self, sel)
  end
  -- a button after the tabs (e.g. "More"): looks like a tab, keeps no index;
  -- b:SetLabel(text), b:SetActive(on) (underline), b:SetShownInBar(on)
  function bar:AddButton(label, onClick)
    local b = CreateFrame("Button", nil, strip)
    b:EnableMouseWheel(true); b:SetScript("OnMouseWheel", onWheel)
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
      b._in = nil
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
-- Typing waits for a short pause before onChanged runs, so a long list is
-- filtered once per word instead of once per letter. Enter, leaving the box,
-- emptying it and every SetText from code run onChanged at once.
-- delay: seconds (0 = every keystroke), default T.SEARCH_DELAY.
T.SEARCH_DELAY = 0.3
function T.Input(parent, w, h, placeholder, onChanged, delay)
  local box = T.Surface(parent, "bg0", "border")
  box:SetSize(w or 220, h or 22)
  local icon = box:CreateTexture(nil, "OVERLAY")
  icon:SetTexture("Interface\\Common\\UI-Searchbox-Icon")
  icon:SetSize(14, 14); icon:SetPoint("LEFT", 7, -1)
  icon:SetVertexColor(u(T.LOOK.glyph))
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
  local gen, waiting = 0, false
  local function flush()
    if not waiting then return end
    waiting = false; gen = gen + 1
    onChanged(edit:GetText() or "")
  end
  box.Flush = flush
  edit:SetScript("OnTextChanged", function(self, user)
    local txt = self:GetText() or ""
    ph:SetShown(txt == "")
    clear:SetShown(txt ~= "")
    if not onChanged then return end
    local d = delay or T.SEARCH_DELAY
    if user and txt ~= "" and d > 0 and C_Timer and C_Timer.After then
      gen = gen + 1; waiting = true
      local g = gen
      C_Timer.After(d, function() if waiting and g == gen then flush() end end)
    else
      waiting = false; gen = gen + 1
      onChanged(txt)
    end
  end)
  edit:SetScript("OnEnterPressed", flush)
  edit:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
  edit:SetScript("OnEditFocusGained", function() box:SetBackdropBorderColor(u(T.C.accent)) end)
  edit:SetScript("OnEditFocusLost", function() box:SetBackdropBorderColor(u(T.C.border)); flush() end)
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

-- font and text size (Settings): set as soon as the saved config is there, before the
-- login steps build any font string (Core.lua fires DB_READY)
M.On("DB_READY", function()
  T.SetFontFace(M.db.config.fontFace)
  T.SetFontScale((M.db.config.fontScale) or 1)
end)
