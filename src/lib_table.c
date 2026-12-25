/*
** Table library.
** Copyright (C) 2005-2026 Mike Pall. See Copyright Notice in luajit.h
**
** Major portions taken verbatim or adapted from the Lua interpreter.
** Copyright (C) 1994-2008 Lua.org, PUC-Rio. See Copyright Notice in lua.h
*/

#define lib_table_c
#define LUA_LIB

#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

#include "lj_obj.h"
#include "lj_gc.h"
#include "lj_err.h"
#include "lj_buf.h"
#include "lj_tab.h"
#include "lj_meta.h"
#include "lj_str.h"
#include "lj_vm.h"
#include "lj_ff.h"
#include "lj_lib.h"

/* ------------------------------------------------------------------------ */

#define LJLIB_MODULE_table

LJLIB_LUA(table_foreachi) /*
  function(t, f)
    CHECK_tab(t)
    CHECK_func(f)
    for i=1,#t do
      local r = f(i, t[i])
      if r ~= nil then return r end
    end
  end
*/

LJLIB_LUA(table_foreach) /*
  function(t, f)
    CHECK_tab(t)
    CHECK_func(f)
    for k, v in PAIRS(t) do
      local r = f(k, v)
      if r ~= nil then return r end
    end
  end
*/

LJLIB_LUA(table_getn) /*
  function(t)
    CHECK_tab(t)
    return #t
  end
*/

LJLIB_CF(table_maxn)
{
  GCtab *t = lj_lib_checktab(L, 1);
  TValue *array = tvref(t->array);
  Node *node;
  lua_Number m = 0;
  ptrdiff_t i;
  for (i = (ptrdiff_t)t->asize - 1; i >= 0; i--)
    if (!tvisnil(&array[i])) {
      m = (lua_Number)(int32_t)i;
      break;
    }
  node = noderef(t->node);
  for (i = (ptrdiff_t)t->hmask; i >= 0; i--)
    if (!tvisnil(&node[i].val) && tvisnumber(&node[i].key)) {
      lua_Number n = numberVnum(&node[i].key);
      if (n > m) m = n;
    }
  setnumV(L->top-1, m);
  return 1;
}

LJLIB_CF(table_insert)		LJLIB_REC(.)
{
  GCtab *t = lj_lib_checktab(L, 1);
  int32_t n, i = (int32_t)lj_tab_len(t) + 1;
  int nargs = (int)((char *)L->top - (char *)L->base);
  if (nargs != 2*sizeof(TValue)) {
    if (nargs != 3*sizeof(TValue))
      lj_err_caller(L, LJ_ERR_TABINS);
    n = lj_lib_checkint(L, 2);
    /* NOBARRIER: This just moves existing elements around. */
    if (LJ_LIKELY(n >= 1 && n < i && (MSize)i < t->asize)) {
      /* Destination range fits the array part: shift the tail in bulk. */
      TValue *array = tvref(t->array);
      memmove(&array[n+1], &array[n], (size_t)(i - n) * sizeof(TValue));
    } else {
      for (; i > n; i--) {
	/* The set may invalidate the get pointer, so need to do it first! */
	TValue *dst = lj_tab_setint(L, t, i);
	cTValue *src = lj_tab_getint(t, i-1);
	if (src) {
	  copyTV(L, dst, src);
	} else {
	  setnilV(dst);
	}
      }
    }
    i = n;
  }
  {
    TValue *dst = lj_tab_setint(L, t, i);
    copyTV(L, dst, L->top-1);  /* Set new value. */
    lj_gc_barriert(L, t, dst);
  }
  return 0;
}

LJLIB_LUA(table_remove) /*
  function(t, pos)
    CHECK_tab(t)
    local len = #t
    if pos == nil then
      if len ~= 0 then
	local old = t[len]
	t[len] = nil
	return old
      end
    else
      CHECK_int(pos)
      if pos >= 1 and pos <= len then
	local old = t[pos]
	for i=pos+1,len do
	  t[i-1] = t[i]
	end
	t[len] = nil
	return old
      end
    end
  end
*/

