// A hole that prints an address (a pointer, or a record with no `repr()` and no `op as` to string) takes width,
// fill and alignment only. Precision, a format type, `+`, `#` and `0` are SC036E, and the message names the part.

class Bare {
    pub var v: i32
}

struct WithOpAs {
    var n: i32
    fn op as(const self) -> string {
        return "opas"
    }
}

fn pointers() {
    var x: i32         = 1
    var p: unsafe *i32 = unsafe &x
    var a              = f"{p:.3}"
    var b              = f"{p:x}"
    var c              = f"{p:+}"
    var d              = f"{p:#}"
    var e              = f"{p:0}"
    var g              = f"{p:>20.2}"
    var h              = f"{p:08}"
}

fn records() {
    var r = Bare { v: 1 }
    var a = f"{r:.3}"
    var b = f"{r:*^20.1}"
}

fn valid() {
    var x: i32         = 1
    var p: unsafe *i32 = unsafe &x
    var r              = Bare { v: 1 }
    var w              = WithOpAs { n: 1 }
    var a              = f"{p:>20}{p:<20}{p:^20}{p:*^20}{p:20}{p:→>9}{p:?}"
    var b              = f"{r:>20}{r:<20}{r:^20}{r:*^20}{r:20}{r:?}"
    var c              = f"{w:.2}{w:>8.2}"
}

// --- lit wiring ---
// RUN: { %kairo %s --cmax-errors=0 --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s --cmax-errors=0 --type-check-only 2>&1 || true; } | grep -c 'error \[SC036E\]' | %FileCheck %s --check-prefix=COUNT
// CHECK: .k:18:{{[0-9]+}}: error [SC036E]: {{.*}}an address takes width, fill and alignment only; precision does not apply
// CHECK: .k:19:{{[0-9]+}}: error [SC036E]: {{.*}}an address takes width, fill and alignment only; a format type does not apply
// CHECK: .k:20:{{[0-9]+}}: error [SC036E]: {{.*}}an address takes width, fill and alignment only; '+' does not apply
// CHECK: .k:21:{{[0-9]+}}: error [SC036E]: {{.*}}an address takes width, fill and alignment only; '#' does not apply
// CHECK: .k:22:{{[0-9]+}}: error [SC036E]: {{.*}}an address takes width, fill and alignment only; '0' does not apply
// CHECK: .k:23:{{[0-9]+}}: error [SC036E]: {{.*}}an address takes width, fill and alignment only; precision does not apply
// CHECK: .k:24:{{[0-9]+}}: error [SC036E]: {{.*}}an address takes width, fill and alignment only; '0' does not apply
// CHECK: .k:29:{{[0-9]+}}: error [SC036E]: {{.*}}an address takes width, fill and alignment only; precision does not apply
// CHECK: .k:30:{{[0-9]+}}: error [SC036E]: {{.*}}an address takes width, fill and alignment only; precision does not apply
// CHECK-NOT: error
// COUNT: {{^}}9{{$}}
