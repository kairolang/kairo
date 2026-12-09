/// --- The Kairo Project ---------------------- Lib/sys/standin/fat.k --- ///
///
///   The FAT12/16/32 file system of a legacy BIOS machine, over disk.k:
///   one volume, the root (disk.k's choice), mounted by the first call.
///
///   The arithmetic and the on-disk rules are those of Microsoft's FAT
///   specification (fatgen103); the algorithms are FatFs's (ChaN,
///   BSD-1-Clause): the window, the chain walk and allocation, the
///   directory walk, the long-name entries and the numbered short name.
///
///   One sector window holds the FAT and directory sector in use and is
///   written back, to every FAT copy, when it moves and at sync. File data
///   is written through at once; a second sector buffer serves the partial
///   sectors. Nothing here grows with the volume: a 16-bit image has about
///   8 KiB of heap.
///
///   Threads. One volume lock (vol_word, sync's lock) is held for the whole
///   of every public call that touches the volume, so no two threads are
///   ever inside the driver. One lock for all of it because every call
///   works through the same few statics: the sector window, the data
///   buffer, the name buffer, the cluster allocator's hints, the list of
///   open records and the cluster cache in each record. A call that read a
///   directory sector while another changed the window under it would
///   corrupt a directory or lose a FAT update, whichever files they name,
///   so a finer lock (per directory, per file) would still need this one
///   for the window. Lock order, the only one the no-OS file system has:
///   this lock, then the disk's device lock (disk.k, taken inside each
///   sector call), then the heap's. Nothing here calls a firmware service,
///   and no public call calls another public call: a call that needs the
///   work of another uses its priv body (read_in, write_in, close_in).
///   A handle's position is the record's, shared by every thread that
///   holds the handle; the positioned calls (read_at, write_at) and seek_by
///   keep their several steps under one hold of the lock.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import builtin::alloc_raw::alloc_raw
import builtin::alloc_raw::free_raw
import module::cold
import module::error::*
import module::handle
import os::legacy::cmos
import module::os_str::*
import module::standin::disk
import module::standin::disk::Disk
import module::standin::disk::ld16
import module::standin::disk::ld32
import module::standin::disk::st16
import module::standin::disk::st32
import module::sync as sys_sync

/// `open`'s flags.
pub eval O_READ:   u32 = 1
pub eval O_WRITE:  u32 = 2
pub eval O_APPEND: u32 = 4
pub eval O_TRUNC:  u32 = 8
pub eval O_CREATE: u32 = 16
pub eval O_EXCL:   u32 = 32

/// Directory entry attributes.
pub eval  ATTR_RDONLY: u8 = 0x01
pub eval  ATTR_DIR:    u8 = 0x10
priv eval ATTR_HIDDEN: u8 = 0x02
priv eval ATTR_SYSTEM: u8 = 0x04
priv eval ATTR_LABEL:  u8 = 0x08
priv eval ATTR_ARCH:   u8 = 0x20
priv eval ATTR_LFN:    u8 = 0x0F

/// What a directory entry records, as FAT stores it: dates and times in
/// their 16-bit forms, 0 when never written.
pub struct Info {
    pub var attr:   u8  = 0
    pub var size:   u32 = 0
    pub var cdate:  u32 = 0
    pub var ctime:  u32 = 0
    pub var ctenth: u32 = 0
    pub var adate:  u32 = 0
    pub var wdate:  u32 = 0
    pub var wtime:  u32 = 0
}

priv eval SECTOR: usize = 512
priv eval NONE:   u32   = 0xFFFFFFFF
// a directory holds at most 65536 entries (fatgen103)
priv eval MAX_DIR: u32 = 0x200000
// a long name's UTF-16 units
priv eval MAX_LFN: usize = 255

// create_name's flags (FatFs NS_*)
priv eval NS_LOSS: u8 = 0x01 // the short name lost characters: numbered
priv eval NS_LFN:  u8 = 0x02 // long-name entries are needed
priv eval NS_BODY: u8 = 0x08 // the base is lower case (NTRes bit)
priv eval NS_EXT:  u8 = 0x10 // the extension is lower case (NTRes bit)

// open-file modes past the open flags
priv eval M_DIR:   u32 = 0x100
priv eval M_DIRTY: u32 = 0x200

// walk's answers
priv eval FOUND:   u32 = 0
priv eval MISSING: u32 = 1
priv eval ROOT:    u32 = 2

/// A position in a directory (FatFs's DIR).
priv struct Dir {
    var sclust: u32 = 0    // its first cluster; 0 is the FAT12/16 root
    var clust:  u32 = 0    // the cluster of `sect`
    var sect:   u64 = 0    // the sector of the entry; 0 past the end
    var dptr:   u32 = 0    // the entry's byte offset in the directory
    var blk:    u32 = NONE // the offset of its first long-name entry
}

/// An open file or directory: the record whose address is its handle.
priv struct File {
    var mode:   u32          = 0
    var sclust: u32          = 0
    var clust:  u32          = 0     // the cluster cache: cluster number `cidx` of the chain
    var cidx:   u32          = 0
    var size:   u32          = 0
    var pos:    u32          = 0
    var dsect:  u64          = 0     // the short entry's sector, 0 for the root directory
    var doff:   u32          = 0     // and its offset in that sector
    var path:   unsafe *u8   = &null // a directory's absolute path, for the _at calls
    var plen:   usize        = 0
    var next:   unsafe *File = &null // the open records
    var dir:    Dir                  // a directory's reading position
}

// The volume lock's word (sync's lock), see the header.
priv static vol_word: u32 = 0

// the volume
priv static state:     u8   = 0     // 0 not mounted, 1 mounted, 2 no FAT volume
priv static vdisk:     Disk
priv static fs_type:   u32  = 0
priv static csize:     u32  = 0     // sectors a cluster
priv static cbits:     u32  = 0     // log2 of the bytes a cluster
priv static n_fats:    u32  = 0
priv static fsize:     u32  = 0     // sectors a FAT
priv static fatbase:   u64  = 0     // the FAT sys reads (the active one)
priv static mirror:    bool = false // writes go to every copy
priv static rootbase:  u64  = 0     // FAT12/16: the root directory's first sector
priv static n_root:    u32  = 0     // FAT12/16: its entries
priv static rootclus:  u32  = 0     // FAT32: its first cluster
priv static database:  u64  = 0
priv static n_fatent:  u32  = 0     // clusters + 2
priv static free_clst: u32  = NONE
priv static last_clst: u32  = NONE
priv static fsi_lba:   u64  = 0
priv static fsi_dirty: bool = false

// the window, the data buffer, the name buffer
priv static win:      unsafe *u8   = &null
priv static winsect:  u64          = 0xFFFFFFFFFFFFFFFF
priv static wdirty:   bool         = false
priv static dbuf:     unsafe *u8   = &null
priv static dbuf_lba: u64          = 0xFFFFFFFFFFFFFFFF
priv static nbuf:     unsafe *u16  = &null              // a name in UTF-16, 0-terminated
priv static nlen:     usize        = 0
priv static sfn:      [u8; 11]
priv static nflag:    u8           = 0
priv static sfn_only: bool         = false              // dir_find matches the short name alone
priv static files:    unsafe *File = &null

// where each of a long-name entry's 13 units sits
priv static LFN_OFS: [u8; 13] = [1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30]

// code page 437 from 0x80, as Unicode: the short names' bytes
priv static CP437: [u16; 128] = [
    0x00C7, 0x00FC, 0x00E9, 0x00E2, 0x00E4, 0x00E0, 0x00E5, 0x00E7,
    0x00EA, 0x00EB, 0x00E8, 0x00EF, 0x00EE, 0x00EC, 0x00C4, 0x00C5,
    0x00C9, 0x00E6, 0x00C6, 0x00F4, 0x00F6, 0x00F2, 0x00FB, 0x00F9,
    0x00FF, 0x00D6, 0x00DC, 0x00A2, 0x00A3, 0x00A5, 0x20A7, 0x0192,
    0x00E1, 0x00ED, 0x00F3, 0x00FA, 0x00F1, 0x00D1, 0x00AA, 0x00BA,
    0x00BF, 0x2310, 0x00AC, 0x00BD, 0x00BC, 0x00A1, 0x00AB, 0x00BB,
    0x2591, 0x2592, 0x2593, 0x2502, 0x2524, 0x2561, 0x2562, 0x2556,
    0x2555, 0x2563, 0x2551, 0x2557, 0x255D, 0x255C, 0x255B, 0x2510,
    0x2514, 0x2534, 0x252C, 0x251C, 0x2500, 0x253C, 0x255E, 0x255F,
    0x255A, 0x2554, 0x2569, 0x2566, 0x2560, 0x2550, 0x256C, 0x2567,
    0x2568, 0x2564, 0x2565, 0x2559, 0x2558, 0x2552, 0x2553, 0x256B,
    0x256A, 0x2518, 0x250C, 0x2588, 0x2584, 0x258C, 0x2590, 0x2580,
    0x03B1, 0x00DF, 0x0393, 0x03C0, 0x03A3, 0x03C3, 0x00B5, 0x03C4,
    0x03A6, 0x0398, 0x03A9, 0x03B4, 0x221E, 0x03C6, 0x03B5, 0x2229,
    0x2261, 0x00B1, 0x2265, 0x2264, 0x2320, 0x2321, 0x00F7, 0x2248,
    0x00B0, 0x2219, 0x00B7, 0x221A, 0x207F, 0x00B2, 0x25A0, 0x00A0,
]

