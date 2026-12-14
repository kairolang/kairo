/// --- The Kairo Project --------------------------- AST/RuntimeShape.k --- ///
///
/// Runtime-shaped records: a struct or class with a field `[T; len]` whose
/// length is an earlier integer field of the same object.
///
///   \detail
///     The shape class is a property of the declaration, read from its
///     fields every time it is asked, so every pass and every translation
///     unit that sees the declaration agree, and nothing is stored:
///
///       trailing   exactly one runtime field and it is the last field;
///                  every offset is a constant
///       computed   one or two runtime fields otherwise; a later field's
///                  offset is computed from the length fields before it
///       tabled     three or more; a header before the object holds the
///                  offsets
///
///     A field that is itself runtime-shaped (by value) adds its own
///     runtime fields to the count; it is laid out inline. A base class is
///     the same: its fields come first, in the same object, and count.
///
///   Layer: AST. Imports AST only.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::ASTSupport::FrozenList
import AST::Context::ASTContext::ASTContext
import AST::DeclFacts::{
    decl_bases,
    decl_fields,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinType,
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    FieldDecl,
    StorageClass,
    StructDecl,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Types::FixedArrayType
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Support::NullAddr::is_null_addr
import Token::Token::Token

pub enum ShapeClass derives u8 {
    None = 0, ///< no runtime field: an ordinary record
    Trailing,
    Computed,
    Tabled,
}

/// A record nested by value deeper than this is a layout cycle, which
/// TypeCycle reports; the count stops instead of recursing forever.
eval SHAPE_DEPTH: u32 = 64

/// The declarations an extent names, in the order written.
pub class ExtentRefs derives RecursiveASTVisitor<ExtentRefs> {
    pub var refs: [*Decl]
    pub var at:   [*Expr]

    pub fn ExtentRefs(self) { }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if !is_null_addr(n) && n->resolved_decl != &null {
            self.refs.push(unwrap!(n->resolved_decl))
            self.at.push(n)
        }

        return true
    }
}

/// An instance field: one every object of the record holds.
pub fn is_instance_field(f: *FieldDecl?) -> bool {
    if f == &null {
        return false
    }

    return (f->storage == StorageClass::Var || f->storage == StorageClass::Const)
        && !f->is_thread
        && !f->is_anonymous_union
}

/// `f`'s written type when it is a runtime array (`[T; len]`): the syntax
/// node, which keeps the length expression the canonical drops.
pub fn runtime_field_array(f: *FieldDecl?) -> *FixedArrayType? {
    if f == &null || !is_instance_field(f) {
        return &null
    }

    var *a? = dyn_cast_if_present<FixedArrayType>(f->type_)
    if a == &null || !a->runtime_extent {
        return &null
    }

    return a
}

/// The record `t` names by value (not through a pointer), or null.
priv fn _record_decl(t: *Type?) -> *Decl? {
    if t == &null {
        return &null
    }

    var *c? = if (t->canonical != &null) => (t->canonical) else => t
    var *r? = dyn_cast_if_present<RecordType>(canon_unqual(c))
    return if (r != &null) => (r->decl) else => &null
}

/// The runtime-shaped record `t` names by value (not through a pointer),
/// or null.
pub fn shaped_record_of(t: *Type?) -> *Decl? {
    var *d? = _record_decl(t)
    return if (runtime_field_count(d) != 0) => (d) else => &null
}

/// The runtime fields of record `d`: its bases' and its own runtime-array
/// fields, plus the runtime fields of each runtime-shaped field it holds by
/// value.
pub fn runtime_field_count(d: *Decl?, depth: u32 = 0) -> u32 {
    if depth > SHAPE_DEPTH || !(isa_and_present<StructDecl>(d) || isa_and_present<ClassDecl>(d)) {
        return 0
    }

    var n: u32 = 0
    var bs     = decl_bases(d)
    for var i: usize = 0; i < bs.size(); ++i {
        n += runtime_field_count(_record_decl(bs[i].base), depth + 1)
    }

    var fs = decl_fields(d)
    for var i: usize = 0; i < fs.size(); ++i {
        n += _field_count(fs[i], depth)
    }

    return n
}

/// The last instance field of `d`'s object: its own last, else its last
/// base's, since the bases' fields come first.
priv fn _last_field(d: *Decl?, depth: u32 = 0) -> *FieldDecl? {
    if depth > SHAPE_DEPTH {
        return &null
    }

    var fs = decl_fields(d)
    for var i = fs.size(); i > 0; --i {
        if is_instance_field(fs[i - 1]) {
            return fs[i - 1]
        }
    }

    var bs = decl_bases(d)
    for var i = bs.size(); i > 0; --i {
        var *f? = _last_field(_record_decl(bs[i - 1].base), depth + 1)
        if f != &null {
            return f
        }
    }

    return &null
}

