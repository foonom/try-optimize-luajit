-- Regression: match() consumes runs of consecutive plain literal pattern
-- items in a tight loop after a bare literal matches. The run must stop at
-- the first mismatch, at the end of the source, and at any pattern item the
-- per-item switch has to handle itself (captures, anchors, classes, escapes,
-- backreferences and quantified literals). These cases pin each boundary.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]") or ".")
local h = dofile(dir .. "/../lib/harness.lua")

-- Whole literal runs: match, find, gmatch and gsub, including a run that
-- spans the whole source and one that fails partway through.
h.eq(("abcde"):match("abcde"), "abcde", "literal run matches the whole subject")
h.eq(("abcde"):match("ab"), "ab", "literal run may stop before the subject ends")
h.eq(("abcde"):match("abcdx"), nil, "literal run fails on its last byte")
h.eq(("abcde"):match("abce"), nil, "literal run fails in the middle")
h.eq(("ab"):match("abc"), nil, "literal run longer than the subject fails")
h.eq((""):match("abc"), nil, "literal run against an empty subject fails")
h.eq(("abc"):match(""), "", "empty pattern still matches an empty string")
h.eq(("xxabcxx"):find("abc"), 3, "literal run find returns the start index")
h.eq(select(2, ("xxabcxx"):find("abc")), 5,
  "literal run find returns the end index")
h.eq(("xxabcxx"):find("abc", 4), nil,
  "literal run find honours the start index past the only match")
h.eq(("xxabcxx"):find("abc", 2), 3,
  "literal run find honours a start index before the match")
h.eq(("abcabc"):find("^(abc)"), 1, "anchored literal run in a capture")
h.eq(select(2, ("abcabc"):find("^(abc)")), 3,
  "anchored literal run capture covers just the run")
h.eq(("abcabc"):find("^x"), nil, "anchored literal run can fail")

-- The run loop must stop at a quantified literal and leave it to the switch,
-- not consume the literal as one byte or swallow the quantifier.
h.eq(("abbbc"):match("ab+c"), "abbbc", "run stops before a '+' quantified literal")
h.eq(("abbbc"):match("ab*c"), "abbbc", "run stops before a '*' quantified literal")
h.eq(("abc"):match("ab?c"), "abc", "run stops before a '?' quantified literal")
h.eq(("abbc"):match("ab-c"), "abbc", "run stops before a '-' quantified literal")
h.eq(("ac"):match("ab*c"), "ac", "quantified literal may repeat zero times")
h.eq(("abc"):match("ab?c"), "abc", "'?' quantifier still prefers one repetition")
h.eq(("ab"):match("ab*"), "ab", "trailing '*' quantifier consumes the literal")
h.eq(("ab"):match("ab+"), "ab", "trailing '+' quantifier consumes the literal")
h.eq(("a"):match("ab?"), "a", "trailing '?' quantifier makes the literal optional")
h.eq(("a"):match("ab*"), "a", "trailing '*' quantifier matches zero times")
h.eq(("aaabXcd"):find("a+bXcd"), 1, "quantifier before a run keeps its repetition")
h.eq(("aaabXcd"):match("a+bX"), "aaabX",
  "run after a quantifier stops at a shorter literal prefix")

-- Quantifier-looking bytes can be literal items after a capture, and a run
-- can follow them; each must be consumed as a plain byte, not a quantifier.
for _, q in ipairs({ "+", "?", "-", "*" }) do
  h.eq(("ab" .. q .. "cd"):find("a(b)" .. q .. "cd"), 1,
    "literal '" .. q .. "' after a capture followed by a run")
  h.eq(select(2, ("ab" .. q .. "cd"):find("a(b)" .. q .. "cd")), 5,
    "literal '" .. q .. "' plus run covers the whole subject")
end
h.eq(("--x"):match("--x"), "--x", "leading '-' literals repeat in the run")
h.eq(("a*b"):match("a*b"), "b", "'*' quantifies the literal at item start")

-- The run must stop for captures, anchors, classes, escapes, frontiers and
-- backreferences so the switch applies its own semantics.
h.eq(select(2, ("abcd"):find("ab(cd)")), 4, "run stops before a capture")
h.eq(("abcd"):match("ab(cd)"), "cd", "capture after a run yields its own text")
h.eq(("abcd"):find("ab()cd"), 1, "run stops before a position capture")
h.eq(("ab"):match("ab$"), "ab", "run stops before a trailing anchor")
h.eq(("abx"):match("ab$"), nil, "trailing anchor still rejects extra input")
h.eq(("a$b"):match("a$b"), "a$b", "non-final '$' is a literal after a run")
h.eq(("a$b"):match("a$b$"), "a$b", "run and non-final '$' mix")
h.eq(("abXcd"):match("ab.cd"), "abXcd", "run stops before a '.' wildcard")
h.eq(("abXYcd"):match("ab..cd"), "abXYcd",
  "consecutive wildcards between runs")
h.eq(("ab12cd"):match("ab%d+cd"), "ab12cd",
  "run stops before a class and resumes after it")
