/// --- The Kairo Project -------------------- Lib/os/legacy/int16.k --- ///
///
///   os::legacy::int16: BIOS keyboard services (int 16h).
///   The calls exist for 32-bit x86 and work only in 16-bit real-mode code
///   (--target=i686-unknown-none-code16) with DS and ES 0, which the start
///   code of a boot-sector image sets: a buffer is named by its address and
///   lies below 64 KiB. Each returns what the BIOS returns.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if (defined!(__i386__) || defined!(__x86_64__)) && !defined!(__unix__) && !defined!(_WIN32) && !defined!(__APPLE__) && !defined!(__UEFI__) {
    ffi "c++" import "../include/legacy.hh" as c

    /// Function numbers (AH). The EXT_ ones know the 101-key keyboard's extra keys.
    pub eval READ_KEY:        u8 = 0x00
    pub eval PEEK_KEY:        u8 = 0x01
    pub eval SHIFT_FLAGS:     u8 = 0x02
    pub eval SET_TYPEMATIC:   u8 = 0x03
    pub eval STORE_KEY:       u8 = 0x05
    pub eval EXT_READ_KEY:    u8 = 0x10
    pub eval EXT_PEEK_KEY:    u8 = 0x11
    pub eval EXT_SHIFT_FLAGS: u8 = 0x12

    /// Bits of the shift flags byte.
    pub eval SHIFT_RIGHT:       u8 = 0x01
    pub eval SHIFT_LEFT:        u8 = 0x02
    pub eval SHIFT_CTRL:        u8 = 0x04
    pub eval SHIFT_ALT:         u8 = 0x08
    pub eval SHIFT_SCROLL_LOCK: u8 = 0x10
    pub eval SHIFT_NUM_LOCK:    u8 = 0x20
    pub eval SHIFT_CAPS_LOCK:   u8 = 0x40
    pub eval SHIFT_INSERT:      u8 = 0x80

    eval if defined!(__i386__) {
        /// Waits for a key (AH=00h): the scan code in the high byte, the
        /// character in the low (0 for a key with none).
        pub inline fn read_key() unsafe -> u16 {
            var r = c::os::bios_call(0x0000)
            c::os::int16(&r)
            return r.eax as u16
        }

        /// The next key without removing it, or 0 when none waits (AH=01h).
        pub inline fn peek_key() unsafe -> u16 {
            var r = c::os::bios_call(0x0100)
            c::os::int16(&r)
            if r.zero != 0 {
                return 0
            }

            return r.eax as u16
        }

        /// The shift flags byte (AH=02h).
        pub inline fn shift_flags() unsafe -> u8 {
            var r = c::os::bios_call(0x0200)
            c::os::int16(&r)
            return r.eax as u8
        }
    }
}
