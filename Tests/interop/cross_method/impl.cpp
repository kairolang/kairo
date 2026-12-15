#include "acc.k"
// Kairo methods are noexcept, so the definition says so.
int acc::Acc::add(int d) noexcept { return n + d; }
