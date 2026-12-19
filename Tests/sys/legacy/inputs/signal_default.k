// Shared by the sys::signal default-action run tests of the targets with no OS (no RUN
// line). A raise that nothing watches or ignores ends the program through the signal crash
// path, as POSIX's default action does: the runtime's crash report, or the program's own
// @handler(signal) (signal_hooks.k, given as a second file) with the signal's Linux number. -D picks the run:
//   (none)   raise Interrupt
//   TERM     raise Terminate
//   DROPPED  raise Interrupt after a Watch on it has come and gone
//   CHILD    raise Child, which does nothing, then Interrupt
// The entry is efi_main on UEFI, main on the BIOS targets.

import sys::handle
import sys::signal
import sys::signal::Signal
import sys::tty

fn say(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch { }
}

fn run() -> i32 {
    try {
        eval if defined!(DROPPED) {
            {
                var w = signal::Watch::create([Signal::Interrupt])
                signal::raise(Signal::Interrupt)
                say(b"watched raise: the program went on\n")
            }
        }

        eval if defined!(CHILD) {
            signal::raise(Signal::Child)
            say(b"child raise: the program went on\n")
        }

        say(b"before the raise\n")
        eval if defined!(TERM) {
            signal::raise(Signal::Terminate)
        } else {
            signal::raise(Signal::Interrupt)
        }
    } catch {
        say(b"raise failed\n")
    }

    say(b"not reached\n")
    return 0
}

eval if defined!(__UEFI__) {
    ffi "c" fn efi_main(image: unsafe *void, st: unsafe *void) -> usize {
        return run() as usize
    }
} else {
    fn main() -> i32 {
        return run()
    }
}
