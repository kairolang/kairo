/// --- The Kairo Project ---------------------------- Config/Frontend.k --- ///
///
///   FrontendOptions: action selection, pipeline control and testing settings.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c" import "stdlib.h"
ffi "c++" import "vector"

import Command::FlagRegistry::{
    DEFAULT_MAX_AMT_SMARTPTR_REWRITES,
    DEFAULT_MAX_BORROW_DEPTH,
    DEFAULT_MAX_EXPR_DEPTH,
    DEFAULT_MAX_GENERIC_INSTANTIATIONS,
    DEFAULT_MAX_SCOPE_DEPTH,
    DEFAULT_MAX_THREADS,
    DEFAULT_MAX_TUPLE_ARITY,
    DEFAULT_TEST_EXIT_CODE,
}
import Command::ParsedArgs::ParsedArgs
import Support::Ascii::glob_match
import Support::FileIO::Path::Path

/// Selects the highest-priority pipeline action.
///
/// Precedence (highest -> lowest):
///   Preprocess > SyntaxOnly > TypeCheckOnly > EmitObjOnly
///   > EmitAsm > EmitLLVMIR > EmitLLVMBC > EmitObj (default)
///
/// Post-stage dump flags (print_tokens, print_macros, print_ast, ...) are
/// orthogonal to the primary action and can be combined with any of them.
pub enum FrontendActionKind derives u8 {
    EmitObj,       ///< compile + link (default)
    EmitObjOnly,   ///< compile to .o, no link              (-c)
    EmitAsm,       ///< emit assembly                       (-S / --emit asm)
    EmitLLVMIR,    ///< emit LLVM IR text                   (--emit llvm-ir)
    EmitLLVMBC,    ///< emit LLVM bitcode                   (--emit llvm-bc)
    Preprocess,    ///< preprocessor output only            (-E)
    SyntaxOnly,    ///< stop after parsing                  (--syntax-only)
    TypeCheckOnly, ///< stop after semantic analysis        (--type-check-only)
}

/// --print-unsafe: which files' unsafe uses are printed
pub enum PrintUnsafe derives u8 {
    Off,
    Own, ///< every file outside the bundled library
    All, ///< the bundled library too
}

/// The --emit set, split once and read by both the frontend (what codegen
/// writes) and the linker options (whether the run links).
///
/// One parser, so the frontend and the linker options agree on the
/// set: an empty item names no kind (`obj,` is the item `obj`) and a
/// repeat names its kind once (`asm,asm` is one item).
pub class EmitKinds {
    pub var emit_obj:     bool = false
    pub var emit_asm:     bool = false
    pub var emit_llvm_ir: bool = false
    pub var emit_llvm_bc: bool = false
    /// Items that are no kind at all, in the order given; the driver reports
    /// them (CompilerLink's _plan_outputs).
    pub var unknown: [string]

    /// Splits `raw` (the --emit value) on commas. `dash_s` is -S: alone
    /// (`emit_given` false) it replaces the default obj, beside an explicit
    /// --emit it adds asm.
    pub static fn parse(const raw: string, dash_s: bool, emit_given: bool) -> EmitKinds {
        var k               = EmitKinds()
        var items: [string]
        var cur             = ""
        var run:   usize    = 0
        for var i: usize = 0; i < raw.size(); ++i {
            if raw.data()[i] == (',' as u8) {
                cur += raw[run..i]
                items.push(cur)
                cur = ""
                run = i + 1
            }
        }

        cur += raw[run..]
        items.push(cur)
        for *it in items {
            if it->size() == 0 {
                continue
            }

            if *it == "obj" {
                k.emit_obj = true
            } else if *it == "asm" {
                k.emit_asm = true
            } else if *it == "llvm-ir" {
                k.emit_llvm_ir = true
            } else if *it == "llvm-bc" {
                k.emit_llvm_bc = true
            } else {
                k.unknown.push(it->copy())
            }
        }

        if dash_s {
            k.emit_asm = true
            if !emit_given {
                k.emit_obj = false
            }
        }

        return k
    }

