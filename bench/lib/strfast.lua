-- String fast-function workloads shared by bench/strfast.lua and
-- test/regression/tests/test_strfast.lua.
--
-- The string family only covers table.concat / string.find / string.format and
-- the pattern family only gsub / gmatch / match, so the recorder's string
-- fast functions (src/lj_ffrecord.c, "String library fast functions") had no
-- timed workload: they are the part that replaces a library call with IR
-- instead of a plain C call:
--
--   * string.byte -> IR_STRREF + IR_XLOAD of a single byte (the one-character
--     case of recff_string_range),
--   * string.char -> one direct fixed-length intern helper call for 2..4
--     arguments (IR_TOSTR plus IR_BUFPUT / IR_BUFSTR otherwise),
--   * string.sub  -> IR_SNEW over the string's bytes (recff_string_range's
--     string path),
--   * string.rep  -> IRCALL_lj_buf_putstr_rep plus IR_BUFSTR.
--
-- Every driver accumulates exact integers well below 2^53, so the checksums
-- are comparable across runs and builds and the regression test can model them
-- with plain arithmetic.

local M = {}

-- 1. string.byte: read every byte of "abcde" repeated n times, rounds times.
-- "abcde" sums to 97 + 98 + 99 + 100 + 101 = 495, so the result is
-- 495 * n * rounds. Each read takes recff_string_range's one-character path,
-- i.e. one IR_STRREF + one IR_XLOAD per byte.
function M.byte_sum(rounds, n)
  local s = string.rep("abcde", n)
  local len = #s
  local b = 0
  for _ = 1, rounds do
    for i = 1, len do
      b = b + string.byte(s, i)
    end
  end
  return b
end

-- 2. string.char: build a four-byte string per step and add the length plus
-- all four bytes, so every recff_string_char argument is live:
--   byte 1 = 65 + i % 26, byte 2 = 97 + (7 * i) % 26,
--   byte 3 = 48 + i % 10, byte 4 = 10.
-- One step therefore adds 4 + 65 + 97 + 48 + 10 = 224 plus i % 26 +
-- (7 * i) % 26 + i % 10, summed over n * rounds steps.
function M.char_sum(rounds, n)
  local b = 0
  for i = 1, n * rounds do
    local s = string.char(65 + i % 26, 97 + (i * 7) % 26, 48 + i % 10, 10)
    b = b + #s + string.byte(s, 1) + string.byte(s, 2) +
      string.byte(s, 3) + string.byte(s, 4)
  end
  return b
end

-- 3. string.sub: cut a five-byte window out of "abcde" repeated n times, once
-- per byte of the string, rounds times. The last four starts are truncated, so
-- the window lengths of one round add up to 5 * (L - 4) + (4 + 3 + 2 + 1) =
-- 5 * L - 10 with L = 5 * n, and those first bytes are all bytes of the
-- pattern, i.e. 495 * n. One round is therefore 5 * (5 * n - 4) + 10 + 495 * n
-- = 520 * n - 10 and the result is rounds * (520 * n - 10).
--
-- The slice is used as a table key so it has to be a real string: with only
-- its length observed the optimizer folds the whole IR_SNEW away (it becomes
-- length arithmetic plus a load from the source string), so the fast
-- function's allocation path would never run. The table is discarded after
-- each round.
function M.sub_sum(rounds, n)
  local s = string.rep("abcde", n)
  local len = #s
  local b = 0
  for _ = 1, rounds do
    local seen = {}
    for i = 1, len do
      local t = string.sub(s, i, i + 4)
      seen[t] = true
      b = b + #t + string.byte(t, 1)
    end
  end
  return b
end

-- 4. string.rep: build "ab" repeated 1..16 times in a 16-step cycle, so the
-- repeat count is dynamic and cannot be folded away. One cycle contributes
-- 2 * (1 + 2 + ... + 16) = 272 bytes, so for n * rounds a multiple of 16 the
-- result is 272 * (n * rounds / 16) = 17 * n * rounds.
function M.rep_sum(rounds, n)
  local b = 0
  for i = 1, n * rounds do
    b = b + #string.rep("ab", i % 16 + 1)
  end
  return b
end

-- 5. string.byte multi-result: read a four-byte window per start and add all
-- four results. byte_sum above only ever asks for one byte, i.e. the
-- one-character fast path of recff_string_range; a window with end > start
-- takes the multi-result path instead (rd->nres = 4, one IR_STRREF +
-- IR_XLOAD per byte, plus the IR_SUBOV result-count guard).
--
-- The loop stops at len - 3, so every call returns exactly four values and no
-- truncation branch is mixed in (the sub driver already covers the tail
-- clamp). Each pattern byte is covered by four windows except within three
-- bytes of either end; the test recomputes the exact sum from the pattern.
function M.bytes_sum(rounds, n)
  local s = string.rep("abcde", n)
  local len = #s
  local b = 0
  for _ = 1, rounds do
    for i = 1, len - 3 do
      local b1, b2, b3, b4 = string.byte(s, i, i + 3)
      b = b + b1 + b2 + b3 + b4
    end
  end
  return b
end

-- 6. Negative-index string.byte: read every byte once, counting back from the
-- end (-1 is the last byte, -len the first). recff_string_start turns a
-- negative index into len + index and guards that it lands inside the string,
-- then the single result comes out of the multi-result path with a one-byte
-- length. No other driver passes a negative index, so without this one a
-- broken bounds guard would only show up as a wrong interpreter answer.
--
-- Every byte is read exactly once per round, so the total is the same closed
-- form as byte_sum: 495 * n * rounds.
function M.byte_neg_sum(rounds, n)
  local s = string.rep("abcde", n)
  local len = #s
  local b = 0
  for _ = 1, rounds do
    for i = 1, len do
      b = b + string.byte(s, -i)
    end
  end
  return b
end

-- 7. string.rep with a separator: the third argument takes the second
-- recff_string_rep path, which builds a two-copy seed ("ab-ab") through a
-- second buffer, replaces the separator-carrying string and then repeats the
-- seed rep - 1 more times. A k-repeat of "ab" with "-" is 3k - 1 bytes, so one
-- 16-step cycle is 3 * (1 + ... + 16) - 16 = 392 bytes and the result is
-- 392 * (n * rounds / 16) for multiples of 16.
--
-- The 16-step cycle includes rep = 1, so both sides of the recorder branch are
-- compiled in the same run: one trace repeats "ab" directly (the rep = 1,
-- no-seed path) and the other builds the "-ab" seed and repeats it rep - 1
-- times. Which one becomes the root trace depends on the iteration the
-- hot-loop counter starts on, so the gate pins the per-file totals rather than
-- that assignment.
function M.rep_sep_sum(rounds, n)
  local b = 0
  for i = 1, n * rounds do
    b = b + #string.rep("ab", i % 16 + 1, "-")
  end
  return b
end

return M
