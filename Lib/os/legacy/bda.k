/// --- The Kairo Project ---------------------- Lib/os/legacy/bda.k --- ///
///
///   os::legacy::bda: the BIOS data area, the 137 bytes at physical 0x400
///   where the BIOS keeps what it found and its own state. Readable from
///   any mode that maps low memory.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if (defined!(__i386__) || defined!(__x86_64__)) && !defined!(__unix__) && !defined!(_WIN32) && !defined!(__APPLE__) && !defined!(__UEFI__) {
    ffi "c++" import "../include/legacy.hh" as c

    /// The area's layout.
    pub type Bda = c::os::bios_data_area

    /// Where the area is: segment 0x40, linear 0x400.
    pub eval ADDRESS: usize = 0x400
    pub eval SEGMENT: u16   = 0x40

    /// Bits of Bda::equipment.
    pub eval EQUIP_FLOPPY:              u16 = 0x0001
    pub eval EQUIP_FPU:                 u16 = 0x0002
    pub eval EQUIP_MOUSE:               u16 = 0x0004
    pub eval EQUIP_VIDEO_MASK:          u16 = 0x0030
    pub eval EQUIP_FLOPPY_COUNT_MASK:   u16 = 0x00C0
    pub eval EQUIP_SERIAL_COUNT_MASK:   u16 = 0x0E00
    pub eval EQUIP_PARALLEL_COUNT_MASK: u16 = 0xC000

    /// Bda::reset_flag value that makes the next reset a warm boot.
    pub eval RESET_WARM: u16 = 0x1234

    /// The area itself.
    pub inline fn get() unsafe -> unsafe *Bda {
        return ADDRESS as unsafe *Bda
    }
}
