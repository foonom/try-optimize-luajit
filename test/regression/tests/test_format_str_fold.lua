-- Regression: buffer-chain length folds for width/precision `%s` and `%q`.
--
-- `string.format()` records `%10s`/`%-12s` as lj_strfmt_putfstr() calls and
-- `%q` as lj_strfmt_putquoted(). When only `#out` is observed, the optimizer
-- now folds those calls into length arithmetic plus lj_strfmt_quoted_len()
-- for dynamic quoted strings, eliminating the buffer and final intern. These
-- assertions pin the `%s` padding/precision rules, the full `%q` escape-length
-- rule (including control escapes whose width depends on the next byte), and
-- the IR contract that no format buffer chain remains in the trace.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function str_len_model(width, prec, s)
  local len = #s
  if prec and len > prec then len = prec end
  if width > len then len = width end
  return len
end

-- `%q` mirrors strfmt_quotechar(): printable bytes other than '"' and '\'
-- take one byte; '"', '\' and '\n' take two; control bytes take 2, 3 or 4
-- bytes depending on their value and whether the following byte is a digit.
local function quote_len_model(s)
  local n = 2
  for i = 1, #s do
    local c = s:byte(i)
    if c == 34 or c == 92 or c == 10 then
      n = n + 2
    elseif c < 32 or c == 127 then
      local nb = s:byte(i + 1)
      local next_digit = nb and nb >= 48 and nb <= 57
      if c >= 100 or next_digit then
        n = n + 4
      elseif c >= 10 then
        n = n + 3
      else
        n = n + 2
      end
    else
      n = n + 1
    end
  end
  return n
end

local str_specs = {
  { "%s", 0, nil }, { "%5s", 5, nil }, { "%-5s", 5, nil },
  { "%.2s", 0, 2 }, { "%5.2s", 5, 2 }, { "%-5.2s", 5, 2 },
  { "%2.5s", 2, 5 }, { "%.0s", 0, 0 }, { "%3.0s", 3, 0 },
}
local words = {
  "", "a", "xy", "abcdef", "abcdefghijkl", "0123456789abc", "a\tb", "\0" .. "1",
}

local function str_len_sum(spec, list, rounds)
  local s = 0
  local n = #list
  for i = 1, rounds do
    s = s + #string.format(spec, list[i % n + 1])
  end
  return s
end

for _, sp in ipairs(str_specs) do
  local expected = 0
  for _, w in ipairs(words) do
    expected = expected + str_len_model(sp[2], sp[3], w)
  end
  expected = expected * 2
  local function run(rounds)
    return str_len_sum(sp[1], words, rounds)
  end
  h.eq(h.jit_consistent(run, "format " .. sp[1], 16), expected,
    sp[1] .. " dynamic width/precision matches model")
end

-- Pin the two subtle `%s` width/precision combinations directly.
h.eq(string.format("%5.2s", "abcdef"), "   ab", "%5.2s truncates then pads")
h.eq(string.format("%-5.2s", "abcdef"), "ab   ", "%-5.2s pads on the right")
h.eq(string.format("%2.5s", "abcdef"), "abcde", "%2.5s truncates to precision")

