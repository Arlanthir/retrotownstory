-- GotX ("Games of the X"): the retrohandhelds.gg community's game club picks. Each month has its
-- Games of the Month (one per era: before 1996, 1996-2001, 2002 and later), each quarter a Game of
-- the Quarter (an RPG), each Saturday a RetroBits game, and each year its Games of the Year. The
-- winners come from the GotX Randomizer's database (see assets/gotx/winners.sql), as tab-separated
-- lines; they're matched to the library by ScreenScraper id, or by title for the few without one.
local arcade = require("core.arcade")
local entities = require("core.entities")
local json = require("lib.json")
local roms = require("core.roms")

local gotx = {}

-- The winners the game ships with (scripts/update-gotx.sh), and the newer ones it downloads
-- into the save folder (services/gotxsync).
gotx.SHIPPED = "assets/gotx/winners.tsv"
gotx.DOWNLOADED = "gotx.tsv"

local KINDS = {
  gotm = { name = "Game of the Month", period = "month" },
  rpg = { name = "Game of the Quarter", period = "quarter" },
  retro = { name = "RetroBits", period = "week" },
  goty = { name = "Game of the Year", period = "year" },
  gotwoty = { name = "RetroBits of the Year", period = "year" },
}
gotx.KINDS = KINDS

local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August", "September",
  "October", "November", "December" }
gotx.MONTHS = MONTHS

local function normalize(name)
  return (tostring(name or ""):lower():gsub("[^%w]", ""))
end

-- `{"Super Nintendo"}` or `{NES," GBA"}` (the database's list syntax) as { "Super Nintendo" } or { "NES", "GBA" }.
local function systems(field)
  local list = {}
  for item in field:gsub("^{", ""):gsub("}$", ""):gmatch("[^,]+") do
    local name = item:gsub('"', ""):match("^%s*(.-)%s*$")
    if name ~= "" then table.insert(list, name) end
  end
  return list
end

local FIELDS = { "kind", "date", "theme", "usa", "eu", "japan", "world", "other", "system", "year", "screenscraper",
  "genre", "hours", "nominee" }

local function readLine(line)
  local fields, i = {}, 0
  for value in (line .. "\t"):gmatch("([^\t]*)\t") do
    i = i + 1
    fields[FIELDS[i] or i] = value
  end
  return fields
end

-- The winners in a winners.tsv, oldest first: { kind, date ("YYYY-MM-DD"), theme, title, titles,
-- systems, year, screenscraperId, genre, hours }. Lines of unknown kinds and nominees are skipped.
function gotx.parse(text)
  local winners = {}
  for line in (text or ""):gmatch("[^\n]+") do
    local row = readLine(line)
    if KINDS[row.kind] and row.nominee ~= "nominee" and (row.date or ""):match("^%d%d%d%d%-%d%d%-%d%d") then
      local titles = {}
      for _, field in ipairs({ "usa", "world", "eu", "other", "japan" }) do
        if row[field] and row[field] ~= "" then table.insert(titles, row[field]) end
      end
      table.insert(winners, {
        kind = row.kind,
        date = row.date:sub(1, 10),
        theme = row.theme ~= "" and row.theme or nil,
        title = titles[1] or "?",
        titles = titles,
        systems = systems(row.system or ""),
        year = tonumber(row.year),
        screenscraperId = tonumber(row.screenscraper),
        genre = systems(row.genre or "")[1],
        hours = tonumber(row.hours),
      })
    end
  end
  return winners
end

-- The newest date in `winners`, to tell which copy of the data is the most recent.
function gotx.latestDate(winners)
  local latest = ""
  for _, winner in ipairs(winners) do
    if winner.date > latest then latest = winner.date end
  end
  return latest
end

-- The picks of the moment on `today`: the latest month's Games of the Month (oldest era first),
-- the latest Game of the Quarter and the latest RetroBits.
function gotx.current(winners, today)
  local latest = {}
  for _, winner in ipairs(winners) do
    local period = KINDS[winner.kind].period
    if period ~= "year" and winner.date <= today and winner.date >= (latest[winner.kind] or "") then
      latest[winner.kind] = winner.date
    end
  end
  local picks = {}
  for _, kind in ipairs({ "gotm", "rpg", "retro" }) do
    local group = {}
    for _, winner in ipairs(winners) do
      if winner.kind == kind and winner.date == latest[kind] then table.insert(group, winner) end
    end
    table.sort(group, function(a, b) return (a.year or 0) < (b.year or 0) end)
    for _, winner in ipairs(group) do table.insert(picks, winner) end
  end
  return picks
end

local function addDays(date, days)
  local year, month, day = date:match("^(%d+)-(%d+)-(%d+)")
  return os.date("%Y-%m-%d", os.time({ year = tonumber(year), month = tonumber(month), day = tonumber(day) + days,
    hour = 12 }))
end

local function quarter(date)
  local year, month = date:match("^(%d+)-(%d+)")
  return ("%s-Q%d"):format(year, math.floor((tonumber(month) - 1) / 3) + 1)
end

-- The kinds of picks due on `today` that `winners` doesn't have yet, as a set: a RetroBits a week
-- after the latest one's Saturday, Games of the Month in a month after the latest one's, or a Game
-- of the Quarter in a later quarter. Dates are the picks' own weeks and months, not when they were
-- added.
local function dueKinds(winners, today)
  local latest = {}
  for _, winner in ipairs(winners) do
    if winner.date > (latest[winner.kind] or "") then latest[winner.kind] = winner.date end
  end
  return {
    retro = not latest.retro or addDays(latest.retro, 7) <= today,
    gotm = not latest.gotm or latest.gotm:sub(1, 7) < today:sub(1, 7),
    rpg = latest.rpg ~= nil and quarter(latest.rpg) < quarter(today),
  }
end

function gotx.due(winners, today)
  local kinds = dueKinds(winners, today)
  return kinds.retro or kinds.gotm or kinds.rpg
end

-- Whether to download the winners at `now` (epoch), the last download having been at `last` (epoch,
-- or nil): when a pick is due, every RETRY_HOURS while Games of the Month or a Game of the Quarter
-- are, since they can turn up any time (in the database, or announced, see gotx.promote); only a
-- RetroBits being due waits for the next day, as it only comes with the database's irregular dumps.
gotx.RETRY_HOURS = 6
function gotx.shouldFetch(winners, now, last)
  local kinds = dueKinds(winners, os.date("%Y-%m-%d", now))
  if not (kinds.retro or kinds.gotm or kinds.rpg) then return false end
  if not last then return true end
  if kinds.gotm or kinds.rpg then return now - last >= gotx.RETRY_HOURS * 3600 end
  return os.date("%Y-%m-%d", last) ~= os.date("%Y-%m-%d", now)
end

-- The database is updated by hand, often days after the Games of the Month are announced on
-- retrohandhelds.gg, but it has the month's nominees by then. Its Game of the Month posts (WordPress
-- category 17) name each winner in a heading, "Game of the Month (Pre-1996) – Secret of Mana", so
-- the nominees they name are this month's winners.
gotx.ANNOUNCEMENTS_URL = "https://retrohandhelds.gg/wp-json/wp/v2/posts?categories=17&after=%sT00:00:00&per_page=5&_fields=content"

