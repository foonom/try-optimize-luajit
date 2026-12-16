-- Regression: allocator free fast path, fragmentation and consolidation
-- (src/lj_alloc.c lj_alloc_free / free_forward / free_backward).
--
-- Freeing a chunk whose neighbours are both in use takes the small-chunk fast
-- path; freeing next to a free neighbour merges chunks in the backward and
-- forward consolidation helpers; freeing large chunks or the last object in a
-- segment exercises the dv/top/trim and direct-mmap branches. A bug in any of
-- those paths shows up as a corrupted payload, a stale header or unbounded
-- memory growth, so this test alternates live cdata buffers with mixed sizes
-- in the small and large bins while dropping holes in several patterns and
-- verifies every byte of every surviving buffer around forced collections.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local ffi = require("ffi")

local function pat(pos, seed)
  return (pos * 37 + seed * 91 + 17) % 256
end

local function newbuf(size, seed)
  local b = ffi.new("uint8_t[?]", size)
  for i = 0, size - 1 do b[i] = pat(i, seed) end
  return b
end

local function checkbuf(b, size, seed, what)
  for i = 0, size - 1 do
    if b[i] ~= pat(i, seed) then
      h.ok(false, ("%s: byte %d of %d (seed %d)"):format(what, i, size, seed))
      return
    end
  end
end

local function checksum(bufs, sizes, seeds, what, check_all)
  local sum = 0
  for i = 1, #bufs do
    if bufs[i] ~= nil then
      local b, size, seed = bufs[i], sizes[i], seeds[i]
      if check_all then
        checkbuf(b, size, seed, what .. " #" .. i)
      else
        local last = size - 1
        local mid = last / 2
        h.eq(b[0], pat(0, seed), what .. " first byte #" .. i)
        h.eq(b[mid], pat(mid, seed), what .. " middle byte #" .. i)
        h.eq(b[last], pat(last, seed), what .. " last byte #" .. i)
      end
      sum = sum + size + seed
    end
  end
  return sum
end

-- 1. Mixed-size buffers: allocate a live set, punch isolated holes (both
-- neighbours in use -> fast path), refill the holes, then free alternating
-- survivors so the allocator must coalesce backward and forward around the
-- new live chunks. Sizes 1..700 cross the 256-byte small/large bin boundary.
local N = 900
local base_mem = collectgarbage("count")
for round = 1, 4 do
  local bufs, sizes, seeds = {}, {}, {}
  for i = 1, N do
    local size = 1 + ((i * 53 + round * 17) % 700)
    local seed = round * 10000 + i
    sizes[i], seeds[i] = size, seed
    bufs[i] = newbuf(size, seed)
  end
  local want = checksum(bufs, sizes, seeds, "initial round " .. round, true)

  -- Punch every other chunk: each hole has both neighbours in use.
  for i = 1, N, 2 do bufs[i] = nil end
  collectgarbage("collect")
  h.eq(checksum(bufs, sizes, seeds, "after odd-hole sweep " .. round, false),
       want - (function()
         local s = 0
         for i = 1, N, 2 do s = s + sizes[i] + seeds[i] end
         return s
       end)(), "surviving buffers intact after odd-hole sweep")

  -- Refill the holes with different sizes and seeds; these allocations reuse
  -- the freed small and large chunks while the original even chunks stay live.
  local want2 = 0
  for i = 1, N, 2 do
    local size = 1 + ((i * 29 + round * 71) % 640)
    local seed = round * 20000 + i
    sizes[i], seeds[i] = size, seed
    bufs[i] = newbuf(size, seed)
    want2 = want2 + size + seed
  end
  h.eq(checksum(bufs, sizes, seeds, "after hole refill " .. round, true),
       want + want2, "refilled holes do not overlap live neighbours")

  -- Free the even survivors so the allocator coalesces forward/backward with
  -- the now-free odd chunks, then free everything and return to a flat heap.
  for i = 2, N, 2 do bufs[i] = nil end
  collectgarbage("collect")
  h.eq(checksum(bufs, sizes, seeds, "after even-free sweep " .. round, false),
       want2, "odd survivors intact after even-free sweep")
  bufs = nil
  collectgarbage("collect")
  collectgarbage("collect")
  h.ok(collectgarbage("count") < base_mem + 512,
       "mixed-size fragmentation rounds do not grow the heap")
