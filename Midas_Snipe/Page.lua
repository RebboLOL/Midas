-- Midas Live Snipe - Page
-- Author: Rebo
--
-- The module's tab in the Midas window: what the presses on the dock came to
-- (bought and posted today, in the last seven days and in all), the items
-- behind the numbers and the finds of the Snipe Opportunity Finder. The tab
-- only shows and picks; buying and posting stay on the dock at the auction
-- house, one press of the player each.
local ADDON, S = ...
local L = S.Logic
local P = {}
S.Page = P

local floor, max, min = math.floor, math.max, math.min

local PAD, GAP, CARD_H = 8, 10, 92
local ITEM_ROWS, FIND_ROWS = 14, 10
local ROW_H = 20
local DOT = "  \194\183  "

local ui, root
local shown = false
local cards, dock, items, finds = {}, nil, nil, nil
local off                     -- the card shown while the module is switched off

local function midnight()
  local t = time()
  if date then
    local d = date("*t", t)
    if type(d) == "table" and d.hour then return t - (d.hour * 3600 + (d.min or 0) * 60 + (d.sec or 0)) end
  end
  return t - 86400
end

local function label(parent, size, color, weight, x, y, str)
  local fs = ui.Text(parent, size, color, weight)
  fs:SetPoint("TOPLEFT", x, y)
  fs:SetJustifyH("LEFT")
  if str then fs:SetText(str) end
  return fs
end

-- a number column, right-aligned `right` px from the card's right edge
local function column(parent, size, color, right, width, y)
  local fs = ui.Text(parent, size, color)
  fs:SetPoint("TOPRIGHT", -right, y)
  fs:SetWidth(width)
  fs:SetJustifyH("RIGHT")
  return fs
end

local ITEM_COLS = {           -- key, head, distance from the right edge, width
  { "margin", "MARGIN / UNIT", 12, 92 },
  { "ask",    "AVG ASK",      112, 70 },
  { "posted", "POSTED",       190, 52 },
  { "buy",    "AVG BUY",      250, 70 },
  { "bought", "BOUGHT",       328, 52 },
}
local ITEM_NAME_RIGHT = 388   -- the name ends here, measured from the right edge

