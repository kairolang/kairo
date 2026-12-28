/// --- The Kairo Project -------------------- Sema/Check/PatternSpace.k --- ///
///
/// The value space patterns are checked against: what a column of a
/// pattern matrix ranges over (its domain), which constructor a
/// pattern tests (its head), and the rows a matrix is made of.
///
///   \detail
///     Shared by PatternChecking (usefulness: exhaustiveness and dead arms)
///     and PatternCompilation (decision trees). Neither owns the other's
///     questions, so the vocabulary lives here and holds no policy: nothing
///     in this file diagnoses or writes a slot.
///
///     A column's DOMAIN is read off a pattern's `type_`, which X writes on
///     every pattern it types. A column in which no row has a constructor
///     never needs a domain: the algorithms take the default matrix there.
///
///       ClosedEnum   a Kairo enum, plain or ADT, that is not a flags enum.
///                    Its variants are the whole space (see `closed` below).
///       OpenEnum     a flags enum (a discriminant WRITTEN as `|` or `<<`), or
///                    an imported C++ enum. Any underlying value can occur;
///                    the variants never complete it.
///       Bool         `true`, `false`.
///       Int          an integer of at most 64 bits. Values are KEYS: the
///                    value biased so the type's minimum is 0, which keeps
///                    signed and unsigned in one u64 order. Wider integers
///                    are Opaque.
///       Record       one constructor; arity = instance fields. A tuple is
///                    its arity's record (TupleRecords), so `(a, b)` and
///                    `P(a, b)` are one domain; only the rendering differs.
///       Opaque       everything else (strings, chars, floats, nullables,
///                    pointers, wide integers): values compare by identity
///                    and no finite set of them is complete.
///
///     `closed` is the switch PatternChecking turns to find out whether an
///     exhaustive match relied on the enum being closed. Kairo enums are
///     emitted as C++ `enum class` with a fixed underlying type, so any
///     underlying value is representable (from C++, or through `as`); a
///     match that lists every variant and has no wildcard is exhaustive
///     over the DECLARED values only. MatchLowering applies UnmatchedPolicy
///     to the rest.
///
///     Integer constants are ConstEval's (Sema/Check/ConstEval.k). A bound
///     that does not evaluate, or needs more than 64 bits, is Opaque, which
///     is sound: an opaque value covers nothing, so it can only ask for a
///     `default`, never hide one.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseMap.h"

import AST::ASTSupport::create_empty_frozen_list
import AST::DeclFacts::{
    adt_expansion_at,
    adt_pack_variant,
    adt_variant_at,
    decl_is_imported,
}
import AST::Kind::PatternKind::PatternKind
import AST::Node::Base::{
    AstPattern,
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    EnumVariantDecl,
    FieldDecl,
    IntConst,
    StructDecl,
    VariableDecl,
}
import AST::Node::Expressions::BinaryOperatorExpr
import AST::Node::Patterns::{
    AlternationPattern,
    ConstructorPattern,
    LiteralPattern,
    RangePattern,
    TupleDestructurePattern,
    UnresolvedConstructorPattern,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    NullLiteralExpr,
}
import AST::Node::Statements::MatchCase
import Sema::Check::ConstEval::ConstEval
import Sema::SemaContext::SemaContext
import Sema::Type::TypeUtil::TypeUtil
import Sema::Type::VariadicEnum::VariadicEnum
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::TokenKind::TokenKind

/// Sort `v` ascending and drop repeats: a match's integer cuts, which
/// are O(rows) and must not cost O(rows^2).
pub fn sort_unique_keys(v: *[u64]) {
    v->sort_unstable()
    v->dedup()
}

/// Row lists `a` and `b`, both ascending, merged.
pub fn merge_rows(const a: [u32], const b: [u32]) -> [u32] {
    var out: [u32]
    var i:   usize = 0
    var j:   usize = 0
    while i < a.size() || j < b.size() {
        if j >= b.size() || i < a.size() && (a)[i] < (b)[j] {
            out.push((a)[i])
            i += 1
        } else {
            out.push((b)[j])
            j += 1
        }
    }

    return out
}

/// What a column ranges over. See the file header.
pub enum DomainKind derives u8 {
    Unknown = 0,
    ClosedEnum,
    OpenEnum,
    Bool,
    Int,
    Record,
    Opaque,
}

