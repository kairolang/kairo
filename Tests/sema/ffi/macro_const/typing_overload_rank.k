// REQUIRES: host-x86_64, host-linux
// RUN: rm -f %t.exe && rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 12
// A C macro's C type decides an imported overload, as it does in C++. On
// LP64 `long` and `long long` are both i64, so the Kairo kind alone ties
// `f(long)` and `f(long long)`: the C rank keeps them apart. `L1` is a
// `long` and calls f(long) (1); `LL1` is a `long long` and calls
// f(long long) (2). A plain `1` against the same pair is ambiguous, as in
// C++ (cxx_int_literal_overload_ambig.k).
ffi "c++" import "typing_dev.h"

fn main() -> i32 {
    return f(L1!) * 10 + f(LL1!)
}
