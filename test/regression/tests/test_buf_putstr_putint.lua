-- Regression: short string copies in lj_buf_putstr() and the inline integer
-- writer in lj_strfmt_putint().
--
-- lj_buf_putstr() now copies strings up to 16 bytes with overlapping loads and
-- stores (8/4/2/1-byte cases) without a memcpy call, while longer strings and
-- grow/compact/COW transitions still take the slow path. lj_strfmt_putint()
-- now writes in capacity directly through the shared digit writer and only
-- calls the cold grow helper when fewer than STRFMT_MAXBUF_INT bytes remain.
--
-- These checks pin the exact bytes across all copy-width boundaries (including
-- empty strings, embedded NUL/0xff bytes and buffer growth), verify integer
-- spellings around every digit boundary and int32 extreme, and check that the
-- JIT and interpreter agree on the same loops.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local buffer = require("string.buffer")

local function payload(len, seed)
  local t = {}
  for i = 1, len do
    t[i] = string.char((i * 131 + seed * 17) % 256)
  end
  return table.concat(t)
end

-- 1. Direct buffer puts across the inline copy boundaries and the slow path.
-- Reset and fill with a short string many times so the SBuf crosses its
-- capacity (grow), and also starts from COW after set() to cover compaction
-- and ownership transitions.
do
  local b = buffer.new(8)
  for len = 0, 40 do
    local s = payload(len, len + 1)
    b:reset()
    b:put(s)
    h.eq(b:tostring(), s, "put len " .. len)
    b:reset()
    for k = 1, 7 do
      b:put(s)
    end
    local want = string.rep(s, 7)
    h.eq(b:tostring(), want, "repeated put len " .. len)
  end
  for _, len in ipairs({0, 1, 2, 3, 4, 7, 8, 9, 15, 16, 17, 32}) do
    local s = payload(len, 71)
    b:set(payload(37, 9))
    b:put(s)
    h.eq(b:tostring(), payload(37, 9) .. s, "COW put len " .. len)
  end
end

-- 2. Constant literal runs in string.format take the same short-copy path
-- (e.g. "][" is a two-byte constant string), and padded/quoted fields must
-- still produce byte-identical output after the copy fast path.
do
  local words = { "", "a", "ab", "abc", "abcdefgh", "abcdefghijkl",
                  "0123456789abcde", "0123456789abcdef" }
  local qwords = { "plain", "a\tb", "q\"x", "line\n", "\0\255" }
  for i = 1, #words do
    local w = words[i]
    local q = qwords[(i - 1) % #qwords + 1]
    local got = string.format("[%s][%10s][%-12s][%q]", w, w, w, q)
    local want = "[" .. w .. "][" ..
      (w:len() >= 10 and w or string.rep(" ", 10 - #w) .. w) .. "][" ..
      (w:len() >= 12 and w or w .. string.rep(" ", 12 - #w)) .. "][" ..
      ("%q"):format(q) .. "]"
    h.eq(got, want, "format fields " .. i)
  end
  local function format_loop(rounds)
    local acc = 0
    for _ = 1, rounds do
      for i = 1, #words do
        acc = acc + #string.format("[%10s][%-12s][%q]",
          words[i], words[(i % #words) + 1],
          qwords[(i - 1) % #qwords + 1])
      end
    end
    return acc
  end
  local model = 0
  for _ = 1, 30 do
    for i = 1, #words do
      model = model + #string.format("[%10s][%-12s][%q]",
        words[i], words[(i % #words) + 1],
        qwords[(i - 1) % #qwords + 1])
    end
  end
  h.eq(format_loop(30), model, "hot format loop checksum")
  h.jit_consistent(format_loop, "format_loop", 30)
  if jit.status() then
    h.assert_traced(function() return format_loop(30) end, "format_loop")
  end
end

-- 3. Integer writes through lj_strfmt_putint(): buffer:put(int), plain %d
-- and number concatenation. Repeated writes cross capacity boundaries, and
-- the slow grow path must keep every byte/terminator intact.
local function ref_i32(v)
  if v == 0 then return "0" end
  local neg = v < 0
  local u = neg and -v or v
  local d = {}
  while u > 0 do
    local q = math.floor(u / 10)
    d[#d + 1] = string.char(48 + (u - q * 10))
    u = q
  end
  local out = {}
  for i = #d, 1, -1 do out[#out + 1] = d[i] end
  return (neg and "-" or "") .. table.concat(out)
end

do
  local cases = { 0, 1, -1, 9, 10, 99, 100, 999, 1000, 9999, 10000,
                  99999, 100000, 999999, 1000000, 9999999, 10000000,
                  99999999, 100000000, 999999999, 1000000000, 1234567890,
                  2147483647, -2147483647, -2147483648 }
  local b = buffer.new(8)
  local pref = ""
  for r = 1, 3 do
    for i = 1, #cases do
      local v = cases[i]
      local want = ref_i32(v)
      b:put(v)
      pref = pref .. want
      h.eq(b:tostring(), pref, ("buffer int %d r%d"):format(i, r))
      h.eq(string.format("%d", v), want, ("plain %%d %d"):format(v))
      h.eq("x" .. v .. "y", "x" .. want .. "y",
           ("concat int %d"):format(v))
    end
  end
  b:reset()
  for i = 1, 500 do
    b:put(i)
  end
  local want = {}
  for i = 1, 500 do want[i] = ref_i32(i) end
  h.eq(b:tostring(), table.concat(want), "500 sequential int puts")
end

h.done()
