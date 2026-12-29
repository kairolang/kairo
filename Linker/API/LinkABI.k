/// --- The Kairo Project -------------------------------- API/LinkABI.k --- ///
///
///   Reads each input's ABI note and refuses a link whose objects disagree.
///
///     The note is a section of its own that holds records (the writer is
///     EmitIR::_abi_note). A record is five bytes of magic, 0x7f 'K' 'A' 'B'
///     'I', one byte that says its kind, and the bytes of that kind:
///
///       kind            bytes after it       which objects have it
///       1 conventions   conventions, major   a .k's that defines or calls a
///                                            function with one of them
///       2 allocator     flags                a .k's with a flag to set
///       3 number        number, facts        every .k's, and a C++ object
///                                            that includes a .k: one each;
///                                            and a C++ object that includes a
///                                            header --emit-headers wrote: one
///                                            for each number and facts of its
///                                            headers
///
///       conventions  1 preserve_most, 2 preserve_all, 4 preserve_none
///       major        the LLVM major of the code generator
///       flags        1 compiled without __KAIRO_GLOBAL_ALLOCATOR_SET__, so
///                      its Global is System, inlined
///                    2 it sets the global allocator (strong kairo_global_*)
///       number       KAIRO_ABI_NUMBER of the compiler
///       facts        1 the object is a .k's
///                    2 it is a C++ object that includes a .k
///                    4 an allocator record goes with this one
///                    8 compiled with __KAIRO_OOM_HANDLER_SET__, or without
///                      the builtins: no call of oom_retry in it is taken
///                      never to return. A header's text has settled this, so
///                      its record says it of the run that wrote the header
///                   16 the record is of a header --emit-headers wrote. By
///                      itself it makes no object Kairo code: the link takes
///                      the Kairo library for a .k, not for such a header
///
///     No byte of a record is 0. A record with a 0 in it, one that the
///     section's end cuts short, and a section without a record are damage,
///     and the object is refused. A reader skips a kind it does not know and
///     ignores a bit of `facts` it does not know, so what is in the table
///     never changes: a new fact is a new bit there or a new kind.
///
///     Two Kairo objects of a link must have one number. An object without
///     one was built before there was one, and is refused beside an object
///     that has it. What shows such an object to be Kairo's is its allocator
///     record or the object cache's (ObjectCache::record). An object `ld -r`
///     made holds the records of all its parts, which must agree as well: in
///     it, bit 4 of `facts` tells the allocator records of the parts with a
///     number from one of a part without. Bit 8 holds for it when each of its
///     number records has it and it has no part without a number.
///
///     A shared library may offer a C interface alone, whatever Kairo objects
///     are inside it. It is compared when its Kairo code and the program's are
///     mixed, which the names of the finished program tell (_add_mixed).
///
///     An object with flag 1 linked with one with flag 2 (the same one too)
///     allocates around the program's allocator: refused, naming the object
///     to rebuild.
///
///     The allocator and number records count only inside the note's section,
///     and the object cache's only inside its own: a program embedded in an
///     object as data has records too, and they say nothing of the object.
///     A conventions record counts wherever its bytes are, but not in debug
///     information, which no search reads (_searched).
///
///     LLVM documents these calling conventions as unstable across releases,
///     so two objects that use any of them must come from one LLVM major.
///     An object with no conventions record (C, C++, or Kairo code that uses
///     none) is never part of that comparison.
///
///     The same reader answers the driver's questions about an input
///     (facts): is it Kairo code, does it set the global allocator, which
///     handlers does it define and which of the runtime's functions call.
///
///     Bitcode (clang's -flto, `kcc -c -emit-llvm`) packs a record's bytes
///     at whatever bit offset the stream is at, so a bitcode object, or
///     bitcode member of an archive, is loaded and each global's constant
///     data scanned instead, with the global's section as the section.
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
ffi "c++" import "llvm/ADT/StringExtras.h"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/ADT/StringSet.h"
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
ffi "c++" import "llvm/Object/Wasm.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "llvm/Support/Error.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "llvm/TextAPI/InterfaceFile.h"
ffi "c++" import "llvm/TextAPI/TextAPIReader.h"
ffi "c++" import "vector"

import API::ArchiveWalk::walk_archive
import API::FS::LinkFS
import API::HostSystem::HostSystem
import API::LinkDiag::{
    LinkDiag,
    LinkMessage,
    LinkSeverity,
}
import API::LinkJob::LinkJob
import API::Text::LinkText
import API::Toolchain::Toolchain
import std
import std::c_char

// --- The record's payload --------------------------------------------------
// One definition for the writer (the compiler's EmitIR::_abi_note) and the
// reader (_scan). It lives here because the Compiler imports Linker::API,
// never the reverse. A generated linker script (ImageScript) names the
// section to drop it.

/// The ELF and COFF section the record sits in. A C identifier, so no
/// `.note` prefix makes ELF give it note semantics it does not have.
pub fn abi_note_section_name() -> string {
    return "__kairo_abi"
}

