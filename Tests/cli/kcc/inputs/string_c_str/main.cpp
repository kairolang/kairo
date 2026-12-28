#include <cstdio>
#include <cstring>
#include "text.k"

int main() {
    auto lit = text::literal();
    std::puts(lit.c_str());

    const auto heap = text::built(7);
    std::puts(heap.c_str());

    // A part of a string has no NUL after it: c_str copies it.
    auto part = lit[::builtin::base::range::RangeTo<std::size_t>(3)];
    std::printf("%s %zu\n", static_cast<const char *>(part.c_str()), std::strlen(part.c_str()));

    std::puts(text::literal().c_str());
}
