#include <cstdio>
#include <utility>

static void uses() {
    using text = ::builtin::string::string;
    auto w = kit::word();
    std::printf("%s %zu\n", w.c_str().c_ptr(), size_t(w.size()));
    auto l = kit::long_word();
    text moved = std::move(l);
    std::printf("%s %zu\n", moved.c_str().c_ptr(), size_t(kit::length(moved)));
    l = std::move(moved);
    std::printf("%zu\n", size_t(l.size()));
    text none;
    std::printf("empty%s %zu\n", none.c_str().c_ptr(), size_t(kit::length(none)));
    text made((const unsigned char *)"made here");
    std::printf("%s %zu\n", made.c_str().c_ptr(), size_t(kit::length(made)));
    auto n = kit::numbers();
    int sum = 0;
    for (int x : n) sum += x;
    std::printf("%d %d\n", sum, n[2]);
    auto ws = kit::words();
    std::printf("%s\n", ws[2].c_str().c_ptr());
    auto ages = kit::ages();
    int years = 0;
    for (auto entry : ages) years += *entry._1;
    std::printf("%d\n", years);
    auto f = kit::find(1), g = kit::find(-1);
    std::printf("%s, %s\n", f != ::builtin::null ? "found" : "none", g != ::builtin::null ? "found" : "none");
    auto p = kit::person();
    p.name = std::move(made);
    std::printf("%s\n", p.greet().c_str().c_ptr());
}
