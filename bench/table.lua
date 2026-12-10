-- Table microbenchmarks: array access, hash access and object allocation.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")

local function array_sum(rounds, n)
  local t, s = {}, 0
  for _ = 1, rounds do
    for i = 1, n do t[i] = i end
    for i = 1, n do s = s + t[i] end
  end
  return s
end

local function hash_sum(rounds, n)
  local t, s = {}, 0
  for _ = 1, rounds do
    for i = 1, n do t["k" .. i] = i end
    for i = 1, n do s = s + t["k" .. i] end
  end
  return s
end

local function alloc_sum(rounds, n)
  local s = 0
  for _ = 1, rounds do
    for i = 1, n do
      local p = {x = i, y = i + 1}
      s = s + p.x + p.y
    end
  end
  return s
end

b.run("table/array_sum", 200010000000, function() return array_sum(1000, 20000) end)
b.run("table/hash_sum", 800400000, function() return hash_sum(400, 2000) end)
b.run("table/alloc_sum", 2000040000000, function() return alloc_sum(200, 100000) end)
