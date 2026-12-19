/// --- The Kairo Project --------------------- Lib/sys/standin/disk.k --- ///
///
///   The disks of a legacy BIOS machine, for the FAT driver (fat.k): whole
///   512-byte sectors by LBA, the partition tables, and the volume sys
///   treats as the root.
///
///   The BIOS (int 13h) takes the disks where it can be called: in 16-bit
///   code always, in 32-bit code when a BIOS booted the machine (os::legacy's
///   real-mode thunk, bda::present). It reaches every disk the BIOS does
///   (IDE, AHCI, USB, ...): the extended calls (AH=42h/43h) when AH=41h says
///   the drive has them, else CHS (AH=02h/03h) with the geometry of AH=08h.
///   64-bit code, and 32-bit code a loader entered with no BIOS behind it,
///   drive the ATA controller in PIO mode, polling, on the two legacy
///   channels, which reach IDE disks alone. After the OSDev wiki's "ATA PIO Mode", "Partition Table" and
///   "GUID Partition Table" pages; the boot sector test is FatFs's check_fs
///   (ChaN, BSD-1-Clause).
///
///   Threads. The ATA controller is one device: a command is a sequence of
///   port writes and reads that another thread's ports would break, so each
///   of disk_at, disk_read, disk_write and disk_flush holds the device lock
///   (sync's lock on dev_word) from its first port access to its last. The
///   lock is the innermost one of the file system (fat.k's volume lock is
///   taken first) and nothing is called while it is held but the ports.
///   The BIOS path holds the same lock around each BIOS transfer: the BIOS
///   is one device too, and the bounce buffer is one buffer.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::cold
import module::error::*
import module::sync

eval if backend!(legacy16) || (backend!(legacy) && defined!(__i386__)) {
    import os::legacy::bda
}

eval if backend!(legacy16, legacy) {
    import os::legacy::int13
}

eval if backend!(legacy) {
    import os::arch::x86 as arch_x86
    import os::legacy::ata
}

// The device lock's word, see the header.
priv static dev_word: u32 = 0

/// Bytes in a sector: the only size the driver takes.
pub eval SECTOR: usize = 512

/// A disk failure's code: the BIOS status or the ATA error register in the
/// low byte, above every code the firmware tiers use.
pub eval DISK_CODE: i32 = 0x40000100

/// A disk: a BIOS drive number where the BIOS takes the disks, else an ATA
/// drive, 0 to 3, in channel order.
pub struct Disk {
    pub var unit: u8 = 0
    /// int 13h: the extended calls; ATA: the 48-bit commands.
    pub var ext: bool = false
    /// The disk's size in sectors, 0 when it did not say.
    pub var sectors: u64 = 0
    // int 13h without the extended calls: heads and sectors a track
    pub var heads: u32 = 0
    pub var spt:   u32 = 0
}

/// `boot_disk` when the boot drive is not known.
pub eval NO_DISK: u32 = 0xFFFFFFFF

// a partition number when the loader named none
priv eval NO_PART: u32 = 0xFFFFFFFF

/// A FAT volume: its disk and its first sector.
pub struct Volume {
    pub var disk: Disk
    pub var base: u64  = 0
}

/// Copies `n` bytes; the two ranges do not overlap.
pub inline fn copy(to: unsafe *u8, from: unsafe *const u8, n: usize) {
    for var i: usize = 0; i < n; ++i {
        unsafe {
            *(to + i) = *(from + i)
        }
    }
}

@cold_path @no_inline
priv fn disk_fail(kind: ErrorKind, low: u8) panic(FsError!) {
    cold::fail_fs_kind(kind, DISK_CODE | low as i32, false)
}

// --- the BIOS: int 13h ----------------------------------------------------

