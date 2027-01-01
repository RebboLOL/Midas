-- Midas – ScanButton: the "Midas Scan" button at the auction house
-- Button, coin and progress bar above the AH window. This file needs no window
-- files: it listens to the internal bus (AH_SHOW, AH_CLOSED, SCAN_STATE,
-- SCAN_PROGRESS) and builds the widget the first time the AH opens. With the
-- window loaded, UI.lua hands over the theme's building blocks (M.SkinScanUI)
-- and the button looks as it always did; without them it uses plain widgets.
-- The coin (opens the market window) exists only when the kit brings Open.
local ADDON, M = ...

M.ScanButtonLoaded = true
local SKIN = {}             -- filled by M.SkinScanUI (UI layer); empty = plain look
function M.SkinScanUI(kit) if type(kit) == "table" then SKIN = kit end end

-- ---- Plain look (no window files) -------------------------------------------
local PLAIN_FLAT = { bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 }
-- colour tokens as in Theme.lua (r, g, b [, a]): neutral greys, the accent is the Midas gold
local PLAIN_C = {
  bg0    = { 0.08, 0.08, 0.08 },
  bg1    = { 0.12, 0.12, 0.12 },
  border = { 0.35, 0.35, 0.35 },
  accent = { 0.91, 0.70, 0.29 },
}
local function col(k) return (SKIN.C or PLAIN_C)[k] end
local function rgba(c) return c[1], c[2], c[3], c[4] or 1 end

