// A string hole that a later hole's call could write is put at its turn,
// read through a reference to the string: no copy of it is made, and the
// buffer is created there, before the later hole runs.

var S: string = "a"

fn set_s() -> i32 {
    S = "bb"
    return 0
}

fn show() -> string {
    return f"{S}{set_s()}{S}"
}

fn main() -> i32 {
    return show().size() as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-ir 2>/dev/null | %FileCheck %s
// CHECK-LABEL: show() noexcept {
// CHECK:       auto && __kairo_arg0 ={{.*}}::S);
// CHECK-NEXT:  FmtBuf __kairo_fmt{{[0-9]+}} ={{.*}}__kairo_arg0.size(){{.*}};
// CHECK-NEXT:  put_str(__kairo_arg0, 0);
// CHECK-NEXT:  __kairo_arg{{[0-9]+}} ={{.*}}set_s();
// CHECK-NEXT:  auto && __kairo_arg{{[0-9]+}} ={{.*}}::S);
// CHECK-NOT:   copy
// CHECK:       finish()