    /// Distinct kinds named.
    pub fn count(const self) -> usize {
        var n: usize = 0
        if self.emit_obj {
            n += 1
        }

        if self.emit_asm {
            n += 1
        }

        if self.emit_llvm_ir {
            n += 1
        }

        if self.emit_llvm_bc {
            n += 1
        }

        return n
    }

    /// Whether this set asks for a link. obj alone does: objects are what a
    /// link is made of. One other kind does not: the run stops at it and -o
    /// (`has_output`) names it. Several kinds link only under -o, which
    /// cannot name any one of them and so is the executable, the kinds
    /// written beside it (CompilerLink's _plan_outputs). No kind (`--emit=`)
    /// links nothing; codegen reports that it has nothing to write.
    pub fn links(const self, has_output: bool) -> bool {
        var n = self.count()
        if n == 1 {
            return self.emit_obj
        }

        return n > 1 && has_output
    }
}

pub class FrontendOptions {
    // output
    pub var output: string = ""
    pub var emit:   string = "obj"
    /// --emit, split. Backend outputs codegen writes per TU, each beside the
    /// others under the object dir (`<module>.o/.s/.ll/.bc`).
    pub var emit_obj:     bool = true
    pub var emit_asm:     bool = false
    pub var emit_llvm_ir: bool = false
    pub var emit_llvm_bc: bool = false
    /// --emit items the driver rejects: not a kind at all, or a kind that is
    /// accepted by the flag but not produced yet. Diagnosed in _plan_outputs,
    /// where there is a diag engine.
    pub var emit_unknown:     [string]
    pub var emit_unsupported: [string]
    // verbosity / timing
    pub var time_trace: string = ""
    pub var stats_file: string = ""
    // concurrency
    pub var thread_count:    i32 = 0                   ///< 0 = hardware concurrency
    pub var max_threads:     i32 = DEFAULT_MAX_THREADS ///< 0 = no cap
    pub var sema_threads:    i32 = 0                   ///< --sema-threads: 0 = thread_count
    pub var codegen_threads: i32 = 0                   ///< --codegen-threads: 0 = thread_count
    pub var sema_order_seed: i32 = 0                   ///< --sema-order-seed: 0 = import order
    /// --interface-pch: "auto" (by size), "on" or "off".
    pub var interface_pch: string = "auto"
    /// -fno-shared-header-set turns this off: one clang parse per header list.
    pub var shared_header_set: bool = true
    pub var max_expr_depth:    i32  = DEFAULT_MAX_EXPR_DEPTH
    pub var max_scope_depth:   i32  = DEFAULT_MAX_SCOPE_DEPTH
    // primary action
    pub var action: FrontendActionKind = FrontendActionKind::EmitObj
    // verbosity / timing
    pub var verbose:     bool = false
    pub var quiet:       bool = false
    pub var suppress:    bool = false
    pub var time_passes: bool = false
    pub var print_stats: bool = false
    // post-stage dump flags (independent of primary action)
    pub var dump_preprocessed:           bool   = false ///< --dump-preprocessed: print reconstructed source to stdout
    pub var print_tokens:                bool   = false
    pub var print_macros:                bool   = false
    pub var print_imports:               bool   = false
    pub var print_unchecked_assumptions: bool   = false ///< --print-unchecked-assumptions: each TU's list, after its checks.
    pub var dump_import_uses:            string = "" ///< --dump-import-uses=<path.json>: Scripts/check.py imports' input
    /// --dump-interface=<path.json> / --dump-deps=<path.json>: incremental
    /// Sema's phase 1 facts (Compiler/Spec/IncrementalSema.md). Either one
    /// turns dependency logging on for the run.
    pub var dump_interface: string = ""
    pub var dump_deps:      string = ""
    /// --incremental-sema / --incr-verify / --print-incr-status /
    /// --incr-paranoid: incremental Sema phase 2 (Driver/ModuleRecords.k).
    /// The first also turns dependency logging on: the records hold I(m).
    pub var incremental_sema:  bool = false
    pub var incr_verify:       bool = false
    pub var print_incr_status: bool = false
    pub var incr_paranoid:     bool = false
    /// --print-incr-plan: the re-check set the stored rows give for this
    /// run's changes (Sema/Incremental/Plan.k).
    pub var print_incr_plan:    bool   = false
    pub var print_emit_plan:    bool   = false
    pub var print_panic_sets:   bool   = false
    pub var print_cxx:          bool   = false ///< --print-cxx: the TU's C++ preamble (interface only) as text
    pub var emit_headers:       string = "" ///< --emit-headers <dir>: write each module's C++ interop header
    pub var emit_header_lines:  bool   = false ///< --emit-headers-line-directives (kals only): `#line` to the Kairo source
    pub var emit_header_layout: bool   = false ///< --emit-headers-layout (kals only): declarations on their Kairo lines
    pub var print_symbols:      bool   = false
    /// The serialized-AST test flags (Compiler/Spec/Serialization.md):
    /// --emit-ast-bin=<path>, --ast-roundtrip (or KAIRO_AST_ROUNDTRIP=1 in
    /// the environment, so an unmodified test suite can run under it) and
    /// --verify-ast-roundtrip.
    pub var emit_ast_bin:         string      = ""
    pub var ast_roundtrip:        bool        = false
    pub var verify_ast_roundtrip: bool        = false
    pub var print_ast:            string      = ""
    pub var print_sema:           bool        = false
    pub var print_unsafe:         PrintUnsafe = PrintUnsafe::Off ///< --print-unsafe[=own|all]; stops at Sema like --type-check-only
    /// A Tooling::SemaObserver, or null. Called with each TU's SemaContext at
    /// SemaPhase::Checked, where --print-sema dumps: names and types are
    /// resolved and no lowering has rewritten the tree yet. Typed `void` here
    /// because Config/ sits below Sema/ and cannot name SemaContext; the one
    /// reader (FrontendAction::_sema_finish) casts it back. Never set from the
    /// command line: a tool (kals) sets it on the invocation it builds.
    pub var sema_observer: unsafe *void = &null
    /// A Diagnostic::FileDiagnostics::FileDiagConsumer, or null: told which
    /// TU's sink is being drained, so it can keep diagnostics per file.
    pub var file_diags: unsafe *void = &null
    /// A live check (Tooling/LiveCheck.k) will run Sema again in this
    /// instance: nothing a later re-check reads is released early.
    pub var live_check: bool = false
    /// --check-past-syntax-errors (kals only, Compiler/Spec/LanguageServer.md
    /// section 9): a graph whose files have syntax errors still goes on to
    /// Sema, over whatever part of it that is sound to check
    /// (Driver/CompilerRecovery.k), so a tool can index it. The action fails
    /// as it would have, with the same diagnostics: nothing after Sema runs.
    pub var check_past_syntax: bool = false
    /// --incr-replay=<script> / --incr-replay-dump=<dir>: check the entry,
    /// then apply the script's edits in this process (Driver/IncrReplay.k).
    pub var incr_replay:         string = ""
    pub var incr_replay_dump:    string = ""
    pub var print_lowered:       bool   = false ///< --print-lowered: the same dump, after the Lower/ passes have rewritten the tree
    pub var print_cg:            bool   = false
    pub var print_ir:            bool   = false ///< --print-ir or any flag of its family
    pub var print_bcir:          bool   = false
    pub var print_generics:      bool   = false
    pub var dump_type_info:      bool   = false
    pub var print_regalloc:      bool   = false
    pub var print_pass_pipeline: bool   = false

