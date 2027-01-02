# Midas – AH Market Analysis (WoW Classic Era & WoW Forever addon)

In-game market tool: a Start dashboard, a personal watchlist, net-worth tracking and full-history price charts –
from its **own full auction-house scan** and a **price history of up to two years**
(no 21-day limit, **no Auctionator required**).

## Community
Questions, bug reports and feature ideas: **[Midas Discord](https://discord.gg/CfZgeyxAn5)**
(in game: Help tab or `/midas discord`).

## Supported game versions
- **Classic Era 1.15.9** (incl. Hardcore) – classic auction house, "GetAll" full scan.
- **WoW Forever 1.60.1** (modern client) – modern auction house, snapshot full scan
  (commodities included). Everything else works the same. The nearby (say/yell) sync layer is
  not available there – the client blocks it – so sync runs over guild and group.

Midas detects the client by its auction-house API, so the same download runs on both.

## Installation
Midas comes in one download with seven folders that belong together:
- `Midas` – scans and prices: the Midas Scan button at the auction house, the slash commands,
  the price recording, the community sync, the Datalink and `MidasAPI`.
- `Midas_UI` – the window: its tabs, charts, Settings and Help, plus the item tooltip lines,
  the minimap coin and the gold timer.
- `Midas_Ledger` – the Ledger tab.
- `Midas_Crafting` – the Crafting tab and the craft tree.
- `Midas_Snipe` – the Live Snipe module (WoW Forever), switched off until you switch it on
  (see "Live Snipe" below).
- `Midas_Shop` – the Shopping Lists module: lists with a price limit per item and Disenchant deals
  (see "Shopping Lists" below).
- `Midas_Map` – the Market map module: the auction house as one picture (see "Market map" below).

The CurseForge app installs all seven. By hand, copy all seven folders into `Interface\AddOns`
(files an older version left in the `Midas` folder can stay – they are not loaded). Enable them on
the character screen (tick "Load out of date AddOns" if needed). **After an update restart the game
once** – `/reload` does not load new folders or files.

Don't want a part? Switch its folder off in the addon list:
- Without `Midas_UI` the Midas Scan button at the auction house, the slash commands for scans and
  data, the price recording, the Datalink and `MidasAPI` keep working; `/midas scanbtn move` unlocks
  the button for dragging, `/midas scanbtn off` hides it. `Midas_Ledger` and `Midas_Crafting` need
  the window and stay off without it.
- Without `Midas_Ledger` or `Midas_Crafting` only that tab is missing – the data is still recorded.
- Without `Midas_Snipe` only Live Snipe is missing, without `Midas_Shop` only the Shopping tab,
  without `Midas_Map` only the Market map. All three are modules on the public interface (`MidasAPI.RegisterModule`) with saved data of their own.

All folders must carry the same version. A folder of another version stays off, and Midas 1.4.0 or
later says so in chat.

## How scanning works
Midas scans the whole auction house itself (Classic Era: "GetAll" full scan; WoW Forever: the modern
snapshot scan, commodities included):
- **Open the auction house** – a **Midas Scan** button appears at the top-right of the AH window.
  Click it to run a full scan; a **progress bar** shows while it runs. If another addon uses the same
  corner, **Settings > Auction house** unlocks the button for dragging or hides it.
- You can also scan with `/midas scan`, the window's "Scan AH" button, or Shift + right-click on the minimap coin.
- Automatic scanning on AH open is **off by default** – turn it on in **Settings > Auction house** or with `/midas auto`.
- Every scan is stored, so your history keeps growing. Older prices get thinner: one per day for about
  four months, one per week up to a year, one per four weeks after that, until **Keep history** ends them
  (**Settings > Advanced > Archive**, where **Every day** switches the thinning off).
- **Between two scans** the current price follows what the auction house shows you: every search in
  the AH window (and every price Auctionator records, if installed) updates the item's current price,
  tooltip and alerts right away. The history and the community sync stay scan-based, and the next full
  scan replaces these prices. Weapons and armor wait for the next scan (random suffixes).
- **Weapons and armor with a random suffix** ("of the Eagle") get a price per variant from every full
  scan. The game loads these items after the scan, so keep the auction house open until the chat says
  *Suffix prices stored*. Midas keeps the last price of each variant, and a daily history for those on
  your watchlist or with a price alert (for the other variants, days imported from Auctionator go after 30 days). The price of the item
  without a suffix is the cheapest auction of any variant and reads *(any suffix)*. A price scan has no
  suffixes: the variants keep their last price until the next full scan.
- **Already scanning with Auctionator or aux?** Midas imports their price history
  automatically at login (up to 21 days from Auctionator) – a fresh install starts with
  populated tabs, and their scans keep flowing in. Your own scans always stay authoritative;
  `/midas import` forces a re-check.

The full scan is server-throttled to roughly once every ~15 minutes – that's a game limit, not the addon.

**Price scan (WoW Forever).** When the server takes longer than 45 seconds to send the full scan, or a
click hits the 15-minute cooldown, Midas reads the prices of the whole auction house from a search
instead: cheapest price and units listed for every item. It has no cooldown and is stored like a full
scan - charts, signals, alerts and the community sync all use it. Only the offer book needs the full
scan and keeps its last state until the next one. The full scan still comes in when the server sends it.

**Quick scan (WoW Forever).** If the price scan cannot run, Midas scans your own items instead: your
auctions, price alerts, watchlist and the stock in your bags, bank and mail (up to 200 items). Their
prices land in today's chart point; every other item keeps its last scan and is never marked as not
listed because of it. `/midas quick` turns the price scan and the quick scan off and on.

**Quick Scan of the open tab (WoW Forever).** The Quick Scan button (bottom right, next to Scan AH) scans
only the prices of the items the open tab is about, any time the auction house is open and without the full
scan's cooldown: **Start** your own items (auctions, alerts, watchlist, stock), **Watchlist** the rows on view
(the whole list, or the open group, search or view), **Net Worth** what you hold (in a breakdown – a character, an asset class, what moved – the items listed
there; with one item opened, that item),
**Trades** the items of the list, **Crafting** the crafts on screen with their materials (with a recipe open:
every item of its tree), and on the **Charts** tab it reads *Refresh item* and scans the item shown. Ledger,
Settings and Help have no button. At most 500 items per click; the prices land in today's chart point like a
quick scan's; weapons and armor are left out and priced by the full scan.

**Scans of other addons (WoW Forever).** A full scan or a scan of all prices that another addon runs at
the auction house is stored like a Midas scan; `/run MidasDB.config.captureScans = false` turns that off.
After a full scan of its own Midas also reads the price list of the auction house once, so addons that
keep prices from that list get the scan too; `/run MidasDB.config.shareScan = false` turns that off.

## Usage
- **Minimap button** (gold coin) – mouseover shows the best sells from your holdings;
  left-click opens the window, right-click opens the **gold timer**, Shift + right-click runs a scan,
  dragging moves the button along the minimap's edge, round or square (hide it in **Settings > Interface**
  if you prefer a clean minimap).
- **Alt-click any item** – a link someone posted in chat, an item in your bags, or any row
  inside Midas – **posts its price card into chat**: current price, fair (± vs fair),
  7-day floor and the 60-day low with its date, sent to your last-used chat channel (a whisper
  answers the same person). The one-click answer to a guildmate's "price check?".
- **Shift-click any item** – in your bags, a chat link or the AH list – **opens its chart in Midas**;
  on a row inside Midas it searches the item at the AH (or opens the chart when the AH is closed).
  Both shortcuts start switched off on a new install – turn them on in **Settings > Interface**
  ("Click shortcuts", with a key and a mouse button for each, e.g. Alt + right-click) or bind them
  with `/midas keys search alt right`. Auctionator's result lists pass only Shift + left-click on.
- **Right-click any item inside Midas** – a list row, a card in the crafting tree, the name on the
  chart – for the **item menu**: its chart, craft tree, offer book, your trades and your stock, plus
  add to / remove from the watchlist, post its price to chat and (at the AH) search it. The menu is the same
  on every page, the Start page and the Watchlist tab included. See *Item pages and links*.
- `/midas` – open/close the window (ESC closes too)
- `/midas help` – print this command list in-game (any unknown command shows it too)
- `/midas help <word>` – open the Help tab and search it (`/midas help fair`)
- `/midas set <word>` – open the Settings tab and search it (`/midas set` alone just opens it)
- `/midas tabs` – arrange the tabs: unlocks the tab bar so you can drag each tab to its place, into
  More or Hidden (again, or **Done**, locks it); `/midas tabs reset` puts the default order back
- `/midas tiles` – arrange the Start page: unlocks its tiles so you can drag them, change their size
  or take them off (again, or **Done**, locks it); `/midas tiles reset` puts the default page back
- `/midas scan` – run a full AH scan now (must be at the auction house)
- `/midas auto` – toggle automatic scan on AH open (off by default; the Midas Scan button is the normal way)
- `/midas quick` – toggle the quick scan of your own items while the full scan is slow or on cooldown (WoW Forever, on by default)
- `/midas scanbtn on|off|move|lock|reset` – the Midas Scan button at the auction house: show or hide it,
  unlock it for dragging, lock it, or put it back in its corner (alone: its current state); works
  without the window too
