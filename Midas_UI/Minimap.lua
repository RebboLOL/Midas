-- Midas – Minimap: clean circular coin button with mouseover sell tips
local ADDON, M = ...
M = M.__midas; if not M then return end
local T = M.Theme
local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end
local btn

local function angleNow()
  local cfg = M.db and M.db.config
  return (cfg and cfg.minimapAngle) or 198
end

-- Minimap shape. Square/corner minimaps (OneForAll, ElvUI, SexyMap, Leatrix,
-- ...) answer the global GetMinimapShape(); LibDBIcon places its buttons from
-- the same answer, so the coin runs along the same edge as theirs. Per
-- quadrant (1 = bottom right, 2 = bottom left, 3 = top right, 4 = top left):
-- true = round there (on the circle), false = square there (out along the
-- diagonal, clamped to the edge, so the corners are reachable).
local ROUND_Q = {
  ["ROUND"]                 = { true,  true,  true,  true  },
  ["SQUARE"]                = { false, false, false, false },
  ["CORNER-TOPLEFT"]        = { false, false, false, true  },
  ["CORNER-TOPRIGHT"]       = { false, false, true,  false },
  ["CORNER-BOTTOMLEFT"]     = { false, true,  false, false },
  ["CORNER-BOTTOMRIGHT"]    = { true,  false, false, false },
  ["SIDE-LEFT"]             = { false, true,  false, true  },
  ["SIDE-RIGHT"]            = { true,  false, true,  false },
  ["SIDE-TOP"]              = { false, false, true,  true  },
  ["SIDE-BOTTOM"]           = { true,  true,  false, false },
  ["TRICORNER-TOPLEFT"]     = { false, true,  true,  true  },
  ["TRICORNER-TOPRIGHT"]    = { true,  false, true,  true  },
  ["TRICORNER-BOTTOMLEFT"]  = { true,  true,  false, true  },
  ["TRICORNER-BOTTOMRIGHT"] = { true,  true,  true,  false },
}

local function minimapShape()
  if type(GetMinimapShape) ~= "function" then return "ROUND" end
  local ok, shape = pcall(GetMinimapShape)
  return (ok and ROUND_Q[shape]) and shape or "ROUND"
end
M.MinimapShape = minimapShape

-- LibDBIcon's button radius (5 unless an addon changed it), so the coin stays
-- on the same line as the LibDBIcon buttons
local function dbiRadius()
  local ls = _G.LibStub
  if type(ls) ~= "table" then return 5 end
  local ok, lib = pcall(ls, "LibDBIcon-1.0", true)
  local r = ok and type(lib) == "table" and lib.radius
  return type(r) == "number" and r or 5
end

-- offset of the coin from the minimap's center for an angle (degrees)
local function coinOffset(deg, shape)
  local a = math.rad(deg)
  local x, y = math.cos(a), math.sin(a)
  if shape == "ROUND" then                     -- unchanged since 1.0
    local r = (Minimap:GetWidth() * 0.5) + 6   -- just outside the minimap ring
    return x * r, y * r
  end
  local pad = dbiRadius()
  local w = (Minimap:GetWidth() * 0.5) + pad
  local h = (Minimap:GetHeight() * 0.5) + pad
  local q = 1
  if x < 0 then q = q + 1 end
  if y > 0 then q = q + 2 end
  if ROUND_Q[shape][q] then return x * w, y * h end
  local dw, dh = math.sqrt(2 * w * w) - 10, math.sqrt(2 * h * h) - 10
  return math.max(-w, math.min(x * dw, w)), math.max(-h, math.min(y * dh, h))
end
M.MinimapCoinOffset = coinOffset

local lastX, lastY                            -- where Midas itself put the coin
local function updatePos()
  if not (btn and Minimap) then return end
  local x, y = coinOffset(angleNow(), minimapShape())
  btn:SetPoint("CENTER", Minimap, "CENTER", x, y)
  lastX, lastY = x, y
end

