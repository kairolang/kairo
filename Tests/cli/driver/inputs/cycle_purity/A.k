// Tests/cli/driver/incremental_cycle_purity.k: one half of the import cycle.
import B::bb

pub fn aa(x: i32) -> i32 {
    return x * 2
}

pub fn a_uses(x: i32) -> i32 {
    return bb(x)
}
