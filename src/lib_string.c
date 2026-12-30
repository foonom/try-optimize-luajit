/*
** String library.
** Copyright (C) 2005-2026 Mike Pall. See Copyright Notice in luajit.h
**
** Major portions taken verbatim or adapted from the Lua interpreter.
** Copyright (C) 1994-2008 Lua.org, PUC-Rio. See Copyright Notice in lua.h
*/

#define lib_string_c
#define LUA_LIB

#if defined(__GNUC__) || defined(__clang__)
#define LJ_STRING_COLD	__attribute__((cold))
#else
#define LJ_STRING_COLD
#endif

#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

#include "lj_obj.h"
#include "lj_gc.h"
#include "lj_err.h"
#include "lj_buf.h"
#include "lj_str.h"
#include "lj_tab.h"
#include "lj_meta.h"
#include "lj_state.h"
#include "lj_ff.h"
#include "lj_bcdump.h"
#include "lj_char.h"
#include "lj_strfmt.h"
#include "lj_lib.h"

#if LJ_TARGET_X64 || LJ_TARGET_X86
#include <emmintrin.h>
#endif

/* ------------------------------------------------------------------------ */

#define LJLIB_MODULE_string

LJLIB_LUA(string_len) /*
  function(s)
    CHECK_str(s)
    return #s
  end
*/

LJLIB_ASM(string_byte)		LJLIB_REC(string_range 0)
{
  GCstr *s = lj_lib_checkstr(L, 1);
  int32_t len = (int32_t)s->len;
  int32_t start = lj_lib_optint(L, 2, 1);
  int32_t stop = lj_lib_optint(L, 3, start);
  int32_t n, i;
  const unsigned char *p;
  if (stop < 0) stop += len+1;
  if (start < 0) start += len+1;
  if (start <= 0) start = 1;
  if (stop > len) stop = len;
  if (start > stop) return FFH_RES(0);  /* Empty interval: return no results. */
  start--;
  n = stop - start;
  if ((uint32_t)n > LUAI_MAXCSTACK)
    lj_err_caller(L, LJ_ERR_STRSLC);
  lj_state_checkstack(L, (MSize)n);
  p = (const unsigned char *)strdata(s) + start;
  for (i = 0; i < n; i++)
    setintV(L->base + i-1-LJ_FR2, p[i]);
  return FFH_RES(n);
}

LJLIB_ASM(string_char)		LJLIB_REC(.)
{
  int i, nargs = (int)(L->top - L->base);
  char *buf = lj_buf_tmp(L, (MSize)nargs);
  for (i = 1; i <= nargs; i++) {
    int32_t k = lj_lib_checkint(L, i);
    if (!checku8(k))
      lj_err_arg(L, i, LJ_ERR_BADVAL);
    buf[i-1] = (char)k;
  }
  setstrV(L, L->base-1-LJ_FR2, lj_str_new(L, buf, (size_t)nargs));
  return FFH_RES(1);
}

LJLIB_ASM(string_sub)		LJLIB_REC(string_range 1)
{
  lj_lib_checkstr(L, 1);
  lj_lib_checkint(L, 2);
  setintV(L->base+2, lj_lib_optint(L, 3, -1));
  return FFH_RETRY;
}

LJLIB_CF(string_rep)		LJLIB_REC(.)
{
  GCstr *s = lj_lib_checkstr(L, 1);
  int32_t rep = lj_lib_checkint(L, 2);
  GCstr *sep = lj_lib_optstr(L, 3);
  SBuf *sb = lj_buf_tmp_(L);
  if (sep && rep > 1) {
    GCstr *s2 = lj_buf_cat2str(L, sep, s);
    lj_buf_reset(sb);
    lj_buf_putstr(sb, s);
    s = s2;
    rep--;
  }
  sb = lj_buf_putstr_rep(sb, s, rep);
  setstrV(L, L->top-1, lj_buf_str(L, sb));
  lj_gc_check(L);
  return 1;
}

LJLIB_ASM(string_reverse)  LJLIB_REC(string_op IRCALL_lj_buf_putstr_reverse)
{
  lj_lib_checkstr(L, 1);
  return FFH_RETRY;
}
LJLIB_ASM_(string_lower)  LJLIB_REC(string_op IRCALL_lj_buf_putstr_lower)
LJLIB_ASM_(string_upper)  LJLIB_REC(string_op IRCALL_lj_buf_putstr_upper)

/* ------------------------------------------------------------------------ */

static int writer_buf(lua_State *L, const void *p, size_t size, void *sb)
{
  lj_buf_putmem((SBuf *)sb, p, (MSize)size);
  UNUSED(L);
  return 0;
}

LJLIB_CF(string_dump)
{
  GCproto *pt = lj_lib_checkLproto(L, 1, 1);
  uint32_t flags = 0;
  SBuf *sb;
  TValue *o = L->base+1;
  if (o < L->top) {
    if (tvisstr(o)) {
      const char *mode = strVdata(o);
      char c;
      while ((c = *mode++)) {
	if (c == 's') flags |= BCDUMP_F_STRIP;
	if (c == 'd') flags |= BCDUMP_F_DETERMINISTIC;
      }
    } else if (tvistruecond(o)) {
      flags |= BCDUMP_F_STRIP;
    }
  }
  sb = lj_buf_tmp_(L);  /* Assumes lj_bcwrite() doesn't use tmpbuf. */
  L->top = L->base+1;
  if (!pt || lj_bcwrite(L, pt, writer_buf, sb, flags))
    lj_err_caller(L, LJ_ERR_STRDUMP);
  setstrV(L, L->top-1, lj_buf_str(L, sb));
  lj_gc_check(L);
  return 1;
}

/* ------------------------------------------------------------------------ */

/* macro to `unsign' a character */
#define uchar(c)	((unsigned char)(c))

#define CAP_UNFINISHED	(-1)
#define CAP_POSITION	(-2)

/* Bracket classes are scanned once and then tested against one byte at a
** time: `[%w_]+`, `[^\n]*` and friends walk the class source for every input
** byte. global_State keeps a small cache of classes compiled to 256-bit
** accept maps, so the scan is paid once per class and every later test is one
** load, one shift and one and. Slots are validated by the class source bytes,
** which are also the only input to the map, so a recycled pattern-string
** address cannot produce a false hit.
*/

typedef struct MatchState {
  const char *src_init;  /* init of source string */
  const char *src_end;  /* end (`\0') of source string */
  lua_State *L;
  int level;  /* total number of captures (finished or unfinished) */
  PClassSlot *pc_memo;  /* Class descriptor last resolved in this call. */
  const char *p_memo;   /* Pattern item pointer that pc_memo was resolved for. */
  struct {
    const char *init;
    ptrdiff_t len;
  } capture[LUA_MAXCAPTURES];
  int pending;  /* innermost unfinished capture, or -1 */
  int8_t prevcap[LUA_MAXCAPTURES];  /* enclosing unfinished level per capture */
} MatchState;

#define L_ESC		'%'

static int check_capture(MatchState *ms, int l)
{
  l -= '1';
  if (l < 0 || l >= ms->level || ms->capture[l].len == CAP_UNFINISHED)
    lj_err_caller(ms->L, LJ_ERR_STRCAPI);
  return l;
}

static const char *classend(lua_State *L, const char *p)
{
  switch (*p++) {
  case L_ESC:
    if (*p == '\0')
      lj_err_caller(L, LJ_ERR_STRPATE);
    return p+1;
  case '[':
    if (*p == '^') p++;
    do {  /* look for a `]' */
      if (*p == '\0')
	lj_err_caller(L, LJ_ERR_STRPATM);
      if (*(p++) == L_ESC && *p != '\0')
	p++;  /* skip escapes (e.g. `%]') */
    } while (*p != ']');
    return p+1;
  default:
    return p;
  }
}

static const unsigned char match_class_map[32] = {
  0,LJ_CHAR_ALPHA,0,LJ_CHAR_CNTRL,LJ_CHAR_DIGIT,0,0,LJ_CHAR_GRAPH,0,0,0,0,
  LJ_CHAR_LOWER,0,0,0,LJ_CHAR_PUNCT,0,0,LJ_CHAR_SPACE,0,
  LJ_CHAR_UPPER,0,LJ_CHAR_ALNUM,LJ_CHAR_XDIGIT,0,0,0,0,0,0,0
};

static int match_class(int c, int cl)
{
  if ((cl & 0xc0) == 0x40) {
    int t = match_class_map[(cl&0x1f)];
    if (t) {
      t = lj_char_isa(c, t);
      return (cl & 0x20) ? t : !t;
    }
    if (cl == 'z') return c == 0;
    if (cl == 'Z') return c != 0;
  }
  return (cl == c);
}

/* Compile one bracket class (p points at '[', ec at the closing ']') into a
** 256-bit accept set: bit c set means byte c matches. This mirrors
** matchbracketclass() item by item, and escapes are resolved through
** match_class() so there is only one definition of what %a..%z match.
** Compilation runs once per class (the result is cached), so the per-byte
** loop below is not on the hot path.
*/
static LJ_NOINLINE void bclass_compile(uint8_t *map, const char *p,
				       const char *ec)
{
  int i, neg = 0;
  memset(map, 0, 256);
  if (*(p+1) == '^') {
    neg = 1;
    p++;  /* skip the `^' */
  }
  while (++p < ec) {
    if (*p == L_ESC) {
      int cl = uchar(*++p), c;
      for (c = 0; c < 256; c++)
	if (match_class(c, cl))
	  map[c] = 1;
    } else if ((*(p+1) == '-') && (p+2 < ec)) {
      int lo = uchar(*p), hi = uchar(p[2]);
      p += 2;
      for (i = lo; i <= hi; i++)
	map[i] = 1;
    } else {
      map[uchar(*p)] = 1;
    }
  }
  if (neg)
    for (i = 0; i < 256; i++) map[i] ^= 1;
}

static LJ_NOINLINE void escclass_compile(uint8_t *map, int cl)
{
  int c;
  for (c = 0; c < 256; c++)
    map[c] = match_class(c, cl) ? 1 : 0;
}

/* Test one byte against a compiled class descriptor. */
static LJ_AINLINE int bclass_ismatch(const PClassSlot *pc, int c)
{
  return pc->map[c];
}

/* Summarise a compiled class as at most LJ_PCLASS_RANGES inclusive byte
** ranges, splitting any run that crosses 128 so the 64-bit word scans can
** compare the low seven bits of each byte without cross-byte borrows. Classes
** with more ranges keep nranges == 0 and use the exact scalar scan.
*/
static void bclass_ranges_init(PClassSlot *pc)
{
  int c = 0, n = 0;
  while (c < 256) {
    if (bclass_ismatch(pc, c)) {
      int lo = c;
      do { c++; } while (c < 256 && bclass_ismatch(pc, c));
      if (lo < 128 && c > 128) {
	if (n + 2 > LJ_PCLASS_RANGES) goto fallback;
	pc->rlo[n] = (uint8_t)lo;
	pc->rhi[n] = 127;
	n++;
	pc->rlo[n] = 128;
	pc->rhi[n] = (uint8_t)(c - 1);
	n++;
      } else {
	if (n + 1 > LJ_PCLASS_RANGES) goto fallback;
	pc->rlo[n] = (uint8_t)lo;
	pc->rhi[n] = (uint8_t)(c - 1);
	n++;
      }
    } else {
      c++;
    }
  }
  pc->nranges = (uint8_t)n;
  return;
fallback:
  pc->nranges = 0;
}

/* Return the compiled accept set for a class item, or NULL if the item is too
** long to identify cheaply. Both bracket classes (`[...]') and single
** `%class' items are compiled. The map is a pure function of the item source
** bytes, so slots are keyed by a hash of those bytes and validated against
** them: repeated items in one pattern (or in different patterns) share a
** slot instead of evicting and recompiling each other, and a pattern string
** that was freed and another one allocated at the same address can never
** return a stale map. Linear probing places a hit in one lookup; eviction is
** round-robin once the table is full.
*/
static LJ_AINLINE int pclass_hash_bytes(const char *p, MSize len)
{
  uint32_t h;
  if (LJ_LIKELY(len == 2)) {  /* `%class': only the class byte varies. */
    h = (uint32_t)(uint8_t)p[1] * 2654435761u;
  } else if (LJ_LIKELY(len >= 4)) {
    uint32_t lo = lj_getu32(p);
    uint32_t hi = lj_getu32(p + len - 4);
    h = (lo ^ (hi * 0x85ebca6bu)) * 2654435761u;
  } else {  /* len == 3 */
    uint32_t lo = (uint32_t)(uint8_t)p[0] |
		  ((uint32_t)(uint8_t)p[1] << 8) |
		  ((uint32_t)(uint8_t)p[2] << 16);
    h = lo * 2654435761u;
  }
  return (int)(h >> (32 - LJ_PCLASS_BITS));
}

/* Find the end of the class item at p (p is either `%class' or `[...]') and
** its source length. Returns 1 when the item is cacheable, 0 when it is a
** bracket class too long for a slot (the caller then rescans it per byte).
** Same syntax errors as classend() for malformed items.
*/
static LJ_AINLINE int pclass_item(lua_State *L, const char *p,
				  const char **epp, MSize *lenp)
{
  if (*p == L_ESC) {  /* Single `%class' item: two source bytes. */
    if (LJ_UNLIKELY(p[1] == '\0'))
      lj_err_caller(L, LJ_ERR_STRPATE);  /* Same as classend(). */
    *epp = p + 2;
    *lenp = 2;
    return 1;
  } else if (LJ_LIKELY(*p == '[')) {
    const char *ep = classend(L, p);
    MSize len = (MSize)(ep - p);
    *epp = ep;
    *lenp = len;
    return len <= LJ_PCLASS_MAXSRC;
  }
  return 0;
}

/* Compare a slot's cached source bytes with the class item at p. */
static LJ_AINLINE int pclass_src_eq(const PClassSlot *pc, const char *p,
				    MSize len)
{
  if (pc->len != len)
    return 0;
  if (len == 2)
    return pc->src[0] == (uint8_t)p[0] && pc->src[1] == (uint8_t)p[1];
  {
    MSize j;
    for (j = 0; j < len; j++)
      if (pc->src[j] != (uint8_t)p[j])
	return 0;
    return 1;
  }
}

/* Direct-mapped occurrence-pointer memo: find a cached class descriptor for
** repeated lookups of the same pattern item without re-hashing its source or
** rescanning the bracket item. The source bytes are always re-validated.
*/
static LJ_AINLINE int pclass_hash_ptr(const char *p)
{
  return (int)(((uint32_t)(uintptr_t)p * 2654435761u) >>
	       (32 - LJ_PCLASS_BITS));
}

static LJ_AINLINE PClassSlot *bclass_alias_get(global_State *g,
					       const char *p)
{
  PClassAlias *pa = &g->pclass_alias[pclass_hash_ptr(p)];
  PClassSlot *pc;
  if (LJ_UNLIKELY(pa->p != p))
    return NULL;
  pc = pa->pc;
  return (LJ_LIKELY(pc->tag == pa->tag)) ? pc : NULL;
}

static LJ_AINLINE void bclass_alias_set(global_State *g, const char *p,
					PClassSlot *pc)
{
  PClassAlias *pa = &g->pclass_alias[pclass_hash_ptr(p)];
  pa->p = p;
  pa->pc = pc;
  pa->tag = pc->tag;
}

/* Rare generation wrap: invalidate every cached class tag and pattern prefix. */
static LJ_NOINLINE uint32_t pclass_gen_wrap(global_State *g)
{
  int k;
  for (k = 0; k < LJ_PCLASS_N; k++) g->pclass[k].tag = 0;
  for (k = 0; k < LJ_PCLASS_N; k++) g->pclass_alias[k].p = NULL;
  for (k = 0; k < LJ_PPFX_N; k++) g->ppfx[k].pat = NULL;
  for (k = 0; k < LJ_APAT_N; k++) g->apat[k].pat = NULL;
  for (k = 0; k < LJ_GPAT_N; k++) g->gpat[k].pat = NULL;
  for (k = 0; k < LJ_GCAP_N; k++) g->gcap[k].pat = NULL;
  g->pclass_gen = 1;
  return 1;
}

/* Install the class item at p (source length len, ep one past it) into slot
** `slot' (the first empty slot in its probe chain) or, when slot < 0 (the
** table is full), into the round-robin victim slot.
*/
static LJ_NOINLINE PClassSlot *bclass_install(lua_State *L, const char *p,
					      const char *ep, MSize len,
					      int h, int slot)
{
  global_State *g = G(L);
  PClassSlot *pc;
  if (slot < 0) {
    slot = g->pclass_rr;
    g->pclass_rr = (uint8_t)((slot + 1) & (LJ_PCLASS_N - 1));
  }
  pc = &g->pclass[slot];
  memcpy(pc->src, p, len);
  pc->len = (uint8_t)len;
  pc->hash = (uint32_t)h;
  if (*p == L_ESC)
    escclass_compile(pc->map, uchar(p[1]));
  else
    bclass_compile(pc->map, p, ep - 1);  /* ep-1 is at the closing ']'. */
  bclass_ranges_init(pc);
  pc->tag = ++g->pclass_gen;
  if (LJ_UNLIKELY(pc->tag == 0))
    pc->tag = pclass_gen_wrap(g);
  bclass_alias_set(g, p, pc);
  return pc;
}

/* Return the cached descriptor (source length plus accept set) for the class
** item at p, or NULL if the item is too long to cache. A hit replaces both
** the classend() scan and the per-byte test with one content-hash lookup.
** The class end in the caller's pattern is always p + pc->len, so a shared
** slot never hands out a pointer into another pattern string.
*/
static LJ_NOINLINE PClassSlot *bclass_slot_lookup(MatchState *ms,
						  const char *p,
						  global_State *g)
{
  const char *ep;
  MSize len;
  int h, i;
  PClassSlot *pc;
  if (LJ_UNLIKELY(!pclass_item(ms->L, p, &ep, &len))) {
    ms->pc_memo = NULL;
    ms->p_memo = NULL;
    return NULL;
  }
  h = pclass_hash_bytes(p, len);
  i = h;
  do {
    PClassSlot *pcs = &g->pclass[i];
    if (pcs->len == 0) {
      pc = bclass_install(ms->L, p, ep, len, h, i);  /* First empty slot. */
      ms->pc_memo = pc;
      ms->p_memo = p;
      return pc;
    }
    if (pcs->hash == (uint32_t)h && pclass_src_eq(pcs, p, len)) {
      bclass_alias_set(g, p, pcs);
      ms->pc_memo = pcs;
      ms->p_memo = p;
      return pcs;
    }
    i = (i + 1) & (LJ_PCLASS_N - 1);
  } while (i != h);
  ms->pc_memo = bclass_install(ms->L, p, ep, len, h, -1);  /* Evict RR. */
  ms->p_memo = p;
  return ms->pc_memo;
}

static LJ_AINLINE PClassSlot *bclass_slot(MatchState *ms, const char *p)
{
  PClassSlot *memo = ms->pc_memo;
  if (LJ_LIKELY(memo != NULL && ms->p_memo == p))
    return memo;
  {
    global_State *g = G(ms->L);
    PClassSlot *pc = bclass_alias_get(g, p);
    if (LJ_LIKELY(pc != NULL)) {
      ms->pc_memo = pc;
      ms->p_memo = p;
      return pc;
    }
    return bclass_slot_lookup(ms, p, g);
  }
}

/* Cache lookup for the single-class leaves, which have no MatchState to keep
** the last descriptor in. The caller knows the item spans the classified
** pattern (or all of it before a trailing `+'), so no classend() rescan is
** needed on a cache hit.
*/
static LJ_AINLINE PClassSlot *bclass_lookup_leaf(lua_State *L, const char *p,
						 MSize len)
{
  global_State *g = G(L);
  int h, i;
  PClassSlot *pc;
  if (LJ_UNLIKELY(len > LJ_PCLASS_MAXSRC))
    return NULL;
  pc = bclass_alias_get(g, p);
  if (LJ_LIKELY(pc != NULL && pc->len == len))
    return pc;
  h = pclass_hash_bytes(p, len);
  i = h;
  do {
    PClassSlot *pcs = &g->pclass[i];
    if (pcs->len == 0)
      return bclass_install(L, p, p + len, len, h, i);
    if (pcs->hash == (uint32_t)h && pclass_src_eq(pcs, p, len)) {
      bclass_alias_set(g, p, pcs);
      return pcs;
    }
    i = (i + 1) & (LJ_PCLASS_N - 1);
  } while (i != h);
  return bclass_install(L, p, p + len, len, h, -1);
}

