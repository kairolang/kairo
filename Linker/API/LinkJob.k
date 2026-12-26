/// --- The Kairo Project -------------------------------- API/LinkJob.k --- ///
///
///   LinkJob: one link request, borrowing the driver's typed options.
///
///   It borrows the driver's TargetOptions and LinkerOptions instead of copying
///   them into a parallel config: the options are already typed, and a second
///   copy is a second place for a flag to be forgotten.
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
ffi "c++" import "llvm/ADT/Twine.h"
ffi "c++" import "llvm/BinaryFormat/Magic.h"
ffi "c++" import "llvm/Object/COFF.h"
ffi "c++" import "llvm/Object/ELFObjectFile.h"
ffi "c++" import "llvm/Object/MachOUniversal.h"
ffi "c++" import "llvm/Object/ObjectFile.h"
ffi "c++" import "llvm/Support/Error.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "vector"

import API::ArchiveWalk::walk_archive
import Config::Linker::LinkerOptions
import Config::Target::TargetOptions
import std
import std::c_char

pub class LinkJob {
    pub var target:  *TargetOptions
    pub var opts:    *LinkerOptions
    pub var objects: [string]       ///< objects and archives, link order
    /// The ones of `objects` this run compiled; LinkABI::check names them
    /// as the compiler's rather than by a temporary path.
    pub var built: [string]
    /// Objects linked like archive members: only for what is still undefined
    /// (lld's --start-lib/--end-lib). The Kairo library (kairo --kairo-lib)
    /// is linked this way, so a run's own copy of builtin wins and an unused
    /// std module costs nothing. After `objects`, or ahead of the first of
    /// `runtime_libs` among them (push_inputs).
    pub var lazy_objects: [string]
    /// The files of `objects` that are shared libraries with functions of the
    /// Kairo runtime, or linker scripts that name one, when the program must run
    /// on its own and not on theirs: it defines a `@handler`, sets the global
    /// allocator, or calls the runtime's checks from an archive. The driver names
    /// them (_settle_runtime).
    pub var runtime_libs: [string]
    /// The same objects as one archive, for a linker with no --start-lib
    /// (MinGW); "" when there is none.
    pub var lazy_archive: string
    /// Symbols to resolve though no input names one, as the target's objects
    /// spell them (LinkABI::c_symbol). One of `lazy_objects` must define
    /// each: ld64.lld and lld-link refuse a name nothing defines. That object
    /// joins the link, unless one of `objects` defines the symbol too. None
    /// on UEFI, where the start code installs the fault vectors, nor on wasm,
    /// which delivers no signals.
    pub var undefined: [string]
    pub var output:    string
    pub var threads:   u32      = 0 ///< lld --threads; 0 = lld's default
    /// off, thin or full (CompilerInvocation::lto_mode): whether the Kairo
    /// objects are bitcode, and so whether lld gets the LTO level
    pub var lto:       string = "off"
    pub var opt_level: i32    = 0 ///< the -O level the objects were compiled at; lld's LTO must match it
    pub var opt_max:   bool   = false ///< -O4: the linker's own optimizations too
    /// -O4 with full LTO: a class whose vtable no native object or shared
    /// library can see counts as whole-program, for devirtualization. Off
    /// for a shared library, --export-dynamic, --emit-headers and -fno-rtti
    /// (lld's check of the native vtables needs their type info).
    pub var whole_program_vtables: bool = false
    /// lld's ThinLTO cache, for the bitcode of a thin LTO link and for
    /// bitcode archives (the vendored LLVM's lld libraries are, so a program
    /// that links lld ThinLTO-compiled all of it at every link). Cached per
    /// module by content; "" for none.
    pub var lto_cache_dir:  string = ""
    pub var kld_path:       string         ///< out-of-process fallback; "" disables it
    pub var out_of_process: bool   = false ///< force kld even when in-process is healthy
    /// lld's stderr goes to LinkResult::stderr_text as lld wrote it, not
    /// through LinkDiag::parse. Build-system probes (meson's `cc -Wl,-v`)
    /// match on the program prefix ("ld64.lld: ") that parsing drops.
    pub var verbatim_stderr: bool = false
    /// Files the plan wrote for lld to read (a generated linker script);
    /// removed once the link has run.
    pub var temp_files: [string]
    /// The program calls an `@handler(oom)` that can ask for a retry: LinkABI::check
    /// refuses Kairo code compiled to take oom_retry never to return.
    pub var oom_define: bool = false
    /// Read before the link (LinkABI::check), and none of them in `objects`: the
    /// files that raw linker words name by their paths, and every other one of
    /// Link::named_files, which may not be in the link (Link::list_named).
    pub var raw_files:   [string]
    pub var named_files: [string]
    /// Filled by the plan, read after the link (Link::execute): the shared
    /// libraries this link takes from outside the sysroot, and the sysroot's
    /// glibc ("floor" mode only; "" otherwise), which their GLIBC_ version
    /// needs are checked against.
    /// Filled by the plan of a UEFI link whose arch has no COFF objects
    /// (RISC-V, LoongArch): the ELF image lld writes, which the link then
    /// rewrites into `output` as PE32+ (EfiImage). "" otherwise.
    pub var efi_elf: string
    /// Filled by the plan of a raw-binary --image link (flat, boot-sector):
    /// the ELF lld writes, which the link then cuts into `output`
    /// (FlatImage). "" otherwise.
    pub var flat_elf:    string
    pub var host_shared: [string]
    pub var glibc_floor: string

