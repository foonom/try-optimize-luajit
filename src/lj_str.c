/*
** String handling.
** Copyright (C) 2005-2026 Mike Pall. See Copyright Notice in luajit.h
*/

#define lj_str_c
#define LUA_CORE

#include "lj_obj.h"
#include "lj_gc.h"
#include "lj_err.h"
#include "lj_str.h"
#include "lj_prng.h"

/* The low bit of GCstr.hashalg selects the dense hash. The arena bit is
** STR_ARENA in lj_str.h, next to the recycler that tests it.
*/
#define STR_HASHALG(s)		((s)->hashalg & 1)

/* -- String helpers ------------------------------------------------------ */

/* Ordered compare of strings. Assumes string data is 4-byte aligned. */
int32_t LJ_FASTCALL lj_str_cmp(GCstr *a, GCstr *b)
{
  const char *sa = strdata(a), *sb = strdata(b);
  MSize i, n = a->len > b->len ? b->len : a->len;
  for (i = 0; i < n; i += 4) {
    /* Note: innocuous access up to end of string + 3. */
    uint32_t va = *(const uint32_t *)(sa+i);
    uint32_t vb = *(const uint32_t *)(sb+i);
    if (va != vb) {
#if LJ_LE
      va = lj_bswap(va); vb = lj_bswap(vb);
#endif
      {
	/* Mask bytes past the shorter string without a data-dependent branch. */
	uint32_t x = 4u - (n - i);
	uint32_t sh = (x << 3) & (0u - (uint32_t)(x <= 3));
	va >>= sh; vb >>= sh;
      }
      if (va == vb) break;
      return va < vb ? -1 : 1;
    }
  }
  return (int32_t)(a->len - b->len);
}

/* Compare two short runs of 0..8 bytes without a libc call or overread.
** Overlapping 32/16-bit loads cover the whole run on every alignment.
*/
static LJ_AINLINE int str_find_eq_small(const char *a, const char *b, MSize len)
{
  if (len >= 4) {
    if (lj_getu32(a) != lj_getu32(b)) return 0;
    return len == 4 || lj_getu32(a + len - 4) == lj_getu32(b + len - 4);
  } else if (len >= 2) {
    if (lj_getu16(a) != lj_getu16(b)) return 0;
    return len == 2 || lj_getu16(a + len - 2) == lj_getu16(b + len - 2);
  } else if (len == 1) {
    return *(const uint8_t *)a == *(const uint8_t *)b;
  }
  return 1;
}

/* Long fixed-string scans and patterns longer than eight bytes stay out of
** line so the short-pattern entry below is a leaf with no spill frame. */
static LJ_NOINLINE const char *str_find_long(const char *q, const char *end,
					     int c, const char *pat, MSize rem)
{
  while (q < end) {
    const char *cand = (const char *)memchr(q, c, (size_t)(end - q));
    if (!cand) break;
    if (rem <= 8 ? str_find_eq_small(cand + 1, pat, rem) :
		   memcmp(cand + 1, pat, rem) == 0)
      return cand;
    q = cand + 1;
  }
  return NULL;
}

/* Find fixed string p inside string s. */
const char *lj_str_find(const char *s, const char *p, MSize slen, MSize plen)
{
  if (plen <= slen) {
    if (plen == 0) {
      return s;
    } else {
      int c = *(const uint8_t *)p;
      const char *pat = p + 1;
      MSize rem = plen - 1;
      MSize scan = slen - rem;  /* Candidate start positions, >= 1. */
      const char *end = s + scan;
      const char *q = s;
      if (plen == 1)
	return (const char *)memchr(s, c, slen);
      /* Short fixed patterns: probe the first 16 candidate bytes inline
      ** with an 8-byte first-byte scan and an inline tail comparison, so
      ** nearby matches avoid the libc memchr/memcmp call pair. Long gaps
      ** and patterns hand over to str_find_long().
      */
      if (rem <= 8) {
#if LJ_LE
	const char *lim = scan > 16 ? s + 16 : end;
	uint64_t rep = U64x(01010101, 01010101) * (uint8_t)c;
	while (lim - q >= 8) {
	  uint64_t x = lj_getu64(q) ^ rep;
	  uint64_t z = (x - U64x(01010101, 01010101)) & ~x &
		       U64x(80808080, 80808080);
	  while (z) {
	    const char *cand = q + (lj_ffs64(z) >> 3);
	    if (*(const uint8_t *)cand == (uint8_t)c &&
		str_find_eq_small(cand + 1, pat, rem))
	      return cand;
	    z &= z - 1;  /* Clear this byte marker. */
	  }
	  q += 8;
	}
#endif
	if (scan > 16)
	  return str_find_long(q, end, c, pat, rem);
	while (q < end) {
	  if (*(const uint8_t *)q == (uint8_t)c &&
	      str_find_eq_small(q + 1, pat, rem))
	    return q;
	  q++;
	}
	return NULL;
      }
      return str_find_long(q, end, c, pat, rem);
    }
  }
  return NULL;
}

/* Pattern-special characters: ^$*+?.([%- */
static const uint8_t str_pattern_bits[256] = {
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 1, 1, 0, 0, 1, 0, 1, 1, 0, 1, 1, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
};

/* Cold path: scan the string once and cache the immutable result. */
int lj_str_haspattern_slow(GCstr *s)
{
  const char *p = strdata(s), *q = p + s->len;
  uint8_t alg = s->hashalg | STR_PATTERN_KNOWN;
  while (p < q) {
    if (str_pattern_bits[*(const uint8_t *)p++]) {
      s->hashalg = (uint8_t)(alg | STR_PATTERN_YES);
      return 1;  /* Found a pattern matching char. */
    }
  }
  s->hashalg = alg;
  return 0;  /* No pattern matching chars found. */
}

/* Parse one cacheable class item (`%class' or `[class]') at p, returning the
** item end or NULL for a non-class / malformed / special item. Never raises;
** the normal matcher reports syntax errors unchanged.
*/
static LJ_AINLINE const char *str_class_item_end(const char *p,
						 const char *pe)
{
  if (p >= pe)
    return NULL;
  if (*p == '%') {
    int c;
    if (p + 1 >= pe)
      return NULL;
    c = (unsigned char)p[1];
    if (c == '\0' || c == 'b' || c == 'f' || (c >= '0' && c <= '9'))
      return NULL;
    return p + 2;
  } else if (*p == '[') {
    const char *q = p + 1;
    if (q < pe && *q == '^') q++;
    for (;;) {
      if (q >= pe || *q == '\0')
	return NULL;
      if (*q++ == '%' && q < pe && *q != '\0')
	q++;  /* Skip escaped class byte. */
      if (q >= pe || *q == ']')
	break;
    }
    return (q < pe && *q == ']') ? q + 1 : NULL;
  }
  return NULL;
}

