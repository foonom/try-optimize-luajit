-- Regression: precision-padded %x/%X output (the direct byte-pair fast path
-- used by bit.tohex and %.Nx string formats) must keep exact width, case,
-- zero-value and wider-than-precision semantics, and stay JIT/interpreter
-- consistent in traced loops.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local bit = require("bit")
local ffi = require("ffi")
local format = string.format

h.eq(format("%.4x", 0xabc), "0abc", "%.4x zero-pads lowercase hex")
h.eq(format("%.4X", 0xabc), "0ABC", "%.4X zero-pads uppercase hex")
h.eq(format("%.1x", 0), "0", "%.1x zero is one digit")
h.eq(format("%.8x", 0), "00000000", "%.8x zero is all zero padding")
h.eq(format("%.0x", 0), "", "%.0x zero has no digits")
h.eq(format("%.0x", 1), "1", "%.0x one is still one digit")
h.eq(format("%.2x", 0x123456), "123456",
  "precision below the digit count does not truncate")
h.eq(format("%.16x", -1), "ffffffffffffffff", "negative number is unsigned")
h.eq(format("%.4x", 0x123456789abcdef0ULL), "123456789abcdef0",
  "64-bit cdata value through string.format")

-- Width, left alignment, alternate form and precision combinations stay on the
-- general formatter with their exact output.
h.eq(format("%8.4x", 0xabc), "    0abc", "width plus precision")
h.eq(format("%-8.4x", 0xabc), "0abc    ", "left alignment plus precision")
h.eq(format("%08.4x", 0xabc), "    0abc", "zero flag ignored with precision")
h.eq(format("%#.4x", 0xabc), "0x0abc", "alternate form plus precision")

-- bit.tohex uses the precision-padded path for every width/sign combination.
h.eq(bit.tohex(0, 0), "", "tohex width 0 for zero is empty")
h.eq(bit.tohex(1, 0), "", "tohex width 0 masks to zero")
h.eq(bit.tohex(0, 8), "00000000", "tohex zero width 8")
h.eq(bit.tohex(0xabc, 4), "0abc", "tohex lowercase width 4")
h.eq(bit.tohex(0xabc, -4), "0ABC", "tohex negative width is uppercase")
h.eq(bit.tohex(0x12345678, 16), "0000000012345678", "tohex width 16")
h.eq(bit.tohex(0x12345678, 32),
  "00000000000000000000000012345678", "tohex width 32")
h.eq(bit.tohex(0x123456789abcdef0LL), "123456789abcdef0", "tohex int64 default")
h.eq(bit.tohex(0xabcLL, 4LL), "0abc", "tohex cdata width")
h.eq(bit.tohex(-0xabcLL, -8), "FFFFF544", "tohex negative int64 uppercase")

local function hex_loop(n)
  local acc = 0
  for i = 1, n do
    local s = format("%.8x:%.6X", i * 37, i * 53)
    local t = bit.tohex(i, 8) .. bit.tohex(i, -4)
    acc = acc + #s + #t + s:byte(1) + s:byte(9) + t:byte(1) + t:byte(#t)
  end
  return acc
end

local function hex_model(n)
  local acc = 0
  for i = 1, n do
    local a = i * 37
    local b = (i * 53) & 0xffffff
    local s = format("%08x:%06X", a & 0xffffffff, b)
    -- bit.tohex(i, 8) is the low 8 hex digits; -4 uppercase low 4 digits.
    local t8 = format("%08x", i & 0xffffffff)
    local t4 = format("%04X", i & 0xffff)
    acc = acc + #s + #t8 + #t4 + s:byte(1) + s:byte(9) +
      t8:byte(1) + t4:byte(4)
  end
  return acc
end

local got = h.jit_consistent(hex_loop, "precision hex loop", 500)
h.eq(got, hex_model(500), "precision hex loop matches the model")
h.assert_traced(function() return hex_loop(500) end, "precision hex loop")

h.done()
