// A constant of main.k that a call gives its value.

fn seen() -> i32 {
    var n: i32 = 0
    for i in 0..3 {
        n += i
    }

    return 2147483644 + n
}

pub struct Held {
    pub static const COUNT: i32 = seen()
}
