// A default of a generic function, called from a generic body whose call
// still names the body's own parameter: the call has no instance, and the
// default is filled with the body's arguments, then substituted per instance.

fn <T> gpick(x: T, y: i32 = 7) -> i32 { return y }

// written argument
fn <U> written(x: U) -> i32 { return gpick<U>(x) }

// deduced argument
fn <U> deduced(x: U) -> i32 { return gpick(x) }

// a default whose type is the parameter itself
fn <T: type> gdef(x: i32, y: T = T()) -> T { return y }
fn <U: type> through(x: i32) -> U { return gdef<U>(x) }

// an explicit argument still beats the default
fn <U> given(x: U) -> i32 { return gpick<U>(x, 3) }

fn main() -> i32 {
    if written<i64>(5) != 7 { return 1 }
    if deduced(2.5) != 7 { return 2 }
    if through<i32>(4) != 0 { return 3 }
    if given<u8>(1) != 3 { return 4 }
    if gpick(3) != 7 { return 5 }
    return 0
}

// --- lit wiring ---
// RUN: { %kairo -fduck-generics --type-check-only %s 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|Internal Compiler Error}}
// RUN: rm -f %t.exe && rm -rf %t.d
// RUN: { %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|Internal Compiler Error}}
// RUN: %t.exe
