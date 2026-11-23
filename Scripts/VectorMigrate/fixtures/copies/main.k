// Reads that copy a vector today and must go on copying it: a member
// read into a local, a const parameter and a const local returned, a
// by-value argument. A by-value loop binder over vectors copies each
// row, which a Kairo vector's binder cannot, so its class stays as it
// is (MANUAL). The program exits 0 before and after the conversion.

ffi "c++" import "vector"

class Bag {
    pub var items: cxx::std::vector<u32>

    fn Bag(self) = default

    pub fn take(self) -> cxx::std::vector<u32> {
        var x = self.items
        return x
    }
}

fn echo(const xs: cxx::std::vector<u32>) -> cxx::std::vector<u32> {
    return xs
}

fn twice(const xs: cxx::std::vector<u32>) -> cxx::std::vector<u32> {
    const held = xs
    return held
}

fn count(xs: cxx::std::vector<u32>) -> usize {
    return xs.size()
}

/// A by-value parameter is the function's own: returning it moves it.
fn pass(xs: cxx::std::vector<u32>) -> cxx::std::vector<u32> {
    return xs
}

pub fn main() -> i32 {
    var b = Bag()
    b.items.push_back(1)
    var t = b.take()
    var u = b.take()

    var l = cxx::std::vector<u32>()
    l.push_back(4)
    var e = echo(l)
    var d = twice(l)
    var k = count(l)
    var p = pass(l)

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