- `/midas sells` – print sell tips from your holdings to chat
- `/midas trades` – print your trading summary (net P/L, sell-through) to chat
- `/midas ledger` – (beta) gold in/out of today and the last 7 days; `ledger recent` lists the last bookings,
  `ledger check` compares the session's booked gold with your real gold change, `ledger debug` prints
  every booking live
- `/midas timer` – open/close the gold timer; `timer start` / `pause` / `reset`, `timer report` prints the
  session to chat
- `/midas tree [item]` – (beta) open the crafting tree (an item name, id or shift-clicked link)
- `/midas lines` – chart lines smooth (soft anti-aliased edges, the default) or crisp plain pixel lines
- `/midas share` – community sync on/off (on by default); `share on` / `share off` set it explicitly
- `/midas datalink on|off|status` – Datalink: share your scans with midasmarket.app (off by default, see *Datalink*)
- `/midas prices on|off|status` – Datalink: use the server prices the companion app delivers (on by default)
- `/midas history` – Datalink: state of the one-time upload of your last 90 days of prices
- `/midas trust` – accept shared data from everyone (default, with sanity guards) or guild only
- `/midas vicinity` – cross-guild sharing with nearby players at the AH: `say` / `yell` / `off` (default `yell`)
- `/midas sync` – broadcast your data manifest now (kicks off a sync round)
- `/midas syncstatus` – show sync state: share/trust, cross-guild mode, rows in/out, peers, scope + throttle count
- `/midas commprobe` – transport test: pings guild + nearby players, prints pongs
- `/midas status` – archive status (items, daily values, last scan)
- `/midas import` – re-check other addons' price databases (Auctionator, aux) now
- `/midas realms` – list every stored market (realm + faction)
- `/midas realmmerge <old name>` – move another stored market's price archive, trades, net worth
  and alerts under the current one (after a realm rename)
- `/midas vendor` – how many vendor-sold items Midas knows (excluded from picks)
- `/midas prune` – clean up the price archive now: removes the prices older than **Keep history**
  and the prices you did not scan older than **Keep prices you did not scan** (Settings > Advanced >
  Archive), and thins out the older ones. The same clean-up runs by itself once a week after the login,
  and at every login once one of the two keeps less than its default.
- `/midas modules` – the modules Midas has loaded (built in and from other addons) with their errors;
  `modules reset <id>` starts a stopped module again
- `/midas discord` – invite link to the Midas Discord (help, bugs, ideas) in a copy box

## Tabs
1. **Start** – the command center, four cards: **NET WORTH** (the total, the change today and over
   the week, and *why* it moved – market prices, stock bought or sold, gold – click the line for every
   item that moved; a bar shows what the total is made of) next to **TRADING** (net P/L over the same
   week, exactly as the Trades tab counts it, your sell-through and the latest trades, one line per
   item and day); below, the **WATCHLIST MAP** – every watched item as a tile, cheapest first, green
   when it trades under Fair, red when you own it and it trades clearly over Fair (ready to sell),
   dimmed when it is not listed; right-click a tile for the item menu (it removes the item from the watchlist too) – next
   to **NEXT MOVES**: price alerts that fired in the last 24 hours, your listings a newer scan
   undercuts, then **SELL** ideas from your bags, bank and mail (with the price to list at) and
   **BUY** ideas from your watchlist and the market, ranked by the gold they move, then alerts close
   to their limit. SELL and BUY lines also name the item's price at a neutral auction house, when you
   scanned one within the last two weeks. Hover a card title for how its numbers are made; items work like everywhere else –
   hover for the tooltip, left-click for the chart, right-click for the item menu. Prefer the old
   layout? The **Dashboard | Classic** switch next to the tabs brings back the earlier start page
   (net worth, market today, buy low / sell high, movers with price alerts, your trades); Midas
   remembers the choice.
   **Pop-ups** (off until you switch them on, Settings > Auction house): a small one names the item the moment
   one of your auctions sells; another one says when Midas learns of a price below yours – after a scan, when you
   look at the item in the auction house, or through data sharing. The game itself does not report undercuts, so
   nothing shows without a newer price or when your auctions were last seen more than a day ago (two days on TBC
   Anniversary), and weapons and armor stay out because their variants differ in worth.
   Drag a pop-up to where you want it; a click opens the item, a right-click closes it. Size (70-200%), opacity,
   font and time on screen (3-30 seconds) are set right below the two switches, with an example on screen while
   you move a slider.
2. **Watchlist** – the heart of Midas: your **account-wide** watchlist as a full ranked table (shared
   across all your characters). **Type in the search box to find & add items**, **right-click a row to
   remove** it, click column headers to sort; **hover a row** for the mini price chart + stats on the
   right, **left-click** for the full chart. Watched items fill the watchlist map and the BUY ideas on
   the Start page. **Groups:** *+ group* adds a section; drag a row onto a group chip or header to file it.
   **Drag a group chip or header onto another group** to change the order; **right-click** it to rename,
   move up/down/to top/to bottom, keep all groups **sorted A–Z** or **delete** the group (its items stay
   on the list). The order is also in *Settings > Features > Group order*. **Neutral AH** above the table
   switches it to your scans at Booty Bay, Gadgetzan or Everlook: the last price there, when you saw it, and
   how it compares with Fair and with the price at home (**vs yours**, click the header to sort by the gap: green and
   red pay after the auction house cut); *browse all items* then lists everything seen there.
3. **Net Worth** – your **account-wide** assets across all characters: **gold + item value + active auctions**,
   broken down by asset class (Money, Crafting, Consumables, Gear, Recipes, **Auctions**, Other) and per
   character. **Hover any value** (the big total, an asset-class bar or a character row) for a breakdown into
   the actual characters and items behind it. Active auctions are counted at a discount based on how likely
   they are to sell (high-volume mats keep most of their value, expensive BoE gear is discounted hard),
   but never at less than the same items in your bags.
   A snapshot is stored once a day, so the net-worth line chart grows over time.
   **The whole tab reads ONE timeframe** (the 1D / 1W / 1M / 3M / All switch): the hero line decomposes the
   change into **market** (prices moving under what you hold), **quantity** (what you gained/consumed),
   **gold** and an honest rest; **TOP GAINERS / TOP LOSERS** name the items behind it right in the header;
   the class and character lists show their change over the same window; and **"what moved?"** opens the
   full account-wide item breakdown – every item's quantity and market effect plus its realized trading,
   sorted by impact, each row one click from its holding history. The drill-downs carry the same window:
   a character's items show their market change, a class's top items their change column, a clicked
   chart day offers **"What moved since?"** attributed against exactly that day, and every change
   column on the tab names its reference date. **"all items"** lists what every
   character holds in one table - with the holder on each row, filtered by character, asset class, or
   bags, bank and mail; hover a row to see who has how many where. Characters can be
   **excluded from the total** from their drill-down: they are listed in a separate "not counted"
   sum - nothing is deleted, and one click counts them again. On Hardcore realms (or with
   "Hardcore characters" in Settings) this is the **graveyard** of your fallen characters, and
   logging in alive on one brings it back.
4. **Trades** – your realized trading history and a **sellability** rating per item, built from the AH mail
   you collect, your vendor buys and the player trade window. A segmented toggle switches between **History**
   (a chronological log of sells, returns and buys with the net amount, character and trade partner) and
   **By Item** (per-item aggregate over the last 60 days: sold/returned auctions, sell-through %, a rating chip,
   avg sell/buy, the realized **margin** of the units you sold and the net cash flow, plus a price chart on
   hover; **click a row to expand** it into the individual transactions, each judged against that day's Fair).
   The margin follows every purchase through your crafts into the sale, the oldest units first: hover a sale for
   its cost, its profit and the purchases behind it. "~" marks a cost that is partly estimated (materials you
   found, or crafts from before version 1.4.13).
   *NET P/L* at the top subtracts everything you bought, unsold goods included; the small line under it
   (*margin on sold*) adds up the margins of all items, so it shows what your sales earned.
   Every line names the **auction house** (Faction or Neutral) and what it kept (**AH Fee**): the cut of a sale,
   or the deposit lost with an auction that came back, next to the price you had asked. Lost deposits count in
   net for auctions posted while Midas is loaded, from version 1.4.12 on.
   Two filters sit beside the search: one shows only the crafts of a **profession**, the other (*All entries*)
   hides your **cancelled** auctions, the **returned** ones, or both, in the History and in the transactions of
   an item. Both start with everything shown; hiding entries changes no total, and an opened item says how
   many are hidden.
   A summary strip on top shows net P/L, holdings change, gross sells, AH fees, gold spent buying,
   sold/returned counts and overall sell-through over one shared window.
5. **Ledger (beta)** – every gold and item flow since install as one **Sankey diagram**: where your wealth came
   from (looted gold and items, quest rewards, crafting, mail and trades), what turned into gold (AH,
   vendor and player sales) and where it went (repairs, flights, training, AH deposits and cuts, postage,
   purchases, consumed potions, food, ammo and reagents, destroyed items). Account-wide or per
   character, on the shared timeframe; hover a band for its amount and top items, click to list them in
   the flows table next to it. A summary strip shows gold in/out/net, goods in/out and how much could
   not be tied to a cause. In **beta**: the bookings are still being tuned, and the "Record ledger"
   switch in the tab (or in Settings) turns recording off.
6. **Charts** – the item's full price history on a real time axis, drawn as a smooth
   anti-aliased curve with a faint gold glow under it (missing scan days show as dashed gaps),
   with Floor MA, the Fair line and
   your own buys/sells as dots (with a rose ring when made at a neutral auction house) – all toggleable
   from the top-right of the window. With
   **Neutral AH line** (Settings > Charts) your own scans at Booty Bay, Gadgetzan or Everlook
   join as a rose line with the day's lowest price there. With **Price axis labels** (Settings >
   Charts, off by default) round price values with faint guide lines run along the left edge. A **timeframe
   switch** (1D / 1W / 1M / 3M / All) on the plot zooms every big chart, including Net Worth.
   The **offer book** button shows every price the item is listed at in your newest full scan
   (cheapest 20) as a ladder, cheapest on top: each price is a row whose bar continues a cumulative
   "tree" (grey = everything cheaper, green = this price under Fair, gold = above). Fair, quick-sell,
   the 7-day floor, your own buy/sell price and the average ask of your own active auctions sit in between as slim colored rows, their line
   ending at the supply you would have bought through by then. A summary card shows the floor, the
   cost of everything under Fair and what it takes to buy up to each marker (buyout only, no seller
   names; the AH has no buy orders). A **split** button next to the offer book shows the price
   chart on the left and the supply ladder on the right, and the chart / offer-book headers carry
   the item's icon. The **heat map** (beta) lays the last 7 days out by time of day in 3-hour
   windows: each cell is the lowest price against Fair (or the units listed against the usual
   supply), with the times of the lowest and highest prices, a day-trade pattern after the 5 % AH cut, and the
   windows without a scan hatched or outlined. **Chips next to the item's name** open its craft
   tree, heat map, your trades and your stock and put it on the watchlist; clicking the
   name opens the item menu.
   Bigger new features introduce themselves once after an update with a short what's-new note
   (`/midas news` shows it again).

