// host.cc: prints where the panic of m.k says it was raised.
#include "m.hh"
#include <cstdio>

int main() {
    try { ::builtin::value_or_throw(m::first(-1)); }
    catch (const ::builtin::panic_error<int>& e) { std::printf("m %d what: %s\n", e.error, e.what()); }
    return 0;
}
