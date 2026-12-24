/// --- The Kairo Project ------------------------- Codegen/Emit/Stmts.k --- ///
///
///   EmitIR, part: statements. The statement dispatcher, blocks, `return`,
///   `yield`, `if`, static and runtime assertions, and C++ `try`.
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

import AST::AttrFacts::AttrFacts
import AST::DeclFacts::{
    decl_is_imported,
    decl_pattern,
    place_has_const_root,
}
import AST::ExprFacts::{
    callee_decl,
    strip_parens,
}
import AST::Kind::DeclKind::to_string
import AST::Kind::ExprKind::to_string
import AST::Kind::StmtKind::{
    StmtKind,
    to_string,
}
import AST::Kind::TypeKind::to_string
import AST::LangItems::{
    ABORT_EXIT_CODE,
    LangAttrs,
    LangMembers,
    LowerTargets,
    to_string,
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
    canon_has_const,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    FunctionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    IfExpr,
    ParenExpr,
    SubscriptExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    BranchHint,
    BreakStmt,
    CompoundStmt,
    ConditionalStmt,
    ContinueStmt,
    DeclStmt,
    ExpressionStmt,
    IndexedForStmt,
    IterKind,
    JumpIntrinsicStmt,
    LabelIntrinsicStmt,
    LoopStmt,
    RangedForStmt,
    ReturnStmt,
    RuntimeAssertStmt,
    StaticAssertStmt,
    SwitchDispatchStmt,
    TryCatchStmt,
    UnsafeBlockStmt,
    WhileLoopStmt,
    YieldStmt,
}
import AST::Node::Types::PointerType
import Codegen::Emit::Calls
import Codegen::Emit::Convert
import Codegen::Emit::Ctors
import Codegen::Emit::Decls
import Codegen::Emit::EmitIR::EmitIR
import Codegen::Emit::Exprs
import Codegen::Emit::Locals
import Codegen::Emit::Loops
import Codegen::Emit::Names
import Codegen::Emit::Push
import Codegen::Spell::Spell::Speller
import Diagnostic::Code::instance_diag_text
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Support::Escape::{
    CEscapeStyle,
    c_escape,
}
import Support::NullAddr::is_null_addr

/// The longest assertion text a failed `assert` with a run-time message
/// writes, in bytes: rt/crash.h's KAIRO_RT_CRASH_MAX, past which the runtime
/// drops the rest anyway.
const ASSERT_TEXT_MAX: usize = 4096

/// The literal of `m`, an `assert` message after StringLowering, its bytes
/// decoded, or null when `m` is no plain string literal: the constructor
/// call StringLowering made of it, spanning the literal alone, has it as its
/// bytes argument. A call that merely takes a literal argument (`f("x")`)
/// spans more than the literal. A compile_error!'s is the literal itself
/// (EvalIfFolding::_per_instance_diag).
fn _message_literal(m: *Expr?) -> *StringLiteralExpr? {
    var *own? = dyn_cast_if_present<StringLiteralExpr>(m)
    if own != &null {
        return own
    }

    var *call? = dyn_cast_if_present<CallExpr>(m)
    if call == &null || call->args.size() == 0 {
        return &null
    }

    var *a  = *call->args.get(0)
    var *c? = dyn_cast<TypeCastExpr>(a)
    if c != &null {
        a = c->operand
    }

    var *lit? = dyn_cast<StringLiteralExpr>(a)
    return if (lit != &null && lit->range == call->range) => (lit) else => &null
}

