import shape::*
import shape_impl::*

fn main() -> i32 {
    var s = Shape::square(2)
    s.grow(3)
    return s.area() + s.tag()
}