/* Word-wise scans for compiled classes. The compiled class is summarised by
** bclass_ranges_init() as a few inclusive byte ranges; each chunk of eight
** bytes is tested in parallel (SWAR), with a 16-byte SSE2 path on x86/x64.
** Only matching bytes are found by the masks; the scalar tail and classes with
** too many ranges use the exact byte-wise predicates.
*/
#define LJ_PCLASS_PREFIX	12
/* Test a byte against a single-range class (`%d', `%l', `[a-z]', ...) with a
** direct inclusive range check. This avoids the 256-byte accept-map load on
** the common short-gap scans; complex classes keep the exact map predicate.
*/
#define BCLASS_RANGE1(c, lo, span) \
  ((uint32_t)((uint8_t)(c) - (uint32_t)(lo)) <= (uint32_t)(span))

/* Exact scalar class scans: single-range classes compare the byte range
** directly, while classes with no compact range summary or multiple ranges
** fall back to the accept table.
*/
static LJ_AINLINE const char *bclass_scalar_find(const PClassSlot *pc,
						 const char *s, const char *e)
{
  if (LJ_LIKELY(pc->nranges == 1)) {
    uint32_t lo = pc->rlo[0];
    uint32_t span = (uint32_t)(pc->rhi[0] - lo);
    while (s < e && !BCLASS_RANGE1(*s, lo, span)) s++;
  } else {
    const uint8_t *map = pc->map;
    while (s < e && !map[uchar(*s)]) s++;
  }
  return s;
}

static LJ_AINLINE const char *bclass_scalar_skip(const PClassSlot *pc,
						 const char *s, const char *e)
{
  if (LJ_LIKELY(pc->nranges == 1)) {
    uint32_t lo = pc->rlo[0];
    uint32_t span = (uint32_t)(pc->rhi[0] - lo);
    while (s < e && BCLASS_RANGE1(*s, lo, span)) s++;
  } else {
    const uint8_t *map = pc->map;
    while (s < e && map[uchar(*s)]) s++;
  }
  return s;
}

#if LJ_TARGET_X64 || LJ_TARGET_X86
#define BCLASS_SIMD_RANGE_DEF(k) \
  __m128i b_lo##k = _mm_set1_epi8((char)(pc->rlo[k] ^ 0x80)); \
  __m128i b_hi##k = _mm_set1_epi8((char)(pc->rhi[k] ^ 0x80))
