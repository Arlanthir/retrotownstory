local covers = require("services.covers")

-- Menu look: Ninja Adventure UI pieces (CC0) and the Ark Pixel font (OFL), see src/assets.
local ui = {}

ui.WIDTH, ui.HEIGHT = 640, 480
ui.MARGIN = 24 -- content inset from the screen edge, inside the content panel's frame
ui.HEADER_HEIGHT = 52 -- where content starts below the header bar
ui.FOOTER_HEIGHT = 44
ui.LINE = 24 -- spacing between lines of text
ui.LIST_ROW = ui.LINE + 2 -- a list's row height

ui.colors = {
  background = { 0.12, 0.14, 0.10 },
  panelFill = { 0.22, 0.19, 0.15 }, -- inside of framed panels
  panel = { 0.31, 0.27, 0.21 }, -- placeholders inside panels
  highlight = { 0.98, 0.58, 0.28 },
  selection = { 1.0, 0.68, 0.33 },
  text = { 0.96, 0.91, 0.79 },
  muted = { 0.72, 0.64, 0.52 },
  coin = { 1.0, 0.78, 0.32 },
  stars = { 1.0, 0.76, 0.22 },
  trophy = { 0.64, 0.70, 0.84 },
}

local SCALE = 2
local FRAME_SCALE = 1
local UI_DIR = "assets/ninja-adventure/ui/"
local images = {}

local function image(name)
  images[name] = images[name] or love.graphics.newImage(UI_DIR .. name .. ".png")
  return images[name]
end

-- Ark Pixel's 10px design, drawn at 2x like the rest of the pixel art.
local function font(size)
  local f = love.graphics.newFont("assets/fonts/ArkPixel10.ttf", size, "mono")
  f:setLineHeight(ui.LINE / f:getHeight())
  -- Characters the pixel font lacks (e.g. kana) come from LÖVE's default font instead of boxes.
  f:setFallbacks(love.graphics.newFont(size))
  return f
end

local background

function ui.load()
  local text = font(20)
  ui.fonts = { small = text, body = text, title = text, sign = text }
  -- Darkened grass from the town, so menus feel like they're laid over it.
  local grass = love.graphics.newImage("assets/ninja-adventure/TilesetFloor.png")
  local tile = love.graphics.newQuad(0, 192, 16, 16, grass:getDimensions())
  background = love.graphics.newCanvas(ui.WIDTH, ui.HEIGHT)
  love.graphics.setCanvas(background)
  love.graphics.setColor(0.38, 0.42, 0.34)
  for y = 0, ui.HEIGHT, 32 do
    for x = 0, ui.WIDTH, 32 do
      love.graphics.draw(grass, tile, x, y, 0, SCALE, SCALE)
    end
  end
  love.graphics.setCanvas()
  love.graphics.setColor(1, 1, 1)
end

function ui.setColor(name, alpha)
  local c = ui.colors[name]
  love.graphics.setColor(c[1], c[2], c[3], alpha or 1)
end

-- Nine-slice of the panel image: a wooden frame (6px left/top, 5px right/bottom at 1x) around white.
local PANEL_INSETS = { 6, 6, 5, 5 }
local panelQuads

local panelImage

-- The pack's panel with its white inside recoloured to `panelFill`.
local function loadPanel()
  local data = love.image.newImageData(UI_DIR .. "Panel.png")
  local fill = ui.colors.panelFill
  data:mapPixel(function(_, _, r, g, b, a)
    if r == 1 and g == 1 and b == 1 then return fill[1], fill[2], fill[3], a end
    return r, g, b, a
  end)
  return love.graphics.newImage(data)
end

