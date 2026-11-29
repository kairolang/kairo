// A `var` at file scope lives as long as the program: it is a global, not
// a local of some function, and never a temp that could live in a frame.
// `seen` is one; `fresh` in `collect` is a local.

ffi "c++" import "vector"

var seen: cxx::std::vector<u32>

fn collect(n: u32) -> usize {
    var fresh = cxx::std::vector<u32>()
    for var i: u32 = 0; i < n; ++i {
        fresh.push_back(i)
        seen.push_back(i)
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