@cold_path @no_inline
priv fn fail(kind: ErrorKind) panic(FsError!) {
    cold::fail_fs_kind(kind, 0, false)
}

// a chain or a table that breaks the format's rules
@cold_path @no_inline
priv fn corrupt() panic(FsError!) {
    cold::fail_fs_kind(ErrorKind::Other, disk::DISK_CODE | 0xFF, false)
}

priv inline fn copy(to: unsafe *u8, from: unsafe *const u8, n: usize) {
    for var i: usize = 0; i < n; ++i {
        unsafe {
            *(to + i) = *(from + i)
        }
    }
}

priv inline fn fill(to: unsafe *u8, v: u8, n: usize) {
    for var i: usize = 0; i < n; ++i {
        unsafe {
            *(to + i) = v
        }
    }
}

// --- the window -----------------------------------------------------------

priv fn sync_window() panic(FsError!) {
    if !wdirty {
        return
    }

    disk::disk_write(&vdisk, winsect, 1, win)
    wdirty = false
    // a FAT sector goes to every copy, so the copies stay equal
    if mirror && winsect >= fatbase && winsect < fatbase + fsize as u64 {
        for var i: u32 = 1; i < n_fats; ++i {
            disk::disk_write(&vdisk, winsect + (i * fsize) as u64, 1, win)
        }
    }
}

priv fn move_window(sect: u64) panic(FsError!) {
    if sect == winsect {
        return
    }

    sync_window()
    winsect = 0xFFFFFFFFFFFFFFFF
    disk::disk_read(&vdisk, sect, 1, win)
    winsect = sect
}

// --- mounting -------------------------------------------------------------

/// Mounts the root volume on first use. NotFound when the machine has no
/// FAT volume.
priv fn mount() panic(FsError!) {
    if state == 1 {
        return
    }

    if state == 2 {
        fail(ErrorKind::NotFound)
    }

    if win == &null {
        win  = alloc_raw(SECTOR, 16)
        dbuf = alloc_raw(SECTOR, 16)
        nbuf = unsafe (alloc_raw((MAX_LFN + 1) * 2, 16) as unsafe *u16)
        if win == &null || dbuf == &null || nbuf == &null {
            fail(ErrorKind::OutOfMemory)
        }
    }

    const found? = disk::find_root(win)
    if found == null {
        state = 2
        fail(ErrorKind::NotFound)
    }

    const v = found ?? disk::Volume()

    vdisk   = v.disk
    winsect = 0xFFFFFFFFFFFFFFFF
    disk::disk_read(&vdisk, v.base, 1, win)
    // fatgen103 section 3: the BPB, then the type from the count of clusters
    const b    = win
    const spc  = unsafe *(b + 13) as u32
    const rsvd = ld16(b, 14)
    n_fats = unsafe *(b + 16) as u32
    n_root = ld16(b, 17)
    const tot = if ld16(b, 19) != 0 => ld16(b, 19) else => ld32(b, 32)
    fsize = if ld16(b, 22) != 0 => ld16(b, 22) else => ld32(b, 36)
    csize = spc
    cbits = 9
    for var s: u32 = spc; s > 1; s = s >> 1 {
        ++cbits
    }

    const sysect = rsvd + fsize * n_fats + (n_root * 32 + 511) / 512
    if (n_root % 16) != 0 || tot < sysect {
        corrupt()
    }

    const nclst = (tot - sysect) >> (cbits - 9)
    fs_type  = if nclst < 4085 => 12 else => (if nclst < 65525 => 16 else => 32)
    n_fatent = nclst + 2
    database = v.base + sysect as u64
    fatbase  = v.base + rsvd as u64
    mirror   = n_fats > 1
    rootbase = fatbase + (fsize * n_fats) as u64
    if fs_type == 32 {
        if ld16(b, 42) != 0 || n_root != 0 {
            corrupt()
        }

        rootclus = ld32(b, 44)
        const ext = ld16(b, 40)
        // ExtFlags bit 7: mirroring off, only the FAT in bits 0-3 is used
        if (ext & 0x80) != 0 {
            fatbase = fatbase + ((ext & 0x0F) * fsize) as u64
            mirror  = false
        }

        fsi_lba = v.base + ld16(b, 48) as u64
    }

    // the FAT must hold an entry for every cluster
    const need = if fs_type == 12 => (n_fatent * 3 + 1) / 2 else => n_fatent * (fs_type / 8)
    if need > fsize * 512 {
        corrupt()
    }

    free_clst = NONE
    last_clst = NONE
    fsi_dirty = false
    if fs_type == 32 && ld16(b, 48) != 0 && ld16(b, 48) < rsvd {
        move_window(fsi_lba)
        if ld32(win, 0) == 0x41615252
            && ld32(win, 484) == 0x61417272
            && ld32(win, 508) == 0xAA550000 {
            const nfree = ld32(win, 488)
            const nnext = ld32(win, 492)
            if nfree <= nclst {
                free_clst = nfree
            }

            if nnext >= 2 && nnext < n_fatent {
                last_clst = nnext
            }
        }
    }

    state                = 1
    handle::fat_read     = read
    handle::fat_write    = write
    handle::fat_read_at  = read_at
    handle::fat_write_at = write_at
    handle::fat_close    = close
}

// --- the FAT --------------------------------------------------------------

priv inline fn eoc() -> u32 {
    return if fs_type == 12 => 0xFFF else => (if fs_type == 16 => 0xFFFF else => 0x0FFFFFFF)
}

priv inline fn clust2sect(c: u32) -> u64 {
    return database + ((c - 2) as u64 << (cbits - 9))
}

priv fn get_fat(c: u32) panic(FsError!) -> u32 {
    if c < 2 || c >= n_fatent {
        corrupt()
    }

    if fs_type == 12 {
        var bc = c + c / 2
        move_window(fatbase + (bc / 512) as u64)
        var w = unsafe *(win + (bc % 512) as usize) as u32
        ++bc
        // an entry may span two sectors
        move_window(fatbase + (bc / 512) as u64)
        w = w | (unsafe *(win + (bc % 512) as usize) as u32) << 8
        return if (c & 1) != 0 => w >> 4 else => w & 0xFFF
    }

    if fs_type == 16 {
        move_window(fatbase + (c / 256) as u64)
        return ld16(win, ((c % 256) * 2) as usize)
    }

    move_window(fatbase + (c / 128) as u64)
    return ld32(win, ((c % 128) * 4) as usize) & 0x0FFFFFFF
}

priv fn put_fat(c: u32, v: u32) panic(FsError!) {
    if c < 2 || c >= n_fatent {
        corrupt()
    }

    if fs_type == 12 {
        var bc = c + c / 2
        move_window(fatbase + (bc / 512) as u64)
        var unsafe *p = unsafe (win + (bc % 512) as usize)
        unsafe {
            *p = if (c & 1) != 0 => (*p & 0x0F) | (v << 4) as u8 else => v as u8
        }

        wdirty = true
        ++bc
        move_window(fatbase + (bc / 512) as u64)
        p = unsafe (win + (bc % 512) as usize)
        unsafe {
            *p = if (c & 1) != 0 => (v >> 4) as u8 else => (*p & 0xF0) | ((v >> 8) & 0x0F) as u8
        }

        wdirty = true
        return
    }

    if fs_type == 16 {
        move_window(fatbase + (c / 256) as u64)
        st16(win, ((c % 256) * 2) as usize, v)
    } else {
        move_window(fatbase + (c / 128) as u64)
        const at = ((c % 128) * 4) as usize
        // the top 4 bits are reserved: kept as they are
        st32(win, at, (v & 0x0FFFFFFF) | (ld32(win, at) & 0xF0000000))
    }

    wdirty = true
}

