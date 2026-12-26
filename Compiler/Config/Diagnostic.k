/// --- The Kairo Project -------------------------- Config/Diagnostic.k --- ///
///
///   DiagnosticOptions: diagnostic formatting, severity and budget limits.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Shims.hh"
ffi "c++" import "vector"

import Command::FlagRegistry::{
    DEFAULT_MAX_DIAG_CONTEXT_LINES,
    DEFAULT_MAX_ERRORS,
    DEFAULT_MAX_NOTES,
    DEFAULT_MAX_SUGGESTION_COUNT,
    DEFAULT_MAX_WARNINGS,
    DEFAULT_TAB_WIDTH,
}
import Command::ParsedArgs::ParsedArgs

/// --error-format: which consumer renders the diagnostics. Parsed once
/// (DiagnosticOptions::from_args); the driver branches on this, never on
/// the spelling, so a format the setup accepts is one every site knows.
pub enum ErrorFormat derives u8 {
    Pretty = 0, ///< PrettyDiagConsumer, the default
    Basic,      ///< BasicDiagConsumer, one line per diagnostic
    Json,       ///< BasicDiagConsumer in JSON mode, one object per line
}

/// The flag's spelling of `f`, as --error-format takes it.
pub fn error_format_name(f: ErrorFormat) -> string {
    if f == ErrorFormat::Basic {
        return "basic"
    }

    if f == ErrorFormat::Json {
        return "json"
    }

    return "pretty"
}

/// `s` as a format into `out`; false (and `out` untouched) for a
/// spelling with no consumer.
pub fn error_format_of(const s: string, @inout out: ErrorFormat) -> bool {
    if s == error_format_name(ErrorFormat::Pretty) {
        out = ErrorFormat::Pretty
    } else if s == error_format_name(ErrorFormat::Basic) {
        out = ErrorFormat::Basic
    } else if s == error_format_name(ErrorFormat::Json) {
        out = ErrorFormat::Json
    } else {
        return false
    }

    return true
}

/// Basic and json share BasicDiagConsumer (one line, or one object, per
/// diagnostic); pretty has its own.
pub fn renders_through_basic(f: ErrorFormat) -> bool {
    return f == ErrorFormat::Basic || f == ErrorFormat::Json
}

/// Controls diagnostic formatting, filtering, and budget limits.
pub class DiagnosticOptions {
    /// # severity overrides

    pub var warn_list:   [string] ///< -W<name>
    pub var allow_list:  [string] ///< -A<name>
    pub var deny_list:   [string] ///< -E<name>
    pub var forbid_list: [string] ///< -F<name>
    /// # formatting

    /// --error-format as given, for the message that refuses it and for
    /// the incremental record's f.diag line.
    pub var format: string = error_format_name(ErrorFormat::Pretty)
    /// What `format` names; Pretty when it names nothing (`format_known`
    /// false), which CompilerSetup refuses before anything renders.
    pub var error_format: ErrorFormat = ErrorFormat::Pretty
    pub var format_known: bool        = true
    /// # budget limits (from --c* config flags)

    pub var max_errors:        i32 = DEFAULT_MAX_ERRORS             ///< 0 = unlimited
    pub var max_warnings:      i32 = DEFAULT_MAX_WARNINGS           ///< 0 = unlimited
    pub var max_notes:         i32 = DEFAULT_MAX_NOTES              ///< 0 = unlimited
    pub var max_context_lines: i32 = DEFAULT_MAX_DIAG_CONTEXT_LINES
    pub var max_suggestions:   i32 = DEFAULT_MAX_SUGGESTION_COUNT
    pub var tab_width:         i32 = DEFAULT_TAB_WIDTH
    /// # formatting

    pub var no_color:       bool = false
    pub var show_ids:       bool = false ///< print DiagCode alongside every message
    pub var cascade:        bool = true  ///< cascade suppression via poisoned scopes
    pub var absolute_paths: bool = false
    pub var show_context:   bool = true  ///< print surrounding source lines
    /// --diag-cxx-chain: under an error re-anchored at the Kairo code that
    /// instantiated a C++ template (CL002E), every instantiation step.
    pub var cxx_chain: bool = false
    /// # severity overrides

