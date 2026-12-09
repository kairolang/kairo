/* threads_program.k's EBS case on aarch64 and riscv64 UEFI (no RUN line):
 * after ExitBootServices the firmware's console is gone, so the result is
 * written to QEMU virt's UART directly, which the firmware left mapped one
 * to one: the PL011 at 0x09000000 on aarch64, the 16550 at 0x10000000 on
 * riscv64. */
#include <stddef.h>

void threads_uart_say(const unsigned char *msg, size_t len) {
    for (size_t i = 0; i < len; ++i) {
#if defined(__aarch64__)
        volatile unsigned int *pl011 = (volatile unsigned int *)0x09000000;
        while (pl011[6] & (1u << 5)) { /* FR.TXFF */
        }
        pl011[0] = msg[i];
#elif defined(__riscv)
        volatile unsigned char *uart = (volatile unsigned char *)0x10000000;
        while (!(uart[5] & 0x20)) { /* LSR.THRE */
        }
        uart[0] = msg[i];
#else
        (void)msg;
#endif
    }
}
