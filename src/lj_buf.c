/*
** Buffer handling.
** Copyright (C) 2005-2026 Mike Pall. See Copyright Notice in luajit.h
*/

#define lj_buf_c
#define LUA_CORE

#include "lj_obj.h"
#include "lj_gc.h"
#include "lj_err.h"
#include "lj_buf.h"
#include "lj_str.h"
#include "lj_tab.h"
#include "lj_strfmt.h"

#if LJ_TARGET_X64 || LJ_TARGET_X86
#include <emmintrin.h>
#endif

/* -- Buffer management --------------------------------------------------- */

static void buf_grow(SBuf *sb, MSize sz)
{
  MSize osz = sbufsz(sb), len = sbuflen(sb), nsz = osz;
  char *b;
  GCSize flag;
  if (nsz < LJ_MIN_SBUF) nsz = LJ_MIN_SBUF;
  while (nsz < sz) nsz += nsz;
  flag = sbufflag(sb);
  if ((flag & SBUF_FLAG_COW)) {  /* Copy-on-write semantics. */
    lj_assertG_(G(sbufL(sb)), sb->w == sb->e, "bad SBuf COW");
    b = (char *)lj_mem_new(sbufL(sb), nsz);
    setsbufflag(sb, flag & ~(GCSize)SBUF_FLAG_COW);
    setgcrefnull(sbufX(sb)->cowref);
    memcpy(b, sb->b, osz);
  } else {
    b = (char *)lj_mem_realloc(sbufL(sb), sb->b, osz, nsz);
  }
  if ((flag & SBUF_FLAG_EXT)) {
    sbufX(sb)->r = sbufX(sb)->r - sb->b + b;  /* Adjust read pointer, too. */
  }
  /* Adjust buffer pointers. */
  sb->b = b;
  sb->w = b + len;
  sb->e = b + nsz;
  if ((flag & SBUF_FLAG_BORROW)) {  /* Adjust borrowed buffer pointers. */
    SBuf *bsb = mref(sbufX(sb)->bsb, SBuf);
    bsb->b = b;
    bsb->w = b + len;
    bsb->e = b + nsz;
  }
}

LJ_NOINLINE char *LJ_FASTCALL lj_buf_need2(SBuf *sb, MSize sz)
{
  lj_assertG_(G(sbufL(sb)), sz > sbufsz(sb), "SBuf overflow");
  if (LJ_UNLIKELY(sz > LJ_MAX_BUF))
    lj_err_mem(sbufL(sb));
  buf_grow(sb, sz);
  return sb->b;
}

LJ_NOINLINE char *LJ_FASTCALL lj_buf_more2(SBuf *sb, MSize sz)
{
  if (sbufisext(sb)) {
    SBufExt *sbx = (SBufExt *)sb;
    MSize len = sbufxlen(sbx);
    if (LJ_UNLIKELY(sz > LJ_MAX_BUF || len + sz > LJ_MAX_BUF))
      lj_err_mem(sbufL(sbx));
    if (len + sz > sbufsz(sbx)) {  /* Must grow. */
      buf_grow((SBuf *)sbx, len + sz);
    } else if (sbufiscow(sb) || sbufxslack(sbx) < (sbufsz(sbx) >> 3)) {
      /* Also grow to avoid excessive compactions, if slack < size/8. */
      buf_grow((SBuf *)sbx, sbuflen(sbx) + sz);  /* Not sbufxlen! */
      return sbx->w;
    }
    if (sbx->r != sbx->b) {  /* Compact by moving down. */
      memmove(sbx->b, sbx->r, len);
      sbx->r = sbx->b;
      sbx->w = sbx->b + len;
      lj_assertG_(G(sbufL(sbx)), len + sz <= sbufsz(sbx), "bad SBuf compact");
    }
  } else {
    MSize len = sbuflen(sb);
    lj_assertG_(G(sbufL(sb)), sz > sbufleft(sb), "SBuf overflow");
    if (LJ_UNLIKELY(sz > LJ_MAX_BUF || len + sz > LJ_MAX_BUF))
      lj_err_mem(sbufL(sb));
    buf_grow(sb, len + sz);
  }
  return sb->w;
}

void LJ_FASTCALL lj_buf_shrink(lua_State *L, SBuf *sb)
{
  char *b = sb->b;
  MSize osz = (MSize)(sb->e - b);
  if (osz > 2*LJ_MIN_SBUF) {
    b = lj_mem_realloc(L, b, osz, (osz >> 1));
    sb->w = sb->b = b;  /* Not supposed to keep data across shrinks. */
    sb->e = b + (osz >> 1);
  }
  lj_assertG_(G(sbufL(sb)), !sbufisext(sb), "YAGNI shrink SBufExt");
}

