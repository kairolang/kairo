/// --- The Kairo Project ------------------ Lib/sys/standin/console.k --- ///
///
///   The console of a target with no operating system: two hooks the
///   target's own code may install before it reads or writes. Until then
///   UEFI uses the firmware's text protocols, a legacy BIOS image in 16-bit
///   code the BIOS's int 10h and int 16h, and one in protected or long mode,
///   where the BIOS cannot be called, the hardware: the VGA text buffer and
///   COM1 for output, the PS/2 keyboard and COM1 for input. On a bare
///   machine output is discarded and
///   input is at its end, so a program written for a hosted target runs
///   unchanged and silently.
///
///   Input from the firmware or BIOS keyboard is cooked until `console_raw`
///   turns that off: keys are echoed, Backspace edits the line, and Enter
///   ends it with "\n". Reads then hand the line out in pieces of any size,
///   and the next line starts when it is used up. Raw, each key is handed
///   over as typed, Enter as "\r", Backspace as DEL and the cursor keys as the
///   VT escape sequences a terminal sends.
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
    import os::arch::thread as arch_thread
    import os::uefi::image as efi_image
    import os::uefi::misc as efi_misc
    import os::uefi::simpletextout as efi_out_protocol
    import module::sync
} else if backend!(legacy16) {
    import os::arch::thread as arch_thread
    import os::legacy::int10
    import os::legacy::int16
    import module::sync
} else if backend!(legacy) {
    import os::arch::thread as arch_thread
    import os::arch::x86 as arch_x86
    import os::legacy::bda
    import os::legacy::serial
    import module::sync
}

// What set_console installed. The target's own console is not reached through
// a function value: a program that only writes does not carry the keyboard
priv static installed:  bool                                        = false
priv static read_hook:  fn(isize, unsafe *u8, usize) -> usize       = no_input
priv static write_hook: fn(isize, unsafe *const u8, usize) -> usize = discard

priv fn no_input(slot: isize, buf: unsafe *u8, size: usize) -> usize {
    return 0
}

priv fn discard(slot: isize, bytes: unsafe *const u8, size: usize) -> usize {
    return size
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
    installed  = true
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

    if installed {
        return read_hook(slot, unsafe &buf[0], buf.size())
    }

    eval if backend!(uefi, legacy16, legacy) {
        return key_read(unsafe &buf[0], buf.size())
    } else {
        return 0
    }
}

/// Writes `bytes` to console `slot`; returns the bytes taken.
pub fn console_write(slot: isize, bytes: [const u8;]) -> usize {
    if bytes.size() == 0 {
        return 0
    }

    if installed {
        return write_hook(slot, unsafe &bytes[0], bytes.size())
    }

    eval if backend!(uefi, legacy16, legacy) {
        return own_write(slot, unsafe &bytes[0], bytes.size())
    } else {
        return bytes.size()
    }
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
        // up, down, right, left, home, end
        const tail = b"ABCDHF"
        out[0] = 0x1B
        out[1] = 0x5B
        if c == KEY_DELETE {
            out[2] = 0x33
            out[3] = 0x7E
            return 4
        }

        out[2] = tail[(c - KEY_UP) as usize]
        return 3
    }

    if c < 0x80 {
        out[0] = c as u8
        return 1
    }

    // the last 6 bits to the last byte, and so on up to the lead byte
    const n:   usize = if c < 0x800 => 2 else if c < 0x10000 => 3 else => 4
    var   rest       = c
    for var i = n - 1; i > 0; --i {
        out[i] = (0x80 | (rest & 0x3F)) as u8
        rest   = rest >> 6
    }

    out[0] = ((((0xF00 as u32) >> n) & 0xF0) | rest) as u8
    return n
}

