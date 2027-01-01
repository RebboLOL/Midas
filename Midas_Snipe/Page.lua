-- Midas Live Snipe - Page
-- Author: Rebo
--
-- The module's tab in the Midas window, in two views.
--
-- Terminals: one tile per watched item - its limits, the cheapest offers of
-- the auction house and what its snipe is about to do. The tiles only show:
-- there is one action button for all items, below the tiles, so the mouse
-- never has to move between a purchase and the next. The board works without
-- the dock at the auction house and can take the whole screen.
--
-- Results: what the presses came to (bought and posted today, in the last
-- seven days and in all), the items behind the numbers and the finds of the
-- Snipe Opportunity Finder.
--
-- Two ways to draw: Paint() does the buttons alone and runs with every answer
-- of the auction house; Books() fills the offer books a moment later.
local ADDON, S = ...
local L = S.Logic
local P = {}
S.Page = P

local floor, max, min, abs = math.floor, math.max, math.min, math.abs

local PAD, GAP, CARD_H = 8, 10, 92
local GAIN_H = 66                              -- the profit strip of the results
local TOP = 30                -- the bar with the view switch
local TILE_W, TILE_H, TILE_TALL = 222, 172, 230   -- a tile's least width and height, and its most
local TILE_WIDE = 620                          -- a tile's most width on the full screen
local TILE_FULL = 400                          -- its most height on the full screen
local BOOK_MIN, BOOK_MAX = 3, 48               -- offers listed per tile
local DECK_H = 52                              -- the strip with the one action button
local BOOK_HEAD, BOOK_FOOT = 99, 25            -- the book's column heads; the room below its last row
local BOOK_Y, BOOK_STEP = 111, 12              -- the first offer row and the rows' pitch at 100 % text size (measureBook)
local BOOK_PRICE, BOOK_SUM = 80, 40            -- the price column and the running total
local FULL_TOP = 34                            -- the head of the full screen
local LIMIT_ROW = { label = 54, boxes = { 58, 38, 38 } }
local LOT_ROW = { label = 54, boxes = { 58 }, qty = true }
local MOST_ROW = { label = 50, boxes = { 40 }, qty = true, bare = true }
local LEAST_X = 8 + LOT_ROW.label + LOT_ROW.boxes[1] + 4 + MOST_ROW.label + MOST_ROW.boxes[1] + 6
local LEAST_W = LEAST_X + MOST_ROW.label + MOST_ROW.boxes[1] + 8   -- from this width on the three quantity fields as drawn
local QTY_FULL = 282                           -- from this width on they keep their full names
local ITEM_ROWS, FIND_ROWS = 14, 10
local ROW_H = 20
local DOT = "  \194\183  "

local ui, root
local shown = false
local cards, dock, items, finds = {}, nil, nil, nil
local gain                    -- the profit strip: bought against sold and held
local off                     -- the card shown while the module is switched off
local view = "term"           -- "term" (terminals) or "results"
local bar, tiles = nil, {}
local host, deck, full = nil, nil, nil   -- what the terminals live in, the action strip, the full screen
local isFull = false

local function midnight()
  local t = time()
  if date then
    local d = date("*t", t)
    if type(d) == "table" and d.hour then return t - (d.hour * 3600 + (d.min or 0) * 60 + (d.sec or 0)) end
  end
  return t - 86400
end

local function label(parent, size, color, weight, x, y, str)
  local fs = ui.Text(parent, size, color, weight)
  fs:SetPoint("TOPLEFT", x, y)
  fs:SetJustifyH("LEFT")
  if str then fs:SetText(str) end
  return fs
end

-- a number column, right-aligned `right` px from the card's right edge
local function column(parent, size, color, right, width, y)
  local fs = ui.Text(parent, size, color)
  fs:SetPoint("TOPRIGHT", -right, y)
  fs:SetWidth(width)
  fs:SetJustifyH("RIGHT")
  return fs
end

local ITEM_COLS = {           -- key, head, width; from the right edge to the left
  { "margin", "MARGIN / UNIT", 84 },
  { "ask",    "AVG ASK",       66 },
  { "posted", "POSTED",        50 },
  { "buy",    "AVG BUY",       66 },
  { "held",   "HELD",          44 },
  { "sold",   "SOLD",          44 },
  { "bought", "BOUGHT",        50 },
  { "profit", "PROFIT",        92 },     -- of the range picked, the others are of all time
}
local ITEM_GAP, ITEM_EDGE, ITEM_LEFT = 8, 12, 32
local ITEM_NAME = 120                     -- the least room for the names
local ITEM_DROP = { "posted", "profit", "ask" }   -- what a narrow card leaves out, in this order
local ITEM_FULL = 750                     -- the card's width for all columns and longer names
local FINDS_MIN = 350                     -- the finder's list keeps this much beside it

-- the columns a card of this width has room for, and where the names end
-- (both measured from the right edge) -> { key = right }, name's right
local function itemColumns(w)
  local out = {}
  for n = 0, #ITEM_DROP do
    local at, gone = ITEM_EDGE, {}
    for i = 1, n do gone[ITEM_DROP[i]] = true end
    out = {}
    for _, col in ipairs(ITEM_COLS) do
      if not gone[col[1]] then
        out[col[1]] = at
        at = at + col[3] + ITEM_GAP
      end
    end
    if w - ITEM_LEFT - at >= ITEM_NAME or n == #ITEM_DROP then return out, at end
  end
end

local RANGES = { { key = "1", label = "1D" }, { key = "7", label = "1W" }, { key = "30", label = "1M" },
                 { key = "90", label = "3M" }, { key = "all", label = "All" } }
local function rangeNow()
  local want = S.core.db().range
  for _, r in ipairs(RANGES) do if r.key == want then return r end end
  return RANGES[#RANGES]
end

-- ===== the terminals =========================================================
local function firstLine(s)
  if type(s) ~= "string" then return "" end
  return (s:match("^[^\n]*")) or ""
end

local STRIP = { off = "border", wait = "borderlt", busy = "accent", buy = "green", dear = "accent", sell = "red" }
local STATE = { off = "muted", wait = "sub", busy = "accent", buy = "green", dear = "accent", sell = "red" }

-- a tile has one line for its state: the long sentences of the dock in short
local SHORT = {
  { "^cheapest other offer now ", "low now " },
  { "^cheapest other offer ", "low " },
  { "^no other offers now", "no other offers" },
  { "^no other offers in the list.*", "list empty, looking again" },
  { "^buys if all average (.-) or less.*", "if %1 or less each" },
  { "^waiting for the auction house.*", "asking ..." },
  { "^asking the auction house again.*", "asking ..." },
  { "^waiting %- your own search goes first", "your search goes first" },
  { "^selling this kind of item is not supported yet", "cannot sell this kind" },
  { "^an offer is within the limit, but money or budget is short", "money or budget short" },
  { "^(%d+) within the limit %- your Min qty is (%d+).*", "%1 in limit, waits for %2" },
  { "^holding (%d+) %- others are below your sell limit", "hold %1, others below limit" },
  { "^buy limit (.-) is too high.*", "buy limit %1 too high" },
  { "^bought (%d+) %- that is your Buy qty.*", "bought %1, Buy qty reached" },
}
local MISSED = "^missed %- "
local function short(s)
  for _, p in ipairs(SHORT) do
    local out, n = s:gsub(p[1], p[2])
    if n > 0 then return out end
  end
  return s
end

-- The terminal in focus (Snipe.lua, the focus): a soft gold line around it that
-- breathes, and the seconds left in the head of its book, between SUPPLY and
-- TOTAL; on a tile without the room it stands in for SUPPLY as long as it lasts
-- (the seconds alone would read as silver). The line lies on the tile's own
-- border and in the gap to its neighbours, so it covers nothing. Built with a
-- tile's first focus; the game moves the light by itself, no script runs for it.
local GLOW = { 0.80, 0.34, 0.20, 0.10, 0.04 }  -- the border, then one px further out each
local function textW(fs, least)
  local w = fs:GetStringWidth()
  return type(w) == "number" and w > 0 and w or least
end
local function focusTip(h)
  local lines = h.id and GameTooltip and S.core.focusTip(h.id)
  if not lines then return end
  GameTooltip:SetOwner(h, "ANCHOR_TOP")
  GameTooltip:SetText("In focus", 1, 1, 1)
  for _, line in ipairs(lines) do GameTooltip:AddLine(line, 0.82, 0.85, 0.92, true) end
  GameTooltip:Show()
end
local function buildFocus(t)
  local core = S.core
  local g = CreateFrame("Frame", nil, t)
  g:SetAllPoints(t)
  for i, a in ipairs(GLOW) do
    local o = i - 1
    local function side(p1, x1, y1, p2, x2, y2, wide)
      local tex = g:CreateTexture(nil, "ARTWORK")
      tex:SetColorTexture(core.color("accent", a))
      tex:SetPoint(p1, x1, y1)
      tex:SetPoint(p2, x2, y2)
      if wide then tex:SetHeight(1) else tex:SetWidth(1) end
    end
    side("TOPLEFT", -o, o, "TOPRIGHT", o, o, true)
    side("BOTTOMLEFT", -o, -o, "BOTTOMRIGHT", o, -o, true)
    side("TOPLEFT", -o, o - 1, "BOTTOMLEFT", -o, 1 - o)
    side("TOPRIGHT", o, o - 1, "BOTTOMRIGHT", o, 1 - o)
  end
  local anim = g.CreateAnimationGroup and g:CreateAnimationGroup()
  local fade = anim and anim:CreateAnimation("Alpha")
  if fade then
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.45)
    fade:SetDuration(1.2)
    fade:SetSmoothing("IN_OUT")
    anim:SetLooping("BOUNCE")
    g:SetScript("OnShow", function() anim:Play() end)
    g:SetScript("OnHide", function() anim:Stop() end)
  end
  g:Hide()
  t.glow = g

  local h = CreateFrame("Frame", nil, t.body)
  h.wash = h:CreateTexture(nil, "BACKGROUND")
  h.wash:SetAllPoints()
  h.wash:SetColorTexture(core.color("accent", 0.14))
  h.text = ui.Text(h, "tiny", "accent", "semi")
  h.text:SetPoint("CENTER", 0, 0)
  h.text:SetWordWrap(false)
  h:EnableMouse(true)
  h:SetScript("OnEnter", focusTip)
  h:SetScript("OnLeave", function(self)
    if GameTooltip and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)
  h:Hide()
  t.hint = h
end
local function paintFocus(t, left)
  local h = t.hint
  if not left then
    if h and h.left then
      h.left = nil
      if GameTooltip and GameTooltip:IsOwned(h) then GameTooltip:Hide() end
      h:Hide()
      t.glow:Hide()
      t.sizeHead:Show()
    end
    return
  end
  local tw = t.tw or TILE_W
  if h and h.left == left and h.id == t.id and h.tw == tw then return end
  if not h then buildFocus(t); h = t.hint end
  h.left, h.id, h.tw = left, t.id, tw
  local supply = 8 + (t.pw or BOOK_PRICE) + 8
  local total = tw - 8 - textW(t.sumHead, 30)
  h.text:SetText("FOCUS " .. left .. "s")
  local w = textW(h.text, 48) + 6
  local x = total - 4 - w
  local beside = x >= supply + textW(t.sizeHead, 40) + 4
  if not beside then x = supply - 3 end
  t.sizeHead:SetShown(beside)
  h:SetSize(w, BOOK_Y - BOOK_HEAD - 1)
  h:ClearAllPoints()
  h:SetPoint("TOPLEFT", t.body, "TOPLEFT", x, 1 - BOOK_HEAD)
  h:Show()
  t.glow:Show()
  if GameTooltip and GameTooltip:IsOwned(h) then focusTip(h) end     -- an open tooltip counts along
end

-- the state of one terminal: runs with every answer
local function paintTile(t)
  local core = S.core
  local id = t.id
  if not id then return end
  local r = core.runOf(id)
  paintFocus(t, core.focusLeft(id))
  local mode, big, small = core.face(id)
  if not r then
    local buy, sell = core.limits(id)
    small = small or (core.auto(id) and "Auto sets the limits - press Start.")
      or ((buy > 0 or sell > 0) and "Ready - press Start." or "Set a limit, then Start.")
    if not core.ahOpen() then small = "Open the auction house first." end
  end
  -- one line on a tile: the sum of a purchase alone
  if mode == "buy" and r and r.plan and r.plan.commodity then small = L.Money(r.plan.quote or r.plan.total) .. " in all" end
  local note, key = firstLine(small), STATE[mode] or "muted"
  if mode == "wait" and note:find(MISSED) then
    big, key = "MISSED", "red"
    note = note:gsub(MISSED, "")
  end
  -- the guard holds the buy limit back: nothing is bought until it is lowered
  if mode == "wait" and big == "CHECK LIMIT" then key = "red" end
  -- Auto in a market far above Fair: the warning itself stands out, in bold on
  -- an amber foot; the state beside it keeps its usual color
  local hot = mode == "wait" and note:match("^market (%d+ %% above Fair)") or nil
  t.action.wash:SetShown(hot ~= nil)
  t.action.warn:SetShown(hot ~= nil)
  t.action.small:SetShown(hot == nil)
  t.foot:SetColorTexture(core.color(hot and "accent" or "border", 1))
  t.action.big:SetTextColor(core.color(key))
  t.action.big:SetText(big)
  local bw = t.action.big:GetStringWidth()
  t.action.small:SetWidth(max(40, (t.tw or TILE_W) - 16 - 8 - (type(bw) == "number" and bw or 70)))
  if hot then
    -- the long form where the tile has room for it
    local room = (t.tw or TILE_W) - 16 - 10 - (type(bw) == "number" and bw or 70)
    t.action.warn:SetText("Market " .. hot)
    local w = t.action.warn:GetStringWidth()
    if type(w) == "number" and w > room then t.action.warn:SetText(hot) end
  end
  note = short(note)
  -- while watching: next to the price of now the lowest one seen in this run
  if mode == "wait" and r and r.seen and r.low and r.seen < r.low and note:find("^low ") then
    local seen = "seen " .. L.Money(r.seen)
    t.action.small:SetText(note .. ", " .. seen)
    local w = t.action.small:GetStringWidth()
    -- a narrow tile: the book above has the price of now, the line keeps the low
    if type(w) == "number" and w > t.action.small:GetWidth() then note = "lowest " .. seen
    else note = note .. ", " .. seen end
  end
  t.action.small:SetText(note)
  t.strip:SetColorTexture(core.color(STRIP[mode] or "border", mode == "off" and 0 or 1))
  local on = r ~= nil
  if t.on ~= on then
    t.on = on
    t.toggle.text:SetText(on and "Stop" or "Start")
  end
  -- Auto: the fields follow the limits the market sets, never the typing
  local auto = core.auto(id)
  if t.autoOn ~= auto then
    t.autoOn = auto
    t.auto.text:SetTextColor(core.color(auto and "green" or "sub"))
  end
  if auto and r and (t.buy.focus or 0) == 0 and (t.sell.focus or 0) == 0 then
    local buy, sell = core.limits(id)
    if t.vBuy ~= buy or t.vSell ~= sell then
      t.vBuy, t.vSell = buy, sell
      t.buy:Set(buy)
      t.sell:Set(sell)
    end
  end
end

-- The cheapest offers of one terminal, drawn like Midas' offer book: the grey
-- bar is everything cheaper, the colored one the units at this price. Green is
-- what a BUY would take (at or below the buy limit), red what stands at or
-- above the sell limit, mint your own. The two limits are rows of their own,
-- sorted in by price. Follows the button a moment later.
local MARK = { buy = { key = "green", name = "BUY TO" }, sell = { key = "red", name = "SELL FROM" },
               fair = { key = "purple", name = "FAIR" }, even = { key = "accent", name = "BREAK EVEN" },
               vendor = { key = "sub", name = "VENDOR" } }
local MARKS = { "buy", "even", "fair", "sell", "vendor" }

