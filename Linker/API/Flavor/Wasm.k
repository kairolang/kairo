/// --- The Kairo Project ---------------------------- API/Flavor/Wasm.k --- ///
///
///   Renders a LinkJob and Toolchain to wasm-ld arguments (wasm).
///
///   For wasm32/wasm64 targets: WASI preview 1 (wasm32-wasip1, wasm32-wasi),
///   preview 2 (wasm32-wasip2) and bare (wasm32-unknown-unknown). Decides
///   nothing the Toolchain did not resolve and runs nothing.
///
///   Order is clang's WebAssembly linker order, so a line from here lines
///   up against `clang++ --target=wasm32-wasip1 --sysroot=<s> -###`:
///
///     options, -o, crt1, -L, behavior, objects, user libs, default libs
///
///   Output shape:
///     wasi        a command module: crt1-command.o (crt1.o on older
///                 wasi-libc) supplies _start, which calls main
///     wasip2      a component: the same line goes to wasm-component-ld,
///                 which runs wasm-ld on it and builds the component around
///                 the core module. Its crt exports wasi:cli/run's run, whose
///                 type comes from the sysroot's wit/command.wit world
///                 (--component-type). The tools are the Toolchain's
///                 (Toolchain::component_linker); nothing here probes.
///     bare        a library module: no crt, --no-entry unless --entry
///                 names one; exports go through ld flags (--export=...)
///     --shared    rejected. wasm dynamic linking is emscripten's ABI.
///     --static    nothing to do: every module is static
///
///   A bare target has no libc, so no libc++, so no Kairo runtime: it links
///   only freestanding.
///
///   Exceptions: wasi-sdk's libc++ is built without them. A sysroot whose
///   libc++ uses wasm EH (-fwasm-exceptions) needs --unwindlib=libunwind,
///   or a manifest whose libcxx_link names it.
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

