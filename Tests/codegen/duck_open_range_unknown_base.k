// An open range indexing a value only the instance can type (the result of
// a duck call in a mixin body) is a slice index like any other: no SC085E
// "an open range is only valid as a slice index". The subscript is spelled
// per instance.

class Host derives Mixin<Host> {
    var data: [i32; 4] = [10, 20, 30, 40];
    fn xs(self) -> [const i32;] { return self.data; }
}

class <T: type> Mixin {
    inline fn dyn(self) -> *T { return unsafe (&self as *T); }

    pub fn go(self) -> i32 {
        const s = self.dyn()->xs()[1..];
        const t = self.dyn()->xs()[..2];
        return s[0] + t[1];
    }
}

fn main() -> i32 { var h = Host(); return h.go() }

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: { %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// RUN: %t.exe; test $? -eq 40
