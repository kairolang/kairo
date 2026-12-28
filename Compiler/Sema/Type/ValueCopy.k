/// --- The Kairo Project ----------------------- Sema/Type/ValueCopy.k --- ///
///
/// An untyped copy of the expression written for a field.
///
///   \detail
///     A generic record whose specializations give one field other number
///     types serves a generic body with each of them. The value written for
///     that field is typed once per type, and a node holds one type, so each
///     further one needs nodes of its own. The copy is made before the value is
///     typed: it has what names and types resolved to, and nothing else.
///
///     A binder the value declares (a `match` arm's, a `catch` arm's) gets a
///     declaration of its own, and the names of it in the copy are bound to
///     that one.
///
///     A closure, a block with statements, a braced value and what a macro
///     leaves are not copied: `copy` is then null and the value has the one
///     type.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"

import AST::ASTSupport::FrozenList
import AST::Context::ASTContext::ASTContext
import AST::Kind::ExprKind::ExprKind
import AST::Kind::PatternKind::PatternKind
import AST::Node::Base::{
    AstPattern,
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa_and_present,
}
import AST::Node::Declarations::VariableDecl
import AST::Node::Expressions::{
    AlignOfExpr,
    BinaryOperatorExpr,
    CallExpr,
    IfExpr,
    ListLiteralExpr,
    MatchExpr,
    NamedArgExpr,
    SizeOfExpr,
    SubscriptExpr,
    TryCatchExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
    UnsafeExpr,
    UnwrapExpr,
}
import AST::Node::Expressions::ParenExpr
import AST::Node::Patterns::{
    AlternationPattern,
    BindingPattern,
    ConstructorPattern,
    LiteralPattern,
    RangePattern,
    SlicePattern,
    TupleDestructurePattern,
    UnresolvedConstructorPattern,
    WildcardPattern,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    CharacterLiteralExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    NullLiteralExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::MatchCase
import AST::Node::Types::GenericParamType
import AST::Visitor::ASTWriter::ListBuilder

/// The copy of one field's value, or of one element of its list, for another
/// number type of the field (ExprTyper::field_copies).
pub struct FieldCopy {
    pub var at:     usize  = 0    ///< the field's index in the braces.
    pub var of:     *Expr? = null
    pub var number: *Type? = null
    /// The field that is a `number`, in the declaration that says so.
    pub var field: *Decl? = null
    pub var value: *Expr? = null
    /// ValueForm::in_class.
    pub var in_class: bool = false
    /// A node of the value and the copy's, at the same index (ValueCopy).
    pub var from: [*Expr]
    pub var made: [*Expr]
}

pub class ValueCopy {
    priv var _ctx: *ASTContext
    /// A node of the value and its copy, at the same index.
    pub var from: [*Expr]
    pub var made: [*Expr]
    /// A binder the value declares and the copy's own, at the same index.
    priv var _binder: [*Decl]
    priv var _bound:  [*Decl]
    /// The value holds a literal or a call: what the field's type can reach.
    pub var  typed_by_field: bool = false
    priv var _ok:            bool = true

    pub fn ValueCopy(self, ctx: *ASTContext) {
        self._ctx = ctx
    }

    /// The copy of `e`; null when some part of it is not copied.
    pub fn copy(self, e: *Expr) -> *Expr? {
        var *q = self._expr(e)
        return if self._ok => q else => &null
    }

    /// The bytes of `e`, `size` of them, as a node with its own (empty)
    /// annotation list.
    priv fn _node(self, e: *Expr, size: usize) -> *Expr {
        var unsafe *to = unsafe (self._ctx->ast_alloc.alloc(size) as unsafe *Expr)
        __builtin_copy(
            unsafe (to as unsafe *u8),
            unsafe (e as unsafe *const u8),
            size,
        )

        var *q = unsafe (to as *Expr)
        q->init_annotations(&self._ctx->ast_alloc)
        return q
    }

    priv fn _pattern_node(self, p: *AstPattern, size: usize) -> *AstPattern {
        var unsafe *to = unsafe (self._ctx->ast_alloc.alloc(size) as unsafe *AstPattern)
        __builtin_copy(
            unsafe (to as unsafe *u8),
            unsafe (p as unsafe *const u8),
            size,
        )

        var *q = unsafe (to as *AstPattern)
        q->init_annotations(&self._ctx->ast_alloc)
        return q
    }

    priv fn _maybe(self, e: *Expr?) -> *Expr? {
        return if (e != &null) => (self._expr(unwrap!(e))) else => &null
    }

    priv fn _list(self, from: FrozenList<*Expr>, @inout to: FrozenList<*Expr>) {
        var xs = ListBuilder<*Expr>(self._ctx)
        for var i: usize = 0; i < from.size(); ++i {
            xs.push(self._expr(from[i]))
        }

        xs.freeze_into(&to)
    }

    /// `e` itself once a part was refused, so a caller needs no null.
    priv fn _expr(self, e: *Expr) -> *Expr {
        if !self._ok || e->is_poisoned() || e->has_any_annotation() {
            self._ok = false
            return e
        }

        var *q = self._copy_of(e)
        if q == e {
            self._ok = false
            return e
        }

        self.from.push(e)
        self.made.push(q)
        return q
    }

    priv fn _copy_of(self, e: *Expr) -> *Expr {
        match e->kind {
            case ExprKind::IntegerLiteralExpr {
                self.typed_by_field = true
                return cast<IntegerLiteralExpr>(e)->fresh_copy(self._ctx)
            } case ExprKind::FloatingLiteralExpr {
                self.typed_by_field = true
                return cast<FloatingLiteralExpr>(e)->fresh_copy(self._ctx)
            } case ExprKind::CharacterLiteralExpr {
                self.typed_by_field = true
                return cast<CharacterLiteralExpr>(e)->fresh_copy(self._ctx)
            } case ExprKind::BooleanLiteralExpr {
                return cast<BooleanLiteralExpr>(e)->fresh_copy(self._ctx)
            } case ExprKind::NullLiteralExpr {
                return cast<NullLiteralExpr>(e)->fresh_copy(self._ctx)
            } case ExprKind::StringLiteralExpr {
                var *s = cast<StringLiteralExpr>(e)
                return if s->parts.is_empty() => s->fresh_copy(self._ctx) else => e
            }
            default { }
        }

        // the bytes below are an untyped copy only of a node nothing typed
        if e->type_ != &null {
            return e
        }

        match e->kind {
            case ExprKind::NamedIdentExpr {
                return self._name(e)
            } case ExprKind::ChainExpr {
                return self._chain(e)
            } case ExprKind::ParenExpr {
                var *q = cast<ParenExpr>(self._node(e, sizeof(ParenExpr)))
                q->inner = self._expr(q->inner)
                return q
            } case ExprKind::UnaryOperatorExpr {
                var *q = cast<UnaryOperatorExpr>(
                    self._node(e, sizeof(UnaryOperatorExpr)),
                )

                q->operand = self._expr(q->operand)
                return q
            } case ExprKind::BinaryOperatorExpr {
                var *q = cast<BinaryOperatorExpr>(
                    self._node(e, sizeof(BinaryOperatorExpr)),
                )

                q->lhs = self._expr(q->lhs)
                q->rhs = self._expr(q->rhs)
                return q
            } case ExprKind::TypeCastExpr {
                return self._cast(e)
            } case ExprKind::CallExpr {
                self.typed_by_field = true
                var *q = cast<CallExpr>(self._node(e, sizeof(CallExpr)))
                q->callee = self._expr(q->callee)
                self._list(q->args, &q->args)
                return q
            } case ExprKind::NamedArgExpr {
                var *q = cast<NamedArgExpr>(self._node(e, sizeof(NamedArgExpr)))
                q->value = self._expr(q->value)
                return q
            } case ExprKind::SubscriptExpr {
                var *q = cast<SubscriptExpr>(
                    self._node(e, sizeof(SubscriptExpr)),
                )

                q->base  = self._expr(q->base)
                q->index = self._expr(q->index)
                return q
            } case ExprKind::UnwrapExpr {
                var *q = cast<UnwrapExpr>(self._node(e, sizeof(UnwrapExpr)))
                q->operand = self._expr(q->operand)
                return q
            } case ExprKind::UnsafeExpr {
                var *q = cast<UnsafeExpr>(self._node(e, sizeof(UnsafeExpr)))
                q->operand = self._expr(q->operand)
                return q
            } case ExprKind::SizeOfExpr {
                return self._node(e, sizeof(SizeOfExpr))
            } case ExprKind::AlignOfExpr {
                return self._node(e, sizeof(AlignOfExpr))
            } case ExprKind::ListLiteralExpr {
                var *q = cast<ListLiteralExpr>(
                    self._node(e, sizeof(ListLiteralExpr)),
                )

                self._list(q->elements, &q->elements)
                q->repeat_count = self._maybe(q->repeat_count)
                return q
            } case ExprKind::IfExpr {
                return self._if(e)
            } case ExprKind::MatchExpr {
                return self._match(e)
            } case ExprKind::TryCatchExpr {
                return self._try(e)
            }
            default { }
        }

        return e
    }

    priv fn _name(self, e: *Expr) -> *Expr {
        var *q = cast<NamedIdentExpr>(self._node(e, sizeof(NamedIdentExpr)))
        for var i: usize = 0; i < self._binder.size(); ++i {
            if q->resolved_decl == self._binder[i] {
                q->resolved_decl = self._bound[i]
            }
        }

        return q
    }

    priv fn _chain(self, e: *Expr) -> *Expr {
        var *q = cast<ChainExpr>(self._node(e, sizeof(ChainExpr)))
        q->base = self._maybe(q->base)
        var steps = ListBuilder<ChainExpr::Step>(self._ctx)
        for var i: usize = 0; i < q->steps.size(); ++i {
            var st     = *q->steps.get(i)
            var *name? = st.name
            if name != &null {
                st.name = cast<NamedIdentExpr>(self._node(unwrap!(name), sizeof(NamedIdentExpr)))
            }

            steps.push(st)
        }

        steps.freeze_into(&q->steps)
        return q
    }

    /// A cast to a number or a parameter. The typer keeps a list of the casts
    /// that are tested as the program runs (into a closed enum, down a class
    /// hierarchy), and a copy may not add to it.
    priv fn _cast(self, e: *Expr) -> *Expr {
        var *to? = canon_unqual(cast<TypeCastExpr>(e)->target->canonical)
        if !isa_and_present<BuiltinType>(to) && !isa_and_present<GenericParamType>(to) {
            return e
        }

        var *q = cast<TypeCastExpr>(self._node(e, sizeof(TypeCastExpr)))
        q->operand = self._expr(q->operand)
        return q
    }

    priv fn _if(self, e: *Expr) -> *Expr {
        var *q = cast<IfExpr>(self._node(e, sizeof(IfExpr)))
        q->condition = self._expr(q->condition)
        q->then_expr = self._expr(q->then_expr)
        var arms = ListBuilder<IfExpr::ElseIf>(self._ctx)
        for var i: usize = 0; i < q->else_ifs.size(); ++i {
            var arm = *q->else_ifs.get(i)
            arm.condition = self._expr(arm.condition)
            arm.body      = self._expr(arm.body)
            arms.push(arm)
        }

        arms.freeze_into(&q->else_ifs)
        q->else_expr = self._expr(q->else_expr)
        return q
    }

    priv fn _match(self, e: *Expr) -> *Expr {
        var *q = cast<MatchExpr>(self._node(e, sizeof(MatchExpr)))
        q->scrutinee = self._maybe(q->scrutinee)
        var cases = ListBuilder<MatchCase>(self._ctx)
        for var i: usize = 0; i < q->cases.size(); ++i {
            var c = *q->cases.get(i)
            if c.body != &null {
                return e
            }

            self._patterns(c.patterns, &c.patterns)
            c.guard      = self._maybe(c.guard)
            c.expression = self._maybe(c.expression)
            cases.push(c)
        }

        cases.freeze_into(&q->cases)
        return q
    }

    priv fn _try(self, e: *Expr) -> *Expr {
        var *q = cast<TryCatchExpr>(self._node(e, sizeof(TryCatchExpr)))
        q->try_expr = self._expr(q->try_expr)
        var arms = ListBuilder<TryCatchExpr::CatchArm>(self._ctx)
        for var i: usize = 0; i < q->catch_arms.size(); ++i {
            var a = *q->catch_arms.get(i)
            a.decl = self._declared(a.decl)
            if a.binding != &null {
                a.binding = cast<NamedIdentExpr>(self._name(unwrap!(a.binding)))
            }

            a.body = self._maybe(a.body)
            arms.push(a)
        }

        arms.freeze_into(&q->catch_arms)
        return q
    }

    /// The copy's own declaration of binder `d`.
    priv fn _declared(self, d: *Decl?) -> *Decl? {
        var *v? = dyn_cast_if_present<VariableDecl>(d)
        if v == &null {
            return d
        }

        var *q = VariableDecl::create(self._ctx, v->range, v->name, v->storage)
        q->adopt_sema(v)
        q->type_         = v->type_
        q->storage_kw    = v->storage_kw
        q->const_binding = v->const_binding
        q->rebind        = v->rebind
        self._binder.push(unwrap!(d))
        self._bound.push(q)
        return q
    }

    priv fn _patterns(self, from: FrozenList<*AstPattern>, @inout to: FrozenList<*AstPattern>) {
        var ps = ListBuilder<*AstPattern>(self._ctx)
        for var i: usize = 0; i < from.size(); ++i {
            ps.push(self._pattern(from[i]))
        }

        ps.freeze_into(&to)
    }

    priv fn _pattern(self, p: *AstPattern) -> *AstPattern {
        if p->is_poisoned() || p->type_ != &null || p->has_any_annotation() {
            self._ok = false
            return p
        }

        match p->kind {
            case PatternKind::WildcardPattern {
                return self._pattern_node(p, sizeof(WildcardPattern))
            } case PatternKind::LiteralPattern {
                var *q = cast<LiteralPattern>(
                    self._pattern_node(p, sizeof(LiteralPattern)),
                )

                q->value = self._expr(q->value)
                return q
            } case PatternKind::BindingPattern {
                var *q = cast<BindingPattern>(
                    self._pattern_node(p, sizeof(BindingPattern)),
                )

                q->decl = self._declared(q->decl)
                return q
            } case PatternKind::TupleDestructurePattern {
                var *q = cast<TupleDestructurePattern>(
                    self._pattern_node(p, sizeof(TupleDestructurePattern)),
                )

                self._patterns(q->elements, &q->elements)
                return q
            } case PatternKind::ConstructorPattern {
                var *q = cast<ConstructorPattern>(
                    self._pattern_node(p, sizeof(ConstructorPattern)),
                )

                q->head = self._maybe(q->head)
                self._patterns(q->subpatterns, &q->subpatterns)
                return q
            } case PatternKind::UnresolvedConstructorPattern {
                var *q = cast<UnresolvedConstructorPattern>(
                    self._pattern_node(p, sizeof(UnresolvedConstructorPattern)),
                )

                q->head = self._maybe(q->head)
                self._patterns(q->subpatterns, &q->subpatterns)
                return q
            } case PatternKind::AlternationPattern {
                var *q = cast<AlternationPattern>(
                    self._pattern_node(p, sizeof(AlternationPattern)),
                )

                self._patterns(q->alternatives, &q->alternatives)
                return q
            } case PatternKind::RangePattern {
                var *q = cast<RangePattern>(
                    self._pattern_node(p, sizeof(RangePattern)),
                )

                q->lo = self._maybe(q->lo)
                q->hi = self._maybe(q->hi)
                return q
            } case PatternKind::SlicePattern {
                var *q = cast<SlicePattern>(
                    self._pattern_node(p, sizeof(SlicePattern)),
                )

                self._patterns(q->prefix, &q->prefix)
                self._patterns(q->suffix, &q->suffix)
                if q->rest_binding != &null {
                    q->rest_binding = self._pattern(unwrap!(q->rest_binding))
                }

                return q
            }
            default { }
        }

        self._ok = false
        return p
    }
}
