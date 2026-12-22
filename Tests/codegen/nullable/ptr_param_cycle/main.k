// RUN: rm -f %t.o0.exe %t.o2.exe %t.nn.exe
// RUN: %kairo %s -O0 --cache-dir %t.d0 -o %t.o0.exe
// RUN: %t.o0.exe
// RUN: %kairo %s -O2 --cache-dir %t.d2 -o %t.o2.exe
// RUN: %t.o2.exe
// RUN: %kairo %s -O2 -fnonnull-safe-pointers --cache-dir %t.dn -o %t.nn.exe
// RUN: %t.nn.exe
//
// links.k and node.k import each other, and links.k only passes pointers to
// Node on: it compiles with the record declared and not complete, also where
// the alignment of a *T parameter is told to the optimizer (-O2), and its
// size as well (-fnonnull-safe-pointers).

ffi "c++" import "./cell.hh"

import links
import node::Node

fn main() -> i32 {
    var a = Node { v: 1 }
    var b = Node { v: 2 }
    var k = links::Keep(&a)
    if !a.is(&a) || a.is(&b) {
        return 1
    }

    if !links::same_const(&a, &a) || links::same_const(&a, &b) {
        return 2
    }

    if !links::same_or_null(&a, &a) || links::same_or_null(&a, &null) {
        return 3
    }

    var c: [Node; 2] = [Node { v: 3 }, Node { v: 4 }]
    if !links::same_pair(&c, &c) || links::pass_pair(&c) != &c {
        return 4
    }

    var g: [[Node; 2]; 3] = [
        [Node { v: 1 }, Node { v: 2 }],
        [Node { v: 3 }, Node { v: 4 }],
        [Node { v: 5 }, Node { v: 6 }],
    ]
    if !links::same_grid(&g, &g) || !links::same_volatile(&c, &c) {
        return 5
    }

    var cell = Cell<Node> { v: Node { v: 5 } }
    if !links::same_cell(&cell, &cell) {
        return 6
    }

    return if (k.holds(&a) && !k.holds(&b)) => 0 else => 7
}
