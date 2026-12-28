// Names a type no header of this file declares: what it sees comes with wide.k
#include "wide.k"

int main() {
    std::int64_t n = 21;
    return wide::twice(n) == 42 ? 0 : 1;
}
