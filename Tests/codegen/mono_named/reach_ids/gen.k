pub struct Bad { pub var n: i32 }

pub fn <T> raise(a: T) panic(Bad) -> T {
    panic Bad { n: 1 }
}

pub fn <T> mid(a: T) -> T {
    return try raise(a) catch e: Bad => a
}

pub fn <T> top(a: T) -> T {
    return mid(a)
}
