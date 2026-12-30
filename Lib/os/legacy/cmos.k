/// --- The Kairo Project --------------------- Lib/os/legacy/cmos.k --- ///
///
///   os::legacy::cmos: the PC's CMOS RAM and its real-time clock (MC146818
///   and compatibles), through the index port 0x70 and the data port 0x71.
///   The register numbers are those of the OSDev wiki's "CMOS" page. Port
///   I/O works in real, protected and long mode, so this clock is the one
///   both a 16-bit BIOS program and a protected-mode one can read.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if (defined!(__i386__) || defined!(__x86_64__)) && !defined!(__unix__) && !defined!(_WIN32) && !defined!(__APPLE__) && !defined!(__UEFI__) {
    ffi "c++" import "../include/legacy.hh" as c

    pub eval INDEX_PORT: u16 = 0x70
    pub eval DATA_PORT:  u16 = 0x71
    /// Bit 7 of the index port masks NMI; it is kept set while a register is
    /// selected, so an NMI cannot land between the two port accesses.
    pub eval NMI_DISABLE: u8 = 0x80

    /// The clock's registers.
    pub eval REG_SECONDS: u8 = 0x00
    pub eval REG_MINUTES: u8 = 0x02
    pub eval REG_HOURS:   u8 = 0x04
    pub eval REG_WEEKDAY: u8 = 0x06
    pub eval REG_DAY:     u8 = 0x07
    pub eval REG_MONTH:   u8 = 0x08
    pub eval REG_YEAR:    u8 = 0x09
    /// Where most BIOSes keep the century (the one ACPI's FADT names on
    /// QEMU and most boards); a board without one reads anything there.
    pub eval REG_CENTURY:  u8 = 0x32
    pub eval REG_STATUS_A: u8 = 0x0A
    pub eval REG_STATUS_B: u8 = 0x0B
    pub eval REG_STATUS_D: u8 = 0x0D

    /// Status A bit 7: an update is under way and the time registers may be
    /// half-written.
    pub eval STATUS_A_UPDATING: u8 = 0x80
    /// Status B bit 1: the hour is 24-hour; else bit 7 of the hour is PM.
    pub eval STATUS_B_24HOUR: u8 = 0x02
    /// Status B bit 2: the values are binary; else BCD.
    pub eval STATUS_B_BINARY: u8 = 0x04
    /// Bit 7 of the hour in 12-hour form
    pub eval HOUR_PM: u8 = 0x80
    /// Status D bit 7 (VRT, "valid RAM and time", MC146818A data sheet): 0
    /// when the battery ran down, and the time and the RAM are not kept
    pub eval STATUS_D_VALID: u8 = 0x80

    // taken for each access: the two ports are one pair for every core
    priv static port_word: u32 = 0

    /// CMOS register `reg`. Any thread may call it: nothing selects
    /// another register between the two port accesses. In 32-bit and 16-bit
    /// code it is not for an interrupt handler: it waits for the BIOS
    pub fn read(reg: u8) -> u8 {
        return unsafe c::os::cmos_access(unsafe &port_word, reg, &null)
    }

    /// Writes `value` to CMOS register `reg`, from any thread
    pub fn write(reg: u8, value: u8) {
        var v = value
        unsafe c::os::cmos_access(unsafe &port_word, reg, unsafe &v)
    }
}
