/// --- The Kairo Project ----------------------------------- API/Link.k --- ///
///
///   The linker API entry points: plan, execute and link.
///
/// The linker API. Three calls:
///
///     plan(job, tc, argv, msgs)   resolve the toolchain, render argv. No lld.
///                                 --print-ld-args and --print-dirs stop here.
///     execute(job, argv, res)     run a planned argv, parse what lld said.
///     link(job)                   both.
///
///   Plan and execute are separate so the driver can echo the exact line
///   under -v BEFORE lld runs, which is the line you want when a link hangs.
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

import API::EfiImage::EfiImage
import API::FS::LinkFS
import API::FlatImage::FlatImage
import API::Flavor::COFF::COFFArgs
import API::Flavor::ELF::ELFArgs
import API::Flavor::MachO::MachOArgs
import API::Flavor::MinGW::MinGWArgs
import API::Flavor::UEFI::UEFIArgs
import API::Flavor::Wasm::WasmArgs
import API::HostSystem::HostSystem
import API::LLDRunner::LLDRunner
import API::LinkABI::LinkABI
import API::LinkDiag::{
    LinkDiag,
    LinkMessage,
    LinkSeverity,
}
import API::LinkJob::LinkJob
import API::Text::LinkText
import API::Toolchain::Toolchain
import Config::Target::ObjectFormat

pub struct LinkResult {
    pub var ok:          bool          = false
    var     ran:         bool          = false ///< lld (or kld) actually ran
    var     in_process:  bool          = true
    var     ret:         i32           = 1
    var     argv:        [string]
    pub var messages:    [LinkMessage]
    pub var stdout_text: string
    pub var stderr_text: string ///< lld's stderr, only under LinkJob::verbatim_stderr
}

pub class Link {
    pub static fn plan(@inout job:  LinkJob,
                       @inout tc:   Toolchain,
                       @inout argv: [string],
                       @inout msgs: [LinkMessage]) -> bool {
        if !tc.resolve(job.target, job.opts, &msgs) {
            return false
        }

        if !job.opts->image.is_empty() && (tc.format != ObjectFormat::Elf || job.target->has_os) {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"--image={job.opts->image} is for x86 targets with no OS (--target=i686-unknown-none-elf), and {tc.triple} is not one",
                ),
            )

