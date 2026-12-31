/*
** String formatting.
** Copyright (C) 2005-2026 Mike Pall. See Copyright Notice in luajit.h
*/

#include <stdio.h>

#define lj_strfmt_c
#define LUA_CORE

#include "lj_obj.h"
#include "lj_err.h"
#include "lj_buf.h"
#include "lj_str.h"
#include "lj_meta.h"
#include "lj_state.h"
#include "lj_char.h"
#include "lj_strfmt.h"
#if LJ_HASFFI
#include "lj_ctype.h"
#endif
#include "lj_lib.h"

/* -- Format parser ------------------------------------------------------- */

static const uint8_t strfmt_map[('x'-'A')+1] = {
  STRFMT_A,0,0,0,STRFMT_E,STRFMT_F,STRFMT_G,0,0,0,0,0,0,
  0,0,0,0,0,0,0,0,0,0,STRFMT_X,0,0,
  0,0,0,0,0,0,
  STRFMT_A,0,STRFMT_C,STRFMT_D,STRFMT_E,STRFMT_F,STRFMT_G,0,STRFMT_I,0,0,0,0,
  0,STRFMT_O,STRFMT_P,STRFMT_Q,0,STRFMT_S,0,STRFMT_U,0,0,STRFMT_X
};

static LJ_AINLINE const uint8_t *strfmt_scanlit(const uint8_t *p,
						 const uint8_t *e)
{
  while (p < e && *p != '%')
    p++;
  return p;
}

SFormat LJ_FASTCALL lj_strfmt_parse(FormatState *fs)
{
  const uint8_t *p = fs->p, *e = fs->e;
  fs->str = (const char *)p;
  p = strfmt_scanlit(p, e);
  if (p < e && p[1] == '%') {  /* '%%' escape inside the literal run. */
    p++;  /* Keep one '%' in this literal. */
    fs->p = p+1;
    fs->len = (MSize)(p - (const uint8_t *)fs->str);
    return STRFMT_LIT;
  }
  if (p == e || p != (const uint8_t *)fs->str) {
    fs->p = p;
    fs->len = (MSize)(p - (const uint8_t *)fs->str);
    return fs->len ? STRFMT_LIT : STRFMT_EOF;
  }
  {  /* A format item starts at p. Lean path for flagless conversions. */
    SFormat sf = 0;
    uint32_t c;
    switch (p[1]) {
    case 'd': case 'i':
      fs->p = p+2; return STRFMT_D;
    case 's':
      fs->p = p+2; return STRFMT_S;
    case 'q':
      fs->p = p+2; return STRFMT_Q;
    default:
      break;
    }
    for (p++; (uint32_t)*p - ' ' <= (uint32_t)('0' - ' '); p++) {
      /* Parse flags. */
      if (*p == '-') sf |= STRFMT_F_LEFT;
      else if (*p == '+') sf |= STRFMT_F_PLUS;
      else if (*p == '0') sf |= STRFMT_F_ZERO;
      else if (*p == ' ') sf |= STRFMT_F_SPACE;
      else if (*p == '#') sf |= STRFMT_F_ALT;
      else break;
    }
    if ((uint32_t)*p - '0' < 10) {  /* Parse width. */
      uint32_t width = (uint32_t)*p++ - '0';
      if ((uint32_t)*p - '0' < 10)
	width = (uint32_t)*p++ - '0' + width*10;
      sf |= (width << STRFMT_SH_WIDTH);
    }
    if (*p == '.') {  /* Parse precision. */
      uint32_t prec = 0;
      p++;
      if ((uint32_t)*p - '0' < 10) {
	prec = (uint32_t)*p++ - '0';
	if ((uint32_t)*p - '0' < 10)
	  prec = (uint32_t)*p++ - '0' + prec*10;
      }
      sf |= ((prec+1) << STRFMT_SH_PREC);
    }
    /* Parse conversion. */
    c = (uint32_t)*p - 'A';
    if (LJ_LIKELY(c <= (uint32_t)('x' - 'A'))) {
      uint32_t sx = strfmt_map[c];
      if (sx) {
	fs->p = p+1;
	return (sf | sx | ((c & 0x20) ? 0 : STRFMT_F_UPPER));
      }
    }
    /* Return error location. */
    if (*p >= 32) p++;
    fs->len = (MSize)(p - (const uint8_t *)fs->str);
    fs->p = fs->e;
    return STRFMT_ERR;
  }
}

/* -- Raw conversions ----------------------------------------------------- */

/* Two decimal digits per byte pair: "00", "01", ..., "99". */
LJ_DATADEF const char lj_strfmt_digits2[201] =
  "00010203040506070809"
  "10111213141516171819"
  "20212223242526272829"
  "30313233343536373839"
  "40414243444546474849"
  "50515253545556575859"
  "60616263646566676869"
  "70717273747576777879"
  "80818283848586878889"
  "90919293949596979899";

char * LJ_FASTCALL lj_strfmt_wint(char *p, int32_t k)
{
  return lj_strfmt_wint_core(p, k);
}

/* Write pointer to buffer. */
char * LJ_FASTCALL lj_strfmt_wptr(char *p, const void *v)
{
  ptrdiff_t x = (ptrdiff_t)v;
  MSize i, n = STRFMT_MAXBUF_PTR;
  if (x == 0) {
    *p++ = 'N'; *p++ = 'U'; *p++ = 'L'; *p++ = 'L';
    return p;
  }
#if LJ_64
  /* Shorten output for 64 bit pointers. */
  n = 2+2*4+((x >> 32) ? 2+2*(lj_fls((uint32_t)(x >> 32))>>3) : 0);
#endif
  p[0] = '0';
  p[1] = 'x';
  for (i = n-1; i >= 2; i--, x >>= 4)
    p[i] = "0123456789abcdef"[(x & 15)];
  return p+n;
}