/* Cold path: parse the whole pattern once and cache whether it is exactly
** one class item (`%class' or `[class]'), optionally followed by one `+',
** or two adjacent unquantified cacheable class items, with no capture,
** anchor or tail. Malformed forms are rejected here without raising; the
** normal matcher reports their syntax errors unchanged.
*/
int lj_str_class_kind_slow(GCstr *s)
{
  const char *p = strdata(s), *pe = p + s->len;
  const char *q = str_class_item_end(p, pe);
  int kind = 0;
  if (q != NULL) {
    if (q == pe)
      kind = 1;
    else if (q + 1 == pe && *q == '+')
      kind = 2;
    else if (*q == '%' || *q == '[') {
      const char *q2 = str_class_item_end(q, pe);
      if (q2 == pe && (MSize)(q - p) <= LJ_PCLASS_MAXSRC &&
	  (MSize)(q2 - q) <= LJ_PCLASS_MAXSRC)
	kind = 3;
    }
  }
  s->hashalg = (uint8_t)((s->hashalg &
			 (uint8_t)~(STR_CLASS_YES|STR_CLASS_PLUS)) |
			 STR_CLASS_KNOWN |
			 ((kind == 1 || kind == 3) ? STR_CLASS_YES : 0) |
			 ((kind == 2 || kind == 3) ? STR_CLASS_PLUS : 0));
  return kind;
}

/* -- String hashing ------------------------------------------------------ */

/* Length-specialized seeded hash for short keys of 1..8 bytes. Two
** overlapping 32-bit loads cover the whole key for lengths 4..8, so the
** common temporaries (concatenation pieces, formatted numbers, one-byte
** strings) are hashed with two loads instead of the four of the sparse path.
** Shorter keys use three byte loads, exactly as many bytes as they have.
**
** Each half is multiplied by an odd constant after mixing in one half of the
** seed, then the halves are xor-folded. The second multiply is what spreads
** entropy from the high bytes of a half back into the low bits of the result:
** a single 32-bit multiply only propagates low-order input bits upwards, which
** would cluster keys that differ only in their leading bytes (hex and padded
** decimal strings). The final xor-shifts avalanche the folded value uniformly
** over all table masks, so the distribution matches the sparse hash and chain
** lengths stay at the same 1.0-1.1 for the short-key workloads. The one
** compare in hash_sparse() against the 1..8 range also rejects length 0.
*/
static LJ_AINLINE StrHash hash_short_words(uint64_t seed, uint32_t lo,
					   uint32_t hi)
{
  uint32_t h, g;
  h = (lo ^ (uint32_t)seed) * 0x9e3779b1u;
  g = (hi ^ (uint32_t)(seed >> 32)) * 0x85ebca6bu;
  h ^= g;
  h ^= h >> 15;
  h *= 0xc2b2ae35u;
  h ^= h >> 13;
  return h;
}

static LJ_AINLINE StrHash hash_short(uint64_t seed, const char *str, MSize len)
{
  uint32_t lo, hi;
  if (LJ_LIKELY(len >= 4)) {  /* Caveat: unaligned access! */
    lo = lj_getu32(str);
    hi = lj_getu32(str+len-4);
  } else {
    lo = (uint32_t)*(const uint8_t *)str |
	 ((uint32_t)*(const uint8_t *)(str+len-1) << 8) |
	 ((uint32_t)len << 16);
    hi = *(const uint8_t *)(str+(len>>1));
  }
  return hash_short_words(seed, lo, hi);
}

/* The sparse ARX body for every key longer than eight bytes. Its four
** unaligned 32-bit reads are independent of the length, so it is constant time
** and a 9-byte and a 10 KB key cost the same. Inlining it into
** lj_str_new()/lj_str_resize()/lj_str_rehash_chain() removes the per-intern
** call for the common formatted-number, date/hex, identifier and longer
** concatenation temporaries. The hash values are exactly the ones upstream's
** out-of-line sparse hash produces, so bucket placement, chain order and
** secondary-hash decisions never change; only the call structure does.
*/
static LJ_AINLINE StrHash hash_sparse_words(uint64_t seed, const char *str,
					    MSize len, uint32_t lo,
					    uint32_t hi)
{
  /* Constants taken from lookup3 hash by Bob Jenkins. Caveat: unaligned
  ** access!
  */
  StrHash a = lo, b, h = len ^ (StrHash)seed;
  h ^= hi;
  b = lj_getu32(str+(len>>1)-2);
  h ^= b; h -= lj_rol(b, 14);
  b += lj_getu32(str+(len>>2)-1);
  a ^= h; a -= lj_rol(h, 11);
  b ^= a; b -= lj_rol(a, 25);
  h ^= b; h -= lj_rol(b, 16);
  return h;
}

static LJ_AINLINE StrHash hash_sparse_body(uint64_t seed, const char *str,
					   MSize len)
{
  return hash_sparse_words(seed, str, len, lj_getu32(str),
			   lj_getu32(str+len-4));
}

/* Keyed sparse ARX string hash. Constant time for any length. Both cases are
** inlined into lj_str_new()/lj_str_resize()/lj_str_rehash_chain(), where the
** per-intern call to the old out-of-line function came from. The short-key
** test also rejects length 0.
*/
static LJ_AINLINE StrHash hash_sparse(uint64_t seed, const char *str,
				      MSize len)
{
  if (LJ_LIKELY(len - 1 < 8))  /* Fast path for interned 1..8 byte keys. */
    return hash_short(seed, str, len);
  return hash_sparse_body(seed, str, len);
}

#if LUAJIT_SECURITY_STRHASH
/* Keyed dense ARX string hash. Linear time. */
static LJ_NOINLINE StrHash hash_dense(uint64_t seed, StrHash h,
				      const char *str, MSize len)
{
  StrHash b = lj_bswap(lj_rol(h ^ (StrHash)(seed >> 32), 4));
  if (len > 12) {
    StrHash a = (StrHash)seed;
    const char *pe = str+len-12, *p = pe, *q = str;
    do {
      a += lj_getu32(p);
      b += lj_getu32(p+4);
      h += lj_getu32(p+8);
      p = q; q += 12;
      h ^= b; h -= lj_rol(b, 14);
      a ^= h; a -= lj_rol(h, 11);
      b ^= a; b -= lj_rol(a, 25);
    } while (p < pe);
    h ^= b; h -= lj_rol(b, 16);
    a ^= h; a -= lj_rol(h, 4);
    b ^= a; b -= lj_rol(a, 14);
  }
  return b;
}
#endif