h.eq(("ab12cd"):match("ab%a+cd"), nil,
  "class after a run still rejects non-alpha")
h.eq(("abxcd"):match("ab[xy]cd"), "abxcd",
  "run stops before a bracket class")
h.eq(("abzcd"):match("ab[xy]cd"), nil,
  "bracket class after a run can fail")
h.eq(("ab%cd"):match("ab%%cd"), "ab%cd", "escaped literal after a run")
h.eq(("ab1cd"):match("ab%a"), nil,
  "class escape after a run still needs the right byte")
h.eq(("ab(x)cd"):match("ab%b()cd"), "ab(x)cd",
  "balanced match between literal runs")
h.eq(("abcd"):match("ab%bxy"), nil,
  "balanced match after a run is not swallowed")
h.eq(("ab!xcd"):match("ab.%f[%l]xcd"), "ab!xcd",
  "frontier after a run keeps its zero-width test")
h.eq(("ab!1cd"):match("ab.%f[%l]xcd"), nil,
  "frontier after a run still rejects the wrong class")
h.eq(("ab!xcd"):match("ab.%f[%l]x"), "ab!x",
  "frontier before a literal run ends the match at the run prefix")

-- Backreferences after a run and captures that contain runs.
h.eq(select(2, ("abab"):find("(ab)%1")), 4,
  "backreference after a captured run covers the second copy")
h.eq(select(2, ("abxab"):find("(ab)x%1")), 5,
  "literal run between capture and backreference")
h.eq(select(2, ("abcabc"):find("^(abc)%1$")), 6,
  "run inside a closed anchored capture")
h.eq(("abcabd"):match("^(abc)%1$"), nil,
  "backreference still rejects a mismatched copy")

-- A run can start after a quantifier or class expansion has backtracked to a
-- new position, and inside an optional capture.
h.eq(("ab123cd"):match("%a+ab%d+cd"), nil,
  "overlapping class and run backtrack")
h.eq(("ab123cd"):match("%a+%d+cd"), "ab123cd",
  "run after two class expansions")
h.eq(("xabcyabz"):gsub("abc", "Q"), "xQyabz",
  "gsub rewrites the full literal run")
h.eq(("xabcqabc"):gsub("ab", "Q"), "xQcqQc",
  "gsub run match inside longer words")
h.eq(select(2, ("abcabc"):gsub("abc", "Z")), 2,
  "gsub counts each whole run as one match")
h.eq(("abcabc"):gsub("^(abc)", "Q"), "Qabc", "anchored gsub run")
local seen = {}
for w in ("ab,cd,ef"):gmatch("[^,]+") do seen[#seen + 1] = w end
h.eq(table.concat(seen, "|"), "ab|cd|ef", "gmatch still separates literal runs")
local all = {}
for w in ("xxabyyabzz"):gmatch("ab") do all[#all + 1] = w end
h.eq(#all .. ":" .. table.concat(all, ","), "2:ab,ab",
  "gmatch yields each literal run match")

-- Non-ASCII bytes are plain literals in the run loop too, and the table must
-- not alias a signed-char index into a special byte.
h.eq(("\128\129\130"):match("\128\129\130"), "\128\129\130",
  "high-bit bytes are consumed as a literal run")
h.eq(("\128\129\255"):match("\128\129\128"), nil,
  "high-bit literal run fails on its last byte")
h.eq(("\128a\255"):match("\128a\255"), "\128a\255",
  "high-bit literal runs mix with ASCII")

-- The table also has to leave every pattern-special byte to the switch.
h.eq(("abcdef"):find("ab(cd)ef"), 1, "captures between two runs")
h.eq(select(2, ("abcdef"):find("ab(cd)ef")), 6,
  "captures between two runs cover the whole pattern")
h.eq(pcall(string.match, "abcd", "ab["),
  false, "malformed class after a run still raises the pattern error")

-- JIT/interpreter parity for the run paths.
local function battery()
  local out = {}
  local function span(s, p)
    local a, b = s:find(p)
    return tostring(a) .. "-" .. tostring(b)
  end
  out[#out + 1] = ("xxab123cdyy"):match("ab%d+cd") or "-"
  out[#out + 1] = span("xxabcdefyy", "abcdef")
  out[#out + 1] = span("a**b", "a**b")
  out[#out + 1] = span("ab+cd", "a(b)+cd")
  out[#out + 1] = ("abbbc"):match("ab+c") or "-"
  out[#out + 1] = span("abab", "(ab)%1")
  out[#out + 1] = ("xabcqabc"):gsub("ab", "Q")
  out[#out + 1] = select(2, ("abcabc"):gsub("abc", "Z"))
  return table.concat(out, "|")
end
local expected = battery()
h.eq(expected, "ab123cd|3-8|3-4|1-5|abbbc|1-4|xQcqQc|2",
  "literal run battery has the expected results")
h.eq(h.jit_consistent(battery, "literal run battery"), expected,
  "literal run battery: JIT result matches the interpreter")
h.assert_traced(battery, "literal run battery")

h.done()
