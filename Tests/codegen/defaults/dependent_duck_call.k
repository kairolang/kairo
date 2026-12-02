// A `: type` generic with a defaulted tag parameter beside a raw overload,
// called from another `: type` body with a dependent T and a dependent
// argument: the safe/raw cast-helper pair (isa<T>(p) in generic code).

struct Tag { }

class Node {
    var kind: i32
}

class Leaf derives Node {
    static fn classof(p: *const Node) -> bool { return p->kind == 1 }
}

class Branch derives Node {
    static fn classof(p: *const Node) -> bool { return p->kind == 2 }
}

fn <T: type> isa(ptr: *const Node, tag: Tag = Tag()) -> bool {
    if ptr == &null { return false }
    return T::classof(ptr)
}

fn <T: type> isa(ptr: unsafe *const Node) -> bool {
    if ptr == &null { return false }
    return T::classof(unsafe (ptr as *const Node))
}

fn <T: type> count(const xs: [*Node]) -> i32 {
    var n = 0
    for var i: usize = 0; i < xs.size(); ++i {
        if isa<T>(xs[i]) { n += 1 }
    }
    return n
}

// a dependent T with a plain argument
fn <T: type> first(const xs: [*Node]) -> bool { return isa<T>(xs[0]) }

fn main() -> i32 {
    var a: Node
    a.kind = 1
    var b: Node
    b.kind = 2
    var c: Node
    c.kind = 1
    var xs: [*Node]
    xs.push(&a)
    xs.push(&b)
    xs.push(&c)
    if !isa<Leaf>(xs[0]) { return 1 }
    if count<Leaf>(xs) != 2 { return 2 }
    if count<Branch>(xs) != 1 { return 3 }
    if !first<Leaf>(xs) || first<Branch>(xs) { return 4 }
    return 0
}

// --- lit wiring ---
// RUN: { %kairo -fduck-generics --type-check-only %s 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|Internal Compiler Error}}
// RUN: rm -f %t.exe && rm -rf %t.d
// RUN: { %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|Internal Compiler Error}}
// RUN: %t.exe