function P.Build(panel, kit)
  if (kit.API_VERSION or 0) < 1 then return end
  ui, root = kit, panel
  local core = S.core

  -- switched off (the way the module ships): what it is and the switch
  off = ui.Surface(panel, "bg1", "border")
  off.title = label(off, "tiny", "muted", "medium", 16, -14, "LIVE SNIPE IS SWITCHED OFF")
  off.head = label(off, "h1", "text", "semi", 16, -34, "Watch one item against your limits")
  off.l1 = label(off, "body", "sub", nil, 16, -66,
    "Live Snipe watches the item that is open in the auction house against a buy limit and a sell limit of yours. "
    .. "When someone offers it at or below your buy limit, one button turns to BUY; "
    .. "while nobody is below your sell limit and you hold the item, it turns to SELL.")
  off.l2 = label(off, "body", "sub", nil, 16, -122,
    "Every purchase and every post is one press of yours on that button - the module never buys or posts by itself. "
    .. "Switched on, a dock comes with the auction house window (WoW Forever), and this tab adds up what your presses bought and posted.")
  for _, fs in ipairs({ off.l1, off.l2 }) do
    fs:SetWordWrap(true)
    fs:SetSpacing(3)
  end
  off.l2:ClearAllPoints()
  off.l2:SetPoint("TOPLEFT", off.l1, "BOTTOMLEFT", 0, -10)
  off.btn = ui.Button(off, "Switch on", 120, 24)
  off.btn:SetPoint("TOPLEFT", off.l2, "BOTTOMLEFT", 0, -16)
  off.btn:SetScript("OnClick", function()
    core.setEnabled(true)
    P.Changed()
  end)
  off.l3 = ui.Text(off, "small", "muted")
  off.l3:SetPoint("LEFT", off.btn, "RIGHT", 12, 0)
  off.l3:SetText("Settings > Live Snipe switches it off again.")

  for i, title in ipairs({ "TODAY", "LAST 7 DAYS", "ALL TIME" }) do
    local c = ui.Surface(panel, "bg1", "border")
    c:SetHeight(CARD_H)
    c.title = label(c, "tiny", "muted", "medium", 12, -10, title)
    c.big = label(c, "h1", "text", "semi", 12, -28)
    c.l1 = label(c, "small", "sub", nil, 12, -52)
    c.l2 = label(c, "small", "sub", nil, 12, -68)
    cards[i] = c
  end

  -- the dock's state, with the way to it
  dock = ui.Surface(panel, "bg1", "border")
  dock:SetHeight(CARD_H)
  dock.title = label(dock, "tiny", "muted", "medium", 12, -10, "DOCK AT THE AUCTION HOUSE")
  dock.state = label(dock, "body", "text", "semi", 12, -28)
  dock.l1 = label(dock, "small", "sub", nil, 12, -46)
  dock.btn = ui.Button(dock, "Show the dock", 110, 20)
  dock.btn:SetPoint("BOTTOMLEFT", 12, 8)
  dock.btn:SetScript("OnClick", function()
    if core.running() then core.stop("Stopped.") else core.show() end
  end)

  -- the items behind the numbers
  items = ui.Surface(panel, "bg1", "border")
  items.title = label(items, "tiny", "muted", "medium", 12, -10, "ITEMS" .. DOT .. "click: price chart" .. DOT .. "right-click: menu")
  items.heads = {}
  items.heads.name = label(items, "tiny", "muted", "medium", 12, -32, "ITEM")
  for _, col in ipairs(ITEM_COLS) do
    local fs = column(items, "tiny", "muted", col[3], col[4], -32)
    fs:SetText(col[2])
    items.heads[col[1]] = fs
  end
  items.empty = label(items, "small", "sub", nil, 12, -52,
    "Nothing yet. Purchases and posts made with the Live Snipe dock are counted here.")
  items.rows = {}
  for i = 1, ITEM_ROWS do
    local b = CreateFrame("Button", nil, items)
    b:SetHeight(ROW_H)
    b:SetPoint("TOPLEFT", 6, -48 - (i - 1) * ROW_H)
    b:SetPoint("TOPRIGHT", -6, -48 - (i - 1) * ROW_H)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.bg:SetColorTexture(1, 1, 1, 0)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(14, 14)
    b.icon:SetPoint("LEFT", 6, 0)
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.name = ui.Text(b, "small", "text")
    b.name:SetPoint("LEFT", 26, 0)
    b.name:SetPoint("RIGHT", -(ITEM_NAME_RIGHT - 6), 0)
    b.name:SetJustifyH("LEFT")
    for _, col in ipairs(ITEM_COLS) do
      local fs = ui.Text(b, "small", "text")
      fs:SetPoint("RIGHT", -(col[3] - 6), 0)
      fs:SetWidth(col[4])
      fs:SetJustifyH("RIGHT")
      b[col[1]] = fs
    end
    b:SetScript("OnEnter", function(self)
      self.bg:SetColorTexture(1, 1, 1, 0.05)
      if self.item then ui.ShowItemTip(self, self.item) end
    end)
    b:SetScript("OnLeave", function(self)
      self.bg:SetColorTexture(1, 1, 1, 0)
      ui.HideTip()
    end)
    b:SetScript("OnClick", function(self, mouse)
      if not self.item or core.modClick(self.item) then return end
      if mouse == "RightButton" then ui.ItemMenu(self.item) else ui.OpenChart(self.item) end
    end)
    b:Hide()
    items.rows[i] = b
  end

  -- the finder's list
  finds = ui.Surface(panel, "bg1", "border")
  finds.title = label(finds, "tiny", "muted", "medium", 12, -10, "SNIPE OPPORTUNITIES")
  finds.btn = ui.Button(finds, "Search now", 92, 20)
  finds.btn:SetPoint("TOPRIGHT", -10, -6)
  finds.btn:SetScript("OnClick", function() core.findStart() end)
  finds.status = label(finds, "small", "sub", nil, 12, -32)
  finds.status:SetWordWrap(true)
  finds.status:SetMaxLines(2)
  finds.rows = {}
  for i = 1, FIND_ROWS do
    local b = CreateFrame("Button", nil, finds)
    b:SetHeight(ROW_H)
    b:SetPoint("TOPLEFT", 6, -64 - (i - 1) * ROW_H)
    b:SetPoint("TOPRIGHT", -6, -64 - (i - 1) * ROW_H)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.bg:SetColorTexture(1, 1, 1, 0)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(14, 14)
    b.icon:SetPoint("LEFT", 6, 0)
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.wall = ui.Text(b, "small", "sub")
    b.wall:SetPoint("RIGHT", -6, 0)
    b.cheap = ui.Text(b, "small", "green", "medium")
    b.cheap:SetPoint("RIGHT", b.wall, "LEFT", -5, 0)
    b.name = ui.Text(b, "small", "text")
    b.name:SetPoint("LEFT", 26, 0)
    b.name:SetPoint("RIGHT", b.cheap, "LEFT", -8, 0)
    b.name:SetJustifyH("LEFT")
    b:SetScript("OnEnter", function(self)
      self.bg:SetColorTexture(1, 1, 1, 0.05)
      if self.data then ui.ShowItemTip(self, tostring(self.data.id)) end
    end)
    b:SetScript("OnLeave", function(self)
      self.bg:SetColorTexture(1, 1, 1, 0)
      ui.HideTip()
    end)
    b:SetScript("OnClick", function(self, mouse)
      if not self.data or core.modClick(self.data.id) then return end
      if mouse == "RightButton" then
        ui.ItemMenu(tostring(self.data.id))
      elseif core.ahOpen() then
        core.pick(self.data)
        core.show()
      end
    end)
    b:Hide()
    finds.rows[i] = b
  end
