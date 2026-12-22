fn inner() -> i32 {
    import bb::{only!}
    import bb::*
    import bb as other
    return only!() + other::m!() + wild!()
}

fn main() -> i32 {
    var a = only!()
    var b = other::m!()
    var c = wild!()
    return a + b + c + inner()
}