-- Re-place after the minimap changes shape or size (a square-map addon that
-- loads after Midas, or a live toggle there). Only while the coin still sits
-- where Midas put it: a button collector or a mover (SexyMap and the like,
-- even with its own offset on the minimap) keeps it.
local function refreshPos()
  if not (btn and Minimap) or btn:GetParent() ~= Minimap then return end
  local point, rel, _, x, y = btn:GetPoint(1)
  if point ~= nil then
    if point ~= "CENTER" or (rel ~= nil and rel ~= Minimap) then return end
    if not (lastX and x and y and math.abs(x - lastX) < 0.01 and math.abs(y - lastY) < 0.01) then return end
  end
  updatePos()
end
M.RefreshMinimapPos = refreshPos

-- ===== Tooltip content =======================================================
function M.FillSellTooltip(tip)
  tip:AddLine("|cffE8B44AMidas|r  \194\183  Top sells from your holdings")
  tip:AddLine("Bags \194\183 Bank \194\183 Mail", 0.78, 0.76, 0.70)
  tip:AddLine(" ")

  if not M.db then
    tip:AddLine("Not loaded yet ...", 0.94, 0.39, 0.35)
    return
  end

  local picks = M.BestSells(4)
  if #picks == 0 then
    tip:AddLine("Nothing above fair right now \194\183 better hold.", 0.91, 0.70, 0.29)
    tip:AddLine("(needs >=4 scan days per item)", 0.45, 0.48, 0.54)
  else
    for _, p in ipairs(picks) do
      local key = tostring(p.id)
      local qc  = M.ItemQualityColor(key)
      local right = string.format("+%.0f%%  %s", p.premium * 100, M.MoneyPlain(p.cur))
      tip:AddDoubleLine(M.ItemName(key) .. "  x" .. p.qty, right,
        qc.r, qc.g, qc.b, 0.36, 0.82, 0.47)
      local liq = p.liqLabel or "?"
      if p.speed then liq = string.format("~%.1f/day \194\183 %s", p.speed, p.liqLabel or "?") end
      tip:AddLine(string.format("   Fair %s \194\183 %s \194\183 %dd",
        M.MoneyPlain(p.fair), liq, p.days), 0.55, 0.58, 0.64)
    end
  end

  tip:AddLine(" ")
  if M.GoldTimerTipLine then M.GoldTimerTipLine(tip) end
  tip:AddDoubleLine("Left-click", "Open window", 0.50, 0.53, 0.60, 0.78, 0.80, 0.85)
  tip:AddDoubleLine("Right-click", "Gold timer", 0.50, 0.53, 0.60, 0.78, 0.80, 0.85)
  tip:AddDoubleLine("Shift + right-click", "Scan now", 0.50, 0.53, 0.60, 0.78, 0.80, 0.85)
end

-- ===== Button setup ==========================================================
local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local WHITE  = "Interface\\Buttons\\WHITE8X8"

-- Left click on the coin / the compartment. After an update a game that only
-- reloaded has not loaded the new files, UI.lua then stops at its guard and
-- there is no window: say so (same line as UI.lua at login) instead of failing.
local RESTART = "Restart the game once to finish the Midas update - /reload does not load new addon files."
local function openWindow()
  if M.Toggle then M.Toggle() else M.Print(RESTART) end
end

