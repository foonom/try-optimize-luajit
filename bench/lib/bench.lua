-- Shared helper for bench/*.lua microbenchmarks.
--
-- Every benchmark computes a deterministic checksum and asserts it against a
-- known-good value. This catches miscompiles and also prevents the JIT from
-- treating the workload as dead code.
--
-- Output format (one line per benchmark), parsed by bench/run_bench.sh:
--   BENCH<TAB>name<TAB>milliseconds<TAB>checksum

local M = {}

local clock = os.clock
local discover = os.getenv("BENCH_DISCOVER") == "1"

local function fmt(v)
  if type(v) == "string" then return v end
  if type(v) == "number" and v == math.floor(v) and math.abs(v) < 2^53 then
    return string.format("%.0f", v)
  end
  return tostring(v)
end

-- Run `fn` once as a warm-up (so the JIT compiles hot paths), then time one
-- call. `expected` is the deterministic checksum returned by `fn`.
function M.run(name, expected, fn)
  local checksum = fn()
  if not discover and checksum ~= expected then
    error(string.format("%s: warm-up checksum mismatch: expected %s, got %s",
      name, fmt(expected), fmt(checksum)), 2)
  end

  local t0 = clock()
  checksum = fn()
  local dt = clock() - t0

  if not discover and checksum ~= expected then
    error(string.format("%s: checksum mismatch: expected %s, got %s",
      name, fmt(expected), fmt(checksum)), 2)
  end

  print(string.format("BENCH\t%s\t%.3f\t%s", name, dt * 1000, fmt(checksum)))
end

return M
