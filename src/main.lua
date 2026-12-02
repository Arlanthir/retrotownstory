local backend = require("backends.backend")
local achievements = require("core.achievements")
local arcade = require("core.arcade")
local catalog = require("core.catalog")
local consoles = require("core.consoles")
local badges = require("services.badges")
local covers = require("services.covers")
local daily = require("core.daily")
local gotx = require("core.gotx")
local roms = require("core.roms")
local esplay = require("services.esplay")
local favorites = require("services.favorites")
local marks = require("services.marks")
local gotxsync = require("services.gotxsync")
local http = require("services.http")
local input = require("core.input")
local launcher = require("services.launcher")
local library = require("services.library")
local log = require("core.log")
local playtime = require("services.playtime")
local progression = require("core.progression")
local retroachievements = require("services.retroachievements")
local save = require("core.save")
local scenes = require("core.scenes")
local selectbutton = require("core.selectbutton")
local stores = require("core.stores")
local ui = require("ui")
local version = require("core.version")
local town = require("world.town")
local Loading = require("scenes.loading")
local Menu = require("scenes.menu")
local Intro = require("scenes.intro")
local Title = require("scenes.title")
local Town = require("scenes.town")

local app = { town = town.parse(require("world.townmap")) }
local showFps = false
local selectTracker = selectbutton.new()
local screenshotIn -- dev aid: `--screenshot <seconds>` saves screenshot.png to the save dir, then quits

function app:persist()
  save.write(love.filesystem, self.state)
end

-- Shows a short message where the player walks, in town or at home (now, or when they're back from a menu).
-- Messages queue up and show one after another.
app.announcements = {}
function app:announce(message)
  table.insert(self.announcements, message)
end

local function isConsole(systemId)
  return consoles.get(systemId) ~= nil
end

-- The library's arcade games (the catalog only has consoles'), as the settings show them.
local function arcadeGames(self)
  local games = {}
  for _, system in ipairs(self.backend.listSystems()) do
    if arcade.SYSTEMS[system.id] then
      for _, game in ipairs(self.backend.listGames(system.id)) do
        if catalog.isShown(game, self.settings) then table.insert(games, game) end
      end
    end
  end
  return games
end

-- Rebuilds everything derived from the save after it changes.
function app:rebuild()
  self.catalog = catalog.build(self.backend, self.state, isConsole, self.settings)
  self.catalog.gotx = gotx.attach(self.gotxWinners or {}, self.catalog, self.state, os.date("%Y-%m-%d"),
    arcadeGames(self))
  self.stores = stores.list(self.state, self.catalog, progression.timeline(self.catalog.systems), os.date("%Y-%m-%d"),
    love.math.random)
end

-- Whether the player can play `game`: they own it, or it's a GotX pick on loan (see core/gotx).
function app:canPlay(game)
  return self.state.owned[game.id] or (self.catalog and self.catalog.gotx.loans[game.id]) ~= nil
end

-- The GotX winners: the copy the game ships with, or the one downloaded since (see services/gotxsync),
-- whichever is newer.
local function loadGotx()
  local shipped = gotx.parse(love.filesystem.read(gotx.SHIPPED))
  local downloaded = gotx.parse(love.filesystem.read(gotx.DOWNLOADED))
  return gotx.latestDate(downloaded) > gotx.latestDate(shipped) and downloaded or shipped
end

-- Rebuilds after the save changes, then saves it.
function app:refresh()
  self:rebuild()
  self:persist()
end

-- After Settings change which games are shown: the stores, collection and town follow at once.
-- Inside a building, the town catches up when the player walks out. On the title screen, a game
-- already set up (see `prepare`) is set up again with them.
function app:applySettings()
  local settings = self.settings
  log("settings: peripheral games %s, Japanese-only games %s", settings.showPeripheral and "shown" or "hidden",
    settings.showJapanese and "shown" or "hidden")
  save.writeSettings(love.filesystem, settings)
  if self.catalog then self:rebuild() end
  self:rebuildTown()
end

-- Redraws the town after what it shows changed; inside a building, it catches up on the way out.
function app:rebuildTown()
  if self.townScene and not self.townScene.inside then self.townScene:rebuild() end
end

local function argValue(args, flag)
  for i, value in ipairs(args) do
    if value == flag then
      return args[i + 1]
    end
  end
  return nil
