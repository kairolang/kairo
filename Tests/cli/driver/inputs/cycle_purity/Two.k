// The second entry of Tests/cli/driver/incremental_cycle_purity.k: meets B
// (through C) before A. The import order is the test: keep it unsorted.
import C::cc
import A::aa

fn main() -> i32 {
    return cc(2) + aa(1)
}