// The cluster after `c` in its chain, 0 at the end.
priv fn next_cluster(c: u32) panic(FsError!) -> u32 {
    const v = get_fat(c)
    if v >= eoc() - 7 {
        return 0
    }

    if v < 2 || v >= n_fatent {
        corrupt()
    }

    return v
}

// A free cluster linked after `c` (0: a new chain), from the next-free
// hint round the volume once; 0 when the volume is full.
priv fn create_chain(c: u32) panic(FsError!) -> u32 {
    var start = if c != 0 => c else => (if last_clst != NONE => last_clst else => 1)
    if start >= n_fatent {
        start = 1
    }

    var n = start
    loop {
        ++n
        if n >= n_fatent {
            n = 2
            if n > start {
                return 0
            }
        }

        if get_fat(n) == 0 {
            break
        }

        if n == start {
            return 0
        }
    }

    put_fat(n, eoc())
    if c != 0 {
        put_fat(c, n)
    }

    last_clst = n
    if free_clst != NONE {
        --free_clst
    }

    fsi_dirty = true
    return n
}

// Frees the chain from `c`; `prev`, when not 0, becomes its end.
priv fn remove_chain(c: u32, prev: u32) panic(FsError!) {
    if prev != 0 {
        put_fat(prev, eoc())
    }

    var at = c
    for var hops: u32 = 0; hops < n_fatent; ++hops {
        const v = get_fat(at)
        if v == 0 {
            break
        }

        put_fat(at, 0)
        if free_clst != NONE {
            ++free_clst
        }

        fsi_dirty = true
        if v >= eoc() - 7 {
            break
        }

        if v < 2 || v >= n_fatent {
            corrupt()
        }

        at = v
    }
}

// --- directories ----------------------------------------------------------

priv inline fn root_clust() -> u32 {
    return if fs_type == 32 => rootclus else => 0
}

priv inline fn clust_of(p: unsafe *const u8) -> u32 {
    const lo = ld16(p, 26)
    return if fs_type == 32 => lo | ld16(p, 20) << 16 else => lo
}

priv inline fn set_clust(p: unsafe *u8, c: u32) {
    st16(p, 26, c)
    if fs_type == 32 {
        st16(p, 20, c >> 16)
    }
}

// Puts `dp` at byte offset `ofs` of its directory.
priv fn dir_sdi(@inout dp: Dir, ofs: u32) panic(FsError!) {
    dp.dptr = ofs
    var c = dp.sclust
    if c == 0 && fs_type == 32 {
        c = rootclus
    }

    if c == 0 {
        if ofs / 32 >= n_root {
            corrupt()
        }

        dp.clust = 0
        dp.sect  = rootbase + (ofs / 512) as u64
        return
    }

    const bytes = 1 << cbits
    var   rest  = ofs
    while rest >= bytes {
        c = next_cluster(c)
        if c == 0 {
            corrupt()
        }

        rest -= bytes
    }

    dp.clust = c
    dp.sect  = clust2sect(c) + (rest / 512) as u64
}

// Zeroes cluster `c` through the window, which then holds its first sector.
priv fn dir_clear(c: u32) panic(FsError!) {
    sync_window()
    fill(win, 0, SECTOR)
    const s = clust2sect(c)
    for var i: u32 = 0; i < csize; ++i {
        disk::disk_write(&vdisk, s + i as u64, 1, win)
    }

    winsect = s
}

// The next entry; false at the end. With `stretch` the end of a cluster
// chain grows by a zeroed cluster; a full FAT12/16 root is StorageFull.
priv fn dir_next(@inout dp: Dir, stretch: bool) panic(FsError!) -> bool {
    const ofs = dp.dptr + 32
    if ofs >= MAX_DIR {
        dp.sect = 0
        return false
    }

    if ofs % 512 == 0 {
        ++dp.sect
        if dp.clust == 0 {
            if ofs / 32 >= n_root {
                dp.sect = 0
                return false
            }
        } else if ((ofs / 512) & (csize - 1)) == 0 {
            var c = next_cluster(dp.clust)
            if c == 0 {
                if !stretch {
                    dp.sect = 0
                    return false
                }

                c = create_chain(dp.clust)
                if c == 0 {
                    fail(ErrorKind::StorageFull)
                }

                dir_clear(c)
            }

            dp.clust = c
            dp.sect  = clust2sect(c)
        }
    }

    dp.dptr = ofs
    return true
}

// the entry `dp` is at, in the window
priv fn entry(@inout dp: Dir) panic(FsError!) -> unsafe *u8 {
    move_window(dp.sect)
    return unsafe (win + (dp.dptr % 512) as usize)
}

// `n` free entries in a row; `dp` ends at the last of them
priv fn dir_alloc(@inout dp: Dir, n: u32) panic(FsError!) {
    dir_sdi(&dp, 0)
    var run: u32 = 0
    loop {
        const c = unsafe *entry(&dp)
        if c == 0xE5 || c == 0 {
            ++run
            if run == n {
                return
            }
        } else {
            run = 0
        }

        if !dir_next(&dp, true) {
            fail(ErrorKind::StorageFull)
        }
    }
}

priv fn sum_sfn(p: unsafe *const u8) -> u8 {
    var s: u8 = 0
    for var i: usize = 0; i < 11; ++i {
        s = ((s >> 1) | (s << 7)) + unsafe *(p + i)
    }

    return s
}

priv inline fn fold(c: u32) -> u32 {
    return if c >= 0x61 && c <= 0x7A => c - 0x20 else => c
}

// Whether long-name entry `p` matches its part of the name in `nbuf`.
priv fn cmp_lfn(p: unsafe *const u8) -> bool {
    if ld16(p, 26) != 0 {
        return false
    }

    var i       = ((unsafe *p & 0x3F) as usize - 1) * 13
    var wc: u32 = 1
    for var s: usize = 0; s < 13; ++s {
        const u = ld16(p, LFN_OFS[s] as usize)
        if wc != 0 {
            if i >= MAX_LFN || fold(u) != fold(unsafe *(nbuf + i) as u32) {
                return false
            }

            ++i
            wc = u
        } else if u != 0xFFFF {
            return false
        }
    }

    return !((unsafe *p & 0x40) != 0 && wc != 0 && unsafe *(nbuf + i) != 0)
}

// Takes long-name entry `p`'s part of a name into `nbuf`.
priv fn pick_lfn(p: unsafe *const u8) -> bool {
    if ld16(p, 26) != 0 {
        return false
    }

    var i       = ((unsafe *p & 0x3F) as usize - 1) * 13
    var wc: u32 = 1
    for var s: usize = 0; s < 13; ++s {
        const u = ld16(p, LFN_OFS[s] as usize)
        if wc != 0 {
            if i >= MAX_LFN + 1 {
                return false
            }

            unsafe {
                *(nbuf + i) = u as u16
            }

            ++i
            wc = u
        } else if u != 0xFFFF {
            return false
        }
    }

    if (unsafe *p & 0x40) != 0 && wc != 0 {
        if i >= MAX_LFN + 1 {
            return false
        }

        unsafe {
            *(nbuf + i) = 0
        }
    }

    return true
}

// The entry named by `nbuf`/`sfn`, from the start of `dp`'s directory:
// true with `dp` at its short entry and `dp.blk` at its long-name run.
priv fn dir_find(@inout dp: Dir) panic(FsError!) -> bool {
    dir_sdi(&dp, 0)
    var ord:   u8   = 0xFF
    var sum:   u8   = 0xFF
    var start: u32  = NONE
    var named: bool = false
    loop {
        const unsafe *p = entry(&dp)
        var          c  = unsafe *p
        if c == 0 {
            return false
        }

        const a = unsafe *(p + 11) & 0x3F
        if c == 0xE5 || ((a & ATTR_LABEL) != 0 && a != ATTR_LFN) {
            ord = 0xFF
        } else if a == ATTR_LFN {
            if (c & 0x40) != 0 {
                sum   = unsafe *(p + 13)
                c     = c & 0xBF
                ord   = c
                start = dp.dptr
                named = true
            }

            if c == ord && sum == unsafe *(p + 13) {
                named = named && cmp_lfn(p)
                --ord
            } else {
                ord = 0xFF
            }
        } else {
            // a long-name run belongs to this entry only when it is whole and its checksum fits
            const whole = ord == 0 && sum == sum_sfn(p)
            var   same  = whole && named && !sfn_only
            if !same && (nflag & NS_LOSS) == 0 {
                same = true
                for var i: usize = 0; i < 11; ++i {
                    if unsafe *(p + i) != sfn[i] {
                        same = false
                        break
                    }
                }
            }

            if same {
                dp.blk = if whole => start else => NONE
                return true
            }

            ord = 0xFF
        }

        if !dir_next(&dp, false) {
            return false
        }
    }
}

