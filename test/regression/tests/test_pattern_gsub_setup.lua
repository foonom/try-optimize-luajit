-- Regression: string.gsub resolves the replacement string/number and length
-- once per call (GSubRepl in src/lib_string.c) instead of calling lua_type()
-- and lua_tolstring() for every match. The hoisted template must produce the
-- same output and match count as the original per-match lookup for captures,
-- %0/%%/literals, embedded NULs, a trailing bare % (which emits a NUL byte),
-- numeric replacements, limits and anchors. Function/table replacements must
-- still be invoked/consulted per match and see the current capture values.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, format = string.byte, string.format

local function hexbytes(s)
  local t = {}
  for i = 1, #s do t[i] = format("%02x", byte(s, i)) end
  return table.concat(t)
end

-- String replacement with captures and mixed literal/%0/%% template pieces.
local out, n = ("x1,x22,x333"):gsub("x(%d+)", "<%1>")
h.eq(out, "<1>,<22>,<333>", "capture template over repeated matches")
h.eq(n, 3, "capture template match count")
out, n = ("a1b2"):gsub("%d", "[%0]")
h.eq(out, "a[1]b[2]", "%0 inserts the whole match")
h.eq(n, 2, "%0 match count")
out, n = ("abc"):gsub("b", "%%")
h.eq(out, "a%c", "%% emits a literal percent")
h.eq(n, 1, "%% match count")
out, n = ("hello"):gsub(".", "%0")
h.eq(out, "hello", "identity template %0")
h.eq(n, 5, "identity template match count")
out, n = ("abc"):gsub("b", "longliteraltext")
h.eq(out, "alongliteraltextc", "plain literal template")
h.eq(n, 1, "plain literal match count")

-- A trailing bare '%' follows the same add_s() path as upstream and emits
-- the pattern NUL terminator as one output byte.
out, n = ("ab"):gsub("a", "%")
h.eq(hexbytes(out), "0062", "trailing bare percent emits NUL byte")
h.eq(n, 1, "trailing bare percent match count")

-- Embedded NUL bytes in the template are payload and copied per match.
out, n = ("ab"):gsub(".", "x\0y")
h.eq(hexbytes(out), "780079780079", "embedded NUL template copied per match")
h.eq(n, 2, "embedded NUL match count")

-- Numeric replacements are converted once and reused for every match.
out, n = ("abc"):gsub("%a", 7)
h.eq(out, "777", "integer replacement reused")
h.eq(n, 3, "integer replacement match count")
out, n = ("aaa"):gsub("a", 0)
h.eq(out, "000", "zero replacement reused")
h.eq(n, 3, "zero replacement match count")
out, n = ("aaa"):gsub("a", 12.5)
h.eq(out, "12.512.512.5", "float replacement reused")
h.eq(n, 3, "float replacement match count")
out, n = ("aaa"):gsub("a", 5, 0)
h.eq(out, "aaa", "zero limit keeps input")
h.eq(n, 0, "zero limit match count")

-- Limits, anchors and position captures.
out, n = ("aaaa"):gsub("a", "b", 2)
h.eq(out, "bbaa", "limit stops after two substitutions")
h.eq(n, 2, "limit match count")
out, n = ("aaaa"):gsub("^a", "b")
h.eq(out, "baaa", "anchored substitution")
h.eq(n, 1, "anchored match count")
out, n = ("aba"):gsub("()a", "[%1]")
h.eq(out, "[1]b[3]", "position captures in template")
h.eq(n, 2, "position capture match count")

-- Replacement aliasing the subject or pattern is safe.
out, n = ("aaa"):gsub("a", "aaa")
h.eq(out, ("a"):rep(9), "replacement longer than match")
h.eq(n, 3, "expanding replacement match count")
out, n = ("abcabc"):gsub("abc", "abc")
h.eq(out, "abcabc", "replacement equals pattern text")
h.eq(n, 2, "same-text replacement match count")

-- Function and table replacements keep per-match lookup and semantics.
local calls = 0
out, n = ("a1b"):gsub("(%a)(%d?)", function(a, b)
  calls = calls + 1
  return a:upper() .. b
end)
h.eq(out, "A1B", "function replacement sees captures")
h.eq(n, 2, "function replacement match count")
h.eq(calls, 2, "function replacement called per match")
calls = 0
out, n = ("ab"):gsub("%a", function(a)
  calls = calls + 1
  if a == "a" then return nil end  -- keep original text
  return false                   -- keep original text
end)
h.eq(out, "ab", "nil/false function results keep original text")
h.eq(n, 2, "nil/false replacement match count")
h.eq(calls, 2, "nil/false replacement called per match")
local tbl = setmetatable({ x = "X" }, { __index = function(_, k)
  return "<" .. tostring(k) .. ">"
end })
out, n = ("x1y2"):gsub("([xy])(%d)", tbl)
h.eq(out, "X<y>", "table replacement uses first capture")
h.eq(n, 2, "table replacement match count")

-- Error behavior is unchanged.
local ok, err = pcall(string.gsub, "a", "a", "%2")
h.eq(ok, false, "invalid capture reference still errors")
h.ok(type(err) == "string" and err:find("invalid capture index", 1, true) ~= nil,
     "invalid capture error message")
ok, err = pcall(string.gsub, "a", "a", true)
h.eq(ok, false, "invalid replacement type still errors")

-- The exact loops used by the benchmark must stay JIT/interpreter-consistent
-- and compile with the hoisted replacement setup.
local function setup_loop(rounds, count)
  local sum = 0
  for _ = 1, rounds do
    local t = {}
    for i = 1, count do t[i] = "x" .. i end
    local src = table.concat(t, ",")
    local a = src:gsub("x(%d+)", "<%1>")
    local b = src:gsub("(%d+)", "%1%1")
    local c = src:gsub(",", 9)
    sum = sum + #a + #b + #c
  end
  return sum
end
h.eq(setup_loop(2, 5), h.jit_consistent(setup_loop, "gsub setup loop", 2, 5),
     "gsub setup loop: JIT result matches interpreter")
h.assert_traced(function() return setup_loop(20, 200) end,
  "gsub setup loop")

h.done()
