/// --- The Kairo Project ---------------------- Sema/Check/RuntimeShape.k --- ///
///
/// Where a runtime-shaped struct or class may be held.
///
///   \detail
///     A record with a field `[T; len]` sized by an earlier field
///     (AST/RuntimeShape.k) has a size each object fixes when it is built.
///     It lives in a local, behind a pointer (one word), as a `const` or
///     `@inout` parameter, inline as a field of another record (which is
///     then runtime-shaped too), or in a vector `[S]` of its own. Everywhere
///     a size must be fixed, or the value would be copied or moved, it is
///     SC412E: an element of a fixed array, a map or a set, a tuple member,
///     the payload of a nullable or an enum, a generic argument, a by-value
///     parameter, a return value.
///
///     A class's constructor builds on storage that already exists, so the
///     lengths of a runtime-shaped class come first, from the constructor's
///     shape clause `shape { n: e, ... }`: every length field exactly once,
///     computed from the parameters with no `self` (SC459E). A constructor
///     with no clause gives no lengths, so calling it is SC458E.
///
///     A runtime array has no pointer either: `&a` of one is SC415E, as
///     `*[T; n]` written as a type is (Sema/Resolve/TypeResolve.k). An `&`
///     that marks an `@inout` argument takes no address.
///
///   Phase: CHECKS, before FeatureGateCheck. Reads canonical types only.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::DeclFacts::{
    decl_is_ctor,
    decl_name,
}
import AST::ExprFacts::runtime_array_of
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    EnumVariantDecl,
    FieldDecl,
    FunctionDecl,
    ParamDecl,
    TransferKind,
}
import AST::Node::Expressions::{
    CallExpr,
    UnaryOperatorExpr,
}
import AST::Node::Types::{
    ChainType,
    FixedArrayType,
    MapType,
    NullableType,
    SetType,
    TupleType,
}
import AST::ParamMode::ParamMode
import AST::RuntimeShape::{
    ExtentRefs,
    ShapeClass,
    length_field_named,
    length_fields,
    shape_class,
    shaped_record_of,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Resolve::TypeResolve::report_runtime_array_pointer
import Sema::SemaContext::SemaContext
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

pub class RuntimeShapeCheck derives RecursiveASTVisitor<RuntimeShapeCheck> {
    pub var sc: *SemaContext

    fn RuntimeShapeCheck(self, sc: *SemaContext) {
        self.sc = sc
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self.run(tu)
    }

    /// The written type nodes that hold a type by value.
    fn visit_type(self, t: *Type) -> bool {
        if is_null_addr(t) || t->is_poisoned() {
            return true
        }

        if isa<FixedArrayType>(t) {
            self._by_value(
                cast<FixedArrayType>(t)->element,
                "an element of an array",
            )
        } else if isa<TupleType>(t) {
            var *tt = cast<TupleType>(t)
            for var i: usize = 0; i < tt->elements.size(); ++i {
                self._by_value(tt->elements[i], "a tuple member")
            }
        } else if isa<NullableType>(t) {
            self._by_value(
                cast<NullableType>(t)->inner,
                "the payload of a nullable",
            )
        } else if isa<MapType>(t) {
            self._by_value(cast<MapType>(t)->key, "a key of a map")
            self._by_value(cast<MapType>(t)->value, "a value of a map")
        } else if isa<SetType>(t) {
            self._by_value(cast<SetType>(t)->element, "an element of a set")
        } else if isa<ChainType>(t) {
            var *ct = cast<ChainType>(t)
            for var i: usize = 0; i < ct->segments.size(); ++i {
                var args = ct->segments[i].generic_args
                for var j: usize = 0; j < args.size(); ++j {
                    self._by_value(args[j].ty, "a generic argument")
                }
            }
        }

        return true
    }

    fn visit_param_decl(self, n: *ParamDecl) -> bool {
        if !n->is_self && !n->is_const && n->mode != ParamMode::Inout {
            self._by_value(n->type_, "a by-value parameter")
        }

        return true
    }

    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        self._by_value(n->return_type, "a return value")
        if n->shape_at.is_valid() {
            self._shape_clause(n)
        }

        return true
    }

    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        if n->op_token.kind != TokenKind::OpAmp
            || !n->is_prefix()
            || n->is_mode_marker
            || n->is_poisoned()
            || is_null_addr(n->operand)
            || n->operand->type_ == &null {
            return true
        }

        var *a? = runtime_array_of(n->operand->type_)
        if a == &null {
            return true
        }

        // An array of runtime arrays has no element type to spell.
        var view = ""
        var tu   = TypeUtil(self.sc)
        if runtime_array_of(a->element) == &null {
            view = f"{self.sc->ctx->sm->get_text(n->operand->range)} as [{tu.str(a->element)};]"
        }

        report_runtime_array_pointer(
            self.sc,
            n->range,
            view,
            "take a slice of the array",
        )

        return true
    }

    /// `C(...)` selecting a constructor of a runtime-shaped class with no
    /// shape clause: nothing gives the lengths before the storage exists.
    fn visit_call_expr(self, n: *CallExpr) -> bool {
        var *c? = dyn_cast_if_present<FunctionDecl>(n->ctor_decl)
        if c == &null || c->shape_at.is_valid() || c->transfer != TransferKind::NotTransfer {
            return true
        }

        var *owner? = self._owner(c)
        if shape_class(owner) == ShapeClass::None {
            return true
        }

        var lens: [*FieldDecl]
        length_fields(owner, &lens)
        var on = decl_name(owner, self.sc->ctx)
        var b = self.sc->diag->report(
            DiagID::SC458E,
            n->range.start,
            f"'{on}' has a runtime-sized field; this constructor needs a shape clause giving {self._names(&lens)}",
        )

        b.first(n->range)
        if !c->is_implicit {
            var nt = c->name.range
            b.note(
                DiagCode(DiagID::SC458N),
                nt.start,
                "the constructor is declared here",
            )->child_first(nt)
        }

        b.emit()
        return true
    }

    priv fn _owner(self, f: *FunctionDecl) -> *Decl? {
        var *dc? = f->semantic_dc
        return if (dc != &null) => (dc->owner_decl()) else => &null
    }

    priv fn _names(self, lens: *[*FieldDecl]) -> string {
        var out = ""
        for var i: usize = 0; i < lens->size(); ++i {
            if i > 0 {
                out.push_string(
                    if (i + 1 == lens->size()) => (" and ") else => ", ",
                )
            }

            out.push_string(f"'{self.sc->ctx->get_spelling((*lens)[i]->name)}'")
        }

        return out
    }

    /// The clause gives each length field once, from the parameters: it
    /// runs before the object exists.
    priv fn _shape_clause(self, n: *FunctionDecl) {
        var *owner? = self._owner(n)
        if !decl_is_ctor(n, self.sc->ctx) || shape_class(owner) == ShapeClass::None {
            self._clause_error(
                n->shape_at,
                "a shape clause gives the lengths of a runtime-shaped struct or class; it belongs only on one of its constructors",
            )

            return
        }

        var lens: [*FieldDecl]
        length_fields(owner, &lens)
        var given: [*FieldDecl]
        for var i: usize = 0; i < n->shape_names.size(); ++i {
            var nt  = n->shape_names[i]
            var nm  = self.sc->ctx->get_spelling(nt)
            var *f? = length_field_named(owner, nt, self.sc->ctx)
            if f == &null {
                self._clause_error(
                    nt.range,
                    f"the shape clause must give each length field once: '{nm}' is not a length field of '{decl_name(owner, self.sc->ctx)}'",
                )

                continue
            }

            var twice = false
            for var j: usize = 0; j < given.size(); ++j {
                twice = twice || given[j] == f
            }

            if twice {
                self._clause_error(
                    nt.range,
                    f"the shape clause must give each length field once: '{nm}' is given twice",
                )

                continue
            }

            given.push(unwrap!(f))
            self._no_self(n->shape_values[i], owner)
        }

        for var i: usize = 0; i < lens.size(); ++i {
            var seen = false
            for var j: usize = 0; j < given.size(); ++j {
                seen = seen || given[j] == lens[i]
            }

            if !seen {
                var nm = self.sc->ctx->get_spelling(lens[i]->name)
                self._clause_error(
                    n->shape_at,
                    f"the shape clause must give each length field once: '{nm}' is missing",
                )
            }
        }
    }

    /// A clause value reads the parameters only: `self`, and a field or
    /// method of the object reached without it, do not exist yet.
    priv fn _no_self(self, e: *Expr, owner: *Decl?) {
        var refs = ExtentRefs()
        refs.dispatch_expr(e)
        for var i: usize = 0; i < refs.refs.size(); ++i {
            var *d   = refs.refs[i]
            var *p?  = dyn_cast_if_present<ParamDecl>(d)
            var *dc? = d->semantic_dc
            var member = !isa<ParamDecl>(d) && dc != &null && dc->owner_decl() == owner
            if (p != &null && p->is_self) || member {
                self._clause_error(
                    refs.at[i]->range,
                    "the shape clause runs before the object exists; it cannot read 'self'",
                )

                return
            }
        }
    }

    priv fn _clause_error(self, at: SourceRange, const msg: string) {
        self.sc->diag->report(DiagID::SC459E, at.start, msg.copy()).first(at)->emit()
    }

    fn visit_enum_variant_decl(self, n: *EnumVariantDecl) -> bool {
        for var i: usize = 0; i < n->payload.size(); ++i {
            self._by_value(n->payload[i]->type_, "the payload of an enum")
        }

        return true
    }

    priv fn _by_value(self, t: *Type?, const what: string) {
        if t == &null || !t->range.is_valid() {
            return
        }

        var *d? = shaped_record_of(t)
        if d == &null {
            return
        }

        var nm = decl_name(d, self.sc->ctx)
        self.sc->diag->report(
            DiagID::SC412E,
            t->range.start,
            f"'{nm}' has a run-time size and cannot be {what}; hold it through a pointer or in a vector '[{nm}]'",
        ).first(t->range)->emit()
    }
}
