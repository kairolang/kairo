/// --- The Kairo Project -------------------- Lib/os/legacy/int13.k --- ///
///
///   os::legacy::int13: BIOS disk services (int 13h): CHS and LBA reads and writes,
///   drive parameters, the status codes.
///   The calls exist for 32-bit x86: in 16-bit real-mode code
///   (--target=i686-unknown-none-code16) with DS 0, which the start code of
///   a boot-sector or flat image sets, and in 32-bit protected mode
///   (i686-unknown-none-elf) through a real-mode thunk, when the BIOS is
///   there (bda::present). In 16-bit code a sector buffer is named by its
///   address and lies anywhere in the first MiB, with no more than 64 KiB
///   less its address's low four bits (one segment); a call given one past
///   that returns STATUS_INVALID_COMMAND and never reaches the BIOS. A
///   packet or parameter block lies below 64 KiB (a static or a local; a
///   flat image's heap may not). In 32-bit code a buffer or a packet out of
///   those reaches moves through low memory, up to LOW_BUFFER bytes. 64-bit
///   code cannot call the BIOS: the calls are compile errors there. Each
///   returns what the BIOS returns. A read returns the status byte (AH): 0
///   is success.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if (defined!(__i386__) || defined!(__x86_64__)) && !defined!(__unix__) && !defined!(_WIN32) && !defined!(__APPLE__) && !defined!(__UEFI__) {
    ffi "c++" import "../include/legacy.hh" as c

    /// The packet EXT_READ, EXT_WRITE, EXT_VERIFY and EXT_SEEK take: 16 bytes.
    pub type DiskAddressPacket = c::os::disk_address_packet
    /// What EXT_GET_PARAMETERS fills: 26 bytes.
    pub type DriveParameters = c::os::drive_parameters

    /// Function numbers (AH).
    pub eval RESET:              u8 = 0x00
    pub eval GET_STATUS:         u8 = 0x01
    pub eval READ_SECTORS:       u8 = 0x02
    pub eval WRITE_SECTORS:      u8 = 0x03
    pub eval VERIFY_SECTORS:     u8 = 0x04
    pub eval GET_PARAMETERS:     u8 = 0x08
    pub eval GET_DISK_TYPE:      u8 = 0x15
    pub eval EXT_CHECK:          u8 = 0x41
    pub eval EXT_READ:           u8 = 0x42
    pub eval EXT_WRITE:          u8 = 0x43
    pub eval EXT_VERIFY:         u8 = 0x44
    pub eval EXT_SEEK:           u8 = 0x47
    pub eval EXT_GET_PARAMETERS: u8 = 0x48

    /// Drive numbers (DL): floppies count from 0x00, hard disks from 0x80.
    pub eval DRIVE_FLOPPY_A:    u8 = 0x00
    pub eval DRIVE_HARD_DISK_0: u8 = 0x80

    /// Status bytes (AH after a call, with the carry flag set on an error).
    pub eval STATUS_OK:                     u8 = 0x00
    pub eval STATUS_INVALID_COMMAND:        u8 = 0x01
    pub eval STATUS_ADDRESS_MARK_NOT_FOUND: u8 = 0x02
    pub eval STATUS_WRITE_PROTECTED:        u8 = 0x03
    pub eval STATUS_SECTOR_NOT_FOUND:       u8 = 0x04
    pub eval STATUS_RESET_FAILED:           u8 = 0x05
    pub eval STATUS_DISK_CHANGED:           u8 = 0x06
    pub eval STATUS_DMA_OVERRUN:            u8 = 0x08
    pub eval STATUS_DMA_BOUNDARY:           u8 = 0x09
    pub eval STATUS_CRC_ERROR:              u8 = 0x10
    pub eval STATUS_CONTROLLER_FAILED:      u8 = 0x20
    pub eval STATUS_SEEK_FAILED:            u8 = 0x40
    pub eval STATUS_TIMEOUT:                u8 = 0x80
    pub eval STATUS_NOT_READY:              u8 = 0xAA

    /// EXT_CHECK: BX going in, BX coming back, and the interface bits in CX.
    pub eval EXT_MAGIC_IN:          u16 = 0x55AA
    pub eval EXT_MAGIC_OUT:         u16 = 0xAA55
    pub eval EXT_FIXED_DISK_ACCESS: u16 = 0x0001
    pub eval EXT_REMOVABLE:         u16 = 0x0002
    pub eval EXT_EDD:               u16 = 0x0004

    /// Bytes in the sector every BIOS disk call counts in, unless
    /// DriveParameters::bytes_per_sector says otherwise.
    pub eval SECTOR_SIZE: usize = 512

    /// The drive the machine booted from, a drive number as above: DL at
    /// the entry of 16-bit code, or a Multiboot loader's boot device, kept by
    /// the start code. 0xFF when nothing said.
    pub inline fn boot_drive() unsafe -> u8 {
        return c::os::boot_drive()
    }

    /// The partition on `boot_drive` the machine booted from, numbered from 0
    /// (the primary entries, then the logical ones from 4), as a Multiboot
    /// loader gives it. 0xFF when nothing said: 16-bit code learns the drive
    /// alone.
    pub inline fn boot_partition() unsafe -> u8 {
        return c::os::boot_partition()
    }

    eval if defined!(__kairo_env_code16__) {
        /// Jumps to code loaded at `address` (below 64 KiB), at 0:address
        /// with `drive` in DL as the BIOS leaves it for a boot sector: the
        /// hand-over to a next stage.
        pub inline fn chain(address: usize, drive: u8) unsafe -> ! {
            c::os::bios_chain(address as u32, drive)
        }
    } else if defined!(__i386__) {
        @unavailable("chain leaves for real-mode code for good, which only 16-bit code does: --target=i686-unknown-none-code16")
        pub fn chain(address: usize, drive: u8) unsafe -> !

        /// Bytes a buffer may have that 32-bit code's calls move through low
        /// memory: 48 sectors.
        pub eval LOW_BUFFER: usize = 0x6000
    }

    eval if defined!(__i386__) {
        /// Whether `size` bytes at `buf` make a buffer the calls here take:
        /// it ends in the first MiB, within one segment, or in 32-bit code
        /// it fits the low memory it moves through (LOW_BUFFER).
        pub inline fn reachable(buf: unsafe *const void, size: usize) unsafe -> bool {
            eval if defined!(__kairo_env_code16__) {
                return size <= 0x100000 && c::os::bios_far(buf, size as u32) != 0
            } else {
                return buf != &null
                    && (size <= LOW_BUFFER
                        || size <= 0x100000 && c::os::bios_far(buf, size as u32) != 0)
            }
        }

        /// Resets the drive's controller (AH=00h). Returns the status.
        pub inline fn reset(drive: u8) unsafe -> u8 {
            var r = c::os::bios_call(0x0000)
            r.edx = drive
            c::os::int13(&r)
            return (r.eax >> 8) as u8
        }

        /// Reads `count` sectors at cylinder/head/sector into `buf` (AH=02h).
        /// `sector` counts from 1 and is at most 63; `cylinder` at most 1023.
        @always_inline
        pub inline fn read_chs(drive:    u8,
                               cylinder: u16,
                               head:     u8,
                               sector:   u8,
                               count:    u8,
                               buf:      unsafe *void) unsafe -> u8 {
            var r = c::os::bios_call(0x0200 | count as u32)
            if !c::os::bios_buffer(
                &r,
                &r.ebx,
                buf,
                count as u32 * SECTOR_SIZE as u32,
            ) {
                return STATUS_INVALID_COMMAND
            }

            r.ecx = ((cylinder as u32 & 0xFF) << 8) | ((cylinder as u32 >> 2) & 0xC0) | (sector as u32 & 0x3F)
            r.edx = (head as u32) << 8 | drive as u32
            c::os::int13(&r)
            return (r.eax >> 8) as u8
        }

        /// Whether the drive has the extended (LBA) calls (AH=41h).
        pub inline fn has_extensions(drive: u8) unsafe -> bool {
            var r = c::os::bios_call(0x4100)
            r.ebx = EXT_MAGIC_IN
            r.edx = drive
            c::os::int13(&r)
            return r.carry == 0
                && r.ebx as u16 == EXT_MAGIC_OUT
                && (r.ecx & EXT_FIXED_DISK_ACCESS as u32) != 0
        }

        /// Fills a packet for `count` sectors at `lba` into `buf`. A buffer
        /// past the first MiB (see the top) gives a packet of size 0, which
        /// read_ext and write_ext refuse.
        @always_inline
        pub inline fn packet(lba: u64, count: u16, buf: unsafe *void) unsafe -> DiskAddressPacket {
            var p: DiskAddressPacket
            eval if defined!(__kairo_env_code16__) {
                const at = c::os::bios_far(
                    buf,
                    count as u32 * SECTOR_SIZE as u32,
                )

                p.size           = if at == 0 => 0 else => 16
                p.reserved       = 0
                p.count          = count
                p.buffer_offset  = at as u16
                p.buffer_segment = (at >> 16) as u16
                p.lba            = lba
            } else {
                // the buffer's linear address, made a far pointer by the call
                c::os::bios_dap_buffer(
                    unsafe &p,
                    buf,
                    count as u32 * SECTOR_SIZE as u32,
                )

                p.count = count
                p.lba   = lba
            }

            return p
        }

        // whether a packet the extended calls take in DS:SI is one they can:
        // packet() wrote it and it lies below 64 KiB (DS is 0); 32-bit code
        // moves it through low memory
        @always_inline
        priv inline fn usable(dap: unsafe *DiskAddressPacket) unsafe -> bool {
            eval if defined!(__kairo_env_code16__) {
                return dap as usize <= 0x10000 - 16 && dap->size == 16
            } else {
                return dap != &null && dap->size == 16
            }
        }

        eval if !defined!(__kairo_env_code16__) {
            // One extended call (AH=42h, 43h) from 32-bit code: on a copy of
            // `dap` whose buffer and place bios_dap fix, the sectors done copied
            // back. (16-bit code passes the packet itself.)
            @always_inline
            priv inline fn ext_call(ax:    u32,
                                    drive: u8,
                                    dap:   unsafe *DiskAddressPacket) unsafe -> u8 {
                if !usable(dap) {
                    return STATUS_INVALID_COMMAND
                }

                var r = c::os::bios_call(ax)
                r.edx = drive
                var q = *dap
                if !c::os::bios_dap(&r, unsafe &q) {
                    return STATUS_INVALID_COMMAND
                }

                c::os::int13(&r)
                dap->count = q.count
                return (r.eax >> 8) as u8
            }
        }

        /// Reads what `dap` describes (AH=42h). The BIOS writes the number of
        /// sectors it transferred back into the packet. STATUS_INVALID_COMMAND
        /// for a packet of size 0 or one past 64 KiB.
        @always_inline
        pub inline fn read_ext(drive: u8, dap: unsafe *DiskAddressPacket) unsafe -> u8 {
            eval if defined!(__kairo_env_code16__) {
                if !usable(dap) {
                    return STATUS_INVALID_COMMAND
                }

                var r = c::os::bios_call(0x4200)
                r.edx = drive
                r.esi = dap as usize as u32
                c::os::int13(&r)
                return (r.eax >> 8) as u8
            } else {
                return ext_call(0x4200, drive, dap)
            }
        }

        /// Writes what `dap` describes (AH=43h, AL=0: no verify). The BIOS
        /// writes the number of sectors it transferred back into the packet.
        /// Refuses what read_ext refuses.
        @always_inline
        pub inline fn write_ext(drive: u8, dap: unsafe *DiskAddressPacket) unsafe -> u8 {
            eval if defined!(__kairo_env_code16__) {
                if !usable(dap) {
                    return STATUS_INVALID_COMMAND
                }

                var r = c::os::bios_call(0x4300)
                r.edx = drive
                r.esi = dap as usize as u32
                c::os::int13(&r)
                return (r.eax >> 8) as u8
            } else {
                return ext_call(0x4300, drive, dap)
            }
        }

        /// Writes `count` sectors from `buf` at cylinder/head/sector
        /// (AH=03h), with read_chs's limits.
        @always_inline
        pub inline fn write_chs(drive:    u8,
                                cylinder: u16,
                                head:     u8,
                                sector:   u8,
                                count:    u8,
                                buf:      unsafe *void) unsafe -> u8 {
            var r = c::os::bios_call(0x0300 | count as u32)
            if !c::os::bios_buffer(
                &r,
                &r.ebx,
                buf,
                count as u32 * SECTOR_SIZE as u32,
            ) {
                return STATUS_INVALID_COMMAND
            }

            r.ecx = ((cylinder as u32 & 0xFF) << 8) | ((cylinder as u32 >> 2) & 0xC0) | (sector as u32 & 0x3F)
            r.edx = (head as u32) << 8 | drive as u32
            c::os::int13(&r)
            return (r.eax >> 8) as u8
        }

        /// The drive's CHS geometry (AH=08h), packed as the BIOS returns it:
        /// CX in the low word (cylinder and sector limits), DX in the high
        /// (DH the last head, DL the number of drives). 0 on failure.
        pub inline fn parameters(drive: u8) unsafe -> u32 {
            var r = c::os::bios_call(0x0800)
            r.edx = drive
            c::os::int13(&r)
            if r.carry != 0 {
                return 0
            }

            return (r.edx & 0xFFFF) << 16 | (r.ecx & 0xFFFF)
        }

        /// Fills `out` (AH=48h). Sets its size field first. Returns the
        /// status, STATUS_INVALID_COMMAND for an `out` past 64 KiB.
        pub inline fn ext_parameters(drive: u8, out: unsafe *DriveParameters) unsafe -> u8 {
            eval if defined!(__kairo_env_code16__) {
                if out as usize > 0x10000 - 26 {
                    return STATUS_INVALID_COMMAND
                }

                out->size = 26
                var r = c::os::bios_call(0x4800)
                r.edx = drive
                r.esi = out as usize as u32
                c::os::int13(&r)
                return (r.eax >> 8) as u8
            } else {
                out->size = 26
                var r = c::os::bios_call(0x4800)
                r.edx = drive
                if !c::os::bios_packet(&r, &r.esi, out, 26) {
                    return STATUS_INVALID_COMMAND
                }

                c::os::int13(&r)
                return (r.eax >> 8) as u8
            }
        }
    } else {
        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn chain(address: usize, drive: u8) unsafe -> !

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn reachable(buf: unsafe *const void, size: usize) unsafe -> bool

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn reset(drive: u8) unsafe -> u8

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn read_chs(drive:    u8,
                        cylinder: u16,
                        head:     u8,
                        sector:   u8,
                        count:    u8,
                        buf:      unsafe *void) unsafe -> u8

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn has_extensions(drive: u8) unsafe -> bool

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn packet(lba: u64, count: u16, buf: unsafe *void) unsafe -> DiskAddressPacket

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn read_ext(drive: u8, dap: unsafe *DiskAddressPacket) unsafe -> u8

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn write_ext(drive: u8, dap: unsafe *DiskAddressPacket) unsafe -> u8

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn write_chs(drive:    u8,
                         cylinder: u16,
                         head:     u8,
                         sector:   u8,
                         count:    u8,
                         buf:      unsafe *void) unsafe -> u8

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn parameters(drive: u8) unsafe -> u32

        @unavailable("the BIOS is called in real mode, which 64-bit code cannot return from: BIOS calls exist in 16-bit code (i686-unknown-none-code16) and in 32-bit code (i686-unknown-none-elf)")
        pub fn ext_parameters(drive: u8, out: unsafe *DriveParameters) unsafe -> u8
    }
}