    pub fn LinkJob(self, target: *TargetOptions, opts: *LinkerOptions) {
        self.target = target
        self.opts   = opts
    }

    /// Once per path: two inputs that share an import both emit its object
    /// to the same place.
    pub fn add_object(self, const path: string) {
        for *o in self.objects {
            if *o == path {
                return
            }
        }

        self.objects.push(path.copy())
    }

    /// add_object of an object this run compiled.
    pub fn add_built(self, const path: string) {
        self.add_object(path)
        self.built.push(path.copy())
    }

    /// The files that are in the link whatever it needs, an archive for the
    /// members it takes.
    fn given_files(const self) -> [string] {
        var out = self.objects.copy()
        out.append(self.raw_files.copy())
        return out
    }

    /// Appends the inputs in link order: `objects`, then `lazies` between the
    /// linker's words `start` and `end` ("" for a linker that takes an
    /// archive).
    ///
    /// The lazy objects go ahead of the first of `runtime_libs`. If they came
    /// behind it, that library would answer for every symbol of the runtime: the
    /// program would run on the library's copy, and its own `@handler`s would
    /// never be called. The plain objects written after that library go ahead
    /// of the lazy ones, which take nothing an object defines; an object's
    /// definition wins over a shared library's from any place. Archives and
    /// shared libraries never change places: the first of them to define a
    /// symbol is the one the program gets.
    ///
    /// The cost is an archive behind that library with a runtime copy of its
    /// own (a member linked with -r): the lazy objects define those symbols
    /// first, and lld reports the member's as duplicates. The driver names no
    /// library then: the written order stands, and the member's copy serves the
    /// program.
    ///
    /// A linker script that names such a library goes with it. A shared library
    /// that comes as a raw linker word (`ld_flags`) is not seen here and keeps its
    /// place.
    pub fn push_inputs(const self,
                       const lazies: [string],
                       const start:  string,
                       const end:    string,
                       @inout argv:  [string]) {
        if lazies.is_empty() {
            for const *obj in self.objects {
                argv.push(obj->copy())
            }

            return
        }

        var rest: [string] // from the first library with a runtime on
        for const *obj in self.objects {
            var ahead = if (rest.is_empty()) => (!(*obj in self.runtime_libs))
                        else => LinkJob::_holds_object(*obj)
            if ahead {
                argv.push(obj->copy())
            } else {
                rest.push(obj->copy())
            }
        }

        if !start.is_empty() {
            argv.push(start.copy())
        }

        for const *obj in lazies {
            argv.push(obj->copy())
        }

        if !end.is_empty() {
            argv.push(end.copy())
        }

        for const *obj in rest {
            argv.push(obj->copy())
        }
    }

