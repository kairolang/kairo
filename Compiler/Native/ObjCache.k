/// --- The Kairo Project ---------------------------- Native/ObjCache.k --- ///
///
///   The object cache's hashes and its record section: XXH3-128 of a byte
///   range, a string or a file, as 32 hex digits, the cache record a
///   cached object carries in its `.kairo.cache` (ELF), `__cache` (Mach-O)
///   or `.kcache` (COFF) section, and the trailer a store entry ends in.
///   A bitcode object (an LTO build's) has no sections: its record is a
///   bitstream block of its own after the module (objcache_record_block).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh" // sref
ffi "c++" import "clang/Basic/Version.h"
ffi "c++" import "llvm/ADT/ArrayRef.h"
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/Bitcode/BitcodeReader.h"
ffi "c++" import "llvm/Bitstream/BitstreamReader.h"
ffi "c++" import "llvm/Bitstream/BitstreamWriter.h"
ffi "c++" import "llvm/Object/ObjectFile.h"
ffi "c++" import "llvm/Support/Error.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/Support/xxhash.h"

import API::LinkABI::is_cache_record_section
import Native::Shims::kairo_build_id
import std::c_char
import std::env

eval HEX_DIGITS: [u8; 16] = [
    '0' as u8, '1' as u8, '2' as u8, '3' as u8, '4' as u8, '5' as u8, '6' as u8, '7' as u8,
    '8' as u8, '9' as u8, 'a' as u8, 'b' as u8, 'c' as u8, 'd' as u8, 'e' as u8, 'f' as u8,
]

pub fn objcache_hex128(const h: llvm::XXH128_hash_t) -> string {
    var out: [u8; 32]
    for var i: u32 = 0; i < 16; ++i {
        out[15 - i] = HEX_DIGITS[(h.high64 >> (4 * i)) & 0xf]
        out[31 - i] = HEX_DIGITS[(h.low64 >> (4 * i)) & 0xf]
    }

    return string(const &out[0], 32)
}

pub fn objcache_hash128_bytes(p: unsafe *const void, n: usize) -> string {
    return objcache_hex128(
        llvm::xxh3_128bits(
            llvm::ArrayRef<u8>(unsafe (p as unsafe *const u8), n),
        ),
    )
}

pub fn objcache_hash128(s: llvm::StringRef) -> string {
    return objcache_hash128_bytes(s.data(), s.size())
}

pub fn objcache_file_hash(path: llvm::StringRef) -> string {
    var buf = llvm::MemoryBuffer::getFile(llvm::Twine(path), false, false) // IsText, RequiresNullTerminator
    if buf.getError().value() != 0 {
        return ""
    }

    return objcache_hash128_bytes(
        buf.get()->getBufferStart(),
        buf.get()->getBufferSize(),
    )
}

/// `<device> <inode> <size> <mtime>` of `path`, "" when it cannot be stat'd.
pub fn objcache_file_identity(path: llvm::StringRef) -> string {
    var st: llvm::sys::fs::file_status
    var ec = llvm::sys::fs::status(llvm::Twine(path), &st, true)
    if ec.value() != 0 {
        return ""
    }

    var id    = st.getUniqueID()
    var dev   = id.getDevice()
    var ino   = id.getFile()
    var size  = st.getSize()
    var mtime = st.getLastModificationTime().time_since_epoch().count() as u64
    return f"{dev} {ino} {size} {mtime}"
}

/// The compiler file's identity when the process started (objcache_note_exe).
var g_exe_at_start: string = ""

/// Called once at start, before anything can take seconds: where the
/// running image is reachable only by path, the cache hashes that path's
/// file only while it is still this one (objcache_build_id).
pub fn objcache_note_exe() {
    if !kairo_build_id().is_empty() {
        return // objcache_build_id never reads the executable then
    }

    g_exe_at_start = objcache_file_identity(kairo::sref(env::exe_path()))
}