local function fillBook(t)
  local core = S.core
  local body = t.body
  local r = t.id and core.runOf(t.id)
  local rows = r and r.rows
  -- while the auction house is asked again, the last answer stays, greyed
  local stale = false
  if r and not rows and r.seenRows then rows, stale = r.seenRows, true end
  local dim = stale and 0.4 or 1
  local n = t.nBook or BOOK_MIN
  local buyAt = r and (r.buyMax or 0) > 0 and r.buyMax or nil
  local sellAt = r and (r.sellMin or 0) > 0 and r.sellMin or nil
  -- Fair is Midas' value of this visit, not one worked out from the looks here
  local fairAt = r and core.fairFixed(r.id) or nil
  -- the lowest price that brings back the buy limit, after the cut
  local evenAt = r and L.BreakEven(core.basis(r)) or nil
  local vendorAt = r and core.vendor(r.id) or nil
  -- the rows of the limits, by price; a limit at the same price as another
  -- keeps the order buy, even, fair, sell, vendor
  local due = {}
  if rows and #rows > 0 then
    if buyAt then due[#due + 1] = { k = "buy", at = buyAt } end
    if fairAt and fairAt > 0 then due[#due + 1] = { k = "fair", at = fairAt } end
    if sellAt then due[#due + 1] = { k = "sell", at = sellAt, from = true } end
    -- these two only where at least three offers stay beside them
    if evenAt and n - #due - 1 >= 3 then due[#due + 1] = { k = "even", at = evenAt, from = true } end
    if vendorAt and n - #due - 1 >= 3 then due[#due + 1] = { k = "vendor", at = vendorAt } end
    table.sort(due, function(a, b)
      if a.at ~= b.at then return a.at < b.at end
      return a.k < b.k
    end)
  end
  local room = n - #due
  -- a low tile keeps its offers: the limits then show as colors only
  if room < 2 then due, room = {}, n end
  local shown = rows and min(room, #rows) or 0
  local function priceOf(row) return (r.commodity and row.price or row.amount) or 0 end
  local all = 0
  for i = 1, shown do all = all + (rows[i].qty or 1) end
  if all < 1 then all = 1 end
  -- larger text needs a wider price column, as far as the tile has room for it
  local tw = t.tw or TILE_W
  local pw = max(BOOK_PRICE, min(floor(BOOK_PRICE * BOOK_STEP / 12), BOOK_PRICE + tw - TILE_W))
  if t.pw ~= pw then
    t.pw = pw
    t.bookHead:SetWidth(pw)
    t.sizeHead:ClearAllPoints()
    t.sizeHead:SetPoint("TOPLEFT", 8 + pw + 8, -BOOK_HEAD)
    for _, line in ipairs(t.book) do line.price:SetWidth(pw) end
    for _, k in ipairs(MARKS) do t.marks[k].price:SetWidth(pw) end
  end
  local x0 = 8 + pw + 8
  local span = max(16, tw - x0 - 40 - BOOK_SUM - 8)
  local y = -BOOK_Y
  local zone = { buy = {}, sell = {} }
  local cum = 0
  -- where the offers lie, for dragging the sell limit between them
  local lay = { prices = {}, ys = {} }
  local grip = false

  local function mark(k, at)
    local m = t.marks[k]
    m.tint:ClearAllPoints()
    m.tint:SetPoint("TOPLEFT", body, "TOPLEFT", 2, y + 1)
    m.tint:SetPoint("TOPRIGHT", body, "TOPRIGHT", -2, y + 1)
    m.tint:SetHeight(BOOK_STEP)
    m.tint:Show()
    m.price:ClearAllPoints()
    m.price:SetPoint("LEFT", body, "TOPLEFT", 8, y + 1 - BOOK_STEP / 2)
    m.price:SetText(L.Money(at))
    -- the line ends where the limit's name begins, also at the far end of the book
    local nameW = m.name:GetStringWidth()
    nameW = (type(nameW) == "number" and nameW > 0) and nameW or 66
    local w = min(max(2, floor(span * cum / all + 0.5)), max(2, floor(span + 32 - nameW)))
    m.line:ClearAllPoints()
    m.line:SetPoint("TOPLEFT", body, "TOPLEFT", x0, y + 1 - floor(BOOK_STEP / 2))
    m.line:SetSize(w, 1)
    m.line:Show()
    m.name:ClearAllPoints()
    m.name:SetPoint("LEFT", body, "TOPLEFT", x0 + w + 4, y + 1 - BOOK_STEP / 2)
    m.name:Show()
    m.sum:ClearAllPoints()
    m.sum:SetPoint("RIGHT", body, "TOPRIGHT", -8, y + 1 - BOOK_STEP / 2)
    m.sum:SetText(cum > 0 and tostring(cum) or "")
    m.shown = true
    if k == "sell" and t.grip then
      t.grip:ClearAllPoints()
      t.grip:SetPoint("TOPLEFT", body, "TOPLEFT", 2, y + 1)
      t.grip:SetPoint("TOPRIGHT", body, "TOPRIGHT", -2, y + 1)
      t.grip:SetHeight(BOOK_STEP)
      grip = true
    end
    y = y - BOOK_STEP
  end
  for _, k in ipairs(MARKS) do
    local m = t.marks[k]
    m.tint:Hide(); m.line:Hide(); m.name:Hide()
    m.price:SetText(""); m.sum:SetText("")
    m.shown = false
    m.tint:SetAlpha(dim); m.line:SetAlpha(dim); m.name:SetAlpha(dim)
    m.price:SetAlpha(dim); m.sum:SetAlpha(dim)
  end
  -- the limits that are due before an offer of this price, the lower one first
  t.marks.sell.name:SetText((sellAt and evenAt and sellAt < evenAt) and "SELL: LOSS" or MARK.sell.name)
  local nextDue = 1
  local function marksBefore(price)
    while due[nextDue] do
      local d = due[nextDue]
      if price and not (price > d.at or (d.from and price >= d.at)) then break end
      mark(d.k, d.at)
      nextDue = nextDue + 1
    end
  end

  local note
  for i, line in ipairs(t.book) do
    local row = i <= shown and rows[i] or nil
    line.ghost:Hide(); line.bar:Hide(); line.own:Hide()
    line.ghost:SetAlpha(dim); line.bar:SetAlpha(dim); line.own:SetAlpha(dim)
    line.price:SetAlpha(dim); line.qty:SetAlpha(dim); line.sum:SetAlpha(dim)
    if row then
      local price = priceOf(row)
      marksBefore(price)
      lay.prices[#lay.prices + 1], lay.ys[#lay.ys + 1] = price, y
      local q = row.qty or 1
      local own
      if r.commodity then own = min(row.own or 0, q) else own = row.own == true and q or 0 end
      local key = "teal"
      local k
      if buyAt and price <= buyAt then key, k = "green", "buy"
      elseif sellAt and price >= sellAt then key, k = "red", "sell" end
      if k then
        zone[k].top = zone[k].top or y
        zone[k].bottom = y - BOOK_STEP
      end
      line.price:ClearAllPoints()
      line.price:SetPoint("LEFT", body, "TOPLEFT", 8, y + 1 - BOOK_STEP / 2)
      line.price:SetTextColor(core.color(own >= q and "mint" or (k and key or "text")))
      line.price:SetText(L.Money(price))
      local gw = floor(span * cum / all + 0.5)
      if cum > 0 then
        line.ghost:ClearAllPoints()
        line.ghost:SetPoint("TOPLEFT", body, "TOPLEFT", x0, y - 1)
        line.ghost:SetSize(max(1, gw), BOOK_STEP - 4)
        line.ghost:Show()
      end
      local bw = max(3, floor(span * q / all + 0.5))
      local ownW = own > 0 and min(bw, max(2, floor(bw * own / q + 0.5))) or 0
      local otherW = bw - ownW
      if otherW > 0 then
        line.bar:ClearAllPoints()
        line.bar:SetPoint("TOPLEFT", body, "TOPLEFT", x0 + gw, y - 1)
        line.bar:SetSize(otherW, BOOK_STEP - 4)
        line.bar:SetColorTexture(core.color(key, k and 0.80 or 0.70))
        line.bar:Show()
      end
      if ownW > 0 then
        line.own:ClearAllPoints()
        line.own:SetPoint("TOPLEFT", body, "TOPLEFT", x0 + gw + otherW, y - 1)
        line.own:SetSize(ownW, BOOK_STEP - 4)
        line.own:Show()
      end
      cum = cum + q
      line.qty:ClearAllPoints()
      line.qty:SetPoint("LEFT", body, "TOPLEFT", x0 + min(gw + bw, span) + 4, y + 1 - BOOK_STEP / 2)
      line.qty:SetTextColor(core.color(own > 0 and "mint" or "text"))
      line.qty:SetText(own >= q and "yours" or (own > 0 and (q .. ", " .. own .. " yours") or tostring(q)))
      line.sum:ClearAllPoints()
      line.sum:SetPoint("RIGHT", body, "TOPRIGHT", -8, y + 1 - BOOK_STEP / 2)
      line.sum:SetText(tostring(cum))
      y = y - BOOK_STEP
    else
      if i == 1 then
        note = "starts with Start"
        if r then note = (rows and not stale) and "no offers" or "asking the auction house ..." end
      end
      line.price:SetText("")
      line.qty:SetText("")
      line.sum:SetText("")
    end
  end
  if shown > 0 then marksBefore(nil) end
  for _, k in ipairs({ "buy", "sell" }) do
    local z, at = t.zone[k], zone[k]
    if at.top then
      z.wash:ClearAllPoints()
      z.wash:SetPoint("TOPLEFT", body, "TOPLEFT", 2, at.top + 1)
      z.wash:SetPoint("TOPRIGHT", body, "TOPRIGHT", -2, at.top + 1)
      z.wash:SetHeight(at.top - at.bottom)
      z.wash:Show()
      z.edge:ClearAllPoints()
      z.edge:SetPoint("TOPLEFT", body, "TOPLEFT", 2, at.top + 1)
      z.edge:SetSize(2, at.top - at.bottom)
      z.edge:Show()
      z.wash:SetAlpha(dim); z.edge:SetAlpha(dim)
    else
      z.wash:Hide(); z.edge:Hide()
    end
  end
  t.bookNote:SetText(note or "")
  t.lay = lay
  t.stale = stale
  -- a greyed book is not the market of now: the sell limit is not dragged in it
  if t.grip then t.grip:SetShown(grip and not stale) end
end

-- ===== dragging the sell limit ===============================================
-- The SELL FROM row of a running terminal's book can be taken with the mouse
-- and dropped between two offers: the limit lands one copper under the offer
-- that follows (Logic.lua L.DropSell). A marker shows the price while the
-- button is held. It moves a limit like typing does - nothing is posted by it,
-- and an item on Auto leaves Auto.
local function cursorIn(body)
  if not GetCursorPosition then return nil end
  local _, cy = GetCursorPosition()
  local top, scale = body:GetTop(), body:GetEffectiveScale()
  if type(cy) ~= "number" or type(top) ~= "number" then return nil end
  return cy / ((type(scale) == "number" and scale > 0) and scale or 1) - top
end

local function dragEnd(t, commit)
  local d = t.drag
  t.drag = nil
  t.grip:SetScript("OnUpdate", nil)
  t.drop:Hide()
  t.dropLine:Hide()
  if not (commit and d and d.moved and d.at and t.id == d.id) then return end
  t.vSell = d.at
  t.sell:Set(d.at)
  S.core.setLimit(d.id, "sell", d.at)
  if t.id == d.id then
    paintTile(t)
    fillBook(t)
  end
end

local function dragMove(t)
  local d = t.drag
  if not d then return end
  local r = t.id == d.id and S.core.runOf(d.id) or nil
  local lay = t.lay
  if not r or not lay or #lay.prices == 0 then dragEnd(t, false); return end
  local yb = cursorIn(t.body)
  if not yb then return end
  -- a click without a move changes nothing
  if not d.moved and math.abs(yb - d.y0) < 3 then return end
  d.moved = true
  local n = 0
  for i, y in ipairs(lay.ys) do
    if yb < y - BOOK_STEP / 2 then n = i end
  end
  d.at = L.DropSell(lay.prices, n, r.buyMax)
  local y = (n >= #lay.ys) and (lay.ys[#lay.ys] - BOOK_STEP) or lay.ys[n + 1]
  t.dropLine:ClearAllPoints()
  t.dropLine:SetPoint("TOPLEFT", t.body, "TOPLEFT", 2, y + 1)
  t.dropLine:SetPoint("TOPRIGHT", t.body, "TOPRIGHT", -2, y + 1)
  t.dropLine:Show()
  t.drop.text:SetText(d.at and ("SELL FROM " .. L.Money(d.at)) or "not at or below Buy to")
  t.drop.text:SetTextColor(S.core.color(d.at and "red" or "muted"))
  -- what a unit sold there earns or loses once the cut is taken
  local note, key = "", "muted"
  if d.at then
    local net, cost, vendor = L.Net(d.at), S.core.basis(r), S.core.vendor(r.id)
    if cost and net < cost then note, key = "loss of " .. L.Money(cost - net) .. " each", "red"
    elseif vendor and net < vendor then note, key = "a vendor pays more", "red"
    elseif cost then note, key = "profit " .. L.Money(net - cost) .. " each", "green" end
  end
  t.drop.note:SetText(note)
  t.drop.note:SetTextColor(S.core.color(key))
  t.drop:SetHeight(note ~= "" and 2 * BOOK_STEP + 4 or BOOK_STEP + 4)
  t.drop:ClearAllPoints()
  t.drop:SetPoint("BOTTOMRIGHT", t.body, "TOPRIGHT", -6, y + 3)
  t.drop:Show()
end

local function buildGrip(t)
  local core = S.core
  local body = t.body
  local g = CreateFrame("Frame", nil, body)
  t.grip = g
  g:SetFrameLevel((body:GetFrameLevel() or 0) + 3)
  g:EnableMouse(true)
  g.glow = g:CreateTexture(nil, "HIGHLIGHT")
  g.glow:SetAllPoints()
  g.glow:SetColorTexture(core.color("red", 0.16))
  g:SetScript("OnMouseDown", function(_, mouse)
    if mouse ~= "LeftButton" or not t.id or not core.runOf(t.id) then return end
    local y0 = cursorIn(body)
    if not y0 then return end
    t.sell:Unfocus()
    t.drag = { id = t.id, y0 = y0 }
    g:SetScript("OnUpdate", function() dragMove(t) end)
  end)
  g:SetScript("OnMouseUp", function() if t.drag then dragMove(t); dragEnd(t, true) end end)
  g:SetScript("OnHide", function() if t.drag then dragEnd(t, false) end end)
  if ui.HelpTip then
    ui.HelpTip(g, "Sell from", { "Drag this line up or down and drop it between two offers: the sell limit goes one copper under the offer below it.",
      "While you drag, the marker names the profit or loss per unit bought at Buy to, after the auction house cut. BREAK EVEN is the lowest price without a loss.",
      "It moves the limit only - posting stays your press. An item on Auto leaves Auto." })
  end
  g:Hide()
  -- what shows while the line is held: where it would land, and at what price
  t.dropLine = body:CreateTexture(nil, "OVERLAY")
  t.dropLine:SetHeight(2)
  t.dropLine:SetColorTexture(core.color("red", 1))
  t.dropLine:Hide()
  t.drop = ui.Surface(body, "bg0", "border")
  t.drop:SetFrameLevel((body:GetFrameLevel() or 0) + 4)
  t.drop:SetSize(140, 16)
  t.drop.text = ui.Text(t.drop, "tiny", "red", "semi")
  t.drop.text:SetPoint("TOP", 0, -3)
  t.drop.note = ui.Text(t.drop, "tiny", "muted", "medium")
  t.drop.note:SetPoint("TOP", 0, -15)
  t.drop:Hide()
end

-- ===== the order of the terminals ============================================
-- A terminal is taken by its item's name and dropped on another one, whose
-- place it takes. While the button is held the terminal is dimmed, its name
-- goes with the cursor and a line marks the side it would land on. It moves the
-- tiles only: snipes, limits and whose turn it is stay as they are.
local mover, moving = nil, nil
local movedAt                 -- the drop's own mouse-up is no click on the item

local function moveEnd(commit)
  local m = moving
  if not m then return end
  moving = nil
  movedAt = GetTime()
  mover:Hide()
  mover.line:Hide()
  for _, t in ipairs(tiles) do t:SetAlpha(1) end
  if not (commit and m.over) then return end
  -- the place of the item under the cursor, wherever it stands by now
  for i, id in ipairs(S.core.slots()) do
    if id == m.over then S.core.move(m.id, i); return end
  end
end

local function moveStep()
  local m = moving
  if not m then return end
  local cx, cy = GetCursorPosition()
  local scale = host:GetEffectiveScale()
  if type(cx) ~= "number" or type(cy) ~= "number" then return end
  scale = (type(scale) == "number" and scale > 0) and scale or 1
  cx, cy = cx / scale, cy / scale
  local from, at, over
  for i, t in ipairs(tiles) do
    local mine = t.id == m.id
    if t:IsShown() and t.id then
      if mine then from = i end
      local l, r, top, b = t:GetLeft(), t:GetRight(), t:GetTop(), t:GetBottom()
      if l and r and top and b and cx >= l and cx <= r and cy >= b and cy <= top then at, over = i, t end
    end
    t:SetAlpha(mine and 0.4 or 1)
  end
  if not from then moveEnd(false); return end      -- the terminal went meanwhile
  m.over = (at and at ~= from) and over.id or nil
  mover:ClearAllPoints()
  mover:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", cx + 12, cy - 24)
  mover.line:SetShown(m.over ~= nil)
  if m.over then
    local side, x = "LEFT", -GAP / 2
    if at > from then side, x = "RIGHT", GAP / 2 end
    mover.line:ClearAllPoints()
    mover.line:SetPoint("TOP", over, "TOP" .. side, x, 0)
    mover.line:SetPoint("BOTTOM", over, "BOTTOM" .. side, x, 0)
  end
end

local function moveStart(t)
  if moving or not t.id or #S.core.slots() < 2 or not GetCursorPosition then return end
  if not mover then
    mover = ui.Surface(host, "bg0", "accent")
    mover:SetFrameLevel((host:GetFrameLevel() or 0) + 50)
    mover.text = ui.Text(mover, "small", "accent", "semi")
    mover.text:SetPoint("LEFT", 8, 0)
    mover.line = host:CreateTexture(nil, "OVERLAY")
    mover.line:SetWidth(3)
    mover.line:SetColorTexture(S.core.color("accent", 1))
    mover:SetScript("OnUpdate", moveStep)
    mover:SetScript("OnHide", function() moveEnd(false) end)
  end
  -- what was typed counts for the item it was typed on
  for _, o in ipairs(tiles) do
    if o.id then o.buy:Unfocus(); o.sell:Unfocus(); o.lot:Unfocus(); o.most:Unfocus(); o.least:Unfocus() end
  end
  ui.HideTip()
  moving = { id = t.id }
  mover.text:SetText(S.core.itemName(t.id))
  local w = mover.text:GetStringWidth()
  mover:SetSize((type(w) == "number" and w or 100) + 16, 20)
  mover:Show()
  moveStep()
end

local ADD_ROWS, ADD_W, NOTE_SHOW = 8, 200, 6   -- matches listed, the field's width, seconds of its answer

local function statusLine(cap)
  local core = S.core
  if bar.note and GetTime() - bar.noteAt < NOTE_SHOW then return bar.note end
  local total, n = #core.slots(), #core.runs()
  local line
  if not core.ahOpen() then
    line = "Auction house closed - the terminals run while it is open."
  elseif total == 0 then
    line = "No terminals yet."
  elseif n == 0 then
    line = total .. (total == 1 and " terminal, not running" or " terminals, none running")
  else
    line = n .. " of " .. total .. " running"
    local lap = core.lap()
    if lap then line = line .. DOT .. "a round takes about " .. max(1, floor(lap + 0.5)) .. " s" end
    if core.waiting() then line = line .. DOT .. "waiting: your search goes first" end
  end
  local f = core.finder()
  if f.phase == "verify" then
    line = line .. DOT .. "finder: " .. #f.found .. " found in " .. (f.net or 0) .. " items (Results)"
  end
  if cap and total > cap then line = line .. DOT .. (total - cap) .. " more hidden - enlarge the window" end
  return line
end

-- ===== a new terminal: the field in the bar ==================================
-- Type a part of a name, an ID, or shift-click or drop an item; the matches
-- stand below the field, a click or Enter (the first one) puts the item on a
-- terminal. It neither searches the auction house nor starts the snipe.
local function addNote(text)
  bar.note, bar.noteAt = text, GetTime()
  bar.status:SetText(text)
  C_Timer.After(NOTE_SHOW + 0.1, function() bar.status:SetText(statusLine(bar.cap)) end)
end

local function addClose()
  bar.input.edit:SetText("")
  bar.input.edit:ClearFocus()
  bar.list:Hide()
end

local function addItem(id)
  local core = S.core
  local name = core.itemName(id)
  local ok, why = core.put(id)
  addClose()
  if ok then
    local buy, sell = core.limits(id)
    local set = buy > 0 or sell > 0 or core.auto(id)
    addNote(name .. (set and " added." or " added - set Buy to, or press Auto."))
  elseif why == "have" then
    addNote(name .. " has a terminal already.")
  else
    addNote("All " .. core.maxSlots .. " terminals are in use - remove one first.")
  end
end

local function addList()
  local core, list = S.core, bar.list
  local text = bar.input.edit:GetText() or ""
  local hits, n = core.find(text, ADD_ROWS)
  list.hits = hits
  for i, b in ipairs(list.rows) do
    local e = hits[i]
    b.id = e and e.id or nil
    if e then
      b.icon:SetTexture(core.itemIcon(e.id))
      b.name:SetText(e.name)
      b.bg:SetColorTexture(1, 1, 1, i == 1 and 0.08 or 0)
    end
    b:SetShown(e ~= nil)
  end
  list.foot:SetText("Enter adds the first" .. (n > #hits and (DOT .. (n - #hits) .. " more, type on") or ""))
  list:SetHeight(#hits * ROW_H + 26)
  -- above the tiles and all that stands on them
  list:SetFrameLevel((host:GetFrameLevel() or 0) + 60)
  list:SetShown(#hits > 0)
end

local function addEnter()
  local text = (bar.input.edit:GetText() or ""):match("^%s*(.-)%s*$")
  if text == "" then addClose(); return end
  addList()
  local first = bar.list.hits[1]
  if first then addItem(first.id); return end
  bar.list:Hide()
  addNote("No item found by that name - its ID or a shift-click works too.")
end

-- an item link goes to the field while it has the cursor; hooked with the
-- first use of the field only
local linkHooked = false
local function hookLinks()
  if linkHooked or not hooksecurefunc then return end
  linkHooked = true
  local function inserted(link)
    local id = type(link) == "string" and bar.input.edit:HasFocus() and L.ItemID(link)
    if id then addItem(id) end
  end
  if type(ChatEdit_InsertLink) == "function" then hooksecurefunc(_G, "ChatEdit_InsertLink", inserted) end
  if ChatFrameUtil and type(ChatFrameUtil.InsertLink) == "function" then hooksecurefunc(ChatFrameUtil, "InsertLink", inserted) end
end

local function buildAdd()
  local core = S.core
  if not ui.Input then return end
  local box = ui.Input(bar, ADD_W, 22, "Add item: name or ID", function()
    if bar.input and bar.input.edit:HasFocus() then addList() end
  end)
  bar.input = box
  local eb = box.edit

  local list = ui.Surface(host, "bg0", "borderlt")
  bar.list = list
  list.hits, list.rows = {}, {}
  list:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -2)
  list:SetWidth(ADD_W + 80)
  list:EnableMouse(true)
  for i = 1, ADD_ROWS do
    local b = CreateFrame("Button", nil, list)
    b:SetHeight(ROW_H)
    b:SetPoint("TOPLEFT", 3, -3 - (i - 1) * ROW_H)
    b:SetPoint("TOPRIGHT", -3, -3 - (i - 1) * ROW_H)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(14, 14)
    b.icon:SetPoint("LEFT", 5, 0)
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.name = ui.Text(b, "small", "text")
    b.name:SetPoint("LEFT", 25, 0)
    b.name:SetPoint("RIGHT", -5, 0)
    b.name:SetJustifyH("LEFT")
    b.name:SetWordWrap(false)
    b:SetScript("OnEnter", function(self) self.bg:SetColorTexture(1, 1, 1, 0.14) end)
    b:SetScript("OnLeave", function(self) self.bg:SetColorTexture(1, 1, 1, i == 1 and 0.08 or 0) end)
    b:SetScript("OnClick", function(self) if self.id then addItem(self.id) end end)
    list.rows[i] = b
  end
  list.foot = ui.Text(list, "tiny", "muted")
  list.foot:SetPoint("BOTTOMLEFT", 8, 6)
  list:Hide()

  -- what counts as inside for the click that closes the field: field and list
  local row = { boxes = { eb, { GetParent = function() return list end } } }
  function row:Unfocus() eb:ClearFocus(); list:Hide() end
  eb:HookScript("OnEditFocusGained", function()
    hookLinks()
    core.readNames()
    core.watchField(row, true)
    if (eb:GetText() or "") ~= "" then addList() end
  end)
  eb:HookScript("OnEditFocusLost", function()
    core.watchField(row, false)
    -- a click on a row takes the cursor out first: the list waits for it
    if not (list.IsMouseOver and list:IsMouseOver()) then list:Hide() end
  end)
  eb:HookScript("OnEnterPressed", addEnter)
  local function drop()
    local kind, id = nil, nil
    if GetCursorInfo then kind, id = GetCursorInfo() end
    if kind ~= "item" or type(id) ~= "number" then return end
    ClearCursor()
    addItem(id)
  end
  eb:SetScript("OnReceiveDrag", drop)
  eb:HookScript("OnMouseUp", drop)
end

local function buildBar(panel)
  local core = S.core
  bar = CreateFrame("Frame", nil, panel)
  bar:SetHeight(22)
  if ui.Segment then
    bar.seg = ui.Segment(bar, { { key = "term", label = "Terminals" }, { key = "results", label = "Results" } },
      function(key) P.SetView(key) end)
    bar.seg.frame:SetPoint("LEFT", 0, 0)
  end
  bar.full = ui.Button(bar, "Full screen", 84, 22)
  bar.full:SetPoint("RIGHT", 0, 0)
  -- this button is the player's choice and is remembered (the shortcut back to
  -- the auction house follows it); Esc leaves the screen only for the moment
  bar.full:SetScript("OnClick", function()
    P.SetFull(not isFull)
    core.db().full = isFull
  end)
  if ui.HelpTip then
    ui.HelpTip(bar.full, "Full screen", { "The terminals take the whole screen; the same button brings them back into the window.",
      "The auction house stays open behind it. The action button below the tiles does every purchase and post." })
  end
  bar.stopAll = ui.Button(bar, "Stop all", 70, 22)
  bar.stopAll:SetPoint("RIGHT", bar.full, "LEFT", -6, 0)
  bar.stopAll:SetScript("OnClick", function() core.stop("Stopped.") end)
  bar.startAll = ui.Button(bar, "Start all", 70, 22)
  bar.startAll:SetPoint("RIGHT", bar.stopAll, "LEFT", -6, 0)
  bar.startAll:SetScript("OnClick", function() core.startAll() end)
  bar.add = ui.Button(bar, "Add open item", 104, 22)
  bar.add:SetPoint("RIGHT", bar.startAll, "LEFT", -6, 0)
  bar.add:SetScript("OnClick", function()
    local c = core.cand()
    if c then core.add(c.id) end
  end)
  bar.status = ui.Text(bar, "small", "sub")
  bar.status:SetJustifyH("LEFT")
  bar.status:SetWordWrap(false)
  buildAdd()
end

local function buildTile(panel)
  local core = S.core
  local t = ui.Surface(panel, "bg0", "border")
  t.strip = t:CreateTexture(nil, "ARTWORK")
  t.strip:SetPoint("TOPLEFT", 1, -1)
  t.strip:SetPoint("TOPRIGHT", -1, -1)
  t.strip:SetHeight(2)
  -- the head of a terminal: a band behind the item's name
  t.band = t:CreateTexture(nil, "BACKGROUND")
  t.band:SetPoint("TOPLEFT", 1, -3)
  t.band:SetPoint("TOPRIGHT", -1, -3)
  t.band:SetHeight(23)
  t.band:SetColorTexture(core.color("accent", 0.10))

  -- a free terminal says how an item gets here
  t.free = label(t, "tiny", "muted", "medium", 10, -10, "FREE TERMINAL")
  t.freeHint = label(t, "small", "muted", nil, 10, -30)
  t.freeHint:SetWordWrap(true)
  t.freeHint:SetSpacing(2)

  local body = CreateFrame("Frame", nil, t)
  body:SetAllPoints()
  t.body = body

  -- the item, as on every Midas page: tooltip, click, menu, click shortcuts
  local ib = CreateFrame("Button", nil, body)
  t.item = ib
  ib:SetPoint("TOPLEFT", 6, -5)
  ib:SetPoint("TOPRIGHT", -112, -5)
  ib:SetHeight(20)
  ib:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  t.icon = ib:CreateTexture(nil, "ARTWORK")
  t.icon:SetSize(18, 18)
  t.icon:SetPoint("LEFT", 2, 0)
  t.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  t.name = ui.Text(ib, "small", "accent", "semi")
  t.name:SetPoint("LEFT", 24, 0)
  t.name:SetPoint("RIGHT", 0, 0)
  t.name:SetJustifyH("LEFT")
  ib:SetScript("OnEnter", function(self) if t.id and not moving then core.itemTip(self, t.id, t.icon) end end)
  ib:SetScript("OnLeave", function() ui.HideTip() end)
  ib:SetScript("OnClick", function(_, mouse)
    if not t.id or moving or movedAt == GetTime() then return end
    core.itemClick(t.id, mouse)
  end)
  -- held and dragged: the terminal takes another place on the board
  ib:RegisterForDrag("LeftButton")
  ib:SetScript("OnDragStart", function() moveStart(t) end)
  ib:SetScript("OnDragStop", function() if moving then moveStep(); moveEnd(true) end end)

  t.toggle = ui.Button(body, "Start", 44, 18)
  t.toggle:SetPoint("TOPRIGHT", -26, -6)
  t.toggle:SetScript("OnClick", function()
    if not t.id then return end
    t.buy:Unfocus(); t.sell:Unfocus(); t.lot:Unfocus(); t.most:Unfocus(); t.least:Unfocus()
    if core.runOf(t.id) then core.stopItem(t.id) else core.start(t.id) end
  end)

  -- Auto: this item's limits come from its market (Settings > Live Snipe)
  t.auto = ui.Button(body, "Auto", 36, 18)
  t.auto:SetPoint("TOPRIGHT", -73, -6)
  t.auto:SetScript("OnClick", function()
    if not t.id then return end
    t.buy:Unfocus(); t.sell:Unfocus()
    core.setAuto(t.id, not core.auto(t.id))
  end)
  t.auto:HookScript("OnEnter", function(self)
    if not (t.id and GameTooltip) then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Automatic limits", 1, 1, 1)
    local lines = core.autoTip(t.id)
    for i, line in ipairs(lines) do
      if i <= 3 then GameTooltip:AddLine(line, 0.82, 0.85, 0.92, true) else GameTooltip:AddLine(line, 1, 1, 1, true) end
    end
    GameTooltip:Show()
  end)
  t.auto:HookScript("OnLeave", function(self)
    if GameTooltip and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    t.autoOn = nil            -- the hover painted the label: paint its state again
    if t.id then paintTile(t) end
  end)

  local x = CreateFrame("Button", nil, body)
  t.close = x
  x:SetSize(18, 18)
  x:SetPoint("TOPRIGHT", -5, -6)
  x.text = ui.Text(x, 15, "sub", "medium")
  x.text:SetPoint("CENTER", 0, 0)
  x.text:SetText("\195\151")
  x:SetScript("OnClick", function() if t.id then core.remove(t.id) end end)
  if ui.HelpTip then
    ui.HelpTip(x, "Remove", { "Takes the item off the board. Its snipe stops; its limits stay saved." })
  end

  t.buy = core.moneyRow(body, 8, -29, "Buy to", function(c) if t.id then core.setLimit(t.id, "buy", c) end end, LIMIT_ROW)
  t.sell = core.moneyRow(body, 8, -51, "Sell from", function(c) if t.id then core.setLimit(t.id, "sell", c) end end, LIMIT_ROW)
  -- the units one post holds; the next lot follows when this one is sold
  t.lot = core.moneyRow(body, 8, -73, "Post qty", function(n)
    if t.id then t.vLot = (n >= 1) and n or 0; core.setLot(t.id, n) end
  end, LOT_ROW)
  -- the units the snipe buys at most, counted from its start
  t.most = core.moneyRow(body, 8 + LOT_ROW.label + LOT_ROW.boxes[1] + 4, -73, "Buy qty", function(n)
    if t.id then t.vMost = (n >= 1) and n or 0; core.setMost(t.id, n) end
  end, MOST_ROW)
  -- fewer units within the limit than this are bait and left alone
  t.least = core.moneyRow(body, LEAST_X, -73, "Min qty", function(n)
    if t.id then t.vLeast = (n >= 2) and n or 0; core.setLeast(t.id, n) end
    if n == 1 then t.least:Set(0) end     -- one unit is any number: the field empties
  end, MOST_ROW)
  if ui.HelpTip and t.least.box then ui.HelpTip(t.least.box, "Fewest units to buy", core.leastTip) end
  if ui.HelpTip and t.most.box then ui.HelpTip(t.most.box, "Units to buy", core.mostTip) end
  if ui.HelpTip and t.lot.box then
    ui.HelpTip(t.lot.box, "Units per post", { "How many units one press on SELL posts. Empty: everything in your bags.",
      "With a number set, the next lot is offered only when your last post is sold." })
  end

  -- the cheapest offers, drawn like Midas' offer book: price, size as a bar
  -- with its number, and the running total
  local function head(str, justify)
    local fs = ui.Text(body, "tiny", "muted", "medium")
    fs:SetJustifyH(justify)
    fs:SetText(str)
    return fs
  end
  t.bookHead = head("PRICE", "RIGHT")
  t.bookHead:SetPoint("TOPLEFT", 8, -BOOK_HEAD)
  t.bookHead:SetWidth(BOOK_PRICE)
  t.sizeHead = head("SUPPLY", "LEFT")
  t.sizeHead:SetPoint("TOPLEFT", 8 + BOOK_PRICE + 8, -BOOK_HEAD)
  t.sumHead = head("TOTAL", "RIGHT")
  t.sumHead:SetPoint("TOPRIGHT", -8, -BOOK_HEAD)
  t.rule = body:CreateTexture(nil, "ARTWORK")
  t.rule:SetPoint("TOPLEFT", 8, 2 - BOOK_Y)
  t.rule:SetPoint("TOPRIGHT", -8, 2 - BOOK_Y)
  t.rule:SetHeight(1)
  t.rule:SetColorTexture(core.color("border", 1))
  t.bookNote = label(body, "small", "muted", nil, 8, -BOOK_Y)
  -- the zones of the two limits: a wash behind the offers a BUY would take
  -- and behind those at or above the sell limit, each with an edge at the left
  t.zone = {}
  for _, k in ipairs({ "buy", "sell" }) do
    local z = {}
    z.wash = body:CreateTexture(nil, "BACKGROUND")
    z.wash:SetColorTexture(core.color(MARK[k].key, 0.06))
    z.edge = body:CreateTexture(nil, "BORDER")
    z.edge:SetColorTexture(core.color(MARK[k].key, 0.8))
    z.wash:Hide(); z.edge:Hide()
    t.zone[k] = z
  end
  t.book = {}
  for i = 1, BOOK_MAX do
    local line = {}
    line.price = ui.Text(body, "small", "text", "medium")
    line.price:SetWidth(BOOK_PRICE)
    line.price:SetJustifyH("RIGHT")
    line.ghost = body:CreateTexture(nil, "BORDER")      -- everything cheaper
    line.ghost:SetColorTexture(core.color("sub", 0.14))
    line.bar = body:CreateTexture(nil, "ARTWORK")       -- the units at this price
    line.own = body:CreateTexture(nil, "ARTWORK")       -- your share of them
    line.own:SetColorTexture(core.color("mint", 0.85))
    line.ghost:Hide(); line.bar:Hide(); line.own:Hide()
    line.qty = ui.Text(body, "tiny", "text", "medium")
    line.qty:SetJustifyH("LEFT")
    line.sum = ui.Text(body, "tiny", "sub")
    line.sum:SetWidth(BOOK_SUM)
    line.sum:SetJustifyH("RIGHT")
    t.book[i] = line
  end
  -- the limits as rows of the book, sorted in by price: a tint, the price and
  -- a hairline to the supply that lies below it
  t.marks = {}
  for _, k in ipairs(MARKS) do
    local m = { key = MARK[k].key }
    m.tint = body:CreateTexture(nil, "BACKGROUND", nil, 1)
    m.tint:SetColorTexture(core.color(m.key, 0.10))
    m.price = ui.Text(body, "tiny", m.key, "semi")
    m.price:SetWidth(BOOK_PRICE)
    m.price:SetJustifyH("RIGHT")
    m.line = body:CreateTexture(nil, "ARTWORK")
    m.line:SetColorTexture(core.color(m.key, 0.9))
    m.name = ui.Text(body, "tiny", m.key, "semi")
    m.name:SetJustifyH("LEFT")
    m.name:SetText(MARK[k].name)
    m.sum = ui.Text(body, "tiny", m.key, "medium")
    m.sum:SetWidth(BOOK_SUM)
    m.sum:SetJustifyH("RIGHT")
    m.tint:Hide(); m.line:Hide()
    t.marks[k] = m
  end

  -- the state of this item's snipe: two lines of text, nothing to press - the
  -- one action button for all items is below the tiles
  t.action = {}
  t.foot = body:CreateTexture(nil, "ARTWORK")
  t.foot:SetPoint("BOTTOMLEFT", 8, 22)
  t.foot:SetPoint("BOTTOMRIGHT", -8, 22)
  t.foot:SetHeight(1)
  t.foot:SetColorTexture(core.color("border", 1))
  t.action.big = ui.Text(body, "small", "muted", "semi")
  t.action.big:SetPoint("BOTTOMLEFT", 8, 6)
  t.action.big:SetJustifyH("LEFT")
  t.action.small = ui.Text(body, "tiny", "sub")
  t.action.small:SetPoint("BOTTOMRIGHT", -8, 7)
  t.action.small:SetJustifyH("RIGHT")
  t.action.small:SetWordWrap(false)
  -- in place of the small line: the market far above Fair
  t.action.wash = body:CreateTexture(nil, "BACKGROUND")
  t.action.wash:SetPoint("BOTTOMLEFT", 1, 1)
  t.action.wash:SetPoint("BOTTOMRIGHT", -1, 1)
  t.action.wash:SetHeight(21)
  t.action.wash:SetColorTexture(core.color("accent", 0.22))
  t.action.warn = ui.Text(body, "small", "accent", "semi")
  t.action.warn:SetPoint("BOTTOMRIGHT", -8, 6)
  t.action.warn:SetJustifyH("RIGHT")
  t.action.warn:SetWordWrap(false)
  t.action.wash:Hide(); t.action.warn:Hide()
  buildGrip(t)
  return t
end

-- The strip below the tiles: the one action button for all items. It stays at
-- its place and turns to the item whose snipe armed first.
local layoutFeed, paintFeed

local DECK_TALL = 76                            -- from this height on with numbers and labels
local CHIPS = 6                                -- armed items shown beside the button
local STATS = { { "low", "LOWEST" }, { "bags", "IN BAGS" }, { "buy", "BUY TO" }, { "sell", "SELL FROM" } }

-- an armed item that waits: a click puts it on the button, the rest is as on
-- every Midas page
local function buildChip(parent)
  local core = S.core
  local c = CreateFrame("Button", nil, parent)
  c:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  c.bg = c:CreateTexture(nil, "BACKGROUND")
  c.bg:SetAllPoints()
  c.bg:SetColorTexture(core.color("bg2", 1))
  c.bar = c:CreateTexture(nil, "BORDER")
  c.bar:SetPoint("BOTTOMLEFT", 0, 0)
  c.bar:SetPoint("BOTTOMRIGHT", 0, 0)
  c.bar:SetHeight(2)
  c.icon = c:CreateTexture(nil, "ARTWORK")
  c.icon:SetSize(18, 18)
  c.icon:SetPoint("TOPLEFT", 3, -2)
  c.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  c.text = ui.Text(c, "tiny", "text", "semi")
  c.text:SetJustifyH("LEFT")
  c.text:SetWordWrap(false)
  c:SetScript("OnEnter", function(self)
    self.bg:SetColorTexture(core.color("borderlt", 1))
    if not self.id then return end
    core.itemTip(self, self.id, self.icon)
    if GameTooltip then
      GameTooltip:AddLine("Click: this item goes on the button next.", 0.82, 0.85, 0.92, true)
      GameTooltip:Show()
    end
  end)
  c:SetScript("OnLeave", function(self)
    self.bg:SetColorTexture(core.color("bg2", 1))
    ui.HideTip()
  end)
  c:SetScript("OnClick", function(self, mouse)
    if not self.id then return end
    if mouse == "RightButton" then core.itemClick(self.id, mouse); return end
    if core.modClick(self.id) then return end
    ui.HideTip()
    core.serve(self.id)
  end)
  c:Hide()
  return c
end

local function buildDeck(panel)
  local core = S.core
  deck = ui.Surface(panel, "bg0", "borderlt")
  deck:SetHeight(DECK_H)
  -- the state as a line along the top, as on the terminals
  deck.strip = deck:CreateTexture(nil, "ARTWORK")
  deck.strip:SetPoint("TOPLEFT", 1, -1)
  deck.strip:SetPoint("TOPRIGHT", -1, -1)
  deck.strip:SetHeight(2)

  deck.btn = core.actionButton(deck, 440, DECK_H - 10, "MidasSnipeTermAction")
  deck.btn:SetPoint("CENTER", 0, 0)
  deck.btn:SetScript("OnClick", function() core.press() end)
  local glow = deck.btn:CreateTexture(nil, "BORDER")
  glow:SetPoint("TOPLEFT", 1, -1)
  glow:SetPoint("BOTTOMRIGHT", -1, 1)
  glow:SetColorTexture(1, 1, 1, 0.05)
  glow:Hide()
  deck.btn:SetScript("OnEnter", function() glow:Show() end)
  deck.btn:SetScript("OnLeave", function() glow:Hide() end)

  -- left: the item the button serves, as on every Midas page
  local ib = CreateFrame("Button", nil, deck)
  deck.item = ib
  ib:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  ib:SetScript("OnEnter", function(self) if deck.id then core.itemTip(self, deck.id, deck.icon) end end)
  ib:SetScript("OnLeave", function() ui.HideTip() end)
  ib:SetScript("OnClick", function(_, mouse) if deck.id then core.itemClick(deck.id, mouse) end end)
  deck.frame = ib:CreateTexture(nil, "BORDER")
  deck.frame:SetColorTexture(core.color("borderlt", 1))
  deck.icon = ib:CreateTexture(nil, "ARTWORK")
  deck.icon:SetPoint("LEFT", 1, 0)
  deck.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  deck.frame:SetPoint("TOPLEFT", deck.icon, "TOPLEFT", -1, 1)
  deck.frame:SetPoint("BOTTOMRIGHT", deck.icon, "BOTTOMRIGHT", 1, -1)
  deck.name = ui.Text(ib, "body", "text", "semi")
  deck.name:SetJustifyH("LEFT")
  deck.name:SetWordWrap(false)
  deck.line = ui.Text(ib, "tiny", "sub")           -- the low strip: one line of numbers
  deck.line:SetJustifyH("LEFT")
  deck.line:SetWordWrap(false)
  deck.stats = {}
  for i, s in ipairs(STATS) do
    local st = { head = ui.Text(ib, "tiny", "muted", "medium"), val = ui.Text(ib, "small", "text", "medium") }
    st.head:SetText(s[2])
    for _, fs in pairs(st) do
      fs:SetJustifyH("LEFT")
      fs:SetWordWrap(false)
    end
    deck.stats[i] = st
  end

  -- right: the armed items that wait, and what a press does
  deck.head = ui.Text(deck, "tiny", "muted", "medium")
  deck.head:SetJustifyH("LEFT")
  deck.none = ui.Text(deck, "small", "muted")
  deck.none:SetJustifyH("LEFT")
  deck.none:SetWordWrap(false)
  deck.fit = 0                           -- chips there is room for, set with the layout
  deck.chips = {}
  for i = 1, CHIPS do deck.chips[i] = buildChip(deck) end
  deck.hint = ui.Text(deck, "tiny", "muted")
  deck.hint:SetJustifyH("LEFT")
  deck.hint:SetWordWrap(true)
  deck.hint:SetSpacing(2)
end

-- the strip and its button grow with the room: big on the full screen. sw is
-- the room at each side of the button.
local function shapeDeck(dh, bw, sw)
  -- another font or text size gave the labels their base size back
  local f0, s0 = deck.btn.big:GetFont()
  if deck.dh == dh and deck.bw == bw and deck.sw == sw and deck.bigF == f0 and abs((s0 or 0) - (deck.bigS or 0)) < 0.1 then return end
  deck.dh, deck.bw, deck.sw = dh, bw, sw
  local tall = dh >= DECK_TALL
  deck.tall = tall
  local b = deck.btn
  deck:SetHeight(dh)
  b:SetSize(bw, dh - 10)
  local size = dh >= 110 and 30 or (dh >= 80 and 24 or 17)
  local file, _, flags = b.big:GetFont()
  if file then b.big:SetFont(file, size, flags or "") end
  deck.bigF, deck.bigS = file, size
  local f2, _, fl2 = b.small:GetFont()
  if f2 then b.small:SetFont(f2, dh >= 80 and 13 or 11, fl2 or "") end
  b.big:ClearAllPoints()
  b.big:SetPoint("CENTER", 0, dh >= 80 and 10 or 8)
  b.small:ClearAllPoints()
  b.small:SetPoint("TOP", b, "CENTER", 0, dh >= 80 and -(size / 2) + 2 or -3)
  b.small:SetWidth(bw - 16)
  deck.two = dh >= 92                    -- room for a second small line
  b.small:SetWordWrap(deck.two)

  -- left
  local isz = tall and min(56, dh - 26) or 32
  local tx = isz + (tall and 14 or 10)
  local tw = max(40, sw - 12 - tx - 12)
  deck.item:ClearAllPoints()
  deck.item:SetPoint("LEFT", 12, 0)
  deck.item:SetSize(tx + tw, isz + 2)
  deck.icon:SetSize(isz, isz)
  local nf, _, nfl = deck.name:GetFont()
  if nf then deck.name:SetFont(nf, tall and 16 or 12, nfl or "") end
  deck.name:ClearAllPoints()
  deck.name:SetPoint("TOPLEFT", tx, tall and -1 or -3)
  deck.name:SetWidth(tw)
  deck.line:ClearAllPoints()
  deck.line:SetPoint("TOPLEFT", tx, -20)
  deck.line:SetWidth(tw)
  deck.line:SetShown(not tall)
  local n = tall and max(1, min(#STATS, floor(tw / 84))) or 0
  local cw = n > 0 and min(110, floor(tw / n)) or 0
  for i, st in ipairs(deck.stats) do
    for k, fs in pairs(st) do
      fs:ClearAllPoints()
      fs:SetPoint("TOPLEFT", tx + (i - 1) * cw, k == "head" and -24 or -37)
      fs:SetWidth(max(1, cw - 6))
      fs:SetShown(i <= n)
      if k == "val" then
        local vf, _, vfl = fs:GetFont()
        if vf then fs:SetFont(vf, 12, vfl or "") end
      end
    end
  end

  -- right
  local rx, rw = sw + bw + 14, max(40, sw - 26)
  local y = tall and -max(6, floor((dh - 66) / 2)) or -6
  local ch, step = 22, 28
  if tall then ch, step = 28, 108 end
  deck.head:ClearAllPoints()
  deck.head:SetPoint("TOPLEFT", rx, y)
  deck.head:SetShown(tall)
  if tall then y = y - 17 end
  deck.fit = max(1, min(CHIPS, floor((rw + 6) / step)))
  for i, c in ipairs(deck.chips) do
    c:ClearAllPoints()
    c:SetPoint("TOPLEFT", deck, "TOPLEFT", rx + (i - 1) * step, y)
    c:SetSize(step - (tall and 6 or 4), ch)
    c.icon:SetSize(tall and 22 or 18, tall and 22 or 18)
    c.text:ClearAllPoints()
    c.text:SetPoint("TOPLEFT", 31, -8)
    c.text:SetPoint("RIGHT", -3, 0)
    c.text:SetShown(tall)
  end
  deck.none:ClearAllPoints()
  deck.none:SetPoint("TOPLEFT", rx, y - 5)
  deck.none:SetWidth(rw)
  deck.hint:ClearAllPoints()
  deck.hint:SetPoint("TOPLEFT", rx, y - ch - (tall and 8 or 6))
  deck.hint:SetWidth(rw)
  deck.hint:SetMaxLines(dh >= 100 and 2 or 1)
end

-- what a press does now, and what else presses the button
local function deckHint(mode, waiting, big)
  local core = S.core
  local key, by = core.key(), nil
  if key and #key > 12 then key = "Hotkey" end
  if core.wheel() then by = key and ("Wheel or " .. key) or "Mouse wheel" else by = key end
  if by then by = by .. ": one step on the button" end
  local what
  if waiting > 0 then what = deck.tall and "Click an item to put it on the button first" or "Click one to take it first"
  elseif mode == "wait" and big and big:find("^CHECK %d") then what = deck.tall and "A press buys the batch if it is cheap enough" or "Press: buy if cheap enough"
  elseif mode == "wait" then what = deck.tall and "A press while watching looks at the market at once" or "Press: look again now" end
  if by and what and deck.tall then return by .. DOT .. what end
  return by or what or ""
end

local function paintDeck()
  local core = S.core
  local id, mode, big, small = core.leadFace()
  local r = id and core.runOf(id) or nil
  if not id then small = (#core.runs() > 0) and small or "Start a terminal - the button arms by itself." end
  local note = firstLine(small)
  -- the limits stand beside the button; any other second line is news
  local more = deck.two and type(small) == "string" and small:match("\n(.+)$")
  if more and not more:find("^your limits: ") and not more:find("^auto: ") then note = note .. "\n" .. more end
  core.paintButton(deck.btn, mode, big, note)
  deck.strip:SetColorTexture(core.color(STRIP[mode] or "border", mode == "off" and 0 or 1))

  deck.id = id
  deck.icon:SetShown(id ~= nil)
  deck.frame:SetShown(id ~= nil)
  deck.item:EnableMouse(id ~= nil)
  local val = { "-", "-", "-", "-" }
  if id then
    deck.icon:SetTexture(core.itemIcon(id))
    deck.name:SetText(core.itemName(id))
    local buy, sell = core.limits(id)
    local bags, low = core.bagStock(id), r and r.low
    if low then val[1] = L.Money(low) end
    val[2] = tostring(bags)
    if buy > 0 then val[3] = L.Money(buy) end
    if sell > 0 then val[4] = L.Money(sell) end
    deck.line:SetText((low and ("low " .. L.Money(low) .. " \194\183 ") or "") .. bags .. " in bags")
    deck.stats[1].val:SetTextColor(core.color(low and buy > 0 and low <= buy and "green" or "text"))
    deck.stats[2].val:SetTextColor(core.color(bags > 0 and "text" or "muted"))
    deck.stats[3].val:SetTextColor(core.color(buy > 0 and "green" or "muted"))
    deck.stats[4].val:SetTextColor(core.color(sell > 0 and "red" or "muted"))
  else
    deck.name:SetText("")
    deck.line:SetText("")
  end
  for i, st in ipairs(deck.stats) do
    st.val:SetText(id and val[i] or "")
    st.head:SetText(id and STATS[i][2] or "")
  end

  local q = core.queue()
  for i, c in ipairs(deck.chips) do
    local w = i <= deck.fit and q[i] or nil
    c.id = w and w.id or nil
    if w then
      local m, what = core.face(w.id)
      c.icon:SetTexture(core.itemIcon(w.id))
      c.text:SetText(what)
      c.text:SetTextColor(core.color(STATE[m] or "sub"))
      c.bar:SetColorTexture(core.color(STRIP[m] or "borderlt", 1))
    end
    c:SetShown(w ~= nil)
  end
  deck.head:SetText("NEXT IN LINE" .. (#q > 0 and (DOT .. #q) or ""))
  deck.none:SetShown(#q == 0)
  deck.none:SetText(deck.tall and "Nothing waits. The button turns to the next item by itself." or "No other item is armed")
  deck.hint:SetText(deckHint(mode, #q, big))
end

-- the size the terminals have: the tab, or the whole screen
local function area()
  local w, h
  if isFull and full then
    w, h = full:GetWidth(), full:GetHeight()
    if type(w) ~= "number" or w < 600 then w = (GetScreenWidth and GetScreenWidth()) or 1600 end
    if type(h) ~= "number" or h < 300 then h = (GetScreenHeight and GetScreenHeight()) or 900 end
    return w - 16, h - FULL_TOP - 8
  end
  w, h = root:GetWidth(), root:GetHeight()
  if type(w) ~= "number" or w < 600 then w = 952 end
  if type(h) ~= "number" or h < 300 then h = 440 end
  return w, h
end

-- Full screen: the terminals move onto a frame of their own that covers the
-- screen, and back. Leaving the tab leaves the full screen.
function P.SetFull(on)
  on = on and true or false
  if not (host and root) or on == isFull then return end
  if on and not (shown and view == "term" and S.core.enabled()) then return end
  if on and not full then
    full = ui.Surface(UIParent, "bg0", "border")
    full:SetAllPoints(UIParent)
    -- above the chat and its handles; Midas' menus and the tooltips stay on top
    full:SetFrameStrata("FULLSCREEN")
    full:SetFrameLevel(10)
    full:SetToplevel(true)
    full:EnableMouse(true)
    full:EnableMouseWheel(true)
    full.cover = full:CreateTexture(nil, "BACKGROUND", nil, -8)
    full.cover:SetAllPoints()
    full.cover:SetColorTexture(S.core.color("bg0", 1))
    full:SetBackdropColor(S.core.color("bg0", 1))
    full.band = full:CreateTexture(nil, "ARTWORK")
    full.band:SetPoint("TOPLEFT", 1, -1)
    full.band:SetPoint("TOPRIGHT", -1, -1)
    full.band:SetHeight(FULL_TOP - 8)
    full.band:SetColorTexture(S.core.color("accent", 0.14))
    full.title = label(full, "body", "accent", "semi", 16, -7, "MIDAS LIVE SNIPE")
    full.sub = ui.Text(full, "small", "sub")
    full.sub:SetPoint("LEFT", full.title, "RIGHT", 14, 0)
    full.sub:SetText("TERMINALS" .. DOT .. "the auction house stays open behind this screen" .. DOT .. "Esc leaves this screen only")
    full:Hide()
    -- Esc closes this screen and nothing else: the key is taken here, every
    -- other key goes on to the game. In combat the game does not let a frame
    -- hold a key back; Esc then does what it does without this screen.
    _G.MidasSnipeFull = full
    full:SetScript("OnHide", function() if isFull then P.SetFull(false) end end)
    full:SetScript("OnKeyDown", function(self, key)
      if InCombatLockdown and InCombatLockdown() then return end
      if key == "ESCAPE" then
        self:SetPropagateKeyboardInput(false)
        P.SetFull(false)
      else
        self:SetPropagateKeyboardInput(true)
      end
    end)
    if not (InCombatLockdown and InCombatLockdown()) then
      full:EnableKeyboard(true)
      full:SetPropagateKeyboardInput(true)
    end
  end
  isFull = on
  host:ClearAllPoints()
  if on then
    host:SetParent(full)
    host:SetPoint("TOPLEFT", full, "TOPLEFT", 8, -FULL_TOP)
    host:SetPoint("BOTTOMRIGHT", full, "BOTTOMRIGHT", -8, 8)
    full:Show()
  else
    host:SetParent(root)
    host:SetAllPoints(root)
    full:Hide()
  end
  bar.full.text:SetText(on and "Exit full screen" or "Full screen")
  bar.full:SetWidth(on and 116 or 84)
  S.core.syncWheel()
  P.Refresh()
end

function P.Full() return isFull end

-- the action button of the terminals is on screen
function P.ButtonShown()
  return shown and deck ~= nil and view == "term" and S.core.enabled()
end

local function layoutBar(on, w)
  if not bar then return end
  bar:SetShown(on)
  if bar.input then
    local use = on and view == "term"
    if not use and bar.input:IsShown() then addClose() end
    bar.input:SetShown(use)
    -- the full screen has no view switch: the field takes its place
    bar.input:ClearAllPoints()
    if bar.seg and not isFull then bar.input:SetPoint("LEFT", bar.seg.frame, "RIGHT", 10, 0)
    else bar.input:SetPoint("LEFT", 0, 0) end
  end
  if not on then return end
  local core = S.core
  bar:ClearAllPoints()
  bar:SetPoint("TOPLEFT", PAD, -PAD)
  bar:SetWidth(w - 2 * PAD)
  local term = view == "term"
  local open = core.ahOpen()
  local c = core.cand()
  local canAdd = term and open and c ~= nil and #core.slots() < core.maxSlots
  if canAdd then
    for _, id in ipairs(core.slots()) do
      if id == c.id then canAdd = false; break end
    end
  end
  bar.add:SetShown(canAdd)
  bar.startAll:SetShown(term and open and #core.slots() > #core.runs())
  bar.stopAll:SetShown(term and #core.runs() > 0)
  bar.full:SetShown(term)
  if bar.seg then bar.seg.frame:SetShown(not isFull) end
  bar.status:ClearAllPoints()
  if bar.input then
    bar.status:SetPoint("LEFT", bar.input, "RIGHT", 10, 0)
  elseif bar.seg then
    bar.status:SetPoint("LEFT", bar.seg.frame, "RIGHT", 12, 0)
  else
    bar.status:SetPoint("LEFT", 0, 0)
  end
  bar.status:SetPoint("RIGHT", canAdd and bar.add or bar.startAll, "LEFT", -10, 0)
  bar.status:SetShown(term)
  bar.status:SetText(statusLine(bar.cap))
end

-- A field's name steps back in size before it is cut off.
local function fitLabel(row)
  local fs = row and row.label
  if not fs then return end
  local file, size, flags = fs:GetFont()
  local w = (fs.GetUnboundedStringWidth or fs.GetStringWidth)(fs)
  if not file or type(size) ~= "number" or type(w) ~= "number" or w <= row.labelW then return end
  fs:SetFont(file, max(9, floor(size * row.labelW / w * 2) / 2), flags or "")
end

-- The three quantity fields share one line on every tile width: a tile too
-- narrow for the line as drawn gets smaller fields, a still narrower one short
-- names as well. No field ever drops out.
local function fitQty(t, tw)
  local file, size, flags = t.bookNote:GetFont()    -- the font the names start from
  if t.qtyW == tw and t.qtySize == size and t.qtyFont == file then return end
  t.qtyW, t.qtySize, t.qtyFont = tw, size, file
  local names, labels, boxes, gaps
  if tw >= LEAST_W then
    names = { "Post qty", "Buy qty", "Min qty" }
    labels = { LOT_ROW.label, MOST_ROW.label, MOST_ROW.label }
    boxes = { LOT_ROW.boxes[1], MOST_ROW.boxes[1], MOST_ROW.boxes[1] }
    gaps = { 4, 6, 0 }
  else
    local full = tw >= QTY_FULL
    names = full and { "Post qty", "Buy qty", "Min qty" } or { "Post", "Buy", "Min" }
    labels = full and { 50, 46, 46 } or { 28, 25, 25 }
    local w = min(MOST_ROW.boxes[1], floor((tw - 16 - 8 - labels[1] - labels[2] - labels[3]) / 3))
    boxes = { w, w, w }
    gaps = { 4, 4, 0 }
  end
  local x = 8
  for i, row in ipairs({ t.lot, t.most, t.least }) do
    local fs = row.label
    if file and size then fs:SetFont(file, size, flags or "") end
    fs:SetText(names[i])
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", x, -78)
    fs:SetWidth(labels[i] - 2)
    row.labelW = labels[i] - 2
    fitLabel(row)
    row.box:ClearAllPoints()
    row.box:SetPoint("TOPLEFT", x + labels[i], -73)
    row.box:SetWidth(boxes[i])
    row:Fit()
    x = x + labels[i] + boxes[i] + gaps[i]
  end
  -- the unit letter of Post qty needs a wide field
  local wide = boxes[1] >= LOT_ROW.boxes[1]
  t.lot.unit:SetShown(wide)
  t.lot.boxes[1]:SetPoint("RIGHT", wide and -15 or -5, 0)
end

-- The texts follow Midas' "Text size" setting, so the book's rows and its head
-- follow the texts: at 100 % a pitch of 12 below a head of 12, as drawn above.
local function measureBook()
  local t = tiles[1]
  if not t then return end
  local _, row = t.book[1].price:GetFont()
  local _, head = t.bookHead:GetFont()
  if type(row) ~= "number" or type(head) ~= "number" then return end
  local step = max(12, math.ceil(row * 12 / 11))
  local y = BOOK_HEAD + max(12, math.ceil(head) + 2)
  if step == BOOK_STEP and y == BOOK_Y then return end
  BOOK_STEP, BOOK_Y = step, y
  for _, tile in ipairs(tiles) do
    tile.rule:ClearAllPoints()
    tile.rule:SetPoint("TOPLEFT", 8, 2 - BOOK_Y)
    tile.rule:SetPoint("TOPRIGHT", -8, 2 - BOOK_Y)
    tile.bookNote:ClearAllPoints()
    tile.bookNote:SetPoint("TOPLEFT", 8, -BOOK_Y)
    tile.drop:SetWidth(floor(140 * step / 12))
    tile.drop.note:ClearAllPoints()
    tile.drop.note:SetPoint("TOP", 0, -3 - step)
    fitLabel(tile.buy); fitLabel(tile.sell); fitLabel(tile.lot); fitLabel(tile.most); fitLabel(tile.least)
  end
end

local function layoutTiles(on, w, h)
  local core = S.core
  if not on then
    layoutFeed(0, 0)
    for _, t in ipairs(tiles) do t:Hide() end
    if deck then deck:Hide() end
    return
  end
  measureBook()
  local slots = core.slots()
  local dh = DECK_H
  if isFull then dh = max(76, min(130, floor(h * 0.11))) end
  local room = h - PAD - TOP - PAD - dh - GAP
  local cols, rows, cap, tw, th, x0
  -- a column at the right for gold and budget, the bags, the finder and the
  -- log - in the window as on the full screen
  local fw = 0
  if w >= 2 * TILE_W + 280 then fw = max(isFull and 260 or 240, min(380, floor(w * (isFull and 0.19 or 0.22)))) end
  local wFull = w
  if fw > 0 then w = w - fw - GAP end
  -- on the full screen the button strip spans the screen; in the window it
  -- ends where the column begins, and the column runs down to the bottom
  local dw = (isFull and wFull or w) - 2 * PAD
  local bw = min(440, max(240, floor(dw * 0.42)))
  if isFull then bw = max(440, min(900, floor(wFull * 0.46))) end
  shapeDeck(dh, bw, floor((dw - bw) / 2))
  layoutFeed(fw, isFull and room or (room + GAP + dh))
  do
    -- The board belongs to the items on it (an empty board shows one free
    -- terminal that says how an item gets here): the grid that gives their
    -- books the most room wins, in any window and on any screen size.
    local want = min(core.maxSlots, #tiles, max(1, #slots))
    local tallest = max(TILE_H, BOOK_Y + BOOK_FOOT + BOOK_MAX * BOOK_STEP)
    local best
    for c = 1, want do
      local rws = math.ceil(want / c)
      local cw = floor((w - 2 * PAD - (c - 1) * GAP) / c)
      local ch = floor((room - (rws - 1) * GAP) / rws)
      if cw >= TILE_W and ch >= TILE_H then
        local score = min(cw, TILE_WIDE) * min(ch, tallest)
        if not best or score > best.score then
          best = { score = score, cols = c, rows = rws, cw = cw, ch = ch }
        end
      end
    end
    if best then
      cols, rows, cap = best.cols, best.rows, want
      tw, th = min(best.cw, TILE_WIDE), min(best.ch, tallest)
    end
  end
  if not cols then
    cols = max(1, floor((w - 2 * PAD + GAP) / (TILE_W + GAP)))
    rows = max(1, floor((room + GAP) / (TILE_H + GAP)))
    rows = min(rows, math.ceil(core.maxSlots / cols))
    cap = min(core.maxSlots, cols * rows, #tiles, max(1, #slots))
    tw = floor((w - 2 * PAD - (cols - 1) * GAP) / cols)
    -- room left over makes the tiles taller: more offers per book
    th = max(TILE_H, min(isFull and TILE_FULL or TILE_TALL, floor((room - (rows - 1) * GAP) / rows)))
  end
  -- a grid narrower than the screen sits in its middle
  x0 = PAD + max(0, floor((w - 2 * PAD - cols * tw - (cols - 1) * GAP) / 2))
  local nBook = max(1, min(BOOK_MAX, floor((th - BOOK_Y - BOOK_FOOT) / BOOK_STEP)))
  bar.cap = cap
  local firstFree = true
  local c = core.cand()
  for i, t in ipairs(tiles) do
    if i > cap then
      t:Hide()
    else
      local col, row = (i - 1) % cols, floor((i - 1) / cols)
      t:ClearAllPoints()
      t:SetPoint("TOPLEFT", x0 + col * (tw + GAP), -(PAD + TOP + row * (th + GAP)))
      t:SetSize(tw, th)
      t.nBook, t.tw = nBook, tw
      t:Show()
      local id = slots[i]
      t.id = id
      t.body:SetShown(id ~= nil)
      t.free:SetShown(id == nil)
      t.freeHint:SetShown(id == nil and firstFree)
      if id then
        t.icon:SetTexture(core.itemIcon(id))
        t.name:SetText(core.itemName(id))
        -- the fields follow the saved limits, never the typing
        local buy, sell = core.limits(id)
        local typing = (t.buy.focus or 0) > 0 or (t.sell.focus or 0) > 0
        local lot = core.lot(id) or 0
        if t.shownId ~= id or ((t.lot.focus or 0) == 0 and t.vLot ~= lot) then
          t.vLot = lot
          t.lot:Set(lot)
        end
        local most = core.most(id) or 0
        if t.shownId ~= id or ((t.most.focus or 0) == 0 and t.vMost ~= most) then
          t.vMost = most
          t.most:Set(most)
        end
        fitQty(t, tw)
        local least = core.least(id) or 0
        if t.shownId ~= id or ((t.least.focus or 0) == 0 and t.vLeast ~= least) then
          t.vLeast = least
          t.least:Set(least)
        end
        if t.shownId ~= id or (not typing and (t.vBuy ~= buy or t.vSell ~= sell)) then
          t.shownId, t.vBuy, t.vSell = id, buy, sell
          t.buy:Set(buy)
          t.sell:Set(sell)
        end
      else
        t.shownId, t.on, t.autoOn = nil, nil, nil
        paintFocus(t, nil)
        t.strip:SetColorTexture(1, 1, 1, 0)
        if firstFree then
          firstFree = false
          t.freeHint:SetWidth(tw - 20)
          if not core.ahOpen() then
            t.freeHint:SetText("Type an item's name into the field above and pick it. The terminals run while the auction house is open.")
          elseif c then
            t.freeHint:SetText("Type an item's name into the field above and pick it. Add open item puts " .. core.itemName(c.id) .. " here. Or pick Live Snipe this item in any item's menu.")
          else
            t.freeHint:SetText("Type an item's name into the field above and pick it. Or open an item in the auction house and press Add open item, or pick Live Snipe this item in any item's menu.")
          end
        end
      end
    end
  end
  bar.status:SetText(statusLine(cap))
  -- the action strip, right below the tiles
  deck:ClearAllPoints()
  deck:SetPoint("BOTTOMLEFT", PAD, PAD)       -- always at the same place
  deck:SetWidth(dw)
  deck:Show()
end

-- the buttons of all terminals: cheap, runs with every answer of the auction house
-- The log of the full screen: what was bought and posted, newest first, with
-- today's sums on top. It only reads what the module wrote down.
local feed, stock
local FEED_STEP = 14
local STOCK_MAX = 12

-- The gold of the character and the budget, running down with every purchase.
local purse
local PURSE_H = 118

local function paintPurse()
  if not (purse and purse:IsShown()) then return end
  local core = S.core
  local gold, budget, spent, left, used = core.purse()
  purse.gold:SetText(L.Money(gold))
  purse.spent:SetText(spent > 0 and L.Money(spent) or "nothing yet")
  -- the field follows the saved budget, never the typing
  if (purse.budget.focus or 0) == 0 and purse.vBudget ~= budget then
    purse.vBudget = budget
    purse.budget:Set(budget)
  end
  if budget > 0 then
    purse.leftHead:SetText("BUDGET LEFT")
    local rest = max(0, budget - (used or 0))
    purse.left:SetText(L.Money(rest) .. (left < rest and ("  (gold: " .. L.Money(left) .. ")") or ""))
    local share = max(0, min(1, rest / budget))
    purse.left:SetTextColor(core.color(share > 0.25 and "green" or (rest > 0 and "accent" or "red")))
    purse.fill:SetColorTexture(core.color(share > 0.25 and "green" or (rest > 0 and "accent" or "red"), 0.85))
    purse.fill:SetWidth(max(1, floor((purse.barW or 100) * share + 0.5)))
    purse.fill:SetShown(rest > 0)
    purse.track:Show()
  else
    purse.leftHead:SetText("CAN SPEND")
    purse.left:SetText(L.Money(left))
    purse.left:SetTextColor(core.color("green"))
    purse.fill:Hide()
    purse.track:Hide()
  end
end

local function layoutPurse(fw)
  local core = S.core
  if not purse then
    purse = ui.Surface(host, "bg0", "border")
    purse.band = purse:CreateTexture(nil, "BACKGROUND")
    purse.band:SetPoint("TOPLEFT", 1, -1)
    purse.band:SetPoint("TOPRIGHT", -1, -1)
    purse.band:SetHeight(23)
    purse.band:SetColorTexture(core.color("accent", 0.10))
    purse.title = label(purse, "small", "accent", "semi", 10, -7, "GOLD" .. DOT .. "BUDGET")
    local function row(y, head, color, weight)
      local h = label(purse, "tiny", "muted", "medium", 10, y - 1, head)
      local v = ui.Text(purse, "small", color, weight)
      v:SetPoint("TOPRIGHT", -10, y)
      v:SetJustifyH("RIGHT")
      return v, h
    end
    purse.gold = row(-31, "GOLD ON YOU", "accent", "semi")
    -- the budget is set here too: it counts with Enter or when the field is left
    purse.budget = core.moneyRow(purse, 10, -45, "Budget", function(c)
      purse.vBudget = c
      core.setBudget(c)
    end, { label = 64, boxes = { 58, 38, 38 } })
    purse.spent = row(-73, "SPENT THIS VISIT", "sub", "medium")
    purse.left, purse.leftHead = row(-88, "BUDGET LEFT", "green", "semi")
    purse.track = purse:CreateTexture(nil, "BORDER")
    purse.track:SetPoint("TOPLEFT", 10, -106)
    purse.track:SetPoint("TOPRIGHT", -10, -106)
    purse.track:SetHeight(4)
    purse.track:SetColorTexture(core.color("sub", 0.14))
    purse.fill = purse:CreateTexture(nil, "ARTWORK")
    purse.fill:SetPoint("TOPLEFT", 10, -106)
    purse.fill:SetHeight(4)
  end
  purse.barW = fw - 20
  purse:ClearAllPoints()
  purse:SetPoint("TOPRIGHT", host, "TOPRIGHT", -PAD, -(PAD + TOP))
  purse:SetSize(fw, PURSE_H)
  purse:Show()
  return PURSE_H
end

-- ===== the finder's filter ====================================================
-- A small window under the Filter button that was pressed - on the Results
-- view, on the board or on the dock's list. Every field counts with Enter or
-- when it is left, like the money fields of the terminals; empty = no condition.
local scout                   -- the finder's tile on the board
local pop
local POP_STEP, POP_LABEL = 27, 106
local POP_COIN = { 58, 42, 42 }          -- gold, silver, copper
local POP_MONEY = 58 + 42 + 42 + 2 * 3   -- a money field in all, 3 apart
local QUALITY = { { key = 0, label = "Any" }, { key = 1, label = "Common" }, { key = 2, label = "Uncommon" },
                  { key = 3, label = "Rare" }, { key = 4, label = "Epic" } }
local KIND_NAME = { trade = "Materials", use = "Consumables", other = "Other" }

-- the button names the conditions set and turns gold with them
function P.FilterFace(b)
  local n = S.core.filterOn()
  b.text:SetText(n > 0 and ("Filter: " .. n) or "Filter")
  b.text:SetTextColor(S.core.color(n > 0 and "accent" or "text"))
end

local function countFilter()
  if not (pop and pop:IsShown()) then return end
  local n, why, missing = S.core.filterCount()
  if not n then
    pop.note:SetText(why or "")
  else
    pop.note:SetText(n .. (n == 1 and " item" or " items") .. " of your newest scan to look at"
      .. ((missing or 0) > 0 and (DOT .. missing .. " still loading") or "."))
    -- the client loads what it did not know: counted again in a moment
    if (missing or 0) > 0 and pop.tries < 6 and C_Timer then
      pop.tries = pop.tries + 1
      local turn = pop.turn
      C_Timer.After(2, function() if pop.turn == turn then countFilter() end end)
    end
  end
end

local function fillFilter()
  local f = S.core.filter()
  for key, row in pairs(pop.fields) do
    if (row.focus or 0) == 0 then row:Set(tonumber(f[key]) or 0) end
  end
  if not pop.name.edit:HasFocus() then pop.name.edit:SetText(type(f.text) == "string" and f.text or "") end
  pop.quality:Select(tonumber(f.quality) or 0)
  for key, cb in pairs(pop.kinds) do
    cb:SetChecked(not (type(f.hide) == "table" and f.hide[key] == true))
  end
  pop.reset:SetShown(S.core.filterOn() > 0)
end

local function setFilter(key, value)
  S.core.setFilter(key, value)
  pop.turn, pop.tries = pop.turn + 1, 0
  if pop.owner then P.FilterFace(pop.owner) end
  fillFilter()
  countFilter()
end

local function buildFilter()
  local core = S.core
  pop = ui.Surface(UIParent, "bg0", "borderlt")
  pop.turn, pop.tries, pop.fields, pop.kinds = 0, 0, {}, {}
  pop:SetClampedToScreen(true)
  pop:EnableMouse(true)
  pop:Hide()
  pop.title = label(pop, "small", "accent", "semi", 12, -9, "FINDER FILTER")
  local close = CreateFrame("Button", nil, pop)
  close:SetSize(20, 20)
  close:SetPoint("TOPRIGHT", -4, -4)
  close.text = ui.Text(close, 17, "sub", "medium")
  close.text:SetPoint("CENTER", 0, 0)
  close.text:SetText("\195\151")
  close:SetScript("OnEnter", function(self) self.text:SetTextColor(core.color("red")) end)
  close:SetScript("OnLeave", function(self) self.text:SetTextColor(core.color("sub")) end)
  close:SetScript("OnClick", function() pop:Hide() end)
  pop.close = close
  pop.reset = ui.Button(pop, "Clear all", 74, 18)
  pop.reset:SetPoint("TOPRIGHT", -30, -5)
  pop.reset:SetScript("OnClick", function()
    for _, row in pairs(pop.fields) do row:Unfocus() end
    pop.name.edit:ClearFocus()
    setFilter()
  end)

  -- the names set the first column: a larger text size makes it wider
  local lw = POP_LABEL
  local probe = ui.Text(pop, "small", "sub")
  probe:Hide()
  for _, str in ipairs({ "A find costs up to", "and earns at least", "Units listed from", "Required level" }) do
    probe:SetText(str)
    local w = (probe.GetUnboundedStringWidth or probe.GetStringWidth)(probe)
    if type(w) == "number" then lw = max(lw, math.ceil(w) + 10) end
  end
  local width = 12 + lw + POP_MONEY + 10 + 28 + POP_MONEY + 12

  local y = -34
  local function line(str)
    local fs = label(pop, "small", "sub", nil, 12, y - 5, str)
    y = y - POP_STEP
    return fs
  end
  -- from ... to, or a single number; units = a plain number, else gold, silver, copper
  local function fields(str, lo, hi, units)
    local function spec(w)
      return { label = w, boxes = units and { 58 } or POP_COIN, qty = units, bare = units }
    end
    local function set(key) return function(v) setFilter(key, (v or 0) > 0 and v or nil) end end
    pop.fields[lo or hi] = core.moneyRow(pop, 12, y, str, set(lo or hi), spec(lw))
    if lo and hi then
      pop.fields[hi] = core.moneyRow(pop, 12 + lw + (units and 58 or POP_MONEY) + 10, y, "to", set(hi), spec(28))
    end
    y = y - POP_STEP
  end

  local at = y
  line("Name")
  pop.name = ui.Input(pop, width - 24 - lw, 22, "cloth -silk", function() end)
  pop.name:SetPoint("TOPLEFT", 12 + lw, at)
  local eb = pop.name.edit
  local function named()
    local v = (eb:GetText() or ""):match("^%s*(.-)%s*$")
    if v ~= (core.filter().text or "") then setFilter("text", v ~= "" and v or nil) end
  end
  local row = { boxes = { eb } }
  function row:Unfocus() eb:ClearFocus() end
  eb:HookScript("OnEditFocusGained", function() core.watchField(row, true) end)
  eb:HookScript("OnEditFocusLost", function() core.watchField(row, false); named() end)
  eb:HookScript("OnEnterPressed", function(self) self:ClearFocus(); named() end)
  -- the x in the field empties it without the cursor ever being there
  if pop.name.clear then pop.name.clear:HookScript("OnClick", named) end

  fields("Item level", "ilvlMin", "ilvlMax", true)
  fields("Required level", "reqMin", "reqMax", true)
  fields("Market price", "priceMin", "priceMax")
  fields("Units listed from", "listedMin", nil, true)

  at = y
  line("Quality from")
  pop.quality = ui.Segment(pop, QUALITY, function(v) setFilter("quality", v > 0 and v or nil) end)
  pop.quality.frame:SetPoint("TOPLEFT", 12 + lw, at)

  at = y
  line("Kind")
  local before
  local kw = 0
  for _, key in ipairs(L.KINDS) do
    local cb = ui.Checkbox(pop, KIND_NAME[key], function(on)
      local hide = {}
      for k, v in pairs(core.filter().hide or {}) do hide[k] = v end
      hide[key] = not on and true or nil
      -- the last one stays: without any kind there is nothing to look for
      if hide.trade and hide.use and hide.other then hide[key] = nil end
      setFilter("hide", next(hide) ~= nil and hide or nil)
    end)
    if before then cb:SetPoint("LEFT", before, "RIGHT", 12, 0) else cb:SetPoint("TOPLEFT", 12 + lw, at - 2) end
    before = cb
    kw = kw + (tonumber(cb:GetWidth()) or 90) + 12
    pop.kinds[key] = cb
  end

  y = y - 6
  local rule = pop:CreateTexture(nil, "ARTWORK")
  rule:SetPoint("TOPLEFT", 12, y + 3)
  rule:SetPoint("TOPRIGHT", -12, y + 3)
  rule:SetHeight(1)
  rule:SetColorTexture(core.color("border", 1))
  y = y - 6
  fields("A find costs up to", nil, "spendMax")
  fields("and earns at least", "profitMin")
  pop.hint = label(pop, "tiny", "muted", nil, 12, y - 2,
    "Earns: its cheap units sold at the next regular price, after the 5% cut.")
  width = max(width, 12 + lw + kw, 12 + lw + (tonumber(pop.quality.frame:GetWidth()) or 0) + 12)
  pop:SetWidth(width)
  pop.hint:SetWidth(width - 24)
  fitLabel({ label = pop.hint, labelW = width - 24 })
  y = y - 18
  pop.note = label(pop, "small", "text", nil, 12, y - 2)
  pop.note:SetWidth(width - 24)
  pop:SetHeight(-y + 24)
  -- it goes with the view it was opened from
  pop:SetScript("OnHide", function(self) self.turn = self.turn + 1; self:Hide() end)
end

-- opens beside the button, a second press closes it
function P.Filter(owner)
  ui = ui or (type(MidasAPI.UI) == "table" and MidasAPI.UI) or nil
  if not (ui and ui.Input and ui.Segment and ui.Checkbox and S.core) then return end
  if pop and pop:IsShown() and pop.owner == owner then pop:Hide(); return end
  if pop then pop:Hide() end
  -- another text size since it was built: drawn anew
  local _, size = owner.text:GetFont()
  if not pop or pop.size ~= size then buildFilter(); pop.size = size end
  pop.owner = owner
  pop:SetParent(owner)
  pop:SetFrameStrata("FULLSCREEN_DIALOG")
  pop:ClearAllPoints()
  if owner == (scout and scout.filter) or owner == (finds and finds.filter) then
    -- left of the button; it moves up as far as it needs to stay inside the
    -- Midas window (or the full screen)
    local up, inside = 0, isFull and full or root
    local top, low = owner:GetTop(), inside and inside:GetBottom()
    if type(top) == "number" and type(low) == "number" then up = max(0, low + 2 - (top - pop:GetHeight())) end
    pop:SetPoint("TOPRIGHT", owner, "TOPLEFT", -6, up)
  else
    -- the dock's list: to the right of it, so that the dock stays free
    pop:SetPoint("TOPLEFT", owner:GetParent(), "TOPRIGHT", 4, 0)
  end
  pop.turn, pop.tries = pop.turn + 1, 0
  pop:Show()
  fillFilter()
  countFilter()
end

-- for offline tests
function P._filter() return pop end

local FILTER_TIP = { "Narrows what the finder looks at: name, level, market price, quality and kind, and what a find costs and earns.",
  "A number on the button counts the conditions that are set." }

-- The opportunity finder on the full screen: its switch, what it is doing and
-- its best finds. A click on a find puts the item on a terminal - it buys nothing.
local SCOUT_ROWS, SCOUT_H = 5, 146
local SCOUT_HEAD = SCOUT_H - SCOUT_ROWS * 14   -- the tile without a find

local function paintScout()
  if not (scout and scout:IsShown()) then return end
  local core = S.core
  local f = core.finder()
  local on = f.phase == "verify"
  scout.btn.text:SetText(on and "Stop finder" or "Start finder")
  P.FilterFace(scout.filter)
  scout.dot:SetColorTexture(core.color(on and "green" or "muted", 1))
  local line = core.finderLine(true)
  if line == "" then line = "Off. Start it and it watches the market for bait, round after round." end
  scout.status:SetText(line)
  for i, b in ipairs(scout.rows) do
    local d = i <= (scout.n or SCOUT_ROWS) and f.found[i] or nil
    b.data = d
    if d then
      b.icon:SetTexture(core.itemIcon(d.id))
      b.name:SetText(core.itemName(d.id))
      b.deal:SetText((d.qty or "?") .. " x " .. L.Money(d.top or d.low or 0) .. " / " .. L.Money(d.wall or 0))
      b:Show()
    else
      b:Hide()
    end
  end
end

local function layoutScout(fw, top, n)
  local core = S.core
  if not scout then
    scout = ui.Surface(host, "bg0", "border")
    scout.band = scout:CreateTexture(nil, "BACKGROUND")
    scout.band:SetPoint("TOPLEFT", 1, -1)
    scout.band:SetPoint("TOPRIGHT", -1, -1)
    scout.band:SetHeight(23)
    scout.band:SetColorTexture(core.color("accent", 0.10))
    scout.dot = scout:CreateTexture(nil, "ARTWORK")
    scout.dot:SetSize(7, 7)
    scout.dot:SetPoint("TOPLEFT", 10, -9)
    scout.title = label(scout, "small", "accent", "semi", 23, -7, "OPPORTUNITY FINDER")
    scout.btn = ui.Button(scout, "Start finder", 84, 18)
    scout.btn:SetPoint("TOPRIGHT", -5, -4)
    scout.btn:SetScript("OnClick", function()
      if core.finder().phase == "verify" then core.findStop() else core.findStart() end
      paintScout()
    end)
    scout.filter = ui.Button(scout, "Filter", 60, 18)
    scout.filter:SetPoint("TOPRIGHT", -5, -27)
    scout.filter:SetScript("OnClick", function(self) P.Filter(self) end)
    ui.HelpTip(scout.filter, "Finder filter", FILTER_TIP)
    scout.status = label(scout, "tiny", "sub", nil, 10, -30)
    scout.status:SetWordWrap(true)
    scout.status:SetJustifyH("LEFT")
    scout.status:SetHeight(39)
    scout.status:SetJustifyV("TOP")
    scout.rows = {}
    for i = 1, SCOUT_ROWS do
      local b = CreateFrame("Button", nil, scout)
      b:SetHeight(FEED_STEP)
      b:SetPoint("TOPLEFT", 6, -68 - (i - 1) * FEED_STEP)
      b:SetPoint("TOPRIGHT", -6, -68 - (i - 1) * FEED_STEP)
      b.hl = b:CreateTexture(nil, "BACKGROUND")
      b.hl:SetAllPoints()
      b.hl:SetColorTexture(1, 1, 1, 0.06)
      b.hl:Hide()
      b.icon = b:CreateTexture(nil, "ARTWORK")
      b.icon:SetSize(11, 11)
      b.icon:SetPoint("LEFT", 4, 0)
      b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
      b.name = ui.Text(b, "tiny", "text")
      b.name:SetPoint("LEFT", 21, 0)
      b.name:SetJustifyH("LEFT")
      b.name:SetWordWrap(false)
      b.deal = ui.Text(b, "tiny", "green", "medium")
      b.deal:SetPoint("RIGHT", -4, 0)
      b.deal:SetJustifyH("RIGHT")
      b:SetScript("OnEnter", function(self) self.hl:Show(); if self.data then core.itemTip(self, self.data.id, self.icon) end end)
      b:SetScript("OnLeave", function(self) self.hl:Hide(); ui.HideTip() end)
      b:SetScript("OnClick", function(self) if self.data and core.ahOpen() then core.pick(self.data) end end)
      b:Hide()
      scout.rows[i] = b
    end
  end
  scout:ClearAllPoints()
  scout:SetPoint("TOPRIGHT", host, "TOPRIGHT", -PAD, -(PAD + TOP + top))
  scout.n = n or SCOUT_ROWS
  local sh = SCOUT_HEAD + scout.n * FEED_STEP
  scout:SetSize(fw, sh)
  scout.status:SetWidth(fw - 20 - 66)
  fitLabel({ label = scout.title, labelW = fw - 23 - 84 - 11 })
  for _, b in ipairs(scout.rows) do b.name:SetWidth(max(40, fw - 21 - 130)) end
  scout:Show()
  return sh
end

-- what of the items on the board lies in the bags (what could be posted now)
local function paintStock()
  if not (stock and stock:IsShown()) then return end
  local core = S.core
  local slots = core.slots()
  stock.empty:SetShown(#slots == 0)
  for i, line in ipairs(stock.lines) do
    local id = slots[i]
    if id then
      local n = core.bagStock(id) or 0
      line.icon:SetTexture(core.itemIcon(id))
      line.icon:Show()
      line.name:SetText(core.itemName(id))
      line.name:SetTextColor(core.color(n > 0 and "text" or "muted"))
      line.qty:SetText(tostring(n))
      line.qty:SetTextColor(core.color(n > 0 and "accent" or "muted"))
    else
      line.icon:Hide()
      line.name:SetText(""); line.qty:SetText("")
    end
  end
end

-- returns the height it takes
local function layoutStock(fw, top)
  local core = S.core
  if not stock then
    stock = ui.Surface(host, "bg0", "border")
    stock.band = stock:CreateTexture(nil, "BACKGROUND")
    stock.band:SetPoint("TOPLEFT", 1, -1)
    stock.band:SetPoint("TOPRIGHT", -1, -1)
    stock.band:SetHeight(23)
    stock.band:SetColorTexture(core.color("accent", 0.10))
    stock.title = label(stock, "small", "accent", "semi", 10, -7, "IN YOUR BAGS")
    stock.empty = label(stock, "small", "muted", nil, 10, -31, "No items on the board.")
    stock.lines = {}
    for i = 1, STOCK_MAX do
      local y = -30 - (i - 1) * FEED_STEP
      local line = {}
      line.icon = stock:CreateTexture(nil, "ARTWORK")
      line.icon:SetSize(11, 11)
      line.icon:SetPoint("TOPLEFT", 10, y)
      line.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
      line.name = ui.Text(stock, "tiny", "text")
      line.name:SetPoint("TOPLEFT", 27, y)
      line.name:SetJustifyH("LEFT")
      line.name:SetWordWrap(false)
      line.qty = ui.Text(stock, "tiny", "accent", "semi")
      line.qty:SetPoint("TOPRIGHT", -10, y)
      line.qty:SetJustifyH("RIGHT")
      line.qty:SetWidth(50)
      stock.lines[i] = line
    end
  end
  local n = max(1, min(STOCK_MAX, #core.slots()))
  local sh = 30 + n * FEED_STEP + 6
  stock:ClearAllPoints()
  stock:SetPoint("TOPRIGHT", host, "TOPRIGHT", -PAD, -(PAD + TOP + top))
  stock:SetSize(fw, sh)
  for _, line in ipairs(stock.lines) do line.name:SetWidth(max(40, fw - 27 - 64)) end
  stock:Show()
  return sh
end

paintFeed = function()
  if not (feed and feed:IsShown()) then return end
  local core = S.core
  local d = core.book()
  local t = L.Totals(d.log, midnight())
  feed.buy:SetText(t.bq > 0 and (t.bq .. " for " .. L.Money(t.bt)) or "nothing yet")
  feed.post:SetText(t.pq > 0 and (t.pq .. " asking " .. L.Money(t.pt)) or "nothing yet")
  local f = core.finder()
  if f.phase == "verify" then
    feed.find:SetText("finder: " .. #f.found .. " found in " .. (f.net or 0) .. " items")
  else
    feed.find:SetText(#f.found > 0 and ("finder: " .. #f.found .. " found, stopped") or "finder: off")
  end
  local log = d.log or {}
  local tw = 0
  feed.empty:SetShown(#log == 0)
  for i, line in ipairs(feed.lines) do
    local e = i <= (feed.fit or 0) and log[#log - i + 1] or nil
    if type(e) == "table" then
      local buy = e.k == "b"
      local clock = MidasAPI and MidasAPI.FormatClock            -- as the game clock: 14:05 or 2:05pm
      line.time:SetText(clock and clock(e.t or 0, nil, true) or date("%H:%M", e.t or 0))
      tw = max(tw, textW(line.time, 30))
      line.kind:SetText(buy and "BUY" or "POST")
      line.kind:SetTextColor(core.color(buy and "green" or "red"))
      -- the price of one piece, where the entry holds more than one: in a
      -- column of its own, in a narrow tile ahead of the name
      local q = e.q or 0
      local one = q > 1 and L.Money(floor((e.c or 0) / q + 0.5)) or nil
      if one and not feed.each then
        line.what:SetText(q .. " @ " .. one .. "  " .. core.itemName(e.id))
      else
        line.what:SetText(q .. " x " .. core.itemName(e.id))
      end
      line.sum:SetText(L.Money(e.c or 0))
      line.each:SetText(feed.each and one and (one .. " ea") or "")
    else
      line.time:SetText(""); line.kind:SetText(""); line.what:SetText(""); line.sum:SetText("")
      line.each:SetText("")
    end
  end
  -- a wider time ("12:31pm") moves the two columns behind it, and only then
  local dx = max(0, math.ceil(tw) + 4 - 36)
  if dx ~= feed.dx then
    feed.dx = dx
    for i, line in ipairs(feed.lines) do
      local y = -84 - (i - 1) * FEED_STEP
      line.kind:SetPoint("TOPLEFT", 46 + dx, y)
      line.what:SetPoint("TOPLEFT", 80 + dx, y)
      line.what:SetWidth(max(40, (feed.nw or 40) - dx))
    end
  end
end

layoutFeed = function(fw, room)
  if fw <= 0 then
    if feed then feed:Hide() end
    if stock then stock:Hide() end
    if purse then purse:Hide() end
    if scout then scout:Hide() end
    return
  end
  local core = S.core
  local ph = layoutPurse(fw) + GAP
  local sh = ph + layoutStock(fw, ph) + GAP
  -- the finder gets its tile where there is room for the log too; in a low
  -- window it lists fewer finds, and the log gives way before the finder does
  local rest = room - sh
  local least = isFull and 150 or 100
  local n
  if rest >= SCOUT_H + GAP + least then
    n = SCOUT_ROWS
  elseif not isFull then
    n = floor((rest - GAP - least - SCOUT_HEAD) / FEED_STEP)
    if n < 1 then n = floor((rest - SCOUT_HEAD) / FEED_STEP) end
    if n < 0 then n = nil else n = min(SCOUT_ROWS, n) end
  end
  if n then
    sh = sh + layoutScout(fw, sh, n) + GAP
  elseif scout then
    scout:Hide()
  end
  room = room - sh
  if room < least and not isFull then
    if feed then feed:Hide() end
    return
  end
  if not feed then
    feed = ui.Surface(host, "bg0", "border")
    feed.band = feed:CreateTexture(nil, "BACKGROUND")
    feed.band:SetPoint("TOPLEFT", 1, -1)
    feed.band:SetPoint("TOPRIGHT", -1, -1)
    feed.band:SetHeight(23)
    feed.band:SetColorTexture(core.color("accent", 0.10))
    feed.title = label(feed, "small", "accent", "semi", 10, -7, "RESULTS" .. DOT .. "LIVE LOG")
    local bought = label(feed, "tiny", "muted", "medium", 10, -32, "BOUGHT TODAY")
    feed.buy = label(feed, "small", "green", "medium", 104, -31)
    feed.buy:ClearAllPoints()
    feed.buy:SetPoint("LEFT", bought, "RIGHT", 10, 0)
    label(feed, "tiny", "muted", "medium", 10, -47, "POSTED TODAY")
    feed.post = label(feed, "small", "red", "medium", 104, -46)
    feed.post:ClearAllPoints()
    feed.post:SetPoint("TOPLEFT", feed.buy, "TOPLEFT", 0, -15)
    feed.find = label(feed, "tiny", "sub", nil, 10, -62)
    feed.rule = feed:CreateTexture(nil, "ARTWORK")
    feed.rule:SetPoint("TOPLEFT", 8, -78)
    feed.rule:SetPoint("TOPRIGHT", -8, -78)
    feed.rule:SetHeight(1)
    feed.rule:SetColorTexture(core.color("border", 1))
    feed.empty = label(feed, "small", "muted", nil, 10, -86, "Purchases and posts of your presses appear here.")
    feed.empty:SetWordWrap(true)
    feed.lines = {}
  end
  feed:ClearAllPoints()
  feed:SetPoint("TOPRIGHT", host, "TOPRIGHT", -PAD, -(PAD + TOP + sh))
  feed:SetSize(fw, room)
  feed.empty:SetWidth(fw - 20)
  feed.fit = max(0, min(80, floor((room - 86 - 8) / FEED_STEP)))
  for i = #feed.lines + 1, feed.fit do
    local y = -84 - (i - 1) * FEED_STEP
    local line = {}
    line.time = label(feed, "tiny", "muted", nil, 10, y)
    line.kind = label(feed, "tiny", "green", "semi", 46, y)
    line.what = ui.Text(feed, "tiny", "text")
    line.what:SetPoint("TOPLEFT", 80, y)
    line.what:SetJustifyH("LEFT")
    line.what:SetWordWrap(false)
    line.sum = ui.Text(feed, "tiny", "sub")
    line.sum:SetPoint("TOPRIGHT", -10, y)
    line.sum:SetJustifyH("RIGHT")
    line.sum:SetWidth(74)
    line.each = ui.Text(feed, "tiny", "muted")
    line.each:SetPoint("TOPRIGHT", -88, y)
    line.each:SetJustifyH("RIGHT")
    line.each:SetWidth(70)
    feed.lines[i] = line
  end
  -- the price per piece gets a column of its own where the name keeps its room
  feed.each = fw - 80 - 74 - 14 - 74 >= 70
  local nw = fw - 80 - 74 - 14 - (feed.each and 74 or 0)
  feed.nw, feed.dx = nw, nil          -- paintFeed makes room for the time
  for _, line in ipairs(feed.lines) do
    line.what:SetWidth(max(40, nw))
    line.each:SetShown(feed.each)
  end
  feed:Show()
end

-- only: an item whose answer came while it alone is asked for (Snipe.lua, the
-- focus) - the action button and this item's tile are drawn, nothing else
-- changed. Without it everything is drawn.
function P.Paint(only)
  if not (shown and ui and bar and view == "term" and S.core.enabled()) then return end
  paintDeck()
  if not only then
    paintFeed()
    paintStock()
    paintPurse()
    paintScout()
  end
  for _, t in ipairs(tiles) do
    if t.id and t:IsShown() and (not only or t.id == only) then paintTile(t) end
  end
end

-- a second of the focus is gone: its terminal alone counts on
function P.Focus(id)
  if not (shown and ui and bar and view == "term" and S.core.enabled()) then return end
  for _, t in ipairs(tiles) do
    if t.id == id and t:IsShown() then paintFocus(t, S.core.focusLeft(id)) end
  end
end

-- the offer books: a moment after the buttons (only: this item's book alone)
function P.Books(only)
  if not (shown and ui and bar and view == "term" and S.core.enabled()) then return end
  for _, t in ipairs(tiles) do
    if t.id and t:IsShown() and (not only or t.id == only) then fillBook(t) end
  end
  bar.status:SetText(statusLine(bar.cap))
end

function P.SetView(v)
  v = (v == "results") and "results" or "term"
  if v == view and S.core.db().view == v then return end
  if v ~= "term" then P.SetFull(false) end
  view = v
  S.core.db().view = v
  if bar and bar.seg then bar.seg:Select(v) end
  if ui then pcall(ui.RequestRefresh) end
  P.Refresh()
end

function P.Build(panel, kit)
  if (kit.API_VERSION or 0) < 1 then return end
  ui, root = kit, panel
  local core = S.core

  -- switched off (the way the module ships): what it is and the switch
  off = ui.Surface(panel, "bg1", "border")
  off.title = label(off, "tiny", "muted", "medium", 16, -14, "LIVE SNIPE IS SWITCHED OFF")
  off.head = label(off, "h1", "text", "semi", 16, -34, "Watch one item against your limits")
  off.l1 = label(off, "body", "sub", nil, 16, -66,
    "Live Snipe watches the item that is open in the auction house against a buy limit and a sell limit of yours. "
    .. "When someone offers it at or below your buy limit, one button turns to BUY; "
    .. "while nobody is below your sell limit and you hold the item, it turns to SELL.")
  off.l2 = label(off, "body", "sub", nil, 16, -122,
    "Every purchase and every post is one press of yours on that button - the module never buys or posts by itself. "
    .. "Switched on, a dock comes with the auction house window (WoW Forever), and this tab adds up what your presses bought and posted.")
  for _, fs in ipairs({ off.l1, off.l2 }) do
    fs:SetWordWrap(true)
    fs:SetSpacing(3)
  end
  off.l2:ClearAllPoints()
  off.l2:SetPoint("TOPLEFT", off.l1, "BOTTOMLEFT", 0, -10)
  off.btn = ui.Button(off, "Switch on", 120, 24)
  off.btn:SetPoint("TOPLEFT", off.l2, "BOTTOMLEFT", 0, -16)
  off.btn:SetScript("OnClick", function()
    core.setEnabled(true)
    P.Changed()
  end)
  off.l3 = ui.Text(off, "small", "muted")
  off.l3:SetPoint("LEFT", off.btn, "RIGHT", 12, 0)
  off.l3:SetText("Settings > Live Snipe switches it off again.")

  for i, title in ipairs({ "TODAY", "LAST 7 DAYS", "ALL TIME" }) do
    local c = ui.Surface(panel, "bg1", "border")
    c:SetHeight(CARD_H)
    c.title = label(c, "tiny", "muted", "medium", 12, -10, title)
    c.big = label(c, "h1", "text", "semi", 12, -28)
    c.l1 = label(c, "small", "sub", nil, 12, -52)
    c.l2 = label(c, "small", "sub", nil, 12, -68)
    cards[i] = c
  end

  -- the dock's state, with the way to it
  dock = ui.Surface(panel, "bg1", "border")
  dock:SetHeight(CARD_H)
  dock.title = label(dock, "tiny", "muted", "medium", 12, -10, "DOCK AT THE AUCTION HOUSE")
  dock.state = label(dock, "body", "text", "semi", 12, -28)
  dock.l1 = label(dock, "small", "sub", nil, 12, -46)
  dock.btn = ui.Button(dock, "Show the dock", 110, 20)
  dock.btn:SetPoint("BOTTOMLEFT", 12, 8)
  dock.btn:SetScript("OnClick", function()
    if core.running() then core.stop("Stopped.") else core.show() end
  end)

  -- the profit: what the units bought in the range brought or are worth
  gain = ui.Surface(panel, "bg1", "border")
  gain:SetHeight(GAIN_H)
  gain.cols = {}
  for i, title in ipairs({ "PROFIT", "BOUGHT", "SOLD", "STILL HELD" }) do
    local c = {}
    c.head = label(gain, "tiny", "muted", "medium", 12, -10, title)
    c.big = label(gain, i == 1 and "h1" or "body", "text", "semi", 12, i == 1 and -25 or -27)
    c.sub = label(gain, "small", "sub", nil, 12, -46)
    gain.cols[i] = c
  end
  if ui.Segment then
    gain.seg = ui.Segment(gain, RANGES, function(key)
      core.db().range = key
      P.Refresh()
    end)
    gain.seg.frame:SetPoint("RIGHT", -10, 0)
    gain.seg:Select(rangeNow().key)
  end
  if ui.HelpTip then
    ui.HelpTip(gain, "Profit", {
      "What became of the units you bought with Live Snipe in the time picked: 1D is today, 1W the last seven days, All everything on record.",
      "Sold: the gold from your sale mails after the auction house cut, vendor sales included. A sale counts for the oldest units bought.",
      "Still held: units in bags, bank, mail and your auctions at Midas' Fair price, less the cut. Without a price they count at what they cost.",
      "Units that are neither sold nor there, used or given away, are left out together with their cost. Deposits are not counted.",
      "The list below: Profit is of the time picked, the other columns are of all time. Posted counts what you posted with Live Snipe's button; Sold counts every sale of the units bought here, however they were posted.",
    })
  end

  -- the items behind the numbers
  items = ui.Surface(panel, "bg1", "border")
  items.title = label(items, "tiny", "muted", "medium", 12, -10, "ITEMS" .. DOT .. "click: price chart" .. DOT .. "right-click: menu")
  items.heads = {}
  items.heads.name = label(items, "tiny", "muted", "medium", 12, -32, "ITEM")
  for _, col in ipairs(ITEM_COLS) do
    local fs = column(items, "tiny", "muted", ITEM_EDGE, col[3], -32)
    fs:SetText(col[2])
    items.heads[col[1]] = fs
  end
  items.empty = label(items, "small", "sub", nil, 12, -52,
    "Nothing yet. Purchases and posts made with the Live Snipe dock are counted here.")
  items.rows = {}
  for i = 1, ITEM_ROWS do
    local b = CreateFrame("Button", nil, items)
    b:SetHeight(ROW_H)
    b:SetPoint("TOPLEFT", 6, -48 - (i - 1) * ROW_H)
    b:SetPoint("TOPRIGHT", -6, -48 - (i - 1) * ROW_H)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.bg:SetColorTexture(1, 1, 1, 0)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(14, 14)
    b.icon:SetPoint("LEFT", 6, 0)
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.name = ui.Text(b, "small", "text")
    b.name:SetPoint("LEFT", 26, 0)
    b.name:SetJustifyH("LEFT")
    for _, col in ipairs(ITEM_COLS) do
      local fs = ui.Text(b, "small", "text")
      fs:SetWidth(col[3])
      fs:SetJustifyH("RIGHT")
      b[col[1]] = fs
    end
    b:SetScript("OnEnter", function(self)
      self.bg:SetColorTexture(1, 1, 1, 0.05)
      if self.item then core.itemTip(self, self.item, self.icon) end
    end)
    b:SetScript("OnLeave", function(self)
      self.bg:SetColorTexture(1, 1, 1, 0)
      ui.HideTip()
    end)
    b:SetScript("OnClick", function(self, mouse)
      if not self.item or core.modClick(self.item) then return end
      if mouse == "RightButton" then ui.ItemMenu(self.item) else ui.OpenChart(self.item) end
    end)
    b:Hide()
    items.rows[i] = b
  end

  -- the finder's list
  finds = ui.Surface(panel, "bg1", "border")
  finds.title = label(finds, "tiny", "muted", "medium", 12, -10, "SNIPE OPPORTUNITIES")
  finds.btn = ui.Button(finds, "Start finder", 92, 20)
  finds.btn:SetPoint("TOPRIGHT", -90, -6)
  finds.btn:SetScript("OnClick", function()
    if core.finder().phase == "verify" then core.findStop() else core.findStart() end
  end)
  finds.filter = ui.Button(finds, "Filter", 74, 20)
  finds.filter:SetPoint("TOPRIGHT", -10, -6)
  finds.filter:SetScript("OnClick", function(self) P.Filter(self) end)
  ui.HelpTip(finds.filter, "Finder filter", FILTER_TIP)
  finds.status = label(finds, "small", "sub", nil, 12, -32)
  finds.status:SetWordWrap(true)
  finds.status:SetMaxLines(2)
  finds.rows = {}
  for i = 1, FIND_ROWS do
    local b = CreateFrame("Button", nil, finds)
    b:SetHeight(ROW_H)
    b:SetPoint("TOPLEFT", 6, -64 - (i - 1) * ROW_H)
    b:SetPoint("TOPRIGHT", -6, -64 - (i - 1) * ROW_H)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.bg:SetColorTexture(1, 1, 1, 0)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(14, 14)
    b.icon:SetPoint("LEFT", 6, 0)
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.wall = ui.Text(b, "small", "sub")
    b.wall:SetPoint("RIGHT", -6, 0)
    b.cheap = ui.Text(b, "small", "green", "medium")
    b.cheap:SetPoint("RIGHT", b.wall, "LEFT", -5, 0)
    b.name = ui.Text(b, "small", "text")
    b.name:SetPoint("LEFT", 26, 0)
    b.name:SetPoint("RIGHT", b.cheap, "LEFT", -8, 0)
    b.name:SetJustifyH("LEFT")
    b:SetScript("OnEnter", function(self)
      self.bg:SetColorTexture(1, 1, 1, 0.05)
      if self.data then core.itemTip(self, self.data.id, self.icon) end
    end)
    b:SetScript("OnLeave", function(self)
      self.bg:SetColorTexture(1, 1, 1, 0)
      ui.HideTip()
    end)
    b:SetScript("OnClick", function(self, mouse)
      if not self.data or core.modClick(self.data.id) then return end
      if mouse == "RightButton" then
        ui.ItemMenu(tostring(self.data.id))
      elseif core.ahOpen() then
        core.pick(self.data)
        core.show()
        P.Changed()
      end
    end)
    b:Hide()
    finds.rows[i] = b
  end

  -- the terminals and the bar above both views
  host = CreateFrame("Frame", nil, panel)
  host:SetAllPoints(panel)
  buildBar(host)
  for i = 1, core.maxSlots do tiles[i] = buildTile(host) end
  buildDeck(host)
  view = (core.db().view == "results") and "results" or "term"
  if bar.seg then bar.seg:Select(view) end
end

local function fillCard(c, t)
  if (t.bq or 0) <= 0 and (t.pq or 0) <= 0 then
    c.big:SetText("Nothing yet")
    c.l1:SetText("")
    c.l2:SetText("")
    return
  end
  c.big:SetText(t.bq .. " bought")
  if t.bq > 0 then
    c.l1:SetText("for " .. L.Money(t.bt) .. DOT .. L.Money(floor(t.bt / t.bq + 0.5)) .. " each")
  else
    c.l1:SetText("")
  end
  if t.pq > 0 then
    c.l2:SetText(t.pq .. " posted, asking " .. L.Money(t.pt))
  else
    c.l2:SetText("nothing posted")
  end
end

-- the columns of the list on their places, where the card's width changed
local function layoutItems(w)
  if items.laid == w then return end
  items.laid = w
  local at, name = itemColumns(w)
  items.at = at
  for _, col in ipairs(ITEM_COLS) do
    local key, x = col[1], at[col[1]]
    if x then
      items.heads[key]:ClearAllPoints()
      items.heads[key]:SetPoint("TOPRIGHT", -x, -32)
    end
    for _, b in ipairs(items.rows) do
      b[key]:SetShown(x ~= nil)
      if x then
        b[key]:ClearAllPoints()
        b[key]:SetPoint("RIGHT", -(x - 6), 0)
      end
    end
  end
  for _, b in ipairs(items.rows) do
    b.name:ClearAllPoints()
    b.name:SetPoint("LEFT", 26, 0)
    b.name:SetPoint("RIGHT", -(name - 6), 0)
  end
end

local function signed(c) return (c < 0 and "-" or "+") .. L.Money(math.abs(c)) end

local function tint(fs, key)
  local col = ui.Colors()[key]
  fs:SetTextColor(col[1], col[2], col[3])
end

-- the strip; -> the profit per item, nil where Midas hands out no sales
local function fillGain(w)
  local all, per = S.core.profit(rangeNow().key)
  local segW = gain.seg and gain.seg.frame:GetWidth()
  segW = type(segW) == "number" and segW or 190
  local first = floor((w - segW - 34) * 0.31)
  local step = floor((w - segW - 34 - first) / 3)
  for i, c in ipairs(gain.cols) do
    local x = 12 + (i > 1 and first + (i - 2) * step or 0)
    for _, k in ipairs({ { "head", -10 }, { "big", i == 1 and -25 or -27 }, { "sub", -46 } }) do
      c[k[1]]:ClearAllPoints()
      c[k[1]]:SetPoint("TOPLEFT", x, k[2])
      c[k[1]]:SetWidth((i == 1 and first or step) - 8)
      c[k[1]]:SetWordWrap(false)
    end
  end
  local p, b, s, h = gain.cols[1], gain.cols[2], gain.cols[3], gain.cols[4]
  if not all or all.bq <= 0 then
    for _, c in ipairs(gain.cols) do c.big:SetText("-"); c.sub:SetText("") end
    tint(p.big, "muted")
    p.sub:SetText(all and "nothing bought in this time" or "needs a newer Midas")
    return per
  end
  tint(p.big, all.profit >= 0 and "green" or "red")
  p.big:SetText(signed(all.profit))
  p.sub:SetText(all.uq > 0 and (all.uq .. " used or gone, left out") or "after the auction house cut")
  b.big:SetText(L.Money(all.bt)); b.sub:SetText(all.bq .. " units")
  s.big:SetText(L.Money(all.sn)); s.sub:SetText(all.sq .. " units")
  h.big:SetText(L.Money(all.hv)); h.sub:SetText(all.hq .. " units at Fair")
  return per
end

function P.Refresh()
  if not root then return end
  local core = S.core
  local on = core.enabled()
  if isFull and not (on and shown and view == "term") then P.SetFull(false); return end
  local w, h = area()
  local res = on and view ~= "term"
  off:SetShown(not on)
  for _, c in ipairs(cards) do c:SetShown(res) end
  dock:SetShown(res)
  gain:SetShown(res)
  items:SetShown(res)
  finds:SetShown(res)
  layoutBar(on, w)
  layoutTiles(on and view == "term", w, h)
  if on and view == "term" then
    P.Paint()
    P.Books()
    return
  end
  if not on then
    off:ClearAllPoints()
    off:SetPoint("TOPLEFT", PAD, -PAD)
    local tw, th = min(760, w - 2 * PAD - 32), 0
    for _, fs in ipairs({ off.l1, off.l2 }) do
      fs:SetWidth(tw)
      local sh = fs:GetStringHeight()
      th = th + (type(sh) == "number" and sh or 34)
    end
    off:SetSize(w - 2 * PAD, 66 + th + 10 + 16 + 24 + 16)
    return
  end

  -- the top row: three sums and the dock
  local cw = floor((w - 2 * PAD - 3 * GAP) / 4)
  local top = { cards[1], cards[2], cards[3], dock }
  for i, c in ipairs(top) do
    c:ClearAllPoints()
    c:SetPoint("TOPLEFT", PAD + (i - 1) * (cw + GAP), -(PAD + TOP))
    c:SetWidth(cw)
    c.l1:SetWidth(cw - 24)
    if c.l2 then c.l2:SetWidth(cw - 24) end
  end
  local y = PAD + TOP + CARD_H + GAP
  gain:ClearAllPoints()
  gain:SetPoint("TOPLEFT", PAD, -y)
  gain:SetWidth(w - 2 * PAD)
  local per = fillGain(w - 2 * PAD) or {}
  y = y + GAIN_H + GAP
  local both = w - 2 * PAD - GAP
  local lw = max(floor(both * 0.62), min(both - FINDS_MIN, ITEM_FULL))
  local rw = both - lw
  local bh = max(120, h - y - PAD)
  items:ClearAllPoints()
  items:SetPoint("TOPLEFT", PAD, -y)
  items:SetSize(lw, bh)
  finds:ClearAllPoints()
  finds:SetPoint("TOPLEFT", PAD + lw + GAP, -y)
  finds:SetSize(rw, bh)
  finds.status:SetWidth(rw - 24)

  local d = core.book()
  local today = L.DayOf(time())
  fillCard(cards[1], L.Since(d, today))
  fillCard(cards[2], L.Since(d, today - 6))
  fillCard(cards[3], L.AllTime(d.sum))

  -- the dock
  local run, cand = core.running(), core.cand()
  local open = core.ahOpen()
  local many = #core.runs()
  if run and many > 1 then
    dock.state:SetText("Watching " .. many .. " items")
    dock.l1:SetText("Each one is a terminal on the other view.")
    dock.btn.text:SetText("Stop all")
    dock.btn:Show()
  elseif run then
    dock.state:SetText("Watching " .. core.itemName(run.id))
    local parts = {}
    if run.buyMax > 0 then parts[#parts + 1] = "buy to " .. L.Money(run.buyMax) end
    if run.sellMin > 0 then parts[#parts + 1] = "sell from " .. L.Money(run.sellMin) end
    dock.l1:SetText(table.concat(parts, DOT))
    dock.btn.text:SetText("Stop")
    dock.btn:Show()
  elseif open then
    dock.state:SetText(cand and ("Off" .. DOT .. core.itemName(cand.id)) or "Off")
    dock.l1:SetText(core.dockShown() and "Set the limits on the dock, then Start." or "The dock is hidden for this visit.")
    dock.btn.text:SetText("Show the dock")
    dock.btn:SetShown(not core.dockShown())
  else
    dock.state:SetText("Auction house closed")
    dock.l1:SetText("Opens with the auction house.")
    dock.btn:Hide()
  end

  -- the items
  local list = L.ItemRows(d.sum)
  local fit = min(ITEM_ROWS, max(0, floor((bh - 48 - 6) / ROW_H)))
  items.empty:SetShown(#list == 0)
  items.empty:SetWidth(lw - 24)
  layoutItems(lw)
  for key, fs in pairs(items.heads) do fs:SetShown(key == "name" or (#list > 0 and items.at[key] ~= nil)) end
  local range = rangeNow()
  -- what became of the units, of all time like the columns beside it
  local ever = per
  if range.key ~= "all" then
    local _, p = core.profit("all")
    ever = p or {}
  end
  items.heads.profit:SetText("PROFIT " .. (range.key == "all" and "ALL" or range.label))
  for i, b in ipairs(items.rows) do
    local it = (i <= fit) and list[i] or nil
    if it then
      b.item = tostring(it.id)
      b.icon:SetTexture(core.itemIcon(it.id))
      b.name:SetText(core.itemName(it.id))
      local g, u = per[it.id], ever[it.id]
      b.profit:SetText(g and signed(g.profit) or "-")
      tint(b.profit, not g and "muted" or (g.profit >= 0 and "green" or "red"))
      b.bought:SetText(it.bq > 0 and tostring(it.bq) or "-")
      b.sold:SetText(u and u.sq > 0 and tostring(u.sq) or "-")
      b.held:SetText(u and u.hq > 0 and tostring(u.hq) or "-")
      b.buy:SetText(it.avgBuy and L.Money(it.avgBuy) or "-")
      b.posted:SetText(it.pq > 0 and tostring(it.pq) or "-")
      b.ask:SetText(it.avgAsk and L.Money(it.avgAsk) or "-")
      if it.margin then
        local col = ui.Colors()[it.margin >= 0 and "green" or "red"]
        b.margin:SetTextColor(col[1], col[2], col[3])
        b.margin:SetText((it.margin < 0 and "-" or "+") .. L.Money(math.abs(it.margin)))
      else
        local col = ui.Colors().muted
        b.margin:SetTextColor(col[1], col[2], col[3])
        b.margin:SetText("-")
      end
      b:Show()
    else
      b.item = nil
      b:Hide()
    end
  end

  -- the finder
  local f = core.finder()
  local line = core.finderLine()
  if line == "" then
    line = open and "Start finder watches the common items of your newest Midas scan for bait, round after round, with a net that widens."
      or "Open the auction house, then Start finder: it watches the market there."
  elseif #f.found > 0 then
    line = line .. (open and " Click a find to put it on a terminal." or " Open the auction house to use a find.")
  end
  finds.status:SetText(line)
  finds.btn:SetShown(open)
  P.FilterFace(finds.filter)
  finds.btn.text:SetText(f.phase == "verify" and "Stop finder" or "Start finder")
  local fitF = min(FIND_ROWS, max(0, floor((bh - 64 - 6) / ROW_H)))
  for i, b in ipairs(finds.rows) do
    local it = (i <= fitF) and f.found[i] or nil
    b.data = it
    if it then
      b.icon:SetTexture(core.itemIcon(it.id))
      b.name:SetText(core.itemName(it.id))
      b.cheap:SetText(it.qty .. " x " .. L.Money(it.top))
      b.wall:SetText("/ " .. L.Money(it.wall))
      b:Show()
    else
      b:Hide()
    end
  end
end

-- for offline tests
function P._parts()
  return { cards = cards, gain = gain, dock = dock, items = items, finds = finds, off = off, bar = bar, tiles = tiles,
           deck = deck, host = host, full = full, feed = feed, stock = stock, purse = purse, scout = scout, fitQty = fitQty }
end

function P.View() return view end

function P.Shown(on)
  shown = on and true or false
  if not shown and isFull then P.SetFull(false) end
  if S.core and S.core.syncWheel then S.core.syncWheel() end
end

-- ===== the tile on Midas' Start page =========================================
-- Reads only: the profit of today and of the week, what a BUY may still spend,
-- then the running snipes with their state and the items that earned the most.
-- A purchase stays a press of the action button on the tab or the dock.
do
  local TROW = 20
  local tile, tileW, tileH, queued

  local function tcol(fs, key)
    local c = tile.ui.Colors()[key]
    fs:SetTextColor(c[1], c[2], c[3])
  end

  local function text(parent, size, color, weight)
    local fs = tile.ui.Text(parent, size, color, weight)
    fs:SetWordWrap(false); fs:SetJustifyH("LEFT")
    return fs
  end

  -- a sum for a small place: from 1g on without the copper
  local function brief(c)
    local a = math.abs(c)
    if a >= 10000 then a = floor(a / 100 + 0.5) * 100 end
    return L.Money(a)
  end
  local function gainText(c) return (c < 0 and "-" or "+") .. brief(c) end

  local function row(i)
    local b = tile.rows[i]
    if b then return b end
    b = CreateFrame("Button", nil, tile)
    b:SetHeight(TROW - 1)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(16, 16); b.icon:SetPoint("LEFT", 0, 0); b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.val = text(b, "body", "text", "medium"); b.val:SetPoint("RIGHT", 0, 0); b.val:SetJustifyH("RIGHT")
    b.name = text(b, "body", "text"); b.name:SetPoint("LEFT", 22, 0); b.name:SetPoint("RIGHT", b.val, "LEFT", -8, 0)
    b:SetScript("OnEnter", function(self) if self.item then tile.ui.ShowItemTip(self, self.item) end end)
    b:SetScript("OnLeave", function() tile.ui.HideTip() end)
    b:SetScript("OnClick", function(self, mouse) if self.item then S.core.itemClick(self.item, mouse) end end)
    tile.rows[i] = b
    return b
  end

  function P.TileBuild(frame, kit)
    tile = frame
    tile.ui, tile.rows, tile.cols = kit, {}, {}
    for i = 1, 3 do
      local c = { head = text(tile, "small", "muted", "medium"), big = text(tile, 15, "text", "semi") }
      tile.cols[i] = c
    end
    tile.note = text(tile, "body", "sub")
    tile.note:SetWordWrap(true); tile.note:SetJustifyV("TOP"); tile.note:SetSpacing(3)
    tile.note:SetPoint("TOPLEFT", 0, -4)
  end

  -- a state in a few letters, its color
  local FACE = { buy = "green", dear = "red", sell = "accent", busy = "sub", wait = "muted", off = "muted" }

  function P.TileRefresh(frame, w, h)
    tileW, tileH = w, h
    local core = S.core
    local on = core.enabled()
    for _, c in ipairs(tile.cols) do c.head:SetShown(on); c.big:SetShown(on) end
    tile.note:SetWidth(w)
    local n = 0
    if on then
      local d1 = core.profit("1")
      local d7, per = core.profit("7")
      local _, budget, _, left = core.purse()
      local function put(i, head, str, key)
        local c, x = tile.cols[i], floor((i - 1) * w / 3)
        c.head:ClearAllPoints(); c.head:SetPoint("TOPLEFT", x, -2); c.head:SetWidth(floor(w / 3) - 6); c.head:SetText(head)
        c.big:ClearAllPoints(); c.big:SetPoint("TOPLEFT", x, -16); c.big:SetWidth(floor(w / 3) - 6); c.big:SetText(str)
        tcol(c.big, key)
      end
      local function gain(i, head, a)
        if a and a.bq > 0 then put(i, head, gainText(a.profit), a.profit >= 0 and "green" or "red")
        else put(i, head, "-", "muted") end
      end
      gain(1, "PROFIT TODAY", d1)
      gain(2, "7 DAYS", d7)
      put(3, budget > 0 and "BUDGET LEFT" or "TO SPEND", brief(left), "text")
      local fit = max(0, floor((h - 38) / TROW))
      local function put2(id, str, key)
        if n >= fit then return end
        n = n + 1
        local b = row(n)
        b.item = tostring(id)
        b:ClearAllPoints(); b:SetPoint("TOPLEFT", 0, -(38 + (n - 1) * TROW)); b:SetWidth(w)
        b.icon:SetTexture(core.itemIcon(id)); b.name:SetText(core.itemName(id))
        b.val:SetText(str); tcol(b.val, key)
        b:Show()
      end
      local runs = {}
      for _, r in ipairs(core.runs()) do
        runs[r.id] = true
        local mode, big = core.face(r.id)
        put2(r.id, big, FACE[mode] or "sub")
      end
      local best = {}
      for id, g in pairs(per or {}) do if not runs[id] then best[#best + 1] = { id = id, p = g.profit } end end
      table.sort(best, function(a, b)
        if a.p ~= b.p then return a.p > b.p end
        return a.id < b.id
      end)
      for _, g in ipairs(best) do put2(g.id, gainText(g.p), g.p >= 0 and "green" or "red") end
      tile.note:SetShown(n == 0)
      tile.note:ClearAllPoints(); tile.note:SetPoint("TOPLEFT", 0, -40); tile.note:SetHeight(max(14, h - 40))
      tile.note:SetText(#core.slots() > 0 and "No snipe runs. Open the auction house and press Start on the Live Snipe tab."
        or "Put an item on a terminal of the Live Snipe tab and set your limits.")
    else
      tile.note:ClearAllPoints(); tile.note:SetPoint("TOPLEFT", 0, -4); tile.note:SetHeight(max(14, h - 4))
      tile.note:SetText("Live Snipe is off. Click the title and switch it on: it watches items at the auction house against your limits, and you press for every purchase.")
      tile.note:Show()
    end
    for i = n + 1, #tile.rows do tile.rows[i]:Hide(); tile.rows[i].item = nil end
  end

  -- A snipe changes several times a second: the tile alone is drawn again, at
  -- most twice a second and only while it is seen.
  function P.TileChanged()
    if queued or not (tile and tileW and tile:IsVisible()) then return end
    if not (C_Timer and C_Timer.After) then return end
    queued = true
    C_Timer.After(0.5, function()
      queued = nil
      if tile:IsVisible() then pcall(P.TileRefresh, tile, tileW, tileH) end
    end)
  end
end

-- something the tab shows has changed
function P.Changed()
  if shown and ui then pcall(ui.RequestRefresh) end
  P.TileChanged()
end