LJLIB_LUA(table_move) /*
  function(a1, f, e, t, a2)
    CHECK_tab(a1)
    CHECK_int(f)
    CHECK_int(e)
    CHECK_int(t)
    if a2 == nil then a2 = a1 end
    CHECK_tab(a2)
    if e >= f then
      local d = t - f
      if t > e or t <= f or a2 ~= a1 then
	for i=f,e do a2[i+d] = a1[i] end
      else
	for i=e,f,-1 do a2[i+d] = a1[i] end
      end
    end
    return a2
  end
*/

LJLIB_CF(table_concat)		LJLIB_REC(.)
{
  GCtab *t = lj_lib_checktab(L, 1);
  GCstr *sep = lj_lib_optstr(L, 2);
  int32_t i = lj_lib_optint(L, 3, 1);
  int32_t e = (L->base+3 < L->top && !tvisnil(L->base+3)) ?
	      lj_lib_checkint(L, 4) : (int32_t)lj_tab_len(t);
  SBuf *sb = lj_buf_tmp_(L);
  SBuf *sbx = lj_buf_puttab(sb, t, sep, i, e);
  if (LJ_UNLIKELY(!sbx)) {  /* Error: bad element type. */
    int32_t idx = (int32_t)(intptr_t)sb->w;
    cTValue *o = lj_tab_getint(t, idx);
    lj_err_callerv(L, LJ_ERR_TABCAT,
		   lj_obj_itypename[o ? itypemap(o) : ~LJ_TNIL], idx);
  }
  setstrV(L, L->top-1, lj_buf_str(L, sbx));
  lj_gc_check(L);
  return 1;
}

/* ------------------------------------------------------------------------ */

/* Scratch roots live at base[2..4]; L->top stays at base+5 so the GC keeps
** them alive across comparator calls. A comparator call frame occupies
** base[5..8] (base[5] is the optional FR2 nil slot, base[5] or [6] is the
** function, and base[7..8] are the two arguments).
*/
#define SORT_TOP	5
#define SORT_S0		(L->base+2)
#define SORT_S1		(L->base+3)
#define SORT_S2		(L->base+4)

static LJ_AINLINE void sort_get(lua_State *L, GCtab *t, TValue *array,
				int32_t i, TValue *dst)
{
  if (LJ_LIKELY(inarray(t, i))) {
    copyTV(L, dst, &array[i]);
  } else {
    cTValue *v = lj_tab_getinth(t, i);
    if (v) {
      copyTV(L, dst, v);
    } else {
      setnilV(dst);
    }
  }
}

/* Store one element and apply the table write barrier once per swap. */
static LJ_AINLINE void sort_barrier(lua_State *L, GCtab *t, cTValue *v)
{
  if (LJ_UNLIKELY(isblack(obj2gco(t)) && tviswhite(v)))
    lj_gc_barrierback(G(L), t);
}

static LJ_AINLINE void sort_set(lua_State *L, GCtab *t, TValue *array,
				int32_t i, cTValue *src)
{
  if (LJ_LIKELY(inarray(t, i))) {
    TValue *dst = &array[i];
    copyTV(L, dst, src);
    sort_barrier(L, t, dst);
  } else {
    TValue *dst = lj_tab_setinth(L, t, i);
    copyTV(L, dst, src);
    lj_gc_barriert(L, t, dst);
  }
}

static LJ_AINLINE void sort_swap(lua_State *L, GCtab *t, TValue *array,
				 int32_t i, int32_t j,
				 cTValue *vi, cTValue *vj)
{
  if (LJ_LIKELY(inarray(t, i) && inarray(t, j))) {
    TValue *di = &array[i];
    TValue *dj = &array[j];
    *di = *vj;
    *dj = *vi;
    if (LJ_UNLIKELY(isblack(obj2gco(t)) &&
		    (tviswhite(di) || tviswhite(dj))))
      lj_gc_barrierback(G(L), t);
  } else {
    sort_set(L, t, array, i, vj);
    sort_set(L, t, array, j, vi);
  }
}

