// A module whose crash_with returns normally; app.k imports it with `*`.

import std::io::println

pub fn crash_with(msg: string) {
    println(f"helpers crash_with: {msg}")
}

pub fn twice(n: i32) -> i32 {
    return n * 2
}
