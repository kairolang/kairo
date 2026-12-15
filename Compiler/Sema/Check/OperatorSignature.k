/// --- The Kairo Project --------------- Sema/Check/OperatorSignature.k --- ///
///
/// The rules an operator DECLARATION obeys, checked once, here, so
/// no lowering ever meets a shape it cannot render.
///
///   \detail
///     - `=` is generated from the constructors and `===` is a builtin on
///       nullables: neither is overloadable.
///     - `&&`, `||`, `!`, unary `&` and `*`, `.`, `::`, `..`: not overloadable.
///     - An operator takes no defaults and no pack: OperatorLowering mints
///       positional calls, and CallLowering never sees them.
///     - Arity follows the table in the Operators reference: `+`/`-` unary
///       or binary, `in` containment (one) or iteration (none), `as`,
///       `delete`, `await`, `spawn`, `thread`, `panic`, `~` unary, `->` unary,
///       everything else binary.
///       A free operator's first parameter is the receiver.
///     - Results: `in` containment returns bool, a compound assignment
///       returns nothing (it is a statement). A comparison and `<=>` return
///       any type.
///       `[]` returning a safe `*T` / `*const T` is a place
///       (C++ gets `T&`); any other result makes it a value operator, so a
///       pointer returned BY VALUE from one is not expressible. `unsafe *T`
///       is neither and is rejected. `->` returns a safe pointer, always.
///     - One definition per pair: a type declares `op +` OR `op +=`; the
///       other is derived (OperatorTyping). Both in one type is an error.
///     - Extension operators are free functions taking `Self*`, which C++
///       accepts for every operator that can be a non-member; `[]`, `->`,
///       `delete` must be members and are declared in the type's body.
///       `as` is the exception: Kairo applies a conversion itself and writes
///       the call at every use, so an extension's `op as` is a static member
///       of its scope (Speller::operator_name) that C++ never looks up.
///     - `++`/`--` without `l`/`r`: prefix, with a warning.
///     - `@implicit` goes on an `op as` (a member's or an extension's) and
///       nowhere else; it opens the conversion to Conversion::implicit's
///       user rung.
///     - A record whose iteration `op in` gives C++ its `begin()` /
///       `end()` exports its own public `begin` / `end` as `_begin` /
///       `_end`, with a warning (OperatorFacts::cxx_range_renamed).
///
///   Phase: CHECK, after T (canonical return types), before X.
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

