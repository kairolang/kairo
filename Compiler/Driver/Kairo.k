/// --- The Kairo Project ------------------------------- Driver/Kairo.k --- ///
///
///   Compiler driver entry point.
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
///   Three-layer Clang-style driver pipeline
///   -----------------------------------------
///   Layer 1  CompilerInvocation  Strongly-typed option structs  (Options::*)
///   Layer 2  CompilerInstance    Shared resource owner          (Driver::CompilerInstance)
///   Layer 3  FrontendAction      Per-file pipeline executor     (driven by FrontendOptions)
///
///   main() is intentionally thin:
///     1. Global runtime setup (locale, Logger).
///     2. Construct CompilerInstance parses argv, wires all shared resources.
///     3. Handle identity/info early exits via CI query methods.
///     4. Call ci->execute(cwd) to run the compilation pipeline.
///     5. Flush diagnostics and global teardown.
///
///   All new driver behaviour belongs in CompilerInstance or the Invocation
///   sub-option structs, not here.
///

ffi "c" import "stdio.h"
ffi "c" import "string.h"
ffi "c++" import "llvm/Support/InitLLVM.h"
ffi "c++" import "llvm/Support/Locale.h"
ffi "c++" import "llvm/MC/TargetRegistry.h"
ffi "c++" import "llvm/MC/MCSubtargetInfo.h"
ffi "c++" import "llvm/Support/TargetSelect.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "llvm/TargetParser/Host.h"
ffi "c++" import "llvm/Target/TargetMachine.h"
ffi "c++" import "llvm/Target/TargetOptions.h"
ffi "c++" import "llvm/Support/CodeGen.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "Native/Thread.hh" // execute_on_big_stack
ffi "c++" import "locale"
ffi "c++" import "sstream"

import Diagnostic::Registry::DiagID
import Driver::BatchResult::BatchResult
import Driver::CompilerInfo
import Driver::CompilerInit
import Driver::CompilerInstance::CompilerInstance
import Driver::Progress::progress_configure
import Driver::Runtime::init_runtime
import Native::GlobalRecycler::GlobalRecycler
import Native::TimeReport::TimeReport
import Support::ExitCodes::{
    EXIT_FAILURE,
    EXIT_OK,
}
import Support::FileIO::Path::Path
import Support::TimeReport::{
    TimeRegion,
    time_enable,
    time_finish,
    time_print,
    time_write_trace,
}
import Support::Tuning::WORKER_STACK_BYTES
import Tooling::IncrReplay::incr_replay_main
import std::c_char
import std::env
import std::io

/// raw argv scan for the timing switches, before any option machinery
/// exists.
///
/// The timer has to be armed before `CompilerInstance` is
/// constructed: that constructor spawns the whole ThreadPool and
/// wires every subsystem, and it is not cheap. But the flags are not
/// parsed until that same constructor runs, so the ordinary path
/// cannot answer "is timing on" early enough. Hence a hand scan.
///
///          This decides ONLY whether to arm, and whether tracing is wanted.
///          The trace PATH still comes from the real parse afterwards; this is
///          deliberately not a second command-line parser.
///
/// ### Parameters
/// - `trace_out`: set when any form of --time-trace is present.
///
/// ### Returns
/// true if timing should be armed.
priv fn _scan_timing_flags(argc: i32, argv: unsafe *(unsafe *c_char), trace_out: *bool) -> bool {
    var on = false
    *trace_out = false

    for var i: i32 = 1; i < argc; ++i {
        var unsafe *a = argv[i]
        if a == &null {
            continue
        }

        if strcmp(a, r"--time-passes") == 0 {
            on = true
            continue
        }

        // --print-stats / --stats-file reuse the --time-passes report.
        if strcmp(a, r"--print-stats") == 0 {
            on = true
            continue
        }

        if strncmp(a, r"--stats-file", 12) == 0 {
            on = true
            continue
        }

        if strncmp(a, r"--time-trace", 12) == 0 {
            // --time-trace, --time-trace=PATH, --time-trace PATH
            on         = true
            *trace_out = true
            continue
        }
    }

    return on
}

/// writes the timing report to `path` instead of stderr.
///
/// --stats-file. The report engine takes any FILE*; the Kairo
/// wrapper (time_print) only knows stderr, hence the direct call.
priv fn _time_print_to(const path: string) -> bool {
    var        p  = path.copy()
    var        ok = false
    var unsafe *f = fopen(p.c_str(), r"wb")
    if f != &null {
        TimeReport::print(f)
        fclose(f)
        ok = true
    }

    return ok
}

