/* C half of threads_cores_program.k (no RUN line): which core the caller
 * runs on. aarch64: MPIDR_EL1's Aff0, as the processor reports it (QEMU's
 * virt board numbers its cores 0 up). riscv64 has no hart id readable in
 * supervisor mode: the scheduler's index of the core, which it took from
 * the hart the SBI firmware started. */
#include <stdint.h>

uint32_t os_thread_core(void);
uint32_t os_thread_cores(void);

uint32_t cores_here(void) {
#if defined(__aarch64__)
    uint64_t m;
    __asm__ volatile("mrs %0, mpidr_el1" : "=r"(m));
    return (uint32_t)(m & 0xFF);
#else
    return os_thread_core();
#endif
}

uint32_t cores_online(void) { return os_thread_cores(); }
