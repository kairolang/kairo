// A vector is Hash only where its element is: a class with Eq but no
// hash and a float element are each refused as a key, naming the vector.

class Q {
    pub var x: i32

    pub fn Q(self, x: i32) {
        self.x = x
    }

    pub fn op == (const self, const o: Q) -> bool {
        return self.x == o.x
    }
}

extend Q impl Eq { }

fn main() -> i32 {
    var m: {[Q]: i32} = {}
    var s: {[f64]} = {}
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: vector_key_no_hash.k:19:12: error [SC162E]: '[Q]' does not conform to 'Hash': no member 'hash' with the requirement's signature
// CHECK: vector_key_no_hash.k:20:12: error [SC162E]: '[f64]' does not conform to 'Hash': no member 'hash' with the requirement's signature
