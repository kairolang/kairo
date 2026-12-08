/// --- The Kairo Project ------------------ Lib/sys/standin/console.k --- ///
///
///   The console of a target with no operating system: two hooks the
///   target's own code may install before it reads or writes. Until then
///   UEFI uses the firmware's text protocols and a legacy BIOS image its
///   int 10h and int 16h services; on a bare machine output is discarded and
///   input is at its end, so a program written for a hosted target runs
///   unchanged and silently.
///
///   Input from the firmware or BIOS keyboard is cooked until `console_raw`
///   turns that off: keys are echoed, Backspace edits the line and a read
///   ends at Enter with "\n". Raw, each key is handed over as typed, Enter as
///   "\r", Backspace as DEL and the cursor keys as the VT escape sequences a
///   terminal sends.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::cold
import module::os_str::decode_wtf8

eval if defined!(__UEFI__) {
    import os::uefi::image as efi_image
    import os::uefi::misc as efi_misc
    import os::uefi::simpletextout as efi_out_protocol
} else if backend!(legacy) && defined!(__i386__) {
    import os::legacy::int10
    import os::legacy::int16
}

priv fn no_input(slot: isize, buf: unsafe *u8, size: usize) -> usize {
    return 0
}

priv fn discard(slot: isize, bytes: unsafe *const u8, size: usize) -> usize {
    return size
}

eval if defined!(__UEFI__) {
    priv static read_hook:  fn(isize, unsafe *u8, usize) -> usize       = efi_read
    priv static write_hook: fn(isize, unsafe *const u8, usize) -> usize = efi_write
} else if backend!(legacy) && defined!(__i386__) {
    priv static read_hook:  fn(isize, unsafe *u8, usize) -> usize       = bios_read
    priv static write_hook: fn(isize, unsafe *const u8, usize) -> usize = bios_write
} else {
    priv static read_hook:  fn(isize, unsafe *u8, usize) -> usize       = no_input
    priv static write_hook: fn(isize, unsafe *const u8, usize) -> usize = discard
}

// keys typed are handed over as they come, not edited as a line
priv static raw: bool = false

/// Installs the console of this target. `read` fills up to `size` bytes at
/// the pointer and returns how many (0: no more input); `write` takes
/// `size` bytes and returns how many it took. `slot` is the handle's value:
/// 0 input, 1 output, 2 errors.
pub fn set_console(read:  fn(isize, unsafe *u8, usize) -> usize,
                   write: fn(isize, unsafe *const u8, usize) -> usize) {
    read_hook  = read
    write_hook = write
}

/// Turns the line editing of the firmware or BIOS keyboard off (`on`) or
/// back on, and returns whether it was off. An installed console decides
/// its own input.
pub fn console_raw(on: bool) -> bool {
    const was = raw
    raw = on
    return was
}

/// Reads from console `slot` into `buf`; returns the bytes read, 0 at the
/// end of input.
pub fn console_read(slot: isize, @inout buf: [u8;]) -> usize {
    if buf.size() == 0 {
        return 0
    }

    return read_hook(slot, unsafe &buf[0], buf.size())
}

/// Writes `bytes` to console `slot`; returns the bytes taken.
pub fn console_write(slot: isize, bytes: [const u8;]) -> usize {
    if bytes.size() == 0 {
        return 0
    }

    return write_hook(slot, unsafe &bytes[0], bytes.size())
}

// --- keyboards ----------------------------------------------------------------

// What a keyboard source gives besides characters: no more input, and the
// keys with no character, above every code point.
priv eval KEY_NONE:   u32 = 0
priv eval KEY_UP:     u32 = 0x110001
priv eval KEY_DOWN:   u32 = 0x110002
priv eval KEY_RIGHT:  u32 = 0x110003
priv eval KEY_LEFT:   u32 = 0x110004
priv eval KEY_HOME:   u32 = 0x110005
priv eval KEY_END:    u32 = 0x110006
priv eval KEY_DELETE: u32 = 0x110007

