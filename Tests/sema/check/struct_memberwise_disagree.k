// `==`, `hash` and `<=>` must agree: equal values hash alike and compare
// Equal. A struct that writes its own `==` or `<=>`, in its body or an
// `extend`, may read only some of its fields, so a memberwise member the
// `impl` would still write from every field beside it is SC399E at the
// `impl`, with a note at the written member. A member of the same kind the
// struct writes replaces the memberwise one, and a struct whose members are
// all memberwise or all written reports nothing.

struct Key impl Eq, Hash {
    var id:  i32
    var tag: i32

    fn op == (const self, const o: Self) -> bool { return self.id == o.id }
}

struct Ver impl Ord, Hash {
    var major: i32
    var note:  i32

    fn op <=> (const self, const o: Self) -> Ordering { return self.major <=> o.major }
}

struct ById impl Eq, Ord {
    var id:   i32
    var note: i32

    fn op == (const self, const o: Self) -> bool { return self.id == o.id }
}

struct Ext impl Hash {
    var a: i32
    var b: i32
}

extend Ext {
    fn op == (const self, const o: Self) -> bool { return self.a == o.a }
}

// all written: nothing to report
struct Both impl Eq, Hash {
    var id:  i32
    var tag: i32

    fn op == (const self, const o: Self) -> bool { return self.id == o.id }
}

extend Both {
    fn hash(const self, @inout h: Hasher) { self.id.hash(&h) }
}

// all memberwise: nothing to report
struct Plain impl Eq, Ord, Hash {
    var a: i32
    var b: i32
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: struct_memberwise_disagree.k:9:21: error [SC399E]: 'impl Hash' would write 'hash' from every field of 'Key', which disagrees with the 'op ==' 'Key' writes
// CHECK-NEXT: struct_memberwise_disagree.k:13:11: note [SC399N]: 'Key' writes its own 'op ==' here; write 'hash' from the same fields it reads
// CHECK: struct_memberwise_disagree.k:16:22: error [SC399E]: 'impl Hash' would write 'hash' from every field of 'Ver', which disagrees with the 'op <=>' 'Ver' writes
// CHECK-NEXT: struct_memberwise_disagree.k:20:11: note [SC399N]
// CHECK: struct_memberwise_disagree.k:23:22: error [SC399E]: 'impl Ord' would write 'op <=>' from every field of 'ById', which disagrees with the 'op ==' 'ById' writes
// CHECK-NEXT: struct_memberwise_disagree.k:27:11: note [SC399N]
// CHECK: struct_memberwise_disagree.k:30:17: error [SC399E]: 'impl Hash' would write 'hash' from every field of 'Ext', which disagrees with the 'op ==' 'Ext' writes
// CHECK-NEXT: struct_memberwise_disagree.k:36:11: note [SC399N]

// The code is explained.
// RUN: %kairo --explain SC399E | %FileCheck %s --check-prefix=EXPLAIN
// EXPLAIN: a memberwise member would disagree with a written one
