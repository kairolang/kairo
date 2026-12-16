// A pack expanded more than once into a callee whose elements are fixed: its
// class's (a method, a static, a constructor, an inherited one) or written in
// the call. Each expansion but the last copies its elements, and the pack
// stays whole for the next one (functions-parameters.mdx, Pack expansion and
// forwarding). Tag declares no transfer, so the C++ string in it shows a
// moved-from element as a short length.

ffi "c++" import "string"

class Tag {
    pub var v: cxx::std::string
    fn Tag(self, n: usize) {
        self.v.resize(n)
    }
}

fn len(const a: Tag, const b: i64) -> usize {
    return a.v.size() * 10 + b as usize
}

fn <...E> total(...xs: E) -> usize {
    return len(xs...)
}

class <...E> Row {
    pub var n: usize = 0

    fn Row(self, ...xs: E) {
        self.n = total(xs...)
    }

    static fn make(...xs: E) -> usize {
        return total(xs...)
    }

    fn add(self, ...xs: E) -> usize {
        return total(xs...)
    }

    fn twice(self, ...xs: E) -> usize {
        return self.add(xs...) * 100 + self.add(xs...)
    }

    fn looped(self, ...xs: E) -> usize {
        var out: usize = 0
        for var i = 0; i < 3; ++i {
            out = out * 100 + self.add(xs...)
        }

        return out
    }

    static fn mixed(...xs: E) -> usize {
        return Row<E...>::make(xs...) * 100 + total(xs...)
    }

    // a const pack is never moved from, so even one expansion copies
    fn fixed(self, const ...xs: E) -> usize {
        return self.add(xs...)
    }
}

class <...E> Sub derives Row<E...> {
    fn Sub(self, ...xs: E) {
        Row<E...>::Row(self, xs...)
    }

    fn both(self, ...xs: E) -> usize {
        return self.add(xs...) * 100 + self.twice(xs...) % 100
    }
}

fn <...E> built(...xs: E) -> usize {
    var a = Row<E...>(xs...)
    var b = Row<E...>(xs...)
    return a.n * 100 + b.n
}

fn <...E> written(...xs: E) -> usize {
    return total<E...>(xs...) * 100 + total<E...>(xs...)
}

fn main() -> i32 {
    var t        = Tag(3)
    var two: i64 = 2
    var r        = Row<Tag, i64>(t, two)
    if r.n != 32 {
        return 1
    }

    if r.twice(t, two) != 3232 {
        return 2
    }

    if r.looped(t, two) != 323232 {
        return 3
    }

    if Row<Tag, i64>::mixed(t, two) != 3232 {
        return 4
    }

    if r.fixed(t, two) != 32 {
        return 5
    }

    var s = Sub<Tag, i64>(t, two)
    if s.n != 32 || s.both(t, two) != 3232 {
        return 6
    }

    if built(t, two) != 3232 {
        return 7
    }

    if written(t, two) != 3232 {
        return 8
    }

    // the caller's own values were copied in
    return if t.v.size() == 3 && two == 2 => 0 else => 9
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