eval if backend!(legacy16) || (backend!(legacy) && defined!(__i386__)) {
    // sectors one extended call may move (the EDD 1.1 limit)
    priv eval MAX_CALL: u32 = 127
    priv eval TRIES:    u32 = 3

    // int 13h reaches the first MiB alone, and a floppy's DMA cannot cross
    // a 64 KiB line: a buffer past either (the heap of a flat image can be)
    // moves through this one, a static, which lies below 64 KiB
    priv eval   BOUNCE: u32        = 8
    priv static bounce: [u8; 4096]

    // the drives to try: the hard disks (the BIOS data area's count), then
    // the floppy drives (the equipment word)
    // one caller, the dispatch below: 16-bit images keep one function
    @always_inline
    priv inline fn bios_count() -> u32 {
        unsafe {
            const unsafe *area    = bda::get()
            const        eq       = area->equipment as u32
            const        floppies = if (eq & 1) != 0 => ((eq >> 6) & 3) + 1 else => 0
            return area->hard_disk_count as u32 + floppies
        }
    }

    // the index in bios_count's order of the drive the BIOS booted, or
    // NO_DISK when the start code did not learn it
    // one caller, the dispatch below: 16-bit images keep one function
    @always_inline
    priv inline fn bios_boot() -> u32 {
        unsafe {
            const        unit     = int13::boot_drive() as u32
            const unsafe *area    = bda::get()
            const        hard     = area->hard_disk_count as u32
            const        eq       = area->equipment as u32
            const        floppies = if (eq & 1) != 0 => ((eq >> 6) & 3) + 1 else => 0
            if unit >= 0x80 && unit - 0x80 < hard {
                return unit - 0x80
            }

            return if unit < floppies => hard + unit else => NO_DISK
        }
    }

    // drive i of bios_count, or null when it does not answer
    // one caller, the dispatch below: 16-bit images keep one function
    @always_inline
    priv inline fn bios_at(i: u32) -> Disk? {
        var d = Disk()
        unsafe {
            const hard = bda::get()->hard_disk_count as u32
            d.unit = if i < hard => (0x80 + i) as u8 else => (i - hard) as u8
            if int13::has_extensions(d.unit) {
                d.ext = true
                var p: int13::DriveParameters
                p.bytes_per_sector = 0
                p.sectors          = 0
                if int13::ext_parameters(d.unit, unsafe &p) == int13::STATUS_OK {
                    if p.bytes_per_sector != 0 && p.bytes_per_sector as usize != SECTOR {
                        return null
                    }

                    d.sectors = p.sectors
                }

                return d
            }

            const g   = int13::parameters(d.unit)
            const spt = g & 0x3F
            if spt == 0 {
                return null
            }

            const cylinders = (((g >> 8) & 0xFF) | ((g & 0xC0) << 2)) + 1
            d.heads   = ((g >> 24) & 0xFF) + 1
            d.spt     = spt
            d.sectors = (cylinders * d.heads * spt) as u64
            return d
        }
    }

    // whether `n` sectors at `buf` must go through `bounce`
    priv inline fn high(buf: unsafe *u8, n: u32) -> bool {
        const size = n as usize * SECTOR
        return !unsafe int13::reachable(buf as unsafe *const void, size)
            || buf as usize >> 16 != (buf as usize + size - 1) >> 16
    }

    // One BIOS call for `n` sectors at `lba`, through `bounce` when the
    // buffer is high (n is then at most BOUNCE); the status, 0 for success.
    priv fn bios_call(@inout d: Disk, lba: u64, n: u32, buf: unsafe *u8, write: bool) -> u8 {
        var held = sync::Hold(&dev_word)
        if !high(buf, n) {
            return bios_io(&d, lba, n, buf, write)
        }

        const unsafe *b = unsafe &bounce[0]
        if write {
            copy(b, buf, n as usize * SECTOR)
        }

        const st = bios_io(&d, lba, n, b, write)
        if !write && st == int13::STATUS_OK {
            copy(buf, b, n as usize * SECTOR)
        }

        return st
    }

    priv fn bios_io(@inout d: Disk, lba: u64, n: u32, buf: unsafe *u8, write: bool) -> u8 {
        unsafe {
            if d.ext {
                var p = int13::packet(lba, n as u16, buf as unsafe *void)
                const st = if write => int13::write_ext(d.unit, unsafe &p)
                           else => int13::read_ext(d.unit, unsafe &p)
                // a BIOS may stop short and still answer success
                if st == int13::STATUS_OK && p.count as u32 != n {
                    return int13::STATUS_SECTOR_NOT_FOUND
                }

                return st
            }

            const at   = lba as u32
            const cyl  = at / (d.heads * d.spt)
            const head = (at / d.spt) % d.heads
            const sec  = at % d.spt + 1
            if cyl > 1023 {
                return int13::STATUS_SECTOR_NOT_FOUND
            }

            if write {
                return int13::write_chs(
                    d.unit,
                    cyl as u16,
                    head as u8,
                    sec as u8,
                    n as u8,
                    buf as unsafe *void,
                )
            }

            return int13::read_chs(
                d.unit,
                cyl as u16,
                head as u8,
                sec as u8,
                n as u8,
                buf as unsafe *void,
            )
        }
    }

    // one caller, the dispatch below: 16-bit images keep one function
    @always_inline
    priv inline fn bios_disk_io(@inout d: Disk, lba: u64, count: u32, buf: unsafe *u8, write: bool) panic(FsError!) {
        var done: u32 = 0
        while done < count {
            const at = lba + done as u64
            var   n  = count - done
            if n > MAX_CALL {
                n = MAX_CALL
            }

            // a CHS call stays on one track: many BIOSes refuse to cross one
            if !d.ext && n > d.spt - (at as u32) % d.spt {
                n = d.spt - (at as u32) % d.spt
            }

            const unsafe *p = unsafe (buf + (done as usize) * SECTOR)
            if n > BOUNCE && high(p, n) {
                n = BOUNCE
            }

            var st = bios_call(&d, at, n, p, write)
            for var tries: u32 = 1; st != int13::STATUS_OK && tries < TRIES; ++tries {
                unsafe int13::reset(d.unit)
                st = bios_call(&d, at, n, p, write)
            }

            if st == int13::STATUS_WRITE_PROTECTED {
                disk_fail(ErrorKind::ReadOnlyFilesystem, st)
            }

            if st != int13::STATUS_OK {
                disk_fail(ErrorKind::Other, st)
            }

            done += n
        }
    }
}

