/// --- The Kairo Project ---------------------- Lib/os/legacy/ata.k --- ///
///
///   os::legacy::ata: the ATA (IDE) controller's PIO registers, commands
///   and status bits, for a driver that polls: the two legacy channels at
///   their ISA ports, master and slave on each. The values are those of the
///   ATA/ATAPI-6 standard (ANSI INCITS 361) as the OSDev wiki's "ATA PIO
///   Mode" page lists them. Port I/O (os::arch::x86) works in real,
///   protected and long mode; a BIOS program in 16-bit code has int 13h too.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if (defined!(__i386__) || defined!(__x86_64__)) && !defined!(__unix__) && !defined!(_WIN32) && !defined!(__APPLE__) && !defined!(__UEFI__) {
    /// The command block (I/O base) and control block of each channel.
    pub eval PRIMARY_IO:        u16 = 0x1F0
    pub eval PRIMARY_CONTROL:   u16 = 0x3F6
    pub eval SECONDARY_IO:      u16 = 0x170
    pub eval SECONDARY_CONTROL: u16 = 0x376

    /// Register offsets from a channel's I/O base.
    pub eval REG_DATA:     u16 = 0 // 16-bit: the sector's words
    pub eval REG_ERROR:    u16 = 1 // read
    pub eval REG_FEATURES: u16 = 1 // write
    pub eval REG_COUNT:    u16 = 2 // sector count
    pub eval REG_LBA_LOW:  u16 = 3
    pub eval REG_LBA_MID:  u16 = 4
    pub eval REG_LBA_HIGH: u16 = 5
    pub eval REG_DRIVE:    u16 = 6 // drive/head select
    pub eval REG_STATUS:   u16 = 7 // read: clears a pending interrupt
    pub eval REG_COMMAND:  u16 = 7 // write

    /// The control block's one register: alternate status on read (does
    /// not clear an interrupt), device control on write.
    pub eval REG_ALT_STATUS: u16 = 0
    pub eval REG_CONTROL:    u16 = 0

    /// Device control bits.
    pub eval CONTROL_NIEN: u8 = 0x02 // no interrupts: the driver polls
    pub eval CONTROL_SRST: u8 = 0x04 // software reset of both drives
    pub eval CONTROL_HOB:  u8 = 0x80 // read back the high bytes of an LBA48 register

    /// Drive/head register: master or slave, with LBA addressing; bits 0-3
    /// carry LBA bits 24-27 in an LBA28 command.
    pub eval DRIVE_MASTER: u8 = 0xE0
    pub eval DRIVE_SLAVE:  u8 = 0xF0
    /// The select values IDENTIFY uses (no LBA bit).
    pub eval SELECT_MASTER: u8 = 0xA0
    pub eval SELECT_SLAVE:  u8 = 0xB0

    /// Status bits.
    pub eval STATUS_ERR: u8 = 0x01 // the error register says why
    pub eval STATUS_DRQ: u8 = 0x08 // the drive wants or has a sector of data
    pub eval STATUS_SRV: u8 = 0x10
    pub eval STATUS_DF:  u8 = 0x20 // drive fault
    pub eval STATUS_RDY: u8 = 0x40
    pub eval STATUS_BSY: u8 = 0x80 // every other bit is meaningless while set
    /// What a channel with no drive reads: the bus floats high.
    pub eval STATUS_FLOATING: u8 = 0xFF

    /// Error register bits.
    pub eval ERROR_AMNF: u8 = 0x01
    pub eval ERROR_ABRT: u8 = 0x04 // the command was refused
    pub eval ERROR_IDNF: u8 = 0x10 // the sector does not exist
    pub eval ERROR_UNC:  u8 = 0x40 // uncorrectable data
    pub eval ERROR_BBK:  u8 = 0x80

    /// Commands.
    pub eval CMD_READ_SECTORS:      u8 = 0x20
    pub eval CMD_READ_SECTORS_EXT:  u8 = 0x24
    pub eval CMD_WRITE_SECTORS:     u8 = 0x30
    pub eval CMD_WRITE_SECTORS_EXT: u8 = 0x34
    pub eval CMD_CACHE_FLUSH:       u8 = 0xE7
    pub eval CMD_CACHE_FLUSH_EXT:   u8 = 0xEA
    pub eval CMD_IDENTIFY:          u8 = 0xEC

    /// The LBA mid/high pair a packet (ATAPI) device leaves after a refused
    /// IDENTIFY, and a SATA one in legacy emulation: not an ATA disk.
    pub eval SIGNATURE_ATAPI: u16 = 0xEB14
    pub eval SIGNATURE_SATA:  u16 = 0xC33C

    /// IDENTIFY's 256 words: the ones a PIO driver reads.
    pub eval ID_LBA28_SECTORS: usize = 60     // two words, low first
    pub eval ID_COMMAND_SETS:  usize = 83     // bit 10: the 48-bit address feature set
    pub eval ID_LBA48_SECTORS: usize = 100    // four words, low first
    pub eval ID_SECTOR_SIZE:   usize = 106    // bit 12: words 117-118 give the logical sector size
    pub eval ID_LOGICAL_SIZE:  usize = 117    // two words, in 16-bit words
    pub eval ID_LBA48_BIT:     u16   = 0x0400
    pub eval ID_LARGE_SECTORS: u16   = 0x1000

    /// Words in a 512-byte sector.
    pub eval SECTOR_WORDS: usize = 256
}
