/*
** Table handling.
** Copyright (C) 2005-2026 Mike Pall. See Copyright Notice in luajit.h
**
** Major portions taken verbatim or adapted from the Lua interpreter.
** Copyright (C) 1994-2008 Lua.org, PUC-Rio. See Copyright Notice in lua.h
*/

#define lj_tab_c
#define LUA_CORE

#include "lj_obj.h"
#include "lj_gc.h"
#include "lj_err.h"
#include "lj_tab.h"

#if LJ_GC64 && (LJ_TARGET_X64 || LJ_TARGET_X86)
#include <emmintrin.h>
#endif

/* -- Object hashing ------------------------------------------------------ */

/* Hash an arbitrary key and return its anchor position in the hash table. */
static Node *hashkey(const GCtab *t, cTValue *key)
{
  lj_assertX(!tvisint(key), "attempt to hash integer");
  if (tvisstr(key))
    return hashstr(t, strV(key));
  else if (tvisnum(key))
    return hashnum(t, key);
  else if (tvisbool(key))
    return hashmask(t, boolV(key));
  else
    return hashgcref(t, key->gcr);
  /* Only hash 32 bits of lightuserdata on a 64 bit CPU. Good enough? */
}

/* -- Table creation and destruction -------------------------------------- */

/* Table colocation encoding in GCtab.colo:
**   bits 0..4: colocated array capacity in elements (0..LJ_MAX_COLOSIZE)
**   bits 5..6: inline hash-node hbits (0 = none, 1..3 = 2/4/8 nodes)
**   bit 7:     array was separated from the table block (colo < 0)
** The table block holds [GCtab][array part][inline hash nodes], so small
** array-only, hash-only and mixed tables need a single allocator call.
*/
#define TAB_COLO_ACAP(c)	((uint32_t)(uint8_t)(c) & 0x1f)
#define TAB_COLO_NBITS(c)	(((uint32_t)(uint8_t)(c) >> 5) & 3)
#define TAB_COLO_SEP(c)		(((uint32_t)(uint8_t)(c) & 0x80) != 0)
#define TAB_COLO_HASARRAY(c)	(TAB_COLO_ACAP(c) != 0 && !TAB_COLO_SEP(c))

static LJ_AINLINE GCSize tab_nodebytes(uint32_t nbits)
{
  return nbits ? ((GCSize)1 << nbits) * (GCSize)sizeof(Node) : 0;
}

static LJ_AINLINE GCSize tab_colosize(int8_t colo)
{
  return (GCSize)sizetabcolo(TAB_COLO_ACAP(colo)) +
	 tab_nodebytes(TAB_COLO_NBITS(colo));
}

static LJ_AINLINE Node *tab_inlinenode(GCtab *t)
{
  uint32_t nbits = TAB_COLO_NBITS(t->colo);
  if (nbits == 0)
    return NULL;
  return (Node *)((char *)t + sizeof(GCtab) +
		  TAB_COLO_ACAP(t->colo) * sizeof(TValue));
}

/* Create new hash part for table. */
static LJ_AINLINE void newhpart(lua_State *L, GCtab *t, uint32_t hbits)
{
  uint32_t hsize;
  Node *node;
  lj_assertL(hbits != 0, "zero hash size");
  if (hbits > LJ_MAX_HBITS)
    lj_err_msg(L, LJ_ERR_TABOV);
  hsize = 1u << hbits;
  node = lj_mem_newvec(L, hsize, Node);
  setmref(t->node, node);
  setfreetop(t, node, &node[hsize]);
  t->hmask = hsize-1;
}

/*
** Q: Why all of these copies of t->hmask, t->node etc. to local variables?
** A: Because alias analysis for C is _really_ tough.
**    Even state-of-the-art C compilers won't produce good code without this.
*/

/* Clear hash part of table. */
static LJ_AINLINE void clearhpart(GCtab *t)
{
  uint32_t i, hmask = t->hmask;
  Node *node = noderef(t->node);
  lj_assertX(t->hmask != 0, "empty hash part");
  for (i = 0; i <= hmask; i++) {
    Node *n = &node[i];
    setmref(n->next, NULL);
    setnilV(&n->key);
    setnilV(&n->val);
  }
}

/* Clear array part of table. */
static LJ_AINLINE void clearapart(GCtab *t)
{
  uint32_t i, asize = t->asize;
  TValue *array = tvref(t->array);
  for (i = 0; i < asize; i++)
    setnilV(&array[i]);
}

/* Create a table with a colocated array and/or inline hash part. */
static LJ_NOINLINE GCtab *newtab_small(lua_State *L, uint32_t asize,
				       uint32_t hbits)
{
  global_State *g = G(L);
  GCtab *t;
  Node *nilnode;
  uint32_t hsize = 1u << hbits;
  GCSize tsz = (GCSize)sizetabcolo(asize) + tab_nodebytes(hbits);
  uint32_t pidx = asize | (hbits << 5);
  lj_assertL((sizeof(GCtab) & 7) == 0, "bad GCtab size");
  lj_assertL(pidx < LJ_TABPOOL_N, "bad table pool class");
  t = g->tabpool[pidx];
  if (LJ_LIKELY(t != NULL)) {
    g->tabpool[pidx] = (GCtab *)mrefu(t->array);
    g->tabpooln[pidx]--;
    g->tabpoolbytes -= (MSize)tsz;
    g->gc.total += tsz;
  } else {
    t = (GCtab *)g->allocf(g->allocd, NULL, 0, tsz);
    if (LJ_UNLIKELY(t == NULL))
      lj_err_mem(L);
    lj_assertG(checkptrGC(t),
	       "allocated memory address %p outside required range", t);
    g->gc.total += tsz;
  }
  t->gct = ~LJ_TTAB;
  t->nomm = (uint8_t)~0;
  t->colo = (int8_t)(asize | (hbits << 5));
  if (asize)
    setmref(t->array, (TValue *)((char *)t + sizeof(GCtab)));
  else
    setmref(t->array, NULL);
  setgcrefnull(t->metatable);
  t->asize = asize;
  t->lenhint = 0;
  if (hbits) {
    Node *node = (Node *)((char *)t + sizeof(GCtab) +
			  asize * sizeof(TValue));
    t->hmask = hsize-1;
    setmref(t->node, node);
    setfreetop(t, node, &node[hsize]);
  } else {
    nilnode = &g->nilnode;
    t->hmask = 0;
    setmref(t->node, nilnode);
#if LJ_GC64
    setmref(t->freetop, nilnode);
#endif
  }
  setgcrefr(t->nextgc, g->gc.root);
  setgcref(g->gc.root, obj2gco(t));
  newwhite(g, t);
  return t;
}