/* Dense-array helper for string swaps: both slots hold strings, so only a
** black table receiving a white value needs the backward barrier.
*/
static LJ_AINLINE void sort_barrier2(lua_State *L, GCtab *t,
				     cTValue *a, cTValue *b)
{
  if (LJ_UNLIKELY(isblack(obj2gco(t)) &&
		  (tviswhite(a) || tviswhite(b))))
    lj_gc_barrierback(G(L), t);
}

/* Dense all-string sort. sort_classify() has proven every slot 1..n lives in
** the array part and holds a string. Direct swaps and a cached GCstr pointer
** pivot avoid the scratch-TValue copies and repeated type dispatch.
*/
static void auxsort_str_dense(lua_State *L, GCtab *t, int32_t l, int32_t u)
{
  TValue *array = tvref(t->array);
  while (l < u) {
    int32_t i, j;
    TValue tmp;
    if (lj_str_cmp(strV(&array[u]), strV(&array[l])) < 0) {
      tmp = array[l]; array[l] = array[u]; array[u] = tmp;
      sort_barrier2(L, t, &array[l], &array[u]);
    }
    if (u-l == 1) break;
    i = (l+u)/2;
    if (lj_str_cmp(strV(&array[i]), strV(&array[l])) < 0) {
      tmp = array[l]; array[l] = array[i]; array[i] = tmp;
      sort_barrier2(L, t, &array[l], &array[i]);
    } else if (lj_str_cmp(strV(&array[u]), strV(&array[i])) < 0) {
      tmp = array[i]; array[i] = array[u]; array[u] = tmp;
      sort_barrier2(L, t, &array[i], &array[u]);
    }
    if (u-l == 2) break;
    {
      TValue pivot = array[i];
      GCstr *pstr = strV(&pivot);
      array[i] = array[u-1];
      array[u-1] = pivot;
      sort_barrier2(L, t, &array[i], &array[u-1]);
      i = l; j = u-1;
      for (;;) {
        while (lj_str_cmp(strV(&array[++i]), pstr) < 0) {
          if (i >= u) lj_err_caller(L, LJ_ERR_TABSORT);
        }
        while (lj_str_cmp(pstr, strV(&array[--j])) < 0) {
          if (j <= l) lj_err_caller(L, LJ_ERR_TABSORT);
        }
        if (j < i) break;
        tmp = array[i]; array[i] = array[j]; array[j] = tmp;
        sort_barrier2(L, t, &array[i], &array[j]);
      }
      array[u-1] = array[i];
      array[i] = pivot;
      sort_barrier2(L, t, &array[u-1], &array[i]);
    }
    if (i-l < u-i) {
      j = l; i = i-1; l = i+2;
    } else {
      j = i+1; i = u; u = j-2;
    }
    auxsort_str_dense(L, t, j, i);
  }
}

/* Dense all-number sort (mixed int/double values). Direct slot swaps and a
** value pivot avoid copying every scanned element into a scratch TValue.
** Numbers cannot be white GC objects, so no write barrier is needed.
*/
static LJ_AINLINE int sort_comp_num_slot(cTValue *a, cTValue *b)
{
  if (tvisint(a) && tvisint(b)) return intV(a) < intV(b);
  return numberVnum(a) < numberVnum(b);
}

