/// --- The Kairo Project ------------------------- Sema/Type/Operator.k --- ///
///
/// Unary, binary and assignment operators. Builtin operands follow
/// the lattice's §6 unification; anything else is a user operator
/// found under its op_name key and resolved as a call with the
/// receiver operand bound to `self`.
///
///   \detail
///     §6, verbatim: for operands A != B, if W(A->B) and not W(B->A) the
///     operand type is B; the mirror gives A; otherwise error. There is no
///     "usual arithmetic conversion" and `u32 + i32` is an error on purpose.
///     Comparison uses the same unification and yields bool; a shift's left
///     operand takes the expected type and its right operand is typed
///     independently; compound assignment converts the right operand only.
///
///     An operand with no type of its own (an untyped literal, a list
///     literal, `.V`) takes the other side's type (§5), on EITHER side:
///     the other operand is typed first. That is why `x + 1` and `1 + x`
///     work for any integer x with no conversion at all, and why `.North ==
///     d` is `d == .North`. A shift's literal left operand with no expected
///     type takes an integer count's type: `1 << 4u8` is a u8 shift.
///
///   \par User operators
///     Candidates come from four places and rank in ONE set
///     (OverloadResolution::resolve_mixed), the sources C++ has
///     ([over.match.oper]/3): the receiver operand's members and extensions
///     (MemberLookup) under `DeclName::op_name(k0, k1)`; free operators found
///     by ADL in the modules of either operand's type; free operators in the
///     FILE either operand's type was declared in (MemberLookup::
///     declaring_scope); and free operators in unqualified scope at the use
///     site. Members take the receiver as `self`; frees take every operand as
///     an argument. The receiver is passed WITH the object's cv, so
///     `const v + w` needs an `op +(const self, ...)` exactly as a method call
///     would, and a use on a const object is X's error rather than clang's.
///
///   \par Derived operators
///     `!=` from `op ==`, and the four relationals from `op <=>`, when the
///     type declares no operator of its own (C++20's rewritten candidates,
///     minus the reversed ones). `==` and `!=` also come from `op <=>` when
///     there is no `op ==`: Kairo's rule, not C++'s, so never on an
///     imported record. resolved_op is the underlying decl and op_rewrite
///     says how it is rendered; the lowering looks nothing up. A declared
///     comparison always wins over the derived one (OperatorSignatureCheck
///     warns that it shadows it); InterfaceEmitter writes the derived six
///     into the C++ class, so a C++ host sees what Kairo does.
///
///     Compound assignment is ONE definition per pair. A type declares `op +`
///     or `op +=`, never both, and the other is derived: `a += b` is
///     `a = a + b` from `op +`; `a + b` is "copy a, `+=` b, yield the copy"
///     from `op +=`. Both applying to one use is the rule broken across scopes
///     and is an error here. An imported C++ type gets exactly what C++
///     declares. `a += b` on a record is a statement: its type is void.
///
///   \par ADT `==`
///     `==` / `!=` on two values of one ADT enum that declares no `op ==`
///     compares the variants, not the payloads. No operator is bound: the
///     node's tag_eq is set and OperatorLowering writes the compare of the
///     two tag fields. The user lookup runs first, so an `op ==` from any
///     source replaces it. A nullable ADT operand keeps builtin equality;
///     two instances of one generic enum have no `==`.
///
///   \par `===`
///     Not overloadable. Valid when an operand is nullable: both non-null and
///     equal, a nullable pointer comparing what it points to. Typed here,
///     lowered by the nullable trio, never rewritten by OperatorLowering.
///
///   \par `^^`
///     On primitives a call to the `pow` lang item, typed like a shift: the
///     base's type is the result, the exponent is any integer typed on its
///     own. On a record, the user's `op ^^`.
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
ffi "c++" import "vector"

import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::Context::SymbolTable::DeclName
import AST::Context::SymbolTable::OverloadCell
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_extension_of,
    decl_is_cxx_instance,
    decl_is_imported,
    decl_is_instance,
    decl_name_tok,
    decl_pattern,
    decl_written_type,
    derives_comparisons,
}
import AST::ExprFacts::{
    callee_decl,
    callee_expr_decl,
    runtime_array_of,
    setter_store_target,
    subscript_of,
    subscript_prefix,
    typeof_side,
    written_root,
}
import AST::Kind::DeclKind::to_string
import AST::Kind::ExprKind::{
    ExprKind,
    to_string,
}
import AST::LangItems::{
    WellKnownType,
    to_string,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    QUAL_CONST,
    RecordType,
    canon_has_atomic,
    canon_has_const,
    canon_quals,
    canon_unqual,
    is_c_character,
}
import AST::Node::Casting::{
    cast,
    cast_present,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    AdtRole,
    ClassDecl,
    EnumDecl,
    ExtensionDecl,
    FieldDecl,
    FunctionDecl,
    GenericParamDecl,
    ParamDecl,
    StorageClass,
    StructDecl,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    OpRewrite,
    SubscriptExpr,
    TupleLiteralExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
    UnwrapExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    NullLiteralExpr,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    NullableType,
    PointerType,
}
import AST::OperatorFacts::OperatorFacts
import AST::RuntimeShape::sized_field
import AST::VisibilityFacts::decl_in_library
import Diagnostic::Code::DiagCode
import Diagnostic::NoteText::named_declared_here
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::ConstEval::ConstEval
import Sema::Resolve::ConversionHop::ConversionHop
import Sema::Resolve::NameLookup::SemaLookupResult
import Sema::Type::ArrayConvert::{
    reads_place,
    same_read,
}
import Sema::Type::BinderBorrow::{
    borrowed_binder_of,
    note_borrowed_binder,
}
import Sema::Type::Conversion::ImplicitRank
import Sema::Type::LaneRules::{
    LaneOps,
    as_lane,
}
import Sema::Type::Member::{
    SUB_SOFT,
    SUB_STORE,
    SUB_WRITE,
}
import Sema::Type::NullnessFlow::{
    NULL_READ_NARROWED,
    NullCond,
    Nullness,
    null_env_copy,
    null_flow_type_is_nullable,
    null_literal_of,
    null_param_at,
    null_place_of,
}
import Sema::Type::OverloadResolution::{
    ArgInfo,
    LitKind,
    OvlOutcome,
    OvlResult,
}
import Sema::Type::Stmt::TyperFrame
import Sema::Type::Substitution::Substitution
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::{
    TokenKind,
    token_kind_to_readable_string,
}

// TODO(DUCK-GENERIC): T uses arg_info, call_result_type, check_convertible, conv, cur_frame, denoted_type, fail, finish, finish_call_args, flow, frames, in_unsafe, ... (32). Stage 0 was duck-typed; bound it or keep `: type`.
pub class <T: type> OperatorTyping {
    @move
    fn OperatorTyping(self, other: Self) = default
    fn OperatorTyping(self) = default
    priv inline fn dyn(self) -> unsafe *T {
        return unsafe ((&self) as *T)
    }

    /// # classification of the operator token

    priv fn _is_arith(self, k: TokenKind) -> bool {
        return k == TokenKind::OpPlus
            || k == TokenKind::OpMinus
            || k == TokenKind::OpStar
            || k == TokenKind::OpSlash
            || k == TokenKind::OpPercent
    }

    priv fn _is_bitwise(self, k: TokenKind) -> bool {
        return k == TokenKind::OpAmp
            || k == TokenKind::OpPipe
            || k == TokenKind::OpCaret
            || k == TokenKind::KwBitand
            || k == TokenKind::KwBitor
            || k == TokenKind::KwXor
    }

    priv fn _is_shift(self, k: TokenKind) -> bool {
        return k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater
    }

    /// `%` (or `%=`, `k` its base) with a float operand: no builtin remainder
    /// takes a float, and accepting it here would only move the error to
    /// the backend. SC067E at the operator, a note on the float operand.
    /// True after reporting.
    priv fn _refuse_float_operand(self,
                                  n:   *Expr,
                                  tok: Token,
                                  k:   TokenKind,
                                  l:   *Expr,
                                  lt:  *Type?,
                                  r:   *Expr,
                                  rt:  *Type?) -> bool {
        if !OperatorFacts::integer_only(k) {
            return false
        }

        var l_fl = self.dyn()->tu.is_float(lt)
        if !l_fl && !self.dyn()->tu.is_float(rt) {
            return false
        }

        if !n->is_poisoned() {
            var sym        = self.dyn()->sc->ctx->get_spelling(tok)
            var fe: *Expr  = if (l_fl) => (l) else => r
            var ft: *Type? = if (l_fl) => (lt) else => rt
            var fts        = self.dyn()->tu.str(ft)
            var b = self.dyn()->sc->diag->report(
                DiagID::SC067E,
                tok.range.start,
                f"'{sym}' requires integer operands, not '{self.dyn()->tu.str(lt)}' and '{self.dyn()->tu.str(rt)}'",
            )

            b.first(tok.range, "no remainder is built in on a float")
            b.note(fe->range.start, f"this operand is '{fts}'")->child_first(
                fe->range,
            )

            b.emit()
        }

        n->poison()
        return true
    }

    /// # shift counts (SHIFT spec §1, §4)

    /// The count of a builtin shift on integer `lt`, checked once its
    /// operands are typed. A count that evaluates at compile time must be in
    /// [0, W): past the width it is SC262E here, though at run time it would
    /// be taken modulo the register width; a constant that large is a
    /// mistake, not a request for the modulo. Returns whether the count is
    /// proven in [0, W), which the caller records as no_wrap so EmitIR
    /// leaves the mask out: a constant, or `e & K` (0 <= K < W), or
    /// `e % K` (1 <= K <= W, e unsigned). Never reports on a poisoned node.
    priv fn _shift_count(self, n: *Expr, rhs: *Expr?, lt: *Type) -> bool {
        var lv: *Type? = self.dyn()->tu.as_value(lt)
        var is_byte = lv != &null && self.dyn()->tu.is_builtin(lv, BuiltinKind::Byte)
        if lv == &null || !(self.dyn()->tu.is_integer(lv) || is_byte) || lv->is_dependent() {
            return false
        }

        var w = if (is_byte) => (8 as usize) else => self.dyn()->tu.int_bits(lv)
        if w == 0 || rhs == &null || rhs->is_poisoned() {
            return false
        }

        var ce = ConstEval(self.dyn()->sc)
        var c  = ce.eval_int(rhs)
        if c.ok {
            var named: *NamedIdentExpr? = dyn_cast_if_present<NamedIdentExpr>(
                self.dyn()->tu.strip_parens(rhs),
            )

            if !ce.shift_count_in_range(
                n,
                unwrap!(rhs),
                unwrap!(lv),
                w,
                c,
                if (named != &null) => (named->resolved_decl) else => &null,
            ) {
                return false
            }

            // the count shifted by is the one the run time computes
            var v = ce.value_of(rhs)
            return v.ok && !v.neg && !v.overflow && v.mag < (w as u64)
        }

        var m: *BinaryOperatorExpr? = dyn_cast_if_present<BinaryOperatorExpr>(
            self.dyn()->tu.strip_parens(rhs),
        )

        if m == &null || m->resolved_op != &null {
            return false
        }

        var mk = m->op_token.kind
        if mk == TokenKind::OpAmp || mk == TokenKind::KwBitand {
            var kr = ConstEval(self.dyn()->sc).value_of(m->rhs)
            if !kr.ok {
                kr = ConstEval(self.dyn()->sc).value_of(m->lhs)
            }

            return kr.ok && !kr.neg && !kr.overflow && kr.mag < (w as u64)
        }

        if mk == TokenKind::OpPercent {
            var et: *Type? = self.dyn()->tu.as_value(m->lhs->type_)
            if et == &null || !self.dyn()->tu.is_integer(et) || self.dyn()->tu.is_signed_int(unwrap!(et)) {
                return false
            }

            var kp = ConstEval(self.dyn()->sc).value_of(m->rhs)
            return kp.ok && !kp.neg && !kp.overflow && kp.mag >= (1 as u64) && kp.mag <= (w as u64)
        }

        return false
    }

    /// uncalled_fn for operand `e` of operator `k`: what fits is a `bool`
    /// under `&&` / `||`, else the other operand's value type, `other`.
    /// Never between two functions: `f == g` compares them.
    priv fn _uncalled_operand(self, k: TokenKind, e: *Expr, other: *Type?) -> bool {
        if self._is_logical(k) {
            return self.dyn()->uncalled_fn(
                e,
                self.dyn()->tu.builtin(BuiltinKind::Bool),
            )
        }

        var *ov? = self._ref_value(other)
        if ov == &null || isa_and_present<FunctionPointerType>(canon_unqual(ov)) {
            return false
        }

        return self.dyn()->uncalled_fn(e, ov)
    }

    priv fn _is_logical(self, k: TokenKind) -> bool {
        return k == TokenKind::OpAmpAmp
            || k == TokenKind::OpPipePipe
            || k == TokenKind::KwAnd
            || k == TokenKind::KwOr
    }

    priv fn _is_equality(self, k: TokenKind) -> bool {
        return k == TokenKind::OpEqualEqual
            || k == TokenKind::OpExclaimEqual
            || k == TokenKind::KwNotEq
    }

    /// `==` / `!=` on two nullables of different types (`*D?` and `*B?`,
    /// `*T?` and `*const T?`): the backend has no equality taking two
    /// different nullables, so emission has to step in.
    priv fn _nullable_pair(self, k: TokenKind, lt: *Type, rt: *Type) -> bool {
        return self._is_equality(k)
            && self.dyn()->tu.nullable_inner(lt) != &null
            && self.dyn()->tu.nullable_inner(rt) != &null
            && canon_unqual(lt) != canon_unqual(rt)
    }

    /// `t` is no nullable, and no argument makes it one: only a `: type`
    /// parameter, or a type C++ computes from one, may still turn out to be.
    priv fn _never_null(self, t: *Type) -> bool {
        var tu = &self.dyn()->tu
        return tu->nullable_inner(t) == &null
            && (!self._is_dependent(t)
                || tu->op_checked_head(t) != &null
                || tu->pointee(t) != &null
                || tu->record_decl(t) != &null)
    }

    priv fn _is_inequality(self, k: TokenKind) -> bool {
        return k == TokenKind::OpExclaimEqual || k == TokenKind::KwNotEq
    }

    /// An operator that is the left operand's own. `??` and `===` take the
    /// nullable and `in` is the right operand's, so they are not.
    priv fn _is_own_op(self, k: TokenKind) -> bool {
        return k != TokenKind::OpQuestionQuestion
            && k != TokenKind::OpEqualEqualEqual
            && k != TokenKind::KwIn
    }

    priv fn _is_relational(self, k: TokenKind) -> bool {
        return k == TokenKind::OpLess
            || k == TokenKind::OpGreater
            || k == TokenKind::OpLessEqual
            || k == TokenKind::OpGreaterEqual
    }

    /// Dependent in either sense: a type mentioning a generic parameter, and
    /// one whose ARGUMENTS do. Both mean "not knowable until instantiation".
    priv fn _is_dependent(self, t: *Type?) -> bool {
        if t == &null {
            return false
        }

        return t->is_dependent() || t->is_instantiation_dependent()
    }

    /// The interfaces a bounded generic parameter `t` promises, as their
    /// canonical instances (`T impl Same`, `T impl Container<U>`), or none
    /// when `t` is not a bare parameter or has no interface bound. An
    /// operator on such an operand is the bound's requirement, as a member
    /// call on it is (ChainBinding's dependent path): binding it here is what
    /// sends it through the interface's witness (Compiler/Spec/Witnesses.md#call-sites).
    /// MemberTyping's `op []` reads it too, so a subscript and a binary
    /// operator on one T see the same bounds.
    fn bound_ifaces(self, t: *Type) -> [*Type] {
        return Substitution(self.dyn()->sc).bound_ifaces(t)
    }

    /// Where a bounded parameter `t`'s operators come from: bound_ifaces,
    /// then the bases its `derives` bounds name (Substitution::bound_scopes). A
    /// base's operator is an ordinary member, bound and emitted as one; an
    /// interface's is a requirement, called through the witness.
    fn bound_scopes(self, t: *Type?) -> [*Type] {
        if t == &null {
            return []
        }

        return Substitution(self.dyn()->sc).bound_scopes(unwrap!(t))
    }

    priv fn _bounded(self, t: *Type?) -> bool {
        return self.bound_scopes(t).size() > 0
    }

    /// The requirement(s) that would give `sym` (an operator's spelling) on
    /// a bounds-checked parameter, as the derivations below try them:
    /// `!=` from `==`, a relational from `<=>`, `a + b` from `+=`.
    priv fn _granting(self, k: TokenKind, const sym: string) -> string {
        if self._is_inequality(k) {
            return f"'op {sym}' or 'op =='"
        }

        if self._is_relational(k) {
            return f"'op {sym}' or 'op <=>'"
        }

        if OperatorFacts::compound_of(k) != TokenKind::TkUnknown {
            return f"'op {sym}' or 'op {sym}='"
        }

        return f"'op {sym}'"
    }

    /// The D0 refusal of a binary operator touching a bounds-checked
    /// head that nothing granted it (TypeUtil::op_checked_head). The
    /// left operand's parameter is named: Kairo's operators are the left
    /// operand's. A parameter on the right of a CONCRETE left operand is
    /// refused too (`1 + t`: an `i32` has no `+` taking a T); one beside a
    /// dependent composite (`*T`, `Rep<T>`) is that composite's business
    /// and still defers. True after reporting. `in` is the right operand's:
    /// its caller passes the operands swapped.
    priv fn _refuse_checked(self,
                            n:  *BinaryOperatorExpr,
                            k:  TokenKind,
                            lt: *Type,
                            rt: *Type) -> bool {
        var sym            = self.dyn()->sc->ctx->get_spelling(n->op_token)
        var gl             = self.dyn()->tu.op_checked_head(lt)
        var gr             = self.dyn()->tu.op_checked_head(rt)
        var gp:     *Decl? = gl
        var bounded        = gl != &null && self._bounded(lt)
        if gp == &null {
            if gr == &null || self._is_dependent(lt) {
                return false
            }

            gp = gr
            if self._bounded(rt) {
                self.dyn()->fail(
                    n,
                    DiagID::SC066E,
                    f"no operator '{sym}' for operands '{self.dyn()->tu.str(lt)}' and '{self.dyn()->tu.str(rt)}': an operator a bound grants is its parameter's, on the left",
                )

                return true
            }
        }

        if self._is_logical(k) {
            self.dyn()->fail(
                n,
                DiagID::SC067E,
                "logical operators require 'bool' operands; use a comparison or an explicit cast",
            )

            return true
        }

        var pname = self.dyn()->tu.head_spelling(
            if (gl != &null) => (lt) else => rt,
        )

        self.dyn()->needs_bound(
            n,
            unwrap!(gp),
            bounded,
            f"'{sym}' on '{pname}' needs a bound that declares {self._granting(k, sym)}",
        )

        return true
    }

    /// `.V == t` and `t == .V` where `t` is a checked parameter that has no
    /// bound at all. The `.V` has no enum to resolve against and stays
    /// unknown, but the operator on `t` is refused whatever the other operand
    /// is, as it is for `t == u` (_refuse_checked). A parameter with bounds is
    /// left alone: they decide which operators it has. True after reporting.
    priv fn _refuse_dotted_operand(self,
                                   n:  *BinaryOperatorExpr,
                                   k:  TokenKind,
                                   lt: *Type?,
                                   rt: *Type?) -> bool {
        if !self._is_own_op(k) || (lt == &null) == (rt == &null) {
            return false
        }

        var untyped = if (lt == &null) => (n->lhs) else => n->rhs
        if untyped->is_poisoned() || !self.dyn()->is_context_typed(untyped) {
            return false
        }

        var ot: *Type? = self.dyn()->tu.as_value(
            if (lt == &null) => (rt) else => lt,
        )

        if self.dyn()->tu.op_checked_head(ot) == &null || self._bounded(ot) {
            return false
        }

        return self._refuse_checked(n, k, unwrap!(ot), unwrap!(ot))
    }

    /// Each element `ps` (TypeUtil::tuple_params) of tuple `t` is Eq by its
    /// parameter's bounds, as a generic callee's argument is held to the
    /// caller's (CallTyping::_param_meets). False after the bound error at
    /// `n` for the first that is not. Any other dependent element is the
    /// instance's to answer (ConformanceChecking::_dependent_tuple).
    priv fn _tuple_elems_eq(self, n: *BinaryOperatorExpr, t: *Type, const ps: [*Type]) -> bool {
        var iface: *Type? = self.dyn()->tu.eq_iface()
        for var i: usize = 0; i < ps.size(); ++i {
            var x: *Type = ps[i]
            if self.dyn()->_param_meets(x, iface) {
                continue
            }

            var gp: *GenericParamDecl? = self.dyn()->tu.op_checked_param(x)
            if gp == &null {
                continue
            }

            var sym = self.dyn()->sc->ctx->get_spelling(n->op_token)
            self.dyn()->needs_bound(
                n,
                unwrap!(gp),
                self._bounded(x),
                f"'{sym}' on '{self.dyn()->tu.str(t)}' compares its elements, and '{self.dyn()->tu.str(x)}' needs a bound that grants 'Eq'",
            )

            return false
        }

        return true
    }

    /// A class, struct or union. Not an enum: a plain enum compares natively.
    /// `o == p` on a `V?` (and `!=`, `===`, `===` through pointers): the
    /// operator compares the values `li` and `ri` hold with `==`, which on
    /// lanes gives a mask, not the `bool` it needs. SC066E, as for a
    /// record with no `op ==`. True: reported.
    priv fn _lane_eq_refused(self,
                             n:  *BinaryOperatorExpr,
                             lt: *Type,
                             rt: *Type,
                             li: *Type?,
                             ri: *Type?) -> bool {
        var *side = lt
        var *lv?  = as_lane(li)
        if lv == &null {
            side = rt
            lv   = as_lane(ri)
        }

        if lv == &null {
            return false
        }

        var b = self.dyn()->sc->diag->report(
            DiagID::SC066E,
            n->op_token.range.start,
            f"no '{self._label(n->op_token)}' on '{self.dyn()->tu.str(side)}': '==' on '{lv->spelling()}' compares lanes and gives a mask, not 'bool'",
        )

        b.first(n->range)
        b.note(
            n->range.start,
            "unwrap both sides, compare with '==' and reduce with '__builtin_simd_all'",
        )

        b.emit()
        n->poison()
        return true
    }

    priv fn _is_plain_record(self, t: *Type) -> bool {
        var d = self.dyn()->tu.record_decl(self.dyn()->tu.strip_nullable(t))
        if d == &null {
            return false
        }

        return isa_and_present<ClassDecl>(d)
            || isa_and_present<StructDecl>(d)
            || isa_and_present<UnionDecl>(d)
    }

    /// A record imported from a C++ header (not a Kairo one), or an instance
    /// of an imported template: `__wrap_iter<const int*>` is clang's
    /// instantiation, and only its primary carries the import stamp.
    priv fn _is_imported_record(self, t: *Type) -> bool {
        var d = self.dyn()->tu.record_decl(t)
        if d == &null {
            return false
        }

        if decl_is_imported(d) {
            return true
        }

        return decl_is_cxx_instance(d)
    }

    /// `t` is an enum imported from C++. Its comparisons are C++'s
    /// built-in candidates, which compete with every operator ADL finds
    /// in its namespace; a user `operator==` template there that cannot take
    /// the enum is no reason to refuse `e == E::a`.
    priv fn _is_imported_enum(self, t: *Type) -> bool {
        var *c? = canon_unqual(t)
        if c == &null || !isa<RecordType>(c) {
            return false
        }

        var *d? = cast<RecordType>(c)->decl
        return d != &null && isa<EnumDecl>(d) && decl_is_imported(d)
    }

