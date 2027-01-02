-- Midas Market map - Page
-- Author: Rebo
--
-- Draws the map: on the module's tab with its switches, a line about the item
-- under the mouse and the color scale, and as a tile on the Start page. The
-- items come ready from Map.lua; drawing never asks for prices.
local _, S = ...
local L = S.Logic
local P = {}
S.Page = P

local floor, max, min = math.floor, math.max, math.min

local PAD, GAP = 8, 8
local BAR_H = 24
local DOT = "  \194\183  "
local ELLIPSIS = "\226\128\166"
local MARK = { on = "\226\128\186", back = "\226\128\185" }
local ROOM_TAB, ROOM_TILE = 430, 520     -- pixels one tile needs at least
local MOST, MOST_ZOOM = 40, 150          -- tiles per group
local MODE_TEXT = { d1 = "price, 1 day", d7 = "price, 7 days", fair = "price vs Fair" }

local function core() return S.core end

-- ===== small helpers ==========================================================
local function lineH(fs)
  local _, size = fs:GetFont()
  return floor((tonumber(size) or 11) * 1.25 + 0.5)
end

local function width(fs)
  local w = fs:GetStringWidth()
  return type(w) == "number" and w or 0
end

-- a text that does not fit its room ends in an ellipsis
local function fitText(fs, text, w)
  fs:SetText(text)
  if width(fs) <= w then return end
  local chars = {}
  for ch in text:gmatch("[%z\1-\127\192-\255][\128-\191]*") do chars[#chars + 1] = ch end
  for n = #chars - 1, 1, -1 do
    chars[n + 1] = nil
    fs:SetText((table.concat(chars):gsub("%s+$", "")) .. ELLIPSIS)
    if width(fs) <= w then return end
  end
end

local function age(ts)
  local s = ts and max(0, time() - ts)
  if not s then return nil end
  if s < 90 then return "just now" end
  if s < 5400 then return floor(s / 60 + 0.5) .. " min ago" end
  if s < 129600 then return floor(s / 3600 + 0.5) .. " h ago" end
  return floor(s / 86400 + 0.5) .. " days ago"
end

-- the color of a change: the card's own tone, mixed step by step with Midas'
-- green (cheaper) or red (more expensive), dark enough for white text on it
-- the neutral ground of the tiles: the same in every theme of Midas, so a change
-- keeps its color whatever theme is on
local BASE1, BASE2 = { 0.096, 0.084, 0.061 }, { 0.126, 0.110, 0.078 }
local function mix(colors, v, mode)
  local k, cheap = L.Step(v, mode)
  if not k then return BASE1[1], BASE1[2], BASE1[3] end
  local a, b = BASE2, cheap and colors.green or colors.red
  local dim = cheap and 0.64 or 0.72
  local r = {}
  for i = 1, 3 do
    local base = a[i] * 1.3
    r[i] = base + (b[i] * dim - base) * k
  end
  return r[1], r[2], r[3]
end

-- ===== item clicks: as everywhere in Midas ====================================
local function cellClick(self, mouse)
  local kit, it = self.view.kit, self.it
  if not it or core().modClick(it.id) then return end
  if mouse == "RightButton" then kit.ItemMenu(it.id) else kit.OpenChart(it.id) end
end

local function cellEnter(self)
  local it = self.it
  if not it then return end
  self.view.kit.ShowItemTip(self, it.id)
  if self.view.onHover then self.view.onHover(it) end
end

local function cellLeave(self)
  self.view.kit.HideTip()
  if self.view.onHover then self.view.onHover(nil) end
end

-- ===== one map in a frame =====================================================
-- the texts of a tile by its size: name, change
local FONTS = {
  big = { "body", "h1" }, mid = { "small", "body" }, tiny = { "tiny", "tiny" },
}

local function newView(root, kit)
  return { root = root, kit = kit, cells = {}, heads = {} }
end

local function cell(view, i)
  local c = view.cells[i]
  if c then return c end
  c = CreateFrame("Button", nil, view.root)
  c.view = view
  c:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  c.bg = c:CreateTexture(nil, "BACKGROUND")
  c.bg:SetAllPoints()
  local hl = c:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.14)
  c.edge = c:CreateTexture(nil, "BORDER")
  c.icon = c:CreateTexture(nil, "ARTWORK")
  c.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  c.icon:SetPoint("TOPLEFT", c.edge, "TOPLEFT", 1, -1)
  c.icon:SetPoint("BOTTOMRIGHT", c.edge, "BOTTOMRIGHT", -1, 1)
  c.fs = {}
  c:SetScript("OnEnter", cellEnter)
  c:SetScript("OnLeave", cellLeave)
  c:SetScript("OnClick", cellClick)
  view.cells[i] = c
  return c