/* Dense all-double sort (non-NaN). sort_classify() proved every slot 1..n is
** in the array part and holds a double, clearing SORT_INTNUM and keeping
** SORT_DBLNUM (a NaN clears it so the mixed path keeps its error layout).
** Direct .n compare/swap and a local double pivot avoid TValue copies and
** per-comparison int tag tests; small partitions finish with insertion sort.
** Numbers cannot be white GC objects, so no write barrier is needed.
*/
static void auxsort_dbl_dense(lua_State *L, TValue *array, int32_t l, int32_t u)
{
  while (l < u) {
    int32_t i, j;
    double tmp;
    if (u-l < 64) {
      /* Small partitions finish with insertion sort. */
      for (i = l+1; i <= u; i++) {
        tmp = array[i].n;
        for (j = i; j > l && tmp < array[j-1].n; j--)
          array[j].n = array[j-1].n;
        array[j].n = tmp;
      }
      return;
    }
    if (array[u].n < array[l].n) {
      tmp = array[l].n; array[l].n = array[u].n; array[u].n = tmp;
    }
    if (u-l == 1) break;
    i = (l+u)/2;
    if (array[i].n < array[l].n) {
      tmp = array[l].n; array[l].n = array[i].n; array[i].n = tmp;
    } else if (array[u].n < array[i].n) {
      tmp = array[i].n; array[i].n = array[u].n; array[u].n = tmp;
    }
    if (u-l == 2) break;
    {
      double pivot = array[i].n;
      array[i].n = array[u-1].n;
      array[u-1].n = pivot;
      i = l; j = u-1;
      for (;;) {
        while (array[++i].n < pivot) {
          if (i >= u) lj_err_caller(L, LJ_ERR_TABSORT);
        }
        while (pivot < array[--j].n) {
          if (j <= l) lj_err_caller(L, LJ_ERR_TABSORT);
        }
        if (j < i) break;
        tmp = array[i].n; array[i].n = array[j].n; array[j].n = tmp;
      }
      array[u-1].n = array[i].n;
      array[i].n = pivot;
    }
    if (i-l < u-i) {
      j = l; i = i-1; l = i+2;
    } else {
      j = i+1; i = u; u = j-2;
    }
    auxsort_dbl_dense(L, array, j, i);
  }
}

static void auxsort_num_dense(lua_State *L, TValue *array, int32_t l, int32_t u)
{
  while (l < u) {
    int32_t i, j;
    TValue tmp;
    if (sort_comp_num_slot(&array[u], &array[l])) {
      tmp = array[l]; array[l] = array[u]; array[u] = tmp;
    }
    if (u-l == 1) break;
    i = (l+u)/2;
    if (sort_comp_num_slot(&array[i], &array[l])) {
      tmp = array[l]; array[l] = array[i]; array[i] = tmp;
    } else if (sort_comp_num_slot(&array[u], &array[i])) {
      tmp = array[i]; array[i] = array[u]; array[u] = tmp;
    }
    if (u-l == 2) break;
    {
      TValue pivot = array[i];
      array[i] = array[u-1];
      array[u-1] = pivot;
      i = l; j = u-1;
      for (;;) {
        while (sort_comp_num_slot(&array[++i], &pivot)) {
          if (i >= u) lj_err_caller(L, LJ_ERR_TABSORT);
        }
        while (sort_comp_num_slot(&pivot, &array[--j])) {
          if (j <= l) lj_err_caller(L, LJ_ERR_TABSORT);
        }
        if (j < i) break;
        tmp = array[i]; array[i] = array[j]; array[j] = tmp;
      }
      array[u-1] = array[i];
      array[i] = pivot;
    }
    if (i-l < u-i) {
      j = l; i = i-1; l = i+2;
    } else {
      j = i+1; i = u; u = j-2;
    }
    auxsort_num_dense(L, array, j, i);
  }
}

