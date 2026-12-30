-- Regression: plain %.Nf (0 <= N <= 9) fast path in lj_strfmt_putfnum().
-- Values on the decimal grid are written directly, so negative zero, rounding
-- boundaries, int32 range edges, precision/flag fallbacks and buffer:putf must
-- all keep the exact generic output.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local format = string.format

h.eq(format("%.0f", 0.0), "0", "%.0f positive zero")
h.eq(format("%.0f", -0.0), "-0", "%.0f negative zero")
h.eq(format("%.1f", -0.0), "-0.0", "%.1f negative zero")
h.eq(format("%.2f", -0.0), "-0.00", "%.2f negative zero")
h.eq(format("%.1f", 0.1), "0.1", "%.1f exact tenth")
h.eq(format("%.1f", -0.1), "-0.1", "%.1f negative tenth")
h.eq(format("%.1f", 2.5), "2.5", "%.1f positive half")
h.eq(format("%.1f", -2.5), "-2.5", "%.1f negative half")
h.eq(format("%.2f", 12.5), "12.50", "%.2f trailing zero")
h.eq(format("%.2f", -12.5), "-12.50", "%.2f negative trailing zero")
h.eq(format("%.2f", 123456.78), "123456.78", "%.2f multi-digit fraction")
h.eq(format("%.2f", -21474836.48), "-21474836.48", "%.2f negative int32 edge")
h.eq(format("%.0f", -2147483648.0), "-2147483648", "%.0f INT32_MIN")
h.eq(format("%.0f", 2147483647.0), "2147483647", "%.0f INT32_MAX")
h.eq(format("%.0f", 2147483648.0), "2147483648", "%.0f past int32")
h.eq(format("%.3f", 1.125), "1.125", "%.3f eighth")
h.eq(format("%.3f", -0.125), "-0.125", "%.3f negative eighth")
h.eq(format("%.6f", 1.5), "1.500000", "%.6f six digits")
h.eq(format("%.9f", 0.5), "0.500000000", "%.9f nine digits")

-- Grid misses and ties must fall back to the generic rounding path.
h.eq(format("%.1f", 1.005), "1.0", "%.1f generic rounding")
h.eq(format("%.2f", 1.005), "1.00", "%.2f generic rounding")
h.eq(format("%.2f", 2.675), "2.67", "%.2f tie rounds down")
h.eq(format("%.1f", 0.15), "0.1", "%.1f tie rounds down")
h.eq(format("%.2f", 0.29), "0.29", "%.2f non-grid tenth")
h.eq(format("%.1f", 0.29), "0.3", "%.1f rounded tenth")
h.eq(format("%.2f", 1/0), "inf", "%.2f infinity")
h.eq(format("%.2f", -1/0), "-inf", "%.2f negative infinity")
h.eq(format("%.2f", 0/0), "nan", "%.2f nan")
h.eq(format("%.2f", 1e20), "100000000000000000000.00", "%.2f huge")
h.eq(format("%.10f", 0.5), "0.5000000000", "%.10f falls back")
h.eq(format("%8.2f", 1.5), "    1.50", "%8.2f width falls back")
h.eq(format("%-8.2f", 1.5), "1.50    ", "%-8.2f left falls back")
h.eq(format("%+08.2f", 1.5), "+0001.50", "%+08.2f flags fall back")
h.eq(format("%#.0f", 1.5), "2.", "%#.0f alt falls back")
h.eq(format("%+ .2f", 1.5), "+1.50", "%+ .2f space/plus falls back")

-- Dynamic fixed formats must match between interpreter and JIT.
local function mixed(n)
  local acc = 0
  for i = 1, n do
    local x = i * 0.5
    local s = format("%.1f:%.2f:%.0f", x, x * 0.25, x)
    acc = (acc * 131 + #s) % 1000000007
    for j = 1, #s do
      acc = (acc * 131 + s:byte(j)) % 1000000007
    end
  end
  return acc
end
h.jit_consistent(mixed, "JIT/interpreter fixed-format hash", 1000)

-- buffer:putf uses the same number conversion helper.
local buffer = require("string.buffer")
local function bufputf(n)
  local b = buffer.new()
  for i = 1, n do
    b:putf("%.1f,%.2f,%.3f;", -i * 0.5, i * 0.25, i * 0.125)
  end
  return b:get()
end
local s = bufputf(3)
h.eq(s, "-0.5,0.25,0.125;-1.0,0.50,0.250;-1.5,0.75,0.375;",
  "buffer:putf fixed conversions")
h.jit_consistent(function() return #bufputf(200) end, "JIT buffer:putf length")

h.done()
