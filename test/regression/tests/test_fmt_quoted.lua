-- Regression: batched %q escaping in strfmt_putquotedlen() reserves output
-- chunks and emits through a local write pointer. Verify exact quote,
-- backslash, newline and decimal control-byte escapes (including the
-- leading-zero padding rule before a decimal digit), chunk boundaries, long
-- strings, embedded NULs and both the string.format and string.buffer paths,
-- plus JIT parity.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

-- Independent model of the documented %q escaping.
local function quote_model(s)
  local out = {'"'}
  local n = #s
  for i = 1, n do
    local c = s:byte(i)
    local nxt = i < n and s:byte(i + 1) or 0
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

-- Pinned literal escapes include the LuaJIT rule that a newline is emitted as
-- a backslash plus the real newline byte, while other controls use decimal
-- escapes and a control byte before a decimal digit is padded to three digits.
local pinned = {
  {"", '""'},
  {"plain", '"plain"'},
  {"a\tb", '"a\\9b"'},
  {"q\"x", '"q\\"x"'},
  {"line\n", '"line\\\n"'},
  {"\\", '"\\\\"'},
  {"\0", '"\\0"'},
  {"\0" .. "7", '"\\0007"'},
  {"\1" .. "2", '"\\0012"'},
  {"\7x", '"\\7x"'},
  {"\11x", '"\\11x"'},
  {"\31x", '"\\31x"'},
  {"\127x", '"\\127x"'},
  {"\255", '"\255"'},
}
for i = 1, #pinned do
  local s, want = pinned[i][1], pinned[i][2]
  h.eq(string.format("%q", s), want, "pinned %q output #" .. i)
end

-- Every byte alone and with a following decimal digit exercises all escape
-- classes, the high-byte passthrough and the three-digit padding rule.
local bad_single, bad_digit = 0, 0
for c = 0, 255 do
  local s = string.char(c)
  if string.format("%q", s) ~= quote_model(s) then bad_single = bad_single + 1 end
  local sd = s .. "5"
  if string.format("%q", sd) ~= quote_model(sd) then bad_digit = bad_digit + 1 end
end
h.eq(bad_single, 0, "every single byte escapes exactly")
h.eq(bad_digit, 0, "every byte before a digit escapes exactly")
h.eq(string.format("%q", string.char(0, 1, 2, 31, 32, 126, 127, 255)),
  quote_model(string.char(0, 1, 2, 31, 32, 126, 127, 255)),
  "all byte classes in one string")

-- Chunk boundaries at 64 input bytes and long multi-chunk strings: escapes
-- placed before, on and after the boundary must not lose or duplicate bytes.
local boundary_bad = 0
for _, pos in ipairs({0, 1, 62, 63, 64, 65, 127, 128, 129, 255}) do
  for _, esc in ipairs({"\"", "\\", "\n", "\0", "\1", "\9", "\31", "\127", "a"}) do
    local pre = string.rep("x", pos)
    local post = string.rep("y", 70)
    local s = pre .. esc .. post
    if string.format("%q", s) ~= quote_model(s) then
      boundary_bad = boundary_bad + 1
    end
  end
end
h.eq(boundary_bad, 0, "chunk-boundary escapes match the model")

local long = string.rep("abcdefghij\0\"\n\127", 400)  -- > 4000 bytes
h.eq(string.format("%q", long), quote_model(long), "long multi-chunk string")
local long_plain = string.rep("z", 5000)
h.eq(string.format("%q", long_plain), quote_model(long_plain),
  "long plain string")

-- Deterministic mixed binary strings across many lengths.
local seed = 0x12345678
local mixed_bad = 0
for k = 1, 300 do
  local n = (k * 37) % 260
  local t = {}
  for j = 1, n do
    seed = (seed * 1103515245 + 12345) % 2147483648
    t[j] = string.char(math.floor(seed / 65536) % 256)
  end
  local s = table.concat(t)
  if string.format("%q", s) ~= quote_model(s) then mixed_bad = mixed_bad + 1 end
end
h.eq(mixed_bad, 0, "mixed binary strings match the model")

-- The buffer putf path uses the same quoted emitter; a tiny initial buffer
-- forces growth/compaction while quoting multi-chunk payloads.
local buffer = require("string.buffer")
local buf_bad = 0
for _, s in ipairs({
  "", "plain", "a\tb", "q\"x", "line\n", string.char(0, 1, 9, 10, 127, 255),
  string.rep("abc", 500) .. "\1\"\n", long,
}) do
  local b = buffer.new(4)
  b:putf("[%q]", s)
  if b:tostring() ~= "[" .. quote_model(s) .. "]" then buf_bad = buf_bad + 1 end
end
h.eq(buf_bad, 0, "buffer putf matches the quoted model after growth")

-- JIT-compiled loop through IRCALL_lj_strfmt_putquoted must return the model
-- checksum in both interpreter and JIT modes.
local samples = {
  "a\tb", "q\"x", "line\n", "plain", "\0" .. "7", "\127x",
  string.rep("ab\1", 100), string.rep("plain", 200),
}
local function quoted_sum(n)
  local sum = 0
  for i = 1, n do
    local s = samples[i % #samples + 1]
    sum = sum + #string.format("%q", s)
  end
  return sum
end
local want = 0
for i = 1, 400 do
  want = want + #quote_model(samples[i % #samples + 1])
end
h.eq(quoted_sum(400), want, "quoted_sum matches the model checksum")
h.jit_consistent(quoted_sum, "quoted_sum JIT parity", 400)
h.assert_traced(function() return quoted_sum(400) end, "quoted_sum")

h.done()