/// Which compiler this is, for the object cache's F; "" when it cannot be
/// known (the caller caches nothing then).
///
/// The id build.py embeds (kairo_build_id): a hash of every input of the
/// build, the same in each tool it made, so kairo and kcc read each
/// other's objects and no run reads its own executable. A compiler built
/// without one (by hand) is named by its executable's content hash instead.
/// Linux's /proc/self/exe opens the image this process runs even after its
/// file was renamed over or unlinked, as an install does under a running
/// compile. Elsewhere the path names whatever file sits there now: it is
/// hashed only while it is still the file this process started from,
/// checked before and after the read.
pub fn objcache_build_id() -> string {
    var id = kairo_build_id()
    if !id.is_empty() {
        return "id-" + id
    }

    var h = objcache_file_hash(kairo::sref("/proc/self/exe"))
    if !h.is_empty() {
        return h
    }

    var exe = env::exe_path()
    if g_exe_at_start.is_empty() || objcache_file_identity(kairo::sref(exe)) != g_exe_at_start {
        return ""
    }

    h = objcache_file_hash(kairo::sref(exe))
    if objcache_file_identity(kairo::sref(exe)) != g_exe_at_start {
        return ""
    }

    return h
}

/// `v` as 16 hex digits.
fn objcache_hex64(v: u64) -> string {
    var out: [u8; 16]
    for var i: u32 = 0; i < 16; ++i {
        out[15 - i] = HEX_DIGITS[(v >> (4 * i)) & 0xf]
    }

    return string(const &out[0], 16)
}

pub const OBJCACHE_TRAILER_BYTES: usize = 64

/// What a store entry holds after its object, OBJCACHE_TRAILER_BYTES long:
/// `kairo-obj-sum <length> <xxh3-128>` of `obj`, then a newline. The
/// object's own record says which key it was built under, but an object cut
/// short or overwritten in place can keep a whole record (a COFF or Mach-O
/// section table sits before the section data, an ELF one after it): the
/// length and hash say the bytes are the ones stored.
pub fn objcache_entry_trailer(obj: llvm::StringRef) -> string {
    return "kairo-obj-sum " + objcache_hex64(obj.size() as u64) + " " + objcache_hash128(
        obj,
    ) + "\n"
}

/// The object the store entry `path` holds, in `obj`: true only when the
/// entry ends in the trailer of exactly the bytes before it.
pub fn objcache_entry_object(path: llvm::StringRef, @inout obj: string) -> bool {
    var buf = llvm::MemoryBuffer::getFile(llvm::Twine(path), false, false) // IsText, RequiresNullTerminator
    if buf.getError().value() != 0 {
        return false
    }

    var all = buf.get()->getBuffer()
    if all.size() < OBJCACHE_TRAILER_BYTES {
        return false
    }

    var body = all.substr(0, all.size() - OBJCACHE_TRAILER_BYTES)
    var want = objcache_entry_trailer(body)
    if all.substr(all.size() - OBJCACHE_TRAILER_BYTES) != kairo::sref(want) {
        return false
    }

    // object bytes, not text: string(StringRef) would refuse them as UTF-8
    obj = string::from_bytes_unchecked(
        unsafe ((body.data() as unsafe *const u8) as *const u8),
        body.size(),
    )

    return true
}

pub fn objcache_record(path: llvm::StringRef) -> string {
    var buf = llvm::MemoryBuffer::getFile(llvm::Twine(path), false, false) // IsText, RequiresNullTerminator
    if buf.getError().value() != 0 {
        return ""
    }

    return objcache_record_bytes(buf.get()->getBuffer())
}

