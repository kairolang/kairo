// Two panics, one raised in a Kairo shared library and one in a Kairo archive,
// each looked up from the program.
#include "libarch.hh"
#include "libhost.hh"
#include <cstdio>
#include <cstring>

template <typename E>
static void show(const char *from, const E &e) {
    auto        s    = ::builtin::site(e);
    const char *name = s.file ? std::strrchr(s.file, '/') : nullptr;
    std::printf("%s: %s:%u\n", from, name ? name + 1 : "none", (unsigned)s.line);
}

int main() {
    show("library", libhost::go(-2));
    show("archive", libarch::go(-2));
}