pub class WasmArgs {
    static fn build(const job:   LinkJob,
                    @inout tc:   Toolchain,
                    @inout argv: [string],
                    @inout msgs: [LinkMessage]) -> bool {
        var errs0 = LinkDiag::error_count(msgs)
        var *o    = job.opts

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
                    "shared wasm modules are emscripten's dynamic-linking ABI and are not supported; link a static module",
                ),
            )

            return false
        }

        var bare    = tc.libc.is_empty()
        var no_libs = o->no_libs()
        var reactor = o->wasm_exec_model == "reactor"
        if o->wasm_exec_model != "command" && !reactor {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"unknown --wasm-exec-model {o->wasm_exec_model}; expected command or reactor",
                ),
            )

            return false
        }

        // A reactor has no _start: its crt is crt1-reactor.o (which supplies
        // _initialize), never the command crt, so the command crt is skipped.
        var no_crt = o->no_crt || o->no_entry || o->freestanding || bare || reactor

        if bare && !no_libs {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"{tc.triple} has no libc, and Kairo's runtime needs libc++; target wasm32-wasip1, or pass --freestanding",
                ),
            )

            return false
        }

        WasmArgs::_ignored(o, &msgs)

        /// # options
        argv.push("wasm-ld")
        argv.push("-m")
        argv.push(tc.emulation.copy())
        argv.push(LldWords::no_color())
        argv.push(LldWords::no_error_limit())
        if job.threads > 0 {
            argv.push(f"--threads={job.threads}")
        }

        // wasm-ld writes no build id unless asked, so "none" is the default.
        if !o->build_id.is_empty() && o->build_id != "none" {
            argv.push(f"--build-id={o->build_id}")
        }

        argv.push("-o")
        argv.push(job.output.copy())

        /// # crt startup
        if reactor && !o->no_crt && !o->freestanding && !bare {
            var rc = tc.find_lib_file("crt1-reactor.o")
            if rc.is_empty() {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Warning,
                        "--wasm-exec-model=reactor: no crt1-reactor.o in the sysroot; the module will have no _initialize",
                    ),
                )
            } else {
                argv.push(rc)
            }
        }

        if !no_crt {
            if tc.has_manifest && !tc.manifest.crt_startup.empty() {
                for *n in tc.manifest.crt_startup {
                    WasmArgs::_crt(&tc, *n, &argv, &msgs)
                }
            } else {
                var c = tc.find_lib_file("crt1-command.o")
                if c.is_empty() {
                    WasmArgs::_crt(&tc, "crt1.o", &argv, &msgs)
                } else {
                    argv.push(c)
                }
            }
        }

        /// # search path, user's first
        for const *d in o->lib_dirs {
            argv.push(f"-L{*d}")
        }

        if !tc.toolchain_lib.is_empty() {
            argv.push(f"-L{tc.toolchain_lib}")
        }

        for *d in tc.lib_dirs {
            argv.push(f"-L{*d}")
        }

        /// # behavior
        if o->export_dynamic {
            argv.push("--export-dynamic")
        }

        if o->f_gc_sections == 1 {
            argv.push("--gc-sections")
        }

        if o->f_gc_sections == 0 {
            argv.push("--no-gc-sections")
        }

        if o->strip {
            argv.push("--strip-all")
        } else if o->strip_debug {
            argv.push("--strip-debug")
        }

        if !o->map_file.is_empty() {
            argv.push(f"--Map={o->map_file}")
        }

        // With crt, _start is the entry. Without it the module has none unless
        // one is named.
        if o->no_entry || reactor || no_crt && o->entry.is_empty() {
            argv.push("--no-entry")
        } else if no_crt {
            argv.push(f"--entry={o->entry}")
        }

        WasmArgs::_wasm_options(o, o->stack_link_size(job.target), &argv, &msgs)
        for const *f in o->ld_flags {
            argv.push(f->copy())
        }

        /// # inputs
        for const *obj in job.objects {
            argv.push(obj->copy())
        }

        if job.lazy_objects.size() > 0 {
            argv.push("--start-lib")
            for const *obj in job.lazy_objects {
                argv.push(obj->copy())
            }

            argv.push("--end-lib")
        }

        for const *spec in o->link_libs {
            WasmArgs::_user_lib(*spec, &argv, &msgs)
        }

        if !no_libs {
            WasmArgs::_default_libs(tc, &argv, &msgs)
        }

        /// # crt end
        if !no_crt && tc.has_manifest {
            for *n in tc.manifest.crt_end {
                WasmArgs::_crt(&tc, *n, &argv, &msgs)
            }
        }

        if tc.os == "wasip2" {
            WasmArgs::_component(&tc, !no_crt, &argv, &msgs)
        }

        return LinkDiag::error_count(msgs) == errs0
    }

    /// A WASI preview 2 program is a component: the wasm-ld line goes to
    /// wasm-component-ld, with the wasm-ld it runs and, for a command, the
    /// type of the run export the crt defines. The tools are the
    /// Toolchain's; one it did not find is named bare, and the link (not
    /// this render) fails on it (Link::execute), so a dry run still prints.
    priv static fn _component(@inout tc:   Toolchain,
                              command:     bool,
                              @inout argv: [string],
                              @inout msgs: [LinkMessage]) {
        var head: [string]
        head.push(
            if (tc.component_ld.is_empty()) => ("wasm-component-ld") else => tc.component_ld.copy(),
        )

        head.push("--wasm-ld-path")
        head.push(
            if (tc.component_wasm_ld.is_empty()) => ("wasm-ld") else => tc.component_wasm_ld.copy(),
        )

        if command {
            // without the type the run export is not one, and no host can start the program
            if tc.component_type.is_empty() {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"{tc.triple}: the sysroot has no wit/command.wit, the type of the program's run export",
                    ),
                )

                return
            }

            head.push("--component-type")
            head.push(tc.component_type.copy())
        }

        for var i: usize = 1; i < argv.size(); ++i {
            head.push(argv[i].copy())
        }

        argv = head
    }

    /// Memory layout and exports. Sizes are emitted only when given: the
    /// registry defaults (64 KiB) are not a request, and --initial-memory at
    /// one page would make a module with any data fail to link.
    priv static fn _wasm_options(o:           *LinkerOptions,
                                 stack:       i32,
                                 @inout argv: [string],
                                 @inout msgs: [LinkMessage]) {
        if o->wasm_import_memory {
            argv.push("--import-memory")
        }

        if o->wasm_export_memory {
            argv.push("--export-memory")
        }

        // Linear memory grows in 64 KiB pages; wasm-ld rejects anything else
        // with a message that does not name the Kairo flag.
        if o->wasm_initial_memory_set {
            if o->wasm_initial_memory % 65536 != 0 {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"--wasm-initial-memory={o->wasm_initial_memory} is not a multiple of the 65536-byte wasm page",
                    ),
                )
            } else {
                argv.push(f"--initial-memory={o->wasm_initial_memory}")
            }
        }

        if o->wasm_max_memory > 0 {
            if o->wasm_max_memory % 65536 != 0 {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"--wasm-max-memory={o->wasm_max_memory} is not a multiple of the 65536-byte wasm page",
                    ),
                )
            } else {
                argv.push(f"--max-memory={o->wasm_max_memory}")
            }
        }

        if stack > 0 {
            if stack % 16 != 0 {
                var flag = if (o->wasm_stack_size_set) => ("--wasm-stack-size")
                           else => "--stack-size"
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"{flag}={stack} is not 16-byte aligned, which the wasm ABI requires",
                    ),
                )
            } else {
                argv.push("-z")
                argv.push(f"stack-size={stack}")
            }
        }

        if o->f_wasm_threads == 1 {
            argv.push("--shared-memory")
        }

        for *e in o->wasm_export {
            argv.push(f"--export={*e}")
        }
    }

    priv static fn _ignored(o: *LinkerOptions, @inout msgs: [LinkMessage]) {
        if !o->linker_script.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "wasm-ld takes no linker scripts; set memory layout with --global-base, --stack-first and -z stack-size through ld flags",
                ),
            )
        }

        if !o->version_script.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "version scripts are ELF-only; control exports with --export=<sym> or --export-if-defined=<sym> through ld flags",
                ),
            )
        }

        if o->icf {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "wasm-ld does not implement identical code folding",
                ),
            )
        }

        if !o->rpath.is_empty() || !o->rpath_link.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    "wasm modules have no library search at load time; -rpath ignored",
                ),
            )
        }

        if !o->dynamic_linker.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    "wasm modules load through the host runtime; --dynamic-linker ignored",
                ),
            )
        }
    }

    priv static fn _crt(@inout tc:   Toolchain,
                        const name:  string,
                        @inout argv: [string],
                        @inout msgs: [LinkMessage]) {
        var p = tc.find_lib_file(name.copy())
        if p.is_empty() {
            var _where = if (!tc.crt_dir.is_empty()) => (tc.crt_dir.copy())
                         else => tc.sysroot.copy()
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"cannot find startup object {name} (searched {_where} and the sysroot library directories)",
                ),
            )

            return
        }

        argv.push(p)
    }

    /// `-l foo`, `-l static:foo`, or a path to an archive or object, which
    /// goes in as an input. `dynamic:` cannot be satisfied: wasm links
    /// statically.
    priv static fn _user_lib(const spec:  string,
                             @inout argv: [string],
                             @inout msgs: [LinkMessage]) {
        var name = spec.copy()
        if LinkText::starts_with(spec.copy(), "static:") {
            name = LinkText::slice(spec, 7, spec.size())
        } else if LinkText::starts_with(spec.copy(), "dynamic:") {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"-l {spec}: wasm modules link statically; there is no dynamic library to bind",
                ),
            )

            return
        }

        if name.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"-l {spec}: no library name",
                ),
            )

            return
        }

        if LinkText::contains(name, "/")
            || LinkText::ends_with(name.copy(), ".a")
            || LinkText::ends_with(name.copy(), ".o") {
            argv.push(name)
            return
        }

        argv.push(f"-l{name}")
    }

    /// clang's order: -lc++ -lc++abi [-lunwind] -lc <builtins>.
    priv static fn _default_libs(const tc:    Toolchain,
                                 @inout argv: [string],
                                 @inout msgs: [LinkMessage]) {
        if tc.has_manifest {
            if !tc.manifest.has_libcxx {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"the sysroot {tc.sysroot} has no libc++ (has_libcxx = false), and Kairo objects need it",
                    ),
                )
            }

            for const *x in tc.manifest.libcxx_link {
                argv.push(x->copy())
            }

            for const *x in tc.manifest.libc_link {
                argv.push(x->copy())
            }
        } else {
            argv.push("-lc++")
            argv.push("-lc++abi")
            if tc.unwindlib == "libunwind" {
                argv.push("-lunwind")
            }

            argv.push("-lc")
        }

        if !tc.builtins.is_empty() {
            argv.push(tc.builtins.copy())
        }
    }
}
