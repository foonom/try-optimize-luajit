-- Regression: pipelined sweep of long mixed live/dead GC and string chains.
--
-- gc_sweep()/gc_sweepstr() now prefetch the next GCobj while sweeping a long
-- linked list of objects or a string intern chain.  These checks pin the
-- observable behavior around those sweeps:
--  * alternating live and dead tables, closures and unique strings survive
--    or get collected correctly across full and incremental cycles;
--  * weak-value entries pointing at swept objects are cleared while live
--    references and interned strings stay intact;
--  * dropped coroutines' open upvalues are swept without corrupting live
--    coroutines sharing open upvalues;
--  * userdata finalizers run exactly once for swept objects;
--  * repeated churn stays memory-bounded and gives identical JIT results.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function make_live(i)
  local key = "live:" .. i .. ":" .. (i * 7919)
  return {i, i + 1, key, ["k" .. i] = {i, key}}
end

local N = 1200
local function build_mixed()
  local live = {}
  local weak = setmetatable({}, {__mode = "v"})
  for i = 1, N do
    live[i] = make_live(i)
    weak[i] = {i, i * 3, "weak:" .. i}
    local dead = {i, "dead:" .. i .. ":" .. (i * 31)}
    dead.fn = function() return dead[1] end
  end
  return live, weak
end
local live, weak = build_mixed()

collectgarbage("step", 1)
collectgarbage("collect")
h.eq(collectgarbage("isrunning"), true, "GC is running after explicit collect")

local function verify_live(live, first, last, tag)
  local bad = 0
  for i = first, last do
    local t = live[i]
    if not t then
      bad = bad + 1
    else
      local key = "live:" .. i .. ":" .. (i * 7919)
      local kh = t["k" .. i]
      if t[1] ~= i or t[2] ~= i + 1 or t[3] ~= key or
         not kh or kh[1] ~= i or kh[2] ~= key then
        bad = bad + 1
      end
    end
  end
  h.eq(bad, 0, tag)
end
verify_live(live, 1, N, "mixed live/dead list survives sweep")

local weak_left = 0
for i = 1, N do
  if weak[i] ~= nil then weak_left = weak_left + 1 end
end
h.eq(weak_left, 0, "weak values in swept mixed list are cleared")

-- Replace most live entries in alternating order, dropping a quarter of the
-- old ones and interleaving fresh dead objects/strings into the GC and intern
-- chains.
collectgarbage("collect")
local base_mem = collectgarbage("count")
for round = 1, 5 do
  for i = 1, N do
    if i % 4 == round % 4 then
      live[i] = nil
    else
      live[i] = make_live(i + round * N)
    end
    weak[i] = {round, i}
    local junk = {round, i, "junk:" .. round .. ":" .. i}
    junk.keep = function() return junk[2] end
  end
  collectgarbage("step", 1)
  collectgarbage("collect")
  local bad = 0
  for i = 1, N do
    if i % 4 == round % 4 then
      if live[i] ~= nil then bad = bad + 1 end
    else
      local t = live[i]
      local idx = i + round * N
      if not t or t[1] ~= idx or t[2] ~= idx + 1 or
         t[3] ~= ("live:" .. idx .. ":" .. (idx * 7919)) then
        bad = bad + 1
      end
    end
  end
  h.eq(bad, 0, "alternating live/dead churn round " .. round)
end
local end_mem = collectgarbage("count")
h.ok(end_mem < base_mem + 1024, "sweep churn stays memory-bounded")

-- Threads hold their open upvalues on a secondary chain swept recursively by
-- gc_sweep(); dropping half the coroutines must not disturb the survivors.
local cos = {}
for i = 1, 48 do
  local co = coroutine.create(function()
    local v = "co:" .. i
    coroutine.yield(function() return v end)
    v = v .. ":resumed"
    return function() return v end
  end)
  local ok, first_fn = coroutine.resume(co)
  h.ok(ok and type(first_fn) == "function", "coroutine yielded closure " .. i)
  cos[i] = {co = co, first = first_fn}
end
for i = 2, 48, 2 do cos[i] = nil end
collectgarbage("collect")
local co_bad = 0
for i = 1, 48, 2 do
  local ok, second_fn = coroutine.resume(cos[i].co)
  if not (ok and type(second_fn) == "function" and
          second_fn() == "co:" .. i .. ":resumed" and
          cos[i].first() == "co:" .. i .. ":resumed") then
    co_bad = co_bad + 1
  end
end
h.eq(co_bad, 0, "surviving coroutine open upvalues after swept drops")
cos = nil
collectgarbage("collect")

-- Finalizers on swept userdata objects still run once each.
local finalized = 0
local function make_finalizers(n)
  local list = {}
  for i = 1, n do
    local u = newproxy(true)
    getmetatable(u).__gc = function() finalized = finalized + 1 end
    list[i] = u
  end
  return list
end
local keep_fin = make_finalizers(24)
local drop_fin = make_finalizers(24)
drop_fin = nil
collectgarbage("collect")
collectgarbage("collect")
h.eq(finalized, 24, "dropped userdata finalizers run once after sweep")
keep_fin = nil
collectgarbage("collect")
collectgarbage("collect")
h.eq(finalized, 48, "retained userdata finalizers run after release")

-- Interpreter/JIT parity for the mixed churn path.
local function sweep_sum(n)
  local keep = {}
  local weakm = setmetatable({}, {__mode = "v"})
  local s = 0
  for i = 1, n do
    local t = {i, "s" .. i, {i, i + 1}}
    keep[i % 65] = t
    weakm[i % 33] = t
    s = s + t[1] + #t[2] + t[3][2]
    if i % 97 == 0 then collectgarbage("step", 1) end
  end
  collectgarbage("collect")
  for i = 0, 64 do
    local t = keep[i]
    if t then s = s + t[1] end
  end
  return s
end
local sum = h.jit_consistent(sweep_sum, "sweep_sum", 500)
h.eq(sum, sweep_sum(500), "sweep_sum is deterministic")
h.ok(sum > 0, "sweep_sum produced its checksum")

h.done()
