/// --- The Kairo Project ------------------------- Sema/Type/TypeUtil.k --- ///
///
/// Read-only queries over canonical types and decls that every typer
/// mixin needs and that belong to none of them. A component held by
/// value on ExprTyper; no state beyond the SemaContext handle.
///
///   Nothing here diagnoses, allocates, or writes a slot.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "vector"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    decl_extension_of,
    decl_fields,
    decl_generic_params,
    decl_instantiated_from,
    decl_is_imported,
    decl_is_instance,
    decl_methods,
    decl_name,
    decl_pattern,
    decl_requires_clause,
    decl_spec_kind,
    decl_type_owner,
    for_each_unwrapped_decl,
    param_is_type_pack,
    payload_enum_of,
    peel_ref,
}
import AST::ExprFacts
import AST::Kind::DeclKind::{
    DeclKind,
    to_string,
}
import AST::Kind::ExprKind::{
    ExprKind,
    to_string,
}
import AST::Kind::TypeKind::{
    TypeKind,
    to_string,
}
import AST::LangItems::{
    LangAttrs,
    WellKnownType,
    to_string,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BuiltinKind,
    BuiltinType,
    LaneQueryType,
    LaneVectorType,
    QUAL_ATOMIC,
    QUAL_CONST,
    QUAL_VOLATILE,
    QualifiedType,
    RecordType,
    builtin_for_token,
    builtin_info,
    canon_has_atomic,
    canon_has_const,
    canon_has_volatile,
    canon_quals,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    ConstraintExpr,
    ListLiteralExpr,
    TypeOfExpr,
    TypeTraitExpr,
    TypeTraitKind,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements
import AST::Node::Statements::IterYield
import AST::Node::Types
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::{
    ParamMode,
    param_mode_prefix,
}
import AST::ZeroSized::{
    ZstVerdict,
    zst_record_eligible,
    zst_verdict,
}
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceLocation::SourceLocation
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Sema::Check::FloatFold::float_shown
import Sema::Resolve::NameLookup::{
    NameLookup,
    SemaLookupResult,
}
import Sema::SemaContext::SemaContext
import Support::Ascii::{
    has_word,
    is_ident_char,
}
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::TokenKind::{
    TokenKind,
    is_annotation,
}

/// The pointer levels of a canonical type (TypeUtil::pointer_shape): how
/// many, whether the outermost is `unsafe`, and what is under the last.
pub struct PointerShape {
    var depth:        u32    = 0
    var outer_unsafe: bool   = false
    var leaf:         *Type? = null
}

/// The members a vector, set or map literal is built through when its
/// elements cannot be copied (TypeUtil::literal_build): the record's default
/// constructor, `reserve(n)` once, then one `add` per element: `push(e)`
/// on a Vector, `insert(e)` on a HashSet, `insert(k, v)` on a HashMap. `add`
/// takes each operand by value, so the element is moved into the container;
/// it is null when the record declares no such member (one that takes the
/// element `const` copies it) or no default constructor, and the literal
/// cannot be built. `reserve` is null when the record has none, and is then
/// left out.
pub struct LiteralBuild {
    var ctor:    *Decl? = null
    var reserve: *Decl? = null
    var add:     *Decl? = null
}

/// Every leaf of requires clause `e`, in clause order: the operands of
/// its `&&` / `and` tree, to any depth. A leaf is a `T impl I` / `T derives
/// B` ConstraintExpr or a value predicate; a null clause has none.
pub fn conjuncts(e: *Expr?, out: *[*Expr]) {
    if e == &null {
        return
    }

    var *b? = dyn_cast<BinaryOperatorExpr>(e)
    if b != &null
        && (b->op_token.kind == TokenKind::OpAmpAmp || b->op_token.kind == TokenKind::KwAnd) {
        conjuncts(b->lhs, out)
        conjuncts(b->rhs, out)
        return
    }

    out->push(e)
}

/// The `impl` / `derives` leaves of requires clause `e` (conjuncts), in
/// clause order. False when `e` also has a value predicate; those are
/// left out of `out`.
pub fn constraint_conjuncts(e: *Expr?, out: *[*ConstraintExpr]) -> bool {
    var leaves: [*Expr]
    conjuncts(e, &leaves)
    var only = true
    for var i: usize = 0; i < leaves.size(); ++i {
        var *c? = dyn_cast<ConstraintExpr>(leaves[i])
        if c == &null {
            only = false
            continue
        }

        out->push(c)
    }

    return only
}

/// The R051N notes of an R051E on `gp`, a generic parameter with no bound.
/// What reads like a bound and grants none is pointed at: a `gp impl I` of
/// the declaration's clause on one side of `||` or under `!` (only a
/// conjunct is a bound). None: the parameter, where the bound would go, its
/// note followed by `hint`.
pub fn note_no_bound(sc: *SemaContext, b: *DiagBuilder, gp: *Decl, const hint: string) {
    var pname = decl_name(gp, sc->ctx)
    var said  = false
    var *g?   = dyn_cast<Declarations::GenericParamDecl>(gp)
    if g != &null {
        var *req? = decl_requires_clause(g->owner)
        if req == &null {
            req = decl_requires_clause(NameLookup::representative(g->owner))
        }

        var leaves: [*Expr]
        conjuncts(req, &leaves)
        var negated = false
        for var i: usize = 0; i < leaves.size(); ++i {
            var *k? = _bound_under(leaves[i], unwrap!(g), 0, &negated)
            if k == &null {
                continue
            }

            var side = if (negated) => ("is under '!'") else => "is one side of '||'"
            b->note(
                DiagCode(DiagID::R051N),
                k->range.start,
                f"this bound of '{pname}' {side}, so the body cannot rely on it; only a conjunct of the 'requires' clause bounds '{pname}'",
            )->child_first(k->range)
            said = true
            break
        }
    }

    if !said {
        b->note(
            DiagCode(DiagID::R051N),
            gp->range.start,
            f"'{pname}' is declared with no bound{hint}",
        )->child_first(gp->range)
    }
}

/// R051E at `at` when `gp` has no bound at all, R025E when it has bounds and
/// none declares what `msg` asks for; the note points at the parameter,
/// where the fix goes.
pub fn report_needs_bound(sc:        *SemaContext,
                          at:        SourceRange,
                          gp:        *Decl,
                          bounded:   bool,
                          const msg: string) {
    var pname = decl_name(gp, sc->ctx)
    if bounded {
        var b = sc->diag->report(
            DiagID::R025E,
            at.start,
            f"{msg}; none of the bounds of '{pname}' does",
        )

        b.first(at)
        b.note(
            gp->range.start,
            f"'{pname}' is declared here; add the requirement to one of its interfaces, or bound it by one that declares it",
        )

        b.emit()
        return
    }

    var b = sc->diag->report(DiagID::R051E, at.start, msg.copy())
    b.first(at)
    note_no_bound(sc, &b, gp, "")
    b.emit()
}

/// `e` as it is written. The range of a text literal, and so of what begins
/// with one, starts at the quote: the prefix (`f`, `r`, `b`, or two of them)
/// is a word of its own that touches it.
pub fn written_range(sc: *SemaContext, e: *Expr) -> SourceRange {
    var sm:  *SourceManager = sc->ctx->sm
    var col                 = sm->get_line_col(e->range.start).column
    var line                = sm->get_full_line(e->range.start)
    if col == 0 || line.size() < col || line.data()[col - 1] != ('"' as u8) {
        return e->range
    }

    var n: usize = 0
    while n + 1 < col {
        var c     = line.data()[col - 2 - n]
        var lower = c | 0x20
        if lower != ('f' as u8) && lower != ('r' as u8) && lower != ('b' as u8) {
            if is_ident_char(c) {
                return e->range
            }

            break
        }

        n += 1
    }

    if n > 2 {
        return e->range
    }

    return SourceRange(e->range.start.retreat(n), e->range.end)
}

/// The fix-it that gives temporary `e` a name: `var tmp = <e>` on its own
/// line above the statement at `stmt_at` (the text returned, inserted there),
/// with `tmp` (`name`) written for `e` (written_range). `f`: the function
/// the statement is in. Empty when the statement does not start its line, where a line insert
/// would split the line's first statement, or no name is free.
pub fn bind_temp_edit(sc:          *SemaContext,
                      e:           *Expr,
                      stmt_at:     SourceLocation,
                      f:           *Declarations::FunctionDecl?,
                      @inout name: string) -> string {
    if !stmt_at.is_valid() {
        return ""
    }

    var sm:  *SourceManager = sc->ctx->sm
    var col                 = sm->get_line_col(stmt_at).column
    var line                = sm->get_full_line(stmt_at)
    if col == 0 || line.size() < col - 1 {
        return ""
    }

    var indent = ""
    for var i: usize = 0; i + 1 < col; ++i {
        var c = line.data()[i]
        if c != (' ' as u8) && c != ('\t' as u8) {
            return ""
        }

        indent.push(c)
    }

    name = _unused_local_name(sc, f, "tmp")
    if name.is_empty() {
        return ""
    }

    return f"var {name} = {sc->ctx->get_spelling(written_range(sc, e))}\n{indent}"
}

/// `base`, else `base2`, `base3`, ...: the first that the text of `f` never
/// names and no file-scope declaration takes, so a `var` of that name
/// inserted in the body neither clashes with nor shadows anything the body
/// reads. Empty when none of the first 99 is free.
priv fn _unused_local_name(sc:         *SemaContext,
                           f:          *Declarations::FunctionDecl?,
                           const base: string) -> string {
    var body = ""
    if f != &null {
        body = sc->ctx->get_spelling(f->range)
    }

    for var k: usize = 1; k < 100; ++k {
        var name: string = if (k == 1) => (base.copy()) else => f"{base}{k}"
        if has_word(body, name) {
            continue
        }

        if sc->tu != &null {
            var imm = sc->imm_table()->intern_ident_copy(name.copy())
            var r: SemaLookupResult = sc->lookup.unqualified(
                unwrap!(sc->tu),
                DeclName::ident(imm),
            )

            if r.found() {
                continue
            }
        }

        return name
    }

    return ""
}

/// The `g impl I` / `g derives B` in `e0` that sits under `||` or `!`
/// (`under`: 0 neither yet, 1 `||`, 2 `!`), or null; `negated` says which.
/// A conjunct's own `&&` is walked through; any other operator ends the
/// search, its operands are values, not bounds.
priv fn _bound_under(e0:             *Expr?,
                     g:              *Declarations::GenericParamDecl,
                     under:          u8,
                     @inout negated: bool) -> *Expr? {
    var *e? = ExprFacts::strip_parens(e0)
    if e == &null {
        return &null
    }

    var *k? = dyn_cast<ConstraintExpr>(e)
    if k != &null {
        if under != 0 && names_param(k->lhs, g) {
            negated = under == 2
            return e
        }

        return &null
    }

    var *u? = dyn_cast<UnaryOperatorExpr>(e)
    if u != &null
        && u->is_prefix()
        && (u->op_token.kind == TokenKind::OpExclaim || u->op_token.kind == TokenKind::KwNot) {
        var nu: u8 = if (under == 0) => (2) else => under
        return _bound_under(u->operand, g, nu, &negated)
    }

    var *bo? = dyn_cast<BinaryOperatorExpr>(e)
    if bo == &null {
        return &null
    }

    var bk       = bo->op_token.kind
    var next: u8 = under
    if bk == TokenKind::OpPipePipe || bk == TokenKind::KwOr {
        if under == 0 {
            next = 1
        }
    } else if bk != TokenKind::OpAmpAmp && bk != TokenKind::KwAnd {
        return &null
    }

    var *l? = _bound_under(bo->lhs, g, next, &negated)
    if l != &null {
        return l
    }

    return _bound_under(bo->rhs, g, next, &negated)
}

/// `e0`, an `eval if` condition, tests `g`: one of its operands under `!`,
/// `&&`, `||` and parentheses is `g impl I`, `typeof g == U`, or a call or
/// name with `g` among its generic arguments (`__builtin_is_same<g, U>()`).
pub fn eval_cond_tests_param(e0: *Expr?, g: *Declarations::GenericParamDecl) -> bool {
    var *e? = ExprFacts::strip_parens(e0)
    if e == &null {
        return false
    }

    var *k? = dyn_cast<ConstraintExpr>(e)
    if k != &null {
        return names_param(k->lhs, g)
    }

    var *u? = dyn_cast<UnaryOperatorExpr>(e)
    if u != &null {
        return eval_cond_tests_param(u->operand, g)
    }

    var *bo? = dyn_cast<BinaryOperatorExpr>(e)
    if bo != &null {
        if bo->type_cmp_lhs != &null {
            return type_is_param(bo->type_cmp_lhs, g) || type_is_param(bo->type_cmp_rhs, g)
        }

        return eval_cond_tests_param(bo->lhs, g) || eval_cond_tests_param(bo->rhs, g)
    }

    var *x?    = e
    var *call? = dyn_cast<CallExpr>(e)
    if call != &null {
        x = ExprFacts::strip_parens(call->callee)
    }

    var *ch? = dyn_cast_if_present<ChainExpr>(x)
    if ch != &null && ch->steps.size() > 0 {
        var *st = ch->steps.get(ch->steps.size() - 1)
        for var i: usize = 0; i < st->generic_args.size(); ++i {
            if type_is_param(st->generic_args.get(i)->ty, g) {
                return true
            }
        }

        return false
    }

    var *id? = dyn_cast_if_present<NamedIdentExpr>(x)
    if id == &null {
        return false
    }

    for var i: usize = 0; i < id->generic_args.size(); ++i {
        if type_is_param(id->generic_args.get(i)->ty, g) {
            return true
        }
    }

    return false
}

/// `e` is the bare name of generic parameter `g` (`T` in `T impl I`), by
/// position and owner: a redeclaration's `T` is another node.
pub fn names_param(e: *Expr?, g: *Declarations::GenericParamDecl) -> bool {
    var *id? = dyn_cast_if_present<NamedIdentExpr>(ExprFacts::strip_parens(e))
    if id == &null {
        return false
    }

    var *d? = dyn_cast_if_present<Declarations::GenericParamDecl>(
        id->resolved_decl,
    )

    return d != &null
        && d->index == g->index
        && NameLookup::representative(d->owner) == NameLookup::representative(
            g->owner,
        )
}

/// `t` is generic parameter `g` itself, by position and owner.
pub fn type_is_param(t: *Type?, g: *Declarations::GenericParamDecl) -> bool {
    if t == &null {
        return false
    }

    var *c? = canon_unqual(
        if (t->canonical != &null) => (t->canonical) else => t,
    )

    var *gt? = dyn_cast_if_present<Types::GenericParamType>(c)
    return gt != &null
        && gt->param_index == g->index
        && NameLookup::representative(gt->owner) == NameLookup::representative(
            g->owner,
        )
}

/// Says where a record is declared, for a spelling that has to tell two
/// records of one name apart. Debug info is one: a debugger joins a type's
/// declaration in one unit to its definition in another by name.
pub class RecordPaths {
    fn RecordPaths(self) = default

    virtual fn op finally(self) { }

    /// What goes in front of `d`'s name, its `::` included, or "".
    virtual fn prefix(self, d: *Decl?) -> string {
        return ""
    }
}

/// The modules and records a record is declared in, as str_apart spells a
/// record whose name stands for two records in one message.
class ScopePaths derives RecordPaths {
    var tu: *TypeUtil

    fn ScopePaths(self, tu: *TypeUtil) {
        self.tu = tu
    }

    override fn prefix(self, d: *Decl?) -> string {
        return self.tu->scope_prefix(d)
    }
}

/// The atomic a place of the canonical type `t` is, or is an array of at any
/// depth; null for any other type.
pub fn atomic_part(t: *Type?) -> *Type? {
    var *c? = t
    while c != &null && !canon_has_atomic(c) {
        var *a? = dyn_cast_if_present<Types::FixedArrayType>(canon_unqual(c))
        c = if (a != &null) => (a->element) else => &null
    }

    return c
}

/// A place of the canonical type `t` is an atomic, or an array of them at any
/// depth: nothing copies it, whatever its T is read as.
pub fn holds_atomic(t: *Type?) -> bool {
    return atomic_part(t) != &null
}

pub class TypeUtil {
    pub var sc: *SemaContext = unset_ptr<SemaContext>()
    /// When set, str() spells every record with the path `paths` gives it
    /// (`left::Circle`, `[left::Circle]`). Null for a diagnostic, which
    /// prints a name as it is written.
    pub var paths: *RecordPaths? = null
    /// Set by str_plain: no imported alias, only the type's own spelling.
    priv var _plain: bool = false
    /// Set by addr_name on a function type: `fn(i32)`, as a field's own text
    /// has it, not a diagnostic's `fn (i32)`
    priv var _closed_fn: bool = false

    fn TypeUtil(self) { }

    pub fn TypeUtil(self, sc: *SemaContext) {
        self.sc = sc
    }

    /// # builtins

    fn builtin(self, b: BuiltinKind) -> *Type? {
        return self.sc->builtin(b)
    }

    /// COUNT when `t` is not a builtin.
    pub fn kind_of(self, t: *Type?) -> BuiltinKind {
        var *u? = canon_unqual(t)
        if u == &null || !isa<BuiltinType>(u) {
            return BuiltinKind::COUNT
        }

        return cast<BuiltinType>(u)->builtin
    }

    fn is_builtin(self, t: *Type?, b: BuiltinKind) -> bool {
        return self.kind_of(t) == b
    }

    pub fn is_void(self, t: *Type?) -> bool {
        return self.is_builtin(t, BuiltinKind::Void)
    }

    fn is_bool(self, t: *Type?) -> bool {
        return self.is_builtin(t, BuiltinKind::Bool)
    }

    fn is_never(self, t: *Type?) -> bool {
        return self.is_builtin(t, BuiltinKind::Never)
    }

    pub fn is_integer(self, t: *Type?) -> bool {
        var k = self.kind_of(t)
        if k == BuiltinKind::COUNT {
            return false
        }

        return builtin_info(k)->is_integer()
    }

    pub fn is_float(self, t: *Type?) -> bool {
        var k = self.kind_of(t)
        if k == BuiltinKind::COUNT {
            return false
        }

        return builtin_info(k)->is_float()
    }

    /// An element of type `t` is a number or `bool`: trivial to build and
    /// to destroy, so a store builds one in storage left unset.
    fn built_by_store(self, t: *Type?) -> bool {
        return self.is_integer(t) || self.is_float(t) || self.is_bool(t)
    }

    fn is_numeric(self, t: *Type) -> bool {
        return self.is_integer(t) || self.is_float(t)
    }

    fn is_signed_int(self, t: *Type?) -> bool {
        var k = self.kind_of(t)
        if k == BuiltinKind::COUNT {
            return false
        }

        return builtin_info(k)->is_integer() && builtin_info(k)->is_signed()
    }

    /// Width of an integer builtin, target width for usize/isize, 0 otherwise.
    fn int_bits(self, t: *Type) -> usize {
        if !self.is_integer(t) {
            return 0
        }

        return t->size_bits as usize // an integer builtin's width, <= 128
    }

    /// # structural shapes
    ///
    /// Cv is not shape. Every query here answers for the unqualified type; a
    /// caller that wants the qualifier asks quals().

    pub fn pointee(self, t: *Type?) -> *Type? {
        var *u? = canon_unqual(t)
        if u == &null || !isa<Types::PointerType>(u) {
            return &null
        }

        return cast<Types::PointerType>(u)->pointee
    }

    /// C++'s `std::nullptr_t`, the type of an imported `nullptr` and so of
    /// `&null` passed to C++ (one node in the store, however it is reached).
    fn nullptr_t_type(self) -> *Type {
        return self.sc->types->nullptr_t()
    }

    pub fn is_nullptr_t(self, t: *Type?) -> bool {
        var *u? = canon_unqual(t)
        return u != &null && isa<Types::OpaqueFFIType>(u) && u == self.nullptr_t_type()
    }

    /// Two unqualified canonicals are one type: the same node, or two
    /// opaques for one C++ type (`::MP` and `int ::S::*`,
    /// CanonicalTypeStore::unaliased).
    pub fn same_unqual(self, a: *Type?, b: *Type?) -> bool {
        if a == b {
            return true
        }

        if a == &null || b == &null {
            return false
        }

        return self.sc->types->unaliased(a, false) == self.sc->types->unaliased(
            b,
            false,
        )
    }

    /// Requires PointerType::is_unsafe_ptr on canonical nodes (see spec).
    pub fn is_unsafe_ptr(self, t: *Type?) -> bool {
        var *u? = canon_unqual(t)
        if u == &null || !isa<Types::PointerType>(u) {
            return false
        }

        return cast<Types::PointerType>(u)->is_unsafe_ptr
    }

    /// # C++ type identity

    /// target.pointer_width, never a literal. 0 (a hand-built invocation)
    /// reads as 64: the fallback SemaContext gives the store, so the two
    /// cannot disagree about what `usize` is.
    pub fn pointer_width(self) -> usize {
        var *ci = self.sc->ctx->ci
        if is_null_addr(ci) || ci->target.pointer_width == 0 {
            return 64
        }

        return ci->target.pointer_width
    }

    /// target.usize_is_fixed (`sgn` false) / isize_is_fixed (`sgn` true). A
    /// hand-built invocation never filled them and keeps the default (true),
    /// matching pointer_width's "treat unfilled as the 64-bit host".
    pub fn size_is_fixed(self, sgn: bool) -> bool {
        var *ci = self.sc->ctx->ci
        if is_null_addr(ci) {
            return true
        }

        return if (sgn) => (ci->target.isize_is_fixed) else => ci->target.usize_is_fixed
    }

    /// The canonical `t` as the backend types it: `usize` / `isize` become
    /// the fixed-width integer of the pointer width, anything else is
    /// itself. Only where the target says size_t / ptrdiff_t IS that
    /// integer (size_is_fixed): `usize` is spelled `decltype(sizeof(0))`,
    /// and on Darwin that is `unsigned long` beside a `long long` u64, two
    /// C++ types.
    pub fn cxx_lowered(self, t: *Type?) -> *Type? {
        if !isa_and_present<BuiltinType>(t) {
            return t
        }

        var k = cast<BuiltinType>(unwrap!(t))->builtin
        if k != BuiltinKind::USize && k != BuiltinKind::ISize {
            return t
        }

        var sgn = k == BuiltinKind::ISize
        if !self.size_is_fixed(sgn) {
            return t
        }

        var pw    = self.pointer_width()
        var fixed = BuiltinKind::COUNT
        if pw == 16 {
            fixed = if (sgn) => (BuiltinKind::I16) else => BuiltinKind::U16
        }

        if pw == 32 {
            fixed = if (sgn) => (BuiltinKind::I32) else => BuiltinKind::U32
        }

        if pw == 64 {
            fixed = if (sgn) => (BuiltinKind::I64) else => BuiltinKind::U64
        }

        if fixed == BuiltinKind::COUNT {
            return t
        }

        var *ft? = self.builtin(fixed)
        return if (ft != &null) => (ft) else => t
    }

    /// The canonicals `a` and `b` are one C++ type: equal, or types that
    /// differ only in pointer safety (`*T` and `unsafe *T` are both `T*`,
    /// safety is a Kairo-only fact), compared level by level with the
    /// qualifiers at each level: `*const B` is `const B*`, another type.
    /// The walk goes through pointees, referees, a nullable's inner type, a
    /// function type's parameters and result, array and tuple elements and a
    /// generic record's arguments: `V<*P>` and
    /// `V<unsafe *P>` are one class `V<P*>`, `[*P]` and `[unsafe *P]` one
    /// vector. `*T?` is a Null in C++, never a `T*`, so it stays apart from
    /// `*T`. Top-level qualifiers count; a caller comparing parameters strips
    /// them first (a parameter's own `const` is no part of a C++ signature,
    /// `self`'s is).
    ///
    /// `fold_sizes` also counts `usize` / `isize` as their cxx_lowered
    /// integer, at every level: the question "one C++ function on this
    /// target" (R052E). Without it `usize` and `u64` stay two types: the
    /// question "the same Kairo parameter but for pointer safety" the
    /// near-miss checks ask (SC278W, SC001W), where `usize` for `u64` is a
    /// real difference and no fix-it of theirs rewrites it.
    pub fn cxx_same(self, a_in: *Type?, b_in: *Type?, fold_sizes: bool) -> bool {
        var *a? = a_in
        var *b? = b_in
        if a == &null || b == &null {
            return false
        }

        if a == b {
            return true
        }

        if fold_sizes && self.cxx_lowered(a) == self.cxx_lowered(b) {
            return true
        }

        if canon_quals(a) != canon_quals(b) {
            return false
        }

        var *ua? = canon_unqual(a)
        var *ub? = canon_unqual(b)
        if ua == &null || ub == &null || ua->kind != ub->kind {
            return false
        }

        if isa<Types::PointerType>(ua) {
            var *pa = cast<Types::PointerType>(ua)
            var *pb = cast<Types::PointerType>(ub)
            return self.cxx_same(
                self._canon(pa->pointee),
                self._canon(pb->pointee),
                fold_sizes,
            )
        }

        if isa<Types::CXXLValueRefType>(ua) {
            return self.cxx_same(
                self._canon(cast<Types::CXXLValueRefType>(ua)->referee),
                self._canon(cast<Types::CXXLValueRefType>(ub)->referee),
                fold_sizes,
            )
        }

        if isa<Types::CXXRValueRefType>(ua) {
            return self.cxx_same(
                self._canon(cast<Types::CXXRValueRefType>(ua)->referee),
                self._canon(cast<Types::CXXRValueRefType>(ub)->referee),
                fold_sizes,
            )
        }

        if isa<Types::FunctionPointerType>(ua) {
            return self._cxx_same_fn(
                cast<Types::FunctionPointerType>(ua),
                cast<Types::FunctionPointerType>(ub),
                fold_sizes,
            )
        }

        if isa<Types::NullableType>(ua) {
            return self.cxx_same(
                self._canon(cast<Types::NullableType>(ua)->inner),
                self._canon(cast<Types::NullableType>(ub)->inner),
                fold_sizes,
            )
        }

        if isa<Types::FixedArrayType>(ua) {
            var *fa = cast<Types::FixedArrayType>(ua)
            var *fb = cast<Types::FixedArrayType>(ub)
            if fa->is_incomplete != fb->is_incomplete
                || fa->runtime_extent != fb->runtime_extent
                || fa->size_bits != fb->size_bits
                || fa->extent_param != fb->extent_param {
                return false
            }

            return self.cxx_same(
                self._canon(fa->element),
                self._canon(fb->element),
                fold_sizes,
            )
        }

        if isa<Types::TupleType>(ua) {
            return self._cxx_same_list(
                cast<Types::TupleType>(ua)->elements,
                cast<Types::TupleType>(ub)->elements,
                fold_sizes,
            )
        }

        if isa<RecordType>(ua) {
            var *ra = cast<RecordType>(ua)
            var *rb = cast<RecordType>(ub)
            // An explicit specialization's pattern is its primary too
            // (instantiated_from), so `V<*P>` written as `class <> V<*P>`
            // is still the C++ class `V<P*>` an instance `V<unsafe *P>` names.
            if ra->args.size() == 0
                || NameLookup::representative(decl_pattern(ra->decl)) != NameLookup::representative(
                    decl_pattern(rb->decl),
                ) {
                return false
            }

            if ra->outer != rb->outer && !self.cxx_same(ra->outer, rb->outer, fold_sizes) {
                return false
            }

            return self._cxx_same_list(ra->args, rb->args, fold_sizes)
        }

        return false
    }

    /// R052E at `b`, its note at `a`: two declarations Kairo keeps apart
    /// whose types are one C++ type (cxx_same), so the backend would get
    /// one declaration twice and report a redefinition against code nobody
    /// wrote. `b` is poisoned so nothing downstream reaches it.
    pub fn report_cxx_twin(self, a: *Decl, b: *Decl, const msg: string, const note: string) {
        self.sc->diag->report(DiagID::R052E, b->range.start, msg.copy()).first(
            b->range,
        )->note(DiagCode(DiagID::R052N), a->range.start, note)->child_first(
            a->range,
        )->emit()
        b->poison()
    }

    /// `t`'s canonical, or `t` when it has none yet (a pointee or an
    /// argument of a canonical can be its own canonical).
    priv fn _canon(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        return if (t->canonical != &null) => (t->canonical) else => t
    }

    /// cxx_same over two argument or element lists, position by position.
    priv fn _cxx_same_list(self,
                           const a:    FrozenList<*Type>,
                           const b:    FrozenList<*Type>,
                           fold_sizes: bool) -> bool {
        if a.size() != b.size() {
            return false
        }

        for var i: usize = 0; i < a.size(); ++i {
            if !self.cxx_same(self._canon(a[i]), self._canon(b[i]), fold_sizes) {
                return false
            }
        }

        return true
    }

    /// cxx_same over two function types: everything the canonical key holds
    /// besides the parameter, result and panic types is equal.
    priv fn _cxx_same_fn(self,
                         a:          *Types::FunctionPointerType,
                         b:          *Types::FunctionPointerType,
                         fold_sizes: bool) -> bool {
        if a->is_raw != b->is_raw
            || a->call_conv != b->call_conv
            || a->is_noexcept != b->is_noexcept
            || a->canon_panics != b->canon_panics
            || a->modes.size() != b->modes.size() {
            return false
        }

        for var i: usize = 0; i < a->modes.size(); ++i {
            if a->modes[i] != b->modes[i] {
                return false
            }
        }

        if a->return_type != b->return_type
            && !self.cxx_same(
                self._canon(a->return_type),
                self._canon(b->return_type),
                fold_sizes,
            ) {
            return false
        }

        return self._cxx_same_list(a->params, b->params, fold_sizes)
            && self._cxx_same_list(a->panic_set, b->panic_set, fold_sizes)
    }

    /// The binder rule of what a generator yields (`y`, the `T` of
    /// `Yield<T>`): Pointer for `*T`, UnsafePointer for `unsafe *T`, Value
    /// for anything else (a nullable pointer `*T?` included).
    fn iter_yield_of(self, y: *Type) -> IterYield {
        if self.pointee(y) == &null {
            return IterYield::Value
        }

        return if (self.is_unsafe_ptr(y)) => (IterYield::UnsafePointer) else => IterYield::Pointer
    }

    /// `n` is a loop over a generator value (a call of a `-> yield *T`
    /// function, a `Yield<*T>`) whose one binder is a safe pointer binder
    /// (`*x`, `const *x`, no ascription): the binder is the pointer the
    /// generator yielded, as `for *x` over an `op in -> yield *T` is, not
    /// the address of the generator's own slot. `elem` is the loop's
    /// element, the yielded pointer type. A plain `x` there is the pointer
    /// value itself.
    fn for_binds_yielded_pointer(self, n: *Statements::RangedForStmt?, elem: *Type?) -> bool {
        if n == &null
            || n->iter_kind != Statements::IterKind::User
            || n->iter_op != &null
            || n->bindings.size() != 1
            || elem == &null {
            return false
        }

        var *b = n->bindings.get(0)
        if is_null_addr(b)
            || b->is_discard
            || b->type_ != &null
            || !b->shorthand.has(Statements::BindingShorthand::Pointer)
            || b->shorthand.has(Statements::BindingShorthand::Unsafe)
            || b->shorthand.has(Statements::BindingShorthand::Nullable) {
            return false
        }

        return self.iter_yield_of(elem) == IterYield::Pointer
    }

    /// Binder `i` of `n` could not be a `*x` over a record's `op in`
    /// (StmtTyping::_iter_yield_rule): what it binds is read-only (the const
    /// form, a `*const T`) or, in a tuple yield, a value element. A loop
    /// over a mutable object that read through `op in (const self)` would
    /// take `op in (self)` with a `*x` binder, so that form decides.
    fn pointer_binder_refused(self, n: *Statements::RangedForStmt, i: usize) -> bool {
        var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(n->iter_op)
        if f == &null || n->iter_elem == &null {
            return false
        }

        if f->is_const() && !self.const_iterable(n) {
            var *g? = self.iteration_form(unwrap!(n->iterable)->type_, false)
            if g == &null {
                return true
            }

            var *y? = self.fn_yielded(g)
            if y == &null {
                return true
            }

            if self.is_tuple(y) {
                var gforms = self.fn_iter_yield_elems(g)
                var gelems = self.tuple_elems(y)
                if i >= gforms.size() || i >= gelems.size() || gforms[i] != IterYield::Pointer {
                    return true
                }

                return canon_has_const(self.pointee(gelems[i]))
            }

            if self.fn_iter_yield(g) != IterYield::Pointer {
                return true
            }

            return canon_has_const(self.pointee(y))
        }

        var *pt? = n->iter_elem
        if n->iter_yield == IterYield::Tuple {
            var forms = self.fn_iter_yield_elems(
                dyn_cast_if_present<Declarations::FunctionDecl>(
                    self.pattern_of(n->iter_op),
                ),
            )

            var elems = self.tuple_elems(n->iter_elem)
            if i >= forms.size() || i >= elems.size() {
                return false
            }

            if forms[i] == IterYield::Value {
                return true
            }

            pt = elems[i]
        } else if n->iter_yield != IterYield::Pointer {
            return false
        }

        return f->is_const() || canon_has_const(self.pointee(pt))
    }

    /// A `*x` binder keeps loop `n` on the `op in (const self)` it
    /// resolved to: the iterable is const, or its type declares no
    /// `op in (self)`.
    fn const_form_kept(self, n: *Statements::RangedForStmt) -> bool {
        var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(n->iter_op)
        if f == &null || !f->is_const() {
            return false
        }

        return self.const_iterable(n) || self.iteration_form(unwrap!(n->iterable)->type_, false) == &null
    }

    /// `n`'s iterable is const to its `op in` (a const binding or
    /// parameter, a field through `const self`, a `const T&`).
    fn const_iterable(self, n: *Statements::RangedForStmt) -> bool {
        if n->iterable == &null || unwrap!(n->iterable)->type_ == &null {
            return false
        }

        var *o? = unwrap!(n->iterable)->type_
        if isa_and_present<Types::CXXLValueRefType>(o) {
            o = cast<Types::CXXLValueRefType>(unwrap!(o))->referee
        } else if isa_and_present<Types::CXXRValueRefType>(o) {
            o = cast<Types::CXXRValueRefType>(unwrap!(o))->referee
        }

        return self.has_const(o)
    }

    /// The binder rule `f` declares: iter_yield_of its written `Yield<T>`'s
    /// `T`, read off the declaration, never an instance's substitution (a
    /// `-> yield T` over `T = *P` yields values), or Free when `f` does
    /// not return a `Yield<T>`. A tuple with a pointer element is Tuple
    /// (fn_iter_yield_elems has each element's rule); a tuple of values
    /// is Value.
    fn fn_iter_yield(self, f: *Declarations::FunctionDecl?) -> IterYield {
        var *y? = self._fn_yielded(f)
        if y == &null {
            return IterYield::Free
        }

        if self.is_tuple(y) {
            var elems = self.tuple_elems(y)
            for var i: usize = 0; i < elems.size(); ++i {
                if self.iter_yield_of(elems[i]) != IterYield::Value {
                    return IterYield::Tuple
                }
            }

            return IterYield::Value
        }

        return self.iter_yield_of(y)
    }

    /// The rule of each element of the tuple `f` declares it yields, in
    /// element order, read off the declaration as fn_iter_yield; empty
    /// when `f` does not yield a tuple.
    fn fn_iter_yield_elems(self, f: *Declarations::FunctionDecl?) -> [IterYield] {
        var out: [IterYield]
        var *y?              = self._fn_yielded(f)
        if y == &null || !self.is_tuple(y) {
            return out
        }

        var elems = self.tuple_elems(y)
        for var i: usize = 0; i < elems.size(); ++i {
            out.push(self.iter_yield_of(elems[i]))
        }

        return out
    }

    /// The iteration form (`op in (self)` with `want_const` false,
    /// `op in (const self)` with it true) the record `t` declares, read
    /// off its pattern; null when it declares none.
    fn iteration_form(self, t: *Type?, want_const: bool) -> *Declarations::FunctionDecl? {
        var *rd? = self.record_decl(self.strip_nullable(self.as_value(t)))
        if rd == &null {
            return &null
        }

        var *dc? = NameLookup::context_of(
            self.pattern_of(NameLookup::representative(rd)),
        )

        if dc == &null {
            return &null
        }

        var *cell? = dc->lookup_symbol(
            DeclName::op_name(TokenKind::KwIn, TokenKind::TkUnknown),
        )

        if cell == &null {
            return &null
        }

        for var i: usize = 0; i < cell->size(); ++i {
            var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
                cell->get(i),
            )

            if f != &null && f->is_const() == want_const && OperatorFacts::is_iteration(f) {
                return f
            }
        }

        return &null
    }

    /// The `T` of the `Yield<T>` `f` is written to return, or null.
    fn fn_yielded(self, f: *Declarations::FunctionDecl) -> *Type? {
        return self._fn_yielded(f)
    }

    /// The `T` of the `Yield<T>` `f` is written to return, or null.
    priv fn _fn_yielded(self, f: *Declarations::FunctionDecl?) -> *Type? {
        if f == &null || f->return_type == &null || unwrap!(f->return_type)->canonical == &null {
            return &null
        }

        var *rt? = unwrap!(f->return_type)->canonical
        if !self.is_lang(rt, WellKnownType::Yield) {
            return &null
        }

        var args = self.record_args(rt)
        if args.size() == 0 {
            return &null
        }

        return args[0]
    }

    pub fn nullable_inner(self, t: *Type?) -> *Type? {
        var *u? = canon_unqual(t)
        if u == &null || !isa<Types::NullableType>(u) {
            return &null
        }

        return cast<Types::NullableType>(u)->inner
    }

    /// `T?` -> `T`, `T` -> `T`.
    pub fn strip_nullable(self, t: *Type?) -> *Type? {
        var *i? = self.nullable_inner(t)
        return if (i != &null) => (i) else => t
    }

    /// `T?` -> `T`, `(T?)?` -> `T`, every level; a non-nullable is itself.
    /// The type whose transfer a nullable's transfer is: a present `T?`
    /// copies or moves its payload as a `T` does.
    pub fn strip_nullables(self, t: *Type?) -> *Type? {
        return Types::strip_nullables(t)
    }

    /// `t`'s pointer levels, each pointee read canonical and unqualified:
    /// `unsafe **i32` is {2, true, i32}, a non-pointer {0, false, `t}`. What
    /// a pointer shorthand (`var *y = e`, Compiler/Spec/Nullables.md#declaration-shorthands) states, so its
    /// check and its lint count the same stars.
    fn pointer_shape(self, t: *Type?) -> PointerShape {
        var out = PointerShape{}
        var *p? = t
        while p != &null && isa<Types::PointerType>(p) {
            if out.depth == 0 {
                out.outer_unsafe = cast<Types::PointerType>(p)->is_unsafe_ptr
            }

            out.depth += 1
            p = unwrap!(canon_unqual(cast<Types::PointerType>(p)->pointee))
        }

        out.leaf = p
        return out
    }

    /// Whether `a === b` compares POINTEES (Compiler/Spec/Nullables.md#identity): when a
    /// nullable operand holds a pointer, `==` would compare addresses, and
    /// `===` goes one level down. Asked by OperatorTyping, which types the
    /// compare, and CoalesceLowering, which builds it: one rule for both.
    fn identity_derefs(self, a: *Type, b: *Type) -> bool {
        var *an? = self.nullable_inner(self.as_value(a))
        var *bn? = self.nullable_inner(self.as_value(b))
        if an != &null && self.pointee(an) != &null {
            return true
        }

        return bn != &null && self.pointee(bn) != &null
    }

    /// A type read as a VALUE: a C++ reference is its referee ([expr.type]/1,
    /// the lvalue-to-rvalue read), and top-level cv is gone. What every
    /// operator classification wants; Conversion::implicit already does the
    /// same on its own path.
    pub fn as_value(self, t: *Type?) -> *Type? {
        return canon_unqual(peel_ref(t))
    }

    /// The object a value of type `t` is: canonical, through a C++
    /// reference, unqualified.
    pub fn object_of(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        var *c? = canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )

        if c == &null {
            return &null
        }

        if isa<Types::CXXLValueRefType>(c) {
            return canon_unqual(cast<Types::CXXLValueRefType>(c)->referee)
        }

        if isa<Types::CXXRValueRefType>(c) {
            return canon_unqual(cast<Types::CXXRValueRefType>(c)->referee)
        }

        return c
    }

    /// The type of the object `obj.m(...)` / `p->m(...)` runs on; null when
    /// `callee` is no such chain or the object's type is not resolved.
    pub fn receiver_type(self, callee: *Expr?) -> *Type? {
        var *ch? = dyn_cast_if_present<ChainExpr>(self.strip_parens(callee))
        if ch == &null || ch->steps.size() == 0 || ch->base == &null {
            return &null
        }

        var n         = ch->steps.size()
        var t: *Type? = unwrap!(ch->base)->type_
        if n >= 2 {
            t = ch->steps.get(n - 2)->resolved_type
        }

        if t == &null || t->canonical == &null {
            return &null
        }

        var k = ch->steps.get(n - 1)->access_kind
        if k == ChainExpr::AccessKind::Arrow || k == ChainExpr::AccessKind::QuestionArrow {
            return self.pointee(t->canonical)
        }

        return t
    }

    /// The concrete type of x in a chain `x.copy` / `p->copy` whose last
    /// step is bound to the Copyable lang item's `copy`; null for any other
    /// chain and for a dependent x, whose `copy` is a bound's. Such a chain
    /// with no call names x's copy constructor, which is no value:
    /// ConformanceChecking reports it (SC001E), so the typer's callable
    /// check leaves it alone.
    pub fn lang_copy_receiver(self, ch: *ChainExpr?) -> *Type? {
        if ch == &null || ch->is_poisoned() || ch->steps.size() == 0 {
            return &null
        }

        var k   = ch->steps.size()
        var *st = ch->steps.get(k - 1)
        if st->access_kind == ChainExpr::AccessKind::ColonColon {
            return &null
        }

        var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
            st->resolved_decl,
        )

        if f == &null || !f->is_method() || f->semantic_dc == &null {
            return &null
        }

        var *home? = (unwrap!(f->semantic_dc))->owner_decl()
        if home == &null
            || !isa<Declarations::InterfaceDecl>(home)
            || is_null_addr(self.sc->well_known) {
            return &null
        }

        var *ld? = self.sc->well_known->get(WellKnownType::Copyable)
        if ld == &null || NameLookup::representative(home) != NameLookup::representative(ld) {
            return &null
        }

        var *rt? = if (k == 1) => (if (ch->base != &null) => (unwrap!(ch->base)->type_) else => &null)
                         else => ch->steps.get(k - 2)->resolved_type
        if rt == &null {
            return &null
        }

        var *x? = self.object_of(rt)
        if x != &null && st->access_kind == ChainExpr::AccessKind::Arrow {
            x = self.object_of(self.pointee(x))
        }

        if x == &null
            || isa<Types::GenericParamType>(x)
            || isa<AssocType>(x)
            || x->is_dependent()
            || x->is_instantiation_dependent() {
            return &null
        }

        return x
    }

    pub fn record_decl(self, t: *Type?) -> *Decl? {
        var *u? = canon_unqual(t)
        if u == &null || !isa<RecordType>(u) {
            return &null
        }

        return cast<RecordType>(u)->decl
    }

    /// The record an `extend` extends, its pattern for a generic one; null
    /// when the target is no record (or did not resolve).
    pub fn extended_record(self, ext: *Declarations::ExtensionDecl?) -> *Decl? {
        if ext == &null {
            return &null
        }

        var *t? = ext->target
        if t == &null || t->canonical == &null {
            return &null
        }

        return self.pattern_of(self.record_decl(t->canonical))
    }

    /// The interfaces a bounded generic parameter `t` promises, as their
    /// canonical instances (`T impl Same`, `T impl Container<U>`), or none
    /// when `t` is not a bare parameter or has no interface bound. The
    /// parameter half of Substitution::bound_ifaces, which every reader
    /// goes through: an associated type's bounds need its base substituted
    /// in, which this layer cannot do.
    fn bound_ifaces(self, t: *Type?) -> [*Type] {
        var out: [*Type]
        var *c?          = canon_unqual(t)
        if c == &null || !isa<Types::GenericParamType>(c) {
            return out
        }

        self._declared_ifaces(cast<Types::GenericParamType>(c), &out)
        self.append_clause_ifaces(c, &out)
        return out
    }

    /// bound_ifaces' half from the bound table: what `g`'s own
    /// declaration promised.
    priv fn _declared_ifaces(self, g: *Types::GenericParamType, @inout out: [*Type]) {
        var it = self.sc->bounds.find((if (g->owner != null) => (unwrap!(g->owner) as usize) else => (0 as usize)) as u64)
        if it == self.sc->bounds.end() {
            return
        }

        var *_set = &it->second
        for var i: usize = 0; i < _set->impl_constraints.size(); ++i {
            var *k   = _set->impl_constraints[i]
            var *id? = dyn_cast<NamedIdentExpr>(k->lhs)
            if id == &null {
                continue
            }

            var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(
                id->resolved_decl,
            )

            if gp == &null || gp->index != g->param_index {
                continue
            }

            if NameLookup::representative(gp->owner) != NameLookup::representative(
                g->owner,
            ) {
                continue
            }

            if is_null_addr(k->rhs) || k->rhs->canonical == &null {
                continue
            }

            out.push(unwrap!(canon_unqual(k->rhs->canonical)))
        }
    }

    /// The bases a generic parameter `t`'s `derives` bounds promise
    /// (`X derives Mixin<X>`), as canonicals, in clause order; none when
    /// `t` is not a bare parameter. bound_ifaces' twin over the other half
    /// of the bound table: what lets a CRTP base cast itself down to X.
    fn bound_bases(self, t: *Type) -> [*Type] {
        var out: [*Type]
        var *c?          = canon_unqual(t)
        if c == &null || !isa<Types::GenericParamType>(c) {
            return out
        }

        var *g = cast<Types::GenericParamType>(c)
        var it = self.sc->bounds.find((if (g->owner != null) => (unwrap!(g->owner) as usize) else => (0 as usize)) as u64)
        if it == self.sc->bounds.end() {
            return out
        }

        var *_set = &it->second
        for var i: usize = 0; i < _set->derives_constraints.size(); ++i {
            var *k   = _set->derives_constraints[i]
            var *id? = dyn_cast<NamedIdentExpr>(k->lhs)
            if id == &null {
                continue
            }

            var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(
                id->resolved_decl,
            )

            if gp == &null || gp->index != g->param_index {
                continue
            }

            if NameLookup::representative(gp->owner) != NameLookup::representative(
                g->owner,
            ) {
                continue
            }

            if is_null_addr(k->rhs) || k->rhs->canonical == &null {
                continue
            }

            out.push(unwrap!(canon_unqual(k->rhs->canonical)))
        }

        return out
    }

    /// # bounds a body's clauses add

    /// The `impl` conjuncts `f`'s body may rely on that the bound table
    /// does not file under the owner of what they constrain: those of `f`'s
    /// `requires`, of the functions it is nested in, and of the extension
    /// or record it is written in, except a conjunct on a parameter of the
    /// clause's own declaration (the table has that one under it). So a
    /// member's `requires T impl I` on its record's T, and any conjunct on
    /// an associated type (`J::Item impl Eq`), give I's members in the
    /// body, as `<T impl I>` does; C++ drops the member from an instance
    /// that does not meet its clause (Speller::member_requires), so the
    /// body is never instantiated where they do not hold.
    fn body_clauses(self, f: *Declarations::FunctionDecl) -> [*ConstraintExpr] {
        var out: [*ConstraintExpr]
        var d:   *Decl?            = f
        var n:   u32               = 0
        while d != &null && n < 64 {
            n += 1
            self._clause_extras(d, &out)
            if d->lexical_dc == &null {
                break
            }

            d = unwrap!(d->lexical_dc)->owner_decl()
        }

        return out
    }

    /// Make `f`'s body_clauses the ones in force (SemaContext::clause_bounds)
    /// and return those they replace, for leave_body. A body typed on demand
    /// in the middle of another one sees its own clauses only.
    fn enter_body(self, f: *Declarations::FunctionDecl) -> [*ConstraintExpr] {
        var saved = self.sc->clause_bounds.copy()
        self.sc->clause_bounds = self.body_clauses(f)
        return saved
    }

    fn leave_body(self, const saved: [*ConstraintExpr]) {
        self.sc->clause_bounds = saved.copy()
    }

    /// The taken branch of `eval if cond` is instantiated only where the
    /// test holds, so each `P impl I` conjunct of `cond` bounds P inside it,
    /// as a declared bound would: add them to the clauses in force. A test
    /// under `||` or `!` promises nothing, and the else branch and what
    /// follows see the declared bounds only. Returns what leave_branch
    /// takes.
    fn enter_branch(self, cond: *Expr?) -> usize {
        var mark = self.sc->clause_bounds.size()
        self.branch_conjuncts(cond, &self.sc->clause_bounds)
        return mark
    }

    /// The conjuncts of `cond` that enter_branch adds, in order.
    fn branch_conjuncts(self, cond: *Expr?, @inout out: [*ConstraintExpr]) {
        var leaves: [*Expr]
        conjuncts(self.strip_parens(cond), &leaves)
        for var i: usize = 0; i < leaves.size(); ++i {
            var *e? = self.strip_parens(leaves[i])
            if e != leaves[i] { // `(A impl I && B impl J) && ...`
                self.branch_conjuncts(e, &out)
                continue
            }

            var *k? = dyn_cast_if_present<ConstraintExpr>(e)
            if k != &null && !k->is_derives() && !is_null_addr(k->lhs) {
                out.push(k)
            }
        }
    }

    fn leave_branch(self, mark: usize) {
        while self.sc->clause_bounds.size() > mark {
            self.sc->clause_bounds.pop()
        }
    }

    /// Append to `out` the interfaces the clauses in force grant the
    /// dependent type `t` (a bare parameter or an associated type), as
    /// canonical instances (`From<U>` keeps its arguments).
    fn append_clause_ifaces(self, t: *Type, @inout out: [*Type]) {
        var *c? = canon_unqual(t)
        if c == &null || self.sc->clause_bounds.size() == 0 {
            return
        }

        for var i: usize = 0; i < self.sc->clause_bounds.size(); ++i {
            var *k = self.sc->clause_bounds[i]
            if is_null_addr(k->rhs) || k->rhs->canonical == &null || !self._clause_names(k, c) {
                continue
            }

            var *rc? = canon_unqual(k->rhs->canonical)
            var dup  = false
            for var j: usize = 0; j < out.size(); ++j {
                if out[j] == rc {
                    dup = true
                    break
                }
            }

            if !dup {
                out.push(unwrap!(rc))
            }
        }
    }

    /// Whether conjunct `k` constrains canonical `c`: the same parameter
    /// (index and declaring owner), or the same associated type.
    fn clause_names(self, k: *ConstraintExpr, c: *Type) -> bool {
        return self._clause_names(k, canon_unqual(c))
    }

    priv fn _clause_names(self, k: *ConstraintExpr, c: *Type?) -> bool {
        var *e?  = self.strip_parens(k->lhs)
        var *id? = dyn_cast_if_present<NamedIdentExpr>(e)
        if id != &null {
            var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(
                id->resolved_decl,
            )

            if gp == &null || gp->owner == &null || !isa_and_present<Types::GenericParamType>(c) {
                return false
            }

            var *g = cast<Types::GenericParamType>(unwrap!(c))
            return gp->index == g->param_index
                && NameLookup::representative(gp->owner) == NameLookup::representative(
                    g->owner,
                )
        }

        if !isa_and_present<AssocType>(c) {
            return false
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(e)
        if ch == &null || ch->steps.size() == 0 {
            return false
        }

        var *st = ch->steps.get(ch->steps.size() - 1)
        return st->resolved_type != &null && canon_unqual(st->resolved_type) == c
    }

    /// The `impl` conjuncts of declaration `d`'s clause that body_clauses
    /// keeps (see there).
    priv fn _clause_extras(self, d: *Decl, @inout out: [*ConstraintExpr]) {
        var cs: [*ConstraintExpr]
        self.impl_conjuncts(decl_requires_clause(d), &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var *id? = dyn_cast_if_present<NamedIdentExpr>(
                self.strip_parens(cs[i]->lhs),
            )

            if id != &null {
                var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(
                    id->resolved_decl,
                )

                if gp == &null {
                    continue
                }

                if NameLookup::representative(gp->owner) == NameLookup::representative(
                    d,
                ) {
                    continue
                }
            }

            out.push(cs[i])
        }
    }

    /// # a base that is a type parameter
    ///
    /// `class <A derives Base> Hooked derives A`: the edge's canonical is the
    /// parameter, and stays it (Speller writes `: public A`, and each
    /// instance's base is its own argument). What the edge names for a
    /// question is read off the record that asks:
    ///
    ///   - `Hooked<Concrete>`: `Concrete`, the instance's argument;
    ///   - `Hooked<A>`, the class's own body, and `Hooked<U>` in another
    ///     generic: the classes the parameter's `derives` bounds name,
    ///     which is all a body checked once may assume of its base.

    /// The parameter base edge `e` names, or null when `e` names a record
    /// (or nothing). A pack and a value parameter are no base.
    fn param_edge(self, e: *Declarations::InheritEdge?) -> *Types::GenericParamType? {
        if e == &null || is_null_addr(e->base) || e->base->canonical == &null {
            return &null
        }

        var *c? = canon_unqual(e->base->canonical)
        if c == &null || !isa<Types::GenericParamType>(c) {
            return &null
        }

        return cast<Types::GenericParamType>(c)
    }

    /// The classes parameter `t`'s `derives` bounds name, as canonicals, in
    /// clause order; everything that is no class (an interface, an
    /// unresolved bound) is left out. Read off the owner's requires clause,
    /// where RequiresDesugar keeps every bound, and not off the bound table
    /// bound_bases reads: that one holds the declarations of the file being
    /// checked, and a class deriving its parameter is asked about from every
    /// file that uses it.
    fn bound_classes(self, t: *Type) -> [*Type] {
        var out: [*Type]
        var *c?          = canon_unqual(t)
        if c == &null || !isa<Types::GenericParamType>(c) {
            return out
        }

        var *g = cast<Types::GenericParamType>(c)
        if g->owner == &null {
            return out
        }

        var *req? = decl_requires_clause(g->owner)
        if req == &null {
            req = decl_requires_clause(NameLookup::representative(g->owner))
        }

        var cs: [*ConstraintExpr]
        constraint_conjuncts(req, &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var *k = cs[i]
            if !k->is_derives() || is_null_addr(k->rhs) || k->rhs->canonical == &null {
                continue
            }

            var *id? = dyn_cast<NamedIdentExpr>(k->lhs)
            if id == &null {
                continue
            }

            var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(
                id->resolved_decl,
            )

            if gp == &null || gp->index != g->param_index || gp->owner == &null {
                continue
            }

            if NameLookup::representative(gp->owner) != NameLookup::representative(
                g->owner,
            ) {
                continue
            }

            var *b? = canon_unqual(k->rhs->canonical)
            var *d? = self.record_decl(b)
            if d != &null
                && isa_and_present<Declarations::ClassDecl>(
                    NameLookup::representative(self.pattern_of(d)),
                ) {
                out.push(unwrap!(b))
            }
        }

        return out
    }

    /// The records the parameter edge `e` of record type `of` stands for
    /// (see above), as canonicals; none when `e` is no parameter edge. `of`
    /// may be null: the class's own view. `argument_only`: the argument
    /// or nothing, for a question the bound cannot answer for an instance
    /// (what stays pure virtual).
    fn param_edge_bases(self,
                        of:            *Type?,
                        e:             *Declarations::InheritEdge,
                        argument_only: bool = false) -> [*Type] {
        var out: [*Type]
        var *g?          = self.param_edge(e)
        if g == &null {
            return out
        }

        var args = self.record_args(of)
        var *od? = self.record_decl(of)
        // A partial's parameters are not the primary's: its edge reads the
        // bound, never an argument by position.
        var own = od != &null
            && NameLookup::representative(self.pattern_of(od)) == NameLookup::representative(
                g->owner,
            )

        if own && (g->param_index as usize) < args.size() && !g->is_pack {
            var *a? = canon_unqual(args[g->param_index as usize])
            if a != &null && isa<RecordType>(a) {
                out.push(a)
                return out
            }

            if a != &null && isa<Types::GenericParamType>(a) && !argument_only {
                return self.bound_classes(a)
            }

            return out
        }

        if argument_only {
            return out
        }

        return self.bound_classes(g)
    }

    /// param_edge_bases for a walk that holds declarations: `holder` is
    /// the class whose edge `e` is, an instance of it, or null.
    fn param_edge_decls(self, holder: *Decl?, e: *Declarations::InheritEdge) -> [*Decl] {
        var out: [*Decl]
        var *g?          = self.param_edge(e)
        if g == &null {
            return out
        }

        // An implicit instance's arguments are its registry entry's (its
        // own `spec_args` are the written list of an explicit one).
        var bases: [*Type]
        var a:     *Type?  = null
        var idx            = g->param_index as usize
        var inst = holder != &null
            && decl_is_instance(holder)
            && !g->is_pack
            && NameLookup::representative(self.pattern_of(holder)) == NameLookup::representative(
                g->owner,
            )

        if inst && !is_null_addr(self.sc->instances) {
            var *ie? = self.sc->instances->entry_of(unwrap!(holder))
            if ie != &null && idx < ie->args.size() {
                a = canon_unqual(ie->args[idx])
            }
        }

        if a != &null && isa<RecordType>(a) {
            bases.push(a)
        } else if a != &null && isa<Types::GenericParamType>(a) {
            bases = self.bound_classes(a)
        } else if a == &null {
            bases = self.bound_classes(g)
        }

        for var i: usize = 0; i < bases.size(); ++i {
            var *d? = self.record_decl(bases[i])
            if d != &null {
                out.push(d)
            }
        }

        return out
    }

    /// The declaration of `t` when it is a generic parameter whose body is
    /// checked against its bounds (Compiler/Spec/Generics.md#decisions): a bare parameter, a pack's
    /// included (an element `for x in xs` binds has the pack's type, and is
    /// held to the bounds every element meets), no `: type` (the
    /// C++-checked regime, D1), and no `derives` bound
    /// (its conversions, f-string holes and patterns would need the base's
    /// members as well as bound_ifaces, which those paths do not read yet;
    /// its OPERATORS do, see op_checked_param). Null for anything else,
    /// including a dependent composite (`*T`, `Rep<T>`), whose own rules
    /// apply. What such a parameter can do is exactly what bound_ifaces
    /// grants: an operator, a conversion, an interpolation or a pattern its
    /// bounds do not declare is an error at the definition
    /// (opaque_param_ops.k).
    fn checked_param(self, t: *Type?) -> *Declarations::GenericParamDecl? {
        return self._checked_param(t, false)
    }

    /// checked_param with a `derives`-bounded parameter included: the
    /// regime of its OPERATORS (binary, unary, compound, `^^`, the `==` of
    /// `===`). Those are looked up in Substitution::bound_scopes: the bases' tables
    /// beside the interfaces', so a base that declares the operator binds
    /// it, and an operator no bound declares is the bound error at the
    /// definition rather than a deferral to clang.
    fn op_checked_param(self, t: *Type?) -> *Declarations::GenericParamDecl? {
        return self._checked_param(t, true)
    }

    priv fn _checked_param(self, t: *Type?, with_bases: bool) -> *Declarations::GenericParamDecl? {
        var *gp? = self.param_decl(t)
        if gp == &null || unwrap!(gp)->kind_bound == Declarations::GenericParamKindBound::Duck {
            return &null
        }

        if with_bases {
            return gp
        }

        var *g = cast<Types::GenericParamType>(unwrap!(canon_unqual(t)))
        var it = self.sc->bounds.find((if (g->owner != null) => (unwrap!(g->owner) as usize) else => (0 as usize)) as u64)
        if it == self.sc->bounds.end() {
            return gp
        }

        var *_set = &it->second
        for var i: usize = 0; i < _set->derives_constraints.size(); ++i {
            var *k   = _set->derives_constraints[i]
            var *id? = dyn_cast<NamedIdentExpr>(k->lhs)
            if id != &null && id->resolved_decl == gp {
                return &null
            }
        }

        return gp
    }

    /// The declaration of the bare type parameter `t` names (cv ignored),
    /// or null for anything else, a dependent composite (`*T`, `[T]`)
    /// included: no one declaration to ask.
    fn param_decl(self, t: *Type?) -> *Declarations::GenericParamDecl? {
        var *c? = canon_unqual(t)
        if c == &null || !isa<Types::GenericParamType>(c) {
            return &null
        }

        var *g = cast<Types::GenericParamType>(c)
        if g->owner == &null {
            return &null
        }

        var gps = decl_generic_params(g->owner)
        if (g->param_index as usize) >= gps.size() {
            return &null
        }

        return gps[g->param_index as usize]
    }

    /// `t` is a bare `: type` parameter: the regime the backend checks per
    /// instance, so what its values convert to is each instance's question.
    fn duck_param(self, t: *Type?) -> bool {
        var *gp? = self.param_decl(t)
        return gp != &null && unwrap!(gp)->kind_bound == Declarations::GenericParamKindBound::Duck
    }

    /// The declaration of `to` when it is a parameter whose body is checked
    /// against its bounds (op_checked_param) and `from` is a
    /// concrete type, else null. No bound converts a value into its
    /// parameter: a constructor requirement is a call, `T(x)`, never an
    /// implicit conversion, exactly as a class's constructor is. So `return
    /// b` with `b: i32` in `fn <A> f(b: i32) -> A` is refused at the
    /// definition instead of failing in the backend for the instances where
    /// `A` is not `i32`. A `: type` parameter is not checked, and its
    /// instances still decide; `T` from `T`, `*T` or `T?` is not concrete
    /// and keeps its own rules. A C++ template's parameter is clang's to
    /// deduce and never a checked one.
    fn concrete_into_param(self, from: *Type?, to: *Type?) -> *Decl? {
        var *v? = self.as_value(from)
        if v == &null || to == &null || v->is_dependent() || v->is_instantiation_dependent() {
            return &null
        }

        var *gp? = self.op_checked_param(to)
        if gp == &null || decl_is_imported(gp->owner) {
            return &null
        }

        return gp
    }

    /// checked_param, for any dependent head a body may use only through
    /// its bounds (Compiler/Spec/Generics.md#decisions): a checked parameter's declaration, or an
    /// associated type's requirement. An associated type is always checked:
    /// no `: type` regime reaches one (on a `: type` T, `T::Item` never
    /// forms). Null for anything else. Operators, conversions, formatting,
    /// null tests and patterns ask this, so `a == b` on `a: T::Item` is its
    /// bounds' `op ==` or an error, exactly as on a `T`.
    fn checked_head(self, t: *Type?) -> *Decl? {
        var *c? = canon_unqual(t)
        if c != &null && isa<AssocType>(c) {
            return cast<AssocType>(c)->assoc
        }

        return self.checked_param(t)
    }

    /// checked_head for an OPERATOR: op_checked_param's regime (a
    /// `derives`-bounded parameter included, its bases' operators being in
    /// Substitution::bound_scopes) for a parameter, and an associated type
    /// as checked_head has it. ONE rule for every dependent head: its
    /// operators are its interface bounds' requirements, then its bases'
    /// members, or the bound error at the definition.
    fn op_checked_head(self, t: *Type?) -> *Decl? {
        var *c? = canon_unqual(t)
        if c != &null && isa<AssocType>(c) {
            return cast<AssocType>(c)->assoc
        }

        return self.op_checked_param(t)
    }

    /// How a diagnostic names checked head `t`: `T`, or `T::Item`.
    fn head_spelling(self, t: *Type?) -> string {
        var *c? = canon_unqual(t)
        if c != &null && isa<AssocType>(c) {
            return self.str(c)
        }

        var *gp? = self.op_checked_param(t)
        if gp != &null {
            return self.decl_name(gp)
        }

        return self.str(t)
    }

    /// The interface instance an AssocType for requirement `td` carries
    /// when it is named through `through` (a bound, or the Self of the
    /// interface it is named in): its DECLARING interface, so one entity has
    /// one canonical however it was reached: `G::Node` through `G impl
    /// Big`, `Big derives Graph`, and Graph's `first() -> Self::Node`
    /// through the same G are the same type. `through` itself when it is
    /// the declaring interface (its arguments are then exact); the plain
    /// record of a non-generic declaring interface; null for one inherited
    /// from a GENERIC interface, whose arguments as seen from `through`
    /// are not computed (SC116E at the use).
    fn assoc_iface(self, through: *Type?, td: *Decl?) -> *Type? {
        if through == &null || td == &null || td->semantic_dc == &null {
            return &null
        }

        var *home? = (unwrap!(td->semantic_dc))->owner_decl()
        if home == &null || !isa<Declarations::InterfaceDecl>(home) {
            return &null
        }

        home = NameLookup::representative(home)
        var *td0? = self.record_decl(canon_unqual(through))
        if td0 != &null && NameLookup::representative(self.pattern_of(td0)) == home {
            return canon_unqual(through)
        }

        if decl_generic_params(home).size() > 0 {
            return &null
        }

        var none: [*Type]
        return self.sc->types->record(home, unsafe &none)
    }

    /// The `impl` conjuncts of clause `e`, in clause order.
    fn impl_conjuncts(self, e: *Expr?, @inout out: [*ConstraintExpr]) {
        var cs: [*ConstraintExpr]
        constraint_conjuncts(e, &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            if !cs[i]->is_derives() {
                out.push(cs[i])
            }
        }
    }

    /// Associated type `ta`'s OWN `impl` bounds (`type Item impl Display`),
    /// in clause order. A generic one's clause also holds its parameters'
    /// (`type <K impl Hash> Map`, hoisted as `K impl Hash`), which
    /// bound K, not the type.
    fn assoc_own_bounds(self, ta: *Declarations::TypeAliasDecl, @inout out: [*ConstraintExpr]) {
        var cs: [*ConstraintExpr]
        self.impl_conjuncts(ta->requires_clause, &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            if self._assoc_param_index(ta, cs[i]) == usize::MAX {
                out.push(cs[i])
            }
        }
    }

    /// The `impl` bounds of generic associated type `ta`'s parameter `k`.
    fn assoc_param_bounds(self,
                          ta:         *Declarations::TypeAliasDecl,
                          k:          usize,
                          @inout out: [*ConstraintExpr]) {
        var cs: [*ConstraintExpr]
        self.impl_conjuncts(ta->requires_clause, &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            if self._assoc_param_index(ta, cs[i]) == k {
                out.push(cs[i])
            }
        }
    }

    /// Which of `ta`'s own generic parameters conjunct `c` constrains, or
    /// usize(-1) for one about `ta` itself.
    priv fn _assoc_param_index(self,
                               ta: *Declarations::TypeAliasDecl,
                               c:  *ConstraintExpr) -> usize {
        var *id? = dyn_cast<NamedIdentExpr>(c->lhs)
        if id == &null || id->resolved_decl == &null {
            return usize::MAX
        }

        for var k: usize = 0; k < ta->generic_params.size(); ++k {
            if *ta->generic_params.get(k) == id->resolved_decl {
                return k
            }
        }

        return usize::MAX
    }

    pub fn record_args(self, t: *Type?) -> FrozenList<*Type> {
        var *u? = canon_unqual(t)
        if u == &null || !isa<RecordType>(u) {
            return create_empty_frozen_list<*Type>()
        }

        return cast<RecordType>(u)->args
    }

    /// The declaration `&x` names when `e` is the address of a plain name;
    /// null for any other expression.
    pub fn addr_of_var(self, e: *Expr?) -> *Decl? {
        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(self.strip_parens(e))
        if u == &null || !u->is_prefix() || u->op_token.kind != TokenKind::OpAmp {
            return &null
        }

        var *id? = dyn_cast_if_present<NamedIdentExpr>(
            self.strip_parens(u->operand),
        )

        if id == &null {
            return &null
        }

        return id->resolved_decl
    }

    /// A field type `ft` of the generic record `owner_d` at an instance
    /// with arguments `args`: a parameter of the record's is its argument,
    /// a pointer is a pointer whatever it points at (all a layout question
    /// asks of one), a type naming no parameter is itself. Null for
    /// anything else built from a parameter: no answer before the instance
    /// exists.
    pub fn type_at(self, owner_d: *Decl?, const args: FrozenList<*Type>, ft: *Type?) -> *Type? {
        if ft == &null || ft->canonical == &null {
            return &null
        }

        var *c? = canon_unqual(ft->canonical)
        if c == &null {
            return &null
        }

        var *gp? = dyn_cast<Types::GenericParamType>(c)
        // A pack-expanded variant's field: one type per element, none here.
        if gp != &null && gp->is_pack {
            return &null
        }

        if gp != &null {
            var *owner? = gp->owner
            if owner != &null {
                owner = NameLookup::representative(owner)
            }

            if owner != NameLookup::representative(owner_d)
                || (gp->param_index as usize) >= args.size() {
                return &null
            }

            var *a = *args.get(gp->param_index as usize)
            if is_null_addr(a) || a->is_dependent() || a->is_instantiation_dependent() {
                return &null
            }

            return a
        }

        if isa<Types::PointerType>(c) {
            return ft
        }

        if c->is_dependent() || c->is_instantiation_dependent() {
            return &null
        }

        return ft
    }

    /// SC404E's text for `p - q` on pointers of type `ptr`, whose pointee
    /// is zero-sized: Operator.k where the pointee is known, the instance
    /// check where an instance decides it.
    pub fn zst_diff_message(self, ptr: *Type?) -> string {
        return f"a pointer difference counts pointees, and '{self.str(ptr)}' points to a zero-sized type, whose pointees all fit in no bytes: the count is unknowable; keep a count of the elements instead"
    }

    /// `t` occupies no storage (AST/ZeroSized.k). A generic instance, which
    /// the AST rule leaves per-instance, is decided here on its fields'
    /// types at its arguments. A type still dependent is not zero-sized:
    /// nothing knows yet.
    pub fn is_zero_sized(self, t: *Type?) -> bool {
        var v = zst_verdict(t)
        if v != ZstVerdict::PerInstance {
            return v == ZstVerdict::Yes
        }

        var *c? = canon_unqual(
            if (t != &null && t->canonical != &null) => (t->canonical) else => t,
        )

        if c == &null || c->is_dependent() || c->is_instantiation_dependent() {
            return false
        }

        if isa<Types::FixedArrayType>(c) {
            var *fa = cast<Types::FixedArrayType>(c)
            return fa->extent_param == &null
                && (fa->size_bits == 0 || self.is_zero_sized(fa->element))
        }

        var *rt? = dyn_cast<RecordType>(c)
        if rt == &null {
            return false
        }

        var bound: [*Type]
        var *pat?          = self.instance_body(unwrap!(c), &bound)
        if pat == &null || !zst_record_eligible(pat) {
            return false
        }

        var args: FrozenList<*Type>
        if bound.size() > 0 {
            args.from_raw(unsafe (unwrap!(bound.c_ptr_mutable()) as unsafe *(*Type)), bound.size())
        }

        var fs = decl_fields(pat)
        for var i: usize = 0; i < fs.size(); ++i {
            var *f = fs[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            var *ft? = self.type_at(pat, args, f->type_)
            if ft == &null || !self.is_zero_sized(ft) {
                return false
            }
        }

        return true
    }

    /// The decl whose fields record instance `c` has, and in `args` what
    /// its parameters are there: the partial spec Sema selected for `c`,
    /// bound as the selection bound it (`Store<*i32>` of `<P> Store<*P>`:
    /// P := i32), else the pattern at `c`'s own arguments (T := *i32). An
    /// explicit spec is its own body, its fields written for its
    /// arguments. Null when the selection leaves a parameter unbound.
    pub fn instance_body(self, c: *Type, args: *[*Type]) -> *Decl? {
        var *d? = self.record_decl(c)
        if decl_spec_kind(d) == Declarations::SpecKind::Explicit {
            return d
        }

        var pargs: [*Type?]
        var *sel?           = self.sc->selected_partial(d, &pargs)
        if sel == &null {
            var ra = self.record_args(c)
            for var i: usize = 0; i < ra.size(); ++i {
                args->push(*ra.get(i))
            }

            return NameLookup::representative(decl_pattern(d))
        }

        for var i: usize = 0; i < pargs.size(); ++i {
            var *a? = pargs[i]
            if a == &null {
                return &null
            }

            args->push(unwrap!(a))
        }

        return NameLookup::representative(sel)
    }

    /// A value of `from` passed for a `void` parameter of type `to`, or cast
    /// with `as void`: any zero-sized type other than `void` itself,
    /// evaluated and dropped (ZstParamLowering). `void` stays its own type:
    /// only an argument and the explicit cast convert, never a local, a
    /// field, a default or a returned value.
    pub fn zst_to_void_arg(self, from: *Type?, to: *Type?) -> bool {
        return self.is_void(to) && from != &null && !self.is_void(from) && self.is_zero_sized(from)
    }

    /// `[T; N]` only: the one container that is still structural. Vector,
    /// HashSet and Slice are lang records; their element comes out of
    /// container_elem, off the record's arguments.
    pub fn element_of(self, t: *Type?) -> *Type? {
        var *u? = canon_unqual(t)
        if u == &null {
            return &null
        }

        if isa<Types::FixedArrayType>(u) {
            return cast<Types::FixedArrayType>(u)->element
        }

        return &null
    }

    pub fn is_type_decl(self, d: *Decl?) -> bool {
        if d == &null {
            return false
        }

        match d->kind {
            case DeclKind::ClassDecl {
                return true
            } case DeclKind::StructDecl {
                return true
            } case DeclKind::UnionDecl {
                return true
            } case DeclKind::EnumDecl {
                return true
            } case DeclKind::InterfaceDecl {
                return true
            } case DeclKind::TypeAliasDecl {
                return true
            } default {
                return false
            }
        }
    }

    fn is_record_decl(self, d: *Decl?) -> bool {
        if d == &null {
            return false
        }

        match d->kind {
            case DeclKind::ClassDecl {
                return true
            } case DeclKind::StructDecl {
                return true
            } case DeclKind::UnionDecl {
                return true
            } case DeclKind::EnumDecl {
                return true
            } case DeclKind::InterfaceDecl {
                return true
            } default {
                return false
            }
        }
    }

    /// # decl helpers

    fn generic_params_of(self, d: *Decl?) -> FrozenList<*Declarations::GenericParamDecl> {
        return decl_generic_params(d)
    }

    /// The pattern a record decl is an instance of, or the decl itself.
    pub fn pattern_of(self, d: *Decl?) -> *Decl? {
        return decl_pattern(d)
    }

    /// `t` names a C++ class: imported, or an instance of an imported
    /// template (`std::string` is a registry shell of basic_string, which
    /// is not itself marked imported).
    pub fn is_cxx_record(self, t: *Type?) -> bool {
        var *d? = self.record_decl(t)
        if d == &null {
            return false
        }

        return decl_is_imported(d) || decl_is_imported(self.pattern_of(d))
    }

    /// `d` is declared in the TU being checked.
    fn in_this_tu(self, d: *Decl) -> bool {
        return NameLookup::ctx_of(d) == self.sc->ctx
    }

    /// SC251E at `at`: `rec`, an associated type, is built where no bound of
    /// it declares a constructor taking `taking` ("no arguments", "2
    /// argument(s)"). One wording for `T::Node {}`, `T::Node(args)` and
    /// `var x: T::Node`.
    pub fn assoc_not_constructible(self, at: SourceRange, rec: *Type, const taking: string) {
        var *a = cast<AssocType>(unwrap!(canon_unqual(rec)))
        var ts = self.str(rec)
        var an = self.decl_name(a->assoc)
        var b = self.sc->diag->report(
            DiagID::SC251E,
            at.start,
            f"cannot construct '{ts}': no bound of associated type '{an}' requires a constructor taking {taking}",
        )

        b.first(at)
        b.note(
            unwrap!(a->assoc)->range.start,
            f"'{an}' is declared here; bound it with an interface that declares a constructor requirement",
        )->child_first(unwrap!(a->assoc)->range)
        b.emit()
    }

    /// Spelled with the decl's OWN context (hard invariant #2).
    pub fn decl_name(self, d: *Decl?) -> string {
        if d == &null {
            return "<null>"
        }

        var *ctx? = NameLookup::ctx_of(d)
        if ctx == &null {
            ctx = self.sc->ctx
        }

        if isa<Declarations::ClassDecl>(d) {
            return ctx->get_spelling(cast<Declarations::ClassDecl>(d)->name)
        }

        if isa<Declarations::StructDecl>(d) {
            return ctx->get_spelling(cast<Declarations::StructDecl>(d)->name)
        }

        if isa<Declarations::UnionDecl>(d) {
            return ctx->get_spelling(cast<Declarations::UnionDecl>(d)->name)
        }

        if isa<Declarations::InterfaceDecl>(d) {
            return ctx->get_spelling(cast<Declarations::InterfaceDecl>(d)->name)
        }

        if isa<Declarations::EnumDecl>(d) {
            return ctx->get_spelling(cast<Declarations::EnumDecl>(d)->name)
        }

        if isa<Declarations::TypeAliasDecl>(d) {
            return ctx->get_spelling(cast<Declarations::TypeAliasDecl>(d)->name)
        }

        if isa<Declarations::ModuleDecl>(d) {
            return ctx->get_spelling(cast<Declarations::ModuleDecl>(d)->name)
        }

        // An operator has no name token to spell (TokenText::resolve asserts
        // on its empty one); EvalUsageChecking named every `eval fn op ==`
        // through here and aborted the compile.
        if isa<Declarations::FunctionDecl>(d) && cast<Declarations::FunctionDecl>(d)->is_operator {
            return "op " + OperatorFacts::symbol(
                cast<Declarations::FunctionDecl>(d),
            )
        }

        if isa<Declarations::FunctionDecl>(d) {
            return ctx->get_spelling(cast<Declarations::FunctionDecl>(d)->name)
        }

        if isa<Declarations::ParamDecl>(d) {
            return ctx->get_spelling(cast<Declarations::ParamDecl>(d)->name)
        }

        if isa<Declarations::VariableDecl>(d) {
            return ctx->get_spelling(cast<Declarations::VariableDecl>(d)->name)
        }

        if isa<Declarations::FieldDecl>(d) {
            return ctx->get_spelling(cast<Declarations::FieldDecl>(d)->name)
        }

        if isa<Declarations::EnumVariantDecl>(d) {
            return ctx->get_spelling(
                cast<Declarations::EnumVariantDecl>(d)->name,
            )
        }

        if isa<Declarations::GenericParamDecl>(d) {
            return ctx->get_spelling(
                cast<Declarations::GenericParamDecl>(d)->name,
            )
        }

        return "<decl>"
    }

    /// Spelling of a param name in the param's own interner.
    fn param_name(self, p: *Declarations::ParamDecl) -> string {
        var *ctx? = NameLookup::ctx_of(p)
        if ctx == &null {
            ctx = self.sc->ctx
        }

        return ctx->get_spelling(p->name)
    }

    pub fn fid_of(self, d: *Decl?) -> u32 {
        var *c? = NameLookup::ctx_of(d)
        if c == &null {
            return self.sc->ctx->fid
        }

        return c->fid
    }

    /// `f` is the builtin library's `move` (`std::move` re-exports it).
    pub fn is_builtin_move(self, f: *Declarations::FunctionDecl) -> bool {
        if f->params.size() != 1 || is_null_addr(f->params[0]) {
            return false
        }

        var *d? = self.pattern_of(unsafe (f as *Decl))
        if d == &null {
            d = unsafe (f as *Decl)
        }

        return f->params[0]->mode == ParamMode::Move
            && self.sc->g->is_builtin_fid(self.fid_of(d))
            && self.decl_name(d) == "move"
    }

    fn is_foreign(self, d: *Decl) -> bool {
        var *c? = NameLookup::ctx_of(d)
        return c != &null && c != self.sc->ctx
    }

    /// # inheritance
    ///
    /// Derived-to-base is Substitution::derives_from: it is a question about
    /// TYPES, since an instance's bases are its pattern's read through its
    /// arguments, and the substitution that reads them sits above this file.

    /// The first pure virtual method (FnBodyKind::Virtual: a bodyless
    /// `virtual fn`, or an imported C++ `= 0`) that `d` or one of its bases
    /// declares and nothing between it and `d` overrides; null when `d` is
    /// not abstract. A derived class that overrides some but not all of its
    /// base's pure methods stays abstract, as in C++. An override is matched
    /// by name and arity: overload resolution on the receiver is not this
    /// question's, and two same-named, same-arity methods in one chain are
    /// an override in practice (C++ would make a differing one a hide).
    fn first_pure_left(self, d: *Decl?, of: *Type? = null) -> *Declarations::FunctionDecl? {
        if d == &null {
            return &null
        }

        var chain:  [*Decl]
        var depths: [u32]
        self._chain_walk(NameLookup::representative(d), &chain, &depths, 0, of)

        for var i: usize = 0; i < chain.size(); ++i {
            var *cd? = dyn_cast<Declarations::ClassDecl>(chain[i])
            if cd == &null {
                continue
            }

            for var j: usize = 0; j < cd->methods.size(); ++j {
                var *p = cd->methods[j]
                if is_null_addr(p) || p->body_kind != Declarations::FnBodyKind::Virtual {
                    continue
                }

                if !self._overridden_below(p, chain, depths, depths[i]) {
                    return p
                }
            }
        }

        return &null
    }

    priv fn _overridden_below(self,
                              p:            *Declarations::FunctionDecl,
                              const chain:  [*Decl],
                              const depths: [u32],
                              depth:        u32) -> bool {
        var pname = self.decl_name(p)
        for var i: usize = 0; i < chain.size(); ++i {
            if (depths)[i] >= depth {
                continue
            }

            var *cd? = dyn_cast<Declarations::ClassDecl>((chain)[i])
            if cd == &null {
                continue
            }

            for var j: usize = 0; j < cd->methods.size(); ++j {
                var *m = cd->methods[j]
                if is_null_addr(m) || m->body_kind == Declarations::FnBodyKind::Virtual {
                    continue
                }

                if m->params.size() != p->params.size() {
                    continue
                }

                if self.decl_name(m) == pname {
                    return true
                }
            }
        }

        return false
    }

    priv fn _chain_walk(self,
                        d:      *Decl?,
                        out:    *[*Decl],
                        depths: *[u32],
                        depth:  u32,
                        of:     *Type? = null) {
        if depth > 64 {
            return
        }

        for var i: usize = 0; i < out->size(); ++i {
            if (*out)[i] == d {
                return
            }
        }

        out->push(unwrap!(d))
        depths->push(depth)
        var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(d)
        if cd == &null {
            return
        }

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) {
                continue
            }

            var *bd? = self.record_decl(e->base->canonical)
            if bd != &null {
                self._chain_walk(
                    NameLookup::representative(bd),
                    out,
                    depths,
                    depth + 1,
                    canon_unqual(e->base->canonical),
                )
            }

            // A base that is a type parameter: `of`'s argument, when it is
            // a class. While the argument is unknown (the class's own body,
            // an instance over another parameter) so is what it leaves
            // pure, and the walk reports nothing through the edge: an
            // abstract bound does not make every instance abstract.
            var pbs = self.param_edge_bases(of, e, true)

            for var k: usize = 0; k < pbs.size(); ++k {
                var *pd? = self.record_decl(pbs[k])
                if pd != &null {
                    self._chain_walk(
                        NameLookup::representative(pd),
                        out,
                        depths,
                        depth + 1,
                        pbs[k],
                    )
                }
            }
        }

        // an instance's methods and bases are its pattern's.
        var *pat? = self.pattern_of(d)
        if pat != null && pat != d {
            self._chain_walk(pat, out, depths, depth, of)
        }
    }

    /// Any virtual/override/pure method here or in a base: a vtable exists.
    fn is_polymorphic(self, d: *Decl?) -> bool {
        if d == &null {
            return false
        }

        var seen: [*Decl]
        return self._poly_walk(NameLookup::representative(d), &seen, 0)
    }

    priv fn _poly_walk(self, d: *Decl?, seen: *[*Decl], depth: u32, inst: *Decl? = null) -> bool {
        if depth > 64 {
            return false
        }

        for var i: usize = 0; i < seen->size(); ++i {
            if (*seen)[i] == d {
                return false
            }
        }

        seen->push(unwrap!(d))
        var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(d)
        if cd == &null {
            return false
        }

        for var i: usize = 0; i < cd->methods.size(); ++i {
            var *m = cd->methods[i]
            if is_null_addr(m) {
                continue
            }

            if m->abi == Declarations::AbiKind::Virtual
                || m->abi == Declarations::AbiKind::Override {
                return true
            }

            if m->body_kind == Declarations::FnBodyKind::Virtual {
                return true
            }
        }

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) {
                continue
            }

            var *bd? = self.record_decl(e->base->canonical)
            if bd != &null && self._poly_walk(NameLookup::representative(bd), seen, depth + 1) {
                return true
            }

            // A parameter base: `inst`'s argument, else the bound's classes.
            var pds = self.param_edge_decls(inst, e)

            for var k: usize = 0; k < pds.size(); ++k {
                if self._poly_walk(
                    NameLookup::representative(pds[k]),
                    seen,
                    depth + 1,
                ) {
                    return true
                }
            }
        }

        var *pat? = self.pattern_of(d)
        if pat != d {
            return self._poly_walk(pat, seen, depth + 1, d)
        }

        return false
    }

    /// # lang items

    /// `record(lang item decl, args)` or null when the item is unbound.
    /// SemaContext owns the builder: TypeResolve reaches the same one, so a
    /// written `[T;]` and one a literal takes share an identity AND a registry
    /// entry (without which the instance has no home TU and its bodies are
    /// emitted nowhere).
    fn lang_record(self, k: WellKnownType, args: *[*Type]) -> *Type? {
        return self.sc->lang_record(k, args)
    }

    /// A container canonical is the lang RECORD or nothing. There is no
    /// structural fallback: two spellings of one written type would be two
    /// identities, and null is the poisoned-component answer every caller
    /// already handles.
    fn vector_of(self, elem: *Type?) -> *Type? {
        if elem == &null {
            return &null
        }

        var a: [*Type]
        a.push(elem)
        return self.lang_record(WellKnownType::Vector, &a)
    }

    fn slice_of(self, elem: *Type?) -> *Type? {
        if elem == &null {
            return &null
        }

        var a: [*Type]
        a.push(elem)
        return self.lang_record(WellKnownType::Slice, &a)
    }

    /// `t` as a fixed array whose members and operators are its slice
    /// view's (Compiler/Spec/MemberLookup.md#fixed-arrays). A type-parameter
    /// element keeps the extent, so `[T; 4]` in a generic body is viewed as
    /// `[T;]` too. An extent C++ computes (an eval call, an eval constant
    /// that does not fold, or one over a generic parameter: `[T; N]`,
    /// `[T; N + 1]`, `[T; sz<T>()]`, `[T; sz(N)]`) gets the view as well:
    /// the view's length is that extent, spelled where the view is built,
    /// so each instance reads its own. `numeric` asks for an extent Sema
    /// knows as a number, which `size()` folds to. Null for C's incomplete
    /// `[T;]` from a header.
    fn viewable_array(self, t: *Type?, numeric: bool = false) -> *Types::FixedArrayType? {
        var *u? = dyn_cast_if_present<Types::FixedArrayType>(canon_unqual(t))
        if u == &null || u->is_incomplete {
            return &null
        }

        if numeric && (u->extent_param != &null || u->runtime_extent) {
            return &null
        }

        return u
    }

    /// `t` is a fixed array whose length is an eval call or expression over
    /// no generic parameter (`[i32; grow(2)]`, `[i32; sz<i64>() * 2]`): Sema
    /// has no number for it, but it is one length for every use, so its
    /// slice view (array_view) carries it at run time. A loop over such an
    /// array counts through that view.
    fn extent_in_view(self, t: *Type?) -> bool {
        var *u? = self.viewable_array(t)
        if u == &null || u->extent_param == &null {
            return false
        }

        var *x = unwrap!(u->extent_param)
        return !isa<Types::GenericParamType>(x)
            && !x->is_dependent()
            && !x->is_instantiation_dependent()
    }

    /// The slice an array is viewed as: `[T; N]` -> `[T;]`, and a const
    /// array -> `[const T;]` so the view keeps the qualifier. Null for
    /// anything that is not an array, or with no Slice lang item.
    fn array_view(self, t: *Type?) -> *Type? {
        var *elem? = self.element_of(t)
        if elem == &null {
            return &null
        }

        if canon_has_const(t) && !canon_has_const(elem) {
            elem = self.sc->types->qualified(elem, QUAL_CONST)
        }

        return self.slice_of(elem)
    }

    /// The record whose methods the atomic `t` has: `atomic i64` ->
    /// `Atomic<i64, i64>`. The second argument is what a fetch moves the value
    /// by: a count of elements for a pointer, T for every other type. Null for a type that is no atomic, or with no Atomic lang item.
    pub fn atomic_view(self, t: *Type?) -> *Type? {
        if !canon_has_atomic(t) {
            return &null
        }

        var *v            = unwrap!(canon_unqual(t))
        var args: [*Type]
        args.push(v)
        args.push(
            if (isa<Types::PointerType>(v)) => (unwrap!(self.builtin(BuiltinKind::ISize)))
            else => v,
        )

        return self.lang_record(WellKnownType::Atomic, &args)
    }

    fn set_of(self, elem: *Type?) -> *Type? {
        if elem == &null {
            return &null
        }

        var a: [*Type]
        a.push(elem)
        return self.lang_record(WellKnownType::HashSet, &a)
    }

    fn map_of(self, k: *Type?, v: *Type?) -> *Type? {
        if k == &null || v == &null {
            return &null
        }

        var a: [*Type]
        a.push(k)
        a.push(v)
        return self.lang_record(WellKnownType::HashMap, &a)
    }

    fn string_type(self) -> *Type? {
        var a: [*Type]
        return self.lang_record(WellKnownType::String, &a)
    }

    /// Is `t` the vector/set/map/string lang record, or its structural form.
    fn is_lang(self, t: *Type?, k: WellKnownType) -> bool {
        return self.is_lang_decl(self.record_decl(t), k)
    }

    /// `t` is a generator handle: a `Yield<T>`, or the `PanicYield<T, E...>`
    /// of a generator that may panic. Its first argument is the element.
    fn is_generator_handle(self, t: *Type?) -> bool {
        return self.is_lang(t, WellKnownType::Yield) || self.is_lang(t, WellKnownType::PanicYield)
    }

    /// `rd` is the well-known record `k` or an instance of it.
    pub fn is_lang_decl(self, rd: *Decl?, k: WellKnownType) -> bool {
        var *d? = self.sc->well_known->get(k)
        if d == &null || rd == &null {
            return false
        }

        return self.pattern_of(rd) == NameLookup::representative(d)
    }

    /// The record `f` is a method of: the one whose body declares it, or
    /// the one the `extend` it is written in extends (the pattern of a
    /// generic one). Null for a free function.
    pub fn method_record(self, f: *Declarations::FunctionDecl?) -> *Decl? {
        var *ext? = decl_extension_of(f)
        if ext != &null {
            return self.extended_record(ext)
        }

        return decl_type_owner(f)
    }

    /// A generator's declared return: `-> yield T`, as WRITTEN (the
    /// qualifier is not on the canonical). It types each yielded value.
    /// A spelled-out `-> Yield<T>` is NOT one: it is an ordinary record
    /// return, which the coroutine machinery itself relies on
    /// (`get_return_object` returns a Yield<T> by value).
    fn is_generator_return(self, t: *Type?) -> bool {
        if t == &null {
            return false
        }

        return t->is_yield()
    }

    fn is_vector_like(self, t: *Type?) -> bool {
        return self.is_lang(t, WellKnownType::Vector)
    }

    fn is_map_like(self, t: *Type?) -> bool {
        return self.is_lang(t, WellKnownType::HashMap)
    }

    fn is_set_like(self, t: *Type?) -> bool {
        return self.is_lang(t, WellKnownType::HashSet)
    }

    fn is_slice(self, t: *Type?) -> bool {
        return self.is_lang(t, WellKnownType::Slice)
    }

    /// A type that borrows its elements: a slice, or the C++ views
    /// `std::basic_string_view` and `std::span`.
    fn is_borrowed_view(self, t: *Type?) -> bool {
        if self.is_slice(t) {
            return true
        }

        var d: *Decl? = self.record_decl(t)
        if d == &null || self.scope_prefix(d) != "std::" {
            return false
        }

        var name = self.decl_name(d)
        return name == "basic_string_view" || name == "span"
    }

    /// `e` is a list literal typed as a slice: a view of a backing array
    /// that lives for the statement unless a `var` initializer extends it.
    fn is_slice_literal(self, e_in: *Expr?) -> bool {
        var *e? = ExprFacts::strip_parens(e_in)
        if e == &null || !isa<ListLiteralExpr>(e) {
            return false
        }

        return e->type_ != &null && self.is_slice(e->type_)
    }

    /// `e` is a temporary array viewed as the slice `to`: the view points
    /// into storage that dies at the end of the full-expression.
    fn is_temp_array_view(self, e_in: *Expr?, to: *Type?) -> bool {
        var *e? = ExprFacts::strip_parens(e_in)
        if e == &null || e->is_poisoned() || !ExprFacts::is_temporary(e) {
            return false
        }

        return self.viewable_array(e->type_) != &null && self.is_slice(self.strip_nullable(to))
    }

    /// The slice `to` made from `e` views storage that dies with the
    /// statement: a slice literal, a temporary array, or a temporary vector
    /// (whose buffer the view points into).
    fn views_temporary(self, e_in: *Expr?, to: *Type?) -> bool {
        if !self.is_slice(self.strip_nullable(to)) {
            return false
        }

        return self.is_slice_literal(e_in) || self.views_temp_storage(e_in, to)
    }

    /// `views_temporary` minus the slice literal, whose backing array a
    /// `var` initializer extends: a temporary array or vector viewed as the
    /// slice `to` dies at the end of the full-expression wherever it lands.
    fn views_temp_storage(self, e_in: *Expr?, to: *Type?) -> bool {
        if self.is_temp_array_view(e_in, to) {
            return true
        }

        var *e? = ExprFacts::strip_parens(e_in)
        return e != &null
            && !e->is_poisoned()
            && ExprFacts::is_temporary(e)
            && self.is_vector_like(e->type_)
            && self.is_slice(self.strip_nullable(to))
    }

    pub fn is_string(self, t: *Type?) -> bool {
        return self.is_lang(t, WellKnownType::String)
    }

    /// `t` is a C string parameter a literal's static bytes may stand for:
    /// a pointer of either kind to `const c_char` (C's `const
    /// char *`) or `const u8`. Const only: the bytes are a C++ literal in
    /// read-only storage, so a `char *` that may be written is refused.
    fn is_c_string_param(self, t: *Type?) -> bool {
        // A C++ template member's `const T&` / `T&&` with T = `const char *`
        // (vector<const char*>::push_back) is the same slot: the literal
        // decays to a pointer temporary the reference binds. A non-const
        // lvalue reference cannot bind that temporary, as in C++.
        var *u? = t
        if u != &null && isa<Types::CXXLValueRefType>(u) {
            u = cast<Types::CXXLValueRefType>(u)->referee
            if !canon_has_const(u) {
                return false
            }
        } else if u != &null && isa<Types::CXXRValueRefType>(u) {
            u = cast<Types::CXXRValueRefType>(u)->referee
        }

        var *p? = self.pointee(u)
        if p == &null || !canon_has_const(p) {
            return false
        }

        var k = self.kind_of(canon_unqual(p))
        return k == BuiltinKind::CChar || k == BuiltinKind::U8
    }

    /// `e` as written is a plain string literal (not an f-string, which
    /// is built at run time, and not a byte string, which is a slice and
    /// converts to no pointer): what a C string parameter of an imported
    /// function takes without a `string` being made. The bare
    /// literal only; a parenthesized one stays a `string`.
    fn c_string_literal(self, e: *Expr?) -> *StringLiteralExpr? {
        if e == &null || e->is_poisoned() || !isa<StringLiteralExpr>(e) {
            return &null
        }

        var *s = cast<StringLiteralExpr>(e)
        if s->is_format() || s->is_bytes() {
            return &null
        }

        return s
    }

    /// `unsafe *const c_char`: what a string literal's bytes are at the C++
    /// boundary (`const char[N]`, decayed).
    pub fn c_string_ptr_type(self) -> *Type? {
        var *cc? = self.sc->types->qualified(
            self.builtin(BuiltinKind::CChar),
            QUAL_CONST,
        )

        return self.sc->types->pointer(cc, true)
    }

    /// `lit` (c_string_literal said yes) goes out as its bytes, typed
    /// c_string_ptr_type, and no `string` is built from it.
    pub fn mark_c_string(self, lit: *StringLiteralExpr) {
        lit->c_string = self.c_string_ptr_type()
    }

    /// # tuples
    ///
    /// `(A, B, ..)` is the record `TupleN<A, B, ..>` (TupleRecords): no
    /// canonical is a TupleType after T. Tuple-ness is the pattern's
    /// `tuple_arity`, by identity: a user's own `Tuple2` is not one.

    /// The tuple record decl `d` is (its pattern has an arity), else false.
    pub fn is_tuple_decl(self, d: *Decl?) -> bool {
        if d == &null {
            return false
        }

        var *s? = dyn_cast_if_present<Declarations::StructDecl>(
            self.pattern_of(NameLookup::representative(d)),
        )

        return s != &null && s->tuple_arity > 0
    }

    /// The arity of a tuple canonical, 0 for anything else.
    pub fn tuple_arity(self, t: *Type?) -> usize {
        var *d? = self.record_decl(t)
        if d == &null {
            return 0
        }

        var *s? = dyn_cast_if_present<Declarations::StructDecl>(
            self.pattern_of(NameLookup::representative(d)),
        )

        if s == &null {
            return 0
        }

        return s->tuple_arity as usize
    }

    pub fn is_tuple(self, t: *Type?) -> bool {
        return self.tuple_arity(t) > 0
    }

    /// The element types of a tuple canonical: the record's arguments, in
    /// element order (the pattern's field `_i` is typed `Ti`, which is
    /// args[i] in the instance, by construction, no substitution needed).
    pub fn tuple_elems(self, t: *Type?) -> FrozenList<*Type> {
        return self.record_args(t)
    }

    /// `record(TupleN, elems)`, or null when there is no record for that
    /// arity (no builtin root, or past TUPLE_MAX_ARITY; the caller diagnoses;
    /// TypeParse already rejects it at a written type).
    fn tuple_of(self, elems: *[*Type]) -> *Type? {
        return self.sc->tuple_record(elems)
    }

    /// Field `i` of a tuple canonical, read off the PATTERN (an instance
    /// shell has no fields until M2); null when out of range.
    fn tuple_field(self, t: *Type?, i: usize) -> *Declarations::FieldDecl? {
        var *d? = self.record_decl(t)
        if d == &null {
            return &null
        }

        var *s? = dyn_cast_if_present<Declarations::StructDecl>(
            self.pattern_of(NameLookup::representative(d)),
        )

        if s == &null || s->tuple_arity == 0 || i >= s->fields.size() {
            return &null
        }

        return s->fields[i]
    }

    /// `d` is a struct and no tuple's record: what a struct binder list
    /// (`var {r, g} = c`) names fields of.
    pub fn is_named_struct(self, d: *Decl?) -> bool {
        var *s? = dyn_cast_if_present<Declarations::StructDecl>(
            self.pattern_of(NameLookup::representative(d)),
        )

        return s != &null && s->tuple_arity == 0
    }

    /// The field of record `d` named `name`, read off the body that serves
    /// `d` (an instance finds its pattern's field); null when `d` has no
    /// member of that name or it is no field.
    pub fn field_named(self, d: *Decl?, const name: string) -> *Declarations::FieldDecl? {
        return dyn_cast_if_present<Declarations::FieldDecl>(
            self._member_in(
                NameLookup::context_of(self.sc->body_of(d)),
                name,
                false,
            ),
        )
    }

    /// # what a tuple meets element-wise
    ///
    /// No decl gives a tuple `==` or `hash`. A concrete tuple meets Eq's
    /// `op ==` and the Hash lang item's `hash` element by element, so it is
    /// Eq or Hash exactly where every element is
    /// (ConformanceChecking::_tuple_implementation), and only the tuple
    /// types a program uses ever get a row.

    /// Eq's `op ==`, read off the Hash lang item, which derives Eq; null
    /// before Hash is bound and composed.
    pub fn eq_requirement(self) -> *Declarations::FunctionDecl? {
        return self._tuple_slot(true)
    }

    /// The interface `eq_requirement` comes through: Eq.
    pub fn eq_iface(self) -> *Type? {
        return self._tuple_slot_source(true)
    }

    /// `m` is `op ==` or `hash` of the Hash lang item's composed list.
    pub fn is_tuple_requirement(self, m: *Decl?) -> bool {
        if m == &null {
            return false
        }

        var *r? = NameLookup::representative(m)
        var *e? = self._tuple_slot(true)
        var *h? = self._tuple_slot(false)
        return (e != &null && NameLookup::representative(e) == r)
            || (h != &null && NameLookup::representative(h) == r)
    }

    /// `t` is a tuple of a known size: each element that is a bounds-checked
    /// parameter (op_checked_param), nested tuples' included, is appended to
    /// `out`. False for any other type and for a tuple with an element a pack
    /// expands to, whose size is the instance's.
    pub fn tuple_params(self, t: *Type?, out: *[*Type], depth: u32 = 0) -> bool {
        if depth > 64 || !self.is_tuple(t) {
            return false
        }

        var elems = self.tuple_elems(t)
        for var i: usize = 0; i < elems.size(); ++i {
            var *x? = canon_unqual(elems[i])
            if x == &null || isa<Types::PackExpansionType>(x) || isa<Types::VariadicPackType>(x) {
                return false
            }

            if self.is_tuple(x) {
                if !self.tuple_params(x, out, depth + 1) {
                    return false
                }
            } else if self.op_checked_param(x) != &null {
                out->push(unwrap!(x))
            }
        }

        return true
    }

    /// Two values of `t` compare in an eval context with no eval operator of
    /// their own: `t` compares by a builtin operator (OperatorFacts::
    /// compares_builtin), or is a tuple of such types, whose `==` the
    /// backend writes constexpr and compares element by element in place
    /// (EmitWitness::_tuple_member). A record element's `==` goes through its
    /// witness there, which is not constexpr.
    pub fn compares_in_eval(self, t: *Type?, depth: u32 = 0) -> bool {
        var *x? = self.object_of(t)
        if OperatorFacts::compares_builtin(x) {
            return true
        }

        if depth > 64 || !self.is_tuple(x) {
            return false
        }

        var elems = self.tuple_elems(x)
        for var i: usize = 0; i < elems.size(); ++i {
            if !self.compares_in_eval(elems[i], depth + 1) {
                return false
            }
        }

        return true
    }

    /// Hash's composed requirement `op ==` (`eq`) or `hash`, the latter only
    /// in the form that takes a Hasher: a tuple feeds each element to it.
    priv fn _tuple_slot(self, eq: bool) -> *Declarations::FunctionDecl? {
        var i = self._tuple_slot_index(eq)
        if i == usize::MAX {
            return &null
        }

        return cast<Declarations::FunctionDecl>(unwrap!(self._hash_iface())->requirements.get(i)->decl)
    }

    priv fn _tuple_slot_source(self, eq: bool) -> *Type? {
        var i = self._tuple_slot_index(eq)
        if i == usize::MAX {
            return &null
        }

        return unwrap!(self._hash_iface())->requirements.get(i)->source
    }

    priv fn _hash_iface(self) -> *Declarations::InterfaceDecl? {
        if is_null_addr(self.sc->well_known) {
            return &null
        }

        var *hd? = self.sc->well_known->get(WellKnownType::Hash)
        if hd == &null {
            return &null
        }

        var *id? = dyn_cast_if_present<Declarations::InterfaceDecl>(
            NameLookup::representative(hd),
        )

        if id == &null || id->compose_state != (Declarations::ComposeState::Done as u8) {
            return &null
        }

        return id
    }

    priv fn _tuple_slot_index(self, eq: bool) -> usize {
        var *id? = self._hash_iface()
        if id == &null {
            return usize::MAX
        }

        for var i: usize = 0; i < id->requirements.size(); ++i {
            var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
                id->requirements.get(i)->decl,
            )

            if f == &null
                || f->is_poisoned()
                || !f->is_method()
                || !f->is_const()
                || f->generic_params.size() > 0 {
                continue
            }

            var others: usize = 0
            for var k: usize = 0; k < f->params.size(); ++k {
                if !is_null_addr(f->params[k]) && !f->params[k]->is_self {
                    others += 1
                }
            }

            if others != 1 {
                continue
            }

            if eq
                && f->is_operator
                && f->op_token.size() == 1
                && f->op_token[0].kind == TokenKind::OpEqualEqual {
                return i
            }

            if !eq && !f->is_operator && self.decl_name(f) == "hash" {
                return i
            }
        }

        return usize::MAX
    }

    /// Element type of a vector/set/array/slice, whichever canonical form.
    pub fn container_elem(self, t: *Type?) -> *Type? {
        var *e? = self.element_of(t)
        if e != &null {
            return e
        }

        if self.is_vector_like(t) || self.is_set_like(t) || self.is_slice(t) {
            var args = self.record_args(t)
            if args.size() > 0 {
                return args[0]
            }
        }

        return &null
    }

    fn map_key_value(self, t: *Type?, k: *(*Type?), v: *(*Type?)) -> bool {
        var *u? = canon_unqual(t)
        if u == &null {
            return false
        }

        if self.is_lang(t, WellKnownType::HashMap) {
            var args = self.record_args(t)
            if args.size() >= 2 {
                *k = args[0]
                *v = args[1]
                return true
            }
        }

        return false
    }

    /// # calls

    /// The parameter at `i` across `f`'s WHOLE redeclaration chain that
    /// specifies a default: a Kairo expression, the thunk CallLowering made
    /// of one, or an imported C++ default, or null. Defaults accumulate
    /// across a chain and RedeclMerge admits one per index, so no single link
    /// is authoritative and every reader asks here.
    fn param_default(self, f: *Declarations::FunctionDecl?, i: usize) -> *Declarations::ParamDecl? {
        if f == &null {
            return &null
        }

        var links: [*Decl]
        NameLookup::collect_chain(f, &links)
        if links.size() == 0 {
            links.push(f)
        }

        for var k: usize = 0; k < links.size(); ++k {
            var *g? = dyn_cast<Declarations::FunctionDecl>(links[k])
            if g == &null || i >= g->params.size() {
                continue
            }

            var *p = g->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->default_val != &null || p->default_thunk != &null || p->has_default {
                return p
            }
        }

        return &null
    }

    /// The type a USE of `p` has inside its function. A pack `...xs: T` is
    /// `[T;]` (Slice<T>, by value), a dependent `Slice<T>` when T is a
    /// generic parameter of the function; every other parameter is its
    /// declared canonical. Null for a TYPE pack (`fn <...T> f(...xs: T)`:
    /// one value per element, never a slice) or a type that never resolved.
    /// The declared `type_` stays the element: overload resolution ranks
    /// each pack argument against it, and CallLowering builds the slice from
    /// it.
    fn param_value_type(self, p: *Declarations::ParamDecl?) -> *Type? {
        if p == &null || p->type_ == &null || unwrap!(p->type_)->canonical == &null {
            return &null
        }

        var *c? = unwrap!(p->type_)->canonical
        if !p->is_pack {
            return c
        }

        var *elem? = canon_unqual(c)
        if elem == &null || param_is_type_pack(p) {
            return &null
        }

        return self.slice_of(elem)
    }

    /// The type `typeof e` names when `e` has type `t`: the declared type of
    /// the operand, as `var y = e` would infer it. The binding's own
    /// top-level const and a C++ reference are not part of it (`const x: i32`
    /// is an `i32`); a const behind a pointer or inside an element or a
    /// generic argument stays. The one rule every reader of a `typeof`
    /// operand's type asks: the expression form, the type form and the
    /// comparison before typing.
    pub fn typeof_operand_type(self, t: *Type?) -> *Type? {
        return self.object_of(t)
    }

    /// `b` compares two types, neither side a value: an equality with a
    /// `typeof` on either side, or with a type named on both (`T == i32`,
    /// `i32 != T`). Answered from what name resolution bound, so a pass that
    /// runs before the comparison is typed asks it as well.
    fn compares_types(self, b: *BinaryOperatorExpr) -> bool {
        var k = b->op_token.kind
        if k != TokenKind::OpEqualEqual
            && k != TokenKind::OpExclaimEqual
            && k != TokenKind::KwNotEq {
            return false
        }

        return isa_and_present<TypeOfExpr>(ExprFacts::typeof_side(b->lhs))
            || isa_and_present<TypeOfExpr>(ExprFacts::typeof_side(b->rhs))
            || (self._names_type(b->lhs) && self._names_type(b->rhs))
    }

    /// One side of an equality is a type: a primitive, the name of a type or
    /// of a type parameter, a path that ends in one (`ns::P`, `T::Item`), or
    /// a type written out (`i32?`).
    priv fn _names_type(self, side: *Expr?) -> bool {
        var *e?  = ExprFacts::typeof_side(side)
        var *tt? = dyn_cast_if_present<TypeTraitExpr>(e)
        if tt != &null {
            return tt->fact == TypeTraitKind::Itself
        }

        var d:   *Decl? = null
        var *id?        = dyn_cast_if_present<NamedIdentExpr>(e)
        var *ch?        = dyn_cast_if_present<ChainExpr>(e)
        if id != &null {
            if is_annotation(id->name.kind) {
                return true
            }

            d = id->resolved_decl
        } else if ch != &null && ch->steps.size() > 0 {
            d = ch->steps.get(ch->steps.size() - 1)->resolved_decl
        }

        var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(d)
        if gp != &null {
            return !gp->is_const_param
        }

        return isa_and_present<Declarations::ExtensionDecl>(d)
            || self.is_type_decl(NameLookup::representative(d))
    }

    /// The canonical type one side of a type comparison names, from what
    /// name and type resolution wrote: a primitive, a type parameter, the
    /// name of a type with no argument list, a type written out (`i32?`), or
    /// `typeof x` of a parameter. For a reader that runs before the
    /// comparison is typed (BinaryOperatorExpr::type_cmp_lhs is the typer's
    /// answer); null for a side only typing can name.
    fn typeof_side_type(self, side: *Expr?) -> *Type? {
        var *e?  = ExprFacts::typeof_side(side)
        var *to? = dyn_cast_if_present<TypeOfExpr>(e)
        if to != &null {
            e = self.strip_parens(to->operand)
        }

        // `typeof T == i32?`: the type is written out, resolution has its canonical.
        var *tt? = dyn_cast_if_present<TypeTraitExpr>(e)
        if to == &null && tt != &null && tt->fact == TypeTraitKind::Itself {
            return if (tt->type_arg->is_poisoned()) => (&null) else => (tt->type_arg->canonical)
        }

        var *id? = dyn_cast_if_present<NamedIdentExpr>(e)
        if id == &null || id->is_poisoned() || id->has_arg_list() {
            return &null
        }

        if is_annotation(id->name.kind) {
            return self.builtin(builtin_for_token(id->name.kind))
        }

        var *d? = id->resolved_decl
        var *p? = dyn_cast_if_present<Declarations::ParamDecl>(d)
        if p != &null {
            if to == &null {
                return &null
            }

            return self.typeof_operand_type(self.param_value_type(p))
        }

        var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(d)
        if gp != &null {
            if gp->is_const_param || gp->is_pack || gp->owner == &null {
                return &null
            }

            return self.sc->types->generic_param(
                NameLookup::representative(gp->owner),
                gp->index,
                false,
            )
        }

        var *rep? = NameLookup::representative(d)
        if !self.is_type_decl(rep) || self.generic_params_of(rep).size() > 0 {
            return &null
        }

        var *ta? = dyn_cast_if_present<Declarations::TypeAliasDecl>(rep)
        if ta != &null {
            return if (ta->aliased != &null) => (unwrap!(ta->aliased)->canonical) else => &null
        }

        var none: [*Type]
        return self.sc->types->record(rep, unsafe &none)
    }

    /// The type record or interface `d` has in its own body: `R`, or
    /// `R<T, U>` over its own parameters for a generic one.
    fn self_record(self, d: *Decl?) -> *Type? {
        var *rep?         = NameLookup::representative(d)
        var gps           = decl_generic_params(rep)
        var args: [*Type]
        for var i: usize = 0; i < gps.size(); ++i {
            if is_null_addr(gps[i]) {
                continue
            }

            args.push(
                unwrap!(self.sc->types->generic_param(
                    rep,
                    gps[i]->index,
                    gps[i]->is_pack,
                )),
            )
        }

        return self.sc->types->record(rep, unsafe &args)
    }

    /// `p`'s index in `f->params`, `self` included; usize(-1) if absent.
    fn param_index(self, f: *Declarations::FunctionDecl, p: *Declarations::ParamDecl) -> usize {
        for var i: usize = 0; i < f->params.size(); ++i {
            if f->params[i] == p {
                return i
            }
        }

        return usize::MAX
    }

    /// A lang record's constructor BY SHAPE: `nparams` non-self parameters,
    /// and for `from_slice` the single one is a Slice. Found through the lang
    /// item, never by name. LiteralTyping binds literals through it and
    /// CallLowering binds a pack's slice through it: one lookup, one answer.
    /// `inst` is the record type the call builds, when it is known: a
    /// constructor is the one of the partial specialization its arguments
    /// select (`[const X;]` is `Slice<const T>`, which C++ resolves it in),
    /// else the primary's.
    fn lang_ctor(self,
                 k:          WellKnownType,
                 nparams:    usize,
                 from_slice: bool,
                 inst:       *Type? = null) -> *Decl? {
        var *d? = self.sc->well_known->get(k)
        if d == &null {
            return &null
        }

        var *body?          = self.pattern_of(NameLookup::representative(d))
        var binds: [*Type?]
        var *sel?           = self.sc->record_partial(inst, &binds)
        if sel != &null {
            body = NameLookup::representative(sel)
        }

        var *dc? = NameLookup::context_of(body)
        if dc == &null {
            return &null
        }

        var cell = self.sc->lookup.in_context(dc, DeclName::ctor())
        if !cell.found() {
            return &null
        }

        for var i: usize = 0; i < unwrap!(cell.cell)->size(); ++i {
            var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
                unwrap!(cell.cell)->get(i),
            )

            if f == &null {
                continue
            }

            var n:    usize                     = 0
            var only: *Declarations::ParamDecl? = null
            for var p: usize = 0; p < f->params.size(); ++p {
                var *pd = f->params[p]
                if is_null_addr(pd) || pd->is_self {
                    continue
                }

                n += 1
                only = pd
            }

            if n != nparams {
                continue
            }

            if from_slice {
                if only == &null || only->type_ == &null || !self.is_slice(unwrap!(only->type_)->canonical) {
                    continue
                }
            }

            return unwrap!(cell.cell)->get(i)
        }

        return &null
    }

    /// The library's `Slice(data, len)` is C++ `constexpr`
    /// (NameResolution::_slice_constexpr), so a slice literal and a byte
    /// string are built in a constant expression. Without it neither is an
    /// eval value (SC116E).
    fn slice_builds_at_compile_time(self) -> bool {
        var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
            self.lang_ctor(WellKnownType::Slice, 2, false),
        )

        return f != &null && f->is_constexpr()
    }

    /// How a literal of lang record `k` (Vector, HashSet, HashMap) is built
    /// from elements that cannot be copied. The one place that names the
    /// members: MoveCheck asks whether the build exists, ListLiteralLowering
    /// mints the calls.
    fn literal_build(self, k: WellKnownType) -> LiteralBuild {
        var out = LiteralBuild{}
        var *d? = self.sc->well_known->get(k)
        if d == &null {
            return out
        }

        var map    = k == WellKnownType::HashMap
        var *body? = self.pattern_of(NameLookup::representative(d))
        out.ctor = self.lang_ctor(k, 0, false)
        if out.ctor == &null {
            return out
        }

        out.reserve = self._by_value_method(body, "reserve", 1)
        out.add = self._by_value_method(
            body,
            if (k == WellKnownType::Vector) => ("push") else => "insert",
            if (map) => (2 as usize) else => 1 as usize,
        )

        return out
    }

    /// The public method `name` of record `rd` with `nparams` parameters
    /// after `self`, each taken by value: not `const`, which borrows the
    /// argument and leaves the callee to copy it, and not `@inout`.
    priv fn _by_value_method(self, rd: *Decl?, const name: string, nparams: usize) -> *Decl? {
        var ms = decl_methods(rd)
        for var i: usize = 0; i < ms.size(); ++i {
            var *m = ms[i]
            if is_null_addr(m) || m->is_operator || !m->mutates_receiver() {
                continue
            }

            if m->visibility == VisibilityKind::Private
                || m->visibility == VisibilityKind::Protected
                || m->generic_params.size() != 0
                || self.decl_name(m) != name {
                continue
            }

            var n: usize = 0
            var ok       = true
            for var p: usize = 0; p < m->params.size(); ++p {
                var *pd = m->params[p]
                if is_null_addr(pd) || pd->is_self {
                    continue
                }

                n += 1
                if pd->is_const || pd->is_pack || pd->mode == ParamMode::Inout {
                    ok = false
                }
            }

            if ok && n == nparams {
                return m
            }
        }

        return &null
    }

    /// The literal `lit` is the whole initializer of the local `vd`, of
    /// `vd`'s own type, and `vd` can be written after its declaration: a
    /// literal built by LiteralBuild then fills `vd` itself, and no
    /// container is transferred out of the literal. A `const` local cannot be
    /// written, a `static` one is initialized once, and a namespace-scope
    /// variable has no statement to fill it in.
    fn literal_fills(self, vd: *Declarations::VariableDecl?, lit: *Expr?) -> bool {
        if vd == &null
            || lit == &null
            || vd->init == &null
            || vd->type_ == &null
            || lit->type_ == &null {
            return false
        }

        if vd->is_const()
            || vd->is_static()
            || vd->is_thread
            || self.strip_parens(vd->init) != lit {
            return false
        }

        var *dc? = vd->semantic_dc
        if dc != &null
            && (dc->dc_kind == DeclContextKind::TranslationUnit
                || dc->dc_kind == DeclContextKind::Module) {
            return false
        }

        var *vt? = if (unwrap!(vd->type_)->canonical != &null) => (unwrap!(vd->type_)->canonical)
                         else => vd->type_
        return canon_has_const(vt) == false && canon_unqual(vt) == canon_unqual(lit->type_)
    }

    /// A member of lang record `k` by name: the record's own, else one an
    /// `extend` block of the record's file declares (the two-word library
    /// declares most of a record's API that way). The first method of that
    /// name when `method`, else the first declaration. Null when neither
    /// scope has it: the caller owns the diagnostic.
    fn lang_member(self, k: WellKnownType, const name: string, method: bool = false) -> *Decl? {
        var *d? = self.sc->well_known->get(k)
        if d == &null {
            return &null
        }

        var *body? = self.pattern_of(NameLookup::representative(d))
        var *own?  = self._member_in(NameLookup::context_of(body), name, method)

        if own != &null {
            return own
        }

        var *home? = unwrap!(body)->semantic_dc
        if home == &null {
            return &null
        }

        self._ext_hit = &null
        var *np = &name
        for var i: usize = 0; i < home->dc_decls.size() && self._ext_hit == &null; ++i {
            var *top = *home->dc_decls.get(i)
            if is_null_addr(top) {
                continue
            }

            // The closure captures by value: a pointer, so `name` is not copied.
            for_each_unwrapped_decl(
                top,
                fn (x: *Decl) { self._ext_probe(x, body, *np, method) },
            )
        }

        return self._ext_hit
    }

    /// The member `name` the record type `t` itself declares, in the
    /// pattern its members come from: the partial specialization `t`'s
    /// arguments select (SemaContext::record_partial), where lang_member
    /// answers with the primary's, else the pattern `t` is an instance
    /// of. `[const X;]` is the `Slice<const T>` specialization, and C++
    /// resolves a member of it there. Null when `t` is no record or
    /// declares none.
    fn own_member(self, t: *Type?, const name: string) -> *Decl? {
        var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(t))
        if rt == &null || rt->decl == &null {
            return &null
        }

        var binds: [*Type?]
        var *body?          = self.sc->record_partial(t, &binds)
        if body == &null {
            body = self.pattern_of(NameLookup::representative(rt->decl))
        }

        return self._member_in(
            NameLookup::context_of(NameLookup::representative(body)),
            name,
            false,
        )
    }

    /// The position in `en`'s variant list of the variant named `name`, or
    /// -1. The enum's own table answers: a match names every variant, and a
    /// scan per arm is n^2 spellings. The scan is for a variant the table
    /// does not hold (an imported enum's) and for a name that is none.
    pub fn variant_named(self, en: *Declarations::EnumDecl, const name: string) -> i32 {
        var *dc? = NameLookup::context_of(en)
        if dc != &null {
            var imm = self.sc->imm_table()->intern_ident_copy(name)
            var cell = self.sc->lookup.in_context(
                dc,
                DeclName::ident(imm),
                name,
            )

            if cell.found() {
                var *v? = dyn_cast_if_present<Declarations::EnumVariantDecl>(
                    cell.first(),
                )

                if v != &null
                    && (v->index as usize) < en->variants.size()
                    && en->variants[v->index as usize] == v {
                    return v->index as i32
                }
            }
        }

        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if !is_null_addr(v) && self.decl_name(v) == name {
                return i as i32
            }
        }

        return -1
    }

    /// lang_member's answer from an `extend` block, written by _ext_probe.
    priv var _ext_hit: *Decl? = null

    /// `x` is an `extend` block of record pattern `body` that declares
    /// `name`: record the member, unless an earlier block already has.
    priv fn _ext_probe(self, x: *Decl, body: *Decl?, const name: string, method: bool) {
        if self._ext_hit != &null || !isa<Declarations::ExtensionDecl>(x) {
            return
        }

        var *e = cast<Declarations::ExtensionDecl>(x)
        if e->target == &null || unwrap!(e->target)->canonical == &null {
            return
        }

        var *rt? = dyn_cast_if_present<RecordType>(
            canon_unqual(unwrap!(e->target)->canonical),
        )

        if rt == &null || rt->decl == &null {
            return
        }

        if self.pattern_of(NameLookup::representative(rt->decl)) != body {
            return
        }

        self._ext_hit = self._member_in(NameLookup::context_of(x), name, method)
    }

    priv fn _member_in(self, dc: *DeclContext?, const name: string, method: bool) -> *Decl? {
        if dc == &null {
            return &null
        }

        var imm  = self.sc->imm_table()->intern_ident_copy(name)
        var cell = self.sc->lookup.in_context(dc, DeclName::ident(imm), name)
        if !cell.found() {
            return &null
        }

        if !method {
            return cell.first()
        }

        for var i: usize = 0; i < unwrap!(cell.cell)->size(); ++i {
            var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
                unwrap!(cell.cell)->get(i),
            )

            if f != &null && f->is_method() {
                return unwrap!(cell.cell)->get(i)
            }
        }

        return &null
    }

    /// # qualifiers

    fn quals(self, t: *Type) -> u8 {
        return canon_quals(t)
    }

    fn unqual(self, t: *Type) -> *Type? {
        return canon_unqual(t)
    }

    fn has_const(self, t: *Type?) -> bool {
        return canon_has_const(t)
    }

    /// Whether the object a value of type `t` names is const, through a C++
    /// reference: what a method's receiver is judged on.
    fn const_object(self, t: *Type?) -> bool {
        return canon_has_const(peel_ref(t))
    }

    fn has_volatile(self, t: *Type) -> bool {
        return canon_has_volatile(t)
    }

    /// # syntax quals
    ///
    /// Quals are excluded from canonicals by design; these read the SYNTAX
    /// node, through the TypeQual mixin every Type derives (AST/Mixin/
    /// TypeQual.k) rather than through the parser's PendingQuals accumulator,
    /// which is not visible from Sema.

    fn syntax_is_const(self, t: *Type?) -> bool {
        if t == &null {
            return false
        }

        return t->is_const()
    }

    fn syntax_is_unsafe(self, t: *Type?) -> bool {
        if t == &null {
            return false
        }

        return t->is_unsafe()
    }

    /// # default values
    ///
    /// Whether a value of a type can be built from nothing is
    /// Substitution::why_no_default: an instance's fields and bases are its
    /// pattern's read through its arguments, and the substitution that
    /// reads them sits above this file. What is here is the part of the
    /// question a declaration answers alone.

    /// True when whether `t` has a default is the instance's to answer:
    /// a generic parameter or an associated type, or a record with no
    /// declared constructor (a tuple) whose generic arguments include one,
    /// since its implicit default rests on its fields.
    /// Substitution::why_no_default answers empty for every such type; an
    /// array, a pointer and `T?` answer the same at every instance and are
    /// not included.
    fn default_is_dependent(self, t: *Type?) -> bool {
        return self._default_is_dependent(t, 0)
    }

    priv fn _default_is_dependent(self, t: *Type?, depth: u32) -> bool {
        var *u? = canon_unqual(t)
        if u == &null || depth > 16 || !u->is_dependent() {
            return false
        }

        match u->kind {
            case TypeKind::GenericParamType {
                return !cast<Types::GenericParamType>(u)->is_pack
            } case TypeKind::AssocType {
                return true
            } case TypeKind::RecordType {
                0
            } default {
                return false
            }
        }

        var *rd? = self.default_record(u)
        if rd == &null || self.declares_ctor(rd) {
            return false
        }

        var *r = cast<RecordType>(u)
        for var i: usize = 0; i < r->args.size(); ++i {
            if self._default_is_dependent(r->args[i], depth + 1) {
                return true
            }
        }

        return false
    }

    /// `rd` is a Kairo class or struct whose fields are held to a default
    /// at its declaration: it declares no constructor, so every field the
    /// implicit default constructor builds from nothing needs a type with a
    /// default (Substitution::why_field_has_no_default), and one without is
    /// an error at the field. A generic record is checked once, at its
    /// pattern: a dependent field answers empty there, as every dependent
    /// type does, and is judged where an instance is built from nothing.
    /// Not an instance or a member of one (its pattern is checked), an
    /// imported record (clang decides), an enum's payload or layout record,
    /// or a tuple. The one predicate InitCheck reports by and
    /// Substitution::why_no_default stays quiet by, so a record never gets
    /// the error at both or at neither.
    fn fields_checked_at_decl(self, rd: *Decl?) -> bool {
        if rd == &null
            || decl_is_instance(rd)
            || decl_is_imported(rd)
            || self.sc->only_forward(rd) {
            return false
        }

        if isa<Declarations::StructDecl>(rd) {
            var *sd = cast<Declarations::StructDecl>(rd)
            if sd->is_adt_payload || sd->tuple_arity > 0 {
                return false
            }
        } else if !isa<Declarations::ClassDecl>(rd) {
            return false
        }

        var *dc? = rd->semantic_dc
        if dc != &null && dc->dc_kind == DeclContextKind::Enum {
            return false
        }

        // A member record of an instance is checked once, in its pattern.
        var *owner? = decl_type_owner(rd)
        while owner != &null {
            if decl_is_instance(owner) {
                return false
            }

            owner = decl_type_owner(owner)
        }

        return !self.declares_ctor(rd)
    }

    /// The Kairo class the base written `base` names, when whether it can
    /// be built from nothing is judged where the deriving class is declared
    /// (BaseInitCheck): null for a base a generic parameter decides (each
    /// instance's), an imported one (clang's) and one only forward-declared
    /// (the by-value check's error). A class that declares no constructor
    /// reports such a base at its own declaration (SC181E), so a use of the
    /// class is not a second error for it. The one predicate BaseInitCheck
    /// reports by and Substitution::why_no_default stays quiet by.
    fn base_checked_at_decl(self, base: *Type?) -> *Decl? {
        if base == &null || base->canonical == &null {
            return &null
        }

        var *c? = canon_unqual(base->canonical)
        if c == &null || c->is_dependent() {
            return &null
        }

        var *rd? = self.default_record(c)
        if rd == &null || !isa<Declarations::ClassDecl>(rd) || self.sc->only_forward(rd) {
            return &null
        }

        return rd
    }

    /// `d` (class or struct) declares a constructor of any kind: one named
    /// after it, a transfer (`@copy` / `@move`) included, deleted included.
    /// Any of them suppresses the implicit default constructor, as a
    /// user-declared constructor of any kind does in C++, which is what
    /// the emitted class has to agree with.
    fn declares_ctor(self, d: *Decl) -> bool {
        var nm = self.decl_name(d)
        var ms = decl_methods(d)
        for var i: usize = 0; i < ms.size(); ++i {
            var *m = ms[i]
            if is_null_addr(m) || m->is_operator || m->adt_role != Declarations::AdtRole::None {
                continue
            }

            if self.decl_name(m) == nm {
                return true
            }
        }

        return false
    }

    /// The Kairo enum with payloads `t` names (its pattern), else null.
    fn payload_enum(self, t: *Type?) -> *Declarations::EnumDecl? {
        return payload_enum_of(t)
    }

    /// A Kairo class or struct, pattern side (an instance's selected partial,
    /// else its primary), as the default-value question sees it. Null for
    /// an imported C++ record (clang decides), an enum, a
    /// dependent type.
    fn default_record(self, t: *Type?) -> *Decl? {
        var *d? = self.record_decl(t)
        if d == &null || decl_is_instance(d) && decl_is_imported(decl_pattern(d)) {
            return &null
        }

        // built by the body that serves it, a dependent `F<*T>` too when
        // its arguments already select a partial: that body's constructors
        // and fields
        var *rd? = self.sc->record_body(t)
        if rd == &null || decl_is_imported(rd) {
            return &null
        }

        if (!isa<Declarations::ClassDecl>(rd)) && !isa<Declarations::StructDecl>(rd) {
            return &null
        }

        return rd
    }

    /// The constructor of class or struct `d` callable with no arguments:
    /// not an operator, not a transfer (`@copy`/`@move` build from another
    /// value, not from none), every parameter but `self` defaulted.
    fn default_ctor_of(self, d: *Decl) -> *Declarations::FunctionDecl? {
        var nm = self.decl_name(d)
        var ms = decl_methods(d)
        for var i: usize = 0; i < ms.size(); ++i {
            var *m = ms[i]
            if is_null_addr(m) || m->is_operator || m->adt_role != Declarations::AdtRole::None {
                continue
            }

            if m->transfer != Declarations::TransferKind::NotTransfer || self.decl_name(m) != nm {
                continue
            }

            if self.takes_no_args(m) {
                return m
            }
        }

        return &null
    }

    /// `f` is callable with no arguments: every parameter but `self` is
    /// defaulted or a pack, which takes none.
    pub fn takes_no_args(self, f: *Declarations::FunctionDecl) -> bool {
        for var j: usize = 0; j < f->params.size(); ++j {
            var *p = f->params[j]
            if p->is_self || p->is_pack {
                continue
            }

            // A module lowered first has moved the default into its function.
            if p->default_val == &null && p->default_thunk == &null && !p->has_default {
                return false
            }
        }

        return true
    }

    /// SC079E's message for a list literal of `count` elements that is the
    /// fixed array `at`, or "" when it fits: at least one element, and
    /// exactly the extent once it is known. An extent over a value
    /// parameter is known only at an instance, where `at` is the
    /// substituted type.
    pub fn list_extent_error(self, at: *Types::FixedArrayType, count: usize) -> string {
        if count == 0 {
            return "an array literal needs at least one element"
        }

        if at->extent_param == &null && at->size_bits != (count as u64) {
            return f"array literal has {count} element(s), but '{self.str(at)}' needs {at->size_bits}"
        }

        return ""
    }

    /// The fewest bytes a value of `t` takes, which is what a size check
    /// can state without asking the backend: 0 for a zero-sized type and
    /// for one still dependent (nothing is known yet), the exact size of a
    /// builtin, a pointer and an array of those, and 1 for any other type,
    /// whose layout only the backend knows and which is never smaller.
    pub fn min_size_bytes(self, t: *Type?) -> u64 {
        if t == &null || self.is_zero_sized(t) {
            return 0
        }

        var *c? = canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )

        if c == &null || c->is_dependent() || c->is_instantiation_dependent() {
            return 0
        }

        if isa<Types::FixedArrayType>(c) {
            var *fa = cast<Types::FixedArrayType>(c)
            if !fa->has_number() {
                return 0
            }

            var each = self.min_size_bytes(fa->element)
            if each != 0 && fa->size_bits > u64::MAX / each {
                return u64::MAX
            }

            return each * fa->size_bits
        }

        var bytes: u64 = 1
        if isa<BuiltinType>(c) && cast<BuiltinType>(c)->lang_decl == &null {
            bytes = c->size_bits / 8
        }

        if isa<Types::PointerType>(c) {
            bytes = c->size_bits / 8
        }

        return if (bytes == 0) => 1 else => bytes
    }

    /// The most bytes one object may take on this target: the clang limit,
    /// the width of `size_t` capped at 61 bits (ConstantArrayType::getMaxSizeBits),
    /// so a size is at most 2^bits - 1.
    pub fn max_object_bytes(self) -> u64 {
        var bits = self.pointer_width()
        if bits > 61 {
            bits = 61
        }

        var one: u64 = 1
        return (one << (bits as u64)) - 1
    }

    /// The error text for `[elem; extent]` when it is larger than the largest
    /// object of the target, or "" when it fits. A zero-sized element fits
    /// at any length. The product is never formed: `extent` is compared with
    /// the most elements of that size one object holds, so a size that
    /// would wrap 64 bits is too large like any other.
    pub fn array_too_large(self, elem: *Type?, extent: u64) -> string {
        var each  = self.min_size_bytes(elem)
        var limit = self.max_object_bytes()
        if each == 0 || extent <= limit / each {
            return ""
        }

        var unit = if (each == 1) => "byte" else => "bytes"
        return f"an array of {extent} elements, each at least {each} {unit}, is larger than the largest object on {self.sc->target_name()}, {limit} bytes"
    }

    /// The list literal an array field is initialized with, when
    /// FieldInitLowering lowers it one leaf element at a time (a thunk
    /// each): an instance or static field, its element an array again
    /// (`[[i32; 2]; 2]`) as long as every nested element is a list literal
    /// too. Null for every other initializer: an eval field's (SC116E: its
    /// consteval definition waits on a single thunk, Compiler/Spec/Eval.md#eval-bindings), and one
    /// that copies an array (SC083E, reject_array_copy; the typer has
    /// already said so).
    fn array_field_list(self, f: *Declarations::FieldDecl?) -> *ListLiteralExpr? {
        if f == &null || f->init == &null || f->is_eval() || f->type_ == &null {
            return &null
        }

        var *c? = canon_unqual(unwrap!(f->type_)->canonical)
        if c == &null || !isa<Types::FixedArrayType>(c) {
            return &null
        }

        var *e? = self.strip_parens(f->init)
        if e == &null || !isa<ListLiteralExpr>(e) {
            return &null
        }

        if !self._nested_lists(cast<ListLiteralExpr>(e), c) {
            return &null
        }

        return cast<ListLiteralExpr>(e)
    }

    /// Every element of `lit` whose type `at` says is an array is a
    /// list literal of its own, to the innermost level.
    priv fn _nested_lists(self, lit: *ListLiteralExpr, at: *Type) -> bool {
        var *el? = canon_unqual(cast<Types::FixedArrayType>(at)->element)
        if el == &null || !isa<Types::FixedArrayType>(el) {
            return true
        }

        for var i: usize = 0; i < lit->elements.size(); ++i {
            var *e? = self.strip_parens(lit->elements[i])
            if e == &null || !isa<ListLiteralExpr>(e) {
                return false
            }

            if !self._nested_lists(cast<ListLiteralExpr>(e), el) {
                return false
            }
        }

        return true
    }

    /// The leaf elements of an array field's list literal (array_field_list
    /// said yes), in row-major order, appended to `out`; the innermost
    /// element type is the return.
    fn array_field_leaves(self, lit: *ListLiteralExpr, at: *Type?, out: *[*Expr]) -> *Type? {
        // `[x; N]` gives the one node `x` N times: its thunk is called once
        // per element
        var rep  = lit->repeat_count != &null
        var *el? = canon_unqual(cast<Types::FixedArrayType>(unwrap!(at))->element)
        if el == &null || !isa<Types::FixedArrayType>(el) {
            for var i: usize = 0; i < lit->length(); ++i {
                out->push(lit->elements[if (rep) => (0 as usize) else => i])
            }

            return cast<Types::FixedArrayType>(unwrap!(at))->element
        }

        var leaf: *Type? = null
        for var i: usize = 0; i < lit->length(); ++i {
            leaf = self.array_field_leaves(
                cast<ListLiteralExpr>(
                    unwrap!(self.strip_parens(lit->elements[if (rep) => (0 as usize) else => i])),
                ),
                el,
                out,
            )
        }

        return leaf
    }

    /// Some list literal in `e`, an array initializer, or one nested in
    /// it, was rejected already (SC083E on a copied element, say): the
    /// typer has spoken, and no gate needs to.
    fn array_init_poisoned(self, e_in: *Expr?) -> bool {
        var *e? = self.strip_parens(e_in)
        if e == &null {
            return false
        }

        if e->is_poisoned() {
            return true
        }

        if !isa<ListLiteralExpr>(e) {
            return false
        }

        var *lit = cast<ListLiteralExpr>(e)
        for var i: usize = 0; i < lit->elements.size(); ++i {
            if self.array_init_poisoned(lit->elements[i]) {
                return true
            }
        }

        return false
    }

    /// # expr helpers

    pub fn strip_parens(self, e: *Expr?) -> *Expr? {
        return ExprFacts::strip_parens(e)
    }

    /// `e` names a type pack parameter (`xs` of `...xs: T`), or null.
    pub fn type_pack_ref(self, e: *Expr?) -> *Declarations::ParamDecl? {
        var *id? = dyn_cast_if_present<NamedIdentExpr>(
            ExprFacts::strip_parens(e),
        )

        if id == &null {
            return &null
        }

        var *p? = dyn_cast_if_present<Declarations::ParamDecl>(
            unwrap!(id)->resolved_decl,
        )

        return if (param_is_type_pack(p)) => (p) else => &null
    }

    /// What name `x` resolved to: `f`, `f<T>`, the last step of `ns::f` or
    /// `a.f`; null for any other expression.
    pub fn name_decl(self, x: *Expr?) -> *Decl? {
        var *id? = dyn_cast_if_present<NamedIdentExpr>(x)
        if id != &null {
            return id->resolved_decl
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(x)
        if ch != &null && ch->steps.size() > 0 {
            return ch->steps.get(ch->steps.size() - 1)->resolved_decl
        }

        return &null
    }

    /// # rendering

    /// `t` as a Kairo RETURN type: a C++ reference is spelled the way a
    /// Kairo definition writes it (`T&` is `ffi::ref<T>`, `const T&` is
    /// `ffi::ref<const T>`, `T&&` is `ffi::mref<T>`); anything else as
    /// str() spells it. The fix-its and the hover's `->` read it, so the
    /// spelling they offer is the one the parser takes back.
    pub fn return_str(self, t: *Type?) -> string {
        if t != &null && isa<Types::CXXLValueRefType>(t) {
            return "ffi::ref<" + self.str(
                cast<Types::CXXLValueRefType>(t)->referee,
            ) + ">"
        }

        if t != &null && isa<Types::CXXRValueRefType>(t) {
            return "ffi::mref<" + self.str(
                cast<Types::CXXRValueRefType>(t)->referee,
            ) + ">"
        }

        return self.str(t)
    }

    /// The fix-it text that makes the written return type `written` return
    /// `want` (a canonical), as return_str spells it, but keeping the
    /// user's own spelling of the referenced type when it is the same type
    /// (`cxx::std::string` stays that; str() would print the instance as
    /// `basic_string<c_char, ...>`, which does not parse back). Only the
    /// reference kind and the `const` change then.
    pub fn return_fix(self, written: *Type?, want: *Type?) -> string {
        var *core? = written
        if written != &null && isa<Types::CXXLValueRefType>(written) {
            core = cast<Types::CXXLValueRefType>(written)->referee
        } else if written != &null && isa<Types::CXXRValueRefType>(written) {
            core = cast<Types::CXXRValueRefType>(written)->referee
        }

        var *wc?   = canon_unqual(want)
        var *wr?   = wc
        var wconst = false
        if wc != &null && isa<Types::CXXLValueRefType>(wc) {
            wr     = cast<Types::CXXLValueRefType>(wc)->referee
            wconst = canon_has_const(wr)
        } else if wc != &null && isa<Types::CXXRValueRefType>(wc) {
            wr     = cast<Types::CXXRValueRefType>(wc)->referee
            wconst = canon_has_const(wr)
        }

        if core == &null
            || core->canonical == &null
            || (!core->range.is_valid())
            || canon_unqual(core->canonical) != canon_unqual(wr) {
            return self.return_str(want)
        }

        var text = self.sc->ctx->get_spelling(core->range)
        if text.starts_with("const ") {
            text = text[6..].copy()
        }

        var cv = if (wconst) => ("const ") else => ""
        if wc != &null && isa<Types::CXXLValueRefType>(wc) {
            return "ffi::ref<" + cv + text + ">"
        }

        if wc != &null && isa<Types::CXXRValueRefType>(wc) {
            return "ffi::mref<" + cv + text + ">"
        }

        return text
    }

    /// `a::b::`: the modules and records `d` is declared in, outermost
    /// first, each followed by `::`. An inline module is left out, as it is
    /// from a written path (`std::basic_string_view`, not `std::__1::...`).
    pub fn scope_prefix(self, d: *Decl?) -> string {
        var s    = ""
        var *dc? = if (d != &null) => (unwrap!(d)->semantic_dc) else => &null
        while dc != &null {
            var *o? = unwrap!(dc)->owner_decl()
            if o == &null {
                break
            }

            var *m? = dyn_cast_if_present<Declarations::ModuleDecl>(o)
            if m == &null || !unwrap!(m)->is_inline {
                s = self.decl_name(o) + "::" + s
            }

            dc = unwrap!(o)->semantic_dc
        }

        return s
    }

    /// Every record `t` names, its arguments, enclosing instance and
    /// element types included: the name str() prints and its scope_prefix.
    priv fn _records_in(self, t: *Type?, names: *[string], scopes: *[string]) {
        var *c? = canon_unqual(t)
        if c == &null {
            return
        }

        if isa<RecordType>(c) {
            var *r = cast<RecordType>(c)
            names->push(self.decl_name(r->decl))
            scopes->push(self.scope_prefix(r->decl))
            self._records_in(r->outer, names, scopes)
            for var i: usize = 0; i < r->args.size(); ++i {
                self._records_in(r->args[i], names, scopes)
            }

            return
        }

        if isa<Types::PointerType>(c) {
            self._records_in(
                cast<Types::PointerType>(c)->pointee,
                names,
                scopes,
            )
        } else if isa<Types::NullableType>(c) {
            self._records_in(cast<Types::NullableType>(c)->inner, names, scopes)
        } else if isa<Types::VectorType>(c) {
            self._records_in(cast<Types::VectorType>(c)->element, names, scopes)
        } else if isa<Types::SetType>(c) {
            self._records_in(cast<Types::SetType>(c)->element, names, scopes)
        } else if isa<Types::MapType>(c) {
            self._records_in(cast<Types::MapType>(c)->key, names, scopes)
            self._records_in(cast<Types::MapType>(c)->value, names, scopes)
        } else if isa<Types::FixedArrayType>(c) {
            self._records_in(
                cast<Types::FixedArrayType>(c)->element,
                names,
                scopes,
            )
        }
    }

    /// Why `a` and `b` do not convert when they are pointers to one place
    /// type but for `atomic`, at any level; "" when that is not the reason.
    pub fn atomic_mismatch(self, a: *Type?, b: *Type?) -> string {
        var *ap? = self.pointee(self.strip_nullable(canon_unqual(a)))
        var *bp? = self.pointee(self.strip_nullable(canon_unqual(b)))
        if ap == &null || bp == &null {
            return ""
        }

        if canon_has_atomic(ap) == canon_has_atomic(bp) {
            return self.atomic_mismatch(ap, bp)
        }

        if isa_and_present<Types::GenericParamType>(canon_unqual(ap))
            || isa_and_present<Types::GenericParamType>(canon_unqual(bp)) {
            return "generic code reads and writes its type parameter as a plain value"
        }

        return if (self.same_unqual(
                   canon_unqual(ap),
                   canon_unqual(bp),
               )) => ("a write through a plain pointer would not be atomic")
               else => ""
    }

    /// `t` as a message that also quotes `other` spells it. When one record
    /// name stands for records of two scopes across the pair
    /// (`fmt::basic_string_view` against `std::basic_string_view`, or two
    /// `sv` in two namespaces), every record is spelled with its scope
    /// path: without it the message reads as a type refused against itself.
    /// Otherwise it is str(t), as every other message spells it.
    pub fn str_apart(self, t: *Type?, other: *Type?) -> string {
        var names:  [string]
        var scopes: [string]
        self._records_in(t, &names, &scopes)
        var mine = names.size()
        self._records_in(other, &names, &scopes)
        var clash = false
        for var i: usize = 0; i < mine && !clash; ++i {
            for var j: usize = mine; j < names.size(); ++j {
                if names[i] == names[j] && scopes[i] != scopes[j] {
                    clash = true
                    break
                }
            }
        }

        if !clash {
            return self.str(t)
        }

        var sp      = ScopePaths(&self)
        var *saved? = self.paths
        self.paths = &sp
        var s = self.str(t)
        self.paths = saved
        return s
    }

    /// The name an f-string address print shows for a value of type `v`
    /// (`i32 @ 0x...`, `Plain @ 0x...`): a pointer's pointee, any other
    /// value's own type. A concrete hole and each generic instance's both
    /// spell it here, so they agree.
    pub fn addr_name(self, v: *Type?) -> string {
        var *p? = self.pointee(v)
        var *n? = if (p != &null) => (p) else => v
        self._closed_fn = n != &null && isa_and_present<Types::FunctionPointerType>(canon_unqual(n))
        var s = self.str_plain(n)
        self._closed_fn = false
        return s
    }

    /// str() for a text that is compared, kept in a fact or written into
    /// generated code. A diagnostic's str() may name an imported
    /// specialization by the alias its library prefers
    /// (ForeignInstantiate::preferred_alias), which it has only once a header
    /// that names it is imported; this spelling does not change.
    pub fn str_plain(self, t: *Type?) -> string {
        var saved = self._plain
        self._plain = true
        var s = self.str(t)
        self._plain = saved
        return s
    }

    /// An imported specialization its library names (libc++'s
    /// preferred_name) is written as that alias's path, as clang prints it:
    /// `cxx::std::string_view`. "" for any other type.
    pub fn imported_alias(self, t: *Type?) -> string {
        if t == &null || !isa<RecordType>(t) {
            return ""
        }

        var *r = cast<RecordType>(t)
        if r->args.size() == 0
            || self.sc->foreign == &null
            || !decl_is_imported(decl_instantiated_from(r->decl)) {
            return ""
        }

        return unwrap!(self.sc->foreign)->preferred_alias(r->decl)
    }

    /// The source text of `e`, for a diagnostic.
    pub fn spelled(self, e: *Expr) -> string {
        return self.spelled(e->range)
    }

    /// The source text of `r`, a range an expression starts, for a diagnostic.
    pub fn spelled(self, r: SourceRange) -> string {
        var text = self.sc->ctx->get_spelling(r)
        // A chain whose base is parenthesized (`(*p).b`) has a range that
        // starts inside the parentheses: each `)` with no `(` before it
        // gets its `(` back, outside quoted text.
        var depth: i64   = 0
        var open:  usize = 0
        var quote: u8    = 0
        for var i: usize = 0; i < text.size(); ++i {
            var c = text.data()[i] as u8
            if quote != 0 {
                if c == ('\\' as u8) {
                    ++i
                } else if c == quote {
                    quote = 0
                }
            } else if c == ('"' as u8) || c == ('\'' as u8) {
                quote = c
            } else if c == ('(' as u8) {
                depth += 1
            } else if c == (')' as u8) {
                if depth == 0 {
                    open += 1
                } else {
                    depth -= 1
                }
            }
        }

        var out = ""
        for var k: usize = 0; k < open; ++k {
            out.push('(')
        }

        out += text
        return out
    }

    pub fn str(self, t: *Type?) -> string {
        if t == &null {
            return "<unknown>"
        }

        match t->kind {
            case TypeKind::BuiltinType {
                return cast<BuiltinType>(t)->spelling()
            } case TypeKind::LaneVectorType {
                return cast<LaneVectorType>(t)->spelling()
            } case TypeKind::LaneQueryType {
                var *q = cast<LaneQueryType>(t)
                var w  = if (q->is_mask) => ("mask") else => "lane"
                return f"__builtin_simd_{w}<{self.str(q->base)}>"
            } case TypeKind::RecordType {
                // A lang container prints as the SUGAR it was written as:
                // `[i32]`, not `Vector<i32>`. Every diagnostic quotes this, so
                // the spelling a user sees is the one they typed.
                if self.is_slice(t) {
                    var sa = self.record_args(t)
                    if sa.size() > 0 {
                        return "[" + self.str(sa[0]) + ";]"
                    }
                }

                if self.is_vector_like(t) {
                    var va = self.record_args(t)
                    if va.size() > 0 {
                        return "[" + self.str(va[0]) + "]"
                    }
                }

                if self.is_set_like(t) {
                    var ea = self.record_args(t)
                    if ea.size() > 0 {
                        return "{" + self.str(ea[0]) + "}"
                    }
                }

                if self.is_map_like(t) {
                    var ma = self.record_args(t)
                    if ma.size() >= 2 {
                        return "{" + self.str(ma[0]) + ": " + self.str(ma[1]) + "}"
                    }
                }

                if self.is_string(t) {
                    return to_string(WellKnownType::String)
                }

                if !self._plain && self.is_lang(t, WellKnownType::Atomic) {
                    var aa = self.record_args(t)
                    if aa.size() > 0 {
                        return "atomic " + self.str(aa[0])
                    }
                }

                // A tuple prints as it is written, `(i32, f64)`: every
                // golden and every message that quotes one reads so.
                if self.is_tuple(t) {
                    var ta = self.record_args(t)
                    var s  = "("
                    for var i: usize = 0; i < ta.size(); ++i {
                        if i > 0 {
                            s += ", "
                        }

                        s += self.str(ta[i])
                    }

                    return s + ")"
                }

                var *r = cast<RecordType>(t)
                // Keys and emitted text use str_plain.
                if !self._plain {
                    var al = self.imported_alias(t)
                    if !al.is_empty() {
                        return al
                    }
                }

                var s = self.decl_name(r->decl)
                // `L<i32>::P`: named through its enclosing instance.
                var *paths? = self.paths
                if r->outer != &null {
                    s = self.str(r->outer) + "::" + s
                } else if paths != &null {
                    s = paths->prefix(r->decl) + s
                }

                if r->args.size() > 0 {
                    s += "<"
                    for var i: usize = 0; i < r->args.size(); ++i {
                        if i > 0 {
                            s += ", "
                        }

                        s += self.str(r->args[i])
                    }

                    s += ">"
                }

                return s
            } case TypeKind::PointerType {
                var *p  = cast<Types::PointerType>(t)
                var pre = if (p->is_unsafe_ptr) => ("unsafe *") else => "*"
                // `*T?` reads as a nullable pointer, so a pointer TO a
                // nullable is written the only way that parses back to it.
                if isa<Types::NullableType>(p->pointee) {
                    return pre + "(" + self.str(p->pointee) + ")"
                }

                return pre + self.str(p->pointee)
            }

            // `T??` is the `??` operator and `fn () -> T?` returns a `T?`, so
            // a nullable of either is written the only way that parses back.
            case TypeKind::NullableType {
                var *inner = cast<Types::NullableType>(t)->inner
                var s      = self.str(inner)
                if isa_and_present<Types::NullableType>(canon_unqual(inner))
                    || s.starts_with("fn (")
                    || s.starts_with("fn(")
                    || s.starts_with("unsafe fn (")
                    || s.starts_with("unsafe fn(") {
                    return "(" + s + ")?"
                }

                return s + "?"
            } case TypeKind::VectorType {
                return "[" + self.str(cast<Types::VectorType>(t)->element) + "]"
            } case TypeKind::SetType {
                return "{" + self.str(cast<Types::SetType>(t)->element) + "}"
            } case TypeKind::MapType {
                var *m = cast<Types::MapType>(t)
                return "{" + self.str(m->key) + ": " + self.str(m->value) + "}"
            } case TypeKind::FixedArrayType {
                var *a = cast<Types::FixedArrayType>(t)
                if a->is_incomplete {
                    return "[" + self.str(a->element) + ";]"
                }

                if a->runtime_extent {
                    return "[" + self.str(a->element) + "; runtime]"
                }

                if a->extent_param != &null {
                    return "[" + self.str(a->element) + "; " + self.str(
                        a->extent_param,
                    ) + "]"
                }

                return f"[{self.str(a->element)}; {a->size_bits}]"
            }

            // A generic VALUE argument (`4` of `Ring<4, i32>`).
            case TypeKind::TypeExpr {
                var *v = cast<Types::TypeExpr>(t)
                if !v->is_value {
                    return "<value>"
                }

                if v->is_exact() {
                    return if (v->vneg) => (f"-{v->vmag}") else => f"{v->vmag}"
                }

                // A computed value (Compiler/Spec/Eval.md#value-nodes), as Kairo would write it.
                match v->vop {
                    case Types::ValueOp::Decl {
                        // As written: `Box<i64>::K` through its record.
                        if v->vty != &null {
                            return self.str(v->vty) + "::" + self.decl_name(
                                v->vdecl,
                            )
                        }

                        return self.decl_name(v->vdecl)
                    } case Types::ValueOp::Call {
                        // As written: through the record that carries the
                        // path's arguments (`Box<i64>::sz()`, `Cfg<i32>(4)`).
                        var nexp = v->vmag as usize
                        var s    = self.decl_name(v->vdecl)
                        if v->vty != &null {
                            var isrec = isa_and_present<Declarations::ClassDecl>(
                                v->vdecl,
                            )
                                || isa_and_present<Declarations::StructDecl>(
                                    v->vdecl,
                                )

                            s = if (isrec) => (self.str(v->vty)) else => self.str(v->vty) + "::" + s
                        }

                        if nexp > 0 {
                            s += "<"
                            for var i: usize = 0; i < nexp; ++i {
                                if i > 0 {
                                    s += ", "
                                }

                                s += self.str(v->vops[i])
                            }

                            s += ">"
                        }

                        s += "("
                        for var i: usize = nexp; i < v->vops.size(); ++i {
                            if i > nexp {
                                s += ", "
                            }

                            s += self.str(v->vops[i])
                        }

                        return s + ")"
                    } case Types::ValueOp::Unary {
                        return OperatorFacts::cxx_symbol(v->vtok) + self.str(
                            v->vops[0],
                        )
                    } case Types::ValueOp::Binary {
                        return "(" + self.str(v->vops[0]) + " " + OperatorFacts::cxx_symbol(
                            v->vtok,
                        ) + " " + self.str(v->vops[1]) + ")"
                    } case Types::ValueOp::List {
                        var *rd? = self.record_decl(v->vty)
                        var tuple = self.is_tuple(v->vty) || v->vtok == TokenKind::OpLParen
                        var fields = if (rd != &null && !tuple) => (decl_fields(
                                         rd,
                                     ))
                                     else => create_empty_frozen_list<*Declarations::FieldDecl>()
                        var s         = ""
                        var at: usize = 0
                        // a class's bases lead its fields, and have no name
                        var own: usize = 0
                        for var k: usize = 0; k < fields.size(); ++k {
                            if !fields[k]->is_static() && !fields[k]->is_eval() {
                                own += 1
                            }
                        }

                        for var i: usize = 0; i < v->vops.size(); ++i {
                            if i > 0 {
                                s += ", "
                            }

                            if i + own < v->vops.size() {
                                s += self.str(v->vops[i])
                                continue
                            }

                            while at < fields.size()
                                && (fields[at]->is_static() || fields[at]->is_eval()) {
                                at += 1
                            }

                            if at < fields.size() {
                                s += self.decl_name(fields[at]) + ": "
                                at += 1
                            }

                            s += self.str(v->vops[i])
                        }

                        if tuple {
                            return f"({s})"
                        }

                        return if (rd != &null) => (self.str(v->vty) + " { " + s + " }")
                               else => f"[{s}]"
                    } case Types::ValueOp::Member {
                        return f"{self.str(v->vops[0])}.{self.decl_name(v->vdecl)}"
                    } case Types::ValueOp::SizeOf {
                        return f"sizeof {self.str(v->vops[0])}"
                    } case Types::ValueOp::AlignOf {
                        return f"alignof {self.str(v->vops[0])}"
                    } case Types::ValueOp::Element {
                        return f"{self.str(v->vops[0])}[{self.str(v->vops[1])}]"
                    } case Types::ValueOp::Float {
                        return float_shown(self.kind_of(v->vty), v->text())
                    } case Types::ValueOp::Cast {
                        var *s? = v->scalar()
                        if s != &null && self.is_bool(v->vty) {
                            return if (s->vmag != 0) => ("true") else => "false"
                        }

                        if v->vtok == TokenKind::OpLBrace { // implicit.
                            return self.str(v->vops[0])
                        }

                        return "(" + self.str(v->vops[0]) + " as " + self.str(
                            v->vty,
                        ) + ")"
                    } case Types::ValueOp::LaneCount {
                        return f"__builtin_simd_lane_count<{self.str(v->vops[0])}>()"
                    } case Types::ValueOp::Str {
                        // The bytes as a literal: printable ASCII as is, the
                        // rest (and `"` / `\`) escaped as `\xNN`.
                        var digits = "0123456789abcdef"
                        var s      = "\""
                        for var i: usize = 0; i < (v->vmag as usize); ++i {
                            var b = v->vbytes[i]
                            if b >= (0x20 as u8)
                                && b < (0x7f as u8)
                                && b != (0x22 as u8)
                                && b != (0x5c as u8) {
                                s.push(b)
                                continue
                            }

                            s += "\\x"
                            s.push(digits.data()[(b >> (4 as u8)) as usize])
                            s.push(digits.data()[(b & (15 as u8)) as usize])
                        }

                        s += "\""
                        return s
                    } default {
                        return "<value>"
                    }
                }
            }

            // No TupleType arm: a tuple canonical is its record (above);
            // a syntax TupleType falls to the default and prints its canonical.
            case TypeKind::FunctionPointerType {
                var *f = cast<Types::FunctionPointerType>(t)
                // A convention implies raw, so its type is written without
                // `unsafe`: `fn (u64) @preserve_most -> u64`.
                var s: string = if (f->is_raw && f->call_conv == 0) => ("unsafe fn") else => "fn"
                s += if (self._closed_fn) => ("(") else => " ("
                if f->is_noexcept {
                    s = LangAttrs::at(
                        LangAttrs::unwind(),
                    ) + "(" + LangAttrs::unwind_never() + ") " + s
                }

                for var i: usize = 0; i < f->params.size(); ++i {
                    if i > 0 {
                        s += ", "
                    }

                    // the mode is in the canonical, so it is in the spelling:
                    // `fn(@inout i32)` and `fn(i32)` must not render alike.
                    if i < f->modes.size() {
                        s += param_mode_prefix(f->modes[i])
                    }

                    s += self.str(f->params[i])
                }

                s += ")"
                if f->call_conv != 0 {
                    s += " @" + LangAttrs::call_conv_name(f->call_conv)
                }

                // The effect is part of the type: `fn () panic(E1, E2)`.
                if f->canon_panics {
                    s += " panic"
                    if f->panic_set.size() > 0 {
                        s += "("
                        for var i: usize = 0; i < f->panic_set.size(); ++i {
                            if i > 0 {
                                s += ", "
                            }

                            s += self.str(f->panic_set[i])
                        }

                        s += ")"
                    }
                }

                if f->return_type != &null && !self.is_void(f->return_type) {
                    s += " -> " + self.str(f->return_type)
                }

                return s
            } case TypeKind::GenericParamType {
                var *g  = cast<Types::GenericParamType>(t)
                var gps = self.generic_params_of(g->owner)
                if g->owner != &null && (g->param_index as usize) < gps.size() {
                    var *gp = gps[g->param_index as usize]
                    if !is_null_addr(gp) {
                        return self.decl_name(gp)
                    }
                }

                return "<T>"
            }

            // The C++ spelling clang gave it (`std::FILE`, `__m128i`). A constant
            // name would tie in EffectPropagation's order and fall back to
            // addresses.
            case TypeKind::OpaqueFFIType {
                var sp = cast<Types::OpaqueFFIType>(t)->text()
                if sp.size() == 0 {
                    return "<ffi type>"
                }

                return sp
            }

            // `T::Node`; `Self::Node` while the base is the interface's own
            // Self (it is then the interface record itself).
            case TypeKind::AssocType {
                var *a = cast<AssocType>(t)
                var nm = self.decl_name(a->assoc)
                if a->args.size() > 0 {
                    nm += "<"
                    for var i: usize = 0; i < a->args.size(); ++i {
                        if i > 0 {
                            nm += ", "
                        }

                        nm += self.str(a->args[i])
                    }

                    nm += ">"
                }

                if a->base == a->iface {
                    return "Self::" + nm
                }

                return self.str(a->base) + "::" + nm
            } case TypeKind::QualifiedType {
                var *q = cast<QualifiedType>(t)
                var s  = ""
                if (q->quals & QUAL_CONST) != 0 {
                    s += "const "
                }

                if (q->quals & QUAL_VOLATILE) != 0 {
                    s += "volatile "
                }

                if (q->quals & QUAL_ATOMIC) != 0 {
                    s += "atomic "
                }

                return s + self.str(q->inner)
            } case TypeKind::CXXLValueRefType {
                return self.str(cast<Types::CXXLValueRefType>(t)->referee) + "&"
            } case TypeKind::CXXRValueRefType {
                return self.str(cast<Types::CXXRValueRefType>(t)->referee) + "&&"
            } case TypeKind::SelfType {
                return if (t->canonical != &null) => (self.str(t->canonical)) else => "Self"
            } default {
                if t->canonical != &null && t->canonical != t {
                    return self.str(t->canonical)
                }

                return "<type>"
            }
        }
    }
}
