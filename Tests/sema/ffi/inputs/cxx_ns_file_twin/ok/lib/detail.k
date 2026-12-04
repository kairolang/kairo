ffi "c++" import "x.h"

// Defines the header's lib::detail::twice(const Item&).
fn lib::detail::twice(const it: lib::Item) -> i32 {
    return it.v * 2
}

// By value: a different C++ signature, a Kairo overload of its own.
pub fn twice(it: lib::Item) -> i32 {
    return it.v * 3
}
