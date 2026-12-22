ffi "c++" import "ambiguous_base.hpp"

var both: Both = Both()

fn of() -> *Both? {
    return &both
}

fn kind(d: *Base?) -> i32 {
    return if d == &null => 1 else => 0
}

fn main() -> i32 {
    return kind(of())
}
