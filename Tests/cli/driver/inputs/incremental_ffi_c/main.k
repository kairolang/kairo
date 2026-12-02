// The entry of Tests/cli/driver/incremental_ffi_c_system_header.k: it
// reaches wrap's headers only through its import of wrap.
import wrap

fn main() -> i32 {
    return wrap::seven() - 7
}
