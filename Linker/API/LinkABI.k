/// --- The Kairo Project -------------------------------- API/LinkABI.k --- ///
///
///   Reads each input's ABI note and refuses a link whose objects disagree.
///
///     The compiler writes the note (EmitIR::_abi_note) as eight bytes in a
///     section of its own:
///
///       0x7f 'K' 'A' 'B' 'I'   magic
///       version                1
///       conventions            bit 0 preserve_most, 1 preserve_all,
///                              2 preserve_none: what the object defines or
///                              calls
///       LLVM major             the code generator's (the compiler's LLVM)
///
///     Beside it every Kairo object has a global-allocator record of seven
///     bytes (EmitIR::_abi_note):
///
///       0x7f 'K' 'A' 'B' 'I'   magic
///       kind                   2
///       flags                  1: compiled without
///                              __KAIRO_GLOBAL_ALLOCATOR_SET__, so its Global
///                              is System, inlined; 2: it sets the global
///                              allocator (strong kairo_global_*)
///
///     An object with bit 1 linked with one with bit 2 (the same one too)
///     allocates around the program's allocator: refused, naming the object
///     to rebuild.
///
///     LLVM documents these calling conventions as unstable across releases,
///     so two objects that use any of them must come from one LLVM major.
///     An object with no note (C, C++, or Kairo code that uses no
///     convention) is never part of the comparison.
///
///     The same reader tells the driver which program handlers an object
///     defines (program_attrs).
///
///     In a native object the note is found by its bytes rather than by
///     parsing the object format: one scan reads ELF, Mach-O and COFF
///     objects alike. Bitcode (clang's -flto, `kcc -c -emit-llvm`) packs
///     the record's bytes at whatever bit offset the stream is at, so a
///     bitcode object, or bitcode member of an archive, is loaded and each
///     global's constant data scanned instead.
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
ffi "c++" import "llvm/ADT/SmallString.h"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/ADT/Twine.h"
ffi "c++" import "llvm/BinaryFormat/MachO.h"
ffi "c++" import "llvm/BinaryFormat/Magic.h"
ffi "c++" import "llvm/Bitcode/BitcodeReader.h"
ffi "c++" import "llvm/IR/Constants.h"
ffi "c++" import "llvm/IR/GlobalVariable.h"
ffi "c++" import "llvm/IR/LLVMContext.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "llvm/Object/Archive.h"
ffi "c++" import "llvm/Object/COFF.h"
ffi "c++" import "llvm/Object/IRObjectFile.h"
ffi "c++" import "llvm/Object/MachOUniversal.h"
ffi "c++" import "llvm/Object/ObjectFile.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "llvm/Support/Error.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "system_error"
ffi "c++" import "vector"

import API::LinkDiag::{
    LinkDiag,
    LinkMessage,
    LinkSeverity,
}
import API::LinkJob::LinkJob
import std
import std::c_char

// --- The record's payload --------------------------------------------------
// One definition for the writer (the compiler's EmitIR::_abi_note) and the
// reader (_scan). It lives here because the Compiler imports Linker::API,
// never the reverse. The reader scans bytes and never needs the section's
// name; a generated linker script (ImageScript) names it to drop it.

/// The ELF and COFF section the record sits in. A C identifier, so no
/// `.note` prefix makes ELF give it note semantics it does not have.
pub fn abi_note_section_name() -> string {
    return "__kairo_abi"
}

/// The bytes every record starts with: 0x7f 'K' 'A' 'B' 'I'.
pub fn abi_note_magic() -> string {
    return "\x7f" + "KABI"
}

/// The byte after the magic: what kind of record follows. For the
/// conventions record it doubles as the format version.
pub
const ABI_NOTE_KIND_CONV: u32 = 1
pub
const ABI_NOTE_KIND_ALLOC: u32 = 2

/// The macro every Kairo file of a program that sets its global allocator
/// is compiled with (the compiler's LowerTargets::global_alloc_set_macro
/// forwards here): this file's message names it as the cure.
pub fn alloc_set_macro_name() -> string {
    return "__KAIRO_GLOBAL_ALLOCATOR_SET__"
}