char * LJ_FASTCALL lj_buf_tmp(lua_State *L, MSize sz)
{
  SBuf *sb = &G(L)->tmpbuf;
  setsbufL(sb, L);
  return lj_buf_need(sb, sz);
}

#if LJ_HASBUFFER
void lj_bufx_set(SBufExt *sbx, const char *p, MSize len, GCobj *ref)
{
  lua_State *L = sbufL(sbx);
  if (LJ_LIKELY(sbufiscow(sbx))) {
    /* Already borrowed: replacing the reference needs neither a free nor a
    ** trip through reset/init, only the new range and the GC barrier.
    */
    sbx->r = sbx->b = (char *)p;
    sbx->w = sbx->e = (char *)p + len;
  } else {
    lj_bufx_free(L, sbx);
    lj_bufx_set_cow(L, sbx, p, len);
  }
  setgcref(sbx->cowref, ref);
  lj_gc_objbarrier(L, (GCudata *)sbx - 1, ref);
}

void LJ_FASTCALL lj_bufx_setstr(SBufExt *sbx, GCstr *s)
{
  lua_State *L = sbufL(sbx);
  GCobj *ref = obj2gco(s);
  const char *p = strdata(s);
  MSize len = s->len;
  if (LJ_LIKELY(sbufiscow(sbx))) {
    if (LJ_LIKELY(gcref(sbx->cowref) == ref)) {
      /* Self-set: the string and its writable region are already anchored.
      ** Only restore the read pointer, which skip/get may have advanced. */
      sbx->r = sbx->b;
      return;
    }
    sbx->r = sbx->b = (char *)p;
    sbx->w = sbx->e = (char *)p + len;
  } else {
    lj_bufx_free(L, sbx);
    lj_bufx_set_cow(L, sbx, p, len);
  }
  setgcref(sbx->cowref, ref);
  lj_gc_objbarrier(L, (GCudata *)sbx - 1, ref);
}

#if LJ_HASJIT && LJ_HASFFI
MSize LJ_FASTCALL lj_bufx_more(SBufExt *sbx, MSize sz)
{
  lj_buf_more((SBuf *)sbx, sz);
  return sbufleft(sbx);
}
#endif
#endif

/* -- Low-level buffer put operations ------------------------------------- */

/* Cold grow/long-copy path for lj_buf_putmem(). */
static LJ_NOINLINE SBuf *lj_buf_putmem_slow(SBuf *sb, const void *q, MSize len)
{
  char *w = lj_buf_more(sb, len);
  w = lj_buf_wmem(w, q, len);
  sb->w = w;
  return sb;
}

SBuf *lj_buf_putmem(SBuf *sb, const void *q, MSize len)
{
  char *w = sb->w;
  if (LJ_LIKELY(len <= 32 && len <= (MSize)(sb->e - w))) {
    const char *p = (const char *)q;
    if (len >= 16) {
      memcpy(w, p, 16);
      memcpy(w + len - 16, p + len - 16, 16);
    } else if (len >= 8) {
      memcpy(w, p, 8);
      memcpy(w + len - 8, p + len - 8, 8);
    } else if (len >= 4) {
      memcpy(w, p, 4);
      memcpy(w + len - 4, p + len - 4, 4);
    } else if (len >= 2) {
      memcpy(w, p, 2);
      memcpy(w + len - 2, p + len - 2, 2);
    } else if (len == 1) {
      *w = *p;
    }
    sb->w = w + len;
    return sb;
  }
  return lj_buf_putmem_slow(sb, q, len);
}

#if LJ_HASJIT || LJ_HASFFI
static LJ_NOINLINE SBuf * LJ_FASTCALL lj_buf_putchar2(SBuf *sb, int c)
{
  char *w = lj_buf_more2(sb, 1);
  *w++ = (char)c;
  sb->w = w;
  return sb;
}

SBuf * LJ_FASTCALL lj_buf_putchar(SBuf *sb, int c)
{
  char *w = sb->w;
  if (LJ_LIKELY(w < sb->e)) {
    *w++ = (char)c;
    sb->w = w;
    return sb;
  }
  return lj_buf_putchar2(sb, c);
}
#endif