end

local function cellText(c, size, which)
  local key = size .. which
  local fs = c.fs[key]
  if not fs then
    fs = c.view.kit.Text(c, FONTS[size][which], "text", which == 2 and "semi" or "regular")
    fs:SetWordWrap(false)
    fs:SetJustifyH("CENTER")
    c.fs[key] = fs
  end
  return fs
end

local function paintCell(view, c, d, colors, mode)
  local it, w, h = d.it, d.w, d.h
  c.it = it
  c:ClearAllPoints()
  c:SetPoint("TOPLEFT", view.root, "TOPLEFT", view.x + d.x, -(view.y + d.y))
  c:SetSize(w, h)
  local v = L.Change(it, mode)
  local r, g, b = mix(colors, v, mode)
  c.bg:SetColorTexture(r, g, b, 1)
  for _, fs in pairs(c.fs) do fs:Hide() end
  -- what fits: icon, change and name; then icon and change; then the icon alone
  local m = min(w, h)
  local size = (m > 95 and "big") or (m > 50 and "mid") or "tiny"
  local ic = (m > 95 and 30) or (m > 62 and 26) or (m > 40 and 18) or (m >= 16 and min(14, m - 4)) or 0
  local pct, ph, name, nh
  if ic > 0 then
    local fs = cellText(c, size, 2)
    fs:SetText(L.Pct(v))
    local lh = lineH(fs)
    if width(fs) <= w - 4 and ic + lh + 3 <= h then
      pct, ph = fs, lh
      if w >= 64 and size ~= "tiny" then
        local nf = cellText(c, size, 1)
        local lh2 = lineH(nf)
        if ic + lh + lh2 + 6 <= h then name, nh = nf, lh2 end
      end
    end
  end
  local y = floor((h - ic - (pct and ph + 1 or 0) - (name and nh + 2 or 0)) / 2)
  c.edge:SetShown(ic > 0)
  c.icon:SetShown(ic > 0)
  if ic > 0 then
    c.edge:ClearAllPoints()
    c.edge:SetPoint("TOPLEFT", floor((w - ic) / 2), -y)
    c.edge:SetSize(ic, ic)
    local q = core().quality(it.id)
    local qc = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    if qc and qc.r and q > 1 then c.edge:SetColorTexture(qc.r, qc.g, qc.b, 1)
    else c.edge:SetColorTexture(colors.sub[1], colors.sub[2], colors.sub[3], 1) end
    c.icon:SetTexture(core().icon(it.id) or 134400)
    y = y + ic
  end
  if name then
    y = y + 2
    fitText(name, core().name(it.id), w - 6)
    name:ClearAllPoints()
    name:SetPoint("TOP", 0, -y)
    name:Show()
    y = y + nh
  end
  if pct then
    y = y + 1
    pct:ClearAllPoints()
    pct:SetPoint("TOP", 0, -y)
    pct:Show()
  end
  c:Show()
end

