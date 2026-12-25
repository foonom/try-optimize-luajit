-- Regression: runtime string.format literal scanning, the flagless
-- %d/%s/%q fast path in lj_strfmt_parse()/lj_strfmt_putarg(), and the lean
-- conversion fast paths in lj_strfmt_putfxint(), strfmt_putfstrlen() and
-- lj_strfmt_putfchar(). Flags, width, precision, signs, errors, embedded NULs,
-- long literals and buffer:putf must keep their exact semantics.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local format = string.format
local pcall = pcall

-- Force the C string.format path (construction of the format state and
-- lj_strfmt_parse/lj_strfmt_putarg calls) instead of a JIT-specialized trace.
local function rf(fmt, ...)
  local ok, out = pcall(format, fmt, ...)
  if not ok then return nil, out end
  return out
end

-- Literal runs, %% escapes, embedded NULs, long literals and format errors.
h.eq(rf("plain literal"), "plain literal", "plain literal")
h.eq(rf(""), "", "empty format")
h.eq(rf("%%"), "%", "only an escaped percent")
h.eq(rf("a%%b%%c"), "a%b%c", "several escaped percents")
h.eq(rf("left%%%dright", 7), "left%7right", "escaped percent before %d")
h.eq(rf("x%%y%+08d", 42), "x%y+0000042",
  "flags after a literal and an escaped percent")
h.eq(rf("%%d"), "%d", "escaped percent followed by literal d")
h.eq(rf("a\0b%d", 7), "a\0b7", "embedded NUL in a literal run")
local longlit = string.rep("L", 20) .. "%%" .. string.rep("R", 17) .. "%d"
h.eq(rf(longlit, 9), string.rep("L", 20) .. "%" .. string.rep("R", 17) .. "9",
  "long literal run uses the generic literal writer")

local bad, err = rf("%z")
h.eq(bad, nil, "invalid conversion still errors")
h.ok(type(err) == "string" and err:find("invalid option", 1, true) ~= nil,
  "invalid conversion keeps the invalid-option message")
bad, err = rf("%d")
h.eq(bad, nil, "missing format argument still errors")
h.ok(type(err) == "string", "missing format argument has an error message")
bad, err = rf("%")
h.eq(bad, nil, "trailing percent still errors")
h.ok(type(err) == "string", "trailing percent has an error message")

-- Flagless conversions take the lean path; flags/width/precision still fall
-- back to the general parser and keep every formatting rule.
h.eq(rf("%d", 42), "42", "flagless %d")
h.eq(rf("%i", -42), "-42", "flagless %i")
h.eq(rf("%s", "abc"), "abc", "flagless %s")
h.eq(rf("%s", "%d"), "%d", "flagless %s does not reparse its argument")
h.eq(rf("%q", "plain"), '"plain"', "flagless %q")
h.eq(rf("%q", "a\tb"), '"a\\9b"', "flagless %q tab escape")
h.eq(rf("%q", 'q"x'), '"q\\"x"', "flagless %q quote escape")
h.eq(rf("%q", "line\n"), '"line\\\n"', "flagless %q newline escape")
h.eq(rf("%10q", "x"), '"x"', "%q ignores width like the generic path")
h.eq(rf("%-q", "x"), '"x"', "%q ignores flags like the generic path")
h.eq(rf("%+.2q", "x"), '"x"', "%q ignores precision like the generic path")
h.eq(rf("%d:%s:%q", 12, "xy", "a\tb"), '12:xy:"a\\9b"',
  "mixed flagless conversions in one format")

h.eq(rf("%+08d", 42), "+0000042", "plus and zero flags are preserved")
h.eq(rf("%+08d", -42), "-0000042", "negative plus/zero format is preserved")
h.eq(rf("%.5d", 42), "00042", "precision is preserved")
h.eq(rf("%.0d", 0), "", "zero precision suppressing zero is preserved")
h.eq(rf("%#08x", 255), "0x0000ff", "alt hex prefix/width are preserved")
h.eq(rf("%#08X", 255), "0X0000FF", "alt uppercase prefix is preserved")
h.eq(rf("%10.3s", "abcdef"), "       abc", "width and precision on %s")
h.eq(rf("%-10.3s", "abcdef"), "abc       ", "left width and precision on %s")
h.eq(rf("%010s", "ab"), "        ab", "zero flag on %s still pads spaces")

-- Lean plain hex path, including 64-bit cdata and negative sign extension.
local ffi = require("ffi")
local u64max = ffi.new("uint64_t", 0xffffffffffffffffULL)
local i64min = ffi.new("int64_t", -0x8000000000000000LL)
local i64max = ffi.new("int64_t", 0x7fffffffffffffffLL)
h.eq(rf("%x", 0), "0", "plain %x zero")
h.eq(rf("%x", 255), "ff", "plain %x two digits")
h.eq(rf("%X", 171), "AB", "plain %X two digits")
h.eq(rf("%x", 0x12345678), "12345678", "plain %x 32-bit value")
h.eq(rf("%x", -1), "ffffffffffffffff", "plain %x negative integer")
h.eq(rf("%x", u64max), "ffffffffffffffff", "plain %x uint64 max")
h.eq(rf("%X", u64max), "FFFFFFFFFFFFFFFF", "plain %X uint64 max")
h.eq(rf("%x", ffi.new("uint64_t", 0x123456789abcdef0ULL)),
  "123456789abcdef0", "plain %x 64-bit split")
h.eq(rf("%X", ffi.new("uint64_t", 0x123456789abcdef0ULL)),
  "123456789ABCDEF0", "plain %X 64-bit split")

