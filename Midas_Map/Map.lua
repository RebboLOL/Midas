-- Midas Market map
-- Author: Rebo
--
-- The auction house as one picture: every item with a market is a tile, as
-- large as what is offered of it near the market price is worth, green where
-- it got cheaper and red where it got more expensive, in groups such as Herbs or
-- Enchanting. A tab, and a tile for the Start page.
--
-- Only reads: the prices and the offer book of the last full scan. The items
-- are worked out in small slices over many frames, once per scan, and only
-- after somebody looked at the map in this session.
local ADDON, S = ...
if not (MidasAPI and MidasAPI.Has and MidasAPI.Has("modules")) then return end

local L = S.Logic

local ID = "marketmap"
local SLICE = 5            -- milliseconds of work per frame
local BLIND = 40           -- items per frame where the client has no stopwatch
local STALE = 900          -- seconds after which a look works the map out again
local LADDER = 20          -- prices the stored offer book keeps per item

-- the version is the toc's (written with Midas' own when the release is built)
local VERSION = "?"
do
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  if get then
    local ok, v = pcall(get, ADDON, "Version")
    if ok and type(v) == "string" and v ~= "" then VERSION = v end
  end
end

local function say(text) print("Midas Market map: " .. text) end

local function has(feature)
  local ok, v = pcall(MidasAPI.Has, feature)
  return ok and v == true
end

local function api(name, ...)
  local f = MidasAPI[name]
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, ...)
  if ok then return v end
  return nil
end

-- ===== saved data: the three switches of the map ==============================
local DEF = { set = "mats", color = "d1", size = "near" }
local VALID = { set = { mats = true, all = true }, color = { d1 = true, d7 = true, fair = true },
                size = { near = true, equal = true } }

local function db()
  if type(MidasMapDB) ~= "table" then MidasMapDB = {} end
  return MidasMapDB
end

local function opt(key)
  local v = db()[key]
  if v ~= nil and VALID[key][v] then return v end
  return DEF[key]
end

-- ===== items: name, icon, quality =============================================
local waiting, waitN, rounds, namesGen = {}, 0, 0, 0

local function missing(id)
  if not waiting[id] then waiting[id] = true; waitN = waitN + 1 end
end

local function itemName(id)
  local nm
  if C_Item and C_Item.GetItemNameByID then nm = C_Item.GetItemNameByID(id) end
  if (not nm or nm == "") and GetItemInfo then nm = GetItemInfo(id) end
  if (not nm or nm == "") and MidasAPI.UI and MidasAPI.UI.ItemName then
    local ok, v = pcall(MidasAPI.UI.ItemName, tostring(id))
    if ok then nm = v end
  end
  if type(nm) == "string" and nm ~= "" then return nm end
  missing(id)
  return "Item #" .. id
end

local function instant(id)
  local fn = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not fn then return nil end
  local ok, _, _, _, _, icon, class, sub = pcall(fn, id)
  if ok then return icon, class, sub end
end

local function itemQuality(id)
  local q
  if C_Item and C_Item.GetItemQualityByID then
    local ok, v = pcall(C_Item.GetItemQualityByID, id)
    if ok then q = v end
  end
  if not q and GetItemInfo then q = select(3, GetItemInfo(id)) end
  if not q then missing(id) end
  return tonumber(q)
end

-- names and qualities the client did not have at hand: asked for, and the map
-- is drawn once more when they had time to arrive (three rounds at most)
local function loadNames()
  if waitN == 0 or rounds >= 3 or not (C_Timer and C_Timer.After) then return end
  rounds = rounds + 1
  local load = C_Item and C_Item.RequestLoadItemDataByID
  if load then for id in pairs(waiting) do pcall(load, id) end end
  waiting, waitN = {}, 0
  C_Timer.After(1.5, function()
    namesGen = namesGen + 1
    S.Page.Changed()
  end)
end

-- Shift, Ctrl or Alt held: the game's own item click (link to chat, dressing room)
local function modClick(id)
  local held = (IsShiftKeyDown and IsShiftKeyDown()) or (IsControlKeyDown and IsControlKeyDown())
    or (IsAltKeyDown and IsAltKeyDown())
  if not held then return false end
  if HandleModifiedItemClick then
    pcall(HandleModifiedItemClick, (GetItemInfo and select(2, GetItemInfo(id))) or ("item:" .. id))
  end
  return true
end