    /// --print-ir-include / --print-ir-exclude globs, against
    /// FrontendAction's print name of a unit (prints_ir_of)
    pub var print_ir_include: [string]
    pub var print_ir_exclude: [string]

    // verification passes
    pub var verify_ir:    bool = false
    pub var verify_bcir:  bool = false
    pub var bcir_verbose: bool = false
    pub var bcir_stats:   bool = false
    // The linker owns shared/static/no-entry/dll/save-temps/entry
    // (Config/Linker.k); copies here were never read and could only drift.

    // parser / sema
    pub var max_generic_instantiations: i32 = DEFAULT_MAX_GENERIC_INSTANTIATIONS ///< matches the --cmax-generic-instantiations help; not read yet
    pub var max_tuple_arity:            i32 = DEFAULT_MAX_TUPLE_ARITY ///< a tuple is its arity's record, minted up to LangItems::TUPLE_MAX_ARITY; the flag only lowers (0 = no flag cap)

    // incremental compilation
    pub var incremental:     bool   = false
    pub var incremental_dir: string = ".kairo-cache"
    pub var force_recompile: bool   = false

    // module system
    pub var module_name:      string = ""
    pub var module_cache_dir: string = ".kairo-modules"
    pub var no_module_cache:  bool   = false

    // testing
    pub var testing:         bool   = false
    pub var test_list:       bool   = false
    pub var test_filter:     string = ""
    pub var test_format:     string = "pretty"
    pub var test_threads:    i32    = 0                      ///< 0 = logical CPU count
    pub var test_no_capture: bool   = false
    pub var test_timeout:    i32    = 0                      ///< 0 = no timeout (ms)
    pub var test_exit_code:  i32    = DEFAULT_TEST_EXIT_CODE

