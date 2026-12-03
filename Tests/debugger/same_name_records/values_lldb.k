// lldb on the program of app.k: each `Holder<Circle>` and each `Circle?`
// is read through its own `Circle`.

fn main() -> i32 { return 0 }

// --- lit wiring ---
// REQUIRES: lldb
// RUN: rm -f %t.exe
// RUN: %kairo -g -O0 %S/app.k -o %t.exe --cache-dir %t.cache
// RUN: %lldb -x -b -o 'b app::stop' -o run -o up -o 'frame variable v_left v_right v_left_opt v_right_opt' %t.exe | %FileCheck %s
// CHECK:      (left::Holder<left::Circle>) v_left = {
// CHECK-NEXT:   item = (r = 1.5)
// CHECK:      (left::Holder<right::Circle>) v_right = {
// CHECK-NEXT:   item = (w = 3, h = 4)
// CHECK:      (left::Circle?) v_left_opt = {
// CHECK:            v = (r = 1.5)
// CHECK:      (right::Circle?) v_right_opt = {
// CHECK:            v = (w = 3, h = 4)
