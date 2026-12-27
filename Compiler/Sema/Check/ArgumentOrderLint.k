/// --- The Kairo Project --------------- Sema/Check/ArgumentOrderLint.k --- ///
///
/// Warn when a positional argument follows a named one.
///
///   \detail
///     Names claim their parameters first, wherever they are written, and the
///     positional arguments fill the ones left, in order. So in
///
///         fn sub(a: i32, b: i32) -> i32 { return a - b }
///         sub(b: 1, 3)        // a = 3, b = 1
///
///     nothing at the `3` says which parameter it is. The fix-it writes the
///     positional arguments first, `sub(3, b: 1)`, which gives every
///     parameter the same argument. It also changes the order they are
///     evaluated in, so it is offered only where no argument that moves past
///     another has an effect, reads what one could change or hands an object
///     on, and where no comment stands between them.
///
///     Arguments a macro wrote all have the range of its use, which holds no
///     text of theirs: such a call is not warned.
///
///     A call no candidate takes has its own error and is not warned.
///
///   The lint is SC521W.
///
///   Phase: CHECK (after ExprTyper; before every lowering, so the arguments
///   stand as they were written)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Node::Base::Expr
import AST::Node::Casting::{
    dyn_cast,
    isa,
}
import AST::Node::Expressions::{
    CallExpr,
    NamedArgExpr,
}
import AST::Node::PrimaryExpressions::StringLiteralExpr
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::ClassLifecycle::moves_on_pass
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Support::NullAddr::is_null_addr

/// The pass. Read-only: emits warnings, writes nothing to the AST
pub class ArgumentOrderLint derives RecursiveASTVisitor<ArgumentOrderLint> {
    pub var sc: *SemaContext

    fn ArgumentOrderLint(self, sc: *SemaContext) {
        self.sc = sc
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self.run(tu)
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if n->is_poisoned() {
            return true
        }

        // `named` is the first named argument, `late` the first positional
        // one after it, `last` the last such: what moves is in between
        var named = usize::MAX
        var late  = usize::MAX
        var last  = usize::MAX
        for var i: usize = 0; i < n->args.size(); ++i {
            if is_null_addr(n->args[i]) || !n->args[i]->range.is_valid() {
                return true
            }

            if i > 0 && !(n->args[i - 1]->range.end <= n->args[i]->range.start) {
                return true
            }

            if isa<NamedArgExpr>(n->args[i]) {
                named = if (named == usize::MAX) => (i) else => named
            } else if named != usize::MAX {
                late = if (late == usize::MAX) => (i) else => late
                last = i
            }
        }

        if late == usize::MAX {
            return true
        }

        var free           = true
        var order: [usize]
        for var i = named; i <= last; ++i {
            if !isa<NamedArgExpr>(n->args[i]) {
                order.push(i)
            }
        }

        for var i = named; i <= last; ++i {
            if isa<NamedArgExpr>(n->args[i]) {
                order.push(i)
            }
        }

        // what stands between two arguments stays where it is
        var *sm  = self.sc->ctx->sm
        var text = ""
        for var k: usize = 0; k < order.size(); ++k {
            text += sm->get_text(n->args[order[k]]->range)
            free = free && self._stays(n->args[order[k]])
            if named + k < last {
                var between = sm->get_text(
                    SourceRange(
                        n->args[named + k]->range.end,
                        n->args[named + k + 1]->range.start,
                    ),
                )

                // a range leaves out the parentheses around its argument, and
                // a comment belongs to one of the two
                free = free && between.trim() == ","
                text += between
            }
        }

        var stop = n->range.end
        if last + 1 < n->args.size() {
            stop = n->args[last + 1]->range.start
        }

        var rest = sm->get_text(SourceRange(n->args[last]->range.end, stop))
        free = free && (rest.trim() == ")" || rest.trim().starts_with(","))

        var at = n->args[late]->range
        var b = self.sc->diag->report(
            DiagID::SC521W,
            at.start,
            "a positional argument follows a named one; it goes to the first parameter that no name gives",
        )

        b.first(at)
        if free {
            b.fix(
                n->args[named]->range | n->args[last]->range,
                text,
                "write the positional arguments first",
            )
        }

        b.emit()
        return true
    }

    /// Argument `a` is the same evaluated before or after any other such one
    priv fn _stays(self, a: *Expr) -> bool {
        var *nm? = dyn_cast<NamedArgExpr>(a)
        var *v   = a
        if nm != &null {
            v = unwrap!(nm)->value
        }

        return LowerSynth::pure(v)
            && (isa<StringLiteralExpr>(v) || !moves_on_pass(self.sc, v->type_))
    }
}
