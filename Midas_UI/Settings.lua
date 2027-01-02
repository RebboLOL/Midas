-- Midas – Settings tab (since 1.3.9). Every option sits in one of eight groups
-- (left), with its explanation right under it instead of behind a hover. The
-- search box finds an option by its title, its description, its slash command
-- and the words people use for it (tags: "font", "gold icons", "lag" ...), and
-- says why a row matched. "Changed" lists what differs from a fresh install;
-- each changed option has a Reset, each group a "Reset group". "Show in <group>"
-- and M.OpenSettings / "/midas set <word>" jump to an option and mark it.
-- Rows are built once and only placed again: a keystroke, a group switch, a
-- changed value or a new text size re-run s.layout().
-- Replaces the two-column tab of 1.0 - 1.3.8 (UI.lua M.BuildSettings).
local ADDON, M = ...
M = M.__midas; if not M then return end
local T = M.Theme
local C = T.C
local u = T.Unpack

local NAV_W, GAP = 176, 18        -- group list on the left, gap to the rows
local TOP_H = 64                  -- search row + suggestion chips
local PAD, RPAD = 12, 9           -- row padding: sides, top / bottom
local RESET_W = 40                -- room for "Reset" right of every control
local SB_W = 18                   -- the scroll bar sits right of the rows

local function hx(c) return string.format("|cff%02x%02x%02x", c[1] * 255, c[2] * 255, c[3] * 255) end
local HI, MUT, RED, GRN, WHT, GOLD = "|cffffe2a3", hx(C.muted), hx(C.red), hx(C.green), hx(C.text), hx(C.accent)
local LQ, RQ = "\226\128\156", "\226\128\157"   -- typographic quotes
local DOT = "  \194\183  "

local function cfg() return (M.db and M.db.config) or {} end
local function redraw() if M.RerenderCharts then M.RerenderCharts() end end
local function refreshUI() if M.RequestUIRefresh then M.RequestUIRefresh() end end
local function dl() return (M.DatalinkInfo and M.DatalinkInfo()) or {} end
local function lineH(size) return math.ceil(T.Scaled(size) * 1.3) end

-- ===== the groups and options ===============================================
local GROUPS = {
  { id = "ui",    name = "Interface",     blurb = "Text size, window behaviour, click shortcuts and help." },
  { id = "tip",   name = "Tooltips",      blurb = "What Midas adds to item tooltips in bags, bank, mail, chat links and at the AH." },
  { id = "ah",    name = "Auction house", blurb = "Scanning, and the helpers docked to the auction house window." },
  { id = "chart", name = "Charts",        blurb = "Timeframes and lines of the big charts and the small preview cards." },
  { id = "fair",  name = "Fair price",    blurb = "How fast the Fair price follows the market." },
  { id = "feat",  name = "Features",      blurb = "Switch whole modules on or off. Beta modules are marked." },
  { id = "share", name = "Data sharing",  blurb = "What Midas sends and receives: midasmarket.app and the in-game sync." },
  { id = "adv",   name = "Advanced",      blurb = "Sync log, price imports, archive upkeep and troubleshooting." },
}
local GROUP = {}
for _, g in ipairs(GROUPS) do GROUP[g.id] = g end

local KEYS = { { key = "ALT", label = "Alt" }, { key = "CTRL", label = "Ctrl" }, { key = "SHIFT", label = "Shift" }, { key = "OFF", label = "Off" } }
local BUTTONS = { { key = "LEFT", label = "Left" }, { key = "RIGHT", label = "Right" } }
local RANGE4 = { { key = "7", label = "1W" }, { key = "30", label = "1M" }, { key = "90", label = "3M" }, { key = "all", label = "All" } }
local SPECIAL = { preview = true, fair = true, privacy = true, log = true, spike = true, tabs = true, tiles = true }

-- last import of another addon's price database (Import.lua), this realm
local function importLine()
  local imp, rk, best = cfg().impSrc, M.RealmKey and M.RealmKey(), nil
  if type(imp) ~= "table" then return nil end
  for srcName, per in pairs(imp) do
    local rec = type(per) == "table" and per[rk]
    if rec and rec.at and (not best or rec.at > best.at) then best = { name = srcName, at = rec.at, items = rec.items or 0 } end
  end
  if not best then return nil end
  return best.name .. "  " .. WHT .. best.items .. "|r items" .. DOT .. date("%b %d", best.at)
end

