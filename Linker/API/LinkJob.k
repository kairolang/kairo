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

pub class LinkJob {
    pub var target:  *TargetOptions
    pub var opts:    *LinkerOptions
    pub var objects: [string]       ///< objects and archives, link order
    /// Objects linked like archive members: only for what is still undefined
    /// (lld's --start-lib/--end-lib). The Kairo library (kairo --kairo-lib)
    /// is linked this way, so a run's own copy of builtin wins and an unused
    /// std module costs nothing. After `objects`, or under `own_runtime`
    /// ahead of a shared library among them that has a runtime (push_inputs).
    pub var lazy_objects: [string]
    /// The program must run on its own runtime, not on one that a shared
    /// library brings: set when it defines a `@handler` or sets the global
    /// allocator.
    pub var own_runtime: bool = false
    /// The C symbol, as the target's objects spell it, that a shared library
    /// with a Kairo runtime defines.
    pub var runtime_symbol: string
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

    /// Appends the inputs in link order: `objects`, then `lazies` between the
    /// linker's words `start` and `end` ("" for a linker that takes an
    /// archive).
    ///
    /// Under `own_runtime` the lazy objects go ahead of the first shared
    /// library in `objects` that defines `runtime_symbol`. If they came behind
    /// it, that library would answer for every symbol of the runtime: the
    /// program would run on the library's copy, and its own `@handler`s would
    /// never be called. The plain objects written after that library go ahead
    /// of the lazy ones, which take nothing an object defines; an object's
    /// definition wins over a shared library's from any place. Archives and
    /// shared libraries never change places: the first of them to define a
    /// symbol is the one the program gets.
    ///
    /// The cost is an archive behind that library with a runtime copy of its
    /// own (a member linked with -r): the lazy objects define those symbols
    /// first, and lld reports the member's as duplicates. In every other link
    /// the written order stands, and the member's copy serves the program.
    ///
    /// A shared library that a linker script names, or that comes as a raw
    /// linker word (`ld_flags`), is not seen here and keeps its place.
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
            var ahead = true
            if self.own_runtime {
                var runs = rest.is_empty()
                var kind = self._kind(*obj, &runs)
                ahead = if (rest.is_empty()) => (!runs) else => LinkJob::_is_object(kind)
            }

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

    /// What the file at `path` is, by its content: an import library is named
    /// like an archive. `runs` asks whether it is a shared library with a
    /// Kairo runtime, and holds the answer. An unreadable file counts as an
    /// object: one of a plan (-###) is not built yet, and any other is lld's
    /// to report.
    priv fn _kind(const self, const path: string, @inout runs: bool) -> llvm::file_magic::Impl {
        var mb = llvm::MemoryBuffer::getFile( // IsText, RequiresNullTerminator
            llvm::Twine(kairo::sref(path)),
            false,
            false,
        )

        if mb.getError().value() != 0 {
            runs = false
            return llvm::file_magic::elf_relocatable
        }

        var ref = mb.get()->getMemBufferRef()
        var kind = (llvm::identify_magic(ref.getBuffer()) as llvm::file_magic::Impl)
        if kind == llvm::file_magic::macho_universal_binary {
            var fat = llvm::object::MachOUniversalBinary::create(ref)
            if !(fat as bool) {
                llvm::consumeError(fat.takeError())
                runs = false
                return kind
            }

            // one file holds one kind of image, so the first slice tells
            for o in fat.get()->objects() {
                ref = llvm::MemoryBufferRef(
                    ref.getBuffer().substr(
                        o.getOffset() as usize,
                        o.getSize() as usize,
                    ),
                    ref.getBufferIdentifier(),
                )

                kind = (llvm::identify_magic(ref.getBuffer()) as llvm::file_magic::Impl)
                break
            }
        }

        runs = runs && LinkJob::_exports(ref, kind, self.runtime_symbol)
        return kind
    }

    /// Whether `ref`, a file of `kind`, is a shared library that defines
    /// `name` for the images that link it, or stands for one. A reference to
    /// it, or the name in a string or in debug information, is no definition.
    priv static fn _exports(ref:        llvm::MemoryBufferRef,
                            kind:       llvm::file_magic::Impl,
                            const name: string) -> bool {
        var elf = kind == llvm::file_magic::elf_shared_object
        if !elf && kind != llvm::file_magic::macho_dynamically_linked_shared_lib {
            // An import library and a .tbd list exports only. In a DLL, which
            // the MinGW linker takes too, the name can be a private symbol's.
            return (kind == llvm::file_magic::tapi_file
                || kind == llvm::file_magic::macho_dynamically_linked_shared_lib_stub
                || kind == llvm::file_magic::pecoff_executable
                || (kind == llvm::file_magic::archive && LinkJob::_is_import_library(ref)))
                && ref.getBuffer().contains(kairo::sref(name))
        }

        // the string tables hold names whole: a byte search before the parse
        if !ref.getBuffer().contains(kairo::sref(name)) {
            return false
        }

        var of = llvm::object::ObjectFile::createObjectFile(ref)
        if !(of as bool) {
            llvm::consumeError(of.takeError())
            return false
        }

        var unsafe *obj = of.get().get()
        var        it   = llvm::object::symbol_iterator(obj->symbol_begin())
        var        end  = llvm::object::symbol_iterator(obj->symbol_end())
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

            if word.get() == kairo::sref(name)
                && (flags.get() & (llvm::object::BasicSymbolRef::SF_Undefined as u32)) == 0
                && (flags.get() & (llvm::object::BasicSymbolRef::SF_Global as u32)) != 0 {
                return true
            }
        }

        return false
    }

    priv static fn _is_object(kind: llvm::file_magic::Impl) -> bool {
        return kind == llvm::file_magic::elf_relocatable
            || kind == llvm::file_magic::macho_object
            || kind == llvm::file_magic::coff_object
            || kind == llvm::file_magic::wasm_object
            || kind == llvm::file_magic::bitcode
    }

    /// Whether the archive `ref` is a COFF import library: import records
    /// after the few objects that hold the DLL's descriptors. Any other
    /// member ends the walk, so an ELF or Mach-O archive costs one.
    priv static fn _is_import_library(ref: llvm::MemoryBufferRef) -> bool {
        var found = false
        walk_archive(
            ref,
            fn (member: llvm::MemoryBufferRef) |*found| -> bool {
                var kind = (llvm::identify_magic(member.getBuffer()) as llvm::file_magic::Impl)
                *found = kind == llvm::file_magic::coff_import_library
                return kind == llvm::file_magic::coff_object
            },
        )

        return found
    }
}
