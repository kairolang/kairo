// Locals with a small bound.
//
// A local built and dropped in one function becomes a
// kairo::std::StackBuf<T, N> when its pushes show a small bound and the
// buffer can hold it: an element trivially copied and destroyed, never
// copied, moved, returned, stored, looped over or handed to a function.
// `two` is pushed to twice; `cells` in two loops with constant counts
// (3 * 2, so N is 8). The buffer's size and index are u32: a size is
// widened and a usize index narrowed.
//
// `few` is pushed to in a loop with no constant count after a
// `reserve(4)`. N is a hint, so the buffer is correct whatever the count;
// the reserve only suggests that it is worth one (low confidence, left
// for a person to confirm).
//
// The others stay vectors: `names` holds strings, `shared` is handed to
// a function, `walked` is looped over, `again` is assigned a fresh
// vector (a StackBuf is never assigned), `many` has no bound, and
// `handed` leaves its function.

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
    if two.empty() {
        return 0
    }

    return two[0] + two[1]
}

fn grid() -> u32 {
    var cells: cxx::std::vector<u32>
    for var r: u32 = 0; r < 3; ++r {
        for var c: u32 = 0; c < 2; ++c {
            cells.push_back(r * c)
        }
    }

    var sum: u32 = 0
    for var i: usize = 0; i < cells.size(); ++i {
        sum += cells[i]
    }

    var last: u32 = 5
    return sum + cells[last]
}

fn hinted(n: u32) -> usize {
    var few = cxx::std::vector<u32>()
    few.reserve(4)
    for var i: u32 = 0; i < n; ++i {
        few.push_back(i)
    }

    return few.size()
}

fn named() -> usize {
    var names = cxx::std::vector<string>()
    names.push_back("a")
    names.push_back("b")
    return names.size()
}

fn shared() -> u32 {
    var both = cxx::std::vector<u32>()
    both.push_back(4)
    both.push_back(5)
    return total(both)
}

fn walked() -> u32 {
    var three = cxx::std::vector<u32>()
    three.push_back(1)
    three.push_back(2)
    three.push_back(3)
    var sum: u32 = 0
    for x in three {
        sum += x
    }

    return sum
}

fn reset() -> usize {
    var again = cxx::std::vector<u32>()
    again.push_back(1)
    again = cxx::std::vector<u32>()
    again.push_back(2)
    return again.size()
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
        && grid() == 5
        && hinted(3) == 3
        && named() == 2
        && shared() == 9
        && walked() == 6
        && reset() == 1
        && open_ended(40) == 40
        && got.size() == 1
    if ok {
        return 0
    }

    return 1
}
