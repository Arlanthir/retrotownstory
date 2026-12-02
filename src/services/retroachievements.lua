-- Checks played games' RetroAchievements progress and pays for unlocks (see core/achievements.lua).
local achievements = require("core.achievements")
local catalog = require("core.catalog")
local consoles = require("core.consoles")
local http = require("services.http")
local log = require("core.log")

local retroachievements = {}

-- Lives next to retrotownstory.love so players can edit it on the SD card.
retroachievements.CONFIG = "retroachievements.txt"
-- With the game's award (a=1), for its trophy.
retroachievements.PROGRESS_URL = "https://retroachievements.org/API/API_GetGameInfoAndUserProgress.php?g=%d&u=%s&y=%s&a=1"
-- Every game the player has played, with its award, a page (of up to 500) at a time.
retroachievements.AWARDS_URL = "https://retroachievements.org/API/API_GetUserCompletionProgress.php?u=%s&y=%s&c=500&o=%d"
retroachievements.AWARDS_PAGE = 500
-- A console's games that have achievements, with their ROM hashes.
retroachievements.GAME_LIST_URL = "https://retroachievements.org/API/API_GetGameList.php?i=%d&h=1&f=1&y=%s"
-- The player's recently played games, to learn the ids of games with no hash (see achievements.matchPlays).
retroachievements.RECENT_URL = "https://retroachievements.org/API/API_GetUserRecentlyPlayedGames.php?u=%s&y=%s&c=50"

-- Reads "key=value" lines; a line with only a key-like value counts as the API key.
function retroachievements.parseConfig(text)
  local config = {}
  for line in (text or ""):gmatch("[^\r\n]+") do
    local key, value = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
    if key then
      config[key:lower()] = value
    elseif line:match("^%s*%w+%s*$") then
      config.apikey = line:match("%w+")
    end
  end
  return config
end

local function readConfig()
  local file = io.open(love.filesystem.getSourceBaseDirectory() .. "/" .. retroachievements.CONFIG, "r")
  if not file then return nil end
  local text = file:read("*a")
  file:close()
  return retroachievements.parseConfig(text)
end

local function urlEncode(text)
  return (text:gsub("[^%w%-_%.~]", function(c) return ("%%%02X"):format(c:byte()) end))
end

-- Owned (and loaned) games played since the last launch get their achievements checked at the next sync.
-- Games with only a ROM hash wait for the sync to look up their id. Games with neither, launched
-- from here, wait for it to find them among the player's recently played games.
-- `playable(game)` tells owned games and GotX loans apart from the rest (default: owned games).
-- `sessions` maps a game id to its last session launched from here ({ start, seconds }), if any.
function retroachievements.queue(state, played, playable, sessions)
  playable = playable or function(game) return state.owned[game.id] end
  sessions = sessions or {}
  for _, game in ipairs(played) do
    local session = sessions[game.id]
    local console = consoles.get(game.system)
    if not playable(game) then
      log("retroachievements: played %s, not owned", game.name)
    elseif not game.cheevosId and game.cheevosHash then
      log("retroachievements: played %s, queued its ROM hash to look up its id", game.name)
      state.pendingAchievementHashes[game.cheevosHash] = true
    elseif not game.cheevosId and session and console and console.ra then
      log("retroachievements: played %s, no id or hash, will look for it among recently played games", game.name)
      state.pendingAchievementPlays[game.id] =
        { from = session.start, to = session.start + session.seconds, console = console.ra }
    elseif not game.cheevosId then
      log("retroachievements: played %s, no RetroAchievements id or hash in its metadata", game.name)
    else
      log("retroachievements: played %s, queued game %d", game.name, game.cheevosId)
      state.pendingAchievementGames[tostring(game.cheevosId)] = true
    end
  end
end

-- Tracking counts from the first game session launched from the game (an epoch), or from now without sessions.
-- Times are "YYYY-MM-DD HH:MM:SS" in UTC, like RetroAchievements' dates, so they compare as strings.
function retroachievements.trackingSince(current, firstSession, now)
  local since = current ~= "" and current or os.date("!%Y-%m-%d %H:%M:%S", now)
  local first = firstSession and os.date("!%Y-%m-%d %H:%M:%S", firstSession)
  return first and first < since and first or since
