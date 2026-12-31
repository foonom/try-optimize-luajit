-- Regression: `#tostring(int)` is folded to a direct decimal-length helper
-- (lj_strfmt_int_len) in lj_opt_fold.c, so the dead TOSTR allocation can be
-- eliminated. The folded length must match the full formatter for every int32
-- boundary, including negative values and INT32_MIN (11 bytes).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local bit = require("bit")

-- Constant operands record as TOSTR INT and hit the constant fold in
-- fload_str_len_tostr(); check every power-of-ten boundary and both signs.
local cases = {
  0, 1, -1, 9, -9, 10, -10, 99, -99, 100, -100, 999, -999, 1000, -1000,
  9999, -9999, 10000, -10000, 99999, -99999, 100000, -100000,
  999999, -999999, 1000000, -1000000, 9999999, -9999999,
  10000000, -10000000, 99999999, -99999999, 100000000, -100000000,
  999999999, -999999999, 1000000000, -1000000000, 1000000001, -1000000001,
  2147483647, -2147483647, -2147483648,
}
for i = 1, #cases do
  local v = cases[i]
  h.eq(#tostring(v), #string.format("%d", v), "length of constant " .. v)
end

-- A hot positive loop, as in bench/lib/conv.lua's tostring_sum().
local function len_sum(n)
  local acc = 0
  for i = 1, n do
    acc = acc + #tostring(i)
  end
  return acc
end
local function len_model(n)
  local acc = 0
  for i = 1, n do
    acc = acc + #string.format("%d", i)
  end
  return acc
end
h.eq(h.jit_consistent(len_sum, "hot #tostring loop", 5000), len_model(5000),
     "hot #tostring loop matches the model")

-- A hot loop crossing zero into negative int32 values: the helper must add
-- the sign byte and count digits of |k| for every value.
local function signed_sum(n)
  local acc = 0
  for i = 1, n do
    local v = i - 1000
    acc = acc + #tostring(v)
  end
  return acc
end
local function signed_model(n)
  local acc = 0
  for i = 1, n do
    acc = acc + #string.format("%d", i - 1000)
  end
  return acc
end
h.eq(h.jit_consistent(signed_sum, "signed #tostring loop", 5000),
     signed_model(5000), "signed #tostring loop matches %d")

-- INT32_MIN and its neighbours in a traced loop (UB-free via bitwise ops).
local function intmin_sum(n)
  local acc = 0
  for i = 1, n do
    local v = bit.bor(-2147483648 + (i % 4))
    acc = acc + #tostring(v)
  end
  return acc
end
local function intmin_model(n)
  local acc = 0
  for i = 1, n do
    local v = bit.bor(-2147483648 + (i % 4))
    acc = acc + #string.format("%d", v)
  end
  return acc
end
h.eq(h.jit_consistent(intmin_sum, "INT32_MIN #tostring loop", 4000),
     intmin_model(4000), "INT32_MIN #tostring loop matches %d")

-- When the string itself is still observed it must still be produced intact;
-- the length fold must not replace the value.
local function keep(s) return s end
local function observe(n)
  local acc = 0
  for i = 1, n do
    local s = keep(tostring(-i * 1000))
    acc = acc + #s + s:byte(1) * 7 + s:byte(-1)
  end
  return acc
end
local function observe_model(n)
  local acc = 0
  for i = 1, n do
    local s = string.format("%d", -i * 1000)
    acc = acc + #s + s:byte(1) * 7 + s:byte(-1)
  end
  return acc
end
h.eq(h.jit_consistent(observe, "observed tostring string", 2000),
     observe_model(2000), "observed tostring string matches the model")

-- Calling through a shadowed global must still invoke the wrapper once per
-- step, even though the builtin path is folded.
local real_tostring = tostring
local calls = 0
tostring = function(v)
  calls = calls + 1
  return real_tostring(v)
end
local ok, sum = pcall(len_sum, 100)
tostring = real_tostring
h.ok(ok, "wrapped tostring loop runs: " .. real_tostring(sum))
h.eq(sum, len_model(100), "wrapped tostring loop result")
h.eq(calls, 100, "wrapped tostring called once per step")

-- IR contract: an unobserved tostring() in the loop must not leave TOSTR or
-- a str.len FLOAD in the trace (only the length helper call remains).
local function load_vmdef()
  local exe = arg and arg[-1]
  local bindir = exe and exe:match("^(.*)[/\\]")
  local paths = { dir .. "/../../../src/jit/vmdef.lua" }
  if bindir then table.insert(paths, 1, bindir .. "/jit/vmdef.lua") end
  for _, path in ipairs(paths) do
    local chunk = loadfile(path)
    if chunk then
      local ok2, vmdef = pcall(chunk)
      if ok2 and type(vmdef) == "table" and vmdef.irnames then return vmdef end
    end
  end
  return require("jit.vmdef")
end
local vmdef = load_vmdef()
local irnames = vmdef.irnames
local str_len_field
for i = 0, 40 do
  if vmdef.irfield[i] == "str.len" then str_len_field = i end
end
h.ok(str_len_field ~= nil, "the generated IR field table names str.len")
local function op_name(ot)
  local o = ot >> 8
  return irnames:sub(6 * o + 1, 6 * o + 6)
end
local function trace_ir_counts(fn, ...)
  local ju = require("jit.util")
  jit.flush()
  for _ = 1, 100 do fn(...) end
  local ntostr, nlen = 0, 0
  for tr = 1, 64 do
    local info = ju.traceinfo(tr)
    if not info then break end
    for ins = 1, info.nins do
      local _, ot, _, op2 = ju.traceir(tr, ins)
      local name = op_name(ot)
      if name:match("^TOSTR") then ntostr = ntostr + 1 end
      if name:match("^FLOAD") and op2 == str_len_field then nlen = nlen + 1 end
    end
  end
  return ntostr, nlen
end
local nt, nl = trace_ir_counts(len_sum, 3000)
h.eq(nt, 0, "hot #tostring loop: no TOSTR remains in the trace")
h.eq(nl, 0, "hot #tostring loop: no str.len FLOAD remains in the trace")
nt, nl = trace_ir_counts(signed_sum, 3000)
h.eq(nt, 0, "signed #tostring loop: no TOSTR remains in the trace")
h.eq(nl, 0, "signed #tostring loop: no str.len FLOAD remains in the trace")

h.assert_traced(function() return len_sum(500) end, "#tostring loop")
h.done()