/* Dense all-int sort. Every slot has the same LJ_TISNUM tag, so partition and
** swap loops operate directly on the low int32 field with no TValue copies.
*/
static void auxsort_int_dense(lua_State *L, TValue *array, int32_t l, int32_t u)
{
  while (l < u) {
    int32_t i, j, tmp;
    if (array[u].i < array[l].i) {
      tmp = array[l].i; array[l].i = array[u].i; array[u].i = tmp;
    }
    if (u-l == 1) break;
    i = (l+u)/2;
    if (array[i].i < array[l].i) {
      tmp = array[l].i; array[l].i = array[i].i; array[i].i = tmp;
    } else if (array[u].i < array[i].i) {
      tmp = array[i].i; array[i].i = array[u].i; array[u].i = tmp;
    }
    if (u-l == 2) break;
    {
      int32_t pivot = array[i].i;
      array[i].i = array[u-1].i;
      array[u-1].i = pivot;
      i = l; j = u-1;
      for (;;) {
        while (array[++i].i < pivot) {
          if (i >= u) lj_err_caller(L, LJ_ERR_TABSORT);
        }
        while (pivot < array[--j].i) {
          if (j <= l) lj_err_caller(L, LJ_ERR_TABSORT);
        }
        if (j < i) break;
        tmp = array[i].i;
        array[i].i = array[j].i;
        array[j].i = tmp;
      }
      array[u-1].i = array[i].i;
      array[i].i = pivot;
    }
    if (i-l < u-i) {
      j = l; i = i-1; l = i+2;
    } else {
      j = i+1; i = u; u = j-2;
    }
    auxsort_int_dense(L, array, j, i);
  }
}

/* Explicit Lua comparator call. Keep the call frame at base[5..8] and avoid
** re-checking the comparator mode on every comparison.
*/
static LJ_AINLINE int sort_comp_lua(lua_State *L, cTValue *a, cTValue *b)
{
  TValue *cb = L->base + 7;
  TValue *fs = cb - 1 - LJ_FR2;
  int res;
  copyTV(L, fs, L->base + 1);
  copyTV(L, cb, a);
  copyTV(L, cb+1, b);
  L->top = cb + 2;
  lj_vm_call(L, cb, 1+1);
  res = tvistruecond(L->base + 5);
  return res;
}

static int sort_comp_meta(lua_State *L, cTValue *a, cTValue *b)
{
  TValue *mbase = lj_meta_comp(L, a, b, 0);
  int res;
  if ((uintptr_t)mbase <= 1) return (int)(uintptr_t)mbase;
  L->top = mbase + 2;
  lj_vm_call(L, mbase, 1+1);
  L->top -= 2 + LJ_FR2;
  res = tvistruecond(L->top + 1 + LJ_FR2);
  L->top = L->base + 5;
  return res;
}

/* Default `<` comparator fast path, specialized out of the comparator
** dispatch loop.
*/
static LJ_AINLINE int sort_comp_def(lua_State *L, cTValue *a, cTValue *b)
{
  if (tvisnil(a) || tvisnil(b)) return 0;
  if (tvisint(a) && tvisint(b)) return intV(a) < intV(b);
  if (tvisnumber(a) && tvisnumber(b))
    return numberVnum(a) < numberVnum(b);
  if (tvisstr(a) && tvisstr(b))
    return lj_str_cmp(strV(a), strV(b)) < 0;
  return sort_comp_meta(L, a, b);
}

/* All-string default comparator, selected once per sort after checking the
** array, so comparisons skip the numeric/type dispatch above.
*/
static LJ_AINLINE int sort_comp_str(lua_State *L, cTValue *a, cTValue *b)
{
  UNUSED(L);
  return lj_str_cmp(strV(a), strV(b)) < 0;
}

/* All-number default comparator. Both operands are validated numbers, so it
** uses the same int/int and mixed-number ordering as sort_comp_def() without
** the nil/type/metamethod dispatch on every comparison.
*/
static LJ_AINLINE int sort_comp_num(lua_State *L, cTValue *a, cTValue *b)
{
  UNUSED(L);
  if (tvisint(a) && tvisint(b)) return intV(a) < intV(b);
  return numberVnum(a) < numberVnum(b);
}

