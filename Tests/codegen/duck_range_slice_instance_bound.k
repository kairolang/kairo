// A range index whose bound only the instance can type (a duck call in a
// mixin body) is still a slice index: the range is typed with the bounds an
// `op []` takes, and the slice's operator is resolved in the generic body.
// Every receiver form: a slice, a vector, a string, a fixed-array field, an
// open and an inclusive range, and both bounds from the instance.

class Host derives Mixin<Host> {
    fn lo(self) -> usize { return 1; }
    fn hi(self) -> usize { return 3; }
}

class <T: type> Mixin {
    var xs: [i32; 4] = [10, 20, 30, 40];
    inline fn dyn(self) -> *T { return unsafe (&self as *T); }

    pub fn slice_end(self) -> i32 {
        const s: [const i32;] = self.xs;
        const t = s[1..self.dyn()->hi()];
        return t[0] + t[1];
    }

    pub fn slice_open(self) -> i32 {
        const s: [const i32;] = self.xs;
        const t = s[self.dyn()->hi()..];
        const u = s[..self.dyn()->lo()];
        return t[0] + u[0];
    }

    pub fn array_field(self) -> i32 {
        const t = self.xs[1..=self.dyn()->lo()];
        return t[0] + (t.size() as i32);
    }

    pub fn vector_both(self) -> i32 {
        var v: [i32] = [1, 2, 3, 4];
        const t = v[self.dyn()->lo()..self.dyn()->hi()];
        return t[0] + t[1];
    }

    pub fn string_end(self, s: string) -> usize {
        const t = s[1..self.dyn()->hi()];
        return t.size();
    }
}

fn main() -> i32 {
    var h = Host();
    if h.slice_end() != 50 { return 1; }
    if h.slice_open() != 50 { return 2; }
    if h.array_field() != 21 { return 3; }
    if h.vector_both() != 5 { return 4; }
    if h.string_end("hello") != 2 { return 5; }
    return 0;
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: { %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// DIAG-NOT: I011W
// RUN: %t.exe