// --- no BIOS to call: ATA PIO ---------------------------------------------

eval if backend!(legacy) {
    // status reads before a drive that never answers is given up on
    priv eval POLL_LIMIT: u32 = 0x1000000
    // sectors one command moves
    priv eval ATA_MAX_CALL: u32 = 128
    priv eval LBA28_END:    u64 = 0x10000000

    // primary master, primary slave, secondary master, secondary slave
    priv fn ata_count() -> u32 {
        return 4
    }

    priv inline fn io_of(unit: u8) -> u16 {
        return if unit < 2 => ata::PRIMARY_IO else => ata::SECONDARY_IO
    }

    priv inline fn ctl_of(unit: u8) -> u16 {
        return if unit < 2 => ata::PRIMARY_CONTROL else => ata::SECONDARY_CONTROL
    }

    // 400 ns: four reads of the alternate status register, the time a
    // drive takes to drive the status after a select or a command
    priv fn settle(unit: u8) {
        const ctl = ctl_of(unit)
        for var i: u32 = 0; i < 4; ++i {
            arch_x86::port_in8(ctl + ata::REG_ALT_STATUS)
        }
    }

    // Waits for BSY to clear, and with `drq` for DRQ too. ERR or DF raise
    // with the error register; a drive that never answers raises TimedOut.
    priv fn ready(unit: u8, drq: bool) panic(FsError!) {
        const io = io_of(unit)
        for var i: u32 = 0; i < POLL_LIMIT; ++i {
            const s = arch_x86::port_in8(io + ata::REG_STATUS)
            if (s & ata::STATUS_BSY) != 0 {
                continue
            }

            if (s & (ata::STATUS_ERR | ata::STATUS_DF)) != 0 {
                disk_fail(
                    ErrorKind::Other,
                    arch_x86::port_in8(io + ata::REG_ERROR),
                )
            }

            if !drq || (s & ata::STATUS_DRQ) != 0 {
                return
            }
        }

        disk_fail(ErrorKind::TimedOut, 0)
    }

    // Selects the drive with LBA addressing; `high` carries LBA bits 24-27
    // of an LBA28 command.
    priv fn select(unit: u8, high: u8) {
        const which = if (unit & 1) != 0 => ata::DRIVE_SLAVE else => ata::DRIVE_MASTER
        arch_x86::port_out8(io_of(unit) + ata::REG_DRIVE, which | high)
        settle(unit)
    }

    // drive i, or null when there is none or it is not an ATA disk (ATAPI,
    // SATA in its own mode) or its sectors are not 512 bytes
    priv fn ata_at(i: u32) -> Disk? {
        var   held = sync::Hold(&dev_word)
        const unit = i as u8
        const io   = io_of(unit)
        if arch_x86::port_in8(io + ata::REG_STATUS) == ata::STATUS_FLOATING {
            return null
        }

        // polled: the drive raises no interrupt
        arch_x86::port_out8(ctl_of(unit) + ata::REG_CONTROL, ata::CONTROL_NIEN)
        arch_x86::port_out8(
            io + ata::REG_DRIVE,
            if (unit & 1) != 0 => ata::SELECT_SLAVE else => ata::SELECT_MASTER,
        )

        settle(unit)
        arch_x86::port_out8(io + ata::REG_COUNT, 0)
        arch_x86::port_out8(io + ata::REG_LBA_LOW, 0)
        arch_x86::port_out8(io + ata::REG_LBA_MID, 0)
        arch_x86::port_out8(io + ata::REG_LBA_HIGH, 0)
        arch_x86::port_out8(io + ata::REG_COMMAND, ata::CMD_IDENTIFY)
        settle(unit)
        if arch_x86::port_in8(io + ata::REG_STATUS) == 0 {
            return null
        }

        var s: u8 = ata::STATUS_BSY
        for var n: u32 = 0; (s & ata::STATUS_BSY) != 0; ++n {
            if n == POLL_LIMIT {
                return null
            }

            s = arch_x86::port_in8(io + ata::REG_STATUS)
        }

        // a packet device or a SATA port answers IDENTIFY with its signature
        if arch_x86::port_in8(io + ata::REG_LBA_MID) != 0
            || arch_x86::port_in8(io + ata::REG_LBA_HIGH) != 0 {
            return null
        }

        for var n: u32 = 0; (s & ata::STATUS_DRQ) == 0; ++n {
            if (s & ata::STATUS_ERR) != 0 || n == POLL_LIMIT {
                return null
            }

            s = arch_x86::port_in8(io + ata::REG_STATUS)
        }

        var w: [u16; 256]
        unsafe arch_x86::port_in16_rep(io + ata::REG_DATA, unsafe &w[0], 256)
        var d = Disk()
        d.unit = unit
        d.ext  = (w[ata::ID_COMMAND_SETS] & ata::ID_LBA48_BIT) != 0
        if d.ext {
            d.sectors = w[100] as u64 | (w[101] as u64) << 16 | (w[102] as u64) << 32 | (w[103] as u64) << 48
        } else {
            d.sectors = w[60] as u64 | (w[61] as u64) << 16
        }

        // word 106 is valid when bit 14 is set and bit 15 clear
        const sz = w[ata::ID_SECTOR_SIZE]
        if (sz & 0xC000) == 0x4000 && (sz & ata::ID_LARGE_SECTORS) != 0 {
            const words = w[117] as u32 | (w[118] as u32) << 16
            if words as usize * 2 != SECTOR {
                return null
            }
        }

        return d
    }

    // the index in ata_count's order of the drive the machine booted, or
    // NO_DISK when the start code did not learn it or it is a floppy. Hard
    // disk 0x80 + k is taken to be the k-th ATA disk that answers, in channel
    // order, the order a BIOS numbers them in unless its boot order moved
    // one: with no BIOS to ask, nothing says which ATA drive a number is
    // (the device path of EDD 3.0, int 13h AH=48h)
    priv fn ata_boot() -> u32 {
        const unit = unsafe int13::boot_drive() as u32
        if unit < 0x80 || unit == 0xFF {
            return NO_DISK
        }

        var k = unit - 0x80
        for var i: u32 = 0; i < ata_count(); ++i {
            if ata_at(i) != null {
                if k == 0 {
                    return i
                }

                --k
            }
        }

        return NO_DISK
    }

    priv fn command(@inout d: Disk, lba: u64, n: u32, cmd28: u8, cmd48: u8) panic(FsError!) {
        const io   = io_of(d.unit)
        const wide = lba + n as u64 > LBA28_END
        if wide && !d.ext {
            disk_fail(ErrorKind::InvalidInput, 0)
        }

        select(d.unit, if wide => 0 as u8 else => ((lba >> 24) & 0x0F) as u8)
        ready(d.unit, false)
        if wide {
            arch_x86::port_out8(io + ata::REG_COUNT, (n >> 8) as u8)
            arch_x86::port_out8(io + ata::REG_LBA_LOW, (lba >> 24) as u8)
            arch_x86::port_out8(io + ata::REG_LBA_MID, (lba >> 32) as u8)
            arch_x86::port_out8(io + ata::REG_LBA_HIGH, (lba >> 40) as u8)
        }

        // a count of 256 is written as 0, which the drive reads as 256
        arch_x86::port_out8(io + ata::REG_COUNT, n as u8)
        arch_x86::port_out8(io + ata::REG_LBA_LOW, lba as u8)
        arch_x86::port_out8(io + ata::REG_LBA_MID, (lba >> 8) as u8)
        arch_x86::port_out8(io + ata::REG_LBA_HIGH, (lba >> 16) as u8)
        arch_x86::port_out8(
            io + ata::REG_COMMAND,
            if wide => cmd48 else => cmd28,
        )

        settle(d.unit)
    }

    priv fn ata_io(@inout d: Disk, lba: u64, count: u32, buf: unsafe *u8, write: bool) panic(FsError!) {
        var   held      = sync::Hold(&dev_word)
        const io        = io_of(d.unit)
        var   done: u32 = 0
        while done < count {
            var n = count - done
            if n > ATA_MAX_CALL {
                n = ATA_MAX_CALL
            }

            if write {
                command(
                    &d,
                    lba + done as u64,
                    n,
                    ata::CMD_WRITE_SECTORS,
                    ata::CMD_WRITE_SECTORS_EXT,
                )
            } else {
                command(
                    &d,
                    lba + done as u64,
                    n,
                    ata::CMD_READ_SECTORS,
                    ata::CMD_READ_SECTORS_EXT,
                )
            }

            for var s: u32 = 0; s < n; ++s {
                ready(d.unit, true)
                const unsafe *p = unsafe ((buf + ((done + s) as usize) * SECTOR) as unsafe *u16)
                if write {
                    unsafe arch_x86::port_out16_rep(io + ata::REG_DATA, p, 256)
                } else {
                    unsafe arch_x86::port_in16_rep(io + ata::REG_DATA, p, 256)
                }

                settle(d.unit)
            }

            // the last sector is on the drive (or in its cache) once BSY clears
            if write {
                ready(d.unit, false)
            }

            done += n
        }
    }

    // empties the drive's write cache to the medium (CACHE FLUSH)
    priv fn ata_flush(@inout d: Disk) panic(FsError!) {
        var held = sync::Hold(&dev_word)
        select(d.unit, 0 as u8)
        ready(d.unit, false)
        arch_x86::port_out8(
            io_of(d.unit) + ata::REG_COMMAND,
            if d.ext => ata::CMD_CACHE_FLUSH_EXT else => ata::CMD_CACHE_FLUSH,
        )

        settle(d.unit)
        ready(d.unit, false)
    }
}

