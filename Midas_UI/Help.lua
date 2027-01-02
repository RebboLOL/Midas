-- Midas – Help tab. Twelve topics on the left, each a few short articles in
-- cards: how the prices are made, how to read the bars of Charts > Spread, what
-- every tab and item page is for, where the data comes from, every slash command
-- (a click puts it into the chat box), the questions people ask, answers to
-- common problems, a glossary of every figure and the community. Many articles
-- carry a picture (demo = "<key>"; Charts.lua M.RenderHelp...), drawn from your
-- own items where there are enough of them. The search box finds an article by its
-- title, its text, its slash command and the words people use for it, says why
-- it matched and lists the matching Settings options as well. Links open a
-- tab, a Settings option or another article; the Back pill returns here.
-- M.OpenHelp(id, query) and "/midas help <word>" open the tab from anywhere.
-- A row is built the first time it is shown and only placed again after that.
-- Replaces the four-section tab of 1.0 - 1.3.9 (UI.lua M.BuildHelp).
local ADDON, M = ...
M = M.__midas; if not M then return end
local T = M.Theme
local C = T.C
local u = T.Unpack

local NAV_W, GAP = 176, 18        -- topic list on the left, gap to the articles
local TOP_H = 64                  -- search row + suggestion chips
local PAD, RPAD = 12, 9           -- row padding: sides, top / bottom
local LPAD = 6                    -- top / bottom of the one-line rows (terms, commands)
local SB_W = 18                   -- the scroll bar sits right of the cards
local DEMO_MAXW, DEMO_H = 720, 150   -- the example charts under their text (taller with the text size)
-- the ones that need another height; the offer book gives its picture as many rows as it has prices
local function bookTall() return M.HelpSpreadHeight and M.HelpSpreadHeight() or 176 end
local DEMO_TALL = { spread = bookTall, book = bookTall, month = 230, fair = 176, odds = 176, legend = 214, heat = 206,
  signal = 134, speed = 134, rating = 134 }

local function hx(c) return string.format("|cff%02x%02x%02x", c[1] * 255, c[2] * 255, c[3] * 255) end
local HI, WHT = "|cffffe2a3", hx(C.text)
local LQ, RQ = "\226\128\156", "\226\128\157"   -- typographic quotes
local DOT = "  \194\183  "
local ARR = "  \226\128\186"

local function lineH(size) return math.ceil(T.Scaled(size) * 1.3) end
local function natW(fs) return (fs.GetUnboundedStringWidth or fs.GetStringWidth)(fs) or 0 end
local function txt(v)
  if type(v) == "function" then
    local ok, r = pcall(v)
    return (ok and r) or ""
  end
  return v or ""