    /// Whether the file at `path` is an object, by its content. An unreadable
    /// file counts as one: one of a plan (-###) is not built yet, and any other
    /// is lld's to report.
    priv static fn _holds_object(const path: string) -> bool {
        var mb = llvm::MemoryBuffer::getFile( // IsText, RequiresNullTerminator
            llvm::Twine(kairo::sref(path)),
            false,
            false,
        )

        if mb.getError().value() != 0 {
            return true
        }

        var ref = mb.get()->getMemBufferRef()
        var kind = (llvm::identify_magic(ref.getBuffer()) as llvm::file_magic::Impl)
        if kind == llvm::file_magic::macho_universal_binary {
            var fat = llvm::object::MachOUniversalBinary::create(ref)
            if !(fat as bool) {
                llvm::consumeError(fat.takeError())
                return false
            }

            // one file holds one kind of image, so the first slice tells
            for o in fat.get()->objects() {
                kind = (llvm::identify_magic(
                    ref.getBuffer().substr(
                        o.getOffset() as usize,
                        o.getSize() as usize,
                    ),
                ) as llvm::file_magic::Impl)
                break
            }
        }

        return LinkJob::is_object(kind)
    }

    /// An object or bitcode: a file whose code the link completes.
    pub static fn is_object(kind: llvm::file_magic::Impl) -> bool {
        return kind == llvm::file_magic::elf_relocatable
            || kind == llvm::file_magic::macho_object
            || kind == llvm::file_magic::coff_object
            || kind == llvm::file_magic::wasm_object
            || kind == llvm::file_magic::bitcode
    }

    /// A shared library, or a file that stands for one.
    pub static fn is_shared(kind: llvm::file_magic::Impl) -> bool {
        return kind == llvm::file_magic::elf_shared_object
            || kind == llvm::file_magic::coff_import_library
            || kind == llvm::file_magic::macho_dynamically_linked_shared_lib
            || kind == llvm::file_magic::macho_dynamically_linked_shared_lib_stub
            || kind == llvm::file_magic::tapi_file
            || kind == llvm::file_magic::pecoff_executable
    }

    /// Bit i when `ref`, a file of `kind`, is a shared library that defines
    /// `names[i]` for the images that link it, or stands for one. A reference to
    /// it, or the name in a string or in debug information, is no definition.
    /// `retries` is set when the dynamic symbols of an ELF one name oom_retry
    /// (names_retry): a call of it there may be bound to the program's.
    pub static fn exports(ref:            llvm::MemoryBufferRef,
                          kind:           llvm::file_magic::Impl,
                          const names:    [string],
                          @inout retries: bool) -> u64 {
        var elf   = kind == llvm::file_magic::elf_shared_object
        var dll   = kind == llvm::file_magic::pecoff_executable
        var table = elf || dll || kind == llvm::file_magic::macho_dynamically_linked_shared_lib
        if !LinkJob::is_shared(kind) {
            return 0
        }

        // The string tables hold names whole: a byte search before the parse.
        // Not in a DLL, which spells a 32-bit x86 name without its underscore.
        var held: u64 = 0
        for var i: usize = 0; i < names.size() && !dll; ++i {
            if ref.getBuffer().contains(kairo::sref(names[i])) {
                held |= (1 as u64) << (i as u64)
            }
        }

        // a member of an import library and a .tbd list exports only
        if !table || (held == 0 && !dll && !(elf && LinkJob::names_retry(ref.getBuffer()))) {
            return held
        }

        var of = llvm::object::ObjectFile::createObjectFile(ref)
        if !(of as bool) {
            llvm::consumeError(of.takeError())
            return 0
        }

        var unsafe *obj = of.get().get()
        if dll {
            var unsafe *coff = llvm::dyn_cast<llvm::object::COFFObjectFile>(obj)
            return if (coff == &null) => 0 as u64
                   else => LinkJob::_dll_exports(coff, ref.getBuffer(), names)
        }

        var out:   u64  = 0
        var calls: bool = false
        LinkJob::each_global(
            obj,
            fn (name: llvm::StringRef, lacks: bool, open: bool)|*| {
                *calls = *calls || LinkJob::names_retry(name)
                if !lacks {
                    *out |= LinkJob::bits_of(name, *names)
                }
            },
        )

        retries = retries || (elf && calls)
        return out
    }