// --- both -----------------------------------------------------------------

/// The drives to try: the BIOS's hard disks (the BIOS data area's count),
/// then its floppy drives (the equipment word); with no BIOS, the four ATA
/// drives: primary master, primary slave, secondary master, secondary slave.
pub fn disk_count() -> u32 {
    eval if backend!(legacy16) {
        return bios_count()
    } else if defined!(__i386__) {
        return if unsafe bda::present() => bios_count() else => ata_count()
    } else {
        return ata_count()
    }
}

/// The index in `disk_count`'s order of the drive the machine booted, or
/// NO_DISK when the start code did not learn it.
pub fn boot_disk() -> u32 {
    eval if backend!(legacy16) {
        return bios_boot()
    } else if defined!(__i386__) {
        return if unsafe bda::present() => bios_boot() else => ata_boot()
    } else {
        return ata_boot()
    }
}

/// Drive `i` of `disk_count`, or null when it does not answer (or, with no
/// BIOS, is not an ATA disk of 512-byte sectors).
pub fn disk_at(i: u32) -> Disk? {
    eval if backend!(legacy16) {
        return bios_at(i)
    } else if defined!(__i386__) {
        return if unsafe bda::present() => bios_at(i) else => ata_at(i)
    } else {
        return ata_at(i)
    }
}