    // BCIR / AMT limits
    pub var max_borrow_depth:          i32 = DEFAULT_MAX_BORROW_DEPTH
    pub var max_amt_smartptr_rewrites: i32 = DEFAULT_MAX_AMT_SMARTPTR_REWRITES ///< 0 = unlimited

    // helpers

    /// The nesting cap for builtin and std code. --cmax-scope-depth limits
    /// the user's code; the library is fixed code that must compile under
    /// every cap the user passes, so a lower one does not reach it. The cap
    /// stays a stack guard there: never below the default.
    pub fn library_scope_depth(self) -> i32 {
        if self.max_scope_depth > DEFAULT_MAX_SCOPE_DEPTH {
            return self.max_scope_depth
        }

        return DEFAULT_MAX_SCOPE_DEPTH
    }

    pub fn stops_at_preprocess(self) -> bool {
        return self.action == FrontendActionKind::Preprocess
    }

    pub fn is_syntax_only(self) -> bool {
        return self.action == FrontendActionKind::SyntaxOnly
    }

    pub fn stops_at_parse(self) -> bool {
        return self.action == FrontendActionKind::SyntaxOnly
            || self.action == FrontendActionKind::Preprocess
    }

    pub fn stops_at_sema(self) -> bool {
        return self.action == FrontendActionKind::TypeCheckOnly || self.stops_at_parse()
    }

    pub fn stops_before_codegen(self) -> bool {
        return self.stops_at_sema()
    }

    /// --print-ir prints the unit named `name` (a print name: builtin/...,
    /// std/..., or relative to the working directory) at absolute path
    /// `abs`: it matches some include, or none is given, and no exclude.
    /// An absolute glob (rooted at `/`, or with a drive on Windows) is
    /// matched against `abs` instead.
    pub fn prints_ir_of(self, const name: string, const abs: string) -> bool {
        if !self.print_ir {
            return false
        }

        if self.print_ir_include.size() > 0
            && !FrontendOptions::_any_glob(self.print_ir_include, name, abs) {
            return false
        }

        return !FrontendOptions::_any_glob(self.print_ir_exclude, name, abs)
    }

    priv static fn _any_glob(const globs: [string], const name: string, const abs: string) -> bool {
        for const *g in globs {
            if Path::is_absolute_str(*g) {
                if glob_match(*g, abs) {
                    return true
                }
            } else if glob_match(*g, name) {
                return true
            }
        }

        return false
    }

    /// Three-state string flag: absent -> "", bare -> `dfl`, =value -> value.
    priv static fn _mode_or(@inout args: ParsedArgs, const key: string, dfl: string) -> string {
        if !args.is_set(key) {
            return ""
        }

        var v = args.get_string(key)
        return if (v.is_empty()) => (dfl) else => v
    }

