class R {
    pub var a: i64 = 0
    pub var b: i64 = 0
    pub var c: i64 = 0
    pub var d: i64 = 0
}

fn pick(const x: R) -> i32 {
    return 1
}

pub fn calls(x: i32) -> i32 {
    var r = R()
    return pick(r)
}