// The next entry that names something (not free, not a label, not "." or
// ".."), at or after `dp`: true with its long name in `nbuf`, or `nbuf[0]`
// 0 when it has none.
priv fn dir_read(@inout dp: Dir) panic(FsError!) -> bool {
    var ord: u8 = 0xFF
    var sum: u8 = 0xFF
    while dp.sect != 0 {
        const unsafe *p = entry(&dp)
        var          c  = unsafe *p
        if c == 0 {
            dp.sect = 0
            return false
        }

        const a = unsafe *(p + 11) & 0x3F
        if c == 0xE5 || c == 0x2E || ((a & ATTR_LABEL) != 0 && a != ATTR_LFN) {
            ord = 0xFF
        } else if a == ATTR_LFN {
            if (c & 0x40) != 0 {
                sum = unsafe *(p + 13)
                c   = c & 0xBF
                ord = c
            }

            ord = if c == ord && sum == unsafe *(p + 13) && pick_lfn(p) => ord - 1 else => 0xFF
        } else {
            if ord != 0 || sum != sum_sfn(p) {
                unsafe {
                    *nbuf = 0
                }
            }

            return true
        }

        if !dir_next(&dp, false) {
            return false
        }
    }

    return false
}

// Frees the entries of the item `dp` is at: its long-name run, then its
// short entry.
priv fn dir_remove(@inout dp: Dir) panic(FsError!) {
    const last = dp.dptr
    if dp.blk != NONE {
        dir_sdi(&dp, dp.blk)
    }

    loop {
        unsafe {
            *entry(&dp) = 0xE5
        }

        wdirty = true
        if dp.dptr >= last || !dir_next(&dp, false) {
            return
        }
    }
}

// --- names ----------------------------------------------------------------

// `name` (WTF-8, one path part) into `nbuf` as UTF-16 and into `sfn`, the
// short name, with `nflag` (FatFs create_name). Raises InvalidFilename for
// a name FAT cannot hold.
priv fn make_name(name: [const u8;]) panic(FsError!) {
    var n:  usize = 0
    var at: usize = 0
    while at < name.size() {
        var   c:   u32 = 0
        const used     = decode_wtf8(name, at, &c)
        if used == 0
            || c < 0x20
            || c == 0x22
            || c == 0x2A
            || c == 0x3A
            || c == 0x3C
            || c == 0x3E
            || c == 0x3F
            || c == 0x7C
            || c == 0x7F
            || c == 0x5C
            || c == 0x2F {
            fail(ErrorKind::InvalidFilename)
        }

        at += used
        if c >= 0x10000 {
            if n + 2 > MAX_LFN {
                fail(ErrorKind::InvalidFilename)
            }

            c -= 0x10000
            unsafe {
                *(nbuf + n) = (0xD800 + (c >> 10)) as u16
            }

            unsafe {
                *(nbuf + n + 1) = (0xDC00 + (c & 0x3FF)) as u16
            }

            n += 2
        } else {
            if n + 1 > MAX_LFN {
                fail(ErrorKind::InvalidFilename)
            }

            unsafe {
                *(nbuf + n) = c as u16
            }

            ++n
        }
    }

    // trailing spaces and dots go, as Windows drops them
    while n > 0 && (unsafe *(nbuf + n - 1) == 0x20 || unsafe *(nbuf + n - 1) == 0x2E) {
        --n
    }

    if n == 0 {
        fail(ErrorKind::InvalidFilename)
    }

    unsafe {
        *(nbuf + n) = 0
    }

    nlen = n

    // the short name
    for var i: usize = 0; i < 11; ++i {
        sfn[i] = 0x20
    }

    var cf: u8    = 0
    var si: usize = 0
    while unsafe *(nbuf + si) == 0x20 {
        ++si
    }

    if si > 0 || unsafe *(nbuf + si) == 0x2E {
        cf = cf | NS_LOSS | NS_LFN
    }

    // the last dot; di <= si: no extension
    var di = n
    while di > 0 && unsafe *(nbuf + di - 1) != 0x2E {
        --di
    }

    var i:  usize = 0
    var ni: usize = 8
    var b:  u8    = 0
    loop {
        var w = unsafe *(nbuf + si) as u32
        ++si
        if w == 0 {
            break
        }

        if w == 0x20 || (w == 0x2E && si != di) {
            cf = cf | NS_LOSS | NS_LFN
            continue
        }

        if i >= ni || si == di {
            if ni == 11 {
                cf = cf | NS_LOSS | NS_LFN
                break
            }

            if si != di {
                cf = cf | NS_LOSS | NS_LFN
            }

            if si > di {
                break
            }

            si = di
            i  = 8
            ni = 11
            b  = b << 2
            continue
        }

        // the short name keeps ASCII: anything else becomes '_' and a number
        if w >= 0x80 || w == 0x2B || w == 0x2C || w == 0x3B || w == 0x3D || w == 0x5B || w == 0x5D {
            w  = 0x5F
            cf = cf | NS_LOSS | NS_LFN
        } else if w >= 0x41 && w <= 0x5A {
            b = b | 2
        } else if w >= 0x61 && w <= 0x7A {
            b = b | 1
            w -= 0x20
        }

        sfn[i] = w as u8
        ++i
    }

    // 0xE5 marks a free entry: a name starting with it is stored as 0x05
    if sfn[0] == 0xE5 {
        sfn[0] = 0x05
    }

    if ni == 8 {
        b = b << 2
    }

    if (b & 0x0C) == 0x0C || (b & 0x03) == 0x03 {
        cf = cf | NS_LFN
    }

    if (cf & NS_LFN) == 0 {
        if (b & 0x01) != 0 {
            cf = cf | NS_EXT
        }

        if (b & 0x04) != 0 {
            cf = cf | NS_BODY
        }
    }

    nflag = cf
}

// `src` with "~N" in its base (FatFs gen_numname): N in hex, a hash of the
// long name past 5 so many collisions stay short.
priv fn number_name(@inout src: [u8; 11], seq: u32) {
    for var k: usize = 0; k < 11; ++k {
        sfn[k] = src[k]
    }

    var q = seq
    if q > 5 {
        var reg = q
        for var j: usize = 0; unsafe *(nbuf + j) != 0; ++j {
            var wc = unsafe *(nbuf + j) as u32
            for var bit: u32 = 0; bit < 16; ++bit {
                reg = (reg << 1) + (wc & 1)
                wc  = wc >> 1
                if (reg & 0x10000) != 0 {
                    reg = reg ^ 0x11021
                }
            }
        }

        q = reg & 0xFFFF
    }

    var ns: [u8; 8]
    var i:  usize   = 7
    loop {
        var c = (q % 16) as u8 + 0x30
        q = q / 16
        if c > 0x39 {
            c += 7
        }

        ns[i] = c
        --i
        if i == 0 || q == 0 {
            break
        }
    }

    ns[i] = 0x7E
    var j: usize = 0
    while j < i && sfn[j] != 0x20 {
        ++j
    }

    while j < 8 {
        sfn[j] = if i < 8 => ns[i] else => 0x20
        if i < 8 {
            ++i
        }

        ++j
    }
}

// Writes long-name entry number `ord` of `nbuf` at `p`.
priv fn put_lfn(p: unsafe *u8, ord: u8, sum: u8) {
    unsafe {
        *(p + 11) = ATTR_LFN
        *(p + 12) = 0
        *(p + 13) = sum
    }

    st16(p, 26, 0)
    var i       = (ord as usize - 1) * 13
    var wc: u32 = 0
    for var s: usize = 0; s < 13; ++s {
        if wc != 0xFFFF {
            wc = unsafe *(nbuf + i) as u32
            ++i
        }

        st16(p, LFN_OFS[s] as usize, wc)
        if wc == 0 {
            wc = 0xFFFF
        }
    }

    var o = ord
    if wc == 0xFFFF || unsafe *(nbuf + i) == 0 {
        o = o | 0x40
    }

    unsafe {
        *p = o
    }
}