end

-- Takes the game list once the background thread has read it (see services/library).
local function adoptLibrary(listing)
  app.backend.useListing(listing)
  local count = 0
  for _, games in pairs(listing.games) do count = count + #games end
  local timings = listing.timings
  log("backend=%s systems=%d games=%d parsed in %.2fs%s", app.backend.name, #listing.systems, count, listing.seconds,
    timings and (" (read %.2fs, parse %.2fs, cache %.2fs; %d systems parsed, %d cached)")
      :format(timings.read, timings.parse, timings.cache, timings.parsed, timings.cached) or "")
end

-- Gives the frame back while setting up runs in the background (see `prepareSoon`).
local function pause()
  if coroutine.running() then coroutine.yield() end
end

-- Sets up the continued (or a new) game from the library and the save, without saving anything,
-- so the title screen can get the likely choice ready while it waits (see `start`).
local function prepare(newGame)
  local sessions = playtime.parseLog(love.filesystem.read(playtime.LOG))
  app.sessions = sessions
  app.state = newGame and save.defaults() or app.listing.saved
  if app.state.seed == "" then app.state.seed = ("%08x"):format(love.math.random(0, 0x7fffffff)) end
  daily.useSeed(app.state.seed)
  app.announcements = {}
  if newGame then
    -- Play logged so far belongs to the previous game, and achievements count from now.
    app.state.consumedSessions = #sessions
  end
  local games = catalog.allGames(app.backend)
  favorites.apply(games)
  marks.apply(games)
  app.cheevos = app.listing.cheevos
  achievements.resolveIds(games, app.cheevos.ids, app.cheevos.games)
  -- New players get their first console from Professor Cork, in the museum.
  app.state.initialized = true
  progression.syncOwnedConsoles(app.state, games)
  -- Games launched from here since the last start: the launcher only starts games the player could
  -- play (owned, or on loan), even if a GotX loan has ended since. Each has its last session.
  local launched = {}
  for i = app.state.consumedSessions + 1, #sessions do launched[sessions[i].id] = sessions[i] end
  local earned, played = playtime.credit(app.state, app.backend, games, sessions)
  if earned > 0 then app:announce(("+%d coins from play"):format(earned)) end
  for _, game in ipairs(played) do
    app.state.lastPlayed[game.id] = os.time()
  end
  pause()
  app.gotxWinners = app.gotxWinners or loadGotx()
  app:rebuild()
  retroachievements.queue(app.state, played, function(game) return launched[game.id] or app:canPlay(game) end, launched)
  app.prepared = { newGame = newGame, firstSession = not newGame and sessions[1] and sessions[1].start or nil }
end

-- Starts preparing `newGame` a step per frame (see `love.update`), so the title screen keeps responding.
local function prepareSoon(newGame)
  app.preparing = { newGame = newGame, routine = coroutine.create(prepare) }
end

local function prepareStep()
  local routine = app.preparing.routine
  local ok, err = coroutine.resume(routine, app.preparing.newGame)
  if not ok then error(debug.traceback(routine, err), 0) end
  if coroutine.status(routine) == "dead" then app.preparing = nil end
end

local function isPrepared(newGame)
  return app.prepared ~= nil and app.prepared.newGame == newGame
end

-- Finishes setting up `newGame` now, carrying on from where the background left off.
local function prepareNow(newGame)
  if isPrepared(newGame) then return end
  if not (app.preparing and app.preparing.newGame == newGame) then prepareSoon(newGame) end
  while app.preparing do prepareStep() end
end

-- Launches `game`; Retro Town Story starts again where the player is now once it's over. An arcade game
-- puts its art on the player's cabinet at home.
-- A game whose ROM is gone returns a message to show instead.
function app:launch(game)
  if not roms.present(game) then return "This game's ROM is missing." end
  if arcade.isArcade(game) then
    self.state.cabinetGame = game.id
    self:persist()
  end
  launcher.launch(self.backend, game, self.townScene and self.townScene:location())
end

