/// --- The Kairo Project --------------------------------- Driver/Kcc.k --- ///
///
///   kcc: the Kairo toolchain's clang/clang++ drop-in. Invoked exactly like
///   clang (`kcc -c x.cc`, `kcc main.cc foo.k -o app`, `kcc x.o y.o`), and
///   run by the same CompilerInstance as `kairo`: the clang command line is
///   translated into kairo's own words (FlagTranslator::from_driver), so the
///   C/C++ inputs, the Kairo inputs, `#include "foo.k"` and the link all
///   behave as they do under `kairo`. The target and sysroot are kairo's,
///   not the host's: kcc is part of the toolchain.
///
///   The translation:
///     - every clang option kairo has a flag for becomes that flag;
///     - every other clang option reaches the C/C++ compiles verbatim
///       (`--cxx-flags`); of those, the ones that change generated code
///       (-fPIE, -fsanitize=, -fopenmp, -ffreestanding, -fno-builtin) reach
///       the Kairo compiles too (FlagTranslator::tu_driver_words);
///     - `-Xkairo <word>` passes one kairo word through untranslated (what
///       kairo-only settings, and lit's roots, need);
///     - with no C++ `-std=`, C++ defaults to c++23 (the floor an included .k
///       needs is C++20: the hook refuses below it);
///     - the C/C++ compiles see every `-std=` too, so a C standard on a C++
///       input (or the reverse) is clang's error;
///     - with no `-march=` or `-mcpu=` the CPU is the target's default, as
///       clang's is, on the host too (`--mcpu=baseline`), where `kairo`
///       targets the host's CPU;
///     - `-c`/`-S` write objects for the command line's own files only
///       (--emit-scope=inputs), and a link takes builtin, std and the
///       runtime from the toolchain's cached library (--kairo-lib), so
///       `kcc -c x.cc; kcc -c y.k; kcc x.o y.o` works as with clang.
///   Under `--driver-mode=cl` (or a name ending in `-cl`) the line is
///   clang-cl's: FlagTranslator::from_driver reads it with clang-cl's
///   options, and the C/C++ inputs compile under clang-cl, kairo's own
///   words reaching it through /clang: (FlagTranslator::cl_line).
///   kcc answers `--help` itself. `--version` (stdout) and `-v` (stderr,
///   then the run) print clang's banner with kcc's name and version in it
///   (CompilerInfo's print_kcc_banner), so tools that identify a clang by
///   it accept kcc. `-###` prints the jobs without running them:
///   each cc1 line, then the link (kairo's --print-jobs). The probes
///   `-dumpversion`, `-dumpmachine`, `-print-resource-dir`,
///   `--print-libgcc-file-name`, `-print-target-triple`,
///   `-print-effective-triple`, `-print-multiarch`, `-print-search-dirs`,
///   `-print-prog-name=X`, `-print-file-name=X` and the rest of the probes
///   _kcc_is_clang_query lists are answered by clang's driver for kairo's
///   target (--print-clang-query), so a build system can configure with kcc
///   as its compiler. -Wl and
///   -Xlinker words are linker inputs, as they are to clang: a line of only
///   those links them alone with the target's linker (`kcc -Wl,--version`
///   prints its banner; meson finds the linker by it).
///
///   Startup is Driver/Runtime.k's init_runtime, shared with Kairo.k.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c" import "string.h"
ffi "c++" import "llvm/Support/InitLLVM.h"
ffi "c++" import "llvm/Support/TargetSelect.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "locale"
ffi "c++" import "sstream"
ffi "c++" import "vector"

import AST::LangItems::{
    HandlerKind,
    LowerTargets,
}
import Command::FlagTranslator::FlagTranslator
import Driver::CompilerInfo
import Driver::CompilerInstance::CompilerInstance
import Driver::CompilerLink
import Driver::InputKinds::{
    InputClass,
    classify_input,
}
import Driver::Runtime::init_runtime
import Native::GlobalRecycler::GlobalRecycler
import Support::ExitCodes::{
    EXIT_FAILURE,
    EXIT_OK,
}
import Support::FileIO::Path::Path
import std::c_char
import std::env
import std::io


pub fn _kcc_usage() {
    io::println("OVERVIEW: kcc, the Kairo toolchain's C/C++ compiler driver")
    io::println("")
    io::println("USAGE: kcc [clang options] <inputs>")
    io::println("")
    io::println(
        "  Takes clang's options and C, C++, Objective-C(++), Kairo (.k), object and",
    )

    io::println(
        "  archive inputs. A C++ input may #include a .k file; the .k is built and linked",
    )

    io::println("  with it. The target and sysroot are Kairo's.")
    io::println("")
    io::println(
        "  -Xkairo <word>   pass <word> to kairo as is (`-Xkairo --help` lists them)",
    )

    io::println(
        "  -###             print the compile and link jobs, run nothing",
    )

    io::println(
        "  --driver-mode=cl clang-cl's options (/c, /Fo<obj>, /O2); also a name ending in -cl",
    )

    io::println(
        "  -heaplib=<lib>   heap behind malloc and operator new: kairo (mimalloc) or libc;",
    )

    io::println(
        "                   default kairo when Kairo code is linked, else libc",
    )
}

