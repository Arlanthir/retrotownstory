local ui = require("ui")

-- Every byte is 7px wide, so widths are easy to reason about.
local font = { getWidth = function(_, text) return #text * 7 end }

describe("ui.truncate", function()
  it("leaves text that fits alone", function()
    assert.equal("Tetris", ui.truncate(font, "Tetris", 100))
  end)

  it("cuts long text with an ellipsis within the width", function()
    local result = ui.truncate(font, "The Legend of Zelda: A Link to the Past", 140)
    assert.equal("The Legend of Zelda...", ui.truncate(font, "The Legend of Zelda: A Link to the Past", 154))
    assert.is_true(font:getWidth(result) <= 140)
    assert.equal("...", result:sub(-3))
  end)

  it("drops trailing spaces before the ellipsis", function()
    assert.equal("Super...", ui.truncate(font, "Super Mario Bros", 63))
  end)

  it("never splits a multi-byte character", function()
    -- At 49px "Pok" plus the first byte of "é" would fit; the cut must back off to "Pok".
    assert.equal("Pok...", ui.truncate(font, "Pokémon Stadium", 49))
    assert.equal("Poké...", ui.truncate(font, "Pokémon Stadium", 56))
  end)

  it("never measures half a multi-byte character, which LÖVE rejects", function()
    local strict = { getWidth = function(_, text)
      assert(utf8.len(text), "UTF-8 decoding error: Invalid UTF-8")
      return #text * 7
    end }
    for width = 21, 140, 7 do
      assert.is_truthy(utf8.len(ui.truncate(strict, "Pokémon Édition Spéciale éééé", width)))
    end
  end)
end)

describe("ui.page", function()
  it("moves a page at a time, the cursor keeping its place on the screen", function()
    assert.same({ 13, 10 }, { ui.page(3, 0, 50, 10, 1) })
    assert.same({ 3, 0 }, { ui.page(13, 10, 50, 10, -1) })
  end)

  it("stops at the last page, and then goes to the ends", function()
    assert.same({ 37, 40 }, { ui.page(32, 35, 50, 10, 1) })
    assert.same({ 50, 40 }, { ui.page(45, 40, 50, 10, 1) })
    assert.same({ 1, 0 }, { ui.page(4, 0, 50, 10, -1) })
    assert.same({ 8, 0 }, { ui.page(5, 0, 8, 10, 1) })
  end)
end)
