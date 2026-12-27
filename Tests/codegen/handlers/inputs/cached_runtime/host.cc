#include <cstddef>
#include <csignal>
#ifdef HANDLER
#include "own_handler.k"
namespace file = own_handler;
#elif defined(SIGNAL)
#include "own_signal.k"
namespace file = own_signal;
#else
#include "own.k"
namespace file = own;
#endif
extern "C" int one_at(std::size_t i);
extern "C" int part_at(std::size_t i);

int main(int argc, char **) {
#ifdef HANDLER
    return file::own_at(argc + 6) + one_at(argc);
#elif defined(PART)
    return file::own_at(argc) - 8 + part_at(argc) - 6;
#elif defined(SIGNAL)
    return raise(SIGSEGV) + file::own_at(argc) + one_at(argc);
#else
    return file::own_at(argc) - 8 + one_at(argc) - 2;
#endif
}
