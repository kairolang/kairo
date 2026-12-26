/// --- The Kairo Project ----------------------- Sema/Check/ConstEval.k --- ///
///
/// Integer constant evaluation: the value of an integer expression
/// that ExprTyper has typed, when it has one at compile time.
///
///   \detail
///     Two callers. PatternSpace reads literal and range bounds through it,
///     and StmtTyping evaluates enum discriminants with it, writing the
///     result to EnumVariantDecl::value. Nothing here diagnoses or writes a
///     slot: a failed evaluation leaves `bad` / `bad_why` / `bad_decl` for
///     the caller to report.
///
///     What evaluates:
///       integer literals; unary `-` `~` `+`; binary `+ - * | & ^ << >>`
///       (and `bitor` / `bitand` / `xor`) when they are builtin, not a user
///       `op`; parentheses; `as` to an integer type; a `const` / `eval`
///       name whose initializer evaluates; an imported C++ `constexpr`
///       integer variable, as the value clang computed; `a.size()` on a fixed array
///       `[T; N]`, which is N (array_extent_call); and, inside a
///       discriminant only, a variant of the same enum declared ABOVE the
///       one being defined, whose value StmtTyping has already written, and
///       a call of an eval fn over literals and eval constants, which the
///       value walk runs (_by_walk).
///
///     Arithmetic is exact, except a shift typed at an integer of at most
///     64 bits, which is the run-time shift (shift_in: the count modulo the
///     register width, the result truncated to the type). Values are IntConst (AST/Node/Declarations.k):
///     sign-magnitude over u64, so every value of every 64-bit type has one
///     representation, and a result whose magnitude needs a 65th bit sets
///     `overflow` instead of wrapping. Nothing is checked against a type
///     until the end (`fits`), so `1 << 8` in a u8 enum is 256 that does not
///     fit, not a 0 that does. The one place a value is cut to a width is
///     `as`, which keeps the low bits of the two's complement value
///     (casting.md, Narrowing), as C++ does.
///
///     The binary bitwise operators work on the infinite two's complement
///     form: a value is its low 64 bits plus one sign bit that extends
///     forever, so `-1 & 0xFF` is 255 with no width in sight. `~` cannot:
///     on that form `~0` is -1, which no unsigned type holds, yet `~0` in a
///     u32 flags enum is meant as all 32 bits set. So `~x` is taken in the
///     type ExprTyper gave its operand (`_complement`), which inside a
///     discriminant is the underlying type: the literal is typed against it,
///     and an earlier variant reads as it. The result is still exact; only
///     its meaning depends on the width.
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

import AST::Context::DeclContext::DeclContext
import AST::Context::DepLog::dep_log_current
import AST::Context::InstantiationRegistry::{
    BuiltValue,
    ValueOracle,
}
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::decl_enclosing_extension
import AST::ExprFacts::{
    lane_query_of,
    lane_query_value,
    runtime_size_base,
}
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
    builtin_for_token,
    canon_has_volatile,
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
    GenericParamDecl,
    IntConst,
    ModuleDecl,
    ParamDecl,
    TypeAliasDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AlignOfExpr,
    BinaryOperatorExpr,
    CallExpr,
    SizeOfExpr,
    SubscriptExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
}
import AST::Node::Types::{
    ChainType,
    FixedArrayType,
    GenericParamType,
    PointerType,
    TypeExpr,
    ValueOp,
}
import Diagnostic::NoteText::named_declared_here
import Diagnostic::Registry::DiagID
import Optimize::EnumLayout::EnumLayoutQuery
import Sema::Check::FloatFold::{
    float_at,
    fold_float,
    order_floats,
}
import Sema::Foreign::MacroConst::Report::report_foreign_use
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::Conversion::untyped_int_kind
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::TokenKind::TokenKind

/// What ConstEval::array_extent_call found: a call whose value is a fixed
/// array's extent.
pub enum ArrayExtentCall derives u8 {
    None = 0, ///< not such a call.
    Size,     ///< `a.size()`: the extent.
    IsEmpty,  ///< `a.is_empty()`: the extent is 0.
}

/// How ConstEval's last evaluation failed.
pub enum EvalFailure derives u8 {
    None = 0,  ///< no failure recorded (the value is ok, or nothing said why).
    Explained, ///< bad / bad_why / bad_decl say why: the caller reports it.
    Reported,  ///< an earlier diagnostic covers it: the caller says nothing.
}

pub class ConstEval {
    pub var sc: *SemaContext = unset_ptr<SemaContext>()
    pub var tu: TypeUtil

    /// Why the last evaluation failed: the sub-expression that does not
    /// evaluate, a phrase saying why, and a decl worth a note (a variant
    /// named before it is defined, a variable that is not constant).
    pub var bad:      *Expr? = null
    pub var bad_why:  string
    pub var bad_decl: *Decl? = null
    /// How the last evaluation failed, if it did; bad / bad_why / bad_decl
    /// are its record. Written only by _reset, _fail, _blame, _quiet and
    /// _by_walk.
    priv var _failure: EvalFailure = EvalFailure::None
    /// The first `const` (not `eval`) variable the last evaluation read, and
    /// the name that read it. A pattern bound or a discriminant may read
    /// one; an array length or a generic value argument must be eval-able
    /// (Compiler/Spec/Eval.md#generic-value-parameters), and reports it with a fix-it to `eval`.
    pub var const_decl: *VariableDecl? = null
    pub var const_at:   *Expr?         = null
    /// The last evaluation read a volatile variable that is not `eval`: the
    /// value is its initializer's, and the program can read another.
    pub var reads_volatile: bool = false
    /// The `::` paths the last evaluation folded (outside an initializer it
    /// read) with a generic argument list on a name before the member
    /// (`Plain<i32>::K`). The fold reads the pattern's member and never
    /// the list: a caller whose value is a computed one checks it.
    pub var listed_paths: [*ChainExpr]
    /// Locals a caller proved are never written after their initializer
    /// (ExtentFold): read as constants, like a `const`. Empty for every
    /// other caller, so what compiles never depends on it.
    pub var frozen: [*Decl]

    /// The enum whose discriminant is being evaluated, and the defining
    /// variant's position in it; null outside a discriminant.
    priv var _en:  *EnumDecl? = null
    priv var _pos: usize      = 0
    /// Every operator computes in the type its node has (value_of).
    priv var _typed: bool = false

    fn ConstEval(self) { }

    pub fn ConstEval(self, sc: *SemaContext) {
        self.sc = sc
        self.tu = TypeUtil(sc)
    }

    /// # entry points

    /// `e` as an integer constant, with no enum variant in scope.
    pub fn eval_int(self, e: *Expr?) -> IntConst {
        self._reset()
        self._en  = &null
        self._pos = 0
        return self._eval(e, 0)
    }

    /// `e` of a typed tree as the run time computes it: every operator cuts
    /// its result to the type of its node, where eval_int keeps the exact
    /// value of literals alone (`255u8 + 1u8` is 0 here and 256 there). A
    /// caller that leaves out a run-time check or a store asks this one: it is
    /// not ok, with nothing recorded, when the value came from a volatile
    /// variable, which can hold another by then.
    pub fn value_of(self, e: *Expr?) -> IntConst {
        var c = self._typed_value(e)
        return if (self.reads_volatile) => (IntConst{}) else => c
    }

    /// The typed value of `e`, or its exact value where a node of it has no
    /// type yet (a constant of a file in an import cycle): for a caller that
    /// refuses what is no constant, a volatile's initializer included.
    pub fn value_or_exact(self, e: *Expr?) -> IntConst {
        var c = self._typed_value(e)
        return if c.ok => c else => self.eval_int(e)
    }

    priv fn _typed_value(self, e: *Expr?) -> IntConst {
        self._typed = true
        var c = self.eval_int(e)
        self._typed = false
        return c
    }

    /// The value of the variable `d` names, as if `at` (a name of it) were
    /// evaluated: a generic value argument written as a bare name parses as
    /// a type, so there is no expression to hand eval_int (Compiler/Spec/Eval.md#generic-value-parameters).
    fn eval_decl(self, at: *Expr, d: *Decl?) -> IntConst {
        self._reset()
        self._en  = &null
        self._pos = 0
        return self._ref(at, d, 0)
    }

