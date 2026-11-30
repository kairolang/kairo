// An explicit base call, `Base::visit(self, n)`, passes self by
// reference: the record is not copied there.
//
// `Walker` holds `seen`, and the only place that reads a Walker whole is
// such a call, so `seen` converts. `Snap` holds `rows` and is copied by
// value in `keep`: that copy is real, so `rows` is held. Base and Walker
// are move-only already, as the compiler's passes are.

ffi "c++" import "vector"

class Base {
    fn Base(self) = default
    @move fn Base(self, other: Self) = default

    fn visit(self, n: u32) -> u32 {
        return n + 1
    }
}

class Walker derives Base {
    pub var seen: cxx::std::vector<u32>

    fn Walker(self) = default
    @move fn Walker(self, other: Self) = default

    fn step(self, n: u32) -> u32 {
        self.seen.push_back(n)
        return Base::visit(self, n)
    }
}

class Snap {
    pub var rows: cxx::std::vector<u32>

    fn Snap(self) = default
}

fn keep(const s: Snap) -> Snap {
    var t = s
    return t
}

fn main() -> i32 {
    var w = Walker()
    var s = Snap()
    s.rows.push_back(w.step(1))
    var t = keep(s)
    if t.rows.size() != 1 || w.seen.size() != 1 {
        return 1
    }

    return 0
}
