# Midas – Changelog

## 1.4.15 – 2026-12-30
- **Your price history stays small, however long you play.**
  - **Fixed: all data gone after a reload.** With very many prices the saved file grew past a limit of the game, which then loaded none of it. Midas now packs so many prices when you log out, to about a third of the size.
  - **A warning when saved data did not load.** Midas tells you at once which file to copy before the next /reload replaces it.
  - **Older prices are thinned out.** After about four months Midas keeps one price per week, after a year one per four weeks. Long charts keep their shape. Older prices > Every day in Settings > Advanced > Archive keeps them all.
  - **Imported prices of gear variants go after 30 days.** These are the "of the Eagle" kind from Auctionator, often more than all other prices together. Variants on your watchlist or with a price alert keep theirs, and Settings > Advanced > Archive keeps them all.
  - **A week's notice.** The first clean-up runs a week after the update, and the chat says so beforehand. What it removes does not come back.
  - **Quicker login with a large history.** Only the auction house of your character is loaded; the others follow when you look at them.
- **Clearer wording.** The Market map, the charts and the help now say "more expensive" for every price that is higher.
- **Fixed: bars across the whole screen at the auction house.** With TradeSkillMaster's tab open first, the buttons on the docked offer book and price chart grew far too wide and raised a TexCoord error.

## 1.4.14 – 2026-12-30
- **Market map: a new module.** The auction house as one picture, in a tab of its own: every item of your last full scan is a tile, in groups such as Herbs, Enchanting or Consumables. After the update, restart the game once instead of using /reload.
  - **Green got cheaper, red got more expensive.** Since yesterday, in 7 days or against Fair, whichever you pick.
  - **Large tiles for large markets.** A tile grows with what is on offer near the market price; overpriced offers do not count.
  - **From the picture to the item.** Hover a tile for its tooltip, click it for its chart, or click a group's name to see that group alone.
  - **For the Start page too.** Right-click a card title and pick Arrange tiles to put the map there. A click on a group's name shows that group alone, right on the tile.
- **Fixed: Net Worth dropped when you listed an item.** An auction counted at a flat share of your ask, for some expensive items less than half, even when that was far below the market price. It now never counts less than the same item in your bags, so your total may go up once after the update.
- **Live Snipe: quicker purchases.**
  - **One press buys.** The second press for goods is gone. The module still checks the price first and buys nothing that costs more than the button showed. Confirm before buying in Settings > Live Snipe brings it back.
  - **A second chance at once.** When someone takes part of an offer before you, the button turns to BUY with the number that is left, without another search in between.
  - **Price checks after a hit.** Switch them on in Settings > Live Snipe: while an item has the focus, a press asks for the price of a batch right away and buys it if it averages within your limit.
  - **Fewer waits at the auction house.** The module stays below the game's limit of searches per minute, so your purchase does not get stuck behind its own questions.
  - **See how you do.** Type /midas snipe stats for the share of presses that became a purchase, and what went wrong with the others.
  - **Fixed: Auto bought above Fair.** Auto went by the current offers alone, so in a price spike Buy to could climb well above the Fair price. The normal price it works from now stops at Fair, and Buy to stays below it.
  - **Fixed: purchases missing from the budget.** One that went through late, or after Stop, now counts.
  - **Filter for the Opportunity Finder.** Narrow the search by name, level, market price, quality and kind, and by what a find costs and earns. It looks at stackable goods, not at gear.
- **Watchlist: the gap between the two auction houses.** With Neutral AH ticked, the new column "vs yours" compares the neutral price with the one at home; click it to put the largest gaps on top.
- **Start: a tile for every tab.** New in the tray of Arrange tiles; they show once you put them on the page.
  - **Tips.** One tip at a time, first what fits your latest steps, such as a sale, a purchase or a scan, then a random one. A click opens the help page or setting behind it.
  - **Quick settings.** The switches you are most likely to want, without leaving the page.
  - **Live Snipe and Shopping Lists.** Profit, budget and running snipes on one tile, what is below your limits and the best disenchant deals on the other.
  - **Larger tiles.** While you arrange the page, 2x2 and 2x3 next to S, M and L make a tile two rows high: the watchlist, next moves, trading, the chart, best crafts, the market map, Live Snipe and Shopping Lists then show more at once.
  - **Fixed: three rows needed scrolling.** The rows now share the height of the window; only a page that would get too tight to read still scrolls.
- **Charts: see-through trade dots.** Your buys and sells no longer hide the price line and the spread bars behind them.
- **Pop-ups: size, opacity, font and time on screen.** Set how the sold and undercut pop-ups look and how long they stay, with an example on screen while you move a slider.
- **Settings: Text size goes up to 150 %.** Prices in the tables stay whole, and lines without room for it stop at their 130 % size.
- **Help: more answers, and pictures to them.**
  - **The questions people ask most.** The new page Questions answers what came up on Discord, Reddit and CurseForge, from deleting Net Worth days to whether you still need Auctionator or TSM.
  - **See it instead of reading it.** Signal, sell speed, sell rating, offer book and tooltip are explained on your own items, and the lines of a chart, the heat map and Net Worth on a labelled example.
  - **How to read the spread bars.** The new page Spread bars takes one bar from your own last full scan apart, names the shapes to look for and shows what a chart with a full month of bars tells you.

## 1.4.13 – 2026-12-29
- **Trades: what your materials cost, against what the crafted item sold for.**
  - **Margin for crafted items.** By Item now compares the sales of what you made with what exactly those materials cost you, intermediate products included; the cost of one unit stands in Avg Buy, in mint.
  - **Hover a sale to see the purchases behind it.** The tooltip names cost, profit and the lots the sale came from, with their day and price, the oldest units first.
  - **~ marks an estimate.** Materials you found count at their market value, and crafts sold before this version at that day's material prices. After the update, restart the game once instead of using /reload.
- **Gear with a random suffix: a price for every variant.**
  - **Tooltips: fixed a bug where every variant shows the price of the cheapest one.** An item "of the Eagle" now shows what that variant costs, and "(any suffix)" marks the item's cheapest price where the variant has not been seen yet.
  - **Scan: prices per suffix without Auctionator.** The full scan now stores the last price of every variant, so you find it in Charts and can put it on the watchlist or set a price alert; keep the auction house open until the chat says the suffix prices are stored.
  - **History for the variants you follow.** A variant on the watchlist or with a price alert collects a price for every day you scan.
- **Charts: Spread shows how much is on offer at which price.** One bar per day replaces the box plots: a thin stem for the cheapest quarter of the units, a thick bar for the middle half, gold below Fair and violet above. It builds up from your next full scan on and reaches back 90 days.
- **Crafting: the search box filters Top crafts.** Type part of a name and the list narrows to it, with matches outside the list, materials included, right below. Contributed by Scubakay.
- **Live Snipe: the play button stays until a snipe runs.** With the auction house open, one click on the arrow at the minimap starts your snipes and turns to the Live Snipe tab, whatever tab of Midas you are on.
- **Fixed: disenchant values of low-level weapons.** Uncommon weapons of item level 21-30 counted Astral Essence, but outside TBC they give Greater Magic Essence, so their value was far too high in the tooltip, in Crafting and in Disenchant deals. On Classic Era and WoW Forever, gear above item level 65 no longer lists materials from Outland.
- **Fixed: Ledger lists every item of a flow.** Clicking a flow showed only its eight most valuable items, so the list came to less than the band; now all of them stand there, and what was not recorded per item has a line of its own. Up to 40 items per flow and day are kept from now on, up from 12.
- **Fixed: Sells counts what you sold lately.** ~N/day in Top crafts, tooltips and Charts averaged your auctions over up to 60 days, so items that had not sold for weeks still looked busy; it now shows the units you sold per day over the last 14 days.
- **Pop-ups: a shorter sold message.** It names the item and your price, without the note about the mail.

## 1.4.12 – 2026-12-28
- **Crafting: craft right from the tab.** Contributed by Scubakay.
  - **A Craft button for every step.** On an item's table and in Top crafts it makes what you can from your bags, never more than the number in the footer box asks for. Switch it on under Columns, next to the bags and bank columns.
  - **Prep in Top crafts.** Is an ingredient missing that you can make yourself, the button makes that one first.
  - **Progress on the button (WoW Forever).** It counts the finished crafts and fills with the cast; another click cancels.
  - **Without the profession window (WoW Forever).** Settings > Features > Hide crafting dialog keeps it out of sight when Midas opened it.
- **Neutral auction house: in every place you trade from.**
  - **Trades: Faction or Neutral.** A new column names the auction house of each sale, return and purchase; sales show it for the past as well, purchases and returns from this version on.
  - **Trades: what the auction house kept.** AH Fee shows the cut of a sale next to the price it sold for, and for an auction that came back the deposit you lost, which now counts in net.
  - **Charts: trades at a neutral auction house stand out.** Their dots carry a rose ring, and hovering one names the auction house.
  - **Watchlist: a Neutral AH checkbox.** It switches the table to the prices of your scans at a neutral auction house, next to Fair and the price at home.
  - **Start: the neutral price in Next moves.** BUY and SELL ideas name what the item last cost at a neutral auction house, if you scanned one within two weeks.
- **Live Snipe: the focus shows, and it moves on.**
  - **See which item is being undercut.** Its terminal glows and counts the seconds for which the auction house is asked for this item alone; hover the count for the reason.
  - **Three misses, then the others.** An item whose offers go to others three times in a row lets the other terminals go first for a round, instead of keeping the focus for minutes.
  - **Fixed: Min qty missing on narrow terminals.** The field no longer disappears on narrow terminals; there the three quantity fields share the line under the short names Post, Buy and Min.
  - **Fixed: BREAK EVEN did not follow Buy to.** With units in your bags the line stood at what those had cost, whatever you typed. It is now always the lowest price without a loss for a unit bought at Buy to, after the 5 % auction house cut.
- **Tooltips: more in the Midas window, less elsewhere if you like.**
  - **Just the prices, the rest on Shift.** Settings > Tooltips > Without the key leaves only the auction house price and the vendor price on an item until you hold Shift, Ctrl or Alt.
  - **The Midas lines inside the Midas window.** Hovering an item in the Watchlist, Trades, Crafting and every other tab now shows the same lines as in your bags, with the disenchant value and the AH supply.
- **Charts: how far a price spreads.** Tick Spread above the chart and box plots stand behind the price line, one per day, week or month: lowest and highest price, the middle half and the median, with the numbers when you hover.
- **Pop-ups: sold and undercut, if you want them.**
  - **Auction sold.** A small pop-up names the item the moment one of your auctions sells, wherever you are. Settings > Auction house > Auction sold switches it on.
  - **Auction undercut.** Another one tells you when Midas sees a price below yours: after a scan, when you look at the item in the auction house, or through data sharing. Switch it on in the same place; drag either one to where you want it.
