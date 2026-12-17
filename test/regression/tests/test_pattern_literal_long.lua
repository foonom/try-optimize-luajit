-- Regression: patterns starting with a long run of plain literal items use
-- a memcmp()-based fast path in find/match/gmatch/gsub. The run boundary,
-- anchors, trailing captures/quantifiers and malformed suffixes must behave
-- exactly like the ordinary matcher.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]") or ".")
local h = dofile(dir .. "/../lib/harness.lua")

local lit = "the quick brown fox"
local n = #lit

-- find()/match() unanchored and anchored, with start positions and captures.
local s = "zz" .. lit .. "yy" .. lit
h.eq(s:find(lit), 3, "long literal find locates the first run")
h.eq(select(2, s:find(lit)), 2 + n, "long literal find end index")
h.eq(s:find(lit, 5), n + 5, "long literal find honours start index")
h.eq(s:find(lit, 100), nil, "long literal find past the end returns nil")
h.eq(s:match("^" .. lit), nil, "anchored long literal rejects a prefix")
h.eq(("zz" .. lit):find("^" .. lit), nil, "anchored long find rejects prefix")
h.eq((lit .. "yy"):match("^" .. lit), lit, "anchored long literal matches")
h.eq((lit .. "yy"):find("^" .. lit), 1, "anchored long find starts at 1")
h.eq((lit .. "123"):find(lit .. "(%d+)"), 1,
  "long literal followed by a capture still finds")
h.eq(select(2, (lit .. "123"):find(lit .. "(%d+)")), n + 3,
  "long literal capture ends at the suffix")
h.eq((lit .. "123"):match(lit .. "(%d+)"), "123",
  "long literal capture exposes the suffix capture")
h.eq((lit .. "x"):match(lit .. "x$"), lit .. "x",
  "long literal with trailing anchor")
h.eq((lit .. "y"):match(lit .. "x$"), nil,
  "long literal trailing anchor still rejects mismatch")

-- A quantifier immediately after the run must stay outside the literal run.
local q = "abcdefgh" .. "z"
h.eq(("abcdefghzzz"):match("abcdefghz+"), "abcdefghzzz",
  "long literal run stops before a quantified byte")
h.eq(("abcdefgh"):match("abcdefghz*"), "abcdefgh",
  "quantified byte after a long run may match zero times")
h.eq(("abcdefghz"):match("abcdefghz?x"), nil,
  "optional byte after a long run is not swallowed")
h.eq(("abcdefghz"):match("abcdefghz?"), "abcdefghz",
  "optional byte after a long run still matches")

-- A malformed suffix is only an error after the long literal has matched.
h.eq(pcall(string.match, lit .. "x", lit .. "["), false,
  "malformed class after long literal still errors")
h.eq(pcall(string.find, "nope", lit .. "["), true,
  "unmatched long literal never reaches malformed suffix")

-- gsub() with string, capture, function and table replacements.
h.eq(("pre " .. lit .. " and " .. lit):gsub(lit, "X"),
  "pre X and X", "long literal gsub replaces every occurrence")
h.eq(select(2, ("pre " .. lit .. " and " .. lit):gsub(lit, "X")), 2,
  "long literal gsub counts both occurrences")
h.eq((lit .. " " .. lit):gsub("^" .. lit, "X"),
  "X " .. lit, "anchored long literal gsub stops after first")
h.eq((lit .. " 42"):gsub(lit .. " (%d+)", "%1:%0"),
  "42:" .. lit .. " 42", "long literal gsub expands captures and %0")
h.eq((lit .. "!"):gsub(lit, "%%%0"),
  "%" .. lit .. "!", "long literal gsub handles %% escaping")
h.eq((lit .. lit):gsub(lit, "Q", 1),
  "Q" .. lit, "long literal gsub honours max substitutions")