end

local function fillCard(c, t)
  if (t.bq or 0) <= 0 and (t.pq or 0) <= 0 then
    c.big:SetText("Nothing yet")
    c.l1:SetText("")
    c.l2:SetText("")
    return
  end
  c.big:SetText(t.bq .. " bought")
  if t.bq > 0 then
    c.l1:SetText("for " .. L.Money(t.bt) .. DOT .. L.Money(floor(t.bt / t.bq + 0.5)) .. " each")
  else
    c.l1:SetText("")
  end
  if t.pq > 0 then
    c.l2:SetText(t.pq .. " posted, asking " .. L.Money(t.pt))
  else
    c.l2:SetText("nothing posted")
  end
end

function P.Refresh()
  if not root then return end
  local core = S.core
  local w, h = root:GetWidth(), root:GetHeight()
  if type(w) ~= "number" or w < 600 then w = 952 end
  if type(h) ~= "number" or h < 300 then h = 440 end

  local on = core.enabled()
  off:SetShown(not on)
  for _, c in ipairs(cards) do c:SetShown(on) end
  dock:SetShown(on)
  items:SetShown(on)
  finds:SetShown(on)
  if not on then
    off:ClearAllPoints()
    off:SetPoint("TOPLEFT", PAD, -PAD)
    local tw, th = min(760, w - 2 * PAD - 32), 0
    for _, fs in ipairs({ off.l1, off.l2 }) do
      fs:SetWidth(tw)
      local sh = fs:GetStringHeight()
      th = th + (type(sh) == "number" and sh or 34)
    end
    off:SetSize(w - 2 * PAD, 66 + th + 10 + 16 + 24 + 16)
    return
  end

  -- the top row: three sums and the dock
  local cw = floor((w - 2 * PAD - 3 * GAP) / 4)
  local top = { cards[1], cards[2], cards[3], dock }
  for i, c in ipairs(top) do
    c:ClearAllPoints()
    c:SetPoint("TOPLEFT", PAD + (i - 1) * (cw + GAP), -PAD)
    c:SetWidth(cw)
    c.l1:SetWidth(cw - 24)
    if c.l2 then c.l2:SetWidth(cw - 24) end
  end
  local y = PAD + CARD_H + GAP
  local lw = floor((w - 2 * PAD - GAP) * 0.62)
  local rw = w - 2 * PAD - GAP - lw
  local bh = max(120, h - y - PAD)
  items:ClearAllPoints()
  items:SetPoint("TOPLEFT", PAD, -y)
  items:SetSize(lw, bh)
  finds:ClearAllPoints()
  finds:SetPoint("TOPLEFT", PAD + lw + GAP, -y)
  finds:SetSize(rw, bh)
  finds.status:SetWidth(rw - 24)

  local d = core.db()
  local now = time()
  fillCard(cards[1], L.Totals(d.log, midnight()))
  fillCard(cards[2], L.Totals(d.log, now - 7 * 86400))
  fillCard(cards[3], L.AllTime(d.sum))

  -- the dock
  local run, cand = core.running(), core.cand()
  local open = core.ahOpen()
  if run then
    dock.state:SetText("Watching " .. core.itemName(run.id))
    local parts = {}
    if run.buyMax > 0 then parts[#parts + 1] = "buy to " .. L.Money(run.buyMax) end
    if run.sellMin > 0 then parts[#parts + 1] = "sell from " .. L.Money(run.sellMin) end
    dock.l1:SetText(table.concat(parts, DOT))
    dock.btn.text:SetText("Stop")
    dock.btn:Show()
  elseif open then
    dock.state:SetText(cand and ("Off" .. DOT .. core.itemName(cand.id)) or "Off")
    dock.l1:SetText(core.dockShown() and "Set the limits on the dock, then Start." or "The dock is hidden for this visit.")
    dock.btn.text:SetText("Show the dock")
    dock.btn:SetShown(not core.dockShown())
  else
    dock.state:SetText("Auction house closed")
    dock.l1:SetText("Opens with the auction house.")
    dock.btn:Hide()
  end

  -- the items
  local list = L.ItemRows(d.sum)
  local fit = min(ITEM_ROWS, max(0, floor((bh - 48 - 6) / ROW_H)))
  items.empty:SetShown(#list == 0)
  items.empty:SetWidth(lw - 24)
  for key, fs in pairs(items.heads) do fs:SetShown(#list > 0 or key == "name") end
  for i, b in ipairs(items.rows) do
    local it = (i <= fit) and list[i] or nil
    if it then
      b.item = tostring(it.id)
      b.icon:SetTexture(core.itemIcon(it.id))
      b.name:SetText(core.itemName(it.id))
      b.bought:SetText(it.bq > 0 and tostring(it.bq) or "-")
      b.buy:SetText(it.avgBuy and L.Money(it.avgBuy) or "-")
      b.posted:SetText(it.pq > 0 and tostring(it.pq) or "-")
      b.ask:SetText(it.avgAsk and L.Money(it.avgAsk) or "-")
      if it.margin then
        local col = ui.Colors()[it.margin >= 0 and "green" or "red"]
        b.margin:SetTextColor(col[1], col[2], col[3])
        b.margin:SetText((it.margin < 0 and "-" or "+") .. L.Money(math.abs(it.margin)))
      else
        local col = ui.Colors().muted
        b.margin:SetTextColor(col[1], col[2], col[3])
        b.margin:SetText("-")
      end
      b:Show()
    else
      b.item = nil
      b:Hide()
    end
  end

  -- the finder
  local f = core.finder()
  local line = core.finderLine()
  if line == "" then
    line = open and "Search now looks through your newest Midas scan for bait and checks the best finds at the auction house."
      or "Open the auction house, then Search now: the finder checks its finds there."
  elseif #f.found > 0 and f.phase ~= "verify" then
    line = line .. (open and " Click a find to put it on the dock." or " Open the auction house to use a find.")
  end
  finds.status:SetText(line)
  finds.btn:SetShown(open and f.phase ~= "verify")
  local fitF = min(FIND_ROWS, max(0, floor((bh - 64 - 6) / ROW_H)))
  for i, b in ipairs(finds.rows) do
    local it = (i <= fitF) and f.found[i] or nil
    b.data = it
    if it then
      b.icon:SetTexture(core.itemIcon(it.id))
      b.name:SetText(core.itemName(it.id))
      b.cheap:SetText(it.qty .. " x " .. L.Money(it.top))
      b.wall:SetText("/ " .. L.Money(it.wall))
      b:Show()
    else
      b:Hide()
    end
  end
end

-- for offline tests
function P._parts()
  return { cards = cards, dock = dock, items = items, finds = finds, off = off }
end

function P.Shown(on)
  shown = on and true or false
end

-- something the tab shows has changed
function P.Changed()
  if shown and ui then pcall(ui.RequestRefresh) end
end
