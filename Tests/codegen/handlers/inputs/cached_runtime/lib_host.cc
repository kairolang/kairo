#include <cstddef>
#include "own.k"
extern "C" int lib_at(std::size_t i);

int main(int argc, char **) { return own::own_at(argc) - 8 + lib_at(argc + 6); }
