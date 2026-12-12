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

ffi "c++" import "vector"

import Config::Linker::LinkerOptions
import Config::Target::TargetOptions

pub class LinkJob {
    pub var target:  *TargetOptions
    pub var opts:    *LinkerOptions
    pub var objects: [string]       ///< objects and archives, link order
    /// Objects linked like archive members: only for what is still undefined
    /// (lld's --start-lib/--end-lib). The Kairo library (kairo --kairo-lib)
    /// is linked this way, so a run's own copy of builtin wins and an unused
    /// std module costs nothing. After `objects`.
    pub var lazy_objects: [string]
    /// The same objects as one archive, for a linker with no --start-lib
    /// (MinGW); "" when there is none.
    pub var lazy_archive: string
    pub var output:       string
    pub var threads:      u32    = 0 ///< lld --threads; 0 = lld's default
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
}
