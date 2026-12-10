-- Standard algorithm microbenchmarks: sieve, sort, matrix multiply and search.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")

local function sieve(n)
  local composite = {}
  local count = 0
  for i = 2, n do
    if not composite[i] then
      count = count + 1
      for j = i * i, n, i do composite[j] = true end
    end
  end
  return count
end

local function quicksort(t, lo, hi)
  if lo >= hi then return end
  local pivot = t[(lo + hi) >> 1]
  local i, j = lo, hi
  while i <= j do
    while t[i] < pivot do i = i + 1 end
    while t[j] > pivot do j = j - 1 end
    if i <= j then
      t[i], t[j] = t[j], t[i]
      i, j = i + 1, j - 1
    end
  end
  quicksort(t, lo, j)
  quicksort(t, i, hi)
end

local function sort_sum(n)
  local t = {}
  local x = 12345
  for i = 1, n do
    x = (x * 1103515245 + 12345) % 2147483648
    t[i] = x
  end
  quicksort(t, 1, n)
  local s = 0
  for i = 1, n do s = s + t[i] end
  return s
end

local function fib_sum(rounds)
  local s = 0
  for _ = 1, rounds do
    local a, c = 0, 1
    for _ = 1, 50 do a, c = c, a + c end
    s = (s + a) % 1000000000
  end
  return s
end

local function matmul(n)
  local a, c = {}, {}
  for i = 1, n do
    a[i], c[i] = {}, {}
    for j = 1, n do a[i][j] = (i + j) % 7 end
  end
  for i = 1, n do
    for j = 1, n do
      local s = 0
      for k = 1, n do s = s + a[i][k] * a[k][j] end
      c[i][j] = s
    end
  end
  return c[1][1] + c[n][n]
end

local function search_count(n, searches)
  local t = {}
  for i = 1, n do t[i] = i * 2 end
  local hits = 0
  for i = 1, searches do
    local want = (i * 7919) % (n * 2)
    local lo, hi = 1, n
    while lo <= hi do
      local mid = (lo + hi) >> 1
      if t[mid] == want then hits = hits + 1 break
      elseif t[mid] < want then lo = mid + 1
      else hi = mid - 1 end
    end
  end
  return hits
end

b.run("algorithms/sieve", 216816, function() return sieve(3000000) end)
b.run("algorithms/quicksort", 106426113807872, function() return sort_sum(100000) end)
b.run("algorithms/fib", 25000000, function() return fib_sum(1000000) end)
b.run("algorithms/matmul", 5212, function() return matmul(200) end)
b.run("algorithms/search", 59994, function() return search_count(10000, 120000) end)
