/// --- The Kairo Project ------------------------- Codegen/Emit/Calls.k --- ///
///
///   EmitIR, part: calls. A call's callee and arguments, each argument cast
///   to its parameter so the call is exact, pack arguments, calls through a
///   function value, the overload sets only an instance can pick from, witness
///   members of interface-bound generics, the no-panic wrapper around a
///   callee only an instance knows, and the callee each call tells the sink
///   Sema bound (EmitSink::agree_call).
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

import API::LinkABI::call_conv_note_bit
import AST::ASTSupport::FrozenList
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::Context::SymbolTable::OverloadCell
import AST::DeclFacts::{
    decl_ffi_tag_keyword,
    decl_is_c_record,
    decl_is_imported,
    decl_pattern,
    fn_body_in_dependents,
    fn_keeps_value_params,
    param_is_plain_value,
    param_is_type_pack,
    param_type_pack_param,
    peel_ref,
}
import AST::ExprFacts::{
    arg_place,
    called_generic_closure,
    callee_decl,
    ffi_runtime_array,
    past_expansion,
    reads_noexcept_fn,
    runtime_array_of,
    strip_parens,
    strip_unsafe,
}
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    LowerTargets,
    PreambleHelper,
    cxx_root_name,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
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
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    FieldDecl,
    FunctionDecl,
    InterfaceDecl,
    ParamDecl,
    ParamOwner,
    TypeAliasDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    CallExpr,
    FinalizeKind,
    IfExpr,
    PackExpansionExpr,
    ParenExpr,
    REMAKE_DEAD,
    SubscriptExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    NullLiteralExpr,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    ChainType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    PointerType,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import Codegen::Emit::Convert
