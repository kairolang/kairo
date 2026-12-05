// --cxx-undefine of one of the target's own predefines (`__unix`) in a file
// with no ffi header: `defined!` no longer sees it.
eval if defined!(__unix) {
    fn pick() -> i32 {
        return 1
    }
} else {
    fn pick() -> i32 {
        return 2
    }
}

fn main() -> i32 {
    return pick()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, host-linux
// RUN: rm -rf %t.d %t.e %t1.exe %t2.exe
// RUN: %kairo %s -o %t1.exe --cache-dir %t.d
// RUN: %t1.exe; test $? -eq 1
// RUN: %kairo %s --cxx-undefine __unix -o %t2.exe --cache-dir %t.e
// RUN: %t2.exe; test $? -eq 2
