/// --- The Kairo Project ------------------------------ API/LLDRunner.k --- ///
///
///   Runs an lld argv in process or through kld and captures its output.
///
///   \par In process
///     lld::lldMain runs on a global CommonLinkerContext and destroys it on
///     return, so links are serialized on a process-wide mutex. One link at
///     a time, which costs nothing: lld parallelizes internally (--threads).
///
///     CrashRecoveryContext is enabled before the first link and never
///     disabled. Without it, lld's fatal() ends in exitLld ->
///     llvm_shutdown() -> Process::Exit(NoCleanup), and one corrupt input
///     object kills the compiler mid-build with nothing flushed. With it,
///     RunSafely longjmps back and lldMain returns. Outside a recovery
///     context its signal handler disables itself and re-raises, so
///     InitLLVM's stack-trace handler still runs on a real compiler crash.
///
///   \par Poisoning
///     canRunAgain == false (a fatal() or a crash unwound out of lld, or the
///     context teardown failed) means lld's globals are not trustworthy. The
///     flag latches: every later link in this process goes through kld.
///     The failed link itself is never retried; its errors were printed.
///
///   \par Always out of process
///     -mllvm and --plugin-opt=-<x> reach cl::ParseCommandLineOptions and
///     rewrite the compiler's own global cl state, so any argv carrying
///     them runs through kld. So does a job that forces it.
///
///   \par What stays uncaught
///     A crash on one of lld's own worker threads has no recovery context
///     there and still takes the process down. Only out-of-process isolates
///     that.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"
ffi "c++" import "lld/Common/Driver.h"
ffi "c++" import "llvm/ADT/ArrayRef.h"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/Support/CrashRecoveryContext.h"
ffi "c++" import "llvm/Support/Program.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "Include/kld_drivers.hh"
ffi "c++" import "vector"
ffi "c++" import "string"
ffi "c++" import "llvm/ADT/SmallVector.h"

import API::FS::LinkFS
import API::RunProgram::RunProgram
import API::Text::LinkText
import std::c_char

pub struct LLDRun {
    pub var ret:          i32    = 1
    var     in_process:   bool   = true
    var     poisoned_now: bool   = false ///< this run latched the poison flag
    pub var stdout_text:  string
    pub var stderr_text:  string
    pub var spawn_error:  string         ///< set only when nothing ran
}

pub class LLDRunner {
    /// `argv[0]` carries the flavor: ld.lld, ld64.lld, lld-link, wasm-ld; or
    /// it is the path of a linker that wraps lld (wasm-component-ld), which
    /// always runs as its own process.
    static fn run(@inout argv: [string], const kld_path: string, force_process: bool) -> LLDRun {
        if force_process
            || LLDRunner::poisoned()
            || LLDRunner::needs_process(argv)
            || LLDRunner::is_wrapper(argv[0]) {
            return LLDRunner::_spawn(argv, kld_path.copy())
        }

        return LLDRunner::_in_process(&argv)
    }

    static fn poisoned() -> bool {
        return LLDRunner::_poison()->load()
    }

    static fn needs_process(const argv: [string]) -> bool {
        for const *a in argv {
            if *a == "-mllvm" || *a == "--mllvm" {
                return true
            }

            if LinkText::starts_with(a->copy(), "-mllvm=")
                || LinkText::starts_with(a->copy(), "--mllvm=") {
                return true
            }

            if LinkText::starts_with(a->copy(), "-plugin-opt=-")
                || LinkText::starts_with(a->copy(), "--plugin-opt=-") {
                return true
            }
        }

        return false
    }

    /// Whether `argv0` is a linker that wraps lld, not an lld flavor: one
    /// named by its path, or wasm-component-ld (bare when the Toolchain did
    /// not find it; Link::execute refuses that one).
    static fn is_wrapper(const argv0: string) -> bool {
        return LinkText::contains(argv0, "/")
            || LinkText::contains(argv0, "\\")
            || argv0 == "wasm-component-ld"
    }

    /// kld's own word, right after its flavor: Link::run_lld compares the
    /// objects of this link, so kld does not.
    pub static fn compared_word() -> string {
        return "--kairo-abi-compared"
    }

