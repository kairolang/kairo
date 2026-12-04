// host.cc: a C++ host linked against the Kairo shared library
// kcc_panic_shared_lib.k, through its emitted header. argv[1] is a second
// Kairo shared library, loaded and unloaded at run time.
#include "kcc_panic_shared_lib.hh"
#include <cstdio>
#include <dlfcn.h>
#include <exception>

int main(int, char** argv) {
    auto e = kcc_panic_shared_lib::check(-2);
    auto s = ::builtin::site(e);
    std::printf("ok %d site %s:%u:%u\n", ::builtin::ok(e), s.file ? s.file : "(none)", s.line, s.col);
    try { ::builtin::value_or_throw(kcc_panic_shared_lib::check(-3)); }
    catch (const ::builtin::panic_error_base& x) { std::printf("what: %s\n", x.what()); }
    try { ::builtin::value_or_throw(kcc_panic_shared_lib::load(0)); }
    catch (const std::exception& x) { std::printf("what: %s\n", x.what()); }
    std::printf("value %d\n", ::builtin::value_or_throw(kcc_panic_shared_lib::load(4)));

    // The second library's table goes on the chain at load and off at
    // unload; a lookup after dlclose must not read the unmapped table.
    void* h = dlopen(argv[1], RTLD_NOW);
    std::printf("dlopen %d\n", h != nullptr);
    if (h) { dlclose(h); }
    s = ::builtin::site(e);
    std::printf("after dlclose site %s:%u:%u\n", s.file ? s.file : "(none)", s.line, s.col);
}
