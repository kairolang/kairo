/* argv[1] picks one failure of Lib/rt/check_fail.c. With -DTEST_HANDLER the
 * program has a crash handler, which prints what it is given. */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

void   kairo_rt_index_fail(size_t i, _Bool neg, size_t n);
void   kairo_rt_array_fail(const char *t0, size_t x, _Bool neg, const char *t1, size_t y, const char *t2);
size_t kairo_rt_array_bytes(size_t len, size_t size);
void   kairo_rt_assert_fail(const unsigned char *at, size_t at_len, const unsigned char *msg, size_t msg_len);

#define U(s) ((const unsigned char *)(s))

static unsigned char long_at[5000], long_msg[5000];

#ifdef TEST_HANDLER
static const unsigned char *outer;

__attribute__((noreturn)) void kairo_crash_handler(const unsigned char *msg, size_t len, int code) {
    char head[64];
    int  k = snprintf(head, sizeof(head), "handler %d %zu [", code, len);
    (void)!write(2, head, (size_t)k);
    (void)!write(2, msg, len);
    (void)!write(2, "]\n", 2);
    if (!outer && len == 12) {
        /* an assert that fails inside the handler: the outer text stays */
        outer = msg;
        kairo_rt_assert_fail(U("inner"), 5, U("lost"), 4);
    }

    if (outer) {
        (void)!write(2, outer, 12);
        (void)!write(2, "\n", 1);
    }

    _exit(code);
}
#endif

int main(int argc, char **argv) {
    const char *c = argc > 1 ? argv[1] : "";
    memset(long_at, 'a', sizeof(long_at));
    memset(long_msg, 'm', sizeof(long_msg));
    if (!strcmp(c, "index")) kairo_rt_index_fail(7, 0, 4);
    if (!strcmp(c, "negative")) kairo_rt_index_fail((size_t)-3, 1, 4);
    if (!strcmp(c, "zero")) kairo_rt_index_fail(0, 0, 0);
    if (!strcmp(c, "tens")) kairo_rt_index_fail(1000000, 0, 999999);
    if (!strcmp(c, "widest")) kairo_rt_index_fail((size_t)INTPTR_MIN, 1, SIZE_MAX);
    if (!strcmp(c, "length")) kairo_rt_array_fail("array length ", 5, 1, "", 0, " is negative");
    if (!strcmp(c, "bytes")) {
        printf("%zu %zu\n", kairo_rt_array_bytes(3, 8), kairo_rt_array_bytes(0, SIZE_MAX));
        fflush(stdout);
        kairo_rt_array_bytes(SIZE_MAX, 2);
    }

    if (!strcmp(c, "long-text")) kairo_rt_array_fail((const char *)long_msg, 1, 0, "", 0, "");
    if (!strcmp(c, "assert")) kairo_rt_assert_fail(U("here: assert n"), 14, U("value was 3"), 11);
    if (!strcmp(c, "assert-empty")) kairo_rt_assert_fail(U("here: assert n"), 14, 0, 0);
    if (!strcmp(c, "assert-cut")) kairo_rt_assert_fail(long_at, 100, long_msg, sizeof(long_msg));
    if (!strcmp(c, "assert-long-at")) kairo_rt_assert_fail(long_at, sizeof(long_at), U("x"), 1);
    if (!strcmp(c, "assert-full")) kairo_rt_assert_fail(long_at, 4094, U("x"), 1);
    if (!strcmp(c, "assert-nested")) kairo_rt_assert_fail(U("outer"), 5, U("first"), 5);
    return 2;
}
