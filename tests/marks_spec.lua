local json = require("lib.json")
local marks = require("services.marks")

describe("marks", function()
  local files
  before_each(function()
    files = {}
    marks.fs = { read = function(path) return files[path] end, write = function(path, text) files[path] = text end }
    marks.reset()
  end)

  it("marks a game Up next or archived, one at a time, and clears it", function()
    local game = { id = "snes:zelda" }
    marks.set(game, "next", 100)
    assert.equal("next", game.mark)
    marks.set(game, "archived", 200)
    assert.equal("archived", game.mark)
    assert.same({ ["snes:zelda"] = { mark = "archived", since = 200 } }, json.decode(files[marks.FILE]))
    marks.set(game, nil)
    assert.is_nil(game.mark)
    assert.same({}, json.decode(files[marks.FILE]))
  end)

  it("puts the marks back on the games after a restart, keeping those of games that are gone", function()
    files[marks.FILE] = json.encode({ ["snes:zelda"] = { mark = "next", since = 1 }, ["gb:gone"] = { mark = "archived", since = 2 } })
    local zelda, other = { id = "snes:zelda" }, { id = "nes:smb", mark = "next" }
    marks.apply({ zelda, other })
    assert.equal("next", zelda.mark)
    assert.is_nil(other.mark)
    marks.set(other, "archived", 3)
    assert.is_not_nil(json.decode(files[marks.FILE])["gb:gone"])
  end)

  it("lists Up next in the order the games were marked", function()
    local a, b, c = { id = "a", name = "A" }, { id = "b", name = "B" }, { id = "c", name = "C" }
    marks.set(b, "next", 10)
    marks.set(a, "next", 20)
    marks.set(c, "archived", 5)
    assert.same({ b, a }, marks.upNext({ a, b, c }))
  end)
end)
