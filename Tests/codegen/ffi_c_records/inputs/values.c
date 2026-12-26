typedef struct { float x, y; } Point;
typedef struct { int a, b; } Pair;
typedef struct { long long a, b, c; } Triple;
typedef Pair (*pair_fn)(Pair, int);

static int cell = 7;

float c_sum(Point p) { return p.x + p.y; }
Point c_swap(Point p) { Point r = { p.y, p.x }; return r; }
Pair c_pair(int a) { Pair r = { a, a + 1 }; return r; }
Triple c_triple(long long a) { Triple r = { a, a + 1, a + 2 }; return r; }
int *c_cell(int yes) { return yes ? &cell : 0; }
Pair c_add(Pair v, int n) { Pair r = { v.a + n, v.b + n }; return r; }

pair_fn c_give(void) { return c_add; }
int c_is_add(pair_fn f) { return f == c_add; }
int c_call(pair_fn f) {
    Pair v = { 1, 2 };
    Pair r = f(v, 10);
    return r.a == 11 && r.b == 12;
}

int c_maybe(pair_fn f) { return f ? c_call(f) : 0; }
pair_fn c_give_maybe(int yes) { return yes ? c_add : 0; }

typedef struct { pair_fn add; } Ops;
static Ops ops = { c_add };
Ops *c_ops(void) { return &ops; }
Ops *c_cells(void) { return &ops; }
Ops *c_steps(void) { return &ops; }
int c_use(Ops *o) { return c_call(o->add); }

Pair k_pair(int a);
Point k_swap(Point p);
int *k_cell(int *p);
int c_calls_kairo(void) {
    Pair r = k_pair(5);
    Point p = { 1.5f, 2.5f };
    Point s = k_swap(p);
    return r.a == 5 && r.b == 6 && s.x == 2.5f && s.y == 1.5f && k_cell(&cell) == &cell && !k_cell(0);
}
