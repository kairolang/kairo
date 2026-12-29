/// --- The Kairo Project ------------------ Sema/Type/TypeTestBranch.k --- ///
///
/// The errors of the branches of an `eval if` that compares types.
///
///   \detail
///     A branch of `eval if T == i32` in a generic body is typed with T
///     general and its diagnostics dropped, so an expression refused there is
///     poisoned with no error. The first pass that needs its value reports it
///     here: StringLowering for an f-string, EmitIR for any other expression.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::ExprFacts::strip_parens
import AST::Node::Base::Expr
import AST::Node::Casting::dyn_cast_if_present
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    UnaryOperatorExpr,
}
import Diagnostic::BufferedDiagSink::BufferedDiagSink
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID

/// The first type comparison in `e0`, the condition of an `eval if`, or null
pub fn type_test_of(e0: *Expr?) -> *BinaryOperatorExpr? {
    var *e? = strip_parens(e0)
    var *u? = dyn_cast_if_present<UnaryOperatorExpr>(e)
    if u != &null {
        return type_test_of(u->operand)
    }

    var *b? = dyn_cast_if_present<BinaryOperatorExpr>(e)
    if b == &null || b->type_cmp_lhs != &null {
        return b
    }

    var *l? = type_test_of(b->lhs)
    return if (l != &null) => (l) else => type_test_of(b->rhs)
}

/// The error for `e`, refused in a branch of the `eval if` that makes the
/// comparison `cmp`
pub fn report_refused(sink: *BufferedDiagSink, e: *Expr, cmp: *BinaryOperatorExpr) {
    var b = sink->report(
        DiagCode(DiagID::SC001E),
        e->range.start,
        "this expression does not type-check",
    )

    b.first(e->range)
    b.note(
        DiagCode(DiagID::SC001N),
        cmp->range.start,
        "a type parameter compared here keeps its general type in the branch; to use a value as the type it is compared with, write an overload for that type",
    )->child_first(cmp->range)
    b.emit()
}
