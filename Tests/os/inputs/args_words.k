// Shared by the argument run tests (no RUN line): prints main's argv and
// sys::args, each word between <> and each byte outside printable ASCII in
// hex. UEFI has a console; with no OS the line goes out through crash!, which
// the runtime writes to the serial port or the board's UART.

import std::c_char
import sys::args
import sys::os_str::*

eval if defined!(__UEFI__) {
    import std::io
}

priv fn word(out: *string, s: OsStr) {
    const bytes = s.bytes()
    out->push_string(" <")
    for var i: usize = 0; i < bytes.size(); ++i {
        const b = bytes[i]
        if b >= 0x20 && b < 0x7F {
            out->push(b as char)
        } else {
            out->push_string(f"\\x{b:02x}")
        }
    }

    out->push_string(">")
}

fn main(argc: i32, argv: unsafe *(unsafe *c_char)) -> i32 {
    var seen: string = f"argv {argc}:"
    for var i: i32 = 0; i < argc; ++i {
        word(&seen, unsafe OsStr::from_c(unsafe *(argv + i as usize)))
    }

    var told: string = f"args {args::count()}:"
    for var i: usize = 0; i < args::count(); ++i {
        const a = args::get(i)
        if a != null {
            word(&told, a)
        }
    }

    const ended = unsafe *(argv + argc as usize) as usize == 0

    eval if defined!(__UEFI__) {
        std::println(seen)
        std::println(f"ends in null: {ended}")
        std::println(told)
        return 0
    } else {
        crash!(f"{seen} | ends in null: {ended} | {told} | done")
    }
}
