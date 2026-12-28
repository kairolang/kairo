/// --- The Kairo Project -------------------- Sema/Verify/LoopContext.k --- ///
///
/// Verify break/continue appear in a legal context. Pure
/// structural check: no names, no types, no symbol tables.
///
///   \detail
///     Stage1 semantics: `match` has no fallthrough, so `break` inside a
///     match arm targets the ENCLOSING LOOP, since MatchStmt is transparent
///     to this check and contributes nothing to loop depth. Only the
///     four loop statements do: WhileLoopStmt, LoopStmt, RangedForStmt,
///     IndexedForStmt.
///
///     Checks owned here (sole home for all three):
///       1. bare `break` / `continue` with loop_depth == 0  -> error.
///       2. labeled `break foo` / `continue foo` where no lexically
///          enclosing LabeledStmt (this side of the nearest function/
///          closure boundary) is named `foo`                -> error.
///       3. nested LabeledStmt reusing an enclosing label   -> warning
///          (shadowing makes the outer label unreachable from inside).
///
///     Function and closure bodies are BARRIERS: a break inside a nested
///     fn/closure cannot target a loop outside it, so both reset depth
///     and the label floor on entry and restore on exit.
///
///     Labels compare by Token.imm (per-TU interned immediates): same
///     spelling <=> same imm. No string trips.
///
///     Where an interface stands is checked here too (SC504E): a module, a
///     namespace or an `extend` block holds one, a type or a body does not.
///
///     Read-only walk. The function and closure overrides wrap the base
///     RAV traversal in the barrier bookkeeping. The loop, label and
///     finally overrides MIRROR the base bodies, because the depth changes
///     between the header and the body; if the RAV's traverse for those
///     nodes changes shape, update the mirrors.
///
///   Phase: VERIFY (pre-N; needs only a parsed + expanded tree)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ----------------------------------------------------------------- ///

ffi "c++" import "vector"

