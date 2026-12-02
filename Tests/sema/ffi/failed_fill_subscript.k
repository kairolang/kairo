// A C++ class template whose fill fails (its static_assert rejects the key),
// read and written through a subscript in a method: the build reports the
// template's own error and the subscript ends without an internal error.

ffi "c++" import "failed_fill_subscript.h"

class Dir {
    pub var kids: M<string, i32>

    fn Dir(self) {}

    fn get(self, k: string) -> i32 {
        var e = self.kids[k.copy()]
        self.kids[k.copy()] = e + 1
        return self.kids[k]
    }
}

fn main() -> i32 {
    var d = Dir()
    return d.get("a")
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo -I %S/inputs %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not='[I0' --implicit-check-not='no terminal state'
// RUN: rm -f %t.exe
// RUN: { %kairo -I %S/inputs %s -o %t.exe 2>&1 || true; } | %FileCheck %s --implicit-check-not='[I0' --implicit-check-not='no terminal state'
// CHECK: byte keys only