local function head(view, i)
  local b = view.heads[i]
  if b then return b end
  b = CreateFrame("Button", nil, view.root)
  b.text = view.kit.Text(b, "small", "sub", "medium")
  b.text:SetPoint("LEFT", 0, 0)
  b.text:SetJustifyH("LEFT")
  b.text:SetWordWrap(false)
  b:SetScript("OnEnter", function(self)
    local c = view.kit.Colors().accent
    self.text:SetTextColor(c[1], c[2], c[3])
  end)
  b:SetScript("OnLeave", function(self)
    local c = view.kit.Colors().sub
    self.text:SetTextColor(c[1], c[2], c[3])
  end)
  b:SetScript("OnClick", function(self) if view.onGroup then view.onGroup(self.key) end end)
  view.heads[i] = b
  return b
end

local function headHeight(view)
  return lineH(head(view, 1).text) + 3
end

local function clear(view)
  for _, c in ipairs(view.cells) do c:Hide(); c.it = nil end
  for _, b in ipairs(view.heads) do b:Hide() end
  view.sig = nil
end

-- draws the items at x, y in w x h pixels; o = { room, most, zoom }; the same
-- picture is not drawn twice. -> tiles drawn, items of this map
local function draw(view, x, y, w, h, o)
  local c = core()
  local hh = headHeight(view)
  local mode, size, all = c.opt("color"), c.opt("size"), c.opt("set") == "all"
  local sig = table.concat({ x, y, floor(w), floor(h), hh, mode, size, tostring(all), o.zoom or "", c.gen(), c.namesGen() }, "|")
  if view.sig == sig then return view.shown, view.total end
  view.sig, view.x, view.y = sig, x, y
  local lay = L.Layout(c.items(), w, h, { all = all, size = size, zoom = o.zoom, head = hh, room = o.room, most = o.most })
  local colors = view.kit.Colors()
  for i, d in ipairs(lay.cells) do paintCell(view, cell(view, i), d, colors, mode) end
  for i = #lay.cells + 1, #view.cells do view.cells[i]:Hide(); view.cells[i].it = nil end
  for i, d in ipairs(lay.heads) do
    local b = head(view, i)
    b.key = d.key
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", view.root, "TOPLEFT", x + d.x + 1, -(y + d.y))
    b:SetHeight(hh)
    if o.zoom then fitText(b.text, MARK.back .. " All groups" .. DOT .. d.name, d.w)
    else fitText(b.text, d.name .. " " .. MARK.on, d.w) end
    b:SetWidth(min(d.w, width(b.text) + 4))
    b:Show()
  end
  for i = #lay.heads + 1, #view.heads do view.heads[i]:Hide() end
  view.shown, view.total = #lay.cells, lay.total
  c.loadNames()
  return view.shown, view.total
end

-- what stands in place of a map, nil = there is one
local function noteText()
  local c = core()
  local st = c.state()
  if #c.items() > 0 then return nil end
  if st == "work" or st == nil then return "Working out the map " .. ELLIPSIS end
  if st == "noscan" then
    return "No full scan of this auction house yet. Open the auction house and press Midas Scan: the map shows what is on offer there."
  end
  return "Nothing to show yet: an item needs prices of " .. L.MIN_DAYS .. " days and at least " .. L.MIN_QTY
    .. " units on offer. Scan on a few more days."
end

-- ===== the tab ================================================================
local ui, root, map, bar, foot, note
local shown = false
local zoom

local SEGS = {
  { "set", nil, { { key = "mats", label = "Mats + consumables" }, { key = "all", label = "+ Gear, recipes" } } },
  { "color", "Color", { { key = "d1", label = "1 day" }, { key = "d7", label = "7 days" }, { key = "fair", label = "vs Fair" } } },
  { "size", "Size", { { key = "near", label = "Market value" }, { key = "equal", label = "Equal" } } },
}

local function buildBar(panel)
  bar = { parts = {} }
  for i, s in ipairs(SEGS) do
    local p = { key = s[1] }
    if s[2] then
      p.label = ui.Text(panel, "small", "muted")
      p.label:SetText(s[2])
    end
    p.seg = ui.Segment(panel, s[3], function(key)
      if s[1] == "set" then zoom = nil end
      core().setOpt(s[1], key)
    end)
    bar.parts[i] = p
  end
end