/* -- String interning ---------------------------------------------------- */

#define LJ_STR_MAXCOLL		32

/* Resize the string interning hash table (grow and shrink). */
void lj_str_resize(lua_State *L, MSize newmask)
{
  global_State *g = G(L);
  GCRef *newtab, *oldtab = g->str.tab;
  MSize i;

  /* No resizing during GC traversal or if already too big. */
  if (g->gc.state == GCSsweepstring || newmask >= LJ_MAX_STRTAB-1)
    return;

  newtab = lj_mem_newvec(L, newmask+1, GCRef);
  memset(newtab, 0, (newmask+1)*sizeof(GCRef));

#if LUAJIT_SECURITY_STRHASH
  /* Check which chains need secondary hashes. */
  if (g->str.second) {
    int newsecond = 0;
    /* Compute primary chain lengths. */
    for (i = g->str.mask; i != ~(MSize)0; i--) {
      GCobj *o = (GCobj *)(gcrefu(oldtab[i]) & ~(uintptr_t)1);
      while (o) {
	GCstr *s = gco2str(o);
	MSize hash = STR_HASHALG(s) ? hash_sparse(g->str.seed, strdata(s), s->len) :
				      s->hash;
	hash &= newmask;
	setgcrefp(newtab[hash], gcrefu(newtab[hash]) + 1);
	o = gcnext(o);
      }
    }
    /* Mark secondary chains. */
    for (i = newmask; i != ~(MSize)0; i--) {
      int secondary = gcrefu(newtab[i]) > LJ_STR_MAXCOLL;
      newsecond |= secondary;
      setgcrefp(newtab[i], secondary);
    }
    g->str.second = newsecond;
  }
#endif

  /* Reinsert all strings from the old table into the new table. */
  for (i = g->str.mask; i != ~(MSize)0; i--) {
    GCobj *o = (GCobj *)(gcrefu(oldtab[i]) & ~(uintptr_t)1);
    while (o) {
      GCobj *next = gcnext(o);
      GCstr *s = gco2str(o);
      MSize hash = s->hash;
#if LUAJIT_SECURITY_STRHASH
      uintptr_t u;
      if (LJ_LIKELY(!STR_HASHALG(s))) {  /* String hashed with primary hash. */
	hash &= newmask;
	u = gcrefu(newtab[hash]);
	if (LJ_UNLIKELY(u & 1)) {  /* Switch string to secondary hash. */
	  s->hash = hash = hash_dense(g->str.seed, s->hash, strdata(s), s->len);
	  s->hashalg |= 1;
	  hash &= newmask;
	  u = gcrefu(newtab[hash]);
	}
      } else {  /* String hashed with secondary hash. */
	MSize shash = hash_sparse(g->str.seed, strdata(s), s->len);
	u = gcrefu(newtab[shash & newmask]);
	if (u & 1) {
	  hash &= newmask;
	  u = gcrefu(newtab[hash]);
	} else {  /* Revert string back to primary hash. */
	  s->hash = shash;
	  s->hashalg &= (uint8_t)~1;
	  hash = (shash & newmask);
	}
      }
      /* NOBARRIER: The string table is a GC root. */
      setgcrefp(o->gch.nextgc, (u & ~(uintptr_t)1));
      setgcrefp(newtab[hash], ((uintptr_t)o | (u & 1)));
#else
      hash &= newmask;
      /* NOBARRIER: The string table is a GC root. */
      setgcrefr(o->gch.nextgc, newtab[hash]);
      setgcref(newtab[hash], o);
#endif
      o = next;
    }
  }

  /* Free old table and replace with new table. */
  lj_str_freetab(g);
  g->str.tab = newtab;
  g->str.mask = newmask;
  memset(g->strhit, 0, sizeof(g->strhit));  /* Fresh hot set after resize. */
}

#if LUAJIT_SECURITY_STRHASH
/* Rehash and rechain all strings in a chain. */
static LJ_NOINLINE GCstr *lj_str_rehash_chain(lua_State *L, StrHash hashc,
					      const char *str, MSize len)
{
  global_State *g = G(L);
  int ow = g->gc.state == GCSsweepstring ? otherwhite(g) : 0;  /* Sweeping? */
  GCRef *strtab = g->str.tab;
  MSize strmask = g->str.mask;
  GCobj *o = gcref(strtab[hashc & strmask]);
  memset(g->strhit, 0, sizeof(g->strhit));  /* Rehash chain clears cache. */
  setgcrefp(strtab[hashc & strmask], (void *)((uintptr_t)1));
  g->str.second = 1;
  while (o) {
    uintptr_t u;
    GCobj *next = gcnext(o);
    GCstr *s = gco2str(o);
    StrHash hash;
    if (ow) {  /* Must sweep while rechaining. */
      if (((o->gch.marked ^ LJ_GC_WHITES) & ow)) {  /* String alive? */
	lj_assertG(!isdead(g, o) || (o->gch.marked & LJ_GC_FIXED),
		   "sweep of undead string");
	makewhite(g, o);
      } else {  /* Free dead string. */
	lj_assertG(isdead(g, o) || ow == LJ_GC_SFIXED,
		   "sweep of unlive string");
	lj_str_free(g, s);
	o = next;
	continue;
      }
    }
    hash = s->hash;
    if (!STR_HASHALG(s)) {  /* Rehash with secondary hash. */
      hash = hash_dense(g->str.seed, hash, strdata(s), s->len);
      s->hash = hash;
      s->hashalg |= 1;
    }
    /* Rechain. */
    hash &= strmask;
    u = gcrefu(strtab[hash]);
    setgcrefp(o->gch.nextgc, (u & ~(uintptr_t)1));
    setgcrefp(strtab[hash], ((uintptr_t)o | (u & 1)));
    o = next;
  }
  /* Try to insert the pending string again. */
  return lj_str_new(L, str, len);
}
#endif

