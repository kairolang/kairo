// A generic array under the limit compiles and runs at every instance.

fn <T> last(x: T) -> T {
    var r = [x; 4]
    return r[3]
}

class <T> Triple {
    var a: [T; 3]

    fn set(self, x: T) {
        var l: [T; 3] = [x; 3]
        for var i: usize = 0; i < 3; ++i {
            self.a[i] = l[i]
        }
    }
}

fn main() -> i32 {
    var t: Triple<i64>
    t.set(7)
    if last(5i64) != 5 || last(9u8) != 9 || t.a[2] != 7 {
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
