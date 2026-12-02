local economy = require("core.economy")
local json = require("lib.json")

local achievements = {}

local function earned(date)
  return type(date) == "string" and date ~= ""
end

-- Unlocks from before `since` (both "YYYY-MM-DD HH:MM:SS", UTC) pay a reduced rate.
local function rate(date, since)
  return date >= since and 1 or economy.PAST_ACHIEVEMENT_RATE
end

-- Pays for the unlocks in a RetroAchievements game progress response that haven't been paid yet.
-- Each achievement pays once for its unlock and once more for the hardcore bonus.
function achievements.credit(state, progress, since)
  local coins = 0
  for _, achievement in pairs(progress.Achievements or {}) do
    local id = tostring(achievement.ID)
    local paid = state.seenAchievements[id]
    local points = tonumber(achievement.Points) or 0
    if earned(achievement.DateEarned) and not paid then
      coins = coins + economy.achievementEarnings(points, false) * rate(achievement.DateEarned, since)
      paid = "softcore"
    end
    if earned(achievement.DateEarnedHardcore) and paid ~= "hardcore" then
      local bonus = economy.achievementEarnings(points, true) - economy.achievementEarnings(points, false)
      coins = coins + bonus * rate(achievement.DateEarnedHardcore, since)
      paid = "hardcore"
    end
    state.seenAchievements[id] = paid
  end
  coins = math.floor(coins + 0.5)
  state.wallet = state.wallet + coins
  if progress.ID then
    local gameId = tostring(progress.ID)
    state.achievementCoins[gameId] = (state.achievementCoins[gameId] or 0) + coins
  end
  return coins
end

-- A game progress response (API_GetGameInfoAndUserProgress) decoded, or nil when it isn't one.
-- Runs on the HTTP thread (see services/http's `parser`), so it must never raise.
function achievements.decodeProgress(body)
  local ok, progress = pcall(json.decode, body)
  return ok and type(progress) == "table" and type(progress.Achievements) == "table" and progress or nil
end

-- A game's achievements in RetroAchievements' display order, each as { id, title, description,
-- points, badge, unlocked, hardcore }, with the set's totals: { list, unlocked, points, pointsEarned }.
function achievements.list(progress)
  local list = {}
  for _, achievement in pairs(progress.Achievements or {}) do
    local hardcore = earned(achievement.DateEarnedHardcore)
    table.insert(list, {
      id = tonumber(achievement.ID) or 0,
      order = tonumber(achievement.DisplayOrder) or 0,
      title = tostring(achievement.Title or ""),
      description = tostring(achievement.Description or ""),
      points = tonumber(achievement.Points) or 0,
      badge = achievement.BadgeName and tostring(achievement.BadgeName) or nil,
      unlocked = hardcore or earned(achievement.DateEarned),
      hardcore = hardcore,
    })
  end
  -- Display order first; RetroAchievements leaves it at 0 for many sets, so ids break ties.
  table.sort(list, function(a, b)
    if a.order ~= b.order then return a.order < b.order end
    return a.id < b.id
  end)
  local totals = { list = list, unlocked = 0, points = 0, pointsEarned = 0 }
  for _, achievement in ipairs(list) do
    totals.points = totals.points + achievement.points
    if achievement.unlocked then
      totals.unlocked = totals.unlocked + 1
      totals.pointsEarned = totals.pointsEarned + achievement.points
    end
  end
  return totals
end

-- Notes game `id`'s award (RetroAchievements' "HighestAwardKind": "beaten-softcore",
-- "beaten-hardcore", "completed" or "mastered", or nil for none) and whether its whole set is
-- unlocked; returns true when that changed what its trophy shows.
local function note(state, id, award, complete)
  local beaten = type(award) == "string" and award:match("^beaten") and true or nil
  complete = (complete or award == "completed" or award == "mastered") or nil
  if state.completedAchievements[id] == complete and state.beatenAchievements[id] == beaten then return false end
  state.completedAchievements[id], state.beatenAchievements[id] = complete, beaten
  return true
end

-- Notes the award of the game in a progress response (fetched with its award), and whether its whole
-- set is unlocked (a set that grows can make it incomplete again); returns true when that changed.
function achievements.noteCompletion(state, progress)
  local totals, id = achievements.list(progress), progress.ID and tostring(progress.ID)
  if not id then return false end
  return note(state, id, progress.HighestAwardKind, #totals.list > 0 and totals.unlocked == #totals.list)
end

-- The awards in an API_GetUserCompletionProgress response, { total, awards = { [game id] = award or
-- false } } (see note), or nil when it isn't one. Runs on the HTTP thread, so it must never raise.
function achievements.decodeAwards(body)
  local ok, page = pcall(json.decode, body or "")
  if not ok or type(page) ~= "table" or type(page.Results) ~= "table" then return nil end
  local awards = {}
  for _, game in ipairs(page.Results) do
    local id = tonumber(game.GameID)
    if id then awards[tostring(id)] = type(game.HighestAwardKind) == "string" and game.HighestAwardKind or false end
  end
  return { total = tonumber(page.Total) or 0, awards = awards }
end

-- Notes `awards` (see decodeAwards); returns true when a trophy changed.
function achievements.noteAwards(state, awards)
  local changed = false
  for id, award in pairs(awards) do
    if note(state, id, award or nil, false) then changed = true end
  end
  return changed
end

-- The trophy a game shows in lists and details: "gold" once it's mastered (or its whole set is
-- unlocked), "beaten" once RetroAchievements says it's beaten, "set" while it has achievements, and
-- nil without any known.
function achievements.trophy(state, game)
  if not game.cheevosId then return nil end
  local id = tostring(game.cheevosId)
  return state.completedAchievements[id] and "gold" or state.beatenAchievements[id] and "beaten" or "set"
