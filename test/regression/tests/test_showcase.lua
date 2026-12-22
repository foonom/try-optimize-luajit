-- Regression: SHOWCASE.md stays honest and agrees with the suite.
--
-- SHOWCASE.md makes factual claims about this tree versus upstream LuaJIT:
-- the benchmark inventory, the headline comparison numbers, and the
-- invocation-layout experiment behind them. A documentation file that drifts
-- from the code is worse than no documentation, so this gate ties it to the
-- sources of truth:
--
--   * the benchmark inventory is derived from bench/*.lua (one pinned
--     checksum per b.run) and must match both what SHOWCASE.md says and the
--     rows of the latest "## Upstream comparison" section in BENCH_LOG.md,
--   * every checksum in that comparison table must equal the checksum the
--     benchmark currently pins. If a workload changes, the recorded
--     comparison is no longer about this suite and this fails, instead of the
--     document silently aging,
--   * the summary bullets in that section are recomputed from its own table
--     (geometric mean, median absolute delta, counts within ±1%/±2%), so a
--     transcription error in the log is caught even if the table is right,
--   * the same headline numbers must appear in SHOWCASE.md, and the document
--     must keep the pieces that make it honest: the vendored commit, the
--     "not a faster LuaJIT" statement, the path-length experiment, and the
--     reproduce commands that exist in the tree.
--
-- The last check is what would have caught the stale "21 benchmark files"
-- count that this iteration fixed in BENCH_LOG.md.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local root = dir .. "/../../.."
local benchdir = root .. "/bench"
local log = root .. "/BENCH_LOG.md"
local showcase = root .. "/SHOWCASE.md"

local function sh_quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  return text
end

local function list_bench_files()
  local files = {}
  local pipe = io.popen("ls " .. sh_quote(benchdir) .. "/*.lua 2>/dev/null")
  if pipe then
    for path in pipe:lines() do
      files[#files + 1] = path
    end
    pipe:close()
  end
  return files
end

-- The benchmark inventory: every b.run("name", checksum, ...) pin, exactly as
-- the benchmark files pass it to bench/lib/bench.lua.
local function bench_pins()
  local pins, order, files = {}, {}, list_bench_files()
  local malformed = 0
  for _, path in ipairs(files) do
    local text = read(path) or ""
    local before = #order
    for name, checksum in text:gmatch('b%.run%(%s*"([^"]+)"%s*,%s*(%d+)') do
      if pins[name] then
        malformed = malformed + 1
      else
        pins[name] = checksum
        order[#order + 1] = name
      end
    end
    -- A bench file with no b.run would parse as zero benchmarks; count it as
    -- malformed so a broken file cannot shrink the inventory unnoticed.
    if #order == before then
      malformed = malformed + 1
    end
  end
  return pins, order, files, malformed
end

-- Returns the section that starts at the last occurrence of `heading` and ends
-- before the next top-level heading (or EOF).
local function last_section(text, heading)
  local start, init = nil, 1
  while true do
    local s, e = text:find(heading, init, true)
    if not s then break end
    start, init = s, e + 1
  end
  if not start then return nil end
  local next_start = text:find("\n## ", start + #heading, true)
  return text:sub(start, next_start and (next_start - 1) or #text)
end

local function parse_comparison(section)
  local rows, by_name = {}, {}
  for line in section:gmatch("[^\n]+") do
    local name, ours, up, delta, o_spread, u_spread, checksum =
      line:match("^| ([%w_/]+) | (%-?%d+%.%d%d%d) | (%-?%d+%.%d%d%d) | " ..
        "([%+%-]%d+%.%d%%) | (%d+%.%d%%) | (%d+%.%d%%) | (%d+) |$")
    if name then
      local row = {
        name = name,
        ours = tonumber(ours),
        up = tonumber(up),
        checksum = checksum,
      }
      rows[#rows + 1] = row
      by_name[name] = (by_name[name] or 0) + 1
    end
  end
  return rows, by_name
end

local pins, order, files, malformed = bench_pins()
h.eq(malformed, 0, "every bench file has exactly one b.run pin per benchmark")
h.eq(#files, 24, "bench/ contains the twenty-four benchmark files SHOWCASE.md describes")
h.ok(#order >= 100, "the benchmark suite still contains on the order of 100 benchmarks")

local log_text = read(log)
h.ok(log_text ~= nil, "BENCH_LOG.md is readable")
local show_text = read(showcase)
h.ok(show_text ~= nil, "SHOWCASE.md exists")

if not (log_text and show_text) then
  h.done()
  return
end

h.ok(#show_text > 3000, "SHOWCASE.md is a real document, not a stub")
h.ok(show_text:match("^# Showcase\n") ~= nil, "SHOWCASE.md starts with its title")
h.ok(show_text:find("b82d612", 1, true) ~= nil,
  "SHOWCASE.md names the vendored upstream commit")
h.ok(show_text:lower():find("does not contain a faster luajit", 1, true) ~= nil,
  "SHOWCASE.md keeps the honest headline (no speedup claim)")
h.ok(show_text:find("ffi/fill_big", 1, true) ~= nil and
  show_text:lower():find("path", 1, true) ~= nil,
  "SHOWCASE.md keeps the invocation-layout experiment")
h.ok(show_text:find("bench/run_bench.sh", 1, true) ~= nil,
  "SHOWCASE.md documents the real benchmark harness")
h.ok(show_text:find("./check.sh", 1, true) ~= nil,
  "SHOWCASE.md documents the real check entry point")
h.ok(show_text:find("-jv", 1, true) ~= nil,
  "SHOWCASE.md mentions the trace diagnostics")

local section = last_section(log_text, "## Upstream comparison")
h.ok(section ~= nil, "BENCH_LOG.md has an upstream comparison section")

if not section then
  h.done()
  return
end

local rows, by_name = parse_comparison(section)
h.eq(#rows, #order,
  "the latest upstream comparison covers every benchmark in the suite")

-- Inventory agreement: one row per benchmark, every checksum still the one
-- the benchmark pins.
local missing = 0
local mismatched = 0
local duplicated = 0
for _, name in ipairs(order) do
  if not by_name[name] then
    missing = missing + 1
  elseif by_name[name] > 1 then
    duplicated = duplicated + 1
  end
end
h.eq(missing, 0, "every benchmark appears in the latest comparison table")
h.eq(duplicated, 0, "no benchmark appears twice in the comparison table")
for _, row in ipairs(rows) do
  if pins[row.name] ~= row.checksum then
    mismatched = mismatched + 1
  end
end
h.eq(mismatched, 0,
  "every comparison checksum equals the checksum the benchmark pins")

-- Summary consistency: recompute the bullets from the table itself. The
-- medians are rounded to 3 decimals, so the geometric mean is compared at
-- 0.1% and the median at 0.02 percentage points.
local logsum, abs_deltas, w1, w2 = 0, {}, 0, 0
for _, row in ipairs(rows) do
  local ratio = row.ours / row.up
  logsum = logsum + math.log(ratio)
  local d = math.abs(row.ours - row.up) / row.up
  abs_deltas[#abs_deltas + 1] = d
  if d <= 0.01 then w1 = w1 + 1 end
  if d <= 0.02 then w2 = w2 + 1 end
end
table.sort(abs_deltas)
local n = #abs_deltas
local median = (n % 2 == 1)
  and abs_deltas[(n + 1) / 2]
  or (abs_deltas[n / 2] + abs_deltas[n / 2 + 1]) / 2
local geomean = math.exp(logsum / n)

local claimed_count = section:match("All%s+%*%*(%d+) benchmarks produced the same checksum")
local claimed_geomean, claimed_delta = section:match(
  "Geometric mean of ours/upstream:%s*%*%*([%d%.]+)%s*%(([%+%-][%d%.]+)%%%)%*%*")
local claimed_median, claimed_w1, claimed_wn1, claimed_w2, claimed_wn2 =
  section:match("Median |delta|:%s*%*%*([%d%.]+)%%%*%*;%s*(%d+)/(%d+) within ±1%%,%s*(%d+)/(%d+) within ±2%%")

h.eq(tonumber(claimed_count), n,
  "the comparison says it covers every row it tabulates")
h.ok(claimed_geomean ~= nil and
  math.abs(tonumber(claimed_geomean) - geomean) <= 0.001,
  "the stated geometric mean matches the table")
h.ok(claimed_delta ~= nil and
  math.abs(tonumber(claimed_delta) / 100 - (geomean - 1)) <= 0.001,
  "the stated geometric-mean delta matches the table")
h.ok(claimed_median ~= nil and
  math.abs(tonumber(claimed_median) / 100 - median) <= 0.0002,
  "the stated median absolute delta matches the table")
h.eq(tonumber(claimed_w1), w1, "the stated ±1% count matches the table")
h.eq(tonumber(claimed_wn1), n, "the ±1% denominator is the whole table")
h.eq(tonumber(claimed_w2), w2, "the stated ±2% count matches the table")
h.eq(tonumber(claimed_wn2), n, "the ±2% denominator is the whole table")

-- The file-count claim lives in the result bullets because it is about the
-- `-jv` trace check, and it is exactly what went stale before. A refresh may
-- state either full identity or an explicit matched subset (the Lua-comparator
-- sort helper adds a few traces in algorithms.lua); require the stated total
-- to be the real file count and the matched subset to be in range.
local claimed_same, claimed_files =
  section:match("trace counts are identical for all (%d+) benchmark files")
if claimed_same then
  claimed_files = claimed_same
else
  claimed_same, claimed_files =
    section:match("trace counts are identical for (%d+) of (%d+) benchmark files")
end
h.eq(tonumber(claimed_files), #files,
  "the comparison states the real number of benchmark files")
h.ok(tonumber(claimed_same) ~= nil and tonumber(claimed_same) <= #files,
  "the comparison states how many benchmark files have identical trace counts")

-- SHOWCASE.md must quote the same headline numbers as the log it summarizes.
local tokens = {
  [1] = claimed_geomean,
  [2] = "(" .. claimed_delta .. "%)",
  [3] = claimed_median .. "%",
  [4] = claimed_w1 .. "/" .. claimed_wn1,
  [5] = claimed_w2 .. "/" .. claimed_wn2,
}
for i = 1, 5 do
  h.ok(tokens[i] and show_text:find(tokens[i], 1, true) ~= nil,
    "SHOWCASE.md quotes the comparison figure " .. tostring(tokens[i]))
end

local doc_files = show_text:match("%*%*(%d+) benchmark files%*%*")
local doc_benches = show_text:match("%*%*(%d+) benchmarks%*%*")
h.eq(tonumber(doc_files), #files,
  "SHOWCASE.md states the real number of benchmark files")
h.eq(tonumber(doc_benches), #order,
  "SHOWCASE.md states the real number of benchmarks")

h.done()
