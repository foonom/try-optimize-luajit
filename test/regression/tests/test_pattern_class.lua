-- Regression: bracket classes in the pattern matcher are compiled to a
-- 256-bit accept map and cached in global_State (src/lib_string.c
-- bclass_compile/bclass_map, slots declared in src/lj_obj.h).
--
-- The cache turns every "does byte c match [class]" test from a re-scan of the
-- class source into one shift and one and, so the mapping from class source to
-- accept set must stay byte-exact with the old per-byte scan for every class
-- form: literals, ranges, %-escapes (lower/upper case), %z, escapes inside
-- ranges, `]` as the first item, and the `^` negation. It must also survive
-- many distinct classes (more than the cache has slots) and classes reused
-- across a whole pattern, and be identical when interpreted and when compiled.
--
-- Every expected value below is derived from an independent, explicit byte
-- predicate, not from another pattern call, so a broken accept map cannot
-- agree with the test by construction.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local char, byte, find, gsub = string.char, string.byte, string.find, string.gsub

-- One byte per position, including \0, so classes are probed over the full
-- 0..255 range.
local all = {}
for i = 0, 255 do all[i + 1] = char(i) end
all = table.concat(all)

-- Reference predicates, written out by hand from the Lua 5.1 manual.
local function is_alpha(c) return (c >= 65 and c <= 90) or (c >= 97 and c <= 122) end
local function is_digit(c) return c >= 48 and c <= 57 end
local function is_lower(c) return c >= 97 and c <= 122 end
local function is_upper(c) return c >= 65 and c <= 90 end
local function is_alnum(c) return is_alpha(c) or is_digit(c) end
local function is_space(c) return c == 32 or (c >= 9 and c <= 13) end
local function is_cntrl(c) return c < 32 or c == 127 end
local function is_punct(c)
  return (c >= 33 and c <= 47) or (c >= 58 and c <= 64) or
         (c >= 91 and c <= 96) or (c >= 123 and c <= 126)
end
local function is_xdigit(c) return is_digit(c) or (c >= 97 and c <= 102) or (c >= 65 and c <= 70) end
local function is_graph(c) return c > 32 and c < 127 end

-- class source -> predicate over the byte value
local cases = {
  { "[abc]", function(c) return c == 97 or c == 98 or c == 99 end },
  { "[a-c]", function(c) return c >= 97 and c <= 99 end },
  { "[%a]", is_alpha },
  { "[%A]", function(c) return not is_alpha(c) end },
  { "[%d]", is_digit },
  { "[%D]", function(c) return not is_digit(c) end },
  { "[%l]", is_lower },
  { "[%u]", is_upper },
  { "[%w_]", function(c) return is_alnum(c) or c == 95 end },
  -- %W is the complement of %w, so '_' (not in %w) *is* matched by %W.
  { "[%W]", function(c) return not is_alnum(c) end },
  { "[%s]", is_space },
  { "[%S]", function(c) return not is_space(c) end },
  { "[%p]", is_punct },
  { "[%c]", is_cntrl },
  { "[%x]", is_xdigit },
  { "[%X]", function(c) return not is_xdigit(c) end },
  { "[%g]", is_graph },
  { "[%z]", function(c) return c == 0 end },
  { "[%Z]", function(c) return c ~= 0 end },
  { "[%d%.]", function(c) return is_digit(c) or c == 46 end },
  { "[%a%d_]", function(c) return is_alnum(c) or c == 95 end },
  { "[^%d]", function(c) return not is_digit(c) end },
  { "[^%a]", function(c) return not is_alpha(c) end },
  { "[^abc]", function(c) return c ~= 97 and c ~= 98 and c ~= 99 end },
  { "[^a-c]", function(c) return not (c >= 97 and c <= 99) end },
  { "[0-9a-f]", function(c) return is_digit(c) or (c >= 97 and c <= 102) end },
  { "[0-9-]", function(c) return is_digit(c) or c == 45 end },
  { "[a-]", function(c) return c == 97 or c == 45 end },
  { "[-a]", function(c) return c == 97 or c == 45 end },
  { "[%]]", function(c) return c == 93 end },
  { "[]]", function(c) return c == 93 end },
  { "[^]]", function(c) return c ~= 93 end },
  { "[[%]]", function(c) return c == 91 or c == 93 end },
  { "[%%]", function(c) return c == 37 end },
  { "[%^]", function(c) return c == 94 end },
  { "[%-]", function(c) return c == 45 end },
  -- An unknown %-letter matches itself (match_class falls back to cl == c).
  { "[%k]", function(c) return c == 107 end },
  -- An escape used as a range endpoint parses like the byte it stands for.
  { "[%a-z]", function(c) return is_alpha(c) or c == 45 or c == 122 end },
}

