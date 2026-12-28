// A written const may call a function of another module that writes no
// promise: inference answers the check with or without -finfer-purity.
import halves
import std::io::println

fn quarter(x: i32) const -> i32 {
    return halves::half(halves::half(x))
}

fn main() -> i32 {
    println(f"{quarter(40)}")
    return 0
}
