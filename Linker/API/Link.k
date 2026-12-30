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
import API::LLDRunner::{
    LLDRun,
    LLDRunner,
}
import API::LinkABI::{
    LinkABI,
    LinkedNames,
}
import API::LinkDiag::{
    LinkDiag,
    LinkMessage,
    LinkSeverity,
}
import API::LinkJob::LinkJob
import API::Text::LinkText
import API::Toolchain::Toolchain
import Config::Linker::LinkerOptions
import Config::Target::{
    ObjectFormat,
    TargetOptions,
}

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

/// The files a link names beside its inputs (Link::named_files).
pub struct NamedFiles {
    /// Those of the raw linker words and --force-load first, `raw` of them, then
    /// those that a linker script among the inputs names, and then those of the
    /// `-l`s in the order lld reads them.
    pub var files: [string]
    pub var raw:   usize    = 0
    /// The input that names files[raw + i].
    pub var scripts: [string]
    /// Those between --start-lib and --end-lib, which lld takes as an archive's
    /// members.
    pub var lazy: [string]
    /// Those that a file of the link asks for itself (Link::add_libraries), after
    /// all others. lld opens none for an archive's member it does not link.
    pub var asked: [string]
    /// Those of `files` that lld takes whole, every member of the archive; with
    /// `all_whole`, an archive among the inputs too.
    pub var whole:     [string]
    pub var all_whole: bool     = false
    /// False when the driver cannot tell which file lld opens for a word: a
    /// `-l` or a file that is not found, a framework that is not the system's, a
    /// path the SDK has too, or a raw word that changes the lookup or names a
    /// file of words that cannot be read. The list may then lack a file, and
    /// holds both the shared library and the archive a `-l` finds when a raw
    /// word leaves that choice open.
    pub var known: bool = true
}

/// A raw linker flag written in one word with its value, and what
/// Link::_words writes in place of the flag.
struct RawFlag {
    var flag: string
    var lead: string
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

    /// The files the command line names for lld beside its inputs: what `-l`
    /// finds, the archives of --force-load, a linker script, the files among the
    /// raw linker words, and those that a script among any of them or `inputs`
    /// names. The driver picks the runtime by what they define and call.
    ///
    /// The raw words stand ahead of every input, and can have the linker take an
    /// archive whole, which --force-load always does. A file of words among them
    /// is replaced by its words in `o`: it is read once, and lld gets what the
    /// driver saw.
    ///
    /// The toolchain is resolved as the plan resolves it: it has the search
    /// path, and a sysroot's manifest can make every link static, which decides
    /// between libfoo.so and libfoo.a. A command line with no library, no raw
    /// word and no script does without. A target that does not resolve is the
    /// plan's to report.
    pub static fn named_files(target:       *TargetOptions,
                              o:            *LinkerOptions,
                              const inputs: [string]) -> NamedFiles {
        var scripts: [string]
        for const *p in inputs {
            if !HostSystem::script_operands(*p).is_empty() {
                scripts.push(p->copy())
            }
        }

        var out                 = NamedFiles{}
        var tc                  = Toolchain()
        var msgs: [LinkMessage]
        var alone = scripts.is_empty()
            && o->link_libs.is_empty()
            && o->ld_flags.is_empty()
            && o->force_load.is_empty()
            && o->linker_script.is_empty()
        if alone || !tc.resolve(target, o, &msgs) {
            return out
        }

        o->ld_flags = LLDRunner::read_words(Link::_argv0(tc), o->ld_flags)
        var stat = Link::_starts_static(o, tc)
        var read = Link::_keeps_lookup(o->ld_flags)
        out.known = read
        Link::_open(o, tc, [], stat, read, &out)
        out.raw = out.files.size()
        for const *s in scripts {
            Link::_open(o, tc, [s->copy()], stat, read, &out)
            while out.raw + out.scripts.size() < out.files.size() {
                out.scripts.push(s->copy())
            }
        }

        var rest: [string]
        if !o->linker_script.is_empty() {
            rest.push(o->linker_script.copy())
        }

        rest.append(Link::_lib_words(o, tc))
        Link::_open(o, tc, rest, stat, read, &out)
        return out
    }