local OPTS = {
  -- Interface -----------------------------------------------------------------
  { id = "textSize", g = "ui", sec = "Display", title = "Text size", kind = "slider", min = 18, max = 30, def = 20,
    get = function() return math.floor(T.fontScale * 20 + 0.5) end,
    set = function(v) M.SetFontScale(v / 20) end,
    fmt = function(v) return (v * 5) .. "%" end, minL = "90%", maxL = "150%",
    desc = "Makes all Midas text larger or smaller. The windows keep their size; item tooltips keep the game font.",
    tags = { "font", "font size", "bigger text", "smaller text", "scale", "zoom", "readability", "hard to read", "ui scale", "large text" } },
  { id = "fontFace", g = "ui", sec = "Display", title = "Font", kind = "seg", def = "inter", badge = "NEW",
    opts = T.FaceList(),
    get = function() return T.fontFace end,
    set = function(k) M.SetFontFace(k) end,
    desc = "The font of all Midas windows. Game is the one your action bars and quests use. A few input fields follow after /reload; item tooltips keep the game font.",
    tags = { "font", "typeface", "rounder", "readable", "readability", "hard to read", "inter", "friz", "arial", "bigger text", "eyes" } },
  { id = "theme", g = "ui", sec = "Display", title = "Theme", kind = "seg", def = "gold", badge = "NEW",
    opts = T.ThemeList(),
    get = function() return T.ThemeChosen() end,
    set = function(k) cfg().theme = (k == "contrast" or k == "flat") and k or nil end,
    desc = "The colors of all Midas windows. High contrast: darker grounds, brighter small text and clear lines. Flat dark: neutral grey without the brown. Green, red and the colors of the Market map stay the same.",
    tags = { "theme", "color", "colour", "colors", "contrast", "high contrast", "dark", "dark mode", "flat", "modern", "skin", "look", "readable", "hard to read", "grey text", "background", "eyes" } },
  { id = "themeReload", g = "ui", sec = "Display", title = "Theme: reload needed", kind = "button", btn = "Reload now",
    sub = true, parent = "theme",
    hidden = function() return T.ThemeChosen() == T.theme end,
    act = function() if ReloadUI then ReloadUI() end end,
    desc = "The new theme shows after a reload of the interface. It also comes with your next login.",
    tags = { "reload", "theme" }, cmd = "/reload" },
  { id = "minimap", g = "ui", sec = "Display", title = "Minimap button", kind = "switch", def = true,
    get = function() return not cfg().minimapHide end,
    set = function(on) if M.SetMinimapShown then M.SetMinimapShown(on) end end,
    desc = "The coin button at the minimap. Off hides it; /midas still opens the window.",
    tags = { "minimap", "icon", "map button", "hide icon", "clutter", "launcher" } },
  { id = "openWithAH", g = "ui", sec = "Display", title = "Open Midas with the auction house", kind = "switch", def = false,
    get = function() return cfg().openWithAH == true end,
    set = function(on) cfg().openWithAH = on and true or nil end,
    desc = "Opens the Midas window whenever you open the AH. The coin button next to Midas Scan and /midas open it either way.",
    tags = { "auto open", "popup", "opens automatically", "window opens", "open on ah", "launch", "annoying window" } },
  -- Tabs: the order and place of the window's tabs (Modules.lua, tab layout);
  -- tabLayout is a row of its own (buildTabs), its value a text of the layout
  { id = "tabLayout", g = "ui", sec = "Tabs", title = "Tab order", kind = "tabs", def = "",
    get = function() return M.TabLayoutSig and M.TabLayoutSig() or "" end,
    changed = function() return cfg().tabLayout ~= nil end,
    reset = function() if M.TabLayoutReset then M.TabLayoutReset() end end,
    desc = "Where each tab sits: in the bar, in the More menu or off. An off tab keeps working - a link, a command or the Back pill still opens it. Arrange tabs unlocks the bar for dragging; a right-click on a tab does too.",
    tags = { "tabs", "tab order", "reorder tabs", "move tab", "hide tab", "more menu", "tab bar", "arrange",
      "customize", "layout", "drag tabs", "modules" },
    cmd = "/midas tabs" },
  { id = "tabStart", g = "ui", sec = "Tabs", title = "Window opens on", kind = "seg", def = "first",
    opts = { { key = "first", label = "First tab" }, { key = "last", label = "Last tab used" } },
    get = function() return cfg().tabStart == "last" and "last" or "first" end,
    set = function(k) if M.SetTabStart then M.SetTabStart(k) end end,
    desc = "The tab the window shows when you open it the first time in a session: the first tab of the bar, or the one you had open last.",
    tags = { "start tab", "default tab", "first tab", "last tab", "remember tab", "opens on", "home tab" } },
  -- Start page: the tiles of the dashboard (Home.lua); homeTiles is a row of
  -- its own (buildTiles), its value a text of the layout
  { id = "homeTiles", g = "ui", sec = "Start page", title = "Start tiles", kind = "tiles", def = "",
    get = function() return M.TilesSig and M.TilesSig() or "" end,
    changed = function() return cfg().homeTiles ~= nil end,
    reset = function() if M.TilesReset then M.TilesReset() end end,
    desc = "The tiles of the Start page: their order, their size (S, M, L; 2x2 and 2x3 are two rows high) and which ones show. Arrange tiles unlocks the page for dragging; a right-click on a tile's title does too. The Classic view has no tiles.",
    tags = { "start page", "dashboard", "tiles", "cards", "home", "widgets", "arrange", "layout", "reorder",
      "hide card", "card width", "tile size", "2x2", "two rows", "customize start", "last chart", "best crafts", "ledger",
      "tips", "quick settings", "live snipe", "shopping" },
    cmd = "/midas tiles" },
  -- noReset: a fresh install starts with the shortcuts off, older installs kept them on -
  -- neither is "changed", and Reset all must not switch working shortcuts off
  { id = "shortcuts", g = "ui", sec = "Click shortcuts", title = "Click shortcuts", kind = "switch", def = false, noReset = true,
    get = function() return cfg().modClicks ~= false end,
    set = function(on) if on then cfg().modClicks = nil else cfg().modClicks = false end end,
    desc = "Modifier clicks on items in Midas, in your bags, on chat links and wherever else the game passes an item click on. Plain clicks always work.",
    tags = { "alt click", "shift click", "modifier", "keybind", "hotkey", "ctrl click", "shortcuts", "right click", "mouse button", "bags", "chat link" },
    cmd = "/midas keys" },
  -- seg2: the mouse button of the shortcut, a second segment in the same row
  { id = "keyPost", g = "ui", sec = "Click shortcuts", title = "Post price card to chat", kind = "seg", opts = KEYS, def = "ALT",
    sub = true, parent = "shortcuts", badge = "NEW",
    get = function() return M.ModKey and M.ModKey("post") or "ALT" end,
    set = function(k) if M.SetModKey then M.SetModKey("post", k) end end,
    seg2 = { opts = BUTTONS, def = "LEFT",
      get = function() return M.ModButton and M.ModButton("post") or "LEFT" end,
      set = function(k) if M.SetModButton then M.SetModButton("post", k) end end },
    -- back to Alt-left without SetModKey's side effects (master switch, chat line);
    -- the search shortcut leaves Alt-left for its own default when it sat there
    reset = function()
      cfg().modPost, cfg().modPostBtn = nil, nil
      if M.ModKey and M.ModKey("search") == "ALT" and M.ModButton("search") == "LEFT" then cfg().modSearch = nil end
    end,
    desc = "Click an item with this key and mouse button to post its price card to chat. The other shortcut gives way when both want the same click.",
    tags = { "alt click", "price check", "post to chat", "link price", "keybind", "right click", "mouse button" } },
  { id = "keySearch", g = "ui", sec = "Click shortcuts", title = "Open chart / search at the AH", kind = "seg", opts = KEYS, def = "SHIFT",
    sub = true, parent = "shortcuts", badge = "NEW",
    get = function() return M.ModKey and M.ModKey("search") or "SHIFT" end,
    set = function(k) if M.SetModKey then M.SetModKey("search", k) end end,
    seg2 = { opts = BUTTONS, def = "LEFT",
      get = function() return M.ModButton and M.ModButton("search") or "LEFT" end,
      set = function(k) if M.SetModButton then M.SetModButton("search", k) end end },
    reset = function()
      cfg().modSearch, cfg().modSearchBtn = nil, nil
      if M.ModKey and M.ModKey("post") == "SHIFT" and M.ModButton("post") == "LEFT" then cfg().modPost = nil end
    end,
    desc = "In your bags, on a chat link or in the AH list this click opens the item's chart in Midas. On an item in Midas it searches the AH, or opens the chart. Alt with Right clashes with nothing in the game.",
    tags = { "shift click", "search", "auction search", "find item", "keybind", "open chart", "chart from bags",
      "ctrl right click", "right click", "mouse button" } },
  { id = "guide", g = "ui", sec = "Help", title = "Get started guide", kind = "button", btn = "Open tour",
    act = function() if M.ShowGuide then M.ShowGuide() end end,
    desc = "Six steps through the Midas workflow: scan, watchlist, Fair, offer book, alerts and your own trades.",
    tags = { "tutorial", "help", "how to", "beginner", "onboarding", "tour", "first steps" } },
  { id = "news", g = "ui", sec = "Help", title = "What's new", kind = "button", btn = "Show notes",
    act = function() if M.ShowWhatsNew then M.ShowWhatsNew(true) end end,
    desc = "The release notes of the installed version.",
    tags = { "changelog", "patch notes", "update", "version", "release notes" }, cmd = "/midas news" },
  { id = "discord", g = "ui", sec = "Help", title = "Discord community", kind = "button", btn = "Get invite",
    act = function() if M.ShowLinkCopy then M.ShowLinkCopy(M.DISCORD_URL, "Midas Discord") end end,
    desc = "Help, bug reports and ideas.",
    tags = { "support", "bug", "report", "feedback", "contact", "help" }, cmd = "/midas discord" },

  -- Tooltips ------------------------------------------------------------------
  { id = "tooltipMode", g = "tip", sec = "Item tooltip", title = "Tooltip lines", kind = "seg", def = "full",
    opts = { { key = "full", label = "Full" }, { key = "reduced", label = "Reduced" }, { key = "custom", label = "Custom" }, { key = "off", label = "Off" } },
    get = function() return cfg().tooltipMode or "full" end,
    set = function(k)
      if k == "custom" and M.TipSeed then M.TipSeed() end
      cfg().tooltipMode = k
    end,
    desc = "Full: every market line. Reduced: signal and Current vs Fair. Custom: the lines you pick under Market lines. Off: no Midas lines at all.",
    tags = { "tooltip", "hover", "mouseover", "price on hover", "item info", "less info", "too much text", "hide prices", "compact tooltip", "disable tooltip",
      "custom", "customise", "customize", "pick lines", "minimal" } },
  { id = "tooltipKey", g = "tip", sec = "Item tooltip", title = "Show on key", kind = "seg", def = "ALWAYS", badge = "NEW",
    opts = { { key = "ALWAYS", label = "Always" }, { key = "SHIFT", label = "Shift" }, { key = "CTRL", label = "Ctrl" }, { key = "ALT", label = "Alt" } },
    get = function() return cfg().tooltipKey or "ALWAYS" end,
    set = function(k) cfg().tooltipKey = (k ~= "ALWAYS") and k or nil end,
    desc = "Always: every item tooltip carries the Midas lines and the chart. With a key they appear only while you hold it over an item. Shift also opens the game's item comparison on gear.",
    tags = { "tooltip", "modifier", "hold shift", "hold key", "only when holding", "on demand", "shift", "ctrl", "alt",
      "clean tooltip", "hide until", "too much text" } },
  -- needs a key: picking the prices while "Show on key" stands on Always sets Shift
  { id = "tooltipShort", g = "tip", sec = "Item tooltip", title = "Without the key", kind = "seg", def = "NONE", badge = "NEW",
    opts = { { key = "NONE", label = "Nothing" }, { key = "PRICES", label = "AH + vendor price" } },
    get = function() return (cfg().tooltipShort == true and cfg().tooltipKey) and "PRICES" or "NONE" end,
    set = function(k)
      cfg().tooltipShort = (k == "PRICES") and true or nil
      if k == "PRICES" and not cfg().tooltipKey then cfg().tooltipKey = "SHIFT" end
    end,
    desc = "What an item tooltip shows until you hold the key of Show on key: nothing from Midas, or just the auction house price and the vendor price. The key brings the rest and the chart. With Show on key at Always, picking the prices sets it to Shift.",
    tags = { "simple tooltip", "short tooltip", "only price", "just the price", "vendor price", "ah price", "hide details", "hide detailed info",
      "details on shift", "hold shift", "modifier", "compact tooltip", "minimal", "less info", "too much text", "auctionator" } },
  { id = "tooltipChart", g = "tip", sec = "Item tooltip", title = "Tooltip chart", kind = "seg", def = "30",
    opts = { RANGE4[1], RANGE4[2], RANGE4[3], RANGE4[4], { key = "off", label = "Off" } },
    get = function() return cfg().tooltipRange or "30" end,
    set = function(k) cfg().tooltipRange = k end,
    desc = "A mini price chart docked to the item tooltip, with its own timeframe.",
    tags = { "mini chart", "sparkline", "graph on hover", "price history", "tooltip graph" } },
  -- one switch per market line; touching one moves "Tooltip lines" to Custom
  { id = "tipPrice", g = "tip", sec = "Market lines", title = "Signal and price", kind = "switch", def = true, noReset = true, badge = "NEW",
    get = function() return M.TipLineOn and M.TipLineOn("price") or false end,
    set = function(on) if M.SetTipLine then M.SetTipLine("price", on) end end,
    desc = "How far the price is from Fair, and Current next to Fair with its sell odds.",
    tags = { "signal", "current", "fair", "price line", "above fair", "below fair", "tooltip lines", "custom" } },
  { id = "tipSells", g = "tip", sec = "Market lines", title = "Sell speed", kind = "switch", def = true, noReset = true, badge = "NEW",
    get = function() return M.TipLineOn and M.TipLineOn("sells") or false end,
    set = function(on) if M.SetTipLine then M.SetTipLine("sells", on) end end,
    desc = "How many sell per day, and the quick-sell price.",
    tags = { "sells", "sell speed", "per day", "liquidity", "quick-sell", "quick sell", "tooltip lines", "custom" } },
  { id = "tipSupply", g = "tip", sec = "Market lines", title = "AH supply", kind = "switch", def = true, noReset = true, badge = "NEW",
    get = function() return M.TipLineOn and M.TipLineOn("supply") or false end,
    set = function(on) if M.SetTipLine then M.SetTipLine("supply", on) end end,
    desc = "Units in the auction house now and on average, and how many sit within 10% of the lowest price.",
    tags = { "supply", "in ah now", "avg in ah", "listed", "up to +10%", "quantity", "stock", "tooltip lines", "custom" } },
  { id = "tipOdds", g = "tip", sec = "Market lines", title = "Sell odds", kind = "switch", def = true, noReset = true, badge = "NEW",
    get = function() return M.TipLineOn and M.TipLineOn("odds") or false end,
    set = function(on) if M.SetTipLine then M.SetTipLine("odds", on) end end,
    desc = "The chance that a 48 h listing at the current price sells.",
    tags = { "sell odds", "odds", "chance", "probability", "tooltip lines", "custom" } },
  { id = "tipPaid", g = "tip", sec = "Market lines", title = "What you paid", kind = "switch", def = true, noReset = true, badge = "NEW",
    get = function() return M.TipLineOn and M.TipLineOn("paid") or false end,
    set = function(on) if M.SetTipLine then M.SetTipLine("paid", on) end end,
    desc = "What you paid per unit for the item: at the auction house, at merchants and in trades. You paid shows picks the average, the last price or both.",
    tags = { "you paid", "paid", "bought", "cost basis", "purchase price", "tooltip lines", "custom" } },
  { id = "tipPaidKind", g = "tip", sec = "Market lines", title = "You paid shows", kind = "seg", def = "BOTH", badge = "NEW",
    opts = { { key = "AVG", label = "Average" }, { key = "LAST", label = "Last" }, { key = "BOTH", label = "Both" } },
    get = function()
      local k = cfg().tooltipPaid
      return k == "last" and "LAST" or k == "avg" and "AVG" or "BOTH"
    end,
    set = function(k) cfg().tooltipPaid = (k == "LAST" and "last") or (k == "AVG" and "avg") or nil end,
    desc = "The price in that line: the average of everything you bought, the price of your last purchase with its age, or both. Gear with a random suffix shows the last price of that suffix, or of any if you never bought it.",
    tags = { "you paid", "last paid", "last bought", "last price", "last purchase", "latest", "recent", "average", "flip", "flipping", "cost basis", "purchase price", "tooltip lines" } },

  -- lines with a switch of their own: they show in every mode but Off
  { id = "craftLines", g = "tip", sec = "Extra lines", title = "Craft cost lines", kind = "switch", def = true,
    get = function() return cfg().tooltipCraft ~= false end,
    set = function(on)
      if on then cfg().tooltipCraft = nil else cfg().tooltipCraft = false end
      redraw()
      if M.UpdateChartToggles then M.UpdateChartToggles() end
    end,
    desc = "Cost to make from the materials, profit after the AH cut, disenchant value and recipe payoff. Also the Crafted line in the charts.",
    tags = { "craft", "crafting cost", "profit", "disenchant", "de", "materials", "mats", "recipe", "enchanting" } },
  { id = "deResults", g = "tip", sec = "Extra lines", title = "Disenchant results", kind = "switch", def = false,
    get = function() return cfg().tooltipDE == true end,
    set = function(on) cfg().tooltipDE = on and true or nil end,
    desc = "Under the Disenchant line of gear: every possible result with its odds and count, and what one costs at the auction house now. Needs the craft cost lines.",
    tags = { "disenchant", "de", "disenchant results", "dust", "essence", "shard", "enchanting", "materials", "odds" } },
  { id = "deBonus", g = "tip", sec = "Extra lines", title = "Disenchant bonus", kind = "slider", min = 0, max = 100, def = 0, badge = "NEW",
    get = function() return (M.DisenchantBonus and M.DisenchantBonus()) or 0 end,
    set = function(v) cfg().deBonus = (v and v > 0) and v or nil; redraw() end,
    fmt = function(v) return (v > 0) and ("+" .. v .. "%") or "none" end, minL = "none", maxL = "+100%",
    desc = "Extra materials you get from disenchanting uncommon gear under a buff, like the camp buff of an Arcane Salvager. The game names no number: set what you see on average. Raises the disenchant value everywhere - tooltip, Crafting and Disenchant deals, there with the next Recompute.",
    tags = { "disenchant", "de", "disenchant bonus", "campfire", "camp", "camping", "buff", "arcane salvager", "salvager", "extra materials", "enchanting", "yield" } },
  { id = "stackLine", g = "tip", sec = "Extra lines", title = "Stack price", kind = "seg", def = "OFF", badge = "NEW",
    opts = { { key = "OFF", label = "Off" }, { key = "ALWAYS", label = "Always" }, { key = "SHIFT", label = "Shift" }, { key = "CTRL", label = "Ctrl" }, { key = "ALT", label = "Alt" } },
    get = function()
      local v = cfg().tooltipStack
      if v == true then return "ALWAYS" end
      return (v == "SHIFT" or v == "CTRL" or v == "ALT") and v or "OFF"
    end,
    set = function(k)
      if k == "ALWAYS" then cfg().tooltipStack = true
      elseif k == "SHIFT" or k == "CTRL" or k == "ALT" then cfg().tooltipStack = k
      else cfg().tooltipStack = nil end
    end,
    desc = "Current and Fair for the whole stack: the stack under the pointer, or a full stack where the tooltip names no count. With Vendor price on, the merchant's price for that stack too. Always, or with a key only while you hold it over an item.",
    tags = { "stack", "stack price", "per stack", "full stack", "price per stack", "x20", "bundle", "total",
      "modifier", "hold shift", "hold key", "shift", "ctrl", "alt" } },
  { id = "stackBags", g = "tip", sec = "Extra lines", title = "Stack price counts", kind = "seg", def = "STACK", badge = "NEW",
    opts = { { key = "STACK", label = "This stack" }, { key = "BAGS", label = "All in bags" } },
    get = function() return cfg().tooltipStackBags == true and "BAGS" or "STACK" end,
    set = function(k) cfg().tooltipStackBags = (k == "BAGS") and true or nil end,
    desc = "What the stack lines of Stack price add up: the stack under the pointer, or everything your bags hold of the item. With one or none in your bags the stack counts.",
    tags = { "stack", "stack price", "bags", "inventory", "all stacks", "total", "how many", "owned", "count" } },
  { id = "stackHide", g = "tip", sec = "Extra lines", title = "Stack price: key hides", kind = "switch", def = false, badge = "NEW",
    get = function() return cfg().tooltipStackHide == true end,
    set = function(on) cfg().tooltipStackHide = on and true or nil end,
    desc = "Turns the key of Stack price around: the stack lines show all the time and go while you hold Shift, Ctrl or Alt. Does nothing with Off or Always.",
    tags = { "stack", "stack price", "hide stack", "hide on key", "invert", "reverse", "vice versa",
      "modifier", "hold shift", "hold key", "shift", "ctrl", "alt" } },
  { id = "vendorLine", g = "tip", sec = "Extra lines", title = "Vendor price", kind = "switch", def = false,
    get = function() return cfg().tooltipVendor == true end,
    set = function(on) cfg().tooltipVendor = on and true or nil end,
    desc = "What a merchant pays for one, next to what the auction house leaves after its cut - amber when vendoring pays as much or more.",
    tags = { "vendor", "vendor price", "sell price", "merchant", "npc", "vendoring", "sell to vendor", "junk", "grey items" } },
  { id = "tsmLines", g = "tip", sec = "Extra lines", title = "TSM values", kind = "switch", def = false, badge = "NEW",
    hidden = function() return not (M.TSMLoaded and M.TSMLoaded()) end,
    get = function() return cfg().tooltipTSM == true end,
    set = function(on) cfg().tooltipTSM = on and true or nil end,
    desc = "What TradeSkillMaster holds for the item: min buyout, market value, region market value, region sale rate and sold per day. Read from TSM while the tooltip shows and marked TSM - never stored, shared or uploaded.",
    tags = { "tsm", "tradeskillmaster", "trade skill master", "region", "region market value", "sale rate", "sold per day", "min buyout", "market value", "dbmarket" } },

  { id = "coinIcons", g = "tip", sec = "Item tooltip", title = "Coin icons", kind = "switch", def = false,
    get = function() return cfg().coinIcons == true end,
    set = function(on) cfg().coinIcons = on and true or nil end,
    desc = "Prices with the gold, silver and copper coins instead of the letters g, s and c.",
    tags = { "gold icons", "coins", "money format", "g s c", "currency", "icons instead of letters" } },

  -- the tooltip of a creature
  { id = "mobValue", g = "tip", sec = "Mob tooltip", title = "Mob value", kind = "seg", def = "off", badge = "NEW",
    opts = { { key = "off", label = "Off" }, { key = "value", label = "Value" }, { key = "drops", label = "With drops" } },
    get = function() return cfg().tooltipMob or "off" end,
    set = function(k)
      cfg().tooltipMob = (k == "value" or k == "drops") and k or nil
      if M.MobsApply then M.MobsApply() end
    end,
    desc = "What a kill is worth, on the tooltip of a creature: Midas counts the loot of your own kills from the moment you switch this on and values it at today's prices. With drops adds the three drops that bring the most.",
    tags = { "mob", "mob value", "per kill", "profit per kill", "kill value", "farming", "farm", "loot", "drops", "drop rate", "creature", "npc", "grind" } },
  { id = "mobScope", g = "tip", sec = "Mob tooltip", title = "Kills count for", kind = "seg", def = "account", badge = "NEW",
    opts = { { key = "account", label = "Account" }, { key = "faction", label = "Faction" }, { key = "char", label = "Character" } },
    get = function() return M.MobScope and M.MobScope() or "account" end,
    set = function(k) cfg().mobScope = (k == "faction" or k == "char") and k or nil end,
    desc = "Whose kills the value is built from: all your characters, the characters of this realm and faction, or this character alone. Each choice keeps its own count. The prices are always those of the auction house you are at.",
    tags = { "mob", "kills", "per character", "per faction", "account wide", "alliance", "horde", "scope", "per kill" } },
  { id = "mobReset", g = "tip", sec = "Mob tooltip", title = "Recorded kills", kind = "button", btn = "Forget", confirm = true,
    act = function()
      if M.MobsForget then M.MobsForget() end
      M.Print("mob value: recorded kills forgotten")
    end,
    status = function()
      local n, k = 0, 0
      if M.MobStats then n, k = M.MobStats() end
      if k == 0 then return "Nothing recorded yet." end
      return string.format("%d kills of %d creatures on record.", k, n)
    end,
    desc = "Drops the loot Midas has counted for the choice above; its value starts from zero.",
    tags = { "mob", "kills", "forget", "reset loot", "clear", "per kill" } },
  { id = "tipPreview", g = "tip", sec = "Item tooltip", kind = "preview", browseOnly = true },

  -- Auction house -------------------------------------------------------------
  { id = "autoScan", g = "ah", sec = "Scanning", title = "Auto-scan when the AH opens", kind = "switch", def = false,
    get = function() return cfg().autoScan == true end,
    set = function(on) cfg().autoScan = on and true or nil end,
    desc = "Starts a full scan about 2 seconds after you open the AH. The server allows a full scan roughly every 15 minutes.",
    tags = { "scan", "auto scan", "getall", "full scan", "cooldown", "15 minutes", "automatic" }, cmd = "/midas auto" },
  { id = "quickScan", g = "ah", sec = "Scanning", title = "Price scan during the cooldown", kind = "switch", def = true, badge = "NEW",
    hidden = function() return not M.MODERN_AH end,
    get = function() return cfg().quickScan ~= false end,
    set = function(on) if on then cfg().quickScan = nil else cfg().quickScan = false end end,
    desc = "Keeps prices fresh between full scans. Modern auction house only (WoW Forever).",
    tags = { "quick scan", "price scan", "fast scan", "cooldown", "slow scan", "forever" }, cmd = "/midas quick" },
  { id = "scanBtn", g = "ah", sec = "Scan button", title = "Midas Scan button", kind = "switch", def = true, badge = "NEW",
    get = function() return cfg().ahScanBtn ~= false end,
    set = function(on)
      if on then cfg().ahScanBtn = nil else cfg().ahScanBtn = false end
      if M.ApplyScanUI then M.ApplyScanUI() end
    end,
    desc = "The button, the coin and the scan progress above the auction house window. Off hides all three; Scan AH in the Midas window and /midas scan still scan.",
    tags = { "scan button", "hide scan button", "hide button", "overlap", "overlaps", "covers", "hidden behind", "other addon",
      "clutter", "progress bar", "coin button", "remove button" } },
  -- changed: unlocked or moved - Reset locks it and puts it back at the corner
  { id = "scanBtnMove", g = "ah", sec = "Scan button", title = "Move the button", kind = "switch", def = false, badge = "NEW",
    sub = true, parent = "scanBtn",
    get = function() return cfg().ahScanMove == true end,
    set = function(on)
      cfg().ahScanMove = on and true or nil
      if M.ApplyScanUI then M.ApplyScanUI() end
    end,
    changed = function() return cfg().ahScanMove == true or cfg().ahScanPos ~= nil end,
    reset = function()
      cfg().ahScanMove, cfg().ahScanPos = nil, nil
      if M.ApplyScanUI then M.ApplyScanUI() end
    end,
    extra = function()
      if cfg().ahScanBtn == false then return nil end   -- hidden: nothing to drag
      if cfg().ahScanMove == true then return GOLD .. "Unlocked|r" .. MUT .. DOT .. "drag the button at the auction house|r" end
      if cfg().ahScanPos ~= nil then return MUT .. "Moved from the top right corner" .. DOT .. "Reset puts it back|r" end
    end,
    desc = "Unlocks the button: drag it to a free spot at the auction house, then switch this off to lock it there. It keeps its place when the AH window moves and stays in front of it and of the Midas window.",
    tags = { "move", "unlock", "lock", "drag", "position", "reposition", "place", "overlap", "overlaps", "hidden behind",
      "other addon", "scan button", "move button" } },
  { id = "ahBook", g = "ah", sec = "Docked helpers", title = "Offer book", kind = "switch", def = true,
    get = function() return cfg().ahBook ~= false end,
    set = function(on)
      if M.SetAHDock then M.SetAHDock("book", on, true)
      elseif on then
        cfg().ahBook = nil
        if _G.MidasAHBook then _G.MidasAHBook._dismissed = nil end
      else
        cfg().ahBook = false
        if _G.MidasAHBook then _G.MidasAHBook:Hide() end
      end
    end,
    desc = "Docks the supply ladder of the picked item to the AH window. Its title opens the full chart.",
    tags = { "offer book", "ladder", "supply", "depth", "listings", "undercut", "competition", "dock" } },
  { id = "ahChart", g = "ah", sec = "Docked helpers", title = "Price chart", kind = "switch", def = true, badge = "NEW",
    get = function() return cfg().ahChart ~= false end,
    set = function(on)
      if M.SetAHDock then M.SetAHDock("chart", on, true)
      elseif on then cfg().ahChart = nil
      else cfg().ahChart = false end
    end,
    desc = "Docks the price chart of the picked item next to the offer book, drawn like the big chart. Its title opens the full chart.",
    tags = { "price chart", "chart", "graph", "history", "price history", "dock", "auction window", "intraday" } },
  { id = "ahChartRange", g = "ah", sec = "Docked helpers", title = "Chart timeframe", kind = "seg", def = "7",
    sub = true, parent = "ahChart",
    opts = { { key = "1", label = "1D" }, RANGE4[1], RANGE4[2], RANGE4[3], RANGE4[4] },
    get = function() return M.AHChartRange and M.AHChartRange() or (cfg().ahChartRange or "7") end,
    set = function(k) if M.SetAHChartRange then M.SetAHChartRange(k, true) else cfg().ahChartRange = k end end,
    desc = "How far back the docked chart looks. A setting of its own: the big charts keep theirs.",
    tags = { "timeframe", "range", "period", "1d", "1w", "dock chart", "auction window" } },
  { id = "ahLast", g = "ah", sec = "Docked helpers", title = "Open with the last item", kind = "switch", def = true,
    get = function() return cfg().ahRestore ~= false end,
    set = function(on) if on then cfg().ahRestore = nil else cfg().ahRestore = false end end,
    desc = "Opening the auction house brings the offer book and the price chart back with the item they showed last. Off: they stay away until you pick an item.",
    tags = { "last item", "reopen", "restore", "remember", "on open", "empty", "offer book", "price chart", "dock" } },
  { id = "sellDock", g = "ah", sec = "Docked helpers", title = "Sell helper", kind = "switch", def = true,
    get = function() return cfg().sellDock ~= false end,
    set = function(on)
      if on then
        cfg().sellDock = nil
        if _G.MidasSellDock then _G.MidasSellDock._dismissed = nil end
        if M.ShowSellDock then M.ShowSellDock() end
      else
        cfg().sellDock = false
        if _G.MidasSellDock then _G.MidasSellDock:Hide() end
      end
    end,
    desc = "Your bag items with price data under the sell tab, best sale first. Click one, or drag it into any post slot.",
    tags = { "sell", "what to sell", "bags", "posting", "aux", "dock", "sell tab" } },
  -- changed: unlocked or moved - Reset locks them and docks them to the AH window again
  { id = "ahDockMove", g = "ah", sec = "Docked helpers", title = "Move the docked helpers", kind = "switch", def = false, badge = "NEW",
    get = function() return cfg().ahDockMove == true end,
    set = function(on)
      if M.SetAHDocksUnlocked then M.SetAHDocksUnlocked(on, true) else cfg().ahDockMove = on and true or nil end
    end,
    changed = function() return cfg().ahDockMove == true or cfg().ahDockPos ~= nil end,
    reset = function()
      if M.AHDocksReset then M.AHDocksReset() else cfg().ahDockMove, cfg().ahDockPos = nil, nil end
    end,
    extra = function()
      if cfg().ahDockMove == true then return GOLD .. "Unlocked|r" .. MUT .. DOT .. "drag a helper at the auction house, pull its corner for the size|r" end
      if cfg().ahDockPos ~= nil then return MUT .. "Moved off the auction house window" .. DOT .. "Reset docks them again|r" end
    end,
    desc = "Unlocks offer book, price chart and sell helper: drag one to a place of its own and pull its bottom right corner for another size, then switch this off to lock it there. A moved helper stays where you put it and no longer follows the AH window.",
    tags = { "move", "unlock", "lock", "drag", "position", "resize", "size", "wider", "floating", "free", "undock", "detach",
      "movable", "overlap", "covers", "other addon", "shopping list", "dock", "offer book", "price chart", "sell helper" } },
  -- pop-ups: Home.lua "Pop-ups"
  { id = "popSold", g = "ah", sec = "Pop-ups", title = "Auction sold", kind = "switch", def = false, badge = "NEW",
    get = function() return cfg().popSold == true end,
    set = function(on)
      cfg().popSold = on and true or nil
      if on and M.PopupDemo then M.PopupDemo("sold") end
    end,
    changed = function() return cfg().popSold == true or cfg().popPos ~= nil end,
    reset = function() cfg().popSold, cfg().popPos = nil, nil; if M.PopupPlace then M.PopupPlace() end end,
    desc = "A small pop-up when one of your auctions sells, wherever you are. Drag it to where it suits you, click it for the Trades tab, right-click closes it.",
    tags = { "popup", "pop-up", "notification", "toast", "sold", "sale", "alert", "buyer found", "message" } },
  { id = "popUndercut", g = "ah", sec = "Pop-ups", title = "Auction undercut", kind = "switch", def = false, badge = "NEW",
    get = function() return cfg().popUndercut == true end,
    set = function(on)
      cfg().popUndercut = on and true or nil
      if on and M.PopupDemo then M.PopupDemo("undercut") end
    end,
    desc = "A small pop-up when a newer price is below what you ask: after a scan, an item you look at in the auction house, or prices from the data sharing. The game itself does not report undercuts. Each one shows once; weapons and armor stay out.",
    tags = { "popup", "pop-up", "notification", "toast", "undercut", "outbid", "cheaper", "repost", "alert", "message" } },
  -- the look of both; moving a slider shows an example on screen
  { id = "popScale", g = "ah", sec = "Pop-ups", title = "Pop-up size", kind = "slider", min = 7, max = 20, def = 10, badge = "NEW",
    get = function() return M.PopupLook and math.floor(M.PopupLook("popScale") * 10 + 0.5) or 10 end,
    set = function(v) cfg().popScale = (v ~= 10) and v / 10 or nil; if M.PopupRestyle then M.PopupRestyle() end end,
    live = function(v) if M.PopupRestyle then M.PopupRestyle(true, "popScale", v / 10) end end,
    fmt = function(v) return (v * 10) .. "%" end, minL = "70%", maxL = "200%",
    desc = "Makes the sold and undercut pop-ups larger or smaller, icon and text together. Comes on top of the text size of Midas. An example shows while you move the slider.",
    tags = { "popup", "pop-up", "notification", "toast", "size", "scale", "bigger", "smaller", "larger", "text size", "font size", "sold", "undercut" } },
  { id = "popAlpha", g = "ah", sec = "Pop-ups", title = "Pop-up opacity", kind = "slider", min = 3, max = 10, def = 10, badge = "NEW",
    get = function() return M.PopupLook and math.floor(M.PopupLook("popAlpha") * 10 + 0.5) or 10 end,
    set = function(v) cfg().popAlpha = (v ~= 10) and v / 10 or nil; if M.PopupRestyle then M.PopupRestyle() end end,
    live = function(v) if M.PopupRestyle then M.PopupRestyle(true, "popAlpha", v / 10) end end,
    fmt = function(v) return (v * 10) .. "%" end, minL = "30%", maxL = "100%",
    desc = "Lets the game show through the pop-ups. Under your mouse a pop-up is always solid.",
    tags = { "popup", "pop-up", "notification", "toast", "opacity", "alpha", "transparent", "transparency", "see through", "fade", "sold", "undercut" } },
  { id = "popFont", g = "ah", sec = "Pop-ups", title = "Pop-up font", kind = "seg", def = "midas", badge = "NEW",
    opts = (function()
      local l = { { key = "midas", label = "Same as Midas" } }
      for _, f in ipairs(T.FaceList()) do l[#l + 1] = f end
      return l
    end)(),
    get = function()
      local k = M.PopupLook and M.PopupLook("popFont")
      for _, f in ipairs(T.FaceList()) do if f.key == k then return k end end
      return "midas"
    end,
    set = function(k) cfg().popFont = (k ~= "midas") and k or nil; if M.PopupRestyle then M.PopupRestyle(true) end end,
    reset = function() cfg().popFont = nil; if M.PopupRestyle then M.PopupRestyle() end end,
    desc = "A font of their own for the pop-ups. Same as Midas follows Font under Interface.",
    tags = { "popup", "pop-up", "notification", "toast", "font", "typeface", "lettering", "readable", "inter", "friz", "arial", "sold", "undercut" } },
  { id = "popHold", g = "ah", sec = "Pop-ups", title = "Pop-up time on screen", kind = "slider", min = 3, max = 30, def = 7, badge = "NEW",
    get = function() return M.PopupLook and math.floor(M.PopupLook("popHold") + 0.5) or 7 end,
    set = function(v) cfg().popHold = (v ~= 7) and v or nil end,
    live = function(v) if M.PopupRestyle then M.PopupRestyle(true, "popHold", v) end end,
    fmt = function(v) return v .. " s" end, minL = "3 s", maxL = "30 s",
    desc = "How long a pop-up stays before it fades. It waits as long as your mouse is on it.",
    tags = { "popup", "pop-up", "notification", "toast", "duration", "time", "seconds", "longer", "shorter", "how long", "disappears", "too fast", "timeout", "sold", "undercut" } },

  -- Charts --------------------------------------------------------------------
  { id = "chartRange", g = "chart", sec = "Timeframes", title = "Big charts", kind = "seg", def = "all",
    opts = { { key = "1", label = "1D" }, RANGE4[1], RANGE4[2], RANGE4[3], RANGE4[4] },
    get = function() return cfg().chartRange or "all" end,
    set = function(k) if M.SetChartRange then M.SetChartRange(k) else cfg().chartRange = k end end,
    desc = "How far back the large charts look. One setting for all of them; the Charts and Net Worth tabs show the same choice.",
    tags = { "timeframe", "range", "history", "period", "days", "zoom out" } },
  { id = "previewRange", g = "chart", sec = "Timeframes", title = "Preview cards", kind = "seg", def = "all", opts = RANGE4,
    get = function() return cfg().previewRange or "all" end,
    set = function(k) cfg().previewRange = k; redraw() end,
    desc = "The hover charts on the Watchlist and Trades tabs and the net-worth card on Start.",
    tags = { "sparkline", "small chart", "preview", "watchlist chart", "hover chart" } },
  { id = "alertLines", g = "chart", sec = "Lines", title = "Price alert lines", kind = "switch", def = true,
    get = function() return cfg().alertLines ~= false end,
    set = function(on) if on then cfg().alertLines = nil else cfg().alertLines = false end redraw() end,
    desc = "Your below and above alerts as dashed lines in the big chart: green buy side, gold sell side.",
    tags = { "alerts", "price alert", "limit", "dashed line", "threshold", "notify" } },
  { id = "chartValueTicks", g = "chart", sec = "Lines", title = "Price axis labels", kind = "switch", def = false, badge = "NEW",
    get = function() return cfg().chartValueTicks == true end,
    set = function(on) cfg().chartValueTicks = on and true or nil; redraw() end,
    desc = "Round price values with faint guide lines along the left edge of the big chart on the Charts tab.",
    tags = { "value ticks", "price labels", "axis labels", "y axis", "round numbers", "scale", "grid lines", "chart labels" } },
  { id = "chartSpread", g = "chart", sec = "Lines", title = "Price spread", kind = "switch", def = false, badge = "NEW",
    get = function() return cfg().chartSpread == true end,
    set = function(on) cfg().chartSpread = on and true or nil; redraw() end,
    desc = "One bar per day behind the line: how the units on offer spread over the prices. Recorded with each full scan, kept for 90 days. Also the Spread box above the big chart.",
    tags = { "spread", "quantity", "supply", "distribution", "box plot", "boxplot", "range", "median", "percentile", "volatility", "high low" } },
  { id = "chartNeutral", g = "chart", sec = "Lines", title = "Neutral AH line", kind = "switch", def = false,
    get = function() return cfg().chartNeutral == true end,
    set = function(on) cfg().chartNeutral = on and true or nil; redraw() end,
    desc = "Your own scans at the neutral auction houses (Booty Bay, Gadgetzan, Everlook) as a rose line in the big chart. Never shared.",
    tags = { "neutral", "neutral ah", "booty bay", "gadgetzan", "everlook", "goblin", "cross faction" } },
  { id = "lineStyle", g = "chart", sec = "Lines", title = "Line style", kind = "seg", def = "smooth", badge = "NEW",
    opts = { { key = "smooth", label = "Smooth" }, { key = "crisp", label = "Crisp" } },
    get = function() return cfg().crispLines and "crisp" or "smooth" end,
    set = function(k) cfg().crispLines = (k == "crisp") or nil; redraw() end,
    desc = "Soft anti-aliased chart lines, or crisp pixel lines.",
    tags = { "smooth", "crisp", "jagged", "anti-aliasing", "blurry lines", "sharp lines" }, cmd = "/midas lines" },

  -- Fair price ----------------------------------------------------------------
  { id = "fairHalflife", g = "fair", sec = "Recency", title = "Half-life", kind = "slider", min = 2, max = 14, def = 7,
    get = function() return (M.FairHalflife and M.FairHalflife()) or 7 end,
    set = function(v)
      cfg().fairHalflife = (v ~= 7) and v or nil
      if M.DirtyAnalysis then M.DirtyAnalysis(true, false, "settings") end
      redraw(); refreshUI()
    end,
    live = function(v, s) if s.renderFair then s.renderFair(v) end end,
    fmt = function(v) return v .. " days" end, minL = "reactive", maxL = "steady",
    desc = "Short: Fair chases the latest scan days and reacts fast. Long: Fair smooths over two weeks and shrugs off short dips.",
    help = { "The market base behind Fair weighs each scan day by 0.5^(age / half-life), over the last 14 days.",
      "Changing it re-prices everything that reads Fair: signals, scores and the net-worth valuation. The scanned history stays untouched." },
    tags = { "fair price", "average", "smoothing", "half-life", "reactive", "weighting", "market value", "median", "valuation", "net worth value", "how is fair calculated" } },
  { id = "fairDemo", g = "fair", sec = "Recency", kind = "fair", browseOnly = true },

  -- Features ------------------------------------------------------------------
  { id = "crafting", g = "feat", sec = "Modules", title = "Crafting", kind = "switch", def = true, badge = "BETA",
    get = function() return (not M.CraftingOn) or M.CraftingOn() end,
    set = function(on) if M.SetCraftingOn then M.SetCraftingOn(on) end end,
    desc = "Prices every recipe from your scans: the Crafting tab, the Crafted line in charts and the craft lines in tooltips.",
    tags = { "crafting", "professions", "recipes", "tech tree", "make or buy", "craft profit", "disable crafting", "performance" } },
  { id = "hideCraftDialog", g = "feat", sec = "Modules", title = "Hide crafting dialog when crafting in Midas",
    kind = "switch", def = false, sub = true, parent = "crafting",
    hidden = function() return not M.MODERN_AH end,
    get = function() return cfg().hideCraftDialog == true end,
    set = function(on)
      cfg().hideCraftDialog = on and true or nil
      if not on and M.RestoreCraftDialog then M.RestoreCraftDialog() end
    end,
    desc = "Hide the Blizzard profession window only when Midas opens it. An already open window stays visible.",
    tags = { "hide crafting dialog", "professions", "blizzard window", "crafting table" } },
  { id = "craftForget", g = "feat", sec = "Modules", title = "Known recipes", kind = "button", btn = "Forget", confirm = true, badge = "NEW",
    act = function()
      if M.CraftForget then M.CraftForget() end
      M.Print("known recipes forgotten - open each profession window once on every character")
    end,
    status = function()
      local n, k = 0, 0
      if M.CraftKnownCount then n, k = M.CraftKnownCount() end
      if n == 0 then return "Nothing recorded yet." end
      return string.format("%d recipe%s of %d character%s on record.", n, n == 1 and "" or "s", k, k == 1 and "" or "s")
    end,
    desc = "Forgets which recipes your characters know, on every realm. Midas learns them again when you open each character's own profession windows. To hide recipes nobody knows, tick Known recipes in the Crafting tab.",
    tags = { "crafting", "recipes", "known recipes", "professions", "reset recipes", "forget", "clear", "relearn", "wrong recipes", "linked profession" } },
  { id = "ledger", g = "feat", sec = "Modules", title = "Ledger recording", kind = "switch", def = true, badge = "BETA",
    get = function() return cfg().ledgerOff ~= true end,
    set = function(on) cfg().ledgerOff = (not on) and true or nil end,
    desc = "Books every gold and item flow for the Ledger tab. Off stops new bookings; the history stays. What your materials cost is still followed for the margin of your sales.",
    tags = { "ledger", "gold log", "income", "expenses", "bookkeeping", "where did my gold go", "gold tracking", "transactions" }, cmd = "/midas ledger" },
  { id = "hardcore", g = "feat", sec = "Net worth", title = "Hardcore characters", kind = "switch", def = false,
    get = function() return cfg().hcMode == true end,
    view = function() return M.HCMode and M.HCMode() or false end,
    locked = function() return cfg().hcMode ~= true and M.HCMode and M.HCMode() or false end,
    set = function(on) cfg().hcMode = on and true or nil; refreshUI() end,
    desc = "Characters you take out of net worth rest in a graveyard as fallen; logging in alive on one counts it again.",
    extra = function(o) if o.locked() then return MUT .. "Always on here: this realm plays by the Hardcore rules.|r" end end,
    tags = { "hardcore", "hc", "dead", "death", "graveyard", "fallen", "self-found", "exclude character", "net worth" } },
  { id = "starterWatch", g = "feat", sec = "Watchlist", title = "Starter watchlist", kind = "switch", def = true,
    get = function() return cfg().starterWatch ~= false end,
    set = function(on)
      if on then cfg().starterWatch = nil else cfg().starterWatch = false end
      local n = M.ApplyStarterWatch and M.ApplyStarterWatch(on) or 0
      if on then
        M.Print("Starter watchlist: " .. n .. " item" .. (n == 1 and "" or "s") .. " added.")
      else
        M.Print("Starter watchlist: " .. n .. " starter item" .. (n == 1 and "" or "s") .. " removed - your own picks stay.")
      end
      refreshUI()
    end,
    desc = "About 80 proven items for a new install. Off removes exactly those; your own picks stay.",
    tags = { "watchlist", "starter", "default items", "reset watchlist", "clear watchlist", "beginner" } },
  { id = "groupOrder", g = "feat", sec = "Watchlist", title = "Group order", kind = "seg", badge = "NEW",
    opts = { { key = "MANUAL", label = "Your own" }, { key = "AZ", label = "A\226\128\147Z" } }, def = "MANUAL",
    get = function() return (M.WatchGroupSortMode and M.WatchGroupSortMode() == "az") and "AZ" or "MANUAL" end,
    set = function(k) if M.SetWatchGroupSort then M.SetWatchGroupSort(k == "AZ" and "az" or "manual") end; refreshUI() end,
    desc = "The order of the watchlist groups. Your own: drag a group chip or header onto another group, or use Move in its right-click menu. A\226\128\147Z keeps them sorted by name, new groups too.",
    tags = { "watchlist", "groups", "sort groups", "reorder", "order", "alphabetical", "drag", "move group", "delete group", "rename group" } },

  -- Data sharing --------------------------------------------------------------
  { id = "privacy", g = "share", sec = "At a glance", kind = "privacy", browseOnly = true },
  { id = "companion", g = "share", sec = "midasmarket.app \194\183 Datalink", title = "Midas Companion app", kind = "button", btn = "Get the app",
    btnShown = function() local i = dl(); return not (i.app or i.found) end,
    act = function() if M.ShowLinkCopy then M.ShowLinkCopy(M.DATALINK_URL, "Midas Companion") end end,
    status = function()
      local i = dl()
      if i.app then
        local t = GRN .. "v" .. i.app .. " found|r"
        if type(i.checked) ~= "number" or i.checked <= 0 then return t .. MUT .. DOT .. "no server check yet|r" end
        local days = math.floor((time() - i.checked) / 86400)
        if days >= 2 then return t .. GOLD .. DOT .. "no server check for " .. days .. " days|r" end
        return t .. MUT .. DOT .. "last check " .. date("%d.%m. ", i.checked) .. M.Clock(i.checked) .. "|r"
      elseif i.found then
        return GRN .. "found|r" .. MUT .. DOT .. "an update shows its version here|r"
      end
      return RED .. "not found|r"
    end,
    desc = "The free desktop app that uploads what you share and brings the server prices of your market into the game.",
    tags = { "companion", "uplink", "desktop app", "download", "website", "midasmarket", "app" } },
  { id = "dlShare", g = "share", sec = "midasmarket.app \194\183 Datalink", title = "Share my scans with midasmarket.app", kind = "switch", def = false,
    get = function() return dl().share == true end,
    set = function(on) if M.DatalinkSetShare then M.DatalinkSetShare(on) end end,
    desc = "Prices and amounts from your AH scans, and once your last 90 days. Never character, guild or gold data.",
    extra = function()
      local i = dl()
      if i.legacy then
        if i.appReady then
          return RED .. "The old Midas_Uplink addon is still installed.|r" .. WHT .. " It is part of Midas now: quit the game and delete the Midas_Uplink folder in Interface\\AddOns - your settings carry over.|r"
        end
        return RED .. "The old Midas_Uplink addon is still installed.|r" .. WHT .. " Update the Midas Companion app (midasmarket.app/download), then delete the Midas_Uplink folder in Interface\\AddOns.|r"
      elseif i.share then
        local q, pq = i.queue or 0, i.pqueue or 0
        return string.format("Kept for the app  %s%d|r full %s" .. DOT .. "%s%d|r price %s%s",
          WHT, q, q == 1 and "scan" or "scans", WHT, pq, pq == 1 and "scan" or "scans",
          i.newest and (MUT .. DOT .. "newest " .. date("%d.%m. ", i.newest) .. M.Clock(i.newest) .. "|r") or "")
      end
      return ""
    end,
    help = { "After every full scan Midas hands the offer book (the 20 cheapest prices of each item and how much is listed) to the companion app, which uploads it to midasmarket.app. Between full scans each complete price scan follows with the cheapest price and amount of each item. Once per market it also sends the daily prices of your last 90 days.",
      "Realm, faction and game version come along, and for the scanned items their names and item data - nothing about your characters, guild, gold or bags. Off clears what is still waiting." },
    tags = { "privacy", "upload", "share", "website", "datalink", "contribute", "what is sent", "data" }, cmd = "/midas datalink" },
  { id = "dlPrices", g = "share", sec = "midasmarket.app \194\183 Datalink", title = "Load server prices", kind = "switch", def = true,
    get = function() return dl().prices ~= false end,
    set = function(on) if M.DatalinkSetPrices then M.DatalinkSetPrices(on) end end,
    desc = "Fills the gaps in your history with the daily prices of your market. Your own scans always win. Applies after /reload.",
    extra = function()
      local i = dl()
      if not i.prices then return MUT .. "Server prices off - Midas ignores them from the next login or /reload.|r" end
      if i.market then
        return string.format("Server prices  %s%s|r" .. DOT .. "%s" .. DOT .. "%s%d items|r", WHT, i.market,
          date("%d.%m. ", i.priceTs or 0) .. M.Clock(i.priceTs or 0), WHT, i.priceItems or 0)
      end
      if i.app or i.found then return MUT .. "Server prices  none for this market yet - they arrive after the next /reload.|r" end
      return MUT .. "Server prices  none - the companion app brings them.|r"
    end,
    tags = { "server prices", "download prices", "missing data", "no data", "empty chart", "new realm", "history", "fill gaps" }, cmd = "/midas prices" },
  { id = "sync", g = "share", sec = "In game \194\183 Community sync", title = "Sync with my guild", kind = "switch", def = true,
    get = function() return cfg().share == true end,
    set = function(on)
      cfg().share = on and true or false
      if on and M.CommSync and C_Timer then C_Timer.After(0.3, function() M.CommSync() end) end
    end,
    desc = "Shares scans with your guild over hidden addon messages, invisible to other players.",
    tags = { "guild", "sync", "share", "community", "addon messages", "privacy", "comm" }, cmd = "/midas share" },
  { id = "trust", g = "share", sec = "In game \194\183 Community sync", title = "Accept data from", kind = "seg", def = "all",
    opts = { { key = "all", label = "Everyone" }, { key = "guild", label = "Guild only" } },
    get = function() return cfg().shareTrust == "guild" and "guild" or "all" end,
    set = function(k) cfg().shareTrust = k end,
    desc = "Whose shared scans Midas merges into your archive: everyone on the realm, or only your guild.",
    tags = { "trust", "guild only", "filter", "bad data", "fake prices", "manipulation" }, cmd = "/midas trust" },
  { id = "vicinity", g = "share", sec = "In game \194\183 Community sync", title = "Nearby Midas users", kind = "seg", def = "yell",
    opts = { { key = "off", label = "Off" }, { key = "say", label = "Say" }, { key = "yell", label = "Yell" } },
    get = function() return cfg().vicinity or "off" end,
    set = function(k) cfg().vicinity = k end,
    desc = "Cross-guild sync at the AH: only data manifests and requests, never bulk scans. Say reaches players next to you, Yell the whole building.",
    tags = { "cross-guild", "say", "yell", "nearby", "vicinity", "range", "other guilds" }, cmd = "/midas vicinity" },

  -- Advanced ------------------------------------------------------------------
  { id = "syncNow", g = "adv", sec = "Sync", title = "Sync now", kind = "button", btn = "Sync now",
    act = function() if M.CommSync then M.CommSync() end end,
    status = function()
      local info = M.CommInfo and M.CommInfo()
      if not info then return nil end
      local n = #(info.online or {})
      return (info.share and (GRN .. "on|r") or (RED .. "off|r")) .. DOT .. n .. " Midas user" .. (n == 1 and "" or "s") .. " online"
    end,
    desc = "Sends a sync manifest to your guild and to nearby users right away.",
    tags = { "sync now", "force sync", "refresh", "peers", "log", "status" }, cmd = "/midas sync" },
  { id = "syncLog", g = "adv", sec = "Sync", kind = "log", browseOnly = true },
  { id = "imports", g = "adv", sec = "Archive", title = "Price imports", kind = "button", btn = "Re-check",
    act = function() if M.ImportExternal then M.ImportExternal(true) end end,
    status = importLine,
    desc = "Reads the price databases of Auctionator and aux into your history.",
    tags = { "auctionator", "aux", "import", "other addons", "price database" }, cmd = "/midas import" },
  -- how long the archive keeps daily prices (Core.lua M.KeepDays, M.KeepImportedDays);
  -- the clean-up (Data.lua M.Prune) runs on "Clean up", and at every login while
  -- one of the two keeps less than the default (M.PruneAuto)
  { id = "keepDays", g = "adv", sec = "Archive", title = "Keep history", kind = "seg", def = "730", badge = "NEW",
    opts = { { key = "730", label = "2 years" }, { key = "365", label = "1 year" }, { key = "180", label = "6 months" },
      { key = "90", label = "3 months" }, { key = "60", label = "2 months" } },
    get = function() return tostring(M.KeepDays and M.KeepDays() or 730) end,
    set = function(k)
      local d = tonumber(k)
      cfg().keepDays = (d and d ~= 730) and d or nil
    end,
    desc = "How long Midas keeps the prices of an item, your own scans included. Older ones are removed at the next login or with Clean up below. A shorter history saves memory and makes the login faster.",
    tags = { "keep history", "history length", "how long", "retention", "memory", "crash", "stutter", "lag", "database size",
      "file size", "savedvariables", "slow login", "delete old data", "storage", "companion" } },
  { id = "keepImported", g = "adv", sec = "Archive", title = "Keep prices you did not scan", kind = "seg", def = "all", badge = "NEW",
    opts = { { key = "all", label = "As long as your own" }, { key = "90", label = "90 days" }, { key = "30", label = "30 days" },
      { key = "14", label = "14 days" } },
    get = function()
      local v = cfg().keepImported
      if v == 90 or v == 30 or v == 14 then return tostring(v) end
      return "all"
    end,
    set = function(k) cfg().keepImported = tonumber(k) end,
    desc = "Daily prices no scan of yours brought in: the server prices of the companion app, Auctionator, aux and other imports, and rows the guild sync sends without a scan. Older ones are removed at the next login or with Clean up below, and the imports leave them out.",
    tags = { "server prices", "companion", "imported prices", "auctionator", "aux", "import", "memory", "crash", "stutter",
      "lag", "database size", "file size", "savedvariables", "midasmarket", "retention" } },
  -- Archive.lua: the two steps that make the history thinner with its age
  { id = "thinOld", g = "adv", sec = "Archive", title = "Older prices", kind = "seg", def = "week", badge = "NEW",
    opts = { { key = "week", label = "One per week" }, { key = "day", label = "Every day" } },
    get = function() return cfg().thinOld == false and "day" or "week" end,
    set = function(k) if k == "day" then cfg().thinOld = false else cfg().thinOld = nil end end,
    desc = "After three months Midas keeps one price per week, the middle one of its days, and after a year one per four weeks. A long chart looks the same and the saved file stays small. Every day keeps them all; what is thinned out already does not come back.",
    tags = { "thin out", "weekly", "per week", "per month", "compress", "compression", "old prices", "history", "resolution", "memory",
      "file size", "savedvariables", "slow login", "storage", "database size", "retention" } },
  { id = "keepVariants", g = "adv", sec = "Archive", title = "Imported prices of gear variants", kind = "seg", def = "30", badge = "NEW",
    opts = { { key = "30", label = "30 days" }, { key = "all", label = "As long as the rest" } },
    get = function() return cfg().keepVariants == "all" and "all" or "30" end,
    set = function(k) if k == "all" then cfg().keepVariants = "all" else cfg().keepVariants = nil end end,
    desc = "Auctionator keeps a price history for every suffix of a piece of gear (of the Eagle, of the Bear ...), often more rows than all other items together. Midas keeps those days for 30 days. Variants on your watchlist or with a price alert keep their whole history.",
    tags = { "suffix", "variant", "of the eagle", "of the bear", "gear", "auctionator", "import", "memory", "file size",
      "savedvariables", "database size", "retention", "slow login" } },
  { id = "prune", g = "adv", sec = "Archive", title = "Archive cleanup", kind = "button", btn = "Clean up", confirm = true,
    act = function() if M.Prune then M.Prune() end end,
    status = function()
      if M._pruneRunning then return GOLD .. "cleaning up ...|r" end
      -- what the last clean-up of this session counted
      local c = M.lastPrune
      if type(c) ~= "table" or type(c.rows) ~= "number" then return nil end
      local num = M.CountText or tostring
      local t = WHT .. num(c.rows) .. "|r prices"
      if (c.old or 0) > 0 then t = t .. ", " .. WHT .. num(c.old) .. "|r of them older than 3 months" end
      if type(c.noScan) == "number" then t = t .. ", " .. WHT .. num(c.noScan) .. "|r not your own scans" end
      return t
    end,
    desc = "Removes the prices older than Keep history and the ones you did not scan older than their own limit, and thins out the older ones. Runs by itself once a week after the login, and at every login once one of the first two limits above is shorter than its default; Clean up runs it now. Saves memory and login time; it cannot be undone.",
    tags = { "delete old data", "storage", "memory", "savedvariables", "file size", "slow login", "prune", "clean up",
      "crash", "stutter", "lag", "database size", "companion", "server prices" }, cmd = "/midas prune" },
  -- its own row with a chart (buildSpike); title, desc and tags for the search
  { id = "spike", g = "adv", sec = "Archive", title = "Repair a price spike", kind = "spike",
    desc = "A bought-out market can leave scans far above the real price, and one such spike squashes the 1W chart. Pick the item and a limit: what lies above it leaves the item's history, and the guild sync, the server and the price imports cannot bring it back.",
    tags = { "spike", "outlier", "price spike", "bought out", "buyout", "wrong price", "bad scan", "delete scan",
      "remove point", "chart flat", "fix chart", "repair", "cut", "clean data" } },
  { id = "realms", g = "adv", sec = "Archive", title = "Stored realms", kind = "button", btn = "List in chat",
    act = function() if SlashCmdList and SlashCmdList["MIDAS"] then SlashCmdList["MIDAS"]("realms") end end,
    desc = "Lists every realm Midas keeps data for. A realm was renamed? /midas realmmerge <old name> moves its history here.",
    tags = { "realm", "rename", "merge", "transfer", "lost data", "history missing", "realms", "realmmerge" }, cmd = "/midas realms" },
  { id = "perf", g = "adv", sec = "Troubleshooting", title = "Performance check", kind = "button", btn = "Measure 15 s",
    act = function() if M.PerfReport then M.PerfReport() end end,
    desc = "Measures for 15 seconds what Midas does in the background and prints it to chat.",
    tags = { "lag", "fps", "stutter", "performance", "slow", "cpu", "freeze" }, cmd = "/midas perf" },
  { id = "market", g = "adv", sec = "Troubleshooting", title = "Detected market", kind = "button", btn = "Details",
    act = function() if M.PrintMarketProbe then M.PrintMarketProbe() end end,
    status = function() return M.RealmKey and (WHT .. M.RealmKey() .. "|r") or nil end,
    desc = "What Midas detects as the market of this character: realm, faction and ruleset.",
    tags = { "realm", "faction", "ruleset", "market", "wrong realm", "diagnostics" }, cmd = "/midas market" },
}
local OPT = {}
-- an option into the lookup, with its search words in lower case (the options
-- above at load time, and every option registered later)
local function index(o)
  OPT[o.id] = o
  o._tags = {}
  for i, t in ipairs(o.tags or {}) do o._tags[i] = t:lower() end
end
-- one font only (Chinese / Korean clients): nothing to choose
if #T.FaceList() < 2 then
  for i = #OPTS, 1, -1 do
    if OPTS[i].id == "fontFace" or OPTS[i].id == "popFont" then table.remove(OPTS, i) end
  end
end
for _, o in ipairs(OPTS) do index(o) end
M.SETTINGS_OPTS, M.SETTINGS_GROUPS = OPTS, GROUPS

-- ===== options and groups of modules =========================================
-- M.RegisterSettingsGroup(g) -> true | false, err
--   g = { id, name, blurb, order }
--   id     "<moduleId>" or "<moduleId>.<name>"; the eight core ids are reserved
--   name   the text in the group list (required)
--   blurb  the line under the group title (default "")
--   order  sorts the module groups among themselves (default 1000 + n);
--          they always follow the eight core groups
-- M.RegisterSetting(opt) -> true | false, err
--   opt = { id, g, sec, title, kind, def, get, set, run, desc, tags, cmd, badge,
--           sub, parent, opts (seg), min, max, fmt, minL, maxL (slider), btn,
--           confirm, status, btnShown (button), extra, help, hidden, changed,
--           reset, live, noReset }
--   id     "<moduleId>.<name>", required dot; ids without a dot belong to the
--          core, the ids of the options above are reserved
--   g      an existing group id (default: the group "<moduleId>", if registered)
--   sec    the section inside the group (default: the group name)
--   kind   switch | seg | slider | button (preview, fair, privacy, log,
--          spike and tabs stay core-only)
--   get, set  required for switch, seg and slider; run (or act) for button.
--          Midas stores nothing for a module: the module keeps its own value.
--   opt.module = "<moduleId>" is set from the id prefix. Every callback of a
--   module option runs through M.ModuleCall (a plain pcall while that is
--   missing): a get that fails shows the default, the rows of a module that was
--   stopped are greyed out and take no click.
-- Error words: "id" (not a table / malformed id / no name), "reserved",
--   "unknown module" (only checked while M.Module exists), "duplicate",
--   "group" (no such group), "kind" (unknown kind, seg without opts, slider
--   without a finite min < max), "getset" (get / set / run missing).
--   A field of the wrong type is refused with its own name as the error word:
--     group: "name" (not a string), "blurb" (not a string), "order" (not a
--       finite number)
--     option: texts "title", "desc", "sec", "btn", "cmd", "badge", "minL",
--       "maxL" (string); "sub", "confirm", "noReset" (boolean); "parent"
--       (string); "min", "max" (finite number); "def" (switch: boolean,
--       slider: finite number, seg: one of the keys, button: none); "opts"
--       (a list of { key = string | number, label = string }, keys unique);
--       "tags" (a string or a list of strings); "help" (a list of strings);
--       "run", "act", "changed", "reset", "hidden", "extra", "status",
--       "btnShown", "fmt", "live" (function).
--   Over-long texts are cut (characters): title, sec and cmd 80, desc and help
--   lines 600, btn, minL, maxL, tags and opts labels 40, badge 12, group name
--   80, blurb 600. A slider def outside min..max is moved into the range.
--   What the module's callbacks give back is checked too: get (switch ->
--   boolean, slider -> a number in min..max, seg -> one of the keys, else the
--   default), status / extra / fmt (a string; a number as text, anything else
--   empty - fmt then shows the plain value), btnShown / changed / hidden (a
--   boolean; nil reads as false, anything else as the fallback).
-- Both work before and after the tab is built: a late option gets its row and
-- a late group its place in the group list without a reload.
local RESERVED, RESERVED_G = {}, {}
for _, o in ipairs(OPTS) do RESERVED[o.id] = true end
for _, g in ipairs(GROUPS) do RESERVED_G[g.id] = true end
local CORE_GROUPS = #GROUPS
local RESERVED_MOD = { core = true, ui = true, midas = true }
local MOD_KIND = { switch = true, seg = true, slider = true, button = true }
local nModGroups = 0

