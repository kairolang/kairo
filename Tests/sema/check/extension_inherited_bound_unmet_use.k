// An extension that inherits its target class's bound (`extend <K> Box<K>`
// of `class <T impl Loud> Box`) adds no requirement of its own at a use: a
// member called on an instance that does not conform is the class's SC162E
// at the instance, once, with its note on the class's bound, and nothing
// at the call. extension_inherits_target_bounds.k has the extension's side.

interface Loud {
    fn loud(const self) -> i32
}

class <T impl Loud> Box {
    pub var v: T
    pub fn Box(self, v: T) {
        self.v = v
    }
}

extend <K> Box<K> {
    fn twice(self) -> i32 = self.v.loud() * 2
}

fn outside(b: *Box<i32>) -> i32 = b->twice()

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: {{.*}}:22:15: error [SC162E]: 'i32' does not conform to 'Loud': no member 'loud' with the requirement's signature
// DIAG-NEXT: {{.*}}:11:8: note [I900N]: required by this bound
// DIAG-NEXT: {{.*}}:8:5: note [I900N]: 'loud' is required here