-- Whether a winners.tsv lacks the Games of the Month of `today`'s month while it has their
-- nominees, so the announcement is worth fetching.
function gotx.unannounced(text, today)
  local month = today:sub(1, 7)
  for _, winner in ipairs(gotx.parse(text)) do
    if winner.kind == "gotm" and winner.date:sub(1, 7) == month then return false end
  end
  for line in (text or ""):gmatch("[^\n]+") do
    local row = readLine(line)
    if row.kind == "gotm" and row.nominee == "nominee" and (row.date or ""):sub(1, 7) == month then return true end
  end
  return false
end

-- The Games of the Month the posts (an API response, as JSON) name in their headings.
function gotx.announcedTitles(body)
  local ok, posts = pcall(json.decode, body or "")
  local titles = {}
  if not ok or type(posts) ~= "table" then return titles end
  for _, post in ipairs(posts) do
    local html = type(post.content) == "table" and post.content.rendered or ""
    for heading in html:gmatch("<[hH]%d[^>]*>(.-)</[hH]%d>") do
      local text = entities.decode(heading:gsub("<[^>]*>", ""))
      local rest = text:match("^%s*Game of the Month%s*%b()(.*)$")
      -- After an en or em dash, a hyphen or a colon.
      local title = rest and rest:gsub("^%s*\226\128[\147\148]", ""):gsub("^%s*[-:]", ""):match("^%s*(.-)%s*$")
      if title and title ~= "" then table.insert(titles, title) end
    end
  end
  return titles
end