/* Create a table with a separate hash and/or array part. */
static LJ_NOINLINE GCtab *newtab_regular(lua_State *L, uint32_t asize,
					 uint32_t hbits)
{
  GCtab *t;
  /* First try to colocate the array part. */
  if (LJ_MAX_COLOSIZE != 0 && asize > 0 && asize <= LJ_MAX_COLOSIZE) {
    Node *nilnode;
    lj_assertL((sizeof(GCtab) & 7) == 0, "bad GCtab size");
    t = (GCtab *)lj_mem_newgco(L, sizetabcolo(asize));
    t->gct = ~LJ_TTAB;
    t->nomm = (uint8_t)~0;
    t->colo = (int8_t)asize;
    setmref(t->array, (TValue *)((char *)t + sizeof(GCtab)));
    setgcrefnull(t->metatable);
    t->asize = asize;
    t->hmask = 0;
    t->lenhint = 0;
    nilnode = &G(L)->nilnode;
    setmref(t->node, nilnode);
#if LJ_GC64
    setmref(t->freetop, nilnode);
#endif
  } else {  /* Otherwise separately allocate the array part. */
    Node *nilnode;
    t = lj_mem_newobj(L, GCtab);
    t->gct = ~LJ_TTAB;
    t->nomm = (uint8_t)~0;
    t->colo = 0;
    setmref(t->array, NULL);
    setgcrefnull(t->metatable);
    t->asize = 0;  /* In case the array allocation fails. */
    t->hmask = 0;
    t->lenhint = 0;
    nilnode = &G(L)->nilnode;
    setmref(t->node, nilnode);
#if LJ_GC64
    setmref(t->freetop, nilnode);
#endif
    if (asize > 0) {
      if (asize > LJ_MAX_ASIZE)
	lj_err_msg(L, LJ_ERR_TABOV);
      setmref(t->array, lj_mem_newvec(L, asize, TValue));
      t->asize = asize;
    }
  }
  if (hbits)
    newhpart(L, t, hbits);
  return t;
}

/* Create a new table.
**
** IMPORTANT NOTE: The API differs from lua_createtable()!
**
** The array size is non-inclusive. E.g. asize=128 creates array slots
** for 0..127, but not for 128. If you need slots 1..128, pass asize=129
** (slot 0 is wasted in this case).
**
** The hash size is given in hash bits. hbits=0 means no hash part.
** hbits=1 creates 2 hash slots, hbits=2 creates 4 hash slots and so on.
*/
GCtab *lj_tab_new(lua_State *L, uint32_t asize, uint32_t hbits)
{
  GCtab *t;
  if (LJ_LIKELY(asize <= LJ_MAX_COLOSIZE && hbits <= 3))
    t = newtab_small(L, asize, hbits);
  else
    t = newtab_regular(L, asize, hbits);
  clearapart(t);
  if (t->hmask > 0) clearhpart(t);
  return t;
}

/* The API of this function conforms to lua_createtable(). */
GCtab *lj_tab_new_ah(lua_State *L, uint32_t a, uint32_t h)
{
  return lj_tab_new(L, a ? a+1 : 0, hsize2hbits(h));
}

#if LJ_HASJIT
GCtab * LJ_FASTCALL lj_tab_new1(lua_State *L, uint32_t ahsize)
{
  uint32_t asize = ahsize & 0xffffff, hbits = ahsize >> 24;
  GCtab *t;
  if (LJ_LIKELY(asize <= LJ_MAX_COLOSIZE && hbits <= 3))
    t = newtab_small(L, asize, hbits);
  else
    t = newtab_regular(L, asize, hbits);
  clearapart(t);
  if (t->hmask > 0) clearhpart(t);
  return t;
}
#endif

/* Duplicate a table. */
GCtab * LJ_FASTCALL lj_tab_dup(lua_State *L, const GCtab *kt)
{
  GCtab *t;
  uint32_t asize, hmask;
  uint32_t hbits = kt->hmask > 0 ? lj_fls(kt->hmask)+1 : 0;
  if (LJ_LIKELY(kt->asize <= LJ_MAX_COLOSIZE && kt->hmask <= 7))
    t = newtab_small(L, kt->asize, hbits);
  else
    t = newtab_regular(L, kt->asize, hbits);
  lj_assertL(kt->asize == t->asize && kt->hmask == t->hmask,
	     "mismatched size of table and template");
  t->nomm = (uint8_t)(kt->nomm & NOMM_METATABLE);
  asize = kt->asize;
  if (asize > 0) {
    TValue *array = tvref(t->array);
    TValue *karray = tvref(kt->array);
    if (asize < 64) {  /* An inlined loop beats memcpy for < 512 bytes. */
      uint32_t i;
      for (i = 0; i < asize; i++)
	copyTV(L, &array[i], &karray[i]);
    } else {
      memcpy(array, karray, asize*sizeof(TValue));
    }
  }
  hmask = kt->hmask;
  if (hmask > 0) {
    Node *node = noderef(t->node);
    Node *knode = noderef(kt->node);
    ptrdiff_t d = (char *)node - (char *)knode;
    Node *n = node, *kn = knode, *kend = knode + hmask;
    setfreetop(t, node, (Node *)((char *)getfreetop(kt, knode) + d));
    /* Bulk-copy the hash nodes with pointer increments. */
    do {
      Node *next = nextnode(kn);
      /* Don't use copyTV here, since it asserts on a copy of a dead key. */
      n->val = kn->val; n->key = kn->key;
      if (tvistab(&n->val)) setnilV(&n->val); /* Replace nil value marker. */
      setmref(n->next, next == NULL? next : (Node *)((char *)next + d));
      n++; kn++;
    } while (kn <= kend);
  }
  return t;
}

