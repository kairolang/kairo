/// --- The Kairo Project ---------------------------- API/Flavor/UEFI.k --- ///
///
///   Renders a LinkJob and Toolchain to the link of a UEFI application.
///
///   A UEFI image is a PE32 (IA32) or PE32+ file with subsystem
///   EFI application, an entry `efi_main(image, system_table)`, no imports
///   and a base relocation table, since firmware loads it at any address.
///
///     x86_64, i686, aarch64          COFF objects, linked by lld-link:
///                                    /subsystem:efi_application /entry
///                                    /nodefaultlib /machine
///     riscv64, loongarch64           ELF objects. ld.lld links a static
///                                    position-independent image whose
///                                    segments each start on a page, and
///                                    EfiImage rewrites it as PE32+
///                                    (Link::execute, from LinkJob::efi_elf).
///
///   No crt and no default libraries on any of them: the inputs are the
///   objects, the user's libraries and, when the sysroot has one, the
///   compiler-rt builtins archive.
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

import API::Flavor::ELF::ELFArgs
import API::Flavor::Image::ImageScript
import API::Flavor::LldWords::LldWords
import API::LinkDiag::{
    LinkDiag,
    LinkMessage,
    LinkSeverity,
}
import API::LinkJob::LinkJob
import API::Text::LinkText
import API::Toolchain::Toolchain
import Config::Linker::LinkerOptions
import Config::Target::ObjectFormat

pub class UEFIArgs {
    /// lld-link's /machine for a COFF UEFI arch; "" for one that has none.
    pub static fn machine_of(const arch: string) -> string {
        if arch == "x86_64" {
            return "x64"
        }

        if arch == "i386" {
            return "x86"
        }

        if arch == "aarch64" {
            return "arm64"
        }

        return ""
    }

    /// ld.lld's -m for an ELF UEFI arch; "" for one that has none.
    pub static fn emulation_of(const arch: string) -> string {
        if arch == "riscv64" {
            return "elf64lriscv"
        }

        if arch == "loongarch64" {
            return "elf64loongarch"
        }

        return ""
    }

    static fn build(@inout job:  LinkJob,
                    @inout tc:   Toolchain,
                    @inout argv: [string],
                    @inout msgs: [LinkMessage]) -> bool {
        var *o = job.opts
        if job.output.is_empty() {
            msgs.push(
                LinkDiag::make(LinkSeverity::Error, "link: no output path"),
            )

            return false
        }

        if o->shared {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"--shared: {tc.triple} has no shared libraries; a UEFI image is one self-contained file",
                ),
            )

