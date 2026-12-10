-- JIT engine unit tests: enable/disable, trace creation, flush.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/lib/tap.lua")

h.eq(type(jit), "table", "jit library present")
h.ok(jit.version:match("^LuaJIT") ~= nil, "jit.version")
h.eq(type(jit.status()), "boolean", "jit.status type")
h.ok(jit.status(), "JIT engine enabled")

local function hot(n)
  local s = 0
  for i = 1, n do s = s + i * 2 end
  return s
end

jit.flush()
for _ = 1, 20 do
  h.eq(hot(1000), 1001000, "hot loop result")
end

local ju = require("jit.util")
local traces = 0
for i = 1, 50 do
  if ju.traceinfo(i) then traces = traces + 1 end
end
h.ok(traces > 0, "JIT compiled at least one trace")

-- jit.off() must fall back to the interpreter and jit.on() restore the JIT.
jit.off()
h.eq(hot(100), 10100, "hot loop with JIT off")
jit.on()
h.eq(hot(100), 10100, "hot loop with JIT on")

jit.flush()
h.eq(hot(1000), 1001000, "hot loop after flush")

h.done()
