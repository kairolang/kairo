ffi "c++" import "./part.hh"

fn pair() -> (i32, i32) {
    return (1, 2)
}

pub fn first(const xs: [i32]) -> i32 {
    var (a, b) = pair()
    same(a)
    return a + xs[0]
}
