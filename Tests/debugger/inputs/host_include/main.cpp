#include "shapes.k"

namespace host {
struct Tally {
    int count = 0;
};

int twice(Tally t) { return t.count * 2; }
} // namespace host

int main() {
    host::Tally t;
    shapes::Circle c;
    t.count = shapes::total_area() + static_cast<int>(c.area());
    return host::twice(t) == 48 ? 0 : 1;
}
