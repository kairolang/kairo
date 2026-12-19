// gdb on the program of kairo_names.k: a breakpoint set by a function's
// Kairo path, a backtrace of Kairo paths, the types of variables as Kairo
// writes them, and the layout of an enum with payloads.

fn main() -> i32 { return 0 }

// --- lit wiring ---
// REQUIRES: gdb
// RUN: rm -f %t.exe
// RUN: %kairo -g -O0 %S/kairo_names.k -o %t.exe --cache-dir %t.cache
//
// RUN: %gdb -nx -batch -ex 'break kairo_names::outer::inner::deep' -ex 'break Circle::area' -ex run -ex bt -ex continue -ex bt -ex 'info functions deep' %t.exe 2>&1 | %FileCheck %s --check-prefix=BT
// BT: Breakpoint 1 at {{.*}}: file {{.*}}kairo_names.k, line
// BT: Breakpoint 2 at {{.*}}: file {{.*}}kairo_names.k, line
// BT: #0  kairo_names::outer::inner::deep (x=2) at {{.*}}kairo_names.k:
// BT: #1  {{.*}} in kairo_names::outer::shallow (x=2) at {{.*}}kairo_names.k:
// BT: #2  {{.*}} in kairo_names::main () at {{.*}}kairo_names.k:
// BT: #3  {{.*}} in main () at {{.*}}kairo_names.k:
// BT: #0  Circle::area (self={{.*}}) at {{.*}}kairo_names.k:
// BT: #1  {{.*}} in kairo_names::main () at {{.*}}kairo_names.k:
// BT: #2  {{.*}} in main () at {{.*}}kairo_names.k:
// BT: i32 kairo_names::outer::inner::deep(i32);
//
// RUN: %gdb -nx -batch -ex 'break kairo_names::mixed' -ex run -ex 'info args' -ex up -ex 'whatis v_opt' -ex 'whatis v_vec' -ex 'whatis v_slice' -ex 'whatis v_arr' -ex 'whatis v_map' -ex 'whatis v_set' -ex 'whatis v_str' -ex 'whatis v_ptr' -ex 'whatis v_maybe' -ex 'whatis v_fn' -ex 'whatis v_boxed' -ex 'whatis v_circles' -ex 'ptype v_tup' -ex 'p v_tup._0' -ex 'p v_color' -ex 'p v_box' %t.exe 2>&1 | %FileCheck %s --check-prefix=TYPES
// TYPES:      n = 1
// TYPES-NEXT: wide = 2
// TYPES-NEXT: small = 4
// TYPES:      type = struct i32?
// TYPES-NEXT: type = struct [i32]
// TYPES-NEXT: type = struct [i32;]
// TYPES-NEXT: type = [i32; 3]
// TYPES-NEXT: type = struct {string: i32}
// TYPES-NEXT: type = struct {i32}
// TYPES-NEXT: type = struct string
// TYPES-NEXT: type = *i32
// TYPES-NEXT: type = struct *i32?
// TYPES-NEXT: type = struct fn (i32) -> i32
// TYPES-NEXT: type = struct kairo_names::Box<kairo_names::Circle>
// TYPES-NEXT: type = struct [kairo_names::Circle]
// TYPES-NEXT: type = struct (i32, string) {
// TYPES-NEXT:     i32 _0;
// TYPES-NEXT:     struct string _1;
// TYPES-NEXT: }
// TYPES-NEXT: $1 = 1
// TYPES-NEXT: $2 = Green
// TYPES-NEXT: $3 = {item = 3}
//
// An enum with payloads: the tag, then a union of the variants' payloads.
// RUN: %gdb -nx -batch -ex 'break kairo_names::mixed' -ex run -ex up -ex 'ptype v_parsed' -ex 'p v_parsed.tag' -ex 'p v_parsed.Success' %t.exe 2>&1 | %FileCheck %s --check-prefix=ADT
// ADT:      type = struct kairo_names::Parsed<f64> {
// ADT-NEXT:     enum kairo_names::Parsed<f64>::{tag} tag;
// ADT-NEXT:     union {
// ADT-NEXT:         struct kairo_names::Parsed<f64>::Success Success;
// ADT-NEXT:         struct kairo_names::Parsed<f64>::Failure Failure;
// ADT-NEXT:     };
// ADT:      $1 = Success
// ADT-NEXT: $2 = {value = 3.25, used = 4}
