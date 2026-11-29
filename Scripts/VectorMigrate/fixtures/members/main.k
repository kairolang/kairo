// Members of std::vector with no certain Kairo spelling: each keeps its
// class as it is (MANUAL). Only `plain` converts. An insert or an erase
// at `begin() + i` has one (the index: fixture positions); at the end, or
// over a range, it has none.

ffi "c++" import "vector"

pub fn main() -> i32 {
    var a = cxx::std::vector<u32>()
    a.push_back(1)
    var b = cxx::std::vector<u32>()
    b.push_back(2)
    b.push_back(3)
    a.swap(&b)

    var c = cxx::std::vector<u32>()
    c.push_back(4)
    var unsafe *raw = c.data()

    var d = cxx::std::vector<u32>()
    d.push_back(6)
    d.insert(d.cend(), 5)

    var e = cxx::std::vector<u32>()
    e.push_back(7)
    e.push_back(8)
    e.erase(e.cbegin(), e.cend())

    var f = cxx::std::vector<u32>()
    f.resize(3)

    var g = cxx::std::vector<u32>()
    g.assign(2, 9)

    var filled = cxx::std::vector<u32>(3)

    var plain = cxx::std::vector<u32>()
    plain.push_back(1)

    var ok = a.size() == 2
        && b.size() == 1
        && *raw == 4
        && d[1] == 5
        && e.size() == 0
        && f.size() == 3
        && g[1] == 9
        && filled.size() == 3
        && plain.size() == 1
    if ok {
        return 0
    }

    return 1
}
