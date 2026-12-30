/// --- The Kairo Project ----------------------- Sema/Lower/FieldForm.k --- ///
///
/// One value for a field whose number type its record's specializations change.
///
///   \detail
///     Braces of a generic body are typed against the first declaration of
///     their record, and a specialization can give the field another number
///     type there. ExprTyper typed the value once more for each such type
///     (InitField::forms). Here they become one expression, an `if` that only
///     the instance decides:
///
///         Cell<T> { v: f(3) }      // v: i32, and f32 in Cell<f32>
///         ->
///         Cell<T> { v: if <v is an f32> => f(3 as f32) else => f(3) }
///
///     The arms are IfExpr::numbers' and the `else` the value as written, for
///     the first declaration and for every type with no form. The conditions
///     are `false`: EmitIR writes the choice on the type the field has
///     (IfExpr::field_of), so an arm an instance does not take is no part of
///     it. The value of an element of a list is chosen in its place in the list.
///
///     A form that a check dropped (ValueForm::dropped) is left out, and the
///     instance then has the value as written.
///
///   Phase: LOWER, ahead of ImplicitConvLowering: X's record of a conversion is
///   keyed by the node, and every lowering has to meet the forms.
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
import AST::Node::Base::{
    Expr,
    Type,
}
import AST::Node::Casting::dyn_cast_if_present
import AST::Node::Expressions::{
    IfExpr,
    InitField,
    ListLiteralExpr,
    ValueForm,
}
import AST::Visitor::ASTWriter::ListBuilder
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::SemaContext

pub class FieldForm derives RecursiveASTVisitor<FieldForm> {
    pub var sc: *SemaContext

    fn FieldForm(self, sc: *SemaContext) {
        self.sc = sc
    }

    fn run(self) {
        self.run(self.sc->tu)
    }

    fn traverse_init_field(self, n: *Expr, f: *InitField) {
        RecursiveASTVisitor<FieldForm>::traverse_init_field(self, n, f)
        if f->value != &null && !f->forms.is_empty() {
            f->value = self._chosen(n, f, unwrap!(f->value), f->typed)
        }
    }

    /// `e`, the value of field `f` of the braces `n` or a part of it that X
    /// typed as `typed`, with its forms.
    priv fn _chosen(self, n: *Expr, f: *InitField, e: *Expr, typed: *Expr?) -> *Expr {
        var kept: [*ValueForm]
        for var i: usize = 0; i < f->forms.size(); ++i {
            var *v = f->forms.get(i)
            if !v->dropped && v->of == e {
                kept.push(v)
            }
        }

        if kept.size() > 0 {
            return self._choice(n, f, e, typed, &kept)
        }

        var *l? = dyn_cast_if_present<ListLiteralExpr>(strip_parens(e))
        var *t? = dyn_cast_if_present<ListLiteralExpr>(strip_parens(typed))
        for var i: usize = 0; l != &null && i < l->elements.size(); ++i {
            var w: *Expr? = null
            if t != &null && t->elements.size() == l->elements.size() {
                w = t->elements[i]
            }

            var **slot = l->elements.get(i)
            *slot = self._chosen(n, f, *slot, w)
        }

        return e
    }

    priv fn _choice(self,
                    n:     *Expr,
                    f:     *InitField,
                    e:     *Expr,
                    typed: *Expr?,
                    kept:  *[*ValueForm]) -> *Expr {
        var *ctx  = self.sc->ctx
        var synth = LowerSynth(self.sc)
        var *q = IfExpr::create(
            ctx,
            e->range,
            synth.bool_literal(e->range, false),
            (*kept)[0]->value,
            e,
        )

        var arms    = ListBuilder<IfExpr::ElseIf>(ctx)
        var numbers = ListBuilder<*Type>(ctx)
        for var i: usize = 0; i < kept->size(); ++i {
            var *v = (*kept)[i]
            numbers.push(v->number)
            q->in_class = q->in_class || v->in_class
            if i > 0 {
                arms.push(
                    IfExpr::ElseIf {
                        condition: synth.bool_literal(e->range, false),
                        body:      v->value,
                        range:     e->range,
                    },
                )
            }
        }

        arms.freeze_into(&q->else_ifs)
        numbers.freeze_into(&q->numbers)
        q->adopt_sema(e)
        q->value_category = Expr::ValueCategory::RValue
        q->field_of       = n->type_
        q->field          = f->field_decl
        q->typed          = typed
        q->open           = (*kept)[0]->open
        return q
    }
}
