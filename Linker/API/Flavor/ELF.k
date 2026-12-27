/// --- The Kairo Project ----------------------------- API/Flavor/ELF.k --- ///
///
///   Renders a LinkJob and Toolchain to ld.lld arguments (ELF).
///
///   Decides nothing the Toolchain did not resolve and runs nothing.
///
///   Order is clang's Gnu linker order, so a line from here diffs cleanly
///   against `clang++ -###` for the same target:
///
///     options, -o, crt startup, crtbegin, -L, rpaths, objects,
///     user libs, default libs, crtend, crt end
///
///   Output shape:
///     --shared                  -shared, crtbeginS/crtendS, no crt1
///     --static -fpie            static PIE: rcrt1.o, -static -pie
///                               --no-dynamic-linker
///     --static (or static-only) -static, crt1.o, crtbeginT.o
///     default on Linux          -pie, Scrt1.o, crtbeginS.o
///     -fno-pie                  -no-pie, crt1.o, crtbegin.o
///
///   Static links wrap the default libraries in one --start-group: libc++,
///   the unwinder, the builtins and libc reference each other in cycles, and
///   ordering them by hand is how static musl links break.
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
import API::Flavor::Image::ImageScript
import API::Flavor::LldWords::LldWords
import API::HostSystem::HostSystem
import API::LinkDiag::{
    LinkDiag,
    LinkMessage,
    LinkSeverity,
}
import API::LinkJob::LinkJob
import API::Text::LinkText
import API::Toolchain::Toolchain

