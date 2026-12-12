/* multiboot64_run.k's KMAIN case (no RUN line): a --freestanding kernel has
 * no os runtime, so the line goes straight to COM1. */
static void mb64_say(const char *s) {
    for (; *s; ++s) {
        __asm__ volatile("outb %0, %1" ::"a"(*s), "Nd"((unsigned short)0x3F8));
    }
}

void mb64_report(unsigned int magic) {
    mb64_say(magic == 0x2BADB002u || magic == 0x36D76289u ? "kmain: Multiboot magic\n" : "kmain: wrong magic\n");
}