/// the kairo words for kcc's command line (`argc` / `argv`, argv[0]
/// included).
///
/// ### Returns
/// false with `error` set when clang's option
/// table rejects a word.
pub fn _kcc_words(argc:       i32,
                  argv:       unsafe *(unsafe *c_char),
                  @inout out: [string],
                  error:      *string) -> bool {
    var clang:  [string]
    var passed: [string]
    var cl               = _kcc_cl_mode(argc, argv)
    // A name ending in -cl (kcc-cl, kcc-cl.exe) is clang-cl's, as clang's
    // driver reads its own name; the words below carry the mode on.
    if cl && _kcc_driver_mode(argc, argv).is_empty() {
        clang.push("--driver-mode=cl")
    }

    for var i: i32 = 1; i < argc; ++i {
        var a = string::from_bytes_unchecked(
            unsafe ((argv[i] as unsafe *const u8) as *const u8),
            strlen(argv[i]),
        )

        if a == "-Xkairo" {
            if i + 1 >= argc {
                *error = "argument to '-Xkairo' is missing (expected 1 value)"
                return false
            }

            passed.push(
                string::from_bytes_unchecked(
                    unsafe ((argv[i + 1] as unsafe *const u8) as *const u8),
                    strlen(argv[i + 1]),
                ),
            )

            i += 1
            continue
        }

        // clang's -v: its banner on stderr, then the run. Kairo's own -v is
        // its log, still reachable as -Xkairo -v.
        if a == "-v" || a == "--verbose" {
            passed.push("--print-kcc-banner")
            continue
        }

        // Kairo's own link option, which clang's table does not know.
        if a.starts_with("-heaplib=") || a.starts_with("--heaplib=") {
            var eq: usize = 0
            while a.data()[eq] != ('=' as u8) {
                eq += 1
            }

            passed.push("--heaplib=" + a[eq + 1..])
            continue
        }

        clang.push(a)
    }

    // clang's driver says -O4 is -O3 once per run that has a C or C++
    // source; the row below maps it, and the word is gone after that. kairo
    // keeps -O4 as full LTO, so only kcc's C/C++ side prints this.
    var has_o4 = false
    var has_cc = false
    for *w in clang {
        if *w == "-O4" {
            has_o4 = true
        } else if !w->starts_with("-") && classify_input(*w, "").cls == InputClass::Source {
            has_cc = true
        }
    }

    if has_o4 && has_cc {
        io::eprintln("kcc: warning: -O4 is equivalent to -O3 [-Wdeprecated]")
    }

    // A kairo standard from -Xkairo is for the C/C++ inputs too, so the line's
    // -std= words are left out of clang's (they would follow it and win).
    var own_std = false
    for *w in passed {
        if w->starts_with("--cxx-std") || w->starts_with("--c-std") {
            own_std = true
        }
    }

    var kw: [string]
    var cw: [string]
    // clang compiles for the target's default CPU unless -march or -mcpu
    // says otherwise, and so does kcc: kairo's host CPU default is turned
    // off first, where a translated -mcpu= still replaces it.
    kw.push("--mcpu=baseline")
    if !FlagTranslator::from_driver(&clang, &kw, &cw, &*error, cl, !own_std) {
        return false
    }

    // -M and -MM are a preprocess run whose output is the make rule: no object
    // is written and nothing is linked.
    if "-M" in cw || "-MM" in cw {
        kw.push("--preprocess")
    }

    // -emit-llvm is clang's modifier on -S / -c: IR text or bitcode
    // instead of assembly or an object, which kairo spells --emit.
    var emit_llvm          = false
    var kept:     [string]
    for *w in cw {
        if *w == "-emit-llvm" {
            emit_llvm = true
        } else {
            kept.push(w->copy())
        }
    }

    cw = kept
    if emit_llvm {
        var asm_           = false
        var obj            = false
        var rest: [string]
        for *w in kw {
            if *w == "-S" {
                asm_ = true
                continue
            }

            if *w == "-c" {
                obj = true
                continue
            }

            rest.push(w->copy())
        }

        kw = rest
        if asm_ {
            kw.push("--emit=llvm-ir")
        } else if obj {
            kw.push("--emit=llvm-bc")
        } else {
            *error = "-emit-llvm needs -S or -c"
            return false
        }
    }

    var has_std = false
    for *w in kw {
        if w->starts_with("--cxx-std=") {
            has_std = true
        }
    }

    // A C standard names none for C++.
    for *w in cw {
        if w->starts_with("-std=") && "++" in *w {
            has_std = true
        }
    }

    for *w in passed {
        if w->starts_with("--cxx-std") {
            has_std = true
        }
    }

    if !has_std {
        out.push("--cxx-std=c++23")
    }

    // clang links with no LTO unless -flto asks; kairo's -O3 and -O4 would.
    // First, so a translated or -Xkairo --lto wins.
    out.push("--lto=off")
    for *w in kw {
        out.push(w->copy())
    }

    // clang's -D is a C/C++ macro (--cxx-define). One that says what the
    // program sets is the Kairo files' as well, and the library's key's
    // (CompilerInstance::_settle_global_allocator): its global allocator
    // (also reachable as -Xkairo --global-allocator-set) or a handler.
    if _kcc_defines(kw, LowerTargets::global_alloc_set_macro())
        || _kcc_defines(kw, LowerTargets::global_alloc_set_macro_legacy()) {
        out.push("--global-allocator-set")
    }

    for var k: u8 = 0; k < (HandlerKind::COUNT as u8); ++k {
        var macro_ = LowerTargets::handler_set_macro(k as HandlerKind)
        if _kcc_defines(kw, macro_) {
            out.push("-D" + macro_)
        }
    }

    // clang's separate compilation: `-c y.k` writes y.o and nothing for what
    // y imports, and a link of such objects takes builtin, std and the
    // runtime from the toolchain's library.
    var compile_only = false
    for *w in kw {
        if *w == "-c" || *w == "-S" || w->starts_with("--emit=") {
            compile_only = true
        }
    }

    if compile_only {
        out.push("--emit-scope=inputs")
    }

    // -fsanitize=, -flto, -pthread and -stdlib= are the link's words too,
    // and a link cannot honour every one (FlagTranslator::link_words).
    var no_link = compile_only
    for *w in kw {
        if *w == "--preprocess" || *w == "--syntax-only" {
            no_link = true
        }
    }

    if !FlagTranslator::link_words(cw, !no_link, &out, &*error) {
        return false
    }

    // -Wl, / -Xlinker words are linker inputs to clang: a line of only
    // those links them alone (main, link_without_inputs).
    if !compile_only {
        for *w in kw {
            if w->starts_with("--ld-flags=") {
                out.push("--ld-flags-are-inputs")
                break
            }
        }
    }

    out.push("--kairo-lib")
    // clang names no entry in a -nostdlib link, so ld's default applies; a -e
    // (--entry) or -Wl,-e word still names one.
    out.push("--no-default-entry")
    for *w in cw {
        // kcc's banner (see the header); clang's would name only clang.
        if *w == "--version" {
            out.push("--version")
            continue
        }

        // Probes (CMake and friends ask the compiler for these): answered by
        // clang's driver itself, with no input (--print-clang-query).
        if _kcc_is_clang_query(*w) {
            out.push("--print-clang-query")
        }

        // The jobs, not run: each cc1 line and the link (--print-jobs).
        if *w == "-###" {
            out.push("--print-jobs")
            continue
        }

        out.push("--cxx-flags=" + *w)
    }

    for *w in passed {
        out.push(w->copy())
    }

    return true
}