// A new item named by `nbuf`/`sfn` in `dp`'s directory: its long-name run
// and its short entry, zeroed but for the name and the case bits. `dp` ends
// at the short entry.
priv fn dir_register(@inout dp: Dir) panic(FsError!) {
    if (nflag & NS_LOSS) != 0 {
        var base: [u8; 11]
        for var k: usize = 0; k < 11; ++k {
            base[k] = sfn[k]
        }

        // a numbered name no entry of the directory has yet; the long
        // name is compared to nothing, so a case-only rename finds no clash
        const keep = nflag
        nflag    = 0
        sfn_only = true
        var seq:  u32 = 1
        var taken     = true
        while taken && seq < 100 {
            number_name(&base, seq)
            try {
                taken = dir_find(&dp)
            } catch e {
                nflag    = keep
                sfn_only = false
                panic e
            }

            ++seq
        }

        nflag    = keep
        sfn_only = false
        if taken {
            fail(ErrorKind::AlreadyExists)
        }
    }

    var n: u32 = if (nflag & NS_LFN) != 0 => ((nlen + 12) / 13) as u32 + 1 else => 1 as u32
    dir_alloc(&dp, n)
    --n
    if n != 0 {
        dir_sdi(&dp, dp.dptr - n * 32)
        var check: [u8; 11]
        for var k: usize = 0; k < 11; ++k {
            check[k] = sfn[k]
        }

        const sum = sum_sfn(unsafe &check[0])
        while n != 0 {
            put_lfn(entry(&dp), n as u8, sum)
            wdirty = true
            dir_next(&dp, false)
            --n
        }
    }

    const unsafe *p = entry(&dp)
    fill(p, 0, 32)
    for var k: usize = 0; k < 11; ++k {
        unsafe {
            *(p + k) = sfn[k]
        }
    }

    unsafe {
        *(p + 12) = nflag & (NS_BODY | NS_EXT)
    }

    wdirty = true
}

// --- paths ----------------------------------------------------------------

priv inline fn is_sep(c: u8) -> bool {
    return c == 0x2F || c == 0x5C
}

priv fn dir_root(@inout dp: Dir) {
    dp.sclust = root_clust()
    dp.blk    = NONE
}

// Walks `path`, absolute and with no "." or ".." parts. FOUND: `dp` is at
// the last part's entry; MISSING: the last part is not there, `dp` is its
// directory and the name buffers hold it; ROOT: the path is the root. A
// missing directory on the way is NotFound, a file on the way NotADirectory.
priv fn walk(path: [const u8;], @inout dp: Dir) panic(FsError!) -> u32 {
    mount()
    dir_root(&dp)
    const n        = path.size()
    var   i: usize = 0
    while i < n && is_sep(path[i]) {
        ++i
    }

    if i == n {
        return ROOT
    }

    loop {
        const start = i
        while i < n && !is_sep(path[i]) {
            ++i
        }

        const part = path[start..i]
        while i < n && is_sep(path[i]) {
            ++i
        }

        make_name(part)
        if !dir_find(&dp) {
            if i == n {
                return MISSING
            }

            fail(ErrorKind::NotFound)
        }

        if i == n {
            return FOUND
        }

        const unsafe *p = entry(&dp)
        if (unsafe *(p + 11) & ATTR_DIR) == 0 {
            fail(ErrorKind::NotADirectory)
        }

        dp.sclust = clust_of(p)
        dp.blk    = NONE
    }
}

// --- time -----------------------------------------------------------------

priv fn bcd(v: u8, binary: bool) -> u32 {
    return if binary => v as u32 else => (v >> 4) as u32 * 10 + (v & 0x0F) as u32
}

// The RTC's reading, taken twice until both agree, so no update lands in
// the middle (OSDev "CMOS").
priv fn rtc_read(@inout r: [u8; 7]) {
    const regs: [u8; 7] = [
        cmos::REG_SECONDS, cmos::REG_MINUTES, cmos::REG_HOURS, cmos::REG_DAY, cmos::REG_MONTH,
        cmos::REG_YEAR,    cmos::REG_CENTURY,
    ]

    for var tries: u32 = 0; tries < 8; ++tries {
        var a: [u8; 7]
        for var spin: u32 = 0; spin < 100000 && (cmos::read(cmos::REG_STATUS_A) & cmos::STATUS_A_UPDATING) != 0; ++spin { }
        for var k: usize = 0; k < 7; ++k {
            a[k] = cmos::read(regs[k])
        }

        for var spin: u32 = 0; spin < 100000 && (cmos::read(cmos::REG_STATUS_A) & cmos::STATUS_A_UPDATING) != 0; ++spin { }
        var same = true
        for var k: usize = 0; k < 7; ++k {
            r[k] = cmos::read(regs[k])
            same = same && r[k] == a[k]
        }

        if same {
            return
        }
    }
}

/// The RTC's time as FAT stores it: the date, the time (2-second steps)
/// and the hundredths of a second past it, read as UTC.
priv fn now(@inout date: u32, @inout time: u32, @inout tenth: u32) {
    var r: [u8; 7]
    rtc_read(&r)
    const sb  = cmos::read(cmos::REG_STATUS_B)
    const bin = (sb & cmos::STATUS_B_BINARY) != 0
    const sec = bcd(r[0], bin)
    const min = bcd(r[1], bin)
    var   hr  = bcd(r[2] & 0x7F, bin)
    if (sb & cmos::STATUS_B_24HOUR) == 0 {
        if hr == 12 {
            hr = 0
        }

        if (r[2] & cmos::HOUR_PM) != 0 {
            hr += 12
        }
    }

    const cen = bcd(r[6], bin)
    var year = (if cen == 19 || cen == 20 => cen * 100 else => 2000) + bcd(
        r[5],
        bin,
    )

    if year < 1980 {
        year = 1980
    }

    date  = ((year - 1980) << 9) | (bcd(r[4], bin) << 5) | bcd(r[3], bin)
    time  = (hr << 11) | (min << 5) | (sec / 2)
    tenth = (sec % 2) * 100
}

priv fn stamp(p: unsafe *u8, create: bool) {
    var d: u32 = 0
    var t: u32 = 0
    var c: u32 = 0
    now(&d, &t, &c)
    if create {
        unsafe {
            *(p + 13) = c as u8
        }

        st16(p, 14, t)
        st16(p, 16, d)
    }

    st16(p, 18, d)
    st16(p, 22, t)
    st16(p, 24, d)
}

// --- open files -----------------------------------------------------------

priv inline fn file_of(h: isize) -> unsafe *File {
    return unsafe ((h as usize) as unsafe *File)
}

// whether an open record names the entry at `sect`/`off`
priv fn busy(sect: u64, off: u32) -> bool {
    var unsafe *f = files
    while f != &null {
        unsafe {
            if f->dsect == sect && f->doff == off {
                return true
            }

            f = f->next
        }
    }

    return false
}

// The cluster number `idx` of `f`'s chain, from the cache when it is not
// past it. With `stretch` the chain grows to reach it (StorageFull when the
// volume is full); without, a chain shorter than the size is corrupt.
priv fn cluster_at(f: unsafe *File, idx: u32, stretch: bool) panic(FsError!) -> u32 {
    unsafe {
        var c      = f->sclust
        var i: u32 = 0
        if f->clust != 0 && f->cidx <= idx {
            c = f->clust
            i = f->cidx
        }

        if c == 0 {
            if !stretch {
                corrupt()
            }

            c = create_chain(0)
            if c == 0 {
                fail(ErrorKind::StorageFull)
            }

            f->sclust = c
            f->mode   = f->mode | M_DIRTY
        }

        while i < idx {
            var nx = next_cluster(c)
            if nx == 0 {
                if !stretch {
                    corrupt()
                }

                nx = create_chain(c)
                if nx == 0 {
                    fail(ErrorKind::StorageFull)
                }
            }

            c = nx
            ++i
        }

        f->clust = c
        f->cidx  = idx
        return c
    }
}

// the sector holding byte `pos` of `f`
priv fn sector_at(f: unsafe *File, pos: u32, stretch: bool) panic(FsError!) -> u64 {
    return clust2sect(cluster_at(f, pos >> cbits, stretch)) + ((pos >> 9) & (csize - 1)) as u64
}

priv fn load_dbuf(lba: u64, read: bool) panic(FsError!) {
    if dbuf_lba == lba {
        return
    }

    dbuf_lba = 0xFFFFFFFFFFFFFFFF
    if read {
        disk::disk_read(&vdisk, lba, 1, dbuf)
    } else {
        fill(dbuf, 0, SECTOR)
    }

    dbuf_lba = lba
}