/// Empties the drive's write cache to the medium: the BIOS writes through,
/// an ATA drive gets CACHE FLUSH.
pub fn disk_flush(@inout d: Disk) panic(FsError!) {
    eval if backend!(legacy16) { } else if defined!(__i386__) {
        if !unsafe bda::present() {
            ata_flush(&d)
        }
    } else {
        ata_flush(&d)
    }
}

priv fn disk_io(@inout d: Disk, lba: u64, count: u32, buf: unsafe *u8, write: bool) panic(FsError!) {
    eval if backend!(legacy16) {
        bios_disk_io(&d, lba, count, buf, write)
    } else if defined!(__i386__) {
        if unsafe bda::present() {
            bios_disk_io(&d, lba, count, buf, write)
        } else {
            ata_io(&d, lba, count, buf, write)
        }
    } else {
        ata_io(&d, lba, count, buf, write)
    }
}

/// Reads `count` sectors at `lba` into `buf`.
pub fn disk_read(@inout d: Disk, lba: u64, count: u32, buf: unsafe *u8) panic(FsError!) {
    disk_io(&d, lba, count, buf, false)
}

/// Writes `count` sectors from `buf` at `lba`.
pub fn disk_write(@inout d: Disk, lba: u64, count: u32, buf: unsafe *const u8) panic(FsError!) {
    disk_io(&d, lba, count, unsafe (buf as unsafe *u8), true)
}