function ui.panel(x, y, width, height)
  panelImage = panelImage or loadPanel()
  local img = panelImage
  local w, h = img:getDimensions()
  local l, t, r, b = unpack(PANEL_INSETS)
  if not panelQuads then
    panelQuads = {}
    local xs, ws = { 0, l, w - r }, { l, w - l - r, r }
    local ys, hs = { 0, t, h - b }, { t, h - t - b, b }
    for row = 1, 3 do
      for column = 1, 3 do
        panelQuads[(row - 1) * 3 + column] = love.graphics.newQuad(xs[column], ys[row], ws[column], hs[row], w, h)
      end
    end
  end
  local scale = FRAME_SCALE
  local innerW, innerH = width - (l + r) * scale, height - (t + b) * scale
  local columnX, columnW = { x, x + l * scale, x + width - r * scale }, { l, innerW / scale, r }
  local rowY, rowH = { y, y + t * scale, y + height - b * scale }, { t, innerH / scale, b }
  local sourceW, sourceH = { l, w - l - r, r }, { t, h - t - b, b }
  love.graphics.setColor(1, 1, 1)
  for row = 1, 3 do
    for column = 1, 3 do
      love.graphics.draw(img, panelQuads[(row - 1) * 3 + column], columnX[column], rowY[row], 0,
        scale * columnW[column] / sourceW[column], scale * rowH[row] / sourceH[row])
    end
  end
end

local coinQuad

-- The spinning coin's first frame (20px), from `x`, centred on the capitals of the line printed at `y`.
function ui.coin(x, y)
  local coin = image("Coin")
  coinQuad = coinQuad or love.graphics.newQuad(0, 0, 10, 10, coin:getDimensions())
  love.graphics.setColor(1, 1, 1)
  love.graphics.draw(coin, coinQuad, x, y + ui.iconOffset(20), 0, SCALE, SCALE)
end

-- A coin icon followed by the amount, right-aligned to `right`.
function ui.coins(amount, right, y)
  local text = tostring(amount)
  local f = ui.fonts.body
  local x = right - f:getWidth(text)
  love.graphics.setFont(f)
  ui.setColor("text")
  love.graphics.print(text, x, y)
  ui.coin(x - 24, y)
  return x - 24
end

function ui.backdrop()
  love.graphics.setColor(1, 1, 1)
  love.graphics.draw(background, 0, 0)
end

-- The wallet sits at the same spot in menus and in town, so it doesn't jump between them.
local WALLET_RIGHT, WALLET_Y = ui.WIDTH - 22, 10
local BAR_Y, BAR_HEIGHT = 4, 44

-- Just the wallet, in a panel matching the right end of the menu header bar (used over the town).
function ui.walletPanel(wallet)
  local width = ui.WIDTH - WALLET_RIGHT + ui.fonts.body:getWidth(tostring(wallet)) + 42
  ui.panel(ui.WIDTH - 4 - width, BAR_Y, width, BAR_HEIGHT)
  ui.coins(wallet, WALLET_RIGHT, WALLET_Y)
end

-- Screen backdrop, header bar with the title and wallet, and the content panel below it.
-- With `favorite`, a favorite's star follows the title.
function ui.header(title, wallet, favorite)
  ui.backdrop()
  ui.panel(4, ui.HEADER_HEIGHT - 4, ui.WIDTH - 8, ui.HEIGHT - ui.HEADER_HEIGHT - ui.FOOTER_HEIGHT + 4)
  ui.panel(4, BAR_Y, ui.WIDTH - 8, BAR_HEIGHT)
  local coinsLeft = ui.coins(wallet, WALLET_RIGHT, WALLET_Y)
  love.graphics.setFont(ui.fonts.title)
  ui.setColor("highlight")
  local shown = ui.truncate(ui.fonts.title, title, coinsLeft - 40 - (favorite and 22 or 0))
  love.graphics.print(shown, 20, 10)
  if favorite then ui.star(20 + ui.fonts.title:getWidth(shown) + 10, 10) end
end