-- left to right, a further row where the text size leaves no room; -> height
local function layoutBar(w)
  local x, y = 0, 0
  for _, p in ipairs(bar.parts) do
    local lw = p.label and width(p.label) + 6 or 0
    local sw = p.seg.frame:GetWidth()
    if x > 0 and x + lw + sw > w then x, y = 0, y + BAR_H + 4 end
    if p.label then
      p.label:ClearAllPoints()
      p.label:SetPoint("LEFT", root, "TOPLEFT", PAD + x, -(PAD + y + BAR_H / 2))
    end
    p.seg.frame:ClearAllPoints()
    p.seg.frame:SetPoint("TOPLEFT", root, "TOPLEFT", PAD + x + lw, -(PAD + y))
    p.seg:Select(core().opt(p.key))
    x = x + lw + sw + 18
  end
  return y + BAR_H
end

local SWATCHES = { -1, -0.6, -0.3, 0, 0.3, 0.6, 1 }

local function buildFoot(panel)
  foot = { sw = {} }
  foot.info = ui.Text(panel, "small", "sub")
  foot.info:SetWordWrap(false)
  foot.info:SetJustifyH("LEFT")
  foot.dear = ui.Text(panel, "small", "sub")
  foot.dear:SetPoint("BOTTOMRIGHT", -PAD, PAD)
  for i = #SWATCHES, 1, -1 do
    local t = panel:CreateTexture(nil, "ARTWORK")
    t:SetSize(15, 9)
    if i == #SWATCHES then t:SetPoint("RIGHT", foot.dear, "LEFT", -6, 0)
    else t:SetPoint("RIGHT", foot.sw[i + 1], "LEFT", -1, 0) end
    foot.sw[i] = t
  end
  foot.cheap = ui.Text(panel, "small", "sub")
  foot.cheap:SetPoint("RIGHT", foot.sw[1], "LEFT", -6, 0)
  foot.info:SetPoint("BOTTOMLEFT", PAD, PAD)
end

local function money(c) return ui.Money(floor(c + 0.5), true) end

local function idleText()
  local c = core()
  if #c.items() == 0 then return "" end
  local t = (map.shown or 0) .. " of " .. (map.total or 0) .. " items"
  local a = age(c.scanTime())
  if a then t = t .. DOT .. "scan " .. a end
  if c.state() == "work" then t = t .. DOT .. "updating " .. ELLIPSIS end
  return t
end