/* Write ULEB128 to buffer. */
char * LJ_FASTCALL lj_strfmt_wuleb128(char *p, uint32_t v)
{
  for (; v >= 0x80; v >>= 7)
    *p++ = (char)((v & 0x7f) | 0x80);
  *p++ = (char)v;
  return p;
}

/* Return string or write number to tmp buffer and return pointer to start. */
const char *lj_strfmt_wstrnum(lua_State *L, cTValue *o, MSize *lenp)
{
  SBuf *sb;
  if (tvisstr(o)) {
    *lenp = strV(o)->len;
    return strVdata(o);
  } else if (tvisbuf(o)) {
    SBufExt *sbx = bufV(o);
    *lenp = sbufxlen(sbx);
    return sbx->r ? sbx->r : "";
  } else if (tvisint(o)) {
    sb = lj_strfmt_putint(lj_buf_tmp_(L), intV(o));
  } else if (tvisnum(o)) {
    sb = lj_strfmt_putfnum(lj_buf_tmp_(L), STRFMT_G14, o->n);
  } else {
    return NULL;
  }
  *lenp = sbuflen(sb);
  return sb->b;
}

/* -- Unformatted conversions to buffer ----------------------------------- */

/* Cold grow path for lj_strfmt_putint(), kept out of line so the common
** in-capacity path is a leaf with no prologue or saved registers. */
static LJ_NOINLINE SBuf *lj_strfmt_putint_slow(SBuf *sb, int32_t k)
{
  sb->w = lj_strfmt_wint_core(lj_buf_more2(sb, STRFMT_MAXBUF_INT), k);
  return sb;
}

/* Add integer to buffer. */
SBuf * LJ_FASTCALL lj_strfmt_putint(SBuf *sb, int32_t k)
{
  char *w = sb->w;
  if (LJ_UNLIKELY(STRFMT_MAXBUF_INT > (MSize)(sb->e - w)))
    return lj_strfmt_putint_slow(sb, k);
  sb->w = lj_strfmt_wint_core(w, k);
  return sb;
}

#if LJ_HASJIT
/* Add number to buffer. */
SBuf * LJ_FASTCALL lj_strfmt_putnum(SBuf *sb, cTValue *o)
{
  return lj_strfmt_putfnum(sb, STRFMT_G14, o->n);
}
#endif

SBuf * LJ_FASTCALL lj_strfmt_putptr(SBuf *sb, const void *v)
{
  sb->w = lj_strfmt_wptr(lj_buf_more(sb, STRFMT_MAXBUF_PTR), v);
  return sb;
}

/* Emit one byte of a quoted string at the local write pointer. */
static LJ_AINLINE char *strfmt_quotechar(char *w, const char *s)
{
  uint32_t c = (uint32_t)(uint8_t)*s;
  if (c == '"' || c == '\\' || c == '\n') {
    *w++ = '\\';
  } else if (lj_char_iscntrl(c)) {  /* This can only be 0-31 or 127. */
    uint32_t d;
    *w++ = '\\';
    if (c >= 100 || lj_char_isdigit((uint8_t)s[1])) {
      *w++ = (char)('0'+(c >= 100)); if (c >= 100) c -= 100;
      d = (c * 205) >> 11; c -= d * 10; *w++ = (char)('0'+d);
    } else if (c >= 10) {
      d = (c * 205) >> 11; c -= d * 10; *w++ = (char)('0'+d);
    }
    c += '0';
  }
  *w++ = (char)c;
  return w;
}

/* Fill a small field without turning it into a libc memset call. */
static LJ_AINLINE char *strfmt_fill(char *w, char c, MSize n)
{
  uint64_t cc = 0x0101010101010101ull * (uint8_t)c;
  if (n <= 16) {
    if (n >= 8) {
      memcpy(w, &cc, 8);
      memcpy(w + n - 8, &cc, 8);
      return w + n;
    }
    if (n >= 4) {
      memcpy(w, &cc, 4);
      w += 4;
      n -= 4;
    }
    if (n >= 2) {
      memcpy(w, &cc, 2);
      w += 2;
      n -= 2;
    }
    if (n) *w++ = c;
    return w;
  }
  memset(w, c, n);
  return w + n;
}

/* Copy a short byte run without a libc memcpy call. */
static LJ_AINLINE char *strfmt_copy(char *w, const char *q, MSize n)
{
  if (n <= 16) {
    if (n >= 8) {
      memcpy(w, q, 8);
      memcpy(w + n - 8, q + n - 8, 8);
    } else if (n >= 4) {
      memcpy(w, q, 4);
      memcpy(w + n - 4, q + n - 4, 4);
    } else if (n >= 2) {
      memcpy(w, q, 2);
      memcpy(w + n - 2, q + n - 2, 2);
    } else if (n) {
      *w = *q;
    }
    return w + n;
  }
  return (char *)memcpy(w, q, n) + n;
}

/* Bytes emitted verbatim by %q (no quote, backslash or control escape). */
static LJ_AINLINE int strfmt_quotesafe(uint32_t c)
{
  return c >= 32 && c != 127 && c != '"' && c != '\\';
}

