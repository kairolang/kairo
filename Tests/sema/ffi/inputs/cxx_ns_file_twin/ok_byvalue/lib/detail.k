ffi "c++" import "x.h"

// `const` on a record is passed as `const Item&`: another C++ signature
// than the header's by-value twice(Item), so a Kairo overload of its own.
pub fn twice(const it: lib::Item) -> i32 {
    return it.v * 2
}
