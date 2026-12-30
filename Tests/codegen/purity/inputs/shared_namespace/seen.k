ffi "c++" import "rivals.hh"

fn pick(x: i64) -> i32 {
    return 1
}

pub fn calls(x: i32) -> i32 {
    return pick(3)
}

pub fn taken() -> i32 {
    return rivals::take_runs()
}