/// The pre-0.3.3 spelling of alloc_set_macro_name: a user's -D of it still
/// counts, and the compiler defines it beside the new one until the
/// builtin tests only the new name.
pub fn alloc_set_macro_legacy_name() -> string {
    return "__KAIRO_GLOBAL_ALLOCATOR_SET"
}

/// The global-allocator record's flags: built without
/// __KAIRO_GLOBAL_ALLOCATOR_SET__ (its Global is System, inlined), and sets
/// the global allocator (the strong kairo_global_* definitions).
pub
const ABI_ALLOC_INLINES_SYSTEM: u32 = 1
pub
const ABI_ALLOC_SETS_GLOBAL: u32 = 2

/// FunctionDecl::call_conv's values; 0 is the default convention, which
/// no record names.
pub
const CALL_CONV_PRESERVE_MOST: u8 = 1
pub
const CALL_CONV_PRESERVE_ALL: u8 = 2
pub
const CALL_CONV_PRESERVE_NONE: u8 = 3

/// The conventions record's bit for `cc` (nonzero): 1 preserve_most,
/// 2 preserve_all, 4 preserve_none.
pub fn call_conv_note_bit(cc: u8) -> u32 {
    return (1 as u32) << ((cc as u32) - (1 as u32))
}

/// The attribute `cc` is written as, without the `@`; "" for the default
/// convention or a value no convention has. LangAttrs spells its rows
/// from this, so a link message and a compile diagnostic name one word.
pub fn call_conv_word(cc: u8) -> string {
    if cc == CALL_CONV_PRESERVE_MOST {
        return "preserve_most"
    }

    if cc == CALL_CONV_PRESERVE_ALL {
        return "preserve_all"
    }

    if cc == CALL_CONV_PRESERVE_NONE {
        return "preserve_none"
    }

    return ""
}

/// One note found in one input.
pub struct AbiNote {
    var path:  string
    var bits:  u32    = 0
    var major: u32    = 0
}

/// One global-allocator record found in one input.
pub struct AllocNote {
    var path:  string
    var flags: u32    = 0
}

pub class LinkABI {
    /// Every note in `job`'s inputs; an error in `msgs` when two that use
    /// a calling convention were generated by different LLVM majors. Only
    /// the first disagreement is reported: rebuilding resolves the rest.
    static fn check(const job: LinkJob, @inout msgs: [LinkMessage]) {
        var notes:  [AbiNote]
        var allocs: [AllocNote]
        var none:   [string]
        var defs:   u8          = 0
        var *triple             = &job.target->effective_triple
        for const *o in job.objects {
            LinkABI::_scan(*o, *triple, &notes, &allocs, none, &defs)
        }

        for const *o in job.lazy_objects {
            LinkABI::_scan(*o, *triple, &notes, &allocs, none, &defs)
        }

        LinkABI::_check_global_allocator(allocs, &msgs)
        if notes.size() < 2 {
            return
        }

        var *first = &notes[0]
        for var i: usize = 1; i < notes.size(); ++i {
            var *n = &notes[i]
            if n->major == first->major {
                continue
            }

            // The convention both use, if one is shared; else the first's.
            var both = first->bits & n->bits
            var nm = LinkABI::_conv_name(
                if (both != 0) => (both) else => first->bits,
            )

            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"'@{nm}' is used by {first->path} (LLVM {first->major}) and {n->path} (LLVM {n->major}); " + "this calling convention is not stable across LLVM versions; rebuild both",
                ),
            )