    /// Adds to `out` the files that lld opens, after every other, for `names`, the
    /// libraries that objects of an ELF link name (LinkedNames::libraries).
    pub static fn add_libraries(target:      *TargetOptions,
                                o:           *LinkerOptions,
                                const names: [string],
                                @inout out:  NamedFiles) {
        var tc                  = Toolchain()
        var msgs: [LinkMessage]
        if "--no-dependent-libraries" in o->ld_flags || !tc.resolve(target, o, &msgs) {
            return
        }

        var n     = out.files.size()
        var words = Link::_lib_words(o, tc)
        for const *s in names {
            words.push("--asked=" + *s)
        }

        Link::_open(
            o,
            tc,
            words,
            Link::_starts_static(o, tc),
            Link::_keeps_lookup(o->ld_flags),
            &out,
        )

        for var i = n; i < out.files.size(); ++i {
            out.asked.push(out.files[i].copy())
        }
    }

    /// The libraries that the Mach-O library `from` re-exports, as ld64.lld finds
    /// them; `all` is made false when it lacks one.
    pub static fn reexports(target:      *TargetOptions,
                            o:           *LinkerOptions,
                            const from:  string,
                            const names: LinkedNames,
                            @inout all:  bool) -> [string] {
        var out:  [string]
        var msgs: [LinkMessage]
        var tc                  = Toolchain()
        if names.reexports.is_empty() || !tc.resolve(target, o, &msgs) {
            return out
        }

        var rpaths = names.rpaths.copy()
        rpaths.append(o->rpath.copy())
        for var i: usize = 1; i < o->ld_flags.size(); ++i {
            if o->ld_flags[i - 1] == "-rpath" {
                rpaths.push(o->ld_flags[i].copy())
            }
        }

        var dirs = Link::_dirs(o, tc)
        for const *n in names.reexports {
            var p = HostSystem::find_reexport(*n, from, dirs, rpaths, tc)
            if !p.is_empty() {
                out.push(p)
            } else if !LinkText::starts_with(n->copy(), "/usr/lib/")
                && !LinkText::starts_with(n->copy(), "/System/") {
                // no library of the system's holds Kairo code
                all = false
            }
        }

        return out
    }

    /// The directories lld looks for a library in, in its order.
    priv static fn _dirs(o: *LinkerOptions, const tc: Toolchain) -> [string] {
        var dirs = tc.search_dirs(o)
        for const *w in Link::_words(o->ld_flags, tc) {
            if LinkText::starts_with(w->copy(), "-L") {
                dirs.push(LinkText::slice(*w, 2, w->size()))
            }
        }

        dirs.append(tc.own_dirs())
        return dirs
    }

    /// The name of the lld that a link for `tc` runs, by which it reads a file of
    /// words.
    priv static fn _argv0(const tc: Toolchain) -> string {
        if tc.format == ObjectFormat::MachO {
            return "ld64.lld"
        }

        var is_link = tc.format == ObjectFormat::Coff && (tc.libc == "msvc" || tc.libc == "uefi")
        return if (is_link) => ("lld-link") else => "ld.lld"
    }

    /// Whether lld starts out passing over shared libraries. wasm-ld starts
    /// at archives, and a UEFI link passes no -static.
    priv static fn _starts_static(o: *LinkerOptions, const tc: Toolchain) -> bool {
        return tc.format == ObjectFormat::Wasm || tc.libc != "uefi" && tc.links_static(o)
    }

