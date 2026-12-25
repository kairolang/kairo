// A C++ virtual that promises pure, overridden by a function that passes only
// through an inferred verdict, and a C++ function that is not virtual.
ffi "c++" import "virt.hh"
import helper

class Sq derives Shape {
    pub fn Sq(self) { }
    override fn area(const self) -> i32 {
        return helper::plain(5)
    }
}

@pure
fn through_virtual(s: *const Shape) -> i32 {
    return s->area()
}

fn through_cxx(x: i32) const -> i32 {
    return doubled(x)
}

fn main() -> i32 {
    var s = Sq()
    return through_virtual(&s) + through_cxx(1) - 12
}
