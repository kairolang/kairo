#include "enums.k"
#include <cstdio>
#include <type_traits>

static_assert(std::is_same_v<std::underlying_type_t<enums::Color>, unsigned char>);
static_assert(std::is_same_v<std::underlying_type_t<enums::Sig>, unsigned int>);
static_assert(std::is_same_v<std::underlying_type_t<enums::Mid>, unsigned short>);

int main() {
    std::printf("Color %zu %zu\n", sizeof(enums::Color), (std::size_t)enums::size_of_color());
    std::printf("Sig %zu %zu\n", sizeof(enums::Sig), (std::size_t)enums::size_of_sig());
    std::printf("Mid %zu %zu\n", sizeof(enums::Mid), (std::size_t)enums::size_of_mid());
    std::printf("Pair %zu %zu\n", sizeof(enums::Pair), (std::size_t)enums::size_of_pair());
    std::printf("next %d\n", (int)enums::next(enums::Color::Blue));
    return 0;
}