end

-- The player's RetroAchievements account, { username, apikey }, or nil when it isn't set up.
local function account(app)
  local config = readConfig()
  local credentials = app.backend.raCredentials and app.backend.raCredentials()
  local username = config and (config.username or credentials and credentials.username)
  if config and config.apikey and username then return { username = username, apikey = config.apikey } end
  return nil
end

function retroachievements.isSetUp(app)
  return account(app) ~= nil
end

-- Fetches a game's achievements and the player's progress (decoded on the HTTP thread), noting
-- whether the set is complete (see achievements.noteCompletion);
-- `callback(progress)` gets nil when the account isn't set up or RetroAchievements didn't answer.
function retroachievements.progress(app, gameId, callback, user)
  user = user or account(app)
  if not user then return callback(nil) end
  http.get(retroachievements.PROGRESS_URL:format(tonumber(gameId), urlEncode(user.username), urlEncode(user.apikey)),
    function(progress)
      if progress and app.state and achievements.noteCompletion(app.state, progress) then app:persist() end
      callback(progress)
    end, "core.achievements:decodeProgress")
end

-- Pays an owned game's unlocks that haven't been paid yet (see achievements.credit), and announces
-- them; returns the coins.
function retroachievements.credit(app, gameId, progress)
  local state = app.state
  local coins = achievements.credit(state, progress, state.achievementsSince)
  state.pendingAchievementGames[tostring(gameId)] = nil
  app:persist()
  log("retroachievements: game %s paid %d coins", gameId, coins)
  return coins
end

-- Once a day, notes the award of every game the player has played (beaten or mastered, here or
-- anywhere else), for their trophies; the games played here are noted as they're checked.
local function fetchAwards(app, user)
  local state, today = app.state, os.date("%Y-%m-%d")
  if state.awardsFetched == today then return end
  local awards = {}
  local function page(offset)
    http.get(retroachievements.AWARDS_URL:format(urlEncode(user.username), urlEncode(user.apikey), offset), function(result)
      if not result then
        log("retroachievements: couldn't get the games' awards, will retry next launch")
        return
      end
      for id, award in pairs(result.awards) do awards[id] = award end
      if offset + retroachievements.AWARDS_PAGE < result.total then return page(offset + retroachievements.AWARDS_PAGE) end
      -- Trophies read the state as they're drawn, so they show the new awards at once.
      achievements.noteAwards(state, awards)
      state.awardsFetched = today
      app:persist()
      log("retroachievements: noted the awards of %d games", result.total)
    end, "core.achievements:decodeAwards")
  end
  page(0)
end