/* Reseed String ID from PRNG after random interval < 2^bits. */
#if LUAJIT_SECURITY_STRID == 1
#define STRID_RESEED_INTERVAL	8
#elif LUAJIT_SECURITY_STRID == 2
#define STRID_RESEED_INTERVAL	4
#elif LUAJIT_SECURITY_STRID >= 3
#define STRID_RESEED_INTERVAL	0
#endif

/* -- Short-string block pool --------------------------------------------- */
/*
** Interning makes short strings very short-lived: a concatenation or a
** tostring() result is dead as soon as the next GC cycle sweeps it, and the
** next allocation of the same length asks for an identically sized block.
** Recycling the swept blocks through per-size-class free lists removes the
** malloc/free round-trip from the hot path for every short string, whether
** it was originally carved from a fresh block or reused. A block that is put
** into a free list is accounted as freed exactly like one returned to the
** allocator, so the collector's pacing is unchanged.
**
** Fresh blocks are carved sequentially from a per-class bump chunk instead of
** one malloc per string, so a burst of new keys lands in adjacent cache lines
** (a table built by "k"..i has all of its equal-length keys next to each
** other). The free list is still checked first: the chunk only extends when
** no block of that exact class is pooled. lj_str_size() classes are exact, so
** a chunk never mixes block sizes and the bump pointer is 8-byte aligned.
**
** Chunks and non-arena free-list blocks share one retention budget: a chunk
** is charged in full when it is carved, a pooled non-arena block is charged
** by its size, and an arena block that is pooled adds nothing because its
** chunk is already charged. Past the cap a non-arena block goes back to the
** allocator and an arena block must stay in its chunk, which is why arena
** chunks are only created while the budget allows it. The cap starts small and
** doubles after LJ_STRPOOL_GROW_SWEEPS consecutive sweeps overflow it, up to
** LJ_STRPOOL_MAXBYTES, so a state that only ever creates a few short strings
** never holds more memory than the initial budget and a one-off spike (the
** load phase of a program) is not enough to keep the memory. Growing the
** budget allocates nothing by itself; it only decides how much already-freed
** memory is kept for the next cycle instead of returning to the allocator.
*/

/* Add another bump chunk for one size class. Returns 0 if the retention
** budget or the allocator refuses it.
*/
static LJ_NOINLINE int lj_str_arenafill(global_State *g, MSize cls)
{
  char *p;
  if (LJ_UNLIKELY(g->strpoolbytes + g->strchunkbytes + LJ_STRCHUNK_SIZE >
		  g->strpoolcap)) {
    if (g->strpoolcap < LJ_STRPOOL_MAXBYTES)
      g->str.poolfull = 1;  /* Note the demand; grow at the next sweep end. */
    return 0;
  }
  p = (char *)g->allocf(g->allocd, NULL, 0, LJ_STRCHUNK_SIZE);
  if (p == NULL)
    return 0;
  *(char **)p = g->strchunks;  /* Link the chunk for the close-time free. */
  g->strchunks = p;
  g->strchunkbytes += LJ_STRCHUNK_SIZE;
  g->strclass[cls].bump = p + LJ_STRCHUNK_HDR;
  g->strclass[cls].end = p + LJ_STRCHUNK_SIZE;
  return 1;
}

/* Grab a recycled block of the given lj_str_size(), or a fresh one. */
static LJ_AINLINE GCstr *lj_str_poolget(lua_State *L, MSize size)
{
  global_State *g = G(L);
  MSize cls = size >> 2;
  GCstr *s;
  if (LJ_LIKELY(cls < LJ_STRPOOL_N)) {
    StrClass *sc = &g->strclass[cls];
    s = (GCstr *)sc->pool;
    if (LJ_LIKELY(s != NULL)) {
      sc->pool = *(void **)s;  /* Reuse the block header as a link. */
      if (!(s->hashalg & STR_ARENA))
	g->strpoolbytes -= size;  /* No longer retained by the free list. */
      g->gc.total += size;  /* The block is in use again. */
      return s;
    }
    {
      MSize bsize = (size + 7) & ~(MSize)7;  /* Keep blocks aligned. */
      char *bump = sc->bump;
      if (LJ_UNLIKELY(bump == NULL ||
	  (MSize)(sc->end - bump) < bsize)) {
	if (!lj_str_arenafill(g, cls))
	  goto fallback;
	bump = sc->bump;
      }
      sc->bump = bump + bsize;
      s = (GCstr *)bump;
      s->hashalg = STR_ARENA;
      g->gc.total += size;
      return s;
    }
  }
fallback:
  s = lj_mem_newt(L, size, GCstr);
  s->hashalg = 0;
  return s;
}

/* Release all pooled blocks and arena chunks. Used when the state is closed. */
void lj_str_freepool(global_State *g)
{
  MSize i;
  char *c;
  for (i = 0; i < LJ_STRPOOL_N; i++) {
    GCstr *s = (GCstr *)g->strclass[i].pool;
    g->strclass[i].pool = NULL;
    g->strclass[i].bump = g->strclass[i].end = NULL;
    while (s != NULL) {
      GCstr *next = (GCstr *)*(void **)s;
      /* Arena blocks are covered by the chunk free below; their bytes were
      ** already accounted as freed when they were pooled. */
      if (!(s->hashalg & STR_ARENA))
	g->allocf(g->allocd, s, i << 2, 0);
      s = next;
    }
  }
  c = g->strchunks;
  while (c != NULL) {
    char *next = *(char **)c;
    g->allocf(g->allocd, c, LJ_STRCHUNK_SIZE, 0);
    c = next;
  }
  g->strchunks = NULL;
  g->strpoolbytes = 0;
  g->strchunkbytes = 0;
  g->strpoolcap = LJ_STRPOOL_MINBYTES;
}

/* Copy a short string payload into a freshly allocated block. Overlapping
** unaligned loads and stores cover the payload without a libc call: the block
** holds at least len+1 bytes, so every store stays inside it, and every load
** stays inside the input. Strings up to 32 bytes (single characters, formatted
** numbers, short substrings, hex and date fields) never reach memcpy(), which
** is a call for a variable length in every supported compiler.
*/
static LJ_AINLINE void str_copy_short(char *dst, const char *str, MSize len)
{
#if defined(LUAJIT_NO_UNALIGNED)
  memcpy(dst, str, len);  /* No unaligned access on this target. */
#else
  if (LJ_LIKELY(len >= 8)) {
    *(uint64_t *)dst = lj_getu64(str);
    if (LJ_LIKELY(len <= 16)) {
      *(uint64_t *)(dst+len-8) = lj_getu64(str+len-8);
    } else {
      /* len <= 32: two more limbs cover the middle and tail. */
      *(uint64_t *)(dst+8) = lj_getu64(str+8);
      *(uint64_t *)(dst+len-16) = lj_getu64(str+len-16);
      *(uint64_t *)(dst+len-8) = lj_getu64(str+len-8);
    }
  } else if (len >= 4) {
    uint32_t w = lj_getu32(str);
    *(uint32_t *)dst = w;
    *(uint32_t *)(dst+len-4) = lj_getu32(str+len-4);
  } else if (len >= 2) {
    uint16_t w = lj_getu16(str);
    *(uint16_t *)dst = w;
    *(uint16_t *)(dst+len-2) = lj_getu16(str+len-2);
  } else if (len != 0) {
    *dst = *str;
  }
#endif
}