-- the module handle of an option ("ledger.x" -> M.Module("ledger"))
local function handleOf(mod) return mod and M.Module and M.Module(mod) or nil end
local function moduleOff(mod)
  local h = handleOf(mod)
  return (h and h.disabled) and true or false
end
-- a module callback: through M.ModuleCall (error count, stop after 10), else
-- a plain pcall that reports to the error handler. act = the callback answers
-- a click of the player (set, a button, reset) and runs through M.ModuleAct:
-- only such a callback may switch tabs (without M.ModuleAct it reads, and a
-- tab switch from it is dropped)
local function pack(...) return { n = select("#", ...), ... } end
local function mcall(mod, act, fn, ...)
  if M.ModuleCall then
    local h = handleOf(mod)
    if h then
      if act and M.ModuleAct then return M.ModuleAct(h, fn, ...) end
      return M.ModuleCall(h, fn, ...)
    end
  end
  local res = pack(pcall(fn, ...))
  if not res[1] and geterrorhandler then pcall(geterrorhandler(), res[2]) end
  return unpack(res, 1, res.n)
end
-- fn wrapped for module mod; a failed call gives fallback
local function wrapped(mod, fn, fallback, act)
  if type(fn) ~= "function" then return nil end
  return function(...)
    local res = pack(mcall(mod, act, fn, ...))
    if res[1] then return unpack(res, 2, res.n) end
    if type(fallback) == "function" then return fallback(...) end
    return fallback
  end
