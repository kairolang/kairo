// A file's main is a function the file may call, like any other. The program's
// entry is the global main, which calls it.

var calls: i32 = 0

fn main() -> i32 {
    calls += 1
    if calls < 3 {
        return main()
    }

    return calls
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 3
