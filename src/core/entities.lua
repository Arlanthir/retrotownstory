-- Decodes XML and HTML character references ("&amp;", "&#8211;", "&#x2019;") into UTF-8.
local entities = {}

local NAMED = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " " }

local function utf8char(code)
  if code < 0x80 then
    return string.char(code)
  elseif code < 0x800 then
    return string.char(0xC0 + math.floor(code / 0x40), 0x80 + code % 0x40)
  elseif code < 0x10000 then
    return string.char(0xE0 + math.floor(code / 0x1000), 0x80 + math.floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
  end
  return string.char(0xF0 + math.floor(code / 0x40000), 0x80 + math.floor(code / 0x1000) % 0x40,
    0x80 + math.floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
end

function entities.decode(text)
  return (text:gsub("&(#?)([xX]?)(%w+);", function(hash, hex, name)
    if hash == "#" then
      local code = tonumber(name, hex ~= "" and 16 or 10)
      return code and utf8char(code)
    end
    return NAMED[hex .. name]
  end))
end

return entities
