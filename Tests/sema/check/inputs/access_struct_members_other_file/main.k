import lib::{
    Kept,
    P,
    Q,
}

fn main() -> i32 {
    var p = P { x: 1 }
    var q = Q(3)
    var s = p + P { x: 2, y: 3 }
    var k = Kept { open: 1, shut: 2 }
    return s.x + s.y + q.n + k.open - k.shut
}
