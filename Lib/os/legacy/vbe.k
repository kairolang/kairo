/// --- The Kairo Project ---------------------- Lib/os/legacy/vbe.k --- ///
///
///   os::legacy::vbe: the VESA BIOS Extensions (int 10h, AH=4Fh): function
///   numbers, status values, mode bits, and the two information blocks.
///   The calls exist for 32-bit x86: in 16-bit real-mode code
///   (--target=i686-unknown-none-code16), and in 32-bit protected mode
///   (i686-unknown-none-elf) through a real-mode thunk when a BIOS is there
///   (bda::present). 64-bit code cannot call the BIOS: the calls are
///   compile errors there.
///   A block is named by its address; in 16-bit code it lies in the first
///   MiB, and get_info and get_mode_info return STATUS_FAILED for one past
///   it and never reach the BIOS; 32-bit code moves one past it through low
///   memory. Each returns what the BIOS returns.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if (defined!(__i386__) || defined!(__x86_64__)) && !defined!(__unix__) && !defined!(_WIN32) && !defined!(__APPLE__) && !defined!(__UEFI__) {
    ffi "c++" import "../include/legacy.hh" as c

    /// What function 00h fills: 512 bytes.
    pub type VbeInfoBlock = c::os::vbe_info_block
    /// What function 01h fills: 256 bytes.
    pub type ModeInfoBlock = c::os::vbe_mode_info_block

    /// Function numbers (AX).
    pub eval GET_INFO:                 u16 = 0x4F00
    pub eval GET_MODE_INFO:            u16 = 0x4F01
    pub eval SET_MODE:                 u16 = 0x4F02
    pub eval GET_MODE:                 u16 = 0x4F03
    pub eval SAVE_RESTORE_STATE:       u16 = 0x4F04
    pub eval WINDOW_CONTROL:           u16 = 0x4F05
    pub eval SCAN_LINE_LENGTH:         u16 = 0x4F06
    pub eval DISPLAY_START:            u16 = 0x4F07
    pub eval DAC_PALETTE_FORMAT:       u16 = 0x4F08
    pub eval PALETTE_DATA:             u16 = 0x4F09
    pub eval PROTECTED_MODE_INTERFACE: u16 = 0x4F0A
    pub eval PIXEL_CLOCK:              u16 = 0x4F0B
    pub eval GET_EDID:                 u16 = 0x4F15

    /// What a call returns in AX: AL=4Fh says the function exists, AH is the result.
    pub eval STATUS_OK:                   u16 = 0x004F
    pub eval STATUS_FAILED:               u16 = 0x014F
    pub eval STATUS_UNSUPPORTED_HARDWARE: u16 = 0x024F
    pub eval STATUS_INVALID_IN_MODE:      u16 = 0x034F

    /// Bits of the mode number given to SET_MODE.
    pub eval MODE_LINEAR:   u16 = 0x4000
    pub eval MODE_NO_CLEAR: u16 = 0x8000
    /// Ends the mode list of VbeInfoBlock::video_modes.
    pub eval MODE_LIST_END: u16 = 0xFFFF

    /// Bits of ModeInfoBlock::mode_attributes.
    pub eval ATTR_SUPPORTED:   u16 = 0x0001
    pub eval ATTR_TTY:         u16 = 0x0004
    pub eval ATTR_COLOR:       u16 = 0x0008
    pub eval ATTR_GRAPHICS:    u16 = 0x0010
    pub eval ATTR_NOT_VGA:     u16 = 0x0020
    pub eval ATTR_NO_WINDOWED: u16 = 0x0040
    pub eval ATTR_LINEAR:      u16 = 0x0080

    /// Values of ModeInfoBlock::memory_model.
    pub eval MODEL_TEXT:           u8 = 0x00
    pub eval MODEL_CGA:            u8 = 0x01
    pub eval MODEL_HERCULES:       u8 = 0x02
    pub eval MODEL_PLANAR:         u8 = 0x03
    pub eval MODEL_PACKED_PIXEL:   u8 = 0x04
    pub eval MODEL_NON_CHAIN4_256: u8 = 0x05
    pub eval MODEL_DIRECT_COLOR:   u8 = 0x06
    pub eval MODEL_YUV:            u8 = 0x07

    /// Bits of VbeInfoBlock::capabilities.
    pub eval CAP_DAC_8BIT:     u32 = 0x01
    pub eval CAP_NOT_VGA:      u32 = 0x02
    pub eval CAP_RAMDAC_BLANK: u32 = 0x04

    eval if defined!(__i386__) {
        /// Fills `info` (function 00h). Write "VBE2" into its signature first
        /// for the VBE 2.0 fields. Returns AX: STATUS_OK on success.
        pub inline fn get_info(info: unsafe *VbeInfoBlock) unsafe -> u16 {
            var r = c::os::bios_call(0x4F00)
            if !c::os::bios_buffer(&r, &r.edi, info as unsafe *void, 512) {
                return STATUS_FAILED
            }

            c::os::int10(&r)
            return r.eax as u16
        }

        /// Fills `info` for `mode` (function 01h). Returns AX.
        pub inline fn get_mode_info(mode: u16, info: unsafe *ModeInfoBlock) unsafe -> u16 {
            var r = c::os::bios_call(0x4F01)
            r.ecx = mode
            if !c::os::bios_buffer(&r, &r.edi, info as unsafe *void, 256) {
                return STATUS_FAILED
            }

            c::os::int10(&r)
            return r.eax as u16
        }

        /// Sets `mode`, with MODE_LINEAR and MODE_NO_CLEAR or'ed in as wanted
        /// (function 02h). Returns AX.
        pub inline fn set_mode(mode: u16) unsafe -> u16 {
            var r = c::os::bios_call(0x4F02)
            r.ebx = mode
            c::os::int10(&r)
            return r.eax as u16
        }

        /// The current mode, or MODE_LIST_END when the call fails (function 03h).
        pub inline fn get_mode() unsafe -> u16 {
            var r = c::os::bios_call(0x4F03)
            c::os::int10(&r)
            if r.eax as u16 != STATUS_OK {
                return MODE_LIST_END
            }

            return r.ebx as u16
        }
    } else {
        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn get_info(info: unsafe *VbeInfoBlock) unsafe -> u16

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn get_mode_info(mode: u16, info: unsafe *ModeInfoBlock) unsafe -> u16

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn set_mode(mode: u16) unsafe -> u16

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn get_mode() unsafe -> u16
    }
}