    /// Calls `take` with each name that the program or shared library `obj` shows
    /// to other images, and with two facts of it. `lacks`: the image leaves it
    /// undefined. `open`: the loader can bind the image's own uses of it to the
    /// definition of another image, which it does for ELF's default visibility and
    /// for a weak definition of Mach-O's.
    pub static fn each_global(obj:  unsafe *llvm::object::ObjectFile,
                              take: fn(llvm::StringRef, bool, bool)) {
        var elf = llvm::dyn_cast<llvm::object::ELFObjectFileBase>(obj) != &null
        var it  = llvm::object::symbol_iterator(obj->symbol_begin())
        var end = llvm::object::symbol_iterator(obj->symbol_end())
        if elf {
            // .symtab is gone from a stripped library, and lists hidden names
            var dyn = llvm::cast<llvm::object::ELFObjectFileBase>(obj)->getDynamicSymbolIterators()
            it = llvm::object::symbol_iterator(
                llvm::object::SymbolRef((*dyn.begin()).getRawDataRefImpl(), obj),
            )

            end = llvm::object::symbol_iterator(
                llvm::object::SymbolRef((*dyn.end()).getRawDataRefImpl(), obj),
            )
        }

        for ; it != end; ++it {
            var s = *it
            // one unreadable symbol is an unreadable table
            var flags = s.getFlags()
            if !(flags as bool) {
                llvm::consumeError(flags.takeError())
                break
            }

            var word = s.getName()
            if !(word as bool) {
                llvm::consumeError(word.takeError())
                continue
            }

            var f = flags.get()
            if (f & (llvm::object::BasicSymbolRef::SF_Global as u32)) == 0 {
                continue
            }

            var open = if (elf) => (llvm::object::ELFSymbolRef(s).getOther() & 3) == 0 // STV_DEFAULT
                       else => (f & (llvm::object::BasicSymbolRef::SF_Weak as u32)) != 0
            take(
                word.get(),
                (f & (llvm::object::BasicSymbolRef::SF_Undefined as u32)) != 0,
                open,
            )
        }
    }