local function plainButton(p, t, w, h)
  local b = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
  b:SetSize(w, h)
  b:SetText(t)
  -- the widget relabels the button through b.text (as the theme's button has it)
  local fs = b:GetFontString()
  if type(fs) ~= "table" then fs = rawget(b, "Text") end
  if type(fs) ~= "table" then
    fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fs:SetPoint("CENTER", 0, 0)
    if b.SetFontString then b:SetFontString(fs) end
  end
  fs:SetText(t)
  b.text = fs
  return b
end

local function plainSurface(p)
  local fr = CreateFrame("Frame", nil, p, BackdropTemplateMixin and "BackdropTemplate" or nil)
  if fr.SetBackdrop then
    fr:SetBackdrop(PLAIN_FLAT)
    fr:SetBackdropColor(rgba(PLAIN_C.bg0))
    fr:SetBackdropBorderColor(rgba(PLAIN_C.border))
  end
  return fr
end

local function plainText(p) return p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") end

-- ===== "Midas Scan" button + progress bar on the Auction House frame ========
-- Settings > Auction house: "Midas Scan button" off hides the whole widget
-- (config.ahScanBtn == false; unset = on). "Move the button" unlocks it
-- (config.ahScanMove == true): a drag stores the widget's offset from the top
-- right corner of the AH window in config.ahScanPos = { x, y }, so it keeps
-- its place when that window moves. Unset = the default corner.
local SCAN_X, SCAN_Y = -12, 2      -- BOTTOMRIGHT of the widget at the AH's TOPRIGHT
local SCAN_REACH = 3000            -- a stored offset beyond this is not a place on screen

local function scanCfg() return (M.db and M.db.config) or {} end

-- Offset of the widget and whether the player picked it: the stored place,
-- else the default corner.
local function scanPlace()
  local pos = scanCfg().ahScanPos
  if type(pos) == "table" and type(pos[1]) == "number" and type(pos[2]) == "number"
     and math.abs(pos[1]) <= SCAN_REACH and math.abs(pos[2]) <= SCAN_REACH then
    return pos[1], pos[2], true
  end
  return SCAN_X, SCAN_Y, false
end

-- Which layer the widget lies on; coin, refresh, bar and outline are its
-- children and come along.
--   unlocked       DIALOG, to be grabbed from under another addon's button
--   moved, locked  HIGH: in front of the auction house (its border and title
--                  lie some 500 levels above the window) and of the windows on
--                  MEDIUM, the Midas window among them; game dialogs, dropdowns
--                  and tooltips stay above it, and so do the Midas pop-ups
--                  (HIGH too, Home.lua gives them a level above SCAN_LIFT)
--   default corner the layer of the AH window NOW (a click raises that window,
--                  an addon may have changed its strata); left alone as long as
--                  the widget was never anywhere else
local SCAN_LIFT = 520
local ABOVE_MEDIUM = { HIGH = true, DIALOG = true, FULLSCREEN = true, FULLSCREEN_DIALOG = true, TOOLTIP = true }
local function layerScanUI(w, free)
  local _, _, moved = scanPlace()
  local layer = (free and "free") or (moved and "moved") or nil
  if not layer and not w.layer then return end
  w.layer = layer
  local st, lvl = w.host:GetFrameStrata(), w.host:GetFrameLevel()
  if layer == "free" then
    st, lvl = "DIALOG", lvl + 10
  elseif layer == "moved" then
    -- an AH window that was itself put on HIGH or above: same strata, above its border
    if ABOVE_MEDIUM[st] then lvl = lvl + SCAN_LIFT else st, lvl = "HIGH", SCAN_LIFT end
  else
    lvl = lvl + 10
  end
  if st then w.frame:SetFrameStrata(st) end
  w.frame:SetFrameLevel(lvl)
end

-- Anchor the widget: the stored offset, else the default corner.
function M.PlaceScanUI()
  local w = M.scanUI; if not w then return end
  local x, y = scanPlace()
  w.frame:ClearAllPoints()
  w.frame:SetPoint("BOTTOMRIGHT", w.host, "TOPRIGHT", x, y)
end

local function scanDragStart()
  local w = M.scanUI
  if not w or w.moving or scanCfg().ahScanMove ~= true then return end
  w.moving = true
  w.frame:StartMoving()
end

-- keep = false: the drag was cut off (AH closed, button locked), nothing is stored
local function scanDragStop(keep)
  local w = M.scanUI
  if not (w and w.moving) then return end
  w.moving = nil
  w.frame:StopMovingOrSizing()
  if keep then
    -- widget and AH window share one scale, so the corners subtract directly
    local r, b, hr, ht = w.frame:GetRight(), w.frame:GetBottom(), w.host:GetRight(), w.host:GetTop()
    if r and b and hr and ht then
      local x, y = math.floor(r - hr + 0.5), math.floor(b - ht + 0.5)
      if x == SCAN_X and y == SCAN_Y then scanCfg().ahScanPos = nil else scanCfg().ahScanPos = { x, y } end
    end
  end
  M.PlaceScanUI()   -- moving anchored it to the screen: back onto the AH window
  if keep then M.Fire("CONFIG_CHANGED", "scanBtn") end
end

function M.EnsureScanUI()
  if M.scanUI then return M.scanUI end
  local AH = _G.AuctionFrame or _G.AuctionHouseFrame   -- classic / modern client
  if not AH then return nil end
  -- the coin opens the window: only when the window hands over its opener (SKIN.Open)
  local withCoin = SKIN.Open ~= nil
  local f = CreateFrame("Frame", nil, AH)
  f:SetSize(140, 40)
  f:SetPoint("BOTTOMRIGHT", AH, "TOPRIGHT", SCAN_X, SCAN_Y)
  f:SetFrameLevel(AH:GetFrameLevel() + 10)
  f:SetMovable(true)
  f:SetClampedToScreen(true)
  -- the coin sits left of the frame, the unlocked outline 3 px around both
  -- the refresh button (window files only, SKIN.Refresh) sits right of it
  local withRefresh = SKIN.Refresh ~= nil
  if f.SetClampRectInsets then f:SetClampRectInsets(withCoin and -29 or -3, withRefresh and 29 or 3, 0, -3) end
  f:SetScript("OnHide", function() scanDragStop(false) end)

  local btn = (SKIN.Button or plainButton)(f, "Midas Scan", 140, 22)
  btn:SetPoint("BOTTOMRIGHT", 0, 0)
  btn:SetScript("OnClick", function() M.Scan(true) end)

  -- coin button left of Scan: opens the market window right from the AH
  -- (CF request spudster90 - discoverable without the minimap or /midas)
  local open
  if withCoin then
    open = CreateFrame("Button", nil, f, "BackdropTemplate")
    open:SetSize(22, 22)
    open:SetPoint("BOTTOMRIGHT", btn, "BOTTOMLEFT", -4, 0)
    open:SetBackdrop(SKIN.FLAT or PLAIN_FLAT)
    open:SetBackdropColor(col("bg1")[1], col("bg1")[2], col("bg1")[3], 0.97)
    open:SetBackdropBorderColor(rgba(col("border")))
    local coin = open:CreateTexture(nil, "ARTWORK")
    coin:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
    coin:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    coin:SetPoint("TOPLEFT", 3, -3); coin:SetPoint("BOTTOMRIGHT", -3, 3)
    open:SetScript("OnClick", function() if SKIN.Open then SKIN.Open() end end)
    open:SetScript("OnEnter", function(self)
      self:SetBackdropBorderColor(rgba(col("accent")))
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:SetText("Midas", 1, 1, 1)
      GameTooltip:AddLine("Open the market window", 0.82, 0.85, 0.92)
      if scanCfg().ahScanMove == true then GameTooltip:AddLine("Drag to move.", 0.82, 0.85, 0.92) end
      GameTooltip:Show()
    end)
    open:SetScript("OnLeave", function(self)
      self:SetBackdropBorderColor(rgba(col("border")))
      GameTooltip:Hide()
    end)
  end

  -- refresh button right of Scan: fresh prices for what is open at the auction
  -- house right now - the docks' item, the sell helper's bag items, the open
  -- Midas tab (UI.lua M.AHRefresh, handed over as SKIN.Refresh)
  local refresh
  if withRefresh then
    refresh = CreateFrame("Button", nil, f, "BackdropTemplate")
    refresh:SetSize(22, 22)
    refresh:SetPoint("BOTTOMLEFT", btn, "BOTTOMRIGHT", 4, 0)
    refresh:SetBackdrop(SKIN.FLAT or PLAIN_FLAT)
    refresh:SetBackdropColor(col("bg1")[1], col("bg1")[2], col("bg1")[3], 0.97)
    refresh:SetBackdropBorderColor(rgba(col("border")))
    local arrow = refresh:CreateTexture(nil, "ARTWORK")
    arrow:SetTexture("Interface\\Buttons\\UI-RefreshButton")
    arrow:SetPoint("TOPLEFT", 3, -3); arrow:SetPoint("BOTTOMRIGHT", -3, 3)
    arrow:SetVertexColor(rgba(col("accent")))
    refresh.arrow = arrow
    refresh:SetScript("OnClick", function() if SKIN.Refresh then SKIN.Refresh() end end)
    refresh:SetScript("OnEnter", function(self)
      self:SetBackdropBorderColor(rgba(col("accent")))
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:SetText("Refresh", 1, 1, 1)
      GameTooltip:AddLine("Fresh prices for what is open: the item of offer book and price chart, the sell helper's items and the open Midas tab.", 0.82, 0.85, 0.92, true)
      if scanCfg().ahScanMove == true then GameTooltip:AddLine("Drag to move.", 0.82, 0.85, 0.92) end
      GameTooltip:Show()
    end)
    refresh:SetScript("OnLeave", function(self)
      self:SetBackdropBorderColor(rgba(col("border")))
      GameTooltip:Hide()
    end)
  end

  local bar = (SKIN.Surface or plainSurface)(f)
  bar:SetSize(140, 12); bar:SetPoint("BOTTOMRIGHT", btn, "TOPRIGHT", 0, 5)
  bar:SetFrameLevel(f:GetFrameLevel() + 1)
  local fill = bar:CreateTexture(nil, "ARTWORK")
  fill:SetColorTexture(col("accent")[1], col("accent")[2], col("accent")[3], 0.95)
  fill:SetPoint("TOPLEFT", 1, -1); fill:SetPoint("BOTTOMLEFT", 1, 1); fill:SetWidth(1)
  local txt = (SKIN.Text or plainText)(bar)
  txt:SetPoint("CENTER", 0, 0); txt:SetText("")
  bar:Hide()

  -- unlocked: a gold outline around coin and button, both drag the widget
  -- (M.ApplyScanUI registers the drag - a locked button takes every click)
  local grip = CreateFrame("Frame", nil, f, "BackdropTemplate")
  grip:SetPoint("TOPLEFT", open or btn, "TOPLEFT", -3, 3)
  grip:SetPoint("BOTTOMRIGHT", refresh or btn, "BOTTOMRIGHT", 3, -3)
  grip:SetBackdrop(SKIN.FLAT or PLAIN_FLAT)
  grip:SetBackdropColor(0, 0, 0, 0)
  grip:SetBackdropBorderColor(col("accent")[1], col("accent")[2], col("accent")[3], 0.9)
  grip:Hide()
  local drags = { btn }
  if open then drags[#drags + 1] = open end
  if refresh then drags[#drags + 1] = refresh end
  for _, b in ipairs(drags) do
    b:SetScript("OnDragStart", scanDragStart)
    b:SetScript("OnDragStop", function() scanDragStop(true) end)
  end
  btn:HookScript("OnEnter", function(self)
    if scanCfg().ahScanMove ~= true then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Midas Scan", 1, 1, 1)
    GameTooltip:AddLine("Drag to move. Settings > Auction house locks it.", 0.82, 0.85, 0.92)
    GameTooltip:Show()
  end)
  btn:HookScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)

  M.scanUI = { btn = btn, coin = open, refresh = refresh, bar = bar, fill = fill, txt = txt, frame = f, host = AH, grip = grip, barW = 138 }
  M.PlaceScanUI()
  return M.scanUI
end

-- Shown or hidden, locked or unlocked, placed: after a change in Settings and
-- whenever the auction house opens.
function M.ApplyScanUI()
  local w = M.scanUI; if not w then return end
  local c = scanCfg()
  local free = c.ahScanMove == true
  if not free then scanDragStop(false) end
  if w.free ~= free then
    w.free = free
    -- only an unlocked button drags: a click with a shaky hand still clicks
    if free then
      w.btn:RegisterForDrag("LeftButton"); if w.coin then w.coin:RegisterForDrag("LeftButton") end
      if w.refresh then w.refresh:RegisterForDrag("LeftButton") end
    else
      w.btn:RegisterForDrag(); if w.coin then w.coin:RegisterForDrag() end
      if w.refresh then w.refresh:RegisterForDrag() end
    end
  end
  layerScanUI(w, free)
  w.grip:SetShown(free)
  if not w.moving then M.PlaceScanUI() end
  w.frame:SetShown(M.AHOpen == true and c.ahScanBtn ~= false)
end

-- The window's "Open with the auction house" is the window's own AH_SHOW
-- subscriber (UI.lua); the button does not depend on the window.
function M.ShowScanButton()
  local w = M.EnsureScanUI()
  if not w then
    -- modern client: the AH UI is load-on-demand and may appear a moment later
    if not M._scanBtnRetry then
      M._scanBtnRetry = true
      C_Timer.After(0.5, function() M._scanBtnRetry = nil; if M.AHOpen and M.EnsureScanUI() then M.ShowScanButton() end end)
    end
    return
  end
  M.ApplyScanUI()
  M.ScanUIState(M.scanning == true)
end

function M.HideScanButton()
  if M.scanUI then M.scanUI.frame:Hide() end
end

-- Toggle the scan widget between idle and scanning (shows/hides the bar).
function M.ScanUIState(scanning)
  local w = M.scanUI; if not w then return end
  -- no second scan beside a running one: the refresh button dims meanwhile
  if w.refresh and w.refresh.arrow then w.refresh.arrow:SetAlpha(scanning and 0.35 or 1) end
  if scanning then
    w.btn.text:SetText("Scanning\226\128\166")
    w.bar:Show()
  else
    w.btn.text:SetText("Midas Scan")
    w.bar:Hide()
  end
end

-- Update the progress bar (frac 0..1) with an optional label.
function M.SetScanProgress(frac, label)
  local w = M.scanUI; if not w then return end
  frac = math.max(0, math.min(1, frac or 0))
  w.fill:SetWidth(math.max(1, w.barW * frac))
  w.txt:SetText(label or string.format("%d%%", math.floor(frac * 100)))
end

-- /midas scanbtn [on|off|move|lock|reset]: the two switches of Settings >
-- Auction house from the chat, for a game without the window files
local function scanBtnStatus()
  local c = scanCfg()
  M.Print("Scan button: " .. (c.ahScanBtn ~= false and "on" or "off") .. ", "
    .. (c.ahScanMove == true and "unlocked" or "locked") .. ", "
    .. (c.ahScanPos ~= nil and "moved" or "default place"))
end

function M.ScanBtnSlash(arg)
  local c = M.db and M.db.config
  if not c then return end
  arg = arg or ""
  if arg == "" then scanBtnStatus(); return end
  if arg == "on" then c.ahScanBtn = nil
  elseif arg == "off" then c.ahScanBtn = false
  elseif arg == "move" then c.ahScanMove = true
  elseif arg == "lock" then c.ahScanMove = nil
  elseif arg == "reset" then c.ahScanMove, c.ahScanPos = nil, nil
  else
    M.Print("Usage: /midas scanbtn on|off|move|lock|reset   (no argument: the current state)")
    return
  end
  M.ApplyScanUI()
  M.Fire("CONFIG_CHANGED", "scanBtn")
  scanBtnStatus()
end
-- takes over the stand-in of Core.lua (which asks for a game restart)
M.RegisterSlash("scanbtn", function(_, raw)
  M.ScanBtnSlash(raw:sub(8):match("^%s*(.-)%s*$"):lower())
end, "/midas scanbtn on|off|move|lock|reset  -  the Midas Scan button at the auction house",
  { owner = "core", replace = true })

-- ===== Bus subscribers =======================================================
-- Registered before UI.lua's (toc order): at AH_SHOW the button comes first,
-- the window after it. Each function is looked up when the event arrives.
M.On("AH_SHOW",       function() if M.ShowScanButton then M.ShowScanButton() end end)
M.On("AH_CLOSED",     function() if M.HideScanButton then M.HideScanButton() end end)
M.On("SCAN_STATE",    function(active) if M.ScanUIState then M.ScanUIState(active) end end)
M.On("SCAN_PROGRESS", function(frac, label) if M.SetScanProgress then M.SetScanProgress(frac, label) end end)
