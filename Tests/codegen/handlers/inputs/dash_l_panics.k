// A library that panics and catches it: it has a panic site table and no
// handler.

struct Zero {
    var at: i32
}

fn doubled(x: i32) panic(Zero) -> i32 {
    if x == 0 {
        panic Zero { at: 0 }
    }

    return 2 * x
}

@export("twice")
ffi "c" fn twice(x: i32) -> i32 {
    return try doubled(x) catch e: Zero => e.at
}