- **Shopping Lists: watch a whole list.** Watch all puts every item of a list on your watchlist, in a group named after the list.
- **Settings: a font of your choice.** Settings > Interface > Font switches all Midas windows between Inter, the game's own font and a narrow one.
- **Times follow your game clock.** With the 12-hour clock in the game's settings, Midas now writes 2:05 PM instead of 14:05 everywhere.
- **Fixed: Current for gear with a suffix.** For weapons and armor "of the ..." taken over from Auctionator, Current now is the price seen last instead of the lowest of the day.
- **Fixed: crafted wands and disenchanting.** Lesser and Greater Magic Wand and Lesser and Greater Mystic Wand no longer show a disenchant value; the game does not let you disenchant them.
- **Watchlist: two fixes.**
  - **Fixed a bug where many groups run into the preview chart.** Group chips that do not fit now wrap onto the next line, and the table moves down with them.
  - **Fixed a bug where "price alerts" covers the preview's title and help.** The link now has a line of its own.

## 1.4.11 – 2026-12-23
- **Live Snipe: new terminals by name, and a hotkey.**
  - **Add items by name.** Type a part of a name into the field above the terminals and pick the item; an ID, a shift-click or a dropped item works too, also with the auction house closed.
  - **Min qty: leave the bait.** On terminals wide enough to show it, such as those on the full screen, Min qty sets the fewest units worth a press. A single cheap unit then no longer keeps the button busy while the large lot behind it comes and goes.
  - **Your own order.** Drag a terminal by its item's name onto another one to put it there; the order is saved.
  - **The strip with the button shows more.** Beside the button stand the item it serves, with its lowest price and the units in your bags (on the full screen its two limits as well), and the armed items that wait. Click one of those to turn the button to it.
  - **Profit over a day, a week, three months.** The Results view adds up what became of the units you bought in 1D, 1W, 1M, 3M or all time: what they cost, what they sold for after the auction house cut, and what you still hold at Fair. Sales count once you have opened your mailbox. Its item list names the units sold and still held next to those bought.
  - **A hotkey for the button.** Settings > Live Snipe > Hotkey for the button takes a key of your choice, with Shift, Ctrl or Alt if you like, or an extra mouse button. While a snipe runs, one press of it is one press on BUY, CONFIRM or SELL; after that, and in combat, the key has its usual job back.
  - **Back from the mailbox in one click.** Settings > Live Snipe > Play button at the minimap adds a play arrow for the time the auction house is closed, in cities where you have opened it before. Next to an auctioneer it turns green: one click opens the auction house and the Live Snipe tab and starts the snipes that ran when you left. It remembers whether you use the full screen.
  - **Auto: Sell from stays near the front of the market.** The sell wall is now where the offers above Buy to add up to 3 % of all units listed. Before, a single price had to hold 10 %, so an item listed at many prices got a limit far behind thousands of cheaper units.
  - **Auto: Buy to keeps its distance.** Buy to now lies your share below the normal price or the sell wall, whichever is lower. Before, expensive offers at the back of the list could lift it to just under Sell from.
  - **Auto: a warning in a price spike.** When the market stands 25 % or more above Fair, the terminal and a chat line say so, and a BUY that costs 10 % or more above Fair turns the button orange and names the percentage.
  - **Posts no longer undercut.** Goods that stack now post at the price of the cheapest other offer, and Auto puts Sell from on the sell wall itself. Settings > Live Snipe > Post at the same price switches back to one copper less.
  - **Fixed: BREAK EVEN counted purchases still in the mail.** A few cheap units waiting in your mailbox could pull the line below what the units in your bags cost. It now goes by the purchases that have arrived.
  - **Fixed: the item tooltip in the middle of the screen.** In the Live Snipe tab it now opens at the item's icon and shows the Midas lines and the price chart, as everywhere else.
  - **Fixed: overlapping text in the terminals.** The rows of the offer book now grow with Settings > Text size.
- **Net Worth: every item in one list.** "all items" on the Net Worth tab lists what all your characters on this realm and faction hold, with who holds it. Filter it by character, asset class, or bags, bank and mail; the place filter also works for a single character.
- **Crafting: fixed a bug where recipes from other players' linked profession windows count as known.** Open your own profession windows once and WoW Forever clears the wrong ones; Settings > Features > Known recipes > Forget starts over for all characters.
- **Charts: short dips no longer bend the price line.** A single cheap offer that is gone by the next scan, often bait, used to pull a whole day down. The line now stays at the market price; hover the day to read the dip. A price that falls and stays down is drawn as before.
- **Fixed: the offer book at the auction house stood still between full scans.** On WoW Forever it now follows the list the auction house shows for the item, on the Buy and the Sell tab, and says "live" in its header. The refresh button next to Midas Scan asks for that list too.
- **Modules: your trades and your stock of an item.** `MidasAPI.GetTradeLog` lists your sales and purchases, `MidasAPI.GetOwned` counts what your characters hold, have listed or have sold.

## 1.4.10 – 2026-12-22
- **Live Snipe: more control over buying and selling.**
  - **No more selling at a loss by accident.** A BREAK EVEN line in every running offer book shows the lowest price that covers what you paid after the auction house cut; dragging SELL FROM names the profit or loss per unit, and SELL names a loss before you press. Settings > Live Snipe can add the vendor price to the book.
  - **Buy qty.** The most units a snipe buys, counted from Start: set 20 and BUY rests once you have 20, whatever else is within your limit. Empty means no such limit, as before.
  - **Posts run for the medium duration.** Long was the preset and costs the highest deposit. Yours moves to Medium once; Settings > Live Snipe > Auction duration sets it back.
  - **Fixed: a post at the normal price above cheaper offers.** When the auction house sent an empty list for a moment, SELL took the market for sold out and asked the item's Fair price. It now looks again several times before it believes an empty market.
  - **Fixed: a button stuck on Stopped.** Stopping one terminal no longer covers the snipes that still run.
- **Shopping Lists: by name, and to and from Auctionator.**
  - **Add by name.** Type an item's name, or a part of it that fits one item only. Midas knows the names of items it has seen in a scan.
  - **Import / Export.** Paste lists from Auctionator, limits and quantities included, or one item name per line; the same window copies your list out.
- **Net Worth: sales to a vendor count.** Units you sell to a vendor now show as "Sold to vendor" with the gold they brought, instead of reading as consumed and as a loss; the net P/L in Trades and on Start counts that gold for units you bought. Average sale, sell-through and Fair stay as they are. Counts from this version on.
- **Fixed: scans by Auctionator that Midas missed.** When the server was slow to answer one full scan, Midas ignored Auctionator's next one 15 minutes later. It is stored now.
- **Fixed: the get-started tour stays open.** Show me opens the place and turns to the next page instead of closing the tour, and a milestone tip waits until you are done.
- **Fixed: an error message at item tooltips.** The price chart below an item tooltip no longer stops with "secret number value" while it places its date labels.

## 1.4.9 – 2026-12-22
- **Live Snipe: a guard for the buy limit.** A typed buy limit at or above the item's normal price no longer buys anything: the button shows CHECK LIMIT until you lower it. A slip like 4g for 4s cannot buy up the market any more. Limits set by Auto are not affected; Settings > Live Snipe > Buy limit guard switches the check off.
- **Disenchanting: a bonus for buffs, if you want it.** Settings > Tooltips > Disenchant bonus adds the extra materials a buff like the camp buff of an Arcane Salvager gives on uncommon gear. You set the percent you see on average; tooltip, Crafting and Disenchant deals count with it.
- **Modules: the offer book as a widget.** A module can now put Midas' offer book into its own tab with `ui.Book`, for an item of the last scan or for price levels of its own.

## 1.4.8 – 2026-12-22
- **Live Snipe: the price per piece in the log.** Each purchase and post in the live log now names the price of a single piece next to the sum.
- **Fixed: two error messages.** The price chart at the item tooltip no longer stops with "secret number value", and Mob value no longer makes the game report a protected function when it switches on.

## 1.4.7 – 2026-12-21
- **Auction house: move the docked helpers.** Settings > Auction house > Move the docked helpers unlocks offer book, price chart and sell helper: drag one to a place of its own, pull its corner for another size, then switch the option off to lock it there. Reset docks them to the auction house window again.
- **Shopping Lists: a new module.**
  - **Lists with a limit per item.** Up to 20 lists of items you want to buy, each item with a price limit of your own or Midas' Fair; what is at or below its limit now stands on top in green.
  - **Disenchant deals.** A list that fills itself from your last full scan: weapons and armor below what disenchanting them is worth, with profit and margin. Settings > Shopping Lists sets the conditions.
  - **Check now.** At the auction house of WoW Forever one click asks for the items of a list once, one after another, and shows the price of right now.
  - **It finds, you buy.** The module finds and sorts; a click opens the item in the auction house window, and buying it is your own click there.
- **Live Snipe: more to see and hear.**
  - **Automatic limits.** The new Auto button on the dock and on every terminal sets Buy to and Sell from by itself: the buy limit a share below the item's normal price (market level or Fair), the sell limit just under the first sell wall or the cheapest regular offer. Both follow the market while the snipe runs, and SELL arms once the cheaper offers in front are gone. Settings > Live Snipe picks the share and the rules; buying and posting stay your press.
  - **Post in lots.** The new Post qty field on the dock and on every terminal sets how many units one press on SELL posts; the next lot is offered when your last post is sold. Empty posts everything in your bags, as before.
  - **Drag the sell limit.** In a terminal's offer book the SELL FROM line can be dragged with the mouse: drop it between two offers and the limit goes one copper under the offer below it.
  - **The lowest price seen.** While a terminal watches, its status line names next to the cheapest offer of now the lowest price it saw since the snipe started.
  - **Pick the alert sound.** Settings > Live Snipe > Alert sound offers five sounds for the moment BUY or SELL appears; picking one plays it.
  - **The mouse wheel leaves the windows alone.** With "Mouse wheel presses the button" on, a notch no longer brings the auction house and its docked helpers in front of the Midas window.
  - **The book stays while it refreshes.** A terminal that asks the auction house again shows its last offers greyed out instead of an empty book.
- **Modules: the disenchant value of an item.** `MidasAPI.GetDisenchantValue(item)` hands out what disenchanting an item is worth at today's prices, with its results and odds; `MidasAPI.Has("disenchant")` tells whether this Midas has it.

