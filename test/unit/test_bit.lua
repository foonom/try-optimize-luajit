-- bit library unit tests (LuaJIT extension).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/lib/tap.lua")

h.eq(bit.band(0xff, 0x0f), 0x0f, "bit.band")
h.eq(bit.bor(1, 2, 4), 7, "bit.bor")
h.eq(bit.bxor(5, 3), 6, "bit.bxor")
h.eq(bit.bnot(0), -1, "bit.bnot")
h.eq(bit.lshift(1, 8), 256, "bit.lshift")
h.eq(bit.rshift(-1, 28), 15, "bit.rshift is logical")
h.eq(bit.arshift(-16, 2), -4, "bit.arshift is arithmetic")
h.eq(bit.rol(0x12345678, 8), 0x34567812, "bit.rol")
h.eq(bit.ror(0x12345678, 8), 0x78123456, "bit.ror")
h.eq(bit.bswap(0x12345678), 0x78563412, "bit.bswap")
h.eq(bit.tobit(0xffffffff), -1, "bit.tobit")
h.eq(bit.tohex(255), "000000ff", "bit.tohex")
h.eq(bit.tohex(-1, 4), "ffff", "bit.tohex width")

h.done()
