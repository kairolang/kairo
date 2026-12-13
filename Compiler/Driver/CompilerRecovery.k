/// --- The Kairo Project -------------------- Driver/CompilerRecovery.k --- ///
///
///   CompilerInstance, part: --check-past-syntax-errors, the language
///   server's index run over a graph with syntax errors in it
///   (Compiler/Spec/LanguageServer.md section 9). Decides, between the parse
///   and Sema, whether the run may go on and which files Sema leaves
///   unchecked. An `extend` of the class in CompilerInstance.k
///   (Driver/module.k).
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
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import AST::Context::ASTContext::ASTContext
import AST::Context::GlobalDisambigTable::GlobalDisambigTable
import AST::Context::TranslationUnit::TranslationUnit
import AST::LangItems::builtin_root_name
import AST::Node::Casting::dyn_cast
import AST::Node::Declarations::{
    FnBodyKind,
    FunctionDecl,
}
import Driver::CompilerInstance::CompilerInstance
import Support::NullAddr::is_null_addr
import std::io

extend CompilerInstance {
    /// whether an action whose parse reported errors may still run
    /// Sema, for a tool's index; marks the files Sema must skip.
    ///
    /// False, and nothing marked, outside the mode: the action
    /// fails right after the parse. In the mode
    /// the run goes on only when every error since `errors_at_start`
    /// is one file's own (its parse sink counted it): an error the
    /// dependency scan or the PP reported straight to the engine
    /// (a lexing error, an import that did not resolve) belongs to
    /// no file, and Sema over a graph missing a piece reports what
    /// that piece would have declared as undeclared.
    ///
    ///          A file with a syntax error is skipped, and so is every file
    ///          that imports one, directly or through others: its uses of the
    ///          broken file's names have nothing sound to resolve to. What is
    ///          left is closed under imports (a kept file's imports are kept),
    ///          so Sema over it is Sema over a smaller, healthy graph.
    ///          A broken file under the builtin root, or with a --prelude or
    ///          --force-include in play, reaches every file without an edge
    ///          saying so: the run fails as today rather than guess.
    prot fn admit_past_syntax_errors(self,
                                     gs:              *GlobalDisambigTable,
                                     const fids:      [u32],
                                     errors_at_start: u32) -> bool {
        if !self.invocation()->frontend.check_past_syntax {
            return false
        }

        if is_null_addr(gs) {
            return false
        }

        // A live check runs Sema again in the same instance: what an earlier
        // run skipped is decided afresh.
        for var f: u32 in fids {
            var *c? = gs->get_context(f)
            if c != &null {
                c->syntax_skipped = false
            }
        }

        var broken   = llvm::DenseSet<u64>()
        var in_graph = llvm::DenseSet<u64>()
        if !self._errors_by_file(
            gs,
            fids,
            errors_at_start,
            &broken,
            &in_graph,
            false,
        ) {
            return false
        }

        if (!self.invocation()->pp.prelude_path.is_empty())
            || self.invocation()->pp.force_includes.size() > 0 {
            return false
        }

        // The builtin subtree: every file imports its root implicitly (the
        // prelude edge is stamped in Sema, after this), so a broken file
        // there reaches every file.
        var *table = unwrap!(self.pp())->get_symbol_table()
        var bsym   = table->intern(builtin_root_name())
        for var f: u32 in fids {
            if !broken.contains(f as u64) {
                continue
            }

            var *ctx? = gs->get_context(f)
            var *segs = &unwrap!(ctx)->module_base.segments
            if segs->size() > 0 && (*segs)[0].name == bsym {
                return false
            }
        }

        var bfid = gs->builtin_fid()
        if bfid != u32::MAX && in_graph.contains(bfid as u64) {
            var seen         = llvm::DenseSet<u64>()
            var stack: [u32]
            stack.push(bfid)
            seen.insert(bfid as u64)
            while !stack.is_empty() {
                var f = stack.remove(stack.size() - 1)
                if broken.contains(f as u64) {
                    return false
                }

                var *ctx? = gs->get_context(f)
                if ctx == &null || ctx->tu == &null {
                    continue
                }

                for var j: usize = 0; j < unwrap!(ctx->tu)->import_edges.size(); ++j {
                    var *e = unwrap!(ctx->tu)->import_edges.get(j)
                    if is_null_addr(e) {
                        continue
                    }

                    var t = e->target_fid as u64
                    if in_graph.contains(t) && !seen.contains(t) {
                        seen.insert(t)
                        stack.push(e->target_fid)
                    }
                }
            }
        }

        // A file whose every error is inside function bodies that kept them
        // (ASTParse::closes_lexically) parsed everything else as it would
        // have without them: it is checked with those bodies dropped, each
        // function its signature alone. Decided for all before any is dropped.
        var recovered = llvm::DenseSet<u64>()
        for var f: u32 in fids {
            if broken.contains(f as u64) && Self::_bodies_hold_errors(unwrap!(gs->get_context(f))) {
                recovered.insert(f as u64)
            }
        }

        for var f: u32 in fids {
            if recovered.contains(f as u64) {
                broken.erase(f as u64)
            }
        }

        // Importers, to a fixed point: the graph is small next to the cost
        // of the Sema it saves, and a cycle needs no special case.
        var skipped = broken
        var grew    = true
        while grew {
            grew = false
            for var f: u32 in fids {
                if !in_graph.contains(f as u64) || skipped.contains(f as u64) {
                    continue
                }

                var *ctx? = gs->get_context(f)
                for var j: usize = 0; j < unwrap!(unwrap!(ctx)->tu)->import_edges.size(); ++j {
                    var *e = unwrap!(unwrap!(ctx)->tu)->import_edges.get(j)
                    if !is_null_addr(e) && skipped.contains(e->target_fid as u64) {
                        skipped.insert(f as u64)
                        grew = true
                        break
                    }
                }
            }
        }

        for var f: u32 in fids {
            if skipped.contains(f as u64) {
                unwrap!(gs->get_context(f))->syntax_skipped = true
            }
        }

        for var f: u32 in fids {
            if recovered.contains(f as u64) {
                self._drop_recovered_bodies(gs, f)
            }
        }

        // For Scripts/syntax_recovery_diff.py: whether the run checked the
        // entry (fids[0]) or only what it imports, and how much it skipped.
        if getenv(r"KAIRO_DEBUG_SYNTAX_RECOVERY") != &null && fids.size() > 0 {
            var entry = if skipped.contains(fids[0] as u64) => "skipped" else => "checked"
            io::eprintln(
                f"syntax-recovery: entry {entry}, {skipped.size()} of {in_graph.size()} files skipped, {recovered.size()} checked without their broken bodies",
            )
        }

        return true
    }

    /// whether an action whose parse reported errors may still run Sema
    /// because every one of them was an exact repair: the parser built the
    /// tree the error's fix-it spells (ASTParse::emit_repaired), so Sema
    /// sees the program the fixes would give and its own errors show in
    /// the same run. The action still fails at the check after Sema.
    ///
    /// Outside --check-past-syntax-errors only: in that mode
    /// admit_past_syntax_errors alone decides.
    prot fn admit_repaired_syntax_errors(self,
                                         gs:              *GlobalDisambigTable,
                                         const fids:      [u32],
                                         errors_at_start: u32) -> bool {
        if self.invocation()->frontend.check_past_syntax || is_null_addr(gs) {
            return false
        }

        var broken   = llvm::DenseSet<u64>()
        var in_graph = llvm::DenseSet<u64>()
        return self._errors_by_file(
            gs,
            fids,
            errors_at_start,
            &broken,
            &in_graph,
            true,
        )
    }

    /// Sorts the errors reported since `errors_at_start` by the file of
    /// `fids` whose parse sink counted them: `in_graph` gets every parsed
    /// file, `broken` each one with errors. False when there are none, or
    /// when they are not exactly the files' own: an error the dependency
    /// scan or the PP reported straight to the engine belongs to no file.
    /// With `repaired_only`, also false unless every error of every broken
    /// file is an exact repair (TranslationUnit::repaired_errors).
    priv fn _errors_by_file(self,
                            gs:              *GlobalDisambigTable,
                            const fids:      [u32],
                            errors_at_start: u32,
                            broken:          *llvm::DenseSet<u64>,
                            in_graph:        *llvm::DenseSet<u64>,
                            repaired_only:   bool) -> bool {
        var owned: u32 = 0
        for var f: u32 in fids {
            if self.is_foreign_fid(f) {
                continue
            }

            var *ctx? = gs->get_context(f)
            if ctx == &null || ctx->tu == &null {
                continue
            }

            in_graph->insert(f as u64)
            var n = ctx->diag_sink.error_count()
            if n == 0 {
                continue
            }

            // exact, like the total below: one error the parser did not
            // repair leaves a tree that is not the fixed program
            if repaired_only && unwrap!(ctx->tu)->repaired_errors != n {
                return false
            }

            broken->insert(f as u64)
            owned += n
        }

        // Exact, not at most: a sink that counted an error the engine never
        // got (or the reverse) means the attribution is not what this assumes.
        return (self.diag()->error_count() - errors_at_start) == owned && owned != 0
    }

    /// `f`'s functions whose bodies hold its syntax errors become their
    /// signatures alone.
    priv fn _drop_recovered_bodies(self, gs: *GlobalDisambigTable, f: u32) {
        var *rtu? = unwrap!(gs->get_context(f))->tu
        for var i: usize = 0; i < unwrap!(rtu)->recovered_bodies.size(); ++i {
            var *fd? = dyn_cast<FunctionDecl>(
                *unwrap!(rtu)->recovered_bodies.get(i),
            )

            if fd == &null {
                continue
            }

            // For Scripts/syntax_recovery_diff.py: a diagnostic inside a
            // dropped body would be a cascade; one outside it is about
            // healthy code.
            if getenv(r"KAIRO_DEBUG_SYNTAX_RECOVERY") != &null && fd->body_block != &null {
                var *sm = self.sm()
                var a   = sm->get_line_col(unwrap!(fd->body_block)->range.start)
                var b   = sm->get_line_col(unwrap!(fd->body_block)->range.end)
                io::eprintln(
                    f"syntax-recovery: dropped body {sm->get_filename(f)}:{a.line}-{b.line}",
                )
            }

            fd->body_block     = &null
            fd->body_kind      = FnBodyKind::None
            fd->body_recovered = true
        }
    }

    /// admit_past_syntax_errors for a live check's re-check of `fids`
    /// (Tooling/LiveCheck.k, LiveCheck::past_syntax): each of them
    /// has just been parsed again, in an instance whose other files
    /// are checked and stay as they are.
    ///
    /// True when every file of `fids` that has syntax errors has
    /// them all inside function bodies that can be dropped; those
    /// bodies are then dropped, and Sema checks the files as their
    /// signatures. False, and nothing touched, when one has an error
    /// anywhere else: that file, and so every file that imports it,
    /// cannot be checked (the caller leaves them as they were).
    /// `broken` gets the files that had errors and `errors`
    /// their number, for the caller to match against what the
    /// engine was handed. The builtin root and --prelude /
    /// --force-include never get here: LiveCheck refuses both.
    pub fn admit_bodies_in_place(self,
                                 gs:     *GlobalDisambigTable,
                                 fids:   [const u32;],
                                 broken: *[u32],
                                 errors: *u32) -> bool {
        *errors = 0
        for var f: u32 in fids {
            var *ctx? = gs->get_context(f)
            if ctx == &null || ctx->tu == &null {
                return false
            }

            var n = ctx->diag_sink.error_count()
            if n == 0 {
                continue
            }

            if !Self::_bodies_hold_errors(ctx) {
                return false
            }

            broken->push(f)
            *errors += n
        }

        // Decided for all before any is dropped.
        for var f: u32 in *broken {
            self._drop_recovered_bodies(gs, f)
        }

        return true
    }

    /// Every error of `ctx`'s file is inside a function body the parser kept
    /// it in, and each such function can stand as its signature alone. Not:
    /// an out-of-line member definition (the class's ring expects it to be
    /// one), an `eval` / `const` function or an `inline` one (their bodies
    /// are part of their contract), or a `where` member (its guard is).
    priv static fn _bodies_hold_errors(ctx: *ASTContext) -> bool {
        if is_null_addr(ctx) || ctx->tu == &null {
            return false
        }

        var *tu? = ctx->tu
        if unwrap!(tu)->recovered_bodies.size() == 0
            || unwrap!(tu)->recovered_errors != ctx->diag_sink.error_count() {
            return false
        }

        for var i: usize = 0; i < unwrap!(tu)->recovered_bodies.size(); ++i {
            var *fd? = dyn_cast<FunctionDecl>(
                *unwrap!(tu)->recovered_bodies.get(i),
            )

            if fd == &null
                || fd->is_out_of_line()
                || fd->is_constexpr()
                || fd->is_inline()
                || fd->has_where() {
                return false
            }
        }

        return true
    }
}
