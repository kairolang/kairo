ffi "c++" import "abi_shared.hh"

fn main() -> i32 {
    return c_total(klib::both()) - 2
}
