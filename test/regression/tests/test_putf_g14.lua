-- Regression: the two default-format (STRFMT_G14) number writers live in an
-- out-of-line helper (strfmt_g14 in src/lj_strfmt_num.c) that is reached only
-- from the STRFMT_G14 entry points. They used to sit inside
-- lj_strfmt_wfnum(), which perturbed the generic %.Nf path enough to make
-- `buffer:putf("%d,%s,%.1f;", ...)` 46% slower than upstream despite never
-- taking either fast path.
--
-- This test pins the observable contract of the split, from both sides:
--
--   * output parity: every G14 entry point (tostring, number concatenation,
--     table.concat of a numeric array, string.buffer put/putf with a number)
--     must agree byte for byte with the generic %.14g pipeline, which is a
--     separate route through lj_strfmt_wfnum() with no fast path,
--   * the buffer:putf("%d,%s,%.1f;") record stream of the benchmark driver
--     must still match string.format() and the integer length model behind
--     the pinned buffer/putf checksum,
--   * a `-jdump=i` dump of the %.Nf trace must keep its exact IR instruction
--     count and its single CALLL lj_strfmt_putfnum per record, and must not
--     leak the G14 helper into the generic path. The pre-split and post-split
--     dumps are instruction-identical; only hash-slot addresses differ, so
--     the check counts lines and matches call shapes, not pointers.
local script = (arg and arg[0]) or "test/regression/tests/test_putf_g14.lua"
local dir = script:match("^(.*)[/\\]") or "."
local h = dofile(dir .. "/../lib/harness.lua")

local root = dir .. "/../../.."
local exe = (arg and arg[-1]) or (root .. "/src/luajit")
local buffer = require("string.buffer")

local function sh_quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function negzero()
  local z = 0.0
  return -z
end

-- Values that take the integral fast path, the k/8 fast path, or neither.
local values = {
  0, 1, -1, 7, 9, 10, 99, 100, 1000, 123456789, 2147483647, -2147483647,
  0.5, -0.5, 0.125, -0.125, 0.375, 2.625, 268435455.875, -268435455.875,
  1/3, -1/3, 12345.6789, 3.14159265358979, 1e13, 1e14, 2^53,
  1e-5, 1e-300, 1e300, 0.9999999999999999, negzero(),
  1/0, -1/0, 0/0,
}
-- Reference: %.14g is the generic lj_strfmt_wfnum() pipeline (no fast path).
local function generic(n)
  return string.format("%.14g", n)
end

local bad = 0
for i = 1, #values do
  local n, want = values[i], generic(values[i])
  if tostring(n) ~= want then bad = bad + 1 end
  if "x" .. n ~= "x" .. want then bad = bad + 1 end
  if table.concat({ n }) ~= want then bad = bad + 1 end
  local buf = buffer.new(32)
  buf:put(n)
  if buf:tostring() ~= want then bad = bad + 1 end
  local bf = buffer.new(32)
  bf:putf("%s", n)
  if bf:tostring() ~= want then bad = bad + 1 end
end
h.eq(bad, 0, "every G14 entry point matches the generic %.14g pipeline")

-- Dense sweep over both fast-path domains: integral k and k/8 across sign,
-- digit-carry boundaries and the int32_t edge of each round-trip test.
local mismatches = 0
for k = -3000, 3000 do
  local i, q = k, k / 8
  if tostring(i) ~= generic(i) then mismatches = mismatches + 1 end
  if tostring(q) ~= generic(q) then mismatches = mismatches + 1 end
  local buf = buffer.new(16)
  buf:put(q)
  if buf:tostring() ~= generic(q) then mismatches = mismatches + 1 end
  if table.concat({ q }) ~= generic(q) then mismatches = mismatches + 1 end
end
h.eq(mismatches, 0, "dense integral and k/8 sweep matches %.14g")

-- The benchmark driver's exact record stream: buffer:putf() must equal
-- string.format() for every record, and its total length must equal the
-- integer model behind the pinned buffer/putf checksum (3608759000).
local function digits(v)
  local d = 1
  while v >= 10 do v = v / 10; d = d + 1 end
  return d
