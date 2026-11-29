// A `var` at file scope lives as long as the program: it is a global, not
// a local of some function, and never a temp that could live in a frame.
// `seen` is one; `fresh` in `collect` is a local.

ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/SmallVector.h"

var seen: [u32]

fn collect(n: u32) -> usize {
    var fresh = llvm::SmallVector<u32, 8>()
    for var i: u32 = 0; i < n; ++i {
        fresh.push_back(i)
        seen.push(i)
    }

    return fresh.size()
}

pub fn main() -> i32 {
    var n = collect(3)
    if n == 3 && seen.size() == 3 {
        return 0
    }

    return 1
}