## 1.4.6 – 2026-12-19
- **Live Snipe: everything in the window.** The tab now shows your gold and budget, your bags, the finder and the live log beside the terminals, as the full screen does; the budget and the finder are set right there. Only terminals with an item take room, so their offer books get all of it.
- **Tooltips: more lines on request.**
  - **Stack price on a key.** Settings > Tooltips > Stack price now offers Always, Shift, Ctrl or Alt: with a key, the stack lines show only while you hold it over an item. "Stack price: key hides" turns that around.
  - **Stack price for all you carry.** "Stack price counts" > All in bags adds up everything your bags hold of the item instead of the one stack under the pointer.
  - **Vendor price for the stack.** With Stack price and Vendor price both on, a second vendor line shows what a merchant pays for the stack under the pointer, next to what the auction house leaves for it after its cut.
  - **TSM values.** With TradeSkillMaster installed, a new option (off by default) adds what TSM holds for the item: min buyout, market value, region market value, region sale rate and sold per day. Midas reads them while the tooltip shows and marks them TSM; they are not stored, shared in the guild or uploaded.
- **Search: quicker and more forgiving.**
  - **Several words in any order.** The item search boxes of the Watchlist, Charts, Trades and Crafting now find an item when every word you type is in its name - "goblin fuel" finds Goblin Rocket Fuel.
  - **Waits until you stop typing.** The search boxes filter after a short pause instead of on every letter, so typing stays smooth with a large archive; Enter searches at once.
- **Gold timer: a resale counts its margin.** Goods you buy now come in at their value like loot, and what you paid for them comes off; buying for 50g and selling for 60g adds 10g instead of 60g. The tooltip shows it as "Paid for goods".
- **Net Worth: sold auctions count right away.** An auction that sold shows on your Auctions list until its gold is mailed; Net Worth now counts that gold from there on instead of dropping until your next mailbox visit, and the list is read again after you post, cancel or sell.
- **Heat map: easier to read.**
  - **Opens on prices.** The page starts on Lowest price vs Fair; Units listed holds until you log out.
  - **The 7-day row names its marks.** Best buy and best sell stand under their cell, a time of day seen on too few days says so, and an outline now only means a time of day that was never scanned.
  - **Best times, ranked.** The lists read Best buy times and Best sell times and number their entries from best to third.

## 1.4.5 – 2026-12-17
- **Live Snipe: complete overhaul.** The module now watches several items at once and puts all its speed on a price that triggers.
  - **Several items at once.** Up to twelve snipes run side by side; one button serves them all, an armed BUY goes before every other look, and a search of your own no longer ends a snipe.
  - **Terminals.** The Live Snipe tab is a board with one tile per item - its limits, its cheapest offers and its state - and a full screen with your gold, your bags, the finder and a live log.
  - **Focus after a trigger.** For a few seconds after a BUY arms, and after each purchase, only that item is asked for, so the offers that follow at that price show at once.
  - **Refresh on a press.** While the button has nothing to buy or post, a press on it asks the auction house right away.
  - **Opportunity Finder keeps watching.** It runs until you stop it and casts its net wider with every round; snipes go first.
  - **Rolling budget.** What you spend stays off the budget: on your next visit, what was left is your budget.
  - **Log per faction.** Purchases, posts and their sums are kept per realm and faction.
- **Tooltips: new lines, and a switch for each.**
  - **Pick the lines yourself.** Settings > Tooltips has a switch for every market line - signal and price, sell speed, AH supply, sell odds, what you paid - next to Full, Reduced and Off.
  - **Stack price.** A new option adds Current and Fair for the stack under the pointer, or for a full stack; it is off by default.
  - **Mob value.** Switched on, Midas counts the loot of your own kills and shows on a creature's tooltip what a kill brings at today's prices - counted per account, faction or character; it is off by default.
  - **Disenchant results with icon and rarity colour.** The rows under the Disenchant line show each result's icon and its name in the colour of its rarity.
- **Auction house: a refresh button next to Midas Scan.** One click brings fresh prices for what is open - the item of offer book and price chart, the sell helper's items and the open Midas tab - and fills the docks again (WoW Forever).
- **Tabs: a full bar scrolls, and module tabs start in it.** With more tabs in the bar than fit, the row turns into a carousel that runs all the way round - the mouse wheel moves it, a small mark shows where it starts again, and the tab you open slides into view. Module tabs such as Live Snipe now start in the bar instead of the More menu; a layout you arranged stays as it is.

## 1.4.4 – 2026-12-16
- **Right-click: the item menu everywhere.** On the Start page, in the Watchlist and on price alerts a right-click now opens the item menu like on every other page; adding to and removing from the watchlist is a row in it.
- **Auction house: the docks make way for other windows.** The offer book and the price chart no longer cover a game window that is open right of the auction house, such as your professions; they come back when it closes. A new option in Settings > Auction house keeps them from opening with the last item.
- **Tooltip: disenchant results, if you want them.** Settings > Tooltips > Disenchant results lists under the Disenchant line what gear can turn into, with odds, count and the price now; it is off by default.
- **Crafting: recipes match the December hotfixes (WoW Forever).** Flasks, elixirs and potions cost the reduced herb amounts, and the crafted gear recipes changed since launch use the materials the game asks for now.
- **Auctionator scans: gear variants follow right away.** After a scan Midas reads along, the prices per suffix variant are imported at once instead of at the next login.
- **Live Snipe: the button says why a purchase did not happen.** When someone else was faster, it shows that and the cheapest offer of now for a few seconds.
- **Modules: every page of an item, and chips of their own.** Public API v5: a module opens an item's craft tree, offer book, heat map, trades or stock, shows the same row of chips as the Charts and Crafting tabs, and adds its own chips to those rows and to the item menu.
- **Prices: fixed a bug where the current price stayed on an old low after a scan.** Away from UTC, server prices were filed a day ahead and hid today's scans until midnight.

## 1.4.3 – 2026-12-13
- **Tooltip: vendor price, if you want it.** A new option in Settings > Tooltips adds what a merchant pays for the item, next to what the auction house leaves after its cut; it is off by default.
- **Tooltip: only while you hold a key.** A new option in Settings > Tooltips shows the Midas lines and the tooltip chart only while you hold Shift, Ctrl or Alt over an item; by default they show always, as before.
- **Crafting: shop for materials with a click.** At the auction house, Shift-click a card or a table row to search the item, and click the TOTAL row to search the materials - with Auctionator all at once with the amounts you need, without it one material per click.
- **Live Snipe: a click opens the item at the auction house.** A click on the dock's item or on a find puts the name into the search box and opens its offers; a running snipe goes on.
- **Item clicks: the search click searches everywhere.** In Trades and Net Worth it now searches the auction house when you stand at it, as on the other pages.

## 1.4.2 – 2026-12-12
- **Faster with a large archive.** Midas now recalculates only the items that changed instead of the whole market, so new mail, a price update or a sync message cost far less.
- **Archive: keep less if you like.** Two new settings under Advanced > Archive limit how long Midas keeps prices - your own scans and the ones filled in from the server or other addons; by default everything stays as before, and the clean-up runs by itself at login only once you pick a shorter time.
- **Live Snipe: the mouse wheel can press the button.** A new option in Settings > Live Snipe makes one notch of the wheel one press on BUY, CONFIRM or SELL while a snipe runs; it is off by default.
- **Live Snipe: offer book and price chart stay on your item.** The module's own searches no longer move the two docks or the item remembered for your next visit; other addons can announce such searches with MidasAPI.BackgroundSearch.
- **Crafting: recipes match the current game version.** Bags, two cooking recipes and the SAF-T engineering recipes on WoW Forever use the materials the game asks for now.

## 1.4.1 – 2026-12-11
- **New module: Live Snipe (WoW Forever), switched off by default.** It watches one item at the auction house against your buy and sell limit and turns one button to BUY or SELL - every purchase and every post stays one press of yours; switch it on in Settings > Live Snipe or on its tab, and restart the game once after updating, as it comes as a fifth folder.
- **Auction house: offer book and price chart are back when you open it.** Both docks show the item they showed last as soon as the auction house opens, instead of waiting for your first pick.
- **Auction house: the x of a dock says what it does.** Its tooltip tells that the dock returns with your next visit and where Settings turns it off for good.

## 1.4.0 – 2026-12-10
- **Midas now installs as four folders.** Midas (scans and prices), Midas_UI (the window), Midas_Ledger and Midas_Crafting come in one download, and a folder switched off in the addon list runs Midas without that part; restart the game once after updating, as /reload does not load the new folders. Old files in the Midas folder can stay - they are not loaded.
- **Auction house: Midas Scan without the window.** With Midas_UI switched off, the scan button and the slash commands keep recording prices, and /midas scanbtn unlocks the button for dragging or hides it.
- **Public API v3 for other addons.** MidasAPI now reports the scan state, starts a scan on request, hands out server price history and sends events for scans, price alerts, trades and auction house visits.
- **Modules: other addons can add a tab to Midas.** MidasAPI.RegisterModule adds a tab, settings, help entries, commands and item menu rows, and /midas modules lists what is loaded.
- **Tabs: arrange them your way.** Drag each tab to its place in the bar, into the More menu or off - right-click a tab, /midas tabs or Settings > Interface - and pick whether the window opens on the first tab or the last one used.
- **Start: arrange the page in tiles.** Drag the cards of the Start page to their place, set their width or take them off, add the last chart, your best crafts or the ledger of the last seven days - right-click a card title, /midas tiles or Settings > Interface - and modules can bring a tile of their own (public API v4).

## 1.3.16 – 2026-12-08
- **Auction house: price chart next to the offer book.** The picked item's chart docks beside the offer book on a timeframe of its own, with buttons in both headers to switch either dock on or off.
- **Settings: repair a price spike.** A bought-out market no longer squashes the chart: pick the item and a limit, and the scans above it leave its history - sync, server prices and imports keep them out, and every repair can be undone.
- **Fair follows a price that stays up.** After three scan days in a row on a higher level Fair moves up with it instead of treating the whole week as a spike.
- **Heat map: clearer wording.** Best times now read Lowest buy and Highest sell.
- **Public API v2 for other addons.** MidasAPI now also hands out intraday and live prices, server prices, the market, your watchlist, price alerts and craft costs, with `MidasAPI.Has(feature)` and a READY event.

## 1.3.15 – 2026-12-06
- **Auction house: move or hide the Midas Scan button.** Settings > Auction house unlocks the button for dragging or hides it, for when another addon uses the same corner.
- **Crafting: Known recipes per realm and faction.** Known recipes now counts only your characters on this realm and faction.
- **Tooltip chart: works with PrettyTooltip.** The mini chart now docks to PrettyTooltip's panel instead of the hidden game tooltip.
- **Prices: fixed a bug where auctions grouped at one price were read too low (WoW Forever).** Such auctions keep their price per item, and prices stored too low are corrected once.

## 1.3.14 – 2026-12-05
- **Charts: fixed a bug where gear names carried two suffixes (WoW Forever).** Gear with a random suffix is listed under its one full name again.
- **Charts: fixed a bug where the tooltip of gear with a random suffix showed no stats (WoW Forever).** The tooltip now shows the stats of the variant.
- **Charts: the row for all variants of an item is marked.** The row with the cheapest auction of any variant now reads (any suffix) behind its name.

