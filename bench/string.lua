-- String microbenchmarks: concatenation, searching and formatting.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")

local haystack = string.rep("abc123xyz,", 1000)

local function concat_rounds(rounds, n)
  local s = 0
  for _ = 1, rounds do
    local t = {}
    for i = 1, n do t[i] = "item" .. i end
    s = s + #table.concat(t, ",")
  end
  return s
end

local function find_rounds(rounds)
  local c = 0
  for _ = 1, rounds do
    local pos = 1
    while true do
      local s, e = string.find(haystack, "123xyz", pos, true)
      if not s then break end
      c = c + (e - s + 1)
      pos = e + 1
    end
  end
  return c
end

local function format_rounds(n)
  local s = 0
  for i = 1, n do
    s = s + #string.format("%d:%s:%.2f", i, "item", i * 0.5)
  end
  return s
end

b.run("string/concat", 4735200, function() return concat_rounds(600, 1000) end)
b.run("string/find", 12000000, function() return find_rounds(2000) end)
b.run("string/format", 3866680, function() return format_rounds(200000) end)
