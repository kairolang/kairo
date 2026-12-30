// C++ host for c_callback_host.k. No function here is noexcept.
#include "c_callback_host.k"

#include <type_traits>

static int add_one(int v) { return v + 1; }

static_assert(std::is_same_v<decltype(&::c_callback_host::install_k), int (*)(int (*)(int)) noexcept>);

int main() { return ::c_callback_host::install_k(add_one); }