## 1.3.13 – 2026-12-04
- **Crafting: search materials with their amounts (with Auctionator).** At the auction house, the item menu of a card searches the amount you need for the items set, and Search all materials looks up everything the recipe buys.
- **Charts: fixed a bug where gear with a random suffix showed only its base name (WoW Forever).** Such items are listed under their full name again, with their price history in one chart.
- **Crafting: fixed a bug where the table counted materials per craft instead of per item for recipes that make several items.** Amounts and gold in the table now count per item.

## 1.3.12 – 2026-12-03
- **Charts: price axis labels.** With Price axis labels in Settings > Charts, the big chart shows round price values with faint guide lines along its left edge.
- **Charts: weekday in the price chart.** The date axis and the hover now name the day of the week.
- **Charts: 1W starts at the first scan.** The week chart no longer leaves an empty strip at the left, and Fair and Floor MA start together with the price line.
- **Quick Scan: fixed a bug where a recipe took the price of the item it teaches (WoW Forever).** Recipes are now looked up by name, and such prices already stored are corrected once.
- **Charts: fixed a bug where the glow left dark stripes under price spikes.** The glow now runs evenly under a spike.

## 1.3.11 – 2026-11-30
- **Quick Scan: for the open tab (WoW Forever).** The Quick Scan button scans only the items of the tab you are on, from the crafts on screen to what you hold and your trades, and refreshes the shown item on the Charts tab.
- **Watchlist: group order and group menu.** Drag a group chip or header to reorder, or right-click it to rename, move, sort A–Z or delete the group.
- **Minimap: the coin follows square minimaps.** On a square minimap the Midas coin now sits along its edge like the other minimap buttons.

## 1.3.10 – 2026-11-29
- **Click shortcuts: right mouse button, and outside Midas.** Each shortcut now has a key and a mouse button in Settings > Interface, and both work on items in your bags, on chat links, in the auction house list and at a vendor: post the price card, or open the item's chart in Midas.
- **Help: a searchable Help tab.** Ten topics explain the workflow, every slash command and click and the usual fixes, the search also finds matching settings, and a click puts a command into your chat box.
- **Watchlist: Quick Scan (WoW Forever).** A Quick Scan button next to Scan AH refreshes the prices of your watchlist items alone, without a full scan and its cooldown.
- **Charts: Crafted tick box in the header.** The Crafted tick box of the Charts tab now sits in the header next to Fair, as in the Watchlist and Trades previews.
- **Click shortcuts: fixed a bug where moving the search shortcut to another key moved the price card post with it.** Each shortcut now keeps its own key.

## 1.3.9 – 2026-11-28
- **Settings: reworked and searchable.** The options sit in eight groups with their explanation under each one, a search box finds any option by its name, a word for it or its slash command, and Changed lists everything that differs from a fresh install with a Reset for each.
- **Charts: neutral auction house line.** With Neutral AH line in Settings > Charts, the big chart shows the lowest price of your own scans at Booty Bay, Gadgetzan or Everlook for each day as a rose line next to your faction's prices.
- **Charts: glow under the price line.** A faint gold glow under the price line fades out towards the bottom in the big chart, the preview charts and the tooltip chart, while Fair, Floor MA and the other lines stay as they were.

## 1.3.8 – 2026-11-27
- **Charts: heat map (beta).** The new Heat map page of an item shows its lowest price or the units listed for every 3-hour window of the last 7 days, with the cheapest and most expensive times and the windows that have no scan yet.
- **Watchlist and Trades: Crafted line in the preview.** The preview chart shows what a craftable item cost to make on each day, and a Crafted tick box next to Fair hides the line.
- **Trades: filter by profession.** A profession list beside the search shows only the items that profession makes, in History and By Item, so you can compare the sell-through of your crafts on their own.
- **Smaller saved data.** Intraday prices and the offer book are stored in a compact form, which makes the saved file several megabytes smaller on a busy auction house.
- **Charts: fixed a bug where the Floor MA started late on the shorter timeframes.** It now also counts the days before the timeframe, so every timeframe shows the same values and the line starts at the left edge.

## 1.3.7 – 2026-11-26
- **Charts: prices of all scanners through the day.** With the Midas Companion app the 1W and 1D charts show what every scanner saw during the day, and a single outlier that was gone by the next scan no longer shows in the line.
- **Charts: Crafted over time.** The mint Crafted line shows what the item cost to make on each day (on 1D at each scan) from the material prices of that moment, and a Crafted tick box in the Charts tab hides it.
- **Crafting: recipe payoff.** A recipe item's tooltip, the new Payoff column of Top crafts and the footer of a recipe you do not know yet show how many crafts it takes until their profit pays for the recipe.
- **Charts: fixed bugs where the 1W chart showed the quantity of an earlier scan without its bar and broke the line at scans a few minutes apart.** Every scan now has its own volume bar beside its neighbors, and the line runs through.

## 1.3.6 – 2026-11-25
- **Crafting: table view with your own make or buy.** A Tree | Table switch shows the chain as rows with make, buy, saving and profit side by side and a total under the last step, and lets you choose make or buy for each material.
- **Crafting: totals for several items.** A number box at the table under the tree shows every value for that many items and warns when your last full scan lists too few materials.
- **Crafting: pick the columns of Top crafts.** The new Columns button adds profit with bought or made materials, margin and making saves, and a click on a column header sorts the list by it.
- **Crafting: zoom and drag the tree.** The mouse wheel zooms the tree, dragging moves it, and − / + / Fit sit in the corner of the field.
- **Crafting: known recipes.** A red card marks a step none of your characters knows, the new Buy unknown tick box only counts a material as made when one of them knows its recipe, and Known recipes moved to the top bar.
- **Crafting: fixed bugs where the side column's scroll bar could not be dragged and a profession name overlapped the saving on a card.** The bar now follows the mouse, and the name is cut where the saving starts.

## 1.3.5 – 2026-11-23
- **WoW Forever: Black Market prices are a cap, not the price.** Materials the Black Market sells above their auction house price now count at the auction house price in crafting, Top Picks and Net Worth.
- **Neutral auction houses: scans stay apart.** A scan at Booty Bay, Gadgetzan or Everlook no longer ends up in your faction's prices.
- **Crafting: Known recipes filter.** A tick box under Top crafts shows only what one of your characters can make, the profession list follows it.

## 1.3.4 – 2026-11-23
- **WoW Forever: RP-PvP and PvP prices kept apart.** Fixed a bug where server prices of RP-PvP and PvP auction houses got mixed; prices loaded from the mixed data are cleaned once at login.
- **Net Worth: reagent bag counts.** Items in the reagent bag are now part of your holdings and the sell helper.
- **Net Worth: fixed items counting twice after they left a character.** The last tradeable item mailed, auctioned, banked or sold from the bags no longer stays on that character.
- **Crafting: cooldown recipes no longer price materials.** A material made by a transmute or another recipe with a cooldown now counts at its auction house price.

## 1.3.3 – 2026-11-21
- **WoW Forever: history back after the realm hotfix.** Since the hotfix of 20 November the game no longer tells addons the realm, so Midas filed new scans, net worth and trades under an empty realm and your history looked gone. Midas now keeps the realm of every character itself and moves what it stored since the hotfix back at login.
- **Datalink on WoW Forever works again.** Scans shared since the hotfix carried no realm and were refused by midasmarket.app; they now carry realm and ruleset again, and server prices load for the right market.
- **Settings: text size.** A new slider in the Settings tab makes all Midas text larger or smaller, from 90 to 130%.

## 1.3.2 – 2026-11-19
- **Net Worth: fixed a bug where returned auctions count twice.** Items of an expired or cancelled auction no longer count as auction once they are back in your mailbox or bags.

## 1.3.1 – 2026-11-18
- **Forever: one scan for your other addons.** After a full scan Midas now also reads the price list of the auction house, so addons that keep prices from it get that scan too.
- **Datalink: price scans shared.** With sharing on and the Midas Companion app 1.3.1, every complete price scan between full scans now goes to midasmarket.app as well, so its prices stay current.
- **Watchlist: search results follow the column sort.** Fixed a bug where the items a search offers to add ignored the column you sorted by.

## 1.3.0 – 2026-11-18
- **Datalink built in.** Sharing your scans with midasmarket.app and loading its server prices now work with Midas alone, so the Midas_Uplink folder can be deleted once the Midas Companion app is updated to 1.3.0.
- **Datalink in Settings.** The Settings tab now shows whether the Midas Companion app is found, switches sharing on and off and tells which server prices are loaded.
- **Datalink: item data.** Shared scans now also carry the basic data of their items (icon, type, level), so midasmarket.app can show items it does not know yet.
- **Crafting: enchants.** Materials now also list the enchants that use them in the Crafting tab and the item tooltip, with what their materials cost.
- **Crafting: side column scrolls.** The side column of the Crafting tab now scrolls with the mouse wheel, so long material and recipe lists are no longer cut off.
- **Charts: 1D timeframe.** The big charts can now show the last 24 hours, with every scan of that day.
- **Forever: scans of other addons count.** A full scan or a scan of all prices that another addon runs at the auction house is now stored like a Midas scan.
- **Forever: price scan keeps running.** A price scan no longer stops when another addon scans the whole auction house at the same time.
- **Forever: Auctionator import on the same day.** Fixed a bug where prices from an Auctionator scan were only imported on the following day.

## 1.2.28 – 2026-11-16
- **Chinese and Korean clients: no more boxes on the item page buttons.** The arrows on the Chart, Tree, Book and Trades buttons and a few other signs the game's font cannot show are now drawn as plain characters.

## 1.2.27 – 2026-11-16
- **Chinese and Korean item names.** On Chinese and Korean game clients Midas now uses the game's own font, so item and character names no longer show as boxes.

## 1.2.26 – 2026-11-15
- **Forever: price scan without cooldown.** When the full scan is slow or on cooldown, Midas now scans the prices of the whole auction house instead of only your own items.
- **All characters count together, with or without Auctionator.** Fixed a bug where characters with Auctionator switched on and characters without it ended up in separate net worth and price data - Midas now names the realm itself and moves the earlier history over at login.
- **Net worth: "not counted" instead of graveyard.** Outside Hardcore realms, characters taken out of the total are now listed as "not counted" and stay out until you count them again - the new "Hardcore characters" checkbox in Settings brings the graveyard back for hardcore play on other realms.
- **Midas lines on clicked item links.** The item window that opens when you click an item link in chat now shows the Midas lines too.
- **Coin icons in item tooltips.** The new "Coin icons" setting shows tooltip prices with the game's gold, silver and copper icons instead of g, s and c.
- **Faster price charts.** Charts of items with a long price history draw much faster, in the window and under the item tooltip.
- **Merchants no longer refresh the market analysis.** Fixed a bug where every visit to a merchant and every purchase there made Midas recalculate its whole market analysis.
- **Quick scan: other items stay listed.** Fixed a bug where items a quick scan had not looked at could show as "Not listed" until the next full scan.
- **Gold spent to zero.** Fixed a bug where a character that spent or mailed away all of its gold kept its old balance in net worth.
- **Sync checks current prices.** Shared prices with a current price or time out of range are no longer taken over, and turning sharing off drops the messages still waiting to be sent.

