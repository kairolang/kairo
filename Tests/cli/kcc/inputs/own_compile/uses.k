ffi "c++" import "./part.hh"

pub fn sum(const xs: [i32]) -> i32 {
    var out = 0
    for x in xs {
        out += x
    }

    return out + part(0)
}

pub fn three() -> i32 {
    return sum([1, 2])
}
