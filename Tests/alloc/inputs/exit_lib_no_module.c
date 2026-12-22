// Fixture, linked with exit_lib.k: the library's atexit names no module, as the
// one in NetBSD's C library, so an unload runs none of its handlers.
extern int __cxa_atexit(void (*fn)(void *), void *arg, void *dso);

__attribute__((visibility("hidden"))) int atexit(void (*fn)(void)) {
    return __cxa_atexit((void (*)(void *))fn, 0, 0);
}
