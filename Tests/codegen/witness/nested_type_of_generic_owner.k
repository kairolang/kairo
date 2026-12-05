// witness/nested_type_of_generic_owner.k -- exit 46
// Kairo containers and generic calls over a type nested in a generic class,
// named in the class's own body: `[Self::Op]` there is a vector of
// `Writer<T>::Op`, so its instances (and the element's witnesses) are the
// ones each `Writer<X>` names, never one over the pattern with T unbound.
// Shapes: a nested struct that holds T and one that does not, a pointer
// element, a nested enum, a struct two levels down, a generic function and
// an interface-bound function called with the nested type, and two
// instances of the owner.
interface Weighed {
    fn weight(self) -> i32
}

fn <X> first_of(xs: [X]) -> X? {
    if xs.size() == 0 {
        return null
    }

    return xs[0]
}

fn <X impl Weighed> weigh(x: X) -> i32 {
    return x.weight()
}

class <T> Writer {
    struct Op {
        var v: T
        var k: i32
    }

    struct Tag {
        var n: i32
    }

    enum Mode { On, Off }

    class Mid {
        struct Leaf {
            var n: i32
        }

        pub var leaves: [Self::Leaf]

        fn Mid(self) { }
    }

    class Item impl Weighed {
        pub var w: i32 = 0

        fn Item(self, w: i32) {
            self.w = w
        }

        fn weight(self) -> i32 {
            return self.w
        }
    }

    priv var _ops:   [Self::Op]
    priv var _ptrs:  [*Self::Op]
    priv var _tags:  [Self::Tag]
    priv var _modes: [Self::Mode]
    priv var _mid:   Self::Mid
    priv var _vals:  [T]

    fn Writer(self) { }

    fn add(self, v: T, k: i32) {
        self._vals.push(v)
        self._ops.push(Self::Op { v: v, k: k })
        self._tags.push(Self::Tag { n: k })
        self._modes.push(
            if (k > 2) => (Self::Mode::On) else => (Self::Mode::Off),
        )

        self._mid.leaves.push(Self::Mid::Leaf { n: k })
    }

    fn link(self) {
        self._ptrs.clear()
        for var i: usize = 0; i < self._ops.size(); i++ {
            self._ptrs.push(&self._ops[i])
        }
    }

    fn sum(self) -> i32 {
        self.link()
        var n: i32 = 0
        for var i: usize = 0; i < self._ptrs.size(); i++ {
            n += self._ptrs[i]->k + self._tags[i].n + self._mid.leaves[i].n
            if self._modes[i] == Self::Mode::On {
                n += 1
            }
        }

        var f? = first_of(self._tags.copy())
        if f != null {
            n += unwrap!(f).n
        }

        return n + weigh(Self::Item(2))
    }
}

fn main() -> i32 {
    var w = Writer<i32>()
    w.add(1, 2)
    w.add(3, 4)
    var u = Writer<f64>()
    u.add(1.5, 5)
    // w: 3 * (2 + 4) + 1 (one On) + 2 (first tag) + 2 (item) = 23
    // u: 3 * 5 + 1 + 5 + 2 = 23
    return w.sum() + u.sum()
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 46