-- the line at the bottom: the item under the mouse, else the map as a whole
local function showInfo(it)
  if not foot then return end
  local room = root:GetWidth() - 2 * PAD - (width(foot.cheap) + width(foot.dear) + 7 * 16 + 12) - 16
  if not it then fitText(foot.info, idleText(), room); return end
  local p = { core().name(it.id), money(it.cur), "Fair " .. money(it.fair) .. " (" .. L.Pct(L.Change(it, "fair")) .. ")" }
  p[#p + 1] = it.near .. " of " .. it.listed .. " near market"
  if it.day then p[#p + 1] = "1 day " .. L.Pct(L.Change(it, "d1")) end
  if it.week then p[#p + 1] = "7 days " .. L.Pct(L.Change(it, "d7")) end
  -- a narrow window drops the last numbers instead of cutting one in half
  local n = #p
  repeat
    fitText(foot.info, table.concat(p, DOT, 1, n), n > 3 and 1e4 or room)
    n = n - 1
  until n < 3 or width(foot.info) <= room
end

function P.Refresh()
  if not (root and shown) then return end
  local c = core()
  local w, h = root:GetWidth(), root:GetHeight()
  if type(w) ~= "number" or w < 300 then w = 952 end
  if type(h) ~= "number" or h < 200 then h = 440 end
  local bh = layoutBar(w - 2 * PAD)
  local colors = ui.Colors()
  local mode = c.opt("color")
  local full = L.MODES[mode].full
  for i, k in ipairs(SWATCHES) do
    local r, g, b = mix(colors, k * full, mode)
    foot.sw[i]:SetColorTexture(r, g, b, 1)
  end
  foot.cheap:SetText("cheaper " .. L.Pct(-full))
  foot.dear:SetText(L.Pct(full) .. " more expensive")
  local top = PAD + bh + GAP
  local mh = h - top - PAD - lineH(foot.info) - 6
  local str = noteText()
  note:SetShown(str ~= nil)
  if str then
    clear(map)
    map.shown, map.total = 0, 0
    note:SetWidth(min(460, w - 80))
    note:SetText(str)
  else
    local n = draw(map, PAD, top, w - 2 * PAD, mh, { room = ROOM_TAB, most = zoom and MOST_ZOOM or MOST, zoom = zoom })
    if n == 0 and zoom then       -- the group is gone with the newest scan
      zoom = nil
      draw(map, PAD, top, w - 2 * PAD, mh, { room = ROOM_TAB, most = MOST })
    end
  end
  showInfo(nil)
end

function P.Build(panel, kit)
  ui, root = kit, panel
  map = newView(panel, kit)
  map.onHover = showInfo
  map.onGroup = function(key)
    zoom = (not zoom) and key or nil
    P.Refresh()
  end
  buildBar(panel)
  buildFoot(panel)
  note = ui.Text(panel, "body", "sub")
  note:SetPoint("CENTER", 0, 10)
  note:SetJustifyH("CENTER")
  note:SetSpacing(3)
  note:SetWordWrap(true)
  note:Hide()
end

function P.OnShow()
  shown = true
  core().want()
  P.Refresh()
end

function P.OnHide() shown = false end

function P.Zoom(key) zoom = key end
function P.GetZoom() return zoom end

-- ===== the tile on Midas' Start page ==========================================
local tile, tileW, tileH
local tileZoom       -- the group the tile shows alone; the tab has its own

function P.TileBuild(frame, kit)
  tile = newView(frame, kit)
  tile.onGroup = function(key)
    tileZoom = (not tileZoom) and key or nil
    P.TileRefresh(frame, tileW, tileH)
  end
  tile.cap = kit.Text(frame, "tiny", "muted")
  tile.cap:SetPoint("BOTTOMLEFT", 0, 0)
  tile.cap:SetWordWrap(false)
  tile.note = kit.Text(frame, "body", "sub")
  tile.note:SetPoint("TOPLEFT", 0, -4)
  tile.note:SetJustifyH("LEFT")
  tile.note:SetJustifyV("TOP")
  tile.note:SetSpacing(3)
  tile.note:SetWordWrap(true)
end

function P.TileRefresh(_, w, h)
  tileW, tileH = w, h
  core().want()
  local str = noteText()
  tile.note:SetShown(str ~= nil)
  tile.cap:SetShown(str == nil)
  if str then
    clear(tile)
    tile.note:SetWidth(w)
    tile.note:SetHeight(max(14, h - 4))
    tile.note:SetText(str)
    return
  end
  fitText(tile.cap, MODE_TEXT[core().opt("color")] .. DOT .. "green = cheaper", w)
  local mh = h - lineH(tile.cap) - 2
  local n = draw(tile, 0, 0, w, mh, { room = ROOM_TILE, most = tileZoom and MOST_ZOOM or MOST, zoom = tileZoom })
  if n == 0 and tileZoom then     -- the group is not on the map any more
    tileZoom = nil
    draw(tile, 0, 0, w, mh, { room = ROOM_TILE, most = MOST })
  end
end

-- new data or another setting: what is on the screen is drawn again
function P.Changed()
  if shown and root and root:IsVisible() then P.Refresh() end
  if tile and tileW and tile.root:IsVisible() then P.TileRefresh(tile.root, tileW, tileH) end
end

-- somebody is looking at a map
function P.Seen()
  return (shown and root and root:IsVisible()) or (tile and tileW and tile.root:IsVisible()) or false
end

-- the parts the tests reach
P._parts = function() return { map = map, tile = tile, bar = bar, foot = foot, note = note } end
