import use_binary::*
import use_cast::*
import use_compound::*
import use_contains::*
import use_postfix::*
import use_subscript::*
import use_unary::*

fn main() -> i32 {
    return use_binary() + use_unary() + use_subscript() + use_compound() + use_postfix() + use_contains() + use_cast()
}
