#include "shelf.k"

#include <cstdio>

int main() {
    shelf::Shelf<int> s{7};
    std::printf("%d %d %d\n", s.get(1), shelf::first(3, 4), shelf::width());
}
