-- Midas – Charts: Scalable-style line charts. Thin anti-aliased teal line on a
-- clean dark ground, value bounds on the right, current value at the line end.
local ADDON, M = ...
M = M.__midas; if not M then return end
local WHITE = "Interface\\Buttons\\WHITE8X8"
-- Smooth lines: the curves are drawn with a high-resolution line profile
-- (Media\AALine: 64 texels across the thickness, solid core, soft edges)
-- that the GPU scales down to the line's few screen pixels - the edge
-- smoothing a supersampled render would give, which the UI API cannot do.
-- The drawn quad is AA_PAD wider than the visible line so the soft edges
-- sit outside the core; pixel snapping is off so slopes do not stair-step.
-- Horizontal reference lines stay crisp (plain texture, snapped).
local AA_LINE = "Interface\\AddOns\\" .. (ADDON or "Midas") .. "\\Media\\AALine"
local AA_PAD = 1.5
local aaOK = true          -- false once the texture failed to load: plain lines

-- Price glow: a faint gold fade under the market chart's price line only
-- (big chart, preview cards, tooltip chart). It starts at GLOW_A right under
-- the line and falls off steeply - (1 - t)^3 in three linear pieces - over
-- GLOW_DEPTH of the plot height; where the plot bottom comes first the fade
-- is squeezed to end there. Fair, Floor MA, Crafted and Neutral get none.
-- The fade hangs from an anchor (GlowAnchor): the curve itself, but under a
-- narrow peak the smoothed level of its neighbours - a fade hung from the
-- peak's top ended high up and left a dark stripe under every peak. Between
-- the peak and the anchor the glow stays at GLOW_A (one more piece), so the
-- peak reads filled and the fade below runs on level with its neighbours.
-- Each piece is a vertical-sided trapezoid whose top and bottom follow the
-- drawn curve (SetVertexOffset, as in the Sankey ribbons), coloured with a
-- vertical alpha ramp; on BORDER, so it lies over the volume bars and under
-- every line. Clients without SetVertexOffset / SetGradient draw no glow.
local GLOW_A, GLOW_DEPTH = 0.12, 0.60
local GLOW_T = { 0, 0.2, 0.5, 1 }          -- depth fractions where the pieces meet
local GLOW_K = { 1, 0.512, 0.125, 0 }      -- (1 - t)^3 at those depths
-- the anchor: the curve on at most GLOW_CELLS even cells (2 px or wider), a
-- running median over +- GLOW_SMOOTH of the traced width (drops peaks and
-- dips narrower than that, keeps steps and wider plateaus), then two running
-- means of the same width, never below the median
local GLOW_SMOOTH, GLOW_CELLS = 0.08, 200
-- the traced curve is simplified as it is drawn: a sample is kept only where
-- the chord from the last kept point would pass a skipped sample farther than
-- GLOW_TOL px (perpendicular), or the column would grow wider than GLOW_MAXW
-- (samples farther apart than that give one column per sample step, where the
-- drawn line is straight too) - corners and steps keep their shape, flat
-- stretches give few wide columns
local GLOW_TOL, GLOW_MAXW, GLOW_MAXB = 1.0, 12, 64
local V_UL = UPPER_LEFT_VERTEX or 1
local V_LL = LOWER_LEFT_VERTEX or 2
local V_UR = UPPER_RIGHT_VERTEX or 3
local V_LR = LOWER_RIGHT_VERTEX or 4
local glowOK               -- nil = not probed yet, false = no glow on this client
local glowCols             -- the ramp colours (CreateColor), made once per colour

-- the text size of the chart labels: they are dense texts (Theme.lua T.Dense)
local function labelScale()
  local T = M.Theme
  return T and (T.DenseScale and T.DenseScale() or T.fontScale) or 1
end
-- label gutters grow with the text size (Settings > Text size), so axis
-- labels stay inside the canvas; at 100 % or below they are as drawn
local function gut(v)
  local k = labelScale()
  if k <= 1 then return v end
  return math.ceil(v * k)
end

-- The size a chart is drawn at. A canvas that was given a size of its own
-- (canvas._w / _h, the tooltip chart) is drawn at that size: the modern client
-- keeps the measured size of a frame docked to the item tooltip from addons at
-- times (a secret number - arithmetic on it is an error). nil = size unknown.
local issecret = rawget(_G, "issecretvalue")
local function canvasSize(canvas)
  local w, h = canvas._w, canvas._h
  if w and h then return w, h end
  w, h = canvas:GetWidth(), canvas:GetHeight()
  if issecret and (issecret(w) or issecret(h)) then return nil end
  return w, h
end

-- The drawn width of a label. On a canvas docked to the item tooltip the modern
-- client keeps that width from addons as well; the same text is then measured
-- on a font string of our own that hangs on nothing but the screen.
local probe
local function textWidth(fs, text)
  local w = fs:GetStringWidth()
  if not (issecret and issecret(w)) then return w or 0 end
  if not probe then
    probe = UIParent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    probe:Hide()
  end
  if fs._mFont and M.Theme and M.Theme.RegFont then M.Theme.RegFont(probe, fs._mFont, fs._mSize) end
  probe:SetText(text)
  w = probe:GetStringWidth()
  if not w or issecret(w) or w <= 0 then return #text * 6 end   -- a rough width beats no chart
  return w
end

local function TC(key)
  local c = M.Theme and M.Theme.C[key]
  if c then return c[1], c[2], c[3] else return 0.8, 0.8, 0.8 end
end

-- The thin lines (Fair, averages) sit back behind the main one; a theme may draw them solid.
local function lineAlpha(a) return M.Theme and M.Theme.LOOK and M.Theme.LOOK.line or a end

-- Recency fade in the Midas gold: newest week strongest, older weeks fade
-- toward a muted grey. (Fade behaviour kept by request.)
local function fadeColor(k, n)
  local t = (n <= 1) and 1 or (0.25 + 0.75 * (k / (n - 1)))
  local b = (M.Theme and M.Theme.C.teal) or { 0.99, 0.80, 0.38 }
  local gx = 0.30
  return b[1] * t + gx * (1 - t), b[2] * t + gx * (1 - t), b[3] * t + gx * (1 - t)
end

-- ===== Pools on the canvas ==================================================
local function GetLine(canvas)
  canvas._ln = canvas._ln or {}; canvas._lnN = (canvas._lnN or 0) + 1
  local ln = canvas._ln[canvas._lnN]
  if not ln then ln = canvas:CreateLine(nil, "ARTWORK"); ln:SetTexture(WHITE); canvas._ln[canvas._lnN] = ln end
  ln:Show()
  return ln
end

local function GetTex(canvas, layer)
  canvas._tex = canvas._tex or {}; canvas._texN = (canvas._texN or 0) + 1
  local t = canvas._tex[canvas._texN]
  if not t then t = canvas:CreateTexture(nil, layer or "OVERLAY"); canvas._tex[canvas._texN] = t end
  t:SetDrawLayer(layer or "OVERLAY"); t:Show()
  return t
end

local function GetFS(canvas)
  canvas._fs = canvas._fs or {}; canvas._fsN = (canvas._fsN or 0) + 1
  local s = canvas._fs[canvas._fsN]
  if not s then
    s = canvas:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); canvas._fs[canvas._fsN] = s
    -- canvas._fontSize: a chart may ask for larger labels (the Start dashboard)
    if M.Theme and M.Theme.RegFont then M.Theme.RegFont(s, M.Theme.FONT, canvas._fontSize or 10) end
    if M.Theme and M.Theme.Dense then M.Theme.Dense(s) end
  end
  s:SetText(""); s:Show()
  return s
end

-- the price glow keeps a pool of its own: its textures carry vertex offsets
-- and a colour ramp the shared texture pool must never inherit
local function GetGlowTex(canvas)
  canvas._gl = canvas._gl or {}; canvas._glN = (canvas._glN or 0) + 1
  local t = canvas._gl[canvas._glN]
  if not t then
    t = canvas:CreateTexture(nil, "BORDER"); t:SetColorTexture(1, 1, 1, 1)
    if t.SetSnapToPixelGrid then t:SetSnapToPixelGrid(false) end
    if t.SetTexelSnappingBias then t:SetTexelSnappingBias(0) end
    canvas._gl[canvas._glN] = t
  end
  t:Show()
  return t
end

local function ResetPools(canvas)
  for i = 1, (canvas._lnN or 0) do canvas._ln[i]:Hide() end
  for i = 1, (canvas._texN or 0) do canvas._tex[i]:Hide() end
  for i = 1, (canvas._fsN or 0) do canvas._fs[i]:Hide() end
  for i = 1, (canvas._glN or 0) do canvas._gl[i]:Hide() end
  canvas._lnN, canvas._texN, canvas._fsN, canvas._glN = 0, 0, 0, 0
  canvas._pts = nil
end

-- ===== Primitives (origin = BOTTOMLEFT of the canvas) =======================
-- smooth = soft-edged line (curves, slanted dashes); otherwise a crisp plain
-- line. "/midas lines" switches every chart to crisp lines (config.crispLines).
local function lineMode(ln, smooth)
  if smooth and aaOK and not (M.db and M.db.config and M.db.config.crispLines) then
    if ln._aa ~= true then
      if ln:SetTexture(AA_LINE) == false then
        aaOK = false
        ln:SetTexture(WHITE); ln._aa = false
      else
        ln._aa = true
        if ln.SetSnapToPixelGrid then ln:SetSnapToPixelGrid(false) end
        if ln.SetTexelSnappingBias then ln:SetTexelSnappingBias(0) end
      end
    end
  elseif ln._aa ~= false then
    ln:SetTexture(WHITE); ln._aa = false
    if ln.SetSnapToPixelGrid then ln:SetSnapToPixelGrid(true) end
  end
  return ln._aa
end

local function Seg(canvas, x1, y1, x2, y2, w, r, g, b, a, smooth)
  local ln = GetLine(canvas)
  w = w or 1.5
  if lineMode(ln, smooth) then
    ln:SetThickness(w + AA_PAD)
  else
    ln:SetThickness(w)
  end
  ln:SetVertexColor(r, g, b, a or 1)
  ln:SetStartPoint("BOTTOMLEFT", canvas, x1, y1)
  ln:SetEndPoint("BOTTOMLEFT", canvas, x2, y2)
end

local function Dot(canvas, x, y, s, r, g, b)
  local t = GetTex(canvas, "OVERLAY")
  t:SetTexture(WHITE); t:SetVertexColor(r, g, b, 1)
  t:SetSize(s, s); t:ClearAllPoints()
  t:SetPoint("CENTER", canvas, "BOTTOMLEFT", x, y)
end

-- Round dot: a circular alpha-mask texture tinted via vertex color (the square
-- WHITE8X8 pixel reads as a "blip"; trade markers want a proper round dot).
local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local function RoundDot(canvas, x, y, s, r, g, b, a, sub)
  local t = GetTex(canvas, "OVERLAY")
  if sub then t:SetDrawLayer("OVERLAY", sub) end
  t:SetTexture(CIRCLE)
  t:SetVertexColor(r, g, b, a or 1)
  t:SetSize(s, s); t:ClearAllPoints()
  t:SetPoint("CENTER", canvas, "BOTTOMLEFT", x, y)
end

-- Your trades on a chart: buys green, sells red. One made at a neutral auction
-- house wears a rose ring and gets a read-out of its own, so its other price
-- level does not blur the day's average.
local TRADE_SIDES = {
  { k = "b",  kind = "tbuy",   word = "Bought", col = "green" },
  { k = "bn", kind = "tbuyn",  word = "Bought", col = "green", neutral = true },
  { k = "s",  kind = "tsell",  word = "Sold",   col = "red" },
  { k = "sn", kind = "tselln", word = "Sold",   col = "red",   neutral = true },
}
local function tradeSide(e)
  return ((e.kind == "bought") and "b" or "s") .. ((M.TradeHouse(e) == "n") and "n" or "")
end
-- a = opacity (nil = solid). A neutral one stays solid: its ring is a disc under
-- the dot and would show through.
local TRADE_ALPHA = 0.6    -- on the big chart: lines, bars and other dots stay visible underneath
local function TradeDot(canvas, x, y, s, col, neutral, a)
  if neutral then
    local nr, ng, nb = TC("neutral")
    RoundDot(canvas, x, y, s + 5, nr, ng, nb)
  end
  local r, g, b = TC(col)
  RoundDot(canvas, x, y, s, r, g, b, (not neutral) and a or 1, neutral and 1 or nil)
end
-- one day's trades { [side] = { qty, cost } } as hover read-outs
local function addTradeReads(reads, day, yOf)
  for _, sd in ipairs(TRADE_SIDES) do
    local t = day[sd.k]
    if t and t.qty > 0 then
      local u = t.cost / t.qty
      reads[#reads + 1] = { kind = sd.kind, y = yOf(u / 10000),
        l1 = string.format("%s x%d  \194\183  %s", sd.word, t.qty, M.MoneyPlain(u)) .. (sd.neutral and "  \194\183  Neutral AH" or "") }
    end
  end
end

local function Label(canvas, x, y, text, anchor, r, g, b)
  local s = GetFS(canvas)
  s:SetText(text); s:ClearAllPoints()
  s:SetPoint(anchor or "CENTER", canvas, "BOTTOMLEFT", x, y)
  if r then s:SetTextColor(r, g, b) else s:SetTextColor(TC("sub")) end
  return s
end

-- Pick a round copper interval that gives value ticks enough room to breathe.
-- The 1/2/5 progression keeps labels familiar at both silver and gold scales.
local function valueTickStep(span, pixels)
  if span <= 0 or pixels <= 0 then return nil end
  local raw = math.max(1, span / 10, span * 30 / pixels)
  local power = 10 ^ math.floor(math.log(raw) / math.log(10))
  local scaled = raw / power
  local nice = (scaled <= 1) and 1 or ((scaled <= 2) and 2 or ((scaled <= 5) and 5 or 10))
  return nice * power
end

-- a round tick value without its empty lower coin ("500g", "50s", "1g 50s");
-- the bottom of a wide scale is a plain "0", not "0c" under gold values
local function tickMoney(copper)
  copper = math.floor(copper + 0.5)
  if copper == 0 then return "0" end
  if copper >= 10000 and copper % 10000 == 0 then return string.format("%dg", copper / 10000) end
  if copper < 10000 and copper >= 100 and copper % 100 == 0 then return string.format("%ds", copper / 100) end
  return M.MoneyPlain(copper)
end

-- Smooth polyline through pts ({x=,y=}) via Catmull-Rom, clamped to [ylo,yhi].
local function Curve(canvas, pts, w, r, g, b, a, ylo, yhi)
  local n = #pts
  if n == 0 then return end
  if n == 1 then Dot(canvas, pts[1].x, pts[1].y, 3, r, g, b); return end
  if n == 2 then Seg(canvas, pts[1].x, pts[1].y, pts[2].x, pts[2].y, w, r, g, b, a, true); return end
  local STEPS = 14
  local function P(i) if i < 1 then i = 1 elseif i > n then i = n end return pts[i] end
  local px, py
  for i = 1, n - 1 do
    local p0, p1, p2, p3 = P(i - 1), P(i), P(i + 1), P(i + 2)
    for s = 0, STEPS do
      local t = s / STEPS
      local t2 = t * t; local t3 = t2 * t
      local x = 0.5 * ((2 * p1.x) + (-p0.x + p2.x) * t + (2 * p0.x - 5 * p1.x + 4 * p2.x - p3.x) * t2 + (-p0.x + 3 * p1.x - 3 * p2.x + p3.x) * t3)
      local y = 0.5 * ((2 * p1.y) + (-p0.y + p2.y) * t + (2 * p0.y - 5 * p1.y + 4 * p2.y - p3.y) * t2 + (-p0.y + 3 * p1.y - 3 * p2.y + p3.y) * t3)
      if y < ylo then y = ylo elseif y > yhi then y = yhi end
      if px then Seg(canvas, px, py, x, y, w, r, g, b, a, true) end
      px, py = x, y
    end
  end
end

-- Dashed straight segment (manual dashing: WoW lines can't be dashed natively).
-- Used to bridge missing scan days as an interpolated, visually distinct line.
local function DashSeg(canvas, x1, y1, x2, y2, w, r, g, b, a)
  local dx, dy = x2 - x1, y2 - y1
  local len = math.sqrt(dx * dx + dy * dy)
  if len < 1 then return end
  local ux, uy = dx / len, dy / len
  local dash, gap = 5, 4
  local d = 0
  -- level lines (Fair, alerts, Crafted) stay crisp; slanted bridges are smooth
  local smooth = math.abs(dx) > 0.01 and math.abs(dy) > 0.01
  while d < len do
    local e = math.min(d + dash, len)
    Seg(canvas, x1 + ux * d, y1 + uy * d, x1 + ux * e, y1 + uy * e, w, r, g, b, a, smooth)
    d = e + gap
  end
end

-- ===== Glow trace: the price curve simplified for the glow (see GLOW_TOL) =====
-- T = { n = kept values, kx / ky = last kept point, b = skipped samples, bn }
local function NewTrace() return { n = 0, b = {}, bn = 0 } end

local function TraceAdd(T, x, y)
  local n = T.n
  if n == 0 then
    T[1], T[2], T.n, T.kx, T.ky, T.bn = x, y, 2, x, y, 0
    return
  end
  local B, bn, kx, ky = T.b, T.bn, T.kx, T.ky
  local ok = x - kx <= GLOW_MAXW and bn < GLOW_MAXB * 2
  if ok and bn > 0 then
    local dx, dy = x - kx, y - ky
    local len = math.sqrt(dx * dx + dy * dy)
    for i = 1, bn, 2 do
      local ex, ey = B[i] - kx, B[i + 1] - ky
      local d = (len > 1e-9) and math.abs(dx * ey - dy * ex) / len or math.sqrt(ex * ex + ey * ey)
      if d > GLOW_TOL then ok = false; break end
    end
  end
  if ok then
    B[bn + 1], B[bn + 2], T.bn = x, y, bn + 2
  elseif bn > 0 then
    -- the newest skipped sample is a corner: keep it, then try this one from there
    local cx, cy = B[bn - 1], B[bn]
    T[n + 1], T[n + 2], T.n, T.kx, T.ky, T.bn = cx, cy, n + 2, cx, cy, 0
    B[1], B[2], T.bn = x, y, 2
    if x - cx > GLOW_MAXW then
      T[n + 3], T[n + 4], T.n, T.kx, T.ky, T.bn = x, y, n + 4, x, y, 0
    end
  else
    T[n + 1], T[n + 2], T.n, T.kx, T.ky = x, y, n + 2, x, y
  end
end

-- the newest sample always ends the trace
local function TraceEnd(T)
  local bn = T.bn
  if bn > 0 then
    T[T.n + 1], T[T.n + 2], T.n, T.bn = T.b[bn - 1], T.b[bn], T.n + 2, 0
  end
end

-- Monotone cubic Hermite interpolation (Fritsch-Carlson) -- the shape-preserving
-- smoothing finance/charting libs use (this is D3's `curveMonotoneX`): smooth, but
-- it never overshoots the data and stays single-valued in x (exactly one y per x,
-- no loops). Points must be sorted with strictly increasing x. Any point may flag
-- its incoming segment as dashed; dashing is even and pixel-based along the curve.
-- trace (optional, NewTrace()): the sampled curve, simplified (TraceAdd), so
-- the price glow can follow the drawn curve.
local function SmoothLine(canvas, pts, w, r, g, b, a, ylo, yhi, dashA, trace)
  local n = #pts
  if n == 0 then return end
  if n == 1 then Dot(canvas, pts[1].x, pts[1].y, 3, r, g, b); return end

  -- secant slopes, then monotone tangents
  local d, m = {}, {}
  for i = 1, n - 1 do
    local dx = pts[i + 1].x - pts[i].x
    d[i] = (dx ~= 0) and (pts[i + 1].y - pts[i].y) / dx or 0
  end
  m[1] = d[1]; m[n] = d[n - 1]
  for i = 2, n - 1 do m[i] = (d[i - 1] + d[i]) / 2 end
  for i = 1, n - 1 do
    if d[i] == 0 then
      m[i] = 0; m[i + 1] = 0
    else
      local al = m[i] / d[i]
      local be = m[i + 1] / d[i]
      if al < 0 then m[i] = 0; al = 0 end
      if be < 0 then m[i + 1] = 0; be = 0 end
      local sq = al * al + be * be
      if sq > 9 then
        local tau = 3 / math.sqrt(sq)
        m[i] = tau * al * d[i]
        m[i + 1] = tau * be * d[i]
      end
    end
  end

  -- render each interval with cubic Hermite + even pixel dashing. A solid
  -- piece shorter than MINSEG px is not drawn on its own but carried on
  -- (`pend`, across intervals) until it is long enough: scans minutes apart
  -- sit a pixel apart on 1W, and sub-pixel line pieces do not render - the
  -- curve showed a gap there.
  local DASH, GAP, MINSEG = 6, 4, 1.5
  local pend, lx, ly
  for i = 1, n - 1 do
    local x1, y1, x2, y2 = pts[i].x, pts[i].y, pts[i + 1].x, pts[i + 1].y
    local h, m1, m2 = x2 - x1, m[i], m[i + 1]
    local dashed = pts[i + 1].dash
    local col = dashed and (dashA or a * 0.5) or a
    local span = math.abs(x2 - x1) + math.abs(y2 - y1)
    local steps = dashed and math.max(12, math.min(48, math.floor(span / 4)))
                         or  math.max(4,  math.min(20, math.floor(span / 6)))
    local px, py, dist = nil, nil, 0
    for s = 0, steps do
      local t = s / steps
      local t2 = t * t; local t3 = t2 * t
      local x = x1 + h * t
      local y = (2 * t3 - 3 * t2 + 1) * y1 + (t3 - 2 * t2 + t) * h * m1
              + (-2 * t3 + 3 * t2) * y2 + (t3 - t2) * h * m2
      if y < ylo then y = ylo elseif y > yhi then y = yhi end
      if trace then TraceAdd(trace, x, y) end
      if dashed and pend then
        -- a dashed interval starts: the carried solid piece ends here
        Seg(canvas, pend[1], pend[2], x, y, w, r, g, b, a, true); pend = nil
      end
      if px then
        if dashed then
          if (dist % (DASH + GAP)) < DASH then Seg(canvas, px, py, x, y, w, r, g, b, col, true) end
          dist = dist + math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
        else
          local sx, sy = px, py
          if pend then sx, sy = pend[1], pend[2] end
          if (x - sx) ^ 2 + (y - sy) ^ 2 >= MINSEG * MINSEG then
            Seg(canvas, sx, sy, x, y, w, r, g, b, col, true); pend = nil
          elseif not pend then
            pend = { px, py }
          end
        end
      end
      px, py = x, y
    end
    lx, ly = px, py
  end
  -- the line's last short piece still draws (it ends at the newest point)
  if pend and lx then Seg(canvas, pend[1], pend[2], lx, ly, w, r, g, b, a, true) end
  if trace then TraceEnd(trace) end
end

-- whether a render should trace its price curve for the glow at all
local function GlowWanted() return glowOK ~= false and CreateColor ~= nil end

-- The fade's anchor height at every trace point (see GLOW_SMOOTH): the curve's
-- smoothed level, but never above the curve - in a dip the fade hangs from
-- the curve as before, under a narrow peak from its neighbours' level. The
-- median window is cut at both ends of the curve (a peak at the newest point
-- still drops out). Returns anc[i] for trace point i (x = tr[2i-1]).
local function GlowAnchor(tr)
  local m = tr.n / 2
  local anc = {}
  local x0, span = tr[1], tr[tr.n - 1] - tr[1]
  if span <= 0 then
    for i = 1, m do anc[i] = tr[2 * i] end
    return anc
  end
  local G = math.max(8, math.min(GLOW_CELLS, math.floor(span / 2)))
  local h = span / G
  -- the curve at the cells, linear between trace points (a vertical step
  -- takes its upper end's x, the later y)
  local cell, j = {}, 1
  for c = 0, G do
    local x = x0 + c * h
    while j < m - 1 and tr[2 * j + 1] < x do j = j + 1 end
    local xa, ya, xb, yb = tr[2 * j - 1], tr[2 * j], tr[2 * j + 1], tr[2 * j + 2]
    if xb > xa then
      local t = (x - xa) / (xb - xa)
      if t < 0 then t = 0 elseif t > 1 then t = 1 end
      cell[c] = ya + (yb - ya) * t
    else
      cell[c] = yb
    end
  end
  local wc = math.max(1, math.floor(G * GLOW_SMOOTH + 0.5))
  local med, win = {}, {}
  for c = 0, G do
    local a, b = math.max(0, c - wc), math.min(G, c + wc)
    local k = 0
    for q = a, b do k = k + 1; win[k] = cell[q] end
    for q = #win, k + 1, -1 do win[q] = nil end
    table.sort(win)
    med[c] = (k % 2 == 1) and win[(k + 1) / 2] or (win[k / 2] + win[k / 2 + 1]) / 2
  end
  local function mean(src)
    local pre, out = { [-1] = 0 }, {}
    for c = 0, G do pre[c] = pre[c - 1] + src[c] end
    for c = 0, G do
      local a, b = math.max(0, c - wc), math.min(G, c + wc)
      out[c] = (pre[b] - pre[a - 1]) / (b - a + 1)
    end
    return out
  end
  -- the means round the median off but never sink below it: a step or a wide
  -- plateau the median keeps would else be smeared out, the anchor would fall
  -- far below the curve beside it and fill a bright wedge there
  local sm = mean(mean(med))
  for c = 0, G do if med[c] > sm[c] then sm[c] = med[c] end end
  for i = 1, m do
    local y = tr[2 * i]
    local u = (tr[2 * i - 1] - x0) / h
    local c = math.floor(u)
    if c < 0 then c, u = 0, 0 elseif c >= G then c, u = G - 1, G end
    local s = sm[c] + (sm[c + 1] - sm[c]) * (u - c)
    anc[i] = (s < y) and s or y
  end
  return anc
end

-- The price glow under the curve SmoothLine traced (tr = NewTrace(): x, y pairs,
-- x never falling); bottom / ph = the plot's lower edge and height. A pair
-- with no width (a vertical step) draws nothing: there is no area under it.
-- See GLOW_* at the top.
local function PriceGlow(canvas, tr, bottom, ph)
  if not GlowWanted() or not tr or (tr.n or 0) < 4 then return end
  local r, g, b = TC("teal")
  if not glowCols or glowCols.r ~= r or glowCols.g ~= g or glowCols.b ~= b then
    glowCols = { r = r, g = g, b = b }
    for k = 1, #GLOW_K do glowCols[k] = CreateColor(r, g, b, GLOW_A * GLOW_K[k]) end
  end
  local cols = glowCols
  if glowOK == nil then
    -- first glow on this client: can it bend vertices and ramp colours?
    local t = GetGlowTex(canvas)
    glowOK = (t.SetVertexOffset ~= nil and t.SetGradient ~= nil
              and pcall(t.SetVertexOffset, t, V_UL, 0, 0)
              and pcall(t.SetGradient, t, "VERTICAL", cols[2], cols[1])) and true or false
    t:Hide(); canvas._glN = canvas._glN - 1
    if not glowOK then return end
  end
  -- one trapezoid from xa to xb: top edge ta -> tb, bottom edge ba -> bb,
  -- colour cBot at the bottom edge, cTop at the top edge
  local function piece(xa, xb, ta, tb, ba, bb, cBot, cTop)
    local top, bot = math.max(ta, tb), math.min(ba, bb)
    local t = GetGlowTex(canvas)
    t:ClearAllPoints()
    t:SetPoint("BOTTOMLEFT", canvas, "BOTTOMLEFT", xa, bot)
    t:SetSize(xb - xa, math.max(0.1, top - bot))
    t:SetVertexOffset(V_UL, 0, ta - top); t:SetVertexOffset(V_LL, 0, ba - bot)
    t:SetVertexOffset(V_UR, 0, tb - top); t:SetVertexOffset(V_LR, 0, bb - bot)
    t:SetGradient("VERTICAL", cBot, cTop)
  end
  local anc = GlowAnchor(tr)
  local D = ph * GLOW_DEPTH
  for j = 1, tr.n - 3, 2 do
    local xa, ya, xb, yb = tr[j], tr[j + 1], tr[j + 2], tr[j + 3]
    local aa, ab = anc[(j + 1) / 2], anc[(j + 3) / 2]
    if xb > xa then
      -- under a peak: full glow from the curve down to the anchor
      if ya - aa > 0.5 or yb - ab > 0.5 then piece(xa, xb, ya, yb, aa, ab, cols[1], cols[1]) end
      -- the fade from the anchor, squeezed where the plot bottom comes first
      local da, db = math.min(D, aa - bottom), math.min(D, ab - bottom)
      if da > 0.5 or db > 0.5 then
        for k = 1, #GLOW_T - 1 do
          piece(xa, xb, aa - GLOW_T[k] * da, ab - GLOW_T[k] * db,
                aa - GLOW_T[k + 1] * da, ab - GLOW_T[k + 1] * db, cols[k + 1], cols[k])
        end
      end
    end
  end
end

-- Subtle volume bars: quantity per price point along the bottom of the plot.
-- Drawn on BACKGROUND so the price line always stays on top. Muted grey, very faint.
local function VolumeBars(canvas, bars, bottom, ph, bw, qmax)
  if not qmax then
    qmax = 0
    for i = 1, #bars do local q = bars[i].q or 0; if q > qmax then qmax = q end end
  end
  if qmax <= 0 then return end
  local volH = ph * 0.40                 -- tallest bar uses ~40% of the plot height
  local r, g, b = TC("sub")              -- dezentes grau-blau aus dem Theme
  for i = 1, #bars do
    local q = bars[i].q or 0
    if q > 0 then
      local t = GetTex(canvas, "BACKGROUND")
      t:SetTexture(WHITE); t:SetVertexColor(r, g, b, 0.22)
      -- bars[i].w: a narrower bar of its own (close neighbours, see RenderAllTime)
      t:SetSize(bars[i].w or bw, math.max(1, volH * (q / qmax))); t:ClearAllPoints()
      t:SetPoint("BOTTOM", canvas, "BOTTOMLEFT", bars[i].x, bottom)
    end
  end
end

-- ===== Hover read-out: a dot + a small box per data series at the cursor =====
-- A chart point may carry several read-outs (price / fair / MA / quantity) in
-- point.reads = { { kind, y, l1, l2? }, ... }. Each gets its own marker on the
-- crosshair. "price" stays opaque (keeps the focus); the rest are more
-- transparent. Boxes are de-cluttered vertically so they never overlap.
local READ_STYLE = {
  price = { dot = "teal",   txt = "text",   bg = 0.97, big = true },
  fair  = { dot = "purple", txt = "purple", bg = 0.58 },
  craft = { dot = "mint",   txt = "mint",   bg = 0.58 },   -- cost of making ("Crafted")
  ma    = { dot = "blue",   txt = "blue",   bg = 0.58 },
  neutral = { dot = "neutral", txt = "neutral", bg = 0.58 },   -- own neutral AH scans
  qty   = { dot = "sub",    txt = "sub",    bg = 0.50 },
  tbuy  = { dot = "green",  txt = "green",  bg = 0.58 },   -- your buys ("My trades")
  tsell = { dot = "red",    txt = "red",    bg = 0.58 },   -- your sells
  tbuyn = { dot = "neutral", txt = "green", bg = 0.58 },   -- the same at a neutral AH
  tselln = { dot = "neutral", txt = "red",  bg = 0.58 },
  hprice = { dot = "text",  txt = "text",   bg = 0.58 },   -- holding chart: market price
  spread = { dot = "sub",   txt = "text",   bg = 0.58 },   -- the spread bar of that day
}

local function getReadout(canvas, i)
  canvas._ro = canvas._ro or {}
  local m = canvas._ro[i]
  if not m then
    m = {}
    m.dot = canvas:CreateTexture(nil, "OVERLAY"); m.dot:SetTexture(WHITE); m.dot:SetSize(7, 7)
    m.box = CreateFrame("Frame", nil, canvas, "BackdropTemplate")
    m.box:SetFrameLevel(canvas:GetFrameLevel() + 20)
    m.box:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, tile = false, edgeSize = 1,
      insets = { left = 1, right = 1, top = 1, bottom = 1 } })
    m.t1 = m.box:CreateFontString(nil, "OVERLAY")
    if M.Theme and M.Theme.RegFont then M.Theme.RegFont(m.t1, M.Theme.FONT, 11) else m.t1:SetFont("Fonts\\ARIALN.TTF", 11, "") end
    m.t1:SetPoint("TOP", 0, -3)
    m.t2 = m.box:CreateFontString(nil, "OVERLAY")
    if M.Theme and M.Theme.RegFont then M.Theme.RegFont(m.t2, M.Theme.FONT, 10) else m.t2:SetFont("Fonts\\ARIALN.TTF", 10, "") end
    m.t2:SetPoint("TOP", m.t1, "BOTTOM", 0, -1)
    canvas._ro[i] = m
  end
  return m
end

-- The hover of a day with a spread bar: one table in the order of the chart -
-- dearest price on top, the lowest at the bottom, then Fair, Crafted, Qty and
-- the rest. false when the chart is too low for it (the single boxes then).
local TAB_ROW = 13
local function SpreadTable(canvas, best, hi, lo)
  local sp, price
  for _, r in ipairs(best.reads or {}) do
    if r.kind == "spread" and r.q then sp = r elseif r.kind == "price" then price = r end
  end
  if not (sp and price and price.val) then return false end
  local rows = {}
  local function add(k, v, col) rows[#rows + 1] = { k = k, v = v, col = col } end
  local function upTo(name, p) add(name, M.MoneyPlain(p) .. ((sp.top and p > sp.top) and "  \194\183  off scale" or ""), "text") end
  upTo("95% of units up to", sp.q[4]); upTo("75%", sp.q[3]); upTo("50%", sp.q[2]); upTo("25%", sp.q[1])
  add(price.plain and "Price" or "Lowest", price.val, "teal")
  local lines = #rows
  for _, r in ipairs(best.reads) do
    if r ~= sp and r ~= price then
      -- "Fair  1g 20s", "Bought x5  \194\183  1g": name, two spaces, value
      local k, v = (r.l1 or ""):match("^(.-)  (.+)$")
      if v then v = v:gsub("^\194\183  ", "") end
      add(k or r.l1 or "", v or "", (READ_STYLE[r.kind] or READ_STYLE.qty).txt)
      if r.l2 and r.l2 ~= "" then add(r.l2, "", "sub") end
    end
  end
  if price.l2 and price.l2 ~= "" then add(price.l2, "", "sub") end
  local h = 24 + #rows * TAB_ROW + 5 + 5
  if h > hi - lo then return false end

  local b = canvas._stab
  if not b then
    b = CreateFrame("Frame", nil, canvas, "BackdropTemplate")
    b:SetFrameLevel(canvas:GetFrameLevel() + 20)
    b:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, tile = false, edgeSize = 1,
      insets = { left = 1, right = 1, top = 1, bottom = 1 } })
    b.rule = b:CreateTexture(nil, "ARTWORK"); b.rule:SetTexture(WHITE); b.rule:SetHeight(1)
    b.rows = {}
    canvas._stab = b
  end
  local function fs(size)
    local t = b:CreateFontString(nil, "OVERLAY")
    if M.Theme and M.Theme.RegFont then M.Theme.RegFont(t, M.Theme.FONT, size) else t:SetFont("Fonts\\ARIALN.TTF", size, "") end
    return t
  end
  if not b.head then b.head = fs(11); b.head:SetPoint("TOPLEFT", 8, -6) end
  b.head:SetText(price.head or ""); b.head:SetTextColor(TC("text"))
  local wk, wv, wl = 0, 0, b.head:GetStringWidth() or 0
  for i, r in ipairs(rows) do
    local c = b.rows[i]
    if not c then c = { k = fs(10), v = fs(10) }; b.rows[i] = c end
    local y = -(24 + (i - 1) * TAB_ROW + ((i > lines) and 5 or 0))
    c.k:ClearAllPoints(); c.k:SetPoint("TOPLEFT", 8, y)
    c.v:ClearAllPoints(); c.v:SetPoint("TOPRIGHT", -8, y)
    c.k:SetText(r.k); c.v:SetText(r.v)
    c.k:SetTextColor(TC((r.col == "text") and "sub" or r.col)); c.v:SetTextColor(TC(r.col))
    c.k:Show(); c.v:Show()
    if r.v == "" then wl = math.max(wl, c.k:GetStringWidth() or 0)
    else wk, wv = math.max(wk, c.k:GetStringWidth() or 0), math.max(wv, c.v:GetStringWidth() or 0) end
  end
  for i = #rows + 1, #b.rows do b.rows[i].k:Hide(); b.rows[i].v:Hide() end
  local w = math.max(wl, wk + 14 + wv) + 16
  b:SetSize(w, h)
  local yr = -(24 + lines * TAB_ROW + 1)
  b.rule:ClearAllPoints(); b.rule:SetPoint("TOPLEFT", 8, yr); b.rule:SetPoint("TOPRIGHT", -8, yr)
  local sr, sg, sb = TC("sub")
  b.rule:SetVertexColor(sr, sg, sb, 0.35)
  local CC = M.Theme and M.Theme.C
  if CC then b:SetBackdropColor(CC.bg2[1], CC.bg2[2], CC.bg2[3], 0.95); b:SetBackdropBorderColor(0, 0, 0, 0) end
  -- beside the bar, on the right while it fits
  local off, W = 14, canvas:GetWidth()
  local x = best.x + off
  if x + w > (canvas._plotRight or W) and best.x - off - w >= 2 then x = best.x - off - w end
  x = math.max(2, math.min(x, W - w - 2))
  b:ClearAllPoints(); b:SetPoint("TOPLEFT", canvas, "BOTTOMLEFT", x, hi)
  b:Show()
  -- the dots stay on their lines; a bar needs none
  for i, r in ipairs(best.reads) do
    local m, st = getReadout(canvas, i), READ_STYLE[r.kind] or READ_STYLE.qty
    m.box:Hide()
    m.dot:SetShown(r ~= sp)
    local dr, dg, db = TC(st.dot)
    m.dot:SetVertexColor(dr, dg, db, st.big and 1 or 0.9); m.dot:SetSize(st.big and 7 or 6, st.big and 7 or 6)
    m.dot:ClearAllPoints(); m.dot:SetPoint("CENTER", canvas, "BOTTOMLEFT", best.x, r.y)
  end
  for i = #best.reads + 1, #canvas._ro do canvas._ro[i].dot:Hide(); canvas._ro[i].box:Hide() end
  return true
