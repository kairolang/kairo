// Imported by app.k, not a test of its own.
import self::left

pub class Circle {
    pub var w: i32 = 3
    pub var h: i32 = 4
}

pub fn sizes() -> [u64] {
    var out: [u64] = [5, 6, 7]
    return out
}

pub fn held() -> left::Holder<Circle> {
    return left::Holder<Circle> { item: Circle() }
}
