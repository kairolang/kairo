ffi "c" import "math.h" as cm

import lib_reversed
import sqrt

fn main() -> i32 {
    var r  = 0
    var a0 = try lib_reversed::risky0(1) catch e: sqrt::Bad => 10 catch => 20
    if a0 != 10 {
        r = r + 1
    }

    var a1 = try lib_reversed::risky1(1) catch e: sqrt::Worse => 10 catch => 20
    if a1 != 10 {
        r = r + 2
    }

    var a2 = try lib_reversed::risky2(2) catch e: sqrt::Lost => 10 catch => 20
    if a2 != 20 {
        r = r + 4
    }

    return r
}
