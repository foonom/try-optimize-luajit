-- Regression: direct string-receiver/string-key BC_TGETS fast path in the
-- x64 interpreter plus the lj_meta_tget() C fallback. Default string methods,
-- custom/mutated string base metatables, chained __index tables, function/nil/
-- loop __index values, false/0/empty/NUL keys, error messages, non-string
-- receivers and interpreter/JIT parity must all keep their existing semantics.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function with_mt(value, mt, fn)
  local old = debug.getmetatable(value)
  debug.setmetatable(value, mt)
  local ok, err = pcall(fn)
  debug.setmetatable(value, old)
  if not ok then error(err, 0) end
end

-- Default string base metatable: TGETS with a string constant key hits the
-- direct base-metatable __index probe for every method.
do
  local function run(s)
    local eq = s:find("=", 1, true)
    local head = s:sub(1, eq - 1)
    local tail = s:sub(eq + 1)
    return head:upper() .. "|" .. tail:lower() .. "|" .. s:byte(1) ..
           "|" .. #(s:reverse()) .. "|" .. s:upper():lower():len()
  end
  h.eq(run("Ab=CD"), "AB|cd|65|5|5", "default string method lookup")
  h.eq(h.jit_consistent(run, "default string method lookup", "Ab=CD"),
       "AB|cd|65|5|5", "default string method lookup: JIT parity")
end

-- Dynamic string key on a string receiver uses the lj_meta_tget() C fallback.
do
  local function dyn(s, k)
    local f = s[k]
    return f(s)
  end
  h.eq(dyn("abc", "upper"), "ABC", "dynamic string key method lookup")
  h.eq(dyn("abc", "len"), 3, "dynamic string key field lookup")
  h.eq(h.jit_consistent(dyn, "dynamic string key method lookup", "abc", "upper"),
       "ABC", "dynamic string key method lookup: JIT parity")
end

-- Custom string base metatable with a populated __index table (including
-- false/0 values, empty and embedded-NUL keys) and immediate mutation.
do
  local idx = {}
  for i = 1, 200 do idx["pad" .. i] = i end
  idx.method = function(s, x) return x .. ":" .. s end
  idx.flag = false
  idx.zero = 0
  idx[""] = "empty-key"
  idx["a\0b"] = 42
  local mt = {__index = idx}
  for i = 201, 240 do idx["pad" .. i] = i end
  with_mt("", mt, function()
    h.eq(("abc"):method("hi"), "hi:abc", "custom string __index table method")
    h.eq(h.jit_consistent(function(s, x) return s:method(x) end,
                          "custom string __index table method", "abc", "jit"),
         "jit:abc", "custom string method: JIT parity")
    h.eq(("abc").flag, false, "false value in string __index table")
    h.eq(("abc").zero, 0, "zero value in string __index table")
    h.eq(("abc")[""], "empty-key", "empty string key in __index table")
    h.eq(("abc")["a\0b"], 42, "NUL string key in __index table")

    idx.method = function(s, x) return x .. "?" .. s end
    h.eq(("abc"):method("hi"), "hi?abc", "mutated string __index table value")
    idx.method = nil
    h.eq(("abc").method, nil, "cleared string __index table value")

    mt.__index = {other = function(s) return s .. "!" end}
    h.eq(("ab"):other(), "ab!", "replaced string __index table")
    h.eq(("ab").method, nil, "old string __index table is gone")

    mt.__index = {}
    h.eq(("ab").missing, nil, "empty string __index table returns nil")

    -- Missing key in __index table falls back to the table's own __index
    -- chain; a nil-valued slot is also treated as missing.
    local bridge = {}
    setmetatable(bridge, {__index = {
      deep = function(s) return "deep:" .. s end,
    }})
    bridge.slot = false
    mt.__index = bridge
    h.eq(("v"):deep(), "deep:v", "chained __index table on string")
    h.eq(("v").slot, false, "present false slot on chained __index table")
    h.eq(("v").absent, nil, "missing key on chained __index table")
    h.eq(h.jit_consistent(function(s) return s:deep() end,
                          "chained __index table on string", "v"),
         "deep:v", "chained table __index: JIT parity")

    mt.__index = function(s, k) return k .. "=" .. s end
    h.eq(("xy").prop, "prop=xy", "function __index on string metatable")
    h.eq(h.jit_consistent(function(s) return s.prop end,
                          "function __index on string metatable", "xy"),
         "prop=xy", "function string __index: JIT parity")

    mt.__index = function(_, k)
      if k == "twice" then
        return function(s) return s .. s end
      end
    end
    h.eq(("ab"):twice(), "abab", "function __index returning a method")

    mt.__index = "loop"
    local ok, err = pcall(function() local s = "v"; return s.missing end)
    h.eq(ok, false, "self-referential string __index loop raises")
    h.ok(type(err) == "string" and
         string.find(err, "loop in gettable", 1, true) ~= nil,
         "string __index loop error message")

    mt.__index = nil
    local oknil, errnil = pcall(function()
      local s = "xy"
      return s.zed
    end)
    h.eq(oknil, false, "nil __index on string metatable raises")
    h.ok(type(errnil) == "string" and
         string.find(errnil, "attempt to index", 1, true) ~= nil,
         "nil string __index error message")
  end)

  -- Replacing the base metatable wholesale must be observed.
  with_mt("", {__index = {whole = function(s) return "W" .. s end}}, function()
    h.eq(("q"):whole(), "Wq", "replaced string base metatable")
    h.eq(("q").method, nil, "old string base metatable is gone")
  end)
end

-- Negative-cache invalidation when string mt.__index is added/removed.
do
  local mt = {}
  with_mt("", mt, function()
    local function miss()
      local s = "s"
      return s.add
    end
    h.eq(pcall(miss), false, "string key miss before __index exists")
    h.eq(pcall(miss), false, "string key miss repeats negative cache")
    mt.__index = {add = function(s, x) return s .. "+" .. x end}
    h.eq(("s"):add("x"), "s+x", "string method added after negative cache")
    mt.__index = nil
    h.eq(pcall(miss), false, "string method removed after positive lookup")
  end)
end

-- A nil string base metatable must fall back without dereferencing it.
do
  local old = debug.getmetatable("")
  debug.setmetatable("", nil)
  local ok, err = pcall(function() local s = "x"; return s.foo end)
  debug.setmetatable("", old)
  h.eq(ok, false, "nil string base metatable indexing raises")
  h.ok(type(err) == "string" and
       string.find(err, "attempt to index", 1, true) ~= nil,
       "nil string base metatable error message")
end

-- Non-string receivers still take the generic BC_TGETS / lj_meta_tget paths.
do
  local own = setmetatable({m = function() return "own" end}, {})
  h.eq(own:m(), "own", "table direct method lookup")
  local inherited = setmetatable({}, {
    __index = {m = function(self, x) return x .. "!" end},
  })
  h.eq(inherited:m("a"), "a!", "table metatable method lookup")
  h.eq(inherited.absent, nil, "table metatable nil lookup")

  local oldnum = debug.getmetatable(1)
  debug.setmetatable(1, {__index = {
    twice = function(n) return "N" .. (n * 2) end,
  }})
  local ok, res = pcall(function()
    local n = 21
    return n:twice()
  end)
  debug.setmetatable(1, oldnum)
  h.eq(ok, true, "number base metatable method call")
  h.eq(res, "N42", "number base metatable method value")
end

h.done()