-- Button names in hints map to their icons; "L/R" shows both shoulder buttons, and "Left/Right" both
-- sides of the d-pad.
local BUTTON_ICONS = {
  A = { "ButtonA" }, B = { "ButtonB" }, X = { "ButtonX" }, Y = { "ButtonY" },
  ["L/R"] = { "ButtonLB", "ButtonRB" }, ["Left/Right"] = { "DPadLeft", "DPadRight" }, Up = { "DPadUp" },
  ["Up/Down"] = { "DPadUp" }, Start = { "Start" }, Select = { "Select" },
}

-- Hints look like "A: buy   B: leave": entries separated by 2+ spaces, each "<button>: <label>".
-- A label ending in "$<amount>" shows the amount after a coin ("A: buy $45").
local function parseHint(hint)
  local entries = {}
  for entry in (hint .. "  "):gmatch("(.-)%s%s+") do
    local button, label = entry:match("^(%S+):%s*(.*)$")
    if not (button and BUTTON_ICONS[button]) then button, label = nil, entry end
    if label ~= "" or button then
      local text, amount = label:match("^(.-)%s*%$(%d+)$")
      table.insert(entries, { icons = button and BUTTON_ICONS[button] or {}, label = text or label, coins = amount })
    end
  end
  return entries
end

local HINT_COIN = 24 -- the coin and the space after it