eval if backend!(uefi, legacy16, legacy) {
    // The line being typed is edited here, never in a reader's buffer, and is
    // read from `typed_at` on. The keyboard is asked only when nothing is
    // left, so Backspace cannot reach a byte that was handed out, and a read
    // of any size loses none. All three belong to in_word's holder, which may
    // wait for a key with it: a write never takes it. The thread that owns a
    // crash does not take it either, as a parked thread may hold it for good
    priv eval   TYPED_MAX: usize           = 1024
    priv static typed:     [u8; TYPED_MAX]
    priv static typed_at:  usize           = 0
    priv static typed_end: usize           = 0
    priv static in_word:   u32             = 0

    // One read from the keyboard: next_key waits for a key, echo_key shows one.
    // Returns 0 only when the keyboard is gone and nothing is left
    priv fn key_read(buf: unsafe *u8, size: usize) -> usize {
        var held = sync::Hold(&in_word, arch_thread::crash_mine())
        if typed_at == typed_end {
            type_line()
        }

        var n: usize = 0
        while n < size && typed_at < typed_end {
            unsafe {
                *(buf + n) = typed[typed_at]
            }

            ++typed_at
            ++n
        }

        return n
    }

    // Puts a key's bytes at the end of the line
    priv fn type_bytes(const bytes: [u8; 4], count: usize) {
        for var i: usize = 0; i < count; ++i {
            typed[typed_end] = bytes[i]
            ++typed_end
        }
    }

    // Fills the empty buffer: a line up to Enter, or one key when raw. The end
    // of the input ends the line where it is
    priv fn type_line() {
        var bytes: [u8; 4]
        typed_at  = 0
        typed_end = 0
        loop {
            const k = next_key()
            if k == KEY_NONE {
                return
            }

            if raw {
                const m = encode(if k == 0x08 => 0x7F as u32 else => k, &bytes)
                type_bytes(bytes, m)
                return
            }

            if k == 0x0D {
                echo_key(0x0A)
                bytes[0] = 0x0A
                type_bytes(bytes, 1)
                return
            }

            // Backspace: BS from the firmware, DEL from a serial terminal
            if k == 0x08 || k == 0x7F {
                // back over one character: its continuation bytes, then its lead byte
                if typed_end > 0 {
                    --typed_end
                    while typed_end > 0 && (typed[typed_end] & 0xC0) == 0x80 {
                        --typed_end
                    }

                    echo_key(0x08)
                    echo_key(0x20)
                    echo_key(0x08)
                }

                continue
            }

            if k >= KEY_UP {
                continue
            }

            // A full line takes no more characters. The last 4 bytes stay free
            // for Enter, or for a key when another thread turns raw on
            const m = encode(k, &bytes)
            if typed_end + m > TYPED_MAX - 4 {
                continue
            }

            type_bytes(bytes, m)
            echo_key(k)
        }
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
    priv fn own_write(slot: isize, bytes: unsafe *const u8, size: usize) -> usize {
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
                const unsafe *up = unsafe &units[0]
                cold::firmware(
                    fn ()|out, up| {
                        unsafe out->OutputString(out, up)
                    },
                )

                k = 0
            }
        }

        return size
    }

    priv fn echo_key(c: u32) {
        var units: [u16; 3] = [c as u16, 0, 0]
        if c == 0x0A {
            units[0] = 0x0D
            units[1] = 0x0A
        }

        const unsafe *out = efi_out(1)
        if out != &null {
            const unsafe *up = unsafe &units[0]
            cold::firmware(
                fn ()|out, up| {
                    unsafe out->OutputString(out, up)
                },
            )
        }
    }

    // waits for a key on ConIn: a character, or a KEY_ code
    priv fn next_key() -> u32 {
        const unsafe *st = efi_image::system_table()
        if st == &null {
            return KEY_NONE
        }

        unsafe {
            if st->ConIn == &null || st->BootServices == &null {
                return KEY_NONE
            }

            var          key: efi_misc::EFI_INPUT_KEY
            const unsafe *kp                          = unsafe &key
            loop {
                // With threads, the key is polled between yields: a wait in
                // the firmware would keep every other thread off the core.
                var got = false
                if arch_thread::PRESENT && arch_thread::started() {
                    cold::firmware(
                        fn ()|st, kp, *got| {
                            *got = unsafe st->ConIn->ReadKeyStroke(
                                st->ConIn,
                                kp,
                            ) == 0
                        },
                    )

                    if !got {
                        arch_thread::yield_now()
                        continue
                    }
                } else {
                    cold::firmware(
                        fn ()|st, kp, *got| {
                            var at: cold::EfiUintn = 0
                            unsafe st->BootServices->WaitForEvent(
                                1,
                                unsafe &st->ConIn->WaitForKey,
                                unsafe &at,
                            )

                            *got = unsafe st->ConIn->ReadKeyStroke(
                                st->ConIn,
                                kp,
                            ) == 0
                        },
                    )

                    if !got {
                        continue
                    }
                }

                if key.UnicodeChar != 0 {
                    return key.UnicodeChar
                }

                const scan = key.ScanCode as i32
                match scan {
                    case efi_misc::SCAN_UP {
                        return KEY_UP
                    } case efi_misc::SCAN_DOWN {
                        return KEY_DOWN
                    } case efi_misc::SCAN_RIGHT {
                        return KEY_RIGHT
                    } case efi_misc::SCAN_LEFT {
                        return KEY_LEFT
                    } case efi_misc::SCAN_HOME {
                        return KEY_HOME
                    } case efi_misc::SCAN_END {
                        return KEY_END
                    } case efi_misc::SCAN_DELETE {
                        return KEY_DELETE
                    } case efi_misc::SCAN_ESC {
                        return 0x1B
                    }
                    default { }
                }
            }
        }
    }
}

