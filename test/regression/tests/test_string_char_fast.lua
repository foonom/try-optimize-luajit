-- Regression: string.char() with 2..4 arguments interns a fixed-length string
-- through one direct helper call instead of temporary char strings plus a
-- buffer chain. Exercise each arity, byte boundaries, dynamic double inputs,
-- the >4 argument fallback, length folding, and error parity with the
-- interpreter.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function check_bytes(s, ...)
  local args = { ... }
  h.eq(#s, #args, "string.char length")
  for i = 1, #args do
    h.eq(string.byte(s, i), args[i] % 256, "string.char byte " .. i)
  end
end

check_bytes(string.char(0, 255), 0, 255)
check_bytes(string.char(1, 2, 3), 1, 2, 3)
check_bytes(string.char(250, 251, 252, 253), 250, 251, 252, 253)
h.eq(string.char(), "", "string.char with no arguments is empty")
h.eq(string.char(65), "A", "string.char with one argument")
h.eq(string.char(65, 66, 67, 68, 69), "ABCDE",
  "string.char with five arguments keeps the fallback path")
h.ok(rawequal(string.char(65, 66), string.char(65, 66)),
  "string.char results are interned")

local function chars2(n)
  local out = {}
  for i = 1, n do
    local a = (i * 37) % 256
    local b = (i * 91 + 17) % 256
    local s = string.char(a, b)
    out[#out + 1] = s
    if #s ~= 2 or s:byte(1) ~= a or s:byte(2) ~= b then return "bad" end
  end
  return table.concat(out, "|")
end

local function chars3(n)
  local out = {}
  for i = 1, n do
    local a = (i * 13) % 256
    local b = (i * 53 + 7) % 256
    local c = (i * 97 + 200) % 256
    local s = string.char(a, b, c)
    out[#out + 1] = s
    if #s ~= 3 or s:byte(1) ~= a or s:byte(2) ~= b or
       s:byte(3) ~= c then return "bad" end
  end
  return table.concat(out, "|")
end

local function chars4(n)
  local out = {}
  for i = 1, n do
    local a = (i * 11) % 256
    local b = (i * 43 + 5) % 256
    local c = (i * 79 + 130) % 256
    local d = (i * 101 + 250) % 256
    local s = string.char(a, b, c, d)
    out[#out + 1] = s
    if #s ~= 4 or s:byte(1) ~= a or s:byte(2) ~= b or
       s:byte(3) ~= c or s:byte(4) ~= d then return "bad" end
  end
  return table.concat(out, "|")
end

local r2 = h.jit_consistent(chars2, "string.char 2 args", 300)
local r3 = h.jit_consistent(chars3, "string.char 3 args", 300)
local r4 = h.jit_consistent(chars4, "string.char 4 args", 300)
h.ok(r2 ~= "bad" and r3 ~= "bad" and r4 ~= "bad",
  "2..4 argument strings have exact bytes under the JIT")

local function chars1(n)
  local out = {}
  for i = 1, n do out[#out + 1] = string.char(i % 256) end
  return table.concat(out, "|")
end

local function chars5(n)
  local out = {}
  for i = 1, n do
    out[#out + 1] = string.char(i % 256, (i + 1) % 256, (i + 2) % 256,
      (i + 3) % 256, (i + 4) % 256)
  end
  return table.concat(out, "|")
end

h.jit_consistent(chars1, "string.char 1 arg", 300)
h.jit_consistent(chars5, "string.char 5 args", 300)

-- Double arguments take the narrowed int path in the recorder; the guards
-- must still validate them before the fused helper call.
local function chars_double(n)
  local out = {}
  for i = 1, n do
    local s = string.char(65.0 + (i % 26), 97.0 + (i % 26))
    out[#out + 1] = s
  end
  return table.concat(out, "|")
end
h.jit_consistent(chars_double, "string.char double args", 300)

-- Length of a fused 2..4 argument result is folded at record time, while
-- byte loads still read the interned string.
local function chars_len(n)
  local total = 0
  for i = 1, n do
    total = total + #string.char(i % 256, (i + 9) % 256, (i + 19) % 256)
  end
  return total
end
h.eq(h.jit_consistent(chars_len, "string.char length fold", 300), 900,
  "fused string.char length is folded correctly")

-- Invalid values must deopt to the interpreter and raise the same error as
-- the untraced fast function, whether detected before or after tracing.
local function call_char2(a, b) return string.char(a, b) end
local function call_char4(a, b, c, d) return string.char(a, b, c, d) end
local function bad_result(fn, ...)
  local ok, err = pcall(fn, ...)
  return tostring(ok) .. ":" .. (ok and tostring(err) or tostring(err):match("^[^\n]+"))
end
for _ = 1, 200 do
  call_char2(65, 66)
  call_char4(65, 66, 67, 68)
end
local bad_jit = bad_result(call_char2, 65, 256) .. "|" ..
  bad_result(call_char2, 65, "x") .. "|" ..
  bad_result(call_char4, 65, 66, 67, 256)
jit.off()
jit.flush()
local bad_ref = bad_result(call_char2, 65, 256) .. "|" ..
  bad_result(call_char2, 65, "x") .. "|" ..
  bad_result(call_char4, 65, 66, 67, 256)
jit.on()
h.eq(bad_jit, bad_ref, "string.char errors match the interpreter")

h.assert_traced(function() return chars2(300) end, "string.char 2 args")
h.assert_traced(function() return chars3(300) end, "string.char 3 args")
h.assert_traced(function() return chars4(300) end, "string.char 4 args")

h.done()