/* Clear a table. */
void LJ_FASTCALL lj_tab_clear(GCtab *t)
{
  clearapart(t);
  if (t->hmask > 0) {
    Node *node = noderef(t->node);
    setfreetop(t, node, &node[t->hmask+1]);
    clearhpart(t);
  }
}

/* Recycle a dead table block or return it to the allocator. */
static LJ_AINLINE void tab_poolput(global_State *g, GCtab *t, uint32_t colo,
				   GCSize tsz)
{
  uint32_t idx = colo & 0x7f;
  if (LJ_LIKELY(g->tabpooln[idx] < LJ_TABPOOL_MAXN &&
		g->tabpoolbytes + tsz <= LJ_TABPOOL_MAXBYTES)) {
    setmref(t->array, g->tabpool[idx]);
    g->tabpool[idx] = t;
    g->tabpooln[idx]++;
    g->tabpoolbytes += (MSize)tsz;
    g->gc.total -= tsz;
  } else {
    lj_mem_free(g, t, tsz);
  }
}

/* Free a table with inline hash nodes (part of the table block). */
static LJ_NOINLINE void tab_free_inline(global_State *g, GCtab *t)
{
  uint32_t colo = (uint8_t)t->colo;
  uint32_t hmask = t->hmask;
  if (hmask > 0) {
    Node *node = noderef(t->node);
    if (node != tab_inlinenode(t))
      lj_mem_freevec(g, node, hmask+1, Node);
  }
  if (t->asize > 0 && !TAB_COLO_HASARRAY(colo))
    lj_mem_freevec(g, tvref(t->array), t->asize, TValue);
  tab_poolput(g, t, colo, tab_colosize((int8_t)colo));
}

/* Free a table. Inline arrays/hash nodes are freed together with the table
** block; separated arrays and external parts are freed individually. */
void LJ_FASTCALL lj_tab_free(global_State *g, GCtab *t)
{
  uint32_t colo = (uint8_t)t->colo;
  if (LJ_UNLIKELY((colo & 0x60) != 0)) {
    tab_free_inline(g, t);
    return;
  }
  if (t->hmask > 0)
    lj_mem_freevec(g, noderef(t->node), t->hmask+1, Node);
  if (t->asize > 0 && ((colo & 0x80) != 0 || (colo & 0x1f) == 0))
    lj_mem_freevec(g, tvref(t->array), t->asize, TValue);
  tab_poolput(g, t, colo, (GCSize)sizetabcolo(colo & 0x1f));
}

/* Release all recycled small-table blocks. Used when the state is closed. */
void lj_tab_freepool(global_State *g)
{
  uint32_t i;
  for (i = 0; i < LJ_TABPOOL_N; i++) {
    GCtab *t = g->tabpool[i];
    uint32_t asize = i & 0x1f, hbits = (i >> 5) & 3;
    GCSize tsz = (GCSize)sizetabcolo(asize) + tab_nodebytes(hbits);
    g->tabpool[i] = NULL;
    g->tabpooln[i] = 0;
    while (t != NULL) {
      GCtab *next = (GCtab *)mrefu(t->array);
      g->allocf(g->allocd, t, tsz, 0);
      t = next;
    }
  }
  g->tabpoolbytes = 0;
}

/* -- Table resizing ------------------------------------------------------ */

static TValue *tab_setinth_slow(lua_State *L, GCtab *t, int32_t key);
static TValue *tab_set_slow(lua_State *L, GCtab *t, cTValue *key);

/* Resize a table to fit the new array/hash part sizes. */
void lj_tab_resize(lua_State *L, GCtab *t, uint32_t asize, uint32_t hbits)
{
  Node *oldnode = noderef(t->node);
  uint32_t oldasize = t->asize;
  uint32_t oldhmask = t->hmask;
  if (asize > oldasize) {  /* Array part grows? */
    TValue *array;
    uint32_t i;
    if (asize > LJ_MAX_ASIZE)
      lj_err_msg(L, LJ_ERR_TABOV);
    if (LJ_MAX_COLOSIZE != 0 && TAB_COLO_HASARRAY(t->colo)) {
      /* A colocated array must be separated and copied. */
      TValue *oarray = tvref(t->array);
      array = lj_mem_newvec(L, asize, TValue);
      t->colo = (int8_t)((uint8_t)t->colo | 0x80);  /* Mark as separated. */
      for (i = 0; i < oldasize; i++)
	copyTV(L, &array[i], &oarray[i]);
    } else {
      array = (TValue *)lj_mem_realloc(L, tvref(t->array),
			  oldasize*sizeof(TValue), asize*sizeof(TValue));
    }
    setmref(t->array, array);
    t->asize = asize;
    for (i = oldasize; i < asize; i++)  /* Clear newly allocated slots. */
      setnilV(&array[i]);
  }
  /* Create new (empty) hash part. */
  if (hbits) {
    newhpart(L, t, hbits);
    clearhpart(t);
  } else {
    global_State *g = G(L);
    setmref(t->node, &g->nilnode);
#if LJ_GC64
    setmref(t->freetop, &g->nilnode);
#endif
    t->hmask = 0;
  }
  if (asize < oldasize) {  /* Array part shrinks? */
    TValue *array = tvref(t->array);
    uint32_t i;
    t->asize = asize;  /* Note: This 'shrinks' even colocated arrays. */
    for (i = asize; i < oldasize; i++)  /* Reinsert old array values. */
      if (!tvisnil(&array[i]))
	copyTV(L, tab_setinth_slow(L, t, (int32_t)i), &array[i]);
    /* Physically shrink only non-colocated arrays. */
    if (LJ_MAX_COLOSIZE != 0 && !TAB_COLO_HASARRAY(t->colo))
      setmref(t->array, lj_mem_realloc(L, array,
	      oldasize*sizeof(TValue), asize*sizeof(TValue)));
  }
  if (oldhmask > 0) {  /* Reinsert pairs from old hash part. */
    global_State *g;
    uint32_t i;
    for (i = 0; i <= oldhmask; i++) {
      Node *n = &oldnode[i];
      if (!tvisnil(&n->val))
	copyTV(L, tab_set_slow(L, t, &n->key), &n->val);
    }
    g = G(L);
    if (oldnode != tab_inlinenode(t))
      lj_mem_freevec(g, oldnode, oldhmask+1, Node);
  }
}

