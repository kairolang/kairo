/* What boot_drive_unknown_run.k read, on COM1: no prelude slices are
 * needed, so the --freestanding build prints the same way. */
static void put(const char *s) {
    for (; *s; ++s) {
        __asm__ volatile("outb %0, %1" ::"a"((unsigned char)*s), "Nd"((unsigned short)0x3F8));
    }
}

static void hex(unsigned char v) {
    char t[4] = {"0123456789abcdef"[v >> 4], "0123456789abcdef"[v & 15], ' ', 0};
    put(t);
}

void boot_drive_report(unsigned char drive, unsigned char part) {
    put("boot drive ");
    hex(drive);
    put("partition ");
    hex(part);
    put("\nunknown done\n");
}
