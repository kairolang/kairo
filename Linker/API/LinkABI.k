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
///     The same reader answers the driver's questions about an input
///     (facts): is it Kairo code, does it set the global allocator, which
///     handlers does it define and which of the runtime's functions call.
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
ffi "c++" import "llvm/Object/COFF.h"
ffi "c++" import "llvm/Object/IRObjectFile.h"
ffi "c++" import "llvm/Object/IRSymtab.h"
ffi "c++" import "llvm/Object/MachO.h"
ffi "c++" import "llvm/Object/MachOUniversal.h"
ffi "c++" import "llvm/Object/ObjectFile.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "llvm/Support/Error.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "llvm/TextAPI/InterfaceFile.h"
ffi "c++" import "llvm/TextAPI/TextAPIReader.h"
ffi "c++" import "vector"

import API::ArchiveWalk::walk_archive
import API::HostSystem::HostSystem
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
// reader (_scan_bytes). It lives here because the Compiler imports Linker::API,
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

/// What LinkABI::facts looks for in a file of a link for `triple`, as the
/// target's symbol tables spell it (LinkABI::c_symbol). Every name but
/// `entry` holds "kairo_".
pub class InputNames {
    pub var triple:   string
    pub var entry:    string   ///< the program's `main`
    pub var handlers: [string] ///< each handler's function, by its kind
    pub var calls:    [string] ///< functions of the runtime
    pub var mark:     string   ///< what the header of a library with a crash handler defines
}

/// What one file of a link says to the driver (LinkABI::facts).
pub struct InputFacts {
    /// Bit 0: some file of it was compiled setting the global allocator. Bit
    /// 1 + i: it defines `handlers[i]`.
    pub var attrs: u8 = 0
    /// Bit i: it leaves `calls[i]` undefined.
    pub var calls: u64 = 0
    /// The part of `calls` that is an object's own, not an archive's member,
    /// which the linker takes only for a name it lacks.
    pub var own_calls: u64 = 0
    /// The part of `calls` from objects that define `mark`: C++ code that
    /// includes the emitted header of a library with a crash handler.
    pub var host_calls: u64 = 0
    /// The part of `calls` from any other object. A call can be in both.
    pub var plain_calls: u64 = 0
    /// Bit i: it defines `calls[i]`.
    pub var gives: u64 = 0
    /// The part of `gives` that is an object's own, not an archive's member.
    pub var own_gives: u64 = 0
    /// The part of `gives` that a second definition ahead of it can clash
    /// with: an object's own, or that of an archive's member that defines
    /// something outside the runtime too, for which the linker can take it.
    /// Every other member is taken for no name then, unless its archive is
    /// linked whole.
    pub var clashes: u64 = 0
    /// `attrs` and `gives` for what a shared library defines, asked of the
    /// library itself or of its import library.
    pub var lib_attrs: u8   = 0
    pub var lib_gives: u64  = 0
    pub var main:      bool = false ///< Kairo code in it defines `main`
    pub var note:      bool = false ///< it carries an ABI note: compiled from Kairo code
    pub var names:     bool = false ///< it holds "kairo_"
    pub var image:     bool = false ///< a shared library or a program, not for this link to complete
    /// It names files the driver does not find: a linker script that
    /// HostSystem::script_operands does not read, a Mach-O library that
    /// re-exports one Link::reexports lacks, or bitcode whose list of libraries
    /// is damaged.
    pub var opens: bool = false
}

/// The libraries that a file of a link names itself (LinkABI::facts).
pub struct LinkedNames {
    /// Those lld opens when it links the file or, for an archive, the member:
    /// `#pragma comment(lib, "foo")` names one in an ELF object or bitcode.
    pub var libraries: [string]
    /// The install names of those a Mach-O library re-exports, whose symbols lld
    /// takes as the library's own, and the directories for an @rpath in one.
    pub var reexports: [string]
    pub var rpaths:    [string]
}

