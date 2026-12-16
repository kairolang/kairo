/* Corpus for runtime_stack_rt_tiers.k: the global allocator's C ABI and
 * memset for a link with no builtin library to supply them. Header-free. The
 * program never takes the heap path at link time this test checks, so the
 * allocator only has to exist. */
typedef __SIZE_TYPE__ kairo_test_size;

unsigned char *kairo_global_alloc(kairo_test_size size, kairo_test_size align) {
    (void)size;
    (void)align;
    return 0;
}

void kairo_global_free(unsigned char *p, kairo_test_size size, kairo_test_size align) {
    (void)p;
    (void)size;
    (void)align;
}

void *memset(void *p, int c, kairo_test_size n) {
    unsigned char *q = p;
    while (n--) {
        *q++ = (unsigned char)c;
    }

    return p;
}
