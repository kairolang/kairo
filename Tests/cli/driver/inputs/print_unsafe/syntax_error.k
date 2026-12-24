fn w(x: i32) -> i32 { return x }
fn w(x: i32) unsafe -> i32 { return x + 1 }

fn main() -> i32 {
    var a = unsafe (w(1))
    var b = unsafe w(1)
    var c = )
    return a + b
}
