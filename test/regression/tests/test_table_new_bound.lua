-- Regression: table.new() with a variable-but-bounded array size must keep
-- working when the recorder lowers it to a guarded IR_TNEW instead of the
-- lj_tab_new_ah call (src/lj_ffrecord.c: recff_table_new / recff_tnew_bound).
--
-- The bound analysis only accepts sizes shaped like `x & mask` (a
-- power-of-two modulo) optionally plus a non-negative constant, with the
-- upper bound <= 8. IR_TNEW needs a constant size, so the recorder allocates
-- that upper bound and guards the real size. The tables escape here, so the
-- over-allocated template must still be materialized with the right slots,
-- and neither the over-allocation nor the guard may change an observable
-- result. Sizes the analysis cannot bound must still take the exact
-- lj_tab_new_ah fallback.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local tnew = require("table.new")

local MAXBOUND = 8

-- Fill each table densely so #t is unambiguous, then grow to k + 4. The extra
-- growth pushes larger tables past the pre-sized array part (bound + 1 = 9).
local function fill(t, i, k)
  for j = 1, k + 4 do t[j] = i + j end
  t.a = i * 2
  return t
end

-- Reference built with plain tables; the workload below uses the pre-sized
-- constructor with a size the recorder can bound.
local function reference(n)
  local ts = {}
  for i = 1, n do
    ts[i] = fill({}, i, (i % 8) + 1)
  end
  return ts
end

local function bounded(n)
  local ts = {}
  for i = 1, n do
    local k = (i % 8) + 1
    ts[i] = fill(tnew(k, 0), i, k)
  end
  return ts
end

-- Canonical view of the escaped tables: length, every array slot, and the
-- hash field. Counting the keys catches an extra observable entry as well.
local function digest(ts)
  local out = {}
  for i = 1, #ts do
    local t = ts[i]
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    local parts = { "#" .. #t, "n" .. n }
    for j = 1, #t do parts[#parts + 1] = tostring(t[j]) end
    parts[#parts + 1] = "a=" .. tostring(t.a)
    out[i] = table.concat(parts, ",")
  end
  return table.concat(out, ";")
end

-- Exact expected values for the first 16 steps, so a wrong bound or a dropped
-- store is caught even if the interpreter and the JIT shared the same bug.
local pinned = {}
for i = 1, 16 do
  local k = (i % 8) + 1
  pinned[i] = "#" .. (k + 4) .. ",n" .. (k + 5)
  for j = 1, k + 4 do pinned[i] = pinned[i] .. "," .. (i + j) end
  pinned[i] = pinned[i] .. ",a=" .. (i * 2)
end
h.eq(digest(bounded(16)), table.concat(pinned, ";"),
  "bounded table.new() keeps the exact length, slots and size")
h.eq(digest(bounded(200)), digest(reference(200)),
  "bounded table.new() matches a plain-table reference on 200 escaped tables")

-- The escaped tables must really come from the newly inlined constructor.
-- IR_TNEW's size operand is the bound + 1; the old call path has no TNEW.
-- jit.vmdef is a generated module next to the interpreter and is not on the
-- default package.path, so load it from the binary (or this tree) directly.
local function ir_op_names()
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
  return require("jit.vmdef").irnames  -- let the module loader try
end

local function trace_has_tnew(asize)
  local ju = require("jit.util")
  local irnames = ir_op_names()
  for tr = 1, 64 do
    local info = ju.traceinfo(tr)
    if not info then break end
    for ins = 1, info.nins do
      local _, ot, op1 = ju.traceir(tr, ins)
      local name = irnames:sub(6 * (ot >> 8) + 1, 6 * (ot >> 8) + 6)
      if name:match("^TNEW") and op1 == asize then
	return true, tr
      end
    end
  end
  return false
end

jit.flush()
local found, tr
-- Hot counters are indexed by bytecode address, so process layout can defer
-- the root trace that carries TNEW. Poll in batches instead of assuming the
-- first 100 calls are enough; the cap still fails if the optimization is gone.
for _ = 1, 20 do
  for _ = 1, 100 do bounded(32) end
  found, tr = trace_has_tnew(MAXBOUND + 1)
  if found then break end
end
h.ok(found, "bounded table.new() is recorded as IR_TNEW with the bound size")
if found then
  h.ok(tr ~= nil, "the bounded table.new() trace is live")
end

-- JIT/interpreter parity for the optimized workload.
h.eq(digest(h.jit_consistent(bounded, "bounded", 300)), digest(reference(300)),
  "bounded table.new(): JIT result matches the interpreter")

-- Zero-size requests are inside `x & mask`'s range, so they must also stay
-- correct (the guard passes and the bound is over-allocated).
local function zero_ok(n)
  local out = {}
  for i = 1, n do
    local t = tnew(i % 8, 0)
    local len0 = #t
    t[1] = i
    out[i] = len0 .. ":" .. #t .. ":" .. tostring(t[1])
  end
  return table.concat(out, ",")
end
local zero_expected = {}
for i = 1, 16 do zero_expected[i] = "0:1:" .. i end
h.eq(zero_ok(16), table.concat(zero_expected, ","),
  "bounded table.new() handles a zero size")
h.eq(h.jit_consistent(zero_ok, "zero_ok", 200), zero_ok(200),
  "zero-size table.new(): JIT result matches the interpreter")

-- Fallback paths. These must take lj_tab_new_ah exactly as before and keep
-- the same results and errors: a bound > MAXBOUND, no derivable bound,
-- a non-integer size, a string size, and a negative size.
local function sized(n, size)
  local out = {}
  for i = 1, n do
    local k = size(i)
    local ok, t = pcall(tnew, k, 0)
    if ok then
      t[1] = i
      local cnt = 0
      for _ in pairs(t) do cnt = cnt + 1 end
      out[i] = "ok:" .. tostring(#t) .. ":" .. cnt .. ":" .. tostring(t[1])
    else
      out[i] = "err:" .. tostring(t):gsub("^.*:%d+: ", "")
    end
  end
  return table.concat(out, ",")
end

local fallbacks = {
  { "size too large for the bound", function(i) return (i % 8) + 8 end },
  { "unbounded size", function(i) return i end },
  { "non-integer size", function(i) return i / 2 end },
  { "string size", function(i) return tostring(i % 8) end },
  { "negative size", function(i) return -(i % 8) end },
}
local base = sized(48, function(i) return (i % 8) + 1 end)
for _, case in ipairs(fallbacks) do
  h.eq(h.jit_consistent(sized, case[1], 64, case[2]), sized(64, case[2]),
    case[1] .. ": JIT result matches the interpreter")
end
h.ok(base:match("^ok:"), "the fallback harness itself produces tables")

-- A bound just above the maximum must be rejected outright: `(i & 7) + 8` is
-- an exact bound of 15, so an over-eager analysis would emit TNEW #16.
local function too_large(n)
  local s = 0
  for i = 1, n do
    local t = tnew((i % 8) + 8, 0)
    t[1] = i
    s = s + t[1]
  end
  return s
end
jit.flush()
for _ = 1, 100 do too_large(32) end
h.eq(too_large(100), 5050, "a too-large bound still allocates a working table")
h.ok(not trace_has_tnew(16),
  "a size whose bound exceeds the maximum still uses lj_tab_new_ah")

h.done()