end
local rounds, n = 3, 200
local buf = buffer.new(256)
local sum = 0
for _ = 1, rounds do
  buf:reset()
  for i = 1, n do
    buf:putf("%d,%s,%.1f;", i, "x", i * 0.5)
    local got = buf:tostring():match("[^;]*;$")
    local want = string.format("%d,%s,%.1f;", i, "x", i * 0.5)
    if got ~= want then sum = -1 end
    sum = sum + #buf
  end
end
-- Each round resets the buffer, so the running length after record i is the
-- sum of the per-record lengths up to i; the driver sums that running length.
local model = 0
local per_round = 0
for i = 1, n do
  per_round = per_round + digits(i) + digits(math.floor(i / 2)) + 6
  model = model + per_round
end
model = model * rounds
h.eq(sum, model, "putf record stream matches string.format and the length model")

-- The %.Nf trace itself: run the same loop under -jdump=i in a child process:
-- one root loop trace plus one side trace for the outer rounds loop, exactly
-- one lj_strfmt_putfnum call per record (two in the root trace), and 69 IR
-- instructions in that trace.
local dump_src = {
  'local buffer = require("string.buffer")',
  'local buf = buffer.new(256)',
  'local s = 0',
  'local function f(rounds, n)',
  '  for _ = 1, rounds do',
  '    buf:reset()',
  '    for i = 1, n do',
  '      buf:putf("%d,%s,%.1f;", i, "x", i * 0.5)',
  '      s = s + #buf',
  '    end',
  '  end',
  '  return s',
  'end',
  'print(f(20, 200))',
}
local srcpath = os.tmpname()
local outpath = os.tmpname()
do
  local f = assert(io.open(srcpath, "w"))
  f:write(table.concat(dump_src, "\n"), "\n")
  f:close()
end
local cmd = table.concat({
  "LUA_PATH=" .. sh_quote(root .. "/src/?.lua;;"),
  sh_quote(exe), "-jdump=i", sh_quote(srcpath),
  ">", sh_quote(outpath), "2>&1",
}, " ")
local status = os.execute(cmd)
local f = assert(io.open(outpath, "r"), "cannot read -jdump output")
local dump = f:read("*a")
f:close()
os.remove(srcpath)
os.remove(outpath)
h.eq(status, 0, "-jdump run exits successfully")

-- Strip colour escapes, then hash-slot addresses (process layout dependent).
dump = dump:gsub("\27%[[0-9;]*m", "")
dump = dump:gsub("0x%x+", "{ADDR}"):gsub("@%d+", "@SLOT")

local traces, putf_calls, ir_lines, in_ir = 0, 0, 0, false
local leaked = false
for line in dump:gmatch("[^\n]+") do
  if line:match("^%-%-%-%- TRACE %d+ start ") then
    traces = traces + 1
  elseif line:match("^%-%-%-%- TRACE 1 IR$") then
    in_ir = true
  elseif line:match("^%-%-%-%- TRACE %d+ stop") then
    in_ir = false
  elseif in_ir and line:match("^%d%d%d%d ") then
    ir_lines = ir_lines + 1
  end
  if line:find("lj_strfmt_putfnum", 1, true) then putf_calls = putf_calls + 1 end
  if line:find("lj_strfmt_num", 1, true) or
     line:find("strfmt_g14", 1, true) then leaked = true end
end
h.eq(traces, 2, "putf driver records one root and one side trace")
h.eq(putf_calls, 2, "one lj_strfmt_putfnum call per %.1f record")
h.eq(ir_lines, 69, "%.Nf root trace keeps its 69 IR instructions")
h.eq(leaked, false, "%.Nf trace does not route through the G14 helpers")

-- The Dump must still show the encoded %.1f SFormat (33554469) at the call.
h.ok(dump:find("CALLL  lj_strfmt_putfnum  %(%d+ %+33554469 ", 1) ~= nil,
     "%.Nf call keeps its SFormat constant")

h.done()
