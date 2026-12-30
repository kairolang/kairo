ffi "c++" import "./later.hh"

pub fn total(const xs: [f64]) -> f64 {
    var sum = 0.0
    for x in xs {
        sum += x
    }

    return sum
}