            return false
        }

        if tc.libc == "uefi" {
            return UEFIArgs::build(&job, &tc, &argv, &msgs)
        }

        if tc.format == ObjectFormat::MachO {
            return MachOArgs::build(job, &tc, &argv, &msgs)
        }

        if tc.format == ObjectFormat::Coff {
            if tc.libc == "msvc" {
                return COFFArgs::build(job, &tc, &argv, &msgs)
            }

            return MinGWArgs::build(job, &tc, &argv, &msgs)
        }

        if tc.format == ObjectFormat::Wasm {
            return WasmArgs::build(job, &tc, &argv, &msgs)
        }

        return ELFArgs::build(&job, &tc, &argv, &msgs)
    }

    pub static fn execute(@inout job:  LinkJob,
                          @inout argv: [string],
                          @inout res:  LinkResult) -> bool {
        res.argv = Link::_argv_copy(argv)

        var parent = LinkFS::parent(job.output)
        if !parent.is_empty() && !LinkFS::make_dirs(parent) {
            res.messages.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"cannot create the output directory {parent}",
                ),
            )

            return false
        }

        // The objects' ABI notes, before lld spends a link on objects that
        // cannot be combined (LinkABI).
        var errs_abi = LinkDiag::error_count(res.messages)
        LinkABI::check(job, &res.messages)
        if LinkDiag::error_count(res.messages) != errs_abi {
            return false
        }

        // a wrapper the Toolchain did not find: the line was rendered with
        // its bare name, and nothing runs
        if argv.size() > 0 && LLDRunner::is_wrapper(argv[0]) && !LinkFS::is_file(argv[0]) {
            res.messages.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"a WASI preview 2 program is a component, which {argv[0]} builds, and it is not in {Toolchain::component_linker_where()}",
                ),
            )

            return false
        }

        var run = LLDRunner::run(&argv, job.kld_path, job.out_of_process)
        if !run.spawn_error.is_empty() {
            res.messages.push(
                LinkDiag::make(LinkSeverity::Fatal, run.spawn_error),
            )

            return false
        }

        res.ran         = true
        res.in_process  = run.in_process
        res.ret         = run.ret
        res.stdout_text = run.stdout_text.copy()

        var errs0 = LinkDiag::error_count(res.messages)
        if job.verbatim_stderr {
            res.stderr_text = run.stderr_text.copy()
        } else {
            LinkDiag::parse(run.stderr_text, &res.messages)
        }

        if run.poisoned_now {
            res.messages.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    "the in-process linker could not reset its state; later links in this process run kld out of process",
                ),
            )
        }

        // verbatim: lld's own error lines are in stderr_text, not messages,
        // so the failure still needs one message of its own
        if run.ret != 0 && LinkDiag::error_count(res.messages) == errs0 {
            var text = f"the linker exited with status {run.ret} without reporting an error"
            if job.verbatim_stderr && !LinkText::trim(run.stderr_text).is_empty() {
                text = f"linker command failed with exit code {run.ret}"
            }

            res.messages.push(LinkDiag::make(LinkSeverity::Error, text))
        }

        res.ok = run.ret == 0 && LinkDiag::error_count(res.messages) == errs0
        if res.ok && !job.efi_elf.is_empty() {
            var why = EfiImage::convert(job.efi_elf, job.output)
            LinkFS::remove(job.efi_elf)
            if !why.is_empty() {
                res.messages.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"{job.output}: cannot write the PE32+ image: {why}",
                    ),
                )

                res.ok = false
            }
        }

        if res.ok && !job.flat_elf.is_empty() {
            var why = FlatImage::convert(job.flat_elf, job.output)
            LinkFS::remove(job.flat_elf)
            if !why.is_empty() {
                res.messages.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"{job.output}: cannot write the raw image: {why}",
                    ),
                )

                res.ok = false
            }
        } else if !job.flat_elf.is_empty() {
            LinkFS::remove(job.flat_elf)
        }

        if res.ok {
            Link::_check_glibc_floor(job, &res.messages)
        }

        return res.ok
    }

    /// After a link against the glibc floor: each host shared library that
    /// needs a newer GLIBC_ symbol version than the floor raises the glibc
    /// the program needs to run, which is what the floor exists to pin. Said
    /// once per library, at its highest version; the link itself is fine.
    priv static fn _check_glibc_floor(const job: LinkJob, @inout msgs: [LinkMessage]) {
        var floor = job.glibc_floor.copy()
        if floor.is_empty() {
            return
        }

        for const *p in job.host_shared {
            var n = HostSystem::lib_needs(*p)
            if !n.ok || n.max_glibc.is_empty() {
                continue
            }

            if !Toolchain::version_less(floor, n.max_glibc) {
                continue
            }

            var v = n.max_glibc.copy()
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    f"'{n.soname}' needs GLIBC_{v}, so this program needs glibc {v} or newer to run (the floor is {floor})",
                ),
            )
        }
    }

    /// Removes the files the plan wrote for lld to read. Whoever plans calls
    /// this, whether or not the link runs.
    pub static fn remove_temps(const job: LinkJob) {
        for const *f in job.temp_files {
            LinkFS::remove(*f)
        }
    }

    static fn link(@inout job: LinkJob) -> LinkResult {
        var res            = LinkResult{}
        var tc             = Toolchain()
        var argv: [string]
        finally {
            Link::remove_temps(job)
        }

        if !Link::plan(&job, &tc, &argv, &res.messages) {
            res.argv = Link::_argv_copy(argv)
            return res
        }

        Link::execute(&job, &argv, &res)
        return res
    }

    /// A copy of `argv` for the result.
    priv static fn _argv_copy(const argv: [string]) -> [string] {
        var out: [string]
        for const *a in argv {
            out.push(a->copy())
        }

        return out
    }

    /// One shell-pasteable line.
    pub static fn render(argv: [const string;]) -> string {
        var s = ""
        for var i: usize = 0; i < argv.size(); ++i {
            if i > 0 {
                s += " "
            }

            s += LinkText::quote_shell(argv[i].copy())
        }

        return s
    }
}
