/// --- The Kairo Project --------------------------- API/Flavor/MachO.k --- ///
///
///   Renders a LinkJob and Toolchain to ld64.lld arguments (Mach-O).
///
///   Decides nothing the Toolchain did not resolve and runs nothing.
///
///   Order is clang's Darwin linker order, so a line from here diffs cleanly
///   against `clang++ -fuse-ld=lld -###` for the same target:
///
///     options, -arch, -platform_version, -syslibroot, -o, -L, rpaths,
///     behavior, objects, user libs, -lc++ -lSystem, builtins
///
///   There is no crt. dyld enters the image through LC_MAIN at _main, so
///   there is nothing to bracket the inputs with and -e works on ordinary
///   dynamic executables.
///
///   Output shape:
///     default     -dynamic (PIE is lld's default and not spelled out)
///     --shared    -dynamic -dylib, plus -install_name @rpath/<file> unless
///                 the ld flags name one. ld64 defaults the install name to
///                 the output path, which bakes the build directory into
///                 every client of the dylib.
///     -fno-pie    -no_pie, x86_64 only: arm64 executables are always PIE
///     --static    rejected. lld does not implement -static, and libSystem
///                 ships only as a dylib.
///
///   ELF-only options with no Mach-O meaning (hash style, relro, -z now,
///   noexecstack, eh-frame-hdr, compressed debug sections) are dropped. The
///   ones whose silent drop would change the output are diagnosed.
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

pub class MachOArgs {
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

