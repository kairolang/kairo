// counter_main.k
ffi "c++" import "counter.hh"

import std::io::println

fn main() -> i32 {
    var unsafe *c = make_counter()
    unsafe bump(c)
    var n = unsafe bump(c)
    unsafe free_counter(c)
    println(f"{n}")
    return 0
}