    /// An unscoped C++ enum takes part in `& | ^ ~` as C++'s integral
    /// promotion does: as the type clang promotes it to (DeclImport reads
    /// it), unsigned for an enum with an unsigned or out-of-int-range value.
    /// Null for any other type.
    priv fn _unscoped_cxx_int(self, t: *Type) -> *Type? {
        var *c? = canon_unqual(t)
        if c == &null || !isa<RecordType>(c) {
            return &null
        }

        var *d? = cast<RecordType>(c)->decl
        if d == &null || !isa<EnumDecl>(d) || !decl_is_imported(d) {
            return &null
        }

        var unsafe *def = cast<EnumDecl>(d)->definition()
        if def == &null || def->ffi_scoped_enum {
            return &null
        }

        return def->promoted
    }

    priv fn _label(self, tok: Token) -> string {
        return "op " + self.dyn()->sc->ctx->get_spelling(tok)
    }

    /// §6 unification, or null. Operands are read as values; their
    /// top-level cv is gone by the time they meet.
    fn unify_operands(self, a_in: *Type?, b_in: *Type?) -> *Type? {
        if a_in == &null || b_in == &null {
            return &null
        }

        var a: *Type? = self.dyn()->tu.as_value(a_in)
        var b: *Type? = self.dyn()->tu.as_value(b_in)
        if a == b {
            return a
        }

        // implicit_builtin: operands unify on the lattice, never through a
        // user's `@implicit op as` (see Conversion::join).
        var ab = self.dyn()->conv.implicit_builtin(a, b)
        var ba = self.dyn()->conv.implicit_builtin(b, a)
        if ab != ImplicitRank::None && ba == ImplicitRank::None {
            return b
        }

        if ba != ImplicitRank::None && ab == ImplicitRank::None {
            return a
        }

        return &null
    }

    /// # user operators: candidates

    /// The cv of the object `t` denotes: through any C++ reference (a
    /// reference is its referee), not through a pointer. MemberTyping reads a
    /// method call's receiver the same way.
    priv fn _object_quals(self, t: *Type?) -> u8 {
        var *c? = t
        while c != &null {
            if isa<CXXLValueRefType>(c) {
                c = cast<CXXLValueRefType>(c)->referee
                continue
            }

            if isa<CXXRValueRefType>(c) {
                c = cast<CXXRValueRefType>(c)->referee
                continue
            }

            break
        }

        return canon_quals(c)
    }

    /// The receiver OverloadResolution ranks `self` / `const self` against:
    /// the operand's value type carrying the object's cv. as_value() strips
    /// both, which is right for the result type and wrong here.
    priv fn _receiver_of(self, e: *Expr?) -> *Type? {
        if e == &null || e->type_ == &null {
            return &null
        }

        var q = self._object_quals(e->type_)
        var v: *Type? = self.dyn()->tu.strip_nullable(
            self.dyn()->tu.as_value(e->type_),
        )

        if v == &null {
            return &null
        }

        return self.dyn()->sc->types->qualified(v, q)
    }

    /// The scope an unqualified `op +` would be looked up from here: the
    /// enclosing function (an out-of-line body's is its owner's), else the TU.
    priv fn _use_site_scope(self) -> *DeclContext {
        // typed: a generic base's body resolves members by name
        var frames: *[TyperFrame] = &self.dyn()->frames
        var n                     = frames->size()
        for var i: usize = 0; i < n; ++i {
            var *fr = &(*frames)[n - 1 - i]
            // A typed local: the cast below must see a FunctionDecl. A cast
            // that emits as a reinterpret misses DeclContext's offset in
            // FunctionDecl (its second base).
            var fdecl: *FunctionDecl? = fr->fn_decl
            if fdecl != &null {
                return unwrap!(fdecl)
            }
        }

        var file_tu: *TranslationUnit? = self.dyn()->sc->tu
        return unwrap!(file_tu)
    }

    priv fn _has(self, const v: [*Decl], d: *Decl) -> bool {
        for var i: usize = 0; i < v.size(); ++i {
            if (v)[i] == d {
                return true
            }
        }

        return false
    }

    /// Everything named `name` that applies with `recv_ty` as the receiver:
    /// members and extension members into `cands`, free operators into
    /// `frees`. `other` is the other operand's type or null. For `++`/`--`
    /// `want_postfix` (0 prefix, 1 postfix, -1 either) drops the wrong fixity:
    /// `op l++` and `op r++` share a cell and differ only there.
    priv fn _gather(self,
                    name:         DeclName,
                    recv_ty:      *Type?,
                    other:        *Type?,
                    want_postfix: i32,
                    cands:        *[*Decl],
                    frees:        *[*Decl]) {
        // A bounded parameter offers its bounds' requirements and nothing
        // else: no ADL, no free operator, since neither can be known to apply
        // to every T the bound admits. A base's free operators are no
        // exception: they take the base by value, and a T does not slice
        // into one implicitly any more than a derived record does.
        var bound = self.bound_scopes(recv_ty)
        if bound.size() > 0 {
            for var i: usize = 0; i < bound.size(); ++i {
                self.dyn()->ml.lookup(bound[i], name, cands)
            }

            // A bound that requires both `op l++` and `op r++` offers both
            // under the one `++` key: keep the fixity the use wrote, as for
            // a concrete receiver below.
            if want_postfix >= 0 {
                self._filter_fixity(&*cands, want_postfix == 1)
            }

            return
        }

        if recv_ty != &null {
            self.dyn()->ml.lookup(
                self.dyn()->tu.strip_nullable(recv_ty),
                name,
                cands,
            )
        }

        // A C++ hidden friend sits in its class's table but is no member: it
        // takes every operand as an argument, and ADL reaches it through
        // EITHER operand's class (DeclImport::declare_friend).
        self._move_friends(&*cands, frees)
        if other != &null && self.dyn()->tu.record_decl(other) != &null {
            var theirs: [*Decl]
            self.dyn()->ml.lookup(
                self.dyn()->tu.strip_nullable(other),
                name,
                &theirs,
            )

            for var i: usize = 0; i < theirs.size(); ++i {
                var *f? = dyn_cast<FunctionDecl>(theirs[i])
                if f == &null || f->is_method() {
                    continue
                }

                if self._has(*frees, theirs[i]) {
                    continue
                }

                frees->push(theirs[i])
            }
        }

        var scopes: [*DeclContext]
        if recv_ty != &null {
            self.dyn()->ml.associated_scopes(recv_ty, &scopes)
            self.dyn()->ml.declaring_scope(recv_ty, &scopes)
        }

        if other != &null {
            self.dyn()->ml.associated_scopes(other, &scopes)
            self.dyn()->ml.declaring_scope(other, &scopes)
        }

        self.dyn()->ml.adl_candidates(&scopes, name, "", cands, frees)

        // The use site. A member reached this way (an operator of the
        // enclosing type, from inside one of its methods) already came through
        // ml.lookup if it applies; only free functions are new here.
        var r: SemaLookupResult = self.dyn()->sc->lookup.unqualified(
            self._use_site_scope(),
            name,
        )

        if r.found() {
            var ocell: *OverloadCell = unwrap!(r.cell)
            for var i: usize = 0; i < ocell->size(); ++i {
                var d: *Decl?         = ocell->get(i)
                var f: *FunctionDecl? = dyn_cast_if_present<FunctionDecl>(d)
                if f == &null || unwrap!(f)->is_method() {
                    continue
                }

                if self._has(*cands, unwrap!(d)) || self._has(*frees, unwrap!(d)) {
                    continue
                }

                frees->push(unwrap!(d))
            }
        }

        self._filter_free_applies(&*frees, recv_ty, other)

        if want_postfix < 0 {
            return
        }

        self._filter_fixity(&*cands, want_postfix == 1)
        self._filter_fixity(&*frees, want_postfix == 1)
    }

    /// Move the non-methods member lookup found (hidden friends) to `frees`.
    priv fn _move_friends(self, @inout cands: [*Decl], frees: *[*Decl]) {
        var keep: [*Decl]
        for var i: usize = 0; i < cands.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>((cands)[i])
            if f != &null && !f->is_method() && decl_is_imported((cands)[i]) {
                if !self._has(*frees, (cands)[i]) {
                    frees->push((cands)[i])
                }

                continue
            }

            keep.push((cands)[i])
        }

