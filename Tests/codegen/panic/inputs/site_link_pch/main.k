// Three TUs under one interface PCH: thrower.k has a panic site, quiet.k and
// this file have none.
import self::quiet
import self::thrower

fn main() -> i32 {
    var v = try thrower::boom(quiet::seven()) catch => 40
    return v + quiet::seven()
}
