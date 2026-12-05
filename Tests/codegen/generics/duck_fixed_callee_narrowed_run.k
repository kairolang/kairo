// A nullable proven non-null is passed as its value to a fixed callee in a
// `: type` body, beside an argument only the instance types.

class Node { pub var v: i32 = 0 }

fn take(p: *Node, x: i32) -> i32 { return p->v + x }

class <D: type> Mixin {
    pub fn dyn(self) -> unsafe *D { return unsafe ((&self) as *D) }
    pub fn helper(self, p: *Node, x: i32) -> i32 { return p->v * x }

    pub fn run(self, p: *Node?) -> i32 {
        if p == &null { return 0 }
        return take(p, self.dyn()->n) + self.helper(p, self.dyn()->n)
    }
}

class Host derives Mixin<Host> {
    pub var n: i32 = 3
}

fn main() -> i32 {
    var h: Host
    var node = Node()
    node.v = 10
    return h.run(&node) // 13 + 30
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -fduck-generics -o %t.exe
// RUN: %t.exe; test $? -eq 43