/* Cold grow/long-copy path for lj_buf_putstr(). Keeping it out of line lets
** the common short-string path inline its copy without saving registers for
** a libc memcpy call. */
static LJ_NOINLINE SBuf *lj_buf_putstr_slow(SBuf *sb, GCstr *s)
{
  MSize len = s->len;
  char *w = lj_buf_more(sb, len);
  w = lj_buf_wmem(w, strdata(s), len);
  sb->w = w;
  return sb;
}

SBuf * LJ_FASTCALL lj_buf_putstr(SBuf *sb, GCstr *s)
{
  MSize len = s->len;
  char *w = sb->w;
  if (LJ_LIKELY(len <= 16 && len <= (MSize)(sb->e - w))) {
    const char *q = strdata(s);
    if (len >= 8) {
      uint64_t a = lj_getu64(q), b = lj_getu64(q+len-8);
      memcpy(w, &a, 8);
      memcpy(w+len-8, &b, 8);
    } else if (len >= 4) {
      uint32_t a = lj_getu32(q), b = lj_getu32(q+len-4);
      memcpy(w, &a, 4);
      memcpy(w+len-4, &b, 4);
    } else if (len >= 2) {
      uint16_t a = lj_getu16(q), b = lj_getu16(q+len-2);
      memcpy(w, &a, 2);
      memcpy(w+len-2, &b, 2);
    } else if (len == 1) {
      *w = *q;
    }
    sb->w = w + len;
    return sb;
  }
  return lj_buf_putstr_slow(sb, s);
}

/* -- High-level buffer put operations ------------------------------------ */

#if LJ_TARGET_X64 || LJ_TARGET_X86
/* Case-convert four bytes at once: ASCII A-Z -> a-z (up == 0) or a-z -> A-Z
** (up != 0), leaving every other byte untouched. The bounded unsigned range
** test is done on all four lanes without branches. */
static LJ_AINLINE uint32_t buf_case4(uint32_t x, int up)
{
  __m128i v = _mm_cvtsi32_si128((int)x);
  __m128i t = _mm_sub_epi8(v, _mm_set1_epi8(up ? 0x61 : 0x41));
  __m128i m = _mm_cmpeq_epi8(_mm_min_epu8(t, _mm_set1_epi8(25)), t);
  __m128i b = _mm_and_si128(m, _mm_set1_epi8(0x20));
  return (uint32_t)_mm_cvtsi128_si32(up ? _mm_sub_epi8(v, b)
					: _mm_add_epi8(v, b));
}

#if LJ_TARGET_X64
static LJ_AINLINE uint64_t buf_case8(uint64_t x, int up)
{
  __m128i v = _mm_cvtsi64_si128((long long)x);
  __m128i t = _mm_sub_epi8(v, _mm_set1_epi8(up ? 0x61 : 0x41));
  __m128i m = _mm_cmpeq_epi8(_mm_min_epu8(t, _mm_set1_epi8(25)), t);
  __m128i b = _mm_and_si128(m, _mm_set1_epi8(0x20));
  return (uint64_t)_mm_cvtsi128_si64(up ? _mm_sub_epi8(v, b)
					: _mm_add_epi8(v, b));
}

/* 4-byte overlap fallback for lengths with a 5..7-byte remainder, where the
** 8-byte word loop plus a final 4-byte store would leave a gap. Kept out of
** line so it does not add register pressure or re-materialized constants to
** the common 8-byte path. */
static LJ_NOINLINE char *buf_case_str_4(const char *q, MSize len,
					int up, char *w)
{
  MSize i = 0;
  for (; i + 4 < len; i += 4) {
    uint32_t x = buf_case4(lj_getu32(q+i), up);
    memcpy(w+i, &x, 4);
  }
  {
    uint32_t x = buf_case4(lj_getu32(q+len-4), up);
    memcpy(w+len-4, &x, 4);
  }
  return w + len;
}
#endif