/* Add quoted string to buffer. Reserve the worst-case 4 bytes per input byte
** plus both quotes for short strings, then emit through a local write pointer
** with one capacity check instead of one per input byte. Longer strings use
** bounded chunks; near LJ_MAX_BUF the chunk shrinks to one byte to keep the
** original incremental growth/error boundary.
*/
static SBuf *strfmt_putquotedlen(SBuf *sb, const char *s, MSize len)
{
  const char *e = s + len;
  char *w;
  if (LJ_LIKELY(len <= 64 &&
      sbuflen(sb) <= LJ_MAX_BUF - (len * 4u + 2u))) {
    w = lj_buf_more(sb, len * 4u + 2u);
    *w++ = '"';
    while (s < e) {
      const char *q = s;
      while (q < e && strfmt_quotesafe((uint8_t)*q)) q++;
      if (q != s) {
	w = strfmt_copy(w, s, (MSize)(q - s));
	s = q;
      }
      if (s < e)
	w = strfmt_quotechar(w, s++);
    }
    *w++ = '"';
    sb->w = w;
    return sb;
  }
  lj_buf_putb(sb, '"');
  while (s < e) {
    MSize n = (MSize)(e - s);
    MSize left;
    if (n > 64)
      n = 64;
    if (LJ_UNLIKELY(n > 1 && sbuflen(sb) > LJ_MAX_BUF - n * 4))
      n = 1;
    w = lj_buf_more(sb, n * 4);
    left = n;
    while (left) {
      const char *q = s;
      const char *ce = s + left;
      while (q < ce && strfmt_quotesafe((uint8_t)*q)) q++;
      if (q != s) {
	w = strfmt_copy(w, s, (MSize)(q - s));
	left -= (MSize)(q - s);
	s = q;
      }
      if (left) {
	w = strfmt_quotechar(w, s++);
	left--;
      }
    }
    sb->w = w;
  }
  lj_buf_putb(sb, '"');
  return sb;
}

#if LJ_HASJIT
SBuf * LJ_FASTCALL lj_strfmt_putquoted(SBuf *sb, GCstr *str)
{
  return strfmt_putquotedlen(sb, strdata(str), str->len);
}

/* Exact output length of lj_strfmt_putquoted(), without building the buffer.
** Must mirror strfmt_quotechar()'s escape widths, including its dependency
** on the following byte for short decimal control escapes.
*/
int32_t LJ_FASTCALL lj_strfmt_quoted_len(GCstr *str)
{
  const char *s = strdata(str), *e = s + str->len;
  MSize len = 2;
  while (s < e) {
    const char *q = s;
    while (q < e && strfmt_quotesafe((uint8_t)*q)) q++;
    len += (MSize)(q - s);
    if (q == e) break;
    s = q;
    {
      uint32_t c = (uint32_t)(uint8_t)*s;
      if (c == '"' || c == '\\' || c == '\n') {
	len += 2;
      } else if (c >= 100 || lj_char_isdigit((uint8_t)s[1])) {
	len += 4;
      } else if (c >= 10) {
	len += 3;
      } else {
	len += 2;
      }
    }
    s++;
  }
  return (int32_t)len;
}
#endif

/* -- Formatted conversions to buffer ------------------------------------- */

/* Add formatted char to buffer. */
SBuf *lj_strfmt_putfchar(SBuf *sb, SFormat sf, int32_t c)
{
  MSize width = STRFMT_WIDTH(sf);
  char *w = lj_buf_more(sb, width > 1 ? width : 1);
  if ((sf & STRFMT_F_LEFT)) {
    *w++ = (char)c;
    if (width > 1) w = strfmt_fill(w, ' ', width - 1);
  } else {
    if (width > 1) w = strfmt_fill(w, ' ', width - 1);
    *w++ = (char)c;
  }
  sb->w = w;
  return sb;
}

/* Add formatted string to buffer. */
static SBuf *strfmt_putfstrlen(SBuf *sb, SFormat sf, const char *s, MSize len)
{
  MSize width = STRFMT_WIDTH(sf);
  char *w;
  if (len > STRFMT_PREC(sf)) len = STRFMT_PREC(sf);
  w = lj_buf_more(sb, width > len ? width : len);
  if (LJ_LIKELY(width <= len)) {
    w = strfmt_copy(w, s, len);
  } else if ((sf & STRFMT_F_LEFT)) {
    w = strfmt_copy(w, s, len);
    w = strfmt_fill(w, ' ', width - len);
  } else {
    w = strfmt_fill(w, ' ', width - len);
    w = strfmt_copy(w, s, len);
  }
  sb->w = w;
  return sb;
}

#if LJ_HASJIT
SBuf *lj_strfmt_putfstr(SBuf *sb, SFormat sf, GCstr *str)
{
  return strfmt_putfstrlen(sb, sf, strdata(str), str->len);
}
#endif

/* Write exactly eight decimal digits of r < 100000000 in reverse at q-8. */
static LJ_AINLINE char *strfmt_wdec8zrev(char *q, uint32_t r)
{
  uint32_t q2 = r / 100;
  uint32_t q4 = r / 10000;
  uint32_t q6 = r / 1000000;
  q -= 8;
  memcpy(q, lj_strfmt_digits2 + q6*2, 2);
  memcpy(q + 2, lj_strfmt_digits2 + (q4 - q6*100)*2, 2);
  memcpy(q + 4, lj_strfmt_digits2 + (q2 - q4*100)*2, 2);
  memcpy(q + 6, lj_strfmt_digits2 + (r - q2*100)*2, 2);
  return q;
}

