// Tests/cli/driver/incremental_cycle_purity.k: outside the cycle, declares bb.
import B::bb

pub fn cc(x: i32) -> i32 {
    return bb(x) + 2
}
