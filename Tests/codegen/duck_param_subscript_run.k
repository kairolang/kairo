// A subscript on a `: type` parameter is the instance's own `op []`: written
// with its type argument or inferred, it reads and writes through a place
// `op []` and reads a value `op []`. The parameter is a copy, so a write
// through it leaves the argument alone.

struct Buf {
    var data: [i32; 4]

    fn op [](self, i: usize) -> *i32 {
        return &self.data[i]
    }
}

struct Doubler {
    var k: i32

    fn op [](const self, i: usize) -> i32 {
        return (i as i32) * self.k
    }
}

fn <T: type> pick(a: T, i: usize) -> i32 {
    return a[i]
}

fn <T: type> put(a: T, i: usize, v: i32) -> i32 {
    a[i] = v
    return a[i]
}

fn main() -> i32 {
    var b = Buf { data: [1, 2, 3, 4] }
    var d = Doubler { k: 5 }
    if pick(b, 2) != 3 {
        return 1
    }

    if pick<Doubler>(d, 4) != 20 {
        return 2
    }

    if put(b, 1, 9) != 9 {
        return 3
    }

    if b.data[1] != 2 {
        return 4
    }

    return pick(b, 3) + pick(d, 1) // 4 + 5
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: { %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// RUN: %t.exe; test $? -eq 9
