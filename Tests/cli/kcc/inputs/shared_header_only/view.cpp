#include "kit.hh"

#include "uses.inc"

// The Kairo code of the program writes past C's buffer
extern "C" void show() {
    uses();
    std::fflush(stdout);
}