## 1.2.25 – 2026-11-12
- **Net worth: auctions counted once.** Fixed a bug where your auctions could count twice toward net worth after a visit to the auction house until that character opened its mailbox.
- **Lighter item tooltips.** Fixed a bug where hovering an item could drop the frame rate - the Midas lines and the price chart under the tooltip now take far less work while it stays open, and the chart waits until the pointer rests on an item.
- **Less work in the background.** The market analysis no longer rebuilds after every sync message while the Midas window is closed.
- **/midas perf.** Measures for 15 seconds how often Midas rebuilds tooltips, charts and its market analysis and prints the numbers to chat.

## 1.2.24 – 2026-11-11
- **Start page ready at the auction house.** Fixed a bug where the start page said "analyzing market data..." for a second or two the first time it opened - its picks are now there right away.
- **Start page loading animations.** Until its numbers are ready, every start page card shows an animated stand-in in its own shape and then fades into them.

## 1.2.23 – 2026-11-10
- **Forever: quick scan of your items.** When the full scan is slow or on cooldown, Midas scans your auctions, alerts, watchlist and stock on its own and adds today's prices to the charts.
- **The window opens on the first click.** Fixed a bug where the first click on the minimap coin or /midas after logging in did not open the window - it now opens right away.

## 1.2.22 – 2026-11-09
- **Full item tooltips on the start page.** Fixed a bug where hovering an item on the start page showed only the plain game tooltip - it now carries the Midas price lines and the price chart.
- **Neutral auction houses kept apart.** Fixed a bug where a scan or search at the Booty Bay, Gadgetzan or Everlook auction house mixed its higher prices into your own market - they are now stored separately and never shown, shared or used for Fair prices.

## 1.2.21 – 2026-11-08
- **Current prices between scans.** Fixed a bug where Midas kept showing the price of its last full scan after an AH search or Auctionator had already shown a newer one - every price the auction house shows you now becomes the item's current price right away.
- **Forever: characters sharing a first name.** Fixed a bug where two characters with the same first name shared one entry - every character is now kept under its full name.
- **Delete net worth days.** Click a day in the Net Worth chart and Delete removes that day, or that day and every day before it.

## 1.2.20 – 2026-11-07
- **A new start page.** The Start tab shows your net worth with what moved it this week, what your trading earned, your watchlist as a tinted grid of what is cheap and what you own that is ready to sell, and your next moves – fresh price alerts, undercut listings and sell and buy ideas ranked by the gold they move – and a switch next to the tabs brings back the classic start page.
- **Crafting tab (beta).** Every recipe of your game version is drawn as a tech tree in its own scrollable field, the item on the right and its materials down to the raw goods on the left, every step with its total and unit price now and at Fair, what making it saves over buying it, the profit after the AH cut, what an item is used in and what gear disenchants into, and the "Enable crafting" switch in the tab or in Settings turns all of crafting off.
- **Crafted price in Charts.** The Charts tab shows what an item costs to make next to Current and Fair and as a dashed Crafted line in the chart, and hovering the value shows a small preview of its craft tree.
- **Craft cost in item tooltips.** Item tooltips show what an item costs to make now and at Fair with its profit, what gear disenchants into and how many recipes use a material, and Settings > Craft lines turns them off.
- **Every item links to its pages.** Right-click any item in Midas for its chart, craft tree, offer book, your trades and your stock or to watch it, and chips next to an item's name open them in one click.
- **Back to where you came from.** After a jump to another tab, a Back pill in the window header returns to the page you left, as you left it.
- **Smoother chart lines.** Chart lines are drawn with soft anti-aliased edges, so slopes no longer show pixel steps.
- **Forever scans wait for a slow server.** Fixed a bug where a full scan on WoW Forever gave up after 90 seconds with "no snapshot from the server", mostly in the evening - Midas now waits up to five minutes, asks again on its own and still stores a snapshot that arrives late.
- **Minimap coin in button collectors.** Fixed a bug where the minimap coin showed as a plain white circle in Leatrix Plus's combined addon buttons and similar minimap button bags.
- **Offer book at the AH: item tooltip on hover.** Fixed a bug where hovering the title of the offer book docked to the auction house showed no item tooltip.
- **Settings fit the smallest window.** Fixed a bug where the sync status and the live log ran out of the Settings tab at the default window size - the left column now scrolls.
- **Charts header fits.** Fixed a bug where your trade record in the Charts header ran into the item's category line in a narrow window.

## 1.2.19 – 2026-11-05
- **Mailed gold is no longer postage.** Fixed a bug where gold you sent by mail was booked as Postage in the Ledger - it now counts as a transfer to your alt or as gold to another player, and the days already recorded are corrected once.
- **Ledger diagram easier to read.** Sources and destinations sit under GOLD IN, GOODS IN, GOLD OUT and GOODS OUT headings, and every label shows its amount on the same line in its band's color.
- **Live sync log.** The Settings tab keeps a scrollable log of the last 300 sync events, tagged PUSH, PULL, WARN and INFO, and lists the Midas users online with the version they run.
- **No more Forever beta popup.** WoW Forever is live, so the one-time note about the beta losing saved addon data no longer appears.

## 1.2.18 – 2026-11-03
- **Gold timer.** Right-click the minimap coin for a small stopwatch that counts gold and loot value from that moment on and shows, per hour, what each source brought in, what you spent and the net.
- **Scan moved to Shift + right-click.** The minimap coin's right-click now opens the gold timer, so "Scan now" sits on Shift + right-click.

## 1.2.17 – 2026-10-26
- **Ledger tab (beta).** A new tab records every gold and item flow - loot, quests, sales and purchases, repairs, flights, training, AH fees, crafting and consumption - and shows where your wealth comes from and where it goes as one Sankey diagram, account-wide or per character.

## 1.2.16 – 2026-10-22
- **Click shortcuts start switched off.** New installs begin with the Alt/Shift item shortcuts off - the "Alt/Shift shortcuts" checkbox in Settings or "/midas keys" turns them on, and existing setups keep their setting.
- **Price card dates its low.** The Alt-click price card in chat now posts the 60-day low together with the day it was seen.

## 1.2.15 – 2026-10-19
- **Sells per day tells the truth.** Fixed a bug where "Sells ~N/day" divided by the days between your first and last sale - one busy day no longer reads as dozens of sales a day, the rate now spreads over the whole 60-day window.
- **Charts end at the current price.** Fixed a bug where the newest point and its gold label showed the day's lowest scan instead of the current price - and Fair lines, above-only alert limits and flat or one-day prices now always sit on an honest scale with labels that no longer overlap.
- **One color rule for "vs Fair".** Fixed a bug where the item card and the item tooltip colored the gap to Fair the opposite way to the tables - green now means below Fair and red above Fair everywhere.
- **Offer book: fresh undercuts counted right.** Fixed a bug where a 1c undercut posted after the scan took over the competitor's row - your new units now extend the supply and every running total below them.
- **Net worth adds up.** Fixed a bug where items were filed under "Other" while the item cache was still loading - and the headline, the character percentages and the what-moved list, now including items bought and used up in the window, all add up to the same total.
- **Trades: realized margin per item.** The By Item table now shows what the units you sold actually earned after the AH cut and their buy price, so a fresh restock no longer makes a good flip look like a loss in Net.
- **Trades tab: one window for every number.** Sold, returned, net, average buy and the header totals now cover the same days, trades are dated by the day their mail arrived and judged against that day's Fair, and duplicate mails, outbid refunds and own-use vendor buys no longer skew the ledger.
- **Fresher, fairer numbers.** Item cards now follow every scan instead of keeping their first numbers, items missing from the newest scan say "not listed" instead of showing stale signals, and a cheap listing that was gone by the day's last scan no longer drags Fair down.
- **Trade window counts too.** Sales and purchases through the player trade window now land in the trade ledger as Trade sell / Trade buy - the gold is split over several items by Fair, swaps and gifts are listed without a price, and trades with your own characters stay out as transfers.
- **Sync: no lost messages.** Fixed a bug where some sync requests and replies to other Midas users were never sent - shared scans and backfills now always go out.

## 1.2.14 – 2026-10-16
- **Fair price: recency is yours to tune.** A new Settings slider sets the half-life of the market base behind Fair (2-14 days, default 7), with a live example graph right below - short chases the latest days, long smooths over the whole two-week window.
- **Net worth: no more dip while auction mail waits.** Fixed a bug where ended auctions vanished from the total until the mailbox was emptied - their value now bridges into the unread mail, gold attached to mails counts too, and collected mail no longer double-counts against the stale auction list.
- **Alerts: off-scale limits say so.** Fixed a bug where a price-alert line far outside the chart silently did not appear - the chart now labels it "off scale" at the edge, and money inputs like "7s50" parse as 7s 50c instead of dropping the trailing number.
- **Tooltip chart: no more crosshair.** The small price chart in the item tooltip no longer reacts to the mouse - it is a picture, not a second chart.
- **The window remembers its place - and meets you at the AH.** It reopens where you left it (position and size), a new Settings toggle opens it together with the auction house, and a coin button next to "Midas Scan" opens it on demand.

## 1.2.13 – 2026-10-13
- **Trades tab: smooth scrolling.** Fixed a bug where every scroll step in the History and By-Item lists re-built and re-sorted the whole trade log, which grew laggy with a large history - scrolling now only redraws the visible rows.
- **Net worth: movers rank by true profit.** Fixed a bug where buying a stack listed it as a top gainer at its full value - the gainers/losers, the what-moved list and its TOTAL column now count the gold you actually paid and earned into each item's total, so an at-market buy nets out to ~0 and the hover shows a Total P/L line.
- **Onboarding milestones.** New installs now get six short tip cards at the right moments - a welcome at first login, then on your 1st, 3rd, 10th, 25th and 50th scan day pointing at the watchlist, auto-scan, price alerts, the offer book and the trade ledger - each with a Show-me jump, each shown exactly once.
- **The P/L shows its math.** Hovering a net-worth mover now itemizes the window - start value, bought x avg, sold net, consumed, held today - down to Total and a trading-only P/L, the holding view's header carries the same consumed count and total, and grey dots in the holding chart mark the days units were used up rather than sold.
- **Classic Anniversary (TBC) supported.** Midas now loads on the TBC anniversary client (2.5.6) - scanner, watchlist, offer book and trade ledger all run on the classic auction house API it already speaks.

