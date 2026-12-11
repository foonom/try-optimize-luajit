-- String case/order workloads shared by bench/strops.lua and
-- test/regression/tests/test_strops.lua.
--
-- The string family covers table.concat / plain string.find / string.format,
-- the pattern family covers gsub / gmatch / match, and the string fast-function
-- family covers byte / char / sub / rep. That leaves the three whole-string
-- transformations of src/lib_string.c, which are LuaJIT bytecode builtins
-- recorded through the *same* recorder entry point
-- (src/lj_ffrecord.c, recff_string_op):
--
--   * string.reverse -> IRCALL_lj_buf_putstr_reverse,
--   * string.lower   -> IRCALL_lj_buf_putstr_lower,
--   * string.upper   -> IRCALL_lj_buf_putstr_upper,
--
-- each followed by IR_BUFSTR, i.e. one fresh string allocated inside the
-- trace. They were never timed or trace-checked, although case folding and
-- reversing are what parsing / normalization code spends its string time in.
--
-- Each driver is one flat loop (n * rounds steps, the numeric/math/strfast
-- shape) so it records exactly one root loop trace with no side traces, and
-- reads a word from M.words by a rotating index so the argument is neither
-- constant nor loop-invariant (a constant argument would let the recorder
-- specialize away the per-step call).

local M = {}

-- 8 distinct 10-character words, alternating upper/lower case and starting
-- with an upper-case letter, so the first byte moves under string.lower and
-- the second byte moves under string.upper, while the untouched middle letters
-- keep the workload realistic. The differing first letters also keep the eight
-- cycle positions distinguishable.
M.words = {
  "AbCdEfGhIj",
  "KlMnOpQrSt",
  "UvWxYzAbCd",
  "EfGhIjKlMn",
  "OpQrStUvWx",
  "YzAbCdEfGh",
  "IjKlMnOpQr",
  "StUvWxYzAb",
}

local words = M.words

-- Every driver accumulates `#w + string.byte(w, 1) + string.byte(w, 2)` of the
-- transformed word (spelled out in each loop: a shared helper function would be
-- hot enough to record its own root return trace, and then the trace-count gate
-- could no longer pin one trace per workload). Those three values keep a
-- dropped transformation visible: the words start with an upper-case and
-- continue with a lower-case letter, so lower moves byte 1, upper moves byte 2,
-- and the untouched middle keeps the workload realistic. Reading *two*
-- ordered bytes rather than the first and last one matters: `#w + first + last`
-- is symmetric, so it could not distinguish a reversed word from an untouched
-- one. `i % 8 + 1` walks the word table, which makes every step's argument a
-- runtime string instead of a constant.

-- 1. string.lower: every upper-case letter becomes lower-case, so the result
-- starts with the lower-cased first letter of the word, while the second
-- letter is already lower-case.
function M.lower_sum(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    local w = string.lower(words[i % 8 + 1])
    total = total + #w + string.byte(w, 1) + string.byte(w, 2)
  end
  return total
end

-- 2. string.upper: the mirror image of lower_sum; the second letter becomes
-- upper-case and the first one does not move. The two drivers share the word
-- table, so a lower_sum / upper_sum mix-up in either one changes the checksum.
function M.upper_sum(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    local w = string.upper(words[i % 8 + 1])
    total = total + #w + string.byte(w, 1) + string.byte(w, 2)
  end
  return total
end

-- 3. string.reverse: the result has the same length, but its first two bytes
-- are the source word's last two bytes in reverse order (lower-case then
-- upper-case), so a no-op "reversal" changes the checksum.
function M.reverse_sum(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    local w = string.reverse(words[i % 8 + 1])
    total = total + #w + string.byte(w, 1) + string.byte(w, 2)
  end
  return total
end

return M