/* Both bounds are compared in the biased signed domain: a byte is in range
** iff it is neither below rlo nor above rhi. This also covers rhi == 255
** without a special case, since 255 ^ 0x80 is the maximum signed byte. */
#define BCLASS_SIMD_RANGE(k) \
  _mm_cmpeq_epi8(_mm_or_si128(_mm_cmpgt_epi8(b_lo##k, vx), \
			      _mm_cmpgt_epi8(vx, b_hi##k)), zero)
#define BCLASS_SIMD_FIND_LOOP(mask) \
  while (e - s >= 16) { \
    __m128i v = _mm_loadu_si128((const __m128i *)(const void *)s); \
    __m128i vx = _mm_xor_si128(v, bias); \
    uint32_t m = (uint32_t)_mm_movemask_epi8(mask); \
    if (m != 0) return s + lj_ffs(m); \
    s += 16; \
  }
#define BCLASS_SIMD_SKIP_LOOP(mask) \
  while (e - p >= 16) { \
    __m128i v = _mm_loadu_si128((const __m128i *)(const void *)p); \
    __m128i vx = _mm_xor_si128(v, bias); \
    uint32_t m = (uint32_t)_mm_movemask_epi8(mask); \
    if (m != 0xffffu) return p + lj_ffs((~m) & 0xffffu); \
    p += 16; \
  }
#endif

#if LJ_LE
static LJ_AINLINE uint64_t bclass_swar_mask8(uint64_t x,
					     const PClassSlot *pc)
{
  const uint64_t H = 0x8080808080808080ull;
  const uint64_t O = 0x0101010101010101ull;
  uint64_t xhi = x & H;
  uint64_t g = (x & ~H) | H;  /* High bit set in every byte. */
  uint64_t m = 0;
  int k, n = pc->nranges;
  for (k = 0; k < n; k++) {
    uint32_t lo = pc->rlo[k], hi = pc->rhi[k];
    uint32_t lo7 = lo & 0x7f, hi7 = hi & 0x7f;
    uint64_t ge = (g - (uint64_t)lo7 * O) & H;
    uint64_t gt = hi7 < 127 ?
      ((g - (uint64_t)(hi7 + 1) * O) & H) : (uint64_t)0;
    uint64_t hm = (uint64_t)0 - (uint64_t)(lo >> 7);
    m |= (ge & ~gt) & ~(xhi ^ (hm & H));
  }
  return m;
}
#endif

/* Word-wise scans are out of line so the common short-scan paths do not pay
** their prologue or register pressure. The 16-byte SSE2 loops are specialised
** for one to four ranges so all range bounds stay hoisted out of the chunk
** loop; shorter remainders and other targets use the 8-byte SWAR loop and the
** exact scalar scan.
*/
static LJ_NOINLINE const char *bclass_word_find(const PClassSlot *pc,
						const char *s, const char *e)
{
#if LJ_TARGET_X64 || LJ_TARGET_X86
  const __m128i bias = _mm_set1_epi8((char)0x80);
  const __m128i zero = _mm_setzero_si128();
  switch (pc->nranges) {
  case 1: {
    BCLASS_SIMD_RANGE_DEF(0);
    BCLASS_SIMD_FIND_LOOP(BCLASS_SIMD_RANGE(0));
    break;
  }
  case 2: {
    BCLASS_SIMD_RANGE_DEF(0);
    BCLASS_SIMD_RANGE_DEF(1);
    BCLASS_SIMD_FIND_LOOP(_mm_or_si128(BCLASS_SIMD_RANGE(0),
				       BCLASS_SIMD_RANGE(1)));
    break;
  }
  case 3: {
    BCLASS_SIMD_RANGE_DEF(0);
    BCLASS_SIMD_RANGE_DEF(1);
    BCLASS_SIMD_RANGE_DEF(2);
    BCLASS_SIMD_FIND_LOOP(_mm_or_si128(_mm_or_si128(BCLASS_SIMD_RANGE(0),
						    BCLASS_SIMD_RANGE(1)),
				       BCLASS_SIMD_RANGE(2)));
    break;
  }
  case 4: {
    BCLASS_SIMD_RANGE_DEF(0);
    BCLASS_SIMD_RANGE_DEF(1);
    BCLASS_SIMD_RANGE_DEF(2);
    BCLASS_SIMD_RANGE_DEF(3);
    BCLASS_SIMD_FIND_LOOP(_mm_or_si128(
      _mm_or_si128(BCLASS_SIMD_RANGE(0), BCLASS_SIMD_RANGE(1)),
      _mm_or_si128(BCLASS_SIMD_RANGE(2), BCLASS_SIMD_RANGE(3))));
    break;
  }
  default:
    break;
  }
#endif
#if LJ_LE
  while (e - s >= 8) {
    uint64_t x = lj_getu64(s);
    uint64_t m = bclass_swar_mask8(x, pc);
    if (m != 0)
      return s + (lj_ffs64(m) >> 3);
    s += 8;
  }
#endif
  return bclass_scalar_find(pc, s, e);
}

static LJ_NOINLINE const char *bclass_word_skip(const PClassSlot *pc,
						const char *s, const char *e)
{
  const char *p = s;
#if LJ_TARGET_X64 || LJ_TARGET_X86
  const __m128i bias = _mm_set1_epi8((char)0x80);
  const __m128i zero = _mm_setzero_si128();
  switch (pc->nranges) {
  case 1: {
    BCLASS_SIMD_RANGE_DEF(0);
    BCLASS_SIMD_SKIP_LOOP(BCLASS_SIMD_RANGE(0));
    break;
  }
  case 2: {
    BCLASS_SIMD_RANGE_DEF(0);
    BCLASS_SIMD_RANGE_DEF(1);
    BCLASS_SIMD_SKIP_LOOP(_mm_or_si128(BCLASS_SIMD_RANGE(0),
				       BCLASS_SIMD_RANGE(1)));
    break;
  }
  case 3: {
    BCLASS_SIMD_RANGE_DEF(0);
    BCLASS_SIMD_RANGE_DEF(1);
    BCLASS_SIMD_RANGE_DEF(2);
    BCLASS_SIMD_SKIP_LOOP(_mm_or_si128(_mm_or_si128(BCLASS_SIMD_RANGE(0),
						    BCLASS_SIMD_RANGE(1)),
				       BCLASS_SIMD_RANGE(2)));
    break;
  }
  case 4: {
    BCLASS_SIMD_RANGE_DEF(0);
    BCLASS_SIMD_RANGE_DEF(1);
    BCLASS_SIMD_RANGE_DEF(2);
    BCLASS_SIMD_RANGE_DEF(3);
    BCLASS_SIMD_SKIP_LOOP(_mm_or_si128(
      _mm_or_si128(BCLASS_SIMD_RANGE(0), BCLASS_SIMD_RANGE(1)),
      _mm_or_si128(BCLASS_SIMD_RANGE(2), BCLASS_SIMD_RANGE(3))));
    break;
  }
  default:
    break;
  }
#endif
#if LJ_LE
  while (e - p >= 8) {
    uint64_t x = lj_getu64(p);
    uint64_t m = bclass_swar_mask8(x, pc);
    const uint64_t H = 0x8080808080808080ull;
    if (m != H)
      return p + (lj_ffs64((~m) & H) >> 3);
    p += 8;
  }
#endif
  return bclass_scalar_skip(pc, p, e);
}

/* Find the first matching byte at or after s, or NULL if none matches.
** A few scalar bytes first keep short gaps on the original table-lookup path;
** longer gaps then use the word-wise range scans.
*/
static LJ_AINLINE const char *bclass_scan_find(const PClassSlot *pc,
					       const char *s, const char *e)
{
  const char *r;
  if (LJ_LIKELY(pc->nranges == 0 || e - s <= LJ_PCLASS_PREFIX)) {
    r = bclass_scalar_find(pc, s, e);
  } else {
    const char *lim = s + LJ_PCLASS_PREFIX;
    r = bclass_scalar_find(pc, s, lim);
    if (r >= lim)
      r = bclass_word_find(pc, lim, e);
  }
  return r < e ? r : NULL;
}

/* Count the leading matching bytes at s (up to e). The first
** LJ_PCLASS_PREFIX bytes are tested with straight-line scalar probes, so a
** short run pays no word-scan setup and exits on its first mismatch; only a
** run that fills the whole probe enters the out-of-line word scan.
*/
#define BCLASS_PROBE_STEP(p, s, e, test) \
  do { \
    if ((p) >= (e) || !(test)) return (ptrdiff_t)((p) - (s)); \
    (p)++; \
  } while (0)
#define BCLASS_PROBE12(test) \
  do { \
    BCLASS_PROBE_STEP(p, s, e, test); \
    BCLASS_PROBE_STEP(p, s, e, test); \
    BCLASS_PROBE_STEP(p, s, e, test); \
    BCLASS_PROBE_STEP(p, s, e, test); \
    BCLASS_PROBE_STEP(p, s, e, test); \
    BCLASS_PROBE_STEP(p, s, e, test); \
    BCLASS_PROBE_STEP(p, s, e, test); \
    BCLASS_PROBE_STEP(p, s, e, test); \
    BCLASS_PROBE_STEP(p, s, e, test); \
    BCLASS_PROBE_STEP(p, s, e, test); \
    BCLASS_PROBE_STEP(p, s, e, test); \
    BCLASS_PROBE_STEP(p, s, e, test); \
  } while (0)

/* Probe a run that is known to have at least LJ_PCLASS_PREFIX bytes left, so
** the per-byte end-of-string check can be hoisted out of the twelve probes.
*/
#define BCLASS_PROBE_STEP_N(p, s, test) \
  do { \
    if (!(test)) return (ptrdiff_t)((p) - (s)); \
    (p)++; \
  } while (0)
#define BCLASS_PROBE12_N(test) \
  do { \
    BCLASS_PROBE_STEP_N(p, s, test); \
    BCLASS_PROBE_STEP_N(p, s, test); \
    BCLASS_PROBE_STEP_N(p, s, test); \
    BCLASS_PROBE_STEP_N(p, s, test); \
    BCLASS_PROBE_STEP_N(p, s, test); \
    BCLASS_PROBE_STEP_N(p, s, test); \
    BCLASS_PROBE_STEP_N(p, s, test); \
    BCLASS_PROBE_STEP_N(p, s, test); \
    BCLASS_PROBE_STEP_N(p, s, test); \
    BCLASS_PROBE_STEP_N(p, s, test); \
    BCLASS_PROBE_STEP_N(p, s, test); \
    BCLASS_PROBE_STEP_N(p, s, test); \
  } while (0)

static LJ_AINLINE ptrdiff_t bclass_scan_run(const PClassSlot *pc,
					    const char *s, const char *e)
{
  if (LJ_LIKELY(pc->nranges == 1)) {
    uint32_t lo = pc->rlo[0];
    uint32_t span = (uint32_t)(pc->rhi[0] - lo);
    const char *p = s;
    BCLASS_PROBE12(BCLASS_RANGE1(uchar(*p), lo, span));
    if (p < e)
      p = bclass_word_skip(pc, p, e);
    return (ptrdiff_t)(p - s);
  } else if (LJ_UNLIKELY(pc->nranges != 0)) {
    const char *p = s;
    if (LJ_LIKELY(e - s >= LJ_PCLASS_PREFIX)) {
      BCLASS_PROBE12_N(bclass_ismatch(pc, uchar(*p)));
      if (p < e)
	p = bclass_word_skip(pc, p, e);
      return (ptrdiff_t)(p - s);
    }
    while (p < e && bclass_ismatch(pc, uchar(*p))) p++;
    return (ptrdiff_t)(p - s);
  }
  return (ptrdiff_t)(bclass_scalar_skip(pc, s, e) - s);
}

/* Find the next position at or after s where two adjacent compiled classes
** both match two consecutive source bytes (s and s+1). Used by the pair
** gsub/gmatch leaves; the second byte is only tested once the first class
** matches, and a failed pair advances to the byte after that first match.
*/
static LJ_AINLINE const char *bclass_pair_find(const PClassSlot *pc1,
					       const PClassSlot *pc2,
					       const char *s, const char *e)
{
  for (;;) {
    const char *q = bclass_scan_find(pc1, s, e);
    if (q == NULL || q + 1 >= e)
      return NULL;
    if (LJ_LIKELY(bclass_ismatch(pc2, uchar(q[1]))))
      return q;
    s = q + 1;
  }
}

/* Plain per-byte scan of a bracket class. Still used for single-byte tests
** (match, min_expand, %f frontiers) and for classes too long to cache.
*/
static int matchbracketclass(int c, const char *p, const char *ec)
{
  int sig = 1;
  if (*(p+1) == '^') {
    sig = 0;
    p++;  /* skip the `^' */
  }
  while (++p < ec) {
    if (*p == L_ESC) {
      p++;
      if (match_class(c, uchar(*p)))
	return sig;
    }
    else if ((*(p+1) == '-') && (p+2 < ec)) {
      p+=2;
      if (uchar(*(p-2)) <= c && c <= uchar(*p))
	return sig;
    }
    else if (uchar(*p) == c) return sig;
  }
  return !sig;
}

/* A start-scan or standalone single test on a subject shorter than this is
** cheaper to scan from the pattern source than to look up (and, on a miss,
** compile) the accept map. Used by bclass_find_start(), singlematch_bclass()
** and match_frontier(); match() itself resolves cached descriptors at every
** length so captures with short remainders avoid repeated classend() calls.
*/
#define LJ_PCLASS_MINSCAN	16

/* Kept out of line: it is called from several places and inlining the whole
** dispatch into match() only bloats the matcher's hot loop.
*/
/* Compiled bracket-class test for singlematch(). Kept out of line so the
** frequent `%class'/`.`/literal singlematch dispatch stays small. */
static LJ_NOINLINE int singlematch_bclass(MatchState *ms, const char *s, int c,
					  const char *p, const char *ep)
{
  if (ms->src_end - s >= LJ_PCLASS_MINSCAN &&
      ep - p <= LJ_PCLASS_MAXSRC) {
    PClassSlot *pc = bclass_slot(ms, p);
    if (LJ_LIKELY(pc != NULL))
      return bclass_ismatch(pc, c);
  }
  return matchbracketclass(c, p, ep-1);
}

static LJ_NOINLINE int singlematch(MatchState *ms, const char *s, int c,
				   const char *p, const char *ep)
{
  switch (*p) {
  case '.': return 1;  /* matches any char */
  case L_ESC: return match_class(c, uchar(*(p+1)));
  case '[': return singlematch_bclass(ms, s, c, p, ep);
  default:  return (uchar(*p) == c);
  }
}

/* Skip forward to the next position where the class item can match. Both
** bracket classes and single `%class' items use the compiled descriptor; the
** frequent `%class' bitmask and the accept map each get their own tight loop
** so there is no per-byte branch selecting between them.
*/
static LJ_NOINLINE const char *bclass_find_start(MatchState *ms,
						 const char *p, const char *ep,
						 const char *s)
{
  const char *e = ms->src_end;
  if (LJ_LIKELY(e - s >= LJ_PCLASS_MINSCAN)) {
    PClassSlot *pc = bclass_slot(ms, p);
    if (LJ_LIKELY(pc != NULL))
      return bclass_scan_find(pc, s, e);
  }
  if (*p == '[') {
    const char *ec = ep - 1;
    while (s < e && !matchbracketclass(uchar(*s), p, ec))
      s++;
  } else {
    int cl = uchar(p[1]);
    while (s < e && !match_class(uchar(*s), cl))
      s++;
  }
  return s < e ? s : NULL;
}

/* Return the next position at or after s where the leading `%f' item whose
** class source starts at p matches: the previous byte is outside the class
** and the current byte (the trailing NUL at src_end) is inside it. Returns
** NULL when no position can match. A class too long to cache returns s
** unchanged, so match() evaluates the same frontier at s as before.
*/
static LJ_NOINLINE const char *bclass_frontier_find(MatchState *ms,
						    const char *p,
						    const char *s)
{
  const char *e = ms->src_end;
  PClassSlot *pc;
  int pm;
  if (e - s < LJ_PCLASS_MINSCAN)
    return s;  /* Short remainder: let match() take the plain path. */
  pc = bclass_slot(ms, p);
  if (LJ_UNLIKELY(pc == NULL))
    return s;
  pm = bclass_ismatch(pc, s == ms->src_init ? 0 : uchar(*(s-1)));
  for (;;) {
    int c = s < e ? uchar(*s) : 0;
    int cm = bclass_ismatch(pc, c);
    if (!pm && cm)
      return s;
    if (s >= e)
      return NULL;
    pm = cm;
    s++;
  }
}

/* Description of the first item in a pattern that consumes input. The
** pattern matcher calls match() at every input position. If a successful
** match always has to consume an item that the current position cannot
** satisfy, the caller can skip ahead without entering the recursive matcher.
** Only anchors/captures that consume nothing are hoisted over, and an item
** followed by '?', '*' or '-' is rejected because it may match empty.
*/
typedef struct PatternPrefix {
  const char *p;	/* Start of the first consuming item. */
  const char *ep;	/* End of that item (points at quantifier or next item). */
  PClassSlot *pc;	/* Cached leading class descriptor (validated by tag). */
  uint32_t ptag;	/* PClassSlot install tag for pc. */
  int c;		/* Literal byte for PAT_LITERAL. */
  int kind;		/* PAT_NONE, PAT_LITERAL, PAT_SINGLE or PAT_FRONTIER. */
} PatternPrefix;

#define PAT_NONE	0
#define PAT_LITERAL	1
#define PAT_SINGLE	2
#define PAT_FRONTIER	3

/* Parse the prefix of a pattern and record how far the first consuming item
** is from the pattern start.
*/
static void pattern_prefix_parse(MatchState *ms, const char *p,
				 PatternPrefix *pp)
{
  pp->kind = PAT_NONE;
  pp->p = p;
  pp->ep = p;
  pp->c = 0;
  while (*p == '(') {  /* Captures consume no input. */
    if (*(p+1) == ')')
      p += 2;  /* Position capture. */
    else
      p++;
  }
  if (*p == '\0' || *p == ')' || *p == '$')
    return;
  if (*p == L_ESC && *(p+1) == 'f' && *(p+2) == '[') {
    /* A `%f' frontier consumes no input and takes no quantifier, so a match
    ** can only start where the frontier holds; the class end is parsed once
    ** and recorded for the start-position scan. */
    pp->p = p;
    pp->ep = classend(ms->L, p+2);
    pp->kind = PAT_FRONTIER;
    return;
  }
  if (*p == L_ESC && (*(p+1) == 'b' || *(p+1) == 'f' ||
		      lj_char_isdigit(uchar(*(p+1)))))
    return;  /* Balanced match, frontier and backreferences are special. */
  pp->p = p;
  pp->ep = classend(ms->L, p);
  switch (*(pp->ep)) {
  case '?': case '*': case '-':
    return;  /* Item may match empty: any start position is possible. */
  default:
    break;
  }
  if (*p == '.') {
    return;  /* Any byte matches: nothing to skip. */
  } else if (*p == L_ESC || *p == '[') {
    pp->kind = PAT_SINGLE;  /* Single character class or bracket class. */
  } else {
    pp->kind = PAT_LITERAL;
    pp->c = uchar(*p);
  }
}

/* Parse a prefix on a cache miss and resolve its leading class descriptor.
** Kept out of line so the hot hit path stays small in every caller.
*/
static LJ_NOINLINE void pattern_prefix_load(MatchState *ms, GCstr *pat,
					    const char *p, PatternPrefix *pp,
					    PPfxSlot *ps);

/* Look up or install the prefix for the pattern string pat at p. The slot is
** hash-indexed by the pattern string object, and the string sweep drops the
** whole cache before recycling a string, so no per-call source byte
** validation is needed. The leading class descriptor is resolved once and
** cached with its install tag.
*/
static LJ_AINLINE void pattern_prefix(MatchState *ms, GCstr *pat,
				      const char *p, PatternPrefix *pp)
{
  global_State *g = G(ms->L);
  PPfxSlot *ps = &g->ppfx[lj_ppfx_hash(pat) & LJ_PPFX_MASK];
  if (LJ_LIKELY(ps->pat == pat && ps->p == p)) {
    pp->kind = ps->kind;
    pp->c = ps->c;
    pp->p = p + ps->poff;
    pp->ep = p + ps->eoff;
    pp->pc = ps->pc;
    pp->ptag = ps->ptag;
  } else {
    pattern_prefix_load(ms, pat, p, pp, ps);
  }
}

/* Return the next position at or after s where the leading pattern item can
** match, or NULL if no such position exists in the rest of the source. */
static LJ_AINLINE const char *pattern_find_start(MatchState *ms,
						 const PatternPrefix *pp,
						 const char *s)
{
  const char *e = ms->src_end;
  if (pp->kind == PAT_LITERAL) {
    return (const char *)memchr(s, pp->c, (size_t)(e-s));
  } else if (pp->kind == PAT_SINGLE) {
    if (pp->p[0] == '[' || pp->p[0] == L_ESC) {
      if (pp->pc != NULL && pp->pc->tag == pp->ptag) {
	ms->pc_memo = pp->pc;  /* Validated by install tag; skips probing. */
	ms->p_memo = pp->p;
      }
      return bclass_find_start(ms, pp->p, pp->ep, s);
    } else {
      while (s < e && !singlematch(ms, s, uchar(*s), pp->p, pp->ep))
	s++;
    }
    return s < e ? s : NULL;
  } else if (pp->kind == PAT_FRONTIER) {
    if (pp->pc != NULL && pp->pc->tag == pp->ptag) {
      ms->pc_memo = pp->pc;
      ms->p_memo = pp->p + 2;
    }
    return bclass_frontier_find(ms, pp->p + 2, s);
  }
  return s;
}

/* Byte classes for the literal run consumer in match(). Bit 0 marks a byte
** that can start a plain literal pattern item: everything except the bytes
** the per-item switch handles specially ('\0', '(', ')', '$', L_ESC, '[' and
** '.'). Bit 1 marks a quantifier, which turns a preceding literal into a
** repeat and must go back to the switch. '^', '*', '+', '-' and '?' are
** ordinary literals in item-start position, so only bit 1 is set for the
** four quantifiers.
*/
static const uint8_t str_lit_bits[256] = {
  0x00,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,
  0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,
  0x01,0x01,0x01,0x01,0x00,0x00,0x01,0x01,0x00,0x00,0x03,0x03,0x01,0x03,0x00,0x01,
  0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x03,
  0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,
  0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x00,0x01,0x01,0x01,0x01,
  0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,
  0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,
  0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,
  0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,
  0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,
  0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,
  0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,
  0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,
  0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,
  0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01
};

static const char *match(MatchState *ms, const char *s, const char *p,
			 int depth);

static LJ_NOINLINE const char *matchbalance(MatchState *ms, const char *s,
					    const char *p)
{
  if (*p == 0 || *(p+1) == 0)
    lj_err_caller(ms->L, LJ_ERR_STRPATU);
  if (*s != *p) {
    return NULL;
  } else {
    int b = *p;
    int e = *(p+1);
    int cont = 1;
    while (++s < ms->src_end) {
      if (*s == e) {
	if (--cont == 0) return s+1;
      } else if (*s == b) {
	cont++;
      }
    }
  }
  return NULL;  /* string ends out of balance */
}

static LJ_NOINLINE const char *expand_capture_close(MatchState *ms,
						    const char *s, const char *e,
						    const char *p, int depth);

/* Close the pending capture at the end of the pattern or before an end
** anchor, preserving expand_capture_close()'s depth-limit diagnostics. These
** are the common tails after a quantified capture (`(%d+)' and `(%d+)$'), so
** handling them at the call site avoids an out-of-line call for every match.
*/
static LJ_AINLINE const char *capture_close_end(MatchState *ms, const char *e,
						int depth)
{
  int l = ms->pending;
  if (LJ_UNLIKELY(l < 0))
    lj_err_caller(ms->L, LJ_ERR_STRPATC);
  if (LJ_UNLIKELY(depth >= LJ_MAX_XLEVEL - 1))
    lj_err_caller(ms->L, LJ_ERR_STRPATX);
  ms->pending = ms->prevcap[l];
  ms->capture[l].len = e - ms->capture[l].init;
  return e;
}

static LJ_AINLINE const char *capture_close_dollar(MatchState *ms,
						   const char *e, int depth)
{
  int l = ms->pending;
  if (LJ_UNLIKELY(l < 0))
    lj_err_caller(ms->L, LJ_ERR_STRPATC);
  if (LJ_UNLIKELY(depth >= LJ_MAX_XLEVEL - 1))
    lj_err_caller(ms->L, LJ_ERR_STRPATX);
  if (LJ_UNLIKELY(e != ms->src_end))
    return NULL;  /* Shrinking the repeat cannot reach the end anchor. */
  ms->pending = ms->prevcap[l];
  ms->capture[l].len = e - ms->capture[l].init;
  return e;
}

static const char *max_expand(MatchState *ms, const char *s,
			      const char *p, const char *ep, int depth)
{
  ptrdiff_t i = 0;  /* counts maximum expand for item */
  if (p[0] == '.') {
    i = ms->src_end - s;  /* Matches every byte. */
  } else if (p[0] == L_ESC && ep == p+2) {
    int t = 0;
    switch (uchar(p[1])) {  /* Frequent single-character classes. */
    case 'a': t = LJ_CHAR_ALPHA; break;
    case 'c': t = LJ_CHAR_CNTRL; break;
    case 'd': t = LJ_CHAR_DIGIT; break;
    case 'g': t = LJ_CHAR_GRAPH; break;
    case 'l': t = LJ_CHAR_LOWER; break;
    case 'p': t = LJ_CHAR_PUNCT; break;
    case 's': t = LJ_CHAR_SPACE; break;
    case 'u': t = LJ_CHAR_UPPER; break;
    case 'w': t = LJ_CHAR_ALNUM; break;
    case 'x': t = LJ_CHAR_XDIGIT; break;
    default: break;
    }
    if (t) {
      while ((s+i)<ms->src_end && lj_char_isa(uchar(*(s+i)), t))
	i++;
    } else {
      while ((s+i)<ms->src_end && singlematch(ms, s+i, uchar(*(s+i)), p, ep))
	i++;
    }
  } else if (p[0] != '[') {
    int c = uchar(p[0]);  /* Single literal byte. */
    while ((s+i)<ms->src_end && uchar(*(s+i)) == c)
      i++;
  } else {  /* Bracket class too long to compile. */
    const char *ec = ep - 1;
    while ((s+i)<ms->src_end && matchbracketclass(uchar(*(s+i)), p, ec))
      i++;
  }
  /* A following `)' closes a capture. Handle retries directly in the
  ** capture-closing helper instead of recursing through match() per byte. */
  if (ep[1] == ')') {
    const char *tail = ep+2;
    if (LJ_LIKELY(*tail == '\0'))
      return capture_close_end(ms, s+i, depth);
    if (tail[0] == '$' && tail[1] == '\0')
      return capture_close_dollar(ms, s+i, depth);
    return expand_capture_close(ms, s, s+i, tail, depth);
  }
  /* keeps trying to match with the maximum repetitions */
  while (i>=0) {
    const char *res = match(ms, (s+i), ep+1, depth);
    if (res) return res;
    i--;  /* else didn't match; reduce 1 repetition to try again */
  }
  return NULL;
}

/* max_expand() for a compiled bracket class: the repetition count comes from
** one pass over the accept map, and the retry loop is the same.
*/
static LJ_NOINLINE const char *bclass_expand(MatchState *ms, const char *s,
					     const char *ep, PClassSlot *pc,
					     int depth)
{
  ptrdiff_t i = bclass_scan_run(pc, s, ms->src_end);
  const char *p = ep+1;
  if (*p == ')') {
    const char *tail = p+1;
    if (LJ_LIKELY(*tail == '\0'))
      return capture_close_end(ms, s+i, depth);
    if (tail[0] == '$' && tail[1] == '\0')
      return capture_close_dollar(ms, s+i, depth);
    return expand_capture_close(ms, s, s+i, tail, depth);
  }
  while (i>=0) {
    const char *res = match(ms, (s+i), p, depth);
    if (res) return res;
    i--;
  }
  return NULL;
}

/* min_expand() for a compiled class item. The recursive match can compile
** other classes and evict this descriptor from the cache, so revalidate it
** by pattern position before testing another byte.
*/
static const char *bclass_min_expand(MatchState *ms, const char *s,
				     const char *p, const char *ep,
				     PClassSlot *pc, int depth)
{
  const char *e = ms->src_end;
  uint32_t ptag = pc->tag;
  for (;;) {
    const char *res = match(ms, s, ep+1, depth);
    if (res != NULL)
      return res;
    if (LJ_UNLIKELY(pc->tag != ptag)) {
      pc = bclass_slot(ms, p);
      if (LJ_UNLIKELY(pc == NULL))
	return NULL;
      ptag = pc->tag;
    }
    if (s < e && bclass_ismatch(pc, uchar(*s)))
      s++;  /* try with one more repetition */
    else
      return NULL;
  }
}

static LJ_NOINLINE const char *min_expand(MatchState *ms, const char *s,
					  const char *p, const char *ep,
					  int depth)
{
  for (;;) {
    const char *res = match(ms, s, ep+1, depth);
    if (res != NULL)
      return res;
    else if (s<ms->src_end && singlematch(ms, s, uchar(*s), p, ep))
      s++;  /* try with one more repetition */
    else
      return NULL;
  }
}

static LJ_AINLINE const char *start_capture(MatchState *ms, const char *s,
					    const char *p, int depth)
{
  const char *res;
  int level = ms->level;
  int prev = ms->pending;
  if (level >= LUA_MAXCAPTURES) lj_err_caller(ms->L, LJ_ERR_STRCAPN);
  ms->capture[level].init = s;
  ms->capture[level].len = CAP_UNFINISHED;
  ms->prevcap[level] = (int8_t)prev;
  ms->pending = level;
  ms->level = level+1;
  if ((res=match(ms, s, p, depth)) == NULL) {  /* match failed? */
    ms->level--;  /* undo capture */
    ms->pending = prev;
  }
  return res;
}

/* Position capture `()' is rare; keep it out of the recursive match frame. */
static LJ_NOINLINE const char *start_capture_pos(MatchState *ms, const char *s,
						 const char *p, int depth)
{
  const char *res;
  int level = ms->level;
  if (level >= LUA_MAXCAPTURES) lj_err_caller(ms->L, LJ_ERR_STRCAPN);
  ms->capture[level].init = s;
  ms->capture[level].len = CAP_POSITION;
  ms->level = level+1;
  if ((res=match(ms, s, p, depth)) == NULL)  /* match failed? */
    ms->level--;  /* undo capture */
  return res;
}

/* Close the innermost unfinished capture. `pending` tracks it across
** start_capture()/end_capture(), so closing never scans down over already
** finished captures; `prevcap` restores the enclosing one on close/backtrack.
*/
static LJ_AINLINE const char *end_capture(MatchState *ms, const char *s,
					  const char *p, int depth)
{
  int l = ms->pending;
  const char *res;
  if (LJ_UNLIKELY(l < 0)) lj_err_caller(ms->L, LJ_ERR_STRPATC);
  ms->pending = ms->prevcap[l];
  ms->capture[l].len = s - ms->capture[l].init;  /* close capture */
  /* Fast finish for the two common trailing pattern tails, while keeping the
  ** recursive depth check on the boundary case. */
  if (LJ_LIKELY(depth < LJ_MAX_XLEVEL)) {
    if (*p == '\0')
      return s;
    if (p[0] == '$' && p[1] == '\0') {
      if (s == ms->src_end)
	return s;
      ms->capture[l].len = CAP_UNFINISHED;  /* undo capture */
      ms->pending = l;
      return NULL;
    }
  }
  if ((res = match(ms, s, p, depth)) == NULL) {  /* match failed? */
    ms->capture[l].len = CAP_UNFINISHED;  /* undo capture */
    ms->pending = l;
  }
  return res;
}

/* Retry a greedy repeat whose next pattern item closes a capture. Keep the
** capture closed at the enclosing pending level across retries and restore it
** only if every position fails, instead of reopening it through end_capture()
** per attempt. A plain literal tail rejects retry positions before touching
** any capture state or entering match().
*/
static LJ_NOINLINE const char *expand_capture_close(MatchState *ms,
						    const char *s, const char *e,
						    const char *p, int depth)
{
  int l = ms->pending;
  int prev;
  if (LJ_UNLIKELY(l < 0))
    lj_err_caller(ms->L, LJ_ERR_STRPATC);
  if (LJ_UNLIKELY(depth >= LJ_MAX_XLEVEL))
    lj_err_caller(ms->L, LJ_ERR_STRPATX);
  depth++;
  if (LJ_UNLIKELY(depth >= LJ_MAX_XLEVEL))
    lj_err_caller(ms->L, LJ_ERR_STRPATX);
  prev = ms->prevcap[l];
  ms->pending = prev;
  if (LJ_LIKELY(*p == '\0')) {
    ms->capture[l].len = e - ms->capture[l].init;
    return e;
  }
  if (p[0] == '$' && p[1] == '\0') {
    for (;;) {
      if (e == ms->src_end) {
	ms->capture[l].len = e - ms->capture[l].init;
	return e;
      }
      if (e == s)
	goto fail;
      e--;
    }
  }
  if (LJ_LIKELY((str_lit_bits[uchar(*p)] & 1) &&
		!(str_lit_bits[uchar(p[1])] & 2))) {
    int c = uchar(*p);
    for (;;) {
      if (LJ_LIKELY(e < ms->src_end && uchar(*e) == c)) {
	const char *res;
	ms->capture[l].len = e - ms->capture[l].init;
	/* The first literal byte is already verified, so enter match() at the
	** following item instead of testing it again. */
	res = match(ms, e+1, p+1, depth);
	if (res != NULL)
	  return res;
      }
      if (e == s)
	goto fail;
      e--;
    }
  }
  for (;;) {
    const char *res;
    ms->capture[l].len = e - ms->capture[l].init;
    res = match(ms, e, p, depth);
    if (res != NULL)
      return res;
    if (e == s)
      goto fail;
    e--;
  }
fail:
  ms->capture[l].len = CAP_UNFINISHED;
  ms->pending = l;
  return NULL;
}

static LJ_NOINLINE const char *match_capture(MatchState *ms, const char *s,
					     int l)
{
  size_t len;
  l = check_capture(ms, l);
  len = (size_t)ms->capture[l].len;
  if ((size_t)(ms->src_end-s) >= len &&
      memcmp(ms->capture[l].init, s, len) == 0)
    return s+len;
  else
    return NULL;
}

/* Evaluate a `%f' frontier item at p (pointing at the L_ESC) and return the
** pattern position just past the class on a match, or NULL when the frontier
** does not match. The compiled-class fast path and the plain classend()
** fallback both live here so match()'s hot frame has no frontier state or
** stack out-parameter.
*/
static LJ_NOINLINE const char *match_frontier(MatchState *ms, const char *s,
					      const char *p)
{
  const char *ep;
  char previous;
  p += 2;
  if (*p != '[')
    lj_err_caller(ms->L, LJ_ERR_STRPATB);
  if (ms->src_end - s >= LJ_PCLASS_MINSCAN) {
    PClassSlot *pc = bclass_slot(ms, p);
    if (pc != NULL) {
      previous = (s == ms->src_init) ? '\0' : *(s-1);
      if (bclass_ismatch(pc, uchar(previous)) ||
	  !bclass_ismatch(pc, uchar(*s)))
	return NULL;
      return p + pc->len;
    }
  }
  ep = classend(ms->L, p);  /* points to what is next */
  previous = (s == ms->src_init) ? '\0' : *(s-1);
  if (matchbracketclass(uchar(previous), p, ep-1) ||
      !matchbracketclass(uchar(*s), p, ep-1))
    return NULL;
  return ep;
}

static LJ_NOINLINE void pattern_prefix_load(MatchState *ms, GCstr *pat,
					    const char *p, PatternPrefix *pp,
					    PPfxSlot *ps)
{
  pp->pc = NULL;
  pp->ptag = 0;
  pattern_prefix_parse(ms, p, pp);
  if (pp->kind == PAT_SINGLE) {
    if (pp->p[0] == '[' || pp->p[0] == L_ESC) {
      PClassSlot *pc = bclass_slot(ms, pp->p);
      if (LJ_LIKELY(pc != NULL)) {
	pp->pc = pc;
	pp->ptag = pc->tag;
      }
    }
  } else if (pp->kind == PAT_FRONTIER) {
    PClassSlot *pc = bclass_slot(ms, pp->p + 2);
    if (LJ_LIKELY(pc != NULL)) {
      pp->pc = pc;
      pp->ptag = pc->tag;
    }
  }
  ps->pat = pat;
  ps->p = p;
  ps->kind = (uint8_t)pp->kind;
  ps->c = (uint8_t)pp->c;
  ps->poff = (uint32_t)(pp->p - p);
  ps->eoff = (uint32_t)(pp->ep - p);
  ps->pc = pp->pc;
  ps->ptag = pp->ptag;
}

static const char *match(MatchState *ms, const char *s, const char *p,
			 int depth)
{
  PClassSlot *rpc;
  if (++depth > LJ_MAX_XLEVEL)
    lj_err_caller(ms->L, LJ_ERR_STRPATX);
  init: /* using goto's to optimize tail recursion */
  /* Consume a run of unquantified plain literal items before the dispatch
  ** switch: patterns are mostly literals, so this avoids the switch and
  ** quantifier checks for the common item shape. */
  if (LJ_LIKELY(str_lit_bits[uchar(*p)] & 1) &&
      !(str_lit_bits[uchar(p[1])] & 2)) {
    for (;;) {
      if (s >= ms->src_end || uchar(*s) != uchar(*p))
	return NULL;
      s++; p++;
      if (!(str_lit_bits[uchar(*p)] & 1) ||
	  (str_lit_bits[uchar(p[1])] & 2))
	goto dispatch;
    }
  }
dispatch:
  switch (*p) {
  case '(':  /* start capture */
    if (LJ_UNLIKELY(*(p+1) == ')'))  /* position capture? */
      s = start_capture_pos(ms, s, p+2, depth);
    else
      s = start_capture(ms, s, p+1, depth);
    break;
  case ')':  /* end capture */
    s = end_capture(ms, s, p+1, depth);
    break;
  case L_ESC:
    switch (*(p+1)) {
    case 'b':  /* balanced string? */
      s = matchbalance(ms, s, p+2);
      if (s == NULL) break;
      p+=4;
      goto init;  /* else s = match(ms, s, p+4); */
    case 'f': {  /* frontier? */
      const char *ep = match_frontier(ms, s, p);
      if (ep != NULL) { p = ep; goto init; }
      s = NULL;
      break;
      }
    default:
      if (lj_char_isdigit(uchar(*(p+1)))) {  /* capture results (%0-%9)? */
	s = match_capture(ms, s, uchar(*(p+1)));
	if (s == NULL) break;
	p+=2;
	goto init;  /* else s = match(ms, s, p+2) */
      }
      {
	PClassSlot *pc = bclass_slot(ms, p);
	if (pc != NULL) {
	  const char *ep = p + pc->len;
	  switch (*ep) {
	  case '?': {  /* optional */
	    int m = s < ms->src_end && bclass_ismatch(pc, uchar(*s));
	    p = ep+1;
	    if (m) {
	      const char *res = match(ms, s+1, p, depth);
	      if (res != NULL) { s = res; break; }
	    }
	    goto init;
	    }
	  case '*':  /* 0 or more repetitions */
	    s = bclass_expand(ms, s, ep, pc, depth);
	    break;
	  case '+':  /* 1 or more repetitions */
	    if (s < ms->src_end && bclass_ismatch(pc, uchar(*s)))
	      s = bclass_expand(ms, s+1, ep, pc, depth);
	    else
	      s = NULL;
	    break;
	  case '-':  /* 0 or more repetitions (minimum) */
	    s = bclass_min_expand(ms, s, p, ep, pc, depth);
	    break;
	  default:
	    if (s < ms->src_end && bclass_ismatch(pc, uchar(*s))) {
	      s++; p=ep; rpc=pc; goto class_run;
	    }
	    s = NULL;
	    break;
	  }
	  break;
	}
      }
      goto dflt;  /* case default */
    }
    break;
  case '\0':  /* end of pattern */
    break;  /* match succeeded */
  case '$':
    /* is the `$' the last char in pattern? */
    if (*(p+1) != '\0') goto dflt;
    if (s != ms->src_end) s = NULL;  /* check end of string */
    break;
  case '[': {  /* bracket class item */
    /* Compiled bracket class for all subject lengths: one lookup yields both
    ** the class end and the accept set, so neither the class source nor the
    ** byte test is re-scanned per position. Classes too long to cache fall
    ** through to the plain path. */
    PClassSlot *pc = bclass_slot(ms, p);
    const char *ep;
    if (pc != NULL) {
      ep = p + pc->len;
      switch (*ep) {
      case '?': {  /* optional */
	int m = s < ms->src_end && bclass_ismatch(pc, uchar(*s));
	p = ep+1;
	if (m) {
	  const char *res = match(ms, s+1, p, depth);
	  if (res != NULL) { s = res; break; }
	}
	goto init;
	}
      case '*':  /* 0 or more repetitions */
	s = bclass_expand(ms, s, ep, pc, depth);
	break;
      case '+':  /* 1 or more repetitions */
	if (s < ms->src_end && bclass_ismatch(pc, uchar(*s)))
	  s = bclass_expand(ms, s+1, ep, pc, depth);
	else
	  s = NULL;
	break;
      case '-':  /* 0 or more repetitions (minimum) */
	s = bclass_min_expand(ms, s, p, ep, pc, depth);
	break;
      default:
	if (s < ms->src_end && bclass_ismatch(pc, uchar(*s))) {
	  s++; p=ep; rpc=pc; goto class_run;
	}
	s = NULL;
	break;
      }
      break;  /* Leave the pattern-item switch. */
    }
    /* fall through */
  }
  default: dflt: {  /* it is a pattern item */
    const char *ep;
    int m;
    if (*p == L_ESC || *p == '[' || *p == '.') {
      ep = classend(ms->L, p);  /* points to what is next */
      m = s<ms->src_end && singlematch(ms, s, uchar(*s), p, ep);
    } else {
      ep = p+1;  /* Single literal byte, no class to parse. */
      m = s<ms->src_end && uchar(*s) == uchar(*p);
    }
    switch (*ep) {
    case '?': {  /* optional */
      p = ep+1;
      if (m) {
	const char *res = match(ms, s+1, p, depth);
	if (res != NULL) { s = res; break; }
      }
      goto init;  /* else s = match(ms, s, ep+1); */
      }
    case '*':  /* 0 or more repetitions */
      s = max_expand(ms, s, p, ep, depth);
      break;
    case '+':  /* 1 or more repetitions */
      s = (m ? max_expand(ms, s+1, p, ep, depth) : NULL);
      break;
    case '-':  /* 0 or more repetitions (minimum) */
      s = min_expand(ms, s, p, ep, depth);
      break;
    default:
      if (m) {
	s++; p = ep;
	/* Consume consecutive plain literal items in a tight loop, so the
	** per-item switch only sees the first special or quantified item.
	** The table rejects specials/end-of-pattern and a following
	** quantifier, and the loop stops at the first source mismatch. */
	for (;;) {
	  if (!(str_lit_bits[uchar(*p)] & 1) ||
	      (str_lit_bits[uchar(p[1])] & 2))
	    goto dispatch;
	  if (s >= ms->src_end || uchar(*s) != uchar(*p))
	    break;
	  s++; p++;
	}
	s = NULL;
	break;
      }
      s = NULL;
      break;
    }
    break;
    }
  }
  return s;
class_run:
  /* Consume a run of adjacent unquantified single-byte class atoms in one
  ** tight loop. The previous descriptor is reused when the next item has
  ** the same source bytes, avoiding repeated dispatch and alias lookups. */
  for (;;) {
    PClassSlot *npc;
    const char *ep;
    if (*p == L_ESC) {
      int c = uchar(p[1]);
      if (LJ_UNLIKELY(c == '\0' || c == 'b' || c == 'f' ||
		      lj_char_isdigit(c)))
	goto init;  /* Special item: let dispatch handle it. */
      ep = p + 2;
      if (LJ_UNLIKELY(*ep == '?' || *ep == '*' || *ep == '+' || *ep == '-'))
	goto init;
      if (LJ_LIKELY(rpc != NULL && rpc->len == 2 &&
		    rpc->src[0] == L_ESC && rpc->src[1] == (uint8_t)c)) {
	npc = rpc;
      } else {
	npc = bclass_slot(ms, p);
	if (LJ_UNLIKELY(npc == NULL))
	  goto init;
      }
    } else if (*p == '[') {
      npc = bclass_slot(ms, p);
      if (LJ_UNLIKELY(npc == NULL))
	goto init;
      ep = p + npc->len;
      if (LJ_UNLIKELY(*ep == '?' || *ep == '*' || *ep == '+' || *ep == '-'))
	goto init;
    } else {
      goto init;
    }
    if (LJ_UNLIKELY(s >= ms->src_end) ||
	!bclass_ismatch(npc, uchar(*s))) {
      s = NULL;
      break;
    }
    /* Memoize the item at its own pattern position. Storing the advanced
    ** position would make a following, different class reuse this map. */
    ms->pc_memo = npc;
    ms->p_memo = p;
    s++; p = ep; rpc = npc;
  }
  return s;
}

static void push_onecapture(MatchState *ms, int i, const char *s, const char *e)
{
  lua_State *L = ms->L;
  if (i >= ms->level) {
    if (i == 0) {  /* ms->level == 0, too */
      GCstr *cs;  /* add whole match */
      lj_gc_check(L);
      cs = lj_str_new(L, s, (size_t)(e - s));
      setstrV(L, L->top, cs);
      incr_top(L);
    } else {
      lj_err_caller(L, LJ_ERR_STRCAPI);
    }
  } else {
    ptrdiff_t l = ms->capture[i].len;
    if (l == CAP_UNFINISHED) lj_err_caller(L, LJ_ERR_STRCAPU);
    if (l == CAP_POSITION) {
      setintptrV(L->top, ms->capture[i].init - ms->src_init + 1);
      incr_top(L);
    } else {
      GCstr *cs;
      lj_gc_check(L);
      cs = lj_str_new(L, ms->capture[i].init, (size_t)l);
      setstrV(L, L->top, cs);
      incr_top(L);
    }
  }
}

static LJ_AINLINE int push_captures(MatchState *ms, const char *s, const char *e)
{
  int i;
  int nlevels = (ms->level == 0 && s) ? 1 : ms->level;
  lua_State *L = ms->L;
  /* Avoid the out-of-line luaL_checkstack() call on the common path where
  ** the current stack frame already has room for the captures. */
  if (LJ_UNLIKELY(nlevels > LUAI_MAXCSTACK ||
      (L->top - L->base + nlevels) > LUAI_MAXCSTACK ||
      (mref(L->maxstack, TValue) - L->top) <= nlevels))
    luaL_checkstack(L, nlevels, "too many captures");
  /* One GC check covers the whole batch (skipped when nothing is pushed).
  ** Each string is stored into its stack slot before the next lj_str_new()
  ** call, so every earlier result stays anchored for the rest of the batch.
  ** The hoisted stack check above guarantees room below maxstack, so the
  ** stores need no per-capture overflow branch. */
  if (nlevels)
    lj_gc_check(L);
  for (i = 0; i < nlevels; i++) {
    if (i >= ms->level) {
      if (i == 0) {  /* ms->level == 0, too */
	GCstr *cs = lj_str_new(L, s, (size_t)(e - s));
	setstrV(L, L->top, cs);
	L->top++;
      } else {
	lj_err_caller(L, LJ_ERR_STRCAPI);
      }
    } else {
      ptrdiff_t l = ms->capture[i].len;
      if (l == CAP_UNFINISHED) lj_err_caller(L, LJ_ERR_STRCAPU);
      if (l == CAP_POSITION) {
	setintptrV(L->top, ms->capture[i].init - ms->src_init + 1);
	L->top++;
      } else {
	GCstr *cs = lj_str_new(L, ms->capture[i].init, (size_t)l);
	setstrV(L, L->top, cs);
	L->top++;
      }
    }
  }
  return nlevels;  /* number of strings pushed */
}

/* Length of the leading run of unquantified plain literal items in p.
** Mirrors str_lit_bits semantics used by match(): the run stops before any
** special item, NUL, or a byte followed by a quantifier. */
static LJ_AINLINE ptrdiff_t pattern_lit_run(const char *p)
{
  const char *q = p;
  uint8_t b = str_lit_bits[uchar(*q)];
  while (b & 1) {
    uint8_t nb = str_lit_bits[uchar(q[1])];
    if (nb & 2)
      break;
    q++;
    b = nb;
  }
  return q - p;
}

/* A leading literal run longer than this is checked with one memcmp() per
** candidate instead of the byte-at-a-time loop in match(). The gsub fast
** entry also requires a long enough source to amortize its setup. */
#define LJ_LIT_RUN_MIN	8
#define LJ_LIT_SRC_MIN	128

/* Compare a long leading literal run against the source at s. */
static LJ_AINLINE const char *pattern_lit_match(MatchState *ms,
						const char *q, ptrdiff_t n,
						const char *s)
{
  if (n > ms->src_end - s || memcmp(s, q, (size_t)n) != 0)
    return NULL;
  return s + n;
}

/* First position at or after s where the compiled class descriptor matches,
** or NULL if the rest of the source has no match. */
static LJ_AINLINE const char *bclass_slot_find(PClassSlot *pc, const char *s,
					       const char *e)
{
  return bclass_scan_find(pc, s, e);
}

/* First position at or after s where the single compiled class at p matches,
** or NULL if the rest of the source has no match. Uses the cached accept
** descriptor even on short subjects, and falls back to source parsing only
** for classes too long to cache.
*/
static const char *bclass_leaf_find(lua_State *L, const char *p,
				    const char *ep, const char *s, const char *e)
{
  PClassSlot *pc = bclass_lookup_leaf(L, p, (MSize)(ep - p));
  if (LJ_LIKELY(pc != NULL))
    return bclass_slot_find(pc, s, e);
  if (*p == '[') {
    const char *ec = ep - 1;
    while (s < e && !matchbracketclass(uchar(*s), p, ec))
      s++;
  } else {
    int cl = uchar(p[1]);
    while (s < e && !match_class(uchar(*s), cl))
      s++;
  }
  return s < e ? s : NULL;
}

static LJ_NOINLINE int str_find_class(lua_State *L, GCstr *s,
				      MSize st, GCstr *p)
{
  const char *src = strdata(s);
  const char *pstr = strdata(p);
  const char *q = bclass_leaf_find(L, pstr, pstr + p->len, src + st,
				   src + s->len);
  if (LJ_LIKELY(q != NULL)) {
    int32_t pos = (int32_t)(q - src);
    setintV(L->top-2, pos + 1);
    setintV(L->top-1, pos + 1);
    return 2;
  }
  setnilV(L->top-1);
  return 1;
}

/* Lean leaf for `class+' patterns (cached kind 2). Find the first class
** match and return the end of its maximal run, matching the greedy `+'
** semantics of the normal matcher without reserving str_find_aux()'s
** pattern frame, a MatchState or a recursive match() call.
*/
static LJ_NOINLINE int str_find_classplus(lua_State *L, GCstr *s,
					  MSize st, GCstr *p)
{
  const char *src = strdata(s);
  const char *end = src + s->len;
  const char *pstr = strdata(p);
  const char *q = src + st;
  const char *run;
  PClassSlot *pc = bclass_lookup_leaf(L, pstr, (MSize)(p->len - 1));
  if (LJ_LIKELY(pc != NULL)) {
    q = bclass_slot_find(pc, q, end);
    if (LJ_UNLIKELY(q == NULL)) {
      setnilV(L->top-1);
      return 1;
    }
    run = q + bclass_scan_run(pc, q, end);
  } else if (*pstr == '[') {
    const char *ec = pstr + p->len - 2;  /* At the closing ']'. */
    while (q < end && !matchbracketclass(uchar(*q), pstr, ec)) q++;
    if (q >= end) {
      setnilV(L->top-1);
      return 1;
    }
    run = q + 1;
    while (run < end && matchbracketclass(uchar(*run), pstr, ec)) run++;
  } else {
    int cl = uchar(pstr[1]);
    while (q < end && !match_class(uchar(*q), cl)) q++;
    if (q >= end) {
      setnilV(L->top-1);
      return 1;
    }
    run = q + 1;
    while (run < end && match_class(uchar(*run), cl)) run++;
  }
  setintV(L->top-2, (int32_t)(q - src) + 1);
  setintV(L->top-1, (int32_t)(run - src));
  return 2;
}

static int str_find_aux(lua_State *L, int find)
{
  TValue *o = L->base;
  GCstr *s, *p;
  int32_t start;
  MSize st;
  /* Inline the common string/string/integer argument shapes; keep the full
  ** lib helpers for coercion, defaults and errors. */
  if (LJ_LIKELY(o+1 < L->top && tvisstr(o) && tvisstr(o+1))) {
    s = strV(o);
    p = strV(o+1);
    if (o+2 >= L->top || tvisnil(o+2)) {
      start = 1;
    } else if (tvisnumber(o+2)) {
#if LJ_DUALNUM
      if (tvisint(o+2)) {
	start = intV(o+2);
      } else {
	start = lj_num2int(numV(o+2));
	setintV(o+2, start);
      }
#else
      start = lj_num2int(numV(o+2));
#endif
    } else {
      start = lj_lib_optint(L, 3, 1);
    }
  } else {
    s = lj_lib_checkstr(L, 1);
    p = lj_lib_checkstr(L, 2);
    start = lj_lib_optint(L, 3, 1);
  }
  if (start < 0) start += (int32_t)s->len; else start--;
  if (start < 0) start = 0;
  st = (MSize)start;
  if (st > s->len) {
#if LJ_52
    setnilV(L->top-1);
    return 1;
#else
    st = s->len;
#endif
  }
  if (find && ((L->base+3 < L->top && tvistruecond(L->base+3)) ||
	       !lj_str_haspattern(p))) {  /* Search for fixed string. */
    const char *q = lj_str_find(strdata(s)+st, strdata(p), s->len-st, p->len);
    if (q) {
      setintV(L->top-2, (int32_t)(q-strdata(s)) + 1);
      setintV(L->top-1, (int32_t)(q-strdata(s)) + (int32_t)p->len);
      return 2;
    }
  } else {  /* Search for pattern. */
    MatchState ms;
    PatternPrefix pp;
    const char *pstr = strdata(p);
    const char *sstr = strdata(s) + st;
    int anchor = 0;
    if (*pstr == '^') { pstr++; anchor = 1; }
    ms.L = L;
    ms.pc_memo = NULL;
    ms.p_memo = NULL;
    ms.pending = -1;
    ms.src_init = strdata(s);
    ms.src_end = strdata(s) + s->len;
    pattern_prefix(&ms, p, pstr, &pp);
    for (;;) {  /* Loop through string and try to match the pattern. */
      const char *q;
      if (!anchor) {
	sstr = pattern_find_start(&ms, &pp, sstr);
	if (sstr == NULL) break;
      }
      ms.level = 0;
      q = match(&ms, sstr, pstr, 0);
      if (q) {
	if (find) {
	  setintV(L->top++, (int32_t)(sstr-(strdata(s)-1)));
	  setintV(L->top++, (int32_t)(q-strdata(s)));
	  return push_captures(&ms, NULL, NULL) + 2;
	} else {
	  return push_captures(&ms, sstr, q);
	}
      }
      if (anchor || sstr >= ms.src_end) break;
      sstr++;
    }
  }
  setnilV(L->top-1);  /* Not found. */
  return 1;
}

/* Parse one cacheable class item for the anchored pattern leaf. Only
** `%class' (not the special %b/%f/%digit forms) and bracket classes up to
** LJ_PCLASS_MAXSRC are accepted; malformed or longer items return 0 so the
** normal matcher reports syntax errors or handles the long class itself.
*/
static int apat_item(const char *p, const char *pe, const char **epp,
		     MSize *lenp)
{
  if (p >= pe)
    return 0;
  if (*p == L_ESC) {
    int cl;
    if (p + 1 >= pe)
      return 0;
    cl = uchar(p[1]);
    if (cl == '\0' || cl == 'b' || cl == 'f' || lj_char_isdigit(cl))
      return 0;
    *epp = p + 2;
    *lenp = 2;
    return 1;
  } else if (*p == '[') {
    const char *q = p + 1;
    MSize len;
    if (q < pe && *q == '^')
      q++;
    for (;;) {
      if (q >= pe || *q == '\0')
	return 0;
      if (*q++ == L_ESC) {
	if (q >= pe || *q == '\0')
	  return 0;
	q++;  /* Skip the escaped byte. */
      }
      if (q < pe && *q == ']') {
	q++;
	break;
      }
    }
    len = (MSize)(q - p);
    if (len > LJ_PCLASS_MAXSRC)
      return 0;
    *epp = q;
    *lenp = len;
    return 1;
  }
  return 0;
}

/* Parse a cached class-pattern shape into one or two compiled class items.
** Anchored shapes:
**   ^item                  one unquantified class
**   ^item[?*+]             one quantified class
**   ^item1 item2[?*+]      two classes, first unquantified
** Unanchored pair shape (kind 3):
**   item1 item2            two adjacent unquantified class items
** A negative result (kind 0) is cached as well, so unsupported patterns only
** pay one cache lookup on later calls.
*/
static LJ_NOINLINE APatSlot *apat_load(lua_State *L, GCstr *pat,
				       APatSlot *ap)
{
  APatSlot tmp;
  const char *p = strdata(pat);
  const char *pe = p + pat->len;
  const char *e1, *e2;
  MSize l1 = 0, l2 = 0;
  tmp.pat = pat;
  tmp.p1 = tmp.p2 = NULL;
  tmp.pc1 = tmp.pc2 = NULL;
  tmp.tag1 = tmp.tag2 = 0;
  tmp.len1 = tmp.len2 = 0;
  tmp.kind = 0;
  tmp.q1 = tmp.q2 = 0;
  if (p < pe && *p == '^') {
    const char *p1 = p + 1;
    if (apat_item(p1, pe, &e1, &l1)) {
      if (e1 == pe) {
	tmp.kind = 1;
	tmp.q1 = 0;
      } else if (e1 + 1 == pe &&
		 (*e1 == '?' || *e1 == '*' || *e1 == '+')) {
	tmp.kind = 1;
	tmp.q1 = (uint8_t)*e1;
      } else if (apat_item(e1, pe, &e2, &l2)) {
	if (e2 == pe) {
	  tmp.kind = 2;
	  tmp.q2 = 0;
	} else if (e2 + 1 == pe &&
		   (*e2 == '?' || *e2 == '*' || *e2 == '+')) {
	  tmp.kind = 2;
	  tmp.q2 = (uint8_t)*e2;
	}
      }
      if (tmp.kind != 0) {
	tmp.p1 = p1;
	tmp.len1 = (uint8_t)l1;
	if (tmp.kind == 2) {
	  tmp.p2 = e1;
	  tmp.len2 = (uint8_t)l2;
	}
      }
    }
  } else if (apat_item(p, pe, &e1, &l1) &&
	     apat_item(e1, pe, &e2, &l2) && e2 == pe) {
    tmp.kind = 3;
    tmp.p1 = p;
    tmp.len1 = (uint8_t)l1;
    tmp.p2 = e1;
    tmp.len2 = (uint8_t)l2;
  }
  if (tmp.kind != 0) {
    PClassSlot *pc = bclass_lookup_leaf(L, tmp.p1, tmp.len1);
    tmp.pc1 = pc;
    tmp.tag1 = pc->tag;
    if (tmp.kind >= 2) {
      pc = bclass_lookup_leaf(L, tmp.p2, tmp.len2);
      tmp.pc2 = pc;
      tmp.tag2 = pc->tag;
    }
  }
  /* Commit only after both descriptors resolve, so an out-of-memory error
  ** while compiling cannot leave a partially populated cache entry. */
  *ap = tmp;
  return ap;
}

/* Lean entry for supported anchored patterns from string.find() and
** string.match(). Mirrors the argument/start normalization of the other
** class leaves; unsupported anchored patterns fall back to str_find_aux()
** through the cached negative APatSlot result.
*/
static LJ_NOINLINE int str_anchor_entry(lua_State *L, GCstr *s, GCstr *p,
					int find)
{
  TValue *o = L->base+2;
  int32_t start = 1;
  MSize st;
  global_State *g;
  APatSlot *ap;
  PClassSlot *pc1, *pc2 = NULL;
  const char *src, *end, *ms, *me;
  if (o < L->top && !tvisnil(o)) {
#if LJ_DUALNUM
    if (!tvisint(o))
      return str_find_aux(L, find);
    start = intV(o);
#else
    if (!tvisnumber(o))
      return str_find_aux(L, find);
    start = lj_num2int(numV(o));
#endif
  }
  if (start < 0) start += (int32_t)s->len; else start--;
  if (start < 0) start = 0;
  st = (MSize)start;
  if (LJ_UNLIKELY(st > s->len)) {
#if LJ_52
    setnilV(L->top-1);
    return 1;
#else
    st = s->len;
#endif
  }
  g = G(L);
  ap = &g->apat[lj_apat_hash(p) & LJ_APAT_MASK];
  if (LJ_UNLIKELY(ap->pat != p))
    apat_load(L, p, ap);
  if (LJ_UNLIKELY(ap->kind == 0))
    return str_find_aux(L, find);
  pc1 = ap->pc1;
  if (LJ_UNLIKELY(pc1->tag != ap->tag1)) {
    pc1 = bclass_lookup_leaf(L, ap->p1, ap->len1);
    ap->pc1 = pc1;
    ap->tag1 = pc1->tag;
  }
  if (ap->kind == 2) {
    pc2 = ap->pc2;
    if (LJ_UNLIKELY(pc2->tag != ap->tag2)) {
      pc2 = bclass_lookup_leaf(L, ap->p2, ap->len2);
      ap->pc2 = pc2;
      ap->tag2 = pc2->tag;
    }
  }
  src = strdata(s);
  end = src + s->len;
  ms = src + st;
  if (ap->kind == 1) {
    uint8_t q = ap->q1;
    const char *cur = ms;
    if (q == '+') {
      if (cur >= end || !bclass_ismatch(pc1, uchar(*cur)))
	goto fail;
      me = cur + bclass_scan_run(pc1, cur, end);
    } else if (q == '*') {
      me = cur + bclass_scan_run(pc1, cur, end);
    } else if (q == '?') {
      if (cur < end && bclass_ismatch(pc1, uchar(*cur)))
	cur++;
      me = cur;
    } else {
      if (cur >= end || !bclass_ismatch(pc1, uchar(*cur)))
	goto fail;
      me = cur + 1;
    }
  } else {
    uint8_t q = ap->q2;
    const char *cur = ms;
    if (cur >= end || !bclass_ismatch(pc1, uchar(*cur)))
      goto fail;
    cur++;
    if (q == '*') {
      me = cur + bclass_scan_run(pc2, cur, end);
    } else if (q == '+') {
      if (cur >= end || !bclass_ismatch(pc2, uchar(*cur)))
	goto fail;
      me = cur + bclass_scan_run(pc2, cur, end);
    } else if (q == '?') {
      if (cur < end && bclass_ismatch(pc2, uchar(*cur)))
	cur++;
      me = cur;
    } else {
      if (cur >= end || !bclass_ismatch(pc2, uchar(*cur)))
	goto fail;
      me = cur + 1;
    }
  }
  if (find) {
    setintV(L->top-2, (int32_t)(ms - src) + 1);
    setintV(L->top-1, (int32_t)(me - src));
    return 2;
  }
  lj_gc_check(L);
  setstrV(L, L->top-1, lj_str_new(L, ms, (size_t)(me - ms)));
  return 1;
fail:
  setnilV(L->top-1);
  return 1;
}

/* Lean fixed-string search used by string.find(). It handles already-validated
** string arguments and a plain start index, so it avoids the MatchState frame
** and six callee-saved registers str_find_aux() needs for the pattern path.
** Unusual argument types fall back to str_find_aux() for full coercion and
** error handling.
*/
static LJ_NOINLINE int str_find_fixed(lua_State *L, GCstr *s, GCstr *p)
{
  TValue *o = L->base+2;
  int32_t start = 1;
  MSize st;
  const char *q;
  if (o < L->top && !tvisnil(o)) {
#if LJ_DUALNUM
    if (!tvisint(o))
      return str_find_aux(L, 1);
    start = intV(o);
#else
    if (!tvisnumber(o))
      return str_find_aux(L, 1);
    start = lj_num2int(numV(o));
#endif
  }
  if (start < 0) start += (int32_t)s->len; else start--;
  if (start < 0) start = 0;
  st = (MSize)start;
  if (LJ_UNLIKELY(st > s->len)) {
#if LJ_52
    setnilV(L->top-1);
    return 1;
#else
    st = s->len;
#endif
  }
  q = lj_str_find(strdata(s)+st, strdata(p), s->len-st, p->len);
  if (LJ_LIKELY(q != NULL)) {
    setintV(L->top-2, (int32_t)(q-strdata(s)) + 1);
    setintV(L->top-1, (int32_t)(q-strdata(s)) + (int32_t)p->len);
    return 2;
  }
  setnilV(L->top-1);  /* Not found. */
  return 1;
}

/* Lean entry for a single-class or `class+' pattern already classified by
** the cached GCstr bits. Mirrors the argument/start handling of
** str_find_fixed(), then hands off to the class leaf without reserving
** str_find_aux()'s pattern frame or a MatchState. Non-integer start values
** fall back for coercion.
*/
static LJ_NOINLINE int str_find_class_entry(lua_State *L, GCstr *s,
					    GCstr *p, int plus)
{
  TValue *o = L->base+2;
  int32_t start = 1;
  MSize st;
  if (o < L->top && !tvisnil(o)) {
#if LJ_DUALNUM
    if (!tvisint(o))
      return str_find_aux(L, 1);
    start = intV(o);
#else
    if (!tvisnumber(o))
      return str_find_aux(L, 1);
    start = lj_num2int(numV(o));
#endif
  }
  if (start < 0) start += (int32_t)s->len; else start--;
  if (start < 0) start = 0;
  st = (MSize)start;
  if (LJ_UNLIKELY(st > s->len)) {
#if LJ_52
    setnilV(L->top-1);
    return 1;
#else
    st = s->len;
#endif
  }
  return plus ? str_find_classplus(L, s, st, p) :
		str_find_class(L, s, st, p);
}

static LJ_NOINLINE int str_find_capture_entry(lua_State *L, GCstr *s,
					      GCstr *pat);

LJLIB_CF(string_find)		LJLIB_REC(.)
{
  TValue *o = L->base;
  /* Fast dispatch for two string arguments: pure tail calls, so neither the
  ** fixed leaf nor the pattern path pays a wrapper prologue. The explicit
  ** plain flag is checked first, so pattern searches pay only that test and
  ** fall straight to str_find_aux(). The cached pattern bit lets unadorned
  ** literal searches take the leaf once the scan has run; the cached
  ** single-class bit likewise sends one-class patterns to the class leaf
  ** before str_find_aux() builds its pattern frame. */
  if (LJ_LIKELY(o+3 < L->top && tvistruecond(o+3))) {
    if (LJ_LIKELY(o+1 < L->top && tvisstr(o) && tvisstr(o+1)))
      return str_find_fixed(L, strV(o), strV(o+1));
  } else if (o+1 < L->top && tvisstr(o+1)) {
    GCstr *p = strV(o+1);
    if (o < L->top && tvisstr(o)) {
      GCstr *s = strV(o);
      if (*strdata(p) == '^')
	return str_anchor_entry(L, s, p, 1);
      if ((p->hashalg & (STR_PATTERN_KNOWN|STR_PATTERN_YES)) ==
	  STR_PATTERN_KNOWN)
	return str_find_fixed(L, s, p);
      {
	int ck = lj_str_class_kind(p);
	if (LJ_UNLIKELY(ck == 1 || ck == 2))
	  return str_find_class_entry(L, s, p, ck == 2);
      }
      if (memchr(strdata(p), '(', p->len) != NULL)
	return str_find_capture_entry(L, s, p);
    }
  }
  return str_find_aux(L, 1);
}

/* Lean leaf for an unadorned single-class `string.match()`. The cached
** GCstr classification in string_match() already rejected captures, anchors
** and quantifiers, so the match is exactly the first byte accepted by the
** leading class. Reuse the class-scan leaf without reserving str_find_aux()'s
** pattern frame or a MatchState; unusual arguments fall back for coercion.
*/
static LJ_NOINLINE int str_match_class(lua_State *L, GCstr *s, MSize st,
				       GCstr *p)
{
  const char *src = strdata(s);
  const char *pstr = strdata(p);
  const char *q = bclass_leaf_find(L, pstr, pstr + p->len, src + st,
				   src + s->len);
  if (LJ_LIKELY(q != NULL)) {
    lj_gc_check(L);
    setstrV(L, L->top-1, lj_str_new(L, q, 1));
    return 1;
  }
  setnilV(L->top-1);
  return 1;
}

static LJ_NOINLINE int str_match_class_entry(lua_State *L, GCstr *s,
					     GCstr *p)
{
  TValue *o = L->base+2;
  int32_t start = 1;
  MSize st;
  if (o < L->top && !tvisnil(o)) {
#if LJ_DUALNUM
    if (!tvisint(o))
      return str_find_aux(L, 0);
    start = intV(o);
#else
    if (!tvisnumber(o))
      return str_find_aux(L, 0);
    start = lj_num2int(numV(o));
#endif
  }
  if (start < 0) start += (int32_t)s->len; else start--;
  if (start < 0) start = 0;
  st = (MSize)start;
  if (LJ_UNLIKELY(st > s->len)) {
#if LJ_52
    setnilV(L->top-1);
    return 1;
#else
    st = s->len;
#endif
  }
  return str_match_class(L, s, st, p);
}

LJLIB_CF(string_match)
{
  TValue *o = L->base;
  if (LJ_LIKELY(o+1 < L->top && tvisstr(o) && tvisstr(o+1))) {
    GCstr *p = strV(o+1);
    if (*strdata(p) == '^')
      return str_anchor_entry(L, strV(o), p, 0);
    if (lj_str_class_kind(p) == 1)
      return str_match_class_entry(L, strV(o), p);
  }
  return str_find_aux(L, 0);
}

/* Fetch the cached pair descriptors for a kind-3 pattern from APatSlot,
** validating both install tags because callbacks or other patterns can evict
** a class slot between uses. Returns NULL if the pattern is not a pair shape.
*/
static LJ_AINLINE APatSlot *apat_pair_slot(lua_State *L, GCstr *pat)
{
  global_State *g = G(L);
  APatSlot *ap = &g->apat[lj_apat_hash(pat) & LJ_APAT_MASK];
  PClassSlot *pc1, *pc2;
  uint32_t t1, t2;
  if (LJ_UNLIKELY(ap->pat != pat))
    apat_load(L, pat, ap);
  if (LJ_UNLIKELY(ap->kind != 3))
    return NULL;
  pc1 = ap->pc1;
  t1 = ap->tag1;
  pc2 = ap->pc2;
  t2 = ap->tag2;
  while (LJ_UNLIKELY(pc1->tag != t1 || pc2->tag != t2)) {
    if (LJ_UNLIKELY(pc1->tag != t1)) {
      pc1 = bclass_lookup_leaf(L, ap->p1, ap->len1);
      t1 = pc1->tag;
      ap->pc1 = pc1;
      ap->tag1 = t1;
    }
    if (LJ_UNLIKELY(pc2->tag != t2)) {
      pc2 = bclass_lookup_leaf(L, ap->p2, ap->len2);
      t2 = pc2->tag;
      ap->pc2 = pc2;
      ap->tag2 = t2;
    }
  }
  return ap;
}

/* Resolve the compiled leading class descriptor for a kind-2 pattern
** (`class+') into the pattern-keyed GPatSlot cache. A long bracket class
** stores a NULL descriptor and the iterator uses the scalar byte test.
*/
static LJ_NOINLINE void gpat_load(lua_State *L, GCstr *pat, GPatSlot *gs)
{
  PClassSlot *pc = bclass_lookup_leaf(L, strdata(pat), pat->len - 1);
  gs->pat = pat;
  gs->pc = pc;
  gs->ptag = pc != NULL ? pc->tag : 0;
}

/* Lean iterator leaf for single-class `+' patterns (`%a+', `[^,]+', ...).
** The pattern classifier already rejected captures, anchors, empty matches
** and tails, so each yield is one search for the next matching byte and one
** maximal run scan through the cached accept map. No MatchState,
** pattern_prefix(), pattern_find_start() or max_expand() runs per yield.
*/
LJLIB_NOREG LJLIB_CF(string_gmatch_class_aux)
{
  GCstr *pat = strV(lj_lib_upvalue(L, 2));
  GCstr *str = strV(lj_lib_upvalue(L, 1));
  TValue *tvpos = lj_lib_upvalue(L, 3);
  const char *p = strdata(pat);
  MSize plen = pat->len;
  const char *src = strdata(str);
  const char *end = src + str->len;
  const char *s = src + tvpos->u32.lo;
  global_State *g = G(L);
  GPatSlot *gs = &g->gpat[lj_gpat_hash(pat) & LJ_GPAT_MASK];
  PClassSlot *pc;
  const char *q, *e;
  if (LJ_UNLIKELY(gs->pat != pat))
    gpat_load(L, pat, gs);
  pc = gs->pc;
  if (LJ_UNLIKELY(pc != NULL && pc->tag != gs->ptag)) {
    pc = bclass_lookup_leaf(L, p, plen - 1);
    gs->pc = pc;
    gs->ptag = pc != NULL ? pc->tag : 0;
  }
  if (LJ_LIKELY(pc != NULL)) {
    q = bclass_scan_find(pc, s, end);
    if (LJ_UNLIKELY(q == NULL))
      return 0;  /* No further match. */
    e = q + bclass_scan_run(pc, q, end);
  } else {
    const char *ec = p + plen - 2;  /* At the closing ']'. */
    q = s;
    while (q < end && !matchbracketclass(uchar(*q), p, ec))
      q++;
    if (q >= end)
      return 0;
    e = q + 1;
    while (e < end && matchbracketclass(uchar(*e), p, ec))
      e++;
  }
  tvpos->u32.lo = (uint32_t)(e - src);
  if (LJ_UNLIKELY((L->top - L->base + 1) > LUAI_MAXCSTACK ||
      (mref(L->maxstack, TValue) - L->top) <= 1))
    luaL_checkstack(L, 1, "too many captures");
  lj_gc_check(L);
  setstrV(L, L->top, lj_str_new(L, q, (size_t)(e - q)));
  L->top++;
  return 1;
}

static int lj_cf_string_gmatch_aux(lua_State *L);

/* Lean iterator leaf for two adjacent unquantified single-byte class items
** (`%a%a', `[a-z][a-z]', ...). The pattern classifier accepted only cacheable
** class atoms with no captures, anchors, quantifiers or tail, so each yield
** searches a matched pair directly and returns the two matched bytes without
** entering match() or building a MatchState.
*/
LJLIB_NOREG LJLIB_CF(string_gmatch_class_pair_aux)
{
  GCstr *pat = strV(lj_lib_upvalue(L, 2));
  GCstr *str = strV(lj_lib_upvalue(L, 1));
  TValue *tvpos = lj_lib_upvalue(L, 3);
  const char *src = strdata(str);
  const char *end = src + str->len;
  const char *s = src + tvpos->u32.lo;
  APatSlot *ap = apat_pair_slot(L, pat);
  const char *q;
  if (LJ_UNLIKELY(ap == NULL))
    return lj_cf_string_gmatch_aux(L);
  q = bclass_pair_find(ap->pc1, ap->pc2, s, end);
  if (q == NULL)
    return 0;
  tvpos->u32.lo = (uint32_t)(q + 2 - src);
  if (LJ_UNLIKELY((L->top - L->base + 1) > LUAI_MAXCSTACK ||
      (mref(L->maxstack, TValue) - L->top) <= 1))
    luaL_checkstack(L, 1, "too many captures");
  lj_gc_check(L);
  setstrV(L, L->top, lj_str_new(L, q, 2));
  L->top++;
  return 1;
}


/* Parse a literal run of a simple capture pattern. Returns 0 when the next
** pattern item is special or a literal is quantified (the general matcher
** handles those, including syntax errors). */
static int gcap_lit_run(const char **pp, const char *pe,
                        const char **lp, uint32_t *lenp)
{
  const char *p = *pp, *q = p;
  while (q < pe) {
    uint8_t b = (uint8_t)*q;
    if (!(str_lit_bits[b] & 1))
      break;
    if (q + 1 < pe && (str_lit_bits[(uint8_t)q[1]] & 2))
      return 0;
    q++;
  }
  *lp = p;
  *lenp = (uint32_t)(q - p);
  *pp = q;
  return 1;
}

/* Parse and resolve a simple class-run capture pattern:
**   literal-run? (class-item[?*+]? class-item[?*+]?)? ...
** up to three captures separated and followed by literal runs. A variable
** run followed by a literal must be disjoint from that literal's first byte,
** so greedy matching is deterministic and needs no backtracking. Malformed,
** special, non-greedy and ambiguous shapes are cached as unsupported. */
static LJ_NOINLINE void gcap_load(lua_State *L, GCstr *pat, GCapSlot *cs)
{
  GCapSlot tmp;
  const char *p = strdata(pat), *pe = p + pat->len;
  memset(&tmp, 0, sizeof(tmp));
  tmp.pat = pat;
  if (!gcap_lit_run(&p, pe, &tmp.lit[0], &tmp.litlen[0]))
    goto done;
  while (p < pe && *p == '(') {
    GCapTrace *ct;
    if (tmp.ncap >= 3)
      goto done;
    if (tmp.ncap >= 1 && tmp.litlen[tmp.ncap] == 0)
      goto done;  /* Adjacent captures need a literal separator. */
    ct = &tmp.cap[tmp.ncap];
    p++;  /* Skip '(' */
    ct->nitem = 0;
    while (p < pe && *p != ')') {
      const char *e;
      MSize len;
      GCapItem *it;
      if (ct->nitem >= 2)
        goto done;
      if (!apat_item(p, pe, &e, &len))
        goto done;
      it = &ct->item[ct->nitem];
      it->p = p;
      it->len = (uint16_t)len;
      it->q = 0;
      it->pc = NULL;
      it->tag = 0;
      p = e;
      if (p < pe && (*p == '?' || *p == '*' || *p == '+')) {
        it->q = (uint8_t)*p++;
      } else if (p < pe && *p == '-') {
        goto done;  /* Non-greedy repeat: use the general matcher. */
      }
      ct->nitem++;
    }
    if (ct->nitem == 0 || p >= pe || *p != ')')
      goto done;
    p++;
    if (ct->nitem == 2 && ct->item[0].q != 0)
      goto done;  /* Ambiguous adjacent variable items. */
    tmp.ncap++;
    if (!gcap_lit_run(&p, pe, &tmp.lit[tmp.ncap], &tmp.litlen[tmp.ncap]))
      goto done;
  }
  if (p != pe || tmp.ncap == 0)
    goto done;
  if (tmp.litlen[0] == 0) {
    GCapTrace *c0 = &tmp.cap[0];
    if (c0->nitem == 1 &&
        (c0->item[0].q == '*' || c0->item[0].q == '?'))
      goto done;  /* Empty-capable start cannot use the class find scan. */
  }
  {
    int ci, j;
    for (ci = 0; ci < (int)tmp.ncap; ci++) {
      GCapTrace *ct = &tmp.cap[ci];
      for (j = 0; j < (int)ct->nitem; j++) {
        GCapItem *it = &ct->item[j];
        PClassSlot *pc = bclass_lookup_leaf(L, it->p, it->len);
        if (LJ_UNLIKELY(pc == NULL))
          goto done;
        it->pc = pc;
        it->tag = pc->tag;
      }
      {
        GCapItem *last = &ct->item[ct->nitem-1];
        uint32_t ll = tmp.litlen[ci+1];
        if (ll > 0 && (last->q == '?' || last->q == '*' || last->q == '+') &&
            bclass_ismatch(last->pc, (uint8_t)tmp.lit[ci+1][0]))
          goto done;
      }
    }
  }
  tmp.kind = 1;
  if (tmp.ncap == 2 && tmp.litlen[0] == 0 && tmp.litlen[1] == 1 &&
      tmp.litlen[2] == 0 && tmp.cap[0].nitem == 1 &&
      tmp.cap[0].item[0].q == '+' && tmp.cap[1].nitem == 1 &&
      tmp.cap[1].item[0].q == '+')
    tmp.kind = 2;  /* Two `class+' captures split by a one-byte literal. */
  else if (tmp.ncap == 1 && tmp.litlen[0] == 0 && tmp.litlen[1] == 0 &&
           tmp.cap[0].nitem == 1 && tmp.cap[0].item[0].q == '+')
    tmp.kind = 3;  /* One bare `class+' capture. */
  else if (tmp.ncap == 1 && tmp.litlen[0] == 1 && tmp.litlen[1] == 0 &&
           tmp.cap[0].nitem == 1 && tmp.cap[0].item[0].q == '+')
    tmp.kind = 4;  /* One `class+' capture preceded by a one-byte literal. */
done:
  *cs = tmp;
}

static LJ_AINLINE GCapSlot *gcap_slot(lua_State *L, GCstr *pat)
{
  global_State *g = G(L);
  GCapSlot *cs = &g->gcap[lj_gcap_hash(pat) & LJ_GCAP_MASK];
  if (LJ_UNLIKELY(cs->pat != pat))
    gcap_load(L, pat, cs);
  return cs;
}

/* Find a literal run in the rest of the subject for the capture leaf. */
static LJ_AINLINE const char *gcap_find_lit(const char *lit, uint32_t ll,
                                            const char *s, const char *end)
{
  if (LJ_UNLIKELY((size_t)(end - s) < (size_t)ll))
    return NULL;
  if (ll == 1)
    return (const char *)memchr(s, (uint8_t)lit[0], (size_t)(end - s));
  for (;;) {
    const char *found = (const char *)memchr(s, (uint8_t)lit[0],
                                             (size_t)(end - s));
    if (found == NULL || (size_t)(end - found) < (size_t)ll)
      return NULL;
    if (memcmp(found + 1, lit + 1, (size_t)(ll - 1)) == 0)
      return found;
    s = found + 1;
  }
}

/* Revalidate every cached class descriptor on the capture cache entry.
** A callback or another pattern can evict a descriptor; resolving by the
** item's own pattern position keeps the cached source bytes and install tags
** consistent even when several items share a slot. */
static LJ_AINLINE void gcap_revalidate(lua_State *L, GCapSlot *cs)
{
  global_State *g = G(L);
  if (LJ_LIKELY(cs->gen == g->pclass_gen))
    return;
  for (;;) {
    int ci, j, changed = 0;
    for (ci = 0; ci < (int)cs->ncap; ci++) {
      GCapTrace *ct = &cs->cap[ci];
      for (j = 0; j < (int)ct->nitem; j++) {
        GCapItem *it = &ct->item[j];
        if (LJ_UNLIKELY(it->pc->tag != it->tag)) {
          PClassSlot *pc = bclass_lookup_leaf(L, it->p, it->len);
          it->pc = pc;
          it->tag = pc->tag;
          changed = 1;
        }
      }
    }
    if (!changed) {
      cs->gen = g->pclass_gen;
      return;
    }
  }
}

/* Scan the next simple capture match at or after s. Returns its start and
** fills the capture bounds and match end; NULL when no further match exists.
** Literal runs use memchr() and class runs use the compiled accept map. */
static LJ_AINLINE const char *gcap_find_match(GCapSlot *cs, const char *s,
                                              const char *end,
                                              const char *capstart[3],
                                              const char *capend[3],
                                              const char **endp)
{
  const char *q;
  if (cs->kind == 2) {
    /* Lean path for `(class+)=... (class+)' with a one-byte separator. */
    const GCapItem *it0 = &cs->cap[0].item[0];
    const GCapItem *it1 = &cs->cap[1].item[0];
    char sep = cs->lit[1][0];
    for (;;) {
      const char *cur, *c1, *e1;
      q = bclass_scan_find(it0->pc, s, end);
      if (q == NULL)
        return NULL;
      cur = q + 1;
      cur += bclass_scan_run(it0->pc, cur, end);
      if (LJ_UNLIKELY(cur >= end || *cur != sep)) {
        s = q + 1;
        continue;
      }
      c1 = cur + 1;
      if (LJ_UNLIKELY(c1 >= end ||
                      !bclass_ismatch(it1->pc, (uint8_t)*c1))) {
        s = q + 1;
        continue;
      }
      e1 = c1 + 1;
      e1 += bclass_scan_run(it1->pc, e1, end);
      capstart[0] = q;
      capend[0] = cur;
      capstart[1] = c1;
      capend[1] = e1;
      *endp = e1;
      return q;
    }
  }
  if (cs->kind == 3) {
    const GCapItem *it = &cs->cap[0].item[0];
    const char *cur;
    q = bclass_scan_find(it->pc, s, end);
    if (q == NULL)
      return NULL;
    cur = q + 1;
    cur += bclass_scan_run(it->pc, cur, end);
    capstart[0] = q;
    capend[0] = cur;
    *endp = cur;
    return q;
  }
  if (cs->kind == 4) {
    const GCapItem *it = &cs->cap[0].item[0];
    uint8_t lead = (uint8_t)cs->lit[0][0];
    for (;;) {
      const char *cur;
      q = (const char *)memchr(s, lead, (size_t)(end - s));
      if (q == NULL)
        return NULL;
      cur = q + 1;
      if (LJ_LIKELY(cur < end && bclass_ismatch(it->pc, (uint8_t)*cur))) {
        cur++;
        cur += bclass_scan_run(it->pc, cur, end);
        capstart[0] = q + 1;
        capend[0] = cur;
        *endp = cur;
        return q;
      }
      s = q + 1;
    }
  }
  for (;;) {
    const char *cur;
    int ci, initial = 0;
    if (cs->litlen[0] > 0) {
      q = gcap_find_lit(cs->lit[0], cs->litlen[0], s, end);
      if (q == NULL)
        return NULL;
      cur = q + cs->litlen[0];
    } else {
      GCapTrace *c0 = &cs->cap[0];
      q = bclass_scan_find(c0->item[0].pc, s, end);
      if (q == NULL)
        return NULL;
      cur = q;
      initial = 1;
    }
    for (ci = 0; ci < (int)cs->ncap; ci++) {
      GCapTrace *ct = &cs->cap[ci];
      const char *cstart = cur;
      GCapItem *it;
      uint8_t qv;
      if (initial && ci == 0) {
        initial = 0;
        if (ct->nitem == 2) {
          cur++;  /* First item matched by the candidate scan. */
          it = &ct->item[1];
          qv = it->q;
          if (qv == '*') {
            cur += bclass_scan_run(it->pc, cur, end);
          } else if (qv == '+') {
            if (LJ_UNLIKELY(cur >= end ||
                            !bclass_ismatch(it->pc, (uint8_t)*cur)))
              goto fail;
            cur++;
            cur += bclass_scan_run(it->pc, cur, end);
          } else if (qv == '?') {
            if (cur < end && bclass_ismatch(it->pc, (uint8_t)*cur))
              cur++;
          } else {
            if (LJ_UNLIKELY(cur >= end ||
                            !bclass_ismatch(it->pc, (uint8_t)*cur)))
              goto fail;
            cur++;
          }
          goto cap_done;
        }
        it = &ct->item[0];
        if (it->q == '+') {
          cur++;
          cur += bclass_scan_run(it->pc, cur, end);
        } else {
          cur++;
        }
        goto cap_done;
      }
      if (ct->nitem == 2) {
        it = &ct->item[0];
        if (LJ_UNLIKELY(cur >= end || !bclass_ismatch(it->pc, (uint8_t)*cur)))
          goto fail;
        cur++;
        it = &ct->item[1];
      } else {
        it = &ct->item[0];
      }
      qv = it->q;
      if (qv == '*') {
        cur += bclass_scan_run(it->pc, cur, end);
      } else if (qv == '+') {
        if (LJ_UNLIKELY(cur >= end || !bclass_ismatch(it->pc, (uint8_t)*cur)))
          goto fail;
        cur++;
        cur += bclass_scan_run(it->pc, cur, end);
      } else if (qv == '?') {
        if (cur < end && bclass_ismatch(it->pc, (uint8_t)*cur))
          cur++;
      } else {
        if (LJ_UNLIKELY(cur >= end || !bclass_ismatch(it->pc, (uint8_t)*cur)))
          goto fail;
        cur++;
      }
    cap_done:
      capstart[ci] = cstart;
      capend[ci] = cur;
      {
        uint32_t ll = cs->litlen[ci+1];
        if (ll > 0) {
          if (LJ_LIKELY(ll == 1)) {
            if (LJ_UNLIKELY(cur >= end || *cur != cs->lit[ci+1][0]))
              goto fail;
          } else if (LJ_UNLIKELY((size_t)(end - cur) < ll ||
                                 memcmp(cur, cs->lit[ci+1], ll) != 0)) {
            goto fail;
          }
          cur += ll;
        }
      }
    }
    *endp = cur;
    return q;
  fail:
    s = q + 1;
    if (s > end)
      return NULL;
  }
}

/* Lean `string.find()` leaf for cached deterministic class-run capture
** patterns. The capture cache already resolved up to three simple class
** captures separated by literal runs; this path avoids str_find_aux()'s
** MatchState, pattern_prefix() and recursive match() while keeping argument
** coercion, start normalization and plain-flag fallbacks unchanged.
*/
static LJ_NOINLINE int str_find_capture_entry(lua_State *L, GCstr *s,
					      GCstr *pat)
{
  TValue *o = L->base+2;
  int32_t start = 1;
  MSize st;
  const char *src, *end;
  const char *capstart[3], *capend[3], *q, *match_end;
  GCapSlot *cs;
  int ncap, i;
  if (o < L->top && !tvisnil(o)) {
#if LJ_DUALNUM
    if (!tvisint(o))
      return str_find_aux(L, 1);
    start = intV(o);
#else
    if (!tvisnumber(o))
      return str_find_aux(L, 1);
    start = lj_num2int(numV(o));
#endif
  }
  if (start < 0) start += (int32_t)s->len; else start--;
  if (start < 0) start = 0;
  st = (MSize)start;
  if (LJ_UNLIKELY(st > s->len)) {
#if LJ_52
    setnilV(L->top-1);
    return 1;
#else
    st = s->len;
#endif
  }
  cs = gcap_slot(L, pat);
  if (LJ_UNLIKELY(cs->kind == 0))
    return str_find_aux(L, 1);
  gcap_revalidate(L, cs);
  src = strdata(s);
  end = src + s->len;
  q = gcap_find_match(cs, src + st, end, capstart, capend, &match_end);
  if (LJ_LIKELY(q != NULL)) {
    ncap = (int)cs->ncap;
    if (LJ_UNLIKELY(ncap > LUAI_MAXCSTACK ||
	(L->top - L->base + ncap + 2) > LUAI_MAXCSTACK ||
	(mref(L->maxstack, TValue) - L->top) <= ncap + 2))
      luaL_checkstack(L, ncap + 2, "too many captures");
    lj_gc_check(L);
    setintV(L->top++, (int32_t)(q - src) + 1);
    setintV(L->top++, (int32_t)(match_end - src));
    for (i = 0; i < ncap; i++) {
      GCstr *cstr = lj_str_new(L, capstart[i],
			       (size_t)(capend[i] - capstart[i]));
      setstrV(L, L->top, cstr);
      L->top++;
    }
    return ncap + 2;
  }
  setnilV(L->top-1);
  return 1;
}

/* Lean iterator leaf for simple class-run capture patterns: up to three
** `(class-run)' captures with literal runs before, between and after. The
** cached descriptors are tag-validated on every yield and re-resolved when a
** callback or another pattern evicts a class slot; unsupported shapes and
** any late parse miss fall back to string_gmatch_aux(). */
LJLIB_NOREG LJLIB_CF(string_gmatch_capture_aux)
{
  GCstr *pat = strV(lj_lib_upvalue(L, 2));
  GCstr *str = strV(lj_lib_upvalue(L, 1));
  TValue *tvpos = lj_lib_upvalue(L, 3);
  const char *src = strdata(str);
  const char *end = src + str->len;
  const char *s = src + tvpos->u32.lo;
  GCapSlot *cs = gcap_slot(L, pat);
  const char *capstart[3], *capend[3], *q, *cur;
  if (LJ_UNLIKELY(cs->kind == 0))
    return lj_cf_string_gmatch_aux(L);
  gcap_revalidate(L, cs);
  q = gcap_find_match(cs, s, end, capstart, capend, &cur);
  if (q == NULL)
    return 0;
  {
    int ncap = (int)cs->ncap;
    uint32_t pos = (uint32_t)(cur - src);
    int i;
    if (cur == q)
      pos++;  /* Ensure progress for empty matches. */
    tvpos->u32.lo = pos;
    if (LJ_UNLIKELY(ncap > LUAI_MAXCSTACK ||
        (L->top - L->base + ncap) > LUAI_MAXCSTACK ||
        (mref(L->maxstack, TValue) - L->top) <= ncap))
      luaL_checkstack(L, ncap, "too many captures");
    lj_gc_check(L);
    for (i = 0; i < ncap; i++) {
      GCstr *cstr = lj_str_new(L, capstart[i],
                               (size_t)(capend[i] - capstart[i]));
      setstrV(L, L->top, cstr);
      L->top++;
    }
    return ncap;
  }
}

LJLIB_NOREG LJLIB_CF(string_gmatch_aux)
{
  GCstr *pat = strV(lj_lib_upvalue(L, 2));
  const char *p = strdata(pat);
  GCstr *str = strV(lj_lib_upvalue(L, 1));
  const char *s = strdata(str);
  TValue *tvpos = lj_lib_upvalue(L, 3);
  const char *src = s + tvpos->u32.lo;
  MatchState ms;
  PatternPrefix pp;
  ms.L = L;
  ms.pc_memo = NULL;
  ms.p_memo = NULL;
  ms.pending = -1;
  ms.src_init = s;
  ms.src_end = s + str->len;
  pattern_prefix(&ms, pat, p, &pp);
  for (; src <= ms.src_end; src++) {
    const char *e;
    src = pattern_find_start(&ms, &pp, src);
    if (src == NULL) break;
    ms.level = 0;
    if ((e = match(&ms, src, p, 0)) != NULL) {
      int32_t pos = (int32_t)(e - s);
      if (e == src) pos++;  /* Ensure progress for empty match. */
      tvpos->u32.lo = (uint32_t)pos;
      return push_captures(&ms, src, e);
    }
  }
  return 0;  /* not found */
}

LJLIB_CF(string_gmatch)
{
  GCstr *p;
  lj_lib_checkstr(L, 1);
  p = lj_lib_checkstr(L, 2);
  L->top = L->base+3;
  (L->top-1)->u64 = 0;
  {
    int ck = lj_str_class_kind(p);
    if (ck == 2)
      lj_lib_pushcc(L, lj_cf_string_gmatch_class_aux,
		    FF_string_gmatch_class_aux, 3);
    else if (ck == 3)
      lj_lib_pushcc(L, lj_cf_string_gmatch_class_pair_aux,
		    FF_string_gmatch_class_pair_aux, 3);
    else if (gcap_slot(L, p)->kind != 0)
      lj_lib_pushcc(L, lj_cf_string_gmatch_capture_aux,
		    FF_string_gmatch_capture_aux, 3);
    else
      lj_lib_pushcc(L, lj_cf_string_gmatch_aux, FF_string_gmatch_aux, 3);
  }
  return 1;
}

static void add_capture(MatchState *ms, luaL_Buffer *b, int i,
			const char *s, const char *e)
{
  if (i >= ms->level) {
    if (i == 0)  /* ms->level == 0, too */
      luaL_addlstring(b, s, (size_t)(e - s));
    else
      lj_err_caller(ms->L, LJ_ERR_STRCAPI);
  } else {
    ptrdiff_t l = ms->capture[i].len;
    if (l == CAP_UNFINISHED) lj_err_caller(ms->L, LJ_ERR_STRCAPU);
    if (l == CAP_POSITION) {
      push_onecapture(ms, i, s, e);
      luaL_addvalue(b);
    } else {
      /* Copy the captured bytes directly. Interning the substring only to
      ** copy it into the output buffer just adds GC work to every gsub().
      */
      luaL_addlstring(b, ms->capture[i].init, (size_t)l);
    }
  }
}

typedef struct GSubRepl {
  const char *s;	/* Replacement template, NULL for function/table. */
  size_t l;		/* Template length. */
} GSubRepl;

static void add_s(MatchState *ms, luaL_Buffer *b, const char *s, const char *e,
		  GSubRepl r)
{
  size_t i, l = r.l;
  const char *news = r.s;
  for (i = 0; i < l; i++) {
    if (news[i] != L_ESC) {
      luaL_addchar(b, news[i]);
    } else {
      i++;  /* skip ESC */
      if (!lj_char_isdigit(uchar(news[i]))) {
	luaL_addchar(b, news[i]);
      } else if (news[i] == '0') {
	luaL_addlstring(b, s, (size_t)(e - s));
      } else {
	add_capture(ms, b, news[i] - '1', s, e);
      }
    }
  }
}

static void add_value(MatchState *ms, luaL_Buffer *b,
		      const char *s, const char *e, GSubRepl r)
{
  lua_State *L = ms->L;
  if (r.s != NULL) {
    add_s(ms, b, s, e, r);
    return;
  }
  switch (lua_type(L, 3)) {
    case LUA_TFUNCTION: {
      int n;
      lua_pushvalue(L, 3);
      n = push_captures(ms, s, e);
      lua_call(L, n, 1);
      break;
    }
    case LUA_TTABLE: {
      push_onecapture(ms, 0, s, e);
      lua_gettable(L, 3);
      break;
    }
  }
  if (!lua_toboolean(L, -1)) {  /* nil or false? */
    lua_pop(L, 1);
    lua_pushlstring(L, s, (size_t)(e - s));  /* keep original text */
  } else if (!lua_isstring(L, -1)) {
    lj_err_callerv(L, LJ_ERR_STRGSRV, luaL_typename(L, -1));
  }
  luaL_addvalue(b);  /* add result to accumulator */
}

/* Cold copies of the replacement helpers for the long-run gsub loop.
** Keeping the common add_value()/add_s()/add_capture() call graph unchanged
** preserves the compiler's inlining into string_gsub_core() for short
** patterns, which is otherwise perturbed by the extra cold callers.
*/
static LJ_NOINLINE LJ_STRING_COLD void
add_capture_lit(MatchState *ms, luaL_Buffer *b, int i,
		const char *s, const char *e)
{
  if (i >= ms->level) {
    if (i == 0)  /* ms->level == 0, too */
      luaL_addlstring(b, s, (size_t)(e - s));
    else
      lj_err_caller(ms->L, LJ_ERR_STRCAPI);
  } else {
    ptrdiff_t l = ms->capture[i].len;
    if (l == CAP_UNFINISHED) lj_err_caller(ms->L, LJ_ERR_STRCAPU);
    if (l == CAP_POSITION) {
      push_onecapture(ms, i, s, e);
      luaL_addvalue(b);
    } else {
      /* Copy the captured bytes directly. Interning the substring only to
      ** copy it into the output buffer just adds GC work to every gsub().
      */
      luaL_addlstring(b, ms->capture[i].init, (size_t)l);
    }
  }
}

static LJ_NOINLINE LJ_STRING_COLD void
add_s_lit(MatchState *ms, luaL_Buffer *b, const char *s, const char *e,
	  GSubRepl r)
{
  size_t i, l = r.l;
  const char *news = r.s;
  for (i = 0; i < l; i++) {
    if (news[i] != L_ESC) {
      luaL_addchar(b, news[i]);
    } else {
      i++;  /* skip ESC */
      if (!lj_char_isdigit(uchar(news[i]))) {
	luaL_addchar(b, news[i]);
      } else if (news[i] == '0') {
	luaL_addlstring(b, s, (size_t)(e - s));
      } else {
	add_capture_lit(ms, b, news[i] - '1', s, e);
      }
    }
  }
}

static LJ_NOINLINE LJ_STRING_COLD void
add_value_lit(MatchState *ms, luaL_Buffer *b, const char *s, const char *e,
	      GSubRepl r)
{
  lua_State *L = ms->L;
  if (r.s != NULL) {
    add_s_lit(ms, b, s, e, r);
    return;
  }
  switch (lua_type(L, 3)) {
    case LUA_TFUNCTION: {
      int n;
      lua_pushvalue(L, 3);
      n = push_captures(ms, s, e);
      lua_call(L, n, 1);
      break;
    }
    case LUA_TTABLE: {
      push_onecapture(ms, 0, s, e);
      lua_gettable(L, 3);
      break;
    }
  }
  if (!lua_toboolean(L, -1)) {  /* nil or false? */
    lua_pop(L, 1);
    lua_pushlstring(L, s, (size_t)(e - s));  /* keep original text */
  } else if (!lua_isstring(L, -1)) {
    lj_err_callerv(L, LJ_ERR_STRGSRV, luaL_typename(L, -1));
  }
  luaL_addvalue(b);  /* add result to accumulator */
}

/* gsub() loop for a pattern starting with a long unquantified literal run. */
static LJ_NOINLINE LJ_STRING_COLD int
str_gsub_lit(lua_State *L, MatchState *ms, const PatternPrefix *pp,
	     const char *p, const char **psrc, int anchor, int max_s,
	     luaL_Buffer *b, GSubRepl repl)
{
  const char *src = *psrc;
  ptrdiff_t lit_len = pattern_lit_run(p);
  const char *match_p = p + lit_len;
  int lit_term = *match_p == '\0';
  int n = 0;
  while (n < max_s) {
    const char *e;
    if (!anchor) {
      const char *q = pattern_find_start(ms, pp, src);
      if (q == NULL) break;
      if (q > src) {
	luaL_addlstring(b, src, (size_t)(q-src));
	src = q;
      }
    }
    ms->level = 0;
    e = pattern_lit_match(ms, p, lit_len, src);
    if (e && !lit_term)
      e = match(ms, e, match_p, 0);
    if (e) {
      n++;
      add_value_lit(ms, b, src, e, repl);
    }
    if (e && e>src) /* non empty match? */
      src = e;  /* skip it */
    else if (src < ms->src_end)
      luaL_addchar(b, *src++);
    else
      break;
    if (anchor)
      break;
  }
  *psrc = src;
  return n;
}

/* Full gsub() setup for a pattern starting with a long literal run. */
static LJ_NOINLINE LJ_STRING_COLD int
string_gsub_lit_entry(lua_State *L)
{
  size_t srcl, plen;
  const char *src = luaL_checklstring(L, 1, &srcl);
  const char *p = luaL_checklstring(L, 2, &plen);
  int tr = lua_type(L, 3);
  int max_s = luaL_optint(L, 4, (int)(srcl+1));
  int anchor = (*p == '^') ? (p++, plen--, 1) : 0;
  int n;
  MatchState ms;
  PatternPrefix pp;
  luaL_Buffer b;
  GSubRepl repl;
  if (!(tr == LUA_TNUMBER || tr == LUA_TSTRING ||
	tr == LUA_TFUNCTION || tr == LUA_TTABLE))
    lj_err_arg(L, 3, LJ_ERR_NOSFT);
  repl.s = NULL;
  repl.l = 0;
  if (tr == LUA_TNUMBER || tr == LUA_TSTRING)
    repl.s = lua_tolstring(L, 3, &repl.l);
  luaL_buffinit(L, &b);
  ms.L = L;
  ms.pc_memo = NULL;
  ms.p_memo = NULL;
  ms.pending = -1;
  ms.src_init = src;
  ms.src_end = src+srcl;
  pattern_prefix(&ms, strV(L->base+1), p, &pp);
  n = str_gsub_lit(L, &ms, &pp, p, &src, anchor, max_s, &b, repl);
  luaL_addlstring(&b, src, (size_t)(ms.src_end-src));
  luaL_pushresult(&b);
  lua_pushinteger(L, n);  /* number of substitutions */
  return 2;
}

/* Append one replacement for a single-byte class match. This mirrors
** add_s()/add_value() with no captures (level == 0), without making
** string_gsub_core()'s add_value() have a second caller (which would defeat
** its inlining into the general gsub loop).
*/
static LJ_AINLINE void add_class_value(lua_State *L, luaL_Buffer *b,
				       const char *s, GSubRepl r)
{
  if (r.s != NULL) {
    size_t i, l = r.l;
    const char *news = r.s;
    for (i = 0; i < l; i++) {
      if (news[i] != L_ESC) {
	luaL_addchar(b, news[i]);
      } else {
	i++;  /* skip ESC */
	if (!lj_char_isdigit(uchar(news[i]))) {
	  luaL_addchar(b, news[i]);
	} else if (news[i] == '0' || news[i] == '1') {
	  luaL_addchar(b, *s);  /* %0 or first (only) capture = whole match. */
	} else {
	  lj_err_caller(L, LJ_ERR_STRCAPI);
	}
      }
    }
    return;
  }
  switch (lua_type(L, 3)) {
  case LUA_TFUNCTION: {
    lua_pushvalue(L, 3);
    lua_pushlstring(L, s, 1);
    lua_call(L, 1, 1);
    break;
    }
  case LUA_TTABLE:
    lua_pushlstring(L, s, 1);
    lua_gettable(L, 3);
    break;
  default:
    break;
  }
  if (!lua_toboolean(L, -1)) {  /* nil or false? */
    lua_pop(L, 1);
    lua_pushlstring(L, s, 1);  /* keep original text */
  } else if (!lua_isstring(L, -1)) {
    lj_err_callerv(L, LJ_ERR_STRGSRV, luaL_typename(L, -1));
  }
  luaL_addvalue(b);  /* add result to accumulator */
}

/* Append one replacement for a two-byte class-pair match. */
static LJ_AINLINE void add_pair_value(lua_State *L, luaL_Buffer *b,
				      const char *s, GSubRepl r)
{
  if (r.s != NULL) {
    size_t i, l = r.l;
    const char *news = r.s;
    for (i = 0; i < l; i++) {
      if (news[i] != L_ESC) {
	luaL_addchar(b, news[i]);
      } else {
	i++;  /* skip ESC */
	if (!lj_char_isdigit(uchar(news[i]))) {
	  luaL_addchar(b, news[i]);
	} else if (news[i] == '0' || news[i] == '1') {
	  luaL_addlstring(b, s, 2);  /* %0 or %1 = whole two-byte match. */
	} else {
	  lj_err_caller(L, LJ_ERR_STRCAPI);
	}
      }
    }
    return;
  }
  switch (lua_type(L, 3)) {
  case LUA_TFUNCTION: {
    lua_pushvalue(L, 3);
    lua_pushlstring(L, s, 2);
    lua_call(L, 1, 1);
    break;
    }
  case LUA_TTABLE:
    lua_pushlstring(L, s, 2);
    lua_gettable(L, 3);
    break;
  default:
    break;
  }
  if (!lua_toboolean(L, -1)) {  /* nil or false? */
    lua_pop(L, 1);
    lua_pushlstring(L, s, 2);  /* keep original text */
  } else if (!lua_isstring(L, -1)) {
    lj_err_callerv(L, LJ_ERR_STRGSRV, luaL_typename(L, -1));
  }
  luaL_addvalue(b);  /* add result to accumulator */
}

/* Copy a short gap/template into the gsub output buffer without a libc call.
** Overlapping loads/stores stay inside the source and destination segments.
*/
static LJ_AINLINE char *gsub_copystr(char *w, const char *q, MSize len)
{
#if defined(LUAJIT_NO_UNALIGNED)
  memcpy(w, q, len);
#else
  if (LJ_LIKELY(len >= 8)) {
    *(uint64_t *)w = lj_getu64(q);
    if (LJ_LIKELY(len <= 16)) {
      *(uint64_t *)(w+len-8) = lj_getu64(q+len-8);
    } else if (LJ_LIKELY(len <= 32)) {
      *(uint64_t *)(w+8) = lj_getu64(q+8);
      *(uint64_t *)(w+len-16) = lj_getu64(q+len-16);
      *(uint64_t *)(w+len-8) = lj_getu64(q+len-8);
    } else {
      memcpy(w, q, len);
    }
  } else if (len >= 4) {
    *(uint32_t *)w = lj_getu32(q);
    *(uint32_t *)(w+len-4) = lj_getu32(q+len-4);
  } else if (len >= 2) {
    *(uint16_t *)w = lj_getu16(q);
    *(uint16_t *)(w+len-2) = lj_getu16(q+len-2);
  } else if (len != 0) {
    *w = *q;
  }
#endif
  return w+len;
}

/* Classify a string/number replacement template for the single-class gsub
** leaf. Returns 0 for invalid capture escapes and trailing bare % so the
** general class buffer path keeps its exact lazy error/NUL behavior.
*/
static LJ_AINLINE int gsub_class_parse(const char *news, size_t nl,
				       size_t *elenp, int *has_escp)
{
  size_t i, elen = 0;
  int has_esc = 0;
  for (i = 0; i < nl; i++) {
    if (LJ_UNLIKELY(news[i] == L_ESC)) {
      has_esc = 1;
      if (++i >= nl)
	return 0;
      if (lj_char_isdigit(uchar(news[i])) &&
	  news[i] != '0' && news[i] != '1')
	return 0;
    }
    elen++;
  }
  *elenp = elen;
  *has_escp = has_esc;
  return 1;
}

/* Emit one validated replacement template for match byte mc. */
static LJ_AINLINE char *gsub_class_emit_esc(char *w, const char *news,
					    size_t nl, char mc)
{
  size_t i;
  for (i = 0; i < nl; i++) {
    char c = news[i];
    if (c != L_ESC) {
      *w++ = c;
    } else {
      c = news[++i];
      if (lj_char_isdigit(uchar(c)))
	*w++ = mc;  /* %0 or %1 = the whole single-byte match. */
      else
	*w++ = c;
    }
  }
  return w;
}

static LJ_AINLINE int gsub_class_push(lua_State *L, GCstr *out, int n)
{
  setstrV(L, L->top, out);
  incr_top(L);
  setintV(L->top, n);
  incr_top(L);
  lj_gc_check(L);
  return 2;
}

/* Classify a replacement template for a two-byte class-pair match. Digits
** `%0'/`%1' expand to both matched bytes, so they contribute two output
** bytes; other escapes contribute one. */
static LJ_AINLINE int gsub_pair_parse(const char *news, size_t nl,
				      size_t *elenp, int *has_escp)
{
  size_t i, elen = 0;
  int has_esc = 0;
  for (i = 0; i < nl; i++) {
    if (LJ_UNLIKELY(news[i] == L_ESC)) {
      has_esc = 1;
      if (++i >= nl)
	return 0;
      if (lj_char_isdigit(uchar(news[i])) &&
	  news[i] != '0' && news[i] != '1')
	return 0;
      elen += lj_char_isdigit(uchar(news[i])) ? 2 : 1;
    } else {
      elen++;
    }
  }
  *elenp = elen;
  *has_escp = has_esc;
  return 1;
}

static LJ_AINLINE char *gsub_pair_emit_esc(char *w, const char *news,
					   size_t nl, const char *hit)
{
  size_t i;
  for (i = 0; i < nl; i++) {
    char c = news[i];
    if (c != L_ESC) {
      *w++ = c;
    } else {
      c = news[++i];
      if (lj_char_isdigit(uchar(c))) {
	*w++ = hit[0];
	*w++ = hit[1];
      } else {
	*w++ = c;
      }
    }
  }
  return w;
}

static LJ_AINLINE char *gsub_pair_emit(char *w, const char *news, size_t nl,
				       int has_esc, const char *hit)
{
  if (!has_esc)
    return gsub_copystr(w, news, (MSize)nl);
  return gsub_pair_emit_esc(w, news, nl, hit);
}

/* gsub() for a single character-class pattern: each match is one byte, so
** the replacement loop skips match() recursion and reuses one compiled class
** descriptor for the whole scan.
*/
static LJ_NOINLINE int string_gsub_class(lua_State *L, const char *src,
					 size_t srcl, const char *p,
					 MSize plen, int max_s, GSubRepl repl)
{
  const char *e = src + srcl;
  const char *s = src;
  PClassSlot *pc = bclass_lookup_leaf(L, p, plen);
  uint32_t ptag = pc->tag;
  luaL_Buffer b;
  int n = 0;
  luaL_buffinit(L, &b);
  while (n < max_s) {
    const char *q = bclass_slot_find(pc, s, e);
    if (q == NULL) break;
    if (q > s) {
      luaL_addlstring(&b, s, (size_t)(q - s));
      s = q;
    }
    n++;
    add_class_value(L, &b, s, repl);
    s++;
    if (LJ_UNLIKELY(repl.s == NULL && pc->tag != ptag)) {
      /* A function/table replacement may have run patterns and evicted the
      ** cached descriptor; re-resolve it for the remaining matches. */
      pc = bclass_lookup_leaf(L, p, plen);
      ptag = pc->tag;
    }
  }
  luaL_addlstring(&b, s, (size_t)(e - s));
  luaL_pushresult(&b);
  lua_pushinteger(L, n);
  return 2;
}

/* Lean single-class gsub loop for string/number replacements. The output
** length is known for single-byte replacements (single pass), and counted up
** front only when the possible result cannot fit the stack buffer, so the
** result is built directly in one dedicated buffer and interned once without
** per-match luaL_Buffer overhead.
*/
static LJ_NOINLINE int string_gsub_class_str(lua_State *L, GCstr *s,
					     const char *p, MSize plen,
					     int max_s, const char *news,
					     size_t nl)
{
  const char *src = strdata(s);
  const char *end = src + s->len;
  PClassSlot *pc = bclass_lookup_leaf(L, p, plen);
  const char *q = src;
  const char *hit = bclass_slot_find(pc, src, end);
  const char *first = hit;
  size_t elen;
  int has_esc;
  int n = 0;
  char stackbuf[256];

  if (LJ_UNLIKELY(hit == NULL))
    return gsub_class_push(L, s, 0);

  /* A lone %0/%1 replacement is the identity operation: count matches and
  ** return the source string without copying or interning a new buffer. */
  if (nl == 2 && news[0] == L_ESC &&
      (news[1] == '0' || news[1] == '1')) {
    for (;;) {
      n++;
      if (n >= max_s) break;
      hit = bclass_slot_find(pc, hit + 1, end);
      if (hit == NULL) break;
    }
    return gsub_class_push(L, s, n);
  }

  if (LJ_UNLIKELY(!gsub_class_parse(news, nl, &elen, &has_esc))) {
    GSubRepl repl;
    repl.s = news;
    repl.l = nl;
    return string_gsub_class(L, src, s->len, p, plen, max_s, repl);
  }

  if (elen == 0 && s->len > sizeof(stackbuf)) {
    /* Long deletion: count matches first so the temporary buffer is sized to
    ** the actual result instead of the whole source. */
    int rem;
    MSize olen;
    char *out, *w;
    for (;;) {
      n++;
      if (n >= max_s) break;
      hit = bclass_slot_find(pc, hit + 1, end);
      if (hit == NULL) break;
    }
    olen = s->len - (MSize)n;
    out = olen <= sizeof(stackbuf) ? stackbuf : lj_buf_tmp(L, olen);
    w = out;
    q = src;
    for (rem = n; rem > 0; rem--) {
      hit = bclass_slot_find(pc, q, end);
      if (hit > q) w = gsub_copystr(w, q, (MSize)(hit - q));
      q = hit + 1;
    }
    if (q < end)
      w = gsub_copystr(w, q, (MSize)(end - q));
    return gsub_class_push(L, lj_str_new(L, out, (size_t)(w - out)), n);
  }

  if (elen <= 1) {
    char *out = s->len <= sizeof(stackbuf) ? stackbuf :
		lj_buf_tmp(L, s->len);
    char *w = out;
    if (elen == 0) {
      for (;;) {
	if (hit > q) w = gsub_copystr(w, q, (MSize)(hit - q));
	n++;
	q = hit + 1;
	if (n >= max_s) break;
	hit = bclass_slot_find(pc, q, end);
	if (hit == NULL) break;
      }
    } else if (!has_esc) {
      char rc = news[0];
      for (;;) {
	if (hit > q) w = gsub_copystr(w, q, (MSize)(hit - q));
	*w++ = rc;
	n++;
	q = hit + 1;
	if (n >= max_s) break;
	hit = bclass_slot_find(pc, q, end);
	if (hit == NULL) break;
      }
    } else if (lj_char_isdigit(uchar(news[1]))) {
      for (;;) {
	if (hit > q) w = gsub_copystr(w, q, (MSize)(hit - q));
	*w++ = *hit;
	n++;
	q = hit + 1;
	if (n >= max_s) break;
	hit = bclass_slot_find(pc, q, end);
	if (hit == NULL) break;
      }
    } else {
      char rc = news[1];
      for (;;) {
	if (hit > q) w = gsub_copystr(w, q, (MSize)(hit - q));
	*w++ = rc;
	n++;
	q = hit + 1;
	if (n >= max_s) break;
	hit = bclass_slot_find(pc, q, end);
	if (hit == NULL) break;
      }
    }
    if (q < end)
      w = gsub_copystr(w, q, (MSize)(end - q));
    return gsub_class_push(L, lj_str_new(L, out, (size_t)(w - out)), n);
  } else {
    size_t cntmax = s->len < (size_t)max_s ? (size_t)s->len : (size_t)max_s;
    uint64_t maxlen = (uint64_t)s->len +
		      (uint64_t)cntmax * (uint64_t)(elen - 1);
    char *out, *w;
    if (LJ_LIKELY(maxlen <= sizeof(stackbuf))) {
      /* Common short subject/short replacement: worst-case output fits the
      ** stack buffer, so avoid the counting pass and write in one pass. */
      w = stackbuf;
      hit = first;
      for (;;) {
	if (hit > q) w = gsub_copystr(w, q, (MSize)(hit - q));
	if (!has_esc)
	  w = gsub_copystr(w, news, (MSize)nl);
	else
	  w = gsub_class_emit_esc(w, news, nl, *hit);
	n++;
	q = hit + 1;
	if (n >= max_s) break;
	hit = bclass_slot_find(pc, q, end);
	if (hit == NULL) break;
      }
      if (q < end)
	w = gsub_copystr(w, q, (MSize)(end - q));
      return gsub_class_push(L, lj_str_new(L, stackbuf, (size_t)(w - stackbuf)),
			     n);
    } else {
      int rem;
      for (;;) {
	n++;
	if (n >= max_s) break;
	hit = bclass_slot_find(pc, hit + 1, end);
	if (hit == NULL) break;
      }
      maxlen = (uint64_t)s->len + (uint64_t)n * (uint64_t)(elen - 1);
      if (LJ_UNLIKELY(maxlen >= LJ_MAX_STR))
	lj_err_msg(L, LJ_ERR_STROV);
      out = maxlen <= sizeof(stackbuf) ? stackbuf :
	    lj_buf_tmp(L, (MSize)maxlen);
      w = out;
      q = src;
      if (!has_esc) {
	for (rem = n; rem > 0; rem--) {
	  hit = bclass_slot_find(pc, q, end);
	  if (hit > q) w = gsub_copystr(w, q, (MSize)(hit - q));
	  w = gsub_copystr(w, news, (MSize)nl);
	  q = hit + 1;
	}
      } else {
	for (rem = n; rem > 0; rem--) {
	  hit = bclass_slot_find(pc, q, end);
	  if (hit > q) w = gsub_copystr(w, q, (MSize)(hit - q));
	  w = gsub_class_emit_esc(w, news, nl, *hit);
	  q = hit + 1;
	}
      }
      if (q < end)
	w = gsub_copystr(w, q, (MSize)(end - q));
      return gsub_class_push(L, lj_str_new(L, out, (size_t)(w - out)), n);
    }
  }
}

static LJ_NOINLINE int string_gsub_core(lua_State *L);

/* Lean gsub loop for two adjacent single-byte class items and string/number
** replacements. Each match consumes two bytes and the replacement template
** is validated once so the result is interned once without luaL_Buffer. */
static LJ_NOINLINE int string_gsub_class_pair_str(lua_State *L, GCstr *s,
						   PClassSlot *pc1,
						   PClassSlot *pc2, int max_s,
						   const char *news, size_t nl)
{
  const char *src = strdata(s);
  const char *end = src + s->len;
  const char *q = src;
  const char *hit = bclass_pair_find(pc1, pc2, src, end);
  const char *first = hit;
  size_t elen;
  int has_esc;
  int n = 0;
  char stackbuf[256];

  if (LJ_UNLIKELY(hit == NULL))
    return gsub_class_push(L, s, 0);

  /* A lone %0/%1 replacement reproduces the two matched bytes unchanged. */
  if (nl == 2 && news[0] == L_ESC &&
      (news[1] == '0' || news[1] == '1')) {
    for (;;) {
      n++;
      if (n >= max_s) break;
      hit = bclass_pair_find(pc1, pc2, hit + 2, end);
      if (hit == NULL) break;
    }
    return gsub_class_push(L, s, n);
  }

  if (LJ_UNLIKELY(!gsub_pair_parse(news, nl, &elen, &has_esc)))
    return string_gsub_core(L);

  {
    size_t cntmax = s->len / 2;
    uint64_t maxlen;
    char *out, *w;
    int rem;
    if ((size_t)max_s < cntmax)
      cntmax = (size_t)max_s;
    maxlen = (uint64_t)s->len;
    if (elen > 2)
      maxlen += (uint64_t)cntmax * (uint64_t)(elen - 2);
    if (LJ_LIKELY(maxlen <= sizeof(stackbuf))) {
      /* Common short subject/short replacement: worst-case output fits the
      ** stack buffer, so avoid the counting pass and write in one pass. */
      w = stackbuf;
      hit = first;
      for (;;) {
	if (hit > q) w = gsub_copystr(w, q, (MSize)(hit - q));
	w = gsub_pair_emit(w, news, nl, has_esc, hit);
	n++;
	q = hit + 2;
	if (n >= max_s) break;
	hit = bclass_pair_find(pc1, pc2, q, end);
	if (hit == NULL) break;
      }
      if (q < end)
	w = gsub_copystr(w, q, (MSize)(end - q));
      return gsub_class_push(L, lj_str_new(L, stackbuf,
					  (size_t)(w - stackbuf)), n);
    }
    for (;;) {
      n++;
      if (n >= max_s) break;
      hit = bclass_pair_find(pc1, pc2, hit + 2, end);
      if (hit == NULL) break;
    }
    {
      uint64_t olen = (uint64_t)s->len + (uint64_t)n * (uint64_t)elen -
		      (uint64_t)n * 2;
      if (LJ_UNLIKELY(olen >= LJ_MAX_STR))
	lj_err_msg(L, LJ_ERR_STROV);
      out = olen <= sizeof(stackbuf) ? stackbuf :
	    lj_buf_tmp(L, (MSize)olen);
    }
    w = out;
    q = src;
    hit = first;
    for (rem = n; rem > 0; rem--) {
      if (hit > q) w = gsub_copystr(w, q, (MSize)(hit - q));
      w = gsub_pair_emit(w, news, nl, has_esc, hit);
      q = hit + 2;
      if (rem > 1)
	hit = bclass_pair_find(pc1, pc2, q, end);
    }
    if (q < end)
      w = gsub_copystr(w, q, (MSize)(end - q));
    return gsub_class_push(L, lj_str_new(L, out, (size_t)(w - out)), n);
  }
}

/* Dynamic replacement gsub for a two-byte class-pair pattern. */
static LJ_NOINLINE int string_gsub_class_pair(lua_State *L, const char *src,
					      size_t srcl, const char *p1,
					      MSize len1, const char *p2,
					      MSize len2, PClassSlot *pc1,
					      uint32_t ptag1, PClassSlot *pc2,
					      uint32_t ptag2, int max_s,
					      GSubRepl repl)
{
  const char *e = src + srcl;
  const char *s = src;
  luaL_Buffer b;
  int n = 0;
  luaL_buffinit(L, &b);
  while (n < max_s) {
    const char *q;
    if (LJ_UNLIKELY(pc1->tag != ptag1 || pc2->tag != ptag2)) {
      /* Function/table replacements can run patterns that evict cached
      ** descriptors; re-resolve both by pattern position before scanning. */
      while (pc1->tag != ptag1 || pc2->tag != ptag2) {
	if (pc1->tag != ptag1) {
	  pc1 = bclass_lookup_leaf(L, p1, len1);
	  ptag1 = pc1->tag;
	}
	if (pc2->tag != ptag2) {
	  pc2 = bclass_lookup_leaf(L, p2, len2);
	  ptag2 = pc2->tag;
	}
      }
    }
    q = bclass_pair_find(pc1, pc2, s, e);
    if (q == NULL)
      break;
    if (q > s) {
      luaL_addlstring(&b, s, (size_t)(q - s));
      s = q;
    }
    n++;
    add_pair_value(L, &b, s, repl);
    s += 2;
  }
  luaL_addlstring(&b, s, (size_t)(e - s));
  luaL_pushresult(&b);
  lua_pushinteger(L, n);
  return 2;
}

/* Fast entry for gsub() with a two-adjacent-class pattern and string
** arguments. */
static LJ_NOINLINE int string_gsub_class_pair_entry(lua_State *L, GCstr *s,
						    APatSlot *ap)
{
  const char *src = strdata(s);
  size_t srcl = s->len;
  TValue *ro = L->base + 2;
  TValue *mo = L->base + 3;
  PClassSlot *pc1, *pc2;
  int max_s;
  GSubRepl repl;
  if (LJ_UNLIKELY(ro >= L->top))
    lj_err_arg(L, 3, LJ_ERR_NOSFT);
  if (mo >= L->top || tvisnil(mo)) {
    max_s = (int)(srcl + 1);
  } else if (tvisint(mo)) {
    max_s = intV(mo);
  } else if (tvisnum(mo)) {
    max_s = (int)(lua_Integer)lj_num2int_type(numV(mo), lua_Integer);
  } else {
    max_s = luaL_optint(L, 4, (int)(srcl + 1));
  }
  if (LJ_LIKELY(tvisstr(ro))) {
    GCstr *rs = strV(ro);
    repl.s = strdata(rs);
    repl.l = rs->len;
  } else if (tvisnumber(ro)) {
    repl.s = lua_tolstring(L, 3, &repl.l);
  } else if (tvisfunc(ro) || tvistab(ro)) {
    repl.s = NULL;
    repl.l = 0;
  } else {
    lj_err_arg(L, 3, LJ_ERR_NOSFT);
    return 0;  /* unreachable */
  }
  if (max_s <= 0 || srcl < 2)
    return gsub_class_push(L, s, 0);
  pc1 = ap->pc1;
  pc2 = ap->pc2;
  if (repl.s != NULL)
    return string_gsub_class_pair_str(L, s, pc1, pc2, max_s,
				      repl.s, repl.l);
  return string_gsub_class_pair(L, src, srcl, ap->p1, ap->len1,
				ap->p2, ap->len2, pc1, ap->tag1,
				pc2, ap->tag2, max_s, repl);
}

/* Fast entry for gsub() with a simple class-run capture pattern and a
** string/number replacement. The compiled class-run capture cache resolves
** the match bounds and literal tails without entering match(); descriptors
** are revalidated on every match so GC finalizers or callbacks cannot leave a
** stale accept map. Patterns that do not fit the cache use string_gsub_core().
*/
static LJ_NOINLINE int string_gsub_capture_entry(lua_State *L, GCstr *s,
						 GCstr *pat)
{
  const char *src = strdata(s);
  size_t srcl = s->len;
  const char *end = src + srcl;
  const char *cur = src;
  TValue *ro = L->base + 2;
  TValue *mo = L->base + 3;
  int max_s, n = 0, i;
  GSubRepl repl;
  MatchState ms;
  luaL_Buffer b;
  const char *capstart[3], *capend[3], *q, *e;
  GCapSlot *cs;
  if (mo >= L->top || tvisnil(mo)) {
    max_s = (int)(srcl + 1);
  } else if (tvisint(mo)) {
    max_s = intV(mo);
  } else if (tvisnum(mo)) {
    max_s = (int)(lua_Integer)lj_num2int_type(numV(mo), lua_Integer);
  } else {
    max_s = luaL_optint(L, 4, (int)(srcl + 1));
  }
  if (tvisstr(ro)) {
    GCstr *rs = strV(ro);
    repl.s = strdata(rs);
    repl.l = rs->len;
  } else {
    repl.s = lua_tolstring(L, 3, &repl.l);
  }
  if (max_s <= 0 || srcl == 0)
    return gsub_class_push(L, s, 0);
  ms.L = L;
  ms.pc_memo = NULL;
  ms.p_memo = NULL;
  ms.pending = -1;
  ms.src_init = src;
  ms.src_end = end;
  luaL_buffinit(L, &b);
  for (;;) {
    /* Reacquire after argument coercion or buffer growth: a GC sweep can
    ** clear the cache key and a finalizer may reuse the pattern slot. */
    cs = gcap_slot(L, pat);
    gcap_revalidate(L, cs);
    q = gcap_find_match(cs, cur, end, capstart, capend, &e);
    if (q == NULL)
      break;
    if (q > cur) {
      luaL_addlstring(&b, cur, (size_t)(q - cur));
      cur = q;
    }
    ms.level = (int)cs->ncap;
    for (i = 0; i < (int)cs->ncap; i++) {
      ms.capture[i].init = capstart[i];
      ms.capture[i].len = capend[i] - capstart[i];
    }
    add_s(&ms, &b, cur, e, repl);
    n++;
    cur = e;
    if (n >= max_s)
      break;
  }
  luaL_addlstring(&b, cur, (size_t)(end - cur));
  luaL_pushresult(&b);
  lua_pushinteger(L, n);
  return 2;
}

/* Fast entry for gsub() with a single character-class pattern and string
** arguments. Mirrors the argument handling of string_gsub_core(), then runs
** the class leaf directly without touching the normal core's hot path.
*/
static LJ_NOINLINE int string_gsub_class_entry(lua_State *L, GCstr *s,
					       const char *p, MSize plen)
{
  const char *src = strdata(s);
  size_t srcl = s->len;
  TValue *ro = L->base + 2;
  TValue *mo = L->base + 3;
  int max_s;
  GSubRepl repl;
  if (LJ_UNLIKELY(ro >= L->top))
    lj_err_arg(L, 3, LJ_ERR_NOSFT);
  /* Fast exact equivalent of luaL_optint() for the common missing/nil/integer
  ** and number cases. Other values (including numeric strings and errors) use
  ** the API helper so conversion and diagnostics are unchanged. */
  if (mo >= L->top || tvisnil(mo)) {
    max_s = (int)(srcl + 1);
  } else if (tvisint(mo)) {
    max_s = intV(mo);
  } else if (tvisnum(mo)) {
    max_s = (int)(lua_Integer)lj_num2int_type(numV(mo), lua_Integer);
  } else {
    max_s = luaL_optint(L, 4, (int)(srcl + 1));
  }
  if (LJ_LIKELY(tvisstr(ro))) {
    GCstr *rs = strV(ro);
    repl.s = strdata(rs);
    repl.l = rs->len;
  } else if (tvisnumber(ro)) {
    repl.s = lua_tolstring(L, 3, &repl.l);
  } else if (tvisfunc(ro) || tvistab(ro)) {
    repl.s = NULL;
    repl.l = 0;
  } else {
    lj_err_arg(L, 3, LJ_ERR_NOSFT);
    return 0;  /* unreachable */
  }
  if (max_s <= 0 || srcl == 0)
    return gsub_class_push(L, s, 0);
  if (repl.s != NULL)
    return string_gsub_class_str(L, s, p, plen, max_s, repl.s, repl.l);
  return string_gsub_class(L, src, srcl, p, plen, max_s, repl);
}

static LJ_NOINLINE int string_gsub_core(lua_State *L)
{
  size_t srcl, plen;
  const char *src = luaL_checklstring(L, 1, &srcl);
  const char *p = luaL_checklstring(L, 2, &plen);
  int  tr = lua_type(L, 3);
  int max_s = luaL_optint(L, 4, (int)(srcl+1));
  int anchor = (*p == '^') ? (p++, plen--, 1) : 0;
  int n = 0;
  MatchState ms;
  PatternPrefix pp;
  luaL_Buffer b;
  GSubRepl repl;
  if (!(tr == LUA_TNUMBER || tr == LUA_TSTRING ||
	tr == LUA_TFUNCTION || tr == LUA_TTABLE))
    lj_err_arg(L, 3, LJ_ERR_NOSFT);
  /* The replacement string/number is invariant across the whole gsub loop,
  ** so resolve it once instead of calling lua_type()/lua_tolstring() for
  ** every match. Function/table replacements keep the dynamic lookup. */
  repl.s = NULL;
  repl.l = 0;
  if (tr == LUA_TNUMBER || tr == LUA_TSTRING)
    repl.s = lua_tolstring(L, 3, &repl.l);
  luaL_buffinit(L, &b);
  ms.L = L;
  ms.pc_memo = NULL;
  ms.p_memo = NULL;
  ms.pending = -1;
  ms.src_init = src;
  ms.src_end = src+srcl;
  pattern_prefix(&ms, strV(L->base+1), p, &pp);
  while (n < max_s) {
    const char *e;
    if (!anchor) {
      const char *q = pattern_find_start(&ms, &pp, src);
      if (q == NULL) break;
      if (q > src) {
	luaL_addlstring(&b, src, (size_t)(q-src));
	src = q;
      }
    }
    ms.level = 0;
    e = match(&ms, src, p, 0);
    if (e) {
      n++;
      add_value(&ms, &b, src, e, repl);
    }
    if (e && e>src) /* non empty match? */
      src = e;  /* skip it */
    else if (src < ms.src_end)
      luaL_addchar(&b, *src++);
    else
      break;
    if (anchor)
      break;
  }
  luaL_addlstring(&b, src, (size_t)(ms.src_end-src));
  luaL_pushresult(&b);
  lua_pushinteger(L, n);  /* number of substitutions */
  return 2;
}

LJLIB_CF(string_gsub)
{
  TValue *o = L->base;
  if (LJ_LIKELY(o+1 < L->top && tvisstr(o) && tvisstr(o+1))) {
    GCstr *pstr = strV(o+1);
    const char *p = strdata(pstr);
    {
      int ck = lj_str_class_kind(pstr);
      if (ck == 1 && pstr->len <= LJ_PCLASS_MAXSRC)
	return string_gsub_class_entry(L, strV(o), p, pstr->len);
      if (ck == 3) {
	APatSlot *ap = apat_pair_slot(L, pstr);
	if (LJ_LIKELY(ap != NULL))
	  return string_gsub_class_pair_entry(L, strV(o), ap);
      }
      if (*p != '^' && o+2 < L->top &&
	  (tvisstr(o+2) || tvisnumber(o+2))) {
	GCapSlot *cs = gcap_slot(L, pstr);
	if (LJ_LIKELY(cs->kind != 0))
	  return string_gsub_capture_entry(L, strV(o), pstr);
      }
    }
    if (strV(o)->len >= LJ_LIT_SRC_MIN) {
      if (*p != '^') {
	ptrdiff_t n = pattern_lit_run(p);
	if (n > LJ_LIT_RUN_MIN && (size_t)strV(o)->len > (size_t)n * 8)
	  return string_gsub_lit_entry(L);
      }
    }
  }
  return string_gsub_core(L);
}

/* ------------------------------------------------------------------------ */

LJLIB_CF(string_format)		LJLIB_REC(.)
{
  int retry = 0;
  SBuf *sb;
  do {
    sb = lj_buf_tmp_(L);
    retry = lj_strfmt_putarg(L, sb, 1, -retry);
  } while (retry > 0);
  setstrV(L, L->top-1, lj_buf_str(L, sb));
  lj_gc_check(L);
  return 1;
}

/* ------------------------------------------------------------------------ */

#include "lj_libdef.h"

LUALIB_API int luaopen_string(lua_State *L)
{
  GCtab *mt;
  global_State *g;
  LJ_LIB_REG(L, LUA_STRLIBNAME, string);
  mt = lj_tab_new(L, 0, 1);
  /* NOBARRIER: basemt is a GC root. */
  g = G(L);
  setgcref(basemt_it(g, LJ_TSTR), obj2gco(mt));
  settabV(L, lj_tab_setstr(L, mt, mmname_str(g, MM_index)), tabV(L->top-1));
  mt->nomm = (uint8_t)(~(1u<<MM_index));
#if LJ_HASBUFFER
  lj_lib_prereg(L, LUA_STRLIBNAME ".buffer", luaopen_string_buffer, tabV(L->top-1));
#endif
  return 1;
}

