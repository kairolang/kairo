// A generic extension (`extend <T> Box<T>`) reaches every instance its
// pattern matches, and not an explicit specialization: `class <> Box<bool>`
// is a declaration of its own and has only what it declares. The call is
// R025E, with a note at the extension and one at the specialization. The
// instance `Box<i32>` and the specialization's own method are fine.

class <T> Box {
    pub var items: [T]
}

class <> Box<bool> {
    pub var bits: u8
    pub fn own(self) -> i32 = 1
}

extend <T> Box<T> {
    pub fn describe(self) -> i32 = 0
}

fn use() {
    var c: Box<i32>
    var b: Box<bool>
    var ok_instance = c.describe()
    var ok_own      = b.own()
    var bad         = b.describe()
// CHECK: explicit_spec_extension_method.k:[[@LINE-1]]:{{[0-9]+}}: error [R025E]: no member named 'describe' in '{{.*}}'
// CHECK-NEXT: {{.*}}: note [I900N]: a generic extension of '{{.*}}' declares 'describe', and does not apply to an explicit specialization
// CHECK-NEXT: {{.*}}: note [I900N]: 'Box<bool>' is an explicit specialization: it has only the members it declares itself
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