#define AUXSORT_FUNC_H(NAME, COMP, GET, SET, SWAP, DECL, ARR) \
static void NAME(lua_State *L, GCtab *t, int32_t l, int32_t u) \
{ \
  DECL \
  while (l < u) {  /* for tail recursion */ \
    int32_t i, j; \
    /* sort elements a[l], a[(l+u)/2] and a[u] */ \
    GET(L, t, ARR, l, SORT_S0); \
    GET(L, t, ARR, u, SORT_S1); \
    if (COMP(L, SORT_S1, SORT_S0))  /* a[u] < a[l]? */ \
      SWAP(L, t, ARR, l, u, SORT_S0, SORT_S1);  /* swap a[l] - a[u] */ \
    if (u-l == 1) break;  /* only 2 elements */ \
    i = (l+u)/2; \
    GET(L, t, ARR, i, SORT_S0); \
    GET(L, t, ARR, l, SORT_S1); \
    if (COMP(L, SORT_S0, SORT_S1)) {  /* a[i]<a[l]? */ \
      SWAP(L, t, ARR, i, l, SORT_S0, SORT_S1); \
    } else { \
      GET(L, t, ARR, u, SORT_S1); \
      if (COMP(L, SORT_S1, SORT_S0))  /* a[u]<a[i]? */ \
	SWAP(L, t, ARR, i, u, SORT_S0, SORT_S1); \
    } \
    if (u-l == 2) break;  /* only 3 elements */ \
    GET(L, t, ARR, i, SORT_S0);  /* Pivot */ \
    GET(L, t, ARR, u-1, SORT_S1); \
    /* set2(L, i, u-1): a[i] <- a[u-1], a[u-1] <- Pivot */ \
    SET(L, t, ARR, i, SORT_S1); \
    SET(L, t, ARR, u-1, SORT_S0); \
    /* a[l] <= P == a[u-1] <= a[u], only need to sort from l+1 to u-2 */ \
    i = l; j = u-1; \
    for (;;) {  /* invariant: a[l..i] <= P <= a[j..u] */ \
      /* repeat ++i until a[i] >= P */ \
      while (GET(L, t, ARR, ++i, SORT_S1), COMP(L, SORT_S1, SORT_S0)) { \
	if (i>=u) lj_err_caller(L, LJ_ERR_TABSORT); \
      } \
      /* repeat --j until a[j] <= P */ \
      while (GET(L, t, ARR, --j, SORT_S2), COMP(L, SORT_S0, SORT_S2)) { \
	if (j<=l) lj_err_caller(L, LJ_ERR_TABSORT); \
      } \
      if (j<i) { \
	break; \
      } \
      SWAP(L, t, ARR, i, j, SORT_S1, SORT_S2); \
    } \
    GET(L, t, ARR, u-1, SORT_S0); \
    GET(L, t, ARR, i, SORT_S1); \
    SWAP(L, t, ARR, u-1, i, SORT_S0, SORT_S1);  /* swap pivot with a[i] */ \
    /* a[l..i-1] <= a[i] == P <= a[i+1..u] */ \
    /* adjust so that smaller half is in [j..i] and larger one in [l..u] */ \
    if (i-l < u-i) { \
      j=l; i=i-1; l=i+2; \
    } else { \
      j=i+1; i=u; u=j-2; \
    } \
    NAME(L, t, j, i);  /* call recursively the smaller one */ \
  }  /* repeat the routine for the larger one */ \
}

#define AUXSORT_FUNC(NAME, COMP) \
  AUXSORT_FUNC_H(NAME, COMP, sort_get, sort_set, sort_swap, \
		 , tvref(t->array))

AUXSORT_FUNC(auxsort_lua, sort_comp_lua)
AUXSORT_FUNC(auxsort_def, sort_comp_def)
AUXSORT_FUNC(auxsort_str, sort_comp_str)
AUXSORT_FUNC(auxsort_num, sort_comp_num)

#undef AUXSORT_FUNC
#undef AUXSORT_FUNC_H

#undef SORT_TOP
#undef SORT_S0
#undef SORT_S1
#undef SORT_S2