    /// Adds the files lld opens for the raw linker words and --force-load, and
    /// then for `libs`, the words of the `-l`s or a linker script, with
    /// `--asked=` before a library that an object names. `stat` is
    /// whether it passes over shared libraries at the first word. Without `read`
    /// the raw words between say nothing (_keeps_lookup), and `out` gets what
    /// each word finds either way.
    priv static fn _open(o:          *LinkerOptions,
                         const tc:   Toolchain,
                         const libs: [string],
                         stat:       bool,
                         read:       bool,
                         @inout out: NamedFiles) {
        var words:  [string]
        var whole:  [string] // of `words`, those taken whole
        var lazies: [string] // and those taken as members
        var asked:  [string] // the libraries of `--asked=`
        var dirs             = Link::_dirs(o, tc)
        var lazy             = false
        var all              = false
        var mode             = if (stat) => ("-Bstatic") else => "-Bdynamic"
        var outer:  [bool] // `all` at each --push-state
        var modes:  [string] // and `mode`
        var raw              = Link::_words(o->ld_flags, tc)
        var n                = raw.size()
        raw.append(Link::_words(libs, tc))
        for var i: usize = 0; i < raw.size(); ++i {
            var w = raw[i].copy()
            if LinkText::starts_with(w.copy(), "-L") {
                continue
            }

            if LinkText::starts_with(w.copy(), "--asked=") {
                asked.push(LinkText::slice(w, 8, w.size()))
                continue
            }

            if w == "--whole-archive" || w == "--no-whole-archive" {
                all = w == "--whole-archive"
                continue
            }

            if w == "--start-lib" || w == "--end-lib" {
                lazy = w == "--start-lib"
                continue
            }

            if w == "--push-state" {
                outer.push(all)
                modes.push(mode.copy())
                continue
            }

            if w == "--pop-state" {
                all = outer.pop() ?? false
                w   = modes.pop() ?? mode.copy()
            }

            var is_mode = !Link::_library_mode(w).is_empty()
            if is_mode {
                mode = w.copy()
            }

            if is_mode && !read && i < n {
                continue
            }

            if LinkText::starts_with(w.copy(), "-framework=") {
                // one that is not the system's is not looked for
                var name = LinkText::slice(w, 11, w.size())
                out.known = out.known
                    && LinkFS::is_dir(
                        LinkText::join(
                            tc.sysroot.copy(),
                            f"System/Library/Frameworks/{name}.framework",
                        ),
                    )

                continue
            }

            if LinkText::starts_with(w.copy(), "-T") && !LinkText::contains(w, "=") {
                // lld looks for a script in the library directories too
                w = LinkText::slice(w, 2, w.size())
                if !LinkFS::is_file(w) {
                    w = "-l:" + w
                }
            }

            var one = LinkText::starts_with(w.copy(), "--whole=")
            if one {
                w = LinkText::slice(w, 8, w.size())
            }

            // ld64.lld opens the SDK's file of that path when there is one
            out.known = out.known
                && !(tc.format == ObjectFormat::MachO
                    && tc.sysroot != "/"
                    && LinkText::starts_with(w.copy(), "/")
                    && LinkFS::is_file(
                        LinkText::strip_slash(tc.sysroot.copy()) + w,
                    ))

            if lazy && !LinkText::starts_with(w.copy(), "-") {
                lazies.push(w.copy())
            } else if one || all || is_mode {
                whole.push(w.copy())
            }

            words.push(w)
        }

        out.all_whole = out.all_whole || all
        out.lazy.append(
            HostSystem::find_libs(lazies, dirs, stat, tc, &out.known),
        )

        var found = HostSystem::find_libs(words, dirs, stat, tc, &out.known)
        var full  = HostSystem::find_libs(whole, dirs, stat, tc, &out.known)
        if !read {
            found.append(
                HostSystem::find_libs(words, dirs, !stat, tc, &out.known),
            )

            full.append(
                HostSystem::find_libs(whole, dirs, !stat, tc, &out.known),
            )
        }

        if tc.format == ObjectFormat::MachO {
            found.append(o->force_load.copy())
            full.append(o->force_load.copy())
        }

        // by its base name, else as a file of the library directories, else by
        // path; once every word is read, so with the last mode
        for const *a in asked {
            var ways: [string] = ["-l" + *a, "-l:" + *a, a->copy()]
            var hit:  [string]
            for const *w in ways {
                var one = true
                if hit.is_empty() {
                    hit = HostSystem::find_libs(
                        [w->copy()],
                        dirs,
                        mode == "-Bstatic",
                        tc,
                        &one,
                    )
                }
            }

            out.known = out.known && !hit.is_empty()
            found.append(hit)
        }

        for const *p in found {
            Link::_list(*p, dirs, stat, tc, &out)
        }

        for const *p in full {
            out.whole.append(
                Link::_script_files(*p, dirs, stat, tc, &out.known),
            )
        }

        out.whole.append(full)
    }

    /// Adds the file at `path` to those of `out`, and the files it names when it
    /// is a linker script, each once.
    priv static fn _list(const path: string,
                         const dirs: [string],
                         stat:       bool,
                         const tc:   Toolchain,
                         @inout out: NamedFiles) {
        if path in out.files {
            return
        }

        out.files.push(path.copy())
        for const *p in Link::_script_files(path, dirs, stat, tc, &out.known) {
            Link::_list(*p, dirs, stat, tc, &out)
        }
    }

