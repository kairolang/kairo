// A read by value copies a std::vector and moves a Kairo vector. Out of a
// local the compiler follows the move; out of a field of self it compiles,
// and the field is empty for whoever reads it next through another name.
//
// `snapshot` copies `items` today. The tool writes `.copy()` there
// (expected/). `after/` is the same program rewritten by hand without it:
// it compiles, `seen` is 0 where it was 1, and expected.moves names the
// read.

ffi "c++" import "vector"

class Queue {
    pub var items: cxx::std::vector<u32>

    fn Queue(self) = default

    pub fn snapshot(self) -> cxx::std::vector<u32> {
        return self.items
    }
}

fn count(q: *Queue) -> usize {
    var now = q->snapshot()
    return now.size()
}

pub fn main() -> i32 {
    var q = Queue()
    q.items.push_back(1)
    var *p   = &q
    var n    = count(p)
    var seen = q.items.size()

    if n == 1 && seen <= 1 {
        return 0
    }

    return 1
}
