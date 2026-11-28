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
ffi "c++" import "Native/Types.hh"

fn total(xs: [const u32;]) -> u32 {
    var sum: u32 = 0
    for var i: usize = 0; i < xs.size(); ++i {
        sum += xs[i]
    }

    return sum
}

fn pair(a: u32, b: u32) -> u32 {
    var two: kairo::std::StackBuf<u32, 2>
    two.push_back(a)
    two.push_back(b)
    if two.is_empty() {
        return 0
    }

    return two[0] + two[1]
}

fn grid() -> u32 {
    var cells: kairo::std::StackBuf<u32, 8>
    for var r: u32 = 0; r < 3; ++r {
        for var c: u32 = 0; c < 2; ++c {
            cells.push_back(r * c)
        }
    }

    var sum: u32 = 0
    for var i: usize = 0; i < (cells.size() as usize); ++i {
        sum += cells[i as u32]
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
    var names: [string]
    names.push("a")
    names.push("b")
    return names.size()
}

fn shared() -> u32 {
    var both: [u32]
    both.push(4)
    both.push(5)
    return total(both)
}

fn walked() -> u32 {
    var three: [u32]
    three.push(1)
    three.push(2)
    three.push(3)
    var sum: u32 = 0
    for x in three {
        sum += x
    }

    return sum
}

fn reset() -> usize {
    var again: [u32]
    again.push(1)
    again = Vector<u32>()
    again.push(2)
    return again.size()
}

fn open_ended(n: u32) -> usize {
    var many: [u32]
    for var i: u32 = 0; i < n; ++i {
        many.push(i)
    }

    return many.size()
}

fn handed() -> [u32] {
    var out: [u32]
    out.push(1)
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
