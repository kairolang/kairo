// Imported by Tests/codegen/sema_agreement/cross_module_repair.k beside
// inputs/pch/util.k: eight calls of `chosen` the importing TU walks, and
// re-points, before the body of util's `twice`.
import util::*

pub fn <T> many(x: T) -> i32 {
    return chosen(0) + chosen(0) + chosen(0) + chosen(0) + chosen(0) + chosen(0) + chosen(0) + chosen(0)
}
