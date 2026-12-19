import lib::*

// An eval binding of a string, or of a class that holds one, is destroyed in a
// constant expression, so the string's destructor and the constants it reads
// are defined before the binding in every file that imports it. Without
// that, the constant destruction of NAME and TAG fails in this file.

fn main() -> i32 {
    return (NAME.size() + TAG.label.size()) as i32 // 5 + 3 == 8
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 8
