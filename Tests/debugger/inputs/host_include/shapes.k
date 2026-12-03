// Included by main.cpp (Tests/debugger/host_include.k).
pub class Circle {
    pub var r: f64 = 2.0

    pub fn Circle(self) { }

    pub fn area(const self) -> f64 {
        return self.r * self.r * 3.0
    }
}

pub fn first_or(xs: [i32], fallback: i32?) -> i32 {
    if xs.size() > 0 {
        return xs[0]
    }

    return fallback ?? 0
}

pub fn total_area() -> i32 {
    var c = Circle()
    var none: i32? = null
    var empty: [i32]
    return (c.area() as i32) + first_or(empty, none)
}
