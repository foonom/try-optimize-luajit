-- Shared parser for the `luajit -jv` trace diagnostics.
--
-- bench/run_bench.sh reports per-file trace/abort counts (and abort reasons)
-- from a `-jv` run, and test/regression/tests/test_bench_suite.lua gates the
-- benchmark suite on the same numbers. Both used to carry their own copy of
-- the patterns, so a change in src/jit/v.lua's output format could leave one
-- consumer counting events while the other silently counted zero (and a
-- zero-abort gate is vacuous). This module is the single definition. It is
-- plain Lua, so it loads under luajit, and it can also be executed as a
-- script (see the bottom) to give the shell harness the same numbers.
--
-- Recognized line shapes (see src/jit/v.lua):
--
--   [TRACE   1 sieve.lua:16 loop]                     recorded root loop
--   [TRACE   5 call.lua:70 tail-recursion]            recorded root tail call
--   [TRACE   2 (1/0) sieve.lua:16 loop]               recorded side loop
--   [TRACE   3 (1/2) sieve.lua:16 -> 1]               recorded side trace
--   [TRACE   7 foo.lua:13 -- fallback to interpreter] recorded, interpreted
--   [TRACE --- foo.lua:44 -- leaving loop in root trace at foo.lua:50]
--                                                     aborted recording
--   [ABORT ...]                                       aborted recording
--
-- A line that starts with '[' and mentions trace or abort but matches none of
-- these raises an error, so a diagnostics-format change fails loudly instead
-- of making the counts (and the health gate built on them) silently empty.

local M = {}

-- True for anything that looks like a `-jv` event line, whether or not this
-- module knows the shape. Used only to distinguish "format drift" from
-- ordinary program output that happens to mention the word trace.
local function looks_like_event(line)
  if line:sub(1, 1) ~= "[" then return false end
  local lower = line:lower()
  return lower:find("trace", 1, true) ~= nil or
         lower:find("abort", 1, true) ~= nil
end

-- Text after the last " -- " inside the brackets, i.e. the abort reason of
--   [TRACE --- foo.lua:44 -- leaving loop in root trace at foo.lua:50]
-- Returns nil when the line carries no reason field at all.
local function reason_of(line)
  local inner = line:match("^%[(.*)%]$")
  if not inner then return nil end
  local last, from = nil, 1
  while true do
    local _, stop = inner:find(" -- ", from, true)
    if not stop then break end
    last, from = stop, stop + 1
  end
  if not last then return nil end
  return inner:sub(last + 1)
end

-- Classifies one -jv line.
--   returns "trace"                       recorded trace (incl. fallback)
--           "abort", <reason>             aborted recording
--           nil                           not a -jv event line
function M.classify(line)
  -- Aborted recordings: "[TRACE --- ... -- reason]" and older "[ABORT ...]".
  if line:match("^%[TRACE %-%-%-") or line:match("^%[ABORT") then
    return "abort", reason_of(line) or line:match("^%[(.*)%]$") or line
  end
  -- Recorded traces: "[TRACE %3d ...]" (numbers are right-aligned in 3 cols).
  if line:match("^%[TRACE +%d") then
    return "trace"
  end
  return nil
end

-- Root trace: no side-trace parent prefix "(parent/idx)" and no "-> N" link
-- suffix, e.g. "[TRACE   1 quicksort.lua:29 loop]". Side loop traces
-- ("[TRACE   2 (1/0) ... loop]") are deliberately not root traces.
function M.is_root(line)
  return line:match("^%[TRACE +%d+ [^%(]") ~= nil
end

-- Root loop trace: a root trace whose type is "loop".
function M.is_root_loop(line)
  return M.is_root(line) and line:match(" loop%]$") ~= nil
end

-- Root tail-recursion trace: BC_CALLT compiles to a trace that repeats through
-- tail calls instead of through a loop bytecode, e.g.
--   [TRACE   5 call.lua:70 tail-recursion]
-- It is a root trace in the same trace-number namespace, so a workload whose
-- only looping construct is a tail call records no root *loop* trace at all;
-- gates that expect tails must count them separately.
function M.is_root_tail(line)
  return M.is_root(line) and line:match(" tail%-recursion%]$") ~= nil
end

-- Origin of a recording event: the trace number, recorded-trace type and link
-- suffix are removed, so the same attempted trace has the same origin on its
-- abort line and on its successful retry:
--   [TRACE   6 (5/4) buffer.lua:104 -> 5]                -> "(5/4) buffer.lua:104"
--   [TRACE --- (5/4) buffer.lua:104 -- error thrown ...] -> "(5/4) buffer.lua:104"
--   [TRACE   1 sieve.lua:16 loop]                        -> "sieve.lua:16"
--   [TRACE --- quicksort.lua:31 -- leaving loop ... ]    -> "quicksort.lua:31"
--   [TRACE   7 foo.lua:13 -- fallback to interpreter]    -> "foo.lua:13"
-- Returns nil for lines that are not recording events.
function M.origin(line)
  local kind = M.classify(line)
  if kind == "abort" then
    return line:match("^%[TRACE %-%-%- (.-) %-%-")
  elseif kind == "trace" then
    local body = line:match("^%[TRACE +%d+ (.-)%]$")
    if not body then return nil end
    body = body:gsub(" %-%-.+$", "")
    body = body:gsub(" %-> %d+$", "")
    body = body:gsub(" loop$", "")
    body = body:gsub(" tail%-recursion$", "")
    return body
  end
  return nil
