import m0::{
    f0,
    twice,
}

fn main() -> i32 {
    var v: [i32]
    v.push(f0())
    v.push(twice(21))
    return v[0] + v[1]
}
