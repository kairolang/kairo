// A `T?` copies and moves as its T does, so a const one whose value cannot be
// copied cannot be transferred: SC182E at the transfer, with the copy to write.

fn init(const r: string?) -> string? {
    var x = r
    return x
}

fn give(const r: string?) -> string? {
    return r
}

fn <T> generic(const r: T?) -> T? {
    var x = r
    return x
}

fn copied(const r: string?) -> string? {
    var x = r?.copy()
    return x
}

// a nullable pointer and a copyable value copy
fn fine(const p: *i32?, const n: i32?) -> i32 {
    var q = p
    var m = n
    return if (q? && m?) => (1) else => 0
}

fn main() -> i32 {
    var s: string? = "abc"
    var n: i32?    = 1
    generic(n)
    generic(s)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: const_nullable_copy_reject.k:5:13: error [SC182E]: cannot copy a value of type 'string?'
// CHECK-DAG: const_nullable_copy_reject.k:5:13: note [I900N]: 'r' is const, so the transfer into 'x' cannot move it
// CHECK-DAG: const_nullable_copy_reject.k:5:14: note [I900N]: 'string' has a 'copy' method: write 'r?.copy()' to copy the value
// CHECK-DAG: const_nullable_copy_reject.k:10:12: error [SC182E]: cannot copy a value of type 'string?'
// CHECK-DAG: const_nullable_copy_reject.k:34:5: error [SC182E]: cannot copy a value of type 'string?' in 'generic<string>': 'r' is const, so the transfer cannot move it
// CHECK-DAG: const_nullable_copy_reject.k:14:13: note [I900N]: 'r' is copied here, as a 'string?'