    /// `e` as the discriminant of the variant at position `pos` of `en`:
    /// the variants above it are constants too.
    fn eval_discriminant(self, e: *Expr?, en: *EnumDecl?, pos: usize) -> IntConst {
        self._reset()
        self._en  = en
        self._pos = pos
        var r = self._eval(e, 0)
        self._en = &null
        if !r.ok && e != &null && isa_and_present<CallExpr>(self.bad) {
            r = self._by_walk(unwrap!(e), r)
        }

        return r
    }

    /// `e`, which folding stopped at a call of, as the value walk computes
    /// it: an eval fn over literals and eval constants. When it computes
    /// none, `failed` stays the answer and its reason gains the walk's, which
    /// names the callee that is not `eval`.
    priv fn _by_walk(self, e: *Expr, failed: IntConst) -> IntConst {
        var calc: *ValueOracle? = self.sc->value_oracle
        if calc == &null {
            return failed
        }

        var neg      = false
        var mag: u64 = 0
        var out      = BuiltValue()
        if !unwrap!(calc)->integer(e, &neg, &mag, &out) {
            if out.why.size() > 0 {
                self.bad_why = f"{self.bad_why}: {out.why}"
            }

            return failed
        }

        self.bad      = &null
        self.bad_why  = ""
        self.bad_decl = &null
        self._failure = EvalFailure::None
        return self.make(neg, mag)
    }

