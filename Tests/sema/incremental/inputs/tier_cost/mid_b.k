import base
import side

pub fn mid_b(x: i32) -> i32 {
    var r = base::Rec{a: x}
    var y = r.a as i32
    return y + side::offset(x)
}