        if tc.links_static(o) {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "static Mach-O executables are not supported: lld does not implement -static, and libSystem ships only as a dylib",
                ),
            )

            return false
        }

        var shared  = o->shared
        var no_libs = o->no_libs()
        var arm     = LinkText::starts_with(tc.darwin_arch.copy(), "arm64")

        MachOArgs::_elf_only(o, &msgs)

        /// # options
        argv.push("ld64.lld")
        argv.push(LldWords::no_color())
        argv.push(LldWords::no_error_limit())
        if job.threads > 0 {
            argv.push(f"--threads={job.threads}")
        }

        argv.push("-demangle")
        argv.push("-dynamic")
        if shared {
            argv.push("-dylib")
        }

        if !shared && o->f_pie == 0 {
            if arm {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"-fno-pie: {tc.darwin_arch} Mach-O executables are always position independent",
                    ),
                )
            } else {
                argv.push("-no_pie")
            }
        }

        argv.push("-arch")
        argv.push(tc.darwin_arch.copy())
        argv.push("-platform_version")
        argv.push(tc.platform.copy())
        argv.push(tc.min_version.copy())
        argv.push(tc.sdk_version.copy())
        argv.push("-syslibroot")
        argv.push(tc.sysroot.copy())

        // Only for a --stack-size: the default 8 MiB is raised at start-up,
        // and -stack_size makes every later setrlimit(RLIMIT_STACK) fail.
        var stack = o->stack_link_size(job.target)
        if stack > 0 && !shared {
            argv.push("-stack_size")
            argv.push(LinkText::hex(stack as u64))
        }

        // Only a dylib has an install name; on an executable ld64 would
        // accept and ignore it, so say so instead of looking like it worked.
        if !o->install_name.is_empty() && !shared {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    "--install-name only applies to a dylib (--shared); ignored",
                ),
            )
        }

        if shared && !MachOArgs::_has_flag(o->ld_flags, "-install_name") {
            argv.push("-install_name")
            if !o->install_name.is_empty() {
                argv.push(o->install_name.copy())
            } else {
                argv.push(f"@rpath/{LinkFS::filename(job.output)}")
            }
        }

        if o->headerpad > 0 {
            // ld64.lld reads the size as hex.
            argv.push("-headerpad")
            argv.push(MachOArgs::_hex(o->headerpad))
        }

        argv.push("-o")
        argv.push(job.output.copy())

        /// # search path, user's first
        /// The SDK's usr/lib comes from -syslibroot. A manifest sysroot may list
        /// others, which lld would not find on its own.
        for const *d in tc.search_dirs(o) {
            argv.push(f"-L{*d}")
        }

        for const *r in o->rpath {
            argv.push("-rpath")
            argv.push(r->copy())
        }

        if !o->rpath_origin.is_empty() {
            // Only the two dyld-relative anchors (optionally followed by a
            // subpath): @rpath is what -rpath entries are searched through, so
            // an rpath that is itself @rpath/... would never resolve.
            var ro      = o->rpath_origin.copy()
            var ok      = false
            var anchors = MachOArgs::_anchors()
            for *a in anchors {
                if ro == *a {
                    ok = true
                }

                if LinkText::starts_with(ro.copy(), a->copy() + "/") {
                    ok = true
                }
            }

            if ok {
                argv.push("-rpath")
                argv.push(ro)
            } else {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"--rpath-origin={ro}: expected @loader_path or @executable_path, optionally followed by /<subpath>",
                    ),
                )
            }
        }

        if !no_libs && !tc.toolchain_lib.is_empty() {
            argv.push("-rpath")
            argv.push(tc.toolchain_lib.copy())
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Verbose,
                    f"added -rpath {tc.toolchain_lib}: libc++ is linked from outside the SDK",
                ),
            )
        }

        /// # behavior
        if o->export_dynamic {
            argv.push("-export_dynamic")
        }

        // -fdead-strip is the Mach-O spelling; -fgc-sections maps to it too.
        // An explicit -fno-dead-strip wins over -fgc-sections.
        if o->f_dead_strip == 1 || o->f_dead_strip == -1 && o->f_gc_sections == 1 {
            argv.push("-dead_strip")
        }

        // Each archive is loaded whole, so its unreferenced members (plugin
        // registrars, static initializers) are not dropped by the linker.
        for const *a in o->force_load {
            argv.push("-force_load")
            argv.push(a->copy())
        }

        LldWords::lto_cache(job.lto_cache_dir, true, &argv)

        // -O4: lld -O2 and up compacts dyld's bind opcodes; 3 adds nothing.
        if job.opt_max {
            argv.push("-O3")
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

        // The global symbol table of a linked image cannot go: dyld binds
        // through it. -x drops the locals, -S the debug map.
        if o->strip {
            argv.push("-S")
            argv.push("-x")
        } else if o->strip_debug {
            argv.push("-S")
        }

        if !o->map_file.is_empty() {
            argv.push("-map")
            argv.push(o->map_file.copy())
        }

        // --build-id none is not mapped to -no_uuid: dyld aborts a Mach-O with no
        // LC_UUID at launch, and ld64.lld's UUID is a hash of the output, so it is
        // already reproducible.

        // --entry names a source-level symbol. Mach-O C symbols carry a
        // leading underscore, so main is _main.
        var ld_entry = o->ld_entry()
        if !shared && !o->no_entry && !ld_entry.is_empty() {
            argv.push("-e")
            argv.push("_" + ld_entry)
        }

        for const *s in job.undefined {
            argv.push("-u")
            argv.push(s->copy())
        }

        for const *f in o->ld_flags {
            argv.push(f->copy())
        }

        /// # inputs
        job.push_inputs(job.lazy_objects, "--start-lib", "--end-lib", &argv)

        for const *spec in o->link_libs {
            MachOArgs::user_lib(*spec, o, tc, &argv, &msgs)
        }

        if !no_libs {
            MachOArgs::_default_libs(&tc, &argv, &msgs)
        }

        if arm {
            MachOArgs::_got_calls(&argv)
        }

        return LinkDiag::error_count(msgs) == errs0
    }

    /// For a line with bitcode, the option LLVM's arm64 backend follows
    /// `nonlazybind` under: the bitcode carries the mark, the option belongs
    /// to the process that compiles it (Compiler/Optimize/EagerBind.k). None
    /// when a word of the user's names it, which LLVM would refuse twice. An
    /// archive lld finds for a `-l` word is not looked into.
    priv static fn _got_calls(@inout argv: [string]) {
        var opt     = "aarch64-macho-enable-nonlazybind"
        var bitcode = false
        for const *a in argv {
            if LinkText::contains(*a, opt) {
                return
            }

            bitcode = bitcode
                || !LinkText::starts_with(a->copy(), "-") && LinkJob::holds_bitcode(*a)
        }

        if bitcode {
            argv.push("-mllvm")
            argv.push("-" + opt)
        }
    }

    /// Options that mean something on ELF and nothing here. Diagnosed only
    /// where dropping them silently changes the output.
    priv static fn _elf_only(o: *LinkerOptions, @inout msgs: [LinkMessage]) {
        if !o->linker_script.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "Mach-O has no linker scripts; lay out sections with -sectcreate, -segaddr or -order_file through ld flags",
                ),
            )
        }

        if !o->version_script.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "version scripts are ELF-only; control exports with -exported_symbols_list <file> through ld flags",
                ),
            )
        }

        if !o->rpath_link.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    "-rpath-link has no Mach-O equivalent; ignored",
                ),
            )
        }

        if !o->emulation.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    "--emulation is ELF-only; ignored",
                ),
            )
        }

        if !o->dynamic_linker.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    "Mach-O executables always load through /usr/lib/dyld; --dynamic-linker ignored",
                ),
            )
        }
    }

    /// `-l foo`, `-l static:foo`, `-l dynamic:foo`, `-l weak:foo`,
    /// `-l framework:Foo`, or a path to an archive, object, dylib or .tbd,
    /// which goes in as an input.
    pub static fn user_lib(const spec:  string,
                           o:           *LinkerOptions,
                           const tc:    Toolchain,
                           @inout argv: [string],
                           @inout msgs: [LinkMessage]) {
        var name = spec.copy()
        var mode = ""
        var c    = LinkText::kind_end(spec)
        if c < spec.size() {
            mode = LinkText::slice(spec, 0, c)
            name = LinkText::slice(spec, c + 1, spec.size())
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

        if mode == "framework" {
            argv.push("-framework")
            argv.push(name)
            return
        }

        if LinkText::contains(name, "/")
            || LinkText::ends_with(name.copy(), ".a")
            || LinkText::ends_with(name.copy(), ".o")
            || LinkText::ends_with(name.copy(), ".dylib")
            || LinkText::ends_with(name.copy(), ".tbd") {
            argv.push(name)
            return
        }

        if mode == "static" {
            // No -Bstatic: ld64 takes the first of libfoo.dylib / libfoo.tbd /
            // libfoo.a in each directory, so a static request is a path.
            var a = MachOArgs::_find_archive(name, o, tc)
            if a.is_empty() {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"-l static:{name}: no lib{name}.a in the library search path",
                    ),
                )

                return
            }

            argv.push(a)
            return
        }

        if mode == "weak" {
            argv.push(f"-weak-l{name}")
            return
        }

        if !mode.is_empty() && mode != "dynamic" {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"-l {spec}: unknown kind {mode}; expected static, dynamic, weak or framework",
                ),
            )

            return
        }

        argv.push(f"-l{name}")
    }

    priv static fn _find_archive(const name: string,
                                 o:          *LinkerOptions,
                                 const tc:   Toolchain) -> string {
        var file = f"lib{name}.a"
        for *d in o->lib_dirs {
            var p = LinkText::join(d->copy(), file.copy())
            if LinkFS::is_file(p) {
                return p
            }
        }

        if !tc.toolchain_lib.is_empty() {
            var p = LinkText::join(tc.toolchain_lib.copy(), file.copy())
            if LinkFS::is_file(p) {
                return p
            }
        }

        for const *d in tc.lib_dirs {
            var p = LinkText::join(d->copy(), file.copy())
            if LinkFS::is_file(p) {
                return p
            }
        }

        return ""
    }

    /// libc++ (Kairo objects always need it; the SDK's libc++.tbd re-exports
    /// libc++abi), libSystem (libc, libm, pthread, the unwinder, dyld's
    /// stub binder), then the builtins archive when one was found. Matches
    /// clang: -lc++ -lSystem <resource>/lib/darwin/libclang_rt.<os>.a
    priv static fn _default_libs(@inout tc:   Toolchain,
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
        }

        if cxx_v.is_empty() {
            cxx_v.push("-lc++")
        }

        if libc.is_empty() {
            libc.push("-lSystem")
        }

        for *x in cxx_v {
            argv.push(x->copy())
        }

        for *x in libc {
            argv.push(x->copy())
        }

        if !tc.builtins.is_empty() {
            argv.push(tc.builtins.copy())
        }
    }

    priv static fn _anchors() -> [string] {
        var v: [string]
        v.push("@loader_path")
        v.push("@executable_path")
        return v
    }

    priv static fn _hex(n: i32) -> string {
        var digits = "0123456789abcdef"
        var out    = ""
        var v      = n
        while v > 0 {
            var d = ((v % 16) as usize)
            out = LinkText::slice(digits, d, d + 1) + out
            v   = v / 16
        }

        return out
    }

    priv static fn _has_flag(const xs: [string], const f: string) -> bool {
        for const *x in xs {
            if *x == f {
                return true
            }
        }

        return false
    }
}
