/// --- The Kairo Project --------------------------- API/Flavor/MinGW.k --- ///
///
///   Renders a LinkJob and Toolchain to ld.lld arguments (MinGW-w64).
///
///   For MinGW-w64 targets (<arch>-windows-gnu); MSVC targets go through
///   COFF.k. Decides nothing the Toolchain did not resolve and runs nothing.
///
///   argv[0] stays ld.lld. lld's dispatcher hands a GNU-flavor link whose
///   -m names a PE emulation (i386pep, i386pe, arm64pe, thumb2pe) to its
///   MinGW driver, which translates GNU options into lld-link's. The
///   runner and kld's -flavor gnu carry over unchanged: the dispatcher
///   expands response files before it looks for -m. The MinGW driver has
///   no --rsp-quoting; it reads a response file GNU-style on every host
///   but Windows, so the runner passes it none.
///
///   Order follows clang's MinGW linker order, so a line from here lines up
///   against `clang++ --target=x86_64-w64-mingw32 -fuse-ld=lld -###`:
///
///     options, -o, crt2/dllcrt2, crtbegin, -L, behavior, objects,
///     user libs, default libs, crtend
///
///   Output shape:
///     default     -Bdynamic, crt2.o; the entry is crt2's mainCRTStartup
///     --shared    --shared, dllcrt2.o, -e DllMainCRTStartup
///                 (_DllMainCRTStartup@12 on i386), --enable-auto-image-base
///     --static    -Bstatic: every -l prefers lib<x>.a to lib<x>.dll.a.
///                 System DLLs still load; their lib<x>.a are import libs.
///
///   The C++ runtime (libc++ and the unwinder) is bracketed -Bstatic in
///   every image, as Rust and Zig do on windows-gnu. Linked dynamically,
///   the exe needs libc++.dll and libunwind.dll beside it on the target
///   machine, and nothing on Windows puts them there. The CRT and the Win32
///   libraries stay dynamic: they ship with the OS.
///
///   lld's COFF backend resolves lazily across every archive on the line,
///   so there is no --start-group and nothing is repeated.
///
///   No PE meaning, dropped: hash style, relro, -z now, noexecstack,
///   eh-frame-hdr, compressed debug sections, PIE (lld marks every image
///   --dynamicbase). The ones whose silent drop would change the output
///   are diagnosed.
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

pub class MinGWArgs {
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

