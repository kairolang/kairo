/* fault_fw_armrv_uefi.k: a fault in the firmware's own code, and a fault
 * in the image with a stack pointer nothing maps. */
#include <Uefi.h>

/* a store through boot services: the fault's pc is the firmware's */
void fw_fault(EFI_SYSTEM_TABLE *st) { st->BootServices->SetMem((void *)0xdead000000000000ull, 64, 0); }

/* a load through sp itself, after sp is pointed where no page is */
void bad_sp_fault(void) {
#if defined(__aarch64__)
    __asm__ volatile("mov x9, #0xdead000000000000\n  mov sp, x9\n  ldr x9, [sp]" ::: "x9", "memory");
#elif defined(__riscv)
    __asm__ volatile("li t0, 0xdead000000000000\n  mv sp, t0\n  ld t0, 0(sp)" ::: "t0", "memory");
#endif
}
