/// --- The Kairo Project --------------------- Sema/Check/AtomicType.k --- ///
///
/// Where `atomic T` may be written, and over which T.
///
///   \detail
///     `atomic T` is the type of a place: a variable, a field of a class or
///     a struct, an element of a fixed array, what a pointer points at, or a
///     name for one of these (a type alias). Anywhere else the type would
///     describe a value, which has no atomic operation, or reach generic
///     code, which reads and writes its T as a plain value: SC510E. T is a
///     scalar of 1, 2, 4 or 8 bytes (SC508E), of a size the target reads,
///     writes and exchanges in one instruction (SC509E, TargetOptions::
///     widest_atomic).
///
///     The positions are a list of what is accepted. A declaration, a pointer
///     and an array each open the type they hold before the walk reaches it;
///     a type written atomic that nothing opened is refused. So a position
///     nobody thought of is an error, never a plain T. An array of atomics
///     is asked the same question as one atomic (_holds).
///
///     An atomic is aligned to its size: a record that packs its fields
///     tighter refuses one that is not, as a field and in the type of a field.
///
///   Phase: CHECK, driven by ConformanceChecking's walk, which visits every
///   declaration, written type and expression once.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::AttrFacts::AttrFacts
import AST::DeclFacts::{
    decl_fields,
    decl_is_imported,
    decl_pattern,
}
import AST::LangItems::LangAttrs
import AST::Mixin::FFILinkage::LinkageKind
import AST::Mixin::TypeQual::TypeQualFlags
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    LaneVectorType,
    RecordType,
    builtin_info,
    canon_has_atomic,
    canon_has_volatile,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    ExtensionDecl,
    FieldDecl,
    StructDecl,
    TypeAliasDecl,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AlignOfExpr,
    SizeOfExpr,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    ChainType,
    FixedArrayType,
    FunctionPointerType,
    MapType,
    NullableType,
    PointerType,
    SetType,
    TupleType,
    VectorType,
}
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Optimize::EnumLayout::EnumLayoutQuery
import Sema::Check::ClassLifecycle::{
    LifecycleTri,
    lifecycle_of,
}
import Sema::SemaContext::SemaContext
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::{
    TypeUtil,
    atomic_part,
    holds_atomic,
}
import Support::NullAddr::is_null_addr

/// Where an atomic may stand, for the messages.
priv fn _places() -> string {
    return "the type of a variable, a field, an array element or the target of a pointer"
}

/// `t` as written or resolved is `atomic` at its outermost level. It asks which
/// T is atomic; where one may stand is _holds.
priv fn _is_atomic(t: *Type?) -> bool {
    return t != &null && (t->is_atomic() || canon_has_atomic(t->canonical))
}

/// `t` is a place no value can be: an atomic, or an array of them at any depth.
priv fn _holds(t: *Type?) -> bool {
    return t != &null && (t->is_atomic() || holds_atomic(t->canonical))
}

/// The size of the scalar `c`; 0 for one that has none.
priv fn _scalar_size(sc: *SemaContext, c: *Type?) -> u64 {
    // One the library declares (`byte`) has a size size_of leaves open.
    if isa_and_present<BuiltinType>(c) {
        return (unwrap!(c)->size_bits / 8) as u64
    }

    var size:  u64 = 0
    var align: u64 = 0
    EnumLayoutQuery(sc).size_of(TypeUtil(sc).strip_nullable(c), &size, &align)
    return size
}

/// The size of the atomic the canonical `t` is, or is an array of at any
/// depth; 0 for any other type.
pub fn atomic_size(sc: *SemaContext, t: *Type?) -> u64 {
    var *a? = atomic_part(t)
    return if (a != &null) => (_scalar_size(sc, canon_unqual(a))) else => 0
}

/// Checks every `atomic` a program writes: its type, its place and the target.
pub class AtomicTypes {
    priv var _sc: *SemaContext
    priv var _tu: TypeUtil
    /// The written types a place around them opened, and those it refuses for
    /// a reason of its own, `_why[i]` that of `_shut[i]`.
    priv var _open: [*Type]
    priv var _shut: [*Type]
    priv var _why:  [string]
    /// The written types that are a type argument of the type around them.
    priv var _args: [*Type]
    /// The canonical records with an atomic argument that are reported, and
    /// the packed instances whose fields are checked.
    priv var _told: [*Type]

    fn AtomicTypes(self, sc: *SemaContext) {
        self._sc = sc
        self._tu = TypeUtil(sc)
    }

