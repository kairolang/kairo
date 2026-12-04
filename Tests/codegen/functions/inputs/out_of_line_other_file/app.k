import shape::*
import shape_impl::*

fn tally(hits: *i32) -> i32 {
    var t = Tally(hits)
    return t + 4
}

fn main() -> i32 {
    var s = Shape::square(2)
    s.grow(3)
    var hits: i32 = 1
    var sum = tally(&hits)
    var i = Outer::Inner(5)
    // 12 + 7 + 8 + 3 + 10
    return s.area() + s.tag() + sum + hits + i.m()
}