/* Write large 32-bit decimal values with independent digit-pair quotients. */
static LJ_NOINLINE char *strfmt_wdec32revbig(char *q, uint32_t u)
{
  uint32_t q2 = u / 100;
  uint32_t q4 = u / 10000;
  uint32_t q6 = u / 1000000;
  if (q6 < 100) {
    q -= 6;
    memcpy(q, lj_strfmt_digits2 + (q4 - q6*100)*2, 2);
    memcpy(q + 2, lj_strfmt_digits2 + (q2 - q4*100)*2, 2);
    memcpy(q + 4, lj_strfmt_digits2 + (u - q2*100)*2, 2);
    if (q6 >= 10) {
      q -= 2;
      memcpy(q, lj_strfmt_digits2 + q6*2, 2);
    } else {
      *--q = (char)('0' + q6);
    }
  } else {
    uint32_t q8 = u / 100000000;
    q -= 8;
    memcpy(q, lj_strfmt_digits2 + (q6 - q8*100)*2, 2);
    memcpy(q + 2, lj_strfmt_digits2 + (q4 - q6*100)*2, 2);
    memcpy(q + 4, lj_strfmt_digits2 + (q2 - q4*100)*2, 2);
    memcpy(q + 6, lj_strfmt_digits2 + (u - q2*100)*2, 2);
    if (q8 >= 10) {
      q -= 2;
      memcpy(q, lj_strfmt_digits2 + q8*2, 2);
    } else {
      *--q = (char)('0' + q8);
    }
  }
  return q;
}

/* Write decimal u != 0 in reverse. Small values use the compact pair loop;
** large values are split into independent digit-pair groups.
*/
static LJ_AINLINE char *strfmt_wdec32rev(char *q, uint32_t u)
{
  if (LJ_UNLIKELY(u >= 1000000u))
    return strfmt_wdec32revbig(q, u);
  while (u >= 100) {
    uint32_t v = u / 100;
    uint32_t r = u - v * 100;
    q -= 2;
    memcpy(q, lj_strfmt_digits2 + r*2, 2);
    u = v;
  }
  if (u >= 10) {
    q -= 2;
    memcpy(q, lj_strfmt_digits2 + u*2, 2);
  } else {
    *--q = (char)('0' + u);
  }
  return q;
}

static LJ_AINLINE char *strfmt_wdec64rev(char *q, uint64_t u)
{
  while (u >= 100000000ull) {
    uint64_t v = u / 100000000ull;
    uint32_t r = (uint32_t)(u - v * 100000000ull);
    q = strfmt_wdec8zrev(q, r);
    u = v;
  }
  return strfmt_wdec32rev(q, (uint32_t)u);
}

/* Two hex digits for each byte value, lowercase then uppercase. Emitting a
** byte at a time from this table replaces two nibble lookups and shifts per
** byte with one 16-bit copy into the output buffer.
*/
static const char strfmt_hex2[1024] =
  "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"
  "202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f"
  "404142434445464748494a4b4c4d4e4f505152535455565758595a5b5c5d5e5f"
  "606162636465666768696a6b6c6d6e6f707172737475767778797a7b7c7d7e7f"
  "808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f"
  "a0a1a2a3a4a5a6a7a8a9aaabacadaeafb0b1b2b3b4b5b6b7b8b9babbbcbdbebf"
  "c0c1c2c3c4c5c6c7c8c9cacbcccdcecfd0d1d2d3d4d5d6d7d8d9dadbdcdddedf"
  "e0e1e2e3e4e5e6e7e8e9eaebecedeeeff0f1f2f3f4f5f6f7f8f9fafbfcfdfeff"
  "000102030405060708090A0B0C0D0E0F101112131415161718191A1B1C1D1E1F"
  "202122232425262728292A2B2C2D2E2F303132333435363738393A3B3C3D3E3F"
  "404142434445464748494A4B4C4D4E4F505152535455565758595A5B5C5D5E5F"
  "606162636465666768696A6B6C6D6E6F707172737475767778797A7B7C7D7E7F"
  "808182838485868788898A8B8C8D8E8F909192939495969798999A9B9C9D9E9F"
  "A0A1A2A3A4A5A6A7A8A9AAABACADAEAFB0B1B2B3B4B5B6B7B8B9BABBBCBDBEBF"
  "C0C1C2C3C4C5C6C7C8C9CACBCCCDCECFD0D1D2D3D4D5D6D7D8D9DADBDCDDDEDF"
  "E0E1E2E3E4E5E6E7E8E9EAEBECEDEEEFF0F1F2F3F4F5F6F7F8F9FAFBFCFDFEFF";

static LJ_AINLINE uint32_t strfmt_hexlen(uint64_t k)
{
  return k == 0 ? 1 :
    (k >> 32) ? ((lj_fls((uint32_t)(k >> 32)) >> 2) + 9) :
		((lj_fls((uint32_t)k) >> 2) + 1);
}

/* Return the number of hex digits of a 64 bit value (at least one). */
int32_t lj_strfmt_hex_len(uint64_t k)
{
  return (int32_t)strfmt_hexlen(k);
}

/* Write n = strfmt_hexlen(k) hex digits ending at p, returning their start. */
static LJ_AINLINE char *strfmt_whexrev(char *p, uint64_t k, const char *h2)
{
  while (k >= 0x100) {
    uint32_t b = (uint32_t)k & 0xff;
    p -= 2;
    memcpy(p, h2 + (b << 1), 2);
    k >>= 8;
  }
  if (k >= 16) {
    p -= 2;
    memcpy(p, h2 + ((uint32_t)k << 1), 2);
  } else {
    *--p = h2[(k << 1) + 1];
  }
  return p;
}