/* Lua-side quicksort for explicit Lua comparators. Keeping the partition
** loop in Lua lets the comparator calls be recorded and executed by the JIT
** instead of paying a C->Lua callback entry for every comparison. A single
** state-machine loop avoids nested-loop trace churn and small partitions
** finish with insertion sort to cut comparator call count. CHECK_tab(t) makes
** the generated table accesses raw (TGETR/TSETR), so metatables are ignored
** exactly like sort_get()/sort_set(). The helper returns false instead of
** calling error(), and table_sort() raises the canonical C error below,
** preserving the C error and stack trace.
*/
LJLIB_LUA(table_sort_lua) /*
  function(t, cmp, n)
    CHECK_tab(t)
    CHECK_func(cmp)
    CHECK_int(n)
    local stack = {}
    local sp = 0
    local l, u = 1, n
    local state = 0
    local p, q, i, j, vi, vj, mid
    while true do
      if state == 0 then
        if l >= u then
          if sp == 0 then return true end
          l = stack[sp-1]
          u = stack[sp]
          sp = sp - 2
        elseif u - l < 8 then
          i = l + 1
          vi = t[i]
          j = i - 1
          state = 3
        else
          mid = (l + u) >> 1
          q = t[u]
          p = t[mid]
          t[u] = p
          t[mid] = q
          i = l - 1
          j = u
          state = 1
        end
      elseif state == 1 then
        i = i + 1
        vi = t[i]
        if cmp(vi, p) then
          if i >= u then return false end
        else
          state = 2
        end
      elseif state == 2 then
        j = j - 1
        if j < l then
          q = t[i]
          t[i] = p
          t[u] = q
          stack[sp+1] = l
          stack[sp+2] = i - 1
          stack[sp+3] = i + 1
          stack[sp+4] = u
          sp = sp + 4
          l = stack[sp-1]
          u = stack[sp]
          sp = sp - 2
          state = 0
        else
          vj = t[j]
          if cmp(p, vj) then
            -- keep scanning right
          elseif i >= j then
            q = t[i]
            t[i] = p
            t[u] = q
            stack[sp+1] = l
            stack[sp+2] = i - 1
            stack[sp+3] = i + 1
            stack[sp+4] = u
            sp = sp + 4
            l = stack[sp-1]
            u = stack[sp]
            sp = sp - 2
            state = 0
          else
            t[i] = vj
            t[j] = vi
            state = 1
          end
        end
      else
        if j >= l and cmp(vi, t[j]) then
          t[j+1] = t[j]
          j = j - 1
        else
          t[j+1] = vi
          i = i + 1
          if i <= u then
            vi = t[i]
            j = i - 1
          else
            if sp == 0 then return true end
            l = stack[sp-1]
            u = stack[sp]
            sp = sp - 2
            state = 0
          end
        end
      end
    end
  end
*/
/* Classify raw t[1..n] slots (array/hash): low bits 1 = all strings, 2 = all
** numbers, 0 = mixed, nil/hole or other values; SORT_DENSE is set while every
** slot 1..n lives in the array part, SORT_INTNUM while every number is int,
** SORT_DBLNUM while every number is a non-NaN double (not int).
*/
#define SORT_DENSE	4
#define SORT_INTNUM	8
#define SORT_DBLNUM	16
static int sort_classify(GCtab *t, int32_t n)
{
  int32_t i;
  int kind = 0, flags = SORT_DENSE | SORT_INTNUM | SORT_DBLNUM;
  for (i = 1; i <= n; i++) {
    cTValue *v;
    if (LJ_LIKELY(inarray(t, i))) {
      v = arrayslot(t, i);
    } else {
      flags &= ~SORT_DENSE;
      v = lj_tab_getinth(t, i);
      if (!v) return 0;
    }
    if (tvisstr(v)) {
      if (kind == 2) return 0;
      kind = 1;
    } else if (tvisnumber(v)) {
      if (kind == 1) return 0;
      kind = 2;
      if (tvisint(v)) {
        flags &= ~SORT_DBLNUM;
      } else {
        flags &= ~SORT_INTNUM;
        if (LJ_UNLIKELY(tvisnan(v))) flags &= ~SORT_DBLNUM;
      }
    } else {
      return 0;
    }
  }
  return kind | flags;
}