/// The little-endian 16- and 32-bit values at `p + at`.
pub inline fn ld16(p: unsafe *const u8, at: usize) -> u32 {
    unsafe {
        return *(p + at) as u32 | (*(p + at + 1) as u32) << 8
    }
}

pub inline fn ld32(p: unsafe *const u8, at: usize) -> u32 {
    return ld16(p, at) | ld16(p, at + 2) << 16
}

pub inline fn ld64(p: unsafe *const u8, at: usize) -> u64 {
    return ld32(p, at) as u64 | (ld32(p, at + 4) as u64) << 32
}

pub inline fn st16(p: unsafe *u8, at: usize, v: u32) {
    unsafe {
        *(p + at)     = v as u8
        *(p + at + 1) = (v >> 8) as u8
    }
}

pub inline fn st32(p: unsafe *u8, at: usize, v: u32) {
    st16(p, at, v)
    st16(p, at + 2, v >> 16)
}

/// Whether the sector at `b` is a FAT boot sector: the signature, a jump,
/// and a BPB with 512-byte sectors and a sane shape (FatFs's check_fs).
pub fn is_fat_boot(b: unsafe *const u8) -> bool {
    if ld16(b, 510) != 0xAA55 {
        return false
    }

    const j = unsafe *b
    if !(j == 0xEB || j == 0xE9 || j == 0xE8) {
        return false
    }

    const spc = unsafe *(b + 13) as u32
    return ld16(b, 11) as usize == SECTOR
        && spc != 0
        && (spc & (spc - 1)) == 0
        && ld16(b, 14) != 0
        && unsafe *(b + 16) != 0
        && (ld16(b, 19) >= 128 || ld32(b, 32) >= 0x10000)
        && (ld16(b, 22) != 0 || ld32(b, 36) != 0)
}

// CRC-32 (IEEE 802.3, reflected), as GPT checksums its header and entries;
// bit by bit, since a table costs a 16-bit image 1 KiB
priv fn crc32(crc: u32, p: unsafe *const u8, n: usize) -> u32 {
    var c = crc
    for var i: usize = 0; i < n; ++i {
        c = c ^ unsafe *(p + i) as u32
        for var k: u32 = 0; k < 8; ++k {
            c = if (c & 1) != 0 => (c >> 1) ^ 0xEDB88320 else => c >> 1
        }
    }

    return c
}

