-- Regression: short payload copies in table.concat's string branch and in
-- luaL_addlstring() (used by pattern/gsub accumulation) must stay byte-exact
-- for lengths on both sides of the 1/2/4/8/16-byte overlap thresholds, embedded
-- NUL/high bytes, long separators and replacements, and chunk-buffer refills.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function make_bytes(n, tag)
  local t = {}
  for i = 1, n do
    t[i] = string.char((i * 37 + tag * 13) % 256)
  end
  return table.concat(t)
end

local lengths = {
  0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 23, 24, 31, 32, 33, 63, 64,
}
local seps = {
  "", ",", "::", "0123456789abcdef", "0123456789abcdefg",
  string.rep("S", 17), string.rep("\0\255", 12),
}

-- table.concat string elements and separators on both sides of the short
-- copy thresholds, including empty pieces and binary payloads.
for tag = 0, 2 do
  for li, n in ipairs(lengths) do
    local s = make_bytes(n, tag + li)
    h.eq(#s, n, "binary length " .. n)
    local t = { s, "mid", s, "", s }
    for si, sep in ipairs(seps) do
      local want = s .. sep .. "mid" .. sep .. s .. sep .. sep .. s
      h.eq(table.concat(t, sep), want,
        "concat length " .. n .. " sep " .. si)
    end
  end
end

-- Bounds and holes in a dense table with mixed short/long strings.
local mixed = {}
for i = 1, 48 do
  mixed[i] = make_bytes((i * 5) % 23, i)
end
for _, sep in ipairs(seps) do
  for _, bounds in ipairs({
    {1, 48}, {2, 47}, {4, 12}, {8, 9}, {16, 16}, {17, 40}, {33, 48},
  }) do
    local i, j = bounds[1], bounds[2]
    local parts = {}
    for k = i, j do parts[#parts + 1] = mixed[k] end
    local want = table.concat(parts, sep)
    h.eq(table.concat(mixed, sep, i, j), want,
      string.format("concat bounds %d..%d", i, j))
  end
end

-- Helper builds a source and its expected gsub output without using gsub.
local function build_capture_source(n, width_cycle)
  local parts, exp = {}, {}
  for i = 1, n do
    local digits = string.rep(string.char(48 + i % 10), (i % width_cycle) + 1)
    parts[#parts + 1] = "x" .. digits
    exp[#exp + 1] = "<" .. digits .. ">"
  end
  return table.concat(parts, ","), table.concat(exp, ",")
end

-- Short capture replacement path (gsub capture fast entry) with capture
-- lengths 1..20 and enough tokens to cross LUAL_BUFFERSIZE.
for _, cfg in ipairs({
  {50, 20}, {300, 17}, {900, 9}, {1300, 20},
}) do
  local src, want = build_capture_source(cfg[1], cfg[2])
  local got, count = src:gsub("x(%d+)", "<%1>")
  h.eq(got, want, "gsub capture source hash " .. cfg[1])
  h.eq(count, cfg[1], "gsub capture count " .. cfg[1])
end

-- Two captures and literal characters around them, exercising both the
-- luaL_addchar loop and luaL_addlstring capture copies.
local pat_parts, pat_want = {}, {}
for i = 1, 700 do
  local name = string.rep("n", (i % 18) + 1)
  local num = string.rep(string.char(48 + i % 10), (i % 11) + 1)
  pat_parts[#pat_parts + 1] = name .. "=" .. num
  pat_want[#pat_want + 1] = "[" .. num .. ":" .. name .. "]"
end
local pairs_src = table.concat(pat_parts, ";")
local pairs_want = table.concat(pat_want, ";")
local pairs_got, pairs_n = pairs_src:gsub("(%a+)=(%d+)", "[%2:%1]")
h.eq(pairs_got, pairs_want, "gsub two-capture replacement")
h.eq(pairs_n, 700, "gsub two-capture count")

-- Replacement captures spanning the 0/1/2/4/8/16/17-byte copy thresholds.
for n = 1, 300 do
  local run = string.rep("a", n)
  local got, count = ("." .. run .. "."):gsub("(a+)", "%1")
  h.eq(got, "." .. run .. ".", "gsub capture run " .. n)
  h.eq(count, 1, "gsub capture run count " .. n)
  local escaped, ec = ("." .. run .. "."):gsub("(a+)", "[%1]")
  h.eq(escaped, ".[" .. run .. "].", "gsub bracketed run " .. n)
  h.eq(ec, 1, "gsub bracketed run count " .. n)
end

-- No-match and long-gap copies push the accumulator across chunk boundaries.
local gap = string.rep("g", 19000)
local nomatch, nc = gap:gsub("z+", "x")
h.eq(nomatch, gap, "gsub no-match long gap")
h.eq(nc, 0, "gsub no-match count")

-- Output sizes around the chunk buffer size, with mixed short captures.
for ntok = 810, 840 do
  local src = string.rep("x12,", ntok - 1) .. "x12"
  local got, gc = src:gsub("x(%d+)", "<%1>")
  local want = string.rep("<12>,", ntok - 1) .. "<12>"
  h.eq(got, want, "gsub chunk boundary tokens " .. ntok)
  h.eq(gc, ntok, "gsub chunk boundary count " .. ntok)
end

-- JIT/interpreter parity on the benchmark-shaped loops, including a compiled
-- trace for the table.concat loop and the gsub capture loop.
local function concat_loop(n)
  local t = {}
  for i = 1, 40 do t[i] = "x" .. i end
  local s = 0
  for _ = 1, n do s = s + #table.concat(t, ",") end
  return s
end
local function gsub_loop(n)
  local src = "x12,x345,x6789,y"
  local acc = 0
  for _ = 1, n do
    local out, c = src:gsub("x(%d+)", "<%1>")
    acc = acc + #out + c
  end
  return acc
end
h.jit_consistent(concat_loop, "short concat JIT parity", 40)
h.jit_consistent(gsub_loop, "short gsub JIT parity", 200)
h.assert_traced(function() return concat_loop(200) end, "short concat trace")
h.assert_traced(function() return gsub_loop(200) end, "short gsub trace")

h.done()
