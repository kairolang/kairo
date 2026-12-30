#include "fails.k"

#include <cstdio>

int main(int argc, char **) {
    auto r = fails::half(argc);
    auto s = ::builtin::site(r);
    std::printf("line %u, file %s\n", unsigned(s.line), s.file ? "known" : "lost");
}