pub class ELFArgs {
    /// The generated linker script (ImageScript) of `kind`, written to a temp
    /// file the link removes (LinkJob::temp_files): the --image given, or
    /// "flat" for the ELF of 16-bit code (LinkerOptions::flat16). An --image
    /// that is a raw binary links to job.flat_elf, set where `-o` is written
    priv static fn _image(const kind:  string,
                          @inout job:  LinkJob,
                          const tc:    Toolchain,
                          @inout argv: [string],
                          @inout msgs: [LinkMessage]) {
        var *o = job.opts
        if !o->linker_script.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "--image generates the linker script; it cannot be combined with --linker-script",
                ),
            )

            return
        }

        var text = ImageScript::text(
            kind,
            tc.arch,
            tc.env == "code16",
            o->entry,
            o->image_base,
            o->stack_budget(job.target),
            o->tls_block,
            &msgs,
        )

        if text.is_empty() {
            return
        }

        var path = LinkFS::temp_file("kairo-image", "ld", job.output)
        if path.is_empty() || !LinkFS::write(path, text) {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "cannot write the linker script for --image",
                ),
            )

            return
        }

        job.temp_files.push(path.copy())
        argv.push("-T")
        argv.push(path)
        // FlatImage cuts the file by PT_LOAD: without -n, lld puts the ELF
        // and program headers in the first one when the base is not page
        // aligned, and they would open the image.
        if ImageScript::is_binary(kind) {
            argv.push("--nmagic")
        }

        if ImageScript::split_code(kind, tc.env == "code16") {
            argv.push("--no-check-sections")
        }
    }

    /// The main thread's TLS block of a link with no --image
    /// (ImageScript::tls_block_script), as a script lld inserts after .bss.
    pub static fn tls_block(@inout job:  LinkJob,
                            @inout argv: [string],
                            @inout msgs: [LinkMessage]) {
        ELFArgs::_script(
            ImageScript::tls_block_script(),
            "the main thread's TLS block",
            &job,
            &argv,
            &msgs,
        )
    }

    /// The TLS template's bounds: as --defsym words beside the start code of
    /// a --freestanding link (tls_block), else as a script that defines the
    /// ones referred to (ImageScript::tls_bounds_script).
    pub static fn tls_bounds(@inout job:  LinkJob,
                             @inout argv: [string],
                             @inout msgs: [LinkMessage]) {
        if job.opts->tls_block {
            for *w in ImageScript::tls_bounds() {
                argv.push(w->copy())
            }

            return
        }

        ELFArgs::_script(
            ImageScript::tls_bounds_script(),
            "the TLS template's bounds",
            &job,
            &argv,
            &msgs,
        )
    }

    /// Hands lld the script `text`, in a temp file the link removes.
    priv static fn _script(const text:  string,
                           const what:  string,
                           @inout job:  LinkJob,
                           @inout argv: [string],
                           @inout msgs: [LinkMessage]) {
        var path = LinkFS::temp_file("kairo-tls", "ld", job.output)
        if path.is_empty() || !LinkFS::write(path, text) {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"cannot write the linker script for {what}",
                ),
            )

            return
        }

        job.temp_files.push(path.copy())
        argv.push("-T")
        argv.push(path)
    }

    /// whether a link input is a shared object (`libx.so`, `libx.so.1`).
    static fn any_shared_object(const objects: [string]) -> bool {
        for const *f in objects {
            if f->ends_with(".so") || ".so." in *f {
                return true
            }
        }

        return false
    }

    static fn build(@inout job:  LinkJob,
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

        var shared = o->shared
        // The --image whose script lays the output out. 16-bit code with the
        // library takes the flat one with no --image too, and stays an ELF
        var image = if (o->flat16) => ("flat") else => o->image.copy()
        // An executable that takes no start code, no C library and no shared
        // object has nothing for a loader to load, so it names none: static,
        // whatever the root's manifest says or whether it has one.
        // --dynamic-linker still asks for one.
        var bare_exe = !shared
            && o->no_sysroot_files()
            && o->link_libs.is_empty()
            && o->dynamic_linker.is_empty()
            && !ELFArgs::any_shared_object(job.objects)
        var want_stat  = tc.links_static(o) || bare_exe
        var is_linux   = LinkText::starts_with(tc.os.copy(), "linux")
        var static_pie = want_stat && !shared && o->f_pie == 1
        var pie        = !shared && !want_stat && (o->f_pie == 1 || o->f_pie == -1 && is_linux)
        var dyn_exe    = !shared && !want_stat
        var no_crt     = o->no_crt || o->no_entry
        var no_libs    = o->no_libs()

        if shared && tc.static_only {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"cannot build a shared library: the sysroot {tc.sysroot} for {tc.triple} is static-only (no dynamic loader or libc.so); pass --target for a dynamic target, e.g. --target=x86_64-linux-gnu",
                ),
            )

            return false
        }

        if shared && o->static_link {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "--shared and --static are mutually exclusive",
                ),
            )

            return false
        }

        /// # options
        argv.push("ld.lld")
        argv.push(LldWords::no_color())
        argv.push(LldWords::no_error_limit())
        if job.threads > 0 {
            argv.push(f"--threads={job.threads}")
        }

        // lld's LTO runs at -O2 unless told; its code generation level
        // follows this one. -O4 compiles at 3, so it links at 3.
        if job.lto != "off" {
            argv.push(f"--lto-O{job.opt_level}")
        }

        // Native objects and shared libraries are checked for vtables of
        // their own (by their type info): a class one of them can see keeps
        // its virtual calls. One native vtable with no type info turns the
        // whole thing off, with a message on every link; libunwind's are
        // built -fno-rtti, and no Kairo or C++ class derives from them.
        if job.whole_program_vtables {
            argv.push("--lto-whole-program-visibility")
            argv.push("--lto-validate-all-vtables-have-type-infos")
            argv.push("--lto-known-safe-vtables=_ZTVN9libunwind*")
        }

        if job.opt_max {
            // lld -O2 and up tail-merges strings and points a branch to an
            // unconditional branch at its target; 3 adds nothing past 2.
            argv.push("-O3")

            // Relative relocations packed as RELR: only where the loader
            // reads DT_RELR, the bundled musl and glibc 2.36 on. A glibc of
            // unknown version gets none.
            var glibc = tc.manifest.glibc_version.copy()
            var relr = (tc.has_manifest && tc.libc == "musl")
                || (tc.libc == "glibc"
                    && !glibc.is_empty()
                    && !Toolchain::version_less(glibc, "2.36"))
            if relr {
                argv.push("-z")
                argv.push("pack-relative-relocs")
            }
        }

        // Thin LTO's compiled modules, and a bitcode archive's, are reused
        // across links. Capped so the cache cannot grow without bound; lld
        // prunes it.
        if !job.lto_cache_dir.is_empty() {
            argv.push(f"--thinlto-cache-dir={job.lto_cache_dir}")
            argv.push("--thinlto-cache-policy=cache_size_bytes=4g")
        }

        if !tc.emulation.is_empty() {
            argv.push("-m")
            argv.push(tc.emulation.copy())
        }

        if tc.pass_sysroot {
            argv.push(f"--sysroot={tc.sysroot}")
        }

        // MIPS: sysv only, as clang's driver links it. Its ABI sorts .dynsym
        // by GOT order and .gnu.hash wants bucket order, so lld refuses
        // .gnu.hash outright and the "gnu" default would fail every MIPS link.
        var hs = o->hash_style.copy()
        if LinkText::starts_with(tc.arch.copy(), "mips") && (hs == "gnu" || hs == "both") {
            hs = "sysv"
        }

        if !want_stat && !hs.is_empty() {
            argv.push(f"--hash-style={hs}")
        }

        // An empty value (--build-id=) means "the default", not "no note": the
        // note is what debuggers and symbol servers key on, and dropping the
        // flag would silently turn it off only for people who wrote it.
        var bid = o->build_id.copy()
        if bid.is_empty() {
            bid = "fast"
        }

        // An image has no place for the note: a raw binary has no notes,
        // and a Multiboot2 header must stay in the file's first bytes.
        if image.is_empty() {
            argv.push(f"--build-id={bid}")
        }

        if o->f_eh_frame_hdr != 0 {
            argv.push("--eh-frame-hdr")
        }

        // Nothing applies RELRO to an image, and lld lays a relro section the
        // --image script does not name (.fini_array, .got) beside the
        // thread-local ones, where it takes their PT_TLS program header.
        var relro = if (image.is_empty()) => (o->f_relro) else => 0
        if relro == 1 {
            argv.push("-z")
            argv.push("relro")
        }

        if relro == 0 {
            argv.push("-z")
            argv.push("norelro")
        }

        // The first call through a lazy PLT entry runs the loader's resolver,
        // which saves the C convention's argument registers and no others: a
        // caller of a `@preserve_most` function in an object of any compiler
        // may keep a value in one. So a link for a loader that binds lazily
        // says `-z now`; musl's never does, and a static link or an image has
        // no loader. The user's `-z lazy` comes later on the line, and lld
        // takes the last.
        var lazy_loader = (shared || dyn_exe)
            && image.is_empty()
            && (tc.libc == "glibc" || tc.libc == "bsd")
        if o->now || lazy_loader {
            argv.push("-z")
            argv.push("now")
        }

        if o->z_noexecstack {
            argv.push("-z")
            argv.push("noexecstack")
        }

        // PT_GNU_STACK's p_memsz is the main thread's stack where the kernel
        // reads it, and the default size of a thread a static musl binary
        // makes. A shared library carries it too: musl's loader raises the
        // default thread stack from every DSO it maps. An image's stack is
        // its linker script's.
        var stack = o->stack_link_size(job.target)
        if stack > 0 && image.is_empty() {
            argv.push("-z")
            argv.push(f"stack-size={stack}")
        }

        if shared {
            argv.push("-shared")
        } else if static_pie {
            argv.push("-static")
            argv.push("-pie")
            argv.push("--no-dynamic-linker")
            argv.push("-z")
            argv.push("text")
        } else if want_stat {
            argv.push("-static")
        } else if pie {
            argv.push("-pie")
        } else {
            argv.push("-no-pie")
        }

        if dyn_exe {
            if tc.dynamic_linker.is_empty() {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"no known dynamic linker for {tc.triple}; pass --dynamic-linker",
                    ),
                )
            } else {
                argv.push("-dynamic-linker")
                argv.push(tc.dynamic_linker.copy())
            }
        }

        // A raw binary is cut from an ELF after the link (FlatImage): lld's
        // own raw output makes no PT_TLS, which zeroes TP-relative offsets.
        argv.push("-o")
        if ImageScript::is_binary(o->image) {
            job.flat_elf = job.output.copy() + ".elf"
            argv.push(job.flat_elf.copy())
        } else {
            argv.push(job.output.copy())
        }

        /// # crt startup
        var pic_crt = shared || pie || static_pie
        var begin_v = if (pic_crt) => ("S") else => (if (want_stat) => ("T") else => "")
        var end_v   = if (pic_crt) => ("S") else => ""

        if !no_crt {
            if tc.has_manifest && !tc.manifest.crt_startup.is_empty() {
                for *n in tc.manifest.crt_startup {
                    var is_start = *n == "crt1.o" || *n == "Scrt1.o" || *n == "rcrt1.o"
                    if shared && is_start {
                        continue
                    }

                    var name = n->copy()
                    if is_start && static_pie {
                        name = "rcrt1.o"
                    } else if is_start && pie {
                        name = "Scrt1.o"
                    }

                    ELFArgs::_crt(&tc, name, &argv, &msgs)
                }
            } else {
                if !shared {
                    var c1 = if (static_pie) => ("rcrt1.o")
                             else => (if (pie) => ("Scrt1.o") else => "crt1.o")
                    ELFArgs::_crt(&tc, c1, &argv, &msgs)
                }

                ELFArgs::_crt(&tc, "crti.o", &argv, &msgs)
            }

            var cb = tc.crt_object("crtbegin", begin_v)
            if !cb.is_empty() {
                argv.push(cb)
            }
        }

        /// # search path, user's first
        for const *d in tc.search_dirs(o) {
            argv.push(f"-L{*d}")
        }

        // A static image has no dynamic section to carry a DT_RUNPATH, and lld
        // would leave an unused one in a static PIE; say so instead of emitting
        // a flag that does nothing.
        if want_stat && !o->rpath.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    "--rpath has no effect on a static link (there is no dynamic section); dropped",
                ),
            )
        }

        if !want_stat {
            for *r in o->rpath {
                argv.push("-rpath")
                argv.push(r->copy())
            }
        }

        if !want_stat && !no_libs && !tc.toolchain_lib.is_empty() {
            argv.push("-rpath")
            argv.push(tc.toolchain_lib.copy())
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Verbose,
                    f"added -rpath {tc.toolchain_lib}: libc++ is linked from outside the system library directories",
                ),
            )
        }

        for *r in o->rpath_link {
            argv.push("-rpath-link")
            argv.push(r->copy())
        }

        /// # host libraries (the default build's glibc floor)
        if job.target->host_mode == "floor" && tc.libc == "glibc" && tc.has_manifest {
            job.glibc_floor = tc.manifest.glibc_version.copy()
            ELFArgs::_scan_host_libs(&job, tc, want_stat, &msgs)
            // A host shared library was linked against the host's glibc, and
            // the floor's libc.so stubs lack its newer symbol versions; lld
            // would reject them. What that means for the program is said
            // after the link (Link::execute), from the library's VERNEED.
            if !job.host_shared.is_empty() {
                argv.push("--allow-shlib-undefined")
            }
        }

        /// # behavior
        if o->export_dynamic {
            argv.push("--export-dynamic")
        }

        if o->f_gc_sections == 1 {
            argv.push("--gc-sections")
            // the program reads the panic sites between the section's
            // __start_ and __stop_ symbols, which lld takes for no use of it
            argv.push("-z")
            argv.push("nostart-stop-gc")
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

        if !o->linker_script.is_empty() {
            argv.push("-T")
            argv.push(o->linker_script.copy())
        }

        if !image.is_empty() {
            ELFArgs::_image(image, &job, tc, &argv, &msgs)
        } else if o->tls_block {
            // an --image holds the block in its own .bss (ImageScript::text)
            ELFArgs::tls_block(&job, &argv, &msgs)
        }

        if !o->version_script.is_empty() {
            argv.push(f"--version-script={o->version_script}")
        }

        if !o->map_file.is_empty() {
            argv.push(f"--Map={o->map_file}")
        }

        if !o->compress_debug.is_empty() && o->compress_debug != "none" {
            argv.push(f"--compress-debug-sections={o->compress_debug}")
        }

        // With crt, main is called by crt1 and the ELF entry is _start. The
        // entry flag only names the ELF entry when there is no crt to do it.
        // An --image script names its own (__kairo_start, the start code that
        // calls the entry): -e would win over it, and a loader would jump past
        // the start code.
        var ld_entry = o->ld_entry()
        if no_crt && !shared && !o->no_entry && !ld_entry.is_empty() && image.is_empty() {
            argv.push("-e")
            argv.push(ld_entry)
        }

        if o->tls_bounds {
            ELFArgs::tls_bounds(&job, &argv, &msgs)
        }

        for const *s in job.undefined {
            argv.push(f"--undefined={*s}")
        }

        for *f in o->ld_flags {
            argv.push(f->copy())
        }

        /// # sanitizer runtimes, whole and ahead of the objects as clang
        /// links them: their interceptors must define the libc names before
        /// any library does, and the .syms list keeps those names exported
        /// for the libraries the program loads.
        for *a in tc.sanitizer_rt {
            argv.push("--whole-archive")
            argv.push(a->copy())
            argv.push("--no-whole-archive")
            var syms = a->copy() + ".syms"
            if LinkFS::is_file(syms) {
                argv.push(f"--dynamic-list={syms}")
            }
        }

        /// # inputs
        job.push_inputs(job.lazy_objects, "--start-lib", "--end-lib", &argv)

        for *spec in o->link_libs {
            ELFArgs::user_lib(*spec, want_stat, &argv, &msgs)
        }

        if !no_libs {
            // Only --native asks: its libc++ is an archive unless a
            // library on the link already loads the shared one.
            var shared_cxx = false
            if !want_stat && !tc.native_bundle.is_empty() {
                var libs = ELFArgs::_linked_libs(job, tc, want_stat)
                for *p in libs {
                    if HostSystem::lib_needs(*p).libcxx {
                        shared_cxx = true
                        break
                    }
                }
            }

            ELFArgs::_default_libs(tc, want_stat, shared_cxx, &argv, &msgs)
            // What the sanitizer runtimes call in glibc, as clang adds it:
            // --no-as-needed, since only the runtime's archives use them.
            if !tc.sanitizer_rt.is_empty() {
                argv.push("--no-as-needed")
                argv.push("-lpthread")
                argv.push("-lrt")
                argv.push("-lm")
                argv.push("-ldl")
                argv.push("-lresolv")
            }
        }

        /// # crt end
        if !no_crt {
            var ce = tc.crt_object("crtend", end_v)
            if !ce.is_empty() {
                argv.push(ce)
            }

            if tc.has_manifest && !tc.manifest.crt_end.is_empty() {
                for *n in tc.manifest.crt_end {
                    ELFArgs::_crt(&tc, *n, &argv, &msgs)
                }
            } else {
                ELFArgs::_crt(&tc, "crtn.o", &argv, &msgs)
            }
        }

        return LinkDiag::error_count(msgs) == errs0
    }

    /// The library files the link names: each -l resolved as lld will resolve
    /// it (Toolchain::search_dirs), each path given to -l, and each shared object
    /// named as an input.
    priv static fn _linked_libs(const job: LinkJob,
                                const tc:  Toolchain,
                                want_stat: bool) -> [string] {
        var *o = job.opts
        // a -l the link refuses is reported where its words are written
        var words: [string]
        var msgs:  [LinkMessage]
        for *spec in o->link_libs {
            ELFArgs::user_lib(*spec, want_stat, &words, &msgs)
        }

        // one that is not found is lld's to report
        var all = true
        var found = HostSystem::find_libs(
            words,
            tc.search_dirs(o),
            want_stat,
            tc,
            &all,
        )

        for const *obj in job.objects {
            if HostSystem::is_shared(*obj) && LinkFS::is_file(*obj) {
                found.push(obj->copy())
            }
        }

        return found
    }

    /// The linked libraries that lie outside the sysroot. Shared ones go into
    /// job.host_shared; a static archive from a host dir is warned about,
    /// since what it needs from glibc is invisible once it is linked in.
    priv static fn _scan_host_libs(@inout job:  LinkJob,
                                   const tc:    Toolchain,
                                   want_stat:   bool,
                                   @inout msgs: [LinkMessage]) {
        var found = ELFArgs::_linked_libs(job, tc, want_stat)
        for *p in found {
            if HostSystem::under(*p, tc.sysroot) {
                continue
            }

            if HostSystem::is_shared(*p) {
                var dup = false
                for *h in job.host_shared {
                    if *h == *p {
                        dup = true
                    }
                }

                if !dup {
                    job.host_shared.push(p->copy())
                }

                continue
            }

            if !LinkText::ends_with(p->copy(), ".a") {
                continue
            }

            var host_dir = false
            var pdir     = LinkFS::real(LinkFS::parent(*p))
            for const *d in tc.host_lib_dirs {
                if LinkFS::real(d->copy()) == pdir {
                    host_dir = true
                }
            }

            if !host_dir {
                continue
            }

            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    f"{*p} is a static archive from the host system: it was built against the host's glibc, and linking it can silently raise the glibc this program needs above the floor ({job.glibc_floor}); link its shared library instead, or build it against the floor",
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
    /// object or shared library, which goes in as an input.
    pub static fn user_lib(const spec:  string,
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

        // `-l :file`: lld looks for a file of that name in the -L directories
        if LinkText::starts_with(name.copy(), ":") {
            argv.push(f"-l{name}")
            return
        }

        if LinkText::contains(name, "/")
            || LinkText::ends_with(name.copy(), ".a")
            || LinkText::ends_with(name.copy(), ".o")
            || LinkText::ends_with(name.copy(), ".so") {
            argv.push(name)
            return
        }

        if mode == "dynamic" && want_stat {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"-l dynamic:{name} cannot be satisfied by a static link",
                ),
            )

            return
        }

        if mode == "static" && !want_stat {
            argv.push("-Bstatic")
            argv.push(f"-l{name}")
            argv.push("-Bdynamic")
            return
        }

        argv.push(f"-l{name}")
    }

    /// libc++ (Kairo objects always need it), libm, the unwinder, the
    /// builtins, libc. Dynamic order matches clang on glibc/libgcc exactly:
    ///   -lc++ -lc++abi -lm -lgcc_s -lgcc -lc -lgcc_s -lgcc
    priv static fn _default_libs(const tc:    Toolchain,
                                 want_stat:   bool,
                                 shared_cxx:  bool,
                                 @inout argv: [string],
                                 @inout msgs: [LinkMessage]) {
        var cxx_v: [string]
        var libc:  [string]
        var libm            = false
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
        } else if !tc.native_bundle.is_empty() {
            // --native: the bundled libc++ by path, never by -L (that dir's
            // libc would win over the host's), and the host's libc. A library
            // that loads libc++.so.1 rules the archives out: two copies in one
            // process fail before main.
            if shared_cxx {
                cxx_v.push("-lc++")
                cxx_v.push("-lc++abi")
            } else {
                var nb = LinkText::join(tc.native_bundle.copy(), "lib")
                cxx_v.push(LinkText::join(nb.copy(), "libc++.a"))
                cxx_v.push(LinkText::join(nb.copy(), "libc++abi.a"))
            }

            if tc.libc == "glibc" {
                libc.push("-lpthread")
            }

            libc.push("-lc")
            libm = true
        } else {
            cxx_v.push("-lc++")
            cxx_v.push("-lc++abi")
            libc.push("-lc")
            libm = true
        }

        var rt: [string]
        if tc.rtlib == "compiler-rt" {
            if !tc.builtins.is_empty() {
                rt.push(tc.builtins.copy())
            }
        } else {
            rt.push("-lgcc")
        }

        // A manifest's libcxx_link already names its unwinder.
        var uw: [string]
        if !tc.has_manifest {
            var nb_uw = LinkText::join(
                LinkText::join(tc.native_bundle.copy(), "lib"),
                "libunwind.a",
            )

            if tc.unwindlib == "libunwind"
                && !tc.native_bundle.is_empty()
                && LinkFS::is_file(nb_uw) {
                uw.push(nb_uw)
            } else if tc.unwindlib == "libunwind" {
                uw.push("-lunwind")
            } else if tc.unwindlib == "libgcc" {
                uw.push(if (want_stat) => ("-lgcc_eh") else => "-lgcc_s")
            }
        }

        if want_stat {
            argv.push("--start-group")
            ELFArgs::_append(&argv, cxx_v)
            if libm {
                argv.push("-lm")
            }

            ELFArgs::_append(&argv, uw)
            ELFArgs::_append(&argv, rt)
            ELFArgs::_append(&argv, libc)
            argv.push("--end-group")
            return
        }

        ELFArgs::_append(&argv, cxx_v)
        if libm {
            argv.push("-lm")
        }

        ELFArgs::_append(&argv, uw)
        ELFArgs::_append(&argv, rt)
        ELFArgs::_append(&argv, libc)
        ELFArgs::_append(&argv, uw)
        ELFArgs::_append(&argv, rt)
    }

    priv static fn _append(@inout argv: [string], const xs: [string]) {
        for const *x in xs {
            argv.push(x->copy())
        }
    }
}
