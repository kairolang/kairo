// Declarations the walk cannot tie to all of their uses, and the ones it
// can after all.
//
// A function reached through self.dyn(), which the front end resolves
// once per instance, is tied by what its call shows: `visit` takes one
// argument, the vector `seed`, and its value is dropped, so the two change
// together. A virtual method (`corners`) and an interface's requirement
// with what implements it (`items`) have one signature each and change
// together.
//
// These keep their class as it is (MANUAL): a function reached through
// self.dyn() whose result initialises a local (`twice`: its first call is
// a statement, its second is not, and every call counts; in a generic
// body C++ resolves what is done with `kept`, and a Kairo vector has no
// `size` there); a member read through self.dyn() (`seen`); a function
// used as a value; an operator; a closure's parameter; a field whose type
// is resolved only by another file. A constructor reached through
// `@create Owner(given)` is tied by that text (fixture creates), and
// `Owner` converts.

ffi "c++" import "vector"

import Late::{
    Log,
    Mention,
}

/// A visitor base in the shape of the compiler's own: it calls into the
/// class derived from it through dyn().
class <D: type> Visitor {
    fn Visitor(self) = default

    pub fn dyn(self) -> unsafe *D {
        return unsafe ((&self) as *D)
    }

    pub fn run(self, n: u32) -> usize {
        var seed = cxx::std::vector<u32>()
        seed.push_back(n)
        self.dyn()->visit(seed)
        var extra = cxx::std::vector<u32>()
        extra.push_back(n)
        self.dyn()->twice(extra)
        var kept = self.dyn()->twice(extra)
        return self.dyn()->seen.size() + kept.size() - 2
    }
}

class Collect derives Visitor<Collect> {
    pub var seen: cxx::std::vector<u32>

    fn Collect(self) = default

    pub fn visit(self, const xs: cxx::std::vector<u32>) {
        for x in xs {
            self.seen.push_back(x)
        }
    }

    pub fn twice(self, const xs: cxx::std::vector<u32>) -> cxx::std::vector<u32> {
        var out = cxx::std::vector<u32>()
        for x in xs {
            out.push_back(x)
            out.push_back(x)
        }

        return out
    }
}

class Shape {
    fn Shape(self) = default

    virtual fn corners(self) -> cxx::std::vector<u32> {
        var out = cxx::std::vector<u32>()
        out.push_back(4)
        return out
    }
}

interface Source {
    fn items(const self) -> cxx::std::vector<u32>
}

class Fixed impl Source {
    fn Fixed(self) = default

    fn items(const self) -> cxx::std::vector<u32> {
        var out = cxx::std::vector<u32>()
        out.push_back(1)
        return out
    }
}

class Tally {
    pub var n: usize = 0

    fn Tally(self) = default

    fn op + (const self, const xs: cxx::std::vector<u32>) -> usize {
        return self.n + xs.size()
    }
}

class Owner {
    pub var ids: cxx::std::vector<u32>

    fn Owner(self, const ids: cxx::std::vector<u32>) {
        self.ids = ids
    }
}

fn sum_all(const xs: cxx::std::vector<u32>) -> u32 {
    var sum: u32 = 0
    for x in xs {
        sum += x
    }

    return sum
}

pub fn main() -> i32 {
    var c       = Collect()
    var visited = c.run(3)

    var shape   = Shape()
    var corners = shape.corners()

    var fixed = Fixed()
    var items = fixed.items()

    var nums = cxx::std::vector<u32>()
    nums.push_back(2)
    nums.push_back(5)
    var f     = sum_all
    var total = f(nums)

    var tally = Tally()
    var added = cxx::std::vector<u32>()
    added.push_back(1)
    var summed = tally + added

    var given = cxx::std::vector<u32>()
    given.push_back(8)
    var *owner = @create Owner(given)
    var owned  = owner->ids.size()
    @destroy owner

    var sizes = cxx::std::vector<u32>()
    sizes.push_back(6)
    var count = fn (const xs: cxx::std::vector<u32>) -> usize {
        return xs.size()
    }

    var counted = count(sizes)

    var store = cxx::std::vector<Mention>()
    var log   = Log()
    log.entries = unsafe &store
    log.entries->push_back(Mention())

    var ok = visited == 1
        && corners.size() == 1
        && items.size() == 1
        && total == 7
        && summed == 1
        && owned == 1
        && counted == 1
        && store.size() == 1
    if ok {
        return 0
    }

    return 1
}
