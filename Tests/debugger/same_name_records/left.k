// Imported by app.k, not a test of its own.
pub class Circle {
    pub var r: f64 = 1.5
}

pub class <T> Holder {
    pub var item: T
}

pub fn sizes() -> [usize] {
    var out: [usize] = [1, 2]
    return out
}

pub fn held() -> Holder<Circle> {
    return Holder<Circle> { item: Circle() }
}
