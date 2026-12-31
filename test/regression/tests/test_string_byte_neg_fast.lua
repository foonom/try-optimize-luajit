-- Regression: single negative-index string.byte(s, -i) recording.
--
-- When the observed index is negative and the explicit/default end equals the
-- start, recff_string_range() now folds both endpoint conversions into one
-- unsigned bounds check of len+start in [0,len) before IR_STRREF/IR_XLOAD.
-- The old path emitted NEG, LT, ADD/SUB, GE, SUBOV and EQ guards per call.
--
-- These assertions pin:
--   * exact in-range results and JIT/interpreter parity over distinct bytes,
--   * dynamic indices that are valid first and leave the string later (trace
--     guard exits), all-invalid negative indices, empty and one-byte strings,
--   * explicit equal start/end endpoints and -0.0 handling,
--   * the IR contract that a traced in-range negative-index loop contains an
--     unsigned range check and no NEG/SUBOV guards.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function neg_mix(s, n)
  local acc = 0
  for i = 1, n do
    acc = acc + (string.byte(s, -i) or 0) * i
  end
  return acc
end

local function neg_mix_model(s, n)
  local acc = 0
  for i = 1, n do
    local p = #s - i + 1
    if p >= 1 and p <= #s then
      acc = acc + string.byte(s, p) * i
    end
  end
  return acc
end

-- "ABCDE" bytes are 65..69; reading backwards with weights 1..5 gives
-- 69*1 + 68*2 + 67*3 + 66*4 + 65*5 = 995.
h.eq(neg_mix("ABCDE", 5), 995, "neg_mix pinned value")
h.eq(neg_mix("", 0), 0, "neg_mix empty string")
h.eq(neg_mix("A", 1), 65, "neg_mix one byte")
h.eq(neg_mix("ABCDE", 8), 995, "neg_mix stops contributing past the start")
h.eq(h.jit_consistent(neg_mix, "neg_mix ABCDE", "ABCDE", 5), 995,
     "neg_mix JIT result matches interpreter")
local long = string.rep("abcde", 40)
h.eq(h.jit_consistent(neg_mix, "neg_mix long", long, #long),
     neg_mix_model(long, #long), "neg_mix long JIT result matches model")

local function neg_window(s, first, last)
  local acc = 0
  for i = first, last do
    local b = string.byte(s, -i)
    acc = acc * 7 + (b or 1000)
  end
  return acc
end

local function neg_window_model(s, first, last)
  local acc = 0
  for i = first, last do
    local p = #s - i + 1
    local b = (p >= 1 and p <= #s) and string.byte(s, p) or nil
    acc = acc * 7 + (b or 1000)
  end
  return acc
end

-- Start in range, then cross the start of the string and also pass index 0.
for _, c in ipairs({
  {"ABCDE", 3, 7},
  {"ABCDE", 1, 8},
  {"ABCDE", 6, 12},
  {"", 1, 5},
  {"A", 1, 3},
}) do
  local s, first, last = c[1], c[2], c[3]
  local want = neg_window_model(s, first, last)
  h.eq(h.jit_consistent(neg_window,
       "neg_window " .. #s .. " " .. first .. ".." .. last, s, first, last),
       want, "neg_window JIT matches interpreter and model")
end

-- Explicit equal endpoints and -0.0 must keep string.byte semantics.
local function neg_explicit(s, n)
  local acc = 0
  for i = 1, n do
    local b = string.byte(s, -i, -i)
    acc = acc * 13 + (b or 0)
  end
  return acc
end
h.eq(h.jit_consistent(neg_explicit, "neg_explicit", "ABCDE", 5),
     neg_explicit("ABCDE", 5), "explicit equal endpoints JIT matches")

local function byte_count(s, idx, n)
  local cnt, sum = 0, 0
  for _ = 1, n do
    local b = string.byte(s, idx)
    if b then cnt = cnt + 1; sum = sum + b end
  end
  return cnt * 1000 + sum
end
for _, idx in ipairs({ -1, -5, -6, -100, 0, -0.0, 1, 5, 6 }) do
  local want = byte_count("ABCDE", idx, 20)
  h.eq(h.jit_consistent(byte_count, "byte_count " .. tostring(idx),
       "ABCDE", idx, 20), want,
       "byte_count index " .. tostring(idx) .. " JIT matches interpreter")
end

-- IR contract: the new path emits ULT and drops NEG/SUBOV from the loop.
h.assert_traced(function() return neg_mix("ABCDE", 5) end, "neg_mix")

local function load_vmdef()
  local exe = arg and arg[-1]
  local bindir = exe and exe:match("^(.*)[/\\]")
  local paths = { dir .. "/../../../src/jit/vmdef.lua" }
  if bindir then table.insert(paths, 1, bindir .. "/jit/vmdef.lua") end
  for _, path in ipairs(paths) do
    local chunk = loadfile(path)
    if chunk then
      local ok, vmdef = pcall(chunk)
      if ok and type(vmdef) == "table" and vmdef.irnames then
        return vmdef.irnames
      end
    end
  end
  return require("jit.vmdef").irnames
end

local function ir_counts()
  local ju = require("jit.util")
  local irnames = load_vmdef()
  local counts = {}
  local tr = 0
  while tr < 64 do
    tr = tr + 1
    local info = ju.traceinfo(tr)
    if not info then break end
    for ins = 1, info.nins do
      local _, ot = ju.traceir(tr, ins)
      local name = irnames:sub(6 * (ot >> 8) + 1, 6 * (ot >> 8) + 6)
      counts[name] = (counts[name] or 0) + 1
    end
  end
  return counts
end

jit.flush()
for _ = 1, 40 do neg_mix("ABCDE", 5) end
h.ok(h.trace_count() > 0, "negative-index string.byte loop recorded a trace")
local counts = ir_counts()
h.ok((counts["ULT   "] or 0) > 0,
     "negative-index string.byte trace uses an unsigned range check")
h.eq(counts["NEG   "] or 0, 0,
     "negative-index string.byte trace has no NEG guard")
h.eq(counts["SUBOV "] or 0, 0,
     "negative-index string.byte trace has no SUBOV guard")

h.done()