LJLIB_PUSH(lastcl)
LJLIB_CF(table_sort)
{
  GCtab *t = lj_lib_checktab(L, 1);
  int32_t n = (int32_t)lj_tab_len(t);
  lua_settop(L, 2);
  if (!tvisnil(L->base+1))
    lj_lib_checkfunc(L, 2);
  setnilV(L->base+2);
  setnilV(L->base+3);
  setnilV(L->base+4);
  setnilV(L->base+5);
  L->top = L->base+5;
  if (tvisnil(L->base+1)) {
    int kind = gcref(t->metatable) == NULL ? sort_classify(t, n) : 0;
    int dense = kind & SORT_DENSE;
    int ints = kind & SORT_INTNUM;
    int dbls = kind & SORT_DBLNUM;
    kind &= 3;
    if (kind == 1) {
      if (dense) auxsort_str_dense(L, t, 1, n);
      else auxsort_str(L, t, 1, n);
    } else if (kind == 2) {
      if (dense) {
        if (ints) auxsort_int_dense(L, tvref(t->array), 1, n);
        else if (dbls) auxsort_dbl_dense(L, tvref(t->array), 1, n);
        else auxsort_num_dense(L, tvref(t->array), 1, n);
      } else {
        auxsort_num(L, t, 1, n);
      }
    } else {
      auxsort_def(L, t, 1, n);
    }
  } else if (LJ_LIKELY(isluafunc(funcV(L->base+1)) && n > 1)) {
    TValue *cb = L->base + 7;
    TValue *fs = cb - 1 - LJ_FR2;
    copyTV(L, fs, lj_lib_upvalue(L, 1));
    copyTV(L, cb, L->base);
    copyTV(L, cb+1, L->base+1);
    setintV(cb+2, n);
    L->top = cb + 3;
    lj_vm_call(L, cb, 1+1);
    if (!tvistruecond(L->base + 5))
      lj_err_caller(L, LJ_ERR_TABSORT);
  } else {
    auxsort_lua(L, t, 1, n);
  }
  L->top = L->base+2;
  return 0;
}

#if LJ_52
LJLIB_PUSH("n")
LJLIB_CF(table_pack)
{
  TValue *array, *base = L->base;
  MSize i, n = (uint32_t)(L->top - base);
  GCtab *t = lj_tab_new(L, n ? n+1 : 0, 1);
  /* NOBARRIER: The table is new (marked white). */
  setintV(lj_tab_setstr(L, t, strV(lj_lib_upvalue(L, 1))), (int32_t)n);
  for (array = tvref(t->array) + 1, i = 0; i < n; i++)
    copyTV(L, &array[i], &base[i]);
  settabV(L, base, t);
  L->top = base+1;
  lj_gc_check(L);
  return 1;
}
#endif

LJLIB_NOREG LJLIB_CF(table_new)		LJLIB_REC(.)
{
  int32_t a = lj_lib_checkint(L, 1);
  int32_t h = lj_lib_checkint(L, 2);
  lua_createtable(L, a, h);
  return 1;
}

LJLIB_NOREG LJLIB_CF(table_clear)	LJLIB_REC(.)
{
  lj_tab_clear(lj_lib_checktab(L, 1));
  return 0;
}

static int luaopen_table_new(lua_State *L)
{
  return lj_lib_postreg(L, lj_cf_table_new, FF_table_new, "new");
}

static int luaopen_table_clear(lua_State *L)
{
  return lj_lib_postreg(L, lj_cf_table_clear, FF_table_clear, "clear");
}

/* ------------------------------------------------------------------------ */

#include "lj_libdef.h"

LUALIB_API int luaopen_table(lua_State *L)
{
  LJ_LIB_REG(L, LUA_TABLIBNAME, table);
  lua_pushnil(L);
  lua_setfield(L, -2, "sort_lua");  /* Internal upvalue of table.sort. */
#if LJ_52
  lua_getglobal(L, "unpack");
  lua_setfield(L, -2, "unpack");
#endif
  lj_lib_prereg(L, LUA_TABLIBNAME ".new", luaopen_table_new, tabV(L->top-1));
  lj_lib_prereg(L, LUA_TABLIBNAME ".clear", luaopen_table_clear, tabV(L->top-1));
  return 1;
}

