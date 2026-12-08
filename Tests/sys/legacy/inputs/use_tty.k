// Imported by type_check.k: every tty function, on the legacy tier.
import sys::error::*
import sys::handle
import sys::tty

fn all() panic(FsError!) {
    tty::is_terminal(handle::stdout())
    tty::size(handle::stdout())
    tty::enable_vt(handle::stdout())
    tty::write_text(handle::stdout(), b"x")
    tty::restore(handle::stdin(), tty::enter_raw(handle::stdin()))
}

fn main() -> i32 {
    return 0
}
