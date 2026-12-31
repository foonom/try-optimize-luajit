-- Regression: the inlined plain %.1f/%.2f/%.Nf writer in
-- lj_strfmt_putfnum() must produce exact fixed-point output across sign and
-- digit-width boundaries in both string.format and buffer:putf.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local buffer = require("string.buffer")
local format = string.format

h.eq(format("%.1f", 0.0), "0.0", "%.1f positive zero")
h.eq(format("%.1f", -0.0), "-0.0", "%.1f negative zero")
h.eq(format("%.1f", 0.5), "0.5", "%.1f half")
h.eq(format("%.1f", -0.5), "-0.5", "%.1f negative half")
h.eq(format("%.1f", 214748364.0), "214748364.0", "%.1f largest scaled int32")
h.eq(format("%.1f", -214748364.0), "-214748364.0", "%.1f negative boundary")
h.eq(format("%.2f", 12.25), "12.25", "%.2f quarter")
h.eq(format("%.2f", -12.25), "-12.25", "%.2f negative quarter")
h.eq(format("%.2f", 21474836.0), "21474836.00", "%.2f largest scaled int32")
h.eq(format("%.2f", -21474836.0), "-21474836.00", "%.2f negative boundary")
h.eq(format("%.1f", 1.005), "1.0", "%.1f off-grid fallback")
h.eq(format("%.2f", 2.675), "2.67", "%.2f off-grid fallback")
h.eq(format("%8.2f", 1.5), "    1.50", "width still takes the general path")

local function half_ref(m)
  local sign = m < 0 and "-" or ""
  local a = m < 0 and -m or m
  local ip = math.floor(a / 2)
  local frac = (a % 2) == 0 and "0" or "5"
  return sign .. ip .. "." .. frac
end

local function quarter_ref(m)
  local sign = m < 0 and "-" or ""
  local a = m < 0 and -m or m
  local ip = math.floor(a / 4)
  local f = (a % 4) * 25
  local fs = (f < 10 and "0" or "") .. f
  return sign .. ip .. "." .. fs
end

local function hash_add(acc, s)
  return (acc * 33 + #s * 17 + s:byte(1) * 3 + s:byte(#s)) % 1000000007
end

local function fixed1_loop(n)
  local acc = 0
  for i = 1, n do
    local m = (i * 37) % 2001 - 1000
    acc = hash_add(acc, format("%.1f", m * 0.5))
  end
  return acc
end

local function fixed1_model(n)
  local acc = 0
  for i = 1, n do
    local m = (i * 37) % 2001 - 1000
    acc = hash_add(acc, half_ref(m))
  end
  return acc
end

local function fixed2_loop(n)
  local acc = 0
  for i = 1, n do
    local m = (i * 53) % 4001 - 2000
    acc = hash_add(acc, format("%.2f", m * 0.25))
  end
  return acc
end

local function fixed2_model(n)
  local acc = 0
  for i = 1, n do
    local m = (i * 53) % 4001 - 2000
    acc = hash_add(acc, quarter_ref(m))
  end
  return acc
end

-- JIT/interpreter parity and exactness for both inlined precisions.
local f1 = h.jit_consistent(fixed1_loop, "inlined %.1f loop", 800)
h.eq(f1, fixed1_model(800), "inlined %.1f loop matches the digit model")
local f2 = h.jit_consistent(fixed2_loop, "inlined %.2f loop", 800)
h.eq(f2, fixed2_model(800), "inlined %.2f loop matches the digit model")
h.assert_traced(function() return fixed1_loop(800) end, "inlined %.1f loop")
h.assert_traced(function() return fixed2_loop(800) end, "inlined %.2f loop")

-- buffer:putf shares the same writer; trace it and compare against the model.
local function bufputf_loop(n)
  local b = buffer.new()
  local acc = 0
  for i = 1, n do
    local m = (i * 53) % 4001 - 2000
    b:reset()
    b:putf("%.1f:%.2f;", m * 0.5, m * 0.25)
    acc = hash_add(acc, b:get())
  end
  return acc
end

local function bufputf_model(n)
  local acc = 0
  for i = 1, n do
    local m = (i * 53) % 4001 - 2000
    acc = hash_add(acc, half_ref(m) .. ":" .. quarter_ref(m) .. ";")
  end
  return acc
end

local fb = h.jit_consistent(bufputf_loop, "inlined buffer:putf loop", 400)
h.eq(fb, bufputf_model(400), "inlined buffer:putf loop matches the model")
h.assert_traced(function() return bufputf_loop(400) end, "inlined buffer:putf loop")

h.done()