/* Case-convert a whole string into a buffer, eight bytes per step on x64 and
** four bytes per step on x86, with a final 4-byte store for any tail. The
** overlapping loads keep the whole conversion inside source and destination. */
static LJ_AINLINE char *buf_case_str(const char *q, MSize len,
				     int up, char *w, char *e)
{
  if (LJ_LIKELY(len >= 8)) {
#if LJ_TARGET_X64
    MSize i = 0;
    if (LJ_UNLIKELY((len & 7) > 4))
      return buf_case_str_4(q, len, up, w);
    for (; i + 8 <= len; i += 8) {
      uint64_t x = buf_case8(lj_getu64(q+i), up);
      memcpy(w+i, &x, 8);
    }
    if (i < len) {
      uint64_t x = buf_case8(lj_getu64(q+len-8), up);
      uint32_t hi = (uint32_t)(x >> 32);
      memcpy(w+len-4, &hi, 4);
    }
#else
    MSize i = 0;
    for (; i + 4 < len; i += 4) {
      uint32_t x = buf_case4(lj_getu32(q+i), up);
      memcpy(w+i, &x, 4);
    }
    {
      uint32_t x = buf_case4(lj_getu32(q+len-4), up);
      memcpy(w+len-4, &x, 4);
    }
#endif
    return e;
  }
  if (!up) {
    for (; w < e; w++, q++) {
      uint32_t c = *(unsigned char *)q;
      if (c >= 'A' && c <= 'Z') c += 0x20;
      *w = (char)c;
    }
  } else {
    for (; w < e; w++, q++) {
      uint32_t c = *(unsigned char *)q;
      if (c >= 'a' && c <= 'z') c -= 0x20;
      *w = (char)c;
    }
  }
  return w;
}
#endif

static LJ_NOINLINE SBuf *lj_buf_putstr_reverse_slow(SBuf *sb, GCstr *s)
{
  lj_buf_more2(sb, s->len);
  return lj_buf_putstr_reverse(sb, s);
}

SBuf * LJ_FASTCALL lj_buf_putstr_reverse(SBuf *sb, GCstr *s)
{
  MSize len = s->len;
  char *w, *d, *e;
  const char *q;
  if (LJ_UNLIKELY(len > sbufleft(sb)))
    return lj_buf_putstr_reverse_slow(sb, s);
  w = sb->w;
  e = w + len;
  q = strdata(s);
  if (LJ_LIKELY(len >= 8)) {
    /* Each source word maps to the mirrored destination word byte-reversed;
    ** the tail uses an overlapping last-word store. */
#if LJ_TARGET_X64
    const char *p = q + len;
    d = w;
    do {
      uint64_t x;
      p -= 8;
      x = lj_bswap64(lj_getu64(p));
      memcpy(d, &x, 8);
      d += 8;
    } while ((MSize)(e - d) >= 8);
    if (d < e) {
      MSize rem = (MSize)(e - d);
      uint64_t x = lj_bswap64(lj_getu64(q));
      if (rem > 4) {
	uint32_t y = lj_bswap(lj_getu32(q + rem - 4));
	memcpy(d, &y, 4);
      }
      {
	uint32_t hi = (uint32_t)(x >> 32);
	memcpy(e-4, &hi, 4);
      }
    }
#else
    MSize i = 0;
    for (; i + 4 < len; i += 4) {
      uint32_t x = lj_bswap(lj_getu32(q+len-4-i));
      memcpy(w+i, &x, 4);
    }
    {
      uint32_t x = lj_bswap(lj_getu32(q));
      memcpy(w+len-4, &x, 4);
    }
#endif
    sb->w = e;
    return sb;
  }
  q += len;
  while (w < e)
    *w++ = *--q;
  sb->w = w;
  return sb;
}

static LJ_NOINLINE SBuf *lj_buf_putstr_lower_slow(SBuf *sb, GCstr *s)
{
  lj_buf_more2(sb, s->len);
  return lj_buf_putstr_lower(sb, s);
}

SBuf * LJ_FASTCALL lj_buf_putstr_lower(SBuf *sb, GCstr *s)
{
  MSize len = s->len;
  char *w, *e;
  const char *q;
  if (LJ_UNLIKELY(len > sbufleft(sb)))
    return lj_buf_putstr_lower_slow(sb, s);
  w = sb->w;
  e = w + len;
  q = strdata(s);
#if LJ_TARGET_X64 || LJ_TARGET_X86
  if (LJ_LIKELY(len >= 8)) {
    sb->w = buf_case_str(q, len, 0, w, e);
    return sb;
  }
#endif
  for (; w < e; w++, q++) {
    uint32_t c = *(unsigned char *)q;
#if LJ_TARGET_PPC
    *w = c + ((c >= 'A' && c <= 'Z') << 5);
#else
    if (c >= 'A' && c <= 'Z') c += 0x20;
    *w = c;
#endif
  }
  sb->w = w;
  return sb;
}

static LJ_NOINLINE SBuf *lj_buf_putstr_upper_slow(SBuf *sb, GCstr *s)
{
  lj_buf_more2(sb, s->len);
  return lj_buf_putstr_upper(sb, s);
}

