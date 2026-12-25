// What a `static` local's `eval` call reads when it runs.
pub var level: i32 = 7

pub fn next() -> i32 {
    level += 1
    return level
}

pub struct Span {
    var from: i32 = 1
    var to:   i32 = 4
}

pub eval fn twice(x: i32) -> i32 {
    return x * 2
}

pub eval fn spread(s: Span) -> i32 {
    return s.to - s.from
}
