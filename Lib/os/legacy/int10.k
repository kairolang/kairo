/// --- The Kairo Project -------------------- Lib/os/legacy/int10.k --- ///
///
///   os::legacy::int10: BIOS video services (int 10h): the function numbers,
///   the standard modes, and the calls a boot loader makes.
///   The calls exist for 32-bit x86: in 16-bit real-mode code
///   (--target=i686-unknown-none-code16), and in 32-bit protected mode
///   (i686-unknown-none-elf) through a real-mode thunk when a BIOS is there
///   (bda::present). 64-bit code cannot call the BIOS: the calls are
///   compile errors there.
///   16-bit code runs with DS and ES 0, which the start code of a
///   boot-sector image sets. Each returns what the BIOS returns.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if (defined!(__i386__) || defined!(__x86_64__)) && !defined!(__unix__) && !defined!(_WIN32) && !defined!(__APPLE__) && !defined!(__UEFI__) {
    ffi "c++" import "../include/legacy.hh" as c

    /// Function numbers (AH).
    pub eval SET_MODE:         u8 = 0x00
    pub eval SET_CURSOR_SHAPE: u8 = 0x01
    pub eval SET_CURSOR:       u8 = 0x02
    pub eval GET_CURSOR:       u8 = 0x03
    pub eval SET_PAGE:         u8 = 0x05
    pub eval SCROLL_UP:        u8 = 0x06
    pub eval SCROLL_DOWN:      u8 = 0x07
    pub eval READ_CHAR:        u8 = 0x08
    pub eval WRITE_CHAR_ATTR:  u8 = 0x09
    pub eval WRITE_CHAR:       u8 = 0x0A
    pub eval TELETYPE:         u8 = 0x0E
    pub eval GET_MODE:         u8 = 0x0F
    pub eval WRITE_STRING:     u8 = 0x13

    /// Video modes (AL of SET_MODE). Bit 7 set keeps the screen's contents.
    pub eval MODE_TEXT_40X25:      u8 = 0x01
    pub eval MODE_TEXT_80X25:      u8 = 0x03
    pub eval MODE_TEXT_80X25_MONO: u8 = 0x07
    pub eval MODE_320X200_4:       u8 = 0x04
    pub eval MODE_640X200_2:       u8 = 0x06
    pub eval MODE_640X480_16:      u8 = 0x12
    pub eval MODE_320X200_256:     u8 = 0x13
    pub eval MODE_NO_CLEAR:        u8 = 0x80

    /// The text attribute a BIOS starts with: light grey on black.
    pub eval ATTR_DEFAULT: u8 = 0x07
    /// Where colour text memory is mapped: 80x25 cells of (character, attribute).
    pub eval TEXT_BUFFER: usize = 0xB8000

    eval if defined!(__i386__) {
        /// Sets the video mode and clears the screen (AH=00h).
        pub inline fn set_mode(mode: u8) unsafe {
            var r = c::os::bios_call(mode)
            c::os::int10(&r)
        }

        /// The current video mode (AH=0Fh).
        pub inline fn get_mode() unsafe -> u8 {
            var r = c::os::bios_call(0x0F00)
            c::os::int10(&r)
            return r.eax as u8
        }

        /// Writes `ch` at the cursor of page 0 and advances the cursor,
        /// scrolling at the bottom; CR, LF, BS and BEL act (AH=0Eh).
        pub inline fn teletype(ch: u8) unsafe {
            var r = c::os::bios_call(0x0E00 | ch as u32)
            r.ebx = 0x0007
            c::os::int10(&r)
        }

        /// Moves the cursor of `page` (AH=02h).
        pub inline fn set_cursor(page: u8, row: u8, column: u8) unsafe {
            var r = c::os::bios_call(0x0200)
            r.ebx = (page as u32) << 8
            r.edx = (row as u32) << 8 | column as u32
            c::os::int10(&r)
        }

        /// The cursor of `page`: row in the high byte, column in the low (AH=03h).
        pub inline fn get_cursor(page: u8) unsafe -> u16 {
            var r = c::os::bios_call(0x0300)
            r.ebx = (page as u32) << 8
            c::os::int10(&r)
            return r.edx as u16
        }
    } else {
        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn set_mode(mode: u8) unsafe

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn get_mode() unsafe -> u8

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn teletype(ch: u8) unsafe

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn set_cursor(page: u8, row: u8, column: u8) unsafe

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn get_cursor(page: u8) unsafe -> u16
    }
}
