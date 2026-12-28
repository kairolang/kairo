#pragma once
typedef int (*cbk)(int);
typedef void (*installer)(cbk);
typedef cbk (*getter)(const char *);
struct vt {
    cbk act;
    cbk tab[3];
    cbk *list;
};
struct pair {
    cbk a;
    cbk b;
};
struct loader {
    cbk (*get)(const char *);
};
static inline int twice_c(int x) { return 2 * x; }
static cbk g_ops[3] = {twice_c, twice_c, twice_c};
static inline cbk *ops_ptr(void) { return g_ops; }
static inline int get_op(cbk *out) {
    *out = twice_c;
    return 0;
}
static inline int apply(cbk f, int x) { return f(x); }
static inline int apply_list(cbk *l, int n, int x) {
    int s = 0;
    for (int i = 0; i < n; i++) s += l[i](x);
    return s;
}
static inline int apply_pair(const struct pair *p) { return p->a(1) + p->b(2); }
static inline void install(installer i) { i(twice_c); }
static inline int with_getter(getter g) { return g("a")(5); }
static inline cbk echo(cbk f) { return f; }
static inline int maybe(cbk f) { return f ? f(1) : -1; }
static inline cbk loader_get(const char *n) {
    (void)n;
    return twice_c;
}
static inline struct loader make_loader(void) {
    struct loader l = {loader_get};
    return l;
}
static inline struct vt make(void) {
    struct vt v = {twice_c, {twice_c, twice_c, twice_c}, g_ops};
    return v;
}
int declared_here(cbk f);
int declared_out(cbk f);
int declared_out(cbk f) { return f(3); }
