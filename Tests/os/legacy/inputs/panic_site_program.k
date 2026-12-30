// Asks for a panic's place from C++ where no OS loads the image (no RUN line;
// panic_site_run.k): panic_site_host.cc includes panic_site_lib.k's emitted
// header.
import panic_site_lib

ffi "c" fn panic_site_report()

fn main() -> i32 {
    unsafe panic_site_report()
    return try panic_site_lib::half(0) catch => 1
}
