// lldb on the program of kairo_names.k: a breakpoint set by a function's
// Kairo path, a backtrace of Kairo paths, and each variable with its
// type as Kairo writes it.

fn main() -> i32 { return 0 }

// --- lit wiring ---
// REQUIRES: lldb
// RUN: rm -f %t.exe
// RUN: %kairo -g -O0 %S/kairo_names.k -o %t.exe --cache-dir %t.cache
//
// Breakpoints by path: a module function, a member through its type, an
// operator, a closure through its function.
// RUN: %lldb -x -b -o 'b kairo_names::outer::inner::deep' -o 'b Circle::area' -o 'b Point::op +' -o 'b kairo_names::main::{closure#0}' %t.exe | %FileCheck %s --check-prefix=BREAK
// BREAK: Breakpoint 1: where = {{.*}}`kairo_names::outer::inner::deep + {{[0-9]+}} at kairo_names.k:
// BREAK: Breakpoint 2: where = {{.*}}`Circle::area + {{[0-9]+}} at kairo_names.k:
// BREAK: Breakpoint 3: where = {{.*}}`Point::op + + {{[0-9]+}} at kairo_names.k:
// BREAK: Breakpoint 4: where = {{.*}}`kairo_names::main::{closure#0} + {{[0-9]+}} at kairo_names.k:
//
// RUN: %lldb -x -b -o 'b kairo_names::outer::inner::deep' -o run -o bt %t.exe | %FileCheck %s --check-prefix=BT
// BT: frame #0: {{.*}}`kairo_names::outer::inner::deep(x=2) at kairo_names.k:
// BT: frame #1: {{.*}}`kairo_names::outer::shallow(x=2) at kairo_names.k:
// BT: frame #2: {{.*}}`kairo_names::main at kairo_names.k:
// BT: frame #3: {{.*}}`main at kairo_names.k:
//
// RUN: %lldb -x -b -o 'b kairo_names::mixed' -o run -o 'frame variable' -o up -o 'frame variable v_opt v_vec v_slice v_arr v_map v_set v_str v_tup v_maybe v_char v_fn v_parsed v_color v_circle v_inner v_box v_boxed v_circles v_twice' %t.exe | %FileCheck %s --check-prefix=VARS
// VARS:      frame #0: {{.*}}`kairo_names::mixed(xs=[i32;] @ {{.*}}, n=1, wide=2, small=4, p={{.*}}, raw={{.*}}, maybe=*i32? @ {{.*}}) at kairo_names.k:
// VARS:      ([i32;]) xs = {
// VARS:      (u64) n = 1
// VARS-NEXT: (u64) wide = 2
// VARS-NEXT: (i16) small = 4
// VARS-NEXT: (*i32) p = 0x
// VARS-NEXT: (unsafe *i32) raw = 0x
// VARS-NEXT: (*i32?) maybe = {
// VARS:      (i32?) v_opt = {
// VARS-NEXT:   tag = Value
// VARS:          Value = (v = 5)
// VARS:      ([i32]) v_vec = {
// VARS:      ([i32;]) v_slice = {
// VARS:      ([i32; 3]) v_arr = ([0] = 4, [1] = 5, [2] = 6)
// VARS:      ({string: i32}) v_map = {
// VARS:      ({i32}) v_set = {
// VARS:      (string) v_str = {
// VARS:      ((i32, string)) v_tup = {
// VARS-NEXT:   _0 = 1
// VARS:      (*i32?) v_maybe = {
// VARS:      (char) v_char = U+0061 U'a'
// VARS:      (fn (i32) -> i32) v_fn = {
// VARS:      (kairo_names::Parsed<f64>) v_parsed = {
// VARS-NEXT:   tag = Success
// VARS:          Success = (value = 3.25, used = 4)
// VARS:      (kairo_names::Color) v_color = Green
// VARS-NEXT: (kairo_names::Circle) v_circle = (r = 1)
// VARS-NEXT: (kairo_names::Circle::Inner) v_inner = (depth = 2)
// VARS-NEXT: (kairo_names::Box<i32>) v_box = (item = 3)
// VARS-NEXT: (kairo_names::Box<kairo_names::Circle>) v_boxed = {
// VARS-NEXT:   item = (r = 1)
// VARS:      ([kairo_names::Circle]) v_circles = {
// VARS:      (const i32) v_twice = 4
