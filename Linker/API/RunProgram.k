/// --- The Kairo Project ------------------------------ API/RunProgram.k --- ///
///
///   RunProgram: starts a child program and waits for it, over LLVM's
///   portable process API. The only place the toolchain spells the
///   redirect, timeout and error-text types that API takes.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/ArrayRef.h"
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/Support/Program.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "optional"
ffi "c++" import "string"

/// How a program that was run to completion ended.
pub struct RunResult {
    pub var rc:     i32    = -1    ///< exit code; -1 when it could not start
    pub var failed: bool   = false ///< true: it could not start, `error` says why
    pub var error:  string
}

pub class RunProgram {
    /// Starts `argv` (argv[0] a path) without waiting. Its stdin is the
    /// parent's; stdout and stderr go to `out_path` and `err_path` (the same
    /// path for both interleaves them), or stay the parent's when empty.
    /// `*pi` is the started process. Empty on success, else why it could not
    /// start.
    pub static fn start(const argv:     [string],
                        const out_path: string,
                        const err_path: string,
                        pi:             *llvm::sys::ProcessInfo) -> string {
        if argv.is_empty() {
            return "no program to run"
        }

        // LLVM's process API takes ArrayRefs; SmallVector is the container
        // that makes one without a C++ std container in this tree. The views
        // are of argv's own bytes, which outlive the call.
        var refs: llvm::SmallVector<llvm::StringRef, 24>
        for var i: usize = 0; i < argv.size(); ++i {
            refs.push_back(kairo::sref(argv[i]))
        }

        var nout = kairo::std::to_std_string(out_path)
        var nerr = kairo::std::to_std_string(err_path)
        var redir: llvm::SmallVector<cxx::std::optional<llvm::StringRef>, 3>
        redir.push_back(cxx::std::optional<llvm::StringRef>(cxx::std::nullopt))
        if nout.empty() {
            redir.push_back(
                cxx::std::optional<llvm::StringRef>(cxx::std::nullopt),
            )
        } else {
            redir.push_back(
                cxx::std::optional<llvm::StringRef>(llvm::StringRef(nout)),
            )
        }

        if nerr.empty() {
            redir.push_back(
                cxx::std::optional<llvm::StringRef>(cxx::std::nullopt),
            )
        } else {
            redir.push_back(
                cxx::std::optional<llvm::StringRef>(llvm::StringRef(nerr)),
            )
        }

        var emsg:  cxx::std::string
        var failed                  = false
        *pi = llvm::sys::ExecuteNoWait(
            refs[0],
            llvm::ArrayRef<llvm::StringRef>(refs),
            cxx::std::optional<llvm::ArrayRef<llvm::StringRef>>(
                cxx::std::nullopt,
            ),
            llvm::ArrayRef<cxx::std::optional<llvm::StringRef>>(redir),
            0,
            unsafe &emsg,
            unsafe &failed,
        )

        if !failed {
            return ""
        }

        var why = string::from_bytes_unchecked(
            unsafe ((emsg.data() as unsafe *const u8) as *const u8),
            emsg.size(),
        )

        if why.is_empty() {
            return "the program could not be started"
        }

        return why
    }

    /// Waits for the process `*pi` for `timeout_secs` seconds and kills it
    /// when they pass; negative waits without limit, 0 only looks. The
    /// result's Pid is 0 while it still runs, else it is the exited process
    /// with its ReturnCode.
    pub static fn wait(pi: *llvm::sys::ProcessInfo, timeout_secs: i32) -> llvm::sys::ProcessInfo {
        var emsg: cxx::std::string
        if timeout_secs < 0 {
            return llvm::sys::Wait(
                *pi,
                cxx::std::optional<u32>(cxx::std::nullopt),
                unsafe &emsg,
            )
        }

        return llvm::sys::Wait(
            *pi,
            cxx::std::optional<u32>(timeout_secs as u32),
            unsafe &emsg,
        )
    }

    /// Runs `argv` to completion, with the redirects of `start`. A
    /// `timeout_secs` of 0 is no limit.
    pub static fn run(const argv:     [string],
                      const out_path: string,
                      const err_path: string,
                      timeout_secs:   u32) -> RunResult {
        var res: RunResult
        var pi:  llvm::sys::ProcessInfo
        var why = RunProgram::start(argv, out_path, err_path, &pi)
        if !why.is_empty() {
            res.failed = true
            res.error  = why.copy()
            return res
        }

        var done: llvm::sys::ProcessInfo
        if timeout_secs == 0 {
            done = RunProgram::wait(&pi, -1)
        } else {
            done = RunProgram::wait(&pi, timeout_secs as i32)
        }

        res.rc = done.ReturnCode
        return res
    }
}