pub class LinkABI {
    /// Every note in `job`'s inputs; an error in `msgs` when two that use
    /// a calling convention were generated by different LLVM majors. Only
    /// the first disagreement is reported: rebuilding resolves the rest.
    static fn check(const job: LinkJob, @inout msgs: [LinkMessage]) {
        var notes:  [AbiNote]
        var allocs: [AllocNote]
        var paths               = job.objects.copy()
        paths.append(job.lazy_objects.copy())
        for const *o in paths {
            LinkABI::_each_object(
                *o,
                job.target->effective_triple,
                fn (ref: llvm::MemoryBufferRef, member: bool)|*| {
                    LinkABI::_scan_buffer(**o, ref, &*notes, &*allocs)
                },
            )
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

    /// What the file at `path` says to the driver, all of it from one read.
    /// A link can name hundreds of megabytes that hold no Kairo code, so an
    /// object without "kairo_" is searched once and not parsed: every Kairo
    /// object has it in its ABI note's section, and so has every
    /// name in `n` but the entry's, asked of Kairo objects only.
    ///
    /// An archive member that defines a handler counts, pulled or not: once
    /// the program is built to call a handler, that call pulls the member in.
    /// A COFF or Mach-O link finds the member through the archive's own table,
    /// so one the table leaves out ends that link with an undefined symbol.
    ///
    /// What a shared library defines is told apart. Its handler is not the
    /// program's, and decides one thing: a C++ host with no handler and no
    /// Kairo `main` ends its failed checks there (_checks_end_in_library). An
    /// input LLVM cannot read as an object, an import or bitcode says nothing;
    /// lld reports it.
    ///
    /// `named` gets the libraries the file names itself. With `lazy` an object
    /// counts as an archive's member, as lld takes one between --start-lib and
    /// --end-lib.
    pub static fn facts(const path:   string,
                        const n:      InputNames,
                        lazy:         bool,
                        @inout named: LinkedNames) -> InputFacts {
        var out = InputFacts{}
        var got = LinkedNames{}
        LinkABI::_each_object(
            path,
            n.triple,
            fn (ref: llvm::MemoryBufferRef, member: bool)|*| {
                if !member && LinkABI::_script_opens(*path, ref.getBuffer()) {
                    out->opens = true
                }

                if !LinkABI::_named_libraries(ref, &*got) {
                    out->opens = true
                }

                LinkABI::_ask(*path, ref, member || *lazy, *n, &*out)
            },
        )

        named = got
        return out
    }

    /// Adds to `out` what the object or bitcode `ref` says, an archive's
    /// `member` or a file.
    priv static fn _ask(const path: string,
                        ref:        llvm::MemoryBufferRef,
                        member:     bool,
                        const n:    InputNames,
                        @inout out: InputFacts) {
        if !LinkABI::_names_kairo(ref.getBuffer()) {
            return
        }

        out.names = true
        var notes:  [AbiNote]
        var allocs: [AllocNote]
        LinkABI::_scan_buffer(path, ref, &notes, &allocs)
        out.note = out.note || notes.size() > 0 || allocs.size() > 0
        for const *a in allocs {
            if (a->flags & ABI_ALLOC_SETS_GLOBAL) != 0 {
                out.attrs |= 1
            }
        }

        var kind = (llvm::identify_magic(ref.getBuffer()) as llvm::file_magic::Impl)
        out.lib_attrs |= (LinkJob::exports(ref, kind, n.handlers) << 1) as u8
        out.lib_gives |= LinkJob::exports(ref, kind, n.calls)
        LinkABI::_symbols(
            ref,
            member,
            notes.size() > 0 || allocs.size() > 0,
            n,
            &out,
        )
    }

    /// Whether `buf` holds "kairo_". A search for the one byte first is
    /// several times as fast as StringRef's for the word.
    priv static fn _names_kairo(buf: llvm::StringRef) -> bool {
        var word = "kairo_"
        var none = llvm::StringRef::npos
        var at   = buf.find(('k' as u8) as c_char)
        while at != none {
            if buf.substr(at).starts_with(kairo::sref(word)) {
                return true
            }

            at = buf.find(('k' as u8) as c_char, at + 1)
        }

        return false
    }

    /// Adds to `out` the libraries that the object, bitcode or Mach-O library
    /// `ref` names; false when it has a list of them that is damaged. One LLVM
    /// cannot read at all names none: lld reports it.
    priv static fn _named_libraries(ref: llvm::MemoryBufferRef, @inout out: LinkedNames) -> bool {
        var kind = (llvm::identify_magic(ref.getBuffer()) as llvm::file_magic::Impl)
        if kind == llvm::file_magic::bitcode {
            var file = llvm::getBitcodeFileContents(ref)
            if !(file as bool) {
                llvm::consumeError(file.takeError())
                return true
            }

            // The table in the file, when its layout is this LLVM's:
            // readIRSymtab builds one from the whole module, as lld does, when
            // any other build of LLVM wrote it.
            var tab = file.get().Symtab
            if tab.size() >= sizeof(llvm::irsymtab::storage::Header) {
                var unsafe *head = unsafe (tab.data() as unsafe *const llvm::irsymtab::storage::Header)
                if head->Version.value() == (llvm::irsymtab::storage::Header::kCurrentVersion as u32)
                    && head->Modules.Size.value() as usize == file.get().Mods.size() {
                    return LinkABI::_table_libraries(
                        tab,
                        file.get().StrtabForSymtab,
                        head->DependentLibraries.Offset.value() as usize,
                        head->DependentLibraries.Size.value() as usize,
                        &out,
                    )
                }
            }

            var ir = llvm::object::readIRSymtab(ref)
            if !(ir as bool) {
                llvm::consumeError(ir.takeError())
                return true
            }

            var libs = ir.get().TheReader.getDependentLibraries()
            for var i: usize = 0; i < libs.size(); ++i {
                out.libraries.push(LinkABI::_text(libs[i]))
            }

            return true
        }

        // a byte search before each parse: most files name none
        var buf = ref.getBuffer()
        if kind == llvm::file_magic::tapi_file {
            if !buf.contains(kairo::sref("reexported"))
                && !buf.contains(kairo::sref("re-exports")) {
                return true
            }

            var tbd = llvm::MachO::TextAPIReader::get(ref)
            if !(tbd as bool) {
                llvm::consumeError(tbd.takeError())
                return true
            }

            // a stub can hold those of the libraries it re-exports, and the
            // names they define are in `ref` then
            var unsafe *file            = tbd.get().get()
            var        inside: [string]
            for var i: usize = 0; i < file->documents().size(); ++i {
                inside.push(
                    LinkABI::_text(file->documents()[i]->getInstallName()),
                )
            }

            for var i: usize = 0; i < file->reexportedLibraries().size(); ++i {
                var name = LinkABI::_text(
                    file->reexportedLibraries()[i].getInstallName(),
                )

                if !(name in inside) {
                    out.reexports.push(name)
                }
            }

            return true
        }

        var elf = kind == llvm::file_magic::elf_relocatable && buf.contains(kairo::sref(".deplibs"))
        if !elf
            && kind != llvm::file_magic::macho_dynamically_linked_shared_lib
            && kind != llvm::file_magic::macho_dynamically_linked_shared_lib_stub {
            return true
        }

        var of = llvm::object::ObjectFile::createObjectFile(ref)
        if !(of as bool) {
            llvm::consumeError(of.takeError())
            return true
        }

        var unsafe *obj  = of.get().get()
        var unsafe *mach = llvm::dyn_cast<llvm::object::MachOObjectFile>(obj)
        if mach != &null {
            for c in mach->load_commands() {
                if c.C.cmd == (llvm::MachO::LC_REEXPORT_DYLIB as u32) {
                    var at = mach->getDylibIDLoadCommand(c).dylib.name
                    out.reexports.push(
                        LinkABI::_text(llvm::StringRef(unsafe (c.Ptr + at))),
                    )
                } else if c.C.cmd == (llvm::MachO::LC_RPATH as u32) {
                    var at = mach->getRpathCommand(c).path
                    out.rpaths.push(
                        LinkABI::_text(llvm::StringRef(unsafe (c.Ptr + at))),
                    )
                }
            }

            return true
        }

        for s in obj->sections() {
            var name = s.getName()
            if !(name as bool) {
                llvm::consumeError(name.takeError())
                continue
            }

            if name.get() != kairo::sref(".deplibs") {
                continue
            }

            var body = s.getContents()
            if !(body as bool) {
                llvm::consumeError(body.takeError())
                continue
            }

            // strings that each end in a NUL
            var rest = body.get()
            while !rest.empty() {
                var word = rest.substr(0, rest.find((0 as u8) as c_char))
                if !word.empty() {
                    out.libraries.push(LinkABI::_text(word))
                }

                rest = rest.substr(word.size() + 1)
            }
        }

        return true
    }

    /// Adds to `out` the `n` libraries listed at `at` in the symbol table `tab` of
    /// a bitcode file, whose strings are `strs`; false when some of the list lies
    /// outside. LLVM's reader checks no offset of it.
    priv static fn _table_libraries(tab:        llvm::StringRef,
                                    strs:       llvm::StringRef,
                                    at:         usize,
                                    n:          usize,
                                    @inout out: LinkedNames) -> bool {
        var size = sizeof(llvm::irsymtab::storage::Str)
        if n == 0 {
            return true
        }

        if strs.empty() || at > tab.size() || n > (tab.size() - at) / size {
            return false
        }

        var unsafe *rows = unsafe ((tab.data() + at) as unsafe *const llvm::irsymtab::storage::Str)
        for var i: usize = 0; i < n; ++i {
            var from = unsafe (rows[i].Offset.value()) as usize
            var len  = unsafe (rows[i].Size.value()) as usize
            if from > strs.size() || len > strs.size() - from {
                return false
            }

            out.libraries.push(LinkABI::_text(strs.substr(from, len)))
        }

        return true
    }

    priv static fn _text(s: llvm::StringRef) -> string {
        return string::from_bytes_unchecked(
            unsafe ((s.data() as unsafe *const u8) as *const u8),
            s.size(),
        )
    }

    /// Whether `buf`, the bytes of `path`, is the text of a linker script that
    /// names files HostSystem::script_operands does not read: one that includes
    /// another script, or a long one.
    priv static fn _script_opens(const path: string, buf: llvm::StringRef) -> bool {
        if (llvm::identify_magic(buf) as llvm::file_magic::Impl) != llvm::file_magic::unknown {
            return false
        }

        return buf.contains(kairo::sref("INCLUDE "))
            || ((buf.contains(kairo::sref("INPUT")) || buf.contains(kairo::sref("GROUP")))
                && HostSystem::script_operands(path).is_empty())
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

    /// Calls `take` with each object a link for `triple` can take from the file
    /// at `path`: each member of an archive, for which its second argument is
    /// true, or the file. Never by the archive's symbol table: it can leave a
    /// member out (bitcode under an ar with no plugin), and LLVM reads its
    /// offsets unchecked. An unreadable input is lld's to report.
    priv static fn _each_object(const path:   string,
                                const triple: string,
                                take:         fn(llvm::MemoryBufferRef, bool)) {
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
            && walk_archive(
                ref,
                fn (member: llvm::MemoryBufferRef) |*| -> bool {
                    (*take)(member, true)
                    return true
                },
            ) {
            return
        }

        take(ref, false)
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

    /// Adds to `out` the names in `n` that the relocatable object or bitcode
    /// `ref` defines with external linkage (weak and hidden count) or leaves
    /// undefined; of a shared library, only that it is one. `noted`: it carries
    /// an ABI note.
    priv static fn _symbols(ref:        llvm::MemoryBufferRef,
                            member:     bool,
                            noted:      bool,
                            const n:    InputNames,
                            @inout out: InputFacts) {
        // ctx outlives the module read from it: declared first. Passed only
        // for bitcode: given one, LLVM reads the bitcode section of a native
        // object (fat LTO, -fembed-bitcode) in place of its symbol table, and
        // after a relocatable link that section covers some of the inputs
        var buf                            = ref.getBuffer()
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
            return
        }

        var unsafe *file = sf.get().get()
        var unsafe *obj  = llvm::dyn_cast<llvm::object::ObjectFile>(file)
        var unsafe *coff = llvm::dyn_cast<llvm::object::COFFObjectFile>(file)
        // a member of an import library in the long form (dlltool's) is an
        // object: what it defines leads to the library
        var imported = false
        if obj != &null {
            if !obj->isRelocatableObject() {
                out.image = out.image || !member
                return
            }

            for s in obj->sections() {
                if coff == &null {
                    break
                }

                var sect = s.getName()
                if !(sect as bool) {
                    llvm::consumeError(sect.takeError())
                    continue
                }

                imported = imported || sect.get().starts_with(kairo::sref(".idata$"))
            }
        } else if llvm::dyn_cast<llvm::object::IRObjectFile>(file) == &null {
            return
        }

        var calls:  u64 = 0
        var gives:  u64 = 0
        var marked      = false
        var more        = false
        var attrs:  u8  = 0
        var runtime     = LinkABI::c_symbol(n.triple, "kairo_rt_")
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

            if (f & (llvm::object::BasicSymbolRef::SF_Global as u32)) == 0 {
                continue
            }

            var name: llvm::SmallString<64>
            var os                          = llvm::raw_svector_ostream(&name)
            var err                         = s.printName(&os)
            if err as bool {
                llvm::consumeError(std::move(err))
                continue
            }

            var word = name.str()
            if undef {
                var call = LinkJob::bits_of(word, n.calls)
                out.calls |= call
                if !member {
                    out.own_calls |= call
                }

                calls |= call
            } else {
                attrs |= (LinkJob::bits_of(word, n.handlers) << 1) as u8
                out.main = out.main || (noted && word == kairo::sref(n.entry))
                marked   = marked || word == kairo::sref(n.mark)
                var give = LinkJob::bits_of(word, n.calls)
                gives |= give
                more = more || (give == 0 && !word.starts_with(kairo::sref(runtime)))
            }
        }

        if imported {
            out.lib_attrs |= attrs
            out.lib_gives |= gives
            return
        }

        out.attrs |= attrs
        out.gives |= gives
        if !member {
            out.own_gives |= gives
        }

        if !member || more {
            out.clashes |= gives
        }

        if marked {
            out.host_calls |= calls
        } else {
            out.plain_calls |= calls
        }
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