h.eq((lit .. lit):gsub(lit, function(m) return "[" .. #m .. "]" end),
  "[" .. n .. "][" .. n .. "]", "long literal gsub function replacement")
local map = { [lit] = "MAPPED" }
h.eq((lit .. "!"):gsub(lit, map), "MAPPED!", "long literal gsub table replacement")

-- The long-scan gsub fast path requires a long enough source; exercise it
-- with repeated matches and every replacement kind.
local long = string.rep(lit .. "|", 9)
local nrep = 9
h.eq(long:gsub(lit, "X"), string.rep("X|", nrep),
  "long-source long-literal gsub replaces every occurrence")
h.eq(select(2, long:gsub(lit, "X")), nrep,
  "long-source long-literal gsub counts all matches")
h.eq(long:gsub(lit, "%0!"), string.rep(lit .. "!|", nrep),
  "long-source long-literal gsub handles %0")
h.eq(long:gsub(lit, "%%%0"), string.rep("%" .. lit .. "|", nrep),
  "long-source long-literal gsub handles %% escaping")
h.eq(long:gsub(lit, function(m) return "[" .. #m .. "]" end),
  string.rep("[" .. n .. "]|", nrep),
  "long-source long-literal gsub function replacement")
local lmap = { [lit] = "M" }
h.eq(long:gsub(lit, lmap), string.rep("M|", nrep),
  "long-source long-literal gsub table replacement")
h.eq(long:gsub(lit, "Q", 4),
  string.rep("Q|", 4) .. string.rep(lit .. "|", nrep - 4),
  "long-source long-literal gsub honours max substitutions")
h.eq(long:gsub("^" .. lit, "A"),
  "A|" .. string.rep(lit .. "|", nrep - 1),
  "anchored long-source gsub keeps the ordinary path")
local capsrc = {}
for i = 1, nrep do capsrc[i] = lit .. i .. ";" end
capsrc = table.concat(capsrc)
local capexp = {}
for i = 1, nrep do capexp[i] = "<" .. i .. ":" .. lit .. i .. ";" .. ">" end
h.eq(capsrc:gsub(lit .. "(%d+);", "<%1:%0>"),
  table.concat(capexp), "long-source gsub expands captures and %0")
local qsrc = string.rep(lit .. "z ", 9)
h.eq(qsrc:gsub(lit .. "z+", "Q"),
  string.rep("Q ", 9), "long-source gsub stops before a quantified byte")

-- gmatch() with long literal-only and captured-suffix patterns.
local got = {}
for m in (lit .. "," .. lit):gmatch(lit) do got[#got + 1] = m end
h.eq(#got .. ":" .. table.concat(got, "|"), "2:" .. lit .. "|" .. lit,
  "long literal gmatch yields each occurrence")
local keys = {}
local line = "key" .. lit .. "=1;key" .. lit .. "=22;"
for v in line:gmatch("key" .. lit .. "=(%d+)") do
  keys[#keys + 1] = v
end
h.eq(table.concat(keys, "|"), "1|22",
  "long literal gmatch captures suffixes")

-- High-bit bytes and a short source still use the same run semantics.
local hi = "\128\129\130\131\132\133\134\135\136\137"
h.eq(("x" .. hi .. "y"):find(hi), 2, "long high-bit literal run finds")
h.eq(("x" .. hi .. "y"):match(hi .. "y"), hi .. "y",
  "long high-bit literal run matches with suffix")
h.eq(("x" .. lit):match("x" .. lit), "x" .. lit,
  "literal run exactly at source end matches")

local function battery()
  local out = {}
  out[#out + 1] = tostring(("a" .. lit .. "b" .. lit):find(lit, 3))
  out[#out + 1] = ("a" .. lit .. "b"):match(lit .. "b") or "-"
  out[#out + 1] = (lit .. lit):gsub(lit, "Q")
  local ms = {}
  for m in (lit .. "|" .. lit):gmatch(lit) do ms[#ms + 1] = m end
  out[#out + 1] = table.concat(ms, ",")
  return table.concat(out, "|")
end
local expected = battery()
h.eq(expected, tostring(n + 3) .. "|" .. lit .. "b|QQ|" .. lit .. "," .. lit,
  "long literal battery has expected results")
h.eq(h.jit_consistent(battery, "long literal battery"), expected,
  "long literal battery: JIT result matches interpreter")
h.assert_traced(battery, "long literal battery")

h.done()