/// What the name of every record's symbol holds (LowerTargets::abi_note_symbol
/// and its neighbours): how a bitcode object shows it has one.
pub fn abi_note_symbol_stem() -> string {
    return "kairo_abi"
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
pub
const ABI_NOTE_KIND_NUMBER: u32 = 3

/// The Kairo ABI an object is built for, 1 to 255. Two objects link only when
/// their numbers are equal; how far apart two numbers are says nothing. 1 is
/// the ABI of the first compiler that records a number.
///
/// The commit that changes one of these raises it by one, and commits that
/// land together raise it once:
///
///   - the layout of a builtin type, or the rule that lays out a type
///   - whether a record is written as an aggregate, or a field with an
///     initializer
///   - the panic result
///   - the panic type ids
///   - a symbol name
///   - a calling convention
///   - a table the runtime reads from an object
pub
const KAIRO_ABI_NUMBER: u32 = 1

/// The bits of the number record's `facts` (the header's table).
pub
const ABI_FACT_KAIRO: u32 = 1
pub
const ABI_FACT_HOST: u32 = 2
pub
const ABI_FACT_ALLOC: u32 = 4
pub
const ABI_FACT_OOM_SET: u32 = 8
pub
const ABI_FACT_HEADER: u32 = 16

/// The first line of the record the object cache leaves in an object
/// (ObjectCache::record), without its newline.
pub fn cache_record_magic() -> string {
    return "kairo-cache-record"
}

/// The word that starts that record's line with KAIRO_ABI_NUMBER, the line
/// after the schema's.
pub fn cache_record_abi_key() -> string {
    return "abi "
}

/// Whether `name`, as LLVM's object readers spell it, is a section that
/// record sits in: ELF's, Mach-O's or COFF's (ObjectCache::record_text).
pub fn is_cache_record_section(name: llvm::StringRef) -> bool {
    return name == kairo::sref(".kairo.cache")
        || name == kairo::sref("__cache")
        || name == kairo::sref(".kcache")
}

/// The macro every Kairo file of a program that sets its global allocator
/// is compiled with (the compiler's LowerTargets::global_alloc_set_macro
/// forwards here): this file's message names it as the fix
pub fn alloc_set_macro_name() -> string {
    return "__KAIRO_GLOBAL_ALLOCATOR_SET__"
}

/// The pre-0.3.3 spelling of alloc_set_macro_name: a user's -D of it still
/// counts, and the compiler defines it beside the new one until the
/// builtin tests only the new name.
pub fn alloc_set_macro_legacy_name() -> string {
    return "__KAIRO_GLOBAL_ALLOCATOR_SET"
}

/// The macro every Kairo file of a program with an `@handler(oom)` is compiled
/// with (the compiler's LowerTargets::handler_set_macro forwards here): this
/// file's message names it as the fix
pub fn oom_set_macro_name() -> string {
    return "__KAIRO_OOM_HANDLER_SET__"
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
    var path:   string
    var bits:   u32    = 0
    var major:  u32    = 0
    var member: usize  = 0     ///< of AbiRecords::taken, from 1; 0 for none
    var open:   bool   = false ///< the link can lack it (LinkABI::_is_open)
}

/// One global-allocator record found in one input.
pub struct AllocNote {
    var path:   string
    var flags:  u32    = 0
    var member: usize  = 0     ///< as AbiNote::member
    var open:   bool   = false ///< as AbiNote::open
}

/// What one object, or one member of a static library, says of the Kairo ABI
/// it was built for. An object `ld -r` made says it once per part.
pub class AbiUnit {
    pub var name:      string ///< the path, or `lib.a(member)`
    pub var built:     bool   = false ///< this run compiled it (LinkJob::built)
    pub var low:       u32    = 0 ///< the lowest number in it, 0 for none
    pub var high:      u32    = 0 ///< the highest
    pub var allocs:    usize  = 0 ///< global-allocator records
    pub var numbered:  usize  = 0 ///< those a number record says go with it
    pub var old_cache: bool   = false ///< an object cache record with no number
    pub var damaged:   bool   = false ///< a record in the note's section is
    pub var no_oom:    bool   = false ///< a number record without ABI_FACT_OOM_SET
    pub var header:    bool   = false ///< one of those is an emitted header's
    pub var retries:   bool   = false ///< it names oom_retry and may take it never to return
    pub var member:    usize  = 0 ///< as AbiNote::member
    pub var open:      bool   = false ///< as AbiNote::open
    pub var shared:    bool   = false ///< a shared library, compared with the link's objects alone
    pub var mixed:     bool   = true ///< false for one whose Kairo code runs apart from the program's (_add_mixed)
    pub var notices:   bool   = false ///< it has the section of rt/mimalloc.c's licence text

    fn add(self, number: u32) {
        if self.low == 0 || number < self.low {
            self.low = number
        }

        if number > self.high {
            self.high = number
        }
    }

    /// Whether a compiler that writes no number built it, or a part of it.
    /// Such a part shows as an allocator record no number goes with. A linker
    /// drops the records of a compiler that does not mark them as retained, and
    /// leaves a shared library with the runtime's licence text alone. One without
    /// that text either is taken for a library of another language.
    fn has_old(const self) -> bool {
        return self.old_cache
            || self.allocs > self.numbered
            || (self.shared && self.notices && self.high == 0)
    }

    fn is_kairo(const self) -> bool {
        return self.damaged || self.high > 0 || self.has_old()
    }

    /// Whether it is a unit of the link: a Kairo object, or one with no record
    /// that _check_retries marks.
    fn is_unit(const self) -> bool {
        return self.is_kairo() || self.retries
    }
}

/// Every record found in the inputs scanned so far, in their order.
pub struct AbiRecords {
    var built:  bool          = false ///< what is scanned next is this run's own
    var kairo:  bool          = false ///< the note's section of one held a record but a header's
    var of_k:   bool          = false ///< a number record says it is a .k's
    var notes:  [AbiNote]
    var allocs: [AllocNote]
    var units:  [AbiUnit] ///< AbiUnit::is_unit, and the shared libraries _add_shared adds
    var taken:  [TakenMember] ///< of the archives, C ones too
    var files:  [string] ///< the archives `taken` is from
    var oom:    bool          = false ///< LinkJob::oom_define
    /// With `oom`, the refusal of the first ELF shared library found that may
    /// run on past oom_retry (_check_retries). Objects say so in
    /// AbiUnit::retries.
    var unready: string
}

/// An archive's member that the linker's list has. Members of one name have the
/// same `line`, the list's first for that name, and `lines`, how many it has.
struct TakenMember {
    var line:  string
    var lines: usize    = 0
    var says:  [string]     ///< what its units, allocs, notes and oom_retry say, one text each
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
    pub var note:      bool = false ///< Kairo code, or C++ code that includes a .k: a record of the ABI note but a header's
    pub var retries:   bool = false ///< a global symbol of it names oom_retry (LinkJob::names_retry)
    pub var archive:   bool = false ///< it is an archive
    pub var names:     bool = false ///< it holds "kairo_" outside its debug information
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
    /// Before the link: an error in `msgs` when two objects that are in it for
    /// certain disagree (_judge). What an archive's members and the lazy
    /// objects say decides only when the linker takes them, which it alone
    /// knows, and what a shared library says when the program is mixed with it
    /// (_add_mixed). Returns what such a disagreement is, else "": with one, the
    /// link must list the files it takes, for check_taken.
    pub static fn check(const job: LinkJob, @inout msgs: [LinkMessage]) -> string {
        var sure    = AbiRecords{}
        var all     = AbiRecords{}
        var *triple = &job.target->effective_triple
        var remaps  = LinkABI::_remaps(job)
        sure.oom = job.oom_define
        all.oom  = job.oom_define
        for const *o in job.given_files() {
            var path = o->copy()
            sure.built = path in job.built
            all.built  = sure.built
            LinkABI::_each_object(
                path,
                *triple,
                fn (ref: llvm::MemoryBufferRef, member: bool)|*| {
                    if !member {
                        LinkABI::_add_shared(*path, ref, &*all)
                    }

                    if !LinkABI::_is_compared(*job, *path, ref) {
                        return
                    }

                    if member || *remaps {
                        LinkABI::_scan_buffer(
                            *path,
                            member,
                            ref,
                            LinkABI::_searched(ref),
                            &*all,
                        )
                    } else {
                        LinkABI::_scan_buffer(
                            *path,
                            false,
                            ref,
                            LinkABI::_searched(ref),
                            &*sure,
                        )
                    }
                },
            )
        }

        if !LinkABI::_judge(sure, true, &msgs) {
            return ""
        }

        LinkABI::_scan_lazy(job, [], &all)
        all.notes.append(std::move(sure.notes))
        all.allocs.append(std::move(sure.allocs))
        all.units.append(std::move(sure.units))
        var found: [LinkMessage]
        if LinkABI::_judge(all, true, &found) {
            return ""
        }

        return found[0].text.copy()
    }

    /// After a link that check asked to list its files: an error in `msgs` when
    /// two of the objects it took disagree. Only when those it took for certain
    /// agree, a warning when one that `list` leaves open does not (_is_open).
    /// `list` holds the linker's lines (Link::_files_taken) and is not empty.
    /// `image` is the file the link wrote, "" when it failed.
    static fn check_taken(const job:   LinkJob,
                          const image: string,
                          const list:  [string],
                          @inout msgs: [LinkMessage]) {
        var r      = AbiRecords{}
        var remaps = LinkABI::_remaps(job)
        for const *o in job.given_files() {
            r.built = *o in job.built
            LinkABI::_scan(job, *o, remaps, list, &r)
        }

        LinkABI::_scan_lazy(job, list, &r)
        for *u in r.units {
            u->open = LinkABI::_is_open(r.taken, u->member, 0)
        }

        for *a in r.allocs {
            a->open = LinkABI::_is_open(r.taken, a->member, 1)
        }

        for *n in r.notes {
            n->open = LinkABI::_is_open(r.taken, n->member, 2)
        }

        if !image.is_empty() {
            LinkABI::_add_mixed(image, job.target->effective_triple, list, &r)
        }

        if !LinkABI::_judge(r, false, &msgs) {
            return
        }

        var found: [LinkMessage]
        LinkABI::_judge(r, true, &found)
        for const *m in found {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    f"the linker's list does not tell two members of one name apart, so this link is not refused: {m->text}",
                ),
            )
        }
    }

    /// Whether raw linker words have ELF's lld open another file in place of one
    /// that is named. Only its list then says which files are in the link.
    priv static fn _remaps(const job: LinkJob) -> bool {
        for const *w in job.opts->ld_flags {
            if w->starts_with("--remap-inputs") {
                return true
            }
        }

        return false
    }

    /// Whether `ref`, the file at `path` or a member of it, is compared. One
    /// that is no input of the command line can be a file the link only reads,
    /// as the program of -bundle_loader, or a shared library that offers a C
    /// interface alone: of those only an object is.
    priv static fn _is_compared(const job:  LinkJob,
                                const path: string,
                                ref:        llvm::MemoryBufferRef) -> bool {
        return LinkJob::is_object(
            llvm::identify_magic(ref.getBuffer()) as llvm::file_magic::Impl,
        )
            || path in job.objects
    }

    /// Whether the link can lack what taken[member - 1] says in its records of
    /// `kind`, an index into TakenMember::says: the members of its name that say
    /// something else are enough for every line the list has of that name.
    /// `member` 0, an object that is no archive's, is in the link.
    priv static fn _is_open(const taken: [TakenMember], member: usize, kind: usize) -> bool {
        if member == 0 {
            return false
        }

        var *t            = &taken[member - 1]
        var others: usize = 0
        for const *o in taken {
            if o->line == t->line && o->says[kind] != t->says[kind] {
                others += 1
            }
        }

        return others >= t->lines
    }

    /// The records of the objects that `job` names beside its inputs, those in
    /// `list` (_scan). This run's own come last: of two that disagree a message
    /// names the command line's first.
    priv static fn _scan_lazy(const job: LinkJob, const list: [string], @inout r: AbiRecords) {
        r.built = false
        for const *o in job.named_files {
            LinkABI::_scan(job, *o, true, list, &r)
        }

        r.built = true
        // the MinGW driver is given them as one archive
        if Toolchain::is_mingw(job.target->effective_triple) && !job.lazy_archive.is_empty() {
            LinkABI::_scan(job, job.lazy_archive, false, list, &r)
            return
        }

        for const *o in job.lazy_objects {
            LinkABI::_scan(job, *o, true, list, &r)
        }
    }

    /// False with an error in `msgs` when two objects of `r` were built for
    /// different Kairo ABIs, else when one that inlined System is linked with
    /// one that sets the global allocator, or when two that use a calling
    /// convention were generated by different LLVM majors. Only the first
    /// disagreement of a kind is reported: rebuilding resolves the rest. Without
    /// `open` the records marked so say nothing.
    priv static fn _judge(const r: AbiRecords, open: bool, @inout msgs: [LinkMessage]) -> bool {
        if !LinkABI::_check_number(r.units, open, &msgs) {
            return false
        }

        var agree = LinkABI::_check_global_allocator(r.allocs, open, &msgs)
        agree = LinkABI::_check_oom(r, open, &msgs) && agree
        var at = r.notes.size() // of the first that counts
        for var i: usize = 0; i < r.notes.size(); ++i {
            var *n = &r.notes[i]
            if n->open && !open {
                continue
            }

            if at == r.notes.size() {
                at = i
            }

            var *first = &r.notes[at]
            if n->major == first->major {
                continue
            }

            // The convention both use, if one is shared; else the first's.
            var both = first->bits & n->bits
            var nm = LinkABI::_conv_name(
                if (both != 0) => (both) else => first->bits,
            )

            msgs.push(
                LinkDiag::abi(
                    f"'@{nm}' is used by {first->path} (LLVM {first->major}) and {n->path} (LLVM {n->major}); " + "this calling convention is not stable across LLVM versions; rebuild both",
                ),
            )

            return false
        }

        return agree
    }

    /// What the file at `path` says to the driver, all of it from one read.
    /// A link can name hundreds of megabytes that hold no Kairo code, so of an
    /// object without "kairo_" no symbol is read: every Kairo object has it in
    /// its ABI note's section, and so has every name in `n` but the entry's,
    /// asked of Kairo objects only.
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

                var parts = LinkABI::_searched(ref)
                if !LinkABI::_named_libraries(ref, parts, &*got) {
                    out->opens = true
                }

                out->archive = out->archive || member
                LinkABI::_ask(*path, ref, parts, member || *lazy, *n, &*out)
            },
        )

        named = got
        return out
    }

    /// Adds to `out` what the object or bitcode `ref` says, an archive's
    /// `member` or a file. `parts` is _searched's answer for it
    priv static fn _ask(const path:  string,
                        ref:         llvm::MemoryBufferRef,
                        const parts: [llvm::StringRef],
                        member:      bool,
                        const n:     InputNames,
                        @inout out:  InputFacts) {
        if !LinkABI::_holds(parts, "kairo_") {
            return
        }

        out.names = true
        var r = AbiRecords{}
        LinkABI::_scan_buffer(path, false, ref, parts, &r)
        out.note = out.note || r.kairo
        for const *a in r.allocs {
            if (a->flags & ABI_ALLOC_SETS_GLOBAL) != 0 {
                out.attrs |= 1
            }
        }

        var kind = (llvm::identify_magic(ref.getBuffer()) as llvm::file_magic::Impl)
        out.lib_attrs |= (LinkJob::exports(ref, kind, n.handlers, &out.retries) << 1) as u8
        out.lib_gives |= LinkJob::exports(ref, kind, n.calls, &out.retries)
        // any record is not enough: a C++ object that includes a .k has a
        // number, and its `main` is not Kairo's
        LinkABI::_symbols(
            ref,
            member,
            r.of_k || !r.notes.is_empty() || !r.allocs.is_empty(),
            n,
            &out,
        )
    }

    /// The stretches of `ref` that a search for a record or a name reads: a
    /// native object without its debug information, which is most of a -g object
    /// and holds neither, and without the relocations of that. The whole of any
    /// other file, and of an object with sections that do not read well: past
    /// the end of the file, or on top of a debug section
    priv static fn _searched(ref: llvm::MemoryBufferRef) -> [llvm::StringRef] {
        var buf  = ref.getBuffer()
        var kind = (llvm::identify_magic(buf) as llvm::file_magic::Impl)
        if !LinkJob::is_object(kind) || kind == llvm::file_magic::bitcode {
            return [buf]
        }

        var obj = llvm::object::ObjectFile::createObjectFile(ref)
        if !(obj as bool) {
            llvm::consumeError(obj.takeError())
            return [buf]
        }

        var debug: [(usize, usize)] // where each starts and ends
        var rest:  [(usize, usize)]
        for s in obj.get()->sections() {
            var data = s.getContents()
            if !(data as bool) {
                llvm::consumeError(data.takeError())
                return [buf]
            }

            if data.get().empty() {
                continue
            }

            var skip = s.isDebugSection()
            var name = s.getName()
            if name as bool {
                skip = skip
                    || name.get().starts_with(kairo::sref(".rela.debug"))
                    || name.get().starts_with(kairo::sref(".rel.debug"))
            } else {
                llvm::consumeError(name.takeError())
            }

            var at = unsafe (data.get().bytes_begin() - buf.bytes_begin()) as usize
            if skip {
                debug.push((at, at + data.get().size()))
            } else {
                rest.push((at, at + data.get().size()))
            }
        }

        debug.sort_by(
            fn (a: *const (usize, usize), b: *const (usize, usize)) || -> Ordering = a->0 <=> b->0,
        )

        var out: [llvm::StringRef]
        var at:  usize             = 0
        for const *d in debug {
            if d->0 < at {
                return [buf]
            }

            for const *r in rest {
                if r->0 < d->1 && d->0 < r->1 {
                    return [buf]
                }
            }

            out.push(buf.slice(at, d->0))
            at = d->1
        }

        out.push(buf.substr(at))
        return out
    }

    /// Whether one of `parts` holds `word`. A search for its first byte alone
    /// is several times as fast as StringRef's for the word
    priv static fn _holds(const parts: [llvm::StringRef], const word: string) -> bool {
        var first = word.data()[0] as c_char
        for const *p in parts {
            var at = p->find(first)
            while at != llvm::StringRef::npos {
                if p->substr(at).starts_with(kairo::sref(word)) {
                    return true
                }

                at = p->find(first, at + 1)
            }
        }

        return false
    }

    /// Adds to `out` the libraries that the object, bitcode or Mach-O library
    /// `ref` names; false when it has a list of them that is damaged. One LLVM
    /// cannot read at all names none: lld reports it. `parts` is _searched's
    /// answer for it
    priv static fn _named_libraries(ref:         llvm::MemoryBufferRef,
                                    const parts: [llvm::StringRef],
                                    @inout out:  LinkedNames) -> bool {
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

        var elf = kind == llvm::file_magic::elf_relocatable && LinkABI::_holds(parts, ".deplibs")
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

    /// One Kairo ABI number in every Kairo object of the link; false with one
    /// error for the first object that breaks it. `units` are compared as
    /// neighbours, so the two named are as close in the link as they can be:
    /// the program's own object rather than the library's. The shared libraries
    /// come after the objects, each beside the last object, when there is one.
    priv static fn _check_number(const units: [AbiUnit],
                                 open:        bool,
                                 @inout msgs: [LinkMessage]) -> bool {
        var last = units.size() // the one before, of those that count
        var n    = units.size()
        for var at: usize = 0; at < 2 * n; ++at {
            var i  = at % n
            var *u = &units[i]
            // one with no record has no number; it is there for _check_oom
            if u->shared != (at >= n) || !u->mixed || (u->open && !open) || !u->is_kairo() {
                continue
            }

            if u->shared && last == n {
                break
            }

            var text = ""
            if u->damaged {
                text = f"{u->name} has a damaged Kairo ABI record; rebuild it"
            } else if u->low != u->high {
                text = f"{u->name} holds objects built for Kairo ABI {u->low} and for Kairo ABI {u->high}; rebuild them with one compiler"
            } else if u->high > 0 && u->has_old() {
                text = f"{u->name} holds an object built by a Kairo compiler that records no ABI number and one for Kairo ABI {u->high}; rebuild them with one compiler"
            } else if last < n && units[last].high != u->high {
                // the lower number is the older object; none is 0
                var *p = &units[last]
                text = if (p->high < u->high) => (LinkABI::_two_numbers(*p, *u))
                       else => LinkABI::_two_numbers(*u, *p)
            }

            if !text.is_empty() {
                msgs.push(LinkDiag::abi(text))
                return false
            }

            if !u->shared {
                last = i
            }
        }

        return true
    }

    /// The message for `low` beside `high`, which has the higher number. What
    /// this run compiled is "this compiler": its object is a temporary file,
    /// and only another compiler changes its number.
    priv static fn _two_numbers(const low: AbiUnit, const high: AbiUnit) -> string {
        if low.built {
            return f"this compiler builds for Kairo ABI {low.high}, but {high.name} was built for Kairo ABI {high.high}; use the compiler that built {high.name}"
        }

        var was = if (low.high == 0) => ("built by a Kairo compiler that records no ABI number")
                  else => f"built for Kairo ABI {low.high}"
        if high.built {
            return f"{low.name} was {was}, but this compiler builds for Kairo ABI {high.high}; rebuild {low.name} with this compiler"
        }

        return f"{low.name} was {was}, but {high.name} for Kairo ABI {high.high}; rebuild {low.name} with the compiler that built {high.name}"
    }

    /// An object that inlined System (flag 1) beside one that sets the
    /// global allocator (flag 2): its allocations never reach that
    /// allocator. One error, at the first such pair.
    priv static fn _check_global_allocator(const allocs: [AllocNote],
                                           open:         bool,
                                           @inout msgs:  [LinkMessage]) -> bool {
        var setter: isize = -1
        for var i: usize = 0; i < allocs.size(); ++i {
            if (allocs[i].flags & ABI_ALLOC_SETS_GLOBAL) != 0 && (open || !allocs[i].open) {
                setter = (i as isize)
                break
            }
        }

        if setter < 0 {
            return true
        }

        var *s = &allocs[setter as usize]
        for const *a in allocs {
            if (a->flags & ABI_ALLOC_INLINES_SYSTEM) == 0 || (a->open && !open) {
                continue
            }

            var how = if (a->path == s->path) => (f"{a->path} sets the global allocator, but was")
                      else => f"{s->path} sets the global allocator, but {a->path} was"
            msgs.push(
                LinkDiag::abi(
                    how.copy() + " compiled without " + alloc_set_macro_name() + ", so its allocations go to System and bypass it; " + f"rebuild {a->path} with --global-allocator-set",
                ),
            )

            return false
        }

        return true
    }

    /// False with an error in `msgs` when the program's oom handler can ask a
    /// Kairo object or ELF shared library of `r` for a retry it was not built
    /// to get (_check_retries). Without `open` a unit the link can lack says
    /// nothing; that is asked of oom_retry alone, not of its number (_is_open).
    priv static fn _check_oom(const r: AbiRecords, open: bool, @inout msgs: [LinkMessage]) -> bool {
        var text = r.unready.copy()
        for const *u in r.units {
            if text.is_empty()
                && u->retries
                && (open || !LinkABI::_is_open(r.taken, u->member, 3)) {
                text = LinkABI::_oom_refusal(u->name, *u)
            }
        }

        if text.is_empty() {
            return true
        }

        msgs.push(LinkDiag::abi(std::move(text)))
        return false
    }

    /// The message for `name`, which uses oom_retry, by what the records of `u`
    /// say of it. With none, the link only knows that no record says it was
    /// compiled with the define.
    priv static fn _oom_refusal(const name: string, const u: AbiUnit) -> string {
        var need = oom_set_macro_name()
        var lead = f"the program is built to call an '@handler(oom)' ({need}), but {name}"
        var risk = "so a retry the handler asks for there runs into undefined code"
        // the header's text decides, whatever compiles the file that includes it
        if u.header {
            return f"{lead} includes a header of --emit-headers written without that define, {risk}; write the headers again with --emit-headers and -D{need}, then compile {name} again with -D{need}"
        }

        if u.no_oom {
            // a shared library or an `ld -r` object says this for every part in it
            return f"{lead} was compiled without that define, {risk}; rebuild {name} with -D{need}, and any object linked into it too"
        }

        return f"{lead} uses oom_retry and has no Kairo ABI record that says it was compiled with that define: an object of an older compiler has none, nor has one with such a compiler's header, or one that gets a header of --emit-headers only through a C++20 module; rebuild {name} with -D{need}, and if it uses headers of --emit-headers, write them again with this compiler and -D{need} and include one in {name} itself"
    }

    /// Appends the records of each object in `path` to `r` (_is_compared). Of an
    /// archive's members and of a `lazy` object only those that `list` says the
    /// linker took (_taken); an empty list has everything, a shared library too.
    priv static fn _scan(const job:  LinkJob,
                         const path: string,
                         lazy:       bool,
                         const list: [string],
                         @inout r:   AbiRecords) {
        // named twice, an archive still has each member once (_is_open counts them)
        for const *f in r.files {
            if LinkABI::_same_file(*f, path) {
                return
            }
        }

        r.oom = job.oom_define
        LinkABI::_each_object(
            path,
            job.target->effective_triple,
            fn (ref: llvm::MemoryBufferRef, member: bool)|*| {
                if !member && list->is_empty() {
                    LinkABI::_add_shared(*path, ref, &*r)
                }

                if !LinkABI::_is_compared(*job, *path, ref) {
                    return
                }

                var t = TakenMember{}
                if (member || *lazy) && !list->is_empty() {
                    t = LinkABI::_taken(*path, member, ref, *list)
                    if t.lines == 0 {
                        return
                    }
                }

                var units  = r->units.size()
                var allocs = r->allocs.size()
                var notes  = r->notes.size()
                LinkABI::_scan_buffer(
                    *path,
                    member,
                    ref,
                    LinkABI::_searched(ref),
                    &*r,
                )

                if !member || t.lines == 0 {
                    return
                }

                var id      = r->taken.size() + 1
                var says    = ""
                var retries = false
                for var i = units; i < r->units.size(); ++i {
                    var *u = &r->units[i]
                    u->member = id
                    says += f"{u->low} {u->high} {u->has_old()} {u->damaged};"
                    retries = retries || u->retries
                }

                t.says.push(says)
                says = ""
                for var i = allocs; i < r->allocs.size(); ++i {
                    r->allocs[i].member = id
                    says += f"{r->allocs[i].flags};"
                }

                t.says.push(says)
                says = ""
                for var i = notes; i < r->notes.size(); ++i {
                    r->notes[i].member = id
                    says += f"{r->notes[i].major};"
                }

                t.says.push(says)
                t.says.push(f"{retries}")
                r->taken.push(t)
                if !(*path in r->files) {
                    r->files.push(path->copy())
                }
            },
        )
    }

    /// The first line by which `list`, those of a linker that lists the files it
    /// takes, has the object `path` or its `member` `ref`, and how many do. ELF's,
    /// Mach-O's and wasm's lld prints `dir/lib.a(x.o)`, with the directory as it
    /// found the library, so the files are compared and not their names. COFF's
    /// prints `lld-link: Loaded lib.a(x.o) for symbol`, no directory, and a thin
    /// archive's member as a file: two members that have both names in common
    /// have the same lines. It prints `lld-link: Reading x.o` with a lazy
    /// object's path as the command line gave it when it is offered, and a second
    /// time when it is taken.
    priv static fn _taken(const path: string,
                          member:     bool,
                          ref:        llvm::MemoryBufferRef,
                          const list: [string]) -> TakenMember {
        var out   = TakenMember{}
        var id    = LinkABI::_member_name(ref)
        var base  = LinkFS::filename(id)
        var coff  = f"Loaded {LinkFS::filename(path)}({base}) for "
        var thin  = f"{base} for "
        var tails = [f"({id})", f"({base})"]
        var read  = f": Reading {path}"
        var reads = 0
        for const *line in list {
            var hit = false
            if !member {
                if line->ends_with(read) {
                    reads += 1
                }

                hit = reads == 2 || LinkABI::_same_file(*line, path)
            } else {
                hit = coff in *line
                    || (": Loaded " in *line
                        && (f"/{thin}" in *line || f"\\{thin}" in *line || f" {thin}" in *line)
                        && LinkABI::_is_thin(path))
                for const *t in tails {
                    hit = hit
                        || (line->ends_with(*t)
                            && LinkABI::_same_file(
                                LinkText::slice(
                                    *line,
                                    0,
                                    line->size() - t->size(),
                                ),
                                path,
                            ))
                }
            }

            if !hit {
                continue
            }

            out.lines += 1
            if out.lines == 1 {
                out.line = line->copy()
            }

            if !member {
                break
            }
        }

        return out
    }

    priv static fn _same_file(const a: string, const b: string) -> bool {
        return a == b
            || llvm::sys::fs::equivalent(
                llvm::Twine(kairo::sref(a)),
                llvm::Twine(kairo::sref(b)),
            )
    }

    /// Whether the archive at `path` only names its members' files. Of these alone
    /// lld-link can list a member as a file, without the archive's name.
    priv static fn _is_thin(const path: string) -> bool {
        var mb = llvm::MemoryBuffer::getFile( // IsText, RequiresNullTerminator
            llvm::Twine(kairo::sref(path)),
            false,
            false,
        )

        return mb.getError().value() == 0
            && mb.get()->getBuffer().starts_with(kairo::sref("!<thin>\n"))
    }

    /// The name of the archive's member `ref`. It is any bytes: the checked
    /// constructor would end the link at one that is not UTF-8.
    priv static fn _member_name(ref: llvm::MemoryBufferRef) -> string {
        return LinkABI::_text(ref.getBufferIdentifier())
    }

    /// Calls `take` with each object a link for `triple` can take from the file
    /// at `path`: each member of an archive, for which its second argument is
    /// true, or the file. Never by the archive's symbol table: it can leave a
    /// member out (bitcode under an ar with no plugin), and LLVM reads its
    /// offsets unchecked. An unreadable input is lld's to report.
    priv static fn _each_object(const path:   string,
                                const triple: string,
                                take:         fn(llvm::MemoryBufferRef, bool)) {
        // the terminator: LLVM reads a Mach-O name to its NUL, past the end of a
        // mapped file whose last page a string table fills
        var mb = llvm::MemoryBuffer::getFile( // IsText, RequiresNullTerminator
            llvm::Twine(kairo::sref(path)),
            false,
            true,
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

    /// One object's records. With `member` it is one of the archive `path`,
    /// else `path` itself. `parts` is _searched's answer for it
    priv static fn _scan_buffer(const path:  string,
                                member:      bool,
                                ref:         llvm::MemoryBufferRef,
                                const parts: [llvm::StringRef],
                                @inout r:    AbiRecords) {
        var u      = AbiUnit{}
        var buf    = ref.getBuffer()
        var notes  = r.notes.size()
        var allocs = r.allocs.size()
        // a member's name is made only for the few that have a record
        finally {
            if member {
                for var i = notes; i < r.notes.size(); ++i {
                    r.notes[i].path = f"{path}({LinkABI::_member_name(ref)})"
                }

                for var i = allocs; i < r.allocs.size(); ++i {
                    r.allocs[i].path = f"{path}({LinkABI::_member_name(ref)})"
                }
            }
        }

        if !llvm::isBitcode(buf.bytes_begin(), buf.bytes_end()) {
            for const *p in parts {
                LinkABI::_scan_records(path, *p, true, false, &r, &u)
            }

            LinkABI::_scan_sections(path, ref, &r, &u)
            LinkABI::_check_retries(path, member, ref, parts, &u, &r)
            // the numbers of a shared library are _add_shared's
            if !LinkJob::is_shared(
                llvm::identify_magic(buf) as llvm::file_magic::Impl,
            ) {
                LinkABI::_add_unit(path, member, ref, &u, &r)
            }

            return
        }

        var mods = llvm::getBitcodeModuleList(ref)
        if !(mods as bool) {
            llvm::consumeError(mods.takeError())
            return
        }

        for var i: usize = 0; i < mods.get().size(); ++i {
            // Loading a module is far dearer than a look at its global names,
            // and a program can link hundreds of MB of bitcode with no record.
            if !mods.get()[i].getStrtab().contains(
                kairo::sref(abi_note_symbol_stem()),
            ) {
                continue
            }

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

                LinkABI::_scan_records(
                    path,
                    cds->getRawDataValues(),
                    true,
                    LinkABI::_is_note_section(gv->getSection()),
                    &r,
                    &u,
                )
            }
        }

        // The object cache's record is no global of the module, and its bytes
        // are bit packed: not read, so an old bitcode object is known by its
        // global-allocator record alone.
        LinkABI::_check_retries(path, member, ref, parts, &u, &r)
        LinkABI::_add_unit(path, member, ref, &u, &r)
    }

    /// Says whether `ref`, of which `u` is what it says, is compiled without the
    /// oom handler's define and may run on past a call of oom_retry. One with no
    /// number record counts as compiled without it. The answer is in
    /// `u.retries` for an object, in `r.unready` for a shared library, which
    /// is no unit. A Mach-O library or a DLL calls its own; an ELF shared
    /// library only one its dynamic symbols name.
    priv static fn _check_retries(const path:  string,
                                  member:      bool,
                                  ref:         llvm::MemoryBufferRef,
                                  const parts: [llvm::StringRef],
                                  @inout u:    AbiUnit,
                                  @inout r:    AbiRecords) {
        if !r.oom
            || !(u.no_oom || u.high == 0 || u.has_old())
            || !LinkABI::_holds(parts, "oom_retry") {
            return
        }

        var seen = InputFacts{}
        var kind = (llvm::identify_magic(ref.getBuffer()) as llvm::file_magic::Impl)
        if kind == llvm::file_magic::elf_shared_object {
            LinkJob::exports(ref, kind, [], &seen.retries)
            if seen.retries && r.unready.is_empty() {
                r.unready = LinkABI::_oom_refusal(path, u)
            }
        } else if LinkJob::is_object(kind) {
            LinkABI::_symbols(ref, member, false, InputNames{}, &seen)
            u.retries = seen.retries
        }
    }

    /// Adds `u`, what the object `ref` says (_scan_buffer), when it is a
    /// unit of the link.
    priv static fn _add_unit(const path: string,
                             member:     bool,
                             ref:        llvm::MemoryBufferRef,
                             @inout u:   AbiUnit,
                             @inout r:   AbiRecords) {
        if !u.is_unit() {
            return
        }

        u.name = if (member) => (f"{path}({LinkABI::_member_name(ref)})") else => path.copy()
        u.built = r.built
        r.units.push(u)
    }

    /// Whether `ref` is a shared library whose names an image's symbol table
    /// tells apart from its own. A DLL's are in the image's import table.
    priv static fn _is_dylib(ref: llvm::MemoryBufferRef) -> bool {
        var kind = llvm::identify_magic(ref.getBuffer()) as llvm::file_magic::Impl
        return kind == llvm::file_magic::elf_shared_object
            || kind == llvm::file_magic::macho_dynamically_linked_shared_lib
    }

    /// Adds what `ref`, the file at `path`, says of its numbers when it is a
    /// shared library with Kairo code.
    priv static fn _add_shared(const path: string,
                               ref:        llvm::MemoryBufferRef,
                               @inout r:   AbiRecords) {
        if !LinkABI::_is_dylib(ref) {
            return
        }

        var u    = AbiUnit{}
        var rest = AbiRecords{}
        u.shared = true
        LinkABI::_scan_sections(path, ref, &rest, &u)
        LinkABI::_add_unit(path, false, ref, &u, &r)
    }

    /// Adds the shared libraries in `list` to `r`, with whether the Kairo code of
    /// each is mixed with that of `image`, the file the link wrote. `image` is
    /// read only when the number of one of them differs.
    priv static fn _add_mixed(const image:  string,
                              const triple: string,
                              const list:   [string],
                              @inout r:     AbiRecords) {
        var libs:  [string]                  // in the order the loader searches them
        var before          = r.units.size()
        r.built = false
        for const *line in list {
            LinkABI::_each_object(
                *line,
                triple,
                fn (ref: llvm::MemoryBufferRef, member: bool)|*| {
                    if !member && LinkABI::_is_dylib(ref) && !(**line in *libs) {
                        libs->push((*line)->copy())
                        LinkABI::_add_shared(**line, ref, &*r)
                    }
                },
            )
        }

        var none: [LinkMessage]
        if r.units.size() == before || LinkABI::_check_number(r.units, true, &none) {
            return
        }

        var self_name          = ""
        var needs:    [string]
        var known = LinkABI::_loader_names(image, triple, &self_name, &needs)
        // An ELF image names each library that it loads itself, and a weak reference
        // alone loads none. One that only another library loads is not compared. A
        // Mach-O image can take a name through a library that re-exports the one it
        // comes from.
        var exact = HostSystem::lib_needs(image).ok
        var wants = llvm::StringSet<llvm::MallocAllocator>()
        var shows = llvm::StringSet<llvm::MallocAllocator>()
        LinkABI::_each_kairo_name(
            image,
            triple,
            fn (name: llvm::StringRef, lacks: bool, open: bool)|*| {
                if lacks {
                    wants->insert(name)
                } else {
                    shows->insert(name)
                }
            },
        )

        for const *lib in libs {
            // the linker can leave out one that the image takes no name from
            var loaded = !known || LinkABI::_is_loaded(needs, *lib, triple)
            var mixed  = false
            var own    = false
            LinkABI::_each_kairo_name(
                *lib,
                triple,
                fn (name: llvm::StringRef, lacks: bool, open: bool)|*| {
                    if lacks || (*exact && !*loaded) {
                        return
                    }

                    // the image takes the name from the first library that has it
                    *mixed = wants->erase(name) || *mixed
                    // the library's own uses of the name go to the image's, a copy
                    // of the library's variable among them
                    *mixed = *mixed || (*loaded && open && shows->contains(name))
                    *own   = *own || LinkABI::_is_library_name(name)
                },
            )

            for *u in r.units {
                if u->shared && u->name == *lib {
                    // With no number, the marks are the runtime's, which a C++ library
                    // on Kairo's heap has too. The code of namespace kairo that a Kairo
                    // library carries tells it apart, unless it hides that code.
                    u->mixed = mixed && (own || u->high > 0 || u->damaged)
                }
            }
        }
    }

    /// The names by which a loader knows the image at `path` (`own`) and the
    /// libraries it opens for it. False when the file has none to read.
    priv static fn _loader_names(const path:   string,
                                 const triple: string,
                                 @inout own:   string,
                                 @inout needs: [string]) -> bool {
        var elf = HostSystem::lib_needs(path)
        if elf.ok {
            own = elf.soname.copy()
            needs.append(std::move(elf.needed))
            return true
        }

        var found = false
        LinkABI::_each_object(
            path,
            triple,
            fn (ref: llvm::MemoryBufferRef, member: bool)|*| {
                *found = LinkABI::_dylib_names(ref, &*own, &*needs)
            },
        )

        return found
    }

    /// _loader_names of the Mach-O image `ref`.
    priv static fn _dylib_names(ref:          llvm::MemoryBufferRef,
                                @inout own:   string,
                                @inout needs: [string]) -> bool {
        var of = llvm::object::ObjectFile::createObjectFile(ref)
        if !(of as bool) {
            llvm::consumeError(of.takeError())
            return false
        }

        var unsafe *mach = llvm::dyn_cast<llvm::object::MachOObjectFile>(
            of.get().get(),
        )

        if mach == &null {
            return false
        }

        for c in mach->load_commands() {
            var id = c.C.cmd == (llvm::MachO::LC_ID_DYLIB as u32)
            if !id
                && c.C.cmd != (llvm::MachO::LC_LOAD_DYLIB as u32)
                && c.C.cmd != (llvm::MachO::LC_LOAD_WEAK_DYLIB as u32)
                && c.C.cmd != (llvm::MachO::LC_REEXPORT_DYLIB as u32) {
                continue
            }

            var at   = mach->getDylibIDLoadCommand(c).dylib.name
            var name = LinkABI::_text(llvm::StringRef(unsafe (c.Ptr + at)))
            if id {
                own = name
            } else {
                needs.push(name)
            }
        }

        return true
    }

    /// Whether the library at `path` is one of `needs`. An ELF library with no
    /// name of its own goes by its path, or by its file's name when -l found it.
    priv static fn _is_loaded(const needs:  [string],
                              const path:   string,
                              const triple: string) -> bool {
        if path in needs || LinkFS::filename(path) in needs {
            return true
        }

        var own            = ""
        var rest: [string]
        return LinkABI::_loader_names(path, triple, &own, &rest) && own in needs
    }

    /// LinkJob::each_global for the Kairo names of the image at `path`.
    priv static fn _each_kairo_name(const path:   string,
                                    const triple: string,
                                    take:         fn(llvm::StringRef, bool, bool)) {
        LinkABI::_each_object(
            path,
            triple,
            fn (ref: llvm::MemoryBufferRef, member: bool)|*| {
                LinkABI::_kairo_names(ref, *take)
            },
        )
    }

    /// _each_kairo_name of the image `ref`.
    priv static fn _kairo_names(ref: llvm::MemoryBufferRef, take: fn(llvm::StringRef, bool, bool)) {
        var of = llvm::object::ObjectFile::createObjectFile(ref)
        if !(of as bool) {
            llvm::consumeError(of.takeError())
            return
        }

        var unsafe *obj = of.get().get()
        LinkJob::each_global(
            obj,
            fn (name: llvm::StringRef, lacks: bool, open: bool)|*| {
                if LinkABI::_is_kairo_name(name) {
                    (*take)(name, lacks, open)
                }
            },
        )
    }

    /// Whether `name`, a mangled one, is of namespace kairo: library code.
    priv static fn _is_library_name(name: llvm::StringRef) -> bool {
        var at = name.find(kairo::sref("5kairo"))
        // a digit before it makes it a longer name that starts with kairo
        while at != llvm::StringRef::npos && at > 0 && llvm::isDigit(name.data()[at - 1]) {
            at = name.find(kairo::sref("5kairo"), at + 1)
        }

        return at != llvm::StringRef::npos
    }

    /// Whether `name`, as an image's symbol table spells it, can be a Kairo
    /// function's or variable's: a mangled name that is not the C++ runtime's.
    /// One of C++ code reads the same.
    priv static fn _is_kairo_name(name: llvm::StringRef) -> bool {
        var s = name
        if !s.consume_front(kairo::sref("__Z")) && !s.consume_front(kairo::sref("_Z")) {
            return false
        }

        // operator new and delete
        for const *word in ["nw", "na", "dl", "da"] {
            if s.starts_with(kairo::sref(*word)) {
                return false
            }
        }

        if s.starts_with(kairo::sref("Th"))
            || s.starts_with(kairo::sref("Tv"))
            || s.starts_with(kairo::sref("Tc")) {
            // a thunk: the offsets, then the function
            s = s.ltrim(kairo::sref("Tchvnr0123456789_"))
        } else if s.starts_with(kairo::sref("T")) || s.starts_with(kairo::sref("G")) {
            // a vtable, type info or guard, then what it is of; the runtime has
            // the type info of a builtin type and of a pointer to one
            if s.size() < 2 {
                return false
            }

            s = s.drop_front(2)
            var of = s.ltrim(kairo::sref("PK"))
            if of.starts_with(kairo::sref("D")) || (!of.empty() && llvm::isLower(of.front())) {
                return false
            }
        }

        // what is local to a function, a nested name and its qualifiers
        s = s.ltrim(kairo::sref("Z"))
        if s.consume_front(kairo::sref("N")) {
            s = s.ltrim(kairo::sref("rVKRO"))
        }

        // std, its abbreviations among them
        return !s.starts_with(kairo::sref("S"))
            && !s.starts_with(kairo::sref("10__cxxabiv1"))
            && !s.starts_with(kairo::sref("9__gnu_cxx"))
    }

    /// What the native object `ref` says of itself: the note's section and the
    /// object cache's, one of each per part of an object `ld -r` made. Bytes
    /// that are no object (a linker script, an import library's member) say
    /// nothing.
    priv static fn _scan_sections(const path: string,
                                  ref:        llvm::MemoryBufferRef,
                                  @inout r:   AbiRecords,
                                  @inout u:   AbiUnit) {
        var obj = llvm::object::ObjectFile::createObjectFile(ref)
        if !(obj as bool) {
            llvm::consumeError(obj.takeError())
            return
        }

        // A wasm object has one data section; its segments keep the names.
        var unsafe *wasm = llvm::dyn_cast<llvm::object::WasmObjectFile>(
            obj.get().get(),
        )

        if wasm != &null {
            for s in wasm->dataSegments() {
                if LinkABI::_is_note_section(s.Data.Name) {
                    LinkABI::_scan_records(
                        path,
                        llvm::toStringRef(s.Data.Content),
                        false,
                        true,
                        &r,
                        &u,
                    )
                }
            }

            return
        }

        // a linked PE file's section header holds eight bytes of a name
        var pe = (llvm::identify_magic(
            ref.getBuffer(),
        ) as llvm::file_magic::Impl) == llvm::file_magic::pecoff_executable
        var sec = abi_note_section_name()
        for s in obj.get()->sections() {
            var name = s.getName()
            if !(name as bool) {
                llvm::consumeError(name.takeError())
                continue
            }

            u.notices = u.notices
                || name.get() == kairo::sref(".kairo.notices")
                || name.get() == kairo::sref("__kairo_notices")
            var note = LinkABI::_is_note_section(name.get())
                || (pe && name.get() == kairo::sref(sec).take_front(8))
            if !note && !is_cache_record_section(name.get()) {
                continue
            }

            var data = s.getContents()
            if !(data as bool) {
                llvm::consumeError(data.takeError())
                continue
            }

            if note {
                LinkABI::_scan_records(path, data.get(), false, true, &r, &u)
            } else {
                LinkABI::_scan_cache_records(data.get(), &u)
            }
        }
    }

    /// Whether `name` is the ABI note's section: alone as an object reader
    /// spells it, or after its Mach-O segment as a global's section.
    priv static fn _is_note_section(name: llvm::StringRef) -> bool {
        var sec = abi_note_section_name()
        var s   = kairo::sref(sec)
        return name == s || (name.ends_with(s) && name.starts_with(kairo::sref("__DATA,")))
    }

    /// The object cache's records in `buf`, its section (ObjectCache::record):
    /// one per part of an object `ld -r` made. The magic's line, the schema's
    /// and right after it the ABI number's, which an older compiler's lacks.
    priv static fn _scan_cache_records(buf: llvm::StringRef, @inout u: AbiUnit) {
        var head = cache_record_magic() + "\n"
        var key  = cache_record_abi_key()
        var rest = buf
        while rest.contains(kairo::sref(head)) {
            rest = rest.split(kairo::sref(head)).second.split(kairo::sref("\n")).second
            var number: u32 = 0
            if rest.consume_front(kairo::sref(key))
                && !rest.consumeInteger(10, &number)
                && number > 0 {
                u.add(number)
            } else {
                u.old_cache = true
            }
        }
    }

    /// Every well-formed record whose bytes lie in `buf`. With `conv` the
    /// conventions records are added to `r`. With `note`, `buf` is data of the
    /// note's section, so the others are the object's own: the allocator
    /// records are added to `r`, and `u` counts both.
    priv static fn _scan_records(const path: string,
                                 buf:        llvm::StringRef,
                                 conv:       bool,
                                 note:       bool,
                                 @inout r:   AbiRecords,
                                 @inout u:   AbiUnit) {
        var magic = abi_note_magic()
        var all_bits = call_conv_note_bit(CALL_CONV_PRESERVE_MOST) | call_conv_note_bit(
            CALL_CONV_PRESERVE_ALL,
        ) | call_conv_note_bit(CALL_CONV_PRESERVE_NONE)
        if note && !buf.empty() && !buf.contains(kairo::sref(magic)) {
            u.damaged = true
        }

        var rest = buf
        while rest.contains(kairo::sref(magic)) {
            rest = rest.split(kairo::sref(magic)).second
            // the kind and the two bytes after it, 0 past the end
            var b: [u32; 3] = [0, 0, 0]
            for var k: usize = 0; k < 3 && k < rest.size(); ++k {
                b[k] = (rest.bytes_begin()[k] as u32)
            }

            var kind        = b[0]
            var bits        = b[1]
            var conv_record = kind == ABI_NOTE_KIND_CONV
            var number      = kind == ABI_NOTE_KIND_NUMBER
            var wide        = conv_record || number
            if rest.empty()
                || ((wide || kind == ABI_NOTE_KIND_ALLOC) && bits == 0)
                || (wide && b[2] == 0) {
                u.damaged = u.damaged || note
                continue
            }

            // A record of a kind this linker does not know, or bytes that
            // only look like the magic, are not a note.
            if conv_record && bits <= all_bits {
                r.kairo = r.kairo || note
                if conv {
                    var a = AbiNote{}
                    a.path  = path.copy()
                    a.bits  = bits
                    a.major = b[2]
                    r.notes.push(a)
                }
            } else if note && number {
                r.kairo = r.kairo || (b[2] & ABI_FACT_HEADER) == 0
                r.of_k  = r.of_k || (b[2] & ABI_FACT_KAIRO) != 0
                u.add(bits)
                u.no_oom = u.no_oom || (b[2] & ABI_FACT_OOM_SET) == 0
                u.header = u.header
                    || (b[2] & (ABI_FACT_OOM_SET | ABI_FACT_HEADER)) == ABI_FACT_HEADER
                if (b[2] & ABI_FACT_ALLOC) != 0 {
                    u.numbered += 1
                }
            } else if note && kind == ABI_NOTE_KIND_ALLOC {
                // counted whatever its flags: has_old compares the two counts
                r.kairo = true
                u.allocs += 1
                if bits <= (ABI_ALLOC_INLINES_SYSTEM | ABI_ALLOC_SETS_GLOBAL) {
                    var g = AllocNote{}
                    g.path  = path.copy()
                    g.flags = bits
                    r.allocs.push(g)
                }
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
            out.retries = out.retries || LinkJob::names_retry(word)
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
