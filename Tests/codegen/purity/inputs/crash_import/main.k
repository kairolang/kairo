// A `const` function may call an imported one that can crash: the callee is a
// function of its inputs, and only the backend's attribute is left out, on it
// and on every caller.
import self::mid
import self::ops
import std::io

fn w_div(a: i32, b: i32) const -> i32 {
    return ops::div(a, b)
}

fn w_mid(a: i32, b: i32) const -> i32 {
    return mid::div_twice(a, b)
}

fn w_add(a: i32, b: i32) const -> i32 {
    return ops::add(a, b)
}

fn main(argc: i32) -> i32 {
    if w_div(6, 2) != 3 || w_mid(8, 2) != 2 || w_add(1, 2) != 3 {
        return 1
    }

    io::println("before")
    w_mid(1, argc - argc)
    io::println("after")
    return 0
}