-- ===== the items of the map ===================================================
local items, gen = {}, 0      -- what is drawn, and how often it changed
local have                    -- the set they were worked out for
local state                   -- nil = never, "work", "ok", "noscan", "few"
local scanTs, doneAt          -- the offer book's scan; GetTime() of the last run
local dirty = true
local used = false            -- somebody looked at a map in this session
local job
local worker = CreateFrame("Frame")
worker:Hide()

local forever                 -- the client of WoW Forever
local function isForever()
  if forever == nil then
    local mk = api("GetMarket")
    if type(mk) ~= "table" then return false end
    forever = mk.client == "forever"
  end
  return forever
end

-- one item, nil = not on the map
local function examine(id, all)
  local _, class, sub = instant(id)
  local key = L.Group(id, class, sub, isForever())
  local g = key and L.GROUP[key]
  if not g or (g.extra and not all) then return nil end
  local d = api("GetDepth", id)
  if not d then return nil end
  job.book = job.book or d.ts
  if (d.listed or 0) < L.MIN_QTY or not d.levels[1] then return nil end
  local m = api("GetMarketInfo", id)
  if not (m and m.fair and m.current and m.fair > 0 and (m.days or 0) >= L.MIN_DAYS and m.lastDay) then return nil end
  local hist = api("GetHistory", id, 16) or {}
  return {
    id = id, group = key, cur = m.current, fair = m.fair,
    day = L.PriceBack(hist, m.lastDay, 1), week = L.PriceBack(hist, m.lastDay, 7),
    listed = d.listed,
    near = L.Near(d.levels, d.listed, m.fair, #d.levels >= LADDER, function() return api("GetSpread", id) end),
  }
end

local function finish()
  local j = job
  job = nil
  worker:Hide()
  items, have, scanTs, doneAt = j.out, j.set, j.book, GetTime()
  gen = gen + 1
  rounds = 0
  state = (#items > 0 and "ok") or (j.book and "few") or "noscan"
  S.Page.Changed()
end

local function step()
  if not job then worker:Hide(); return end
  if not job.keys then
    job.keys = api("GetItemKeys", true) or {}
    return                    -- the list alone is enough for one frame
  end
  local clock = debugprofilestop
  local t0, n = clock and clock(), 0
  local keys, all = job.keys, job.set == "all"
  while job.i <= #keys do
    local id = tonumber(keys[job.i])
    job.i = job.i + 1
    if id then
      local it = examine(id, all)
      if it then job.out[#job.out + 1] = it end
      n = n + 1
      if clock then
        if clock() - t0 >= SLICE then return end
      elseif n >= BLIND then return end
    end
  end
  finish()
end
worker:SetScript("OnUpdate", step)

local function start()
  dirty = false
  job = { set = opt("set"), i = 1, out = {} }
  state = "work"
  worker:Show()
end

-- a map is looked at: worked out if there is none, or none of the present
local function want()
  used = true
  if job and (job.set == "all" or opt("set") == "mats") and not dirty then return end
  local enough = have == "all" or have == opt("set")
  if dirty or not enough or not doneAt or GetTime() - doneAt > STALE then start() end
end

-- prices changed: at once for a map on the screen, else at the next look
local function changed()
  dirty = true
  if used and S.Page.Seen() then want(); S.Page.Changed() end
end

local function setOpt(key, v)
  if not (VALID[key] and VALID[key][v]) then return end
  db()[key] = v
  if used and S.Page.Seen() then want() end
  S.Page.Changed()
end

-- ===== joining Midas ==========================================================
local function openTab()
  local ui = MidasAPI.UI
  if not (ui and ui.OpenTab) then
    say("the Midas window is not loaded (Midas_UI).")
    return
  end
  ui.OpenTab(ID)
end

local function seg(id, key, title, desc, opts, tags)
  return { id = id, kind = "seg", title = title, desc = desc, opts = opts, def = DEF[key], tags = tags,
           get = function() return opt(key) end, set = function(v) setOpt(key, v) end }
end

local desc = {
  id = ID,
  name = "Market map",
  version = VERSION,
  author = "Rebo",
  api = 3,

  tab = {
    label = "Market map",
    Build = function(panel, ui) S.Page.Build(panel, ui) end,
    Refresh = function() S.Page.Refresh() end,
    OnShow = function() S.Page.OnShow() end,
    OnHide = function() S.Page.OnHide() end,
    Hint = function() return "Click: chart  \194\183  Right-click: menu  \194\183  Click a group's name: only this group" end,
    nav = {
      Capture = function() return { zoom = S.Page.GetZoom() } end,
      Restore = function(st) S.Page.Zoom(type(st) == "table" and st.zoom or nil) end,
      Title = function(st)
        local g = type(st) == "table" and st.zoom and L.GROUP[st.zoom]
        return g and ("Market map: " .. g.name) or "Market map"
      end,
    },
  },

  -- the tile on the Start page (Midas from 1.4.0 on)
  tile = has("tiles") and {
    title = "MARKET MAP", sizes = { 1, 2, 3 }, high = true, size = 2, tall = true,
    Build = function(frame, ui) S.Page.TileBuild(frame, ui) end,
    Refresh = function(frame, w, h) S.Page.TileRefresh(frame, w, h) end,
  } or nil,

  settings = {
    group = { name = "Market map",
              blurb = "The auction house as one picture: large tiles for what is worth most, green where it got cheaper, red where it got more expensive. The same switches stand on the tab; the tile on the Start page follows them." },
    options = {
      seg("items", "set", "Items", "Gear and recipes are mostly single pieces at high prices: with them on, materials get small.",
        { { key = "mats", label = "Mats + consumables" }, { key = "all", label = "+ Gear, recipes" } },
        { "treemap", "heatmap", "stock map", "gear", "recipes", "materials" }),
      seg("color", "color", "Color", "What green and red compare the price of now with: yesterday, a week ago or Fair.",
        { { key = "d1", label = "1 day" }, { key = "d7", label = "7 days" }, { key = "fair", label = "vs Fair" } },
        { "green", "red", "change", "gainers", "losers" }),
      seg("size", "size", "Tile size", "Market value: Fair times the units offered near the market price. Equal: every item the same.",
        { { key = "near", label = "Market value" }, { key = "equal", label = "Equal" } },
        { "area", "supply", "market cap" }),
    },
  },

  help = {
    { id = "about", title = "Market map",
      tags = { "treemap", "heatmap", "stock map", "overview", "market", "sectors", "gainers", "losers" },
      body = "The auction house as one picture. Every tile is an item of your last full scan, sorted into groups such as Herbs, Enchanting or Consumables.\n\n"
        .. "The color tells how the price moved: green got cheaper, red got more expensive, the stronger the color the more. Switch between 1 day, 7 days and the distance to Fair; the scale stands at the bottom right.\n\n"
        .. "Hover a tile for its tooltip and the numbers behind it, click it for its chart, right-click it for the item menu. Click the name of a group to see this group alone, and once more to go back.\n\n"
        .. "On the map are items with prices of at least 4 days and 5 units on offer. Small items that would be too tiny to read are left out; the line at the bottom says how many are shown.\n\n"
        .. "For the Start page there is a tile: right-click a card title there and pick Arrange tiles; 2x2 or 2x3 in its title row makes it two rows high. A click on a group's name shows that group alone right there, the tab keeps its own choice.",
      go = { { "Open the tab", { tab = ID } } } },
    { id = "area", title = "What the size of a tile means",
      tags = { "area", "size", "market cap", "supply", "overpriced", "offers" },
      body = "How much is on offer near the market price: the units listed up to 15% above Fair, times Fair. Offers far above that do not count, because hardly anybody buys them and they would only blow up the tile. "
        .. "Where even the cheapest offer is above Fair, the 15% start there, so an item in a price spike stays on the map.\n\n"
        .. "The auction house does not tell what was sold, so this is supply, not turnover. Large differences are softened, otherwise a few expensive items would fill the picture. With Equal every item gets the same size.",
      go = { { "Tile size", { setting = "size" } } } },
    { id = "cmd", title = "/midas marketmap", kind = "cmd", cmd = "/midas marketmap",
      body = "Opens the Market map tab." },
  },

  slash = {
    { verb = ID, help = "/midas marketmap  -  open the Market map tab", run = function() openTab() end },
  },

  events = {
    SCAN_COMPLETE = changed,
    IMPORT_COMPLETE = changed,
    SERVER_PRICES_LOADED = changed,
  },
}

S.core = {
  id = ID,
  opt = opt, setOpt = setOpt,
  want = want,
  items = function() return items end,
  gen = function() return gen end,
  namesGen = function() return namesGen end,
  state = function() return state end,
  scanTime = function() return scanTs end,
  name = itemName, quality = itemQuality, loadNames = loadNames,
  icon = function(id) return (instant(id)) end,
  modClick = modClick,
}

-- the parts of the module the tests reach
S._test = { step = step, desc = desc, job = function() return job end, dirty = function() return dirty end,
            used = function() return used end }

local ok, err, field = MidasAPI.RegisterModule(desc)
if not ok then say("could not join Midas (" .. tostring(err) .. ", " .. tostring(field) .. ").") end
