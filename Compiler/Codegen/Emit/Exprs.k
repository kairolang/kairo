/// --- The Kairo Project ------------------------- Codegen/Emit/Exprs.k --- ///
///
///   EmitIR, part: the expression dispatcher, and the forms too small for a
///   file of their own: constraints, pack expansions, subscripts, `if`
///   expressions, `new`, closures and their capture lists, PanicLowering's
///   panic operations, and type operands.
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
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Shims.hh"
ffi "c++" import "clang/Basic/TokenKinds.h"
ffi "c++" import "vector"

import AST::DeclFacts::{
    decl_pattern,
    param_type_pack_param,
}
import AST::ExprFacts::{
    checked_array_index,
    construction_of,
    generic_closure_of,
    if_of_lvalues,
    runtime_array_of,
}
import AST::Kind::DeclKind::to_string
import AST::Kind::ExprKind::{
    ExprKind,
    to_string,
}
import AST::Kind::StmtKind::to_string
import AST::Kind::TypeKind::{
    TypeKind,
    to_string,
}
import AST::LangItems::{
    LowerTargets,
    to_string,
    tuple_field_name,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    RecordType,
    builtin_info,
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
    InterfaceDecl,
    LocalDtor,
    ParamDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    AlignOfExpr,
    AnonInitializerExpr,
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    CaptureMode,
    ClosureExpr,
    ConstraintExpr,
    CxxNewExpr,
    DeleteExpr,
    EvalExpr,
    IfExpr,
    ImplicitBoundaryCastExpr,
    InitListExpr,
    NamedInitializerExpr,
    OffsetOfExpr,
    PackExpansionExpr,
    PanicOp,
    PanicOpExpr,
    ParenExpr,
    SizeOfExpr,
    StmtExpr,
    SubscriptExpr,
    TupleLiteralExpr,
    TypeCastExpr,
    TypeTraitExpr,
    UnaryOperatorExpr,
    UnsafeExpr,
    VariantInitExpr,
    type_trait_cxx,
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
import AST::Node::Types::{
    FunctionPointerType,
    PointerType,
}
import AST::ParamMode::ParamMode
import Codegen::CodegenICE::codegen_stop
import Codegen::Emit::Calls
import Codegen::Emit::Convert
import Codegen::Emit::Ctors
import Codegen::Emit::Decls
import Codegen::Emit::EmitIR::EmitIR
import Codegen::Emit::Forms
import Codegen::Emit::Lanes
import Codegen::Emit::Literals
import Codegen::Emit::Locals
import Codegen::Emit::Names
import Codegen::Emit::Operators
import Codegen::Emit::Stmts
import Codegen::Plan::Visitors::CaptureWrites
import Codegen::Spell::Records::CxxHeap
import Codegen::Spell::Spell::Speller
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Type::TargetFeatures::file_line_text
import Support::NullAddr::is_null_addr

extend EmitIR {
    /// `sizeof t` / `alignof t`. `kq` is the instance's own query, where
    /// only an instance knows whether `t` is zero-sized
    /// (SizeOfExpr::instance_sized).
    priv fn _size_align(self, e: *Expr, t: *Type, size: bool, const kq: string) {
        if runtime_array_of(t) != &null {
            self._ice(
                e->range,
                "EmitIR: 'sizeof' or 'alignof' of a runtime array; RuntimeArrayLowering owns it",
            )
        }

        var kw = if (size) => ("sizeof(") else => "alignof("
        var ts = self._spell._type(t)
        self._cg->out()->spell(
            e->range,
            if (kq.size() == 0) => (kw + ts + ")") else => "::" + kq + "<" + ts + ">",
        )
    }

    /// `offsetof`: the object form is its `&operand`, the raw pointer and
    /// the safe one being one pointer to the backend. The type form is
    /// `__builtin_offsetof` over the type and the field steps after it. The
    /// `typeof` tells its warnings from those about an offset codegen asks
    /// for (ClangDiagAdapter).
    priv fn _offsetof(self, n: *OffsetOfExpr) {
        if n->type_arg == &null {
            if n->addr == &null {
                self._ice(n->range, "EmitIR: an offsetof with no operand")
                return
            }

            self.emit(unwrap!(n->addr))
            return
        }

        // folded (EnumLayoutLowering): no backend offsetof, so no access check on a priv field
        if n->is_folded {
            self._cg->out()->spell(
                n->range,
                "static_cast<" + builtin_info(BuiltinKind::USize)->cxx + f">({n->folded}ULL)",
            )

            return
        }

        var *ch? = dyn_cast<ChainExpr>(n->operand)
        if ch == &null {
            self._ice(
                n->range,
                "EmitIR: offsetof of a type whose path is no chain",
            )

            return
        }

        self._cg->out()->spell(
            n->range,
            "__builtin_offsetof(__typeof__(" + self._spell._type(n->type_arg) + "),",
        )

        for var i = (n->path_start as usize); i < ch->steps.size(); ++i {
            if i > (n->path_start as usize) {
                self._cg->out()->spell(n->range, ".")
            }

            // a type path is never lowered, so `t.1` still has no name here
            var *st = ch->steps.get(i)
            if st->is_tuple_index() {
                self._cg->out()->spell(
                    st->range,
                    tuple_field_name(st->index as usize),
                )
            } else {
                self._member_name(st)
            }
        }

        self._cg->out()->spell(n->range, ")")
    }

    /// A character literal is its own bytes with C++'s `U` prefix: a
    /// `char` is a Unicode scalar value and lowers to `char32_t`, and a
    /// plain `'...'` is a one-byte `char` literal, which clang rejects for
    /// any character past U+007F (`'\u00e9'`, `'漢'`). C++ reads every
    /// other escape as Kairo does, `\xHH` included (one code unit of a
    /// `U` literal is the code point). `'\{'` and `'\}'` are the two it does
    /// not know (the lexer accepts them with S022W), so those are spelled
    /// as the brace itself. A literal a macro expansion carries (a body
    /// token or a literal argument) is read where it was written: its own
    /// range is the invocation's, whose bytes (`L!`) are no literal. The
    /// token keeps the invocation's range as its location.
    priv fn _char_lit(self, n: *CharacterLiteralExpr) {
        var text = self._cg->ctx->sm->get_text(
            self._cg->ctx->written_range(n->token),
        )

        var cxx_v = "U"
        if text.size() == 4
            && text.data()[1] == 0x5c
            && (text.data()[2] == 0x7b || text.data()[2] == 0x7d) {
            cxx_v += "'"
            cxx_v.push(text.data()[2])
            cxx_v += "'"
        } else {
            cxx_v += text
        }

        self._cg->out()->create_char(n->token.range, &cxx_v)
    }

    /// # Expressions

    /// `e`, which the typer refused. It has said so already, except in a
    /// branch of an `eval if` that compares types: the error is reported here
    /// and ends the compile. Never returns
    prot fn _refused(self, e: *Expr) {
        var *t? = self._type_test
        if t == &null {
            self._ice(
                e->range,
                "EmitIR: poisoned expr reached codegen; sema gate failure",
            )

            return
        }

        var b = self._cg->ctx->diag_sink.report(
            DiagCode(DiagID::SC001E),
            e->range.start,
            "this expression does not type-check",
        )

        b.first(e->range)
        b.note(
            DiagCode(DiagID::SC001N),
            t->range.start,
            "a type parameter compared here keeps its general type in the branch; to use a value as the type it is compared with, write an overload for that type",
        )->child_first(t->range)
        b.emit()
        codegen_stop(self._cg->ctx)
    }

    fn emit(self, e: *Expr) {
        if is_null_addr(e) {
            kairo::std::ice_fail("EmitIR: null expr reached codegen")
        }

        if e->kind == ExprKind::RecoveryExpr || e->is_poisoned() {
            self._refused(e)
        }

        match e->kind {
            case ExprKind::IntegerLiteralExpr {
                self._int_lit(cast<IntegerLiteralExpr>(e))
            } case ExprKind::FloatingLiteralExpr {
                self._float_lit(cast<FloatingLiteralExpr>(e))
            } case ExprKind::CharacterLiteralExpr {
                self._char_lit(cast<CharacterLiteralExpr>(e))
            } case ExprKind::BooleanLiteralExpr {
                self._cg->out()->spell(e->range, (if (cast<BooleanLiteralExpr>(e)->value) => ("true") else => "false"))
            } case ExprKind::NullLiteralExpr {
                self._cg->out()->spell(e->range, "nullptr")
            } case ExprKind::StringLiteralExpr {
                self._string(cast<StringLiteralExpr>(e))
            } case ExprKind::NamedIdentExpr {
                self._name(cast<NamedIdentExpr>(e))
            } case ExprKind::ChainExpr {
                self._chain(cast<ChainExpr>(e))
            } case ExprKind::CallExpr {
                var *cn = cast<CallExpr>(e)
                var cw  = self._nopanic_call(cn)
                if cw {
                    self._nopanic_open(e->range, true)
                }

                self._call(cn)
                if cw {
                    self._nopanic_close(e->range)
                }
            } case ExprKind::ParenExpr {
                self._cg->out()->spell(e->range, "(")
                self.emit(cast<ParenExpr>(e)->inner)
                self._cg->out()->spell(e->range, ")")
            } case ExprKind::UnaryOperatorExpr {
                var *un = cast<UnaryOperatorExpr>(e)
                var uw  = self._nopanic_op_kind(e, self._duck_unary(un))
                if uw != 0 {
                    self._nopanic_open(e->range, uw == 2)
                }

                self._unary(un)
                if uw != 0 {
                    self._nopanic_close(e->range)
                }
            } case ExprKind::BinaryOperatorExpr {
                var *bn = cast<BinaryOperatorExpr>(e)
                var bw = self._nopanic_op_kind(
                    e,
                    self._duck_operand(bn->lhs) || self._duck_operand(bn->rhs),
                )

                if bw != 0 {
                    self._nopanic_open(e->range, bw == 2)
                }

                self._binary(bn)
                if bw != 0 {
                    self._nopanic_close(e->range)
                }
            } case ExprKind::AssignOperatorExpr {
                var *an = cast<AssignOperatorExpr>(e)
                var aw  = self._nopanic_op_kind(e, self._duck_compound(an))
                if aw != 0 {
                    self._nopanic_open(e->range, aw == 2)
                }

                self._assign(an)
                if aw != 0 {
                    self._nopanic_close(e->range)
                }
            } case ExprKind::TypeCastExpr {
                if cast<TypeCastExpr>(e)->disarms != &null {
                    self._disarm_site(cast<TypeCastExpr>(e))
                } else {
                    self._cast(cast<TypeCastExpr>(e))
                }
            } case ExprKind::ImplicitBoundaryCastExpr {
                var *n = cast<ImplicitBoundaryCastExpr>(e)
                if !self._array_view(n->original, n->target_type, &null) {
                    self._cast_to(n->target_type, n->original, "static_cast")
                }
            } case ExprKind::NamedInitializerExpr {
                self._init(e, cast<NamedInitializerExpr>(e)->fields)
            } case ExprKind::AnonInitializerExpr {
                self._init(e, cast<AnonInitializerExpr>(e)->fields)
            } case ExprKind::IfExpr {
                self._if_expr(cast<IfExpr>(e))
            } case ExprKind::SizeOfExpr {
                var *so = cast<SizeOfExpr>(e)
                self._size_align(
                    e,
                    so->type_arg,
                    true,
                    if (so->instance_sized) => (LowerTargets::kairo_sizeof()) else => "",
                )
            } case ExprKind::AlignOfExpr {
                var *ao = cast<AlignOfExpr>(e)
                self._size_align(
                    e,
                    ao->type_arg,
                    false,
                    if (ao->instance_sized) => (LowerTargets::kairo_alignof()) else => "",
                )
            } case ExprKind::OffsetOfExpr {
                self._offsetof(cast<OffsetOfExpr>(e))
            } case ExprKind::TypeTraitExpr {
                var *tt = cast<TypeTraitExpr>(e)
                self._cg->out()->spell(
                    e->range,
                    type_trait_cxx(tt->fact) + "(" + self._spell._type(
                        tt->type_arg,
                    ) + ")",
                )
            } case ExprKind::DeleteExpr {
                self._cxx_delete(cast<DeleteExpr>(e))
            } case ExprKind::CxxNewExpr {
                self._cxx_new(cast<CxxNewExpr>(e))
            } case ExprKind::UnsafeExpr {
                self.emit(cast<UnsafeExpr>(e)->operand)
            } case ExprKind::SubscriptExpr {
                var sw = self._nopanic_op_kind(e, false)
                if sw != 0 {
                    self._nopanic_open(e->range, sw == 2)
                }

                self._subscript(cast<SubscriptExpr>(e))
                if sw != 0 {
                    self._nopanic_close(e->range)
                }
            } case ExprKind::NamedArgExpr {
                self._ice(
                    e->range,
                    "EmitIR: named argument; CallLowering owns it",
                )
            } case ExprKind::MatchExpr {
                self._ice(e->range, "EmitIR: match MatchLowering left in place")
            } case ExprKind::TryCatchExpr {
                self._ice(
                    e->range,
                    "EmitIR: try expression; PanicLowering owns it",
                )
            } case ExprKind::RangeExpr {
                self._ice(
                    e->range,
                    "EmitIR: range; RangeLowering owns it (IterLowering for a loop's iterable)",
                )
            } case ExprKind::ClosureExpr {
                self._closure_expr(cast<ClosureExpr>(e))
            } case ExprKind::AwaitExpr {
                self._ice(e->range, "EmitIR: await; the async lowering owns it")
            } case ExprKind::UnwrapExpr {
                self._ice(e->range, "EmitIR: unwrap!; CoalesceLowering owns it")
            } case ExprKind::DefinedExpr {
                self._ice(e->range, "EmitIR: defined!; EvalIfFolding owns it")
            } case ExprKind::AttributedExpr {
                self._ice(
                    e->range,
                    "EmitIR: expression attribute; FeatureGateCheck gates every one",
                )
            } case ExprKind::PanicOpExpr {
                self._panic_op(cast<PanicOpExpr>(e))
            } case ExprKind::SpawnExpr {
                self._ice(e->range, "EmitIR: spawn; the async lowering owns it")
            } case ExprKind::ThreadExpr {
                self._ice(
                    e->range,
                    "EmitIR: thread; the async lowering owns it",
                )
            }

            // `eval e`: computed by C++ at compile time, in place (Compiler/Spec/Eval.md
            // §0); EvalUsageChecking made sure `e` can be.
            case ExprKind::EvalExpr {
                self._cg->out()->spell(e->range, "[&]() consteval { return (")
                self._eval_ctx += 1
                self.emit(cast<EvalExpr>(e)->operand)
                self._eval_ctx -= 1
                self._cg->out()->spell(e->range, "); }()")
            }

            // `xs...` (or `...xs`): C++'s own pack expansion, in an argument
            // list.
            case ExprKind::PackExpansionExpr {
                self._pack_expansion(cast<PackExpansionExpr>(e))
            } case ExprKind::ListLiteralExpr {
                self._ice(
                    e->range,
                    "EmitIR: list literal; ListLiteralLowering owns it",
                )
            } case ExprKind::InitListExpr {
                self._init_list(cast<InitListExpr>(e), false)
            } case ExprKind::VariantInitExpr {
                self._variant_init(cast<VariantInitExpr>(e))
            } case ExprKind::StmtExpr {
                self._stmt_expr(cast<StmtExpr>(e))
            } case ExprKind::SetLiteralExpr {
                self._ice(
                    e->range,
                    "EmitIR: set literal; the container migration owns it",
                )
            } case ExprKind::MapLiteralExpr {
                self._ice(
                    e->range,
                    "EmitIR: map literal; the container migration owns it",
                )
            } case ExprKind::TupleLiteralExpr {
                // `()`, the unit value; TupleLowering leaves it (no tuple type).
                if cast<TupleLiteralExpr>(e)->elements.size() == 0 {
                    self._cg->out()->spell(
                        e->range,
                        Speller::unit_spelling() + "{}",
                    )

                    return
                }

                self._ice(
                    e->range,
                    "EmitIR: tuple literal; TupleLowering owns it",
                )
            } case ExprKind::TypeOfExpr {
                self._ice(e->range, "EmitIR: typeof; TypeQueryLowering owns it")
            } case ExprKind::ConstraintExpr {
                self._constraint(cast<ConstraintExpr>(e))
            } case ExprKind::VerbatimExpr {
                self._ice(e->range, "EmitIR: verbatim span; tooling-only node")
            } default {
                self._ice(
                    e->range,
                    f"EmitIR: expression kind {to_string(e->kind)} is not in the core",
                )
            }
        }
    }

    /// `A impl I` as a value: the condition of a function-body `eval if`
    /// EvalIfFolding left to C++ (Compiler/Spec/NameResolution.md#expansion), decided once per
    /// instantiation by I's concept: `(::ns::I_c<A>)`, the conjunct
    /// Speller::requires_clause writes for a bound. Where the concept would
    /// hold of a type ConformanceChecking::conforms refuses, the instance
    /// carries the refused row and its witness fails the concept
    /// (ConformanceRow::refused), so the test and a bound agree. The taken
    /// branch may call I's members on A (ChainBinding's narrowed bounds); in a
    /// template the other branch is a discarded statement, never instantiated
    /// for an A that lacks them.
    /// EvalUsageChecking admits only `impl` over a generic parameter in an
    /// `eval if`; `P derives B` reaches here as a requires-clause predicate
    /// the function's head could not carry (EmitIR::_body's static_asserts)
    /// and is `(__is_base_of(B, P))`, Speller::derives_text: no concept, so
    /// it holds in a header read before C++20.
    priv fn _constraint(self, c: *ConstraintExpr) {
        var *e = c
        if c->is_derives() {
            var t = self._spell.derives_text(c, false)
            if t.size() == 0 {
                self._ice(
                    e->range,
                    "EmitIR: a 'derives' test of something other than a generic parameter",
                )
            }

            self._cg->out()->spell(e->range, "(" + t + ")")
            return
        }

        if is_null_addr(c->rhs) || c->rhs->canonical == &null {
            self._ice(
                e->range,
                "EmitIR: an 'impl' test whose interface did not resolve",
            )
        }

        var *rhs? = canon_unqual(c->rhs->canonical)
        if !isa_and_present<RecordType>(rhs) {
            self._ice(
                e->range,
                "EmitIR: an 'impl' test against a type that is not an interface",
            )
        }

        var *idecl? = Speller::rep(
            decl_pattern(Speller::rep(cast<RecordType>(unwrap!(rhs))->decl)),
        )

        if !isa_and_present<InterfaceDecl>(idecl) {
            self._ice(
                e->range,
                "EmitIR: an 'impl' test against a type that is not an interface",
            )
        }

        var *gp? = Speller::_bound_param(c)
        if gp == &null || gp->owner == &null {
            self._ice(
                e->range,
                "EmitIR: an 'impl' test of something other than a generic parameter",
            )
        }

        var subj = self._spell.tparam_name(unwrap!(gp), Speller::rep(unwrap!(gp)->owner))
        var args = self._spell.witness_args(subj, rhs)
        var cond = self._spell.concept_name(idecl) + args
        if Speller::concept_is_partial(cast<InterfaceDecl>(unwrap!(idecl))) {
            cond += " && !requires { typename " + self._spell.witness_name(
                idecl,
            ) + args + "::" + LowerTargets::witness_refused() + "; }"
        }

        self._cg->out()->spell(e->range, "(" + cond + ")")
    }

    /// `xs...` of a forwarding pack (`T&&... xs`, Speller::forwarding_pack)
    /// is `static_cast<T&&>(xs)...`: a named `T&&` is an lvalue, and
    /// as one it would copy into the next layer's `E&&` (or not bind at
    /// all, for a MOVE element). With T an rvalue element the cast is a
    /// move; a reference element collapses to its own kind. A `const` or
    /// `@inout` pack goes on as it is, and so does an expansion the pack is
    /// read again after (`reread`, MoveCheck): forwarding it would
    /// hand that later read moved-from elements. With `copies` the callee's
    /// `E&&` is fixed and binds no lvalue (EmitIR::_pack_fixed), so a const
    /// pack and one read again go as `static_cast<T>(xs)...`, a copy of each
    /// element.
    prot fn _pack_expansion(self, n: *PackExpansionExpr, copies: bool = false) {
        var *opnd = n->operand
        while !is_null_addr(opnd) && isa<ParenExpr>(opnd) {
            opnd = cast<ParenExpr>(opnd)->inner
        }

        var p: *ParamDecl? = null
        if !is_null_addr(opnd) && isa<NamedIdentExpr>(opnd) {
            p = dyn_cast_if_present<ParamDecl>(
                cast<NamedIdentExpr>(opnd)->resolved_decl,
            )
        }

        var moves = Speller::forwarding_pack(p) && !n->reread
        var *g?   = param_type_pack_param(p)
        if g != &null && (moves || copies && unwrap!(p)->mode != ParamMode::Inout) {
            self._cg->out()->spell(
                n->range,
                "static_cast<" + self._spell.pack_param_name(unwrap!(g)) + (if (moves) => ("&&>(")
                                                                            else => ">("),
            )

            self.emit(n->operand)
            self._cg->out()->spell(n->range, ")...")
            return
        }

        self.emit(n->operand)
        self._cg->out()->spell(n->range, "...")
    }

    /// A closure is a C++ lambda (Compiler/Spec/Codegen.md#emitir, Closures), wrapped in the
    /// `fn` value its type is:
    ///   captures nothing  `::__kairo_fn<R(A)>(+[](A a) -> R { ... })`
    ///   small             `::__kairo_fn<R(A)>::small([c...](A a) -> R { ... })`
    ///   captures          `::__kairo_fn<R(A)>::own(new auto([c...](A a) mutable -> R { ... }))`
    /// The capture list is ClosureCaptures' decision (_capture_list). A
    /// capturing lambda is `mutable`: a by-copy capture is the closure's
    /// own variable, which its body may assign and which keeps its value
    /// from one call to the next. `new auto(prvalue)` builds the lambda in
    /// its heap slot directly, so no temporary lambda copies a capture.
    /// A small closure (_closure_small) writes none of its captures, so it
    /// is not `mutable`, and the `fn` value holds it in its own state word
    /// when it fits: no allocation, and a call reads the capture from a
    /// register.
    priv fn _closure_expr(self, n: *ClosureExpr) {
        if !n->caps_resolved {
            self._ice(
                n->range,
                "EmitIR: a closure with no capture decision; ClosureCaptures must run",
            )
        }

        if n->body_block == &null {
            self._ice(
                n->range,
                "EmitIR: an expression-bodied closure; ExprBodyDesugar wraps it in a block",
            )
        }

        // A generic closure is a generic lambda, only ever the bare
        // initializer of its local (_generic_closure_local): its type names
        // its own parameters, which no `fn` value can hold.
        var generic = n->generic_params.size() > 0
        if generic && (n->generic_owner == &null || n != self._dc_bare) {
            self._ice(
                n->range,
                "EmitIR: a generic closure outside its local's initializer; FeatureGateCheck rejects it",
            )
        }

        var fp: *FunctionPointerType? = null
        if n->type_ != &null {
            var *t? = canon_unqual(n->type_)
            if t != &null && isa<FunctionPointerType>(t) {
                fp = cast<FunctionPointerType>(t)
            }
        }

        if fp == &null {
            self._ice_untyped(
                n,
                "EmitIR: a closure with no fn type; ExprTyper gate failure",
            )
        }

        var caps = self._capture_list(n)
        var head = "[" + caps + "]"
        if generic {
            head += self._spell.template_head(n->generic_owner, true)
        }

        head += "("
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if i > 0 {
                head += ", "
            }

            head += self._spell.closure_param(
                p,
                self._spell.param_name(p, self._owning_fid()),
            )
        }

        head += ")"
        // A closure is its own function built at its file's level:
        // the file's line, never the enclosing function's `@target`. clang
        // takes the attribute here, before `mutable`.
        head += Speller::target_attr(
            self._closure_line(),
            "",
            self._cg->opts.target_triple,
        )

        head += EmitIR::_frame_attr(n->dynamic_frame)

        var small = caps.size() > 0 && !unwrap!(fp)->is_raw && self._closure_small(n)
        if caps.size() > 0 && !small {
            head += " mutable"
        }

        // A closure is a Kairo frame like any function: noexcept unless
        // -funwind, and there too as an `@unwind(never)` pointer. A closure
        // cannot carry `@unwind` yet (an attribute before `fn` in expression
        // position is an expression attribute).
        if !self._cg->opts.unwind || unwrap!(fp)->is_noexcept {
            head += " noexcept"
        }

        var ret = "void"
        if !n->is_noreturn && n->return_type != &null {
            ret = self._spell._type(n->return_type)
        }

        if n->panic_result != &null {
            ret = self._spell._type(n->panic_result)
        }

        head += " -> " + ret

        var bare = n == self._dc_bare
        var wrap = ""
        if !generic {
            wrap = "::" + LowerTargets::fn_value() + "<" + self._spell.fn_signature(
                unwrap!(fp),
            ) + ">"
        }

        // C calls the lambda through a function of its own signature
        var c_fn = false
        // A raw closure (it captures nothing: ControlTyping::type_closure)
        // is the function pointer `+[]` gives, with no `fn` value around it.
        if unwrap!(fp)->is_raw {
            if caps.size() > 0 {
                self._ice(
                    n->range,
                    "EmitIR: a raw closure with captures; ControlTyping and ClosureCaptures disagree",
                )
            }

            wrap = self._spell.c_fn(unwrap!(fp))
            c_fn = wrap.size() > 0
            // A parameter of its own may be a plain pointer where the type it
            // goes to has a `noexcept` one (Conversion::name_rank).
            for var i: usize = 0; wrap.is_empty() && i < n->params.size(); ++i {
                var *pt? = n->params[i]->type_
                if pt != &null && canon_unqual(pt->canonical) != canon_unqual(unwrap!(fp)->params[i]) {
                    wrap = "reinterpret_cast<" + self._spell._type(n->type_) + ">"
                    break
                }
            }
        }

        // The head owns the bytes ahead of the body only. Anchored on the whole
        // closure it would keep the bytes of the body's own tokens, and a
        // warning there would name whatever line those were left on.
        var at = SourceRange::from_bounds(
            n->range.start,
            unwrap!(n->body_block)->range.start,
        )

        if bare {
            self._dc_bare = &null
            self._cg->out()->spell(at, head)
        } else if caps.size() == 0 {
            self._cg->out()->spell(
                at,
                wrap + (if c_fn => ("::" + LowerTargets::c_fn_of() + "(") else => "(+") + head,
            )
        } else if small {
            self._cg->out()->spell(
                at,
                wrap + "::" + LowerTargets::fn_value_small() + "(" + head,
            )
        } else {
            self._cg->out()->spell(
                at,
                wrap + "::" + LowerTargets::fn_value_own() + "(new auto(" + head,
            )
        }

        self._closure_body(n)
        if bare {
            return
        }

        if caps.size() == 0 || small {
            self._cg->out()->spell(n->range, ")")
        } else {
            self._cg->out()->spell(n->range, "))")
        }
    }

    /// The body of closure `n`, a function of its own: what holds of the
    /// statement, the call or the constructor half around it stays outside,
    /// and the locals its body adds are gone after it. A field that says
    /// where the emitter stands belongs here; the counters that only make a
    /// name unique (_bind_depth, _pf_seq, _ef_gens) run on through it, and
    /// so do the marks that match one node alone (_stmt_node, _ret_move).
    priv fn _closure_body(self, n: *ClosureExpr) {
        var *closure?  = self._closure
        var ef_depth   = self._ef_depth
        var ef_loops   = self._ef_loops
        var pf_depth   = self._pf_depth
        var ns_init    = self._ns_init
        var *for_init? = self._for_init
        var deduced    = self._deduced_args
        var in_head    = self._req_in_head
        var *ci_fn?    = self._ci_fn
        var *ci_owner? = self._ci_owner
        var ci_pre     = self._ci_pre
        var ul_mark    = self._ul_decl.size()
        var dc_mark    = self._dc_decl.size()

        self._closure      = n
        self._ef_depth     = 0
        self._ef_loops     = 0
        self._pf_depth     = 0
        self._ns_init      = false
        self._for_init     = &null
        self._deduced_args = false
        self._req_in_head  = false
        // a carried local is the closure's own copy in here (_capture_list), no slot
        self._ci_fn    = &null
        self._ci_owner = &null
        self._ci_pre   = false

        self.emit_block(n->body_block)

        self._ul_leave(ul_mark)
        self._dc_leave(dc_mark)
        self._closure      = closure
        self._ef_depth     = ef_depth
        self._ef_loops     = ef_loops
        self._pf_depth     = pf_depth
        self._ns_init      = ns_init
        self._for_init     = for_init
        self._deduced_args = deduced
        self._req_in_head  = in_head
        self._ci_fn        = ci_fn
        self._ci_owner     = ci_owner
        self._ci_pre       = ci_pre
    }

    /// Drops the direct closures (_direct_closure) from row `mark` on: the
    /// body that declared them is written.
    prot fn _dc_leave(self, mark: usize) {
        while self._dc_decl.size() > mark {
            self._dc_decl.pop()
            self._dc_ctx.pop()
        }
    }

    /// The `@set_file_target` string of the file a closure emitted here is
    /// written in: the function or global being emitted, else this file.
    priv fn _closure_line(self) -> string {
        if self._cur_fn != &null {
            return file_line_text(self._cur_fn)
        }

        if self._cur_global != &null {
            return file_line_text(self._cur_global)
        }

        return unwrap!(self._cg->tu)->file_target.copy()
    }

    /// `n` is a local bound to a small closure and never rebound: its
    /// declaration is written as the lambda under a name of its own and the
    /// `fn` value made from it,
    ///
    ///     auto __kairo_cl_f = [k](long x) noexcept -> long { ... };
    ///     auto f = ::__kairo_fn<long(long)>::small(__kairo_cl_f)
    ///
    /// and a call of `f` in the same function calls `__kairo_cl_f`
    /// (_direct_callee): a direct call from the first pass of the
    /// optimizer on, which a call through the `fn` value becomes only
    /// after the value is taken apart. A small closure changes none of its
    /// captures (_closure_small), so the lambda and the copy the value
    /// holds are the same closure for as long as `f` is not rebound, which
    /// CaptureWrites::run_var checks over the body that can name it.
    /// Returns false when `n` is not such a local; nothing is written then.
    prot fn _direct_closure(self, n: *VariableDecl) -> bool {
        if n->init == &null
            || n->type_ == &null
            || unwrap!(n->type_)->canonical == &null
            || self._for_init == n
            || self._cur_fn == &null
            || n->is_thread
            || (n->storage != StorageClass::Var && n->storage != StorageClass::Const) {
            return false
        }

        var *c? = dyn_cast_if_present<ClosureExpr>(self._strip(n->init))
        if c == &null || !c->caps_resolved || c->held.size() == 0 || c->type_ == &null {
            return false
        }

        var *ft? = canon_unqual(unwrap!(n->type_)->canonical)
        var *fp? = dyn_cast_if_present<FunctionPointerType>(ft)
        if fp == &null || fp->is_raw || canon_unqual(c->type_) != ft || !self._closure_small(c) {
            return false
        }

        var *body? = if (self._closure != &null) => (self._closure->body_block)
                     else => unwrap!(self._cur_fn)->body_block
        var w = CaptureWrites()
        w.run_var(n, body)
        if w.written {
            return false
        }

        var nm = self._local_name(n)
        var cl = LowerTargets::closure_direct(nm)
        var wrap = "::" + LowerTargets::fn_value() + "<" + self._spell.fn_signature(
            fp,
        ) + ">"
        self._cg->out()->spell(n->name.range, "auto " + cl + " = ")
        self._dc_bare = c
        self.emit(c)
        self._cg->out()->spell(
            n->name.range,
            "; " + (if (n->storage == StorageClass::Const) => ("const ") else => "") + "auto ",
        )

        self._local_ref(n, n->name)
        self._cg->out()->spell(
            n->name.range,
            " = " + wrap + "::" + LowerTargets::fn_value_small() + "(" + cl + ")",
        )

        self._dc_decl.push(n)
        self._dc_ctx.push(self._closure)
        return true
    }

    /// `n` holds a generic closure (generic_closure_of): it is declared as
    /// the generic lambda itself, `auto f = []<class T>(...) { ... }`, and
    /// each call names its instance of the call operator (CallTyping's
    /// CallExpr::instance). Nothing else names `f` (FeatureGateCheck), so no
    /// `fn` value is made from it. Returns false for any other local;
    /// nothing is written then.
    prot fn _generic_closure_local(self, n: *VariableDecl) -> bool {
        var *c? = generic_closure_of(n)
        if c == &null {
            return false
        }

        self._cg->out()->spell(n->name.range, "auto ")
        self._local_ref(n, n->name)
        self._cg->out()->spell(n->name.range, " = ")
        self._dc_bare = c
        self.emit(c)
        return true
    }

    /// The name of the lambda a call through `callee` calls directly
    /// (_direct_closure), or "": `callee` names such a local and the call
    /// is written in the closure (or function body) that declared it. In a
    /// nested closure the name is that closure's own copy of the value.
    prot fn _direct_callee(self, callee: *Expr) -> string {
        var *ni? = dyn_cast_if_present<NamedIdentExpr>(self._strip(callee))
        if ni == &null || ni->resolved_decl == &null {
            return ""
        }

        for var i: usize = 0; i < self._dc_decl.size(); ++i {
            if self._dc_decl[i] == ni->resolved_decl && self._dc_ctx[i] == self._closure {
                return LowerTargets::closure_direct(
                    self._local_name(ni->resolved_decl),
                )
            }
        }

        return ""
    }

    /// Closure `n` is held in its `fn` value's own state word
    /// (`__kairo_fn::small`): every capture is a pointer or a number: the
    /// receiver, a by-pointer capture, or a by-copy capture of a pointer,
    /// an integer of at most 64 bits, a float, a `bool` or a `char`, and
    /// the body changes none of them (CaptureWrites). Such a lambda is
    /// trivially copyable, so its copies are its bits, and it needs no
    /// `mutable`. Anything else is built on the heap, where a by-copy
    /// capture is constructed once and the body may assign it.
    priv fn _closure_small(self, n: *ClosureExpr) -> bool {
        for var i: usize = 0; i < n->held.size(); ++i {
            var m = n->held[i].mode
            if m == CaptureMode::Receiver || m == CaptureMode::Ptr || m == CaptureMode::ConstPtr {
                continue
            }

            if m != CaptureMode::Copy {
                return false
            }

            // The pointer an enclosing closure holds the binding by.
            if n->held[i].via_ptr {
                continue
            }

            var *pd? = dyn_cast_if_present<ParamDecl>(n->held[i].decl)
            if pd != &null && pd->is_pack {
                return false
            }

            var *t? = self._capture_type(unwrap!(n->held[i].decl))
            if isa_and_present<PointerType>(t) {
                continue
            }

            var *b? = dyn_cast_if_present<BuiltinType>(t)
            if b == &null {
                return false
            }

            var num = builtin_info(b->builtin)->is_integer()
                || builtin_info(b->builtin)->is_float()
                || b->builtin == BuiltinKind::Bool
                || b->builtin == BuiltinKind::Char
            if !num || unwrap!(t)->size_bits == 0 || unwrap!(t)->size_bits > 64 {
                return false
            }
        }

        var w = CaptureWrites()
        w.run(n)
        return !w.written
    }

    /// The lambda's capture list, from ClosureCaptures' modes:
    ///   Copy      `x`                                (the closure's own copy)
    ///   Move      `x = static_cast<T&&>(x)`          (a MOVE value, moved in)
    ///   Ptr       `x = &x`                           (`x` IS the `*T` the body reads)
    ///   ConstPtr  `x = static_cast<const T*>(&x)`    (`x` when it is a pointer already)
    ///   Self      `this`, or `self` in an extension member (a pointer already)
    /// Init-captures keep the Kairo name, so the body is emitted unchanged:
    /// a `|*x|` closure's `*x = 1` is C++'s `*x = 1` on the captured pointer.
    priv fn _capture_list(self, n: *ClosureExpr) -> string {
        var s = ""
        for var i: usize = 0; i < n->held.size(); ++i {
            var *d? = n->held[i].decl
            var m   = n->held[i].mode
            var via = n->held[i].via_ptr
            if s.size() > 0 {
                s += ", "
            }

            if m == CaptureMode::Receiver {
                s += if (self._cur_ext != &null) => (LowerTargets::ext_receiver_name())
                     else => "this"
                continue
            }

            var nm = self._local_name(d)
            // A script's top-level `var` is a global: C++ captures no
            // global, so the copy is an init-capture from its qualified name,
            // unless an enclosing closure holds it already under `nm`.
            var origin = nm.copy()
            if (!self._is_local(unwrap!(d))) && (!self._captures_global(self._closure, d)) {
                origin = self._spell.qual_name(d)
            }

            // A union-stored local is its storage's member out here.
            var place = nm.copy()
            var ur    = self._ul_use(d)
            if ur != usize::MAX {
                origin = self._ul_obj[ur].copy()
                place  = origin.copy()
            }

            // A split constructor's carried local lives in its slot.
            var si = self._slot_of(d, false)
            if si != usize::MAX {
                origin = self._slot_get(si)
                place  = origin.copy()
            }

            match m {
                case CaptureMode::Copy {
                    s += if (origin == nm) => (nm) else => nm + " = " + origin
                } case CaptureMode::Move {
                    var mv = "static_cast<" + self._spell._type(
                        self._capture_type(unwrap!(d)),
                    ) + "&&>(" + origin + ")"
                    // A disarmed move (ClosureExpr::Held::disarms): flagged,
                    // the flag is cleared as the capture is built.
                    if n->held[i].disarms {
                        if ur == usize::MAX || self._ul_decl[ur]->dtor_mode == LocalDtor::Cleanup {
                            self._ice(
                                n->range,
                                "EmitIR: a disarmed capture of a local that is not elided or flagged; its mode and its sites disagree",
                            )
                        }

                        self._ul_ends[ur] += 1
                        if self._ul_decl[ur]->dtor_mode == LocalDtor::Flagged {
                            mv = "(" + LowerTargets::before(
                                self._ul_store[ur].copy() + ".live = false",
                            ) + mv + ")"
                        }
                    }

                    s += nm + " = " + mv
                } case CaptureMode::Ptr {
                    s += nm + " = " + Speller::address_of(self._binding_type(unwrap!(d)), place)
                } case CaptureMode::ConstPtr {
                    var src = if (via) => (place)
                              else => Speller::address_of(self._binding_type(unwrap!(d)), place)
                    s += nm + " = static_cast<" + self._spell.const_pointer(
                        self._binding_type(unwrap!(d)),
                    ) + ">(" + src + ")"
                } default {
                    self._ice(
                        n->range,
                        "EmitIR: a capture mode with no spelling",
                    )
                }
            }
        }

        return s
    }

    /// Closure `c` captures the global `d` (a script's top-level `var`):
    /// inside it, `d` is the closure's own copy, named bare.
    prot fn _captures_global(self, c: *ClosureExpr?, d: *Decl?) -> bool {
        if c == &null || self._is_local(unwrap!(d)) {
            return false
        }

        for var i: usize = 0; i < c->held.size(); ++i {
            if c->held[i].decl == d {
                return true
            }
        }

        return false
    }

    /// The captured binding's own type, top-level cv dropped (a capture's
    /// spelling adds what it needs).
    priv fn _capture_type(self, d: *Decl) -> *Type? {
        return canon_unqual(self._binding_type(d))
    }

    /// The captured binding's type as declared, canonical.
    prot fn _binding_type(self, d: *Decl) -> *Type? {
        var t:  *Type? = null
        var *p?        = dyn_cast<ParamDecl>(d)
        if p != &null {
            t = if (p->is_pack && p->pack_type != &null) => (p->pack_type) else => p->type_
        } else {
            t = cast<VariableDecl>(d)->type_
        }

        if t == &null || t->canonical == &null {
            self._ice(
                d->range,
                "EmitIR: a captured binding with no type; X gate failure",
            )
        }

        return unwrap!(t)->canonical
    }

    /// `@cxx::new T(args)` -> `(new T(<T(args)>))`: C++17 builds the object
    /// in the new storage straight from the prvalue (no copy, no move), so
    /// whatever the construction lowered to is the initializer as written.
    /// `@cxx::new [T; n]` -> `(new T[n])`. Parenthesized so a postfix after
    /// it applies to the pointer. A Kairo record is built in its cell
    /// (LowerTargets::cxx_heap), whose one member it is, so the block comes
    /// from the allocator C++'s `delete` gives it back to:
    /// `(reinterpret_cast<T*>(new cell<T>{T(<T(args)>)}))`. The array form is
    /// `new cell<T>[n]{}`: the braces build each element from here, where a
    /// `priv` constructor the expression may call is reachable; the cell's
    /// own constructor could not call it. `@create T(args)` -> `(::new (<storage>)
    /// <T(args)>)`, in the block alloc.k's storage call returns (its header
    /// brings <new>): a construction spelled type first is placement new's
    /// type and initializer as it stands (_in_place). Anything else is
    /// wrapped, `T(<init>)`, as for `@cxx::new`.
    priv fn _cxx_new(self, n: *CxxNewExpr) {
        var *s = self._cg->out()
        if n->is_array() {
            // an element that is an array is its record, the pointee of the
            // result; `T[3][n]` would be n-element arrays, 3 of them
            var ety  = self._spell.type_specifier(n->elem_type())
            var heap = self._spell.cxx_heap(n->elem_type())
            s->spell(n->range, self._cxx_new_head(heap, ety) + "[")
            self.emit(unwrap!(n->count))
            s->spell(n->range, (if (heap == CxxHeap::Kairo) => ("]{}") else => "]"))
            s->spell(n->range, (if (heap == CxxHeap::Cxx) => (")") else => "))"))
            return
        }

        var *c? = canon_unqual(
            if (unwrap!(n->type_)->canonical != &null) => (unwrap!(n->type_)->canonical) else => n->type_,
        )

        if c == &null || c->kind != TypeKind::PointerType {
            self._ice(n->range, "EmitIR: '@cxx::new' not typed as a pointer")
        }

        var ty = self._spell.value_decl(cast<PointerType>(unwrap!(c))->pointee, "")
        // the `unsafe` prefix on the construction only selected its
        // constructor; the backend builds what is under it
        var *init = unwrap!(construction_of(n->init))
        if n->storage != &null {
            // a braced array: every element built where it stays, the raw
            // array's address handed on as its record's
            var *il? = dyn_cast<InitListExpr>(init)
            if il != &null && Speller::is_array_record(cast<PointerType>(unwrap!(c))->pointee) {
                s->spell(
                    n->range,
                    "(::" + LowerTargets::array_record_ptr() + "(" + Speller::address_open(
                        cast<PointerType>(unwrap!(c))->pointee,
                    ) + "(::new (",
                )

                self.emit(unwrap!(n->storage))
                s->spell(
                    n->range,
                    ") ::" + LowerTargets::array_cell() + "<" + ty + ">{",
                )

                self._init_list(unwrap!(il), true)
                s->spell(
                    n->range,
                    "})->v" + Speller::address_close(cast<PointerType>(unwrap!(c))->pointee) + "))",
                )

                return
            }

            s->spell(n->range, "(::new (")
            self.emit(unwrap!(n->storage))
            if self._in_place(init, ty) {
                s->spell(n->range, ") ")
                self.emit(init)
                s->spell(n->range, ")")
                return
            }

            var *el? = cast<PointerType>(unwrap!(c))->pointee
            s->spell(n->range, ") " + self._spell.type_specifier(el) + "(")
            self._value(init, el)
            s->spell(n->range, "))")
            return
        }

        var heap = self._spell.cxx_heap(cast<PointerType>(unwrap!(c))->pointee)
        var head = self._cxx_new_head(heap, ty)
        if heap == CxxHeap::Cxx {
            s->spell(n->range, head + "(")
            self.emit(init)
            s->spell(n->range, "))")
            return
        }

        // parentheses where the instance may be T itself: `T{T(args)}` could
        // pick another constructor
        var cell = heap == CxxHeap::Kairo
        s->spell(n->range, head + (if (cell) => ("{") else => "(") + ty + "(")
        self.emit(init)
        s->spell(n->range, (if (cell) => (")}))") else => "))))"))
    }

    /// `(new T`, or `(reinterpret_cast<T*>(new X` with X what `heap` has a
    /// `ty` allocated as.
    priv fn _cxx_new_head(self, heap: CxxHeap, const ty: string) -> string {
        if heap == CxxHeap::Cxx {
            return "(new " + ty
        }

        var x = if (heap == CxxHeap::Kairo) => (LowerTargets::cxx_heap())
                else => LowerTargets::cxx_heap_mem()
        return "(reinterpret_cast<" + ty + "*>(new ::" + x + "<" + ty + ">"
    }

    /// `@cxx::delete p` / `@cxx::delete [] p` -> `delete p` / `delete[] p`,
    /// with `p` as a pointer to the cell of a Kairo record, which `@cxx::new`
    /// (_cxx_new) and C++'s `new` of it both lay out. A C cast: `p` may
    /// point to const. A bare Kairo `delete p` is S091E and never reaches
    /// here.
    priv fn _cxx_delete(self, n: *DeleteExpr) {
        var *s   = self._cg->out()
        var *t?  = Speller::pointee_of(n->operand->type_)
        var heap = self._spell.cxx_heap(t)
        s->spell(n->range, (if (n->is_array) => ("delete[] ") else => "delete "))
        if heap == CxxHeap::Cxx {
            self.emit(n->operand)
            return
        }

        if heap == CxxHeap::Kairo {
            s->spell(
                n->range,
                "(typename ::" + LowerTargets::cxx_heap_as() + "<::" + LowerTargets::cxx_heap() + "<" + self._spell._type(
                    t,
                ) + ">>::t*)(",
            )
        } else {
            s->spell(n->range, "::" + LowerTargets::cxx_heap_ptr() + "(")
        }

        self.emit(n->operand)
        s->spell(n->range, ")")
    }

    /// Whether `init` spells itself as a construction of the type spelled
    /// `ty`, type first: `T(args)`, `T { f: v }`, an ADT variant. Wrapped
    /// as `T(<init>)` it is a prvalue whose destructor clang requires even
    /// though nothing destroys it, so a type with a deleted or inaccessible
    /// one could not be created at all.
    priv fn _in_place(self, init: *Expr, const ty: string) -> bool {
        if init->type_ == &null || self._spell._type(init->type_) != ty {
            return false
        }

        if init->kind == ExprKind::NamedInitializerExpr
            || init->kind == ExprKind::AnonInitializerExpr
            || init->kind == ExprKind::VariantInitExpr {
            return true
        }

        var *c? = dyn_cast<CallExpr>(init)
        return c != &null && self._spells_construction(unwrap!(c))
    }

    priv fn _subscript(self, n: *SubscriptExpr) {
        if self._lane_subscript(n) {
            return
        }

        // `self.v[i]` on a `vector<T>`, or `v[at]` on a concrete vector
        // with an index of a dependent type: the operator was left to each
        // instance, so clang resolves `operator[]` as written.
        if self._record_operand(n->base)
            && !self._dependent_foreign_type(n->base->type_)
            && !self._deferred_record_op(n->resolved_op, n->base, n->index) {
            self._ice(
                n->range,
                "EmitIR: `[]` on a record; OperatorLowering owns it",
            )
        }

        // A fixed array indexed by a value not proven in range is
        // `a[::__kairo_ix(i, N)]`: the index is evaluated once, after the
        // base, as for the builtin `a[i]`, and the access stays the builtin
        // one (an lvalue of the element, constant-evaluable).
        var *fa? = checked_array_index(n)
        if fa != &null && fa->runtime_extent {
            self._ice(
                n->range,
                "EmitIR: a checked `[]` on a runtime array; RuntimeArrayLowering owns it",
            )
        }

        self._object_ptr(n->base)
        self._cg->out()->spell(n->range, "[")
        if fa != &null {
            self._cg->out()->spell(
                n->range,
                "::" + LowerTargets::index_check() + "(",
            )
        }

        self.emit(n->index)
        if fa != &null {
            var ext = if (fa->extent_param != &null) => (self._spell._type(
                          fa->extent_param,
                      ))
                      else => f"{fa->size_bits}"
            self._cg->out()->spell(n->range, ", " + ext + ")")
        }

        self._cg->out()->spell(n->range, "]")
    }

    priv fn _if_expr(self, n: *IfExpr) {
        if n->field_of != &null {
            self._field_choice(n)
            return
        }

        // (c ? a : (c2 ? b : e)): every arm converts to the join type X
        // recorded on the node. An integer X other than i32 wraps the whole
        // thing: literal arms stay `int` in C++, and `M{.f = c ? 1 : 2}` with a
        // u16 field is then a narrowing clang refuses in braces. For i32 the
        // conditional is already `int`. An lvalue `if` (every arm a place of
        // X) is never wrapped: the cast would make it a temporary, and clang
        // would bind a `T&&` overload where Sema picked `T&` / `const T&`.
        var *bi?       = self._builtin_int_of(n->type_)
        var arms_const = false
        if bi != &null
            && unwrap!(bi)->builtin != BuiltinKind::I32
            && !if_of_lvalues(n, n->type_, &arms_const) {
            self._cg->out()->spell(
                n->range,
                "static_cast<" + self._spell._type(n->type_) + ">",
            )
        }

        self._cg->out()->spell(n->range, "(")
        self.emit(n->condition)
        self._cg->out()->spell(n->range, "?")
        self._if_arm(n->then_expr, n->type_)
        self._cg->out()->spell(n->range, ":")
        for var i: usize = 0; i < n->else_ifs.size(); ++i {
            var *arm = n->else_ifs.get(i)
            self._cg->out()->spell(arm->range, "(")
            self.emit(arm->condition)
            self._cg->out()->spell(arm->range, "?")
            self._if_arm(arm->body, n->type_)
            self._cg->out()->spell(arm->range, ":")
        }

        self._if_arm(n->else_expr, n->type_)
        for var i: usize = 0; i < n->else_ifs.size(); ++i {
            self._cg->out()->spell(n->range, ")")
        }

        self._cg->out()->spell(n->range, ")")
    }

    /// One arm of an if-expression, converted to the join type `t`. An arm
    /// of type `!` (`else => die()`) is a void call to C++, which `?:` takes
    /// only as a `throw` (`static_cast<int>(die())` is rejected, CL001E). It is
    /// the body of a lambda returning `t` that never returns, called on the
    /// spot: a prvalue of the join type for every T, a move-only or
    /// non-transferable one included, with nothing copied. `[&]` reaches
    /// the arm's locals; at namespace scope nothing needs capturing, and no
    /// capture-default is allowed there.
    prot fn _if_arm(self, e: *Expr?, t: *Type?) {
        var arm_never = e != &null && e->type_ != &null && self._is_never_type(unwrap!(e->type_))
        if !arm_never || t == &null || self.tu_is_void(t) {
            self._value(e, t)
            return
        }

        var cap = if (self._ns_init) => ("[]") else => "[&]"
        self._cg->out()->spell(
            unwrap!(e)->range,
            cap + "() -> " + self._spell._type(t) + " { ",
        )

        var saved = self._ns_init
        self._ns_init = false
        self.emit(unwrap!(e))
        self._ns_init = saved
        self._cg->out()->spell(
            unwrap!(e)->range,
            "; " + LowerTargets::clang_unreachable() + "(); }()",
        )
    }

    priv fn _is_never_type(self, t: *Type) -> bool {
        var *c? = canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )

        if c == &null || !isa<BuiltinType>(c) {
            return false
        }

        return cast<BuiltinType>(c)->builtin == BuiltinKind::Never
    }

    /// PanicLowering's C++ with no Kairo spelling (PanicOpExpr):
    ///   Fwd / FwdAll  `::__kairo_fwd<R, A>(operand)`, R the node's type;
    ///   SlotPut       `new (&slot.__kairo_b) ::__kairo_rbox<T>{operand}`,
    ///                 the slot built from the prvalue in place;
    ///   SlotTake      `slot.__kairo_take()`: the value moved out, the
    ///                 slot destroyed.
    /// The slot is a raw_slot local, read by its name.
    priv fn _panic_op(self, n: *PanicOpExpr) {
        if n->which == PanicOp::Fwd || n->which == PanicOp::FwdAll {
            if n->type_ == &null || n->operand == &null {
                self._ice(
                    n->range,
                    "EmitIR: a panic fwd with no result type or operand; PanicLowering mints both",
                )
            }

            var all = if (n->which == PanicOp::FwdAll) => ("true") else => "false"
            self._cg->out()->spell(
                n->range,
                "::" + LowerTargets::panic_fwd() + "<" + self._spell._type(
                    n->type_,
                ) + ", " + all + ">(",
            )

            self.emit(unwrap!(n->operand))
            self._cg->out()->spell(n->range, ")")
            return
        }

        match n->which {
            case PanicOp::SlotPut {
                if n->slot == &null || n->operand == &null || unwrap!(n->slot)->type_ == &null {
                    self._ice(
                        n->range,
                        "EmitIR: a slot put with no slot or value; PanicLowering mints both",
                    )
                }

                self._cg->out()->spell(
                    n->range,
                    "new (" + LowerTargets::address_open(),
                )

                self.emit(unwrap!(n->slot))
                self._cg->out()->spell(
                    n->range,
                    "." + LowerTargets::raw_box_member() + ")) ::" + LowerTargets::raw_box() + "<" + self._spell._type(
                        unwrap!(n->slot)->type_,
                    ) + ">{",
                )

                self._value(n->operand, unwrap!(n->slot)->type_)
                self._cg->out()->spell(n->range, "}")
            } case PanicOp::SlotTake {
                if n->slot == &null {
                    self._ice(
                        n->range,
                        "EmitIR: a slot take with no slot; PanicLowering mints it",
                    )
                }

                self.emit(unwrap!(n->slot))
                self._cg->out()->spell(
                    n->range,
                    "." + LowerTargets::raw_take() + "()",
                )
            }

            // A dependent set's test and read (Compiler/Spec/Panic.md#generic-bodies): the C++ view's
            // `is<E>` / `error<E>`, which find E's id and its place in the
            // set C++ ordered at the instance.
            case PanicOp::Holds {
                if n->operand == &null || n->elem == &null {
                    self._ice(
                        n->range,
                        "EmitIR: a panic holds-test with no value or type; EnumLayoutQuery mints both",
                    )
                }

                self._cg->out()->spell(
                    n->range,
                    "::" + LowerTargets::panic_api_ns() + "::" + LowerTargets::panic_api_is() + "<" + self._spell._type(
                        n->elem,
                    ) + ">(",
                )

                self.emit(unwrap!(n->operand))
                self._cg->out()->spell(n->range, ")")
            } case PanicOp::ErrorRef {
                if n->operand == &null || n->elem == &null {
                    self._ice(
                        n->range,
                        "EmitIR: a panic error read with no value or type; EnumLayoutQuery mints both",
                    )
                }

                self._cg->out()->spell(
                    n->range,
                    "::" + LowerTargets::panic_api_ns() + "::" + LowerTargets::panic_api_error() + "<" + self._spell._type(
                        n->elem,
                    ) + ">(",
                )

                self.emit(unwrap!(n->operand))
                self._cg->out()->spell(n->range, ")")
            }

            // A generator that may panic (Compiler/Spec/Panic.md#generators):
            // the error is the operand of a last `co_yield`, and the loop
            // reads it through the generator it holds.
            case PanicOp::GenRaise {
                if n->operand == &null || n->type_ == &null {
                    self._ice(
                        n->range,
                        "EmitIR: a generator's error with no value or type; PanicLowering mints both",
                    )
                }

                self._cg->out()->spell(
                    n->range,
                    "co_yield " + LowerTargets::gen_panic_given() + "(" + LowerTargets::gen_panic_addr() + "(",
                )

                self._value(n->operand, n->type_)
                self._cg->out()->spell(n->range, "))")
            } case PanicOp::GenFailed {
                self._gen_panic_read(n, LowerTargets::gen_panic_failed(), false)
            } case PanicOp::GenTake {
                self._gen_panic_read(n, LowerTargets::gen_panic_take(), true)
            } default {
                0
            }
        }
    }

    /// `operand.member()`, `operand` the loop's generator local, or `->` when
    /// the loop drives a generator the caller holds, through its address. With
    /// `err`, the call gives the address of the error: read as the node's type
    /// and moved from.
    priv fn _gen_panic_read(self, n: *PanicOpExpr, const member: string, err: bool) {
        if n->operand == &null || n->type_ == &null {
            self._ice(
                n->range,
                "EmitIR: a read of a generator's error with no generator or type; PanicLowering mints both",
            )
        }

        var *ot?  = canon_unqual(unwrap!(n->operand)->type_)
        var arrow = ot != &null && isa<PointerType>(ot)
        if err {
            var et = self._spell._type(n->type_)
            self._cg->out()->spell(
                n->range,
                "static_cast<" + et + "&&>(*static_cast<" + et + "*>(",
            )
        }

        self.emit(unwrap!(n->operand))
        self._cg->out()->spell(
            n->range,
            (if (arrow) => "->" else => ".") + member + "()",
        )

        if err {
            self._cg->out()->spell(n->range, "))")
        }
    }

    /// # Types

    fn emit(self, t: *Type) {
        if is_null_addr(t) {
            kairo::std::ice_fail("EmitIR: null type reached codegen")
        }

        // A member type of a duck parameter (`T::Guard`) has no canonical until
        // an instance names T; it is spelled as written (Speller::dependent_member).
        if t->canonical == &null && self._spell.dependent_member(t).size() == 0 {
            self._ice(
                t->range,
                "EmitIR: unresolved type reached codegen; sema gate failure",
            )
        }

        self._cg->out()->spell(t->range, self._spell._type(t))
    }
}