end

-- "ledger.name" -> "ledger"; nil, err for a malformed or reserved id
local function modulePrefix(id)
  if type(id) ~= "string" or id == "" then return nil, "id" end
  if not id:find(".", 1, true) then return nil, "reserved" end
  local mod, rest = id:match("^([a-z][a-z0-9_]*)%.([%w_%.]+)$")
  if not mod or rest:sub(-1) == "." then return nil, "id" end
  if RESERVED_MOD[mod] then return nil, "reserved" end
  if M.Module and not M.Module(mod) then return nil, "unknown module" end
  return mod
end

-- what a module hands over goes into widgets that take no wrong types: the
-- checks below (module options only; the core options are trusted as they are)
local function finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
-- s cut to n characters (UTF-8 sequences and a doubled "|" stay whole)
local function cut(s, n)
  local chars, i, len = 0, 1, #s
  while i <= len do
    chars = chars + 1
    if chars > n then return s:sub(1, i - 1) end
    local b = s:byte(i)
    if b == 124 and s:byte(i + 1) == 124 then i = i + 2
    else i = i + ((b >= 240 and 4) or (b >= 224 and 3) or (b >= 192 and 2) or 1) end
  end
  return s
end
-- a text a module's function gave back: "|" doubled (shown as it is, never a
-- color or texture code)
local function esc(s) return (s:gsub("|", "||")) end
-- a callback's text: a string (cut), a number as text, anything else nil
local function asText(v, n)
  if type(v) == "string" then return cut(esc(v), n) end
  if finite(v) then return tostring(v) end
  return nil
end
-- a callback's flag: a boolean, nil as false, anything else the fallback
local function asFlag(v, fallback)
  if type(v) == "boolean" then return v end
  if v == nil then return false end
  return fallback
end

function M.RegisterSettingsGroup(g)
  if type(g) ~= "table" or type(g.id) ~= "string" then return false, "id" end
  if RESERVED_G[g.id] then return false, "reserved" end
  local mod = g.id:match("^([a-z][a-z0-9_]*)$") or g.id:match("^([a-z][a-z0-9_]*)%.[%w_]+$")
  if not mod then return false, "id" end
  if RESERVED_MOD[mod] then return false, "reserved" end
  if M.Module and not M.Module(mod) then return false, "unknown module" end
  if GROUP[g.id] then return false, "duplicate" end
  if g.name == nil or g.name == "" then return false, "id" end
  if type(g.name) ~= "string" then return false, "name" end
  if g.blurb ~= nil and type(g.blurb) ~= "string" then return false, "blurb" end
  if g.order ~= nil and not finite(g.order) then return false, "order" end
  nModGroups = nModGroups + 1
  local ng = { id = g.id, name = cut(g.name, 80), blurb = g.blurb and cut(g.blurb, 600) or "",
               order = g.order or (1000 + nModGroups), n = nModGroups, module = mod }
  -- after the core groups, by order, then by registration
  local at = #GROUPS + 1
  for i = CORE_GROUPS + 1, #GROUPS do
    local o = GROUPS[i]
    if ng.order < o.order or (ng.order == o.order and ng.n < o.n) then at = i break end
  end
  table.insert(GROUPS, at, ng)
  GROUP[ng.id] = ng
  local s = M.setUI
  if s and s.built then
    s.buildNav()
    s.liveSig = nil
    if s.panel:IsVisible() then s.layout() end
  end
  return true
end

-- text fields of a module option: their limit in characters
local TEXTS = { { "title", 80 }, { "desc", 600 }, { "sec", 80 }, { "cmd", 80 }, { "btn", 40 }, { "minL", 40 },
  { "maxL", 40 }, { "badge", 12 } }
local FLAGS = { "sub", "confirm", "noReset" }
local FUNCS = { "run", "act", "changed", "reset", "hidden", "extra", "status", "btnShown", "fmt", "live" }

-- the copy of a module option with every field checked; nil, word when one is wrong
local function checkFields(opt, kind)
  local o = {}
  for _, t in ipairs(TEXTS) do
    local k, n = t[1], t[2]
    local v = opt[k]
    if v ~= nil then
      if type(v) ~= "string" then return nil, k end
      o[k] = cut(v, n)
    end
  end
  for _, k in ipairs(FLAGS) do
    if opt[k] ~= nil and type(opt[k]) ~= "boolean" then return nil, k end
    o[k] = opt[k]
  end
  for _, k in ipairs(FUNCS) do
    if opt[k] ~= nil and type(opt[k]) ~= "function" then return nil, k end
  end
  if (opt.get ~= nil and type(opt.get) ~= "function") or (opt.set ~= nil and type(opt.set) ~= "function") then
    return nil, "getset"
  end
  if opt.parent ~= nil and type(opt.parent) ~= "string" then return nil, "parent" end
  o.parent = opt.parent
  for _, k in ipairs({ "min", "max" }) do
    if opt[k] ~= nil and not finite(opt[k]) then return nil, k end
    o[k] = opt[k]
  end
  if opt.opts ~= nil then
    if type(opt.opts) ~= "table" then return nil, "opts" end
    local list, seen = {}, {}
    for i, e in ipairs(opt.opts) do
      if type(e) ~= "table" or type(e.label) ~= "string" then return nil, "opts" end
      local key = e.key
      if not (type(key) == "string" or finite(key)) or seen[key] then return nil, "opts" end
      seen[key] = true
      list[i] = { key = key, label = cut(e.label, 40) }
    end
    if #list == 0 then return nil, "opts" end
    o.opts, o._keys = list, seen
  end
  local tags = opt.tags
  if type(tags) == "string" then tags = { tags } end
  o.tags = {}
  if tags ~= nil then
    if type(tags) ~= "table" then return nil, "tags" end
    for i, t in ipairs(tags) do
      if type(t) ~= "string" then return nil, "tags" end
      o.tags[i] = cut(t, 40)
    end
  end
  if opt.help ~= nil then
    if type(opt.help) ~= "table" then return nil, "help" end
    o.help = {}
    for i, ln in ipairs(opt.help) do
      if type(ln) ~= "string" then return nil, "help" end
      o.help[i] = cut(ln, 600)
    end
  end
  local def = opt.def
  if def ~= nil then
    if kind == "switch" then
      if type(def) ~= "boolean" then return nil, "def" end
    elseif kind == "slider" then
      if not finite(def) then return nil, "def" end
      def = math.max(opt.min, math.min(opt.max, def))
    elseif kind == "seg" then
      if not (o._keys and o._keys[def]) then return nil, "def" end
    else
      return nil, "def"
    end
  end
  o.def = def
  return o
end

