#include "own.k"

#include <cstdio>

extern "C" void show();

int main() {
    auto own = own::own_words(3);
    show();
    int n = 0;
    for (auto &w : own) n += int(w.size());
    std::printf("own %d %s\n", n, own[2].c_str().c_ptr());
}