-- Every byte value plus tricky control-byte/next-digit sequences, through
-- both the interpreter and the folded length helper.
local qwords = {}
for i = 0, 255 do
  qwords[#qwords + 1] = string.char(i)
end
for i = 0, 31 do
  qwords[#qwords + 1] = string.char(i) .. "5"
  qwords[#qwords + 1] = "5" .. string.char(i)
  qwords[#qwords + 1] = string.char(i) .. string.char(i)
end
qwords[#qwords + 1] = "\0\0" .. "9"
qwords[#qwords + 1] = "\127" .. "5"
qwords[#qwords + 1] = "a\nb"
qwords[#qwords + 1] = "a\\b\"c"

local qexpected = 0
for _, s in ipairs(qwords) do
  local actual = #string.format("%q", s)
  h.eq(actual, quote_len_model(s), "%q length model byte sequence " .. #s)
  qexpected = qexpected + actual
end

local function q_len_sum(list, rounds)
  local s = 0
  local n = #list
  for i = 1, rounds do
    s = s + #string.format("%q", list[i % n + 1])
  end
  return s
end
h.eq(h.jit_consistent(function(rounds) return q_len_sum(qwords, rounds) end,
  "all-byte %q loop", #qwords), qexpected,
  "all-byte %q loop: JIT result matches interpreter/model")

-- Width/precision on `%q` is ignored by both interpreter and recorder; the
-- folded length must ignore it as well.
local function q_flag_sum(rounds)
  local s = 0
  for i = 1, rounds do
    s = s + #string.format("%5.2q", qwords[i % 8 + 1])
  end
  return s
end
local qflag_expected = 0
for i = 1, 8 do qflag_expected = qflag_expected + quote_len_model(qwords[i]) end
h.eq(h.jit_consistent(q_flag_sum, "%5.2q loop", 8), qflag_expected,
  "%5.2q ignores width/precision and still folds")

-- The benchmark-shaped combined format must keep full JIT/interpreter parity.
local bench_words = { "a", "abcdefghijkl", "xy", "0123456789abc" }
local bench_qwords = { "a\tb", "q\"x", "line\n", "plain" }
local function bench_len(rounds)
  local s = 0
  for i = 1, rounds do
    local a = bench_words[i % 4 + 1]
    local b = bench_words[(i + 1) % 4 + 1]
    local q = bench_qwords[i % 4 + 1]
    s = s + #string.format("[%10s][%-12s][%q]", a, b, q)
  end
  return s
end
local bench_expected = 0
for i = 1, 400 do
  local a = bench_words[i % 4 + 1]
  local b = bench_words[(i + 1) % 4 + 1]
  local q = bench_qwords[i % 4 + 1]
  bench_expected = bench_expected + 6 + str_len_model(10, nil, a) +
    str_len_model(12, nil, b) + quote_len_model(q)
end
h.eq(h.jit_consistent(bench_len, "combined format length loop", 400),
  bench_expected, "combined [%10s][%-12s][%q] loop matches model")

-- Escaping the result string keeps the actual content intact.
local function keep(s) return s end
local function escaped_len(rounds)
  local s = 0
  for i = 1, rounds do
    local out = keep(string.format("<%4s|%q>", bench_words[i % 4 + 1],
                                   bench_qwords[i % 4 + 1]))
    s = s + #out + out:byte(1) * 3 + out:byte(-1)
  end
  return s
end
local escaped_expected = 0
for i = 1, 200 do
  local a = bench_words[i % 4 + 1]
  local q = bench_qwords[i % 4 + 1]
  local out = string.format("<%4s|%q>", a, q)
  escaped_expected = escaped_expected + #out + out:byte(1) * 3 + out:byte(-1)
end
h.eq(h.jit_consistent(escaped_len, "escaped formatted result", 200),
  escaped_expected, "escaped formatted result stays live and correct")

-- IR contract: observing only #out must fully fold the format chain; no
-- buffer ops or putfstr/putquoted calls remain (only CALLN to the length helper).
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
local function op_name(ot)
  local o = ot >> 8
  return irnames:sub(6 * o + 1, 6 * o + 6)
end

local ju = require("jit.util")
jit.flush()
for _ = 1, 40 do bench_len(50) end
local counts = {}
local ntr = 0
for tr = 1, 128 do
  local info = ju.traceinfo(tr)
  if not info then break end
  ntr = ntr + 1
  for ins = 1, info.nins do
    local _, ot = ju.traceir(tr, ins)
    local name = op_name(ot)
    counts[name] = (counts[name] or 0) + 1
  end
end
h.ok(ntr > 0, "bench_len created at least one trace")
for _, name in ipairs({"BUFHDR", "BUFPUT", "BUFSTR", "CALLL "}) do
  h.eq(counts[name] or 0, 0,
    "bench_len trace has no " .. name:match("^%s*(.-)%s*$"))
end
h.assert_traced(function() return bench_len(500) end, "combined format loop")

h.done()