// --- legacy BIOS in 16-bit code: int 10h and int 16h ------------------------

eval if backend!(legacy16) {
    // code page 437 has ASCII and little else of Unicode: the rest shows as '?'
    priv fn echo_key(c: u32) {
        if c == 0x0A {
            unsafe int10::teletype(0x0D)
        }

        unsafe int10::teletype(if c < 0x80 => c as u8 else => 0x3F)
    }

    priv fn own_write(slot: isize, bytes: unsafe *const u8, size: usize) -> usize {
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
            echo_key(c)
        }

        return size
    }

    // waits for a key: AL the character, AH the scan code; an extended key
    // has AL 0 or 0xE0. With threads the key is polled between sleeps: a
    // wait in the BIOS holds the BIOS for every thread, and the tick never
    // switches out of BIOS code.
    priv fn next_key() -> u32 {
        loop {
            eval if arch_thread::PRESENT {
                if arch_thread::started() {
                    while unsafe int16::peek_key() == 0 {
                        arch_thread::sleep_ns(10000000)
                    }
                }
            }

            const k  = unsafe int16::read_key()
            const ch = (k & 0xFF) as u32
            if ch != 0 && ch != 0xE0 {
                return ch
            }

            const scan = (k >> 8) as u32
            match scan {
                case 0x48 {
                    return KEY_UP
                } case 0x50 {
                    return KEY_DOWN
                } case 0x4D {
                    return KEY_RIGHT
                } case 0x4B {
                    return KEY_LEFT
                } case 0x47 {
                    return KEY_HOME
                } case 0x4F {
                    return KEY_END
                } case 0x53 {
                    return KEY_DELETE
                }
                default { }
            }
        }
    }
}

// --- legacy BIOS in protected or long mode: the hardware ------------------
//
// After the OSDev wiki: "Printing To Screen" and "Text Mode Cursor" for the
// VGA text buffer and the CRTC's cursor registers, "PS/2 Keyboard" and
// "Keyboard" for the controller's ports and scan code set 1.