// `c` as UTF-8 at `out`, or a key's escape sequence; returns the bytes
priv fn encode(c: u32, @inout out: [u8; 4]) -> usize {
    if c >= KEY_UP {
        out[0] = 0x1B
        out[1] = 0x5B
        if c == KEY_DELETE {
            out[2] = 0x33
            out[3] = 0x7E
            return 4
        }

        // A B C D H F: up, down, right, left, home, end
        const tail: [u8; 6] = [0x41, 0x42, 0x43, 0x44, 0x48, 0x46]
        out[2] = tail[(c - KEY_UP) as usize]
        return 3
    }

    if c < 0x80 {
        out[0] = c as u8
        return 1
    }

    if c < 0x800 {
        out[0] = (0xC0 | (c >> 6)) as u8
        out[1] = (0x80 | (c & 0x3F)) as u8
        return 2
    }

    if c < 0x10000 {
        out[0] = (0xE0 | (c >> 12)) as u8
        out[1] = (0x80 | ((c >> 6) & 0x3F)) as u8
        out[2] = (0x80 | (c & 0x3F)) as u8
        return 3
    }

    out[0] = (0xF0 | (c >> 18)) as u8
    out[1] = (0x80 | ((c >> 12) & 0x3F)) as u8
    out[2] = (0x80 | ((c >> 6) & 0x3F)) as u8
    out[3] = (0x80 | (c & 0x3F)) as u8
    return 4
}

// One read from a keyboard: `next` waits for a key, `echo` shows one.
// shortcut: a key whose bytes do not fit the rest of `buf` is dropped; a
// caller reading less than 4 bytes at a time can lose one
priv fn key_read(buf: unsafe *u8, size: usize, next: fn() -> u32, echo: fn(u32)) -> usize {
    var bytes: [u8; 4]
    var n:     usize   = 0
    loop {
        const k = next()
        if k == KEY_NONE {
            return n
        }

        if raw {
            const m = encode(if k == 0x08 => 0x7F as u32 else => k, &bytes)
            for var i: usize = 0; i < m && n < size; ++i {
                unsafe {
                    *(buf + n) = bytes[i]
                }

                ++n
            }

            return n
        }

        if k == 0x0D {
            echo(0x0A)
            unsafe {
                *(buf + n) = 0x0A
            }

            return n + 1
        }

        // Backspace: BS from the firmware, DEL from a serial terminal
        if k == 0x08 || k == 0x7F {
            // back over one character: its continuation bytes, then its lead byte
            if n > 0 {
                --n
                while n > 0 && (unsafe *(buf + n) & 0xC0) == 0x80 {
                    --n
                }

                echo(0x08)
                echo(0x20)
                echo(0x08)
            }

            continue
        }

        if k >= KEY_UP {
            continue
        }

        const m = encode(k, &bytes)
        // one byte stays free for the "\n" of Enter
        if n + m >= size {
            return n
        }

        for var i: usize = 0; i < m; ++i {
            unsafe {
                *(buf + n) = bytes[i]
            }

            ++n
        }

        echo(k)
    }
}

// --- UEFI: Simple Text Input and Output -------------------------------------