static uint32_t countint(cTValue *key, uint32_t *bins)
{
  lj_assertX(!tvisint(key), "bad integer key");
  if (tvisnum(key)) {
    int64_t i64;
    int32_t k;
    if (lj_num2int_cond(numV(key), i64, k, (uint32_t)i64 < LJ_MAX_ASIZE)) {
      bins[(k > 2 ? lj_fls((uint32_t)(k-1)) : 0)]++;
      return 1;
    }
  }
  return 0;
}

static uint32_t countarray(const GCtab *t, uint32_t *bins)
{
  uint32_t na, b, i;
  if (t->asize == 0) return 0;
  for (na = i = b = 0; b < LJ_MAX_ABITS; b++) {
    uint32_t n, top = 2u << b;
    TValue *array;
    if (top >= t->asize) {
      top = t->asize-1;
      if (i > top)
	break;
    }
    array = tvref(t->array);
    for (n = 0; i <= top; i++)
      if (!tvisnil(&array[i]))
	n++;
    bins[b] += n;
    na += n;
  }
  return na;
}

static uint32_t counthash(const GCtab *t, uint32_t *bins, uint32_t *narray)
{
  uint32_t total, na, i, hmask = t->hmask;
  Node *node = noderef(t->node);
  for (total = na = 0, i = 0; i <= hmask; i++) {
    Node *n = &node[i];
    if (!tvisnil(&n->val)) {
      na += countint(&n->key, bins);
      total++;
    }
  }
  *narray += na;
  return total;
}

static uint32_t bestasize(uint32_t bins[], uint32_t *narray)
{
  uint32_t b, sum, na = 0, sz = 0, nn = *narray;
  for (b = 0, sum = 0; 2*nn > (1u<<b) && sum != nn; b++)
    if (bins[b] > 0 && 2*(sum += bins[b]) > (1u<<b)) {
      sz = (2u<<b)+1;
      na = sum;
    }
  *narray = sz;
  return na;
}

static LJ_NOINLINE void rehashtab(lua_State *L, GCtab *t, cTValue *ek)
{
  uint32_t bins[LJ_MAX_ABITS];
  uint32_t total, asize, na, i;
  for (i = 0; i < LJ_MAX_ABITS; i++) bins[i] = 0;
  asize = countarray(t, bins);
  total = 1 + asize;
  total += counthash(t, bins, &asize);
  asize += countint(ek, bins);
  na = bestasize(bins, &asize);
  total -= na;
  lj_tab_resize(L, t, asize, hsize2hbits(total));
}

void lj_tab_reasize(lua_State *L, GCtab *t, uint32_t nasize)
{
  lj_tab_resize(L, t, nasize+1, t->hmask > 0 ? lj_fls(t->hmask)+1 : 0);
}

/* -- Table getters ------------------------------------------------------- */

cTValue * LJ_FASTCALL lj_tab_getinth(GCtab *t, int32_t key)
{
  TValue k;
  Node *n;
  k.n = (lua_Number)key;
  n = hashnum(t, &k);
  do {
    if (tvisnum(&n->key) && n->key.n == k.n)
      return &n->val;
  } while ((n = nextnode(n)));
  return NULL;
}

cTValue *lj_tab_getstr(GCtab *t, const GCstr *key)
{
  return lj_tab_getstr_fast(t, key);
}

cTValue *lj_tab_get(lua_State *L, GCtab *t, cTValue *key)
{
  if (tvisstr(key)) {
    cTValue *tv = lj_tab_getstr(t, strV(key));
    if (tv)
      return tv;
  } else if (tvisint(key)) {
    cTValue *tv = lj_tab_getint(t, intV(key));
    if (tv)
      return tv;
  } else if (tvisnum(key)) {
    int64_t i64;
    int32_t k;
    if (lj_num2int_check(numV(key), i64, k)) {
      cTValue *tv = lj_tab_getint(t, k);
      if (tv)
	return tv;
    } else {
      goto genlookup;  /* Else use the generic lookup. */
    }
  } else if (!tvisnil(key)) {
    Node *n;
  genlookup:
    n = hashkey(t, key);
    do {
      if (lj_obj_equal(&n->key, key))
	return &n->val;
    } while ((n = nextnode(n)));
  }
  return niltv(L);
}

/* -- Table setters ------------------------------------------------------- */

