// A completion in a file of an import cycle re-checks that file alone, not the
// cycle: the rest of it is read as it stands. The exception is a type of the
// file itself that comes back through another file of the cycle: that one was
// checked against the file's last text, where the class is another class to
// the access rules, and the list is asked again with the whole cycle, so a
// private member is in it. The warning that the files form a cycle (R058W) does
// not turn the ask into a compile of the graph. Driven by
// inputs/completion_in_cycle.py over a scripted LSP session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/completion_in_cycle.py %lsp_dev %kals | %FileCheck %s
// CHECK: settled: yes
// CHECK-NEXT: other file's value how: ['live'] whole cycle: no has: ['drawer', 'notes']
// CHECK-NEXT: own type how: ['live'] whole cycle: no has: ['coins', 'count', 'label']
// CHECK-NEXT: own type through the cycle how: ['live'] whole cycle: yes has: ['coins', 'count', 'label']
// CHECK-NEXT: clean shutdown: yes
// CHECK-NEXT: settled: yes
// CHECK-NEXT: other file's value how: ['live'] whole cycle: no has: ['drawer', 'notes']
// CHECK-NEXT: own type how: ['live'] whole cycle: no has: ['coins', 'count', 'label']
// CHECK-NEXT: clean shutdown: yes

// the live index worker is started by kals_child_spawn, which Windows does not have yet
// XFAIL: host-windows