/* Add formatted signed/unsigned integer to buffer. */
SBuf *lj_strfmt_putfxint(SBuf *sb, SFormat sf, uint64_t k)
{
  char buf[STRFMT_MAXBUF_XINT], *q = buf + sizeof(buf), *w;
#ifdef LUA_USE_ASSERT
  char *ws;
#endif
  MSize prefix = 0, len, prec, pprec, width, need;

  /* Plain %x/%X: emit the nibbles straight into the buffer. */
  if ((sf & ~(SFormat)STRFMT_F_UPPER) == STRFMT_X) {
    const char *h2 = strfmt_hex2 + ((sf & STRFMT_F_UPPER) ? 512 : 0);
    uint32_t n = strfmt_hexlen(k);
    char *p = strfmt_whexrev(lj_buf_more(sb, n) + n, k, h2);
    sb->w = p + n;
    return sb;
  }

  /* Precision-padded %x/%X (e.g. bit.tohex or %.8x): emit the zero fill and
  ** nibbles directly from the byte-pair table instead of running the general
  ** precision/prefix machinery and copying from a temporary buffer.
  */
  if ((sf & ~(SFormat)(STRFMT_F_UPPER|(255u << STRFMT_SH_PREC))) ==
      STRFMT_X && ((sf >> STRFMT_SH_PREC) & 255u) != 0) {
    const char *h2 = strfmt_hex2 + ((sf & STRFMT_F_UPPER) ? 512 : 0);
    uint32_t prec = STRFMT_PREC(sf);
    uint32_t n = (k == 0 && prec == 0) ? 0 : strfmt_hexlen(k);
    uint32_t total = n < prec ? prec : n;
    char *w = lj_buf_more(sb, total);
    if (total > n)
      strfmt_fill(w, '0', total - n);
    if (n)
      strfmt_whexrev(w + total, k, h2);
    sb->w = w + total;
    return sb;
  }

  /* Decimal with only width/zero-padding flags (e.g. %08d): skip the full
  ** flag/prefix/precision machinery but keep sign and padding order exact.
  */
  if ((sf & ~(SFormat)(STRFMT_F_ZERO | (255u << STRFMT_SH_WIDTH))) ==
      STRFMT_INT) {
    MSize neg = 0;
    if ((int64_t)k < 0) {
      k = ~k+1u;
      neg = 1;
    }
    if (LJ_LIKELY((k >> 32) == 0))
      q = strfmt_wdec32rev(q, (uint32_t)k);
    else
      q = strfmt_wdec64rev(q, k);
    len = (MSize)(buf + sizeof(buf) - q);
    width = STRFMT_WIDTH(sf);
    need = width > len+neg ? width : len+neg;
    w = lj_buf_more(sb, need);
    if (width > len+neg && !(sf & STRFMT_F_ZERO)) {
      w = strfmt_fill(w, ' ', width - len - neg);
      width = len+neg;
    }
    if (neg) *w++ = '-';
    if (width > len+neg)
      w = strfmt_fill(w, '0', width - len - neg);
    w = strfmt_copy(w, q, len);
    sb->w = w;
    return sb;
  }

  /* %x/%X with width/zero/left/alternate flags and default precision: emit
  ** the nibbles directly into the buffer, with padding around the optional
  ** 0x prefix. Precision and plus/space flags still take the general path.
  */
  if ((sf & ~(SFormat)(STRFMT_F_UPPER|STRFMT_F_LEFT|STRFMT_F_ZERO|
		       STRFMT_F_ALT|(255u << STRFMT_SH_WIDTH))) == STRFMT_X &&
      (sf & (255u << STRFMT_SH_PREC)) == 0) {
    const char *h2 = strfmt_hex2 + ((sf & STRFMT_F_UPPER) ? 512 : 0);
    uint32_t n = strfmt_hexlen(k);
    uint32_t alt = ((sf & STRFMT_F_ALT) && k != 0) ? 2 : 0;
    uint32_t pprec = n + alt;
    width = STRFMT_WIDTH(sf);
    need = width > pprec ? width : pprec;
    w = lj_buf_more(sb, need);
    if ((sf & STRFMT_F_LEFT)) {
      char *p = w;
      if (alt) {
	*p++ = '0';
	*p++ = (sf & STRFMT_F_UPPER) ? 'X' : 'x';
      }
      p = strfmt_whexrev(p + n, k, h2);
      if (width > pprec)
	strfmt_fill(w + pprec, ' ', width - pprec);
      sb->w = w + need;
      return sb;
    } else {
      uint32_t lead = width > pprec ? width - pprec : 0;
      char *p = w;
      if (!(sf & STRFMT_F_ZERO) && lead)
	p = strfmt_fill(p, ' ', lead);
      if (alt) {
	*p++ = '0';
	*p++ = (sf & STRFMT_F_UPPER) ? 'X' : 'x';
      }
      if ((sf & STRFMT_F_ZERO) && lead)
	p = strfmt_fill(p, '0', lead);
      p = strfmt_whexrev(p + n, k, h2);
      sb->w = w + need;
      return sb;
    }
  }

  /* Figure out signed prefixes. */
  if (STRFMT_TYPE(sf) == STRFMT_INT) {
    if ((int64_t)k < 0) {
      k = ~k+1u;
      prefix = 256 + '-';
    } else if ((sf & STRFMT_F_PLUS)) {
      prefix = 256 + '+';
    } else if ((sf & STRFMT_F_SPACE)) {
      prefix = 256 + ' ';
    }
  }

  /* Convert number and store to fixed-size buffer in reverse order. */
  prec = STRFMT_PREC(sf);
  if ((int32_t)prec >= 0) sf &= ~STRFMT_F_ZERO;
  if (k == 0) {  /* Special-case zero argument. */
    if (prec != 0 ||
	(sf & (STRFMT_T_OCT|STRFMT_F_ALT)) == (STRFMT_T_OCT|STRFMT_F_ALT))
      *--q = '0';
  } else if (!(sf & (STRFMT_T_HEX|STRFMT_T_OCT))) {  /* Decimal. */
    if (LJ_LIKELY((k >> 32) == 0))
      q = strfmt_wdec32rev(q, (uint32_t)k);
    else
      q = strfmt_wdec64rev(q, k);
  } else if ((sf & STRFMT_T_HEX)) {  /* Hex. */
    const char *hexdig = (sf & STRFMT_F_UPPER) ? "0123456789ABCDEF" :
						 "0123456789abcdef";
    while (k >= 0x100) {
      uint32_t b = (uint32_t)k & 0xff;
      q -= 2;
      q[0] = hexdig[b >> 4];
      q[1] = hexdig[b & 15];
      k >>= 8;
    }
    if (k >= 16) {
      q -= 2;
      q[0] = hexdig[k >> 4];
      q[1] = hexdig[k & 15];
    } else {
      *--q = hexdig[k];
    }
    if ((sf & STRFMT_F_ALT)) prefix = 512 + ((sf & STRFMT_F_UPPER) ? 'X' : 'x');
  } else {  /* Octal. */
    do { *--q = (char)('0' + (uint32_t)(k & 7)); k >>= 3; } while (k);
    if ((sf & STRFMT_F_ALT)) *--q = '0';
  }

  /* Calculate sizes. */
  len = (MSize)(buf + sizeof(buf) - q);
  if ((int32_t)len >= (int32_t)prec) prec = len;
  width = STRFMT_WIDTH(sf);
  pprec = prec + (prefix >> 8);
  need = width > pprec ? width : pprec;
  w = lj_buf_more(sb, need);
#ifdef LUA_USE_ASSERT
  ws = w;
#endif

  /* Format number with leading/trailing whitespace and zeros. */
  if ((sf & (STRFMT_F_LEFT|STRFMT_F_ZERO)) == 0 && width > pprec)
    w = strfmt_fill(w, ' ', width - pprec);
  if (prefix) {
    if ((char)prefix >= 'X') *w++ = '0';
    *w++ = (char)prefix;
  }
  if ((sf & (STRFMT_F_LEFT|STRFMT_F_ZERO)) == STRFMT_F_ZERO &&
      width > pprec)
    w = strfmt_fill(w, '0', width - pprec);
  if (prec > len)
    w = strfmt_fill(w, '0', prec - len);
  w = strfmt_copy(w, q, len);  /* Add number itself. */
  if ((sf & STRFMT_F_LEFT) && width > pprec)
    w = strfmt_fill(w, ' ', width - pprec);

  lj_assertX(need == (MSize)(w - ws), "miscalculated format size");
  sb->w = w;
  return sb;
}

