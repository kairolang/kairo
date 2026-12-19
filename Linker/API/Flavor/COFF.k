/// --- The Kairo Project ---------------------------- API/Flavor/COFF.k --- ///
///
///   Renders a LinkJob and Toolchain to lld-link arguments (MSVC).
///
///   For MSVC targets (<arch>-windows-msvc). Decides nothing the Toolchain did
///   not resolve and runs nothing. MinGW-w64 targets go through MinGW.k; this
///   is lld's coff driver proper.
///
///   Options are spelled with '-', never '/': lld-link takes both, and on
///   a POSIX host a '/'-spelled option is one typo from a path. Inputs are
///   absolute POSIX paths and go in as they are: the option table hands a
///   '/'-led argument that names no option back as an input.
///
///   Order follows clang's MSVC linker order, so a line from here lines up
///   against `clang++ --target=x86_64-pc-windows-msvc -fuse-ld=lld -###`:
///
///     options, -machine, -out, -libpath, behavior, objects, user libs,
///     default libs
///
///   There is no crt object. mainCRTStartup lives in the CRT library, and
///   lld-link infers the entry and the subsystem from main, WinMain or
///   DllMain.
///
///   \par CRT
///     Static by default (/MT: libcmt, libvcruntime, libucrt), which is also
///     what clang's objects ask for through /DEFAULTLIB. The dynamic CRT
///     needs vcruntime140.dll, which a clean Windows install lacks. Linking
///     a CRT by name (-l msvcrt -l vcruntime -l ucrt) switches to it and
///     -nodefaultlib's the static set; the objects must be compiled to
///     match (-fms-runtime-lib=dll), or two CRTs end up in one image. A
///     manifest's libc_link overrides all of this.
///
///   \par libc++
///     On MSVC libc++ sits on vcruntime's exception ABI: no libc++abi, no
///     unwinder. libc++.lib (static) is preferred to c++.lib (the import
///     library for c++.dll), for the same reason as the CRT.
///
///   \par Debug info
///     -debug unless stripping. Without it lld-link drops every .debug$
///     section, so the ELF default (keep it) maps to a PDB beside the
///     output.
///
///   Output shape:
///     default     executable; -debug writes <out>.pdb
///     --shared    -dll; the import library <out>.lib comes with it
///     --static    nothing to do: the CRT is already static
///
///   No PE meaning, dropped: hash style, relro, -z now, noexecstack,
///   eh-frame-hdr, compressed debug sections, PIE (every image is
///   -dynamicbase). Diagnosed where the drop changes the output.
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

import API::FS::LinkFS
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

pub class COFFArgs {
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

