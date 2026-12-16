// An eval call with explicit generic arguments as an array length keeps
// them: `[i32; sz<i32>()]` is computed by the call over i32, and
// `sz<i32>()` and `sz<i64>()` are two different lengths. A value argument
// (`scaled<3>()`) and a generic parameter (`sz<T>()` in a generic body)
// are kept the same way. An explicit argument wins over the one the call's
// value arguments would deduce: `sz2<i64>(1)` is 8, where `sz2(1)` is 4.
// A callee's generic value argument that is itself computed
// (`scaled<N + 1>()`) inside an eval call's arguments leaves the outer
// call's other arguments as they were: its string argument still counts
// as one. `sz2` reads a nullable, which Sema does not compute: its call
// stays a call.

eval fn <T> sz() -> usize { return sizeof(T) }
eval fn <eval K: usize> scaled() -> usize { return K * 2 }
eval fn <T> sz2(x: T) -> usize { var m: usize? = sizeof(T)  return m ?? 0 }
eval fn g(n: usize, s: string) -> usize { return n }

type A4 = [i32; sz<i32>()]

fn <T> last_of() -> i32 {
    var a: [i32; sz<T>()]
    a[sz<T>() - 1] = 5
    return a[sz<T>() - 1]
}

fn <eval N: usize> nested() -> i32 {
    var a: [i32; g(scaled<N + 1>(), "ab")]
    a[5] = 6
    return a[5]
}

fn main() -> i32 {
    var a: A4 = [1, 2, 3, 4]
    var b: [i32; sz<i64>()] = [1, 2, 3, 4, 5, 6, 7, 8]
    var c: [i32; scaled<3>()] = [1, 2, 3, 4, 5, 6]
    var d: [i32; sz2<i64>(1)] = [1, 2, 3, 4, 5, 6, 7, 8]
    return a[3] + b[7] + c[5] + last_of<i16>() + d[7] + nested<2>() - 37
        // 4 + 8 + 6 + 5 + 8 + 6 == 37
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR-LABEL: CODEGEN C++: {{.*}}generic_call_extent.k
// IR-DAG:  ::generic_call_extent::sz<{{[^>]*}}>()]
// IR-DAG:  signed int c[6] =
// IR-DAG:  ::generic_call_extent::sz2<{{[^>]*}}>(1)]

// No call of an eval fn here is spelled without its generic arguments,
// anywhere in the output.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=BARE
// BARE-NOT:  ::generic_call_extent::sz()
// BARE-NOT:  ::generic_call_extent::sz2(
// BARE-NOT:  ::generic_call_extent::scaled()

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

// REQUIRES: clang