function M.RegisterSetting(opt)
  if type(opt) ~= "table" then return false, "id" end
  local id = opt.id
  if RESERVED[id] then return false, "reserved" end
  local mod, err = modulePrefix(id)
  if not mod then return false, err end
  if OPT[id] then return false, "duplicate" end
  local g = opt.g
  if g == nil and GROUP[mod] then g = mod end
  if type(g) ~= "string" or not GROUP[g] then return false, "group" end
  local kind = opt.kind
  if not MOD_KIND[kind] then return false, "kind" end
  if kind == "seg" and not (type(opt.opts) == "table" and opt.opts[1]) then return false, "kind" end
  if kind == "slider" and not (finite(opt.min) and finite(opt.max) and opt.max > opt.min and finite(opt.max - opt.min)) then
    return false, "kind"
  end
  local run = opt.run or opt.act
  if kind == "button" then
    if type(run) ~= "function" then return false, "getset" end
  elseif type(opt.get) ~= "function" or type(opt.set) ~= "function" then
    return false, "getset"
  end
  local o, ferr = checkFields(opt, kind)
  if not o then return false, ferr end
  o.id, o.g, o.module, o.kind = id, g, mod, kind
  if o.title == nil or o.title == "" then o.title = id end
  if o.desc == nil then o.desc = "" end
  if o.sec == nil or o.sec == "" then o.sec = GROUP[g].name end
  if o.btn == nil and kind == "button" then o.btn = "Run" end
  if o.parent ~= nil and not OPT[o.parent] then o.parent = nil end
  local keys = o._keys
  o._keys = nil
  -- what a row shows when the module's get fails or gives nothing
  local fb = o.def
  if fb == nil then
    if kind == "switch" then fb = false
    elseif kind == "slider" then fb = o.min
    elseif kind == "seg" then fb = o.opts[1].key end
  end
  -- a value the control can show, else the fallback
  local function valid(v)
    if kind == "switch" then return type(v) == "boolean" end
    if kind == "slider" then return finite(v) end
    if kind == "seg" then return v ~= nil and keys[v] == true end
    return true
  end
  local get = wrapped(mod, opt.get, fb)
  o.get = get and function()
    local v = get()
    if not valid(v) then return fb end
    if kind == "slider" then v = math.max(o.min, math.min(o.max, v)) end
    return v
  end
  o.set = wrapped(mod, opt.set, nil, true)
  o.act = wrapped(mod, run, nil, true)
  local changed, hidden, btnShown = wrapped(mod, opt.changed, false), wrapped(mod, opt.hidden, false),
    wrapped(mod, opt.btnShown, true)
  o.changed = changed and function() return asFlag(changed(), false) end
  o.hidden = hidden and function() return asFlag(hidden(), false) end
  o.btnShown = btnShown and function() return asFlag(btnShown(), true) end
  o.reset = wrapped(mod, opt.reset, nil, true)
  local extra, status = wrapped(mod, opt.extra), wrapped(mod, opt.status)
  o.extra = extra and function(...) return asText(extra(...), 600) end
  o.status = status and function() return asText(status(), 600) end
  if kind == "slider" then
    local fmt = wrapped(mod, opt.fmt)
    o.fmt = function(v) return (fmt and asText(fmt(v), 40)) or tostring(v) end
    -- the module's live preview gets the value, never the tab's internals
    local live = wrapped(mod, opt.live)
    if live then o.live = function(v) live(v) end end
  end
  index(o)
  OPTS[#OPTS + 1] = o
  local h = handleOf(mod)
  if h and type(h.settings) == "table" then h.settings[#h.settings + 1] = id end   -- for /midas modules
  local s = M.setUI
  if s and s.built then
    s.addRow(o)
    s.buildNav()
    s.liveSig = nil
    if s.panel:IsVisible() then s.layout() end
  end
  return true
end

-- a module stopped after its errors: its rows grey out at once
if M.On then
  M.On("MODULE_DISABLED", function()
    local s = M.setUI
    if s and s.built then
      s.liveSig = nil
      if s.panel:IsVisible() then s.layout() end
    end
  end)
end

local SUGGEST = { "font size", "gold icons", "minimap", "auto open", "privacy", "alt click", "hardcore", "missing data" }

-- words of a query that say what to DO ("turn off", "change", "show") rather than
-- what to find; dropped unless the query has nothing else
local STOP = {}
for w in ("a an the to my me i how do does can is it of for in on off show hide turn change changing switch toggle "
  .. "enable disable set setting settings option options make get want where what"):gmatch("%S+") do STOP[w] = true end

-- ===== search ================================================================
local function variants(t)
  if #t > 3 and t:sub(-1) == "s" then return { t, t:sub(1, -2) } end
  return { t }
end
local function wordStart(s, i) return i == 1 or not s:sub(i - 1, i - 1):match("%w") end

-- the query's words, lower case, a leading "/" dropped ("/midas lines")
local function tokens(q)
  local out = {}
  for word in (q or ""):lower():gmatch("%S+") do
    local w = word:gsub("^/+", "")
    if w ~= "" then out[#out + 1] = w end
  end
  return out
end
local function hiList(toks)
  local out = {}
  for _, t in ipairs(toks) do for _, v in ipairs(variants(t)) do out[#out + 1] = v end end
  return out
end

-- text with every hit of the words in the highlight colour
local function hiText(text, toks)
  if not toks or #toks == 0 or not text or text == "" then return text or "" end
  local low, mark = text:lower(), {}
  for _, tk in ipairs(toks) do
    local i = 1
    while true do
      local a, b = low:find(tk, i, true)
      if not a then break end
      for j = a, b do mark[j] = true end
      i = b + 1
    end
  end
  local out, buf, cur = {}, {}, nil
  local function flush()
    if #buf > 0 then
      local t = table.concat(buf)
      out[#out + 1] = cur and (HI .. t .. "|r") or t
      buf = {}
    end
  end
  for j = 1, #text do
    local m = mark[j] == true
    if m ~= cur then flush(); cur = m end
    buf[#buf + 1] = text:sub(j, j)
  end
  flush()
  return table.concat(out)
end

-- nil when a word finds nothing; else { score, chip = why it matched }
local function match(o, toks, full)
  local title, desc, cmd = (o.title or ""):lower(), (o.desc or ""):lower(), (o.cmd or ""):lower()
  local grp = (GROUP[o.g].name .. " " .. (o.sec or "")):lower()
  local tags = o._tags
  local score, via = 0, {}
  for _, tk in ipairs(toks) do
    local best, how = 0, nil
    for _, v in ipairs(variants(tk)) do
      local ti = title:find(v, 1, true)
      if ti then
        local s1 = wordStart(title, ti) and 100 or 80
        if s1 > best then best, how = s1, "title" end
      end
      for _, tg in ipairs(tags) do
        local i = tg:find(v, 1, true)
        if i then
          local s2 = (i == 1) and 72 or (wordStart(tg, i) and 64 or 48)
          if s2 > best then best, how = s2, "tag" end
        end
      end
      if cmd ~= "" and cmd:find(v, 1, true) and best < 44 then best, how = 44, "cmd" end
      if grp:find(v, 1, true) and best < 32 then best, how = 32, "grp" end
      local di = desc:find(v, 1, true)
      if di then
        local s3 = wordStart(desc, di) and 26 or 18
        if s3 > best then best, how = s3, "desc" end
      end
    end
    if best == 0 then return nil end
    score = score + best
    via[#via + 1] = how
  end
  local f = (full or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  local exactTag = false
  for _, tg in ipairs(tags) do if tg == f then exactTag = true break end end
  if exactTag then score = score + 60 elseif title:find(f, 1, true) then score = score + 50 end
  local allTitle, has = true, {}
  for _, h in ipairs(via) do has[h] = true; if h ~= "title" then allTitle = false end end
  local chip
  if not allTitle then
    if has.tag then
      local bt, bn = nil, 0
      for i, l in ipairs(tags) do
        local n = (l == f) and 1 or 0
        for _, tk in ipairs(toks) do
          for _, v in ipairs(variants(tk)) do if l:find(v, 1, true) then n = n + 1 break end end
        end
        if n > bn then bn, bt = n, o.tags[i] end
      end
      if bt then chip = "matched " .. LQ .. hiText(bt, hiList(toks)) .. RQ end
    end
    if not chip and has.cmd then chip = "matched the command " .. o.cmd end
    if not chip and has.desc then chip = "matched in the description" end
    if not chip and has.grp then chip = "matched the group " .. GROUP[o.g].name end
  end
  return { score = score, chip = chip }
end
M.SettingsMatch = match

-- ===== small widgets =========================================================
-- On/off switch with T.Checkbox's interface (b.checked, b:SetChecked, OnClick
-- flips it and calls back). locked = shown, not clickable.
local function Switch(parent, onToggle)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(34, 18)
  b:SetBackdrop(T.FLAT)
  local knob = b:CreateTexture(nil, "OVERLAY")
  knob:SetSize(12, 12)
  b.checked = false
  function b:Paint(hot)
    knob:ClearAllPoints()
    if self.checked then
      self:SetBackdropColor(u(C.accent)); self:SetBackdropBorderColor(u(C.accent))
      knob:SetColorTexture(u(C.bg0)); knob:SetPoint("RIGHT", -3, 0)
    else
      self:SetBackdropColor(u(C.bg0)); self:SetBackdropBorderColor(u(hot and C.accent or C.borderlt))
      knob:SetColorTexture(u(C.sub)); knob:SetPoint("LEFT", 3, 0)
    end
    self:SetAlpha(self.locked and 0.5 or 1)
  end
  function b:SetChecked(v) self.checked = v and true or false; self:Paint(false) end
  b:SetScript("OnClick", function(self)
    if self.locked then return end
    self:SetChecked(not self.checked)
    if onToggle then onToggle(self.checked) end
  end)
  b:SetScript("OnEnter", function(self) self:Paint(true) end)
  b:SetScript("OnLeave", function(self) self:Paint(false) end)
  b:Paint(false)
  return b
end
M.SettingsSwitch = Switch      -- the QUICK SETTINGS tile of the Start page (Home.lua)

-- a plain text button ("Reset", "Show in Tooltips  >")
local function LinkButton(parent, size, colorKey)
  local b = CreateFrame("Button", nil, parent)
  local fs = T.Text(b, size, colorKey, T.FONT_MED)
  fs:SetPoint("LEFT", 0, 0)
  b.fs, b._size, b._col = fs, size, colorKey
  function b:SetLabel(t)
    if t ~= nil then self._label = t end
    fs:SetText(self._label or "")
    self:SetSize(math.ceil(fs:GetStringWidth() or 0) + 2, lineH(self._size) + 4)
  end
  b:SetScript("OnEnter", function() fs:SetTextColor(u(C.text)) end)
  b:SetScript("OnLeave", function() fs:SetTextColor(u(C[colorKey])) end)
  return b
end

local function fitButton(b)
  b:SetWidth(math.ceil((b.text and b.text:GetStringWidth()) or 60) + 26)
  b:SetHeight(math.max(22, lineH(T.SIZE.body) + 6))
end

-- ===== the tooltip preview (mirrors Tooltip.lua's example output) ===========
local PREVIEW = {
  { "|cffE8B44AMidas|r",                            "|cff5CD178+18% above fair|r", key = "head" },
  { "|cff5CD178Current  12g 34s|r",                 "Fair (~52%)  10g 50s", key = "price" },
  { "Stack x20  246g 80s",                          "Fair  210g", key = "stack" },
  { "Vendor  6s",                                   "AH after cut  11g 72s", key = "vendor" },
  { "Vendor x20  1g 20s",                           "AH after cut  234g 46s", key = "vendorStack" },
  { "Craft  |cffFDCC619g 40s|r  |cff5CD178+24%|r",  "|cff9E8CFAfair 9g 10s|r  |cff5CD178+20%|r", key = "craft" },
  { "Sells  ~6.0/day \194\183 Steady",               "Quick-sell  9g 80s", key = "sells" },
  { "In AH now:  14",                               "Avg in AH:  11", key = "supply" },
  { "|cff5CD178Sell odds at current price  ~44%|r", "", key = "odds" },
  { "You paid  8g 20s avg  \194\183  9g 10s last  (2d ago)", "", key = "paid" },
}
-- the line of "What you paid" by the choice of "You paid shows"
local PREVIEW_PAID = {
  last = { "Last paid  9g 10s  (2d ago)", "" },
  avg  = { "You paid  8g 20s avg  (12 bought)", "" },
}

local function buildPreview(r)
  r.cap = T.Text(r, T.SIZE.tiny, "muted", T.FONT_SEMI); r.cap:SetText("LIVE PREVIEW")
  local pv = CreateFrame("Frame", nil, r, "BackdropTemplate")
  pv:SetBackdrop(T.FLAT); pv:SetBackdropColor(0.03, 0.03, 0.06, 0.96); pv:SetBackdropBorderColor(0.42, 0.42, 0.50, 1)
  pv:SetSize(300, 135)
  r.pv = pv
  r.pvName = T.Text(pv, 13, nil, nil, true); r.pvName:SetTextColor(1, 1, 1); r.pvName:SetText("Thorium Bar")
  r.pvL, r.pvR = {}, {}
  for i = 1, #PREVIEW do
    r.pvL[i] = T.Text(pv, T.SIZE.small, "sub", nil, true)
    r.pvR[i] = T.Text(pv, T.SIZE.small, "sub", nil, true); r.pvR[i]:SetJustifyH("RIGHT")
  end
  r.pvOff = T.Text(pv, T.SIZE.small, "muted", nil, true); r.pvOff:SetText("No Midas lines on item tooltips.")
  r.note = T.Text(r, T.SIZE.small, "sub"); r.note:SetWordWrap(true); r.note:SetJustifyH("LEFT"); r.note:SetJustifyV("TOP")
  function r:fill()
    local c = cfg()
    local mode = c.tooltipMode or "full"
    local craft = c.tooltipCraft ~= false and (not M.CraftingOn or M.CraftingOn())
    local coins = M.CoinIconsOn and M.CoinIconsOn()
    -- the same rule as Tooltip.lua: the market lines by mode, the extra lines by their own switch
    local sv = c.tooltipStack
    local on = { stack = sv == true or sv == "SHIFT" or sv == "CTRL" or sv == "ALT", vendor = c.tooltipVendor == true, craft = craft }
    on.vendorStack = on.stack and on.vendor
    for _, k in ipairs(M.TIP_LINES or {}) do on[k] = M.TipLineOn and M.TipLineOn(k) or false end
    if mode == "off" then on = {} end
    local any = false
    for _, v in pairs(on) do any = any or v end
    on.head = any
    self.pvName:ClearAllPoints(); self.pvName:SetPoint("TOPLEFT", 12, -8)
    local y = -26
    for i = 1, #PREVIEW do
      local show = on[PREVIEW[i].key] and true or false
      self.pvL[i]:SetShown(show); self.pvR[i]:SetShown(show)
      if show then
        local row = PREVIEW[i].key == "paid" and PREVIEW_PAID[c.tooltipPaid] or PREVIEW[i]
        -- without the price line the title stands alone
        local left, right = row[1], (PREVIEW[i].key == "head" and not on.price) and "" or row[2]
        self.pvL[i]:SetText(coins and M.CoinIcons and M.CoinIcons(left) or left)
        self.pvR[i]:SetText(coins and M.CoinIcons and M.CoinIcons(right) or right)
        self.pvL[i]:ClearAllPoints(); self.pvL[i]:SetPoint("TOPLEFT", 12, y)
        self.pvR[i]:ClearAllPoints(); self.pvR[i]:SetPoint("TOPRIGHT", -12, y)
        y = y - 15
      end
    end
    self.pvOff:SetShown(not any)
    self.pvOff:ClearAllPoints(); self.pvOff:SetPoint("TOPLEFT", 12, -26)
    self.pvH = ((not any) and 15 or (-y - 26)) + 26 + 8
    self.pv:SetHeight(self.pvH)
    local rng = c.tooltipRange or "30"
    local rtxt = ({ ["7"] = "last week", ["30"] = "last month", ["90"] = "last 3 months", all = "all history" })[rng]
    local kl = ({ SHIFT = "Shift", CTRL = "Ctrl", ALT = "Alt" })[c.tooltipKey]
    self.note:SetText("Follows the tooltip options as you change them." .. "\n\n"
      .. ((kl and mode ~= "off") and ("Shown while you hold " .. kl .. "; without it "
        .. (c.tooltipShort == true and "only the AH and vendor price." or "nothing from Midas.") .. "\n\n") or "")
      .. (rtxt and ("The tooltip chart docks beside the tooltip and shows the " .. rtxt .. ".") or "The tooltip chart is off.")
      .. "\n\n" .. "Item tooltips use the game's own font, so Text size leaves them alone.")
  end
  function r:placeRow(w)
    self:fill()
    self.cap:ClearAllPoints(); self.cap:SetPoint("TOPLEFT", PAD, -RPAD)
    self.pv:ClearAllPoints(); self.pv:SetPoint("TOPLEFT", PAD, -RPAD - lineH(T.SIZE.tiny) - 6)
    local nx = PAD + 300 + 24
    self.note:ClearAllPoints(); self.note:SetPoint("TOPLEFT", nx, -RPAD - lineH(T.SIZE.tiny) - 6)
    self.note:SetWidth(math.max(120, w - nx - PAD))
    local h = RPAD + lineH(T.SIZE.tiny) + 6 + math.max(135, self.pvH or 135) + RPAD
    local nh = RPAD + lineH(T.SIZE.tiny) + 6 + math.ceil(self.note:GetStringHeight() or 0) + RPAD
    return math.max(h, nh)
  end
end

-- ===== the Fair demo (Charts.lua M.RenderFairBiasDemo) =======================
local FAIR_H = 150
local function buildFair(s, r)
  r.cap = T.Text(r, T.SIZE.tiny, "muted", T.FONT_SEMI)
  r.cap:SetText("LIVE DEMO  \194\183  A MARKET THAT DROPPED FROM ABOUT 12G TO 8G A WEEK AGO")
  r.canvas = CreateFrame("Frame", nil, r)
  r.canvas:SetHeight(FAIR_H)
  r.foot = T.Text(r, T.SIZE.small, "muted"); r.foot:SetWordWrap(true); r.foot:SetJustifyH("LEFT")
  r.foot:SetText("Hover the chart for the read-outs. Drag the half-life above and watch Fair change character.")
  function s.renderFair(hl)
    if not (r:IsShown() and M.RenderFairBiasDemo) then return end
    hl = hl or (M.FairHalflife and M.FairHalflife()) or 7
    local w, h = math.floor(r.canvas:GetWidth() or 0), math.floor(r.canvas:GetHeight() or 0)
    if r.fHl == hl and r.fW == w and r.fH == h and r.fScale == T.fontScale and r.fFace == T.fontFace then return end
    r.fHl, r.fW, r.fH, r.fScale, r.fFace = hl, w, h, T.fontScale, T.fontFace
    M.RenderFairBiasDemo(r.canvas, hl)
  end
  function r:placeRow(w)
    self.cap:ClearAllPoints(); self.cap:SetPoint("TOPLEFT", PAD, -RPAD)
    local cy = RPAD + lineH(T.SIZE.tiny) + 6
    self.canvas:ClearAllPoints(); self.canvas:SetPoint("TOPLEFT", PAD, -cy); self.canvas:SetWidth(w - 2 * PAD)
    self.foot:ClearAllPoints(); self.foot:SetPoint("TOPLEFT", PAD, -(cy + FAIR_H + 6)); self.foot:SetWidth(w - 2 * PAD)
    return cy + FAIR_H + 6 + math.ceil(self.foot:GetStringHeight() or lineH(T.SIZE.small)) + RPAD
  end
end

-- ===== repair a price spike (Data.lua M.CutSpikes) ===========================
-- The item, a window (the last 24 hours or 7 days, as the 1D / 1W charts show
-- it) and a limit. The chart below draws the item like the Charts tab does,
-- with the limit as a red line and a red dot on everything the repair takes
-- out. The limit slider runs from the window's median (nothing at the usual
-- price can go) to its highest price on a log scale; it starts at 1.5 x the
-- median, the line Fair trims spikes at. Earlier repairs of the item are listed
-- with an Undo.
local SPIKE_H = 170
local SPIKE_MAX_LIST = 3
local function buildSpike(s, r)
  local sp = { days = 7, v = 100 }
  s.spike = sp
  r.title = T.Text(r, T.SIZE.body, "text", T.FONT_MED); r.title:SetJustifyH("LEFT")
  r.title:SetText(OPT.spike.title)
  r.desc = T.Text(r, T.SIZE.small, "sub"); r.desc:SetWordWrap(true); r.desc:SetJustifyH("LEFT"); r.desc:SetJustifyV("TOP")
  r.desc:SetText(OPT.spike.desc)
  r.input = T.Input(r, 220, 22, "Item name, then Enter")
  r.useBtn = T.Button(r, "Item of the Charts tab", 150, 22)
  r.seg = T.Segment(r, { { key = 1, label = "Last 24 h" }, { key = 7, label = "Last 7 days" } }, function(k)
    sp.days = k
    s.spikePick(sp.key)
  end)
  r.seg:Select(7)
  r.item = T.Text(r, T.SIZE.body, "accent", T.FONT_SEMI); r.item:SetJustifyH("LEFT")
  r.canvas = CreateFrame("Frame", nil, r)
  r.canvas:SetHeight(SPIKE_H)
  r.canvas._cutDays = 7
  r.limL = T.Text(r, T.SIZE.small, "sub"); r.limL:SetText("Cut above")
  r.limV = T.Text(r, T.SIZE.small, "red", T.FONT_SEMI); r.limV:SetJustifyH("LEFT")
  r.sl = T.Slider(r, 220, 0, 100, function(v, done)
    sp.v = v
    s.spikeShow(done)
  end)
  r.st = T.Text(r, T.SIZE.small, "sub"); r.st:SetWordWrap(true); r.st:SetJustifyH("LEFT"); r.st:SetJustifyV("TOP")
  r.btn = T.Button(r, "Remove spike", 120, 22)
  r.undo = {}
  for i = 1, SPIKE_MAX_LIST do
    local u0 = { line = T.Text(r, T.SIZE.small, "muted") }
    u0.line:SetJustifyH("LEFT")
    u0.btn = LinkButton(r, T.SIZE.small, "accent"); u0.btn:SetLabel("Undo")
    r.undo[i] = u0
  end

  -- the limit of slider value v: median .. highest price, log scale
  local function limitOf(v)
    if not (sp.lo and sp.hi) then return nil end
    return math.floor(sp.lo * (sp.hi / sp.lo) ^ (v / 100) + 0.5)
  end

  -- pick an item (nil: none); the window and the limit start anew
  function s.spikePick(key)
    sp.key = key and tostring(key) or nil
    sp.lo, sp.hi, sp.err = nil, nil, nil
    r._armed = nil
    r.btn.text:SetText("Remove spike"); r.btn.text:SetTextColor(u(C.text))
    r.canvas._cutDays = sp.days
    r.canvas._cutAbove = nil
    r.canvas._winT0, r.canvas._winT1 = nil, nil
    sp.rendered = nil
    if s.built then s.layout() end
  end

  -- the window and the limit range of the picked item (needs the chart drawn:
  -- the window is the chart's span, up to now)
  local function measure()
    sp.t0, sp.t1 = r.canvas._winT0, time()
    local prices = sp.t0 and M.CutPrices and M.CutPrices(sp.key, sp.t0, sp.t1)
    sp.lo, sp.hi = nil, nil
    if prices then
      local med = prices[math.ceil(#prices / 2)]
      local hi = prices[#prices]
      if med and med > 0 and hi > med * 1.15 then
        sp.lo, sp.hi = med, hi
        local f = (M.C and M.C.FAIR_TRIM) or 1.5
        local v = math.floor(100 * math.log(f) / math.log(hi / med) + 0.5)
        sp.v = math.max(0, math.min(100, v))
      end
    end
    r.sl:Set(sp.v)
  end

  -- chart + limit + plan; done = false while the slider is dragged
  function s.spikeShow(done)
    if not (r:IsShown() and sp.key and M.RenderAllTime) then return end
    local w = math.floor(r.canvas:GetWidth() or 0)
    if w < 50 then return end
    if not sp.rendered then
      r.canvas._cutAbove = nil
      M.RenderAllTime(r.canvas, sp.key)
      measure()
      sp.rendered = true
    end
    local lim = limitOf(sp.v)
    r.canvas._cutAbove = lim
    M.RenderAllTime(r.canvas, sp.key)
    sp.lim = lim
    sp.w = w
    if done ~= false and s.built then s.layout() end
    s.spikeTexts()
  end

  function s.spikeTexts()
    local lim = sp.lim
    r.limV:SetText(lim and M.MoneyPlain(lim) or "")
    local can = false
    if not sp.key then
      r.st:SetText(sp.err or "Open an item in the Charts tab and press the button above, or type its name.")
    elseif not r.canvas._winT0 then
      r.st:SetText("No price history for this item on " .. (M.RealmKey and M.RealmKey() or "this realm") .. ".")
    elseif not lim then
      r.st:SetText("Nothing in this window lies far above the usual price.")
    else
      local p = M.CutPlan(sp.key, sp.t0, sp.t1, lim)
      local parts = {}
      if p.scans > 0 then parts[#parts + 1] = WHT .. p.scans .. "|r scan" .. (p.scans == 1 and "" or "s") end
      if p.rows > 0 then parts[#parts + 1] = WHT .. p.rows .. "|r day" .. (p.rows == 1 and "" or "s") end
      local t
      if #parts > 0 then
        t = "Removes " .. table.concat(parts, " and ") .. " of your history"
      elseif p.srv > 0 or p.curs > 0 or p.live then
        t = "Nothing of your own scans goes"
      else
        t = "Nothing lies above this limit"
      end
      if p.srv > 0 then
        t = t .. "; " .. WHT .. p.srv .. "|r server point" .. (p.srv == 1 and "" or "s") .. " stay hidden"
      end
      if p.curs > 0 then
        t = t .. "; " .. p.curs .. " day" .. (p.curs == 1 and "" or "s") .. " end" .. (p.curs == 1 and "s" or "") .. " on the last scan below it"
      end
      r.st:SetText(t .. ".")
      can = p.scans + p.rows + p.srv + p.curs > 0 or p.live
    end
    r.btn:SetEnabled(can)
    r.btn:SetAlpha(can and 1 or 0.45)
  end

  r.useBtn:SetScript("OnClick", function()
    if M.chartKey then
      r.input.edit:SetText("")
      s.spikePick(M.chartKey)
    else
      sp.err = "No item open in the Charts tab yet."
      s.spikePick(nil)
    end
  end)
  r.input.edit:SetScript("OnEnterPressed", function(self)
    local txt = (self:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
    self:ClearFocus()
    if txt == "" then return end
    local id = M.NameToID and M.NameToID(txt)
    if id then
      s.spikePick(id)
    else
      s.spikePick(nil)
      sp.err = "No item called " .. LQ .. txt .. RQ .. " in your price history."
      s.spikeTexts()
    end
  end)
  r.btn:SetScript("OnClick", function()
    if not (sp.key and sp.lim and sp.t0) then return end
    local now = GetTime and GetTime() or 0
    if not (r._armed and now - r._armed < 5) then
      r._armed = now
      r.btn.text:SetText("Click again"); r.btn.text:SetTextColor(u(C.red))
      if C_Timer then
        C_Timer.After(5, function()
          if r._armed == now then r._armed = nil; r.btn.text:SetText("Remove spike"); r.btn.text:SetTextColor(u(C.text)) end
        end)
      end
      return
    end
    local ok, err = pcall(M.CutSpikes, sp.key, sp.t0, time(), sp.lim)
    if not ok and geterrorhandler then geterrorhandler()(err) end
    s.spikePick(sp.key)
  end)
  for i, u0 in ipairs(r.undo) do
    u0.btn:SetScript("OnClick", function()
      local shown = sp.shownCuts or {}
      local c = shown[#shown - i + 1]     -- the list shows the newest first
      local all = sp.key and M.CutsOf(sp.key) or {}
      local idx
      for j, cj in ipairs(all) do if cj == c then idx = j end end
      if c and idx and M.UndoCut(sp.key, idx) then
        M.Print("Undone: the repair of " .. M.ItemName(sp.key) .. " above " .. M.MoneyPlain(c.above) .. ".")
      end
      s.spikePick(sp.key)
    end)
  end

  function r:placeRow(w)
    local x, y = PAD, RPAD
    local tw = w - 2 * PAD
    self.title:ClearAllPoints(); self.title:SetPoint("TOPLEFT", x, -y)
    y = y + lineH(T.SIZE.body) + 4
    self.desc:ClearAllPoints(); self.desc:SetPoint("TOPLEFT", x, -y); self.desc:SetWidth(tw)
    y = y + math.ceil(self.desc:GetStringHeight() or 0) + 10
    -- controls: name box, chart-item button, window
    fitButton(self.useBtn)
    self.r0 = y
    self.input:ClearAllPoints(); self.input:SetPoint("TOPLEFT", x, -y)
    self.useBtn:ClearAllPoints(); self.useBtn:SetPoint("LEFT", self.input, "RIGHT", 8, 0)
    self.seg.frame:ClearAllPoints(); self.seg.frame:SetPoint("TOPRIGHT", -PAD, -y)
    y = y + 30
    -- earlier repairs of the item (well-formed records only)
    local list = {}
    for _, c in ipairs(sp.key and M.CutsOf(sp.key) or {}) do
      if type(c) == "table" and type(c.t0) == "number" and type(c.t1) == "number" and type(c.above) == "number" then
        list[#list + 1] = c
      end
    end
    sp.shownCuts = list
    if sp.key then
      local qc = M.ItemQualityColor and M.ItemQualityColor(sp.key)
      self.item:SetText(M.ItemName(sp.key))
      if qc then self.item:SetTextColor(qc.r, qc.g, qc.b) end
      self.item:Show()
      self.item:ClearAllPoints(); self.item:SetPoint("TOPLEFT", x, -y)
      y = y + lineH(T.SIZE.body) + 4
      self.canvas:Show()
      self.canvas:ClearAllPoints(); self.canvas:SetPoint("TOPLEFT", x, -y); self.canvas:SetWidth(tw)
      y = y + SPIKE_H + 8
      local hasLim = sp.lo ~= nil
      self.limL:SetShown(hasLim); self.limV:SetShown(hasLim); self.sl:SetShown(hasLim)
      if hasLim then
        self.limL:ClearAllPoints(); self.limL:SetPoint("TOPLEFT", x, -(y + 3))
        local lw = math.ceil(self.limL:GetStringWidth() or 60) + 10
        self.sl:ClearAllPoints(); self.sl:SetPoint("TOPLEFT", x + lw, -(y + 1))
        self.limV:ClearAllPoints(); self.limV:SetPoint("TOPLEFT", x + lw + 230, -(y + 3))
        y = y + 26
      end
    else
      self.item:Hide(); self.canvas:Hide()
      self.limL:Hide(); self.limV:Hide(); self.sl:Hide()
    end
    self.btn:SetShown(sp.key ~= nil)
    self.btn:ClearAllPoints(); self.btn:SetPoint("TOPRIGHT", -PAD, -y)
    self.st:ClearAllPoints(); self.st:SetPoint("TOPLEFT", x, -y)
    self.st:SetWidth(tw - (sp.key and 132 or 0))
    if not self.st:GetText() or self.st:GetText() == "" then s.spikeTexts() end
    y = y + math.max(24, math.ceil(self.st:GetStringHeight() or 0) + 6)
    -- earlier repairs of the item, newest first
    for i, u0 in ipairs(self.undo) do
      local c = list[#list - i + 1]
      u0.line:SetShown(c ~= nil); u0.btn:SetShown(c ~= nil)
      if c then
        local n = c.pts and #c.pts or 0
        local nr = 0
        if type(c.rows) == "table" then for _ in pairs(c.rows) do nr = nr + 1 end end
        u0.line:SetText(date("%b %d ", c.at or c.t1) .. M.Clock(c.at or c.t1) .. DOT .. "above " .. M.MoneyPlain(c.above)
          .. DOT .. n .. " scan" .. (n == 1 and "" or "s") .. ", " .. nr .. " day" .. (nr == 1 and "" or "s")
          .. DOT .. date("%b %d", c.t0) .. " \226\128\147 " .. date("%b %d", c.t1))
        u0.line:ClearAllPoints(); u0.line:SetPoint("TOPLEFT", x, -y)
        u0.btn:SetLabel()
        u0.btn:ClearAllPoints(); u0.btn:SetPoint("LEFT", u0.line, "RIGHT", 10, 0)
        y = y + lineH(T.SIZE.small) + 4
      end
    end
    return y + RPAD
  end
end

-- ===== the tabs of the window (Modules.lua, tab layout) =====================
-- Every tab in the order the window shows it, with where it comes from, two
-- arrows (one place up or down) and Bar | More | Off; Settings and Help close
-- the list without controls (always shown). Arrange tabs unlocks the bar for
-- dragging, Reset (second click within 5 s) puts the bar of a fresh install
-- back.
local TAB_LINE = 30
local function textWidth(fs)
  return math.ceil(((fs.GetUnboundedStringWidth or fs.GetStringWidth)(fs)) or 0)
end
local PLACE_OPTS = { { key = "bar", label = "Bar" }, { key = "more", label = "More" }, { key = "off", label = "Off" } }
local function buildTabs(s, r)
  r.title = T.Text(r, T.SIZE.body, "text", T.FONT_MED); r.title:SetJustifyH("LEFT")
  r.title:SetText(OPT.tabLayout.title)
  r.chg = T.Text(r, T.SIZE.tiny, "accent", T.FONT_MED); r.chg:SetText("changed")
  r.desc = T.Text(r, T.SIZE.small, "sub"); r.desc:SetWordWrap(true); r.desc:SetJustifyH("LEFT"); r.desc:SetJustifyV("TOP")
  r.meta = T.Text(r, T.SIZE.tiny, "muted"); r.meta:SetJustifyH("LEFT")
  r.arrange = T.Button(r, "Arrange tabs", 110, 22)
  r.arrange:SetScript("OnClick", function()
    if M.TabsUnlock then M.TabsUnlock(not (M.TabsUnlocked and M.TabsUnlocked())) end
    s.layout()
  end)
  r.reset = T.Button(r, "Reset", 70, 22)
  r.reset:SetScript("OnClick", function(self)
    local now = GetTime and GetTime() or 0
    if self.armedAt and now - self.armedAt < 5 then
      self.armedAt = nil
      self.text:SetText("Reset"); self.text:SetTextColor(u(C.text))
      if M.TabLayoutReset then M.TabLayoutReset() end
    else
      self.armedAt = now
      self.text:SetText("Click again to reset"); self.text:SetTextColor(u(C.red))
      if C_Timer then
        C_Timer.After(5, function()
          if self.armedAt == now then
            self.armedAt = nil
            self.text:SetText("Reset"); self.text:SetTextColor(u(C.text))
            if s.built then s.layout() end
          end
        end)
      end
    end
    s.layout()
  end)
  if T.HelpTip then
    T.HelpTip(r.arrange, "Arrange tabs", {
      "Unlocks the tab bar: drag a tab to its new place, onto More or onto Hidden. Done in the window header locks it again; so does closing the window." })
    T.HelpTip(r.reset, "Reset", { "Back to the tab bar of a fresh install. Asks for a second click." })
  end
  r.lines = {}
  local function line(k)
    local ln = r.lines[k]
    if ln then return ln end
    ln = CreateFrame("Frame", nil, r)
    ln:SetHeight(TAB_LINE)
    ln.sep = ln:CreateTexture(nil, "BORDER")
    ln.sep:SetColorTexture(C.border[1], C.border[2], C.border[3], 0.3); ln.sep:SetHeight(1)
    ln.sep:SetPoint("TOPLEFT", 0, 0); ln.sep:SetPoint("TOPRIGHT", 0, 0)
    ln.name = T.Text(ln, T.SIZE.body, "text", T.FONT_MED); ln.name:SetJustifyH("LEFT"); ln.name:SetWordWrap(false)
    ln.origin = T.Text(ln, T.SIZE.tiny, "muted"); ln.origin:SetJustifyH("LEFT")
    ln.up = LinkButton(ln, T.SIZE.body, "accent"); ln.up:SetLabel("\226\134\145")
    ln.down = LinkButton(ln, T.SIZE.body, "accent"); ln.down:SetLabel("\226\134\147")
    ln.up:SetScript("OnClick", function() if ln.id and M.TabStep then M.TabStep(ln.id, -1) end end)
    ln.down:SetScript("OnClick", function() if ln.id and M.TabStep then M.TabStep(ln.id, 1) end end)
    if T.HelpTip then
      T.HelpTip(ln.up, "Move up", { "One place to the left in the bar (up in the More menu)." })
      T.HelpTip(ln.down, "Move down", { "One place to the right in the bar (down in the More menu)." })
    end
    ln.seg = T.Segment(ln, PLACE_OPTS, function(key)
      if ln.id and M.TabSetPlace then M.TabSetPlace(ln.id, key) end
    end)
    ln.fixed = T.Text(ln, T.SIZE.small, "muted"); ln.fixed:SetText("always shown")
    r.lines[k] = ln
    return ln
  end
  s.tabLines = r.lines

  function r:placeRow(w)
    local x, y = PAD, RPAD
    local tw = w - 2 * PAD
    local on = M.TabsUnlocked and M.TabsUnlocked() or false
    self.arrange.text:SetText(on and "Done arranging" or "Arrange tabs")
    fitButton(self.arrange)
    if not self.reset.armedAt then fitButton(self.reset) else self.reset:SetWidth(math.ceil(self.reset.text:GetStringWidth() or 60) + 26) end
    local hasLayout = cfg().tabLayout ~= nil
    self.reset:SetEnabled(hasLayout)
    self.reset:SetAlpha(hasLayout and 1 or 0.45)
    self.reset:ClearAllPoints(); self.reset:SetPoint("TOPRIGHT", -PAD, -y)
    self.arrange:ClearAllPoints(); self.arrange:SetPoint("RIGHT", self.reset, "LEFT", -8, 0)
    local bw = (self.reset:GetWidth() or 70) + 8 + (self.arrange:GetWidth() or 110) + 12
    self.title:ClearAllPoints(); self.title:SetPoint("TOPLEFT", x, -y)
    local changed = s.isChanged(OPT.tabLayout)
    self.chg:SetShown(changed)
    self.chg:ClearAllPoints(); self.chg:SetPoint("LEFT", self.title, "RIGHT", 8, 0)
    y = y + lineH(T.SIZE.body) + 4
    self.desc:ClearAllPoints(); self.desc:SetPoint("TOPLEFT", x, -y); self.desc:SetWidth(tw - bw)
    self.desc:SetText(OPT.tabLayout.desc)
    y = y + math.max(math.ceil(self.desc:GetStringHeight() or 0), 14) + 4
    self.meta:SetText(OPT.tabLayout.cmd or "")
    self.meta:ClearAllPoints(); self.meta:SetPoint("TOPLEFT", x, -y)
    y = y + lineH(T.SIZE.tiny) + 8
    local list = M.TabLayout and M.TabLayout() or {}
    local nFree = 0
    for _, e in ipairs(list) do if not e.fixed then nFree = nFree + 1 end end
    local k = 0
    for _, e in ipairs(list) do
      k = k + 1
      local ln = line(k)
      ln.id = (not e.fixed) and e.id or nil
      ln:Show()
      ln:ClearAllPoints(); ln:SetPoint("TOPLEFT", x, -y); ln:SetWidth(tw)
      ln.sep:SetShown(k > 1)
      ln.name:SetText(e.label)
      ln.name:SetTextColor(u((e.place == "off" and not e.fixed) and C.muted or C.text))
      ln.origin:SetText(e.fixed and "Built in" or e.origin)
      local right = 0
      if e.fixed then
        ln.seg.frame:Hide(); ln.up:Hide(); ln.down:Hide()
        ln.fixed:Show()
        ln.fixed:ClearAllPoints(); ln.fixed:SetPoint("RIGHT", ln, "RIGHT", 0, 0)
        right = textWidth(ln.fixed) + 12
      else
        ln.fixed:Hide()
        ln.seg:Select(e.place)
        ln.seg.frame:Show()
        ln.seg.frame:ClearAllPoints(); ln.seg.frame:SetPoint("RIGHT", ln, "RIGHT", 0, 0)
        ln.down:SetShown(k < nFree); ln.up:SetShown(k > 1)
        ln.down:ClearAllPoints(); ln.down:SetPoint("RIGHT", ln.seg.frame, "LEFT", -14, 0)
        ln.up:ClearAllPoints(); ln.up:SetPoint("RIGHT", ln.down, "LEFT", -8, 0)
        right = (ln.seg.frame:GetWidth() or 150) + 14 + 2 * ((ln.down:GetWidth() or 12) + 8) + 12
      end
      local nameW = math.max(60, math.floor((tw - right) * 0.6))
      ln.name:ClearAllPoints(); ln.name:SetPoint("LEFT", ln, "LEFT", 0, 0)
      ln.name:SetWidth(0)
      ln.name:SetWidth(math.min(nameW, textWidth(ln.name) + 2))
      ln.origin:ClearAllPoints(); ln.origin:SetPoint("LEFT", ln.name, "RIGHT", 10, 0)
      ln.origin:SetWidth(math.max(40, tw - right - (ln.name:GetWidth() or nameW) - 10))
      y = y + TAB_LINE
    end
    for j = k + 1, #self.lines do self.lines[j]:Hide(); self.lines[j].id = nil end
    return y + RPAD
  end
end

-- ===== the tiles of the Start page (Home.lua) ================================
-- Every tile in the order of the page, with where it comes from, two arrows
-- (one place up or down), its sizes (only those it allows) and a switch: on
-- the page or not. Arrange tiles unlocks the page; Reset (second click within
-- 5 s) brings the page of a fresh install back.
local SIZE_KEYS = { "S", "M", "L", "2x2", "2x3" }   -- the codes of Home.lua
local function buildTiles(s, r)
  r.title = T.Text(r, T.SIZE.body, "text", T.FONT_MED); r.title:SetJustifyH("LEFT")
  r.title:SetText(OPT.homeTiles.title)
  r.chg = T.Text(r, T.SIZE.tiny, "accent", T.FONT_MED); r.chg:SetText("changed")
  r.desc = T.Text(r, T.SIZE.small, "sub"); r.desc:SetWordWrap(true); r.desc:SetJustifyH("LEFT"); r.desc:SetJustifyV("TOP")
  r.meta = T.Text(r, T.SIZE.tiny, "muted"); r.meta:SetJustifyH("LEFT")
  r.arrange = T.Button(r, "Arrange tiles", 110, 22)
  r.arrange:SetScript("OnClick", function()
    if M.TilesUnlock then M.TilesUnlock(not (M.TilesUnlocked and M.TilesUnlocked())) end
    s.layout()
  end)
  r.reset = T.Button(r, "Reset", 70, 22)
  r.reset:SetScript("OnClick", function(self)
    local now = GetTime and GetTime() or 0
    if self.armedAt and now - self.armedAt < 5 then
      self.armedAt = nil
      self.text:SetText("Reset"); self.text:SetTextColor(u(C.text))
      if M.TilesReset then M.TilesReset() end
    else
      self.armedAt = now
      self.text:SetText("Click again to reset"); self.text:SetTextColor(u(C.red))
      if C_Timer then
        C_Timer.After(5, function()
          if self.armedAt == now then
            self.armedAt = nil
            self.text:SetText("Reset"); self.text:SetTextColor(u(C.text))
            if s.built then s.layout() end
          end
        end)
      end
    end
    s.layout()
  end)
  if T.HelpTip then
    T.HelpTip(r.arrange, "Arrange tiles", {
      "Opens the Start page with its tiles unlocked: drag a tile to its new place or onto the tray at the bottom, pick its size in its title row. Done in the window header locks the page again; so does another tab or closing the window." })
    T.HelpTip(r.reset, "Reset", { "Back to the Start page of a fresh install. Asks for a second click." })
  end
  r.lines = {}
  local function line(k)
    local ln = r.lines[k]
    if ln then return ln end
    ln = CreateFrame("Frame", nil, r)
    ln:SetHeight(TAB_LINE)
    ln.sep = ln:CreateTexture(nil, "BORDER")
    ln.sep:SetColorTexture(C.border[1], C.border[2], C.border[3], 0.3); ln.sep:SetHeight(1)
    ln.sep:SetPoint("TOPLEFT", 0, 0); ln.sep:SetPoint("TOPRIGHT", 0, 0)
    ln.name = T.Text(ln, T.SIZE.body, "text", T.FONT_MED); ln.name:SetJustifyH("LEFT"); ln.name:SetWordWrap(false)
    ln.origin = T.Text(ln, T.SIZE.tiny, "muted"); ln.origin:SetJustifyH("LEFT"); ln.origin:SetWordWrap(false)
    ln.up = LinkButton(ln, T.SIZE.body, "accent"); ln.up:SetLabel("\226\134\145")
    ln.down = LinkButton(ln, T.SIZE.body, "accent"); ln.down:SetLabel("\226\134\147")
    ln.up:SetScript("OnClick", function() if ln.id and M.TileStep then M.TileStep(ln.id, -1) end end)
    ln.down:SetScript("OnClick", function() if ln.id and M.TileStep then M.TileStep(ln.id, 1) end end)
    if T.HelpTip then
      T.HelpTip(ln.up, "Move up", { "One place earlier on the Start page." })
      T.HelpTip(ln.down, "Move down", { "One place later on the Start page." })
    end
    ln.sw = Switch(ln, function(on) if ln.id and M.TileSetOn then M.TileSetOn(ln.id, on) end end)
    if T.HelpTip then T.HelpTip(ln.sw, "On Start", { "Shows the tile on the Start page, or takes it off." }) end
    ln.segs = {}
    r.lines[k] = ln
    return ln
  end
  -- one size choice per set of allowed sizes ("12", "23", "12345")
  local function seg(ln, sizes)
    local key = table.concat(sizes)
    local sg = ln.segs[key]
    if sg then return sg end
    local opts = {}
    for i, n in ipairs(sizes) do opts[i] = { key = n, label = SIZE_KEYS[n] } end
    sg = T.Segment(ln, opts, function(n) if ln.id and M.TileSetSize then M.TileSetSize(ln.id, n) end end)
    ln.segs[key] = sg
    return sg
  end
  s.tileLines = r.lines

  function r:placeRow(w)
    local x, y = PAD, RPAD
    local tw = w - 2 * PAD
    local on = M.TilesUnlocked and M.TilesUnlocked() or false
    self.arrange.text:SetText(on and "Done arranging" or "Arrange tiles")
    fitButton(self.arrange)
    if not self.reset.armedAt then fitButton(self.reset) else self.reset:SetWidth(math.ceil(self.reset.text:GetStringWidth() or 60) + 26) end
    local hasLayout = cfg().homeTiles ~= nil
    self.reset:SetEnabled(hasLayout)
    self.reset:SetAlpha(hasLayout and 1 or 0.45)
    self.reset:ClearAllPoints(); self.reset:SetPoint("TOPRIGHT", -PAD, -y)
    self.arrange:ClearAllPoints(); self.arrange:SetPoint("RIGHT", self.reset, "LEFT", -8, 0)
    local bw = (self.reset:GetWidth() or 70) + 8 + (self.arrange:GetWidth() or 110) + 12
    self.title:ClearAllPoints(); self.title:SetPoint("TOPLEFT", x, -y)
    local changed = s.isChanged(OPT.homeTiles)
    self.chg:SetShown(changed)
    self.chg:ClearAllPoints(); self.chg:SetPoint("LEFT", self.title, "RIGHT", 8, 0)
    y = y + lineH(T.SIZE.body) + 4
    self.desc:ClearAllPoints(); self.desc:SetPoint("TOPLEFT", x, -y); self.desc:SetWidth(tw - bw)
    self.desc:SetText(OPT.homeTiles.desc)
    y = y + math.max(math.ceil(self.desc:GetStringHeight() or 0), 14) + 4
    self.meta:SetText(OPT.homeTiles.cmd or "")
    self.meta:ClearAllPoints(); self.meta:SetPoint("TOPLEFT", x, -y)
    y = y + lineH(T.SIZE.tiny) + 8
    local list = M.TileLayout and M.TileLayout() or {}
    local k = 0
    for _, e in ipairs(list) do
      k = k + 1
      local ln = line(k)
      ln.id = e.id
      ln:Show()
      ln:ClearAllPoints(); ln:SetPoint("TOPLEFT", x, -y); ln:SetWidth(tw)
      ln.sep:SetShown(k > 1)
      ln.name:SetText(e.title)
      ln.name:SetTextColor(u(e.on and C.text or C.muted))
      ln.origin:SetText(e.origin or "")
      ln.sw:SetChecked(e.on)
      ln.sw:ClearAllPoints(); ln.sw:SetPoint("RIGHT", ln, "RIGHT", 0, 0)
      local cur = seg(ln, e.sizes)
      for key, sg in pairs(ln.segs) do sg.frame:SetShown(sg == cur and #e.sizes > 1) end
      local right = (ln.sw:GetWidth() or 34) + 12
      if #e.sizes > 1 then
        cur:Select(e.size)
        cur.frame:ClearAllPoints(); cur.frame:SetPoint("RIGHT", ln.sw, "LEFT", -12, 0)
        right = right + (cur.frame:GetWidth() or 90) + 12
      end
      ln.down:SetShown(k < #list); ln.up:SetShown(k > 1)
      ln.down:ClearAllPoints(); ln.down:SetPoint("RIGHT", ln, "RIGHT", -(right + 2), 0)
      ln.up:ClearAllPoints(); ln.up:SetPoint("RIGHT", ln.down, "LEFT", -8, 0)
      right = right + 2 + 2 * ((ln.down:GetWidth() or 12) + 8) + 12
      local nameW = math.max(60, math.floor((tw - right) * 0.6))
      ln.name:ClearAllPoints(); ln.name:SetPoint("LEFT", ln, "LEFT", 0, 0)
      ln.name:SetWidth(0)
      ln.name:SetWidth(math.min(nameW, textWidth(ln.name) + 2))
      ln.origin:ClearAllPoints(); ln.origin:SetPoint("LEFT", ln.name, "RIGHT", 10, 0)
      ln.origin:SetWidth(math.max(40, tw - right - (ln.name:GetWidth() or nameW) - 10))
      y = y + TAB_LINE
    end
    for j = k + 1, #self.lines do self.lines[j]:Hide(); self.lines[j].id = nil end
    return y + RPAD
  end
end

-- ===== what leaves the PC, at a glance =======================================
local function buildPrivacy(r)
  r.tiles = {}
  for i = 1, 4 do
    local t = T.Surface(r, "bg0", "border")
    t.label = T.Text(t, T.SIZE.tiny, "muted"); t.label:SetPoint("TOPLEFT", 10, -8); t.label:SetJustifyH("LEFT")
    t.label:SetWordWrap(true); t.label:SetJustifyV("TOP")
    t.value = T.Text(t, T.SIZE.body, "sub", T.FONT_SEMI); t.value:SetJustifyH("LEFT")
    r.tiles[i] = t
  end
  r.note = T.Text(r, T.SIZE.small, "sub"); r.note:SetWordWrap(true); r.note:SetJustifyH("LEFT")
  r.note:SetText("Never shared: your characters, guild members, gold or bags.")
  function r:fill()
    local i, c = dl(), cfg()
    local vic = c.vicinity or "off"
    local rows = {
      { "Scans to midasmarket.app", i.share == true, (i.share == true) and "On" or "Off" },
      { "Server prices to your game", i.prices ~= false, (i.prices ~= false) and "On" or "Off" },
      { "Scans with your guild", c.share == true, (c.share == true) and ((c.shareTrust == "guild") and "On, guild only" or "On") or "Off" },
      { "Nearby Midas users", vic ~= "off", (vic == "say") and "Say range" or ((vic == "yell") and "Yell range" or "Off") },
    }
    for k, t in ipairs(self.tiles) do
      t.label:SetText(rows[k][1])
      t.value:SetText(rows[k][3])
      t.value:SetTextColor(u(rows[k][2] and C.green or C.muted))
    end
  end
  function r:placeRow(w)
    self:fill()
    local tw = math.floor((w - 2 * PAD - 3 * 8) / 4)
    local lh = lineH(T.SIZE.tiny)
    for _, t in ipairs(self.tiles) do
      t.label:SetWidth(tw - 20)
      lh = math.max(lh, math.ceil(t.label:GetStringHeight() or 0))
    end
    local th = 8 + lh + 4 + lineH(T.SIZE.body) + 8
    for k, t in ipairs(self.tiles) do
      t:ClearAllPoints(); t:SetPoint("TOPLEFT", PAD + (k - 1) * (tw + 8), -RPAD); t:SetSize(tw, th)
      t.value:ClearAllPoints(); t.value:SetPoint("TOPLEFT", 10, -(8 + lh + 4)); t.value:SetWidth(tw - 20)
    end
    self.note:ClearAllPoints(); self.note:SetPoint("TOPLEFT", PAD, -(RPAD + th + 8)); self.note:SetWidth(w - 2 * PAD)
    return RPAD + th + 8 + math.ceil(self.note:GetStringHeight() or lineH(T.SIZE.small)) + RPAD
  end
end

-- ===== sync status + live log ================================================
local LOG_H = 150
local SYNC_TAG = { push = { "PUSH", "accent" }, pull = { "PULL", "green" }, warn = { "WARN", "red" }, info = { "INFO", "sub" } }
local function syncLine(e)
  local tag = SYNC_TAG[e.dir] or SYNC_TAG.info
  return MUT .. M.Clock(e.t, true) .. "|r  " .. hx(C[tag[2]]) .. tag[1] .. "|r  " .. WHT .. (e.text or "") .. "|r"
end

local function statsText()
  local info = M.CommInfo and M.CommInfo()
  if not info then return "Comm module not loaded." end
  local statusCol = info.share and (GRN .. "ON|r") or (RED .. "OFF|r")
  local guildCol = info.guild and "" or ("   " .. RED .. "not in a guild|r - group and nearby only")
  local vic = info.vicinity or "off"
  local vicTxt = (vic == "off") and (MUT .. "off|r")
    or (WHT .. vic .. "|r  (AH " .. (info.ahOpen and (GRN .. "open|r") or (MUT .. "closed|r")) .. ")")
  local who
  local online = info.online or {}
  if #online == 0 then
    who = MUT .. "No other Midas users seen in the last 10 minutes.|r"
  else
    local parts = {}
    for i = 1, math.min(6, #online) do
      local p = online[i]
      parts[i] = WHT .. p.name .. "|r" .. (p.ver and (MUT .. " " .. p.ver .. "|r") or "")
    end
    who = "Midas users online (10 min):  " .. WHT .. #online .. "|r   " .. table.concat(parts, ", ")
      .. ((#online > 6) and (MUT .. ", +" .. (#online - 6) .. "|r") or "")
  end
  local thr = info.txThrottled or 0
  local sl = {
    "Sync  " .. statusCol .. guildCol .. "      cross-guild:  " .. vicTxt,
    who,
    "Received  " .. hx(C.mint) .. (info.rxRows or 0) .. "|r prices  (" .. (info.rxMsgs or 0) .. " msgs)" .. DOT .. "sent  "
      .. GOLD .. (info.txRows or 0) .. "|r prices  (" .. (info.txMsgs or 0) .. " msgs)",
    "Queue  " .. WHT .. math.max(0, info.queue or 0) .. "|r" .. ((thr > 0) and (DOT .. "throttled  " .. GOLD .. thr .. "|r") or ""),
  }
  if info.newer then
    sl[#sl + 1] = GOLD .. "Midas " .. info.newer .. " is out - players you sync with run it already.|r"
  end
  return table.concat(sl, "\n")
end

local function buildLog(s, r)
  r.stats = T.Text(r, T.SIZE.small, "sub"); r.stats:SetWordWrap(true); r.stats:SetJustifyH("LEFT"); r.stats:SetJustifyV("TOP")
  r.stats:SetSpacing(4)
  s.stats = r.stats
  r.cap = T.Text(r, T.SIZE.tiny, "muted", T.FONT_SEMI); r.cap:SetText("LIVE LOG")
  r.capR = T.Text(r, T.SIZE.tiny, "muted"); r.capR:SetText("PUSH = sent by you" .. DOT .. "PULL = received" .. DOT .. "wheel scrolls")
  r.box = T.Surface(r, "bg0", "border")
  r.box:SetHeight(LOG_H)
  local log = CreateFrame("ScrollingMessageFrame", nil, r.box)
  log:SetPoint("TOPLEFT", 7, -6); log:SetPoint("BOTTOMRIGHT", -7, 6)
  T.RegFont(log, T.FONT, T.SIZE.tiny)
  log:SetJustifyH("LEFT"); log:SetFading(false); log:SetMaxLines(300)
  log:EnableMouseWheel(true)
  log:SetScript("OnMouseWheel", function(self, d) if d > 0 then self:ScrollUp() else self:ScrollDown() end end)
  r.log, s.log = log, log
  r.clear = T.Button(r, "Clear view", 96, 20)
  r.clear:SetScript("OnClick", function() log:Clear() end)
  function s.refillLog()
    log:Clear()
    local list = M.SyncLog and M.SyncLog() or {}
    for _, e in ipairs(list) do log:AddMessage(syncLine(e)) end
    if #list == 0 then log:AddMessage(MUT .. 'No sync traffic yet - open the AH or click "Sync now".|r') end
    log:ScrollToBottom()
  end
  M.onSyncLog = function(e)
    if s.panel:IsVisible() and r:IsShown() then log:AddMessage(syncLine(e)) end
  end
  function r:placeRow(w)
    self.statsCache = statsText()
    self.stats:SetText(self.statsCache)
    self.stats:ClearAllPoints(); self.stats:SetPoint("TOPLEFT", PAD, -RPAD); self.stats:SetWidth(w - 2 * PAD)
    local y = RPAD + math.ceil(self.stats:GetStringHeight() or 60) + 12
    self.cap:ClearAllPoints(); self.cap:SetPoint("TOPLEFT", PAD, -y)
    self.capR:ClearAllPoints(); self.capR:SetPoint("LEFT", self.cap, "RIGHT", 10, 0)
    y = y + lineH(T.SIZE.tiny) + 4
    self.box:ClearAllPoints(); self.box:SetPoint("TOPLEFT", PAD, -y); self.box:SetWidth(w - 2 * PAD)
    y = y + LOG_H + 6
    fitButton(self.clear)
    self.clear:ClearAllPoints(); self.clear:SetPoint("TOPRIGHT", self, "TOPRIGHT", -PAD, -y)
    return y + self.clear:GetHeight() + RPAD
  end
end

-- ===== the tab ===============================================================
function M.BuildSettings(panel)
  local s = { panel = panel, cat = "tip", q = "", changedOnly = false, rows = {}, cards = {}, heads = {} }
  M.setUI = s

  -- search row: the box, the "Changed" filter
  local search = T.Input(panel, 600, 26, "Search settings: try " .. LQ .. "font size" .. RQ .. ", " .. LQ .. "gold icons" .. RQ
    .. " or " .. LQ .. "auto open" .. RQ, function(txt)
      local nq = txt or ""
      local fresh = nq ~= s.q
      s.q = nq
      if s.q ~= "" then s.hl = nil end
      if s.built then
        s.layout()
        if fresh and s.scroll then s.scroll:SetVerticalScroll(0) end
      end
    end)
  search:SetPoint("TOPLEFT", 0, 0)
  s.search = search
  -- empty the search box (its OnTextChanged follows in game; s.q is set here
  -- already so the caller's layout never sees the old words)
  function s.clearSearch()
    s.q = ""
    search.edit:SetText("")
  end
  local chg = T.Button(panel, "Changed", 110, 26)
  chg:SetPoint("TOPRIGHT", 0, 0)
  chg.count = T.Text(chg, T.SIZE.small, "accent", T.FONT_SEMI)
  s.chgBtn = chg
  local function paintChg(hot)
    local on = s.changedOnly and s.q == ""
    chg:SetBackdropColor(u(on and { C.accent[1], C.accent[2], C.accent[3], 0.16 } or C.bg2))
    chg:SetBackdropBorderColor(u((on or hot) and C.accent or C.border))
    chg.text:SetTextColor(u((on or hot) and C.text or C.sub))
  end
  s.paintChg = paintChg
  chg:SetScript("OnEnter", function() paintChg(true) end)
  chg:SetScript("OnLeave", function() paintChg(false) end)
  chg:SetScript("OnClick", function()
    s.changedOnly = not (s.changedOnly and s.q == "")
    s.hl = nil
    if s.q ~= "" then s.clearSearch() end
    s.layout()
  end)
  if T.HelpTip then
    T.HelpTip(chg, "Changed", { "Lists every option that differs from a fresh install, across all groups, so you can find and undo your changes in one place." })
  end

  -- suggestion chips
  s.tryL = T.Text(panel, T.SIZE.small, "muted"); s.tryL:SetText("Try")
  s.chips = {}
  for i, word in ipairs(SUGGEST) do
    local ch = T.Chip(panel, 20, true)
    ch:Set(word, nil, "accent", true)
    ch.word = word
    ch:SetScript("OnClick", function()
      s.q, s.hl = word, nil
      search.edit:SetText(word)
      s.layout()
      if s.scroll then s.scroll:SetVerticalScroll(0) end
    end)
    s.chips[i] = ch
  end

  -- group list: one button per group, built again for a group registered later
  -- (the buttons are kept and only bound to their group anew)
  s.nav = {}
  function s.buildNav()
    for i, g in ipairs(GROUPS) do
      local b = s.nav[i]
      if not b then
        b = CreateFrame("Button", nil, panel)
        b.bg = b:CreateTexture(nil, "BACKGROUND"); b.bg:SetAllPoints(); b.bg:SetColorTexture(u(C.bg2)); b.bg:Hide()
        b.fs = T.Text(b, T.SIZE.body, "sub", T.FONT_MED); b.fs:SetPoint("LEFT", 10, 0)
        b.n = T.Text(b, T.SIZE.tiny, "accent", T.FONT_SEMI); b.n:SetPoint("RIGHT", -10, 0); b.n:SetJustifyH("RIGHT")
        b:SetScript("OnClick", function()
          s.cat, s.hl, s.changedOnly = b.g.id, nil, false
          if s.q ~= "" then s.clearSearch() end
          s.layout()
          if s.scroll then s.scroll:SetVerticalScroll(0) end
        end)
        b:SetScript("OnEnter", function() if not b.active then b.fs:SetTextColor(u(C.text)) end end)
        b:SetScript("OnLeave", function() if not b.active then b.fs:SetTextColor(u(C.sub)) end end)
        s.nav[i] = b
      end
      b.g = g
      b.fs:SetText(g.name)
      b:Show()
    end
  end
  s.buildNav()
  s.navNote = T.Text(panel, T.SIZE.tiny, "muted"); s.navNote:SetWordWrap(true); s.navNote:SetJustifyH("LEFT")
  s.navNote:SetText("Every option lives in one group. Search finds it under any name people use for it."
    .. "\n\nFrom chat:  /midas set <word>")

  -- header of the row list
  s.hTitle = T.Text(panel, T.SIZE.h1, "text", T.FONT_SEMI); s.hTitle:SetJustifyH("LEFT")
  s.hSub = T.Text(panel, T.SIZE.small, "sub"); s.hSub:SetWordWrap(true); s.hSub:SetJustifyH("LEFT")
  -- a reset that touches several options asks for a second click within 5 s
  local function confirmButton(b, label, fn)
    b.label = label
    b:SetScript("OnClick", function()
      local now = GetTime and GetTime() or 0
      if b.armedAt and now - b.armedAt < 5 and b.armedFor == (s.mode or "") .. ":" .. s.cat then
        b.armedAt = nil
        b.text:SetText(label); b.text:SetTextColor(u(C.text))
        fn()
      else
        b.armedAt, b.armedFor = now, (s.mode or "") .. ":" .. s.cat
        b.text:SetText("Click again to reset"); b.text:SetTextColor(u(C.red))
        if C_Timer then
          C_Timer.After(5, function()
            if b.armedAt == now then
              b.armedAt = nil
              b.text:SetText(label); b.text:SetTextColor(u(C.text))
              if s.built then s.layout() end
            end
          end)
        end
      end
      s.layout()
    end)
  end
  s.hReset = T.Button(panel, "Reset group", 100, 22)
  confirmButton(s.hReset, "Reset group", function()
    local list = {}
    for _, o in ipairs(OPTS) do if o.g == s.cat and s.isChanged(o) then list[#list + 1] = o end end
    s.resetList(list)
  end)
  s.hClear = T.Button(panel, "Clear search", 100, 22)
  s.hClear:SetScript("OnClick", function() s.clearSearch(); s.layout() end)
  s.hAll = T.Button(panel, "Reset all", 100, 22)
  confirmButton(s.hAll, "Reset all", function()
    local list = {}
    for _, o in ipairs(OPTS) do if s.isChanged(o) then list[#list + 1] = o end end
    s.resetList(list)
  end)

  -- the scrolling rows
  local scroll = CreateFrame("ScrollFrame", "MidasSettingsScroll", panel, "UIPanelScrollFrameTemplate")
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(600, 400)
  scroll:SetScrollChild(content)
  T.StyleScrollbar("MidasSettingsScroll")
  s.scroll, s.content = scroll, content
  s.empty = T.Text(content, T.SIZE.body, "sub"); s.empty:SetWordWrap(true); s.empty:SetJustifyH("CENTER")

  -- ----- values -------------------------------------------------------------
  function s.isChanged(o)
    if not (o.get and o.def ~= nil) or o.noReset or (o.hidden and o.hidden()) then return false end
    -- changed: an option with more behind it than its control shows (a stored place)
    if o.changed then
      local okc, vc = pcall(o.changed)
      return (okc and vc) and true or false
    end
    local ok, v = pcall(o.get)
    if ok and v ~= o.def then return true end
    if o.seg2 and o.seg2.get then
      local ok2, v2 = pcall(o.seg2.get)
      if ok2 and v2 ~= o.seg2.def then return true end
    end
    return false
  end
  function s.apply(o, v)
    if o.set then
      local ok, err = pcall(o.set, v)
      if not ok and geterrorhandler then geterrorhandler()(err) end
    end
  end
  function s.resetOne(o)
    if o.reset then
      local ok, err = pcall(o.reset)
      if not ok and geterrorhandler then geterrorhandler()(err) end
    else
      s.apply(o, o.def)
    end
  end
  -- children (the shortcut keys) before their parent switch
  function s.resetList(list)
    for _, o in ipairs(list) do if o.parent then s.resetOne(o) end end
    for _, o in ipairs(list) do if not o.parent then s.resetOne(o) end end
  end
  -- a control changed a value: store it, then everything that shows it
  function s.setValue(o, v)
    local cur = o.get and o.get()
    if cur == v then return end
    s.apply(o, v)
    s.layout()
  end
  -- the row's second segment (the mouse button of a click shortcut)
  function s.setValue2(o, v)
    local o2 = o.seg2
    if not o2 or (o2.get and o2.get()) == v then return end
    if o2.set then
      local ok, err = pcall(o2.set, v)
      if not ok and geterrorhandler then geterrorhandler()(err) end
    end
    s.layout()
  end
  function s.act(o, r)
    if o.confirm then
      local now = GetTime and GetTime() or 0
      if not (r._armed and now - r._armed < 5) then
        r._armed = now
        r.btn.text:SetText("Click again")
        r.btn.text:SetTextColor(u(C.red))
        if C_Timer then
          C_Timer.After(5, function()
            if r._armed == now then r._armed = nil; r.btn.text:SetText(o.btn); r.btn.text:SetTextColor(u(C.text)) end
          end)
        end
        return
      end
      r._armed = nil
      r.btn.text:SetText(o.btn); r.btn.text:SetTextColor(u(C.text))
    end
    if o.act then
      local ok, err = pcall(o.act)
      if not ok and geterrorhandler then geterrorhandler()(err) end
    end
    s.layout()
  end

  -- ----- rows ----------------------------------------------------------------
  local baseLevel = content:GetFrameLevel() or 1
  local function buildRow(o)
    local r = CreateFrame("Frame", nil, content, "BackdropTemplate")
    r:SetFrameLevel(baseLevel + 3)
    r:SetBackdrop(T.FLAT); r:SetBackdropColor(0, 0, 0, 0); r:SetBackdropBorderColor(0, 0, 0, 0)
    r.o = o
    r.sep = r:CreateTexture(nil, "BORDER")
    r.sep:SetColorTexture(C.border[1], C.border[2], C.border[3], 0.45); r.sep:SetHeight(1)
    r.sep:SetPoint("TOPLEFT", 1, 0); r.sep:SetPoint("TOPRIGHT", -1, 0)
    if o.kind == "preview" then buildPreview(r) return r end
    if o.kind == "fair" then buildFair(s, r) return r end
    if o.kind == "privacy" then buildPrivacy(r) return r end
    if o.kind == "log" then buildLog(s, r) return r end
    if o.kind == "spike" then buildSpike(s, r) return r end
    if o.kind == "tabs" then buildTabs(s, r) return r end
    if o.kind == "tiles" then buildTiles(s, r) return r end
    r.title = T.Text(r, T.SIZE.body, "text", T.FONT_MED); r.title:SetJustifyH("LEFT")
    r.badge = T.Text(r, T.SIZE.tiny, (o.badge == "BETA") and "purple" or "mint", T.FONT_SEMI)
    r.badge:SetText(o.badge == "NEW" and "NEW HERE" or (o.badge or ""))
    r.chg = T.Text(r, T.SIZE.tiny, "accent", T.FONT_MED); r.chg:SetText("changed")
    r.found = T.Text(r, T.SIZE.tiny, "accent", T.FONT_SEMI); r.found:SetText("FOUND VIA SEARCH")
    r.desc = T.Text(r, T.SIZE.small, "sub"); r.desc:SetWordWrap(true); r.desc:SetJustifyH("LEFT"); r.desc:SetJustifyV("TOP")
    r.extra = T.Text(r, T.SIZE.small, "sub"); r.extra:SetWordWrap(true); r.extra:SetJustifyH("LEFT"); r.extra:SetJustifyV("TOP")
    r.meta = T.Text(r, T.SIZE.tiny, "muted"); r.meta:SetJustifyH("LEFT")
    r.jump = LinkButton(r, T.SIZE.small, "accent")
    r.jump:SetScript("OnClick", function() s.jumpTo(o.id) end)
    r.reset = LinkButton(r, T.SIZE.tiny, "accent"); r.reset:SetLabel("Reset")
    r.reset:SetScript("OnClick", function() s.resetOne(o); s.layout() end)
    if T.HelpTip then
      T.HelpTip(r.reset, "Reset", { "Back to the default of a fresh install." })
    end
    if o.kind == "switch" then
      r.ctl = Switch(r, function(on) s.setValue(o, on) end)
    elseif o.kind == "seg" and o.seg2 then
      -- two segments side by side: the key, then the mouse button
      r.ctl = CreateFrame("Frame", nil, r)
      r.seg = T.Segment(r.ctl, o.opts, function(k) s.setValue(o, k) end)
      r.seg2 = T.Segment(r.ctl, o.seg2.opts, function(k) s.setValue2(o, k) end)
    elseif o.kind == "seg" then
      r.seg = T.Segment(r, o.opts, function(k) s.setValue(o, k) end)
      r.ctl = r.seg.frame
      if o.id == "chartRange" and M.rangeSegs then M.rangeSegs[#M.rangeSegs + 1] = r.seg end
    elseif o.kind == "slider" then
      r.ctl = CreateFrame("Frame", nil, r)
      r.minL = T.Text(r.ctl, T.SIZE.tiny, "muted"); r.minL:SetText(o.minL or "")
      r.maxL = T.Text(r.ctl, T.SIZE.tiny, "muted"); r.maxL:SetText(o.maxL or "")
      r.val = T.Text(r.ctl, T.SIZE.small, "accent", T.FONT_SEMI); r.val:SetJustifyH("RIGHT")
      r.sl = T.Slider(r.ctl, 140, o.min, o.max, function(v, done)
        r.val:SetText(o.fmt(v))
        if o.live then o.live(v, s) end
        if done then s.setValue(o, v) end
      end)
    elseif o.kind == "button" then
      r.ctl = CreateFrame("Frame", nil, r)
      r.st = T.Text(r.ctl, T.SIZE.small, "sub"); r.st:SetJustifyH("RIGHT")
      r.btn = T.Button(r.ctl, o.btn, 100, 22)
      r.btn:SetScript("OnClick", function() s.act(o, r) end)
    end
    if o.help and T.HelpTip then
      r.tip = CreateFrame("Frame", nil, r)
      r.tip:SetPoint("TOPLEFT", r.title, "TOPLEFT", 0, 2); r.tip:SetPoint("BOTTOMRIGHT", r.title, "BOTTOMRIGHT", 0, -2)
      T.HelpTip(r.tip, o.title, o.help)
    end
    if o.module then
      -- a stopped module: this cover over the row takes every click
      r.block = CreateFrame("Button", nil, r)
      r.block:SetAllPoints()
      r.block:SetFrameLevel((r:GetFrameLevel() or 1) + 20)
      r.block:EnableMouse(true)
      r.block:Hide()
    end
    return r
  end
  for _, o in ipairs(OPTS) do s.rows[o.id] = buildRow(o) end
  -- the row of an option registered after the tab was built
  function s.addRow(o)
    if not s.rows[o.id] then s.rows[o.id] = buildRow(o) end
  end
  -- compatibility names (Datalink.lua refresh, tests)
  s.dlApp, s.dlBox = s.rows.companion.st, s.rows.companion.btn
  s.dlShare, s.dlPrices = s.rows.dlShare.ctl, s.rows.dlPrices.ctl
  s.dlPriceLine, s.dlLegacy = s.rows.dlPrices.extra, s.rows.dlShare.extra

  -- the control's size; slider and button controls lay out their parts here
  local function ctlSize(r, o, rowW)
    if o.kind == "switch" then return 34, 18 end
    if o.kind == "seg" and r.seg2 then
      local a, b = r.seg.frame, r.seg2.frame
      local w1, h1 = a:GetWidth() or 120, a:GetHeight() or 24
      local w2, h2 = b:GetWidth() or 70, b:GetHeight() or 24
      a:ClearAllPoints(); a:SetPoint("LEFT", r.ctl, "LEFT", 0, 0)
      b:ClearAllPoints(); b:SetPoint("LEFT", a, "RIGHT", 8, 0)
      local w, h = w1 + 8 + w2, math.max(h1, h2)
      r.ctl:SetSize(w, h)
      return w, h
    end
    if o.kind == "seg" then return r.ctl:GetWidth() or 120, r.ctl:GetHeight() or 24 end
    if o.kind == "slider" then
      local a = math.ceil(r.minL:GetStringWidth() or 0)
      local b = math.ceil(r.maxL:GetStringWidth() or 0)
      local vw = math.ceil(math.max(56, T.Scaled(T.SIZE.small) * 5))
      r.minL:ClearAllPoints(); r.minL:SetPoint("LEFT", r.ctl, "LEFT", 0, 0)
      r.sl:ClearAllPoints(); r.sl:SetPoint("LEFT", r.ctl, "LEFT", a + 8, 0)
      r.maxL:ClearAllPoints(); r.maxL:SetPoint("LEFT", r.ctl, "LEFT", a + 8 + 140 + 8, 0)
      r.val:ClearAllPoints(); r.val:SetPoint("RIGHT", r.ctl, "RIGHT", 0, 0); r.val:SetWidth(vw)
      local w = a + 8 + 140 + 8 + b + 8 + vw
      r.ctl:SetSize(w, 20)
      return w, 20
    end
    if o.kind == "button" then
      local showBtn = (not o.btnShown) or o.btnShown()
      r.btn:SetShown(showBtn)
      local bw = 0
      if showBtn then fitButton(r.btn); bw = r.btn:GetWidth() end
      local st = o.status and o.status() or nil
      r.st:SetText(st or "")
      r.st:SetShown(st ~= nil and st ~= "")
      r.st:SetWidth(0)
      local natS = (r.st.GetUnboundedStringWidth or r.st.GetStringWidth)(r.st) or 0
      local sw = math.min(math.max(220, math.floor((rowW or 700) * 0.45)), math.ceil(natS) + 2)
      r.st:SetWidth(sw)
      r.btn:ClearAllPoints(); r.btn:SetPoint("RIGHT", r.ctl, "RIGHT", 0, 0)
      r.st:ClearAllPoints()
      if showBtn then r.st:SetPoint("RIGHT", r.btn, "LEFT", -10, 0) else r.st:SetPoint("RIGHT", r.ctl, "RIGHT", 0, 0) end
      local w = bw + ((st and st ~= "") and (sw + (showBtn and 10 or 0)) or 0)
      local h = math.max(showBtn and r.btn:GetHeight() or 0, lineH(T.SIZE.small))
      r.ctl:SetSize(math.max(1, w), h)
      return w, h
    end
    return 0, 0
  end

  -- one standard row at y: title line, description, extra line, why-it-matched
  local function placeStd(r, w, m)
    local o = r.o
    local mode = s.mode
    -- control value (a slider being dragged keeps its own)
    if o.kind == "switch" then
      local v = o.view and o.view() or o.get()
      r.ctl:SetChecked(v)
      r.ctl.locked = o.locked and o.locked() or nil
      r.ctl:Paint(false)
    elseif o.kind == "seg" then
      r.seg:Select(o.get())
      if r.seg2 then r.seg2:Select(o.seg2.get()) end
    elseif o.kind == "slider" and not r.sl.dragging then
      local v = o.get()
      r.sl:Set(v); r.val:SetText(o.fmt(v))
    end
    local cw, ch = ctlSize(r, o, w)
    local changed = s.isChanged(o)
    local hlOn = (mode == "browse") and s.hl == o.id
    local parentOff = o.parent and OPT[o.parent] and not OPT[o.parent].get()
    local indent = (o.sub and mode == "browse") and 22 or 0
    local x0 = PAD + indent
    r.reset:SetLabel()
    local resetRoom = math.max(RESET_W, r.reset:GetWidth() + 14)
    local textW = math.max(140, w - x0 - PAD - resetRoom - cw - 18)
    local toks = (mode == "search") and s.hiToks or nil
    -- title line: title, badge, "changed", "FOUND VIA SEARCH"; a title wider
    -- than its room (large text sizes) gets cut before the marks, never the marks
    r.title:SetText(hiText(o.title, toks))
    r.title:ClearAllPoints(); r.title:SetPoint("TOPLEFT", x0, -RPAD)
    local marks = 0
    for _, f in ipairs({ { r.badge, o.badge ~= nil }, { r.chg, changed }, { r.found, hlOn } }) do
      if f[2] then marks = marks + 8 + math.ceil(f[1]:GetStringWidth() or 0) end
    end
    r.title:SetWidth(0)
    local natW = math.ceil((r.title.GetUnboundedStringWidth or r.title.GetStringWidth)(r.title) or 0) + 1
    r.title:SetWidth(math.max(40, math.min(natW, textW - marks)))
    local prev = r.title
    for _, f in ipairs({ { r.badge, o.badge ~= nil }, { r.chg, changed }, { r.found, hlOn } }) do
      f[1]:SetShown(f[2])
      if f[2] then f[1]:ClearAllPoints(); f[1]:SetPoint("LEFT", prev, "RIGHT", 8, 0); prev = f[1] end
    end
    local y = RPAD + lineH(T.SIZE.body) + 3
    r.desc:SetWidth(textW)
    r.desc:SetText(hiText(o.desc, toks))
    r.desc:ClearAllPoints(); r.desc:SetPoint("TOPLEFT", x0, -y)
    y = y + math.ceil(r.desc:GetStringHeight() or lineH(T.SIZE.small))
    local ex = o.extra and o.extra(o) or nil
    r.extra:SetShown(ex ~= nil and ex ~= "")
    r.extra:SetText(ex or "")
    if ex and ex ~= "" then
      r.extra:SetWidth(textW)
      r.extra:ClearAllPoints(); r.extra:SetPoint("TOPLEFT", x0, -(y + 4))
      y = y + 4 + math.ceil(r.extra:GetStringHeight() or lineH(T.SIZE.small))
    end
    -- meta: why it matched + the slash command; "Show in <group>" after it
    local parts = {}
    if m and m.chip then parts[#parts + 1] = m.chip end
    if o.cmd then parts[#parts + 1] = o.cmd end
    local meta = table.concat(parts, DOT)
    r.meta:SetText(meta); r.meta:SetShown(meta ~= "")
    local jump = mode ~= "browse"
    r.jump:SetShown(jump)
    if meta ~= "" or jump then
      local my = y + 5
      r.meta:ClearAllPoints(); r.meta:SetPoint("TOPLEFT", x0, -my)
      local jw = 0
      if jump then
        r.jump:SetLabel("Show in " .. GROUP[o.g].name .. "  \226\128\186")
        jw = r.jump:GetWidth() + 12
      end
      r.meta:SetWidth(0)
      local mw = math.ceil((r.meta.GetUnboundedStringWidth or r.meta.GetStringWidth)(r.meta) or 0) + 1
      r.meta:SetWidth(math.max(40, math.min(mw, textW - jw)))
      if jump then
        r.jump:ClearAllPoints()
        if meta ~= "" then r.jump:SetPoint("LEFT", r.meta, "RIGHT", 12, 0) else r.jump:SetPoint("TOPLEFT", x0, -my + 2) end
      end
      y = my + math.max(lineH(T.SIZE.tiny), jump and lineH(T.SIZE.small) or 0)
    end
    local h = math.max(y + RPAD, ch + 2 * RPAD)
    r:SetHeight(h)
    r.ctl:ClearAllPoints(); r.ctl:SetPoint("RIGHT", r, "RIGHT", -(PAD + resetRoom), 0)
    r.reset:SetShown(changed)
    r.reset:ClearAllPoints(); r.reset:SetPoint("RIGHT", r, "RIGHT", -PAD, 0)
    r:SetAlpha(parentOff and 0.5 or 1)
    if r.block then
      local off = moduleOff(o.module)
      r.block:SetShown(off)
      if off then r:SetAlpha(0.35); r.reset:Hide() end
    end
    if hlOn then
      r:SetBackdropColor(C.accent[1], C.accent[2], C.accent[3], 0.09)
      r:SetBackdropBorderColor(C.accent[1], C.accent[2], C.accent[3], 0.9)
    else
      r:SetBackdropColor(0, 0, 0, 0); r:SetBackdropBorderColor(0, 0, 0, 0)
    end
    return h
  end

  local function card(i)
    local c = s.cards[i]
    if not c then
      c = T.Surface(content, "bg1", "border")
      c:SetFrameLevel(baseLevel + 1)
      s.cards[i] = c
    end
    c:Show()
    return c
  end
  local function head(i)
    local h = s.heads[i]
    if not h then
      h = T.Text(content, T.SIZE.tiny, "muted", T.FONT_SEMI)
      h.sub = T.Text(content, T.SIZE.tiny, "muted")
      s.heads[i] = h
    end
    h:Show()
    return h
  end

  -- ----- the whole tab --------------------------------------------------------
  function s.layout()
    if not s.built then return end
    local W = panel:GetWidth() or 0
    if W < 400 then W = 952 end
    local q = s.q or ""
    local toks = tokens(q)
    local kept = {}
    for _, tk in ipairs(toks) do if not STOP[tk] then kept[#kept + 1] = tk end end
    if #kept > 0 then toks = kept end
    -- a word no option knows at all would empty every search ("change font size"):
    -- drop it, unless no word is known
    if #toks > 1 then
      local known = {}
      for _, tk in ipairs(toks) do
        for _, o in ipairs(OPTS) do
          if not o.browseOnly and not (o.hidden and o.hidden()) and match(o, { tk }, tk) then known[#known + 1] = tk break end
        end
      end
      if #known > 0 then toks = known end
    end
    s.toks, s.hiToks = toks, hiList(toks)
    s.mode = (#toks > 0) and "search" or (s.changedOnly and "changed" or "browse")
    local mode = s.mode

    -- search row + chips
    local nChanged = 0
    for _, o in ipairs(OPTS) do if s.isChanged(o) then nChanged = nChanged + 1 end end
    fitButton(chg)
    chg.count:SetText(nChanged)
    local cntW = math.ceil(chg.count:GetStringWidth() or 8)
    chg:SetWidth(math.max(110, chg:GetWidth() + cntW + 10))
    chg:SetHeight(26)
    chg.text:ClearAllPoints(); chg.text:SetPoint("CENTER", -math.floor((cntW + 8) / 2), 0)
    chg.count:ClearAllPoints(); chg.count:SetPoint("LEFT", chg.text, "RIGHT", 8, 0)
    paintChg(false)
    search:SetWidth(W - chg:GetWidth() - 10)
    s.tryL:ClearAllPoints(); s.tryL:SetPoint("TOPLEFT", 0, -38)
    local cx = math.ceil(s.tryL:GetStringWidth() or 20) + 10
    local ql = q:lower():gsub("^%s+", ""):gsub("%s+$", "")
    for _, ch in ipairs(s.chips) do
      ch.filled = ch.word == ql
      local wch = ch:Set(ch.word, nil, ch.filled and "text" or "accent", true)
      ch:ClearAllPoints(); ch:SetPoint("TOPLEFT", cx, -34)
      ch:SetShown(cx + wch <= W)
      cx = cx + wch + 6
    end

    -- results
    local list = {}      -- { title, sub, items = { { o, m } } }
    local hits = {}
    if mode == "browse" then
      local secs, by = {}, {}
      for _, o in ipairs(OPTS) do
        if o.g == s.cat and not (o.hidden and o.hidden()) then
          if not by[o.sec] then by[o.sec] = { title = o.sec, items = {} }; secs[#secs + 1] = by[o.sec] end
          local it = by[o.sec].items
          it[#it + 1] = { o = o }
        end
      end
      list = secs
    elseif mode == "search" then
      local per = {}
      for _, o in ipairs(OPTS) do
        if not o.browseOnly and not (o.hidden and o.hidden()) then
          local m = match(o, toks, q)
          if m then
            hits[#hits + 1] = o
            per[o.g] = per[o.g] or {}
            per[o.g][#per[o.g] + 1] = { o = o, m = m }
          end
        end
      end
      for _, g in ipairs(GROUPS) do
        local it = per[g.id]
        if it then
          table.sort(it, function(a, b)
            if a.m.score ~= b.m.score then return a.m.score > b.m.score end
            return a.o.id < b.o.id
          end)
          list[#list + 1] = { title = g.name, sub = #it .. (#it == 1 and " match" or " matches"), items = it, top = it[1].m.score, gi = #list }
        end
      end
      table.sort(list, function(a, b) if a.top ~= b.top then return a.top > b.top end return a.gi < b.gi end)
    else
      for _, g in ipairs(GROUPS) do
        local it = {}
        for _, o in ipairs(OPTS) do if o.g == g.id and s.isChanged(o) then it[#it + 1] = { o = o } end end
        if #it > 0 then list[#list + 1] = { title = g.name, sub = #it .. (#it == 1 and " option" or " options"), items = it } end
      end
    end

    -- group list
    local ny = -TOP_H
    local nh = math.max(26, lineH(T.SIZE.body) + 10)
    if #s.nav > CORE_GROUPS then
      -- module groups: the list closes up rather than run past the panel
      local ph = panel:GetHeight() or 0
      if ph < 100 then ph = 426 end
      nh = math.max(lineH(T.SIZE.body) + 2, math.min(nh, math.floor((ph - TOP_H) / #s.nav) - 2))
    end
    for _, b in ipairs(s.nav) do
      local active = mode == "browse" and b.g.id == s.cat
      local n = 0
      if mode == "search" then
        for _, o in ipairs(hits) do if o.g == b.g.id then n = n + 1 end end
      else
        for _, o in ipairs(OPTS) do if o.g == b.g.id and s.isChanged(o) then n = n + 1 end end
      end
      b.active = active
      b.bg:SetShown(active)
      b.fs:SetTextColor(u(active and C.accent or C.sub))
      b.n:SetText(n > 0 and n or "")
      b.n:SetTextColor(u(mode == "search" and C.text or C.accent))
      b:SetAlpha((mode == "search" and n == 0) and 0.4 or 1)
      b:ClearAllPoints(); b:SetPoint("TOPLEFT", 0, ny); b:SetSize(NAV_W, nh)
      ny = ny - nh - 2
    end
    s.navNote:ClearAllPoints(); s.navNote:SetPoint("TOPLEFT", 10, ny - 14); s.navNote:SetWidth(NAV_W - 14)
    local PH = panel:GetHeight() or 0
    if PH < 100 then PH = 426 end
    s.navNote:SetShown(-ny + 14 + math.ceil(s.navNote:GetStringHeight() or 0) <= PH)

    -- header
    local X = NAV_W + GAP
    local LW = W - X
    local hdr, sub
    if mode == "browse" then
      hdr, sub = GROUP[s.cat].name, GROUP[s.cat].blurb
    elseif mode == "search" then
      hdr = #hits .. (#hits == 1 and " result" or " results") .. " for " .. LQ .. q:gsub("^%s+", ""):gsub("%s+$", "") .. RQ
      sub = "Matches titles, descriptions, tags and slash commands. Change an option right here, or open it in its group."
    else
      hdr = "Changed from default"
      sub = nChanged .. (nChanged == 1 and " option differs" or " options differ") .. " from a fresh install."
    end
    local groupChanged = 0
    for _, o in ipairs(OPTS) do if o.g == s.cat and s.isChanged(o) then groupChanged = groupChanged + 1 end end
    local btn = (mode == "browse" and groupChanged > 0) and s.hReset or (mode == "search" and s.hClear)
      or (mode == "changed" and nChanged > 0 and s.hAll) or nil
    for _, b in ipairs({ s.hReset, s.hClear, s.hAll }) do b:SetShown(b == btn) end
    -- another group or view: an armed reset falls back to its label
    for _, b in ipairs({ s.hReset, s.hAll }) do
      if b.armedAt and b.armedFor ~= mode .. ":" .. s.cat then
        b.armedAt, b.armedFor = nil, nil
        b.text:SetText(b.label); b.text:SetTextColor(u(C.text))
      end
    end
    local bw = 0
    if btn then
      fitButton(btn); bw = btn:GetWidth() + 12
      btn:ClearAllPoints(); btn:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -SB_W, -TOP_H)
    end
    s.hTitle:SetText(hdr)
    s.hTitle:ClearAllPoints(); s.hTitle:SetPoint("TOPLEFT", X, -TOP_H)
    s.hTitle:SetWidth(LW - bw - SB_W)
    s.hSub:SetText(sub)
    s.hSub:ClearAllPoints(); s.hSub:SetPoint("TOPLEFT", X, -(TOP_H + lineH(T.SIZE.h1) + 3))
    s.hSub:SetWidth(LW - bw - SB_W)
    local hh = lineH(T.SIZE.h1) + 3 + math.ceil(s.hSub:GetStringHeight() or lineH(T.SIZE.small)) + 12
    scroll:ClearAllPoints()
    scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", X, -(TOP_H + hh))
    scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -SB_W, 0)
    local RW = LW - SB_W
    content:SetWidth(RW)

    -- rows
    -- only rows that leave the list are hidden: a row that stays never sees an
    -- OnHide (an open tooltip or a half-done click on it survives the re-layout)
    local inList = {}
    for _, sec in ipairs(list) do for _, it in ipairs(sec.items) do inList[it.o.id] = true end end
    for id, r in pairs(s.rows) do
      if not inList[id] then r:Hide() end
      r.rowY = nil
    end
    for _, c in ipairs(s.cards) do c:Hide() end
    for _, h in ipairs(s.heads) do h:Hide(); h.sub:Hide() end
    local y, ci = 0, 0
    for _, sec in ipairs(list) do
      ci = ci + 1
      local h = head(ci)
      h:SetText(sec.title:upper())
      h:ClearAllPoints(); h:SetPoint("TOPLEFT", content, "TOPLEFT", 2, -y)
      if sec.sub then
        h.sub:SetText(sec.sub); h.sub:Show()
        h.sub:ClearAllPoints(); h.sub:SetPoint("LEFT", h, "RIGHT", 10, 0)
      end
      y = y + lineH(T.SIZE.tiny) + 6
      local top = y
      for i, it in ipairs(sec.items) do
        local r = s.rows[it.o.id]
        r:Show()
        r:ClearAllPoints(); r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y); r:SetWidth(RW)
        r.sep:SetShown(i > 1)
        local rh
        if r.placeRow then
          rh = r:placeRow(RW)
          r:SetHeight(rh)
        else
          rh = placeStd(r, RW, it.m)
        end
        r.rowY = y
        y = y + rh
      end
      local c = card(ci)
      c:ClearAllPoints(); c:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -top); c:SetSize(RW, math.max(1, y - top))
      y = y + 16
    end
    local empty = (mode == "search" and #hits == 0) or (mode == "changed" and nChanged == 0)
    s.empty:SetShown(empty)
    if empty then
      s.empty:SetWidth(RW - 40)
      s.empty:ClearAllPoints(); s.empty:SetPoint("TOP", content, "TOP", 0, -30)
      if mode == "search" then
        s.empty:SetText(WHT .. "Nothing matches " .. LQ .. q .. RQ .. "|r\n\nTry a shorter word or one of the suggestions above. Missing an option? Tell us on Discord - the word you searched becomes a tag.")
      else
        s.empty:SetText(WHT .. "Everything is on its default.|r\n\nOptions you change show up here, so you can find and undo them in one place.")
      end
      y = 120
    end
    content:SetHeight(math.max(1, y))
    local hlRow = s.rows.fairHalflife
    if s.rows.fairDemo:IsShown() and s.renderFair and not (hlRow.sl and hlRow.sl.dragging) then s.renderFair() end
    if s.rows.syncLog:IsShown() and not s._logFilled then s._logFilled = true; s.refillLog() end
    -- the repair chart: drawn once its row has its width (and again for a new width)
    local spr = s.rows.spike
    if spr:IsShown() and s.spike and s.spike.key and not (spr.sl and spr.sl.dragging)
       and (not s.spike.rendered or s.spike.w ~= math.floor(spr.canvas:GetWidth() or 0)) then
      if s.spike.w and s.spike.w ~= math.floor(spr.canvas:GetWidth() or 0) then s.spike.rendered = nil end
      s.spikeShow(false)
      if not s._spikeRelayout then
        s._spikeRelayout = true
        s.layout()              -- the limit row appears once the window is measured
        s._spikeRelayout = nil
      end
    end
    if s.rows.syncLog:IsShown() == false then s._logFilled = nil end
    s.liveSig = s.signature()
  end

  -- what the 1 s ticker watches: live texts that may change a row's height
  -- (values changed by a slash command while the tab is open show at once too)
  function s.signature()
    local i = dl()
    local parts = { tostring(i.app), tostring(i.found), tostring(i.checked), tostring(i.share), tostring(i.prices),
      tostring(i.market), tostring(i.priceTs), tostring(i.priceItems), tostring(i.queue), tostring(i.pqueue),
      tostring(i.newest), tostring(i.legacy), tostring(i.appReady), importLine() or "",
      tostring(s.rows.syncNow:IsShown() and OPT.syncNow.status() or ""), tostring(T.fontScale), T.fontFace,
      -- the archive count changes when a clean-up ends
      tostring(s.rows.prune:IsShown() and OPT.prune.status() or "") }
    for _, o in ipairs(OPTS) do
      if o.get then
        local ok, v = pcall(o.get)
        parts[#parts + 1] = ok and tostring(v) or "?"
      end
      if o.view then parts[#parts + 1] = tostring(o.view()) end
    end
    return table.concat(parts, "|")
  end
  function s.live()
    if s.signature() ~= s.liveSig then s.layout() return end
    -- the sync counters change with every message: new text in place, a new
    -- layout only when the block grows or shrinks
    local lr = s.rows.syncLog
    if lr:IsShown() then
      local t = statsText()
      if t ~= lr.statsCache then
        lr.statsCache = t
        local h0 = math.ceil(lr.stats:GetStringHeight() or 0)
        lr.stats:SetText(t)
        if math.ceil(lr.stats:GetStringHeight() or 0) ~= h0 then s.layout() end
      end
    end
  end

  function s.jumpTo(id)
    local o = OPT[id]
    if not o then return end
    s.cat, s.changedOnly = o.g, false
    if s.q ~= "" then s.clearSearch() end
    s.hl = id
    s.layout()
    s.scrollToHl()
  end
  function s.scrollToHl()
    local id = s.hl
    local r = id and s.rows[id]
    if not (r and r.rowY) then return end
    -- the second try runs a frame later: a new layout in between may have
    -- moved the row or taken it out of the list (rowY nil) - look it up again
    local function go()
      local row = s.rows[id]
      if not (row and row.rowY) then return end
      local range = scroll:GetVerticalScrollRange() or 0
      scroll:SetVerticalScroll(math.max(0, math.min(range, row.rowY - 40)))
    end
    go()
    if C_Timer then C_Timer.After(0, go) end
  end

  s.built = true
  T.OnFontScale(function() if s.built then s.layout() end end)
  panel:HookScript("OnShow", function() s.layout() end)
  -- messages that came while the tab was hidden: the log refills on the next show
  panel:HookScript("OnHide", function() s._logFilled = nil end)
  panel:HookScript("OnSizeChanged", function() if panel:IsShown() then s.layout() end end)
  -- keep the live texts current while the tab is on screen
  panel:SetScript("OnUpdate", function(self, el)
    self._acc = (self._acc or 0) + el
    if self._acc >= 1 then self._acc = 0; s.live() end
  end)
end

function M.RefreshSettings()
  local s = M.setUI
  if s and s.built then s.layout() end
end

-- tab 8 of the window (the tab registry is missing only after a /reload into a new version)
if M.RegisterTab then
  M.RegisterTab({ id = "Settings", index = 8, module = "core",
    build = function(panel) M.BuildSettings(panel) end,
    refresh = function() if M.RefreshSettings then M.RefreshSettings() end end,
    hint = "search finds any option by name or word   \194\183   /midas set <word> from chat" })
end

-- Datalink.lua refreshes the DATALINK rows when the app or the queue changes
function M.RefreshDatalink()
  local s = M.setUI
  if s and s.built and s.panel:IsVisible() then s.live() end
end

-- Settings > Advanced > Repair a price spike, with this item picked (the item
-- menu of the Charts tab)
function M.OpenSpikeRepair(key)
  M.OpenSettings("spike")
  local s = M.setUI
  if s and s.built and s.spikePick and key then
    s.spikePick(key)
    s.scrollToHl()
  end
end

-- Open the Settings tab: on one option (marked, scrolled to) or with a search
function M.OpenSettings(id, query)
  if M.ModuleMayNavigate and not M.ModuleMayNavigate("M.OpenSettings") then return end
  if M.EnsureUI then M.EnsureUI() end
  if not M.frame then return end
  M.frame:Show()
  if M.SelectTab and M.TAB then M.SelectTab(M.TAB.Settings) end
  local s = M.setUI
  if not (s and s.built) then return end
  if id and OPT[id] then
    s.jumpTo(id)
  elseif query and query ~= "" then
    s.q, s.hl = query, nil
    s.search.edit:SetText(query)
    s.search.edit:SetFocus()
    s.layout()
    if s.scroll then s.scroll:SetVerticalScroll(0) end
  end
end

-- "/midas set <word>" and "/midas settings [word]": the Settings tab, searched
M.RegisterSlash("set", function(rest)
  M.OpenSettings(nil, rest)
end, "/midas set <word>  -  open Settings and search them (e.g. /midas set coin)",
  { owner = "ui", order = 30, aliases = { "settings", "options", "config" } })
