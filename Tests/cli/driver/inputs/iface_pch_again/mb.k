// Tests/cli/driver/incremental_iface_pch_again.k: compiles alone and is
// refused beside ma.k's instance
ffi "c++" import "once.hh"

pub fn fb(v: i32) -> i32 {
    return second(v) * v
}
