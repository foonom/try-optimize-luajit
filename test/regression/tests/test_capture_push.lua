-- Regression: push_captures()/push_onecapture() in src/lib_string.c store
-- capture results directly into Lua stack slots behind one hoisted stack/GC
-- check per batch instead of calling lua_pushlstring()/lua_pushinteger() per
-- capture. Results must match the general matcher for match/find/gmatch/gsub,
-- preserve CAP_POSITION values, empty captures, whole-match defaults, error
-- paths and GC anchoring of every pushed string.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, format, rep = string.byte, string.char, string.format, string.rep

-- Multiple captures and positions from match/find.
local a, b, c = ("ab"):match("(a*)()(b*)")
h.eq(a, "a", "match empty-capable capture 1")
h.eq(b, 2, "match CAP_POSITION after first capture")
h.eq(c, "b", "match empty-capable capture 2")
local s, e, k1, k2 = ("a1b22"):find("(%a)(%d+)")
h.eq(s, 1, "find capture start")
h.eq(e, 2, "find capture end")
h.eq(k1, "a", "find capture 1")
h.eq(k2, "1", "find capture 2")
s, e, k1 = ("a1"):find("()1")
h.eq(s, 2, "find position capture start")
h.eq(e, 2, "find position capture end")
h.eq(k1, 2, "find position capture value")
s, e, a, b, c = ("abc"):find("(a*)()(b*)")
h.eq(s, 1, "find greedy capture start")
h.eq(e, 2, "find greedy capture end")
h.eq(a, "a", "find capture 1")
h.eq(b, 2, "find position capture")
h.eq(c, "b", "find capture 2")
a, b, c = ("ab"):match("(a*)()(c*)")
h.eq(a, "a", "match empty tail capture 1")
h.eq(b, 2, "match empty tail position")
h.eq(c, "", "match empty tail capture 3")

-- No explicit captures still return the whole match (single pushed string).
h.eq(("hello world"):match("%a+"), "hello", "match whole first run")
h.eq(("x=12"):match("%d+"), "12", "match whole digits")
local w, n
for x, y in ("key=value,foo=bar"):gmatch("(%a+)=(%a+)") do
  w = w and (w .. ";" .. x) or x
  n = n and (n .. ";" .. y) or y
end
h.eq(w, "key;foo", "gmatch capture names")
h.eq(n, "value;bar", "gmatch capture values")
local whole = {}
for tok in ("ab cd"):gmatch("%S+") do whole[#whole + 1] = tok end
h.eq(table.concat(whole, "/"), "ab/cd", "gmatch whole-match capture")
local pos = {}
for pv in ("ab"):gmatch("()") do pos[#pos + 1] = pv end
h.eq(table.concat(pos, ","), "1,2,3", "gmatch position captures every boundary")

-- gsub string templates use add_capture(); callbacks/tables use pushes.
h.eq(("ab"):gsub("()", "<%1>"), "<1>a<2>b<3>", "gsub position template")
local out, cnt = ("x=1,y=22"):gsub("(%a+)=(%d+)", "%2:%1")
h.eq(out, "1:x,22:y", "gsub two-capture template")
h.eq(cnt, 2, "gsub two-capture match count")
out, cnt = ("ab"):gsub("()", function(pv) return "[" .. pv .. "]" end)
h.eq(out, "[1]a[2]b[3]", "gsub function position callback")
h.eq(cnt, 3, "gsub callback count")
out, cnt = ("a1b2"):gsub("(%a)(%d)", function(x, y) return y .. x end)
h.eq(out, "1a2b", "gsub function multiple captures")
h.eq(cnt, 2, "gsub function multiple capture count")
local tbl = { a = "A", b = "B" }
out, cnt = ("a1b2"):gsub("(%a)%d", tbl)
h.eq(out, "AB", "gsub table replacement first capture")
h.eq(cnt, 2, "gsub table replacement count")
local posargs = {}
out, cnt = ("ab"):gsub("()", function(pv, ...)
  posargs[#posargs + 1] = pv
  return pv
end)
h.eq(table.concat(posargs, ","), "1,2,3", "gsub callback receives position captures")

-- Capture errors stay unchanged (unfinished capture and invalid index).
local ok, err = pcall(string.match, "a", "(a")
h.eq(ok, false, "unfinished match capture raises")
h.ok(type(err) == "string" and err:find("unfinished capture", 1, true) ~= nil,
     "unfinished match capture message")
ok, err = pcall(string.find, "a", "(a")
h.eq(ok, false, "unfinished find capture raises")
ok, err = pcall(string.gsub, "a", "a", "%2")
h.eq(ok, false, "invalid gsub capture reference raises")
h.ok(type(err) == "string" and err:find("invalid capture", 1, true) ~= nil,
     "invalid capture error message")

-- Many captures exercise the batched stack layout and anchoring.
do
  local pat = rep("(a)", 30)
  local subj = rep("a", 30)
  local vals = { string.match(subj, pat) }
  h.eq(#vals, 30, "thirty captures returned")
  local okall = true
  for i = 1, 30 do if vals[i] ~= "a" then okall = false end end
  h.ok(okall, "all thirty captures have correct payload")
  vals = { string.find(subj, pat) }
  h.eq(vals[1], 1, "thirty-capture find start")
  h.eq(vals[2], 30, "thirty-capture find end")
  h.eq(#vals, 32, "thirty-capture find result count")
end

-- GC churn under capture-heavy matching keeps every pushed string anchored.
do
  collectgarbage("collect")
  local oldpause, oldstep = collectgarbage("setpause"), collectgarbage("setstepmul")
  collectgarbage("setpause", 100)
  collectgarbage("setstepmul", 500)
  local kept, keepn = {}, 0
  for i = 1, 300 do
    local key, val = ("key" .. i .. "=" .. (i * 13) .. ";"):match("(key%d+)=(%d+)")
    keepn = keepn + 1
    kept[keepn] = key .. ":" .. val
    if i % 25 == 0 then collectgarbage("step", 1) end
  end
  collectgarbage("setpause", oldpause)
  collectgarbage("setstepmul", oldstep)
  local bad = 0
  for i = 1, keepn do
    local want = "key" .. i .. ":" .. (i * 13)
    if kept[i] ~= want then bad = bad + 1 end
  end
  h.eq(bad, 0, "captured strings survive GC anchoring checks")
end

-- JIT-compiled capture loops agree with the interpreter.
local function work(rounds)
  local total = 0
  local line = "alpha=1,beta=22,gamma=333,delta=4444,"
  for _ = 1, rounds do
    for name, num in line:gmatch("(%a+)=(%d+)") do
      total = total + #name + #num
    end
    local key, val = ("k12=" .. 84):match("^(k%d+)=(%d+)$")
    total = total + #key + #val
    local pos = {}
    for pv in ("ab"):gmatch("()") do pos[#pos + 1] = pv end
    total = total + pos[1] + pos[2] + pos[3]
  end
  return total
end
local expect = 5 + 1 + 4 + 2 + 5 + 3 + 5 + 4 + 3 + 2 + 1 + 2 + 3
h.eq(work(3), expect * 3, "capture loop independent result")
h.eq(h.jit_consistent(work, "capture loop", 10), expect * 10,
     "capture loop: JIT result matches interpreter")
h.assert_traced(function() return work(20) end, "capture loop")

h.done()