// A FAT volume starting at `base`: the boot one is returned, any other is
// kept in `best` when that is empty. Ranges past the disk's end are skipped.
priv fn candidate(@inout d:    Disk,
                  base:        u64,
                  count:       u64,
                  boot:        bool,
                  buf:         unsafe *u8,
                  @inout best: Volume?) -> Volume? {
    if count == 0 || (d.sectors != 0 && base + count > d.sectors) {
        return null
    }

    try {
        disk_read(&d, base, 1, buf)
    } catch {
        return null
    }

    if !is_fat_boot(buf) {
        return null
    }

    const v = Volume { disk: d, base: base }
    if boot {
        return v
    }

    if best == null {
        best = v
    }

    return null
}

// GPT's header at `lba`, checked with its CRC and its entries' CRC; the
// entries' first sector, count and size, or false.
priv fn gpt_header(@inout d:    Disk,
                   lba:         u64,
                   buf:         unsafe *u8,
                   @inout at:   u64,
                   @inout n:    u32,
                   @inout size: u32) -> bool {
    try {
        disk_read(&d, lba, 1, buf)
    } catch {
        return false
    }

    const hsize = ld32(buf, 12)
    if ld64(buf, 0) != 0x5452415020494645
        || hsize < 92
        || hsize as usize > SECTOR
        || ld64(buf, 24) != lba {
        return false
    }

    const want = ld32(buf, 16)
    st32(buf, 16, 0)
    if (crc32(0xFFFFFFFF, buf, hsize as usize) ^ 0xFFFFFFFF) != want {
        return false
    }

    at   = ld64(buf, 72)
    n    = ld32(buf, 80)
    size = ld32(buf, 84)
    const ecrc = ld32(buf, 88)
    // an entry is 128 << k bytes; sys reads entries of up to a sector
    if !(size == 128 || size == 256 || size == 512) || n > 0x10000 {
        return false
    }

    const total = n as usize * size as usize
    var   crc   = 0xFFFFFFFF as u32
    for var s: usize = 0; s * SECTOR < total; ++s {
        try {
            disk_read(&d, at + s as u64, 1, buf)
        } catch {
            return false
        }

        crc = crc32(
            crc,
            buf,
            if total - s * SECTOR < SECTOR => total - s * SECTOR else => SECTOR,
        )
    }

    return (crc ^ 0xFFFFFFFF) == ecrc
}

// GPT: the primary header, else the backup at the disk's last sector
priv fn scan_gpt(@inout d: Disk, buf: unsafe *u8, part: u32, @inout best: Volume?) -> Volume? {
    var at:   u64 = 0
    var n:    u32 = 0
    var size: u32 = 0
    if !gpt_header(&d, 1, buf, &at, &n, &size) {
        if d.sectors == 0 || !gpt_header(&d, d.sectors - 1, buf, &at, &n, &size) {
            return null
        }
    }

    const per         = (SECTOR / size as usize) as u32
    var   loaded: u64 = 0
    for var i: u32 = 0; i < n; ++i {
        const sect = at + (i / per) as u64
        if loaded != sect {
            try {
                disk_read(&d, sect, 1, buf)
            } catch {
                return null
            }

            loaded = sect
        }

        const unsafe *e = unsafe (buf + ((i % per) * size) as usize)
        if ld64(e, 0) == 0 && ld64(e, 8) == 0 {
            continue
        }

        const first = ld64(e, 32)
        const last  = ld64(e, 40)
        // attribute bit 2: the partition a legacy BIOS boots
        const boot = if part != NO_PART => i == part else => (ld32(e, 48) & 4) != 0
        loaded = 0
        if last >= first {
            const v = candidate(&d, first, last - first + 1, boot, buf, &best)
            if v != null {
                return v
            }
        }
    }

    return null
}

