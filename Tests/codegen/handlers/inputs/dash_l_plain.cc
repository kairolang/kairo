#ifdef HEADER
#include "dash_l_plain.hh"
#else
#include "dash_l_plain.k"
#endif
#include <cstdlib>

extern "C" int shared_at(std::size_t i);

int main(int argc, char **argv) {
    (void)argv;
    return argc == 1 ? dash_l_plain::at<int>(0, 9) : shared_at(5);
}
