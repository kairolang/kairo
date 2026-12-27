#include "say.hh"
#include <std/io.k>

void second();

int main() {
    say();
    second();
    kairo::std::io::println("from main");
}
