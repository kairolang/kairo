/* Pointers to a C integer alias in every position: on x86_64 Linux u64 is
   `unsigned long`, so `unsigned long long` is the alias of its width. */
typedef unsigned long long ULL;
typedef unsigned long UL;
typedef void (*fill_fn)(ULL *out, ULL add);

static void fill_impl(ULL *out, ULL add) { *out += add; }

static ULL g_cell = 7;
static ULL *get_cell(void) { return &g_cell; }

struct Box {
    ULL    *p;
    UL     *q;
    fill_fn fill;
    ULL     v;
};

static struct Box make_box(void) {
    struct Box b = { 0, 0, fill_impl, 3 };
    return b;
}