    /// Open the type `d` declares its storage, or its name, with.
    pub fn decl(self, d: *Decl) {
        if isa<VariableDecl>(d) {
            var *v = cast<VariableDecl>(d)
            if v->ffi_linkage != LinkageKind::None {
                self._refuse(
                    v->type_,
                    "a variable of another language is not known to be an atomic there",
                )
            } else {
                self._accept(v->type_)
            }
        } else if isa<TypeAliasDecl>(d) {
            var *a   = cast<TypeAliasDecl>(d)
            var *dc? = a->semantic_dc
            // A member alias may stand for an associated type, and generic
            // code names that as it names its T.
            if a->is_associated || dc != &null && _is_record(dc->owner_decl()) {
                const nm = self._sc->ctx->get_spelling(a->name)
                self._refuse(
                    a->aliased,
                    f"generic code can reach the alias as 'T::{nm}', where it looks like any associated type "
                    f"and is copied as a plain value",
                )
            } else {
                self._accept(a->aliased)
            }
        } else if isa<FieldDecl>(d) {
            self._field(cast<FieldDecl>(d))
        }
    }

    /// `sizeof` and `alignof` measure a type and hold no value of it.
    pub fn expr(self, e: *Expr) {
        if isa<SizeOfExpr>(e) {
            self._accept(cast<SizeOfExpr>(e)->type_arg)
        } else if isa<AlignOfExpr>(e) {
            self._accept(cast<AlignOfExpr>(e)->type_arg)
        }
    }

    /// The written type `t`: what it opens, and whether it may be atomic
    /// where it stands.
    pub fn written(self, t: *Type) {
        if isa<PointerType>(t) {
            self._accept(cast<PointerType>(t)->pointee)
        } else if isa<FixedArrayType>(t) {
            var *a = cast<FixedArrayType>(t)
            // An array that may not stand here is reported once, as a whole.
            if t in self._open && _sized_at_run_time(canon_unqual(t->canonical)) {
                self._refuse(
                    a->element,
                    "an array of atomics has a constant length",
                )
            } else {
                self._accept(a->element)
            }
        }

        self._arguments(t)
        // A canonical type is no text of the program: `argument` has it.
        if !_holds(t) || t->is_poisoned() || t->canonical == t || !t->range.start.is_valid() {
            return
        }

        if _is_atomic(t) && self._bad_scalar(t) || t in self._open {
            return
        }

        const what = if (_is_atomic(t)) => ("'atomic'") else => "an array of atomics"
        var b = self._sc->diag->report(
            DiagID::SC510E,
            t->range.start,
            f"{what} cannot be written here: it is {_places()}",
        )

        b.first(t->range)
        if t in self._args {
            b.note(
                t->range.start,
                "generic code reads and writes its type parameter as a plain value",
            )
        }

        for var i: usize = 0; i < self._shut.size(); ++i {
            if self._shut[i] == t {
                b.note(t->range.start, self._why[i].copy())
                break
            }
        }

        b.emit()
    }

    /// SC508E or SC509E for the atomic type `t`, whose T no atomic serves or
    /// this target has none for. True when reported.
    priv fn _bad_scalar(self, t: *Type) -> bool {
        var why = self._not_scalar(t)
        if why.size() > 0 {
            const takes = "an integer, 'bool', 'char', a float, a pointer or an enum without payloads"
            self._sc->diag->report(
                DiagID::SC508E,
                t->range.start,
                f"'atomic' needs {takes}, of 1, 2, 4 or 8 bytes; {why}",
            ).first(t->range)->emit()
            return true
        }

        var *target = &self._sc->ctx->ci->target
        var bytes   = atomic_size(self._sc, t->canonical)
        if bytes > target->widest_atomic {
            const ty = self._tu.str(t->canonical)
            self._sc->diag->report(
                DiagID::SC509E,
                t->range.start,
                f"'{ty}' is {bytes} bytes; {target->describe()} has no lock-free atomic of that size",
            ).first(t->range)->emit()
            return true
        }

        return false
    }

    /// The canonical `holder` (a record, a `T?`) takes the type `arg` as an
    /// argument. One the program wrote there is reported by `written`; any
    /// other (`a[0..2]` of an array of atomics) is reported here at `at`, once
    /// per `holder`, and not again after `written`. True for an argument that
    /// is refused: `holder` is then checked no further.
    pub fn argument(self, holder: *Type, arg: *Type?, at: SourceRange, is_written: bool) -> bool {
        if !holds_atomic(arg) {
            return false
        }

        const told = holder in self._told
        if !told {
            self._told.push(holder)
        }

        if is_written || told {
            return true
        }

        const whole = self._tu.str(holder)
        const part  = self._tu.str(arg)
        var b = self._sc->diag->report(
            DiagID::SC510E,
            at.start,
            f"this has type '{whole}', and '{part}' is no type argument: 'atomic' is {_places()}",
        )

        b.first(at)
        b.note(
            at.start,
            "generic code reads and writes its type parameter as a plain value",
        )

        b.emit()
        return true
    }

