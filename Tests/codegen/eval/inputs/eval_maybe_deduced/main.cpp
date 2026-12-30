#include "kit.k"

#if !defined(NOT_EVAL)
constexpr int one = 1;
static_assert(kit::either(1, 2, true) == 1);
static_assert(kit::either(one, one, false) == 1);
static_assert(kit::second(1, 2) == 2);
static_assert(kit::Kit().pass(4) == 4);
static_assert(kit::Kit::make(4) == 4);
#else
static_assert(kit::plain(1, 2) == 2);
#endif

int main(int argc, char **) { return kit::either(argc, 5, false) == 5 ? 0 : 1; }
