/*
** String handling.
** Copyright (C) 2005-2026 Mike Pall. See Copyright Notice in luajit.h
*/

#ifndef _LJ_STR_H
#define _LJ_STR_H

#include <stdarg.h>

#include "lj_obj.h"
#include "lj_gc.h"

/* String helpers. */
LJ_FUNC int32_t LJ_FASTCALL lj_str_cmp(GCstr *a, GCstr *b);
LJ_FUNC const char *lj_str_find(const char *s, const char *f,
				MSize slen, MSize flen);
LJ_FUNC int lj_str_haspattern_slow(GCstr *s);

/* String interning. */
LJ_FUNC void lj_str_resize(lua_State *L, MSize newmask);
LJ_FUNCA GCstr *lj_str_new(lua_State *L, const char *str, size_t len);
LJ_FUNC void LJ_FASTCALL lj_str_free(global_State *g, GCstr *s);
LJ_FUNC void lj_str_freepool(global_State *g);
LJ_FUNC void LJ_FASTCALL lj_str_init(lua_State *L);
#define lj_str_freetab(g) \
  (lj_mem_freevec(g, g->str.tab, g->str.mask+1, GCRef))

#define lj_str_newz(L, s)	(lj_str_new(L, s, strlen(s)))
#define lj_str_newlit(L, s)	(lj_str_new(L, "" s, sizeof(s)-1))
#define lj_str_size(len)	(sizeof(GCstr) + (((len)+4) & ~(MSize)3))

/* Bit 7 of GCstr.hashalg marks a block carved from an arena chunk, so the
** recycler never hands such a block to the general allocator on its own.
** Bit 1 marks a string that was placed in the intern hit cache; every
** hash-algorithm test masks it off and every reassignment preserves it.
** Bits 2-3 cache the immutable lj_str_haspattern() result: KNOWN says the
** scan already ran, YES records that a pattern character was found.
*/
#define STR_ARENA		0x80
#define STR_CACHED		0x02
#define STR_PATTERN_KNOWN	0x04
#define STR_PATTERN_YES		0x08

/* Check whether a string has a pattern matching character. The scan is run
** at most once per interned string and the result cached in hashalg.
*/
static LJ_AINLINE int lj_str_haspattern(GCstr *s)
{
  uint8_t alg = s->hashalg;
  if (LJ_LIKELY(alg & STR_PATTERN_KNOWN))
    return (alg & STR_PATTERN_YES) != 0;
  return lj_str_haspattern_slow(s);
}

/* Cheap content signature for the direct-mapped intern hit cache. It selects
** the cache slot and acts as a prefilter; a hit is still verified by a length
** and full payload compare. Keeping it independent of the seeded hash lets a
** cache hit skip hash_sparse() entirely. For short keys it uses the same
** loads as hash_short(), so a miss can reuse them.
*/
static LJ_AINLINE uint32_t str_hit_sig(const char *str, MSize len)
{
  uint32_t lo, hi;
  if (LJ_LIKELY(len >= 4)) {  /* Caveat: unaligned access! */
    lo = lj_getu32(str);
    hi = lj_getu32(str+len-4);
  } else if (len) {
    lo = (uint32_t)*(const uint8_t *)str |
	 ((uint32_t)*(const uint8_t *)(str+len-1) << 8) |
	 ((uint32_t)len << 16);
    hi = *(const uint8_t *)(str+(len>>1));
  } else {
    lo = hi = 0;
  }
  return (uint32_t)len ^ lo ^ lj_rol(hi, 13);
}

#define lj_str_hit_index(sig) \
  (((sig) * 2654435761u) >> (32 - LJ_STRHIT_BITS))

/* Packed hit-cache slot: the low 48 bits hold the GCstr pointer (x86-64 user
** addresses and all 32-bit targets fit) and the high 16 bits hold a compact
** tag with the exact length for keys <= 32 bytes plus ten folded signature
** bits. A tag mismatch rejects before dereferencing the cached object; long
** keys keep the full length check because their length does not fit.
*/
#define STRHIT_PTR_MASK		((uint64_t)0x0000ffffffffffffull)
#define STRHIT_TAG_SHIFT	48

static LJ_AINLINE uint16_t str_hit_tag(uint32_t sig, MSize len)
{
  uint32_t fold = sig ^ (sig >> 10) ^ (sig >> 20);
  uint32_t tag = LJ_LIKELY(len <= 32) ?
    ((uint32_t)len << 10) | (fold & 0x3ffu) : (fold & 0x3ffu);
  return (uint16_t)(tag ? tag : 1);  /* Zero tag marks an empty slot. */
}

static LJ_AINLINE StrHitSlot str_hit_pack(GCstr *s, uint16_t tag)
{
  return (StrHitSlot)(uintptr_t)s | ((StrHitSlot)tag << STRHIT_TAG_SHIFT);
}

static LJ_AINLINE GCstr *str_hit_ptr(StrHitSlot slot)
{
  return (GCstr *)(uintptr_t)(slot & STRHIT_PTR_MASK);
}

static LJ_AINLINE uint16_t str_hit_slot_tag(StrHitSlot slot)
{
  return (uint16_t)(slot >> STRHIT_TAG_SHIFT);
}

/* Free a dead string and recycle its block through the size-class pool.
** Kept inline since the GC sweeps whole hash chains: an out-of-line call per
** dead string refetches the global state and the pool bookkeeping for every
** block. The pool rules are unchanged: an arena block always goes back on its
** class list (its chunk stays charged), a heap block only while the retention
** budget allows it, and otherwise the general allocator gets the block back.
*/
static LJ_AINLINE void lj_str_recycle(global_State *g, GCstr *s)
{
  MSize size = lj_str_size(s->len);
  MSize cls = size >> 2;
  if (s->hashalg & STR_CACHED) {  /* Drop cached entry before reusing block. */
    uint32_t sig = str_hit_sig(strdata(s), s->len);
    StrHitSlot *hs = &g->strhit[lj_str_hit_index(sig)];
    if (str_hit_ptr(*hs) == s)
      *hs = 0;
  }
  g->str.num--;
  if (LJ_LIKELY(cls < LJ_STRPOOL_N)) {
    if (LJ_UNLIKELY(s->hashalg & STR_ARENA)) {
      *(void **)s = g->strclass[cls].pool;
      g->strclass[cls].pool = s;
      g->gc.total -= size;  /* Pooled blocks count as freed. */
      return;
    }
    if (LJ_LIKELY(g->strpoolbytes + g->strchunkbytes + size <=
		  g->strpoolcap)) {
      *(void **)s = g->strclass[cls].pool;
      g->strclass[cls].pool = s;  /* Recycle through the size class. */
      g->strpoolbytes += size;
      g->gc.total -= size;  /* Pooled blocks count as freed. */
      return;
    }
    if (g->strpoolcap < LJ_STRPOOL_MAXBYTES)
      g->str.poolfull = 1;  /* Note the demand; grow at the next sweep end. */
  }
  lj_mem_free(g, s, size);
}

#endif
