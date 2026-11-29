// Kairo's own `std::move(v)` hands `v` on, as `cxx::std::move(v)` does:
// the vector's value still flows through it, so what takes it is of the
// same class, and the call stays as it is written, since it moves a
// Kairo vector too.
//
// `Root`'s move constructor takes `other.name` that way, and `main`
// moves a local and a whole `Root`. Everything converts.

ffi "c++" import "vector"

import std

class Root {
    pub var name: cxx::std::vector<u32>
    pub var id:   u32                   = 0

    fn Root(self) = default

    @move fn Root(self, other: Self) {
        self.id   = other.id
        self.name = std::move(other.name)
    }
}

pub fn main() -> i32 {
    var r = Root()
    r.name.push_back(4)
    var s = std::move(r)

    var v = cxx::std::vector<u32>()
    v.push_back(1)
    var w = std::move(v)
    w.push_back(2)

    if s.name.size() == 1 && w.size() == 2 {
        return 0
    }

    return 1
}
