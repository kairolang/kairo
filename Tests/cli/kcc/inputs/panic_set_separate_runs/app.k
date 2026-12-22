ffi "c" import "math.h" as cm

import lib
import other
import sqrt

fn main() -> i32 {
    var r = 0
    var a0 = try lib::risky0(1) catch e: sqrt::Bad => 10 catch e: other::Closed => 20
    if a0 != 10 {
        r = r + 1
    }

    var a1 = try lib::risky1(1) catch e: sqrt::Worse => 10 catch e: other::Closed => 20
    if a1 != 10 {
        r = r + 2
    }

    var a2 = try lib::risky2(1) catch e: sqrt::Lost => 10 catch e: other::Closed => 20
    if a2 != 10 {
        r = r + 4
    }

    var a3 = try lib::risky3(1) catch e: sqrt::Torn => 10 catch e: other::Closed => 20
    if a3 != 10 {
        r = r + 8
    }

    return r
}
