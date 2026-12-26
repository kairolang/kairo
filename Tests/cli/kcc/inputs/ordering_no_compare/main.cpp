#include "rank.k"

extern "C" int printf(const char*, ...);

int main() {
    printf("bigger %d %d %d %d\n", rank::bigger(3, 2), rank::bigger(2, 3), rank::bigger(2u, 2u), rank::bigger(2.5, 1.5));
    printf("order %d %d %d\n", rank::order(-1, 1), rank::order(7, 7), rank::order(7ull, 5ull));
    printf("wide %d %d\n", rank::wide('x', -1, 1LL << 40), rank::wide('x', 1, -(1LL << 40)));
    printf("nan %d\n", rank::order(__builtin_nan(""), 1.0));
}