extend EmitIR {
    /// # Statements

    fn emit(self, s: *Stmt?) {
        if s == &null {
            kairo::std::ice_fail("EmitIR: null stmt reached codegen")
        }

        if s->kind == StmtKind::RecoveryStmt {
            self._ice(
                s->range,
                "EmitIR: poisoned stmt reached codegen; sema gate failure",
            )
        }

        // A block's statements are each scanned as they are written.
        var rows: [u64]
        if s->kind != StmtKind::CompoundStmt && self._cur_fn != &null && self._cur_fn->raw_temps {
            rows = self._raw_temps(s)
        }

        match s->kind {
            case StmtKind::CompoundStmt {
                self.emit_block(cast<CompoundStmt>(s))
            } case StmtKind::ReturnStmt {
                self._return(cast<ReturnStmt>(s))
            } case StmtKind::ExpressionStmt {
                var *n           = cast<ExpressionStmt>(s)
                var *saved_stmt? = self._stmt_node
                self._stmt_node = &null
                if n != self._se_value {
                    self._stmt_node = strip_parens(n->expr)
                    self._emit_dropped(n->expr)
                } else {
                    self.emit(n->expr)
                }

                self._stmt_node = saved_stmt
                self._cg->out()->synth_at_end(n->range, clang::tok::semi)
            } case StmtKind::DeclStmt {
                self._decl(cast<DeclStmt>(s))
            } case StmtKind::ConditionalStmt {
                self._if(cast<ConditionalStmt>(s))
            } case StmtKind::WhileLoopStmt {
                self._ef_loops += 1
                self._while(cast<WhileLoopStmt>(s))
                self._ef_loops -= 1
            } case StmtKind::LoopStmt {
                var *n = cast<LoopStmt>(s)
                self._cg->out()->spell(n->range, "for (;;)")
                self._ef_loops += 1
                self.emit_block(n->body)
                self._ef_loops -= 1
            } case StmtKind::IndexedForStmt {
                self._ef_loops += 1
                self._for(cast<IndexedForStmt>(s))
                self._ef_loops -= 1
            } case StmtKind::BreakStmt {
                var *n = cast<BreakStmt>(s)
                if n->has_label {
                    self._ice(
                        s->range,
                        "EmitIR: labeled break; LabelLowering must have rewritten it",
                    )
                }

                // An `eval for`'s own break ends the `&&` fold (Compiler/Spec/Eval.md#eval-for).
                if self._ef_depth > 0 && self._ef_loops == 0 {
                    self._cg->out()->spell(n->range, "return false;")
                } else {
                    self._cg->out()->spell(n->range, "break;")
                }
            } case StmtKind::ContinueStmt {
                var *n = cast<ContinueStmt>(s)
                if n->has_label {
                    self._ice(
                        s->range,
                        "EmitIR: labeled continue; LabelLowering must have rewritten it",
                    )
                }

                if self._ef_depth > 0 && self._ef_loops == 0 {
                    self._cg->out()->spell(n->range, "return true;")
                } else {
                    self._cg->out()->spell(n->range, "continue;")
                }
            } case StmtKind::UnsafeBlockStmt {
                self.emit_block(cast<UnsafeBlockStmt>(s)->body)
            } case StmtKind::RangedForStmt {
                var *rf = cast<RangedForStmt>(s)
                if rf->iter_kind == IterKind::Pack {
                    self._pack_for(rf)
                } else if rf->cxx_dependent {
                    self._cxx_dependent_for(rf)
                } else if rf->inst_range {
                    self._inst_range_for(rf)
                } else {
                    if !rf->is_eval {
                        self._ice(
                            s->range,
                            "EmitIR: ranged for; IterLowering owns it",
                        )
                    }

                    self._eval_for(rf)
                }
            } case StmtKind::MatchStmt {
                self._ice(s->range, "EmitIR: match MatchLowering left in place")
            } case StmtKind::TryCatchStmt {
                var *t = cast<TryCatchStmt>(s)
                if !t->cxx {
                    self._ice(
                        s->range,
                        "EmitIR: try/catch; PanicLowering owns it",
                    )
                }

                self._cxx_try(t)
            } case StmtKind::FinallyStmt {
                self._ice(s->range, "EmitIR: finally; FinallyLowering owns it")
            } case StmtKind::PanicStmt {
                self._ice(s->range, "EmitIR: panic; PanicLowering owns it")
            } case StmtKind::YieldStmt {
                self._yield(cast<YieldStmt>(s))
            } case StmtKind::RuntimeAssertStmt {
                self._assert(cast<RuntimeAssertStmt>(s))
            } case StmtKind::StaticAssertStmt {
                self._static_assert(cast<StaticAssertStmt>(s))
            } case StmtKind::ContextBindingStmt {
                self._ice(
                    s->range,
                    "EmitIR: context binding; ContextLowering owns it",
                )
            } case StmtKind::DestructuringDeclStmt {
                self._ice(
                    s->range,
                    "EmitIR: destructuring; TupleLowering owns it",
                )
            } case StmtKind::LabeledStmt {
                self._ice(
                    s->range,
                    "EmitIR: labeled loop; the label lowering owns it",
                )
            } case StmtKind::LabelIntrinsicStmt {
                var *n = cast<LabelIntrinsicStmt>(s)
                self._name(n->name)
                self._cg->out()->spell(n->range, ":;")
            } case StmtKind::JumpIntrinsicStmt {
                var *n = cast<JumpIntrinsicStmt>(s)
                // Out of an `eval for` copy (a lambda no goto leaves): stop
                // the fold; the jump after the expansion takes it on.
                if n->ef_leave {
                    if self._ef_depth == 0 {
                        self._ice(
                            n->range,
                            "EmitIR: a jump out of an eval for copy outside one; PanicLowering marks only those",
                        )
                    }

                    self._cg->out()->spell(n->range, "return false;")
                } else {
                    self._cg->out()->spell(n->range, "goto")
                    self._name(n->target)
                    self._cg->out()->synth_at_end(n->range, clang::tok::semi)
                }
            } case StmtKind::SwitchDispatchStmt {
                self._switch_dispatch(cast<SwitchDispatchStmt>(s))
            } case StmtKind::InlineBlockStmt {
                self._ice(
                    s->range,
                    "EmitIR: inline foreign block; not emitted yet",
                )
            } case StmtKind::EvalBlockStmt {
                self._ice(
                    s->range,
                    "EmitIR: an eval block in a function body; FeatureGateCheck rejects it",
                )
            } default {
                self._ice(
                    s->range,
                    f"EmitIR: statement kind {to_string(s->kind)} is not in the core",
                )
            }
        }

        // The storage is out of scope past the statement: a body written
        // again (another instance) declares its own.
        for var i: usize = 0; i < rows.size(); ++i {
            self._rt_row.erase(rows[i])
        }
    }

    /// Whether dropping `e`'s value drops a call of a Kairo function spelled
    /// const or pure. The backend warns about that one, for an attribute
    /// nobody wrote: a dropped result warns for `@must_use` alone.
    priv fn _drops_pure(self, e: *Expr?) -> bool {
        var *x? = strip_parens(e)
        if x == &null {
            return false
        }

        var *i? = dyn_cast<IfExpr>(x)
        if i != &null {
            for var k: usize = 0; k < i->else_ifs.size(); ++k {
                if self._drops_pure(i->else_ifs.get(k)->body) {
                    return true
                }
            }

            return self._drops_pure(i->then_expr) || self._drops_pure(i->else_expr)
        }

        var d: *Decl? = null
        if isa<CallExpr>(x) {
            d = callee_decl(cast<CallExpr>(x))
        } else if isa<BinaryOperatorExpr>(x) {
            d = cast<BinaryOperatorExpr>(x)->resolved_op
        } else if isa<UnaryOperatorExpr>(x) {
            d = cast<UnaryOperatorExpr>(x)->resolved_op
        } else if isa<SubscriptExpr>(x) {
            d = cast<SubscriptExpr>(x)->resolved_op
        } else if isa<TypeCastExpr>(x) {
            d = cast<TypeCastExpr>(x)->resolved_op
        }

        // A C or C++ function keeps what its own header says.
        var *f? = dyn_cast_if_present<FunctionDecl>(decl_pattern(d))
        return f != &null && !decl_is_imported(f) && !self._spell.purity_attr(f).is_empty()
    }

    /// The expression of a statement, whose value nothing reads.
    prot fn _emit_dropped(self, e: *Expr) {
        var discard = self._drops_pure(e)
        // A cast binds tighter than an operator, and a call tighter than it.
        var grouped = discard && !isa<CallExpr>(e)
        if discard {
            self._cg->out()->prefix(e->range, clang::tok::l_paren)
            self._cg->out()->prefix(e->range, clang::tok::kw_void)
            self._cg->out()->prefix(e->range, clang::tok::r_paren)
        }

        if grouped {
            self._cg->out()->prefix(e->range, clang::tok::l_paren)
        }

        self.emit(e)
        if grouped {
            self._cg->out()->synth_at_end(e->range, clang::tok::r_paren)
        }
    }

    /// PanicLowering's C++ `try` (Compiler/Spec/Panic.md#c-exception-arms, §4.5a H): `try { body }
    /// catch (T& e) { arm } ...`, each arm's binding a reference to the
    /// exception (PanicLowering typed it), or the type alone when the arm
    /// binds nothing.
    priv fn _cxx_try(self, n: *TryCatchStmt) {
        self._cg->out()->spell(n->range, "try")
        self.emit_block(n->try_body)
        for var i: usize = 0; i < n->arms.size(); ++i {
            var *a = n->arms.get(i)
            self._cg->out()->spell(a->range, "catch (")
            // Not _var_decl: a handler's parameter has no initializer, and a
            // local without one is value-initialized there.
            var *vd? = dyn_cast_if_present<VariableDecl>(a->decl)
            if vd != &null {
                self._cg->out()->spell(
                    vd->name.range,
                    self._spell._type(vd->type_),
                )

                self._local_ref(vd, vd->name)
            } else {
                self._cg->out()->spell(
                    a->range,
                    self._spell._type(unwrap!(a->filter)->canonical) + "&",
                )
            }

            self._cg->out()->spell(a->range, ")")
            self.emit_block(a->body)
        }
    }

    fn emit_block(self, n: *CompoundStmt?) {
        if n == &null {
            kairo::std::ice_fail("EmitIR: null block reached codegen")
        }

        self._cg->out()->open_block(n->range)
        self._stmts(n, 0)
        self._cg->out()->synth_at_end(n->range, clang::tok::r_brace)
    }

    /// The `return` keyword borrows the statement's first six bytes; correct
    /// only because Kairo spells it `return` too. TODO(ast): retain the token.
    /// A `return` the parser synthesized for an expression body (`fn f() = 7`)
    /// has the expression's range, which can be shorter than six bytes: the
    /// borrow is clipped to it, or a lone literal near the end of its file
    /// reads past the buffer (TokenSink::_bytes ICEs).
    priv fn _return_kw_at(self, n: *ReturnStmt) -> SourceRange {
        var len = n->range.size()
        if len > (6 as u32) {
            len = (6)
        }

        return SourceRange::from_bounds(n->range.start, len)
    }


    priv fn _return(self, n: *ReturnStmt) {
        // In a closure: the lambda's own return, to the closure's type.
        if self._closure != &null {
            self._cg->out()->synth(self._return_kw_at(n), clang::tok::kw_return)
            var *crt? = unwrap!(self._closure)->return_type
            if unwrap!(self._closure)->panic_result != &null {
                crt = unwrap!(self._closure)->panic_result
            }

            if n->value != &null {
                self._ret_move = self._returned_name(n->value)
                self._value(n->value, crt)
                self._ret_move = &null
            }

            self._cg->out()->synth_at_end(n->range, clang::tok::semi)
            return
        }

        // Out of a push-form loop body (Emit/Push.k): the function's flag
        // and value, then stop the generator.
        if self._pf_depth > 0 {
            self._push_return(n)
            return
        }

        // A generator's push form: `return` ends the sequence.
        if self._twin {
            if n->value != &null {
                self._ice(
                    n->range,
                    "EmitIR: generator 'return' with a value; X gate failure",
                )
            }

            self._cg->out()->spell(n->range, "return true;")
            return
        }

        // Out of an `eval for` copy: the function's return slot, then stop
        // the fold; the code after the expansion returns (Compiler/Spec/Eval.md#eval-for).
        if self._ef_depth > 0 {
            self._cg->out()->spell(
                n->range,
                "{ " + LowerTargets::eval_for_ret_flag() + " = true;",
            )

            if n->value != &null {
                // Built in place, once: a copy's `return` stops every fold
                // out to the function, so no slot is filled twice.
                self._cg->out()->spell(
                    n->range,
                    LowerTargets::eval_for_ret_val() + "." + LowerTargets::ctor_slot_init() + "(",
                )

                var vrt: *Type? = null
                if self._cur_fn != &null {
                    vrt = self._cur_fn->return_type
                }

                if self._cur_fn != &null && self._cur_fn->panic_result != &null {
                    vrt = self._cur_fn->panic_result
                }

                self._slot_value(n->value, vrt, n->range)
                self._cg->out()->spell(n->range, ");")
            }

            self._cg->out()->spell(n->range, "return false; }")
            return
        }

        // An eval generator's `return` hands back what it yielded.
        if self._cur_fn != &null && self._cur_fn->is_generator && self._cur_fn->is_eval() {
            self._cg->out()->spell(
                n->range,
                "return " + LowerTargets::eval_yield_buf() + ";",
            )

            return
        }

        // A generator's `return` is bare (X rejects a value) and ends the
        // sequence: `co_return;`. A plain `return` in a coroutine is ill-formed.
        if self._cur_fn != &null && self._cur_fn->is_generator {
            if n->value != &null {
                self._ice(
                    n->range,
                    "EmitIR: generator 'return' with a value; X gate failure",
                )
            }

            self._cg->out()->spell(n->range, "co_return")
            self._cg->out()->synth_at_end(n->range, clang::tok::semi)
            return
        }

        self._cg->out()->synth(self._return_kw_at(n), clang::tok::kw_return)
        if n->value != &null {
            var rt: *Type? = null
            if self._cur_fn != &null {
                rt = self._cur_fn->return_type
            }

            // A panicking function returns its Panic result (PanicLowering
            // built every returned value as one).
            if self._cur_fn != &null && self._cur_fn->panic_result != &null {
                rt = self._cur_fn->panic_result
            }

            // A place operator's decl still says `*T` (importers' X reads it),
            // but the C++ function returns `T&`: `return x;` binds the
            // reference, and a conversion to `T*` here would be wrong.
            if self._cur_fn != &null
                && (Speller::is_place_operator(self._cur_fn) || self._cur_fn->cxx_ref_return)
                && rt != &null
                && rt->canonical != &null {
                rt = cast<PointerType>(unwrap!(canon_unqual(rt->canonical)))->pointee
            }

            self._ret_move = self._returned_name(n->value)
            // the record pointer back to the raw `int (*)[2]` C declares
            var ca = self._spell.ffi_array_ptr(self._cur_fn, rt)
            if ca.size() > 0 {
                self._cg->out()->spell(
                    n->range,
                    "reinterpret_cast<" + ca + ">(",
                )
            }

            if self._nonnull_return(n->value, rt) {
                var *saved_nn? = self._nn_wrapped
                self._nn_wrapped = n->value
                self._nonnull_wrap(
                    n->value,
                    rt,
                    fn () { self._value(n->value, rt) },
                )

                self._nn_wrapped = saved_nn
            } else {
                self._value(n->value, rt)
            }

            if ca.size() > 0 {
                self._cg->out()->spell(n->range, ")")
            }

            self._ret_move = &null
        }

        self._cg->out()->synth_at_end(n->range, clang::tok::semi)
    }

    /// `v` under its parens when it is a plain name, else null: the value
    /// C++ moves out of a `return` on its own (_ret_move).
    priv fn _returned_name(self, v: *Expr?) -> *Expr? {
        var *x? = v
        while x != &null && isa<ParenExpr>(x) {
            x = cast<ParenExpr>(x)->inner
        }

        if x != &null && isa<NamedIdentExpr>(x) {
            return x
        }

        return &null
    }

    /// `co_yield (e);`. The operand is emitted bare when its canonical is the
    /// element's: `co_yield` on an lvalue binds the promise's `T&` overload,
    /// which is the zero-copy path, and an exactness cast would turn it into
    /// a prvalue. A differing type is cast to the element and binds the
    /// prvalue overload.
    priv fn _yield(self, n: *YieldStmt) {
        if self._cur_fn == &null || !self._cur_fn->is_generator {
            self._ice(
                n->range,
                "EmitIR: yield outside a generator; X gate failure",
            )
        }

        if is_null_addr(n->value) {
            self._ice(n->range, "EmitIR: yield with no value reached codegen")
        }

        // An eval generator pushes into its buffer (Compiler/Spec/Eval.md#eval-for).
        if unwrap!(self._cur_fn)->is_eval() {
            self._cg->out()->spell(
                n->range,
                LowerTargets::eval_yield_buf() + "." + LowerTargets::eval_buf_push() + "(",
            )

            self._value(n->value, self._yield_elem(unwrap!(self._cur_fn)))
            self._cg->out()->spell(n->range, ");")
            return
        }

        // YieldPromise::yield_value takes a `T&` (`@inout`: the reader sees
        // the generator's own value) or a `T&&` (`@move`: a prvalue, which
        // lives to the end of the full `co_yield` expression and so across
        // the suspension). A CONST lvalue binds neither, so it is copied to
        // a frame local first: the local lives until the block closes, after
        // the generator resumes, and is what the reader sees. Const
        // by its type, or by its root: `self.n` in a `const self`
        // generator, `p.n` of a `const p`, whose types say nothing. A
        // move-only one is MoveCheck's SC182E before this.
        var *elem? = self._yield_elem(unwrap!(self._cur_fn))
        var *vt?   = n->value->type_
        var clv = n->value->value_category == Expr::ValueCategory::LValue
            && vt != &null
            && (canon_has_const(vt)
                || place_has_const_root(n->value)
                || self._const_place_call(n->value))
            && (!self._needs_cast(n->value, elem, &null))

        // In the generator's push form (Emit/Push.k) the value goes to the
        // loop body through the form's sink, whose two overloads bind as
        // yield_value's do; a false answer is the consumer leaving its loop.
        if self._twin {
            var sink = LowerTargets::gen_sink()
            if clv {
                var tv = LowerTargets::yield_value_tmp()
                self._cg->out()->spell(n->range, "{ auto " + tv + " = (")
                self._value(n->value, elem)
                self._cg->out()->spell(
                    n->range,
                    "); if (!" + sink + "(" + tv + ")) " + self._push_stop() + " }",
                )

                return
            }

            self._cg->out()->spell(n->range, "if (!" + sink + "(")
            self._value(n->value, elem)
            self._cg->out()->spell(n->range, ")) " + self._push_stop())
            return
        }

        if clv {
            var yv = LowerTargets::yield_value_tmp()
            self._cg->out()->spell(n->range, "{ auto " + yv + " = (")
            self._value(n->value, elem)
            self._cg->out()->spell(n->range, "); co_yield(" + yv + "); }")
            return
        }

        self._cg->out()->spell(n->range, "co_yield")
        self._cg->out()->spell(n->range, "(")
        self._value(n->value, elem)
        self._cg->out()->spell(n->range, ")")
        self._cg->out()->synth_at_end(n->range, clang::tok::semi)
    }

    /// `e` is a lowered `x[i]` through a place `op []` C++ sees as a
    /// `const T&` (Speller::return_spelling), which neither `yield_value`
    /// binds: the form returns `*const T`, or it is a `self` form on a
    /// receiver const by its root (`self.items[0]` in a `const self`
    /// generator), where C++ picks the `const` overload instead.
    priv fn _const_place_call(self, e: *Expr) -> bool {
        var *x = e
        while !is_null_addr(x) && isa<ParenExpr>(x) {
            x = cast<ParenExpr>(x)->inner
        }

        var *c? = dyn_cast<CallExpr>(x)
        if c == &null || is_null_addr(c->callee) {
            return false
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(
            self._callee_decl(c->callee),
        )

        if !Speller::is_place_operator(f) {
            return false
        }

        var *pt = cast<PointerType>(
            unwrap!(canon_unqual(unwrap!(unwrap!(f)->return_type)->canonical)),
        )

        if canon_has_const(pt->pointee) {
            return true
        }

        // A `const self` form is what C++ calls on a const receiver too, so
        // its result decides (a slice's `*T` is a mutable element).
        if unwrap!(f)->is_const() {
            return false
        }

        var *ch? = dyn_cast<ChainExpr>(c->callee)
        return ch != &null && ch->base != &null && place_has_const_root(ch->base)
    }

    /// `T` of a generator's Yield<T> return canonical, or null (nothing to
    /// cast to; the operand goes bare).
    prot fn _yield_elem(self, f: *FunctionDecl) -> *Type? {
        if f->return_type == &null || unwrap!(f->return_type)->canonical == &null {
            return &null
        }

        var *rt? = canon_unqual(unwrap!(f->return_type)->canonical)
        if rt == &null || !isa<RecordType>(rt) {
            return &null
        }

        var *r = cast<RecordType>(rt)
        return if (r->args.size() > 0) => (r->args[0]) else => &null
    }

    /// A diagnostic of the instances that reach it (StaticAssertStmt::report):
    /// the call of a closure whose `diagnose_if` always holds. In a template
    /// the closure's type is dependent, so clang makes the call, and reports,
    /// only where it instantiates the branch; `sizeof` keeps it out of the
    /// code. The text is an unevaluated literal: no octal escape in it.
    priv fn _instance_diag(self, n: *StaticAssertStmt) {
        var id = n->report_code as DiagID
        var text = instance_diag_text(
            id,
            AttrFacts::string_text(
                dyn_cast_if_present<StringLiteralExpr>(n->report),
            ),
        )

        var level = if (id == DiagID::R013E) => ("error") else => "warning"
        self._cg->out()->spell(
            n->range,
            "(void)sizeof([]() __attribute__((diagnose_if(true, \"" + c_escape(
                text,
                CEscapeStyle::Readable,
            ) + "\", \"" + level + "\"))) { return 0; }());",
        )
    }

    /// `eval assert c, "msg"` is C++'s `static_assert(c, "msg")`. In a
    /// generic body `c` depends on the parameters (a C++ trait over `T`), so
    /// no Kairo pass can decide it; clang does, per instance, and a false one
    /// is that instance's error. The message must be a literal in C++, so it
    /// is spelled from the literal's decoded bytes, not emitted as a `string`
    /// value: an unevaluated literal, which admits no octal escape. An empty
    /// one is left out, since clang writes a `: ` ahead of it.
    priv fn _static_assert(self, n: *StaticAssertStmt) {
        if n->report != &null {
            self._instance_diag(n)
            return
        }

        self._cg->out()->spell(n->range, "static_assert(")
        self.emit(n->condition)
        var text = AttrFacts::string_text(_message_literal(n->message))
        if text.size() > 0 {
            self._cg->out()->spell(
                n->range,
                ", \"" + c_escape(text, CEscapeStyle::Readable) + "\"",
            )
        }

        self._cg->out()->spell(n->range, ");")
    }

    /// `assert c, msg?` (Compiler/Spec/Panic.md#crashes-are-not-panics): a crash-family check, so
    /// `if (!(c)) crash_exit(...)` with the runtime's own noreturn entry, which
    /// formats nothing: the text arrives whole. With no message, or a literal
    /// one, the text is a C literal of the location and the statement as
    /// written, which already carries the literal. Any other message is a
    /// `string` known only at run time, so the failing branch evaluates it,
    /// once, and joins it to the location and the condition as written in a
    /// stack buffer of the runtime's limit. That branch is a cold, noinline
    /// lambda: the buffer is in its frame, not the caller's, and the message
    /// is never evaluated while the condition holds. A second lambda takes the
    /// message as its argument, so the temporaries it points into are there
    /// when its text is read.
    priv fn _assert(self, n: *RuntimeAssertStmt) {
        var *sm  = self._cg->ctx->sm
        var at   = f"kairo: assertion failed at {sm->program_location(n->range.start)}: "
        var exit = LowerTargets::crash_exit(self._cg->opts.crash_handler)
        if n->message == &null || _message_literal(n->message) != &null {
            var lit = Speller::c_string(at + sm->get_text(n->range))
            self._cg->out()->spell(n->range, "if (!(")
            self.emit(n->condition)
            self._cg->out()->spell(
                n->range,
                ")) ::" + exit + "(reinterpret_cast<const unsigned char*>(" + lit + "), sizeof(" + lit + ") - 1, " + f"{ABORT_EXIT_CODE}" + ");",
            )

            return
        }

        var lit = Speller::c_string(
            at + "assert " + sm->get_text(n->condition->range),
        )

        var z   = LowerTargets::cxx_size_t()
        var cap = f"{ASSERT_TEXT_MAX}"
        var tw = self._cg->tu != &null
            && !is_null_addr(unwrap!(self._cg->tu)->global_scope)
            && unwrap!(self._cg->tu)->global_scope->well_known()->two_word()
        self._cg->out()->spell(n->range, "if (!(")
        self.emit(n->condition)
        self._cg->out()->spell(
            n->range,
            ")) [&]() __attribute__((cold, noinline)) noexcept { [](const auto& __kairo_am) noexcept { ",
        )

        var sd = LangMembers::string_data(tw)
        var sl = LangMembers::string_size(tw)
        var body = "const unsigned char* __kairo_ad = reinterpret_cast<const unsigned char*>(__kairo_am." + sd + "()); "
        body += z.copy() + " __kairo_ak = __kairo_am." + sl + "(); "
        body += "unsigned char __kairo_ab[" + cap + "]; "
        body += z.copy() + " __kairo_an = sizeof(" + lit + ") - 1; "
        body += "if (__kairo_an > " + cap + ") { __kairo_an = " + cap + "; } "
        body += "__builtin_memcpy(__kairo_ab, " + lit + ", __kairo_an); "
        body += "if (__kairo_ak > 0 && __kairo_an + 2 < " + cap + ") { "
        body += "__kairo_ab[__kairo_an++] = 58; __kairo_ab[__kairo_an++] = 32; "
        body += "if (__kairo_ak > " + cap + " - __kairo_an) { __kairo_ak = " + cap + " - __kairo_an; } "
        body += "__builtin_memcpy(__kairo_ab + __kairo_an, __kairo_ad, __kairo_ak); __kairo_an += __kairo_ak; } "
        body += "::" + exit + "(__kairo_ab, __kairo_an, " + f"{ABORT_EXIT_CODE}" + "); }("
        self._cg->out()->spell(n->range, body)
        self.emit(unwrap!(n->message))
        self._cg->out()->spell(n->range, "); }();")
    }

    /// The weight written on one branch of `n`, as a BranchHint: the `if`'s
    /// own `@likely` / `@unlikely` (LangAttrs) for the then-branch, the
    /// `else`'s for `of_else`. An `eval if` has no branch to weigh.
    priv fn _branch_hint(self, n: *ConditionalStmt, of_else: bool) -> u8 {
        if of_else {
            return n->else_hint
        }

        if n->is_eval || !n->has_attribute() {
            return BranchHint::None as u8
        }

        var *tbl? = self._cg->ctx->tcm->get_imm_table_for_fid(
            self._owning_fid(),
        )

        if tbl == &null {
            return BranchHint::None as u8
        }

        var kl = tbl->find_ident(LangAttrs::likely())
        var ku = tbl->find_ident(LangAttrs::unlikely())
        if kl != u32::MAX && n->has_attribute_named(kl) {
            return BranchHint::Likely as u8
        }

        if ku != u32::MAX && n->has_attribute_named(ku) {
            return BranchHint::Unlikely as u8
        }

        return BranchHint::None as u8
    }

    /// `n` is written `@unpredictable if`.
    priv fn _unpredictable(self, n: *ConditionalStmt) -> bool {
        if n->is_eval || !n->has_attribute() {
            return false
        }

        var *tbl? = self._cg->ctx->tcm->get_imm_table_for_fid(
            self._owning_fid(),
        )

        if tbl == &null {
            return false
        }

        var k = tbl->find_ident(LangAttrs::unpredictable())
        return k != u32::MAX && n->has_attribute_named(k)
    }

    /// C++'s attribute for BranchHint `h`, or "".
    priv fn _hint_attr(self, h: u8) -> string {
        if h == (BranchHint::Likely as u8) {
            return "[[likely]]"
        }

        if h == (BranchHint::Unlikely as u8) {
            return "[[unlikely]]"
        }

        return ""
    }

    priv fn _if(self, n: *ConditionalStmt) {
        var own = isa<BinaryOperatorExpr>(n->cond) // `(a == b)` brings its own parens; a second pair is C786W.
        // An `eval if` EvalIfFolding could not fold (a function body only):
        // C++ chooses, and discards the other branch in a template.
        var kw = if (n->is_eval) => ("if constexpr") else => "if"
        self._cg->out()->spell(
            SourceRange::from_bounds(n->range.start, 2 as u32),
            if (own) => (kw) else => kw + " (",
        )

        // `@unpredictable if c`: the condition is clang's
        // `__builtin_unpredictable(c)`, which marks the branch on it.
        // Bare, as the whole condition: clang keeps the hint only on a branch
        // whose condition is the builtin's own call (no cast, no `!= 0`).
        var unpred = self._unpredictable(n)
        if unpred {
            if own {
                self._cg->out()->spell(n->cond->range, "(")
            }

            self._cg->out()->spell(
                n->cond->range,
                LowerTargets::clang_unpredictable() + "(",
            )
        }

        var *saved_cond? = self._if_cond
        var *cx          = n->cond
        while !is_null_addr(cx) && isa<ParenExpr>(cx) {
            cx = cast<ParenExpr>(cx)->inner
        }

        self._if_cond = if (unpred) => (&null) else => cx
        var ev = n->is_eval as u32
        self._eval_ctx += ev
        self.emit(n->cond)
        self._eval_ctx -= ev
        self._if_cond = saved_cond
        if unpred {
            self._cg->out()->spell(n->cond->range, ")")
            if own {
                self._cg->out()->spell(n->cond->range, ")")
            }
        }

        if !own {
            self._cg->out()->spell(n->cond->range, ")")
        }

        // `@likely if` / `@unlikely if`: C++'s attribute on the then-branch,
        // which clang turns into the branch's weights.
        var hint = self._hint_attr(self._branch_hint(n, false))
        if hint.size() > 0 {
            self._cg->out()->spell(n->cond->range, hint)
        }

        self.emit_block(n->then_)
        if n->else_ != &null {
            // `} @unlikely else`: C++20 puts the attribute on the else
            // substatement, so it weighs the else branch itself.
            var eh = "else"
            var ea = self._hint_attr(self._branch_hint(n, true))
            if ea.size() > 0 {
                eh += " " + ea
            }

            self._cg->out()->spell(unwrap!(n->else_)->range, eh)
            self.emit(n->else_) // a ConditionalStmt (else-if) or a CompoundStmt.
        }
    }
}