// The logical partitions: each EBR's first entry is one, relative to that
// EBR; its second links the next EBR, relative to the extended partition
priv fn scan_ebr(@inout d:    Disk,
                 start:       u64,
                 buf:         unsafe *u8,
                 part:        u32,
                 @inout best: Volume?) -> Volume? {
    var ebr = start
    // a loop of links ends here; logical partition `hops` is number 4 + hops
    for var hops: u32 = 0; hops < 64; ++hops {
        try {
            disk_read(&d, ebr, 1, buf)
        } catch {
            return null
        }

        if ld16(buf, 510) != 0xAA55 {
            return null
        }

        const boot  = if part != NO_PART => hops + 4 == part else => unsafe *(buf + 446) == 0x80
        const kind  = unsafe *(buf + 450)
        const first = ebr + ld32(buf, 454) as u64
        const count = ld32(buf, 458) as u64
        const link  = unsafe *(buf + 466)
        const next  = ld32(buf, 470) as u64
        if kind != 0 {
            const v = candidate(&d, first, count, boot, buf, &best)
            if v != null {
                return v
            }
        }

        if !(link == 0x05 || link == 0x0F || link == 0x85) || next == 0 {
            return null
        }

        ebr = start + next
    }

    return null
}

// The volumes of disk `d`: a boot sector at LBA 0 (no table), else MBR,
// with its extended partitions and GPT behind a protective entry. The boot
// one is partition `part` when that is known, else the one marked bootable.
priv fn scan(@inout d: Disk, buf: unsafe *u8, part: u32, @inout best: Volume?) -> Volume? {
    try {
        disk_read(&d, 0, 1, buf)
    } catch {
        return null
    }

    if is_fat_boot(buf) {
        if best == null {
            best = Volume { disk: d, base: 0 }
        }

        return null
    }

    if ld16(buf, 510) != 0xAA55 {
        return null
    }

    // the table, out of the buffer the candidates are read into
    var table: [u8; 64]
    for var i: usize = 0; i < 64; ++i {
        table[i] = unsafe *(buf + 446 + i)
    }

    for var e: usize = 0; e < 4; ++e {
        const unsafe *p   = unsafe &table[e * 16]
        const        kind = unsafe *(p + 4)
        if kind == 0 {
            continue
        }

        var v: Volume? = null
        match kind {
            case 0xEE {
                v = scan_gpt(&d, buf, part, &best)
            } case 0x05, 0x0F, 0x85 {
                v = scan_ebr(&d, ld32(p, 8) as u64, buf, part, &best)
            } default {
                const boot = if part != NO_PART => e as u32 == part else => unsafe *p == 0x80
                v = candidate(
                    &d,
                    ld32(p, 8) as u64,
                    ld32(p, 12) as u64,
                    boot,
                    buf,
                    &best,
                )
            }
        }

        if v != null {
            return v
        }
    }

    return null
}

/// The volume sys treats as the root. On the drive the machine booted
/// (`boot_disk`), when the start code learned it: its boot partition (MBR
/// status 0x80, GPT's legacy-BIOS-bootable attribute), else the partition
/// the loader named, else its first FAT volume. The flag comes first: QEMU's
/// Multiboot loader names partition 0 whatever booted. Else, or when
/// that drive holds no FAT, on the other disks in order: the first boot
/// partition that holds FAT, else the first FAT volume of any disk. Null when
/// there is none. `buf` is a sector of scratch.
pub fn find_root(buf: unsafe *u8) -> Volume? {
    const boot = boot_disk()
    if boot != NO_DISK {
        const found? = disk_at(boot)
        if found != null {
            var   d              = found ?? Disk()
            var   first: Volume? = null
            const v              = scan(&d, buf, NO_PART, &first)
            if v != null {
                return v
            }

            // no boot partition: the one the loader named, else the first
            const bp = unsafe int13::boot_partition()
            if bp != 0xFF {
                var   any:  Volume? = null
                const named         = scan(&d, buf, bp as u32, &any)
                if named != null {
                    return named
                }
            }

            if first != null {
                return first
            }
        }
    }

    var   best: Volume? = null
    const n             = disk_count()
    for var i: u32 = 0; i < n; ++i {
        if i == boot {
            continue
        }

        const found? = disk_at(i)
        if found == null {
            continue
        }

        var   d = found ?? Disk()
        const v = scan(&d, buf, NO_PART, &best)
        if v != null {
            return v
        }
    }

    return best
}