    /// The canonical `t`, an instance of a generic record that packs its
    /// fields: one its parameter types (`t: T`) has its alignment here.
    /// Checked once per instance, reported at `at`.
    pub fn instance(self, t: *Type, at: SourceRange) {
        var *pat? = decl_pattern(cast<RecordType>(t)->decl)
        if AttrFacts::member_cap(pat) == 0 || t in self._told {
            return
        }

        self._told.push(t)
        var s = Substitution(self._sc)
        s.bind_from_record(t)
        var fields = decl_fields(pat)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() || f->type_ == &null {
                continue
            }

            var *c? = unwrap!(f->type_)->canonical
            if c != &null
                && (c->is_dependent() || c->is_instantiation_dependent())
                && self._misaligned(pat, f, s.substitute(c), at) {
                return
            }
        }
    }

    /// SC510E at `at` when `owner` packs its field `f`, of the canonical type
    /// `t`, tighter than an atomic in it needs. True when reported.
    priv fn _misaligned(self, owner: *Decl?, f: *FieldDecl, t: *Type?, at: SourceRange) -> bool {
        const cap = AttrFacts::member_cap(owner)
        if cap == 0 || t == &null {
            return false
        }

        // An `@align` on the field raises its place and the record's own.
        const own = AttrFacts::align_of(f)
        const has = if (own > cap) => (own) else => cap
        const need = if (holds_atomic(t)) => (atomic_size(self._sc, t))
                     else => lifecycle_of(self._sc)->facts_of_type(t).atomic_bytes
        if has >= need {
            return false
        }

        const nm = self._sc->ctx->get_spelling(f->name)
        const pack = if (AttrFacts::is_packed(owner)) => (f"'@{LangAttrs::packed()}'")
                     else => f"'@{LangAttrs::pack()}({cap})'"
        var b = self._sc->diag->report(
            DiagID::SC510E,
            at.start,
            f"field '{nm}' holds an atomic of {need} bytes, and {pack} aligns the field to {has}: "
            f"an atomic is aligned to its size",
        )

        b.first(at)
        b.note(
            f->range.start,
            f"'@{LangAttrs::align()}({need})' on the field keeps it aligned",
        )

        b.emit()
        return true
    }

    priv fn _field(self, f: *FieldDecl) {
        var *dc?    = f->semantic_dc
        var *owner? = if (dc != &null) => (dc->owner_decl()) else => &null
        if AttrFacts::bitfield_of(f) != 0 {
            self._refuse(
                f->type_,
                "a '@fieldwidth' field shares its bytes with the fields beside it",
            )
        } else if isa_and_present<StructDecl>(owner)
            && (AttrFacts::layout_is_c(owner) || cast<StructDecl>(unwrap!(owner))->is_ffi_c()) {
            self._refuse(
                f->type_,
                "a field of a '@layout(c)' or 'ffi \"c\"' struct is plain C data",
            )
        } else if isa_and_present<UnionDecl>(owner) {
            self._refuse(
                f->type_,
                "a union stores its other fields in the same bytes, and they are not atomic",
            )
        } else if isa_and_present<ClassDecl>(owner)
            || isa_and_present<StructDecl>(owner)
                && !cast<StructDecl>(unwrap!(owner))->is_adt_payload {
            self._accept(f->type_)
            if !f->is_static() && f->type_ != &null {
                self._misaligned(owner, f, unwrap!(f->type_)->canonical, f->range)
            }
        } else {
            self._refuse(
                f->type_,
                "a payload is copied out of its enum as a plain value",
            )
        }
    }

    /// The type arguments of the written `t`, and what a container's own
    /// spelling (`[T]`, `{K: V}`, `(A, B)`, `T?`) makes one.
    priv fn _arguments(self, t: *Type) {
        if isa<ChainType>(t) {
            var *c = cast<ChainType>(t)
            for var i: usize = 0; i < c->segments.size(); ++i {
                var *s = c->segments.get(i)
                for var j: usize = 0; j < s->generic_args.size(); ++j {
                    self._argument(s->generic_args.get(j)->ty)
                }
            }
        } else if isa<VectorType>(t) {
            self._argument(cast<VectorType>(t)->element)
        } else if isa<SetType>(t) {
            self._argument(cast<SetType>(t)->element)
        } else if isa<MapType>(t) {
            self._argument(cast<MapType>(t)->key)
            self._argument(cast<MapType>(t)->value)
        } else if isa<NullableType>(t) {
            self._argument(cast<NullableType>(t)->inner)
        } else if isa<TupleType>(t) {
            var *tt = cast<TupleType>(t)
            for var i: usize = 0; i < tt->elements.size(); ++i {
                self._argument(tt->elements[i])
            }
        }
    }

    priv fn _argument(self, t: *Type) {
        if !is_null_addr(t) && _holds(t) {
            self._args.push(t)
        }
    }

    priv fn _accept(self, t: *Type?) {
        if _holds(t) {
            self._open.push(unwrap!(t))
        }
    }

    priv fn _refuse(self, t: *Type?, const why: string) {
        if _holds(t) {
            self._shut.push(unwrap!(t))
            self._why.push(why.copy())
        }
    }

    /// Why the T of the atomic type `t` is none an atomic serves, as the
    /// rest of the message; "" when it is one.
    priv fn _not_scalar(self, t: *Type) -> string {
        if t->canonical == &null {
            return "this type is not known here"
        }

        // A function type's canonical carries no qualifier: only the written
        // word says atomic.
        var *c = unwrap!(canon_unqual(t->canonical))
        if isa<FunctionPointerType>(c) {
            return "'" + self._tu.str(c) + "' is a function type"
        }

        var s = "'" + self._tu.str(c) + "'"
        if _is_twice(t) {
            return s + " is atomic already"
        }

        if t->is_volatile() || canon_has_volatile(t->canonical) {
            return "'volatile' and 'atomic' are two rules for one place, and 'atomic' is the stronger"
        }

        if c->is_dependent() || c->is_instantiation_dependent() {
            return s + " depends on a type parameter"
        }

        if isa<CXXLValueRefType>(c) || isa<CXXRValueRefType>(c) {
            return s + " is a C++ reference"
        }

        if isa<FixedArrayType>(c) {
            return s + (if (_sized_at_run_time(c)) => (" has a size only the running program knows")
                        else => " is an array")
        }

        if isa<LaneVectorType>(c) {
            return s + " is a lane vector"
        }

        if isa<NullableType>(c) && self._tu.pointee(cast<NullableType>(c)->inner) == &null {
            return s + " holds a value beside its null"
        }

        if isa<BuiltinType>(c) {
            var k     = cast<BuiltinType>(c)->builtin
            var *info = builtin_info(k)
            if self._tu.is_void(c) || k == BuiltinKind::Never {
                return s + " holds no bytes"
            }

            if info->is_float() && !info->is_backend_float() {
                return s + " is computed in software"
            }
        }

        if isa<RecordType>(c) {
            var *rd? = self._tu.record_decl(c)
            var *en? = dyn_cast_if_present<EnumDecl>(rd)
            if en == &null || en->is_adt {
                var f = lifecycle_of(self._sc)->facts_of_type(c)
                if f.trivially_copyable == LifecycleTri::No {
                    return s + " is not trivially copyable"
                }

                var *sd? = dyn_cast_if_present<StructDecl>(rd)
                if sd != &null && sd->tuple_arity > 0 {
                    return s + " is a tuple"
                }

                return s + (if (en != &null) => (" is an enum with payloads")
                            else => " is a record")
            }
        }

        var n = _scalar_size(self._sc, c)
        if n == 1 || n == 2 || n == 4 || n == 8 {
            return ""
        }

        return if (n == 0) => (s + " holds no bytes") else => f"{s} is {n} bytes"
    }
}

