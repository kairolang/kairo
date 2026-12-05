// host.cc: calls b/m.k's panicking function, whose file name (after the
// remap) and panic byte offset are those of a/m.k's, then a/m.k's
// (kcc_panic_remap_two_roots.k).
#include "a/m.hh"
#include "b/m.hh"
#include <cstdio>

int main() {
    try { ::builtin::value_or_throw(b::m::after(-1)); }
    catch (const ::builtin::panic_error<int>& e) { std::printf("b %d what: %s\n", e.error, e.what()); }
    try { ::builtin::value_or_throw(a::m::first(-1)); }
    catch (const ::builtin::panic_error<int>& e) { std::printf("a %d what: %s\n", e.error, e.what()); }
    return 0;
}