    /// `emit` is EmitKinds::parse of --emit and -S, parsed once for this
    /// and the linker options.
    static fn from_args(@inout args: ParsedArgs, const emit: EmitKinds) -> FrontendOptions {
        var o = FrontendOptions()
        o.output       = args.get_string("output")
        o.emit         = args.get_string("emit")
        o.emit_obj     = emit.emit_obj
        o.emit_asm     = emit.emit_asm
        o.emit_llvm_ir = emit.emit_llvm_ir
        o.emit_llvm_bc = emit.emit_llvm_bc
        for it in emit.unknown {
            o.emit_unknown.push(it.copy())
        }

        o.verbose           = args.get_bool("verbose")
        o.quiet             = args.get_bool("quiet")
        o.suppress          = args.get_bool("suppress")
        o.time_passes       = args.get_bool("time-passes")
        o.time_trace        = args.get_string("time-trace")
        o.print_stats       = args.get_bool("print-stats")
        o.stats_file        = args.get_string("stats-file")
        o.thread_count      = args.get_i32("threads")
        o.sema_threads      = args.get_i32("sema-threads")
        o.codegen_threads   = args.get_i32("codegen-threads")
        o.sema_order_seed   = args.get_i32("sema-order-seed")
        o.interface_pch     = args.get_string("interface-pch")
        o.shared_header_set = args.get_feature("shared-header-set") != 0
        o.max_expr_depth    = args.get_cfg_i32("max-expr-depth")
        o.max_scope_depth   = args.get_cfg_i32("max-scope-depth")
        o.max_threads       = args.get_cfg_i32("max-threads")

        // post-stage dump flags
        o.dump_preprocessed = args.get_bool("dump-preprocessed")
        o.print_tokens      = args.get_bool("print-tokens")
        o.print_macros      = args.get_bool("print-macros")
        o.print_imports     = args.get_bool("print-imports")
        o.print_unchecked_assumptions = args.get_bool(
            "print-unchecked-assumptions",
        )

        o.dump_import_uses     = args.get_string("dump-import-uses")
        o.dump_interface       = args.get_string("dump-interface")
        o.dump_deps            = args.get_string("dump-deps")
        o.incremental_sema     = args.get_bool("incremental-sema")
        o.incr_verify          = args.get_bool("incr-verify")
        o.print_incr_status    = args.get_bool("print-incr-status")
        o.incr_paranoid        = args.get_bool("incr-paranoid")
        o.print_incr_plan      = args.get_bool("print-incr-plan")
        o.incr_replay          = args.get_string("incr-replay")
        o.incr_replay_dump     = args.get_string("incr-replay-dump")
        o.print_emit_plan      = args.get_bool("print-emit-plan")
        o.print_panic_sets     = args.get_bool("print-panic-sets")
        o.print_cxx            = args.get_bool("print-cxx")
        o.emit_headers         = args.get_string("emit-headers")
        o.emit_header_lines    = args.get_bool("emit-headers-line-directives")
        o.emit_header_layout   = args.get_bool("emit-headers-layout")
        o.check_past_syntax    = args.get_bool("check-past-syntax-errors")
        o.print_symbols        = args.get_bool("print-symbols")
        o.emit_ast_bin         = args.get_string("emit-ast-bin")
        o.verify_ast_roundtrip = args.get_bool("verify-ast-roundtrip")
        o.ast_roundtrip        = args.get_bool("ast-roundtrip")
        // not under --print-unsafe: a reloaded tree keeps no place a macro
        // body spells (TranslationUnit::unsafe_at)
        if !o.ast_roundtrip && !args.is_set("print-unsafe") {
            var unsafe *env_rt = getenv(r"KAIRO_AST_ROUNDTRIP")
            if env_rt != &null && (env_rt[0] as u8) == ('1' as u8) {
                o.ast_roundtrip = true
            }
        }

        o.print_ast  = FrontendOptions::_mode_or(&args, "print-ast", "tree")
        o.print_sema = args.get_bool("print-sema")
        if args.is_set("print-unsafe") {
            o.print_unsafe = if (args.get_string("print-unsafe") == "all") => (PrintUnsafe::All)
                             else => PrintUnsafe::Own
        }

        o.print_lowered       = args.get_bool("print-lowered")
        o.print_cg            = args.get_bool("print-cg")
        o.print_ir            = args.get_bool("print-ir")
        o.print_bcir          = args.get_bool("print-bcir")
        o.print_generics      = args.get_bool("print-generics")
        o.dump_type_info      = args.get_bool("dump-type-info")
        o.print_regalloc      = args.get_bool("print-regalloc")
        o.print_pass_pipeline = args.get_bool("print-pass-pipeline")
        o.verify_ir           = args.get_bool("verify-ir")
        o.verify_bcir         = args.get_bool("verify-bcir")
        o.bcir_verbose        = args.get_bool("bcir-verbose")
        o.bcir_stats          = args.get_bool("bcir-stats")
        for g in *args.get_list("print-ir-include") {
            o.print_ir_include.push(g.copy())
        }

        for g in *args.get_list("print-ir-exclude") {
            o.print_ir_exclude.push(g.copy())
        }

        // every flag of the --print-ir family prints; LinkerOptions reads
        // the two scope flags (print_scope), which decide what is emitted
        o.print_ir = o.print_ir
            || args.get_bool("print-ir-no-deps")
            || args.get_bool("print-ir-imports-only")
            || o.print_ir_include.size() > 0
            || o.print_ir_exclude.size() > 0

        // parser / sema
        o.max_generic_instantiations = args.get_cfg_i32(
            "max-generic-instantiations",
        )

        o.max_tuple_arity = args.get_cfg_i32("max-tuple-arity")

        // incremental compilation
        o.incremental     = args.get_bool("incremental")
        o.incremental_dir = args.get_string("incremental-dir")
        o.force_recompile = args.get_bool("force-recompile")

        // module system
        o.module_name      = args.get_string("module-name")
        o.module_cache_dir = args.get_string("module-cache-dir")
        o.no_module_cache  = args.get_bool("no-module-cache")

        // testing
        o.testing         = args.get_bool("test")
        o.test_list       = args.get_bool("test-list")
        o.test_filter     = args.get_string("test-filter")
        o.test_format     = args.get_string("test-format")
        o.test_threads    = args.get_i32("test-threads")
        o.test_no_capture = args.get_bool("test-no-capture")
        o.test_timeout    = args.get_i32("test-timeout")
        o.test_exit_code  = args.get_i32("test-exit-code")

        // BCIR / AMT limits
        o.max_borrow_depth = args.get_cfg_i32("max-borrow-depth")
        o.max_amt_smartptr_rewrites = args.get_cfg_i32(
            "max-amt-smartptr-rewrites",
        )

        // primary action: highest-priority flag wins
        if args.get_bool("preprocess") || args.get_bool("dump-preprocessed") {
            o.action = FrontendActionKind::Preprocess
        } else if args.get_bool("syntax-only") {
            o.action = FrontendActionKind::SyntaxOnly
        } else if args.get_bool("type-check-only") || o.print_unsafe != PrintUnsafe::Off {
            o.action = FrontendActionKind::TypeCheckOnly
        } else if args.get_bool("compile-only") {
            o.action = FrontendActionKind::EmitObjOnly
        } else if args.get_bool("emit-asm") {
            o.action = FrontendActionKind::EmitAsm
        } else if !o.emit_obj && o.emit_asm && !o.emit_llvm_ir && !o.emit_llvm_bc {
            o.action = FrontendActionKind::EmitAsm
        } else if !o.emit_obj && !o.emit_asm && o.emit_llvm_ir && !o.emit_llvm_bc {
            o.action = FrontendActionKind::EmitLLVMIR
        } else if !o.emit_obj && !o.emit_asm && !o.emit_llvm_ir && o.emit_llvm_bc {
            o.action = FrontendActionKind::EmitLLVMBC
        } else {
            o.action = FrontendActionKind::EmitObj
        }

        return o
    }
}