/* Add number formatted as signed integer to buffer. */
SBuf *lj_strfmt_putfnum_int(SBuf *sb, SFormat sf, lua_Number n)
{
  int64_t k = lj_num2i64(n);
  if (checki32(k) && sf == STRFMT_INT)
    return lj_strfmt_putint(sb, (int32_t)k);  /* Shortcut for plain %d. */
  else
    return lj_strfmt_putfxint(sb, sf, (uint64_t)k);
}

/* Add number formatted as unsigned integer to buffer. */
SBuf *lj_strfmt_putfnum_uint(SBuf *sb, SFormat sf, lua_Number n)
{
  return lj_strfmt_putfxint(sb, sf, lj_num2u64(n));
}

/* Emit a short literal run without a libc-sized call on the common path. */
static LJ_AINLINE void strfmt_putlit(SBuf *sb, const char *s, MSize len)
{
  if (LJ_LIKELY(len <= 16 && len <= (MSize)(sb->e - sb->w))) {
    sb->w = strfmt_copy(sb->w, s, len);
  } else {
    lj_buf_putmem(sb, s, len);
  }
}

/* Format stack arguments to buffer. */
int lj_strfmt_putarg(lua_State *L, SBuf *sb, int arg, int retry)
{
  int narg = (int)(L->top - L->base);
  GCstr *fmt = lj_lib_checkstr(L, arg);
  FormatState fs;
  SFormat sf;
  lj_strfmt_init(&fs, strdata(fmt), fmt->len);
  while ((sf = lj_strfmt_parse(&fs)) != STRFMT_EOF) {
    if (sf == STRFMT_LIT) {
      strfmt_putlit(sb, fs.str, fs.len);
    } else if (sf == STRFMT_ERR) {
      lj_err_callerv(L, LJ_ERR_STRFMT,
		     strdata(lj_str_new(L, fs.str, fs.len)));
    } else {
      TValue *o = &L->base[arg++];
      if (arg > narg)
	lj_err_arg(L, arg, LJ_ERR_NOVAL);
      switch (STRFMT_TYPE(sf)) {
      case STRFMT_INT:
	if (tvisint(o)) {
	  int32_t k = intV(o);
	  if (sf == STRFMT_INT)
	    lj_strfmt_putint(sb, k);  /* Shortcut for plain %d. */
	  else
	    lj_strfmt_putfxint(sb, sf, k);
	  break;
	}
#if LJ_HASFFI
	if (tviscdata(o)) {
	  GCcdata *cd = cdataV(o);
	  if (cd->ctypeid == CTID_INT64 || cd->ctypeid == CTID_UINT64) {
	    lj_strfmt_putfxint(sb, sf, *(uint64_t *)cdataptr(cd));
	    break;
	  }
	}
#endif
	lj_strfmt_putfnum_int(sb, sf, lj_lib_checknum(L, arg));
	break;
      case STRFMT_UINT:
	if (tvisint(o)) {
	  lj_strfmt_putfxint(sb, sf, intV(o));
	  break;
	}
#if LJ_HASFFI
	if (tviscdata(o)) {
	  GCcdata *cd = cdataV(o);
	  if (cd->ctypeid == CTID_INT64 || cd->ctypeid == CTID_UINT64) {
	    lj_strfmt_putfxint(sb, sf, *(uint64_t *)cdataptr(cd));
	    break;
	  }
	}
#endif
	lj_strfmt_putfnum_uint(sb, sf, lj_lib_checknum(L, arg));
	break;
      case STRFMT_NUM:
	lj_strfmt_putfnum(sb, sf, lj_lib_checknum(L, arg));
	break;
      case STRFMT_STR: {
	MSize len;
	const char *s;
	cTValue *mo;
	if (LJ_UNLIKELY(!tvisstr(o) && !tvisbuf(o)) && retry >= 0 &&
	    !tvisnil(mo = lj_meta_lookup(L, o, MM_tostring))) {
	  /* Call __tostring metamethod once. */
	  copyTV(L, L->top++, mo);
	  copyTV(L, L->top++, o);
	  lua_call(L, 1, 1);
	  setsbufXL_(sb, L);  /* May now point to unrelated or dead L. */
	  o = &L->base[arg-1];  /* Stack may have been reallocated. */
	  copyTV(L, o, --L->top);  /* Replace inline for retry. */
	  if (retry < 2) {  /* Global buffer may have been overwritten. */
	    retry = 1;
	    break;
	  }
	}
	if (LJ_LIKELY(tvisstr(o))) {
	  len = strV(o)->len;
	  s = strVdata(o);
#if LJ_HASBUFFER
	} else if (tvisbuf(o)) {
	  SBufExt *sbx = bufV(o);
	  if (sbx == (SBufExt *)sb) lj_err_arg(L, arg+1, LJ_ERR_BUFFER_SELF);
	  len = sbufxlen(sbx);
	  s = sbx->r;
#endif
	} else {
	  GCstr *str = lj_strfmt_obj(L, o);
	  len = str->len;
	  s = strdata(str);
	}
	if (LJ_LIKELY(sf == STRFMT_S)) {  /* No formatting. */
	  if (LJ_LIKELY(len <= 16 && len <= (MSize)(sb->e - sb->w)))
	    sb->w = strfmt_copy(sb->w, s, len);
	  else
	    lj_buf_putmem(sb, s, len);
	} else if ((sf & STRFMT_T_QUOTED)) {
	  strfmt_putquotedlen(sb, s, len);  /* No formatting. */
	} else {
	  strfmt_putfstrlen(sb, sf, s, len);
	}
	break;
	}
      case STRFMT_CHAR:
	lj_strfmt_putfchar(sb, sf, lj_lib_checkint(L, arg));
	break;
      case STRFMT_PTR:  /* No formatting. */
	lj_strfmt_putptr(sb, lj_obj_ptr(G(L), o));
	break;
      default:
	lj_assertL(0, "bad string format type");
	break;
      }
    }
  }
  return retry;
}

