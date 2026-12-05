import box::*
import box_impl::*

fn main() -> i32 {
    var a = Box<i32> { v: 6 }
    var b = Box<i64> { v: 2 }
    return a.get() + a.k() + (b.get() as i32) + (b.size() as i32)
}