        (cands) = keep
    }

    /// Drop the free operators that cannot take these operands at all. A
    /// free operator is reached by NAME from the use site, so `op +(F, F)`
    /// at file scope is in every `+`'s cell, and a candidate that exists
    /// is what `found` means to every caller: it suppresses the derived
    /// forms, builtin enum equality, and makes `+=` beside a type's own
    /// `op +=` look like both halves of a pair. Arity and an implicit
    /// conversion per operand decide it; a dependent parameter is the
    /// instantiation's to decide, so it stays.
    priv fn _filter_free_applies(self, @inout v: [*Decl], recv_ty: *Type?, other: *Type?) {
        // C++ looks an operator function up only when an operand has class
        // or enumeration type ([over.match.oper]/1): `p != nullptr` on two
        // pointers is the builtin, whatever ADL through `T*`'s namespace
        // would reach. Kept, clang's own free operator templates
        // (CustomizableOptional's `!=`) made `dyn_cast<TagDecl>(m) !=
        // &null` an SC063E with no viable candidate.
        var cxx_ok = self._class_or_enum(recv_ty) || self._class_or_enum(other)
        var keep: [*Decl]
        for var i: usize = 0; i < v.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>((v)[i])
            if f != &null && !cxx_ok && decl_is_imported((v)[i]) {
                continue
            }

            if f == &null || self._free_may_apply(f, recv_ty, other) {
                keep.push((v)[i])
            }
        }

        (v) = keep
    }

    /// `t`, references and nullability peeled, is a record or an enum: an
    /// operand that lets C++ consider operator functions at all.
    priv fn _class_or_enum(self, t: *Type?) -> bool {
        if t == &null {
            return false
        }

        var v: *Type? = self.dyn()->tu.strip_nullable(
            self.dyn()->tu.as_value(t),
        )

        if v == &null {
            return false
        }

        if v->is_dependent() {
            return true
        }

        return self.dyn()->tu.record_decl(v) != &null
    }

    priv fn _free_may_apply(self, f: *FunctionDecl, recv_ty: *Type?, other: *Type?) -> bool {
        if f->is_variadic || f->generic_params.size() > 0 {
            return true
        }

        var want: usize = if (other != &null) => (2) else => 1
        if f->params.size() != want {
            return false
        }

        if !self._operand_fits(f->params[0], recv_ty) {
            return false
        }

        if other != &null && !self._operand_fits(f->params[1], other) {
            return false
        }

        return true
    }

    priv fn _operand_fits(self, p: *ParamDecl?, t: *Type?) -> bool {
        if p == &null || p->type_ == &null || unwrap!(p->type_)->canonical == &null {
            return true
        }

        if t == &null || unwrap!(p->type_)->is_dependent() {
            return true
        }

        var *pt? = canon_unqual(unwrap!(p->type_)->canonical)
        return self.dyn()->conv.implicit(
            canon_unqual(self.dyn()->tu.as_value(t)),
            pt,
        ) != ImplicitRank::None
    }

    priv fn _filter_fixity(self, @inout v: [*Decl], postfix: bool) {
        var keep: [*Decl]
        for var i: usize = 0; i < v.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>((v)[i])
            if f != &null && OperatorFacts::is_postfix(f) != postfix {
                continue
            }

            keep.push((v)[i])
        }

        (v) = keep
    }

    /// Record the winner on the operator node. OperatorLowering reads these
    /// and never looks an operator up again.
    priv fn _record(self, n: *Expr, r: *OvlResult, via_free: bool) {
        var *d?                 = r->decl
        var iv: *InstanceEntry? = r->instance
        n->inout_rivals = r->inout_rivals
        match n->kind {
            case ExprKind::BinaryOperatorExpr {
                var *b = cast<BinaryOperatorExpr>(n)
                b->resolved_op = d
                b->op_via_free = via_free
                b->op_instance = iv
                var dargs = self.dyn()->frozen_dep_args(r)
                if dargs.size() > 0 {
                    b->op_dep_args = dargs
                }
            } case ExprKind::UnaryOperatorExpr {
                var *u = cast<UnaryOperatorExpr>(n)
                u->resolved_op = d
                u->op_via_free = via_free
                u->op_instance = iv
            } case ExprKind::AssignOperatorExpr {
                var *a = cast<AssignOperatorExpr>(n)
                a->resolved_op = d
                a->op_via_free = via_free
                a->op_instance = iv
            } default {
                kairo::std::ice_fail(
                    "OperatorTyping: _record on a node that carries no resolved_op",
                )
            }
        }
    }

    /// Resolve `op <k0 k1>` with `recv` as the receiver operand and `args`
    /// as the rest. `found` reports whether ANY candidate existed, so the
    /// caller falls back (a derived operator, builtin equality) only when the
    /// type declared nothing. On Selected: records the winner on `n` and
    /// returns the call's result type; on failure the node is poisoned or
    /// marked unknown and null comes back.
    ///
    /// `viable_only`: a candidate set none of which takes these operands
    /// counts as not found, silently: C++20's rule for the operators it
    /// rewrites (`!=` from `==`, `<` from `<=>`), where a viable rewritten
    /// candidate wins over a non-viable direct one.
    ///
    /// `check_only`: the operator stays deferred (an extension's or a free
    /// one on a dependent record, spelled per instance), so nothing is
    /// recorded on `n`; the winner is resolved only for its bounds
    /// (check_forwarded_bounds). Null always; `found` as for viable_only,
    /// and `n` poisoned when a bound is not granted.
    fn resolve_user_op(self,
                       n:            *Expr,
                       k0:           TokenKind,
                       k1:           TokenKind,
                       recv:         *Expr,
                       recv_ty:      *Type?,
                       other:        *Type?,
                       const args:   [*Expr],
                       want_postfix: i32,
                       const label:  string,
                       found:        *bool,
                       viable_only:  bool = false,
                       copy_recv:    bool = false,
                       check_only:   bool = false) -> *Type? {
        *found = false
        if recv_ty == &null {
            return &null
        }

        var name           = DeclName::op_name(k0, k1)
        var cands: [*Decl]
        var frees: [*Decl]
        self._gather(name, recv_ty, other, want_postfix, &cands, &frees)

        // Nothing declares the operator for the left operand's type: the
        // result of one of its `@implicit op as` conversions may
        // (ConversionHop), and the operator is then that type's, applied
        // to the converted operand.
        // A fixed array declares no operator: its slice view's applies,
        // to the view built over it (Compiler/Spec/MemberLookup.md#fixed-arrays).
        var view: *Type? = null
        if cands.size() == 0 && frees.size() == 0 && !copy_recv {
            view = self._operand_array_view(n, k0, recv)
            if view != &null && !self.dyn()->ml.lookup(view, name, &cands) {
                view = &null
            }
        }

        var hop: ConversionHop = ConversionHop()
        if cands.size() == 0 && frees.size() == 0 && !copy_recv {
            hop = self._operand_hop(n, k0, recv, name)
            if hop.conv != &null {
                cands = hop.members.copy()
            }
        }

        if cands.size() == 0 && frees.size() == 0 {
            return &null
        }

        *found = true

        var margs: [ArgInfo]
        for var i: usize = 0; i < args.size(); ++i {
            margs.push(self.dyn()->arg_info((args)[i]))
        }

        // A free operator takes the receiver operand as its first argument.
        var fargs: [ArgInfo]
        fargs.push(self.dyn()->arg_info(recv))
        for var i: usize = 0; i < margs.size(); ++i {
            fargs.push(margs[i].copy())
        }

        // `copy_recv`: the operator runs on a COPY of the receiver (a
        // derived `a + b` is `copy a, += b`), a fresh mutable value whatever
        // `a`'s own cv: a `const a: string` still adds.
        var *rcv? = self._receiver_of(recv)
        if copy_recv && rcv != &null {
            rcv = canon_unqual(rcv)
        }

        if view != &null || hop.conv != &null {
            rcv = if (view != &null) => (view) else => hop.target
        }

        // A nullable operand proven non-null here is passed as its value
        // where only that fits, as a call's argument is (CallTyping::
        // narrow_args): `x in v` after `if x?`. Done before either check
        // below asks whether a candidate takes the operands. Equality, `===`
        // and `??` take the nullable as it is (`a == 5` is false on a null
        // `a`), so an unproven operand there is no read.
        var takes_nullable = self._is_equality(k0)
            || k0 == TokenKind::OpEqualEqualEqual
            || k0 == TokenKind::OpQuestionQuestion
        if !takes_nullable
            && !self.dyn()->narrow_args(
                &cands,
                &margs,
                true,
                rcv,
                unsafe &frees,
                &fargs,
            ) {
            self.dyn()->poison_only(n)
            return &null
        }

        // The operator of a conversion's result (or of an array's view) is
        // used when it takes these operands, and is otherwise as absent as
        // it was: the caller's fallbacks and its "no operator" error stay
        // the type's.
        if view != &null || hop.conv != &null {
            if !self.dyn()->ovl.any_viable(
                &cands,
                &margs,
                true,
                &frees,
                &fargs,
                rcv,
            ) {
                *found = false
                return &null
            }
        }

        // A non-const C++ operator on a const dependent object is refused,
        // not absent: reported at the definition as on a concrete object.
        // `!=` and the relationals stay silent: a rewritten `==` / `<=>`
        // that takes the object wins over them, and is resolved next.
        if (viable_only || check_only)
            && !self.dyn()->ovl.any_viable(
                &cands,
                &margs,
                true,
                &frees,
                &fargs,
                rcv,
            )
            && !(!self._is_inequality(k0)
                && !self._is_relational(k0)
                && self.dyn()->ovl.refuses_const_dependent(&cands, &frees, rcv)) {
            *found = false
            return &null
        }

        var r: OvlResult = self.dyn()->ovl.resolve_mixed(
            &cands,
            &margs,
            true,
            &frees,
            &fargs,
            n->range,
            label.copy(),
            rcv,
        )

        if r.outcome == OvlOutcome::Dependent {
            self.dyn()->mark_unknown(n)
            return &null
        }

        if r.outcome != OvlOutcome::Selected {
            self.dyn()->poison_only(n)
            return &null
        }

        // The operator's bounds (a bounded extension's, `extend <T impl Eq>
        // Box<T>`, or the member's own clause) are the caller's to grant,
        // as for a call, or `a == b` in `fn <T>` would pass here and fail
        // per instance.
        if !self.dyn()->check_forwarded_bounds(n, r.decl, &r) {
            self.dyn()->poison_only(n)
            return &null
        }

        if check_only {
            return &null
        }

        self.dyn()->finish_call_args(
            unwrap!(r.decl),
            if (r.via_free) => (&fargs) else => &margs,
            &r,
        )

        var rt: *Type? = self.dyn()->call_result_type(unwrap!(r.decl), &r)
        self._record(unsafe (n as *Expr), &r, r.via_free)
        if view != &null {
            // The view of the operand, for ImplicitConvLowering to write.
            self.dyn()->sc->array_view_operands[recv as usize as u64] = unwrap!(view)
            self.dyn()->sc->conversion_hops += 1
        }

        if hop.conv != &null {
            // The conversion of the operand, for ImplicitConvLowering to
            // write: C++ converts no operand to find a member operator.
            var key                  = recv as usize as u64
            var conv: *FunctionDecl? = hop.conv
            self.dyn()->sc->implicit_convs[key]        = unwrap!(conv)
            self.dyn()->sc->implicit_conv_targets[key] = unwrap!(hop.target)
            self.dyn()->sc->hop_operands.insert(key)
            self.dyn()->flow.implied_call(conv, recv, n->range)
            self.dyn()->sc->conversion_hops += 1
        }

        return rt
    }

    /// `t` reaches a slice's binary operators: a fixed array through its
    /// view, a slice itself, a vector through its `@implicit op as`.
    priv fn _slice_operand(self, t: *Type?) -> bool {
        return self.dyn()->tu.viewable_array(t) != &null
            || self.dyn()->tu.is_slice(t)
            || self.dyn()->tu.is_vector_like(t)
    }

    /// The slice view of `recv`, `[T;]` (`[const T;]` for a const array),
    /// when `recv` is a fixed array and the receiver operand of the infix
    /// operator `n`: its left operand, or the right one of `in`. Null for
    /// any other operand or form.
    priv fn _operand_array_view(self, n: *Expr, k0: TokenKind, recv: *Expr?) -> *Type? {
        var b: *BinaryOperatorExpr? = dyn_cast<BinaryOperatorExpr>(n)
        if b == &null || recv == &null {
            return &null
        }

        var *which = if (k0 == TokenKind::KwIn) => (b->rhs) else => b->lhs
        if which != recv {
            return &null
        }

        var *rv? = self._receiver_of(recv)
        if self.dyn()->tu.viewable_array(rv) == &null {
            return &null
        }

        return self.dyn()->tu.array_view(rv)
    }

    /// The conversion of `recv`, the left operand of the infix operator
    /// `n`, whose result declares `name`; empty when there is none, when
    /// two apply, or when `n` is another form. Infix only, and never
    /// `in`: a unary or compound-assignment operator would act on the
    /// conversion's temporary, and `in` reads its right operand.
    priv fn _operand_hop(self,
                         n:    *Expr,
                         k0:   TokenKind,
                         recv: *Expr,
                         name: DeclName) -> ConversionHop {
        var none = ConversionHop()
        if !isa<BinaryOperatorExpr>(n) || k0 == TokenKind::KwIn {
            return none
        }

        if cast<BinaryOperatorExpr>(n)->lhs != recv {
            return none
        }

        var *rv? = self._receiver_of(recv)
        if rv == &null || !isa_and_present<RecordType>(canon_unqual(rv)) {
            return none
        }

        // The type's own operator wins in its derived forms too: with an
        // `op <=>` of its own, `a < b` is that one's, and likewise `!=`
        // from `op ==` and `+` from `op +=`.
        var from = TokenKind::TkUnknown
        if self._is_relational(k0) {
            from = TokenKind::OpLessEqualGreater
        } else if self._is_inequality(k0) {
            from = TokenKind::OpEqualEqual
        } else {
            from = OperatorFacts::compound_of(k0)
        }

        if from != TokenKind::TkUnknown {
            var own: [*Decl]
            if self.dyn()->ml.lookup(
                canon_unqual(rv),
                DeclName::op_name(from, TokenKind::TkUnknown),
                &own,
            ) {
                return none
            }
        }

        var hop = ConversionHop::find(
            self.dyn()->sc,
            &self.dyn()->ml,
            canon_unqual(rv),
            canon_has_const(rv),
            name,
        )

        if hop.conv == &null || hop.ambiguous() {
            return none
        }

        return hop
    }

    /// An ArgInfo for an operand X already typed: never re-shaped as an
    /// untyped literal. `2.0 ^^ 3` with an expected f32 typed the base f32,
    /// and ranking its SHAPE would deduce the lang item's B as f64.
    /// Right operand `e` of binary `k` names a callable: typed as the member
    /// the operator candidates' function pointer parameters pick
    /// (ExprTyper::callable_for_targets), or null, left to propagate's
    /// SC094E. A member operator takes it as its first parameter after
    /// `self`, a free one as its second.
    priv fn _callable_operand(self, k: TokenKind, lt: *Type, e: *Expr?) -> *Type? {
        if e == &null || !self.dyn()->names_callable(e) {
            return &null
        }

        var cands: [*Decl]
        var frees: [*Decl]
        self._gather(
            DeclName::op_name(k, TokenKind::TkUnknown),
            self.dyn()->tu.as_value(lt),
            &null,
            -1,
            &cands,
            &frees,
        )

        var targets: [*Type]
        for var i: usize = 0; i < cands.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>(cands[i])
            if f != &null {
                var t: *Type? = self.dyn()->param_target(unwrap!(f), 0, true)
                if t != &null {
                    targets.push(unwrap!(t))
                }
            }
        }

        for var i: usize = 0; i < frees.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>(frees[i])
            if f != &null {
                var t: *Type? = self.dyn()->param_target(unwrap!(f), 1, false)
                if t != &null {
                    targets.push(unwrap!(t))
                }
            }
        }

        return self.dyn()->callable_for_targets(e, &targets)
    }

    priv fn _typed_arg(self, e: *Expr, t: *Type) -> ArgInfo {
        var a = self.dyn()->arg_info(e)
        a.lit       = LitKind::None
        a.ty        = t
        a.dependent = false
        return a
    }

    /// # binary

    /// `t`, unless `e` is a cast. A cast types its operand against its own
    /// target and never reads the expected type, so withholding it changes
    /// nothing but the redundant-cast lint: an operand is not a slot that
    /// already takes the source, and there the cast is what picks the width
    /// the operator runs at (`(b as u16) << 8`). See _lint_widening.
    fn cast_operand_expected(self, e: *Expr, t: *Type?) -> *Type? {
        if isa_and_present<TypeCastExpr>(self.dyn()->tu.strip_parens(e)) {
            return &null
        }

        return t
    }

    /// A left-leaning chain of one-line arithmetic or bitwise operators
    /// (`1 + 1 + 1 + ...`) recurses once per term through the left operand,
    /// and a few thousand terms overflow the stack. Such an operator
    /// types its left operand first and hands it `expected` unchanged, so the
    /// chain is typed bottom-up here instead, in the order the recursion would
    /// have: each node's own typing then finds its left operand done.
    priv fn _prewarm_left_spine(self, n: *BinaryOperatorExpr, expected: *Type?) {
        var spine: [*Expr]
        var *cur           = n->lhs
        while !is_null_addr(cur) && isa<BinaryOperatorExpr>(cur) && !self.dyn()->is_memoized(cur) {
            var ck = cast<BinaryOperatorExpr>(cur)->op_token.kind
            if !(self._is_arith(ck) || self._is_bitwise(ck)) {
                break
            }

            spine.push(cur)
            cur = cast<BinaryOperatorExpr>(cur)->lhs
        }

        // The innermost node's own left operand is no chain: its typing is
        // the ordinary (shallow) recursion.
        var i = spine.size()
        while i > 0 {
            i -= 1
            self.dyn()->type_of(spine[i], expected)
        }
    }

    fn type_binary(self, n: *BinaryOperatorExpr, expected: *Type?) -> *Type? {
        var k = n->op_token.kind

        if self._is_arith(k) || self._is_bitwise(k) {
            self._prewarm_left_spine(n, expected)
        }

        // `^^` types its operands independently, like a shift: the base takes
        // the expected type, the exponent is its own integer.
        if k == TokenKind::OpCaretCaret {
            return self._type_pow(n, expected)
        }

        // `typeof T == U`, `T == U` (Compiler/Spec/Eval.md "Type-based branching"):
        // two types compared, a compile-time bool. Asked before the operands
        // are typed as values: each would be "a type, not a value" (SC094E)
        // and `typeof` the TypeInfo value that does not exist yet (U001E).
        if self.dyn()->tu.compares_types(n) {
            var lo: *Expr? = typeof_side(n->lhs)
            var ro: *Expr? = typeof_side(n->rhs)
            var lt: *Type? = self.dyn()->denoted_type(lo)
            var rt: *Type? = self.dyn()->denoted_type(ro)
            // Before propagate: a bare primitive operand is left "unknown"
            // on purpose (N does not bind it), which is not this node's.
            if lt != &null && rt != &null {
                n->type_cmp_lhs   = if (lt->canonical != &null) => (lt->canonical) else => lt
                n->type_cmp_rhs   = if (rt->canonical != &null) => (rt->canonical) else => rt
                n->value_category = Expr::ValueCategory::RValue
                return self.dyn()->tu.builtin(BuiltinKind::Bool)
            }

            if self.dyn()->propagate(n, lo) || self.dyn()->propagate(n, ro) {
                return &null
            }
        }

        // `x == null` and the other three spellings are the null test
        // (Compiler/Spec/Nullables.md#comparison-with-null). Asked before the operands are typed: a `null`
        // typed against a non-nullable would report "cannot infer the type
        // of null" and hide the real mistake.
        if self._is_equality(k) {
            var nl: *NullLiteralExpr? = null_literal_of(n->lhs)
            var nr: *NullLiteralExpr? = null_literal_of(n->rhs)
            if nl != &null != (nr != &null) {
                var done = false
                var *t? = self._type_null_compare(
                    n,
                    unwrap!(if (nl != &null) => (nl) else => nr),
                    if (nl != &null) => (n->rhs) else => n->lhs,
                    &done,
                )

                if done {
                    return t
                }
            }
        }

        // `x === null` asks for both sides present, so it is never true: a
        // null test misspelled (Compiler/Spec/Nullables.md#identity). Before the operands are
        // typed, as for `== null`: the literal has nothing to take a type from.
        if k == TokenKind::OpEqualEqualEqual {
            var nl: *NullLiteralExpr? = null_literal_of(n->lhs)
            var nr: *NullLiteralExpr? = null_literal_of(n->rhs)
            if nl != &null || nr != &null {
                return self._identity_null(n, nl != &null)
            }
        }

        // `&&` / `||`: the right side runs only on one of the left side's
        // outcomes, so it is typed under that outcome's nullness facts
        // (Compiler/Spec/Nullables.md#definitions-and-conditions). Both sides are typed here, in order; the
        // operand typing below is then a memo hit.
        if self._is_logical(k) {
            self._type_logical_operands(n)
        }

        // `p == &null` on a safe `p` reads the literal as a `*T` it never
        // stores into: not the "`&null` in a `*T`" error (LiteralTyping).
        if self._is_equality(k) || self._is_relational(k) {
            var cl: *NullLiteralExpr? = null_literal_of(n->lhs)
            if cl == &null {
                cl = null_literal_of(n->rhs)
            }

            if cl != &null && cl->is_ref {
                self.dyn()->null_compared = (cl as *Expr?)
            }
        }

        // An operand with no type of its own (an untyped literal, a list
        // literal, `.V`: ExprTyper::is_context_typed) takes the other's,
        // WHICHEVER side it is on: the other operand is typed first and its
        // type is the expected one, so `.North == d` is `d == .North` and
        // `[1, 2] == a` is `a == [1, 2]`. Typing order only: the operands
        // stay where they are and are evaluated left to right as written.
        // Two number literals both take the wider of their defaults (`1 + 2`
        // is i32, `1 + 3000000000` i64); other context-typed pairs keep theirs.
        var l_lit        = self.dyn()->is_context_typed(n->lhs)
        var r_lit        = self.dyn()->is_context_typed(n->rhs)
        var lt:   *Type? = null
        var rt:   *Type? = null
        // Where the operands unify, so either one's type is the other's to
        // take. `<=>` is a comparison like the four relationals.
        var numeric_ctx = self._is_arith(k)
            || self._is_bitwise(k)
            || self._is_equality(k)
            || self._is_relational(k)
            || k == TokenKind::OpLessEqualGreater
        var pass_down: *Type? = if (self._is_arith(k) || self._is_bitwise(k)) => (expected)
                                else => &null
        // A shift's result IS its left operand's type, so the left operand
        // takes the expected type (`var m: u8 = 1 << 3` is a u8 shift, as `^^`'s
        // base is); the count stays its own integer.
        var lhs_down: *Type? = if (self._is_shift(k)) => (expected) else => pass_down
        var pair: *Type? = null
        if l_lit && r_lit && numeric_ctx && pass_down == &null && !self._is_shift(k) {
            pair = self._literal_pair_type(n->lhs, n->rhs)
        }

        // The literal side takes the other side's VALUE type: a C++ element
        // read (`v[0] - 1` with `v[0]: u32&`) is a u32, and handed the
        // reference the literal stayed i32 and the pair did not unify.
        if l_lit && !r_lit {
            var next_rt: *Type? = self._type_right(
                n,
                self.cast_operand_expected(n->rhs, pass_down),
            )

            rt = next_rt

            var next_lt: *Type? = self.dyn()->type_of(
                n->lhs,
                self._context_left_down(
                    k,
                    numeric_ctx,
                    self._ref_value(rt),
                    lhs_down,
                ),
            )

            lt = next_lt
        } else if l_lit
            && r_lit
            && numeric_ctx
            && pass_down == &null
            && !self._is_shift(k)
            && self._literal_rhs_first(n->lhs, n->rhs) {
            var next_rt: *Type? = self.dyn()->type_of(n->rhs, &null)
            rt = next_rt

            var next_lt: *Type? = self.dyn()->type_of(
                n->lhs,
                self._ref_value(rt),
            )

            lt = next_lt
        } else if pair != &null {
            // Two untyped number literals give each other no type; both take
            // the one their defaults join to, in either order: `1.0 + 1e400`
            // and `1e400 + 1.0` are both f80.
            var next_lt: *Type? = self.dyn()->type_of(n->lhs, pair)
            lt = next_lt

            var next_rt: *Type? = self.dyn()->type_of(n->rhs, pair)
            rt = next_rt
        } else if r_lit && !l_lit {
            var next_lt: *Type? = self.dyn()->type_of(
                n->lhs,
                self.cast_operand_expected(n->lhs, lhs_down),
            )

            lt = next_lt

            var next_rt: *Type? = self._type_right(
                n,
                if (numeric_ctx) => (self._ref_value(lt))
                else => self._coalesce_down(k, lt, pass_down),
            )

            rt = next_rt
        } else {
            var next_lt: *Type? = self.dyn()->type_of(
                n->lhs,
                self.cast_operand_expected(n->lhs, lhs_down),
            )

            lt = next_lt

            var next_rt: *Type? = self._type_right(
                n,
                self.cast_operand_expected(
                    n->rhs,
                    if (numeric_ctx && pass_down == &null) => (lt)
                    else => self._coalesce_down(k, lt, pass_down),
                ),
            )

            rt = next_rt
        }

        // `cout << endl`: a C++ function template or overload set is the
        // member the operator's function pointer parameter picks.
        if rt == &null && lt != &null {
            rt = self._callable_operand(k, unwrap!(lt), n->rhs)
        }

        // `1 + P`: a type is no operand; both sides are reported.
        var tl = self.dyn()->reject_type_value(n->lhs)
        var tr = self.dyn()->reject_type_value(n->rhs)
        if tl || tr {
            self.dyn()->poison_only(n)
            return &null
        }

        // `ready || x`, `n + count`: an operand that is a function whose
        // result the operator takes (ExprTyper::uncalled_fn).
        var fl = self._uncalled_operand(k, n->lhs, rt)
        var fr = self._uncalled_operand(k, n->rhs, lt)
        if fl || fr {
            self.dyn()->poison_only(n)
            return &null
        }

        // `x == self.dyn()->other()` in a duck body, `x` a proven `T?` place:
        // the other side's type is the instance's, but `x` is still read as
        // its value, as when the other side is no nullable. Left as the
        // nullable it reached the backend as one, which no pointer of a base
        // or of another class compares with. On a non-null `x` the value
        // and the nullable compare alike, so the read is right whatever the
        // instance's side turns out to be.
        if self._is_equality(k) && (lt == &null) != (rt == &null) {
            if lt != &null && !n->rhs->is_poisoned() {
                lt = self.dyn()->value_if_proven(n->lhs, lt)
            } else if rt != &null && !n->lhs->is_poisoned() {
                rt = self.dyn()->value_if_proven(n->rhs, rt)
            }
        }

        // `self.line_of(a) == self.line_of(b)` with `a` from a duck call:
        // the calls stay the instance's (propagate would mark this unknown
        // too), but a sole member callee declares its result, and a
        // comparison of two builtins is bool whatever the instance is, or
        // the usual SC033E when the two builtins do not unify, as in a body
        // with no type parameter, unless a side is an untyped literal, which
        // takes the other's type. Anything short of that defers with no
        // error: the instance decides.
        if (self._is_equality(k) || self._is_relational(k))
            && (lt == &null || rt == &null)
            && !n->lhs->is_poisoned()
            && !n->rhs->is_poisoned() {
            var dl: *Type? = self._compare_operand_type(n->lhs, lt)
            var dr: *Type? = self._compare_operand_type(n->rhs, rt)
            if dl != &null && dr != &null {
                var cmp: *Type? = self._builtin_compare(
                    n,
                    k,
                    unwrap!(dl),
                    unwrap!(dr),
                    !self.dyn()->is_untyped_literal(n->lhs)
                        && !self.dyn()->is_untyped_literal(n->rhs),
                )

                if cmp != &null {
                    return cmp
                }
            }
        }

        if self._refuse_dotted_operand(n, k, lt, rt) {
            return &null
        }

        if self.dyn()->propagate(n, n->lhs) || self.dyn()->propagate(n, n->rhs) {
            return &null
        }

        if lt == &null || rt == &null {
            return &null
        }

        // Every builtin result below is a prvalue; the user-operator path
        // reads the receiver's cv off the operand node itself.
        lt = self.dyn()->tu.as_value(lt)
        rt = self.dyn()->tu.as_value(rt)
        if self._is_equality(k) {
            self._zst_address_compare(n, lt)
        }

        // An operator the nullable itself declares (`extend Foo? { fn op +
        // (self, o: Foo?) }`) takes the operand as it is: no value is
        // read, so neither narrowing nor the nullness error below applies,
        // as `x.m()` on an `extend T?` method reads none (MemberLookup.md).
        if self._reads_operands(k) && self.dyn()->tu.nullable_inner(lt) != &null {
            var claimed = false
            var *own?   = self._nullable_own_op(n, k, lt, rt, &claimed)

            if claimed {
                return own
            }
        }

        // A nullable operand of an operator that computes with it is a read
        // of its value (Compiler/Spec/Nullables.md#narrowed-reads): narrowed when its place is proven
        // non-null here, else the nullness error, never "no operator for
        // 'i32?'". `==` / `!=` compare nullables as they are (`a == 5` is
        // false on a null `a`), so they only take a proven value, when the
        // other side is no nullable; `??` and `===` take the nullable. `in`
        // reads the container on its right; its left is an argument of that
        // container's `op in`
        if self._reads_operands(k) {
            if self.dyn()->tu.nullable_inner(lt) != &null {
                var nl = self.dyn()->read_value(n->lhs)
                if nl == &null {
                    self.dyn()->poison_only(n)
                    return &null
                }

                lt = self.dyn()->tu.as_value(nl)
            }

            if self.dyn()->tu.nullable_inner(rt) != &null {
                var nr = self.dyn()->read_value(n->rhs)
                if nr == &null {
                    self.dyn()->poison_only(n)
                    return &null
                }

                rt = self.dyn()->tu.as_value(nr)
            }
        } else if k == TokenKind::KwIn && self.dyn()->tu.nullable_inner(rt) != &null {
            var nr = self.dyn()->require_value(n->rhs)
            if nr == &null {
                self.dyn()->poison_only(n)
                return &null
            }

            rt = self.dyn()->tu.as_value(nr)
        } else if self._is_equality(k)
            && self.dyn()->tu.nullable_inner(lt) != &null != (self.dyn()->tu.nullable_inner(
                rt,
            ) != &null) {
            var *side = if (self.dyn()->tu.nullable_inner(lt) != &null) => (n->lhs) else => n->rhs
            if self.dyn()->flow.read_value(side, false) == NULL_READ_NARROWED {
                lt = self.dyn()->tu.as_value(n->lhs->type_)
                rt = self.dyn()->tu.as_value(n->rhs->type_)
            }
        }

        // Lane vectors and masks: their operators are the lanes',
        // decided on the operand types alone; no user operator applies.
        var lane = LaneOps(self.dyn()->sc, &self.dyn()->tu).binary(
            n,
            n->op_token,
            n->lhs,
            n->rhs,
            lt,
            rt,
        )

        if lane.claimed {
            if lane.result == &null {
                self.dyn()->poison_only(n)
                return &null
            }

            if lane.scalar_count != &null {
                self._shift_count(n, n->rhs, unwrap!(lane.scalar_count))
                if n->is_poisoned() {
                    return &null
                }
            }

            return lane.result
        }

        // A DEPENDENT operand has no operator table yet: which `op +` applies
        // to `T` is decided by the instantiation, not here. Rejecting it at
        // definition time would make every generic that adds ill-formed, so
        // the answer is deferred (M2) rather than diagnosed. A left operand
        // that is a BOUNDED parameter is the exception: its bounds say which
        // operators it has, and the user-operator path below binds one.
        // `??`, `===` and `in` are never the left operand's user operator
        // (`in` is the RIGHT operand's), so its bounds do not settle them.
        // `t ?? d` in a generic body, `t: T?`: the arms of its expansion
        // are `T` and `d`'s type, so when those are one type (or `d` is that
        // `T?`) the answer needs no instantiation, and CoalesceLowering can
        // expand the template like any other body. Anything else defers.
        if k == TokenKind::OpQuestionQuestion
            && (self._is_dependent(lt) || self._is_dependent(rt)) {
            var di: *Type? = self.dyn()->tu.nullable_inner(lt)
            if di != &null && canon_unqual(di) == canon_unqual(rt) {
                return canon_unqual(rt)
            }

            if di != &null && canon_unqual(lt) == canon_unqual(rt) {
                return canon_unqual(rt)
            }
        }

        // `a === b` in a generic body with a `T?` operand: bool whatever T
        // is, and the expansion's `==` on the values is the template's own
        // (C++ resolves it per instance, as for any `a == b` on a T). The
        // pointee rule is read off the types as written: `(*T)?` compares
        // pointees, a `T?` whose T, once known, is a pointer compares
        // addresses (Compiler/Spec/Nullables.md#identity NOTE).
        // A value of a bounds-checked parameter is the exception (Compiler/Spec/Generics.md
        // D0): its `==` is whatever its bounds grant, so `===` takes the
        // ordinary path and asks them, and a T is never a pointer there.
        if k == TokenKind::OpEqualEqualEqual && (self._is_dependent(lt) || self._is_dependent(rt)) {
            var li: *Type? = self.dyn()->tu.strip_nullable(lt)
            var ri: *Type? = self.dyn()->tu.strip_nullable(rt)
            if self.dyn()->tu.identity_derefs(lt, rt)
                && self.dyn()->tu.pointee(li) != &null
                && self.dyn()->tu.pointee(ri) != &null {
                li = self.dyn()->tu.pointee(li)
                ri = self.dyn()->tu.pointee(ri)
            }

            if self.dyn()->tu.op_checked_head(unwrap!(li)) != &null
                || self.dyn()->tu.op_checked_head(unwrap!(ri)) != &null {
                return self._type_identity(n, lt, rt)
            }

            // Two operands that are never nullable whatever T is (a pointer,
            // a bounds-checked T): SC034E, as on any non-nullable pair.
            if self.dyn()->tu.nullable_inner(lt) == &null
                && self.dyn()->tu.nullable_inner(rt) == &null
                && (self.dyn()->tu.pointee(lt) != &null
                    || self.dyn()->tu.op_checked_head(lt) != &null)
                && (self.dyn()->tu.pointee(rt) != &null
                    || self.dyn()->tu.op_checked_head(rt) != &null) {
                return self._type_identity(n, lt, rt)
            }
        }

        if k == TokenKind::OpEqualEqualEqual
            && (self._is_dependent(lt) || self._is_dependent(rt))
            && (self.dyn()->tu.nullable_inner(lt) != &null
                || self.dyn()->tu.nullable_inner(rt) != &null) {
            if self.dyn()->tu.identity_derefs(lt, rt)
                && (self.dyn()->tu.pointee(self.dyn()->tu.strip_nullable(lt)) == &null
                    || self.dyn()->tu.pointee(self.dyn()->tu.strip_nullable(rt)) == &null) {
                self._identity_not_pointers(n, lt, rt)
                return &null
            }

            return self.dyn()->tu.builtin(BuiltinKind::Bool)
        }

        // Pointer arithmetic and ordering (pointers.mdx, Pointer Arithmetic)
        // are builtin, and ahead of the dependent deferral: `p + n` on an
        // `unsafe *T` is a pointer whatever T is, and C++ scales the offset
        // by sizeof T itself, so a generic body needs no instantiation to
        // type it. Any other shape falls through untouched.
        if self.dyn()->tu.pointee(lt) != &null && (self._is_arith(k) || self._is_relational(k)) {
            var claimed = false
            var *pt?    = self._type_pointer_op(n, k, lt, rt, &claimed)

            if claimed {
                return pt
            }
        }

        var own_op  = self._is_own_op(k)
        var bounded = own_op && self._bounded(lt)
        // clang has no `in` and no `??` so an instance cannot answer them.
        // `x in xs` is xs's own (a T has what its bounds declare, a
        // `Bag<T>` what Bag does), and a left side that is never null is
        // the whole `??`
        var settled = k == TokenKind::KwIn && self._never_null(rt)
            || k == TokenKind::OpQuestionQuestion && self._never_null(lt)
        // `[T; 4]` declares no operator: its slice view's apply, found below
        // as on a concrete array (_operand_array_view). Deferred, the backend
        // compares two arrays' addresses for `==` and has no `in` at all.
        // `[T;]`'s come from extensions of Slice and `[T]`'s through its
        // `@implicit op as` (_operand_hop): found below as on a concrete
        // operand, so the other operand's const view is Sema's. Deferred,
        // the backend has no conversion between two Slice instances.
        var view_recv = (own_op && self._slice_operand(lt))
            || (k == TokenKind::KwIn && self.dyn()->tu.viewable_array(rt) != &null)
        // Two values of one tuple type compare through Eq's `op ==`, met
        // element-wise; ConformanceChecking checks the elements and gives the
        // call its row, or each instance of a generic body its own. Deferred,
        // the backend has no `==` on a tuple.
        var ps: [*Type]
        var tuple_eq = self._is_equality(k) && lt == rt && self.dyn()->tu.tuple_params(lt, &ps)
        if (self._is_dependent(lt) || self._is_dependent(rt))
            && !bounded
            && !settled
            && !view_recv
            && !tuple_eq {
            // Two values of one generic ADT instance whose enum declares no
            // `==`: the tag compare below needs nothing from the arguments
            // (EnumLayoutQuery reads a dependent layout's variant through
            // `__kairo_which()`), so it is the same answer in a generic body.
            if self._is_equality(k)
                && lt == rt
                && self._adt_of(lt) != &null
                && !self._declares_eq(lt) {
                n->tag_eq = true
                return self.dyn()->tu.builtin(BuiltinKind::Bool)
            }

            // `*T? == *const T?`: no common type to convert to until the
            // instance, so both nulls are tested and only two values are
            // compared, per instance. bool whatever T is.
            if self._nullable_pair(k, lt, rt) {
                n->nullable_eq = true
                return self.dyn()->tu.builtin(BuiltinKind::Bool)
            }

            if own_op && self._refuse_checked(n, k, lt, rt) {
                return &null
            }

            // An extension's or a free operator on a dependent record stays
            // deferred, but its bounds are this body's to grant.
            if own_op
                && self._is_dependent(lt)
                && self.dyn()->tu.record_decl(lt) != &null
                && !self._record_declares_op(k, lt, rt)
                && !self._deferred_op_bounds_ok(n, k, lt, rt) {
                return &null
            }

            // A dependent record's own operator (`self - other` in `class
            // <T> Q`): a viable one is found as on any record, so the result
            // has its declared type and a local deduced from it has one. Left
            // unbound, `var d = self - other` had no type to declare. Only
            // an operator the record declares itself: an extension's or a
            // free one is spelled through a helper C++ resolves per
            // instance, which a binding here would bypass.
            if own_op
                && self._is_dependent(lt)
                && self.dyn()->tu.record_decl(lt) != &null
                && self._record_declares_op(k, lt, rt) {
                var dep_found         = false
                var dep_args: [*Expr]
                dep_args.push(n->rhs)
                var *dep_t? = self.resolve_user_op(
                    n,
                    k,
                    TokenKind::TkUnknown,
                    n->lhs,
                    lt,
                    rt,
                    dep_args,
                    -1,
                    self._label(n->op_token),
                    &dep_found,
                    true,
                )

                if dep_found {
                    return dep_t
                }
            }

            self.dyn()->mark_unknown(n)
            return &null
        }

        // `??`
        if k == TokenKind::OpQuestionQuestion {
            var inner: *Type? = self.dyn()->tu.nullable_inner(lt)
            if inner == &null {
                // a null test on a T is an error, not a warning: which
                // argument it was meant for is not knowable (generics.mdx)
                if self.dyn()->tu.op_checked_head(lt) != &null {
                    self._not_nullable_test(n, n->lhs, n->op_token, lt)
                    return &null
                }

                self.dyn()->warn(
                    n,
                    DiagID::SC065W,
                    f"left operand of '??' has non-nullable type '{self.dyn()->tu.str(lt)}'; the right operand is never used",
                )

                return lt
            }

            // Both sides are one underlying type (Compiler/Spec/Nullables.md#coalesce):
            // an untyped float literal on the right takes the left's type or
            // has no common type with it, as `var a: i32 = 1.5` is no i32.
            // (An integer literal is typed against the left already, SC075E.)
            var la = ArgInfo()
            if !inner->is_dependent()
                && self.dyn()->literal_shape(n->rhs, &la)
                && la.lit == LitKind::Float
                && !self.dyn()->ovl.literal_takes(&la, inner, true) {
                self.dyn()->fail(
                    n,
                    DiagID::SC033E,
                    f"'??' operands '{self.dyn()->tu.str(lt)}' and '{self.dyn()->tu.str(rt)}' have no common type: the literal does not fit '{self.dyn()->tu.str(inner)}'",
                )

                return &null
            }

            // The result is the join of the arms of `if x? => x else y`
            // (Compiler/Spec/Nullables.md#coalesce): `T` when `y` is one, `T?` when `y` is (a
            // `T` arm joins a `T?` one as `T?`). Asked as written first, so
            // `(i32?)? ?? i32?` is `i32?`, the then-arm's own type; only
            // then with `y`'s nullable peeled and put back (`i32? ?? i64?`).
            var direct = self.dyn()->conv.join(inner, rt)
            if direct != &null {
                return direct
            }

            var j = self.dyn()->conv.join(
                inner,
                self.dyn()->tu.strip_nullable(rt),
            )

            if j == &null {
                self.dyn()->fail(
                    n,
                    DiagID::SC033E,
                    f"'??' operands '{self.dyn()->tu.str(lt)}' and '{self.dyn()->tu.str(rt)}' have no common type",
                )

                return &null
            }

            // T? ?? U?  stays nullable; T? ?? U collapses.
            return if (self.dyn()->tu.nullable_inner(
                       rt,
                   ) != &null) => (self.dyn()->sc->types->nullable(j))
                   else => j
        }

        if k == TokenKind::OpEqualEqualEqual {
            return self._type_identity(n, lt, rt)
        }

        if k == TokenKind::KwIn {
            return self._type_contains(n, lt, rt)
        }

        // user operator on a record / extended type.
        var lb = self.dyn()->tu.kind_of(lt) != BuiltinKind::COUNT
        var rb = self.dyn()->tu.kind_of(rt) != BuiltinKind::COUNT

        if self._is_bitwise(k) {
            var *pl? = self._unscoped_cxx_int(lt)
            var *pr? = self._unscoped_cxx_int(rt)
            if pl != &null || pr != &null {
                if pl != &null {
                    lt = pl
                    lb = true
                }

                if pr != &null {
                    rt = pr
                    rb = true
                }
            }
        }

        // `&&` `||` read bools. Asked before the user operators: a
        // comparison whose declared operator gives a record is this error,
        // with that operator noted, not a missing `op &&`.
        if self._is_logical(k) {
            var bad: *Expr? = null
            if !self.dyn()->tu.is_bool(lt) {
                bad = n->lhs
            }

            if !self.dyn()->tu.is_bool(rt)
                && (bad == &null || self.dyn()->non_bool_comparison(bad) == &null) {
                bad = n->rhs
            }

            if bad != &null && ((lb && rb) || self.dyn()->non_bool_comparison(bad) != &null) {
                self.dyn()->fail_needing_bool(
                    n,
                    DiagID::SC067E,
                    "logical operators require 'bool' operands; use a comparison or an explicit cast",
                    bad,
                )

                return &null
            }
        }

        if !(lb && rb) {
            var found         = false
            var args: [*Expr]
            args.push(n->rhs)
            // C++ operands get C++20's rewrite rule: a `!=` / `<` that cannot
            // take them yields to a derived one. Kairo's own rule derives only
            // when the type declares no `!=` at all.
            var cxx_rewrite = (self._is_inequality(k) || self._is_relational(k))
                && (self._is_imported_record(lt) || self._is_imported_record(rt))
            // A C++ enum operand: a non-viable ADL operator yields to the
            // built-in comparison below, as C++'s built-in candidates do.
            var cxx_enum = self._is_imported_enum(lt) || self._is_imported_enum(rt)
            var *ut? = self.resolve_user_op(
                n,
                k,
                TokenKind::TkUnknown,
                n->lhs,
                lt,
                rt,
                args,
                -1,
                self._label(n->op_token),
                &found,
                cxx_rewrite || cxx_enum,
            )

            if found {
                return ut
            }

            // Derived comparisons (OperatorFacts::derived_source): `!=` from
            // `op ==`, a relational from `op <=>`, and `==` / `!=` from
            // `op <=>` when no `op ==` answered: `(a <=> b) == 0`. Kairo's
            // rule, not C++20's: C++ never derives equality from a user
            // `<=>`, so an imported record keeps exactly what C++ declares.
            var cxx_rec = self._is_imported_record(lt) || self._is_imported_record(rt)
            for var d: usize = 0; OperatorFacts::derived_source(k, d, cxx_rec) != TokenKind::TkUnknown; ++d {
                var src = OperatorFacts::derived_source(k, d, cxx_rec)
                var eq_from_cmp = src == TokenKind::OpLessEqualGreater && self._is_equality(k)
                ut = self.resolve_user_op(
                    n,
                    src,
                    TokenKind::TkUnknown,
                    n->lhs,
                    lt,
                    rt,
                    args,
                    -1,
                    if (src == TokenKind::OpEqualEqual) => ("op ==") else => "op <=>",
                    &found,
                    cxx_enum && !eq_from_cmp,
                )

                if found {
                    if ut == &null
                        || !self._derives(
                            n,
                            src,
                            unwrap!(ut),
                            lt,
                            rt,
                        ) {
                        return &null
                    }

                    n->op_rewrite = if (src == TokenKind::OpEqualEqual) => (OpRewrite::Not)
                                    else => OpRewrite::Cmp
                    return self.dyn()->tu.builtin(BuiltinKind::Bool)
                }
            }

            // Derived: `a + b` from `op +=`: copy a, `+=` b, yield the copy.
            // The node's type is the LHS's, not the call's (void).
            var ck = OperatorFacts::compound_of(k)
            if ck != TokenKind::TkUnknown && !decl_is_imported(self.dyn()->tu.record_decl(lt)) {
                ut = self.resolve_user_op(
                    n,
                    ck,
                    TokenKind::TkUnknown,
                    n->lhs,
                    lt,
                    rt,
                    args,
                    -1,
                    self._label(n->op_token),
                    &found,
                    false,
                    true,
                )

                if found {
                    // Bound or not is resolved_op, set only on Selected: the
                    // node's dependence flags are its OPERANDS' too
                    // (propagate), so a `T` left operand whose bound declares
                    // `op +=` would read as deferred and leave the node
                    // untyped for _derived_sum.
                    if n->is_poisoned() || n->resolved_op == &null {
                        return &null
                    }

                    return canon_unqual(lt)
                }
            }

            // Nothing in the bounds: an error on a bounds-checked parameter
            // (D0: the bounds are all it has), else deferred as any
            // dependent operand is.
            if bounded {
                if self._refuse_checked(n, k, lt, rt) {
                    return &null
                }

                self.dyn()->mark_unknown(n)
                return &null
            }

            // No user operator. Equality is builtin on pointers, nullables and
            // plain enums; a record compares only through its own `op ==`, and
            // an ADT enum that declares none by its tags.
            if self._is_equality(k) {
                if tuple_eq {
                    var *eq? = self.dyn()->tu.eq_requirement()
                    if eq != &null {
                        if !self._tuple_elems_eq(n, lt, ps) {
                            return &null
                        }

                        n->resolved_op = eq
                        n->op_via_free = false
                        n->op_instance = &null
                        if self._is_inequality(k) {
                            n->op_rewrite = OpRewrite::Not
                        }

                        return self.dyn()->tu.builtin(BuiltinKind::Bool)
                    }
                }

                if self._is_plain_record(lt) || self._is_plain_record(rt) {
                    var *rec = if (self._is_plain_record(lt)) => (lt) else => rt
                    self.dyn()->fail(
                        n,
                        DiagID::SC066E,
                        f"no 'op ==' on '{self.dyn()->tu.str(rec)}'; a record compares only through its own operator",
                    )

                    return &null
                }

                if self._lane_eq_refused(
                    n,
                    lt,
                    rt,
                    self.dyn()->tu.strip_nullable(lt),
                    self.dyn()->tu.strip_nullable(rt),
                ) {
                    return &null
                }

                // Two values of one ADT: equal when their variants are. No
                // operator is bound; OperatorLowering compares the tags. lt and
                // rt are canonical and unqualified here, so one instance of a
                // generic enum is one pointer and two instances are two. A
                // nullable operand is no ADT to _adt_of and keeps the builtin
                // equality below.
                if lt == rt && self._adt_of(lt) != &null {
                    n->tag_eq = true
                    return self.dyn()->tu.builtin(BuiltinKind::Bool)
                }

                // through _builtin_compare: two different nullables (`*D?`,
                // `*B?`) land here, not on the builtin path, and need its
                // cmp_type or the backend sees no equality for the pair
                var *eq? = self._builtin_compare(n, k, lt, rt, false)
                if eq != &null {
                    return eq
                }
            }

            self.dyn()->fail(n, DiagID::SC066E, self._no_operator(n, lt, rt))
            return &null
        }

        // builtins (a non-bool `&&` / `||` operand failed above)
        if self._is_logical(k) {
            return self.dyn()->tu.builtin(BuiltinKind::Bool)
        }

        if self._is_shift(k) {
            // `byte << n` and `byte >> n` are `byte`: shifted as its eight
            // bits, like a `u8`.
            var is_byte = self.dyn()->tu.is_builtin(lt, BuiltinKind::Byte)
            if !(self.dyn()->tu.is_integer(lt) || is_byte) || !self.dyn()->tu.is_integer(rt) {
                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    "shift operands must be integers",
                )

                return &null
            }

            n->no_wrap = self._shift_count(n, n->rhs, lt)
            if n->is_poisoned() {
                return &null
            }

            return lt
        }

        if self._is_bitwise(k) {
            if self.dyn()->tu.is_bool(lt) && self.dyn()->tu.is_bool(rt) {
                return lt
            }

            if self.dyn()->tu.is_builtin(lt, BuiltinKind::Byte)
                && self.dyn()->tu.is_builtin(rt, BuiltinKind::Byte) {
                return lt
            }

            if self.dyn()->tu.is_integer(lt) && self.dyn()->tu.is_integer(rt) {
                var *u? = self.unify_operands(lt, rt)
                if u == &null {
                    self._unify_error(n, lt, rt)
                    return &null
                }

                return u
            }

            self.dyn()->fail(
                n,
                DiagID::SC067E,
                f"bitwise operators require two integers, two bytes, or two bools, not '{self.dyn()->tu.str(lt)}' and '{self.dyn()->tu.str(rt)}'",
            )

            return &null
        }

        if self._is_arith(k) {
            if !self.dyn()->tu.is_numeric(lt) || !self.dyn()->tu.is_numeric(rt) {
                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    f"arithmetic requires numeric operands, not '{self.dyn()->tu.str(lt)}' and '{self.dyn()->tu.str(rt)}'",
                )

                return &null
            }

            if self._refuse_float_operand(
                n,
                n->op_token,
                k,
                n->lhs,
                lt,
                n->rhs,
                rt,
            ) {
                return &null
            }

            var *u? = self.unify_operands(lt, rt)
            if u == &null {
                self._unify_error(n, lt, rt)
                return &null
            }

            return u
        }

        if self._is_equality(k) || self._is_relational(k) {
            return self._builtin_compare(n, k, lt, rt, true)
        }

        if k == TokenKind::OpLessEqualGreater {
            var *u? = self.unify_operands(lt, rt)
            if u == &null {
                self._unify_error(n, lt, rt)
                return &null
            }

            var a: [*Type]
            var ord: *Type? = self.dyn()->tu.lang_record(
                WellKnownType::Ordering,
                &a,
            )

            if ord == &null {
                self.dyn()->missing_lang_item(
                    n,
                    to_string(WellKnownType::Ordering),
                )

                return &null
            }

            return ord
        }

        self.dyn()->fail(
            n,
            DiagID::SC066E,
            f"operator '{self.dyn()->sc->ctx->get_spelling(n->op_token)}' is not defined on primitives",
        )

        return &null
    }

    /// `lt op rt` for a comparison on two builtins: bool, or null when
    /// the operands have no builtin comparison. `report` says whether that
    /// is the error here; without it the use stays unknown (a pair read off
    /// a dependent call's declared result, which the instance decides).
    priv fn _builtin_compare(self,
                             n:      *BinaryOperatorExpr,
                             k:      TokenKind,
                             lt:     *Type,
                             rt:     *Type,
                             report: bool) -> *Type? {
        if self._is_relational(k) && !self._builtin_ordered(lt) {
            if report {
                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    f"ordering comparison is not defined on '{self.dyn()->tu.str(lt)}'",
                )
            }

            return &null
        }

        var *u? = self.unify_operands(lt, rt)
        if u == &null {
            if report {
                self._unify_error(n, lt, rt)
            }

            return &null
        }

        // `*D? == *B?`: the operand that is not `u` is converted to it at
        // emission.
        if self._nullable_pair(k, lt, rt) {
            n->cmp_type = u
        }

        return self.dyn()->tu.builtin(BuiltinKind::Bool)
    }

    /// A builtin `<` orders `t`: a number or a character.
    priv fn _builtin_ordered(self, t: *Type) -> bool {
        return self.dyn()->tu.is_numeric(t)
            || self.dyn()->tu.is_builtin(t, BuiltinKind::Char)
            || is_c_character(self.dyn()->tu.kind_of(t))
    }

    /// `a < b` over two `t`s has an operator to call: the builtin one, the
    /// type's own `op <`, or one derived from its `op <=>` (derived_source).
    /// Looked up only, nothing reported: a range over a Step type tests its
    /// bounds' order first when it has one (StmtTyping::_step_loop).
    fn has_less(self, t: *Type) -> bool {
        if self.dyn()->tu.kind_of(t) != BuiltinKind::COUNT {
            return self._builtin_ordered(t)
        }

        var k = TokenKind::OpLess
        for var d: usize = 0; k != TokenKind::TkUnknown; ++d {
            var cands: [*Decl]
            var frees: [*Decl]
            self._gather(
                DeclName::op_name(k, TokenKind::TkUnknown),
                t,
                t,
                -1,
                &cands,
                &frees,
            )

            if cands.size() + frees.size() > 0 {
                return true
            }

            k = OperatorFacts::derived_source(TokenKind::OpLess, d, false)
        }

        return false
    }

    /// The builtin type a comparison operand has for certain, or null:
    /// `t` (its own type) when that is a builtin, else, for an operand Sema
    /// left unknown, a call whose callee is bound to one Kairo member
    /// function declaring a builtin result. Only a member: a free call with
    /// a dependent argument is spelled as written and the instance's
    /// argument-dependent lookup may pick another function.
    priv fn _compare_operand_type(self, e: *Expr, t: *Type?) -> *Type? {
        var r: *Type? = t
        if r == &null {
            var bare: *Expr?     = self.dyn()->tu.strip_parens(e)
            var c:    *CallExpr? = dyn_cast_if_present<CallExpr>(bare)
            var callee: *FunctionDecl? = dyn_cast_if_present<FunctionDecl>(
                callee_decl(c),
            )

            if callee == &null || decl_is_imported(callee) {
                return &null
            }

            var dc: *DeclContext? = unwrap!(callee)->semantic_dc
            if dc == &null || !unwrap!(dc)->is_type_scope() {
                return &null
            }

            r = self.dyn()->fn_return_type(callee)
        }

        if r == &null || self._is_dependent(r) {
            return &null
        }

        var v: *Type? = self.dyn()->tu.as_value(r)
        if self.dyn()->tu.kind_of(v) == BuiltinKind::COUNT {
            return &null
        }

        return v
    }

    /// What a context-typed LEFT operand is typed against, the right one
    /// `rt` already typed. Where operands unify (arithmetic, bitwise,
    /// comparison) it is `rt`, as a context-typed right operand gets the
    /// left's. `===` reads through the nullable (_identity_down). A shift's
    /// result is its left operand's type, so the expected type `d` decides
    /// it when there is one (`var m: u16 = 1 << s`); without one, an integer
    /// count does (`1 << 4u8` is a u8 shift), never a
    /// default i32 the count says nothing about. `??` and `in`: `d`.
    priv fn _context_left_down(self,
                               k:           TokenKind,
                               numeric_ctx: bool,
                               rt:          *Type?,
                               d:           *Type?) -> *Type? {
        if numeric_ctx {
            return rt
        }

        if k == TokenKind::OpEqualEqualEqual {
            return self._identity_down(rt, d)
        }

        if self._is_shift(k)
            && d == &null
            && rt != &null
            && self.dyn()->tu.is_integer(self.dyn()->tu.as_value(rt)) {
            return canon_unqual(self.dyn()->tu.as_value(rt))
        }

        // `null in v`: a nullable element is what the null is one of.
        if k == TokenKind::KwIn && rt != &null {
            var *e? = self._contained_type(unwrap!(rt))
            if e != &null && !self._is_dependent(e) && self.dyn()->tu.nullable_inner(e) != &null {
                return e
            }
        }

        return d
    }

    /// What `x` is in `x in xs` for a builtin container `xs`: its element
    /// (vector, slice, array, set) or its key (map). Null for any other.
    priv fn _contained_type(self, xs: *Type) -> *Type? {
        var *v? = self.dyn()->tu.as_value(xs)
        var *e? = self.dyn()->tu.container_elem(v)
        if e != &null {
            return e
        }

        var kt: *Type? = null
        var vt: *Type? = null
        return if (self.dyn()->tu.map_key_value(v, &kt, &vt)) => (kt) else => &null
    }

    /// What the right side of `x ?? y` is typed against: `x`'s `T`, the arm
    /// it joins (Compiler/Spec/Nullables.md#coalesce), so `f32? ?? 0.5` is `f32` and `u8? ?? 7`
    /// is `u8`, as `if x? => x else 7` would be. `d` for every other
    /// operator.
    priv fn _coalesce_down(self, k: TokenKind, lt: *Type?, d: *Type?) -> *Type? {
        if k == TokenKind::OpEqualEqualEqual {
            return self._identity_down(lt, d)
        }

        if k != TokenKind::OpQuestionQuestion || lt == &null {
            return d
        }

        var inner: *Type? = self.dyn()->tu.nullable_inner(
            self.dyn()->tu.as_value(lt),
        )

        if inner == &null || inner->is_dependent() {
            return d
        }

        return inner
    }

    /// What a literal on one side of `===` is typed against: the value the
    /// other side holds (`u8? === 7` compares two `u8`), the pointee when
    /// that is a nullable pointer (Compiler/Spec/Nullables.md#identity). `d` when `other` is
    /// not nullable.
    priv fn _identity_down(self, other: *Type?, d: *Type?) -> *Type? {
        if other == &null {
            return d
        }

        var inner: *Type? = self.dyn()->tu.nullable_inner(
            self.dyn()->tu.as_value(other),
        )

        if inner == &null || inner->is_dependent() {
            return d
        }

        var p: *Type? = self.dyn()->tu.pointee(inner)
        if p != &null { // a literal is no pointer: the operands do not unify either way.
            return d
        }

        return canon_unqual(inner)
    }

    /// `a OP b` with `lt` (a's type) a nullable whose own extension
    /// declares `op OP`. `claimed` is false when it declares none:
    /// the operands are then read as values, as before. Selected only
    /// where T has no such operator itself (a member, an extension member,
    /// a free operator, or a builtin one): which of the two a nullable
    /// operand would call is not decided, so that use is an error rather
    /// than either reading. TypeResolve refuses the operators this path
    /// does not type (_reject_nullable_operators).
    priv fn _nullable_own_op(self,
                             n:       *BinaryOperatorExpr,
                             k:       TokenKind,
                             lt:      *Type,
                             rt:      *Type,
                             claimed: *bool) -> *Type? {
        *claimed = false
        var *vc? = canon_unqual(lt)
        if vc == &null || (!isa<NullableType>(vc)) || vc->is_dependent() {
            return &null
        }

        var name           = DeclName::op_name(k)
        var found: [*Decl]
        self.dyn()->ml.lookup(vc, name, &found)
        var own: [*Decl]
        for var i: usize = 0; i < found.size(); ++i {
            if self._of_nullable_extension(found[i]) {
                own.push(found[i])
            }
        }

        if own.size() == 0 {
            return &null
        }

        *claimed = true
        var *inner          = cast<NullableType>(vc)->inner
        var theirs: [*Decl]
        var tfrees: [*Decl]
        var builtin = !is_null_addr(inner) && self.dyn()->tu.kind_of(inner) != BuiltinKind::COUNT
        // T "has" the operator when it declares it or one type_binary
        // derives it from: `<` from `op <=>`, `+` from `op +=`.
        var ks: [TokenKind]
        ks.push(k)
        if self._is_relational(k) {
            ks.push(TokenKind::OpLessEqualGreater)
        }

        if OperatorFacts::compound_of(k) != TokenKind::TkUnknown {
            ks.push(OperatorFacts::compound_of(k))
        }

        for var j: usize = 0; !is_null_addr(inner) && j < ks.size(); ++j {
            self._gather(
                DeclName::op_name(ks[j]),
                inner,
                self.dyn()->tu.strip_nullable(rt),
                -1,
                &theirs,
                &tfrees,
            )
        }

        if builtin || theirs.size() > 0 || tfrees.size() > 0 {
            var sym = self._label(n->op_token)
            var ts  = self.dyn()->tu.str(vc)
            var b = self.dyn()->sc->diag->report(
                DiagID::SC384E,
                n->range.start,
                f"'{sym}' on '{ts}' is ambiguous: '{ts}' declares it, and '{self.dyn()->tu.str(inner)}' has one too; which one a nullable operand calls is not decided yet",
            )

            b.first(n->range)
            b.note(own[0]->range.start, f"declared on '{ts}' here")->child_first(
                own[0]->range,
            )

            b.emit()
            self.dyn()->poison_only(n)
            return &null
        }

        var args: [ArgInfo]
        args.push(self.dyn()->arg_info(n->rhs))
        var *rcv? = self._receiver_of(n->lhs)
        var r: OvlResult = self.dyn()->ovl.resolve(
            &own,
            &args,
            true,
            n->range,
            self._label(n->op_token),
            rcv,
        )

        if r.outcome == OvlOutcome::Dependent {
            self.dyn()->mark_unknown(n)
            return &null
        }

        if r.outcome != OvlOutcome::Selected {
            self.dyn()->poison_only(n)
            return &null
        }

        if !self.dyn()->check_forwarded_bounds(n, r.decl, &r) {
            self.dyn()->poison_only(n)
            return &null
        }

        self.dyn()->finish_call_args(unwrap!(r.decl), &args, &r)
        var rt_out: *Type? = self.dyn()->call_result_type(unwrap!(r.decl), &r)
        self._record(n, &r, false)

        return rt_out
    }

    /// `d` is a member of an `extend T?` block (ChainBinding::
    /// binds_nullable_member's test, on a decl).
    priv fn _of_nullable_extension(self, d: *Decl?) -> bool {
        if d == &null
            || d->semantic_dc == &null
            || unwrap!(d->semantic_dc)->dc_kind != DeclContextKind::Extension {
            return false
        }

        var *x? = dyn_cast_if_present<ExtensionDecl>(unwrap!(d->semantic_dc)->owner_decl())
        return x != &null
            && x->target != &null
            && unwrap!(x->target)->canonical != &null
            && isa_and_present<NullableType>(canon_unqual(unwrap!(x->target)->canonical))
    }

    /// The operators whose operands are read as values: everything but
    /// equality, `??`, `===` and `in` (and `^^`, typed on its own path).
    priv fn _reads_operands(self, k: TokenKind) -> bool {
        if self._is_equality(k) {
            return false
        }

        if k == TokenKind::OpQuestionQuestion
            || k == TokenKind::OpEqualEqualEqual
            || k == TokenKind::KwIn {
            return false
        }

        return self._is_arith(k)
            || self._is_bitwise(k)
            || self._is_shift(k)
            || self._is_logical(k)
            || self._is_relational(k)
            || k == TokenKind::OpLessEqualGreater
    }

    /// Both sides of `&&` / `||`, in order, the right one under the left's
    /// true set (`&&`) or false set (`||`); then the node's own sets for
    /// NullnessFlow::cond_of, and the state after it, their join. The
    /// right side of `t && y || z` is typed in a §4.1 trap, which decides
    /// whether its access errors get the parenthesizing fix-it.
    priv fn _type_logical_operands(self, n: *BinaryOperatorExpr) {
        var k      = n->op_token.kind
        var is_and = k == TokenKind::OpAmpAmp || k == TokenKind::KwAnd
        self.dyn()->type_of(n->lhs, &null)
        var cl = self.dyn()->flow.cond_of(n->lhs)
        self.dyn()->flow.env = if (is_and) => (null_env_copy(cl.t)) else => null_env_copy(cl.f)
        var trap = !is_and && self.dyn()->flow.trap_begin(n)
        self.dyn()->type_of(n->rhs, &null)
        if trap {
            self.dyn()->flow.trap_end()
        }

        var cr = self.dyn()->flow.cond_of(n->rhs)
        var r  = NullCond{}
        if is_and {
            r.t = null_env_copy(cr.t)
            r.f = self.dyn()->flow.join(&cl.f, &cr.f)
        } else {
            r.t = self.dyn()->flow.join(&cl.t, &cr.t)
            r.f = null_env_copy(cr.f)
        }

        self.dyn()->flow.env = self.dyn()->flow.join(&r.t, &r.f)
        self.dyn()->flow.store_cond(n, r)
    }

    /// Types the right side of `n`, expected to be a `down`. That of a `??`
    /// runs only where the left one is null: the state after it is the join
    /// with the one that skips it, where the left side holds a value.
    priv fn _type_right(self, n: *BinaryOperatorExpr, down: *Type?) -> *Type? {
        if n->op_token.kind != TokenKind::OpQuestionQuestion {
            return self.dyn()->type_of(n->rhs, down)
        }

        var skips = null_env_copy(self.dyn()->flow.env)
        self.dyn()->flow.put_state(
            &skips,
            n->lhs,
            Nullness::NonNull,
            n->lhs->range,
        )

        var t: *Type? = self.dyn()->type_of(n->rhs, down)
        if t != &null && self.dyn()->tu.is_never(t) { // only the path that skips it goes on.
            self.dyn()->flow.diverge()
        }

        self.dyn()->flow.env = self.dyn()->flow.join(
            &skips,
            &self.dyn()->flow.env,
        )

        return t
    }

    /// The ADT enum a value of `t` is: the pattern, for an instance of a
    /// generic one, as MatchLowering reaches it, or null. `t` itself, not
    /// under a nullable: `Pt?` is no ADT here.
    /// Anything named `op ==` or `op <=>` applies to `t`: the user
    /// operators an ADT's `==` would bind before its tag compare.
    priv fn _declares_eq(self, t: *Type) -> bool {
        var c: [*Decl]
        var f: [*Decl]
        self._gather(
            DeclName::op_name(TokenKind::OpEqualEqual, TokenKind::TkUnknown),
            t,
            t,
            -1,
            &c,
            &f,
        )

        self._gather(
            DeclName::op_name(
                TokenKind::OpLessEqualGreater,
                TokenKind::TkUnknown,
            ),
            t,
            t,
            -1,
            &c,
            &f,
        )

        return c.size() > 0 || f.size() > 0
    }

    priv fn _adt_of(self, t: *Type) -> *EnumDecl? {
        var d = self.dyn()->tu.record_decl(t)
        if d == &null {
            return &null
        }

        var en: *EnumDecl? = dyn_cast_if_present<EnumDecl>(decl_pattern(d))
        if en == &null || !unwrap!(en)->is_adt {
            return &null
        }

        return en
    }

    /// `a` and `b` are one pointer type up to the pointee's cv: the
    /// same kind (safe or raw) and the same pointee. What C++ takes for
    /// `<` and `-` on pointers (the composite pointer type), so `*const T`
    /// orders against `*T`; a safe pointer never meets a raw one silently.
    priv fn _same_pointer(self, a: *Type, b: *Type) -> bool {
        var pa: *Type? = self.dyn()->tu.pointee(a)
        var pb: *Type? = self.dyn()->tu.pointee(b)
        if pa == &null || pb == &null {
            return false
        }

        if self.dyn()->tu.is_unsafe_ptr(a) != self.dyn()->tu.is_unsafe_ptr(b) {
            return false
        }

        return canon_unqual(pa) == canon_unqual(pb)
    }

    /// SC405W: `&a == &b` or `!=`, `a` and `b` two variables of a
    /// zero-sized type. They may share an address, so the answer is
    /// unspecified (ZeroSizedTypes: addresses). Two fields of one record
    /// have fixed offsets and an array's elements one address: neither is
    /// two names, and neither is reported.
    priv fn _zst_address_compare(self, n: *BinaryOperatorExpr, lt: *Type) {
        var *pe? = self.dyn()->tu.pointee(lt)
        if pe == &null || self.dyn()->sc->in_library() {
            return
        }

        var *a? = self.dyn()->tu.addr_of_var(n->lhs)
        var *b? = self.dyn()->tu.addr_of_var(n->rhs)
        if a == &null || b == &null || a == b || !self.dyn()->tu.is_zero_sized(pe) {
            return
        }

        var an  = self.dyn()->tu.decl_name(a)
        var bn  = self.dyn()->tu.decl_name(b)
        var opk = if (n->op_token.kind == TokenKind::OpEqualEqual) => ("==") else => "!="
        var w = self.dyn()->sc->diag->report(
            DiagID::SC405W,
            n->range.start,
            f"'&{an} {opk} &{bn}' may or may not be true and is unspecified: '{an}' and '{bn}' are zero-sized, so they may share an address",
        )

        w.first(n->range)
        w.emit()
    }

    /// The builtin operators on a pointer left operand `lt`:
    ///   `p + n`, `p - n`  any integer n, the pointer moved n * sizeof T:
    ///                     C++'s own pointer arithmetic, so `unsafe *u8 +
    ///                     usize` is byte arithmetic. Both pointer kinds
    ///                     (Tether bounds-checks the safe one's offset).
    ///   `p - q`           isize, the distance in Ts; raw pointers only. A
    ///                     safe pointer's provenance is one allocation and
    ///                     Tether checks an offset, never a difference, so
    ///                     pointers.mdx sends `p1 - p2` to `unsafe *T`.
    ///   `<` `<=` `>` `>=` bool, two pointers of one type, either kind.
    /// `claimed` false leaves the pair to the paths after (a dependent or
    /// record right operand). EmitIR spells all of them as C++'s operator:
    /// no pointer type has a wrap form (EmitIR::_wraps).
    priv fn _type_pointer_op(self,
                             n:       *BinaryOperatorExpr,
                             k:       TokenKind,
                             lt:      *Type,
                             rt:      *Type,
                             claimed: *bool) -> *Type? {
        var plus_minus = k == TokenKind::OpPlus || k == TokenKind::OpMinus
        var r_ptr      = self.dyn()->tu.pointee(rt) != &null
        if plus_minus && self.dyn()->tu.is_integer(rt) {
            *claimed = true
            if self.dyn()->tu.is_void(self.dyn()->tu.pointee(lt)) {
                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    f"pointer arithmetic moves in units of the pointee, and '{self.dyn()->tu.str(lt)}' points to void; cast it to a typed pointer first",
                )

                return &null
            }

            return canon_unqual(lt)
        }

        if k == TokenKind::OpMinus && r_ptr {
            *claimed = true
            if !self.dyn()->tu.is_unsafe_ptr(lt) || !self.dyn()->tu.is_unsafe_ptr(rt) {
                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    f"the difference of two pointers is defined on raw pointers only, not '{self.dyn()->tu.str(lt)}' and '{self.dyn()->tu.str(rt)}'; a safe pointer takes an integer offset, so convert both with 'as unsafe *T' for a distance",
                )

                return &null
            }

            if self.dyn()->tu.is_void(self.dyn()->tu.pointee(lt)) {
                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    f"a pointer difference counts pointees, and '{self.dyn()->tu.str(lt)}' points to void; cast both to a typed pointer first",
                )

                return &null
            }

            // ZeroSizedTypes: the byte distance divided by a stride of 0.
            if self.dyn()->tu.is_zero_sized(self.dyn()->tu.pointee(lt)) {
                self.dyn()->fail(
                    n,
                    DiagID::SC404E,
                    self.dyn()->tu.zst_diff_message(lt),
                )

                return &null
            }

            if !self._same_pointer(lt, rt) {
                self._unify_error(n, lt, rt)
                return &null
            }

            return self.dyn()->tu.builtin(BuiltinKind::ISize)
        }

        if self._is_relational(k) && r_ptr {
            *claimed = true
            if !self._same_pointer(lt, rt) {
                self._unify_error(n, lt, rt)
                return &null
            }

            return self.dyn()->tu.builtin(BuiltinKind::Bool)
        }

        return &null
    }

    /// Every `op k` found for `lt` and `rt` is a member the record
    /// declares itself: none is free and none is an extension's.
    priv fn _record_declares_op(self, k: TokenKind, lt: *Type, rt: *Type) -> bool {
        var cands: [*Decl]
        var frees: [*Decl]
        self._gather(
            DeclName::op_name(k, TokenKind::TkUnknown),
            lt,
            rt,
            -1,
            &cands,
            &frees,
        )

        if cands.size() == 0 || frees.size() > 0 {
            return false
        }

        for var i: usize = 0; i < cands.size(); ++i {
            if decl_extension_of(cands[i]) != &null {
                return false
            }
        }

        return true
    }

    /// The bounds of `n`'s operator on dependent record `lt` when it stays
    /// deferred (an extension's `op ==` in `extend <T impl Eq> Box<T>`, or
    /// a free one): `a == b` with `a: Box<U>` needs U's bounds to grant
    /// them, as `a.op ==(b)` does. The operator itself, else the first
    /// derived source that answers (`!=` from `op ==`). False when a bound
    /// is not granted, reported at `n`.
    priv fn _deferred_op_bounds_ok(self,
                                   n:  *BinaryOperatorExpr,
                                   k:  TokenKind,
                                   lt: *Type,
                                   rt: *Type) -> bool {
        var *e = unsafe (n as *Expr)
        if self._deferred_source_found(
            n,
            k,
            self._label(n->op_token),
            lt,
            rt,
            e,
        ) {
            return !e->is_poisoned()
        }

        for var d: usize = 0; OperatorFacts::derived_source(k, d, false) != TokenKind::TkUnknown; ++d {
            var src = OperatorFacts::derived_source(k, d, false)
            if self._deferred_source_found(
                n,
                src,
                if (src == TokenKind::OpEqualEqual) => ("op ==") else => "op <=>",
                lt,
                rt,
                e,
            ) {
                return !e->is_poisoned()
            }
        }

        return true
    }

    /// One operator of _deferred_op_bounds_ok, resolved check-only: true
    /// when a candidate answered (its bounds then checked, `e` poisoned
    /// when one is not granted).
    priv fn _deferred_source_found(self,
                                   n:           *BinaryOperatorExpr,
                                   k:           TokenKind,
                                   const label: string,
                                   lt:          *Type,
                                   rt:          *Type,
                                   e:           *Expr) -> bool {
        var found         = false
        var args: [*Expr]
        args.push(n->rhs)
        self.resolve_user_op(
            e,
            k,
            TokenKind::TkUnknown,
            n->lhs,
            lt,
            rt,
            args,
            -1,
            label,
            &found,
            false,
            false,
            true,
        )

        return found
    }

    /// `1 + DEV_MASK!`: the C macro on the right has a C type of its own, as
    /// `1u32` would, so it is typed first and the plain literal on the left
    /// takes it (C's usual arithmetic conversions give the same unsigned
    /// int). Typed left first, 0xFFFFFFFF would not fit the left's i32.
    priv fn _literal_rhs_first(self, lhs: *Expr, rhs: *Expr) -> bool {
        return self.dyn()->is_c_macro_literal(rhs) && !self.dyn()->is_c_macro_literal(lhs)
    }

    /// The type two untyped number literal operands both take
    /// (OverloadResolution::literal_join), or null when either is no such
    /// literal or the two have none.
    priv fn _literal_pair_type(self, lhs: *Expr, rhs: *Expr) -> *Type? {
        var l = ArgInfo()
        var r = ArgInfo()
        if !self.dyn()->literal_shape(lhs, &l) || !self.dyn()->literal_shape(rhs, &r) {
            return &null
        }

        var pk = self.dyn()->ovl.literal_join(
            self.dyn()->ovl.literal_default_kind(&l),
            &r,
        )

        return if (pk == BuiltinKind::COUNT) => (&null) else => self.dyn()->tu.builtin(pk)
    }

    /// `t`, or its referee when it is a C++ reference.
    priv fn _ref_value(self, t: *Type?) -> *Type? {
        var *c? = canon_unqual(t)
        if c != &null && (isa<CXXLValueRefType>(c) || isa<CXXRValueRefType>(c)) {
            return self.dyn()->tu.as_value(c)
        }

        return t
    }

    priv fn _unify_error(self, n: *Expr, lt: *Type?, rt: *Type?) {
        // Two concrete types that do not unify fail in every instance: in a
        // generic `eval if typeof T == U` branch (typed once, diagnostics
        // dropped) the error still has to surface, or the poisoned node
        // reaches codegen unexplained.
        var lifted: u32 = 0
        var lift = lt != &null
            && rt != &null
            && !lt->is_dependent()
            && !rt->is_dependent()
            && !lt->is_instantiation_dependent()
            && !rt->is_instantiation_dependent()
        if lift {
            lifted = self.dyn()->sc->diag->lift_suppress()
        }

        // unify_operands fails both when neither side converts and when
        // both do (`char` and `u32`): the second is an ambiguity, and
        // "neither converts" would send the reader looking for a missing
        // conversion.
        var why = "neither converts implicitly to the other"
        if lt != &null && rt != &null {
            var unsafe *lv = self.dyn()->tu.as_value(lt)
            var unsafe *rv = self.dyn()->tu.as_value(rt)
            if self.dyn()->conv.implicit_builtin(lv, rv) != ImplicitRank::None
                && self.dyn()->conv.implicit_builtin(rv, lv) != ImplicitRank::None {
                why = "each converts implicitly to the other, so the mix is ambiguous"
            }
        }

        self.dyn()->sc->diag->report(
            DiagID::SC033E,
            n->range.start,
            f"operands '{self.dyn()->tu.str(lt)}' and '{self.dyn()->tu.str(rt)}' do not unify; {why}",
        ).first(n->range)->note(
            n->range.start,
            "cast one side explicitly with 'as' to choose the result type",
        )->emit()
        if lift {
            self.dyn()->sc->diag->restore_suppress(lifted)
        }

        n->poison()
    }

    /// `a === b`: both present and equal (Compiler/Spec/Nullables.md#identity), the `==` being
    /// the one the VALUES have. Needs a nullable operand. A nullable pointer
    /// compares what it points to (TypeUtil::identity_derefs), so then both
    /// sides must be pointers and their pointees are compared.
    ///
    /// The `==` is resolved HERE, on the unwrapped types, and recorded on
    /// this node (resolved_op / op_rewrite / tag_eq): CoalesceLowering
    /// builds the `a == b` of the expansion after typing, and OperatorLowering
    /// can only lower a `==` whose operator typing chose. Nothing after
    /// typing can bind a user `op ==`.
    priv fn _type_identity(self, n: *BinaryOperatorExpr, lt: *Type, rt: *Type) -> *Type? {
        var ln: *Type? = self.dyn()->tu.nullable_inner(lt)
        var rn: *Type? = self.dyn()->tu.nullable_inner(rt)
        if ln == &null && rn == &null {
            self.dyn()->sc->diag->report(
                DiagID::SC034E,
                n->range.start,
                f"'===' needs a nullable operand; '{self.dyn()->tu.str(lt)}' and '{self.dyn()->tu.str(rt)}' are not nullable",
            ).first(n->range)->note(
                n->range.start,
                "'===' is 'both present and equal'; on values that cannot be null it is '=='",
            )->emit()
            n->poison()
            return &null
        }

        var li: *Type? = self.dyn()->tu.strip_nullable(lt)
        var ri: *Type? = self.dyn()->tu.strip_nullable(rt)
        if self.dyn()->tu.identity_derefs(lt, rt) {
            var lp: *Type? = self.dyn()->tu.pointee(li)
            var rp: *Type? = self.dyn()->tu.pointee(ri)
            if lp == &null || rp == &null {
                self._identity_not_pointers(n, lt, rt)
                return &null
            }

            if (self.dyn()->tu.is_unsafe_ptr(unwrap!(li)) || self.dyn()->tu.is_unsafe_ptr(unwrap!(ri)))
                && !self.dyn()->in_unsafe() {
                self.dyn()->sc->diag->report(
                    DiagID::SC263E,
                    n->range.start,
                    f"'===' on '{self.dyn()->tu.str(lt)}' and '{self.dyn()->tu.str(rt)}' dereferences a raw pointer, which requires an unsafe context",
                ).first(n->range)->note(
                    n->range.start,
                    "write it inside 'unsafe { ... }', or compare the addresses with '=='",
                )->emit()
                n->poison()
                return &null
            }

            li = lp
            ri = rp
        }

        if self._lane_eq_refused(n, lt, rt, li, ri) {
            return &null
        }

        if self._identity_eq(n, canon_unqual(li), canon_unqual(ri)) {
            return self.dyn()->tu.builtin(BuiltinKind::Bool)
        }

        return &null
    }

    /// SC033E for `===` through a nullable pointer whose other side is no
    /// pointer: the pointees are what it compares (Compiler/Spec/Nullables.md#identity).
    priv fn _identity_not_pointers(self, n: *BinaryOperatorExpr, lt: *Type, rt: *Type) {
        self.dyn()->fail(
            n,
            DiagID::SC033E,
            f"'===' operands '{self.dyn()->tu.str(lt)}' and '{self.dyn()->tu.str(rt)}' do not unify: on a nullable pointer '===' compares what it points to, so the other side must be a pointer too",
        )
    }

    /// `x === null` / `null === x`: an error, since `===` is true only when
    /// both sides hold a value. The fix-it writes the null test it meant,
    /// `!x?`, when `x` is a name or a field path (anything else would need
    /// parentheses the fix-it cannot judge).
    priv fn _identity_null(self, n: *BinaryOperatorExpr, null_left: bool) -> *Type? {
        var *other = if (null_left) => (n->rhs) else => n->lhs
        if null_literal_of(other) == &null {
            self.dyn()->type_of(other, &null)
        }

        var b = self.dyn()->sc->diag->report(
            DiagID::SC264E,
            n->range.start,
            "'===' with 'null' is never true: '===' holds only when both sides have a value",
        )

        b.first(n->range)
        var x: *Expr? = self.dyn()->tu.strip_parens(other)
        if x != &null && (isa<NamedIdentExpr>(x) || isa<ChainExpr>(x)) {
            var sp = self.dyn()->sc->ctx->get_spelling(x->range)
            b.fix(n->range, f"!{sp}?", f"test '{sp}' for null")
        } else {
            b.note(
                n->range.start,
                "to test for null, write '!x?' (or 'x == null')",
            )
        }

        b.emit()
        n->poison()
        return &null
    }

    /// The `==` of `===`'s expansion, on the unwrapped types `li` / `ri`:
    /// the same answers `a == b` gets on two values (a user `op ==`, one
    /// derived from `op <=>`, an ADT's tag compare, builtin equality),
    /// recorded on `n`. False after reporting an error.
    priv fn _identity_eq(self, n: *BinaryOperatorExpr, li: *Type?, ri: *Type?) -> bool {
        var lb = self.dyn()->tu.kind_of(li) != BuiltinKind::COUNT
        var rb = self.dyn()->tu.kind_of(ri) != BuiltinKind::COUNT
        if lb && rb {
            if self.unify_operands(li, ri) != &null {
                return true
            }

            self.dyn()->fail(
                n,
                DiagID::SC033E,
                f"'===' operands '{self.dyn()->tu.str(n->lhs->type_)}' and '{self.dyn()->tu.str(n->rhs->type_)}' do not unify",
            )

            return false
        }

        var found = false
        var *ut? = self._identity_op(
            n,
            TokenKind::OpEqualEqual,
            li,
            ri,
            "op ==",
            &found,
        )

        if found {
            if ut == &null {
                return false
            }

            if !self.dyn()->tu.is_bool(ut) {
                self.dyn()->fail(
                    n,
                    DiagID::SC066E,
                    f"'===' needs 'op ==' on '{self.dyn()->tu.str(li)}' to return 'bool', not '{self.dyn()->tu.str(ut)}'",
                )

                return false
            }

            return true
        }

        // Derived from `op <=>`, Kairo's rule (see type_binary).
        if !self._is_imported_record(unwrap!(li)) && !self._is_imported_record(unwrap!(ri)) {
            ut = self._identity_op(
                n,
                TokenKind::OpLessEqualGreater,
                li,
                ri,
                "op <=>",
                &found,
            )

            if found {
                if ut == &null
                    || !self._derives(
                        n,
                        TokenKind::OpLessEqualGreater,
                        unwrap!(ut),
                        li,
                        ri,
                    ) {
                    return false
                }

                n->op_rewrite = OpRewrite::Cmp
                return true
            }
        }

        if self._is_plain_record(unwrap!(li)) || self._is_plain_record(unwrap!(ri)) {
            var *rec = if (self._is_plain_record(unwrap!(li))) => (unwrap!(li)) else => unwrap!(ri)
            self.dyn()->fail(
                n,
                DiagID::SC066E,
                f"'===' compares the values with their 'op ==', and '{self.dyn()->tu.str(rec)}' has none",
            )

            return false
        }

        if li == ri && self._adt_of(unwrap!(li)) != &null {
            n->tag_eq = true
            return true
        }

        // A bounds-checked parameter's `==` is only ever its bounds' (D0),
        // and they were asked above: `T === T` unifying is no comparison.
        var gq:  *Decl? = self.dyn()->tu.op_checked_head(li)
        var *gt?        = li
        if gq == &null {
            gq = self.dyn()->tu.op_checked_head(ri)
            gt = ri
        }

        if gq != &null {
            var pname = self.dyn()->tu.head_spelling(gt)
            self.dyn()->needs_bound(
                n,
                unwrap!(gq),
                self._bounded(gt),
                f"'===' on '{self.dyn()->tu.str(n->lhs->type_)}' compares the values with 'op ==', so it needs a bound on '{pname}' that declares 'op =='",
            )

            return false
        }

        if self.unify_operands(li, ri) != &null {
            return true
        }

        self.dyn()->fail(
            n,
            DiagID::SC066E,
            f"'===' cannot compare '{self.dyn()->tu.str(li)}' with '{self.dyn()->tu.str(ri)}': there is no '==' for them",
        )

        return false
    }

    /// resolve_user_op for `===`'s `==`, against the UNWRAPPED operand types
    /// `li` / `ri` rather than the operands' own `T?`: the expansion
    /// compares the narrowed values. No argument is converted here (the
    /// operands are nullable; the values exist only in the expansion), so
    /// finish_call_args, whose check_convertible would read each `T?` as a
    /// value and report it may be null, is not run.
    priv fn _identity_op(self,
                         n:           *BinaryOperatorExpr,
                         k:           TokenKind,
                         li:          *Type?,
                         ri:          *Type?,
                         const label: string,
                         found:       *bool) -> *Type? {
        *found = false
        var cands: [*Decl]
        var frees: [*Decl]
        self._gather(
            DeclName::op_name(k, TokenKind::TkUnknown),
            li,
            ri,
            -1,
            &cands,
            &frees,
        )

        if cands.size() == 0 && frees.size() == 0 {
            return &null
        }

        *found = true
        var margs: [ArgInfo]
        var ra               = self._typed_arg(n->rhs, unwrap!(ri))
        ra.cat = Expr::ValueCategory::LValue // the narrowed read is the place's value.
        margs.push(ra.copy())
        var fargs: [ArgInfo]
        var la               = self._typed_arg(n->lhs, unwrap!(li))
        la.cat = Expr::ValueCategory::LValue
        fargs.push(la)
        fargs.push(ra)
        var r: OvlResult = self.dyn()->ovl.resolve_mixed(
            &cands,
            &margs,
            true,
            &frees,
            &fargs,
            n->range,
            label.copy(),
            li,
        )

        if r.outcome == OvlOutcome::Dependent {
            self.dyn()->mark_unknown(n)
            return &null
        }

        if r.outcome != OvlOutcome::Selected {
            self.dyn()->poison_only(n)
            return &null
        }

        if !self.dyn()->check_forwarded_bounds(n, r.decl, &r) {
            self.dyn()->poison_only(n)
            return &null
        }

        var rt: *Type? = self.dyn()->call_result_type(unwrap!(r.decl), &r)
        self._record(n, &r, r.via_free)
        // finish_call_args reports the operands of every other operator.
        var *wf = cast<FunctionDecl>(unwrap!(r.decl))
        if r.via_free {
            self.dyn()->flow.passed(
                n->lhs,
                wf,
                null_param_at(wf, 0, false),
                n->range,
            )
        }

        self.dyn()->flow.passed(
            n->rhs,
            wf,
            null_param_at(wf, 1, false),
            n->range,
        )

        return rt
    }

    /// `x in xs`: containment. The RIGHT operand is the receiver: xs's
    /// `op in (self, x)`, or a free `op in (xs, x)`. The iteration form
    /// `op in (self)` shares the name and drops out on arity.
    /// On a bounds-checked parameter it is what the bounds declare, and no
    /// free operator is asked when there are none.
    priv fn _type_contains(self, n: *BinaryOperatorExpr, lt: *Type, rt: *Type) -> *Type? {
        var opaque = self.dyn()->tu.op_checked_head(rt) != &null
        if opaque && !self._bounded(rt) && self._refuse_checked(n, TokenKind::KwIn, rt, lt) {
            return &null
        }

        var found         = false
        var args: [*Expr]
        args.push(n->lhs)
        var *ut? = self.resolve_user_op(
            n,
            TokenKind::KwIn,
            TokenKind::TkUnknown,
            n->rhs,
            rt,
            lt,
            args,
            -1,
            "op in",
            &found,
        )

        if found {
            return ut
        }

        if opaque && self._refuse_checked(n, TokenKind::KwIn, rt, lt) {
            return &null
        }

        self.dyn()->fail(
            n,
            DiagID::SC066E,
            f"'in' needs an 'op in' on '{self.dyn()->tu.str(rt)}' taking a '{self.dyn()->tu.str(lt)}'",
        )

        return &null
    }

    /// `b ^^ e`. A record base goes through its `op ^^`; a primitive base is
    /// a call to the `pow` lang item, whose `B` deduces from the base and `E`
    /// from the exponent, so the result IS the base's type.
    priv fn _type_pow(self, n: *BinaryOperatorExpr, expected: *Type?) -> *Type? {
        var lt: *Type? = self.dyn()->type_of(n->lhs, expected)
        var rt: *Type? = self.dyn()->type_of(n->rhs, &null)
        var tl         = self.dyn()->reject_type_value(n->lhs)
        var tr         = self.dyn()->reject_type_value(n->rhs)
        if tl || tr {
            self.dyn()->poison_only(n)
            return &null
        }

        if self.dyn()->propagate(n, n->lhs) || self.dyn()->propagate(n, n->rhs) {
            return &null
        }

        if lt == &null || rt == &null {
            return &null
        }

        lt = self.dyn()->tu.as_value(lt)
        rt = self.dyn()->tu.as_value(rt)
        // `v ^^ k` on lanes is an operator-kind error.
        var lane = LaneOps(self.dyn()->sc, &self.dyn()->tu).binary(
            n,
            n->op_token,
            n->lhs,
            n->rhs,
            unwrap!(lt),
            unwrap!(rt),
        )

        if lane.claimed {
            self.dyn()->poison_only(n)
            return &null
        }

        // A bounds-checked base has the `op ^^` its bounds grant, or none.
        var pg: *Decl? = self.dyn()->tu.op_checked_head(lt)
        if pg != &null && self._bounded(lt) {
            var pfound         = false
            var pargs: [*Expr]
            pargs.push(n->rhs)
            var *put? = self.resolve_user_op(
                n,
                TokenKind::OpCaretCaret,
                TokenKind::TkUnknown,
                n->lhs,
                lt,
                rt,
                pargs,
                -1,
                "op ^^",
                &pfound,
            )

            if pfound {
                return put
            }
        }

        if pg != &null {
            self.dyn()->needs_bound(
                n,
                unwrap!(pg),
                self._bounded(lt),
                f"'^^' on '{self.dyn()->tu.head_spelling(lt)}' needs a bound that declares 'op ^^'",
            )

            return &null
        }

        if self._is_dependent(lt) || self._is_dependent(rt) {
            self.dyn()->mark_unknown(n)
            return &null
        }

        if self.dyn()->tu.kind_of(lt) == BuiltinKind::COUNT {
            var found         = false
            var args: [*Expr]
            args.push(n->rhs)
            var *ut? = self.resolve_user_op(
                n,
                TokenKind::OpCaretCaret,
                TokenKind::TkUnknown,
                n->lhs,
                lt,
                rt,
                args,
                -1,
                "op ^^",
                &found,
            )

            if found {
                return ut
            }

            self.dyn()->fail(
                n,
                DiagID::SC066E,
                f"no 'op ^^' on '{self.dyn()->tu.str(lt)}'",
            )

            return &null
        }

        if !self.dyn()->tu.is_numeric(unwrap!(lt)) {
            self.dyn()->fail(
                n,
                DiagID::SC067E,
                f"'^^' needs a numeric base, not '{self.dyn()->tu.str(lt)}'",
            )

            return &null
        }

        if !self.dyn()->tu.is_integer(rt) {
            if self.dyn()->tu.is_float(unwrap!(rt)) {
                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    f"the exponent of '^^' must be an integer, not '{self.dyn()->tu.str(rt)}'; a real exponent is a library function",
                )
            } else {
                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    f"the exponent of '^^' must be an integer, not '{self.dyn()->tu.str(rt)}'",
                )
            }

            return &null
        }

        var d: *Decl? = self.dyn()->sc->well_known->get(WellKnownType::Pow)
        if d == &null {
            self.dyn()->missing_lang_item(n, to_string(WellKnownType::Pow))
            return &null
        }

        var cands: [*Decl]
        cands.push(unwrap!(d))
        var fargs: [ArgInfo]
        fargs.push(self._typed_arg(n->lhs, unwrap!(lt)))
        fargs.push(self._typed_arg(n->rhs, unwrap!(rt)))
        var r: OvlResult = self.dyn()->ovl.resolve(
            &cands,
            &fargs,
            false,
            n->range,
            "op ^^",
        )

        if r.outcome == OvlOutcome::Dependent {
            self.dyn()->mark_unknown(n)
            return &null
        }

        if r.outcome != OvlOutcome::Selected {
            self.dyn()->poison_only(n)
            return &null
        }

        self.dyn()->finish_call_args(unwrap!(r.decl), &fargs, &r)
        self.dyn()->call_result_type(unwrap!(r.decl), &r) // registers the instance; B := lt.
        self._record(n, &r, true)

        return canon_unqual(lt)
    }

    /// # unary

    /// `unwrap!(x)`: `x`'s value, `T` for an `x: T?` (Compiler/Spec/Nullables.md#unwrap). It
    /// is not a read of `x` as `T` (§4), so `x` needs no check; it IS one
    /// afterwards, since on null the program has ended: `x` is non-null
    /// after it. An lvalue when `x` is a place, so `unwrap!(x).v = 1`
    /// writes `x`'s payload. Not a panic site. A dependent `T?` answers
    /// `T` now; any other dependent operand defers.
    fn type_unwrap(self, n: *UnwrapExpr, expected: *Type?) -> *Type? {
        if is_null_addr(n->operand) {
            self.dyn()->poison_only(n)
            return &null
        }

        var want: *Type? = if (expected != &null
                               && self.dyn()->tu.nullable_inner(expected) == &null
                               && !self.dyn()->tu.is_builtin(
                                   expected,
                                   BuiltinKind::Void,
                               )) => (self.dyn()->sc->types->nullable(
                               canon_unqual(expected),
                           ))
                           else => &null
        var ot: *Type? = self.dyn()->type_of(n->operand, want)
        if self.dyn()->propagate(n, n->operand) {
            return &null
        }

        if ot == &null {
            self.dyn()->mark_unknown(n)
            return &null
        }

        var inner: *Type? = self.dyn()->flow.narrowed_type(ot)
        if inner == &null {
            if self._is_dependent(ot) && self.dyn()->tu.checked_head(unwrap!(ot)) == &null {
                self.dyn()->mark_unknown(n)
                return &null
            }

            var ov: *Type? = self.dyn()->tu.as_value(ot)

            self._not_nullable_unwrap(n, unwrap!(ov))
            return &null
        }

        // a place is read where it is (CoalesceLowering): typed a value, a
        // payload that cannot be copied would be one the move check never sees
        var place = null_place_of(n->operand)
        var in_place: bool = self.dyn()->unwraps_in_place(n->operand)
            || self.dyn()->unwraps_by_binding(n->operand)
        if (place.size() > 0 || in_place)
            && n->operand->value_category == Expr::ValueCategory::LValue {
            n->value_category = Expr::ValueCategory::LValue
        } else {
            n->value_category = Expr::ValueCategory::RValue
        }

        self.dyn()->flow.unwrapped(n->operand, n->range)
        return inner
    }

    /// `unwrap!(x)` on an `x` that is never null: SC001E, with the fix-it
    /// that leaves `x` alone.
    priv fn _not_nullable_unwrap(self, n: *UnwrapExpr, ot: *Type) {
        var x: *Expr? = self.dyn()->tu.strip_parens(n->operand)
        var id: *NamedIdentExpr? = if (x != &null
                                       && isa<NamedIdentExpr>(x)) => (cast<NamedIdentExpr>(
                                       x,
                                   ))
                                   else => &null
        var text = self.dyn()->sc->ctx->get_spelling(n->operand->range)
        var b = self.dyn()->sc->diag->report(
            DiagID::SC260E,
            n->range.start,
            f"'{text}' is not nullable ('{self.dyn()->tu.str(ot)}'); 'unwrap!' takes a nullable, and this value is never null",
        )

        b.first(n->range)
        if id != &null && id->resolved_decl != &null {
            b.note(
                unwrap!(id->resolved_decl)->range.start,
                f"'{text}' is declared '{self.dyn()->tu.str(ot)}' here",
            )
        }

        b.remove(
            SourceRange(n->range.start, n->operand->range.start),
            "use the value as it is",
        )

        b.remove(
            SourceRange(n->operand->range.end, n->range.end),
            "use the value as it is",
        )

        b.emit()
        n->poison()
    }

    /// `expected` is `*const T` (either kind): `&x[i]` there is a read.
    priv fn _wants_const_pointer(self, expected: *Type?) -> bool {
        if expected == &null {
            return false
        }

        var unsafe *p = self.dyn()->tu.pointee(expected)
        return p != &null && self.dyn()->tu.has_const(p)
    }

    fn type_unary(self, n: *UnaryOperatorExpr, expected: *Type?) -> *Type? {
        var k = n->op_token.kind

        // `-literal` folds the sign into the fit check.
        if n->is_prefix() && k == TokenKind::OpMinus {
            var inner: *Expr? = self.dyn()->tu.strip_parens(n->operand)
            if inner != &null && isa_and_present<IntegerLiteralExpr>(inner) {
                var t: *Type? = self.dyn()->type_int_literal(
                    cast_present<IntegerLiteralExpr>(inner),
                    expected,
                    true,
                )

                self.dyn()->finish(unwrap!(inner), t)
                if t == &null {
                    self.dyn()->poison_only(n)
                    return &null
                }

                if !self.dyn()->tu.is_signed_int(t) && !self.dyn()->tu.is_float(t) {
                    self.dyn()->fail(
                        n,
                        DiagID::SC068E,
                        f"cannot negate a literal of unsigned type '{self.dyn()->tu.str(t)}'",
                    )

                    return &null
                }

                return t
            }
        }

        // `++` / `--` write their operand; `&x[i]` prefers the place form of
        // a split subscript, falling back to the read form (`*const T`) on a
        // const container or where `*const T` is the target.
        if k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus {
            self.dyn()->mark_subscript_use(n->operand, SUB_WRITE)
        } else if k == TokenKind::OpAmp
            && n->is_prefix()
            && !n->const_addr
            && !self._wants_const_pointer(expected) {
            self.dyn()->mark_subscript_use(n->operand, SUB_SOFT)
        }

        // A postfix `++` / `--` binds its operand before an `unsafe` prefix
        // would: the prefix fix-it goes inside parentheses, `(unsafe v[i])++`.
        var outer_recv: *Expr? = self.dyn()->ovl.chain_receiver
        if !n->is_prefix() {
            self.dyn()->ovl.chain_receiver = n->operand
        }

        var ot: *Type? = self.dyn()->type_of(
            n->operand,
            self.cast_operand_expected(
                n->operand,
                if (k == TokenKind::OpMinus
                    || k == TokenKind::OpPlus
                    || k == TokenKind::OpTilde) => (expected)
                else => &null,
            ),
        )

        self.dyn()->ovl.chain_receiver = outer_recv

        // `&unsafe v[i]` is the address of the place `v[i]` is, on any form:
        // where `*const T` is the target no mark names the place, and the
        // prefix is typed a value.
        var pre: *Expr?          = subscript_prefix(n->operand)
        var sub: *SubscriptExpr? = subscript_of(n->operand)
        if k == TokenKind::OpAmp && n->is_prefix() && pre != &null && sub != &null {
            pre->value_category = sub->value_category
        }

        // `*T` / `&T` written where a type was meant (`[unsafe *M::T]()`):
        // `*T()` would deref a temporary, so no `()` fix-it there.
        var addr_or_deref = n->is_prefix() && (k == TokenKind::OpStar || k == TokenKind::OpAmp)
        if ot == &null && self.dyn()->reject_type_value(n->operand, !addr_or_deref) {
            self.dyn()->poison_only(n)
            return &null
        }

        if self.dyn()->propagate(n, n->operand) {
            return &null
        }

        if ot == &null {
            return &null
        }

        // `&v[i]`: a lane is no object, and neither is what a write to one
        // yields (`&(v[i] = x)`, `&++v[i]`).
        var *lane? = subscript_of(written_root(n->operand))
        if k == TokenKind::OpAmp
            && n->is_prefix()
            && lane != &null
            && LaneOps(self.dyn()->sc, &self.dyn()->tu).lane_address(n, unwrap!(lane)) {
            self.dyn()->poison_only(n)
            return &null
        }

        // `v.at(i)` is `i32&`; every arm below classifies the value it names,
        // and `&`/`*` want the referee too: `&v.at(i)` is `*i32`, as in C++.
        // `&` keeps the lvalue's cv, though: as_value drops it, and taking the
        // address of a `const i32` must give `*const i32`, not a `*i32` that
        // launders the qualifier away.
        var *place? = ot
        if isa_and_present<CXXLValueRefType>(place) {
            place = cast_present<CXXLValueRefType>(place)->referee
        } else if isa_and_present<CXXRValueRefType>(place) {
            place = cast_present<CXXRValueRefType>(place)->referee
        }

        ot = self.dyn()->tu.as_value(ot)

        // `-v`, `~m`; `!m`, `v++` are operator-kind errors. `&v` and `*p` are not
        // lane operators and keep their own rules.
        if !addr_or_deref && k != TokenKind::OpQuestion {
            var lane_claimed = false
            var *lane_t? = LaneOps(self.dyn()->sc, &self.dyn()->tu).unary(
                n,
                n->op_token,
                unwrap!(ot),
                &lane_claimed,
            )

            if lane_claimed {
                if lane_t == &null {
                    self.dyn()->poison_only(n)
                }

                return lane_t
            }
        }

        // `x?` on a nullable is the null test (Compiler/Spec/Nullables.md#null-test), whatever
        // its inner: before the user-operator lookup, so a payload record's
        // own `op ?` never answers for its nullable, and before the
        // dependent deferral, so `t?` on a `T?` is `bool` in a generic body
        // too. Only the OUTER level is tested: `x?` on `(i32?)?` asks the
        // outer nullable. NullTestLowering lowers it (null_test_of).
        if k == TokenKind::OpQuestion
            && n->is_postfix()
            && self.dyn()->tu.nullable_inner(ot) != &null {
            self.dyn()->flow.consumed(n->operand) // the test reads null-ness and keeps no pointer.
            return self.dyn()->tu.builtin(BuiltinKind::Bool)
        }

        // Every other operator but `&` reads its operand's value (Compiler/Spec/Nullables.md
        // §4): `-a`, `*p`, `!b`, `++i` on a nullable place proven non-null
        // here act on the value; on one that is not, the nullness error.
        if k != TokenKind::OpAmp
            && k != TokenKind::OpQuestion
            && k != TokenKind::OpEllipsis
            && self.dyn()->tu.nullable_inner(ot) != &null {
            var nt = self.dyn()->read_value(n->operand)
            if nt == &null {
                self.dyn()->poison_only(n)
                return &null
            }

            place = nt
            if isa_and_present<CXXLValueRefType>(place) {
                place = cast_present<CXXLValueRefType>(place)->referee
            } else if isa_and_present<CXXRValueRefType>(place) {
                place = cast_present<CXXRValueRefType>(place)->referee
            }

            ot = self.dyn()->tu.as_value(nt)
        }

        // user operator first for non-primitives, and for `++`/`--` on a
        // primitive the builtin ones do not take (`char`'s is its Step
        // extension's). `++`/`--` keep only the declared fixity that matches
        // the use.
        var incdec = k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus
        if (self.dyn()->tu.kind_of(ot) == BuiltinKind::COUNT
            || incdec && !self.dyn()->tu.is_integer(ot))
            && (!self._is_dependent(ot) || self._bounded(ot))
            && k != TokenKind::OpAmp
            && k != TokenKind::OpStar {
            var fix: i32 = -1
            if k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus {
                fix = if (n->is_postfix()) => (1) else => 0
            }

            var found         = false
            var args: [*Expr]
            var *ut? = self.resolve_user_op(
                n,
                k,
                TokenKind::TkUnknown,
                n->operand,
                ot,
                &null,
                args,
                fix,
                self._label(n->op_token),
                &found,
            )

            if found {
                return ut
            }
        }

        // Unary `*` is the pointer dereference and not overloadable in Kairo,
        // but a C++ class's `operator*` is how every C++ iterator and smart
        // pointer is read, so on an imported record it is looked up like any
        // other operator. Only there: a Kairo record's `op *` is the binary
        // one, and offering it to `*x` would turn "not a pointer" into a
        // misleading overload failure.
        if k == TokenKind::OpStar
            && self.dyn()->tu.pointee(ot) == &null
            && self._is_imported_record(unwrap!(ot)) {
            var found         = false
            var args: [*Expr]
            var *ut? = self.resolve_user_op(
                n,
                k,
                TokenKind::TkUnknown,
                n->operand,
                ot,
                &null,
                args,
                -1,
                "operator*",
                &found,
            )

            if found {
                return ut
            }
        }

        // Same rule as the binary case: a dependent operand defers. `&x` is
        // the exception: its result is `*T` whatever T is, so
        // there is nothing to wait for.
        // A bounds-checked parameter defers nothing (D0): `t?` and `*t` get
        // the switch's own errors (a T is no nullable and no pointer), and
        // every other operator is the bounds' to grant, which they did not.
        var ug: *Decl? = self.dyn()->tu.op_checked_head(ot)
        if ug != &null
            && k != TokenKind::OpAmp
            && k != TokenKind::OpStar
            && k != TokenKind::OpQuestion
            && k != TokenKind::OpEllipsis {
            var sym = self.dyn()->sc->ctx->get_spelling(n->op_token)
            if k == TokenKind::OpExclaim || k == TokenKind::KwNot {
                return self._unary_bool(n, unwrap!(ot))
            }

            var pname = self.dyn()->tu.head_spelling(ot)
            self.dyn()->needs_bound(
                n,
                unwrap!(ug),
                self._bounded(ot),
                f"'{sym}' on '{pname}' needs a bound that declares 'op {sym}'",
            )

            return &null
        }

        // `*p` with p a pointer to a dependent T is a T whatever T is, as `&x`
        // is a `*T`: deferring it left `var m = *p` in a generic
        // body with no type, and codegen reported it (I011W). A dependent
        // operand that is not yet known to be a pointer still defers.
        var deref_known = k == TokenKind::OpStar && self.dyn()->tu.pointee(ot) != &null
        if k != TokenKind::OpAmp && (!deref_known) && self._is_dependent(ot) && ug == &null {
            self.dyn()->mark_unknown(n)
            return &null
        }

        match k {
            case TokenKind::OpExclaim {
                return self._unary_bool(n, unwrap!(ot))
            } case TokenKind::KwNot {
                return self._unary_bool(n, unwrap!(ot))
            } case TokenKind::OpMinus {
                if self.dyn()->tu.is_float(unwrap!(ot)) || self.dyn()->tu.is_signed_int(ot) {
                    return canon_unqual(ot)
                }

                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    f"cannot negate a value of type '{self.dyn()->tu.str(ot)}'",
                )

                return &null
            } case TokenKind::OpPlus {
                if self.dyn()->tu.is_numeric(unwrap!(ot)) {
                    return canon_unqual(ot)
                }

                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    f"unary '+' requires a numeric operand, not '{self.dyn()->tu.str(ot)}'",
                )

                return &null
            } case TokenKind::OpTilde {
                return self._unary_bits(n, unwrap!(ot))
            } case TokenKind::KwCompl {
                return self._unary_bits(n, unwrap!(ot))
            } case TokenKind::OpAmp {
                if !self.dyn()->is_lvalue(n->operand) {
                    self.dyn()->fail(
                        n,
                        DiagID::SC069E,
                        "cannot take the address of a temporary",
                    )

                    return &null
                }

                // The pointer may write the place behind the analysis's back
                // until a consumer accounts for it (Compiler/Spec/Nullables.md#weakening, 3.7).
                self.dyn()->flow.address_taken(n, place)
                // `const &x` points at `x` as const: `*const T`, whatever
                // `x`'s own const.
                if n->const_addr {
                    return self.dyn()->sc->types->pointer(
                        self.dyn()->sc->types->qualified(place, QUAL_CONST),
                        false,
                    )
                }

                return self.dyn()->sc->types->pointer(place, false)
            } case TokenKind::OpStar {
                self.dyn()->flow.consumed(n->operand) // `*p` reads or writes where p points; no escape.
                var p: *Type? = self.dyn()->tu.pointee(ot)
                if p == &null {
                    if self.dyn()->tu.nullable_inner(ot) != &null {
                        self.dyn()->fail(
                            n,
                            DiagID::SC070E,
                            f"cannot dereference nullable '{self.dyn()->tu.str(ot)}'; check for null or use '?.'",
                        )
                    } else {
                        self._deref_of_value(n, unwrap!(ot))
                    }

                    return &null
                }

                if self.dyn()->tu.is_void(p) {
                    self.dyn()->fail(
                        n,
                        DiagID::SC070E,
                        "cannot dereference '*void'",
                    )

                    return &null
                }

                n->value_category = Expr::ValueCategory::LValue
                // `*x` through a closure's pointer capture is the captured
                // variable's place (Compiler/Spec/Nullables.md#aliases-and-closures): a use of it, as a name is.
                if null_flow_type_is_nullable(p) {
                    var dp = null_place_of(n)
                    if dp.size() > 0 {
                        self.dyn()->flow.note_read(n, &dp)
                    }
                }

                return p
            } case TokenKind::OpPlusPlus {
                return self._incdec(n, unwrap!(ot))
            } case TokenKind::OpMinusMinus {
                return self._incdec(n, unwrap!(ot))
            } case TokenKind::OpEllipsis {
                // postfix `x...`: a pack expansion in expression position.
                self.dyn()->mark_unknown(n)
                return &null
            } case TokenKind::OpQuestion {
                if n->is_postfix() {
                    self._not_nullable_test(n, n->operand, n->op_token, unwrap!(ot))
                    return &null
                }

                self.dyn()->fail(
                    n,
                    DiagID::SC066E,
                    f"unary operator '?' is not defined on '{self.dyn()->tu.str(ot)}'",
                )

                return &null
            } default {
                self.dyn()->fail(
                    n,
                    DiagID::SC066E,
                    f"unary operator '{self.dyn()->sc->ctx->get_spelling(n->op_token)}' is not defined on '{self.dyn()->tu.str(ot)}'",
                )

                return &null
            }
        }
    }

    /// `x == null` / `null != x` and the rest: `lit` the literal side,
    /// `other` the operand compared. Against a nullable it is the null
    /// test, `bool`, and the literal takes the nullable's type (so `&null`
    /// against a `(*T)?` is that nullable's null, 1.3, and `&null` against
    /// an `i32?` is the literal's own error). A dependent operand defers,
    /// as every operator on one does; a `T?` over a dependent T is still a
    /// nullable and answers now. Against a non-nullable, plain `null` is an
    /// error: the comparison could only be false (nullables.md: a `T` is
    /// never null), and C++ would not even accept it. `&null` against a
    /// non-nullable is not this test at all (`raw != &null` on an `unsafe
    /// *T` is a pointer comparison): `*done` stays false and the caller
    /// types the node as any other `==`; `other`'s type is memoized.
    priv fn _type_null_compare(self,
                               n:     *BinaryOperatorExpr,
                               lit:   *NullLiteralExpr,
                               other: *Expr,
                               done:  *bool) -> *Type? {
        *done = true
        var ot: *Type? = self.dyn()->type_of(other, &null)
        if self.dyn()->propagate(n, other) {
            return &null
        }

        if ot == &null {
            return &null
        }

        var ov: *Type? = self.dyn()->tu.as_value(ot)
        if self.dyn()->tu.nullable_inner(ov) != &null {
            self.dyn()->flow.consumed(other) // the test reads null-ness and keeps no pointer.
            var lt: *Type? = self.dyn()->type_of(lit, canon_unqual(ov))
            if self.dyn()->propagate(n, lit) || lt == &null {
                return &null
            }

            return self.dyn()->tu.builtin(BuiltinKind::Bool)
        }

        // A bounds-checked parameter is never null whatever it is
        // instantiated with (D0: the body sees a T, and only a `T?` can be
        // null), so it gets the non-nullable error below.
        if self._is_dependent(ov) && self.dyn()->tu.checked_head(unwrap!(ov)) == &null {
            self.dyn()->mark_unknown(n)
            return &null
        }

        if lit->is_ref {
            self._nonnull_compare(n, lit, other, ov)
            *done = false
            return &null
        }

        var x: *Expr? = self.dyn()->tu.strip_parens(other)
        var id: *NamedIdentExpr? = if (x != &null
                                       && isa<NamedIdentExpr>(x)) => (cast<NamedIdentExpr>(
                                       x,
                                   ))
                                   else => &null
        var what = if (id == &null) => ("the operand")
                   else => f"'{self.dyn()->sc->ctx->get_spelling(id->name)}'"
        // A raw pointer CAN be null, but its null is the pointer `&null`
        // (nullables.md, Pointers and nullability), and that comparison is
        // a real one: same mistake, different wording and an exact fix.
        if self.dyn()->tu.is_unsafe_ptr(unwrap!(ov)) {
            var r = self.dyn()->sc->diag->report(
                DiagID::SC261E,
                n->range.start,
                f"{what} is a raw pointer, not a nullable; a raw pointer's null is '&null'",
            )

            r.first(other->range)
            r.second(lit->range)
            r.fix(lit->range, "&null", "compare the pointer with '&null'")
            r.emit()
            n->poison()
            return &null
        }

        var b = self.dyn()->sc->diag->report(
            DiagID::SC260E,
            n->range.start,
            f"{what} is not nullable; '{self.dyn()->tu.str(ov)}' is never null, so comparing it with 'null' is meaningless",
        )

        b.first(other->range)
        b.second(lit->range)
        if id != &null && id->resolved_decl != &null {
            b.note(
                unwrap!(id->resolved_decl)->range.start,
                f"declared '{self.dyn()->tu.str(ov)}' here; a type that may be null is written 'T?'",
            )
        }

        b.emit()
        n->poison()
        return &null
    }

    /// SC403W: `p == &null` / `p != &null` with `p` a safe `*T` (or `*const
    /// T`), which is never null (pointers.mdx), so the answer is fixed. A
    /// warning: the comparison still types and runs as written. `ov` is
    /// `other`'s value type, neither nullable nor dependent (the caller
    /// answered those). The note and the `*T?` fix-it go on the declaration
    /// `other` reads: a local, a parameter or a field it names, or the
    /// function it calls (its return type). Only a declaration the user can
    /// edit as written gets them: not a library's, an imported one, or a
    /// generic instance's (its `*T` is the template's, and other instances
    /// share it).
    priv fn _nonnull_compare(self,
                             n:     *BinaryOperatorExpr,
                             lit:   *NullLiteralExpr,
                             other: *Expr,
                             ov:    *Type?) {
        var *pt? = dyn_cast_if_present<PointerType>(canon_unqual(ov))
        if pt == &null || pt->is_unsafe_ptr || !self.dyn()->sc->nonnull_compare_lint_on() {
            return
        }

        var ts = self.dyn()->tu.str(ov)
        var always = if (n->op_token.kind == TokenKind::OpEqualEqual) => ("false") else => "true"
        var x:    *Expr? = self.dyn()->tu.strip_parens(other)
        var slot: *Decl? = null
        if x != &null && isa<CallExpr>(x) {
            slot = callee_decl(cast<CallExpr>(x))
        } else if x != &null {
            slot = callee_expr_decl(x)
        }

        if decl_in_library(slot) || decl_is_imported(slot) || decl_is_instance(slot) {
            slot = &null
        }

        var fd: *FunctionDecl? = dyn_cast_if_present<FunctionDecl>(slot)
        var w: *Type? = if (fd != &null) => (fd->return_type) else => decl_written_type(slot)
        if w != &null && w->is_dependent() {
            w = &null
        }

        var b = self.dyn()->sc->diag->report(
            DiagID::SC403W,
            n->range.start,
            f"comparing a safe pointer with '&null' is always {always}; '{ts}' is never null",
        )

        b.first(other->range)
        b.second(lit->range)
        var why = f"a pointer that may be absent is '{ts}?'"
        self.dyn()->note_nullable_slot(
            &b,
            DiagCode(DiagID::SC403N),
            w,
            slot,
            ts,
            why,
        )

        b.emit()
    }

    /// `x?` on a value that cannot be null, or `t ?? d` on a value `t` of a
    /// type parameter. SC066E (no operator for this operand type): the null
    /// test `tok` has nothing to test on a `T`; a record's own `op ?` was
    /// already tried. No fix-it: dropping the `?` leaves a non-bool where a
    /// condition wanted one, and which test was meant is not knowable. The
    /// note points at the declaration that made it non-nullable, when the
    /// operand names one.
    priv fn _not_nullable_test(self, n: *Expr, operand: *Expr, tok: Token, ot: *Type) {
        if n->is_poisoned() {
            return
        }

        var x: *Expr? = self.dyn()->tu.strip_parens(operand)
        var id: *NamedIdentExpr? = if (x != &null
                                       && isa<NamedIdentExpr>(x)) => (cast<NamedIdentExpr>(
                                       x,
                                   ))
                                   else => &null
        var what = if (id == &null) => ("the operand")
                   else => f"'{self.dyn()->sc->ctx->get_spelling(id->name)}'"
        var b = self.dyn()->sc->diag->report(
            DiagID::SC066E,
            n->range.start,
            f"{what} is not nullable; '{self.dyn()->sc->ctx->get_spelling(tok)}' tests a nullable, and '{self.dyn()->tu.str(ot)}' is never null",
        )

        b.first(n->range)
        if id != &null && id->resolved_decl != &null {
            b.note(
                unwrap!(id->resolved_decl)->range.start,
                f"declared '{self.dyn()->tu.str(ot)}' here; a type that may be null is written 'T?'",
            )
        }

        b.emit()
        n->poison()
    }

    /// SC066E's message for a binary operator nothing declares or derives.
    priv fn _no_operator(self, n: *BinaryOperatorExpr, lt: *Type?, rt: *Type?) -> string {
        var sym = self.dyn()->sc->ctx->get_spelling(n->op_token)
        return f"no operator '{sym}' for operands '{self.dyn()->tu.str(lt)}' and '{self.dyn()->tu.str(rt)}'"
    }

    /// `n` derived from the declared `from` (`op ==` or `op <=>`) just bound
    /// on it, whose result is `ut`: only when `ut` is what the derived form
    /// reads (derives_comparisons). Otherwise the comparison is missing:
    /// the missing-operator error for operands `lt` / `rt`, with a note at
    /// `from`. An imported operator keeps C++'s rewrite (its `<=>` answers a
    /// comparison category, never Ordering), and a dependent result is the
    /// instance's. False after the error.
    priv fn _derives(self,
                     n:    *BinaryOperatorExpr,
                     from: TokenKind,
                     ut:   *Type,
                     lt:   *Type?,
                     rt:   *Type?) -> bool {
        var *f? = dyn_cast_if_present<FunctionDecl>(n->resolved_op)
        if f == &null
            || decl_is_imported(f)
            || ut->is_dependent()
            || derives_comparisons(self.dyn()->sc->well_known, from, ut) {
            return true
        }

        if n->is_poisoned() {
            return false
        }

        var want = "bool"
        if from == TokenKind::OpLessEqualGreater {
            want = "Ordering"
        }

        var msg = self._no_operator(n, lt, rt)
        if n->op_token.kind == TokenKind::OpEqualEqualEqual {
            msg = f"'===' compares the values with their 'op ==', and '{self.dyn()->tu.str(lt)}' has none"
        }

        var spell = self.dyn()->sc->ctx->get_spelling(n->op_token)
        var sym   = OperatorFacts::symbol(unwrap!(f))
        var b = self.dyn()->sc->diag->report(
            DiagID::SC066E,
            n->range.start,
            msg.copy(),
        )

        b.first(n->range)
        b.note(
            f->range.start,
            f"'op {sym}' returns '{self.dyn()->tu.str(ut)}'; '{spell}' is derived from it only when it returns '{want}'",
        )->child_first(f->range)
        b.emit()
        n->poison()
        return false
    }

    /// SC070E for `*v` where `v` is a value and no pointer: the edit is to drop
    /// the `*`.
    priv fn _deref_of_value(self, n: *UnaryOperatorExpr, ot: *Type) {
        if n->is_poisoned() {
            return
        }

        var b = self.dyn()->sc->diag->report(
            DiagID::SC070E,
            n->range.start,
            f"cannot dereference non-pointer type '{self.dyn()->tu.str(ot)}'",
        )

        b.first(n->range)
        b.remove(
            SourceRange(n->range.start, n->operand->range.start),
            "remove the '*'",
        )

        var v: *NamedIdentExpr? = dyn_cast_if_present<NamedIdentExpr>(
            self.dyn()->tu.strip_parens(n->operand),
        )

        if v != &null && v->resolved_decl != &null {
            var at = decl_name_tok(v->resolved_decl).range
            if at.is_valid() {
                b.note(
                    at.start,
                    named_declared_here(
                        self.dyn()->tu.decl_name(v->resolved_decl),
                    ),
                )->child_first(at)
            }
        }

        b.emit()
        n->poison()
    }

    priv fn _unary_bool(self, n: *UnaryOperatorExpr, ot: *Type) -> *Type? {
        if self.dyn()->tu.is_bool(ot) {
            return canon_unqual(ot)
        }

        self.dyn()->fail_needing_bool(
            n,
            DiagID::SC067E,
            f"'!' requires a 'bool' operand, not '{self.dyn()->tu.str(ot)}'",
            n->operand,
        )

        return &null
    }

    priv fn _unary_bits(self, n: *UnaryOperatorExpr, ot: *Type) -> *Type? {
        var *pe? = self._unscoped_cxx_int(ot)
        if pe != &null {
            return pe
        }

        if self.dyn()->tu.is_integer(ot) || self.dyn()->tu.is_builtin(ot, BuiltinKind::Byte) {
            return canon_unqual(ot)
        }

        self.dyn()->fail(
            n,
            DiagID::SC067E,
            f"'~' requires an integer or byte operand, not '{self.dyn()->tu.str(ot)}'",
        )

        return &null
    }

    priv fn _incdec(self, n: *UnaryOperatorExpr, ot: *Type) -> *Type? {
        // `++p` / `--p` on a pointer of either kind is `p += 1` / `p -= 1`,
        // and takes that rule as it is: a void pointee has no unit
        // to move by. A safe pointer is allowed: staying in its allocation
        // is Tether's to prove, as for `p + 1`. C++'s own `++` on the
        // pointer: no pointer type has a wrap form.
        var pp: *Type? = self.dyn()->tu.pointee(ot)
        if pp != &null {
            if self.dyn()->tu.is_void(pp) {
                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    f"pointer arithmetic moves in units of the pointee, and '{self.dyn()->tu.str(ot)}' points to void; cast it to a typed pointer first",
                )

                return &null
            }

            if !self.dyn()->is_lvalue(n->operand) {
                self.dyn()->fail(
                    n,
                    DiagID::SC071E,
                    "'++'/'--' require an assignable operand",
                )

                return &null
            }

            if self._reject_const_write(n, n->operand, "increment or decrement") {
                return &null
            }

            if n->is_prefix() {
                n->value_category = Expr::ValueCategory::LValue
            }

            return ot
        }

        if !self.dyn()->tu.is_integer(ot) {
            var what = if (n->op_token.kind == TokenKind::OpPlusPlus) => ("'++'") else => "'--'"
            if self.dyn()->tu.kind_of(ot) == BuiltinKind::COUNT {
                var fixname = if (n->is_postfix()) => ("r") else => "l"
                self.dyn()->fail(
                    n,
                    DiagID::SC066E,
                    f"no 'op {fixname}{self.dyn()->sc->ctx->get_spelling(n->op_token)}' on '{self.dyn()->tu.str(ot)}'",
                )

                return &null
            }

            self.dyn()->fail(
                n,
                DiagID::SC067E,
                f"{what} requires an integer operand, not '{self.dyn()->tu.str(ot)}'",
            )

            return &null
        }

        if !self.dyn()->is_lvalue(n->operand) {
            self.dyn()->fail(
                n,
                DiagID::SC071E,
                "'++'/'--' require an assignable operand",
            )

            return &null
        }

        if self._reject_const_write(n, n->operand, "increment or decrement") {
            return &null
        }

        if n->is_prefix() {
            n->value_category = Expr::ValueCategory::LValue
        }

        return ot
    }

    /// # assignment

    /// `self.f = e` directly in a constructor of f's record: for an array
    /// field this may be its initialization, which is no assignment, so the
    /// array rule (SC071E) is CtorInitCheck's to apply once it knows which
    /// write comes first. A closure in the constructor has a frame of its
    /// own, with no function, so its writes stay assignments.
    priv fn _ctor_field_write(self, n: *AssignOperatorExpr) -> bool {
        var frame_or: *TyperFrame? = self.dyn()->cur_frame()
        if frame_or == &null || unwrap!(frame_or)->fn_decl == &null {
            return false
        }

        var fr: *TyperFrame = unwrap!(frame_or)

        var fd: *FunctionDecl? = fr->fn_decl
        if unwrap!(fd)->is_operator || !unwrap!(fd)->is_method() || unwrap!(fd)->adt_role != AdtRole::None {
            return false
        }

        var dc: *DeclContext? = unwrap!(fd)->semantic_dc
        if dc == &null || !dc->is_type_scope() || dc->dc_owner == &null {
            return false
        }

        if self.dyn()->tu.decl_name(fd) != self.dyn()->tu.decl_name(
            dc->dc_owner,
        ) {
            return false
        }

        var c: *ChainExpr? = dyn_cast<ChainExpr>(n->lhs)
        if c == &null || c->steps.size() != 1 {
            return false
        }

        var ni: *NamedIdentExpr? = dyn_cast_if_present<NamedIdentExpr>(c->base)
        if ni == &null || ni->resolved_decl == &null {
            return false
        }

        var *p? = dyn_cast_if_present<ParamDecl>(ni->resolved_decl)
        if p == &null || !p->is_self {
            return false
        }

        var *st = c->steps.get(0)
        if st->resolved_decl == &null || !isa_and_present<FieldDecl>(st->resolved_decl) {
            return false
        }

        var *f = cast<FieldDecl>(unwrap!(st->resolved_decl))
        return !f->is_static() && f->semantic_dc == unwrap!(fd)->semantic_dc
    }

    /// The variable, parameter or field an assignment writes: `x = v`, or
    /// the last step of `a.b.c = v`. Null for any other place (`*p = v`,
    /// `v[i] = x`), which has no declaration to point a fix-it at.
    priv fn _assigned_decl(self, lhs: *Expr) -> *Decl? {
        var x = self.dyn()->tu.strip_parens(lhs)
        if x == &null {
            return &null
        }

        var id: *NamedIdentExpr? = dyn_cast_if_present<NamedIdentExpr>(x)
        if id != &null {
            return id->resolved_decl
        }

        var ch: *ChainExpr? = dyn_cast_if_present<ChainExpr>(x)
        if ch != &null && ch->steps.size() > 0 {
            return ch->steps.get(ch->steps.size() - 1)->resolved_decl
        }

        return &null
    }

    /// The binding a const place `x` is part of: `cb` for `cb[i]`,
    /// `c.f`, `c.f.g[i]` or `t.0` when every object on the way is const, so
    /// a write through it names the binding rather than "a const place".
    /// `via_ptr` is set when the binding is a pointer and `x` a field of
    /// what it points to (`pc->f`, `pc->f.g`): the pointee is what is const.
    /// Null when `x` is no element or field, when the object is `self`
    /// (the `const self` rule has its own wording), or when the const came
    /// from elsewhere (an `op []` returning `*const T` on a mutable
    /// container, a call's result). MemberTyping names the binding of a
    /// split subscript write (`c.items[0] = v`) with it.
    fn const_root(self, x: *Expr, via_ptr: *bool) -> *Decl? {
        *via_ptr = false
        var *cur = x
        while true {
            var b: *Expr?          = null
            var s: *SubscriptExpr? = dyn_cast<SubscriptExpr>(cur)
            var c: *ChainExpr?     = dyn_cast<ChainExpr>(cur)
            if s != &null {
                b = self.dyn()->tu.strip_parens(s->base)
            } else if c != &null && c->base != &null && c->steps.size() > 0 {
                // Fields all the way: a method call or a static in the path
                // starts another object.
                for var i: usize = 0; i < c->steps.size(); ++i {
                    var *st = c->steps.get(i)
                    if st->resolved_decl == &null
                        || !isa_and_present<FieldDecl>(st->resolved_decl)
                        || st->access_kind == ChainExpr::AccessKind::ColonColon {
                        return &null
                    }

                    var arrow = st->access_kind == ChainExpr::AccessKind::Arrow
                        || st->access_kind == ChainExpr::AccessKind::QuestionArrow
                    if arrow && i > 0 {
                        return &null
                    }

                    if arrow {
                        *via_ptr = true
                    }
                }

                b = self.dyn()->tu.strip_parens(c->base)
            } else {
                break
            }

            if b == &null || b->type_ == &null {
                return &null
            }

            cur = b
            if *via_ptr {
                break
            }

            if (self._object_quals(b->type_) & QUAL_CONST) == 0 {
                return &null
            }
        }

        // `(*pc).f`: the object is what `pc` points to.
        var u: *UnaryOperatorExpr? = dyn_cast<UnaryOperatorExpr>(cur)
        if cur != x
            && (!*via_ptr)
            && u != &null
            && u->is_prefix()
            && u->op_token.kind == TokenKind::OpStar {
            *via_ptr = true
            var next_cur: *Expr? = self.dyn()->tu.strip_parens(u->operand)
            cur      = unwrap!(next_cur)
        }

        var id: *NamedIdentExpr? = dyn_cast<NamedIdentExpr>(cur)
        if cur == x || id == &null || id->resolved_decl == &null {
            return &null
        }

        var *d?  = id->resolved_decl
        var *vd? = dyn_cast_if_present<VariableDecl>(d)
        var *pd? = dyn_cast_if_present<ParamDecl>(d)
        if *via_ptr {
            return if (vd != &null || (pd != &null && !pd->is_self)) => (d) else => &null
        }

        if (vd != &null && vd->is_const()) || (pd != &null && pd->is_const && !pd->is_self) {
            return d
        }

        return &null
    }

    /// A length field of a runtime-shaped record sizes the object and fixes
    /// the offsets after it, so it is frozen once the object is built: no
    /// write anywhere, a constructor's body included (its lengths come from
    /// the shape clause or the construction expression). SC071E.
    priv fn _reject_length_write(self, n: *Expr, f: *FieldDecl) -> bool {
        var *by? = sized_field(f)
        if by == &null {
            return false
        }

        var nm    = self.dyn()->sc->ctx->get_spelling(f->name)
        var sized = self.dyn()->sc->ctx->get_spelling(by->name)
        var b = self.dyn()->sc->diag->report(
            DiagID::SC071E,
            n->range.start,
            f"'{nm}' sizes '{sized}'; it cannot change after the object is built",
        )

        b.first(n->range)
        b.note(
            DiagCode(DiagID::SC071N),
            f->name.range.start,
            f"'{nm}' is a length field: the size of '{sized}' and the place of every field after it are read from it",
        )->child_first(f->name.range)
        b.emit()
        n->poison()
        return true
    }

    /// SC071E for a write through a const lvalue (variables.mdx, "The
    /// `const` Binding Rule"; pointers.mdx, "Const Pointers"): a `const` or
    /// `eval` binding, a `const` parameter, or a place whose type is const
    /// (`*p` through a `*const T`, a `for *x` binder over a const range, a
    /// `const T&` result). `n` is the write (`=`, `op=`, `++`, `--`), `lhs` what it writes. Without this the write reached clang as CL001E,
    /// or compiled silently where the binding's top-level const is not
    /// emitted (a `const c: *i32` parameter).
    /// A const FIELD is CtorInitCheck's (SC171E): a constructor of its own
    /// record initializes it once, a write this rule cannot tell from an
    /// assignment. A field or an element of a const object is const through
    /// its object (MemberTyping types `c.f` const there, and `self.f` in a
    /// `const self` method), and a write to it is reported here; a
    /// `mutable var` field is not const there, as C++ `mutable` is not, and
    /// neither is what a pointer held by the object points to.
    ///
    /// ### Returns
    /// whether it reported (the caller stops typing `n`).
    priv fn _reject_const_write(self, n: *Expr, lhs: *Expr, verb: string) -> bool {
        var x: *Expr? = self.dyn()->tu.strip_parens(lhs)
        if x == &null {
            return false
        }

        var d:       *Decl? = self._assigned_decl(x)
        var is_field        = d != &null && isa_and_present<FieldDecl>(d)
        if is_field {
            var *f = cast<FieldDecl>(unwrap!(d))
            if self._reject_length_write(n, f) {
                return true
            }

            if self._reject_const_self_field_write(n, x, f, verb.copy()) {
                return true
            }

            if f->storage == StorageClass::Const {
                return false
            }
        }

        var vd: *VariableDecl? = null
        var pd: *ParamDecl?    = null
        if d != &null {
            vd = dyn_cast_if_present<VariableDecl>(d)
            pd = dyn_cast_if_present<ParamDecl>(d)
        }

        var by_decl = (vd != &null && vd->is_const()) || (pd != &null && pd->is_const)
        var by_type = false
        if (!by_decl) && x->type_ != &null {
            var t: *Type? = x->type_
            if isa_and_present<CXXLValueRefType>(t) {
                t = cast<CXXLValueRefType>(unwrap!(t))->referee
            }

            by_type = canon_has_const(t)
        }

        if (!by_decl) && (!by_type) {
            return false
        }

        // A deref's operand names the pointer whose `*const` made the place
        // const: the note points at that pointer's declaration.
        if !by_decl {
            vd = &null
            pd = &null
            var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
            if u != &null && u->is_prefix() && u->op_token.kind == TokenKind::OpStar {
                var *pdecl? = self._assigned_decl(u->operand)
                if pdecl != &null {
                    vd = dyn_cast_if_present<VariableDecl>(pdecl)
                    pd = dyn_cast_if_present<ParamDecl>(pdecl)
                }
            }
        }

        // An element or a field of a const binding (`cb[0] = 5`,
        // `c.v = 5`) is the binding's fault, and its declaration is the
        // note; so is a field of what a pointer to const points to.
        var by_owner = false
        var by_ptr   = false
        if (!by_decl) && vd == &null && pd == &null {
            var *od? = self.const_root(x, &by_ptr)
            if od != &null {
                vd       = dyn_cast_if_present<VariableDecl>(od)
                pd       = dyn_cast_if_present<ParamDecl>(od)
                by_owner = !by_ptr
            }
        }

        var at = SourceRange::invalid()
        var nm = ""
        if vd != &null {
            nm = self.dyn()->sc->ctx->get_spelling(vd->name)
            at = vd->name.range
        } else if pd != &null {
            nm = self.dyn()->sc->ctx->get_spelling(pd->name)
            at = pd->name.range
        }

        var part = if (is_field) => ("a field") else => "an element"
        var msg  = "cannot " + verb + " a const place"
        // A plain binder is read-only because it borrows (BinderBorrow).
        var bb: *VariableDecl? = if (by_decl || by_owner) => (borrowed_binder_of(x)) else => null
        if bb != &null && by_decl {
            msg = "cannot " + verb + " \x27" + nm + "\x27: it borrows its element"
        } else if bb != &null {
            msg = "cannot " + verb + " " + part + " of \x27" + nm + "\x27: \x27" + nm + "\x27 borrows its element"
        } else if by_decl {
            msg = "cannot " + verb + " \x27" + nm + "\x27: it is const"
        } else if by_owner {
            msg = "cannot " + verb + " " + part + " of \x27" + nm + "\x27: \x27" + nm + "\x27 is const"
        } else if by_ptr && !nm.is_empty() {
            msg = "cannot " + verb + " a field of \x27*" + nm + "\x27: \x27" + nm + "\x27 points to const"
        } else if !nm.is_empty() {
            msg = "cannot " + verb + " \x27*" + nm + "\x27: \x27" + nm + "\x27 points to const"
        }

        if !n->is_poisoned() {
            var b = self.dyn()->sc->diag->report(
                DiagID::SC071E,
                n->range.start,
                msg.copy(),
            )

            b.first(lhs->range)
            if bb != &null {
                note_borrowed_binder(self.dyn()->sc, &b, unwrap!(bb))
            } else if at.is_valid() {
                var why = "declared const here"
                if (!by_decl) && (!by_owner) {
                    why = "declared as a pointer to const here"
                }

                b.note(at.start, "\x27" + nm + "\x27 " + why)->child_first(at)
            }

            // A const element of a mutable container: its `op []` hands out
            // `*const T`, and that declaration is why.
            var sx: *SubscriptExpr? = dyn_cast_if_present<SubscriptExpr>(x)
            if (!at.is_valid()) && sx != &null && sx->resolved_op != &null {
                b.note(
                    unwrap!(sx->resolved_op)->range.start,
                    "\x27op []\x27 returns a const place here",
                )->child_first(unwrap!(sx->resolved_op)->range)
            }

            // `const n = ...` -> `var n = ...` is the one-token edit; a
            // parameter's or a pointee's const has no keyword range recorded.
            if (by_decl || by_owner)
                && vd != &null
                && vd->storage == StorageClass::Const
                && vd->storage_kw.is_valid() {
                b.fix(
                    vd->storage_kw,
                    "var",
                    "declare it with \x27var\x27 to make it assignable",
                )
            }

            b.emit()
        }

        n->poison()
        return true
    }

    /// SC071E for a write to `f`, a field of `self` reached in a
    /// `const self` method (`x` is the place, `n` the write): the
    /// object is const, and so is the field unless it is `mutable var`.
    ///
    /// ### Returns
    /// whether it reported.
    priv fn _reject_const_self_field_write(self,
                                           n:    *Expr,
                                           x:    *Expr,
                                           f:    *FieldDecl,
                                           verb: string) -> bool {
        var ch: *ChainExpr? = dyn_cast<ChainExpr>(x)
        if ch == &null
            || f->is_mutable
            || f->storage == StorageClass::Const
            || x->type_ == &null
            || !canon_has_const(x->type_) {
            return false
        }

        var sp: *ParamDecl? = self.dyn()->chain_self_param(ch)
        if sp == &null || !unwrap!(sp)->is_const {
            return false
        }

        var nm = self.dyn()->sc->ctx->get_spelling(f->name)
        if !n->is_poisoned() {
            var b = self.dyn()->sc->diag->report(
                DiagID::SC071E,
                n->range.start,
                f"cannot {verb} '{nm}': 'self' is const in a 'const self' method",
            )

            b.first(x->range)
            b.note(
                f->name.range.start,
                f"'{nm}' is declared here; a 'mutable var' field may be written from a 'const self' method",
            )->child_first(f->name.range)
            b.emit()
        }

        n->poison()
        return true
    }

    /// SC511E for `n = n + 1` on an atomic `n`: a load and a store, and what
    /// another thread writes between them is lost. True when reported.
    priv fn _reject_atomic_self_update(self, n: *AssignOperatorExpr) -> bool {
        var *t? = n->lhs->type_
        if t == &null
            || !canon_has_atomic(t->canonical)
            || !reads_place(self.dyn()->sc, n->rhs, n->lhs) {
            return false
        }

        var nm = self.dyn()->tu.spelled(n->lhs)
        var b = self.dyn()->sc->diag->report(
            DiagID::SC511E,
            n->range.start,
            f"this reads '{nm}' and then writes it as two atomic operations; an update between them is lost",
        )

        b.first(n->range)

        // `n = n + x` is `n += x`; no other shape has one update to offer.
        var way = "a loop around 'compare_exchange' makes it one operation; "
        var bin: *BinaryOperatorExpr? = dyn_cast_if_present<BinaryOperatorExpr>(
            self.dyn()->tu.strip_parens(n->rhs),
        )

        if bin != &null
            && OperatorFacts::compound_of(bin->op_token.kind) != TokenKind::TkUnknown
            && same_read(self.dyn()->sc, bin->lhs, n->lhs, true)
            && !reads_place(self.dyn()->sc, bin->rhs, n->lhs) {
            var sym  = self.dyn()->sc->ctx->get_spelling(bin->op_token)
            var want = f"{nm} {sym}= {self.dyn()->tu.spelled(bin->rhs)}"
            b.fix(n->range, want.copy(), f"write '{want}'")
            way = ""
        }

        b.note(
            n->range.start,
            way + "for two operations on purpose, read it into a variable first",
        )

        b.emit()
        self.dyn()->poison_only(n)
        return true
    }

    fn type_assign(self, n: *AssignOperatorExpr, expected: *Type?) -> *Type? {
        var k = n->op_token.kind
        // The left side is written: a split subscript there takes its place
        // form, and so does the container of one it reaches.
        if k != TokenKind::OpColon {
            self.dyn()->mark_subscript_use(n->lhs, SUB_WRITE)
        }

        // A plain `=` statement whose whole left side is a subscript
        // (StmtTyping marked it STORE) offers its right side to the
        // subscript's typing: a setter takes it as an argument.
        var store: *SubscriptExpr? = null
        if k == TokenKind::OpEqual {
            store = subscript_of(n->lhs)
            if store != &null && store->place_ctx != SUB_STORE {
                store = &null
            }
        }

        var unsafe *outer_value = self.dyn()->store_value
        if store != &null {
            self.dyn()->store_value = n->rhs
        }

        var lt: *Type? = self.dyn()->type_of(n->lhs, &null)
        self.dyn()->store_value = outer_value
        // The setter ran overload resolution over the index and the value:
        // the right side is typed and converted as its argument, and the
        // statement is the call, with no value of its own.
        if store != &null && !store->is_poisoned() && setter_store_target(n) != &null {
            if self.dyn()->propagate(n, n->lhs) || self.dyn()->propagate(n, n->rhs) {
                return &null
            }

            n->value_category = Expr::ValueCategory::RValue
            return self.dyn()->tu.builtin(BuiltinKind::Void)
        }

        if self.dyn()->propagate(n, n->lhs) || lt == &null {
            // A left side whose type is unknown (a dependent `res[i]`) must
            // not leave the right side unvisited: a brace initializer there
            // would reach codegen untyped.
            // A bare `&null` has no pointer type to take from the unknown
            // left side: left untyped it goes out as `nullptr`, which
            // converts to the member's pointer in each instance. Typed
            // against nothing it would be SC076E.
            var nl: *NullLiteralExpr? = dyn_cast_if_present<NullLiteralExpr>(
                self.dyn()->tu.strip_parens(n->rhs),
            )

            if nl != &null && nl->is_ref {
                self.dyn()->mark_unknown(n->rhs)
            } else {
                self.dyn()->type_of(n->rhs, &null)
            }

            return &null
        }

        // The assigned-to object, not the reference naming it: `v.at(i) = 5`
        // assigns an `i32`. The lvalue test below still reads the NODE's
        // category, which _default_category already set to LValue for a `T&`
        // result, so the reference stays assignable.
        lt = self.dyn()->tu.as_value(lt)

        if !self.dyn()->is_lvalue(n->lhs) {
            // `f[i] = x`: the error names the lane vector the temporary is.
            var msg  = "left side of assignment is not assignable"
            var *ls? = subscript_of(n->lhs)
            var *lv? = if (ls != &null) => (as_lane(ls->base->type_)) else => &null
            if lv != &null {
                msg = f"cannot assign to a lane of a temporary '{lv->spelling()}'"
            }

            // NameResolution rewrote the statement form (TupleAssignDesugar),
            // so a tuple of places left here is one used as a value.
            if k == TokenKind::OpEqual
                && isa_and_present<TupleLiteralExpr>(
                    self.dyn()->tu.strip_parens(n->lhs),
                ) {
                msg = "a tuple of places is assigned only by a statement of its own, which has no value"
            }

            self.dyn()->fail(n, DiagID::SC071E, msg)

            self.dyn()->type_of(n->rhs, &null)
            return &null
        }

        // A record's own `op +=` decides for itself (its `const self`, or
        // not); every other write to a const place stops here.
        if k == TokenKind::OpEqual
            || self.dyn()->tu.kind_of(lt) != BuiltinKind::COUNT
            || self.dyn()->tu.pointee(lt) != &null {
            var verb = "update"
            if k == TokenKind::OpEqual {
                verb = "assign to"
            }

            if self._reject_const_write(n, n->lhs, verb.copy()) {
                // The right side is still typed (a brace initializer must
                // not reach codegen untyped), against the place's type;
                // a bare `null` there has no target to take a type from and
                // would add SC076E to the one real error.
                if isa_and_present<NullLiteralExpr>(
                    self.dyn()->tu.strip_parens(n->rhs),
                ) {
                    self.dyn()->mark_unknown(n->rhs)
                } else {
                    self.dyn()->type_of(n->rhs, lt)
                }

                return &null
            }
        }

        if k == TokenKind::OpEqual {
            var *lc? = canon_unqual(lt)
            if lc != &null && isa_and_present<FixedArrayType>(lc) && !self._ctor_field_write(n) {
                self.dyn()->type_of(n->rhs, lt)
                var rv: *Expr? = self.dyn()->tu.strip_parens(n->rhs)
                if runtime_array_of(lc) != &null && rv != &null && !rv->is_poisoned() {
                    // a runtime array is no value: its copy rule (SC083E),
                    // not the fixed array's assignment one
                    self.dyn()->reject_runtime_array_copy(unwrap!(rv), lt, &null, true)
                    n->poison()
                    return &null
                }

                self.dyn()->fail(
                    n,
                    DiagID::SC071E,
                    "an array is not assignable; assign its elements, or go through a slice",
                )

                return &null
            }

            var ad: *Decl? = self._assigned_decl(n->lhs)
            self.dyn()->push_null_target(n->rhs, decl_written_type(ad), ad)
            self.dyn()->type_of(n->rhs, lt)
            self.dyn()->pop_null_target()
            // `h = second`: the place's fn type picks the instance before
            // propagate refuses an untyped callable.
            self.dyn()->callable_for_target(n->rhs, lt)
            var typed = !self.dyn()->propagate(n, n->rhs)
            var ok    = typed
            if ok
                && self.dyn()->reject_slice_literal(
                    n->rhs,
                    "assigned to a slice",
                    lt,
                    true,
                    n->range.start,
                ) {
                self.dyn()->poison_only(n)
                ok = false
            }

            if ok && !self.dyn()->check_convertible(n->rhs, lt) {
                self.dyn()->poison_only(n)
                ok = false
            }

            if ok && self._reject_atomic_self_update(n) {
                ok = false
            }

            // The value SETS the place's state (Compiler/Spec/Nullables.md#definitions-and-conditions),
            // a refused one too, so no earlier `= null` outlives the write.
            // only after check_convertible: it reads the right side, and the
            // write kills facts that read may need (`o = o.inner`).
            // a right side only the instance types is not tracked: the place
            // keeps its state, `: type` bodies narrow through such writes
            if typed {
                self.dyn()->flow.assign(n->lhs, n->rhs, n->range)
            }

            if !ok {
                return &null
            }

            n->value_category = Expr::ValueCategory::LValue
            return lt
        }

        // compound: `a += b` reads both values (Compiler/Spec/Nullables.md#narrowed-reads); a narrowed
        // `a` is written through, so it stays proven.
        if self.dyn()->tu.nullable_inner(lt) != &null {
            var nl = self.dyn()->read_value(n->lhs)
            if nl == &null {
                self.dyn()->poison_only(n)
                self.dyn()->type_of(n->rhs, &null)
                return &null
            }

            lt = self.dyn()->tu.as_value(nl)
        }

        // compound: the underlying binary op's rules, converting the RIGHT
        // operand only (§6).
        var base = OperatorFacts::compound_base(k)
        // A `byte` shift count is an integer of its own type, not a byte.
        var *count_hint? = lt
        if self._is_shift(base)
            && self.dyn()->tu.is_builtin(
                self.dyn()->tu.as_value(lt),
                BuiltinKind::Byte,
            ) {
            count_hint = &null
        }

        var rt: *Type? = self.dyn()->type_of(n->rhs, count_hint)
        if rt == &null && self.dyn()->reject_type_value(n->rhs) {
            self.dyn()->poison_only(n)
            return &null
        }

        if self.dyn()->propagate(n, n->rhs) {
            return &null
        }

        if rt == &null {
            return &null
        }

        rt = self.dyn()->tu.as_value(rt)
        if self.dyn()->tu.nullable_inner(rt) != &null {
            var nr = self.dyn()->read_value(n->rhs)
            if nr == &null {
                self.dyn()->poison_only(n)
                return &null
            }

            rt = self.dyn()->tu.as_value(nr)
        }

        // `p += n` / `p -= n`: the binary rule's pointer offset, written
        // back (_type_pointer_op). Ahead of the deferral for the same reason.
        if self.dyn()->tu.pointee(lt) != &null
            && (base == TokenKind::OpPlus || base == TokenKind::OpMinus)
            && self.dyn()->tu.is_integer(rt) {
            if self.dyn()->tu.is_void(self.dyn()->tu.pointee(lt)) {
                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    f"pointer arithmetic moves in units of the pointee, and '{self.dyn()->tu.str(lt)}' points to void; cast it to a typed pointer first",
                )

                return &null
            }

            n->value_category = Expr::ValueCategory::LValue
            return lt
        }

        // A bounded parameter on the left binds through its bounds, as in
        // the binary case; any other dependent operand defers.
        if (self._is_dependent(lt) || self._is_dependent(rt)) && !self._bounded(lt) {
            var cg: *Decl? = self.dyn()->tu.op_checked_head(lt)
            if cg == &null {
                self.dyn()->mark_unknown(n)
                return &null
            }

            self.dyn()->needs_bound(
                n,
                unwrap!(cg),
                false,
                self._compound_msg(n, lt, base),
            )

            return &null
        }

        // `v += w`: the binary lane rule of the base operator, written back.
        var base_tok = n->op_token
        base_tok.kind = base
        var lane = LaneOps(self.dyn()->sc, &self.dyn()->tu).binary(
            n,
            base_tok,
            n->lhs,
            n->rhs,
            lt,
            unwrap!(rt),
        )

        if lane.claimed {
            if lane.result == &null {
                self.dyn()->poison_only(n)
                return &null
            }

            if lane.scalar_count != &null {
                self._shift_count(n, n->rhs, unwrap!(lane.scalar_count))
                if n->is_poisoned() {
                    return &null
                }
            }

            n->value_category = Expr::ValueCategory::LValue
            return lt
        }

        var l_rec = self.dyn()->tu.kind_of(lt) == BuiltinKind::COUNT
        var r_rec = self.dyn()->tu.kind_of(rt) == BuiltinKind::COUNT
        if l_rec || r_rec {
            var *t? = self._type_compound(n, k, base, lt, rt)
            if t != &null || n->is_poisoned() || n->is_instantiation_dependent() {
                return t
            }

            // Primitive left, record right, nothing declared: the builtin
            // checks below say what is wrong with it.
        }

        if self._is_shift(base) {
            var is_byte = self.dyn()->tu.is_builtin(
                self.dyn()->tu.as_value(lt),
                BuiltinKind::Byte,
            )

            if !(self.dyn()->tu.is_integer(lt) || is_byte) || !self.dyn()->tu.is_integer(rt) {
                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    "shift-assignment operands must be integers",
                )

                return &null
            }

            n->no_wrap = self._shift_count(n, n->rhs, lt)
            if n->is_poisoned() {
                return &null
            }
        } else if self._is_bitwise(base) {
            var ok = self.dyn()->tu.is_integer(lt) && self.dyn()->tu.is_integer(rt)
                || self.dyn()->tu.is_bool(lt) && self.dyn()->tu.is_bool(rt)
                || self.dyn()->tu.is_builtin(lt, BuiltinKind::Byte)
                    && self.dyn()->tu.is_builtin(rt, BuiltinKind::Byte)
            if !ok {
                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    f"bitwise assignment is not defined for '{self.dyn()->tu.str(lt)}' and '{self.dyn()->tu.str(rt)}'",
                )

                return &null
            }

            if !self.dyn()->check_convertible(n->rhs, lt) {
                self.dyn()->poison_only(n)
                return &null
            }
        } else {
            if !self.dyn()->tu.is_numeric(lt) || !self.dyn()->tu.is_numeric(unwrap!(rt)) {
                self.dyn()->fail(
                    n,
                    DiagID::SC067E,
                    f"arithmetic assignment is not defined for '{self.dyn()->tu.str(lt)}' and '{self.dyn()->tu.str(rt)}'",
                )

                return &null
            }

            if self._refuse_float_operand(
                n,
                n->op_token,
                base,
                n->lhs,
                lt,
                n->rhs,
                rt,
            ) {
                return &null
            }

            if !self.dyn()->check_convertible(n->rhs, lt) {
                self.dyn()->poison_only(n)
                return &null
            }
        }

        n->value_category = Expr::ValueCategory::LValue
        return lt
    }

    /// `a += b` with a record on either side. ONE definition per pair: the
    /// type's `op +=` if it declares one, else its `op +` with `a = a + b`
    /// semantics (OperatorLowering renders either from resolved_op). Both
    /// applying is the rule broken across scopes. An imported C++ type gets
    /// exactly what C++ declares. The expression is a statement: void.
    ///
    /// Returns null with the node untouched when nothing at all applies and
    /// the left side is primitive, so the builtin checks report it.
    /// `a += b` on a bounds-checked parameter: granted by an `op +=`
    /// requirement, or derived from an `op +` one.
    priv fn _compound_msg(self, n: *AssignOperatorExpr, lt: *Type, base: TokenKind) -> string {
        var sym  = self.dyn()->sc->ctx->get_spelling(n->op_token)
        var bsym = token_kind_to_readable_string(base)
        return f"'{sym}' on '{self.dyn()->tu.head_spelling(lt)}' needs a bound that declares 'op {sym}' or 'op {bsym}'"
    }

    priv fn _type_compound(self,
                           n:    *AssignOperatorExpr,
                           k:    TokenKind,
                           base: TokenKind,
                           lt:   *Type?,
                           rt:   *Type?) -> *Type? {
        var l_rec   = self.dyn()->tu.kind_of(lt) == BuiltinKind::COUNT
        var foreign = l_rec && decl_is_imported(self.dyn()->tu.record_decl(lt))

        var c_cands: [*Decl]
        var c_frees: [*Decl]
        var b_cands: [*Decl]
        var b_frees: [*Decl]
        self._gather(
            DeclName::op_name(k, TokenKind::TkUnknown),
            lt,
            rt,
            -1,
            &c_cands,
            &c_frees,
        )

        if !foreign {
            self._gather(
                DeclName::op_name(base, TokenKind::TkUnknown),
                lt,
                rt,
                -1,
                &b_cands,
                &b_frees,
            )
        }

        var has_c = c_cands.size() > 0 || c_frees.size() > 0
        var has_b = b_cands.size() > 0 || b_frees.size() > 0

        if has_c && has_b {
            var bsp = self.dyn()->sc->ctx->get_spelling(n->op_token)
            self.dyn()->sc->diag->report(
                DiagID::SC035E,
                n->range.start,
                f"both an 'op {bsp}' and its base operator apply to '{self.dyn()->tu.str(lt)}'; a type declares one and the other is derived from it",
            ).first(n->range)->emit()
            n->poison()
            return &null
        }

        if !(has_c || has_b) {
            if self._bounded(lt) {
                // Nothing in the bounds: an error on a bounds-checked
                // parameter (D0), else deferred as before.
                var cg: *Decl? = self.dyn()->tu.op_checked_head(lt)
                if cg == &null {
                    self.dyn()->mark_unknown(n)
                    return &null
                }

                self.dyn()->needs_bound(
                    n,
                    unwrap!(cg),
                    true,
                    self._compound_msg(n, unwrap!(lt), base),
                )

                return &null
            }

            if !l_rec {
                return &null
            }

            self.dyn()->fail(
                n,
                DiagID::SC066E,
                f"no operator '{self.dyn()->sc->ctx->get_spelling(n->op_token)}' on '{self.dyn()->tu.str(lt)}'",
            )

            return &null
        }

        var found         = false
        var args: [*Expr]
        args.push(n->rhs)
        var rk = if (has_c) => (k) else => base
        var *ut? = self.resolve_user_op(
            n,
            rk,
            TokenKind::TkUnknown,
            n->lhs,
            lt,
            rt,
            args,
            -1,
            self._label(n->op_token),
            &found,
        )

        if n->is_poisoned() || n->is_instantiation_dependent() {
            return &null
        }

        if has_b {
            // `a = a + b`: the sum must be assignable to a. The rule is `=`'s
            // (an implicit conversion); a converting constructor is not one.
            if ut != &null
                && self.dyn()->conv.implicit(
                    self.dyn()->tu.as_value(ut),
                    canon_unqual(lt),
                ) == ImplicitRank::None {
                self.dyn()->fail(
                    n,
                    DiagID::SC072E,
                    f"'op {self.dyn()->sc->ctx->get_spelling(n->op_token)}' derived from the base operator would assign a '{self.dyn()->tu.str(ut)}' to a '{self.dyn()->tu.str(lt)}'",
                )

                return &null
            }
        }

        n->value_category = Expr::ValueCategory::RValue
        return self.dyn()->tu.builtin(BuiltinKind::Void)
    }
}