pub struct Domain {
    pub var kind:    DomainKind = DomainKind::Unknown
    pub var en:      *EnumDecl? = null                ///< ClosedEnum / OpenEnum: the pattern decl.
    pub var rec:     *Decl?     = null                ///< Record: the pattern decl.
    var     bits:    u32        = 0                   ///< Int.
    var     signed_: bool       = false               ///< Int.
    pub var max_key: u64        = 0                   ///< Int: the largest key (2^bits - 1).
    pub var arity:   u32        = 0                   ///< Record.
    /// ClosedEnum: its constructors at this type, in EXPANDED index order
    /// (adt_variant_at): the variants, a pack-expanded one once per element.
    pub var nctors: u32    = 0
    pub var ty:     *Type? = null ///< ClosedEnum: the column's type, which a pack's elements are read off.
}

/// What a pattern's head tests. `Wild` matches every value of the column.
pub enum CtorKind derives u8 {
    Wild = 0,
    Variant, ///< `index` = position in the enum's variant list.
    Bool,    ///< `lo` = 0 (false) or 1 (true).
    Int,     ///< `lo..=hi` in key space.
    Record,
    Opaque, ///< `key` = identity; equal keys are the same value.
}

pub struct Ctor {
    pub var kind:  CtorKind = CtorKind::Wild
    pub var index: u32      = 0
    pub var lo:    u64      = 0
    pub var hi:    u64      = 0
    pub var key:   string
    pub var arity: u32      = 0              ///< sub-columns this constructor opens.
}

/// One row of a pattern matrix. A null column is a wildcard; so is a
/// WildcardPattern or a BindingPattern (X has already rejected an ascribed
/// binder whose type does not match its column).
pub struct PatRow {
    var cols:    [*AstPattern?]
    var arm:     u32            = 0     ///< index of the MatchCase this row came from.
    var alt:     u32            = 0     ///< index of the alternative within the arm.
    var guarded: bool           = false
}

extend PatRow impl Copyable {
    fn copy(const self) -> PatRow {
        var r = PatRow{}
        r.cols    = self.cols.copy()
        r.arm     = self.arm
        r.alt     = self.alt
        r.guarded = self.guarded
        return r
    }
}

pub class PatternSpace {
    pub var sc: *SemaContext = unset_ptr<SemaContext>()
    pub var tu: TypeUtil
    pub var ce: ConstEval
    /// domain_of by type address. The domain walks the enum's variant list
    /// (is_open_enum, ctor_count), and ctor_of asks it once per head per
    /// specialization: uncached, a 5000-arm match was cubic. A pass's types
    /// do not change under it, and the key is an address, never reserved.
    priv var _domains: llvm::DenseMap<u64, Domain>

    fn PatternSpace(self) { }

    pub fn PatternSpace(self, sc: *SemaContext) {
        self.sc = sc
        self.tu = TypeUtil(sc)
        self.ce = ConstEval(sc)
    }

    /// # domains

    /// The domain of a column whose values have type `t`.
    pub fn domain_of(self, t: *Type?) -> Domain {
        if t == &null {
            return Domain{}
        }

        // Keyed by the canonical: every head's `type_` is its own node.
        var *u? = canon_unqual(self.tu.as_value(t))
        if u == &null {
            return Domain{}
        }

        var key = (u as usize as u64)
        var it  = self._domains.find(key)
        if it != self._domains.end() {
            return it->second
        }

        var d = self._domain_of(u)
        self._domains[key] = d
        return d
    }