/* Insert new key into the main hash node already found by the caller. Use
** Brent's variation to optimize the chain length. The main node n was
** located with hashkey()/hashstr()/hashnum() before the caller probed the
** chain for an existing key, so a miss does not hash the key a second time.
*/
static LJ_NOINLINE TValue *lj_tab_newkey_slow(lua_State *L, GCtab *t,
					       cTValue *key, Node *n)
{
  Node *nodebase = noderef(t->node);
  Node *collide, *freenode = getfreetop(t, nodebase);
  lj_assertL(freenode >= nodebase && freenode <= nodebase+t->hmask+1,
	     "bad freenode");
  do {
    if (freenode == nodebase) {  /* No free node found? */
      rehashtab(L, t, key);  /* Rehash table. */
      return lj_tab_set(L, t, key);  /* Retry key insertion. */
    }
  } while (!tvisnil(&(--freenode)->key));
  setfreetop(t, nodebase, freenode);
  lj_assertL(freenode != &G(L)->nilnode, "store to fallback hash");
  collide = hashkey(t, &n->key);
  if (collide != n) {  /* Colliding node not the main node? */
    while (noderef(collide->next) != n)  /* Find predecessor. */
      collide = nextnode(collide);
    setmref(collide->next, freenode);  /* Relink chain. */
    /* Copy colliding node into free node and free main node. */
    freenode->val = n->val;
    freenode->key = n->key;
    freenode->next = n->next;
    setmref(n->next, NULL);
    setnilV(&n->val);
    /* Rechain pseudo-resurrected string keys with colliding hashes. */
    while (nextnode(freenode)) {
      Node *nn = nextnode(freenode);
      if (!tvisnil(&nn->val) && hashkey(t, &nn->key) == n) {
	freenode->next = nn->next;
	nn->next = n->next;
	setmref(n->next, nn);
	/*
	** Rechaining a resurrected string key creates a new dilemma:
	** Another string key may have originally been resurrected via
	** _any_ of the previous nodes as a chain anchor. Including
	** a node that had to be moved, which makes them unreachable.
	** It's not feasible to check for all previous nodes, so rechain
	** any string key that's currently in a non-main positions.
	*/
	while ((nn = nextnode(freenode))) {
	  if (!tvisnil(&nn->val)) {
	    Node *mn = hashkey(t, &nn->key);
	    if (mn != freenode && mn != nn) {
	      freenode->next = nn->next;
	      nn->next = mn->next;
	      setmref(mn->next, nn);
	    } else {
	      freenode = nn;
	    }
	  } else {
	    freenode = nn;
	  }
	}
	break;
      } else {
	freenode = nn;
      }
    }
  } else {  /* Otherwise use free node. */
    setmrefr(freenode->next, n->next);  /* Insert into chain. */
    setmref(n->next, freenode);
    n = freenode;
  }
  n->key.u64 = key->u64;
  if (LJ_UNLIKELY(tvismzero(&n->key)))
    n->key.u64 = 0;
  lj_gc_anybarriert(L, t);
  lj_assertL(tvisnil(&n->val), "new hash slot is not empty");
  return &n->val;
}

static LJ_AINLINE TValue *lj_tab_newkey_node(lua_State *L, GCtab *t,
					     cTValue *key, Node *n)
{
  if (LJ_UNLIKELY(!tvisnil(&n->val) || t->hmask == 0))
    return lj_tab_newkey_slow(L, t, key, n);
  n->key.u64 = key->u64;
  if (LJ_UNLIKELY(tvismzero(&n->key)))
    n->key.u64 = 0;
  lj_gc_anybarriert(L, t);
  lj_assertL(tvisnil(&n->val), "new hash slot is not empty");
  return &n->val;
}

#if LJ_GC64 && (LJ_TARGET_X64 || LJ_TARGET_X86)
/* Count non-nil TValues in a 2-bit-pair mask (both 32-bit lanes == -1 is
** the 64-bit all-ones nil encoding). Two TValues per byte, four per mask. */
static const uint8_t tab_nonnil4[256] = {
  4, 4, 4, 3, 4, 4, 4, 3, 4, 4, 4, 3, 3, 3, 3, 2,
  4, 4, 4, 3, 4, 4, 4, 3, 4, 4, 4, 3, 3, 3, 3, 2,
  4, 4, 4, 3, 4, 4, 4, 3, 4, 4, 4, 3, 3, 3, 3, 2,
  3, 3, 3, 2, 3, 3, 3, 2, 3, 3, 3, 2, 2, 2, 2, 1,
  4, 4, 4, 3, 4, 4, 4, 3, 4, 4, 4, 3, 3, 3, 3, 2,
  4, 4, 4, 3, 4, 4, 4, 3, 4, 4, 4, 3, 3, 3, 3, 2,
  4, 4, 4, 3, 4, 4, 4, 3, 4, 4, 4, 3, 3, 3, 3, 2,
  3, 3, 3, 2, 3, 3, 3, 2, 3, 3, 3, 2, 2, 2, 2, 1,
  4, 4, 4, 3, 4, 4, 4, 3, 4, 4, 4, 3, 3, 3, 3, 2,
  4, 4, 4, 3, 4, 4, 4, 3, 4, 4, 4, 3, 3, 3, 3, 2,
  4, 4, 4, 3, 4, 4, 4, 3, 4, 4, 4, 3, 3, 3, 3, 2,
  3, 3, 3, 2, 3, 3, 3, 2, 3, 3, 3, 2, 2, 2, 2, 1,
  3, 3, 3, 2, 3, 3, 3, 2, 3, 3, 3, 2, 2, 2, 2, 1,
  3, 3, 3, 2, 3, 3, 3, 2, 3, 3, 3, 2, 2, 2, 2, 1,
  3, 3, 3, 2, 3, 3, 3, 2, 3, 3, 3, 2, 2, 2, 2, 1,
  2, 2, 2, 1, 2, 2, 2, 1, 2, 2, 2, 1, 1, 1, 1, 0
};
#endif