// Writes `n` bytes of `src` (zeros when null) at `f`'s position and moves
// it. A volume that fills up ends the write short; nothing written at all
// raises StorageFull.
priv fn put(f: unsafe *File, src: unsafe *const u8, n: usize) panic(FsError!) -> usize {
    var done: usize = 0
    unsafe {
        while done < n {
            var lba: u64 = 0
            try {
                lba = sector_at(f, f->pos, true)
            } catch e {
                if done > 0 {
                    break
                }

                panic e
            }

            const ofs          = (f->pos % 512) as usize
            const left         = n - done
            var   moved: usize = 0
            if ofs == 0 && left >= SECTOR {
                // whole sectors, up to the end of the cluster
                var   cnt  = (left / SECTOR) as u32
                const room = csize - ((f->pos >> 9) & (csize - 1))
                if cnt > room {
                    cnt = room
                }

                if src == &null {
                    load_dbuf(0xFFFFFFFFFFFFFFFE, false)
                    for var k: u32 = 0; k < cnt; ++k {
                        disk::disk_write(&vdisk, lba + k as u64, 1, dbuf)
                    }
                } else {
                    disk::disk_write(&vdisk, lba, cnt, src + done)
                    if dbuf_lba >= lba && dbuf_lba < lba + cnt as u64 {
                        dbuf_lba = 0xFFFFFFFFFFFFFFFF
                    }
                }

                moved = cnt as usize * SECTOR
            } else {
                moved = SECTOR - ofs
                if moved > left {
                    moved = left
                }

                // a sector past the end of the file has nothing to keep
                load_dbuf(lba, f->pos < f->size || ofs != 0)
                if src == &null {
                    fill(dbuf + ofs, 0, moved)
                } else {
                    copy(dbuf + ofs, src + done, moved)
                }

                disk::disk_write(&vdisk, lba, 1, dbuf)
            }

            f->pos = f->pos + moved as u32
            done += moved
            if f->pos > f->size {
                f->size = f->pos
            }

            f->mode = f->mode | M_DIRTY
        }
    }

    return done
}

// Zeros from `f`'s end to `to`, the position left as it was.
priv fn grow(f: unsafe *File, to: u32) panic(FsError!) {
    unsafe {
        const was = f->pos
        f->pos = f->size
        const want       = (to - f->size) as usize
        var   got: usize = 0
        try {
            got = put(f, &null, want)
        } catch e {
            f->pos = was
            panic e
        }

        f->pos = was
        if got != want {
            fail(ErrorKind::StorageFull)
        }
    }
}

// Cuts `f` to `size` bytes, freeing the clusters past it.
priv fn cut(f: unsafe *File, size: u32) panic(FsError!) {
    unsafe {
        if size == 0 {
            if f->sclust != 0 {
                remove_chain(f->sclust, 0)
            }

            f->sclust = 0
        } else {
            const last = cluster_at(f, (size - 1) >> cbits, false)
            const nx   = next_cluster(last)
            if nx != 0 {
                remove_chain(nx, last)
            }
        }

        f->size  = size
        f->clust = 0
        f->mode  = f->mode | M_DIRTY
    }
}

// The short entry of a written file gets its size, first cluster, the
// archive bit and the time.
priv fn flush_entry(f: unsafe *File) panic(FsError!) {
    unsafe {
        if (f->mode & M_DIRTY) == 0 || f->dsect == 0 {
            return
        }

        move_window(f->dsect)
        const unsafe *p = win + f->doff as usize
        *(p + 11) = *(p + 11) | ATTR_ARCH
        set_clust(p, f->sclust)
        st32(p, 28, f->size)
        stamp(p, false)
        wdirty  = true
        f->mode = f->mode & ~M_DIRTY
    }
}

// The window, the FSInfo sector and the drive's cache, to the medium.
priv fn sync_fs() panic(FsError!) {
    sync_window()
    if fs_type == 32 && fsi_dirty && fsi_lba != 0 {
        move_window(fsi_lba)
        if ld32(win, 0) == 0x41615252
            && ld32(win, 484) == 0x61417272
            && ld32(win, 508) == 0xAA550000 {
            st32(win, 488, free_clst)
            st32(win, 492, last_clst)
            wdirty = true
            sync_window()
        }

        fsi_dirty = false
    }

    disk::disk_flush(&vdisk)
}

priv fn new_record(mode: u32, sclust: u32, size: u32, sect: u64, off: u32) panic(FsError!) -> unsafe *File {
    const unsafe *f = unsafe (alloc_raw(sizeof File, 16) as unsafe *File)
    if f == &null {
        fail(ErrorKind::OutOfMemory)
    }

    unsafe {
        *f        = File()
        f->mode   = mode
        f->sclust = sclust
        f->size   = size
        f->dsect  = sect
        f->doff   = off
        f->next   = files
    }

    files = f
    return f
}

priv fn info_of(p: unsafe *const u8) -> Info {
    return Info {
        attr:   unsafe *(p + 11),
        size:   ld32(p, 28),
        cdate:  ld16(p, 16),
        ctime:  ld16(p, 14),
        ctenth: unsafe *(p + 13) as u32,
        adate:  ld16(p, 18),
        wdate:  ld16(p, 24),
        wtime:  ld16(p, 22),
    }
}

// --- the calls ------------------------------------------------------------

/// What the entry `path` (absolute) records. The root is a directory with
/// no times.
pub fn stat(path: [const u8;]) panic(FsError!) -> Info {
    var   held = sys_sync::Hold(&vol_word)
    var   dp   = Dir()
    const r    = walk(path, &dp)
    if r == ROOT {
        return Info { attr: ATTR_DIR }
    }

    if r == MISSING {
        fail(ErrorKind::NotFound)
    }

    return info_of(entry(&dp))
}

/// Opens `path` (absolute) with the O_ flags: a handle value, the record's
/// address. A directory opens for reading only.
pub fn open(path: [const u8;], flags: u32) panic(FsError!) -> isize {
    var   held   = sys_sync::Hold(&vol_word)
    var   dp     = Dir()
    const r      = walk(path, &dp)
    const writes = (flags & (O_WRITE | O_APPEND | O_TRUNC | O_CREATE | O_EXCL)) != 0
    if r == ROOT {
        if writes {
            fail(ErrorKind::IsADirectory)
        }

        return open_dir(root_clust(), 0, 0, path)
    }

    if r == FOUND {
        if (flags & O_EXCL) != 0 {
            fail(ErrorKind::AlreadyExists)
        }

        const unsafe *p   = entry(&dp)
        const        attr = unsafe *(p + 11)
        const        off  = dp.dptr % 512
        if (attr & ATTR_DIR) != 0 {
            if writes {
                fail(ErrorKind::IsADirectory)
            }

            return open_dir(clust_of(p), dp.sect, off, path)
        }

        if writes && (attr & ATTR_RDONLY) != 0 {
            fail(ErrorKind::PermissionDenied)
        }

        const unsafe *f = new_record(
            flags,
            clust_of(p),
            ld32(p, 28),
            dp.sect,
            off,
        )

        if (flags & O_TRUNC) != 0 && unsafe f->size != 0 {
            cut(f, 0)
        }

        return unsafe (f as usize) as isize
    }

    if (flags & (O_CREATE | O_EXCL)) == 0 {
        fail(ErrorKind::NotFound)
    }

    dir_register(&dp)
    const unsafe *p = entry(&dp)
    unsafe {
        *(p + 11) = ATTR_ARCH
    }

    stamp(p, true)
    wdirty = true
    const unsafe *f = new_record(flags, 0, 0, dp.sect, dp.dptr % 512)
    sync_fs()
    return unsafe (f as usize) as isize
}

priv fn open_dir(sclust: u32, sect: u64, off: u32, path: [const u8;]) panic(FsError!) -> isize {
    const unsafe *f = new_record(O_READ | M_DIR, sclust, 0, sect, off)
    unsafe {
        f->plen = path.size()
        f->path = alloc_raw(path.size() + 1, 1)
        if f->path == &null {
            close_in(f as usize as isize)
            fail(ErrorKind::OutOfMemory)
        }

        for var i: usize = 0; i < path.size(); ++i {
            *(f->path + i) = path[i]
        }

        f->dir.sclust = sclust
        f->dir.sect   = 0
        return (f as usize) as isize
    }
}

/// Whether `h` is a directory, and its absolute path. Neither takes the
/// lock: a record's mode bit and path do not change from its opening to its
/// close.
pub fn is_dir(h: isize) -> bool {
    return unsafe (file_of(h)->mode & M_DIR) != 0
}

pub fn dir_path(h: isize) -> [const u8;] {
    const unsafe *f = file_of(h)
    return unsafe Slice<const u8>(f->path, f->plen)
}