/// whether the C/C++ macro `name` is defined after the words `kw`: the last
/// -D or -U of it decides, as in clang.
fn _kcc_defines(const kw: [string], const name: string) -> bool {
    var def = "--cxx-define=" + name
    var set = false
    for const *w in kw {
        if *w == def || w->starts_with(def.copy() + "=") {
            set = true
        } else if *w == "--cxx-undefine=" + name {
            set = false
        }
    }

    return set
}

/// the value of the last `--driver-mode=` on the line, or "" when none
/// names one.
fn _kcc_driver_mode(argc: i32, argv: unsafe *(unsafe *c_char)) -> string {
    var mode = ""
    for var i: i32 = 1; i < argc; ++i {
        var a = string::from_bytes_unchecked(
            unsafe ((argv[i] as unsafe *const u8) as *const u8),
            strlen(argv[i]),
        )

        if a.starts_with("--driver-mode=") {
            mode = a[14..].copy()
        }
    }

    return mode
}

/// whether this run is clang-cl's: `--driver-mode=cl` last, or no
/// --driver-mode and a program name ending in `-cl` (an .exe suffix
/// aside), as clang's driver decides it.
fn _kcc_cl_mode(argc: i32, argv: unsafe *(unsafe *c_char)) -> bool {
    var mode = _kcc_driver_mode(argc, argv)
    if !mode.is_empty() {
        return mode == "cl"
    }

    var name = Path::filename_of(
        string::from_bytes_unchecked(
            unsafe ((argv[0] as unsafe *const u8) as *const u8),
            strlen(argv[0]),
        ),
    )

    if name.ends_with(".exe") || name.ends_with(".EXE") {
        name = name[0..name.size() - 4].copy()
    }

    return name.ends_with("-cl") || name.ends_with("-CL")
}