    /// The files that the linker script `path` has lld open: a system's libm.so
    /// names the library and one more. None for any other file. lld looks for a
    /// name beside the script first, then in the working directory and in `dirs`;
    /// a script in the sysroot names a whole path there.
    priv static fn _script_files(const path:   string,
                                 const dirs:   [string],
                                 stat:         bool,
                                 const tc:     Toolchain,
                                 @inout known: bool) -> [string] {
        if tc.format != ObjectFormat::Elf {
            return []
        }

        var out:  [string]
        var near: [string] = [LinkFS::parent(path), ""]
        near.append(dirs.copy())
        for const *a in HostSystem::script_operands(path) {
            var w = a->copy()
            if LinkText::starts_with(w.copy(), "-l") {
                out.append(HostSystem::find_libs([w], dirs, stat, tc, &known))
                continue
            }

            if !LinkText::starts_with(w.copy(), "/") && !LinkText::starts_with(w.copy(), "=") {
                out.append(
                    HostSystem::find_libs(["-l:" + w], near, stat, tc, &known),
                )

                continue
            }

            if LinkText::starts_with(w.copy(), "=") {
                w = HostSystem::search_dir(w, tc)
            } else if tc.pass_sysroot && HostSystem::under(path, tc.sysroot) {
                w = LinkText::strip_slash(tc.sysroot.copy()) + w
            }

            if LinkFS::is_file(w) {
                out.push(w)
            } else {
                known = false
            }
        }

        return out
    }

    /// The raw flags with a directory, library or file as their value.
    priv static fn _value_flags() -> [RawFlag] {
        return [
            RawFlag { flag: "--library-path=", lead: "-L" },
            RawFlag { flag: "/libpath:", lead: "-L" },
            RawFlag { flag: "-libpath:", lead: "-L" },
            RawFlag { flag: "--library=", lead: "-l" },
            RawFlag { flag: "-hidden-l", lead: "-l" },
            RawFlag { flag: "-needed-l", lead: "-l" },
            RawFlag { flag: "-reexport-l", lead: "-l" },
            RawFlag { flag: "-upward-l", lead: "-l" },
            RawFlag { flag: "-lazy-l", lead: "-l" },
            RawFlag { flag: "--script=", lead: "-T" },
            RawFlag { flag: "/wholearchive:", lead: "--whole=" },
            RawFlag { flag: "-wholearchive:", lead: "--whole=" },
        ]
    }

    /// How many of the words after the raw flag `word` are its value and name
    /// no input: `-soname libfoo.so` opens nothing. Not the flags whose value
    /// lld opens (-L, -l, -T, -force_load, ...), which _words reads.
    priv static fn _values(const word: string, const tc: Toolchain) -> usize {
        var b: usize = 0
        while b < word.size() && b < 2 && word.data()[b] == ('-' as u8) {
            ++b
        }

        if b == 0 {
            return 0
        }

        var name = LinkText::slice(word, b, word.size())
        if tc.format != ObjectFormat::MachO {
            var gnu = Link::_listed(
                name,
                [
                    "F G Map O R Tbss Tdata Ttext Ttext-segment Xlink",
                    "allow-undefined-file auxiliary b call-graph-ordering-file chroot",
                    "compress-debug-sections compress-sections defsym delayload",
                    "dependency-file dependent-load-flag dll-search-prefix",
                    "dynamic-linker dynamic-list e entry error-handling-script",
                    "error-limit exclude-libs exclude-symbols export",
                    "export-dynamic-symbol export-dynamic-symbol-list export-if-defined",
                    "f file-alignment filter fini format h hash-style heap icf",
                    "image-base in-implib init irpgo-profile just-symbols keep-section",
                    "keep-unique load-pass-plugin lto-known-safe-vtables m",
                    "major-image-version major-os-version major-subsystem-version",
                    "minor-image-version minor-os-version minor-subsystem-version",
                    "mips-got-size mllvm native-def o oformat opt-remarks-filename",
                    "opt-remarks-format opt-remarks-hotness-threshold",
                    "opt-remarks-passes orphan-handling out-implib output output-def",
                    "pack-dyn-relocs pdb plugin print-symbol-order remap-inputs",
                    "reproduce require-defined retain-symbols-file rpath rpath-link",
                    "rsp-quoting section-alignment section-start shuffle-sections",
                    "soname sort-section split-stack-adjust-size stack subsystem",
                    "symbol-ordering-file sysroot target2 thinlto-cache-policy",
                    "thinlto-distributor-arg thinlto-remote-compiler-arg",
                    "thinlto-remote-compiler-prepend-arg threads time-trace-granularity",
                    "trace-symbol u undefined undefined-glob unresolved-symbols",
                    "version-script warn-backrefs-exclude why-live wrap y z",
                ],
            )

            return if (gnu) => (1 as usize) else => 0
        }

        var one = Link::_listed(
            name,
            [
                "A F O U Y add_ast_path alias_list allowable_client arch",
                "bitcode_process_mode bitcode_symbol_map bridgeos_version_min",
                "cache_path_lto client_name codegen-data-generate-path commons",
                "compatibility_version current_version dependency_info",
                "dirty_data_list dot driverkit_version_min dtrace dyld_env",
                "dylib_compatibility_version dylib_current_version dylib_file",
                "dylib_install_name dylinker_install_name e exported_symbol",
                "exported_symbols_list exported_symbols_order final_output",
                "force_symbols_not_weak_list force_symbols_weak_list headerpad",
                "ignore-auto-link-option image_base init install_name",
                "interposable_list ios_simulator_version_min ios_version_min",
                "iosmac_version_min iphoneos_version_min irpgo-profile",
                "irpgo-profile-sort load-pass-plugin lto_library",
                "maccatalyst_version_min macos_version_min macosx_version_min map",
                "max_default_common_align max_relative_cache_size_lto mcpu mllvm",
                "multiply_defined multiply_defined_unused",
                "non_global_symbols_no_strip_list non_global_symbols_strip_list o",
                "objc_abi_version object_path_lto order_file oso_prefix",
                "pagezero_size prune_after_lto prune_interval_lto read_only_relocs",
                "reexported_symbols_list reproduce rpath sdk_version",
                "sect_diff_relocs seg1addr seg_addr_table_filename segalign",
                "segment_order segs_read_only_addr segs_read_write_addr stack_addr",
                "stack_size sub_library sub_umbrella syslibroot tvos_version_min u",
                "uikitformac_version_min umbrella unaligned_pointers undefined",
                "unexported_symbol unexported_symbols_list watchos_version_min",
                "weak_reference_mismatches why_live",
            ],
        )

        if one {
            return 1
        }

        var two = Link::_listed(
            name,
            [
                "add_empty_section alias move_to_ro_segment move_to_rw_segment",
                "rename_segment section_order sectobjectsymbols seg_page_size segaddr",
            ],
        )

        if two {
            return 2
        }

        if name in [
            "platform_version",
            "sectalign",
            "sectcreate",
            "sectorder",
            "segcreate",
            "segprot",
        ] {
            return 3
        }

        return if (name == "rename_section") => (4 as usize) else => 0
    }

