// Tests/cli/driver/incremental_cycle_purity.k: the other half; bb's purity
// would follow aa's if B could read it.
import A::aa

pub fn bb(x: i32) -> i32 {
    return aa(x) + 1
}
