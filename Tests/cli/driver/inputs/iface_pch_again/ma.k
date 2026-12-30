// Tests/cli/driver/incremental_iface_pch_again.k: an inline body, so the
// interface PCH holds the call and every unit under it makes the instance
ffi "c++" import "once.hh"

pub inline fn fa(v: i32) -> i32 {
    return first(v) + v
}