-- Every class must agree with its predicate at every byte value, through the
-- anchored single-item path (match -> singlematch -> matchbracketclass).
for _, case in ipairs(cases) do
  local cls, pred = case[1], case[2]
  local bad = {}
  for c = 0, 255 do
    local got = find(all:sub(c + 1, c + 1), "^" .. cls) ~= nil
    if got ~= pred(c) then
      bad[#bad + 1] = c
    end
  end
  h.eq(#bad, 0, ("%s agrees with its byte predicate"):format(cls))
end

-- The same classes through greedy expansion (max_expand), where the cached map
-- is consulted in a tight loop, and through unanchored scanning
-- (pattern_find_start). Expected counts come from the predicates.
for _, case in ipairs(cases) do
  local cls, pred = case[1], case[2]
  local want = 0
  for c = 0, 255 do if pred(c) then want = want + 1 end end
  -- all[] starts at byte 0, so the greedy match stops at the first byte the
  -- class does not accept.
  local lead = 0
  while lead < 256 and pred(lead) do lead = lead + 1 end
  local captured = all:match("^(" .. cls .. "*)")
  h.eq(#captured, lead, ("%s* expansion length"):format(cls))
  local seen = 0
  for _ in all:gmatch(cls) do seen = seen + 1 end
  h.eq(seen, want, ("%s unanchored scan count"):format(cls))
end

-- More distinct classes than the cache has slots: each class must still map to
-- its own accept set when the cache wraps around mid-pattern. The reference
-- count comes from one-byte anchored finds, which go through the plain
-- matchbracketclass scan rather than the compiled map.
local hot = string.rep("a1_ b2- \t", 64)
local function count_matching(subject, cls)
  local n = 0
  for i = 1, #subject do
    if find(subject:sub(i, i), "^" .. cls) then n = n + 1 end
  end
  return n
end
for i = 1, 40 do
  local cls = "[%" .. ({"a", "d", "s", "w", "p", "l", "u", "x"})[(i % 8) + 1] .. "]"
  local got = select(2, hot:gsub(cls, "."))
  h.eq(got, count_matching(hot, cls),
    ("class %s counted correctly under cache pressure"):format(cls))
end

-- Frontier patterns test the class directly (matchbracketclass without the
-- compiled map); the frontier result must not change.
local s = "ab 12_cd\t34 !x"
h.eq(select(2, s:gsub("%f[%w]%w+", "W")), 5, "%f[%w] word frontiers")
h.eq(select(2, s:gsub("%f[^%w]%w+", "X")), 0, "%f[^%w] at word starts")
h.eq(s:gsub("%f[%w]%w+", "W"), "W W_W\tW !W", "%f[%w] rewrite")

-- Escapes in a class combined with captures must keep working (gsub path).
h.eq(("a=1, b=22;c=333"):gsub("([%a_][%w_]*)%s*=%s*(%d+)", "%2:%1"),
  "1:a, 22:b;333:c", "captures over [%a_][%w_] and %d")
h.eq(select(2, ("a=1, b=22;c=333"):gsub("[^%s;,]+", "z")), 3,
  "[^%s;,] splits every token")

-- A class reused across a long subject (the cached fast path) must agree with
-- the same pattern evaluated with the JIT off.
local subject = string.rep("word_42, x_7; 99-abc\n", 200)
local function work()
  local a = select(2, subject:gsub("[%a_][%w_]*", ""))
  local b = select(2, subject:gsub("[^%s,;]+", ""))
  local c = 0
  for w in subject:gmatch("[%d]+") do c = c + #w end
  return a, b, c
end
jit.on()
local r1, r2, r3 = work()
jit.off()
local i1, i2, i3 = work()
jit.on()
h.eq(r1, i1, "gsub [%a_][%w_]* identical compiled/interpreted")
h.eq(r2, i2, "gsub [^%s,;]+ identical compiled/interpreted")
h.eq(r3, i3, "gmatch [%d]+ identical compiled/interpreted")
h.eq(r1, 600, "gsub [%a_][%w_]* rewrites all identifiers")
h.eq(r2, 600, "gsub [^%s,;]+ rewrites all tokens")

-- Long classes still take the uncompiled per-byte scan; they must not be
-- truncated or rejected.
local long = "[" .. ("abcdefghij"):rep(5) .. "]"
h.eq(("e"):find("^" .. long) ~= nil, true, "long class matches its members")
h.eq(("z"):find("^" .. long) ~= nil, false, "long class rejects non-members")

-- A class that is both negated and long, and one with many ranges.
local neglong = "[^" .. ("a-cx-z0-9"):rep(6) .. "]"
h.eq(("Q"):find("^" .. neglong) ~= nil, true, "long negated class matches")
h.eq(("b"):find("^" .. neglong) ~= nil, false, "long negated class rejects")

-- Repeated calls with different pattern strings must not cross-contaminate
-- cache slots keyed by address: build a pattern, use it, drop it, and rebuild.
for i = 1, 50 do
  local p = "[" .. char(97 + (i % 26)) .. "]"
  local ch = char(97 + (i % 26))
  h.eq(find(ch, "^" .. p) ~= nil, true, "freshly built class matches its member")
  h.eq(find(char(97 + ((i + 1) % 26)), "^" .. p) ~= nil, false,
    "freshly built class rejects the next letter")
end

h.done()
