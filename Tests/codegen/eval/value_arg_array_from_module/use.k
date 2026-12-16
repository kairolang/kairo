// The class and the template its value is an argument of are another module's.
import self::lib

fn main() -> i32 {
    return lib::Reader<lib::Table<3>(10)>().at(2)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 12
