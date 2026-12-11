-- FFI unit tests: cdef, structs, arrays, casts and strings.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/lib/tap.lua")

local ffi = require("ffi")
h.eq(type(ffi), "table", "ffi module present")

ffi.cdef[[
typedef struct { int x, y; } test_point;
typedef struct { char name[8]; int id; } test_rec;
]]

local p = ffi.new("test_point", 3, 4)
h.eq(p.x, 3, "struct initializer x")
h.eq(p.y, 4, "struct initializer y")
h.eq(ffi.sizeof("test_point"), 8, "ffi.sizeof struct")

local arr = ffi.new("int[4]", {1, 2, 3, 4})
h.eq(arr[0], 1, "array first")
h.eq(arr[3], 4, "array last")
h.eq(ffi.sizeof(arr), 16, "ffi.sizeof array")

local rec = ffi.new("test_rec")
rec.id = 42
ffi.copy(rec.name, "luajit", 6)
h.eq(rec.id, 42, "struct field write")
h.eq(ffi.string(rec.name), "luajit", "ffi.string buffer")
h.eq(ffi.string(rec.name, 3), "lua", "ffi.string explicit length")

local ip = ffi.cast("int *", arr)
h.eq(ip[2], 3, "ffi.cast pointer")
h.eq(ffi.sizeof("int *"), ffi.sizeof("void *"), "pointer size")

local chars = ffi.new("char[6]", "hello")
h.eq(ffi.string(chars, 5), "hello", "char array from string")

h.ok(tostring(p):match("cdata") ~= nil, "cdata tostring")

h.done()
