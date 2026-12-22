-- Midas – Mobs: what a kill is worth, learned from your own kills.
-- The game hands out no drop tables, so Midas keeps count itself: every corpse
-- you loot adds its items and coins to the creature's record, every kill of
-- your own that left nothing counts as an empty one. Value per kill = what the
-- recorded loot is worth today (auction house after the cut, or the merchant
-- where he pays more), divided by the kills.
-- Opt-in (Settings > Tooltips > Mob value, config.tooltipMob = "value" /
-- "drops"); switched off, this file listens to nothing and records nothing.
-- MidasDB.mobs = { [npcID] = { k = kills, c = copper, i = { [itemID] = count } } }
-- Settings > "Kills count for" (config.mobScope): the whole account (nil, the
-- table above), "faction" (this realm and faction) or "char" (this character);
-- the two narrower ones keep tables of their own in MidasDB.mobsBy[<key>].
-- Each choice counts for itself. The value always uses the prices of the
-- market you are on.
local ADDON, M = ...

local AH_CUT = 0.05
local MIN_KILLS = 5        -- fewer kills: the line says it is still learning
local TOP_DROPS = 3        -- "drops": the rows under the value line
local SEEN_MAX = 2000      -- corpses remembered in a session

local seen, seenN = {}, 0  -- [corpse guid] = "kill" (counted, not looted) / "loot" (recorded)

function M.MobScope()
  local cfg = M.db and M.db.config
  local v = cfg and cfg.mobScope
  return (v == "faction" or v == "char") and v or "account"
end

local function scopeKey()
  local scope = M.MobScope()
  if scope == "faction" then return "f:" .. tostring(M.RealmKey()) end
  if scope == "char" then return "c:" .. tostring(M.CharKey()) end
  return nil
end

-- the table of the chosen scope; make = create it when it is not there
local function store(make)
  if not M.db then return nil end
  local key = scopeKey()
  if not key then
    if type(M.db.mobs) ~= "table" then
      if not make then return nil end
      M.db.mobs = {}
    end
    return M.db.mobs
  end
  if type(M.db.mobsBy) ~= "table" then
    if not make then return nil end
    M.db.mobsBy = {}
  end
  if type(M.db.mobsBy[key]) ~= "table" then
    if not make then return nil end
    M.db.mobsBy[key] = {}
  end
  return M.db.mobsBy[key]
end

function M.MobsOn()
  local cfg = M.db and M.db.config
  local v = cfg and cfg.tooltipMob
  return (v == "value" or v == "drops") and v or nil
end

-- npc id of a creature guid ("Creature-0-1465-0-2105-448-000043F59F"), else nil
function M.MobID(guid)
  if type(guid) ~= "string" then return nil end
  local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
  if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
  return tonumber(id)
end

local function mark(guid, state)
  if not seen[guid] then
    if seenN >= SEEN_MAX then seen, seenN = {}, 0 end
    seenN = seenN + 1
  end
  seen[guid] = state
end

local function record(npc)
  local t = store(true)
  if not t then return nil end
  local r = t[npc]
  if type(r) ~= "table" then r = { k = 0, c = 0, i = {} }; t[npc] = r end
  if type(r.i) ~= "table" then r.i = {} end
  r.k, r.c = tonumber(r.k) or 0, tonumber(r.c) or 0
  return r
end

