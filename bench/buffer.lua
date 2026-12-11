-- String-buffer microbenchmarks: put, chunked get, formatted put, skip,
-- set/tostring, reserve/commit, module-level encode/decode, buffer
-- encode/decode and ref/putcdata raw access.
-- The loops live in bench/lib/buffer.lua so test/regression can exercise the
-- benchmark's exact code (see test/regression/tests/test_buffer.lua).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local b = dofile(dir .. "/lib/bench.lua")
local buflib = dofile(dir .. "/lib/buffer.lua")

b.run("buffer/put", 26178776000, function() return buflib.put_sum(2000, 2800) end)
b.run("buffer/get", 412000000, function() return buflib.get_sum(4000) end)
b.run("buffer/putf", 3608759000, function() return buflib.putf_sum(1000, 800) end)
b.run("buffer/skip", 31992000000, function() return buflib.skip_sum(4000, 4000) end)
b.run("buffer/set", 285525000, function() return buflib.set_sum(10, 270000) end)
b.run("buffer/reserve", 7200012000000, function() return buflib.reserve_sum(10, 600000) end)
b.run("buffer/codec", 2565920000, function() return buflib.codec_sum(20, 8000) end)
b.run("buffer/encbuf", 5002000000, function() return buflib.encbuf_sum(25, 10000) end)
b.run("buffer/ref", 337941120, function() return buflib.ref_sum(40, 16000) end)