        if tc.emulation.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"no PE emulation for {tc.arch}; pass --emulation",
                ),
            )

            return false
        }

        if o->shared && o->static_link {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "--shared and --static are mutually exclusive",
                ),
            )

            return false
        }

        if !o->shared && o->no_entry {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "--no-entry: a PE executable needs an entry point; only a DLL can go without one",
                ),
            )

            return false
        }

        var shared    = o->shared
        var want_stat = o->static_link || tc.static_only
        var no_crt    = o->no_crt || o->no_entry
        var no_libs   = o->no_libs()

        MinGWArgs::_elf_only(o, &msgs)

        /// # options
        /// No --color-diagnostics: the MinGW driver has no such option, and
        /// neither capture path is a tty, so lld never colors here anyway.
        argv.push("ld.lld")
        argv.push("-m")
        argv.push(tc.emulation.copy())
        argv.push(LldWords::no_error_limit())
        if job.threads > 0 {
            argv.push(f"--threads={job.threads}")
        }

        if shared {
            argv.push("--shared")
        }

        argv.push(if (want_stat) => ("-Bstatic") else => "-Bdynamic")

        if shared {
            if o->no_entry {
                // The MinGW driver has no --no-entry; -Xlink passes lld-link's
                // /noentry through.
                argv.push("-Xlink=-noentry")
            } else {
                argv.push("-e")
                argv.push(
                    if (tc.arch == "i386") => ("_DllMainCRTStartup@12") else => "DllMainCRTStartup",
                )
            }

            argv.push("--enable-auto-image-base")
        }

        if o->build_id == "none" {
            argv.push("--build-id=none")
        } else if !o->build_id.is_empty() {
            argv.push("--build-id")
        }

        // lld-link stamps the PE header and debug directory with the wall
        // clock; -Brepro stamps a hash of the output, so identical inputs link
        // to identical bytes as on ELF and Mach-O.
        argv.push("-Xlink=-Brepro")

        argv.push("-o")
        argv.push(job.output.copy())

        /// # crt startup
        if !no_crt {
            if tc.has_manifest && !tc.manifest.crt_startup.is_empty() {
                for *n in tc.manifest.crt_startup {
                    var name = n->copy()
                    if shared && LinkText::starts_with(n->copy(), "crt1") {
                        name = "dllcrt1.o"
                    }

                    if shared && LinkText::starts_with(n->copy(), "crt2") {
                        name = "dllcrt2.o"
                    }

                    MinGWArgs::_crt(&tc, name, &argv, &msgs)
                }
            } else {
                MinGWArgs::_crt(
                    &tc,
                    if (shared) => ("dllcrt2.o") else => "crt2.o",
                    &argv,
                    &msgs,
                )

                var cb = tc.crt_object("crtbegin", "")
                if !cb.is_empty() {
                    argv.push(cb)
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

        if !tc.gcc_dir.is_empty() {
            argv.push(f"-L{tc.gcc_dir}")
        }

        for *d in tc.lib_dirs {
            argv.push(f"-L{*d}")
        }

        /// # behavior
        /// A PE image exports nothing unless asked. --export-dynamic means
        /// "plugins can bind to me", which on PE is exporting everything.
        if o->export_dynamic {
            argv.push("--export-all-symbols")
        }

        if o->f_gc_sections == 1 {
            argv.push("--gc-sections")
        }

        if o->f_gc_sections == 0 {
            argv.push("--no-gc-sections")
        }

        if o->icf {
            if o->icf_mode != "safe" && o->icf_mode != "all" {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"unknown --icf-mode {o->icf_mode}; expected safe or all",
                    ),
                )
            } else {
                argv.push(f"--icf={o->icf_mode}")
            }
        }

        if o->strip {
            argv.push("--strip-all")
        } else if o->strip_debug {
            argv.push("--strip-debug")
        }

        if !o->map_file.is_empty() {
            argv.push(f"--Map={o->map_file}")
        }

        MinGWArgs::_pe_options(o, o->stack_link_size(job.target), &argv, &msgs)

        // With crt, crt2's mainCRTStartup is the entry and calls main. The
        // MinGW driver strips i386's leading underscore itself, so the name
        // goes in undecorated.
        if no_crt && !shared && !o->entry.is_empty() {
            argv.push("-e")
            argv.push(o->entry.copy())
        }

        for const *s in job.undefined {
            argv.push(f"--undefined={*s}")
        }

        for const *f in o->ld_flags {
            argv.push(f->copy())
        }

        /// # inputs
        // The MinGW driver has no --start-lib: job.lazy_objects come as
        // their archive, which every linker reads lazily. Eagerly they would
        // clash with a run's own builtin objects.
        var lazies: [string]
        if !job.lazy_archive.is_empty() {
            lazies.push(job.lazy_archive.copy())
        } else if job.lazy_objects.size() > 0 {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    "the Kairo library has no archive for this MinGW link; builtin and std symbols may be undefined",
                ),
            )
        }

        job.push_inputs(lazies, "", "", &argv)

        // The MinGW driver has no --def: a .def file is an input, like any
        // other, and the driver reads the exports from it.
        if !o->def.is_empty() {
            argv.push(o->def.copy())
        }

        for const *spec in o->link_libs {
            MinGWArgs::_user_lib(*spec, want_stat, &argv, &msgs)
        }

        if !no_libs {
            MinGWArgs::_default_libs(&tc, o, want_stat, &argv, &msgs)
        }

        /// # crt end
        if !no_crt {
            if tc.has_manifest && !tc.manifest.crt_end.is_empty() {
                for *n in tc.manifest.crt_end {
                    MinGWArgs::_crt(&tc, *n, &argv, &msgs)
                }
            } else {
                var ce = tc.crt_object("crtend", "")
                if !ce.is_empty() {
                    argv.push(ce)
                }
            }
        }

        return LinkDiag::error_count(msgs) == errs0
    }

    /// PE header and output-file options, in the MinGW driver's spellings
    /// (--disable-<x> rather than <x>:no). Emitted only when asked for.
    priv static fn _pe_options(o:           *LinkerOptions,
                               stack:       i32,
                               @inout argv: [string],
                               @inout msgs: [LinkMessage]) {
        if o->subsystem_set {
            if Toolchain::pe_subsystem_ok(o->subsystem) {
                argv.push(f"--subsystem={o->subsystem}")
            } else {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"unknown --subsystem {o->subsystem}; expected console, windows, native, posix, efi_application, efi_boot_service_driver, efi_rom, efi_runtime_driver or boot_application",
                    ),
                )
            }
        }

        if !o->pdb.is_empty() {
            argv.push(f"--pdb={o->pdb}")
        }

        if !o->implib.is_empty() {
            argv.push(f"--out-implib={o->implib}")
        }

        // The MinGW driver has no manifest option; -Xlink hands lld-link's
        // through. A custom manifest is only valid with /manifest:embed.
        if o->manifest || !o->manifest_file.is_empty() {
            argv.push("-Xlink=-manifest:embed")
        }

        if !o->manifest_file.is_empty() {
            argv.push(f"-Xlink=-manifestinput:{o->manifest_file}")
        }

        if o->kill_at {
            argv.push("--kill-at")
        }

        // Windows reads the stack reserve only from the executable's header
        if stack > 0 && !o->shared {
            argv.push(f"--stack={stack}")
        }

        if o->heap_size > 0 {
            argv.push(f"--heap={o->heap_size}")
        }

        if o->f_high_entropy_va == 1 {
            argv.push("--high-entropy-va")
        }

        if o->f_high_entropy_va == 0 {
            argv.push("--disable-high-entropy-va")
        }

        if o->f_dynamicbase == 1 {
            argv.push("--dynamicbase")
        }

        if o->f_dynamicbase == 0 {
            argv.push("--disable-dynamicbase")
        }

        if o->f_nxcompat == 1 {
            argv.push("--nxcompat")
        }

        if o->f_nxcompat == 0 {
            argv.push("--disable-nxcompat")
        }

        if o->f_guard_cf == 1 {
            argv.push("--guard-cf")
        }

        if o->f_guard_cf == 0 {
            argv.push("--no-guard-cf")
        }

        if o->f_tsaware == 1 {
            argv.push("--tsaware")
        }

        if o->f_tsaware == 0 {
            argv.push("--disable-tsaware")
        }
    }

    /// Options that mean something on ELF and nothing here. Diagnosed only
    /// where dropping them silently changes the output.
    priv static fn _elf_only(o: *LinkerOptions, @inout msgs: [LinkMessage]) {
        if !o->linker_script.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "PE has no linker scripts; place sections with --section-alignment, --image-base or an order file through ld flags",
                ),
            )
        }

        if !o->version_script.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "version scripts are ELF-only; control DLL exports with a .def file passed as an input",
                ),
            )
        }

        if !o->rpath.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    "Windows has no rpath: DLLs load from the executable's directory, then the system directories and PATH; -rpath ignored",
                ),
            )
        }

        if !o->rpath_link.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    "-rpath-link has no PE equivalent; ignored",
                ),
            )
        }

        if !o->dynamic_linker.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    "PE images load through the Windows loader; --dynamic-linker ignored",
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

    /// `-l foo`, `-l static:foo`, `-l dynamic:foo`, or a path to an archive,
    /// import library, object, DLL or .def, which goes in as an input.
    /// Unlike ELF, `dynamic:` survives a static link: -Bstatic only changes
    /// which file a -l prefers, and system DLLs load either way.
    priv static fn _user_lib(const spec:  string,
                             want_stat:   bool,
                             @inout argv: [string],
                             @inout msgs: [LinkMessage]) {
        var name = spec.copy()
        var mode = ""
        if LinkText::starts_with(spec.copy(), "static:") {
            mode = "static"
            name = LinkText::slice(spec, 7, spec.size())
        } else if LinkText::starts_with(spec.copy(), "dynamic:") {
            mode = "dynamic"
            name = LinkText::slice(spec, 8, spec.size())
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
            || LinkText::ends_with(name.copy(), ".o")
            || LinkText::ends_with(name.copy(), ".obj")
            || LinkText::ends_with(name.copy(), ".lib")
            || LinkText::ends_with(name.copy(), ".dll")
            || LinkText::ends_with(name.copy(), ".def") {
            argv.push(name)
            return
        }

        if mode == "static" && !want_stat {
            argv.push("-Bstatic")
            argv.push(f"-l{name}")
            argv.push("-Bdynamic")
            return
        }

        if mode == "dynamic" && want_stat {
            argv.push("-Bdynamic")
            argv.push(f"-l{name}")
            argv.push("-Bstatic")
            return
        }

        argv.push(f"-l{name}")
    }

    /// libc++ and the unwinder (static, see the header), the builtins, then
    /// the MinGW CRT and the Win32 core:
    ///   -Bstatic -lc++ -lunwind -Bdynamic <builtins>
    ///   -lmingw32 -lmoldname -lmingwex -lmsvcrt
    ///   -ladvapi32 -lshell32 -luser32 -lkernel32
    ///   -lws2_32 -lsynchronization -lbcrypt -lntdll
    /// The last four are what os::windows calls beyond kernel32
    /// (Winsock, WaitOnAddress, BCryptGenRandom, the Rtl calls). MinGW ignores
    /// the `#pragma comment(lib)` that links them on the Windows SDK, and an
    /// import library nothing references adds nothing to the image.
    /// As clang does, -lmsvcrt is dropped when the user links a CRT
    /// themselves (-l ucrt, -l msvcr120, ...): two CRTs in one image is two
    /// heaps and two sets of stdio.
    priv static fn _default_libs(@inout tc:   Toolchain,
                                 o:           *LinkerOptions,
                                 want_stat:   bool,
                                 @inout argv: [string],
                                 @inout msgs: [LinkMessage]) {
        var cxx_v: [string]
        var libc:  [string]
        if tc.has_manifest {
            if !tc.manifest.has_libcxx {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"the sysroot {tc.sysroot} has no libc++ (has_libcxx = false), and Kairo objects need it",
                    ),
                )
            }

            cxx_v = tc.manifest.libcxx_link.copy()
            libc  = tc.manifest.libc_link.copy()
        } else {
            cxx_v.push("-lc++")
            if tc.unwindlib == "libunwind" {
                cxx_v.push("-lunwind")
            } else if tc.unwindlib == "libgcc" {
                cxx_v.push("-lgcc_eh")
            }

            libc.push("-lmingw32")
            libc.push("-lmoldname")
            libc.push("-lmingwex")
            libc.push("-lmsvcrt")
            libc.push("-ladvapi32")
            libc.push("-lshell32")
            libc.push("-luser32")
            libc.push("-lkernel32")
        }

        if !want_stat {
            argv.push("-Bstatic")
        }

        for *x in cxx_v {
            argv.push(x->copy())
        }

        if !want_stat {
            argv.push("-Bdynamic")
        }

        if tc.rtlib == "compiler-rt" {
            if !tc.builtins.is_empty() {
                argv.push(tc.builtins.copy())
            }
        } else {
            argv.push("-lgcc")
        }

        var user_crt = MinGWArgs::_user_links_crt(o)
        for *x in libc {
            if user_crt
                && LinkText::starts_with(x->copy(), "-l")
                && MinGWArgs::_is_crt(LinkText::slice(*x, 2, x->size())) {
                continue
            }

            argv.push(x->copy())
        }

        argv.push("-lws2_32")
        argv.push("-lsynchronization")
        argv.push("-lbcrypt")
        argv.push("-lntdll")
    }

    priv static fn _user_links_crt(o: *LinkerOptions) -> bool {
        for *spec in o->link_libs {
            var n = spec->copy()
            var c = LinkText::find(*spec, ":", 0)
            if c < spec->size() {
                n = LinkText::slice(*spec, c + 1, spec->size())
            }

            if MinGWArgs::_is_crt(n) {
                return true
            }
        }

        return false
    }

    priv static fn _is_crt(const name: string) -> bool {
        return LinkText::starts_with(name.copy(), "msvcr")
            || LinkText::starts_with(name.copy(), "ucrt")
            || LinkText::starts_with(name.copy(), "crtdll")
    }
}
