-- Coroutine microbenchmarks: resume/yield and wrap overhead.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")

local function resume_sum(n)
  local co = coroutine.create(function()
    for i = 1, n do coroutine.yield(i) end
  end)
  local s = 0
  while true do
    local ok, v = coroutine.resume(co)
    assert(ok, v)
    if coroutine.status(co) == "dead" then break end
    s = s + v
  end
  return s
end

local function wrap_sum(n)
  local gen = coroutine.wrap(function()
    for i = 1, n do coroutine.yield(i) end
  end)
  local s = 0
  for _ = 1, n do s = s + gen() end
  return s
end

b.run("coroutine/resume", 80000200000, function() return resume_sum(400000) end)
b.run("coroutine/wrap", 320000400000, function() return wrap_sum(800000) end)
