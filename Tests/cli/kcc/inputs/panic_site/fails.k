pub struct Bad {
    pub var n: i32
}

pub fn half(n: i32) panic(Bad) -> i32 {
    if n % 2 != 0 {
        panic Bad { n: n }
    }

    return n / 2
}
