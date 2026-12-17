-- Regression: large forward merge and in-place tree-node replacement
-- (src/lj_alloc.c).
--
-- free_forward() now replaces a leaf large-tree node in place not only when
-- it is the tree root, but also when it is an interior leaf and the merged
-- size still follows the same ancestor branch bits without matching an
-- ancestor key.  Otherwise it unlinks the old tree node and reinserts the
-- merged chunk using the already computed tree index.  lj_alloc_malloc()
-- also keeps its smallbin/dv split path in a lean leaf routine while the
-- slower bin/tree/top fallback lives in malloc_slow().
--
-- The test allocates small+large+guard runs so the large chunks are freed
-- first into large treebins with many keys in the same bin, then frees the
-- small prefix chunks so each one merges forward with a large tree node.
-- Guards and freshly reallocated large strings pin down that tree lookups
-- and merges never corrupt live data or hand back overlapping chunks.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local pats = {}
for i = 1, 26 do pats[i] = string.char(64 + i) end

local function small_len(i) return 96 + (i % 7) * 8 end
local function large_len(i, cycle) return 640 + (i % 113) * 16 + cycle * 3 end
local function guard_len(i) return 64 + ((i * 7) % 5) * 16 end

local function check_str(s, ch, n, tag)
  if type(s) ~= "string" or #s ~= n or s:byte(1) ~= ch or
     s:byte((n + 1) >> 1) ~= ch or s:byte(n) ~= ch then
    return false
  end
  return true
end

local N = 320
for cycle = 1, 4 do
  local p, q, g = {}, {}, {}
  -- Pre-size the arrays so table growth does not interleave with the
  -- string allocations used to create adjacent allocator chunks.
  for i = 1, N do p[i], q[i], g[i] = 0, 0, 0 end
  for i = 1, N do
    p[i] = string.rep(pats[1 + (i % 26)], small_len(i))
    q[i] = string.rep(pats[1 + ((i * 3) % 26)], large_len(i, cycle))
    g[i] = string.rep(pats[1 + ((i * 7) % 26)], guard_len(i))
  end

  local bad = 0
  for i = 1, N do
    if not check_str(p[i], 65 + (i % 26), small_len(i), "p") or
       not check_str(q[i], 65 + ((i * 3) % 26), large_len(i, cycle), "q") or
       not check_str(g[i], 65 + ((i * 7) % 26), guard_len(i), "g") then
      bad = bad + 1
    end
  end
  h.eq(bad, 0, "forward tree cycle " .. cycle .. ": initial runs intact")

  -- Free all large middle chunks first: adjacent p/g live chunks keep each
  -- one isolated, so they populate large treebins as tree nodes (including
  -- duplicate keys and interior leaves).
  for i = 1, N do q[i] = nil end
  collectgarbage("collect")

  bad = 0
  for i = 1, N do
    if not check_str(p[i], 65 + (i % 26), small_len(i), "p") or
       not check_str(g[i], 65 + ((i * 7) % 26), guard_len(i), "g") then
      bad = bad + 1
    end
  end
  h.eq(bad, 0, "forward tree cycle " .. cycle .. ": guards survive large frees")

  -- Free the small prefix chunks: each merges forward with its neighbouring
  -- large free tree node, exercising both same-bin in-place replacement and
  -- unlink/reinsert fallback when the merged key changes branch or treebin.
  for i = 1, N do p[i] = nil end
  collectgarbage("collect")

  bad = 0
  for i = 1, N do
    if not check_str(g[i], 65 + ((i * 7) % 26), guard_len(i), "g") then
      bad = bad + 1
    end
  end
  h.eq(bad, 0, "forward tree cycle " .. cycle .. ": guards survive merge")

  -- Reallocate across the merged size ranges (including split fits from
  -- tmalloc_large) and verify neither old guards nor new strings overlap.
  local r = {}
  for i = 1, N do r[i] = 0 end
  for i = 1, N do
    local n = 736 + ((i * 11) % 131) * 16 + cycle
    r[i] = string.rep(pats[1 + ((i * 5) % 26)], n)
  end
  bad = 0
  for i = 1, N do
    local n = 736 + ((i * 11) % 131) * 16 + cycle
    if not check_str(r[i], 65 + ((i * 5) % 26), n, "r") or
       not check_str(g[i], 65 + ((i * 7) % 26), guard_len(i), "g") then
      bad = bad + 1
    end
  end
  h.eq(bad, 0, "forward tree cycle " .. cycle .. ": reallocation intact")

  r = nil
  g = nil
  collectgarbage("collect")
end

local mem = collectgarbage("count")
h.ok(mem < 8192, "forward tree merge churn stays memory-bounded")
h.done()
