// `@create T(v)` with `v` already a T takes `v` as `var x: T = v` does: a
// MOVE local is moved into the created object, so a later read is SC052E; a
// const MOVE binding cannot be moved and its type has no copy, and a MOVE
// value reached through a pointer cannot be moved out (both SC182E). The
// enum types have no constructor taking a T, so none of these is SC038E; a
// class with a declared `@move` ctor is moved the same way.

class Tok {
    pub var n: i64
    fn Tok(self, n: i64) { self.n = n }
    @move fn Tok(self, other: Self) = default
}

enum Node {
    Number { v: i64 },
    Name { name: string },
}

enum Held {
    Empty { v: i64 },
    Owned { t: Tok },
}

fn use_after() -> i64 {
    var loc = Node::Name { name: "x" }
    var *p = @create Node(loc)
    match loc {
        case .Number(const v) { return v }
        default { return 0 }
    }
}

fn from_const() -> *Node {
    const n = Node::Name { name: "x" }
    return @create Node(n)
}

fn from_const_held() -> *Held {
    const h = Held::Owned { t: Tok(1) }
    return @create Held(h)
}

fn through(p: *Node) -> *Node { return @create Node(*p) }

fn through_held(p: *Held) -> *Held { return @create Held(*p) }

fn tok_after() -> i64 {
    var t = Tok(1)
    var *p = @create Tok(t)
    return t.n
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: create_value_transfer.k:27:11: error [SC052E]: 'loc' is used after being moved
// CHECK: create_value_transfer.k:26:27: note [I900N]: 'loc' was moved here, into the created object
// CHECK: create_value_transfer.k:35:25: error [SC182E]: cannot copy a value of type 'Node': the payload field 'name' of variant 'Name' is not copyable
// CHECK: note [I900N]: 'n' is const, so the transfer into the created object cannot move it, and moving is the only transfer its type has
// CHECK: create_value_transfer.k:40:25: error [SC182E]: cannot copy a value of type 'Held': the payload field 't' of variant 'Owned' is not copyable
// CHECK: note [I900N]: 'h' is const, so the transfer into the created object cannot move it, and moving is the only transfer its type has
// CHECK: create_value_transfer.k:43:53: error [SC182E]: cannot move a value of type 'Node' out of '*p': it is reached through a pointer or a reference
// CHECK: create_value_transfer.k:45:58: error [SC182E]: cannot move a value of type 'Held' out of '*p': it is reached through a pointer or a reference
// CHECK: create_value_transfer.k:50:12: error [SC052E]: 't' is used after being moved
// CHECK: create_value_transfer.k:49:26: note [I900N]: 't' was moved here, into the created object