/* Count non-nil array slots up to the density threshold. GC64 nil is all
** ones, so SSE2 lane tests process eight TValues per chunk (with a 4-wide tail)
** and stop as soon as the threshold is met. A zero mask means every lane is
** non-nil, which avoids the lookup-table count for dense chunks.
*/
static LJ_AINLINE uint32_t tab_count_dense(const TValue *a, uint32_t asize,
					   uint32_t need)
{
  uint32_t i = 0, cnt = 0;
#if LJ_GC64 && (LJ_TARGET_X64 || LJ_TARGET_X86)
  const __m128i ones = _mm_set1_epi32(-1);
  if (need >= 8) {
    while (i + 8 <= asize) {
      __m128i v0 = _mm_loadu_si128((const __m128i *)(const void *)(a + i));
      __m128i v1 = _mm_loadu_si128((const __m128i *)(const void *)(a + i + 2));
      __m128i v2 = _mm_loadu_si128((const __m128i *)(const void *)(a + i + 4));
      __m128i v3 = _mm_loadu_si128((const __m128i *)(const void *)(a + i + 6));
      __m128i e0 = _mm_cmpeq_epi32(v0, ones);
      __m128i e1 = _mm_cmpeq_epi32(v1, ones);
      __m128i e2 = _mm_cmpeq_epi32(v2, ones);
      __m128i e3 = _mm_cmpeq_epi32(v3, ones);
      __m128i p0 = _mm_packs_epi32(e0, e1);
      __m128i p1 = _mm_packs_epi32(e2, e3);
      uint32_t m = (uint32_t)_mm_movemask_epi8(_mm_packs_epi16(p0, p1));
      if (LJ_LIKELY(m == 0)) {
	cnt += 8;
      } else {
	cnt += tab_nonnil4[m & 0xff] + tab_nonnil4[m >> 8];
      }
      if (cnt >= need)
	return cnt;
      i += 8;
    }
  }
  while (i + 4 <= asize) {
    __m128i v0 = _mm_loadu_si128((const __m128i *)(const void *)(a + i));
    __m128i v1 = _mm_loadu_si128((const __m128i *)(const void *)(a + i + 2));
    uint32_t m0 = (uint32_t)_mm_movemask_ps(
      _mm_castsi128_ps(_mm_cmpeq_epi32(v0, ones)));
    uint32_t m1 = (uint32_t)_mm_movemask_ps(
      _mm_castsi128_ps(_mm_cmpeq_epi32(v1, ones)));
    cnt += tab_nonnil4[m0 | (m1 << 4)];
    if (cnt >= need)
      return cnt;
    i += 4;
  }
  for (; i < asize && cnt < need; i++)
    cnt += !tvisnil(&a[i]);
#elif LJ_GC64
  const uint64_t nil = ~(uint64_t)0;
  const uint64_t *w = (const uint64_t *)(const void *)a;
  while (i + 4 <= asize) {
    cnt += (w[i] != nil) + (w[i+1] != nil) +
	   (w[i+2] != nil) + (w[i+3] != nil);
    if (cnt >= need)
      return cnt;
    i += 4;
  }
  for (; i < asize && cnt < need; i++)
    cnt += (w[i] != nil);
#else
  for (; i < asize && cnt < need; i++)
    if (!tvisnil(&a[i]))
      cnt++;
#endif
  return cnt;
}

/* Grow an array-only table for a sequential integer append. This mirrors
** the bestasize() result of rehashtab() for the accepted cases: the table
** has no hash part and either is empty (keys 0..2 select asize 3) or appends
** key == asize with enough existing array entries that bestasize() keeps all
** entries and grows to (2 << fls(asize-1)) + 1. Other sparse/hash cases
** return NULL and use the regular rehash fallback.
*/
static LJ_NOINLINE TValue *tab_setint_grow(lua_State *L, GCtab *t,
					   uint32_t key)
{
  uint32_t asize = t->asize;
  uint32_t nasize;
  TValue *array, *oarray;
#if !LJ_GC64
  uint32_t i;
#endif
  if (asize == 0) {
    nasize = 3;
  } else if (key == asize) {
    if (asize == 1) {
      nasize = 3;
    } else {
      uint32_t q = lj_fls(asize - 1);
      uint32_t need = q ? (1u << (q - 1)) : 0;
      if (need) {
	TValue *a = tvref(t->array);
	if (tab_count_dense(a, asize, need) < need)
	  return NULL;
      }
      nasize = (2u << q) + 1;
    }
  } else {
    return NULL;
  }
  if (nasize > LJ_MAX_ASIZE)
    lj_err_msg(L, LJ_ERR_TABOV);
  oarray = tvref(t->array);
  if (LJ_MAX_COLOSIZE != 0 && TAB_COLO_HASARRAY(t->colo)) {
    array = lj_mem_newvec(L, nasize, TValue);
    t->colo = (int8_t)((uint8_t)t->colo | 0x80);  /* Mark as separated. */
#if LJ_GC64
    memcpy(array, oarray, (size_t)asize * sizeof(TValue));
#else
    for (i = 0; i < asize; i++)
      copyTV(L, &array[i], &oarray[i]);
#endif
  } else {
    array = (TValue *)lj_mem_realloc(L, oarray,
			asize*sizeof(TValue), nasize*sizeof(TValue));
  }
  setmref(t->array, array);
  t->asize = nasize;
#if LJ_GC64
  memset(&array[asize], 0xff, (size_t)(nasize - asize) * sizeof(TValue));
#else
  for (i = asize; i < nasize; i++)
    setnilV(&array[i]);
#endif
  return &array[key];
}

static LJ_AINLINE int tab_key2int(cTValue *key, uint32_t *kp)
{
  int32_t k;
  if (tvisint(key)) {
    k = intV(key);
  } else if (tvisnum(key)) {
    int64_t i64;
    if (!lj_num2int_cond(numV(key), i64, k, (uint32_t)i64 < LJ_MAX_ASIZE))
      return 0;
  } else {
    return 0;
  }
  if (k < 0)
    return 0;
  *kp = (uint32_t)k;
  return 1;
}

TValue *lj_tab_newkey(lua_State *L, GCtab *t, cTValue *key)
{
  if (LJ_UNLIKELY(t->hmask == 0)) {
    uint32_t k;
    if (tab_key2int(key, &k)) {
      uint32_t asize = t->asize;
      if (k == asize || (asize == 0 && k <= 2)) {
	TValue *tv = tab_setint_grow(L, t, k);
	if (tv)
	  return tv;
      }
    }
  }
  return lj_tab_newkey_node(L, t, key, hashkey(t, key));
}

static TValue *tab_setinth_slow(lua_State *L, GCtab *t, int32_t key)
{
  TValue k;
  Node *n, *p;
  k.n = (lua_Number)key;
  n = p = hashnum(t, &k);
  do {
    if (tvisnum(&p->key) && p->key.n == k.n)
      return &p->val;
  } while ((p = nextnode(p)));
  return lj_tab_newkey_node(L, t, &k, n);
}

TValue *lj_tab_setinth(lua_State *L, GCtab *t, int32_t key)
{
  if (LJ_UNLIKELY(t->hmask == 0) && key >= 0) {
    uint32_t k = (uint32_t)key;
    uint32_t asize = t->asize;
    if (k == asize || (asize == 0 && k <= 2)) {
      TValue *tv = tab_setint_grow(L, t, k);
      if (tv)
	return tv;
    }
  }
  return tab_setinth_slow(L, t, key);
}

