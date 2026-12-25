import lib::*
import ext::*

fn main() -> i32 {
    var g = G()
    return g.twice() + helper(1)
}
