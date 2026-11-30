// What decides a use through self.dyn() in a generic base.
//
// The front end resolves such a use once per instance, so the walk cannot
// say what it reaches, and a Kairo vector used that way does not build:
// its members are looked up by name in C++. Two things decide it.
//
// A local whose type is written says what the expression is. `kept`
// takes the value of `twice`, `seen` points at the field `seen`, and
// `held` at a field one step further (`box.items`, with a statement
// that starts with `*` right after it): each is tied to the
// declaration it names, the members used on it are read like any other,
// and the classes convert with the locals.
//
// A name may only look like a use. The base calls `emit` on a `Sink`, and
// `Log::emit` and `Other::emit` take a vector under the same name and
// count: the text cannot tell them apart. `released.tsv` records that a
// person read those calls against `Log`: `Log::emit` converts.
// `Other::emit` is not on the list and stays as it is.

ffi "c++" import "vector"

class Sink {
    pub var count: u32 = 0

    fn Sink(self) = default

    pub fn emit(self, n: u32) {
        self.count += n
    }
}

/// Move-only, as the compiler's own bases are: a class that holds a Kairo
/// vector is, and a derived class's category must match its base's.
class <D: type> Visitor {
    @move
    fn Visitor(self, other: Self) = default
    fn Visitor(self) = default
    pub var hits: u32 = 0

    pub fn dyn(self) -> unsafe *D {
        return unsafe ((&self) as *D)
    }

    pub fn run(self, n: u32) -> usize {
        var extra = cxx::std::vector<u32>()
        extra.push_back(n)
        var kept: cxx::std::vector<u32>  = self.dyn()->twice(extra)
        var seen: *cxx::std::vector<u32> = &self.dyn()->seen
        seen->push_back(n)
        var hits: *u32                   = &self.hits
        var held: *cxx::std::vector<u32> = &self.dyn()->box.items
        *hits += 1
        held->push_back(n)
        var s = self.dyn()->sink()
        s->emit(n)
        return kept.size() + seen->size() + held->size() - 1
    }
}

class Box {
    pub var items: cxx::std::vector<u32>

    fn Box(self) = default
}

class Collect derives Visitor<Collect> {
    pub var seen: cxx::std::vector<u32>
    pub var box:  Box
    var     out:  Sink

    fn Collect(self) = default

    pub fn sink(self) -> *Sink {
        return &self.out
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

class Log {
    pub var lines: usize = 0

    fn Log(self) = default

    pub fn emit(self, const words: cxx::std::vector<u32>) {
        self.lines += words.size()
    }
}

class Other {
    pub var lines: usize = 0

    fn Other(self) = default

    pub fn emit(self, const words: cxx::std::vector<u32>) {
        self.lines += words.size()
    }
}

pub fn main() -> i32 {
    var c = Collect()
    var n = c.run(3)

    var l = Log()
    var w = cxx::std::vector<u32>()
    w.push_back(1)
    l.emit(w)

    var o = Other()
    var v = cxx::std::vector<u32>()
    v.push_back(2)
    o.emit(v)

    if n == 3 && l.lines == 1 && o.lines == 1 {
        return 0
    }

    return 1
}
