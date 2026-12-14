// A function with a `void` parameter, declared here and called from main.k
// and diag.k. Its twin without the `void` parameter is this file's; an
// importer types its calls against `log` itself.
pub struct Marker { }

pub var seen: i32 = 0

pub fn log(a: void, x: i32) -> i32 {
    seen = seen * 10 + x
    return x
}

pub fn log(a: void, x: i32, y: i32) -> i32 {
    return x + y
}
