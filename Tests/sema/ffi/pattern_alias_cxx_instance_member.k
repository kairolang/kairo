// A member type of an imported template's instance, named through a
// generic record's alias to that template over its own parameter
// (`S<i64>::V::value_type`, `type V = cxx::std::vector<T>`), is the
// instance's member at S's arguments: i64, the type a named alias
// (`type V2 = S<i64>::V`) gives. Also through a second pattern alias
// (`Outer<i64>::In::V`) and as an alias's target.
ffi "c++" import "vector"

struct <T> S {
    type V = cxx::std::vector<T>
}

struct <T> Outer {
    type In = S<T>
}

type V2 = S<i64>::V
type VT = S<i64>::V::value_type

fn main() -> i32 {
    var a: S<i64>::V::value_type = 3
    var b: Outer<i64>::In::V::value_type = 4
    var c: VT = 5
    var d: V2::value_type = 6
    var pa: *i64 = &a
    var pb: *i64 = &b
    var pc: *i64 = &c
    var pd: *i64 = &d
    return (*pa + *pb + *pc + *pd) as i32
}

// --- lit wiring ---
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --allow-empty
// CHECK-NOT: error
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 18
