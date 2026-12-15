// A static member of a generic base, named through a class deriving it, is
// the base instance's: `N::mk` of `class N derives P<i32>` runs with
// T := i32, as `P<i32>::mk` does. The path is the only place the base's
// arguments could come from and N has none, so the backend was given the
// template `P` without any.
//
// Each check returns its own code on failure; 0 is a pass.

class <T> P {
    pub static count: i32 = 5
    pub eval   K:     i32 = sizeof T as i32
    pub static fn mk(x: i32) -> i32 {
        return x + (sizeof T as i32)
    }

    pub static fn id(x: T) -> T {
        return x
    }

    pub static fn none() -> [T] {
        return []
    }

    pub static fn opt(x: i32 = sizeof T as i32) -> i32 {
        return x
    }

    pub static fn <V> two(v: V) -> i32 {
        return (sizeof T + sizeof V) as i32
    }

    pub static fn over(x: i32) -> i32 {
        return 1
    }

    pub static fn over(x: T, y: T) -> i32 {
        return 1 + (sizeof T as i32)
    }

    pub class In {
        pub var v: T
        pub fn In(self, v: T) {
            self.v = v
        }
    }
}

// A partial specialization's statics are typed over its own parameter.
class <T> P<*T> {
    pub static fn mk(x: i32) -> i32 {
        return x + 100 + (sizeof T as i32)
    }
}

class <T> R {
    pub static fn size() -> i32 {
        return sizeof T as i32
    }
}

class <...E> Pack {
    pub static total: i32 = 4
    pub static fn same(x: i32) -> i32 {
        return x
    }
}

class <T> Outer {
    pub class Nested {
        pub static seen: i32 = 3
        pub static fn size() -> i32 {
            return sizeof T as i32
        }
    }
}

class Plain {
    pub static fn three() -> i32 {
        return 3
    }
}

class N derives P<i32> { }
class M derives N { }
class <U> Q derives P<[U]> { }
class QI derives Q<i32> { }
class OfPointer derives P<*i64> { }
class TwoBases derives P<i16>, R<i64> { }
class OfPack derives Pack<i32, i64> { }
class OfNested derives Outer<i64>::Nested { }
class OfPlain derives Plain { }
class <U> GenericOfPlain derives Plain { }
type Alias = N

class Shadow derives P<i32> {
    pub static fn mk(x: i32) -> i32 {
        return 50
    }
}

// The derived class's own body, concrete and generic.
class Own derives P<i32> {
    pub static fn run() -> i32 {
        return Own::mk(3) + Self::two<i64>(1) + Self::K
    }
}

class <U> GenericOwn derives P<[U]> {
    pub static fn run() -> i32 {
        return GenericOwn::mk(3) + Self::two<i32>(1) + Self::two(1) + Self::count + Self::K
    }
}

// Through a parameter bounded by the base.
fn <A derives P<i32>> through_bound() -> i32 {
    return A::mk(3) + A::two<i64>(1) + A::K
}

fn functions() -> i32 {
    if N::mk(3) != 7 {
        return 1
    }

    if M::mk(3) != 7 {
        return 2
    }

    if Alias::mk(3) != 7 {
        return 3
    }

    var vec = sizeof [i32] as i32
    if Q<i32>::mk(3) != 3 + vec {
        return 4
    }

    if QI::mk(3) != 3 + vec {
        return 5
    }

    if OfPointer::mk(3) != 111 {
        return 6
    }

    if TwoBases::mk(3) + TwoBases::size() != 13 {
        return 7
    }

    if OfPack::same(3) != 3 {
        return 8
    }

    if OfNested::size() != 8 {
        return 9
    }

    if OfPlain::three() + GenericOfPlain<i32>::three() != 6 {
        return 10
    }

    if Shadow::mk(3) != 50 {
        return 11
    }

    return 0
}

fn signatures() -> i32 {
    var a: i32 = N::id(6)
    if a != 6 {
        return 20
    }

    var none = N::none()
    none.push(4)
    if none[0] != 4 {
        return 21
    }

    if N::opt() + N::opt(1) != 5 {
        return 22
    }

    if N::two<i64>(3) != 12 {
        return 23
    }

    if N::two(true) != 5 {
        return 24
    }

    if N::over(1) + N::over(1, 2) != 6 {
        return 25
    }

    var f = N::mk
    if f(3) != 7 {
        return 26
    }

    var g = N::two<i64>
    if g(3) != 12 {
        return 27
    }

    return 0
}

fn fields() -> i32 {
    if N::count != 5 {
        return 40
    }

    N::count = 11
    M::count += 1
    if P<i32>::count != 12 {
        return 41
    }

    var p: *i32 = &N::count
    *p = 9
    if M::count != 9 {
        return 42
    }

    if P<i64>::count != 5 { // another instance's own
        return 43
    }

    if N::K + M::K != 8 {
        return 44
    }

    if OfPack::total != 4 {
        return 45
    }

    if OfNested::seen != 3 {
        return 46
    }

    var i: N::In = M::In(8)
    if i.v != 8 {
        return 47
    }

    return 0
}

fn bodies() -> i32 {
    var vec = sizeof [i32] as i32
    if Own::run() != 7 + 12 + 4 {
        return 60
    }

    if GenericOwn<i32>::run() != 3 + vec + 2 * (vec + 4) + 5 + vec {
        return 61
    }

    if through_bound<N>() != 7 + 12 + 4 {
        return 62
    }

    return 0
}

fn main() -> i32 {
    var r = functions()
    if r == 0 {
        r = signatures()
    }

    if r == 0 {
        r = fields()
    }

    if r == 0 {
        r = bodies()
    }

    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