import Codegen::Emit::Ctors
import Codegen::Emit::Decls
import Codegen::Emit::EmitIR::{
    AgreeIdentMemo,
    EmitIR,
}
import Codegen::Emit::Exprs
import Codegen::Emit::Lanes
import Codegen::Emit::Locals
import Codegen::Emit::Names
import Codegen::Emit::Operators
import Codegen::Emit::Stmts
import Codegen::Plan::EmitPlan::{
    plan_agree_swap,
    plan_open_type,
    plan_scope_fns,
    plan_under_duck,
    plan_untyped_call,
    plan_untyped_op,
}
import Codegen::Spell::Spell::Speller
import Location::SourceRange::SourceRange
import Sema::Resolve::ConversionHop::ConversionHop
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend EmitIR {
    /// A call of a `cxx_ref_return` function: C++ returns `T&`, Kairo typed
    /// the call `*T`, so the reference's address is what the call is. So is
    /// a written call of a place operator (`b.op[](i)`, `p->op []=(i)`): a
    /// prvalue of the `*T` it declares. The call a subscript lowers to
    /// (`b[i]`) is the place itself, an lvalue (or untyped until an
    /// instance), and stays the reference.
    prot fn _call(self, n: *CallExpr) {
        if n->lane_adapt && self._adapt_open != n {
            self._adapting_call(n)
            return
        }

        if n->finalize != FinalizeKind::None {
            self._finally_site(n)
            return
        }

        // A dependent or deferred call is checked below, by the inner path.
        var *rf? = dyn_cast_if_present<FunctionDecl>(
            self._bound_callee(n->callee),
        )

        if rf != &null
            && (rf->cxx_ref_return
                || (n->value_category == Expr::ValueCategory::RValue
                    && Speller::is_place_operator(rf))) {
            // `*[T; N]` points at the array's record (Speller's pointee
            // rule): an imported `T (&)[N]` result is reinterpreted.
            var *pt? = dyn_cast_if_present<PointerType>(
                Speller::strip_ref(n->type_),
            )

            var arr = pt != &null
                && pt->pointee->canonical != &null
                && isa_and_present<FixedArrayType>(
                    canon_unqual(pt->pointee->canonical),
                )

            if arr {
                self._cg->out()->spell(
                    n->range,
                    "::" + LowerTargets::array_record_ptr(),
                )
            }

            var to: *Type? = null
            if pt != &null {
                to = pt->pointee
            }

            self._cg->out()->spell(n->range, "(" + Speller::address_open(to))
            self._call_inner(n)
            self._cg->out()->spell(n->range, Speller::address_close(to) + ")")
            return
        }

        self._call_inner(n)
    }

    priv fn _call_inner(self, n: *CallExpr) {
        if self._lane_form_call(n) {
            return
        }

        // A deferred f-string hole (CallExpr::fmt_dyn): the preamble's
        // template picks the put at each instance. Its callee is a
        // placeholder bound to nothing; the arguments go as written, never
        // through _arg: the template borrows its value, and a copy of an
        // element made for the call (_value_arg) is one a move-only type
        // does not have.
        if n->fmt_dyn {
            self._cg->out()->spell(
                n->callee->range,
                "::" + LowerTargets::fmt_dyn(),
            )

            self._cg->out()->synth_at_end(n->callee->range, clang::tok::l_paren)
            for var i: usize = 0; i < n->args.size(); ++i {
                if i > 0 {
                    self._cg->out()->synth_at_end(
                        n->args[i - 1]->range,
                        clang::tok::comma,
                    )
                }

                self.emit(n->args[i])
            }

            self._cg->out()->synth_at_end(n->range, clang::tok::r_paren)
            return
        }

        // A nullable test C++ answers for the instance (the one helper that
        // is a requires-expression, not a call).
        if n->helper_call == PreambleHelper::IsNullable {
            self._cg->out()->spell(
                n->callee->range,
                LowerTargets::nullable_probe(
                    self._spell.type_specifier(n->helper_arg),
                ),
            )

            return
        }

        // A preamble helper a lowering named (CallExpr::helper_call), its
        // one template argument stamped.
        if n->helper_call != PreambleHelper::None {
            var h = "::" + LowerTargets::preamble_helper(n->helper_call)

            if n->helper_arg != &null {
                h += "<" + self._spell.value_specifier(n->helper_arg) + ">"
            }

            self._cg->out()->spell(n->callee->range, h)
            self._cg->out()->synth_at_end(n->callee->range, clang::tok::l_paren)
            self._args(n, &null, true, &null)
            self._cg->out()->synth_at_end(n->range, clang::tok::r_paren)
            return
        }

        // An overload set of imported templates that only an instance can
        // split (`on_default(x)` with `x: T`: which `enable_if` holds is
        // T's question, see OverloadResolution::_instance_pending). Left
        // unpromoted by decision; it goes out as the dependent call it is,
        // by the set's one C++ name, and clang resolves it per instance.
        var dset = self._dependent_imported_set(n->callee)
        if dset.size() == 0 {
            dset = self._dependent_free_set(n)
        }

        if dset.size() > 0 {
            // Under `<T: type>` the overload only the instance picks may be
            // a Kairo function that panics, as a duck member call's may.
            var dw = self._cur_fn != &null && plan_under_duck(self._cur_fn)
            if dw {
                self._nopanic_open(n->range)
            }

            var wa = self._written_targs(n->callee)
            if wa.size() > 0 {
                var *ni? = dyn_cast<NamedIdentExpr>(n->callee)
                dset += self._set_args(
                    (if (ni != &null) => (ni->candidate_cell) else => &null),
                    wa,
                )
            }

            self._cg->out()->spell(n->callee->range, dset)
            self._cg->out()->synth_at_end(n->callee->range, clang::tok::l_paren)
            self._args(n, &null, true, &null)
            self._cg->out()->synth_at_end(n->range, clang::tok::r_paren)
            if dw {
                self._nopanic_close(n->range)
            }

            return
        }

        var callee: *Decl? = null
        if !self._dependent_arg_member(n) {
            callee = self._callee_decl(n->callee)
        }

        // `type G = T::Guard; G(x)` under `<T: type>`: the alias has no C++
        // entity and no canonical until an instance names T, so the type it
        // stands for is spelled as written and clang constructs per instance.
        var *dal? = dyn_cast_if_present<TypeAliasDecl>(callee)
        if dal != &null
            && n->ctor_decl == &null
            && dal->aliased != &null
            && unwrap!(dal->aliased)->canonical == &null
            && self._spell.dependent_member(dal->aliased).size() > 0 {
            var dnw = self._cur_fn != &null && plan_under_duck(self._cur_fn)
            var dty = self._spell._type(dal->aliased)
            if dnw {
                self._nopanic_open_of(n->range, dty)
            }

            self._cg->out()->spell(n->callee->range, dty)
            self._cg->out()->synth_at_end(n->callee->range, clang::tok::l_paren)
            self._args(n, &null, true, &null)
            self._cg->out()->synth_at_end(n->range, clang::tok::r_paren)
            if dnw {
                self._nopanic_close(n->range)
            }

            return
        }

        // A call through a `fn` value: a local, a parameter, a field, or any
        // expression of `fn` type (`make()(4)`). Its parameters are the
        // type's; an operand that names a function is a plain call below.
        var *fv? = self._fn_value_type(n->callee, callee)
        if fv != &null {
            // A call through a convention's pointer is a call with it: the
            // type spells the attribute, and the object's ABI note records it.
            if fv->call_conv != 0 {
                self._cc_bits |= call_conv_note_bit(fv->call_conv)
            }

            // `fn(...) -> !` lowers to `__kairo_fn<void(...)>`: C++ cannot
            // put noreturn on that call, so a function whose last act is
            // the call (`oom`) would fall off its end under [[noreturn]]
            // (C532W). The value's own type says it never returns; say so.
            var never = self._returns_never(fv)
            if never {
                self._cg->out()->spell(n->range, "(")
            }

            // A local bound to a small closure is called as the lambda
            // it was made from (_direct_closure).
            var dc = self._direct_callee(n->callee)
            if dc.size() > 0 {
                self._cg->out()->spell(n->callee->range, dc)
            } else {
                var close = self._raw_call_open(n->callee, fv)
                self.emit(n->callee)
                if close.size() > 0 {
                    self._cg->out()->spell(n->callee->range, close)
                }
            }

            // A generic closure's local is its generic lambda
            // (_generic_closure_local): its parameters are passed as a
            // generic function's are, which deduces none of them, so the
            // call names its instance's arguments.
            if n->instance != &null && called_generic_closure(n) != &null {
                self._cg->out()->spell(
                    n->callee->range,
                    ".template operator()" + self._spell.instance_args(
                        n->instance,
                    ),
                )
            }

            self._cg->out()->synth_at_end(n->callee->range, clang::tok::l_paren)
            self._fn_value_args(n, fv)
            self._cg->out()->synth_at_end(n->range, clang::tok::r_paren)
            if never {
                self._cg->out()->spell(
                    n->range,
                    ", " + LowerTargets::clang_unreachable() + "())",
                )
            }

            return
        }

        // `f(args)` on a C++ function object (CallExpr::functor_op): the
        // callee is the object, written as is, and clang resolves it to the
        // `operator()` Sema selected; the arguments convert to its
        // parameters, `self` bound by the object.
        var *fop? = dyn_cast_if_present<FunctionDecl>(n->functor_op)
        if fop != &null {
            self.emit(n->callee)
            self._cg->out()->synth_at_end(n->callee->range, clang::tok::l_paren)
            self._args(n, fop, true, n->instance)
            self._cg->out()->synth_at_end(n->range, clang::tok::r_paren)
            return
        }

        if callee == &null {
            // A member call on a dependent receiver (`t.value()` under
            // `<T: type>`): Sema typed it as written and bound nothing, by
            // design, `: type` bodies are checked per instance. It goes out
            // as written, receiver chain and arguments untouched, and clang
            // resolves and checks it in each instance. No parameter to convert to, no arity to check.
            // Nor a panic set: only the instance can tell the callee returns
            // a panic result, which the body cannot handle (its panics are
            // SC116E) and a discarded call would drop. The wrapper stops
            // that instance (LowerTargets::nopanic_call). So does a call of
            // a value the instance types (`w.get()(1)`): clang finds its
            // `operator()`.
            if self._dependent_member_call(n) || self._dependent_value(n->callee) {
                // The receiver may hold such a call of its own, written
                // before this one's step is.
                var *outer_step? = self._arg_dep_step
                if self._dependent_arg_member(n) {
                    var *dch = cast<ChainExpr>(n->callee)
                    self._arg_dep_step = dch->steps.get(dch->steps.size() - 1)
                }

                var nw = self._cur_fn != &null && plan_under_duck(self._cur_fn)
                if nw {
                    self._nopanic_open(n->range)
                }

                if self._dep_ext_call(n) {
                    if nw {
                        self._nopanic_close(n->range)
                    }

                    return
                }

                self.emit(n->callee)
                self._arg_dep_step = outer_step
                self._cg->out()->synth_at_end(
                    n->callee->range,
                    clang::tok::l_paren,
                )

                self._args(n, &null, true, &null)
                self._cg->out()->synth_at_end(n->range, clang::tok::r_paren)
                if nw {
                    self._nopanic_close(n->range)
                }

                return
            }

            self._ice(
                n->range,
                "EmitIR: unbound callee reached codegen; ExprTyper gate failure",
            )
        }

        var *ch?                    = dyn_cast<ChainExpr>(n->callee)
        var last: *ChainExpr::Step? = null
        if ch != &null && ch->steps.size() > 0 {
            last = ch->steps.get(ch->steps.size() - 1)
        }

        if last != &null && self._is_extension_member(last->resolved_decl) {
            self._ice(
                n->range,
                "EmitIR: an extension member called through a chain reached codegen; ExtensionLowering rewrites it to a free call",
            )
        }

        // A requirement is no C++ function: the call goes through its
        // interface's witness, which ExtensionLowering records (Compiler/Spec/Codegen.md
        // §7b.5). `T::make()` and `I::m(a)` are not rewritten yet.
        if self._is_requirement(callee) && n->witness_iface == &null {
            self._ice(
                n->range,
                "EmitIR: a call bound to an interface requirement with no recorded witness; ExtensionLowering rewrites `a.m()` through a bound (a `::` form is not built)",
            )
        }

        // The constructor, not the type the callee names: its parameters are
        // what the arguments are cast to.
        var *f? = dyn_cast_if_present<FunctionDecl>(callee)
        if n->ctor_decl != &null {
            f = dyn_cast_if_present<FunctionDecl>(n->ctor_decl)
        }

        var *inst? = n->instance
        self._cc_mark(f)
        // `__builtin_expect(c, e)` (the Expect lang item) is clang's builtin
        // here, at the call: through the library function the hint
        // weighted that function's return, and the branch the caller tests
        // kept no weight. Its `long` result goes back to Kairo's `bool`.
        var *xf? = dyn_cast_if_present<FunctionDecl>(Speller::rep(f))
        if f != &null
            && (f->lowers_to_expect || xf != &null && xf->lowers_to_expect)
            && n->args.size() == 2 {
            self._cg->out()->spell(
                n->callee->range,
                "static_cast<bool>(" + LowerTargets::clang_expect() + "(",
            )

            self._args(n, f, false, inst)
            self._cg->out()->spell(n->range, "))")
            return
        }

        // `__builtin_unpredictable(c)` is clang's builtin at the call, where
        // the branch on its result can still be formed as a select. As an
        // `if`'s whole condition it is spelled bare: clang attaches the hint
        // only to a branch whose condition is the builtin's call, and a cast
        // of its `long` back to `bool` hides it.
        if f != &null
            && (f->lowers_to_unpredictable || xf != &null && xf->lowers_to_unpredictable)
            && n->args.size() == 1 {
            var bare = self._if_cond == n
            self._cg->out()->spell(
                n->callee->range,
                if (bare) => (LowerTargets::clang_unpredictable() + "(")
                else => "static_cast<bool>(" + LowerTargets::clang_unpredictable() + "(",
            )

            self._args(n, f, false, inst)
            self._cg->out()->spell(n->range, if (bare) => (")") else => "))")
            return
        }

        // `__builtin_assume(c)` (what `@assume(c)` parses to) is likewise
        // clang's builtin at the call: behind a library call the assumption
        // would hold only inside that function. An unoptimized build tests
        // `c` and traps: nothing there uses the assumption, and a false one
        // is found at its line instead of as undefined behavior later.
        if f != &null
            && (f->lowers_to_assume || xf != &null && xf->lowers_to_assume)
            && n->args.size() == 1 {
            if self._cg->opts.check_assume {
                self._cg->out()->spell(n->callee->range, "((")
                self._args(n, f, false, inst)
                self._cg->out()->spell(
                    n->range,
                    ") ? static_cast<void>(0) : " + LowerTargets::clang_trap() + "())",
                )

                return
            }

            self._cg->out()->spell(
                n->callee->range,
                LowerTargets::clang_assume() + "(",
            )

            self._args(n, f, false, inst)
            self._cg->out()->spell(n->range, ")")
            return
        }

        // A free imported binary operator is written infix, `(a == b)`. The
        // function-call spelling `operator ==(a, b)` is looked up by name
        // first, and inside a class that declares its own `operator==` that
        // finds the member and stops: ADL never runs, so the imported free
        // one (a std iterator's) is "no matching member function".
        if f != &null
            && f->is_operator
            && !f->is_method()
            && decl_is_imported(callee)
            && self._plain_callee(n->callee)
            && n->args.size() == 2
            && f->params.size() == 2
            && f->op_token.size() == 1
            && self._infix_operator(f->op_token[0].kind) {
            self._cg->out()->spell(n->range, "(")
            self._call_arg(n, n->args[0], f->params[0], inst, f, 0)
            self._cg->out()->spell(
                n->range,
                " " + self._cg->ctx->get_spelling(f->op_token[0]) + " ",
            )

            self._call_arg(n, n->args[1], f->params[1], inst, f, 1)
            self._cg->out()->spell(n->range, ")")
            return
        }

        var ctor  = self._constructs(n, callee)
        var bound = ctor || last != &null && last->access_kind != ChainExpr::AccessKind::ColonColon
        self._check_arity(n, f, bound)

        // `Base::m(obj)`: a record's own method named by its qualified name,
        // the object as argument zero (classes-inheritance.md, Calling base
        // class methods). C++ has no such call; its spelling is
        // `obj.Base::m(...)`, which is also the NON-virtual call the
        // qualified name asks for. An extension member, a witness call and
        // a constructor have their own forms above and below.
        if !bound
            && f != &null
            && f->is_method()
            && n->args.size() > 0
            && last != &null
            && n->witness_iface == &null
            && !self._is_extension_member(callee) {
            self._cg->out()->spell(n->args[0]->range, "(")
            self._arg(n->args[0], f->params[0], inst, f)
            self._cg->out()->spell(n->args[0]->range, ").")
            var *qt? = n->qualifier
            if qt == &null
                && Speller::template_params(
                    Speller::rep((unwrap!(f->semantic_dc))->dc_owner),
                ).size() > 0 {
                qt = self._qualifying_instance(n->args[0], f)
            }

            if qt != &null {
                // Through a generic record's instance, `Box<int>::get`: the
                // arguments are on the qualifier (CallExpr::qualifier), or on
                // the object's base list (`IntBox derives Box<i32>`).
                var s = self._spell.qualifier(qt) + "::"
                if inst != &null && f->generic_params.size() > 0 {
                    s += "template " + self._spell.leaf(callee) + self._spell.instance_args(
                        inst,
                    )
                } else {
                    s += self._spell.leaf(callee)
                }

                self._cg->out()->spell(n->callee->range, s)
            } else {
                self.emit(n->callee)
            }

            self._cg->out()->synth_at_end(n->callee->range, clang::tok::l_paren)
            self._args(n, f, bound, inst, true)
            self._cg->out()->synth_at_end(n->range, clang::tok::r_paren)
            self._ask_place(f)
            // Named through a base that is a type parameter (`A::begin(self)`),
            // the call is each instance's argument's member by design, and
            // clang choosing an override of `f` there is no disagreement.
            if qt == &null || !isa_and_present<GenericParamType>(canon_unqual(qt)) {
                self._agree(n, f)
            }

            return
        }

        if ctor {
            if n->type_ == &null {
                self._ice_untyped(
                    n,
                    "EmitIR: untyped constructor call; ExprTyper gate failure",
                )
            }

            // An elaborated tag (`struct ::stat`, hidden by a function of the
            // same name) is no simple-type-specifier, so `struct ::stat()` is
            // not an expression; `__typeof__(...)` is one and names the same type.
            var ctor_head = self._spell._type(n->type_)
            if self._elaborated_tag(n->type_) {
                ctor_head = "__typeof__(" + ctor_head + ")"
            }

            // `R()` of a record that keeps a part unset has no default
            // constructor to call: Speller::value_init's build of it
            if n->args.size() == 0
                && n->ctor_decl == &null
                && self._spell.keeps_unset(n->type_)
                && !isa_and_present<FixedArrayType>(canon_unqual(n->type_)) {
                self._cg->out()->spell(
                    n->range,
                    self._spell.value_init(n->type_),
                )

                return
            }

            self._cg->out()->spell(n->callee->range, ctor_head)
        } else if n->witness_iface != &null {
            // `::ring::Scalable_witness<T>::scale(`: the receiver is argument
            // zero already, in the form the witness member takes it.
            // A generic requirement's arguments, when the call has concrete
            // ones, spelled with `template`: the witness is a dependent type.
            // A dependent call (no instance) has the written ones:
            // `A::f<B>()` cannot deduce B, and they are what clang substitutes.
            var ta = ""
            if unwrap!(f)->generic_params.size() > 0 && inst != &null {
                ta = self._spell.instance_args(inst)
            } else if self._spells_dep_args(n, f, callee) {
                ta = self._spell.args_of(self._dep_list(n), callee)
            } else if inst == &null {
                ta = self._written_args_str(
                    callee,
                    self._written_list(n->callee),
                )
            }

            self._cg->out()->spell(
                n->callee->range,
                self._witness_member(n->witness_iface, n->witness_self, unwrap!(f), ta),
            )
        } else if n->qualifier != &null {
            // A default thunk of a generic type's method: a static member of a
            // class template, named through the receiver's record so the
            // owner's arguments are spelled.
            var s = self._spell.qualifier(n->qualifier) + "::"
            var wq = if (inst != &null) => ("")
                     else => self._written_args_str(
                         callee,
                         self._written_list(n->callee),
                     )

            // A generic method called in a generic body: no instance. Every
            // argument Sema deduced, ahead of a list that wrote only some,
            // where C++ cannot find them (_spells_dep_args), and for a
            // thunk's nullary call, which writes nothing and deduces nothing.
            if inst == &null
                && f != &null
                && f->generic_params.size() > 0
                && n->dep_args.size() == f->generic_params.size()
                && (self._spells_dep_args(n, f, callee) || wq.size() == 0 && n->args.size() == 0) {
                wq = self._spell.args_of(self._dep_list(n), callee)
            }

            if inst != &null && f != &null && f->generic_params.size() > 0 {
                if self._spell.names_dependent(n->qualifier) {
                    s += "template "
                }

                s += self._spell.leaf(callee) + self._spell.instance_args(inst)
            } else if wq.size() > 0 {
                // `G<A>::f<B>()` in a generic body: no instance, so
                // the written arguments.
                if self._spell.names_dependent(n->qualifier) {
                    s += "template "
                }

                s += self._spell.leaf(callee) + wq
            } else {
                s += self._spell.leaf(callee)
            }

            self._cg->out()->spell(n->callee->range, s)
        } else if f != &null
            && f->is_operator
            && !f->is_method()
            && decl_is_imported(callee)
            && self._plain_callee(n->callee) {
            // A free imported operator is spelled as C++ looks `a == b` up:
            // unqualified, so ADL finds it, and with no template arguments.
            // Qualified, `std::operator==` misses a hidden friend (found only
            // by ADL); and an operator's arguments are always deduced, so
            // clang deduces them again from the operands' real types.
            // Spelling Kairo's would round-trip them, and C++ `char` comes
            // back as `i8`'s `signed char`: a std::string iterator's `==`
            // named `operator==<signed char*>`.
            self._cg->out()->spell(n->callee->range, self._spell.leaf(callee))
        } else if f != &null
            && f->generic_params.size() > 0
            && decl_is_imported(callee)
            && self._plain_callee(n->callee) {
            // An imported function template is called as C++ calls it: the
            // generic arguments the call WROTE, and clang deduces the rest
            // from the arguments, which Sema already had clang do
            // (OverloadResolution::_clang_substitute). Kairo's instance args
            // are the wrong spelling for the rest: a forwarding pack's
            // elements are value types (`Args&&` against an lvalue needs
            // `T&`, which only deduction produces), and a parameter only
            // C++ fills (`enable_if_t<...> = 0`) has no instance arg at all,
            // so the instance is null and `make_unique<i32>(5)` lost its
            // `<int>` along with it.
            var wa = self._written_targs(n->callee)
            var s  = self._spell.qual_name(callee)
            if wa.size() > 0 {
                s += self._spell.args_str(
                    wa,
                    &null,
                    &null,
                    true,
                    Speller::pack_start(callee),
                )
            }

            self._cg->out()->spell(n->callee->range, s)
        } else if inst != &null
            && Speller::template_params(callee).size() > 0
            && self._plain_callee(n->callee) {
            // A generic extension member's instance is `<ext args..., member args...>`.
            self._cg->out()->spell(
                n->callee->range,
                self._spell.qual_name(callee) + self._spell.instance_args(inst),
            )
        } else if inst == &null
            && n->dep_args.size() > 0
            && (self._is_extension_member(callee)
                || self._deduces_nothing(n, f)
                || self._spells_dep_args(n, f, callee))
            && Speller::template_params(callee).size() == n->dep_args.size()
            && self._plain_callee(n->callee) {
            // The same member called in a generic body, its arguments still
            // naming the body's parameters: spelled, not left to deduction.
            // The extension's parameters are the receiver's, and C++ would
            // deduce them from every parameter that names them:
            // `has(const View<T> *, T const &)` on a `View<const U>` with a
            // `U` argument is T := const U to Sema and a conflict to clang.
            // A free default thunk too: nullary, so C++ deduces nothing.
            // And a callee whose own `T` is `::__kairo_param<T>`, which
            // C++ cannot deduce at all.
            self._cg->out()->spell(
                n->callee->range,
                self._spell.qual_name(callee) + self._spell.args_of(
                    self._dep_list(n),
                    callee,
                ),
            )
        } else if last != &null
            && f != &null
            && f->generic_params.size() > 0
            && !f->is_operator
            && last->name != &null
            && last->pack_index < 0
            && (last->access_kind == ChainExpr::AccessKind::Dot
                || last->access_kind == ChainExpr::AccessKind::Arrow) {
            // `c.m<i64>()`: a generic method through its receiver
            // spells its generic arguments, or C++ must deduce them, and a
            // `T` no parameter mentions is "couldn't infer template
            // argument". From the instance (all of them, the deduced ones
            // too, as a free call's), else the written ones: a dependent
            // call, or an imported template, whose instance args are not
            // the C++ spelling (the imported-template branch above).
            // A dependent call of a callee whose own `T` is
            // `::__kairo_param<T>` (not deducible) spells what Sema deduced
            // (CallExpr::dep_args), the written ones being only a prefix.
            var ta = ""
            if inst != &null && !decl_is_imported(callee) {
                ta = self._spell.instance_args(inst)
            } else if self._spells_dep_args(n, f, callee) {
                ta = self._spell.args_of(self._dep_list(n), callee)
            } else {
                var wl = self._written_targs(n->callee)
                if wl.size() > 0 {
                    ta = if (decl_is_imported(callee)) => (self._spell.args_str(
                             wl,
                             &null,
                             &null,
                             true,
                             Speller::pack_start(callee),
                         ))
                         else => self._spell.args_of(wl, callee)
                }
            }

            if ta.size() > 0 {
                self._generic_member_callee(unwrap!(ch), last, ta)
            } else {
                self.emit(n->callee)
            }
        } else {
            self.emit(n->callee)
        }

        self._cg->out()->synth_at_end(n->callee->range, clang::tok::l_paren)
        var outer_deduced = self._deduced_args
        self._deduced_args = self._call_deduces(n, f, callee)
        self._args(n, f, bound, inst)
        self._deduced_args = outer_deduced
        self._cg->out()->synth_at_end(n->range, clang::tok::r_paren)
        self._ask_place(f)
        self._agree(n, f)
    }

    /// Tells the sink when the call just closed, of `f`, may leave clang an
    /// argument that is the call's place (EmitSink::ask_place). One that
    /// passes the argument counts too: that costs a compile, a place too few
    /// a wrong line in a reused object
    priv fn _ask_place(self, f: *FunctionDecl?) {
        if f == &null {
            return
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if !is_null_addr(p) && p->has_default && p->cxx_default.asks_place {
                self._cg->out()->ask_place()
                return
            }
        }
    }

    /// Whether call `n`, its callee bound to `callee`, constructs its type,
    /// spelled `T(args)` with the type first. ctor_decl too: a constructor
    /// call a lowering minted naming the constructor
    /// (OperatorLowering::_ctor_cast), whose owner may be a class template
    /// instance that _is_ctor's name match misses. And `T::Node(args)`: the
    /// callee is the requirement, the type is the witness's member type,
    /// constructed as any type is (CallTyping admitted it through a
    /// constructor bound).
    prot fn _constructs(self, n: *CallExpr, callee: *Decl?) -> bool {
        if n->ctor_decl != &null
            || self._is_type_decl(callee)
            || self._is_ctor(dyn_cast_if_present<FunctionDecl>(callee)) {
            return true
        }

        return isa_and_present<TypeAliasDecl>(callee)
            && n->type_ != &null
            && isa_and_present<AssocType>(canon_unqual(n->type_))
    }

    /// The declaration callee `c` is bound to, read without _callee_decl's
    /// gates: null for a callee left unbound or a callee that is no name.
    priv fn _bound_callee(self, c: *Expr) -> *Decl? {
        var *ni? = dyn_cast<NamedIdentExpr>(c)
        if ni != &null {
            return ni->resolved_decl
        }

        var *ch? = dyn_cast<ChainExpr>(c)
        if ch != &null && ch->steps.size() > 0 {
            return ch->steps.get(ch->steps.size() - 1)->resolved_decl
        }

        return &null
    }

    /// Whether _call_inner spells `n` as its constructor form and nothing
    /// around it, `T(args)` with the type first. Every form it tries ahead
    /// of that one needs a callee left unbound, a function, a value or a
    /// dependent alias, so a callee bound to a type or a constructor reaches
    /// it. An alias reaches it only with the constructor recorded.
    prot fn _spells_construction(self, n: *CallExpr) -> bool {
        if n->finalize != FinalizeKind::None
            || n->fmt_dyn
            || n->helper_call != PreambleHelper::None
            || n->functor_op != &null {
            return false
        }

        var *callee? = self._bound_callee(n->callee)
        if callee == &null {
            return false
        }

        if isa<TypeAliasDecl>(callee)
            && (n->ctor_decl == &null || self._fn_value_type(n->callee, callee) != &null) {
            return false
        }

        return self._constructs(n, callee)
    }

    /// A call of `f` whose own `T` is `::__kairo_param<T>`
    /// (Speller::call_names_own_args) that names none of its arguments: no
    /// instance, nothing Sema deduced to spell (_spells_dep_args), fewer
    /// written than `callee` has. C++ deduces it, so it reaches `f`'s
    /// deducing overload (InterfaceEmitter::_deducing_overload).
    priv fn _call_deduces(self, n: *CallExpr, f: *FunctionDecl?, callee: *Decl?) -> bool {
        return n->instance == &null
            && Speller::call_names_own_args(f)
            && !self._spells_dep_args(n, f, callee)
            && self._written_targs(n->callee).size() < Speller::template_params(
                callee,
            ).size()
    }

    /// Tells the sink that the token just written closes `n`, which Sema
    /// bound to `f` (EmitSink::agree_call). Nothing is said of a call that
    /// clang resolves by design: one in a duck body, whose callee each
    /// instance picks, and one through a witness, whose C++ callee is the
    /// witness's member and not the requirement Sema bound.
    priv fn _agree(self, n: *CallExpr, f: *FunctionDecl?) {
        if !self._cg->out()->agree_on || f == &null || n->witness_iface != &null {
            return
        }

        // A push-form call (Emit/Push.k) resolves to the generator's push
        // form, a function Sema never bound.
        if n == self._push_site {
            return
        }

        if self._cur_fn != self._agree_fn {
            self._agree_fn = self._cur_fn
            self._agree_duck = self._cur_fn != &null && plan_under_duck(self._cur_fn)
        }

        if self._agree_duck {
            return
        }

        var *d? = f
        if self._cg->opts.agree_swap_from.size() > 0 {
            d = plan_agree_swap(self._cg, f)
        }

        var nr = SourceRange()
        if !d->is_operator {
            nr = d->name.range
        } else if d->op_token.size() > 0 {
            nr = d->op_token[0].range
        }

        self._cg->out()->agree_call(n->range, d->range, nr)
        if n->via_adl && !self._cg->opts.agree_no_adl {
            self._cg->out()->agree_adl()
        }

        if !d->is_operator && d->name.kind == TokenKind::TkMacroExpand {
            self._agree_ident(d)
        }

        // Declared more than once (a prototype and its definition, an
        // out-of-line method): the stream may have written any of them, and
        // each is the same function.
        var unsafe *g = d->next_in_chain()
        for var i: u32 = 0; g != &null && (g as usize) != (d as usize) && i < 16; ++i {
            if !g->is_operator {
                self._cg->out()->agree_alt(g->name.range)
            } else if g->op_token.size() > 0 {
                self._cg->out()->agree_alt(g->op_token[0].range)
            }

            g = g->next_in_chain()
        }
    }

    /// Every declaration of a macro invocation is at the invocation, so for
    /// a macro-made `d` the position does not say which function it is:
    /// tells the sink which one it is (EmitSink::agree_ident).
    priv fn _agree_ident(self, d: *FunctionDecl) {
        var me = d->first_decl() as usize
        if self._agree_ids.get(me) == null {
            self._agree_ids[me] = self._agree_ident_of(d)
        }

        var *m? = self._agree_ids.get(me)
        if m != &null && !m->name.is_empty() {
            self._cg->out()->agree_ident(m->name, m->ord, m->n)
        }
    }

    /// `d`'s C++ name when other functions share its position, plus which
    /// of them `d` is when the invocation declares more than one function
    /// of that name. The rank comes from the plan (_agree_plan_rank); for a
    /// function the plan does not list, it is given only when every
    /// function of that name in the scope is at the invocation and this TU
    /// declares them, since a TU writes its own declarations in scope order.
    priv fn _agree_ident_of(self, d: *FunctionDecl) -> AgreeIdentMemo {
        var out  = AgreeIdentMemo{}
        var *dc? = d->semantic_dc
        if dc == &null {
            return out
        }

        var fns                   = plan_scope_fns(unwrap!(dc))
        var at                    = d->name.range.start.id
        var me                    = d->first_decl() as usize
        var here: [*FunctionDecl]
        var sib                   = false
        for var i: usize = 0; i < fns.size(); ++i {
            var *g = fns[i]
            if g->is_operator || g->name.range.start.id != at {
                continue
            }

            here.push(g)
            sib = sib || (g->first_decl() as usize) != me
        }

        // alone at its position, the position names it
        if !sib {
            return out
        }

        out.name = self._spell.tok_name(d->name, Speller::fid_of(d))
        var ord:        u32     = u32::MAX
        var named_here: [usize]
        for var i: usize = 0; i < here.size(); ++i {
            var *g = here[i]
            var gf = g->first_decl() as usize
            if gf in named_here || self._spell.tok_name(g->name, Speller::fid_of(g)) != out.name {
                continue
            }

            if gf == me {
                ord = named_here.size() as u32
            }

            named_here.push(gf)
        }

        if named_here.size() < 2 || self._agree_plan_rank(d, &out) {
            return out
        }

        var named: [usize]
        for var i: usize = 0; i < fns.size(); ++i {
            var *g = fns[i]
            var gf = g->first_decl() as usize
            if g->is_operator
                || gf in named
                || self._spell.tok_name(g->name, Speller::fid_of(g)) != out.name {
                continue
            }

            named.push(gf)
        }

        out.n = named.size() as u32
        if named.size() == named_here.size() && Speller::tu_of(d) == self._cg->tu {
            out.ord = ord
        }

        return out
    }

    /// `d`'s rank among the functions named `out.name` in its scope, in the
    /// order the plan first lists them: the order the TU first declares
    /// them in, so the order clang counts them in, overloads that are not
    /// a macro's and imported ones (declared where the TU first uses them)
    /// included. False when the plan does not list `d`: a method, whose
    /// record's definition declares it, or no plan. A count clang does not
    /// match (a declaration the plan left to an interface PCH) only makes
    /// clang fall back to the position.
    priv fn _agree_plan_rank(self, d: *FunctionDecl, @inout out: AgreeIdentMemo) -> bool {
        var *p?  = self.plan
        var *dc? = d->semantic_dc
        if p == &null || dc == &null {
            return false
        }

        var at             = unwrap!(dc) as usize
        var me             = d->first_decl() as usize
        var ord:   u32     = u32::MAX
        var named: [usize]
        var *pl            = unwrap!(p)
        for var i: usize = 0; i < pl->entries.size(); ++i {
            var *e = &pl->entries[i]
            // an early item's definition is the first declaration of a
            // compile-time function, ahead of tier 2
            var *g? = dyn_cast_if_present<FunctionDecl>(e->decl)
            if g == &null {
                g = dyn_cast_if_present<FunctionDecl>(e->eval_item)
            }

            if g == &null {
                continue
            }

            var *f    = unwrap!(g)
            var *gdc? = f->semantic_dc
            var gf    = f->first_decl() as usize
            if f->is_operator
                || gdc == &null
                || (unwrap!(gdc) as usize) != at
                || gf in named
                || self._spell.tok_name(f->name, Speller::fid_of(f)) != out.name {
                continue
            }

            if gf == me {
                ord = named.size() as u32
            }

            named.push(gf)
        }

        if ord == u32::MAX {
            return false
        }

        out.ord = ord
        out.n   = named.size() as u32
        return true
    }

    /// A call whose callee adapts to the calling function's features
    /// (CallExpr::lane_adapt): made in a lambda of the caller that captures
    /// by reference and hands the result back in the lane record, so no
    /// lane vector crosses a call by value between the two feature sets.
    /// The lambda and the call in it are inlined wherever the backend
    /// inlines, and the callee's body is then lowered with the caller's
    /// features; a call that stays a call runs the callee's own code, with
    /// the same result.
    priv fn _adapting_call(self, n: *CallExpr) {
        var *s   = self._cg->out()
        var ret  = n->type_ != &null && !self.tu_is_void(n->type_)
        var head = "([&] [[gnu::always_inline]] () "
        if ret {
            head += "-> ::" + LowerTargets::lane_ret() + "<" + self._spell._type(
                n->type_,
            ) + "> { [[clang::always_inline]] return {"
        } else {
            head += "{ [[clang::always_inline]] "
        }

        var *prev? = self._adapt_open
        self._adapt_open = n
        s->spell(n->range, head)
        self._call(n)
        s->spell(n->range, if (ret) => ("}; })().v") else => "; })()")
        self._adapt_open = prev
    }

    /// The receiver chain `ch` up to its last step `last`, then that step
    /// as `.template m<A...>`: `template` because the receiver's type may be
    /// dependent (`self` in a generic record, a `where` dispatcher's
    /// candidate call), where C++ would read the `<` as less-than; it is
    /// allowed, and inert, on a known one.
    priv fn _generic_member_callee(self, ch: *ChainExpr, last: *ChainExpr::Step, const ta: string) {
        var is_ptr    = self._chain_prefix(ch, ch->steps.size() - 1)
        var sep_arrow = is_ptr || last->access_kind == ChainExpr::AccessKind::Arrow // `op ->`, as _chain_prefix
        self._cg->out()->spell(
            last->range,
            (if (sep_arrow) => ("->") else => ".") + "template ",
        )

        if !ta.starts_with("<") { // the rest of a void form's name (args_of)
            self._cg->out()->spell(
                last->range,
                self._spell.leaf(last->resolved_decl) + ta,
            )

            return
        }

        self._member_name(last)
        self._cg->out()->spell(last->range, ta)
    }

    /// `(::__kairo_nopanic(), ` before a site whose callee only a `<T: type>`
    /// instance knows (LowerTargets::nopanic_call), `)` after it. The
    /// wrapper has no Kairo bytes: its tokens are unanchored, as five on the
    /// site's first byte would walk on into the site's own and take the `.`
    /// clang places a member-access error on. The `,` is unanchored too,
    /// expanded at the site's first byte: it is the expression a failed
    /// instance is "requested" at, and a byte it claimed could walk into a
    /// comment above once the file's bytes are taken.
    prot fn _nopanic_open(self, at: SourceRange, untyped: bool = false) {
        var tag = if (untyped) => (LowerTargets::nopanic_untyped_call())
                  else => LowerTargets::nopanic_call()
        self._cg->out()->unanchored(true)
        self._cg->out()->spell(at, "(::" + tag + "()")
        self._cg->out()->synth_at_start(at, clang::tok::comma)
        self._cg->out()->unanchored(false)
    }

    /// Call `n` takes the untyped call's check
    /// (LowerTargets::nopanic_untyped_call): plan_untyped_call, except where
    /// a duck body's own check is already at the call, whose callee is a
    /// name only the instance binds.
    prot fn _nopanic_call(self, n: *CallExpr) -> bool {
        if !plan_untyped_call(n) {
            return false
        }

        return self._cur_fn == &null
            || !plan_under_duck(self._cur_fn)
            || callee_decl(n) != &null
            || self._value_callee(n->callee)
    }

    /// `c` is a value, not a name or a member.
    priv fn _value_callee(self, c: *Expr) -> bool {
        var *e? = strip_parens(c)
        return !isa_and_present<NamedIdentExpr>(e) && !isa_and_present<ChainExpr>(e)
    }

    /// Callee `c` is a value whose type only the instance has, or a C++
    /// template's over it (`w.me()(1)`), so its `operator()` is the instance's.
    priv fn _dependent_value(self, c: *Expr) -> bool {
        return self._value_callee(c)
            && (plan_open_type(c->type_) || self._dependent_foreign_type(c->type_))
    }

    /// Who must refuse operator `e` where it panics: 1 a duck body's check,
    /// 2 the untyped call's (_nopanic_call), 0 nobody. `duck`: its operand is
    /// a duck parameter's.
    prot fn _nopanic_op_kind(self, e: *Expr, duck: bool) -> u8 {
        if duck {
            return 1
        }

        if self._cur_fn != &null && plan_under_duck(self._cur_fn) {
            return 0
        }

        return if (plan_untyped_op(e)) => (2) else => 0
    }

    /// As _nopanic_open for a construction of `ty`: the check names the
    /// type, so the wrapper's comma is the builtin one and the construction
    /// stays a prvalue, never moved (a RAII guard's move may be deleted).
    priv fn _nopanic_open_of(self, at: SourceRange, const ty: string) {
        self._cg->out()->unanchored(true)
        self._cg->out()->spell(
            at,
            "(::" + LowerTargets::nopanic_of() + "<" + ty + ">()",
        )

        self._cg->out()->synth_at_start(at, clang::tok::comma)
        self._cg->out()->unanchored(false)
    }

    prot fn _nopanic_close(self, at: SourceRange) {
        self._cg->out()->unanchored(true)
        self._cg->out()->spell(at, ")")
        self._cg->out()->unanchored(false)
    }

    /// A member of a concrete C++ instance (`out.push_back(x)` on a
    /// `vector<*Decl>`) left to its overload set because an ARGUMENT is
    /// dependent (`unsafe (cur as *Decl)` with `cur` of a `<T: type>` type):
    /// the overload cannot be picked until an instance fixes the argument,
    /// so the call goes out as written and clang resolves it per instance.
    priv fn _dependent_arg_member(self, n: *CallExpr) -> bool {
        var *ch? = dyn_cast<ChainExpr>(n->callee)
        if ch == &null || ch->steps.size() == 0 {
            return false
        }

        var *last = ch->steps.get(ch->steps.size() - 1)
        if last->resolved_decl != &null || last->candidate_cell == &null {
            return false
        }

        for var i: usize = 0; i < n->args.size(); ++i {
            if n->args[i]->is_instantiation_dependent() {
                return true
            }
        }

        return false
    }

    /// `n` calls a member Sema left unbound because its receiver is
    /// dependent (_dependent_step): the callee is a value chain whose LAST
    /// step is that member.
    priv fn _dependent_member_call(self, n: *CallExpr) -> bool {
        if self._dependent_arg_member(n) {
            return true
        }

        var *ch? = dyn_cast<ChainExpr>(n->callee)
        if ch == &null || ch->steps.size() == 0 {
            return false
        }

        var *last = ch->steps.get(ch->steps.size() - 1)
        if last->resolved_decl != &null {
            return false
        }

        return self._dependent_step(ch, last)
    }

    /// A dependent member call whose name this TU's extensions also declare,
    /// or a member an `@implicit op as` result has (CallExpr::dep_ext). An
    /// extension member is a static of its scope struct, never a C++
    /// member, so `v.size()` as written finds nothing on a `[T]` instance,
    /// and C++ applies no conversion to reach `v.get(i)` on the view. Each
    /// instance tries in order: the receiver's own member, each scope's
    /// member with the receiver's address in front, then per conversion
    /// (the order ConversionHop gave) the result's own member and each
    /// scope's, then the call as written, whose error names the member
    /// (the one token on the source). A pointer receiver goes as itself,
    /// since Kairo's `.` reads through one; `->` on a class converts
    /// nothing, as ChainBinding admits no hop there. The receiver is the outer lambda's
    /// argument and the call's arguments the inner one's, so it is still
    /// evaluated first. Every name in the inner body is dependent on its
    /// own `__kairo_R`: a non-dependent `r.size` is looked up when the outer
    /// lambda is instantiated, and errors in the branch not taken. False,
    /// with nothing written, for any other call.
    priv fn _dep_ext_call(self, n: *CallExpr) -> bool {
        if n->dep_ext.size() == 0 && n->dep_req.size() == 0 || self._dependent_arg_member(n) {
            return false
        }

        var *ch? = dyn_cast<ChainExpr>(n->callee)
        if ch == &null || ch->steps.size() == 0 {
            return false
        }

        var *last = ch->steps.get(ch->steps.size() - 1)
        if last->name == &null || last->generic_args.size() > 0 {
            return false
        }

        var nm = self._spell.tok_name(
            unwrap!(last->name)->name,
            self._owning_fid(),
        )

        if nm == "<?>" {
            return false
        }

        // One callee per scope, sorted: a scope's members of one name are
        // one C++ overload set, and dep_ext's order is the whole program's
        var qs:   [string]
        var hops: [string]
        for var i: usize = 0; i < n->dep_ext.size(); ++i {
            var *cf? = dyn_cast<FunctionDecl>(n->dep_ext[i])
            if cf != &null && OperatorFacts::is_implicit_conv(cf) {
                var h = self._hop_lambda(unwrap!(cf))
                if h.size() > 0 && !(h in hops) {
                    hops.push(h)
                }

                continue
            }

            var q   = self._spell.qual_name(n->dep_ext[i])
            var at  = qs.size()
            var dup = false
            for var j: usize = 0; j < qs.size(); ++j {
                if qs[j] == q {
                    dup = true
                    break
                }

                if q < qs[j] {
                    at = j
                    break
                }
            }

            if !dup {
                qs.insert(at, q)
            }
        }

        if qs.is_empty() && hops.is_empty() && n->dep_req.size() == 0 {
            return false
        }

        var arrow = last->access_kind == ChainExpr::AccessKind::Arrow
        var lv    = "static_cast<__kairo_R&>(__kairo_r)"
        var fw    = "static_cast<__kairo_R&&>(__kairo_r)"
        var obj = if (arrow) => (lv.copy() + ".operator->()") else => (LowerTargets::address_of(lv))
        var sep = if (arrow) => ("->") else => "."
        self._cg->out()->unanchored(true)
        self._cg->out()->spell(
            n->range,
            "([](auto&& __kairo_r) { return [&]<class __kairo_R = decltype(__kairo_r)>(auto&&... __kairo_a) -> decltype(auto) { if constexpr (__is_pointer(__remove_cvref(__kairo_R))) { ",
        )

        // A pointer is the bound type itself, or is read through by `.`.
        if !arrow {
            self._bound_tries(n, LowerTargets::address_of(lv))
        }

        self._bound_tries(n, lv)
        self._dep_ext_tries(
            n,
            last,
            nm,
            qs,
            lv,
            "->",
            lv,
            arrow,
            hops,
            "*" + lv,
        )

        self._cg->out()->spell(n->range, " } else { ")
        self._bound_tries(n, obj)
        self._dep_ext_tries(
            n,
            last,
            nm,
            qs,
            fw,
            sep,
            obj,
            !arrow,
            hops,
            if (arrow) => ("") else => lv.copy(),
        )

        self._cg->out()->spell(n->range, " } }; }(")
        self._cg->out()->unanchored(false)
        self._chain_prefix(ch, ch->steps.size() - 1)
        self._cg->out()->unanchored(true)
        self._cg->out()->spell(n->range, ")(")
        self._cg->out()->unanchored(false)
        self._args(n, &null, true, &null)
        self._cg->out()->unanchored(true)
        self._cg->out()->spell(n->range, "))")
        self._cg->out()->unanchored(false)
        return true
    }

    /// The requirements a bound in scope grants (CallExpr::dep_req), ahead of
    /// one arm of _dep_ext_call and written unanchored: the witness's member
    /// with `recv` in front where `*recv` is the bounded type and the call is
    /// well-formed. Each ends in `else`, for the next try.
    priv fn _bound_tries(self, n: *CallExpr, const recv: string) {
        var s = ""
        for var i: usize = 0; i < n->dep_req.size(); ++i {
            var *r = n->dep_req.get(i)
            var call = self._witness_member(
                r->iface,
                r->self_,
                r->req,
                self._bound_targs(r->req),
            )

            call += "(" + recv + ", static_cast<decltype(__kairo_a)&&>(__kairo_a)...)"
            var me = self._spell.type_specifier(r->self_)
            s += "if constexpr (requires { requires __is_same(__remove_cvref(decltype(*" + recv + ")), __remove_cvref(" + me + ")); "
            s += call.copy() + "; }) { return " + call + "; } else "
        }

        self._cg->out()->spell(n->range, s)
    }

    /// The type parameters requirement `f` declares, `<...>`, each read off
    /// the argument for a parameter typed as it alone: the witness's `v: V`
    /// is `__kairo_param<V>`, which deduces nothing. "" where `f` has none.
    /// shortcut: "" too where one is named only inside a type (`v: [V]`),
    /// and the call falls through; deduce it there once Sema types the call.
    priv fn _bound_targs(self, f: *FunctionDecl) -> string {
        var s = ""
        for var i: usize = 0; i < f->generic_params.size(); ++i {
            var at: usize = 0
            var hit       = false
            for var k: usize = 0; k < f->params.size() && !hit; ++k {
                var *p = f->params[k]
                if p->is_self {
                    continue
                }

                var *g? = if (p->type_ != &null) => (dyn_cast_if_present<GenericParamType>(
                              canon_unqual(unwrap!(p->type_)->canonical),
                          ))
                          else => &null
                hit = g != &null
                    && !g->is_pack
                    && g->param_index as usize == i
                    && g->owner == f->generic_params[i]->owner
                if !hit {
                    at += 1
                }
            }

            if !hit {
                return ""
            }

            s += if (i == 0) => ("<") else => ", "
            s += "__remove_cvref("
            s += LowerTargets::clang_pack_element() + f"<{at}, decltype(__kairo_a)...>)"
        }

        return if (s.size() > 0) => (s + ">") else => s
    }

    /// One arm of _dep_ext_call, written unanchored: `obj` `sep` `nm` if
    /// the call is well-formed, else each scope's `nm` with `recv` in
    /// front, else per conversion of `hops` applied to `base` (none when
    /// `base` is ""), the result's `nm` and each scope's with the result's
    /// address in front, else
    /// `obj` `sep` `nm` again. `anchor`: this is the arm the written
    /// separator picks for a receiver of known kind, so its last `sep` and
    /// `nm` are the step's own tokens, where clang reports a miss (as on
    /// the call written plainly, _dependent_member_named).
    priv fn _dep_ext_tries(self,
                           n:          *CallExpr,
                           last:       *ChainExpr::Step,
                           const nm:   string,
                           const qs:   [string],
                           const obj:  string,
                           const sep:  string,
                           const recv: string,
                           anchor:     bool,
                           const hops: [string],
                           const base: string) {
        var fa   = "(static_cast<decltype(__kairo_a)&&>(__kairo_a)...)"
        var fa_r = ", static_cast<decltype(__kairo_a)&&>(__kairo_a)...)"
        // the result is a temporary: it lives to the end of the call's
        // full-expression, as the view `v.get(i)` reads through does
        var addr = "([](auto&& __kairo_v) { return " + LowerTargets::address_of(
            "__kairo_v",
        ) + "; })("
        var mine = obj.copy() + sep + nm + fa
        var s    = "if constexpr (requires { " + mine + "; }) { return " + mine + "; } "
        for var i: usize = 0; i < qs.size(); ++i {
            var call = qs[i].copy() + "(" + recv + fa_r
            s += "else if constexpr (requires { " + call + "; }) { return " + call + "; } "
        }

        for var h: usize = 0; base.size() > 0 && h < hops.size(); ++h {
            var hv  = hops[h].copy() + "(" + base + ")"
            var own = hv.copy() + "." + nm + fa
            s += "else if constexpr (requires { " + own + "; }) { return " + own + "; } "
            for var i: usize = 0; i < qs.size(); ++i {
                var call = qs[i].copy() + "(" + addr + hv + ")" + fa_r
                s += "else if constexpr (requires { " + call + "; }) { return " + call + "; } "
            }
        }

        s += "else { return " + obj
        self._cg->out()->spell(n->range, s)
        if anchor {
            self._cg->out()->unanchored(false)
            self._dependent_member_named(last, sep)
            self._cg->out()->unanchored(true)
        } else {
            self._cg->out()->spell(n->range, sep.copy() + nm)
        }

        self._cg->out()->spell(n->range, fa + "; }")
    }

    /// `@implicit op as` member `f` as a lambda over its own class, which
    /// deduces the class's parameters from a receiver of it and converts:
    /// `[]<class T>(Vector<T>& o) -> Slice<T> { ... }`. Its parameters are
    /// renamed (rename_tparams): a `: type` body's own may share a name.
    /// A `const self` one takes a const receiver too; the other binds
    /// none, so a const receiver never reaches it. "" with no Self.
    priv fn _hop_lambda(self, f: *FunctionDecl) -> string {
        var *own? = ConversionHop::self_of(f)
        var *o?   = Speller::rep(Speller::member_owner(f))
        if own == &null || o == &null || f->return_type == &null {
            return ""
        }

        var *was? = self._spell.rename_tparams
        self._spell.rename_tparams = o
        var head = self._spell.template_head(o, true)
        var rec  = self._spell._type(own)
        var res  = self._spell._type(f->return_type)
        self._spell.rename_tparams = was
        var k = if (ConversionHop::const_self(f)) => ("const ") else => ""
        return "([]" + head + "(" + k + rec + "& __kairo_o) -> " + res + " { return static_cast<" + res + ">(__kairo_o); })"
    }

    /// CallLowering's postcondition, checked where it matters: every
    /// parameter has an argument. The one exception: trailing
    /// imported C++ defaults are omitted and clang supplies them, the one
    /// place this layer gives clang headroom, on purpose. A dependent call is
    /// as written until M2 and is not checked.
    priv fn _check_arity(self, n: *CallExpr, f: *FunctionDecl?, bound: bool) {
        if f == &null || n->is_instantiation_dependent() {
            return
        }

        var want: usize = 0
        var tail: usize = 0
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->is_self && bound {
                continue
            }

            want += 1
            if p->has_default && p->default_thunk == &null {
                tail += 1
            } else {
                tail = 0
            }
        }

        // `x.op++(0)`: C++'s postfix dummy, minted by OperatorLowering and
        // declared by no Kairo parameter (Speller::op_is_postfix).
        if Speller::op_is_postfix(f) {
            want += 1
        }

        var have = n->args.size()
        // A type pack takes any number of arguments, none included.
        var tpack = false
        for var i: usize = 0; i < f->params.size(); ++i {
            if param_is_type_pack(f->params[i]) {
                tpack = true
                break
            }
        }

        if tpack {
            want -= 1
            if have >= want {
                return
            }
        }

        if have + tail < want {
            self._ice(
                n->range,
                "EmitIR: a call short of arguments reached codegen; CallLowering owns defaults",
            )
        }

        if have > want && !f->ffi_c_variadic {
            self._ice(
                n->range,
                "EmitIR: a call with more arguments than parameters reached codegen",
            )
        }
    }

    /// A callee whose name is spelled whole: a bare name or a `::` path. A
    /// generic METHOD through `.` needs `.template m<...>` and is still
    /// Compiler/Spec/Pipeline.md item r.
    /// The one C++ name of an UNPROMOTED plain callee whose candidates are
    /// all imported functions spelled alike, or "" for any other callee.
    priv fn _dependent_imported_set(self, c: *Expr) -> string {
        if !self._plain_callee(c) {
            return ""
        }

        var cell: *OverloadCell? = null
        var *ni?                 = dyn_cast<NamedIdentExpr>(c)
        if ni != &null && ni->resolved_decl == &null {
            cell = ni->candidate_cell
        }

        var *ch? = dyn_cast<ChainExpr>(c)
        if ch != &null && ch->steps.size() > 0 {
            var *last = ch->steps.get(ch->steps.size() - 1)
            if last->resolved_decl == &null {
                cell = last->candidate_cell
            }
        }

        if cell == &null || cell->size() == 0 {
            return ""
        }

        var name = ""
        for var i: usize = 0; i < cell->size(); ++i {
            var *d? = cell->get(i)
            if d == &null || !isa<FunctionDecl>(d) || !decl_is_imported(d) {
                return ""
            }

            var s = self._spell.qual_name(d)
            if i == 0 {
                name = s.copy()
            } else if s != name {
                // one scope's name for members declared in several:
                // `cxx::std::abs` is `::abs` and `::std::__math::abs`, and
                // only `::std::abs` reaches both
                return self._written_cxx_path(c)
            }
        }

        return name
    }

    /// `cxx::a::f` as C++ names it, `::a::f`, built from the names written;
    /// "" for any other callee. Generic arguments are the caller's to add
    /// (_written_targs).
    priv fn _written_cxx_path(self, c: *Expr) -> string {
        var *ch? = dyn_cast<ChainExpr>(c)
        if ch == &null || ch->base == &null {
            return ""
        }

        var *root? = dyn_cast<NamedIdentExpr>(unwrap!(ch->base))
        if root == &null
            || self._spell.tok_name(root->name, self._owning_fid()) != cxx_root_name() {
            return ""
        }

        var path = ""
        for var i: usize = 0; i < ch->steps.size(); ++i {
            var *st = ch->steps.get(i)
            if st->access_kind != ChainExpr::AccessKind::ColonColon || st->name == &null {
                return ""
            }

            if st->generic_args.size() > 0 && i + 1 != ch->steps.size() {
                return ""
            }

            path += "::" + self._spell.tok_name(unwrap!(st->name)->name, self._owning_fid())
        }

        return path
    }

    /// The one C++ name of an UNPROMOTED plain callee whose candidates are Kairo
    /// functions spelled alike (`is_recovery(x)` over an `Expr`/`Stmt` pair)
    /// when an ARGUMENT is dependent or untyped (`x` deduced from a duck call):
    /// which overload wins is the instance's question, so the call goes out as
    /// written and clang picks per instance, as for the imported set above.
    /// "" for any other call, so an unpromoted set with plain arguments still
    /// trips the gate.
    priv fn _dependent_free_set(self, n: *CallExpr) -> string {
        if !self._plain_callee(n->callee) {
            return ""
        }

        var *ni? = dyn_cast<NamedIdentExpr>(n->callee)
        if ni == &null || ni->resolved_decl != &null || ni->candidate_cell == &null {
            return ""
        }

        var *cell? = ni->candidate_cell
        if unwrap!(cell)->size() == 0 {
            return ""
        }

        var any_dep = false
        for var j: usize = 0; j < n->args.size(); ++j {
            var *a = n->args[j]
            if a->is_instantiation_dependent() || a->type_ == &null {
                any_dep = true
            }
        }

        if !any_dep {
            return ""
        }

        var name = ""
        for var i: usize = 0; i < unwrap!(cell)->size(); ++i {
            var *d? = unwrap!(cell)->get(i)
            if d == &null || !isa<FunctionDecl>(d) {
                return ""
            }

            var s = self._spell.qual_name(d)
            if i == 0 {
                name = s.copy()
            } else if s != name {
                return ""
            }
        }

        return name
    }

    /// `<...>` of `wa`, the generic arguments written in a call the instance
    /// resolves among `cell`: as every candidate spells them (Speller::
    /// args_of), and where two differ, as a generic that holds an object of
    /// each does.
    prot fn _set_args(self, cell: *OverloadCell?, const wa: [*Type]) -> string {
        var s    = ""
        var from = wa.size()
        for var i: usize = 0; cell != &null && i < unwrap!(cell)->size(); ++i {
            var *f? = dyn_cast_if_present<FunctionDecl>(unwrap!(cell)->get(i))
            if f == &null || f->generic_params.size() == 0 {
                continue
            }

            var at = Speller::pack_start(f, true)
            if at < from {
                from = at
            }

            // an extension's member takes the extension's arguments first
            var one = if (self._is_extension_member(f)) => ("") else => self._spell.args_of(wa, f)
            if one.size() == 0 || (s.size() > 0 && s != one) {
                return self._spell.args_str(wa, &null, &null, false, from)
            }

            s = one
        }

        return if (s.size() > 0) => (s) else => self._spell.args_str(wa, &null, &null, false, from)
    }

    /// The generic-argument list written on a callee's name: a bare name's,
    /// or a chain's last step's; null for any other callee.
    priv fn _written_list(self, c: *Expr) -> *FrozenList<ChainType::GenericArg>? {
        if isa<NamedIdentExpr>(c) {
            return &cast<NamedIdentExpr>(c)->generic_args
        }

        var *ch? = dyn_cast<ChainExpr>(c)
        if ch != &null && ch->steps.size() > 0 {
            return &ch->steps.get(ch->steps.size() - 1)->generic_args
        }

        return &null
    }

    /// `::ns::I_witness<Self, A...>::m`, requirement `f` of interface
    /// instance `wi` through its witness, Self spelled from `me`; with
    /// `targs` (`<B>`) it is `::template m<B>`, the witness being a
    /// dependent type. One spelling for a witness call and a witness member
    /// used as a value.
    prot fn _witness_member(self,
                            wi0:         *Type?,
                            me:          *Type?,
                            f:           *FunctionDecl,
                            const targs: string) -> string {
        var *wi? = canon_unqual(wi0)
        if wi == &null || !isa<RecordType>(wi) {
            self._ice(
                f->range,
                "EmitIR: a witness that is not an interface instance",
            )
        }

        var *idecl? = Speller::rep(
            decl_pattern(Speller::rep(cast<RecordType>(unwrap!(wi))->decl)),
        )

        // A pack element (`for x in xs` over `...xs: T`) as Self is the
        // element's own type, read off the binding _pack_for opened
        // (Speller::pack_elem). Not `T...`, the type speller's expansion,
        // and not a bare `T` either: the fold would expand that in step
        // with `xs`, but clang refuses an unexpanded pack in a
        // declaration's initializer, which a statement-expression lowering
        // of the call puts it in. Unqualified: the Self of a `const T`
        // element is the element.
        var subj = self._spell.pack_elem(canon_unqual(me))
        if subj.size() == 0 {
            subj = self._spell.type_specifier(me)
        }

        var s = self._spell.witness_name(idecl) + self._spell.witness_args(
            subj,
            wi,
        ) + "::"
        if targs.size() > 0 {
            return s + "template " + self._spell.witness_member_name(f) + targs
        }

        return s + self._spell.witness_member_name(f)
    }

    /// The generic arguments written on a plain callee (`f<A>` or
    /// `ns::f<A>`), in order (Speller::written_arg); empty when none were
    /// written.
    prot fn _written_targs(self, c: *Expr) -> [*Type] {
        var out: [*Type]
        var gl:  *FrozenList<ChainType::GenericArg>? = null
        if isa<NamedIdentExpr>(c) {
            gl = &cast<NamedIdentExpr>(c)->generic_args
        }

        var *ch? = dyn_cast<ChainExpr>(c)
        if ch != &null && ch->steps.size() > 0 {
            gl = &ch->steps.get(ch->steps.size() - 1)->generic_args
        }

        if gl == &null {
            return out
        }

        for var i: usize = 0; i < gl->size(); ++i {
            var *ga = gl->get(i)
            if is_null_addr(ga->ty) || ga->ty->canonical == &null {
                self._ice(
                    c->range,
                    "EmitIR: a written generic argument with no type",
                )
            }

            out.push(Speller::written_arg(ga->ty))
        }

        return out
    }

    /// `t` is an imported tag C++ can only name elaborated (`struct ::stat`,
    /// its name hidden by an ordinary one): Speller::_type spells the keyword
    /// in front of it.
    priv fn _elaborated_tag(self, t: *Type?) -> bool {
        var *c? = canon_unqual(t)
        if c == &null || !isa<RecordType>(c) {
            return false
        }

        var *d? = cast<RecordType>(c)->decl
        return d != &null && decl_is_imported(d) && decl_ffi_tag_keyword(d).size() > 0
    }

    /// The binary operators C++ spells infix and a free function can overload
    /// (shifts excluded: `>>` is a split-token hazard in a template).
    priv fn _infix_operator(self, k: TokenKind) -> bool {
        return k == TokenKind::OpEqualEqual
            || k == TokenKind::OpExclaimEqual
            || k == TokenKind::OpLess
            || k == TokenKind::OpLessEqual
            || k == TokenKind::OpGreater
            || k == TokenKind::OpGreaterEqual
            || k == TokenKind::OpPlus
            || k == TokenKind::OpMinus
            || k == TokenKind::OpStar
            || k == TokenKind::OpSlash
            || k == TokenKind::OpPercent
    }

    /// A call with no args and no written generic args: C++ can deduce
    /// none of its template args (a generic default thunk is one).
    priv fn _deduces_nothing(self, n: *CallExpr, f: *FunctionDecl?) -> bool {
        return f != &null && n->args.size() == 0 && self._written_targs(n->callee).size() == 0
    }

    /// A dependent call (no instance) of `f`, whose own `T` C++ cannot
    /// deduce (Speller::call_names_own_args, array_not_deduced) or may have
    /// taken a default C++ does not know (has_default_arg), with every
    /// argument of `callee` deduced by Sema (CallExpr::dep_args): spelled
    /// from those.
    priv fn _spells_dep_args(self, n: *CallExpr, f: *FunctionDecl?, callee: *Decl?) -> bool {
        if n->instance != &null
            || n->dep_args.size() == 0
            || !(Speller::call_names_own_args(f)
                || Speller::array_not_deduced(f)
                || Speller::has_default_arg(f))
            || Speller::template_params(callee).size() != n->dep_args.size() {
            return false
        }

        // A pack element's type (`one(arg)` in `for arg in args`) names
        // the whole pack: no one argument to spell, so the call deduces.
        for var i: usize = 0; i < n->dep_args.size(); ++i {
            var *c? = canon_unqual(n->dep_args[i]->canonical)
            if c == &null
                || c->kind == TypeKind::VariadicPackType
                || c->kind == TypeKind::PackExpansionType
                || isa<GenericParamType>(c) && cast<GenericParamType>(c)->is_pack {
                return false
            }
        }

        return true
    }

    /// CallExpr::dep_args as a list for Speller::args_str.
    priv fn _dep_list(self, n: *CallExpr) -> [*Type] {
        var da: [*Type]
        for var i: usize = 0; i < n->dep_args.size(); ++i {
            da.push(n->dep_args[i])
        }

        return da
    }

    priv fn _plain_callee(self, c: *Expr) -> bool {
        if isa<NamedIdentExpr>(c) {
            return true
        }

        var *ch? = dyn_cast<ChainExpr>(c)
        if ch == &null || ch->steps.size() == 0 {
            return false
        }

        return ch->steps.get(ch->steps.size() - 1)->access_kind == ChainExpr::AccessKind::ColonColon
    }

    /// Arguments, each cast to its parameter's canonical where it differs.
    /// `bound`: the callee carries its receiver, so `self` takes no argument.
    /// `skip_object`: argument zero is the object of a qualified method
    /// call, already written in front of the callee.
    prot fn _args(self,
                  n:           *CallExpr,
                  f:           *FunctionDecl?,
                  bound:       bool,
                  inst:        *InstanceEntry?,
                  skip_object: bool = false) {
        var params = self._call_params(f, bound)
        // A type pack's run (CallLowering leaves it one argument per
        // element): every argument from the pack's slot to the surplus is the
        // pack's (_pack_arg). A deduced pack's elements ARE those arguments'
        // types (CallTyping), so only a written one converts.
        var pk         = usize::MAX
        var run: usize = 0
        var lead: usize = if (params.size() > 0 && params[0]->is_self) => (1) else => 0
        for var i: usize = 0; i < params.size(); ++i {
            if param_is_type_pack(params[i]) {
                pk = i
                break
            }
        }

        if pk != usize::MAX && n->args.size() + 1 >= params.size() {
            run = n->args.size() + 1 - params.size()
        }

        for var i: usize = 0; i < n->args.size(); ++i {
            var *a = n->args[i]
            if skip_object && i == 0 {
                continue
            }

            var first: usize = if (skip_object) => (1) else => 0
            if i > first {
                self._cg->out()->synth_at_end(
                    n->args[i - 1]->range,
                    clang::tok::comma,
                )
            }

            if pk != usize::MAX && i >= pk && i < pk + run {
                // a `const` pack's element is a reference; the others go out
                // as rvalues already
                var ro = self._rival_place(n, a, pk - lead)
                    && params[pk]->mode == ParamMode::Value
                    && !Speller::forwarding_pack(params[pk])
                if ro {
                    self._cg->out()->spell(
                        a->range,
                        "::" + LowerTargets::read_only() + "(",
                    )
                }

                self._pack_arg(n, a, params[pk], inst, i - pk)
                if ro {
                    self._cg->out()->spell(a->range, ")")
                }

                continue
            }

            var p: *ParamDecl? = null
            var pi             = i
            if pk != usize::MAX && i >= pk + run {
                pi = i + 1 - run
            }

            // an expansion ahead is one argument here and any number at the
            // instance
            var open = f != &null && past_expansion(n->args, i)
            if open {
                var at = arg_place(n->args, i, unwrap!(f), params)
                if at != usize::MAX {
                    pi   = at
                    open = false
                }
            }

            if pi < params.size() {
                p = params[pi]
            }

            if open && self._instance_number(a, p) {
                continue
            }

            var alias = self._alias_ptr_spelling(f, p, a, &null, i)
            if alias.size() > 0 {
                self._alias_value(
                    a,
                    alias,
                    if (p != &null) => (unwrap!(p)->type_) else => &null,
                    fn () { self._arg(a, p, inst, f) },
                )

                continue
            }

            self._call_arg(
                n,
                a,
                p,
                inst,
                f,
                if (pi >= lead) => (pi - lead) else => 0,
            )
        }

        // A generator call written as its push form (Emit/Push.k): the loop
        // body is the last argument.
        if self._push_call == n {
            var first: usize = if (skip_object) => (1) else => 0
            self._cg->out()->spell(
                n->range,
                (if (n->args.size() > first) => (", ") else => "") + self._push_arg,
            )

            self._push_site = n
            self._push_call = &null
        }
    }

    /// Argument `a` when only the instance knows its parameter, `p` being one
    /// it may be: a number that `p` would convert goes out as a value of its
    /// own type, which C++ converts to the parameter it reaches. True when it
    /// emitted
    priv fn _instance_number(self, a: *Expr, p: *ParamDecl?) -> bool {
        if p == &null || p->mode != ParamMode::Value || p->is_pack {
            return false
        }

        var *t? = Speller::strip_ref(a->type_)
        var *w? = Speller::strip_ref(p->type_)
        if t == w || !EmitIR::_cxx_number(t) || !EmitIR::_cxx_number(w) {
            return false
        }

        self._cg->out()->spell(
            a->range,
            "static_cast<" + self._spell.type_specifier(t) + ">(",
        )

        self.emit(a)
        self._cg->out()->spell(a->range, ")")
        return true
    }

    /// `t` is a `bool`, a character, an integer or a float the backend computes
    /// in: C++ converts any of them to any other with no cast written
    priv static fn _cxx_number(t: *Type?) -> bool {
        var *b? = dyn_cast_if_present<BuiltinType>(t)
        return b != &null
            && (b->builtin == BuiltinKind::Bool
                || b->builtin == BuiltinKind::Char
                || b->info()->is_integer()
                || b->info()->is_backend_float())
    }

    /// The imported parameter's own C++ spelling when `a` must be cast to
    /// it, or "". A C integer alias reached through a pointer
    /// (ParamDecl::cxx_alias_ptr) imports as the Kairo integer of its width,
    /// whose C++ spelling is the target's natural one: `&tid` is `unsigned
    /// int*` and i686 `pthread_create` takes `unsigned long*`. Same object,
    /// same width, and Sema already accepted the call, so the cast only
    /// tells C++ what Kairo knows. Never on a null literal: nullptr has no
    /// reinterpret_cast, and converts on its own.
    /// A call through an imported function-pointer field `cf` (_fn_value_args)
    /// casts argument `i` the same way, to the field's spelling of it.
    priv fn _alias_ptr_spelling(self,
                                f:  *FunctionDecl?,
                                p:  *ParamDecl?,
                                a:  *Expr,
                                cf: *FieldDecl?,
                                i:  usize) -> string {
        var *e = a
        while !is_null_addr(e) && isa<ParenExpr>(e) {
            e = cast<ParenExpr>(e)->inner
        }

        if is_null_addr(e) || isa<NullLiteralExpr>(e) {
            return ""
        }

        if cf != &null {
            return unwrap!(cf)->cxx_alias_param(i)
        }

        var ca = self._spell.ffi_array_param(f, p)
        if ca.size() > 0 {
            return ca
        }

        if f == &null || p == &null || p->is_self || p->is_pack {
            return ""
        }

        // a reference to a `noexcept` pointer binds the pointer cast to its type
        if p->cxx_noexcept_fn
            && !p->cxx_alias_ptr
            && p->type_ != &null
            && !unwrap!(p->type_)->is_dependent() {
            return "__remove_cvref(" + Speller::cxx_param_spelling(f, p) + ")"
        }

        if !p->cxx_alias_ptr {
            return ""
        }

        return Speller::cxx_param_spelling(f, p)
    }

    /// The C++ type that argument `a` is cast to for the imported parameter
    /// `p`, or "" for no cast: the parameter's own type, or `T` for a `T &&`.
    /// An alias parameter (ParamDecl::cxx_int_alias / cxx_float_alias) has the
    /// Kairo type of its same-width twin: `long long` is i64 on 64-bit Linux,
    /// `long` is i32 on Windows. An argument converted to that Kairo type is
    /// spelled as the twin, and C++ could call another overload than the one
    /// OverloadResolution took, such as a template `(T, T)`, or find the call
    /// ambiguous.
    /// So is the pointer handed to a Kairo method whose class has bases: a C++
    /// base's overload that takes a `noexcept` one stays visible beside it
    /// (InterfaceEmitter::_base_usings), and C++ would prefer it for a
    /// `noexcept` function
    priv fn _c_alias_spelling(self, f: *FunctionDecl?, p: *ParamDecl?, a: *Expr?) -> string {
        if f != &null
            && p != &null
            && a != &null
            && p->mode == ParamMode::Value
            && !p->is_self
            && !p->is_pack {
            var *cd? = dyn_cast_if_present<ClassDecl>(Speller::member_owner(f))
            if cd != &null
                && cd->derives_list.size() > 0
                && !decl_is_imported(f)
                && self._is_raw_fn(p->type_)
                && !unwrap!(p->type_)->is_dependent() {
                return self._spell._type(p->type_)
            }
        }

        // A clang builtin has one signature (and spells size_t `__size_t`,
        // which names nothing in the TU).
        if f == &null
            || p == &null
            || a == &null
            || !(p->cxx_int_alias || p->cxx_float_alias)
            || p->cxx_alias_ptr
            || p->is_self
            || p->is_pack
            || a->type_ == &null
            || f->ffi_builtin_id != 0 {
            return ""
        }

        // a class, an enum and a literal get no cast to the C type here
        var *x     = unwrap!(strip_unsafe(a))
        var *have? = Speller::strip_ref(a->type_)
        if !isa_and_present<BuiltinType>(have)
            || isa<IntegerLiteralExpr>(x)
            || isa<FloatingLiteralExpr>(x) {
            return ""
        }

        var sp = Speller::cxx_param_spelling(f, p)
        if !sp.ends_with("&&") {
            return sp
        }

        // An object of the parameter's Kairo type goes as it is: cast to
        // `T &&` it would be handed over as one the callee may change, and
        // cast to `T` it would be a copy. Any other argument is converted
        if have == Speller::strip_ref(p->type_)
            && (x->is_lvalue() || isa_and_present<CXXRValueRefType>(canon_unqual(a->type_))) {
            return ""
        }

        return sp[0..sp.size() - 2].copy()
    }

    /// Argument `a` of call `n`, at place `k` of its callee's parameters
    /// without `self` (Expr::inout_rivals).
    priv fn _call_arg(self,
                      n:    *CallExpr,
                      a:    *Expr,
                      p:    *ParamDecl?,
                      inst: *InstanceEntry?,
                      f:    *FunctionDecl?,
                      k:    usize) {
        // C++ deduces a template's `noexcept` parameter from a pointer that says so
        if p != &null
            && p->cxx_noexcept_fn
            && f != &null
            && f->generic_params.size() > 0
            && reads_noexcept_fn(a) {
            self.emit(a)
            return
        }

        var open = self._c_alias_spelling(f, p, a)
        if open.size() > 0 {
            open = "static_cast<" + open + ">("
        } else if self._rival_place(n, a, k) {
            open = self._rival_open(f, p, a, inst)
        }

        if open.size() > 0 {
            self._cg->out()->spell(a->range, open)
        }

        self._arg(a, p, inst, f)
        if open.size() > 0 {
            self._cg->out()->spell(a->range, ")")
        }
    }

    /// Whether `a`, at place `k` of call `n`, may be a mutable lvalue to C++
    /// where another overload takes an `@inout`. A conditional is one when its
    /// arms are, whatever Sema calls it.
    priv fn _rival_place(self, n: *CallExpr, a: *Expr, k: usize) -> bool {
        return (n->inout_rivals & Expr::rival_bit(k)) != 0
            && (a->is_lvalue() || isa_and_present<IfExpr>(strip_parens(a)))
    }

    /// What opens the cast around an unmarked argument where another overload
    /// takes an `@inout`, or "". C++ knows no marker: for a mutable lvalue it
    /// prefers a `T&` to a `const T&` and ties it with a `T`. For a parameter
    /// that is a reference, a read-only view of the argument, whatever C++
    /// type that has; for one by value, the parameter itself, built from the
    /// argument as it stands (a copy constructor may take a mutable source).
    /// `p` null: the instance picks the callee, and no one cast serves every
    /// candidate. A `T&` with `T` deduced binds a view, as a `const` type.
    priv fn _rival_open(self,
                        f:    *FunctionDecl?,
                        p:    *ParamDecl?,
                        a:    *Expr,
                        inst: *InstanceEntry?) -> string {
        var view = "::" + LowerTargets::read_only() + "("
        if f == &null || p == &null {
            return ""
        }

        // a place that shares its bit (Expr::rival_bit), or a slice's elements
        if p->mode != ParamMode::Value || p->is_pack {
            return ""
        }

        var *t? = Speller::strip_ref(a->type_)
        var *w? = Speller::strip_ref(p->type_)
        if t == &null || w == &null || p->is_self || Speller::is_unit(w) {
            return ""
        }

        var *ra? = runtime_array_of(w)
        if ra != &null {
            return "static_cast<" + self._spell.rta_view(unwrap!(ra), p->is_const, inst) + ">("
        }

        // the reference an imported winner takes was ranked as it is
        var *c? = canon_unqual(unwrap!(p->type_)->canonical)
        if isa_and_present<CXXRValueRefType>(c)
            || isa_and_present<CXXLValueRefType>(c)
            && !canon_has_const(cast<CXXLValueRefType>(unwrap!(c))->referee) {
            return ""
        }

        // a `const` scalar is by value, but a `const x: T` is a reference at
        // every T, whose address the callee may hand back
        var bare   = self._generic_typed_param(unwrap!(p), f)
        var scalar = isa<BuiltinType>(w) || isa<PointerType>(w)
        if isa_and_present<CXXLValueRefType>(c)
            || isa<FixedArrayType>(w)
            || Speller::const_param(p) && (bare || !scalar) {
            return view
        }

        // a C++ type known only by its text may have no name at the call
        if t->kind == TypeKind::OpaqueFFIType || w->kind == TypeKind::OpaqueFFIType {
            return ""
        }

        if bare || t == w {
            return "static_cast<" + self._spell.type_specifier(t) + ">("
        }

        // converted on the way. In a generic body no text names `f`'s `T`,
        // so the value has the argument's own type, which an array has none of
        if w->is_dependent() && inst == &null {
            return if (isa<FixedArrayType>(t)) => view
                   else => "static_cast<" + self._spell.type_specifier(t) + ">("
        }

        return "static_cast<" + self._spell.type_specifier(p->type_, inst) + ">("
    }

    /// Element `k` of a type pack's run. Under an instance a forwarding
    /// pack's parameter is `E&&` (Speller::param_type), which an lvalue
    /// does not bind: a by-value pack gets `static_cast<E>(x)`, the one copy
    /// any `x: T` parameter makes, and `@move` gets `static_cast<E&&>(x)`.
    /// A prvalue, a moved MOVE value (CopyMoveLowering's xvalue cast) and an
    /// expansion bind as they are, so they reach the last layer without a
    /// copy. With no instance (a dependent call) C++ deduces each element,
    /// and an lvalue binds as `E&`. Elements the arguments did not deduce
    /// (CallExpr::pack_elems) are the parameter's types with or without an
    /// instance, and the argument converts to its own.
    priv fn _pack_arg(self,
                      n:    *CallExpr,
                      a:    *Expr,
                      p:    *ParamDecl,
                      inst: *InstanceEntry?,
                      k:    usize) {
        var els:  [*Type]
        var known         = k < n->pack_elems.size()
        if known {
            for var i: usize = 0; i < n->pack_elems.size(); ++i {
                els.push(n->pack_elems[i])
            }
        } else {
            self._spell.subst_pack(param_type_pack_param(p), inst, &els)
        }

        if isa<PackExpansionExpr>(a) {
            self._pack_expansion(
                cast<PackExpansionExpr>(a),
                Speller::forwarding_pack(p) && self._pack_fixed(n, p),
            )

            return
        }

        if k >= els.size() {
            self.emit(a)
            return
        }

        var *e? = canon_unqual(els[k])
        var exact = Speller::forwarding_pack(p)
            && a->is_lvalue()
            && e != &null
            && !isa<CXXLValueRefType>(e)
            && !isa<CXXRValueRefType>(e)
            && e->kind != TypeKind::FixedArrayType
        if exact {
            var rr = if (p->mode == ParamMode::Move) => ("&&") else => ""
            self._cg->out()->spell(
                a->range,
                "static_cast<" + self._spell._type(els[k]) + rr + ">(",
            )
        }

        if known && canon_unqual(a->type_) != e {
            self._value(a, els[k])
        } else {
            self.emit(a)
        }

        if exact {
            self._cg->out()->spell(a->range, ")")
        }
    }

    /// C++ does not deduce the elements of `p`, the pack call `n` fills: they
    /// are the callee's class's (`self.add(xs...)`, `P<E...>(xs...)`), or
    /// written in the call (`add<E...>(xs...)`).
    priv fn _pack_fixed(self, n: *CallExpr, p: *ParamDecl) -> bool {
        var *g? = param_type_pack_param(p)
        if g == &null {
            return false
        }

        if !isa_and_present<FunctionDecl>(g->owner) {
            return true
        }

        var *gl? = self._written_list(n->callee)
        return gl != &null && gl->size() > g->param_index as usize
    }

    /// `f` is the function `p` is a parameter of, null when the callee is
    /// not one function Sema bound.
    priv fn _arg(self, a: *Expr, p: *ParamDecl?, inst: *InstanceEntry?, f: *FunctionDecl? = null) {
        if self._array_record_arg(a, p, f) {
            return
        }

        // an `ffi "c"` function's runtime array: the argument is already the
        // pointer its signature takes (RuntimeArrayLowering), no view
        if ffi_runtime_array(f, p) != &null {
            self.emit(a)
            return
        }

        // `&x` bound to an @inout parameter is the mode marker, not address-of.
        var *u? = dyn_cast<UnaryOperatorExpr>(a)
        if u != &null && u->is_mode_marker {
            self._mode_marker_arg(unwrap!(u))
            return
        }

        // An extension call's receiver: its pointer or object form was decided
        // in the tree (ExtensionLowering), so it is emitted as it stands.
        if p != &null && p->is_self {
            self.emit(a)
            return
        }

        if p == &null {
            if !self._value_arg(a, &null, &null, &null, inst) {
                self.emit(a)
            }

            return
        }

        var *pt? = p->type_
        if p->is_pack {
            if p->pack_type == &null {
                self._ice(
                    a->range,
                    "EmitIR: pack parameter with no slice type; CallLowering stamps it",
                )
            }

            pt = p->pack_type
        }

        if p->mode == ParamMode::Move {
            // An lvalue must be moved explicitly; a prvalue already is.
            // A parameter type naming the callee's own parameters (`T` of
            // `fn <T> move(@move x: T)`) is spelled by the argument's type
            // when the call is in a generic body: the callee's names are
            // not in scope there, and the call has no concrete instance.
            if a->is_lvalue() {
                var *mt? = pt
                var *pc? = if (pt != &null && pt->canonical != &null) => (pt->canonical) else => pt
                if pc != &null && pc->is_dependent() && a->type_ != &null && !p->is_pack {
                    mt = canon_unqual(a->type_)
                    if mt != &null && isa<CXXLValueRefType>(mt) {
                        mt = canon_unqual(cast<CXXLValueRefType>(mt)->referee)
                    }

                    if mt == &null {
                        mt = pt
                    }
                }

                self._cg->out()->spell(
                    a->range,
                    "static_cast<" + self._spell._type(mt, inst) + "&&>(",
                )

                self.emit(a)
                self._cg->out()->spell(a->range, ")")
                return
            }

            self.emit(a)
            return
        }

        if p->mode == ParamMode::Inout {
            self.emit(a)
            return
        } // an lvalue binds to T& as is.

        if param_is_plain_value(p) && self._value_arg(a, p, f, pt, inst) {
            return
        }

        self._value(a, pt, inst)
    }

    /// An array place bound to a parameter typed by a generic parameter
    /// (`const a: T`, `@inout a: T`, `@move a: T`, T an array): the
    /// parameter is a reference to the array's record (Speller::
    /// type_specifier), so the place is passed as its record,
    /// `*__kairo_arr_ptr(&a)`, whether it is a raw array or a record already.
    /// A raw array would convert to a temporary record, which `T&` cannot
    /// bind and `const T&` or `T&&` would copy.
    /// True when it emitted.
    priv fn _array_record_arg(self, a: *Expr, p: *ParamDecl?, f: *FunctionDecl?) -> bool {
        // an imported C++ template deduces from the argument itself
        if p == &null || p->is_pack || p->is_self || decl_is_imported(f) {
            return false
        }

        var *x  = a
        var *u? = dyn_cast<UnaryOperatorExpr>(a)
        if u != &null && u->is_mode_marker {
            x = u->operand
        }

        if !x->is_lvalue()
            || x->type_ == &null
            || !isa_and_present<FixedArrayType>(Speller::strip_ref(x->type_)) {
            return false
        }

        if !self._generic_typed_param(unwrap!(p), f) {
            return false
        }

        // an lvalue does not bind the `T&&` of an @move parameter
        var open = "("
        if p->mode == ParamMode::Move {
            open = "static_cast<" + self._spell.type_specifier(
                Speller::strip_ref(x->type_),
            ) + "&&>("
        }

        self._cg->out()->spell(
            a->range,
            open + "*::" + LowerTargets::array_record_ptr() + "(" + Speller::address_open(
                x->type_,
            ) + "(",
        )

        self.emit(x)
        self._cg->out()->spell(
            a->range,
            ")" + Speller::address_close(x->type_) + "))",
        )

        return true
    }

    /// `p`'s type, as its function's pattern declares it, is a generic
    /// parameter (under `const` or a reference).
    priv fn _generic_typed_param(self, p: *ParamDecl, f: *FunctionDecl?) -> bool {
        if isa_and_present<GenericParamType>(Speller::strip_ref(p->type_)) {
            return true
        }

        var *pf? = dyn_cast_if_present<FunctionDecl>(decl_pattern(f))
        if f == &null || pf == &null || pf == f {
            return false
        }

        for var i: usize = 0; i < unwrap!(f)->params.size() && i < unwrap!(pf)->params.size(); ++i {
            if unwrap!(f)->params[i] == p {
                var *pp? = unwrap!(pf)->params[i]
                return pp != &null
                    && isa_and_present<GenericParamType>(
                        Speller::strip_ref(pp->type_),
                    )
            }
        }

        return false
    }

    /// A by-value argument of a type that is, or at an instance may be,
    /// destructive (Speller::value_param_form): a move (CopyMoveLowering's
    /// `x as T&&`), the prvalue CopyMoveLowering wrapped to carry its
    /// parameter (TypeCastExpr::hand), or any other value. Its parameter
    /// may be a `T&&` (Compiler/Spec/Ownership.md#by-value-parameters), and
    /// who destroys the object depends on the callee:
    ///
    ///   - The callee ends it (_param_ends) and the argument may hand its
    ///     storage over (`hand` names this parameter). A local or a
    ///     parameter is passed as it is, its own storage; anything else,
    ///     a prvalue included, is built in `::__kairo_pass<T>(e)`, which
    ///     nothing destroys where T is destructive.
    ///   - Anything else. A prvalue goes as written: a C++ temporary,
    ///     destroyed after the call. A move is made at the argument,
    ///     `static_cast<T>(x as T&&)`: the callee gets an object of the
    ///     call's own, as a by-value parameter always was, and the moved
    ///     local was moved whether or not the callee takes the value. A
    ///     parameter that is by value in C++ is that object already, so
    ///     its argument is unchanged; so is a move into a callee nothing
    ///     is known of, from a place that keeps its destructor
    ///     (TypeCastExpr::kept), the local a move was bound to ahead of
    ///     the call, and a temporary built in the slot that holds it to
    ///     the end of its statement.
    ///
    /// `p` null: a callee Sema bound to no declaration (a `fn` value, a
    /// call clang resolves per instance), `pt` its parameter type when
    /// known. True when it emitted.
    priv fn _value_arg(self,
                       a:    *Expr,
                       p:    *ParamDecl?,
                       f:    *FunctionDecl?,
                       pt:   *Type?,
                       inst: *InstanceEntry?) -> bool {
        var *tc? = dyn_cast<TypeCastExpr>(a)
        var plain = tc == &null
            || is_null_addr(tc->operand)
            || is_null_addr(tc->target)
            || tc->target->canonical == &null
        if !plain && !isa_and_present<CXXRValueRefType>(unwrap!(tc)->target->canonical) && unwrap!(tc)->hand == &null {
            plain = true
        }

        // Any other value that is not a prvalue in C++ for certain (an
        // `if` or `match` expression whose arms move, a `??`): a `T&&`
        // parameter would bind what its arms moved without taking it, and
        // nothing would destroy that. `static_cast<T>(e)` makes the
        // call's own object of it and is the prvalue itself where `e`
        // already is one. A call's result is a prvalue and goes as it is;
        // a place (a name, a field, an element, a pointer's target) that
        // was not moved is a copy the by-value parameter makes.
        if plain {
            if a->type_ == &null || Speller::value_param_form(a->type_) == 0 {
                return false
            }

            var *x = a
            while !is_null_addr(x) && isa<ParenExpr>(x) {
                x = cast<ParenExpr>(x)->inner
            }

            if is_null_addr(x) {
                return false
            }

            if isa<CallExpr>(x) && a->value_category == Expr::ValueCategory::RValue {
                return false
            }

            if isa<NamedIdentExpr>(x)
                || isa<ChainExpr>(x)
                || isa<SubscriptExpr>(x)
                || isa<UnaryOperatorExpr>(x) {
                return false
            }

            if self._param_by_value(f, p) {
                return false
            }

            self._cg->out()->spell(
                a->range,
                "static_cast<" + self._spell._type(canon_unqual(a->type_)) + ">(",
            )

            self._plain_value(a, pt, inst)
            self._cg->out()->spell(a->range, ")")
            return true
        }

        var moves = isa_and_present<CXXRValueRefType>(unwrap!(tc)->target->canonical)

        // The operand is a `T&&` itself where it names the local a move was bound
        // to; the value's type is under it.
        var *vt? = Speller::strip_ref(unwrap!(tc)->operand->type_)
        var form = if (vt != &null) => (Speller::value_param_form(vt)) else => 0
        if form == 0 {
            if moves {
                return false
            }

            self._unhanded_value(unwrap!(tc)->operand, p, f, pt, inst)
            return true
        }

        var ts   = self._spell._type(canon_unqual(vt))
        var *hp? = dyn_cast_if_present<ParamDecl>(unwrap!(tc)->hand)
        if hp != &null && p != &null && hp->index == p->index && self._param_ends(f, p) {
            if moves && !unwrap!(tc)->instance_move && self._names_own_storage(unwrap!(tc)->operand) {
                self.emit(a)
                return true
            }

            self._cg->out()->spell(
                a->range,
                "::" + LowerTargets::value_pass() + "<" + ts + ">(",
            )

            if moves {
                self.emit(a)
            } else {
                self._plain_value(unwrap!(tc)->operand, pt, inst)
            }

            self._cg->out()->spell(a->range, ")")
            return true
        }

        if !moves {
            self._unhanded_value(unwrap!(tc)->operand, p, f, pt, inst)
            return true
        }

        if self._param_by_value(f, p) {
            return false
        }

        // The parameter refers to what this move alone reads: the local a move
        // was bound to ahead of the call, which is typed as that move is (`T&&`,
        // SeqPlan::hoist_value) and holds what the moved place gave up; and a
        // temporary in the slot that holds it to the end of its statement, which
        // ends the arguments held so last made first.
        if unwrap!(tc)->disarms == &null
            && (self._names_bound_move(unwrap!(tc)->operand)
                || self._fills_slot(unwrap!(tc)->operand)) {
            return false
        }

        // Nothing is known of the callee (clang resolves it per instance),
        // and the moved place keeps its destructor: the move goes as it
        // is, so a C++ `T&&` parameter (`std::vector::push_back`) takes
        // the value with one move, as a by-value parameter does.
        if unwrap!(tc)->kept && p == &null && pt == &null {
            return false
        }

        self._cg->out()->spell(a->range, "static_cast<" + ts + ">(")
        self.emit(a)
        self._cg->out()->spell(a->range, ")")
        return true
    }

    /// The value CopyMoveLowering wrapped to carry its parameter, where it
    /// does not hand its storage over: written as any argument that
    /// carries nothing (its arms may still move).
    priv fn _unhanded_value(self,
                            e:    *Expr?,
                            p:    *ParamDecl?,
                            f:    *FunctionDecl?,
                            pt:   *Type?,
                            inst: *InstanceEntry?) {
        if !self._value_arg(unwrap!(e), p, f, pt, inst) {
            self._plain_value(e, pt, inst)
        }
    }

    /// `p`, a parameter of `f`, is by value in C++: the parameter object
    /// is built from the argument as it stands, so the argument needs no
    /// object of its own. False for a callee or a parameter not known.
    priv fn _param_by_value(self, f: *FunctionDecl?, p: *ParamDecl?) -> bool {
        return f != &null
            && p != &null
            && (self._deduced_args || !Speller::value_param_passed_rref(f, p))
    }

    /// `e` as an argument of type `pt` with nothing added (`pt` null: as
    /// written).
    priv fn _plain_value(self, e: *Expr?, pt: *Type?, inst: *InstanceEntry?) {
        if pt == &null {
            self.emit(unwrap!(e))
            return
        }

        self._value(e, pt, inst)
    }

    /// A call of `f` runs the body whose walk decided `p`'s owner, and that
    /// body ends the object `p` names (ParamOwner): `p` is declared `T&&`
    /// (Speller::value_param_passed_rref), the call is not dispatched
    /// through a vtable or an interface's witness, the link of `f` that
    /// has the body says so, and that body is compiled with this call.
    /// False for every other callee, which leaves the object to the
    /// caller.
    priv fn _param_ends(self, f: *FunctionDecl?, p: *ParamDecl?) -> bool {
        if f == &null
            || p == &null
            || self._deduced_args
            || !Speller::value_param_passed_rref(f, p) {
            return false
        }

        var *body? = Speller::called_body(f)
        var *bp?   = Speller::body_param(f, unwrap!(p))
        if bp == &null || bp->owner == ParamOwner::Caller {
            return false
        }

        // The answer is the callee's body's, so it is read only where that
        // body is compiled with this call: a body every object that uses
        // it compiles (a generic or `inline` function), or one this very
        // object compiles, called from a body no other object compiles.
        // Anywhere else the callee's file can change its body without this
        // object being compiled again.
        return fn_body_in_dependents(body)
            || !fn_body_in_dependents(self._cur_fn) && Speller::fid_of(body) == self._owning_fid()
    }

    /// `e` names a local or a by-value parameter of the function being
    /// written, whole: storage no other name reaches once it is moved. A
    /// binder that borrows, a static and a field are someone else's
    /// storage, which a callee's reference parameter must not alias.
    priv fn _names_own_storage(self, e: *Expr?) -> bool {
        var *x? = e
        while x != &null && isa<ParenExpr>(x) {
            x = cast<ParenExpr>(x)->inner
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(x)
        if ni == &null || ni->resolved_decl == &null {
            return false
        }

        var *v? = dyn_cast_if_present<VariableDecl>(ni->resolved_decl)
        if v != &null {
            return !v->is_static()
                && !v->is_thread
                && !v->borrows
                && !v->borrow_inst
                && !v->snap_inst
                && !v->place_ref
        }

        var *q? = dyn_cast_if_present<ParamDecl>(ni->resolved_decl)
        return q != &null && q->mode == ParamMode::Value && !q->is_self && !q->is_const
    }

    /// `e` names a local typed `T&&`: one a lowering bound a move to.
    priv fn _names_bound_move(self, e: *Expr?) -> bool {
        var *ni? = dyn_cast_if_present<NamedIdentExpr>(strip_parens(e))
        return ni != &null
            && ni->type_ != &null
            && isa_and_present<CXXRValueRefType>(unwrap!(ni->type_)->canonical)
    }

    /// `e` is a temporary in the slot that holds it to the end of its
    /// statement: built here, `x = value` or `*(p = &(x = value))`
    /// (SequenceLowering::slot_of), or ahead of the call, `x` (held_local). Or
    /// it is in the local that holds it to the end of the block or the `for`
    /// loop which reads what the call left (VariableDecl::lent).
    priv fn _fills_slot(self, e: *Expr?) -> bool {
        var *x?   = strip_parens(e)
        var *out? = dyn_cast_if_present<UnaryOperatorExpr>(x)
        var *note? = dyn_cast_if_present<AssignOperatorExpr>(
            if (out != &null) => (strip_parens(out->operand)) else => &null,
        )

        var *at? = dyn_cast_if_present<UnaryOperatorExpr>(
            if (note != &null) => (strip_parens(note->rhs)) else => &null,
        )

        var *made? = dyn_cast_if_present<AssignOperatorExpr>(
            if (at != &null) => (strip_parens(at->operand)) else => x,
        )

        if made != &null && made->remake != REMAKE_DEAD {
            return false
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(
            strip_parens(if (made != &null) => (made->lhs) else => x),
        )

        var *v? = if (ni != &null) => (dyn_cast_if_present<VariableDecl>(
                      ni->resolved_decl,
                  ))
                  else => &null
        return v != &null
            && (v->starts_empty || v->lent)
            && self._names_own_storage(ni)
            && LowerTargets::holds_operand(self._local_name(v))
    }

    /// The `fn` type of a callee that is a VALUE, not a function: one whose
    /// decl (if any) is not a function or a type and whose canonical is a
    /// `fn(...)`. Null otherwise.
    priv fn _fn_value_type(self, c: *Expr?, d: *Decl?) -> *FunctionPointerType? {
        if d != &null && (isa<FunctionDecl>(d) || self._is_type_decl(d)) {
            return &null
        }

        if c == &null || c->type_ == &null {
            return &null
        }

        // A C++ subscript is a `T&` (`v[0](3)`): the value is its referee.
        var *t? = canon_unqual(peel_ref(c->type_))
        if t == &null || !isa<FunctionPointerType>(t) {
            return &null
        }

        return cast<FunctionPointerType>(t)
    }

    /// Opens the cast of `c`, the raw `unsafe fn` a call goes through, to
    /// the pointer the call is made through, and returns what closes it, ""
    /// where the call is a plain one.
    /// A pointer that may unwind is called as it is, an invoke at every
    /// level. Two are not:
    ///
    /// - An `@unwind(never)` one, unoptimized, is called as one that may
    ///   throw, so the call has a landing pad: an exception terminates in a
    ///   `noexcept` frame and is caught by a C++ arm of an enclosing `try`.
    ///   Optimized, a throw is undefined behavior, as a false `@assume` is.
    /// - A field of a C record (`ops.act(x)`, `ops.table[i](x)`), optimized,
    ///   is called as a `noexcept` one: the declaration read here is C's, and
    ///   a C function does not throw. The field's value kept in a variable
    ///   is any other pointer.
    ///
    /// Neither in a body a constant expression may run, since a
    /// reinterpret_cast is no constant, nor under -funwind, which lets the
    /// throw through.
    ///
    /// A pointer C calls by a signature of its own is called by Kairo's
    /// (Speller::c_fn), but one a header declares has the header's types.
    priv fn _raw_call_open(self, c: *Expr, f: *FunctionPointerType) -> string {
        var as_is = self._cg->opts.unwind || self._in_eval()
        var trap  = self._cg->opts.raw_calls_trap_unwind
        if !decl_is_imported(self._read_decl(c)) {
            var cfn = self._spell.c_fn(f, trap && !as_is)
            if cfn.size() > 0 {
                self._cg->out()->spell(c->range, cfn + "{")
                return "}"
            }
        }

        if !f->is_raw || f->is_unprototyped || as_is {
            return ""
        }

        if trap != f->is_noexcept || !trap && !self._c_field(c) {
            return ""
        }

        // A convention is no part of a mangled name, so two instances of
        // the helper would be one function: the type is spelled instead.
        self._cg->out()->spell(
            c->range,
            if (f->call_conv != 0) => ("reinterpret_cast<" + self._spell.raw_fn_type(
                f,
                if (trap) => ("") else => " noexcept",
            ) + ">(")
            else => "::" + LowerTargets::raw_call() + "(",
        )

        return ")"
    }

    /// `c` reads a field of an imported record with C linkage, or an element
    /// of one.
    priv fn _c_field(self, c: *Expr) -> bool {
        var *fd? = dyn_cast_if_present<FieldDecl>(self._read_decl(c))
        return decl_is_c_record(Speller::member_owner(fd))
    }

    /// The declaration of the place `c` reads, or reads an element of.
    priv fn _read_decl(self, c: *Expr) -> *Decl? {
        var *x? = strip_unsafe(c)
        while x != &null && isa<SubscriptExpr>(x) {
            x = strip_unsafe(cast<SubscriptExpr>(x)->base)
        }

        return self._field_of(x)
    }

    /// True when `f` is `fn(...) -> !`.
    priv fn _returns_never(self, f: *FunctionPointerType) -> bool {
        if f->return_type == &null || unwrap!(f->return_type)->canonical == &null {
            return false
        }

        var *r? = canon_unqual(unwrap!(f->return_type)->canonical)
        if r == &null || r->kind != TypeKind::BuiltinType {
            return false
        }

        return cast<BuiltinType>(r)->builtin == BuiltinKind::Never
    }

    /// Arguments of a call through a `fn` value, each as its parameter in
    /// the type: `@inout` bare, `@move` cast to `T&&` from an lvalue, the
    /// rest through the exactness cast, as for a function's (_arg).
    priv fn _fn_value_args(self, n: *CallExpr, f: *FunctionPointerType) {
        // Through an imported function-pointer field, a pointer to a C
        // integer alias goes as the field's parameter spells it
        // (FieldDecl::cxx_alias_param).
        var *cf? = dyn_cast_if_present<FieldDecl>(self._field_of(n->callee))
        for var i: usize = 0; i < n->args.size(); ++i {
            var *a = n->args[i]
            if i > 0 {
                self._cg->out()->synth_at_end(
                    n->args[i - 1]->range,
                    clang::tok::comma,
                )
            }

            if i >= f->params.size() {
                self.emit(a)
                continue
            }

            var *pt = *f->params.get(i)
            var m   = *f->modes.get(i)
            var *u? = dyn_cast<UnaryOperatorExpr>(a)
            if u != &null && u->is_mode_marker {
                self._mode_marker_arg(unwrap!(u))
                continue
            }

            if m == ParamMode::Inout {
                self.emit(a)
                continue
            }

            if m == ParamMode::Move && a->is_lvalue() {
                self._cg->out()->spell(
                    a->range,
                    "static_cast<" + self._spell._type(pt) + "&&>(",
                )

                self.emit(a)
                self._cg->out()->spell(a->range, ")")
                continue
            }

            var alias = self._alias_ptr_spelling(&null, &null, a, cf, i)
            if alias.size() > 0 {
                self._alias_value(
                    a,
                    alias,
                    pt,
                    fn () { self._fn_value_arg(a, pt) },
                )
            } else {
                self._fn_value_arg(a, pt)
            }
        }
    }

    /// The value behind a `fn` value is not known to end what it is passed:
    /// a moved argument is an object of the call's own.
    priv fn _fn_value_arg(self, a: *Expr, pt: *Type) {
        if !self._value_arg(a, &null, &null, pt, &null) {
            self._value(a, pt)
        }
    }

    /// The parameters an argument list maps onto: `self` excluded only when
    /// `bound`; an extension call passes its receiver as argument zero.
    priv fn _call_params(self, f: *FunctionDecl?, bound: bool) -> [*ParamDecl] {
        var out: [*ParamDecl]
        if f == &null {
            return out
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->is_self && bound {
                continue
            }

            out.push(p)
        }

        return out
    }

    prot fn _callee_decl(self, c: *Expr) -> *Decl? {
        var *ni? = dyn_cast<NamedIdentExpr>(c)
        if ni != &null {
            if ni->resolved_decl == &null && ni->candidate_cell != &null {
                self._ice(
                    ni->range,
                    "EmitIR: unpromoted callee; ExprTyper gate failure",
                )
            }

            return ni->resolved_decl
        }

        var *ch? = dyn_cast<ChainExpr>(c)
        if ch != &null && ch->steps.size() > 0 {
            var *last = ch->steps.get(ch->steps.size() - 1)
            if last->resolved_decl == &null && last->candidate_cell != &null {
                // Left to each instance: spelled as written below.
                if self._dependent_step(ch, last) {
                    return &null
                }

                self._ice(
                    c->range,
                    "EmitIR: unpromoted callee step; ExprTyper gate failure",
                )
            }

            return last->resolved_decl
        }

        return &null // a fn-pointer expression; no decl to consult.
    }

    /// `d` is declared in an interface: a requirement, never a C++ function.
    priv fn _is_requirement(self, d: *Decl?) -> bool {
        if d == &null || !isa<FunctionDecl>(d) || d->semantic_dc == &null {
            return false
        }

        var *home? = (unwrap!(d->semantic_dc))->owner_decl()
        return home != &null && isa<InterfaceDecl>(home)
    }
}
