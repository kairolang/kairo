// In a generic body a temporary `[const T;]` or `*T?` is written as a plain
// local or operand: whatever `T` is, neither has a destructor, so nothing sees
// where it ends. A `T?` and a nullable array of `T` may have one, and keep
// storage that lives to the end of the statement.

import std::io::println

fn <T> first(s: [const T;]) -> T {
    unsafe {
        var unsafe *lo = unwrap!(s.c_ptr()) as unsafe *const T
        return *lo
    }
}

fn <T> cut(s: [const T;]) -> [const T;] {
    return s
}

fn <T> twice(s: [const T;]) -> usize {
    return cut<T>(s).size() + cut<T>(s).size()
}

fn <T> maybe(x: T) -> T? {
    return x
}

fn <T> set(const v: T?) -> i32 {
    return if v == null => 0 else => 1
}

fn <T> both(x: T, y: T) -> i32 {
    return set<T>(maybe<T>(x)) + set<T>(maybe<T>(y))
}

fn <T> pair(x: T, y: T) -> [T; 2]? {
    var a: [T; 2] = [x, y]
    return a
}

fn <T> full(const v: [T; 2]?) -> i32 {
    return if v == null => 0 else => 2
}

fn <T> pairs(x: T, y: T) -> i32 {
    return full<T>(pair<T>(x, y)) + full<T>(pair<T>(x, y))
}

fn <T> same(p: *T?) -> *T? {
    return p
}

fn <T> either(p: *T?, z: T) -> T {
    return if same<T>(p) == null => z else => *unwrap!(same<T>(p))
}

fn main() -> i32 {
    var x           = 3
    var a: [i32; 3] = [4, 5, 6]
    println(
        f"{first<i32>(a)} {twice<i32>(a)} {both<i32>(7, 8)} {pairs<i32>(8, 9)} {either<i32>(&x, 1)}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR: CODEGEN C++: {{.*}}temp_generic_view_plain_local.k
// IR-LABEL: inline T first(
// IR-NOT: __kairo_urf
// IR: ::builtin::Null<const T *> __kairo_unwrap{{[0-9]+}} = s.c_ptr();
// IR-NOT: __kairo_urf
// IR-LABEL: inline decltype(sizeof(0)) twice(
// IR-NOT: __kairo_urf
// IR: __kairo_ord{{[0-9]+}} = {{.*}}cut<T>(s).size();
// IR-NOT: __kairo_urf
// IR-LABEL: inline signed int both(
// IR: ::__kairo_urf< ::builtin::Null<T>>
// IR-LABEL: inline signed int pairs(
// IR: ::__kairo_urf< ::builtin::Null< ::__kairo_za<T, 2
// IR-LABEL: inline T either(
// IR-NOT: __kairo_urf
// IR: ::builtin::Null<T *> __kairo_unwrap{{[0-9]+}} = {{.*}}same<T>(p);
// IR-NOT: __kairo_urf
// IR-LABEL: class T> T either(

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: 4 6 2 4 3
