// C++ host for raw_fn_cxx_host.k. No function here is noexcept.
#ifdef USE_HEADER
#include "raw_fn_cxx_host.hh"
#else
#include "raw_fn_cxx_host.k"
#endif

namespace k = ::raw_fn_cxx_host;

static int add_one(int v) { return v + 1; }

int main() {
    int (*plain)(int) = add_one;
    k::Hooks hooks{plain};
    k::Slot<int (*)(int)> slot(add_one);
    int r = k::apply(add_one, 1) + k::apply(plain, 1) + k::apply([](int v) -> int { return v * 10; }, 2);
    hooks.on_value = [](int v) -> int { return v - 1; };
    int (*picked)(int) = k::pick();
    return r == 24 && k::run(&hooks, 5) == 4 && k::unwrap_slot(&slot, 6) == 7 && picked(3) == 9 ? 42 : 1;
}
