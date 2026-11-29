// Vectors that look like obstacles.
//
// `events` holds a type nested in the class that declares it: a Kairo
// vector there needs that class complete where the field is declared,
// so it is left to a person. `join` has an overload that already takes
// the Kairo vector: respelling the C++ one would declare it twice, so it
// is removed in the same step as its caller's vector (`ids`), whose call
// then reaches the Kairo overload. `ranks` is sorted through its
// iterators: C++ takes those, not the vector; it is a temp, and an
// llvm::SmallVector has the same iterators. `left` and `right` are
// compared whole (`==`): a use the walk does not model, so their class is
// left to a person.

ffi "c++" import "vector"
ffi "c++" import "algorithm"

class Trace {
    struct Event {
        pub var at: u32 = 0
    }

    pub var events: cxx::std::vector<Trace::Event>

    fn Trace(self) = default

    pub fn mark(self, at: u32) {
        var e: Trace::Event
        e.at = at
        self.events.push_back(e)
    }
}

fn join(const v: cxx::std::vector<u32>) -> cxx::std::vector<u32> {
    var out = cxx::std::vector<u32>()
    for var i: usize = 0; i < v.size(); ++i {
        out.push_back(v[i])
    }

    return out
}

fn join(const v: [u32]) -> [u32] {
    return v.copy()
}

class Sides {
    pub var left:  cxx::std::vector<u32>
    pub var right: cxx::std::vector<u32>

    fn Sides(self) = default

    pub fn same(self) -> bool {
        return self.left == self.right
    }
}

pub fn main() -> i32 {
    var t = Trace()
    t.mark(3)

    var ids = cxx::std::vector<u32>()
    ids.push_back(2)
    var both = join(ids)

    var kairo: [u32]
    kairo.push(1)
    var same = join(kairo)

    var ranks = cxx::std::vector<u32>()
    ranks.push_back(9)
    ranks.push_back(4)
    cxx::std::sort(ranks.begin(), ranks.end())

    var s = Sides()
    s.left.push_back(1)
    s.right.push_back(1)

    var ok = t.events.size() == 1
        && both.size() == 1
        && same.size() == 1
        && ranks[0] == 4
        && s.same()
    if ok {
        return 0
    }

    return 1
}
