// The only use of a conformance in the program is the condition itself:
// `i32` is Copyable, so the branch is taken. Kept to this one check, since
// any other use of i32's conformance in the program would answer for it.

fn <T> copies(x: T) -> i32 {
    eval if T impl Copyable {
        return 1
    }

    return 0
}

fn main() -> i32 {
    return copies(7)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 1