## 1.2.12 – 2026-10-12
- **Easier to read.** The grey secondary text steps up in brightness across the whole window and the Midas tooltip lines, so labels and helper text no longer sink into the background.
- **Price alerts: start-page card and a Watchlist view.** The movers card lists this realm's active below/above alerts, and the Watchlist tab's new "price alerts" toggle opens the full list with CURRENT prices - a price turns green or gold once its limit is hit, and a click opens the chart.
- **Offer book: fresh asks join the running total.** Fixed a bug where the TOTAL column fell back to the scanned units right below a YOUR-ASK line, so the numbers no longer read straight down after posting - your clusters now count into every row beneath them, bars and buy-through hovers included.
- **Offer book: the YOUR-ASK label steps aside.** The label of a freshly posted ask now sits beside its quantity bar - left or right, wherever there is room - instead of printing across it.
- **Version in the footer.** The main window's footer shows the running Midas version on the far left.

## 1.2.11 – 2026-10-09
- **Midas Discord.** Questions, bug reports and feature ideas now have a home at https://discord.gg/CfZgeyxAn5 - linked in the window footer, the Help tab, the get-started tour and "/midas discord" (click to copy).

## 1.2.10 – 2026-10-08
- **Settings checkboxes stick again.** Fixed a bug where turning a checkbox back ON (offer book, alert lines, sell helper, starter watchlist, Alt/Shift shortcuts) silently kept the feature off and the box unticked itself a moment later.
- **"/midas keys" switches the shortcuts back on.** Rebinding a click shortcut now also re-enables the master toggle, so a fresh key never sits dead behind an off switch.

## 1.2.9 – 2026-10-08
- **Configurable click shortcuts.** The alt-click (post the price card to chat) and shift-click (AH search / open the chart) shortcuts now have an on/off checkbox in Settings, and "/midas keys" rebinds each one to ALT, CTRL or SHIFT.
- **Charts: outlier trades no longer crush the scale.** Fixed a bug where a single buy or sale far outside the current price range squashed the whole price line flat and piled the edge labels into each other - such a trade now stays off the scale and skips its dot, while the day's hover read-out keeps the numbers.
- **Sell helper: updates after each scan, item tooltip on hover.** The bar re-ranks your bags the moment a scan is stored, and hovering an icon now shows the item's in-game tooltip with the Midas lines (it used to show nothing).

## 1.2.8 – 2026-10-06
- **Watchlist groups.** Create named sections with the "+ group" button and drag rows in - onto a header, one of its items, or the group chips above the table (they take drops even from a search). Chips filter the list on a click, "collapse all" folds every section, headers fold on click, right-click renames, shift-click deletes - and the column sort survives reloads and keeps working inside each group.
- **Browse the whole archive.** The Watchlist tab's new all-items view lists every item with scan data - sortable, searchable, right-click to watch - and the MARKET TODAY card on the start page opens it directly.
- **Sell helper at the AH.** The sell tab docks a bar of your bag items, best sale first (% over fair): click one and it lands in the sell slot - with a replacing AH addon (aux, Auctionator, TSM) it lands on your cursor instead, ready to drop on their post slot - and the next candidates slide up as you list.
- **Offer book upgrades.** Your own buyouts thin the ladder live instead of waiting for the next scan, the docked book fills its whole height (up to 20 price rows), both AH docks carry a close button (the Settings checkboxes still turn them off for good), and a YOUR-ASK bar posted after the scan now extends the ladder and its scale instead of growing into the other sellers' supply.
- **Realm renames: your history can follow.** "/midas realms" lists every stored market and "/midas realmmerge <old name>" moves its price archive, trades, net worth and alerts under the current realm - a login note points there, and the merge works even after new scans.
- **Trades and chart: average sale is per unit.** Fixed a bug where the avg-sell figure divided by sold auctions instead of units, so stack items showed stack prices next to the per-unit buy, Current and Fair figures.
- **Charts: name store healed.** Fixed two bugs in the names remembered from scans: items scanned before the client knew their name showed as blank, unsearchable rows, and weapon or armor names kept their random suffix, doubling it on chart titles - both heal at login.
- **Forever: failed scans retry immediately.** The 15-minute scan cooldown now starts only when the server actually delivers a snapshot, and an empty or unreadable snapshot says so in chat instead of failing silently.

## 1.2.7 – 2026-10-05
- **Get-started guide.** A six-step tour of the Midas workflow - scan, watchlist, fair price, offer book, alerts, your trades - sits behind a Settings button, and fresh installs open with it.
- **Starter watchlist.** New installs begin with a curated set of ~80 items that trade well on most realms; the Settings checkbox adds or removes the set at any time without touching your own picks.
- **Price alerts.** Any item can carry a below and/or above limit (Charts tab): when a scanned or synced price reaches it, Midas rings the raid-warning bell and posts a chat line; "/midas alerts" lists them.
- **Charts: alert lines.** An item's below/above price alerts draw as dashed limit lines in its big chart - below in green, above in gold; a Settings checkbox turns the lines off.
- **Trades: holdings change in the summary.** The 60-day band now shows HOLDINGS (the value change of everything you still hold) and TOTAL (realized + holdings) next to NET P/L.
- **Trades: own consumption shown.** A small consumed line under BOUGHT prices the bought units that were neither resold nor are still in stock (equips put on, mats used up).
- **Offer book: asks posted after the scan show their size.** Fixed a bug where a YOUR-ASK price missing from the newest scan drew only a hairline without its quantity bar.
- **Charts: longer history list.** The recently-viewed list keeps 30 items; the mouse wheel scrolls entries beyond the visible rows.
- **Charts: search covers the whole archive.** Item names are remembered from your scans, so the search finds every scanned item - not only those the game client has cached - and a bare item id jumps straight to it.
- **Net-worth hover: readable quantity change.** Fixed a bug where the top-gainers/losers tooltip showed a box glyph instead of the arrow between the held-unit counts.
- **Movers and trades band: junk reference prices contained.** Fixed a bug where an item with a junk price history could blow the market/quantity split up by thousands of gold.

## 1.2.6 – 2026-09-30
- **Intraday in the 1W charts.** On the 1W range the net-worth chart and the item price charts show each scan of the last 8 days as its own point, with the time of day on hover.
- **Price chart in the item tooltip.** Hovering an item docks a mini price-history chart to the tooltip; Settings picks its timeframe (1W / 1M / 3M / All) or turns it Off.
- **Offer book at the auction house.** Picking a browse result or dropping an item into the sell slot docks that item's supply ladder to the AH window; a Settings checkbox turns it off.
- **What's-new notes stack into one window.** Several unseen notes now show as pages of a single window ("2 / 3") instead of popping up one after another.
- **Chart header is a live item link.** Hovering the icon or name shows the in-game item tooltip, shift-click runs the AH search and alt-click posts the stats to chat.
- **Split view follows the item switch.** Fixed a bug where picking another item from the chart list kept the offer-book column on the previous item.
- **Split view: no more overlapping labels.** Fixed a bug where the narrow offer-book column packed rows so tight that marker texts, the YOUR-ASK label and the quantile tags ran into each other.
- **Offer book: your asks marked in place.** A price row containing your units splits its supply bar into the others' share and yours, with the YOUR ASK line and count in the same row instead of a separate marker row.
- **Open views refresh on new data.** The active tab and any open drill-down (offer book, why-view, Net Worth views) update right after a scan finishes or the auction, mail or bank cache changes.
- **Fair maths in the tooltip.** The market-numbers hover in the Charts tab now spells out the Fair formula (trimmed base, odds curve, lift caps).

## 1.2.5 – 2026-09-27
- **Forever Hot Fix: two-part character names no longer fork.** Fixed a bug where duplicates created by the recent beta client change are merged back on login.

## 1.2.4 – 2026-09-25
- **Alt-click price card trimmed.** The chat line now posts current price, fair (± vs fair), 7-day floor and the all-time low.
- **Split view: chart + offer book.** The chart header's new "offer book | split" control shows the price chart on the left and a reduced offer book (the supply ladder) on the right.
- **Item icon in the Charts header.** The chart title and the offer-book title now show the item's icon.
- **Young charts stay compact.** With only a few scan days a chart now starts at the left edge with sensibly sized, sensibly spaced bars instead of stretching them across the full width.
- **Home sparkline contained.** On a very short history its background columns no longer spill outside the net-worth card.

## 1.2.3 – 2026-09-24
- **Offer book.** The Charts tab's new "offer book" link lists every price an item is listed at in your newest scan, with units, auctions and cumulative supply; the item tooltip shows how much is listed within 10 % of the cheapest price.
- **API:** `MidasAPI.GetDepth` and `GetDepthSnapshot` return the offer book to other addons.
- **Preview timeframe (Settings).** The small preview charts - the hover cards on Home, Opportunities, Watchlist and Trades, and the start page's net-worth sparkline - now have their own 1W / 1M / 3M / All switch, independent of the big charts.

## 1.2.2 – 2026-09-23
- **Net worth: large commodity auctions valued correctly (Forever).** Bulk auctions now count at their full value.
- **Trades: multi-stack purchases counted in full.** Buys and returns delivered as several stacks in one mail now log the whole quantity.

## 1.2.1 – 2026-09-20
- **Net worth counts one auction house at a time.** On a realm where you play both
  factions, every character on the account used to be added up and valued with the
  faction you happened to be logged in on. Now each character counts only in its own
  realm + faction, and the daily net-worth history is kept per realm + faction as well
  (your existing history stays with the faction that recorded it). Characters from
  older versions are assigned the first time they log in.
- **Forever popup:** now also points to the community workaround ForeverSVFix for the
  beta's saved-data bug (shown once more to everyone who already saw the popup).

## 1.2.0 – 2026-09-18
- **WoW Forever support (beta):** one Midas for both game versions - Classic Era 1.15.9 and
  the WoW Forever beta 1.60.1 (modern client). Midas detects the client's auction house by
  itself: on Forever the full scan uses the modern snapshot scan (commodities included, the
  server allows one every ~15 minutes), your own auctions, mails, vendor prices, bank tabs,
  shift-click search and the Scan button all work on the new AH. Era is unchanged. On Forever
  the cross-guild (nearby) sync is not available - the client blocks say/yell addon messages -
  so sync runs over guild and group; Midas switches the nearby layer off on its own.
  Known beta issue: the Forever beta sometimes fails to load saved addon data at login
  (a Blizzard bug that affects every addon) - a one-time popup on Forever explains it, and it
  comes back whenever that happens.
- **Trades: deposits no longer count as sales.** A sale mail also refunds the listing deposit;
  Midas used to book that refund as proceeds, which inflated sale prices and net profit by the
  deposits. Newly collected mails now record the real sale price.
