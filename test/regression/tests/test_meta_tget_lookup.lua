-- Regression: inline sid-hashed probe in lj_meta_tget()/lj_meta_lookup() and
-- lj_meta_cache() for string/base metatables. String method lookups must
-- still honor metatable replacement, entry mutation, chained __index tables,
-- function __index, nil slots, table negative caches and JIT/interpreter
-- parity; non-string base metatables must keep their existing lookup path.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function with_mt(value, mt, fn)
  local old = debug.getmetatable(value)
  debug.setmetatable(value, mt)
  local ok, err = pcall(fn)
  debug.setmetatable(value, old)
  if not ok then error(err, 0) end
end

-- Default string metatable: repeated s:sub/s:find/byte/upper/lower calls.
do
  local function run(s)
    local eq = s:find("=", 1, true)
    local head = s:sub(1, eq - 1)
    local tail = s:sub(eq + 1)
    return head:upper() .. "|" .. tail:lower() .. "|" .. s:byte(1) ..
           "|" .. s:upper():lower():len()
  end
  h.eq(run("Ab=CD"), "AB|cd|65|5", "default string method lookup")
  h.eq(h.jit_consistent(run, "default string method lookup", "Ab=CD"),
       "AB|cd|65|5", "default string method lookup: JIT parity")
end

-- Replacing and mutating the string metatable must be observed immediately.
do
  local mt = {__index = {greet = function(s, x) return x .. ":" .. s end}}
  for i = 1, 40 do mt["filler" .. i] = i end
  h.eq(mt.filler40, 40, "custom string metatable keeps extra fields")
  with_mt("", mt, function()
    h.eq(("abc"):greet("hi"), "hi:abc", "custom string __index table method")
    local function f(s, x) return s:greet(x) end
    h.eq(h.jit_consistent(f, "custom string __index table method", "abc", "jit"),
         "jit:abc", "custom string method: JIT parity")

    mt.__index.greet = function(s, x) return x .. "?" .. s end
    h.eq(("abc"):greet("hi"), "hi?abc", "mutated string method table value")

    mt.__index = {other = function(s) return s .. "!" end}
    h.eq(("ab"):other(), "ab!", "replaced string __index table")
    local ok = pcall(function() return ("ab"):greet("x") end)
    h.eq(ok, false, "removed string method no longer resolves")

    mt.__index = function(s, k) return k .. "=" .. s end
    h.eq(("xy").zed, "zed=xy", "function __index on string metatable")
    h.eq(h.jit_consistent(function(s) return s.prop end,
                          "function __index on string metatable", "xy"),
         "prop=xy", "string function __index: JIT parity")

    mt.__index = nil
    local okidx, err = pcall(function() local s = "xy"; return s.zed end)
    h.eq(okidx, false, "nil __index on string metatable raises")
    h.ok(type(err) == "string" and
         string.find(err, "attempt to index", 1, true) ~= nil,
         "nil string __index error message")
  end)

  -- Replacing the base metatable wholesale must also be observed.
  with_mt("", {__index = {whole = function(s) return "W" .. s end}}, function()
    h.eq(("q"):whole(), "Wq", "replaced string base metatable")
    local ok = pcall(function() return ("q"):greet("x") end)
    h.eq(ok, false, "old string base metatable method is gone")
  end)
end

-- Chained __index tables and a metamethod-valued __index slot.
do
  local leaf = {tag = function(s) return "T" .. s end}
  local bridge = setmetatable({}, {__index = leaf})
  local mt = {__index = bridge}
  with_mt("", mt, function()
    h.eq(("v"):tag(), "Tv", "chained table __index on string")
    mt.__index = {tag = function(s) return "Z" .. s end}
    h.eq(("v"):tag(), "Zv", "replaced chained __index on string")
    mt.__index = "loop"
    local ok, err = pcall(function() local s = "v"; return s.missing end)
    h.eq(ok, false, "self-referential string __index loop raises")
    h.ok(type(err) == "string" and
         string.find(err, "loop in gettable", 1, true) ~= nil,
         "string __index loop error message")
  end)
end

-- Table metatable nominal negative cache invalidation for __index/__newindex.
do
  local mt = {}
  local t = setmetatable({}, mt)
  for i = 1, 4 do h.eq(t.missing, nil, "missing table key before __index") end
  mt.__index = {a = 1}
  h.eq(t.a, 1, "table __index added after negative cache")
  mt.__index = {b = 2}
  h.eq(t.b, 2, "table __index replaced after negative cache")
  mt.__index = nil
  h.eq(t.a, nil, "table __index cleared after negative cache")
  mt.__index = function(_, k) return "fn:" .. k end
  h.eq(t.c, "fn:c", "function __index added after negative cache")

  local mt2 = {}
  local t2 = setmetatable({}, mt2)
  t2.x = 1
  t2.y = 2
  h.eq(t2.x + t2.y, 3, "table raw stores before __newindex")
  mt2.__newindex = function(tt, k, v) rawset(tt, k, v * 10) end
  t2.z = 3
  h.eq(t2.z, 30, "table __newindex added after negative cache")
  mt2.__newindex = nil
  t2.w = 4
  h.eq(t2.w, 4, "table __newindex cleared after negative cache")
end

-- Non-string base metatables (numbers) still use the generic base lookup.
do
  with_mt(1, {__index = {twice = function(n) return n * 2 end}}, function()
    local n = 21
    h.eq(n:twice(), 42, "number base metatable method")
    local function f(x) return x:twice() end
    h.eq(h.jit_consistent(f, "number base metatable method", 21), 42,
         "number base metatable: JIT parity")
  end)
  with_mt(1, {__index = {thrice = function(n) return n * 3 end}}, function()
    local n = 7
    h.eq(n:thrice(), 21, "replaced number base metatable method")
    local ok = pcall(function() local x = 1; return x:twice() end)
    h.eq(ok, false, "old number base metatable method is gone")
  end)
end


-- Direct lj_meta_lookup() string fast path and generic base lookup.
do
  with_mt("", {__call = function(s, x) return "S:" .. s .. x end}, function()
    local s = "a"
    h.eq(s("b"), "S:ab", "string __call via lj_meta_lookup")
    local function f(x, y) return x(y) end
    h.eq(h.jit_consistent(f, "string __call: JIT parity", "c", "d"),
         "S:cd", "string __call: JIT parity")
  end)
  with_mt(1, {__tostring = function(n) return "N" .. n end}, function()
    local n = 7
    h.eq(tostring(n), "N7", "number __tostring via generic base lookup")
    local function f(x) return tostring(x) end
    h.eq(h.jit_consistent(f, "number __tostring: JIT parity", 8), "N8",
         "number __tostring: JIT parity")
  end)
end

h.done()
