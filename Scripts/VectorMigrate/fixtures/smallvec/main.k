// Locals with a small bound.
//
// A local built and dropped in one function, whose pushes prove a small
// bound, is named a SmallVec candidate and left as it is: there is no
// such type yet. `two` is pushed to twice; `cells` in two loops with
// constant counts (3 * 2). `few` is pushed to in a loop with no constant
// count after a `reserve(4)`: the reserve suggests the bound and proves
// nothing (low confidence).
//
// `many` has no bound and `handed` leaves its function: both are
// vectors. `total` reads a slice, and waits for the candidates handed to
// it.

ffi "c++" import "vector"

fn total(const xs: cxx::std::vector<u32>) -> u32 {
    var sum: u32 = 0
    for var i: usize = 0; i < xs.size(); ++i {
        sum += xs[i]
    }

    return sum
}

fn pair(a: u32, b: u32) -> u32 {
    var two = cxx::std::vector<u32>()
    two.push_back(a)
    two.push_back(b)
    return total(two)
}

fn grid() -> u32 {
    var cells = cxx::std::vector<u32>()
    for var r: u32 = 0; r < 3; ++r {
        for var c: u32 = 0; c < 2; ++c {
            cells.push_back(r * c)
        }
    }

    return total(cells)
}

fn hinted(n: u32) -> usize {
    var few = cxx::std::vector<u32>()
    few.reserve(4)
    for var i: u32 = 0; i < n; ++i {
        few.push_back(i)
    }

    return few.size()
}

fn open_ended(n: u32) -> usize {
    var many = cxx::std::vector<u32>()
    for var i: u32 = 0; i < n; ++i {
        many.push_back(i)
    }

    return many.size()
}

fn handed() -> cxx::std::vector<u32> {
    var out = cxx::std::vector<u32>()
    out.push_back(1)
    return out
}

pub fn main() -> i32 {
    var got = handed()
    var ok = pair(2, 3) == 5
        && grid() == 3
        && hinted(3) == 3
        && open_ended(40) == 40
        && got.size() == 1
    if ok {
        return 0
    }

    return 1
}
