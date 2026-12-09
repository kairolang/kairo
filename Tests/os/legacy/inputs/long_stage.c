/* The 32-bit Multiboot stage that runs an x86_64 flat image (no RUN line;
 * built by the x86_64 run tests with --freestanding --image=multiboot2
 * --entry stage_main). QEMU's -kernel loads only 32-bit kernels; this one
 * takes the flat image from the first Multiboot module (-initrd), copies it
 * to STAGE_BASE (the image's --image-base), maps the low 4 GiB one to one
 * with 2 MiB pages, turns SSE and long mode on, and jumps to the image's
 * first byte with the Multiboot magic and information address in the first
 * two argument registers, as a 64-bit loader would. A module command line
 * with the word "nomap" after the file passes 0 for both instead: an image that is told nothing and
 * has StaticHeap's static buffer alone. */

typedef unsigned int       u32;
typedef unsigned long long u64;

#define STAGE_BASE 0x400000u

static u64 pml4[512] __attribute__((aligned(4096)));
static u64 pdpt[512] __attribute__((aligned(4096)));
static u64 pd[4][512] __attribute__((aligned(4096)));
static u64 gdt[3] = {0, 0x00AF9A000000FFFFull, 0x00CF92000000FFFFull}; /* null, 64-bit code, data */
static unsigned char stack64[16384] __attribute__((aligned(16)));
u32                  stage_sp;

static void say(const char *s) {
    for (; *s; ++s) {
        __asm__ volatile("outb %0, %1" ::"a"(*s), "Nd"((unsigned short)0x3F8));
    }
}

static u32 rd(u32 at) { return *(volatile u32 *)at; }

void stage_main(u32 magic, u32 info) {
    if (magic != 0x2BADB002u || !(rd(info) & (1u << 3)) || rd(info + 20) == 0) {
        say("long_stage: no module\n");
        for (;;) {
            __asm__ volatile("cli; hlt");
        }
    }
    u32            mod = rd(info + 24);
    unsigned char *src = (unsigned char *)rd(mod), *dst = (unsigned char *)STAGE_BASE;
    u32            len = rd(mod + 4) - rd(mod);
    /* QEMU's module string is the whole -initrd argument, the file first */
    for (const char *c = (const char *)rd(mod + 8); c && *c; ++c) {
        if (c[0] == ' ' && c[1] == 'n' && c[2] == 'o' && c[3] == 'm' && c[4] == 'a' && c[5] == 'p') {
            magic = 0;
            info  = 0;
        }
    }
    if (dst < src) {
        for (u32 i = 0; i < len; ++i) {
            dst[i] = src[i];
        }
    } else {
        while (len--) {
            dst[len] = src[len];
        }
    }
    for (u32 g = 0; g < 4; ++g) {
        pdpt[g] = (u32)pd[g] | 3;
        for (u32 i = 0; i < 512; ++i) {
            pd[g][i] = ((u64)g << 30) + ((u64)i << 21) | 0x83; /* present, writable, 2 MiB */
        }
    }
    pml4[0] = (u32)pdpt | 3;
    struct __attribute__((packed)) {
        unsigned short limit;
        u32            base;
    } gdtr  = {sizeof gdt - 1, (u32)gdt};
    stage_sp = (u32)(stack64 + sizeof stack64);
    __asm__ volatile("lgdt %0" ::"m"(gdtr));
    __asm__ volatile("movl %%cr0, %%eax\n andl $~4, %%eax\n orl $2, %%eax\n movl %%eax, %%cr0\n" /* EM off, MP on */
                     "movl %%cr4, %%eax\n orl $0x620, %%eax\n movl %%eax, %%cr4\n"           /* PAE, OSFXSR, OSXMMEXCPT */
                     "movl %%ebx, %%cr3\n"
                     "movl $0xC0000080, %%ecx\n rdmsr\n orl $0x100, %%eax\n wrmsr\n" /* EFER.LME */
                     "movl %%cr0, %%eax\n orl $0x80000000, %%eax\n movl %%eax, %%cr0\n"
                     "movl stage_sp, %%esp\n"
                     "ljmp $8, $1f\n"
                     ".code64\n"
                     "1: movl $16, %%eax\n movl %%eax, %%ds\n movl %%eax, %%es\n movl %%eax, %%ss\n"
                     "xorl %%eax, %%eax\n movl %%eax, %%fs\n movl %%eax, %%gs\n"
                     "movl $0x400000, %%eax\n call *%%rax\n"
                     "2: cli\n hlt\n jmp 2b\n"
                     ".code32\n"
                     :
                     : "b"((u32)pml4), "D"(magic), "S"(info)
                     : "eax", "ecx", "edx", "memory");
}
