#include "rec.k"
#include <cstddef>
#include <cstdio>

int main() {
    // By member name: the order the members are declared in to C++ is the
    // order Kairo stores them in.
    rec::S s{};
    s.a = 1;
    s.b = 2;
    s.c = 3;
    rec::S t = rec::make(4, 5, 6);
    rec::Node n{};
    n.tag  = 7;
    n.id   = 100;
    n.hash = 3;

    std::printf("S %zu %zu\n", sizeof(rec::S), (std::size_t)rec::size_of_s());
    std::printf("Node %zu %zu\n", sizeof(rec::Node), (std::size_t)rec::size_of_node());
    std::printf("b at %zu, a at %zu, c at %zu\n", offsetof(rec::S, b), offsetof(rec::S, a), offsetof(rec::S, c));
    std::printf("sum %llu %llu\n", (unsigned long long)rec::sum(s), (unsigned long long)rec::sum(t));
    std::printf("made %d %llu %d\n", (int)t.a, (unsigned long long)t.b, (int)t.c);
    std::printf("weigh %llu\n", (unsigned long long)rec::weigh(n));
    return 0;
}
