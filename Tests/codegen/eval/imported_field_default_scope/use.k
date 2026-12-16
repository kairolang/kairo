// A field's default is read in the file that writes it, also when another
// module fills it in: `Big` here must never stand for lib.k's `Two`.
struct Big {
    pub var a: [i64; 8]
}

import self::lib

class <eval P: lib::One> A {
    fn A(self) { }
    fn v(const self) -> usize { return P.v }
}

class <eval P: lib::List> B {
    fn B(self) { }
    fn v(const self) -> usize { return P.v[0] * 10 + P.v[1] }
}

class <eval P: lib::Written> C {
    fn C(self) { }
    fn v(const self) -> usize { return P.s.v }
}

class <eval P: lib::Unwritten> D {
    fn D(self) { }
    fn v(const self) -> usize { return P.s.v }
}

class <eval P: lib::Of<i32>> E {
    fn E(self) { }
    fn v(const self) -> usize { return P.v }
}

fn main() -> i32 {
    if A<(lib::One { })>().v() != 2 {
        return 1
    }

    if B<(lib::List { })>().v() != 21 {
        return 2
    }

    if C<(lib::Written { })>().v() != 2 {
        return 3
    }

    if D<(lib::Unwritten { })>().v() != 2 {
        return 4
    }

    return if E<(lib::Of<i32> { })>().v() == 6 => 0 else => 5
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