7. **Crafting (beta)** – every recipe as a tech tree: the item on the right, its materials to the left down to
   the raw goods, each priced **now** (gold) and at **Fair** (purple); next to it what the item is used in
   and what gear disenchants into. The start view ranks the most profitable crafts. In beta: the
   "Enable crafting" switch in the tab (or in Settings) turns crafting off. See *Crafting tree (beta)*.

8. **Settings** – every option in one of eight groups (**Interface, Tooltips, Auction house, Charts,
   Fair price, Features, Data sharing, Advanced**), each with its explanation right under it. The
   **search box** finds an option by its name, its description, its slash command or the words people
   use for it ("font size", "gold icons", "lag", "missing data" ...) and says why a row matched;
   **Show in <group>** opens the group with that option marked. **Changed** lists every option that
   differs from a fresh install, each with a **Reset**, and every group has **Reset group**. Highlights:
   the item-tooltip style with a live preview, the text size of every Midas window (90-130%) and
   its font (Inter, the font of your game, a narrow one), pop-ups for sold and undercut auctions, the
   click-shortcut keys, the chart timeframes and lines, the Fair half-life with a live chart, the
   beta modules, a "what leaves your PC" summary for the Datalink and the community sync, and under
   **Advanced** the sync log, price imports, the archive (how long it keeps prices, cleanup) and a
   performance check.
   `/midas set <word>` opens the tab with that search (`/midas set coin`).
   **Settings > Interface > Theme** changes the colors of all Midas windows after a reload: **Gold** is
   the usual look, **High contrast** has darker grounds, brighter small text and clear lines, **Flat
   dark** is a neutral grey without the brown. Green, red and the Market map keep their colors.

9. **Help** – twelve topics on the left (**Start here, Prices & signals, Spread bars, Selling, The tabs, Item pages,
   Scans & data, Commands & keys, Questions, Troubleshooting, Glossary, Community**), each a few short articles:
   Midas in six steps with the tour and the release notes, how prices, signal, sell odds and offer book work, how to
   read the spread bars, what every tab and item page is for, where the prices come from, every slash command –
   **click one to put it into your chat box**, Enter runs it – the questions people ask most, answers to the
   common problems and a one-line glossary of every figure. Pictures go with the articles, drawn from your own items
   where there are enough of them, and the text names the numbers in the picture. Links open the tab, the Settings option
   or the article they name; the **‹ Back** pill returns to Help. The **search box** finds an article
   by its title, its text, its command or the words people use for it, says why it matched and also
   lists the matching **Settings** options. `/midas help <word>` opens the tab with that search.

**Arranging the tabs.** Each tab can sit in the bar, in the **More** menu or be switched off, in the
order you like. Right-click a tab (or More) and pick **Arrange tabs**, or type `/midas tabs`: a band in
the window header says the bar is unlocked, and two trays under the bar list the tabs in More and the
hidden ones. Drag a tab to its new place in the bar, onto More or onto Hidden; a click still opens it,
**Done** (or closing the window) locks the bar again. Settings and Help always stay at the end of the
bar. A hidden tab keeps working – a link from another tab, a command or the **‹ Back** pill still
opens it, and More carries its name while it is shown. **Settings > Interface > Tabs** lists every tab
with **Bar | More | Off** and arrows to move it, resets the order, and sets the tab the window opens
on (the first tab of the bar, or the one you had open last). Module tabs start in the bar, in front of Settings and Help, and can move
like any other; a bar with more tabs than room turns into a carousel without an end: scroll it with the mouse wheel in either direction - behind the last tab a small mark, then Start again - and the tab you open slides into view.

**Arranging the Start page.** The four cards of the Start page are tiles, and more wait off the
page, one for every other tab: **CHART** (the item whose chart you opened last, with its price now, Fair and a small chart),
**BEST CRAFTS** (the recipes with the most profit per item right now; with **Known recipes** ticked in the Crafting tab only what your characters can make), **LEDGER** (gold in, gold out
and the balance of the last seven days), **TIPS** (one tip at a time, first what fits your latest
steps, then a random one; a click opens the help page or setting behind it), **QUICK SETTINGS**
(switches of the Settings tab), **LIVE SNIPE** (profit, budget and running snipes), **SHOPPING
LISTS** (what is below your limits, and the best disenchant deals) and **MARKET MAP** (what got cheaper or more expensive). Right-click a card title and pick **Arrange tiles**, or type
`/midas tiles`: every tile gets a grip, a dashed frame, its sizes **S | M | L** (where more room shows more, also **2x2** and **2x3**: M and L over two rows) and **×** in its title
row, and a tray at the bottom lists the tiles that are not on the page. Drag a tile in front of another,
to the end of a row or onto the tray; a row holds three units (S one, M two, L three) and the tiles
flow in their order, so a tile that does not fit the rest of a row starts the next one; beside a 2x2 there is room for two small tiles, one above the other. The rows
share the height of the window; a page that would get too tight to read scrolls with the mouse wheel. **Done**, another tab or closing the window locks the
page; while it is unlocked a click on a tile does nothing else. **Settings > Interface > Start page**
lists every tile with its size and a switch and puts the page of a fresh install back. Without
changes the page stays exactly as before; the **Classic** view has no tiles.

Also: **item tooltips** show current price, the **Fair price** (with its sell odds), sell speed, a
quick-sell price, your estimated **sell odds at the current price**, what **you paid** for the
item, on average and last time (from your logged buys), plus current and average quantity in the AH and how much is listed within 10 % of the cheapest price – with a colored marker
(green = below Fair, red = above, the same rule as every table). Pick the style in **Settings** (Full / a two-line Reduced /
Custom with a switch per line / Off). The lines show in every tab of the Midas window too; the docked price chart shows there on the
Start tab only.

## Item pages and links
Every item in Midas links to every page that has something on it:
- **Chart** – price history, Fair and the signal, your trades as dots, the price alerts.
- **Craft tree** – what it costs to make, or for a material what it is used in (while Crafting (beta) is on).
- **Offer book** – every price it is listed at in your newest full scan.
- **Heat map** – the last 7 days by time of day: when the price was low, when high, which times have no scan yet.
- **Your trades** – the Trades tab's By Item view searched for the item, its transactions unfolded.
- **Your stock** – what your stock of it was worth day by day (Net Worth), with what you paid.

The pages show up as **chips next to the item's name** – on the Charts tab, in the offer book, in Net
Worth's holding view and in the Crafting tab's side column – and as short chips on the preview cards of
the Watchlist and Trades tabs; each chip only appears when its page has something to show (the craft
tree chip previews the tree on hover). **Right-click** any item row in Trades, Net Worth, Ledger, the
Charts list or the crafting tree, or the offer-book dock at the AH, for the item menu with all of them.
The *Crafted* value and the *Your trades* line in the chart header open their pages too; on the
Start page the "market · stock · gold" line opens what moved your net worth, and the alert link the
price alerts.

At the auction house the picked item's **price chart** docks next to the offer-book dock, drawn like the
big chart on a timeframe of its own (1W by default); the Chart and Book buttons in the two headers and
**Settings > Auction house > Docked helpers** switch either dock on or off. **Move the docked helpers**
in the same place unlocks offer book, price chart and sell helper: drag one to a place of its own, pull
its corner for another size and switch the option off to lock it there; Reset docks them again.
On WoW Forever the offer book follows the list the auction house shows for the item ("live" in its header);
until you open one it shows your last full scan. Weapons and armor always show the scan.