static LJ_AINLINE void str_copy(char *dst, const char *str, MSize len)
{
  if (LJ_UNLIKELY(len > 32))
    memcpy(dst, str, len);
  else
    str_copy_short(dst, str, len);
}

/* Write the four adjacent GCstr header bytes (marked, gct, reserved,
** hashalg) with one 32-bit store. reserved is always zero on a fresh string. */
static LJ_AINLINE void str_setheader(GCstr *s, uint8_t marked, uint8_t alg)
{
#if LJ_LE
  uint32_t hdr = (uint32_t)marked | ((uint32_t)(uint8_t)~LJ_TSTR << 8) |
		 ((uint32_t)alg << 24);
#else
  uint32_t hdr = ((uint32_t)marked << 24) |
		 ((uint32_t)(uint8_t)~LJ_TSTR << 16) |
		 ((uint32_t)alg << 8);
#endif
  memcpy(&s->marked, &hdr, sizeof(hdr));
}

/* Write the header and sid with one 64-bit store on little-endian targets;
** the two 32-bit fields are adjacent after the GC header. Pooled blocks are
** only 4-byte aligned, so keep separate stores when unaligned access is not
** allowed on the target. */
static LJ_AINLINE void str_setheader_sid(GCstr *s, uint8_t marked, uint8_t alg,
					 StrID sid)
{
#if LJ_LE && !defined(LUAJIT_NO_UNALIGNED)
  uint32_t hdr = (uint32_t)marked | ((uint32_t)(uint8_t)~LJ_TSTR << 8) |
		 ((uint32_t)alg << 24);
  uint64_t v = (uint64_t)hdr | ((uint64_t)sid << 32);
  memcpy(&s->marked, &v, sizeof(v));
#else
  str_setheader(s, marked, alg);
  s->sid = sid;
#endif
}

/* Store the adjacent hash and length fields together on little-endian. */
static LJ_AINLINE void str_set_hashlen(GCstr *s, StrHash hash, MSize len)
{
#if LJ_LE && !defined(LUAJIT_NO_UNALIGNED)
  uint64_t v = (uint64_t)hash | ((uint64_t)len << 32);
  memcpy(&s->hash, &v, sizeof(v));
#else
  s->hash = hash;
  s->len = len;
#endif
}

/* Resize the string table and return the inserted string. Kept out of line
** so the short-string allocation fast path stays leaf-like. */
static LJ_NOINLINE GCstr *lj_str_resize_ret(lua_State *L, GCstr *s,
					    MSize newmask)
{
  lj_str_resize(L, newmask);
  return s;
}

/* Slow allocation path: large blocks, arena refill, ID reseed and long
** payload copies. Also used as fallback when the short-string fast path
** cannot take a block directly from the free list or bump chunk. */
static LJ_NOINLINE GCstr *lj_str_alloc_slow(lua_State *L, const char *str,
					    MSize len, StrHash hash,
					    int hashalg)
{
  GCstr *s = lj_str_poolget(L, lj_str_size(len));
  global_State *g = G(L);
  uintptr_t u;
  /* Clears STR_CACHED and cached pattern/class bits; preserve STR_ARENA. */
#ifndef STRID_RESEED_INTERVAL
  str_setheader_sid(s, curwhite(g),
		    (uint8_t)(hashalg | (s->hashalg & STR_ARENA)),
		    g->str.id++);
#elif STRID_RESEED_INTERVAL
  if (!g->str.idreseed--) {
    uint64_t r = lj_prng_u64(&g->prng);
    g->str.id = (StrID)r;
    g->str.idreseed = (uint8_t)(r >> (64 - STRID_RESEED_INTERVAL));
  }
  str_setheader_sid(s, curwhite(g),
		    (uint8_t)(hashalg | (s->hashalg & STR_ARENA)),
		    g->str.id++);
#else
  str_setheader_sid(s, curwhite(g),
		    (uint8_t)(hashalg | (s->hashalg & STR_ARENA)),
		    (StrID)lj_prng_u64(&g->prng));
#endif
  str_set_hashlen(s, hash, len);
  /* Clear last 4 bytes of allocated memory. Implies zero-termination, too. */
  *(uint32_t *)(strdatawr(s)+(len & ~(MSize)3)) = 0;
  str_copy(strdatawr(s), str, len);
  /* Add to string hash table. */
  hash &= g->str.mask;
  u = gcrefu(g->str.tab[hash]);
  setgcrefp(s->nextgc, (u & ~(uintptr_t)1));
  /* NOBARRIER: The string table is a GC root. */
  setgcrefp(g->str.tab[hash], ((uintptr_t)s | (u & 1)));
  if (g->str.num++ > g->str.mask)  /* Allow a 100% load factor. */
    lj_str_resize(L, (g->str.mask<<1)+1);  /* Grow string table. */
  return s;  /* Return newly interned string. */
}

