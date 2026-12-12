// A generic instance's layout is known only per instance, so `offsetof` of
// one of its fields stays the backend's to compute. At namespace scope that
// cannot reach a field the file alone may name: refused (SC001E), with a
// note at the field. A public field there, and a private one in a function,
// are fine.

class <T> GBox {
    var tag:        u8
    var secret:     T
    pub var shown:  T

    fn GBox(self, v: T) {
        self.tag    = 1
        self.secret = v
        self.shown  = v
    }
}

eval HIDDEN: usize = offsetof GBox<u64>.secret
eval SHOWN: usize  = offsetof GBox<u64>.shown

fn inside() -> usize {
    return offsetof GBox<u64>.secret
}

fn main() -> i32 {
    return (HIDDEN + SHOWN + inside()) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG: offsetof_namespace_generic_private.k:19:40: error [SC001E]: 'offsetof' of 'secret' cannot be taken at namespace scope: only the backend knows its record's layout, and 'secret' is not public; take it in a function, or make 'secret' 'pub'
// DIAG-NEXT: offsetof_namespace_generic_private.k:9:{{[0-9]+}}: note [I900N]: 'secret' is declared here
// DIAG-NOT: error
