/* Puts the float unit in a state no start code may leave it in (flush to
 * zero, round toward zero, an x87 control word of 53 bits), runs
 * os_float_env_default, and reads the registers back. Returns 0 when they
 * hold IEEE's default, else the register's value (never 0 for a failure). */
#include "../../../Lib/os/include/float_env.h"

unsigned long float_env_poisoned(void) {
#if defined(__x86_64__) || defined(__i386__)
    unsigned short bad_cw = 0x0E7F; /* 53 bits, round toward zero */
    __asm__ volatile("fldcw %0" ::"m"(bad_cw));
#if defined(__SSE__)
    unsigned int bad_csr = 0xFFC0; /* FZ, RZ, DAZ */
    __asm__ volatile("ldmxcsr %0" ::"m"(bad_csr));
#endif
    os_float_env_default();
    unsigned short cw;
    __asm__ volatile("fnstcw %0" : "=m"(cw));
    if (cw != 0x037F) {
        return cw ? cw : 1;
    }
#if defined(__SSE__)
    unsigned int csr;
    __asm__ volatile("stmxcsr %0" : "=m"(csr));
    if (csr != 0x1F80) {
        return csr ? csr : 1;
    }
#endif
    return 0;
#elif defined(__aarch64__)
    __asm__ volatile("msr fpcr, %0" ::"r"(0x03C00000ul)); /* DN, FZ, RZ */
    os_float_env_default();
    unsigned long fpcr;
    __asm__ volatile("mrs %0, fpcr" : "=r"(fpcr));
    return fpcr;
#elif defined(__riscv) && defined(__riscv_flen)
    __asm__ volatile("csrw fcsr, %0" ::"r"(0x20ul)); /* frm: toward zero */
    os_float_env_default();
    unsigned long fcsr;
    __asm__ volatile("csrr %0, fcsr" : "=r"(fcsr));
    return fcsr;
#elif defined(__loongarch__) && defined(__loongarch_frlen) && __loongarch_frlen
    __asm__ volatile("movgr2fcsr $fcsr0, %0" ::"r"(0x100ul)); /* RM: toward zero */
    os_float_env_default();
    unsigned long fcsr;
    __asm__ volatile("movfcsr2gr %0, $fcsr0" : "=r"(fcsr));
    return fcsr;
#else
    return 0;
#endif
}
