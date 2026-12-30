#include "tuples.k"

int main() {
    auto t = tuples::made(7);
    return t._0 == 7 && t._1 == 2 && tuples::three(3)._2 == 4 && tuples::text(1).size() == 19 ? 0 : 1;
}
