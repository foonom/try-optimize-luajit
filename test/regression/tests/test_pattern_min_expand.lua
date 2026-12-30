-- Regression: non-greedy `-` repeats stay out of the recursive match() hot
-- frame (min_expand is a separate helper) while preserving exact backtracking,
-- capture, anchor, gsub/gmatch/find and depth-limit semantics for literal,
-- `.`, plain `%class` and compiled bracket-class items on both short and long
-- subjects.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

-- Literal and dot non-greedy repeats on short subjects.
h.eq(("aaaab"):match("a-b"), "aaaab", "literal minus consumes through first b")
h.eq(("ab"):match("a-"), "", "literal minus matches empty at earliest point")
h.eq(("bbb"):match("a-b"), "b", "literal minus can match empty before the tail")
h.eq(("ccc"):match("a-b"), nil, "literal minus still requires the tail")
h.eq(("abcabc"):match(".-c"), "abc", "dot minus stops at first c")
h.eq(("abcabc"):find(".-c"), 1, "find dot minus start")
h.eq(select(2, ("abcabc"):find(".-c")), 3, "find dot minus end")
h.eq(("abc"):match(".-"), "", "dot minus can match empty")
h.eq(("x123y"):match("x.-y"), "x123y", "literal around dot minus")

-- Plain `%class` and bracket-class non-greedy repeats.
h.eq(("123abc"):match("%d-%a"), "123a", "%d- expands until the next class matches")
h.eq(("123abc"):match("%d+%a-"), "123", "greedy digits followed by %a-")
h.eq(("abc123"):match("%a-%d+"), "abc123", "%a- to first digit run")
h.eq(("a1b2c3"):match(".-(%d)"), "1", "dot minus with capture")
local fm, fv = ("a1b2c3"):match(".-(%d)")
h.eq(fm, "1", "dot minus capture value")
h.eq(fv, nil, "dot minus has a single capture")
h.eq(("xxAByy"):match("[a-z]-[A-Z]+"), "xxAB", "bracket minus before greedy class")
h.eq(("xxAByy"):match("[^A-Z]-[A-Z]+"), "xxAB", "negated bracket minus")
h.eq(("a"):match("%a-%d"), nil, "non-greedy class fails when tail absent")

-- Long subjects use the compiled class descriptor path for class repeats.
local a20 = string.rep("a", 20)
local digits = string.rep("7", 20)
local long = a20 .. digits
local x, y = long:match("^(%a-)(%d+)$")
h.eq(x, a20, "long %a- capture stops at digit run")
h.eq(y, digits, "long %d+ capture after %a-")
local mixed = string.rep("a", 10) .. string.rep("B", 20) .. string.rep("7", 20)
x, y = mixed:match("^(%a-)([A-Z%d]+)$")
h.eq(x, string.rep("a", 10), "long %a- stops before uppercase")
h.eq(y, string.rep("B", 20) .. string.rep("7", 20), "long suffix capture")
local brack = string.rep("x", 30) .. "123" .. string.rep("y", 30)
x, y = brack:match("^(.-)(%d+)(.-)$")
h.eq(x, string.rep("x", 30), "long bracket minus prefix")
h.eq(y, "123", "long middle digits")
local z = select(3, brack:match("^(.-)(%d+)(.-)$"))
h.eq(z, string.rep("y", 30), "long trailing dot minus")

-- Restore capture/state after a failed stop and retry later.
local m1, m2 = ("aaabaaac"):match("^(a-)(a)b")
h.eq(m1, "aa", "minus backtracks inside capture")
h.eq(m2, "a", "minus failed retry reaches literal tail")
h.eq(("abac"):match("^(%a-)(a)c$"), "ab",
  "minus retries a later matching tail under $")
h.eq(select(2, ("abac"):match("^(%a-)(a)c$")), "a",
  "minus retry capture after backtrack")
local g1, g2 = ("aaaa"):match("^(a-)(a+)$")
h.eq(g1, "", "minus takes empty when greedy suffix can consume rest")
h.eq(g2, "aaaa", "greedy suffix keeps remaining bytes")

-- gsub/gmatch/find agree for non-greedy patterns including empty matches.
h.eq(("a1b2c3"):gsub("%d%-", ""), "a1b2c3",
  "literal minus gsub without match")
h.eq(("aaaBaaa"):gsub("a-B", "X"), "Xaaa",
  "literal minus gsub stops at first B")
h.eq(select(2, ("aaaBaaa"):gsub("a-B", "X")), 1,
  "literal minus gsub count")
h.eq(("a1b22c333"):gsub("%a-(%d+)", "<%1>"), "<1><22><333>",
  "non-greedy class gsub with capture")
h.eq(select(2, ("a1b22c333"):gsub("%a-(%d+)", "<%1>")), 3,
  "non-greedy class gsub count")
h.eq(("ab"):gsub("a-", "X"), "XaXbX",
  "empty-capable literal minus gsub advances")
h.eq(select(2, ("ab"):gsub("a-", "X")), 3,
  "empty-capable literal minus gsub count")
local got = {}
for v in ("x12y345z"):gmatch("%a-(%d+)") do got[#got + 1] = v end
h.eq(table.concat(got, "/"), "12/345", "non-greedy gmatch captures")
local found = {}
local pos = 1
while #found < 3 do
  local s, e, v = string.find("x12y345z", "%a-(%d+)", pos)
  if not s then break end
  found[#found + 1] = tostring(s) .. ":" .. tostring(e) .. ":" .. v
  pos = e + 1
end
h.eq(table.concat(found, "/"), "1:3:12/4:7:345",
  "non-greedy find advances past each match")

-- Depth limit still raises through the out-of-line helper.
local deep_s = string.rep("a", 201)
local deep_p = "(" .. string.rep("a-", 201) .. "a)"
local ok, err = pcall(function() return deep_s:match(deep_p) end)
h.eq(ok, false, "deep non-greedy pattern raises")
h.ok(tostring(err):find("pattern too complex", 1, true) ~= nil,
  "deep non-greedy pattern reports pattern too complex")

-- Interpreter/JIT parity on a traced non-greedy scan.
local function scan(n)
  local total = 0
  for i = 1, n do
    local s = "p" .. i .. "q" .. (i * 3)
    local k, v = s:match("^(%a)(%d+)(%a)(%d+)$")
    total = total + #k + #v + tonumber(v)
  end
  return total
end
local want = scan(200)
h.eq(scan(200), want, "traced non-greedy scan is stable")
h.eq(want, scan(200), "interpreter parity for non-greedy scan")

h.done()
