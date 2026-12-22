// A baseline file whose inline function the line file calls: the line file's
// companion defines the copy an out-of-line call binds to.

pub inline fn half(x: i32) -> i32 {
    return x / 2
}