        var machine = Toolchain::msvc_machine(tc.arch)
        if machine.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"lld-link has no machine type for {tc.arch}",
                ),
            )

            return false
        }

        var shared  = o->shared
        var no_crt  = o->no_crt
        var no_libs = o->no_libs()

        if no_crt && !shared && o->entry.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "without the CRT there is no mainCRTStartup; pass --entry",
                ),
            )

            return false
        }

        COFFArgs::_ignored(o, &msgs)

        /// # options
        argv.push("lld-link")
        argv.push("-nologo")
        // every object carries the runtime's weak defaults (the stack-limit
        // hook among them); lld-link takes two weak definitions of one name
        // only in MinGW mode without this
        argv.push("-lld-allow-duplicate-weak")
        argv.push(LldWords::coff_no_error_limit())
        if job.threads > 0 {
            argv.push(f"-threads:{job.threads}")
        }

        argv.push(f"-machine:{machine}")
        if shared {
            argv.push("-dll")
        }

        argv.push(f"-out:{job.output}")

        // With the CRT, -entry would skip its initialization; the entry flag
        // only names the entry when there is no CRT to own it.
        if shared && o->no_entry {
            argv.push("-noentry")
        } else if no_crt && !o->entry.is_empty() {
            argv.push(f"-entry:{o->entry}")
        }

        // Objects carry /DEFAULTLIB for the CRT they were compiled against.
        if no_crt {
            argv.push("-nodefaultlib")
        }

        /// # search path, user's first
        for const *d in o->lib_dirs {
            argv.push(f"-libpath:{*d}")
        }

        if !tc.toolchain_lib.is_empty() {
            argv.push(f"-libpath:{tc.toolchain_lib}")
        }

        for *d in tc.lib_dirs {
            argv.push(f"-libpath:{*d}")
        }

        /// # behavior
        if !o->strip && !o->strip_debug {
            argv.push("-debug")
            // The debug directory names the PDB by file name only, so the
            // program's bytes do not depend on the directory it was linked in.
            argv.push("-pdbaltpath:%_PDB%")
        }

        if o->build_id == "none" {
            argv.push("-build-id:no")
        } else if !o->build_id.is_empty() {
            argv.push("-build-id")
        }

        // The PE timestamps are a hash of the output, not the wall clock, so
        // identical inputs link to identical bytes.
        argv.push("-Brepro")

        if o->f_gc_sections == 1 {
            argv.push("-opt:ref")
        }

        if o->f_gc_sections == 0 {
            argv.push("-opt:noref")
        }

        // lld-link turns ICF on whenever -opt:ref is on. Kairo's --icf is
        // opt-in on every other target, so it is spelled out both ways.
        if o->icf {
            if o->icf_mode == "all" {
                argv.push("-opt:icf")
            } else if o->icf_mode == "safe" {
                argv.push("-opt:safeicf")
            } else {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"unknown --icf-mode {o->icf_mode}; expected safe or all",
                    ),
                )
            }
        } else {
            argv.push("-opt:noicf")
        }

        if !o->map_file.is_empty() {
            argv.push(f"-map:{o->map_file}")
        }

        COFFArgs::_pe_options(o, o->stack_link_size(job.target), &argv, &msgs)
        for const *f in o->ld_flags {
            argv.push(f->copy())
        }

        /// # inputs
        for const *obj in job.objects {
            argv.push(obj->copy())
        }

        if job.lazy_objects.size() > 0 {
            argv.push("-start-lib")
            for const *obj in job.lazy_objects {
                argv.push(obj->copy())
            }

            argv.push("-end-lib")
        }

        for const *spec in o->link_libs {
            COFFArgs::_user_lib(*spec, &argv, &msgs)
        }

        if !no_libs {
            COFFArgs::_default_libs(&tc, o, no_crt, &argv, &msgs)
        }

        return LinkDiag::error_count(msgs) == errs0
    }

    /// PE header and output-file options. Every feature toggle is emitted only
    /// when asked for: lld-link's own defaults (ASLR, NX, TS-aware on) already
    /// match the help text, so an unset flag must leave the line alone.
    priv static fn _pe_options(o:           *LinkerOptions,
                               stack:       i32,
                               @inout argv: [string],
                               @inout msgs: [LinkMessage]) {
        if o->subsystem_set {
            if Toolchain::pe_subsystem_ok(o->subsystem) {
                argv.push(f"-subsystem:{o->subsystem}")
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
            argv.push(f"-pdb:{o->pdb}")
        }

        if !o->def.is_empty() {
            argv.push(f"-def:{o->def}")
        }

        if !o->implib.is_empty() {
            argv.push(f"-implib:{o->implib}")
        }

        // A custom manifest is only valid with /manifest:embed, so naming one
        // implies embedding it.
        if o->manifest || !o->manifest_file.is_empty() {
            argv.push("-manifest:embed")
        }

        if !o->manifest_file.is_empty() {
            argv.push(f"-manifestinput:{o->manifest_file}")
        }

        if o->kill_at {
            argv.push("-kill-at")
        }

        // Windows reads the stack reserve only from the executable's header
        if stack > 0 && !o->shared {
            argv.push(f"-stack:{stack}")
        }

        if o->heap_size > 0 {
            argv.push(f"-heap:{o->heap_size}")
        }

        if o->f_high_entropy_va == 1 {
            argv.push("-highentropyva")
        }

        if o->f_high_entropy_va == 0 {
            argv.push("-highentropyva:no")
        }

        if o->f_dynamicbase == 1 {
            argv.push("-dynamicbase")
        }

        if o->f_dynamicbase == 0 {
            argv.push("-dynamicbase:no")
        }

        if o->f_nxcompat == 1 {
            argv.push("-nxcompat")
        }

        if o->f_nxcompat == 0 {
            argv.push("-nxcompat:no")
        }

        if o->f_guard_cf == 1 {
            argv.push("-guard:cf")
        }

        if o->f_guard_cf == 0 {
            argv.push("-guard:no")
        }

        if o->f_tsaware == 1 {
            argv.push("-tsaware")
        }

        if o->f_tsaware == 0 {
            argv.push("-tsaware:no")
        }
    }

    priv static fn _ignored(o: *LinkerOptions, @inout msgs: [LinkMessage]) {
        if !o->linker_script.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "PE has no linker scripts; place sections with -merge, -section or -order through ld flags",
                ),
            )
        }

        if !o->version_script.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "version scripts are ELF-only; control DLL exports with a .def file passed as an input, or __declspec(dllexport)",
                ),
            )
        }

        if o->export_dynamic {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "--export-dynamic has no MSVC equivalent: an image exports what a .def file or __declspec(dllexport) names",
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

        if !o->emulation.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    "lld-link takes the machine from the target, not an emulation; --emulation ignored",
                ),
            )
        }
    }

    /// `-l foo` is foo.lib: MSVC names a static archive and an import
    /// library the same way, so static: and dynamic: change nothing and the
    /// search path picks. A path to a .lib, .obj or .res goes in as an
    /// input; a .def goes in as -def.
    priv static fn _user_lib(const spec:  string,
                             @inout argv: [string],
                             @inout msgs: [LinkMessage]) {
        var name = spec.copy()
        var mode = ""
        var c    = LinkText::find(spec, ":", 0)
        if c < spec.size() {
            mode = LinkText::slice(spec, 0, c)
            name = LinkText::slice(spec, c + 1, spec.size())
        }

        if !mode.is_empty() && mode != "static" && mode != "dynamic" {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"-l {spec}: unknown kind {mode}; expected static or dynamic",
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

        if LinkText::ends_with(name.copy(), ".def") {
            argv.push(f"-def:{name}")
            return
        }

        if LinkText::contains(name, "/")
            || LinkText::ends_with(name.copy(), ".lib")
            || LinkText::ends_with(name.copy(), ".obj")
            || LinkText::ends_with(name.copy(), ".o")
            || LinkText::ends_with(name.copy(), ".a")
            || LinkText::ends_with(name.copy(), ".res") {
            argv.push(name)
            return
        }

        argv.push(f"{name}.lib")
    }

    /// libc++, the builtins when asked for, the CRT, oldnames (POSIX names
    /// like write -> _write), kernel32.
    priv static fn _default_libs(@inout tc:   Toolchain,
                                 o:           *LinkerOptions,
                                 no_crt:      bool,
                                 @inout argv: [string],
                                 @inout msgs: [LinkMessage]) {
        var cxx_v: [string]
        var crt:   [string]

        if tc.has_manifest {
            if !tc.manifest.has_libcxx && !o->msvc_libs_optional() {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"the sysroot {tc.sysroot} has no libc++ (has_libcxx = false), and Kairo objects need it",
                    ),
                )
            }

            cxx_v = tc.manifest.libcxx_link.copy()
            if !no_crt {
                crt = tc.manifest.libc_link.copy()
            }
        } else {
            var s = COFFArgs::_lib(&tc, "libc++.lib")
            if !s.is_empty() {
                cxx_v.push(s)
            } else {
                var d = COFFArgs::_lib(&tc, "c++.lib")
                if d.is_empty() {
                    if !o->msvc_libs_optional() {
                        msgs.push(
                            LinkDiag::make(
                                LinkSeverity::Error,
                                f"no libc++ for {tc.triple}: neither libc++.lib nor c++.lib is in the library search path, and Kairo objects need it",
                            ),
                        )
                    }
                } else {
                    cxx_v.push(d)
                    msgs.push(
                        LinkDiag::make(
                            LinkSeverity::Warning,
                            "libc++ is only available as an import library (c++.lib): the output needs c++.dll beside it",
                        ),
                    )
                }
            }

            if !no_crt {
                if COFFArgs::_user_links_crt(o) {
                    argv.push("-nodefaultlib:libcmt.lib")
                    argv.push("-nodefaultlib:libvcruntime.lib")
                    argv.push("-nodefaultlib:libucrt.lib")
                } else {
                    crt.push("libcmt.lib")
                    crt.push("libvcruntime.lib")
                    crt.push("libucrt.lib")
                }

                crt.push("oldnames.lib")
            }

            crt.push("kernel32.lib")
        }

        for *x in cxx_v {
            argv.push(x->copy())
        }

        if tc.rtlib == "compiler-rt" && !tc.builtins.is_empty() {
            argv.push(tc.builtins.copy())
        }

        for *x in crt {
            argv.push(x->copy())
        }
    }

    priv static fn _lib(@inout tc: Toolchain, const name: string) -> string {
        if !tc.toolchain_lib.is_empty() {
            var p = LinkText::join(tc.toolchain_lib.copy(), name.copy())
            if LinkFS::is_file(p) {
                return p
            }
        }

        return tc.find_lib_file(name.copy())
    }

    priv static fn _user_links_crt(o: *LinkerOptions) -> bool {
        for *spec in o->link_libs {
            var n = spec->copy()
            var c = LinkText::find(*spec, ":", 0)
            if c < spec->size() {
                n = LinkText::slice(*spec, c + 1, spec->size())
            }

            if LinkText::starts_with(n.copy(), "msvcrt")
                || LinkText::starts_with(n.copy(), "libcmt")
                || LinkText::starts_with(n.copy(), "ucrt")
                || LinkText::starts_with(n.copy(), "libucrt")
                || LinkText::starts_with(n.copy(), "vcruntime")
                || LinkText::starts_with(n.copy(), "libvcruntime") {
                return true
            }
        }

        return false
    }
}
