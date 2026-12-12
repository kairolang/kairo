/* C half of threads_smp_program.k (no RUN line): which core the caller runs
 * on, as the processor reports it, so the test does not take the
 * scheduler's word for it. */

/* The APIC id of the calling core: CPUID leaf 0Bh's x2APIC id where the
 * leaf exists, else leaf 1's 8-bit id. */
unsigned int threads_apic_id(void) {
    unsigned int a, b, c, d;
    __asm__ volatile("cpuid" : "=a"(a), "=b"(b), "=c"(c), "=d"(d) : "a"(0), "c"(0));
    if (a >= 0xB) {
        __asm__ volatile("cpuid" : "=a"(a), "=b"(b), "=c"(c), "=d"(d) : "a"(0xB), "c"(0));
        if (b) {
            return d;
        }
    }
    __asm__ volatile("cpuid" : "=a"(a), "=b"(b), "=c"(c), "=d"(d) : "a"(1), "c"(0));
    return b >> 24;
}