/* Allocate a new string and add to string interning table. Short strings
** (len <= 32, guaranteed by the callers) from the size-class pool take a leaf
** fast path; pool refills, reseeds, long strings and table growth defer to
** lj_str_alloc_slow(). */
static GCstr *lj_str_alloc(lua_State *L, global_State *g, const char *str,
			   MSize len, StrHash hash)
{
  MSize size = lj_str_size(len);
  MSize cls = size >> 2;
  GCstr *s;
  uintptr_t u;
  uint8_t alg;
  /* len <= 32 implies cls <= 15 < LJ_STRPOOL_N. */
  if (LJ_UNLIKELY(g->str.idreseed == 0))
    return lj_str_alloc_slow(L, str, len, hash, 0);
  {
    StrClass *sc = &g->strclass[cls];
    s = (GCstr *)sc->pool;
    if (LJ_UNLIKELY(s == NULL))
      return lj_str_alloc_slow(L, str, len, hash, 0);
    sc->pool = *(void **)s;  /* Reuse the block header as a link. */
    alg = (uint8_t)(s->hashalg & STR_ARENA);
    if (!alg)
      g->strpoolbytes -= size;  /* No longer retained by the free list. */
    g->gc.total += size;  /* The block is in use again. */
  }
  /* Clears STR_CACHED and cached pattern/class bits; preserve STR_ARENA. */
  str_setheader_sid(s, curwhite(g), alg, g->str.id++);
  g->str.idreseed--;
  str_set_hashlen(s, hash, len);
  /* Clear last 4 bytes of allocated memory. Implies zero-termination, too. */
  *(uint32_t *)(strdatawr(s)+(len & ~(MSize)3)) = 0;
  str_copy_short(strdatawr(s), str, len);
  /* Add to string hash table. */
  hash &= g->str.mask;
  u = gcrefu(g->str.tab[hash]);
  setgcrefp(s->nextgc, (u & ~(uintptr_t)1));
  /* NOBARRIER: The string table is a GC root. */
  setgcrefp(g->str.tab[hash], ((uintptr_t)s | (u & 1)));
  if (LJ_UNLIKELY(g->str.num++ > g->str.mask))
    return lj_str_resize_ret(L, s, (g->str.mask<<1)+1);
  return s;  /* Return newly interned string. */
}

/* Compare two short strings of equal length (<= 32 bytes) without a libc
** call. For 8..16 bytes two overlapping 64-bit loads (first and last eight)
** cover the whole string; 17..24 bytes add the second eight and 25..32 bytes
** the third, while the last eight always covers the tail. Shorter strings use
** 32/16/8-bit loads. No load reads past either end, so this is also safe for
** non-interned input buffers.
*/
static LJ_AINLINE int str_streq_short(const char *a, const char *b, MSize len)
{
  if (LJ_LIKELY(len >= 8)) {
    int eq = lj_getu64(a) == lj_getu64(b) &&
	     lj_getu64(a+len-8) == lj_getu64(b+len-8);
    if (len <= 16)
      return eq;
    eq = eq && lj_getu64(a+8) == lj_getu64(b+8);
    if (len <= 24)
      return eq;
    return eq && lj_getu64(a+16) == lj_getu64(b+16);
  } else if (len >= 4) {
    MSize n = len - 4;
    return lj_getu32(a) == lj_getu32(b) &&
	   lj_getu32(a+n) == lj_getu32(b+n);
  } else if (len >= 2) {
    return lj_getu16(a) == lj_getu16(b) &&
	   lj_getu16(a+len-2) == lj_getu16(b+len-2);
  } else {
    return len == 0 || *a == *b;
  }
}

/* Compare a cached short payload (1..8 bytes) against the prefix/tail words
** already loaded by lj_str_new() and passed to the miss helper. For 4..8
** bytes the two 32-bit words cover the whole payload (overlapping or exact),
** so the hit test loads only the cached bytes instead of reloading the
** candidate buffer. For 1..3 bytes the words carry the first, last and
** middle byte in the same packed layout the hash uses.
*/
static LJ_AINLINE int str_streq_words8(const char *p, MSize len,
				       uint32_t lo, uint32_t hi)
{
  if (LJ_LIKELY(len >= 4)) {
    return lo == lj_getu32(p) && hi == lj_getu32(p+len-4);
  } else if (len == 1) {
    return (uint8_t)lo == (uint8_t)p[0];
  } else if (len == 2) {
    return (uint16_t)lo == lj_getu16(p);
  } else {  /* len == 3 */
    return (uint8_t)lo == (uint8_t)p[0] &&
	   (uint8_t)hi == (uint8_t)p[1] &&
	   (uint8_t)(lo >> 8) == (uint8_t)p[2];
  }
}

/* Compare two longer strings of equal length (> 32 bytes). Kept free of a
** libc call so the hit-cache path in lj_str_new() can stay a leaf.
*/
static LJ_AINLINE int str_streq_long(const char *a, const char *b, MSize len)
{
  MSize i = 0;
  while (i + 8 <= len) {
    if (lj_getu64(a+i) != lj_getu64(b+i))
      return 0;
    i += 8;
  }
  return lj_getu64(a+len-8) == lj_getu64(b+len-8);
}

/* Hash and length are adjacent in GCstr. On little-endian targets pack the
** expected pair once outside a chain walk and test both with one 64-bit load
** and branch per node. */
static LJ_AINLINE uint64_t str_hashlen_pack(StrHash hash, MSize len)
{
#if LJ_LE
  return (uint64_t)hash | ((uint64_t)len << 32);
#else
  UNUSED(hash); UNUSED(len);
  return 0;
#endif
}

static LJ_AINLINE int str_hashlen_eq(const GCstr *sx, StrHash hash, MSize len,
				     uint64_t hlen)
{
#if LJ_LE
  UNUSED(hash); UNUSED(len);
  return lj_getu64(&sx->hash) == hlen;
#else
  UNUSED(hlen);
  return sx->hash == hash && sx->len == len;
#endif
}

/* Record a primary-hash chain hit in the direct-mapped hit cache. The cache
** index is recomputed from the already-loaded prefix/tail words only on a
** chain hit, so the miss helpers do not have to keep the slot index live. */
static LJ_AINLINE void str_hit_store(global_State *g, GCstr *sx, MSize len,
				     uint32_t lo, uint32_t hi)
{
  uint32_t sig = (uint32_t)len ^ lo ^ lj_rol(hi, 13);
  uint32_t h = lj_str_hit_hash(sig);
  uint16_t tag = LJ_LIKELY(len <= 32) ?
    str_hit_tag_short(h, len) : str_hit_tag_long(h);
  sx->hashalg |= STR_CACHED;
  g->strhit[lj_str_hit_index(h)] = str_hit_pack(sx, tag);
}

/* A string found through the hit cache or an intern chain may be white-dead
** while the GC string sweep is pending; rescue it before returning. Checking
** isdead directly is faster here than gating on GCSsweepstring first: the
** state precheck measured ~6% slower on hit-heavy string.char workloads.
*/
static LJ_AINLINE void str_resurrect(global_State *g, GCobj *o)
{
  if (LJ_UNLIKELY(isdead(g, o)))
    flipwhite(o);  /* Resurrect if dead. */
}

