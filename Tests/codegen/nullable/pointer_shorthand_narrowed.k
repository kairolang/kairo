// `var *d = x` of a proven `x: *T?` binds the pointer `x` holds: `d` is
// `*T` and reads through it see the pointee, on a field path, a
// parameter and a local.

struct Doc { pub var kind: i32 }
struct Cmd { pub var doc: *Doc? }

fn find(c: Cmd) -> *Doc? { return c.doc }

fn field_path(c: Cmd) -> i32 {
    if c.doc == null { return 100 }
    var *d = c.doc
    return d->kind
}

fn param(p: *Doc?) -> i32 {
    if !p? { return 200 }
    var *d = p
    d->kind = d->kind + 1
    return d->kind
}

fn local(c: Cmd) -> i32 {
    var *q? = find(c)
    if q == null { return 300 }
    var *d = q
    return d->kind * 2
}

fn main() -> i32 {
    var doc = Doc{kind: 5}
    var some = Cmd{doc: &doc}
    var none = Cmd{doc: &null}
    var a = field_path(some)      // 5
    var b = param(&doc)           // 6, doc.kind is 6 from here
    var c = local(some)           // 12
    var z = field_path(none) + param(&null) + local(none)  // 600
    return a + b + c + z - 600    // 23
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 23