    /// lld's name for the flavor `word`, a value of -flavor or the name kld runs
    /// under; "" for one that lld does not know.
    pub static fn argv0_of(const word: string) -> string {
        var w = word.to_ascii_lower()
        if w in ["gnu", "ld", "ld.lld"] {
            return "ld.lld"
        }

        if w in ["darwin", "ld64", "ld64.lld"] {
            return "ld64.lld"
        }

        if w in ["link", "lld-link"] {
            return "lld-link"
        }

        return if (w in ["wasm", "ld-wasm", "wasm-ld"]) => ("wasm-ld") else => ""
    }

    pub static fn flavor_of(const argv0: string) -> string {
        // wasm-component-ld takes wasm-ld's flags and response files
        if LLDRunner::is_wrapper(argv0) {
            return "wasm"
        }

        if argv0 == "ld64.lld" {
            return "darwin"
        }

        if argv0 == "lld-link" {
            return "link"
        }

        if argv0 == "wasm-ld" {
            return "wasm"
        }

        return "gnu"
    }

    /// `words` with each response file among them replaced by its words, as the
    /// lld named `argv0` reads it. A file it cannot read keeps its word.
    pub static fn read_words(const argv0: string, const words: [string]) -> [string] {
        // pointers into keep's bytes, which outlives them
        var keep:  [CString]
        var cargv: llvm::SmallVector<kairo::std::ConstPtr<c_char>, 8>
        for var i: usize = 0; i < words.size(); ++i {
            keep.push(words[i].c_str())
            cargv.push_back(keep[i])
        }

        var name = argv0.c_str()
        var read = kld_words(words.size() as i32, cargv.data(), 0, name)

        var out: [string]
        for var i: usize = 0; i < read.size(); ++i {
            out.push(
                string::from_bytes_unchecked(
                    unsafe ((read[i].data() as unsafe *const u8) as *const u8),
                    read[i].size(),
                ),
            )
        }

        return out
    }

    /// # in process

    priv static fn _mu() -> *kairo::std::Mutex {
        static mu: kairo::std::Mutex
        return &mu
    }

    priv static fn _poison() -> *kairo::std::Atomic<bool> {
        static p: kairo::std::Atomic<bool> = kairo::std::Atomic<bool>(false)
        return &p
    }

    priv static fn _in_process(@inout argv: [string]) -> LLDRun {
        var res  = LLDRun{}
        var lock = kairo::std::LockGuard(*LLDRunner::_mu())

        llvm::CrashRecoveryContext::Enable()

        // Pointers into argv's own NUL-terminated bytes, or into keep's copy
        // of a view's: lld keeps them for the whole link, and both outlive it.
        // Indexed, not `for a in`: a by-value loop variable would hand lld a
        // pointer into a copy that dies at the end of each iteration.
        var keep:  [CString]
        var cargv: llvm::SmallVector<kairo::std::ConstPtr<c_char>, 8>
        cargv.reserve(argv.size())
        for var i: usize = 0; i < argv.size(); ++i {
            keep.push(argv[i].c_str())
            cargv.push_back(keep[i])
        }

        var out_buf: cxx::std::string
        var err_buf: cxx::std::string
        var out_os                    = llvm::raw_string_ostream(&out_buf)
        var err_os                    = llvm::raw_string_ostream(&err_buf)

        var r = lld::lldMain(
            llvm::ArrayRef<kairo::std::ConstPtr<c_char>>(cargv),
            &out_os,
            &err_os,
            kld_driver_list(),
        )

        out_os.flush()
        err_os.flush()

        res.ret = r.retCode
        res.stdout_text = string::from_bytes_unchecked(
            unsafe ((out_buf.data() as unsafe *const u8) as *const u8),
            out_buf.size(),
        )

        res.stderr_text = string::from_bytes_unchecked(
            unsafe ((err_buf.data() as unsafe *const u8) as *const u8),
            err_buf.size(),
        )

        if !r.canRunAgain {
            LLDRunner::_poison()->store(true)
            res.poisoned_now = true
        }

        return res
    }

    /// # out of process

