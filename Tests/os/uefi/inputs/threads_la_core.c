/* threads_smp_program.k's C half on loongarch64 (no RUN line; used by
 * ../threads_smp_loongarch64_uefi.k): the core the caller runs on, as the
 * processor reports it (CSR CPUID's core id), so the test does not take the
 * scheduler's word for it. */

unsigned int threads_apic_id(void) {
    unsigned long id;
    __asm__ volatile("csrrd %0, 0x20" : "=r"(id));
    return (unsigned int)(id & 0x1FF);
}
