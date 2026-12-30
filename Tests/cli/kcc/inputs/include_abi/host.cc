#include "one.k"
#include "two.k"
#include "one.k"

int main() {
    one::One a;
    two::Two b;
    return one::one(a) + two::two(b);
}