    priv static fn _spawn(const argv: [string], kld_path: string) -> LLDRun {
        var res = LLDRun{}
        res.in_process = false
        // a wrapper runs as itself, with no -flavor: kld_path names it
        var wrapper = LLDRunner::is_wrapper(argv[0])
        if wrapper {
            kld_path = argv[0].copy()
        }

        if kld_path.is_empty() || !LinkFS::is_file(kld_path) {
            var _where = if (kld_path.is_empty()) => ("<unset>") else => kld_path
            res.spawn_error = f"this link has to run out of process, and kld was not found at {_where}"
            return res
        }

        // kld is a generic lld: the flavor goes in as -flavor at argv[1],
        // which lld reads before any response file is expanded.
        var flavor          = LLDRunner::flavor_of(argv[0])
        var rest:  [string]
        for var i: usize = 1; i < argv.size(); ++i {
            rest.push(argv[i].copy())
        }

        var out_path = LinkFS::temp_file("kld-out", "txt")
        var err_path = LinkFS::temp_file("kld-err", "txt")
        var rsp_path = ""
        finally {
            if !out_path.is_empty() {
                LinkFS::remove(out_path)
            }

            if !err_path.is_empty() {
                LinkFS::remove(err_path)
            }

            if !rsp_path.is_empty() {
                LinkFS::remove(rsp_path)
            }
        }

        var args: [string]
        args.push(kld_path.copy())
        if !wrapper {
            args.push("-flavor")
            args.push(flavor.copy())
            args.push(LLDRunner::compared_word())
        }

        for *a in rest {
            args.push(a->copy())
        }

        if !LLDRunner::_fits(args) {
            rsp_path = LinkFS::temp_file("kld", "rsp")
            var text = ""
            for *a in rest {
                text += LinkText::quote_rsp(a->copy())
                text += "\n"
            }

            if rsp_path.is_empty() || !LinkFS::write(rsp_path, text) {
                res.spawn_error = "cannot write the linker response file"
                return res
            }

            args.clear()
            args.push(kld_path.copy())
            if !wrapper {
                args.push("-flavor")
                args.push(flavor.copy())
                args.push(LLDRunner::compared_word())
            }

            // quote_rsp escapes backslashes GNU-style. lld-link defaults to
            // Windows tokenization, which would keep both of them. lld's
            // MinGW driver has no --rsp-quoting and rejects it; it reads a
            // response file GNU-style on every host but Windows.
            var mingw = flavor == "gnu" && LLDRunner::names_pe_emulation(rest)
            if (flavor == "gnu" && !mingw) || flavor == "wasm" || flavor == "link" {
                args.push("--rsp-quoting=posix")
            }

            args.push(f"@{rsp_path}")
        }

        var ran = RunProgram::run(args, out_path, err_path, 0)
        if ran.failed {
            res.spawn_error = f"cannot run {kld_path}: {ran.error}"
            return res
        }

        res.ret = ran.rc
        var t = ""
        if !out_path.is_empty() && LinkFS::read(out_path, &t) {
            res.stdout_text = t.copy()
        }

        t = ""
        if !err_path.is_empty() && LinkFS::read(err_path, &t) {
            res.stderr_text = t.copy()
        }

        return res
    }

    /// True when a GNU-flavor argv names a PE emulation: lld then hands the
    /// link to its MinGW driver (lld's isPETargetName).
    static fn names_pe_emulation(const args: [string]) -> bool {
        for var i: usize = 0; (i + 1) < args.size(); ++i {
            if args[i] == "-m" {
                var e = args[i + 1].copy()
                return e == "i386pe"
                    || e == "i386pep"
                    || e == "thumb2pe"
                    || e == "arm64pe"
                    || e == "arm64ecpe"
                    || e == "arm64xpe"
            }
        }

        return false
    }

    priv static fn _fits(const args: [string]) -> bool {
        // Views of args' own bytes; args is not touched again while refs lives.
        var refs: llvm::SmallVector<llvm::StringRef, 8>
        refs.reserve(args.size())
        for var i: usize = 0; i < args.size(); ++i {
            refs.push_back(kairo::sref(args[i]))
        }

        return llvm::sys::commandLineFitsWithinSystemLimits(
            refs[0],
            llvm::ArrayRef<llvm::StringRef>(refs),
        )
    }
}