end

local function hideHover(canvas)
  if canvas._stab then canvas._stab:Hide() end
  if canvas._hvline then canvas._hvline:Hide() end
  if canvas._ro then for _, m in ipairs(canvas._ro) do m.dot:Hide(); m.box:Hide() end end
end

-- Wire a chart canvas once: crosshair + one read-out per series of the nearest
-- point (canvas._pts = { {x, y, reads = {...}}, ... }).
function M.SetupHover(canvas)
  if canvas._hoverWired then return end
  canvas._hoverWired = true
  canvas:EnableMouse(true)
  canvas._hvline = canvas:CreateTexture(nil, "OVERLAY")
  local cross = (M.Theme and M.Theme.LOOK and M.Theme.LOOK.cross) or { 0.84, 0.79, 0.66, 0.40 }
  canvas._hvline:SetColorTexture(cross[1], cross[2], cross[3], cross[4]); canvas._hvline:SetWidth(1); canvas._hvline:Hide()
  canvas:HookScript("OnHide", function(self) hideHover(self) end)
  canvas:SetScript("OnUpdate", function(self)
    local function leave()
      hideHover(self)
      if self._lastHoverDay ~= nil then self._lastHoverDay = nil; if self._onHoverEnd then self._onHoverEnd() end end
    end
    local pts = self._pts
    if not pts or #pts == 0 or not self:IsMouseOver() then leave(); return end
    local CC = M.Theme and M.Theme.C
    local lx = GetCursorPosition() / self:GetEffectiveScale() - self:GetLeft()
    local best, bestd
    for i = 1, #pts do
      local d = pts[i].x - lx; if d < 0 then d = -d end
      if not bestd or d < bestd then bestd = d; best = pts[i] end
    end
    if not best then leave(); return end
    if self._onHover and best.day and best.day ~= self._lastHoverDay then
      self._lastHoverDay = best.day; self._onHover(best)
    end
    local top, bot = self._plotTop or self:GetHeight(), self._plotBot or 0
    local W, H = self:GetWidth(), self:GetHeight()
    self._hvline:ClearAllPoints()
    self._hvline:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", best.x, bot)
    self._hvline:SetHeight(math.max(1, top - bot)); self._hvline:Show()
    local reads = best.reads or { { kind = "price", y = best.y, l1 = best.label, l2 = best.sub } }
    local OFFX, OFFY = 9, 9   -- push the box up-and-right so the data point stays visible

    local function fill(m, a)  -- fill per kind, NO border (by request)
      if CC then m.box:SetBackdropColor(CC.bg2[1], CC.bg2[2], CC.bg2[3], a); m.box:SetBackdropBorderColor(0, 0, 0, 0) end
    end
    if self._compact then
      -- small preview: ONE box = current price (main) + a small line of qty / MA /
      -- fair / crafted (the Crafted line of the Watchlist and Trades cards)
      local price
      for _, r in ipairs(reads) do if r.kind == "price" then price = r; break end end
      price = price or reads[1]
      local ord = { qty = 1, ma = 2, fair = 3, craft = 4 }
      local extras = {}
      for _, r in ipairs(reads) do if r.kind ~= "price" and ord[r.kind] then extras[#extras + 1] = r end end
      table.sort(extras, function(a, b) return (ord[a.kind] or 9) < (ord[b.kind] or 9) end)
      local parts = {}
      for _, r in ipairs(extras) do parts[#parts + 1] = r.l1 end
      local sub = table.concat(parts, "  \194\183  ")
      local m = getReadout(self, 1)
      local dr, dg, db = TC("teal")
      m.dot:SetVertexColor(dr, dg, db, 1); m.dot:SetSize(7, 7)
      m.dot:ClearAllPoints(); m.dot:SetPoint("CENTER", self, "BOTTOMLEFT", best.x, price.y); m.dot:Show()
      fill(m, READ_STYLE.price.bg)
      m.t1:SetText(price.l1 or ""); m.t1:SetTextColor(TC("text"))
      m.t2:SetText(sub); m.t2:SetShown(sub ~= "")
      if sub ~= "" then m.t2:SetTextColor(TC("sub")) end
      local tw2, extra = (sub ~= "" and m.t2:GetStringWidth()) or 0, 0
      -- three or more read-outs wider than the chart (Floor MA, Fair and
      -- Crafted together): the small line takes two lines instead
      if #parts > 2 and tw2 + 14 > W - 4 then
        local h = math.ceil(#parts / 2)
        local a = table.concat(parts, "  \194\183  ", 1, h)
        local b = table.concat(parts, "  \194\183  ", h + 1)
        m.t2:SetText(a); local wa = m.t2:GetStringWidth() or 0
        m.t2:SetText(b); local wb = m.t2:GetStringWidth() or 0
        m.t2:SetText(a .. "\n" .. b)
        tw2, extra = math.max(wa, wb), 11
      end
      local tw = math.max(m.t1:GetStringWidth(), tw2)
      m.box:SetSize(tw + 14, (sub ~= "") and (34 + extra) or 20)
      -- sit the box ABOVE the top of the plot so it never covers the graph itself
      local hw = m.box:GetWidth() / 2
      local cx = best.x + OFFX + hw
      if cx + hw > W - 2 then cx = best.x - OFFX - hw end
      if cx - hw < 2 then cx = hw + 2 elseif cx + hw > W - 2 then cx = W - hw - 2 end
      m.box:ClearAllPoints(); m.box:SetPoint("BOTTOM", self, "BOTTOMLEFT", cx, top + 3)
      m.box:Show()
      if self._ro then for i = 2, #self._ro do self._ro[i].dot:Hide(); self._ro[i].box:Hide() end end
      return
    end

    -- big chart: one dot per series at its true value; the boxes form a SORTED,
    -- overlap-free stack beside the crosshair. Method:
    --   1) each box WANTS to sit at its own data height (clear association, same
    --      vertical order as the dots),
    --   2) a two-pass relaxation (top->bottom, then bottom->top) enforces a
    --      minimum gap between neighbours and the stack bounds -- overlap-free by
    --      construction; when space is tight the stack compresses instead,
    --   3) the whole stack moves to the side of the crosshair where the nearby
    --      curve occupies the stack's vertical span the LEAST (graph rising to
    --      the right -> boxes go left, and vice versa), with a hard flip at the
    --      plot edges so boxes never leave the canvas.
    -- A day with a spread bar shows one table instead (SpreadTable).
    if SpreadTable(self, best, self._readTop or (H - 2), 16) then return end
    if self._stab then self._stab:Hide() end
    local items = {}
    local maxW = 0
    for idx, r in ipairs(reads) do
      local st = READ_STYLE[r.kind] or READ_STYLE.qty
      local m = getReadout(self, idx)
      local dr, dg, db = TC(st.dot)
      m.dot:SetVertexColor(dr, dg, db, st.big and 1 or 0.9); m.dot:SetSize(st.big and 7 or 6, st.big and 7 or 6)
      m.dot:ClearAllPoints(); m.dot:SetPoint("CENTER", self, "BOTTOMLEFT", best.x, r.y); m.dot:Show()
      fill(m, st.bg)
      m.t1:SetText(r.l1 or ""); m.t1:SetTextColor(TC(st.txt))
      local has2 = r.l2 ~= nil and r.l2 ~= ""
      m.t2:SetText(has2 and r.l2 or ""); m.t2:SetShown(has2)
      if has2 then m.t2:SetTextColor(TC("sub")) end
      local tw = math.max(m.t1:GetStringWidth(), has2 and m.t2:GetStringWidth() or 0)
      local bw, bh = tw + 14, has2 and 34 or 20
      m.box:SetSize(bw, bh)
      if bw > maxW then maxW = bw end
      items[#items + 1] = { m = m, w = bw, h = bh, want = r.y, cy = r.y }
    end
    table.sort(items, function(a, b) return a.want > b.want end)   -- top box first
    local GAP = 3
    local hi, lo = self._readTop or (H - 2), 16   -- stack bounds: below the canvas top, above the date row
    local needH = -GAP                -- total height the stack requires
    for _, it in ipairs(items) do needH = needH + it.h + GAP end
    local spanVals = (#items > 1) and (items[1].want - items[#items].want) or 0
    local packed = (#items > 1) and (needH > spanVals + 20)   -- "no room between the graphs"

    -- vertical layout A (cyVal): each box near its own value, two-pass relaxation
    if not packed then
      for i, it in ipairs(items) do   -- pass 1 (top->bottom): drop below the upper neighbour
        local cy = it.want
        if cy + it.h / 2 > hi then cy = hi - it.h / 2 end
        if i > 1 then
          local up = items[i - 1]
          local need = up.cyVal - up.h / 2 - GAP - it.h / 2
          if cy > need then cy = need end
        end
        it.cyVal = cy
      end
      for i = #items, 1, -1 do        -- pass 2 (bottom->top): push back up off the floor
        local it = items[i]
        if it.cyVal - it.h / 2 < lo then it.cyVal = lo + it.h / 2 end
        if i < #items then
          local dn = items[i + 1]
          local need = dn.cyVal + dn.h / 2 + GAP + it.h / 2
          if it.cyVal < need then it.cyVal = need end
        end
        if it.cyVal + it.h / 2 > hi then it.cyVal = hi - it.h / 2 end
      end
    end
    -- vertical layout B (cyAbove): the whole stack above the highest data point
    do
      local cy = items[1].want + OFFY
      for i = #items, 1, -1 do
        local it = items[i]
        it.cyAbove = cy + it.h / 2
        cy = cy + it.h + GAP
      end
      local over = (items[1].cyAbove + items[1].h / 2) - hi
      if over > 0 then for _, it in ipairs(items) do it.cyAbove = it.cyAbove - over end end
    end

    -- SAFEGUARD: candidate layouts (value-aligned / above-stack, left / right of
    -- the crosshair) are SCORED by how much of the surrounding chart they would
    -- cover -- every nearby series point (price, fair, MA, qty, trades) inside a
    -- box counts, and spilling into the right value-label margin is penalized.
    -- The least-covering layout wins; ties prefer value-aligned and the right side.
    local function boxAt(it, side)
      local hw = it.w / 2
      local cx = best.x + side * (OFFX + hw)
      if cx - hw < 2 then cx = hw + 2 elseif cx + hw > W - 2 then cx = W - hw - 2 end
      return cx, hw
    end
    local function scoreOf(mode, side)
      local s = 0
      for _, it in ipairs(items) do
        local cy = (mode == "val") and it.cyVal or it.cyAbove
        local cx, hw = boxAt(it, side)
        local x1, x2 = cx - hw - 2, cx + hw + 2
        local y1, y2 = cy - it.h / 2 - 2, cy + it.h / 2 + 2
        for p = 1, #pts do
          local px = pts[p].x
          if px >= x1 and px <= x2 then
            if pts[p].reads then
              for _, r in ipairs(pts[p].reads) do
                if r.y and r.y >= y1 and r.y <= y2 then s = s + 1 end
              end
            elseif pts[p].y and pts[p].y >= y1 and pts[p].y <= y2 then
              s = s + 1
            end
          end
        end
        if self._plotRight and (cx + hw) > self._plotRight + 4 then s = s + 3 end
      end
      return s
    end
    local cands = {}
    local function addCand(mode, side)
      if side == 1 and best.x + OFFX + maxW > W - 2 then return end
      if side == -1 and best.x - OFFX - maxW < 2 then return end
      cands[#cands + 1] = { mode = mode, side = side }
    end
    if not packed then addCand("val", 1); addCand("val", -1) end
    addCand("above", 1); addCand("above", -1)
    if #cands == 0 then
      cands[1] = { mode = packed and "above" or "val", side = (best.x < W / 2) and 1 or -1 }
    end
    local bestC, bestS
    for _, c in ipairs(cands) do
      local s = scoreOf(c.mode, c.side)
      if not bestS or s < bestS then bestS, bestC = s, c end
    end

    for _, it in ipairs(items) do
      local cy = (bestC.mode == "val") and it.cyVal or it.cyAbove
      local cx = boxAt(it, bestC.side)
      it.m.box:ClearAllPoints()
      it.m.box:SetPoint("CENTER", self, "BOTTOMLEFT", cx, cy)
      it.m.box:Show()
    end
    if self._ro then for i = #reads + 1, #self._ro do self._ro[i].dot:Hide(); self._ro[i].box:Hide() end end
  end)
end

-- ===== Chart timeframe (1D / 1W / 1M / 3M / All) ============================
-- config.chartRange ("1" / "7" / "30" / "90" / "all"; unset = all) trims every
-- BIG chart to the last N days before its newest data point. Preview cards
-- (canvas._compact) follow their own config.previewRange (set in Settings).
-- 1D is the 24 hours before the newest scan, drawn from the intraday tail;
-- a chart without intraday points shows its last two daily points instead.
-- M.ChartRangeDays reads config.chartRange (Data.lua).
function M.PreviewRangeDays()
  local v = M.db and M.db.config and M.db.config.previewRange
  return tonumber(v)   -- nil for "all" / unset
end

-- 1D window over the account net-worth tail: the start t (float day) of the
-- 24 h before the newest point, or nil when fewer than two scans fall in it.
-- The Net Worth chart and the hero headline share it, so their ends match.
function M.NWWindow1D(newestDay)
  local ni = M.NWIntra and M.NWIntra()
  if not (ni and ni[1]) then return nil end
  local tEnd = (ni[#ni].ts - M.C.SCAN_DAY_0) / 86400
  if newestDay and newestDay > tEnd then tEnd = newestDay end
  local w0, c = tEnd - 1, 0
  for i = #ni, 1, -1 do
    if (ni[i].ts - M.C.SCAN_DAY_0) / 86400 >= w0 then c = c + 1 else break end
  end
  return (c >= 2) and w0 or nil
end

-- clock labels along a 1D axis (four marks over the 24 h window; span: the
-- axis length in days when a later neutral AH scan stretched it - the end
-- label then names that scan's time, the others keep their whole hours)
local function hourLabels(canvas, X, bottom, w0, span)
  for k = 0, 3 do
    local t = (k == 3) and (w0 + (span or 1)) or (w0 + k / 3)
    local anchor = (k == 0) and "LEFT" or ((k == 3) and "RIGHT" or "CENTER")
    Label(canvas, X(t), bottom - 12, M.Clock(math.floor(M.C.SCAN_DAY_0 + t * 86400)), anchor, TC("muted"))
  end
end

-- The first and the last day a point stands for: a value of a week or of four
-- (w, Archive.lua) lies in the middle of its period.
local function daysOf(p)
  if not p.w then return p.day, p.day end
  local from = p.day - (p.w == 28 and 14 or 3)
  return from, from + p.w - 1
end

-- days missing between two points?
local function dayGap(a, b)
  local _, to = daysOf(a)
  return daysOf(b) - to > 1
end

-- how the read-out names a point: its day, or the days its value covers
local function spanLabel(p, label)
  if not p.w then return label(p.day) end
  local from, to = daysOf(p)
  return M.DayLabel(from) .. " - " .. M.DayLabel(to)
end

local function applyRange(arr, days)
  local n = #arr
  if not days or n == 0 then return arr end
  local cutoff = arr[n].day - days + 1
  local out = {}
  for i = 1, n do if arr[i].day >= cutoff then out[#out + 1] = arr[i] end end
  return out
end

-- A young history (a handful of scan days) would stretch two lonely points to
-- the far edges of the plot, with the volume bars as thin sticks under them.
-- Cap the per-day step instead: the chart hugs the left edge with sensibly
-- sized, sensibly spaced bars and grows rightwards day by day.
-- Returns dayW (px per day), the effective plot width and whether it capped.
local function dayStep(pw, dSpan)
  if dSpan <= 5 and pw / dSpan > 52 then return 52, dSpan * 52, true end
  return pw / dSpan, pw, false
end

-- A flat or near-flat range still gets a readable scale: at least +-5% of the
-- price (one `unit` minimum), centred on the data. A fixed step would blow
-- copper noise up to full height on one item and dwarf a 7s price on another.
local function minSpan(lo, hi, unit)
  local need = math.max(hi * 0.10, unit)
  if hi - lo >= need then return lo, hi end
  local mid = (lo + hi) / 2
  return mid - need / 2, mid + need / 2
end

-- ===== Short dips stay out of the price line =================================
-- A day's low is the MIN over every scan of the day, so one bait offer (a few
-- units far below the market, gone within seconds) pulled the line down to it.
-- For the picture only - the archive, Fair, alerts, sync and the API keep the
-- real numbers:
--   * the rule: a price below the market / FAIR_TRIM, the market = the median
--     of up to three rows before it AND of up to three rows after it. A price
--     that falls and stays down passes the second half and is drawn.
--   * a row far above the level around it (a buyout, one dear ask) is no
--     market either: the normal price between two such spikes is no dip.
--   * at most DIP_RUN rows in a row; a longer low is a market, not a bait.
--   * the first and the newest row always stay: the line ends on the price the
--     headers show.
local DIP_RUN, DIP_SIDE = 2, 3

local function dipMedian(t)
  local n = #t
  if n == 0 then return nil end
  table.sort(t)
  if n % 2 == 1 then return t[(n + 1) / 2] end
  return (t[n / 2] + t[n / 2 + 1]) / 2
end

-- the market on one side (step -1 / +1) of row i: the median of the nearest
-- DIP_SIDE rows within `reach`, without the rows in `skip` and without those
-- above FAIR_TRIM x the median of all rows within reach. nil without any.
local function sideLevel(list, i, step, reach, skip)
  local t0, all = list[i].t, { list[i].v }
  for dir = -1, 1, 2 do
    local k = i + dir
    while list[k] and math.abs(list[k].t - t0) <= reach do
      all[#all + 1] = list[k].v
      k = k + dir
    end
  end
  table.sort(all)
  local cap = all[math.floor((#all + 1) / 2)] * (M.C.FAIR_TRIM or 1.5)
  local t, k = {}, i + step
  while list[k] and #t < DIP_SIDE and math.abs(list[k].t - t0) <= reach do
    if list[k].v <= cap and not (skip and skip[k]) then t[#t + 1] = list[k].v end
    k = k + step
  end
  return dipMedian(t)
end

-- list: ascending { t, v }, neighbours count up to `reach` (same unit as t)
-- away. Returns { [i] = the market level around a dip }, nil without dips.
local function findDips(list, reach)
  local f, n = M.C.FAIR_TRIM or 1.5, #list
  local dips
  local i = 2
  while i < n do
    local b, j = sideLevel(list, i, -1, reach, dips), i - 1
    if b then while j < n and list[j + 1].v * f < b do j = j + 1 end end
    if j >= i then
      local a = (j < n and j - i < DIP_RUN) and sideLevel(list, j, 1, reach) or nil
      local all = a ~= nil
      for k = i, j do if all and list[k].v * f >= a then all = false end end
      if all then
        dips = dips or {}
        for k = i, j do dips[k] = math.min(a, b) end
      end
      i = j + 1
    else
      i = i + 1
    end
  end
  return dips
end

-- The daily lows as the charts draw them: byDay[day] = price, and
-- dipOf[day] = the real low of a day whose dip was left out. Such a day shows
-- its last scan when that one was back at the market, else (one scan only, an
-- imported row) the straight line between its neighbours.
local DAY_REACH = 7
function M.ChartLows(series)
  local rows, byDay, dipOf = {}, {}, {}
  for day, v in pairs(series) do
    if v.low then
      byDay[day] = v.low
      rows[#rows + 1] = { t = day, v = v.low, cur = v.cur, w = v.w }
    end
  end
  table.sort(rows, function(a, b) return a.t < b.t end)
  local n, f = #rows, M.C.FAIR_TRIM or 1.5
  if n < 3 then return byDay, dipOf end
  -- pass 1: the settled price of each day - its last scan where the low lies
  -- far under it - so several bait days in a row do not vouch for each other
  local settled = {}
  for i, r in ipairs(rows) do
    settled[i] = { t = r.t, v = (r.cur and r.v * f < r.cur) and r.cur or r.v }
  end
  local gone = findDips(settled, DAY_REACH) or {}
  -- pass 2: each day's low against the settled days around it
  local open = {}
  for i = 2, n - 1 do
    local r, ref = rows[i], gone[i]
    -- a value of a week or more is a median already (Archive.lua): a neighbour, no dip
    if r.w then ref = nil
    elseif not ref and settled[i].v ~= r.v then
      local b, a = sideLevel(settled, i, -1, DAY_REACH, gone), sideLevel(settled, i, 1, DAY_REACH, gone)
      if a and b and r.v * f < math.min(a, b) then ref = math.min(a, b) end
    end
    if ref then
      dipOf[r.t] = r.v
      if r.cur and r.cur * f >= ref and r.cur <= ref * f then byDay[r.t] = r.cur
      else open[i] = true end
    end
  end
  for i in pairs(open) do
    local a, b = i - 1, i + 1
    while open[a] do a = a - 1 end
    while open[b] do b = b + 1 end
    local va, vb = byDay[rows[a].t], byDay[rows[b].t]
    byDay[rows[i].t] = math.floor(va + (vb - va) * (rows[i].t - rows[a].t) / (rows[b].t - rows[a].t) + 0.5)
  end
  return byDay, dipOf
end

-- the same rule on an intraday list (ascending by ts), after M.IntraTrim: that
-- one only knows neighbours within 6 h. Returns the list without the dips.
local SCAN_REACH = 3 * 86400
function M.ChartScans(list)
  if not list or #list < 3 then return list end
  local pts = {}
  for i, e in ipairs(list) do pts[i] = { t = e.ts, v = e.low } end
  local dips = findDips(pts, SCAN_REACH)
  if not dips then return list end
  local out = {}
  for i, e in ipairs(list) do if not dips[i] then out[#out + 1] = e end end
  return out
end

-- Floor MA shared by the market and the holding chart: a trailing simple MA of
-- the daily lows over `period` calendar days, computed over the item's WHOLE
-- history (the series), not over the days the timeframe shows: the first day
-- of 1W or 1D averages the days before it exactly like 1M does, so every
-- timeframe draws the same values. The period follows the length of the
-- history (capped at 20, at least 4, shorter on a young history so it still
-- shows) - never the timeframe. It starts once a full window of history exists.
-- It averages the lows the price line draws (M.ChartLows, short dips left out).
-- Returns byDay[day] = ma (copper) and the ascending list of those days.
local function FloorMA(series)
  local lows = M.ChartLows(series)
  local days = {}
  for day, v in pairs(series) do
    if v.low and v.low > 0 then days[#days + 1] = day end
  end
  table.sort(days)
  local byDay, list, nd = {}, {}, #days
  if nd == 0 then return byDay, list end
  local dMin = days[1]
  local period = math.min(20, math.max(4, math.floor((days[nd] - dMin) / 3)))
  for i = 1, nd do
    local d = days[i]
    if d - dMin >= period - 1 then
      local s, c = 0, 0
      for j = i, 1, -1 do
        if d - days[j] >= period then break end
        s = s + lows[days[j]]; c = c + 1
      end
      byDay[d] = s / c; list[#list + 1] = d
    end
  end
  return byDay, list
end

-- The entry of a day-vertex overlay (Floor MA, Fair) where the price line
-- starts (xEdge: the plot's left edge, on 1D the first scan in the window).
-- Its vertices sit on the day rows the chart shows, and the first of them can
-- lie well right of that (1W: that day's last scan; 1D: a row inside the
-- 24 h window). When the line has a day before the window, that day's value
-- (at its own x, left of xEdge) joins the first vertex in a straight line,
-- cut at xEdge - the line then starts together with the price line.
-- maBy[day] = value (copper), maDays = its ascending day list (the Fair line
-- passes fairByDay / fairDays). Returns the y at xEdge or nil.
local function maEdgeY(maBy, maDays, firstDay, x1, y1, xEdge, X, Y)
  if not (x1 > xEdge + 0.5) then return nil end
  local prev
  for _, d in ipairs(maDays) do
    if d >= firstDay then break end
    prev = d
  end
  if not prev then return nil end
  local x0 = X(prev)
  if not (x0 < xEdge) then return nil end
  local y0 = Y(maBy[prev] / 10000)
  return y0 + (y1 - y0) * (xEdge - x0) / (x1 - x0)
end

-- Single outliers of an intraday point list go by M.IntraTrim (Data.lua).

-- ===== Price spread ("Spread" toggle) =========================================
-- One bar per day behind the price line: how the units on offer spread over the
-- prices (Data.lua M.SpreadDays, the last full scan of that day). Thin stem =
-- the cheapest quarter of the units, from the price line up to p25; thick bar =
-- the middle half, p25 to p75, with a notch at p50; dimmer stem = p75 to p95.
-- The dearest 5 % are left out; a stem beyond the scale fades out over the bar.
-- Gold below that day's Fair, violet above.
-- The history starts with the first full scan that stored it; days without
-- one show the price line alone.
-- How far thick bars may raise the scale above everything else in the chart:
-- this share of the height the rest takes, at least this share of its top price
-- (a flat line). The stems never raise it: they show the dear end of the book,
-- where a few absurd auctions would push the price line to the bottom.
local SPREAD_ROOM, SPREAD_ROOM_FLAT = 0.35, 0.15

-- the bars of a chart, by the index of the day in arr: { [i] = { p25, p50, p75,
-- p95 } }, second value: how many. Items by id only - a suffix series (its own
-- key) shares the id with its siblings, whose offers are not its own.
function M.ChartSpread(arr, key)
  local out, n = {}, 0
  local days = M.SpreadDays and tonumber(key) and M.SpreadDays(key)
  for i = 1, days and #arr or 0 do
    local q = days[arr[i].day]
    if q then out[i] = q; n = n + 1 end
  end
  return out, n
end

-- The switch: off unless chosen (config.chartSpread, additive). It sits in the
-- button row over the big chart, left of the price alert, and rules the chart
-- dock at the AH too, which draws like the big chart.
local function SpreadOn()
  return (M.db and M.db.config and M.db.config.chartSpread) == true
end
local spreadToggle
local function PlaceSpreadToggle(canvas)
  local T = M.Theme
  if canvas ~= M.canvas or canvas._compact or not (T and T.Checkbox and M.alertUI and M.alertUI.bar) then return end
  if not spreadToggle then
    spreadToggle = T.Checkbox(M.alertUI.bar, "Spread", function(on)
      if M.db and M.db.config then M.db.config.chartSpread = on or nil end
      if M.RerenderCharts then M.RerenderCharts() end
    end)
    spreadToggle:Dense()
    spreadToggle:SetPoint("LEFT", canvas, "TOPLEFT", 10, -13)
    if T.HelpTip then
      T.HelpTip(spreadToggle, "Price spread", {
        "Shows how the units on offer spread over the prices, one bar per day behind the price line.",
        "Thin stem = the cheapest 25% of the units. Thick bar = the middle half, with a notch where half of them are listed. Dimmer stem = up to 95%, fading out where it leaves the chart; the most expensive 5% are left out.",
        "Gold = below Fair, violet = above it.",
        "Midas records this at every full scan and keeps 90 days. Days without your own full scan show the price line only. Hover a day for the numbers.",
        "Help > Spread bars takes one of your bars apart and shows a whole month of them." })
    end
    M.spreadToggle = spreadToggle
  end
  spreadToggle:SetChecked(SpreadOn())
end

-- the read-out of a bar; q makes the hover draw the day as one table
-- (SpreadTable), l1 / l2 are for a chart too low for it
local function spreadRead(q, y)
  return { kind = "spread", y = y, q = q, l1 = "Half of the units up to  " .. M.MoneyPlain(q[2]),
    l2 = "25-75%  " .. M.MoneyPlain(q[1]) .. " \226\128\147 " .. M.MoneyPlain(q[3]) }
end

-- one bar at x, w px wide. low / fair in copper (fair may be nil: all gold);
-- Yc = copper -> y, kept inside the plot; cut = the price at its upper edge
local SPREAD_FADE = { 0.5, 0.35, 0.22, 0.1 }   -- a stem that leaves the scale fades out, 6 px a step
local function SpreadBar(canvas, q, x, w, low, fair, Yc, cut)
  local gr, gg, gb = TC("teal")
  local pr, pg, pb = TC("purple")
  local yf = fair and Yc(fair) or math.huge
  local function put(width, y0, y1, r, g, b, a)
    if y1 - y0 < 0.5 then return end
    local t = GetTex(canvas, "BORDER")
    t:SetDrawLayer("BORDER", -1)            -- over the volume bars, under the glow and every line
    t:SetTexture(WHITE); t:SetVertexColor(r, g, b, a)
    t:SetSize(width, y1 - y0); t:ClearAllPoints()
    t:SetPoint("BOTTOM", canvas, "BOTTOMLEFT", x, y0)
  end
  -- the colour changes exactly at Fair
  local function part(width, y0, y1, a)
    put(width, y0, math.min(y1, yf), gr, gg, gb, a)
    put(width, math.max(y0, yf), y1, pr, pg, pb, a)
  end
  local y0, y1, y2, y3, y4 = Yc(low), Yc(q[1]), Yc(q[2]), Yc(q[3]), Yc(q[4])
  local stem = (w >= 5) and 2 or 1
  part(stem, y0, y1, (w >= 3) and 0.75 or 0.4)
  if q[4] <= cut then part(stem, y3, y4, (w >= 3) and 0.5 or 0.25)
  else
    for k, a in ipairs(SPREAD_FADE) do
      part(stem, y3 + (k - 1) * 6, math.min(y4, y3 + k * 6), (w >= 3) and a or a / 2)
    end
  end
  if y3 - y1 < 3 then local m = (y1 + y3) / 2; y1, y3 = m - 1.5, m + 1.5 end   -- all at one price
  part(w, y1, y3, 0.72)
  if w >= 3 and y3 - y1 >= 7 then
    local br, bg, bb = TC("bg0")
    local yn = math.max(y1 + 1, math.min(y3 - 3, y2 - 1))
    local t = GetTex(canvas, "BORDER")
    t:SetDrawLayer("BORDER", 0)
    t:SetTexture(WHITE); t:SetVertexColor(br, bg, bb, 0.9)
    t:SetSize(w, 2); t:ClearAllPoints(); t:SetPoint("BOTTOM", canvas, "BOTTOMLEFT", x, yn)
  end
end

-- hover text of an intraday point: an own scan names its time, a server point
-- its bucket ("15:00-18:00", with an en dash) and, on a second line, its source
local SRV_NOTE = "Midas Server  \194\183  all scanners"
local function intraWhen(e)
  if e.srv and e.b0 and e.b1 then
    return "  " .. M.ClockSpan(e.b0, e.b1)
  end
  return "  " .. M.Clock(e.ts)
end

-- ===== All-time line (Scalable style: thin teal line over the full history) ==
function M.RenderAllTime(canvas, key)
  ResetPools(canvas)
  canvas._winT0, canvas._winT1 = nil, nil
  if not key then return end
  PlaceSpreadToggle(canvas)
  local series = M.GetSeries(key)
  if not series then return end
  -- big charts follow the global timeframe, preview cards their own setting;
  -- a canvas can pin its own range ("7"/"30"/"90"/"all" - the tooltip chart)
  local rangeDays
  -- the spike repair chart (Settings.lua) has its own 1D / 1W (_cutDays) and
  -- draws like the big chart, intraday points included
  if canvas._rangeOverride then rangeDays = tonumber(canvas._rangeOverride)
  elseif canvas._cutDays then rangeDays = canvas._cutDays
  elseif canvas._compact then rangeDays = M.PreviewRangeDays()
  -- a big chart with a timeframe of its own ("1" / "7" / "30" / "90" / "all":
  -- the chart dock at the AH, UI.lua) draws like the big chart on that range
  elseif canvas._ownRange then rangeDays = tonumber(canvas._ownRange)
  else rangeDays = M.ChartRangeDays() end
  -- past three months a value stands for a week, later for four (Archive.lua, row.w)
  if not rangeDays or rangeDays >= 90 then series = M.GetHistory(key) end
  local arr = {}
  -- the lows without short dips (M.ChartLows); the spike repair works on the
  -- stored prices and shows them as they are
  local lows, dipOf
  if not canvas._cutDays then lows, dipOf = M.ChartLows(series) end
  for day, v in pairs(series) do
    arr[#arr + 1] = { day = day, low = lows and lows[day] or v.low, cur = v.cur, qty = v.qty or 0,
                      dip = dipOf and dipOf[day], w = v.w }
  end
  table.sort(arr, function(a, b) return a.day < b.day end)
  -- 1D keeps the last two scan days as backbone: the 24 h window reaches back
  -- into yesterday (big chart only; previews have no 1D)
  local is1D = not canvas._compact and not canvas._rangeOverride and rangeDays == 1
  arr = applyRange(arr, is1D and 2 or rangeDays)
  local n = #arr
  local W, H = canvasSize(canvas)
  if not W then return end   -- the client keeps the size to itself: no picture
  if n == 0 then Label(canvas, W / 2, H / 2, "No data", "CENTER", TC("muted")); return end

  -- 1W / 1D intraday: per-scan points from the intraday tail (big chart only).
  -- Every intraday day also has a daily row (CommitScan writes both), so the
  -- day list in arr stays the backbone; lastOf marks each day's newest point.
  -- win0 (1D only) is the window start as a float day.
  -- The server's intraday points (Datalink.lua M.ServerIntra: the median of
  -- all scanners per time bucket, delivered by the companion app) join the own
  -- scans: never in a bucket that holds an own scan (own scans are exact), only
  -- on days with a daily row in this chart and only inside the window. The
  -- merged list then loses its single outliers (M.IntraTrim) - for the picture
  -- only: daily rows, Fair, sync and the stores stay as they are.
  local ipts, covered, lastOf, win0
  -- big charts on the global 1W / 1D timeframe only (a canvas with its own
  -- pinned range never takes intraday points)
  if not canvas._compact and not canvas._rangeOverride and (rangeDays == 7 or is1D) then
    local st
    if M.IntraList then st = M.IntraList(key)
    else
      local ist = M.db and M.db.intra and M.db.intra[M.RealmKey()]
      st = ist and ist[key]
    end
    local srv = not canvas._rangeOverride and M.ServerIntra and M.ServerIntra(key)
    if (st and st[1]) or srv then
      local D0 = M.C.SCAN_DAY_0
      local all = {}
      for i = 1, (st and #st or 0) do
        local t = (st[i].ts - D0) / 86400
        all[#all + 1] = { day = math.floor(t), t = t, ts = st[i].ts, low = st[i].low, qty = st[i].qty or 0 }
      end
      local nOwn = #all
      if srv then
        local rows = {}
        for i = 1, n do rows[arr[i].day] = true end
        for _, p in ipairs(srv) do
          local mine = false
          for j = 1, nOwn do
            local o = all[j].ts
            if o >= p.b0 and o < p.b1 then mine = true; break end
          end
          if not mine then
            local t = (p.ts - D0) / 86400
            all[#all + 1] = { day = math.floor(t), t = t, ts = p.ts, low = p.low, qty = p.qty or 0,
                              srv = true, b0 = p.b0, b1 = p.b1, row = rows[math.floor(t)] or false }
          end
        end
        if #all > nOwn then
          table.sort(all, function(a, b)
            if a.ts ~= b.ts then return a.ts < b.ts end
            return not a.srv and b.srv or false
          end)
        end
      end
      all = M.IntraTrim(all)
      if not canvas._cutDays then all = M.ChartScans(all) end
      -- the newest day ends on the price the headers show (Logic.lua: a newer
      -- live price, else the row's current price) when that one is newer than
      -- the day's last server point: it joins as an own point at its time
      local nd = arr[n].day
      local lastNew
      for _, e in ipairs(all) do
        if e.day == nd and e.row ~= false and (not lastNew or e.ts >= lastNew.ts) then lastNew = e end
      end
      if lastNew and lastNew.srv then
        local rec = series[nd]
        local lv = M.FreshLive and M.FreshLive(key, rec, nd)
        local cp, cts, cq
        if lv and lv.p and M.DayOf(lv.ts) == nd then
          cp, cts, cq = lv.p, lv.ts, tonumber(lv.q)
        elseif rec and rec.cur and rec.ts and math.floor((rec.ts - D0) / 86400) == nd then
          cp, cts = rec.cur, rec.ts
        end
        -- a synced row carries the sender's clock: never past now
        if cts and cts > time() then cts = time() end
        if cts and cts > lastNew.ts then
          all[#all + 1] = { day = nd, t = (cts - D0) / 86400, ts = cts, low = cp, qty = cq or arr[n].qty or 0 }
          table.sort(all, function(a, b) return a.ts < b.ts end)
        end
      end
      local cutoff = arr[n].day - 6
      if is1D then
        local tEnd = arr[n].day
        for _, e in ipairs(all) do
          if e.row ~= false and e.t > tEnd then tEnd = e.t end
        end
        win0 = tEnd - 1
      end
      for _, e in ipairs(all) do
        if e.row ~= false and ((win0 and e.t >= win0) or (not win0 and e.day >= cutoff)) then
          ipts = ipts or {}
          ipts[#ipts + 1] = e
        end
      end
      if ipts and #ipts < 2 then ipts = nil end
      if ipts then
        covered, lastOf = {}, {}
        for _, e in ipairs(ipts) do covered[e.day] = true; lastOf[e.day] = e end
      end
    end
  end
  -- 1D: keep the day rows the window shows (covered by a scan inside it, or a
  -- synced daily row starting inside it); without two scans in the window the
  -- chart falls back to the last two daily points
  if is1D then
    local keep = {}
    if ipts then
      for i = 1, n do
        if covered[arr[i].day] or arr[i].day >= win0 then keep[#keep + 1] = arr[i] end
      end
    end
    if keep[1] then arr = keep else ipts, covered, lastOf, win0 = nil, nil, nil, nil end
    n = #arr
  end
  -- a trade counts for the 1D chart only inside the window
  local function inWin(e)
    return not win0 or (e.ts and (e.ts - M.C.SCAN_DAY_0) / 86400 >= win0) or false
  end

  -- the newest day's point is the CURRENT price (that day's latest scan, the
  -- number the headers show); older days plot their daily low. A day covered
  -- by intraday points ends on its last point and scales by it: its daily low
  -- may lie before the 1D window or be the single dip the line left out.
  for i = 1, n do
    local lp = lastOf and lastOf[arr[i].day]
    arr[i].px = lp and lp.low or arr[i].low
  end
  if arr[n].cur and not (lastOf and lastOf[arr[n].day]) then arr[n].px = arr[n].cur end
  -- a newer live price from the same day (Data.lua) is what the headers show
  local lv = M.FreshLive and not (lastOf and lastOf[arr[n].day]) and M.FreshLive(key, series[arr[n].day], arr[n].day)
  if lv and M.DayOf(lv.ts) == arr[n].day then arr[n].px = lv.p end

  local vmin, vmax = math.huge, -math.huge
  for _, p in ipairs(arr) do
    local g = p.px / 10000
    if g < vmin then vmin = g end
    if g > vmax then vmax = g end
  end
  if ipts then
    for _, p in ipairs(ipts) do
      local g = p.low / 10000
      if g < vmin then vmin = g end
      if g > vmax then vmax = g end
    end
  end
  -- overlays NEAR the data (within 30% outside its range) are pulled into the
  -- scale so they draw at their true height; a far-off value stays out -- one
  -- bargain flip or a mistyped limit would squash the price line flat and pile
  -- the edge labels into each other
  local lo0, hi0 = vmin, vmax
  local function widen(g)
    if g >= lo0 * 0.7 and g <= hi0 * 1.3 then
      if g < vmin then vmin = g end
      if g > vmax then vmax = g end
    end
  end
  -- the "Spread" toggle: big charts only. Its bars join the scale last, below
  local spread, spreadN
  if SpreadOn() and not canvas._compact and not canvas._rangeOverride and not canvas._cutDays then
    spread, spreadN = M.ChartSpread(arr, key)
    if spreadN == 0 then spread = nil end
  end
  -- your trade dots draw at their realized UNIT price; sells usually clear
  -- ABOVE the daily low the line is built from. Big chart only (previews show
  -- no dots, tighter scale).
  if M.chartTrades ~= false and not canvas._compact and not canvas._cutDays and M.db and M.db.trade and M.db.trade.log then
    local id = (M.BaseID and M.BaseID(key)) or tonumber(key)
    if id then
      local realm = M.RealmKey()
      local d0, d1 = arr[1].day, arr[n].day
      for _, e in ipairs(M.db.trade.log) do
        if e.id == id and e.realm == realm and (e.kind == "sold" or e.kind == "bought")
           and (e.gross or 0) > 0 and e.day and e.day >= d0 and e.day <= d1 and inWin(e) then
          local cnt = (e.count and e.count > 0) and e.count or 1
          widen((e.gross / cnt) / 10000)
        end
      end
    end
  end
  -- price-alert limits (Settings "Alert lines in charts"). Big chart only --
  -- previews and the tooltip chart stay clean.
  local alertRec
  if not canvas._compact and not canvas._rangeOverride and not canvas._cutDays
     and M.db and M.db.config and M.db.config.alertLines ~= false and M.db.alerts then
    local ar = M.db.alerts[M.RealmKey()]
    local a = ar and ar[tostring(key)]
    if a and (a.below or a.above) then
      alertRec = a
      if a.below then widen(a.below / 10000) end
      if a.above then widen(a.above / 10000) end
    end
  end
  -- Fair-price TRAILING series (sell-odds ratio applied to the trailing 7-day
  -- floor, so it drifts with the market level). The "Fair" toggle skips the
  -- series here, which drops the line, its read-outs and its label below.
  local fairByDay, fairDays = {}, {}
  if M.chartFair ~= false and M.FairSeries then
    for _, e in ipairs(M.FairSeries(series, key)) do
      fairByDay[e.day] = e.fair; fairDays[#fairDays + 1] = e.day
    end
    for i = 1, n do
      local fv = fairByDay[arr[i].day]
      if fv then widen(fv / 10000) end
    end
  end
  -- Floor MA ("Floor MA" toggle): its values come from the whole history
  -- (FloorMA), so a trend from before the window can put it beside the price
  -- range: the shown days join the scale like Fair (near ones only, the widen
  -- rule); a far-off day breaks the line below and its read-out says off scale
  local maBy, maDays
  if M.chartMA then
    maBy, maDays = FloorMA(M.GetHistory(key) or series)
    for i = 1, n do
      local v = maBy[arr[i].day]
      if v then widen(v / 10000) end
    end
  end
  -- what it costs to MAKE (Crafting tab, newest prices, make or buy per
  -- material): a mint line in the big chart. The header's "Crafted" toggle on
  -- the Charts tab (config.chartCraft) hides it, Settings "Craft lines" too with the
  -- tooltip lines, the Crafting (beta) switch together with everything crafting.
  -- On a day range it follows the cost over time (craftByDay): every earlier
  -- day of the chart priced with that day's materials (Crafting.lua
  -- M.CraftCostOn), the newest day at the cost above. A day on which some
  -- material had no price yet (an item that reached the auction house later)
  -- stays empty instead of plotting a cost without it.
  -- 1D with intraday points follows the cost through the day (craftAt, keyed
  -- by the ipts entry): at every scan of the 24 h line each material counts at
  -- its newest scan before it (M.CraftCostAt), the line's end at the cost
  -- above; single outliers go by the rule of the price points (M.IntraTrim).
  -- A chart without any complete earlier point keeps the dashed level line.
  -- craftEnd: on 1D the cost now, when the price line ends on a daily row of
  -- the newest day without own scans (pts[n] at dayX[n], after every ipts)
  -- The preview cards of the Watchlist and Trades tabs (canvas._craft, UI.lua
  -- CreateChartCard) draw the line too, by day, behind the header's "Crafted"
  -- toggle (config.watchCraft); every other preview stays without it.
  local craftNow, craftByDay, craftAt, craftEnd
  local cfgC = M.db and M.db.config
  local craftHere
  if canvas._compact then craftHere = canvas._craft and not (cfgC and cfgC.watchCraft == false)
  elseif canvas._cutDays then craftHere = false
  else craftHere = not (cfgC and cfgC.chartCraft == false) end
  if craftHere and not canvas._rangeOverride and M.CraftCost
     and not (cfgC and cfgC.tooltipCraft == false)
     and (not M.CraftingOn or M.CraftingOn()) then
    local cid = (M.BaseID and M.BaseID(key)) or tonumber(key)
    local cc = cid and M.CraftCost(cid)
    if cc and cc.now and cc.now > 0 then
      craftNow = cc.now
      widen(craftNow / 10000)
      if win0 and ipts and M.CraftCostAt then
        local list, ni = {}, #ipts
        local atEnd = lastOf[arr[n].day] == ipts[ni]
        for j = 1, atEnd and ni - 1 or ni do
          local e = ipts[j]
          local c, ok = M.CraftCostAt(cid, e.ts)
          if ok then list[#list + 1] = { ts = e.ts, low = c, e = e } end
        end
        if list[1] then
          if atEnd then list[#list + 1] = { ts = ipts[ni].ts, low = craftNow, e = ipts[ni] } end
          craftAt = {}
          for _, p in ipairs(M.IntraTrim(list)) do
            craftAt[p.e] = p.low
            widen(p.low / 10000)
          end
          -- (only after the last scan: the line needs strictly rising x)
          if not atEnd and arr[n].day > ipts[ni].t then craftEnd = craftNow end
        end
      elseif not win0 and M.CraftCostOn and n >= 2 then
        local byDay, got = {}, false
        for i = 1, n - 1 do
          local c, ok = M.CraftCostOn(cid, arr[i].day)
          if ok then byDay[arr[i].day] = c; got = true end
        end
        if got then
          byDay[arr[n].day] = craftNow
          -- a single day far off both neighbours (one material's one-day spike
          -- or dip) leaves the line, the rule of M.IntraTrim on day points:
          -- above max(neighbours) x FAIR_TRIM or below min(neighbours) /
          -- FAIR_TRIM, both neighbours at most 3 days away, judged against the
          -- original neighbours; the first and the newest day stay
          local f, ds, drop = M.C.FAIR_TRIM or 1.5, {}, {}
          for i = 1, n do if byDay[arr[i].day] then ds[#ds + 1] = arr[i].day end end
          for j = 2, #ds - 1 do
            if ds[j] - ds[j - 1] <= 3 and ds[j + 1] - ds[j] <= 3 then
              local a, e, b = byDay[ds[j - 1]], byDay[ds[j]], byDay[ds[j + 1]]
              local lo, hi = math.min(a, b), math.max(a, b)
              if e * f < lo or e > f * hi then drop[#drop + 1] = ds[j] end
            end
          end
          for _, d in ipairs(drop) do byDay[d] = nil end
          craftByDay = byDay
          for i = 1, n - 1 do
            local c = byDay[arr[i].day]
            if c then widen(c / 10000) end
          end
        end
      end
    end
  end
  -- your own scans at a neutral auction house (Booty Bay, Gadgetzan, Everlook;
  -- Data.lua M.NeutralSeries): each day's lowest price there as a rose line,
  -- Settings "Neutral AH line in charts" (config.chartNeutral, default off).
  -- Big chart only, days of the chart's span only. 1D shows each day's row at
  -- its newest neutral scan with that scan's price (cur at ts), only inside
  -- the window. A neutral visit right after your newest scan of the item
  -- stretches the axis to it (see the X axis): on a day range up to one day
  -- after the newest day, on 1D up to 6 hours after the window's end. Near
  -- values join the scale (the widen rule); the neutral AH is often far
  -- dearer, and such a day breaks the line and says off scale like Fair.
  local neuPts
  if not canvas._compact and not canvas._rangeOverride and cfgC and cfgC.chartNeutral == true
     and M.NeutralSeries then
    local ns = M.NeutralSeries(key)
    if ns then
      local D0, d0, d1 = M.C.SCAN_DAY_0, arr[1].day, arr[n].day
      for day, r in pairs(ns) do
        if type(day) == "number" and type(r) == "table" and type(r.low) == "number" and r.low > 0 then
          local t, v = nil, r.low
          if win0 then
            t = type(r.ts) == "number" and (r.ts - D0) / 86400 or nil
            if t and (t < win0 or t > win0 + 1.25) then t = nil end
            if type(r.cur) == "number" and r.cur > 0 then v = r.cur end
          elseif day >= d0 and day <= d1 + 1 then
            t = day
          end
          if t then
            neuPts = neuPts or {}
            neuPts[#neuPts + 1] = { day = day, t = t, low = v, ts = r.ts }
            widen(v / 10000)
          end
        end
      end
      if neuPts then table.sort(neuPts, function(a, b) return a.t < b.t end) end
    end
  end
  -- the spread bars take only what room is left to them (SPREAD_ROOM): a bar
  -- beyond it runs into the upper edge, the hover has the number
  if spread then
    local room = math.max((vmax - vmin) * SPREAD_ROOM, vmax * SPREAD_ROOM_FLAT)
    local top, low = vmax + room, vmin - room
    for _, q in pairs(spread) do
      vmin = math.min(vmin, math.max(q[1] / 10000, low))
      vmax = math.max(vmax, math.min(q[3] / 10000, top))
    end
  end
  vmin, vmax = minSpan(vmin, vmax, 0.0001)
  local pad = (vmax - vmin) * 0.15
  vmin, vmax = math.max(0, vmin - pad), vmax + pad

  -- round-number price labels in a left gutter, only on the big Charts-tab
  -- chart and only when switched on (Settings > Charts > Price axis labels,
  -- off by default); previews and tooltip charts keep the plain frame
  -- (and on the chart dock at the AH, canvas._ownRange, which draws like it)
  local valueTicks = (canvas == M.canvas or (canvas._ownRange and true)) and not canvas._compact
    and M.db and M.db.config and M.db.config.chartValueTicks == true
  local left, right, top, bottom = valueTicks and gut(56) or 10, gut(56), 14, gut(18)
  local pw, ph = W - left - right, H - top - bottom
  -- TIME-based X axis: missing scan days now show as real horizontal gaps
  -- (the old index-based axis hid them and the downsample made duplicate points).
  local dMin, dMax = arr[1].day, arr[n].day
  -- float span: intraday points sit at their time of day between the day marks
  -- 1W starts at the line's first point, like the Net Worth chart: the first
  -- scan of a covered first day (its midnight left an empty strip at the left
  -- edge, where only the Fair / Floor MA entry ran), else the first day row
  -- without scans (that row sits at its midnight)
  local tMin, tMax = dMin, dMax
  if ipts then
    tMin = ipts[1].t
    for i = 1, n do
      if not lastOf[arr[i].day] then
        if arr[i].day < tMin then tMin = arr[i].day end
        break
      end
    end
    if ipts[#ipts].t > tMax then tMax = ipts[#ipts].t end
  end
  -- 1D: the axis is exactly the 24 h window, full width (no young-history cap;
  -- longer only when a later neutral AH scan stretches it, below)
  if win0 then tMin, tMax = win0, win0 + 1 end
  -- a neutral AH scan after your newest scan of the item (the scale block
  -- lets it through up to a day / 6 hours later) stretches the axis to it
  local neuEnd = neuPts and neuPts[#neuPts].t
  if neuEnd and neuEnd > tMax then tMax = neuEnd else neuEnd = nil end
  -- the plotted span in epoch seconds (the spike repair cuts this window)
  canvas._winT0 = M.C.SCAN_DAY_0 + tMin * 86400
  canvas._winT1 = M.C.SCAN_DAY_0 + tMax * 86400
  local dSpan = math.max(1, tMax - tMin)
  local dayW, capped
  if win0 then dayW, capped = pw / dSpan, false
  else dayW, pw, capped = dayStep(pw, dSpan) end
  local function X(day) return left + (day - tMin) * dayW end
  local function Y(g) return bottom + (g - vmin) / (vmax - vmin) * ph end
  local function inScale(g) return g >= vmin and g <= vmax end
  local function clampY(g) local y = Y(g); if y < bottom then y = bottom elseif y > bottom + ph then y = bottom + ph end return y end

  -- faint guide lines at the round price values, drawn before the price line
  -- (the scale's 15 % padding keeps every step from 1g up at whole silver);
  -- their labels follow with the other edge labels below
  local ticks
  if valueTicks and ph > 0 then
    local step = valueTickStep((vmax - vmin) * 10000, ph)
    if step then
      ticks = {}
      local gr, gg, gb = TC("sub")
      for copper = math.ceil((vmin * 10000) / step) * step, vmax * 10000, step do
        ticks[#ticks + 1] = copper
        local y = Y(copper / 10000)
        Seg(canvas, left, y, left + pw, y, 1, gr, gg, gb, 0.18)
      end
    end
  end

  -- one x and one quantity per day, shared by its bar, line point, Fair/MA
  -- vertices and read-outs: a 1W day covered by intraday scans sits at its
  -- LAST scan with that scan's quantity (the daily row would sit at midnight
  -- with the daily MIN and the day's peak supply)
  local dayX, dayQ = {}, {}
  for i = 1, n do
    local lp = lastOf and lastOf[arr[i].day]
    dayX[i] = lp and X(lp.t) or X(arr[i].day)
    dayQ[i] = lp and (lp.qty or 0) or (arr[i].qty or 0)
  end
  local qmax, volH = 0, ph * 0.40
  for i = 1, n do if dayQ[i] > qmax then qmax = dayQ[i] end end
  if ipts then for _, e in ipairs(ipts) do if (e.qty or 0) > qmax then qmax = e.qty end end end
  local function qtyY(q) return (qmax > 0) and (bottom + volH * (q / qmax)) or bottom end

  -- subtle volume bars (quantity per day) at each day's real time position;
  -- with intraday points (1W, 1D) one bar per scan, so every Qty read-out of
  -- the hover sits on its own bar (a day bar at the last scan only left the
  -- earlier scans' Qty floating over empty ground); days without scans keep
  -- their day bar. Scans minutes apart sit a few px apart (1W: 12 minutes =
  -- 1.4 px): such a bar stays narrower than 0.8 x the gap to its nearest
  -- neighbour, so close scans stand side by side instead of on top of each other
  local bars = {}
  if ipts then
    for i = 1, n do if not lastOf[arr[i].day] then bars[#bars + 1] = { x = dayX[i], q = dayQ[i] } end end
    for _, e in ipairs(ipts) do bars[#bars + 1] = { x = X(e.t), q = e.qty or 0 } end
    local bw = math.max(2, math.min(10, pw / (#bars * 3)))
    table.sort(bars, function(p, q) return p.x < q.x end)
    for k, b in ipairs(bars) do
      local gap = math.huge
      if bars[k - 1] then gap = b.x - bars[k - 1].x end
      if bars[k + 1] and bars[k + 1].x - b.x < gap then gap = bars[k + 1].x - b.x end
      if gap * 0.8 < bw then b.w = math.max(1, gap * 0.8) end
    end
    VolumeBars(canvas, bars, bottom, ph, bw, qmax)
  else
    local bw = capped and 18 or math.max(1.5, math.min(10, dayW))
    for i = 1, n do
      bars[i] = { x = dayX[i], q = dayQ[i], w = arr[i].w and math.max(bw, arr[i].w * dayW * 0.9) or nil }
    end
    VolumeBars(canvas, bars, bottom, ph, bw, qmax)
  end

  -- on the Charts tab the button row (ALERT / offer book /
  -- timeframe, UI.lua) lies over the plot's upper edge: text at the top of
  -- the plot stays under it (ceilY)
  local ceilY = bottom + ph
  if canvas == M.canvas and not canvas._compact then
    local bar = M.alertUI and M.alertUI.bar
    local cb, rb = canvas:GetBottom(), bar and bar:GetBottom()
    ceilY = math.min(ceilY, (cb and rb) and (rb - cb - 3) or (H - 28))
  end
  local rowCut = ceilY < bottom + ph

  -- the bars of the "Spread" toggle, each at its day's point; close days
  -- (long timeframes, two late scans on 1W) make them narrower
  if spread then
    local function Yc(c) return math.min(clampY(c / 10000), ceilY) end
    local cut = math.min(vmax * 10000, (vmin + (ceilY - bottom) / ph * (vmax - vmin)) * 10000)
    for i = 1, n do
      local q = spread[i]
      if q then
        local gap = math.min(i > 1 and dayX[i] - dayX[i - 1] or math.huge, i < n and dayX[i + 1] - dayX[i] or math.huge)
        local w = math.max(1, math.floor(math.min(12, gap * 0.56) + 0.5))
        SpreadBar(canvas, q, dayX[i], w, arr[i].px, fairByDay[arr[i].day], Yc, cut)
      end
    end
  end

  -- hover points = the real scan days, each carrying price + fair + qty read-outs
  local pts = {}
  for i = 1, n do
    local d = arr[i].day
    local lp = lastOf and lastOf[d]
    local price = lp and lp.low or arr[i].px
    local priceY = Y(price / 10000)
    local when = lp and intraWhen(lp) or ""
    local reads = { { kind = "price", y = priceY,
      l1 = spanLabel(arr[i], M.DayLabelW) .. when .. "  \194\183  " .. M.MoneyPlain(price),
      l2 = arr[i].w and (arr[i].w == 7 and "the week's middle price" or "middle price of four weeks") or lp and lp.srv and SRV_NOTE or nil } }
    local q = spread and spread[i]
    if q then
      -- plain: a price that is not the foot of the bar (a dip left out, a newer one)
      reads[1].head, reads[1].val, reads[1].plain = spanLabel(arr[i], M.DayLabelW) .. when, M.MoneyPlain(price), arr[i].dip and true or price > q[1]
    end
    -- a short dip the line leaves out keeps its number in the read-out
    if arr[i].dip and i < n and not reads[1].l2 then
      reads[1].l2 = "short dip to " .. M.MoneyPlain(arr[i].dip) .. "  \194\183  not drawn"
    end
    local fv = fairByDay[d]
    if fv then
      local fGold = fv / 10000
      reads[#reads + 1] = { kind = "fair", y = clampY(fGold),
        l1 = "Fair  " .. M.MoneyPlain(fv) .. (inScale(fGold) and "" or "  \194\183  off scale") }
    end
    local cv = (craftByDay and craftByDay[d]) or (craftAt and lp and craftAt[lp])
      or (craftEnd and i == n and craftEnd)
    if cv then
      local cGold = cv / 10000
      reads[#reads + 1] = { kind = "craft", y = clampY(cGold),
        l1 = "Crafted  " .. M.MoneyPlain(cv) .. (inScale(cGold) and "" or "  \194\183  off scale") }
    end
    if q then
      local r = spreadRead(q, clampY(q[2] / 10000))
      r.top = vmax * 10000
      reads[#reads + 1] = r
    end
    reads[#reads + 1] = { kind = "qty", y = qtyY(dayQ[i]), l1 = "Qty  " .. math.floor(dayQ[i] + 0.5) }
    pts[i] = { x = dayX[i], y = priceY, reads = reads }
  end

  -- One smooth line through all points; segments that bridge missing days are
  -- dashed ALONG the same curve, so solid<->dashed transitions stay seamless.
  local lr, lg, lb = TC("teal")
  for i = 1, n do pts[i].dash = (i > 1) and dayGap(arr[i - 1], arr[i]) or false end
  local trace = GlowWanted() and NewTrace() or nil   -- the drawn price curve, for the glow under it
  -- lineX0: where the price line starts - the Fair and Floor MA lines enter
  -- there (maEdgeY): on day ranges and 1W the plot's left edge, on 1D the
  -- first scan inside the 24 h window
  local lineX0 = pts[1].x
  if ipts then
    -- line through the day points (already at each covered day's last scan)
    -- plus every earlier scan of each day
    local linePts = {}
    for i = 1, n do linePts[#linePts + 1] = { x = pts[i].x, y = pts[i].y, day = arr[i].day } end
    for _, e in ipairs(ipts) do
      if lastOf[e.day] ~= e then
        linePts[#linePts + 1] = { x = X(e.t), y = Y(e.low / 10000), day = e.day }
      end
    end
    table.sort(linePts, function(a, b) return a.x < b.x end)
    for i = 1, #linePts do
      linePts[i].dash = (i > 1) and ((linePts[i].day - linePts[i - 1].day) > 1) or false
    end
    lineX0 = linePts[1].x
    SmoothLine(canvas, linePts, 1.6, lr, lg, lb, 1, bottom, bottom + ph, 0.5, trace)
  else
    SmoothLine(canvas, pts, 1.6, lr, lg, lb, 1, bottom, bottom + ph, 0.5, trace)
  end
  PriceGlow(canvas, trace, bottom, ph)

  -- fair-price line: the trailing recency-weighted value, so it moves over
  -- time. Off-scale days break the line instead of pinning it to an edge,
  -- where it would read as a price it never had. On 1W / 1D the first day's
  -- vertex sits at that day's last scan, right of where the price line
  -- starts: the line enters there like the Floor MA (maEdgeY with the day
  -- before the window, cut at lineX0)
  do
    local fr, fg, fb = TC("purple")
    local run = {}
    local function flush()
      if #run >= 2 then SmoothLine(canvas, run, 1.3, fr, fg, fb, lineAlpha(0.6), bottom, bottom + ph, 0.6) end
      run = {}
    end
    for i = 1, n do
      local fv = fairByDay[arr[i].day]
      if fv then
        if inScale(fv / 10000) then
          local fy = Y(fv / 10000)
          if i == 1 then
            local ey = maEdgeY(fairByDay, fairDays, arr[1].day, pts[1].x, fy, lineX0, X, Y)
            if ey and ey >= bottom and ey <= bottom + ph then run[1] = { x = lineX0, y = ey } end
          end
          run[#run + 1] = { x = pts[i].x, y = fy }
        else
          flush()
        end
      end
    end
    flush()
  end

  -- YOUR trades as dots ("My trades" toggle): each buy (GREEN, your entry) and
  -- sale (RED, your exit; a rose ring = at a neutral AH) at its day and realized UNIT price -- see at a glance
  -- where in the price range you actually traded. Hovering a day adds one
  -- aggregated read-out per side (total qty + volume-weighted avg unit price; a
  -- Chronoboon session can be 19 single buys -- one line, not 19 boxes). A small
  -- legend appears while dots are shown. Big chart only; previews stay clean.
  -- The Y scale is stretched above to include trade prices; clampY stays as a
  -- safety net only.
  local legend = false
  -- the spread adds a read-out: the taller stack stays under the button row
  canvas._readTop = spread and rowCut and ceilY or nil
  local legendY
  if M.chartTrades ~= false and not canvas._compact and M.db and M.db.trade then
    local id = (M.BaseID and M.BaseID(key)) or tonumber(key)
    if id then
      local realm = M.RealmKey()
      local agg = {}          -- day -> { b|s|bn|sn = { qty, cost } }
      local marks = {}        -- individual events, drawn after max qty is known
      local drew, maxCnt, neutral = false, 0, false
      for _, e in ipairs(M.db.trade.log or {}) do
        if e.id == id and e.realm == realm and (e.kind == "sold" or e.kind == "bought")
           and (e.gross or 0) > 0 and e.day and e.day >= dMin and e.day <= dMax and inWin(e) then
          local cnt = (e.count and e.count > 0) and e.count or 1
          -- with intraday points active, place the dot at the trade's actual time
          local tx = e.day
          if ipts and e.ts then
            tx = (e.ts - M.C.SCAN_DAY_0) / 86400
            if tx < tMin then tx = tMin elseif tx > tMax then tx = tMax end
          end
          -- a trade the scale block left out (too far off) draws no dot: pinned
          -- to the plot edge it would read as a price it never had -- the day's
          -- hover read-out below still carries the numbers
          local g = (e.gross / cnt) / 10000
          local k = tradeSide(e)
          if inScale(g) then
            local atNeutral = #k == 2
            marks[#marks + 1] = { x = X(tx), y = clampY(g),
                                  cnt = cnt, buy = (e.kind == "bought"), neutral = atNeutral }
            neutral = neutral or atNeutral
            if cnt > maxCnt then maxCnt = cnt end
          elseif #k == 2 then
            -- neutral prices are often far off this market's scale: a plain rose
            -- dot at the edge says "one was here", its hover tells the price
            marks[#marks + 1] = { x = X(tx), y = math.min(clampY(g), ceilY - 14), off = true }
            neutral = true
          end
          drew = true
          local a = agg[e.day]; if not a then a = {}; agg[e.day] = a end
          local t = a[k]; if not t then t = { qty = 0, cost = 0 }; a[k] = t end
          t.qty = t.qty + cnt
          t.cost = t.cost + e.gross
        end
      end
      -- dot size scales with the traded amount (6..11 px), so big lots stand out
      for _, mk in ipairs(marks) do
        local sz = (maxCnt > 0 and mk.cnt) and (6 + 5 * math.sqrt(mk.cnt / maxCnt)) or 8
        if mk.off then
          local nr, ng, nb = TC("neutral")
          RoundDot(canvas, mk.x, mk.y, 7, nr, ng, nb)
        else
          TradeDot(canvas, mk.x, mk.y, sz, mk.buy and "green" or "red", mk.neutral, TRADE_ALPHA)
        end
      end
      if drew then
        -- hover read-outs at the aggregated avg-price height of each traded day
        local ptsByDay = {}
        for i = 1, n do ptsByDay[arr[i].day] = pts[i] end
        for day, a in pairs(agg) do
          local p = ptsByDay[day]
          if not p then
            -- traded on a day with NO scan: give the dot its own hover point,
            -- otherwise the crosshair skips straight over it
            p = { x = X(day), y = bottom, day = day, reads = {} }
            pts[#pts + 1] = p
          end
          if p.reads then
            addTradeReads(p.reads, a, clampY)
            if p.y == bottom and p.reads[1] then p.y = p.reads[1].y end
          end
        end
        -- compact legend along the top edge of the plot (only while dots show)
        if marks[1] then
          local ly = rowCut and (ceilY - 7) or (bottom + ph + 2)
          legendY = rowCut and ly or nil
          local lx0 = left + 6
          TradeDot(canvas, lx0, ly, 8, "green")
          local f1 = Label(canvas, lx0 + 6, ly, "Buys", "LEFT", TC("sub"))
          local lx2 = lx0 + 6 + textWidth(f1, "Buys") + 14
          TradeDot(canvas, lx2, ly, 8, "red")
          local f2 = Label(canvas, lx2 + 6, ly, "Sells", "LEFT", TC("sub"))
          if neutral then
            local lx3 = lx2 + 6 + textWidth(f2, "Sells") + 14
            local nr, ng, nb = TC("neutral")
            RoundDot(canvas, lx3, ly, 9, nr, ng, nb)
            Label(canvas, lx3 + 7, ly, "at a neutral AH", "LEFT", TC("sub"))
          end
          legend = true
        end
      end
    end
  end

  -- optional moving-average overlay (broker style), drawn with the same
  -- monotone curve as the price line (no x-overshoot); its values come from
  -- the whole history (FloorMA, maBy above), the line enters where the price
  -- line starts (maEdgeY at lineX0). Off-scale days break the line like Fair's and say so in their
  -- read-out; maOff: the newest day's value when it lies off the scale.
  local maLabelY, maOff
  if maBy then
    local ar, ag, ab = TC("blue")   -- cool blue: gold is reserved for the price line
    local run = {}
    local function flush()
      if #run >= 2 then
        SmoothLine(canvas, run, 1.4, ar, ag, ab, lineAlpha(0.5), bottom, bottom + ph, 0.5)
        if run[#run].i == n then maLabelY = run[#run].y end
      end
      run = {}
    end
    for i = 1, n do
      local v = maBy[arr[i].day]
      if v then
        local g = v / 10000
        local inS = inScale(g)
        pts[i].reads[#pts[i].reads + 1] = { kind = "ma", y = clampY(g),
          l1 = "Floor MA  " .. M.MoneyPlain(v) .. (inS and "" or "  \194\183  off scale") }
        if inS then
          local maY = Y(g)
          if i == 1 then
            local ey = maEdgeY(maBy, maDays, arr[1].day, pts[1].x, maY, lineX0, X, Y)
            if ey and ey >= bottom and ey <= bottom + ph then run[1] = { x = lineX0, y = ey } end
          end
          run[#run + 1] = { x = pts[i].x, y = maY, i = i }
        else
          flush()
          if i == n then maOff = v end
        end
      end
    end
    flush()
  end

  -- remaining intraday scans as extra hover points, appended AFTER the MA and
  -- trade blocks so pts[i] stays index-parallel to arr for those
  if ipts then
    for _, e in ipairs(ipts) do
      if lastOf[e.day] ~= e then
        local py = Y(e.low / 10000)
        local reads = { { kind = "price", y = py,
          l1 = M.DayLabelW(e.day) .. intraWhen(e) .. "  \194\183  " .. M.MoneyPlain(e.low),
          l2 = e.srv and SRV_NOTE or nil } }
        local cv = craftAt and craftAt[e]
        if cv then
          local cGold = cv / 10000
          reads[#reads + 1] = { kind = "craft", y = clampY(cGold),
            l1 = "Crafted  " .. M.MoneyPlain(cv) .. (inScale(cGold) and "" or "  \194\183  off scale") }
        end
        reads[#reads + 1] = { kind = "qty", y = qtyY(e.qty or 0), l1 = "Qty  " .. math.floor((e.qty or 0) + 0.5) }
        pts[#pts + 1] = { x = X(e.t), y = py, day = e.day, reads = reads }
      end
    end
  end

  -- neutral AH read-outs: on a day range at the day's own point (x = dayX,
  -- also on 1W, where a covered day sits at its last scan); a neutral day
  -- without a row of yours, and every 1D point (at its scan time), names its
  -- day (and time) and joins a hover point already appended at that x (a
  -- trade on a day without a scan) or gets one of its own - appended, so
  -- pts[i] stays index-parallel to arr
  if neuPts then
    local idx = {}
    if not win0 then for i = 1, n do idx[arr[i].day] = i end end
    for _, p in ipairs(neuPts) do
      local g = p.low / 10000
      p.g, p.inS = g, inScale(g)
      local rd = { kind = "neutral", y = clampY(g),
        l1 = "Neutral AH  " .. M.MoneyPlain(p.low) .. (p.inS and "" or "  \194\183  off scale") }
      local i = idx[p.day]
      if i then
        p.x = dayX[i]
        pts[i].reads[#pts[i].reads + 1] = rd
      else
        p.x = X(p.t)
        rd.l2 = M.DayLabelW(p.day) .. ((win0 and p.ts) and ("  " .. M.Clock(p.ts)) or "")
        local host
        for j = n + 1, #pts do
          if pts[j].reads and math.abs(pts[j].x - p.x) < 0.5 then host = pts[j]; break end
        end
        if host then host.reads[#host.reads + 1] = rd
        else pts[#pts + 1] = { x = p.x, y = rd.y, day = p.day, reads = { rd } } end
      end
    end
  end

  canvas._pts, canvas._plotBot, canvas._plotTop, canvas._plotRight = pts, bottom, bottom + ph, left + pw
  M.SetupHover(canvas)

  -- right edge: current value at the line end (Midas gold), the scale bounds
  -- and the Fair / Floor MA line labels, each at least 11px from the others; a
  -- line label may shift a few px off its line end to find room
  local yCur = pts[n].y
  local mr, mg, mb = TC("muted")
  Dot(canvas, pts[n].x, yCur, 4, lr, lg, lb)
  local curPx = (lastOf and lastOf[arr[n].day]) and lastOf[arr[n].day].low or arr[n].px
  Label(canvas, left + pw + 8, yCur, M.MoneyPlain(curPx), "LEFT", lr, lg, lb)
  local taken = { yCur }
  local function sideLabel(y, txt, r, g, b, shifts)
    for _, dy in ipairs(shifts or { 0 }) do
      local yy = y + dy
      local free = yy >= bottom - 2 and yy <= bottom + ph + 2
      for _, t in ipairs(taken) do if math.abs(t - yy) < 11 then free = false; break end end
      if free then
        taken[#taken + 1] = yy
        Label(canvas, left + pw + 8, yy, txt, "LEFT", r, g, b)
        return
      end
    end
  end
  local NUDGE = { 0, 6, -6, 11, -11, 16, -16 }
  -- (a young chart ends right under the "Spread" toggle: the bound goes under it)
  local yMax = bottom + ph
  if rowCut and spreadToggle and left + pw + 8 < 10 + (spreadToggle:GetWidth() or 0) + 6 then yMax = ceilY - 7 end
  sideLabel(yMax, M.MoneyPlain(vmax * 10000), mr, mg, mb)
  sideLabel(bottom, M.MoneyPlain(vmin * 10000), mr, mg, mb)
  local fLast = fairByDay[arr[n].day]
  local fOff = fLast and not inScale(fLast / 10000)
  if fLast and not fOff then
    local fr, fg, fb = TC("purple")
    sideLabel(Y(fLast / 10000), "Fair", fr, fg, fb, NUDGE)
  end
  if maLabelY then
    local ar, ag, ab = TC("blue")
    sideLabel(maLabelY, "Floor MA", ar, ag, ab, NUDGE)
  end

  -- the round price values in the left gutter (their own column: they never
  -- push the line labels on the right); none under the button row where it
  -- reaches over the gutter
  if ticks then
    local yTop = bottom + ph + 6
    if rowCut then
      local bar = M.alertUI and M.alertUI.bar
      local bl, cl = bar and bar:IsShown() and bar:GetLeft(), canvas:GetLeft()
      if not (bl and cl) or bl - cl < left + 4 or spreadToggle then yTop = ceilY - 6 end
    end
    for _, copper in ipairs(ticks) do
      local y = Y(copper / 10000)
      if y <= yTop then Label(canvas, left - 6, y, tickMoney(copper), "RIGHT", mr, mg, mb) end
    end
  end

  -- text at the top of the plot starts here on the Charts tab: under the
  -- button row (ceilY) and the legend under it
  local topTextY = rowCut and ((legendY and legendY - 11) or (ceilY - 7)) or nil
  -- off-scale notes stack inward from the plot edges (the top stack starts
  -- under the Buys/Sells legend and the button row)
  local noteTop, noteBot = bottom + ph - (legend and 10 or 6), bottom + 7
  if topTextY and topTextY < noteTop then noteTop = topTextY end
  local function edgeNote(txt, above, r, g, b)
    local y
    if above then y = noteTop; noteTop = noteTop - 11 else y = noteBot; noteBot = noteBot + 11 end
    Label(canvas, left + 4, y, txt, "LEFT", r, g, b)
  end
  -- the toggle is on, but no day in view has been recorded yet
  if spreadN == 0 and tonumber(key) then
    edgeNote("Spread  \194\183  recorded with each full scan, none in this timeframe yet", false, TC("muted"))
  end
  if fOff and not canvas._compact then
    local fr, fg, fb = TC("purple")
    edgeNote("Fair  " .. M.MoneyPlain(fLast) .. "  \194\183  off scale", fLast / 10000 > vmax, fr, fg, fb)
  end
  if maOff and not canvas._compact then
    local ar, ag, ab = TC("blue")
    edgeNote("Floor MA  " .. M.MoneyPlain(maOff) .. "  \194\183  off scale", maOff / 10000 > vmax, ar, ag, ab)
  end

  -- price-alert limit lines: dashed horizontals at the below (green, the buy
  -- side) and above (gold, the sell side) limits, labelled at the left end.
  if alertRec then
    local function alertLine(v, word, cr, cg, cb)
      local g = v / 10000
      if not inScale(g) then
        -- limit outside the scale (the widen rule above left it out): say so
        -- at the edge instead of silently drawing nothing - a mistyped 7g50
        -- limit on a 7s item looks exactly like a missing line otherwise
        edgeNote("ALERT " .. word .. "  " .. M.MoneyPlain(v) .. "  \194\183  off scale", g > vmax, cr, cg, cb)
        return
      end
      local ay = Y(g)
      DashSeg(canvas, left, ay, left + pw, ay, 1.2, cr, cg, cb, 0.55)
      -- the text sits above its line, below it right under the plot ceiling
      -- (on the Charts tab under the button row)
      local lim = topTextY and (topTextY + 7) or (bottom + ph)
      local ty = (ay + 14 > lim) and math.min(ay - 7, lim - 7) or (ay + 7)
      Label(canvas, left + 4, ty, "ALERT " .. word .. "  " .. M.MoneyPlain(v), "LEFT", cr, cg, cb)
    end
    if alertRec.below then local r2, g2, b2 = TC("green"); alertLine(alertRec.below, "below", r2, g2, b2) end
    if alertRec.above then local r2, g2, b2 = TC("accent"); alertLine(alertRec.above, "above", r2, g2, b2) end
  end

  -- crafting cost (see the scale block): labelled "Crafted" at the right. Over
  -- time it runs like the Fair line: an off-scale point breaks it, a segment
  -- that skips a point without a complete cost (or a day without a scan) is
  -- dashed. 1D runs through the scans of the window, other ranges by day.
  if craftNow then
    local cr, cg, cb = TC("mint")
    local g = craftNow / 10000
    local drew = false
    if craftByDay or craftAt then
      local run, prev = {}, nil
      local function flush()
        if #run >= 2 then
          SmoothLine(canvas, run, 1.3, cr, cg, cb, 0.6, bottom, bottom + ph, 0.4)
          drew = true
        end
        run = {}
      end
      local function add(i, x, c, gap)
        if c then
          if inScale(c / 10000) then
            run[#run + 1] = { x = x, y = Y(c / 10000), dash = prev ~= nil and (prev ~= i - 1 or gap) }
          else
            flush()
          end
          prev = i
        end
      end
      if craftAt then
        for j, e in ipairs(ipts) do add(j, X(e.t), craftAt[e], false) end
        if craftEnd then add(#ipts + 1, dayX[n], craftEnd, false) end
      else
        for i = 1, n do
          add(i, dayX[i], craftByDay[arr[i].day], prev ~= nil and arr[i].day - arr[prev].day > 1)
        end
      end
      flush()
    end
    if inScale(g) then
      local cy = Y(g)
      if not drew then DashSeg(canvas, left, cy, left + pw, cy, 1.2, cr, cg, cb, 0.6) end
      sideLabel(cy, "Crafted", cr, cg, cb, NUDGE)
    else
      -- (the Watchlist card too: a big margin often puts the cost far below
      -- the price, and the card would show no trace of it otherwise)
      edgeNote("Crafted  " .. M.MoneyPlain(craftNow) .. "  \194\183  off scale", g > vmax, cr, cg, cb)
    end
  end

  -- neutral AH line (see the scale block): runs of in-scale points as a thin
  -- rose line, dashed across days without a neutral scan (1D: one run); a
  -- point alone in its run gets a dot. Labelled "Neutral AH" at the right
  -- like Fair and Floor MA only when the line reaches your newest day; the
  -- newest point off the scale -> an edge note, naming its day when older.
  if neuPts then
    local nr, ng, nb = TC("neutral")
    local run = {}
    local function flush()
      if #run >= 2 then
        SmoothLine(canvas, run, 1.3, nr, ng, nb, 0.75, bottom, bottom + ph, 0.45)
      elseif run[1] then
        RoundDot(canvas, run[1].x, run[1].y, 5, nr, ng, nb, 0.9)
      end
      run = {}
    end
    local prevDay
    for _, p in ipairs(neuPts) do
      if p.inS then
        run[#run + 1] = { x = p.x, y = Y(p.g),
          dash = run[1] ~= nil and not win0 and prevDay ~= nil and p.day - prevDay > 1 }
        prevDay = p.day
      else
        flush()
        prevDay = nil
      end
    end
    flush()
    local last = neuPts[#neuPts]
    local atEnd = last.day >= arr[n].day
    if last.inS then
      if atEnd then sideLabel(Y(last.g), "Neutral AH", nr, ng, nb, NUDGE) end
    else
      edgeNote("Neutral AH  " .. M.MoneyPlain(last.low)
        .. (atEnd and "" or ("  \194\183  " .. M.DayLabelW(last.day))) .. "  \194\183  off scale",
        last.g > vmax, nr, ng, nb)
    end
  end

  -- spike repair preview (Settings > Advanced > Repair a price spike,
  -- canvas._cutAbove = the limit in copper): the band above the limit tinted
  -- red, the limit as a dashed red line, a red dot on every point of the line
  -- the repair takes out (own scans, server points, day points)
  local cutAbove = canvas._cutAbove
  if cutAbove and ph > 0 then
    local rr, rg, rb = TC("red")
    local cy = Y(cutAbove / 10000)
    if cy < bottom + ph then
      local y0 = math.max(cy, bottom)
      local band = GetTex(canvas, "BORDER")
      band:SetTexture(WHITE); band:SetVertexColor(rr, rg, rb, 0.06)
      band:SetSize(math.max(1, pw), math.max(1, bottom + ph - y0)); band:ClearAllPoints()
      band:SetPoint("BOTTOMLEFT", canvas, "BOTTOMLEFT", left, y0)
      if cy >= bottom then
        DashSeg(canvas, left, cy, left + pw, cy, 1.2, rr, rg, rb, 0.85)
        Label(canvas, left + 4, (cy + 14 > bottom + ph) and (cy - 7) or (cy + 7),
          "cut above  " .. M.MoneyPlain(cutAbove), "LEFT", rr, rg, rb)
      end
    end
    if ipts then
      for _, e in ipairs(ipts) do
        if e.low > cutAbove then RoundDot(canvas, X(e.t), Y(e.low / 10000), 7, rr, rg, rb, 0.95) end
      end
    end
    for i = 1, n do
      if not (lastOf and lastOf[arr[i].day]) and arr[i].px > cutAbove then
        RoundDot(canvas, dayX[i], pts[i].y, 7, rr, rg, rb, 0.95)
      end
    end
  end

  -- date labels (bottom), evenly spaced by TIME; on a capped (left-hugging)
  -- chart only first + last, both LEFT-anchored so they cannot collide.
  -- Placement runs on the INT day span (labels name whole days even when the
  -- intraday tail stretches the plot span to a float). 1D names clock times.
  -- (a later neutral AH scan that stretched the axis takes the last label)
  -- Labels name the weekday ("Wed Dec 02") while every label fits with a
  -- small gap; else all of them fall back to "Dec 02" (preview cards, a short
  -- capped span, a large text size), so one axis never mixes both forms.
  if win0 then hourLabels(canvas, X, bottom, win0, tMax - tMin); return end
  local lMax = neuEnd and math.max(dMax, math.floor(neuEnd)) or dMax
  local ldSpan = lMax - dMin
  local labelN = (lMax == dMin) and 1 or (capped and 2 or math.max(2, math.min(4, ldSpan + 1)))
  local placed = {}
  for k = 0, labelN - 1 do
    local day = (labelN <= 1) and dMin or (dMin + math.floor(ldSpan * k / (labelN - 1) + 0.5))
    local anchor = (k == 0) and "LEFT" or ((k == labelN - 1) and (capped and "LEFT" or "RIGHT") or "CENTER")
    local lx = X(day)
    if lx < left then lx = left end
    local text = M.DayLabelW(day)
    placed[#placed + 1] = { s = Label(canvas, lx, bottom - 12, text, anchor, TC("muted")),
      text = text, day = day, x = lx, anchor = anchor }
  end
  local function measure()
    for _, p in ipairs(placed) do
      local w = textWidth(p.s, p.text)
      p.l = (p.anchor == "LEFT") and p.x or ((p.anchor == "RIGHT") and (p.x - w) or (p.x - w / 2))
      p.r = p.l + w
    end
  end
  measure()
  for i = 2, #placed do
    if placed[i].l < placed[i - 1].r + 6 then
      for _, p in ipairs(placed) do p.text = M.DayLabel(p.day); p.s:SetText(p.text) end
      measure()
      break
    end
  end
  -- a narrow chart at a large text size: keep both ends, drop the middle
  -- labels that would run into a neighbour
  if #placed > 2 and not capped then
    local prev, last = placed[1], placed[#placed]
    for i = 2, #placed - 1 do
      local p = placed[i]
      if p.l < prev.r or p.r > last.l then p.s:Hide() else prev = p end
    end
  end
end

-- Every item chart (big + mini detail) goes through this. The former Weekday
-- overlay mode was removed in 1.0.10 -- it never earned its place next to the
-- full time axis, so this is a plain alias now.
function M.RenderItemChart(canvas, key)
  M.RenderAllTime(canvas, key)
end

-- ===== Net worth history (Scalable-style total line) ========================
-- Asset class -> theme color token. Single source of truth (UI reuses it for the
-- BY ASSET CLASS bars, so list and chart always match).
M.CLASS_COLOR = {
  Money = "accent", Crafting = "mint", Consumables = "green",
  Gear = "blue", Recipes = "red", Auctions = "purple", Other = "muted",
}

-- Net-worth history on a TIME axis (missing snapshot days become dashed gaps,
-- exactly like the market chart). ck = nil -> the account (total line + class
-- split); ck = a character key -> that character's line (+ its class split,
-- recorded from 1.0.8 on); clsName set -> the history of ONE asset class
-- (single line in the class color, no stack). The class split is drawn as
-- CUMULATIVE stacked per-day bars under the line.
function M.RenderNetWorthChart(canvas, ck, clsName)
  ResetPools(canvas)
  local hist = M.NWHist()
  local arr = {}
  if hist then
    for day, snap in pairs(hist) do
      local v, cls
      if clsName then
        v = (type(snap.c) == "table") and snap.c[clsName] or nil
      elseif ck then
        v = snap.chars and snap.chars[ck]
        cls = snap.cc and snap.cc[ck]
      else
        v = snap.t or 0
        cls = (type(snap.c) == "table") and snap.c or nil
      end
      if v then arr[#arr + 1] = { day = day, v = v, cls = cls } end
    end
  end
  table.sort(arr, function(x, y) return x.day < y.day end)
  -- 1D keeps the last two days: the 24 h window reaches back into yesterday,
  -- and a line without intraday points (a character, a class) shows them daily
  local rd = M.ChartRangeDays()
  arr = applyRange(arr, (rd == 1) and 2 or rd)
  local n = #arr
  -- 1W / 1D intraday: splice the intraday tail (several points per day) into
  -- the account-wide total line. Days covered by intraday points drop their
  -- daily LINE point (it would sit at midnight with the end-of-day value); the
  -- class stack bars below stay daily. Intraday points carry t (float day) for
  -- the X axis and keep day (int) so hover drill-downs stay day-based.
  -- win0 (1D only) is the window start as a float day.
  local ipts, win0
  if not ck and not clsName and (rd == 7 or rd == 1) and M.NWIntra then
    local ni = M.NWIntra()
    if ni[1] then
      local newest = (n > 0) and arr[n].day
        or math.floor((ni[#ni].ts - M.C.SCAN_DAY_0) / 86400)
      local cutoff = newest - 6
      if rd == 1 then win0 = M.NWWindow1D(newest) end
      if rd ~= 1 or win0 then
        for i = 1, #ni do
          local t = (ni[i].ts - M.C.SCAN_DAY_0) / 86400
          local d = math.floor(t)
          if (win0 and t >= win0) or (not win0 and d >= cutoff) then
            ipts = ipts or {}
            ipts[#ipts + 1] = { day = d, t = t, ts = ni[i].ts, v = ni[i].t, cls = ni[i].c }
          end
        end
      end
      if ipts and #ipts < 2 then ipts = nil end
      if not ipts then win0 = nil end
    end
  end
  local plotArr = arr
  local iByDay
  if ipts then
    local covered = {}
    iByDay = {}
    for _, e in ipairs(ipts) do
      covered[e.day] = true
      local l = iByDay[e.day]
      if not l then l = {}; iByDay[e.day] = l end
      l[#l + 1] = e
    end
    -- 1D: only the days the window shows keep their stacks
    if win0 then
      local keep = {}
      for _, e in ipairs(arr) do if covered[e.day] or e.day >= win0 then keep[#keep + 1] = e end end
      arr, n = keep, #keep
    end
    plotArr = {}
    for _, e in ipairs(arr) do if not covered[e.day] then plotArr[#plotArr + 1] = e end end
    for _, e in ipairs(ipts) do plotArr[#plotArr + 1] = e end
    table.sort(plotArr, function(x, y) return (x.t or x.day) < (y.t or y.day) end)
  end
  local pn = #plotArr
  if pn == 0 then
    Label(canvas, canvas:GetWidth() / 2, canvas:GetHeight() / 2,
      (ck and "no history for this character yet") or "No history yet \226\128\147 a snapshot is saved each day",
      "CENTER", TC("muted"))
    return
  end
  if pn == 1 then
    Label(canvas, canvas:GetWidth() / 2, canvas:GetHeight() / 2 + 4, M.MoneyPlain(plotArr[1].v), "CENTER", TC("teal"))
    Label(canvas, canvas:GetWidth() / 2, canvas:GetHeight() / 2 - 14, "history builds up from here", "CENTER", TC("muted"))
    return
  end
  local vmin, vmax = math.huge, -math.huge
  for _, p2 in ipairs(plotArr) do
    local g = p2.v / 10000
    if g < vmin then vmin = g end
    if g > vmax then vmax = g end
  end
  if ipts then
    -- covered days lost their LINE point but still draw their class stack up
    -- to the daily snapshot value - keep that value inside the scale, or the
    -- whole stack of such a day gets clamped away below vmin
    for _, p2 in ipairs(arr) do
      local g = p2.v / 10000
      if g < vmin then vmin = g end
      if g > vmax then vmax = g end
    end
  end
  vmin, vmax = minSpan(vmin, vmax, 0.0001)
  local pad = (vmax - vmin) * 0.12
  vmin, vmax = math.max(0, vmin - pad), vmax + pad
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  -- top pad 18: the class legend sits ABOVE the plot ceiling (it used to poke
  -- 4px into the plot, so the total line ran through the legend text)
  local left, right, top, bottom = 10, gut(70), gut(18), gut(20)
  local pw, ph = W - left - right, H - top - bottom
  -- float span: intraday points sit at their time of day between the day marks
  local tMin = plotArr[1].t or plotArr[1].day
  local tMax = plotArr[pn].t or plotArr[pn].day
  -- 1D: the axis is exactly the 24 h window, full width (no young-history cap)
  if win0 then tMin, tMax = win0, win0 + 1 end
  local dSpan = math.max(1, tMax - tMin)
  local dayW, capped
  if win0 then dayW, capped = pw / dSpan, false
  else dayW, pw, capped = dayStep(pw, dSpan) end
  local function X(day) return left + (day - tMin) * dayW end
  local function Y(g) return bottom + (g - vmin) / (vmax - vmin) * ph end
  -- cumulative class stack per day (bars under the line, clamped to the plot).
  -- Bars and legend use the SAME pre-blended shade (transparency would make them
  -- look like two different palettes).
  local order = M.ASSET_ORDER or { "Money" }
  local bw = math.max(2, math.min(16, dayW * 0.6))
  local BG = (M.Theme and M.Theme.C.bg0) or { 0.05, 0.06, 0.08 }
  local MIX = 0.45
  local function stackColor(name)
    local cr, cg, cb = TC(M.CLASS_COLOR[name] or "muted")
    return cr * MIX + BG[1] * (1 - MIX),
           cg * MIX + BG[2] * (1 - MIX),
           cb * MIX + BG[3] * (1 - MIX)
  end
  local hasCls = false
  local function stack(cx, bw3, cmap)
    if cx < left then cx = left end   -- a covered day can sit left of tMin
    local acc = 0
    for _, name in ipairs(order) do
      local v = cmap[name]
      if v and v > 0 then
        local y0 = Y(acc / 10000)
        local y1 = Y((acc + v) / 10000)
        if y0 < bottom then y0 = bottom end
        if y1 > bottom + ph then y1 = bottom + ph end
        if y1 > y0 + 0.5 then
          local tex = GetTex(canvas, "BACKGROUND")
          tex:SetTexture(WHITE)
          local cr, cg, cb = stackColor(name)
          tex:SetVertexColor(cr, cg, cb, 1)
          tex:ClearAllPoints()
          tex:SetSize(bw3, y1 - y0)
          tex:SetPoint("BOTTOMLEFT", canvas, "BOTTOMLEFT", cx - bw3 / 2, y0)
        end
        acc = acc + v
      end
    end
  end
  for _, p2 in ipairs(arr) do
    if p2.cls then
      hasCls = true
      local ip = iByDay and iByDay[p2.day]
      if ip then
        -- covered day: one slim stack per intraday point (its own class split
        -- where recorded); points from before the split was stored fall back
        -- to ONE daily stack at the day's last intraday position
        local n2 = 0
        for _, e in ipairs(ip) do if e.cls then n2 = n2 + 1 end end
        if n2 > 0 then
          local ibw = math.max(2, math.min(16, dayW / math.max(1, n2) - 1))
          for _, e in ipairs(ip) do if e.cls then stack(X(e.t), ibw, e.cls) end end
        else
          stack(X(ip[#ip].t), bw, p2.cls)
        end
      else
        stack(X(p2.day), bw, p2.cls)
      end
    end
  end
  if hasCls then
    local lx = left + 4
    local newest
    for i = n, 1, -1 do if arr[i].cls then newest = arr[i].cls; break end end
    for _, name in ipairs(order) do
      if newest and (newest[name] or 0) > 0 then
        local cr, cg, cb = stackColor(name)
        Dot(canvas, lx, bottom + ph + 8, 5, cr, cg, cb)
        local fs = Label(canvas, lx + 6, bottom + ph + 8, name, "LEFT", TC("sub"))
        lx = lx + 14 + (fs:GetStringWidth() or 40)
      end
    end
  end
  local pts = {}
  for i, p2 in ipairs(plotArr) do
    local lab = M.DayLabel(p2.day)
      .. (p2.ts and ("  " .. M.Clock(p2.ts)) or "")
      .. "  \194\183  " .. M.MoneyPlain(p2.v)
    pts[#pts + 1] = { x = X(p2.t or p2.day), y = Y(p2.v / 10000), day = p2.day, label = lab }
    pts[#pts].dash = (i > 1) and ((p2.day - plotArr[i - 1].day) > 1) or false
  end
  local lr, lg, lb = TC(clsName and (M.CLASS_COLOR[clsName] or "teal") or "teal")
  SmoothLine(canvas, pts, 1.8, lr, lg, lb, 1, bottom, bottom + ph, 0.5)
  canvas._pts, canvas._plotBot, canvas._plotTop, canvas._plotRight = pts, bottom, bottom + ph, left + pw
  M.SetupHover(canvas)
  local yCur = pts[pn].y
  local mr, mg, mb = TC("muted")
  if math.abs(yCur - (bottom + ph)) > 11 then Label(canvas, left + pw + 8, bottom + ph, M.MoneyPlain(vmax * 10000), "LEFT", mr, mg, mb) end
  if math.abs(yCur - bottom) > 11 then Label(canvas, left + pw + 8, bottom, M.MoneyPlain(vmin * 10000), "LEFT", mr, mg, mb) end
  Dot(canvas, pts[pn].x, yCur, 4, lr, lg, lb)
  Label(canvas, left + pw + 8, yCur, M.MoneyPlain(plotArr[pn].v), "LEFT", lr, lg, lb)
  -- date labels evenly spaced by TIME on whole days, like the market chart;
  -- 1D names clock times
  if win0 then hourLabels(canvas, X, bottom, win0); return end
  local dMin, dMax = plotArr[1].day, plotArr[pn].day
  local ldSpan = dMax - dMin
  local labelN = (dMax == dMin) and 1 or (capped and 2 or math.max(2, math.min(4, ldSpan + 1)))
  local placed = {}
  for k = 0, labelN - 1 do
    local day = (labelN <= 1) and dMin or (dMin + math.floor(ldSpan * k / (labelN - 1) + 0.5))
    local anchor = (k == 0) and "LEFT" or ((k == labelN - 1) and (capped and "LEFT" or "RIGHT") or "CENTER")
    local lx = X(day)
    if lx < left then lx = left end
    local s = Label(canvas, lx, bottom - 12, M.DayLabel(day), anchor, TC("muted"))
    local w = s:GetStringWidth() or 0
    local l = (anchor == "LEFT") and lx or ((anchor == "RIGHT") and (lx - w) or (lx - w / 2))
    placed[#placed + 1] = { s = s, l = l, r = l + w }
  end
  -- a narrow chart at a large text size: keep both ends, drop the middle
  -- labels that would run into a neighbour
  if #placed > 2 and not capped then
    local prev, last = placed[1], placed[#placed]
    for i = 2, #placed - 1 do
      local p = placed[i]
      if p.l < prev.r or p.r > last.l then p.s:Hide() else prev = p end
    end
  end
end

-- ===== Holding history (one item you own): dual-scale combined chart ========
-- ONE plot, two y scales: the item's market PRICE on the LEFT scale (gold line)
-- and the VALUE of your holding (that day's quantity x Fair) on the RIGHT
-- scale (teal line), overlaid. Your per-day quantity shows as faint bars along
-- the bottom and your buys/sells as green/red dots at their realized prices
-- (size scales with the traded amount).
--
-- Quantities are carried across ALL calendar days -- trades that happened on
-- days without a scan still move the quantity. Across scan gaps the VALUE line
-- stays solid when the quantity is unchanged (only the price is interpolated);
-- it is dashed when the quantity changed inside the gap. The price line is
-- dashed across every scan gap (no market data there).
function M.RenderHoldingChart(canvas, key, qty)
  ResetPools(canvas)
  local series = key and M.GetHistory(key)
  -- qty 0 is fine when snapshots know the item (a sold-out mover): the
  -- backwards reconstruction re-anchors on iq and shows the former holding
  local hasIq = false
  if qty == 0 then
    local id = (M.BaseID and M.BaseID(key)) or tonumber(key)
    for _, s in pairs(M.NWHist()) do
      if type(s) == "table" and s.iq and id and s.iq[id] then hasIq = true; break end
    end
  end
  if not series or not qty or (qty <= 0 and not hasIq) then
    Label(canvas, canvas:GetWidth() / 2, canvas:GetHeight() / 2, "No market data", "CENTER", TC("muted"))
    return
  end
  local arr = {}
  local lows, dipOf = M.ChartLows(series)   -- short dips left out, like the market chart
  for day, v in pairs(series) do
    if v.low then arr[#arr + 1] = { day = day, low = lows[day], dip = dipOf[day], w = v.w } end
  end
  table.sort(arr, function(x, y) return x.day < y.day end)
  -- daily chart: 1D shows yesterday -> today
  local hrd = M.ChartRangeDays()
  arr = applyRange(arr, (hrd == 1) and 2 or hrd)
  local n = #arr
  if n == 0 then
    Label(canvas, canvas:GetWidth() / 2, canvas:GetHeight() / 2, "No market data", "CENTER", TC("muted"))
    return
  end
  -- trades: per-day aggregates (dots + hover) and quantity deltas (reconstruction)
  local id = (M.BaseID and M.BaseID(key)) or tonumber(key)
  local hist = M.NWHist()
  local delta, tagg = {}, {}
  if id and M.db and M.db.trade and M.db.trade.log then
    local realm = M.RealmKey()
    for _, e in ipairs(M.db.trade.log) do
      if e.id == id and e.realm == realm and e.day and (e.count or 0) > 0 then
        if e.kind == "bought" or e.kind == "received" then delta[e.day] = (delta[e.day] or 0) + e.count
        elseif e.kind == "sold" or e.kind == "given" then delta[e.day] = (delta[e.day] or 0) - e.count end
        if (e.kind == "bought" or e.kind == "sold") and (e.gross or 0) > 0 then
          local a = tagg[e.day]; if not a then a = {}; tagg[e.day] = a end
          local k = tradeSide(e)
          local t = a[k]; if not t then t = { qty = 0, cost = 0 }; a[k] = t end
          t.qty = t.qty + e.count
          t.cost = t.cost + e.gross
        end
      end
    end
    -- units a vendor took: they move the quantity, but are no trade dot
    local vend = M.db.trade.vend and M.db.trade.vend[realm]
    for day, items in pairs(vend or {}) do
      if items[id] then delta[day] = (delta[day] or 0) - (items[id].q or 0) end
    end
  end
  -- unit value per day, the way net worth values the item today: that day's
  -- Fair (the trailing series ends exactly on today's Fair), or the flat
  -- vendor value net worth falls back to for untrusted vendor items
  local fairSeries = M.FairSeries and M.FairSeries(series, key) or {}
  local unitOf = {}
  do
    local unitNow = M.ItemValue and M.ItemValue(key)
    local mNow = M.Metrics(M.GetSeries(key) or series, key)
    if not unitNow or (mNow and mNow.fair and math.abs(unitNow - mNow.fair) < 0.5) then
      for _, e in ipairs(fairSeries) do unitOf[e.day] = e.fair end
    elseif unitNow > 0 then
      for i = 1, n do unitOf[arr[i].day] = unitNow end
    end
  end
  -- the recorded quantity at a point: of its day, or the one nearest to the middle of
  -- the days it stands for (Archive.lua)
  local function snapAt(p)
    if not (id and hist) then return nil end
    local from, to = daysOf(p)
    for off = 0, math.max(p.day - from, to - p.day) do
      for s = -1, 1, 2 do
        local d = p.day + off * s
        local q = d >= from and d <= to and hist[d] and hist[d].iq and hist[d].iq[id]
        if q then return q end
      end
    end
  end
  -- per-day quantity, carried backwards across EVERY calendar day: a recorded
  -- snapshot (iq) re-anchors, and trades inside scan gaps still count.
  do
    local q = qty
    for i = n, 1, -1 do
      local d = arr[i].day
      local snapQ = snapAt(arr[i])
      if snapQ ~= nil then q = snapQ end
      if q < 0 then q = 0 end
      arr[i].q = q
      arr[i].unit = unitOf[d] or arr[i].low
      arr[i].v = arr[i].unit * q
      -- step back to the previous SCAN day, undoing trades on every calendar
      -- day in between (d down to prevDay+1)
      local stopDay = (i > 1) and (arr[i - 1].day + 1) or d
      for dd = d, stopDay, -1 do
        q = q - (delta[dd] or 0)
      end
      -- did the quantity change inside the gap BEFORE this point? -> dash flag
      if i > 1 then
        local changed = false
        for dd = arr[i - 1].day + 1, d do
          if delta[dd] then changed = true; break end
        end
        arr[i].qChangedInGap = changed
      end
    end
  end
  -- grey consumption dots: units that left the holding WITHOUT a logged sale
  -- (enchants, crafting, gifts). Between two snapshot-anchored days the stock
  -- should be prev + buys - sells; whatever the next anchor is short of was
  -- used up, marked on that anchor day.
  local consAt = {}
  do
    local prevQ, prevDay
    for i = 1, n do
      local d = arr[i].day
      local snapQ = snapAt(arr[i])
      if snapQ ~= nil then
        if prevQ ~= nil then
          local expect = prevQ
          for dd = prevDay + 1, d do expect = expect + (delta[dd] or 0) end
          if snapQ < expect then consAt[d] = expect - snapQ end
        end
        prevQ, prevDay = snapQ, d
      end
    end
  end
  -- layout: one plot, price scale on the left, value scale on the right
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  local left, right, top, bottom = gut(64), gut(70), 16, gut(20)
  local pw, ph = W - left - right, H - top - bottom
  local dMin, dMax = arr[1].day, arr[n].day
  local dSpan = math.max(1, dMax - dMin)
  local dayW, capped
  dayW, pw, capped = dayStep(pw, dSpan)
  local function X(day) return left + (day - dMin) * dayW end
  local pMin, pMax = math.huge, -math.huge
  local vMin, vMax = math.huge, -math.huge
  local qMax = 0
  for _, p2 in ipairs(arr) do
    local pg = p2.low / 10000
    local vg = p2.v / 10000
    if pg < pMin then pMin = pg end
    if pg > pMax then pMax = pg end
    if vg < vMin then vMin = vg end
    if vg > vMax then vMax = vg end
    if (p2.q or 0) > qMax then qMax = p2.q end
  end
  local pLo, pHi = pMin, pMax      -- freeze the data range before widening
  -- same 30% rule as the market chart: a far-off trade or Fair must not squash the scale
  local function widen(ug)
    if ug >= pLo * 0.7 and ug <= pHi * 1.3 then
      if ug < pMin then pMin = ug end
      if ug > pMax then pMax = ug end
    end
  end
  for _, a in pairs(tagg) do     -- keep NEARBY trade prices inside the left scale
    for _, t in pairs(a) do
      if t.qty > 0 then widen((t.cost / t.qty) / 10000) end
    end
  end
  local showFair = M.chartFair ~= false
  if showFair then
    for _, e in ipairs(fairSeries) do
      if e.day >= dMin and e.day <= dMax then widen(e.fair / 10000) end
    end
  end
  -- Floor MA from the whole history (FloorMA): the shown days join the scale
  local maBy = M.chartMA and FloorMA(series) or nil
  if maBy then
    for i = 1, n do
      local v = maBy[arr[i].day]
      if v then widen(v / 10000) end
    end
  end
  pMin, pMax = minSpan(pMin, pMax, 0.0001)
  vMin, vMax = minSpan(vMin, vMax, 0.0001)
  local pPad = (pMax - pMin) * 0.12
  local vPad = (vMax - vMin) * 0.12
  pMin, pMax = math.max(0, pMin - pPad), pMax + pPad
  vMin, vMax = math.max(0, vMin - vPad), vMax + vPad
  -- the two scales live in SEPARATE height zones so the multiplication reads
  -- visually: the VALUE line (right scale) always runs clearly ABOVE the PRICE
  -- line (left scale) -- value = price x quantity, bigger thing on top. A small
  -- overlap keeps it one continuous plot instead of two boxed bands.
  local pZ0, pZ1 = bottom, bottom + ph * 0.56              -- price zone (lower)
  local vZ0, vZ1 = bottom + ph * 0.44, bottom + ph         -- value zone (upper)
  -- edge case: when the value scale starts at ZERO (the holding was empty or
  -- near-worthless for a stretch), pinning zero to the zone floor makes a flat
  -- line float mid-plot -- run the zone down to the plot floor instead, so low
  -- values sit at the bottom and the climb reads top-to-bottom honestly
  if vMin <= 0 then vZ0 = bottom end
  local function YP(g) return pZ0 + (g - pMin) / (pMax - pMin) * (pZ1 - pZ0) end
  local function YV(g) return vZ0 + (g - vMin) / (vMax - vMin) * (vZ1 - vZ0) end
  -- quantity bars along the bottom (faint, up to 30% of the plot height)
  if qMax > 0 then
    local bw = capped and 18 or math.max(1.5, math.min(10, dayW))
    local qh = ph * 0.25
    local br, bgc, bb = TC("sub")
    for _, p2 in ipairs(arr) do
      local hgt = qh * ((p2.q or 0) / qMax)
      if hgt > 0.5 then
        local tex = GetTex(canvas, "BACKGROUND")
        tex:SetTexture(WHITE); tex:SetVertexColor(br, bgc, bb, 0.20)
        local w = p2.w and math.max(bw, p2.w * dayW * 0.9) or bw
        tex:ClearAllPoints(); tex:SetSize(w, hgt)
        tex:SetPoint("BOTTOMLEFT", canvas, "BOTTOMLEFT", X(p2.day) - w / 2, bottom)
      end
    end
  end
  -- hover points + the two lines
  local pts, vpts, ppts = {}, {}, {}
  for i, p2 in ipairs(arr) do
    local xx = X(p2.day)
    local vy = YV(p2.v / 10000)
    local py = YP(p2.low / 10000)
    local gap = (i > 1) and dayGap(arr[i - 1], p2) or false
    ppts[#ppts + 1] = { x = xx, y = py, dash = gap }
    -- value line: solid across gaps when the quantity did not change there
    vpts[#vpts + 1] = { x = xx, y = vy, dash = gap and p2.qChangedInGap or false }
    local reads = {
      { kind = "price", y = vy, l1 = spanLabel(p2, M.DayLabel) .. "  \194\183  " .. M.MoneyPlain(p2.v),
        l2 = "x" .. (p2.q or 0) .. "  @  " .. M.MoneyPlain(p2.unit) },
      { kind = "hprice", y = py, l1 = "Price  " .. M.MoneyPlain(p2.low),
        l2 = p2.dip and ("short dip to " .. M.MoneyPlain(p2.dip) .. "  \194\183  not drawn") or nil },
      { kind = "qty", y = bottom + ph * 0.25 * ((p2.q or 0) / math.max(qMax, 1)), l1 = "Qty  x" .. (p2.q or 0) },
    }
    local a = tagg[p2.day]
    if a then
      addTradeReads(reads, a, YP)
    end
    local cq = consAt[p2.day]
    if cq and cq > 0 then
      reads[#reads + 1] = { kind = "tcons", y = vy,
        l1 = string.format("Consumed x%d  \194\183  no sale logged", cq) }
    end
    pts[#pts + 1] = { x = xx, y = vy, day = p2.day, reads = reads }
  end
  -- trades on days WITHOUT a scan draw a dot too -- give them a hover point of
  -- their own so the crosshair reads them instead of skipping over
  do
    local have = {}
    for _, p2 in ipairs(arr) do have[p2.day] = true end
    for d, a in pairs(tagg) do
      if not have[d] and d >= dMin and d <= dMax then
        local reads = {}
        addTradeReads(reads, a, YP)
        if #reads > 0 then
          pts[#pts + 1] = { x = X(d), y = reads[1].y, day = d, reads = reads }
        end
      end
    end
  end
  local ar, ag, ab = TC("text")
  local lr, lg, lb = TC("teal")
  SmoothLine(canvas, ppts, 1.4, ar, ag, ab, lineAlpha(0.75), pZ0, pZ1, 0.4)
  SmoothLine(canvas, vpts, 1.7, lr, lg, lb, 1, vZ0, vZ1, 0.5)
  -- Floor MA / Fair overlays on the LEFT price scale -- the same three toggles
  -- work here exactly like in the market chart
  -- (values from the whole history, maBy above; the first day sits on the
  -- edge; off-scale days break the line like Fair's below)
  if maBy then
    local r2, g2, b2 = TC("blue")   -- cool blue: gold is reserved for the price line
    local run = {}
    local function flush()
      if #run >= 2 then SmoothLine(canvas, run, 1.3, r2, g2, b2, lineAlpha(0.5), pZ0, pZ1, 0.4) end
      run = {}
    end
    for i = 1, n do
      local v = maBy[arr[i].day]
      if v then
        local g = v / 10000
        if g >= pMin and g <= pMax then run[#run + 1] = { x = X(arr[i].day), y = YP(g) } else flush() end
      end
    end
    flush()
  end
  if showFair then
    -- FairSeries covers the item's WHOLE history: keep only the days this
    -- chart shows (the timeframe trims arr, X() would go negative before it
    -- and draw the line out of the canvas); off-scale days break the line
    -- instead of pinning it to the zone edge
    local r2, g2, b2 = TC("purple")
    local run = {}
    local function flush()
      if #run >= 2 then SmoothLine(canvas, run, 1.3, r2, g2, b2, lineAlpha(0.6), pZ0, pZ1, 0.6) end
      run = {}
    end
    for _, e in ipairs(fairSeries) do
      if e.day >= dMin and e.day <= dMax then
        local g = e.fair / 10000
        if g >= pMin and g <= pMax then run[#run + 1] = { x = X(e.day), y = YP(g) } else flush() end
      end
    end
    flush()
  end
  -- your trades as dots at their realized unit price (left scale), size by amount
  local maxTQ = 0
  for _, a in pairs(tagg) do
    for _, t in pairs(a) do if t.qty > maxTQ then maxTQ = t.qty end end
  end
  local function dotSize(q2)
    if maxTQ <= 0 then return 8 end
    return 6 + 5 * math.sqrt(q2 / maxTQ)
  end
  local drewTrades, drewNeutral = false, false
  if M.chartTrades ~= false then
    for d, a in pairs(tagg) do
      if d >= dMin and d <= dMax then
        local both = (a.b or a.bn) and (a.s or a.sn)
        for _, sd in ipairs(TRADE_SIDES) do
          local t = a[sd.k]
          local g = t and t.qty > 0 and (t.cost / t.qty) / 10000
          -- off-scale trades (left out of the scale above) draw no dot here either
          if g and g >= pMin and g <= pMax then
            local off = both and ((sd.col == "green") and -4 or 4) or 0
            TradeDot(canvas, X(d) + off, YP(g), dotSize(t.qty), sd.col, sd.neutral)
            drewTrades = true
            if sd.neutral then drewNeutral = true end
          end
        end
      end
    end
  end
  -- consumption as grey dots ON the value line (that is where the drop shows),
  -- same "My trades" toggle as the buy/sell dots
  local drewCons = false
  if M.chartTrades ~= false then
    local cr, cg, cb = TC("muted")
    for _, p2 in ipairs(arr) do
      local cq = consAt[p2.day]
      if cq and cq > 0 then
        RoundDot(canvas, X(p2.day), YV(p2.v / 10000), dotSize(cq), cr, cg, cb)
        drewCons = true
      end
    end
  end
  canvas._pts, canvas._plotBot, canvas._plotTop, canvas._plotRight = pts, bottom, bottom + ph, left + pw
  M.SetupHover(canvas)
  -- axes: PRICE scale on the left (gold), VALUE scale on the right (teal-muted)
  local mr, mg, mb = TC("muted")
  Label(canvas, left - 6, pZ1, M.MoneyPlain(pMax * 10000), "RIGHT", ar, ag, ab)
  Label(canvas, left - 6, pZ0, M.MoneyPlain(pMin * 10000), "RIGHT", ar, ag, ab)
  local yV = vpts[#vpts].y
  if math.abs(yV - vZ1) > 11 then Label(canvas, left + pw + 8, vZ1, M.MoneyPlain(vMax * 10000), "LEFT", mr, mg, mb) end
  -- the value zone's floor sits mid-plot; a "0c" there reads like a data
  -- point, so the label only shows when the scale really starts above zero
  if vMin > 0 and math.abs(yV - vZ0) > 11 then Label(canvas, left + pw + 8, vZ0, M.MoneyPlain(vMin * 10000), "LEFT", mr, mg, mb) end
  Dot(canvas, vpts[#vpts].x, yV, 4, lr, lg, lb)
  Label(canvas, left + pw + 8, yV, M.MoneyPlain(arr[n].v), "LEFT", lr, lg, lb)
  Dot(canvas, ppts[#ppts].x, ppts[#ppts].y, 3, ar, ag, ab)
  -- legend along the top: line scales, holding quantity, trade colors
  local lx = left + 4
  Dot(canvas, lx, bottom + ph + 3, 5, ar, ag, ab)
  local f0 = Label(canvas, lx + 6, bottom + ph + 3, "Price (left)", "LEFT", TC("sub"))
  lx = lx + 14 + (f0:GetStringWidth() or 60)
  Dot(canvas, lx, bottom + ph + 3, 5, lr, lg, lb)
  local f1 = Label(canvas, lx + 6, bottom + ph + 3, "Value (right)", "LEFT", TC("sub"))
  lx = lx + 14 + (f1:GetStringWidth() or 64)
  local f2 = Label(canvas, lx + 6, bottom + ph + 3, "holding x" .. qty .. " today", "LEFT", TC("sub"))
  lx = lx + 14 + (f2:GetStringWidth() or 80)
  if drewTrades then
    TradeDot(canvas, lx + 4, bottom + ph + 3, 8, "green")
    local f3 = Label(canvas, lx + 10, bottom + ph + 3, "Buys", "LEFT", TC("sub"))
    local lx2 = lx + 10 + (f3:GetStringWidth() or 26) + 14
    TradeDot(canvas, lx2, bottom + ph + 3, 8, "red")
    local f4 = Label(canvas, lx2 + 6, bottom + ph + 3, "Sells", "LEFT", TC("sub"))
    lx = lx2 + 6 + (f4:GetStringWidth() or 28) + 8
    if drewNeutral then
      local nr, ng, nb = TC("neutral")
      RoundDot(canvas, lx + 6, bottom + ph + 3, 9, nr, ng, nb)
      local f5 = Label(canvas, lx + 13, bottom + ph + 3, "at a neutral AH", "LEFT", TC("sub"))
      lx = lx + 13 + (f5:GetStringWidth() or 70) + 8
    end
  end
  if drewCons then
    local cr, cg, cb = TC("muted")
    RoundDot(canvas, lx + 6, bottom + ph + 3, 8, cr, cg, cb)
    Label(canvas, lx + 12, bottom + ph + 3, "Consumed", "LEFT", TC("sub"))
  end
  local labelN = capped and math.min(2, n) or math.min(4, n)
  for k = 0, labelN - 1 do
    local i = 1 + math.floor((n - 1) * k / math.max(labelN - 1, 1) + 0.5)
    local anchor = (k == 0) and "LEFT" or ((k == labelN - 1) and (capped and "LEFT" or "RIGHT") or "CENTER")
    Label(canvas, X(arr[i].day), bottom - 12, M.DayLabel(arr[i].day), anchor, TC("muted"))
  end
end

-- ===== Help-tab example charts (static, illustrative data) ==================
-- Drawn with the same primitives as the real charts so they look native.
-- The numbers of the Fair example, shared with the Help text that explains it
-- (Help.lua): 14 daily lows in gold, day 5 a 30g no-demand spike; returns
-- lows, the trim cap, base and Fair (all in gold) and the half-life used.
local HELP_LOWS = { 10, 11, 9.5, 10.5, 30, 10, 11, 12, 10.5, 11, 11.5, 10.5, 11, 11.5 }
function M.HelpFairExample()
  local lows, nl = HELP_LOWS, #HELP_LOWS
  -- base exactly as DemandBase builds it: days above median x FAIR_TRIM drop
  -- out, the rest weigh 0.5^(age / the Fair half-life set in Settings)
  local sorted = {}
  for i, g in ipairs(lows) do sorted[i] = g end
  table.sort(sorted)
  local med = (nl % 2 == 1) and sorted[(nl + 1) / 2] or (sorted[nl / 2] + sorted[nl / 2 + 1]) / 2
  local cap = med * (M.C.FAIR_TRIM or 1.5)
  local hl = M.FairHalflife and M.FairHalflife() or 7
  local wsum, vsum = 0, 0
  for i, g in ipairs(lows) do
    if g <= cap then
      local w = 0.5 ^ ((nl - i) / hl)
      wsum = wsum + w; vsum = vsum + w * g
    end
  end
  local base = vsum / wsum
  -- the example's sales lift Fair to 11g (the odds example below uses the same
  -- 11g); Fair never sits under the base
  return lows, cap, base, math.max(11, base), hl
end

-- four dates below an example chart of n days that ends today, evenly spaced;
-- with the weekday like the big chart while all four fit with 6 px between
-- them, else all as "Dec 02"
local function demoDates(canvas, n, X, y, today)
  local mr, mg, mb = TC("muted")
  local dl = {}
  for k = 0, 3 do
    local i = 1 + math.floor((n - 1) * k / 3 + 0.5)
    local anchor = (k == 0) and "LEFT" or ((k == 3) and "RIGHT" or "CENTER")
    local day = today - (n - i)
    dl[#dl + 1] = { s = Label(canvas, X(i), y, M.DayLabelW(day), anchor, mr, mg, mb),
      day = day, x = X(i), anchor = anchor }
  end
  local prevR
  for _, p in ipairs(dl) do
    local w = p.s:GetStringWidth() or 0
    local l = (p.anchor == "LEFT") and p.x or ((p.anchor == "RIGHT") and (p.x - w) or (p.x - w / 2))
    if prevR and l < prevR + 6 then
      for _, q in ipairs(dl) do q.s:SetText(M.DayLabel(q.day)) end
      break
    end
    prevR = l + w
  end
end

-- a stack of labels beside a picture: each as near to its height as the text
-- leaves room. L = { { y, s, r, g, b }, ... }; lo / hi bound the stack
local function helpStack(canvas, x, L, lo, hi, x0)
  local gap = 13 * math.max(1, labelScale())
  for i, l in ipairs(L) do l.i = i end
  table.sort(L, function(a, b) if a.y ~= b.y then return a.y < b.y end return a.i < b.i end)
  for i, l in ipairs(L) do l.ty = math.max(l.y, (i > 1) and L[i - 1].ty + gap or lo) end
  for i = #L, 1, -1 do L[i].ty = math.min(L[i].ty, hi); hi = L[i].ty - gap end
  for _, l in ipairs(L) do
    Seg(canvas, x0 or (x - 14), l.y, x - 4, l.ty, 1, l.r, l.g, l.b, 0.5, true)
    Label(canvas, x, l.ty, l.s, "LEFT", l.r, l.g, l.b)
  end
end

function M.RenderHelpFair(canvas)
  ResetPools(canvas)
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  if W < 50 or H < 60 then return end
  local kk = math.max(1, labelScale())
  local left, right, top, bottom = gut(30), gut(118), gut(22), gut(18)
  local pw, ph = W - left - right, H - top - bottom
  local lows, cap, base, fair, hl = M.HelpFairExample()
  local nl = #lows
  local lo, hi = 9, 12.6                      -- the scale ignores the spike
  local today = M.DayOf(time())
  local function X(i) return left + (i - 1) / (nl - 1) * pw end
  local function Y(g) return bottom + math.max(0, math.min(1, (g - lo) / (hi - lo))) * ph end
  local tr, tg, tb = TC("teal")
  local rr, rg, rb = TC("blue")
  local mr, mg, mb = TC("muted")
  local pr, pg, pb = TC("purple")
  Label(canvas, left, H - 7 * kk, "Cheapest price per day  \194\183  the larger the dot, the more the day counts", "LEFT", mr, mg, mb)
  for _, g in ipairs({ 10, 12 }) do
    Seg(canvas, left, Y(g), left + pw, Y(g), 1, mr, mg, mb, 0.12)
    Label(canvas, left - 6, Y(g), g .. "g", "RIGHT", mr, mg, mb)
  end
  -- what each day weighs in the base
  local wsum, wt = 0, {}
  for i, g in ipairs(lows) do
    wt[i] = (g <= cap) and 0.5 ^ ((nl - i) / hl) or 0
    wsum = wsum + wt[i]
  end
  local pts, hp, gap = {}, {}, false
  for i, g in ipairs(lows) do
    local head = M.DayLabelW(today - (nl - i))
    local y = (g <= cap) and Y(g) or (bottom + ph - 4)
    if g <= cap then
      pts[#pts + 1] = { x = X(i), y = y, dash = gap }
      gap = false
    else
      -- a trimmed day: cool blue, pinned to the top edge (gold = prices, red = sells)
      RoundDot(canvas, X(i), y, 8, rr, rg, rb, 0.9)
      Label(canvas, X(i) + 9, y, g .. "g, trimmed: nobody bought", "LEFT", rr, rg, rb)
      gap = true
    end
    hp[i] = { x = X(i), y = y, reads = { { kind = "price", y = y, l1 = head .. "  \194\183  " .. M.MoneyPlain(g * 10000),
      l2 = (g <= cap) and string.format("%.0f%% of the base", wt[i] / wsum * 100) or "trimmed, does not count" } } }
  end
  local trace = GlowWanted() and NewTrace() or nil
  SmoothLine(canvas, pts, 1.6, tr, tg, tb, 1, bottom, bottom + ph, 0.5, trace)
  PriceGlow(canvas, trace, bottom, ph)
  for i, g in ipairs(lows) do
    if g <= cap then RoundDot(canvas, X(i), Y(g), 3 + 6 * wt[i], tr, tg, tb) end
  end
  -- base and Fair, named at the right edge
  DashSeg(canvas, left, Y(base), left + pw, Y(base), 1, mr, mg, mb, 0.8)
  DashSeg(canvas, left, Y(fair), left + pw, Y(fair), 1, pr, pg, pb, 0.9)
  local sr, sg, sb = TC("sub")
  helpStack(canvas, left + pw + 18, {
    { y = Y(base), s = "Base  " .. M.MoneyPlain(base * 10000), r = sr, g = sg, b = sb },
    { y = Y(fair), s = "Fair  " .. M.MoneyPlain(fair * 10000), r = pr, g = pg, b = pb },
  }, bottom, H - 7 * kk, left + pw + 2)
  demoDates(canvas, nl, X, bottom - 12, today)
  canvas._pts, canvas._plotBot, canvas._plotTop, canvas._plotRight = hp, bottom, bottom + ph, left + pw
  canvas._readTop = H - 2
  M.SetupHover(canvas)
end

-- Live Settings demo for the Fair recency slider (Settings > Fair price): three
-- weeks of lively daily lows around 12g that drop to ~8g a week before the end,
-- drawn like the big item chart (RenderAllTime): the gold price line with its
-- glow, the purple Fair line, faint quantity bars, today's price, the scale
-- bounds and "Fair" at the right edge, dates below and the hover read-outs.
-- The purple line is the market base COMPUTED PER DAY over its trailing 14-day
-- window with the chosen half-life - exactly like the Fair line in the real
-- charts: a short half-life hugs the price down right after the drop, a long
-- one trails it. Pure function of (canvas size, hl, text size) - cheap to
-- redraw per drag step.
local DEMO_LOWS = { 11.6, 12.9, 10.9, 13.1, 11.4, 12.6, 10.8, 13.2, 11.5, 12.8,
                    11.0, 12.5, 11.3, 9.4, 7.8, 8.9, 7.3, 8.8, 7.5, 8.7, 7.9 }
local DEMO_QTY = { 14, 9, 17, 11, 15, 8, 19, 10, 13, 12, 16, 9, 12, 21, 26, 18, 24, 15, 22, 17, 20 }
function M.RenderFairBiasDemo(canvas, hl)
  ResetPools(canvas)
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  if W < 50 or H < 40 then return end   -- at the minimum window the demo zone collapses
  hl = hl or 7
  local left, right, top, bottom = 10, gut(56), 14, gut(18)   -- the big chart's frame
  local pw, ph = W - left - right, H - top - bottom
  local lows, qtys, n = DEMO_LOWS, DEMO_QTY, #DEMO_LOWS
  local lo, hi = 6.5, 13.8
  local today = (M.DayOf and M.DayOf(time())) or 0
  local function X(i) return left + (i - 1) / (n - 1) * pw end
  local function Y(g) return bottom + (g - lo) / (hi - lo) * ph end
  -- faint quantity bars behind everything
  local qmax, bars = 0, {}
  for i = 1, n do
    if qtys[i] > qmax then qmax = qtys[i] end
    bars[i] = { x = X(i), q = qtys[i] }
  end
  VolumeBars(canvas, bars, bottom, ph, math.max(1.5, math.min(10, pw / (n - 1))), qmax)
  -- the price line with its glow
  local tr, tg2, tb = TC("teal")
  local pts = {}
  for i, g in ipairs(lows) do pts[i] = { x = X(i), y = Y(g) } end
  local trace = GlowWanted() and NewTrace() or nil
  SmoothLine(canvas, pts, 1.6, tr, tg2, tb, 1, bottom, bottom + ph, 0.5, trace)
  PriceGlow(canvas, trace, bottom, ph)
  -- trailing base per day: the real DemandBase weighting (0.5^(age/hl)) over
  -- the last up-to-14 days known at that day (the trim cannot fire here)
  local bpts, base = {}, {}
  for i = 1, n do
    local wsum, vsum = 0, 0
    for j = math.max(1, i - 13), i do
      local w = 0.5 ^ ((i - j) / hl)
      wsum = wsum + w
      vsum = vsum + w * lows[j]
    end
    base[i] = vsum / wsum
    bpts[i] = { x = X(i), y = Y(base[i]) }
  end
  local pr, pg, pb = TC("purple")
  SmoothLine(canvas, bpts, 1.3, pr, pg, pb, lineAlpha(0.6), bottom, bottom + ph, 0.6)
  -- hover: price, Fair and quantity of each day, as in the big chart
  local volH = ph * 0.40
  local hp = {}
  for i = 1, n do
    local day = today - (n - i)
    hp[i] = { x = pts[i].x, y = pts[i].y, reads = {
      { kind = "price", y = pts[i].y, l1 = M.DayLabelW(day) .. "  \194\183  " .. M.MoneyPlain(lows[i] * 10000) },
      { kind = "fair", y = bpts[i].y, l1 = "Fair  " .. M.MoneyPlain(base[i] * 10000) },
      { kind = "qty", y = bottom + volH * (qtys[i] / qmax), l1 = "Qty  " .. qtys[i] } } }
  end
  canvas._pts, canvas._plotBot, canvas._plotTop, canvas._plotRight = hp, bottom, bottom + ph, left + pw
  M.SetupHover(canvas)
  -- right edge: today's price, the scale bounds and "Fair", each at least 11px apart
  local mr, mg2, mb = TC("muted")
  local yCur = pts[n].y
  Dot(canvas, pts[n].x, yCur, 4, tr, tg2, tb)
  Label(canvas, left + pw + 8, yCur, M.MoneyPlain(lows[n] * 10000), "LEFT", tr, tg2, tb)
  local taken = { yCur }
  local function sideLabel(y, txt, r, g, b, shifts)
    for _, dy in ipairs(shifts or { 0 }) do
      local yy = y + dy
      local free = yy >= bottom - 2 and yy <= bottom + ph + 2
      for _, t in ipairs(taken) do if math.abs(t - yy) < 11 then free = false; break end end
      if free then
        taken[#taken + 1] = yy
        Label(canvas, left + pw + 8, yy, txt, "LEFT", r, g, b)
        return
      end
    end
  end
  sideLabel(bottom + ph, M.MoneyPlain(hi * 10000), mr, mg2, mb)
  sideLabel(bottom, M.MoneyPlain(lo * 10000), mr, mg2, mb)
  sideLabel(bpts[n].y, "Fair", pr, pg, pb, { 0, 6, -6, 11, -11, 16, -16 })
  demoDates(canvas, n, X, bottom - 12, today)
end

-- ===== Help > Spread bars: one bar taken apart, then a month of them ========
-- The bar of the first picture is a real one: the offer book of your newest full
-- scan. The item open in the Charts tab goes first, else the item of your
-- watchlist whose parts are easiest to tell apart; without one, this ladder
-- (copper, units, auctions - the layout of M.BookFlat).
local HELP_BOOK = { 74, 8200, 60, 4, 8500, 90, 6, 8800, 110, 7, 9200, 150, 9, 9600, 190, 11, 10000, 210, 12,
  10500, 120, 8, 11200, 110, 6, 12000, 95, 4, 13500, 20, 3, 15000, 20, 2, 18000, 10, 1, 50000, 5, 1 }
local HELP_Q, HELP_UNITS, HELP_FAIR = { 9200, 9600, 10500, 12000 }, 1190, 9900
local HELP_CLEAR = 0.09     -- least share of the height the stem and each half of the bar need
local HELP_ROWS = { 12, 16 }  -- a short book first; a longer one than that only for the item of the Charts tab

-- the price at the upper edge: a dear 95 % does not squeeze the bar below it
local function helpTop(q, low) return math.min(q[4], q[3] + (q[3] - low) * 0.7) end
-- how easy the parts are to tell apart: the smallest share of the drawn height
local function helpClear(q, flat, units)
  local low = flat[2]
  local span = helpTop(q, low) - low
  if span <= 0 or units < 40 or #flat < 16 then return 0 end
  return math.min(q[1] - low, q[2] - q[1], q[3] - q[2]) / span
end

-- the rows of the offer book that hold the cheapest 95 % (M.BookLadder), the
-- last row of each part { 25 %, 75 %, 95 % } and whether dearer ones follow
local function helpBook(e)
  local lv, cum = {}, 0
  for i = 1, math.floor((#e.flat - 1) / 3) do
    cum = cum + e.flat[i * 3]
    lv[i] = { price = e.flat[i * 3 - 1], qty = e.flat[i * 3], cum = cum }
  end
  local gl = M.BookLadder(nil, { levels = lv })
  local out, ends = {}, {}
  for i, r in ipairs(gl) do
    out[i] = r
    for k, at in ipairs({ 0.25, 0.75, 0.95 }) do
      if not ends[k] and r.cum >= at * e.units - 1e-6 then ends[k] = i end
    end
    if ends[3] then break end
  end
  return out, ends, e.units > out[#out].cum
end

local helpBar, helpBarKey
-- { id, name, ts, low, q = { p25, p50, p75, p95 }, flat, units, fair }; id and ts
-- are nil for the built-in example. Looked up once per scan and chart item.
function M.HelpSpreadExample()
  local book = M.BookOf and M.db and M.BookOf()
  local ts = book and tonumber(book.ts)
  local key = (ts and M.RealmKey() or "") .. "/" .. (ts or 0) .. "/" .. tostring(M.chartKey)
  if helpBarKey ~= key then
    local best, bestClear
    local function try(k, most)
      local id = tonumber(k)
      if not id then return end
      local q, flat, units = M.BookSpread(id)
      local clear = q and helpClear(q, flat, units) or 0
      if clear >= HELP_CLEAR and (not best or clear > bestClear or (clear == bestClear and id < best.id)) then
        local e = { id = id, ts = ts, low = flat[2], q = q, flat = flat, units = units }
        if not (most and M.BookLadder and #helpBook(e) > most) then best, bestClear = e, clear end
      end
    end
    if ts and M.BookSpread then
      try(M.chartKey)
      for _, most in ipairs(HELP_ROWS) do
        if best then break end
        for k, on in pairs(M.db.watch or {}) do if on == true then try(k, most) end end
      end
    end
    helpBar = best or { low = HELP_BOOK[2], q = HELP_Q, flat = HELP_BOOK, units = HELP_UNITS }
    helpBarKey = key
  end
  local e = helpBar
  -- the name may arrive from the game later, Fair moves with the settings
  if e.id then
    e.name = M.ItemName(tostring(e.id))
    local series = M.GetSeries(tostring(e.id)) or M.GetSeries(e.id)
    local m = series and M.Metrics(series, tostring(e.id))
    e.fair = m and m.fair and m.fair > 0 and m.fair or nil
  else
    e.name, e.fair = "Example item", HELP_FAIR
  end
  return e
end

-- the offer book beside the bar, in the look of the docked one (UI.lua
-- M.BookRowNew / M.BookRowPaint): cheapest on top, 18 px a row
local HB_ROW, HB_HEAD, HB_FOOT = 18, 20, 16
function M.HelpSpreadHeight()       -- at 100 % text size
  if not M.BookLadder then return 176 end
  return HB_HEAD + #helpBook(M.HelpSpreadExample()) * HB_ROW + HB_FOOT
end

-- plain = the book alone, without the parts of the bar. -> its rows
local function HelpBook(canvas, e, w, H, kk, plain)
  local T = M.Theme
  local gl, ends, more = helpBook(e)
  local rowH, head = HB_ROW * kk, HB_HEAD * kk
  local b = canvas._book
  if not b then
    b = CreateFrame("Frame", nil, canvas)
    b.rows = {}
    b.hPrice = T.Text(b, T.SIZE.tiny, "muted", T.FONT_MED); b.hPrice:SetPoint("TOPLEFT", 0, 0)
    b.hPrice:SetWidth(64); b.hPrice:SetJustifyH("RIGHT"); b.hPrice:SetText("PRICE")
    b.hSup = T.Text(b, T.SIZE.tiny, "muted", T.FONT_MED); b.hSup:SetPoint("TOPLEFT", 82, 0)
    b.hTot = T.Text(b, T.SIZE.tiny, "muted", T.FONT_MED); b.hTot:SetPoint("TOPRIGHT", 0, 0); b.hTot:SetText("TOTAL")
    b.rule = b:CreateTexture(nil, "ARTWORK"); b.rule:SetHeight(1)
    b.rule:SetColorTexture(T.C.border[1], T.C.border[2], T.C.border[3], 0.8)
    local pu = T.C.purple or T.C.accent
    b.fair = b:CreateTexture(nil, "OVERLAY"); b.fair:SetHeight(1); b.fair:SetColorTexture(pu[1], pu[2], pu[3], 0.9)
    b.foot = T.Text(b, T.SIZE.tiny, "muted"); b.foot:SetPoint("BOTTOMLEFT", 82, 0)
    b.foot:SetText("the most expensive 5% are not shown")
    canvas._book = b
  end
  b:ClearAllPoints(); b:SetPoint("TOPLEFT", canvas, "TOPLEFT", 0, 0); b:SetSize(w, H)
  b.hSup:SetText("SUPPLY   grey = cheaper, bar = at this price")
  if (b.hSup:GetStringWidth() or 0) > w - 82 - 44 * kk then b.hSup:SetText("SUPPLY") end
  b.rule:ClearAllPoints(); b.rule:SetPoint("TOPLEFT", 0, -(head - 4)); b.rule:SetPoint("TOPRIGHT", 0, -(head - 4))
  b.foot:SetShown(more)
  for _, row in ipairs(b.rows) do row:Hide() end
  b.fair:Hide()
  local over
  for i, r in ipairs(gl) do
    local row = b.rows[i]
    if not row then row = M.BookRowNew(CreateFrame("Frame", nil, b)); b.rows[i] = row end
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", 0, -head - (i - 1) * rowH); row:SetPoint("TOPRIGHT", 0, -head - (i - 1) * rowH)
    row:SetHeight(rowH); row:Show()
    M.BookRowPaint(row, r, math.max(40, w - 82 - 34 - 40), gl[#gl].cum, e.fair, 0)
    if e.fair and not over and r.price >= e.fair then over = i end
  end
  if over and over > 1 then
    local y = -head - (over - 1) * rowH
    b.fair:ClearAllPoints(); b.fair:SetPoint("TOPLEFT", 0, y); b.fair:SetPoint("TOPRIGHT", 0, y); b.fair:Show()
  end
  if plain then return gl end
  -- a bracket per part of the bar, with the piece it becomes
  local first = 1
  local br, bg, bb = TC("sub")
  for k, p in ipairs({ { "cheapest 25%", "the thin stem" }, { "middle 50%", "the thick bar" }, { "next 20%", "the dim stem" } }) do
    local last = ends[k]
    if last and last >= first then
      local y1, y0 = H - head - (first - 1) * rowH - 2, H - head - last * rowH + 2
      local x, ym = w + 10, (y0 + y1) / 2
      Seg(canvas, x, y0, x, y1, 1, br, bg, bb, 0.6)
      Seg(canvas, x - 4, y0, x, y0, 1, br, bg, bb, 0.6); Seg(canvas, x - 4, y1, x, y1, 1, br, bg, bb, 0.6)
      local two = last > first
      Label(canvas, x + 7, ym + (two and 7 * kk or 0), p[1], "LEFT", TC("text"))
      if two then Label(canvas, x + 7, ym - 7 * kk, p[2], "LEFT", br, bg, bb) end
      first = last + 1
    end
  end
end

function M.RenderHelpSpread(canvas)
  ResetPools(canvas)
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  if W < 50 or H < 60 then return end
  local e = M.HelpSpreadExample()
  local q, low = e.q, e.low
  local kk = math.max(1, labelScale())
  local topc = helpTop(q, low)
  local bottom, top = 10, HB_HEAD * kk + 4
  local ph = H - top - bottom
  local function Y(c) return bottom + math.max(0, math.min(1, (c - low) / (topc - low))) * ph end
  local gr, gg, gb = TC("teal")
  local pr, pg, pb = TC("purple")
  local mr, mg, mb = TC("muted")
  -- offer book | the names of its parts | the bar | its prices
  local bookW = math.floor(math.max(220, math.min(360, W - 80 - 270 * kk)))
  local barX = bookW + 17 + 85 * kk + 26
  local txtX = barX + 38
  local fair = e.fair
  local fairIn = fair and fair >= low and fair <= topc
  if M.BookRowNew and M.BookLadder then HelpBook(canvas, e, bookW, H, kk) end
  Label(canvas, barX, H - 6 * kk, "THE BAR", "CENTER", mr, mg, mb)
  if fairIn then DashSeg(canvas, barX - 18, Y(fair), txtX - 14, Y(fair), 1, pr, pg, pb, 0.9) end
  SpreadBar(canvas, q, barX, 24, low, fair, Y, topc)

  -- the prices, each at its height as far as the text leaves room
  local tr, tg, tb = TC("text")
  local L = {
    { y = Y(low), s = "Lowest  " .. M.MoneyPlain(low) .. "  \194\183  the price line", r = gr, g = gg, b = gb },
    { y = Y(q[1]), s = "25% up to  " .. M.MoneyPlain(q[1]), r = tr, g = tg, b = tb },
    { y = Y(q[2]), s = "50%, the notch  " .. M.MoneyPlain(q[2]), r = tr, g = tg, b = tb },
    { y = Y(q[3]), s = "75% up to  " .. M.MoneyPlain(q[3]), r = tr, g = tg, b = tb },
    { y = bottom + ph, s = "95% up to  " .. M.MoneyPlain(q[4]) .. ((q[4] > topc) and "  \194\183  off scale" or ""), r = tr, g = tg, b = tb },
  }
  if fairIn then L[#L + 1] = { y = Y(fair), s = "Fair  " .. M.MoneyPlain(fair), r = pr, g = pg, b = pb } end
  helpStack(canvas, txtX, L, bottom, H - 7 * kk)
end

-- A month of bars (invented numbers, silver): lowest, the prices of 25, 50, 75
-- and 95 % of the units, units on offer. Four stretches, named in the Help text:
-- calm, flooded, thin floor, the line follows.
local MONTH = {
  { 98, 101, 104, 109, 122, 420 }, { 101, 104, 107, 112, 126, 400 }, { 97, 100, 104, 108, 121, 440 },
  { 99, 102, 105, 110, 124, 430 }, { 103, 105, 108, 113, 127, 390 }, { 100, 103, 106, 111, 125, 410 },
  { 98, 101, 105, 110, 123, 450 }, { 101, 103, 107, 112, 126, 420 }, { 99, 102, 105, 111, 124, 460 },
  { 94, 96, 99, 106, 122, 620 }, { 88, 90, 93, 101, 118, 780 }, { 83, 85, 88, 96, 115, 900 },
  { 79, 81, 84, 91, 111, 980 }, { 77, 79, 82, 88, 108, 1010 }, { 76, 78, 81, 87, 106, 960 },
  { 78, 80, 84, 90, 109, 870 },
  { 79, 88, 97, 108, 124, 520 }, { 80, 96, 107, 117, 131, 380 }, { 82, 103, 113, 122, 136, 300 },
  { 81, 107, 117, 126, 140, 270 }, { 84, 110, 119, 129, 144, 260 }, { 88, 111, 121, 131, 146, 250 },
  { 99, 113, 122, 132, 147, 240 }, { 108, 116, 123, 133, 148, 250 }, { 114, 119, 125, 135, 150, 270 },
  { 117, 121, 127, 136, 151, 300 }, { 116, 120, 126, 135, 149, 330 }, { 119, 122, 127, 136, 150, 340 },
  { 117, 121, 126, 134, 148, 360 }, { 118, 122, 127, 135, 149, 370 },
}
local MONTH_PARTS = { { 1, "1  Calm" }, { 10, "2  Flooded" }, { 17, "3  Thin floor" }, { 23, "4  The line follows" } }
function M.RenderHelpSpreadMonth(canvas)
  ResetPools(canvas)
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  if W < 50 or H < 60 then return end
  local n = #MONTH
  local kk = math.max(1, labelScale())
  local left, right, top, bottom = 10, gut(56), gut(22), gut(18)
  local pw, ph = W - left - right, H - top - bottom
  local lo, hi = 60, 152                               -- silver
  local today = M.DayOf(time())
  local step = pw / n                        -- half a step of air on both sides
  local function X(i) return left + (i - 0.5) * step end
  local function Yc(cu) return bottom + math.max(0, math.min(1, (cu / 100 - lo) / (hi - lo))) * ph end
  -- the four stretches
  local mr, mg, mb = TC("muted")
  for k, p in ipairs(MONTH_PARTS) do
    local x = left + (p[1] - 1) * step
    if k > 1 then DashSeg(canvas, x, bottom, x, H - 4, 1, mr, mg, mb, 0.45) end
    Label(canvas, x + 5, H - 7 * kk, p[2], "LEFT", TC("sub"))
  end
  -- Fair per day: the weighted base of its last 14 days, as in the real chart
  local hl = M.FairHalflife and M.FairHalflife() or 7
  local bars, price, fairPts, fair, qmax = {}, {}, {}, {}, 0
  for i, d in ipairs(MONTH) do
    local wsum, vsum = 0, 0
    for j = math.max(1, i - 13), i do
      local w = 0.5 ^ ((i - j) / hl)
      wsum = wsum + w; vsum = vsum + w * MONTH[j][1]
    end
    fair[i] = vsum / wsum * 100
    price[i], fairPts[i] = { x = X(i), y = Yc(d[1] * 100) }, { x = X(i), y = Yc(fair[i]) }
    bars[i] = { x = X(i), q = d[6] }
    qmax = math.max(qmax, d[6])
  end
  VolumeBars(canvas, bars, bottom, ph * 0.6, math.max(1.5, math.min(10, step)), qmax)
  local bw = math.max(1, math.floor(math.min(12, step * 0.56) + 0.5))
  local hp = {}
  for i, d in ipairs(MONTH) do
    local q = { d[2] * 100, d[3] * 100, d[4] * 100, d[5] * 100 }
    SpreadBar(canvas, q, X(i), bw, d[1] * 100, fair[i], Yc, hi * 100)
    local head = M.DayLabelW(today - (n - i))
    hp[i] = { x = X(i), y = price[i].y, reads = {
      { kind = "price", y = price[i].y, l1 = head .. "  \194\183  " .. M.MoneyPlain(d[1] * 100), head = head, val = M.MoneyPlain(d[1] * 100) },
      { kind = "fair", y = fairPts[i].y, l1 = "Fair  " .. M.MoneyPlain(fair[i]) },
      spreadRead(q, Yc(q[2])),
      { kind = "qty", y = bottom + ph * 0.6 * 0.40 * d[6] / qmax, l1 = "Qty  " .. d[6] } } }
  end
  local tr, tg, tb = TC("teal")
  local pr, pg, pb = TC("purple")
  local trace = GlowWanted() and NewTrace() or nil
  SmoothLine(canvas, price, 1.6, tr, tg, tb, 1, bottom, bottom + ph, 0.5, trace)
  PriceGlow(canvas, trace, bottom, ph)
  SmoothLine(canvas, fairPts, 1.3, pr, pg, pb, lineAlpha(0.6), bottom, bottom + ph, 0.6)
  -- right edge: today's price and Fair
  Dot(canvas, price[n].x, price[n].y, 4, tr, tg, tb)
  local yp, yf = price[n].y, fairPts[n].y
  if math.abs(yp - yf) < 12 * kk then yf = yp + ((yf < yp) and -12 or 12) * kk end
  Label(canvas, left + pw + 8, yp, M.MoneyPlain(MONTH[n][1] * 100), "LEFT", tr, tg, tb)
  Label(canvas, left + pw + 8, yf, "Fair", "LEFT", pr, pg, pb)
  demoDates(canvas, n, X, bottom - 12, today)
  canvas._pts, canvas._plotBot, canvas._plotTop, canvas._plotRight = hp, bottom, bottom + ph, left + pw
  canvas._readTop = H - 2
  M.SetupHover(canvas)
end

function M.RenderHelpOdds(canvas)
  ResetPools(canvas)
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  if W < 50 or H < 60 then return end
  local kk = math.max(1, labelScale())
  local left, right, top, bottom = gut(38), 10, gut(22), gut(18)
  local pw, ph = W - left - right, H - top - bottom
  -- NOT a price-over-time chart: x is YOUR ASKING PRICE for an item whose
  -- floor is 10g (same numbers as the Fair example above); y answers "how
  -- likely does ONE 48h auction sell at that ask?". The marker percentages
  -- are read off the drawn curve, so text and picture cannot disagree.
  local FLOOR, G0, G1 = 10, 9, 16
  local function X(g) return left + (g - G0) / (G1 - G0) * pw end
  local function Y(o) return bottom + o * ph end
  local function odds(g) return 1 / (1 + math.exp((g / FLOOR - 1.1) * 8)) end
  local tr, tg, tb = TC("teal")
  local mr, mg, mb = TC("muted")
  Label(canvas, 0, H - 7 * kk, "Chance that one auction sells", "LEFT", mr, mg, mb)
  Label(canvas, W, H - 7 * kk, "by your asking price, floor 10g", "RIGHT", mr, mg, mb)
  for _, o in ipairs({ 0, 0.5, 1 }) do
    if o == 0.5 then DashSeg(canvas, left, Y(o), left + pw, Y(o), 1, mr, mg, mb, 0.5)
    else Seg(canvas, left, Y(o), left + pw, Y(o), 1, mr, mg, mb, 0.12) end
    Label(canvas, left - 6, Y(o), string.format("%d%%", o * 100), "RIGHT", mr, mg, mb)
  end
  local pts, hp = {}, {}
  for i = 0, 28 do
    local g = G0 + i * (G1 - G0) / 28
    local o = odds(g)
    pts[#pts + 1] = { x = X(g), y = Y(o) }
    hp[#hp + 1] = { x = X(g), y = Y(o), reads = { { kind = "price", y = Y(o),
      l1 = "Ask " .. M.MoneyPlain(g * 10000), l2 = string.format("about %.0f%% sell", o * 100) } } }
  end
  local trace = GlowWanted() and NewTrace() or nil
  SmoothLine(canvas, pts, 1.6, tr, tg, tb, 1, bottom, bottom + ph, 0.5, trace)
  PriceGlow(canvas, trace, bottom, ph)
  -- three asks: from the axis up to the curve, named to the right of the dot
  for _, a in ipairs({ { 10, "ask 10g, the floor", "teal" }, { 11, "ask 11g, Fair", "purple" }, { 13, "ask 13g, 30% more", "red" } }) do
    local g, r2, g2, b2 = a[1], TC(a[3])
    local x, y = X(g), Y(odds(g))
    DashSeg(canvas, x, bottom, x, y - 5, 1, r2, g2, b2, 0.55)
    RoundDot(canvas, x, y, 8, r2, g2, b2)
    Seg(canvas, x + 6, y + 3, x + 16, y + 9 * kk, 1, r2, g2, b2, 0.5, true)
    Label(canvas, x + 19, y + 10 * kk, string.format("%s:  ~%.0f%%", a[2], odds(g) * 100), "LEFT", r2, g2, b2)
  end
  for g = 10, 15 do Label(canvas, X(g), bottom - 9 * kk, g .. "g", "CENTER", mr, mg, mb) end
  canvas._pts, canvas._plotBot, canvas._plotTop, canvas._plotRight = hp, bottom, bottom + ph, left + pw
  canvas._readTop = H - 2
  M.SetupHover(canvas)
end

-- ===== Help: the pictures of the other topics ================================
-- Your own items wherever there are enough of them, else built-in examples; the
-- Help text reads the same tables, so text and picture name the same numbers.
do
local function big() return math.max(1, labelScale()) end
local function Box(canvas, x, y, w, h, r, g, b, a, sub)      -- x, y = lower left corner
  local t = GetTex(canvas, "BORDER")
  t:SetDrawLayer("BORDER", sub or 0)
  t:SetTexture(WHITE); t:SetVertexColor(r, g, b, a)
  t:SetSize(math.max(1, w), math.max(1, h)); t:ClearAllPoints()
  t:SetPoint("BOTTOMLEFT", canvas, "BOTTOMLEFT", x, y)
end
local function Frame4(canvas, x, y, w, h, r, g, b, a)
  Box(canvas, x, y, w, 1, r, g, b, a, 2); Box(canvas, x, y + h - 1, w, 1, r, g, b, a, 2)
  Box(canvas, x, y, 1, h, r, g, b, a, 2); Box(canvas, x + w - 1, y, 1, h, r, g, b, a, 2)
end
-- a long name cut at a whole character
local function short(s, n)
  if #s <= n then return s end
  s = s:sub(1, n)
  while #s > 0 and s:byte(-1) >= 128 and s:byte(-1) < 192 do s = s:sub(1, -2) end
  if #s > 0 and s:byte(-1) >= 192 then s = s:sub(1, -2) end
  return s .. "\226\128\166"
end

-- --- three scales with your items on them: vs Fair, liquidity, sell-through ---
-- zones = { from, to, name, colour }; ticks = { value, text, colour }
local SCALES = {
  signal = { lo = -0.4, hi = 0.4, unit = "%+.0f%%",
    zones = { { -0.4, -0.15, "BUY", "green" }, { -0.15, 0.15, "NEUTRAL", "sub" }, { 0.15, 0.4, "SELL", "red" } },
    ticks = { { -0.15, "-15%" }, { 0, "Fair", "purple" }, { 0.15, "+15%" } },
    example = { { "Runecloth", -0.27 }, { "Mageweave Cloth", -0.08 }, { "Black Lotus", 0.05 }, { "Thorium Bar", 0.21 }, { "Dreamfoil", 0.34 } } },
  speed = { lo = 5, hi = 3000, log = true,
    zones = { { 5, 20, "Illiquid", "red" }, { 20, 100, "Slow", "sub" }, { 100, 300, "Steady", "teal" }, { 300, 3000, "Fast", "green" } },
    ticks = { { 20, "20 listed" }, { 100, "100" }, { 300, "300" } },
    example = { { "Arcanite Reaper", 6 }, { "Black Lotus", 38 }, { "Thorium Bar", 170 }, { "Mageweave Cloth", 640 }, { "Runecloth", 1900 } } },
  rating = { lo = 0, hi = 1,
    zones = { { 0, 0.34, "Overpriced", "red" }, { 0.34, 0.85, "Well priced", "green" }, { 0.85, 1, "Underpriced", "accent" } },
    ticks = { { 0, "0%" }, { 0.34, "34% sold" }, { 0.85, "85%" }, { 1, "100%" } },
    example = { { "Arcanite Reaper", 0.2 }, { "Dreamfoil", 0.55 }, { "Thorium Bar", 0.74 }, { "Runecloth", 0.93 } } },
}
local function markText(kind, v)
  if kind == "signal" then return string.format("%+.0f%%", v * 100) end
  if kind == "speed" then return string.format("%.0f", v) end
  return string.format("%.0f%%", v * 100)
end
local MOST = 6
local markCache = {}
-- -> { own = true | nil, sig, { name, v, txt }, ... } from low to high
function M.HelpMarks(kind)
  local gen = (M.db and M.RealmKey() or "") .. "/" .. (M._analysisGen or 0) .. "/" .. (M.GetScanDay and M.GetScanDay() or 0)
  local hit = markCache[kind]
  if hit and hit.gen == gen and not hit.waiting then return hit end
  local all, waiting = {}, nil
  local function add(name, v)
    if not name or name:sub(1, 1) == "#" then waiting = true; return end
    all[#all + 1] = { name = name, v = v }
  end
  if M.db and kind == "rating" then
    for k, s in pairs(M.TradeStats and M.TradeStats() or {}) do
      local r = M.Sellability(k)
      if r.rate then add(s.name or (s.id and M.ItemName(tostring(s.id))), r.rate) end
    end
  elseif M.db then
    for k, on in pairs(M.db.watch or {}) do
      local key = tostring(k)
      local series = on == true and M.GetSeries(key)
      local m = series and M.Metrics(series, key)
      if m and kind == "speed" and (m.avgQty or 0) > 0 then add(M.ItemName(key), m.avgQty)
      elseif m and kind == "signal" and m.fair and m.fair > 0 and m.delta and not M.NotListed(m) then add(M.ItemName(key), m.delta) end
    end
  end
  local out = { gen = gen, waiting = waiting }
  if #all >= 3 then
    out.own = true
    table.sort(all, function(a, b) if a.v ~= b.v then return a.v < b.v end return a.name < b.name end)
    -- both ends and an even pick between them
    local n = math.min(MOST, #all)
    for i = 1, n do out[i] = all[1 + math.floor((i - 1) * (#all - 1) / (n - 1) + 0.5)] end
  else
    for i, e in ipairs(SCALES[kind].example) do out[i] = { name = e[1], v = e[2] } end
  end
  local sig = {}
  for i, e in ipairs(out) do e.txt = markText(kind, e.v); sig[i] = e.name .. e.txt end
  out.sig = table.concat(sig, "/")
  markCache[kind] = out
  return out
end

local function renderScale(canvas, kind)
  ResetPools(canvas)
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  if W < 50 or H < 60 then return end
  local sc, kk = SCALES[kind], big()
  local left, right = 14, gut(116)                     -- the names hang to the right of their dots
  local pw = W - left - right
  if pw < 60 then return end
  local barY, barH = H - 41 * kk, 9
  local a, b = sc.lo, sc.hi
  if sc.log then a, b = math.log(a), math.log(b) end
  local function X(v)
    v = math.max(sc.lo, math.min(sc.hi, v))
    if sc.log then v = math.log(v) end
    return left + (v - a) / (b - a) * pw
  end
  for i, z in ipairs(sc.zones) do
    local x0, x1 = X(z[1]), X(z[2])
    local r, g, bl = TC(z[4])
    Box(canvas, x0 + (i > 1 and 1 or 0), barY, x1 - x0 - 1, barH, r, g, bl, 0.42)
    local s = Label(canvas, (x0 + x1) / 2, H - 7 * kk, z[3], "CENTER", r, g, bl)
    if (s:GetStringWidth() or 0) > x1 - x0 + 24 then s:Hide() end
  end
  for _, t in ipairs(sc.ticks) do
    local r, g, bl = TC(t[3] or "muted")
    local x = X(t[1])
    Seg(canvas, x, barY - 3, x, barY + barH + 4, 1, r, g, bl, 0.9)
    Label(canvas, x, barY + barH + 11 * kk, t[2], "CENTER", r, g, bl)
  end
  -- the items: a dot on the scale, the name on a flag below. From right to left
  -- each goes one lane below every name it would run into, so no line crosses one
  local marks = M.HelpMarks(kind)
  local laneY, laneH = barY - 14 * kk, 14 * kk
  local done, hp = {}, {}
  for i = #marks, 1, -1 do
    local e = marks[i]
    local x = X(e.v)
    local col = sc.zones[1][4]
    for _, z in ipairs(sc.zones) do if e.v >= z[1] then col = z[4] end end
    if kind == "signal" then col = M.DeltaColor(e.v) end
    local r, g, bl = TC(col)
    local s = Label(canvas, 0, 0, short(e.name, 22) .. "  " .. e.txt, "LEFT", TC("text"))
    local w, lane = s:GetStringWidth() or 0, 1
    for _, d in ipairs(done) do if d.x < x + w + 14 then lane = math.max(lane, d.lane + 1) end end
    local y = laneY - (lane - 1) * laneH
    s:ClearAllPoints()
    if y >= 5 then
      s:SetPoint("LEFT", canvas, "BOTTOMLEFT", x + 9, y)
      Seg(canvas, x, barY, x, y, 1, r, g, bl, 0.55)
      Seg(canvas, x, y, x + 6, y, 1, r, g, bl, 0.55)
      done[#done + 1] = { x = x, lane = lane }
    else s:Hide() end
    RoundDot(canvas, x, barY + barH / 2, 13, TC("bg0"))
    RoundDot(canvas, x, barY + barH / 2, 9, r, g, bl, 1, 1)
  end
end
function M.RenderHelpSignal(canvas) renderScale(canvas, "signal") end
function M.RenderHelpSpeed(canvas) renderScale(canvas, "speed") end
function M.RenderHelpRating(canvas) renderScale(canvas, "rating") end

-- --- the offer book: where would your auction stand ---------------------------
-- the example of the spread bars; units cheaper than an ask, counted level by level
local function ahead(flat, ask)
  local n = 0
  for i = 1, math.floor((#flat - 1) / 3) do
    if flat[i * 3 - 1] < ask then n = n + flat[i * 3] end
  end
  return n
end
-- -> example, { { ask, units ahead }, ... }: at Fair (when it is in the picture)
-- and at the price three quarters of the units stay under
function M.HelpBookExample()
  local e = M.HelpSpreadExample()
  local top = helpTop(e.q, e.low)
  local asks = {}
  if e.fair and e.fair > e.low and e.fair <= top then asks[1] = { ask = e.fair, n = ahead(e.flat, e.fair), fair = true } end
  local far = e.q[3]
  if not asks[1] or far > asks[1].ask * 1.02 then asks[#asks + 1] = { ask = far, n = ahead(e.flat, far) } end
  return e, asks
end
function M.RenderHelpBook(canvas)
  ResetPools(canvas)
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  if W < 50 or H < 60 then return end
  local e, asks = M.HelpBookExample()
  if not (M.BookRowNew and M.BookLadder) then return end
  local kk = big()
  local rowH, head = HB_ROW * kk, HB_HEAD * kk
  local w = math.floor(math.max(220, math.min(360, W - 80 - 270 * kk)))
  local gl = HelpBook(canvas, e, w, H, kk, true)
  local mr, mg, mb = TC("muted")
  local tx = w + 38
  Label(canvas, tx, H - 6 * kk, "YOUR AUCTION", "LEFT", mr, mg, mb)
  -- the height between the rows an ask falls between
  local function edge(ask)
    local k = 0
    for _, r in ipairs(gl) do if r.price < ask then k = k + 1 end end
    return H - head - k * rowH
  end
  local gr, gg, gb = TC("green")
  local L = { { y = H - head, s = "1 copper under " .. M.MoneyPlain(e.low) .. ":  nobody is cheaper", r = gr, g = gg, b = gb } }
  for _, a in ipairs(asks) do
    local r, g, b = TC(a.fair and "purple" or "text")
    L[#L + 1] = { y = edge(a.ask), s = (a.fair and "At Fair " or "At ") .. M.MoneyPlain(a.ask) .. ":  " .. a.n .. " units are cheaper", r = r, g = g, b = b }
  end
  for _, l in ipairs(L) do Seg(canvas, w + 6, l.y, tx - 14, l.y, 1, l.r, l.g, l.b, 0.6) end
  helpStack(canvas, tx, L, 8, H - head - 4, tx - 14)
end

-- --- a chart with everything on it, every line and dot named -------------------
-- lowest price per day (silver, false = no scan), units on offer
local LEGEND = { { 96, 420 }, { 99, 400 }, { 95, 460 }, { 92, 520 }, { 94, 480 }, { 90, 560 }, { 93, 500 }, { false, 0 }, { false, 0 },
  { 99, 430 }, { 103, 390 }, { 101, 410 }, { 106, 360 }, { 110, 330 }, { 107, 350 }, { 112, 310 }, { 116, 280 }, { 113, 300 },
  { 109, 340 }, { 111, 330 }, { 106, 390 }, { 104, 420 }, { 108, 370 }, { 112, 320 }, { 110, 340 }, { 114, 300 } }
local LEGEND_TRADES = { { 6, 90, "green", "Bought x40" }, { 17, 116, "red", "Sold x40" }, { 22, 119, "red", "Sold x20", true } }
function M.RenderHelpLegend(canvas)
  ResetPools(canvas)
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  if W < 50 or H < 60 then return end
  local kk, n = big(), #LEGEND
  local left, right, top, bottom = 10, gut(150), gut(12), gut(18)
  local pw, ph = W - left - right, H - top - bottom
  local lo, hi = 62, 124
  local today = M.DayOf(time())
  local function X(i) return left + (i - 1) / (n - 1) * pw end
  local function Y(s) return bottom + (s - lo) / (hi - lo) * ph end
  local hl = M.FairHalflife and M.FairHalflife() or 7
  local bars, price, fairPts, ma, craft, hp, qmax, gap = {}, {}, {}, {}, {}, {}, 0, false
  local seen = {}
  for i, d in ipairs(LEGEND) do
    if d[1] then
      seen[#seen + 1] = d[1]
      local ws, vs = 0, 0
      for j = math.max(1, i - 13), i do
        if LEGEND[j][1] then local w = 0.5 ^ ((i - j) / hl); ws = ws + w; vs = vs + w * LEGEND[j][1] end
      end
      local f, s, c = vs / ws, 0, 73 + 3 * math.sin(i / 5)
      local from = math.max(1, #seen - 7)
      for j = from, #seen do s = s + seen[j] end
      s = s / (#seen - from + 1)
      price[#price + 1] = { x = X(i), y = Y(d[1]), dash = gap }
      fairPts[#fairPts + 1] = { x = X(i), y = Y(f), dash = gap }
      if #seen >= 4 then ma[#ma + 1] = { x = X(i), y = Y(s), dash = gap } end
      craft[#craft + 1] = { x = X(i), y = Y(c), dash = gap }
      bars[#bars + 1] = { x = X(i), q = d[2] }
      qmax = math.max(qmax, d[2]); gap = false
      local reads = { { kind = "price", y = Y(d[1]), l1 = M.DayLabelW(today - (n - i)) .. "  \194\183  " .. M.MoneyPlain(d[1] * 100) },
        { kind = "fair", y = Y(f), l1 = "Fair  " .. M.MoneyPlain(f * 100) }, { kind = "craft", y = Y(c), l1 = "Crafted  " .. M.MoneyPlain(c * 100) } }
      if #seen >= 4 then reads[#reads + 1] = { kind = "ma", y = Y(s), l1 = "Floor MA  " .. M.MoneyPlain(s * 100) } end
      hp[#hp + 1] = { x = X(i), y = Y(d[1]), i = i, reads = reads }
    else gap = true end
  end
  for _, b in ipairs(bars) do b.q = b.q / qmax end
  for _, p in ipairs(hp) do
    local q = LEGEND[p.i][2]
    p.reads[#p.reads + 1] = { kind = "qty", y = bottom + ph * 0.24 * q / qmax, l1 = "Qty  " .. q }
  end
  VolumeBars(canvas, bars, bottom, ph * 0.6, math.max(1.5, math.min(10, pw / n)), 1)
  local tr, tg, tb = TC("teal")
  local pr, pg, pb = TC("purple")
  local br, bg, bb = TC("blue")
  local cr, cg, cb = TC("mint")
  local ar, ag, ab = TC("green")
  local nr, ng, nb = TC("neutral")
  local mr, mg, mb = TC("muted")
  DashSeg(canvas, left, Y(80), left + pw, Y(80), 1, ar, ag, ab, 0.8)
  SmoothLine(canvas, craft, 1.3, cr, cg, cb, 0.6, bottom, bottom + ph, 0.4)
  local trace = GlowWanted() and NewTrace() or nil
  SmoothLine(canvas, price, 1.6, tr, tg, tb, 1, bottom, bottom + ph, 0.5, trace)
  PriceGlow(canvas, trace, bottom, ph)
  SmoothLine(canvas, ma, 1.3, br, bg, bb, lineAlpha(0.7), bottom, bottom + ph, 0.5)
  SmoothLine(canvas, fairPts, 1.3, pr, pg, pb, lineAlpha(0.7), bottom, bottom + ph, 0.6)
  Label(canvas, (X(7) + X(10)) / 2, Y(101) + 9 * kk, "no scan", "CENTER", mr, mg, mb)
  -- your trades
  for _, t in ipairs(LEGEND_TRADES) do
    local x, y = X(t[1]), Y(t[2])
    TradeDot(canvas, x, y, 9, t[3], t[5], TRADE_ALPHA)
    for _, p in ipairs(hp) do
      if p.i == t[1] then
        p.reads[#p.reads + 1] = { kind = ((t[3] == "green") and "tbuy" or "tsell") .. (t[5] and "n" or ""), y = y,
          l1 = t[4] .. "  \194\183  " .. M.MoneyPlain(t[2] * 100) .. (t[5] and "  \194\183  Neutral AH" or "") }
      end
    end
  end
  Label(canvas, X(6), Y(90) - 13 * kk, "you bought", "CENTER", TC("green"))
  Label(canvas, X(17) - 9, Y(116) + 7 * kk, "you sold", "RIGHT", TC("red"))
  Label(canvas, X(22) + 10, Y(119) + 2, "neutral AH", "LEFT", nr, ng, nb)
  -- the lines, named at the right edge
  local sr, sg, sb = TC("sub")
  Dot(canvas, price[#price].x, price[#price].y, 4, tr, tg, tb)
  helpStack(canvas, left + pw + 20, {
    { y = price[#price].y, s = "Price, the cheapest unit", r = tr, g = tg, b = tb },
    { y = fairPts[#fairPts].y, s = "Fair", r = pr, g = pg, b = pb },
    { y = ma[#ma].y, s = "Floor MA, the average", r = br, g = bg, b = bb },
    { y = Y(80), s = "Your alert limit", r = ar, g = ag, b = ab },
    { y = craft[#craft].y, s = "Crafted, the cost to make", r = cr, g = cg, b = cb },
    { y = bottom + ph * 0.24 * bars[#bars].q / 2, s = "Bars: units on offer", r = sr, g = sg, b = sb },
  }, bottom - 6, H - 7 * kk, left + pw + 3)
  demoDates(canvas, n, X, bottom - 12, today)
  canvas._pts, canvas._plotBot, canvas._plotTop, canvas._plotRight = hp, bottom, bottom + ph, left + pw
  canvas._readTop = H - 2
  M.SetupHover(canvas)
end

-- --- the heat map: a week of 3-hour windows ------------------------------------
-- price in silver per window against a Fair of 1g; n = no scan
local HEAT_FAIR = 100
local HEAT = {
  { 97, 0, 95, 98, 101, 103, 106, 102 }, { 96, 0, 0, 96, 99, 104, 107, 103 }, { 98, 0, 94, 97, 0, 105, 108, 101 },
  { 95, 0, 93, 96, 100, 103, 105, 0 }, { 97, 0, 95, 0, 101, 102, 107, 104 }, { 99, 0, 94, 95, 98, 104, 109, 103 },
  { 96, 0, 92, 97, 100, 106, 0, 0 },
}
local function silver(v)
  v = math.floor(v + 0.5)
  return (v < 100) and (v .. "s") or string.format("%dg %02ds", math.floor(v / 100), v % 100)
end
function M.RenderHelpHeat(canvas)
  ResetPools(canvas)
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  if W < 50 or H < 90 or not M.HeatFill then return end
  local kk = big()
  local nr, nc = #HEAT, #HEAT[1]
  local x0, x1 = gut(52), math.floor(W * 0.60)
  local cw = (x1 - x0) / nc
  local top, gapY = gut(20), 6
  local rh = (H - top - gapY - 2) / (nr + 1)
  local mr, mg, mb = TC("muted")
  local sr, sg, sb = TC("sub")
  local tr, tg, tb = TC("text")
  local br, bg, bb = TC("borderlt")
  local function cell(x, y, w, h, kind, s)
    if kind == "price" then
      local r, g, b = M.HeatFill(math.max(-1, math.min(1, s / 0.08)))
      Box(canvas, x + 1, y + 1, w - 2, h - 2, r, g, b, 1)
    elseif kind == "hatch" then
      local k = h - 4
      for d = 3, w - k - 3, 7 do Seg(canvas, x + d, y + 2, x + d + k, y + 2 + k, 1, br, bg, bb, 0.7, true) end
    else Frame4(canvas, x + 2, y + 2, w - 4, h - 4, br, bg, bb, 0.9) end
  end
  local today = M.DayOf(time())
  local sum, cnt = {}, {}
  for c = 1, nc do
    local s = Label(canvas, x0 + (c - 0.5) * cw, H - 7 * kk, string.format("%02d\226\128\147%02d", (c - 1) * 3, c * 3), "CENTER", mr, mg, mb)
    if (s:GetStringWidth() or 0) > cw - 2 then s:SetText(string.format("%02d", (c - 1) * 3)) end
    for r = 1, nr do
      local v = HEAT[r][c]
      if v > 0 then sum[c] = (sum[c] or 0) + v; cnt[c] = (cnt[c] or 0) + 1 end
    end
  end
  local best, worst
  for c = 1, nc do
    if cnt[c] and cnt[c] >= 3 then
      if not best or sum[c] / cnt[c] < sum[best] / cnt[best] then best = c end
      if not worst or sum[c] / cnt[c] > sum[worst] / cnt[worst] then worst = c end
    end
  end
  for r = 1, nr + 1 do
    local avg = r > nr
    local y = H - top - r * rh - (avg and gapY or 0)
    Label(canvas, x0 - 8, y + rh / 2, avg and "7 days" or ((r == nr) and "Today" or M.DayLabel(today - (nr - r))), "RIGHT",
      TC(avg and "text" or "muted"))
    for c = 1, nc do
      local v = avg and (cnt[c] and sum[c] / cnt[c] or 0) or HEAT[r][c]
      local x = x0 + (c - 1) * cw
      if v > 0 then
        cell(x, y, cw, rh, "price", v / HEAT_FAIR - 1)
        local word = avg and ((c == best) and "buy" or ((c == worst) and "sell")) or nil
        local s = Label(canvas, x + cw / 2, y + rh / 2, word or silver(v), "CENTER", tr, tg, tb)
        if word then s:SetTextColor(TC((c == best) and "green" or "red")) end
        if not word and ((s:GetStringWidth() or 0) > cw - 4 or rh < 11 * kk) then s:Hide() end
      else cell(x, y, cw, rh, cnt[c] and "hatch" or "never") end
    end
  end
  -- how to read a cell
  local kx, ky, sw = x1 + 26, H - top - rh / 2, 26
  local step = math.max(16 * kk, math.min(24, (H - top - rh) / 6))
  local keys = {
    { "price", -0.08, "cheaper than Fair, full green from 8%" }, { "price", 0.08, "more expensive than Fair, full red from 8%" },
    { "price", 0, "close to Fair" }, { "hatch", nil, "no scan in these three hours" }, { "never", nil, "never scanned at this time" } }
  Label(canvas, kx, H - 7 * kk, "One cell: three hours of one day", "LEFT", mr, mg, mb)
  for i, k in ipairs(keys) do
    local y = ky - (i - 1) * step
    if y > 14 then
      cell(kx, y - 7, sw, 14, k[1], k[2])
      Label(canvas, kx + sw + 8, y, k[3], "LEFT", sr, sg, sb)
    end
  end
  Seg(canvas, x1 + 4, rh / 2 + 2, kx - 4, rh / 2 + 2, 1, sr, sg, sb, 0.5)
  Label(canvas, kx, rh / 2 + 2, "on average: best time to buy and to sell", "LEFT", tr, tg, tb)
end

-- --- what one item adds to your net worth ---------------------------------------
-- a trade good with a Fair of 10g; chance = Wealth.lua AUCTION_FACTOR.Crafting,
-- from 5g a unit on x 0.85
local WORTH_FAIR, WORTH_CHANCE = 10, 0.90 * 0.85
function M.HelpWorthRows()
  local function listed(ask) return math.max(ask * WORTH_CHANCE, WORTH_FAIR) end
  return {
    { "In bags, bank or mail", WORTH_FAIR, "Fair", "teal" },
    { "Listed for 10g", listed(10), "never less than in the bags", "purple", 10 },
    { "Listed for 16g", listed(16), string.format("the ask x its chance to sell, %.0f%%", WORTH_CHANCE * 100), "purple", 16 },
    { "Sold for 10g, mail closed", 9.5, "the price after the 5% cut", "green" },
    { "Also sold by a vendor", 1.2, "what a vendor pays you", "sub" },
    { "Soulbound", 0, "not at all", "sub" },
  }, WORTH_CHANCE
end
function M.RenderHelpWorth(canvas)
  ResetPools(canvas)
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  if W < 50 or H < 60 then return end
  local kk = big()
  local rows = M.HelpWorthRows()
  local top = gut(22)
  local rh = (H - top - 2) / #rows
  local x0 = gut(158)
  local x1 = x0 + math.max(40, math.floor((W - x0) * 0.40))
  local tx = x1 + gut(62)
  local mr, mg, mb = TC("muted")
  local sr, sg, sb = TC("sub")
  local function X(g) return x0 + g / 16 * (x1 - x0) end
  Label(canvas, 0, H - 7 * kk, "The same item", "LEFT", mr, mg, mb)
  local pr, pg, pb = TC("purple")
  Label(canvas, X(WORTH_FAIR), H - 7 * kk, "Fair 10g", "CENTER", pr, pg, pb)
  Label(canvas, tx, H - 7 * kk, "It counts at", "LEFT", mr, mg, mb)
  for i, r in ipairs(rows) do
    local y = H - top - (i - 0.5) * rh
    local h = math.min(10, rh - 4)
    local cr, cg, cb = TC(r[4])
    Label(canvas, 0, y, r[1], "LEFT", TC("text"))
    if r[5] then Box(canvas, x0, y - h / 2, X(r[5]) - x0, h, sr, sg, sb, 0.14) end       -- the ask, faint
    if r[2] > 0 then Box(canvas, x0, y - h / 2, X(r[2]) - x0, h, cr, cg, cb, 0.7, 1) end
    Label(canvas, tx - 10, y, (r[2] > 0) and M.MoneyPlain(r[2] * 10000) or "0", "RIGHT", TC("text"))
    Label(canvas, tx, y, r[3], "LEFT", sr, sg, sb)
  end
  DashSeg(canvas, X(WORTH_FAIR), 2, X(WORTH_FAIR), H - top + 2, 1, pr, pg, pb, 0.6)
end

-- --- the item tooltip, line by line ----------------------------------------------
-- the item of the Charts tab or the first of the scale above; else an example
function M.HelpTipExample()
  local key = M.db and M.chartKey and tostring(M.chartKey) or nil
  local function read(k)
    local series = k and M.GetSeries(k)
    local m = series and M.Metrics(series, k)
    local name = m and M.ItemName(k)
    if m and m.fair and m.fair > 0 and m.odds and not M.NotListed(m) and name:sub(1, 1) ~= "#" then
      return { own = true, key = k, name = name, cur = m.cur, fair = m.fair, delta = m.delta, odds = m.odds, atFair = m.oddsAtFair,
        quick = m.quick, liq = m.liqLabel, speed = m.speed, avg = m.avgQty, qty = m.liveQty or (series[m.lastDay] and series[m.lastDay].qty) or 0 }
    end
  end
  local e = read(key)
  if not e and M.db then
    local ks = {}
    for k, on in pairs(M.db.watch or {}) do if on == true then ks[#ks + 1] = tostring(k) end end
    table.sort(ks)
    for _, k in ipairs(ks) do e = read(k); if e then break end end
  end
  return e or { name = "Example item", cur = 8200, fair = 9900, delta = 8200 / 9900 - 1, odds = 0.71, atFair = 0.5,
    quick = 8036, liq = "Fast", speed = 24, avg = 1040, qty = 1190 }
end
function M.RenderHelpTip(canvas)
  ResetPools(canvas)
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  if W < 50 or H < 60 then return end
  local e, kk = M.HelpTipExample(), big()
  local pick = M.C.PICK_DELTA or 0.15
  local side = (e.delta >= pick) and "above fair" or ((e.delta <= -pick) and "below fair" or "~ fair")
  local col = M.DeltaColor(e.delta)
  local oc = (e.odds >= 0.60) and "green" or ((e.odds < 0.35) and "red" or "sub")
  local rows = {
    { short(e.name, 34), nil, nil, "text" },
    { "Midas", string.format("%+.0f%% %s", e.delta * 100, side), "the signal: Current against Fair", "accent", col },
    { "Current  " .. M.MoneyPlain(e.cur), string.format("Fair (~%.0f%%)  %s", (e.atFair or 0.5) * 100, M.MoneyPlain(e.fair)),
      "cheapest unit, and Fair with its sell odds", col, "sub" },
    { "Sells  " .. (e.speed and (M.PerDay(e.speed) .. " \194\183 ") or "") .. (e.liq or ""), "Quick-sell  " .. M.MoneyPlain(e.quick),
      e.speed and "what you sold a day, and how busy the market is" or "how busy the market is, and the price for gold now", "sub", "sub" },
    { "In AH now:  " .. math.floor(e.qty), "Avg in AH:  " .. math.floor(e.avg + 0.5), "units on offer, today and on average", "sub", "sub" },
    { string.format("Sell odds at current price  ~%.0f%%", e.odds * 100), nil, "the chance that one 48-hour auction sells", oc },
  }
  local w = math.min(math.floor(W * 0.52), gut(330))
  local pad = 9
  local rh = (H - 2 - 2 * pad) / #rows
  local r0, g0, b0 = TC("bg0")
  local br, bg, bb = TC("borderlt")
  Box(canvas, 0, 1, w, H - 2, r0, g0, b0, 1, -1)
  Frame4(canvas, 0, 1, w, H - 2, br, bg, bb, 0.9)
  local mr, mg, mb = TC("muted")
  for i, r in ipairs(rows) do
    local y = H - 1 - pad - (i - 0.5) * rh
    Label(canvas, pad, y, r[1], "LEFT", TC(r[4]))
    if r[2] then Label(canvas, w - pad, y, r[2], "RIGHT", TC(r[5])) end
    if r[3] then
      Seg(canvas, w + 4, y, w + 18, y, 1, mr, mg, mb, 0.6)
      Label(canvas, w + 23, y, r[3], "LEFT", TC("sub"))
    end
  end
end

-- what a picture depends on besides its size and the text size (Help.lua s.renderDemo)
local KEYS = {
  signal = function() return M.HelpMarks("signal").sig end,
  speed = function() return M.HelpMarks("speed").sig end,
  rating = function() return M.HelpMarks("rating").sig end,
  tip = function()
    local e = M.HelpTipExample()
    return table.concat({ e.name, e.cur, e.fair, e.odds, e.qty, e.avg, e.speed or "", e.quick }, "/")
  end,
}
local function barKey() local e = M.HelpSpreadExample(); return (e.id or 0) .. "/" .. (e.ts or 0) .. "/" .. (e.fair or 0) end
local function dayKey() return M.DayOf(time()) end
KEYS.spread, KEYS.book = barKey, barKey
KEYS.month, KEYS.fair, KEYS.legend, KEYS.heat = dayKey, dayKey, dayKey, dayKey
function M.HelpDemoKey(demo) return KEYS[demo] and KEYS[demo]() or "" end
end

-- ===== "Why these numbers?" charts: the Help examples with REAL item data ===
function M.RenderWhyFair(canvas, key)
  ResetPools(canvas)
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  if W < 50 then return end
  local series = key and M.GetSeries(key)
  local m = series and M.Metrics(series, key)
  if not (series and m and m.base and m.base > 0) then
    Label(canvas, W / 2, H / 2, "no price data", "CENTER", TC("muted"))
    return
  end
  local left, right, top, bottom = gut(46), 10, 16, gut(20)
  local pw, ph = W - left - right, H - top - bottom
  local arr = {}
  for day, v in pairs(series) do if v.low then arr[#arr + 1] = { day = day, low = v.low } end end
  table.sort(arr, function(x, y) return x.day < y.day end)
  local n = #arr
  local from = math.max(1, n - 20)
  -- the base window exactly as DemandBase trims it: a day above the window
  -- median x FAIR_TRIM carried no demand, a one-scan dip below median /
  -- FAIR_TRIM that the market already left again is dropped too
  -- (shifted: days above the upper cap that stay in the base, because the
  -- price held there for FAIR_SHIFT_DAYS scan days - a new level, no spike;
  -- the run's days off that level stay trimmed dots)
  local dw, hiCap, loCap = M.DemandWindow(series, m.lastDay or arr[n].day)
  local trimDay, shifted = {}, 0
  if dw then
    for _, e in ipairs(dw) do
      if not e.keep then trimDay[e.day] = true end
      if e.shift then shifted = shifted + 1 end
    end
  end
  local lo, hi = math.huge, 0
  for i = from, n do
    local l = arr[i].low
    if not trimDay[arr[i].day] then
      if l < lo then lo = l end
      if l > hi then hi = l end
    end
  end
  if lo == math.huge then lo = m.base end
  lo = math.min(lo, m.base, m.fair) * 0.92
  hi = math.max(hi, m.base, m.fair) * 1.08
  if hi <= lo then hi = lo + 1 end
  local function X(i) return left + (i - from) / math.max(1, n - from) * pw end
  local function Y(v)
    local y = bottom + (v - lo) / (hi - lo) * ph
    if y > bottom + ph then y = bottom + ph elseif y < bottom then y = bottom end
    return y
  end
  local tr, tg, tb = TC("teal")
  local ar, ag, ab = TC("blue")   -- trimmed days: cool blue (gold = prices, red = sells)
  local rr, rg, rb = TC("red")
  -- your sells per day: they are what the lift/cap is measured against
  local sellAgg = {}
  do
    local id = (M.BaseID and M.BaseID(key)) or tonumber(key)
    if id and M.db and M.db.trade and M.db.trade.log then
      local realm = M.RealmKey()
      for _, e in ipairs(M.db.trade.log) do
        if e.id == id and e.realm == realm and e.kind == "sold"
           and (e.gross or 0) > 0 and e.day then
          local t2 = sellAgg[e.day]
          if not t2 then t2 = { qty = 0, cost = 0 }; sellAgg[e.day] = t2 end
          local cnt = (e.count and e.count > 0) and e.count or 1
          t2.qty = t2.qty + cnt
          t2.cost = t2.cost + e.gross
        end
      end
    end
  end
  local kept, trimmed = {}, 0
  local hpts = {}
  for i = from, n do
    local e = arr[i]
    local reads
    if trimDay[e.day] then
      trimmed = trimmed + 1
      -- spikes pin to the top edge, dips to the bottom edge
      local ty = (e.low > hiCap) and (bottom + ph - 2) or (bottom + 2)
      RoundDot(canvas, X(i), ty, 6, ar, ag, ab, 0.9)
      reads = { { kind = "ma", y = ty,
        l1 = M.DayLabel(e.day) .. "  trimmed  \194\183  " .. M.MoneyPlain(e.low) } }
    else
      kept[#kept + 1] = { x = X(i), y = Y(e.low) }
      reads = { { kind = "price", y = Y(e.low),
        l1 = M.DayLabel(e.day) .. "  \194\183  " .. M.MoneyPlain(e.low) } }
    end
    local sa = sellAgg[e.day]
    if sa and sa.qty > 0 then
      local u = sa.cost / sa.qty
      RoundDot(canvas, X(i), Y(u), 6, rr, rg, rb, 0.85)
      reads[#reads + 1] = { kind = "tsell", y = Y(u),
        l1 = string.format("Sold x%d  \194\183  %s", sa.qty, M.MoneyPlain(u)) }
    end
    hpts[#hpts + 1] = { x = X(i), y = reads[1].y, day = e.day, reads = reads }
  end
  if #kept >= 2 then SmoothLine(canvas, kept, 1.5, tr, tg, tb, 1, bottom, bottom + ph, 0.5) end
  -- the trim caps: a day outside them is a blue dot instead of the line
  if hiCap then
    for _, c in ipairs({ hiCap, loCap }) do
      if c > lo and c < hi then DashSeg(canvas, left, Y(c), left + pw, Y(c), 1, ar, ag, ab, 0.45) end
    end
  end
  if shifted > 0 then
    -- the kept days lie above the upper cap line: say why they are no dots
    Label(canvas, left + pw - 2, bottom + ph - 2,
      string.format("%s%d day(s) above %s kept \226\128\148 new level",
        trimmed > 0 and (trimmed .. " trimmed  \194\183  ") or "", shifted, M.MoneyPlain(hiCap)),
      "RIGHT", ar, ag, ab)
  elseif trimmed > 0 then
    Label(canvas, left + pw - 2, bottom + ph - 2,
      string.format("%d day(s) trimmed \226\128\148 outside %s \226\128\147 %s", trimmed,
        M.MoneyPlain(loCap), M.MoneyPlain(hiCap)), "RIGHT", ar, ag, ab)
  end
  local mr, mg, mb = TC("muted")
  DashSeg(canvas, left, Y(m.base), left + pw, Y(m.base), 1, mr, mg, mb, 0.7)
  Label(canvas, left + 2, Y(m.base) - 7, "base " .. M.MoneyPlain(m.base), "LEFT", mr, mg, mb)
  local pr, pg, pb = TC("purple")
  DashSeg(canvas, left, Y(m.fair), left + pw, Y(m.fair), 1, pr, pg, pb, 0.9)
  Label(canvas, left + 2, Y(m.fair) + 8, "Fair " .. M.MoneyPlain(m.fair), "LEFT", pr, pg, pb)
  Label(canvas, left - 4, Y(lo), M.MoneyPlain(lo), "RIGHT", mr, mg, mb)
  Label(canvas, left - 4, Y(hi), M.MoneyPlain(hi), "RIGHT", mr, mg, mb)
  Label(canvas, left, bottom - 10, "this item's daily lows \194\183 last " .. (n - from + 1) .. " scan days", "LEFT", mr, mg, mb)
  -- legend row along the top edge, holding-chart style
  local ly = bottom + ph + 5
  local lx = left + 2
  Dot(canvas, lx, ly, 5, tr, tg, tb)
  local f1 = Label(canvas, lx + 6, ly, "daily low", "LEFT", TC("sub"))
  lx = lx + 12 + (f1:GetStringWidth() or 44)
  RoundDot(canvas, lx, ly, 6, ar, ag, ab)
  local f2 = Label(canvas, lx + 6, ly, "trimmed", "LEFT", TC("sub"))
  lx = lx + 12 + (f2:GetStringWidth() or 40)
  DashSeg(canvas, lx - 4, ly, lx + 8, ly, 1.5, mr, mg, mb, 0.9)
  local f3 = Label(canvas, lx + 12, ly, "base", "LEFT", TC("sub"))
  lx = lx + 18 + (f3:GetStringWidth() or 26)
  DashSeg(canvas, lx - 4, ly, lx + 8, ly, 1.5, pr, pg, pb, 1)
  local f4 = Label(canvas, lx + 12, ly, "Fair", "LEFT", TC("sub"))
  lx = lx + 18 + (f4:GetStringWidth() or 24)
  RoundDot(canvas, lx, ly, 6, rr, rg, rb)
  Label(canvas, lx + 6, ly, "your sells", "LEFT", TC("sub"))
  -- full native hover: crosshair + per-day value read-outs
  canvas._pts, canvas._plotBot, canvas._plotTop, canvas._plotRight = hpts, bottom, bottom + ph, left + pw
  M.SetupHover(canvas)
end

function M.RenderWhyOdds(canvas, key)
  ResetPools(canvas)
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  if W < 50 then return end
  local series = key and M.GetSeries(key)
  local m = series and M.Metrics(series, key)
  if not (m and m.fair and m.fair > 0 and m.oddsAtFair and m.oddsAtFair > 0 and m.oddsAtFair < 1) then
    Label(canvas, W / 2, H / 2 + 6, "not enough of your own sold/expired", "CENTER", TC("muted"))
    Label(canvas, W / 2, H / 2 - 6, "outcomes to estimate odds yet", "CENTER", TC("muted"))
    return
  end
  local left, right, top, bottom = gut(46), 10, 14, gut(32)
  local pw, ph = W - left - right, H - top - bottom
  -- the EXACT model curve: logit(odds) is linear in ln(price) with slope
  -- -FAIR_SLOPE, anchored at (fair, oddsAtFair) -- identical to Metrics' oddsAt
  local slope = M.C.FAIR_SLOPE or 3
  local l0 = math.log(m.oddsAtFair / (1 - m.oddsAtFair))
  local function odds(p)
    local z = l0 + slope * math.log(m.fair / p)
    if z > 30 then return 1 elseif z < -30 then return 0 end
    return 1 / (1 + math.exp(-z))
  end
  local cur = (m.cur and m.cur > 0) and m.cur or m.fair
  local pLo = math.min(m.fair * 0.75, cur * 0.9)
  local pHi = math.max(m.fair * 2.2, cur * 1.25)
  local lnLo, lnHi = math.log(pLo), math.log(pHi)
  local function X(p) return left + (math.log(p) - lnLo) / (lnHi - lnLo) * pw end
  local function Y(o) return bottom + o * ph end
  local tr, tg, tb = TC("teal")
  local rr, rg, rb = TC("red")
  -- your sells, bucketed onto the nearest curve sample (dots + hover)
  local sellB = {}
  do
    local id = (M.BaseID and M.BaseID(key)) or tonumber(key)
    if id and M.db and M.db.trade and M.db.trade.log then
      local realm = M.RealmKey()
      for _, e in ipairs(M.db.trade.log) do
        if e.id == id and e.realm == realm and e.kind == "sold" and (e.gross or 0) > 0 then
          local cnt = (e.count and e.count > 0) and e.count or 1
          local u = e.gross / cnt
          if u >= pLo and u <= pHi then
            local bi = math.floor((math.log(u) - lnLo) / (lnHi - lnLo) * 40 + 0.5)
            local b2 = sellB[bi]
            if not b2 then b2 = { qty = 0, cost = 0 }; sellB[bi] = b2 end
            b2.qty = b2.qty + cnt
            b2.cost = b2.cost + e.gross
          end
        end
      end
    end
  end
  local curve, hpts = {}, {}
  for i = 0, 40 do
    local p = math.exp(lnLo + (lnHi - lnLo) * i / 40)
    local o = odds(p)
    curve[#curve + 1] = { x = X(p), y = Y(o) }
    local reads = { { kind = "price", y = Y(o), l1 = "ask " .. M.MoneyPlain(p),
      l2 = string.format("~%.0f%% \194\183 one 48h auction", o * 100) } }
    local b2 = sellB[i]
    if b2 and b2.qty > 0 then
      local u = b2.cost / b2.qty
      RoundDot(canvas, X(u), Y(odds(u)), 5, rr, rg, rb, 0.8)
      reads[#reads + 1] = { kind = "tsell", y = Y(odds(u)),
        l1 = string.format("your sales x%d  \194\183  %s", b2.qty, M.MoneyPlain(u)) }
    end
    hpts[#hpts + 1] = { x = X(p), y = Y(o), reads = reads }
  end
  SmoothLine(canvas, curve, 1.6, tr, tg, tb, 1, bottom, bottom + ph, 0.5)
  local mr, mg, mb = TC("muted")
  DashSeg(canvas, left, Y(0.5), left + pw, Y(0.5), 1, mr, mg, mb, 0.6)
  Label(canvas, left - 4, Y(1), "100%", "RIGHT", mr, mg, mb)
  Label(canvas, left - 4, Y(0.5), "50%", "RIGHT", mr, mg, mb)
  Label(canvas, left - 4, Y(0), "0%", "RIGHT", mr, mg, mb)
  local gr, gg, gb = TC("green")
  RoundDot(canvas, X(m.fair), Y(odds(m.fair)), 8, gr, gg, gb)
  Label(canvas, X(m.fair) + 6, Y(odds(m.fair)) + 9,
    string.format("Fair %s \194\183 ~%.0f%%", M.MoneyPlain(m.fair), odds(m.fair) * 100), "LEFT", gr, gg, gb)
  local cr, cg, cb = TC(M.DeltaColor(m.delta))
  local curOdds = m.odds or odds(cur)
  RoundDot(canvas, X(cur), Y(odds(cur)), 8, cr, cg, cb)
  local anch = (X(cur) > left + pw * 0.6) and "RIGHT" or "LEFT"
  Label(canvas, X(cur) + ((anch == "LEFT") and 6 or -6), Y(odds(cur)) - 9,
    string.format("current %s (%+.0f%%) \194\183 ~%.0f%%", M.MoneyPlain(cur), m.delta * 100, curOdds * 100), anch, cr, cg, cb)
  local kk = math.max(1, labelScale())
  local tickY, titleY = bottom - 9 * kk, bottom - 20 * kk - (kk > 1 and 2 or 0)
  Label(canvas, left, tickY, M.MoneyPlain(pLo), "LEFT", mr, mg, mb)
  Label(canvas, left + pw, tickY, M.MoneyPlain(pHi), "RIGHT", mr, mg, mb)
  Label(canvas, left + pw / 2, titleY, "your asking price (not time)", "CENTER", mr, mg, mb)
  -- legend row along the top edge
  local ly = bottom + ph + 4
  local lx = left + 2
  Dot(canvas, lx, ly, 5, tr, tg, tb)
  local f1 = Label(canvas, lx + 6, ly, "chance ONE 48h auction sells", "LEFT", TC("sub"))
  lx = lx + 12 + (f1:GetStringWidth() or 150)
  RoundDot(canvas, lx, ly, 6, rr, rg, rb)
  Label(canvas, lx + 6, ly, "your sells (unit price)", "LEFT", TC("sub"))
  -- full native hover along the curve
  canvas._pts, canvas._plotBot, canvas._plotTop, canvas._plotRight = hpts, bottom, bottom + ph, left + pw
  M.SetupHover(canvas)
end

-- ===== Start-page net-worth sparkline =======================================
-- Tiny, label-free trend of the daily net-worth snapshots (last ~45) in the
-- brand gold with a soft area fill. The dashboard sets canvas._compact, so the
-- hover shows one small "date - total" box above the plot.
function M.RenderWorthSpark(canvas)
  ResetPools(canvas)
  local hist = M.NWHist()
  local all = {}
  if hist then
    for day, s in pairs(hist) do
      if type(s) == "table" and s.t then all[#all + 1] = { day = day, v = s.t } end
    end
  end
  table.sort(all, function(a, b) return a.day < b.day end)
  -- the preview timeframe (Settings) trims by days; "All" keeps the classic
  -- last-45-snapshots cap so the sparkline stays a short readable trend
  local arr = all
  local days = M.PreviewRangeDays and M.PreviewRangeDays()
  if days and #all > 0 then
    arr = {}
    local cutoff = all[#all].day - days + 1
    for i = 1, #all do if all[i].day >= cutoff then arr[#arr + 1] = all[i] end end
  elseif #all > 45 then
    arr = {}
    for i = #all - 44, #all do arr[#arr + 1] = all[i] end
  end
  local n = #arr
  canvas._d0, canvas._d1 = nil, nil
  local W, H = canvas:GetWidth(), canvas:GetHeight()
  if W < 10 or H < 10 then return end
  if n == 0 then
    Label(canvas, W / 2, H / 2, "a snapshot is saved every day", "CENTER", TC("muted"))
    canvas._pts = nil
    return
  end
  if n == 1 then
    Label(canvas, W / 2, H / 2, M.DayLabel(arr[1].day) .. "  \194\183  " .. M.MoneyPlain(arr[1].v), "CENTER", TC("sub"))
    canvas._pts = nil
    return
  end
  local vmin, vmax = math.huge, -math.huge
  for i = 1, n do
    if arr[i].v < vmin then vmin = arr[i].v end
    if arr[i].v > vmax then vmax = arr[i].v end
  end
  vmin, vmax = minSpan(vmin, vmax, 1)
  local pad = (vmax - vmin) * 0.15
  vmin = math.max(0, vmin - pad); vmax = vmax + pad
  local left, right, top, bottom = 4, 4, 10, 6
  local pw, ph = W - left - right, H - top - bottom
  local d0, d1 = arr[1].day, arr[n].day
  canvas._d0, canvas._d1 = d0, d1       -- the Start hero labels the span
  local span = math.max(1, d1 - d0)
  local ar, ag, ab = TC("accent")
  local pts, hpts = {}, {}
  for i = 1, n do
    local x = left + (arr[i].day - d0) / span * pw
    local y = bottom + (arr[i].v - vmin) / (vmax - vmin) * ph
    pts[#pts + 1] = { x = x, y = y }
    hpts[#hpts + 1] = { x = x, y = y, day = arr[i].day,
      reads = { { kind = "price", y = y, l1 = M.DayLabel(arr[i].day) .. "  \194\183  " .. M.MoneyPlain(arr[i].v) } } }
    local t = GetTex(canvas, "BACKGROUND")
    t:SetTexture(WHITE); t:SetVertexColor(ar, ag, ab, 0.07)
    -- column width capped + clamped into the plot: with a young history the
    -- old pw/n columns grew card-wide and bled into the neighbour card
    local bw = math.max(1, math.min(18, pw / n - 1))
    local bx = x - bw / 2
    if bx < left then bx = left elseif bx + bw > left + pw then bx = left + pw - bw end
    t:SetSize(bw, math.max(1, y - bottom))
    t:ClearAllPoints(); t:SetPoint("BOTTOMLEFT", canvas, "BOTTOMLEFT", bx, bottom)
  end
  SmoothLine(canvas, pts, 2, ar, ag, ab, 0.95, bottom, bottom + ph)
  RoundDot(canvas, pts[n].x, pts[n].y, 5, ar, ag, ab, 1)
  canvas._pts = hpts
  canvas._plotBot, canvas._plotTop, canvas._plotRight = bottom, bottom + ph, left + pw
  M.SetupHover(canvas)
end
