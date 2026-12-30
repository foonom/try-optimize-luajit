-- Regression: string.buffer's buffer:set fast paths. A buffer already in
-- copy-on-write mode can switch its anchored string without freeing or
-- reinitializing storage, and setting the same anchored string again only has
-- to restore the read pointer. The cdata branch shares the generic helper but
-- must still update every pointer when the source pointer or length changes.
-- These checks also pin GC anchoring of strings, copy-on-write to owned
-- transitions, and JIT/interpreter parity of the recorded set calls.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local buffer = require("string.buffer")
local ffi = require("ffi")

-- Direct semantics through the interpreter: owned -> COW -> self-set ->
-- different COW string -> owned append -> COW again.
local b = buffer.new(64)
b:put("owned")
h.eq(tostring(b), "owned", "put fills an owned buffer")
b:set("alpha")
h.eq(tostring(b), "alpha", "set replaces owned storage with a COW string")
h.eq(#b, 5, "set reports the new readable length")
b:skip(2)
h.eq(b:tostring(), "pha", "skip advances the read pointer on a COW string")
b:set("alpha")
h.eq(b:tostring(), "alpha", "self-set restores the full string after skip")
h.eq(#b, 5, "self-set keeps the string length")
local chunk = b:get(2)
h.eq(chunk, "al", "get consumes from the COW string")
b:set("alpha")
h.eq(#b, 5, "self-set restores the full string after get")
h.eq(b:tostring(), "alpha", "self-set after get keeps the contents")
b:set("bravo")
h.eq(tostring(b), "bravo", "set switches to a different COW string")
h.eq(#b, 5, "different COW string length")
b:set("alpha")
h.eq(tostring(b), "alpha", "set switches back to the previous COW string")
b:put("+")
h.eq(tostring(b), "alpha+", "put copies a COW string before appending")
b:set("abcdef")
h.eq(tostring(b), "abcdef", "set replaces owned storage after append")
b:put("XY")
h.eq(tostring(b), "abcdefXY", "put appends after a COW -> owned transition")
b:set("z")
h.eq(tostring(b), "z", "set after owned append returns to COW")
b:set("")
h.eq(#b, 0, "set('') empties a COW buffer")
b:set("tail")
h.eq(tostring(b), "tail", "set after set('') works")

-- cdata branch: the generic helper must not take the string self-set shortcut.
local src = ffi.new("uint8_t[8]")
for i = 0, 7 do src[i] = 65 + i end
local cb = buffer.new(16)
cb:set(src, 8)
h.eq(cb:tostring(), "ABCDEFGH", "set(cdata, len) borrows the source")
cb:skip(3)
cb:set(src, 8)
h.eq(cb:tostring(), "ABCDEFGH", "set(cdata, len) resets the read pointer")
local cp, clen = cb:ref()
h.eq(clen, 8, "cdata set exposes the readable length")
h.eq(cp[0], 65, "cdata ref starts at the borrowed pointer")
cb:set(src + 2, 4)
h.eq(cb:tostring(), "CDEF", "set(cdata+2, 4) updates pointer and length")
cb:set("str")
h.eq(cb:tostring(), "str", "string set after a cdata borrow works")
cb:set(src, 4)
h.eq(cb:tostring(), "ABCD", "cdata set after a string switches back")
src[2] = 90
h.eq(cb:tostring(), "ABZD", "the cdata buffer still borrows after the switch")
cb:put("!")
h.eq(cb:tostring(), "ABZD!", "put copies a cdata borrow before appending")

-- The buffer's cowref must keep a fresh string alive across full collections.
local function anchored()
  local ab = buffer.new(8)
  local s = string.rep("abcdefgh", 625) .. "xyz"
  ab:set(s)
  s = nil
  for i = 1, 20 do
    local junk = string.rep("junk", 50) .. i
    if i % 5 == 0 then
      collectgarbage("collect")
    else
      collectgarbage("step", 10)
    end
  end
  collectgarbage("collect")
  local t = ab:tostring()
  return #t, t:sub(1, 8), t:sub(-3)
end
local alen, atail, aend = anchored()
h.eq(alen, 5003, "a string anchored only by buffer:set survives GC")
h.eq(atail, "abcdefgh", "anchored string prefix survives GC")
h.eq(aend, "xyz", "anchored string suffix survives GC")

-- Churn fresh strings through the COW -> COW replacement path under GC steps,
-- comparing the JIT and interpreter against a plain arithmetic model.
local function digit_count(x)
  local d = 1
  while x >= 10 do
    d = d + 1
    x = math.floor(x / 10)
  end
  return d
end

local function refs_model(n)
  local total = 0
  for i = 1, n do
    total = total + 37 + digit_count(i % 97) + 65 + (i % 26)
  end
  return total
end

local function refs_churn(n)
  local rb = buffer.new(8)
  local total = 0
  for i = 1, n do
    local s = string.rep(string.char(65 + (i % 26)), 37) .. (i % 97)
    rb:set(s)
    if i % 53 == 0 then collectgarbage("step", 5) end
    local t = rb:tostring()
    total = total + #t + string.byte(t, 1)
  end
  return total
end
h.eq(refs_churn(300), refs_model(300), "COW replacement churn checksum")
h.eq(h.jit_consistent(refs_churn, "refs_churn", 400),
  refs_model(400), "refs_churn: JIT result matches the interpreter")

-- Recorded set loop (the bench/lib/buffer.lua shape) and a self-set loop that
-- skips/gets before re-setting the same string.
local words = { "alpha", "bravo", "charlie", "delta",
                "echo", "foxtrot", "golf", "hotel" }

local function set_model(rounds, n)
  local per = 0
  for i = 1, n do
    local w = words[(i - 1) % 8 + 1]
    per = per + #w + string.byte(w, 1)
  end
  return rounds * per
end

local function set_loop(rounds, n)
  local sb = buffer.new(64)
  local total = 0
  for _ = 1, rounds do
    for i = 1, n do
      local w = words[(i - 1) % 8 + 1]
      sb:set(w)
      local t = sb:tostring()
      total = total + #t + string.byte(t, 1)
    end
  end
  return total
end
h.eq(set_loop(2, 16), set_model(2, 16), "recorded set loop checksum")
h.eq(h.jit_consistent(set_loop, "set_loop", 3, 200),
  set_model(3, 200), "set_loop: JIT result matches the interpreter")
h.assert_traced(function() return set_loop(3, 200) end, "set_loop")

local function selfset_loop(n)
  local sb = buffer.new(16)
  local w = "abcdefghij"
  local total = 0
  for i = 1, n do
    sb:set(w)
    sb:skip((i - 1) % 7 + 1)
    local got = sb:get(3)
    sb:set(w)
    total = total + #got + #sb + string.byte(sb:tostring(), 1)
  end
  return total
end
h.eq(selfset_loop(100), 11000, "self-set loop checksum")
h.eq(h.jit_consistent(selfset_loop, "selfset_loop", 200),
  11000 * 2, "selfset_loop: JIT result matches the interpreter")
h.assert_traced(function() return selfset_loop(200) end, "selfset_loop")

h.done()