-- Lean decimal width/zero path, including sign placement and 64-bit cdata.
h.eq(rf("%08d", 0), "00000000", "%08d zero")
h.eq(rf("%08d", -1), "-0000001", "%08d negative sign before zeros")
h.eq(rf("%08d", -2147483648), "-2147483648", "%08d full-width negative")
h.eq(rf("%08d", 123456789), "123456789", "%08d does not truncate")
h.eq(rf("%8d", 42), "      42", "%8d space padding")
h.eq(rf("%8d", -42), "     -42", "%8d negative space padding")
h.eq(rf("%d", i64min), "-9223372036854775808", "%d int64 min")
h.eq(rf("%d", i64max), "9223372036854775807", "%d int64 max")
h.eq(rf("%20d", i64max), " 9223372036854775807", "%20d int64 max")
h.eq(rf("%020d", 42), "00000000000000000042", "%020d zero fill")

-- Short string copy, padding fill and precision boundary around 16 bytes.
h.eq(rf("%10s", "a"), "         a", "%10s right alignment")
h.eq(rf("%-12s", "xy"), "xy          ", "%-12s left alignment")
h.eq(rf("%.3s", "abcdef"), "abc", "%.3s truncation")
h.eq(rf("%10s", "abcdefghijkl"), "abcdefghijkl", "%10s longer string")
h.eq(rf("%-10s", "abcdefghijkl"), "abcdefghijkl", "%-10s longer string")
for _, n in ipairs({1, 2, 3, 4, 7, 8, 9, 15, 16, 17, 63, 64, 65}) do
  local s = string.rep("x", n)
  h.eq(rf("%10s", s), n >= 10 and s or (string.rep(" ", 10 - n) .. s),
    "width/string length boundary " .. n)
  h.eq(rf("%-12s", s), n >= 12 and s or (s .. string.rep(" ", 12 - n)),
    "left width/string length boundary " .. n)
end

-- Char padding path.
h.eq(rf("%c", 65), "A", "plain %c")
h.eq(rf("%3c", 65), "  A", "%3c right alignment")
h.eq(rf("%-3c", 65), "A  ", "%-3c left alignment")
h.eq(rf("%5c", 255), string.rep(" ", 4) .. string.char(255),
  "%5c pads a high byte")
h.eq(rf("%-5c", 65), "A    ", "%-5c left pads")

-- The safe-run quote scanner must not lose or duplicate escapes, including
-- around the 64-byte chunk boundary.
local function quote_model(s)
  local out = {'"'}
  for i = 1, #s do
    local c = s:byte(i)
    local nxt = i < #s and s:byte(i + 1) or 0
    if c == 34 or c == 92 or c == 10 then
      out[#out + 1] = "\\" .. string.char(c)
    elseif c < 32 or c == 127 then
      local esc
      if c >= 100 then
        esc = string.char(48 + math.floor(c / 100)) ..
              string.char(48 + math.floor(c / 10) % 10) ..
              string.char(48 + c % 10)
      elseif nxt >= 48 and nxt <= 57 then
        esc = string.char(48 + math.floor(c / 100)) ..
              string.char(48 + math.floor(c / 10) % 10) ..
              string.char(48 + c % 10)
      elseif c >= 10 then
        esc = string.char(48 + math.floor(c / 10)) .. string.char(48 + c % 10)
      else
        esc = string.char(48 + c)
      end
      out[#out + 1] = "\\" .. esc
    else
      out[#out + 1] = string.char(c)
    end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end
for _, pos in ipairs({0, 1, 2, 7, 8, 31, 62, 63, 64, 65, 127, 128}) do
  for _, esc in ipairs({"", '"', "\\", "\n", "\0", "\1", "\9", "\31", "\127"}) do
    local s = string.rep("a", pos) .. esc .. string.rep("b", 70)
    h.eq(rf("%q", s), quote_model(s), "quote run at position " .. pos)
  end
end

-- buffer:putf shares lj_strfmt_putarg and its literal fast path.
local buffer = require("string.buffer")
local function bputf(fmt, ...)
  local b = buffer.new()
  b:putf(fmt, ...)
  return b:tostring()
end
h.eq(bputf("pre%%%d-%s-%q-post", 12, "xy", "a\tb"),
  'pre%12-xy-"a\\9b"-post', "buffer putf literal/fast conversions")
h.eq(bputf(string.rep("A", 20) .. "%d:" .. string.rep("B", 17) .. "%s",
  7, "xy"), string.rep("A", 20) .. "7:" .. string.rep("B", 17) .. "xy",
  "buffer putf long literal run")
h.eq(bputf("[%10s][%-12s][%q]", "a", "xy", "plain"),
  '[         a][xy          ]["plain"]', "buffer putf formatted fields")

-- JIT and interpreter must agree on the conversion fast paths, and the loop
-- must really compile.
local function fmt_loop(n)
  local acc = 0
  local long = string.rep("z", 17)
  local words = {"a", "abcdefghijkl", "xy", long}
  for i = 1, n do
    local s = format("%08d|%x|%X|%10s|%-12s|%q|%3c|%.3s",
      i, i * 65537, i * 257, words[i % 4 + 1], words[(i + 1) % 4 + 1],
      i % 3 == 0 and "a\tb" or "plain", 65 + i % 26, "abcdef")
    acc = acc + #s + s:byte(1) + s:byte(-1)
  end
  return acc
end
local want = fmt_loop(500)
h.eq(h.jit_consistent(fmt_loop, "fmt parse/convert loop", 500), want,
  "runtime format parse/convert loop: JIT result matches interpreter")
h.assert_traced(function() return fmt_loop(500) end,
  "fmt parse/convert loop")

h.done()