/* Forward declarations for the cold long-key and secondary-hash miss paths,
** kept after the hot leaf so the common functions stay close together. */
static LJ_NOINLINE GCstr *lj_str_new_miss_long(lua_State *L,
					       global_State *g,
					       const char *str, MSize len,
					       uint32_t lo, uint32_t hi);
#if LUAJIT_SECURITY_STRHASH
static LJ_NOINLINE GCstr *lj_str_new_miss_second(lua_State *L, const char *str,
						 MSize len, uint32_t lo,
						 uint32_t hi, StrHash hash);
#endif

/* Cold interning path for keys of 1..8 bytes: hash the key, look it up in
** the primary intern table, rehash an overfull chain or allocate a new
** string. Kept out of line so lj_str_new()'s direct-mapped hit-cache path
** stays a small leaf with no callee-saved register spills. The leaf passes
** the prefix/tail words it already loaded, so a miss reuses both. Split from
** the 9..32 and long-key paths so the per-chain compare has no length dispatch
** and the short hash has no sparse fallback.
*/
static LJ_NOINLINE GCstr *lj_str_new_miss8(lua_State *L, const char *str,
					   MSize len, uint32_t lo,
					   uint32_t hi, global_State *g)
{
  StrHash hash = hash_short_words(g->str.seed, lo, hi);
  MSize coll = 0;
  GCobj *o;
  o = gcref(g->str.tab[hash & g->str.mask]);
  if (LJ_LIKELY(o != NULL)) {
#if LUAJIT_SECURITY_STRHASH
    if (LJ_UNLIKELY((uintptr_t)o & 1))  /* Secondary hash for this chain? */
      return lj_str_new_miss_second(L, str, len, lo, hi, hash);
#endif
    {
      uint64_t hlen = str_hashlen_pack(hash, len);
      do {
	GCstr *sx = gco2str(o);
	if (str_hashlen_eq(sx, hash, len, hlen)) {
	  const char *p = strdata(sx);
	  if (LJ_LIKELY(len >= 4) ?
	      (lo == lj_getu32(p) && hi == lj_getu32(p+len-4)) :
	      str_streq_words8(p, len, lo, hi)) {
	    str_resurrect(g, o);
	    str_hit_store(g, sx, len, lo, hi);
	    return sx;  /* Return existing string. */
	  }
	  coll++;
	}
	coll++;
	o = gcnext(o);
      } while (o != NULL);
    }
  }
#if LUAJIT_SECURITY_STRHASH
  if (LJ_UNLIKELY(coll > LJ_STR_MAXCOLL))
    return lj_str_rehash_chain(L, hash, str, len);
#endif
  return lj_str_alloc(L, g, str, len, hash);
}

/* Cold interning path for keys of 9..32 bytes. Separate from the 1..8-byte
** helper so the sparse hash is unconditional and the chain compare has no
** short-key branch; the long (>32 byte) path stays in lj_str_new_miss_long().
*/
static LJ_NOINLINE GCstr *lj_str_new_miss32(lua_State *L, const char *str,
					    MSize len, uint32_t lo,
					    uint32_t hi, global_State *g)
{
  StrHash hash = hash_sparse_words(g->str.seed, str, len, lo, hi);
  MSize coll = 0;
  GCobj *o;
  o = gcref(g->str.tab[hash & g->str.mask]);
  if (LJ_LIKELY(o != NULL)) {
#if LUAJIT_SECURITY_STRHASH
    if (LJ_UNLIKELY((uintptr_t)o & 1))  /* Secondary hash for this chain? */
      return lj_str_new_miss_second(L, str, len, lo, hi, hash);
#endif
    {
      uint64_t hlen = str_hashlen_pack(hash, len);
      do {
	GCstr *sx = gco2str(o);
	if (str_hashlen_eq(sx, hash, len, hlen)) {
	  if (str_streq_short(str, strdata(sx), len)) {
	    str_resurrect(g, o);
	    str_hit_store(g, sx, len, lo, hi);
	    return sx;  /* Return existing string. */
	  }
	  coll++;
	}
	coll++;
	o = gcnext(o);
      } while (o != NULL);
    }
  }
#if LUAJIT_SECURITY_STRHASH
  if (LJ_UNLIKELY(coll > LJ_STR_MAXCOLL))
    return lj_str_rehash_chain(L, hash, str, len);
#endif
  return lj_str_alloc(L, g, str, len, hash);
}

/* Hit-cache check for keys longer than 32 bytes, kept out of line so the
** common short/medium leaf in lj_str_new() has no inline long compare loop.
*/
static LJ_NOINLINE GCstr *lj_str_new_long(lua_State *L, const char *str,
					  MSize len, uint32_t lo, uint32_t hi)
{
  uint32_t sig = (uint32_t)len ^ lo ^ lj_rol(hi, 13);
  uint32_t h = lj_str_hit_hash(sig);
  uint32_t hidx = lj_str_hit_index(h);
  global_State *g = G(L);
  StrHitSlot slot = g->strhit[hidx];
  if (LJ_LIKELY(str_hit_slot_tag(slot) == str_hit_tag_long(h))) {
    GCstr *sx = str_hit_ptr(slot);
    if (LJ_LIKELY(sx->len == len &&
	str_streq_long(str, strdata(sx), len))) {
      str_resurrect(g, obj2gco(sx));
      return sx;  /* Return cached existing string. */
    }
  }
  return lj_str_new_miss_long(L, g, str, len, lo, hi);
}

/* Cold helpers for tiny keys and invalid lengths, defined after the hot leaf
** so lj_str_new() keeps its compact code placement. */
static LJ_NOINLINE GCstr *lj_str_new_tiny(lua_State *L, const char *str,
					  MSize len);
static LJ_NOINLINE GCstr *lj_str_new_err(lua_State *L, size_t lenx);

