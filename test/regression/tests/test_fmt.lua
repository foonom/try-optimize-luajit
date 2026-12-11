-- Regression: the string.format conversion workloads used by bench/fmt.lua must
-- keep their results against independent models and must produce identical
-- results when JIT compiled and when interpreted.
--
-- The loops live in bench/lib/fmt.lua so this test exercises the benchmark's
-- exact code. Small sizes are used here; the benchmark checksums themselves are
-- pinned by test/regression/tests/test_bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local fmt = dofile(dir .. "/../../../bench/lib/fmt.lua")

-- Models, derived from the documented workload descriptions in
-- bench/lib/fmt.lua and computed with plain integer arithmetic and byte
-- lengths, so they do not just re-run string.format:
--
--   * int: 8 bytes of zero-padded decimal, one colon, two hex fields with
--     hex_digits(i) bytes each, i.e. 10 + 2 * hex_digits(i) per step,
--   * str: six bracket bytes, a field of max(10, #word) bytes, a field of
--     max(12, #word) bytes, and the quoted length of the rotating qword,
--   * char: 1 + 3 formatted bytes plus the first and last byte of the result,
--     i.e. 4 + (65 + i % 26) + (48 + i % 10) per step.
local function hex_digits(v)
  local d = 1
  while v >= 16 do
    v = math.floor(v / 16)
    d = d + 1
  end
  return d
end

-- `%q` emits two quote bytes, one byte per printable character and two bytes
-- per escaped character. The escape set is the LJ_STRFMT_QUOTE rule: 't'
-- becomes `\9`, '\n' becomes a backslash plus a newline, '"' and '\' become
-- two bytes, and other control bytes are decimal escapes.
local function quoted_len(s)
  local total = 2
  for j = 1, #s do
    local b = s:byte(j)
    if b >= 32 and b <= 126 and b ~= 34 and b ~= 92 then
      total = total + 1
    else
      total = total + 2
    end
  end
  return total
end

local function int_model(rounds, n)
  local per_round = 0
  for i = 1, n do
    per_round = per_round + 10 + 2 * hex_digits(i)
  end
  return rounds * per_round
end

local function str_model(rounds, n)
  local per_round = 0
  for i = 1, n do
    local a = fmt.words[i % 4 + 1]
    local b = fmt.words[(i + 1) % 4 + 1]
    local q = fmt.qwords[i % 4 + 1]
    local wa = #a > 10 and #a or 10
    local wb = #b > 12 and #b or 12
    per_round = per_round + 6 + wa + wb + quoted_len(q)
  end
  return rounds * per_round
end

local function char_model(rounds, n)
  local per_round = 0
  for i = 1, n do
    per_round = per_round + 4 + (65 + i % 26) + (48 + i % 10)
  end
  return rounds * per_round
end

-- Pin the model helpers and the exposed argument tables, so a rewritten
-- workload cannot silently make the model agree with something else.
h.eq(#fmt.words, 4, "the format workload has four rotating words")
h.eq(#fmt.qwords, 4, "the format workload has four rotating quoted words")
h.eq(fmt.words[1], "a", "words[1] is shorter than both field widths")
h.eq(fmt.words[2], "abcdefghijkl", "words[2] is exactly the left-aligned width")
h.eq(fmt.words[3], "xy", "words[3] is shorter than both field widths")
h.eq(fmt.words[4], "0123456789abc", "words[4] is longer than both field widths")
h.eq(fmt.qwords[1], "a\tb", "qwords[1] holds a tab")
h.eq(fmt.qwords[2], "q\"x", "qwords[2] holds an embedded double quote")
h.eq(fmt.qwords[3], "line\n", "qwords[3] holds a newline")
h.eq(fmt.qwords[4], "plain", "qwords[4] needs no escaping")

h.eq(hex_digits(1), 1, "hex_digits(1) is 1")
h.eq(hex_digits(15), 1, "hex_digits(15) is 1")
h.eq(hex_digits(16), 2, "hex_digits(16) is 2")
h.eq(hex_digits(255), 2, "hex_digits(255) is 2")
h.eq(hex_digits(256), 3, "hex_digits(256) is 3")

-- The `%q` escape model must agree with the actual format output, not with an
-- assumption about it. These pin the four escapes the workload uses, including
-- the LuaJIT quirk that a tab is `\9` and a newline is a backslash followed by
-- a real newline.
h.eq(quoted_len("a\tb"), 6, "quoted_len counts the tab escape")
h.eq(quoted_len("q\"x"), 6, "quoted_len counts the quote escape")
h.eq(quoted_len("line\n"), 8, "quoted_len counts the newline escape")
h.eq(quoted_len("plain"), 7, "quoted_len counts an unescaped string")
h.eq(string.format("%q", "a\tb"), '"a\\9b"', "%q escapes a tab as \\9")
h.eq(string.format("%q", "q\"x"), '"q\\"x"', "%q escapes an embedded quote")
h.eq(string.format("%q", "line\n"), '"line\\\n"', "%q emits a backslash plus the newline")
h.eq(string.format("%q", "plain"), '"plain"', "%q only adds the surrounding quotes")

-- Pinned format outputs: exactly the conversions the workloads rely on. These
-- also pin the uppercase/sign-free hex behaviour and the right alignment of
-- `%3c` and `%-12s`.
h.eq(string.format("%08d", 42), "00000042", "%08d zero-pads to eight bytes")
h.eq(string.format("%08d", 123456789), "123456789", "%08d does not truncate")
h.eq(string.format("%x", 255), "ff", "%x formats lowercase hex")
h.eq(string.format("%X", 171), "AB", "%X formats uppercase hex")
h.eq(string.format("%3c|", 65), "  A|", "%3c right-aligns the character")
h.eq(string.format("%c|", 65), "A|", "%c emits the bare character")
h.eq(string.format("[%10s]", "a"), "[         a]", "%10s right-aligns")
h.eq(string.format("[%-12s]", "xy"), "[xy          ]", "%-12s left-aligns")
h.eq(string.format("[%10s]", "0123456789abc"), "[0123456789abc]",
  "%10s prints a longer string in full")

-- Pinned small values, including the zero-round and zero-step edges and the
-- point where the hex field grows a digit.
h.eq(fmt.int_sum(0, 5), 0, "int_sum with no rounds is 0")
h.eq(fmt.int_sum(5, 0), 0, "int_sum with no steps is 0")
h.eq(fmt.int_sum(1, 1), 12, "int_sum of one step is 12")
h.eq(fmt.int_sum(1, 15), 180, "int_sum of 1..15 is 180")
h.eq(fmt.int_sum(1, 16), 194, "int_sum of 1..16 adds the second hex digit")
h.eq(fmt.int_sum(2, 15), 360, "int_sum of two rounds doubles one round")
-- The hex fields are not decorative: a decimal-only model would add 12 for
-- i = 16 instead of 14 (the hex field grows from one to two digits).
h.ok(fmt.int_sum(1, 16) ~= 180 + 12, "int_sum counts both hex fields")
-- Uppercase hex is not decorative either: it has the same length as lowercase,
-- so pin its byte values directly.
h.eq(string.format("%X", 171), "AB", "uppercase hex really emits A and B")

h.eq(fmt.str_sum(0, 5), 0, "str_sum with no rounds is 0")
h.eq(fmt.str_sum(5, 0), 0, "str_sum with no steps is 0")
h.eq(fmt.str_sum(1, 1), 36, "str_sum of one step is 36")
h.eq(fmt.str_sum(1, 4), str_model(1, 4), "str_sum of one full word cycle")
h.eq(fmt.str_sum(2, 2), str_model(2, 2), "str_sum of two rounds over two steps")
-- The longer-than-width word is not decorative: if `%10s` truncated it the
-- checksum would drop by 3 per visit.
h.ok(fmt.str_sum(1, 4) ~= str_model(1, 4) - 3, "str_sum never truncates a long word")

h.eq(fmt.char_sum(0, 5), 0, "char_sum with no rounds is 0")
h.eq(fmt.char_sum(5, 0), 0, "char_sum with no steps is 0")
h.eq(fmt.char_sum(1, 1), 119, "char_sum of one step is 119")
h.eq(fmt.char_sum(1, 10), 1270, "char_sum of the first ten steps is 1270")
h.eq(fmt.char_sum(1, 26), 3478, "char_sum of one alphabet cycle is 3478")
-- The width-3 field is not decorative: a plain `%c%c` would add 2 + bytes
-- instead of 4 + bytes per step.
h.ok(fmt.char_sum(1, 1) ~= 117, "char_sum includes the %3c padding byte")

-- Cross-check whole grids against the models rather than another copy of the
-- workload loops.
local int_bad, str_bad, char_bad = 0, 0, 0
for rounds = 0, 3 do
  for n = 0, 40 do
    if fmt.int_sum(rounds, n) ~= int_model(rounds, n) then
      int_bad = int_bad + 1
    end
    if fmt.str_sum(rounds, n) ~= str_model(rounds, n) then
      str_bad = str_bad + 1
    end
    if fmt.char_sum(rounds, n) ~= char_model(rounds, n) then
      char_bad = char_bad + 1
    end
  end
end
h.eq(int_bad, 0, "int_sum matches its model on a 0..3 x 0..40 grid")
h.eq(str_bad, 0, "str_sum matches its model on a 0..3 x 0..40 grid")
h.eq(char_bad, 0, "char_sum matches its model on a 0..3 x 0..40 grid")

-- The checksum must really depend on the rotating arguments: editing an
-- exposed word changes the result, which a fixed-width or literal-formatting
-- rewrite would not notice.
local saved = fmt.words[1]
fmt.words[1] = "abcdefghijklmnop"
local mutated = fmt.str_sum(1, 4)
fmt.words[1] = saved
h.ok(mutated ~= fmt.str_sum(1, 4), "str_sum reads the exposed word table")
h.eq(fmt.str_sum(1, 4), str_model(1, 4), "str_sum is unchanged after the word is restored")

-- JIT/interpreter parity at sizes large enough to be fully traced.
h.eq(h.jit_consistent(fmt.int_sum, "int_sum", 5, 2000), int_model(5, 2000),
  "int_sum 5 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(fmt.str_sum, "str_sum", 5, 2000), str_model(5, 2000),
  "str_sum 5 x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(fmt.char_sum, "char_sum", 5, 2000), char_model(5, 2000),
  "char_sum 5 x 2000: JIT result matches the interpreter")

-- Every loop must actually be compiled; otherwise the parity checks above only
-- exercised the interpreter.
h.assert_traced(function() return fmt.int_sum(5, 2000) end, "int_sum")
h.assert_traced(function() return fmt.str_sum(5, 2000) end, "str_sum")
h.assert_traced(function() return fmt.char_sum(5, 2000) end, "char_sum")

-- Dispatch assertions: the checksums alone cannot prove the three drivers still
-- call string.format with the documented specifiers. Wrapping it must keep the
-- results, must observe exactly one call per loop step, and must see the live
-- arguments (not a constant). The wrapper is removed again before every
-- assertion, so a failure cannot break the TAP helper's own use of
-- string.format.
local real_format = string.format
local calls, last_fmt, last_a, last_b, last_c = 0

-- Runs one workload with a string.format wrapper installed and restores the
-- original before returning.
local function with_format_wrapper(fn, ...)
  calls, last_fmt, last_a, last_b, last_c = 0
  string.format = function(f, a, b, c)
    calls = calls + 1
    last_fmt, last_a, last_b, last_c = f, a, b, c
    return real_format(f, a, b, c)
  end
  local ok, err = pcall(fn, ...)
  string.format = real_format
  return ok, err
end

local wrapped_int
local ok_int, err_int = with_format_wrapper(function() wrapped_int = fmt.int_sum(1, 3) end)
h.ok(ok_int, "int_sum still runs with a wrapped string.format: " .. tostring(err_int))
h.eq(wrapped_int, int_model(1, 3), "int_sum of three steps is unchanged when wrapped")
h.eq(calls, 3, "int_sum calls string.format once per loop step")
h.eq(last_fmt, "%08d:%x:%X", "int_sum formats with the documented specifier string")
h.eq(last_a, 3, "int_sum passes the live integer to %08d")
h.eq(last_b, 3, "int_sum passes the live integer to %x")
h.eq(last_c, 3, "int_sum passes the live integer to %X")

local wrapped_str
local ok_str, err_str = with_format_wrapper(function() wrapped_str = fmt.str_sum(1, 3) end)
h.ok(ok_str, "str_sum still runs with a wrapped string.format: " .. tostring(err_str))
h.eq(wrapped_str, str_model(1, 3), "str_sum of three steps is unchanged when wrapped")
h.eq(calls, 3, "str_sum calls string.format once per loop step")
h.eq(last_fmt, "[%10s][%-12s][%q]", "str_sum formats with the documented specifier string")
h.eq(last_a, fmt.words[4], "str_sum passes words[i % 4 + 1] to %10s")
h.eq(last_b, fmt.words[1], "str_sum passes words[(i + 1) % 4 + 1] to %-12s")
h.eq(last_c, fmt.qwords[4], "str_sum passes qwords[i % 4 + 1] to %q")

local wrapped_char
local ok_char, err_char = with_format_wrapper(function() wrapped_char = fmt.char_sum(1, 3) end)
h.ok(ok_char, "char_sum still runs with a wrapped string.format: " .. tostring(err_char))
h.eq(wrapped_char, char_model(1, 3), "char_sum of three steps is unchanged when wrapped")
h.eq(calls, 3, "char_sum calls string.format once per loop step")
h.eq(last_fmt, "%c%3c", "char_sum formats with the documented specifier string")
h.eq(last_a, 65 + 3 % 26, "char_sum passes 65 + i % 26 to %c")
h.eq(last_b, 48 + 3 % 10, "char_sum passes 48 + i % 10 to %3c")

-- char_sum must use the formatted bytes, not just its length: a replacement
-- format that emits a different character changes the checksum.
local swapped_char
string.format = function(f, a, b)
  if f == "%c%3c" then return "Z" end
  return real_format(f, a, b)
end
local ok_swap = pcall(function() swapped_char = fmt.char_sum(1, 1) end)
string.format = real_format
h.ok(ok_swap, "char_sum runs against a replacement formatter")
h.ok(swapped_char ~= fmt.char_sum(1, 1), "char_sum reads the bytes string.format produced")

-- The original is back in place.
h.eq(fmt.int_sum(1, 1), 12, "int_sum is unchanged after the wrappers are removed")
h.eq(fmt.str_sum(1, 1), 36, "str_sum is unchanged after the wrappers are removed")
h.eq(fmt.char_sum(1, 1), 119, "char_sum is unchanged after the wrappers are removed")

h.done()
