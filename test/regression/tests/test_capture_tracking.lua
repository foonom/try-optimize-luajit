-- Regression: ongoing capture tracking must stay exact across nested captures,
-- sequential captures, quantifier backtracking and failed close/undo paths.
-- The matcher keeps the innermost unfinished capture in MatchState instead of
-- scanning finished captures on every `)', so backtracking must restore both
-- the capture length and the enclosing unfinished capture chain.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

-- Nested captures: the outer `)' closes after three inner captures have
-- already finished, so it must pop past them to the still-open outer one.
local whole, a, b, c = ("abc"):match("((a)(b)(c))")
h.eq(whole, "abc", "nested outer capture")
h.eq(a, "a", "first inner capture")
h.eq(b, "b", "second inner capture")
h.eq(c, "c", "third inner capture")

-- Three-deep nesting and repeated close/retry through the greedy `a+'
-- quantifier: each retry closes the outer capture, fails on `c' and must
-- reopen the capture chain before trying the next length.
h.eq(("aaabc"):match("((a+)(b))c"), "aaab", "nested quantifier match")
local w2, a2, b2 = ("aaabc"):match("((a+)(b))c")
h.eq(w2, "aaab", "nested quantifier outer capture")
h.eq(a2, "aaa", "nested quantifier inner capture")
h.eq(b2, "b", "nested quantifier inner literal capture")
h.eq(("aaabd"):match("((a+)(b))c"), nil, "failed suffix backtracks cleanly")

-- Sequential captures must cross a deep capture stack without mixing levels.
local s = ("a1b2c3d4e5"):match("(%a)(%d)(%a)(%d)(%a)(%d)(%a)(%d)(%a)(%d)")
h.eq(s, "a", "sequential capture 1")
h.eq(select(10, ("a1b2c3d4e5"):match(
  "(%a)(%d)(%a)(%d)(%a)(%d)(%a)(%d)(%a)(%d)")), "5",
  "sequential capture 10")

-- Position captures interleaved with ordinary captures must not disturb the
-- unfinished-capture chain.
local p1, x, p2, y, p3 = ("ab"):match("()(a)()(b)()")
h.eq(p1, 1, "leading position capture")
h.eq(x, "a", "capture after first position")
h.eq(p2, 2, "middle position capture")
h.eq(y, "b", "capture after second position")
h.eq(p3, 3, "trailing position capture")

-- Repeated close/fail from a non-greedy expansion inside a capture.
local ng_w, ng_in = ("aab"):match("((a-)b)")
h.eq(ng_w, "aab", "nested non-greedy outer capture")
h.eq(ng_in, "aa", "nested non-greedy inner capture")
h.eq(("aabd"):match("((a-)b)c"), nil, "non-greedy suffix failure")

-- gmatch/gsub reuse one MatchState across many attempts and must reset the
-- capture stack for every match.
local pairs_seen = {}
for whole, k, v in ("x=1,y=22,z=333"):gmatch("((%a+)=(%d+))") do
  pairs_seen[#pairs_seen + 1] = whole .. ":" .. k .. "/" .. v
end
h.eq(table.concat(pairs_seen, ","), "x=1:x/1,y=22:y/22,z=333:z/333",
  "gmatch nested captures")
h.eq(("x=1,y=22"):gsub("((%a+)=(%d+))", "<%2:%3>"), "<x:1>,<y:22>",
  "gsub nested captures")
h.eq(select(2, ("a1 b2 c3"):gsub("(%a)(%d)", "%2%1")), 3,
  "gsub repeated sequential captures")

-- Error paths must still report the original public errors.
local function errmsg(fn)
  local ok, err = pcall(fn)
  h.eq(ok, false, "pattern call should raise")
  return tostring(err)
end
h.eq(errmsg(function() return (""):match(")") end):find(
  "invalid pattern capture", 1, true) ~= nil, true,
  "unmatched ')' reports invalid pattern capture")
h.eq(errmsg(function() return ("x"):gsub("x)", "") end):find(
  "invalid pattern capture", 1, true) ~= nil, true,
  "unmatched ')' in gsub reports invalid pattern capture")
h.eq(errmsg(function() return (""):match("(") end):find(
  "unfinished capture", 1, true) ~= nil, true,
  "unfinished capture error preserved")
local too_many = string.rep("(", 33) .. string.rep(")", 33)
h.eq(errmsg(function() return (""):match(too_many) end):find(
  "too many captures", 1, true) ~= nil, true,
  "LUA_MAXCAPTURES limit preserved")

-- A successful nested capture followed by an erroring pattern on the same
-- code path must not leak capture state.
h.eq(("ab"):match("((a)(b))"), "ab", "nested match before error case")
h.eq(errmsg(function() return (""):match(")") end):find(
  "invalid pattern capture", 1, true) ~= nil, true,
  "unmatched ')' after valid captures still errors")

h.done()