priv fn _field_count(f: *FieldDecl, depth: u32) -> u32 {
    if !is_instance_field(f) {
        return 0
    }

    if runtime_field_array(f) != &null {
        return 1
    }

    if f->type_ == &null {
        return 0
    }

    var *c? = if (unwrap!(f->type_)->canonical != &null) => (unwrap!(f->type_)->canonical) else => f->type_
    var *r? = dyn_cast_if_present<RecordType>(canon_unqual(c))
    if r == &null {
        return 0
    }

    return runtime_field_count(r->decl, depth + 1)
}

/// The shape class of record `d` (ShapeClass::None when it is not
/// runtime-shaped).
pub fn shape_class(d: *Decl?) -> ShapeClass {
    var n = runtime_field_count(d)
    if n == 0 {
        return ShapeClass::None
    }

    if n >= 3 {
        return ShapeClass::Tabled
    }

    // trailing: the one runtime field is the last instance field itself, or
    // the last field is a trailing record
    if n == 1 {
        var *last? = _last_field(d)
        if runtime_field_array(last) != &null {
            return ShapeClass::Trailing
        }

        if last != &null && shape_class(shaped_record_of(last->type_)) == ShapeClass::Trailing {
            return ShapeClass::Trailing
        }
    }

    return ShapeClass::Computed
}

pub fn shape_class_name(k: ShapeClass) -> string {
    if k == ShapeClass::Trailing {
        return "trailing"
    }

    if k == ShapeClass::Computed {
        return "computed"
    }

    return if (k == ShapeClass::Tabled) => ("tabled") else => "none"
}

/// The length fields of record `d`: every instance field a runtime field's
/// length names, its bases' first. A length names fields of its own record
/// only (a base's members are never in unqualified scope), so each base
/// keeps its own. Frozen once the object is built.
pub fn length_fields(d: *Decl?, @inout out: [*FieldDecl]) {
    _length_fields(d, &out, 0)
}

priv fn _length_fields(d: *Decl?, out: *[*FieldDecl], depth: u32) {
    if depth > SHAPE_DEPTH {
        return
    }

    var bs = decl_bases(d)
    for var i: usize = 0; i < bs.size(); ++i {
        _length_fields(_record_decl(bs[i].base), out, depth + 1)
    }

    var fs = decl_fields(d)
    for var i: usize = 0; i < fs.size(); ++i {
        var *a? = runtime_field_array(fs[i])
        if a == &null || a->size_expr == &null {
            continue
        }

        var refs = ExtentRefs()
        refs.dispatch_expr(unwrap!(a->size_expr))
        for var j: usize = 0; j < refs.refs.size(); ++j {
            var *g? = dyn_cast_if_present<FieldDecl>(refs.refs[j])
            if g == &null || !is_instance_field(g) || unwrap!(g)->semantic_dc != fs[i]->semantic_dc {
                continue
            }

            var seen = false
            for var k: usize = 0; k < out->size(); ++k {
                seen = seen || (*out)[k] == g
            }

            if !seen {
                out->push(unwrap!(g))
            }
        }
    }
}

/// The first runtime field whose length names `f`, or null: `f` is a
/// length field of its record exactly when there is one.
pub fn sized_field(f: *FieldDecl?) -> *FieldDecl? {
    if f == &null || !is_instance_field(f) || f->semantic_dc == &null {
        return &null
    }

    var fs = decl_fields(unwrap!(f->semantic_dc)->owner_decl())
    for var i: usize = 0; i < fs.size(); ++i {
        var *a? = runtime_field_array(fs[i])
        if a == &null || a->size_expr == &null {
            continue
        }

        var refs = ExtentRefs()
        refs.dispatch_expr(unwrap!(a->size_expr))
        for var j: usize = 0; j < refs.refs.size(); ++j {
            if refs.refs[j] == f {
                return fs[i]
            }
        }
    }

    return &null
}

/// The length field of record `d` a shape clause names `name`, or null.
pub fn length_field_named(d: *Decl?, name: Token, ctx: *ASTContext) -> *FieldDecl? {
    var lens: [*FieldDecl]
    length_fields(d, &lens)
    var want = ctx->get_spelling(name)
    for var i: usize = 0; i < lens.size(); ++i {
        if ctx->get_spelling(lens[i]->name) == want {
            return lens[i]
        }
    }

    return &null
}

/// `t` is an integer type: what a length field must be.
pub fn is_integer_type(t: *Type?) -> bool {
    if t == &null {
        return false
    }

    var *c? = if (t->canonical != &null) => (t->canonical) else => t
    var *b? = dyn_cast_if_present<BuiltinType>(canon_unqual(c))
    return b != &null && b->is_integer()
}