/// `atomic` is written on `t` twice, or over an alias of an atomic type.
priv fn _is_twice(t: *Type) -> bool {
    var n: usize = 0
    for var i: usize = 0; i < t->spans.size(); ++i {
        if t->spans.get(i)->qual_flag == (TypeQualFlags::IsAtomic as u16) {
            n += 1
        }
    }

    if n != 1 || !isa<ChainType>(t) {
        return n > 1
    }

    var *ct = cast<ChainType>(t)
    if ct->segments.size() == 0 {
        return false
    }

    var *a? = dyn_cast_if_present<TypeAliasDecl>(
        ct->segments.get(ct->segments.size() - 1)->resolved_decl,
    )

    return a != &null
        && !decl_is_imported(a)
        && a->aliased != &null
        && canon_has_atomic(unwrap!(a->aliased)->canonical)
}

/// The canonical `t` is an array with no constant length.
priv fn _sized_at_run_time(t: *Type?) -> bool {
    var *a? = dyn_cast_if_present<FixedArrayType>(t)
    return a != &null && (a->is_incomplete || a->runtime_extent)
}

priv fn _is_record(d: *Decl?) -> bool {
    return isa_and_present<ClassDecl>(d)
        || isa_and_present<StructDecl>(d)
        || isa_and_present<UnionDecl>(d)
        || isa_and_present<EnumDecl>(d)
        || isa_and_present<ExtensionDecl>(d)
}
