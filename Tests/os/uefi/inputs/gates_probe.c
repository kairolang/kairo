/* Prints the IDT and GDT registers and the handlers of vectors 0, 6, 13
 * and 14 on the serial port: the firmware's own, since the probe is built
 * --freestanding and has no start code to replace them (return_shell). */
#include <stddef.h>
#include <stdint.h>

void os_x86_say(const unsigned char *msg, size_t len);

struct __attribute__((packed)) dtr {
    uint16_t  limit;
    uintptr_t base;
};

static size_t hex(unsigned char *o, uint64_t v) {
    for (int i = 0; i < 16; ++i) {
        o[i] = "0123456789abcdef"[(v >> (60 - 4 * i)) & 15];
    }
    return 16;
}

void gates_probe(void) {
    struct dtr idt, gdt;
    __asm__ volatile("sidt %0" : "=m"(idt));
    __asm__ volatile("sgdt %0" : "=m"(gdt));
    unsigned char line[160];
    size_t        n = 0;
    static const char head[] = "gates:";
    for (size_t i = 0; i < sizeof head - 1; ++i) {
        line[n++] = (unsigned char)head[i];
    }
    uint64_t vals[] = {idt.base, idt.limit, gdt.base, gdt.limit, 0, 0, 0, 0};
    static const int vec[] = {0, 6, 13, 14};
    for (int k = 0; k < 4; ++k) {
        const uint8_t *g = (const uint8_t *)idt.base + 16 * vec[k];
        vals[4 + k] = (uint64_t)(g[0] | g[1] << 8) | (uint64_t)(g[6] | g[7] << 8) << 16
                    | (uint64_t)(g[8] | g[9] << 8 | g[10] << 16 | (uint32_t)g[11] << 24) << 32;
    }
    for (int k = 0; k < 8; ++k) {
        line[n++] = ' ';
        n += hex(line + n, vals[k]);
    }
    line[n++] = '\n';
    os_x86_say(line, n);
}
