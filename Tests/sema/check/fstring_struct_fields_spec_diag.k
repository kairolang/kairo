// A struct that prints its fields pads that text as one, as an address is:
// width, fill and alignment only. Precision is SC036E naming the part; a
// format type, `+` and `0` are SC036E as on any record's text.

struct P {
    var x: i32
}

fn bad(p: P) {
    var a = f"{p:.3}"
    var b = f"{p:x}"
    var c = f"{p:+}"
    var d = f"{p:08}"
}

fn good(p: P) -> string {
    return f"{p:>20}{p:<20}{p:*^20}{p:?}"
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --cmax-errors=0 --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: .k:10:{{[0-9]+}}: error [SC036E]: {{.*}}the text of a struct's fields takes width, fill and alignment only; precision does not apply
// CHECK: .k:11:{{[0-9]+}}: error [SC036E]: {{.*}}text takes width, alignment and precision only
// CHECK: .k:12:{{[0-9]+}}: error [SC036E]: {{.*}}text takes width, alignment and precision only
// CHECK: .k:13:{{[0-9]+}}: error [SC036E]: {{.*}}text takes width, alignment and precision only