SBuf * LJ_FASTCALL lj_buf_putstr_upper(SBuf *sb, GCstr *s)
{
  MSize len = s->len;
  char *w, *e;
  const char *q;
  if (LJ_UNLIKELY(len > sbufleft(sb)))
    return lj_buf_putstr_upper_slow(sb, s);
  w = sb->w;
  e = w + len;
  q = strdata(s);
#if LJ_TARGET_X64 || LJ_TARGET_X86
  if (LJ_LIKELY(len >= 8)) {
    sb->w = buf_case_str(q, len, 1, w, e);
    return sb;
  }
#endif
  for (; w < e; w++, q++) {
    uint32_t c = *(unsigned char *)q;
#if LJ_TARGET_PPC
    *w = c - ((c >= 'a' && c <= 'z') << 5);
#else
    if (c >= 'a' && c <= 'z') c -= 0x20;
    *w = c;
#endif
  }
  sb->w = w;
  return sb;
}

SBuf *lj_buf_putstr_rep(SBuf *sb, GCstr *s, int32_t rep)
{
  MSize len = s->len;
  if (rep > 0 && len) {
    uint64_t tlen = (uint64_t)rep * len;
    char *w;
    if (LJ_UNLIKELY(tlen > LJ_MAX_STR))
      lj_err_mem(sbufL(sb));
    w = lj_buf_more(sb, (MSize)tlen);
    if (len == 1) {  /* Optimize a common case. */
      uint32_t c = strdata(s)[0];
      do { *w++ = c; } while (--rep > 0);
    } else {
      /* Copy the pattern with exponentially growing chunks instead of
      ** re-copying the source for every repetition. This turns the inner
      ** copy loop into O(log(rep)) memcpy() calls, which is much cheaper
      ** than rep calls to the (short) byte-copy loop for small patterns.
      */
      MSize cur = len;
      memcpy(w, strdata(s), len);
      while (cur < (MSize)tlen) {
	MSize n = (MSize)tlen - cur;
	if (n > cur) n = cur;
	memcpy(w+cur, w, n);
	cur += n;
      }
      w += (MSize)tlen;
    }
    sb->w = w;
  }
  return sb;
}

/* Write k8/8 in the default tostring() format (at most three fractional
** digits, trailing zeroes stripped), matching strfmt_wfrac8(). */
static LJ_AINLINE char *buf_wfrac8(char *p, int32_t k8)
{
  uint32_t u = (uint32_t)k8, frac;
  if (k8 < 0) { *p++ = '-'; u = (uint32_t)0 - u; }
  p = lj_strfmt_wint_core(p, (int32_t)(u >> 3));
  if ((frac = (u & 7) * 125) != 0) {
    *p++ = '.';
    *p++ = (char)('0' + frac / 100);
    if (frac % 100) {
      *p++ = (char)('0' + (frac / 10) % 10);
      if (frac % 10) *p++ = (char)('0' + frac % 10);
    }
  }
  return p;
}

/* Fast path for table.concat's default number formatting: integral and
** eighth-fraction numbers are written directly into the reserve capacity,
** matching strfmt_g14(). Returns NULL for the generic formatter. */
static LJ_AINLINE char *buf_putfnum_g14(char *p, lua_Number n)
{
  TValue t;
  int32_t k;
  t.n = n;
  k = lj_num2int(n);
  if ((lua_Number)k == n && (k != 0 || !(t.u32.hi & 0x80000000)))
    return lj_strfmt_wint_core(p, k);
  {
    lua_Number n8 = n * 8;
    int32_t k8 = lj_num2int(n8);
    if ((lua_Number)k8 == n8 && (k8 != 0 || !(t.u32.hi & 0x80000000)))
      return buf_wfrac8(p, k8);
  }
  return NULL;
}

/* Copy a short string payload into buffer reserve capacity without a libc
** call. Overlapping loads/stores stay inside source and destination. */
static LJ_AINLINE char *buf_puttab_copy(char *w, const char *q, MSize len)
{
  if (LJ_LIKELY(len <= 16)) {
    if (len >= 8) {
      uint64_t a = lj_getu64(q), b = lj_getu64(q+len-8);
      memcpy(w, &a, 8);
      memcpy(w+len-8, &b, 8);
    } else if (len >= 4) {
      uint32_t a = lj_getu32(q), b = lj_getu32(q+len-4);
      memcpy(w, &a, 4);
      memcpy(w+len-4, &b, 4);
    } else if (len >= 2) {
      uint16_t a = lj_getu16(q), b = lj_getu16(q+len-2);
      memcpy(w, &a, 2);
      memcpy(w+len-2, &b, 2);
    } else if (len == 1) {
      *w = *q;
    }
    return w + len;
  }
  return (char *)memcpy(w, q, len) + len;
}