-- a kill of your own (or your pet's): counted once, loot or not
function M.MobKilled(guid)
  local npc = M.MobID(guid)
  if not npc or seen[guid] then return end
  local r = record(npc)
  if not r then return end
  r.k = r.k + 1
  mark(guid, "kill")
end

-- the loot of one corpse: items = { [itemID] = count }, copper
function M.MobLooted(guid, items, copper)
  local npc = M.MobID(guid)
  if not npc or seen[guid] == "loot" then return end
  local r = record(npc)
  if not r then return end
  if seen[guid] ~= "kill" then r.k = r.k + 1 end
  mark(guid, "loot")
  r.c = r.c + (copper or 0)
  for id, n in pairs(items or {}) do
    r.i[id] = (tonumber(r.i[id]) or 0) + n
  end
end

-- what one unit brings: the auction house at Fair after its cut, or the
-- merchant where he pays more (and for everything the AH does not trade)
function M.MobItemValue(id)
  local sell = select(11, M.GetItemInfo(id))
  sell = (type(sell) == "number" and sell > 0) and sell or 0
  local ah = 0
  local series = M.GetSeries and M.GetSeries(tostring(id))
  local m = series and M.Metrics and M.Metrics(series, tostring(id))
  if m and m.fair and m.fair > 0 and not (M.VendorPins and M.VendorPins(id)) then
    ah = math.floor(m.fair * (1 - AH_CUT))
  end
  return math.max(ah, sell)
end

-- value per kill in copper, the kills behind it, and the drops by what they
-- add per kill: { { id, perKill (count per kill), value (copper per kill) } }
function M.MobValue(npc)
  local t = store()
  local r = type(t) == "table" and t[tonumber(npc) or 0]
  if type(r) ~= "table" or (tonumber(r.k) or 0) < 1 then return nil end
  local k = r.k
  local total, drops = (tonumber(r.c) or 0) / k, {}
  for id, n in pairs(type(r.i) == "table" and r.i or {}) do
    local v = M.MobItemValue(id) * n / k
    total = total + v
    drops[#drops + 1] = { id = id, perKill = n / k, value = v }
  end
  table.sort(drops, function(a, b)
    if a.value ~= b.value then return a.value > b.value end
    return a.id < b.id
  end)
  return math.floor(total + 0.5), k, drops, (tonumber(r.c) or 0) / k
end

-- the rows of the unit tooltip: { "double", l, r, r1, g1, b1, r2, g2, b2 } / { "line", t, r, g, b }
function M.MobTipRows(npc)
  local mode = M.MobsOn()
  if not mode then return nil end
  local total, k, drops, coin = M.MobValue(npc)
  if not total then return nil end
  local rows = {}
  rows[#rows + 1] = { "line", " " }
  rows[#rows + 1] = { "double", "|cffE8B44AMidas|r", "~" .. M.MoneyTip(total) .. " per kill",
    0.91, 0.70, 0.29, 0.91, 0.70, 0.29 }
  local from = string.format("from %d of your kills", k)
  if k == 1 then from = "from 1 of your kills" end
  if k < MIN_KILLS then from = from .. " \194\183 still learning" end
  rows[#rows + 1] = { "line", from, 0.78, 0.76, 0.70 }
  if mode == "drops" then
    local shown = 0
    for i = 1, #drops do
      local d = drops[i]
      if shown >= TOP_DROPS or d.value < 1 then break end
      local name, _, q = M.GetItemInfo(d.id)
      local rate = (d.perKill >= 1) and string.format("%.1fx", d.perKill)
        or string.format("~%.0f%%", math.max(1, d.perKill * 100))
      local col = name and q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
      local label = name or ("item " .. tostring(d.id))
      if col and col.hex then label = col.hex .. label .. "|r" end
      rows[#rows + 1] = { "double", "  " .. label .. "  " .. rate, M.MoneyTip(math.floor(d.value + 0.5)),
        0.78, 0.76, 0.70, 0.78, 0.76, 0.70 }
      shown = shown + 1
    end
    if coin and coin >= 1 then
      rows[#rows + 1] = { "double", "  Coins", M.MoneyTip(math.floor(coin + 0.5)), 0.78, 0.76, 0.70, 0.78, 0.76, 0.70 }
    end
  end
  return rows
end

-- kills on record: creatures, kills
function M.MobStats()
  local t = store()
  local n, k = 0, 0
  for _, r in pairs(type(t) == "table" and t or {}) do
    if type(r) == "table" then n = n + 1; k = k + (tonumber(r.k) or 0) end
  end
  return n, k
end

-- drops the kills of the chosen scope; the other scopes keep theirs
function M.MobsForget()
  if M.db then
    local key = scopeKey()
    if not key then M.db.mobs = {}
    elseif type(M.db.mobsBy) == "table" then M.db.mobsBy[key] = nil end
  end
  seen, seenN = {}, 0
end

-- ===== recording ============================================================
local LOOT_MONEY = 2   -- GetLootSlotType: 1 item, 2 money, 3 currency

-- every corpse behind the open loot window; a slot names its sources as
-- guid, count pairs (for coins the count is the amount in copper)
local function readLoot()
  if not (GetNumLootItems and GetLootSourceInfo) then return end
  if IsFishingLoot and IsFishingLoot() then return end
  local by = {}
  for slot = 1, GetNumLootItems() or 0 do
    local kind = GetLootSlotType and GetLootSlotType(slot)
    local link = GetLootSlotLink and GetLootSlotLink(slot)
    local id = link and tonumber(link:match("item:(%d+)"))
    local src = { GetLootSourceInfo(slot) }
    for j = 1, #src, 2 do
      local guid, n = src[j], tonumber(src[j + 1]) or 0
      if type(guid) == "string" and M.MobID(guid) then
        local b = by[guid]
        if not b then b = { items = {}, copper = 0 }; by[guid] = b end
        if kind == LOOT_MONEY then b.copper = b.copper + n
        elseif id and n > 0 then b.items[id] = (b.items[id] or 0) + n end
      end
    end
  end
  for guid, b in pairs(by) do M.MobLooted(guid, b.items, b.copper) end
end

local function onCombat()
  if not CombatLogGetCurrentEventInfo then return end
  local _, sub, _, src, _, _, _, dst = CombatLogGetCurrentEventInfo()
  if sub ~= "PARTY_KILL" or not src then return end
  -- in a group the corpse may be someone else's to loot: only looted ones count
  if IsInGroup and IsInGroup() then return end
  if src == UnitGUID("player") or src == UnitGUID("pet") then M.MobKilled(dst) end
end

local ev = CreateFrame("Frame")
local listening = false
ev:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then M.MobsApply() return end
  if not M.MobsOn() then return end
  if event == "COMBAT_LOG_EVENT_UNFILTERED" then pcall(onCombat)
  else pcall(readLoot) end
end)

-- Settings call this after the option changed; also at login
function M.MobsApply()
  local on = M.MobsOn() and true or false
  if on == listening then return end
  listening = on
  if on then
    M.SafeRegister(ev, "LOOT_READY")
    M.SafeRegister(ev, "LOOT_OPENED")
    -- kills without loot come from the combat log; where the client keeps it
    -- from addons (Compat.lua M.HAS_CLEU) only looted corpses count
    if M.HAS_CLEU then M.SafeRegister(ev, "COMBAT_LOG_EVENT_UNFILTERED") end
  else
    ev:UnregisterEvent("LOOT_READY")
    ev:UnregisterEvent("LOOT_OPENED")
    if M.HAS_CLEU then ev:UnregisterEvent("COMBAT_LOG_EVENT_UNFILTERED") end
  end
end
M.SafeRegister(ev, "PLAYER_LOGIN")
