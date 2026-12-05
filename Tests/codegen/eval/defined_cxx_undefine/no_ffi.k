// `defined!` in a file with no ffi header answers from the target's
// predefines, which carry --cxx-define and --cxx-undefine as `#define` and
// `#undef` lines: a name defined and then undefined there is not defined.
eval if defined!(KAIRO_EVAL_CXX_FLAG) {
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
// RUN: %kairo %s -o %t1.exe --cache-dir %t.d
// RUN: %t1.exe; test $? -eq 2
// RUN: %kairo %s --cxx-define KAIRO_EVAL_CXX_FLAG -o %t2.exe --cache-dir %t.e
// RUN: %t2.exe; test $? -eq 1
// RUN: %kairo %s --cxx-define KAIRO_EVAL_CXX_FLAG --cxx-undefine KAIRO_EVAL_CXX_FLAG -o %t3.exe --cache-dir %t.f
// RUN: %t3.exe; test $? -eq 2
