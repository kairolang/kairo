// The operators that take a field as `self` by reference are the same refused
// in layout_pack_receiver.k when the field of a `@packed` record is aligned
// less than its type: a user `op []` and a user `op as`, besides the binary,
// compound and unary ones. A `const self` extension `op as` reads a copy.

struct Table {
    var items: [u32; 4]

    fn op [] (self, i: usize) -> *u32 {
        return &self.items[i]
    }

    fn op - (self) -> u32 {
        return self.items[0]
    }
}

struct Cell { var n: u32 }

struct Wrap { var n: u32 }

extend Cell {
    fn op as (self) -> u64 {
        return self.n
    }
}

extend Wrap {
    fn op as (const self) -> u64 {
        return self.n
    }
}

@packed struct H { var a: u8; var table: Table; var cell: Cell; var wrap: Wrap }

fn main() -> i32 {
    var h = H { a: 1, table: Table { items: [1, 2, 3, 4] }, cell: Cell { n: 1 }, wrap: Wrap { n: 2 } }
    var x = h.table[1]
    var y = -h.table
    var z = h.cell as u64
    var w = h.wrap as u64
    var t = h.table
    var u = t[2]
    return (x as i32) + (y as i32) + (z as i32) + (w as i32) + (u as i32)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_pack_receiver_ops.k:38:13: error [SC497E]: 'table' is aligned to 1 in the '@packed' record 'H', but '{{.*}}' needs 4: 'op {{.*}}' takes it by reference as 'self', which would claim an alignment it does not have
// CHECK: layout_pack_receiver_ops.k:39:14: error [SC497E]: 'table' is aligned to 1 in the '@packed' record 'H', but '{{.*}}' needs 4: 'op -' takes it by reference as 'self', which would claim an alignment it does not have
// CHECK: layout_pack_receiver_ops.k:40:13: error [SC497E]: 'cell' is aligned to 1 in the '@packed' record 'H', but '{{.*}}' needs 4: 'op as' takes it by reference as 'self', which would claim an alignment it does not have