function M.InitMinimap()
  if btn or not Minimap then return end
  M.db.config = M.db.config or {}
  if M.db.config.minimapAngle == nil then M.db.config.minimapAngle = 198 end
  if M.db.config.minimapHide then return end

  btn = CreateFrame("Button", "MidasMinimapButton", Minimap)
  btn:SetFrameStrata("MEDIUM")
  btn:SetFrameLevel(8)
  btn:SetSize(30, 30)
  btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  btn:RegisterForDrag("LeftButton")

  -- outer rim (turns accent on hover)
  local ring = btn:CreateTexture(nil, "BACKGROUND")
  ring:SetTexture(WHITE); ring:SetVertexColor(T.Unpack(T.C.border))
  ring:SetSize(28, 28); ring:SetPoint("CENTER")
  local ringMask = btn:CreateMaskTexture()
  ringMask:SetAllPoints(ring); ringMask:SetTexture(CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
  ring:AddMaskTexture(ringMask)

  -- dark disc inside the rim
  local disc = btn:CreateTexture(nil, "BORDER")
  disc:SetTexture(WHITE); disc:SetVertexColor(T.C.bg1[1], T.C.bg1[2], T.C.bg1[3], 0.95)
  disc:SetSize(26, 26); disc:SetPoint("CENTER")
  local discMask = btn:CreateMaskTexture()
  discMask:SetAllPoints(disc); discMask:SetTexture(CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
  disc:AddMaskTexture(discMask)

  -- coin icon (clipped to a circle, no chunky default ring). Named
  -- <button>Icon and kept on btn.icon: minimap button collectors (Leatrix Plus
  -- "Combine addon buttons" and the like) take their copy of the icon from
  -- there - without it they picked the circle mask and showed a white disc.
  -- The mask is created first, so the coin is also the button's last region
  -- (collectors without the name lookup take the last small texture).
  local iconMask = btn:CreateMaskTexture()
  local icon = btn:CreateTexture("MidasMinimapButtonIcon", "ARTWORK")
  btn.icon = icon
  icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  icon:SetSize(22, 22); icon:SetPoint("CENTER")
  iconMask:SetAllPoints(icon); iconMask:SetTexture(CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
  icon:AddMaskTexture(iconMask)

  btn:SetScript("OnEnter", function(self)
    ring:SetVertexColor(T.Unpack(T.C.accent))
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    M.FillSellTooltip(GameTooltip)
    GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", function()
    ring:SetVertexColor(T.Unpack(T.C.border))
    GameTooltip:Hide()
  end)

  btn:SetScript("OnClick", function(_, button)
    if button == "RightButton" then
      if IsShiftKeyDown() or not M.GoldTimerToggle then
        if M.Scan then M.Scan(true) end
      else
        M.GoldTimerToggle(true)
      end
    else
      openWindow()
    end
  end)

  -- drag around the minimap
  local function onUpdate()
    local mx, my = Minimap:GetCenter()
    local scale = Minimap:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    if not (mx and cx) then return end
    cx, cy = cx / scale, cy / scale
    M.db.config.minimapAngle = math.deg(atan2(cy - my, cx - mx))
    updatePos()
  end
  btn:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", onUpdate) end)
  btn:SetScript("OnDragStop",  function(self) self:SetScript("OnUpdate", nil) end)

  updatePos()
  M.minimap = btn

  -- square-map addons switch the shape with a new mask and often resize the
  -- map; one more look a second after login catches a late GetMinimapShape
  Minimap:HookScript("OnSizeChanged", refreshPos)
  if Minimap.SetMaskTexture then
    hooksecurefunc(Minimap, "SetMaskTexture", function()
      if C_Timer then C_Timer.After(0, refreshPos) else refreshPos() end
    end)
  end
  if C_Timer then C_Timer.After(1, refreshPos) end
end

-- Settings toggle: show/hide the button live, no /reload needed. Writes the
-- (previously orphaned) config.minimapHide flag that InitMinimap honors.
function M.SetMinimapShown(show)
  M.db.config.minimapHide = (not show) and true or nil
  if show then
    if btn then btn:Show() else M.InitMinimap() end
  elseif btn then
    btn:Hide()
  end
end

-- Addon compartment (modern client minimap drawer): same clicks as on the coin.
-- Replaces the fallback of Compat.lua, which only lists the commands.
function Midas_OnCompartmentClick(_, button)
  if button == "RightButton" and M.GoldTimerToggle then M.GoldTimerToggle(true); return end
  openWindow()
end

-- the coin goes up once the login has set up the saved config (Core.lua)
M.On("LOGIN", function() M.InitMinimap() end)
