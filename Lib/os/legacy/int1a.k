/// --- The Kairo Project -------------------- Lib/os/legacy/int1a.k --- ///
///
///   os::legacy::int1a: BIOS time services and the PCI BIOS (int 1Ah).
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

    /// Function numbers (AH) of the time services.
    pub eval GET_TICKS:    u8 = 0x00
    pub eval SET_TICKS:    u8 = 0x01
    pub eval GET_RTC_TIME: u8 = 0x02
    pub eval SET_RTC_TIME: u8 = 0x03
    pub eval GET_RTC_DATE: u8 = 0x04
    pub eval SET_RTC_DATE: u8 = 0x05

    /// Timer ticks in a day; the tick rate is 1193182 / 65536 Hz.
    pub eval TICKS_PER_DAY: u32 = 0x1800B0

    /// PCI BIOS function numbers (AX).
    pub eval PCI_INSTALLATION_CHECK: u16 = 0xB101
    pub eval PCI_FIND_DEVICE:        u16 = 0xB102
    pub eval PCI_FIND_CLASS:         u16 = 0xB103
    pub eval PCI_READ_CONFIG_BYTE:   u16 = 0xB108
    pub eval PCI_READ_CONFIG_WORD:   u16 = 0xB109
    pub eval PCI_READ_CONFIG_DWORD:  u16 = 0xB10A
    pub eval PCI_WRITE_CONFIG_BYTE:  u16 = 0xB10B
    pub eval PCI_WRITE_CONFIG_WORD:  u16 = 0xB10C
    pub eval PCI_WRITE_CONFIG_DWORD: u16 = 0xB10D

    /// "PCI ": EDX after the installation check.
    pub eval PCI_SIGNATURE: u32 = 0x20494350

    /// PCI BIOS status (AH after a call).
    pub eval PCI_SUCCESSFUL:          u8 = 0x00
    pub eval PCI_FUNC_NOT_SUPPORTED:  u8 = 0x81
    pub eval PCI_BAD_VENDOR_ID:       u8 = 0x83
    pub eval PCI_DEVICE_NOT_FOUND:    u8 = 0x86
    pub eval PCI_BAD_REGISTER_NUMBER: u8 = 0x87

    eval if defined!(__i386__) {
        /// Timer ticks since midnight (AH=00h). Reading clears the BIOS's
        /// midnight flag.
        pub inline fn ticks() unsafe -> u32 {
            var r = c::os::bios_call(0x0000)
            c::os::int1a(&r)
            return (r.ecx & 0xFFFF) << 16 | (r.edx & 0xFFFF)
        }

        /// The clock's time in BCD: hours, minutes, seconds from the high
        /// byte down, the low byte 0 (AH=02h). 0xFFFFFFFF when the clock
        /// is updating or absent.
        pub inline fn rtc_time() unsafe -> u32 {
            var r = c::os::bios_call(0x0200)
            c::os::int1a(&r)
            if r.carry != 0 {
                return 0xFFFFFFFF
            }

            return (r.ecx & 0xFFFF) << 16 | (r.edx & 0xFF00)
        }

        /// The clock's date in BCD: century, year, month, day from the high
        /// byte down (AH=04h). 0xFFFFFFFF on failure.
        pub inline fn rtc_date() unsafe -> u32 {
            var r = c::os::bios_call(0x0400)
            c::os::int1a(&r)
            if r.carry != 0 {
                return 0xFFFFFFFF
            }

            return (r.ecx & 0xFFFF) << 16 | (r.edx & 0xFFFF)
        }

        /// The last PCI bus number, or -1 when there is no PCI BIOS
        /// (AX=B101h).
        pub inline fn pci_last_bus() unsafe -> i32 {
            var r = c::os::bios_call(0xB101)
            r.edi = 0
            c::os::int1a(&r)
            if r.carry != 0 || (r.eax & 0xFF00) != 0 || r.edx != PCI_SIGNATURE {
                return -1
            }

            return (r.ecx & 0xFF) as i32
        }

        /// A configuration dword of bus/device/function at `offset`
        /// (AX=B10Ah). `devfn` is device << 3 | function. 0xFFFFFFFF on
        /// failure, which is also what an absent device reads as.
        pub inline fn pci_read_config(bus: u8, devfn: u8, offset: u16) unsafe -> u32 {
            var r = c::os::bios_call(0xB10A)
            r.ebx = (bus as u32) << 8 | devfn as u32
            r.edi = offset
            c::os::int1a(&r)
            if r.carry != 0 {
                return 0xFFFFFFFF
            }

            return r.ecx
        }
    } else {
        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn ticks() unsafe -> u32

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn rtc_time() unsafe -> u32

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn rtc_date() unsafe -> u32

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn pci_last_bus() unsafe -> i32

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn pci_read_config(bus: u8, devfn: u8, offset: u16) unsafe -> u32
    }
}
