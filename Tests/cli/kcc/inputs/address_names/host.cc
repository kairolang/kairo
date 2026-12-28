#include "left.k"
#include "right.k"

int main() {
    return left::one().text().size() > 0 && right::two().quoted().size() > 0 ? 0 : 1;
}