/* -- Conversions to strings ---------------------------------------------- */

/* Return the decimal length of an integer, including a leading sign. */
int32_t LJ_FASTCALL lj_strfmt_int_len(int32_t k)
{
  uint32_t u = (uint32_t)k;
  int32_t len = 1;
  if (k < 0) { u = ~u + 1u; len = 2; }
  if (u < 10000) {
    if (u < 100) len += (u >= 10);
    else len += 2 + (u >= 1000);
  } else if (u < 100000000) {
    if (u < 1000000) len += 4 + (u >= 100000);
    else len += 6 + (u >= 10000000);
  } else {
    len += 8 + (u >= 1000000000);
  }
  return len;
}

/* Convert integer to string. */
GCstr * LJ_FASTCALL lj_strfmt_int(lua_State *L, int32_t k)
{
  char buf[STRFMT_MAXBUF_INT];
  MSize len = (MSize)(lj_strfmt_wint(buf, k) - buf);
  return lj_str_new(L, buf, len);
}

/* Convert integer or number to string. */
GCstr * LJ_FASTCALL lj_strfmt_number(lua_State *L, cTValue *o)
{
  return tvisint(o) ? lj_strfmt_int(L, intV(o)) : lj_strfmt_num(L, o);
}

#if LJ_HASJIT
/* Convert char value to string. */
GCstr * LJ_FASTCALL lj_strfmt_char(lua_State *L, int c)
{
  char buf[1];
  buf[0] = c;
  return lj_str_new(L, buf, 1);
}

GCstr * LJ_FASTCALL lj_strfmt_chars2(lua_State *L, int32_t c0, int32_t c1)
{
  char buf[2];
  buf[0] = (char)c0;
  buf[1] = (char)c1;
  return lj_str_new(L, buf, 2);
}

GCstr * LJ_FASTCALL lj_strfmt_chars3(lua_State *L, int32_t c0, int32_t c1,
				     int32_t c2)
{
  char buf[3];
  buf[0] = (char)c0;
  buf[1] = (char)c1;
  buf[2] = (char)c2;
  return lj_str_new(L, buf, 3);
}

GCstr * LJ_FASTCALL lj_strfmt_chars4(lua_State *L, int32_t c0, int32_t c1,
				     int32_t c2, int32_t c3)
{
  char buf[4];
  buf[0] = (char)c0;
  buf[1] = (char)c1;
  buf[2] = (char)c2;
  buf[3] = (char)c3;
  return lj_str_new(L, buf, 4);
}