end

-- Games scraped with RetroAchievements' ROM hash but no game id get the id from RetroAchievements'
-- per-console game lists. The cache is { fetched, ids }: fetched maps a RetroAchievements console
-- id (as a string) to when its list was fetched (epoch), and ids maps a lowercase ROM hash to a
-- game id. It's saved as plain lines ("fetched <console> <epoch>", "<hash> <id>"), which are much
-- cheaper than JSON to write on the device. It also keeps the ids learned from play (see
-- matchPlays), as `games`: a library game's id to its RetroAchievements id ("game <id> <game id>").
achievements.ID_CACHE = "cheevos.txt"
-- New achievement sets come out all the time, so a console's list is fetched again after this.
achievements.ID_LIST_DAYS = 7

function achievements.decodeIdCache(text)
  local cache = { fetched = {}, ids = {}, games = {} }
  for line in (text or ""):gmatch("[^\n]+") do
    local console, at = line:match("^fetched (%d+) (%d+)$")
    local id, game = line:match("^game (%d+) (.+)$")
    if console then
      cache.fetched[console] = tonumber(at)
    elseif id then
      cache.games[game] = tonumber(id)
    else
      local hash, id = line:match("^(%x+) (%d+)$")
      if hash then cache.ids[hash] = tonumber(id) end
    end
  end
  return cache
end

function achievements.encodeIdCache(cache)
  local lines = {}
  for console, at in pairs(cache.fetched) do
    lines[#lines + 1] = "fetched " .. console .. " " .. at
  end
  for hash, id in pairs(cache.ids) do
    lines[#lines + 1] = hash .. " " .. id
  end
  for game, id in pairs(cache.games) do
    lines[#lines + 1] = "game " .. id .. " " .. game
  end
  return table.concat(lines, "\n") .. "\n"
end

-- Game ids by lowercase ROM hash, from an API_GetGameList response with hashes (h=1); nil if unreadable.
function achievements.hashIds(body)
  local ok, list = pcall(json.decode, body or "")
  if not ok or type(list) ~= "table" then return nil end
  local ids = {}
  for _, game in ipairs(list) do
    for _, hash in ipairs(type(game.Hashes) == "table" and game.Hashes or {}) do
      ids[hash:lower()] = tonumber(game.ID)
    end
  end
  return ids
end

-- Fills in each game's missing cheevosId from its hash, or else from `byGame` (ids by library game
-- id, learned from play). Returns the games it found ids for.
function achievements.resolveIds(games, ids, byGame)
  local found = {}
  for _, game in ipairs(games) do
    local id = not game.cheevosId and (game.cheevosHash and ids[game.cheevosHash] or byGame and byGame[game.id])
    if id then
      game.cheevosId = id
      table.insert(found, game)
    end
  end
  return found
end

-- RetroAchievements console ids whose game list is worth fetching: a game of theirs has a hash but
-- no id, and the list is missing or older than ID_LIST_DAYS. `consoleOf(systemId)` gives the
-- console id (nil for systems without achievements).
function achievements.consolesToRefresh(games, fetched, consoleOf, now)
  local wanted, list = {}, {}
  for _, game in ipairs(games) do
    local console = not game.cheevosId and game.cheevosHash and consoleOf(game.system)
    local at = console and fetched[tostring(console)]
    if console and not wanted[console] and (not at or now - at > achievements.ID_LIST_DAYS * 86400) then
      wanted[console] = true
      table.insert(list, console)
    end
  end
  table.sort(list)
  return list
end

-- Games with neither an id nor a hash (multi-disc .m3u playlists: scrapers hash the playlist, while
-- RetroAchievements hashes its first disc) learn their id from play: the emulator hashes the disc
-- itself, and the game shows up among the player's recently played games on RetroAchievements.
-- A recent game counts when it's on the same console and was last played during the session, give
-- or take PLAY_MARGIN seconds.
achievements.PLAY_MARGIN = 120

-- { id, console, at } per game in an API_GetUserRecentlyPlayedGames response, `at` being its
-- "LastPlayed" (UTC); nil if unreadable.
function achievements.recentGames(body)
  local ok, list = pcall(json.decode, body or "")
  if not ok or type(list) ~= "table" then return nil end
  local recent = {}
  for _, game in ipairs(list) do
    local id, console = tonumber(game.GameID), tonumber(game.ConsoleID)
    if id and console and type(game.LastPlayed) == "string" then
      table.insert(recent, { id = id, console = console, at = game.LastPlayed })
    end
  end
  return recent
end

-- RetroAchievements ids by library game id for `plays` ({ [game id] = { from, to, console } }, a
-- session's start and end epochs), from `recent` (see recentGames). `known` is a set of ids other
-- library games already have, which can't be the match. A play with more than one candidate, or
-- one that shares its only candidate with another play, gets none.
function achievements.matchPlays(plays, recent, known)
  local candidates, claims = {}, {}
  for gameId, play in pairs(plays) do
    local from = os.date("!%Y-%m-%d %H:%M:%S", play.from - achievements.PLAY_MARGIN)
    local to = os.date("!%Y-%m-%d %H:%M:%S", play.to + achievements.PLAY_MARGIN)
    local match
    for _, game in ipairs(recent) do
      if game.console == play.console and not known[game.id] and game.at >= from and game.at <= to then
        match = (match == nil or match == game.id) and game.id or false
      end
    end
    if match then
      candidates[gameId] = match
      claims[match] = (claims[match] or 0) + 1
    end
  end
  local found = {}
  for gameId, id in pairs(candidates) do
    if claims[id] == 1 then found[gameId] = id end
  end
  return found
end

return achievements