TValue *lj_tab_setstr(lua_State *L, GCtab *t, const GCstr *key)
{
  TValue k;
  Node *n = hashstr(t, key);
  Node *p = n;
  /* Invalidate negative metamethod cache, except __metatable absence. */
  if (key == mmname_str(G(L), MM_metatable))
    t->nomm = 0;
  else
    t->nomm &= (uint8_t)NOMM_METATABLE;
  do {
    if (tvisstr(&p->key) && strV(&p->key) == key)
      return &p->val;
  } while ((p = nextnode(p)));
  setstrV(L, &k, key);
  return lj_tab_newkey_node(L, t, &k, n);
}

static TValue *tab_set_slow(lua_State *L, GCtab *t, cTValue *key)
{
  Node *n;
  if (tvisstr(key)) {
    return lj_tab_setstr(L, t, strV(key));
  }
  t->nomm &= (uint8_t)NOMM_METATABLE;  /* Invalidate fast mm cache. */
  if (tvisint(key)) {
    int32_t k = intV(key);
    return inarray(t, k) ? arrayslot(t, k) : tab_setinth_slow(L, t, k);
  } else if (tvisnum(key)) {
    int64_t i64;
    int32_t k;
    if (lj_num2int_check(numV(key), i64, k))
      return inarray(t, k) ? arrayslot(t, k) : tab_setinth_slow(L, t, k);
    if (tvisnan(key))
      lj_err_msg(L, LJ_ERR_NANIDX);
    /* Else use the generic lookup. */
  } else if (tvisnil(key)) {
    lj_err_msg(L, LJ_ERR_NILIDX);
  }
  n = hashkey(t, key);
  {
    Node *p = n;
    do {
      if (lj_obj_equal(&p->key, key))
	return &p->val;
    } while ((p = nextnode(p)));
  }
  return lj_tab_newkey_node(L, t, key, n);
}

TValue *lj_tab_set(lua_State *L, GCtab *t, cTValue *key)
{
  Node *n;
  if (tvisstr(key)) {
    return lj_tab_setstr(L, t, strV(key));
  }
  t->nomm &= (uint8_t)NOMM_METATABLE;  /* Invalidate fast mm cache. */
  if (tvisint(key)) {
    return lj_tab_setint(L, t, intV(key));
  } else if (tvisnum(key)) {
    int64_t i64;
    int32_t k;
    if (lj_num2int_check(numV(key), i64, k))
      return lj_tab_setint(L, t, k);
    if (tvisnan(key))
      lj_err_msg(L, LJ_ERR_NANIDX);
    /* Else use the generic lookup. */
  } else if (tvisnil(key)) {
    lj_err_msg(L, LJ_ERR_NILIDX);
  }
  n = hashkey(t, key);
  {
    Node *p = n;
    do {
      if (lj_obj_equal(&p->key, key))
	return &p->val;
    } while ((p = nextnode(p)));
  }
  return lj_tab_newkey_node(L, t, key, n);
}

/* -- Table traversal ----------------------------------------------------- */

/* Table traversal indexes:
**
** Array key index: [0 .. t->asize-1]
** Hash key index:  [t->asize .. t->asize+t->hmask]
** Invalid key:     ~0
*/

/* Get the successor traversal index of a key. */
static LJ_AINLINE uint32_t tab_keyindex(GCtab *t, cTValue *key)
{
  TValue tmp;
  if (tvisint(key)) {
    int32_t k = intV(key);
    if ((uint32_t)k < t->asize)
      return (uint32_t)k + 1;
    setnumV(&tmp, (lua_Number)k);
    key = &tmp;
  } else if (tvisnum(key)) {
    int64_t i64;
    int32_t k;
    if (lj_num2int_cond(numV(key), i64, k, (uint32_t)i64 < t->asize))
      return (uint32_t)k + 1;
  }
  if (!tvisnil(key)) {
    Node *n = hashkey(t, key);
    do {
      if (lj_obj_equal(&n->key, key))
	return t->asize + (uint32_t)((n+1) - noderef(t->node));
    } while ((n = nextnode(n)));
    if (key->u32.hi == LJ_KEYINDEX)  /* Despecialized ITERN while running. */
      return key->u32.lo;
    return ~0u;  /* Invalid key to next. */
  }
  return 0;  /* A nil key starts the traversal. */
}

uint32_t LJ_FASTCALL lj_tab_keyindex(GCtab *t, cTValue *key)
{
  return tab_keyindex(t, key);
}

/* Fused keyindex + next for the JIT. The input key is in tv[0] and the
** result pair overwrites it ([0] = value, [1] = key), with two TValues
** reserved by the TMPREF OUT2 at the call site.
*/
TValue * LJ_FASTCALL lj_tab_next_tv(GCtab *t, TValue *tv)
{
  TValue key = tv[0];
  uint32_t idx;
  if (tvisnum(&key)) {
    lua_Number n = numV(&key);
    if (LJ_LIKELY(n >= 0.0 && n < (lua_Number)t->asize)) {
      int32_t k = (int32_t)n;
      if (LJ_LIKELY((lua_Number)k == n)) {
	idx = (uint32_t)k + 1;
      } else {
	idx = tab_keyindex(t, &key);
      }
    } else {
      idx = tab_keyindex(t, &key);
    }
  } else if (tvisstr(&key)) {
    GCstr *ks = strV(&key);
    Node *n = hashstr(t, ks);
    do {
      if (tvisstr(&n->key) && strV(&n->key) == ks) {
	idx = t->asize + (uint32_t)((n+1) - noderef(t->node));
	goto traverse;
      }
    } while ((n = nextnode(n)));
    idx = ~0u;
  } else {
    idx = tab_keyindex(t, &key);
  }
traverse:
  for (; idx < t->asize; idx++) {
    cTValue *a = arrayslot(t, idx);
    if (LJ_LIKELY(!tvisnil(a))) {
      tv[0] = *a;
      setintV(&tv[1], (int32_t)idx);
      return tv;
    }
  }
  idx -= t->asize;
  for (; idx <= t->hmask; idx++) {
    Node *n = &noderef(t->node)[idx];
    if (!tvisnil(&n->val)) {
      tv[0] = n->val;
      tv[1] = n->key;
      return tv;
    }
  }
  setnilV(&tv[1]);
  return tv;
}

