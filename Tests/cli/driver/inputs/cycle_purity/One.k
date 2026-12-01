// The first entry of Tests/cli/driver/incremental_cycle_purity.k: meets A
// before B.
import A::aa
import C::cc

fn main() -> i32 {
    return aa(1) + cc(2)
}