eval if backend!(legacy) {
    priv eval VGA:          usize = 0xB8000
    priv eval ATTR:         u16   = 0x0700  // light gray on black
    priv eval CRTC_INDEX:   u16   = 0x3D4
    priv eval CRTC_DATA:    u16   = 0x3D5
    priv eval PS2_DATA:     u16   = 0x60
    priv eval PS2_STATUS:   u16   = 0x64
    priv eval PS2_FULL:     u8    = 0x01    // a byte waits in the output buffer
    priv eval PS2_FROM_AUX: u8    = 0x20    // ... and it is the mouse's

    // The screen and the keyboard are one device each, with state in the
    // statics below and in port pairs (CRTC index and data) that two threads
    // would break by interleaving. out_word (sync's lock) is held for a whole
    // write, and by the echo of a read, so a write lands whole; the keyboard's
    // state is in_word's (key_read), held for a whole read. Lock order:
    // in_word, then out_word (a read echoes); a write takes only out_word.
    // Nothing else is called with either held. The thread that owns a crash
    // takes neither: a thread parked mid-write may hold out_word for good, and
    // the crash handler's output (it may write through sys) must come out; it
    // may interleave with what the parked thread had written
    priv static out_word: u32 = 0

    // the cursor's cell; read from the CRTC on first use
    priv static cursor: u32  = 0
    priv static placed: bool = false

    // The text buffer is device memory: every cell goes through a volatile
    // access, which the optimizer keeps, in order and whole.
    priv inline fn cell_read(at: u32) -> u16 {
        return arch_x86::mmio_read16((VGA + 2 * at as usize) as u64)
    }

    priv inline fn cell_write(at: u32, value: u16) {
        arch_x86::mmio_write16((VGA + 2 * at as usize) as u64, value)
    }

    // the screen in cells: the BIOS data area's, or 80x25 where it says nothing
    priv fn screen(@inout cols: u32, @inout rows: u32) {
        unsafe {
            const unsafe *area = bda::get()
            cols = if area->video_columns == 0 => 80 else => area->video_columns
            rows = if area->video_rows_minus_one == 0 => 25
                   else => area->video_rows_minus_one as u32 + 1
        }
    }

    priv fn crtc_cursor() -> u32 {
        arch_x86::port_out8(CRTC_INDEX, 0x0F)
        var at = arch_x86::port_in8(CRTC_DATA) as u32
        arch_x86::port_out8(CRTC_INDEX, 0x0E)
        at = at | ((arch_x86::port_in8(CRTC_DATA) as u32) << 8)
        return at
    }

    priv fn set_crtc_cursor(at: u32) {
        arch_x86::port_out8(CRTC_INDEX, 0x0F)
        arch_x86::port_out8(CRTC_DATA, (at & 0xFF) as u8)
        arch_x86::port_out8(CRTC_INDEX, 0x0E)
        arch_x86::port_out8(CRTC_DATA, ((at >> 8) & 0xFF) as u8)
    }

    // One character on the screen at the cursor: CR, LF, BS and TAB move
    // it, the rest is a cell; past the last row the screen scrolls a line.
    // Code page 437 has ASCII and little else of Unicode: the rest is '?'.
    priv fn vga_put(c: u32) {
        var cols: u32 = 0
        var rows: u32 = 0
        screen(&cols, &rows)
        if !placed {
            cursor = crtc_cursor()
            placed = true
        }

        var row = cursor / cols
        var col = cursor % cols
        match c {
            case 0x0A {
                col = 0
                row += 1
            } case 0x0D {
                col = 0
            } case 0x08 {
                if col > 0 {
                    col -= 1
                }
            } case 0x09 {
                col = (col + 8) & ~(7 as u32)
            } default {
                const glyph = if c >= 0x20 && c < 0x7F => c as u16 else => 0x3F
                cell_write(row * cols + col, ATTR | glyph)
                col += 1
            }
        }

        if col >= cols {
            col = 0
            row += 1
        }

        if row >= rows {
            for var i: u32 = 0; i < (rows - 1) * cols; ++i {
                cell_write(i, cell_read(i + cols))
            }

            for var i: u32 = 0; i < cols; ++i {
                cell_write((rows - 1) * cols + i, ATTR | 0x20)
            }

            row = rows - 1
        }

        cursor = row * cols + col
        set_crtc_cursor(cursor)
    }

    // the screen, and COM1 as the runtime's console writes it
    priv fn echo_key(c: u32) {
        var held = sync::Hold(&out_word, arch_thread::crash_mine())
        vga_put(c)
        var   bytes: [u8; 4]
        const n              = encode(c, &bytes)
        unsafe serial::say(unsafe &bytes[0], n)
    }

    priv fn own_write(slot: isize, bytes: unsafe *const u8, size: usize) -> usize {
        var held = sync::Hold(&out_word, arch_thread::crash_mine())
        const text: [const u8;] = unsafe Slice<const u8>(bytes, size)
        var   i:    usize       = 0
        while i < size {
            var c:   u32 = 0
            var used     = decode_wtf8(text, i, &c)
            if used == 0 {
                used = 1
                c    = 0xFFFD
            }

            i += used
            vga_put(c)
        }

        unsafe serial::say(bytes, size)
        return size
    }

    // scan code set 1 to the character, without and with Shift; 0 for none
    priv const PLAIN: [u8; 58] = [
        0,    0x1B, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36,
        0x37, 0x38, 0x39, 0x30, 0x2D, 0x3D, 0x08, 0x09,
        0x71, 0x77, 0x65, 0x72, 0x74, 0x79, 0x75, 0x69,
        0x6F, 0x70, 0x5B, 0x5D, 0x0D, 0,    0x61, 0x73,
        0x64, 0x66, 0x67, 0x68, 0x6A, 0x6B, 0x6C, 0x3B,
        0x27, 0x60, 0,    0x5C, 0x7A, 0x78, 0x63, 0x76,
        0x62, 0x6E, 0x6D, 0x2C, 0x2E, 0x2F, 0,    0x2A,
        0,    0x20,
    ]

    priv const SHIFTED: [u8; 58] = [
        0,    0x1B, 0x21, 0x40, 0x23, 0x24, 0x25, 0x5E,
        0x26, 0x2A, 0x28, 0x29, 0x5F, 0x2B, 0x08, 0x09,
        0x51, 0x57, 0x45, 0x52, 0x54, 0x59, 0x55, 0x49,
        0x4F, 0x50, 0x7B, 0x7D, 0x0D, 0,    0x41, 0x53,
        0x44, 0x46, 0x47, 0x48, 0x4A, 0x4B, 0x4C, 0x3A,
        0x22, 0x7E, 0,    0x7C, 0x5A, 0x58, 0x43, 0x56,
        0x42, 0x4E, 0x4D, 0x3C, 0x3E, 0x3F, 0,    0x2A,
        0,    0x20,
    ]

    priv static shift:    bool = false
    priv static ctrl:     bool = false
    priv static extended: bool = false

    // One byte from the PS/2 controller as a key, or KEY_NONE when it only
    // moves a modifier, ends a press or starts an extended key.
    priv fn ps2_key(code: u8) -> u32 {
        if code == 0xE0 {
            extended = true
            return KEY_NONE
        }

        const ext = extended
        extended = false
        const up  = (code & 0x80) != 0
        const key = code & 0x7F
        if key == 0x2A || key == 0x36 {
            shift = !up
            return KEY_NONE
        }

        if key == 0x1D {
            ctrl = !up
            return KEY_NONE
        }

        if up {
            return KEY_NONE
        }

        if ext {
            match key {
                case 0x48 {
                    return KEY_UP
                } case 0x50 {
                    return KEY_DOWN
                } case 0x4D {
                    return KEY_RIGHT
                } case 0x4B {
                    return KEY_LEFT
                } case 0x47 {
                    return KEY_HOME
                } case 0x4F {
                    return KEY_END
                } case 0x53 {
                    return KEY_DELETE
                } case 0x1C {
                    return 0x0D
                } default {
                    return KEY_NONE
                }
            }
        }

        if key as usize >= PLAIN.size() {
            return KEY_NONE
        }

        const c = (if shift => SHIFTED[key as usize] else => PLAIN[key as usize]) as u32
        if ctrl && c >= 0x40 && c < 0x80 {
            return c & 0x1F
        }

        return c
    }

    // waits for a key from the PS/2 keyboard or from COM1, whichever comes
    priv fn next_key() -> u32 {
        loop {
            const status = arch_x86::port_in8(PS2_STATUS)
            if (status & PS2_FULL) != 0 {
                const code = arch_x86::port_in8(PS2_DATA)
                if (status & PS2_FROM_AUX) == 0 {
                    const k = ps2_key(code)
                    if k != KEY_NONE {
                        return k
                    }
                }
            }

            // a NUL on the line is no key, and KEY_NONE would end the input
            const b? = serial::read_byte()
            if b != null && b != 0 {
                return b
            }
        }
    }
}
