// A read by value that copies a std::vector needs `.copy()` on a Kairo
// vector, unless it is the last read of a local: then the bare name moves
// it, which costs nothing and leaves nothing behind that is read.
//
// `fill`: `fresh` is not read after it is stored, so the copy becomes a
// move. The copy stays where the local is read again (`refill`), where it
// is copied in a loop it outlives (`repeat`), and where a pointer still
// names it (`alias`): a read through the pointer after a move would find
// the vector empty.

ffi "c++" import "vector"

class Store {
    pub var kept: cxx::std::vector<u32>

    fn Store(self) = default

    pub fn fill(self, n: u32) {
        var fresh = cxx::std::vector<u32>()
        for var i: u32 = 0; i < n; ++i {
            fresh.push_back(i)
        }

        self.kept = fresh
    }

    pub fn refill(self) -> usize {
        var next = cxx::std::vector<u32>()
        next.push_back(7)
        self.kept = next
        return next.size()
    }

    pub fn repeat(self, times: u32) {
        var seen = cxx::std::vector<u32>()
        seen.push_back(1)
        seen.push_back(2)
        for var i: u32 = 0; i < times; ++i {
            self.kept = seen
        }
    }

    pub fn alias(self) -> usize {
        var named = cxx::std::vector<u32>()
        named.push_back(5)
        var *p = &named
        self.kept = named
        return p->size()
    }
}

pub fn main() -> i32 {
    var s = Store()
    s.fill(3)
    var filled = s.kept.size()
    var again  = s.refill()
    s.repeat(2)
    var twice = s.kept.size()
    var still = s.alias()

    if filled == 3 && again == 1 && twice == 2 && still == 1 && s.kept.size() == 1 {
        return 0
    }

    return 1
}