    priv fn _domain_of(self, u: *Type) -> Domain {
        var d = Domain{}
        // A bounds-checked parameter (Compiler/Spec/Generics.md#decisions) has values no pattern
        // can name: only a wildcard or a binder covers it.
        if u->is_dependent() {
            if self.tu.checked_head(u) != &null {
                d.kind = DomainKind::Opaque
            }

            // A generic ADT at dependent arguments: its variants are its
            // pattern's, one list for every instance unless a variant is
            // pack-expanded (PatternTyping::dependent_adt).
            if isa<RecordType>(u) {
                var *den? = dyn_cast_if_present<EnumDecl>(
                    self.tu.pattern_of(cast<RecordType>(u)->decl),
                )

                if den != &null
                    && den->is_adt
                    && !den->is_imported()
                    && adt_pack_variant(den) == &null {
                    d.en = den
                    d.kind = if (self.is_open_enum(den)) => (DomainKind::OpenEnum)
                             else => DomainKind::ClosedEnum
                    d.ty     = u
                    d.nctors = (den->variants.size() as u32)
                }
            }

            return d
        }

        if self.tu.is_bool(u) {
            d.kind = DomainKind::Bool
            return d
        }

        if self.tu.is_integer(u) {
            var bits = self.tu.int_bits(u)
            if bits == 0 || bits > 64 {
                d.kind = DomainKind::Opaque
                return d
            }

            d.kind    = DomainKind::Int
            d.bits    = (bits as u32)
            d.signed_ = self.tu.is_signed_int(u)
            d.max_key = if (bits == 64) => ((0 as u64) - (1 as u64))
                        else => ((1 as u64) << (bits as u64)) - (1 as u64)
            return d
        }

        if isa<RecordType>(u) {
            if self.tu.is_string(u) {
                d.kind = DomainKind::Opaque
                return d
            }

            var *rd? = self.tu.pattern_of(cast<RecordType>(u)->decl)
            var *en? = dyn_cast_if_present<EnumDecl>(rd)
            if en != &null {
                d.en = en
                d.kind = if (self.is_open_enum(en)) => (DomainKind::OpenEnum)
                         else => DomainKind::ClosedEnum
                d.ty     = u
                d.nctors = (VariadicEnum(self.sc).ctor_count(en, u) as u32)
                return d
            }

            if isa_and_present<StructDecl>(rd) || isa_and_present<ClassDecl>(rd) {
                if decl_is_imported(rd) {
                    d.kind = DomainKind::Opaque
                    return d
                }

                d.kind  = DomainKind::Record
                d.rec   = rd
                d.arity = (self.instance_field_count(rd) as u32)
                return d
            }
        }

        d.kind = DomainKind::Opaque
        return d
    }

    /// An enum whose values are not limited to its variants: an imported C++
    /// enum, or a flags enum. Flags are inferred from the WRITTEN discriminant
    /// syntax, a `|` or `<<` at its top, never from the numeric values:
    /// `West = 3 = East | South` in a default-numbered enum is a coincidence.
    fn is_open_enum(self, en: *EnumDecl?) -> bool {
        if en == &null {
            return false
        }

        if en->is_imported() {
            return true
        }

        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if is_null_addr(v) || v->discriminant == &null {
                continue
            }

            var *e? = self.tu.strip_parens(v->discriminant)
            if e == &null || !isa<BinaryOperatorExpr>(e) {
                continue
            }

            var k = cast<BinaryOperatorExpr>(e)->op_token.kind
            if k == TokenKind::OpPipe || k == TokenKind::OpLessLess || k == TokenKind::KwBitor {
                return true
            }
        }