**Repair a price spike** (Settings > Advanced, or *Repair a price spike* in the item menu): when a
market was bought out, a few scans can sit far above the real price and squash the 1W chart. Pick the
last 24 hours or 7 days and drag the red limit; the chart marks every point above it. *Remove spike*
takes those scans (and days that only had spiked scans) out of the item's history. The guild sync, the
server prices and the Auctionator / aux imports cannot bring them back, later scans are never touched,
and each repair is listed with an **Undo**.

After a jump to another tab, a **‹ Back** pill in the window header returns to exactly where you came
from – the drill-down, the search and the item you had open. Picking a tab yourself or closing the
window ends the trail.

## How prices are calculated (trimmed market value + real sell odds)
**Fair is the short-term market value with the no-demand asks removed, checked against your real
outcomes.**
- The **base** is a recency-weighted average of the **cheapest daily prices over the last 14 days** –
  but days when only overpriced stock was listed are **ignored** (an ask that sits in the AH without
  demand says nothing about value; it must not inflate Fair). A price that **stays** up is no spike:
  after three scan days in a row on a higher level Fair follows it – never above the price the market
  holds there – and returns to the old level once the price is back under the spike line.
- Midas also logs every real outcome of your auctions – **sales AND expiries** (an expired auction's
  listed price is remembered too) – and compares each ask to the item's floor, split by market
  **liquidity**. When that measured sell-chance curve proves that **buyers pay more**, Fair is **lifted
  up to 10%** above the base (aiming for **~50% odds** that one 48-hour auction sells) – but **never
  beyond the prices your sales actually cleared at**, so the curve can't extrapolate a fantasy
  premium. It self-tunes to your own history as it grows.
- **Sell odds** are shown next to Fair and for the current price, so you always see *why* a price is
  what it is – and how likely the market is to take it.
- Fair is **never pushed below the market level**: if the odds stay low even at Fair, the item is
  oversupplied (or the market too thin) and **posting less beats pricing lower**.
- **vs Fair** is green from 15 % under Fair (cheap), red from 15 % over it (pricey) and grey in between –
  the same line as the BUY/SELL "Today" call.
- **Sell speed / liquidity** (Fast / Steady / Slow / Illiquid, plus ~N sold per day for items you trade)
  is shown as well, because the main reason things don't sell is **over-supply, not price** – so don't
  post more than the market absorbs per day.
- **Quick-sell** is a fast, at-the-floor price (~2% under floor/Fair) for when you want speed over margin.

Hover the **"?"** on any item's detail card, or a table column header, to see the method in-game.

## Community sync (share scan data with other Midas users)
Midas users share scan data automatically, so your archive grows even on days you don't scan –
because someone else did. It works in two layers:
- **Guild** (always on): after each scan Midas sends the rows that scan changed to your **guild**
  (and your party/raid if grouped); on login and at the AH it also shares a small **manifest** (per-day
  row counts) so guildmates can pull anything they're missing.
- **Cross-guild / nearby** (on by default, `yell`; Classic Era only – WoW Forever blocks say/yell addon messages): at the auction house Midas also beacons that tiny
  manifest to **nearby players in other guilds** and answers their backfill requests – that's how data
  crosses guild boundaries, since Midas users meet at the AH. Pick the channel or turn it off in the
  **Settings > Data sharing** or with `/midas vicinity say|yell|off`.
- **Live log:** **Settings > Advanced** lists the Midas users online (last 10 minutes) with their version and
  keeps a scrollable log of the last 300 sync events – **PUSH** = sent by you, **PULL** = received or asked
  for, **WARN** = throttled or unreadable traffic, **INFO** = everything else.

- **Completely invisible:** everything travels over WoW's hidden addon-message channel (`CHAT_MSG_ADDON`),
  which the chat UI never shows – players with or without the addon see **nothing**, and nothing appears in
  say/yell/guild chat or `/chatlog`. The say/yell setting only sets the delivery *range* of those invisible
  messages, never any visible text. (Questie, NovaWorldBuffs etc. work the same way.)
- **Never trips the chat throttle:** the send pump checks each message's result and, if the client would
  throttle it, keeps the message and backs off instead of forcing it through; a conservative message + byte
  budget keeps the sustained rate well under the limit. So the *"Number of messages that can be sent is
  limited"* error can't appear. Only the light pull traffic (manifest + request) ever uses the public range –
  full scan data always stays on the guild channel.
- **Why it stays consistent:** daily values merge with fixed rules – `low = MIN`, `qty = MAX`,
  current price = **latest scan wins** (by scan timestamp). These merges are order-independent and
  idempotent, so every client converges to the same archive no matter who sent what, or over how many hops.
- **Safety:** rows are bounds-checked, and an absurd undercut (below 5% of the known price) from outside
  your guild is dropped. `/midas trust` restricts to guild-only data; `/midas vicinity off` drops the
  cross-guild layer; `/midas share` turns the whole feature off. Traffic is rate-limited and pauses during scans.
- Backfill covers the last 60 days; the full history can still be shipped as `MidasImport.lua`.

## Datalink (midasmarket.app)
Midas works together with the free **Midas Companion** desktop app (download: midasmarket.app/download).
Addons cannot use the network, so the app does it for them; until 1.2.28 this needed the separate addon
Midas_Uplink, which is now part of Midas: once the companion app is version 1.3.0 or newer, delete the
Midas_Uplink folder - your settings carry over (an older app still needs it, so update the app first).

- **Share my scans** (Settings > Data sharing or `/midas datalink on`, **off by default**): after every full scan
  the offer book (the 20 cheapest unit prices of each item, units and auctions listed) is handed to the app,
  which uploads it after the next `/reload` or logout; once per market the daily prices of your last 90 days
  follow. Realm, faction and game version come along, and for the scanned items their names and item data
  (icon, type, level) from the game - no character, account, guild, gold or bag data. While sharing is on,
  a full scan that another addon starts is shared as well, and so is every complete price scan between full
  scans (Midas' own or another addon's): the cheapest unit price and units listed of each item (uploaded
  by the companion app from version 1.3.1).
- **Server prices** (on by default, `/midas prices off`): the app downloads the daily prices of your markets
  into `Prices.lua`; Midas imports them as the source "Midas Server" like Auctionator data - your own scans
  always win. Along with them come the prices every scanner saw over the last 7 days in 3-hour steps: the big
  chart shows them on 1W and 1D between your own scans, and Midas never stores them. Works without sharing; to fetch them the app asks midasmarket.app for the markets you play
  on (realm, faction).
- `/uplink` still works as a short form of the Datalink commands.

