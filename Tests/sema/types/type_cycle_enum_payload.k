// An enum's payload fields are by-value edges, like a record's fields: a
// payload holding the enum itself, a nullable of it, a fixed array of it, or
// a generic record that stores its argument gives the enum no finite size.
// A pointer, a vector, a map or a set of the enum keeps it out of line, so
// those payloads compile, like a class's `[Self]` field in
// type_cycle_indirection.k. Each cycle is one error with a note per step;
// a closing field typed exactly the enum gets the pointer fix-it.

struct <T> Box { var v: T }

enum ByValue {
    Inc,
    Loop { body: ByValue },
}

enum ByNullable {
    Inc,
    Loop { body: ByNullable? },
}

enum ByArray {
    Inc,
    Loop { body: [ByArray; 2] },
}

enum ByBox {
    Inc,
    Loop { body: Box<ByBox> },
}

enum MutA { X, Y { b: MutB } }
enum MutB { P, Q { a: MutA } }

enum ByPointer { Inc, Loop { body: *ByPointer } }
enum ByVector { Inc, Loop { body: [ByVector] } }
enum ByMap { Inc, Loop { body: {i32: ByMap} } }
enum BySet { Inc, Loop { body: {BySet} } }

extend BySet impl Hash {
    pub fn hash(const self, @inout h: Hasher) {
        h.write_usize(0)
    }
}

extend BySet {
    pub fn op ==(const self, const o: BySet) -> bool {
        return true
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning [" --implicit-check-not="fix-it:"
// CHECK: {{.*}}:11:1: error [SC002E]: 'ByValue' contains itself by value; its layout would have to include its own size
// CHECK-NEXT: fix-it:"{{.*}}":{13:18-13:18}:"*"
// CHECK-NEXT: {{.*}}:13:12: note [SC002N]: 'ByValue' holds 'ByValue' by value, closing the cycle
// CHECK: {{.*}}:16:1: error [SC002E]: 'ByNullable' contains itself by value; its layout would have to include its own size
// CHECK-NEXT: {{.*}}:18:12: note [SC002N]: 'ByNullable' holds 'ByNullable' by value, closing the cycle
// CHECK: {{.*}}:21:1: error [SC002E]: 'ByArray' contains itself by value; its layout would have to include its own size
// CHECK-NEXT: {{.*}}:23:12: note [SC002N]: 'ByArray' holds 'ByArray' by value, closing the cycle
// CHECK: {{.*}}:26:1: error [SC002E]: 'ByBox' contains itself by value; its layout would have to include its own size
// CHECK-NEXT: {{.*}}:28:12: note [SC002N]: 'ByBox' holds 'ByBox' by value, closing the cycle
// CHECK: {{.*}}:31:1: error [SC002E]: 'MutA' contains itself by value; its layout would have to include its own size
// CHECK-NEXT: fix-it:"{{.*}}":{32:23-32:23}:"*"
// CHECK-NEXT: {{.*}}:31:20: note [SC002N]: 'MutA' holds 'MutB' by value
// CHECK-NEXT: {{.*}}:32:20: note [SC002N]: 'MutB' holds 'MutA' by value, closing the cycle