-- `location` (optional, see Town:location) is where the player was when they launched a game.
local function enterTown(location)
  app:persist()
  retroachievements.sync(app, app.prepared.firstSession)
  -- Newer GotX picks change the board, the loans, the GotX store and what villagers say.
  gotxsync.sync(app.gotxWinners, function(winners)
    app.gotxWinners = winners
    app:refresh()
    app:rebuildTown()
  end)
  -- Once ES has the play, its gametime has grown by what the session log already paid for.
  esplay.sync(app.backend, catalog.allGames(app.backend), app.sessions, function(game, total)
    app.state.creditedGametime[game.id] = (app.state.creditedGametime[game.id] or 0) + total.seconds
    app:persist()
  end)
  input.ignoreFor(0.5)
  local town = Town.new(app)
  app.townScene = town
  scenes.switch(town)
  if not app.state.introDone then
    -- A new game: meet Professor Cork, then wake up at home.
    town:wakeUpAtHome()
    scenes.push(Intro.new(app))
  elseif location then
    town:restore(location)
  else
    town:wakeUpAtHome() -- Continue
  end
end

-- Continues (or starts a new game) right away when it's ready; otherwise shows a loading message
-- until the library is read and the game set up.
local function start(newGame, location)
  app.started = true
  if isPrepared(newGame) then
    enterTown(location)
    return
  end
  scenes.switch(Loading.new("Loading your library...", function()
    prepareNow(newGame)
    enterTown(location)
  end, function() return app.listing ~= nil end))
end

function love.quit()
  log("quit")
end

function love.load(args)
  love.graphics.setDefaultFilter("nearest", "nearest")
  ui.load()

  screenshotIn = tonumber(argValue(args, "--screenshot"))
  input.setNintendoLayout(argValue(args, "--layout") == "nintendo")
  input.setHandler(function(action)
    if action == "select" then
      -- Ten quick presses: a cheat for coins, once the game has started.
      if selectbutton.tap(selectTracker, love.timer.getTime()) and app.townScene then
        app.state.wallet = app.state.wallet + selectbutton.CHEAT_COINS
        app:persist()
        app:announce(("+%d coins"):format(selectbutton.CHEAT_COINS))
        log("cheat: +%d coins", selectbutton.CHEAT_COINS)
      end
    else
      scenes.action(action)
    end
  end)
  -- A direction held while walking through a door shouldn't keep scrolling the screen it opens.
  scenes.onChange = input.stopRepeats

  app.backend = backend.select(argValue(args, "--backend"))
  roms.useCheck(app.backend.hasRom)
  library.start(app.backend.name)
  log("Retro Town Story %s started with: %s", version, table.concat(args, " "))
  app.hasSave = love.filesystem.getInfo(save.FILE) ~= nil
  app.settings = save.loadSettings(love.filesystem)
  -- Back from a game it launched: straight back to where the player was.
  local resume = launcher.consumeResume()
  if resume and app.hasSave then
    log("resuming after %s", tostring(resume.game))
    start(false, resume.location)
  else
    scenes.switch(Title.new(app.hasSave, start, app.town, function() scenes.push(Menu.settings(app)) end))
  end
end

function love.update(dt)
  if not app.listing then
    app.listing = library.poll()
    if app.listing then
      adoptLibrary(app.listing)
      -- Get the title screen's first option ready: Continue, or New Game without a save.
      if not app.started then prepareSoon(not app.hasSave) end
    end
  elseif app.preparing and not app.started then
    prepareStep()
  end
  covers.update()
  badges.update()
  http.update()
  input.update(dt)
  if selectbutton.hold(selectTracker, dt, input.isDown("select")) then showFps = not showFps end
  scenes.update(dt)
  if screenshotIn then
    screenshotIn = screenshotIn - dt
    if screenshotIn <= 0 then
      screenshotIn = nil
      love.graphics.captureScreenshot(function(image)
        image:encode("png", "screenshot.png")
        love.event.quit()
      end)
    end
  end
end

function love.draw()
  love.graphics.clear(ui.colors.background)
  scenes.draw()
  if showFps then
    love.graphics.setFont(ui.fonts.small)
    love.graphics.setColor(0, 0, 0, 0.7)
    love.graphics.rectangle("fill", 4, 4, 56, 18, 4)
    love.graphics.setColor(0.4, 1, 0.4)
    love.graphics.print(("%d fps"):format(love.timer.getFPS()), 10, 7)
  end
end

love.keypressed = input.keypressed
love.keyreleased = input.keyreleased
love.gamepadpressed = input.gamepadpressed
love.gamepadreleased = input.gamepadreleased
