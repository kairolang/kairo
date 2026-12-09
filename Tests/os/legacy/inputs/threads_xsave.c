/* Turns XSAVE on before the scheduler's first thread (no RUN line; used by
 * threads_vector_run.k): CR4.OSXSAVE and XCR0 with x87, SSE and, where the
 * processor has it, AVX. The start code leaves XSAVE off, so the
 * scheduler would otherwise save state with FXSAVE. Returns 1 when on. */
int threads_enable_xsave(void) {
    unsigned int a, b, c, d;
    __asm__ volatile("cpuid" : "=a"(a), "=b"(b), "=c"(c), "=d"(d) : "a"(1), "c"(0));
    if (!(c & (1u << 26))) {
        return 0;
    }
    unsigned long cr4;
    __asm__ volatile("mov %%cr4, %0" : "=r"(cr4));
    __asm__ volatile("mov %0, %%cr4" ::"r"(cr4 | (1ul << 18)));
    unsigned int xcr0 = 3 | ((c & (1u << 28)) ? 4 : 0);
    __asm__ volatile("xsetbv" ::"c"(0), "a"(xcr0), "d"(0));
    return 1;
}
