// A tree in one list: each node stores the index its own recursion returns,
// and the recursion adds nodes to the same list. The link lands in the node
// where it is after the list grew, so the walk meets every node, as it does
// where the value is a statement of its own.

import std::io::println

struct Node { pub var value: i32; pub var next: usize }

class Tree {
    var nodes: [Node]
    fn add(self, v: i32) -> usize {
        self.nodes.push(Node { value: v, next: 0 })
        return self.nodes.size() - 1
    }

    fn chain(self, n: i32) -> usize {
        var id = self.add(n)
        if n > 0 {
            self.nodes[id].next = self.chain(n - 1)
        }

        return id
    }

    fn chain_ok(self, n: i32) -> usize {
        var id = self.add(n)
        if n > 0 {
            var next = self.chain_ok(n - 1)
            self.nodes[id].next = next
        }

        return id
    }

    fn total(const self, at: usize) -> i32 {
        var i        = at
        var sum: i32 = 0
        loop {
            sum += self.nodes[i].value
            if self.nodes[i].next == 0 {
                return sum
            }

            i = self.nodes[i].next
        }
    }
}

fn main() -> i32 {
    var a = Tree {}
    a.add(0)
    var b = Tree {}
    b.add(0)
    println(
        f"in one statement {a.total(a.chain(30))}, value first {b.total(b.chain_ok(30))}",
    )

    return 0
}

// --- lit wiring --------------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe %t.o2.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
//
// OUT: in one statement 465, value first 465
