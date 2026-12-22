-- Regression: greedy repeat capture closes that backtrack over a plain literal
-- tail (or a `$'/non-literal continuation) must keep capture values and roll
-- back pending/length state exactly, for short scalar runs, long compiled
-- class runs, nested captures, backreferences, gmatch/gsub iteration and the
-- recursive depth limit.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local match, gmatch, gsub, rep = string.match, string.gmatch, string.gsub,
  string.rep

-- Short scalar greedy runs backtracking a literal tail.
h.eq(("aaaa"):match("^(a+)a$"), "aaa",
  "short literal close retries until trailing literal matches")
h.eq(("aaab"):match("^(a+)ab$"), "aa",
  "short literal close succeeds after one byte backtracks")
h.eq(("aaa"):match("^(a+)a$"), "aa",
  "short literal close uses last matching position")
h.eq(("aaa"):match("^(a+)a"), "aa",
  "short literal close with trailing pattern end")
local la, lb = ("aaaab"):match("^(a+)a(b)$")
h.eq(la, "aaa", "short literal close reaches a following capture")
h.eq(lb, "b", "following capture after literal close succeeds")
h.eq(("aaa"):match("^(a+)b$"), nil,
  "short literal close exhausts all retry positions")
h.eq(("abcabc"):match("^(.*)abc$"), "abc",
  "dot greedy capture backtracks over a multi-byte literal tail")

-- Long subjects take the compiled class path in match()/bclass_expand().
local snake_long = "alpha_beta_gamma_delta_epsilon_zeta"
local head_long, tail_long = snake_long:match("^([%w_]+)_([%w_]+)$")
h.eq(head_long, "alpha_beta_gamma_delta_epsilon",
  "long class capture backtracks to the last underscore")
h.eq(tail_long, "zeta", "long class trailing capture keeps suffix")
local long_a = rep("a", 21)
h.eq(long_a:match("^(a+)a$"), rep("a", 20),
  "long literal run backtracks one byte for literal tail")
h.eq((rep("a", 20) .. "b"):match("^(a+)b$"), rep("a", 20),
  "long literal run closes before non-class tail")

-- Nested captures: inner retries must not disturb the enclosing capture.
local outer, inner = ("aaaaX"):match("^((a+)a)X$")
h.eq(outer, "aaaa", "nested outer capture sees backtracked literal")
h.eq(inner, "aaa", "nested inner capture restored before literal retry")
local w, x, y = ("aaaab"):match("^((a+)(a))b$")
h.eq(w, "aaaa", "nested greedy outer capture")
h.eq(x, "aaa", "nested inner capture backtracks for following literal")
h.eq(y, "a", "nested following capture gets freed byte")

-- Non-literal continuations (backreferences) must see the closed capture on
-- every retry and restore it if all positions fail.
h.eq(("abab"):match("^(ab)%1$"), "ab", "backreference after closed capture")
h.eq(("aaaa"):match("^(a+)%1$"), "aa", "greedy capture backtracks for backref")
h.eq(("aaa"):match("^(a+)%1$"), nil, "odd run fails backref continuation")
h.eq(("abac"):match("^(a)(b)%1$"), nil, "failed backref restores captures")

-- `$' endpoint retries and failed close attempts leave no pending state.
h.eq(("aaXaaa"):match("(a+)$"), "aaa", "endpoint retry finds later run")
h.eq(("aaaB"):match("(a+)C"), nil, "failed literal close returns nil")
h.eq(("aaa"):match("(a+)"), "aaa", "capture after failed close is intact")

-- gmatch/gsub repeat the same MatchState and must reset capture state.
local out, count = ("a_b,c_d_e,f_g"):gsub("([%w_]+)_([%w_]+)", "%2_%1")
h.eq(out, "b_a,e_c_d,g_f", "gsub literal tail retries across matches")
h.eq(count, 3, "gsub counts each backtracked pair")
local got = {}
for a, b in ("p_q,r_s_t,u_v"):gmatch("([%w_]+)_([%w_]+)") do
  got[#got + 1] = a .. ":" .. b
end
h.eq(table.concat(got, "/"), "p:q/r_s:t/u:v",
  "gmatch literal tail retries across yields")

-- JIT/interpreter parity for a hot loop exercising the close retry leaves.
local function scan(s)
  local n = 0
  for a, b in s:gmatch("([%w_]+)_([%w_]+)") do
    n = n + #a * 3 + #b
  end
  return n
end
local line = rep("alpha_beta_gamma delta_epsilon_zeta ", 4)
local expected = 0
for a, b in line:gmatch("([%w_]+)_([%w_]+)") do
  expected = expected + #a * 3 + #b
end
h.eq(h.jit_consistent(scan, "close-retry scan", line), expected,
  "close retry loop matches interpreter")

-- Boundary depth still reports the original recursive-pattern error.
local deep_s = rep("a", 201)
local deep_p = "(" .. rep("a?", 199) .. "a+)"
local ok, err = pcall(function() return deep_s:match(deep_p) end)
h.eq(ok, false, "deep greedy close still raises")
h.ok(tostring(err):find("pattern too complex", 1, true) ~= nil,
  "deep greedy close reports pattern too complex")

h.done()
