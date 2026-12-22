/* Names every function of Lib/rt/check_fail.c; rt_checks(0) calls none. */
typedef __SIZE_TYPE__ size_type;

void      kairo_rt_index_fail(size_type i, _Bool neg, size_type n);
void      kairo_rt_array_fail(const char *t0, size_type x, _Bool neg, const char *t1, size_type y, const char *t2);
size_type kairo_rt_array_bytes(size_type len, size_type size);
void      kairo_rt_assert_fail(const unsigned char *at, size_type at_len, const unsigned char *msg, size_type msg_len);

int rt_checks(int n) {
    if (n) {
        kairo_rt_index_fail(n, 0, n);
        kairo_rt_array_fail("", n, 0, "", n, "");
        kairo_rt_assert_fail(0, 0, 0, 0);
        return (int)kairo_rt_array_bytes(n, n);
    }

    return 0;
}