/// whether `w` is a driver probe clang answers with no input (its
/// HandleImmediateArgs): -dumpversion and the -print-* family.
///
/// compiler-rt's configure asks for -print-target-triple to
/// normalise its triple; the rest are what CMake, autoconf
/// and libtool send. Both clang spellings of each (`-x` and `--x`)
/// are accepted, as clang accepts them.
fn _kcc_is_clang_query(const w: string) -> bool {
    if w == "-dumpversion" || w == "-dumpmachine" {
        return true
    }

    var n = w.copy()
    if w.starts_with("--") {
        n = w[1..].copy()
    }

    if n == "-print-libgcc-file-name"
        || n == "-print-resource-dir"
        || n == "-print-target-triple"
        || n == "-print-effective-triple"
        || n == "-print-multiarch"
        || n == "-print-search-dirs"
        || n == "-print-multi-lib"
        || n == "-print-multi-directory"
        || n == "-print-multi-flags-experimental"
        || n == "-print-targets"
        || n == "-print-runtime-dir"
        || n == "-print-library-module-manifest-path"
        || n == "-print-diagnostic-options"
        || n == "-print-diagnostic-categories" {
        return true
    }

    return n.starts_with("-print-prog-name=")
        || n.starts_with("-print-file-name=")
        || n.starts_with("-autocomplete=")
}

pub fn main(argc: i32, argv: unsafe *(unsafe *c_char)) -> i32 {
    for var i: i32 = 1; i < argc; ++i {
        if strcmp(argv[i], r"--help") == 0 || strcmp(argv[i], r"-help") == 0 {
            _kcc_usage()
            return EXIT_OK
        }

        if strcmp(argv[i], r"-Xkairo") == 0 {
            i += 1
        }
    }

    kairo::Logger::init(kairo::Logger::Level::Trace)
    var unsafe *llvm_init = init_runtime(&argc, &argv)

    finally {
        kairo::Logger::set_dump_path(
            Path::join_str(Path::parent_of(env::exe_path()), "kcc.log"),
        )

        kairo::Logger::dump_to_file()
        kairo::Logger::shutdown()
        GlobalRecycler::shutdown_allocator_runtime()
        @cxx::delete llvm_init
    }

    var words: [string]
    var error           = ""
    if !_kcc_words(argc, argv, &words, &error) {
        io::eprintln(f"kcc: error: {error}")
        return EXIT_FAILURE
    }

    var *ci = @create CompilerInstance(words.copy())
    finally {
        @destroy ci
    }

    if ci->wants_help() {
        ci->print_help()
        return EXIT_OK
    }

    if ci->wants_version() {
        ci->print_kcc_banner(false)
        return EXIT_OK
    }

    // A link of linker words alone: no input, but -Wl / -Xlinker words and
    // a run that links. clang runs the link with just them, and lld answers
    // `-Wl,--version` with its banner on stdout.
    var no_inputs = ci->invocation()->args.inputs.size() == 0
    var ld_alone = no_inputs
        && ci->invocation()->args.get_bool("ld-flags-are-inputs")
        && ci->invocation()->plans_link()

    // -v with nothing to compile, link, query or explain is the banner
    // alone, as with clang (exit 0, where a bare compile has "no input
    // files").
    if ci->invocation()->args.get_bool("print-kcc-banner") {
        ci->print_kcc_banner(true)
        if no_inputs && !ld_alone && !ci->wants_info_query() && !ci->wants_explain() {
            return EXIT_OK
        }
    }

    if ci->wants_explain() {
        return ci->run_explain()
    }

    if ci->wants_info_query() {
        if !ci->flags_ok() {
            ci->flush_errors()
            return EXIT_FAILURE
        }

        return ci->run_info_query()
    }

    if !ci->args_ok() {
        ci->flush_errors()
        return EXIT_FAILURE
    }

    if !ci->apply_input_options() {
        ci->flush_errors()
        return EXIT_FAILURE
    }

    if ld_alone {
        var linked = ci->link_without_inputs()
        ci->flush_errors()
        return if linked => EXIT_OK else => EXIT_FAILURE
    }

    ci->initialize(Path::cwd())
    var result = ci->execute()
    ci->flush_errors()

    if ci->invocation()->frontend.verbose {
        io::eprintln(f"compilation: {result.summary()}")
    }

    return if result.ok() => EXIT_OK else => EXIT_FAILURE
}
