/// --- The Kairo Project ---------------------- Sema/Lower/LowerSynth.k --- ///
///
/// What every lowering mints: identifier tokens interned into THIS
/// file's table, integer literals with a fresh Immediate::IntData
/// slot, byte literals over decoded text with a fresh StringData
/// slot, fresh `__kairo_` locals and the names that read them,
/// member and free-function calls, statement expressions, and
/// the purity test SequenceLowering orders arguments by.
///
///   One copy. Three passes each carried their own `_ident_token`, and the
///   `Token` invariant (16 bytes, an imm index into the owning file's table,
///   Compiler/Spec/Pipeline.md hard invariant #2) is the kind of rule that drifts when it
///   is written in three places.
///
///   Held by value on each pass, so counters are per pass; passes use
///   different name hints (`arg`, `tmp`, `lhs`, `sum`, `fmt`) and never
///   collide.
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
ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::AttrFacts::AttrFacts
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    decl_pattern,
    decl_stored_fields,
    fields_by_name,
    is_class_object,
    peel_ref,
}
import AST::ExprFacts::{
    callee_decl,
    field_category,
    field_choice,
    runtime_array_of,
    strip_parens,
}
import AST::Kind::ExprKind::{
    ExprKind,
    to_string,
}
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    LangAttrs,
    LowerTargets,
    PreambleHelper,
    PureAccessors,
    WellKnownType,
    to_string,
}
import AST::Mixin::Annotation::AnnotationKind
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    QUAL_CONST,
    RecordType,
    canon_has_atomic,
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
    AdtRole,
    EnumDecl,
    EnumVariantDecl,
    FieldDecl,
    FieldFold,
    FunctionDecl,
    LocalDtor,
    StorageClass,
    StructDecl,
    VariableDecl,
    adt_role_only_reads,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    CastMode,
    CrashCause,
    FinalizeKind,
    IfExpr,
    ImplicitBoundaryCastExpr,
    InitField,
    ListLiteralExpr,
    ListStorage,
    NamedInitializerExpr,
    OffsetOfExpr,
    ParenExpr,
    REMAKE_DEAD,
    SizeOfExpr,
    StmtExpr,
    SubscriptExpr,
    TupleLiteralExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
    UnsafeExpr,
    VariantInitExpr,
    raw_ordered,
    variant_decl_of,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    ConditionalStmt,
    DeclStmt,
    ExpressionStmt,
    WhileLoopStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    PointerType,
    TypeOfType,
}
import AST::OperatorFacts::OperatorFacts
import AST::Visitor::ASTWriter::ListBuilder
import AST::ZeroSized::{
    ZstFieldForm,
    ZstVerdict,
    zst_field_form,
    zst_verdict,
}
import Codegen::CodegenICE::codegen_ice
import Codegen::Spell::Spell::Speller
import Lexer::ImmBig::ImmBigInt
import Lexer::Immediate::{
    ImmFloat,
    Immediate,
    string_chain_bytes,
}
import Location::SourceRange::SourceRange
import Native::UTF8Decode::decode_utf8_lut
import Sema::Check::ClassLifecycle::{
    cannot_copy,
    instance_decides,
}
import Sema::Check::ParamEscape::called_fn
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::TypeUtil::TypeUtil
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::Token::Token
import Token::TokenKind::TokenKind
import num::f256_t::F256
import num::f512_t::F512

/// What LowerSynth::_field_order tells of an initializer's written fields
/// against the order their record declares them in.
const FIELDS_UNKNOWN: u8 = 0

const FIELDS_DECLARED: u8 = 1

const FIELDS_REORDERED: u8 = 2

pub class LowerSynth {
    pub var  sc:       *SemaContext = unset_ptr<SemaContext>()
    priv var _counter: u32          = 0
    /// Whether _pure takes a `->` that calls a class's `op ->` as an effect
    /// (pure_each_time)
    priv var _arrows: bool = false

    fn LowerSynth(self) { }

    pub fn LowerSynth(self, sc: *SemaContext) {
        self.sc = sc
    }

    @move fn LowerSynth(self, other: Self) = default

    /// An identifier token for a name this pass invented.
    pub fn ident(self, range: SourceRange, const spelling: string) -> Token {
        var t = Token()
        t.kind  = TokenKind::LitIdentifier
        t.range = range
        t.imm   = self.sc->imm_table()->intern_ident_copy(spelling)
        return t
    }

    /// `ident` for a name minted beside `d`, at a `range` in `d`'s file. A
    /// token's spelling is read through ITS file's table: minted from
    /// another TU of an import cycle, the name must be interned there, or it
    /// spells nothing in C++.
    pub fn ident_for(self, d: *Decl, range: SourceRange, const spelling: string) -> Token {
        var t      = self.ident(range, spelling)
        var *cctx? = NameLookup::ctx_of(d)
        if cctx != &null && cctx != self.sc->ctx && cctx->get_imm_table() != &null {
            t.imm = unwrap!(cctx->get_imm_table())->intern_ident_copy(spelling)
        }

        return t
    }

    /// `@overlap` on `f` when the layout overlaps it (zst_field_form not
    /// Plain) and nobody wrote it: the one fact the record printer reads.
    /// No range, since nobody spelled it: AttributeCheck never reads it.
    pub fn overlap_stamp(self, f: *FieldDecl) {
        var ov = LangAttrs::overlap()
        if zst_field_form(f) == ZstFieldForm::Plain || AttrFacts::find(f, ov) != &null {
            return
        }

        f->add_annotation(
            AnnotationKind::Attribute,
            self.sc->imm_table()->intern_ident_copy(ov),
            SourceRange::invalid(),
        )
    }

    /// `__kairo_<hint>K`, unique within this pass.
    fn fresh(self, range: SourceRange, const hint: string) -> Token {
        var t = self.ident(
            range,
            LowerTargets::reserved_prefix() + hint + f"{self._counter}",
        )

        self._counter += 1
        return t
    }

    /// `n`, a `sizeof t`, answered where `t` is zero-sized: 0 where it is in
    /// every instance, else `n` stamped per instance where only an instance
    /// knows (SizeOfExpr::instance_sized). ZstLowering and a lowering that
    /// builds the query after it both ask.
    pub fn zst_sized(self, n: *SizeOfExpr) -> *Expr {
        var v = zst_verdict(n->type_arg)
        if v == ZstVerdict::Yes {
            return self.int_literal(n->range, 0, BuiltinKind::USize)
        }

        n->instance_sized = v == ZstVerdict::PerInstance
        return n
    }

    /// A punctuator token with no source bytes behind it (the `=` of a minted
    /// assignment). TokenSink creates it from the kind alone.
    pub fn punct(self, range: SourceRange, kind: TokenKind) -> Token {
        var t = Token()
        t.kind  = kind
        t.range = range
        return t
    }

    /// An integer literal typed `kind`, its IntData slot minted and written
    /// straight in: no source text, so EmitIR spells it from the value.
    pub fn int_literal(self, range: SourceRange, value: u64, kind: BuiltinKind) -> *Expr {
        return self._int_lit(
            range,
            value,
            self.sc->builtin(kind),
            FlagSet<Immediate::IntFlags, u8>(),
        )
    }

    /// An integer literal typed `ty`, an integer or enum type, holding the
    /// 64 bits `value`: the suffixed form, so EmitIR spells it cast to `ty`
    /// (`static_cast<T>(v)`) and a negative value's two's complement lands
    /// on the value itself.
    pub fn typed_int_literal(self, range: SourceRange, value: u64, ty: *Type) -> *Expr {
        return self._int_lit(
            range,
            value,
            ty,
            FlagSet<Immediate::IntFlags, u8>().plus(
                Immediate::IntFlags::HasSuffix,
            ),
        )
    }

    priv fn _int_lit(self,
                     range: SourceRange,
                     value: u64,
                     ty:    *Type?,
                     flags: FlagSet<Immediate::IntFlags, u8>) -> *Expr {
        var        *tbl = self.sc->imm_table()
        var        idx  = tbl->create<Immediate::IntData>()
        var unsafe *d   = tbl->get<Immediate::IntData>(idx)
        d->value_lo = value
        d->value_hi = 0
        d->bits     = 0
        d->base     = 10
        d->assign_flags(flags)

        var t = Token()
        t.kind  = TokenKind::LitInt
        t.range = range
        t.imm   = idx

        var *lit = IntegerLiteralExpr::create(self.sc->ctx, range, t)
        lit->type_          = ty
        lit->value_category = Expr::ValueCategory::RValue
        return lit
    }

    /// A float literal typed `ty` (f32 or f64) holding `value`, exact at
    /// that type. No source text: the body stays invalid and IsHex marks it
    /// minted, so EmitIR spells value_ieee as a hex float, which is exact.
    pub fn float_literal(self, range: SourceRange, value: f64, ty: *Type) -> *Expr {
        var        *tbl = self.sc->imm_table()
        var        idx  = tbl->create<Immediate::FloatData>()
        var unsafe *d   = tbl->get<Immediate::FloatData>(idx)
        d->value_ieee = value as ImmFloat
        d->bits       = 0
        d->base       = 16
        d->assign_flags(
            FlagSet<Immediate::FloatFlags, u8>().plus(
                Immediate::FloatFlags::IsHex,
            ),
        )

        var t = Token()
        t.kind  = TokenKind::LitFloat
        t.range = range
        t.imm   = idx

        var *lit = FloatingLiteralExpr::create(self.sc->ctx, range, t)
        lit->type_          = ty
        lit->value_category = Expr::ValueCategory::RValue
        return lit
    }

    /// The literal `n` typed at the float `k`: at f256 / f512 its encoding
    /// is minted on it (wide_bits), anything else clears that. `text` is its
    /// number text (FloatData::number_text, or IntData::float_text for an
    /// integer), rounded once by the library's own literal parser
    /// (F256::lit_, F512::lit_), so the constant is bit for bit what a
    /// parse of the digits at run time gives. The encoding is a u256 / u512
    /// literal with its magnitude in `big`, as the lexer holds a literal
    /// that long, so EmitIR spells it as any wide integer literal.
    pub fn wide_float_bits(self, n: *Expr, const text: string, k: BuiltinKind) {
        var w: *IntegerLiteralExpr? = null
        if k == BuiltinKind::F256 || k == BuiltinKind::F512 {
            var wide      = k == BuiltinKind::F512
            var v:   u512 = 0
            unsafe {
                var *p = text.data() as unsafe *const __builtin_c_char as *const __builtin_c_char
                v = if (wide) => (F512::lit_(p, text.size()).to_bits())
                    else => (F256::lit_(p, text.size()).to_bits() as u512)
            }

            var uk          = if (wide) => (BuiltinKind::U512) else => BuiltinKind::U256
            var bits: usize = if (wide) => (512 as usize) else => (256 as usize)
            var *big        = @create ImmBigInt(bits)
            for var i: usize = 0; i < bits / 64; ++i {
                big->limbs[i] = (v >> ((i * 64) as u512)) as u64
            }

            var fl = FlagSet<Immediate::IntFlags, u8>(
                Immediate::IntFlags::HasSuffix,
            )

            fl.set(Immediate::IntFlags::IsBig)
            fl.set(Immediate::IntFlags::Unsigned)
            var t = self.sc->imm_table()->int_token(
                n->range,
                big->limbs[0],
                big->limbs[1],
                bits as u16,
                fl,
                big,
            )

            var *lit = IntegerLiteralExpr::create(self.sc->ctx, n->range, t)
            lit->pinned_kind    = uk as u8
            lit->type_          = self.sc->builtin(uk)
            lit->value_category = Expr::ValueCategory::RValue
            w                   = lit
        }

        if isa<FloatingLiteralExpr>(n) {
            cast<FloatingLiteralExpr>(n)->wide_bits = w
        } else if isa<IntegerLiteralExpr>(n) {
            cast<IntegerLiteralExpr>(n)->wide_bits = w
        }
    }

