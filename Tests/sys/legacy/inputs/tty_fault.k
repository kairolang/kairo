// A fault inside sys's console write, in long mode on a legacy BIOS machine.
// The write is handed text at an address that is not canonical, so reading
// it is a general protection fault while the write holds the console's lock.
// The @handler(signal) then reports through sys::tty, which would wait on that
// lock for ever (the thread that holds it is the one that waits); the owner of
// a crash takes none.

import sys::handle
import sys::tty

fn report() {
    try {
        tty::write_text(handle::stdout(), b"\nfault via sys: reported\n")
    } catch { }
}

// reached through a pointer: the handler check follows only the calls it can
// see, and a program may report through a library it holds a pointer to
static reporter: unsafe fn() = report

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    unsafe reporter()
    while true {}
}

fn say(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch { }
}

fn main() -> i32 {
    say(b"fault test:\n")
    const unsafe *far = unsafe (0x8000000000000000 as usize as unsafe *const u8)
    say(unsafe Slice<const u8>(far, 8))
    say(b"not reached\n")
    return 0
}
