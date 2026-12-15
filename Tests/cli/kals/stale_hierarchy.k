// A call or type hierarchy asked on a buffer that does not parse is answered
// from the last index, as hover is: on the lines the edit left alone, with
// every position moved to where that line is in the buffer, and without the
// calls on the changed lines. What is asked about an item after that is mapped
// the same way. A rename is still refused, and says why. Driven by
// inputs/stale_hierarchy.py over a scripted LSP session, with a process per run
// and with a live worker.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/stale_hierarchy.py %lsp_dev %kals | %FileCheck %s
// CHECK: runs settled: yes
// CHECK-NEXT: low: ["low: low in 'fn low(v: i32) -> i32 {'"]
// CHECK-NEXT:   from main: main in 'fn main() -> i32 {', at ["low in 'return mid() + low(2)'"]
// CHECK-NEXT:   from mid: mid in 'fn mid() -> i32 {', at ["low in 'return low(x)'"]
// CHECK-NEXT: mid: ["mid: mid in 'fn mid() -> i32 {'"]
// CHECK-NEXT:   to low: low in 'fn low(v: i32) -> i32 {', at ["low in 'return low(x)'"]
// CHECK-NEXT: on the broken line: None
// CHECK-NEXT: Derived: ["Derived: Derived in 'class Derived derives Base {'"]
// CHECK-NEXT:   supertypes ["Base: Base in 'class Base {'"]
// CHECK-NEXT:   and back ["Derived: Derived in 'class Derived derives Base {'"]
// CHECK-NEXT: rename: {'code': -32803, 'message': 'cannot rename: the uses on the lines changed since this file last checked are not known'}
// CHECK-NEXT: clean shutdown: yes
// CHECK-NEXT: live settled: yes
// CHECK-NEXT: low: ["low: low in 'fn low(v: i32) -> i32 {'"]
// CHECK-NEXT:   from main: main in 'fn main() -> i32 {', at ["low in 'return mid() + low(2)'"]
// CHECK-NEXT:   from mid: mid in 'fn mid() -> i32 {', at ["low in 'return low(x)'"]
// CHECK-NEXT: mid: ["mid: mid in 'fn mid() -> i32 {'"]
// CHECK-NEXT:   to low: low in 'fn low(v: i32) -> i32 {', at ["low in 'return low(x)'"]
// CHECK-NEXT: on the broken line: None
// CHECK-NEXT: Derived: ["Derived: Derived in 'class Derived derives Base {'"]
// CHECK-NEXT:   supertypes ["Base: Base in 'class Base {'"]
// CHECK-NEXT:   and back ["Derived: Derived in 'class Derived derives Base {'"]
// CHECK-NEXT: rename: {'code': -32803, 'message': 'cannot rename: the uses on the lines changed since this file last checked are not known'}
// CHECK-NEXT: clean shutdown: yes
