-- Midas – Modules: the tab registry of the window. Every tab comes in through
-- M.RegisterTab: the nine core tabs keep their index and name (M.TAB, M.TABS),
-- module tabs get an index from 10 on and sit in the bar behind the core
-- tabs, in front of Settings and Help, until the player arranges the tabs (Tab layout below:
-- bar, "More" or off, in an order of the player's own). Calls into a module's tab run through M.ModuleCall
-- (Core.lua, module handles): an error counts, shows an error card in the
-- tab's panel and never stops the window; ten errors stop the module.
-- At the end of the file: the modules of other addons (MidasAPI.RegisterModule
-- in API.lua queues them, this file builds them) and MidasAPI.UI, the widget
-- kit those modules get.
local ADDON, M = ...
M = M.__midas; if not M then return end
local T = M.Theme
local C = T.C

-- M.RegisterTab(desc) -> index | nil, err
-- desc = {
--   id      = "Ledger",            -- unique name; core: the TABS names
--   index   = 5,                   -- core only (1..9); omitted = next free from 10
--   label   = "Ledger (beta)",     -- tab text (default id)
--   module  = "ledger",            -- owner; "core" for the nine core tabs
--   build   = function(panel) end, -- builds into M.panels[index]
--   refresh = function() end,      -- RefreshUI branch of this tab
--   hint    = "text" | function() return text end,  -- footer hint (RefreshUI)
--   onShow  = function() end,      -- called when the tab is selected
--   onHide  = function() end,      -- called when another tab is selected
--   hideOnSwitch = true,           -- onHide runs on every tab switch (popups that
--                                  -- may stand over any tab), once per switch
--   lazy    = true|false,          -- default false for 1..9, true from 10
--   order   = number,              -- place in the "More" menu (default: registration order),
--                                  -- until the player arranges the tabs
--   nav     = { capture = fn() -> state, restore = fn(state), title = fn(state) -> text },
--             -- the Back pill (Nav.lua) remembers and restores the tab's place
--   scan    = entry,               -- Quick Scan source, goes to M.ScanSource(id, entry)
-- }
-- err: "desc", "id", "index", "reserved", "taken", "unknown module", "disabled", "<field>"
-- M.TabDesc(i | id) -> desc | nil   (nil for an empty place and a stopped module)
-- A core tab (module = "core") runs without pcall, like before. A built-in
-- module may take the core index of its tab name (Ledger 5, Crafting 7).
local CORE_N = 9
local FIRST_MODULE = 10
local DEFAULT_HINT = "/midas scan to update   \194\183   /midas help lists every command"

local tabs = {}           -- [index] = desc
local byId = {}           -- [id] = desc
local nextIndex = FIRST_MODULE
local seq = 0
local missingSaid = {}    -- empty core places already named in the chat
local more                -- the "More" button of the tab bar

local function isFn(v) return v == nil or type(v) == "function" end

-- a desc the window may use: registered and its module still running
local function live(d)
  return d and not (d.handle and d.handle.disabled) and d or nil
end

function M.TabDesc(key)
  if type(key) == "number" then return live(tabs[key]) end
  if type(key) == "string" then return live(byId[key]) end
  return nil
end

-- every live module tab from index 10 on, in "More" menu order
local function moduleTabs()
  local out = {}
  for i = FIRST_MODULE, nextIndex - 1 do
    local d = live(tabs[i])
    if d then out[#out + 1] = d end
  end
  table.sort(out, function(a, b)
    if a.order ~= b.order then return a.order < b.order end
    return a.seq < b.seq
  end)
  return out
end
M.ModuleTabs = moduleTabs

-- the open window shows the tab of module h (of another addon - a built-in
-- tab is nobody's here): the one place where a call of h's bound kit without
-- a callback behind it (a timer, a frame script of h) may move the window
-- (UI.lua M.SelectTab, Nav.lua M.ModuleMayNavigate)
function M.ModuleTabShown(h)
  if type(h) ~= "table" or h.builtin then return false end
  if not (M.frame and M.frame:IsShown()) then return false end
  local d = live(tabs[M.curTab or 0])
  return (d and d.handle == h and not d.handle.builtin) and true or false
end

-- a module callback through its handle (Core.lua M.ModuleCall: error count,
-- stop after 10); without M.ModuleCall a plain pcall that reports the error
local function pack(...) return { n = select("#", ...), ... } end
local owner               -- the handle whose callback runs right now
local function mcall(h, fn, ...)
  local prev = owner
  owner = h
  local res
  if M.ModuleCall then res = pack(M.ModuleCall(h, fn, ...))
  else
    res = pack(pcall(fn, ...))
    if not res[1] and geterrorhandler then pcall(geterrorhandler(), res[2]) end
  end
  owner = prev
  return unpack(res, 1, res.n)
end
-- the same for a callback that answers the player (a menu row, a widget the
-- player used): M.ModuleAct, the module may open a tab
local function mact(h, fn, ...)
  if not M.ModuleAct then return mcall(h, fn, ...) end
  local prev = owner
  owner = h
  local res = pack(M.ModuleAct(h, fn, ...))
  owner = prev
  return unpack(res, 1, res.n)
end

-- the module whose callback runs right now (nil: core code); M.SelectTab
-- holds back a tab switch asked from inside one. M.ModuleCaller (Core.lua)
-- knows every module callback (tabs, settings, help, verbs, events, menus)
-- and the navigating calls of MidasAPI.UI (then true)
function M.TabCallOwner()
  if M.ModuleCaller then return M.ModuleCaller() end
  return owner
end

-- a fault of module h outside its own code (a tab switch in a loop): counts
-- like an error of its callbacks, the 10th stops the module - except while a
-- hidden widget of h runs its callback on its own (a script of h set a text,
-- "clicked" it): a wish to navigate from there is dropped quietly
local quietFor = setmetatable({}, { __mode = "k" })   -- handle -> depth
function M.TabFault(h, msg)
  if h and (quietFor[h] or 0) > 0 then return end
  if h then mcall(h, function() error(msg, 0) end) end
end

-- a call into the tab's code: core directly, a module through its handle
local function call(d, fn, ...)
  if not fn then return true end
  if d.handle then return mcall(d.handle, fn, ...) end
  return true, fn(...)
end

-- ===== Error card ===========================================================
-- Title, the first line of the error and where to look; it covers the top of
-- the tab's panel until the tab works again.
local function firstLine(err)
  return (tostring(err or "?"):match("^[^\n]*"))
end

local function showCard(d, err, what)
  local p = M.panels and M.panels[d.index]
  if not p then return end
  local card = d.card
  if not card then
    card = T.Surface(p, "bg1", "border")
    card:SetPoint("TOPLEFT", 4, -8); card:SetPoint("TOPRIGHT", -4, -8)
    card:SetHeight(84)
    card:SetFrameLevel((p:GetFrameLevel() or 1) + 40)
    card.title = T.Text(card, T.SIZE.h2, "red", T.FONT_SEMI)
    card.title:SetPoint("TOPLEFT", 14, -12); card.title:SetPoint("RIGHT", -14, 0)
    card.title:SetJustifyH("LEFT")
    card.err = T.Text(card, T.SIZE.small, "text")
    card.err:SetPoint("TOPLEFT", card.title, "BOTTOMLEFT", 0, -8); card.err:SetPoint("RIGHT", -14, 0)
    card.err:SetJustifyH("LEFT")
    card.err:SetWordWrap(false)
    card.tip = T.Text(card, T.SIZE.small, "sub")
    card.tip:SetPoint("TOPLEFT", card.err, "BOTTOMLEFT", 0, -8); card.tip:SetPoint("RIGHT", -14, 0)
    card.tip:SetJustifyH("LEFT")
    d.card = card
  end
  card.title:SetText((d.label or d.id) .. ": " .. (what or "error"))
  card.err:SetText((firstLine(err):gsub("|", "||")))
  card.tip:SetText("/midas modules lists the module and its errors.")
  card.what = what
  card:Show()
end

local function hideCard(d, what)
  if d.card and d.card:IsShown() and (what == nil or d.card.what == what) then d.card:Hide() end
end

-- ===== Panels and building ==================================================
local function newPanel(i)
  if not (M.frame and M.panels) or M.panels[i] then return end
  local p = CreateFrame("Frame", nil, M.frame)
  p:SetPoint("TOPLEFT", 14, -92)
  p:SetPoint("BOTTOMRIGHT", -14, 42)
  p:Hide()
  M.panels[i] = p
end

-- the panels of the module tabs (EnsureUI, after the nine core panels)
function M.TabPanels()
  for i = FIRST_MODULE, nextIndex - 1 do newPanel(i) end
end

-- build one tab into its panel, once; false when it failed
function M.TabBuild(i)
  local d = tabs[i]
  if not d or d.built then return d ~= nil and not d.failed end
  if not (M.panels and M.panels[i]) then return false end
  d.built = true
  if not d.handle then
    d.build(M.panels[i])
    return true
  end
  local ok, err = mcall(d.handle, d.build, M.panels[i])
  if not ok then
    d.failed = true
    showCard(d, err, "could not be built")
  end
  return ok
end

-- lazy tabs are built the first time they are selected
function M.TabEnsureBuilt(i)
  local d = tabs[i]
  if d and not d.built then return M.TabBuild(i) end
  return d ~= nil and not d.failed
end

-- EnsureUI: the module tabs that are not lazy, in index order
function M.TabBuildEager()
  for i = FIRST_MODULE, nextIndex - 1 do
    local d = live(tabs[i])
    if d and not d.lazy then M.TabBuild(i) end
  end
end

-- ===== Calls from the window ================================================
-- the footer hint of tab i
function M.TabHint(i)
  local d = live(tabs[i])
  local h = d and d.hint
  if type(h) == "string" then return h end
  if type(h) == "function" then
    local ok, txt = call(d, h)
    if ok and type(txt) == "string" then return txt end
  end
  return DEFAULT_HINT
end

-- the RefreshUI branch of tab i
function M.TabRefresh(i)
  local d = live(tabs[i])
  if not (d and d.refresh) or d.failed or not d.built then return end
  if not d.handle then d.refresh(); return end
  local ok, err = mcall(d.handle, d.refresh)
  if ok then hideCard(d, "refresh failed") else showCard(d, err, "refresh failed") end
end

-- the tab being left: its onHide; true when it had one
function M.TabLeave(i)
  local d = i and tabs[i]
  if not (d and d.onHide) or (d.handle and d.handle.disabled) then return false end
  call(d, d.onHide)
  return true
end

-- every switch (M.SelectTab), after TabLeave: the tabs whose popups may stand
-- over any tab close them (hideOnSwitch), in index order; `except` = the tab
-- whose onHide ran already. The Crafting switch closes them too (UI.lua).
function M.TabHidePopups(except)
  for i = 1, nextIndex - 1 do
    local d = live(tabs[i])
    if d and d.hideOnSwitch and d.onHide and i ~= except then call(d, d.onHide) end
  end
end

-- the tab just selected: its onShow
function M.TabShow(i)
  local d = live(tabs[i])
  if d and d.onShow and d.built and not d.failed then call(d, d.onShow) end
end

-- M.SelectTab on an empty core place or a stopped module's tab: say once
-- which addon is missing, or how the stopped module runs again
function M.TabMissing(i)
  local d = tabs[i]
  if d and d.handle and d.handle.disabled then
    local key = "stopped" .. tostring(i)
    if missingSaid[key] then return end
    missingSaid[key] = true
    M.Print((d.label or d.id) .. " stopped after errors - /midas modules reset " .. d.handle.id .. ".")
    return
  end
  local name = M.TABS and M.TABS[i]
  if not name or missingSaid[i] then return end
  missingSaid[i] = true
  M.Print(name .. " is not loaded - enable Midas_" .. name:gsub("%s", "") .. " in the addon list, or restart the game after an update.")
end

-- the Back pill (Nav.lua): what = "capture" | "restore" | "title"
function M.TabNav(i, what, ...)
  local d = live(tabs[i])
  local fn = d and d.nav and d.nav[what]
  if not fn then return nil end
  local ok, v = call(d, fn, ...)
  if ok then return v end
  return nil
end

-- ===== Tab layout ===========================================================
-- The player decides where each tab sits: in the bar, in the "More" menu or
-- off (no button and no menu row; a jump from another tab, a command or the
-- Back pill still opens it, and while it is shown "More" carries its name).
-- Saved as MidasDB.config.tabLayout = { v = 1, order = { "<id>", ... },
-- place = { ["<id>"] = "bar" | "more" | "off" } }, keyed by the tab's id,
-- written with the player's first change and dropped again by a reset.
-- Without it the bar keeps its default: the core tabs in index order, then
-- the module tabs (a bar too full scrolls). Settings and Help are fixed: always
-- the last two tabs of the bar. An id the layout knows but nobody registered
-- (a module not loaded now, or stopped) stays in it and its tab comes back to
-- the same place; a tab the layout does not know takes its default place (a
-- core tab after the one before it, a module tab at the end of the free tabs).
-- Broken values are dropped while reading, never an error. The layout only
-- moves buttons: every tab keeps its index, its panel and its work.
local LAYOUT_V = 1
local FIXED = { Settings = true, Help = true }
local PLACES = { bar = true, more = true, off = true }
local unlocked = false        -- the bar takes drags (never saved)
local parts = {}              -- band, tray, ghost and mark of the unlocked bar
local drag                    -- { id, label } while a tab is dragged
local paintUnlock             -- below

local function conf() return M.db and M.db.config end
local function fixedTab(d) return d.index <= CORE_N and FIXED[d.id] == true end
local function defPlace() return "bar" end

-- the saved layout, cleaned; nil without one (or one of another version)
local function readLayout()
  local c = conf()
  local L = c and c.tabLayout
  if type(L) ~= "table" or L.v ~= LAYOUT_V then return nil end
  local order, seen, place = {}, {}, {}
  if type(L.order) == "table" then
    for _, id in ipairs(L.order) do
      if type(id) == "string" and id ~= "" and not seen[id] and not FIXED[id] then
        seen[id] = true
        order[#order + 1] = id
      end
    end
  end
  if type(L.place) == "table" then
    for id, p in pairs(L.place) do
      if type(id) == "string" and PLACES[p] and not FIXED[id] then place[id] = p end
    end
  end
  return { order = order, place = place }
end

-- every tab the window may show, in shown order: { d, place, fixed };
-- second value: a saved layout rules
local function arrange()
  local L = readLayout()
  local out, inList = {}, {}
  local function add(d, p, at)
    local e = { d = d, place = p }
    if at then table.insert(out, at, e) else out[#out + 1] = e end
    inList[d.id] = true
    return e
  end
  if L then
    for _, id in ipairs(L.order) do
      local d = live(byId[id])
      if d and not fixedTab(d) and not inList[id] then add(d, L.place[id] or defPlace(d)) end
    end
  end
  for i = 1, CORE_N do
    local d = live(tabs[i])
    if d and not fixedTab(d) and not inList[d.id] then
      local at
      if L then
        -- right after the nearest core tab before it, else at the front
        at = 1
        for j = i - 1, 1, -1 do
          local found
          for k, e in ipairs(out) do
            if e.d.index == j then found = k break end
          end
          if found then at = found + 1 break end
        end
      end
      add(d, L and L.place[d.id] or "bar", at)
    end
  end
  for _, d in ipairs(moduleTabs()) do
    if not inList[d.id] then add(d, L and L.place[d.id] or "bar") end
  end
  for i = 1, CORE_N do
    local d = live(tabs[i])
    if d and fixedTab(d) then add(d, "bar").fixed = true end
  end
  return out, L ~= nil
end

-- what the window shows now: the tabs of the "More" menu (placed there, or
-- spilled from a full bar) and the tabs with a button of their own
local function shownNow()
  local list, custom = arrange()
  local spilled = (custom and M.tabBar and M.tabBar.spilled) or {}
  local more, own = {}, {}
  for _, e in ipairs(list) do
    local i = e.d.index
    if e.place == "bar" and not spilled[i] then own[i] = true
    elseif e.place ~= "off" then more[#more + 1] = e.d end
  end
  return list, custom, more, own
end

-- the free tabs as { id, place } in order (what a change edits)
local function freeList()
  local out = {}
  for _, e in ipairs((arrange())) do
    if not e.fixed then out[#out + 1] = { id = e.d.id, place = e.place } end
  end
  return out
end
local function sigOf(list)
  local p = {}
  for _, e in ipairs(list) do p[#p + 1] = e.id .. "=" .. e.place end
  return table.concat(p, ",")
end

-- a short text of the shown layout (Settings watches it for a new layout)
function M.TabLayoutSig()
  local c = conf()
  return (c and c.tabLayout ~= nil and "1:" or "0:") .. sigOf(freeList())
end

-- store list (the free tabs in their new order) as the layout: ids of the
-- old layout that nobody registered now keep their place right after the
-- tab they followed, and their place
local function save(list)
  local c = conf()
  if not c then return false end
  local old = readLayout()
  local order, place, lead, after = {}, {}, {}, {}
  if old then
    local prev
    for _, id in ipairs(old.order) do
      if live(byId[id]) then prev = id
      elseif prev then after[prev] = after[prev] or {}; table.insert(after[prev], id)
      else lead[#lead + 1] = id end
    end
    for id, p in pairs(old.place) do
      if not live(byId[id]) then place[id] = p end
    end
  end
  local put = {}
  local function push(id)
    if not put[id] then put[id] = true; order[#order + 1] = id end
  end
  for _, id in ipairs(lead) do push(id) end
  for _, e in ipairs(list) do
    push(e.id)
    place[e.id] = e.place
    for _, id in ipairs(after[e.id] or {}) do push(id) end
  end
  for _, ids in pairs(after) do
    for _, id in ipairs(ids) do push(id) end
  end
  c.tabLayout = { v = LAYOUT_V, order = order, place = place }
  M.Fire("CONFIG_CHANGED", "tabLayout")
  return true
end
-- save when list differs from what is shown now
local function change(list)
  if sigOf(list) == sigOf(freeList()) then return false end
  return save(list)
end

-- M.TabLayout() -> every tab in shown order:
--   { id, index, label, place = "bar" | "more" | "off", fixed, builtin, origin, own }
--   own = it has a button of its own in the bar now (not spilled)
function M.TabLayout()
  local list, _, _, own = shownNow()
  local out = {}
  for _, e in ipairs(list) do
    local d = e.d
    local builtin = (not d.handle) or d.handle.builtin
    out[#out + 1] = { id = d.id, index = d.index, label = d.label, place = e.place, fixed = e.fixed or nil,
      builtin = builtin and true or false, origin = builtin and "Built in" or (d.handle.name or d.module),
      own = own[d.index] or false }
  end
  return out
end

-- M.TabSetPlace(id, "bar" | "more" | "off") -> changed; the tab keeps its place in the order
function M.TabSetPlace(id, place)
  if not PLACES[place] then return false end
  local list = freeList()
  for _, e in ipairs(list) do
    if e.id == id then
      if e.place == place then return false end
      e.place = place
      return change(list)
    end
  end
  return false
end

-- M.TabMove(id, place, before) -> changed: the tab goes to place; in the bar
-- right before the tab before (nil: at the end of the bar), elsewhere at the
-- end (it keeps its spot when it stays in its place). before = id itself: the
-- tab stays where it is (a drop onto its own place changes nothing)
function M.TabMove(id, place, before)
  if not PLACES[place] then return false end
  local list = freeList()
  local from
  for k, e in ipairs(list) do if e.id == id then from = k end end
  if not from then return false end
  local e = table.remove(list, from)
  local was = e.place
  e.place = place
  local at
  if before == id then
    at = from
  elseif before then
    for k, x in ipairs(list) do if x.id == before then at = k end end
  end
  if not at then
    if place == "bar" then
      at = 1
      for k, x in ipairs(list) do if x.place == "bar" then at = k + 1 end end
    elseif was == place then
      at = from
    else
      at = #list + 1
    end
  end
  table.insert(list, at, e)
  return change(list)
end

-- M.TabStep(id, dir) -> changed: one place up (-1) or down (+1) in the order
function M.TabStep(id, dir)
  local list = freeList()
  for k, e in ipairs(list) do
    if e.id == id then
      local j = k + ((dir or 0) < 0 and -1 or 1)
      if j < 1 or j > #list then return false end
      list[k], list[j] = list[j], list[k]
      return change(list)
    end
  end
  return false
end

-- back to the bar of a fresh install: the saved layout goes (nil)
function M.TabLayoutReset()
  local c = conf()
  if not (c and c.tabLayout ~= nil) then return false end
  c.tabLayout = nil
  M.Fire("CONFIG_CHANGED", "tabLayout")
  return true
end

-- ===== Window start =========================================================
-- config.tabStart = "first" (nil) | "last": the first open of a session shows
-- the first tab of the bar, or the tab shown last (config.tabLast = its id,
-- written on every switch while "last" is chosen; gone = like "first")
function M.TabStartIndex()
  local c = conf()
  if c and c.tabStart == "last" and type(c.tabLast) == "string" then
    local d = live(byId[c.tabLast])
    if d then return d.index end
  end
  for _, e in ipairs((arrange())) do
    if e.place == "bar" then return e.d.index end
  end
  return 1
end

-- UI.lua selectTab: the tab just shown
function M.TabNoteShown(i)
  local c = conf()
  if not (c and c.tabStart == "last") then return end
  local d = live(tabs[i])
  if d then c.tabLast = d.id end
end

-- "first" | "last" (Settings); "last" starts from the tab shown now
function M.SetTabStart(v)
  local c = conf()
  if not c then return end
  if v == "last" then
    c.tabStart = "last"
    local d = live(tabs[M.curTab or 0])
    c.tabLast = d and d.id or nil
  else
    c.tabStart, c.tabLast = nil, nil
  end
  M.Fire("CONFIG_CHANGED", "tabStart")
end
-- ===== "More" ===============================================================
-- The menu of the "More" button lists the tabs placed there (a bar with more
-- tabs than room scrolls instead); while a tab without a button of its own is shown
-- (a module tab of the default bar, a tab placed in "More" or off) the button
-- carries its name, marked active. Without a saved layout it stands at the
-- end of the bar, with one between the free tabs and Settings.
local tabMenu                 -- below
local function moreClick(self, mouse)
  if mouse == "RightButton" then tabMenu(nil); return end
  local _, _, list = shownNow()
  -- nothing else in it: the shown tab without a button of its own (the one
  -- the button is named after), marked
  if #list == 0 then
    local cur = live(tabs[M.curTab or 0])
    if cur then list = { cur } end
  end
  local rows = {}
  for _, d in ipairs(list) do
    local i = d.index
    rows[#rows + 1] = { label = d.label, on = (M.curTab == i), fn = function()
      if M.NavClear then M.NavClear() end
      M.SelectTab(i)
    end }
  end
  if M.ActionMenu then M.ActionMenu("More", rows) end
end

local function updateBar()
  local bar = M.tabBar
  if not bar.layoutHooked then
    bar.layoutHooked = true
    bar.onSpill = function() M.UpdateMoreTab() end
    bar.onLaid = function() if unlocked and paintUnlock then paintUnlock() end end
    bar.onRight = function(i) tabMenu(i) end
  end
  local list, custom = arrange()
  local moved = false
  if bar.SetTabs then
    -- the default bar with module tabs is a list as well: they follow the
    -- core tabs, in front of Settings and Help
    if custom or #moduleTabs() > 0 then
      local shown, nFree, anyModule = {}, 0, false
      for _, e in ipairs(list) do
        if e.place == "bar" then
          shown[#shown + 1] = { index = e.d.index, label = e.d.label, free = (not e.fixed) or nil }
          if not e.fixed then nFree = nFree + 1 end
          if e.d.index >= FIRST_MODULE then anyModule = true end
        end
      end
      -- a bar too wide for its room scrolls (Theme.lua, carousel); no tab
      -- leaves it for "More" on its own
      moved = bar:SetTabs(shown, nFree, anyModule)
    else
      moved = bar:SetTabs(nil)
    end
  end
  local _, _, inMore, own = shownNow()
  local cur = live(tabs[M.curTab or 0])
  local away = (cur and not own[cur.index]) and true or false
  local need = #inMore > 0 or away
  if not need and not more then
    if moved and M.FitTabBar then M.FitTabBar() end
    return
  end
  if not more then more = bar:AddButton("More", moreClick) end
  local was = not more.hidden
  more:SetLabel(away and cur.label or "More")
  more:SetActive(away)
  more:SetShownInBar(need)
  if moved or was ~= need or away ~= more._wasModule then
    if M.FitTabBar then M.FitTabBar() end
  end
  more._wasModule = away
  M.moreTab = more
end

local inUpdate, again = false, false
function M.UpdateMoreTab()
  local bar = M.tabBar
  if not (bar and bar.AddButton) then return end
  -- a bar that spills tabs while it is laid out asks again: one more round
  if inUpdate then again = true; return end
  inUpdate = true
  local ok, err
  for _ = 1, 3 do
    again = false
    ok, err = pcall(updateBar)
    if not ok or not again then break end
  end
  inUpdate = false
  if not ok then error(err, 0) end
  if unlocked and paintUnlock then paintUnlock() end
end

-- ===== Arranging the tabs ===================================================
-- Right-click on a tab or on "More": "Arrange tabs" (unlocks the bar) and,
-- for a free tab, where else it may sit. Unlocked (M.TabsUnlock(true); /midas
-- tabs, Settings > Interface, the menu): a band in the window header says so
-- (Reset order, Done), the free tabs show a grip and a frame, and under the
-- bar two trays list the tabs in "More" and the hidden ones as chips. Drag a
-- tab (left button) to a place in the bar, onto "More" or its tray, or onto
-- the "Hidden" tray; a drop anywhere else does nothing. Settings and Help
-- cannot be picked up and nothing lands behind them. A click without a drag
-- still opens the tab. The bar locks again with Done, with the window (Esc
-- closes it) and never stays unlocked across sessions. Nothing here runs in
-- protected code, so combat changes nothing.
local function entryOf(id)
  for _, e in ipairs((arrange())) do
    if e.d.id == id then return e end
  end
end

tabMenu = function(i)
  local rows = { { label = "Arrange tabs", on = unlocked, fn = function() M.TabsUnlock(not unlocked) end } }
  local d = i and live(tabs[i])
  local e = d and entryOf(d.id)
  if e and not e.fixed then
    local id = d.id
    if e.place ~= "bar" then rows[#rows + 1] = { label = "Show in bar", fn = function() M.TabSetPlace(id, "bar") end } end
    if e.place ~= "more" then rows[#rows + 1] = { label = "Move to More", fn = function() M.TabSetPlace(id, "more") end } end
    if e.place ~= "off" then rows[#rows + 1] = { label = "Hide tab", fn = function() M.TabSetPlace(id, "off") end } end
  end
  if M.ActionMenu then return M.ActionMenu(d and d.label or "Tabs", rows) end
end
M.TabMenu = tabMenu

local function textW(fs) return math.ceil((fs:GetStringWidth() or 0)) end

-- where a drag would land now: { place, before = id | nil } or nil
local function dropTarget()
  local p = parts
  if p.hidden and p.hidden:IsMouseOver() then return { place = "off", zone = p.hidden } end
  if (p.more and p.more:IsMouseOver()) or (more and not more.hidden and more:IsMouseOver()) then
    return { place = "more", zone = p.more }
  end
  local bar = M.tabBar
  if not (bar and bar.frame:IsMouseOver()) then return nil end
  -- the free tabs the bar shows, in order; tail = the first free tab a full
  -- bar moved to "More": a drop behind the last shown tab lands in front of
  -- it (where the mark is), not behind every spilled tab
  local row, tail = {}, nil
  for _, e in ipairs((arrange())) do
    local b = bar.buttons[e.d.index]
    if e.place == "bar" and b and b._vis then row[#row + 1] = { e = e, b = b }
    elseif e.place == "bar" and not e.fixed and not tail and bar.spilled[e.d.index] then tail = e.d.id end
  end
  local x = GetCursorPosition and GetCursorPosition()
  local s = UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale() or 1
  if x then x = x / (s or 1) end
  local lastFree
  for k, r in ipairs(row) do
    if not r.e.fixed then lastFree = r end
    if r.b:IsMouseOver() then
      -- Settings and Help: the drop goes in front of them
      if r.e.fixed then return { place = "bar", before = tail, markAfter = lastFree and lastFree.b, markBefore = r.b } end
      local cx = r.b.GetCenter and r.b:GetCenter()
      if x and cx and x > cx then
        local nxt = row[k + 1]
        local before = (nxt and not nxt.e.fixed) and nxt.e.d.id or tail
        return { place = "bar", before = before, markAfter = r.b }
      end
      return { place = "bar", before = r.e.d.id, markBefore = r.b }
    end
  end
  -- over the bar but over no button: in a gap of the row the drop goes in
  -- front of the gap's right neighbour (the first button whose centre lies
  -- right of the pointer; the gap next to the dragged tab is its own place);
  -- right of the last free tab, or in front of Settings, at the end of the
  -- free tabs. Where the pointer cannot be placed in the row, nothing lands.
  if not x then return nil end
  for _, r in ipairs(row) do
    local cx = r.b.GetCenter and r.b:GetCenter()
    if not cx then return nil end
    if cx > x then
      if r.e.fixed then break end
      return { place = "bar", before = r.e.d.id, markBefore = r.b }
    end
  end
  return { place = "bar", before = tail, markAfter = lastFree and lastFree.b }
end

-- the mark of the landing spot: a line in the bar, or the tray lit up
local function showMark(t)
  local p = parts
  if p.more then p.more.lit:SetShown(t ~= nil and t.zone == p.more) end
  if p.hidden then p.hidden.lit:SetShown(t ~= nil and t.zone == p.hidden) end
  local m = p.mark
  if not m then return end
  local at = t and t.place == "bar" and (t.markBefore or t.markAfter)
  if not at then m:Hide(); return end
  m:ClearAllPoints()
  if t.markBefore then
    m:SetPoint("TOPRIGHT", t.markBefore, "TOPLEFT", -1, -2)
    m:SetPoint("BOTTOMRIGHT", t.markBefore, "BOTTOMLEFT", -1, 2)
  else
    m:SetPoint("TOPLEFT", t.markAfter, "TOPRIGHT", 1, -2)
    m:SetPoint("BOTTOMLEFT", t.markAfter, "BOTTOMRIGHT", 1, 2)
  end
  m:Show()
end

local function dragEnd()
  drag = nil
  local p = parts
  if p.ghost then p.ghost.up = 0; p.ghost:Hide() end
  showMark(nil)
end

local function dragStart(i)
  if not unlocked then return end
  local d = live(tabs[i or 0])
  if not d or fixedTab(d) then return end
  drag = { id = d.id, label = d.label }
  GameTooltip:Hide()
  local g = parts.ghost
  if g then
    g.fs:SetText(d.label)
    g:SetWidth(textW(g.fs) + 20)
    g.up = 0
    g:Show()
  end
end

local function dragStop()
  local dr = drag
  if not dr then return end
  local t = dropTarget()
  dragEnd()
  if t then M.TabMove(dr.id, t.place, t.before) end
end
M.TabDragStart, M.TabDragStop = dragStart, dragStop

-- a click on a tab chip: like a click on the tab; right: the tab's menu
local function chipClick(self, mouse)
  local i = self.tabIndex
  if not i then return end
  if mouse == "RightButton" then tabMenu(i); return end
  if M.NavClear then M.NavClear() end
  M.SelectTab(i)
end

-- The band in the header while the tabs or the Start tiles are unlocked:
-- title, note, Reset (two clicks) and Done; one owner at a time.
-- M.UnlockBand(owner, spec) shows it for owner (spec = { title, note, reset,
-- onReset, onDone }); M.UnlockBand(owner) takes it away again (only its own).
-- The header status and the Back pill give it room while it shows.
local band = { }
local function bandFrame()
  local f = M.frame
  if band.f or not f then return band.f end
  local b = T.Surface(f, "bg2", "accent")
  b:SetFrameLevel((f:GetFrameLevel() or 1) + 30)
  b:SetPoint("TOPRIGHT", f, "TOPRIGHT", -42, -9)
  b:SetHeight(30)
  b.title = T.Text(b, T.SIZE.small, "accent", T.FONT_SEMI)
  b.note = T.Text(b, T.SIZE.small, "sub")
  b.done = T.Button(b, "Done", 64, 22)
  b.done:SetScript("OnClick", function()
    local sp = band.spec
    if sp and sp.onDone then sp.onDone() end
  end)
  b.reset = T.Button(b, "Reset order", 100, 22)
  b.reset:SetScript("OnClick", function(self)
    local sp = band.spec
    if not sp then return end
    local now = GetTime and GetTime() or 0
    if self.armedAt and now - self.armedAt < 5 then
      self.armedAt = nil
      self.text:SetText(sp.reset)
      if sp.onReset then sp.onReset() end
    else
      self.armedAt = now
      self.text:SetText("Click again")
      if C_Timer then
        C_Timer.After(5, function()
          if self.armedAt == now then self.armedAt = nil; self.text:SetText(band.spec and band.spec.reset or "") end
        end)
      end
    end
  end)
  b:Hide()
  band.f = b
  return b
end

function M.UnlockBand(owner, spec)
  if spec then
    local b = bandFrame()
    if not b then return false end
    band.owner, band.spec = owner, spec
    b.title:SetText(spec.title or "")
    b.note:SetText(spec.note or "")
    b.reset.armedAt = nil
    b.reset.text:SetText(spec.reset or "Reset")
    b.done:ClearAllPoints(); b.done:SetPoint("RIGHT", b, "RIGHT", -4, 0)
    b.reset:ClearAllPoints(); b.reset:SetPoint("RIGHT", b.done, "LEFT", -6, 0)
    b.note:ClearAllPoints(); b.note:SetPoint("RIGHT", b.reset, "LEFT", -10, 0)
    b.title:ClearAllPoints(); b.title:SetPoint("RIGHT", b.note, "LEFT", -10, 0)
    b:SetWidth(10 + textW(b.title) + 10 + textW(b.note) + 10 + (b.reset:GetWidth() or 100) + 6
      + (b.done:GetWidth() or 64) + 4)
    b:Show()
  elseif band.owner == owner then
    band.owner, band.spec = nil, nil
    if band.f then band.f:Hide() end
  else
    return false
  end
  local on = band.owner ~= nil
  if M.headerStatus then M.headerStatus:SetShown(not on) end
  -- the Back pill sits where the band is: away while it shows (Nav.lua keeps
  -- it away), back as it was afterwards; its way back stays
  if M.navPill then
    if on then M.navPill:Hide() elseif M.UpdateNavPill then M.UpdateNavPill() end
  end
  return true
end

local TABS_BAND = { title = "Tabs unlocked", note = "Drag a tab to its place, onto More or Hidden.",
  reset = "Reset order", onReset = function() M.TabLayoutReset() end, onDone = function() M.TabsUnlock(false) end }

local function makeParts()
  local f = M.frame
  if parts.tray or not f then return end
  local lvl = (f:GetFrameLevel() or 1) + 30
  -- the trays: under the bar, over the top of the panel (the panels stay put)
  local tray = T.Surface(f, "bg1", "borderlt")
  tray:SetFrameLevel(lvl)
  tray:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -86)
  tray:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -86)
  tray:SetHeight(32)
  tray:EnableMouse(true)
  tray:Hide()
  parts.tray = tray
  local function zone(name, left)
    local z = CreateFrame("Frame", nil, tray)
    z:SetFrameLevel(lvl + 1)
    if left then
      z:SetPoint("TOPLEFT", tray, "TOPLEFT", 0, 0); z:SetPoint("BOTTOMRIGHT", tray, "BOTTOM", -3, 0)
    else
      z:SetPoint("TOPLEFT", tray, "TOP", 3, 0); z:SetPoint("BOTTOMRIGHT", tray, "BOTTOMRIGHT", 0, 0)
    end
    z.lit = z:CreateTexture(nil, "BACKGROUND")
    z.lit:SetAllPoints()
    z.lit:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.16)
    z.lit:Hide()
    z.label = T.Text(z, T.SIZE.tiny, "muted", T.FONT_SEMI)
    z.label:SetPoint("LEFT", 10, 0)
    z.label:SetText(name)
    z.empty = T.Text(z, T.SIZE.tiny, "muted")
    z.empty:SetText("drop a tab here")
    z.extra = T.Text(z, T.SIZE.tiny, "sub", T.FONT_MED)
    z.chips = {}
    return z
  end
  parts.more = zone("MORE", true)
  parts.hidden = zone("HIDDEN", false)
  local sep = tray:CreateTexture(nil, "ARTWORK")
  sep:SetColorTexture(C.border[1], C.border[2], C.border[3], 1)
  sep:SetWidth(1)
  sep:SetPoint("TOP", tray, "TOP", 0, -5); sep:SetPoint("BOTTOM", tray, "BOTTOM", 0, 5)
  -- the landing mark in the bar
  local mark = M.tabBar.frame:CreateTexture(nil, "OVERLAY")
  mark:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
  mark:SetWidth(2)
  mark:Hide()
  parts.mark = mark
  -- the picture of the dragged tab follows the pointer; a drag that ends
  -- without OnDragStop (the button went away under it) is dropped after the
  -- mouse button has been up for a moment
  local g = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
  g:SetFrameStrata("TOOLTIP")
  g:SetSize(60, 24)
  g:SetBackdrop(T.FLAT)
  g:SetBackdropColor(C.bg2[1], C.bg2[2], C.bg2[3], 0.92)
  g:SetBackdropBorderColor(C.accent[1], C.accent[2], C.accent[3], 1)
  g.fs = T.Text(g, T.SIZE.body, "text", T.FONT_MED)
  g.fs:SetPoint("CENTER", 0, 0)
  g:Hide()
  g:SetScript("OnUpdate", function(self, el)
    if not drag then self:Hide(); return end
    if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
      self.up = (self.up or 0) + (el or 0)
      if self.up > 0.3 then dragEnd(); return end
    else
      self.up = 0
    end
    local x, y = GetCursorPosition()
    local s = UIParent:GetEffectiveScale() or 1
    self:ClearAllPoints()
    self:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", (x or 0) / s + 12, (y or 0) / s - 10)
    -- a bar wider than its room: held near an edge, the row moves on
    local bar = M.tabBar
    if x and bar and bar.EdgeScroll and bar.frame:IsMouseOver() then bar:EdgeScroll(x / s, el) end
    showMark(dropTarget())
  end)
  parts.ghost = g
end

-- the chips of one tray
local function fillZone(z, list)
  local w = z:GetWidth() or 0
  if w < 50 then w = 440 end
  local x = 10 + textW(z.label) + 10
  local shown = 0
  for k, d in ipairs(list) do
    local c = z.chips[k]
    if not c then
      c = T.Chip(z, 20, true)
      c:SetFrameLevel((z:GetFrameLevel() or 1) + 1)
      c:RegisterForDrag("LeftButton")
      c:SetScript("OnClick", chipClick)
      c:SetScript("OnDragStart", function(self) dragStart(self.tabIndex) end)
      c:SetScript("OnDragStop", dragStop)
      z.chips[k] = c
    end
    c.tabIndex = d.index
    local cw = c:Set(d.label, nil, "accent", true)
    c:ClearAllPoints(); c:SetPoint("LEFT", z, "LEFT", x, 0)
    local fits = x + cw <= w - 34
    c:SetShown(fits)
    if fits then shown = shown + 1; x = x + cw + 6 end
  end
  for k = #list + 1, #z.chips do z.chips[k]:Hide(); z.chips[k].tabIndex = nil end
  z.empty:SetShown(#list == 0)
  z.empty:ClearAllPoints(); z.empty:SetPoint("LEFT", z, "LEFT", 10 + textW(z.label) + 10, 0)
  local rest = #list - shown
  z.extra:SetShown(rest > 0)
  z.extra:SetText("+" .. rest)
  z.extra:ClearAllPoints(); z.extra:SetPoint("RIGHT", z, "RIGHT", -10, 0)
end

-- grip and frame on a free tab while the bar is unlocked; the grip (6 px at
-- the left edge) only where the padding leaves it room beside the label
local GRIP_ROOM = 18
local function dress(b, on)
  if on and not b.grip then
    b.grip = {}
    for k = 1, 6 do
      local t = b:CreateTexture(nil, "OVERLAY")
      t:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.8)
      t:SetSize(2, 2)
      t:SetPoint("LEFT", b, "LEFT", 2 + ((k - 1) % 2) * 3, 4 - math.floor((k - 1) / 2) * 4)
      b.grip[k] = t
    end
    b.edge = {}
    for k, pt in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true },
                          { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
      local t = b:CreateTexture(nil, "BORDER")
      t:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.35)
      t:SetPoint(pt[1], b, pt[1], 0, 0); t:SetPoint(pt[2], b, pt[2], 0, 0)
      if pt[3] then t:SetHeight(1) else t:SetWidth(1) end
      b.edge[k] = t
    end
  end
  if b.grip then
    local room = (b:GetWidth() or 0) - (b.textW or 0)
    local grip = on and room >= GRIP_ROOM
    for _, t in ipairs(b.grip) do t:SetShown(grip) end
    for _, t in ipairs(b.edge) do t:SetShown(on) end
  end
  if b.dragOn ~= on then
    b.dragOn = on
    if on then
      b:RegisterForDrag("LeftButton")
      if not b.dragSet then
        b.dragSet = true
        b:SetScript("OnDragStart", function(self) dragStart(self.index) end)
        b:SetScript("OnDragStop", dragStop)
      end
    else
      b:RegisterForDrag()
    end
  end
end

paintUnlock = function()
  if unlocked then makeParts() end
  local p = parts
  if not p.tray then return end
  local bar = M.tabBar
  local list = arrange()
  local freeIdx, inMore, off = {}, {}, {}
  for _, e in ipairs(list) do
    if not e.fixed then freeIdx[e.d.index] = true end
    if e.place == "more" then inMore[#inMore + 1] = e.d elseif e.place == "off" then off[#off + 1] = e.d end
  end
  if bar then
    for i, b in pairs(bar.buttons) do dress(b, unlocked and freeIdx[i] == true) end
  end
  p.tray:SetShown(unlocked)
  M.UnlockBand("tabs", unlocked and TABS_BAND or nil)
  if not unlocked then return end
  fillZone(p.more, inMore)
  fillZone(p.hidden, off)
end

function M.TabsUnlocked() return unlocked end

-- M.TabsUnlock(on) -> unlocked: the bar takes drags (needs the window)
function M.TabsUnlock(on)
  on = on and true or false
  if on and not (M.frame and M.tabBar) then return unlocked end
  if not on then dragEnd() end
  if on == unlocked then return unlocked end
  -- the tabs and the Start tiles are never unlocked together
  if on and M.TilesUnlock then M.TilesUnlock(false) end
  unlocked = on
  paintUnlock()
  if M.RefreshSettings then M.RefreshSettings() end
  return unlocked
end

M.On("CONFIG_CHANGED", function(key)
  if key ~= "tabLayout" then return end
  M.UpdateMoreTab()
  if M.RefreshSettings then M.RefreshSettings() end
end)

-- /midas tabs: unlocks the bar (or locks it again) and opens the window;
-- /midas tabs reset: the bar of a fresh install
M.RegisterSlash("tabs", function(rest)
  local w = (rest or ""):lower()
  if w == "reset" then
    if M.TabLayoutReset() then M.Print("Tabs: back in the default order.")
    else M.Print("Tabs: the order is the default already.") end
    return
  end
  if w ~= "" then return false end
  if M.EnsureUI then M.EnsureUI() end
  if not M.frame then return end
  if not M.frame:IsShown() then
    if M.Toggle then M.Toggle() else M.frame:Show() end
    M.TabsUnlock(true)
  else
    M.TabsUnlock(not unlocked)
  end
end, "/midas tabs  -  arrange the tabs: drag them in the window; /midas tabs reset puts them back",
  { owner = "ui", order = 32 })

-- ===== Registration =========================================================
function M.RegisterTab(desc)
  if type(desc) ~= "table" then return nil, "desc" end
  local id = desc.id
  if type(id) ~= "string" or id == "" then return nil, "id" end
  local module = desc.module or "core"
  if type(module) ~= "string" or module == "" then return nil, "module" end
  if type(desc.build) ~= "function" then return nil, "build" end
  for _, k in ipairs({ "refresh", "onShow", "onHide" }) do
    if not isFn(desc[k]) then return nil, k end
  end
  if desc.hint ~= nil and type(desc.hint) ~= "string" and type(desc.hint) ~= "function" then return nil, "hint" end
  if desc.label ~= nil and type(desc.label) ~= "string" then return nil, "label" end
  if desc.order ~= nil and type(desc.order) ~= "number" then return nil, "order" end
  if desc.lazy ~= nil and type(desc.lazy) ~= "boolean" then return nil, "lazy" end
  if desc.hideOnSwitch ~= nil and type(desc.hideOnSwitch) ~= "boolean" then return nil, "hideOnSwitch" end
  local scan = desc.scan
  if scan ~= nil and (type(scan) ~= "table" or type(scan.keys) ~= "function" or not isFn(scan.shown)
      or (scan.btn ~= nil and type(scan.btn) ~= "string") or (scan.tip ~= nil and type(scan.tip) ~= "string")) then
    return nil, "scan"
  end
  local nav = desc.nav
  if nav ~= nil and (type(nav) ~= "table" or not (isFn(nav.capture) and isFn(nav.restore) and isFn(nav.title))) then
    return nil, "nav"
  end
  local handle
  local index = desc.index
  if module == "core" then
    if type(index) ~= "number" or index < 1 or index > CORE_N or index % 1 ~= 0 then return nil, "index" end
    if M.TABS and M.TABS[index] ~= id then return nil, "id" end
  else
    handle = M.Module and M.Module(module)
    if not handle then return nil, "unknown module" end
    if handle.disabled then return nil, "disabled" end
    if index ~= nil then
      -- a built-in module may bring its own core tab (Ledger, Crafting); others never take a core index
      if not (handle.builtin and M.TABS and type(index) == "number" and M.TABS[index] == id) then
        return nil, "reserved"
      end
    elseif M.TAB and M.TAB[id] then
      return nil, "reserved"
    end
  end
  if byId[id] or (index ~= nil and tabs[index]) then return nil, "taken" end
  if index == nil then index = nextIndex; nextIndex = nextIndex + 1 end
  seq = seq + 1
  local d = {
    id = id, index = index, label = desc.label or id, module = module, handle = handle,
    build = desc.build, refresh = desc.refresh, hint = desc.hint,
    onShow = desc.onShow, onHide = desc.onHide, nav = nav, scan = desc.scan,
    hideOnSwitch = desc.hideOnSwitch or nil,
    lazy = (desc.lazy == nil) and (index >= FIRST_MODULE) or desc.lazy,
    order = desc.order or (1000 + seq), seq = seq,
  }
  tabs[index], byId[id] = d, d
  if handle then handle.tabs[#handle.tabs + 1] = id end
  if d.scan and handle then
    -- a module's Quick Scan source: keys and shown through its handle; keys
    -- that fail or give no table count as no items, a failed shown as hidden
    local src = d.scan
    d.scan = { btn = src.btn, tip = src.tip,
      shown = src.shown and function()
        local ok, v = mcall(handle, src.shown)
        return ok and v and true or false
      end,
      keys = function()
        local ok, keys, o = mcall(handle, src.keys)
        if not ok or type(keys) ~= "table" then return {}, nil end
        return keys, (type(o) == "table") and o or nil
      end }
  end
  if d.scan then
    if M.ScanSource then M.ScanSource(id, d.scan)
    else M.scanSources = M.scanSources or {}; M.scanSources[id] = d.scan end
  end
  -- the window is up already: a panel now, built now unless lazy
  if M.frame and M.panels then
    newPanel(index)
    if index <= CORE_N and M.tabBar and M.tabBar.SetTabShown then M.tabBar:SetTabShown(index, true) end
    if not d.lazy then M.TabBuild(index) end
    M.UpdateMoreTab()
  end
  return index
end

-- a stopped module: its tabs leave the bar and the "More" menu; the window
-- leaves a tab of it for the start tab (one frame later, outside the call
-- that stopped it)
M.On("MODULE_DISABLED", function(id)
  local onIt = false
  for i, d in pairs(tabs) do
    if d.module == id then
      if i <= CORE_N and M.tabBar and M.tabBar.SetTabShown then M.tabBar:SetTabShown(i, false) end
      if M.curTab == i then onIt = true end
    end
  end
  M.UpdateMoreTab()
  if onIt then
    C_Timer.After(0, function()
      local cur = M.curTab and tabs[M.curTab]
      if cur and cur.module == id and M.SelectTab then M.SelectTab(1) end
    end)
  end
end)

-- /midas modules reset <id>: the module's tabs come back (a tab whose build
-- failed is built again when it is selected next) and its settings rows
-- take clicks again
M.On("MODULE_ENABLED", function(id)
  for i, d in pairs(tabs) do
    if d.module == id then
      missingSaid["stopped" .. tostring(i)] = nil
      if i <= CORE_N and M.tabBar and M.tabBar.SetTabShown then M.tabBar:SetTabShown(i, true) end
      if d.failed then
        d.failed, d.built = nil, false
        hideCard(d)
      end
    end
  end
  M.UpdateMoreTab()
  local s = M.setUI
  if s and s.built then
    s.liveSig = nil
    if s.panel and s.panel:IsVisible() then s.layout() end
  end
end)

-- ===== Modules of other addons ==============================================
-- MidasAPI.RegisterModule (API.lua) checks and copies a module's table, makes
-- its handle and queues it in M.moduleQueue. Here the queue is built through
-- the registries once the saved data is there (DB_READY: every window file
-- has loaded by then), and every later module at once (MODULE_REGISTERED).
-- Whatever the order - before or after this file, before or after the window
-- opened - the module ends up the same:
--   tab      id = the module id, in the bar behind the core tabs, built when first selected;
--            Build(panel, ui): ui = MidasAPI.UI bound to the module (M.ModuleKit)
--   settings a group of its own (id "<id>.module", a name space no group of
--            Midas uses) with the options "<id>.<option>"
--   help     entries "<id>.<entry>" in the topic "Tabs", in a section named
--            after the module (one place for every module instead of a topic
--            each: the topic list stays short with many modules)
--   itemMenu extra rows of the item menu (Nav.lua M.ItemMenu) under a line
--            with the module's name
--   itemPages chips on the link bars of an item (Nav.lua M.LinkBar) after
--            Midas' own, and rows of the item menu before the module's others
-- Every callback runs through M.ModuleCall.
local ITEM_MENU_MAX = 24                -- module rows in one item menu, all modules together
local ITEM_PAGE_MAX = 6                 -- module chips on one link bar, all modules together
local modReady = false
local modBuilt = {}                     -- [id] = true
local menuMods = {}                     -- { handle, name, rows } in registration order

local function chars(s)
  local n = 0
  for _ in s:gmatch("[^\128-\191]") do n = n + 1 end
  return n
end
-- "|" of a module's text doubled: shown as it is, never a color or texture code
local function esc(s) return (s:gsub("|", "||")) end
-- s cut to n characters; UTF-8 sequences and a doubled "|" stay whole
local function cutText(s, n)
  if type(s) ~= "string" then return nil end
  local c, i, len = 0, 1, #s
  while i <= len do
    c = c + 1
    if c > n then return s:sub(1, i - 1) end
    local b = s:byte(i)
    if b == 124 and s:byte(i + 1) == 124 then i = i + 2
    else i = i + ((b >= 240 and 4) or (b >= 224 and 3) or (b >= 192 and 2) or 1) end
  end
  return s
end
-- what a module's function gave back as a text: escaped and cut, else nil
local function modText(v, n)
  if type(v) ~= "string" then return nil end
  return cutText(esc(v), n)
end

-- a part of a module that the registries refused (cannot happen with a table
-- RegisterModule checked; kept for /midas modules, never in the chat)
local function buildFault(h, what, err)
  if err then h.lastError = what .. ": " .. tostring(err) end
end

-- the item keys of a module tab's Quick Scan: plain item ids, at most 500
local function scanKeys(list)
  local out, seen = {}, {}
  if type(list) ~= "table" then return out end
  for i = 1, 500 do
    local v = rawget(list, i)
    if v == nil then break end
    local key = (type(v) == "number" or type(v) == "string") and M.PublicItemKey and M.PublicItemKey(v)
    local id = key and key:match("^%d+$") and tonumber(key)
    if id and not seen[id] then seen[id] = true; out[#out + 1] = id end
  end
  return out
end

local function buildTab(h, d)
  local t = d.tab
  local label = t.label or ((chars(d.name) <= 24) and d.name or d.id)
  local desc = { id = d.id, module = d.id, label = label, order = t.order,
    build = function(panel) return t.Build(panel, M.ModuleKit and M.ModuleKit(h) or (MidasAPI and MidasAPI.UI)) end,
    refresh = t.Refresh, onShow = t.OnShow, onHide = t.OnHide }
  if type(t.Hint) == "function" then
    local hint = t.Hint
    desc.hint = function() return modText(hint(), 200) end
  else
    desc.hint = t.Hint
  end
  if t.nav then
    local nv = t.nav
    desc.nav = { capture = nv.Capture, restore = nv.Restore,
      title = nv.Title and function(st) return modText(nv.Title(st), 80) end }
  end
  if t.scan then
    local sc = t.scan
    desc.scan = { btn = sc.btn, tip = sc.tip, shown = sc.shown, keys = function() return scanKeys(sc.keys()) end }
  end
  local ok, err = M.RegisterTab(desc)
  if not ok then buildFault(h, "tab", err) end
end

-- the settings group of a module: a name space of its own ("<id>.module"),
-- so no group of Midas - today's or a later one - can take its place
local function groupId(id) return id .. ".module" end

local function buildSettings(h, d)
  local s = d.settings
  if not (s.options[1] and M.RegisterSettingsGroup and M.RegisterSetting) then return end
  local g = s.group or {}
  local gid = groupId(d.id)
  local ok, err = M.RegisterSettingsGroup({ id = gid, name = g.name or d.name, blurb = g.blurb })
  if not ok then buildFault(h, "settings", err); return end
  for _, o in ipairs(s.options) do
    local opt = {}
    for k, v in pairs(o) do opt[k] = v end
    opt.id, opt.g = d.id .. "." .. o.id, gid
    if o.parent then opt.parent = d.id .. "." .. o.parent end
    if o.tags then opt.tags = {}; for i, v in ipairs(o.tags) do opt.tags[i] = v end end
    if o.help then opt.help = {}; for i, v in ipairs(o.help) do opt.help[i] = v end end
    if o.opts then opt.opts = {}; for i, v in ipairs(o.opts) do opt.opts[i] = { key = v.key, label = v.label } end end
    local ok2, err2 = M.RegisterSetting(opt)
    if not ok2 then buildFault(h, "settings." .. o.id, err2) end
  end
end

local function buildHelp(h, d)
  if not M.RegisterHelp then return end
  for _, e in ipairs(d.help) do
    local go
    if e.go then
      go = {}
      for i, g in ipairs(e.go) do
        local target = g[2]
        if type(target) == "string" then target = "@" .. d.id .. "." .. target:sub(2)
        elseif type(target) == "table" then
          if target.setting then target = { setting = d.id .. "." .. target.setting }
          elseif target.tab then target = { tab = target.tab }
          else target = { cmd = target.cmd } end
        end
        go[i] = { g[1], target }
      end
    end
    local tags
    if e.tags then tags = {}; for i, v in ipairs(e.tags) do tags[i] = v end end
    local ok, err = M.RegisterHelp({ id = d.id .. "." .. e.id, t = "tabs", sec = d.name, kind = e.kind,
      title = e.title, body = e.body, cmd = e.cmd, badge = e.badge, tags = tags, go = go })
    if not ok then buildFault(h, "help." .. e.id, err) end
  end
end

-- the module's tile on the Start page (Home.lua M.RegisterTile): off until
-- the player puts it on; its title row names the module and opens the
-- module's tab. Build and Refresh only read and draw; an error puts a card
-- into the tile (and counts like every error of the module).
local TILE_PAD, TILE_HEAD = 12, 30
local function tileFault(c, title, err)
  local f = c.fault
  if not f then
    f = CreateFrame("Frame", nil, c)
    f:SetPoint("TOPLEFT", c, "TOPLEFT", 1, -TILE_HEAD)
    f:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -1, 1)
    f:SetFrameLevel((c:GetFrameLevel() or 1) + 12)
    f.bg = f:CreateTexture(nil, "BACKGROUND"); f.bg:SetAllPoints()
    f.bg:SetColorTexture(C.bg1[1], C.bg1[2], C.bg1[3], 1)
    f.title = T.Text(f, T.SIZE.small, "red", T.FONT_SEMI)
    f.title:SetPoint("TOPLEFT", TILE_PAD - 1, -4); f.title:SetPoint("RIGHT", -TILE_PAD, 0)
    f.title:SetJustifyH("LEFT"); f.title:SetWordWrap(false)
    f.err = T.Text(f, T.SIZE.small, "text")
    f.err:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -6); f.err:SetPoint("RIGHT", -TILE_PAD, 0)
    f.err:SetJustifyH("LEFT"); f.err:SetWordWrap(false)
    f.tip = T.Text(f, T.SIZE.small, "sub")
    f.tip:SetPoint("TOPLEFT", f.err, "BOTTOMLEFT", 0, -6); f.tip:SetPoint("RIGHT", -TILE_PAD, 0)
    f.tip:SetJustifyH("LEFT"); f.tip:SetWordWrap(true)
    f.tip:SetText("/midas modules lists the module and its errors.")
    c.fault = f
  end
  f.title:SetText(title .. ": error")
  f.err:SetText((firstLine(err):gsub("|", "||")))
  f:Show()
end

local function buildTile(h, d)
  if not M.RegisterTile then return end
  local t = d.tile
  local name = cutText(d.name, 40)
  local title = t.title or cutText(d.name, 24)
  local jump
  if d.tab then
    jump = function()
      local td = byId[d.id]
      if td and M.SelectTab then M.SelectTab(td.index) end
    end
  end
  local ok, err = M.RegisterTile({ id = d.id .. ".tile", module = d.id, title = title, colorKey = "purple",
    sizes = t.sizes, high = t.high, size = t.size, tall = t.tall, on = false, safe = true, origin = name, jump = jump,
    help = { title, { "A tile of the module " .. name .. ".", d.tab and "Click the title: the module's tab." or nil } },
    build = function(c)
      -- a tile that carries the module's name already does not say it twice
      c.ctx:SetText(title:lower() ~= name:lower() and name or "")
      c.ctx:SetWordWrap(false); c.ctx:SetJustifyH("LEFT")
      local body = CreateFrame("Frame", nil, c)
      body:SetPoint("TOPLEFT", c, "TOPLEFT", TILE_PAD, -TILE_HEAD)
      body:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -TILE_PAD, TILE_PAD)
      body:SetFrameLevel((c:GetFrameLevel() or 1) + 3)
      c.body = body
      local ok2, e2 = mcall(h, t.Build, body, M.ModuleKit and M.ModuleKit(h) or (MidasAPI and MidasAPI.UI))
      if not ok2 then c.broken = true; tileFault(c, title, e2) end
    end,
    refresh = function(c, w, hgt)
      -- the module's name after the title, as far as the row reaches
      local tw = math.ceil(c.title:GetStringWidth() or 0)
      c.ctx:SetWidth(math.max(20, w - (TILE_PAD + 12 + tw + 10) - TILE_PAD))
      if c.broken or not t.Refresh then return end
      local ok2, e2 = mcall(h, t.Refresh, c.body, math.max(1, w - 2 * TILE_PAD), math.max(1, hgt - TILE_HEAD - TILE_PAD))
      if ok2 then
        if c.fault then c.fault:Hide() end
      else
        tileFault(c, title, e2)
      end
    end })
  if not ok then buildFault(h, "tile", err) end
end

local function buildModule(q)
  -- a module stopped before the window got to it is built when it runs again
  if modBuilt[q.id] or q.handle.disabled then return end
  modBuilt[q.id] = true
  local h, d = q.handle, q.desc
  if d.tab then buildTab(h, d) end
  if d.tile then buildTile(h, d) end
  if d.settings then buildSettings(h, d) end
  if d.help then buildHelp(h, d) end
  if (d.itemMenu and d.itemMenu[1]) or (d.itemPages and d.itemPages[1]) then
    menuMods[#menuMods + 1] = { h = h, name = cutText(d.name, 40), rows = d.itemMenu or {}, pages = d.itemPages or {} }
  end
end

local function buildQueue()
  if not modReady then return end
  local q = M.moduleQueue
  if type(q) ~= "table" then return end
  for i = 1, #q do buildModule(q[i]) end
end

M.On("DB_READY", function() modReady = true; buildQueue() end)
M.On("MODULE_REGISTERED", buildQueue)
M.On("MODULE_ENABLED", buildQueue)

-- the pages (itemPages) one module has for this item, at most `room` of them:
-- { label, short, color, extra, tip, name, fn }. shown and extra only read.
local function pagesOf(g, item, room)
  local out, h = {}, g.h
  for _, p in ipairs(g.pages) do
    if #out >= room then break end
    local show = true
    if p.shown then
      local ok, v = mcall(h, p.shown, item)
      show = ok and v and true or false
    end
    if show then
      local extra
      if p.extra then
        local ok, v = mcall(h, p.extra, item)
        extra = ok and modText(v, 16) or nil
        if extra == "" then extra = nil end
      end
      local run = p.run
      out[#out + 1] = { label = p.label, short = p.short or p.label, color = p.color or "purple", extra = extra,
                        tip = p.tip, name = g.name, fn = function() mact(h, run, item) end }
    end
  end
  return out
end

-- Nav.lua M.LinkBar: the chips modules add to an item's link bar, in
-- registration order; nil when there are none
function M.ItemLinkExtras(key)
  if not menuMods[1] then return nil end
  local item = M.PublicItemKey and M.PublicItemKey(key)
  if not item then return nil end
  local out = {}
  for _, g in ipairs(menuMods) do
    if not g.h.disabled and g.pages[1] and #out < ITEM_PAGE_MAX then
      for _, e in ipairs(pagesOf(g, item, ITEM_PAGE_MAX - #out)) do out[#out + 1] = e end
    end
  end
  return out[1] and out or nil
end

-- Nav.lua M.ItemMenu: the rows modules add for this item, grouped per module;
-- nil when there are none. A module's pages come first (with their extra
-- text), then its menu rows. A row shows when its shown(item) says so.
function M.ItemMenuExtras(key)
  if not menuMods[1] then return nil end
  local item = M.PublicItemKey and M.PublicItemKey(key)
  if not item then return nil end
  local out, total = {}, 0
  for _, g in ipairs(menuMods) do
    local h = g.h
    if not h.disabled and total < ITEM_MENU_MAX then
      local rows = {}
      for _, e in ipairs(pagesOf(g, item, ITEM_MENU_MAX - total)) do
        total = total + 1
        rows[#rows + 1] = { label = e.label, extra = e.extra, fn = e.fn }
      end
      for _, r in ipairs(g.rows) do
        local show = true
        if r.shown then
          local ok, v = mcall(h, r.shown, item)
          show = ok and v and true or false
        end
        if show and total < ITEM_MENU_MAX then
          total = total + 1
          local run = r.run
          rows[#rows + 1] = { label = r.label, fn = function() mact(h, run, item) end }
        end
      end
      if rows[1] then out[#out + 1] = { name = g.name, rows = rows } end
    end
  end
  return out[1] and out or nil
end

-- ===== MidasAPI.UI ==========================================================
-- The widget kit of the modules, on top of the Theme and M.Kit; it exists only
-- with the window (Has("modules.ui")). It hands out the widgets it makes, the
-- panel of the module's own tab (Build) and copies - never Midas' own tables
-- or frames. Every function checks its arguments: a wrong one raises a Lua
-- error at the caller (inside the module's callback, which counts it).
-- Texts: at most the characters named, 4 bytes per character, well-formed
-- UTF-8; "|" is shown as it is (doubled - no color or texture codes). What a
-- module later sets on a widget itself (SetText) is its own business.
-- Callbacks given to a widget (onToggle, onSelect, onChanged, onChange) run
-- through the handle of the module that made the widget: as the player's
-- action when the player used the widget, as reading when the module's own
-- reading code fires the widget's script.
--   API_VERSION = 2 (1: everything but OpenItem, ItemPages, LinkBar)
--   Text(parent, size?, color?, weight?) -> FontString
--       size "h1" | "h2" | "body" | "small" | "tiny" or a number 6..40;
--       color a key of Colors(); weight "regular" | "medium" | "semi"
--   TextSize() -> number                              the "Text size" setting, 1 = 100 %
--   OnTextSize(fn)                                    fn(size) after every change of text size or
--                                                     font; register once, never in a refresh
--   SetTextSize(frame, size?)                         the texts in the frame are drawn at size
--                                                     (0.5..2) instead of the setting; nil = the
--                                                     setting again (all three: Has("ui.textsize"))
--   Surface(parent, fill?, border?) -> Frame          flat card (color keys)
--   Button(parent, label 80, width?, height?) -> Button   set OnClick yourself
--   Chip(parent, height?, compact?) -> Button          chip:Set(label 80, extra 40?, color?, noArrow?)
--   Checkbox(parent, label 80, onToggle?) -> Button   :SetChecked(v), .checked
--   Segment(parent, options, onSelect?) -> seg        options { { key, label 40 }, ... } (1..12);
--                                                     seg.frame, seg:Select(key)
--   Input(parent, width?, height?, placeholder 80?, onChanged?) -> Frame   box.edit = EditBox
--   Slider(parent, width 20..2000, min, max, onChange?) -> Frame   whole numbers within
--                                                     +-1e9, at most 1e6 steps; f:Set(v), f.value;
--                                                     onChange(value, done)
--   Scrollbar(parent) -> scrollFrame, content         fills parent (14 px on the right for the
--                                                     bar); content follows the frame's width,
--                                                     its height is the module's; mouse wheel
--   HelpTip(owner, title 80, lines?, anchor?) -> owner   hover tooltip, at most 20 lines of 600
--   Colors() -> { name = { r, g, b, a, [1] = r, [2] = g, [3] = b, [4] = a }, ... }   a copy
--   Money(copper, plain?) -> text                     "12g 05s" (gold tinted unless plain)
--   ItemName(item) -> text | nil
--   ShowItemTip(owner, item), HideTip()               the item tooltip beside the window
--                                                     (owner is checked, the place is Midas')
--   ItemMenu(item) -> bool                            Midas' right-click menu of the item;
--                                                     true when it opened
--   OpenChart(item) -> bool                           the item on the Charts tab; true when the
--                                                     window shows it afterwards
--   OpenTab(name) -> bool                             a module tab (its module id) or a core
--                                                     tab by name ("Start" ... "Help"); true
--                                                     when the window shows it afterwards
--   RequestRefresh()                                  a refresh of the open tab soon
--   (v2) OpenItem(item, page) -> bool                 one page of the item: "chart", "tree"
--                                                     (Crafting), "book" (offer book), "heat"
--                                                     (heat map), "trades" (Trades, By Item),
--                                                     "stock" (Net Worth, your stock); false
--                                                     when the item has nothing on that page
--                                                     (ItemPages tells) or the switch is refused
--   (v2) ItemPages(item) -> array | nil               the pages Midas has for the item right
--                                                     now, in Midas' order:
--                                                     { page, label, extra (text | nil) }
--   (v2) LinkBar(parent, opts?) -> bar                the chips Midas shows for an item on its
--                                                     own pages (its pages, the watchlist switch,
--                                                     the itemPages of every module); a click
--                                                     opens the page, a right-click the item menu.
--       opts { except = page (the page the bar sits on), short, watch, wrap (boolean),
--              maxW 20..4000 (chips that do not fit are left out, or wrap into rows) }
--       bar:SetItem(item | nil, maxW?) -> width       fills the bar (nil hides it); bar.h is
--                                                     its height; anchor the bar yourself
-- The moving calls (ItemMenu, OpenChart, OpenTab, OpenItem) follow the rules
-- of M.SelectTab (UI.lua): from an
-- action of the player they may open the window and switch; from a reading
-- callback never; without a callback (a timer, a frame script of the module)
-- only through the ui handed to Build and only while the open window shows
-- that module's own tab. What the window shows already is not opened again
-- (no switch, no refresh).
-- Not offered: ChartCard and RenderItemChart (they work on Midas' own card and
-- canvas state and cannot be handed out without it).
local CORE_TAB_NAMES = { Start = true, Watchlist = true, ["Net Worth"] = true, Trades = true, Ledger = true,
                         Charts = true, Crafting = true, Settings = true, Help = true }
local SIZE_KEYS = { h1 = true, h2 = true, body = true, small = true, tiny = true }
local ANCHORS = { ANCHOR_RIGHT = true, ANCHOR_LEFT = true, ANCHOR_TOP = true, ANCHOR_BOTTOM = true,
                  ANCHOR_TOPLEFT = true, ANCHOR_TOPRIGHT = true, ANCHOR_BOTTOMLEFT = true,
                  ANCHOR_BOTTOMRIGHT = true, ANCHOR_CURSOR = true }
local scrollN = 0

-- a wrong argument: the error names the function and points at its caller
local function bad(name, i, want, level)
  error("MidasAPI.UI." .. name .. ": argument " .. i .. " must be " .. want, level or 3)
end
local function isFrame(v)
  return type(v) == "table" and type(v.CreateFontString) == "function" and type(v.CreateTexture) == "function"
end
-- well-formed UTF-8 (the same test as MidasAPI.RegisterModule)
local function utf8ok(s)
  local i, len = 1, #s
  while i <= len do
    local b = s:byte(i)
    local n
    if b < 128 then n = 0
    elseif b >= 194 and b <= 223 then n = 1
    elseif b >= 224 and b <= 239 then n = 2
    elseif b >= 240 and b <= 244 then n = 3
    else return false end
    for k = 1, n do
      local c = s:byte(i + k)
      if not c or c < 128 or c > 191 then return false end
    end
    i = i + n + 1
  end
  return true
end
-- a text of at most max characters (and 4 x max bytes, UTF-8)
local function okText(v, max)
  return type(v) == "string" and #v <= 4 * max and utf8ok(v) and chars(v) <= max
end
local function optStr(v, name, i, max)
  if v ~= nil and not okText(v, max) then bad(name, i, "a text of at most " .. max .. " characters", 4) end
end
local function optNum(v, name, i, lo, hi)
  if v ~= nil and not (type(v) == "number" and v == v and v >= lo and v <= hi) then
    bad(name, i, "a number from " .. lo .. " to " .. hi, 4)
  end
end
local function optFn(v, name, i)
  if v ~= nil and type(v) ~= "function" then bad(name, i, "a function", 4) end
end
local function colorKey(v, name, i)
  if v ~= nil and not (type(v) == "string" and C[v]) then bad(name, i, "a color name of Colors()", 4) end
end
local function escOpt(s) return s and esc(s) or nil end

-- a widget callback runs through the handle of the module that made the widget:
-- as an action of the player (the box ticked, the segment picked) while the
-- widget can be seen, else as reading (a script of the module "clicking" a
-- hidden widget; with no callback of the module around it, a wish to navigate
-- from there is dropped without counting); Core.lua keeps it reading when it
-- fires inside a reading callback. ref.w is the widget, set once it is made.
local function own(fn, ref)
  if not fn then return nil end
  local h = M.ModuleCaller and M.ModuleCaller()
  if type(h) ~= "table" then h = nil end
  return function(...)
    if h then
      local w = ref and ref.w
      local seen = type(w) == "table" and type(w.IsVisible) == "function" and w:IsVisible()
      if seen then
        mact(h, fn, ...)
      elseif M.ModuleCaller and M.ModuleCaller() ~= nil then
        mcall(h, fn, ...)
      else
        quietFor[h] = (quietFor[h] or 0) + 1
        mcall(h, fn, ...)
        quietFor[h] = math.max(0, (quietFor[h] or 1) - 1)
      end
    else
      local ok, err = pcall(fn, ...)
      if not ok and geterrorhandler then pcall(geterrorhandler(), err) end
    end
  end
end

-- Widgets that measure their text again after a new text size (Checkbox,
-- Segment) register with the theme once for all: the widgets themselves are
-- held weakly, so a module that builds widgets on every refresh does not grow
-- the theme's list
local fits = setmetatable({}, { __mode = "k" })   -- widget -> true (its fits in widget._midasFits)
local fitsHooked = false
local function runFits()
  for w in pairs(fits) do
    local list = rawget(w, "_midasFits")
    for _, fn in ipairs(list or {}) do
      local ok, err = pcall(fn)
      if not ok and geterrorhandler then pcall(geterrorhandler(), err) end
    end
  end
end
local function withFits(make, ...)
  local got = {}
  local orig = T.OnFontScale
  T.OnFontScale = function(fn) got[#got + 1] = fn end
  local ok, w = pcall(make, ...)
  T.OnFontScale = orig
  if not ok then error(w, 0) end
  if got[1] and type(w) == "table" then
    rawset(w, "_midasFits", got)
    fits[w] = true
    if not fitsHooked and orig then
      fitsHooked = true
      orig(runFits)
    end
  end
  return w
end

-- an item argument -> the archive key, or a Lua error at the caller
local function itemKey(name, item)
  local key = M.PublicItemKey and M.PublicItemKey(item)
  if not key then
    if not (type(item) == "number" or type(item) == "string") then bad(name, 1, "an item (id, link or itemKey)", 4) end
    return nil
  end
  return key
end

-- a navigating call: M.ModuleCaller says "module" while it runs (M.SelectTab
-- treats it as a module's wish), also from a timer of the module's addon;
-- bound = the module whose kit asks (nil: the global MidasAPI.UI)
local function navigate(bound, f, ...)
  if bound then return M.APINavFor(bound, f, ...) end
  return M.APINav(f, ...)
end
-- may a navigating call of this kit try at all: inside a module callback the
-- rules of M.SelectTab decide; without one only a kit bound to a module
local function mayTry(bound)
  return (M.ModuleCaller and M.ModuleCaller() ~= nil) or bound ~= nil
end

-- the open window shows tab i
local function showing(i)
  return (M.frame and M.frame:IsShown() and M.curTab == i) and true or false
end

local UI = { API_VERSION = 3 }

-- the pages of an item by their public names (Nav.lua M.LINK_DEST: "stock" is
-- "holding" there)
local PAGE_DEST = { chart = "chart", tree = "tree", book = "book", heat = "heat", trades = "trades", stock = "holding" }
local PAGE_ORDER = { "chart", "tree", "book", "heat", "trades", "stock" }
local PAGE_WANT = '"chart", "tree", "book", "heat", "trades" or "stock"'

-- the open window shows this page (of this item, where the place tells)
local function pageShown(dest, key)
  if not (M.frame and M.frame:IsShown() and M.NavCapture and M.TAB) then return false end
  local s, TAB = M.NavCapture(), M.TAB
  if not s then return false end
  if dest == "chart" then return s.tab == TAB.Charts and s.key == key and s.sub == nil end
  if dest == "book" or dest == "heat" then return s.tab == TAB.Charts and s.key == key and s.sub == dest end
  if dest == "holding" then
    return s.tab == TAB["Net Worth"] and s.sub == "holding" and s.key ~= nil and tostring(s.key) == key
  end
  if dest == "trades" then return s.tab == TAB.Trades end
  if dest == "tree" then return s.tab == TAB.Crafting end
  return false
end

function UI.Text(parent, size, color, weight)
  if not isFrame(parent) then bad("Text", 1, "a frame") end
  if size ~= nil and not SIZE_KEYS[size] then optNum(size, "Text", 2, 6, 40) end
  colorKey(color, "Text", 3)
  if weight ~= nil and weight ~= "regular" and weight ~= "medium" and weight ~= "semi" then
    bad("Text", 4, '"regular", "medium" or "semi"')
  end
  local font = (weight == "medium" and T.FONT_MED) or (weight == "semi" and T.FONT_SEMI) or T.FONT
  local fs = T.Text(parent, (type(size) == "string" and T.SIZE[size]) or size or T.SIZE.body, color or "text", font)
  T.Dense(fs)      -- module layouts are made for texts of up to 130 %
  return fs
end

-- The "Text size" setting for a module that lays out around it. An EditBox of
-- its own does not follow by itself, and a window that grows as a whole
-- (SetScale) keeps its texts from growing twice with SetTextSize.
function UI.TextSize() return T.fontScale end
function UI.OnTextSize(fn)
  if type(fn) ~= "function" then bad("OnTextSize", 1, "a function") end
  local run = own(fn, {})
  T.OnFontScale(function() run(T.fontScale) end)
end
function UI.SetTextSize(frame, size)
  if not isFrame(frame) then bad("SetTextSize", 1, "a frame") end
  optNum(size, "SetTextSize", 2, 0.5, 2)
  T.SetTextScale(frame, size)
end

function UI.Surface(parent, fill, border)
  if not isFrame(parent) then bad("Surface", 1, "a frame") end
  colorKey(fill, "Surface", 2); colorKey(border, "Surface", 3)
  return T.Surface(parent, fill, border)
end

function UI.Button(parent, label, w, h)
  if not isFrame(parent) then bad("Button", 1, "a frame") end
  if not okText(label, 80) then bad("Button", 2, "a text of at most 80 characters") end
  optNum(w, "Button", 3, 1, 2000); optNum(h, "Button", 4, 1, 2000)
  local b = T.Button(parent, esc(label), w, h)
  T.Dense(b.text)
  return b
end

function UI.Chip(parent, h, compact)
  if not isFrame(parent) then bad("Chip", 1, "a frame") end
  optNum(h, "Chip", 2, 1, 200)
  if compact ~= nil and type(compact) ~= "boolean" then bad("Chip", 3, "true, false or nil") end
  local b = T.Chip(parent, h, compact)
  T.Dense(b.fs, b.ex, b.ar)
  -- the chip's color is a copy: the theme's own color stays out of reach
  local function copyCol(c) return { c[1], c[2], c[3], c[4] } end
  b.col = copyCol(b.col)
  local set = b.Set
  function b:Set(label, extra, color, noArrow)
    optStr(label, "Chip:Set", 1, 80); optStr(extra, "Chip:Set", 2, 40); colorKey(color, "Chip:Set", 3)
    local w = set(self, escOpt(label), escOpt(extra), color, noArrow)
    self.col = copyCol(self.col)
    return w
  end
  return b
end

function UI.Checkbox(parent, label, onToggle)
  if not isFrame(parent) then bad("Checkbox", 1, "a frame") end
  optStr(label, "Checkbox", 2, 80); optFn(onToggle, "Checkbox", 3)
  local ref = {}
  ref.w = withFits(T.Checkbox, parent, escOpt(label), own(onToggle, ref))
  ref.w:Dense()
  return ref.w
end

function UI.Segment(parent, options, onSelect)
  if not isFrame(parent) then bad("Segment", 1, "a frame") end
  if type(options) ~= "table" then bad("Segment", 2, "a list of { key, label }") end
  local list = {}
  for i = 1, 13 do
    local o = rawget(options, i)
    if o == nil then break end
    if i > 12 then bad("Segment", 2, "a list of at most 12 options") end
    local key, label = type(o) == "table" and rawget(o, "key"), type(o) == "table" and rawget(o, "label")
    if not ((type(key) == "string" or type(key) == "number") and okText(label, 40)) then
      bad("Segment", 2, "a list of { key = string | number, label = text of at most 40 characters }")
    end
    list[i] = { key = key, label = esc(label) }
  end
  if not list[1] then bad("Segment", 2, "a list of at least one option") end
  optFn(onSelect, "Segment", 3)
  local ref = {}
  local seg = withFits(T.Segment, parent, list, own(onSelect, ref))
  seg:Dense()
  ref.w = type(seg) == "table" and seg.frame or seg
  return seg
end

function UI.Input(parent, w, h, placeholder, onChanged)
  if not isFrame(parent) then bad("Input", 1, "a frame") end
  optNum(w, "Input", 2, 1, 2000); optNum(h, "Input", 3, 1, 200)
  optStr(placeholder, "Input", 4, 80); optFn(onChanged, "Input", 5)
  local ref = {}
  -- modules keep onChanged per keystroke, as documented
  ref.w = T.Input(parent, w, h, escOpt(placeholder), own(onChanged, ref), 0)
  return ref.w
end

function UI.Slider(parent, width, minV, maxV, onChange)
  if not isFrame(parent) then bad("Slider", 1, "a frame") end
  if type(width) ~= "number" then bad("Slider", 2, "a number from 20 to 2000") end
  optNum(width, "Slider", 2, 20, 2000)
  if not (type(minV) == "number" and minV == minV and minV % 1 == 0 and math.abs(minV) < 1e9) then bad("Slider", 3, "a whole number") end
  if not (type(maxV) == "number" and maxV == maxV and maxV % 1 == 0 and maxV > minV and maxV - minV <= 1e6) then
    bad("Slider", 4, "a whole number above min (at most 1000000 steps)")
  end
  optFn(onChange, "Slider", 5)
  local ref = {}
  ref.w = T.Slider(parent, width, minV, maxV, own(onChange, ref))
  return ref.w
end

function UI.Scrollbar(parent)
  if not isFrame(parent) then bad("Scrollbar", 1, "a frame") end
  scrollN = scrollN + 1
  local name = "MidasModuleScroll" .. scrollN
  local scroll = CreateFrame("ScrollFrame", name, parent, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 0, 0); scroll:SetPoint("BOTTOMRIGHT", -14, 0)
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(math.max(1, (parent:GetWidth() or 0) - 14), 1)
  scroll:SetScrollChild(content)
  T.StyleScrollbar(name)
  -- the content keeps the frame's width when the window is resized (hooked:
  -- a script the module sets itself on the frame keeps working)
  local function fit(self, w)
    w = tonumber(w) or self:GetWidth()
    if w and w > 0 then content:SetWidth(math.max(1, w)) end
  end
  scroll:HookScript("OnSizeChanged", fit)
  scroll:HookScript("OnShow", function(self) fit(self) end)
  return scroll, content
end

function UI.HelpTip(owner, title, lines, anchor)
  if not (type(owner) == "table" and type(owner.HookScript) == "function") then bad("HelpTip", 1, "a frame") end
  optStr(title, "HelpTip", 2, 80)
  local copy = {}
  if lines ~= nil then
    if type(lines) ~= "table" then bad("HelpTip", 3, "a list of texts") end
    for i = 1, 21 do
      local ln = rawget(lines, i)
      if ln == nil then break end
      if i > 20 or not okText(ln, 600) then bad("HelpTip", 3, "a list of at most 20 texts of 600 characters") end
      copy[i] = esc(ln)
    end
  end
  if anchor ~= nil and not ANCHORS[anchor] then bad("HelpTip", 4, 'an anchor such as "ANCHOR_RIGHT"') end
  T.HelpTip(owner, escOpt(title), copy, anchor)
  return owner
end

function UI.Colors()
  local out = {}
  for k, c in pairs(C) do
    local a = c[4] or 1
    out[k] = { c[1], c[2], c[3], a, r = c[1], g = c[2], b = c[3], a = a }
  end
  return out
end

function UI.Money(copper, plain)
  if type(copper) ~= "number" or copper ~= copper or math.abs(copper) > 1e15 then bad("Money", 1, "a number of copper") end
  return (plain and M.MoneyPlain or M.Money)(copper)
end

function UI.ItemName(item)
  local key = itemKey("ItemName", item)
  return key and M.ItemName and M.ItemName(key) or nil
end

function UI.ShowItemTip(owner, item)
  if owner ~= nil and not (type(owner) == "table" and type(owner.GetObjectType) == "function") then
    bad("ShowItemTip", 1, "a frame or nil")
  end
  local key = M.PublicItemKey and M.PublicItemKey(item)
  if not key then
    if not (type(item) == "number" or type(item) == "string") then bad("ShowItemTip", 2, "an item (id, link or itemKey)") end
    return
  end
  local show = (M.Kit and M.Kit.ShowItemTip) or M.ShowItemTip
  if show then show(key) end
end

function UI.HideTip()
  if M.HideTip then M.HideTip() end
end

-- OpenTab, OpenChart and ItemMenu of a kit (bound: the module it belongs to)
local function navFns(bound)
  local f = {}
  function f.ItemMenu(item)
    local key = itemKey("ItemMenu", item)
    if not (key and M.ItemMenu) or not mayTry(bound) then return false end
    local m
    navigate(bound, function() m = M.ItemMenu(key) end)
    return (type(m) == "table" and m.IsShown and m:IsShown()) and true or false
  end
  function f.OpenChart(item)
    local key = itemKey("OpenChart", item)
    if not (key and M.Go) then return false end
    local charts = M.TAB and M.TAB.Charts
    -- shown already: nothing to do (true for every kit, also without a callback)
    if charts and showing(charts) and M.chartKey == key then return true end
    if not mayTry(bound) then return false end
    navigate(bound, M.Go, "chart", key)
    return (charts and showing(charts) and M.chartKey == key) and true or false
  end
  function f.OpenTab(name)
    if type(name) ~= "string" then bad("OpenTab", 1, "a module id or a core tab name") end
    local i
    if CORE_TAB_NAMES[name] then
      i = M.TAB and M.TAB[name]
      if not (i and M.TabDesc and M.TabDesc(i)) then return false end
    else
      local d = M.TabDesc(name)
      if not (d and d.handle and not d.handle.builtin and d.module == name) then return false end
      i = d.index
    end
    -- shown already: no switch, no refresh (true for every kit, also without a callback)
    if showing(i) then return true end
    if not M.Go or not mayTry(bound) then return false end
    navigate(bound, M.Go, "tab", i)
    return showing(i)
  end
  function f.OpenItem(item, page)
    local key = itemKey("OpenItem", item)
    if type(page) ~= "string" or not PAGE_DEST[page] then bad("OpenItem", 2, PAGE_WANT) end
    if not (key and M.Go and M.ItemLinkInfo) then return false end
    local dest = PAGE_DEST[page]
    -- nothing on that page for this item: no jump to an empty place
    if not M.ItemLinkInfo(key)[dest] then return false end
    -- shown already (where the place names the item): nothing to do
    if dest ~= "trades" and dest ~= "tree" and pageShown(dest, key) then return true end
    if not mayTry(bound) then return false end
    navigate(bound, M.Go, dest, key)
    return pageShown(dest, key)
  end
  return f
end
do
  local f = navFns(nil)
  UI.ItemMenu, UI.OpenChart, UI.OpenTab, UI.OpenItem = f.ItemMenu, f.OpenChart, f.OpenTab, f.OpenItem
end

function UI.ItemPages(item)
  local key = itemKey("ItemPages", item)
  if not (key and M.ItemLinkInfo and M.LINK_DEST) then return nil end
  local info, out = M.ItemLinkInfo(key), {}
  for _, p in ipairs(PAGE_ORDER) do
    local d = PAGE_DEST[p]
    local e = info[d]
    if e and M.LINK_DEST[d] then
      out[#out + 1] = { page = p, label = M.LINK_DEST[d].label, extra = type(e.extra) == "string" and e.extra ~= "" and e.extra or nil }
    end
  end
  return out[1] and out or nil
end

function UI.LinkBar(parent, opts)
  if not isFrame(parent) then bad("LinkBar", 1, "a frame") end
  if opts ~= nil and type(opts) ~= "table" then bad("LinkBar", 2, "a table or nil") end
  local o = { sealed = true }
  if opts then
    local except = rawget(opts, "except")
    if except ~= nil then
      if type(except) ~= "string" or not PAGE_DEST[except] then bad("LinkBar", 2, "a table with except = " .. PAGE_WANT) end
      o.except = PAGE_DEST[except]
    end
    for _, k in ipairs({ "short", "watch", "wrap" }) do
      local v = rawget(opts, k)
      if v ~= nil and type(v) ~= "boolean" then bad("LinkBar", 2, "a table with " .. k .. " = true or false") end
      o[k] = v
    end
    local maxW = rawget(opts, "maxW")
    if maxW ~= nil and not (type(maxW) == "number" and maxW >= 20 and maxW <= 4000) then
      bad("LinkBar", 2, "a table with maxW = a number from 20 to 4000")
    end
    o.maxW = maxW
  end
  if not M.LinkBar then return nil end
  local bar = M.LinkBar(parent, o)
  local set = bar.SetItem
  function bar:SetItem(item, maxW)
    local key
    if item ~= nil then key = itemKey("LinkBar:SetItem", item) end
    optNum(maxW, "LinkBar:SetItem", 2, 20, 4000)
    return set(self, key, maxW)
  end
  set(bar, nil)
  return bar
end

-- the offer book as a widget (API_VERSION 3): the ladder Midas draws in its
-- own book, for an item of the last full scan or for levels of the module
function UI.Book(parent, opts)
  if not isFrame(parent) then bad("Book", 1, "a frame") end
  if opts ~= nil and type(opts) ~= "table" then bad("Book", 2, "a table or nil") end
  local o, ref = {}, {}
  if opts then
    local rows = rawget(opts, "rows")
    if rows ~= nil and not (type(rows) == "number" and rows % 1 == 0 and rows >= 1 and rows <= 40) then
      bad("Book", 2, "a table with rows = a whole number from 1 to 40")
    end
    o.rows = rows
    for _, k in ipairs({ "fair", "note" }) do
      local v = rawget(opts, k)
      if v ~= nil and type(v) ~= "boolean" then bad("Book", 2, "a table with " .. k .. " = true or false") end
      o[k] = v
    end
    local onClick = rawget(opts, "onClick")
    if onClick ~= nil and type(onClick) ~= "function" then bad("Book", 2, "a table with onClick = a function") end
    o.onClick = own(onClick, ref)
  end
  if not M.BookWidget then return nil end
  local book = M.BookWidget(parent, o)
  ref.w = book
  local setItem, setLevels = book.SetItem, book.SetLevels
  function book:SetItem(item)
    local key
    if item ~= nil then key = itemKey("Book:SetItem", item) end
    return setItem(self, key)
  end
  function book:SetLevels(levels, item)
    local want = "a list of at most 200 { price = copper, qty = units }"
    if type(levels) ~= "table" then bad("Book:SetLevels", 1, want) end
    local list = {}
    for i = 1, 201 do
      local l = rawget(levels, i)
      if l == nil then break end
      local p, q = type(l) == "table" and rawget(l, "price"), type(l) == "table" and rawget(l, "qty")
      if i > 200 or not (type(p) == "number" and p == p and p >= 1 and p <= 1e12
          and type(q) == "number" and q == q and q >= 1 and q <= 1e9) then
        bad("Book:SetLevels", 1, want)
      end
      list[i] = { price = math.floor(p), qty = math.floor(q) }
    end
    table.sort(list, function(a, b) return a.price < b.price end)
    local cum = 0
    for _, l in ipairs(list) do cum = cum + l.qty; l.cum = cum end
    local key
    if item ~= nil then key = itemKey("Book:SetLevels", item) end
    return setLevels(self, list, key)
  end
  return book
end

function UI.RequestRefresh()
  if M.RequestUIRefresh then M.RequestUIRefresh() end
end

-- read-only for everybody: one module cannot swap a function another one uses
-- (API.lua, loading later in one folder, keeps the table it finds)
_G.MidasAPI = _G.MidasAPI or {}
_G.MidasAPI.UI = setmetatable({}, {
  __index = UI,
  __newindex = function() error("MidasAPI.UI is read-only", 2) end,
  __metatable = false,
})

-- M.ModuleKit(h) -> the kit a module's Build gets: MidasAPI.UI whose OpenTab,
-- OpenChart and ItemMenu belong to the module - from its own timers and frame
-- scripts they work while its tab is shown (the global MidasAPI.UI does not)
local kits = setmetatable({}, { __mode = "k" })
function M.ModuleKit(h)
  if type(h) ~= "table" then return _G.MidasAPI.UI end
  local k = kits[h]
  if not k then
    local bk = setmetatable(navFns(h), { __index = UI })
    k = setmetatable({}, {
      __index = bk,
      __newindex = function() error("MidasAPI.UI is read-only", 2) end,
      __metatable = false,
    })
    kits[h] = k
  end
  return k
end
