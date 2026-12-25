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
LJ_FUNC int lj_str_class_kind_slow(GCstr *s);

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
** Bits 4-6 cache the whole-string class pattern shape: CLASS_KNOWN says the
** parse already ran; YES selects the single-class leaf, PLUS the quantified
** greedy-run leaf, and YES|PLUS together identify two adjacent unquantified
** single-byte class items (the class-pair leaf). All leaves have no captures,
** anchors or tail.
*/
#define STR_ARENA		0x80
#define STR_CACHED		0x02
#define STR_PATTERN_KNOWN	0x04
#define STR_PATTERN_YES		0x08
#define STR_CLASS_KNOWN		0x10
#define STR_CLASS_YES		0x20
#define STR_CLASS_PLUS		0x40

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

/* Classify a whole-string class pattern: 0 = not one, 1 = exactly one class
** item, 2 = one class item followed by `+', 3 = two adjacent unquantified
** cacheable class items. The result is immutable for an interned string, so
** it is cached in hashalg.
*/
static LJ_AINLINE int lj_str_class_kind(GCstr *s)
{
  uint8_t alg = s->hashalg;
  if (LJ_LIKELY(alg & STR_CLASS_KNOWN)) {
    int yes = alg & STR_CLASS_YES, plus = alg & STR_CLASS_PLUS;
    return yes ? (plus ? 3 : 1) : (plus ? 2 : 0);
  }
  return lj_str_class_kind_slow(s);
}

/* Check whether a string is exactly one character-class pattern item. */
static LJ_AINLINE int lj_str_is_singleclass(GCstr *s)
{
  return lj_str_class_kind(s) == 1;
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

/* One product of the signature serves both the slot and the tag: the top 13
** bits select the slot and the low ten bits join the exact length in the
** compact tag, so no separate signature fold is needed on every lookup. */
#define lj_str_hit_hash(sig)	((uint32_t)(sig) * 2654435761u)
#define lj_str_hit_index(h)	((h) >> (32 - LJ_STRHIT_BITS))

/* Packed hit-cache slot: the low 16 bits hold the compact tag and the high
** 48 bits hold the GCstr pointer (x86-64 user addresses and all 32-bit
** targets fit). A tag mismatch rejects before dereferencing the cached
** object; long keys keep the full length check because their length does
** not fit in the tag. */
#define STRHIT_TAG_MASK		0x3ffu
#define STRHIT_PTR_SHIFT	16

/* Short keys encode the exact length in the upper tag bits, which also
** keeps the tag nonzero for every length >= 1. Long keys have no room for
** the length, so map a zero hash fragment to 1 (zero marks an empty slot).
*/
static LJ_AINLINE uint16_t str_hit_tag_short(uint32_t h, MSize len)
{
  return (uint16_t)((h & STRHIT_TAG_MASK) | ((uint32_t)len << 10));
}

static LJ_AINLINE uint16_t str_hit_tag_long(uint32_t h)
{
  uint32_t tag = h & STRHIT_TAG_MASK;
  return (uint16_t)(tag ? tag : 1);
}

static LJ_AINLINE StrHitSlot str_hit_pack(GCstr *s, uint16_t tag)
{
  return ((StrHitSlot)(uintptr_t)s << STRHIT_PTR_SHIFT) | tag;
}

static LJ_AINLINE GCstr *str_hit_ptr(StrHitSlot slot)
{
  return (GCstr *)(uintptr_t)(slot >> STRHIT_PTR_SHIFT);
}

static LJ_AINLINE uint16_t str_hit_slot_tag(StrHitSlot slot)
{
  return (uint16_t)slot;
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
    StrHitSlot *hs = &g->strhit[lj_str_hit_index(lj_str_hit_hash(sig))];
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