local function hintWidth(entries)
  local f, width = ui.fonts.small, 0
  for i, entry in ipairs(entries) do
    for _, icon in ipairs(entry.icons) do
      width = width + image(icon):getWidth() + 3
    end
    width = width + f:getWidth(entry.label) + 3 + (i < #entries and 18 or 0)
    if entry.coins then width = width + 6 + HINT_COIN + f:getWidth(entry.coins) end
  end
  return width
end

local function drawHint(entries, x, centerY)
  local f = ui.fonts.small
  love.graphics.setFont(f)
  for _, entry in ipairs(entries) do
    for _, icon in ipairs(entry.icons) do
      local img = image(icon)
      love.graphics.setColor(1, 1, 1)
      love.graphics.draw(img, x, math.floor(centerY - img:getHeight() / 2))
      x = x + img:getWidth() + 3
    end
    local textY = math.floor(centerY - f:getAscent() * 0.65)
    ui.setColor("text")
    love.graphics.print(entry.label, x + 3, textY)
    x = x + f:getWidth(entry.label) + 21
    if entry.coins then
      ui.coin(x - 12, textY)
      ui.setColor("text")
      love.graphics.print(entry.coins, x - 12 + HINT_COIN, textY)
      x = x + 6 + HINT_COIN + f:getWidth(entry.coins)
    end
  end
end

-- Full-width hint bar at the bottom of menu screens.
function ui.footer(hint)
  local entries = parseHint(hint)
  local top = ui.HEIGHT - ui.FOOTER_HEIGHT + 4
  ui.panel(4, top, ui.WIDTH - 8, ui.FOOTER_HEIGHT - 8)
  drawHint(entries, math.floor(ui.WIDTH / 2 - hintWidth(entries) / 2), top + (ui.FOOTER_HEIGHT - 8) / 2)
end

-- A hint in a panel just big enough for it, centred on `centerX` (used over the town).
-- A hint too wide for the screen has its last label cut short.
function ui.hintPanel(hint, centerX, y)
  local entries = parseHint(hint)
  local overflow = hintWidth(entries) + 40 - (ui.WIDTH - 16)
  local last = entries[#entries]
  if overflow > 0 and last then
    local f = ui.fonts.small
    last.label = ui.truncate(f, last.label, math.max(0, f:getWidth(last.label) - overflow))
  end
  local width = hintWidth(entries) + 40
  ui.panel(math.floor(centerX - width / 2), y, width, 40)
  drawHint(entries, math.floor(centerX - width / 2) + 20, y + 20)
end

-- Text in a panel just big enough for it, centred on `centerX`.
function ui.messagePanel(text, centerX, y, colorName)
  local f = ui.fonts.body
  local width = f:getWidth(text) + 40
  ui.panel(math.floor(centerX - width / 2), y, width, 40)
  love.graphics.setFont(f)
  ui.setColor(colorName or "text")
  love.graphics.print(text, math.floor(centerX - f:getWidth(text) / 2), y + 4)
end

local truncated = setmetatable({}, { __mode = "k" })

-- Cuts `text` with "..." so it fits on one line of `maxWidth`; results are cached per font.
function ui.truncate(font, text, maxWidth)
  truncated[font] = truncated[font] or {}
  local key = maxWidth .. "\0" .. text
  local cached = truncated[font][key]
  if cached then return cached end
  local result = text
  if font:getWidth(text) > maxWidth then
    -- Cuts only between characters: measuring half a multi-byte one is a UTF-8 error in LÖVE.
    local ends = { [0] = 0 }
    for i = 1, #text do
      local nextByte = text:byte(i + 1)
      if not nextByte or nextByte < 0x80 or nextByte >= 0xC0 then table.insert(ends, i) end
    end
    local low, high = 0, #ends
    while low < high do
      local mid = math.ceil((low + high) / 2)
      if font:getWidth(text:sub(1, ends[mid]) .. "...") <= maxWidth then low = mid else high = mid - 1 end
    end
    result = text:sub(1, ends[low]):gsub("%s+$", "") .. "..."
  end
  truncated[font][key] = result
  return result
end

-- A small cup silhouette marking games with RetroAchievements.
-- A battery 24x12 from (x, y), filled to `percent`; orange when low, with a bolt while charging.
function ui.battery(x, y, percent, charging)
  ui.setColor("text")
  love.graphics.rectangle("fill", x, y, 22, 12)
  love.graphics.rectangle("fill", x + 22, y + 3, 2, 6)
  ui.setColor("panelFill")
  love.graphics.rectangle("fill", x + 2, y + 2, 18, 8)
  local level = math.max(0, math.min(100, percent or 0)) / 100
  ui.setColor(level <= 0.15 and "highlight" or "coin")
  love.graphics.rectangle("fill", x + 3, y + 3, math.floor(16 * level + 0.5), 6)
  if charging then
    ui.setColor("text")
    love.graphics.polygon("fill", x + 12, y + 1, x + 7, y + 7, x + 11, y + 7, x + 10, y + 11, x + 15, y + 5, x + 11, y + 5)
  end
end

-- The trophy, 12x11: a cup with its handles, a stem and a base.
local TROPHY = {
  "...XXXXXX...",
  "XXXXXXXXXXXX",
  "XXXXXXXXXXXX",
  "XXXXXXXXXXXX",
  "...XXXXXX...",
  "...XXXXXX...",
  ".....XX.....",
  ".....XX.....",
  ".....XX.....",
  "...XXXXXX...",
  "...XXXXXX...",
}
-- The pixels of the trophy filled, and of its outline (those next to the outside), as rows of runs:
-- { y, x, width }.
local trophyRuns = {}
do
  local function on(px, py)
    local row = TROPHY[py + 1]
    return row ~= nil and px >= 0 and row:sub(px + 1, px + 1) == "X"
  end
  for _, kind in ipairs({ "filled", "outline" }) do
    local runs = {}
    for py = 0, #TROPHY - 1 do
      local start
      for px = 0, #TROPHY[1] do
        local drawn = on(px, py) and (kind == "filled"
          or not (on(px - 1, py) and on(px + 1, py) and on(px, py - 1) and on(px, py + 1)))
        if drawn and not start then start = px end
        if not drawn and start then
          table.insert(runs, { py, start, px - start })
          start = nil
        end
      end
    end
    trophyRuns[kind] = runs
  end
end

-- The achievements trophy, by `kind` (see achievements.trophy): an outline for a game with a set,
-- filled once it's beaten, gold once it's mastered.
function ui.trophy(x, y, kind)
  ui.setColor(kind == "gold" and "stars" or "trophy")
  for _, run in ipairs(trophyRuns[kind == "set" and "outline" or "filled"]) do
    love.graphics.rectangle("fill", x + run[2], y + run[1], run[3], 1)
  end
end

local STAR_SIZE, STAR_SPACING = 12, 14
local starTriangles

-- A five-pointed star STAR_SIZE wide from (x, y), in the current color.
local function drawStar(x, y)
  if not starTriangles then
    local points, r = {}, STAR_SIZE / 2
    for i = 0, 9 do
      local angle = -math.pi / 2 + i * math.pi / 5
      local radius = i % 2 == 0 and r or r * 0.45
      table.insert(points, r + math.cos(angle) * radius)
      table.insert(points, r + math.sin(angle) * radius)
    end
    starTriangles = love.math.triangulate(points)
  end
  for _, triangle in ipairs(starTriangles) do
    love.graphics.polygon("fill", x + triangle[1], y + triangle[2], x + triangle[3], y + triangle[4],
      x + triangle[5], y + triangle[6])
  end
end

-- The favorite's star (see services/favorites), centred on a line of text printed at `lineY`.
function ui.star(x, lineY)
  ui.setColor("stars")
  drawStar(x, lineY + ui.iconOffset(STAR_SIZE))
end

-- Five stars filled to `rating` (0..1, ES style) in half-star steps.
function ui.stars(x, y, rating)
  local filled = math.floor(math.max(0, math.min(1, rating)) * 10 + 0.5) / 2
  for i = 0, 4 do
    local starX = x + i * STAR_SPACING
    for layer = 1, 2 do
      local fill = layer == 1 and 1 or math.max(0, math.min(1, filled - i))
      if fill > 0 then
        if layer == 1 then ui.setColor("muted", 0.3) else ui.setColor("stars") end
        love.graphics.setScissor(starX, y, STAR_SIZE * fill, STAR_SIZE)
        drawStar(starX, y)
      end
    end
  end
  love.graphics.setScissor()
end

-- Draws a scrolling list; `label(item)` returns the text, an optional right-aligned value,
-- the row's trophy (see ui.trophy), whether to mark it with a favorite's star, and whether to dim it
-- (an archived game, see services/marks).
-- Returns the scroll offset that keeps the cursor visible.
function ui.list(items, cursor, scroll, x, y, width, height, label)
  local rowHeight = ui.LIST_ROW
  local visible = math.floor(height / rowHeight)
  scroll = math.max(math.min(scroll, cursor - 1), cursor - visible, 0)
  local f = ui.fonts.body
  love.graphics.setFont(f)
  for row = 1, math.min(visible, #items - scroll) do
    local index = scroll + row
    local rowY = y + (row - 1) * rowHeight
    local textY = rowY + math.floor((rowHeight - f:getHeight()) / 2)
    if index == cursor then
      ui.setColor("selection", 0.45)
      love.graphics.rectangle("fill", x, rowY, width, rowHeight, 3)
      ui.setColor("text")
      local centerY = rowY + rowHeight / 2
      love.graphics.polygon("fill", x + 6, centerY - 6, x + 6, centerY + 6, x + 13, centerY)
    end
    local text, value, trophy, favorite, dimmed = label(items[index])
    local valueWidth = value and f:getWidth(value) + 12 or 0
    -- The star keeps its own column left of the trophy's, so stars line up down the list.
    local iconsWidth = favorite and 36 or trophy and 18 or 0
    if dimmed then
      ui.setColor("muted", 0.7)
    else
      ui.setColor("text")
    end
    love.graphics.print(ui.truncate(f, text, width - 28 - valueWidth - iconsWidth), x + 20, textY)
    local trophyX = x + width - 8 - valueWidth - 14
    if trophy then ui.trophy(trophyX, textY + ui.iconOffset(11), trophy) end
    if favorite then ui.star(trophyX - 18, textY) end
    if value then
      ui.setColor("coin")
      love.graphics.printf(value, x + 8, textY, width - 16, "right")
    end
  end
  return scroll
end

-- How many rows a ui.list `height` tall shows.
function ui.listRows(height)
  return math.floor(height / ui.LIST_ROW)
end

-- A list's `cursor` and `scroll` a page of `rows` further (`delta` 1) or back (-1), the cursor keeping
-- its place on the screen; at either end, the cursor goes to the first or last of the `count` rows.
function ui.page(cursor, scroll, count, rows, delta)
  if count == 0 then return cursor, scroll end
  local paged = math.max(0, math.min(math.max(0, count - rows), scroll + delta * rows))
  if paged == scroll then return delta > 0 and count or 1, scroll end
  return math.max(1, math.min(count, cursor + paged - scroll)), paged
end

function ui.drawCover(path, x, y, width, height)
  local image = path and covers.get(path)
  if image then
    local scale = math.min(width / image:getWidth(), height / image:getHeight())
    local w, h = image:getWidth() * scale, image:getHeight() * scale
    love.graphics.setColor(1, 1, 1)
    love.graphics.draw(image, x + (width - w) / 2, y + (height - h) / 2, 0, scale, scale)
  else
    ui.setColor("panel")
    love.graphics.rectangle("fill", x, y, width, height, 6)
    ui.setColor("muted")
    love.graphics.setFont(ui.fonts.small)
    love.graphics.printf(image == nil and path and "loading..." or "no cover", x, y + height / 2 - 6, width, "center")
  end
end

-- Scraped media: `thumbnail` is the box front, `image` a composite (screenshot, box and logo).
function ui.boxArt(game)
  return game.thumbnail or game.image
end

function ui.fullImage(game)
  return game.image or game.thumbnail
end

-- Starts loading the covers a list will likely need next: the selected game's full image (for its
-- details page), the box art of the games below and above the cursor, and of `extra` games.
function ui.prefetchAround(items, cursor, extra)
  local paths = {}
  local selected = items[cursor]
  if selected then table.insert(paths, ui.fullImage(selected)) end
  for _, offset in ipairs({ 1, 2, 3, 4, 5, -1, -2 }) do
    local game = items[cursor + offset]
    if game then table.insert(paths, ui.boxArt(game)) end
  end
  for _, game in ipairs(extra or {}) do
    table.insert(paths, ui.boxArt(game))
  end
  covers.prefetch(paths)
end

-- What a new console came with, for a notice after buying it or getting it as a gift.
function ui.starterPackMessage(console, games)
  if #games == 0 then
    return ("%s is yours!"):format(console.name)
  end
  local lines = { ("%s comes with:"):format(console.name), "" }
  for _, game in ipairs(games) do
    table.insert(lines, ui.truncate(ui.fonts.body, game.name, 320))
  end
  return table.concat(lines, "\n")
end

-- A game's box art with its year and genre below, each kept to one line.
function ui.coverWithCaption(game, x, y, width, height)
  ui.drawCover(ui.boxArt(game), x, y, width, height)
  local f = ui.fonts.small
  love.graphics.setFont(f)
  ui.setColor("muted")
  love.graphics.printf(ui.year(game), x, y + height + 6, width, "center")
  love.graphics.printf(ui.truncate(f, game.genre or "Unknown genre", width), x, y + height + 6 + ui.LINE, width, "center")
end

-- A line of body text printed at y has its capitals on rows 8 to 21 below it (measured on Ark Pixel at 20px).
local CAPS_TOP, CAPS_BOTTOM = 8, 21

-- How far below a line's y to draw an icon `size` pixels tall, so it's centred on the line's capitals.
function ui.iconOffset(size)
  return math.floor((CAPS_TOP + CAPS_BOTTOM + 1 - size) / 2)
end

function ui.year(game)
  return game.releasedate and game.releasedate:sub(1, 4) or "????"
end

return ui
