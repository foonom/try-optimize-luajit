-- Core language and standard library unit tests.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/lib/tap.lua")

-- Numeric for, while, repeat.
local sum = 0
for i = 1, 100 do sum = sum + i end
h.eq(sum, 5050, "numeric for sum")

local n, pow = 0, 1
while n < 10 do n = n + 1; pow = pow * 2 end
h.eq(pow, 1024, "while loop")

local r = 0
repeat r = r + 3 until r >= 10
h.eq(r, 12, "repeat loop")

-- goto is supported by LuaJIT despite the Lua 5.1 baseline.
local g = 0
::again::
g = g + 1
if g < 5 then goto again end
h.eq(g, 5, "goto loop")

-- Strings.
h.eq(("abcdef"):sub(2, 4), "bcd", "string.sub")
h.eq(string.rep("ab", 3), "ababab", "string.rep")
h.eq(string.upper("lua"), "LUA", "string.upper")
h.eq(string.reverse("luajit"), "tijaul", "string.reverse")
h.eq(string.format("%d/%s/%.2f", 7, "x", 1.5), "7/x/1.50", "string.format")
h.eq(string.byte("A"), 65, "string.byte")
h.eq(string.char(76, 117, 97), "Lua", "string.char")
h.ok(string.find("hello world", "world", 1, true) == 7, "string.find plain")
h.eq(string.match("key=value", "(%w+)=(%w+)"), "key", "string.match")
h.eq(string.gsub("a-b-c", "%-", "+"), "a+b+c", "string.gsub")

local words = {}
for w in ("one two three"):gmatch("%a+") do words[#words + 1] = w end
h.eq(table.concat(words, ","), "one,two,three", "string.gmatch")

-- Tables.
local t = {3, 1, 2}
table.sort(t)
h.eq(table.concat(t, ","), "1,2,3", "table.sort")
table.insert(t, 4)
h.eq(t[4], 4, "table.insert append")
table.insert(t, 1, 0)
h.eq(t[1], 0, "table.insert shift")
h.eq(table.remove(t), 4, "table.remove last")
h.eq(table.concat(t, ","), "0,1,2,3", "table.concat")

local a, b = unpack({10, 20, 30})
h.eq(a, 10, "unpack first")
h.eq(b, 20, "unpack second")

-- Closures and upvalues.
local function counter()
  local c = 0
  return function() c = c + 1; return c end
end
local c1, c2 = counter(), counter()
h.eq(c1(), 1, "closure first call")
h.eq(c1(), 2, "closure upvalue")
h.eq(c2(), 1, "closures are independent")

-- Varargs / select.
local function count(...)
  return select("#", ...), ...
end
local cnt, first = count("a", "b", "c")
h.eq(cnt, 3, "select('#')")
h.eq(first, "a", "select vararg")

-- Metatables.
local mt = {
  __index = function(_, k) return k .. "!" end,
  __add = function(x, y) return x.v + y.v end,
  __eq = function(x, y) return x.v == y.v end,
  __tostring = function(x) return "v=" .. x.v end,
}
local A = setmetatable({v = 2}, mt)
local B = setmetatable({v = 3}, mt)
h.eq(A + B, 5, "__add metamethod")
h.eq(A.missing, "missing!", "__index metamethod")
h.eq(tostring(A), "v=2", "__tostring metamethod")
h.ok(A == setmetatable({v = 2}, mt), "__eq metamethod")
h.ok(not (A == B), "__eq false case")

-- Coroutines.
local co = coroutine.create(function(x)
  local y = coroutine.yield(x + 1)
  return y * 2
end)
local ok, y1 = coroutine.resume(co, 10)
h.ok(ok, "coroutine.resume")
h.eq(y1, 11, "coroutine.yield value")
local ok2, y2 = coroutine.resume(co, 5)
h.ok(ok2, "coroutine.resume second")
h.eq(y2, 10, "coroutine return value")
h.eq(coroutine.status(co), "dead", "coroutine status")

-- Error handling.
local pok, perr = pcall(function() error("boom") end)
h.eq(pok, false, "pcall catches error")
h.ok(tostring(perr):find("boom", 1, true) ~= nil, "pcall error message")
h.raises(function() error("expected") end, "error raises")

-- Conversions and math.
h.eq(tonumber("0x10"), 16, "tonumber hex")
h.eq(tonumber("12.5"), 12.5, "tonumber float")
h.eq(math.floor(3.9), 3, "math.floor")
h.eq(math.abs(-7), 7, "math.abs")
h.eq(tostring(nil), "nil", "tostring nil")
h.eq(tostring(true), "true", "tostring bool")

h.done()