    /// `true` / `false`, typed bool.
    pub fn bool_literal(self, range: SourceRange, value: bool) -> *Expr {
        var *b = BooleanLiteralExpr::create(self.sc->ctx, range, value)
        b->type_          = self.sc->builtin(BuiltinKind::Bool)
        b->value_category = Expr::ValueCategory::RValue
        return b
    }

    /// A string literal over BYTES this pass minted (a decoded body), typed
    /// `ty` (a pointer type; EmitIR spells it as a C++ literal from the
    /// bytes). The token carries a fresh StringData slot whose owned text is
    /// the bytes.
    fn bytes_literal(self, range: SourceRange, bytes: *[u8], ty: *Type?) -> *Expr {
        var *tbl = self.sc->imm_table()
        var idx = tbl->intern_bytes_copy(self._bytes_ptr(*bytes), bytes->size())

        var t = Token()
        t.kind  = TokenKind::LitString
        t.range = range
        t.imm   = idx

        var *lit = StringLiteralExpr::create(
            self.sc->ctx,
            range,
            t,
            FlagSet<StringLiteralExpr::StringKind, u8>(),
        )

        lit->imm            = tbl->get<Immediate::StringData>(idx)
        lit->type_          = ty
        lit->value_category = Expr::ValueCategory::RValue
        return lit
    }

    /// `var __kairo_<hint>K: <ty> = <init>`. The caller wraps it in a DeclStmt
    /// and places it; the decl is the identity every use_of() binds to. A
    /// local of an atomic place's type holds the value read from it.
    fn local(self,
             range:      SourceRange,
             const hint: string,
             ty:         *Type?,
             init:       *Expr?) -> *VariableDecl {
        var *vd = VariableDecl::create(
            self.sc->ctx,
            range,
            self.fresh(range, hint),
            StorageClass::Var,
        )

        vd->type_ = if (canon_has_atomic(ty)) => (canon_unqual(ty)) else => ty
        self.init_local(vd, init)
        return vd
    }

    /// Sets `vd`'s initializer, where it is minted or later (a local X minted
    /// before the value it takes was lowered).
    fn init_local(self, vd: *VariableDecl, init: *Expr?) {
        vd->init = init
        // such a value has another type at each instance
        if field_choice(init) != &null {
            vd->auto_copy = true
        }

        // Built in the order written, the value has no prvalue to hand on:
        // it is built in the local's union storage (EmitIR::_union_local_decl).
        if raw_ordered(init) {
            vd->dtor_mode = LocalDtor::Cleanup
        }
    }

    /// local(), placed: its DeclStmt pushed on `stmts`. The bind-once step
    /// of an expansion that reads an operand more than once.
    fn bind(self,
            range:      SourceRange,
            const hint: string,
            ty:         *Type?,
            init:       *Expr?,
            stmts:      *ListBuilder<*Stmt>) -> *VariableDecl {
        var *vd = self.local(range, hint, ty, init)
        stmts->push(DeclStmt::create(self.sc->ctx, range, vd))

        return vd
    }

    /// A read of a local this pass minted. One node per use: a node has one
    /// parent, and two parents sharing one is a rewrite waiting to happen.
    fn use_of(self, vd: *VariableDecl, range: SourceRange, cat: Expr::ValueCategory) -> *Expr {
        var *use = NamedIdentExpr::create(self.sc->ctx, range, vd->name)
        use->resolved_decl  = vd
        use->type_          = vd->type_
        use->value_category = cat
        return use
    }

    /// An explicit cast to the canonical `to`. Default renders `static_cast`,
    /// Unsafe `reinterpret_cast`. Not `cast`: a member by that name hides
    /// Casting.k's `cast::<T>` for every method of this class.
    pub fn cast_to(self, range: SourceRange, operand: *Expr, to: *Type?, mode: CastMode) -> *Expr {
        var *c = TypeCastExpr::create(
            self.sc->ctx,
            range,
            operand,
            to,
            mode == CastMode::Unsafe,
            mode,
        )

        c->type_          = to
        c->value_category = Expr::ValueCategory::RValue
        return c
    }

    fn is_class_value(self, c: *Type?) -> bool {
        return is_class_object(c)
    }

    /// The instance decides whether a value of canonical type `c` is a class
    /// object, and which: `T`, `Box<T>`, `T?`, `T::Item`.
    pub fn instance_object(self, c: *Type?) -> bool {
        return c != &null
            && (c->is_dependent() || c->is_instantiation_dependent())
            && (c->kind == TypeKind::GenericParamType
                || c->kind == TypeKind::RecordType
                || c->kind == TypeKind::NullableType
                || c->kind == TypeKind::AssocType)
    }

    /// `v` is the same value wherever it is evaluated, or a place a memberwise
    /// constructor reads where it builds the field.
    static fn orderless(v: *Expr) -> bool {
        return LowerSynth::constant_value(v) || v->is_lvalue() && LowerSynth::pure(v)
    }

    /// Building `f` from its default can run code.
    fn default_runs(self, f: *FieldDecl?) -> bool {
        if f == &null || f->is_static() || f->is_eval() {
            return false
        }

        if f->init_fold == FieldFold::Thunk || f->init_fold == FieldFold::Elems {
            return true
        }

        var *c? = canon_unqual(f->type_)
        if c != &null {
            c = canon_unqual(c->canonical)
        }

        while isa_and_present<FixedArrayType>(c) {
            c = canon_unqual(cast<FixedArrayType>(unwrap!(c))->element)
        }

        return self.is_class_value(c)
    }

    /// The first stored field of `d` the braces leave out whose default can run
    /// code ahead of a value of `fields` that has an order, stored after it;
    /// null for none. `at` has the position in `d` of each of `fields` from
    /// `start` on. Before FieldInitLowering any default but a constant can.
    fn default_ahead(self,
                     d:        *Decl,
                     fields:   FrozenList<InitField>,
                     const at: [usize],
                     start:    usize) -> *FieldDecl? {
        var fs = decl_stored_fields(d)
        for var j: usize = 0; j < fs.size(); ++j {
            var given = false
            var ahead = false
            for var i: usize = 0; i < fields.size(); ++i {
                var *v? = fields.get(i)->value
                given = given || at[start + i] == j
                ahead = ahead || at[start + i] > j && v != &null && !LowerSynth::orderless(unwrap!(v))
            }

            var *e? = fs[j]->init
            if !given
                && ahead
                && (self.default_runs(fs[j]) || e != &null && !LowerSynth::constant_value(e)) {
                return fs[j]
            }
        }

        return &null
    }

    /// A value of canonical type `c` is a C++ scalar: a builtin with no lang
    /// item (one that is no class, such as `string`) or a pointer.
    fn is_scalar(self, c: *Type?) -> bool {
        var *b? = dyn_cast_if_present<BuiltinType>(c)
        return b != &null && b->lang_decl == &null || isa_and_present<PointerType>(c)
    }

    /// `e` as an rvalue of `t`: `static_cast<T &&>(e)`, the move out of a
    /// place nothing reads again.
    fn rref(self, at: SourceRange, e: *Expr, t: *Type?) -> *Expr {
        return self.cast_to(
            at,
            e,
            self.sc->types->cxx_rref(t),
            CastMode::Default,
        )
    }

    /// `::h<targ>(args)`, typed `ty`: a call of preamble helper `h`, bound
    /// to no declaration (CallExpr::helper_call). At most one argument may
    /// have an effect: C++ orders none of them.
    pub fn preamble_call(self,
                         at:         SourceRange,
                         h:          PreambleHelper,
                         const args: [*Expr],
                         targ:       *Type?,
                         ty:         *Type?,
                         cat:        Expr::ValueCategory) -> *Expr {
        var *callee = NamedIdentExpr::create(
            self.sc->ctx,
            at,
            self.ident(at, LowerTargets::preamble_helper(h)),
        )

        var *call = CallExpr::create(self.sc->ctx, at, callee)
        var list  = ListBuilder<*Expr>(self.sc->ctx)
        for var i: usize = 0; i < args.size(); ++i {
            list.push(args[i])
        }

        list.freeze_into(&call->args)
        call->helper_call    = h
        call->helper_arg     = targ
        call->type_          = ty
        call->value_category = cat
        return call
    }

    /// `l <k> r`, typed bool: a comparison or a logical operator.
    fn bool_binary(self, at: SourceRange, l: *Expr, r: *Expr?, k: TokenKind) -> *Expr {
        var *b = BinaryOperatorExpr::create(
            self.sc->ctx,
            at,
            l,
            unwrap!(r),
            self.punct(at, k),
        )

        b->type_          = self.sc->builtin(BuiltinKind::Bool)
        b->value_category = Expr::ValueCategory::RValue
        return b
    }

    /// `t`, or what the C++ reference `t` names, is the type of an atomic
    /// place.
    pub static fn atomic_type(t: *Type?) -> bool {
        return canon_has_atomic(peel_ref(t))
    }

    /// `e` is typed as an atomic place.
    pub static fn atomic_place(e: *Expr?) -> bool {
        return e != &null && LowerSynth::atomic_type(e->type_)
    }

    /// One of the first `n` steps of `c` yields an atomic place, which a longer
    /// path reads.
    pub static fn atomic_step(c: *ChainExpr, n: usize) -> bool {
        for var i: usize = 0; i < n; ++i {
            if LowerSynth::atomic_type(c->steps.get(i)->resolved_type) {
                return true
            }
        }

        return false
    }

    /// The statement whose value is that of `n`, null when `n` holds none.
    pub static fn tail_stmt(n: *StmtExpr) -> *Stmt? {
        if is_null_addr(n->body) || n->body->body.size() == 0 {
            return &null
        }

        return n->body->body[n->body->body.size() - 1]
    }

    /// The value of the atomic place `e`: one sequentially consistent load.
    /// AtomicLowering reads every place through it; a later lowering that
    /// makes a new read of one calls it too.
    pub fn atomic_load(self, e: *Expr) -> *Expr {
        var stmts = ListBuilder<*Stmt>(self.sc->ctx)
        var held  = self._hold_temporary(e, &stmts)
        var *t?   = canon_unqual(peel_ref(e->type_))
        var *load = self.preamble_call(
            e->range,
            PreambleHelper::AtomicLoad,
            [self.addr_of(e)],
            &null,
            t,
            Expr::ValueCategory::RValue,
        )

        if !held {
            return load
        }

        stmts.push(ExpressionStmt::create(self.sc->ctx, e->range, load))
        return self.stmt_expr(load, &stmts, t)
    }

