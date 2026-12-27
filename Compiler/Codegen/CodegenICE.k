/// --- The Kairo Project ------------------------- Codegen/CodegenICE.k --- ///
///
/// An ICE that names the Kairo source it was emitting.
///
///   \detail
///     A bare ICE_IF/ICE_FAIL reports where in the COMPILER it fired. To
///     reduce it, what is needed is where in the PROGRAM: the node codegen
///     was emitting. Every codegen site that holds a node or a range ICEs
///     through codegen_ice instead, which
///
///       1. reports an internal diagnostic at that range (I003E by default)
///          with the ICE text as its message,
///       2. drains the context's buffered sink into the engine and renders
///          it to stderr, since the abort skips the driver's end-of-run
///          flush and a buffered diagnostic would die with the process,
///       3. ICEs with the range's path:line:col appended, so the location
///          survives even if rendering itself is what broke.
///
///     A null context (a sink not yet bound to one) or an invalid range
///     degrades to a plain ICE_FAIL with the same text.
///
///   Phase: CODEGEN (shared by all emitters and sinks)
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
ffi "c++" import "Native/Types.hh"
ffi "c++" import "llvm/Support/PrettyStackTrace.h"
ffi "c++" import "llvm/Support/Signals.h"

import AST::Context::ASTContext::ASTContext
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::FullSourceLocation::FullSourceLocation
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr

/// `path:line:col` of `loc`, or empty when it maps to nothing.
pub fn codegen_ice_loc(ctx: *ASTContext?, loc: SourceLocation) -> string {
    if ctx == &null || is_null_addr(ctx->sm) {
        return ""
    }

    if !loc.is_valid() {
        return ""
    }

    var *sm                      = ctx->sm
    var full: FullSourceLocation = sm->get_line_col(loc)
    if full.line == 0 { // not is_valid(): that rejects fid 0, the main file.
        return ""
    }

    return f"{full.path.full_path()}:{full.line}:{full.column}"
}

/// ICE at `at`, reported as `id`. Never returns.
pub fn codegen_ice(ctx: *ASTContext, id: DiagID, at: SourceRange, const msg: string) {
    var where_ = codegen_ice_loc(ctx, at.start)
    if where_.size() == 0 {
        kairo::std::ice_fail(msg)
    }

    var b = ctx->diag_sink.report(
        DiagCode(id),
        at.start,
        f"internal compiler error: {msg}",
    )

    b.first(at)
    b.emit()
    _print_all(ctx)
    kairo::std::ice_fail(f"{msg}, at {where_}")
}

/// Ends the compile after an error of the program that an emitter reported in
/// `ctx`: the text it was writing lacks the expression, so nothing may read it,
/// neither the backend nor a header. An output the backend has open is
/// removed. Never returns
pub fn codegen_stop(ctx: *ASTContext) {
    _print_all(ctx)
    // On Windows the handlers print a crash report as well as removing the files
    llvm::setBugReportMsg("")
    llvm::RestorePrettyStackState(&null)
    llvm::sys::RunInterruptHandlers()
    kairo::aside_exit(1)
}

/// Prints what `ctx` has reported: the end of the run, which prints it, is not
/// reached
priv fn _print_all(ctx: *ASTContext) {
    if !is_null_addr(ctx->diags) {
        ctx->diag_sink.drain_into(ctx->diags, ctx->sm)
        ctx->diags->flush_consumers_for_ice()
    }
}

/// ICE at `at`, reported as I003E (internal invariant violation).
pub fn codegen_ice(ctx: *ASTContext, at: SourceRange, const msg: string) {
    codegen_ice(ctx, DiagID::I003E, at, msg)
}
