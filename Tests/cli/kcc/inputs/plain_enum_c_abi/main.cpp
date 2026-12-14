#include "abi.k"
#include <cstdio>
#include <type_traits>

static_assert(std::is_same_v<std::underlying_type_t<abi::Color>, unsigned char>);
static_assert(sizeof(abi::Color) == 1);

extern "C" int from_c(void);

int main() {
    std::printf("cxx %u %d\n", abi::shade(abi::Color::Green), (int)kabi_pick(abi::Color::Red));
    std::printf("c %d\n", from_c());
    return 0;
}