    /// The sequentially consistent write of `v` to the atomic place `e`; its
    /// value is `v`.
    pub fn atomic_store(self, at: SourceRange, e: *Expr, v: *Expr) -> *Expr {
        return self.preamble_call(
            at,
            PreambleHelper::AtomicStore,
            [self.addr_of(e), v],
            &null,
            canon_unqual(peel_ref(e->type_)),
            Expr::ValueCategory::RValue,
        )
    }

    /// The path `e` reaches into a temporary, which has no address to take:
    /// the temporary becomes a local on `stmts`. False when `e` is no such
    /// path.
    priv fn _hold_temporary(self, e: *Expr, stmts: *ListBuilder<*Stmt>) -> bool {
        if e->value_category == Expr::ValueCategory::LValue {
            return false
        }

        var *from? = &null as *Expr?
        if isa<ChainExpr>(e) {
            from = cast<ChainExpr>(e)->base
        } else if isa<SubscriptExpr>(e) {
            from = cast<SubscriptExpr>(e)->base
        } else if isa<ParenExpr>(e) {
            from = cast<ParenExpr>(e)->inner
        }

        if from == &null || from->value_category == Expr::ValueCategory::LValue {
            return false
        }

        e->value_category = Expr::ValueCategory::LValue
        if self._hold_temporary(unwrap!(from), stmts) {
            return true
        }

        var *t? = canon_unqual(peel_ref(from->type_))
        var *vd = self.bind(
            from->range,
            "held",
            if (from->value_category == Expr::ValueCategory::XValue) => (self.sc->types->cxx_rref(
                t,
            ))
            else => t,
            from,
            stmts,
        )

        var *use = self.use_of(vd, from->range, Expr::ValueCategory::LValue)
        if isa<ChainExpr>(e) {
            cast<ChainExpr>(e)->base = use
        } else if isa<SubscriptExpr>(e) {
            cast<SubscriptExpr>(e)->base = use
        } else {
            cast<ParenExpr>(e)->inner = use
        }

        return true
    }

    /// `!e`, typed bool.
    fn logical_not(self, at: SourceRange, e: *Expr) -> *Expr {
        var *u = UnaryOperatorExpr::create(
            self.sc->ctx,
            at,
            e,
            self.punct(at, TokenKind::OpExclaim),
            UnaryOperatorExpr::Fix::Prefix,
        )

        u->type_          = self.sc->builtin(BuiltinKind::Bool)
        u->value_category = Expr::ValueCategory::RValue
        return u
    }

    /// `++e`, for a loop index that steps only while it is short of its bound.
    fn pre_inc(self, e: *Expr) -> *Expr {
        var *u = UnaryOperatorExpr::create(
            self.sc->ctx,
            e->range,
            e,
            self.punct(e->range, TokenKind::OpPlusPlus),
            UnaryOperatorExpr::Fix::Prefix,
        )

        u->type_          = e->type_
        u->value_category = Expr::ValueCategory::LValue
        // Every loop here steps only while the index is short of its bound
        // (`i < hi`, `i != last`, `k < n`), so an integer index never
        // overflows: C++'s own `++`, which keeps clang's induction-variable
        // reasoning (EmitIR's wrap forms would lose it).
        var *b? = dyn_cast_if_present<BuiltinType>(canon_unqual(e->type_))
        u->no_wrap = b != &null && b->info()->is_integer()
        return u
    }

    /// `*e`, an lvalue of `t`.
    fn deref(self, at: SourceRange, e: *Expr, t: *Type?) -> *Expr {
        var *u = UnaryOperatorExpr::create(
            self.sc->ctx,
            at,
            e,
            self.punct(at, TokenKind::OpStar),
            UnaryOperatorExpr::Fix::Prefix,
        )

        u->type_          = t
        u->value_category = Expr::ValueCategory::LValue
        return u
    }

    /// `{ stmts }`, over a Kairo vector.
    fn block(self, at: SourceRange, const stmts: [*Stmt]) -> *CompoundStmt {
        var *blk = CompoundStmt::create(self.sc->ctx, at)
        var lb   = ListBuilder<*Stmt>(self.sc->ctx)
        for var i: usize = 0; i < stmts.size(); ++i {
            lb.push(stmts[i])
        }

        lb.freeze_into(&blk->body)
        return blk
    }

    /// `var i: usize = 0`, the counter of a count_loop.
    fn counter(self, at: SourceRange) -> *VariableDecl {
        var *usz? = self.sc->builtin(BuiltinKind::USize)
        return self.local(
            at,
            "rep",
            usz,
            self.cast_to(
                at,
                self.int_literal(at, 0, BuiltinKind::USize),
                usz,
                CastMode::Default,
            ),
        )
    }

    /// `{ var i = 0; while i < count { once; ++i } }`, `i` from counter()
    /// and `count` a usize with no effect.
    fn count_loop(self, at: SourceRange, i: *VariableDecl, count: *Expr, once: *Stmt) -> *Stmt {
        var body: [*Stmt]
        body.push(once)
        body.push(
            ExpressionStmt::create(
                self.sc->ctx,
                at,
                self.pre_inc(self.use_of(i, at, Expr::ValueCategory::LValue)),
            ),
        )

        var *w = WhileLoopStmt::create(
            self.sc->ctx,
            at,
            self.bool_binary(
                at,
                self.use_of(i, at, Expr::ValueCategory::LValue),
                count,
                TokenKind::OpLess,
            ),
            self.block(at, body),
        )

        w->bounded = true
        var outer: [*Stmt]
        outer.push(DeclStmt::create(self.sc->ctx, at, i))
        outer.push(w)
        return self.block(at, outer)
    }

    /// What a call of `f` yields, read from the decl: `!` for a function
    /// that does not return, `void` for one that declares no result.
    fn result_type(self, f: *FunctionDecl) -> *Type? {
        if f->is_noreturn {
            return self.sc->builtin(BuiltinKind::Never)
        }

        if f->return_type == &null {
            return self.sc->builtin(BuiltinKind::Void)
        }

        return unwrap!(f->return_type)->canonical
    }

    /// A slice literal bound to a local lives to the end of the local's
    /// block, as one bound to a `var` does (LiteralTyping::mark_list_storage):
    /// its backing array, and that of every slice literal nested in it, is
    /// marked Extended.
    fn mark_extended(self, e_in: *Expr?) {
        var tu  = TypeUtil(self.sc)
        var *e? = tu.strip_parens(e_in)
        if e == &null || !isa<ListLiteralExpr>(e) {
            return
        }

        var *l = cast<ListLiteralExpr>(e)
        if l->type_ == &null || !tu.is_slice(l->type_) {
            return
        }

        l->storage = ListStorage::Extended
        for var i: usize = 0; i < l->elements.size(); ++i {
            self.mark_extended(l->elements[i])
        }
    }

    /// SequenceLowering puts the fields of the initializer `n` in the order
    /// written: it has a type for `n` and for every field value to declare
    /// a local with. A dependent `n` (`BG<T> { .. }` in a generic body) is
    /// ordered too, against the primary's declaration order and every
    /// specialization's (_spec_reorders). `untyped_ok`: a value with no
    /// type (a call a duck-typed body resolves per instance) is no bar,
    /// since the pass leaves such a value where it stands and orders the
    /// rest around it.
    static fn orders_fields(n:          *Expr,
                            fields:     FrozenList<InitField>,
                            untyped_ok: bool = false) -> bool {
        if n->is_poisoned() || n->type_ == &null {
            return false
        }

        if untyped_ok {
            return true
        }

        for var i: usize = 0; i < fields.size(); ++i {
            var *v? = fields.get(i)->value
            if v != &null && v->type_ == &null {
                return false
            }
        }

        return true
    }

    /// `fields`, the fields of the initializer `n`, are written in an order
    /// other than the one C++ runs them in: the order its variant declares
    /// them in, or its record stores them in (declared_positions). False
    /// when that cannot be told (_field_order).
    fn out_of_order(self, n: *Expr, fields: FrozenList<InitField>) -> bool {
        return self._field_order(n, fields) == FIELDS_REORDERED
    }

    /// The fields of the initializer `n` run in the order written: they
    /// are written in the order declared, or in another one that
    /// SequenceLowering puts them in (orders_fields). MoveCheck asks
    /// before the lowerings run whether its walk, which is in written
    /// order, is the order the fields run in. An order that cannot be told
    /// is never taken for the written one.
    fn runs_as_written(self, n: *Expr, fields: FrozenList<InitField>) -> bool {
        var o = self._field_order(n, fields)
        return o == FIELDS_DECLARED || o == FIELDS_REORDERED && LowerSynth::orders_fields(n, fields)
    }

    /// Unknown with no record type or with a field that names no declared
    /// field. A variant's payload fields are matched as VariantInitLowering
    /// matches them (InitField::field_decl); a record's by name against
    /// the fields its values have (Speller::checked_layout), as EmitIR writes
    /// them.
    priv fn _field_order(self, n: *Expr, fields: FrozenList<InitField>) -> u8 {
        var at: [usize]
        if !self.declared_positions(n, fields, &at) {
            return FIELDS_UNKNOWN
        }

        if !LowerSynth::_rises(at) || self._spec_reorders(n, fields) {
            return FIELDS_REORDERED
        }

        return FIELDS_DECLARED
    }

    /// Written order is declaration order when the positions rise.
    priv static fn _rises(const at: [usize]) -> bool {
        var every: [u8]
        return LowerSynth::_rises_in(at, 0, at.size(), every)
    }

    /// _rises over `at[from .. from + count]`, one declaration's span of
    /// spec_positions; over the positions a nonempty `mask` marks only.
    priv static fn _rises_in(const at:   [usize],
                             from:       usize,
                             count:      usize,
                             const mask: [u8]) -> bool {
        var any       = false
        var hi: usize = 0
        for var i: usize = 0; i < count; ++i {
            if mask.size() > 0 && mask[i] == 0 {
                continue
            }

            if any && at[from + i] < hi {
                return false
            }

            any = true
            hi  = at[from + i]
        }

        return true
    }

    /// A dependent initializer (`F<T> { .. }` in a generic body) is one
    /// body for every instance, and each instance runs its fields in the
    /// order of the declaration that serves it: the primary, or a partial
    /// or explicit specialization (`struct <T> F<*T> { b, a, .. }`) that
    /// may declare them in another order. True when one of them declares
    /// `fields` out of the order written; binding them in that order
    /// is then right for every instance. A specialization lacking one
    /// of the fields cannot serve this initializer and is skipped. Every
    /// specialization is seen: a class specialization is declared in its
    /// primary's module (R042E).
    priv fn _spec_reorders(self, n: *Expr, fields: FrozenList<InitField>) -> bool {
        var all:   [usize]
        var from:  [*Decl]
        var every: [u8]
        self.spec_positions(n, fields, &all, &from)
        var w = fields.size()
        for var s: usize = 0; w > 0 && s + w <= all.size(); s += w {
            if !LowerSynth::_rises_in(all, s, w, every) {
                return true
            }
        }

        return false
    }

