local json = require("lib.json")

-- The player's own marks on the games they can play: "next" (Up next, games they mean to play next)
-- or "archived" (games they're done with, or don't want to play anymore), one at a time. They're kept
-- in marks.json in the save folder, apart from the save, so a New Game keeps them, as
-- { [game id] = { mark, since (epoch) } }, and set on the games themselves at startup as `game.mark`.
local marks = {}

marks.FILE = "marks.json"
marks.fs = love and love.filesystem -- read and write; tests swap in their own

local saved -- game id -> { mark, since }

local function load()
  if not saved then
    local ok, data = pcall(json.decode, marks.fs.read(marks.FILE) or "")
    saved = ok and type(data) == "table" and data or {}
  end
  return saved
end

-- Forgets what was read, for tests.
function marks.reset()
  saved = nil
end

-- At startup: sets each game's mark (`games` is every game in the library). Marks of games that are
-- no longer in the library are kept, in case they come back.
function marks.apply(games)
  local all = load()
  for _, game in ipairs(games) do
    local entry = all[game.id]
    game.mark = type(entry) == "table" and entry.mark or nil
  end
end

-- Marks `game` with `mark` ("next", "archived" or nil to clear it).
function marks.set(game, mark, now)
  local all = load()
  game.mark = mark
  all[game.id] = mark and { mark = mark, since = now or os.time() } or nil
  marks.fs.write(marks.FILE, json.encode(all))
end

-- The `games` marked Up next, in the order they were marked.
function marks.upNext(games)
  local all, list = load(), {}
  for _, game in ipairs(games) do
    if game.mark == "next" then table.insert(list, game) end
  end
  local function since(game) return all[game.id] and all[game.id].since or 0 end
  table.sort(list, function(a, b)
    if since(a) ~= since(b) then return since(a) < since(b) end
    return a.name < b.name
  end)
  return list
end

return marks
