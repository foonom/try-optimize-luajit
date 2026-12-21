-- Regression: match() tail fast paths and literal dispatch.
--
-- Closing a capture at end-of-pattern or before a final `$` must not pay a
-- recursive match() call, but must still undo the close/pending state when a
-- trailing `$` fails and must still enforce LJ_MAX_XLEVEL at the boundary.
-- Unquantified literal runs are consumed before the item switch and must
-- stop correctly at quantifiers, captures, classes, anchors and mismatches.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

-- Captures closing at end-of-pattern (NUL tail fast finish).
h.eq(("abc"):match("(a)(b)(c)"), "a", "capture chain at end returns first")
local a, b, c = ("abc"):match("(a)(b)(c)")
h.eq(a .. b .. c, "abc", "capture chain at end preserves all captures")
h.eq(select(2, ("x1,x22"):gsub("x(%d+)", "[%1]")), 2,
  "gsub with end-closed capture counts both matches")
h.eq(("x1,x22"):gsub("x(%d+)", "[%1]"), "[1],[22]",
  "gsub with end-closed capture keeps captured text")
local seen = {}
for v in ("a,b,c"):gmatch("([^,]+)") do seen[#seen + 1] = v end
h.eq(table.concat(seen, "/"), "a/b/c", "gmatch with end-closed capture")

-- Captures closing before a final `$` (fast finish, success and failure).
h.eq(select(2, ("ab"):find("(a)(b)$")), 2, "capture before $ find end")
h.eq(("ab"):match("(a)(b)$"), "a", "capture before $ returns first capture")
local x, y = ("ab"):match("(a)(b)$")
h.eq(x .. y, "ab", "capture before $ preserves both captures")
h.eq(("abx"):match("(a)(b)$"), nil, "capture before $ rejects extra input")
h.eq(("abab"):match("(a)(b)$"), "a", "capture before $ searches later start")
h.eq(("aaab"):match("(a+)(b)$"), "aaa", "greedy class before $ succeeds")
h.eq(select(2, ("aaab"):match("(a+)(b)$")), "b",
  "greedy class before $ captures suffix")
h.eq(("aaac"):match("(a+)(b)$"), nil, "failed $ rejects wrong suffix")
local whole, inner = ("abc"):match("((a)(b))(c)$")
h.eq(whole, "ab", "nested captures before $ keep outer text")
h.eq(inner, "a", "nested captures before $ keep inner text")
h.eq(("aaaa"):match("(a+)(a)$"), "aaa",
  "failed $ close backtracks the greedy capture")
h.eq(select(2, ("aaaa"):match("(a+)(a)$")), "a",
  "backtracked $ close keeps the shorter capture")
h.eq(("aaaab"):match("(a+)(a)$"), nil,
  "exhausted $ backtrack fails cleanly")
h.eq(("aaaa"):match("(a+)(a)$"), "aaa",
  "state restored after a failed $ backtrack")
h.eq(("abc"):gsub("(c)$", "[%1]"), "ab[c]",
  "gsub captures before $ at end of subject")
h.eq(select(2, ("abc"):gsub("(c)$", "[%1]")), 1,
  "gsub captures before $ counts one match")
h.eq(("abc"):gsub("(x)$", "[%1]"), "abc",
  "gsub failed $ leaves subject unchanged")
h.eq(select(2, ("abc"):gsub("(x)$", "[%1]")), 0,
  "gsub failed $ counts no match")

-- Literal items are consumed before the dispatch switch; boundaries still
-- hand special and quantified items to the normal switch paths.
h.eq(("x42"):match("x(%d+)"), "42", "literal before class capture")
h.eq(("k1=7"):match("k(%d+)=(%d+)$"), "1", "literal and class before $")
h.eq(("ab"):match("a(b)"), "b", "literal before capture")
h.eq(("x"):match("x"), "x", "single literal")
h.eq(("x"):match("y"), nil, "single literal mismatch")
h.eq(("abX"):match("abc"), nil, "literal run mismatch before special")
h.eq(("a$b"):match("a$b"), "a$b", "non-final dollar literal in run")
h.eq(("a%b"):match("a%%b"), "a%b", "escaped percent after literal run")
h.eq(("a[b"):match("a%[b"), "a[b", "escaped bracket after literal run")
h.eq(("a.b"):match("a%.b"), "a.b", "escaped dot after literal run")
h.eq(("aa"):match("a+"), "aa", "literal followed by plus quantifier")
h.eq(("ab"):match("ab?"), "ab", "literal followed by question quantifier")
h.eq(("ab"):match("ab*"), "ab", "literal run stops before star quantifier")
h.eq(("a"):match("ab*"), "a", "star quantifier may match zero times")
h.eq(("a"):match("ab?"), "a", "optional literal may match empty")
h.eq(("aab"):match("a-b"), "aab", "literal followed by minus quantifier")
h.eq(("--x"):match("--x"), "--x", "quantifier bytes are literals in run")
h.eq(("a*b"):match("a*b"), "b", "star quantifies literal at item start")
h.eq(("ab"):match("a(b)$"), "b", "literal and capture before $")
h.eq(("ab"):match("a(b)"), "b", "literal before capture at end")

-- Depth limit is still enforced even when a trailing capture could finish
-- without a recursive call at depth < LJ_MAX_XLEVEL.
local deep_s = string.rep("a", 201)
local deep_p = string.rep("a?", 201)
local ok, err = pcall(function() return deep_s:match(deep_p) end)
h.eq(ok, false, "deep recursive pattern still raises")
h.ok(tostring(err):find("pattern too complex", 1, true) ~= nil,
  "deep recursive pattern reports pattern too complex")

h.done()
