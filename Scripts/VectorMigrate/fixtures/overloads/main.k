// An overload that already takes the Kairo vector may be written in
// another file: an `extend` adds methods to the record it names.
//
// `Reg::add_all` takes a std::vector in parts/Reg.k and a Kairo vector in
// parts/More.k. Respelling the first would declare the second twice, so it
// goes, and its callers reach the one that stays. `Log::add_all`
// (parts/Other.k) has the same name and takes a Kairo vector, in another
// record: it is no overload of `Tally::add_all`, which is respelled.

ffi "c++" import "vector"

import parts::More::*
import parts::Other::Log
import parts::Reg::Reg

class Tally {
    pub var total: u32 = 0

    fn Tally(self) = default

    pub fn add_all(self, const xs: cxx::std::vector<u32>) {
        for var i: usize = 0; i < xs.size(); ++i {
            self.total += xs[i]
        }
    }
}

class Holder {
    pub var v: cxx::std::vector<u32>

    fn Holder(self) = default
}

pub fn main() -> i32 {
    var h = Holder()
    h.v.push_back(1)
    h.v.push_back(2)

    var r = Reg()
    r.add_all(h.v)

    var k: [u32] = []
    k.push(4)
    r.add_all(k)

    var t = Tally()
    t.add_all(h.v)

    var l = Log()
    l.add_all(k)

    if r.ids.size() == 3 && t.total == 3 && l.n == 1 {
        return 0
    }

    return 1
}