        return false
    }

    /// Fields a record pattern destructures: the non-static ones, in order.
    pub fn instance_fields(self, rd: *Decl?) -> [*FieldDecl] {
        var out:   [*FieldDecl]
        var fields              = create_empty_frozen_list<*FieldDecl>()
        if isa_and_present<StructDecl>(rd) {
            fields = cast<StructDecl>(unwrap!(rd))->fields
        } else if isa_and_present<ClassDecl>(rd) {
            fields = cast<ClassDecl>(unwrap!(rd))->fields
        }

        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            out.push(f)
        }

        return out
    }

    fn instance_field_count(self, rd: *Decl?) -> usize {
        return self.instance_fields(rd).size()
    }

    /// The variant's position in `en`, or -1.
    fn variant_index(self, en: *EnumDecl?, v: *EnumVariantDecl?) -> i32 {
        if en == &null || v == &null {
            return -1
        }

        // The declaration-order slot first: the scan below is per head, and
        // a match lists every variant.
        if (v->index as usize) < en->variants.size() && en->variants[v->index as usize] == v {
            return v->index as i32
        }

        for var i: usize = 0; i < en->variants.size(); ++i {
            if en->variants[i] == v {
                return i as i32
            }
        }

        // A generic enum's instance may carry its own variant decls: match by
        // name, which is unique within one enum.
        var want = self.tu.decl_name(v)
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *o = en->variants[i]
            if !is_null_addr(o) && self.tu.decl_name(o) == want {
                return i as i32
            }
        }

        return -1
    }

    /// # integer constants

    /// Evaluate `e` as an integer constant. A value past 64 bits is no
    /// key of any Int domain, so it reads as not a constant here.
    fn eval_int(self, e: *Expr?) -> IntConst {
        var c = self.ce.value_or_exact(e)
        if c.overflow {
            c.ok = false
        }

        return c
    }

    /// `c` as a key of `d`, or false when it is out of the type's range.
    fn key_of(self, d: Domain, c: IntConst, out: *u64) -> bool {
        if !c.ok || d.kind != DomainKind::Int {
            return false
        }

        if !d.signed_ {
            if c.neg {
                return false
            }

            if c.mag > d.max_key {
                return false
            }

            *out = c.mag
            return true
        }

        var bias = (1 as u64) << ((d.bits - 1) as u64)
        if c.neg {
            if c.mag > bias {
                return false
            }

            *out = bias - c.mag
            return true
        }

        if c.mag > bias - (1 as u64) {
            return false
        }

        *out = bias + c.mag
        return true
    }

    /// The source spelling of key `k`.
    fn key_str(self, d: Domain, k: u64) -> string {
        if !d.signed_ {
            return f"{k}"
        }

        var bias = (1 as u64) << ((d.bits - 1) as u64)
        if k >= bias {
            return f"{k - bias}"
        }

        return f"-{bias - k}"
    }

    pub fn range_str(self, d: Domain, lo: u64, hi: u64) -> string {
        if lo == hi {
            return self.key_str(d, lo)
        }

        return self.key_str(d, lo) + "..=" + self.key_str(d, hi)
    }

    /// # heads

    /// A pattern that matches every value of its column.
    pub fn is_wild(self, p: *AstPattern?) -> bool {
        if p == &null {
            return true
        }

        return p->kind == PatternKind::WildcardPattern || p->kind == PatternKind::BindingPattern
    }

    /// The constructor `p` tests. Never called on an AlternationPattern
    /// (rows are expanded first) or a wildcard.
    pub fn ctor_of(self, p: *AstPattern?) -> Ctor {
        var c = Ctor{}
        if self.is_wild(p) {
            return c
        }

        var d = self.domain_of(unwrap!(p)->type_)

        match unwrap!(p)->kind {
            case PatternKind::LiteralPattern {
                var *v = cast<LiteralPattern>(unwrap!(p))->value
                if !is_null_addr(v)
                    && isa_and_present<BooleanLiteralExpr>(
                        self.tu.strip_parens(v),
                    ) {
                    c.kind = CtorKind::Bool
                    c.lo = if (cast<BooleanLiteralExpr>(unwrap!(self.tu.strip_parens(v)))->value) => (1)
                           else => (0)
                    c.hi = c.lo
                    return c
                }

                if d.kind == DomainKind::Int {
                    var k: u64 = 0
                    if self.key_of(d, self.eval_int(v), &k) {
                        c.kind = CtorKind::Int
                        c.lo   = k
                        c.hi   = k
                        return c
                    }
                }

                return self._opaque(self._expr_key(v))
            } case PatternKind::RangePattern {
                var *r = cast<RangePattern>(unwrap!(p))
                if d.kind == DomainKind::Int {
                    var lo: u64 = 0
                    var hi: u64 = d.max_key
                    var ok      = true
                    if r->lo != &null {
                        ok = self.key_of(d, self.eval_int(r->lo), &lo) && ok
                    }

                    if r->hi != &null {
                        ok = self.key_of(d, self.eval_int(r->hi), &hi) && ok
                        if ok && !r->is_inclusive {
                            if hi == (0 as u64) {
                                ok = false
                            } // empty: X reported it.
                            else {
                                hi = hi - (1 as u64)
                            }
                        }
                    }

                    if ok && lo <= hi {
                        c.kind = CtorKind::Int
                        c.lo   = lo
                        c.hi   = hi
                        return c
                    }
                }

                return self._opaque(
                    f"range:{self.sc->ctx->get_spelling(unwrap!(p)->range)}",
                )
            } case PatternKind::TupleDestructurePattern {
                // Positional over the tuple's record: field i is element i.
                c.kind = CtorKind::Record
                c.arity = (cast<TupleDestructurePattern>(unwrap!(p))->elements.size() as u32)
                return c
            } case PatternKind::ConstructorPattern {
                return self._ctor_from_resolved(p, d)
            } case PatternKind::UnresolvedConstructorPattern {
                return self._ctor_from_resolved(p, d)
            } default {
                // Slices, recovery: a test this file cannot reason about.
                return self._opaque(f"pat:{(p as usize as u64)}")
            }
        }
    }

    priv fn _ctor_from_resolved(self, p: *AstPattern?, d: Domain) -> Ctor {
        var *rd? = unwrap!(p)->resolved_decl
        if rd == &null {
            return self._opaque(f"pat:{(p as usize as u64)}")
        }

        var *v? = dyn_cast<EnumVariantDecl>(rd)
        if v != &null {
            if d.kind == DomainKind::ClosedEnum {
                var idx = self.variant_index(d.en, v)
                if idx >= 0 {
                    // Element k of a pack-expanded variant is its own
                    // constructor, at the variant's position plus k.
                    if v->is_pack_expansion && unwrap!(p)->pack_index >= 0 {
                        idx += unwrap!(p)->pack_index
                    }

                    var c = Ctor{}
                    c.kind  = CtorKind::Variant
                    c.index = (idx as u32)
                    c.arity = (v->payload.size() as u32)
                    return c
                }
            }

            // Open enum: a variant is one value among unlisted others.
            return self._opaque(f"variant:{self.tu.decl_name(v)}")
        }

        if isa<StructDecl>(rd) || isa<ClassDecl>(rd) {
            var c = Ctor{}
            c.kind  = CtorKind::Record
            c.arity = (self.instance_field_count(rd) as u32)
            return c
        }

        var *vd? = dyn_cast<VariableDecl>(rd)
        if vd != &null {
            if d.kind == DomainKind::Int {
                var k: u64 = 0
                if self.key_of(d, self.eval_int(vd->init), &k) {
                    var c = Ctor{}
                    c.kind = CtorKind::Int
                    c.lo   = k
                    c.hi   = k
                    return c
                }
            }

            return self._opaque(f"const:{(vd as usize as u64)}")
        }

        return self._opaque(f"pat:{(p as usize as u64)}")
    }

    priv fn _opaque(self, const key: string) -> Ctor {
        var c = Ctor{}
        c.kind = CtorKind::Opaque
        c.key  = key.copy()
        return c
    }

    /// Identity of a literal value: its spelling. Two spellings of one value
    /// (`"a"` / `"\x61"`) compare unequal, which only ever keeps an arm alive.
    priv fn _expr_key(self, e: *Expr?) -> string {
        if e == &null {
            return "null-expr"
        }

        var *s? = self.tu.strip_parens(e)
        if isa_and_present<NullLiteralExpr>(s) {
            return "null"
        }

        return f"lit:{self.sc->ctx->get_spelling(unwrap!(s)->range)}"
    }

    /// Does a row whose head is `h` survive specialization by `c`? Integer
    /// segments are cut so that containment is all-or-nothing.
    pub fn covers(self, const h: Ctor, const c: Ctor) -> bool {
        if h.kind == CtorKind::Wild {
            return true
        }

        if h.kind != c.kind {
            return false
        }

        match c.kind {
            case CtorKind::Variant {
                return h.index == c.index
            } case CtorKind::Bool {
                return h.lo == c.lo
            } case CtorKind::Int {
                return h.lo <= c.lo && c.hi <= h.hi
            } case CtorKind::Opaque {
                return h.key == c.key
            } case CtorKind::Record {
                return true
            } default {
                return false
            }
        }
    }

    /// Can one value match both `p` and `q`, two patterns of one column?
    /// False is exact: two variants of a closed enum, `true` and `false`,
    /// integer ranges that do not meet, or such two in one column of a record,
    /// a tuple or a payload. Anything else may overlap (a wildcard, an opaque
    /// value: two spellings of one value have different keys).
    pub fn may_overlap(self, p: *AstPattern?, q: *AstPattern?) -> bool {
        if p != &null && p->kind == PatternKind::AlternationPattern {
            var *a = cast<AlternationPattern>(unwrap!(p))
            for var k: usize = 0; k < a->alternatives.size(); ++k {
                if self.may_overlap(a->alternatives[k], q) {
                    return true
                }
            }

            return false
        }

        if q != &null && q->kind == PatternKind::AlternationPattern {
            return self.may_overlap(q, p)
        }

        if self.is_wild(p) || self.is_wild(q) {
            return true
        }

        var a = self.ctor_of(p)
        var b = self.ctor_of(q)
        if a.kind != b.kind {
            return true
        }

        match a.kind {
            case CtorKind::Variant {
                return a.index == b.index && self._columns_overlap(p, q, a.arity)
            } case CtorKind::Bool {
                return a.lo == b.lo
            } case CtorKind::Int {
                return a.lo <= b.hi && b.lo <= a.hi
            } case CtorKind::Record {
                return self._columns_overlap(p, q, a.arity)
            } default {
                return true
            }
        }
    }

    /// may_overlap of each two sub-columns of `p` and `q`, which test one
    /// constructor: both match a value only where every column of it does.
    priv fn _columns_overlap(self, p: *AstPattern?, q: *AstPattern?, arity: u32) -> bool {
        var a = self.sub_columns(p, arity)
        var b = self.sub_columns(q, arity)
        for var i: usize = 0; i < a.size(); ++i {
            if !self.may_overlap(a[i], b[i]) {
                return false
            }
        }

        return true
    }

    /// Can one value reach both cases `a` and `b`? A case with no pattern
    /// (`default`) matches every value; a case's patterns are alternatives.
    pub fn cases_may_overlap(self, a: *MatchCase, b: *MatchCase) -> bool {
        if a->is_default || b->is_default || a->patterns.size() == 0 || b->patterns.size() == 0 {
            return true
        }

        for var i: usize = 0; i < a->patterns.size(); ++i {
            for var k: usize = 0; k < b->patterns.size(); ++k {
                if self.may_overlap(*a->patterns.get(i), *b->patterns.get(k)) {
                    return true
                }
            }
        }

        return false
    }

    /// # sub-columns

    /// The `arity` sub-columns of `p` under its own constructor. A field the
    /// pattern does not name is a wildcard (null).
    pub fn sub_columns(self, p: *AstPattern?, arity: u32) -> [*AstPattern?] {
        var out: [*AstPattern?]
        for var i: u32 = 0; i < arity; ++i {
            out.push(&null)
        }

        if self.is_wild(p) {
            return out
        }

        if unwrap!(p)->kind == PatternKind::TupleDestructurePattern {
            var *t = cast<TupleDestructurePattern>(unwrap!(p))
            for var i: usize = 0; i < t->elements.size() && i < (arity as usize); ++i {
                out[i] = t->elements[i]
            }

            return out
        }

        var subs = create_empty_frozen_list<*AstPattern>()
        if unwrap!(p)->kind == PatternKind::ConstructorPattern {
            subs = cast<ConstructorPattern>(unwrap!(p))->subpatterns
        } else if unwrap!(p)->kind == PatternKind::UnresolvedConstructorPattern {
            subs = cast<UnresolvedConstructorPattern>(unwrap!(p))->subpatterns
        } else {
            return out
        }

        var fields = self.fields_of_resolved(unwrap!(p)->resolved_decl)
        for var i: usize = 0; i < subs.size(); ++i {
            var *sp = subs[i]
            if is_null_addr(sp) || sp->field_decl == &null {
                continue
            }

            for var k: usize = 0; k < fields.size() && k < (arity as usize); ++k {
                if (unsafe (fields[k] as *Decl)) == sp->field_decl {
                    out[k] = sp
                    break
                }
            }
        }

        return out
    }

    /// The fields a constructor head destructures, in declaration order:
    /// a variant's payload, or a record's instance fields.
    fn fields_of_resolved(self, rd: *Decl?) -> [*FieldDecl] {
        var out: [*FieldDecl]
        if rd == &null {
            return out
        }

        var *v? = dyn_cast<EnumVariantDecl>(rd)
        if v != &null {
            for var i: usize = 0; i < v->payload.size(); ++i {
                out.push(v->payload[i])
            }

            return out
        }

        if isa<StructDecl>(rd) || isa<ClassDecl>(rd) {
            return self.instance_fields(rd)
        }

        return out
    }

    /// # rows

    /// Expand every row whose head is an alternation into one row per
    /// alternative, recursively, keeping arm / alt / guard.
    fn expand_heads(self, @inout rows: [PatRow]) -> [PatRow] {
        var out: [PatRow]
        for var i: usize = 0; i < rows.size(); ++i {
            self._expand_into(&(rows)[i], &out)
        }

        return out
    }

    priv fn _expand_into(self, r: *PatRow, out: *[PatRow]) {
        if r->cols.size() == 0
            || r->cols[0] == &null
            || unwrap!(r->cols[0])->kind != PatternKind::AlternationPattern {
            out->push((*r).copy())
            return
        }

        var *a = cast<AlternationPattern>(unwrap!(r->cols[0]))
        for var k: usize = 0; k < a->alternatives.size(); ++k {
            var nr = (*r).copy()
            nr.cols[0] = a->alternatives[k]
            self._expand_into(&nr, out)
        }
    }

    /// Rows of `rows` whose head survives `c`, with the head replaced by
    /// its `c.arity` sub-columns.
    fn specialize(self, const rows: [PatRow], const c: Ctor) -> [PatRow] {
        var out: [PatRow]
        for var i: usize = 0; i < rows.size(); ++i {
            var *r  = &(rows)[i]
            var *h? = r->cols[0]
            var hc  = self.ctor_of(h)
            if !self.covers(hc, c) {
                continue
            }

            var nr = PatRow{}
            nr.arm     = r->arm
            nr.alt     = r->alt
            nr.guarded = r->guarded
            nr.cols    = self.sub_columns(h, c.arity)
            for var k: usize = 1; k < r->cols.size(); ++k {
                nr.cols.push(r->cols[k])
            }

            out.push(nr)
        }

        return out
    }

    /// Rows whose head is a wildcard, head dropped.
    fn default_rows(self, const rows: [PatRow]) -> [PatRow] {
        var out: [PatRow]
        for var i: usize = 0; i < rows.size(); ++i {
            var *r = &(rows)[i]
            if !self.is_wild(r->cols[0]) {
                continue
            }

            var nr = PatRow{}
            nr.arm     = r->arm
            nr.alt     = r->alt
            nr.guarded = r->guarded
            for var k: usize = 1; k < r->cols.size(); ++k {
                nr.cols.push(r->cols[k])
            }

            out.push(nr)
        }

        return out
    }

    /// The domain of column 0: read off the first head that carries a type.
    fn head_domain(self, const rows: [PatRow]) -> Domain {
        for var i: usize = 0; i < rows.size(); ++i {
            var *h? = (rows)[i].cols[0]
            if self.is_wild(h) {
                continue
            }

            if unwrap!(h)->type_ != &null {
                return self.domain_of(unwrap!(h)->type_)
            }
        }

        return Domain{}
    }

    /// # integer segments

    /// The constructor of every row's column 0, `Wild` for a wildcard.
    pub fn head_ctors(self, const rows: [PatRow]) -> [Ctor] {
        var out: [Ctor]
        for var i: usize = 0; i < rows.size(); ++i {
            out.push(self.ctor_of((rows)[i].cols[0]))
        }

        return out
    }

    /// Cut [lo, hi] at every boundary of the Int heads of `heads` (one
    /// column's), so each segment is either inside or outside each head's
    /// range.
    pub fn int_segments(self, const heads: [Ctor], lo: u64, hi: u64) -> [Ctor] {
        var cuts: [u64] // segment starts, beyond `lo`
        for var i: usize = 0; i < heads.size(); ++i {
            var *c = &(heads)[i]
            if c->kind != CtorKind::Int {
                continue
            }

            if c->lo > lo && c->lo <= hi {
                cuts.push(c->lo)
            }

            if c->hi >= lo && c->hi < hi {
                cuts.push(c->hi + (1 as u64))
            }
        }

        sort_unique_keys(&cuts)
        var out:  [Ctor]
        var start        = lo
        for var i: usize = 0; i <= cuts.size(); ++i {
            var end = if (i < cuts.size()) => (cuts[i] - (1 as u64)) else => hi
            var c   = Ctor{}
            c.kind = CtorKind::Int
            c.lo   = start
            c.hi   = end
            out.push(c)
            if i < cuts.size() {
                start = cuts[i]
            }
        }

        return out
    }

    /// The first of `segs` (int_segments' cut, ascending) that starts at
    /// `lo` or above, or their count. A head of the cut covers the run from
    /// there to the last segment ending at or under its `hi`.
    pub fn first_segment(self, const segs: [Ctor], lo: u64) -> usize {
        var a: usize = 0
        var b        = segs.size()
        while a < b {
            var mid = a + (b - a) / 2
            if (segs)[mid].lo < lo {
                a = mid + 1
            } else {
                b = mid
            }
        }

        return a
    }

    /// Per segment of `segs`, the rows whose Int head contains it, ascending.
    /// Each head is placed on its own run, never asked of every segment: a
    /// match of n ranges has 2n + 1 of them.
    pub fn rows_by_segment(self, const heads: [Ctor], const segs: [Ctor]) -> [[u32]] {
        var out: [[u32]]
        for var k: usize = 0; k < segs.size(); ++k {
            out.push([])
        }

        for var i: usize = 0; i < heads.size(); ++i {
            var *h = &(heads)[i]
            if h->kind != CtorKind::Int {
                continue
            }

            var k = self.first_segment(segs, h->lo)
            while k < segs.size() && (segs)[k].hi <= h->hi {
                out[k].push(i as u32)
                k += 1
            }
        }

        return out
    }

    /// # rendering

    /// A witness for constructor `c` of domain `d` with sub-witnesses `subs`.
    pub fn render(self, d: Domain, const c: Ctor, subs: *[string]) -> string {
        match c.kind {
            case CtorKind::Wild {
                return "_"
            } case CtorKind::Bool {
                return if (c.lo == (1 as u64)) => ("true") else => "false"
            } case CtorKind::Int {
                return self.range_str(d, c.lo, c.hi)
            } case CtorKind::Opaque {
                return "_"
            } case CtorKind::Variant {
                var name = "_"
                var *vv? = adt_variant_at(d.en, c.index as usize)
                if vv != &null {
                    name = "." + self.tu.decl_name(vv)
                }

                // An element of a pack-expanded variant reads as the pattern
                // that picks it: its pack field's binder, typed.
                var k = adt_expansion_at(unwrap!(d.en), c.index as usize)
                if k >= 0 && self._all_wild(*subs) {
                    var ve = VariadicEnum(self.sc)
                    for var j: usize = 0; j < unwrap!(vv)->payload.size(); ++j {
                        if !ve.is_pack_field(unwrap!(vv)->payload[j]) {
                            continue
                        }

                        var *et? = ve.field_at(
                            d.ty,
                            unwrap!(vv)->payload[j],
                            k as usize,
                        )

                        var tn = if (et == &null) => ("?") else => self.tu.str(et)
                        return name + "(var " + self.tu.decl_name(
                            unwrap!(vv)->payload[j],
                        ) + ": " + tn + ")"
                    }
                }

                if self._all_wild(*subs) {
                    return name
                }

                return name + "(" + self._join(*subs) + ")"
            } case CtorKind::Record {
                // A tuple's witness reads as a tuple is written: `(false, _)`.
                if d.rec != &null && self.tu.is_tuple_decl(d.rec) {
                    return "(" + self._join(*subs) + ")"
                }

                var name = "_"
                if d.rec != &null {
                    name = self.tu.decl_name(d.rec)
                }

                if self._all_wild(*subs) {
                    return name
                }

                return name + "(" + self._join(*subs) + ")"
            }
        }
    }

    priv fn _all_wild(self, const subs: [string]) -> bool {
        for var i: usize = 0; i < subs.size(); ++i {
            if (subs)[i] != "_" {
                return false
            }
        }

        return true
    }

    priv fn _join(self, const subs: [string]) -> string {
        var s = ""
        for var i: usize = 0; i < subs.size(); ++i {
            if i > 0 {
                s = s + ", "
            }

            s = s + (subs)[i]
        }

        return s
    }
}