    /// Whether `name` is one of the words of `rows`.
    priv static fn _listed(const name: string, const rows: [string]) -> bool {
        for const *r in rows {
            if name in HostSystem::split_words(r->copy()) {
                return true
            }
        }

        return false
    }

    /// `flags`, raw linker words or the words of the `-l`s, as _open reads them:
    /// one spelling for each switch between shared and static libraries and for
    /// each around whole archives, `-L`, `-l`, `-T` and `-framework=` joined to
    /// their value, `--whole=` before an archive that a flag of its own takes
    /// whole, and no value that names no input. Nor a file in ELF's `binary`
    /// format: lld copies its bytes, whatever they are.
    priv static fn _words(const flags: [string], const tc: Toolchain) -> [string] {
        var out:   [string]
        var held            = ""
        var skip:  usize    = 0
        var data            = false // the input format is `binary`
        var format          = false // the next word names it
        for const *f in flags {
            if skip > 0 {
                skip -= 1
                data   = if (format) => (*f == "binary") else => data
                format = false
                continue
            }

            var w = held.copy() + *f
            if held.is_empty() {
                skip = Link::_values(w, tc)
                if skip > 0 {
                    format = w in ["-b", "-format", "--format"]
                    continue
                }

                if w.starts_with("--format=") || w.starts_with("-format=") {
                    data = w.ends_with("=binary")
                    continue
                }

                held = Link::_joined(w)
                if !held.is_empty() {
                    continue
                }
            }

            held = ""
            if LinkText::starts_with(w.copy(), "-filelist=") {
                out.append(Link::_file_list(LinkText::slice(w, 10, w.size())))
                continue
            }

            var mode = Link::_library_mode(w)
            if !mode.is_empty() {
                out.push(mode)
                continue
            }

            for const *p in Link::_value_flags() {
                // lld-link's flags, which end in a colon, match in any case
                var any_case = LinkText::ends_with(p->flag.copy(), ":")
                    && LinkText::starts_with(w.to_ascii_lower(), p->flag.copy())
                if any_case || LinkText::starts_with(w.copy(), p->flag.copy()) {
                    w = p->lead.copy() + LinkText::slice(
                        w,
                        p->flag.size(),
                        w.size(),
                    )

                    break
                }
            }

            if w.to_ascii_lower() in [
                "/wholearchive",
                "-wholearchive",
                "-all_load",
                "-whole-archive",
            ] {
                w = "--whole-archive"
            } else if w.to_ascii_lower() in ["/start-lib", "/end-lib"] {
                w = "-" + LinkText::slice(w, 1, w.size()).to_ascii_lower()
            }

            if w in ["-no-whole-archive", "-push-state", "-pop-state", "-start-lib", "-end-lib"] {
                w = "-" + w
            }

            if !data || (w.starts_with("-") && !w.starts_with("-l")) {
                out.push(w)
            }
        }

        return out
    }