/// Reads up to `n` bytes at the position into `buf` and moves it; 0 at
/// the end.
pub fn read(h: isize, buf: unsafe *u8, n: usize) panic(FsError!) -> usize {
    var held = sys_sync::Hold(&vol_word)
    return read_in(h, buf, n)
}

priv fn read_in(h: isize, buf: unsafe *u8, n: usize) panic(FsError!) -> usize {
    const unsafe *f = file_of(h)
    unsafe {
        if (f->mode & M_DIR) != 0 {
            fail(ErrorKind::IsADirectory)
        }

        if (f->mode & O_READ) == 0 {
            fail(ErrorKind::PermissionDenied)
        }

        if f->pos >= f->size {
            return 0
        }

        var left = n
        if left > (f->size - f->pos) as usize {
            left = (f->size - f->pos) as usize
        }

        var done: usize = 0
        while left > 0 {
            const lba          = sector_at(f, f->pos, false)
            const ofs          = (f->pos % 512) as usize
            var   moved: usize = 0
            if ofs == 0 && left >= SECTOR {
                var   cnt  = (left / SECTOR) as u32
                const room = csize - ((f->pos >> 9) & (csize - 1))
                if cnt > room {
                    cnt = room
                }

                disk::disk_read(&vdisk, lba, cnt, buf + done)
                moved = cnt as usize * SECTOR
            } else {
                moved = SECTOR - ofs
                if moved > left {
                    moved = left
                }

                load_dbuf(lba, true)
                copy(buf + done, dbuf + ofs, moved)
            }

            f->pos = f->pos + moved as u32
            done += moved
            left -= moved
        }

        return done
    }
}

/// Writes `n` bytes of `buf` at the position (the end, for an append
/// handle) and moves it. A position past the end fills the gap with zeros
/// first. The count is short when the volume fills.
/// A positioned write passes false for `append`: it writes at the position
/// even on an append handle.
pub fn write(h: isize, buf: unsafe *const u8, n: usize, append: bool) panic(FsError!) -> usize {
    var held = sys_sync::Hold(&vol_word)
    return write_in(h, buf, n, append)
}

priv fn write_in(h: isize, buf: unsafe *const u8, n: usize, append: bool) panic(FsError!) -> usize {
    const unsafe *f = file_of(h)
    unsafe {
        if (f->mode & M_DIR) != 0 {
            fail(ErrorKind::IsADirectory)
        }

        if (f->mode & (O_WRITE | O_APPEND)) == 0 {
            fail(ErrorKind::PermissionDenied)
        }

        if append && (f->mode & O_APPEND) != 0 {
            f->pos = f->size
        }

        if n == 0 {
            return 0
        }

        var   count = n
        const room  = (0xFFFFFFFF - f->pos) as usize
        if room == 0 {
            fail(ErrorKind::FileTooLarge)
        }

        if count > room {
            count = room
        }

        if f->pos > f->size {
            grow(f, f->pos)
        }

        return put(f, buf, count)
    }
}

/// The position of `h`, after moving it to `to` when that is not null;
/// FAT files end at 4 GiB - 1.
pub fn seek(h: isize, to: u64?) panic(FsError!) -> u64 {
    var held = sys_sync::Hold(&vol_word)
    if to != null {
        move_to(file_of(h), to ?? 0)
    }

    return unsafe file_of(h)->pos as u64
}

/// Moves `h`'s position `offset` bytes from the start (`from` 0), the
/// position (1) or the end (2), in one step; the new position.
pub fn seek_by(h: isize, from: u32, offset: i64) panic(FsError!) -> u64 {
    var          held      = sys_sync::Hold(&vol_word)
    const unsafe *f        = file_of(h)
    var          base: i64 = 0
    unsafe {
        if from == 1 {
            base = f->pos as i64
        } else if from == 2 {
            base = f->size as i64
        }
    }

    // base is a 32-bit position: only a positive offset can overflow the sum
    if offset > 0x7FFFFFFFFFFFFFFF - base || base + offset < 0 {
        fail(ErrorKind::InvalidInput)
    }

    const to = base + offset
    move_to(f, to as u64)
    return unsafe f->pos as u64
}

// `f`'s position to `at`; the caller holds the lock
priv fn move_to(f: unsafe *File, at: u64) panic(FsError!) {
    if at > 0xFFFFFFFF {
        fail(ErrorKind::InvalidInput)
    }

    unsafe {
        f->pos = at as u32
    }
}

/// A read at `offset` that leaves the position where it was.
pub fn read_at(h: isize, buf: unsafe *u8, n: usize, offset: u64) panic(FsError!) -> usize {
    var          held = sys_sync::Hold(&vol_word)
    const unsafe *f   = file_of(h)
    const        was  = unsafe f->pos
    move_to(f, offset)
    var done: usize = 0
    try {
        done = read_in(h, buf, n)
    } catch e {
        unsafe {
            f->pos = was
        }

        panic e
    }

    unsafe {
        f->pos = was
    }

    return done
}

/// A write at `offset`, even on an append handle, that leaves the position
/// where it was.
pub fn write_at(h: isize, buf: unsafe *const u8, n: usize, offset: u64) panic(FsError!) -> usize {
    var          held = sys_sync::Hold(&vol_word)
    const unsafe *f   = file_of(h)
    const        was  = unsafe f->pos
    move_to(f, offset)
    var done: usize = 0
    try {
        done = write_in(h, buf, n, false)
    } catch e {
        unsafe {
            f->pos = was
        }

        panic e
    }

    unsafe {
        f->pos = was
    }

    return done
}

/// Makes `h` `size` bytes long: cut, or grown with zeros.
pub fn set_len(h: isize, size: u64) panic(FsError!) {
    var          held = sys_sync::Hold(&vol_word)
    const unsafe *f   = file_of(h)
    unsafe {
        if (f->mode & M_DIR) != 0 {
            fail(ErrorKind::IsADirectory)
        }

        if (f->mode & (O_WRITE | O_APPEND)) == 0 {
            fail(ErrorKind::PermissionDenied)
        }

        if size > 0xFFFFFFFF {
            fail(ErrorKind::FileTooLarge)
        }

        if size < f->size as u64 {
            cut(f, size as u32)
        } else if size > f->size as u64 {
            grow(f, size as u32)
        }
    }
}

/// The entry of `h`, with the size its record has.
pub fn info(h: isize) panic(FsError!) -> Info {
    var          held = sys_sync::Hold(&vol_word)
    const unsafe *f   = file_of(h)
    unsafe {
        if f->dsect == 0 {
            return Info { attr: ATTR_DIR }
        }

        move_window(f->dsect)
        var i = info_of(win + f->doff as usize)
        if (f->mode & M_DIR) == 0 {
            i.size = f->size
        }

        return i
    }
}

/// Sets the access date and the write time of `h`'s entry; a null one is
/// left alone. Values are FAT's.
pub fn set_times(h: isize, adate: u32?, wdate: u32?, wtime: u32?) panic(FsError!) {
    var          held = sys_sync::Hold(&vol_word)
    const unsafe *f   = file_of(h)
    // a pending size update would stamp the time again: it goes first
    flush_entry(f)
    unsafe {
        if f->dsect == 0 {
            fail(ErrorKind::PermissionDenied)
        }

        move_window(f->dsect)
        const unsafe *p = win + f->doff as usize
        if adate != null {
            st16(p, 18, adate ?? 0)
        }

        if wdate != null {
            st16(p, 24, wdate ?? 0)
            st16(p, 22, wtime ?? 0)
        }
    }

    wdirty = true
    sync_fs()
}

/// Writes `h`'s entry, the FAT and FSInfo, and empties the drive's cache.
pub fn sync(h: isize) panic(FsError!) {
    var held = sys_sync::Hold(&vol_word)
    flush_entry(file_of(h))
    sync_fs()
}

/// Syncs and frees `h`.
pub fn close(h: isize) panic(FsError!) {
    var held = sys_sync::Hold(&vol_word)
    close_in(h)
}

priv fn close_in(h: isize) panic(FsError!) {
    const unsafe *f = file_of(h)
    unsafe {
        if files == f {
            files = f->next
        } else {
            var unsafe *p = files
            while p != &null && p->next != f {
                p = p->next
            }

            if p != &null {
                p->next = f->next
            }
        }
    }

    try {
        flush_entry(f)
        sync_fs()
    } catch e {
        release(f)
        panic e
    }

    release(f)
}

