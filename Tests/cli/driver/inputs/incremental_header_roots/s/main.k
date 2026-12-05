// The entry of Tests/cli/driver/incremental_header_roots_moved.k: one
// header from each of two include roots.
ffi "c" import "root_one.h"
ffi "c" import "root_two.h"

fn main() -> i32 {
    return root_one() + root_two() - 3
}