            return
        }
    }

    /// What the object or archive at `path` says of the whole program, for
    /// a link that may see none of the source. Bit 0: some file of it was
    /// compiled setting the global allocator (a record with flag 2). Bit
    /// 1 + i: it defines the C symbol `handlers[i]`, spelled as the target's
    /// symbol tables spell it.
    ///
    /// An archive member that defines one counts, pulled or not: once the
    /// program is built to call a handler, that call pulls the member in. A
    /// COFF or Mach-O link finds the member through the archive's own table,
    /// so one the table leaves out ends that link with an undefined symbol. A
    /// shared library's handler does not count, it belongs to that library's
    /// own program. An input LLVM cannot read as an object or bitcode says
    /// nothing; lld reports it.
    pub static fn program_attrs(const path:     string,
                                const triple:   string,
                                const handlers: [string]) -> u8 {
        var notes:  [AbiNote]
        var allocs: [AllocNote]
        var out:    u8          = 0
        LinkABI::_scan(path, triple, &notes, &allocs, handlers, &out)
        for *a in allocs {
            if (a->flags & ABI_ALLOC_SETS_GLOBAL) != 0 {
                out |= 1
            }
        }

        return out
    }

    /// The C function `name` as an object of `triple` spells it: Mach-O and
    /// 32-bit x86 COFF put an underscore before a C name.
    pub static fn c_symbol(const triple: string, const name: string) -> string {
        var tt = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
        if tt.isOSBinFormatMachO()
            || (tt.isOSBinFormatCOFF() && tt.getArch() == llvm::Triple::x86) {
            return "_" + name
        }

        return name.copy()
    }

    /// true when the object (or archive) at `path` carries any Kairo ABI
    /// note record: it was compiled from Kairo code, so its link needs the
    /// Kairo library (CompilerInstance::_link_has_kairo). An unreadable path
    /// is false: lld reports it.
    pub static fn carries_note(const path: string, const triple: string) -> bool {
        var notes:  [AbiNote]
        var allocs: [AllocNote]
        var none:   [string]
        var defs:   u8          = 0
        LinkABI::_scan(path, triple, &notes, &allocs, none, &defs)
        return notes.size() > 0 || allocs.size() > 0
    }

    /// An object that inlined System (flag 1) beside one that sets the
    /// global allocator (flag 2): its allocations never reach that
    /// allocator. One error, at the first such pair.
    priv static fn _check_global_allocator(const allocs: [AllocNote], @inout msgs: [LinkMessage]) {
        var setter: isize = -1
        for var i: usize = 0; i < allocs.size(); ++i {
            if (allocs[i].flags & ABI_ALLOC_SETS_GLOBAL) != 0 {
                setter = (i as isize)
                break
            }
        }

        if setter < 0 {
            return
        }

        var *s = &allocs[setter as usize]
        for const *a in allocs {
            if (a->flags & ABI_ALLOC_INLINES_SYSTEM) == 0 {
                continue
            }

            var how = if (a->path == s->path) => (f"{a->path} sets the global allocator, but was")
                      else => f"{s->path} sets the global allocator, but {a->path} was"
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    how.copy() + " compiled without " + alloc_set_macro_name() + ", so its allocations go to System and bypass it; " + f"rebuild {a->path} with --global-allocator-set",
                ),
            )

            return
        }
    }

    /// Appends each well-formed note in `path` to `out`, and each
    /// global-allocator record to `allocs`; sets in `defs` the bit of each
    /// of `handlers` it defines (program_attrs). An unreadable input is
    /// lld's to report, not this check's.
    priv static fn _scan(const path:     string,
                         const triple:   string,
                         @inout out:     [AbiNote],
                         @inout allocs:  [AllocNote],
                         const handlers: [string],
                         @inout defs:    u8) {
        var mb = llvm::MemoryBuffer::getFile( // IsText, RequiresNullTerminator
            llvm::Twine(kairo::sref(path)),
            false,
            false,
        )

        if mb.getError().value() != 0 {
            return
        }

        var ref = LinkABI::_slice(mb.get()->getMemBufferRef(), triple)
        // a thin archive names its members' files, and its reader opens them
        var buf = ref.getBuffer()
        if (buf.starts_with(kairo::sref("!<arch>\n")) || buf.starts_with(kairo::sref("!<thin>\n")))
            && LinkABI::_scan_archive(path, ref, &out, &allocs, handlers, &defs) {
            return
        }

        LinkABI::_scan_buffer(path, ref, &out, &allocs)
        defs |= LinkABI::_defined(ref, handlers)
    }

    /// The bytes a link for `triple` takes from the file `ref`: the target's
    /// slice of a universal Mach-O file, which is an object or an archive of
    /// its own, and all of any other file. Empty when no slice is the
    /// target's: ld64.lld leaves such a file out.
    priv static fn _slice(ref:          llvm::MemoryBufferRef,
                          const triple: string) -> llvm::MemoryBufferRef {
        var buf = ref.getBuffer()
        if (llvm::identify_magic(
            buf,
        ) as llvm::file_magic::Impl) != llvm::file_magic::macho_universal_binary {
            return ref
        }

        var fat = llvm::object::MachOUniversalBinary::create(ref)
        if !(fat as bool) {
            llvm::consumeError(fat.takeError())
            return ref
        }

        var tt  = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
        var cpu = llvm::MachO::getCPUType(tt)
        var sub = llvm::MachO::getCPUSubType(tt)
        if (cpu as bool) && (sub as bool) {
            // the subtype's high byte is flags (arm64e's pointer
            // authentication version), no part of the architecture
            var arch = ~(llvm::MachO::CPU_SUBTYPE_MASK as u32)
            for o in fat.get()->objects() {
                if o.getCPUType() == cpu.get() && (o.getCPUSubType() & arch) == sub.get() {
                    return llvm::MemoryBufferRef(
                        buf.substr(o.getOffset() as usize, o.getSize() as usize),
                        ref.getBufferIdentifier(),
                    )
                }
            }
        }

        llvm::consumeError(cpu.takeError())
        llvm::consumeError(sub.takeError())
        return llvm::MemoryBufferRef(
            llvm::StringRef(),
            ref.getBufferIdentifier(),
        )
    }

    /// _scan_buffer over each member of the archive `ref`, reported under
    /// the archive's `path`. False when LLVM cannot read it as an archive:
    /// the caller scans it whole.
    priv static fn _scan_archive(const path:     string,
                                 ref:            llvm::MemoryBufferRef,
                                 @inout out:     [AbiNote],
                                 @inout allocs:  [AllocNote],
                                 const handlers: [string],
                                 @inout defs:    u8) -> bool {
        var ar = llvm::object::Archive::create(ref)
        if !(ar as bool) {
            llvm::consumeError(ar.takeError())
            return false
        }

        // a success Error typed Error: Error::success() is an ErrorSuccess,
        // which does not convert
        var ok: cxx::std::error_code
        var err                      = llvm::errorCodeToError(ok)
        // LLVM takes a member's size as it is written, and reads a BSD long name
        // ("#1/N") by it. A member that runs past the archive's end, or such a
        // name in a thin archive, which holds none, ends the walk: it is lld's
        // to report. The step to the next member reads the name too, so the
        // loop must leave before it, which a ranged `for` does not. Such a name
        // on the first member crashes in Archive::create, as it does in lld.
        for var it = ar.get()->child_begin(&err); it != ar.get()->child_end(); ++it {
            var c    = *it
            var raw  = c.getRawName()
            var size = c.getSize()
            if !(raw as bool) || !(size as bool) {
                llvm::consumeError(raw.takeError())
                llvm::consumeError(size.takeError())
                break
            }

            var past = c.getDataOffset() + size.get() > (ref.getBufferSize() as u64)
            if ar.get()->isThin() {
                past = raw.get().starts_with(kairo::sref("#1/"))
            }

            if past {
                break
            }

            var cb = c.getMemoryBufferRef()
            if !(cb as bool) {
                llvm::consumeError(cb.takeError())
                continue
            }

            LinkABI::_scan_buffer(path, cb.get(), &out, &allocs)
            // every member asked, never the archive's symbol table: it can
            // leave a member out (bitcode under an ar with no plugin), and
            // LLVM reads its offsets unchecked
            defs |= LinkABI::_defined(cb.get(), handlers)
        }

        // a member past a malformed header is lld's to report
        llvm::consumeError(std::move(err))
        return true
    }

    /// One object's records: its globals' data when it is bitcode, else
    /// its bytes.
    priv static fn _scan_buffer(const path:    string,
                                ref:           llvm::MemoryBufferRef,
                                @inout out:    [AbiNote],
                                @inout allocs: [AllocNote]) {
        var buf = ref.getBuffer()
        if !llvm::isBitcode(buf.bytes_begin(), buf.bytes_end()) {
            LinkABI::_scan_bytes(path, buf, &out, &allocs)
            return
        }

        // loading a module is far dearer than the byte test, and a program
        // can link hundreds of MB of bitcode (LLVM's own archives) with no note
        if !LinkABI::_magic_at_any_bit(buf) {
            return
        }

        var mods = llvm::getBitcodeModuleList(ref)
        if !(mods as bool) {
            llvm::consumeError(mods.takeError())
            return
        }

        for var i: usize = 0; i < mods.get().size(); ++i {
            // ctx outlives the module it owns: declared first, destroyed last
            var ctx: llvm::LLVMContext
            var bm                     = mods.get()[i]
            var m                      = bm.getLazyModule(&ctx, true, false) // ShouldLazyLoadMetadata, IsImporting
            if !(m as bool) {
                llvm::consumeError(m.takeError())
                continue
            }

            // a lazy module has every global's initializer; only function
            // bodies wait for materialization
            var unsafe *mod = m.get().get()
            for var it = mod->global_begin(); it != mod->global_end(); ++it {
                var unsafe *gv = unsafe &*it
                if !gv->hasInitializer() {
                    continue
                }

                var unsafe *cds = llvm::dyn_cast<llvm::ConstantDataSequential>(
                    gv->getInitializer(),
                )

                if cds == &null {
                    continue
                }

                LinkABI::_scan_bytes(
                    path,
                    cds->getRawDataValues(),
                    &out,
                    &allocs,
                )
            }
        }
    }

    /// Bit 1 + i for each `handlers[i]` that the relocatable object or
    /// bitcode `ref` defines with external linkage (weak and hidden count,
    /// a reference does not).
    priv static fn _defined(ref: llvm::MemoryBufferRef, const handlers: [string]) -> u8 {
        // almost no object names one: a byte search before any parse. The
        // string tables of all four formats and of bitcode hold names whole
        var buf   = ref.getBuffer()
        var named = false
        for const *h in handlers {
            named = named || buf.contains(kairo::sref(*h))
        }

        if !named {
            return 0
        }

        // ctx outlives the module read from it: declared first. Passed only
        // for bitcode: given one, LLVM reads the bitcode section of a native
        // object (fat LTO, -fembed-bitcode) in place of its symbol table, and
        // after a relocatable link that section covers some of the inputs
        var ctx: llvm::LLVMContext
        var cx:  unsafe *llvm::LLVMContext = &null
        if llvm::isBitcode(buf.bytes_begin(), buf.bytes_end()) {
            cx = unsafe &ctx
        }

        var sf = llvm::object::SymbolicFile::createSymbolicFile(
            ref,
            llvm::identify_magic(buf),
            cx,
        )

        if !(sf as bool) {
            llvm::consumeError(sf.takeError())
            return 0
        }

        // relocatables and bitcode only: a shared library or an import
        // library's member is another image's
        var unsafe *file = sf.get().get()
        var unsafe *obj  = llvm::dyn_cast<llvm::object::ObjectFile>(file)
        if obj != &null {
            if !obj->isRelocatableObject() {
                return 0
            }
        } else if llvm::dyn_cast<llvm::object::IRObjectFile>(file) == &null {
            return 0
        }

        var unsafe *coff    = llvm::dyn_cast<llvm::object::COFFObjectFile>(file)
        var        out:  u8 = 0
        for s in file->symbols() {
            // one unreadable symbol is an unreadable table, and a damaged ELF
            // header can give it 2^59 entries, each failing here
            var flags = s.getFlags()
            if !(flags as bool) {
                llvm::consumeError(flags.takeError())
                break
            }

            var f     = flags.get()
            var undef = (f & (llvm::object::BasicSymbolRef::SF_Undefined as u32)) != 0
            // a COFF weak external is defined when its default symbol lies in
            // a section, whatever LLVM's flag says: a weak reference's default
            // is the absolute 0
            if coff != &null {
                var unsafe *weak = coff->getCOFFSymbol(s.getRawDataRefImpl()).getWeakExternal()
                if weak != &null {
                    var dflt = coff->getSymbol(weak->TagIndex.value())
                    if !(dflt as bool) {
                        llvm::consumeError(dflt.takeError())
                        continue
                    }

                    undef = dflt.get().getSectionNumber() <= 0
                }
            }

            if undef || (f & (llvm::object::BasicSymbolRef::SF_Global as u32)) == 0 {
                continue
            }

            var name: llvm::SmallString<64>
            var os                          = llvm::raw_svector_ostream(&name)
            var err                         = s.printName(&os)
            if err as bool {
                llvm::consumeError(std::move(err))
                continue
            }

            for var i: usize = 0; i < handlers.size(); ++i {
                if name.str() == kairo::sref(handlers[i]) {
                    out |= (2 as u8) << (i as u8)
                }
            }
        }

        return out
    }

    /// true when `buf` holds the record magic at some bit offset. Bitcode
    /// writes a byte array with no trailing NUL as 8-bit fields packed from
    /// wherever the stream is (CST_CODE_STRING), so the magic's bytes sit 8
    /// bits apart from a bit offset s in 0..7. At s = 0 the stream holds
    /// the magic itself; at any other s the whole bytes between its first
    /// and last are each the high s bits of one magic byte over the low
    /// 8 - s of the next.
    priv static fn _magic_at_any_bit(buf: llvm::StringRef) -> bool {
        var magic = abi_note_magic()
        var m     = magic.size()
        if buf.contains(kairo::sref(magic)) {
            return true
        }

        for var s: u32 = 1; s < 8; ++s {
            var needle: llvm::SmallString<8>
            for var k: usize = 0; k + 1 < m; ++k {
                var lo = ((magic.data()[k]) as u32) >> ((8 as u32) - s)
                var hi = (((magic.data()[k + 1]) as u32) << s) & (255 as u32)
                needle.push_back(((lo | hi) as u8) as c_char)
            }

            if buf.contains(needle.str()) {
                return true
            }
        }

        return false
    }

    /// Appends each well-formed record whose bytes lie in `buf`.
    priv static fn _scan_bytes(const path:    string,
                               buf:           llvm::StringRef,
                               @inout out:    [AbiNote],
                               @inout allocs: [AllocNote]) {
        // Magic, kind, one payload byte: the shortest record (the
        // allocator's); the conventions record has one more.
        var magic = abi_note_magic()
        var m     = magic.size()
        var n     = buf.size()
        if n < m + 2 {
            return
        }

        for var i: usize = 0; i + m + 2 <= n; ++i {
            var at_magic = true
            for var k: usize = 0; k < m; ++k {
                if (buf.bytes_begin()[i + k] as u8) != magic.data()[k] {
                    at_magic = false
                    break
                }
            }

            if !at_magic {
                continue
            }

            var ver  = (buf.bytes_begin()[i + m] as u32)
            var bits = (buf.bytes_begin()[i + m + 1] as u32)
            if ver == ABI_NOTE_KIND_ALLOC {
                if bits == 0 || bits > (ABI_ALLOC_INLINES_SYSTEM | ABI_ALLOC_SETS_GLOBAL) {
                    continue
                }

                var g = AllocNote{}
                g.path  = path.copy()
                g.flags = bits
                allocs.push(g)
                i += m + 1
                continue
            }

            if i + m + 3 > n {
                continue
            }

            var major = (buf.bytes_begin()[i + m + 2] as u32)
            // A record of a version this linker does not know, or bytes that
            // only look like the magic, are not a note.
            var all_bits = call_conv_note_bit(CALL_CONV_PRESERVE_MOST) | call_conv_note_bit(
                CALL_CONV_PRESERVE_ALL,
            ) | call_conv_note_bit(CALL_CONV_PRESERVE_NONE)
            if ver != ABI_NOTE_KIND_CONV || bits == 0 || bits > all_bits || major == 0 {
                continue
            }

            var a = AbiNote{}
            a.path  = path.copy()
            a.bits  = bits
            a.major = major
            out.push(a)
            i += m + 2
        }
    }

    /// The attribute bit `bits`' lowest set bit stands for.
    priv static fn _conv_name(bits: u32) -> string {
        if (bits & call_conv_note_bit(CALL_CONV_PRESERVE_MOST)) != 0 {
            return call_conv_word(CALL_CONV_PRESERVE_MOST)
        }

        if (bits & call_conv_note_bit(CALL_CONV_PRESERVE_ALL)) != 0 {
            return call_conv_word(CALL_CONV_PRESERVE_ALL)
        }

        return call_conv_word(CALL_CONV_PRESERVE_NONE)
    }
}
