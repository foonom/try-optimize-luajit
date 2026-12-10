-- Tests in the vendored LuaJIT-test-cleanup corpus that fail on this build.
--
-- The corpus was frozen upstream in 2016 (commit 014708b), while this tree
-- tracks LuaJIT 2.1 rolling. Three `lib/contents.lua` cases therefore still
-- describe LuaJIT 2.0 behaviour and fail on purpose:
--
--   * `math.mod` was removed from LuaJIT 2.1 (alias of `math.fmod` no longer
--     exists), so `assert(math.mod)` fails.
--   * `string.gfind` was removed from LuaJIT 2.1 (alias of `string.gmatch`
--     no longer exists), so `assert(string.gfind)` fails.
--   * `table.move` was added to LuaJIT 2.1, so the exact table-library
--     contents check sees one extra function.
--
-- These are documented upstream behaviour changes, not bugs in this tree.
-- `test/luajit-test/run.lua` fails the build both when a test outside this
-- list fails (new regression) and when a test in this list starts passing
-- (the allowlist is stale; update it and the corpus revision notes).
--
-- Key format: "<file> --- <test name>", exactly as the corpus driver prints it
-- with `--quiet` (the file part is empty for tests defined in a root-level
-- `.lua` file listed in `index`).

return {
  ["lib/contents.lua --- pre-5.2 math"] =
    "LuaJIT 2.1 removed math.mod (see lib/contents.lua:57-60)",
  ["lib/contents.lua --- pre-5.2 string"] =
    "LuaJIT 2.1 removed string.gfind/gmatch alias (see lib/contents.lua:71-73)",
  ["lib/contents.lua --- pre-5.2 table"] =
    "LuaJIT 2.1 added table.move (see lib/contents.lua:79-85)",
}
