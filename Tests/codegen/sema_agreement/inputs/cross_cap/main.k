// The entry of the cap case of Tests/codegen/sema_agreement/cross_module_repair.k.
import util::*
import many::*

fn main() -> i32 {
    return many<i32>(1) + twice<i32>(1) + other(0) - 908
}