/// The record section of the object `bytes`, "" when it has none.
pub fn objcache_record_bytes(bytes: llvm::StringRef) -> string {
    if llvm::isBitcode(bytes.bytes_begin(), bytes.bytes_end()) {
        return objcache_record_bitcode(bytes)
    }

    var obj = llvm::object::ObjectFile::createObjectFile(
        llvm::MemoryBufferRef(bytes, kairo::sref("")),
    )

    if !(obj as bool) {
        llvm::consumeError(obj.takeError())
        return ""
    }

    for s in obj.get()->sections() {
        var name = s.getName()
        if !(name as bool) {
            llvm::consumeError(name.takeError())
            continue
        }

        if !is_cache_record_section(name.get()) {
            continue
        }

        var data = s.getContents()
        if !(data as bool) {
            llvm::consumeError(data.takeError())
            return ""
        }

        // it names files, whose paths are any bytes
        return string::from_bytes_unchecked(
            unsafe ((data.get().data() as unsafe *const u8) as *const u8),
            data.get().size(),
        )
    }

    return ""
}

/// The top-level bitstream block a bitcode object's record is kept in. An id
/// no LLVM reader knows: each skips the block by its length word. The
/// module's hash covers the module's own block only, and ThinLTO names a
/// promoted local after that hash, so a record inside the module would put
/// the compiler's build id and the options into the program's symbols.
eval OBJCACHE_BLOCK_ID: u32 = 0x6b63

/// The block that holds `record`, to append to a bitcode object: whole
/// 32-bit words, as every top-level block is.
pub fn objcache_record_block(record: llvm::StringRef) -> string {
    var buf: llvm::SmallVector<c_char, 0>
    {
        // writes its last word when it is destroyed
        var w = llvm::BitstreamWriter(&buf)
        w.EnterSubblock(OBJCACHE_BLOCK_ID, 2)
        w.EmitRecord(
            1,
            llvm::ArrayRef<u8>(
                unsafe (record.data() as unsafe *const u8),
                record.size(),
            ),
        )

        w.ExitBlock()
    }

    return string::from_bytes_unchecked(
        unsafe ((buf.data() as unsafe *const u8) as *const u8),
        buf.size(),
    )
}

/// The record of the bitcode object `bytes` (objcache_record_block), ""
/// when it has none or its block is not whole.
fn objcache_record_bitcode(bytes: llvm::StringRef) -> string {
    var cur = llvm::BitstreamCursor(bytes)
    if llvm::errorToBool(cur.JumpToBit(32)) { // the magic
        return ""
    }

    while !cur.AtEndOfStream() {
        var block = cur.advance()
        if !(block as bool) {
            llvm::consumeError(block.takeError())
            return ""
        }

        if block.get().Kind != llvm::BitstreamEntry::SubBlock {
            return ""
        }

        if block.get().ID != OBJCACHE_BLOCK_ID {
            if llvm::errorToBool(cur.SkipBlock()) {
                return ""
            }

            continue
        }

        var words: u32 = 0
        if llvm::errorToBool(
            cur.EnterSubBlock(OBJCACHE_BLOCK_ID, unsafe (&words as unsafe *u32)),
        ) {
            return ""
        }

        var end = (cur.getCurrentByteNo() as usize) + (words as usize) * 4
        if !cur.canSkipToPos(end) {
            return ""
        }

        var rec = cur.advance()
        if !(rec as bool) {
            llvm::consumeError(rec.takeError())
            return ""
        }

        if rec.get().Kind != llvm::BitstreamEntry::Record {
            return ""
        }

        var vals: llvm::SmallVector<u64, 0>
        var code = cur.readRecord(rec.get().ID, &vals)
        if !(code as bool) {
            llvm::consumeError(code.takeError())
            return ""
        }

        // the block ends right after its one record, where its length says
        var close = cur.advance()
        if !(close as bool) {
            llvm::consumeError(close.takeError())
            return ""
        }

        if close.get().Kind != llvm::BitstreamEntry::EndBlock
            || (cur.getCurrentByteNo() as usize) != end {
            return ""
        }

        var out = ""
        for var i: usize = 0; i < vals.size(); ++i {
            out.push(vals[i] as u8)
        }

        return out
    }

    return ""
}

pub fn objcache_clang_version() -> string {
    return string(clang::getClangFullVersion())
}