end
local function pct(v) return string.format("%.0f", v * 100) end
local function plain(s) return (s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end

-- ===== where a link goes ======================================================
-- a tab (through M.Go, so the Back pill leads back here)
local function openTab(name)
  return function()
    local TAB = M.TAB
    if not (TAB and TAB[name]) then return end
    if M.Go then M.Go("tab", TAB[name]) elseif M.SelectTab then M.SelectTab(TAB[name]) end
  end
end
-- one option of the Settings tab, marked there
local function openSetting(id)
  return function()
    if M.Go and M.TAB then M.Go("tab", M.TAB.Settings) end
    if M.OpenSettings then M.OpenSettings(id) end
  end
end
local function copyDiscord() if M.ShowLinkCopy then M.ShowLinkCopy(M.DISCORD_URL, "Midas Discord") end end
local function showNews() if M.ShowWhatsNew then M.ShowWhatsNew(true) end end
local function showTour() if M.ShowGuide then M.ShowGuide() end end

-- a command goes into the chat box, not straight to the game: Enter runs it
local function toChat(text)
  if not text or text == "" then return end
  if ChatFrame_OpenChat and pcall(ChatFrame_OpenChat, text) then return end
  if ChatFrameUtil and ChatFrameUtil.OpenChat and pcall(ChatFrameUtil.OpenChat, text) then return end
  local eb = (ChatEdit_ChooseBoxForSend and ChatEdit_ChooseBoxForSend()) or (DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox)
  if eb and ChatEdit_ActivateChat then
    ChatEdit_ActivateChat(eb)
    eb:SetText(text)
    return
  end
  if M.Print then M.Print(text) end
end
M.HelpToChat = toChat

-- ===== the topics and articles ================================================
local TOPICS = {
  { id = "start",     name = "Start here",       blurb = "Midas in six steps, the tour and the release notes." },
  { id = "prices",    name = "Prices & signals", blurb = "How your scans become Current, Fair and a BUY or SELL signal, and what the lines on a chart mean." },
  { id = "spread",    name = "Spread bars",      blurb = "What the bars behind the price line say about the offers: one bar taken apart, the shapes to look for, and a whole month of them." },
  { id = "selling",   name = "Selling",          blurb = "Will it sell, and how fast? Sell odds, sell speed, your own record and the helpers at the auction house." },
  { id = "tabs",      name = "The tabs",         blurb = "What each tab of the window is for. The links open it; the Back pill in the window header returns here." },
  { id = "items",     name = "Item pages",       blurb = "Every item links to every page Midas has for it, and the item tooltip carries the key numbers." },
  { id = "data",      name = "Scans & data",     blurb = "Where the prices come from: your own scans, other addons, your guild and midasmarket.app." },
  { id = "cmds",      name = "Commands & keys",  blurb = "Every slash command and click shortcut. Click a command to put it into your chat box, then press Enter. /mid works as a short form of /midas." },
  { id = "faq",       name = "Questions",        blurb = "What people ask most on Discord, Reddit and CurseForge." },
  { id = "fix",       name = "Troubleshooting",  blurb = "Something does not work or looks wrong: what to check first." },
  { id = "gloss",     name = "Glossary",         blurb = "Every figure in the window in one line." },
  { id = "community", name = "Community",        blurb = "Questions, bug reports and ideas: the Midas Discord." },
}
local TOPIC = {}
for _, t in ipairs(TOPICS) do TOPIC[t.id] = t end

-- the item pages, in the words of the chips and the item menu (Nav.lua loads later)
local function dest(k)
  return function()
    local d = M.LINK_DEST and M.LINK_DEST[k]
    return d and d.tip or ""
  end
end

-- the Fair article reads its numbers from the example chart (Charts.lua), so
-- text and picture agree at every half-life
local function fairText()
  local base, fair, hl = 10.9, 11, 7
  if M.HelpFairExample then
    local _, _, b, f, h = M.HelpFairExample()
    base, fair, hl = b, f, h
  end
  local function g(v)
    -- cut to silver like M.MoneyPlain (the chart's labels): "10g 90s", a round "11g"
    local copper = math.floor(v * 10000 + 0.5)
    local gold, silver = math.floor(copper / 10000), math.floor((copper % 10000) / 100)
    return (silver == 0) and (gold .. "g") or string.format("%dg %02ds", gold, silver)
  end
  local B = "|cffE8E8E8"
  local t = "Every scan keeps each day's CHEAPEST price. The example below has 14 of them, around 10 to 12g, and one day at "
    .. "|cff70A3EB30g|r: it is trimmed \226\128\148 only overpriced stock was listed, nobody bought. (A price that stays that high for three scan days in a row "
    .. "is a new level and counts.) The other days are averaged, "
    .. "recent days weighing more: that is the BASE, here " .. B .. "~" .. g(base) .. "|r. "
  if fair > base + 0.005 then
    t = t .. "Measured sell odds \226\128\148 real sold and expired auctions of items that sell as fast, refined by your own "
      .. "record \226\128\148 then lift Fair toward what buyers really pay: at most +10%, never far past where sales cleared. "
      .. "Fair " .. B .. "~" .. g(fair) .. "|r."
  else
    t = t .. "Measured sell odds may lift Fair toward what buyers really pay (at most +10%, never far past where sales cleared); "
      .. "here the base already sits there: Fair " .. B .. "~" .. g(fair) .. "|r."
  end
  return t .. " How strongly recent days count is the half-life in Settings > Fair price, now " .. hl .. " days."
end
-- the captions and the numbers of the pictures drawn from your own items
local function marksCap(kind, own, example)
  return function()
    local m = M.HelpMarks and M.HelpMarks(kind)
    return (m and m.own) and ("YOUR ITEMS \194\183 " .. own) or ("EXAMPLE \194\183 " .. example)
  end
end
local function signalText()
  local t = "vs Fair is Current against Fair. From 15% under Fair it turns green and the signal reads BUY, from 15% over it red and SELL; in between it stays grey and NEUTRAL \226\128\148 the same rule in every table, chart and tooltip."
  local m = M.HelpMarks and M.HelpMarks("signal")
  local a, z = m and m[1], m and m[#m]
  if not a then return t end
  return t .. " In the picture " .. WHT .. a.name .. "|r stands at " .. WHT .. a.txt .. "|r and " .. WHT .. z.name .. "|r at " .. WHT .. z.txt .. "|r."
end
local function bookText()
  local t = "While you browse or sell, the supply ladder of the picked item docks to the AH window. Buyers take the cheapest units first, so what counts is how many stand before yours. "
  if M.HelpBookExample then
    local e, asks = M.HelpBookExample()
    local a = asks[1]
    if a then
      t = t .. "In the picture " .. WHT .. a.n .. "|r of " .. WHT .. e.units .. "|r units are cheaper than an auction at " .. (a.fair and "Fair, " or "")
        .. WHT .. M.MoneyPlain(a.ask) .. "|r. "
    end
  end
  return t .. "On WoW Forever the ladder follows the list the auction house shows (" .. LQ .. "live" .. RQ .. " in its header); until you open one, it shows your last full scan. Its title opens the full chart."
end
local function worthText()
  local rows, chance = {}, 0.765
  if M.HelpWorthRows then rows, chance = M.HelpWorthRows() end
  local g = rows[3] and M.MoneyPlain(rows[3][2] * 10000) or "12g 24s"
  return "Items count at Fair, or at what a vendor pays when there is no price. An active auction counts at its ask times the chance it sells: a trade good listed for 16g with a Fair of 10g adds "
    .. WHT .. g .. "|r (" .. string.format("%.0f%%", chance * 100) .. "). Slow and expensive gear counts far less of its ask, but no auction counts less than the same item in your bags. "
    .. "A sold auction counts at its price after the 5% cut until you take the mail. Goods a vendor also sells below Fair count at what a vendor pays you, until you have sold the item three times yourself."
end
-- the percentages are the ones the odds chart draws (Charts.lua M.RenderHelpOdds)
local ODDS_TEXT = "Every auction ends SOLD or EXPIRED; Midas logs both, with how far above the market floor you asked. "
  .. "Hundreds of outcomes draw the curve below \226\128\148 its x-axis is YOUR ASKING PRICE, not time. For an item whose floor "
  .. "is 10g: ask 10g and about 7 in 10 auctions sell, ask Fair (11g) and half of them, ask 13g (+30%) and only about 1 in 6. "
  .. "\226\128\156~11% odds at this price\226\128\157 next to the signal in the Charts tab simply reads that curve at today's price."

-- Spread bars: the text names the numbers of the bar in the picture
-- (Charts.lua M.HelpSpreadExample), your own scan as soon as there is one
local function barText()
  local e = M.HelpSpreadExample and M.HelpSpreadExample()
  if not e then return "One bar stands for one full scan: how the units on offer spread over the prices." end
  local function g(v) return WHT .. M.MoneyPlain(v) .. "|r" end
  local from = e.id and ("The picture shows " .. WHT .. e.name .. "|r from your full scan of " .. M.DayLabelW(M.DayOf(e.ts)) .. ", " .. M.Clock(e.ts) .. ". ")
    or "The picture shows an example, until a full scan of yours has an item on your watchlist that shows all parts clearly. "
  local t = "One bar stands for one full scan. It lines up every unit on offer from cheap to expensive and marks the prices on the way. "
    .. from .. "Of " .. WHT .. e.units .. "|r units, the cheapest quarter costs " .. g(e.low) .. " to " .. g(e.q[1])
    .. ": the thin stem, which starts at the price line. The middle half reaches up to " .. g(e.q[3])
    .. ": the thick bar. The notch at " .. g(e.q[2]) .. " is the halfway mark. The dimmer stem runs on to " .. g(e.q[4])
    .. ", and the most expensive 5% are left out, so one absurd auction cannot stretch the bar."
  if e.fair then t = t .. " In the bar gold is below Fair (" .. g(e.fair) .. ") and violet above it; the offer book shows prices below Fair in green." end
  return t
end
local function spreadCap()
  local e = M.HelpSpreadExample and M.HelpSpreadExample()
  if e and e.id then return "YOUR SCAN \194\183 " .. e.name .. " \194\183 " .. M.DayLabelW(M.DayOf(e.ts)) .. ", " .. M.Clock(e.ts) end
  return "EXAMPLE \194\183 the offer book of one scan and the bar made of it"
end
local function spreadDaysText()
  local days = M.db and type(M.db.spread) == "table" and M.RealmKey and M.db.spread[M.RealmKey()]
  local n = 0
  for _ in pairs(type(days) == "table" and days or {}) do n = n + 1 end
  return "Tick Spread above the big chart. Every full scan records the bars of all items, the last scan of a day counts, and 90 days are kept. "
    .. "One full scan a day is enough for a chart like the month above. Recorded here so far: " .. WHT .. n .. (n == 1 and " day" or " days") .. "|r. "
    .. "A day without a full scan of your own shows the price line only, and so does gear with a random suffix. Price scans, quick scans and the neutral auction house record no bars."
end

local E = {
  -- Start here ----------------------------------------------------------------
  { id = "s_scan", t = "start", sec = "Get going", kind = "step", num = 1, title = "Scan the auction house",
    body = "Open the AH and click Midas Scan at its top right. Every scan is kept, so each day adds history and sharpens every number. The server allows a full scan about every 15 minutes.",
    cmd = "/midas scan", go = { { "Auto-scan setting", openSetting("autoScan") } },
    tags = { "first scan", "getting started", "begin", "no data", "how to start" } },
  { id = "s_watch", t = "start", sec = "Get going", kind = "step", num = 2, title = "Pick the items you trade",
    body = "Right-click any item in Midas to watch it. The Watchlist tab ranks your items and shows Current against Fair; a new install starts with about 80 proven traders you can trim.",
    go = { { "Watchlist tab", openTab("Watchlist") } }, tags = { "watchlist", "watch", "track items", "favorites", "shortlist" } },
  { id = "s_fair", t = "start", sec = "Get going", kind = "step", num = 3, title = "Read Fair and the signal",
    body = "Fair is what an item really clears at on your realm. Green means it trades under Fair (worth buying), red over Fair (worth selling); BUY and SELL fire at 15% off Fair.",
    go = { { "How Fair is made", "@fair" } }, tags = { "cheap", "expensive", "green", "red", "signal" } },
  { id = "s_book", t = "start", sec = "Get going", kind = "step", num = 4, title = "Check the offer book before you price",
    body = "Click an item for its chart. The offer book lists every price it is listed at, cheapest first, with the supply up to each price \226\128\148 the wall you would sit behind. At the AH it docks to the window by itself.",
    go = { { "Charts tab", openTab("Charts") } }, tags = { "undercut", "competition", "supply", "wall", "listings" } },
  { id = "s_alert", t = "start", sec = "Get going", kind = "step", num = 5, title = "Let alerts watch the market",
    body = "Give an item a below or above limit in the ALERT fields of the Charts tab. Midas rings when a scan or a synced price reaches it, and the Start page lists the alerts that fired.",
    cmd = "/midas alerts", go = { { "Charts tab", openTab("Charts") } }, tags = { "alert", "notify", "notification", "price alert", "limit", "bell" } },
  { id = "s_trades", t = "start", sec = "Get going", kind = "step", num = 6, title = "See what you earned",
    body = "Open your mailbox: every sale, return and purchase books itself. The Trades tab shows your net profit, sell-through and fees over the timeframe you pick.",
    go = { { "Trades tab", openTab("Trades") } }, tags = { "profit", "earnings", "results", "mail", "how much did i make" } },
  { id = "tour", t = "start", sec = "Tour and release notes", title = "Get started tour",
    body = "A short tour through the workflow: scan, watchlist, Fair, offer book, alerts and your own trades, each page with a button to the place it describes.",
    go = { { "Open the tour", showTour } }, tags = { "tutorial", "guide", "onboarding", "beginner", "how to", "first steps", "walkthrough" } },
  { id = "news", t = "start", sec = "Tour and release notes", title = "What's new",
    body = function() return "The release notes of every version, newest first. This is Midas v" .. (M.version or "?") .. "." end,
    cmd = "/midas news", go = { { "Show the notes", showNews } }, tags = { "changelog", "patch notes", "update", "version", "release notes", "changes" } },

  -- Prices & signals ----------------------------------------------------------
  { id = "fair", t = "prices", sec = "The two prices", demo = "fair", title = "Fair \226\128\148 the price it actually clears at",
    body = fairText, go = { { "Half-life setting", openSetting("fairHalflife") }, { "Sell odds", "@odds" } },
    tags = { "fair price", "fair value", "market value", "worth", "value", "trimmed", "spike", "how is fair calculated", "base", "half-life" } },
  { id = "current", t = "prices", sec = "The two prices", title = "Current \226\128\148 the price right now",
    body = "The cheapest buyout in the newest scan. Between two full scans it follows the auction house: every search in the AH window updates Current, the tooltip and the alerts at once. Weapons and armor wait for the next scan (random suffixes).",
    tags = { "current price", "cheapest", "lowest", "buyout", "now", "min price" } },
  { id = "suffix", t = "prices", sec = "The two prices", title = "Gear with a random suffix",
    body = "A full scan stores a price for every variant of a weapon or armor piece, such as \"of the Eagle\". The game loads these items after the scan: keep the auction house open until the chat says that the suffix prices are stored. Midas keeps the last price of each variant and collects a daily history for those on your watchlist or with a price alert. \"(any suffix)\" behind a name or price means the cheapest auction of all variants.",
    tags = { "suffix", "of the eagle", "of the whale", "of agility", "random enchantment", "any suffix", "variant", "green items", "gear price", "wrong price" } },
  { id = "signal", t = "prices", sec = "The two prices", demo = "signal", title = "vs Fair and the BUY / SELL signal",
    body = signalText,
    tags = { "buy", "sell", "neutral", "signal", "vs fair", "green", "red", "grey", "cheap", "expensive", "15%" } },
  { id = "notlisted", t = "prices", sec = "The two prices", title = "NOT LISTED",
    body = "The newest scan found no auction of the item. The signal says so and names the day it was last seen; the chart keeps its history.",
    tags = { "not listed", "missing", "gone", "no auctions", "sold out", "last seen" } },
  { id = "oversupply", t = "prices", sec = "The two prices", title = "Fair \194\183 oversupplied",
    body = "Even at the trimmed market level one auction is unlikely to sell: more is listed than buyers take. Fair stays at the market level instead of chasing the price down \226\128\148 post fewer, not cheaper.",
    tags = { "oversupplied", "too many", "flooded", "saturated", "low odds" } },
  { id = "lines", t = "prices", sec = "On the chart", demo = "legend", title = "Lines and dots",
    body = "Every line and dot of the big chart, named in the picture; hover a day for its numbers. A dashed gap is a day without a scan. A rose ring marks a trade at a neutral auction house, a small rose dot at the edge of the chart one that is off the scale, and a rose line your scans there (Settings > Charts). Spread, above the chart, puts one bar per day behind the line: how the units on offer spread over the prices. Crafted, Fair, My trades and Floor MA switch on and off at the top right of the window; round prices at the left edge come with Settings > Charts.",
    go = { { "Read the spread bars", "@sp_bar" }, { "Neutral AH line", openSetting("chartNeutral") }, { "Price axis labels", openSetting("chartValueTicks") }, { "Line style", openSetting("lineStyle") } },
    tags = { "legend", "colors", "spread", "box plot", "quantity", "distribution", "median", "range", "purple line", "blue line", "mint line", "rose line", "dots", "dashed", "glow", "chart lines", "price labels", "axis labels", "grid lines" } },
  { id = "floorma", t = "prices", sec = "On the chart", title = "Floor MA \226\128\148 the blue line",
    body = "The moving average of the daily cheapest prices over 20 days \226\128\148 a third of the history while it is shorter than 60 days, at least 4. It runs over the whole history, so the line stays the same in every timeframe.",
    tags = { "moving average", "ma", "average", "trend", "blue line", "floor" } },
  { id = "ranges", t = "prices", sec = "On the chart", title = "Timeframes",
    body = "1D, 1W, 1M, 3M and All on the plot zoom every big chart at once, Net Worth included. On 1D and 1W the chart also shows what other scanners saw between your own scans (server prices). A short dip, one cheap offer gone by the next scan, stays out of the line; hover the day to read it.",
    go = { { "Timeframe setting", openSetting("chartRange") } }, tags = { "zoom", "range", "period", "1d", "1w", "1m", "3m", "history" } },
  { id = "alerts", t = "prices", sec = "On the chart", title = "Price alerts",
    body = "ALERT below and above under the chart: Midas rings when a scan or a synced price crosses the limit, and draws the limits as lines on the chart.",
    cmd = "/midas alerts", go = { { "Alert lines setting", openSetting("alertLines") } },
    tags = { "alert", "notify", "notification", "limit", "ring", "sound", "below", "above" } },
  { id = "score", t = "prices", sec = "Ranking", title = "Score",
    body = "margin x liquidity x confidence. Margin is the spread between the 25th and the 75th percentile of the daily prices, capped at 150%; liquidity is the average quantity listed / 20, capped at 1; confidence grows with the days of data and is full at 10. An item is rated after 4 days of scans with about 5 or more listed on average.",
    tags = { "score", "ranking", "opportunity", "flip", "best items", "top picks", "margin" } },

  -- Spread bars ---------------------------------------------------------------
  { id = "sp_bar", t = "spread", sec = "One bar", demo = "spread", title = "How to read a bar",
    body = barText, go = { { "Charts tab", openTab("Charts") }, { "How Fair is made", "@fair" } },
    tags = { "spread", "spread bars", "price spread", "box plot", "candles", "candlestick", "distribution", "quantity", "median", "percentile", "notch", "stem", "violet bar", "gold bar" } },
  { id = "sp_short", t = "spread", sec = "What the shape tells you", kind = "term", title = "Short thick bar",
    body = "Sellers agree: half of the units ask nearly the same price. An offer well above the bar has a lot of stock in front of it.", tags = { "spread bars", "narrow" } },
  { id = "sp_tall", t = "spread", sec = "What the shape tells you", kind = "term", title = "Tall thick bar",
    body = "Sellers disagree: the units spread over a wide range of prices. The lowest price alone says little about this market.", tags = { "spread bars", "wide" } },
  { id = "sp_low", t = "spread", sec = "What the shape tells you", kind = "term", title = "Bar close to the line",
    body = "Plenty of stock near the lowest price. Buying the cheapest units hardly moves the price, and a new auction competes with all of it.", tags = { "spread bars", "wall", "flooded" } },
  { id = "sp_stem", t = "spread", sec = "What the shape tells you", kind = "term", title = "Long stem below the bar",
    body = "The cheap end is thinly stocked. Once those few units are sold, the lowest price can jump up to the bar.", tags = { "spread bars", "thin", "buyout" } },
  { id = "sp_notch", t = "spread", sec = "What the shape tells you", kind = "term", title = "Notch low in the bar",
    body = "Within the middle half the units crowd at the cheaper end; a notch near the top means they crowd at the more expensive end.", tags = { "spread bars", "median", "50%" } },
  { id = "sp_color", t = "spread", sec = "What the shape tells you", kind = "term", title = "Gold and violet",
    body = "Gold units ask less than Fair of that day, violet ones more. Fair is built from each day's lowest price, so a mostly violet bar is normal; a mostly gold one means that much of the supply is cheap.", tags = { "spread bars", "colors", "purple" } },
  { id = "sp_month", t = "spread", sec = "A month of bars", demo = "month", title = "What a full month shows",
    body = "The price line follows the cheapest unit. The bars show what stands behind it, and side by side they show a change coming. "
      .. HI .. "1|r Calm: short bars that hardly move, stock and price in balance. "
      .. HI .. "2|r Flooded: more units come in, the bars sink with the line and stay close to it. The low price rests on a lot of stock. "
      .. HI .. "3|r Thin floor: the line still looks cheap, but the bars have climbed away from it. Only a few cheap units are left. "
      .. HI .. "4|r The line follows: they are sold, and the lowest price moves up to where the bars already were. "
      .. "Real markets are less tidy, and a thin floor can also fill up again. Hover a day for its numbers.",
    go = { { "Timeframes", "@ranges" } }, tags = { "spread bars", "month", "1m", "trend", "price jump", "supply", "history" } },
  { id = "sp_limits", t = "spread", sec = "Good to know", title = "Offers, not sales",
    body = "The bars show what sellers ask, not what buyers pay. Whether an auction will sell at a price is the job of the sell odds.",
    go = { { "Sell odds", "@odds" } }, tags = { "spread bars", "demand", "sold" } },
  { id = "sp_record", t = "spread", sec = "Good to know", title = "Switch it on and fill it up",
    body = spreadDaysText, go = { { "Price spread setting", openSetting("chartSpread") }, { "Auto-scan setting", openSetting("autoScan") } },
    tags = { "spread bars", "no bars", "missing bars", "90 days", "record", "enable spread", "full scan" } },

  -- Selling -------------------------------------------------------------------
  { id = "odds", t = "selling", sec = "Will it sell?", demo = "odds", title = "Sell odds \226\128\148 will ONE auction sell?",
    body = ODDS_TEXT, go = { { "Fair", "@fair" }, { "Sell speed", "@speed" } },
    tags = { "sell odds", "odds", "chance", "probability", "sell chance", "will it sell", "percent", "curve" } },
  { id = "speed", t = "selling", sec = "Will it sell?", demo = "speed", title = "Sell speed and liquidity",
    body = "Fast, Steady, Slow or Illiquid comes from the quantity the market lists on average: 300 or more, 100 or more, 20 or more, fewer. For items you trade, ~N/day adds how many you sold per day over the last 14 days. Most auctions that come back were not too expensive \226\128\148 too many were posted: list no more than the market takes in a day.",
    tags = { "liquidity", "sell speed", "fast", "steady", "slow", "illiquid", "per day", "volume", "demand" } },
  { id = "quick", t = "selling", sec = "Will it sell?", title = "Quick-sell",
    body = "2% under the lower of Current and Fair: sells faster than at Fair, at the cost of some margin. For when you want gold now.",
    tags = { "quick sell", "fast sale", "dump", "sell now", "undercut" } },
  { id = "sellthrough", t = "selling", sec = "Your own record", title = "Sell-through",
    body = "sold / (sold + returned) of your own auctions over the last 60 days, read from your AH mail. It is the measured share of what you posted that actually sold. Trades > By Item lists it per item, Top crafts in the Crafting tab next to the profit of each craft; click the column header there to sort by it.",
    tags = { "sell-through", "sell through", "success rate", "sold", "returned", "expired" } },
  { id = "rating", t = "selling", sec = "Your own record", demo = "rating", title = "Sell rating",
    body = "After at least 3 finished auctions in 60 days an item is rated: Underpriced (85% or more sold \226\128\148 you could ask more), Well priced, or Overpriced (under 34% sold \226\128\148 listed too high).",
    tags = { "rating", "underpriced", "well priced", "overpriced", "sellability" } },
  { id = "ahbook", t = "selling", sec = "At the auction house", demo = "book", title = "Offer book at the AH",
    body = bookText,
    go = { { "Offer book setting", openSetting("ahBook") } }, tags = { "dock", "ladder", "depth", "supply", "listings", "auction window" } },
  { id = "ahchart", t = "selling", sec = "At the auction house", title = "Price chart at the AH",
    body = "Next to the offer book the picked item's price chart docks to the AH window, drawn like the big chart on a timeframe of its own (1W until you pick another; the big charts keep theirs). Its title opens the full chart. The Chart and Book buttons in the two headers switch either dock on or off for good; the X hides one until your next visit. Both docks open with the item they showed last, unless you switch that off. They never cover a game window that is open right of the auction house, such as your professions or your character: they make way and come back when it closes.",
    go = { { "Price chart setting", openSetting("ahChart") }, { "Timeframe", openSetting("ahChartRange") },
      { "Open with the last item", openSetting("ahLast") } },
    tags = { "dock", "chart", "price chart", "graph", "history", "timeframe", "auction window" } },
  { id = "selldock", t = "selling", sec = "At the auction house", title = "Sell helper",
    body = "Under the sell tab: your bag items with price data, best sale first. Click one, or drag it into any post slot.",
    go = { { "Sell helper setting", openSetting("sellDock") } }, tags = { "what to sell", "bags", "posting", "sell tab", "post" } },
  { id = "dockmove", t = "selling", sec = "At the auction house", title = "Move the docked helpers",
    body = "Offer book, price chart and sell helper dock to the AH window. " .. LQ .. "Move the docked helpers" .. RQ .. " in Settings > Auction house unlocks them: drag one to a place of its own, pull its bottom right corner for another size, then switch the option off to lock it there. A moved helper stays where you put it, also when another addon stands beside the auction house. Reset on that setting docks all three again.",
    go = { { "Move the docked helpers", openSetting("ahDockMove") } },
    tags = { "move", "unlock", "lock", "drag", "resize", "floating", "undock", "overlap", "covers", "other addon", "dock", "position" } },
  { id = "pricecard", t = "selling", sec = "At the auction house", title = "Price check in chat",
    body = "With click shortcuts on, Alt-click any item \226\128\148 in your bags, a chat link, the AH list or a row in Midas \226\128\148 to post its price card to chat: Current, Fair, the 7-day floor and the 60-day low. A whisper goes back to the same person. Settings > Interface moves it to another key or the right mouse button.",
    cmd = "/midas keys", go = { { "Click shortcuts", openSetting("shortcuts") } },
    tags = { "price check", "pc", "alt click", "post to chat", "chat", "link price", "guild asks" } },

  -- The tabs ------------------------------------------------------------------
  { id = "tab_start", t = "tabs", sec = "The window", title = "Start",
    body = "The command center: net worth and why it moved, your trading week, the watchlist map and the next moves \226\128\148 alerts that fired, listings a newer scan undercuts, sell and buy ideas. Hover a card title for how it is made; Dashboard || Classic switches to the earlier layout.",
    go = { { "Open Start", openTab("Start") } }, tags = { "dashboard", "home", "overview", "classic", "next moves", "watchlist map" } },
  { id = "tab_watch", t = "tabs", sec = "The window", title = "Watchlist",
    body = "Your account-wide shortlist as a ranked table. Type in the search box to find and add items, right-click a row for the item menu (it removes the item too), hover for the preview chart, click for the full chart. " .. LQ .. "Neutral AH" .. RQ .. " above the table shows the prices of your scans at a neutral auction house beside your own; click its " .. LQ .. "vs yours" .. RQ .. " header to sort by the gap between them. " .. LQ .. "+ group" .. RQ .. " adds a section; drag a row onto a group. Drag a group chip or header onto another group to reorder; right-click it to rename, move, sort A\226\128\147Z or delete.",
    go = { { "Open Watchlist", openTab("Watchlist") } }, tags = { "watch", "add item", "remove item", "groups", "favorites", "neutral", "booty bay", "gadgetzan", "everlook", "reorder groups", "sort groups", "delete group" } },
  { id = "tab_nw", t = "tabs", sec = "The window", title = "Net Worth",
    body = "Gold, items and active auctions of all your characters on this realm and faction, one snapshot a day. Hover any value for what is behind it; a click on a day in the chart opens it. " .. LQ .. "all items" .. RQ .. " lists what every character holds, by character, bags, bank or mail; " .. LQ .. "what moved?" .. RQ .. " splits a change into market, quantity and gold, item by item.",
    go = { { "Open Net Worth", openTab("Net Worth") }, { "How things count", "@q_nwcount" } }, tags = { "wealth", "gold", "total", "assets", "characters", "alts", "what moved", "all items", "bank", "bags", "mail", "inventory", "holdings", "who has" } },
  { id = "tab_trades", t = "tabs", sec = "The window", title = "Trades",
    body = "Your realized trading from the AH mail, vendor buys and the trade window. History lists every sale, return and purchase; By Item adds sell-through, margin and a rating per item \226\128\148 click a row for its transactions. Margin compares a sale with what exactly those units cost you, for crafted items the materials you bought: hover a sale to see the purchases behind it, the oldest units first. ~ marks a partly estimated cost. NET P/L at the top also subtracts goods you have not sold yet; the line under it is the margin of everything you sold. AH names the auction house of each trade (Faction or Neutral), AH Fee what it kept: the cut of a sale, or the deposit lost with an auction that came back. " .. LQ .. "All entries" .. RQ .. " beside the search hides cancelled or returned auctions in both views; the totals stay the same.",
    go = { { "Open Trades", openTab("Trades") } }, tags = { "hide", "filter", "cancelled", "expired", "history", "profit", "sales", "by item", "p/l", "fees", "deposit", "neutral", "returned", "margin", "materials", "mats", "crafted", "cost", "lots" } },
  { id = "tab_ledger", t = "tabs", sec = "The window", title = "Ledger", badge = "BETA", needs = "Ledger",
    body = "Every gold and item flow since install as one diagram: where your wealth came from, what turned into gold and where it went. Hover a band for its amount, click it to list its items. The timeframe at the top right sets the period, for the big charts too.",
    go = { { "Open Ledger", openTab("Ledger") }, { "Recording switch", openSetting("ledger") } },
    tags = { "sankey", "gold flow", "income", "spending", "repairs", "where did my gold go" } },
  { id = "tab_charts", t = "tabs", sec = "The window", title = "Charts",
    body = "The full price history of one item with Fair, Floor MA, your trades and alerts. Offer book, split view and the heat map (beta) sit next to the chart, ticks at the top right of the window show or hide its lines; the chips next to the name open the item's other pages.",
    go = { { "Open Charts", openTab("Charts") } }, tags = { "chart", "graph", "price history", "split", "item search" } },
  { id = "tab_craft", t = "tabs", sec = "The window", title = "Crafting", badge = "BETA", needs = "Crafting",
    body = "Every recipe as a tree, priced now and at Fair, with make or buy for each material and what the item is used in. Top crafts ranks the most profitable crafts, its Sells and Sell-through columns show whether you get them sold, and the search box filters that list by name, with other matches such as materials below it; recipe payoff says when a recipe item has paid for itself. At the auction house, the search click on a card or a row searches the item and a click on the TOTAL row the materials you buy - with Auctionator with the amounts you need and all at once, without it one material per click. Columns next to Tree / Table adds what is in your bags and bank and a Craft button that makes a step from your bags, never more than the number in the footer box asks for; Top crafts has the same button under its Columns.",
    go = { { "Open Crafting", openTab("Crafting") }, { "Crafting switch", openSetting("crafting") } },
    tags = { "craft", "profession", "recipe", "tree", "make or buy", "profit", "disenchant", "payoff", "shopping list", "materials", "search all", "craft button", "prep", "bags" } },
  { id = "tab_settings", t = "tabs", sec = "The window", title = "Settings",
    body = "Every option in eight groups, each with its explanation under it. The search finds an option by the words people use for it; Changed lists what differs from a fresh install.",
    cmd = "/midas set <word>", go = { { "Open Settings", openTab("Settings") } }, tags = { "options", "config", "preferences" } },
  { id = "tab_arrange", t = "tabs", sec = "The window", title = "Arrange tabs",
    body = "Right-click a tab or More and pick Arrange tabs, or type /midas tabs: drag a tab to its new place in the bar, onto More or onto Hidden, then press Done. Settings and Help stay at the end. A hidden tab still opens from a link, a command or the Back pill. Settings > Interface lists every tab with Bar, More or Off, resets the order and picks the tab the window opens on.",
    cmd = "/midas tabs", go = { { "Tab order", openSetting("tabLayout") } },
    tags = { "reorder tabs", "move tab", "hide tab", "tab order", "more menu", "customize", "layout", "drag tabs", "start tab" } },
  { id = "tile_arrange", t = "tabs", sec = "The window", title = "Arrange the Start page",
    body = "Right-click a card title on Start and pick Arrange tiles, or type /midas tiles: drag a tile to its new place, pick its size in its title row (S, M or L; 2x2 and 2x3 are two rows high, for tiles that show more with more room), or drop it onto the tray at the bottom to take it off the page; press Done when it fits. More tiles wait in the tray: the last chart you opened, your best crafts, the ledger of the last seven days, tips, quick settings, Live Snipe and Shopping Lists. Other modules may bring a tile of their own. Settings > Interface lists every tile with its size and a switch and puts the page of a fresh install back.",
    cmd = "/midas tiles", go = { { "Start tiles", openSetting("homeTiles") }, { "Open Start", openTab("Start") } },
    tags = { "start page", "dashboard", "tiles", "cards", "card width", "tile size", "2x2", "two rows", "hide card", "move card", "home", "widgets", "customize", "layout" } },

  -- Item pages ----------------------------------------------------------------
  { id = "p_chart", t = "items", sec = "One item, six pages", title = "Chart", body = dest("chart"),
    tags = { "price history", "graph" } },
  { id = "p_tree", t = "items", sec = "One item, six pages", title = "Craft tree", badge = "BETA", needs = "Crafting", body = dest("tree"),
    tags = { "crafting", "materials", "recipe" } },
  { id = "p_book", t = "items", sec = "One item, six pages", title = "Offer book", body = "Every price the item is listed at, cheapest first, with the supply up to each price: from your newest full scan, or on WoW Forever from the auction house list you opened since.",
    tags = { "depth", "ladder", "supply", "listings", "wall" } },
  { id = "p_heat", t = "items", sec = "One item, six pages", demo = "heat", title = "Heat map", badge = "BETA", go = { { "Charts tab", openTab("Charts") } },
    body = "The last 7 days in windows of three hours, from your own scans and the server prices. Each cell shows the lowest price of its window against Fair; without a Fair of its own the item is measured against the median of the week. The bottom row averages the week and marks the best time to buy and to sell, once a time was scanned on at least three days. " .. LQ .. "Units listed" .. RQ .. " shows how much was on offer instead. The day-trade pattern beside it is what buying low and selling high would have left after the 5% cut: a look back, not a forecast.",
    tags = { "time of day", "best time", "when to buy", "when to sell", "hours" } },
  { id = "p_trades", t = "items", sec = "One item, six pages", title = "Your trades", body = dest("trades"),
    tags = { "sales", "purchases", "history" } },
  { id = "p_stock", t = "items", sec = "One item, six pages", title = "Your stock", body = dest("holding"),
    tags = { "holding", "inventory", "owned", "bags", "bank" } },
  { id = "chips", t = "items", sec = "Getting there", title = "Chips next to the name",
    body = "On the Charts tab, in the offer book, in the stock view of Net Worth and in the side column of Crafting; short chips on the previews of the Watchlist and Trades tabs. A chip only shows when its page has something; the craft tree chip previews the tree on hover.",
    tags = { "links", "buttons", "pills" } },
  { id = "menu", t = "items", sec = "Getting there", title = "Right-click any item",
    body = "Opens the item menu with all its pages, plus watch or unwatch, post its price to chat and \226\128\148 at the AH \226\128\148 search it.",
    tags = { "item menu", "context menu", "right click", "options" } },
  { id = "back", t = "items", sec = "Getting there", title = "\226\128\185 Back",
    body = "After a jump to another tab, the Back pill in the window header returns to exactly where you came from: the drill-down, the search, the item. Picking a tab yourself or closing the window ends the trail.",
    tags = { "back", "return", "previous", "go back", "navigation" } },
  { id = "tooltip", t = "items", sec = "Getting there", demo = "tip", title = "Item tooltips",
    body = "In bags, bank, mail, chat links, at the AH and in the Midas window: the signal, Current and Fair with its odds, sell speed, AH supply, the sell odds at the current price and what you paid: your average and the price of your last purchase. Settings > Tooltips > You paid shows leaves just one of them. In the Midas window the small price chart shows on the Start tab only.",
    go = { { "Tooltip setting", openSetting("tooltipMode") }, { "You paid shows", openSetting("tipPaidKind") } },
    tags = { "tooltip", "hover", "mouseover", "item info", "you paid", "last paid", "last bought", "last price" } },

  -- Scans & data --------------------------------------------------------------
  { id = "d_full", t = "data", sec = "Your scans", title = "Full scan",
    body = "Open the AH and click Midas Scan \226\128\148 or Scan AH in the window, Shift + right-click on the minimap coin, /midas scan. The server allows one roughly every 15 minutes; that is a game limit, not the addon. Every scan is kept.",
    cmd = "/midas scan", go = { { "Auto-scan", openSetting("autoScan") }, { "Scan button", openSetting("scanBtn") } },
    tags = { "scan", "getall", "cooldown", "15 minutes", "throttle", "scan button" } },
  { id = "d_price", t = "data", sec = "Your scans", title = "Price scan and quick scan", badge = "WOW FOREVER",
    body = "When the full scan takes longer than 45 seconds or hits the cooldown, Midas reads every price from a search instead and stores it like a full scan; only the offer book waits for the next full scan. If that cannot run either, a quick scan prices your own items: auctions, alerts, watchlist and stock, up to 200. The Quick Scan button next to Scan AH prices only the items of the tab you are on, any time the AH is open: the watchlist rows on view, the crafts on screen with their materials, what you hold, your traded items or your own items on Start; on the Charts tab it reads " .. LQ .. "Refresh item" .. RQ .. " and prices that one item.",
    cmd = "/midas quick", tags = { "quick scan", "price scan", "fast scan", "slow scan", "forever", "modern", "watchlist scan", "refresh item", "refresh price", "update price", "crafting scan" } },
  { id = "d_between", t = "data", sec = "Your scans", title = "Between two scans",
    body = "Every search in the AH window \226\128\148 and every price Auctionator records \226\128\148 updates the item's Current, tooltip and alerts right away. The history and the sync stay scan-based; the next full scan replaces these prices.",
    tags = { "live price", "search", "update", "auctionator" } },
  { id = "d_import", t = "data", sec = "Your scans", title = "Auctionator and aux",
    body = "Midas imports their price history at login (Auctionator up to 21 days), so a new install starts with filled tabs, and what they record later follows at every login. Your own scans always win.",
    cmd = "/midas import", go = { { "Price imports", openSetting("imports") } },
    tags = { "auctionator", "aux", "import", "other addons", "tsm" } },
  { id = "d_other", t = "data", sec = "Your scans", title = "Scans of other addons", badge = "WOW FOREVER",
    body = "A full scan or price scan that another addon runs at the auction house is stored like a Midas scan.",
    tags = { "other addon", "capture", "auctionator scan" } },
  { id = "d_sync", t = "data", sec = "Shared with others", title = "Guild sync",
    body = "After each scan Midas sends what it changed to your guild and group; guildmates fill each other's gaps of the last 60 days. Everything travels in hidden addon messages: nobody sees anything in chat, and the chat throttle is never hit.",
    cmd = "/midas syncstatus", go = { { "Sync setting", openSetting("sync") } },
    tags = { "sync", "share", "guild", "community", "guildmates", "invisible" } },
  { id = "d_near", t = "data", sec = "Shared with others", title = "Nearby Midas users",
    body = "On Classic Era, Midas users at the AH also swap small data manifests across guilds \226\128\148 that is how data crosses guild lines; full scan data stays on the guild channel. WoW Forever blocks this layer, so sync runs over guild and group there.",
    cmd = "/midas vicinity say||yell||off", go = { { "Nearby setting", openSetting("vicinity") } },
    tags = { "vicinity", "say", "yell", "cross guild", "nearby", "other guilds" } },
  { id = "d_server", t = "data", sec = "Shared with others", title = "Server prices",
    body = "The free Midas Companion app downloads the daily prices of your markets from midasmarket.app; Midas reads them as the source Midas Server, and your own scans always win. The app fetches them every 30 minutes; Midas reads them at login or /reload. With them come the prices every scanner saw over the last 7 days, shown on 1D and 1W.",
    cmd = "/midas prices on||off||status", go = { { "Server prices", openSetting("dlPrices") }, { "Companion app", openSetting("companion") } },
    tags = { "midasmarket", "website", "companion", "uplink", "download", "server", "datalink" } },
  { id = "d_share", t = "data", sec = "Shared with others", title = "Share my scans",
    body = "Off by default. Switched on, the app uploads your scans \226\128\148 a full scan with its offer book, on WoW Forever a price scan with its prices \226\128\148 and once the prices of your last 90 days, with realm, faction and game version. Never your characters, guild, gold or bags.",
    cmd = "/midas datalink on||off||status", go = { { "Share setting", openSetting("dlShare") }, { "What leaves your PC", openSetting("privacy") } },
    tags = { "privacy", "upload", "data", "share", "datalink", "what is sent" } },
  { id = "d_archive", t = "data", sec = "Your archive", title = "Your price history",
    body = "Prices are kept per realm and faction; your scans at neutral auction houses stay apart. Recent prices stand per day, after about four months one per week, after a year one per four weeks; Older prices in Settings keeps every day instead. Imported prices of gear variants go after 30 days unless you watch them. /midas status shows items, days and the last scan. Keep history (two years unless you pick less) and Keep prices you did not scan (server prices, Auctionator, aux) set how long prices stay, and Archive cleanup tidies up now.",
    cmd = "/midas status", go = { { "Keep history", openSetting("keepDays") }, { "Older prices", openSetting("thinOld") }, { "Prices you did not scan", openSetting("keepImported") },
      { "Archive cleanup", openSetting("prune") } },
    tags = { "archive", "history", "storage", "savedvariables", "neutral", "prune", "keep history", "memory", "database size",
      "companion", "server prices" } },
  { id = "d_realm", t = "data", sec = "Your archive", title = "Realms and renames",
    body = "WoW Forever no longer tells addons the realm, so Midas keeps the realm of each character itself; /midas market shows the one in use. After a realm rename, /midas realmmerge <old name> moves the old history over.",
    cmd = "/midas realms", go = { { "Stored realms", openSetting("realms") } },
    tags = { "realm", "rename", "merge", "faction", "market", "transfer" } },

  -- Commands & keys -------------------------------------------------------------
  { id = "k_left", t = "cmds", sec = "Clicks", kind = "key", title = "Minimap coin, left-click",
    body = "opens or closes the window; hovering it lists the best sells from your holdings." },
  { id = "k_right", t = "cmds", sec = "Clicks", kind = "key", title = "Minimap coin, right-click",
    body = "opens the gold timer: gold and loot value per hour from that moment on.", tags = { "gold timer", "gph", "gold per hour" } },
  { id = "k_shift", t = "cmds", sec = "Clicks", kind = "key", title = "Minimap coin, Shift + right",
    body = "runs a full scan at the auction house." },
  { id = "k_drag", t = "cmds", sec = "Clicks", kind = "key", title = "Minimap coin, drag",
    body = "moves the button along the minimap's edge, round or square; Settings > Interface hides it.",
    tags = { "square minimap", "square map" } },
  { id = "k_menu", t = "cmds", sec = "Clicks", kind = "key", title = "Right-click an item",
    body = "the item menu: chart, craft tree, offer book, heat map, your trades, your stock, watch, post price. A click shortcut on the right button goes first." },
  { id = "k_alt", t = "cmds", sec = "Clicks", kind = "key", title = "Alt-click an item",
    body = "posts its price card to chat (click shortcuts on) \226\128\148 from Midas, your bags, chat links and the AH list. Settings > Interface sets another key or the right mouse button.",
    tags = { "price check", "right click" } },
  { id = "k_shiftc", t = "cmds", sec = "Clicks", kind = "key", title = "Shift-click an item",
    body = "opens its chart in Midas from your bags, a chat link or the AH list; on a row in Midas it searches the AH, or opens the chart (click shortcuts on). Settings > Interface sets another key or the right mouse button, for example Alt-right.",
    tags = { "open chart", "right click", "alt right click", "ctrl right click" } },
  { id = "k_esc", t = "cmds", sec = "Clicks", kind = "key", title = "Esc", body = "closes the window." },

  { id = "c_toggle", t = "cmds", sec = "Window and help", kind = "cmd", title = "/midas", body = "opens or closes the window." },
  { id = "c_help", t = "cmds", sec = "Window and help", kind = "cmd", title = "/midas help", body = "lists the commands in chat." },
  { id = "c_helpq", t = "cmds", sec = "Window and help", kind = "cmd", title = "/midas help <word>", ins = "/midas help ",
    body = "opens this tab with a search." },
  { id = "c_set", t = "cmds", sec = "Window and help", kind = "cmd", title = "/midas set <word>", ins = "/midas set ",
    body = "opens Settings with a search." },
  { id = "c_tabs", t = "cmds", sec = "Window and help", kind = "cmd", title = "/midas tabs",
    body = "unlocks the tab bar to arrange the tabs; " .. LQ .. "tabs reset" .. RQ .. " puts them back." },
  { id = "c_tiles", t = "cmds", sec = "Window and help", kind = "cmd", title = "/midas tiles",
    body = "unlocks the tiles of the Start page to arrange them; " .. LQ .. "tiles reset" .. RQ .. " puts the page back." },
  { id = "c_news", t = "cmds", sec = "Window and help", kind = "cmd", title = "/midas news", body = "shows the release notes again." },
  { id = "c_discord", t = "cmds", sec = "Window and help", kind = "cmd", title = "/midas discord", body = "the invite link to the Midas Discord." },
  { id = "c_scan", t = "cmds", sec = "Scanning", kind = "cmd", title = "/midas scan", body = "full scan now (the auction house must be open)." },
  { id = "c_auto", t = "cmds", sec = "Scanning", kind = "cmd", title = "/midas auto", body = "auto-scan when the AH opens, on or off." },
  { id = "c_quick", t = "cmds", sec = "Scanning", kind = "cmd", title = "/midas quick", body = "price scan and quick scan during the cooldown, on or off (WoW Forever)." },
  { id = "c_scanbtn", t = "cmds", sec = "Scanning", kind = "cmd", title = "/midas scanbtn on||off||move||lock||reset", ins = "/midas scanbtn ",
    body = "the Midas Scan button at the AH: show or hide it, unlock it for dragging, lock it or put it back in its corner; alone it tells its state. Works without the window too." },
  { id = "c_import", t = "cmds", sec = "Scanning", kind = "cmd", title = "/midas import", body = "checks the Auctionator and aux price databases again." },
  { id = "c_status", t = "cmds", sec = "Scanning", kind = "cmd", title = "/midas status", body = "archive status: items, days, last scan." },
  { id = "c_sells", t = "cmds", sec = "Reports and tools", kind = "cmd", title = "/midas sells", body = "top sell tips from your bags, bank and mail." },
  { id = "c_worth", t = "cmds", sec = "Reports and tools", kind = "cmd", title = "/midas worth", body = "net worth per character; also stores today's snapshot." },
  { id = "c_trades", t = "cmds", sec = "Reports and tools", kind = "cmd", title = "/midas trades", body = "trade summary of the last 60 days." },
  { id = "c_ledger", t = "cmds", sec = "Reports and tools", kind = "cmd", title = "/midas ledger", body = "(beta) gold in and out; add recent, check or debug." },
  { id = "c_timer", t = "cmds", sec = "Reports and tools", kind = "cmd", title = "/midas timer", body = "the gold timer; add start, pause, reset or report." },
  { id = "c_alerts", t = "cmds", sec = "Reports and tools", kind = "cmd", title = "/midas alerts", body = "lists your price alerts." },
  { id = "c_tree", t = "cmds", sec = "Reports and tools", kind = "cmd", title = "/midas tree <item>", ins = "/midas tree ", needs = "Crafting",
    body = "(beta) the crafting tree of an item: name, id or shift-clicked link." },
  { id = "c_lines", t = "cmds", sec = "Reports and tools", kind = "cmd", title = "/midas lines", body = "chart lines smooth (default) or crisp." },
  { id = "c_keys", t = "cmds", sec = "Reports and tools", kind = "cmd", title = "/midas keys", body = "the click shortcuts; " .. LQ .. "keys post alt" .. RQ .. ", " .. LQ .. "keys search alt right" .. RQ .. " or " .. LQ .. "keys search off" .. RQ .. " rebinds one." },
  { id = "c_api", t = "cmds", sec = "Reports and tools", kind = "cmd", title = "/midas api", body = "status of the public API for other addons." },
  { id = "c_modules", t = "cmds", sec = "Reports and tools", kind = "cmd", title = "/midas modules",
    body = "the modules Midas has loaded, with their errors; " .. LQ .. "modules reset <id>" .. RQ .. " starts a stopped one again." },
  { id = "c_share", t = "cmds", sec = "Data sharing", kind = "cmd", title = "/midas share on||off", ins = "/midas share ", body = "guild sync on or off." },
  { id = "c_trust", t = "cmds", sec = "Data sharing", kind = "cmd", title = "/midas trust", body = "accept synced data from everyone or from your guild only." },
  { id = "c_vic", t = "cmds", sec = "Data sharing", kind = "cmd", title = "/midas vicinity say||yell||off", ins = "/midas vicinity ",
    body = "sync with nearby Midas users at the AH (Classic Era)." },
  { id = "c_sync", t = "cmds", sec = "Data sharing", kind = "cmd", title = "/midas sync", body = "starts a sync round now." },
  { id = "c_syncst", t = "cmds", sec = "Data sharing", kind = "cmd", title = "/midas syncstatus", body = "sync state in chat: trust, peers, rows in and out." },
  { id = "c_dl", t = "cmds", sec = "Data sharing", kind = "cmd", title = "/midas datalink on||off||status||now||clear", ins = "/midas datalink ",
    body = "share your scans with midasmarket.app (off by default); " .. LQ .. "now" .. RQ .. " queues the last scan again, " .. LQ .. "clear" .. RQ .. " empties the queue." },
  { id = "c_prices", t = "cmds", sec = "Data sharing", kind = "cmd", title = "/midas prices on||off||status", ins = "/midas prices ",
    body = "server prices from the companion app (on by default)." },
  { id = "c_hist", t = "cmds", sec = "Data sharing", kind = "cmd", title = "/midas history", body = "state of the one-time upload of your price history." },
  { id = "c_realms", t = "cmds", sec = "Archive and diagnostics", kind = "cmd", title = "/midas realms", body = "every stored market (realm and faction)." },
  { id = "c_merge", t = "cmds", sec = "Archive and diagnostics", kind = "cmd", title = "/midas realmmerge <old name>", ins = "/midas realmmerge ",
    body = "moves a renamed realm's history into the current one." },
  { id = "c_prune", t = "cmds", sec = "Archive and diagnostics", kind = "cmd", title = "/midas prune", body = "runs the archive clean-up now, by the times set in Settings > Advanced > Archive." },
  { id = "c_vendor", t = "cmds", sec = "Archive and diagnostics", kind = "cmd", title = "/midas vendor", body = "how many vendor-sold items Midas knows (left out of the picks)." },
  { id = "c_perf", t = "cmds", sec = "Archive and diagnostics", kind = "cmd", title = "/midas perf", body = "measures for 15 seconds what Midas does in the background: the market analysis (every item or only the changed ones) and what asked for it." },
  { id = "c_market", t = "cmds", sec = "Archive and diagnostics", kind = "cmd", title = "/midas market", body = "the detected market: realm, faction, ruleset." },
  { id = "c_probe", t = "cmds", sec = "Archive and diagnostics", kind = "cmd", title = "/midas commprobe", body = "sync transport test: pings guild and nearby players." },

  -- Questions -------------------------------------------------------------------
  { id = "q_routine", t = "faq", sec = "Getting started", title = "What do I do each day?",
    body = "Scan once or twice, better at different times of the day. Look at the next moves on Start and the green rows of your Watchlist. Before you buy, open the item: is the price low because a few units are cheap, or because the market is flooded? The offer book and the spread bars show it. List what sells at about Fair, no more than the market takes in a day, and open your mail: the Trades tab tells what it earned.",
    go = { { "Open Start", openTab("Start") }, { "Spread bars", "@sp_bar" }, { "Sell speed", "@speed" } },
    tags = { "beginner", "routine", "how to make gold", "workflow", "new to", "strategy", "where do i start", "flipping" } },
  { id = "q_forecast", t = "faq", sec = "Getting started", title = "Does Midas predict prices?",
    body = "No. It shows what your market did and what is on offer now. Fair, sell odds and the heat map look back on real scans and sales; a patch, a raid night or one big seller can change a price the next day.",
    tags = { "prediction", "predict", "forecast", "future", "will it rise", "invest", "when to sell" } },
  { id = "q_automation", t = "faq", sec = "Getting started", title = "Does Midas buy or post by itself?",
    body = "No. The game asks for a click or a key press for every purchase and every auction, and Midas keeps to that: Live Snipe finds the offer and prepares the next step, you press the button.",
    tags = { "bot", "automatic", "auto buy", "auto post", "ban", "allowed", "tos", "sniper" } },
  { id = "q_modules", t = "faq", sec = "Getting started", title = "Where are Live Snipe, Shopping Lists and the Market map?",
    body = "They come with Midas and have a tab of their own; a tab you hid opens from More or Settings > Interface. Live Snipe is for WoW Forever only and stays off until you switch it on in Settings > Live Snipe. Their help stands under " .. LQ .. "The tabs" .. RQ .. ".",
    cmd = "/midas modules", tags = { "live snipe", "sniper", "snipe", "shopping list", "shopping lists", "market map", "modules", "missing tab", "disenchant deals" } },

  { id = "q_addons", t = "faq", sec = "With other addons", title = "Do I still need Auctionator or TSM?",
    body = "Not for prices, charts and offer book: Midas scans by itself. It does not replace the buying and posting windows of other addons, and it runs beside them. With Auctionator, Crafting hands over a shopping list with the amounts you need.",
    go = { { "Imports", "@d_import" } }, tags = { "auctionator", "tsm", "tradeskillmaster", "aux", "replace", "together", "compatible", "conflict" } },
  { id = "q_whoscans", t = "faq", sec = "With other addons", title = "Which addon should scan?",
    body = function()
      if M.MODERN_AH then
        return "Either one: a scan another addon runs is stored like a Midas scan, and after its own full scan Midas also reads the price list, so addons that keep prices from it get them too. Only a full scan brings the offer book. Switch auto-scan on in one addon only: the 15 minutes count per account, whoever asks."
      end
      return "Midas, for the full picture: here a full scan belongs to the addon that started it, and only a Midas scan brings the offer book. Prices Auctionator records still update Current, and its daily prices join your history at the next login. Switch auto-scan on in one addon only: the 15 minutes count per account, whoever asks."
    end,
    go = { { "Auto-scan setting", openSetting("autoScan") } },
    tags = { "auctionator scan", "both scan", "double scan", "cooldown", "other addon", "who scans", "share scan" } },
  { id = "q_tsm", t = "faq", sec = "With other addons", title = "Can Midas show TSM values?",
    body = "Yes, in the tooltip: with TradeSkillMaster installed, Settings > Tooltips offers TSM values. Midas reads them while the tooltip shows and never stores, shares or uploads them, so they do not reach the charts or Fair. The other way round, TSM can use Midas prices as sources.",
    go = { { "Tooltip settings", openSetting("tooltipMode") }, { "Prices for TSM", "@api" } },
    tags = { "tsm", "tradeskillmaster", "market value", "region", "sale rate", "dbmarket", "import tsm" } },

  { id = "q_nwcount", t = "faq", sec = "Net Worth", demo = "worth", title = "What counts in Net Worth, and at what price?",
    body = worthText, go = { { "Open Net Worth", openTab("Net Worth") } },
    tags = { "net worth", "value", "valuation", "auctions", "vendor", "soulbound", "discount", "too low", "too high", "how is it calculated" } },
  { id = "q_nwdel", t = "faq", sec = "Net Worth", title = "How do I delete my Net Worth history?",
    body = "Click a day in the Net Worth chart and press Delete. " .. LQ .. "This day" .. RQ .. " removes only that day, " .. LQ .. "And all before" .. RQ .. " that day and every one before it; to start fresh, do that on the latest day. Characters, items and trades stay. Deleted days cannot be brought back.",
    go = { { "Open Net Worth", openTab("Net Worth") } }, tags = { "delete history", "reset", "clear", "wrong day", "beta", "start over", "remove day", "wipe" } },
  { id = "q_nwchar", t = "faq", sec = "Net Worth", title = "Can I leave a character or an item out?",
    body = "A character, yes: open it in Net Worth and press " .. LQ .. "Exclude from total" .. RQ .. " (on Hardcore " .. LQ .. "Move to graveyard" .. RQ .. "). Its items stay on view, and the same button counts it again. A single item cannot be left out, and prices cannot be typed in by hand. Characters of another realm or faction never count: every market has a total of its own.",
    go = { { "Open Net Worth", openTab("Net Worth") } }, tags = { "exclude", "hide character", "bank alt", "alt", "ignore item", "manual price", "custom price", "graveyard", "other faction" } },
  { id = "q_range", t = "faq", sec = "Net Worth", title = "Where did my history go?",
    body = "Most often the timeframe is short: 1D and 1W show only the last days, All shows everything, and the choice holds for every big chart. History is also kept per realm and faction, so a character elsewhere starts empty. After a realm rename, /midas realms lists the old market.",
    cmd = "/midas realms", go = { { "Timeframes", "@ranges" }, { "Realm renames", "@fx_realm" } },
    tags = { "history gone", "only 7 days", "only a week", "missing days", "lost", "chart empty", "timeframe" } },

  { id = "q_profit", t = "faq", sec = "Trades and crafting", title = "How much did I earn with one item?",
    body = "Trades > By Item lists sales, purchases and margin per item, and a click on the row its single transactions. Margin is what you earned on the units you sold; Net also subtracts the ones still unsold. The line under NET P/L adds up the margins of all items. For the income of a period, pick the timeframe in the Ledger and click the band " .. LQ .. "Sold on the AH" .. RQ .. ": it lists the items behind it.",
    go = { { "Open Trades", openTab("Trades") }, { "The Ledger", "@tab_ledger" } },
    tags = { "profit per item", "revenue", "income", "turnover", "per month", "total sales", "statistics" } },
  { id = "q_vendor", t = "faq", sec = "Trades and crafting", title = "What about items I sold to a vendor?",
    body = "Units you bought and sold back to a vendor bring their gold back into your net profit; the item's tooltip in Trades names it as " .. LQ .. "Sold to vendor" .. RQ .. ". Loot you sell to a vendor is no trade, only the Ledger shows it. The game's button that sells all grey items at once is not counted in Trades.",
    tags = { "vendor", "merchant", "sold back", "loss", "refund", "grey items", "junk" } },
  { id = "q_known", t = "faq", sec = "Trades and crafting", title = "Top crafts lists recipes I do not know",
    body = "Tick Known recipes in the Crafting tab, and pick your profession next to it. The tick counts for the Best crafts tile on Start too. Midas learns what a character knows when you open its profession window, so open each one once. A wrong list goes with Settings > Features > Known recipes > Forget; then open the windows again. In the tree a red card marks a recipe none of your characters on this realm and faction knows.",
    needs = "Crafting", go = { { "Open Crafting", openTab("Crafting") }, { "Forget recipes", openSetting("craftForget") } },
    tags = { "known recipes", "unknown recipe", "wrong recipes", "filter profession", "red card", "learned", "linked profession" } },

  { id = "q_groups", t = "faq", sec = "Finding your way", title = "How do I put items into a watchlist group?",
    body = "Click " .. LQ .. "+ group" .. RQ .. " next to the search box and name it, then drag a row onto the group's header or its chip above the table. Right-click the chip to rename, move, sort or delete it; the items of a deleted group stay on the list.",
    go = { { "Open Watchlist", openTab("Watchlist") } }, tags = { "group", "category", "folder", "sort items", "drag", "section" } },
  { id = "q_popups", t = "faq", sec = "Finding your way", title = "Can Midas tell me when something sells?",
    body = "Yes: Settings > Auction house > Pop-ups has one for a sold auction and one for a price below yours. Both start switched off. Drag a pop-up to where you want it, click it for the Trades tab, right-click closes it. The second one leaves out weapons and armor. Their size, opacity, font and time on screen are set in the same place.",
    go = { { "Auction sold", openSetting("popSold") }, { "Auction undercut", openSetting("popUndercut") } },
    tags = { "pop-up", "popup", "notification", "sold", "undercut", "toast", "message", "alert" } },
  { id = "q_stack", t = "faq", sec = "Finding your way", title = "Can the tooltip show the price of my stack?",
    body = "Yes, with Stack price in Settings > Tooltips: always or while you hold a key, for the stack under the mouse or for all you carry. The same page has the vendor price and what an item disenchants into.",
    go = { { "Stack price", openSetting("stackLine") }, { "Disenchant results", openSetting("deResults") } },
    tags = { "stack", "stack price", "total price", "vendor price", "disenchant", "bags" } },
  { id = "q_search", t = "faq", sec = "Finding your way", title = "The search does not find my item",
    body = "Type parts of the name in any order: " .. LQ .. "goblin fuel" .. RQ .. " finds Goblin Rocket Fuel. The list follows after a short pause in typing. An item no scan has seen yet has no prices and may be missing.",
    tags = { "search", "find item", "not found", "several words", "slow search" } },
  { id = "q_clock", t = "faq", sec = "Finding your way", title = "Can I have a 12-hour clock?",
    body = "Midas follows the clock of the game: click the time at the minimap and untick the 24-hour mode there.",
    tags = { "am", "pm", "12 hour", "24 hour", "time format", "clock", "military time" } },

  { id = "q_whisper", t = "faq", sec = "Sharing", title = "Does Midas write to other players?",
    body = "Not in any chat they can read. Prices travel to your guild and group in hidden addon messages. The one visible message is the price card, and only when you Alt-click an item yourself.",
    go = { { "Guild sync", "@d_sync" }, { "Price check", "@pricecard" } },
    tags = { "whisper", "spam", "chat", "message", "privacy", "say", "guild chat" } },
  { id = "q_serverage", t = "faq", sec = "Sharing", title = "Server prices are some hours old",
    body = "They are as new as the last scan somebody shared for your market, and they reach the game only at login or /reload: the app loads them every 30 minutes, but the game reads files when it loads. A scan of your own is always the newest. If the app does not find the game, choose the game folder by hand in its settings.",
    cmd = "/midas prices status", go = { { "Server prices", "@d_server" } },
    tags = { "server prices", "old", "outdated", "companion", "app", "not updating", "wow not found", "game folder", "uplink" } },

  -- Troubleshooting -------------------------------------------------------------
  { id = "fx_empty", t = "fix", sec = "Getting data", title = "The tabs are empty",
    body = "Midas needs prices first: open the auction house and click Midas Scan. With Auctionator or aux installed, their price history is imported at login \226\128\148 /midas import checks again.",
    cmd = "/midas import", tags = { "empty", "no data", "nothing shows", "blank", "no prices", "first start" } },
  { id = "fx_scan", t = "fix", sec = "Getting data", title = "The scan does not start",
    body = "The auction house must be open, and the server allows a full scan about every 15 minutes. On WoW Forever Midas runs the price scan meanwhile.",
    cmd = "/midas scan", go = { { "Full scan", "@d_full" } }, tags = { "cooldown", "scan not working", "scan button", "getall", "throttle", "wait" } },
  { id = "fx_old", t = "fix", sec = "Getting data", title = "A price looks old or wrong",
    body = "Current is the cheapest buyout of the newest scan; an item missing from it shows NOT LISTED with the day it was last seen. Between scans, an AH search updates the price, and the next full scan settles it.",
    go = { { "Detected market", openSetting("market") } }, tags = { "wrong price", "outdated", "old price", "stale", "incorrect" } },
  { id = "fx_spike", t = "fix", sec = "Getting data", title = "One spike squashes the chart",
    body = "When a market was bought out, a few scans can sit far above the real price. Repair a price spike (Settings, Advanced, or the item's right-click menu) shows the last 24 hours or 7 days with a red limit: what lies above it leaves the item's history, and sync, server and imports keep it out. Each repair has an Undo.",
    go = { { "Repair a price spike", openSetting("spike") } },
    tags = { "spike", "outlier", "bought out", "buyout", "chart flat", "wrong price", "delete scan", "remove point", "repair" } },
  { id = "fx_realm", t = "fix", sec = "Getting data", title = "History is gone after a realm rename",
    body = "Midas keeps every store per realm and faction. /midas realms lists them; /midas realmmerge <old name> moves the old history into the current market.",
    cmd = "/midas realms", tags = { "lost data", "missing history", "realm rename", "merge", "data gone" } },
  { id = "fx_notsell", t = "fix", sec = "Trading", title = "Auctions do not sell",
    body = "Check the sell odds and the sell speed in the tooltip. Low odds even at Fair mean oversupply: post fewer at a time rather than undercutting harder. The Trades tab shows your sell-through per item. Settings > Auction house > Auction undercut shows a small pop-up when Midas sees a price below yours.",
    go = { { "Sell odds", "@odds" }, { "Sell speed", "@speed" } },
    tags = { "not selling", "won't sell", "wont sell", "expired", "returned", "no buyers", "undercut", "pop-up", "popup", "notification" } },
  { id = "fx_missing", t = "fix", sec = "Trading", title = "A sale is missing in Trades or the Ledger",
    body = "Trades reads the AH mail while your mailbox is open and dates a sale by its mail. The Ledger counts gold when it lands in your bags, so a sale still waiting in the mailbox joins when you take it \226\128\148 the two can differ for a few days.",
    tags = { "missing sale", "not recorded", "trade log", "mail", "ledger wrong", "sale not counted" } },
  { id = "fx_nw", t = "fix", sec = "Trading", title = "Net worth looks too low or too high",
    body = "Items count at Fair (or the vendor price), active auctions at their ask times the chance they sell but never less than in your bags, soulbound items not at all. Bank, mail and auctions are read when you open them on each character.",
    go = { { "How things count", "@q_nwcount" } },
    tags = { "net worth wrong", "value", "total", "bank", "mail", "soulbound" } },
  { id = "fx_restart", t = "fix", sec = "Window and settings", title = "A tab says " .. LQ .. "Restart the game" .. RQ,
    body = "New addon files load only when the game starts. After an update that adds a file, /reload is not enough \226\128\148 restart the game once.",
    tags = { "restart", "reload", "new tab", "missing tab", "not loading", "update" } },
  { id = "fx_folders", t = "fix", sec = "Window and settings", title = "Midas shows up seven times in the addon list",
    body = "Midas comes in seven folders that belong together: Midas (scans and prices), Midas_UI (the window), Midas_Ledger, Midas_Crafting, Midas_Snipe (the Live Snipe module for WoW Forever, switched off until you switch it on), Midas_Shop (the Shopping Lists module) and Midas_Map (the Market map). Switch one off in the addon list to run without that part \226\128\148 without Midas_UI the Midas Scan button, the commands for scans and data and the price recording keep working. Restart the game after an update: /reload does not load new folders. A folder of another version stays off, and Midas says so in chat.",
    cmd = "/midas modules", tags = { "folders", "seven folders", "six folders", "five folders", "four folders", "addon list", "midas_ui", "midas_ledger", "midas_crafting", "midas_snipe", "midas_shop", "midas_map", "switch off", "disable", "no window", "another version", "install", "update" } },
  { id = "fx_keys", t = "fix", sec = "Window and settings", title = "Alt-click or Shift-click does nothing",
    body = "Click shortcuts start switched off on a new install. Turn them on in Settings > Interface, where each has its own key and mouse button, or bind one with /midas keys search alt right. Auctionator's result lists pass only Shift-left on.",
    cmd = "/midas keys", go = { { "Click shortcuts", openSetting("shortcuts") } },
    tags = { "alt click", "shift click", "shortcut", "modifier", "price check not working", "keybind", "right click", "mouse button" } },
  { id = "fx_tip", t = "fix", sec = "Window and settings", title = "The tooltip shows too much",
    body = "Settings > Tooltips: Full, Reduced (the signal and Current vs Fair), Custom or Off. Custom shows the market lines you pick: signal and price, sell speed, AH supply, sell odds, what you paid. The docked tooltip chart and the craft lines have switches of their own; the disenchant results, the stack price, the vendor price, the TSM values (with TradeSkillMaster installed) and the value of a kill on a creature's tooltip are off unless you switch them on. " .. LQ .. "Show on key" .. RQ .. " keeps the tooltip plain until you hold Shift, Ctrl or Alt over an item; " .. LQ .. "Without the key" .. RQ .. " leaves the auction house price and the vendor price on it until then.",
    go = { { "Tooltip lines", openSetting("tooltipMode") }, { "Show on key", openSetting("tooltipKey") }, { "Only the prices", openSetting("tooltipShort") } }, tags = { "only price", "vendor price", "tooltip too big", "too much text", "hide tooltip", "compact", "clutter" } },
  { id = "fx_text", t = "fix", sec = "Window and settings", title = "The text is too small or hard to read",
    body = "Settings > Interface > Text size scales the text of every Midas window from " .. pct(T.FONT_SCALE_MIN) .. " to " .. pct(T.FONT_SCALE_MAX) .. "%; the windows keep their size. " .. (T.CJK and "" or "Font, right below it, switches between Inter, the font of your game and a narrow one. ") .. "Item tooltips keep the game font. Theme, in the same place, changes the colors: High contrast for brighter small text and clear lines, Flat dark for a neutral grey.",
    go = { { "Text size", openSetting("textSize") }, { "Theme", openSetting("theme") }, not T.CJK and { "Font", openSetting("fontFace") } or nil }, tags = { "font", "typeface", "lettering", "small text", "hard to read", "bigger", "scale", "font size", "theme", "contrast", "colors", "dark mode" } },
  { id = "fx_open", t = "fix", sec = "Window and settings", title = "The window opens by itself",
    body = LQ .. "Open Midas with the auction house" .. RQ .. " in Settings > Interface; the coin button next to Midas Scan and /midas open it either way.",
    go = { { "Open with the AH", openSetting("openWithAH") } }, tags = { "auto open", "popup", "opens itself", "annoying" } },
  { id = "fx_scanbtn", t = "fix", sec = "Window and settings", title = "The Midas Scan button is in the way",
    body = "Another addon can put its own button at the same corner of the auction house. " .. LQ .. "Move the button" .. RQ .. " in Settings > Auction house unlocks the Midas button: drag it to a free spot and switch the option off again. A moved button stays in front of the auction house and the Midas window. " .. LQ .. "Midas Scan button" .. RQ .. " off hides it \226\128\148 Scan AH in the window and /midas scan still scan. In chat, /midas scanbtn with move, lock, off, on or reset does the same, also without the window.",
    cmd = "/midas scanbtn", go = { { "Move the button", openSetting("scanBtnMove") }, { "Hide the button", openSetting("scanBtn") } },
    tags = { "scan button", "overlap", "overlaps", "hidden behind", "covers", "other addon", "move button", "hide button", "unlock", "drag", "position" } },
  { id = "fx_lua", t = "fix", sec = "Errors and performance", title = "A Lua error appears",
    body = "Type /console scriptErrors 1 so the game shows the error text, then post it with your Midas version (bottom left of the window) in #bug-reports on the Discord.",
    cmd = "/console scriptErrors 1", go = { { "Discord invite", copyDiscord } },
    tags = { "lua error", "bug", "error", "crash", "script error", "broken", "report" } },
  { id = "fx_lag", t = "fix", sec = "Errors and performance", title = "The game stutters",
    body = "The performance check measures for 15 seconds what Midas does in the background and prints it to chat \226\128\148 post the result on the Discord. A large archive costs memory, slows the login and can make the game stutter or crash: Keep history and Keep prices you did not scan in Settings > Advanced > Archive keep less, and the clean-up at the next login or Archive cleanup removes the rest.",
    cmd = "/midas perf", go = { { "Performance check", openSetting("perf") }, { "Prices you did not scan", openSetting("keepImported") },
      { "Archive cleanup", openSetting("prune") } },
    tags = { "lag", "fps", "stutter", "slow", "freeze", "performance", "slow login", "memory", "crash", "database size",
      "companion", "server prices", "keep history" } },
  { id = "fx_sync", t = "fix", sec = "Errors and performance", title = "The sync shows nothing",
    body = "Sync needs other Midas users in your guild or group, on Classic Era also nearby at the AH; WoW Forever blocks the nearby layer. The sync log in Settings > Advanced shows every message.",
    cmd = "/midas syncstatus", go = { { "Sync log", openSetting("syncLog") } },
    tags = { "sync not working", "no sync", "guild", "shared", "peers", "nobody" } },

  -- Glossary --------------------------------------------------------------------
  { id = "g_disc", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Auction discount",
    body = "Net Worth counts an active auction at its ask times the chance it sells: high for liquid materials, low for slow and expensive gear. It never counts less than the same item in your bags." },
  { id = "g_avg", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Avg buy / sell", body = "your real average unit prices, from your AH mail." },
  { id = "g_base", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Base",
    body = "the trimmed, recency-weighted average of the daily cheapest prices over 14 days: Fair before the sell odds lift it." },
  { id = "g_signal", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "BUY / SELL / NEUTRAL",
    body = "the signal: Current at least 15% under Fair, at least 15% over it, or in between." },
  { id = "g_craft", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Crafted",
    body = "what the item costs to make from its materials now, and its distance to Current (Crafting, beta)." },
  { id = "g_cur", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Current", body = "the cheapest buyout in the newest scan." },
  { id = "g_fair", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Fair",
    body = "what the item really clears at: the base, lifted by up to 10% when measured sell odds show buyers pay more." },
  { id = "g_over", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Fair \194\183 oversupplied",
    body = "even at the market level one auction is unlikely to sell: post fewer, not cheaper." },
  { id = "g_floor", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Floor",
    body = "the median of the daily cheapest prices of the last 7 days; sell odds measure an ask against it." },
  { id = "g_ma", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Floor MA", body = "moving average of the daily cheapest prices over up to 20 days, over the whole history (blue line)." },
  { id = "g_timer", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Gold timer",
    body = "right-click the minimap coin: gold and loot value per hour from that moment on." },
  { id = "g_grave", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Graveyard",
    body = "Hardcore: characters taken out of net worth rest here as fallen; logging in alive on one counts it again." },
  { id = "g_liq", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Liquidity",
    body = "Fast, Steady, Slow or Illiquid, from the average quantity listed (300, 100, 20 or fewer)." },
  { id = "g_net", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Net", body = "sale proceeds after the AH cut, minus your buys." },
  { id = "g_nl", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "NOT LISTED", body = "the newest scan found no auction of the item." },
  { id = "g_book", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Offer book",
    body = "every price an item is listed at in your newest full scan, or in the auction house list you opened since, cheapest first, with the supply up to each one." },
  { id = "g_pay", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Payoff",
    body = "crafts it takes until a recipe item has paid for itself after the 5% AH cut." },
  { id = "g_quick", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Quick-sell", body = "2% under the lower of Current and Fair: sells faster, less margin." },
  { id = "g_score", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Score", body = "margin x liquidity x confidence: the opportunity ranking." },
  { id = "g_odds", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Sell odds",
    body = "the chance that ONE 48-hour auction sells at a price, learned from real sold and expired auctions." },
  { id = "g_rating", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Sell rating",
    body = "Underpriced, Well priced or Overpriced, from your sell-through of the last 60 days." },
  { id = "g_st", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Sell-through", body = "sold / (sold + returned) of your auctions over 60 days." },
  { id = "g_sells", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Sells ~N/day", body = "the units you sold per day over the last 14 days, next to the liquidity class." },
  { id = "g_unm", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "Unmatched",
    body = "the share of gold changes the Ledger could not tie to a cause, booked as Other income or Other spending." },
  { id = "g_vs", t = "gloss", sec = "A \226\128\147 Z", kind = "term", title = "vs Fair", body = "Current against Fair: green from 15% under it, red from 15% over it, grey in between." },

  -- Community -------------------------------------------------------------------
  { id = "discord", t = "community", sec = "Midas Discord", title = "The Midas Discord",
    body = "Ask in #help, report bugs in #bug-reports and suggest features in #feature-requests; new versions are announced in #announcements. WoW cannot open a browser: the link opens a box to copy it from.",
    cmd = "/midas discord", go = { { function() return M.DISCORD_URL or "Discord" end, copyDiscord } },
    tags = { "discord", "support", "contact", "help", "community", "server", "invite" } },
  { id = "bugreport", t = "community", sec = "Midas Discord", title = "A good bug report",
    body = "Your Midas version (bottom left of the window), what you did and what you expected, and the error text: /console scriptErrors 1 makes the game show it. A screenshot helps with anything you can see.",
    tags = { "bug", "report", "issue", "problem", "error" } },
  { id = "ideas", t = "community", sec = "Midas Discord", title = "Ideas and missing options",
    body = "Suggest features in #feature-requests. Searched for something here or in Settings and found nothing? Say which words you tried \226\128\148 they become search words.",
    tags = { "idea", "feature", "request", "suggestion", "wish" } },
  { id = "api", t = "community", sec = "More", title = "For other addons",
    body = "MidasAPI hands Fair, Current, Quick-sell, sell odds, price history and your trade record to other addons; TradeSkillMaster can use them as price sources (MidasMarket, MidasCurrent, MidasQuickSell).",
    cmd = "/midas api", tags = { "api", "tsm", "tradeskillmaster", "developer", "price source", "integration" } },
  { id = "version", t = "community", sec = "More", title = "Your version",
    body = function()
      return "Midas v" .. (M.version or "?") .. (M.MODERN_AH and " with the modern auction house (WoW Forever)." or " with the classic auction house.")
        .. " What's new lists the changes of every release."
    end,
    go = { { "What's new", showNews } }, tags = { "version", "update", "client", "which version" } },
}
local ENTRY = {}
-- an entry into the lookup, with its search words in lower case (the entries
-- above at load time, and every entry registered later)
local function index(e)
  ENTRY[e.id] = e
  e.kind = e.kind or "article"
  e._tags = {}
  for i, tg in ipairs(e.tags or {}) do e._tags[i] = tg:lower() end
end
for _, e in ipairs(E) do index(e) end
M.HELP_ENTRIES, M.HELP_TOPICS = E, TOPICS

-- an entry is listed when the tab it describes is there (needs = a tab id);
-- without the tab registry every entry counts
local function present(e)
  if not (e.needs and M.TabDesc) then return true end
  return M.TabDesc(e.needs) ~= nil
end

-- ===== entries and topics of modules =========================================
-- M.RegisterHelp(entry) -> true | false, err
--   entry = { id, t, sec, kind, title, body, cmd, go, tags, badge, needs }
--   id     "<moduleId>.<name>", required dot; ids without a dot belong to the
--          core, the ids of the entries above are reserved
--   t      an existing topic id (default "tabs")
--   sec    the section inside the topic (default: the module's name)
--   kind   article (default) | term | cmd | key
--   title  the title (required); body a text or a function returning one
--   go     list of { label, target } (or { label = , target = }); target is
--          a function | "@<entryId>" | { tab = "<id>" } | { setting = "<optId>" }
--          | { cmd = "/midas x" }. An unknown target stays on screen and does
--          nothing when clicked.
--   needs  a tab id: the entry is listed only while that tab is registered
-- M.RegisterHelpTopic(topic) -> true | false, err   (module topics only)
--   topic = { id, name, blurb, order }; id "<moduleId>" or "<moduleId>.<name>";
--   order sorts the module topics among themselves (default 1000 + n), they
--   always follow the core topics
-- Error words: "id" (not a table / malformed id / no title or name),
--   "reserved", "unknown module" (only checked while M.Module exists),
--   "duplicate", "topic" (no such topic or not a string), "kind" (unknown kind).
--   A field of the wrong type is refused with its own name as the error word:
--     topic: "name" (not a string), "blurb" (not a string), "order" (not a
--       finite number - "12" or NaN are refused too)
--     entry: "title", "sec", "cmd", "badge", "needs" (string); "body" (a
--       string or a function); "tags" (a string or a list of strings); "go"
--       (a list of { label, target } with a string label; a target Help
--       cannot follow stays a link that does nothing)
--   Over-long texts are cut (characters): title, sec, cmd and topic name 80,
--   blurb 600, body 4000 (also what a body function gives back), tags and link
--   labels 40, badge 12.
-- Every function of a module entry (body, link targets) runs through
-- M.ModuleCall (a plain pcall while that is missing). A late entry or topic
-- shows without a reload; the entries of a stopped module are greyed out and
-- their links do nothing.
local RESERVED, RESERVED_T = {}, {}
for _, e in ipairs(E) do RESERVED[e.id] = true end
for _, tp in ipairs(TOPICS) do RESERVED_T[tp.id] = true end
local CORE_TOPICS = #TOPICS
local RESERVED_MOD = { core = true, ui = true, midas = true }
local MOD_KIND = { article = true, term = true, cmd = true, key = true }
local nModTopics = 0

local function handleOf(mod) return mod and M.Module and M.Module(mod) or nil end
local function moduleOff(mod)
  local h = handleOf(mod)
  return (h and h.disabled) and true or false
end
local function pack(...) return { n = select("#", ...), ... } end
-- a module callback: through M.ModuleCall (error count, stop after 10), else
-- a plain pcall that reports to the error handler; mact for a link the
-- player clicked (M.ModuleAct: the module may open a tab)
local function modRun(call, mod, fn, ...)
  if call then
    local h = handleOf(mod)
    if h then return call(h, fn, ...) end
  end
  local res = pack(pcall(fn, ...))
  if not res[1] and geterrorhandler then pcall(geterrorhandler(), res[2]) end
  return unpack(res, 1, res.n)
end
local function mcall(mod, fn, ...) return modRun(M.ModuleCall, mod, fn, ...) end
local function mact(mod, fn, ...) return modRun(M.ModuleAct or M.ModuleCall, mod, fn, ...) end

local function modulePrefix(id)
  if type(id) ~= "string" or id == "" then return nil, "id" end
  if not id:find(".", 1, true) then return nil, "reserved" end
  local mod, rest = id:match("^([a-z][a-z0-9_]*)%.([%w_%.]+)$")
  if not mod or rest:sub(-1) == "." then return nil, "id" end
  if RESERVED_MOD[mod] then return nil, "reserved" end
  if M.Module and not M.Module(mod) then return nil, "unknown module" end
  return mod
end

-- a late entry or topic: the open tab lays out again (rows are built on demand)
local function relayout(nav)
  local s = M.helpUI
  if not (s and s.built) then return end
  if nav then s.buildNav() end
  s.dirty = true
  if s.panel:IsVisible() then s.layout() end
end

-- what a module hands over is checked and cut before it reaches a widget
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

function M.RegisterHelpTopic(tp)
  if type(tp) ~= "table" or type(tp.id) ~= "string" then return false, "id" end
  if RESERVED_T[tp.id] then return false, "reserved" end
  local mod = tp.id:match("^([a-z][a-z0-9_]*)$") or tp.id:match("^([a-z][a-z0-9_]*)%.[%w_]+$")
  if not mod then return false, "id" end
  if RESERVED_MOD[mod] then return false, "reserved" end
  if M.Module and not M.Module(mod) then return false, "unknown module" end
  if TOPIC[tp.id] then return false, "duplicate" end
  if tp.name == nil or tp.name == "" then return false, "id" end
  if type(tp.name) ~= "string" then return false, "name" end
  if tp.blurb ~= nil and type(tp.blurb) ~= "string" then return false, "blurb" end
  if tp.order ~= nil and not finite(tp.order) then return false, "order" end
  nModTopics = nModTopics + 1
  local nt = { id = tp.id, name = cut(tp.name, 80), blurb = tp.blurb and cut(tp.blurb, 600) or "",
               order = tp.order or (1000 + nModTopics), n = nModTopics, module = mod }
  local at = #TOPICS + 1
  for i = CORE_TOPICS + 1, #TOPICS do
    local o = TOPICS[i]
    if nt.order < o.order or (nt.order == o.order and nt.n < o.n) then at = i break end
  end
  table.insert(TOPICS, at, nt)
  TOPIC[nt.id] = nt
  relayout(true)
  return true
end

function M.RegisterHelp(entry)
  if type(entry) ~= "table" then return false, "id" end
  local id = entry.id
  if RESERVED[id] then return false, "reserved" end
  local mod, err = modulePrefix(id)
  if not mod then return false, err end
  if ENTRY[id] then return false, "duplicate" end
  local t = entry.t
  if t == nil then t = "tabs" end
  if type(t) ~= "string" or not TOPIC[t] then return false, "topic" end
  local kind = entry.kind
  if kind == nil then kind = "article" end
  if not MOD_KIND[kind] then return false, "kind" end
  if entry.title == nil or entry.title == "" then return false, "id" end
  if type(entry.title) ~= "string" then return false, "title" end
  for _, k in ipairs({ "sec", "cmd", "badge", "needs" }) do
    if entry[k] ~= nil and type(entry[k]) ~= "string" then return false, k end
  end
  local body = entry.body
  if body ~= nil and type(body) ~= "string" and type(body) ~= "function" then return false, "body" end
  local tags = entry.tags
  if type(tags) == "string" then tags = { tags } end
  if tags ~= nil then
    if type(tags) ~= "table" then return false, "tags" end
    for _, tg in ipairs(tags) do if type(tg) ~= "string" then return false, "tags" end end
  end
  local links
  if entry.go ~= nil then
    if type(entry.go) ~= "table" then return false, "go" end
    links = {}
    for _, g in ipairs(entry.go) do
      if type(g) ~= "table" then return false, "go" end
      local label, target = g[1], g[2]
      if label == nil then label = g.label end
      if target == nil then target = g.target end
      -- the label must be text; a target Help cannot follow stays a dead link
      if type(label) ~= "string" then return false, "go" end
      links[#links + 1] = { cut(label, 40), target }
    end
  end
  local h = handleOf(mod)
  local sec = entry.sec
  local e = { id = id, t = t, kind = kind, title = cut(entry.title, 80), module = mod,
              sec = (sec and sec ~= "") and cut(sec, 80) or ((h and h.name) or mod),
              cmd = entry.cmd and cut(entry.cmd, 80) or nil,
              badge = entry.badge and cut(entry.badge, 12) or nil,
              needs = entry.needs, tags = {} }
  if type(body) == "function" then
    local fn = body
    e.body = function()
      local res = pack(mcall(mod, fn))
      return (res[1] and type(res[2]) == "string") and cut(esc(res[2]), 4000) or ""
    end
  else
    e.body = body and cut(body, 4000) or ""
  end
  for i, tg in ipairs(tags or {}) do e.tags[i] = cut(tg, 40) end
  if links then
    e.go = {}
    for i, g in ipairs(links) do
      local target = g[2]
      if type(target) == "function" then
        local fn = target
        target = function() mact(mod, fn) end
      end
      e.go[i] = { g[1], target }
    end
  end
  index(e)
  E[#E + 1] = e
  if h and type(h.help) == "table" then h.help[#h.help + 1] = id end   -- for /midas modules
  relayout(false)
  return true
end

-- a module stopped after its errors: its entries grey out at once (and come
-- back with /midas modules reset)
if M.On then
  M.On("MODULE_DISABLED", function() relayout(false) end)
  M.On("MODULE_ENABLED", function() relayout(false) end)
end

local LINE_KIND = { term = true, cmd = true, key = true }
local SUGGEST = { "fair", "sell odds", "not selling", "scan", "alerts", "lua error", "realm", "discord" }
local CAP = {
  fair = "EXAMPLE \194\183 14 days, one of them trimmed \194\183 hover a day",
  odds = "EXAMPLE \194\183 across = your ASKING price, not time \194\183 hover a price",
  signal = marksCap("signal", "Current against Fair, from your watchlist", "Current against Fair of five items"),
  speed = marksCap("speed", "units listed on average, from your watchlist", "units listed on average"),
  rating = marksCap("rating", "share of your finished auctions that sold, 60 days", "share of the finished auctions that sold"),
  book = function()
    local e = M.HelpSpreadExample and M.HelpSpreadExample()
    if e and e.id then return spreadCap() end
    return "EXAMPLE \194\183 the offer book of one item"
  end,
  legend = "EXAMPLE \194\183 26 days of the big chart \194\183 hover a day",
  heat = "EXAMPLE \194\183 one week, Fair 1g",
  worth = "EXAMPLE \194\183 a trade good with a Fair of 10g",
  tip = function()
    local e = M.HelpTipExample and M.HelpTipExample()
    return (e and e.own) and "YOUR PRICES \194\183 the Midas lines of a tooltip, one by one" or "EXAMPLE \194\183 the Midas lines of a tooltip, one by one"
  end,
  spread = spreadCap,
  month = "EXAMPLE \194\183 30 days with one full scan each \194\183 hover a day",
}
local DEMO_FN = { fair = "RenderHelpFair", odds = "RenderHelpOdds", spread = "RenderHelpSpread", month = "RenderHelpSpreadMonth",
  signal = "RenderHelpSignal", speed = "RenderHelpSpeed", rating = "RenderHelpRating", book = "RenderHelpBook",
  legend = "RenderHelpLegend", heat = "RenderHelpHeat", worth = "RenderHelpWorth", tip = "RenderHelpTip" }

-- ===== search ================================================================
-- words that only frame a question ("how do i", "why is my") or say what to
-- do ("turn off", like the Settings search) are dropped unless the query has
-- nothing else
local STOP = {}
for w in ("a an the to my me i how do does did can is it its of for in on at what why where when which who "
  .. "should would could this that there are was be with about get show find help please "
  .. "off hide turn change changing switch toggle enable disable set setting settings option options make want"):gmatch("%S+") do STOP[w] = true end

-- "selling" also finds "sell", "listed" "list", "items" "item"
local function variants(t)
  local out = { t }
  if #t > 3 and t:sub(-1) == "s" then out[#out + 1] = t:sub(1, -2) end
  if #t > 5 and t:sub(-3) == "ing" then
    local b = t:sub(1, -4)
    out[#out + 1] = b
    if b:sub(-1) == b:sub(-2, -2) and #b > 4 then out[#out + 1] = b:sub(1, -2) end
  end
  if #t > 5 and t:sub(-2) == "ed" then out[#out + 1] = t:sub(1, -3) end
  return out
end
local function wordStart(s, i) return i == 1 or not s:sub(i - 1, i - 1):match("%w") end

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

-- text with every hit of the words in the highlight colour (plain text only)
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
local function match(e, toks, full)
  local title, cmd = (e.title or ""):lower(), (e.cmd or ""):lower()
  local body = plain(txt(e.body)):lower()
  local where = (TOPIC[e.t].name .. " " .. (e.sec or "")):lower()
  local tags = e._tags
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
      if where:find(v, 1, true) and best < 32 then best, how = 32, "grp" end
      local bi = body:find(v, 1, true)
      if bi then
        local s3 = wordStart(body, bi) and 26 or 18
        if s3 > best then best, how = s3, "body" end
      end
    end
    if best == 0 then return nil end
    score = score + best
    via[#via + 1] = how
  end
  local f = (full or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  local exactTag = false
  for _, tg in ipairs(tags) do if tg == f then exactTag = true break end end
  if exactTag then score = score + 60 elseif f ~= "" and title:find(f, 1, true) then score = score + 50 end
  -- the article NAMED by the query beats one that mentions it ("fair" -> Fair,
  -- not "Read Fair and the signal"); the Start steps only sum up other articles
  if f ~= "" and title:sub(1, #f) == f then score = score + 30 end
  if e.kind == "step" then score = score - 20 end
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
        if n > bn then bn, bt = n, e.tags[i] end
      end
      if bt then chip = "matched " .. LQ .. hiText(bt, hiList(toks)) .. RQ end
    end
    if not chip and has.cmd then chip = "matched the command " .. e.cmd end
    if not chip and has.body then chip = "matched in the text" end
    if not chip and has.grp then chip = "matched the topic " .. TOPIC[e.t].name end
  end
  return { score = score, chip = chip }
end
M.HelpMatch = match

-- ===== small widgets =========================================================
-- a plain text button ("Open Charts  ›")
local function LinkButton(parent, size, colorKey)
  local b = CreateFrame("Button", nil, parent)
  local fs = T.Text(b, size, colorKey, T.FONT_MED)
  fs:SetPoint("LEFT", 0, 0)
  b.fs, b._size, b._col = fs, size, colorKey
  function b:SetLabel(t)
    if t ~= nil then self._label = t end
    fs:SetText(txt(self._label))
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

-- ===== the tab ===============================================================
function M.BuildHelp(panel)
  local s = { panel = panel, topic = "start", q = "", rows = {}, cards = {}, heads = {}, setRows = {} }
  M.helpUI = s

  -- search row: the box, the tour
  local search = T.Input(panel, 600, 26, "Search help: try " .. LQ .. "fair" .. RQ .. ", " .. LQ .. "not selling" .. RQ
    .. " or " .. LQ .. "lua error" .. RQ, function(t)
      local nq = t or ""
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
  function s.clearSearch()
    s.q = ""
    search.edit:SetText("")
  end
  local tour = T.Button(panel, "Get started tour", 140, 26)
  tour:SetPoint("TOPRIGHT", 0, 0)
  tour:SetScript("OnClick", showTour)
  s.tourBtn = tour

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

  -- topic list: one button per topic, built again for a topic registered later
  -- (the buttons are kept and only bound to their topic anew)
  s.nav = {}
  function s.buildNav()
    for i, tp in ipairs(TOPICS) do
      local b = s.nav[i]
      if not b then
        b = CreateFrame("Button", nil, panel)
        b.bg = b:CreateTexture(nil, "BACKGROUND"); b.bg:SetAllPoints(); b.bg:SetColorTexture(u(C.bg2)); b.bg:Hide()
        b.fs = T.Text(b, T.SIZE.body, "sub", T.FONT_MED); b.fs:SetPoint("LEFT", 10, 0)
        b.n = T.Text(b, T.SIZE.tiny, "text", T.FONT_SEMI); b.n:SetPoint("RIGHT", -10, 0); b.n:SetJustifyH("RIGHT")
        b:SetScript("OnClick", function()
          s.topic, s.hl = b.tp.id, nil
          if s.q ~= "" then s.clearSearch() end
          s.layout()
          if s.scroll then s.scroll:SetVerticalScroll(0) end
        end)
        b:SetScript("OnEnter", function() if not b.active then b.fs:SetTextColor(u(C.text)) end end)
        b:SetScript("OnLeave", function() if not b.active then b.fs:SetTextColor(u(C.sub)) end end)
        s.nav[i] = b
      end
      b.tp = tp
      b.fs:SetText(tp.name)
      b:Show()
    end
  end
  s.buildNav()
  s.navNote = T.Text(panel, T.SIZE.tiny, "muted"); s.navNote:SetWordWrap(true); s.navNote:SetJustifyH("LEFT")
  s.navNote:SetText("The search finds an article by any word people use for it, and the Settings options too."
    .. "\n\nFrom chat:  /midas help <word>")

  -- header of the article list
  s.hTitle = T.Text(panel, T.SIZE.h1, "text", T.FONT_SEMI); s.hTitle:SetJustifyH("LEFT")
  s.hSub = T.Text(panel, T.SIZE.small, "sub"); s.hSub:SetWordWrap(true); s.hSub:SetJustifyH("LEFT")
  s.hClear = T.Button(panel, "Clear search", 100, 22)
  s.hClear:SetScript("OnClick", function() s.clearSearch(); s.layout() end)

  -- the scrolling cards
  local scroll = CreateFrame("ScrollFrame", "MidasHelpScroll", panel, "UIPanelScrollFrameTemplate")
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(600, 400)
  scroll:SetScrollChild(content)
  T.StyleScrollbar("MidasHelpScroll")
  s.scroll, s.content = scroll, content
  s.empty = T.Text(content, T.SIZE.body, "sub"); s.empty:SetWordWrap(true); s.empty:SetJustifyH("CENTER")
  s.emptyBtn = T.Button(content, "Search Settings", 120, 22)
  s.emptyBtn:SetScript("OnClick", function()
    local q = s.q
    if M.Go and M.TAB then M.Go("tab", M.TAB.Settings) end
    if M.OpenSettings then M.OpenSettings(nil, q) end
  end)
  s.emptyDc = T.Button(content, "Ask on Discord", 120, 22)
  s.emptyDc:SetScript("OnClick", copyDiscord)

  -- a link: a function, "@id" for another article, or a table naming a tab
  -- ({ tab = "Charts" }), a Settings option ({ setting = "scanBtn" }) or a
  -- command for the chat box ({ cmd = "/midas scan" }); anything else does
  -- nothing. e: the entry of the link (a stopped module's links stay still)
  function s.follow(target, e)
    if e and e.module and moduleOff(e.module) then return end
    if type(target) == "function" then
      local ok, err = pcall(target)
      if not ok and geterrorhandler then geterrorhandler()(err) end
    elseif type(target) == "string" and target:sub(1, 1) == "@" then
      s.jumpTo(target:sub(2))
    elseif type(target) == "table" then
      if type(target.tab) == "string" then
        local i = M.TAB and M.TAB[target.tab]
        if not i and M.TabDesc then
          local d = M.TabDesc(target.tab)
          i = d and d.index
        end
        if type(i) == "number" then
          if M.Go then M.Go("tab", i) elseif M.SelectTab then M.SelectTab(i) end
        end
      elseif type(target.setting) == "string" then
        local known = false
        for _, o in ipairs(M.SETTINGS_OPTS or {}) do if o.id == target.setting then known = true break end end
        if known then openSetting(target.setting)() end
      elseif type(target.cmd) == "string" and target.cmd ~= "" then
        (M.HelpToChat or toChat)(target.cmd)
      end
    end
  end

  -- ----- rows ----------------------------------------------------------------
  local baseLevel = content:GetFrameLevel() or 1
  local function buildRow(e)
    local r = CreateFrame("Frame", nil, content, "BackdropTemplate")
    r:SetFrameLevel(baseLevel + 3)
    r:SetBackdrop(T.FLAT); r:SetBackdropColor(0, 0, 0, 0); r:SetBackdropBorderColor(0, 0, 0, 0)
    r.e = e
    r.sep = r:CreateTexture(nil, "BORDER")
    r.sep:SetColorTexture(C.border[1], C.border[2], C.border[3], 0.45); r.sep:SetHeight(1)
    r.sep:SetPoint("TOPLEFT", 1, 0); r.sep:SetPoint("TOPRIGHT", -1, 0)
    if LINE_KIND[e.kind] then
      r.term = T.Text(r, T.SIZE.small, (e.kind == "cmd") and "accent" or "text", T.FONT_MED)
      r.term:SetWordWrap(true); r.term:SetJustifyH("LEFT"); r.term:SetJustifyV("TOP")
      r.def = T.Text(r, T.SIZE.small, "sub"); r.def:SetWordWrap(true); r.def:SetJustifyH("LEFT"); r.def:SetJustifyV("TOP")
      if e.kind == "cmd" then
        -- the whole row is the button: it puts the command into the chat box
        r.hot = r:CreateTexture(nil, "BACKGROUND"); r.hot:SetAllPoints()
        r.hot:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.08); r.hot:Hide()
        r.hint = T.Text(r, T.SIZE.tiny, "accent", T.FONT_MED); r.hint:SetText("to chat" .. ARR); r.hint:SetAlpha(0)
        r.hit = CreateFrame("Button", nil, r); r.hit:SetAllPoints()
        r.hit:SetScript("OnClick", function() toChat(e.ins or e.title) end)
        r.hit:SetScript("OnEnter", function() r.hot:Show(); r.hint:SetAlpha(1); r.term:SetTextColor(u(C.text)) end)
        r.hit:SetScript("OnLeave", function() r.hot:Hide(); r.hint:SetAlpha(0); r.term:SetTextColor(u(C.accent)) end)
      end
      return r
    end
    r.title = T.Text(r, T.SIZE.body, "text", T.FONT_MED); r.title:SetJustifyH("LEFT")
    r.badge = T.Text(r, T.SIZE.tiny, (e.badge == "BETA") and "purple" or "mint", T.FONT_SEMI)
    r.badge:SetText(e.badge or "")
    r.found = T.Text(r, T.SIZE.tiny, "accent", T.FONT_SEMI); r.found:SetText("FOUND VIA SEARCH")
    r.body = T.Text(r, T.SIZE.small, "sub"); r.body:SetWordWrap(true); r.body:SetJustifyH("LEFT"); r.body:SetJustifyV("TOP")
    r.body:SetSpacing(2)
    r.meta = T.Text(r, T.SIZE.tiny, "muted"); r.meta:SetJustifyH("LEFT")
    r.links = {}
    for i, g in ipairs(e.go or {}) do
      local b = LinkButton(r, T.SIZE.small, "accent")
      b._label = function() return txt(g[1]) .. ARR end
      b:SetScript("OnClick", function() s.follow(g[2], e) end)
      r.links[i] = b
    end
    if not e.setting then
      r.jump = LinkButton(r, T.SIZE.small, "accent")
      r.jump:SetScript("OnClick", function() s.jumpTo(e.id, true) end)
    end
    if e.kind == "step" then
      r.num = T.Surface(r, "bg0", "accent")
      r.numT = T.Text(r.num, T.SIZE.small, "accent", T.FONT_SEMI); r.numT:SetPoint("CENTER", 0, 0)
      r.numT:SetText(tostring(e.num or ""))
    end
    if e.demo then
      r.canvas = CreateFrame("Frame", nil, r)
      r.cap = T.Text(r, T.SIZE.tiny, "muted", T.FONT_MED)
    end
    return r
  end
  local function row(e)
    local r = s.rows[e.id]
    if not r then r = buildRow(e); s.rows[e.id] = r end
    return r
  end

  -- the example chart of an article, drawn again only when its size, the text
  -- size, the Fair half-life (it shapes the example base) or what it is drawn
  -- from changed (Charts.lua M.HelpDemoKey)
  function s.renderDemo(r)
    local fn = M[DEMO_FN[r.e.demo] or ""]
    if not fn then return end
    local w, h = math.floor(r.canvas:GetWidth() or 0), math.floor(r.canvas:GetHeight() or 0)
    local hl = (M.FairHalflife and M.FairHalflife()) or 7
    local key = w .. "x" .. h .. "@" .. T.fontScale .. T.fontFace .. "/" .. hl
    key = key .. "/" .. (M.HelpDemoKey and M.HelpDemoKey(r.e.demo) or "")
    if r.demoKey == key then return end
    r.demoKey = key
    fn(r.canvas)
  end

  local function paintHl(r, on)
    if on then
      r:SetBackdropColor(C.accent[1], C.accent[2], C.accent[3], 0.09)
      r:SetBackdropBorderColor(C.accent[1], C.accent[2], C.accent[3], 0.9)
    else
      r:SetBackdropColor(0, 0, 0, 0); r:SetBackdropBorderColor(0, 0, 0, 0)
    end
  end

  -- one article at width w: title line, text, command and links, example chart
  local function placeArticle(r, w, m)
    local e = r.e
    local mode = s.mode
    local toks = (mode == "search") and s.hiToks or nil
    local nh = math.max(22, lineH(T.SIZE.small) + 8)   -- the step number's box
    local x0 = PAD + (r.num and (nh + 10) or 0)
    -- the example chart belongs to the topic page; a search result stays short
    -- ("Show in <topic>" opens the article with it)
    local demo = r.canvas ~= nil and mode == "browse"
    if r.canvas then r.canvas:SetShown(demo); r.cap:SetShown(demo) end
    local textW = math.max(140, w - x0 - PAD)
    if r.num then
      r.num:SetSize(nh, nh)
      r.num:ClearAllPoints(); r.num:SetPoint("TOPLEFT", PAD, -(RPAD - 2))
    end
    -- title line: title, badge, FOUND VIA SEARCH; a title wider than its room
    -- (large text sizes) gets cut before the marks, never the marks
    local hlOn = (mode == "browse") and s.hl == e.id
    r.title:SetText(hiText(e.title, toks))
    r.title:ClearAllPoints(); r.title:SetPoint("TOPLEFT", x0, -RPAD)
    local flags = { { r.badge, e.badge ~= nil }, { r.found, hlOn and s.hlSearch == true } }
    local marks = 0
    for _, f in ipairs(flags) do
      if f[2] then marks = marks + 8 + math.ceil(f[1]:GetStringWidth() or 0) end
    end
    r.title:SetWidth(0)
    r.title:SetWidth(math.max(40, math.min(math.ceil(natW(r.title)) + 1, textW - marks)))
    local prev = r.title
    for _, f in ipairs(flags) do
      f[1]:SetShown(f[2])
      if f[2] then f[1]:ClearAllPoints(); f[1]:SetPoint("LEFT", prev, "RIGHT", 8, 0); prev = f[1] end
    end
    local y = RPAD + lineH(T.SIZE.body) + 3
    local body = txt(e.body)
    if toks then body = hiText(plain(body), toks) end
    r.body:SetWidth(textW)
    r.body:SetText(body)
    r.body:ClearAllPoints(); r.body:SetPoint("TOPLEFT", x0, -y)
    y = y + math.ceil(r.body:GetStringHeight() or lineH(T.SIZE.small))
    -- the example chart under its text, as wide as the text (labels need room)
    if demo then
      local cw = math.min(textW, DEMO_MAXW)
      local dh = DEMO_TALL[e.demo] or DEMO_H
      if type(dh) == "function" then dh = dh() end
      local ch = math.floor(dh * math.max(1, T.fontScale) + 0.5)
      r.cap:SetText(txt(CAP[e.demo]))
      r.canvas:ClearAllPoints(); r.canvas:SetPoint("TOPLEFT", x0, -(y + 10)); r.canvas:SetSize(cw, ch)
      r.cap:ClearAllPoints(); r.cap:SetPoint("TOPLEFT", r.canvas, "BOTTOMLEFT", 0, -4)
      T.FitLabel(r.cap, cw)
      y = y + 10 + ch + 4 + lineH(T.SIZE.tiny)
    end
    -- the command and why it matched, then the links; a link that does not
    -- fit the line starts the next one
    local parts = {}
    if m and m.chip then parts[#parts + 1] = m.chip end
    if e.setting then parts[#parts + 1] = "Settings \226\128\186 " .. e.setting end
    if e.cmd then parts[#parts + 1] = e.cmd end
    local meta = table.concat(parts, DOT)
    r.meta:SetText(meta); r.meta:SetShown(meta ~= "")
    local items = {}
    if meta ~= "" then items[#items + 1] = r.meta end
    for _, b in ipairs(r.links) do b:SetLabel(); items[#items + 1] = b end
    if r.jump then
      local showJump = mode == "search"
      r.jump:SetShown(showJump)
      if showJump then
        r.jump:SetLabel("Show in " .. TOPIC[e.t].name .. ARR)
        items[#items + 1] = r.jump
      end
    end
    if #items > 0 then
      local lh = lineH(T.SIZE.small) + 4
      local metaDy = math.floor((lh - lineH(T.SIZE.tiny)) / 2)
      local cx, cy = 0, y + 5
      for _, it in ipairs(items) do
        local iw
        if it == r.meta then
          r.meta:SetWidth(0)
          iw = math.min(math.ceil(natW(r.meta)) + 1, textW)
          r.meta:SetWidth(iw)
        else
          iw = it:GetWidth()
        end
        if cx > 0 and cx + iw > textW then cx, cy = 0, cy + lh end
        it:ClearAllPoints()
        it:SetPoint("TOPLEFT", x0 + cx, -(cy + ((it == r.meta) and metaDy or 0)))
        cx = cx + iw + 16
      end
      y = cy + lh
    end
    local h = y + RPAD
    if r.num then h = math.max(h, RPAD - 2 + r.num:GetHeight() + RPAD) end
    paintHl(r, hlOn)
    return h
  end

  -- a one-line row (term, command, click): left column colW wide, text right
  local function placeLine(r, w, colW)
    local e = r.e
    local toks = (s.mode == "search") and s.hiToks or nil
    local hlOn = (s.mode == "browse") and s.hl == e.id
    r.term:SetWidth(colW - 12)
    r.term:SetText(hiText(e.title, toks))
    r.term:ClearAllPoints(); r.term:SetPoint("TOPLEFT", PAD, -LPAD)
    local hintW = r.hint and (math.ceil(r.hint:GetStringWidth() or 0) + 14) or 0
    local dx = PAD + colW
    r.def:SetWidth(math.max(120, w - dx - PAD - hintW))
    r.def:SetText(hiText(txt(e.body), toks))
    r.def:ClearAllPoints(); r.def:SetPoint("TOPLEFT", dx, -LPAD)
    if r.hint then r.hint:ClearAllPoints(); r.hint:SetPoint("TOPRIGHT", r, "TOPRIGHT", -PAD, -LPAD - 1) end
    local th = math.ceil(r.term:GetStringHeight() or 0)
    local dh = math.ceil(r.def:GetStringHeight() or 0)
    paintHl(r, hlOn)
    return LPAD + math.max(lineH(T.SIZE.small), th, dh) + LPAD
  end

  -- the left column of a block of one-line rows: as wide as its widest label
  local function colWidth(items, w)
    local probe = s.probe
    if not probe then
      probe = T.Text(content, T.SIZE.small, "text", T.FONT_MED); probe:Hide()
      s.probe = probe
    end
    local mx = 0
    for _, it in ipairs(items) do
      probe:SetText(it.e.title)
      mx = math.max(mx, math.ceil(natW(probe)))
    end
    return math.max(110, math.min(mx + 18, math.floor(w * 0.42)))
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

  -- a Settings option as a search result row
  local function settingEntry(o)
    local se = s.setRows[o.id]
    if not se then
      local gname
      for _, g in ipairs(M.SETTINGS_GROUPS or {}) do if g.id == o.g then gname = g.name end end
      se = { id = "set:" .. o.id, t = "start", kind = "article", setting = (gname or "") .. ((o.sec and o.sec ~= "") and (" \226\128\186 " .. o.sec) or ""),
             title = o.title or "", body = o.desc or "", cmd = o.cmd, go = { { "Open in Settings", openSetting(o.id) } }, _tags = {} }
      s.setRows[o.id] = se
    end
    return se
  end
  local function settingHits(toks, q)
    local out = {}
    if not (M.SETTINGS_OPTS and M.SettingsMatch) then return out end
    for _, o in ipairs(M.SETTINGS_OPTS) do
      if o.title and not o.browseOnly and not (o.hidden and o.hidden()) then
        local ok, m = pcall(M.SettingsMatch, o, toks, q)
        if ok and m then out[#out + 1] = { e = settingEntry(o), m = { score = m.score }, score = m.score, oid = o.id } end
      end
    end
    table.sort(out, function(a, b) if a.score ~= b.score then return a.score > b.score end return a.oid < b.oid end)
    for i = #out, 5, -1 do out[i] = nil end   -- the four best
    return out
  end

  -- ----- the whole tab --------------------------------------------------------
  function s.layout()
    if not s.built then return end
    s.dirty = nil      -- rows of late entries are built below, on demand
    local W = panel:GetWidth() or 0
    if W < 400 then W = 952 end
    local q = s.q or ""
    local toks = tokens(q)
    -- a typed command ("/midas set") keeps every word
    local kept = {}
    local isCmd = q:match("^%s*/") ~= nil
    for _, tk in ipairs(toks) do if isCmd or not STOP[tk] then kept[#kept + 1] = tk end end
    if #kept > 0 then toks = kept end
    -- a word no article knows would empty every search ("change font size"): drop
    -- it, unless no word is known
    if #toks > 1 then
      local known = {}
      for _, tk in ipairs(toks) do
        for _, e in ipairs(E) do
          if present(e) and match(e, { tk }, tk) then known[#known + 1] = tk break end
        end
      end
      if #known > 0 then toks = known end
    end
    s.toks, s.hiToks = toks, hiList(toks)
    s.mode = (#toks > 0) and "search" or "browse"
    local mode = s.mode

    -- search row + chips
    fitButton(tour); tour:SetHeight(26)
    search:SetWidth(W - tour:GetWidth() - 10)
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

    -- what to list: sections of { title, sub, items = { { e, m } } }
    local list, nHits, perTopic = {}, 0, {}
    if mode == "browse" then
      local by = {}
      for _, e in ipairs(E) do
        if e.t == s.topic and present(e) then
          if not by[e.sec] then by[e.sec] = { title = e.sec, items = {} }; list[#list + 1] = by[e.sec] end
          local it = by[e.sec].items
          it[#it + 1] = { e = e }
        end
      end
    else
      local per = {}
      for _, e in ipairs(E) do
        local m = present(e) and match(e, toks, q)
        if m then
          nHits = nHits + 1
          per[e.t] = per[e.t] or {}
          per[e.t][#per[e.t] + 1] = { e = e, m = m }
        end
      end
      for gi, tp in ipairs(TOPICS) do
        local it = per[tp.id]
        if it then
          perTopic[tp.id] = #it
          table.sort(it, function(a, b)
            if a.m.score ~= b.m.score then return a.m.score > b.m.score end
            return a.e.id < b.e.id
          end)
          list[#list + 1] = { title = tp.name, sub = #it .. (#it == 1 and " match" or " matches"), items = it, top = it[1].m.score, gi = gi }
        end
      end
      table.sort(list, function(a, b) if a.top ~= b.top then return a.top > b.top end return a.gi < b.gi end)
      local sh = settingHits(toks, q)
      if #sh > 0 then
        list[#list + 1] = { title = "In Settings", sub = #sh .. (#sh == 1 and " option" or " options"), items = sh }
      end
      s.nSet = #sh
    end
    s.nHits = nHits

    -- topic list
    local ny = -TOP_H
    local nh = math.max(26, lineH(T.SIZE.body) + 10)
    -- large text or module topics: the list closes up rather than run past the panel
    local navH = panel:GetHeight() or 0
    if navH < 100 then navH = 426 end
    nh = math.max(lineH(T.SIZE.body) + 2, math.min(nh, math.floor((navH - TOP_H) / #s.nav) - 2))
    for _, b in ipairs(s.nav) do
      local active = mode == "browse" and b.tp.id == s.topic
      local n = (mode == "search") and (perTopic[b.tp.id] or 0) or 0
      b.active = active
      b.bg:SetShown(active)
      b.fs:SetTextColor(u(active and C.accent or C.sub))
      b.n:SetText(n > 0 and n or "")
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
      hdr, sub = TOPIC[s.topic].name, TOPIC[s.topic].blurb
    else
      local n = nHits
      local qq = LQ .. q:gsub("^%s+", ""):gsub("%s+$", "") .. RQ
      local ns = s.nSet or 0
      if n == 0 and ns > 0 then
        hdr = ns .. (ns == 1 and " Settings option" or " Settings options") .. " for " .. qq
      else
        hdr = n .. (n == 1 and " result" or " results") .. " for " .. qq
      end
      sub = "Articles, glossary terms and commands" .. ((s.nSet or 0) > 0 and ", and the matching Settings options at the end." or ".")
    end
    local bw = 0
    s.hClear:SetShown(mode == "search")
    if mode == "search" then
      fitButton(s.hClear); bw = s.hClear:GetWidth() + 12
      s.hClear:ClearAllPoints(); s.hClear:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -SB_W, -TOP_H)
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

    -- rows: only rows that leave the list are hidden, a row that stays never
    -- sees an OnHide (a half-done click on it survives the re-layout)
    local inList = {}
    for _, sec in ipairs(list) do for _, it in ipairs(sec.items) do inList[it.e.id] = true end end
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
      -- one-line rows of this section share their left column
      local lines = {}
      for _, it in ipairs(sec.items) do if LINE_KIND[it.e.kind] then lines[#lines + 1] = it end end
      local colW = (#lines > 0) and colWidth(lines, RW) or 0
      for i, it in ipairs(sec.items) do
        local r = row(it.e)
        r:Show()
        r:ClearAllPoints(); r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y); r:SetWidth(RW)
        r.sep:SetShown(i > 1)
        local rh
        if LINE_KIND[it.e.kind] then rh = placeLine(r, RW, colW) else rh = placeArticle(r, RW, it.m) end
        r:SetHeight(rh)
        if it.e.module then r:SetAlpha(moduleOff(it.e.module) and 0.35 or 1) end
        r.rowY = y
        y = y + rh
      end
      local c = card(ci)
      c:ClearAllPoints(); c:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -top); c:SetSize(RW, math.max(1, y - top))
      y = y + 16
    end
    local empty = mode == "search" and #list == 0
    s.empty:SetShown(empty); s.emptyBtn:SetShown(empty); s.emptyDc:SetShown(empty)
    if empty then
      s.empty:SetWidth(RW - 40)
      s.empty:ClearAllPoints(); s.empty:SetPoint("TOP", content, "TOP", 0, -30)
      s.empty:SetText(WHT .. "Nothing in Help matches " .. LQ .. q .. RQ .. "|r\n\nTry a shorter word or one of the suggestions above. "
        .. "Still stuck? Ask on the Discord \226\128\148 the words you searched become search words.")
      fitButton(s.emptyBtn); fitButton(s.emptyDc)
      local ey = 30 + math.ceil(s.empty:GetStringHeight() or 60) + 14
      local gap = 10
      local tw = s.emptyBtn:GetWidth() + gap + s.emptyDc:GetWidth()
      s.emptyBtn:ClearAllPoints(); s.emptyBtn:SetPoint("TOPLEFT", content, "TOPLEFT", math.floor((RW - tw) / 2), -ey)
      s.emptyDc:ClearAllPoints(); s.emptyDc:SetPoint("LEFT", s.emptyBtn, "RIGHT", gap, 0)
      y = ey + s.emptyBtn:GetHeight() + 20
    end
    content:SetHeight(math.max(1, y))
    -- the example charts, once their rows are placed
    for _, r in pairs(s.rows) do
      if r.canvas and r:IsShown() and r.canvas:IsShown() then s.renderDemo(r) end
    end
  end

  function s.jumpTo(id, viaSearch)
    local e = ENTRY[id]
    if not e then return end
    s.topic = e.t
    if s.q ~= "" then s.clearSearch() end
    s.hl, s.hlSearch = id, viaSearch and true or nil
    s.layout()
    s.scrollToHl()
  end
  function s.scrollToHl()
    local r = s.hl and s.rows[s.hl]
    if not (r and r.rowY) then return end
    local function go()
      local range = scroll:GetVerticalScrollRange() or 0
      scroll:SetVerticalScroll(math.max(0, math.min(range, r.rowY - 40)))
    end
    go()
    if C_Timer then C_Timer.After(0, go) end
  end

  s.built = true
  T.OnFontScale(function() if s.built then s.layout() end end)
  panel:HookScript("OnShow", function() s.layout() end)
  panel:HookScript("OnSizeChanged", function() if panel:IsShown() then s.layout() end end)
end

function M.RefreshHelp()
  local s = M.helpUI
  if s and s.built then s.layout() end
end

-- tab 9 of the window (the tab registry is missing only after a /reload into a new version)
if M.RegisterTab then
  M.RegisterTab({ id = "Help", index = 9, module = "core",
    build = function(panel) M.BuildHelp(panel) end,
    refresh = function() if M.RefreshHelp then M.RefreshHelp() end end,
    hint = "search finds any topic by name or word   \194\183   /midas help <word> from chat" })
end

-- Open the Help tab: on one article (marked, scrolled to), on a topic, or with
-- a search. Through M.Go, so the Back pill returns to where it was opened from.
function M.OpenHelp(id, query)
  if not (M.TAB and M.TAB.Help) then return end
  if M.ModuleMayNavigate and not M.ModuleMayNavigate("M.OpenHelp") then return end
  if M.Go then
    M.Go("tab", M.TAB.Help)
  else
    if M.EnsureUI then M.EnsureUI() end
    if not M.frame then return end
    M.frame:Show()
    if M.SelectTab then M.SelectTab(M.TAB.Help) end
  end
  local s = M.helpUI
  if not (s and s.built) then return end
  if id and ENTRY[id] then
    s.jumpTo(id)
  elseif id and TOPIC[id] then
    s.topic, s.hl = id, nil
    if s.q ~= "" then s.clearSearch() end
    s.layout()
    if s.scroll then s.scroll:SetVerticalScroll(0) end
  elseif query and query ~= "" then
    s.q, s.hl = query, nil
    s.search.edit:SetText(query)
    s.layout()
    if s.scroll then s.scroll:SetVerticalScroll(0) end
  end
end

-- "/midas help <word>": the Help tab, searched ("/midas help" alone still
-- lists the commands in chat)
M.RegisterSlash("help", function(rest)
  if rest == "" then M.PrintHelp() else M.OpenHelp(nil, rest) end
end, "/midas help <word>  -  open the Help tab and search it (e.g. /midas help fair)",
  { owner = "ui", replace = true })
