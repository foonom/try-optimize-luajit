-- Regression: buffer-chain length and constant byte loads through `%c`.
--
-- A width-padded `%c` conversion in string.format() is recorded as
-- IRCALL_lj_strfmt_putfchar(). The buffer-chain folds now know its static
-- length and byte layout, so `#out` and constant `string.byte(out, k)` loads
-- fold straight to constants/masked operands and the dead buffer chain can be
-- removed. These assertions pin the exact padding/content rules (right/left
-- alignment, ignored flags, byte truncation) and that the JIT leaves no
-- format buffer chain in a length+edge-byte loop.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function char_model(spec, width, left, c)
  local ch = string.char(c % 256)
  local pad = string.rep(" ", width > 1 and width - 1 or 0)
  return left and (ch .. pad) or (pad .. ch)
end

local specs = {
  { "%c", 1, false }, { "%1c", 1, false }, { "%3c", 3, false },
  { "%-3c", 3, true }, { "%5c", 5, false }, { "%-5c", 5, true },
  { "%03c", 3, false }, { "%+3c", 3, false },
}
local bad = 0
for _, sp in ipairs(specs) do
  for _, v in ipairs({0, 1, 65, 126, 255, 256, 257, -1, -65, 0x12345678}) do
    if string.format(sp[1], v) ~= char_model(sp[1], sp[2], sp[3], v) then
      bad = bad + 1
    end
  end
end
h.eq(bad, 0, "width-padded %c matches the padding/truncation model")

local function char_len(rounds)
  local s = 0
  for i = 1, rounds do
    s = s + #string.format("%c%3c", 65 + i % 26, 48 + i % 10)
  end
  return s
end
h.eq(char_len(10), 40, "plain + width-3 char length is 4")
h.eq(h.jit_consistent(char_len, "char_len", 500), 4 * 500,
  "length-only loop: JIT result matches the interpreter")

local function char_bytes(rounds)
  local s = 0
  for i = 1, rounds do
    local out = string.format("%c%3c", 65 + i % 26, 48 + i % 10)
    s = s + #out + out:byte(1) + out:byte(2) + out:byte(3) +
        out:byte(4) + out:byte(-1)
  end
  return s
end

local function char_bytes_model(rounds)
  local s = 0
  for i = 1, rounds do
    local a, b = 65 + i % 26, 48 + i % 10
    s = s + 4 + a + 32 + 32 + b + b
  end
  return s
end
h.eq(h.jit_consistent(char_bytes, "char_bytes", 500),
  char_bytes_model(500), "constant byte loads: JIT result matches model")

local function left_bytes(rounds)
  local s = 0
  for i = 1, rounds do
    local out = string.format("%-4c|", 65 + i % 26)
    s = s + #out + out:byte(1) + out:byte(2) + out:byte(3) +
        out:byte(4) + out:byte(5)
  end
  return s
end

local function left_bytes_model(rounds)
  local s = 0
  for i = 1, rounds do
    s = s + 5 + (65 + i % 26) + 32 + 32 + 32 + 124
  end
  return s
end
h.eq(h.jit_consistent(left_bytes, "left_bytes", 500),
  left_bytes_model(500), "left-aligned padding bytes match model")

-- The result string itself must stay live and correct when it escapes.
local function escaped(rounds)
  local s = 0
  for i = 1, rounds do
    local out = string.format("[%5c]", 65 + i % 26)
    s = s + #out + out:byte(1) + out:byte(-1)
    if i % 11 == 0 then s = s + #(out .. "!") end
  end
  return s
end
local function escaped_model(rounds)
  local s = 0
  for i = 1, rounds do
    s = s + 7 + 91 + 93
    if i % 11 == 0 then s = s + 8 end
  end
  return s
end
h.eq(h.jit_consistent(escaped, "escaped", 500), escaped_model(500),
  "escaped/concatenated %5c result keeps JIT parity")

-- IR contract: a loop observing only #out and constant bytes must fully fold
-- the format chain (no buffer ops, putfchar call or XLOAD left in the trace).
local function load_vmdef()
  local exe = arg and arg[-1]
  local bindir = exe and exe:match("^(.*)[/\\]")
  local paths = { dir .. "/../../../src/jit/vmdef.lua" }
  if bindir then table.insert(paths, 1, bindir .. "/jit/vmdef.lua") end
  for _, path in ipairs(paths) do
    local chunk = loadfile(path)
    if chunk then
      local ok, vmdef = pcall(chunk)
      if ok and type(vmdef) == "table" and vmdef.irnames then return vmdef end
    end
  end
  return require("jit.vmdef")
end
local vmdef = load_vmdef()
local irnames = vmdef.irnames
local function op_name(ot)
  local o = ot >> 8
  return irnames:sub(6 * o + 1, 6 * o + 6)
end

local ju = require("jit.util")
jit.flush()
for _ = 1, 40 do char_bytes(50) end
local counts = {}
local ntr = 0
for tr = 1, 64 do
  local info = ju.traceinfo(tr)
  if not info then break end
  ntr = ntr + 1
  for ins = 1, info.nins do
    local _, ot = ju.traceir(tr, ins)
    local name = op_name(ot)
    counts[name] = (counts[name] or 0) + 1
  end
end
h.ok(ntr > 0, "char_bytes created at least one trace")
for _, name in ipairs({"BUFHDR", "BUFPUT", "BUFSTR", "CALLL ", "XLOAD "}) do
  h.eq(counts[name] or 0, 0,
    "char_bytes trace has no " .. name:match("^%s*(.-)%s*$"))
end

h.done()
