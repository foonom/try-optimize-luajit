-- Numeric loop workloads shared by bench/numeric.lua and
-- test/regression/tests/test_numeric.lua.
--
-- Keeping the benchmark's exact loops here means the regression test exercises
-- the same code that bench/numeric.lua times (the sieve/quicksort/binary-search
-- pattern from Phase 2/3). The loops have no data-dependent branches and each
-- records as a single root trace; tests pin their results and JIT/interpreter
-- parity at smaller sizes.

local bit = require("bit")

local M = {}

-- Closed form: 2 * (1 + ... + n) = n * (n + 1).
function M.int_sum(n)
  local s = 0
  for i = 1, n do s = s + i * 2 end
  return s
end

-- x advances by 1.25 per step and s accumulates x * 0.5, so after n steps
-- s = 0.25n + 0.3125n(n+1). All values are dyadic and exact for the test
-- sizes, but the loop is kept as the benchmark's hot path.
function M.float_mix(n)
  local x, s = 0.5, 0
  for i = 1, n do
    x = x + 1.25
    s = s + x * 0.5
  end
  return math.floor(s)
end

-- 32-bit rotate/xor/mask chain. bit.* operators return signed 32-bit values,
-- but the final band keeps the accumulator non-negative.
function M.bit_mix(n)
  local x = 0x12345678
  for i = 1, n do
    x = bit.bxor(bit.rol(x, 5), i)
    x = bit.band(x, 0x7fffffff)
  end
  return x
end

return M
