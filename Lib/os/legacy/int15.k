/// --- The Kairo Project -------------------- Lib/os/legacy/int15.k --- ///
///
///   os::legacy::int15: BIOS system services (int 15h): the E820 address
///   map, the older memory-size calls, the A20 gate, APM power off.
///   The calls exist for 32-bit x86: in 16-bit real-mode code
///   (--target=i686-unknown-none-code16), and in 32-bit protected mode
///   (i686-unknown-none-elf) through a real-mode thunk when a BIOS is there
///   (bda::present). 64-bit code cannot call the BIOS: the calls are
///   compile errors there.
///   An E820 entry is named by its address; in 16-bit code it lies in the
///   first MiB, and e820 returns 0 for one past it and never reaches the
///   BIOS; 32-bit code moves one past it through low memory. Each returns
///   what the BIOS returns.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if (defined!(__i386__) || defined!(__x86_64__)) && !defined!(__unix__) && !defined!(_WIN32) && !defined!(__APPLE__) && !defined!(__UEFI__) {
    ffi "c++" import "../include/legacy.hh" as c

    /// One range of the E820 address map: 24 bytes.
    pub type E820Entry = c::os::e820_entry

    /// Function numbers (AX).
    pub eval A20_DISABLE:            u16 = 0x2400
    pub eval A20_ENABLE:             u16 = 0x2401
    pub eval A20_STATUS:             u16 = 0x2402
    pub eval A20_SUPPORT:            u16 = 0x2403
    pub eval APM_INSTALLATION_CHECK: u16 = 0x5300
    pub eval APM_CONNECT_REAL_MODE:  u16 = 0x5301
    pub eval APM_DISCONNECT:         u16 = 0x5304
    pub eval APM_SET_POWER_STATE:    u16 = 0x5307
    pub eval APM_DRIVER_VERSION:     u16 = 0x530E
    pub eval EXT_MEMORY_SIZE:        u16 = 0x8800
    pub eval MEMORY_SIZE_E801:       u16 = 0xE801
    pub eval MEMORY_MAP_E820:        u16 = 0xE820

    /// "SMAP": EDX going into E820, EAX coming back.
    pub eval E820_SMAP: u32 = 0x534D4150

    /// Values of E820Entry::kind (the ACPI address range types).
    pub eval E820_USABLE:           u32 = 1
    pub eval E820_RESERVED:         u32 = 2
    pub eval E820_ACPI_RECLAIMABLE: u32 = 3
    pub eval E820_ACPI_NVS:         u32 = 4
    pub eval E820_UNUSABLE:         u32 = 5
    pub eval E820_DISABLED:         u32 = 6
    pub eval E820_PERSISTENT:       u32 = 7

    /// Bits of E820Entry::attributes, when the call returned 24 bytes. An
    /// entry with ENABLED clear is ignored.
    pub eval E820_ATTR_ENABLED:      u32 = 0x1
    pub eval E820_ATTR_NON_VOLATILE: u32 = 0x2

    /// APM: the device and the state SET_POWER_STATE takes to power off.
    pub eval APM_ALL_DEVICES:   u16 = 0x0001
    pub eval APM_STATE_STANDBY: u16 = 0x0001
    pub eval APM_STATE_SUSPEND: u16 = 0x0002
    pub eval APM_STATE_OFF:     u16 = 0x0003

    eval if defined!(__i386__) {
        /// One step of the address map (AX=E820h). `next` is 0 for the first
        /// call and is updated; the walk ends when the call returns 0 (no
        /// entry was written) or leaves `next` 0 (this entry was the last).
        /// Returns the number of bytes written into `entry`: 20 or 24.
        pub inline fn e820(entry: unsafe *E820Entry, next: unsafe *u32) unsafe -> u32 {
            return c::os::e820_next(entry, next)
        }

        /// Contiguous memory above 1 MiB in KiB, at most 64 MiB's worth
        /// (AH=88h). 0 on failure.
        pub inline fn ext_memory_kb() unsafe -> u16 {
            var r = c::os::bios_call(0x8800)
            c::os::int15(&r)
            if r.carry != 0 {
                return 0
            }

            return r.eax as u16
        }

        /// Memory above 1 MiB (AX=E801h): KiB between 1 and 16 MiB in the low
        /// word, 64 KiB blocks above 16 MiB in the high. 0 on failure.
        pub inline fn memory_e801() unsafe -> u32 {
            var r = c::os::bios_call(0xE801)
            c::os::int15(&r)
            if r.carry != 0 {
                return 0
            }

            // some BIOSes answer in CX/DX and leave AX/BX zero
            if (r.eax & 0xFFFF) == 0 {
                return (r.edx & 0xFFFF) << 16 | (r.ecx & 0xFFFF)
            }

            return (r.ebx & 0xFFFF) << 16 | (r.eax & 0xFFFF)
        }

        /// Opens the A20 gate (AX=2401h). False when the BIOS has no such call.
        pub inline fn a20_enable() unsafe -> bool {
            var r = c::os::bios_call(0x2401)
            c::os::int15(&r)
            return r.carry == 0
        }

        /// Closes the A20 gate (AX=2400h).
        pub inline fn a20_disable() unsafe -> bool {
            var r = c::os::bios_call(0x2400)
            c::os::int15(&r)
            return r.carry == 0
        }

        /// 1 when the gate is open, 0 when closed, -1 when the BIOS has no
        /// such call (AX=2402h).
        pub inline fn a20_status() unsafe -> i32 {
            var r = c::os::bios_call(0x2402)
            c::os::int15(&r)
            if r.carry != 0 {
                return -1
            }

            return (r.eax & 1) as i32
        }

        /// Powers the machine off through APM: connects the real-mode
        /// interface, declares APM 1.2, and sets every device to off.
        /// Returns only when the BIOS refuses.
        pub inline fn apm_power_off() unsafe {
            var r = c::os::bios_call(0x5301)
            c::os::int15(&r)
            r     = c::os::bios_call(0x530E)
            r.ecx = 0x0102
            c::os::int15(&r)
            r     = c::os::bios_call(0x5307)
            r.ebx = APM_ALL_DEVICES
            r.ecx = APM_STATE_OFF
            c::os::int15(&r)
        }
    } else {
        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn e820(entry: unsafe *E820Entry, next: unsafe *u32) unsafe -> u32

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn ext_memory_kb() unsafe -> u16

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn memory_e801() unsafe -> u32

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn a20_enable() unsafe -> bool

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn a20_disable() unsafe -> bool

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn a20_status() unsafe -> i32

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn apm_power_off() unsafe
    }
}