import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::SymbolTable::{
    DeclName,
    SymbolTable,
}
import AST::DeclFacts::{
    decl_bases,
    decl_is_imported,
    decl_name,
    decl_name_tok,
    decl_pattern,
    decl_safe_namesake_of,
    decl_unsafe_dtor,
    derives_comparisons,
}
import AST::LangItems::{
    LangAttrs,
    LowerTargets,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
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
    ExtensionDecl,
    FunctionDecl,
    ParamDecl,
    StructDecl,
    UnionDecl,
}
import AST::Node::Program::TopLevelKind
import AST::Node::Statements::IterYield
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import AST::VisibilityFacts::{
    default_visibility_of,
    visibility_word,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

pub class OperatorSignatureCheck derives RecursiveASTVisitor<OperatorSignatureCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil

    fn OperatorSignatureCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        var *items = &unwrap!(tu->program)->items
        for var i: usize = 0; i < items->size(); ++i {
            var item = *items->get(i)
            match item.get_kind() {
                case TopLevelKind::Decl {
                    self.dispatch_decl(item.as_decl())
                } default {
                    0
                }
            }
        }
    }

    /// # unsafe operators

    /// Operator syntax never calls an unsafe operator (unsafe.mdx), in any
    /// scope; only the explicit `unsafe x.op+(y)` does. Said at the
    /// declaration, where the operator looks usable as one. Not said of a
    /// subscript, which `unsafe v[i]` calls.
    priv fn _warn_unsafe_operator(self, f: *FunctionDecl) {
        var sym = OperatorFacts::symbol(f)
        var b = self.sc->diag->report(
            DiagID::SC487W,
            f->range.start,
            f"an unsafe operator is not called by operator syntax, not even in an unsafe block or 'unsafe (a {sym} b)': call it as 'unsafe a.op{sym}(b)', or 'a.op{sym}(b)' inside an unsafe block",
        )

        b.first(f->range)
        var *g? = decl_safe_namesake_of(f)
        if g != &null {
            b.note(
                DiagCode(DiagID::SC487N),
                unwrap!(g)->range.start,
                f"operator syntax calls this safe 'op {sym}'",
            )->child_first(unwrap!(g)->range)
        }

        b.emit()
    }

    /// An unsafe `op finally` (decl_unsafe_dtor). A destructor runs wherever
    /// a value of its type ends (a scope's end, a reassignment, `@destroy`),
    /// where no call is written for `unsafe` to prefix, so it has no unsafe
    /// form, beside a safe one or alone.
    priv fn _refuse_unsafe_dtor(self, f: *FunctionDecl) {
        var at = if (f->unsafe_at.is_valid()) => (f->unsafe_at) else => f->range
        var b = self.sc->diag->report(
            DiagID::SC001E,
            at.start,
            "a destructor cannot be 'unsafe': it runs wherever a value is destroyed, where no call is written that 'unsafe' could prefix",
        )

        b.first(at, "declared 'unsafe' here")
        var owner: *Decl? = null
        if f->semantic_dc != &null {
            owner = unwrap!(f->semantic_dc)->dc_owner
        }

        if owner != &null {
            var nt = decl_name_tok(owner)
            b.note(
                DiagCode(DiagID::SC001N),
                nt.range.start,
                f"every '{self._tu.decl_name(owner)}' value runs it when it is destroyed",
            )->child_first(nt.range)
        }

        if f->unsafe_at.is_valid() {
            b.remove(f->unsafe_at, "remove 'unsafe'")
        }

        b.emit()
    }

    /// # one declaration

    fn visit_function_decl(self, f: *FunctionDecl) -> bool {
        if is_null_addr(f) || f->is_poisoned() {
            return true
        }

        // `@implicit` means one thing: this `op as` may be applied without
        // being written. On anything else it would be silently ignored.
        if OperatorFacts::has_implicit_attr(f) && !OperatorFacts::is_implicit_conv(f) {
            self._err_id(
                f,
                DiagID::SC115E,
                LangAttrs::quoted(
                    LangAttrs::implicit_conversion(),
                ) + " applies only to a conversion operator: 'fn op as (self) -> T' in a type's body or an extension",
            )

            return true
        }

        if !f->is_operator {
            if !f->is_out_of_line() && !decl_is_imported(f) && OperatorFacts::cxx_range_renamed(f) {
                self._cxx_range_renamed(f)
            }

            return true
        }

        if decl_is_imported(f) { // C++'s own rules applied already.
            return true
        }

        var sym = OperatorFacts::symbol(f)      // for the messages; identity is by kind.
        var k   = OperatorFacts::single_kind(f)
        var subs = OperatorFacts::is_subscript(f) || OperatorFacts::is_subscript_set(f)
        if decl_unsafe_dtor(f) {
            self._refuse_unsafe_dtor(f)
        } else if f->is_unsafe() && !subs {
            // a subscript takes the prefix as a call does: `unsafe v[i]` calls it
            self._warn_unsafe_operator(f)
        }

        var *lex?  = f->lexical_dc
        var in_ext = lex != &null && lex->dc_kind == DeclContextKind::Extension
        var member = f->is_method() || in_ext

        if k == TokenKind::OpEqual {
            self._err(
                f,
                "'=' is not overloadable; assignment is generated from the type's constructors",
            )

            return true
        }

        if k == TokenKind::OpEqualEqualEqual {
            self._err(
                f,
                "'===' is not overloadable; it is 'both present and equal' on nullable operands",
            )

            return true
        }

        if OperatorFacts::is_not_overloadable(k) {
            self._err(f, f"'{sym}' is not overloadable")
            return true
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->default_val != &null || p->has_default {
                self._err(
                    f,
                    f"'op {sym}' takes no default arguments; an operator is called with exactly its operands",
                )

                return true
            }

            if p->is_pack {
                self._err(
                    f,
                    f"'op {sym}' takes no pack; an operator has a fixed number of operands",
                )

                return true
            }
        }

        // The receiver: a member has `self`, a free operator's first parameter
        // stands in for it.
        var nargs = OperatorFacts::arity(f)
        if !member {
            if f->params.size() == 0 {
                self._err(
                    f,
                    f"free 'op {sym}' has no operands; its first parameter is the left operand",
                )

                return true
            }

            nargs -= 1
        }

        // `op []=` is member-only as `op []` is, and a free one would be a
        // place form no receiver owns.
        if OperatorFacts::is_subscript_set(f) && !member {
            self._err(
                f,
                f"'op {sym}' cannot be a free function; it must be a member, so declare it in the type's body",
            )

            return true
        }

        // a struct's or union's destruction is its fields', in its body too
        if in_ext && k == TokenKind::KwFinally {
            var *ext? = dyn_cast_if_present<ExtensionDecl>(unwrap!(lex)->owner_decl())
            var *rd?  = self._tu.extended_record(ext)
            if isa_and_present<StructDecl>(rd) || isa_and_present<UnionDecl>(rd) {
                var word = if (isa_and_present<UnionDecl>(rd)) => ("union") else => "struct"
                self._err_id(
                    f,
                    DiagID::S110E,
                    f"a {word} cannot declare a destructor ('op finally'); a {word} runs no code of its own when it is copied, moved or destroyed",
                )

                return true
            }
        }

        if in_ext && (subs || k == TokenKind::OpArrow || k == TokenKind::KwFinally) {
            self._err(
                f,
                f"'op {sym}' cannot be declared in an extension; it must be a member, so declare it in the type's body",
            )

            return true
        }

        if k == TokenKind::KwFinally {
            self._check_finally_visibility(f)
        }

        if (k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus)
            && !OperatorFacts::has_fixity(f) {
            self.sc->diag->report(
                DiagID::SC053W,
                f->range.start,
                f"'op {sym}' does not say which form it is; prefix is assumed -- write 'op l{sym}' (prefix) or 'op r{sym}' (postfix)",
            ).first(f->range)->emit()
        }

        // `op []=` is two forms, told apart by the return type: the place
        // form returns the place and takes the index, the setter returns
        // nothing and takes the index and the value.
        var setter = OperatorFacts::is_subscript_setter(f) && nargs == 2
        if OperatorFacts::is_subscript_set(f) && nargs >= 2 && !setter {
            if f->return_type == &null {
                self._err_id(
                    f,
                    DiagID::SC280E,
                    f"the setter form of 'op {sym}' takes one index and the value, '(self, k: K, v: V)', not {nargs} operands",
                )
            } else if nargs == 2 {
                self._err_id(
                    f,
                    DiagID::SC280E,
                    f"'op {sym}' with a value parameter is the setter form, which returns nothing; the place form takes only the index, 'fn op {sym} (self, k: K) -> *V'",
                )
            } else {
                self._err(
                    f,
                    f"'op {sym}' takes {self._arity_text(k)}, not {nargs}",
                )
            }

            return true
        }

        // `op ()` takes any number of operands; a wrong-count call is the
        // overload resolver's error.
        if !setter && !OperatorFacts::is_call(f) && !self._arity_ok(k, nargs) {
            self._err(f, f"'op {sym}' takes {self._arity_text(k)}, not {nargs}")
            return true
        }

        if OperatorFacts::is_subscript_set(f) {
            self._check_subscript_set(f, sym)
            return true
        }

        self._check_result(f, sym, k, subs, nargs)
        if subs && !f->is_poisoned() && OperatorFacts::in_split_subscript(f) {
            self._check_split_read(f)
        }

        return true
    }

    /// # the split subscript
    ///
    /// A type that declares `op []=` splits its subscript: `op []` is the
    /// read form, `op []=` the place form (it returns the place) or the
    /// setter form (it returns nothing and takes the value), and
    /// MemberTyping picks one for each use by what the use does
    /// (Compiler/Spec/ExprTyping.md). Each form's own rules are here; the
    /// pair's (one element type) are _split_pairs'. A type with no `op []=` is not split, and its `op []`
    /// keeps the one-operator rules of _check_result.

    /// `op []=`: takes `self` and returns what a write goes through, a safe
    /// `*T` or a mutable view `[T;]`. A `const self` place form (a view a
    /// const binding can still write through) is not decided yet, so it is
    /// refused rather than given a meaning here.
    ///
    /// The setter form (no return type, the index and the value) takes
    /// `self` for the same reason, and its value by value or `const`: the
    /// right side of `x[k] = v` is an argument, with no `&` to mark it.
    priv fn _check_subscript_set(self, f: *FunctionDecl, const sym: string) {
        var setter = OperatorFacts::is_subscript_setter(f) && OperatorFacts::arity(f) == 2
        var *recv? = self._self_param(f)
        if recv != &null && recv->is_const {
            var why = "it hands out the place a write goes through, and a 'const self' place form is not supported"
            if setter {
                why = "the setter stores into the container, and a 'const self' setter is not supported"
            }

            var b = self.sc->diag->report(
                DiagID::SC280E,
                recv->range.start,
                f"'op {sym}' takes 'self': {why}",
            )

            b.first(recv->range)
            if recv->name.range.is_valid()
                && recv->range.start.raw() < recv->name.range.start.raw() {
                b.remove(
                    SourceRange::from_bounds(
                        recv->range.start,
                        recv->name.range.start,
                    ),
                    "take 'self'",
                )
            }

            b.emit()
            f->poison()
            return
        }

        if setter {
            var *v? = self._value_param(f)
            if v != &null && v->mode != ParamMode::Value {
                self.sc->diag->report(
                    DiagID::SC280E,
                    v->range.start,
                    f"the setter form of 'op {sym}' takes its value by value or 'const': the right side of an assignment is passed as written",
                ).first(v->range)->emit()
                f->poison()
            }

            return
        }

        var want = f"'op {sym}' must return the place a write goes through, '*T', or a mutable view '[T;]'"
        if f->return_type == &null {
            self._err_id(f, DiagID::SC280E, want)
            return
        }

        var *rt? = unwrap!(f->return_type)->canonical
        if rt == &null { // unresolved: T diagnosed it.
            return
        }

        if self._tu.is_unsafe_ptr(rt) {
            self._err_id(
                f,
                DiagID::SC114E,
                f"'op {sym}' cannot return 'unsafe *T'; a place is '*T', and an unsafe pointer is not one",
            )

            return
        }

        var *p? = self._tu.pointee(rt)
        if p != &null {
            if self._tu.has_const(p) {
                self._err_id(
                    f,
                    DiagID::SC280E,
                    f"'op {sym}' returns '*const T', which cannot be written through; return '*T' (the read form, 'op []', returns '*const T')",
                )
            }

            return
        }

        if self._tu.is_slice(rt) {
            var *e? = self._tu.container_elem(rt)
            if e != &null && self._tu.has_const(e) {
                self._err_id(
                    f,
                    DiagID::SC280E,
                    f"'op {sym}' returns a read-only view, which cannot be written through; return '[T;]'",
                )
            }

            return
        }

        // A value, or a type parameter that is not known to be a pointer:
        // neither is a place. A value subscript is the read form's.
        self._err_id(
            f,
            DiagID::SC280E,
            want + "; a value cannot be written through (a value subscript is 'op []')",
        )
    }

    /// `op []` beside an `op []=`: the read form. A `*T` result would be a
    /// second place form, a write the selection never routes there.
    priv fn _check_split_read(self, f: *FunctionDecl) {
        if f->return_type == &null || unwrap!(f->return_type)->canonical == &null {
            return
        }

        var *rt? = unwrap!(f->return_type)->canonical
        var *p?  = self._tu.pointee(rt)
        if p == &null || self._tu.is_unsafe_ptr(rt) || self._tu.has_const(p) {
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC280E,
            f->range.start,
            "'op []' is the read form in a type that declares 'op []=', so it returns '*const T', a value or a read-only view; '*T' would let a write go through the read form",
        )

        b.first(f->range)
        var *g? = self._first_set_of(f)
        if g != &null {
            b.note(
                DiagCode(DiagID::SC280N),
                g->range.start,
                "'op []=' is declared here",
            )->child_first(g->range)
        }

        b.emit()
        f->poison()
    }

    /// The first `op []=` of `f`'s own type, or null.
    priv fn _first_set_of(self, f: *FunctionDecl) -> *FunctionDecl? {
        var *dc? = f->semantic_dc
        if dc == &null || !dc->is_type_scope() {
            dc = f->lexical_dc
        }

        if dc == &null {
            return &null
        }

        var *cell? = dc->lookup_symbol(DeclName::subscript_set_name())
        if cell == &null || cell->size() == 0 {
            return &null
        }

        return dyn_cast_if_present<FunctionDecl>(cell->get(0))
    }

    priv fn _self_param(self, f: *FunctionDecl) -> *ParamDecl? {
        for var i: usize = 0; i < f->params.size(); ++i {
            if !is_null_addr(f->params[i]) && f->params[i]->is_self {
                return f->params[i]
            }
        }

        return &null
    }

    /// The last operand of a setter: its value.
    priv fn _value_param(self, f: *FunctionDecl) -> *ParamDecl? {
        var out: *ParamDecl? = null
        for var i: usize = 0; i < f->params.size(); ++i {
            if !is_null_addr(f->params[i]) && !f->params[i]->is_self {
                out = f->params[i]
            }
        }

        return out
    }

    /// The first operand's type of a subscript form (its index), unqualified.
    priv fn _index_of(self, f: *FunctionDecl) -> *Type? {
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            if p->type_ == &null {
                return &null
            }

            return canon_unqual(unwrap!(p->type_)->canonical)
        }

        return &null
    }

    /// The element a subscript form hands out, const dropped: the pointee
    /// of `*T` / `*const T`, a view's element, or the value itself. A
    /// setter's element is the value it takes.
    priv fn _element_of(self, f: *FunctionDecl) -> *Type? {
        if OperatorFacts::is_subscript_setter(f) {
            var *v? = self._value_param(f)
            if v == &null || v->type_ == &null || unwrap!(v->type_)->canonical == &null {
                return &null
            }

            return canon_unqual(unwrap!(v->type_)->canonical)
        }

        if f->return_type == &null || unwrap!(f->return_type)->canonical == &null {
            return &null
        }

        var *rt? = unwrap!(f->return_type)->canonical
        var *p?  = self._tu.pointee(rt)
        if p != &null {
            return canon_unqual(p)
        }

        if self._tu.is_slice(rt) {
            return canon_unqual(self._tu.container_elem(rt))
        }

        return canon_unqual(rt)
    }

    /// The pair's rules: for one index type, `op []` and `op []=` name one
    /// element (MemberTyping may move a use from the read form to the place
    /// form once its consumer is known, which must change nothing but
    /// const), and a split type inherits no place-returning `op []`, which
    /// would be a place form beside its own.
    priv fn _split_pairs(self, dc: *DeclContext, at: *Decl) {
        if !OperatorFacts::declares_subscript_set(dc) {
            return
        }

        var *gets? = dc->lookup_symbol(
            DeclName::op_name(TokenKind::OpLSquare, TokenKind::OpRSquare),
        )

        var *sets? = dc->lookup_symbol(DeclName::subscript_set_name())
        if gets != &null && sets != &null {
            for var i: usize = 0; i < gets->size(); ++i {
                var *g? = dyn_cast_if_present<FunctionDecl>(gets->get(i))
                if g == &null || g->is_poisoned() || g->is_out_of_line() {
                    continue
                }

                for var j: usize = 0; j < sets->size(); ++j {
                    var *s? = dyn_cast_if_present<FunctionDecl>(sets->get(j))
                    if s == &null || s->is_poisoned() || s->is_out_of_line() {
                        continue
                    }

                    self._agree(g, s)
                }
            }
        }

        // The place form and the setter are two ways to write one element.
        for var i: usize = 0; sets != &null && i < sets->size(); ++i {
            var *p? = dyn_cast_if_present<FunctionDecl>(sets->get(i))
            if p == &null
                || p->is_poisoned()
                || p->is_out_of_line()
                || OperatorFacts::is_subscript_setter(p) {
                continue
            }

            for var j: usize = 0; j < sets->size(); ++j {
                var *s? = dyn_cast_if_present<FunctionDecl>(sets->get(j))
                if s == &null
                    || s->is_poisoned()
                    || s->is_out_of_line()
                    || !OperatorFacts::is_subscript_setter(s) {
                    continue
                }

                self._agree(p, s)
            }
        }

        var bases = decl_bases(at)
        for var i: usize = 0; i < bases.size(); ++i {
            var *e = bases.get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            var *rec? = dyn_cast_if_present<RecordType>(
                canon_unqual(e->base->canonical),
            )

            if rec == &null {
                continue
            }

            var *bdc? = NameLookup::context_of(decl_pattern(rec->decl))
            if bdc == &null || OperatorFacts::declares_subscript_set(bdc) {
                continue
            }

            var *bg? = bdc->lookup_symbol(
                DeclName::op_name(TokenKind::OpLSquare, TokenKind::OpRSquare),
            )

            if bg == &null {
                continue
            }

            for var k: usize = 0; k < bg->size(); ++k {
                var *g? = dyn_cast_if_present<FunctionDecl>(bg->get(k))
                if g == &null || !OperatorFacts::is_place(g) {
                    continue
                }

                var *pp? = self._tu.pointee(unwrap!(g->return_type)->canonical)
                if pp == &null || self._tu.has_const(pp) {
                    continue
                }

                var bn = self._tu.decl_name(rec->decl)
                var b = self.sc->diag->report(
                    DiagID::SC280E,
                    at->range.start,
                    f"a type that declares 'op []=' cannot inherit a place-returning 'op []' ('*T') from '{bn}': that one would be a second place form",
                )

                b.first(at->range)
                b.note(
                    DiagCode(DiagID::SC280N),
                    g->range.start,
                    f"'{bn}::op []' is declared here",
                )->child_first(g->range)
                b.emit()
                return
            }
        }
    }

    /// `g` (`op []`) and `s` (`op []=`) taking one index type name one
    /// element, const aside.
    priv fn _agree(self, g: *FunctionDecl, s: *FunctionDecl) {
        var *gi? = self._index_of(g)
        var *si? = self._index_of(s)
        if gi == &null || si == &null || gi != si {
            return
        }

        var *ge? = self._element_of(g)
        var *se? = self._element_of(s)
        if ge == &null || se == &null || ge == se || ge->is_dependent() || se->is_dependent() {
            return
        }

        var pair = "'op []' and 'op []='"
        var tail = "the two forms of one subscript hand out one element type"
        var from = "the read form is declared here"
        if OperatorFacts::is_subscript_setter(s) {
            tail = "the setter stores the element the other forms hand out"
            if OperatorFacts::is_subscript(g) {
                pair = "'op []' and the setter form of 'op []='"
            } else {
                pair = "the place form and the setter form of 'op []='"
                from = "the place form is declared here"
            }
        }

        var b = self.sc->diag->report(
            DiagID::SC280E,
            s->range.start,
            f"{pair} taking '{self._tu.str(gi)}' disagree on the element: '{self._tu.str(ge)}' and '{self._tu.str(se)}'; {tail}",
        )

        b.first(s->range)
        b.note(DiagCode(DiagID::SC280N), g->range.start, from)->child_first(
            g->range,
        )

        b.emit()
        s->poison()
    }

    /// A public `begin` / `end` of a record whose `op in` gives C++ its
    /// `begin()` / `end()` (OperatorFacts::cxx_range_renamed): C++ code
    /// that called it by its name reaches it as `_begin` / `_end`. A
    /// private one is renamed as quietly as C++ cannot call it.
    priv fn _cxx_range_renamed(self, f: *FunctionDecl) {
        var vis = f->visibility
        if vis == VisibilityKind::None {
            vis = default_visibility_of(f)
        }

        if vis != VisibilityKind::Public {
            return
        }

        var nm  = decl_name(f)
        var cxx = LowerTargets::cxx_renamed(nm)
        var at  = decl_name_tok(f).range
        if !at.is_valid() {
            at = f->range
        }

        var b = self.sc->diag->report(
            DiagID::SC001W,
            at.start,
            f"'{nm}' is exported to C++ as '{cxx}': this type's 'op in' gives C++ code its 'begin()' and 'end()'",
        )

        b.first(at)
        if f->visibility_range().is_valid() {
            b.fix(f->visibility_range(), "priv", f"make '{nm}' private")
        } else {
            b.insert(f->range.start, "priv ", f"make '{nm}' private")
        }

        b.note(DiagCode(DiagID::SC001N), at.start, f"or rename '{nm}'")->child_fix(
            at,
            cxx,
            f"rename '{nm}' to '{cxx}'",
        )

        b.emit()
    }

    /// A type's `op in (self)` and `op in (const self)` yield one form: a
    /// value (`T`), a pointer (`*T`), an unsafe pointer (`unsafe *T`), or a
    /// tuple whose elements agree in those forms one by one.
    /// The form decides which binders a loop may write (StmtTyping::
    /// _iter_yield_rule), so a pair that differed would change what
    /// `for *x in s` means with the constness of `s`.
    priv fn _iteration_forms(self, dc: *DeclContext) {
        var *cell? = dc->lookup_symbol(
            DeclName::op_name(TokenKind::KwIn, TokenKind::TkUnknown),
        )

        if cell == &null {
            return
        }

        var first: *FunctionDecl? = null
        var form0                 = IterYield::Free
        for var i: usize = 0; i < cell->size(); ++i {
            var *f? = dyn_cast_if_present<FunctionDecl>(cell->get(i))
            if f == &null
                || f->is_poisoned()
                || f->is_out_of_line()
                || !OperatorFacts::is_iteration(f) {
                continue
            }

            var form = self._tu.fn_iter_yield(f)
            if form == IterYield::Free {
                continue
            }

            if first == &null {
                first = f
                form0 = form
                continue
            }

            if form == form0 && (form != IterYield::Tuple || self._same_tuple_forms(f, first)) {
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC299E,
                f->range.start,
                f"'op in' yields {self._yield_form_text(f, form)} here and {self._yield_form_text(first, form0)} in its other form; 'op in (self)' and 'op in (const self)' yield one form",
            )

            b.first(f->range)
            b.note(
                DiagCode(DiagID::SC299N),
                first->range.start,
                "the other form is declared here",
            )->child_first(first->range)
            b.emit()
        }
    }

    /// Two tuple yields of one form: the same arity, and each element a
    /// value, a pointer or an unsafe pointer in both.
    priv fn _same_tuple_forms(self, a: *FunctionDecl, b: *FunctionDecl) -> bool {
        var fa = self._tu.fn_iter_yield_elems(a)
        var fb = self._tu.fn_iter_yield_elems(b)
        if fa.size() != fb.size() {
            return false
        }

        for var i: usize = 0; i < fa.size(); ++i {
            if fa[i] != fb[i] {
                return false
            }
        }

        return true
    }

    priv fn _yield_form_text(self, f: *FunctionDecl, form: IterYield) -> string {
        if form == IterYield::Tuple {
            var forms = self._tu.fn_iter_yield_elems(f)
            var out   = "a tuple ('("
            for var i: usize = 0; i < forms.size(); ++i {
                if i > 0 {
                    out = out + ", "
                }

                if forms[i] == IterYield::Pointer {
                    out = out + "*T"
                } else if forms[i] == IterYield::UnsafePointer {
                    out = out + "unsafe *T"
                } else {
                    out = out + "T"
                }
            }

            return out + ")')"
        }

        if form == IterYield::Pointer {
            return "a pointer ('*T')"
        }

        if form == IterYield::UnsafePointer {
            return "an unsafe pointer ('unsafe *T')"
        }

        return "a value ('T')"
    }

    /// `k` is OperatorFacts::single_kind: TkUnknown for `[]` (`()` has no
    /// arity rule, see the caller).
    priv fn _arity_ok(self, k: TokenKind, n: usize) -> bool {
        if k == TokenKind::OpPlus || k == TokenKind::OpMinus || k == TokenKind::KwIn {
            return n <= 1
        }

        if OperatorFacts::is_unary_only(k) {
            return n == 0
        }

        return n == 1
    }

    priv fn _arity_text(self, k: TokenKind) -> string {
        if k == TokenKind::OpPlus || k == TokenKind::OpMinus {
            return "zero or one operand"
        }

        if k == TokenKind::KwIn {
            return "one operand (containment) or none (iteration)"
        }

        if self._arity_ok(k, 0) {
            return "no operand besides the receiver"
        }

        return "exactly one operand besides the receiver"
    }

    /// Result-type rules. A dependent or unresolved return type is left to
    /// the instantiation.
    priv fn _check_result(self,
                          f:         *FunctionDecl,
                          const sym: string,
                          k:         TokenKind,
                          subs:      bool,
                          nargs:     usize) {
        var rt: *Type? = null
        if f->return_type != &null {
            rt = unwrap!(f->return_type)->canonical
        }

        // A dependent result is the instance's to check, except an unsafe
        // pointer: `-> unsafe *T` is one whatever T is, so a generic class's
        // `op []` / `op ->` returning it is the same error as a plain one's
        // (Compiler/Memory/ArenaList.k's `op []` is the case this catches).
        var unsafe_dep = rt != &null
            && rt->is_dependent()
            && (subs || k == TokenKind::OpArrow)
            && self._tu.is_unsafe_ptr(rt)
        if f->return_type != &null && (rt == &null || rt->is_dependent()) && !unsafe_dep {
            return
        }

        // `fn op panic (const self) -> string` (Compiler/Spec/Panic.md#error-types): the display
        // path reads the message from a const caught error and through a C++
        // `const&`, so the receiver is const; and the message is a string.
        if k == TokenKind::KwPanic {
            self._check_op_panic(f, rt)
            return
        }

        if k == TokenKind::OpArrow {
            var *p? = if (rt != &null) => (self._tu.pointee(rt)) else => &null
            if p == &null || self._tu.is_unsafe_ptr(rt) {
                self._err_id(
                    f,
                    DiagID::SC113E,
                    "'op ->' must return a pointer: '*T' or '*const T'",
                )
            }

            return
        }

        // The return decides place vs value (OperatorFacts::is_place); only
        // the two results that are neither are errors here.
        if subs {
            if rt == &null {
                self._err(
                    f,
                    f"'op {sym}' must return a value or a place ('*T' / '*const T')",
                )
            } else if self._tu.is_unsafe_ptr(rt) {
                self._err_id(
                    f,
                    DiagID::SC114E,
                    f"'op {sym}' cannot return 'unsafe *T'; a place is '*T' or '*const T', and an unsafe pointer is neither a place nor a value",
                )
            }

            return
        }

        if OperatorFacts::is_compound(OperatorFacts::op_kind(f)) {
            if f->return_type != &null {
                self._err(
                    f,
                    f"'op {sym}' returns nothing; a compound assignment is a statement, and '+' is derived from it when the type declares no 'op +' of its own",
                )
            }

            return
        }

        // A comparison (`<=>` too) may return any type: a bool is required
        // where one is read (a condition, `&&`, `!`), and the derived
        // comparisons need a bool / Ordering result (derives_comparisons).
        // Containment answers `if x in c`, so it stays bool.
        if k == TokenKind::KwIn && nargs == 1 {
            if rt == &null || canon_unqual(rt) != self.sc->builtin(BuiltinKind::Bool) {
                self._err(f, f"'op {sym}' must return 'bool'")
            }
        }
    }

    /// `op panic`'s two rules, each with the edit that makes it hold. A free
    /// operator's first parameter is its receiver and is not a `self`, so
    /// only a member's (or an extension member's) `self` is judged.
    priv fn _check_op_panic(self, f: *FunctionDecl, rt: *Type?) {
        var recv: *ParamDecl? = null
        for var i: usize = 0; i < f->params.size(); ++i {
            if !is_null_addr(f->params[i]) && f->params[i]->is_self {
                recv = f->params[i]
                break
            }
        }

        if recv != &null && !recv->is_const {
            var b = self.sc->diag->report(
                DiagID::SC201E,
                recv->range.start,
                "'op panic' takes 'const self': the message is read from a const caught error",
            )

            b.first(recv->range, "not const")
            b.note(
                DiagCode(DiagID::SC201N),
                f->range.start,
                "the operator is declared here",
            )->child_first(f->range)
            b.insert(
                recv->range.start,
                "const ",
                "make the receiver 'const self'",
            )

            b.emit()
        }

        if rt != &null && self._tu.is_string(rt) {
            return
        }

        var at = if (f->return_type != &null
                     && unwrap!(f->return_type)->range.is_valid()) => (unwrap!(f->return_type)->range)
                 else => f->range
        var rb = self.sc->diag->report(
            DiagID::SC201E,
            at.start,
            "'op panic' must return 'string', the error's message",
        )

        rb.first(at)
        rb.note(
            DiagCode(DiagID::SC201N),
            f->range.start,
            "the operator is declared here",
        )->child_first(f->range)

        if f->return_type != &null && unwrap!(f->return_type)->range.is_valid() {
            rb.fix(unwrap!(f->return_type)->range, "string", "return 'string'")
        } else if f->params_end.is_valid() {
            rb.insert(f->params_end.end, " -> string", "return 'string'")
        }

        rb.emit()
    }

    /// # one definition per pair

    fn visit_class_decl(self, n: *ClassDecl) -> bool {
        self._table(n, n)
        return true
    }

    fn visit_struct_decl(self, n: *StructDecl) -> bool {
        self._table(n, n)
        return true
    }

    fn visit_union_decl(self, n: *UnionDecl) -> bool {
        self._table(n, n)
        return true
    }

    priv fn _table(self, dc: *DeclContext, at: *Decl) {
        self._pairs(dc, at)
        self._cmp_shadows(dc, dc)
        self._iteration_forms(dc)
        if !isa<ExtensionDecl>(at) {
            self._split_pairs(dc, at)
        }
    }

    /// An extension's table against itself and against the target's own body.
    fn visit_extension_decl(self, n: *ExtensionDecl) -> bool {
        var dc: *DeclContext = n
        self._table(dc, n)
        if n->target != &null
            && unwrap!(n->target)->canonical != &null
            && isa_and_present<RecordType>(canon_unqual(unwrap!(n->target)->canonical)) {
            var *td?  = cast<RecordType>(unwrap!(canon_unqual(unwrap!(n->target)->canonical)))->decl
            var *tdc? = NameLookup::context_of(decl_pattern(td))
            if tdc != &null {
                self._pairs_across(dc, tdc, n)
                // Either side may hold the `<=>`; each warning lands on the
                // comparison, wherever it is declared.
                self._cmp_shadows(dc, tdc)
                self._cmp_shadows(tdc, dc)
            }
        }

        return true
    }

    priv fn _pairs(self, dc: *DeclContext, at: *Decl) {
        self._pairs_across(dc, dc, at)
    }

    /// For every compound operator declared in `a`, its base operator must
    /// not be declared in `b`.
    priv fn _pairs_across(self, a: *DeclContext?, b: *DeclContext?, at: *Decl) {
        if a == &null || b == &null || a->dc_symbols == &null || b->dc_symbols == &null {
            return
        }

        var rows: [SymbolTable::Entry]
        unwrap!(a->dc_symbols)->collect_entries(&rows)
        for var i: usize = 0; i < rows.size(); ++i {
            var *cell = rows[i].cell
            if is_null_addr(cell) || cell->size() == 0 {
                continue
            }

            var *f? = dyn_cast_if_present<FunctionDecl>(cell->get(0))
            if f == &null || !f->is_operator {
                continue
            }

            var k = OperatorFacts::op_kind(f)
            if !OperatorFacts::is_compound(k) {
                continue
            }

            var *base? = b->lookup_symbol(
                DeclName::op_name(
                    OperatorFacts::compound_base(k),
                    TokenKind::TkUnknown,
                ),
            )

            if base == &null || base->size() == 0 {
                continue
            }

            var *g?  = base->get(0)
            var sym  = OperatorFacts::symbol(f)
            var bsym = OperatorFacts::symbol(cast<FunctionDecl>(unwrap!(g)))
            self.sc->diag->report(
                DiagID::SC054E,
                f->range.start,
                f"'op {sym}' and 'op {bsym}' are both declared; a type declares one of the pair and the other is derived from it",
            ).first(f->range)->note(
                unwrap!(g)->range.start,
                f"'op {bsym}' is declared here",
            )->child_first(g->range)->emit()
            f->poison()
        }
    }

    /// # comparisons beside `op <=>`

    /// The comparisons OperatorTyping derives from `op <=>`.
    priv fn _derived_from_cmp(self, k: TokenKind) -> bool {
        return k == TokenKind::OpLess
            || k == TokenKind::OpLessEqual
            || k == TokenKind::OpGreater
            || k == TokenKind::OpGreaterEqual
            || k == TokenKind::OpEqualEqual
            || k == TokenKind::OpExclaimEqual
            || k == TokenKind::KwNotEq
    }

    /// A comparison declared in `a` beside an `op <=>` in `b`. Legal:
    /// an `op ==` cheaper than a three-way compare is a real reason to write
    /// one, but the declared operator wins every use (OperatorTyping looks
    /// it up first), so the one derived from `<=>` is never reached, and a C++
    /// host gets the declared one too (InterfaceEmitter skips it). If the two
    /// disagree, `a < b` and `a <=> b` silently answer differently: warn, do
    /// not poison.
    priv fn _cmp_shadows(self, a: *DeclContext?, b: *DeclContext?) {
        if a == &null || b == &null || a->dc_symbols == &null {
            return
        }

        var *cmp? = b->lookup_symbol(
            DeclName::op_name(
                TokenKind::OpLessEqualGreater,
                TokenKind::TkUnknown,
            ),
        )

        if cmp == &null || cmp->size() == 0 {
            return
        }

        var *g? = cmp->get(0)
        if g == &null || decl_is_imported(g) {
            return
        }

        // An `op <=>` known not to return Ordering derives nothing to
        // shadow. An expression body's result is not typed yet: warned.
        var *gf?        = dyn_cast_if_present<FunctionDecl>(g)
        var gr:  *Type? = null
        if gf != &null && gf->return_type != &null {
            gr = unwrap!(gf->return_type)->canonical
        }

        if gr != &null
            && !gr->is_dependent()
            && !derives_comparisons(
                self.sc->well_known,
                TokenKind::OpLessEqualGreater,
                gr,
            ) {
            return
        }

        var rows: [SymbolTable::Entry]
        unwrap!(a->dc_symbols)->collect_entries(&rows)
        for var i: usize = 0; i < rows.size(); ++i {
            var *cell = rows[i].cell
            if is_null_addr(cell) || cell->size() == 0 {
                continue
            }

            var *f? = dyn_cast_if_present<FunctionDecl>(cell->get(0))
            if f == &null || !f->is_operator || f->is_poisoned() {
                continue
            }

            if !self._derived_from_cmp(OperatorFacts::op_kind(f)) {
                continue
            }

            // Not in the builtin library: its files are type-checked in every
            // compile, so a warning there is every user's noise, and the one
            // pair it has is on purpose (string's `op ==` is the same test its
            // `op <=>` derives, declared so it can meet Hash's requirement).
            if !is_null_addr(self.sc->g) && self.sc->g->is_builtin_fid(self._tu.fid_of(f)) {
                continue
            }

            var sym = OperatorFacts::symbol(f)
            self.sc->diag->report(
                DiagID::SC202W,
                f->range.start,
                f"'op {sym}' shadows the '{sym}' derived from 'op <=>'; every '{sym}' calls this declaration instead",
            ).first(f->range)->note(
                g->range.start,
                "'op <=>' is declared here; it already derives '<', '<=', '>', '>=', '==' and '!='",
            )->child_first(g->range)->emit()
        }
    }

    /// The destructor is always public: any code that holds a value
    /// destroys it, and C++ includers see it `public:` too. `pub` says that
    /// and stays legal; `priv` / `prot` would claim a restriction nothing
    /// enforces. Cleared once reported so no later reader sees the keyword.
    priv fn _check_finally_visibility(self, f: *FunctionDecl) {
        if f->visibility == VisibilityKind::None || f->visibility == VisibilityKind::Public {
            return
        }

        var vr = f->visibility_range()
        var kw = visibility_word(f->visibility)
        var b = self.sc->diag->report(
            DiagID::S099E,
            if (vr.is_valid()) => (vr.start) else => f->range.start,
            f"a destructor cannot be '{kw}'; 'op finally' is always public",
        )

        if vr.is_valid() {
            b.first(vr)
            b.remove(vr, f"remove '{kw}'")
        } else {
            b.first(f->range)
        }

        b.emit()
        f->set_visibility(VisibilityKind::None, SourceRange::invalid())
    }

    priv fn _err(self, f: *FunctionDecl, const msg: string) {
        self._err_id(f, DiagID::SC055E, msg)
    }

    priv fn _err_id(self, f: *FunctionDecl, id: DiagID, const msg: string) {
        self.sc->diag->report(id, f->range.start, msg.copy()).first(f->range)->emit()
        f->poison()
    }
}
