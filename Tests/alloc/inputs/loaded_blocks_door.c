/* The door of loaded_library_blocks.k into its library, which it loads rather
 * than links: a linked one would share the program's C allocator. grow() is the
 * program's own runtime resizing whatever block it is given. */
#include <dlfcn.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <sys/mman.h>

extern unsigned char *kairo_rt_heap_realloc(unsigned char *ptr, size_t old_size, size_t new_size, size_t align);
extern void           kairo_rt_heap_large_free(unsigned char *ptr, size_t size);

static void *entry(const char *name) {
    static void *library;
    if (!library) library = dlopen("libblocks.so", RTLD_NOW);
    if (!library) {
        puts(dlerror());
        exit(1);
    }
    return dlsym(library, name);
}

unsigned char *made(size_t n) { return ((unsigned char *(*)(size_t))entry("blocks_make"))(n); }
void give_back(unsigned char *p, size_t n) { ((void (*)(unsigned char *, size_t))entry("blocks_free"))(p, n); }
unsigned char *made_page(size_t n) { return ((unsigned char *(*)(size_t))entry("blocks_make_page"))(n); }
void give_back_page(unsigned char *p, size_t n) { ((void (*)(unsigned char *, size_t))entry("blocks_free_page"))(p, n); }
unsigned char *grow(unsigned char *p, size_t old, size_t n, size_t a) { return kairo_rt_heap_realloc(p, old, n, a); }
/* A block of the library's mimalloc that starts 16 bytes into a page. */
unsigned char *made_inside(size_t n) { return ((unsigned char *(*)(size_t, size_t, size_t))entry("mi_malloc_aligned_at"))(n, 4096, 4080); }
_Bool still_mapped(unsigned char *p) { return msync((void *)((uintptr_t)p & ~(uintptr_t)4095), 4096, MS_ASYNC) == 0; }
/* A large free as an object built by an earlier release has it inlined: the
 * second argument is the block's size. */
void sized_free(unsigned char *p, size_t n) { kairo_rt_heap_large_free(p, n); }
