/// --- The Kairo Project ---------------------------- Native/ObjCache.k --- ///
///
///   The object cache's hashes and its record section: XXH3-128 of a byte
///   range, a string or a file, as 32 hex digits, the cache record a
///   cached object carries in its `.kairo.cache` (ELF), `__cache` (Mach-O)
///   or `.kcache` (COFF) section, and the trailer a store entry ends in.
///   A bitcode object (an LTO build's) has no sections: there the record is
///   read from the module asm the section was written in.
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
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/Bitcode/BitcodeReader.h"
ffi "c++" import "llvm/IR/LLVMContext.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "llvm/Object/ObjectFile.h"
ffi "c++" import "llvm/Support/Error.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/Support/xxhash.h"

import Native::Shims::kairo_build_id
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

        if name.get() != kairo::sref(".kairo.cache")
            && name.get() != kairo::sref("__cache")
            && name.get() != kairo::sref(".kcache") {
            continue
        }

        var data = s.getContents()
        if !(data as bool) {
            llvm::consumeError(data.takeError())
            return ""
        }

        return string(data.get())
    }

    return ""
}

/// The record of the bitcode object `bytes`, "" when it has none. The TU's
/// stream writes it as a top-level asm statement (ObjectCache::record_asm),
/// which bitcode keeps as module asm: the ELF section's opening line, one
/// `.ascii "<line>\n"` per record line, then `.popsection`. LTO is ELF only
/// (CompilerInvocation::lto_supported), so no other format's spelling.
fn objcache_record_bitcode(bytes: llvm::StringRef) -> string {
    var mods = llvm::getBitcodeModuleList(
        llvm::MemoryBufferRef(bytes, kairo::sref("")),
    )

    if !(mods as bool) {
        llvm::consumeError(mods.takeError())
        return ""
    }

    if mods.get().size() == 0 {
        return ""
    }

    // ctx outlives the module it owns: declared first, destroyed last
    var ctx: llvm::LLVMContext
    var bm                     = mods.get()[0]
    var m                      = bm.getLazyModule(&ctx, true, false) // ShouldLazyLoadMetadata, IsImporting
    if !(m as bool) {
        llvm::consumeError(m.takeError())
        return ""
    }

    // one fragment per top-level asm statement, each ending in a newline
    var unsafe *mod  = m.get().get()
    var        frags = mod->getModuleInlineAsm()
    var        text  = ""
    for var f: usize = 0; f < frags.size(); ++f {
        text += kairo::std::from_std_string<string>(frags[f].Asm)
    }

    var out          = ""
    var inside       = false
    var start: usize = 0
    for var i: usize = 0; i <= text.size(); ++i {
        if i < text.size() && text.data()[i] != ('\n' as u8) {
            continue
        }

        var line = text[start..i].copy()
        start = i + 1
        if !inside {
            inside = ".kairo.cache" in line
            continue
        }

        if line.starts_with(".popsection") {
            return out
        }

        // `.ascii "` and the closing `\n"`
        if line.starts_with(".ascii \x22") && line.ends_with("\\n\x22") && line.size() >= 11 {
            out += line[8..line.size() - 3]
            out += "\n"
        }
    }

    return ""
}

pub fn objcache_clang_version() -> string {
    return string(clang::getClangFullVersion())
}
