/* C half of ../../uefi/inputs/threads_late_program.k on x86 with no firmware
 * (no RUN line): the page at 0x8000, which the scheduler borrows to start the
 * other cores from. */
#include <stdint.h>

#define PAGE ((volatile uint32_t *)0x8000)

void late_page_fill(void) {
    for (uint32_t i = 0; i < 1024; ++i) {
        PAGE[i] = i * 0x9E3779B9u;
    }
}

uint32_t late_page_kept(void) {
    uint32_t n = 0;
    for (uint32_t i = 0; i < 1024; ++i) {
        n += PAGE[i] == i * 0x9E3779B9u;
    }
    return n;
}