import AST::Context::DeclContext::DeclContextKind
import AST::DeclFacts::decl_name_tok
import AST::Node::Casting::{
    cast,
    isa,
}
import AST::Node::Declarations::{
    FunctionDecl,
    InterfaceDecl,
}
import AST::Node::Expressions::ClosureExpr
import AST::Node::Statements::{
    BreakStmt,
    ContinueStmt,
    DeclStmt,
    FinallyStmt,
    IndexedForStmt,
    LabeledStmt,
    LoopStmt,
    PanicStmt,
    RangedForStmt,
    ReturnStmt,
    WhileLoopStmt,
    YieldStmt,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::SemaContext::SemaContext
import Support::NullAddr::is_null_addr
import Token::Token::Token

pub class LoopContextCheck derives RecursiveASTVisitor<LoopContextCheck> {
    pub var sc: *SemaContext

    var loop_depth:    u32         = 0 ///< enclosing loops this side of the barrier.
    var labels:        [Token]         ///< enclosing loop labels, stack order.
    var label_floor:   usize       = 0 ///< labels below this index are behind a fn/closure barrier.
    var finally_depth: u32         = 0 ///< enclosing finally bodies this side of the barrier.
    var body_depth:    u32         = 0 ///< enclosing function or closure bodies; 0 is file scope.
    var closure_at:    SourceRange     ///< the innermost enclosing closure; invalid outside one.

    fn LoopContextCheck(self, sc: *SemaContext) {
        self.sc = sc
    }

    fn run(self) {
        self.run(self.sc->tu)
    }

    /// Is `label` the name of any enclosing loop label above the barrier?
    priv fn _label_visible(self, label: Token) -> bool {
        var i: usize = self.labels.size()
        while i > self.label_floor {
            i = i - 1
            if self.labels[i].imm == label.imm {
                return true
            }
        }

        return false
    }

    priv fn _refuse_interface(self,
                              n:          *InterfaceDecl,
                              place:      string,
                              at:         SourceRange,
                              const note: string) {
        var name = n->name.range
        var b = self.sc->diag->report(
            DiagID::SC504E,
            name.start,
            f"an interface cannot be nested in {place}",
        )

        b.first(name, "declared here")
        b.note(DiagCode(DiagID::SC504N), at.start, note.copy())->child_first(at)
        b.fix("declare the interface at module scope")
        b.emit()
    }

    /// Codegen names no witness for an interface nested in a type and emits
    /// none local to a body, so both stop before any use of one is typed. A
    /// closure has no DeclContext: an interface in it has no `dc_parent`.
    fn visit_interface_decl(self, n: *InterfaceDecl) -> bool {
        var *home? = n->dc_parent
        var place  = ""
        var at     = self.closure_at
        if home != &null {
            match (unwrap!(home))->dc_kind {
                case DeclContextKind::Class {
                    place = "a class"
                } case DeclContextKind::Struct {
                    place = "a struct"
                } case DeclContextKind::Union {
                    place = "a union"
                } case DeclContextKind::Interface {
                    place = "an interface"
                } case DeclContextKind::Function {
                    place = "a function"
                }
                default { }
            }

            var *owner? = (unwrap!(home))->dc_owner
            if owner != &null {
                var named = decl_name_tok(owner).range
                at = if (named.is_valid()) => (named) else => (unwrap!(owner))->range
            }
        }

        if place.is_empty() {
            if self.body_depth == 0 {
                return true
            }

            place = "a function"
        }

        self._refuse_interface(
            n,
            place.copy(),
            at,
            "the enclosing declaration is here",
        )

        return true
    }

    /// A block among a script's top-level statements is a body with no
    /// function around it, so only the statement says the interface is local.
    fn visit_decl_stmt(self, n: *DeclStmt) -> bool {
        if self.body_depth != 0 || is_null_addr(n->decl) || !isa<InterfaceDecl>(n->decl) {
            return true
        }

        var *id    = cast<InterfaceDecl>(n->decl)
        var *home? = id->dc_parent
        if home == &null || (unwrap!(home))->dc_kind == DeclContextKind::TranslationUnit {
            self._refuse_interface(
                id,
                "a function",
                n->range,
                "a script's top-level statements are the body of 'main'",
            )
        }

        return true
    }

    fn visit_break_stmt(self, n: *BreakStmt) -> bool {
        if n->has_label {
            if !self._label_visible(n->label) {
                self.sc->diag->report(
                    DiagID::SC012E,
                    n->range.start,
                    "`break` label does not name an enclosing loop",
                ).first(n->range)->emit()
            }

            return true
        }

        if self.loop_depth == 0 {
            if self.finally_depth > 0 {
                self.sc->diag->report(
                    DiagID::SC014E,
                    n->range.start,
                    "`break` cannot escape a `finally` block; the body runs "
                    "as the destructor of a scope guard, when no enclosing "
                    "loop is live",
                ).first(n->range)->emit()
            } else {
                self.sc->diag->report(
                    DiagID::SC013E,
                    n->range.start,
                    "`break` outside of a loop",
                ).first(n->range)->emit()
            }
        }

        return true
    }

    fn visit_continue_stmt(self, n: *ContinueStmt) -> bool {
        if n->has_label {
            if !self._label_visible(n->label) {
                self.sc->diag->report(
                    DiagID::SC012E,
                    n->range.start,
                    "`continue` label does not name an enclosing loop",
                ).first(n->range)->emit()
            }

            return true
        }

        if self.loop_depth == 0 {
            if self.finally_depth > 0 {
                self.sc->diag->report(
                    DiagID::SC014E,
                    n->range.start,
                    "`continue` cannot escape a `finally` block; the body "
                    "runs as the destructor of a scope guard, when no "
                    "enclosing loop is live",
                ).first(n->range)->emit()
            } else {
                self.sc->diag->report(
                    DiagID::SC013E,
                    n->range.start,
                    "`continue` outside of a loop",
                ).first(n->range)->emit()
            }
        }

        return true
    }

    /// `return` in a finally body would return from the desugared cleanup
    /// lambda, not the enclosing function, so it is illegal outright. A closure
    /// INSIDE the finally resets finally_depth, so its returns stay legal.
    fn visit_return_stmt(self, n: *ReturnStmt) -> bool {
        if self.finally_depth > 0 {
            self.sc->diag->report(
                DiagID::SC014E,
                n->range.start,
                "`return` is not allowed inside a `finally` block; the body "
                "is the destructor of a scope guard and cannot alter the "
                "function's control flow",
            ).first(n->range)->emit()
        }

        return true
    }

    /// A `yield` in a finally body would suspend the guard's destructor, not
    /// the generator; a `panic` there has no error return to produce. Both
    /// are the destructor rule `return` is, and are reported the same way.
    fn visit_yield_stmt(self, n: *YieldStmt) -> bool {
        if self.finally_depth > 0 {
            self.sc->diag->report(
                DiagID::SC014E,
                n->range.start,
                "`yield` is not allowed inside a `finally` block; the body "
                "is the destructor of a scope guard and runs outside the "
                "generator",
            ).first(n->range)->emit()
        }

        return true
    }

    fn visit_panic_stmt(self, n: *PanicStmt) -> bool {
        if self.finally_depth > 0 {
            self.sc->diag->report(
                DiagID::SC014E,
                n->range.start,
                "`panic` is not allowed inside a `finally` block; the body "
                "is the destructor of a scope guard and has no error to "
                "return",
            ).first(n->range)->emit()
        }

        return true
    }

    /// finally body = barrier (a destructor's scope): no outer loops, no
    /// outer labels visible inside.
    fn traverse_finally_stmt(self, n: *FinallyStmt) -> *FinallyStmt {
        if self.dyn()->walkup_finally_stmt(n) == false {
            return n
        }

        // A file-scope statement has no enclosing function, so there is no
        // body for the guard record to be local to and no scope whose exit
        // runs it; FinallyLowering and MoveCheck both assume one.
        if self.body_depth == 0 {
            self.sc->diag->report(
                DiagID::SC239E,
                n->range.start,
                "`finally` outside of a function body; it runs when its "
                "enclosing scope is left, and file scope is never left",
            ).first(n->range)->emit()
            return n
        }

        var saved_depth = self.loop_depth
        var saved_floor = self.label_floor
        self.loop_depth    = 0
        self.label_floor   = self.labels.size()
        self.finally_depth = self.finally_depth + 1
        n->body            = self.dyn()->traverse_block(n->body)
        self.finally_depth = self.finally_depth - 1
        self.loop_depth    = saved_depth
        self.label_floor   = saved_floor
        return n
    }

    fn traverse_while_loop_stmt(self, n: *WhileLoopStmt) -> *WhileLoopStmt {
        if self.dyn()->walkup_while_loop_stmt(n) == false {
            return n
        }

        if !is_null_addr(n->cond) {
            n->cond = unwrap!(self.dyn()->dispatch_expr(n->cond))
        }

        self.loop_depth = self.loop_depth + 1
        n->body         = self.dyn()->traverse_block(n->body)

        self.loop_depth = self.loop_depth - 1
        return n
    }

    fn traverse_loop_stmt(self, n: *LoopStmt) -> *LoopStmt {
        if self.dyn()->walkup_loop_stmt(n) == false {
            return n
        }

        self.loop_depth = self.loop_depth + 1
        n->body         = self.dyn()->traverse_block(n->body)

        self.loop_depth = self.loop_depth - 1
        return n
    }

    fn traverse_ranged_for_stmt(self, n: *RangedForStmt) -> *RangedForStmt {
        if self.dyn()->walkup_ranged_for_stmt(n) == false {
            return n
        }

        if n->iterable != &null {
            n->iterable = self.dyn()->dispatch_expr(n->iterable)
        }

        self.loop_depth = self.loop_depth + 1
        n->body         = self.dyn()->traverse_block(n->body)

        self.loop_depth = self.loop_depth - 1
        return n
    }

    fn traverse_indexed_for_stmt(self, n: *IndexedForStmt) -> *IndexedForStmt {
        if self.dyn()->walkup_indexed_for_stmt(n) == false {
            return n
        }

        if n->init != &null {
            n->init = self.dyn()->dispatch_stmt(n->init)
        }

        if !is_null_addr(n->cond) {
            n->cond = unwrap!(self.dyn()->dispatch_expr(n->cond))
        }

        if !is_null_addr(n->update) {
            n->update = unwrap!(self.dyn()->dispatch_expr(n->update))
        }

        self.loop_depth = self.loop_depth + 1
        n->body         = self.dyn()->traverse_block(n->body)

        self.loop_depth = self.loop_depth - 1
        return n
    }

    fn traverse_labeled_stmt(self, n: *LabeledStmt) -> *LabeledStmt {
        if self.dyn()->walkup_labeled_stmt(n) == false {
            return n
        }

        if self._label_visible(n->label) {
            self.sc->diag->report(
                DiagID::SC015W,
                n->range.start,
                "label shadows an identical enclosing label; the outer "
                "label is unreachable from inside this loop",
            ).first(n->range)->emit()
        }

        self.labels.push(n->label)
        if !is_null_addr(n->inner) {
            n->inner = unwrap!(self.dyn()->dispatch_stmt(n->inner))
        }

        self.labels.pop()
        return n
    }

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        var saved_depth = self.loop_depth
        var saved_floor = self.label_floor
        var saved_fin   = self.finally_depth
        self.loop_depth    = 0
        self.label_floor   = self.labels.size()
        self.finally_depth = 0
        self.body_depth    = self.body_depth + 1
        var *out = RecursiveASTVisitor<LoopContextCheck>::traverse_function_decl(
            self,
            n,
        )

        self.loop_depth    = saved_depth
        self.label_floor   = saved_floor
        self.body_depth    = self.body_depth - 1
        self.finally_depth = saved_fin
        return out
    }

    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        var saved_depth = self.loop_depth
        var saved_floor = self.label_floor
        var saved_fin   = self.finally_depth
        self.loop_depth    = 0
        self.label_floor   = self.labels.size()
        self.finally_depth = 0
        self.body_depth    = self.body_depth + 1
        var saved_at = self.closure_at
        self.closure_at = n->range
        var *out = RecursiveASTVisitor<LoopContextCheck>::traverse_closure_expr(
            self,
            n,
        )

        self.closure_at = saved_at

        self.loop_depth    = saved_depth
        self.label_floor   = saved_floor
        self.body_depth    = self.body_depth - 1
        self.finally_depth = saved_fin
        return out
    }
}
