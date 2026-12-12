/* Puts the boot core's local APIC in xAPIC mode (no RUN line; used by
 * threads_cores_run.k): firmware that finds an APIC id above 254 leaves
 * x2APIC on, and QEMU gives no id above 254 to a core without it. The mode
 * changes through disabled: x2APIC cannot go straight to xAPIC. Returns 1
 * when it was on. */
int threads_leave_x2apic(void) {
    unsigned int lo, hi;
    __asm__ volatile("rdmsr" : "=a"(lo), "=d"(hi) : "c"(0x1B));
    if (!(lo & (1u << 10))) {
        return 0;
    }
    unsigned int off = lo & ~(3u << 10);
    __asm__ volatile("wrmsr" ::"c"(0x1B), "a"(off), "d"(hi));
    __asm__ volatile("wrmsr" ::"c"(0x1B), "a"(off | (1u << 11)), "d"(hi));
    return 1;
}
