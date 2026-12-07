// The entry of the cap case of Tests/codegen/sema_agreement/cross_module_repair.k.
import util::*
import many::*

fn main() -> i32 {
    // & 255: the exit status the test reads is the low byte on every host
    return (many<i32>(1) + twice<i32>(1) + other(0) - 908) & 255
}
