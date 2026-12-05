// `usize` and `u64` are one C++ type on a 64-bit Linux target, but an
// extension of a primitive is a scope of its own in the backend, not a
// member of the type: `extend u64` and `extend usize` may declare one
// member name, and each call reaches its own target's member. Same for
// `i64` / `isize`. A generic record's instances `V<u64>` / `V<usize>` are
// one class instead (cxx-sig-collision-safety-extend.k).

extend u64 {
    fn which(self) -> i32 {
        return 1
    }
}

extend usize {
    fn which(self) -> i32 {
        return 2
    }
}

extend i64 {
    fn which(self) -> i32 {
        return 3
    }
}

extend isize {
    fn which(self) -> i32 {
        return 4
    }
}

fn main() -> i32 {
    var a: u64   = 1
    var b: usize = 1
    var c: i64   = 1
    var d: isize = 1
    if a.which() * 1000 + b.which() * 100 + c.which() * 10 + d.which() != 1234 {
        return 1
    }

    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