- **Net-Worth polish - one consistent tab:** the hero header no longer overlaps (headline and
  decomposition are two compact lines next to TOP GAINERS / TOP LOSERS, whose headers now name
  their reference day, and the third mover row is clickable again); **every change column on
  the tab reads the same reference day** - class list, character list, the hover tooltips and
  all drill-downs, with the date right in the headers. The drill-downs pull their weight now:
  the **character view** gets a "MKT Δ" column (how the market moved under that character's
  holdings) plus its own change-since line, the **class view's** top items get a change column
  (and up to 24 rows on tall windows), the **day view** gets hover tooltips, an elastic
  character list and a **"What moved since?"** button that opens the item breakdown attributed
  against exactly that day, the **holding view** shows the item's market/trades effect over
  the window and labels what its quantity means, and the **movers rows** show the full
  quantity/market/trades split on hover. One delta format everywhere - tiny changes show a
  dash instead of "+0.0g" - the chart legend no longer collides with the total line, and the
  holding chart's Fair line stays inside its price zone and the selected timeframe (it used
  to draw out of the canvas on trimmed windows). The holding view's quantity now always
  counts account-wide INCLUDING your own auctions (matching the chart's snapshots - entering
  via a class list used to show only that class's share), with the character's own share
  named when you came from a character.
- **Alt-click price card:** answer a "price check?" with one click. **Alt-click any item** -
  a link someone posted in chat, an item in your bags, or any row inside Midas - and its
  price card goes straight into chat: current price, fair (± vs fair), median, 7-day floor,
  all-time high and sell speed, ending in "- by Midas Addon". The line is sent to your
  last-used chat channel (a whisper answers the same person) and always fits the chat
  limit. Shift keeps all its meanings; an item without data prints a local hint instead of
  posting an empty card.

## 1.1.0 – 2026-09-14
A design-review release: *"perfection is achieved when there is nothing left to take away."*

- **New Settings tab** (the Sync tab, rededicated – still 7 tabs): every option in one place.
  **General:** the item tooltip is finally configurable – **Full / Reduced / Off**, with a live
  preview showing exactly what each style produces; the **minimap button** can be hidden;
  **auto-scan on AH open** got its checkbox; plus the default chart timeframe. **Community
  sync** keeps its controls, a compact status and the live log – and the cross-guild (nearby)
  switch finally explains what it does.
- **Chart timeframe:** a **1W / 1M / 3M / All** switch on the Charts tab and the Net Worth
  chart zooms every big chart (drill-downs follow); the small preview cards keep showing the
  full history.
- **Net-worth attribution - "what moved it":** the Net Worth tab now answers WHY the number
  changed, all over the same timeframe switch. The hero line decomposes the change into
  **market** (prices moving under what you hold), **quantity** (what you gained or consumed),
  **gold** and an honest rest; **TOP GAINERS / TOP LOSERS** sit right in the header, one click
  from each item's holding history; the asset-class and character lists show their change over
  the same window; and a new account-wide **"what moved?"** drill-down lists every item's
  quantity and market effect plus its realized trading (sold - bought) with a +/- impact bar -
  down to an "everything else" line that ties the sum back to the actual total. Built purely
  from the daily snapshots, the price archive and your trade mail - nothing new is recorded.
- **The Start page now truly focuses the watchlist:** Today's Picks and Top Opportunities are
  merged into one compact **MARKET TODAY** card (best buys under Fair from both signals,
  deduplicated; best sells above), and the **watchlist gets a full-width row of its own** with
  Current / Fair / vs-Fair columns that grows with the window.
- **Safer slash commands:** `/midas help` lists everything, and a typo now prints the list
  instead of silently toggling the window. The destructive `/midas trim`, the log-polluting
  `/midas tradetest` and the debug `/midas commtest` + "Probe transport" button are **gone**.
- **Privacy, said out loud:** a one-time login note explains that sync shares scan data with
  guildmates & nearby Midas users (invisible to other players) and where to turn it off.
- **Consistency polish:** the item tooltip stays vanilla *inside* the Midas window (no more
  triple display on hover); the chart toggles only show where a chart can react (gone on
  Trades → History); every tab opens in its base view after a tab switch; the History columns
  got the explaining hover tooltips the other tables already had; "VS MED" is now "VS FAIR";
  the Help tab scrolls at the minimum window size; the Biggest-Movers rows no longer pretend
  to be clickable; the Fair/score method texts come from one shared source; and the net-worth
  drill-down notes now name **your** real first recording day instead of a hardcoded date.
  On the Net Worth tab itself: the chart toggles appear only where a chart reads them (the
  holding drill-down), the character column shows one thing (the change - share moved into
  the hover tooltip), sold-out items still open their holding history, big windows now grow
  the character list instead of inflating the chart to 600px, and the separator line no
  longer cuts through the hero and chart.

## 1.0.12 – 2026-09-01
- **The Midas gold theme:** the whole UI now carries the theme the addon is named for –
  everything Midas touches turns to gold. Warm, dark treasury backgrounds, gold hairlines and
  window edges, a gold wordmark, and above all: **every price and value line in the charts is now
  drawn in gold** (as the net-worth chart already was). Secondary statistics moved to a cool blue
  as the counterweight (Floor MA, trimmed no-demand days), so gold always means "the market /
  your gold" – while buy-green, sell-red and Fair-purple keep their meaning untouched.

- **New Start dashboard, leaner tab bar:** Midas now greets you with a **Start page** – your net
  worth with daily/7-day change and a sparkline of the daily snapshots, your **watchlist front and
  center** (BUY LOW / SELL HIGH vs Fair), today's picks, the top opportunities of your whole
  archive, the biggest character movers since the last snapshot and your trading highlights
  (best sale ever, best bargain of the last 60 days, latest trades). Every card jumps to its tab
  and any item can be watched with a right-click. The **Top Picks and Opportunities tabs are
  gone** – their content lives on the Start page in condensed form, and the full ranked table
  survives as the **Watchlist**, which is where the focus belongs.

- **Public API for other addons:** the new global **`MidasAPI`** lets any addon read Midas'
  numbers – `GetFairPrice`, `GetCurrentPrice` and `GetQuickSellPrice` plug straight into
  **TSM** as external price sources (item links accepted), plus sell odds at any asking price,
  the opportunity score, full daily price history, your own trade stats, net worth totals and
  scan/analysis/import callbacks. Other addons can also feed their price history INTO Midas
  via `MidasAPI.RegisterImportSource`. `/midas api` shows the status; docs at the top of
  `API.lua` and in the README.

## 1.0.11 – 2026-08-14
- **Graveyard instead of delete (HC deaths):** "Delete character" is gone - a fallen
  character is now **moved to the graveyard**: it stops counting toward the account total and
  rests in its own **graveyard sum** under the character list (click it to flip the list to the
  fallen). Nothing is deleted - items stay browsable, restoring is one click, and logging in on
  the character revives it automatically. A simple yes/no replaces the typed-DELETE confirm.

- **Charts tab header shows the item's story at a glance:** a big colored **BUY / SELL /
  NEUTRAL signal** (distance to Fair + sell odds) leads the eye, followed by one calm market
  line (Current, Fair with odds, Quick-sell, sell speed) and a dimmed personal line with your
  realized record (sold/returned, sell-through rating, avg sell, **avg buy**, net) that only
  appears when the item has trade history.

- **New Help tab & header tooltips:** a plain-language page explains how **Fair** and the
  **sell odds** are computed - with a worked example and two illustrative charts - plus a
  one-line glossary of every figure. The Charts header explains itself on hover (tooltips
  follow the cursor), and a **"why these numbers?"** view rebuilds both explanations from the
  item's OWN data: its real scan days with the trimmed ones marked, and its own odds curve
  with Fair and the current price on it.

## 1.0.10 – 2026-08-09
- **Import from other AH addons:** at login Midas now merges price history from **Auctionator**
  (up to 21 days) and **aux** into its archive — a fresh install starts with populated Top
  Picks/Opportunities instead of an empty window, and if you scan with those addons instead of
  Midas you stay current automatically. Runs in the background (no freezes), never overwrites
  your own scans; the Sync tab shows the last import and `/midas import` forces a re-check.

- **Buy/sell dots no longer vanish from charts:** the trade log now keeps a full 75 days —
  it was capped at 3,000 entries, so a busy trader's buys rolled out after ~2 weeks (also
  starving Avg Buy and sell-through of history). "Auction won" mails whose price invoice
  hadn't loaded yet are re-checked shortly after instead of being lost when looted quickly.

- **Weekday chart mode removed:** the Monday-Sunday overlay never earned its place next to
  the full time axis. Charts always show the complete history now; the All Time/Weekday
  switch is gone and the toggle row moved up accordingly.

## 1.0.9 – 2026-08-04
- **Net Worth day drill-down:** click a day in the history chart for that day's full snapshot —
  asset-class and per-character split, each with its change to now.
- **Class drill-down:** click an asset class for its value history chart, its per-character
  split and its top items.
- **One consistent drill-down chain:** every row is clickable — character > asset allocation
  (filter chips) > items > one item's holding history. "< back" retraces your exact path;
  Shift-click always opens the market chart.
- **Item holding view:** one dual-scale chart — market price (left scale) and your holding's
  value (right scale), with per-day quantity bars and your buy/sell dots. The Floor MA / Fair /
  My trades toggles work here too.
- **Net-Worth sub-charts fixed:** account/character/class history now draws on a real time
  axis — no more fragmented lines; missing days show as dashed gaps.
- **Resizable window:** drag the grip in the bottom-right corner — width and height move
  independently; the size is remembered.
- **Adaptive layout:** a bigger window shows more — every list gains visible rows, charts and
  detail cards grow into the extra room.
- **Chart polish:** trade dots always sit at their realized price (the scale stretches to
  include them), trades on unscanned days get hover read-outs, dots scale with the traded
  amount, the toggle bar hides where it does nothing, and every button has an explanatory
  tooltip.

## 1.0.8 – 2026-08-04
- **Fix: Top Picks / Opportunities no longer refresh endlessly at the AH.** Community-sync merges
  arrive continuously there, and every batch used to throw the analysis away and abort the
  background rebuild — under steady traffic it never finished ("analyzing…" forever). The last
  finished result now **stays on screen** while a rebuild runs behind it, builds always run to
  completion, and rapid sync batches are caught up by a single deferred pass. Item-name refreshes
  are batched less aggressively too.
- **Vendor purchases are now logged as trades.** Buying at a merchant (e.g. Chronoboon Displacers
  for flipping) records a **"Vendor buy"** in the Trades history with its real cost — so Avg Buy and
  realized net no longer look rosier than they are. AH-won mails keep working as before.
- **Net Worth chart is now cumulative by asset class:** the total line stays, and under it each
  day's snapshot is stacked by class (same colors as the BY ASSET CLASS list, with a compact
  legend). Your existing history already contains the split, so it works retroactively.
