ffi "c++" import "./cell.hh"

import node::Node

pub fn same(n: *Node, m: *Node) -> bool {
    var hold: *Node = n
    return hold == m
}

pub fn same_const(n: *const Node, m: *const Node) -> bool {
    return n == m
}

pub fn same_or_null(n: *Node?, m: *Node?) -> bool {
    return n == m
}

pub fn same_pair(n: *[Node; 2], m: *[Node; 2]) -> bool {
    return n == m
}

pub fn pass_pair(n: *[Node; 2]) -> *[Node; 2] {
    return n
}

pub fn same_grid(n: *[[Node; 2]; 3], m: *[[Node; 2]; 3]) -> bool {
    return n == m
}

pub fn same_volatile(n: *volatile [Node; 2], m: *volatile [Node; 2]) -> bool {
    return n == m
}

pub fn same_cell(n: *Cell<Node>, m: *Cell<Node>) -> bool {
    return n == m
}

pub fn same_through(n: *Through<*Node>, m: *Through<*Node>) -> bool {
    return n == m
}

pub fn same_open(n: *Cell<OnlyDeclared>, m: *Cell<OnlyDeclared>) -> bool {
    return n == m
}

pub class Keep {
    pub var at: *Node

    pub fn Keep(self, n: *Node) {
        self.at = n
    }

    pub fn holds(self, n: *Node) -> bool {
        return self.at == n
    }
}
