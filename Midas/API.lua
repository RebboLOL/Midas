-- Midas - Public API for other addons (TSM external price sources, ledgers, ...)
--
-- Everything lives on the global table `MidasAPI` (created when Midas loads; no
-- embedding or LibStub needed). Conventions:
--   * prices are COPPER (integers), odds are fractions in 0..1
--   * `item` accepts an itemID (number or "1529"), a full item LINK, an
--     "item:1529"-style string, or a raw Midas archive key ("1529" /
--     "gr:<id>:<suffix>"). A link of suffixed gear resolves to its BASE item;
--     suffix variants are addressable via their gr: archive key only.
--   * every getter returns nil when Midas has no data (yet) - handle nil!
--   * returned tables are fresh copies; mutating them never corrupts Midas.
--   * results come from the same generation-cached Metrics the Midas UI uses,
--     so per-tooltip call rates are fine (GetNetWorth is heavier - don't spam it).
--   * points of a series carry `time` (epoch seconds) and `day` (Midas day
--     index) like GetHistory; prices are copper as integers >= 1. The getters
--     added with API v2 and later return nil before login and without data (Has
--     and IsWatched: false); internal pseudo items of the server data are never
--     returned. They return
--     what Midas stores and computes: price spikes the player cut out are
--     missing; the chart display smoothing is not applied.
--
--   MidasAPI.Has(feature)             -> boolean         true when this Midas offers the feature
--                                        (names below); unknown names -> false
--   MidasAPI.GetFairPrice(item)       -> copper | nil    (TSM source: MidasMarket)
--   MidasAPI.GetCurrentPrice(item)    -> copper | nil    (TSM source: MidasCurrent)
--   MidasAPI.GetQuickSellPrice(item)  -> copper | nil    (TSM source: MidasQuickSell)
--   MidasAPI.GetSellOdds(item, ask?)  -> 0..1 | nil      chance ONE 48h auction at
--                                        `ask` sells; ask omitted = current price
--   MidasAPI.GetScore(item)           -> number | nil    opportunity score (rank order)
--   MidasAPI.GetMarketInfo(item)      -> table | nil     everything in one call:
--       { itemKey, fair, current, quick, median, min, max, floor7, base,
--         odds, oddsAtFair, oddsAtQuick, score, margin, confidence, delta,
--         avgQty, days, lastDay, lastSeen (epoch), liquidity ("Fast".."Illiquid"),
--         soldPerDay (your own sales/day, nil without record) }
--   MidasAPI.GetHistory(item, days?)  -> array | nil     ascending {day, time, low, qty, last};
--                                        `days` caps to the last N calendar days; last = the
--                                        price of the day's last scan where it differs from
--                                        low (else nil; since 1.4.14)
--   MidasAPI.GetTradeStats(item)      -> table | nil     YOUR record for the item:
--       { itemKey, sold, expired, sellThrough, avgBuyPrice, boughtUnits,
--         medianSellPrice, soldListings, soldPerDay, sellability, sellRate }
--   MidasAPI.GetDepth(item)           -> table | nil     offer book (sell-side depth) of the newest scan:
--       { ts, units, listed, auctions, levels = {{price, qty, auctions, cum}...} }
--       cheapest 20 unit prices, ascending; buyout-only; no seller names;
--       units = sum over those levels, listed = ALL units on the AH, auctions = all buyout auctions
--   MidasAPI.GetSpread(item)          -> table | nil     how the units of the newest full scan
--                                        spread over the prices (Has("spread"), since 1.4.14):
--       { day, time, p25, p50, p75, p95 }   p25 = the price up to which the cheapest quarter
--       of the units is listed, and so on; worked out from every offer, also those above the
--       20 prices of GetDepth; plain item ids only
--   MidasAPI.GetDepthSnapshot()       -> table | nil     the whole newest ladder, this realm:
--       { ts, market = {client, region, realm, faction, ruleset},
--         items = { [itemID] = { auctions, listed, levels = {{price, qty, auctions}...} } } }
--   MidasAPI.GetLastScanRows()        -> table | nil     the rows of the newest price scan
--                                        (SCAN_COMPLETE with depth = false), this session:
--       { ts, depth = false, market = {client, region, realm, faction, ruleset},
--         items = { [itemID] = { low, qty } } }   low = cheapest unit buyout, qty = units listed;
--       nil once a full scan followed (its rows are in GetDepthSnapshot) or before the first one
--   MidasAPI.GetItemKeys(plain)       -> array           every archive key, this realm;
---                                        plain = true: item ids only, without the gr: keys of
---                                        suffixed gear (far fewer, since 1.4.15)
--   MidasAPI.GetNetWorth()            -> table | nil     account totals:
--       { total, money, items, auctions, graveyard, graveyardCount,
--         characters = {{name,total,money,items,auctions}...}, graveyardChars }
--   MidasAPI.GetLastScanDay()         -> day | nil       Midas day index (days since
--                                        2020-01-01 local midnight)
--   MidasAPI.GetLastScanTime()        -> epoch | nil     your last own full scan
--   MidasAPI.GetVersion()             -> "x.y.z", API_VERSION
--   MidasAPI.IsReady()                -> boolean         false before PLAYER_LOGIN
--   MidasAPI.GetMarket()              -> table | nil     this character's auction house:
--       { client ("era"|"forever"), region, realm, faction, ruleset }
--       same fields as `market` in GetDepthSnapshot / SCAN_COMPLETE
--   MidasAPI.GetIntraday(item, hours?) -> array | nil    YOUR own scans of the item, this realm,
--                                        ascending {time, day, low, qty}; a short tail (currently
--                                        at most 16 points, kept for about 8 days); `hours` keeps
--                                        the last N hours; plain item ids only (nil for gr: keys)
--   MidasAPI.GetLivePrice(item)       -> table | nil     the newest price the AH itself showed
--                                        after your last full scan (searches, Auctionator):
--       { low, qty (nil = unknown), time, day, listed, current }
--       listed = no newer scan day went by without the item; current = it is newer than the
--       item's newest daily row (then GetCurrentPrice returns it)
--   MidasAPI.GetServerInfo()          -> table | nil     midasmarket.app prices (Midas Companion):
--       { enabled, app, checked (epoch), market, time (epoch), itemCount }
--       enabled = server prices switched on (off: Midas ignores them and GetServerIntraday
--       returns nil); market = the server's market id (opaque string); time = the server's
--       newest scan; itemCount = items with server prices; market/time/itemCount are nil
--       while the Companion wrote no prices for this market
--   MidasAPI.GetServerIntraday(item, hours?) -> array | nil  the server's intraday prices
--                                        (all scanners, median per bucket), this market,
--                                        ascending {time, day, low, qty, from, to};
--                                        time = bucket middle (never after the server's newest
--                                        scan), from/to = bucket start/end; currently up to
--                                        7 days; plain item ids only
--   MidasAPI.GetWatchlist()           -> table | nil     your watchlist (account-wide):
--       { items = {{itemKey, group}...} (by itemKey), groups = {"name", ...} (your order) }
--       group = nil for ungrouped items
--   MidasAPI.IsWatched(item)          -> boolean         false without data; a link of suffixed
--                                        gear checks its BASE item (variants via their gr: key)
--   MidasAPI.AddToWatchlist(items, group) -> added, known, group | nil, err
--       puts items ({ item, ... }, links, ids or itemKeys) on the player's watchlist, new
--       ones and those without a group into group (created when missing; cut to 24 bytes;
--       at most 20 groups). known = on the list before; an item keeps the group it has.
--       group in the answer = nil when there was no room for it. Changes what the player
--       set up: call it from a click of theirs only. Has("watchlist.add"), since 1.4.12
--   MidasAPI.FormatClock(ts, seconds, tight) -> string | nil   a time of day as the player's
--       game clock shows it: "14:05" or "2:05 PM"; tight = "2:05pm". Has("clock"), since 1.4.12
--   MidasAPI.GetAlerts()              -> table | nil     your price alerts, this realm:
--       { [itemKey] = { below, above, belowFired, aboveFired, belowAt, aboveAt } }
--       below/above = limits (copper, nil = unset); *Fired = the side has fired and not
--       re-armed yet; *At = when it fired (epoch)
--   MidasAPI.GetCraftCost(item)       -> table | nil     cost to MAKE one unit with Midas'
--                                        cheapest recipe and your crafting settings:
--       { now, fair, complete, spellID, yield }   now/fair = copper per unit (materials at
--       current / fair prices, each bought or made; either may be nil); complete = false when
--       a material had no price (then now/fair are lower bounds); spellID/yield = the recipe
--       behind `now` (behind `fair` when now is nil); yield = average items per craft
--   MidasAPI.GetDisenchantValue(item) -> table | nil   what disenchanting ONE of the item is worth
--                                        (weapons and armor, uncommon to epic; Has("disenchant")):
--       { now, fair, complete, vendor, best, quality, ilvl, results = {{item, chance, lo, hi, now, fair}...} }
--       now/fair = copper, the expected value of the materials at current / fair prices
--       (nil when nothing is priced); complete = false when a material had no price (then
--       now/fair are lower bounds); vendor = what a merchant pays for the item (0 = nothing);
--       best = "disenchant" | "sell" | "vendor", the most of the three (an AH sale counts after
--       the cut); results = the materials, most likely first: item = itemKey of the material,
--       chance 0..1, lo/hi = how many, now/fair = copper per unit (nil = no price); the odds
--       are the known table of the game mechanic, approximate. nil when the item cannot be
--       disenchanted or the client has not loaded its item info yet (ask again later)
--   MidasAPI.GetTradeLog(item?, days?) -> array | nil    YOUR sales and purchases of this market,
--                                        oldest first (Has("tradelog")):
--       { item, kind, count, gross, fee, net, src, day, time }
--       item = one item, an array of items or nil (all); `days` keeps the last N calendar
--       days; kind, src and the money as in TRADE_RECORDED, plus kind "vendor" = sold to a
--       merchant (one row per day and item); day = when the mail arrived, time = its start
--       (epoch). Midas keeps about 75 days (vendor sales 400).
--   MidasAPI.GetOwned(item)           -> table | nil     units your characters of this market
--                                        hold (Has("owned")); plain item ids only:
--       { total, listed, transit, sold, soldGold, mailTime }
--       total = bags, bank, mail, own auctions and transit; listed = the own auctions of it;
--       transit = left the auction list, its mail not read yet; sold = sold, the gold still on
--       its way (not in total), soldGold = that gold before the cut; mailTime = when this
--       character's mailbox was last read (epoch, nil = never): later purchases are not in total
--   MidasAPI.GetServerHistory(item, days?) -> array | nil  the server's daily prices
--                                        (midasmarket.app, Midas Companion), this market,
--                                        ascending {day, time, low, qty}; `days` caps to the
--                                        last N calendar days like GetHistory; plain item ids
--                                        only; nil while server prices are switched off
--   MidasAPI.GetScanState()           -> table | nil     the AH scan right now:
--       { active, kind, frac, label, ahOpen, cooldown }
--       active = a scan runs; kind = "full" | "quick" | "price" (nil when none runs; a
--       quick or price scan beside a pending full snapshot counts as "full");
--       frac (0..1) / label = its newest progress (nil when none runs or none came yet);
--       ahOpen = the auction house is open; cooldown = seconds until a full scan can be
--       asked for (0 = now; always 0 on the classic AH, which does not tell)
--   MidasAPI.RequestScan(kind?, items?) -> ok, reason   start a scan as the Scan button would:
--       kind = "full" (default) | "quick" | "price"; items (quick only) = array of item
--       ids (numbers, links or "1529"), at most 500 - without it the quick scan takes the
--       items that matter to the player (own auctions, alerts, watchlist, stock).
--       ok = true when the scan started (its end comes as SCAN_STOPPED), else false and
--       a reason, checked in this order: "invalid" unknown kind; "unsupported" this
--       client cannot do that kind (quick and price scans need the modern AH);
--       "closed" before login or AH not open; "busy" a scan runs or the last one's
--       SCAN_COMPLETE / SCAN_STOPPED are still due (e.g. a call from PRICE_ALERT while
--       a scan is stored), or the call comes from a SCAN_STARTED / SCAN_PROGRESS /
--       SCAN_STOPPED / SCAN_COMPLETE callback (use C_Timer.After); "invalid" items not
--       allowed or not a list as above; "cooldown" the full snapshot is not possible
--       yet; "fresh" less than 60 s since the last scan asked for through RequestScan
--       ended (any kind), since the player's own search stopped a scan, or (modern AH
--       only) less than 10 s since the player searched the AH, or the last price scan
--       is less than a minute old; "empty"
--       nothing to scan (e.g. only weapons/armor). A refusal never prints to chat.
--       A full scan announces itself with one chat line ("another addon asked for a
--       full scan."); quick and price scans print only their usual summary. Whether
--       the game lets a full scan start without a key press or click of the player is
--       not confirmed on every client: then the call returns false, "unsupported", or
--       the scan ends with SCAN_STOPPED and no SCAN_COMPLETE.
--   MidasAPI.BackgroundSearch(itemID) -> true | false   (modern AH; Has("search.background"))
--       Call it right before your own C_AuctionHouse.SendSearchQuery for that item: the
--       answer still becomes the item's live price, but the docks at the auction house
--       (offer book, price chart) keep the item the player picked and the item
--       remembered for the next visit stays. It covers the next search of that item
--       only, and the answers that follow it for 10 s; a search of the same item the
--       player starts himself ends it. false: no item ID, or this client has no such search.
--
--   MidasAPI.RegisterCallback(event, fn) / UnregisterCallback(event, fn)
--     fn(event, payload) is called after the fact; errors are trapped. Events:
--       "SCAN_COMPLETE"     { day, items, ts, market, depth } own AH scan stored
--                           (depth = false: price scan, offer book unchanged)
--       "ANALYSIS_COMPLETE" { }                       background analysis finished
--       "IMPORT_COMPLETE"   { source, items, rows }   foreign-addon import merged
--       "READY"             { version, api }          saved data is loaded (after PLAYER_LOGIN);
--                           a callback registered later is called at once. Imports and one-time
--                           repairs may still follow (IMPORT_COMPLETE).
--       "SCAN_STARTED"      { kind }                  an AH scan started (kind as in GetScanState)
--       "SCAN_PROGRESS"     { frac, label, kind }     progress of the running scan, frac 0..1;
--                           at most 4 per second, the newest value follows; none after the
--                           scan has ended
--       "SCAN_STOPPED"      { kind }                  the scan ended - stored, aborted or failed;
--                           always the last event of a scan (a stored full or price scan
--                           sends SCAN_COMPLETE just before it)
--       "PRICE_ALERT"       { item, price, limit, below }  one of your price alerts fired:
--                           item = itemKey as in GetAlerts, price = the price that crossed,
--                           limit = the alert's limit, below = true for a "below" alert
--       "TRADE_RECORDED"    { kind, item, name, count, gross, fee, net, src, time, day,
--                             realm, faction }
--                           a new entry of YOUR trade record: kind = "sold" | "bought" |
--                           "returned" | "cancelled" | "outbid" | "given" | "received";
--                           item = itemKey ("1529") or nil when only the name is known;
--                           gross/fee/net in copper (net < 0 for buys); src = "vendor" |
--                           "trade" | nil (auction house mail); realm, faction as in GetMarket;
--                           several can come at once while the mailbox is read
--       "AH_SHOW"           { }                       the auction house opened
--       "AH_CLOSED"         { }                       the auction house closed
--       "SERVER_PRICES_LOADED" { time, itemCount }    once after READY, when server prices
--                           for this market are loaded and switched on (fields as in
--                           GetServerInfo); not sent later - use GetServerInfo then
--     The payload of these (API v3) events is a fresh table per delivery, a copy of
--     Midas' data: changing it changes nothing in Midas. All callbacks of one
--     delivery share it (as for every event since v1) - don't change it. A delivery
--     reaches the callbacks registered when it began and still registered when their
--     turn comes, each once.
--
--   Feature names for Has (sub-features with a dot; unknown -> false); names are
--   lower-case and compared exactly ("PRICES" -> false):
--       v1: prices, history, depth, scanrows, trades, networth, events, import
--       v2: market, intraday, live, server, watchlist, alerts, craftcost, ready
--       v3: server.history, scan.state, scan.request, events.scan, events.alert,
--           events.trade, events.ah, events.server, modules (RegisterModule),
--           modules.ui (MidasAPI.UI - only while the window, Midas_UI, is loaded)
--       v4: tiles (RegisterModule: tile, a tile on the Start page);
--           search.background (BackgroundSearch, since Midas 1.4.2, modern AH only)
--       v5: modules.pages (RegisterModule: itemPages, a module's own chips on the
--           link bars of an item; with the window MidasAPI.UI.API_VERSION = 2:
--           OpenItem, ItemPages, LinkBar);
--           disenchant (GetDisenchantValue, since Midas 1.4.7);
--           tradelog, owned (GetTradeLog, GetOwned, since Midas 1.4.11);
--           watchlist.add, clock (AddToWatchlist, FormatClock, since Midas 1.4.12);
--           since Midas 1.4.9 with the window MidasAPI.UI.API_VERSION = 3: Book
--           (the offer book as a widget)
--
--   MidasAPI.RegisterModule(desc) -> true | false, err, field
--     A module of another addon: its own tab, a tile on the Start page,
--     settings, help entries, /midas commands, item menu rows and event
--     callbacks, declared in one table.
--     Commands and events work at once, also without the window; the window
--     builds the rest when it loads (or at once when it is up). The table is
--     COPIED (later changes to it do nothing), functions stay references.
--     Every callback runs trapped: errors go to the error handler and count,
--     10 errors stop the module for the session (/midas modules reset <id>).
--     A refusal never prints to chat. Unknown fields are ignored. true means
--     every part is built as declared.
--     Texts: at most the characters below and 4 bytes per character,
--     well-formed UTF-8 ("value" otherwise); "|" is shown as it is (doubled:
--     no color or texture codes). Fields:
--       id      string ^[a-z][a-z0-9_]+$, at most 24; not core, ui, midas,
--               ledger, crafting, a /midas verb or a reserved name; once per
--               session. Reserved names (any case, spaces trimmed, also for
--               name, tab.label and settings.group.name): ids and names of the
--               settings groups of Midas, the tabs as labelled, More, Midas,
--               the sections of the Help topic Tabs (M.ModuleReservedNames())
--       name 40, version (string 24 or number), author 40   optional texts
--       api     lowest MidasAPI.API_VERSION the module needs (integer, optional)
--       tab     { label 24, order (number), Build(panel, ui) (required),
--                 Refresh(), OnShow(), OnHide(), Hint (string 200 | function),
--                 nav = { Capture() -> state, Restore(state), Title(state) -> text },
--                 scan = { keys() -> item list, shown() -> bool, btn 24, tip 200 } }
--       tile    (v4) { title 24 (the module's name if left out), sizes (1..3
--                 of 1/"S", 2/"M", 3/"L", once each; all three if left out),
--                 size (one of sizes; the smallest if left out), tall (boolean),
--                 high (boolean, since Midas 1.4.14, Has("tiles.high"): the
--                 player may also pick 2x2 and 2x3, M and L over two rows),
--                 Build(frame, ui) (required), Refresh(frame, width, height) }
--               off the page until the player puts it on (Settings > Interface
--               > Start page, /midas tiles); Build once, Refresh with every
--               fill of the page; both only read and draw (no tab switch, no
--               jump). The title row names the module and opens its tab.
--               Without the window the tile is only checked and kept.
--       settings { group = { name 40, blurb 600 }, options = at most 64 of
--                 { id ^[a-z0-9_]+$ 24, kind switch|seg|slider|button, title 80,
--                   desc 600, sec 80, def, get(), set(v) (switch/seg/slider),
--                   run() (button), btn 24, opts (seg: 1..12 { key, label 24 }),
--                   min, max (slider, min < max), fmt(v), minL, maxL 24,
--                   tags (at most 24, each 40), help (at most 8 lines, 600),
--                   confirm, sub, noReset (boolean), status(), btnShown(),
--                   changed(), hidden(), reset(), live(v), badge 12, cmd 80,
--                   parent (an option of the module listed before) } }
--       help    at most 64 of { id ^[a-z0-9_]+$ 24, title 80, body (string 4000 |
--                 function), kind article|term|cmd|key, cmd 80, badge 12,
--                 tags (24 x 40), go = at most 4 of { label 40, target } };
--                 no "|" in cmd, nor in the title of a cmd entry
--                 target: function | { tab = "<tab>" } | { setting = "<option id>" }
--                 | { cmd = "/..." 80 } | "@<entry id>"  (ids of this module)
--       slash   at most 8 of { verb = "<id>" | "<id>-<word>" (40), help 200 (no "|"), run(rest) }
--       itemMenu at most 8 of { label 40, shown(item) -> bool, run(item) }
--       itemPages (v5) at most 4 of { label 24, short 12, tip 200,
--                 color accent|green|red|blue|teal|mint|purple (purple if left out),
--                 shown(item) -> bool, extra(item) -> text (cut to 16), run(item) }
--               a page of the module for an item: a chip on every link bar
--               Midas shows for an item (Charts, offer book, heat map, your
--               stock, Crafting, the chart cards, a module's own
--               MidasAPI.UI.LinkBar) after Midas' own chips, and a row of the
--               item menu under the module's name. shown and extra only read
--               and are asked with every fill of a bar - keep them cheap;
--               extra is the small text beside the label (a count, a price).
--               run is the player's click: it may open the module's tab.
--               At most 6 module chips on one bar, all modules together; what
--               does not fit a narrow bar stays in the item menu.
--       events at most 24: { [event name of RegisterCallback] = fn(payload) }
--     err (fixed words): "desc" not a table; "id"; "reserved"; "duplicate" the
--       id (or an option / entry / verb id inside) is taken; "limit" 32 modules
--       this session; "api" newer than this Midas; "type" a field of the wrong
--       type; "missing" a required field; "long" a text over its limit or
--       empty; "many" more entries than allowed; "kind" unknown option or entry
--       kind, seg without opts, slider without min < max; "value" a value out
--       of its range (def, link target, parent, number not finite, text not
--       UTF-8, "|" in a command text); "verb" a verb
--       outside the module's name space; "event" an unknown event name.
--       field = where it is ("tab.label", "settings.options[2].def", ...).
--     Items reach shown/run and the event payloads in the form of the getters
--     above (itemKey "1529" or "gr:<id>:<suffix>"). A module gets copies only:
--     no way leads from what it is handed to Midas' own tables.
--
--   MidasAPI.RegisterImportSource(def) -> ok, err
--     Feed YOUR addon's price history INTO Midas. Same contract as the built-in
--     Auctionator/aux sources (see Import.lua): def = { name, Available, Ready,
--     Fingerprint, Keys, Rows }. Merged low=MIN / qty=MAX; your own scans win.
--
-- TSM integration: TSM passes item links to external price sources - the three
-- price getters accept them directly, so the TSM-side registration is just
-- CustomString.RegisterSource("External", "MidasMarket", ..., MidasAPI.GetFairPrice-wrapper).
local ADDON, M = ...

local API = _G.MidasAPI or {}
_G.MidasAPI = API
API.API_VERSION = 5

-- item argument -> archive key ("1529" or "gr:<id>:<suffix>"), nil if unusable
local function keyOf(item)
  local t = type(item)
  if t == "number" then
    if item <= 0 then return nil end
    return tostring(math.floor(item))
  end
  if t ~= "string" or item == "" then return nil end
  local id = item:match("|Hitem:(%d+)") or item:match("^item:(%d+)")
  if id then return id end
  if item:match("^%d+$") then return item end
  if item:match("^gr?:%d+") then                    -- raw archive key (gear)
    -- a suffix number (Auctionator's key on WoW Forever) is filed under its text
    return (M.GearKey and M.GearKey(item)) or item
  end
  return nil
end

local function metricsOf(item)
  if not (M.db and M.GetSeries and M.Metrics) then return nil end
  local key = keyOf(item)
  if not key then return nil end
  local series = M.GetSeries(key)
  if not series then return nil end
  return M.Metrics(series, key), key
end

local function copper(v)
  if not (v and v > 0) then return nil end
  return math.floor(v + 0.5)
end

-- prices of the v2 getters: integer copper, at least 1
local function price(v)
  v = tonumber(v)
  if not (v and v > 0) then return nil end
  v = math.floor(v + 0.5)
  return v < 1 and 1 or v
end

-- item ids from here up are pseudo items of the server data, no real items
local PSEUDO_MIN = 8000000

-- archive key for the v2 getters: nil before login, for unusable arguments
-- and for pseudo items
local function keyV2(item)
  if not M.db then return nil end
  local key = keyOf(item)
  if not key then return nil end
  local id = tonumber(key) or tonumber(key:match("^gr?:(%d+)"))
  if id and id >= PSEUDO_MIN then return nil end
  return key
end

-- Midas day index of a timestamp
local function dayOf(ts)
  if M.DayOf then return M.DayOf(ts) end
  return math.floor((ts - M.C.SCAN_DAY_0) / 86400)
end

-- `hours` -> the oldest timestamp kept, nil = no limit
local function sinceOf(hours)
  if type(hours) == "number" and hours > 0 then return time() - hours * 3600 end
  return nil
end

-- Status ---------------------------------------------------------------------
function API.IsReady()
  return M.db ~= nil
end

-- what this Midas offers; reserved names stay false until they arrive
local FEATURES = {
  prices = true, history = true, depth = true, scanrows = true, trades = true,
  networth = true, events = true, import = true,
  market = true, intraday = true, live = true, server = true, watchlist = true,
  alerts = true, craftcost = true, ready = true,
  ["server.history"] = true, ["scan.state"] = true, ["scan.request"] = true,
  ["events.scan"] = true, ["events.alert"] = true, ["events.trade"] = true,
  ["events.ah"] = true, ["events.server"] = true,
  modules = true,
  tiles = true,
  ["tiles.high"] = true,
  ["modules.pages"] = true,
  disenchant = true,
  tradelog = true, owned = true,
  ["watchlist.add"] = true, clock = true,
  spread = true,
  ["ui.textsize"] = true,
}

-- Background searches ----------------------------------------------------------
-- A module that asks the auction house for an item on its own (a watch that
-- looks every few seconds, a finder that walks through candidates) announces
-- the search here. The answers then leave the docks alone (UI.lua asks
-- M.IsBackgroundSearch before it hands the item to M.AHPick); the live price
-- is taken as always. The mark belongs to the next search of that item and
-- holds for BG_HOLD seconds of answers; any other search of the item - the
-- player's own - takes it away.
local BG_HOLD = 10
local BG_ANNOUNCE = 1        -- seconds an announcement waits for its search
local bgNext, bgNextAt, bgUntil = nil, 0, {}
local bgLastAt              -- when the newest announcement came (M.BackgroundBusy)
local bgHooked = false
local function bgClock() return (GetTime or time)() end

do
  local AH = C_AuctionHouse
  if type(AH) == "table" and hooksecurefunc then
    if type(AH.SendSearchQuery) == "function" then
      bgHooked = pcall(hooksecurefunc, AH, "SendSearchQuery", function(key)
        local id = type(key) == "table" and key.itemID
        if type(id) == "number" then
          -- an announcement whose search never left (an error in between) is
          -- not handed on to a later search of the player
          if bgNext == id and bgClock() - bgNextAt <= BG_ANNOUNCE then
            bgUntil[id] = bgClock() + BG_HOLD
          else
            bgUntil[id] = nil
          end
        end
        bgNext = nil
      end)
    end
    if bgHooked and type(AH.SendSellSearchQuery) == "function" then
      pcall(hooksecurefunc, AH, "SendSellSearchQuery", function(key)
        local id = type(key) == "table" and key.itemID
        if type(id) == "number" then bgUntil[id] = nil end
        bgNext = nil
      end)
    end
  end
end

function API.BackgroundSearch(itemID)
  local id = tonumber(itemID)
  if not (bgHooked and id) then return false end
  bgNext, bgNextAt = id, bgClock()
  bgLastAt = bgNextAt
  return true
end

-- a module announced a search within the last BG_HOLD seconds (a running watch
-- asks every few seconds): a search of Midas' own would end it now
function M.BackgroundBusy()
  return bgLastAt ~= nil and bgClock() - bgLastAt <= BG_HOLD
end

-- the answer for this item belongs to a search a module announced
function M.IsBackgroundSearch(id)
  local u = id and bgUntil[id]
  if not u then return false end
  if bgClock() > u then bgUntil[id] = nil; return false end
  return true
end

function API.Has(feature)
  if feature == "modules.ui" then return type(API.UI) == "table" end   -- only with the window
  if feature == "search.background" then return bgHooked end          -- clients with item searches only
  return type(feature) == "string" and FEATURES[feature] == true
end

function API.GetMarket()
  if not (M.db and M.MarketInfo) then return nil end
  local ok, mk = pcall(M.MarketInfo)
  if not (ok and type(mk) == "table") then return nil end
  return { client = mk.client, region = mk.region, realm = mk.realm, faction = mk.faction, ruleset = mk.ruleset }
end

function API.GetVersion()
  return M.version, API.API_VERSION
end

-- Prices ---------------------------------------------------------------------
function API.GetFairPrice(item)
  local m = metricsOf(item)
  return m and copper(m.fair) or nil
end

function API.GetCurrentPrice(item)
  local m = metricsOf(item)
  return m and copper(m.cur) or nil
end

function API.GetQuickSellPrice(item)
  local m = metricsOf(item)
  return m and copper(m.quick) or nil
end

function API.GetSellOdds(item, ask)
  local m = metricsOf(item)
  if not m then return nil end
  if ask == nil then return m.odds end
  ask = tonumber(ask)
  local o = m.oddsAtFair
  if not (ask and ask > 0 and o and o > 0 and o < 1 and m.fair and m.fair > 0) then return nil end
  -- the model curve: logit(odds) is linear in ln(price) with slope -FAIR_SLOPE,
  -- so (fair, oddsAtFair) reconstructs Metrics' internal curve exactly
  local z = math.log(o / (1 - o)) + (M.C.FAIR_SLOPE or 3) * math.log(m.fair / ask)
  return 1 / (1 + math.exp(-z))
end

function API.GetScore(item)
  local m = metricsOf(item)
  return m and m.score or nil
end

function API.GetMarketInfo(item)
  local m, key = metricsOf(item)
  if not m then return nil end
  return {
    itemKey = key,
    fair = copper(m.fair), current = copper(m.cur), quick = copper(m.quick),
    median = copper(m.med), min = copper(m.min), max = copper(m.max),
    floor7 = copper(m.floor7), base = copper(m.base),
    odds = m.odds, oddsAtFair = m.oddsAtFair, oddsAtQuick = m.oddsAtQuick,
    score = m.score, margin = m.margin, confidence = m.conf, delta = m.delta,
    avgQty = m.avgQty, days = m.days, lastDay = m.lastDay,
    lastSeen = m.lastDay and (m.lastDay * 86400 + M.C.SCAN_DAY_0) or nil,
    liquidity = m.liqLabel, soldPerDay = m.maxPerDay,
  }
end

-- History / archive ----------------------------------------------------------
function API.GetHistory(item, days)
  if not (M.db and M.GetSeries) then return nil end
  local key = keyOf(item)
  local series = key and M.GetSeries(key)
  if not series then return nil end
  local minDay = (type(days) == "number" and days > 0) and (M.GetScanDay() - days) or nil
  local out = {}
  for d, v in pairs(series) do
    if v.low and (not minDay or d > minDay) then
      out[#out + 1] = { day = d, time = d * 86400 + M.C.SCAN_DAY_0, low = v.low, qty = v.qty or 0, last = v.cur }
    end
  end
  table.sort(out, function(a, b) return a.day < b.day end)
  return out
end

function API.GetItemKeys(plain)
  if not (M.db and M.IterItems) then return {} end
  local out = {}
  for key in pairs(M.IterItems()) do
    if not plain or tonumber(key) then out[#out + 1] = key end
  end
  table.sort(out)
  return out
end

-- Supply ladder -----------------------------------------------------------------
function API.GetDepth(item)
  if not (M.db and M.GetDepth) then return nil end
  local key = keyOf(item)
  local id = key and (tonumber(key) or tonumber(key:match("^gr?:(%d+)")))
  local d = id and M.GetDepth(id)
  if not d then return nil end
  local levels = {}
  for i, l in ipairs(d.levels) do
    levels[i] = { price = l.price, qty = l.qty, auctions = l.auctions, cum = l.cum }
  end
  return { ts = d.ts, units = d.units, listed = d.listed, auctions = d.auctions, levels = levels }
end

function API.GetSpread(item)
  if not (M.db and M.SpreadOfBook) then return nil end
  local key = keyOf(item)
  local id = key and tonumber(key)
  if not id then return nil end
  local q, day = M.SpreadOfBook(id)
  if not q then return nil end
  return { day = day, time = day * 86400 + M.C.SCAN_DAY_0, p25 = q[1], p50 = q[2], p75 = q[3], p95 = q[4] }
end

-- tick: the copy for the companion app is made over several frames (M.Work)
function M.DepthSnapshot(tick)
  -- the stored book (Data.lua: compact strings since 1.3.8, the old tables
  -- until the first full scan or the move at login)
  local d = M.BookOf and M.BookOf()
  if not (d and d.items) then return nil end
  local mk, ts = d.market or {}, d.ts
  local items, ids = {}, {}
  for id in pairs(d.items) do ids[#ids + 1] = id end
  for k = 1, #ids do
    local id = ids[k]
    if tick then tick() end
    local flat, listed = M.BookFlat(id)
    if flat then
      local lv = {}
      for i = 2, #flat, 3 do lv[#lv + 1] = { price = flat[i], qty = flat[i + 1], auctions = flat[i + 2] } end
      items[id] = { auctions = flat[1], listed = listed, levels = lv }
    end
  end
  return {
    ts = ts,
    market = { client = mk.client, region = mk.region, realm = mk.realm, faction = mk.faction, ruleset = mk.ruleset },
    items = items,
  }
end
function API.GetDepthSnapshot() return M.DepthSnapshot() end

function API.GetLastScanRows()
  local r = M._lastScanRows
  if not (r and type(r.acc) == "table") then return nil end
  local mk = r.market or {}
  local items = {}
  for id, a in pairs(r.acc) do
    local low = type(a) == "table" and tonumber(a.low)
    if type(id) == "number" and low and low > 0 then
      low = math.floor(low)
      items[id] = { low = low < 1 and 1 or low, qty = math.max(0, math.floor(tonumber(a.qty) or 0)) }
    end
  end
  return {
    ts = r.ts, depth = false,
    market = { client = mk.client, region = mk.region, realm = mk.realm, faction = mk.faction, ruleset = mk.ruleset },
    items = items,
  }
end

function API.GetLastScanDay()
  if not (M.db and M.LastScanDay) then return nil end
  local d = M.LastScanDay()
  if d and d >= 0 then return d end
  return nil
end

function API.GetLastScanTime()
  return M.db and M.db.config and M.db.config.lastIngest or nil
end

-- Own trade record ------------------------------------------------------------
function API.GetTradeStats(item)
  if not M.db then return nil end
  local key = keyOf(item)
  if not key then return nil end
  local soldN, retN = 0, 0
  if M.OutcomeCounts then soldN, retN = M.OutcomeCounts(key) end
  local avgBuy, boughtUnits, medSell, soldListings, soldPerDay
  if M.RealizedBuy then avgBuy, boughtUnits = M.RealizedBuy(key) end
  if M.RealizedSell then medSell, soldListings, soldPerDay = M.RealizedSell(key) end
  local out = {
    itemKey = key,
    sold = soldN, expired = retN,
    sellThrough = (soldN + retN) > 0 and soldN / (soldN + retN) or nil,
    avgBuyPrice = copper(avgBuy), boughtUnits = boughtUnits or 0,
    medianSellPrice = copper(medSell),
    soldListings = soldListings or 0, soldPerDay = soldPerDay or 0,
  }
  if M.Sellability then
    -- the rating is keyed by item name, not by archive key
    local tk = M.TradeKeyForID and M.TradeKeyForID(key)
    local ok, s = pcall(M.Sellability, tk or key)
    if ok and s then out.sellability, out.sellRate = s.label, s.rate end
  end
  return out
end

-- one item, an array of items or nil (all) -> set of item ids, nil = all; false = unusable
local function idSet(item)
  if item == nil then return nil end
  local set = {}
  for _, it in ipairs(type(item) == "table" and item or { item }) do
    local key = keyOf(it)
    local id = key and (tonumber(key) or tonumber(key:match("^gr?:(%d+)")))
    if id then set[id] = true end
  end
  return next(set) ~= nil and set or false
end

function API.GetTradeLog(item, days)
  if not (M.db and M.RealmKey and M.GetScanDay) then return nil end
  local set = idSet(item)
  if set == false then return nil end
  local realm, out = M.RealmKey(), {}
  local from = tonumber(days) and M.GetScanDay() - math.floor(tonumber(days)) + 1 or -math.huge
  local t = M.db.trade
  if type(t) ~= "table" then return out end
  local function add(id, day, e)
    e.item, e.day, e.time = id and tostring(id) or nil, day, day * 86400 + M.C.SCAN_DAY_0
    out[#out + 1] = e
  end
  for _, e in ipairs(t.log or {}) do
    if e.realm == realm and e.day and e.day >= from then
      -- a sale mail names its item only: the id comes from the names Midas knows
      local id = e.id
      if not id and e.name then
        id = (t.nameIndex and t.nameIndex[e.name:lower()]) or (M.NameToID and M.NameToID(e.name)) or nil
      end
      if not set or (id and set[id]) then
        add(id, e.day, { kind = e.kind, count = e.count or 0, gross = e.gross or 0, fee = e.fee or 0,
                         net = e.net or 0, src = e.src })
      end
    end
  end
  local vend = type(t.vend) == "table" and t.vend[realm]
  for day, items in pairs(type(vend) == "table" and vend or {}) do
    if day >= from then
      for id, r in pairs(items) do
        if (not set or set[id]) and (r.q or 0) > 0 and (r.g or 0) > 0 then
          add(id, day, { kind = "vendor", count = r.q, gross = r.g, fee = 0, net = r.g, src = "vendor" })
        end
      end
    end
  end
  for i, e in ipairs(out) do e.n = i end      -- table.sort is not stable
  table.sort(out, function(a, b)
    if a.day ~= b.day then return a.day < b.day end
    return a.n < b.n
  end)
  for _, e in ipairs(out) do e.n = nil end
  return out
end

function API.GetOwned(item)
  local key = keyV2(item)
  local id = key and tonumber(key)
  if not (id and M.OwnedQty and M.db.chars) then return nil end
  local out = { total = M.OwnedQty(id), listed = 0, transit = 0, sold = 0, soldGold = 0 }
  for _, c in pairs(M.db.chars) do
    if not c.dead and (not M.CharInScope or M.CharInScope(c)) then
      local a = c.auctions and c.auctions[id]
      if a then out.listed = out.listed + (a.qty or 0) end
      local p = c.pending and c.pending[id]
      if p then out.transit = out.transit + math.max(0, (p.qty or 0) - (p.inMail or 0)) end
      for _, s in ipairs({ c.sold and c.sold[id] or false, c.soldMail and c.soldMail[id] or false }) do
        if s then out.sold, out.soldGold = out.sold + (s.qty or 0), out.soldGold + (s.gold or 0) end
      end
    end
  end
  out.total = out.total + out.transit
  local me = M.CharKey and M.db.chars[M.CharKey()]
  out.mailTime = me and me.mailTs or nil
  return out
end

-- Net worth -------------------------------------------------------------------
function API.GetNetWorth()
  if not (M.db and M.NetWorth) then return nil end
  local nw = M.NetWorth()
  if not nw then return nil end
  local chars = {}
  for _, c in pairs(nw.chars or {}) do
    chars[#chars + 1] = { name = c.name, total = c.total, money = c.money,
                          items = c.items, auctions = c.auctions }
  end
  table.sort(chars, function(a, b) return (a.total or 0) > (b.total or 0) end)
  local grave = {}
  for i, g in ipairs(nw.grave or {}) do
    grave[i] = { name = g.name, total = g.total, diedAt = g.deadTs }
  end
  return {
    total = nw.total, money = nw.money, items = nw.itemsTotal, auctions = nw.auctionsTotal,
    graveyard = nw.graveTotal, graveyardCount = nw.graveCount,
    characters = chars, graveyardChars = grave,
  }
end

-- Intraday and live prices ----------------------------------------------------
function API.GetIntraday(item, hours)
  local key = keyV2(item)
  if not (key and key:match("^%d+$") and M.IntraList) then return nil end
  local ok, list = pcall(M.IntraList, key)        -- damaged saved data must not raise
  if not (ok and type(list) == "table") then return nil end
  local since = sinceOf(hours)
  local out = {}
  for _, e in ipairs(list) do
    local ts, low = type(e) == "table" and tonumber(e.ts), type(e) == "table" and price(e.low)
    if ts and low and (not since or ts >= since) then
      ts = math.floor(ts)
      out[#out + 1] = { time = ts, day = dayOf(ts), low = low, qty = math.max(0, math.floor(tonumber(e.qty) or 0)) }
    end
  end
  if not out[1] then return nil end
  table.sort(out, function(a, b) return a.time < b.time end)
  return out
end

function API.GetLivePrice(item)
  local key = keyV2(item)
  if not (key and M.LivePrice) then return nil end
  local okE, e = pcall(M.LivePrice, key)
  -- a damaged entry (no table, no numeric time, no price) counts as none
  if not (okE and type(e) == "table" and type(e.ts) == "number") then return nil end
  local low = price(e.p)
  if not low then return nil end
  local ts = math.floor(e.ts)
  local q = tonumber(e.q)
  -- the newest daily row of the item, as Metrics compares it
  local okS, series = false, nil
  if M.GetSeries then okS, series = pcall(M.GetSeries, key) end
  local lastDay
  if okS and type(series) == "table" then
    for d, v in pairs(series) do
      if type(d) == "number" and type(v) == "table" and v.low and (not lastDay or d > lastDay) then lastDay = d end
    end
  end
  local current = false
  if lastDay and M.FreshLive then
    local ok, fl = pcall(M.FreshLive, key, series[lastDay], lastDay)
    current = ok and fl ~= nil
  end
  local listed = false
  if M.LiveListed and M.LastScanDay then
    local ok, ll = pcall(M.LiveListed, e)
    listed = ok and ll == true
  end
  return {
    low = low, qty = q and math.max(0, math.floor(q)) or nil,
    time = ts, day = dayOf(ts), listed = listed, current = current,
  }
end

-- Server prices (Datalink.lua loads after this file: looked up at call time) --
function API.GetServerInfo()
  if not (M.db and M.DatalinkInfo) then return nil end
  local ok, info = pcall(M.DatalinkInfo)
  if not (ok and type(info) == "table") then return nil end
  return {
    enabled = info.prices == true,
    app = info.app,
    checked = info.checked,
    market = info.market,
    time = info.priceTs,
    itemCount = info.priceItems,
  }
end

function API.GetServerIntraday(item, hours)
  local key = keyV2(item)
  if not (key and key:match("^%d+$") and M.ServerIntra) then return nil end
  local ok, list = pcall(M.ServerIntra, key)
  if not (ok and type(list) == "table") then return nil end
  local since = sinceOf(hours)
  local out = {}
  for _, e in ipairs(list) do
    local ts, low = type(e) == "table" and tonumber(e.ts), type(e) == "table" and price(e.low)
    if ts and low and (not since or ts >= since) then
      ts = math.floor(ts)
      out[#out + 1] = {
        time = ts, day = dayOf(ts), low = low, qty = math.max(0, math.floor(tonumber(e.qty) or 0)),
        from = tonumber(e.b0) and math.floor(e.b0) or nil, to = tonumber(e.b1) and math.floor(e.b1) or nil,
      }
    end
  end
  if not out[1] then return nil end
  table.sort(out, function(a, b) return a.time < b.time end)
  return out
end

-- Watchlist and alerts ----------------------------------------------------------
function API.GetWatchlist()
  if not M.db then return nil end
  local cfg = type(M.db.config) == "table" and M.db.config or nil
  -- the stored order as it is (M.WatchGroups would sort and write)
  local groups, known = {}, {}
  if cfg and type(cfg.watchGroups) == "table" then
    for _, g in ipairs(cfg.watchGroups) do
      if type(g) == "string" and not known[g] then
        groups[#groups + 1] = g
        known[g] = true
      end
    end
  end
  local of = cfg and type(cfg.watchGroupOf) == "table" and cfg.watchGroupOf or nil
  local items = {}
  if type(M.db.watch) == "table" then
    for k, v in pairs(M.db.watch) do
      local key = tostring(k)
      local id = tonumber(key) or tonumber(key:match("^gr?:(%d+)"))
      if v == true and not (id and id >= PSEUDO_MIN) then
        local g = of and of[key]
        items[#items + 1] = { itemKey = key, group = (type(g) == "string" and known[g]) and g or nil }
      end
    end
  end
  if not items[1] and not groups[1] then return nil end
  table.sort(items, function(a, b) return a.itemKey < b.itemKey end)
  return { items = items, groups = groups }
end

function API.IsWatched(item)
  local key = keyV2(item)
  if not (key and M.IsWatched and type(M.db.watch) == "table") then return false end
  return M.IsWatched(key) == true
end

function API.AddToWatchlist(items, group)
  if not (M.db and M.WatchAddAll) then return nil, "data" end
  if type(items) ~= "table" then return nil, "items" end
  if group ~= nil and type(group) ~= "string" then return nil, "group" end
  local keys = {}
  for i = 1, #items do
    local key = keyV2(items[i])
    local id = key and (tonumber(key) or tonumber(key:match("^gr?:(%d+)")))
    if key and not (id and id >= PSEUDO_MIN) then keys[#keys + 1] = key end
  end
  local added, known, name = M.WatchAddAll(keys, group)
  if added > 0 or known > 0 then M.Fire("DATA_CHANGED", "watch", true) end
  return added, known, name
end

function API.FormatClock(ts, seconds, tight)
  ts = tonumber(ts)
  if not (ts and M.Clock) then return nil end
  return M.Clock(ts, seconds and true or nil, tight and true or nil)
end

function API.GetAlerts()
  if not (M.db and M.RealmKey) then return nil end
  local al = type(M.db.alerts) == "table" and M.db.alerts[M.RealmKey()]
  if type(al) ~= "table" then return nil end
  local out, n = {}, 0
  for k, a in pairs(al) do
    local key = tostring(k)
    local id = tonumber(key) or tonumber(key:match("^gr?:(%d+)"))
    if type(a) == "table" and not (id and id >= PSEUDO_MIN) then
      local below, above = price(a.below), price(a.above)
      if below or above then
        out[key] = {
          below = below, above = above,
          belowFired = a.bFired == true, aboveFired = a.aFired == true,
          belowAt = tonumber(a.bTs), aboveAt = tonumber(a.aTs),
        }
        n = n + 1
      end
    end
  end
  if n == 0 then return nil end
  return out
end

-- Crafting ----------------------------------------------------------------------
function API.GetCraftCost(item)
  local key = keyV2(item)
  if not (key and key:match("^%d+$") and M.CraftCost) then return nil end
  local ok, cc = pcall(M.CraftCost, tonumber(key))
  if not (ok and type(cc) == "table") then return nil end
  local now, fair = price(cc.now), price(cc.fair)
  if not (now or fair) then return nil end
  -- the recipe behind `now`, behind `fair` when there is no now
  local rec
  if now then rec = cc.rec else rec = cc.fairRec end
  if type(rec) ~= "table" then rec = nil end
  return {
    now = now, fair = fair, complete = cc.complete == true,
    spellID = rec and tonumber(rec.spell) or nil,
    yield = rec and tonumber(rec.yield) or nil,
  }
end

-- Disenchanting -----------------------------------------------------------------
-- a copy of M.DisenchantValue: materials by itemKey, prices as integer copper
function API.GetDisenchantValue(item)
  local key = keyV2(item)
  if not (key and M.DisenchantValue) then return nil end
  local id = tonumber(key) or tonumber(key:match("^gr?:(%d+)"))
  if not id then return nil end
  local ok, dv = pcall(M.DisenchantValue, id)
  if not (ok and type(dv) == "table") then return nil end
  local results = {}
  if type(dv.results) == "table" then
    for _, r in ipairs(dv.results) do
      local rid = type(r) == "table" and tonumber(r.id)
      if rid and rid > 0 then
        results[#results + 1] = {
          item = tostring(math.floor(rid)), chance = tonumber(r.chance) or 0,
          lo = tonumber(r.lo) or 0, hi = tonumber(r.hi) or 0, now = price(r.now), fair = price(r.fair),
        }
      end
    end
  end
  local best = dv.best
  if best ~= "disenchant" and best ~= "sell" and best ~= "vendor" then best = nil end
  return {
    now = price(dv.now), fair = price(dv.fair), complete = dv.complete == true,
    vendor = math.max(0, math.floor((tonumber(dv.vendor) or 0) + 0.5)), best = best,
    quality = tonumber(dv.quality), ilvl = tonumber(dv.ilvl), results = results,
  }
end

-- Server history ----------------------------------------------------------------
function API.GetServerHistory(item, days)
  local key = keyV2(item)
  if not (key and key:match("^%d+$") and M.ServerHistory) then return nil end
  local ok, list = pcall(M.ServerHistory, key)
  if not (ok and type(list) == "table") then return nil end
  local minDay
  if type(days) == "number" and days > 0 and M.GetScanDay then minDay = M.GetScanDay() - days end
  local out = {}
  for _, e in ipairs(list) do
    local d, low = type(e) == "table" and tonumber(e.day), type(e) == "table" and price(e.low)
    if d and low and (not minDay or d > minDay) then
      d = math.floor(d)
      out[#out + 1] = { day = d, time = d * 86400 + M.C.SCAN_DAY_0, low = low,
                        qty = math.max(0, math.floor(tonumber(e.qty) or 0)) }
    end
  end
  if not out[1] then return nil end
  table.sort(out, function(a, b) return a.day < b.day end)
  return out
end

-- Scan state and scan requests --------------------------------------------------
local SCAN_KINDS = { full = true, quick = true, price = true }
local REQUEST_ITEMS_MAX = 500          -- what the footer's Quick Scan takes at most

-- the newest SCAN_PROGRESS of the running scan (bus subscriber at the end)
local scanFrac, scanLabel

local function scanKind()
  local k = M.scanKind
  return SCAN_KINDS[k] and k or nil
end

function API.GetScanState()
  if not M.db then return nil end
  local active = M.scanning == true
  local cooldown = 0
  if M.ScanCooldown then
    local ok, left = pcall(M.ScanCooldown)
    left = ok and tonumber(left)
    if left and left > 0 then cooldown = math.ceil(left) end
  end
  return {
    active = active,
    kind = active and scanKind() or nil,
    frac = active and scanFrac or nil,
    label = active and scanLabel or nil,
    ahOpen = M.AHOpen == true,
    cooldown = cooldown,
  }
end

-- the item ids of RequestScan's `items`: nil when the list is not a plain
-- array of 1..REQUEST_ITEMS_MAX usable item ids (gear keys and pseudo items
-- count as unusable)
local function requestIds(items)
  if type(items) ~= "table" then return nil end
  local n = #items
  if n < 1 or n > REQUEST_ITEMS_MAX then return nil end
  local seen = 0
  for k in pairs(items) do
    if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then return nil end
    seen = seen + 1
  end
  if seen ~= n then return nil end
  local ids = {}
  for i = 1, n do
    local v = items[i]
    if type(v) ~= "number" and type(v) ~= "string" then return nil end
    local key = keyV2(v)
    if not (key and key:match("^%d+$")) then return nil end
    ids[i] = tonumber(key)
  end
  return ids
end

-- the full snapshot is possible now (modern AH: the replicate cooldown;
-- classic AH: the mass query)
local function fullReady()
  if M.ScanCooldown then
    local ok, left = pcall(M.ScanCooldown)
    return not (ok and tonumber(left) and left > 0)
  end
  if CanSendAuctionQuery then
    local ok, canQuery, canMass = pcall(CanSendAuctionQuery)
    if ok and ((not canQuery) or canMass == false) then return false end
  end
  return true
end

-- this client can run the kind of scan at all
local function kindSupported(kind)
  local AH = C_AuctionHouse
  if kind == "full" then return M.Scan ~= nil end
  if not (M.MODERN_AH and AH) then return false end
  if kind == "price" then
    return M.PriceScan ~= nil and AH.SendBrowseQuery ~= nil and AH.RequestMoreBrowseResults ~= nil
  end
  return M.ItemsScan ~= nil and AH.SearchForItemKeys ~= nil and AH.GetBrowseResults ~= nil
end

-- Brakes on scans other addons ask for (state kept by the bus subscribers at
-- the end of the file): a request inside a scan event's callback is "busy";
-- one within REQUEST_GAP seconds of the end of the last requested scan, of a
-- scan the player's own search stopped, or within SEARCH_GAP seconds of the
-- player's own search (ScannerModern.lua M._userSearchAt / M._userAbortAt) is
-- "fresh" - so an addon that asks again from SCAN_STOPPED neither loops nor
-- runs over the player's searches.
local REQUEST_GAP = 60
local SEARCH_GAP = 10
local scanDelivery = 0                  -- > 0 while a scan event goes out
local stopKind, stopToken               -- a finished scan whose SCAN_STOPPED is due
local requestedEnd                      -- clock time the last requested scan ended
local requesting = false                -- RequestScan is starting a scan right now

local function clock() return (GetTime and GetTime()) or time() end

local function since(t)
  t = tonumber(t)
  return t and (clock() - t) or math.huge
end

local function tooSoon()
  return since(requestedEnd) < REQUEST_GAP or since(M._userAbortAt) < REQUEST_GAP
    or since(M._userSearchAt) < SEARCH_GAP
end

-- start one scan for RequestScan: the SCAN_STARTED it causes is marked as asked for
local function startRequested(fn, ...)
  requesting = true
  local ok, a, b = pcall(fn, ...)
  requesting = false
  return ok, a, b
end

function API.RequestScan(kind, items)
  if kind == nil then kind = "full" end
  if not SCAN_KINDS[kind] then return false, "invalid" end
  if not kindSupported(kind) then return false, "unsupported" end
  if not (M.db and M.AHOpen) then return false, "closed" end
  -- busy also while the last scan's SCAN_COMPLETE / SCAN_STOPPED are still due
  -- (e.g. a request from PRICE_ALERT while a scan is being stored)
  if M.scanning or scanDelivery > 0 or requesting or stopToken then return false, "busy" end
  if kind == "price" and M._priceScan then return false, "busy" end
  local ids
  if items ~= nil then
    if kind ~= "quick" then return false, "invalid" end
    ids = requestIds(items)
    if not ids then return false, "invalid" end
  end
  if kind == "full" then
    if not fullReady() then return false, "cooldown" end
    if tooSoon() then return false, "fresh" end
    -- the snapshot uses up the client's lock for 15 minutes: the player sees who asked
    M.Print("another addon asked for a full scan.")
    local ok, err = startRequested(M.Scan, false)
    if not ok then
      -- the game refused the request: leave no scan half started
      if M.scanning and M.AbortScan then pcall(M.AbortScan) end
      geterrorhandler()(err)
      return false, "unsupported"
    end
    if M.scanning then return true end
    return false, "unsupported"
  end
  if tooSoon() then return false, "fresh" end
  if kind == "price" then
    local ok, started, why = startRequested(M.PriceScan, true)
    if not ok then geterrorhandler()(started); return false, "unsupported" end
    if started then return true end
    if why == "fresh" then return false, "fresh" end
    return false, "unsupported"
  end
  -- quick: the footer's Quick Scan, for the given items or the player's own;
  -- quiet: a refusal comes back as the reason, never as a chat line
  local opts
  if ids then
    opts = { label = "Items", what = "items", quiet = true }
  else
    ids = M.QuickItemKeys and M.QuickItemKeys() or {}
    opts = { label = "Your items", what = "items", quiet = true }
  end
  if not ids[1] then return false, "empty" end
  local ok, started, why = startRequested(M.ItemsScan, ids, opts)
  if not ok then geterrorhandler()(started); return false, "unsupported" end
  if started then return true end
  if why == "busy" or why == "closed" or why == "unsupported" then return false, why end
  return false, "empty"
end

-- Callbacks -------------------------------------------------------------------
local callbacks = {}

-- READY: fired once per session after PLAYER_LOGIN, when the saved data is
-- loaded. A callback registered after that is called at once instead.
local readyFired = false

local function readyPayload()
  return { version = M.version, api = API.API_VERSION }
end

function API.RegisterCallback(event, fn)
  if type(event) ~= "string" or type(fn) ~= "function" then return false end
  if event == "READY" and readyFired then
    local ok, err = pcall(fn, event, readyPayload())
    if not ok then geterrorhandler()(err) end
    return true
  end
  callbacks[event] = callbacks[event] or {}
  callbacks[event][fn] = true
  return true
end

function API.UnregisterCallback(event, fn)
  local t = callbacks[event]
  if t then t[fn] = nil end
end

-- a scan whose SCAN_STOPPED waits for its SCAN_COMPLETE (bus subscribers below)
local flushScanStop

-- internal: Data/Logic/Import call this at their completion points. A broken
-- foreign callback must never break Midas -> trapped, routed to the error frame.
-- payload may be a function that builds it (the events added with API v3): it
-- runs once per delivery, so the payload is a fresh copy of Midas' data that no
-- callback can use to change Midas; the callbacks of that delivery share it, as
-- they share a table payload, which goes out as it is (since v1).
-- A delivery goes to the callbacks registered when it began and still
-- registered when their turn comes (each once; a new one hears the next event).
-- While a scan event goes out, MidasAPI.RequestScan answers "busy".
local SCAN_EVENT = { SCAN_STARTED = true, SCAN_PROGRESS = true, SCAN_STOPPED = true, SCAN_COMPLETE = true }

function M.FireAPIEvent(event, payload)
  local t = callbacks[event]
  if t and next(t) ~= nil then
    local fns = {}
    for fn in pairs(t) do fns[#fns + 1] = fn end
    if type(payload) == "function" then payload = payload() end
    local guard = SCAN_EVENT[event]
    if guard then scanDelivery = scanDelivery + 1 end
    for _, fn in ipairs(fns) do
      if t[fn] then
        local ok, err = pcall(fn, event, payload)
        if not ok then
          -- a handler that throws itself must not leave scanDelivery up
          local okH, handler = pcall(geterrorhandler)
          if okH and type(handler) == "function" then pcall(handler, err) end
        end
      end
    end
    if guard then scanDelivery = scanDelivery - 1 end
  end
  -- a stored full or price scan: its SCAN_STOPPED comes right after this
  if event == "SCAN_COMPLETE" and flushScanStop then flushScanStop() end
end

-- own frame: on PLAYER_LOGIN, one frame later (Core.lua has loaded the saved
-- data by then), READY goes out once - only when the data is there. Every
-- subscriber gets a payload of its own, trapped like M.FireAPIEvent.
local function fireReady()
  if readyFired or not M.db then return end
  readyFired = true
  local t = callbacks.READY
  if t then
    -- a snapshot: a callback may unregister one that has not run yet
    local fns = {}
    for fn in pairs(t) do fns[#fns + 1] = fn end
    for _, fn in ipairs(fns) do
      if t[fn] then
        local ok, err = pcall(fn, "READY", readyPayload())
        if not ok then geterrorhandler()(err) end
      end
    end
  end
  callbacks.READY = nil                  -- never fired again
  -- the server prices of this market came with the addon (Prices.lua):
  -- said once, right after READY
  if M.ServerPricesLoaded then
    local ok, ts, n = pcall(M.ServerPricesLoaded)
    ts = ok and tonumber(ts)
    if ts then
      ts, n = math.floor(ts), math.max(0, math.floor(tonumber(n) or 0))
      M.FireAPIEvent("SERVER_PRICES_LOADED", function() return { time = ts, itemCount = n } end)
    end
  end
end

if CreateFrame then
  local readyFrame = CreateFrame("Frame")
  readyFrame:RegisterEvent("PLAYER_LOGIN")
  local loginSeen = false
  readyFrame:SetScript("OnEvent", function(self, event)
    if event ~= "PLAYER_LOGIN" or loginSeen then return end
    loginSeen = true
    if C_Timer and C_Timer.After then
      C_Timer.After(0, fireReady)
    else
      -- no timer API: the next frame update, once
      self:SetScript("OnUpdate", function(f)
        f:SetScript("OnUpdate", nil)
        fireReady()
      end)
    end
  end)
end

-- Import bridge ---------------------------------------------------------------
function API.RegisterImportSource(def)
  if type(def) ~= "table" or type(def.name) ~= "string"
     or type(def.Available) ~= "function" or type(def.Ready) ~= "function"
     or type(def.Fingerprint) ~= "function" or type(def.Keys) ~= "function"
     or type(def.Rows) ~= "function" then
    return false, "need { name, Available, Ready, Fingerprint, Keys, Rows } - see Import.lua"
  end
  M.RegisterImportSource(def)
  return true
end

-- Modules ---------------------------------------------------------------------
-- MidasAPI.RegisterModule (contract at the top of this file). The base checks
-- and copies the table, makes the module's handle (Core.lua "Module handles"),
-- registers its commands and event callbacks at once and queues the rest in
-- M.moduleQueue; M.Fire("MODULE_REGISTERED", id) tells the window, whose
-- Modules.lua builds tab, settings, help and item menu rows from the queue.
local MODULE_MAX = 32
local LIM = { options = 64, help = 64, slash = 8, itemMenu = 8, events = 24, tags = 24, opts = 12,
              helpLines = 8, go = 4, itemPages = 4 }
-- chip colors a module may name (the theme's keys; the base has no theme to ask)
local PAGE_COLORS = { accent = true, green = true, red = true, blue = true, teal = true, mint = true, purple = true }
local RESERVED_ID = { core = true, ui = true, midas = true, ledger = true, crafting = true }
-- verbs of the window files: reserved even before (or without) the window loads
local UI_VERBS = { "keys", "discord", "news", "set", "settings", "options", "config", "ttchart", "timer",
                   "scanbtn", "tree", "help", "modules", "api", "tabs", "tiles" }
local API_EVENTS = { SCAN_COMPLETE = true, ANALYSIS_COMPLETE = true, IMPORT_COMPLETE = true, READY = true,
                     SCAN_STARTED = true, SCAN_PROGRESS = true, SCAN_STOPPED = true, PRICE_ALERT = true,
                     TRADE_RECORDED = true, AH_SHOW = true, AH_CLOSED = true, SERVER_PRICES_LOADED = true }
local OPTION_KINDS = { switch = true, seg = true, slider = true, button = true }
local HELP_KINDS = { article = true, term = true, cmd = true, key = true }
-- a name as the player reads it: no space other than ASCII (no-break, thin,
-- zero-width ...), no space at either end, one space inside, any case
local function normName(v)
  v = v:gsub("\194\160", " "):gsub("\225\154\128", " "):gsub("\225\160\142", "")
  v = v:gsub("\226\128[\128-\138\168\169\175]", " "):gsub("\226\128[\139-\141]", "")
  v = v:gsub("\226\129\159", " "):gsub("\226\129\160", ""):gsub("\227\128\128", " "):gsub("\239\187\191", "")
  v = v:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
  return v:lower()
end
-- names a module may not take as id, name, tab label or settings group name
-- (compared by normName): what the window shows as its own where a module's
-- name stands beside it - the ids and names of its settings groups, the tabs
-- (also as labelled, "(beta)"), "More", "Midas" and the sections of the Help
-- topic "Tabs" (where a module's help goes). The base cannot ask the window (it
-- may load later or not at all), so the list is written out here; a test
-- compares it with the window's registries.
local RESERVED_NAMES = {
  -- settings groups: ids and names
  "ui", "tip", "ah", "chart", "fair", "feat", "share", "adv",
  "interface", "tooltips", "auction house", "charts", "fair price", "features", "data sharing", "advanced",
  -- tabs
  "start", "watchlist", "net worth", "trades", "ledger", "ledger (beta)", "crafting", "crafting (beta)",
  "settings", "help", "more", "midas",
  -- sections of the Help topic "Tabs"
  "the window",
}
local RESERVED_NAME = {}
for _, n in ipairs(RESERVED_NAMES) do RESERVED_NAME[normName(n)] = true end
function M.ModuleReservedNames()
  local out = {}
  for i, n in ipairs(RESERVED_NAMES) do out[i] = n end
  return out
end
function M.ModuleNameReserved(v)
  return type(v) == "string" and RESERVED_NAME[normName(v)] == true
end
local nModules = 0
M.moduleQueue = M.moduleQueue or {}

-- characters of a UTF-8 string
local function chars(s)
  local n = 0
  for _ in s:gmatch("[^\128-\191]") do n = n + 1 end
  return n
end

-- s is well-formed UTF-8 (no stray or missing continuation bytes, no
-- overlong two-byte forms, nothing above U+10FFFF)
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

local function finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end

-- a refusal: thrown as a table inside the check, returned as false, word, field
local REFUSAL = {}
local function refuse(word, field) error(setmetatable({ word = word, field = field }, REFUSAL), 0) end

-- raw reads only: a metatable of the caller's table never runs here
local function get(t, k) return rawget(t, k) end

-- a text of a module: at most max characters and 4 x max bytes, well-formed
-- UTF-8; "|" comes back doubled, so no color or texture code reaches the
-- window (the limit counts the text as given)
local function plainText(v, field, max, emptyOk)
  if type(v) ~= "string" then refuse("type", field) end
  if #v > 4 * max then refuse("long", field) end
  if not utf8ok(v) then refuse("value", field) end
  if (v == "" and not emptyOk) or chars(v) > max then refuse("long", field) end
  return (v:gsub("|", "||"))
end

local function text(t, k, field, max, required)
  local v = get(t, k)
  if v == nil then
    if required then refuse("missing", field) end
    return nil
  end
  return plainText(v, field, max)
end

-- a name Midas uses itself (see normName) -> "reserved"
local function notReserved(v, field)
  if v and RESERVED_NAME[normName(v)] then refuse("reserved", field) end
  return v
end

-- a text that goes into the chat line or is shown as a command: no "|" at all
local function noPipe(t, k, field)
  local v = get(t, k)
  if type(v) == "string" and v:find("|", 1, true) then refuse("value", field) end
end

local function fn(t, k, field, required)
  local v = get(t, k)
  if v == nil then
    if required then refuse("missing", field) end
    return nil
  end
  if type(v) ~= "function" then refuse("type", field) end
  return v
end

local function flag(t, k, field)
  local v = get(t, k)
  if v ~= nil and type(v) ~= "boolean" then refuse("type", field) end
  return v
end

local function tbl(t, k, field)
  local v = get(t, k)
  if v ~= nil and type(v) ~= "table" then refuse("type", field) end
  return v
end

-- the array part of t, at most max entries
local function list(t, field, max)
  local out, i = {}, 1
  while true do
    local v = rawget(t, i)
    if v == nil then break end
    if i > max then refuse("many", field) end
    out[i] = v
    i = i + 1
  end
  return out
end

local function localId(t, field)
  local v = get(t, "id")
  if v == nil then refuse("missing", field) end
  if type(v) ~= "string" then refuse("type", field) end
  if #v > 24 or not v:match("^[a-z0-9_]+$") then refuse("id", field) end
  return v
end

local function tagList(t, field)
  local v = get(t, "tags")
  if v == nil then return nil end
  if type(v) == "string" then v = { v } end
  if type(v) ~= "table" then refuse("type", field) end
  local out = {}
  for i, s in ipairs(list(v, field, LIM.tags)) do
    out[i] = plainText(s, field .. "[" .. i .. "]", 40)
  end
  return out
end

local function checkTab(t)
  local c = {}
  c.label = notReserved(text(t, "label", "tab.label", 24), "tab.label")
  local order = get(t, "order")
  if order ~= nil then
    if type(order) ~= "number" then refuse("type", "tab.order") end
    if not finite(order) then refuse("value", "tab.order") end
  end
  c.order = order
  c.Build = fn(t, "Build", "tab.Build", true)
  c.Refresh = fn(t, "Refresh", "tab.Refresh")
  c.OnShow = fn(t, "OnShow", "tab.OnShow")
  c.OnHide = fn(t, "OnHide", "tab.OnHide")
  local hint = get(t, "Hint")
  if type(hint) == "string" then c.Hint = text(t, "Hint", "tab.Hint", 200)
  elseif hint ~= nil then c.Hint = fn(t, "Hint", "tab.Hint") end
  local nav = tbl(t, "nav", "tab.nav")
  if nav then
    c.nav = { Capture = fn(nav, "Capture", "tab.nav.Capture"), Restore = fn(nav, "Restore", "tab.nav.Restore"),
              Title = fn(nav, "Title", "tab.nav.Title") }
  end
  local scan = tbl(t, "scan", "tab.scan")
  if scan then
    c.scan = { keys = fn(scan, "keys", "tab.scan.keys", true), shown = fn(scan, "shown", "tab.scan.shown"),
               btn = text(scan, "btn", "tab.scan.btn", 24), tip = text(scan, "tip", "tab.scan.tip", 200) }
  end
  return c
end

local TILE_SIZES = { [1] = 1, [2] = 2, [3] = 3, S = 1, M = 2, L = 3 }

local function tileSize(v, field)
  local n = TILE_SIZES[v]
  if n == nil then
    if type(v) ~= "number" and type(v) ~= "string" then refuse("type", field) end
    refuse("value", field)
  end
  return n
end

local function checkTile(t)
  local c = {}
  c.title = text(t, "title", "tile.title", 24)
  local sizes = get(t, "sizes")
  local set = {}
  if sizes == nil then
    set = { true, true, true }
  else
    if type(sizes) ~= "table" then refuse("type", "tile.sizes") end
    local l = list(sizes, "tile.sizes", 3)
    if #l == 0 then refuse("missing", "tile.sizes") end
    for i, v in ipairs(l) do
      local n = tileSize(v, "tile.sizes[" .. i .. "]")
      if set[n] then refuse("duplicate", "tile.sizes[" .. i .. "]") end
      set[n] = true
    end
  end
  c.sizes = {}
  for n = 1, 3 do if set[n] then c.sizes[#c.sizes + 1] = n end end
  local size = get(t, "size")
  if size ~= nil then
    size = tileSize(size, "tile.size")
    if not set[size] then refuse("value", "tile.size") end
  end
  c.size = size or c.sizes[1]
  c.tall = flag(t, "tall", "tile.tall") == true
  c.high = flag(t, "high", "tile.high") == true
  c.Build = fn(t, "Build", "tile.Build", true)
  c.Refresh = fn(t, "Refresh", "tile.Refresh")
  return c
end

local OPT_TEXTS = { { "title", 80 }, { "desc", 600 }, { "sec", 80 }, { "btn", 24 }, { "minL", 24 }, { "maxL", 24 },
                    { "badge", 12 }, { "cmd", 80 } }
local OPT_FUNCS = { "get", "set", "run", "fmt", "status", "btnShown", "changed", "hidden", "reset", "live" }

local function checkOption(o, f)
  local c = { id = localId(o, f .. ".id") }
  local kind = get(o, "kind")
  if kind == nil then refuse("missing", f .. ".kind") end
  if not OPTION_KINDS[kind] then refuse("kind", f .. ".kind") end
  c.kind = kind
  for _, tx in ipairs(OPT_TEXTS) do c[tx[1]] = text(o, tx[1], f .. "." .. tx[1], tx[2]) end
  for _, k in ipairs(OPT_FUNCS) do c[k] = fn(o, k, f .. "." .. k) end
  for _, k in ipairs({ "confirm", "sub", "noReset" }) do c[k] = flag(o, k, f .. "." .. k) end
  c.tags = tagList(o, f .. ".tags")
  local help = get(o, "help")
  if help ~= nil then
    if type(help) ~= "table" then refuse("type", f .. ".help") end
    c.help = {}
    for i, ln in ipairs(list(help, f .. ".help", LIM.helpLines)) do
      c.help[i] = plainText(ln, f .. ".help[" .. i .. "]", 600, true)
    end
  end
  local parent = get(o, "parent")
  if parent ~= nil then
    if type(parent) ~= "string" then refuse("type", f .. ".parent") end
    c.parent = parent
  end
  if kind == "button" then
    if not c.run then refuse("missing", f .. ".run") end
  else
    if not c.get then refuse("missing", f .. ".get") end
    if not c.set then refuse("missing", f .. ".set") end
  end
  if kind == "seg" then
    local opts = get(o, "opts")
    if opts == nil then refuse("kind", f .. ".opts") end
    if type(opts) ~= "table" then refuse("type", f .. ".opts") end
    c.opts = {}
    local seen = {}
    for i, e in ipairs(list(opts, f .. ".opts", LIM.opts)) do
      local ef = f .. ".opts[" .. i .. "]"
      if type(e) ~= "table" then refuse("type", ef) end
      local key = get(e, "key")
      if not (type(key) == "string" or finite(key)) then refuse("type", ef .. ".key") end
      if seen[key] then refuse("duplicate", ef .. ".key") end
      seen[key] = true
      c.opts[i] = { key = key, label = text(e, "label", ef .. ".label", 24, true) }
    end
    if not c.opts[1] then refuse("kind", f .. ".opts") end
    c._keys = seen
  elseif kind == "slider" then
    for _, k in ipairs({ "min", "max" }) do
      local v = get(o, k)
      if v == nil then refuse("kind", f .. "." .. k) end
      if type(v) ~= "number" then refuse("type", f .. "." .. k) end
      if not finite(v) then refuse("value", f .. "." .. k) end
      c[k] = v
    end
    if not (c.max > c.min) then refuse("kind", f .. ".max") end
    if not finite(c.max - c.min) then refuse("value", f .. ".max") end
  end
  local def = get(o, "def")
  if def ~= nil then
    if kind == "switch" then
      if type(def) ~= "boolean" then refuse("type", f .. ".def") end
    elseif kind == "slider" then
      if type(def) ~= "number" then refuse("type", f .. ".def") end
      if not finite(def) or def < c.min or def > c.max then refuse("value", f .. ".def") end
    elseif kind == "seg" then
      if not c._keys[def] then refuse("value", f .. ".def") end
    else
      refuse("type", f .. ".def")
    end
  end
  c.def = def
  c._keys = nil
  return c
end

local function checkSettings(s, d)
  local c = {}
  local g = tbl(s, "group", "settings.group")
  if g then
    c.group = { name = notReserved(text(g, "name", "settings.group.name", 40), "settings.group.name"),
                blurb = text(g, "blurb", "settings.group.blurb", 600) }
  end
  local opts = tbl(s, "options", "settings.options")
  c.options = {}
  local ids = {}
  for i, o in ipairs(opts and list(opts, "settings.options", LIM.options) or {}) do
    local f = "settings.options[" .. i .. "]"
    if type(o) ~= "table" then refuse("type", f) end
    local oc = checkOption(o, f)
    if ids[oc.id] then refuse("duplicate", f .. ".id") end
    -- parent: an option of this module listed before this one
    if oc.parent ~= nil and not ids[oc.parent] then refuse("value", f .. ".parent") end
    ids[oc.id] = true
    c.options[i] = oc
  end
  d._optionIds = ids
  return c
end

local function checkHelp(h, d)
  local out, ids = {}, {}
  for i, e in ipairs(list(h, "help", LIM.help)) do
    local f = "help[" .. i .. "]"
    if type(e) ~= "table" then refuse("type", f) end
    local c = { id = localId(e, f .. ".id") }
    if ids[c.id] then refuse("duplicate", f .. ".id") end
    ids[c.id] = true
    if get(e, "kind") == "cmd" then noPipe(e, "title", f .. ".title") end
    c.title = text(e, "title", f .. ".title", 80, true)
    local body = get(e, "body")
    if type(body) == "function" then c.body = body
    else c.body = text(e, "body", f .. ".body", 4000) end
    local kind = get(e, "kind")
    if kind ~= nil and not HELP_KINDS[kind] then refuse("kind", f .. ".kind") end
    c.kind = kind
    -- no sec: the entries of a module stand in a section named after the module
    noPipe(e, "cmd", f .. ".cmd")
    c.cmd = text(e, "cmd", f .. ".cmd", 80)
    c.badge = text(e, "badge", f .. ".badge", 12)
    c.tags = tagList(e, f .. ".tags")
    local go = tbl(e, "go", f .. ".go")
    if go then
      c.go = {}
      for k, g in ipairs(list(go, f .. ".go", LIM.go)) do
        local gf = f .. ".go[" .. k .. "]"
        if type(g) ~= "table" then refuse("type", gf) end
        local label, target = rawget(g, 1), rawget(g, 2)
        if label == nil then label = get(g, "label") end
        if target == nil then target = get(g, "target") end
        if label == nil then refuse("missing", gf .. ".label") end
        label = plainText(label, gf .. ".label", 40)
        local tt = type(target)
        if target == nil then refuse("missing", gf .. ".target") end
        if tt == "string" then
          if not target:match("^@[a-z0-9_]+$") then refuse("value", gf .. ".target") end
        elseif tt == "table" then
          local tab, setting, cmd = get(target, "tab"), get(target, "setting"), get(target, "cmd")
          if tab ~= nil then
            if type(tab) ~= "string" then refuse("type", gf .. ".target.tab") end
            if tab == "" or #tab > 24 then refuse("value", gf .. ".target.tab") end
            target = { tab = tab }
          elseif setting ~= nil then
            if type(setting) ~= "string" then refuse("type", gf .. ".target.setting") end
            target = { setting = setting }
          elseif cmd ~= nil then
            if type(cmd) ~= "string" then refuse("type", gf .. ".target.cmd") end
            if cmd:sub(1, 1) ~= "/" or #cmd > 320 or not utf8ok(cmd) or cmd:find("|", 1, true)
               or chars(cmd) > 80 then
              refuse("value", gf .. ".target.cmd")
            end
            target = { cmd = cmd }
          else
            refuse("value", gf .. ".target")
          end
        elseif tt ~= "function" then
          refuse("type", gf .. ".target")
        end
        c.go[k] = { label, target }
      end
    end
    out[i] = c
  end
  -- links to an entry or an option of this module must exist
  for i, c in ipairs(out) do
    for k, g in ipairs(c.go or {}) do
      local t = g[2]
      local gf = "help[" .. i .. "].go[" .. k .. "].target"
      if type(t) == "string" and not ids[t:sub(2)] then refuse("value", gf) end
      if type(t) == "table" and t.setting and not (d._optionIds and d._optionIds[t.setting]) then
        refuse("value", gf .. ".setting")
      end
    end
  end
  return out
end

-- a verb of Midas itself (core, window, built-in modules); the verbs of other
-- modules carry their module's id, which "duplicate" covers
local MIDAS_OWNERS = { core = true, ui = true, ledger = true, crafting = true }
local function reservedVerb(v)
  for _, u in ipairs(UI_VERBS) do if u == v then return true end end
  if M.SlashVerbs then
    for _, e in ipairs(M.SlashVerbs()) do
      if e.verb == v and (MIDAS_OWNERS[e.owner] or not (M.Module and M.Module(e.owner))) then return true end
    end
  end
  return false
end

local function checkSlash(s, id)
  local out, seen = {}, {}
  for i, e in ipairs(list(s, "slash", LIM.slash)) do
    local f = "slash[" .. i .. "]"
    if type(e) ~= "table" then refuse("type", f) end
    local verb = get(e, "verb")
    if verb == nil then refuse("missing", f .. ".verb") end
    if type(verb) ~= "string" then refuse("type", f .. ".verb") end
    if #verb > 40 or not (verb == id or (verb:sub(1, #id + 1) == id .. "-" and verb:sub(#id + 2):match("^[a-z0-9_]+$"))) then
      refuse("verb", f .. ".verb")
    end
    if seen[verb] then refuse("duplicate", f .. ".verb") end
    seen[verb] = true
    noPipe(e, "help", f .. ".help")
    local help = text(e, "help", f .. ".help", 200)
    if help and help:find("\n", 1, true) then refuse("value", f .. ".help") end
    out[i] = { verb = verb, help = help, run = fn(e, "run", f .. ".run", true) }
  end
  return out
end

local function checkMenu(m)
  local out = {}
  for i, e in ipairs(list(m, "itemMenu", LIM.itemMenu)) do
    local f = "itemMenu[" .. i .. "]"
    if type(e) ~= "table" then refuse("type", f) end
    out[i] = { label = text(e, "label", f .. ".label", 40, true), shown = fn(e, "shown", f .. ".shown"),
               run = fn(e, "run", f .. ".run", true) }
  end
  return out
end

local function checkPages(m)
  local out = {}
  for i, e in ipairs(list(m, "itemPages", LIM.itemPages)) do
    local f = "itemPages[" .. i .. "]"
    if type(e) ~= "table" then refuse("type", f) end
    local color = get(e, "color")
    if color ~= nil then
      if type(color) ~= "string" then refuse("type", f .. ".color") end
      if not PAGE_COLORS[color] then refuse("value", f .. ".color") end
    end
    out[i] = { label = text(e, "label", f .. ".label", 24, true), short = text(e, "short", f .. ".short", 12),
               tip = text(e, "tip", f .. ".tip", 200), color = color,
               shown = fn(e, "shown", f .. ".shown"), extra = fn(e, "extra", f .. ".extra"),
               run = fn(e, "run", f .. ".run", true) }
  end
  return out
end

local function checkEvents(ev)
  local out, n = {}, 0
  for _ in next, ev do
    n = n + 1
    if n > LIM.events then refuse("many", "events") end
  end
  for k, v in next, ev do
    if type(k) ~= "string" or not API_EVENTS[k] then
      refuse("event", "events." .. (type(k) == "string" and k or ("<" .. type(k) .. ">")))
    end
    if type(v) ~= "function" then refuse("type", "events." .. k) end
    out[k] = v
  end
  return out
end

-- the whole descriptor, checked and copied
local function checkDesc(desc)
  local d = {}
  local id = get(desc, "id")
  if id == nil then refuse("id", "id") end
  if type(id) ~= "string" or #id > 24 or not id:match("^[a-z][a-z0-9_]+$") then refuse("id", "id") end
  if RESERVED_ID[id] or RESERVED_NAME[id] then refuse("reserved", "id") end
  if M.Module and M.Module(id) then refuse("duplicate", "id") end
  if reservedVerb(id) then refuse("reserved", "id") end
  d.id = id
  d.name = notReserved(text(desc, "name", "name", 40), "name") or id
  local version = get(desc, "version")
  if type(version) == "number" then
    if not finite(version) then refuse("value", "version") end
    version = tostring(version)
  elseif version ~= nil then
    version = text(desc, "version", "version", 24)
  end
  d.version = version
  d.author = text(desc, "author", "author", 40)
  local api = get(desc, "api")
  if api ~= nil then
    if type(api) ~= "number" then refuse("type", "api") end
    if not finite(api) or api < 1 or api % 1 ~= 0 then refuse("value", "api") end
    if api > API.API_VERSION then refuse("api", "api") end
  end
  local tab = tbl(desc, "tab", "tab")
  if tab then d.tab = checkTab(tab) end
  local tile = tbl(desc, "tile", "tile")
  if tile then d.tile = checkTile(tile) end
  local settings = tbl(desc, "settings", "settings")
  if settings then d.settings = checkSettings(settings, d) end
  local help = tbl(desc, "help", "help")
  if help then d.help = checkHelp(help, d) end
  local slash = tbl(desc, "slash", "slash")
  if slash then d.slash = checkSlash(slash, id) end
  local menu = tbl(desc, "itemMenu", "itemMenu")
  if menu then d.itemMenu = checkMenu(menu) end
  local pages = tbl(desc, "itemPages", "itemPages")
  if pages then d.itemPages = checkPages(pages) end
  local ev = tbl(desc, "events", "events")
  if ev then d.events = checkEvents(ev) end
  d._optionIds = nil
  return d
end

-- a copy of plain data for a module (event payloads): strings, numbers,
-- booleans and tables of them; functions and other values are left out
local function plainCopy(v, depth, budget)
  if type(v) ~= "table" then
    local t = type(v)
    if t == "string" or t == "number" or t == "boolean" then return v end
    return nil
  end
  if depth > 8 or budget.n <= 0 then return nil end
  local out = {}
  for k, x in next, v do
    budget.n = budget.n - 1
    if budget.n <= 0 then break end
    local tk = type(k)
    if tk == "string" or tk == "number" then
      local c = plainCopy(x, depth + 1, budget)
      if c ~= nil then out[k] = c end
    end
  end
  return out
end
function M.PlainCopy(v) return plainCopy(v, 1, { n = 20000 }) end

-- an item for a module: the itemKey of the getters, nil for pseudo items and junk
function M.PublicItemKey(item)
  return keyV2(item)
end

-- the commands of a module: through its handle as an action of the player
-- (M.ModuleAct: it may open a tab); a stopped module says so once
local function moduleVerb(h, run)
  return function(rest)
    if h.disabled then
      if not h.stoppedSaid then
        h.stoppedSaid = true
        M.Print("module " .. h.id .. " is stopped (/midas modules reset " .. h.id .. ").")
      end
      return
    end
    local ok, res = (M.ModuleAct or M.ModuleCall)(h, run, type(rest) == "string" and rest or "")
    if ok and res == false then return false end         -- "not mine": Unknown command + list
  end
end

-- an event of a module: a copy of the payload of its own, never while stopped
local function moduleEvent(h, cb)
  return function(_, payload)
    if h.disabled then return end
    M.ModuleCall(h, cb, M.PlainCopy(payload))
  end
end

function API.RegisterModule(desc)
  if type(desc) ~= "table" then return false, "desc", nil end
  if not (M.ModuleHandle and M.ModuleCall and M.RegisterSlash) then return false, "desc", nil end
  local ok, d = pcall(checkDesc, desc)
  if not ok then
    if getmetatable(d) == REFUSAL then return false, d.word, d.field end
    return false, "desc", nil
  end
  if nModules >= MODULE_MAX then return false, "limit", nil end
  local h, why = M.ModuleHandle(d.id, { name = d.name, version = d.version, author = d.author })
  if not h then return false, (why == "taken") and "duplicate" or "reserved", "id" end
  nModules = nModules + 1
  h.foreign = true                                  -- came through MidasAPI.RegisterModule
  for _, s in ipairs(d.slash or {}) do
    M.RegisterSlash(s.verb, moduleVerb(h, s.run), s.help, { owner = d.id })
  end
  for name, cb in pairs(d.events or {}) do
    h.events[#h.events + 1] = name
    API.RegisterCallback(name, moduleEvent(h, cb))
  end
  M.moduleQueue[#M.moduleQueue + 1] = { id = d.id, handle = h, desc = d }
  M.Fire("MODULE_REGISTERED", d.id)
  return true
end


-- /midas api ------------------------------------------------------------------
function M.PrintAPIInfo()
  local n = 0
  for _, t in pairs(callbacks) do
    for _ in pairs(t) do n = n + 1 end
  end
  M.Print("public API v" .. API.API_VERSION .. " (addon " .. M.version .. ") - global MidasAPI, "
    .. n .. " callback(s) registered. Docs: top of API.lua + README.")
  -- the module interface, once another addon uses it (the line above stays as it was)
  if nModules > 0 then
    M.Print("modules: " .. nModules .. " registered through MidasAPI.RegisterModule - /midas modules lists them.")
  end
end

-- Public events from the internal bus -----------------------------------------
-- The data files fire their bus events (Core.lua "Internal bus"); here they go
-- out to the registered callbacks, with a fresh payload per delivery, through
-- M.FireAPIEvent (errors trapped). Nothing is built while nobody listens.
local function listened(event)
  local t = callbacks[event]
  return t ~= nil and next(t) ~= nil
end

local PROGRESS_GAP = 0.25              -- SCAN_PROGRESS: at most 4 per second

local apiScan                          -- { kind, requested } between SCAN_STARTED and the scan's end
local progLast, progPend, progToken = nil, nil, nil

local function fireStopped(kind)
  if listened("SCAN_STOPPED") then
    M.FireAPIEvent("SCAN_STOPPED", function() return { kind = kind } end)
  end
end

-- SCAN_STOPPED of the finished scan, if it is still due: right after the
-- scan's SCAN_COMPLETE, before the next scan's SCAN_STARTED, or one frame
-- after the scan ended (a scan that stored nothing)
flushScanStop = function()
  if not stopToken then return end
  local kind = stopKind
  stopKind, stopToken = nil, nil
  fireStopped(kind)
end

local function fireProgress(p)
  progLast = clock()
  M.FireAPIEvent("SCAN_PROGRESS", function() return { frac = p.frac, label = p.label, kind = p.kind } end)
end

-- the scan has ended: no progress after this, not even a held-back one
local function endProgress()
  progPend, progToken, progLast = nil, nil, nil
  scanFrac, scanLabel = nil, nil
end

local function scanEnded()
  local kind = apiScan and apiScan.kind
  if apiScan and apiScan.requested then requestedEnd = clock() end
  apiScan = nil
  endProgress()
  flushScanStop()                      -- an older one still due goes first
  local token = {}
  stopKind, stopToken = kind, token
  if C_Timer and C_Timer.After then
    C_Timer.After(0, function() if stopToken == token then flushScanStop() end end)
  else
    flushScanStop()
  end
end

local function onScanState(active)
  if active then
    local kind = scanKind()
    if apiScan then
      if apiScan.kind == kind then return end   -- the same scan, said again
      scanEnded()                               -- another scan takes over (a late snapshot)
    end
    flushScanStop()
    endProgress()
    apiScan = { kind = kind, requested = requesting }
    if listened("SCAN_STARTED") then
      M.FireAPIEvent("SCAN_STARTED", function() return { kind = kind } end)
    end
  elseif apiScan then
    scanEnded()
  end
end

local function onScanProgress(frac, label)
  if not apiScan then return end
  frac = tonumber(frac)
  if frac then frac = math.max(0, math.min(1, frac)) end
  label = type(label) == "string" and label or nil
  scanFrac, scanLabel = frac, label
  if not listened("SCAN_PROGRESS") then return end
  local p = { frac = frac, label = label, kind = apiScan.kind }
  local t = clock()
  if not progToken and (not progLast or t - progLast >= PROGRESS_GAP) then
    fireProgress(p)
    return
  end
  -- too soon: the newest value goes out when the gap is over (one timer at most)
  progPend = p
  if progToken or not (C_Timer and C_Timer.After) then return end
  local token = {}
  progToken = token
  C_Timer.After(math.max(0, (progLast or t) + PROGRESS_GAP - t), function()
    if progToken ~= token then return end   -- the scan has ended meanwhile
    progToken = nil
    local q = progPend
    progPend = nil
    if q and apiScan then fireProgress(q) end
  end)
end

local function onPriceAlert(key, cur, limit, below)
  if not listened("PRICE_ALERT") then return end
  key = (type(key) == "string" or type(key) == "number") and tostring(key) or nil
  local id = key and (tonumber(key) or tonumber(key:match("^gr?:(%d+)")))
  if not key or (id and id >= PSEUDO_MIN) then return end
  local p, l, b = price(cur), price(limit), below and true or false
  M.FireAPIEvent("PRICE_ALERT", function() return { item = key, price = p, limit = l, below = b } end)
end

local function onTradeRecorded(e)
  if type(e) ~= "table" or not listened("TRADE_RECORDED") then return end
  local id = tonumber(e.id)
  local item = (id and id > 0 and id < PSEUDO_MIN) and tostring(math.floor(id)) or nil
  local function num(v) v = tonumber(v); return v and math.floor(v + 0.5) or nil end
  local ts = tonumber(e.ts)
  local f = {
    kind = type(e.kind) == "string" and e.kind or nil, item = item,
    name = type(e.name) == "string" and e.name or nil, count = num(e.count),
    gross = num(e.gross), fee = num(e.fee), net = num(e.net),
    src = type(e.src) == "string" and e.src or nil,
    time = ts and math.floor(ts) or nil,
    day = tonumber(e.day) or (ts and dayOf(ts)) or nil,
  }
  -- the market as GetMarket names it (an entry is recorded where it happens)
  if M.RealmKey and M.MarketInfo and e.realm ~= nil then
    local okK, rk = pcall(M.RealmKey)
    local okM, mk = pcall(M.MarketInfo)
    if okK and okM and e.realm == rk and type(mk) == "table" then
      f.realm, f.faction = mk.realm, mk.faction
    end
  end
  M.FireAPIEvent("TRADE_RECORDED", function()
    local p = {}
    for k, v in pairs(f) do p[k] = v end
    return p
  end)
end

local function emptyPayload() return {} end

if M.On then
  M.On("SCAN_STATE", onScanState)
  M.On("SCAN_PROGRESS", onScanProgress)
  M.On("PRICE_ALERT", onPriceAlert)
  M.On("TRADE_RECORDED", onTradeRecorded)
  M.On("AH_SHOW", function() M.FireAPIEvent("AH_SHOW", emptyPayload) end)
  M.On("AH_CLOSED", function() M.FireAPIEvent("AH_CLOSED", emptyPayload) end)
end