    /// `e` is `a.size()` or `a.is_empty()` on a fixed array `a: [T; N]`, the
    /// slice view's member (Compiler/Spec/MemberLookup.md#fixed-arrays): its
    /// value is N, or N == 0, whatever the elements hold, and `*extent` is
    /// N. Only for a receiver whose reading runs nothing (_inert_place), so a
    /// caller may drop the call and the receiver with it. Before typing (an
    /// array length, which TypeResolve evaluates in phase T) the step is not
    /// bound yet and the receiver's type is its declaration's; a member the
    /// array type declares itself (an `extend [T; N]`) wins there as well.
    fn array_extent_call(self, e0: *Expr, extent: *u64) -> ArrayExtentCall {
        var *c? = dyn_cast_if_present<CallExpr>(self.tu.strip_parens(e0))
        if c == &null || c->args.size() != 0 || is_null_addr(c->callee) {
            return ArrayExtentCall::None
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(
            self.tu.strip_parens(c->callee),
        )

        if ch == &null || ch->base == &null || ch->steps.size() == 0 {
            return ArrayExtentCall::None
        }

        var k     = ch->steps.size() - 1
        var *st   = ch->steps.get(k)
        var arrow = st->access_kind == ChainExpr::AccessKind::Arrow
        if st->name == &null
            || st->is_operator()
            || st->is_tuple_index()
            || !st->generic_args.is_empty()
            || (st->access_kind != ChainExpr::AccessKind::Dot && !arrow) {
            return ArrayExtentCall::None
        }

        var sp    = self.sc->ctx->get_spelling(unwrap!(st->name)->name)
        var which = ArrayExtentCall::None
        if sp == "size" {
            which = ArrayExtentCall::Size
        } else if sp == "is_empty" {
            which = ArrayExtentCall::IsEmpty
        } else {
            return ArrayExtentCall::None
        }

        if !self._inert_place(ch->base) {
            return ArrayExtentCall::None
        }

        for var i: usize = 0; i < k; ++i {
            if !self._field_step(ch->steps.get(i)) {
                return ArrayExtentCall::None
            }
        }

        var rt:   *Type? = null
        var bound        = st->resolved_decl != &null || st->candidate_cell != &null
        if bound {
            // Through the view: no member of the array's own type.
            if st->hop_type == &null || st->hop_conv != &null {
                return ArrayExtentCall::None
            }

            rt = if (k == 0) => (unwrap!(ch->base)->type_) else => ch->steps.get(k - 1)->resolved_type
        } else {
            // A field step binds after phase T.
            if k > 0 {
                return ArrayExtentCall::None
            }

            rt = self._declared_type(ch->base)
        }

        if arrow {
            rt = self.tu.pointee(self.tu.as_value(rt))
        }

        var *arr? = self.tu.viewable_array(self.tu.as_value(rt), true)
        if arr == &null {
            return ArrayExtentCall::None
        }

        if !bound && self._array_declares(arr, st) {
            return ArrayExtentCall::None
        }

        *extent = arr->size_bits as u64
        return which
    }

    /// `e` is `a.size()` on a runtime array named bare (a local or a
    /// parameter): `a`'s declaration, else null. Its value is the length
    /// `a` was built with, which nothing changes.
    fn runtime_size_of(self, e0: *Expr?) -> *Decl? {
        var *x? = dyn_cast_if_present<NamedIdentExpr>(
            self.tu.strip_parens(runtime_size_base(e0)),
        )

        if x == &null || x->resolved_decl == &null {
            return &null
        }

        return x->resolved_decl
    }

    /// `e` names storage, and reading it runs nothing: a name, a field path
    /// off one, `*p`, or a subscript of a fixed array by a constant. A
    /// constant index is checked against the extent at compile time
    /// (SC291E), so no run-time bounds check goes with the read. One through a
    /// `const` volatile counts as well: an eval context may need the extent.
    priv fn _inert_place(self, e0: *Expr?) -> bool {
        var *e? = self.tu.strip_parens(e0)
        if e == &null {
            return false
        }

        if isa<NamedIdentExpr>(e) {
            return true
        }

        if isa<ChainExpr>(e) {
            var *ch = cast<ChainExpr>(e)
            if ch->base == &null {
                return false
            }

            for var i: usize = 0; i < ch->steps.size(); ++i {
                if !self._field_step(ch->steps.get(i)) {
                    return false
                }
            }

            return self._inert_place(ch->base)
        }

        if isa<SubscriptExpr>(e) {
            var *s = cast<SubscriptExpr>(e)
            if s->resolved_op != &null || is_null_addr(s->index) {
                return false
            }

            if self.tu.element_of(
                self.tu.as_value(self._declared_type(s->base)),
            ) == &null {
                return false
            }

            if !ConstEval(self.sc).eval_int(s->index).ok {
                return false
            }

            return self._inert_place(s->base)
        }

        if isa<UnaryOperatorExpr>(e) {
            var *u = cast<UnaryOperatorExpr>(e)
            if u->resolved_op != &null || !u->is_prefix() || u->op_token.kind != TokenKind::OpStar {
                return false
            }

            return self._inert_place(u->operand)
        }

        return false
    }

    /// A step that reads a field (or a tuple element) of what is before it.
    priv fn _field_step(self, st: *ChainExpr::Step?) -> bool {
        if st == &null || st->is_operator() || !st->generic_args.is_empty() {
            return false
        }

        if st->access_kind != ChainExpr::AccessKind::Dot
            && st->access_kind != ChainExpr::AccessKind::Arrow {
            return false
        }

        return st->is_tuple_index()
            || st->resolved_decl == &null
            || isa_and_present<FieldDecl>(st->resolved_decl)
    }

    /// The type of `e`: the typer's, else, before typing, its declaration's
    /// (a name, a subscript of one, `*p`). Null when neither says.
    priv fn _declared_type(self, e0: *Expr?) -> *Type? {
        var *e? = self.tu.strip_parens(e0)
        if e == &null {
            return &null
        }

        if e->type_ != &null {
            return e->type_
        }

        if isa<SubscriptExpr>(e) {
            return self.tu.element_of(
                self.tu.as_value(
                    self._declared_type(cast<SubscriptExpr>(e)->base),
                ),
            )
        }

        if isa<UnaryOperatorExpr>(e) {
            return self.tu.pointee(
                self.tu.as_value(
                    self._declared_type(cast<UnaryOperatorExpr>(e)->operand),
                ),
            )
        }

        if !isa<NamedIdentExpr>(e) {
            return &null
        }

        var *d?        = cast<NamedIdentExpr>(e)->resolved_decl
        var ty: *Type? = null
        if d != &null && isa<VariableDecl>(d) {
            ty = cast<VariableDecl>(d)->type_
        } else if d != &null && isa<ParamDecl>(d) && !cast<ParamDecl>(d)->is_pack {
            ty = cast<ParamDecl>(d)->type_
        } else if d != &null && isa<FieldDecl>(d) {
            ty = cast<FieldDecl>(d)->type_
        }

        return if (ty != &null) => (ty->canonical) else => &null
    }

    /// The array type `arr` (or an extension of it) declares the member
    /// `st` names.
    priv fn _array_declares(self, arr: *Type, st: *ChainExpr::Step) -> bool {
        var imm = self.sc->ctx->get_ident_imm(unwrap!(st->name)->name)
        if imm == u32::MAX {
            return false
        }

        var ml             = MemberLookup(self.sc)
        var probe: [*Decl]
        return ml.lookup(arr, DeclName::ident(imm), &probe)
    }

    /// A canonical value node (Compiler/Spec/Eval.md#value-nodes, 3) for `vk` over `ops`:
    /// folded to an exact value_arg when every operand is one and the
    /// operator is one this class evaluates (`[T; N + 1]` under N := 3 is
    /// `[T; 4]`), else the interned expression for C++ to compute. A call,
    /// an eval name and `~` (which needs a width) never fold here. A bool
    /// operator, a comparison and float arithmetic fold too, once their
    /// operands are values (_fold_scalar).
    ///
    /// `ty` of arithmetic is the type it computes at (ValueSlot::arith),
    /// null over literals only.
    fn value_node(self,
                  vk:   ValueOp,
                  tok:  TokenKind,
                  decl: *Decl?,
                  ops:  unsafe *[*Type],
                  ty:   *Type?,
                  nexp: u64 = 0) -> *Type {
        if vk == ValueOp::LaneCount && ops->size() == 1 && !(*ops)[0]->is_dependent() {
            var *lv? = dyn_cast_if_present<LaneVectorType>(
                canon_unqual((*ops)[0]),
            )

            if lv != &null {
                return self.sc->types->value_arg(false, lv->lanes as u64)
            }
        }

        if vk == ValueOp::SizeOf || vk == ValueOp::AlignOf {
            var size:  u64    = 0
            var align: u64    = 0
            var v:     *Type? = null
            if self.measure((*ops)[0], &size, &align) {
                v = self.sc->types->value_arg(
                    false,
                    if (vk == ValueOp::SizeOf) => (size) else => align,
                )
            }

            if !ConstEval::_measures_record((*ops)[0]) {
                if v != &null {
                    return unwrap!(v)
                }
            } else if !(*ops)[0]->is_dependent() {
                // in an import cycle the first ask can come before the
                // record's file resolved its fields: one answer for the build
                var *n = self.sc->types->value_expr(
                    vk,
                    tok,
                    decl,
                    ops,
                    &null,
                    nexp,
                )

                return self.sc->types->settle(
                    cast<TypeExpr>(n),
                    if (v != &null) => (unwrap!(v)) else => n,
                )
            }
        }

        if vk == ValueOp::Cast && tok != TokenKind::OpLBrace && self.tu.is_float(ty) {
            var *f? = self.float_of((*ops)[0], ty)
            if f != &null {
                return unwrap!(f)
            }
        }

        // An implicit cast whose value does not fit stays one: ValueSlot::fit
        // folds it where it does.
        var arith            = vk == ValueOp::Unary || vk == ValueOp::Binary
        var exact            = arith || vk == ValueOp::Cast && tok != TokenKind::OpLBrace
        var vals: [IntConst]
        for var i: usize = 0; i < ops->size(); ++i {
            var *v? = dyn_cast<TypeExpr>((*ops)[i])
            // `true as i32`, `'a' as u32`: the number the scalar is.
            if v != &null && vk == ValueOp::Cast && v->scalar() != &null {
                v = v->scalar()
            }

            if v == &null || !v->is_exact() {
                exact = false
                break
            }

            vals.push(self.make(v->vneg, v->vmag))
        }

        if exact {
            var r = IntConst{}
            if vk == ValueOp::Unary {
                r = self.fold_unary(tok, vals[0], ty)
            } else if vk == ValueOp::Cast {
                var *u? = self.tu.as_value(ty)
                if u != &null && self.tu.is_integer(u) {
                    r = self.wrap(
                        vals[0],
                        self.tu.int_bits(u),
                        self.tu.is_signed_int(u),
                    )
                } else if self.tu.is_builtin(u, BuiltinKind::Byte) {
                    return self.scalar_node(
                        BuiltinKind::Byte,
                        self.wrap(vals[0], 8, false).mag,
                    )
                } else if self.tu.is_builtin(u, BuiltinKind::Char) {
                    return self.scalar_node(
                        BuiltinKind::Char,
                        self.wrap(vals[0], 32, false).mag,
                    )
                }
            } else {
                r = self.fold_binary(tok, vals[0], vals[1], ty)
            }

            if r.ok && !r.overflow {
                return self.sc->types->value_arg(r.neg, r.mag)
            }
        }

        if arith {
            var *s? = self._fold_scalar(vk, tok, ops)
            if s != &null {
                return unwrap!(s)
            }
        }

        var *kept? = ty
        if arith
            && !self.tu.is_integer(ty)
            && !self.tu.is_float(ty)
            && !isa_and_present<GenericParamType>(ty) {
            kept = &null
        }

        return self.sc->types->value_expr(vk, tok, decl, ops, kept, nexp)
    }

    /// What an array of any depth holds, unqualified.
    priv static fn _element(t: *Type) -> *Type? {
        var *c? = canon_unqual(t)
        while isa_and_present<FixedArrayType>(c) {
            c = canon_unqual(cast<FixedArrayType>(unwrap!(c))->element)
        }

        return c
    }

    priv static fn _measures_record(t: *Type) -> bool {
        return isa_and_present<RecordType>(ConstEval::_element(t))
    }

    /// The size and alignment of a builtin, a pointer, a lane vector, a plain
    /// record or enum (EnumLayoutQuery::declared_size) or an array of those.
    /// A record's is pinned in this file (TranslationUnit::pin_size), since
    /// C++ is given the number alone; `pin` false: it is given the `sizeof`.
    /// shortcut: a generic instance, a class with a base, an enum with
    /// payloads and a C++ type keep the form, `Buf<sizeof P>` is not `Buf<8>`
    /// for them; needs their layouts in type resolution
    pub fn measure(self, t: *Type, size: *u64, align: *u64, pin: bool = true) -> bool {
        var *c? = ConstEval::_element(t)
        if !isa_and_present<RecordType>(c) {
            return (isa_and_present<BuiltinType>(c)
                || isa_and_present<PointerType>(c)
                || isa_and_present<LaneVectorType>(c))
                && EnumLayoutQuery(self.sc).size_of(t, size, align)
        }

        var q       = EnumLayoutQuery(self.sc)
        var rs: u64 = 0
        var ra: u64 = 0
        if t->is_dependent()
            || self.sc->value_oracle == &null
            || !unwrap!(self.sc->value_oracle)->laid_out(unwrap!(c))
            || !q.declared_size(c, &rs, &ra)
            || !q.declared_size(t, size, align) {
            return false
        }

        var *d? = NameLookup::representative(cast<RecordType>(unwrap!(c))->decl)
        if pin && d != &null && self.sc->tu != &null {
            unwrap!(self.sc->tu)->pin_size(unwrap!(d), rs, ra)
        }

        return true
    }

    /// The integer type expression `e0` computes at, read off the names and
    /// casts in it: a value argument, an extent and an `eval if` condition
    /// fold before anything types them. Null over literals only, which take
    /// the type of where they stand.
    pub fn int_type(self, e0: *Expr?, depth: u32 = 0) -> *Type? {
        var *e? = self.tu.strip_parens(e0)
        if e == &null || depth > 8 {
            return &null
        }

        if isa<UnaryOperatorExpr>(e) {
            return self.int_type(cast<UnaryOperatorExpr>(e)->operand, depth)
        }

        if isa<BinaryOperatorExpr>(e) {
            var *b  = cast<BinaryOperatorExpr>(e)
            var k   = b->op_token.kind
            var *l? = self.int_type(b->lhs, depth)
            // a shift is of its left side's type
            if l != &null || k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater {
                return l
            }

            return self.int_type(b->rhs, depth)
        }

        if isa<SizeOfExpr>(e) || isa<AlignOfExpr>(e) {
            return self.tu.builtin(BuiltinKind::USize)
        }

        if isa<TypeCastExpr>(e) {
            var *to = cast<TypeCastExpr>(e)->target
            return if (is_null_addr(to)) => &null else => self.written_int(to)
        }

        var d: *Decl? = null
        if isa<NamedIdentExpr>(e) {
            d = cast<NamedIdentExpr>(e)->resolved_decl
        } else if isa<ChainExpr>(e) {
            var *ch = cast<ChainExpr>(e)
            if ch->steps.size() > 0 {
                d = ch->steps.get(ch->steps.size() - 1)->resolved_decl
            }

            if d == &null {
                d = self.scope_path(ch)
            }
        }

        var *gp? = dyn_cast_if_present<GenericParamDecl>(d)
        if gp != &null {
            return self.written_int(gp->value_type)
        }

        var *fd? = dyn_cast_if_present<FieldDecl>(d)
        if fd != &null {
            return self.written_int(fd->type_)
        }

        var *vd? = dyn_cast_if_present<VariableDecl>(d)
        if vd == &null || vd->type_ != &null {
            return if (vd != &null) => (self.written_int(vd->type_)) else => &null
        }

        // `eval K = 5` is an i32, as any variable a literal initializes
        var *t? = self.int_type(vd->init, depth + 1)
        if t != &null || vd->init == &null || vd->ffi_value.ok {
            return t
        }

        return self.literal_int(ConstEval(self.sc).eval_int(vd->init))
    }

    /// The type a variable takes from an integer literal of value `c`.
    pub fn literal_int(self, c: IntConst) -> *Type? {
        if !c.ok || c.overflow {
            return &null
        }

        var k = untyped_int_kind(c.mag, 0, false, c.neg, 64, 0)
        return if (k == BuiltinKind::COUNT) => &null else => self.tu.builtin(k)
    }

    /// Written type `t` as an integer type, null for another: its canonical,
    /// or the primitive it names where nothing resolved it yet.
    pub fn written_int(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        var *c?  = t->canonical
        var *ct? = dyn_cast<ChainType>(t)
        if c == &null && ct != &null && ct->segments.size() == 1 {
            var *nm? = ct->segments.get(0)->name
            var k = if (nm != &null) => (builtin_for_token(nm->name.kind))
                    else => BuiltinKind::COUNT
            c = if (k == BuiltinKind::COUNT) => &null else => self.tu.builtin(k)
        }

        var *u? = self.tu.as_value(c)
        return if (u != &null && self.tu.is_integer(u)) => (u) else => &null
    }

    /// The width of integer type `t`, or of `byte`, where arithmetic at it
    /// wraps here; 0 for none and for one past 64 bits, at which an IntConst
    /// is exact.
    priv fn _width(self, t: *Type?) -> usize {
        var *u? = self.tu.as_value(t)
        if u != &null && self.tu.is_builtin(u, BuiltinKind::Byte) {
            return 8
        }

        if u == &null || !self.tu.is_integer(u) || self.tu.int_bits(u) > 64 {
            return 0
        }

        return self.tu.int_bits(u)
    }

    /// # typed scalar nodes

    /// `mag` of builtin `k` (`bool`, `char`, `byte`) as a value node: the
    /// integer cast to `k`, which keeps `true` apart from `1`.
    pub fn scalar_node(self, k: BuiltinKind, mag: u64) -> *Type {
        var ops: [*Type]
        ops.push(self.sc->types->value_arg(false, mag))
        return self.sc->types->value_expr(
            ValueOp::Cast,
            TokenKind::TkUnknown,
            &null,
            unsafe &ops,
            self.tu.builtin(k),
        )
    }

    /// Float text `text` as a value node: FloatFold's form with float type
    /// `ty`, a literal's own text with none.
    pub fn float_node(self, const text: string, ty: *Type?) -> *Type {
        var bytes: [u8]
        for var i: usize = 0; i < text.size(); ++i {
            bytes.push(text.data()[i])
        }

        return self.sc->types->value_bytes(ValueOp::Float, bytes, ty)
    }

    /// Value node `t`, an exact integer or a float, as float type `ty`,
    /// rounded once. Null for any other node, and when it does not fit.
    pub fn float_of(self, t: *Type, ty: *Type?) -> *Type? {
        var *v? = dyn_cast<TypeExpr>(t)
        if v == &null {
            return &null
        }

        var text = ""
        if v->is_exact() {
            text = if (v->vneg) => (f"-{v->vmag}.0") else => f"{v->vmag}.0"
        } else if v->is_float() {
            text = v->text()
        } else {
            return &null
        }

        var at = float_at(self.tu.kind_of(ty), text)
        if at.size() == 0 {
            return &null
        }

        return self.float_node(at, canon_unqual(ty))
    }

    /// `tok` over scalar operands that all have values: a bool operator, a
    /// comparison, or float arithmetic at the operands' one type. Null when
    /// an operand has none yet (a value parameter, a literal float with no
    /// type, a value the backend computes) or `tok` is none of these.
    priv fn _fold_scalar(self, vk: ValueOp, tok: TokenKind, ops: unsafe *[*Type]) -> *Type? {
        var *a? = dyn_cast<TypeExpr>((*ops)[0])
        if a == &null {
            return &null
        }

        var *x? = a->scalar()
        if vk == ValueOp::Unary {
            if tok == TokenKind::OpExclaim && x != &null && self.tu.is_bool(a->vty) {
                return self._bool_node(x->vmag == 0)
            }

            if tok == TokenKind::OpMinus && a->is_float() && a->vty != &null {
                return self.float_node(
                    fold_float(self.tu.kind_of(a->vty), tok, a->text(), ""),
                    a->vty,
                )
            }

            return &null
        }

        var *b? = dyn_cast<TypeExpr>((*ops)[1])
        if b == &null {
            return &null
        }

        if a->is_exact() && b->is_exact() {
            return self._fold_order(
                tok,
                ConstEval::order(
                    self.make(a->vneg, a->vmag),
                    self.make(b->vneg, b->vmag),
                ),
            )
        }

        if a->vty != b->vty {
            return &null
        }

        var *y? = b->scalar()
        if x != &null && y != &null {
            if self.tu.is_bool(a->vty) && tok == TokenKind::OpAmpAmp {
                return self._bool_node(x->vmag != 0 && y->vmag != 0)
            }

            if self.tu.is_bool(a->vty) && tok == TokenKind::OpPipePipe {
                return self._bool_node(x->vmag != 0 || y->vmag != 0)
            }

            return self._fold_order(
                tok,
                ConstEval::order(
                    self.make(false, x->vmag),
                    self.make(false, y->vmag),
                ),
            )
        }

        if a->is_float() && b->is_float() && a->vty != &null {
            var k    = self.tu.kind_of(a->vty)
            var text = fold_float(k, tok, a->text(), b->text())
            if text.size() > 0 {
                return self.float_node(text, a->vty)
            }

            return self._fold_order(tok, order_floats(k, a->text(), b->text()))
        }

        return &null
    }

    priv fn _bool_node(self, b: bool) -> *Type {
        return self.scalar_node(
            BuiltinKind::Bool,
            if (b) => (1 as u64) else => (0 as u64),
        )
    }

    /// What comparison `tok` says of two values that compare as `o` (order,
    /// or 2 for a NaN's); null when `tok` is no comparison.
    priv fn _fold_order(self, tok: TokenKind, o: i32) -> *Type? {
        if tok == TokenKind::OpEqualEqual {
            return self._bool_node(o == 0)
        }

        if tok == TokenKind::OpExclaimEqual {
            return self._bool_node(o != 0)
        }

        if tok == TokenKind::OpLess {
            return self._bool_node(o == -1)
        }

        if tok == TokenKind::OpLessEqual {
            return self._bool_node(o == -1 || o == 0)
        }

        if tok == TokenKind::OpGreater {
            return self._bool_node(o == 1)
        }

        if tok == TokenKind::OpGreaterEqual {
            return self._bool_node(o == 1 || o == 0)
        }

        return &null
    }

    /// How `a` and `b` compare: -1, 0 or 1.
    pub static fn order(a: IntConst, b: IntConst) -> i32 {
        if a.neg != b.neg {
            return if (a.neg) => (-1) else => (1)
        }

        if a.mag == b.mag {
            return 0
        }

        var below = a.mag < b.mag
        if a.neg {
            below = !below
        }

        return if (below) => (-1) else => (1)
    }

    /// `-`, `+` and `~` of `v` at integer type `t` (fold_binary); `~` needs one.
    pub fn fold_unary(self, k: TokenKind, v: IntConst, t: *Type?) -> IntConst {
        var bits    = self._width(t)
        var signed_ = bits > 0 && self.tu.is_signed_int(self.tu.as_value(t))
        if k == TokenKind::OpPlus {
            return v
        }

        if k == TokenKind::OpMinus {
            return if (bits > 0) => (self.wrap(self.negate(v), bits, signed_))
                   else => self._held(self.negate(v), t)
        }

        if k == TokenKind::OpTilde && bits > 0 {
            return self.complement_in(
                self.wrap(v, bits, signed_),
                bits,
                signed_,
            )
        }

        return IntConst{}
    }

    /// Binary operator `k` at integer type `t`, as the run time computes it:
    /// modulo 2^N, a shift's count modulo its register (shift_in). With no
    /// `t` it is exact. Not ok for any other operator, a zero divisor and a
    /// negative count of an exact shift.
    pub fn fold_binary(self, k: TokenKind, l: IntConst, r: IntConst, t: *Type?) -> IntConst {
        var bits = self._width(t)
        if bits == 0 || l.overflow || r.overflow {
            // a shift by the width or more is not the exact one
            var *u? = self.tu.as_value(t)
            if (k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater)
                && u != &null
                && self.tu.is_integer(u)
                && (r.neg || r.mag >= (self.tu.int_bits(u) as u64)) {
                return self.too_wide()
            }

            return self._held(self._fold_exact(k, l, r), t)
        }

        var signed_ = self.tu.is_signed_int(self.tu.as_value(t))
        if k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater {
            return self.shift_in(
                k == TokenKind::OpLessLess,
                l,
                r,
                bits,
                signed_,
            )
        }

        // past 64 bits the exact result is lost and its low bits are not
        if k == TokenKind::OpPlus || k == TokenKind::OpMinus || k == TokenKind::OpStar {
            var a = if (l.neg) => ((0 as u64) - l.mag) else => l.mag
            var b = if (r.neg) => ((0 as u64) - r.mag) else => r.mag
            var lo = if (k == TokenKind::OpPlus) => (a + b)
                     else => if (k == TokenKind::OpMinus) => (a - b) else => a * b
            return self.wrap(self.make(false, lo), bits, signed_)
        }

        return self.wrap(self._fold_exact(k, l, r), bits, signed_)
    }

    /// Exact `c` at integer type `t` past 64 bits: below zero in an unsigned
    /// one it is 2^N less, which no IntConst holds.
    priv fn _held(self, c: IntConst, t: *Type?) -> IntConst {
        var *u? = self.tu.as_value(t)
        return if (c.ok
                   && c.neg
                   && u != &null
                   && self.tu.is_integer(u)
                   && !self.tu.is_signed_int(u)) => (self.too_wide())
               else => c
    }

    /// The builtin binary operators on exact values, C++'s truncating `/`
    /// and `%` among them; not ok for anything else (and for a zero divisor
    /// or a negative shift, which C++ rejects in a constant expression).
    priv fn _fold_exact(self, k: TokenKind, l: IntConst, r: IntConst) -> IntConst {
        if k == TokenKind::OpPlus {
            return self.add(l, r)
        }

        if k == TokenKind::OpMinus {
            return self.sub(l, r)
        }

        if k == TokenKind::OpStar {
            return self.mul(l, r)
        }

        if k == TokenKind::OpPipe || k == TokenKind::KwBitor {
            return self.bitop(l, r, 0)
        }

        if k == TokenKind::OpAmp || k == TokenKind::KwBitand {
            return self.bitop(l, r, 1)
        }

        if k == TokenKind::OpCaret || k == TokenKind::KwXor {
            return self.bitop(l, r, 2)
        }

        if (k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater) && !r.neg {
            return if (k == TokenKind::OpLessLess) => (self.shl(l, r)) else => self.shr(l, r)
        }

        if (k == TokenKind::OpSlash || k == TokenKind::OpPercent) && r.mag != (0 as u64) {
            if k == TokenKind::OpSlash {
                return self.make(l.neg != r.neg, l.mag / r.mag)
            }

            return self.make(l.neg, l.mag % r.mag)
        }

        return IntConst{}
    }

    priv fn _reset(self) {
        self.bad            = &null
        self.bad_why        = ""
        self.bad_decl       = &null
        self._failure       = EvalFailure::None
        self.const_decl     = &null
        self.const_at       = &null
        self.reads_volatile = false
        self.listed_paths.clear()
    }

    /// # values

    /// An ok constant `-mag` / `mag`, zero always non-negative.
    fn make(self, neg: bool, mag: u64) -> IntConst {
        var r = IntConst{}
        r.ok  = true
        r.neg = neg && mag != (0 as u64)
        r.mag = mag
        return r
    }

    /// A constant too wide for 64 bits.
    fn too_wide(self) -> IntConst {
        var r = IntConst{}
        r.ok       = true
        r.overflow = true
        return r
    }

    /// Does `c` fit the integer type `t`? Exact: no wrapping.
    fn fits(self, c: IntConst, t: *Type?) -> bool {
        if !c.ok || c.overflow {
            return false
        }

        var *u? = self.tu.as_value(t)
        if u == &null || !self.tu.is_integer(u) {
            return false
        }

        return self.fits_bits(c, self.tu.int_bits(u), self.tu.is_signed_int(u))
    }

    fn fits_bits(self, c: IntConst, bits: usize, signed_: bool) -> bool {
        if !c.ok || c.overflow {
            return false
        }

        if bits == 0 {
            return false
        }

        if !signed_ {
            if c.neg {
                return false
            }

            if bits >= 64 {
                return true
            }

            return c.mag <= ((1 as u64) << (bits as u64)) - (1 as u64)
        }

        // A magnitude below 2^64 is inside every signed type wider than 64.
        if bits > 64 {
            return true
        }

        var half = (1 as u64) << ((bits - 1) as u64)
        if c.neg {
            return c.mag <= half
        }

        return c.mag <= half - (1 as u64)
    }

    /// `c` cut to `bits` as `as` does: the low bits of its two's
    /// complement form, read back signed or unsigned. A value wider than
    /// 64 bits has lost the bits that decide the answer, so it stays
    /// overflowed.
    fn wrap(self, c: IntConst, bits: usize, signed_: bool) -> IntConst {
        if !c.ok || c.overflow {
            return c
        }

        if bits > 64 {
            // Every 64-bit magnitude fits a wider signed type unchanged; a
            // negative into a wider unsigned one needs the bits above 64.
            if !signed_ && c.neg {
                return self.too_wide()
            }

            return c
        }

        if bits == 0 {
            return IntConst{}
        }

        var all  = (0 as u64) - (1 as u64)
        var mask = if (bits == 64) => (all) else => ((1 as u64) << (bits as u64)) - (1 as u64)
        var low  = if (c.neg) => ((0 as u64) - c.mag) else => c.mag
        low = low & mask
        if signed_ && (low >> ((bits - 1) as u64) & (1 as u64)) == (1 as u64) {
            // 2^bits - low; at 64 bits mask - low + 1 cannot wrap, low >= 2^63.
            return self.make(true, mask - low + (1 as u64))
        }

        return self.make(false, low)
    }

    /// The decimal spelling of `c`, for messages.
    fn str(self, c: IntConst) -> string {
        if !c.ok {
            return "<not a constant>"
        }

        if c.overflow {
            return "a value wider than 64 bits"
        }

        if c.neg {
            return f"-{c.mag}"
        }

        return f"{c.mag}"
    }

    /// # arithmetic

    fn add(self, a: IntConst, b: IntConst) -> IntConst {
        if a.overflow || b.overflow {
            return self.too_wide()
        }

        if a.neg == b.neg {
            var s = a.mag + b.mag
            if s < a.mag {
                return self.too_wide()
            }

            return self.make(a.neg, s)
        }

        if a.mag >= b.mag {
            return self.make(a.neg, a.mag - b.mag)
        }

        return self.make(b.neg, b.mag - a.mag)
    }

    fn negate(self, a: IntConst) -> IntConst {
        if a.overflow {
            return a
        }

        return self.make(!a.neg, a.mag)
    }

    fn sub(self, a: IntConst, b: IntConst) -> IntConst {
        return self.add(a, self.negate(b))
    }

    fn mul(self, a: IntConst, b: IntConst) -> IntConst {
        if a.overflow || b.overflow {
            return self.too_wide()
        }

        if a.mag == (0 as u64) || b.mag == (0 as u64) {
            return self.make(false, 0)
        }

        var all = (0 as u64) - (1 as u64)
        if b.mag > all / a.mag {
            return self.too_wide()
        }

        return self.make(a.neg != b.neg, a.mag * b.mag)
    }

    /// `~a` is `-a - 1` on the infinite two's complement form, which is
    /// also its value in any signed type.
    fn complement(self, a: IntConst) -> IntConst {
        if a.overflow {
            return a
        }

        if a.neg {
            return self.make(false, a.mag - (1 as u64))
        }

        var all = (0 as u64) - (1 as u64)
        if a.mag == all {
            return self.too_wide()
        }

        return self.make(true, a.mag + (1 as u64))
    }

    /// `~a` in an integer type of `bits`: `-a - 1` when signed, and
    /// `(2^bits - 1) - a` when unsigned. Both are exact, so an `a` outside
    /// the type gives a result outside it too, and the final range check
    /// rejects it rather than this quietly wrapping it. Not ok for an
    /// unsigned type wider than 64 bits, whose all-ones value has no
    /// IntConst.
    fn complement_in(self, a: IntConst, bits: usize, signed_: bool) -> IntConst {
        if signed_ {
            return self.complement(a)
        }

        if bits == 0 || bits > 64 {
            return IntConst{}
        }

        var all  = (0 as u64) - (1 as u64)
        var ones = if (bits == 64) => (all) else => ((1 as u64) << (bits as u64)) - (1 as u64)
        return self.sub(self.make(false, ones), a)
    }

    /// `|` `&` `^` (`which` 0 / 1 / 2) on the infinite two's complement form:
    /// the low 64 bits, plus a sign bit standing for every bit above them.
    fn bitop(self, a: IntConst, b: IntConst, which: u8) -> IntConst {
        if a.overflow || b.overflow {
            return self.too_wide()
        }

        var la      = if (a.neg) => ((0 as u64) - a.mag) else => a.mag
        var lb      = if (b.neg) => ((0 as u64) - b.mag) else => b.mag
        var lo: u64 = 0
        var hi      = false
        if which == (0 as u8) {
            lo = la | lb
            hi = a.neg || b.neg
        } else if which == (1 as u8) {
            lo = la & lb
            hi = a.neg && b.neg
        } else {
            lo = la ^ lb
            hi = a.neg != b.neg
        }

        if !hi {
            return self.make(false, lo)
        }

        // Negative: -(2^64 - lo). lo == 0 would be -2^64, past 64 bits.
        if lo == (0 as u64) {
            return self.too_wide()
        }

        return self.make(true, (0 as u64) - lo)
    }

    /// `a << n`: `a * 2^n`, exact. The count is not ok when negative.
    fn shl(self, a: IntConst, n: IntConst) -> IntConst {
        if a.overflow || n.overflow {
            return self.too_wide()
        }

        if n.neg {
            return IntConst{}
        }

        if a.mag == (0 as u64) {
            return self.make(false, 0)
        }

        if n.mag >= (64 as u64) {
            return self.too_wide()
        }

        var all = (0 as u64) - (1 as u64)
        if a.mag > all >> n.mag {
            return self.too_wide()
        }

        return self.make(a.neg, a.mag << n.mag)
    }

    /// `a >> n`: floor(a / 2^n), so a negative rounds toward -infinity as
    /// an arithmetic shift does.
    fn shr(self, a: IntConst, n: IntConst) -> IntConst {
        if a.overflow || n.overflow {
            return self.too_wide()
        }

        if n.neg {
            return IntConst{}
        }

        var q:  u64 = 0
        var rem     = a.mag
        if n.mag < (64 as u64) {
            q   = a.mag >> n.mag
            rem = a.mag & ((1 as u64) << n.mag) - (1 as u64)
        }

        if a.neg && rem != (0 as u64) {
            q = q + (1 as u64)
        }

        return self.make(a.neg, q)
    }

    /// # the walk

    /// A failure at `at`, unless an inner one already said why.
    priv fn _fail(self, at: *Expr, const why: string, d: *Decl? = null) -> IntConst {
        if self._failure == EvalFailure::None {
            self._record(at, why, d)
        }

        return IntConst{}
    }

    /// A failure at `at` that replaces an inner one's reason (the inner
    /// sits in an initializer elsewhere), unless an earlier diagnostic
    /// already covers it.
    priv fn _blame(self, at: *Expr, const why: string, d: *Decl) {
        if self._failure != EvalFailure::Reported {
            self._record(at, why, d)
        }
    }

    /// A record with no expression to point at leaves the slot open, so a
    /// later failure that has one still records.
    priv fn _record(self, at: *Expr?, const why: string, d: *Decl?) {
        self.bad      = at
        self.bad_why  = why.copy()
        self.bad_decl = d
        self._failure = if (at != &null) => (EvalFailure::Explained) else => EvalFailure::None
    }

    /// A failure an earlier diagnostic already covers. The record, if any,
    /// stays: a caller that asks quiet() first reports nothing.
    priv fn _quiet(self) -> IntConst {
        self._failure = EvalFailure::Reported
        return IntConst{}
    }

    /// The failure is one an earlier diagnostic already explains: a node X
    /// poisoned, or an earlier variant whose own value failed. The caller
    /// reports nothing, so one mistake is one error. Valid until the next
    /// eval_* call, as the record is.
    pub fn quiet(self) -> bool {
        return self._failure == EvalFailure::Reported
    }

    /// `depth` counts `const` initializers followed, so a cycle of them
    /// stops; the expression tree itself is finite.
    priv fn _eval(self, e0: *Expr?, depth: u32) -> IntConst {
        if e0 == &null {
            return IntConst{}
        }

        if e0->is_poisoned() {
            return self._quiet()
        }

        var *e? = self.tu.strip_parens(e0)
        if e == &null {
            return IntConst{}
        }

        if e->is_poisoned() {
            return self._quiet()
        }

        if isa<IntegerLiteralExpr>(e) {
            var *lit = cast<IntegerLiteralExpr>(e)
            // a C macro use that failed: its own error is out
            if lit->foreign != u32::MAX && !report_foreign_use(self.sc, lit) {
                return self._quiet()
            }

            if lit->imm == &null {
                return self._fail(e, "this literal has no value")
            }

            // a big literal's hi:lo is only its low 128 bits (`i512::MIN`'s are 0)
            if lit->is_big() || lit->get_value_hi() != (0 as u64) {
                return self.too_wide()
            }

            return self.make(false, lit->get_value_lo())
        }

        if isa<UnaryOperatorExpr>(e) {
            var *u = cast<UnaryOperatorExpr>(e)
            if !u->is_prefix() || u->resolved_op != &null {
                return self._fail(
                    e,
                    "this operator is not evaluated at compile time",
                )
            }

            var k     = u->op_token.kind
            var isneg = k == TokenKind::OpMinus
            var isnot = k == TokenKind::OpTilde || k == TokenKind::KwCompl
            var ispos = k == TokenKind::OpPlus
            if !isneg && !isnot && !ispos {
                return self._fail(
                    e,
                    "this operator is not evaluated at compile time",
                )
            }

            var inner = self._eval(u->operand, depth)
            if !inner.ok {
                return inner
            }

            if isneg {
                if self._typed && u->type_ == &null {
                    return self._fail(e, "this expression has no type")
                }

                return self.fold_unary(k, inner, self._op_type(u, u->operand))
            }

            if isnot {
                return self._complement(u, inner)
            }

            return inner
        }

        if isa<BinaryOperatorExpr>(e) {
            return self._binary(cast<BinaryOperatorExpr>(e), depth)
        }

        if isa<TypeCastExpr>(e) {
            return self._cast(cast<TypeCastExpr>(e), depth)
        }

        if isa<NamedIdentExpr>(e) {
            return self._ref(e, cast<NamedIdentExpr>(e)->resolved_decl, depth)
        }

        if isa<ChainExpr>(e) {
            var *ch = cast<ChainExpr>(e)
            if ch->steps.size() == 0 {
                return self._fail(e, "this does not evaluate at compile time")
            }

            var *last? = ch->steps.get(ch->steps.size() - 1)->resolved_decl
            if last == &null {
                last = self.scope_path(ch)
            }

            if depth == 0 && ConstEval::path_has_list(ch) {
                self.listed_paths.push(ch)
            }

            return self._ref(e, last, depth)
        }

        if isa<CallExpr>(e) {
            var extent: u64 = 0
            if self.array_extent_call(e, &extent) == ArrayExtentCall::Size {
                return self.make(false, extent)
            }

            // `__builtin_simd_lane_count<V>()` of a concrete V is a type fact
            // and of a type parameter it is the instance's.
            var q = lane_query_of(e)
            if q.word == "lane_count" && !unwrap!(q.t)->is_dependent() && lane_query_value(q) != 0 {
                return self.make(false, lane_query_value(q))
            }

            return self._fail(e, "a call is not evaluated at compile time")
        }

        return self._fail(e, "this does not evaluate at compile time")
    }

    /// A generic argument list is written on a name of `ch` before its
    /// last (`Box<i64>::K`, `Outer<i32>::Inner::sz`).
    static fn path_has_list(ch: *ChainExpr) -> bool {
        var *id? = dyn_cast_if_present<NamedIdentExpr>(ch->base)
        if id != &null && id->generic_args.size() > 0 {
            return true
        }

        for var i: usize = 0; i + 1 < ch->steps.size(); ++i {
            if ch->steps.get(i)->generic_args.size() > 0 {
                return true
            }
        }

        return false
    }

    /// `m::K` / `C::K` before ChainBinding has bound it: TypeResolve
    /// evaluates an array length (`[i32; m::K]`) in phase T, where only the
    /// head of a chain is resolved. A path of `::` steps through modules and
    /// types is looked up here as ChainBinding would, through the frozen
    /// tables; a single unambiguous hit or nothing. A name a class does not
    /// declare is its bases', as far as they are resolved (TypeResolve's
    /// _path_decl resolves them first). `count`: only the first
    /// that many steps (the path before a callee). `through_alias`: a step
    /// after an alias of a record looks in the record's pattern, for a
    /// caller that keeps the alias's arguments itself (TypeResolve's
    /// computed values); without them the hit names the class template.
    fn scope_path(self,
                  ch:            *ChainExpr,
                  count:         usize = usize::MAX,
                  through_alias: bool  = false) -> *Decl? {
        if ch->base == &null || !isa_and_present<NamedIdentExpr>(ch->base) {
            return &null
        }

        var *d? = cast<NamedIdentExpr>(unwrap!(ch->base))->resolved_decl
        for var i: usize = 0; i < ch->steps.size() && i < count; ++i {
            var *st = ch->steps.get(i)
            if d == &null
                || st->access_kind != ChainExpr::AccessKind::ColonColon
                || st->name == &null {
                return &null
            }

            var imm = self.sc->ctx->get_ident_imm(unwrap!(st->name)->name)
            if imm == u32::MAX {
                return &null
            }

            var name    = DeclName::ident(imm)
            var spelled = self.sc->ctx->get_spelling(unwrap!(st->name)->name)
            // `B4::sz` through `type B4 = Box<i32>`: the members are the
            // pattern's, an instance shell has none of its own. An
            // associated type is abstract whatever its default, as for
            // ChainBinding: which type it is depends on the head.
            if isa<TypeAliasDecl>(d) {
                if !through_alias || cast<TypeAliasDecl>(unwrap!(d))->is_associated {
                    return &null
                }

                var *al? = cast<TypeAliasDecl>(unwrap!(d))->aliased
                var *rt? = dyn_cast_if_present<RecordType>(
                    canon_unqual(if (al != &null) => (unwrap!(al)->canonical) else => &null),
                )

                if rt == &null {
                    return &null
                }

                d = self.tu.pattern_of(rt->decl)
                if d == &null {
                    return &null
                }
            }

            var scopes: [*DeclContext]
            if isa<ModuleDecl>(d) {
                NameLookup::module_scopes(d, &scopes)
            } else {
                var *dc? = NameLookup::context_of(d)
                if dc != &null {
                    scopes.push(dc)
                }
            }

            var hit: *Decl? = null
            for var k: usize = 0; k < scopes.size(); ++k {
                var r = self.sc->lookup.in_context(scopes[k], name, spelled)
                if !r.found() {
                    continue
                }

                if hit != &null || unwrap!(r.cell)->size() != 1 {
                    return &null
                }

                hit = unwrap!(r.cell)->get(0)
            }

            if hit == &null && isa<ClassDecl>(d) {
                var none:  [*Type]
                var found: [*Decl]
                MemberLookup(self.sc).lookup(
                    self.sc->types->record(
                        NameLookup::representative(d),
                        unsafe &none,
                    ),
                    name,
                    &found,
                )

                // an extension's member is no record's to name it through
                if found.size() == 1 && decl_enclosing_extension(found[0]) == &null {
                    hit = found[0]
                }
            }

            d = hit
        }

        return d
    }

    priv fn _binary(self, b: *BinaryOperatorExpr, depth: u32) -> IntConst {
        var *e = b
        if b->resolved_op != &null {
            return self._fail(
                e,
                "a user operator is not evaluated at compile time",
            )
        }

        var k = b->op_token.kind
        var known = k == TokenKind::OpPlus
            || k == TokenKind::OpMinus
            || k == TokenKind::OpStar
            || k == TokenKind::OpPipe
            || k == TokenKind::KwBitor
            || k == TokenKind::OpAmp
            || k == TokenKind::KwBitand
            || k == TokenKind::OpCaret
            || k == TokenKind::KwXor
            || k == TokenKind::OpLessLess
            || k == TokenKind::OpGreaterGreater
        if !known {
            return self._fail(
                e,
                f"'{self.sc->ctx->get_spelling(b->op_token)}' is not evaluated at compile time",
            )
        }

        var l = self._eval(b->lhs, depth)
        if !l.ok {
            return l
        }

        var r = self._eval(b->rhs, depth)
        if !r.ok {
            return r
        }

        // A shift over literals only is of the type it was given: exact
        // shifting would call `0xFFu8 << 4` a 4080 that does not fit, where
        // the program computes 0xF0.
        var shift = k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater
        var *t?   = self._op_type(b, b)
        if t == &null && shift {
            t = b->type_
        }

        if t == &null && self._typed {
            return self._fail(e, "this expression has no type")
        }

        if shift && r.neg && self._width(t) == 0 {
            return self._fail(b->rhs, "a shift count cannot be negative")
        }

        // An array extent or a value argument is never typed, so the typer
        // does not see its shifts: the count is judged here. Over a frozen
        // local the count is a run-time one, taken modulo the width.
        var w = self._width(t)
        if shift && w > 0 && self.frozen.size() == 0 {
            var *named? = dyn_cast_if_present<NamedIdentExpr>(
                self.tu.strip_parens(b->rhs),
            )

            if !self.shift_count_in_range(
                e,
                b->rhs,
                unwrap!(t),
                w,
                r,
                if (named != &null) => (named->resolved_decl) else => &null,
            ) {
                return self._quiet()
            }
        }

        return self.fold_binary(k, l, r, t)
    }

    /// The type operator `e` computes in: its node's under value_of, else
    /// what the text of `of` says (int_type).
    priv fn _op_type(self, e: *Expr, of: *Expr) -> *Type? {
        return if (self._typed) => (e->type_) else => self.int_type(of)
    }

    /// Whether the constant count `c`, written `rhs`, of the shift `n` is in
    /// [0, `w`), `w` the width of the shifted type `t`. A count outside it
    /// is SC262E with a note at `named`, the constant the count names, and
    /// poisons `n`, so a shift reached a second time reports once.
    pub fn shift_count_in_range(self,
                                n:     *Expr,
                                rhs:   *Expr,
                                t:     *Type,
                                w:     usize,
                                c:     IntConst,
                                named: *Decl?) -> bool {
        if !c.neg && !c.overflow && c.mag < (w as u64) {
            return true
        }

        if n->is_poisoned() {
            return false
        }

        var tn  = self.tu.str(t)
        var val = self.str(c)
        var msg = f"shift count {val} is not below the width of '{tn}' ({w} bits)"
        if c.neg {
            msg = f"shift count {val} is negative; a constant count of a '{tn}' shift must be in 0..{w}"
        }

        var b = self.sc->diag->report(
            DiagID::SC262E,
            rhs->range.start,
            msg.copy(),
        )

        b.first(rhs->range, f"this count is {val}")
        if named != &null && unwrap!(named)->range.is_valid() {
            b.note(
                unwrap!(named)->range.start,
                named_declared_here(self.tu.decl_name(named)),
            )
        }

        b.emit()
        n->poison()
        return false
    }

    /// `a << n` / `a >> n` in an integer type of `bits` (at most 64), as
    /// EmitIR's forms compute it: n, converted modulo 2^64 (a negative count
    /// is a large unsigned one), taken modulo R (32 up to 32 bits, else
    /// 64); `<<` keeps the low bits; `>>` is arithmetic when `signed`.
    fn shift_in(self,
                left:    bool,
                a0:      IntConst,
                n:       IntConst,
                bits:    usize,
                signed_: bool) -> IntConst {
        if a0.overflow || n.overflow {
            return self.too_wide()
        }

        var rw:  u64 = if (bits <= 32) => (32) else => (64)
        var nlow     = if (n.neg) => ((0 as u64) - n.mag) else => n.mag
        var c        = nlow & rw - (1 as u64)
        var a        = self.wrap(a0, bits, signed_)
        if !left {
            return self.shr(a, self.make(false, c))
        }

        var low = if (a.neg) => ((0 as u64) - a.mag) else => a.mag
        return self.wrap(self.make(false, low << c), bits, signed_)
    }

    /// `~x` in the type of `x`. Without an integer builtin there is no width
    /// to complement within, and guessing one (u32, or the infinite form)
    /// would give a value the C++ `~` does not, so it does not evaluate.
    priv fn _complement(self, u: *UnaryOperatorExpr, v: IntConst) -> IntConst {
        var *e = u
        var wt: *Type? = if (!is_null_addr(u->operand)) => (u->operand->type_) else => &null
        var *ot? = self.tu.as_value(wt)
        if ot == &null || !self.tu.is_integer(ot) {
            return self._fail(
                e,
                "'~' is evaluated at compile time only on an operand of an integer type",
            )
        }

        var signed_ = self.tu.is_signed_int(ot)
        var bits    = self.tu.int_bits(ot)
        if !signed_ && bits > 64 {
            return self._fail(
                e,
                f"'~' on a '{self.tu.str(ot)}' operand is not evaluated at compile time; its value can be wider than 64 bits",
            )
        }

        return self.complement_in(v, bits, signed_)
    }

    /// `x as T` to an integer T, builtin only.
    priv fn _cast(self, c: *TypeCastExpr, depth: u32) -> IntConst {
        var *e = c
        if c->resolved_op != &null || c->resolved_ctor != &null {
            return self._fail(
                e,
                "a user conversion is not evaluated at compile time",
            )
        }

        var t: *Type? = c->type_
        if t == &null && !is_null_addr(c->target) {
            t = c->target->canonical // null for an unresolved target: reported below
        }

        var *u? = self.tu.as_value(t)
        if u == &null || !self.tu.is_integer(u) {
            return self._fail(
                e,
                "only a cast to an integer type is evaluated at compile time",
            )
        }

        var v = self._eval(c->operand, depth)
        if !v.ok {
            return v
        }

        return self.wrap(v, self.tu.int_bits(u), self.tu.is_signed_int(u))
    }

    priv fn _is_frozen(self, d: *Decl?) -> bool {
        for var i: usize = 0; i < self.frozen.size(); ++i {
            if self.frozen[i] == d {
                return true
            }
        }

        return false
    }

    /// A name: a `const` / `eval` variable, or a variant above the one
    /// being defined.
    priv fn _ref(self, at: *Expr, d: *Decl?, depth: u32) -> IntConst {
        if d == &null {
            return self._fail(at, "this name does not evaluate at compile time")
        }

        // Folding through a name reads its initializer (or its
        // discriminant): the reader's result moves when that text does, even
        // where the declared type stays (AST/Context/DepLog.k).
        var unsafe *deps = dep_log_current()
        if deps != &null {
            deps->body(d as usize as u64)
        }

        var *vd? = dyn_cast<VariableDecl>(d)
        // An imported `constexpr` variable holds the value clang computed
        // (DeclImport); it has no Kairo initializer to fold.
        if vd != &null && vd->ffi_value.ok {
            return vd->ffi_value
        }

        if vd != &null {
            var nm = self.tu.decl_name(d)
            if !vd->is_const() && !vd->is_eval() && !self._is_frozen(d) {
                return self._fail(
                    at,
                    f"'{nm}' is a variable; only a 'const' or 'eval' name is a constant",
                    d,
                )
            }

            if !vd->is_eval() && self.const_decl == &null {
                self.const_decl = vd
                self.const_at   = at
            }

            if vd->init == &null || depth > 8 {
                return self._fail(
                    at,
                    f"'{nm}' has no initializer that evaluates",
                    d,
                )
            }

            var vt: *Type? = if (vd->type_ != &null) => (unwrap!(vd->type_)->canonical) else => &null
            if !vd->is_eval() && canon_has_volatile(vt) {
                self.reads_volatile = true
            }

            var c = self._eval(vd->init, depth + 1)
            if !c.ok {
                // The init sits elsewhere: point at the name, not inside it.
                self._blame(
                    at,
                    f"the initializer of '{nm}' does not evaluate",
                    d,
                )

                return c
            }

            // The constant is what the variable holds, so its own type
            // bounds it exactly as it bounds the C++ object.
            if vt != &null && self.tu.is_integer(self.tu.as_value(vt)) && !self.fits(c, vt) {
                return self._fail(
                    at,
                    f"'{nm}' is {self.str(c)}, which does not fit its type '{self.tu.str(vt)}'",
                    d,
                )
            }

            return c
        }

        // An `eval` field is a class constant (Compiler/Spec/Eval.md#eval-bindings, 7d): one value
        // per class, its initializer, as an `eval` variable is.
        var *fd? = dyn_cast<FieldDecl>(d)
        if fd != &null && fd->is_eval() {
            var fnm = self.tu.decl_name(d)
            if fd->init == &null || depth > 8 {
                return self._fail(
                    at,
                    f"'{fnm}' has no initializer that evaluates",
                    d,
                )
            }

            var fc = self._eval(fd->init, depth + 1)
            if !fc.ok {
                self._blame(
                    at,
                    f"the initializer of '{fnm}' does not evaluate",
                    d,
                )

                return fc
            }

            var ft: *Type? = if (fd->type_ != &null) => (unwrap!(fd->type_)->canonical) else => &null
            if ft != &null && self.tu.is_integer(self.tu.as_value(ft)) && !self.fits(fc, ft) {
                return self._fail(
                    at,
                    f"'{fnm}' is {self.str(fc)}, which does not fit its type '{self.tu.str(ft)}'",
                    d,
                )
            }

            return fc
        }

        var *v? = dyn_cast<EnumVariantDecl>(d)
        if v != &null {
            return self._variant(at, v)
        }

        return self._fail(at, f"'{self.tu.decl_name(d)}' is not a constant")
    }

    /// A variant of the enum being defined, above the defining one. Its
    /// value is already written: StmtTyping fills the slot in declaration
    /// order. The test is by POSITION, never by whether the slot is ok, so a
    /// forward reference fails the same way however often the enum is walked.
    priv fn _variant(self, at: *Expr, v: *EnumVariantDecl) -> IntConst {
        var nm    = self.tu.decl_name(v)
        var *vdc? = v->semantic_dc
        var *owner? = if (vdc != &null) => (dyn_cast_if_present<EnumDecl>(
                          vdc->owner_decl(),
                      ))
                      else => &null
        var same = self._en != &null && owner != &null
        if same {
            var *a? = NameLookup::representative(owner)
            var *b? = NameLookup::representative(self._en)
            same = a == b
        }

        if !same {
            return self._fail(
                at,
                f"'{nm}' is a variant of another enum; only this enum's own variants are constants here",
            )
        }

        var pos = unwrap!(owner)->variants.size()
        for var i: usize = 0; i < unwrap!(owner)->variants.size(); ++i {
            if unwrap!(owner)->variants[i] == v {
                pos = i
                break
            }
        }

        if pos == unwrap!(owner)->variants.size() {
            return self._fail(at, f"'{nm}' is not a variant of this enum")
        }

        if pos == self._pos {
            return self._fail(at, f"'{nm}' is the variant being defined")
        }

        if pos > self._pos {
            return self._fail(
                at,
                f"'{nm}' is declared below this variant, so it has no value yet",
                v,
            )
        }

        if !v->value.ok { // its own failure was reported.
            return self._quiet()
        }

        return v->value
    }
}
