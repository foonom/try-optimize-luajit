-- Regression: the pattern matcher skips input positions when the first item
-- that consumes input cannot match there. The skip is only valid when that
-- item is mandatory: a literal or a class followed by '+', never an item that
-- may match empty ('?', '*' or '-'), a backreference, %b or %f. These cases
-- pin both the skipped fast paths and the patterns that must not be skipped.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]") or ".")
local h = dofile(dir .. "/../lib/harness.lua")

-- Literal and class prefixes: the matcher would skip to the next 'x' or the
-- next alpha byte, so every skipped byte must really be unable to start a
-- match. Compare whole results, not just one capture.
h.eq(("...x1...x22..."):gsub("x(%d+)", "<%1>"), "...<1>...<22>...",
  "literal prefix gsub keeps the skipped bytes")
h.eq(("abcabc"):find("b"), 2, "literal prefix find returns the first match")
h.eq(("abcabc"):find("b", 3), 5, "literal prefix find honours the start index")
h.eq(select(2, ("abc"):find("x")), nil, "literal prefix find reports no match")
h.eq(select(2, ("abcabc"):find("b")), 2, "literal prefix find returns the end index")

local seen = {}
for a, b in ("a1 b2 c3"):gmatch("(%a)(%d)") do
  seen[#seen+1] = a .. ":" .. b
end
h.eq(table.concat(seen, ","), "a:1,b:2,c:3",
  "gmatch skips to the first alpha after a leading capture")

-- Quantifiers that may match empty must not enable the prefix skip.
h.eq(("aaa"):gsub("x*", "-"), "-a-a-a-", "x* still matches empty everywhere")
h.eq(("aaa"):gsub("x?", "-"), "-a-a-a-", "x? still matches empty everywhere")
h.eq(("aaa"):gsub("x-", "-"), "-a-a-a-", "x- still matches empty everywhere")
h.eq(("abc"):find("x*"), 1, "empty-capable find matches at the start")
h.eq(select(2, ("abc"):find("x*")), 0, "empty-capable find returns a zero end")
h.eq(("abc"):gsub("", "-"), "-a-b-c-", "empty pattern matches between bytes")
h.eq((""):gsub("x*", "-"), "-", "empty pattern on empty input still matches once")

-- Backreferences are not single-character classes: the old candidate byte is
-- a digit, but the pattern has to compare a whole capture.
h.eq(("abab"):find("(ab)%1"), 1, "backreference is not scanned as literal '1'")
h.eq(select(2, ("abab"):find("(ab)%1")), 4, "backreference match covers both copies")
h.eq(("abab ab"):gsub("(ab)%1", "<%1>"), "<ab> ab",
  "gsub backreference keeps the captured copy")

-- Frontier and balanced matches have zero-width/special leading semantics.
h.eq(("one two"):find("%f[%a]two"), 5, "frontier still finds a word start")
h.eq(("x (a(b)c) y"):find("%b()"), 3, "balanced match still finds the outer pair")

-- Bracket classes and escapes, including a range and an escaped ']'.
h.eq(("a1_ b2"):gsub("[%a_]+", "X"), "X1X X2",
  "bracket class with an escaped class and literal underscore")
h.eq(("a-b]z"):find("[a%-]", 2), 2, "class escape still matches '-'")
h.eq(("a-b]z"):find("[a%-%]]", 4), 4, "class escape still matches ']'")
h.eq(("a-b]z"):find("[b-d]", 2), 3, "class range still matches 'b'")
h.eq(("[x]"):gsub("%[(%a)%]", "(%1)"), "(x)",
  "escaped brackets and captured letter")

-- Replacement strings: %0, %%, direct captures and position captures.
h.eq(("abc"):gsub("b", "[%0%%]"), "a[b%]c", "replacement %0 and %% are literal")
h.eq(("abc"):gsub("()b()", "[%1:%2]"), "a[2:3]c",
  "position captures in a replacement use direct copies")
h.eq(("a1a2a3"):gsub("a(%d)", "%1", 2), "12a3",
  "gsub max substitutions stop after the requested count")
h.eq(("abcabc"):gsub("^a", "X"), "Xbcabc", "anchored gsub only rewrites the start")
h.eq(("abc"):find("^b"), nil, "anchored find cannot match past the start")

-- Empty inputs and captures around the scan.
h.eq((""):gsub("x", "y"), "", "empty source with a literal pattern")
h.eq(select(2, ("abc"):gsub("(b)", "%1")), 1, "capture replacement counts one match")

-- JIT/interpreter parity over the same edge cases.
local function battery()
  local out = {}
  out[#out+1] = ("...x1...x22..."):gsub("x(%d+)", "<%1>")
  out[#out+1] = ("aaa"):gsub("x*", "-")
  out[#out+1] = ("abab"):gsub("(ab)%1", "<%1>")
  out[#out+1] = ("abc"):gsub("()b()", "[%1:%2]")
  out[#out+1] = ("a1_ b2"):gsub("[%a_]+", "X")
  out[#out+1] = ("abcabc"):find("b", 3) or -1
  return table.concat(out, "|")
end
local expected = battery()
h.eq(h.jit_consistent(battery, "pattern scan battery"), expected,
  "pattern scan battery: JIT result matches the interpreter")
h.assert_traced(battery, "pattern scan battery")

h.done()
