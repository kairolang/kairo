/// --- The Kairo Project -------------------------- Sema/Type/Control.k --- ///
///
/// Every expression kind that is neither an operator, a call, a
/// member access, a cast nor a literal: value-producing control
/// flow, closures, initializers, and the keyword unaries that
/// desugar through lang items.
///
///   \detail
///     Branch joins (if / match / try) use Conversion::join: identical or
///     one-way-W or Never on one side; anything else is an error at the arm
///     that broke it, naming both types.
///
///     A closure is typed as its function-pointer canonical. Parameters must
///     be annotated (the docs say so); the return type is declared or inferred
///     from the body through the same frame machinery a function uses.
///
///     An enum variant construction (`Shape::Rect { w: 1, h: 2 }`,
///     `Opt<i32>::Some { .. }`, `.Rect { .. }`, `.Empty`, and an ADT variant
///     without a payload named as a value) is checked against the
///     variant's own payload. X records what it found, the node's
///     `variant_decl` and each field's `field_decl`, and builds nothing:
///     VariantInitLowering makes the node. `.V` takes its enum from the
///     expected type, as a `.V` pattern takes it from the scrutinee; as a call
///     argument it waits, like an untyped literal, for the parameter overload
///     resolution picks (dotted_variant_shape).
///
///     Lang-item desugars (`a..b` -> Range, `await` -> Future<T>, `spawn`)
///     are typed against the lang record and error when the item is unbound:
///     that is the "error at USE" the SemaContext header promises.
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
ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::InstantiationRegistry::ConformanceRow
import AST::Context::SymbolTable::DeclName
import AST::ExprFacts::{
    callee_decl,
    construction_of,
    expr_instance_typed,
    generic_closure_of,
    given_value,
    strip_parens,
    subscript_of,
    value_arms_of,
}
import AST::Kind::DeclKind::to_string
import AST::Kind::ExprKind::to_string
import AST::Kind::PatternKind::{
    PatternKind,
    to_string,
}
import AST::LangItems::{
    LangAttrs,
    WellKnownType,
    to_string,
}
import AST::Node::Base::{
    AstPattern,
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BuiltinKind,
    BuiltinType,
    RecordType,
    canon_unqual,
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
    EnumDecl,
    EnumVariantDecl,
    FieldDecl,
    FnModifier,
    FunctionDecl,
    GenericParamDecl,
    ParamDecl,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    ListLiteralExpr,
    TupleLiteralExpr,
    UnaryOperatorExpr,
}
import AST::Node::Patterns::{
    AlternationPattern,
    ConstructorPattern,
    LiteralPattern,
    UnresolvedConstructorPattern,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    NullLiteralExpr,
}
import AST::Node::Statements::{
    ExpressionStmt,
    MatchCase,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    ChainType,
    FixedArrayType,
    TypeOfType,
}
import AST::ParamMode::ParamMode
import AST::Visitor::ASTWriter::ListBuilder
import AST::Visitor::RecursiveASTVisitor::named_call_arg_value
import Codegen::Spell::Spell::Speller
import Diagnostic::Code::DiagCode
import Diagnostic::NoteText::declared_here
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::CaptureAnalysis::FreeVarScan
import Sema::Check::Conformance::ConformanceChecking
import Sema::Check::EffectPropagation::canonical_set
import Sema::Check::PatternSpace::PatternSpace
import Sema::Resolve::NameLookup::NameLookup
import Sema::Type::LaneRules::LaneOps
import Sema::Type::NullnessFlow::{
    NULL_READ_REFUSED,
    NullEnv,
    NullFact,
    NullFall,
    Nullness,
    null_env_copy,
    null_literal_of,
}
import Sema::Type::OverloadResolution::{
    ArgInfo,
    LitKind,
    literals_kind,
    number_leaves,
    number_operator,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::ValueCopy::FieldCopy
import Sema::Type::VariadicEnum::VariadicEnum
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// How the values of braces were typed while their head was inferred, by index.
struct HeadValues {
    /// The head is inferred.
    var seed: bool = false
    /// Typed for no field.
    var apart: [usize]
    /// ExprTyper::field_copies of the values.
    var copies: [FieldCopy]
    /// Left until the head is known, though a later value is typed already.
    var late: [usize]
}

// TODO(DUCK-GENERIC): T uses _enum_of, _head_decl, check_convertible, conv, ded_scratch, denoted_type, discr_enum, dispatch_stmt, fail, flow, frame_inferred_return, is_untyped_literal, ... (33). Stage 0 was duck-typed; bound it or keep `: type`.
pub class <T: type> ControlTyping {
    @move
    fn ControlTyping(self, other: Self) = default
    fn ControlTyping(self) = default
    priv inline fn dyn(self) -> unsafe *T {
        return unsafe ((&self) as *T)
    }

    /// # joins

    /// Join `t` into `acc`; on failure diagnose at `at` and return false.
    priv fn _join_into(self, acc: *(*Type?), t: *Type?, at: *Expr, const what: string) -> bool {
        // An untyped arm naming a method, an overload set or a type is no
        // value: unreported, the construct is left unknown and its variable
        // reaches codegen with no type.
        if t == &null {
            return !self.dyn()->reject_non_value(at, *acc)
        }

        // An arm is a value: an imported `T&`/`T&&` arm (an element accessor
        // beside a `T` arm) joins as the T it refers to, as a tuple element's
        // reference does; the reference type itself never unifies with T.
        var *cu? = canon_unqual(t)
        if cu != &null && (isa<CXXLValueRefType>(cu) || isa<CXXRValueRefType>(cu)) {
            t = self.dyn()->tu.as_value(cu)
        }

        var j = self.dyn()->conv.join(*acc, t)
        if j == &null {
            self.dyn()->sc->diag->report(
                DiagID::SC039E,
                at->range.start,
                f"{what} has type '{self.dyn()->tu.str(t)}', which does not unify with the earlier '{self.dyn()->tu.str(*acc)}'",
            ).first(at->range)->note(
                at->range.start,
                "every branch of a value-producing construct must convert to one type",
            )->emit()
            return false
        }

        *acc = j
        return true
    }

    fn require_bool(self, e: *Expr, const what: string) -> bool {
        var t: *Type? = self.dyn()->type_of(
            e,
            self.dyn()->tu.builtin(BuiltinKind::Bool),
        )

        if t == &null {
            // `T()` is no `bool` either: no fix-it.
            var *bt? = self.dyn()->tu.builtin(BuiltinKind::Bool)
            return !self.dyn()->reject_callable_value(e, bt)
                && !self.dyn()->reject_type_value(e, false)
                && !e->is_poisoned()
        }

        if self.dyn()->tu.is_bool(t) {
            return true
        }

        // A C++ `bool&` (`flags[i]` on an `array<bool, N>`) is read as the
        // bool it refers to, as `!`, `&&` and C++ itself read it.
        var cu: *Type? = canon_unqual(t)
        if cu != &null
            && (isa_and_present<CXXLValueRefType>(cu) || isa_and_present<CXXRValueRefType>(cu))
            && self.dyn()->tu.is_bool(self.dyn()->tu.as_value(cu)) {
            return true
        }

        // A `bool?` place as the condition reads its value (Compiler/Spec/Nullables.md#narrowed-reads).
        if self.dyn()->tu.is_bool(self.dyn()->tu.strip_nullable(t)) {
            t = self.dyn()->read_value(e)
            if t == &null {
                return false
            }

            if self.dyn()->tu.is_bool(t) {
                return true
            }
        }

        if self.dyn()->uncalled_fn(e, self.dyn()->tu.builtin(BuiltinKind::Bool)) {
            return false
        }

        // A lane comparison read as a condition.
        if !e->is_poisoned() && LaneOps(self.dyn()->sc, &self.dyn()->tu).mask_condition(e, t) {
            return false
        }

        // A C++ class with `operator bool`: C++ converts it in a condition,
        // Kairo does not (control-flow: the condition must be bool), but the
        // cast reaches it, explicit or not: say so, with the edit.
        var ts             = self.dyn()->tu.str(t)
        var tv:     *Type? = self.dyn()->tu.as_value(t)
        var bool_t: *Type? = self.dyn()->tu.builtin(BuiltinKind::Bool)
        if (!e->is_poisoned())
            && self.dyn()->conv.cxx_conversion_op(
                unwrap!(tv),
                unwrap!(bool_t),
                true,
            ) != &null {
            var b = self.dyn()->sc->diag->report(
                DiagID::SC084E,
                e->range.start,
                f"{what} must be 'bool', not '{ts}'",
            )

            b.first(e->range)
            b.insert(
                e->range.end,
                " as bool",
                "convert through the C++ class operator bool",
            )

            b.emit()
            e->poison()
            return false
        }

        self.dyn()->fail_needing_bool(
            e,
            DiagID::SC084E,
            f"{what} must be 'bool', not '{ts}'",
            e,
        )

        return false
    }

    /// # if / match / try as expressions

    /// Type one arm of a value `if`, `match` or `try`. `bare` gains what a
    /// cast arm is without its cast when the slot would take that as it is
    /// (CastTyping::_lint_widening), else null: lint_arm_casts reads it.
    priv fn _type_arm(self, e: *Expr, expected: *Type?, @inout bare: [*Type?]) -> *Type? {
        var outer: *Expr? = self.dyn()->arm
        var want:  *Expr? = self.dyn()->tu.strip_parens(e)
        self.dyn()->arm      = want
        self.dyn()->arm_bare = &null
        var t:     *Type? = self.dyn()->type_of(e, expected)
        var found: *Type? = self.dyn()->arm_bare
        bare.push(found)
        self.dyn()->arm      = outer
        self.dyn()->arm_bare = &null
        if t != &null && self.dyn()->tu.is_never(t) { // this arm leaves no value and no state.
            self.dyn()->flow.diverge()
        }

        return t
    }

    /// The redundant-cast lint for the arms of a value construct, `types`
    /// their types and `acc` the join. The arms unify with each other
    /// before the slot sees them, so `if a => (c as *Base) else => s` needs
    /// its cast even into a `*Base`: a cast is redundant only when the arms
    /// join to `acc` without it, and without the ones already reported.
    priv fn _lint_arm_casts(self, arms: *[*Expr?], types: *[*Type?], bare: *[*Type?], acc: *Type?) {
        var cur = types->copy()
        for var i: usize = 0; i < bare->size(); ++i {
            var src: *Type? = (*bare)[i]
            if src == &null {
                continue
            }

            cur[i] = src
            var j:   *Type? = null
            var same        = true
            for var k: usize = 0; same && k < cur.size(); ++k {
                if cur[k] != &null {
                    var v: *Type? = self.dyn()->tu.as_value(cur[k])
                    j    = self.dyn()->conv.join(j, v)
                    same = j != &null
                }
            }

            if !same || j != acc {
                cur[i] = (*types)[i]
                continue
            }

            var e: *Expr? = self.dyn()->tu.strip_parens((*arms)[i])
            var c: *Expressions::TypeCastExpr? = dyn_cast_if_present<Expressions::TypeCastExpr>(
                e,
            )

            if c != &null {
                self.dyn()->_lint_redundant(unwrap!(c), unwrap!(src), c->type_)
            }
        }
    }

    /// A bare `&null` arm with nothing to take its pointer type from: no
    /// expected type, and every arm before it still instantiation-dependent
    /// (`f(if c => (dep_list[i]) else => &null)` in a generic class). It goes
    /// out as `nullptr`, which converts to whichever pointer the other arm
    /// is, so it is left untyped as `_type_args_dependent` does
    /// for a bare `&null` argument, rather than SC076E "cannot infer".
    priv fn _dependent_null_arm(self,
                                e:        *Expr,
                                expected: *Type?,
                                acc:      *Type?,
                                dep_seen: bool) -> bool {
        if !dep_seen || expected != &null || acc != &null {
            return false
        }

        var nl: *NullLiteralExpr? = dyn_cast_if_present<NullLiteralExpr>(
            self.dyn()->tu.strip_parens(e),
        )

        if nl == &null || !nl->is_ref {
            return false
        }

        self.dyn()->mark_unknown(e)
        return true
    }

    /// Each arm is typed under its condition's true set, the next
    /// condition under the false sets before it (Compiler/Spec/Nullables.md#definitions-and-conditions); after
    /// the expression, the join of every arm's end.
    fn type_if_expr(self, n: *Expressions::IfExpr, expected: *Type?) -> *Type? {
        self.require_bool(n->condition, "the 'if' condition")
        var c           = self.dyn()->flow.cond_of(n->condition)
        var acc: *Type? = null
        var ok          = true
        self.dyn()->flow.env = null_env_copy(c.t)
        var arms: [*Expr?]
        value_arms_of(n, &arms)
        var down:  *Type?   = self._literal_arms_type(&arms, expected)
        var bare:  [*Type?]
        var types: [*Type?]
        var *t?             = self._arm_value(n->then_expr, down, &bare)
        types.push(t)
        var dep_seen = t == &null && !n->then_expr->is_poisoned()
        var out      = null_env_copy(self.dyn()->flow.env)
        var rest     = null_env_copy(c.f)
        ok = self._join_into(&acc, t, n->then_expr, "the 'if' branch") && ok
        for var i: usize = 0; i < n->else_ifs.size(); ++i {
            var *arm = n->else_ifs.get(i)
            self.dyn()->flow.env = null_env_copy(rest)
            self.require_bool(arm->condition, "the 'else if' condition")
            var ac = self.dyn()->flow.cond_of(arm->condition)
            self.dyn()->flow.env = null_env_copy(ac.t)
            var at: *Type? = null
            if self._dependent_null_arm(arm->body, expected, acc, dep_seen) {
                dep_seen = true
                bare.push(&null)
            } else {
                at = self._arm_value(
                    arm->body,
                    if (down != &null) => (down) else => acc,
                    &bare,
                )
            }

            types.push(at)
            if at == &null && !arm->body->is_poisoned() {
                dep_seen = true
            }

            var arm_end = null_env_copy(self.dyn()->flow.env)
            out  = self.dyn()->flow.join(&out, &arm_end)
            rest = null_env_copy(ac.f)
            ok = self._join_into(&acc, at, arm->body, "this 'else if' branch") && ok
        }

        self.dyn()->flow.env = null_env_copy(rest)
        var et: *Type? = null
        if !self._dependent_null_arm(n->else_expr, expected, acc, dep_seen) {
            et = self._arm_value(
                n->else_expr,
                if (down != &null) => (down) else => acc,
                &bare,
            )
        } else {
            bare.push(&null)
        }

        types.push(et)
        var else_end = null_env_copy(self.dyn()->flow.env)
        self.dyn()->flow.env = self.dyn()->flow.join(&out, &else_end)
        ok = self._join_into(&acc, et, n->else_expr, "the 'else' branch") && ok
        if !ok {
            self.dyn()->poison_only(n)
            return &null
        }

        if acc == &null {
            self.dyn()->mark_unknown(n)
            return &null
        }

        if self._refuse_null_arms(&arms, acc, expected) {
            self.dyn()->poison_only(n)
            return &null
        }

        self._lint_arm_casts(&arms, &types, &bare, acc)
        // every branch must actually convert to the join.
        self.dyn()->check_convertible(n->then_expr, acc)
        for var i: usize = 0; i < n->else_ifs.size(); ++i {
            self.dyn()->check_convertible(n->else_ifs.get(i)->body, acc)
        }

        self.dyn()->check_convertible(n->else_expr, acc)
        return acc
    }

    /// A value-producing `if` or `match` whose context wants a non-null
    /// value (`expected`) and whose arms joined to a nullable: an arm that
    /// reads a place known to be null is refused as any other read of it is
    /// (SC265E), instead of a conversion error at the whole expression. True
    /// when one was refused.
    priv fn _refuse_null_arms(self, arms: *[*Expr?], acc: *Type?, expected: *Type?) -> bool {
        if expected == &null
            || acc == &null
            || self.dyn()->tu.nullable_inner(expected) != &null
            || self.dyn()->tu.nullable_inner(acc) == &null {
            return false
        }

        var refused = false
        for var i: usize = 0; i < arms->size(); ++i {
            var *a? = (*arms)[i]
            if a != &null && self.dyn()->flow.read_value(unwrap!(a), true, true) == NULL_READ_REFUSED {
                refused = true
            }
        }

        return refused
    }

    /// The type every value arm (`if`, `match`, `try`/`catch`) takes when
    /// each one is an untyped number literal: they join as two literal
    /// operands do (OverloadResolution::literal_join), so `if c => 1.0 else
    /// => 1e400` is f80 and `if c => 1 else => 2.5` f64, whichever arm comes
    /// first. `expected` wins when there is one. Null when any arm is
    /// something else (a block arm is null here) or the literals have no
    /// such type; then the first arm's type is the others' expected type.
    priv fn _literal_arms_type(self, arms: *[*Expr?], expected: *Type?) -> *Type? {
        if expected != &null {
            return expected
        }

        var k = literals_kind(&self.dyn()->ovl, arms)
        return if (k == BuiltinKind::COUNT) => &null else => self.dyn()->tu.builtin(k)
    }

    /// An arm of a value-producing `if`: a nullable place its condition
    /// proved is its value (`if a? => a else 0` is an `i32`, the `??`
    /// expansion of Compiler/Spec/Nullables.md#coalesce); one not proven stays the nullable,
    /// which the join may well want.
    priv fn _arm_value(self, e: *Expr, expected: *Type?, @inout bare: [*Type?]) -> *Type? {
        return self.dyn()->value_if_proven(
            e,
            self._type_arm(e, expected, &bare),
        )
    }

    /// # match on a nullable (Compiler/Spec/Nullables.md#match)

    /// `p` is the `null` literal pattern.
    priv fn _null_pattern(self, p: *AstPattern?) -> bool {
        if p == &null || p->kind != PatternKind::LiteralPattern {
            return false
        }

        return null_literal_of(cast<LiteralPattern>(p)->value) != &null
    }

    /// `p` is, or has as an alternative, the `null` literal pattern.
    priv fn _has_null_pattern(self, p: *AstPattern?) -> bool {
        if self._null_pattern(p) {
            return true
        }

        if p == &null || p->kind != PatternKind::AlternationPattern {
            return false
        }

        var *a = cast<AlternationPattern>(p)
        for var i: usize = 0; i < a->alternatives.size(); ++i {
            if self._has_null_pattern(a->alternatives[i]) {
                return true
            }
        }

        return false
    }

    /// `mc` is `case null` alone and unguarded: the one form of the arm
    /// that answers null.
    priv fn _lone_null_arm(self, mc: *MatchCase) -> bool {
        return !mc->is_default
            && mc->patterns.size() == 1
            && self._null_pattern(mc->patterns[0])
            && mc->guard == &null
    }

    priv fn _arm_has_null(self, mc: *MatchCase) -> bool {
        for var j: usize = 0; j < mc->patterns.size(); ++j {
            if self._has_null_pattern(mc->patterns[j]) {
                return true
            }
        }

        return false
    }

    /// The `null_arm` of a match on `st`: whether its first arm is `case
    /// null`, alone and unguarded, so every later arm, `default` included,
    /// matches only a value. A match on a `T?` that does not answer null
    /// first is an error (Compiler/Spec/Nullables.md#match): with a fix-it inserting
    /// the arm when the match has none (statement form; an expression arm
    /// needs a value the fix-it cannot invent), else a note at the
    /// `case null` that is out of place. The scrutinee is then poisoned, so
    /// the pattern checks after typing do not judge a match whose arms were
    /// typed for a shape it does not have.
    fn match_null_first(self,
                        scrutinee: *Expr,
                        cases:     *FrozenList<MatchCase>,
                        st:        *Type?,
                        at:        SourceRange,
                        stmt_form: bool) -> bool {
        if st == &null {
            return false
        }

        var nt: *Type? = self.dyn()->tu.as_value(st)
        if self.dyn()->tu.nullable_inner(nt) == &null {
            return false
        }

        if cases->size() == 0 {
            return false
        }

        var *first = cases->get(0)
        if self._lone_null_arm(first) {
            return true
        }

        var ts = self.dyn()->tu.str(nt)
        var b = self.dyn()->sc->diag->report(
            DiagID::SC254E,
            at.start,
            f"a match on '{ts}' must answer null first",
        )

        b.first(scrutinee->range)
        var late: usize = cases->size()
        for var i: usize = 0; i < cases->size(); ++i {
            if self._arm_has_null(cases->get(i)) {
                late = i
                break
            }
        }

        if late == 0 && first->guard != &null {
            b.note(
                unwrap!(first->guard)->range.start,
                "'case null' takes no 'where' guard: null is answered once, by the first arm",
            )
        } else if late == 0 {
            b.note(
                first->range.start,
                "write 'case null' as an arm of its own: every arm after it matches only a value",
            )
        } else if late < cases->size() {
            b.note(
                cases->get(late)->range.start,
                "move this arm to the top: every arm after the first matches only a value",
            )
        } else if stmt_form {
            var lc  = self.dyn()->sc->ctx->sm->get_line_col(first->range.start)
            var pad = ""
            for var c: u32 = 1; c < lc.column; ++c {
                pad = pad + " "
            }

            b.insert(
                first->range.start,
                "case null { }\n" + pad,
                "answer null in the first arm",
            )
        } else {
            b.note(
                first->range.start,
                "add 'case null => <value>' as the first arm",
            )
        }

        b.emit()
        return false
    }

    /// A match on a `T?` place proven non-null here matches its value
    /// (Compiler/Spec/Nullables.md#match): the scrutinee is read as `T`,
    /// marked as any narrowed read is, and the `T` is the column. Returns
    /// `st` untouched when the scrutinee is no proven place, when `T` is
    /// itself nullable (a `case null` there may be `T`'s own null), or when
    /// an arm other than a lone, unguarded first `case null` mentions null:
    /// the rules of a match on `T?` then report it as they would unproven.
    fn match_proven_column(self,
                           scrutinee: *Expr,
                           cases:     *FrozenList<MatchCase>,
                           st:        *Type?) -> *Type? {
        if st == &null {
            return st
        }

        var inner: *Type? = self.dyn()->tu.nullable_inner(
            self.dyn()->tu.as_value(st),
        )

        if inner == &null || self.dyn()->tu.nullable_inner(inner) != &null {
            return st
        }

        for var i: usize = 0; i < cases->size(); ++i {
            var *mc = cases->get(i)
            if self._arm_has_null(mc) && (i > 0 || !self._lone_null_arm(mc)) {
                return st
            }
        }

        return self.dyn()->value_if_proven(scrutinee, st)
    }

    /// The `null_arm` of a match whose scrutinee match_proven_column read
    /// as its `T`: its first arm is `case null`, which is kept in the list
    /// and never reached. PatternChecking and PatternCompilation skip its
    /// row as they skip any null arm's; CoalesceLowering empties it.
    fn match_proven_null_arm(self, cases: *FrozenList<MatchCase>) -> bool {
        return cases->size() > 0 && self._lone_null_arm(cases->get(0))
    }

    /// Arm `i` is the `case null` of a match on a proven place (`st` is
    /// the `T` match_proven_column gave): no path reaches it, so its body
    /// is typed from an unreachable state and adds nothing to the join
    /// after the match, and its pattern is typed against the declared
    /// `decl` (`T?`), as a null arm's is.
    fn match_arm_dropped(self, null_arm: bool, st: *Type?, i: usize) -> bool {
        return null_arm
            && i == 0
            && st != &null
            && self.dyn()->tu.nullable_inner(self.dyn()->tu.as_value(st)) == &null
    }

    /// The match on `st` is on a `T?` and does not answer null first: the
    /// error match_null_first reported. Its scrutinee is poisoned once the
    /// arms are typed.
    fn match_null_missed(self, null_arm: bool, st: *Type?) -> bool {
        return !null_arm
            && st != &null
            && self.dyn()->tu.nullable_inner(self.dyn()->tu.as_value(st)) != &null
    }

    /// Arm `i` of a match on `st` enters: sets the nullness state its body
    /// starts from (out of `entry`) and returns the column its patterns are
    /// typed against. A `T?` scrutinee: the `case null` arm sees the place
    /// Null and matches the `T?`; every other arm sees it NonNull and matches
    /// the unwrapped `T` (`case var v` binds a `T`, `1..=3` is an integer
    /// range). A `case null` after the first arm is an error when `null_arm`
    /// already answered null (unless `T` is itself nullable: then it is
    /// `T`'s own null).
    fn match_arm_enter(self,
                       null_arm:  bool,
                       scrutinee: *Expr,
                       mc:        *MatchCase,
                       i:         usize,
                       st:        *Type?,
                       entry:     *NullEnv) -> *Type? {
        self.dyn()->flow.env = (*entry).copy()
        if st == &null {
            return st
        }

        var nt:    *Type? = self.dyn()->tu.as_value(st)
        var inner: *Type? = self.dyn()->tu.nullable_inner(nt)
        if inner == &null {
            return st
        }

        if self._arm_has_null(mc) {
            if null_arm && i > 0 && self.dyn()->tu.nullable_inner(inner) == &null {
                for var j: usize = 0; j < mc->patterns.size(); ++j {
                    var *p = mc->patterns[j]
                    if !self._has_null_pattern(p) {
                        continue
                    }

                    self.dyn()->sc->diag->report(
                        DiagID::SC254E,
                        p->range.start,
                        f"'null' is answered by the first arm; this arm matches only a '{self.dyn()->tu.str(inner)}' value",
                    ).first(p->range)->emit()
                    p->poison()
                }

                self.dyn()->flow.put_state(
                    &self.dyn()->flow.env,
                    scrutinee,
                    Nullness::NonNull,
                    mc->range,
                )

                return inner
            }

            if i == 0 && null_arm {
                self.dyn()->flow.put_state(
                    &self.dyn()->flow.env,
                    scrutinee,
                    Nullness::Null,
                    mc->range,
                )
            }

            return st
        }

        self.dyn()->flow.put_state(
            &self.dyn()->flow.env,
            scrutinee,
            Nullness::NonNull,
            mc->range,
        )

        return inner
    }

    /// Case `i` of a match on `scrutinee`, its patterns typed: its binders
    /// get their facts, and its guard is typed: bool, and its true set refines
    /// the arm (3.6). Where it is false the match goes on to a later arm, so
    /// what it may write is lost to `entry`, the state those start from. Of
    /// their binders it changes only those of the cases its value may match
    /// too (`fell`).
    fn match_bind(self,
                  scrutinee: *Expr,
                  cases:     *FrozenList<MatchCase>,
                  i:         usize,
                  entry:     *NullEnv,
                  fell:      *[NullFall]) {
        var *mc = cases->get(i)
        for var k: usize = 0; k < fell->size(); ++k {
            var *f = &(*fell)[k]
            var ps = PatternSpace(self.dyn()->sc)
            if ps.cases_may_overlap(cases->get(f->arm), mc) {
                self.dyn()->flow.after_guard(&f->wrote)
            }
        }

        self.dyn()->flow.bind_arm(scrutinee, mc)
        if mc->guard == &null {
            self.dyn()->flow.arm_entered()
            return
        }

        // the binders know what the guards before this one wrote, so a write
        // found from here on is its own
        self.dyn()->flow.match_enter(scrutinee, cases, &self.dyn()->flow.env)
        var since = self.dyn()->flow.wipes()
        self.dyn()->flow.guards += 1
        self.require_bool(unwrap!(mc->guard), "a 'where' guard")
        self.dyn()->flow.guards -= 1
        var ran = null_env_copy(self.dyn()->flow.env)
        self.dyn()->flow.unwipe(&ran, since)
        *entry = self.dyn()->flow.join(entry, &ran)
        var wrote: [NullFact] = self.dyn()->flow.guard_wrote(
            scrutinee,
            cases,
            &ran,
        )

        if wrote.size() > 0 {
            self.dyn()->flow.after_guard(&wrote)
            fell->push(NullFall { arm: i, wrote: wrote.copy() })
            self.dyn()->flow.match_enter(scrutinee, cases, entry)
        }

        self.dyn()->flow.env = self.dyn()->flow.cond_of(unwrap!(mc->guard)).t
        self.dyn()->flow.guard_left(mc)
        self.dyn()->flow.arm_entered()
    }

    /// A scrutinee typed only through a dependent call (`self.dyn()->kind()`
    /// in a duck-generic mixin) has no type here, so its arms were typed
    /// against nothing (a head left unresolved) and PatternChecking,
    /// PatternCompilation and MatchLowering all skipped the match: EmitIR met
    /// a MatchStmt nothing lowered. When an arm names a constant of a
    /// non-dependent enum, that enum is the column: the instance either
    /// yields it or the lowered `==` fails in C++, as the written test would.
    /// Returns `st` untouched when it is known or nothing names an enum.
    fn match_infer_column(self,
                          scrutinee: *Expr?,
                          cases:     *FrozenList<MatchCase>,
                          st:        *Type?) -> *Type? {
        if st != &null {
            return st
        }

        if scrutinee == &null
            || scrutinee->is_poisoned()
            || self.dyn()->reject_non_value(unwrap!(scrutinee))
            || !scrutinee->is_instantiation_dependent() {
            return st
        }

        for var i: usize = 0; i < cases->size(); ++i {
            var *mc = cases->get(i)
            for var j: usize = 0; j < mc->patterns.size(); ++j {
                var *et? = self._enum_head_type(mc->patterns[j])
                if et != &null {
                    scrutinee->type_          = et
                    scrutinee->value_category = Expr::ValueCategory::RValue // ValueCategoryPass ICEs on a typed expr with none.
                    return et
                }
            }
        }

        return st
    }

    priv fn _enum_head_type(self, p: *AstPattern?) -> *Type? {
        if p == &null {
            return &null
        }

        var t: *Type? = null
        match p->kind {
            case PatternKind::AlternationPattern {
                var *a = cast<AlternationPattern>(p)
                for var i: usize = 0; i < a->alternatives.size(); ++i {
                    t = self._enum_head_type(a->alternatives[i])
                    if t != &null {
                        return t
                    }
                }

                return &null
            } case PatternKind::LiteralPattern {
                var *l = cast<LiteralPattern>(p)
                if !is_null_addr(l->value) {
                    t = self.dyn()->type_of(l->value, &null)
                }
            } case PatternKind::ConstructorPattern {
                var *c = cast<ConstructorPattern>(p)
                if !c->is_dotted {
                    t = self.type_head(c->head)
                }
            } case PatternKind::UnresolvedConstructorPattern {
                t = self.type_head(cast<UnresolvedConstructorPattern>(p)->head)
            } default {
                return &null
            }
        }

        if t == &null {
            return &null
        }

        var u: *Type? = canon_unqual(self.dyn()->tu.as_value(t))
        if u == &null || u->is_dependent() || !isa<RecordType>(u) {
            return &null
        }

        if dyn_cast_if_present<EnumDecl>(
            self.dyn()->tu.pattern_of(cast<RecordType>(u)->decl),
        ) == &null {
            return &null
        }

        return u
    }

    fn type_match_expr(self, n: *Expressions::MatchExpr, expected: *Type?) -> *Type? {
        var decl: *Type? = self.dyn()->type_of(n->scrutinee, &null)
        decl = self.match_infer_column(n->scrutinee, &n->cases, decl)
        var st:  *Type? = self.match_proven_column(unwrap!(n->scrutinee), &n->cases, decl)
        var acc: *Type? = null
        var ok          = true
        // As the statement form (StmtTyping::traverse_match_stmt).
        var entry = null_env_copy(self.dyn()->flow.env)
        if st != decl {
            n->null_arm = self.match_proven_null_arm(&n->cases)
        } else {
            n->null_arm = self.match_null_first(
                unwrap!(n->scrutinee),
                &n->cases,
                st,
                n->range,
                false,
            )
        }

        self.dyn()->flow.match_enter(n->scrutinee, &n->cases, &entry)
        var fell:    [NullFall]
        var bad_null            = self.match_null_missed(n->null_arm, st)
        var fl                  = self.dyn()->flow.dead_env()
        var arms:    [*Expr?]
        value_arms_of(n, &arms)
        var down:  *Type?   = self._literal_arms_type(&arms, expected)
        var bare:  [*Type?]
        var types: [*Type?]
        for var i: usize = 0; i < n->cases.size(); ++i {
            var *mc = n->cases.get(i)
            if i > 0 {
                var end = null_env_copy(self.dyn()->flow.env)
                fl = self.dyn()->flow.join(&fl, &end)
            }

            var col: *Type? = self.match_arm_enter(
                n->null_arm,
                unwrap!(n->scrutinee),
                mc,
                i,
                st,
                &entry,
            )

            if self.match_arm_dropped(n->null_arm, st, i) {
                self.dyn()->flow.env = self.dyn()->flow.dead_env()
                col                  = decl
            }

            for var j: usize = 0; j < mc->patterns.size(); ++j {
                self.dyn()->type_pattern(mc->patterns[j], col)
            }

            self.match_bind(unwrap!(n->scrutinee), &n->cases, i, &entry, &fell)

            if mc->expression != &null {
                var t: *Type? = self._arm_value(
                    unwrap!(mc->expression),
                    if (down != &null) => (down) else => acc,
                    &bare,
                )

                types.push(t)
                ok = self._join_into(&acc, t, unwrap!(mc->expression), "this 'case' value") && ok
            } else {
                bare.push(&null)
                types.push(&null)
                if mc->body != &null {
                    self.dyn()->dispatch_stmt(unwrap!(mc->body))
                }
            }
        }

        if n->cases.size() > 0 {
            var last = null_env_copy(self.dyn()->flow.env)
            fl = self.dyn()->flow.join(&fl, &last)
        }

        self.dyn()->flow.env = null_env_copy(fl)
        if bad_null {
            self.dyn()->flow.restore_place(&entry, n->scrutinee)
            unwrap!(n->scrutinee)->poison()
        }

        if !ok {
            self.dyn()->poison_only(n)
            return &null
        }

        if acc == &null {
            self.dyn()->mark_unknown(n)
            return &null
        }

        if self._refuse_null_arms(&arms, acc, expected) {
            self.dyn()->poison_only(n)
            return &null
        }

        self._lint_arm_casts(&arms, &types, &bare, acc)
        for var i: usize = 0; i < n->cases.size(); ++i {
            var *mc = n->cases.get(i)
            if mc->expression != &null {
                self.dyn()->check_convertible(mc->expression, acc)
            }
        }

        return acc
    }

    fn type_try_expr(self, n: *Expressions::TryCatchExpr, expected: *Type?) -> *Type? {
        var acc: *Type? = null
        var ok          = true
        // A catch arm may start after any part of the `try` value ran: from
        // the state before it, with every global forgotten (calls).
        var entry          = null_env_copy(self.dyn()->flow.env)
        var since          = self.dyn()->flow.mark()
        var arms: [*Expr?]
        value_arms_of(n, &arms)
        var down:  *Type?   = self._literal_arms_type(&arms, expected)
        var bare:  [*Type?]
        var types: [*Type?]
        var t:     *Type?   = self._type_arm(n->try_expr, down, &bare)
        types.push(t)
        var fl = null_env_copy(self.dyn()->flow.env)
        var arm_entry = self.dyn()->flow.try_entry(
            &entry,
            &null,
            n->try_expr,
            since,
        )

        ok = self._join_into(&acc, t, n->try_expr, "the 'try' value") && ok
        for var i: usize = 0; i < n->catch_arms.size(); ++i {
            var *arm = n->catch_arms.get(i)
            self.dyn()->type_catch_binder(arm->decl, arm->filter)
            self.dyn()->flow.env = null_env_copy(arm_entry)
            var at: *Type? = self._type_arm(
                unwrap!(arm->body),
                if (down != &null) => (down) else => acc,
                &bare,
            )

            types.push(at)
            var arm_end = null_env_copy(self.dyn()->flow.env)
            fl = self.dyn()->flow.join(&fl, &arm_end)
            ok = self._join_into(&acc, at, unwrap!(arm->body), "this 'catch' value") && ok
        }

        self.dyn()->flow.env = null_env_copy(fl)
        if !ok {
            self.dyn()->poison_only(n)
            return &null
        }

        if acc == &null {
            self.dyn()->mark_unknown(n)
            return &null
        }

        self._lint_arm_casts(&arms, &types, &bare, acc)
        self.dyn()->check_convertible(n->try_expr, acc)
        for var i: usize = 0; i < n->catch_arms.size(); ++i {
            self.dyn()->check_convertible(n->catch_arms.get(i)->body, acc)
        }

        return acc
    }

    /// # ranges, async

    fn type_range(self, n: *Expressions::RangeExpr, expected: *Type?) -> *Type? {
        // The range record the context asks for and its element type: a
        // `Range<usize>` parameter or declared type, as a literal's expected
        // type is (primitives.md §5).
        var *want? = self.range_element_of(n, expected)
        if (n->begin == &null || n->end == &null) && !n->as_index && want == &null {
            self.dyn()->fail(
                n,
                DiagID::SC085E,
                "an open range is only valid as a slice index or where a 'RangeFrom' or 'RangeTo' is expected; give it both bounds",
            )

            return &null
        }

        // locals: a null check narrows them, it does not follow `n->`
        var *lo?         = n->begin
        var *hi?         = n->end
        var bt:   *Type? = null
        var et:   *Type? = null
        var b_lit        = lo != &null && self.dyn()->is_untyped_literal(lo)
        var e_lit        = hi != &null && self.dyn()->is_untyped_literal(hi)
        // An index range's literal bounds are usize, not i32: every `op []`
        // taking a range takes `Range<usize>` (and the open forms), and a
        // `Range<i32>` from `s[1..3]` would match none of them. Elsewhere
        // they take the element type of the range the context expects.
        // Only a literal takes the hint; a typed bound keeps its own type.
        var lit_t: *Type? = want
        if lit_t == &null && n->as_index {
            lit_t = self.dyn()->tu.builtin(BuiltinKind::USize)
        }

        // Arithmetic over literals only (`1 + 4`) is as untyped as one
        // literal, and takes the hint the same way.
        if lit_t != &null {
            var shape = ArgInfo()
            b_lit = b_lit || lo != &null && self.dyn()->literal_expr_shape(lo, &shape)
            e_lit = e_lit || hi != &null && self.dyn()->literal_expr_shape(hi, &shape)
        }

        if b_lit && !e_lit {
            if hi != &null {
                et = self.dyn()->operand_type(hi, &null)
            }

            var *b_hint? = et
            if b_hint == &null {
                b_hint = lit_t
            }

            bt = self.dyn()->operand_type(unwrap!(lo), b_hint) // b_lit: lo is there
        } else {
            var b_hint: *Type? = null
            if b_lit {
                b_hint = lit_t
            }

            if lo != &null {
                bt = self.dyn()->operand_type(lo, b_hint)
            }

            var *e_hint? = bt
            if e_hint == &null && e_lit {
                e_hint = lit_t
            }

            if hi != &null {
                et = self.dyn()->operand_type(hi, e_hint)
            }
        }

        // A bound only the instance can type (`self.dyn()->n()` in a duck
        // body) takes the type the range has without it (operators.mdx,
        // Ranges): the other bound's own type, else the element type of the
        // range the context expects, else, for an index, usize, the bound
        // type of every range `op []`. The instance converts the bound, and
        // clang rejects one the type cannot hold. An unknown range has no
        // record to be built as. A loop's iterable stays untyped:
        // StmtTyping::_instance_range counts it over the instance's type.
        var b_inst = !n->as_iterable && bt == &null && expr_instance_typed(lo)
        var e_inst = !n->as_iterable && et == &null && expr_instance_typed(hi)
        if b_inst || e_inst {
            // The other bound's type as `operand_type` read it: a narrowed
            // nullable bound is its value.
            var other:   *Expr? = null
            var other_t: *Type? = null
            if b_inst && !e_inst {
                other   = hi
                other_t = et
            } else if e_inst && !b_inst {
                other   = lo
                other_t = bt
            }

            if other != &null && other_t == &null {
                // The other bound failed on its own: propagate poisons the
                // range below, and its diagnostic is the one that stands.
                b_inst = false
                e_inst = false
            } else {
                var *fill? = lit_t
                if other != &null && !self._untyped_bound(other) {
                    fill = unwrap!(other_t)
                }

                if fill == &null {
                    // an instance-typed bound is there (expr_instance_typed)
                    self._range_needs_type(
                        n,
                        if (b_inst) => (unwrap!(lo)) else => unwrap!(hi),
                    )

                    return &null
                }

                if b_inst {
                    bt = fill
                }

                if e_inst {
                    et = fill
                }
            }
        }

        if lo != &null && !b_inst && self.dyn()->propagate(n, lo)
            || hi != &null && !e_inst && self.dyn()->propagate(n, hi) {
            return &null
        }

        var *elem? = if (bt != &null) => (bt) else => et
        if bt != &null && et != &null {
            elem = self.dyn()->unify_operands(bt, et)
            if elem == &null {
                self.dyn()->fail(
                    n,
                    DiagID::SC085E,
                    f"range bounds '{self.dyn()->tu.str(bt)}' and '{self.dyn()->tu.str(et)}' do not unify",
                )

                return &null
            }
        }

        // The range holds the values of its bounds, not their places: a bound
        // read from an `atomic usize` is a `usize`.
        elem = canon_unqual(elem)
        if elem == &null { // `..`: the whole index space.
            elem = if (want != &null) => (want) else => self.dyn()->tu.builtin(BuiltinKind::USize)
        }

        var miss: *ConformanceRow? = null
        if !self.dyn()->tu.is_integer(elem) && !self._steps(elem, &miss) {
            if miss != &null {
                ConformanceChecking(self.dyn()->sc).report_miss(n->range, unwrap!(miss))
                n->poison()
                return &null
            }

            self.dyn()->fail(
                n,
                DiagID::SC085E,
                f"range bounds must be integers or meet 'Step', not '{self.dyn()->tu.str(elem)}'",
            )

            return &null
        }

        // An open range (only reachable as an index, gated above) is the
        // record of the bound it has: `a..` and `..` start somewhere and run
        // to the end, `..b` / `..=b` run from the start.
        var k = WellKnownType::Range
        if hi == &null {
            k = WellKnownType::RangeFrom
        } else if lo == &null {
            k = WellKnownType::RangeTo
        }

        var a: [*Type]
        a.push(elem)
        var r: *Type? = self.dyn()->tu.lang_record(k, &a)
        if r == &null {
            self.dyn()->missing_lang_item(n, to_string(k))
            return &null
        }

        return r
    }

    /// A bound type that is not an integer steps through its `Step<T>`: its
    /// `==` and `++` are all a loop over the range uses (IterLowering::_step).
    /// A nullable never steps: an unproven bound stays this error. A generic
    /// parameter with bounds is taken as it is, and the loop's `==` and `++`,
    /// typed through those bounds, report what they lack. `miss` as in
    /// ConformanceChecking::asked.
    priv fn _steps(self, t: *Type?, miss: *(*ConformanceRow?)) -> bool {
        if t == &null || self.dyn()->tu.nullable_inner(t) != &null {
            return false
        }

        if unwrap!(t)->is_dependent() {
            return Substitution(self.dyn()->sc).bound_scopes(unwrap!(t)).size() > 0
        }

        var a: [*Type]
        a.push(unwrap!(t))
        var step: *Type? = self.dyn()->tu.lang_record(WellKnownType::Step, &a)
        return step != &null
            && ConformanceChecking(self.dyn()->sc).asked(unwrap!(t), unwrap!(step), miss) != &null
    }

    /// `e` is a range bound with no type of its own: an untyped literal, or
    /// arithmetic over literals only (`1 + 1`).
    priv fn _untyped_bound(self, e: *Expr) -> bool {
        var shape = ArgInfo()
        return self.dyn()->is_untyped_literal(e) || self.dyn()->literal_expr_shape(e, &shape)
    }

    /// A range value whose bound `inst` only the instance can type, and
    /// whose other bound and context give it no element type, has no record
    /// to be built as: per instance it would be the instance bound's type,
    /// which this body cannot spell.
    priv fn _range_needs_type(self, n: *Expressions::RangeExpr, inst: *Expr) {
        if !n->is_poisoned() {
            var b = self.dyn()->sc->diag->report(
                DiagID::SC383E,
                n->range.start,
                "this range has no element type: a bound is typed only per instance and the other bound has no type of its own",
            )

            b.first(n->range)
            b.note(inst->range.start, "the instance types this bound")->child_first(
                inst->range,
            )

            b.note(
                n->range.start,
                "give a bound a type of its own ('0 as usize..') or declare the range's type ('var r: Range<usize> = ...')",
            )

            b.emit()
        }

        n->poison()
    }

    /// The integer `X` when `expected` is the range record `n`'s form
    /// builds, at `X`: `Range<X>` for `a..b` and `a..=b`, `RangeFrom<X>` for
    /// `a..` and `..`, `RangeTo<X>` for `..b` and `..=b`. Null otherwise: no
    /// expected type, another record, or a dependent element.
    fn range_element_of(self, n: *Expressions::RangeExpr, expected: *Type?) -> *Type? {
        if expected == &null {
            return &null
        }

        var k = WellKnownType::Range
        if n->end == &null {
            k = WellKnownType::RangeFrom
        } else if n->begin == &null {
            k = WellKnownType::RangeTo
        }

        var unsafe *t = canon_unqual(
            self.dyn()->tu.as_value(self.dyn()->tu.strip_nullable(expected)),
        )

        if t == &null || !self.dyn()->tu.is_lang(t, k) {
            return &null
        }

        var args = self.dyn()->tu.record_args(t)
        if args.size() != 1 || args[0] == &null || !self.dyn()->tu.is_integer(args[0]) {
            return &null
        }

        return canon_unqual(args[0])
    }

    fn type_await(self, n: *Expressions::AwaitExpr, expected: *Type?) -> *Type? {
        var ot: *Type? = self.dyn()->type_of(n->operand, &null)
        if self.dyn()->propagate(n, n->operand) {
            return &null
        }

        if ot == &null {
            return &null
        }

        if !self.dyn()->tu.is_lang(ot, WellKnownType::Future) {
            if self.dyn()->sc->well_known->get(WellKnownType::Future) == &null {
                self.dyn()->missing_lang_item(
                    n,
                    to_string(WellKnownType::Future),
                )

                return &null
            }

            self.dyn()->fail(
                n,
                DiagID::SC086E,
                f"'await' requires a 'Future', not '{self.dyn()->tu.str(ot)}'",
            )

            return &null
        }

        self.dyn()->flow.suspended(&null, n->range)
        var args = self.dyn()->tu.record_args(ot)
        if args.size() == 0 {
            return self.dyn()->tu.builtin(BuiltinKind::Void)
        }

        return args[0]
    }

    fn type_spawn(self, n: *Expr, operand: *Expr, expected: *Type?) -> *Type? {
        var ot: *Type? = self.dyn()->type_of(operand, &null)
        if self.dyn()->propagate(n, operand) {
            return &null
        }

        if ot == &null {
            return &null
        }

        var a: [*Type]
        a.push(ot)
        var f: *Type? = self.dyn()->tu.lang_record(WellKnownType::Future, &a)
        if f == &null {
            self.dyn()->missing_lang_item(n, to_string(WellKnownType::Future))
            return &null
        }

        return f
    }

    /// # closures

    fn type_closure(self, n: *Expressions::ClosureExpr, expected: *Type?) -> *Type? {
        // parameter types are required; the frame gives `return` its target.
        // Modes ride parallel: a closure's type IS the fn-pointer canonical,
        // so a mode not collected here does not exist for closures.
        var params: [*Type]
        var modes:  [ParamMode]
        var ok                  = true

        // A generic closure is typed only as the initializer of the local it
        // is called through: its `fn` type names its own parameters, which
        // each call deduces (CallTyping::_closure_instance). Anywhere else it
        // stays untyped, as FeatureGateCheck reports it.
        var generic                = n->generic_params.size() > 0
        var held:   *VariableDecl? = null
        if generic {
            held = self._generic_closure_var(n)
            if held == &null {
                self.dyn()->mark_unknown(n)
                ok = false
            }
        }

        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->type_ == &null || unwrap!(p->type_)->canonical == &null {
                if p->type_ != &null && unwrap!(p->type_)->is_dependent() {
                    self.dyn()->mark_unknown(n)
                } else {
                    self.dyn()->fail(
                        n,
                        DiagID::SC087E,
                        f"closure parameter '{self.dyn()->tu.param_name(p)}' needs a type annotation",
                    )
                }

                ok = false
                continue
            }

            // a function type has no top-level cv on its parameters ([dcl.fct]/5)
            params.push(unwrap!(canon_unqual(unwrap!(p->type_)->canonical)))
            modes.push(p->mode)
            if p->default_val != &null {
                self.dyn()->push_null_target(unwrap!(p->default_val), p->type_, p)
                self.dyn()->type_of(p->default_val, unwrap!(p->type_)->canonical)
                self.dyn()->pop_null_target()
                self.dyn()->check_convertible(
                    p->default_val,
                    unwrap!(p->type_)->canonical,
                )
            }
        }

        for var i: usize = 0; i < n->captures.size(); ++i {
            var *c = n->captures.get(i)
            if c->name != &null {
                self.dyn()->type_of((c->name as *Expr?), &null)
                self.dyn()->flow.consumed((c->name as *Expr?)) // the closure holds it: closure_made.
            }
        }

        // What calling it may write (Compiler/Spec/Nullables.md#aliases-and-closures).
        self.dyn()->flow.closure_made(n)

        var declared: *Type? = null
        if n->return_type != &null {
            declared = unwrap!(n->return_type)->canonical
        }

        if n->is_noreturn {
            declared = self.dyn()->tu.builtin(BuiltinKind::Never)
        }

        self.dyn()->push_closure_frame(n, declared)
        var inferred: *Type? = null
        if n->body_expr != &null {
            var bt: *Type? = self.dyn()->type_of(n->body_expr, declared)
            if declared != &null {
                self.dyn()->check_convertible(n->body_expr, declared)
            } else {
                inferred = bt
            }
        } else if n->body_block != &null {
            self.dyn()->dispatch_stmt(unwrap!(n->body_block))
            inferred = self.dyn()->frame_inferred_return()
        }

        var value_reported = self.dyn()->frame_return_reported()
        self.dyn()->pop_frame()
        if !ok {
            return &null
        }

        // the body's error is out; a void return here would type every call
        // as `void` and let a use of the result pass unreported.
        if self.dyn()->inferred_return_failed(
            declared,
            n->body_expr,
            value_reported,
        ) {
            self.dyn()->poison_only(n)
            return &null
        }

        var *ret? = declared
        if ret == &null {
            ret = if (inferred != &null) => (canon_unqual(inferred))
                  else => self.dyn()->tu.builtin(BuiltinKind::Void)
            if n->return_type == &null { // inferred slot := canonical (self-canonical).
                n->return_type = ret
            }
        }

        if n->body_expr != &null && unwrap!(n->body_expr)->type_ == &null && !unwrap!(n->body_expr)->is_poisoned() {
            // `fn () = Sq::area`: a body naming a method, an overload set or
            // a type is no value, as a function's expression body is not.
            if self.dyn()->reject_non_value(unwrap!(n->body_expr)) {
                self.dyn()->poison_only(n)
                return &null
            }

            self.dyn()->mark_unknown(n)
            return &null
        }

        // The effect is part of the type (Compiler/Spec/Panic.md#declared-sets): the declared set,
        // which a closure must write; a bare `panic` closure is the
        // error PanicEffectChecking reports, and its type has no set.
        var panics         = ((n->modifiers as u16) & (FnModifier::IsPanic as u16)) != 0
        var pset:  [*Type]
        if panics {
            canonical_set(&self.dyn()->tu, &n->panic_set, &pset)
        }

        // A closure that captures nothing IS a function: its type is the raw
        // `unsafe fn`, so it goes where a C function pointer is wanted, and
        // widens to a `fn` value anywhere else (Conversion's fn rung). A
        // `var` it initializes is a `fn` value (StmtTyping::fn_value_decay).
        // A generic one is neither: it is only ever called by its name.
        var raw = !generic && self._captures_nothing(n)
        if held != &null && n->generic_owner != &null {
            var gf: *FunctionDecl = unwrap!(n->generic_owner)
            gf->name        = unwrap!(held)->name
            gf->return_type = n->return_type
        }

        return self.dyn()->sc->types->func(
            &params,
            &modes,
            canon_unqual(ret),
            panics,
            &pset,
            raw,
        )
    }

    /// The local whose initializer is being typed, when that initializer is
    /// generic closure `n` (generic_closure_of): the one place `n` is typed.
    /// Null anywhere else. The walk and a use's demand both type a local's
    /// initializer as the innermost declaration in progress.
    priv fn _generic_closure_var(self, n: *Expressions::ClosureExpr) -> *VariableDecl? {
        var k: usize = self.dyn()->sc->rstate.stack.size()
        if k == 0 {
            return &null
        }

        var d: *Decl? = self.dyn()->sc->rstate.stack[k - 1].decl
        if generic_closure_of(d) != n {
            return &null
        }

        return dyn_cast_if_present<VariableDecl>(d)
    }

    /// `n`'s free bindings (FreeVarScan, the scan ClosureCaptures decides
    /// from) hold no local, parameter or `self` of a function around it:
    /// the lambda would have an empty capture list.
    priv fn _captures_nothing(self, n: *Expressions::ClosureExpr) -> bool {
        var scan = FreeVarScan()
        scan.run_closure(n)
        for var i: usize = 0; i < scan.free.size(); ++i {
            var *d = scan.free[i]
            if isa<ParamDecl>(d) {
                return false
            }

            var *v? = dyn_cast<VariableDecl>(d)
            if v == &null || v->is_static() {
                continue
            }

            // A script's top-level `var` the closure copies: a
            // capture, as ClosureCaptures will record it.
            if self.dyn()->script_copy_capture(n, d) || self.dyn()->script_local_capture(n, d) {
                return false
            }

            var *dc? = v->semantic_dc
            if dc == &null {
                return false
            }

            if dc->is_function()
                || dc->dc_kind == DeclContextKind::Block
                || dc->dc_kind == DeclContextKind::Lambda {
                return false
            }
        }

        return true
    }

    /// # initializers

    /// `Point { x: 1, y: 2 }`; and an enum variant built with its payload,
    /// `Shape::Rect { w: 1, h: 2 }` / `Opt<i32>::Some { v: 1 }`, or written
    /// dotted, `.Rect { .. }` / `.Empty`, with the expected type's enum.
    fn type_named_init(self, n: *Expressions::NamedInitializerExpr, expected: *Type?) -> *Type? {
        if n->is_dotted {
            return self._type_dotted_init(n, expected)
        }

        // A head, not a value: a variant it names is the one this initializer
        // builds, not a construction of its own.
        var head: *Expr? = self.dyn()->ctor_head
        self.dyn()->ctor_head = n->type_expr
        self.type_head(n->type_expr)
        self.dyn()->ctor_head = head
        var rec:        *Type? = self.dyn()->denoted_type(n->type_expr)
        var head_values        = HeadValues()
        // ahead of _braced_type, which types the values it infers from
        head_values.copies = self.dyn()->field_copies(rec, n->fields)
        if rec != &null {
            rec = self._braced_type(n, unwrap!(rec), expected, &head_values)
            if rec == &null {
                for var i: usize = 0; i < n->fields.size(); ++i {
                    self.dyn()->type_of(n->fields.get(i)->value, &null)
                }

                self.dyn()->poison_only(n)
                return &null
            }
        }

        if rec == &null {
            if unwrap!(n->type_expr)->is_poisoned() {
                self.dyn()->poison_only(n)
                return &null
            }

            var v: *EnumVariantDecl? = dyn_cast_if_present<EnumVariantDecl>(
                self.dyn()->_head_decl(n->type_expr),
            )

            if v != &null {
                return self._type_variant_head(unsafe (n as *Expressions::NamedInitializerExpr), unwrap!(v))
            }

            self.dyn()->fail(
                n,
                DiagID::SC088E,
                "initializer head does not name a type",
            )

            return &null
        }

        if !self.dyn()->check_record_bounds(n->range, rec) {
            for var i: usize = 0; i < n->fields.size(); ++i {
                self.dyn()->type_of(n->fields.get(i)->value, &null)
            }

            self.dyn()->poison_only(n)
            return &null
        }

        return self._init_fields(n, unwrap!(rec), n->fields, &head_values)
    }

    /// The record braces `n` build, their head denoting `rec`: `rec`
    /// itself, or, when the head names a generic record or alias with no
    /// list or a short one (CallTyping::construction_seed), the instance
    /// its fields infer. Each written field is an argument at the field's
    /// declared type (OverloadResolution::infer_fields): `Bx { v: 4 }` of
    /// `struct <T> Bx` is a Bx<i32>. A field the record lacks, or given
    /// twice, is _init_fields' to report. Null when nothing is inferred
    /// (reported).
    ///
    /// The type of a field decides the number of its value, so a value nothing is
    /// inferred from is typed for its field, as under a written head: here where
    /// every declaration of the record gives the field one type, else by
    /// _init_fields once the head picks the declaration. A value the inference reads
    /// after such a one is then typed ahead of it, which changes nothing where
    /// nothing is known of a nullable yet; elsewhere the first is typed for no field.
    priv fn _braced_type(self,
                         n:        *Expressions::NamedInitializerExpr,
                         rec_in:   *Type,
                         expected: *Type?,
                         values:   *HeadValues) -> *Type? {
        var *rec          = rec_in
        var owner: *Decl? = null
        var gargs         = FrozenList<ChainType::GenericArg>()
        if !self.dyn()->construction_seed(n->type_expr, &rec, &owner, &gargs) {
            return rec
        }

        values->seed = true
        var rep: *Decl? = NameLookup::representative(
            self.dyn()->tu.record_decl(rec),
        )

        var dc = NameLookup::context_of(rep)
        var decls = Speller::declarations(rep, self.dyn()->sc->instances)
        var fts:  [*Type?]
        var args: [ArgInfo]
        for var i: usize = 0; i < n->fields.size(); ++i {
            var *f              = n->fields.get(i)
            var fd: *FieldDecl? = self._field_named(dc, f)
            if fd == &null || fd->type_ == &null {
                return rec
            }

            var *ft? = self._seed_field(rec, fd)
            if ft != &null && !ft->is_dependent() {
                if self._one_type(decls, f, fd) {
                    if self._type_for_field(f, unwrap!(fd), ft, true) {
                        values->apart.push(i)
                    }

                    continue
                }

                var last = true
                for var j = i + 1; last && j < n->fields.size(); ++j {
                    var *t? = self._seed_field(
                        rec,
                        self._field_named(dc, n->fields.get(j)),
                    )

                    last = t != &null && !t->is_dependent()
                }

                if last {
                    break
                }

                var *env = &self.dyn()->flow.env
                if env->facts.size() == 0 && !env->dead && self._takes_type(f->value) {
                    values->late.push(i)
                    continue
                }
            }

            fts.push(unwrap!(fd->type_)->canonical)
            args.push(self.dyn()->arg_info(unwrap!(f->value)))
            values->apart.push(i)
        }

        var listed = false
        var t: *Type? = self.dyn()->ovl.infer_fields(&fts, &args, rec, unwrap!(owner), &listed, expected)
        if listed {
            return self.dyn()->listed_construction(n, unwrap!(n->type_expr)->range, rec, unwrap!(owner), gargs)
        }

        return t
    }

    /// The type field `fd` has in `rec`, the seed of a head whose arguments are
    /// inferred: dependent where they decide it. Null for no field.
    priv fn _seed_field(self, rec: *Type, fd: *FieldDecl?) -> *Type? {
        if fd == &null || fd->type_ == &null {
            return &null
        }

        return self.dyn()->ded_scratch()->member_through(
            rec,
            unwrap!(fd->type_)->canonical,
        )
    }

    /// The field `f` names has the type of `fd` in each of `decls`, the
    /// declarations of its record.
    priv fn _one_type(self,
                      const decls: [*Decl],
                      f:           *Expressions::InitField,
                      fd:          *FieldDecl?) -> bool {
        for var i: usize = 0; i < decls.size(); ++i {
            var *o? = self._field_named(NameLookup::context_of(decls[i]), f)
            if o == &null
                || o->type_ == &null
                || canon_unqual(unwrap!(o->type_)->canonical) != canon_unqual(
                    unwrap!(unwrap!(fd)->type_)->canonical,
                ) {
                return false
            }
        }

        return true
    }

    /// Types the value of `f` for its field `fd`, of type `ft`. Under an inferred
    /// head (`seed`) a value only integers have, given to a floating-point field, is
    /// an integer that converts: true, it was typed for no field.
    priv fn _type_for_field(self,
                            f:    *Expressions::InitField,
                            fd:   *FieldDecl,
                            ft:   *Type?,
                            seed: bool) -> bool {
        var apart = seed && self._part_is(f->value, ft, false)
        if apart {
            self.dyn()->arg_info(unwrap!(f->value))
        }

        self.dyn()->push_null_target(unwrap!(f->value), fd->type_, fd)
        self.dyn()->type_of(f->value, ft)
        self.dyn()->pop_null_target()
        return apart
    }

    /// Whether a number of `e`, given to a place of type `ft`, element by element in
    /// a list or tuple literal, is an integer operation at a floating-point place
    /// (_integers_only); with `typed`, whether it was typed for no place and can be
    /// another number than typed for this one.
    priv fn _part_is(self, e: *Expr?, ft: *Type?, typed: bool) -> bool {
        var *tu    = &self.dyn()->tu
        var *want? = canon_unqual(tu->strip_nullable(ft))
        var *l?    = dyn_cast_if_present<ListLiteralExpr>(strip_parens(e))
        var *t?    = dyn_cast_if_present<TupleLiteralExpr>(strip_parens(e))
        if want == &null || e == &null {
            return false
        }

        for var i: usize = 0; l != &null && i < l->elements.size(); ++i {
            if self._part_is(l->elements[i], tu->container_elem(want), typed) {
                return true
            }
        }

        if t != &null && tu->tuple_arity(want) == t->elements.size() {
            var elems = tu->tuple_elems(want)
            for var i: usize = 0; i < elems.size(); ++i {
                if self._part_is(t->elements[i], elems[i], typed) {
                    return true
                }
            }
        }

        var whole = tu->is_float(want) && self._integers_only(e)
        if !typed || whole {
            return whole && !typed
        }

        var *have? = canon_unqual(unwrap!(e)->type_)
        return isa_and_present<BuiltinType>(want)
            && isa_and_present<BuiltinType>(have)
            && want != have
            && !self.dyn()->is_untyped_literal(unwrap!(e))
            && self._takes_type(e)
    }

    /// Number `e` is worked out by an operator only integers have.
    priv fn _integers_only(self, e: *Expr?) -> bool {
        var *x? = given_value(e, false)
        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
        if u != &null {
            return u->op_token.kind == TokenKind::OpTilde || self._integers_only(u->operand)
        }

        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(x)
        if b != &null {
            var k = number_operator(b->op_token.kind)
            return k >= 4 || k >= 0 && (self._integers_only(b->lhs) || self._integers_only(b->rhs))
        }

        var arms: [*Expr?]
        if x == &null || !value_arms_of(unwrap!(x), &arms) {
            return false
        }

        for var i: usize = 0; i < arms.size(); ++i {
            if self._integers_only(arms[i]) {
                return true
            }
        }

        return false
    }

    /// A number `e` is worked out from has the type of the place `e` is written for:
    /// a literal, or a call of a generic function that returns what such a number
    /// has.
    priv fn _takes_type(self, e: *Expr?) -> bool {
        var parts: [*Expr]
        number_leaves(self.dyn()->sc->ctx, e, &parts)
        for var i: usize = 0; i < parts.size(); ++i {
            var a = ArgInfo()
            if self.dyn()->literal_shape(parts[i], &a) {
                if a.lit == LitKind::Int || a.lit == LitKind::Float {
                    return true
                }

                continue
            }

            var *c? = dyn_cast<CallExpr>(parts[i])
            var *f? = dyn_cast_if_present<FunctionDecl>(callee_decl(c))
            if f == &null {
                continue
            }

            var rt: *Type? = self.dyn()->tu.as_value(f->return_type)
            if rt == &null || !rt->is_dependent() {
                continue
            }

            var *args = &unwrap!(c)->args
            for var j: usize = 0; j < args->size(); ++j {
                var *v? = named_call_arg_value((*args)[j])
                if self._takes_type(if (v != &null) => (v) else => (*args)[j]) {
                    return true
                }
            }
        }

        return false
    }

    /// The field `f` of an initializer names in `dc`, a record's table; null
    /// when it names none.
    priv fn _field_named(self, dc: *DeclContext?, f: *Expressions::InitField) -> *FieldDecl? {
        var spelled = self.dyn()->sc->ctx->get_spelling(f->name)
        var imm     = self.dyn()->sc->ctx->get_ident_imm(f->name)
        var cell = self.dyn()->sc->lookup.in_context(
            dc,
            DeclName::ident(imm),
            spelled,
        )

        if !cell.found() {
            return &null
        }

        return dyn_cast_if_present<FieldDecl>(cell.first())
    }

    /// `{ .x: 1, .y: 2 }`: the type comes from context.
    fn type_anon_init(self, n: *Expressions::AnonInitializerExpr, expected: *Type?) -> *Type? {
        var rec: *Type? = self.dyn()->tu.strip_nullable(expected)
        if rec == &null || self.dyn()->tu.record_decl(rec) == &null {
            for var i: usize = 0; i < n->fields.size(); ++i {
                self.dyn()->type_of(n->fields.get(i)->value, &null)
            }

            self.dyn()->fail(
                n,
                DiagID::SC088E,
                "cannot infer the type of an anonymous initializer here; name the type or annotate the target",
            )

            return &null
        }

        var written = HeadValues()
        written.copies = self.dyn()->field_copies(rec, n->fields)
        return self._init_fields(n, rec, n->fields, &written)
    }

    /// A dependent head that can be NAMED (`Cell<T>`, `Box<U>`, `Self` in a
    /// generic body) is a type, not unknown: the node is typed with that
    /// dependent canonical and its fields are checked against the record's
    /// declared fields, read through the head's arguments. MemberLookup keys
    /// on the decl, so the names resolve exactly as `self.x` does in
    /// `class <T> Foo`. A bare parameter is _param_init's. Only a head with
    /// no record to name (an unbounded `T::Inner`) stays unknown; codegen
    /// ICEs on an untyped initializer, so this is the line between the two.
    priv fn _init_fields(self,
                         n:      *Expr,
                         rec:    *Type,
                         fields: FrozenList<Expressions::InitField>,
                         values: *HeadValues) -> *Type? {
        if isa_and_present<AssocType>(canon_unqual(rec)) {
            return self._assoc_init(n, rec, fields)
        }

        var gp: *GenericParamDecl? = self.dyn()->tu.param_decl(rec)
        if gp != &null {
            return self._param_init(n, rec, unwrap!(gp), fields)
        }

        var d: *Decl? = self.dyn()->tu.record_decl(rec)
        if d == &null && rec->is_dependent() {
            for var i: usize = 0; i < fields.size(); ++i {
                self.dyn()->type_of(fields.get(i)->value, &null)
            }

            self.dyn()->mark_unknown(n)
            return &null
        }

        if d == &null {
            self.dyn()->fail(
                n,
                DiagID::SC088E,
                f"'{self.dyn()->tu.str(rec)}' is not an aggregate",
            )

            return &null
        }

        if !rec->is_dependent() && self.dyn()->reject_abstract(n, unwrap!(d), rec) {
            for var i: usize = 0; i < fields.size(); ++i {
                self.dyn()->type_of(fields.get(i)->value, &null)
            }

            return &null
        }

        // The table the fields live in: a partial specialization's, for an
        // instance (or a dependent `Pair<X, i32>`) its args select.
        var body = self.dyn()->sc->record_body(rec)
        if body == &null {
            body = self.dyn()->tu.pattern_of(d)
        }

        var dc = NameLookup::context_of(body)
        var ok = true
        // where each field was first given
        var given: llvm::DenseMap<*FieldDecl, usize>
        for var i: usize = 0; i < fields.size(); ++i {
            var *f                  = fields.get(i)
            var spelled             = self.dyn()->sc->ctx->get_spelling(f->name)
            var fd:     *FieldDecl? = self._field_named(dc, f)

            // Bound below, once the field is known to be given here first:
            // an earlier check's answer does not stand in for this one's.
            f->field_decl = &null
            if fd == &null {
                self.dyn()->type_of(f->value, &null)
                self.dyn()->sc->diag->report(
                    DiagID::SC040E,
                    f->range.start,
                    f"'{self.dyn()->tu.decl_name(d)}' has no field named '{spelled}'",
                ).first(f->range)->emit()
                ok = false
                continue
            }

            // A field given twice: C++ keeps the last initializer and never
            // runs the others, so a value moved into one would be lost.
            var first = given.try_emplace(unwrap!(fd), i)
            if !first.second {
                self.dyn()->type_of(f->value, &null)
                self._given_twice(
                    spelled,
                    self.dyn()->tu.decl_name(d),
                    f->range,
                    fields.get(first.first->second)->range,
                    false,
                )

                ok = false
                continue
            }

            f->field_decl = fd
            f->typed      = f->value
            var *ft? = if (fd->type_ != &null) => (unwrap!(fd->type_)->canonical) else => &null
            if ft != &null {
                ft = self.dyn()->ded_scratch()->member_through(rec, ft)
            }

            var decides = self.dyn()->cast_decides
            self.dyn()->cast_decides = rec->is_dependent()
            // No fact is known where a late value is written, and what a later one
            // proves of a nullable does not hold there.
            var late = i in values->late
            var now  = NullEnv()
            if late {
                now                  = null_env_copy(self.dyn()->flow.env)
                self.dyn()->flow.env = NullEnv()
            }

            var env = NullEnv()
            if values->copies.size() > 0 {
                env = null_env_copy(self.dyn()->flow.env)
            }

            var own   = unwrap!(f->value)->type_ == &null && !(i in values->apart)
            var apart = self._type_for_field(f, unwrap!(fd), ft, values->seed)
            if late {
                self.dyn()->flow.env = now
            }

            self.dyn()->cast_decides = decides
            if (apart || i in values->apart) && self._part_is(f->value, ft, true) {
                self.dyn()->sc->diag->report(
                    DiagID::SC028E,
                    unwrap!(f->value)->range.start,
                    f"the value of '{spelled}' takes its type from the field, which is '{self.dyn()->tu.str(ft)}' only once the head is inferred",
                ).first(unwrap!(f->value)->range)->note(
                    f"write the arguments of the head: '{self.dyn()->tu.str(rec)}'",
                )->emit()
                ok = false
                continue
            }

            if rec->is_dependent() {
                f->typed = self._list_apart(unwrap!(f->value))
                self.dyn()->type_field_forms(
                    f,
                    i,
                    ft,
                    &values->copies,
                    &env,
                    own && !apart,
                )
            }

            if self.dyn()->reject_slice_literal(unwrap!(f->value), "stored in a field", ft) {
                ok = false
                continue
            }

            // `Full{ buf: self.buf }` reached clang as an array copy.
            if ft != &null && self.dyn()->reject_array_copy(unwrap!(f->value), ft) {
                ok = false
                continue
            }

            // A dependent value into a concrete field is the instance's
            // question, asked again once T is known, unless the bounds
            // already refuse it. Into a dependent one it
            // is judged as any initializer is (check_convertible).
            var *vt? = unwrap!(f->value)->type_
            if vt != &null
                && vt->is_dependent()
                && (ft == &null || !ft->is_dependent())
                && !self.dyn()->never_converts(vt, ft) {
                continue
            }

            if ft != &null && !self.dyn()->check_convertible(f->value, ft) {
                ok = false
            }
        }

        if !ok {
            self.dyn()->poison_only(n)
            return &null
        }

        return rec
    }

    /// List literal `e` as a list of its own, and so each list in it: lowering
    /// writes into the elements of the one in the tree, and InitField::typed keeps
    /// them as they are here. Any other value is `e`.
    priv fn _list_apart(self, e: *Expr) -> *Expr {
        var *l? = dyn_cast_if_present<ListLiteralExpr>(strip_parens(e))
        if l == &null {
            return e
        }

        var *ctx = self.dyn()->sc->ctx
        var *own = ListLiteralExpr::create(ctx, l->range)
        var xs   = ListBuilder<*Expr>(ctx)
        for var i: usize = 0; i < l->elements.size(); ++i {
            xs.push(self._list_apart(l->elements[i]))
        }

        xs.freeze_into(&own->elements)
        own->repeat_count  = l->repeat_count
        own->repeat_n      = l->repeat_n
        own->repeat_known  = l->repeat_known
        own->repeat_extent = l->repeat_extent
        own->adopt_sema(l)
        return own
    }

    /// The initializer gives the field `spelled` of `nm` (a record, or a
    /// variant `E::V`) again at `at`; `first` is where it gave it before.
    /// A variant's is part of its payload rule (SC131E); a record's is SC489E.
    priv fn _given_twice(self,
                         const spelled: string,
                         const nm:      string,
                         at:            SourceRange,
                         first:         SourceRange,
                         variant:       bool) {
        var id   = DiagID::SC489E
        var note = DiagID::SC489N
        if variant {
            id   = DiagID::SC131E
            note = DiagID::SC131N
        }

        var b = self.dyn()->sc->diag->report(
            id,
            at.start,
            f"field '{spelled}' of '{nm}' is given twice",
        )

        b.first(at)
        b.note(DiagCode(note), first.start, "first given here")->child_first(
            first,
        )

        b.emit()
    }

    /// `T::Node { }`: a generic body builds an associated type only through
    /// a constructor its bounds promise (interfaces.md, Generic Bodies: a
    /// body uses exactly what the bounds declare), so `{ }` needs a bound
    /// with a no-argument constructor requirement, `type Node impl Default`.
    /// Its fields are no bound's, so a field list is never allowed.
    priv fn _assoc_init(self,
                        n:      *Expr,
                        rec:    *Type,
                        fields: FrozenList<Expressions::InitField>) -> *Type? {
        for var i: usize = 0; i < fields.size(); ++i {
            self.dyn()->type_of(fields.get(i)->value, &null)
        }

        var *a = cast<AssocType>(unwrap!(canon_unqual(rec)))
        var ts = self.dyn()->tu.str(rec)
        var an = self.dyn()->tu.decl_name(a->assoc)
        if fields.size() > 0 {
            var b = self.dyn()->sc->diag->report(
                DiagID::SC088E,
                n->range.start,
                f"'{ts}' is an associated type: a generic body knows none of its fields",
            )

            b.first(n->range)
            b.note(
                unwrap!(a->assoc)->range.start,
                f"'{an}' is declared here; build it through a constructor bound ('type {an} impl ...')",
            )->child_first(unwrap!(a->assoc)->range)
            b.emit()
            self.dyn()->poison_only(n)
            return &null
        }

        if !Substitution(self.dyn()->sc).bounds_construct(rec, 0) {
            self.dyn()->tu.assoc_not_constructible(
                n->range,
                rec,
                "no arguments",
            )

            self.dyn()->poison_only(n)
            return &null
        }

        n->value_category = Expr::ValueCategory::RValue
        return rec
    }

    /// `T { }` on a generic parameter: a body builds a `T` only through a
    /// constructor its bounds promise, as `T()` and `T::Node { }`
    /// (_assoc_init) do, and no bound promises fields. A `: type` parameter
    /// is the backend's to check (op_checked_param is null), each instance
    /// builds its own `T{}`; its field list is refused too, since codegen has
    /// no record to order the fields by.
    priv fn _param_init(self,
                        n:      *Expr,
                        rec:    *Type,
                        gp:     *GenericParamDecl,
                        fields: FrozenList<Expressions::InitField>) -> *Type? {
        for var i: usize = 0; i < fields.size(); ++i {
            self.dyn()->type_of(fields.get(i)->value, &null)
        }

        var ts = self.dyn()->tu.str(rec)
        if fields.size() > 0 {
            var b = self.dyn()->sc->diag->report(
                DiagID::SC088E,
                n->range.start,
                f"'{ts}' is a generic parameter: a generic body knows none of its fields",
            )

            b.first(n->range)
            b.note(
                gp->range.start,
                f"'{ts}' is declared here; build it through a constructor bound",
            )->child_first(gp->range)
            b.emit()
            self.dyn()->poison_only(n)
            return &null
        }

        var cp: *GenericParamDecl? = self.dyn()->tu.op_checked_param(rec)
        if cp != &null && !Substitution(self.dyn()->sc).bounds_construct(rec, 0) {
            self.dyn()->needs_bound(
                n,
                unwrap!(cp),
                Substitution(self.dyn()->sc).bound_scopes(rec).size() > 0,
                f"building '{ts}' needs a bound that declares a constructor taking no arguments",
            )

            // not poisoned: a `typeof T` branch, the instance builds its T
            if n->is_poisoned() {
                return &null
            }
        }

        n->value_category = Expr::ValueCategory::RValue
        return rec
    }

    /// # enum variants

    /// Type `e` as a head (the path before an initializer's braces or a
    /// pattern's payload) rather than as a value. A variant it names is
    /// what the initializer builds or the pattern matches, so it must not
    /// become a construction of its own (type_variant_value).
    fn type_head(self, e: *Expr?) -> *Type? {
        if e == &null {
            return &null
        }

        var outer = self.dyn()->variant_head
        self.dyn()->variant_head = e
        var t: *Type? = self.dyn()->type_of(e, &null)
        self.dyn()->variant_head = outer
        return t
    }

    /// A variant named as a value (`Opt::None`, `Opt<i32>::None`, or a bare
    /// `None` inside its enum) already typed `t`, the enum, by MemberTyping
    /// or _type_ident. An ADT's variant is a construction, checked as `.None`
    /// is: only one without a payload may be written without braces. A plain
    /// enum's stays the value it names; so does a head (type_head), and a
    /// variant read inside its enum's discriminants, where it is an integer.
    fn type_variant_value(self, at: *Expr, v: *EnumVariantDecl, t: *Type?) -> *Type? {
        if t == &null || at == self.dyn()->variant_head || self.dyn()->discr_enum != &null {
            return t
        }

        var en: *EnumDecl? = self.dyn()->_enum_of(t)
        if en == &null || !unwrap!(en)->is_adt {
            return t
        }

        var idx: i32 = self.dyn()->tu.variant_named(unwrap!(en), self.dyn()->tu.decl_name(v))
        if idx < 0 {
            return t
        }

        return self._check_variant(
            at,
            unwrap!(en),
            idx as usize,
            t,
            false,
            create_empty_frozen_list<Expressions::InitField>(),
        )
    }

    /// `.V` as a call argument. Nothing gives it a type until the call is
    /// resolved, so, like an untyped literal, it is ranked by its shape:
    /// viable against a parameter whose enum has a variant of that name, and
    /// typed against the parameter selection picked (finish_call_args).
    fn dotted_variant_shape(self, e_in: *Expr, a: *ArgInfo) -> bool {
        var e = self.dyn()->tu.strip_parens(e_in)
        if e == &null || !isa_and_present<Expressions::NamedInitializerExpr>(e) {
            return false
        }

        var n = cast_present<Expressions::NamedInitializerExpr>(e)
        if !n->is_dotted || n->type_ != &null || n->is_poisoned() {
            return false
        }

        a->lit      = LitKind::Variant
        a->lit_name = self.dyn()->sc->ctx->get_spelling(n->dotted_name)
        return true
    }

    /// `Shape::Rect { .. }` / `Opt<i32>::Some { .. }`. The head is typed as the
    /// enum (its instance when it has arguments), and that is the type the
    /// construction has. The variant is found again by name in the enum's own
    /// list: its position there is its tag, and its payload is the one the
    /// enum's layout holds.
    priv fn _type_variant_head(self,
                               n: *Expressions::NamedInitializerExpr,
                               v: *EnumVariantDecl) -> *Type? {
        var *rec?            = unwrap!(n->type_expr)->type_
        var en:   *EnumDecl? = null
        if rec != &null {
            en = self.dyn()->_enum_of(rec)
        }

        var idx: i32 = -1
        if en != &null {
            idx = self.dyn()->tu.variant_named(unwrap!(en), self.dyn()->tu.decl_name(v))
        }

        if idx < 0 {
            // The head's enum is not known here (dependent, or foreign): there
            // is no payload to check the fields against.
            self._type_fields_unknown(n->fields)
            self.dyn()->mark_unknown(n)
            return &null
        }

        return self._check_variant(n, unwrap!(en), idx as usize, rec, true, n->fields)
    }

    /// `.Rect { .. }` / `.Empty`. The expected type names the enum, as the
    /// scrutinee does for a `.Rect` pattern, and a failure is the pattern's
    /// SC123E. A nullable target names its inner type. A bare generic
    /// parameter has no enum to resolve against until the instance: unknown.
    priv fn _type_dotted_init(self,
                              n:        *Expressions::NamedInitializerExpr,
                              expected: *Type?) -> *Type? {
        var nm         = self.dyn()->sc->ctx->get_spelling(n->dotted_name)
        var st: *Type? = null
        if expected != &null {
            st = canon_unqual(
                self.dyn()->tu.strip_nullable(self.dyn()->tu.as_value(expected)),
            )
        }

        if st == &null {
            self._type_fields_unknown(n->fields)
            self.dyn()->fail(
                n,
                DiagID::SC123E,
                f"'.{nm}' names an enum variant, but nothing here gives it an enum type; write the enum's name before it",
            )

            return &null
        }

        var en: *EnumDecl? = self.dyn()->_enum_of(st)
        if en == &null {
            self._type_fields_unknown(n->fields)
            if st->is_dependent() && self.dyn()->tu.record_decl(st) == &null {
                self.dyn()->mark_unknown(n)
                return &null
            }

            self.dyn()->fail(
                n,
                DiagID::SC123E,
                f"'.{nm}' names an enum variant, but the expected type is '{self.dyn()->tu.str(st)}', not an enum",
            )

            return &null
        }

        var idx: i32 = self.dyn()->tu.variant_named(unwrap!(en), nm.copy())
        if idx < 0 {
            self._type_fields_unknown(n->fields)
            self.dyn()->fail(
                n,
                DiagID::SC123E,
                f"'{self.dyn()->tu.str(st)}' has no variant named '{nm}'",
            )

            return &null
        }

        return self._check_variant(
            n,
            unwrap!(en),
            idx as usize,
            st,
            n->has_braces,
            n->fields,
        )
    }

    /// Check one variant construction, written as `n`, and record it: the
    /// variant on `n` (`variant_decl`) and on each field the payload field
    /// it fills (`field_decl`). VariantInitLowering builds the node from
    /// those. `rec` is the enum type the construction has: the head's, or
    /// the expected type for `.V`.
    ///
    /// The payload FieldDecls are read off the variant itself, not looked up
    /// in a scope: they are the variant's own, and the enum's layout and the
    /// match lowering both key on their identity. Each written field is
    /// matched by name and typed against its field seen through `rec`, as
    /// _init_fields does for a generic record. A field the payload lacks is
    /// _init_fields' SC040E; a field given twice, a field left out, braces on
    /// a variant without a payload and none on one with a payload are SC131E.
    priv fn _check_variant(self,
                           n:      *Expr,
                           en:     *EnumDecl,
                           idx:    usize,
                           rec:    *Type?,
                           braces: bool,
                           fields: FrozenList<Expressions::InitField>) -> *Type? {
        var *v         = en->variants[idx]
        var nm: string = f"{self.dyn()->tu.decl_name(en)}::{self.dyn()->tu.decl_name(v)}"

        var np = v->payload.size()

        if np == 0 && braces {
            self._type_fields_unknown(fields)
            self.dyn()->sc->diag->report(
                DiagID::SC131E,
                n->range.start,
                f"'{nm}' carries no payload; write it without braces",
            ).first(n->range)->note(
                DiagCode(DiagID::SC131N),
                v->range.start,
                "declared here without a payload",
            )->emit()
            self.dyn()->poison_only(n)
            return &null
        }

        if np > 0 && !braces {
            self.dyn()->sc->diag->report(
                DiagID::SC131E,
                n->range.start,
                f"'{nm}' carries a payload; give its fields in braces after the name",
            ).first(n->range)->note(
                DiagCode(DiagID::SC131N),
                v->range.start,
                "declared here with its payload",
            )->emit()
            self.dyn()->poison_only(n)
            return &null
        }

        // A pack-expanded variant is one variant per element at a concrete
        // instance; which one is built is the payload's type (VariadicEnum).
        var ve           = VariadicEnum(self.dyn()->sc)
        var pes: [*Type]
        if v->is_pack_expansion {
            var vn = self.dyn()->tu.decl_name(v)
            if rec == &null || !ve.elems(rec, &pes) {
                self._type_fields_unknown(fields)
                var b = self.dyn()->sc->diag->report(
                    DiagID::SC116E,
                    n->range.start,
                    f"building pack-expanded variant '{nm}' at a type that depends on a generic parameter is not supported yet",
                )

                b.first(
                    n->range,
                    "which element this builds is known only per instance",
                )

                b.note(
                    DiagCode(DiagID::SC116N),
                    v->range.start,
                    "the variant is expanded over the pack here",
                )->child_first(v->range)
                b.emit()
                self.dyn()->poison_only(n)
                return &null
            }

            if pes.size() == 0 {
                self._type_fields_unknown(fields)
                var b = self.dyn()->sc->diag->report(
                    DiagID::SC255E,
                    n->range.start,
                    f"'{self.dyn()->tu.str(rec)}' has no '{vn}' variant: its pack is empty",
                )

                b.first(n->range)
                b.note(v->range.start, "one variant per element of the pack")->child_first(
                    v->range,
                )

                b.emit()
                self.dyn()->poison_only(n)
                return &null
            }
        }

        // Per payload field: the initializer written for it.
        var given = llvm::SmallVector<unsafe *Expressions::InitField, 8>()
        for var k: usize = 0; k < np; ++k {
            given.push_back(&null)
        }

        var ok = true
        for var i: usize = 0; i < fields.size(); ++i {
            var *f          = fields.get(i)
            var spelled     = self.dyn()->sc->ctx->get_spelling(f->name)
            var k:      i32 = -1
            for var j: usize = 0; j < np; ++j {
                if self.dyn()->tu.decl_name(v->payload[j]) == spelled {
                    k = (j as i32)
                    break
                }
            }

            if k < 0 {
                self.dyn()->type_of(f->value, &null)
                self.dyn()->sc->diag->report(
                    DiagID::SC040E,
                    f->range.start,
                    f"'{nm}' has no field named '{spelled}'",
                ).first(f->range)->emit()
                ok = false
                continue
            }

            var uk = (k as usize)
            if given[uk] != &null {
                self.dyn()->type_of(f->value, &null)
                self._given_twice(spelled, nm, f->range, given[uk]->range, true)
                ok = false
                continue
            }

            given[uk] = unsafe (f as unsafe *Expressions::InitField)

            var *fd = v->payload[uk]
            // A field naming the pack is typed on its own; its type picks the
            // element, against which it is checked below.
            if v->is_pack_expansion && ve.is_pack_field(fd) {
                self.dyn()->type_of(f->value, &null)
                continue
            }

            var *ft? = if (fd->type_ != &null) => (unwrap!(fd->type_)->canonical) else => &null
            if ft != &null {
                ft = self.dyn()->ded_scratch()->member_through(rec, ft)
            }

            self.dyn()->push_null_target(unwrap!(f->value), fd->type_, fd)
            self.dyn()->type_of(f->value, ft)
            self.dyn()->pop_null_target()
            if self.dyn()->reject_slice_literal(unwrap!(f->value), "stored in a field", ft) {
                ok = false
                continue
            }

            if ft != &null && self.dyn()->reject_array_copy(unwrap!(f->value), ft) {
                ok = false
                continue
            }

            // A dependent value into a concrete field: as for a record.
            var *vt? = unwrap!(f->value)->type_
            if vt != &null
                && vt->is_dependent()
                && (ft == &null || !ft->is_dependent())
                && !self.dyn()->never_converts(vt, ft) {
                continue
            }

            if ft != &null && !self.dyn()->check_convertible(f->value, ft) {
                ok = false
            }
        }

        for var k: usize = 0; k < np; ++k {
            if given[k] != &null {
                continue
            }

            var *fd   = v->payload[k]
            var fname = self.dyn()->tu.decl_name(fd)
            self.dyn()->sc->diag->report(
                DiagID::SC131E,
                n->range.start,
                f"'{nm}' is missing field '{fname}'",
            ).first(n->range)->note(
                DiagCode(DiagID::SC131N),
                fd->range.start,
                declared_here(),
            )->emit()
            ok = false
        }

        if !ok {
            self.dyn()->poison_only(n)
            return &null
        }

        var pick: i32 = -1
        if v->is_pack_expansion {
            pick = self._init_pick_element(
                n,
                v,
                rec,
                nm,
                Slice<const unsafe *Expressions::InitField>(
                    given.data(),
                    given.size(),
                ),
                &ve,
                pes,
            )

            if pick < 0 {
                self.dyn()->poison_only(n)
                return &null
            }
        }

        // Only now, every field matched exactly once: a failed construction
        // carries no fact for a later pass to build from.
        for var k: usize = 0; k < np; ++k {
            given[k]->field_decl = v->payload[k]
        }

        self._set_variant_decl(n, v)
        if isa<Expressions::NamedInitializerExpr>(n) {
            cast<Expressions::NamedInitializerExpr>(n)->variant_pack = pick
        }

        n->value_category = Expr::ValueCategory::RValue
        return rec
    }

    /// The element of pack-expanded `v` a construction builds: the one
    /// whose type every pack-typed field's value has exactly, else the one
    /// they all convert to; -1 after reporting none or several. Each value
    /// is then checked against the element picked.
    priv fn _init_pick_element(self,
                               n:        *Expr,
                               v:        *EnumVariantDecl,
                               rec:      *Type?,
                               const nm: string,
                               given:    [const unsafe *Expressions::InitField;],
                               ve:       *VariadicEnum,
                               pes:      [const *Type;]) -> i32 {
        var pick: i32     = -1
        var vals: [*Expr]
        for var k: usize = 0; k < v->payload.size(); ++k {
            if !ve->is_pack_field(v->payload[k]) {
                continue
            }

            var e: *Expr? = (given)[k]->value
            if unwrap!(e)->is_poisoned() {
                return -1
            }

            if unwrap!(e)->type_ == &null {
                self.dyn()->sc->diag->report(
                    DiagID::SC256E,
                    unwrap!(e)->range.start,
                    f"the type of this value decides which '{nm}' is built, and it is not known here",
                ).first(unwrap!(e)->range)->emit()
                return -1
            }

            vals.push(unwrap!(e))
        }

        if vals.size() == 0 { // PackChecking: a pack-expanded payload names the pack.
            return if (pes.size() == 1) => (0) else => -1
        }

        // Exact: every value's own type is the one element.
        for var i: usize = 0; i < vals.size(); ++i {
            var k = ve->exact(rec, vals[i]->type_)
            if k < 0 || pick >= 0 && k != pick {
                pick = -1
                break
            }

            pick = k
        }

        // Else the one element every value converts to.
        if pick < 0 {
            var hits: usize = 0
            for var k: usize = 0; k < pes.size(); ++k {
                var all = true
                for var i: usize = 0; i < vals.size(); ++i {
                    var vt: *Type? = vals[i]->type_
                    if !self.dyn()->conv.convertible(unwrap!(vt), (pes)[k]) {
                        all = false
                        break
                    }
                }

                if all {
                    hits += 1
                    pick = (k as i32)
                }
            }

            if hits != 1 {
                var what = self.dyn()->tu.str(vals[0]->type_)
                var msg = if (hits == 0) => (f"no '{nm}' of '{self.dyn()->tu.str(rec)}' holds a '{what}'")
                          else => f"a '{what}' fits more than one '{nm}' of '{self.dyn()->tu.str(rec)}'; the payload's type must pick one"
                var b = self.dyn()->sc->diag->report(
                    DiagID::SC256E,
                    vals[0]->range.start,
                    msg.copy(),
                )

                b.first(vals[0]->range, "the payload's type picks the variant")
                b.note(
                    v->range.start,
                    f"its variants here: {ve->describe(rec, v)}",
                )->child_first(v->range)

                b.emit()
                return -1
            }
        }

        for var i: usize = 0; i < vals.size(); ++i {
            if !self.dyn()->check_convertible(vals[i], (pes)[pick as usize]) {
                return -1
            }
        }

        return pick
    }

    /// The one writer of `variant_decl`, on whichever node the construction
    /// was written as.
    priv fn _set_variant_decl(self, n: *Expr, v: *Decl) {
        if isa<Expressions::NamedInitializerExpr>(n) {
            cast<Expressions::NamedInitializerExpr>(n)->variant_decl = v
            return
        }

        if isa<ChainExpr>(n) {
            cast<ChainExpr>(n)->variant_decl = v
            return
        }

        if isa<NamedIdentExpr>(n) {
            cast<NamedIdentExpr>(n)->variant_decl = v
            return
        }

        kairo::std::ice_fail(
            "ControlTyping: a variant construction written as neither an initializer nor a name",
        )
    }

    /// Every field value typed with nothing expected: the construction failed
    /// before its fields could be matched, and each value still needs a
    /// terminal state.
    priv fn _type_fields_unknown(self, fields: FrozenList<Expressions::InitField>) {
        for var i: usize = 0; i < fields.size(); ++i {
            self.dyn()->type_of(fields.get(i)->value, &null)
        }
    }

    /// # keyword expressions

    fn type_sizeof(self, n: *Expressions::SizeOfExpr, expected: *Type?) -> *Type? {
        return self._type_size_align(n, n->type_arg)
    }

    fn type_alignof(self, n: *Expressions::AlignOfExpr, expected: *Type?) -> *Type? {
        return self._type_size_align(n, n->type_arg)
    }

    /// An expression operand (`sizeof e`, held as `typeof e`) takes its
    /// type here, unevaluated, as a variable's `typeof` does.
    priv fn _type_size_align(self, n: *Expr, operand: *Type) -> *Type? {
        if !is_null_addr(operand) && isa<TypeOfType>(operand) {
            self.dyn()->resolve_typeof_type(operand)
        }

        if !is_null_addr(operand) && operand->is_poisoned() {
            self.dyn()->poison_only(n)
            return &null
        }

        if !is_null_addr(operand) {
            self.dyn()->type_runtime_extents(operand)
        }

        return self.dyn()->tu.builtin(BuiltinKind::USize)
    }

    /// `is_trivially_copyable!(T)` and its kin: a bool C++ computes (Compiler/Spec/Eval.md
    /// 4.2b); a dependent T is fine, the instance's C++ answers it.
    fn type_type_trait(self, n: *Expressions::TypeTraitExpr, expected: *Type?) -> *Type? {
        if !is_null_addr(n->type_arg) && n->type_arg->is_poisoned() {
            self.dyn()->poison_only(n)
            return &null
        }

        // The right side of `typeof A == i32?`: no fact, a type-denoting
        // node like `typeof T`, which the comparison reads (OperatorTyping).
        if n->fact == Expressions::TypeTraitKind::Itself {
            var c: *Type? = n->type_arg->canonical
            if c == &null {
                self.dyn()->mark_unknown(n)
                return &null
            }

            self.dyn()->note_type_expr(n, c)
            return &null
        }

        return self.dyn()->tu.builtin(BuiltinKind::Bool)
    }

    /// `typeof x` in expression position yields a TypeInfo value; the docs
    /// route that through the reflection library. Until it exists the
    /// operand is typed, `resolved_type` is written (the operand's declared
    /// type, TypeUtil::typeof_operand_type), and the expression is a
    /// type-denoting head (usable as `typeof(x)::Foo` or a ctor).
    fn type_typeof(self, n: *Expressions::TypeOfExpr, expected: *Type?) -> *Type? {
        var t: *Type? = self.dyn()->type_of(n->operand, &null)
        if t == &null {
            // A type operand (`typeof T`, `typeof Foo`) has no value type by
            // design but denotes one: `typeof T` names T. Returning with no
            // note left the node in no terminal state, which finish() reports
            // as an internal error (`eval if typeof T == X`). Asked
            // before propagate: a bare primitive (`typeof u32`) is
            // "unknown" to N on purpose, yet names its builtin.
            var d: *Type? = self.dyn()->denoted_type(n->operand)
            if d != &null {
                n->resolved_type = d
                self.dyn()->note_type_expr(n, d)
                return &null
            }
        }

        if self.dyn()->propagate(n, n->operand) {
            return &null
        }

        if t == &null {
            return &null
        }

        var ft: *Type? = self.dyn()->fn_value_decay(n->operand, unwrap!(t))
        var ot: *Type? = self.dyn()->tu.typeof_operand_type(ft)
        n->resolved_type = ot
        self.dyn()->note_type_expr(n, ot)
        return &null
    }

    /// `offsetof`. The type form (ChainBinding set type_arg) is a usize:
    /// its path is typed as a value of that type would read it, and `addr`
    /// is dropped untyped, so no later pass reads the type's name as a
    /// value. The object form is `addr`, `&operand` under `&`'s own rules,
    /// made raw as `unsafe &x` makes it; nothing is read from the object.
    fn type_offsetof(self, n: *Expressions::OffsetOfExpr, expected: *Type?) -> *Type? {
        self.dyn()->cb.enter_offsetof(n)
        if n->type_arg != &null {
            self.dyn()->type_of(n->operand, &null)
            self.dyn()->cb.leave_offsetof()
            n->addr = null
            if self.dyn()->propagate(n, n->operand) {
                return &null
            }

            return self.dyn()->tu.builtin(BuiltinKind::USize)
        }

        if n->addr == &null {
            self.dyn()->cb.leave_offsetof()
            self.dyn()->mark_unknown(n)
            return &null
        }

        var t: *Type? = self.dyn()->type_of(unwrap!(n->addr), &null)
        self.dyn()->cb.leave_offsetof()
        if self.dyn()->propagate(n, n->addr) {
            return &null
        }

        if t == &null {
            return &null
        }

        return self.raw_address(t)
    }

    /// An address `&x` made, as `unsafe &x` makes it: the same pointee
    /// behind a raw pointer. Anything that is no safe pointer is returned
    /// as it is.
    fn raw_address(self, t: *Type?) -> *Type? {
        if t != &null
            && self.dyn()->tu.pointee(t) != &null
            && !self.dyn()->tu.is_unsafe_ptr(unwrap!(t)) {
            return self.dyn()->sc->types->pointer(
                self.dyn()->tu.pointee(t),
                true,
            )
        }

        return t
    }

    fn type_eval(self, n: *Expressions::EvalExpr, expected: *Type?) -> *Type? {
        var t: *Type? = self.dyn()->type_of(n->operand, expected)
        if self.dyn()->propagate(n, n->operand) {
            return &null
        }

        return t
    }

    /// The operand is unsafe context for raw operations, and a call or a
    /// subscript written directly after the prefix is the one that may
    /// select an unsafe overload (OverloadResolution::unsafe_target).
    fn type_unsafe(self, n: *Expressions::UnsafeExpr, expected: *Type?) -> *Type? {
        var target: *Expr? = null
        if !n->grouped {
            target = n->operand
        }

        var outer_target: *Expr? = self.dyn()->ovl.enter_unsafe(target)
        var t:            *Type? = self.dyn()->type_of(n->operand, expected)
        self.dyn()->ovl.leave_unsafe(outer_target)
        if self.dyn()->propagate(n, n->operand) {
            return &null
        }

        // A subscript the prefix is written on, used as a place (`unsafe
        // v[i] = x`, `&unsafe v[i]`, a receiver), is that place on its unsafe
        // form. Read for its value, and for any other operand, the prefix
        // makes a value. An address taken through the read form (`*const T`
        // is the target) is marked no place: OperatorTyping::type_unary
        // makes the prefix one. A receiver that settles on the read form is
        // MemberTyping::_demote's.
        var *s? = subscript_of(n)
        if s != &null && s->place_ctx != (Expressions::PlaceCtx::Read as u8) {
            n->value_category = s->value_category
        }

        // `unsafe &x` is how a safe binding becomes a raw pointer (c-c++.md):
        // the address leaves AMT, so its type is `unsafe *T`, not the `*T`
        // plain `&x` makes. Without this a C `T *` parameter, which imports
        // as `unsafe *T`, could not be reached from a safe binding at all.
        var u: *Expressions::UnaryOperatorExpr? = dyn_cast<Expressions::UnaryOperatorExpr>(
            n->operand,
        )

        if u != &null && u->is_prefix() && u->op_token.kind == TokenKind::OpAmp {
            return self.raw_address(t)
        }

        return t
    }

    /// `({ s0; s1; e })`: a prvalue of the last statement's expression.
    ///
    /// The leading statements go through the ordinary statement typer, in
    /// order, BEFORE the value: `e` may read a local whose type they infer.
    /// The value is typed here rather than by dispatching the whole block,
    /// because only this arm can hand it `expected`. `var x: u8 = ({ 5 })`
    /// must type the literal as u8, and type_of is memoized, so a later
    /// dispatch could not correct it.
    ///
    /// Prvalue, like the GNU extension it emits as: a reference-typed value
    /// (an imported `T&` call) yields its referent, and top-level cv drops. A
    /// fixed array is rejected: it would be a copy out of the block, which
    /// Kairo does not do implicitly (see reject_array_copy).
    fn type_stmt_expr(self, n: *Expressions::StmtExpr, expected: *Type?) -> *Type? {
        var *body = n->body
        var count = if (!is_null_addr(body)) => (body->body.size()) else => 0
        // A `try` arm that leaves (`=> return v`, Compiler/Spec/Panic.md#try-and-arms): the jump is
        // typed as the statement it is, and the arm is `!`, so it fits beside
        // arms of any type and the flow after it is dead.
        if n->is_jump {
            if count > 0 {
                self.dyn()->type_block_stmts(body, count)
                self.dyn()->flow.block_leave(body)
            }

            n->value_category = Expr::ValueCategory::RValue
            return self.dyn()->tu.builtin(BuiltinKind::Never)
        }

        // The parser guarantees a trailing ExpressionStmt for source forms and
        // SequenceLowering builds one; anything else is a malformed tree.
        var last_stmt: *Stmt? = if (count > 0) => (body->body[count - 1]) else => &null
        if last_stmt == &null || !isa<ExpressionStmt>(last_stmt) {
            self.dyn()->fail(
                n,
                DiagID::SC089E,
                "statement expression has no trailing value expression",
            )

            return &null
        }

        self.dyn()->type_block_stmts(body, count - 1)
        var *value        = cast<ExpressionStmt>(last_stmt)->expr
        var t:     *Type? = self.dyn()->type_of(value, expected)
        // the block ends after its value: a `finally` in it runs there.
        self.dyn()->flow.block_leave(body)
        if self.dyn()->propagate(n, value) {
            return &null
        }

        if t == &null {
            self.dyn()->mark_unknown(n)
            return &null
        }

        if isa<CXXLValueRefType>(t) {
            t = cast<CXXLValueRefType>(t)->referee
        } else if isa<CXXRValueRefType>(t) {
            t = cast<CXXRValueRefType>(t)->referee
        }

        t = canon_unqual(t)

        if isa_and_present<FixedArrayType>(t) {
            self.dyn()->fail(
                n,
                DiagID::SC089E,
                f"a statement expression cannot yield an array ('{self.dyn()->tu.str(t)}'); an array is not copied implicitly",
            )

            return &null
        }

        n->value_category = Expr::ValueCategory::RValue
        return t
    }

    fn type_delete(self, n: *Expressions::DeleteExpr, expected: *Type?) -> *Type? {
        var t: *Type? = self.dyn()->type_of(n->operand, &null)
        if self.dyn()->propagate(n, n->operand) {
            return &null
        }

        // `delete v[i]` on a `vector<*T>`: the operand is an imported
        // `T*&`, read as its value (as_value), a pointer like any other.
        if t != &null
            && self.dyn()->tu.pointee(
                self.dyn()->tu.strip_nullable(self.dyn()->tu.as_value(t)),
            ) == &null {
            self.dyn()->fail(
                n,
                DiagID::SC090E,
                f"'delete' requires a pointer, not '{self.dyn()->tu.str(t)}'",
            )

            return &null
        }

        return self.dyn()->tu.builtin(BuiltinKind::Void)
    }

    /// `@cxx::new T(args)` / `@cxx::new [T; n]`: an `unsafe *T` (c-cpp-memory.mdx).
    /// The single form's `T(args)` is typed as any construction, so the
    /// constructor is the one `T(args)` would call; the array form's count is
    /// any integer, as C++'s `new T[n]` takes. `@create T(args)` is the single
    /// form with a storage call, typed first, and is a safe `*T`.
    fn type_cxx_new(self, n: *Expressions::CxxNewExpr, expected: *Type?) -> *Type? {
        var elem: *Type? = null
        if n->is_array() {
            self.dyn()->type_of(n->elem_size, &null)
            if self.dyn()->propagate(n, n->elem_size) {
                return &null
            }

            var *et? = n->elem_type()
            if et == &null || et->canonical == &null {
                self.dyn()->mark_unknown(n)
                return &null
            }

            elem = et->canonical
            var ct: *Type? = self.dyn()->type_of(
                n->count,
                self.dyn()->tu.builtin(BuiltinKind::USize),
            )

            if self.dyn()->propagate(n, n->count) {
                return &null
            }

            if ct != &null && !self.dyn()->tu.is_integer(self.dyn()->tu.as_value(ct)) {
                self.dyn()->fail(
                    n,
                    DiagID::SC372E,
                    f"the count of '{LangAttrs::at(LangAttrs::cxx_mem())}::{LangAttrs::cxx_new()} [T; n]' is an integer, not '{self.dyn()->tu.str(ct)}'",
                )

                return &null
            }
        } else {
            if n->storage != &null {
                self.dyn()->type_of(n->storage, &null)
                if self.dyn()->propagate(n, n->storage) {
                    return &null
                }

                // under a prefix the value takes the construction's place
                // and the prefix stays around it (construction_of)
                var lone: *Expr? = self._lone_created_value(n)
                var pre: *Expressions::UnsafeExpr? = dyn_cast_if_present<Expressions::UnsafeExpr>(
                    n->init,
                )

                if lone != &null && pre != &null && construction_of(n->init) != n->init {
                    unwrap!(pre)->operand = unwrap!(lone)
                } else if lone != &null {
                    n->init = lone
                }
            }

            // `unsafe T(x)` as the operand is typed as written, so the prefix
            // selects T's constructor as a direct `unsafe T(x)` does
            var t: *Type? = self.dyn()->type_of(n->init, &null)
            // `T(args)` no bound of T grants is the instance's call and has
            // no type (CallTyping::_param_ctor_call), but what it builds is a
            // T. Asked before propagate, which makes `n` unknown for it.
            var call: *Expressions::CallExpr? = dyn_cast_if_present<Expressions::CallExpr>(
                construction_of(n->init),
            )

            if t == &null && call != &null && !call->is_poisoned() {
                var head: *NamedIdentExpr? = dyn_cast_if_present<NamedIdentExpr>(
                    call->callee,
                )

                if head != &null && isa_and_present<GenericParamDecl>(head->resolved_decl) {
                    t = self.dyn()->denoted_type(head)
                }
            }

            if t == &null {
                if !self.dyn()->propagate(n, n->init) {
                    self.dyn()->mark_unknown(n)
                }

                return &null
            }

            self.dyn()->propagate(n, n->init)

            elem = canon_unqual(self.dyn()->tu.as_value(t))
        }

        n->value_category = Expr::ValueCategory::RValue
        return self.dyn()->sc->types->pointer(elem, n->storage == &null)
    }

    /// `@create T(v)` where `v` is already a T: `v` itself is built in the
    /// block, a temporary in place and a place as `var x: T = v` takes it
    /// (MoveCheck::traverse_cxx_new_expr: a COPY place copied, a MOVE local
    /// or param moved), so a T that declares no constructor taking a T (an
    /// enum, a class whose transfer constructor is implicit) still reaches
    /// the heap this way. Going through `T(v)` instead is SC038E for those.
    /// Null for any other construction.
    priv fn _lone_created_value(self, n: *Expressions::CxxNewExpr) -> *Expr? {
        var call_or: *Expressions::CallExpr? = dyn_cast_if_present<Expressions::CallExpr>(
            construction_of(n->init),
        )

        var st_or: *Expressions::CallExpr? = dyn_cast_if_present<Expressions::CallExpr>(
            n->storage,
        )

        if call_or == &null || st_or == &null {
            return &null
        }

        var call: *Expressions::CallExpr = unwrap!(call_or)
        var st:   *Expressions::CallExpr = unwrap!(st_or)
        if call->args.size() != 1 {
            return &null
        }

        var id_or: *NamedIdentExpr? = dyn_cast_if_present<NamedIdentExpr>(
            st->callee,
        )

        if id_or == &null {
            return &null
        }

        var id: *NamedIdentExpr = unwrap!(id_or)
        if id->generic_args.size() == 0 {
            return &null
        }

        var want: *Type? = canon_unqual(id->generic_args.get(0)->ty->canonical)
        var arg:  *Expr  = call->args[0]
        var at:   *Type? = self.dyn()->type_of(arg, &null)
        if want == &null || at == &null {
            return &null
        }

        var have: *Type? = canon_unqual(self.dyn()->tu.as_value(at))
        if have != want {
            return &null
        }

        return arg
    }

    fn type_constraint(self, n: *Expr, expected: *Type?) -> *Type {
        // `T impl I` / `T derives B` in a requires clause: bool at compile time.
        // The operands are types (already T-resolved) or a lhs expr naming one.
        if isa<Expressions::ConstraintExpr>(n) {
            var *c = cast<Expressions::ConstraintExpr>(n)
            if !is_null_addr(c->lhs) {
                self.dyn()->type_of(c->lhs, &null)
            }
        }

        var b: *Type? = self.dyn()->tu.builtin(BuiltinKind::Bool)

        return unwrap!(b)
    }
}
