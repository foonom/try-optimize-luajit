-- string.format conversion workloads shared by bench/fmt.lua and
-- test/regression/tests/test_fmt.lua.
--
-- The string family times `%d`/`%s`/`%.2f` and the conversion family times
-- tostring/tonumber, but `string.format`'s recorder (recff_format in
-- src/lj_ffrecord.c) has a shortcut for exactly two specifiers: plain `%d`
-- lowers to IR_TOSTR + IR_BUFPUT and plain `%s` to a bare IR_BUFPUT. Every
-- other integer, string and character conversion goes through a runtime
-- call that nothing in the suite timed:
--
--   int_sum   `%08d` and `%x`/`%X` — the zero-padded and hexadecimal integer
--             conversions lower to IR_CONV + IRCALL_lj_strfmt_putfxint, not
--             to the plain `%d` TOSTR shortcut
--   str_sum   `%10s` and `%-12s` — field-width/left-align string conversions
--             lower to IRCALL_lj_strfmt_putfstr, and `%q` lowers to
--             IRCALL_lj_strfmt_putquoted (a plain `%s` emits no call at all)
--   char_sum  `%c` (the TOSTR CHAR shortcut) followed by `%3c`, the
--             field-width character conversion that lowers to
--             IRCALL_lj_strfmt_putfchar
--
-- Each driver is a flat loop, and each returns a value the regression test can
-- model with plain integer arithmetic and byte lengths, so the models do not
-- just re-run string.format.

local M = {}

-- Rotating format arguments. `words` deliberately mixes strings shorter than
-- the field width (so `%10s`/`%-12s` have to pad) with strings longer than it
-- (so the whole string is printed). `qwords` holds the four escape kinds `%q`
-- has to quote: a tab (`\9`), an embedded double quote (`\"`), a newline
-- (backslash + newline) and a string that needs no escape at all.
local words = { "a", "abcdefghijkl", "xy", "0123456789abc" }
local qwords = { "a\tb", "q\"x", "line\n", "plain" }
M.words = words
M.qwords = qwords

-- Formats the same integer as zero-padded decimal, lowercase hex and uppercase
-- hex, so one step covers both putfxint specifier classes. The decimal field
-- is always 8 bytes for the sizes used here; each hex field is the number of
-- hex digits of i.
function M.int_sum(rounds, n)
  local s = 0
  for _ = 1, rounds do
    for i = 1, n do
      s = s + #string.format("%08d:%x:%X", i, i, i)
    end
  end
  return s
end

-- Two field-width string conversions and one quoted string per step. The
-- arguments rotate through `words`/`qwords`, so the result depends on the
-- actual contents: a right-aligned field pads to 10 bytes but prints a longer
-- word in full, a left-aligned field pads to 12, and `%q` emits 2 quote bytes
-- plus one byte per printable character and two per escaped character.
function M.str_sum(rounds, n)
  local s = 0
  for _ = 1, rounds do
    for i = 1, n do
      s = s + #string.format("[%10s][%-12s][%q]",
        words[i % 4 + 1], words[(i + 1) % 4 + 1], qwords[i % 4 + 1])
    end
  end
  return s
end

-- One plain `%c` and one three-wide `%3c` per step. The accumulated value is
-- the formatted length (1 + 3) plus the first and last byte of the result, so
-- it pins the actual characters: the first byte is the `%c` character and the
-- right-aligned `%3c` character ends up last.
function M.char_sum(rounds, n)
  local s = 0
  for _ = 1, rounds do
    for i = 1, n do
      local out = string.format("%c%3c", 65 + i % 26, 48 + i % 10)
      s = s + #out + string.byte(out, 1) + string.byte(out, -1)
    end
  end
  return s
end

return M
