// A stack whose head is an atomic nullable pointer: `load` gives a value the
// null test proves, `compare_exchange` swings the head and leaves what it
// found in the expected value.

import std::io::println

struct Node {
    var v:    i64
    var next: *Node?
}

class Stack {
    pub var head: atomic *Node? = null

    fn Stack(self) { }

    fn push(self, n: *Node) {
        var old = self.head.load()
        n->next = old
        while !self.head.compare_exchange_weak(&old, n) {
            n->next = old
        }
    }

    fn pop(self) -> *Node? {
        var old = self.head.load()
        while old != null {
            if self.head.compare_exchange(&old, old->next) {
                return old
            }
        }

        return null
    }
}

fn main() -> i32 {
    var a = Node { v: 1, next: null }
    var b = Node { v: 2, next: null }
    var s = Stack()
    println(f"{s.pop() == null}")
    s.push(&a)
    s.push(&b)
    println(f"{s.head?->v ?? 0}")
    println(f"{s.pop()?->v ?? 0} {s.pop()?->v ?? 0} {s.pop()?->v ?? 0}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: true
// CHECK-NEXT: 2
// CHECK-NEXT: 2 1 0