priv fn release(f: unsafe *File) {
    unsafe {
        if f->path != &null {
            free_raw(f->path, f->plen + 1, 1)
        }

        free_raw(f as unsafe *u8, sizeof File, 16)
    }
}

/// The next entry of directory `h`: its name and whether it is a directory;
/// false at the end. "." and ".." are left out.
pub fn dir_step(h: isize, @inout name: OsString, @inout dir: bool) panic(FsError!) -> bool {
    var          held = sys_sync::Hold(&vol_word)
    const unsafe *f   = file_of(h)
    unsafe {
        var dp = f->dir
        if dp.sect == 0 {
            // first step, or the end
            if f->pos != 0 {
                return false
            }

            dir_sdi(&dp, 0)
        } else if !dir_next(&dp, false) {
            f->dir = dp
            f->pos = 1
            return false
        }

        f->pos = 1
        if !dir_read(&dp) {
            f->dir = dp
            return false
        }

        f->dir = dp
        const unsafe *p = entry(&dp)
        dir = (*(p + 11) & ATTR_DIR) != 0
        if *nbuf != 0 {
            name = OsString::from_wide(
                Slice<const u16>(nbuf as unsafe *const u16, MAX_LFN + 1),
            )
        } else {
            name = short_name(p)
        }

        return true
    }
}

// The short name at `p` as text: the base, a dot and the extension when
// there is one, lower case where the NT case bits say, code page 437.
priv fn short_name(p: unsafe *const u8) -> OsString {
    var   out: [u8]
    const nt        = unsafe *(p + 12)
    for var i: usize = 0; i < 11; ++i {
        var c = unsafe *(p + i) as u32
        if c == 0x20 {
            continue
        }

        if i == 0 && c == 0x05 {
            c = 0xE5
        }

        if i == 8 || (i > 8 && out.size() == 0) {
            out.push(0x2E)
        }

        if c >= 0x41 && c <= 0x5A && (nt & (if i < 8 => NS_BODY else => NS_EXT)) != 0 {
            c += 0x20
        }

        if c >= 0x80 {
            c = CP437[c - 0x80] as u32
            if c < 0x800 {
                out.push((0xC0 | (c >> 6)) as u8)
            } else {
                out.push((0xE0 | (c >> 12)) as u8)
                out.push((0x80 | ((c >> 6) & 0x3F)) as u8)
            }

            out.push((0x80 | (c & 0x3F)) as u8)
        } else {
            out.push(c as u8)
        }
    }

    return OsString::from_bytes(out)
}

/// Makes the directory `path` (absolute).
pub fn mkdir(path: [const u8;]) panic(FsError!) {
    var   held = sys_sync::Hold(&vol_word)
    var   dp   = Dir()
    const r    = walk(path, &dp)
    if r != MISSING {
        fail(ErrorKind::AlreadyExists)
    }

    const c = create_chain(0)
    if c == 0 {
        fail(ErrorKind::StorageFull)
    }

    // "." and "..": ".." of a directory in the root names cluster 0
    const parent = if dp.sclust == root_clust() => 0 as u32 else => dp.sclust
    try {
        dir_clear(c)
        for var k: usize = 0; k < 2; ++k {
            const unsafe *p = unsafe (win + k * 32)
            fill(p, 0x20, 11)
            unsafe {
                *p = 0x2E
            }

            if k == 1 {
                unsafe {
                    *(p + 1) = 0x2E
                }
            }

            unsafe {
                *(p + 11) = ATTR_DIR
            }

            set_clust(p, if k == 0 => c else => parent)
            stamp(p, true)
        }

        wdirty = true
        dir_register(&dp)
    } catch e {
        remove_chain(c, 0)
        sync_fs()
        panic e
    }

    const unsafe *p = entry(&dp)
    unsafe {
        *(p + 11) = ATTR_DIR
    }

    set_clust(p, c)
    stamp(p, true)
    wdirty = true
    sync_fs()
}

// whether directory cluster `c` has entries besides "." and ".."
priv fn has_entries(c: u32) panic(FsError!) -> bool {
    var sub = Dir()
    sub.sclust = c
    dir_sdi(&sub, 0)
    return dir_read(&sub)
}

/// Removes `path` (absolute): a directory, which must be empty, when
/// `is_dir` holds, else a file. An open one is Busy.
pub fn remove(path: [const u8;], want_dir: bool) panic(FsError!) {
    var   held = sys_sync::Hold(&vol_word)
    var   dp   = Dir()
    const r    = walk(path, &dp)
    if r == ROOT {
        fail(ErrorKind::PermissionDenied)
    }

    if r == MISSING {
        fail(ErrorKind::NotFound)
    }

    const unsafe *p  = entry(&dp)
    const        dir = (unsafe *(p + 11) & ATTR_DIR) != 0
    const        c   = clust_of(p)
    if dir != want_dir {
        fail(
            if want_dir => ErrorKind::NotADirectory else => ErrorKind::IsADirectory,
        )
    }

    if busy(dp.sect, dp.dptr % 512) {
        fail(ErrorKind::Busy)
    }

    if dir && c != 0 && has_entries(c) {
        fail(ErrorKind::DirectoryNotEmpty)
    }

    dir_remove(&dp)
    if c != 0 {
        remove_chain(c, 0)
    }

    sync_fs()
}

// whether `inner` is `outer` or under it
priv fn under(inner: [const u8;], outer: [const u8;]) -> bool {
    if inner.size() < outer.size() {
        return false
    }

    for var i: usize = 0; i < outer.size(); ++i {
        if fold(inner[i] as u32) != fold(outer[i] as u32) {
            return false
        }
    }

    return inner.size() == outer.size() || is_sep(inner[outer.size()])
}

/// Renames `from` to `to` (both absolute). An existing `to` is replaced,
/// unless `no_replace` (AlreadyExists): a file by a file, an empty
/// directory by a directory.
pub fn rename(from: [const u8;], to: [const u8;], no_replace: bool) panic(FsError!) {
    var   held = sys_sync::Hold(&vol_word)
    var   src  = Dir()
    const r    = walk(from, &src)
    if r == ROOT {
        fail(ErrorKind::Busy)
    }

    if r == MISSING {
        fail(ErrorKind::NotFound)
    }

    // the short entry's fields travel to the new name
    var          saved: [u8; 32]
    const unsafe *sp             = entry(&src)
    for var k: usize = 0; k < 32; ++k {
        saved[k] = unsafe *(sp + k)
    }

    const is_dir = (saved[11] & ATTR_DIR) != 0
    if busy(src.sect, src.dptr % 512) {
        fail(ErrorKind::Busy)
    }

    if is_dir && under(to, from) && to.size() != from.size() {
        fail(ErrorKind::InvalidInput)
    }

    var dst = Dir()
    var t   = walk(to, &dst)
    if t == ROOT {
        fail(ErrorKind::Busy)
    }

    if t == FOUND && !(dst.sect == src.sect && dst.dptr == src.dptr) {
        if no_replace {
            fail(ErrorKind::AlreadyExists)
        }

        const unsafe *tp  = entry(&dst)
        const        tdir = (unsafe *(tp + 11) & ATTR_DIR) != 0
        const        tc   = clust_of(tp)
        if tdir && !is_dir {
            fail(ErrorKind::IsADirectory)
        }

        if !tdir && is_dir {
            fail(ErrorKind::NotADirectory)
        }

        if busy(dst.sect, dst.dptr % 512) {
            fail(ErrorKind::Busy)
        }

        if tdir && tc != 0 && has_entries(tc) {
            fail(ErrorKind::DirectoryNotEmpty)
        }

        dir_remove(&dst)
        if tc != 0 {
            remove_chain(tc, 0)
        }

        t = walk(to, &dst)
    }

    // the new entries first, then the old ones go: entries never move, so
    // `src` stays where it is
    const parent = dst.sclust
    dir_register(&dst)
    const unsafe *np = entry(&dst)
    unsafe {
        *(np + 11) = saved[11]
    }

    for var k: usize = 13; k < 32; ++k {
        unsafe {
            *(np + k) = saved[k]
        }
    }

    wdirty = true
    // a directory under a new parent: its ".." follows
    const c = clust_of(unsafe &saved[0])
    if is_dir && c != 0 && parent != src.sclust {
        move_window(clust2sect(c))
        const unsafe *dots = unsafe (win + 32)
        if unsafe *dots == 0x2E && unsafe *(dots + 1) == 0x2E {
            set_clust(
                dots,
                if parent == root_clust() => 0 as u32 else => parent,
            )

            wdirty = true
        }
    }

    dir_remove(&src)
    sync_fs()
}