    pub var warnings_as_errors: bool = false ///< --Werror
    pub var suppress_warnings:  bool = false ///< -w
    pub var wall:               bool = false
    pub var wextra:             bool = false
    pub var wpedantic:          bool = false
    /// -Wshift-count-unproven: a shift on ARM32 whose count mask costs an
    /// instruction (EmitIR::_warn_unproven_shift). Off by default.
    pub var wshift_count_unproven: bool = false
    /// -Wconst-self: a method that never mutates `self` (SC273W) and an
    /// `@inout` parameter never mutated (SC274W), with fix-its
    /// (ParamPassInference). Off by default: the user turns it on for a
    /// pass over a tree, then decides whether it becomes the default.
    pub var wconst_self: bool = false
    /// -Wfield-order: OPT003W also on a record whose declared field order
    /// wastes padding the compiler removes by storing the fields in
    /// another order (FieldOrderLint). Off by default: such a record
    /// costs nothing.
    pub var wfield_order: bool = false
    /// -Wquadratic-loop: OPT006W on a loop that is quadratic by its form
    /// (QuadraticLoopLint). Off by default: the form alone does not say the
    /// loop is slow.
    pub var wquadratic_loop: bool = false
    /// -Wno-nonnull-compare: drops SC403W, a safe `*T` compared with
    /// `&null`. On by default.
    pub var wno_nonnull_compare: bool = false


    pub static fn from_args(@inout args: ParsedArgs) -> DiagnosticOptions {
        var o = DiagnosticOptions()
        o.format       = args.get_string("error-format")
        o.format_known = error_format_of(o.format, &o.error_format)
        var is_tty:   bool = isatty(1) != 0
        var no_color: bool = args.get_bool("no-color")
        // NO_COLOR (any value) turns colour off, as PrettyDiagConsumer's own
        // detection does; --explain reads this field alone.
        o.no_color = !is_tty || no_color || getenv(r"NO_COLOR") != &null
        o.show_ids              = args.get_bool("diag-show-ids")
        o.cascade               = args.get_bool("diag-cascade")
        o.absolute_paths        = args.get_bool("diag-absolute-paths")
        o.show_context          = args.get_bool("diag-show-context")
        o.cxx_chain             = args.get_bool("diag-cxx-chain")
        o.max_errors            = args.get_cfg_i32("max-errors")
        o.max_warnings          = args.get_cfg_i32("max-warnings")
        o.max_notes             = args.get_cfg_i32("max-notes")
        o.max_context_lines     = args.get_cfg_i32("max-diag-context-lines")
        o.max_suggestions       = args.get_cfg_i32("max-suggestion-count")
        o.tab_width             = args.get_cfg_i32("tab-width")
        o.warnings_as_errors    = args.get_bool("Werror")
        o.suppress_warnings     = args.get_bool("nowarn")
        o.wall                  = args.get_bool("Wall")
        o.wshift_count_unproven = args.get_bool("Wshift-count-unproven")
        o.wconst_self           = args.get_bool("Wconst-self")
        o.wfield_order          = args.get_bool("Wfield-order")
        o.wquadratic_loop       = args.get_bool("Wquadratic-loop")
        o.wno_nonnull_compare   = args.get_bool("Wno-nonnull-compare")
        o.wextra                = args.get_bool("Wextra")
        o.wpedantic             = args.get_bool("Wpedantic")
        for s in *args.get_list("warn") {
            o.warn_list.push(s.copy())
        }

        for s in *args.get_list("allow") {
            o.allow_list.push(s.copy())
        }

        for s in *args.get_list("deny") {
            o.deny_list.push(s.copy())
        }

        for s in *args.get_list("forbid") {
            o.forbid_list.push(s.copy())
        }

        return o
    }
}
