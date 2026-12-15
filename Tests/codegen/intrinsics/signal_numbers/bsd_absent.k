// SIGSTKFLT and SIGPWR are Linux signals: on a target without them they do not compile.

fn main() -> i32 {
    var a = SIGNAL::SIGSTKFLT
    var b = SIGNAL::SIGPWR
    return (a as i32) + (b as i32)
}