    /// Bit i when the DLL `dll`, whose bytes are `buf`, exports `names[i]`. Not
    /// through export_directories(): LLVM walks the tables by the counts the file
    /// gives, past its end for a false one, and searches them from the start for
    /// each export.
    priv static fn _dll_exports(dll:         unsafe *llvm::object::COFFObjectFile,
                                buf:         llvm::StringRef,
                                const names: [string]) -> u64 {
        var unsafe *dir = dll->getDataDirectory(llvm::COFF::EXPORT_TABLE as u32)
        if dir == &null {
            return 0
        }

        // the fields of export_directory_table_entry that count and place the names
        var table = LinkJob::_dll_offset(
            dll,
            buf,
            dir->RelativeVirtualAddress.value(),
            40,
        )

        if table == 0 {
            return 0
        }

        var count = LinkJob::_word32(buf, table + 24)
        var rows = LinkJob::_dll_offset(
            dll,
            buf,
            LinkJob::_word32(buf, table + 32),
            (count as usize) * 4,
        )

        if rows == 0 {
            return 0
        }

        // 32-bit x86 exports a C name without the underscore its objects put
        // before it (c_symbol)
        var x86 = dll->getMachine() == (llvm::COFF::IMAGE_FILE_MACHINE_I386 as u32 as u16)
        var out: u64 = 0
        for var i: usize = 0; i < (count as usize); ++i {
            var at = LinkJob::_dll_offset(
                dll,
                buf,
                LinkJob::_word32(buf, rows + i * 4),
                1,
            )

            if at == 0 {
                continue
            }

            // before the search for its end: names that each run to the end of
            // the file make that search quadratic
            var rest = buf.substr(at)
            if !rest.starts_with(kairo::sref("kairo_")) {
                continue
            }

            var name = rest.substr(0, rest.find((0 as u8) as c_char))

            var word: llvm::SmallString<64>
            if x86 {
                word.push_back(('_' as u8) as c_char)
            }

            word.append(name)
            out |= LinkJob::bits_of(word.str(), names)
        }

        return out
    }

    /// Where the `size` bytes at the address `rva` of `dll` stand in its file
    /// `buf`; 0 when they are not all in it. A section's header is not checked
    /// against the file, so what getRvaPtr answers is.
    priv static fn _dll_offset(dll:  unsafe *llvm::object::COFFObjectFile,
                               buf:  llvm::StringRef,
                               rva:  u32,
                               size: usize) -> usize {
        var at: usize = 0
        var err       = dll->getRvaPtr(rva, &at)
        if err as bool {
            llvm::consumeError(std::move(err))
            return 0
        }

        var off = at - (buf.bytes_begin() as usize)
        if off >= buf.size() || size > buf.size() - off {
            return 0
        }

        return off
    }

    /// The little-endian u32 at `at` in `buf`.
    priv static fn _word32(buf: llvm::StringRef, at: usize) -> u32 {
        var out: u32 = 0
        for var i: usize = 0; i < 4; ++i {
            out |= (buf.bytes_begin()[at + i] as u32) << ((i as u32) * 8)
        }

        return out
    }

    /// Bit i for `names[i]` when it is `name`; 0 when none is.
    pub static fn bits_of(name: llvm::StringRef, const names: [string]) -> u64 {
        for var i: usize = 0; i < names.size(); ++i {
            if name == kairo::sref(names[i]) {
                return (1 as u64) << (i as u64)
            }
        }

        return 0
    }

    /// Whether lld compiles code of the file at `path`: it is bitcode, or an
    /// archive with a member that is. False for one that cannot be read.
    pub static fn holds_bitcode(const path: string) -> bool {
        var mb = llvm::MemoryBuffer::getFile( // IsText, RequiresNullTerminator
            llvm::Twine(kairo::sref(path)),
            false,
            false,
        )

        if mb.getError().value() != 0 {
            return false
        }

        var ref = mb.get()->getMemBufferRef()
        var kind = (llvm::identify_magic(ref.getBuffer()) as llvm::file_magic::Impl)
        var found = kind == llvm::file_magic::bitcode
        if kind == llvm::file_magic::archive {
            walk_archive(
                ref,
                fn (member: llvm::MemoryBufferRef) |*found| -> bool {
                    var is = (llvm::identify_magic(member.getBuffer()) as llvm::file_magic::Impl)
                    *found = is == llvm::file_magic::bitcode
                    return !*found
                },
            )
        }

        return found
    }

    /// Whether the symbol `name`, or a buffer that holds symbol names, names the
    /// builtin library's oom_retry in any target's mangling. Each mangling holds
    /// its scope too, which a C function that only shares the name does not.
    pub static fn names_retry(name: llvm::StringRef) -> bool {
        return name.contains(kairo::sref("oom_retry")) && name.contains(kairo::sref("alloc_raw"))
    }
}