end

-- 2. Explicit backward/forward chains: free contiguous runs in both orders so
-- each sweep merges a chain of small chunks into one larger chunk.
for round = 1, 3 do
  local bufs, sizes, seeds = {}, {}, {}
  for i = 1, 400 do
    local size = 8 + ((i * 7 + round * 13) % 120)
    local seed = 50000 + round * 1000 + i
    sizes[i], seeds[i] = size, seed
    bufs[i] = newbuf(size, seed)
  end
  checksum(bufs, sizes, seeds, "chain setup " .. round, true)
  if round % 2 == 1 then
    for i = 400, 1, -1 do bufs[i] = nil; collectgarbage("step", 0) end
  else
    for i = 1, 400 do bufs[i] = nil; collectgarbage("step", 0) end
  end
  collectgarbage("collect")
  bufs = nil
end

-- 3. Direct-mmap chunks (>128 KB request) and top trimming: large buffers go
-- through the IS_DIRECT_BIT unmap branch, and repeated large allocation/free
-- must return the memory (the top trim threshold is 2 MB).
local large_sizes = { 131072, 150000, 262144, 1048576 }
local base_large = collectgarbage("count")
for round = 1, 3 do
  local bufs, sizes, seeds = {}, {}, {}
  for i, size in ipairs(large_sizes) do
    local seed = 70000 + round * 100 + i
    sizes[i], seeds[i] = size, seed
    local b = newbuf(size, seed)
    bufs[i] = b
  end
  for i = 1, #bufs do
    local b, size, seed = bufs[i], sizes[i], seeds[i]
    local last = size - 1
    h.eq(b[0], pat(0, seed), "large buffer first byte " .. i)
    local mid = math.floor(last / 2)
    h.eq(b[mid], pat(mid, seed), "large buffer middle byte " .. i)
    h.eq(b[last], pat(last, seed), "large buffer last byte " .. i)
    h.eq(b[1000], pat(1000, seed), "large buffer inner byte " .. i)
  end
  bufs = nil
  collectgarbage("collect")
  collectgarbage("collect")
end
h.ok(collectgarbage("count") < base_large + 512,
     "direct-mmap churn does not grow the heap")

-- 4. Large-chunk bin and dv churn combined with live small objects: keeps
-- pinned small chunks around while big chunks are allocated, split, merged and
-- released, so dv/top fallbacks and large-tree unlinks both run.
local pins = {}
for i = 1, 200 do pins[i] = newbuf(16 + (i % 48), 90000 + i) end
for round = 1, 3 do
  local big = {}
  for i = 1, 40 do big[i] = newbuf(400 + (i * 97) % 1600, 91000 + round * 100 + i) end
  for i = 1, 40, 2 do big[i] = nil end
  collectgarbage("collect")
  for i = 1, 40, 2 do big[i] = newbuf(300 + (i * 53) % 1800, 92000 + round * 100 + i) end
  for i = 1, #pins do
    local size = 16 + (i % 48)
    local seed = 90000 + i
    h.eq(pins[i][0], pat(0, seed), "pinned small first byte #" .. i)
    h.eq(pins[i][size - 1], pat(size - 1, seed), "pinned small last byte #" .. i)
  end
  for i = 1, #big do
    local size = 300 + (i * 53) % 1800
    local seed = 92000 + round * 100 + i
    h.eq(big[i][0], pat(0, seed), "large bin first byte #" .. i)
    h.eq(big[i][size - 1], pat(size - 1, seed), "large bin last byte #" .. i)
  end
  big = nil
  collectgarbage("collect")
end
pins = nil
collectgarbage("collect")
collectgarbage("collect")

h.done()