## Net worth tracking
Net worth is kept per **realm + faction**: only characters that trade on the same auction house are
added up, and each scope keeps its own daily history.
Each character stores its own bags + money (bank/mail/**active auctions** while the respective window is open).
The **Net Worth** tab sums these across all your characters, values items at their market **Fair price** (or vendor
price), adds the value tied up in active auctions, and writes one daily snapshot to `MidasDB` – so the history
grows by itself. Accuracy improves the more you log into each character (and visit your AH **Auctions** tab so
the active lots get cached).

**Soulbound items are ignored:** a BoE only has market value while it is still unbound, so once it has been
equipped (now soulbound) – or for any looted BoP item – it no longer counts toward net worth.

**Auction discount:** an active auction is not realized gold yet, so it is counted at `ask × sell-chance`.
The sell-chance is high for liquid mats (Crafting ~0.90, Consumables ~0.86) and low for slow movers (Recipes
~0.62, Gear/BoE ~0.45), with an extra haircut the more expensive the listing is (e.g. a 100g+ BoE is cut hard).
This keeps net worth realistic instead of valuing an overpriced BoE at its full asking price. An auction never
counts less than the same items would in your bags (Fair, or the vendor price), so listing something does not
lower your net worth.

## Ledger (beta: every gold and item flow)
The ledger books two things and nothing else: every change of the gold you carry, and every change of the
items in your bags, bank (while it is open) and equipment. Each change is matched to its cause – the
loot window, a quest turn-in, a merchant, the mailbox, the auction house, a flight master, a trainer,
the trade window, a craft, a destroyed item or a used potion – so the booked gold always adds up to your
real gold change. What cannot be tied to a cause is booked honestly as *Other income / Other spending*
(the UNMATCHED share). Items are valued at Fair when they arrive or leave; sales and purchases count at
the gold that changed hands. Moving gold or items between your own characters is a transfer, not income.
Gold counts when it lands in your bags – an auction sale waiting in the mailbox joins when you take it,
which is why the Ledger and the Trades tab (dated by the mail) can differ for a few days.
The ledger starts with version 1.2.17 – nothing before it was ever recorded. It is in **beta**: the
cause matching is still being tuned against real play, so categories may shift between versions.
"Record ledger" (in the Ledger tab and in Settings) stops new bookings.

## Gold timer (gold per hour)
Right-click the minimap coin (or `/midas timer`) and a small stopwatch opens and starts counting what comes
in: looted, quest and sales gold plus the value of the items you loot, gather or receive (Fair, or the vendor
price for items without scan data). Hovering it lists every gold source, your top items, costs such as
repairs, flights, AH fees and the potions or ammo you used up, and the net – each with its rate per hour,
plus the rate of the last 10 minutes. Selling or using loot swaps its counted value for the gold or the
result, so nothing counts twice; gold and items moved between your own characters do not count.
Goods you buy count the same way and what you paid for them comes off (*Paid for goods*), so buying to
resell or to craft adds the margin, not the turnover.
**Pause** stops the clock, **Reset** starts over (it asks once after five minutes), and closing the window
only hides it – the clock keeps going. Each character has its own timer; it survives reloads and logouts
and pauses while you are offline. The timer uses the ledger's cause matching but works with
"Record ledger" switched off too.

## Crafting tree (beta)
The **Crafting (beta)** tab knows every recipe of your game version – Classic Era, TBC Anniversary or WoW Forever,
each from the game's own data tables, so changed Forever recipes show as they are there. Pick an item
(search, **Top crafts**, the *Craft tree* chip on the Charts tab, any item's right-click menu or
`/midas tree <item>`):
- **Top crafts** – the start view lists the crafts with market data by profit now; **All professions** narrows
  it to one profession, **Known recipes** in the bar above to what one of your characters on this realm and faction can make.
  Type part of a name into the search box to filter the list; matches that are not in it, materials included, follow below it.
  **Columns** under the list picks what it shows – profession, materials, AH price, profit, profit with every
  material bought or with make or buy, margin, making saves, units you sold per day (last 14 days),
  **Sell-through**, recipe payoff; a column that does not fit next to the item name says "no room" there. Sell-through is the share of
  your own auctions of the item that sold in the last 60 days, as in Trades > By Item, with the count below ("7 of 9");
  it is grey below 3 auctions, a dash without any, and the first column to make room in a narrow window. Click a column header to sort the list by it, highest first (Payoff: fewest crafts first).
- **Recipe payoff** – for a recipe you learn from an item (Recipe, Pattern, Plans, Formula, Schematic ...): how many
  crafts it takes until their profit after the 5% AH cut has paid for the recipe item, at its cheapest listing
  (or a merchant price Midas knows), now and at Fair. It shows on the recipe item's tooltip (*Payoff*, with the days a
  cooldown recipe needs for it), in the **Payoff** column of Top crafts (with the recipe's price below, or *known*)
  and in the footer of an item none of your characters here knows yet. Recipes taught by a trainer and enchants (no item
  to sell) have no payoff.
- **The tree** – the item sits on the right, its materials fan out to the left, level by level. Every card
  shows the quantity for one craft, what this step costs in total (big) and per unit (small), **now**
  (cheapest listing of the newest scan, Fair when nothing is listed) in gold and **Fair** in purple below
  it, and on its bottom line where it comes from (AH, vendor, CRAFT) and what making it **saves** over
  buying it (or what it would cost extra). Hover a card for the step in numbers: needed, buy, make, saving.
- **The field** – the tree sits in its own framed field with a scroll bar on the right and one at the
  bottom. Drag the field to move the tree, also past its own edges, or use the bars. The mouse wheel zooms around the mouse
  pointer, **−** / **+** in the field's corner zoom in steps of 10%, and **Fit** shows the whole tree
  (click again for 100%). A small tree sits in the middle, and a new item opens with the item in view.
- **Tree or table** – **Tree | Table** in the field's top right corner shows the chain as a table instead: one
  row per step, indented by level, with what making and what buying it costs (the way Midas counts it is
  bright), what making saves and what making it to sell would earn, and **Make | Buy** for each material.
  Your choice counts for this item's tree, table and footer (a gold tag on its card); Top crafts and the
  tooltips keep the cheapest way, and **Reset choices** drops them. The rows count for the items set in the
  footer box. The **TOTAL** row under the last step sums it up: MAKE is everything you buy for the craft, BUY
  the items themselves instead, then the saving, the profit and how many materials you buy.
- **Shopping at the auction house** – the search click (Shift-click unless you changed it) on a card or a
  table row searches the item, and a click on the **TOTAL** row the materials the recipe buys. With
  Auctionator the amount you need for the items set in the footer box goes along, and the TOTAL row or
  **Search all materials** in the right-click menu looks up everything in one list. Without Auctionator the
  search takes the name alone, and the TOTAL row searches one material per click and says how many you need.
- **Make or buy** – each material is bought or made from its own materials, whichever is cheaper right now
  (a green *CRAFT* tag); **+** opens a material's recipe for reference even when buying is cheaper. Off, every
  material is bought. **Buy unknown** next to it only makes a material when one of your characters knows
  its recipe; every other material with a price is bought.
- **Prices** – AH prices from your scans, vendor materials at what a merchant charged you (visit one once;
  until then a marked estimate from the game data). A card without any price says so, and the totals are
  flagged as partial.
- **The footer** – the answer first: **MAKE IT** or **BUY IT** at today's prices and by how much, and what
  crafting one to sell earns after the 5% AH cut. Next to it the numbers behind that – make, buy, making
  saves, sell after cut, profit – now (gold) over Fair (purple), every column explained on hover, for as
  many items as set in the box in its corner (type a number or turn the mouse wheel; 1 = one item). For
  more than one, the bottom line checks your newest full scan: whether enough of each material you buy is
  listed, and how far the prices climb when you buy them all. Below it how much the materials you make yourself cut the cost and which of your characters
  knows the recipe (Midas reads it when you open your own profession window; one linked in chat does not count, and
  Settings > Features > Known recipes forgets them all to start over); the item's card then has a green frame.
  A red card marks a step none of your characters on this realm and faction has the recipe for – the item itself or a material made
  on the way.
- **Cards** – click a card to put that item at the root, right-click it for the item menu (chart, offer
  book, your trades, your stock, watchlist).
- **Side column** – on top the item's other pages as chips (chart, offer book, your trades, your stock,
  watch), then what the item is **used in** (best profit first), what gear **disenchants into** with
  the expected value and whether disenchanting, selling or vendoring pays most, and for dust, essences and
  shards **which disenchants yield them**. Disenchant odds are the known approximate values.
- **Tooltips** – items carry a *Craft* line (cost now and Fair with the profit), gear a *Disenchant* line,
  recipe items a *Payoff* line and materials a *Used in* count; Settings > Tooltips > *Craft cost lines* turns them off.
  *Disenchant results* (off by default) lists under the Disenchant line every possible result with its odds, its count and its price now.
  *Vendor price* (off by default) adds what a merchant pays for one unit, next to what the auction house leaves after its cut.
  *Stack price* (off by default) adds Current and Fair for the stack under the pointer, or for a full stack where the tooltip names no count; with *Vendor price* on, a second vendor line gives the merchant's price and the AH after its cut for that stack. It shows always, or with Shift, Ctrl or Alt chosen only while you hold that key; *Stack price: key hides* turns that around, so the stack lines go while you hold it. *Stack price counts* > All in bags adds up everything your bags hold of the item instead of the one stack. *TSM values* (off by default, offered with TradeSkillMaster installed) adds what TSM holds for the item - min buyout, market value, region market value, region sale rate and sold per day - marked TSM; Midas asks TSM for them while the tooltip shows and neither stores nor shares them, and an item Midas has no price for shows them under the Midas title.
  *Tooltip lines* > Custom shows only the market lines you switch on under *Market lines*: signal and price, sell speed, AH supply, sell odds, what you paid.
  *You paid shows* (Both by default) picks the price in the line of what you paid: the average of all your buys, the price of the last one with its age, or both. Auctions, merchants and trades count, the neutral auction houses too; for gear with a random suffix Last looks for that variant first.
  *Mob value* (off by default) puts the value of a kill on the tooltip of a creature you can attack: from the moment you switch it on, Midas counts the
  loot of the corpses you loot and your own kills that left nothing, and values it at today's prices (auction house after the cut, or the merchant where he
  pays more). *With drops* lists the three drops that bring the most; *Kills count for* keeps the count per account, per realm and faction or per character.
  *Show on key* (Always by default) shows the Midas lines and the tooltip chart only while you hold Shift, Ctrl or Alt over an item.
  *Without the key* (Nothing by default) can leave just the auction house price and the vendor price on the tooltip until you hold it.
- **Charts** – the market line shows **Crafted** (what it costs to make now, with its distance to Current)
  next to Current and Fair. The big chart draws it as a mint line over time: each earlier day priced with
  that day's materials (on 1D each scan with the materials' prices at that moment), so you see what got cheaper
  or more expensive to make; a point at which a material had no price yet stays empty. The *Crafted* tick box in the
  window header, left of *Fair*, hides the line. The preview charts of the Watchlist and Trades tabs draw the
  same line by day; there the same tick box hides it, and Midas remembers both choices apart. Hover the underlined value
  or the *Craft tree* chip next to the name for a small preview of the tree, click to open it.
- **Spread** – the tick box above the big chart (off by default) puts one bar per day behind the price line: how
  the units on offer spread over the prices. Thin stem = the cheapest 25% of the units, thick bar = the middle half
  with a notch at 50%, dimmer stem = up to 95%, fading out where it leaves the chart (the most expensive 5% are left out);
  gold below Fair, violet above. Hover a day for the numbers. Midas records it with each of your full scans and
  keeps 90 days, so it starts with the first full scan on 1.4.13. **Help > Spread bars** shows how to read them.
- **Beta switch** – crafting is in beta. **Enable crafting** next to the BETA plaque in the tab (or Settings >
  *Crafting (beta)*) turns all of it off: the tree, the Crafted price and line in Charts, the tooltip craft
  lines and the *Craft tree* links. The recipes your characters know keep being recorded meanwhile.

**Craft from the tab:** the **Columns** list of an item's table and of Top crafts adds a **Craft** button (off by
default). It makes a step from the materials in your bags, never more than the number in the footer box asks
for; in Top crafts it makes a missing ingredient first (*Prep*). On WoW Forever it shows the progress of the batch,
and Settings > Features can keep the game's profession window out of sight.

## Live Snipe (WoW Forever, switched off by default)
Live Snipe is a module that ships with Midas in a folder of its own (`Midas_Snipe`). It stays off until
you switch it on: **Settings > Live Snipe**, the **Switch on** button of the Live Snipe tab or
`/midas snipe on`. Switched off it does nothing at the auction house.

Switched on, a dock comes with the auction house window. Open one item, set a **buy limit** and, if you
like, a **sell limit**, and press Start: the module asks the auction house for this item every few
seconds. When other sellers offer it at or below your buy limit, the dock's button turns to **BUY**;
while nobody else is below your sell limit and you hold the item in your bags, it turns to **SELL**.
**Every purchase and every post is one press of yours** on that button – the module never buys or posts
by itself. One press buys a stack of goods, too: the module asks for the price of now and takes it only if it is
no higher than what the button showed. **Confirm before buying** (Settings > Live Snipe, off by default) brings the
second press back; the button also asks for it when an item on Auto is clearly above Fair, or when it cannot tell
which question a price belongs to. **Buy when the price moved** (off by default) also accepts a higher price, as
long as the average stays within your buy limit. If the price is higher because someone took a part, the button
turns to BUY with the number that is left. With **Price checks after a hit** (off by default) it shows **CHECK**
while an item has the focus: a press asks for the price of a batch at once and buys it if it averages within your
buy limit. `/midas snipe stats` shows how many presses became a purchase, and
why the others did not. A snipe stops
when you stop it or close the auction house; a search of your own only makes it wait a moment. A typed
buy limit at or above the item's normal price buys nothing – the button shows **CHECK LIMIT** until you
lower it, so a slip like 4g for 4s cannot buy up the market (**Buy limit guard** in Settings > Live
Snipe, on by default). With
**Mouse wheel presses the button** (Settings > Live Snipe, off by default) one notch of the wheel is one
such press while a snipe runs; **Hotkey for the button** (same place, none by default) does the same with a
key of your choice. In combat both have their usual job. The module's own searches leave the offer book and the price chart on the
item you picked.

With **Auto** (a button on the dock and on every terminal) the module sets the two limits of an item itself
and keeps them moving with the market: Buy to a share below the item's normal price - the market level or
Fair - or below the sell wall, where that is lower, and Sell from at the first sell wall (where the offers above Buy to add up to 3 % of all
units listed) or the cheapest regular offer. Settings > Live Snipe
picks the share and the rules. SELL arms once nobody else stands below Sell from - the cheaper offers in
front are bought up first. Typing a limit switches Auto off for that item. The normal price is never above Fair, so in a price spike
Buy to stays below Fair and Auto waits for cheaper offers; when the market stands 25 % or more above Fair, the terminal
and a chat line say so. Auto only sets limits:
every purchase and every post is still your press.

A post asks the price of the cheapest other offer, never less than Sell from; gear that does not stack goes one
copper under it. With **Post at the same price** (Settings > Live Snipe, on by default) switched off, every post and
the sell limit of Auto go one copper under.

**Post qty** (on the dock and on every terminal) is how many units one press on SELL posts; empty posts
everything in your bags. With a number set, the next lot is offered only when your last post is sold.
In the offer book of a running terminal the **SELL FROM** line can be dragged with the mouse: dropped
between two offers, the sell limit goes one copper under the offer below it. The **BREAK EVEN** line is the
lowest price without a loss for a unit bought at Buy to, after the 5% auction house cut (the deposit is not
counted). It moves with Buy to; without one it goes by what you paid for the units in your bags. While you drag, the
marker names the profit or loss per unit bought at Buy to; SELL names a loss before you press, measured by what you
paid for the units in your bags. **Settings > Live Snipe >
Vendor price in the offer book** (off by default) adds what a merchant pays.

**Buy qty** (Buy on the dock) is the most units a snipe buys, counted from Start; empty sets no such limit.
**Min qty** (narrow terminals call the three fields Post, Buy and Min) is the fewest units worth a press: with 3, one or two cheap
units wait on the shelf and the snipe keeps asking for more. Empty buys from one unit on.

Up to twelve items run at once. The Live Snipe tab shows them as a board of **terminals**: one tile per
item with its limits, its cheapest offers and its state, **Add open item**, **Start all** and **Stop
all**. To add an item, type a part of its name (or its ID) into the field above the tiles and pick it, or
shift-click or drop an item there; this also works with the auction house closed. Drag a terminal by its item's name onto another one to change the order. Beside the tiles stand your gold and budget, your bags, the finder and a live log; only terminals
with an item take room. **Full screen** gives the same board the whole screen (Esc leaves it). A **budget** runs down with every purchase and stays down: on your next visit what
was left is the budget, and a budget used up buys nothing until you set a new one. One button serves all items - the one on the dock and the one under the tiles are
the same press - and it takes the item that armed first. The armed items that wait stand beside it under the tiles; a click on one turns the button to it. An armed BUY goes before every other look, and
for a few seconds after a BUY arms and after each purchase only that item is asked for, so the offers
that follow at that price show at once. The terminal in focus glows and counts these seconds; hover them for the
reason. An item whose offers went to others three times in a row
lets the rest go first for a round. While the button has nothing to buy or post, a press on it asks
the auction house right away.

To start with one click there is a **play button at the minimap** (Settings > Live Snipe, off by default). It stands
there as long as no snipe runs. With the auction house open, a click starts your snipes and turns to the Live Snipe
tab. While it is closed, for the way to the mailbox and back, the button stands in cities where you have opened the
auction house before and turns green next to an auctioneer. One click then opens the auction house and the Live
Snipe tab and starts the snipes that ran when you left (or every terminal), in full screen if you used the Full
screen button last. It hides in combat then. With the game's Interact Key option off, target the auctioneer first.
Shift-drag moves it around the map.

The **Opportunity Finder** on the dock looks through your newest scan for bait – a few units of a
common item offered far below its market level – checks the best candidates at the auction house and
lists what is still there. It runs until you stop it and looks at more items with every round, and
snipes go first; a click puts the item on the dock and opens it in the auction house window (as does a click on the dock's item), it never buys. Its **Filter** button (on the dock, the terminals and the
Results view) narrows what it looks at: words of the name (`-word` keeps items out), item level, required level, market
price, units listed, quality and kind, and of a find what it costs and what it earns at the next regular price after the
5% cut. The finder works on stacking goods, so weapons and armor are not part of it. The Live Snipe tab adds up
what your presses bought and posted, per realm and faction. Its **Results** view names the profit on the units you
bought in the last day, week, month, three months or ever: what they sold for after the auction house cut plus what
you still hold at Fair (less the 5% cut), minus what they cost. Sales come from your mailbox; units you used up or
that Midas cannot find are left out, cost included. The item list below names the units bought, sold and still held
of all time; a narrow window leaves out some of its columns. The x of the dock hides it until your next visit, `/midas snipe`
shows or hides it, `/midas snipe off` switches the module off again. On Classic Era and Anniversary
(classic auction house) the module stays inactive.

## Market map
Market map is a module that ships with Midas in a folder of its own (`Midas_Map`) and adds the **Market map**
tab: the auction house as one picture. Every item of the last full scan with prices of at least 4 days and at
least 5 units on offer is a tile, sorted into groups such as Consumables, Enchanting or Herbs.
- **Color** – how the price moved: green got cheaper, red got more expensive, the stronger the color the more (full at
  20%). Compare with yesterday (**1 day**), a week ago (**7 days**) or Fair (**vs Fair**, full at 40%).
- **Size** – Fair times the units offered near the market price, softened so that a few expensive items do not
  fill the picture. Units count up to 15% above Fair, or above the cheapest offer where even that one costs more;
  overpriced offers do not make a tile larger. **Equal** gives every item the same size. This is supply: the
  auction house does not tell what was sold.
- **Items** – materials and consumables, or gear, recipes and the rest as well.

Hover a tile for its tooltip and the numbers behind it, click it for its chart, right-click it for the item menu;
Shift, Ctrl and Alt clicks do what they do on every item. A click on a group's name shows that group alone. For the
Start page there is a **MARKET MAP** tile (**Arrange tiles**); it follows the switches of the tab, and a click on a group's name shows that group alone on the tile. The same three
switches stand in **Settings > Market map**, and `/midas marketmap` opens the tab. The module only reads, and it works
the map out only after you looked at it in this session.

## Shopping Lists
Shopping Lists is a module that ships with Midas in a folder of its own (`Midas_Shop`) and adds the
**Shopping** tab. Until you open that tab it does nothing: a scan computes nothing for it, and it does
not listen to the auction house's searches before your first **Check now**.

A shopping list holds the items you want to buy, each with a **price limit** of your own or, left empty,
Midas' Fair price, and an amount if you like. The tab shows the newest price Midas knows for each item,
how far it is from your limit and how old that price is; what is at or below its limit stands on top in
green. Add an item from its item menu (**Add to shopping list**), by its name, its ID or a shift-clicked link in the
field of the tab, or with `/midas shop-add`. Up to 20 lists of 200 items each. **Watch all** puts every item of
the shown list on your watchlist, in a group named after the list; items that have a group already stay in it.

**Import / Export** shows the list as text in Auctionator's format: copy it, or paste lists over it and
press Import. Price limits and quantities come along, items join a list of the same name, and nothing on
your lists is removed. Names work for items Midas has seen in a scan, in the language of your game.

**Disenchant deals** is a list that fills itself from your last full scan: weapons and armor whose cheapest
price is below what disenchanting them is worth - the materials at today's prices after the 5% auction
house cut - with profit and margin. **Settings > Shopping Lists** sets the minimum profit and margin, the
qualities and the most to pay. **Check now** asks the auction house for the items of a normal list once,
one after another, and shows the price of right now; weapons and armor keep their scan prices, your own
searches go first. The module finds and sorts, it never buys: a click on an item opens it in the auction
house window, and buying it is your own click there. On the classic auction house the prices come from
your scans.

## Trading history & sellability
The **Trades** tab needs no setup beyond **collecting your auction-house mail**. Whenever your mailbox is open,
Midas reads the AH mails and records each event into `MidasDB.trade` (account-wide):
- **sold** – your auction sold (net proceeds = the gold actually in the mail; the AH cut is read from the invoice),
- **returned** – an auction expired and came back unsold,
- **bought** – you won an auction (counts against your profit),
- **outbid** – your bid was refunded (logged, but never counted as profit).

Mail subjects are matched via WoW's own localized strings, so this works in every client language, and each
physical mail is de-duplicated so re-opening the mailbox never double-counts. Trades are dated by the day
their mail arrived.

Three more sources join in:
- **vendor buys** – booked once the gold has left; buys of items you never sell (arrows, drinks) count as
  own use, not as trading cost,
- **sales to a vendor** – booked once the gold has arrived, per item and day. Net Worth shows them as *Sold to
  vendor* and no longer as consumed, and the gold for units you bought counts in the net P/L. They stay out of
  the average sale price, the sell-through and Fair, and are not listed in the History,
- **the player trade window** – items one way and gold the other book as *Trade sell* / *Trade buy* (the gold
  split over several items by Fair); swaps and gifts are listed without a price, trades with your own
  characters are transfers and stay out. Trade-window sales count toward your gold, not toward the
  auction sell-through.

**Sellability** is the sell-through rate over the last 60 days: `sold / (sold + returned)`.
- **Underpriced** (~all sold) → you probably could have asked for more,
- **Well priced** (some sold, some returned) → the price was about right,
- **Overpriced** (~all returned) → it was listed too high.

Items need at least 3 finished auctions in the window before they get a rating. Thresholds live in `Core.lua`
(`SELL_WINDOW`, `SELL_MIN_N`, `SELL_HOT`, `SELL_COLD`).

**Minimap sell tips:** mouseover the minimap button lists 3–4 items from your **own holdings**
(bags, bank, mail) whose current price is above **Fair** – sorted by sell score
(distance above Fair × liquidity × confidence). Bags are read live; bank and mail are remembered
once you open the respective window.

## Public API (for other addons / TSM)
Midas exposes its numbers on the global table **`MidasAPI`** (available as soon as the addon
loads; no embedding needed). Prices are **copper**, odds are fractions (0–1), and every getter
returns `nil` while Midas has no data for the item (`Has` and `IsWatched` return `false`). `item` accepts an itemID (number or string),
a full **item link**, or a raw archive key (`gr:...` for suffixed gear).

- `MidasAPI.GetFairPrice(item)` / `GetCurrentPrice(item)` / `GetQuickSellPrice(item)` – the three
  headline prices. **TradeSkillMaster** can consume them directly as external price sources
  (e.g. `MidasMarket`, `MidasCurrent`, `MidasQuickSell`) – TSM passes item links, which work as-is.
- `MidasAPI.GetSellOdds(item, ask)` – estimated chance that ONE 48h auction at `ask` sells
  (omit `ask` for the current price).
- `MidasAPI.GetScore(item)` – the opportunity score (for ranking items against each other).
- `MidasAPI.GetMarketInfo(item)` – one table with fair/current/quick, odds, opportunity score,
  median/min/max, 7-day floor, liquidity class, avg daily quantity and data depth.
- `MidasAPI.GetHistory(item, days)` – the daily price series `{day, time, low, qty, last}`, oldest first (`last` = the
  price of the day's last scan where it differs from `low`, since Midas 1.4.14; `span` = 7 or 28 where one
  entry covers a week or four, since 1.4.15: the median `low` and average `qty` under the middle day).
- `MidasAPI.GetIntraday(item, hours)` – your own scans of the item `{time, day, low, qty}`, oldest
  first (a short tail of the last days); `GetServerIntraday(item, hours)` – the same from
  midasmarket.app (median of all scanners per time bucket, with `from`/`to`). Plain item ids only.
- `MidasAPI.GetLivePrice(item)` – the newest price the AH showed after your last full scan
  `{low, qty, time, day, listed, current}`.
- `MidasAPI.GetMarket()` – this character's auction house (client, region, realm, faction, ruleset);
  `GetServerInfo()` – the state of the server prices (Midas Companion)
  `{enabled, app, checked, market, time, itemCount}`; `GetServerHistory(item, days)` – the
  server's daily prices `{day, time, low, qty}`, oldest first (plain item ids only).
- `MidasAPI.GetScanState()` – the AH scan right now `{active, kind, frac, label, ahOpen, cooldown}`
  (`kind` = `"full"`, `"quick"` or `"price"`; `cooldown` = seconds until a full scan is possible,
  always 0 on the classic AH).
- `MidasAPI.RequestScan(kind, items)` – start a scan like the Scan button: `"full"` (default),
  `"quick"` (optionally for a list of up to 500 item ids) or `"price"` (quick and price scans only on
  the modern AH; `Has("scan.request")` is true on both). It only starts while the AH is open and
  no scan runs, and returns `true` or `false` plus a reason, checked in this order: `"invalid"`
  (unknown kind), `"unsupported"` (not possible on this client), `"closed"` (before login or AH
  closed), `"busy"` (a scan runs or the last one's `SCAN_COMPLETE` / `SCAN_STOPPED` are still
  due, or the call comes from a `SCAN_STARTED`, `SCAN_PROGRESS`, `SCAN_STOPPED` or
  `SCAN_COMPLETE` callback – use `C_Timer.After`), `"invalid"` (bad items), `"cooldown"` (full
  snapshot locked), `"fresh"` (less than 60 s since the last requested scan ended or since the
  player's own search stopped a scan, less than 10 s since the player searched – modern AH
  only –, or prices scanned less than a minute ago) and `"empty"`. A refusal never prints to chat; a
  requested full scan prints one line ("another addon asked for a full scan."). Whether the game
  lets a full scan start without a key press or click of the player is not confirmed on every
  client – then the call returns `false, "unsupported"`, or the scan ends with `SCAN_STOPPED` and
  stores nothing.
- `MidasAPI.GetWatchlist()` / `IsWatched(item)` – your watchlist with its groups;
  `GetAlerts()` – your price alerts on this realm.
- `MidasAPI.AddToWatchlist(items, group)` – puts a list of items on the watchlist, into the group of that name
  (made if there is room); returns how many were added, how many were on it already and the group's name.
  Call it from a click of the player. `Has("watchlist.add")`, since Midas 1.4.12.
- `MidasAPI.FormatClock(ts, seconds, tight)` – a time of day the way the player's game clock shows it
  (14:05 or 2:05 PM). `Has("clock")`, since Midas 1.4.12.
- `MidasAPI.GetCraftCost(item)` – what one unit costs to make `{now, fair, complete, spellID, yield}`.
- `MidasAPI.GetDisenchantValue(item)` – what disenchanting one of the item is worth
  `{now, fair, complete, vendor, best, quality, ilvl, results}` (weapons and armor, uncommon to epic;
  `results` = the materials, most likely first, `{item, chance, lo, hi, now, fair}`); nil when the item
  cannot be disenchanted or its item info is not loaded yet. `Has("disenchant")`, since Midas 1.4.7.
- `MidasAPI.GetTradeLog(item?, days?)` – your sales and purchases on this market, oldest first
  `{item, kind, count, gross, fee, net, day, time, src}` (`kind = "vendor"` = sold to a vendor; `item` is nil when
  Midas does not know the name in a sale mail). `Has("tradelog")`, since Midas 1.4.11.
- `MidasAPI.GetOwned(item)` – units your characters on this market have
  `{total, listed, transit, sold, soldGold, mailTime}` (`total` includes listed and transit; `sold` = sold, the gold
  still on its way). `Has("owned")`, since Midas 1.4.11.
- `MidasAPI.GetDepth(item)` – the offer book (sell-side depth) of the newest scan `{ts, units, auctions, levels}`;
  `GetDepthSnapshot()` returns it for every item plus the market (client, region, realm, faction, ruleset).
- `MidasAPI.GetSpread(item)` – how the units of the newest full scan spread over the prices
  `{day, time, p25, p50, p75, p95}`: up to `p25` the cheapest quarter is listed, and so on. Plain item ids only.
  `Has("spread")`, since Midas 1.4.14.
- `MidasAPI.GetLastScanRows()` – the rows of the newest price scan `{ts, depth = false, market, items = {[itemID] = {low, qty}}}`;
  nil once a full scan followed (use `GetDepthSnapshot()` then).
- `MidasAPI.GetTradeStats(item)` – your own record: sold/expired, sell-through, avg buy,
  median sell, units sold per day over the last 14 days, sellability rating.
- `MidasAPI.GetNetWorth()` – account totals (money/items/auctions, graveyard, per character).
- `MidasAPI.GetItemKeys()`, `GetLastScanDay()`, `GetLastScanTime()`, `GetVersion()`, `IsReady()`.
- `MidasAPI.Has(feature)` – check for a feature instead of a version number: `prices`, `history`,
  `depth`, `scanrows`, `trades`, `networth`, `events`, `import`, `market`, `intraday`, `live`,
  `server`, `watchlist`, `alerts`, `craftcost`, `ready`, `server.history`, `scan.state`,
  `scan.request`, `events.scan`, `events.alert`, `events.trade`, `events.ah`, `events.server`,
  `modules` and `modules.ui` (only while the Midas window is loaded), `tiles` (API version 4: a
  module's tile on the Start page), `tiles.high` (since Midas 1.4.14: tiles over two rows), `search.background` (since Midas 1.4.2, on clients with item
  searches), `modules.pages` (API version 5: a module's pages of an item), `disenchant` (since Midas 1.4.7), `watchlist.add` and `clock` (since Midas 1.4.12),
  `tradelog` and `owned` (since Midas 1.4.11);
  unknown names return `false`.
- `MidasAPI.BackgroundSearch(itemID)` – call it right before your own
  `C_AuctionHouse.SendSearchQuery` for that item: the answer still becomes the item's live price, but
  the offer book and the price chart at the auction house keep the item the player picked. It covers
  that one search and its answers for 10 seconds; a search of the same item by the player ends it.
- `MidasAPI.RegisterCallback(event, fn)` for `"SCAN_COMPLETE"`, `"ANALYSIS_COMPLETE"`,
  `"IMPORT_COMPLETE"` and `"READY"` (saved data loaded after login; registered later, the callback
  runs at once) – plus `UnregisterCallback`. Since API version 3 also:
  `"SCAN_STARTED"` `{kind}`, `"SCAN_PROGRESS"` `{frac, label, kind}` (at most 4 per second),
  `"SCAN_STOPPED"` `{kind}` (every end of a scan, the last event of it; a stored full or price scan
  sends `SCAN_COMPLETE` just before), `"PRICE_ALERT"` `{item, price, limit, below}`,
  `"TRADE_RECORDED"` `{kind, item, name, count, gross, fee, net, src, time, day, realm,
  faction}` (a new entry of your trade record; realm and faction as in `GetMarket`),
  `"AH_SHOW"` / `"AH_CLOSED"` `{}` and `"SERVER_PRICES_LOADED"` `{time, itemCount}` (once
  after `READY`, when server prices for this market are loaded).
  Their payload is a fresh copy for each delivery (changing it changes nothing in Midas); all
  callbacks of one delivery share it, so don't change it. A delivery reaches each callback
  registered when it began and still registered at its turn, once.
- `MidasAPI.RegisterImportSource(def)` – feed your addon's price history **into** Midas
  (same contract as the built-in Auctionator/aux sources, see `Import.lua`).

### Modules
Another addon can add a **module** to Midas with one call, `MidasAPI.RegisterModule(desc)`: a tab
of its own (in the tab bar, in front of Settings and Help, until the player moves it), options in Settings, entries in Help, `/midas <id>` commands, rows in the
item menu and the events above. Commands and events work at once, also without the Midas window;
the window builds the rest when it loads. `Has("modules")` is true whenever Midas runs. A module
draws its tab with `MidasAPI.UI`, the same widgets the built-in tabs use; it exists only while the
window (`Midas_UI`) is loaded, `Has("modules.ui")` tells. A module switches the window to a tab or a
chart only in answer to something the player did (a click, a menu row, a command, a setting it
changed), never from a callback that only reads or draws; from a timer or frame of its own only
through the `ui` handed to its `Build`, and only while the player is on that module's tab of the open window. Since API version 4 a module may also bring a **tile** for the Start page
(`tile = { title, sizes, size, tall, high, Build(frame, ui), Refresh(frame, width, height) }`, `Has("tiles")`; `high = true` also offers 2x2 and 2x3, `Has("tiles.high")`):
it starts off the page, the player puts it on in the tray or in Settings, its title row names the module
and opens its tab, and an error shows a card inside the tile. Since API version 5 (`Has("modules.pages")`) a module reaches every page of an item and adds its own:
`ui.OpenItem(item, page)` opens `"chart"`, `"tree"`, `"book"`, `"heat"`, `"trades"` or `"stock"`, `ui.ItemPages(item)` lists the pages Midas has for the item,
`ui.LinkBar(parent, opts)` is the row of chips the Charts and Crafting tabs show for an item, and `itemPages = { { label, short, color, tip, shown(item), extra(item), run(item) } }`
puts a chip of the module on every such row and into the item menu. Since Midas 1.4.9 (`ui.API_VERSION` 3) `ui.Book(parent, opts)` is the offer book as a widget:
`book:SetItem(item)` draws the ladder of the last full scan, `book:SetLevels(levels, item)` levels of the module's own. Every callback of a module runs trapped: ten errors stop the module
for the session (`/midas modules` lists the modules, `/midas modules reset <id>` starts one
again), Midas itself keeps running. The call returns `true` or `false` plus a fixed word and the
field it refers to, and never prints to chat. Every field with its limits is listed at the top of
`API.lua`.

`/midas api` prints the API status in-game; full signatures are documented at the top of `API.lua`.

## Notes
- **Modern flat UI in the Midas gold theme** – warm dark backgrounds, gold edges, and every
  price/value line drawn in gold ("what Midas touches turns to gold"); cool blue marks secondary
  statistics (Floor MA, trimmed days), green/red/purple keep their buy/sell/Fair meaning.
  Ships with a bundled **Inter** font (folder `Midas_UI\Fonts\`) – keep that folder when copying the
  addon; if it is missing, Midas automatically falls back to a built-in font.
- Self-contained: **Auctionator is not required** (any previously imported data stays in the archive).
- **Realm names are Midas' own** (realm + faction), whether Auctionator is loaded or not. History
  that older versions stored under Auctionator's realm name moves over at login; if that name is
  shared with characters of another realm or faction, a chat note names the
  `/midas realmmerge <old name>` to run instead.
- **WoW Forever hides the realm** from addons since the hotfix of 20 November 2026. Midas keeps the
  realm of every character itself (the name the game last gave, else the realm the character is
  stored under, else the realm of its ruleset you played on last); a new account starts as
  "Forever <region> <ruleset>".
  What 1.3.2 stored under an empty realm moves back at login. `/midas market` shows the realm used.
- **Archive size.** Every daily price of every item takes room in the SavedVariables, and
  the server prices of the companion app, Auctionator and aux fill up to 90 days per item - a busy
  market can reach more than a million of them, which costs memory and can make the game stutter.
  Settings > Advanced > Archive sets how long Midas keeps them: **Keep history** (2 years, 1 year,
  6 months, 3 months or 2 months) and **Keep prices you did not scan** (as long as your own, 90, 30
  or 14 days). Once you pick a shorter time, the clean-up runs at every login without a chat line,
  and **Clean up** (or `/midas prune`) runs it now. Since 1.4.15 the history also gets thinner with its
  age: one price per day for about four months, one per week up to a year (the middle one of its days),
  one per four weeks after that; **Older prices > Every day** keeps them all. Imported days of gear
  variants go after 30 days unless the variant is on your watchlist or has a price alert
  (**Imported prices of gear variants**). The first such clean-up runs a week after the update, or at
  once with **Clean up**. What was removed cannot be brought back, and the imports leave those days out. With a large
  archive Midas does less work in play: after a quick scan, new mail, a price update or a sync
  message it works out only the items that changed.
- Accuracy grows with regular scanning incl. weekends.
- Data source = only what you scan yourself at the AH.
- Vendor items are learned automatically whenever you open a merchant (unlimited, gold-only items),
  and seeded once from Auctionator's vendor cache if that addon is still installed – so they drop out
  of the picks over time. Check the count with `/midas vendor`.

## Parameters
All thresholds live in `Core.lua` under `M.C` and mirror the Excel logic
(`opportunities.py` / `build_full.py`).