    /// `out` gets, per specialization that may serve an instance of the
    /// dependent initializer `n`, the position of each of `fields`, in
    /// written order, in the order that specialization stores its fields
    /// (declared_positions): one span of `fields.size()` after another,
    /// and `from` that span's specialization. A specialization
    /// lacking one of the fields cannot serve `n` and has no span; neither
    /// has an initializer of one declaration.
    fn spec_positions(self,
                      n:           *Expr,
                      fields:      FrozenList<InitField>,
                      @inout out:  [usize],
                      @inout from: [*Decl]) {
        var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(n->type_))
        if rt == &null || is_null_addr(self.sc->instances) {
            return
        }

        // the record type itself must vary per instance; `F<i32> { x: t }`
        // is dependent only through a value and has one declaration
        var *t = unwrap!(n->type_)
        if !t->is_dependent() && !t->is_instantiation_dependent() {
            return
        }

        // the first is the primary, which declared_positions answers for
        var specs = Speller::serving(t, self.sc->instances)
        for var i: usize = 1; i < specs.size(); ++i {
            var at: [usize]
            if self._positions_in(
                fields,
                decl_stored_fields(specs[i]),
                false,
                &at,
            ) {
                for var j: usize = 0; j < at.size(); ++j {
                    out.push(at[j])
                }

                from.push(specs[i])
            }
        }
    }

    /// The fields of the initializer `n` that `mask` marks (one entry per
    /// field, in written order) are declared in the order written by
    /// every declaration that may serve it: its record's, and for a
    /// dependent `n` each specialization's (spec_positions). C++ runs a
    /// braced initializer's fields in the order of the declaration that
    /// serves the instance, so the marked ones run as written in every
    /// instance. False when an order cannot be told.
    fn marked_run_as_written(self,
                             n:          *Expr,
                             fields:     FrozenList<InitField>,
                             const mask: [u8]) -> bool {
        var at: [usize]
        if !self.declared_positions(n, fields, &at)
            || !LowerSynth::_rises_in(at, 0, at.size(), mask) {
            return false
        }

        var all:  [usize]
        var from: [*Decl]
        self.spec_positions(n, fields, &all, &from)
        var w = fields.size()
        for var s: usize = 0; w > 0 && s + w <= all.size(); s += w {
            if !LowerSynth::_rises_in(all, s, w, mask) {
                return false
            }
        }

        return true
    }

    /// `at` gets each of `fields`' position in the order C++ runs the
    /// parts of what the initializer `n` builds, in written order: a
    /// variant's payload as declared (its constructor's parameters), a
    /// record's fields as stored (decl_stored_fields: a braced
    /// initializer runs them in the order the class declares them, which
    /// is declaration order unless the record was reordered; the order is
    /// on every record an initializer of this TU builds once
    /// EnumLayoutLowering has run). False when one cannot be told
    /// (_field_order's Unknown).
    fn declared_positions(self,
                          n:         *Expr,
                          fields:    FrozenList<InitField>,
                          @inout at: [usize]) -> bool {
        var *vd? = dyn_cast_if_present<EnumVariantDecl>(variant_decl_of(n))
        if vd != &null {
            return self._positions_in(fields, vd->payload, true, &at)
        }

        var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(n->type_))
        if rt == &null || rt->decl == &null {
            return false
        }

        return self._positions_in(
            fields,
            decl_stored_fields(
                Speller::checked_layout(unwrap!(rt), self.sc->instances),
            ),
            false,
            &at,
        )
    }

    /// `fields` against `declared`, the fields in the order they run; a
    /// written field is found by the declaration it was bound to
    /// (`by_decl`) or by its name.
    priv fn _positions_in(self,
                          fields:    FrozenList<InitField>,
                          declared:  FrozenList<*FieldDecl>,
                          by_decl:   bool,
                          @inout at: [usize]) -> bool {
        // Each declared field by its address, or by its name; the first wins.
        var decls                       = llvm::DenseMap<u64, u64>()
        var names: llvm::StringMap<u64>
        if !by_decl {
            fields_by_name(declared, self.sc->ctx, &names)
        }

        for var j: usize = 0; by_decl && j < declared.size(); ++j {
            var *fd = declared[j]
            if !is_null_addr(fd) && decls.find(fd as usize as u64) == decls.end() {
                decls[fd as usize as u64] = j as u64
            }
        }

        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields.get(i)
            if by_decl {
                if f->field_decl == &null {
                    return false
                }

                var it = decls.find(unwrap!(f->field_decl) as usize as u64)
                if it == decls.end() {
                    return false
                }

                at.push(it->second as usize)
                continue
            }

            var nm = self.sc->ctx->get_spelling(f->name)
            var it = names.find(kairo::sref(nm))
            if it == names.end() {
                return false
            }

            at.push(it->second as usize)
        }

        return true
    }

    /// `n`'s field indices in the order the fields were written.
    fn written_order(self, n: *VariantInitExpr) -> [usize] {
        var out:  [usize]
        var count         = n->fields.size()
        for var k: usize = 0; k < count; ++k {
            for var i: usize = 0; i < count; ++i {
                if (n->source_order[i] as usize) == k {
                    out.push(i)
                }
            }
        }

        return out
    }

    /// `({ stmts; n })` with `n` rebuilt over `bound`, one value per field
    /// in declaration order. `stmts` computed them in the order written,
    /// so the written order of `n` is declaration order from here on.
    fn variant_over(self,
                    n:            *VariantInitExpr,
                    bound:        [const *Expr;],
                    @inout stmts: ListBuilder<*Stmt>) -> *Expr {
        var fields = ListBuilder<*Expr>(self.sc->ctx)
        var order  = ListBuilder<u32>(self.sc->ctx)
        for var i: usize = 0; i < bound.size(); ++i {
            fields.push(bound[i])
            order.push(i as u32)
        }

        fields.freeze_into(&n->fields)
        order.freeze_into(&n->source_order)
        stmts.push(ExpressionStmt::create(self.sc->ctx, n->range, n))

        return self.stmt_expr(n, &stmts, n->type_)
    }

    /// `e`, a fixed array, as its slice view (TypeUtil::array_view), or as
    /// the slice type `as_`; `e` itself when there is no view. EmitIR spells
    /// the cast as the Slice over the array, its length the array's extent.
    fn array_view_of(self, e: *Expr, as_: *Type? = &null) -> *Expr {
        var *view? = if (as_ != &null) => as_ else => TypeUtil(self.sc).array_view(e->type_)
        if view == &null {
            return e
        }

        var *c = ImplicitBoundaryCastExpr::create(
            self.sc->ctx,
            e->range,
            e,
            unwrap!(e->type_),
            view,
        )

        c->type_          = view
        c->value_category = Expr::ValueCategory::RValue
        return c
    }

    /// `&e`, typed `*T` for an `e` of T. A C++ `T&` (an `operator*` result)
    /// names its referee, as OperatorTyping's `&` reads it: `*T`, never a
    /// pointer to a reference. An atomic place keeps its qualifiers: a plain
    /// pointer to one would read and write it as a plain T.
    fn addr_of(self, e: *Expr) -> *Expr {
        var *t? = e->type_
        if t != &null && isa<CXXLValueRefType>(t) {
            t = cast<CXXLValueRefType>(t)->referee
        } else if t != &null && isa<CXXRValueRefType>(t) {
            t = cast<CXXRValueRefType>(t)->referee
        }

        var *pt? = self.sc->types->pointer(
            if (canon_has_atomic(t)) => (t) else => canon_unqual(t),
        )

        var *u = UnaryOperatorExpr::create(
            self.sc->ctx,
            e->range,
            e,
            self.punct(e->range, TokenKind::OpAmp),
            UnaryOperatorExpr::Fix::Prefix,
        )

        u->type_          = pt
        u->value_category = Expr::ValueCategory::RValue
        return u
    }

    /// `vd.finally()`, which ends the object in the flagged storage of `vd`.
    fn end_of(self, vd: *VariableDecl, at: SourceRange) -> *Expr {
        var *none? = self.sc->builtin(BuiltinKind::Void)
        var *chain = ChainExpr::create(
            self.sc->ctx,
            at,
            self.use_of(vd, at, Expr::ValueCategory::LValue),
        )

        var toks = ListBuilder<Token>(self.sc->ctx)
        toks.push(self.punct(at, TokenKind::KwFinally))

        var st = ChainExpr::Step()
        st.target      = ChainExpr::StepTarget::Operator
        st.access_kind = ChainExpr::AccessKind::Dot
        st.range       = at
        toks.freeze_into(&st.op_tokens)

        var steps = ListBuilder<ChainExpr::Step>(self.sc->ctx)
        steps.push(st)
        steps.freeze_into(&chain->steps)
        chain->type_          = none
        chain->value_category = Expr::ValueCategory::RValue

        var *call = CallExpr::create(self.sc->ctx, at, chain)
        call->finalize       = FinalizeKind::Ends
        call->type_          = none
        call->value_category = Expr::ValueCategory::RValue
        return call
    }

    /// `base.<field>`, an lvalue of `ty`. The step names the FieldDecl; the
    /// token spells it in this file.
    pub fn field_of(self, range: SourceRange, base: *Expr, field: *Decl?, ty: *Type?) -> *Expr {
        var tu     = TypeUtil(self.sc)
        var *chain = ChainExpr::create(self.sc->ctx, range, base)
        var steps  = ListBuilder<ChainExpr::Step>(self.sc->ctx)
        var st     = ChainExpr::Step()
        st.name = NamedIdentExpr::create(
            self.sc->ctx,
            range,
            self.ident(range, tu.decl_name(field)),
        )

        st.name->resolved_decl = field
        st.target              = ChainExpr::StepTarget::Name
        st.range               = range
        st.access_kind         = ChainExpr::AccessKind::Dot
        st.resolved_decl       = field
        st.resolved_type       = ty
        steps.push(st)
        steps.freeze_into(&chain->steps)
        chain->type_          = ty
        chain->value_category = Expr::ValueCategory::LValue
        return chain
    }

    /// What the last step of the chain `n` is taken from: its base when it
    /// has one step, else a chain over the steps before it, of the type the step
    /// before it resolved to: an lvalue, or an xvalue in a temporary. The steps
    /// are shared with `n`, so `n` is dropped or rewritten after this.
    pub fn chain_receiver(self, n: *ChainExpr) -> *Expr? {
        return self.chain_prefix(n, n->steps.size() - 1)
    }

    /// The chain `n` as its steps from `k` on, its first `k` the base.
    pub fn chain_split(self, n: *ChainExpr, k: usize) -> *ChainExpr {
        var *rest = ChainExpr::create(
            self.sc->ctx,
            n->range,
            self.chain_prefix(n, k),
        )

        var rsteps = ListBuilder<ChainExpr::Step>(self.sc->ctx)
        for var i = k; i < n->steps.size(); ++i {
            rsteps.push(*n->steps.get(i))
        }

        rsteps.freeze_into(&rest->steps)
        rest->variant_decl = n->variant_decl
        rest->adopt_sema(n)
        return rest
    }

    /// `n` cut after its first `k` steps, as chain_receiver says.
    pub fn chain_prefix(self, n: *ChainExpr, k: usize) -> *Expr? {
        if k == 0 {
            return n->base
        }

        var *last = n->steps.get(k - 1)
        var *pre = ChainExpr::create(
            self.sc->ctx,
            SourceRange(n->range.start, last->range.end),
            n->base,
        )

        var cat = if (n->base == &null) => (Expr::ValueCategory::LValue)
                  else => unwrap!(n->base)->value_category
        var psteps = ListBuilder<ChainExpr::Step>(self.sc->ctx)
        for var i: usize = 0; i < k; ++i {
            cat = field_category(n->steps.get(i), cat)
            psteps.push(*n->steps.get(i))
        }

        psteps.freeze_into(&pre->steps)
        pre->expr_flags     = n->expr_flags
        pre->type_          = last->resolved_type
        pre->value_category = cat
        return pre
    }

    /// `recv.<method>(args)` typed `ty`. An operator method (`op as`) gets
    /// an Operator step spelled from the decl; a named one a Name step whose
    /// token spells the name in this file. Same shape OperatorLowering mints.
    ///
    /// `ordered`: the caller knows the order of the operands is
    /// unobservable (see _mint_check); only read once SequenceLowering ran.
    pub fn member_call(self,
                       range:       SourceRange,
                       recv:        *Expr,
                       method:      *Decl?,
                       @inout args: ListBuilder<*Expr>,
                       ty:          *Type?,
                       ordered:     bool = false) -> *Expr {
        var tu  = TypeUtil(self.sc)
        var *f? = dyn_cast_if_present<FunctionDecl>(method)
        if f == &null {
            kairo::std::ice_fail(
                "LowerSynth::member_call: method is not a function",
            )
        }

        var *chain = ChainExpr::create(self.sc->ctx, range, recv)
        var steps  = ListBuilder<ChainExpr::Step>(self.sc->ctx)
        var st     = ChainExpr::Step()
        st.name          = &null
        st.range         = range
        st.access_kind   = ChainExpr::AccessKind::Dot
        st.resolved_decl = method
        st.resolved_type = &null
        if f->is_operator {
            st.target = ChainExpr::StepTarget::Operator
            var toks = ListBuilder<Token>(self.sc->ctx)
            toks.push(self.punct(range, f->op_token[0].kind))
            toks.freeze_into(&st.op_tokens)
        } else {
            st.target = ChainExpr::StepTarget::Name
            st.name = NamedIdentExpr::create(
                self.sc->ctx,
                range,
                self.ident(range, tu.decl_name(method)),
            )

            st.name->resolved_decl = method
        }

        steps.push(st)
        steps.freeze_into(&chain->steps)

        var *call = CallExpr::create(self.sc->ctx, range, chain)
        args.freeze_into(&call->args)
        call->type_          = ty
        call->value_category = Expr::ValueCategory::RValue
        if !ordered {
            self._mint_check(call, recv, "member_call")
        }

        return call
    }

    /// `init` converted to the type written on binder `vd` through the
    /// extension's `@implicit op as` StmtTyping found for it
    /// (SemaContext::binder_convs); `init` itself for any other binder.
    fn binder_converted(self, vd: *VariableDecl, init: *Expr?) -> *Expr? {
        var key = vd as usize as u64
        var it  = self.sc->binder_convs.find(key)
        if it == self.sc->binder_convs.end() || init == &null {
            return init
        }

        var args       = ListBuilder<*Expr>(self.sc->ctx)
        var cv:  *Decl = it->second
        var *call = self.member_call(
            init->range,
            init,
            cv,
            &args,
            canon_unqual(vd->type_),
        )

        var ii = self.sc->binder_conv_instances.find(key)
        if ii != self.sc->binder_conv_instances.end() && isa<CallExpr>(call) {
            cast<CallExpr>(call)->instance = ii->second
        }

        return call
    }

    /// A constructor call typed `ty`. The callee names the ctor decl; EmitIR
    /// spells the TYPE from the call's own canonical, never from this token.
    /// `ordered` as member_call's.
    fn ctor_call(self,
                 range:       SourceRange,
                 ctor:        *Decl?,
                 const name:  string,
                 @inout args: ListBuilder<*Expr>,
                 ty:          *Type?,
                 ordered:     bool = false) -> *Expr {
        var *callee = NamedIdentExpr::create(
            self.sc->ctx,
            range,
            self.ident(range, name),
        )

        callee->resolved_decl = ctor
        var *call = CallExpr::create(self.sc->ctx, range, callee)
        args.freeze_into(&call->args)
        call->type_          = ty
        call->value_category = Expr::ValueCategory::RValue
        if !ordered {
            self._mint_check(call, &null, "ctor_call")
        }

        return call
    }

    /// `C::C(self, ...)`: constructor `f` of the record being built, called by
    /// name, `self` the first of `args`. A base initializer's shape
    /// (base_init_ctor_of) naming the record's own constructor, only valid as
    /// a constructor's first statement: EmitIR writes it as the delegating
    /// mem-initializer (_mem_inits).
    fn delegate_call(self,
                     range:       SourceRange,
                     f:           *FunctionDecl,
                     @inout args: ListBuilder<*Expr>) -> *Expr {
        var tu     = TypeUtil(self.sc)
        var *owner = unwrap!(unwrap!(f->semantic_dc)->dc_owner)
        var *base = NamedIdentExpr::create(
            self.sc->ctx,
            range,
            self.ident(range, tu.decl_name(owner)),
        )

        base->resolved_decl = owner

        var *chain = ChainExpr::create(self.sc->ctx, range, base)
        var steps  = ListBuilder<ChainExpr::Step>(self.sc->ctx)
        var st     = ChainExpr::Step()
        st.range         = range
        st.access_kind   = ChainExpr::AccessKind::ColonColon
        st.resolved_decl = f
        st.resolved_type = &null
        st.target        = ChainExpr::StepTarget::Name
        st.name = NamedIdentExpr::create(
            self.sc->ctx,
            range,
            self.ident(range, tu.decl_name(f)),
        )

        st.name->resolved_decl = f
        steps.push(st)
        steps.freeze_into(&chain->steps)

        var *call = CallExpr::create(self.sc->ctx, range, chain)
        args.freeze_into(&call->args)
        call->type_          = self.sc->builtin(BuiltinKind::Void)
        call->value_category = Expr::ValueCategory::RValue
        self._mint_check(call, &null, "delegate_call")
        return call
    }

    /// The mint-time half of the evaluation-order invariant (Compiler/Spec/Codegen.md,
    /// "Integer arithmetic and evaluation order"). SequenceLowering wrote
    /// Kairo's left-to-right order into the tree; a pass after it that
    /// mints a call whose arguments C++ leaves unsequenced, two or more of
    /// them with an effect, would undo that silently. Judged on the node
    /// being built only (the operands as they are now), so it has no
    /// false positives; a caller whose operands cannot observe each other
    /// (fresh locals, say) passes `ordered` and says why. Before
    /// SequenceLowering it checks nothing: that pass orders what is minted
    /// ahead of it.
    priv fn _mint_check(self, call: *CallExpr, recv: *Expr?, const who: string) {
        if is_null_addr(self.sc) || !self.sc->sequenced() {
            return
        }

        var effects: u32 = 0
        if recv != &null && !self.pure_read(recv) {
            effects += 1
        }

        for var i: usize = 0; i < call->args.size(); ++i {
            if !self.pure_read(call->args[i]) {
                effects += 1
            }
        }

        if effects < (2 as u32) {
            return
        }

        var msg = f"LowerSynth::{who}: a call minted after SequenceLowering has {effects} operands with an effect, in an order C++ leaves unspecified; bind them in order first, or pass `ordered` where the order cannot be observed"
        codegen_ice(self.sc->ctx, call->range, msg) // I003E at the call, then the ICE.
    }

    /// `f(args)`, a call of the free function `f` (a lang item a lowering
    /// calls) typed `ty`: the node shape of ctor_call, the callee naming
    /// `f` by its own name.
    fn free_call(self,
                 range:   SourceRange,
                 f:       *Decl?,
                 args:    *ListBuilder<*Expr>,
                 ty:      *Type?,
                 ordered: bool = false) -> *Expr {
        var tu = TypeUtil(self.sc)
        return self.ctor_call(range, f, tu.decl_name(f), &*args, ty, ordered)
    }

    /// `text` as a `*const u8` to its bytes and a NUL, for a runtime helper.
    /// The literal is `const char*` to the backend, hence the cast.
    fn text_ptr(self, range: SourceRange, const text: string) -> *Expr {
        var bytes: [u8]
        LowerSynth::push_string(text, &bytes)
        var *u8t? = self.sc->types->qualified(
            self.sc->builtin(BuiltinKind::U8),
            QUAL_CONST,
        )

        var *pu8? = self.sc->types->pointer(u8t)
        var *lit  = self.bytes_literal(range, &bytes, pu8)
        return self.cast_to(range, lit, pu8, CastMode::Unsafe)
    }

    /// `unwrap_failed("<text>", <len>)`, typed `!`: the crash family's one
    /// compiler entry (the UnwrapFailed lang item over rt/crash.c, Compiler/Spec/Panic.md
    /// §2.8). `text` is the whole message (what failed and its
    /// file:line:col), because nothing may be formatted at crash time: the
    /// runtime writes these bytes and a newline and aborts. No newline here;
    /// the runtime owns it. `who` names the calling pass in the ICE.
    fn crash_call(self,
                  range:      SourceRange,
                  const text: string,
                  const who:  string,
                  cause:      CrashCause = CrashCause::Null) -> *Expr {
        var *d? = self.sc->well_known->get(WellKnownType::UnwrapFailed)
        if d == &null {
            kairo::std::ice_fail(
                who.copy() + ": the '" + to_string(
                    WellKnownType::UnwrapFailed,
                ) + "' lang item is unbound; Lib/builtin/module.k declares it",
            )
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(
            NameLookup::representative(d),
        )

        if f == &null {
            kairo::std::ice_fail(
                who.copy() + ": the '" + to_string(
                    WellKnownType::UnwrapFailed,
                ) + "' lang item is not a function",
            )
        }

        var args = ListBuilder<*Expr>(self.sc->ctx)
        args.push(self.text_ptr(range, text))
        args.push(
            self.int_literal(range, text.size() as u64, BuiltinKind::USize),
        )

        var *call = cast<CallExpr>(
            self.free_call(
                range,
                f,
                &args,
                self.sc->builtin(BuiltinKind::Never),
            ),
        )

        call->crash = cause
        return call
    }

    /// `if cond { <call> }`, `call` a `-> !` call (crash_call's).
    fn crash_if(self, range: SourceRange, cond: *Expr, call: *Expr) -> *Stmt {
        var *blk = CompoundStmt::create(self.sc->ctx, range)
        var body = ListBuilder<*Stmt>(self.sc->ctx)
        body.push(ExpressionStmt::create(self.sc->ctx, range, call))
        body.freeze_into(&blk->body)
        return ConditionalStmt::create(self.sc->ctx, range, cond, blk, &null)
    }

    /// `()`, the unit value, typed `void`.
    fn unit(self, at: SourceRange) -> *Expr {
        var *u = TupleLiteralExpr::create(self.sc->ctx, at)
        u->type_          = self.sc->builtin(BuiltinKind::Void)
        u->value_category = Expr::ValueCategory::RValue
        return u
    }

    /// `({ stmts })` in place of `orig`, a prvalue of `ty`.
    fn stmt_expr(self, orig: *Expr, @inout stmts: ListBuilder<*Stmt>, ty: *Type?) -> *Expr {
        var *body = CompoundStmt::create(self.sc->ctx, orig->range)
        stmts.freeze_into(&body->body)
        var *se = StmtExpr::create(self.sc->ctx, orig->range, body)
        se->adopt_sema(orig)
        se->type_          = ty
        se->value_category = Expr::ValueCategory::RValue
        return se
    }

    /// `({ stmts; { store; } })`, with no value. A statement expression
    /// copy-initializes its value from its last expression even when the value
    /// is discarded, so a record lvalue ending it is copied: a copy a move-only
    /// record does not have (`**p = X()`, `v[i] = v[j]`: CL001E). In a block
    /// of its own the store leaves no value to copy.
    fn store_stmts(self, store: *Expr, @inout stmts: ListBuilder<*Stmt>) -> *Expr {
        var one: [*Stmt]
        one.push(ExpressionStmt::create(self.sc->ctx, store->range, store))
        stmts.push(self.block(store->range, one))
        return self.stmt_expr(
            store,
            &stmts,
            self.sc->builtin(BuiltinKind::Void),
        )
    }

    /// # text

    /// The extent C++ gives string literal `sl` as `const char[N]`: its
    /// decoded bytes, every chained part, plus the terminator. 0 when
    /// an escape does not decode, which the caller reads as "no literal".
    /// Typing needs it before StringLowering has built the bytes.
    fn c_literal_extent(self, sl: *StringLiteralExpr?) -> u64 {
        if sl == &null {
            return 0
        }

        // The writing file's table: a literal from an imported macro's body
        // chains through that file's table, not ours.
        var *tbl = self.sc->imm_table()
        if !is_null_addr(sl->ctx) {
            tbl = unwrap!(sl->ctx->get_payload_table(sl->token))
        }

        var out: [u8]
        if !string_chain_bytes(tbl, self.sc->ctx->sm, sl->imm, &out) {
            return 0
        }

        return (out.size() as u64) + 1
    }

    /// The bytes of `range` decoded: every escape the lexer accepts, into
    /// UTF-8 (Immediate::decode_escapes). `raw` copies verbatim. False for
    /// an escape that is not whole, which the lexer has already rejected; the
    /// caller ICEs.
    fn decode_text(self, range: SourceRange, raw: bool, out: *[u8]) -> bool {
        if !range.is_valid() {
            return true
        }

        var view = self.sc->ctx->sm->get_view(range)
        return Immediate::decode_escapes(
            view.data(),
            view.size(),
            raw,
            false,
            out,
        )
    }

    /// The raw bytes of `range`, no decoding.
    fn copy_text(self, range: SourceRange, @inout out: [u8]) {
        if !range.is_valid() {
            return
        }

        var        view = self.sc->ctx->sm->get_view(range)
        var unsafe *p   = view.data()
        for var i: usize = 0; i < view.size(); ++i {
            out.push(p[i])
        }
    }

    /// A compiler string (wide) as UTF-8 bytes.
    static fn push_string(const s: string, @inout out: [u8]) {
        var unsafe *r = unsafe (s.data() as kairo::std::ConstPtr<u8>) // raw is const: no working copy
        for var i: usize = 0; i < s.size(); ++i {
            out.push(r[i])
        }
    }

    /// Codepoints in `bytes`: every byte that is not a continuation byte.
    ///
    /// Requires valid UTF-8, which SourceManager::validate_utf8 (source bytes)
    /// plus decode_escapes' encoding (every escape is written as a full
    /// UTF-8 sequence) guarantee; on anything else the count is wrong, not an
    /// error. Debug builds re-decode `bytes` to catch a path that bypassed
    /// validation.
    static fn cp_count(bytes: [const u8;]) -> usize {
        eval if !defined!(NDEBUG) {
            if bytes.size() > 0 {
                const base: kairo::std::ConstPtr<u8> = unsafe (unwrap!(bytes.data()) as kairo::std::ConstPtr<u8>)
                var off: usize = 0
                while off < bytes.size() {
                    var d = decode_utf8_lut(base + off, bytes.size() - off)
                    if !d.ok {
                        kairo::std::ice_fail(
                            "cp_count: invalid UTF-8 reached lowering; SourceManager validation bypassed",
                        )
                    }

                    off += (d.len as usize)
                }
            }
        }

        var cp: usize = 0
        for var i: usize = 0; i < bytes.size(); ++i {
            if ((bytes)[i] & 0xC0) != 0x80 {
                cp += 1
            }
        }

        return cp
    }

    /// An empty vec may have no buffer; the interner still wants a pointer.
    priv fn _bytes_ptr(self, bytes: [const u8;]) -> kairo::std::ConstPtr<u8> {
        static _empty: u8 = 0
        if bytes.size() == 0 {
            return unsafe &_empty
        }

        return unsafe (unwrap!(bytes.data()) as kairo::std::ConstPtr<u8>)
    }

    /// No side effect and no dependence on one: reading `e` before or after
    /// another operand changes nothing. Conservative: anything not listed is
    /// impure. SequenceLowering orders by it; OperatorLowering decides by it
    /// whether a compound assignment's left side is bound once first.
    pub static fn pure(e: *Expr?) -> bool {
        return LowerSynth::_pure(e, &null)
    }

    /// `sizeof t` evaluates nothing unless `t` is a runtime array: then it
    /// evaluates the length of `[T; n]` or reads the object `typeof a`
    /// names (RuntimeArrayLowering), and is as pure as that operand. A
    /// length out of reach here is not known to be pure.
    priv static fn _sizeof_pure(t: *Type?, acc: *LowerSynth?) -> bool {
        if runtime_array_of(t) == &null {
            return true
        }

        var *of? = dyn_cast_if_present<TypeOfType>(t)
        if of != &null {
            return LowerSynth::_pure(unwrap!(of)->expr, acc)
        }

        var *fa? = dyn_cast_if_present<FixedArrayType>(t)
        return fa != &null
            && unwrap!(fa)->size_expr != &null
            && LowerSynth::_pure(unwrap!(fa)->size_expr, acc)
    }

    /// The first `n` steps of `ch` each read a field: from its base they
    /// reach a part of it in place. With `optional`, a step may be `?.` /
    /// `?->` but reaches no member through a conversion; without, every
    /// step is a plain `.`. MoveCheck and CoalesceLowering both ask this.
    static fn field_steps(ch: *ChainExpr, n: usize, optional: bool) -> bool {
        if n > ch->steps.size() {
            return false
        }

        for var i: usize = 0; i < n; ++i {
            var *st = ch->steps.get(i)
            if st->is_operator() || dyn_cast_if_present<FieldDecl>(st->resolved_decl) == &null {
                return false
            }

            if (optional && st->hop_type != &null)
                || (!optional && st->access_kind != ChainExpr::AccessKind::Dot) {
                return false
            }
        }

        return true
    }

    /// `e` (its parens stripped) is a name or a field path with no effect,
    /// so a lowering reads it again where it is instead of binding it once
    /// (CoalesceLowering's operands). A `?.` chain is a value, never one.
    /// MoveCheck asks the same before it lets `??` borrow its left operand.
    static fn rereadable_place(e: *Expr?) -> bool {
        return LowerSynth::pure(e)
            && (isa_and_present<NamedIdentExpr>(e) || isa_and_present<ChainExpr>(e))
    }

    /// `unwrap!(e)` reads `e` where it is, so it is an lvalue when `e` is:
    /// a rereadable_place, or `*p` on a name or a field path `p`. Typing,
    /// the move check and CoalesceLowering answer by this one.
    static fn unwraps_in_place(e: *Expr?) -> bool {
        var *x? = strip_parens(e)
        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
        if u == &null {
            return LowerSynth::rereadable_place(x)
        }

        return u->op_token.kind == TokenKind::OpStar
            && !LowerSynth::atomic_place(u)
            && u->is_prefix()
            && u->resolved_op == &null
            && !u->is_mode_marker
            && LowerSynth::rereadable_place(strip_parens(u->operand))
    }

    /// `unwrap!(e)` of a place that is not read again (`xs[i]`, `p->a[i]`,
    /// `*f()`) whose payload cannot be copied, or may not be at an instance:
    /// CoalesceLowering binds the place itself once instead of a copy of it,
    /// so `unwrap!(e)` is an lvalue here too and the move check sees the
    /// transfer. A payload that copies keeps the bound copy, which is no
    /// place. Typing and CoalesceLowering answer by this one.
    static fn unwraps_by_binding(sc: *SemaContext, e: *Expr?) -> bool {
        var *x? = strip_parens(e)
        return x != &null
            && x->type_ != &null
            && !LowerSynth::atomic_place(x)
            && !LowerSynth::unwraps_in_place(x)
            && LowerSynth::_in_storage(sc, x)
            && (cannot_copy(sc, x->type_)
                || instance_decides(
                    sc,
                    TypeUtil(sc).nullable_inner(TypeUtil(sc).as_value(x->type_)),
                ))
    }

    /// `e` is an lvalue that refers to storage, not to a part of a temporary a
    /// reference to it would outlive: a name, `*p`, a call that returns a
    /// reference, an element of a pointer or of such a place, a field of one
    /// or of what a `->` reaches.
    priv static fn _in_storage(sc: *SemaContext, e: *Expr?) -> bool {
        var *x? = strip_parens(e)
        if x == &null || x->value_category != Expr::ValueCategory::LValue {
            return false
        }

        if isa<NamedIdentExpr>(x) || isa<CallExpr>(x) {
            return true
        }

        if isa<UnaryOperatorExpr>(x) {
            var *u = cast<UnaryOperatorExpr>(x)
            return u->op_token.kind == TokenKind::OpStar
                && u->is_prefix()
                && u->resolved_op == &null
                && !u->is_mode_marker
        }

        if isa<SubscriptExpr>(x) {
            var *s = cast<SubscriptExpr>(x)
            if s->resolved_op != &null || is_null_addr(s->base) {
                return false
            }

            return TypeUtil(sc).pointee(s->base->type_) != &null
                || LowerSynth::_in_storage(sc, s->base)
        }

        if !isa<ChainExpr>(x) {
            return false
        }

        var *c    = cast<ChainExpr>(x)
        var arrow = false
        for var i: usize = 0; i < c->steps.size(); ++i {
            var *st = c->steps.get(i)
            if st->is_operator() || dyn_cast_if_present<FieldDecl>(st->resolved_decl) == &null {
                return false
            }

            if st->access_kind == ChainExpr::AccessKind::Arrow {
                arrow = true
            } else if st->access_kind != ChainExpr::AccessKind::Dot {
                return false
            }
        }

        return arrow || (c->base != &null && LowerSynth::_in_storage(sc, c->base))
    }

    /// `e` (its parens stripped) is a `?.` / `?->` chain off a name whose
    /// every step reads a field (`p?.a.b`, `p?.a?.b`): CoalesceLowering
    /// reads the name again for each test, so the field it reaches is a
    /// place once every test held. MoveCheck lets `??` borrow such a left
    /// operand and CoalesceLowering then expands the two as one select.
    static fn safe_field_path(e: *Expr?) -> bool {
        var *c? = dyn_cast_if_present<ChainExpr>(e)
        if c == &null || !c->has_optional_chaining() || c->steps.size() == 0 {
            return false
        }

        return isa_and_present<NamedIdentExpr>(strip_parens(c->base))
            && !LowerSynth::atomic_place(c->base)
            && !LowerSynth::atomic_step(unwrap!(c), c->steps.size())
            && LowerSynth::field_steps(unwrap!(c), c->steps.size(), true)
    }

    /// pure(), except that a call of a pure accessor (PureAccessors: a
    /// lang item's getter that writes nothing) on a pure receiver counts as
    /// no effect. For binding decisions only (SequenceLowering, its post-pass
    /// check): such a call still READS state, so it is never moved past a
    /// write (SequenceLowering::_reads_state stays true for it). An eval
    /// call on constants (eval_call_on_constants) is no effect either, and
    /// reads nothing, and neither is a settled element (settled_index). Not
    /// for a pass that re-evaluates a "pure" path at a later time
    /// (IterLowering's array base, CoalesceLowering's second read):
    /// `__value()` is unchecked. `named`: as for _pure.
    fn pure_read(self, e: *Expr?, named: bool = false) -> bool {
        return LowerSynth::_pure(e, &self, named)
    }

    /// pure(), and no `->` in `e` calls a class's `op ->`: that is the
    /// program's own code, and runs at every evaluation. For a pass that
    /// evaluates `e` any number of times (IterLowering's array base)
    fn pure_each_time(self, e: *Expr?) -> bool {
        self._arrows = true
        const pure = LowerSynth::_pure(e, &self)
        self._arrows = false
        return pure && LowerSynth::pure(e)
    }

    /// Step `i` of `c` is a `->` on a class, a call of its `op ->`, where a
    /// pointer's only reads it
    priv static fn _arrow_calls(c: *ChainExpr, i: usize) -> bool {
        if c->steps.get(i)->access_kind != ChainExpr::AccessKind::Arrow {
            return false
        }

        var *t? = if i != 0 => (c->steps.get(i - 1)->resolved_type)
                  else if c->base != &null => (unwrap!(c->base)->type_)
                  else => &null
        if t == &null {
            return false
        }

        return isa_and_present<RecordType>(
            canon_unqual(
                peel_ref(if (t->canonical != &null) => (t->canonical) else => t),
            ),
        )
    }

    /// `e` reads no storage at all: a literal, an eval constant, a
    /// function or enum variant name; a cast, negation, address, builtin
    /// operator or `.` field of one; and an eval function's call on such
    /// operands (eval_call_on_constants).
    pub static fn constant_value(e_in: *Expr?) -> bool {
        var *e? = e_in
        while e != &null && isa<ParenExpr>(e) {
            e = cast<ParenExpr>(e)->inner
        }

        if e == &null {
            return false
        }

        match e->kind {
            case ExprKind::IntegerLiteralExpr,   ExprKind::FloatingLiteralExpr,
                 ExprKind::CharacterLiteralExpr, ExprKind::BooleanLiteralExpr,
                 ExprKind::NullLiteralExpr,      ExprKind::StringLiteralExpr,
                 ExprKind::AlignOfExpr,          ExprKind::TypeTraitExpr {
                return true
            } case ExprKind::SizeOfExpr { // a runtime array's size is computed when it runs
                return runtime_array_of(cast<SizeOfExpr>(e)->type_arg) == &null
            } case ExprKind::OffsetOfExpr { // the object form is its `&operand`
                var *o = cast<OffsetOfExpr>(e)
                return o->type_arg != &null || LowerSynth::constant_value(o->addr)
            } case ExprKind::NamedIdentExpr {
                var *d? = cast<NamedIdentExpr>(e)->resolved_decl
                if d == &null {
                    return false
                }

                if isa<FunctionDecl>(d) || isa<EnumVariantDecl>(d) {
                    return true
                }

                var *vd? = dyn_cast<VariableDecl>(d)
                return vd != &null && vd->is_eval()
            } case ExprKind::TypeCastExpr {
                return LowerSynth::constant_value(
                    cast<TypeCastExpr>(e)->operand,
                )
            } case ExprKind::UnaryOperatorExpr {
                var *u = cast<UnaryOperatorExpr>(e)
                // `__kairo_tmp(e)`: an extension call's prvalue receiver,
                // a temporary of the constant
                if u->materialize {
                    return LowerSynth::constant_value(u->operand)
                }

                if u->resolved_op != &null
                    || u->fix != UnaryOperatorExpr::Fix::Prefix
                    || u->is_mode_marker {
                    return false
                }

                var k = u->op_token.kind
                if k == TokenKind::OpStar { // only `*__kairo_tmp(e)`; any other pointer is memory
                    var *m? = u->operand
                    while m != &null && isa<ParenExpr>(m) {
                        m = cast<ParenExpr>(m)->inner
                    }

                    var *mu? = dyn_cast_if_present<UnaryOperatorExpr>(m)
                    return mu != &null && mu->materialize && LowerSynth::constant_value(mu->operand)
                }

                return (k == TokenKind::OpMinus || k == TokenKind::OpTilde || k == TokenKind::OpAmp)
                    && LowerSynth::constant_value(u->operand)
            } case ExprKind::BinaryOperatorExpr {
                var *b = cast<BinaryOperatorExpr>(e)
                // `typeof T == U` reads no operand
                return b->type_cmp_lhs != &null
                    || (b->resolved_op == &null
                        && LowerSynth::constant_value(b->lhs)
                        && LowerSynth::constant_value(b->rhs))
            } case ExprKind::ChainExpr {
                var *c = cast<ChainExpr>(e)
                for var i: usize = 0; i < c->steps.size(); ++i {
                    var *st = c->steps.get(i)
                    if st->is_operator() || st->access_kind != ChainExpr::AccessKind::Dot {
                        return false
                    }
                }

                return LowerSynth::constant_value(c->base)
            } case ExprKind::CallExpr {
                return LowerSynth::eval_call_on_constants(cast<CallExpr>(e))
            } case ExprKind::NamedInitializerExpr {
                return LowerSynth::constant_tuple(cast<NamedInitializerExpr>(e))
            } default {
                return false
            }
        }
    }

    /// `c` calls an eval function (a constructor included) on a receiver
    /// and arguments that are each a constant_value. Outside an eval body
    /// such a call runs at compile time, so it has no effect at run time and
    /// no order against the rest of the expression; its receiver or an
    /// argument bound to a run-time local first would leave the call no
    /// constant expression (CL001E). Inside an eval body its operands are
    /// still constants, so whatever it writes is its own temporaries.
    static fn eval_call_on_constants(c: *CallExpr) -> bool {
        var operands: [*Expr]
        if !LowerSynth::eval_call_operands(c, &operands) {
            return false
        }

        for var i: usize = 0; i < operands.size(); ++i {
            if !LowerSynth::constant_value(operands[i]) {
                return false
            }
        }

        return true
    }

    /// `c` calls an eval function (a constructor included): its receiver and
    /// its arguments go into `out`. False, and nothing in `out`, for any
    /// other call.
    pub static fn eval_call_operands(c: *CallExpr, @inout out: [*Expr]) -> bool {
        var *f? = called_fn(c)
        if f == &null || !(f->is_eval() || LowerSynth::tuple_eq_call(c, unwrap!(f))) {
            return false
        }

        // `x.m(..)`'s receiver; `T::f(..)` names a type, not an operand
        var *ch? = dyn_cast_if_present<ChainExpr>(c->callee)
        if ch != &null
            && ch->steps.size() != 0
            && ch->steps.get(0)->access_kind != ChainExpr::AccessKind::ColonColon {
            if ch->base == &null {
                return false
            }

            out.push(unwrap!(ch->base))
        }

        for var i: usize = 0; i < c->args.size(); ++i {
            out.push(c->args[i])
        }

        return true
    }

    /// `c` is a tuple's `==` through its witness (OperatorTyping binds it to
    /// Eq's `op ==`): on constants it is a constant, as an eval call is
    /// (EmitWitness::_tuple_member writes it constexpr where eval may use it).
    static fn tuple_eq_call(c: *CallExpr, f: *FunctionDecl) -> bool {
        return c->witness_iface != &null
            && f->is_operator
            && f->op_token.size() == 1
            && f->op_token[0].kind == TokenKind::OpEqualEqual
            && LowerSynth::is_tuple_type(c->witness_self)
    }

    /// A tuple literal (TupleLowering's initializer) whose every element is
    /// a constant_value: an aggregate, no constructor runs.
    static fn constant_tuple(n: *NamedInitializerExpr) -> bool {
        if !LowerSynth::is_tuple_type(n->type_) || n->fields.size() == 0 {
            return false
        }

        for var i: usize = 0; i < n->fields.size(); ++i {
            if !LowerSynth::constant_value(n->fields[i].value) {
                return false
            }
        }

        return true
    }

    /// `t` is a tuple: an instance of a record whose pattern has an arity.
    static fn is_tuple_type(t: *Type?) -> bool {
        var *r? = dyn_cast_if_present<RecordType>(canon_unqual(t))
        if r == &null || r->decl == &null {
            return false
        }

        var *s? = dyn_cast_if_present<StructDecl>(decl_pattern(r->decl))
        return s != &null && s->tuple_arity > 0
    }

    /// `e` is `recv.m()` with m a pure accessor (is_pure_accessor) and no
    /// arguments; null otherwise, else the receiver.
    fn accessor_receiver(self, e: *Expr) -> *Expr? {
        var *c? = dyn_cast<CallExpr>(e)
        if c == &null || c->args.size() != 0 || is_null_addr(c->callee) {
            return &null
        }

        var *ch? = dyn_cast<ChainExpr>(c->callee)
        if ch == &null || ch->base == &null || ch->steps.size() != 1 {
            return &null
        }

        var *st = ch->steps.get(0)
        if st->access_kind != ChainExpr::AccessKind::Dot
            && st->access_kind != ChainExpr::AccessKind::Arrow {
            return &null
        }

        if !self.is_pure_accessor(st->resolved_decl) {
            return &null
        }

        return ch->base
    }

    /// `e` is `xs[i]`, an element of a library vector or map as a place: a
    /// call of the container's own `op []` or `op []=`, by declaration. The
    /// container moves its elements when it grows, so the address the call
    /// hands back is good only until the next call that can reach the
    /// container. A map whose key is a class is not one: finding the entry
    /// again would run the key's own code twice.
    pub fn element_call(self, e: *Expr?) -> *CallExpr? {
        var *c? = dyn_cast_if_present<CallExpr>(e)
        if c == &null || c->args.size() != 1 || !c->is_lvalue() || is_null_addr(c->callee) {
            return &null
        }

        var *ch? = dyn_cast<ChainExpr>(c->callee)
        if ch == &null || ch->base == &null || ch->steps.size() != 1 {
            return &null
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(
            ch->steps.get(0)->resolved_decl,
        )

        if f == &null || !OperatorFacts::is_subscript(f) && !OperatorFacts::is_subscript_set(f) {
            return &null
        }

        var tu  = TypeUtil(self.sc)
        var *k? = tu.as_value(c->args[0]->type_)
        if k == &null || k->is_dependent() || self.is_class_value(k) {
            return &null
        }

        var *r? = tu.method_record(f)
        return if (tu.is_lang_decl(r, WellKnownType::Vector)
                   || tu.is_lang_decl(r, WellKnownType::HashMap)) => c
               else => &null
    }

    /// `n` calls a method of the library vector that leaves its storage
    /// where it is: one that reads its size, or takes an element out. An
    /// address in the vector is good after it, that of the slot it emptied
    /// included.
    pub fn keeps_storage(self, n: *CallExpr) -> bool {
        var *f? = dyn_cast_if_present<FunctionDecl>(callee_decl(n))
        if f == &null {
            return false
        }

        var tu   = TypeUtil(self.sc)
        var name = tu.decl_name(f)
        return (name == "size" || name == "is_empty" || LowerSynth::_removes(name))
            && tu.is_lang_decl(tu.method_record(f), WellKnownType::Vector)
    }

    /// `n` keeps the vector's storage (keeps_storage) but takes an element
    /// out, which changes the values in the slots after it.
    pub fn takes_element(self, n: *CallExpr) -> bool {
        var *f? = dyn_cast_if_present<FunctionDecl>(callee_decl(n))
        return f != &null
            && LowerSynth::_removes(TypeUtil(self.sc).decl_name(f))
            && self.keeps_storage(n)
    }

    /// The vector methods that take an element out.
    priv static fn _removes(const name: string) -> bool {
        return name == "pop" || name == "remove" || name == "swap_remove"
    }

    /// The start of the hint of a local that holds the index of an element
    /// (SeqPlan::late). An element read at one is settled: its index ran,
    /// and was checked, at its turn.
    pub static fn index_hint() -> string {
        return "at"
    }

    /// `e` reads a local index_hint names.
    pub fn settled_index(self, e: *Expr) -> bool {
        var *n? = dyn_cast<NamedIdentExpr>(e)
        return n != &null
            && isa_and_present<VariableDecl>(n->resolved_decl)
            && TypeUtil(self.sc).decl_name(n->resolved_decl).starts_with(
                LowerTargets::reserved_prefix() + LowerSynth::index_hint(),
            )
    }

    /// `d` is one of the pure accessors (PureAccessors), by identity: the
    /// Null layout's IsNull / ValueRef / ValueCref members (roles only
    /// that lang item's record carries, AdtRole), any ADT layout's
    /// `__kairo_which()` (AdtRole::Which), or one of string's
    /// PureAccessors::string_member, looked up once in the String lang item.
    fn is_pure_accessor(self, d: *Decl?) -> bool {
        var *f? = dyn_cast_if_present<FunctionDecl>(d)
        if f == &null {
            return false
        }

        if adt_role_only_reads(f->adt_role) {
            return true
        }

        if !self._acc_ready {
            self._resolve_accessors()
        }

        for var i: usize = 0; i < self._acc.size(); ++i {
            if self._acc[i] == d {
                return true
            }
        }

        return false
    }

    priv var _acc:       [*Decl]
    priv var _acc_ready: bool    = false

    priv fn _resolve_accessors(self) {
        self._acc_ready = true
        if is_null_addr(self.sc) || is_null_addr(self.sc->well_known) {
            return
        }

        var *sd? = self.sc->well_known->get(WellKnownType::String)
        if sd == &null {
            return
        }

        var tu = TypeUtil(self.sc)
        for var i: usize = 0; i < PureAccessors::string_count(); ++i {
            var *m? = tu.lang_member(
                WellKnownType::String,
                PureAccessors::string_member(i, self.sc->well_known->two_word()),
                true,
            )

            if m != &null {
                self._acc.push(m)
            }
        }
    }

    /// `e` names a local a lowering declared.
    priv fn _minted(self, e: *Expr) -> bool {
        var *n? = dyn_cast<NamedIdentExpr>(e)
        return n != &null
            && isa_and_present<VariableDecl>(n->resolved_decl)
            && TypeUtil(self.sc).decl_name(n->resolved_decl).starts_with(
                LowerTargets::reserved_prefix(),
            )
    }

    /// The one walk behind pure() and pure_read(): `acc` null is the
    /// strict test, non-null admits its pure accessors. A read of an atomic
    /// place is an effect: a second one may find another value. With `named`
    /// the place `e` is only named, as under `&`.
    priv static fn _pure(e: *Expr?, acc: *LowerSynth?, named: bool = false) -> bool {
        if e == &null {
            return true
        }

        match e->kind {
            case ExprKind::IntegerLiteralExpr {
                return true
            } case ExprKind::FloatingLiteralExpr {
                return true
            } case ExprKind::CharacterLiteralExpr {
                return true
            } case ExprKind::BooleanLiteralExpr {
                return true
            } case ExprKind::NullLiteralExpr {
                return true
            } case ExprKind::StringLiteralExpr {
                return !cast<StringLiteralExpr>(e)->is_format()
            } case ExprKind::NamedIdentExpr {
                return named || !LowerSynth::atomic_place(e)
            } case ExprKind::SizeOfExpr {
                return LowerSynth::_sizeof_pure(
                    cast<SizeOfExpr>(e)->type_arg,
                    acc,
                )
            } case ExprKind::AlignOfExpr {
                return true
            } case ExprKind::TypeTraitExpr {
                return true
            } case ExprKind::OffsetOfExpr {
                return LowerSynth::_pure(cast<OffsetOfExpr>(e)->addr, acc)
            } case ExprKind::ParenExpr {
                return LowerSynth::_pure(cast<ParenExpr>(e)->inner, acc, named)
            } case ExprKind::UnsafeExpr {
                return LowerSynth::_pure(
                    cast<UnsafeExpr>(e)->operand,
                    acc,
                    named,
                )
            } case ExprKind::ImplicitBoundaryCastExpr {
                return LowerSynth::_pure(
                    cast<ImplicitBoundaryCastExpr>(e)->original,
                    acc,
                )
            } case ExprKind::ChainExpr {
                // A field path off a pure base. An operator step is a call
                // (only as a callee, which never reaches here as an operand).
                var *c   = cast<ChainExpr>(e)
                var last = named && c->steps.size() > 0
                if LowerSynth::atomic_step(
                    c,
                    if (last) => (c->steps.size() - 1) else => c->steps.size(),
                ) {
                    return false
                }

                for var i: usize = 0; i < c->steps.size(); ++i {
                    var *st = c->steps.get(i)
                    if st->is_operator()
                        || acc != &null && acc->_arrows && LowerSynth::_arrow_calls(c, i) {
                        return false
                    }

                    if st->access_kind == ChainExpr::AccessKind::QuestionDot
                        || st->access_kind == ChainExpr::AccessKind::QuestionArrow {
                        return false
                    }
                }

                return LowerSynth::_pure(c->base, acc)
            } case ExprKind::UnaryOperatorExpr {
                var *u = cast<UnaryOperatorExpr>(e)
                if u->resolved_op != &null {
                    return false
                }

                var k = u->op_token.kind
                if k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus {
                    return false
                }

                if k == TokenKind::OpStar && !named && LowerSynth::atomic_place(e) {
                    return false
                }

                return LowerSynth::_pure(
                    u->operand,
                    acc,
                    k == TokenKind::OpAmp && u->is_prefix(),
                )
            } case ExprKind::BinaryOperatorExpr {
                var *b = cast<BinaryOperatorExpr>(e)
                if b->resolved_op != &null {
                    return false
                }

                return b->type_cmp_lhs != &null
                    || (LowerSynth::_pure(b->lhs, acc) && LowerSynth::_pure(b->rhs, acc))
            } case ExprKind::SubscriptExpr {
                var *s = cast<SubscriptExpr>(e)
                if s->resolved_op != &null || !named && LowerSynth::atomic_place(e) {
                    return false
                }

                return LowerSynth::_pure(s->base, acc) && LowerSynth::_pure(s->index, acc)
            } case ExprKind::TypeCastExpr {
                var *c = cast<TypeCastExpr>(e)
                if c->resolved_op != &null || c->resolved_ctor != &null {
                    return false
                }

                return LowerSynth::_pure(c->operand, acc)
            } case ExprKind::IfExpr {
                // the value of a field in each of its number types
                var *n = cast<IfExpr>(e)
                for var i: usize = 0; i < n->numbers.size(); ++i {
                    if !LowerSynth::_pure(n->arm(i), acc) {
                        return false
                    }
                }

                return n->field_of != &null && LowerSynth::_pure(n->else_expr, acc)
            } case ExprKind::ListLiteralExpr {
                var *l = cast<ListLiteralExpr>(e)
                for var i: usize = 0; i < l->elements.size(); ++i {
                    if !LowerSynth::_pure(l->elements[i], acc) {
                        return false
                    }
                }

                return true
            } case ExprKind::VariantInitExpr {
                // As pure as its fields: a variant without a payload runs
                // nothing.
                var *v = cast<VariantInitExpr>(e)
                for var i: usize = 0; i < v->fields.size(); ++i {
                    if !LowerSynth::_pure(v->fields[i], acc) {
                        return false
                    }
                }

                return true
            } case ExprKind::NamedInitializerExpr {
                // A tuple literal: an aggregate, as pure as its elements.
                var *ni = cast<NamedInitializerExpr>(e)
                if !LowerSynth::is_tuple_type(ni->type_) {
                    return false
                }

                for var i: usize = 0; i < ni->fields.size(); ++i {
                    if !LowerSynth::_pure(ni->fields[i].value, acc) {
                        return false
                    }
                }

                return true
            } case ExprKind::CallExpr {
                if acc == &null {
                    return false
                }

                if LowerSynth::eval_call_on_constants(cast<CallExpr>(e)) {
                    return true
                }

                var *el? = acc->element_call(e)
                if el != &null && acc->settled_index(el->args[0]) {
                    return LowerSynth::_pure(
                        cast<ChainExpr>(el->callee)->base,
                        acc,
                    )
                }

                var *r? = acc->accessor_receiver(e)
                return r != &null && LowerSynth::_pure(r, acc)
            } case ExprKind::AssignOperatorExpr {
                // An operand built in storage only it uses (SequenceLowering::
                // slot_of): the store is no effect another operand can see.
                // Nor is the store of its address in a pointer of the
                // lowering's (SequenceLowering::_build).
                var *a   = cast<AssignOperatorExpr>(e)
                var *at? = dyn_cast<UnaryOperatorExpr>(a->rhs)
                if acc != &null
                    && at != &null
                    && at->op_token.kind == TokenKind::OpAmp
                    && isa<AssignOperatorExpr>(at->operand)
                    && acc->_minted(a->lhs) {
                    return LowerSynth::_pure(at->operand, acc)
                }

                var *n? = dyn_cast<NamedIdentExpr>(a->lhs)
                var *v? = if (n != &null) => (dyn_cast_if_present<VariableDecl>(
                              n->resolved_decl,
                          ))
                          else => &null
                return acc != &null
                    && a->remake == REMAKE_DEAD
                    && v != &null
                    && v->starts_empty
                    && LowerSynth::_pure(a->rhs, acc)
            } default { // calls, assignment, if-expr, closures, ...
                return false
            }
        }
    }
}