SBuf *lj_buf_puttab(SBuf *sb, GCtab *t, GCstr *sep, int32_t i, int32_t e)
{
  MSize seplen = sep ? sep->len : 0;
  if (i <= e) {
    char *w = sb->w, *send = sb->e;
    const char *sepp = seplen ? strdata(sep) : NULL;
    TValue *tv = NULL, *tvend = NULL;
    /* Fast path: iterate the contiguous array part directly. */
    if (inarray(t, i)) {
      tv = arrayslot(t, i);
      tvend = arrayslot(t, 0) + t->asize;
    }
    for (;;) {
      cTValue *o;
      MSize need;
      if (LJ_LIKELY(tv != NULL && tv < tvend)) {
	o = tv++;
      } else {
	o = lj_tab_getint(t, i);
	if (!o) {
	badtype:  /* Error: bad element type. */
	  sb->w = (char *)(intptr_t)i;  /* Store failing index. */
	  return NULL;
	}
      }
      if (tvisstr(o)) {
	GCstr *s = strV(o);
	MSize len = s->len;
	need = len + seplen;
	if (LJ_UNLIKELY(need > (MSize)(send - w))) {
	  sb->w = w;
	  w = lj_buf_more(sb, need);
	  send = sb->e;
	}
	w = buf_puttab_copy(w, strdata(s), len);
      } else if (tvisint(o)) {
	need = STRFMT_MAXBUF_INT + seplen;
	if (LJ_UNLIKELY(need > (MSize)(send - w))) {
	  sb->w = w;
	  w = lj_buf_more(sb, need);
	  send = sb->e;
	}
	w = lj_strfmt_wint(w, intV(o));
      } else if (tvisnum(o)) {
	lua_Number n = numV(o);
	need = STRFMT_MAXBUF_INT + 4 + seplen;
	if (LJ_UNLIKELY(need > (MSize)(send - w))) {
	  sb->w = w;
	  w = lj_buf_more(sb, need);
	  send = sb->e;
	}
	{
	  char *p = buf_putfnum_g14(w, n);
	  if (LJ_LIKELY(p != NULL)) {
	    w = p;
	  } else {
	    need = STRFMT_MAXBUF_NUM + seplen;
	    if (LJ_UNLIKELY(need > (MSize)(send - w))) {
	      sb->w = w;
	      w = lj_buf_more(sb, need);
	      send = sb->e;
	    }
	    sb->w = w;
	    w = lj_strfmt_putfnum(sb, STRFMT_G14, n)->w;
	    send = sb->e;
	  }
	}
      } else {
	goto badtype;
      }
      if (i == e) {
	sb->w = w;
	break;
      }
      i++;
      if (seplen) {
	if (seplen == 1)
	  *w++ = *sepp;
	else
	  w = buf_puttab_copy(w, sepp, seplen);
      }
    }
  }
  return sb;
}

/* -- Miscellaneous buffer operations ------------------------------------- */

GCstr * LJ_FASTCALL lj_buf_tostr(SBuf *sb)
{
  return lj_str_new(sbufL(sb), sb->b, sbuflen(sb));
}

/* Concatenate two strings. */
GCstr *lj_buf_cat2str(lua_State *L, GCstr *s1, GCstr *s2)
{
  MSize len1 = s1->len, len2 = s2->len;
  char *buf = lj_buf_tmp(L, len1 + len2);
  memcpy(buf, strdata(s1), len1);
  memcpy(buf+len1, strdata(s2), len2);
  return lj_str_new(L, buf, len1 + len2);
}

/* Read ULEB128 from buffer. */
uint32_t LJ_FASTCALL lj_buf_ruleb128(const char **pp)
{
  const uint8_t *w = (const uint8_t *)*pp;
  uint32_t v = *w++;
  if (LJ_UNLIKELY(v >= 0x80)) {
    int sh = 0;
    v &= 0x7f;
    do { v |= ((*w & 0x7f) << (sh += 7)); } while (*w++ >= 0x80);
  }
  *pp = (const char *)w;
  return v;
}