pub fn main(argc: i32, argv: unsafe *(unsafe *c_char)) -> i32 {
    var want_tt = false
    var want_tp = _scan_timing_flags(argc, argv, &want_tt)
    if want_tp {
        time_enable(true, want_tt)
    }

    var ci:        *CompilerInstance?     = null
    var llvm_init: unsafe *llvm::InitLLVM = &null

    {
        var _t_startup = TimeRegion("Startup")

        {
            var _t_rt = TimeRegion("Runtime")
            kairo::Logger::init(kairo::Logger::Level::Trace)
            llvm_init = init_runtime(&argc, &argv)
        }

        {
            var _t_inst = TimeRegion("Instance")
            ci = @create CompilerInstance(argc, argv)
        }
    }


    finally {
        kairo::Logger::set_dump_path(
            Path::join_str(Path::parent_of(env::exe_path()), "kairo.log"),
        )

        kairo::Logger::dump_to_file()
        kairo::Logger::shutdown()
        GlobalRecycler::shutdown_allocator_runtime()
        // llvm_shutdown, while every static it reaches is still alive (see
        // init_runtime). Last: nothing after this touches LLVM.
        @cxx::delete llvm_init
    }

    finally {
        if ci != &null {
            var dci: *CompilerInstance = unwrap!(ci)
            @destroy dci
        }
    }

    /// # Identity: help / version / explain
    ///   These exit before any compilation state is needed.
    if unwrap!(ci)->wants_help() {
        unwrap!(ci)->print_help()
        return EXIT_OK
    }

    if unwrap!(ci)->wants_version() {
        unwrap!(ci)->print_version()
        return EXIT_OK
    }

    if unwrap!(ci)->wants_explain() {
        return unwrap!(ci)->run_explain()
    }

    /// # Info queries: --print-targets, --print-dirs, etc.
    ///   Most are stubs until their subsystems exist. run_info_query() handles
    ///   the implemented subset.
    if unwrap!(ci)->wants_info_query() {
        if !unwrap!(ci)->flags_ok() {
            unwrap!(ci)->flush_errors()
            return unwrap!(ci)->failure_status()
        }

        return unwrap!(ci)->run_info_query()
    }

    /// # Validate CLI args
    if !unwrap!(ci)->args_ok() {
        unwrap!(ci)->flush_errors()
        return unwrap!(ci)->failure_status()
    }

    // Before anything reads the current directory: --init, initialize()
    // (Path::cwd()) and every relative input path resolve against it.
    if !unwrap!(ci)->apply_input_options() {
        unwrap!(ci)->flush_errors()
        return EXIT_FAILURE
    }

    /// # --init: copy the project template and exit (Driver/CompilerInit.k)
    if unwrap!(ci)->wants_init() {
        return unwrap!(ci)->run_init()
    }

    if unwrap!(ci)->wants_emit_project() {
        return unwrap!(ci)->run_emit_project()
    }

    // --incr-replay: the entry is checked by a live session of its own
    // (Tooling/IncrReplay.k), which makes its instances from the command
    // line; this one only parsed the flags.
    if !unwrap!(ci)->invocation()->frontend.incr_replay.is_empty() {
        return incr_replay_main(
            argc,
            argv,
            unwrap!(ci)->invocation()->frontend.incr_replay,
            unwrap!(ci)->invocation()->frontend.incr_replay_dump,
        )
    }

    var *fe_time   = &unwrap!(ci)->invocation()->frontend
    var want_stats = fe_time->print_stats || !fe_time->stats_file.is_empty()
    if fe_time->time_passes || want_stats || !fe_time->time_trace.is_empty() {
        want_tp = true
        want_tt = want_tt || !fe_time->time_trace.is_empty()
        time_enable(true, want_tt)
    }

    {
        var _t_init = TimeRegion("Initialize")
        unwrap!(ci)->initialize(Path::cwd())
    }

    /// # Layer 3: execute the FrontendAction pipeline
    ///
    /// The action strategy is encoded in CompilerInvocation::frontend.action.
    /// FrontendOptions::stops_at_* helpers gate each pipeline stage.

    if !progress_configure(unwrap!(ci)->invocation()->args.get_string("progress")) {
        unwrap!(ci)->diag()->report(
            DiagID::U003E,
            f"invalid --progress value '{ci->invocation()->args.get_string("progress")}'; expected one of: auto, always, never, lines",
        ).emit()
        unwrap!(ci)->flush_errors()
        return EXIT_FAILURE
    }

    // On a thread with the pool workers' stack: the entry file's Sema
    // runs here, and a deep left-leaning chain recurses past the main
    // thread's 8 MB.
    var result = BatchResult()
    kairo::execute_on_big_stack(unsafe (unwrap!(ci) as unsafe *CompilerInstance), unsafe &result, WORKER_STACK_BYTES)
    unwrap!(ci)->flush_errors()

    // An unwritable report/trace path is an error, not a note: the run
    // exited 0 with no file, which a script cannot tell from success.
    var out_failed = false
    if want_tp {
        time_finish()
        // --stats-file alone replaces the stderr table; --time-passes still
        // asks for stderr, so it keeps it.
        if fe_time->time_passes || !want_stats || fe_time->stats_file.is_empty() {
            time_print()
        }

        if !fe_time->stats_file.is_empty() {
            if !_time_print_to(fe_time->stats_file) {
                io::eprintln(
                    f"error [U023E]: cannot write statistics to '{fe_time->stats_file}'",
                )

                out_failed = true
            }
        }

        if want_tt {
            if time_write_trace(fe_time->time_trace) {
                io::eprintln(f"time trace written to '{fe_time->time_trace}'")
            } else {
                io::eprintln(
                    f"error [U023E]: cannot write time trace to '{fe_time->time_trace}'",
                )

                // A bare --time-trace names no path at all; that was never a
                // write failure, so it keeps its old exit status.
                if !fe_time->time_trace.is_empty() {
                    out_failed = true
                }
            }
        }
    }

    if unwrap!(ci)->invocation()->frontend.verbose {
        io::eprintln(f"compilation: {result.summary()}")
    }

    return if (result.ok() && !out_failed) => EXIT_OK else => EXIT_FAILURE
}