/* Get the next key/value pair of a table traversal. */
int lj_tab_next(GCtab *t, cTValue *key, TValue *o)
{
  uint32_t idx = lj_tab_keyindex(t, key);  /* Find successor index of key. */
  /* First traverse the array part. */
  for (; idx < t->asize; idx++) {
    cTValue *a = arrayslot(t, idx);
    if (LJ_LIKELY(!tvisnil(a))) {
      setintV(o, idx);
      o[1] = *a;
      return 1;
    }
  }
  idx -= t->asize;
  /* Then traverse the hash part. */
  for (; idx <= t->hmask; idx++) {
    Node *n = &noderef(t->node)[idx];
    if (!tvisnil(&n->val)) {
      o[0] = n->key;
      o[1] = n->val;
      return 1;
    }
  }
  return (int32_t)idx < 0 ? -1 : 0;  /* Invalid key or end of traversal. */
}

/* -- Table length calculation -------------------------------------------- */

/* Compute table length. Slow path with mixed array/hash lookups. */
LJ_NOINLINE static MSize tab_len_slow(GCtab *t, size_t hi)
{
  cTValue *tv;
  size_t lo = hi;
  hi++;
  /* Widening search for an upper bound. */
  while ((tv = lj_tab_getint(t, (int32_t)hi)) && !tvisnil(tv)) {
    lo = hi;
    hi += hi;
    if (hi > (size_t)(0x7fffffff - 2)) {  /* Punt and do a linear search. */
      lo = 1;
      while ((tv = lj_tab_getint(t, (int32_t)lo)) && !tvisnil(tv)) lo++;
      return (MSize)(lo - 1);
    }
  }
  /* Binary search to find a non-nil to nil transition. */
  while (hi - lo > 1) {
    size_t mid = (lo+hi) >> 1;
    cTValue *tvb = lj_tab_getint(t, (int32_t)mid);
    if (tvb && !tvisnil(tvb)) lo = mid; else hi = mid;
  }
  return (MSize)lo;
}

/* Compute table length. Fast path. */
MSize LJ_FASTCALL lj_tab_len(GCtab *t)
{
  size_t asize = (size_t)t->asize;
  size_t hi = asize;
  size_t hint = (size_t)t->lenhint;
  if (hi) hi--;
  /* Tables usually change by one element at the border between two length
  ** queries (t[#t+1] = v or t[#t] = nil). Validate the cached border and its
  ** immediate neighbours from one set of slot loads before falling back to a
  ** binary search. A hit always yields a real border, even if the table
  ** changed in the meantime. A non-nil cached border can only shift forward
  ** (hint-1 cannot be a border when t[hint] is non-nil), and a nil slot only
  ** needs the predecessor to validate the backward shift.
  */
  if (LJ_LIKELY(hint < asize)) {
    cTValue *a = arrayslot(t, hint);
    if (!tvisnil(a)) {
      if (LJ_LIKELY(hint < hi)) {
	if (tvisnil(a+1))
	  return (MSize)hint;
	if (hint+1 < hi) {
	  if (tvisnil(a+2)) {
	    t->lenhint = (MSize)(hint+1);
	    return (MSize)(hint+1);
	  }
	} else if (t->hmask == 0) {
	  t->lenhint = (MSize)(hint+1);
	  return (MSize)(hint+1);
	}
      } else if (t->hmask == 0) {
	return (MSize)hint;
      }
    } else if (hint > 0 && !tvisnil(a-1)) {
      t->lenhint = (MSize)(hint-1);
      return (MSize)(hint-1);
    } else if (hint < hi && !tvisnil(a+1) &&
	       (hint+1 < hi ? tvisnil(a+2) : t->hmask == 0)) {
      t->lenhint = (MSize)(hint+1);
      return (MSize)(hint+1);
    }
  } else if (hint == asize && asize > 0) {
    /* One past the last slot: the predecessor may still be the border. */
    if (!tvisnil(arrayslot(t, hi)) && t->hmask == 0) {
      t->lenhint = (MSize)hi;
      return (MSize)hi;
    }
  }
  /* In a growing array the last array element is very likely nil. */
  if (hi > 0 && LJ_LIKELY(tvisnil(arrayslot(t, hi)))) {
    /* Binary search to find a non-nil to nil transition in the array. */
    size_t lo = 0;
    while (hi - lo > 1) {
      size_t mid = (lo+hi) >> 1;
      if (tvisnil(arrayslot(t, mid))) hi = mid; else lo = mid;
    }
    t->lenhint = (MSize)lo;
    return (MSize)lo;
  }
  /* Without a hash part, there's an implicit nil after the last element. */
  if (!t->hmask) {
    t->lenhint = (MSize)hi;
    return (MSize)hi;
  }
  return tab_len_slow(t, hi);
}

#if LJ_HASJIT
/* Verify hinted table length or compute it. Keep the hot validation path in a
** single fetch line, since JIT traces call it in tight append loops, and record
** the validated border so later unhinted #t queries can reuse it.
*/
#if defined(__GNUC__) || defined(__clang__)
LJ_ALIGN(64)
#endif
MSize LJ_FASTCALL lj_tab_len_hint(GCtab *t, size_t hint)
{
  size_t asize = (size_t)t->asize;
  cTValue *tv = arrayslot(t, hint);
  if (LJ_LIKELY(hint+1 < asize)) {
    if (LJ_LIKELY(!tvisnil(tv) && tvisnil(tv+1))) {
      t->lenhint = (MSize)hint;
      return (MSize)hint;
    }
  } else if (hint+1 <= asize && LJ_LIKELY(t->hmask == 0) && !tvisnil(tv)) {
    t->lenhint = (MSize)hint;
    return (MSize)hint;
  }
  return lj_tab_len(t);
}
#endif

