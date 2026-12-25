// No function of a user file gets an attribute without -finfer-purity, a
// written promise included. With the flag a written promise gets it, and so
// does a function that keeps the promise without saying so.

fn plain(x: i32) -> i32 {
    return x * x
}

fn written(x: i32) const -> i32 {
    return x + 1
}

fn main() -> i32 {
    return plain(2) + written(3) - 8
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=OFF --implicit-check-not="(({{pure|const}})) signed int plain(" --implicit-check-not="(({{pure|const}})) signed int written("
// OFF: signed int written(
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=ON
// ON-DAG: __attribute{{(__)?}}((const)) signed int plain(
// ON-DAG: __attribute{{(__)?}}((const)) signed int written(
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: cd %S/inputs/imported_helper && %kairo main.k -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 10
