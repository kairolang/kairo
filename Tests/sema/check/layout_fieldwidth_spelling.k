// `@fieldwidth(N)` stores a field in N bits. The retired spelling `@bitfield` is
// an unknown attribute that names the new one, with a fix-it that replaces
// only the attribute's name and keeps its argument.

struct Old {
    @bitfield(3) var a:     u32
    var              plain: u32
}

struct New {
    @fieldwidth(3) var a:     u32
    @fieldwidth(1) var on:    bool = false
    var                plain: u32
}

fn main() -> i32 {
    var n = New()
    n.a = 5
    return n.a as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_fieldwidth_spelling.k:6:5: error [SC145E]: unknown attribute '@bitfield': the attribute is spelled '@fieldwidth'
// CHECK: fix-it:"{{.*}}layout_fieldwidth_spelling.k":{6:6-6:14}:"fieldwidth"
