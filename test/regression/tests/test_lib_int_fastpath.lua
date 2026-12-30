-- Regression: the inlined integer/nil fast paths of lj_lib_checkint() and
-- lj_lib_optint() must preserve numeric coercion, float truncation, optional
-- nil defaults and argument errors across the hot string/table/base library
-- callers, in both interpreted and JIT-compiled code.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function err_has(fn, needle, msg)
  local ok, err = pcall(fn)
  h.ok(not ok, msg .. ": raises")
  if not ok then
    h.ok(tostring(err):find(needle, 1, true) ~= nil,
         msg .. ": error mentions " .. needle)
  end
end

-- string.byte(): optional integer args, nil defaults and string coercion.
h.eq(string.byte("abc"), 97, "byte default start/stop")
h.eq(string.byte("abc", nil, nil), 97, "byte explicit nil defaults")
h.eq(string.byte("abc", 2), 98, "byte start only")
h.eq(string.byte("abc", 2, nil), 98, "byte nil stop defaults to start")
h.eq(string.byte("abc", "2"), 98, "byte string start coercion")
h.eq((string.byte("abc", "1", "3")), 97, "byte string range first result")
h.eq(select("#", string.byte("abc", 1, 3)), 3, "byte range result count")
h.eq((string.byte("abc", 2.9, 3.9)), 98, "byte float args truncate")
h.eq(select("#", string.byte("abc", 2.9, 3.9)), 2, "byte float range count")
h.eq(select("#", string.byte("abc", 4)), 0, "byte out-of-range is empty")
err_has(function() return string.byte("abc", true) end, "number expected",
        "byte boolean start")
err_has(function() return string.byte("abc", 1, {}) end, "number expected",
        "byte table stop")

-- string.sub(): required checkint start, optional optint stop.
h.eq(string.sub("abcdef", 2, 4), "bcd", "sub integer range")
h.eq(string.sub("abcdef", "2", "4"), "bcd", "sub string coercion")
h.eq(string.sub("abcdef", 2.9, 4.9), "bcd", "sub float truncation")
h.eq(string.sub("abcdef", 2), "bcdef", "sub missing stop")
h.eq(string.sub("abcdef", 2, nil), "bcdef", "sub nil stop")
h.eq(string.sub("abcdef", -3, -1), "def", "sub negative range")
h.eq(string.sub("abcdef", "2", nil), "bcdef", "sub coerced start, nil stop")
err_has(function() return string.sub("abcdef") end, "number expected",
        "sub missing start")
err_has(function() return string.sub("abcdef", {}) end, "number expected",
        "sub table start")
err_has(function() return string.sub("abcdef", 2, false) end, "number expected",
        "sub boolean stop")

-- string.rep(): required checkint count with string/float coercion.
h.eq(string.rep("ab", 3), "ababab", "rep integer count")
h.eq(string.rep("ab", "3"), "ababab", "rep string count coercion")
h.eq(string.rep("ab", 3.9), "ababab", "rep float count truncation")
h.eq(string.rep("ab", 0), "", "rep zero count")
h.eq(string.rep("ab", -1), "", "rep negative count")
err_has(function() return string.rep("ab", "x") end, "number expected",
        "rep bad string count")
err_has(function() return string.rep("ab", nil) end, "number expected",
        "rep nil count")

-- string.char(): checkint per argument.
h.eq(string.char(65, 66, 67), "ABC", "char integer args")
h.eq(string.char("65", "66"), "AB", "char string coercion")
h.eq(string.char(65.9), "A", "char float truncation")
err_has(function() return string.char(256) end, "bad argument", "char range")
err_has(function() return string.char("x") end, "number expected",
        "char bad string")