end

-- Parses the captured -jv diagnostics. Returns
--   { traces = <n>,                        recorded traces
--     aborts = { line, ... },              aborted recording lines in order
--     retried = { line, ... },             aborts retried successfully later
--     unretried = { line, ... },           aborts with no later recording
--     reasons = { { count, reason }, ... } abort counts, worst first }
--
-- An aborted recording is "retried" when a later event records a trace with
-- the same origin (see M.origin). That is the shape of an asynchronous abort:
-- LuaJIT's GC aborts an in-progress recording when it runs a finalizer
-- (gc_call_finalizer in src/lj_gc.c calls lj_trace_abort), the trace then
-- starts over and is recorded normally. Such an abort is not a health problem
-- -- the trace is still compiled -- while an abort with no matching recording
-- (NYI bytecode, a loop-unroll limit, a repeating error) means the trace was
-- never recorded and must stay fatal for the benchmark health gate.
--
-- Raises on a diagnostic-looking line that does not match a known shape.
function M.parse(text)
  local result = { traces = 0, aborts = {}, retried = {}, unretried = {},
                   reasons = {} }
  local counts, count_order = {}, {}
  local events = {}
  for line in text:gmatch("[^\n]+") do
    local kind, reason = M.classify(line)
    if kind == "trace" then
      result.traces = result.traces + 1
      events[#events + 1] = { kind = "trace", origin = M.origin(line) }
    elseif kind == "abort" then
      result.aborts[#result.aborts + 1] = line
      events[#events + 1] = { kind = "abort", line = line,
                              origin = M.origin(line), reason = reason }
      if counts[reason] then
        counts[reason] = counts[reason] + 1
      else
        counts[reason] = 1
        count_order[#count_order + 1] = reason
      end
    elseif looks_like_event(line) then
      error("jv: unrecognized JIT diagnostic line: " .. line, 0)
    end
  end
  for i, event in ipairs(events) do
    if event.kind == "abort" then
      local retried = false
      for j = i + 1, #events do
        if events[j].kind == "trace" and events[j].origin == event.origin then
          retried = true
          break
        end
      end
      if retried then
        result.retried[#result.retried + 1] = event.line
      else
        result.unretried[#result.unretried + 1] = event.line
      end
    end
  end
  for _, reason in ipairs(count_order) do
    result.reasons[#result.reasons + 1] =
      { count = counts[reason], reason = reason }
  end
  -- Same ordering the old `sort | uniq -c | sort -rn` produced: most frequent
  -- reason first, ties alphabetical.
  table.sort(result.reasons, function(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return a.reason < b.reason
  end)
  return result
end

-- Counts root traces matching `pred` whose line contains `needle` (plain text).
local function count_roots(text, pred, needle)
  local n = 0
  for line in text:gmatch("[^\n]+") do
    if pred(line) and (not needle or line:find(needle, 1, true)) then
      n = n + 1
    end
  end
  return n
end

-- Counts root loop traces whose line contains `needle` (plain text).
function M.loop_roots(text, needle)
  return count_roots(text, M.is_root_loop, needle)
end

-- Counts root tail-recursion traces whose line contains `needle` (plain text).
function M.tail_roots(text, needle)
  return count_roots(text, M.is_root_tail, needle)
end

M.looks_like_event = looks_like_event

-- Script mode, used by bench/run_bench.sh:
--   luajit bench/lib/jv.lua <captured -jv output>
-- prints a machine-readable summary:
--   traces<TAB>n
--   aborts<TAB>n
--   reason<TAB>count<TAB>reason
-- Exits non-zero (and prints a diagnostic) on an unreadable file or on
-- diagnostics-format drift.
if select("#", ...) > 0 then
  local path = ...
  local f = io.open(path, "r")
  if not f then
    io.stderr:write("jv: cannot read diagnostics file: " .. tostring(path) .. "\n")
    os.exit(1)
  end
  local text = f:read("*a")
  f:close()
  local ok, result = pcall(M.parse, text)
  if not ok then
    io.stderr:write(tostring(result) .. "\n")
    os.exit(1)
  end
  io.write("traces\t", result.traces, "\n")
  io.write("aborts\t", #result.aborts, "\n")
  io.write("retried\t", #result.retried, "\n")
  io.write("unretried\t", #result.unretried, "\n")
  for _, entry in ipairs(result.reasons) do
    io.write("reason\t", entry.count, "\t", entry.reason, "\n")
  end
end

return M
