/// --- The Kairo Project ------------------------- Codegen/Emit/Loops.k --- ///
///
///   EmitIR, part: loops. C-style `for`, `while`, the switch dispatch
///   Lowering builds, and the loops unrolled at compile time: `eval for`
///   (Compiler/Spec/Eval.md#eval-for), `for` over a type pack, and a ranged
///   `for` over a dependent C++ range.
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

import AST::ExprFacts::strip_parens
import AST::LangItems::LowerTargets
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    ParamDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    ParenExpr,
    RangeExpr,
    raw_ordered,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Statements::{
    BindingShorthand,
    DeclStmt,
    IndexedForStmt,
    IterKind,
    RangedForStmt,
    SwitchDispatchStmt,
    WhileLoopStmt,
}
import AST::Node::Types::FixedArrayType
import Codegen::Emit::Decls
import Codegen::Emit::EmitIR::EmitIR
import Codegen::Emit::Exprs
import Codegen::Emit::Locals
import Codegen::Emit::Names
import Codegen::Emit::Stmts
import Codegen::Spell::Spell
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr

extend EmitIR {
    /// `eval for i in X { body }` (Compiler/Spec/Eval.md#eval-for): the body expanded once per
    /// value with an index pack, so in each copy `i` is a constant:
    ///
    ///   { [&]<usize... K>(::__kairo_iseq<usize, K...>) {
    ///       (... && [&]<usize I>() -> bool { constexpr T i = VAL(I); body; return true; }
    ///                .template operator()<K>());
    ///     }(__make_integer_seq<::__kairo_iseq, usize, COUNT>{}); }
    ///
    /// The `&&` fold is the unrolled loop: `continue` is `return true` from a
    /// copy, `break` `return false`, which stops the fold. A `return` sets
    /// the function's flag (and value slot) and stops it, and the code after
    /// the outermost expansion returns; an inner one stops its enclosing
    /// copy. VAL / COUNT: a range is `LO + I` and `HI - LO` (`+ 1` when
    /// inclusive); an array its elements; an eval generator's values are
    /// computed once, into `static constexpr` locals, ahead of the expansion.
    prot fn _eval_for(self, n: *RangedForStmt) {
        var sz     = "decltype(sizeof(0))"
        var at     = n->range
        var *elem? = n->iter_elem
        if elem == &null {
            self._ice(
                at,
                "EmitIR: an eval for with no element type; X gate failure",
            )
        }

        if n->bindings.size() != 1 {
            self._ice(
                at,
                "EmitIR: an eval for with other than one binding; EvalUsageChecking rejects it",
            )
        }

        var bd           = n->bindings[0]
        var *vd?         = dyn_cast_if_present<VariableDecl>(bd.decl)
        var et           = self._spell._type(elem)
        var outer        = self._ef_depth == 0
        var rt:   *Type? = null
        if self._cur_fn != &null && !self._cur_fn->is_noreturn {
            rt = self._cur_fn->return_type
        }

        if self._cur_fn != &null && self._cur_fn->panic_result != &null { // the panic result is what its `return`s carry.
            rt = self._cur_fn->panic_result
        }

        var has_val = rt != &null && rt->canonical != &null && !self.tu_is_void(rt->canonical)

        self._cg->out()->spell(at, "{")
        if outer {
            self._cg->out()->spell(
                at,
                "bool " + LowerTargets::eval_for_ret_flag() + " = false;",
            )

            if has_val {
                self._cg->out()->spell(at, self._ef_slot_decl(rt))
            }
        }

        var gk:      usize = 0
        var is_range       = n->ev_lo != &null && n->ev_hi != &null
        var is_gen         = !is_range && n->iter_kind == IterKind::User
        if is_gen {
            gk = self._ef_gens
            self._ef_gens += 1
            var gn = LowerTargets::eval_for_gen_n(gk)
            self._cg->out()->spell(
                at,
                "static constexpr " + sz + " " + gn + " = (",
            )

            self._eval_ctx += 1
            self.emit(unwrap!(n->iterable))
            self._eval_ctx -= 1
            self._cg->out()->spell(
                at,
                ")." + LowerTargets::eval_buf_count() + ";",
            )

            self._cg->out()->spell(
                at,
                "static constexpr auto " + LowerTargets::eval_for_gen(
                    gk,
                ) + " = []() consteval { ::" + LowerTargets::eval_arr() + "<" + et + ", " + gn + "> a{}; auto b = (",
            )

            self._eval_ctx += 1
            self.emit(unwrap!(n->iterable))
            self._eval_ctx -= 1
            self._cg->out()->spell(
                at,
                "); for (" + sz + " k = 0; k < " + gn + "; ++k) a." + LowerTargets::eval_arr_values() + "[k] = b." + LowerTargets::eval_buf_data() + "[k]; return a; }();",
            )
        }

        var k = LowerTargets::eval_for_pack(self._ef_depth)
        var I = LowerTargets::eval_for_index(self._ef_depth)
        self._cg->out()->spell(
            at,
            "[&]<" + sz + "... " + k + ">(::" + LowerTargets::eval_iseq() + "<" + sz + ", " + k + "...>) { (... && [&]<" + sz + " " + I + ">() -> bool {",
        )

        // The binding: a constant in each copy.
        var nm = if (vd != &null) => (self._local_name(vd)) else => LowerTargets::eval_for_unused()
        self._cg->out()->spell(
            at,
            "[[maybe_unused]] constexpr " + et + " " + nm + " = ",
        )

        if is_range {
            self._cg->out()->spell(at, "static_cast<" + et + ">((")
            self.emit(unwrap!(n->ev_lo))
            self._cg->out()->spell(
                at,
                ") + static_cast<" + et + ">(" + I + "));",
            )
        } else if is_gen {
            self._cg->out()->spell(
                at,
                LowerTargets::eval_for_gen(
                    gk,
                ) + "." + LowerTargets::eval_arr_values() + "[" + I + "];",
            )
        } else {
            self._cg->out()->spell(at, "(")
            self._eval_ctx += 1
            self.emit(unwrap!(n->iterable))
            self._eval_ctx -= 1
            self._cg->out()->spell(at, ")[" + I + "];")
        }

        var sd = self._ef_depth
        var sl = self._ef_loops
        self._ef_depth += 1
        self._ef_loops = 0
        for var i: usize = 0; i < n->body->body.size(); ++i {
            self.emit(n->body->body[i])
        }

        self._ef_depth = sd
        self._ef_loops = sl

        self._cg->out()->spell(
            at,
            "return true; }.template operator()<" + k + ">()); }(" + LowerTargets::make_index_seq() + "<::" + LowerTargets::eval_iseq() + ", " + sz + ", ",
        )

        if is_range {
            // A reversed range holds nothing: compare first, since the unsigned difference of
            // hi and lo would wrap to a huge count.
            self._cg->out()->spell(at, "((")
            self.emit(unwrap!(n->ev_hi))
            self._cg->out()->spell(at, ") < (")
            self.emit(unwrap!(n->ev_lo))
            self._cg->out()->spell(
                at,
                ") ? static_cast<" + sz + ">(0) : static_cast<" + sz + ">((",
            )

            self.emit(unwrap!(n->ev_hi))
            self._cg->out()->spell(at, ") - (")
            self.emit(unwrap!(n->ev_lo))
            self._cg->out()->spell(
                at,
                ")" + (if (n->ev_incl) => (" + 1") else => "") + "))",
            )
        } else if is_gen {
            self._cg->out()->spell(at, LowerTargets::eval_for_gen_n(gk))
        } else {
            var *arr? = dyn_cast_if_present<FixedArrayType>(
                canon_unqual(unwrap!(n->iterable)->type_),
            )

            if arr == &null {
                self._ice(
                    at,
                    "EmitIR: an eval for over something that is not a range, an array or an eval generator; EvalUsageChecking rejects it",
                )
            }

            var ext = if (unwrap!(arr)->extent_param != &null) => (self._spell._type(
                          unwrap!(arr)->extent_param,
                      ))
                      else => f"{unwrap!(arr)->size_bits}"
            self._cg->out()->spell(at, ext)
        }

        self._cg->out()->spell(at, ">{});")

        var flag = LowerTargets::eval_for_ret_flag()
        if outer {
            if has_val {
                self._cg->out()->spell(
                    at,
                    "if (" + flag + ") { return " + LowerTargets::eval_for_ret_val() + "." + LowerTargets::ctor_slot_take() + "(); }",
                )
            } else {
                self._cg->out()->spell(at, "if (" + flag + ") { return; }")
            }
        } else {
            self._cg->out()->spell(at, "if (" + flag + ") { return false; }")
        }

        self._cg->out()->spell(at, "}")
    }

    /// `for x in xs` over a type pack (`...xs: T`): the body once per
    /// element, each copy a lambda the `&&` fold calls with that element,
    ///
    ///   { (void)(... && [&](auto& x) -> bool { body; return true; }(xs)); }
    ///
    /// (the `(void)` because an empty pack folds to a bare `true`, which as
    /// a statement is clang's "expression result unused", C1119W at the
    /// user's `for`) under `_eval_for`'s protocol, which this shares: `continue` is
    /// `return true` from a copy, `break` `return false`, a `return` sets
    /// the function's flag (and value slot) and stops the fold, and the
    /// code after the outermost expansion returns.
    /// A loop over an imported C++ range that depends on the generic's own
    /// parameter (StmtTyping::_cxx_range): C++'s range-for, which picks
    /// begin()/end() per instance as every other member call on the range
    /// is. A plain binder is a copy (`auto x`), `*x` the element's address,
    /// several plain names a structured binding; the shapes StmtTyping lets
    /// through.
    prot fn _cxx_dependent_for(self, n: *RangedForStmt) {
        var at   = n->range
        var *s   = self._cg->out()
        var nb   = n->bindings.size()
        var el   = LowerTargets::range_elem()
        var head = "auto&& " + el
        var ptr  = ""
        if nb == 1 {
            var *b = n->bindings.get(0)
            if (!b->is_discard) && b->decl != &null {
                var nm = self._local_name(b->decl)
                if b->shorthand.has(BindingShorthand::Pointer) {
                    ptr = "auto* " + nm + " = " + LowerTargets::clang_addressof() + "(" + el + ");"
                } else {
                    head = "auto " + nm
                }
            } else {
                head = "[[maybe_unused]] auto&& " + el
            }
        } else {
            head = "auto ["
            for var i: usize = 0; i < nb; ++i {
                var *b = n->bindings.get(i)
                if i > 0 {
                    head = head + ", "
                }

                if b->is_discard || b->decl == &null {
                    head = head + LowerTargets::unused_binding(i)
                } else {
                    head = head + self._local_name(b->decl)
                }
            }

            head = head + "]"
        }

        s->spell(at, "for (" + head + " : ")
        self.emit(unwrap!(n->iterable))
        s->spell(at, ") {" + ptr)
        var sl = self._ef_loops
        self._ef_loops += 1 // its break/continue are this loop's, not an `eval for`'s fold.
        var open = self._dep_binders.size()
        for var i: usize = 0; i < nb; ++i {
            var *b = n->bindings.get(i)
            if b->decl != &null {
                self._dep_binders.push(unwrap!(b->decl))
            }
        }

        for var i: usize = 0; i < n->body->body.size(); ++i {
            self.emit(n->body->body[i])
        }

        while self._dep_binders.size() > open {
            self._dep_binders.pop()
        }

        self._ef_loops = sl
        s->spell(at, "}")
    }

    /// A counted loop over a range with a bound only the instance can type
    /// (StmtTyping::_instance_range). The loop variable's type is the other
    /// bound's own type, or else the instance bound's, read per instance:
    ///
    ///   { auto&& __kairo_rb = E; using __kairo_rt = __remove_cvref(decltype(__kairo_rb));
    ///     static_assert(...); __kairo_rt __kairo_lo{B}; __kairo_rt __kairo_hi{__kairo_rb};
    ///     __kairo_rt __kairo_cur = __kairo_lo;
    ///     while (__kairo_cur < __kairo_hi) { __kairo_rt i = __kairo_cur; ++__kairo_cur; BODY } }
    ///
    /// Each bound is evaluated once, in source order. The braces make a bound
    /// of another integer type a narrowing error in that instance, and the
    /// static_assert a bound that is no integer. `..=` runs to `hi` without
    /// stepping past it, as IterLowering::_range does.
    prot fn _inst_range_for(self, n: *RangedForStmt) {
        var at       = n->range
        var *s       = self._cg->out()
        var x: *Expr = unwrap!(n->iterable)
        while isa<ParenExpr>(x) {
            x = cast<ParenExpr>(x)->inner
        }

        var *r = cast<RangeExpr>(x)
        // both bounds: StmtTyping::_instance_range marks no open range
        var *rb    = unwrap!(r->begin)
        var *re    = unwrap!(r->end)
        var b_inst = rb->type_ == &null
        var e_inst = re->type_ == &null
        s->spell(at, "{")
        if n->inst_elem != &null {
            s->spell(
                at,
                "using __kairo_rt = " + self._spell._type(n->inst_elem, &null) + ";",
            )
        }

        if b_inst {
            s->spell(at, "auto&& __kairo_rb = ")
            self.emit(rb)
            s->spell(at, ";")
        } else if n->inst_elem != &null {
            s->spell(at, "__kairo_rt __kairo_lo{")
            self.emit(rb)
            s->spell(at, "};")
        }

        if e_inst {
            s->spell(at, "auto&& __kairo_re = ")
            self.emit(re)
            s->spell(at, ";")
        } else if n->inst_elem != &null {
            s->spell(at, "__kairo_rt __kairo_hi{")
            self.emit(re)
            s->spell(at, "};")
        }

        if n->inst_elem == &null {
            var from = if (b_inst) => ("__kairo_rb") else => "__kairo_re"
            s->spell(
                at,
                "using __kairo_rt = __remove_cvref(decltype(" + from + "));",
            )
        }

        s->spell(
            at,
            "static_assert(__is_integral(__kairo_rt) && !__is_same(__kairo_rt, bool), \"range bounds must be integers\");",
        )

        if b_inst {
            s->spell(at, "__kairo_rt __kairo_lo{__kairo_rb};")
        } else if n->inst_elem == &null {
            s->spell(at, "__kairo_rt __kairo_lo{")
            self.emit(rb)
            s->spell(at, "};")
        }

        if e_inst {
            s->spell(at, "__kairo_rt __kairo_hi{__kairo_re};")
        } else if n->inst_elem == &null {
            s->spell(at, "__kairo_rt __kairo_hi{")
            self.emit(re)
            s->spell(at, "};")
        }

        s->spell(at, "__kairo_rt __kairo_cur = __kairo_lo;")
        var bind = ""
        var *b   = n->bindings.get(0)
        if (!b->is_discard) && b->decl != &null {
            bind = "[[maybe_unused]] __kairo_rt " + self._local_name(b->decl) + " = __kairo_cur;"
        }

        if r->is_inclusive {
            s->spell(at, "bool __kairo_more = __kairo_lo <= __kairo_hi;")
            s->spell(at, "while (__kairo_more) {" + bind)
            s->spell(
                at,
                "__kairo_more = __kairo_cur != __kairo_hi; if (__kairo_more) { ++__kairo_cur; }",
            )
        } else {
            s->spell(
                at,
                "while (__kairo_cur < __kairo_hi) {" + bind + "++__kairo_cur;",
            )
        }

        var sl = self._ef_loops
        self._ef_loops += 1 // its break/continue are this loop's, not an `eval for`'s fold.
        for var i: usize = 0; i < n->body->body.size(); ++i {
            self.emit(n->body->body[i])
        }

        self._ef_loops = sl
        s->spell(at, "}}")
    }

    prot fn _pack_for(self, n: *RangedForStmt) {
        var at = n->range
        if n->bindings.size() != 1 {
            self._ice(
                at,
                "EmitIR: a for over a pack with other than one binding; X gate failure",
            )
        }

        var *pk? = dyn_cast_if_present<NamedIdentExpr>(n->iterable)
        if pk == &null {
            self._ice(
                at,
                "EmitIR: a for over a pack whose iterable is not the pack's name; StmtTyping classifies only that",
            )
        }

        var *vd? = dyn_cast_if_present<VariableDecl>(n->bindings[0].decl)
        var outer        = self._ef_depth == 0
        var rt:   *Type? = null
        if self._cur_fn != &null && !self._cur_fn->is_noreturn {
            rt = self._cur_fn->return_type
        }

        if self._cur_fn != &null && self._cur_fn->panic_result != &null { // the panic result is what its `return`s carry.
            rt = self._cur_fn->panic_result
        }

        var has_val = rt != &null && rt->canonical != &null && !self.tu_is_void(rt->canonical)

        self._cg->out()->spell(at, "{")
        if outer {
            self._cg->out()->spell(
                at,
                "bool " + LowerTargets::eval_for_ret_flag() + " = false;",
            )

            if has_val {
                self._cg->out()->spell(at, self._ef_slot_decl(rt))
            }
        }

        var nm = if (vd != &null) => (self._local_name(vd)) else => LowerTargets::eval_for_unused()
        self._cg->out()->spell(
            at,
            "(void)(... && [&]([[maybe_unused]] auto& " + nm + ") -> bool {",
        )

        // The element's type, for a witness call through its bound
        // (_witness_member): the pack's canonical, matched against Self.
        var pt:  *Type? = null
        var *pd?        = dyn_cast_if_present<ParamDecl>(unwrap!(pk)->resolved_decl)
        if pd != &null && pd->type_ != &null && unwrap!(pd->type_)->canonical != &null {
            pt = canon_unqual(unwrap!(pd->type_)->canonical)
        }

        self._spell.pe_gp.push(unwrap!(pt))
        self._spell.pe_name.push(nm)
        // a nullable pointer converts to one to a base in an initializer, not as
        // an argument
        var var_decl: *Decl? = vd
        self._spell.pe_var.push(var_decl)
        var sd = self._ef_depth
        var sl = self._ef_loops
        self._ef_depth += 1
        self._ef_loops = 0
        for var i: usize = 0; i < n->body->body.size(); ++i {
            self.emit(n->body->body[i])
        }

        self._ef_depth = sd
        self._ef_loops = sl
        self._spell.pe_gp.pop()
        self._spell.pe_name.pop()
        self._spell.pe_var.pop()
        self._cg->out()->spell(at, "return true; }(")
        self.emit(unwrap!(n->iterable))
        self._cg->out()->spell(at, "));")

        var flag = LowerTargets::eval_for_ret_flag()
        if outer {
            if has_val {
                self._cg->out()->spell(
                    at,
                    "if (" + flag + ") { return " + LowerTargets::eval_for_ret_val() + "." + LowerTargets::ctor_slot_take() + "(); }",
                )
            } else {
                self._cg->out()->spell(at, "if (" + flag + ") { return; }")
            }
        } else {
            self._cg->out()->spell(at, "if (" + flag + ") { return false; }")
        }

        self._cg->out()->spell(at, "}")
    }

    /// The function's return slot for a `return` out of an expansion copy:
    /// a `__kairo_slot<R>` (the constructor slots' helper), empty storage a
    /// returning copy builds the value in and the code after the expansion
    /// moves it out of. A plain `R slot{}` would ask R for a default
    /// constructor whether or not any copy returns, which a panicking
    /// function's Panic result and many records lack (clang: "no matching
    /// constructor"). EmitPlan::needs_ef_slot has the preamble define it.
    priv fn _ef_slot_decl(self, rt: *Type?) -> string {
        return "::" + LowerTargets::ctor_slot() + "<" + self._spell._type(
            rt,
        ) + "> " + LowerTargets::eval_for_ret_val() + ";"
    }

    prot fn _while(self, n: *WhileLoopStmt) {
        var own = isa<BinaryOperatorExpr>(n->cond) // `(a == b)` brings its own parens; a second pair is C786W.
        self._cg->out()->spell(
            SourceRange::from_bounds(n->range.start, 5 as u32),
            if (own) => ("while") else => "while (",
        )

        self.emit(n->cond)
        if !own {
            self._cg->out()->spell(n->cond->range, ")")
        }

        self.emit_block(n->body)
    }

    /// `switch (v) { case lo: goto L; case lo ... hi: goto L; default: goto D; }`:
    /// MatchLowering's dispatch. The cases hold only gotos, so a user
    /// `break` never meets this switch. `...` is clang's case range.
    prot fn _switch_dispatch(self, n: *SwitchDispatchStmt) {
        self._cg->out()->spell(n->range, "switch (")
        self.emit(n->value)
        self._cg->out()->spell(n->range, ") {")
        for var i: usize = 0; i < n->cases.size(); ++i {
            var *c = n->cases.get(i)
            self._cg->out()->spell(n->range, "case")
            self.emit(unwrap!(c->lo))
            if c->hi != &null {
                self._cg->out()->spell(n->range, " ... ")
                self.emit(unwrap!(c->hi))
            }

            self._cg->out()->spell(n->range, ": goto")
            self._name(c->target)
            self._cg->out()->spell(n->range, ";")
        }

        self._cg->out()->spell(n->range, "default:")
        if n->default_stmt != &null {
            self.emit(n->default_stmt)
        } else {
            self._cg->out()->spell(n->range, "goto")
            self._name(n->default_target)
            self._cg->out()->spell(n->range, ";")
        }

        self._cg->out()->spell(n->range, "}")
    }

    prot fn _for(self, n: *IndexedForStmt) {
        if n->is_eval {
            self._ice(
                n->range,
                "EmitIR: a C-style eval for; EvalUsageChecking rejects it",
            )
        }

        var *ds? = dyn_cast_if_present<DeclStmt>(n->init)
        if n->init != &null {
            if ds == &null {
                self._ice(n->range, "EmitIR: for-init is not a DeclStmt")
            }

            if !isa<VariableDecl>(unwrap!(ds)->decl) {
                self._ice(n->range, "EmitIR: for-init is not a variable")
            }
        }

        // A variable built in the order written takes union storage, which
        // the one declaration a for-init holds cannot: it is declared ahead,
        // in a block that ends with the loop, which is where the variable's
        // scope ends.
        var ahead = ds != &null && raw_ordered(cast<VariableDecl>(unwrap!(ds)->decl)->init)
        if ahead {
            self._cg->out()->spell(n->range, "{")
            self.emit(unwrap!(ds))
        }

        self._cg->out()->spell(
            SourceRange::from_bounds(n->range.start, 3 as u32),
            "for (",
        )

        if n->init != &null && !ahead {
            var *vd     = cast<VariableDecl>(unwrap!(ds)->decl)
            var *outer? = self._for_init
            self._for_init = vd
            self._var_decl(vd)
            self._for_init = outer
        }

        self._cg->out()->spell(n->range, ";")
        if !is_null_addr(n->cond) {
            self.emit(n->cond)
        }

        self._cg->out()->spell(n->range, ";")
        if !is_null_addr(n->update) {
            var *saved_stmt? = self._stmt_node
            self._stmt_node = strip_parens(n->update)
            self._emit_dropped(n->update)
            self._stmt_node = saved_stmt
        }

        self._cg->out()->spell(n->range, ")")
        self.emit_block(n->body)
        if ahead {
            self._cg->out()->spell(n->range, "}")
        }
    }
}