-- string.find()/match(): start optint fast path, string coercion, defaults.
h.eq(string.find("abcabc", "b", 1, true), 2, "find explicit start")
h.eq(string.find("abcabc", "b", nil, true), 2, "find nil start default")
h.eq(string.find("abcabc", "b", "4", true), 5, "find string start coercion")
h.eq(string.find("abcabc", "b", 4.9, true), 5, "find float start truncation")
h.eq(string.match("abcabc", "c", "4"), "c", "match string start coercion")
err_has(function() return string.find("abc", "a", {}) end, "number expected",
        "find table start")
err_has(function() return string.find("abc", "a", "x") end, "number expected",
        "find bad string start")

-- string.format("%c") uses lj_lib_checkint in lj_strfmt.c.
h.eq(string.format("%c", 65), "A", "format char integer")
h.eq(string.format("%c", "66"), "B", "format char string coercion")
h.eq(string.format("%c", 67.9), "C", "format char float truncation")
err_has(function() return string.format("%c", {}) end, "number expected",
        "format char table")

-- table.insert()/remove()/concat() integer argument paths.
do
  local t = {1, 2, 3}
  table.insert(t, "2", 9)
  h.eq(table.concat(t, ","), "1,9,2,3", "table.insert string position")
  table.insert(t, 2.9, 8)
  h.eq(table.concat(t, ","), "1,8,9,2,3", "table.insert float position")
  h.eq(table.remove(t, "2"), 8, "table.remove string position")
  h.eq(table.concat(t, ",", "2", "4"), "9,2,3", "table.concat string bounds")
  h.eq(table.concat(t, ",", 2.9, 4.9), "9,2,3", "table.concat float bounds")
  h.eq(table.concat(t, ",", nil, nil), "1,9,2,3",
       "table.concat nil bounds defaults")
  err_has(function() table.insert(t, "x", 7) end, "number expected",
          "table.insert bad position")
  err_has(function() return table.concat(t, ",", {}, 2) end, "number expected",
          "table.concat table start")
end

-- Base library callers: select(), tonumber() base, unpack() bounds.
h.eq((select(2, "a", "b", "c")), "b", "select integer")
h.eq((select("2", "a", "b", "c")), "b", "select string coercion")
h.eq((select(2.9, "a", "b", "c")), "b", "select float truncation")
h.eq((select(-1, "a", "b", "c")), "c", "select negative index")
err_has(function() return select("x", "a") end, "number expected",
        "select bad string")
err_has(function() return select(0, "a") end, "index out of range",
        "select zero index")
h.eq(tonumber("ff", 16), 255, "tonumber integer base")
h.eq(tonumber("ff", "16"), 255, "tonumber string base coercion")
h.eq(tonumber("101", 2.9), 5, "tonumber float base truncation")
h.eq(tonumber("ff", nil), nil, "tonumber nil base defaults to decimal")
err_has(function() return tonumber("10", {}) end, "number expected",
        "tonumber table base")
h.eq((unpack({10, 20, 30}, "2", "3")), 20, "unpack string bounds first")
h.eq(select("#", unpack({10, 20, 30}, "2", "3")), 2,
     "unpack string bounds count")
h.eq(select("#", unpack({10, 20, 30}, nil, nil)), 3,
     "unpack nil bounds defaults")

-- JIT/interpreter parity on a mixed workload hitting both inlined helpers.
local function mixed(rounds)
  local s = 0
  local t = {10, 20, 30, 40}
  for i = 1, rounds do
    local j = (i % 3) + 1
    s = s + string.byte("abcdef", j, j + 1)
    s = s + #string.sub("abcdef", j, j + 2)
    s = s + #string.rep("x", (i % 4) + 1)
    s = s + (string.find("abcabc", "b", j, true) or 0)
    s = s + table.concat(t, ",", j, j + 1):byte(1)
    table.insert(t, j, i)
    s = s + table.remove(t, j)
    s = s + select(j, 7, 8, 9)
    s = s + tonumber("11", j + 1)
  end
  return s
end
local got = h.jit_consistent(mixed, "mixed integer helper workload", 40)
h.eq(got, mixed(40), "mixed workload deterministic")

h.done()