/* Copy a short string payload (<= 64 bytes) into a fixed stack buffer. */
static LJ_AINLINE char *strfmt_copy_cat(char *d, const char *s, MSize len)
{
  if (LJ_LIKELY(len >= 8)) {
    MSize i = 0;
    while (i + 8 < len) {
      memcpy(d+i, s+i, 8);
      i += 8;
    }
    memcpy(d+len-8, s+len-8, 8);
  } else if (len >= 4) {
    memcpy(d, s, 4);
    memcpy(d+len-4, s+len-4, 4);
  } else if (len >= 2) {
    memcpy(d, s, 2);
    memcpy(d+len-2, s+len-2, 2);
  } else if (len == 1) {
    *d = *s;
  }
  return d + len;
}

/* Concatenate a constant short string prefix with an integer in one helper
** call, avoiding the temporary char string and buffer put chain. */
GCstr * LJ_FASTCALL lj_strfmt_cat_str_int(lua_State *L, GCstr *s, int32_t k)
{
  MSize len = s->len;
  if (LJ_LIKELY(len <= 64)) {
    char buf[80];
    char *p = strfmt_copy_cat(buf, strdata(s), len);
    p = lj_strfmt_wint_core(p, k);
    return lj_str_new(L, buf, (MSize)(p - buf));
  } else {
    SBuf *sb = lj_buf_tmp_(L);
    sb = lj_buf_putstr(sb, s);
    sb = lj_strfmt_putint(sb, k);
    return lj_buf_tostr(sb);
  }
}

/* Concatenate an integer with a constant short string suffix. */
GCstr * LJ_FASTCALL lj_strfmt_cat_int_str(lua_State *L, int32_t k, GCstr *s)
{
  MSize len = s->len;
  if (LJ_LIKELY(len <= 64)) {
    char buf[80];
    char *p = lj_strfmt_wint_core(buf, k);
    p = strfmt_copy_cat(p, strdata(s), len);
    return lj_str_new(L, buf, (MSize)(p - buf));
  } else {
    SBuf *sb = lj_buf_tmp_(L);
    sb = lj_strfmt_putint(sb, k);
    sb = lj_buf_putstr(sb, s);
    return lj_buf_tostr(sb);
  }
}
#endif

/* Raw conversion of object to string. */
GCstr * LJ_FASTCALL lj_strfmt_obj(lua_State *L, cTValue *o)
{
  if (tvisstr(o)) {
    return strV(o);
  } else if (tvisnumber(o)) {
    return lj_strfmt_number(L, o);
  } else if (tvisnil(o)) {
    return lj_str_newlit(L, "nil");
  } else if (tvisfalse(o)) {
    return lj_str_newlit(L, "false");
  } else if (tvistrue(o)) {
    return lj_str_newlit(L, "true");
  } else {
    char buf[8+2+2+16], *p = buf;
    p = lj_buf_wmem(p, lj_typename(o), (MSize)strlen(lj_typename(o)));
    *p++ = ':'; *p++ = ' ';
    if (tvisfunc(o) && isffunc(funcV(o))) {
      p = lj_buf_wmem(p, "builtin#", 8);
      p = lj_strfmt_wint(p, funcV(o)->c.ffid);
    } else {
      p = lj_strfmt_wptr(p, lj_obj_ptr(G(L), o));
    }
    return lj_str_new(L, buf, (size_t)(p - buf));
  }
}

/* -- Internal string formatting ------------------------------------------ */

/*
** These functions are only used for lua_pushfstring(), lua_pushvfstring()
** and for internal string formatting (e.g. error messages). Caveat: unlike
** string.format(), only a limited subset of formats and flags are supported!
**
** LuaJIT has support for a couple more formats than Lua 5.1/5.2:
** - %d %u %o %x with full formatting, 32 bit integers only.
** - %f and other FP formats are really %.14g.
** - %s %c %p without formatting.
*/

/* Push formatted message as a string object to Lua stack. va_list variant. */
const char *lj_strfmt_pushvf(lua_State *L, const char *fmt, va_list argp)
{
  SBuf *sb = lj_buf_tmp_(L);
  FormatState fs;
  SFormat sf;
  GCstr *str;
  lj_strfmt_init(&fs, fmt, (MSize)strlen(fmt));
  while ((sf = lj_strfmt_parse(&fs)) != STRFMT_EOF) {
    switch (STRFMT_TYPE(sf)) {
    case STRFMT_LIT:
      lj_buf_putmem(sb, fs.str, fs.len);
      break;
    case STRFMT_INT:
      lj_strfmt_putfxint(sb, sf, va_arg(argp, int32_t));
      break;
    case STRFMT_UINT:
      lj_strfmt_putfxint(sb, sf, va_arg(argp, uint32_t));
      break;
    case STRFMT_NUM:
      lj_strfmt_putfnum(sb, STRFMT_G14, va_arg(argp, lua_Number));
      break;
    case STRFMT_STR: {
      const char *s = va_arg(argp, char *);
      if (s == NULL) s = "(null)";
      lj_buf_putmem(sb, s, (MSize)strlen(s));
      break;
      }
    case STRFMT_CHAR:
      lj_buf_putb(sb, va_arg(argp, int));
      break;
    case STRFMT_PTR:
      lj_strfmt_putptr(sb, va_arg(argp, void *));
      break;
    case STRFMT_ERR:
    default:
      lj_buf_putb(sb, '?');
      lj_assertL(0, "bad string format near offset %d", fs.len);
      break;
    }
  }
  str = lj_buf_str(L, sb);
  setstrV(L, L->top, str);
  incr_top(L);
  return strdata(str);
}

/* Push formatted message as a string object to Lua stack. Vararg variant. */
const char *lj_strfmt_pushf(lua_State *L, const char *fmt, ...)
{
  const char *msg;
  va_list argp;
  va_start(argp, fmt);
  msg = lj_strfmt_pushvf(L, fmt, argp);
  va_end(argp);
  return msg;
}

