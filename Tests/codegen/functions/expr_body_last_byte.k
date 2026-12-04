// An expression-bodied function in the main file whose literal body is the
// last byte of the file, with no newline after it, compiles and runs. The
// `return` keyword the backend form needs is read inside the statement's
// own range, which is one byte here. The wiring sits at the top because the
// file must end right after `= 7`.
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 7
fn main() -> i32 { return g() as i32 }
fn g() -> u32 = 7