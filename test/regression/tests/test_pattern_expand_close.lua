-- Regression: greedy repeats followed by a closing capture take the direct
-- capture-closing retry path in both max_expand() (short subjects, literals,
-- `.`, plain classes) and bclass_expand() (compiled `%class`/bracket classes
-- on long subjects). It must preserve capture values, capture rollback on
-- backtracking, trailing end/`$`/continuation tails, gsub/gmatch iteration and
-- the recursive depth limit.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

-- Short subjects use max_expand() for `%class+` and bracket classes.
local a, b, c = ("12ab"):match("^(%d+)(%a+)$")
h.eq(a, "12", "short %d+ capture before $")
h.eq(b, "ab", "short %a+ capture after %d+")
h.eq(c, nil, "short captures have no extra results")
a, b, c = ("aaBB77"):match("^([a-z]+)([A-Z]+)(%d+)$")
h.eq(a, "aa", "short [a-z]+ capture before $")
h.eq(b, "BB", "short [A-Z]+ capture")
h.eq(c, "77", "short %d+ capture")

-- Long subjects use bclass_expand() for compiled classes; forced backtracking
-- must hand the retry position back to end_capture() with captures intact.
local long_alpha = string.rep("a", 20)
local long_digits = string.rep("1", 20)
local long_s = long_alpha .. long_digits
a, b = long_s:match("^(%a+)(%d+)$")
h.eq(a, long_alpha, "long %a+ capture before $")
h.eq(b, long_digits, "long %d+ capture after %a+")

local mixed = string.rep("a", 10) .. string.rep("B", 20) .. string.rep("7", 20)
a, b, c = mixed:match("^(%l+)([A-Z]+)(%d+)$")
h.eq(a, string.rep("a", 10), "compiled %l+ stops before [A-Z]+")
h.eq(b, string.rep("B", 20), "compiled [A-Z]+ capture")
h.eq(c, string.rep("7", 20), "compiled %d+ capture at end")

-- Literal repeats, `.` repeats and nested captures closing before `)`.
h.eq(("aaaa"):match("(a+)"), "aaaa", "literal + closes capture at end")
h.eq(("abXcd"):match("(.*)X"), "ab", "dot + backtracks to literal before close")
h.eq(("abcd"):match("(.*)$"), "abcd", "dot + closes capture before $")
local whole, inner, last = ("aaaa"):match("((a+)(a))")
h.eq(whole, "aaaa", "outer capture across nested greedy close")
h.eq(inner, "aaa", "inner greedy capture backtracks for nested capture")
h.eq(last, "a", "nested trailing capture keeps one byte")
local long_a = string.rep("a", 24)
local long_nested = long_a .. "x"
whole, inner, last = long_nested:match("((%a+)(%a))")
h.eq(whole, long_a .. "x", "long nested outer capture")
h.eq(inner, long_a, "long nested greedy capture backtracks")
h.eq(last, "x", "long nested trailing capture")

-- Failed close/`$` retries must restore capture state and let gsub continue.
h.eq(("aaaBaaa"):gsub("(a+)B", "X"), "Xaaa", "capture close followed by literal tail")
h.eq(select(2, ("aaaBaaa"):gsub("(a+)B", "X")), 1,
  "capture close followed by literal tail counts one match")
h.eq(("aaaBaaa"):gsub("(a+)$", "X"), "aaaBX",
  "failed $ close backtracks and matches at later start")
h.eq(select(2, ("aaaBaaa"):gsub("(a+)$", "X")), 1,
  "failed $ close leaves one match at end")
h.eq(("aaab"):match("^(a+)(a)b$"), "aa",
  "failed continuation backtracks greedy capture")
h.eq(select(2, ("aaab"):match("^(a+)(a)b$")), "a",
  "failed continuation keeps backtracked suffix")
h.eq(("aaac"):match("^(a+)(b)$"), nil, "exhausted close retries fail cleanly")

-- gmatch repeated over compiled classes and closing captures.
local got = {}
for word, num in (string.rep("ab12,", 6)):gmatch("(%a+)(%d+),") do
  got[#got + 1] = word .. ":" .. num
end
h.eq(#got, 6, "gmatch yields every long class/capture pair")
h.eq(table.concat(got, "/"),
  "ab:12/ab:12/ab:12/ab:12/ab:12/ab:12",
  "gmatch preserves captures after direct close retries")

-- Boundary depths still raise the same recursive-pattern error.
local deep_s = string.rep("a", 201)
local deep_p = "(" .. string.rep("a?", 199) .. "a+)"
local ok, err = pcall(function() return deep_s:match(deep_p) end)
h.eq(ok, false, "deep pattern with greedy close still raises")
h.ok(tostring(err):find("pattern too complex", 1, true) ~= nil,
  "deep greedy close reports pattern too complex")

h.done()
