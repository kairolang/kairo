/* C halves of threads_program.k's SUITE and X87 cases (no RUN line). */
#include <stddef.h>

/* A thread-local aligned to 64: each thread's copy keeps the alignment. */
_Alignas(64) __thread unsigned char threads_tls64[64];

size_t threads_tls64_addr(void) {
    threads_tls64[0] += 1;
    return (size_t)threads_tls64;
}

/* A leaf whose locals live under the stack pointer, in the red zone on
 * x86_64: the timer's interrupt must not write there. Returns how many
 * reads did not see what the loop wrote. */
long long threads_redzone_leaf(long long n) {
    volatile long long a[14];
    long long          bad = 0;
    for (long long i = 0; i < n; ++i) {
        for (int j = 0; j < 14; ++j) {
            a[j] = i * 31 + j;
        }
        for (int j = 0; j < 14; ++j) {
            if (a[j] != i * 31 + j) {
                ++bad;
            }
        }
    }
    return bad;
}

/* Adds 1 to a sum kept on the x87 register stack, n times, all in one asm
 * block so no optimisation level spills it: a switch that does not keep the
 * x87 state hands the other thread's registers back, and the sum is wrong.
 * x87 is the float unit of long double on every x86 build, and of float
 * and double on i686 without SSE. x86 only (the X87 case). */
#if defined(__i386__) || defined(__x86_64__)
long long threads_x87_count(int n) {
    long long out;
    __asm__ volatile("fldz\n"
                     "fld1\n"
                     "1:\n"
                     "fadd %%st, %%st(1)\n"
                     "dec %%ecx\n"
                     "jnz 1b\n"
                     "fstp %%st(0)\n"
                     "fistpll %0\n"
                     : "=m"(out), "+c"(n)
                     :
                     : "memory", "st", "st(1)");
    return out;
}
#endif
