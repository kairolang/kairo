/* C half of threads16_program.k's EXIT case (no RUN line): the state a
 * 16-bit program's threads change and must give back to the BIOS, read
 * the same way before the first thread and after the scheduler's end. */

#include <stdint.h>

/* the IVT entries of 08h, 02h, 60h-62h and FFh, the local APIC's base
 * MSR, and in xAPIC mode (the BIOS's) its SVR, TPR, LVT0, LVT1 and LVT
 * timer, through its page above 1 MiB, which unreal mode reaches */
static void threads16_state(uint32_t *s) {
    static const uint8_t vecs[6] = {0x08, 0x02, 0x60, 0x61, 0x62, 0xFF};
    for (int i = 0; i < 6; ++i) {
        s[i] = *(volatile uint32_t *)(uintptr_t)(vecs[i] * 4u);
    }
    uint32_t a, b, c, d, lo, hi;
    __asm__ volatile("cpuid" : "=a"(a), "=b"(b), "=c"(c), "=d"(d) : "a"(1), "c"(0));
    for (int i = 6; i < 12; ++i) {
        s[i] = 0;
    }
    if (!(d & (1u << 9))) {
        return;
    }
    __asm__ volatile("rdmsr" : "=a"(lo), "=d"(hi) : "c"(0x1B));
    s[6] = lo;
    if ((lo & 0xC00) == 0x800) {
        volatile uint32_t *p = (volatile uint32_t *)(uintptr_t)(lo & 0xFFFFF000u);
        s[7]                 = p[0xF0 / 4];
        s[8]                 = p[0x80 / 4];
        s[9]                 = p[0x350 / 4];
        s[10]                = p[0x360 / 4];
        s[11]                = p[0x320 / 4];
    }
}

static uint32_t before[12];

void threads16_state_save(void) { threads16_state(before); }

/* the index of the first that differs, or -1 */
int threads16_state_diff(void) {
    uint32_t now[12];
    threads16_state(now);
    for (int i = 0; i < 12; ++i) {
        if (now[i] != before[i]) {
            return i;
        }
    }
    return -1;
}
