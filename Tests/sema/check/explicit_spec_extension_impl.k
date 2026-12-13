// The `impl` of a generic extension is no conformance of an explicit
// specialization either: `need(b)` with `b: Box<bool>` fails the bound,
// while the instance `Box<i32>` meets it. The error says the extension
// does not apply, and where the specialization is.

interface Show {
    fn show(self) -> i32
}

class <T> Box {
    pub var items: [T]
}

class <> Box<bool> {
    pub var bits: u8
}

extend <T> Box<T> impl Show {
    pub fn show(self) -> i32 = 0
}

fn <S impl Show> need(s: S) -> i32 = s.show()

fn use() {
    var c: Box<i32>
    var b: Box<bool>
    var ok  = need(c)
    var bad = need(b)
// CHECK: explicit_spec_extension_impl.k:[[@LINE-1]]:{{[0-9]+}}: error [SC162E]: 'Box<bool>' does not conform to 'Show'
// CHECK: note [I900N]: a generic extension of '{{.*}}' declares 'show', and does not apply to an explicit specialization
// CHECK-NEXT: {{.*}}: note [I900N]: 'Box<bool>' is an explicit specialization: it has only the members it declares itself
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
