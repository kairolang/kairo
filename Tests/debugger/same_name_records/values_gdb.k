// gdb on the program of app.k: each `Holder<Circle>` and each `Circle?`
// is read through its own `Circle`.

fn main() -> i32 { return 0 }

// --- lit wiring ---
// REQUIRES: gdb
// RUN: rm -f %t.exe
// RUN: %kairo -g -O0 %S/app.k -o %t.exe --cache-dir %t.cache
// RUN: %gdb -nx -batch -ex 'break app::stop' -ex run -ex up -ex 'p v_left' -ex 'p v_right' -ex 'p v_left_opt' -ex 'p v_right_opt' -ex 'whatis v_left' -ex 'whatis v_right' %t.exe 2>&1 | %FileCheck %s
// CHECK:      $1 = {item = {r = 1.5}}
// CHECK-NEXT: $2 = {item = {w = 3, h = 4}}
// CHECK-NEXT: $3 = {tag = Value, {Value = {v = {r = 1.5}}}}
// CHECK-NEXT: $4 = {tag = Value, {Value = {v = {w = 3, h = 4}}}}
// CHECK-NEXT: type = struct left::Holder<left::Circle>
// CHECK-NEXT: type = struct left::Holder<right::Circle>