eval if defined!(__UEFI__) {
    // ConOut for output, StdErr for errors; null after ExitBootServices
    priv fn efi_out(slot: isize) -> unsafe *efi_out_protocol::EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL {
        const unsafe *st = efi_image::system_table()
        if st == &null {
            return &null
        }

        unsafe {
            if slot == 2 && st->StdErr != &null {
                return st->StdErr
            }

            return st->ConOut
        }
    }

    // UTF-8 to UCS-2 in pieces of the stack buffer, "\n" as "\r\n"; what
    // UCS-2 cannot hold, or is not UTF-8, shows as U+FFFD
    priv fn efi_write(slot: isize, bytes: unsafe *const u8, size: usize) -> usize {
        const unsafe *out = efi_out(slot)
        // the console is gone: dropped, as a closed standard handle's bytes are
        if out == &null {
            return size
        }

        const text:  [const u8;] = unsafe Slice<const u8>(bytes, size)
        var   units: [u16; 130]
        var   k:     usize       = 0
        var   i:     usize       = 0
        while i < size {
            var c:   u32 = 0
            var used     = decode_wtf8(text, i, &c)
            if used == 0 {
                used = 1
                c    = 0xFFFD
            }

            i += used
            if c >= 0x10000 || (c >= 0xD800 && c < 0xE000) {
                c = 0xFFFD
            }

            if c == 0x0A {
                units[k] = 0x0D
                ++k
            }

            units[k] = c as u16
            ++k
            if k >= 128 || i >= size {
                units[k] = 0
                unsafe {
                    out->OutputString(out, unsafe &units[0])
                }

                k = 0
            }
        }

        return size
    }

    priv fn efi_echo(c: u32) {
        var units: [u16; 3] = [c as u16, 0, 0]
        if c == 0x0A {
            units[0] = 0x0D
            units[1] = 0x0A
        }

        const unsafe *out = efi_out(1)
        if out != &null {
            unsafe {
                out->OutputString(out, unsafe &units[0])
            }
        }
    }

    // waits for a key on ConIn: a character, or a KEY_ code
    priv fn efi_key() -> u32 {
        const unsafe *st = efi_image::system_table()
        if st == &null {
            return KEY_NONE
        }

        unsafe {
            if st->ConIn == &null || st->BootServices == &null {
                return KEY_NONE
            }

            var key: efi_misc::EFI_INPUT_KEY
            loop {
                var at: cold::EfiUintn = 0
                st->BootServices->WaitForEvent(
                    1,
                    unsafe &st->ConIn->WaitForKey,
                    unsafe &at,
                )

                if st->ConIn->ReadKeyStroke(st->ConIn, unsafe &key) != 0 {
                    continue
                }

                if key.UnicodeChar != 0 {
                    return key.UnicodeChar as u32
                }

                const scan = key.ScanCode as i32
                if scan == efi_misc::SCAN_UP {
                    return KEY_UP
                }

                if scan == efi_misc::SCAN_DOWN {
                    return KEY_DOWN
                }

                if scan == efi_misc::SCAN_RIGHT {
                    return KEY_RIGHT
                }

                if scan == efi_misc::SCAN_LEFT {
                    return KEY_LEFT
                }

                if scan == efi_misc::SCAN_HOME {
                    return KEY_HOME
                }

                if scan == efi_misc::SCAN_END {
                    return KEY_END
                }

                if scan == efi_misc::SCAN_DELETE {
                    return KEY_DELETE
                }

                if scan == efi_misc::SCAN_ESC {
                    return 0x1B
                }
            }
        }
    }

    priv fn efi_read(slot: isize, buf: unsafe *u8, size: usize) -> usize {
        return key_read(buf, size, efi_key, efi_echo)
    }
}

// --- legacy BIOS: int 10h and int 16h ---------------------------------------

eval if backend!(legacy) && defined!(__i386__) {
    // code page 437 has ASCII and little else of Unicode: the rest shows as '?'
    priv fn bios_put(c: u32) {
        if c == 0x0A {
            unsafe int10::teletype(0x0D)
        }

        unsafe int10::teletype(if c < 0x80 => c as u8 else => 0x3F)
    }

    priv fn bios_write(slot: isize, bytes: unsafe *const u8, size: usize) -> usize {
        const text: [const u8;] = unsafe Slice<const u8>(bytes, size)
        var   i:    usize       = 0
        while i < size {
            var c:   u32 = 0
            var used     = decode_wtf8(text, i, &c)
            if used == 0 {
                used = 1
                c    = 0x3F
            }

            i += used
            bios_put(c)
        }

        return size
    }

    // waits for a key: AL the character, AH the scan code; an extended key
    // has AL 0 or 0xE0
    priv fn bios_key() -> u32 {
        loop {
            const k  = unsafe int16::read_key()
            const ch = (k & 0xFF) as u32
            if ch != 0 && ch != 0xE0 {
                return ch
            }

            const scan = (k >> 8) as u32
            if scan == 0x48 {
                return KEY_UP
            }

            if scan == 0x50 {
                return KEY_DOWN
            }

            if scan == 0x4D {
                return KEY_RIGHT
            }

            if scan == 0x4B {
                return KEY_LEFT
            }

            if scan == 0x47 {
                return KEY_HOME
            }

            if scan == 0x4F {
                return KEY_END
            }

            if scan == 0x53 {
                return KEY_DELETE
            }
        }
    }

    priv fn bios_read(slot: isize, buf: unsafe *u8, size: usize) -> usize {
        return key_read(buf, size, bios_key, bios_put)
    }
}
