#include "plain.k"

#if __cplusplus >= 202302L
// A panic result is not known to be a literal type, which C++20 asks for
static constexpr plain::Calm calm{3};
static_assert((plain::Risky_witness<plain::Calm>::cost(&calm), true));
static_assert((plain::Joined_witness<int>::__kairo_op_plus(1, 2), true));
#endif

int main() { return plain::total() == 7 ? 0 : 1; }
