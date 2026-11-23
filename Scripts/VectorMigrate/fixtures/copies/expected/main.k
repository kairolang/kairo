// Reads that copy a vector today and must go on copying it: a member
// read into a local, a const parameter and a const local returned, a
// by-value argument. A by-value loop binder over vectors copies each
// row, which a Kairo vector's binder cannot, so its class stays as it
// is (MANUAL). The program exits 0 before and after the conversion.

ffi "c++" import "vector"

class Bag {
    pub var items: [u32]

    fn Bag(self) = default

    pub fn take(self) -> [u32] {
        var x = self.items.copy()
        return x
    }
}

fn echo(const xs: [u32]) -> [u32] {
    return xs.copy()
}

fn twice(const xs: [u32]) -> [u32] {
    const held = xs.copy()
    return held.copy()
}

fn count(xs: [u32]) -> usize {
    return xs.size()
}

/// A by-value parameter is the function's own: returning it moves it.
fn pass(xs: [u32]) -> [u32] {
    return xs
}

pub fn main() -> i32 {
    var b = Bag()
    b.items.push(1)
    var t = b.take()
    var u = b.take()

    var l: [u32]
    l.push(4)
    var e = echo(l)
    var d = twice(l)
    var k = count(l.copy())
    var p = pass(l.copy())

    var r = cxx::std::vector<u32>()
    r.push_back(2)
    var grid = cxx::std::vector<cxx::std::vector<u32>>()
    grid.push_back(r)
    for var row in grid {
        row.push_back(9)
    }

    var ok = t.size() == 1
        && u.size() == 1
        && e.size() == 1
        && d.size() == 1
        && k == 1
        && p.size() == 1
        && l.size() == 1
        && grid[0].size() == 1
    if ok {
        return 0
    }

    return 1
}
