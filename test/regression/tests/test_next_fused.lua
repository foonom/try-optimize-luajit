-- Regression: the JIT's explicit next(t, k) path fuses key lookup and
-- traversal into one C helper. Exercise its array, hash, hole, end-of-table,
-- key-type transition, invalid-key and mutable-table behavior against the
-- interpreter.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function walk(t, rounds)
  local sum, count = 0, 0
  for _ = 1, rounds do
    local k, v = next(t)
    while k ~= nil do
      count = count + 1
      if type(v) == "number" then
        sum = sum + v
      elseif type(v) == "string" then
        sum = sum + #v
      elseif type(v) == "boolean" then
        sum = sum + (v and 1 or 0)
      end
      k, v = next(t, k)
    end
  end
  return sum, count
end

local function keys(t)
  local out = {}
  local k = next(t)
  while k ~= nil do
    out[#out + 1] = tostring(k)
    k = next(t, k)
  end
  return table.concat(out, ",")
end

local mixed = {
  11, 22, nil, 44, 55,
  a = "hello", b = "world",
  [100] = true, [2.5] = 7,
}
local expected_sum = 11 + 22 + 44 + 55 + 5 + 5 + 1 + 7
local packed = h.jit_consistent(function(t, rounds)
  local s, c = walk(t, rounds)
  return s .. ":" .. c
end, "next fused mixed traversal", mixed, 3)
h.eq(packed, (3 * expected_sum) .. ":" .. (3 * 8),
  "mixed array/hash traversal sums every entry across rounds")

-- Pin the exact key order, including the array-to-hash transition and the
-- mixed numeric/string key types that create separate traces.
local seq = h.jit_consistent(keys, "next key order", mixed)
h.eq(seq, keys(mixed), "JIT next key order matches the interpreter")
h.ok(seq:find("2.5", 1, true) ~= nil and seq:find("100", 1, true) ~= nil and
     seq:find("a", 1, true) ~= nil and seq:find("b", 1, true) ~= nil,
  "mixed traversal reaches array, numeric-hash and string-hash keys")

-- Drive a traced loop over several table shapes so stale table assumptions
-- take side exits and recompile instead of reusing old layout facts.
local function shapes()
  local out = {}
  local tables = {
    { 1, 2, 3, a = 4, b = 5 },
    { [1] = 1, [3] = 3, x = 9, [50] = 50 },
    { "s", true, false, key = "value" },
    { [0] = 6, [1] = 7, z = 8 },
  }
  for i, t in ipairs(tables) do
    local s, n = walk(t, 1)
    out[#out + 1] = s .. ":" .. n
  end
  return table.concat(out, "|")
end
local shape_result = h.jit_consistent(shapes, "next over changing table shapes")
h.eq(shape_result, "15:5|63:4|7:4|21:3",
  "changing table shapes preserve traversal results")
h.assert_traced(function() return walk(mixed, 1) end, "next mixed traversal")

-- An invalid key must still take the interpreter error path when the traced
-- key type matches the invalid key (the fused helper returns nil, then the
-- guarded key load exits to the interpreter).
local function step(t, k) return next(t, k) end
local inv = { a = 1, b = 2, c = 3 }
for _ = 1, 200 do step(inv, "a") end
jit.flush()
local function invalid_error()
  local ok, err = pcall(step, inv, "missing")
  return tostring(ok) .. ":" .. (ok and "" or tostring(err):match("invalid key") or "?")
end
local invalid_jit = invalid_error()
jit.off()
local invalid_ref = invalid_error()
jit.on()
h.eq(invalid_jit, "false:invalid key", "invalid key raises the next() error")
h.eq(invalid_jit, invalid_ref, "invalid key error matches the interpreter")

-- Deletions create holes after the table shape was observed.
local mut = { 1, 2, 3, 4, a = 5, b = 6, [42] = 7 }
for _ = 1, 100 do walk(mut, 1) end
mut[2] = nil
mut.b = nil
local mpacked = h.jit_consistent(function(t, rounds)
  local s, c = walk(t, rounds)
  return s .. ":" .. c
end, "next after deletions", mut, 2)
h.eq(mpacked, (2 * (1 + 3 + 4 + 5 + 7)) .. ":" .. (2 * 5),
  "deletions are skipped by JIT traversal")

-- Updating a value must be observed by the next traversal step.
mut.a = 50
local us = h.jit_consistent(walk, "next after value update", mut, 1)
h.eq(us, 1 + 3 + 4 + 50 + 7, "updated value is returned by JIT next()")

h.done()