            return false
        }

        var entry = if (o->entry.is_empty()) => ("efi_main") else => o->entry.copy()
        if tc.format == ObjectFormat::Coff {
            var machine = UEFIArgs::machine_of(tc.arch)
            if machine.is_empty() {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Fatal,
                        f"{tc.triple}: no UEFI binding for {tc.arch}",
                    ),
                )

                return false
            }

            argv.push("lld-link")
            argv.push("/nologo")
            argv.push(LldWords::coff_no_error_limit())
            argv.push("/subsystem:efi_application")
            argv.push(f"/entry:{entry}")
            argv.push("/nodefaultlib")
            // The objects are GNU-environment COFF: lld lays .ctors out
            // between __CTOR_LIST__ and a null word, which the start code
            // walks, only in its MinGW mode.
            argv.push("-lldmingw")
            argv.push(f"/machine:{machine}")
            // clang's objects for a non-MSVC environment carry no safe-SEH
            // mark, and firmware has no SEH to register handlers with.
            if machine == "x86" {
                argv.push("/safeseh:no")
            }

            if o->f_gc_sections != 0 {
                argv.push("/opt:ref")
            }

            if !o->map_file.is_empty() {
                argv.push(f"/map:{o->map_file}")
            }

            // the PE timestamps are a hash of the image, not the wall clock,
            // so identical inputs link to identical bytes
            argv.push("/Brepro")

            // compiler-rt's f128 comparison gives each pair of results one
            // function and names the others as aliases of it, which its
            // sources leave out of UEFI objects.
            var us = if machine == "x86" => "_" else => ""
            for *of in ["eq", "ne", "lt"] {
                argv.push(f"/alternatename:{us}__{*of}tf2={us}__letf2")
            }

            argv.push(f"/alternatename:{us}__gttf2={us}__getf2")
            argv.push(f"/out:{job.output}")
            for const *d in o->lib_dirs {
                argv.push(f"/libpath:{*d}")
            }

            for *d in tc.lib_dirs {
                argv.push(f"/libpath:{*d}")
            }

            for const *f in o->ld_flags {
                argv.push(f->copy())
            }

            UEFIArgs::_inputs(job, tc, &argv, false)
            return true
        }

        var em = UEFIArgs::emulation_of(tc.arch)
        if em.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Fatal,
                    f"{tc.triple}: no UEFI binding for {tc.arch}",
                ),
            )

            return false
        }

        job.efi_elf = job.output.copy() + ".elf"
        argv.push("ld.lld")
        argv.push("-m")
        argv.push(em)
        argv.push(LldWords::no_color())
        argv.push(LldWords::no_error_limit())
        if job.threads > 0 {
            argv.push(f"--threads={job.threads}")
        }

        // What EfiImage reads: every load address is image-relative with the
        // first page left for the PE headers, each segment starts on its own
        // page, and the only dynamic relocations are the relative ones a
        // base relocation table can carry.
        argv.push("-pie")
        argv.push("--no-dynamic-linker")
        argv.push("--image-base=0x1000")
        argv.push("-z")
        argv.push("separate-loadable-segments")
        argv.push("-z")
        argv.push("max-page-size=4096")
        argv.push("-z")
        argv.push("common-page-size=4096")
        argv.push("-z")
        argv.push("norelro")
        argv.push("-z")
        argv.push("notext")
        argv.push("--no-undefined")
        if o->f_gc_sections != 0 {
            argv.push("--gc-sections")
            // as ELFArgs does: the panic sites are read by these symbols
            argv.push("-z")
            argv.push("nostart-stop-gc")
        }

        if !o->map_file.is_empty() {
            argv.push(f"--Map={o->map_file}")
        }

        argv.push("-e")
        argv.push(entry)
        argv.push("-o")
        argv.push(job.efi_elf.copy())
        for const *d in o->lib_dirs {
            argv.push(f"-L{*d}")
        }

        for *d in tc.lib_dirs {
            argv.push(f"-L{*d}")
        }

        // uefi_start reads the main thread's TLS block and bounds from the
        // link, as a --freestanding ELF build does: without them the thread
        // register stays unset and the first thread global faults
        if o->tls_block {
            ELFArgs::tls_block(&job, &argv, &msgs)
        }

        if o->tls_bounds {
            ELFArgs::tls_bounds(&job, &argv, &msgs)
        }

        for const *f in o->ld_flags {
            argv.push(f->copy())
        }

        UEFIArgs::_inputs(job, tc, &argv, true)
        return true
    }

    /// Objects, the user's -l libraries and the builtins archive, in link
    /// order. `-l name` is libname.a on both linkers: lld-link takes the
    /// file name and finds it through /libpath.
    priv static fn _inputs(const job:   LinkJob,
                           const tc:    Toolchain,
                           @inout argv: [string],
                           elf:         bool) {
        // the lazy ones are archive members: each joins only for a symbol the
        // link lacks (uefi_main.c's efi_main only when the program defines none)
        job.push_inputs(
            job.lazy_objects,
            if (elf) => ("--start-lib") else => "-start-lib",
            if (elf) => ("--end-lib") else => "-end-lib",
            &argv,
        )

        for const *spec in job.opts->link_libs {
            UEFIArgs::user_lib(*spec, elf, &argv)
        }

        if !tc.builtins.is_empty() {
            argv.push(tc.builtins.copy())
        }
    }

    pub static fn user_lib(const spec: string, elf: bool, @inout argv: [string]) {
        var name  = spec.copy()
        var colon = LinkText::kind_end(name)
        if colon < name.size() {
            name = LinkText::slice(name, colon + 1, name.size())
        }

        if LinkText::contains(name, "/") || LinkText::ends_with(name.copy(), ".a") {
            argv.push(name)
        } else if elf {
            argv.push(f"-l{name}")
        } else {
            argv.push(f"lib{name}.a")
        }
    }
}