-- Fetches every pending game in the background; games that fail (e.g. offline) stay pending.
-- First, owned consoles with games that have a ROM hash but no id get their game lists (see
-- core/achievements), which can turn pending hashes into games to check.
-- `firstSession` is the start epoch of the first game session launched from the game, if any.
function retroachievements.sync(app, firstSession)
  local state = app.state
  local user = account(app)
  if not user then
    log("retroachievements: no API key or username in %s, skipping", retroachievements.CONFIG)
    return
  end
  state.achievementsSince = retroachievements.trackingSince(state.achievementsSince, firstSession, os.time())
  app:persist()

  local total = 0
  local function check(gameId)
    retroachievements.progress(app, gameId, function(progress)
      if not progress then
        log("retroachievements: couldn't check game %s, will retry next launch", gameId)
        return
      end
      local coins = retroachievements.credit(app, gameId, progress)
      total = total + coins
      if coins > 0 then
        app:announce(("+%d coins from achievements"):format(total))
      end
    end, user)
  end

  -- Pending hashes the cache already knows become games to check.
  local cache = app.cheevos
  local function promoteHashes()
    for hash in pairs(state.pendingAchievementHashes) do
      local id = cache.ids[hash]
      if id then
        state.pendingAchievementHashes[hash] = nil
        state.pendingAchievementGames[tostring(id)] = true
        log("retroachievements: ROM hash %s is game %d", hash, id)
      end
    end
  end
  promoteHashes()

  local count = 0
  for _ in pairs(state.pendingAchievementGames) do count = count + 1 end
  log("retroachievements: checking %d games as %s, counting unlocks since %s", count, user.username, state.achievementsSince)
  for gameId in pairs(state.pendingAchievementGames) do check(gameId) end
  fetchAwards(app, user)

  local games = catalog.allGames(app.backend)
  if next(state.pendingAchievementPlays) then
    http.get(retroachievements.RECENT_URL:format(urlEncode(user.username), urlEncode(user.apikey)), function(body)
      local recent = achievements.recentGames(body)
      if not recent then
        log("retroachievements: couldn't get recently played games, will retry next launch")
        return
      end
      local known = {}
      for _, game in ipairs(games) do
        if game.cheevosId then known[game.cheevosId] = true end
      end
      local found = achievements.matchPlays(state.pendingAchievementPlays, recent, known)
      for _, game in ipairs(games) do
        local id = state.pendingAchievementPlays[game.id] and found[game.id]
        if id then
          log("retroachievements: %s is game %d, from recently played games", game.name, id)
          game.cheevosId = id
          cache.games[game.id] = id
          state.pendingAchievementGames[tostring(id)] = true
          check(tostring(id))
        elseif state.pendingAchievementPlays[game.id] then
          log("retroachievements: %s isn't among recently played games", game.name)
        end
      end
      state.pendingAchievementPlays = {}
      app:persist()
      if next(found) then love.filesystem.write(achievements.ID_CACHE, achievements.encodeIdCache(cache)) end
    end)
  end

  local inLibrary = {}
  for _, game in ipairs(games) do
    if game.cheevosHash then inLibrary[game.cheevosHash] = true end
  end
  -- Only owned consoles' lists: every game that can show a trophy (collection, stores, billboards,
  -- TV, villagers) is on one. A console bought now gets its list at the next start.
  local function ownedConsoleOf(systemId)
    local console = state.ownedConsoles[systemId] and consoles.get(systemId)
    return console and console.ra
  end
  local wanted = achievements.consolesToRefresh(games, cache.fetched, ownedConsoleOf, os.time())
  if #wanted == 0 then
    -- Hashes with no id in fresh lists belong to games without achievements.
    if next(state.pendingAchievementHashes) then
      state.pendingAchievementHashes = {}
      app:persist()
    end
    return
  end
  log("retroachievements: looking up ids by ROM hash on %d consoles", #wanted)
  local remaining = #wanted
  for _, console in ipairs(wanted) do
    http.get(retroachievements.GAME_LIST_URL:format(console, urlEncode(user.apikey)), function(ids)
      remaining = remaining - 1
      if ids then
        cache.fetched[tostring(console)] = os.time()
        for hash, id in pairs(ids) do
          if inLibrary[hash] then cache.ids[hash] = id end
        end
        local found = achievements.resolveIds(games, ids)
        log("retroachievements: console %d gave ids to %d games", console, #found)
        local before = {}
        for gameId in pairs(state.pendingAchievementGames) do before[gameId] = true end
        -- Owned games that only now have an id have never had their unlocks checked.
        for _, game in ipairs(found) do
          if state.owned[game.id] then state.pendingAchievementGames[tostring(game.cheevosId)] = true end
        end
        promoteHashes()
        for gameId in pairs(state.pendingAchievementGames) do
          if not before[gameId] then check(gameId) end
        end
      else
        log("retroachievements: couldn't get console %d's game list, will retry next launch", console)
      end
      -- Hashes still waiting are looked up from the cache again at the next sync, so this doesn't
      -- need to save the (large) save file.
      if remaining == 0 then
        love.filesystem.write(achievements.ID_CACHE, achievements.encodeIdCache(cache))
      end
    end, "core.achievements:hashIds")
  end
end

return retroachievements
