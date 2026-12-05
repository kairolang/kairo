// --cxx-define and --cxx-undefine apply in command-line order, as clang's
// -D and -U do: the last word for a name wins. A file with no ffi header
// answers `defined!` from the target's predefines.
eval if defined!(KAIRO_ORDER_X) {
    fn flag() -> i32 {
        return 1
    }
} else {
    fn flag() -> i32 {
        return 2
    }
}

fn main() -> i32 {
    return flag()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.e %t.f %t1.exe %t2.exe %t3.exe
// RUN: %kairo %s --cxx-undefine KAIRO_ORDER_X --cxx-define KAIRO_ORDER_X -o %t1.exe --cache-dir %t.d
// RUN: %t1.exe; test $? -eq 1
// RUN: %kairo %s --cxx-define KAIRO_ORDER_X --cxx-undefine KAIRO_ORDER_X -o %t2.exe --cache-dir %t.e
// RUN: %t2.exe; test $? -eq 2
// RUN: %kairo %s --cxx-define=KAIRO_ORDER_X --cxx-undefine=KAIRO_ORDER_X --cxx-define=KAIRO_ORDER_X -o %t3.exe --cache-dir %t.f
// RUN: %t3.exe; test $? -eq 1
