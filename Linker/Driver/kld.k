/// --- The Kairo Project --------------------------------- Driver/kld.k --- ///
///
///   kld, the Kairo linker driver: a thin dispatcher over LLD.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///
///
///   Faithful port of llvm-project/lld/tools/lld/lld.cpp non-test path.
///   lldMain() does argv[0]/-flavor dispatch internally, so kld just hands it
///   the full driver table and returns the code.
///
///   Ahead of lld the Kairo objects of the link are compared (LinkABI), as the
///   compiler compares those of its own links. A link of objects that agree,
///   and one with no Kairo object, is lld's alone.
///

ffi "c++" import "llvm/Support/InitLLVM.h"
ffi "c++" import "lld/Common/Driver.h"
ffi "c++" import "llvm/ADT/ArrayRef.h"
ffi "c++" import "llvm/Support/Process.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "Include/kld_drivers.hh"
ffi "c++" import "Native/Types.hh"

import API::FS::LinkFS
import API::LLDRunner::LLDRunner
import API::Link::Link
import API::LinkABI::LinkABI
import API::LinkDiag::{
    LinkDiag,
    LinkMessage,
    LinkSeverity,
}
import API::LinkJob::LinkJob
import Config::Linker::LinkerOptions
import Config::Target::TargetOptions
import std::c_char
import std::env
import std::io

/// A word of the command line: it need not be UTF-8.
fn text_of(s: llvm::StringRef) -> string {
    return string::from_bytes_unchecked(
        unsafe ((s.data() as unsafe *const u8) as *const u8),
        s.size(),
    )
}

/// Compares the Kairo objects of the link `words` ask of the lld named `argv0`.
/// Null when lld is still to run, else the exit code: the link is refused, or
/// it ran here because only its list of files could tell.
fn compare(const argv0: string, words: [string]) -> i32? {
    var target = TargetOptions()
    var opts   = LinkerOptions()
    var job    = LinkJob(&target, &opts)
    Link::read_words(&job, words, LLDRunner::flavor_of(argv0))

    var msgs:  [LinkMessage]
    var unsure               = LinkABI::check(job, &msgs)
    if msgs.is_empty() && unsure.is_empty() {
        return null
    }

    var code: i32 = 1
    if msgs.is_empty() {
        // -mllvm has LLDRunner start kld again
        job.kld_path = env::exe_path()
        var line: [string] = [argv0.copy()]
        line.append(words)
        var run = Link::run_lld(job, &line, unsure, &msgs)
        if !run.spawn_error.is_empty() {
            msgs.push(LinkDiag::make(LinkSeverity::Fatal, run.spawn_error))
        }

        io::print(run.stdout_text)
        io::eprint(run.stderr_text)
        code = if (LinkDiag::error_count(msgs) > 0) => (1) else => run.ret
    }

    for const *m in msgs {
        var kind = if (m->severity == LinkSeverity::Warning) => ("warning") else => "error"
        io::eprintln(f"kld: {kind}: {m->text}")
    }

    return code
}

pub fn main(argc: i32, argv: unsafe *(unsafe *c_char)) -> i32 {
    LinkFS::use_sibling_symbolizer()
    // Destroyed before main returns, never as a static: Driver::Runtime::init_runtime has the reason
    var unsafe *llvm_init = @cxx::new llvm::InitLLVM(&argc, &argv)
    finally {
        @cxx::delete llvm_init
    }

    llvm::sys::Process::UseANSIEscapeCodes(true)

    // no -flavor and a generic argv[0]: lld would only print its "generic driver" text
    var unsafe *flavor = kld_pick_flavor(argc, argv)
    if flavor != &null {
        argv = kld_argv_with_flavor(argc, argv, flavor)
        argc += 2
    }

    // the flavor is argv[2], or the name kld runs under
    var flagged = argc > 2 && text_of(llvm::StringRef(argv[1])) == "-flavor"
    var argv0 = LLDRunner::argv0_of(
        if (flagged) => (text_of(llvm::StringRef(argv[2])))
        else => text_of(llvm::sys::path::stem(llvm::StringRef(argv[0]))),
    )

    var compared = LLDRunner::compared_word()
    if flagged && argc > 3 && llvm::StringRef(argv[3]) == kairo::sref(compared) {
        // the word is kld's own
        for var i: i32 = 4; i < argc; ++i {
            argv[(i - 1) as usize] = argv[i as usize]
        }

        argc -= 1
    } else if !argv0.is_empty() {
        var words: [string]
        for var i: i32 = if (flagged) => (3) else => 1; i < argc; ++i {
            words.push(text_of(llvm::StringRef(argv[i as usize])))
        }

        var code? = compare(argv0, LLDRunner::read_words(argv0, words))
        if code != null {
            return unwrap!(code)
        }
    }

    var args = llvm::ArrayRef<kairo::std::ConstPtr<c_char>>(
        unsafe (argv as unsafe *kairo::std::ConstPtr<c_char>),
        argc as usize,
    )

    var r = lld::lldMain(args, &llvm::outs(), &llvm::errs(), kld_driver_list())

    return r.retCode
}