    /// The files that ld64.lld's list `path` names, one on each line that is not
    /// blank and does not start with `#`.
    priv static fn _file_list(const path: string) -> [string] {
        var out: [string]
        var text          = ""
        LinkFS::read(path, &text)
        for const *l in LinkText::split_lines(text) {
            var p = LinkText::trim(*l)
            if !p.is_empty() && !LinkText::starts_with(p.copy(), "#") {
                out.push(p)
            }
        }

        return out
    }

    /// What stands for the raw flag `word` when the word after it is a
    /// directory, library, script, framework or list of files, joined to that
    /// word; "" for any other.
    priv static fn _joined(const word: string) -> string {
        if word in ["-L", "-library-path", "--library-path"] {
            return "-L"
        }

        if word in ["-l", "-library", "--library"] {
            return "-l"
        }

        if word in ["-T", "-script", "--script"] {
            return "-T"
        }

        if word == "-force_load" {
            return "--whole="
        }

        if word == "-filelist" {
            return "-filelist="
        }

        var is_framework = LinkText::starts_with(word.copy(), "-")
            && LinkText::ends_with(word.copy(), "framework")
        return if (is_framework) => ("-framework=") else => ""
    }

    /// The words the target's flavour writes for the command line's `-l`s. A
    /// `-l` it refuses has none; the build of the link reports it.
    priv static fn _lib_words(o: *LinkerOptions, const tc: Toolchain) -> [string] {
        var words: [string]
        var msgs:  [LinkMessage]
        var stat                 = tc.links_static(o)
        for const *spec in o->link_libs {
            if tc.libc == "uefi" {
                UEFIArgs::user_lib(
                    *spec,
                    tc.format != ObjectFormat::Coff,
                    &words,
                )
            } else if tc.format == ObjectFormat::MachO {
                MachOArgs::user_lib(*spec, o, tc, &words, &msgs)
            } else if tc.format == ObjectFormat::Coff && tc.libc == "msvc" {
                COFFArgs::user_lib(*spec, &words, &msgs)
            } else if tc.format == ObjectFormat::Coff {
                MinGWArgs::user_lib(*spec, stat, &words, &msgs)
            } else if tc.format == ObjectFormat::Wasm {
                WasmArgs::user_lib(*spec, &words, &msgs)
            } else {
                ELFArgs::user_lib(*spec, stat, &words, &msgs)
            }
        }

        return words
    }

    /// The switch `word` is between shared and static libraries, "-Bstatic" or
    /// "-Bdynamic", or "" for any other word.
    priv static fn _library_mode(const word: string) -> string {
        var b: usize = 0
        while b < word.size() && word.data()[b] == ('-' as u8) {
            ++b
        }

        if b == 0 {
            return ""
        }

        var name = LinkText::slice(word, b, word.size())
        if name in ["Bstatic", "static", "dn", "non_shared"] {
            return "-Bstatic"
        }

        return if (name in ["Bdynamic", "dy", "call_shared"]) => ("-Bdynamic") else => ""
    }

    /// Whether `flags`, the raw linker words, leave lld's lookup of a library as
    /// _open does it. A file of words that is still among them (read_words) is
    /// one that cannot be read.
    priv static fn _keeps_lookup(const flags: [string]) -> bool {
        for const *f in flags {
            // @rpath/libfoo.dylib names no file
            if LinkText::starts_with(f->copy(), "@")
                && LinkFS::is_file(LinkText::slice(*f, 1, f->size())) {
                return false
            }

            var b: usize = 0
            while b < f->size() && f->data()[b] == ('-' as u8) {
                ++b
            }

            var word = LinkText::slice(*f, b, LinkText::find(*f, "=", 0))
            if b > 0
                && word in [
                    "r",                   "relocatable",       "n",       "nmagic",
                    "N",                   "omagic",            "sysroot", "dll-search-prefix",
                    "remap-inputs",        "remap-inputs-file", "Z",       "syslibroot",
                    "search_dylibs_first",
                ] {
                return false
            }
        }

        return true
    }

