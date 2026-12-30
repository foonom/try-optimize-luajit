-- Regression: identifier/keyword lexing slices buffered source directly and
-- classifies reserved words before interning. Keyword token values, soft
-- keywords used as names, streamed reader chunk boundaries, buffer-end
-- identifiers, error token names and string anchoring must stay exact.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local concat, rep = table.concat, string.rep

local function run(src, name)
  local f, err = loadstring(src, "=" .. (name or "chunk"))
  h.ok(f, "loads " .. (name or "chunk") .. ": " .. tostring(err))
  if f then return f() end
end

-- Every hard keyword and the reserved soft-keyword statements parse and run.
local keyword_cases = {
  { "return 1 and 2", 2 },
  { "for i=1,3 do if i==2 then break end end return 2", 2 },
  { "local x=0 do x=1 end return x", 1 },
  { "if false then return 0 else return 1 end", 1 },
  { "local x=2 if x==1 then return 0 elseif x==2 then return 2 else return 3 end", 2 },
  { "do return 1 end", 1 },
  { "return false", false },
  { "local s=0 for i=1,4 do s=s+i end return s", 10 },
  { "function f() return 7 end return f()", 7 },
  { "if true then return 1 end", 1 },
  { "local s=0 for _,v in ipairs({3,4}) do s=s+v end return s", 7 },
  { "local x=5 return x", 5 },
  { "return nil == nil", true },
  { "return not false", true },
  { "return false or 3", 3 },
  { "local i=0 repeat i=i+1 until i==3 return i", 3 },
  { "return 4", 4 },
  { "if true then return 5 end", 5 },
  { "return true", true },
  { "local i=0 while i<3 do i=i+1 end return i", 3 },
}
for i, case in ipairs(keyword_cases) do
  h.eq(run(case[1], "kw" .. i), case[2], "keyword case " .. i)
end

-- Soft keywords keep their string token value when used as names.
h.eq(run("local goto, continue, const = 1, 2, 3 " ..
         "return goto*100+continue*10+const", "soft"), 123,
  "soft keywords retain token values as names")
h.eq(run("const x = 7 return x", "const"), 7, "const declaration")
h.eq(run("local x=0 for i=1,5 do if i==2 then continue end x=x+i end " ..
         "return x", "continue"), 13, "continue statement")
h.eq(run("local x=0 goto skip x=1 ::skip:: return x", "goto"), 0,
  "goto and label statements")

-- Non-keywords with keyword prefixes, suffixes and lookalike spellings.
local names = {
  "andx", "end_", "function1", "iff", "in_", "local2", "nil_", "truex",
  "elseifx", "continuex", "constant", "goto1", "while_", "brake", "and_and",
  "_end", "x_and", "for2", "oror", "notnil", "dofile", "ifelse", "repeat1",
  "return2", "until3", "whiles", "_", "_1", "a1_b2",
}
for i, name in ipairs(names) do
  h.eq(run("local " .. name .. " = " .. i .. " return " .. name,
           "name" .. i), i, "identifier not keyword: " .. name)
end

-- Long identifiers, including one ending exactly at the input-buffer end.
for _, n in ipairs({ 16, 32, 64, 128, 200 }) do
  local name = rep("v", n)
  h.eq(run("local " .. name .. "=9 return " .. name, "long" .. n), 9,
    "long identifier length " .. n)
end
h.eq(run("local alpha = 13 return alpha", "endident"), 13,
  "identifier at source buffer end")

-- A streaming reader can split tokens and identifiers across chunks; every
-- split must take the fallback copying path and produce the same result.
local stream_src = [[
local alpha_1, beta2, functionx = 3, 4, 5
local continue, goto, const = 6, 7, 8
local function compute(and_, for2, local3)
  if and_ and for2 then
    for i = 1, local3 do alpha_1 = alpha_1 + i end
  elseif not for2 then
    while alpha_1 < 100 do alpha_1 = alpha_1 + 2 end
  end
  return alpha_1, beta2, functionx, continue, goto, const
end
local a, b, c, d, e, f = compute(true, 1, 4)
return a * 100000 + b * 10000 + c * 1000 + d * 100 + e * 10 + f
]]
local expected
local function parse_stream(step)
  local i = 0
  local f, err = load(function()
    if i >= #stream_src then return nil end
    local part = stream_src:sub(i + 1, i + step)
    i = i + step
    return part
  end, "=stream")
  h.ok(f, "streamed source loads at step " .. step .. ": " .. tostring(err))
  if f then return f() end
end
expected = parse_stream(#stream_src)
h.eq(expected, 1345678, "streamed source checksum")
for step = 1, 19 do
  h.eq(parse_stream(step), expected, "streamed reader step " .. step)
end

-- Keyword-shaped string constants stay anchored across repeated parses and GC.
local anchor_src =
  'local t = { ["end"]="local", ["while"]="function", ' ..
  '["goto"]="return", x="if" } ' ..
  'return t["end"]..t["while"]..t["goto"]..t.x'
for i = 1, 80 do
  local f = assert(loadstring(anchor_src, "=anchor"))
  h.eq(f(), "localfunctionreturnif", "keyword-shaped string constants " .. i)
  if i % 8 == 0 then collectgarbage() end
end

-- Parser diagnostics still name the offending identifier token.
local bad, err = loadstring("return 1 foo bar", "=errtok")
h.eq(bad, nil, "syntax error at identifier")
h.ok(type(err) == "string" and err:find("near 'foo'", 1, true) ~= nil,
  "error names the identifier token: " .. tostring(err))
bad, err = loadstring("local x = 1 local = 2", "=errtok2")
h.eq(bad, nil, "syntax error after keyword")
h.ok(type(err) == "string" and
  err:find("expected near '='", 1, true) ~= nil,
  "error reports keyword and token: " .. tostring(err))

-- Repeated parsing from JIT-compiled and interpreter callers agrees.
local function work(n)
  local sum = 0
  for i = 1, n do
    local f = assert(loadstring(
      "local x, y = " .. i .. ", 2 return x + y * 3"))
    sum = sum + f()
  end
  return sum
end
local expected_sum = 0
for i = 1, 60 do expected_sum = expected_sum + i + 6 end
h.eq(h.jit_consistent(work, "parse loop", 60), expected_sum,
  "parse loop matches interpreter")

h.done()
