// A call in a `: type` body whose callee no argument can change (Kairo
// functions, no generic parameters, no receiver or a record one) checks
// every argument the definition types against its parameter, even when
// another argument is typed only by the instance. The untyped argument
// itself, and a call whose callee only the instance knows, are left to it.

class Node { pub var v: i32 = 0 }

fn take(p: *Node, x: i32) -> i32 { return p->v + x }
fn pick(p: *Node, x: i32) -> i32 { return p->v + x }
fn pick(p: *Node, x: bool) -> i32 { return p->v }

class <D: type> Mixin {
    pub fn dyn(self) -> unsafe *D { return unsafe ((&self) as *D) }
    pub fn helper(self, p: *Node, x: i32) -> i32 { return p->v + x }

    // reported at the definition
    pub fn raw_free(self, q: unsafe *Node) -> i32 { return take(q, self.dyn()->n) }
    pub fn raw_member(self, q: unsafe *Node) -> i32 { return self.helper(q, self.dyn()->n) }
    pub fn null_free(self) -> i32 { return take(&null, self.dyn()->n) }
    pub fn maybe_free(self, p: *Node?) -> i32 { return take(p, self.dyn()->n) }

    // accepted: a narrowed place, the untyped argument, and what the instance picks
    pub fn narrowed(self, p: *Node?) -> i32 {
        if p == &null { return 0 }
        return take(p, self.dyn()->n)
    }
    pub fn overloads(self, p: *Node) -> i32 { return pick(p, self.dyn()->n) }
    pub fn dep_callee(self, q: unsafe *Node) -> i32 { return self.dyn()->use(q) }
}

class Host derives Mixin<Host> {
    pub var n: i32 = 1
    pub fn use(self, q: unsafe *Node) -> i32 { return 0 }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -fduck-generics --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK-DAG: duck_fixed_callee_args.k:18:60: error [SC063E]: no matching overload for call to 'take'
// CHECK-DAG: duck_fixed_callee_args.k:19:62: error [SC063E]: no matching overload for call to 'helper'
// CHECK-DAG: duck_fixed_callee_args.k:20:49: error [SC259E]: '&null' cannot be stored in '*Node': a safe pointer is never null
// CHECK-DAG: duck_fixed_callee_args.k:21:61: error [SC265E]: 'p' may be null here
