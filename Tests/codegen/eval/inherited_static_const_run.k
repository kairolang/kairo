// An eval constant or eval function a class inherits, named through the
// class where a value is computed at compile time: an array length
// (`[i32; N::K]`) and a generic value argument (`Buf<N::K>`). It is the
// base instance's, so `class N derives P<i32>` reads P at T := i32. The
// classes follow their uses: a base is resolved when the path asks for it.
//
// Each check returns its own code on failure; 0 is a pass.

class <eval X: usize> Buf {
    pub static fn n() -> i32 {
        return X as i32
    }
}

fn lengths() -> i32 {
    var a: [i32; N::K]
    if a.size() != 4 {
        return 1
    }

    var b: [i32; N::L]
    if b.size() != 7 {
        return 2
    }

    var c: [i32; N::s()]
    if c.size() != 4 {
        return 3
    }

    var d: [i32; N::add(2)]
    if d.size() != 6 {
        return 4
    }

    var e: [i32; N::K * 2 + N::L]
    if e.size() != 15 {
        return 5
    }

    var f: [i32; M::K]
    if f.size() != 4 {
        return 6
    }

    var g: [i32; Q<i64>::K]
    if g.size() != sizeof *i64 {
        return 7
    }

    var h: [i32; Alias::K]
    if h.size() != 4 {
        return 8
    }

    var i: [i32; N::In::J]
    if i.size() != 4 {
        return 9
    }

    var j: [i32; OfPlain::K]
    if j.size() != 3 {
        return 10
    }

    var k: [i32; OfPlain::s()]
    if k.size() != 3 {
        return 11
    }

    var m: [i32; Own::K]
    if m.size() != 9 {
        return 12
    }

    return 0
}

fn arguments() -> i32 {
    if Buf<N::K>::n() != 4 {
        return 20
    }

    if Buf<N::L>::n() != 7 {
        return 21
    }

    if Buf<N::s()>::n() != 4 {
        return 22
    }

    if Buf<N::K + 1>::n() != 5 {
        return 23
    }

    if Buf<M::s()>::n() != 4 {
        return 24
    }

    if Buf<Q<i64>::K>::n() != (sizeof *i64 as i32) {
        return 25
    }

    if Buf<Alias::K>::n() != 4 {
        return 26
    }

    if Buf<N::In::J>::n() != 4 {
        return 27
    }

    if Buf<P<i64>::In::J>::n() != 8 {
        return 28
    }

    if Buf<OfPlain::s()>::n() != 3 {
        return 29
    }

    var same: Buf<P<i32>::K> = Buf<N::K>() // one value, one type
    return 0
}

fn main() -> i32 {
    var r = lengths()
    if r == 0 {
        r = arguments()
    }

    if r == 0 && Body<i32>::run() != 8 {
        r = 40
    }

    return r
}

class <T> P {
    pub eval K: usize = sizeof T
    pub eval L: usize = 7
    pub static eval fn s() -> usize {
        return sizeof T
    }

    pub static eval fn add(x: usize) -> usize {
        return sizeof T + x
    }

    pub class In {
        pub eval J: usize = sizeof T
    }
}

class Plain {
    pub eval K: usize = 3
    pub static eval fn s() -> usize {
        return 3
    }
}

class N derives P<i32> { }
class M derives N { }
class <U> Q derives P<*U> { }
class OfPlain derives Plain { }
type Alias = N

class Own derives P<i32> {
    pub eval K: usize = 9
}

class <U> Body derives P<U> {
    pub static fn run() -> i32 {
        var a: [i32; Body::K]
        var b: [i32; Self::s()]
        return (a.size() + b.size()) as i32
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