    /// Runs lld on `argv` for `job`. `unsure` is LinkABI::check's answer: with
    /// one, an object that the link may leave out disagrees, and only lld knows
    /// whether it takes it. This one link then lists the files, and the ones in
    /// the list are compared after it. A refusal leaves no program, as a failed
    /// link: the file at the output's path before it is gone too. The import
    /// library and the PDB that lld wrote beside it stay.
    pub static fn run_lld(const job:    LinkJob,
                          @inout argv:  [string],
                          const unsure: string,
                          @inout msgs:  [LinkMessage]) -> LLDRun {
        var flavor = LLDRunner::flavor_of(argv[0])
        var coff = flavor == "link"
            || (flavor == "gnu" && job.target->object_format_kind == ObjectFormat::Coff)
        var hide = !unsure.is_empty() && Link::_list_files(&argv, flavor, coff)
        var run  = LLDRunner::run(&argv, job.kld_path, job.out_of_process)
        if !run.spawn_error.is_empty() || unsure.is_empty() {
            return run
        }

        var errs  = LinkDiag::error_count(msgs)
        var taken = Link::_files_taken(&run, coff, hide)
        if !taken.is_empty() {
            // a failed link can leave an older file at the output's path
            var image = if (run.ret == 0) => (job.output.copy()) else => ""
            LinkABI::check_taken(job, image, taken, &msgs)
        } else if run.ret == 0 {
            // lld's words for the list are no interface. A program is not
            // refused on a guess; a test for each flavor of lld fails when
            // they change.
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    f"cannot read the linker's list of files, so this link is not checked for: {unsure}",
                ),
            )
        }

        if LinkDiag::error_count(msgs) != errs {
            LinkFS::remove(job.efi_elf)
            LinkFS::remove(job.output)
        }

        return run
    }

    /// Lists in `job` the files of `named` for LinkABI::check. One that a raw
    /// linker word gives by its path is in the link as an input is.
    pub static fn list_named(@inout job: LinkJob, const named: NamedFiles) {
        for const *p in named.files {
            if *p in job.objects {
                continue
            }

            if *p in job.opts->ld_flags && !(*p in named.lazy) {
                job.raw_files.push(p->copy())
            } else {
                job.named_files.push(p->copy())
            }
        }
    }

    /// Reads into `job` what LinkABI::check asks of a link that is given as the
    /// linker's own words, those of `flavor` (LLDRunner::flavor_of): the output
    /// and the files. No Toolchain is resolved: lld looks for a library only
    /// where the words say.
    pub static fn read_words(@inout job: LinkJob, const words: [string], const flavor: string) {
        var coff = flavor == "link"
        var tc   = Toolchain()
        tc.format = ObjectFormat::Elf
        if coff || (flavor == "gnu" && LLDRunner::names_pe_emulation(words)) {
            tc.format = ObjectFormat::Coff
            tc.libc   = if (coff) => ("msvc") else => "mingw"
        } else if flavor == "darwin" {
            tc.format = ObjectFormat::MachO
        } else if flavor == "wasm" {
            tc.format = ObjectFormat::Wasm
        }

        job.target->object_format_kind = tc.format
        var mingw = tc.format == ObjectFormat::Coff && !coff
        var kind  = ".exe" // of the file lld-link names after its first input
        for var i: usize = 0; i < words.size(); ++i {
            var w     = words[i].copy()
            var lower = w.to_ascii_lower()
            var value = if (i + 1 < words.size()) => (words[i + 1].copy()) else => ""
            if coff
                && (LinkText::starts_with(lower.copy(), "/out:")
                    || LinkText::starts_with(lower.copy(), "-out:")) {
                job.output = LinkText::slice(w, 5, w.size())
            } else if coff && lower in ["/dll", "-dll"] {
                kind = if (kind.is_empty()) => "" else => ".dll"
            } else if coff
                && (LinkText::slice(lower, 1, 5) == "def:"
                    || LinkText::slice(lower, 1, 7) == "driver") {
                kind = "" // a name of its own, or .sys: not guessed
            } else if mingw && w in ["-out-implib", "-output-def"] {
                ++i
            } else if mingw && (w.starts_with("-out-implib=") || w.starts_with("-output-def=")) {
                continue
            } else if !coff && w in ["-o", "--output"] {
                job.output = value.copy()
                ++i
            } else if LinkText::starts_with(w.copy(), "--output=") {
                job.output = LinkText::slice(w, 9, w.size())
            } else if flavor == "darwin" && w == "-arch" {
                job.target->effective_triple = f"{value}-apple-macos"
                ++i
            } else if flavor == "darwin" && w == "-syslibroot" {
                tc.sysroot = value.copy()
                ++i
            } else if LinkText::starts_with(w.copy(), "--sysroot=") {
                tc.sysroot      = LinkText::slice(w, 10, w.size())
                tc.pass_sysroot = true
            } else if !coff && flavor != "darwin" && LinkText::starts_with(w.copy(), "-o") {
                job.output = LinkText::slice(w, 2, w.size())
            }
        }

        // lld's default
        if job.output.is_empty() && mingw {
            job.output = if ("-shared" in words || "--shared" in words) => ("a.dll") else => "a.exe"
        } else if job.output.is_empty() && !coff {
            job.output = "a.out"
        }

        job.opts->ld_flags = words.copy()
        var named = NamedFiles{}
        Link::_open(
            job.opts,
            tc,
            [],
            Link::_starts_static(job.opts, tc),
            Link::_keeps_lookup(words),
            &named,
        )

        if job.output.is_empty() && !kind.is_empty() && !named.files.is_empty() {
            job.output = LinkFS::stem(named.files[0]) + kind
        }

        Link::list_named(&job, named)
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
        var unsure   = LinkABI::check(job, &res.messages)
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

        var errs0 = LinkDiag::error_count(res.messages)
        var run   = Link::run_lld(job, &argv, unsure, &res.messages)
        if !run.spawn_error.is_empty() {
            res.messages.push(
                LinkDiag::make(LinkSeverity::Fatal, run.spawn_error),
            )

            return false
        }

        res.ran        = true
        res.in_process = run.in_process
        res.ret        = run.ret

        // What run_lld found stands before lld's own errors, and beside them: a
        // symbol that a failed link lacks can be one that the other ABI names
        // differently.
        var errs1 = LinkDiag::error_count(res.messages)
        res.stdout_text = run.stdout_text.copy()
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
        if run.ret != 0 && LinkDiag::error_count(res.messages) == errs1 {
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

    /// Adds to `argv` the flag that has its linker list each file it takes. False
    /// when the command line has it: the list is then the caller's to see.
    priv static fn _list_files(@inout argv: [string], const flavor: string, coff: bool) -> bool {
        var flag            = "--trace"
        var flags: [string] = ["--trace", "-trace", "-t"]
        if coff {
            // -Xlink= passes the MinGW driver, whose own prints a line more
            flag  = if (flavor == "gnu") => ("-Xlink=-verbose") else => "-verbose"
            flags = ["-verbose", "--verbose", "/verbose", "-xlink=-verbose"]
        } else if flavor == "darwin" {
            flag  = "-t"
            flags = ["-t"]
        }

        for const *a in argv {
            // lld-link reads its flags in any case; ELF's -T is no -t
            var word = if (coff) => (a->to_ascii_lower()) else => a->copy()
            if word in flags {
                return false
            }
        }

        argv.push(flag)
        return true
    }

    /// The lines of `run`'s output that list the files the linker takes, for
    /// LinkABI::check_taken; with `hide` they are taken out of the output. ELF's,
    /// Mach-O's and wasm's lld prints a file to stdout, `lib.a` or `lib.a(x.o)`.
    /// COFF's prints what it does to stderr, with its own name ahead and no
    /// severity.
    priv static fn _files_taken(@inout run: LLDRun, coff: bool, hide: bool) -> [string] {
        var list: [string]
        var rest           = ""
        var text = if (coff) => (run.stderr_text.copy()) else => run.stdout_text.copy()
        for *line in LinkText::split_lines(text) {
            var listed = if (coff) => (LinkDiag::is_log(*line)) else => Link::_names_file(*line)
            // of COFF's words the ones LinkABI::_taken reads
            if listed && (!coff || ": Reading " in *line || ": Loaded " in *line) {
                list.push(line->copy())
            }

            if !listed || !hide {
                rest += *line
                rest += "\n"
            }
        }

        if coff {
            run.stderr_text = rest
        } else {
            run.stdout_text = rest
        }

        return list
    }

    /// Whether `line` is the path of a file, or of an archive with a member's
    /// name in parentheses after it.
    priv static fn _names_file(const line: string) -> bool {
        if LinkFS::is_file(line) {
            return true
        }

        if !line.ends_with(")") {
            return false
        }

        var at = LinkText::find(line, "(", 0)
        while at < line.size() {
            if LinkFS::is_file(LinkText::slice(line, 0, at)) {
                return true
            }

            at = LinkText::find(line, "(", at + 1)
        }

        return false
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