-- `text` (a winners.tsv) with the nominees named by `titles` made winners, and how many were. A
-- title matches a nominee by any of its titles, ignoring case and punctuation; one matching no
-- nominee, or nominees of different games, is left out.
function gotx.promote(text, titles)
  local lines = {}
  for line in (text or ""):gmatch("[^\n]+") do table.insert(lines, line) end
  local promoted = 0
  for _, title in ipairs(titles) do
    local wanted, found, game = normalize(title), nil, nil
    for i, line in ipairs(lines) do
      local row = readLine(line)
      if row.nominee == "nominee" then
        for _, field in ipairs({ "usa", "world", "eu", "other", "japan" }) do
          if row[field] ~= "" and normalize(row[field]) == wanted then
            local key = table.concat({ row.usa, row.eu, row.japan, row.world, row.other, row.system, row.screenscraper }, "\t")
            if game and game ~= key then found = false end
            if found == nil then found, game = i, key end
            break
          end
        end
      end
    end
    if found then
      lines[found] = lines[found]:gsub("\tnominee$", "\t")
      promoted = promoted + 1
    end
  end
  return table.concat(lines, "\n") .. "\n", promoted
end

-- "Game of the Month, November 2026", "RetroBits, the week of 31 October 2026",
-- "Game of the Quarter, Q4 2026" or "Game of the Year 2024".
function gotx.when(winner)
  local year, month, day = winner.date:match("^(%d+)-(%d+)-(%d+)")
  year, month, day = tonumber(year), tonumber(month), tonumber(day)
  local period, name = KINDS[winner.kind].period, KINDS[winner.kind].name
  if period == "month" then
    return ("%s, %s %d"):format(name, MONTHS[month], year)
  elseif period == "week" then
    return ("%s, the week of %d %s %d"):format(name, day, MONTHS[month], year)
  elseif period == "quarter" then
    return ("%s, Q%d %d"):format(name, math.floor((month - 1) / 3) + 1, year)
  end
  -- Games of the Year are picked in the new year, for the one before.
  return ("%s %d"):format(name, month <= 6 and year - 1 or year)
end

-- What a winner was, to finish "Did you know <game> was ...": "Game of the Month in November 2026",
-- "the RetroBits pick for the week of 31 October 2026", "Game of the Quarter in Q4 2026" or
-- "a Game of the Year for 2024".
function gotx.title(winner)
  local when = gotx.when(winner)
  local name, rest = when:match("^(.-), (.+)$")
  if not name then return "a " .. when:gsub("(%d+)$", "for %1") end
  if winner.kind == "retro" then return "the RetroBits pick for " .. rest end
  return ("%s in %s"):format(name, rest)
end

-- A Game of the Month's era, from its year.
function gotx.era(winner)
  local year = winner.year or 0
  return year < 1996 and "before 1996" or year <= 2001 and "1996 to 2001" or "2002 and later"
end

-- The library game each winner is, as { [winner] = game }: by ScreenScraper id, or by any of the
-- winner's titles for the few without one. `games` is every game in the library.
function gotx.match(winners, games)
  local byId, byName = {}, {}
  for _, game in ipairs(games) do
    if game.screenscraperId and not byId[game.screenscraperId] then byId[game.screenscraperId] = game end
    local name = normalize(game.name)
    if name ~= "" and not byName[name] then byName[name] = game end
  end
  local matched = {}
  for _, winner in ipairs(winners) do
    local game = winner.screenscraperId and byId[winner.screenscraperId]
    if not game and not winner.screenscraperId then
      for _, title in ipairs(winner.titles) do
        game = byName[normalize(title)]
        if game then break end
      end
    end
    matched[winner] = game
  end
  return matched
end

-- Everything the town needs from GotX on `today`, given the built catalog and the library's arcade
-- games (which the catalog leaves out): { winners, current (the picks of the moment), gameOf
-- ({ [winner] = library game }), winnersOf ({ [game id] = its winners }), loans ({ [game id] =
-- winner }) }. Current console picks in the library that the player doesn't own, and whose ROM is
-- there, are on loan: playable like owned games, on any console, until the next pick of their kind.
-- Arcade picks aren't loaned: they stand in the Arcade Club instead (see arcade.cabinets).
function gotx.attach(winners, built, state, today, arcadeGames)
  local games = {}
  for _, game in ipairs(arcadeGames or {}) do table.insert(games, game) end
  for _, entry in pairs(built.bySystem) do
    for _, group in ipairs({ entry.owned, entry.locked }) do
      for _, game in ipairs(group) do table.insert(games, game) end
    end
  end
  local gameOf, winnersOf = gotx.match(winners, games), {}
  for _, winner in ipairs(winners) do
    local game = gameOf[winner]
    if game then
      winnersOf[game.id] = winnersOf[game.id] or {}
      table.insert(winnersOf[game.id], winner)
    end
  end
  local current, loans = gotx.current(winners, today), {}
  for _, winner in ipairs(current) do
    local game = gameOf[winner]
    if game and not arcade.isArcade(game) and not state.owned[game.id] and roms.present(game) then
      loans[game.id] = winner
    end
  end
  return { winners = winners, current = current, gameOf = gameOf, winnersOf = winnersOf, loans = loans }
end

return gotx
