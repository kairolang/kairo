// A length field sizes the object and places every field after its array,
// so it is frozen once the object is built: any write is SC071E, in a
// method, through a pointer, and in a constructor's body (whose lengths
// come from its shape clause). Other fields, and the array's elements,
// stay writable.
struct Packet { var n: u16; var words: [u32; n]; var m: u16; var tail: [u8; m]; var crc: u32 }

class Buf {
    var n: u32
    var b: [u8; n]
    var tag: i32 = 0

    fn Buf(self, k: u32) shape { n: k } {
        self.n = k
        self.tag = 1
    }

    fn grow(self) {
        self.n += 1
        self.b[0] = 2
    }
}

fn frz(p: *Packet) {
    p->n = 3
    p->m++
    p->crc = 1
    p->words[0] = 7
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: runtime_shape_frozen_len.k:6:8: error [SC116E]: the runtime-shaped type 'Packet' (computed, 2 runtime fields) is not yet supported
// CHECK-DAG: runtime_shape_frozen_len.k:8:7: error [SC116E]: the runtime-shaped type 'Buf' (computed, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_frozen_len.k:14:9: error [SC071E]: 'n' sizes 'b'; it cannot change after the object is built
// CHECK-DAG: runtime_shape_frozen_len.k:9:9: note [SC071N]: 'n' is a length field: the size of 'b' and the place of every field after it are read from it
// CHECK-DAG: runtime_shape_frozen_len.k:19:9: error [SC071E]: 'n' sizes 'b'; it cannot change after the object is built
// CHECK-DAG: runtime_shape_frozen_len.k:25:5: error [SC071E]: 'n' sizes 'words'; it cannot change after the object is built
// CHECK-DAG: runtime_shape_frozen_len.k:26:5: error [SC071E]: 'm' sizes 'tail'; it cannot change after the object is built
