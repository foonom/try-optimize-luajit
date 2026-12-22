-- Regression: compiled bracket/class descriptors handle short subject
-- remainders below LJ_PCLASS_MINSCAN in match(). Captures such as [^,]* and
-- %a+ on short strings must agree byte-for-byte with the general matcher for
-- every quantifier, keep long-class fallback and malformed-pattern errors,
-- and survive cache eviction across many distinct classes.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function caps(...)
  return {n = select("#", ...), ...}
end

-- Short captures (subject shorter than LJ_PCLASS_MINSCAN) for greedy,
-- non-greedy, optional and unquantified class items.
local cases = {
  {"ab,cd", "^([^,]*),([^,]*)$", "ab", "cd"},
  {"abc,", "^([^,]*),(.*)$", "abc", ""},
  {",xyz", "^([^,]*),(.*)$", "", "xyz"},
  {"foo bar", "^(%a+) (%a+)$", "foo", "bar"},
  {"key=42", "^(%a+)=(%d+)$", "key", "42"},
  {"a1b2c3", "^(%a-)(%d+)", "a", "1"},
  {"a1b2c3", "^.-(%d)", "1"},
  {"abc123", "^(%a+)(%d+)$", "abc", "123"},
  {"123abc", "^(%d+)(%a+)$", "123", "abc"},
  {"aab", "^a?aa?b", "aab"},
  {"ab", "^a?b", "ab"},
  {"xyz", "^a*b?(%a+)$", "xyz"},
  {"foo=9", "^([%a_][%w_]*)=(%d+)$", "foo", "9"},
  {"A_1", "^([%w_]+)$", "A_1"},
  {"a,b,c,d", "^([^,]*),([^,]*),([^,]*),(%a)$", "a", "b", "c", "d"},
}
local ncap = {1, 2, 2, 2, 2, 2, 1, 2, 2, 1, 1, 1, 2, 1, 4}

for i, c in ipairs(cases) do
  local s, pat = c[1], c[2]
  local got = caps(s:match(pat))
  for j = 1, ncap[i] do
    h.eq(got[j], c[j + 2], "case " .. i .. " capture " .. j)
  end
end

-- Boundary around the old 16-byte minimum scan threshold: runs that start
-- with plenty of subject left and runs that finish in a short remainder must
-- select the same bytes.
for n = 1, 30 do
  local a = string.rep("a", n)
  local b = string.rep("b", n % 7 + 1)
  local s = a .. "," .. b
  local x, y = s:match("^([^,]*),([^,]*)$")
  h.eq(x, a, "comma capture prefix length " .. n)
  h.eq(y, b, "comma capture suffix length " .. n)
  local p, q = s:match("^(%a+),(%a+)$")
  h.eq(p, a, "alpha capture prefix length " .. n)
  h.eq(q, b, "alpha capture suffix length " .. n)
end

-- Greedy/backtracking and capture close through compiled short remainders.
h.eq(("abcabc"):match("(.-)c"), "ab", "non-greedy dot capture")
h.eq(("aaab"):match("^(a*)(a)b$"), "aa", "greedy backtrack capture head")
h.eq(select(2, ("aaab"):match("^(a*)(a)b$")), "a",
  "greedy backtrack capture tail")
h.eq(("a1b22c333"):gsub("%a-(%d+)", "<%1>"), "<1><22><333>",
  "short non-greedy gsub captures")
local sum = 0
for k, v in ("a=1,b=22,c=333"):gmatch("(%a+)=(%d+)") do
  sum = sum + #k + #v + tonumber(v)
end
h.eq(sum, 1 + 1 + 1 + 1 + 2 + 22 + 1 + 3 + 333,
  "short gmatch captures with quantifiers")

-- A bracket class longer than LJ_PCLASS_MAXSRC stays on the plain fallback.
local longcls = "[abcdefghijklmnop]"
h.eq(("nope"):match("^(" .. longcls .. "+)$"), "nope",
  "long bracket class short subject")
h.eq(("nope"):match("^(" .. longcls .. "*)$"), "nope",
  "long bracket class star short subject")
h.eq(("nopez"):match("^(" .. longcls .. "+)$"), nil,
  "long bracket class rejects outside byte")
h.eq(("nopez"):match("^(" .. longcls .. "+)z$"), "nope",
  "long bracket class captures accepted byte")
h.eq(("p1"):match("^(" .. longcls .. "+)1$"), "p",
  "long bracket class capture before trailing literal")

-- Many distinct classes on short subjects exercise the descriptor cache
-- wrap-around path used by the short-remainder branch.
local classes = {
  {"[a-c]+", "abcabc"}, {"[^a-c]+", "xyz"}, {"%a+", "abcXYZ"},
  {"%d+", "0123456789"}, {"%x+", "deadBEEF"}, {"%w+", "a_1B2"},
  {"%s+", " \t\n"}, {"%p+", "!?#"}, {"[0-9a-f]+", "12af"}, {"[^%d]+", "ab_c"},
}
for rep = 1, 4 do
  for _, c in ipairs(classes) do
    local got = c[2]:match("^(" .. c[1] .. ")$")
    if string.find(c[2], "^" .. c[1] .. "$") then
      h.ok(got ~= nil, "cache wrap match " .. c[1] .. " rep " .. rep)
    else
      h.ok(got == nil, "cache wrap reject " .. c[1] .. " rep " .. rep)
    end
  end
end

-- Malformed class forms still raise the same pattern errors from the
-- compiled-descriptor lookup path on short subjects.
local function err(pat)
  local ok, e = pcall(string.match, "ab", pat)
  h.eq(ok, false, "malformed pattern raises: " .. pat)
  return tostring(e)
end
h.ok(err("[abc"):find("missing ']'", 1, true) ~= nil,
  "unterminated bracket class error")
h.ok(err("%"):find("ends with '%'", 1, true) ~= nil,
  "trailing escape error")

-- Traced loop over short-string captures has interpreter/JIT parity.
local function scan(n)
  local total = 0
  for i = 1, n do
    local s = "k" .. i .. "=" .. (i * 7)
    local k, v = s:match("^([^=]*)=([^=]*)$")
    total = total + #k + #v + tonumber(v)
  end
  return total
end
h.jit_consistent(scan, "short capture scan", 200)

h.done()