- **The character view got the same chart** — that character's worth over time, with its own class
  stack (the per-character split records from this version on and fills in day by day).
- **Characters can be deleted from the stats** (HC deaths): in the character view, "Delete
  character…" asks you to literally type **DELETE** — like deleting a real WoW character. The cached
  bags/bank/mail/auctions are removed so it stops contributing; past daily snapshots are kept.
- **Your trades in the chart:** the big price chart can now show every one of **your own buys
  (green dots) and sells (red dots)** at their day and realized unit price — see at a glance where in
  the price range you actually traded. Toggle with the new **"My trades"** checkbox next to
  "Floor MA" (on by default; vendor buys included). A small **legend** (green = buys, red = sells)
  shows while dots are visible, and **hovering a day** adds a read-out per side with the
  **total quantity and volume-weighted average unit price** of that day's trades.
- **Chart hover read-outs reworked (no more overlaps):** every read-out box now sits at its own
  value's height, a two-pass relaxation enforces minimum spacing (overlap-free by construction,
  compressing when space is tight), and the whole stack moves to the side of the crosshair where
  it covers the curve the least — rising graph to the right, boxes go left, and vice versa. When
  the series sit too close together for that, the whole stack lifts **above the highest data
  point** instead, clear of every graph. As a final safeguard, every candidate layout is **scored
  by how much of the surrounding chart it would cover** (nearby points of all series inside a
  box count against it, spilling over the value labels is penalized) — the least-covering
  placement wins.
- **New "Fair" toggle** next to "My trades": show or hide the purple Fair line (including its
  hover read-outs and right-edge label); persisted, on by default.
- **TOC bumped to Interface 11509** (patch 1.15.9 is live).

## 1.0.7 – 2026-07-27
- **Hotfix: "script ran too long" when typing in the Watchlist search.** The find-&-add search
  computed the full price analysis for **every** archive item matching the query — thousands for a
  short query, in a single frame. It now collects matches cheaply, pre-ranks them by market supply
  and prices only the top few.
- **Per-item metrics are now memoized** (until the next scan/sync/mail changes the data), so the
  Trades tab, Net Worth and repeated searches no longer re-price the same items over and over —
  refreshes across the whole UI get snappier and stay far under the script-time budget.
- Trades rows now use the per-item odds refinement (same numbers as everywhere else).
- **Fair hugs the market tighter.** For items with a decent (but not stellar) sell record the odds
  lift used to pin Fair at the +20% ceiling — permanently ~1.2x the trimmed base and well above the
  moving average (visible e.g. on Large Brilliant Shard). The lift is now capped at **+10%**, and the
  headroom above your measured clearing prices **scales with how strong the sell record actually is**
  (a record at ~coin-flip odds pins Fair AT the level your sales cleared, not above it).
- **The Fair line in charts is now computed per day** (each day's own trimmed base and floor) instead
  of projecting today's lift back over the whole history — it follows the market level historically
  and no longer paints a constant offset above it.
- **Trades: new "Avg Buy" column** (By Item) — the average unit price YOU paid, from your buy mails;
  sortable, with a header tooltip. Compare against Avg Sell / Fair for your real margin.
- **Trades: Shift-click opens the big chart** — on a By-Item row or any transaction row of an
  expanded item (plain click still expands/collapses).
- **"Moving avg" renamed to "Floor MA"** (toggle, chart label, hover read-outs): it averages the
  **daily cheapest buyouts** — a floor statistic. That's also why Fair may legitimately sit slightly
  above it when your own sales prove buyers pay more than the floor.
- **Net Worth: click a character** to open a full per-item view of everything it owns (bags, bank
  and mail merged; active auctions tagged **AH**), valued like Net Worth and sorted by value — with
  each item's share of that character's wealth. Click an item there for its chart; Back returns.
- **Net Worth: vendor-item fantasy prices no longer count.** Items anyone can buy from an NPC in
  unlimited supply (learned vendor list) are only valued at their AH price when **your own sales
  prove it** — otherwise at the vendor sell price. A stack of vendor throwing knives listed by
  trolls at 2g apiece no longer fakes hundreds of gold of net worth; genuinely flippable
  limited-stock vendor items keep their market value.

## 1.0.6 – 2026-07-23
- **Fair price reworked: trimmed market value + real sell odds.** The base of Fair is now a
  recency-weighted average of the **cheapest daily prices over the last 14 days** that **ignores
  up-outlier days** – days when only overpriced stock was listed. Such asks sit in the AH without
  meeting demand and used to inflate the old averaged Fair (it sat above the moving average for
  ~3 out of 4 items). On top of that base, Midas checks your **real outcomes** – sales **and** expired
  auctions, each compared to the item's floor and split by market liquidity – and **lifts Fair by up
  to 20%** when your sales prove buyers pay more (aiming for **~50% odds** that one 48-hour auction
  sells), but **never beyond just above the prices your sales actually cleared at** (reality brake –
  no extrapolated fantasy premiums). Fair is never pushed below the market level. Seeded from your
  logged history, self-tunes as data grows.
- **Sell odds everywhere:** item tooltips and detail cards show the estimated chance that a listing
  sells at the current price, and Fair carries its own odds – so you can see *why* a price is what it
  is. If the odds stay low even at Fair, Midas says so – the item is oversupplied (or the market too
  thin) and **posting less beats pricing lower**.
- **"You paid" in the item tooltip:** your personal average buy price per unit (from your auction-buy
  mails), next to the market numbers.
- Methodology tooltips ("?" on detail cards, column headers) rewritten in plain language.
- Net Worth values items at the new Fair – totals shift to the honest market level.
- The Fair line in charts follows the trailing trimmed market base (drifts with the market level).

## 1.0.5 – 2026-07-23
- **Hotfix: "script ran too long".** On a large price archive (thousands of items) opening Midas
  could trip WoW's script-time watchdog — Top Picks and Opportunities computed metrics for *every*
  item in a single frame. That analysis now runs in the **background, a few hundred items per
  frame**, and is cached: the window opens instantly and briefly shows "analyzing market data…"
  on first use while the first pass finishes. Same items, same numbers. The last-scan-day is cached
  and a cheap pre-filter skips items that can't qualify, cutting the work further. (Surfaced by the
  tighter script budget in the **1.15.9** client.)

## 1.0.4 – 2026-07-14
- **New price method — "Fair price" replaces the median.** The median of daily lows lags the market and
  sits below what actually clears; Fair is a recency-weighted (7-day half-life) average of the daily lowest
  buyouts, nudged toward the real clearing price, and — once you have ≥3 of your own sales of an item —
  anchored 50% onto your realized sale prices. Used everywhere (Top Picks, Opportunities, tooltips, and
  Net Worth valuation).
- **Liquidity / sell-speed signal.** Every item now shows Fast / Steady / Slow / Illiquid (and ~N sold per
  day for items you trade), because the main reason auctions expire is over-supply, not price.
- **Quick-sell price** for when you want speed over margin (at/just below the current floor).
- **Transparent methodology:** hover the new "?" on any detail card, or a column header, to see how each
  number is derived; item tooltips are relabeled to Fair / Sells / Quick-sell.
- Now **logs the listed price of expired auctions** (previously lost) to calibrate sell-probability later.
- **Charts:** reworked mouseover — the big chart shows the **price, moving average, quantity bar and Fair**
  each with its own marker, and all read-out boxes are anchored up-and-right of the column's **topmost point**
  (borderless, non-overlapping); small preview charts show a single compact read-out **floating just above the
  graph** so it never covers it (price + Qty/MA/Fair). The **Fair price is drawn as a line that moves over time**
  (recency-weighted, not a flat level), and the moving-average line is now **labelled** on the right like Fair.
- **Tooltips:** column-header help now opens **above** the header instead of below, so it no longer covers the
  table rows.
- **Net Worth:** the **By character** panel now always shows each character's **share** and its **change
  (% and gold)**; **scrub the net-worth history chart** to see every character's value **as of that day and how
  it changed to now**. (Per-character history builds up from this version onward.)
- **WoW 1.15.9 ready:** TOC interface updated (11508, 11509) and the item-click hook hardened.

## 1.0.3 – 2026-07-07
- **Cross-guild sync:** scan data now also spreads to nearby Midas users in **other guilds** at the
  auction house, not just your own guild. On by default; pick the range (Say / Yell) or turn it off in the
  **Sync** tab or with `/midas vicinity`. Only the tiny manifest/request messages use the public range –
  full scan data still goes over the guild channel, and everything stays invisible in chat.
- **Hardened send throttle:** Midas now checks each message's send result and backs off when the client
  would throttle it, with a conservative message/byte budget – so the *"Number of messages that can be sent
  is limited"* error can no longer appear. The **Sync** tab shows a throttle counter (it should stay 0).

## 1.0.2 – 2026-06-16
- **Charts:** added a search box; the side list now shows your **10 most recently
  viewed charts** instead of a fixed Top 10.
- **Shift-click links both ways:** shift-click an item in Midas to search it in the
  auction house; shift-click an item at the auction house — including inside
  **Auctionator's** tabs (Selling / Shopping / Cancelling) — to open its Midas chart.
- Bigger "Midas" wordmark; the Trades search box now sits in the same spot as on the
  other tabs for a consistent layout.

## 1.0.1 – 2026-06-16
- **Trades:** the History view now matches By Item — clean item names, plus Unit,
  Total and vs-Median columns. vs-Median is coloured by what's good for the trade
  (a sell above median is green, a buy below median is green; within the band grey).
- Each item is always one group in By Item (the stack-size suffix in mail subjects
  no longer splits it); sale unit prices are recovered from the subject.
- Added a search box to the Trades tab; fixed incomplete/duplicate trade entries.

## 1.0 – 2026-06-16
First public release. Midas is a self-contained auction-house market tool for WoW
Classic Era — it runs its own full AH scan and keeps a permanent price history
(no Auctionator required, no 21-day limit).

- **Top Picks & Opportunities** – items trading clearly below/above their median,
  plus an archive-wide flip ranking (margin × liquidity × confidence), sortable
  and searchable, with hover price charts.
- **Watchlist** – account-wide, curated by right-click.
- **Net Worth** – gold + item value + active auctions across all your characters,
  broken down by asset class with per-character and per-item breakdowns and a daily
  history (soulbound items excluded).
- **Trades** – realized history and a per-item sellability rating from your AH mail.
  Click an item in **By Item** to expand it and see each individual sale/buy/return
  with its price and per-unit price.
- **Charts** – smooth price history with a broker-style moving average, plus a
  weekday view (each week its own Monday→Sunday line).
- **Community sync** – Midas users on the same realm + faction share scan data
  automatically over WoW's invisible addon-message channel, so your archive stays
  fresh even on days you don't scan. Nothing shows in chat. A **Sync** tab shows it
  live and lets you turn it on/off.