/* Intern a string and return string object. */
GCstr *lj_str_new(lua_State *L, const char *str, size_t lenx)
{
  if (LJ_LIKELY(lenx-1 < LJ_MAX_STR-1)) {
    MSize len = (MSize)lenx;
    if (LJ_LIKELY(len >= 4)) {  /* Caveat: unaligned access! */
      uint32_t lo = lj_getu32(str);
      uint32_t hi = lj_getu32(str+len-4);
      if (LJ_LIKELY(len <= 32)) {
	uint32_t sig = (uint32_t)len ^ lo ^ lj_rol(hi, 13);
	/* Check the direct-mapped hit cache before hashing or touching the
	** intern table. The compact tag carries the exact length and part of
	** the signature, so collisions and stale slots reject before the
	** cached object is dereferenced; the full payload compare still
	** verifies the hit. */
	global_State *g = G(L);
	uint32_t h = lj_str_hit_hash(sig);
	uint32_t hidx = lj_str_hit_index(h);
	StrHitSlot slot = g->strhit[hidx];
	if (LJ_LIKELY(str_hit_slot_tag(slot) == str_hit_tag_short(h, len))) {
	  GCstr *sx = str_hit_ptr(slot);
	  if (LJ_LIKELY(len <= 8 ?
	      str_streq_words8(strdata(sx), len, lo, hi) :
	      str_streq_short(str, strdata(sx), len))) {
	    str_resurrect(g, obj2gco(sx));
	    return sx;  /* Return cached existing string. */
	  }
	}
	if (LJ_LIKELY(len <= 8))
	  return lj_str_new_miss8(L, str, len, lo, hi, g);
	return lj_str_new_miss32(L, str, len, lo, hi, g);
      }
      return lj_str_new_long(L, str, len, lo, hi);
    }
    return lj_str_new_tiny(L, str, len);
  }
  return lj_str_new_err(L, lenx);
}

/* Cold hit-cache/interning entry for 1..3 byte keys, kept out of line so
** the common >=4 byte leaf in lj_str_new() stays free of the byte-packed
** prefix path and its callee-saved register needs.
*/
static LJ_NOINLINE GCstr *lj_str_new_tiny(lua_State *L, const char *str,
					  MSize len)
{
  uint32_t lo = (uint32_t)*(const uint8_t *)str |
		((uint32_t)*(const uint8_t *)(str+len-1) << 8) |
		((uint32_t)len << 16);
  uint32_t hi = *(const uint8_t *)(str+(len>>1));
  uint32_t sig = (uint32_t)len ^ lo ^ lj_rol(hi, 13);
  global_State *g = G(L);
  uint32_t h = lj_str_hit_hash(sig);
  uint32_t hidx = lj_str_hit_index(h);
  StrHitSlot slot = g->strhit[hidx];
  if (LJ_LIKELY(str_hit_slot_tag(slot) == str_hit_tag_short(h, len))) {
    GCstr *sx = str_hit_ptr(slot);
    if (LJ_LIKELY(str_streq_words8(strdata(sx), len, lo, hi))) {
      str_resurrect(g, obj2gco(sx));
      return sx;  /* Return cached existing string. */
    }
  }
  return lj_str_new_miss8(L, str, len, lo, hi, g);
}

/* Cold overflow/empty-string entry, kept out of line so lj_str_new() needs
** no stack alignment or frame setup on its hot path. */
static LJ_NOINLINE GCstr *lj_str_new_err(lua_State *L, size_t lenx)
{
  global_State *g = G(L);
  if (lenx)
    lj_err_msg(L, LJ_ERR_STROV);
  return &g->strempty;
}

/* Recycle a dead block into its size class, or free it. The work is inline
** in lj_str.h, so the GC sweep can recycle a whole chain in place.
*/
void LJ_FASTCALL lj_str_free(global_State *g, GCstr *s)
{
  lj_str_recycle(g, s);
}

void LJ_FASTCALL lj_str_init(lua_State *L)
{
  global_State *g = G(L);
  g->str.seed = lj_prng_u64(&g->prng);
  g->strpoolcap = LJ_STRPOOL_MINBYTES;
  memset(g->strhit, 0, sizeof(g->strhit));
  lj_str_resize(L, LJ_MIN_STRTAB-1);
}

#if LUAJIT_SECURITY_STRHASH
/* Cold secondary-hash lookup: a chain flagged after a collision rehash or a
** table-wide secondary hash. Kept out of line so the primary-only miss
** helper has no dense-hash setup or secondary marker test on its hot path. */
static LJ_NOINLINE GCstr *lj_str_new_miss_second(lua_State *L, const char *str,
						 MSize len, uint32_t lo,
						 uint32_t hi, StrHash hash)
{
  global_State *g = G(L);
  GCobj *o;
  hash = hash_dense(g->str.seed, hash, str, len);
  o = (GCobj *)(gcrefu(g->str.tab[hash & g->str.mask]) & ~(uintptr_t)1);
  if (o != NULL) {
    uint64_t hlen = str_hashlen_pack(hash, len);
    do {
      GCstr *sx = gco2str(o);
      if (str_hashlen_eq(sx, hash, len, hlen)) {
	if (memcmp(strdata(sx), str, len) == 0) {
	  str_resurrect(g, o);
	  return sx;  /* Return existing string. */
	}
      }
      o = gcnext(o);
    } while (o != NULL);
  }
  /* Dense hashing never caches the string and never rehashes the chain. */
  return lj_str_alloc_slow(L, str, len, hash, 1);
}
#endif

/* Cold interning path for keys longer than 32 bytes. Uses the inline 8-byte
** compare loop and shares the cold secondary-hash fallback. */
static LJ_NOINLINE GCstr *lj_str_new_miss_long(lua_State *L,
					       global_State *g,
					       const char *str, MSize len,
					       uint32_t lo, uint32_t hi)
{
  StrHash hash = hash_sparse_words(g->str.seed, str, len, lo, hi);
  MSize coll = 0;
  GCobj *o;
  o = gcref(g->str.tab[hash & g->str.mask]);
  if (LJ_LIKELY(o != NULL)) {
#if LUAJIT_SECURITY_STRHASH
    if (LJ_UNLIKELY((uintptr_t)o & 1))  /* Secondary hash for this chain? */
      return lj_str_new_miss_second(L, str, len, lo, hi, hash);
#endif
    {
      uint64_t hlen = str_hashlen_pack(hash, len);
      do {
	GCstr *sx = gco2str(o);
	if (str_hashlen_eq(sx, hash, len, hlen)) {
	  if (str_streq_long(str, strdata(sx), len)) {
	    str_resurrect(g, o);
	    str_hit_store(g, sx, len, lo, hi);
	    return sx;  /* Return existing string. */
	  }
	  coll++;
	}
	coll++;
	o = gcnext(o);
      } while (o != NULL);
    }
  }
#if LUAJIT_SECURITY_STRHASH
  if (LJ_UNLIKELY(coll > LJ_STR_MAXCOLL))
    return lj_str_rehash_chain(L, hash, str, len);
#endif
  return lj_str_alloc_slow(L, str, len, hash, 0);
}
