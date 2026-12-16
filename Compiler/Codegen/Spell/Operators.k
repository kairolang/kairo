/// --- The Kairo Project -------------------- Codegen/Spell/Operators.k --- ///
///
///   Speller, part: operators. The C++ name of an operator member, the
///   forwarders of a split subscript, place operators and the return type they
///   spell (`T&` for a `*T`), and the record an operator belongs to.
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

import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    LangMembers,
    LowerTargets,
}
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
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
import AST::Node::Declarations
import AST::Node::Types::PointerType
import AST::OperatorFacts::OperatorFacts
import Codegen::Spell::Constraints
import Codegen::Spell::Facts
import Codegen::Spell::Scopes
import Codegen::Spell::Spell::Speller
import Codegen::Spell::Types
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::TokenKind

extend Speller {
    /// `operator+`, `operator[]`, `operator<=>`; `op as` -> `operator T`;
    /// `op finally` -> `~Owner`; operators C++ cannot spell -> LowerTargets.
    /// l/r on ++/-- is fixity, not part of the name (see op_is_postfix).
    /// An unsafe operator is a named member (DeclFacts::
    /// decl_unsafe_named_apart): `operator+` takes no prefix, so its name
    /// starts from the extension mnemonic, and an unsafe subscript's from
    /// the form's own member name, split or not.
    fn operator_name(self, f: *Declarations::FunctionDecl) -> string {
        var nm = self._operator_name(f)
        if !DeclFacts::decl_unsafe_named_apart(f) {
            return nm
        }

        if OperatorFacts::is_subscript(f) {
            nm = self._subscript_form(f)
        } else if nm.starts_with("operator") {
            nm = LowerTargets::ext_op(self._ext_op_key(f))
            if nm.size() == 0 { // member-only `()`: no row
                nm = LowerTargets::ext_op_prefix() + f"k{OperatorFacts::single_kind(f) as u32}"
            }
        }

        return LowerTargets::unsafe_overload(nm)
    }

    /// The named member of subscript form `f`: the read form (`op []`),
    /// the place form or the setter (`op []=`).
    priv fn _subscript_form(self, f: *Declarations::FunctionDecl) -> string {
        if OperatorFacts::is_subscript_setter(f) {
            return LowerTargets::subscript_put()
        }

        return if (OperatorFacts::is_subscript_set(f)) => (LowerTargets::subscript_set())
               else => LowerTargets::subscript_get()
    }

    priv fn _operator_name(self, f: *Declarations::FunctionDecl) -> string {
        var sym = self._op_symbol(f)
        var k   = OperatorFacts::single_kind(f)
        if k == TokenKind::KwFinally {
            return "~" + self.leaf(self.operator_owner(f))
        }

        if k == TokenKind::KwAs {
            if f->return_type == &null {
                self._ice(f->range, "CXXSpell: `op as` with no target type")
            }

            // An extension's conversion is a static member of its scope, and
            // a static member cannot be an `operator T`. Two conversions of
            // one scope take the same receiver and differ only in the
            // result, so the result is in the name, as a witness member's is.
            if DeclFacts::decl_extension_of(f) != &null {
                var rt = self._type(f->return_type)
                return LowerTargets::witness_conversion(
                    Speller::cxx_segment(rt),
                )
            }

            return "operator " + self._type(f->return_type)
        }

        // A split subscript (its type declares `op []=`): each form is
        // a named member, called by that name, so the form Sema chose is the
        // one that runs (clang would pick `operator[]` by the object's
        // constness, the non-const one (the place form) for every read
        // of a mutable object). C++ users reach them through `operator[]`
        // forwarders (InterfaceEmitter::_subscript_forwarders). The setter
        // form takes the value too, so it is a named member only.
        if OperatorFacts::in_split_subscript(f) {
            return self._subscript_form(f)
        }

        var named = Speller::named_operator(f)
        if named.size() > 0 {
            return named
        }

        // An extension operator is a STATIC MEMBER of its scope, and a static
        // member cannot be an `operator+`: it gets a mnemonic, and
        // InterfaceEmitter writes the `operator+` forwarder beside the scope.
        // The member-only set never gets here from an extension;
        // OperatorSignatureCheck rejects it.
        if DeclFacts::decl_extension_of(f) != &null {
            var m = LowerTargets::ext_op(self._ext_op_key(f))
            if m.size() == 0 {
                self._ice(
                    f->range,
                    f"CXXSpell: extension 'op {sym}' has no C++ non-member form; OperatorSignatureCheck should reject it",
                )
            }

            return m
        }

        return "operator" + sym
    }

    /// A witness member's name for requirement `f`: its leaf, or for an
    /// operator the name an extension member of the same operator has --
    /// a witness member is static, so it cannot be an `operator==` either
    /// (Compiler/Spec/Witnesses.md#the-c-shape).
    fn witness_member_name(self, f: *Declarations::FunctionDecl) -> string {
        if !f->is_operator {
            return self.leaf(f)
        }

        var sym   = self._op_symbol(f)
        var k     = OperatorFacts::single_kind(f)
        var named = Speller::named_operator(f)
        if named.size() > 0 {
            return named
        }

        if OperatorFacts::is_subscript(f) {
            return LowerTargets::witness_subscript()
        }

        if OperatorFacts::is_subscript_setter(f) {
            return LowerTargets::witness_subscript_put()
        }

        if OperatorFacts::is_subscript_set(f) {
            return LowerTargets::witness_subscript_set()
        }

        if k == TokenKind::KwAs {
            var rt = "void"
            if f->return_type != &null && unwrap!(f->return_type)->canonical != &null {
                rt = self._type(unwrap!(f->return_type)->canonical)
            }

            return LowerTargets::witness_conversion(Speller::cxx_segment(rt))
        }

        var m = LowerTargets::ext_op(self._ext_op_key(f))
        if m.size() == 0 {
            self._ice(
                f->range,
                f"CXXSpell: requirement 'op {sym}' has no static-member name; OperatorSignatureCheck should reject it",
            )
        }

        return m
    }

    /// ext_op's key for `f`: its C++ symbol, with `l`/`r` on `++`/`--`.
    priv fn _ext_op_key(self, f: *Declarations::FunctionDecl) -> string {
        var sym = self._op_symbol(f)
        var k   = OperatorFacts::single_kind(f)
        if k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus {
            return (if (Speller::op_is_postfix(f)) => ("r") else => "l") + sym
        }

        return sym
    }

    /// The namespace-scope `operator<sym>` an extension operator is forwarded
    /// from, or "" when it has none: the operators named by LowerTargets
    /// (`in`, `^^`, ...) are not C++ operators, and are only static members;
    /// an unsafe one is never reached by operator syntax.
    fn ext_forwarder_name(self, f: *Declarations::FunctionDecl) -> string {
        var sym = self._op_symbol(f)
        if Speller::named_operator(f).size() > 0 || DeclFacts::decl_unsafe_named_apart(f) {
            return ""
        }

        // A conversion function is a member in C++ ([class.conv.fct]): an
        // extension's `op as` has no namespace-scope form to forward from.
        if OperatorFacts::single_kind(f) == TokenKind::KwAs {
            return ""
        }

        return "operator" + sym
    }

    /// The operator's symbol as C++ spells it: word operators mapped, and
    /// `l`/`r` dropped from `++`/`--` (fixity is op_is_postfix's).
    priv fn _op_symbol(self, f: *Declarations::FunctionDecl) -> string {
        var *ctx = unwrap!(Speller::tu_of(f))->ctx
        var marked = f->op_token.size() == 2
            && f->op_token[0].kind == TokenKind::LitIdentifier
            && (f->op_token[1].kind == TokenKind::OpPlusPlus
                || f->op_token[1].kind == TokenKind::OpMinusMinus)
        if marked {
            return if (f->op_token[1].kind == TokenKind::OpPlusPlus) => ("++") else => "--"
        }

        var sym = ""
        for var i: usize = 0; i < f->op_token.size(); ++i {
            sym += self._op_sym(f->op_token[i], ctx)
        }

        return sym
    }

    /// The LowerTargets name of an operator C++ has no `operator` for, or "".
    static fn named_operator(f: *Declarations::FunctionDecl) -> string {
        var k = OperatorFacts::single_kind(f)
        if k == TokenKind::KwIn {
            return if (f->params.size() > 1) => (LowerTargets::op_contains())
                   else => LowerTargets::op_iter()
        }

        if k == TokenKind::OpCaretCaret {
            return LowerTargets::op_pow()
        }

        if k == TokenKind::KwAwait {
            return LowerTargets::op_await()
        }

        if k == TokenKind::KwSpawn {
            return LowerTargets::op_spawn()
        }

        if k == TokenKind::KwThread {
            return LowerTargets::op_thread()
        }

        if k == TokenKind::KwPanic {
            return LowerTargets::op_panic()
        }

        return ""
    }

    /// `f`, a form of a split subscript (OperatorFacts::in_split_subscript),
    /// gets a C++ `operator[]` forwarder to its named member, so C++
    /// code subscripts the type as it always did: the place form's on a
    /// mutable object, a read form's (`const` when it takes `const self`)
    /// on a const one. InterfaceEmitter declares it, EmitIR defines it
    /// beside the form's own definition. None for a member template or an
    /// unnamed operand (nothing to forward without spelling arguments), and
    /// none for a read form C++ would see as the same overload as a place
    /// form of its type (one constness, one operand type): the place form
    /// takes `operator[]`, since C++ writes through it, and the read form is
    /// reached by its name. None for an unsafe form, and an unsafe place
    /// form takes no `operator[]` from a read form: C++ code subscripts
    /// through the safe forms only.
    fn subscript_forwarded(self, f: *Declarations::FunctionDecl?) -> bool {
        if f == &null || f->is_poisoned() || !OperatorFacts::in_split_subscript(f) {
            return false
        }

        if DeclFacts::decl_unsafe_named_apart(f) {
            return false
        }

        if self.template_head(f).size() > 0 {
            return false
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if !is_null_addr(p) && !p->is_self && (p->unname || p->is_pack) {
                return false
            }
        }

        // `operator[]` takes one operand: the setter is reached by name.
        if OperatorFacts::is_subscript_setter(f) {
            return false
        }

        if OperatorFacts::is_subscript_set(f) {
            return true
        }

        var *dc? = f->semantic_dc
        if dc == &null || !dc->is_type_scope() {
            dc = f->lexical_dc
        }

        var *sets? = if (dc != &null) => (dc->lookup_symbol(
                         DeclName::subscript_set_name(),
                     ))
                     else => &null
        if sets == &null {
            return true
        }

        var *mine? = Speller::_operand_of(f)
        for var i: usize = 0; i < sets->size(); ++i {
            var *g? = dyn_cast_if_present<Declarations::FunctionDecl>(
                sets->get(i),
            )

            if g == &null
                || g->is_poisoned()
                || g->is_const() != f->is_const()
                || OperatorFacts::is_subscript_setter(g)
                || DeclFacts::decl_unsafe_named_apart(g) {
                continue
            }

            var *theirs? = Speller::_operand_of(g)
            if mine != &null && mine == theirs {
                return false
            }
        }

        return true
    }

    /// Iteration form `f` gets C++'s `begin()` (OperatorFacts::
    /// gives_cxx_range): InterfaceEmitter declares it with `end()` and an
    /// iterator alias, EmitIR defines it beside `f`'s own definition. None
    /// where the record declares a field or nested type named `begin` or
    /// `end`: a method of that name is renamed out of the way
    /// (OperatorFacts::cxx_range_renamed), a field is not.
    fn range_begin_of(self, f: *Declarations::FunctionDecl?) -> bool {
        if f == &null || !OperatorFacts::gives_cxx_range(f) {
            return false
        }

        var *dc? = OperatorFacts::record_scope(f)
        return !Speller::declares_named(dc, LangMembers::cxx_begin(), false)
            && !Speller::declares_named(dc, LangMembers::cxx_end(), false)
    }

    /// The iterator `begin()` over iteration form `f` returns:
    /// `::__kairo_gen_iter<G, D>`, `G` the generator `f` returns and `D`
    /// whether it yields the element's address (generator_yields_address).
    /// The declaration (in `scope`) and the definition spell it alike.
    fn range_iter_type(self,
                       f:          *Declarations::FunctionDecl,
                       by_address: bool,
                       scope:      *Decl? = null) -> string {
        var d = if (by_address) => ("true") else => "false"
        return "::" + LowerTargets::gen_iter() + "<" + self.declared_return(
            f,
            scope,
        ) + ", " + d + ">"
    }

    /// `f` gets a C++ `data()` forwarder: a `c_ptr(const self)` (a `const`
    /// one) or `c_ptr_mutable(self)` returning a pointer, in the body of a
    /// record that also declares a `size(const self)` method and nothing
    /// named `data`. The unsafe twin of either never gets one.
    /// InterfaceEmitter declares it, EmitIR defines it beside `f`.
    fn data_forwarded(self, f: *Declarations::FunctionDecl?) -> bool {
        if f == &null
            || f->is_poisoned()
            || f->is_operator
            || !f->is_method()
            || DeclFacts::decl_unsafe_named_apart(f)
            || self.template_head(f).size() > 0
            || f->return_type == &null
            || !isa_and_present<PointerType>(canon_unqual(unwrap!(f->return_type)->canonical)) {
            return false
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            if !is_null_addr(f->params[i]) && !f->params[i]->is_self {
                return false
            }
        }

        var *dc? = OperatorFacts::record_scope(f)
        if dc == &null || DeclFacts::decl_name(f) != LangMembers::c_ptr(!f->is_const()) {
            return false
        }

        return Speller::declares_named(dc, LangMembers::size(), true)
            && !Speller::declares_named(dc, LangMembers::cxx_data(), true)
    }

    /// Record body `dc` declares a member named `name`; a function counts
    /// only with `fns`. A body's dc_decls holds its nested types; its
    /// fields and methods are the record's own lists.
    static fn declares_named(dc: *DeclContext?, const name: string, fns: bool) -> bool {
        if dc == &null {
            return false
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if is_null_addr(d) || (!fns && isa<Declarations::FunctionDecl>(d)) {
                continue
            }

            if DeclFacts::decl_name(d) == name {
                return true
            }
        }

        var fields = DeclFacts::decl_fields(dc->owner_decl())
        for var i: usize = 0; i < fields.size(); ++i {
            if !is_null_addr(fields[i]) && DeclFacts::decl_name(fields[i]) == name {
                return true
            }
        }

        var methods = DeclFacts::decl_methods(dc->owner_decl())
        for var i: usize = 0; fns && i < methods.size(); ++i {
            if !is_null_addr(methods[i]) && DeclFacts::decl_name(methods[i]) == name {
                return true
            }
        }

        return false
    }

    /// The first operand's type after the receiver, unqualified.
    priv static fn _operand_of(f: *Declarations::FunctionDecl) -> *Type? {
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

    /// `op r++` / `op r--`: the postfix form, which C++ declares with an
    /// `int` dummy parameter. By kind, as AST/OperatorFacts.k decides it.
    static fn op_is_postfix(f: *Declarations::FunctionDecl) -> bool {
        if !f->is_operator || f->op_token.size() != 2 {
            return false
        }

        if f->op_token[0].kind != TokenKind::LitIdentifier {
            return false
        }

        var k = f->op_token[1].kind
        if k != TokenKind::OpPlusPlus && k != TokenKind::OpMinusMinus {
            return false
        }

        var *ctx = unwrap!(Speller::tu_of(f))->ctx
        var s    = ctx->get_spelling(f->op_token[0])
        return s.size() > 0 && s.data()[0] == ('r' as u8)
    }

    /// `[]` or `[]=` returning a safe `*T` / `*const T`: a place
    /// (OperatorFacts::is_place). Any other return is a value operator and
    /// is spelled as declared.
    static fn is_place_operator(f: *Declarations::FunctionDecl?) -> bool {
        return OperatorFacts::is_place(unwrap!(f))
    }

    /// The C++ return type of `f`: a place operator's `*T` / `*const T`
    /// becomes `T&` / `const T&`, so C++ code can write `v[i] = x` on a Kairo
    /// type and an imported `T&` and a Kairo place are one ABI. Everything
    /// else, a value `op []` included, is the declared type. The pointee of `*const T` is the `const T`
    /// canonical, so _type already spells the const and `&` goes on the end.
    fn return_spelling(self,
                       f:     *Declarations::FunctionDecl,
                       subst: *InstanceEntry?,
                       scope: *Decl? = null) -> string {
        // A panicking function returns its Panic result (Compiler/Spec/Panic.md#paniclowering);
        // return_type stays the value type an importer's typing reads.
        if f->panic_result != &null {
            return self._type(f->panic_result, subst, scope)
        }

        if f->return_type == &null || unwrap!(f->return_type)->canonical == &null {
            return self._type(f->return_type, subst, scope)
        }

        // A generator that may panic returns the handle that carries its set
        // (Compiler/Spec/Panic.md#generators).
        if f->panic_gen != &null {
            return self._type(f->panic_gen, subst, scope)
        }

        // An eval generator runs at compile time, where nothing suspends: it
        // returns the buffer its `yield`s push into (Compiler/Spec/Eval.md#eval-for).
        if f->is_eval() && f->is_generator {
            var *gr? = dyn_cast_if_present<RecordType>(
                canon_unqual(unwrap!(f->return_type)->canonical),
            )

            if gr != &null && gr->args.size() > 0 {
                return "::" + LowerTargets::eval_buf() + "<" + self._type(
                    gr->args[0],
                    subst,
                    scope,
                ) + ">"
            }
        }

        if !Speller::is_place_operator(f) && !f->cxx_ref_return {
            return self._type(f->return_type, subst, scope)
        }

        var *c? = canon_unqual(unwrap!(f->return_type)->canonical)
        if c == &null || !isa<PointerType>(c) {
            self._ice(
                f->range,
                "CXXSpell: is_place_operator accepted a non-pointer result",
            )
        }

        return self._type(cast<PointerType>(unwrap!(c))->pointee, subst, scope) + "&"
    }

    /// The return type a declaration or a definition of `f` is written
    /// with: its Panic result when PanicLowering gave it one
    /// (Compiler/Spec/Panic.md#paniclowering), `void` when it never returns
    /// or declares no type, else return_spelling's.
    fn declared_return(self, f: *Declarations::FunctionDecl, scope: *Decl? = null) -> string {
        if f->panic_result != &null {
            return self._type(f->panic_result)
        }

        if f->is_noreturn || f->return_type == &null {
            return "void"
        }

        var ca = self.ffi_array_ptr(f, f->return_type)
        if ca.size() > 0 {
            return ca
        }

        return self.return_spelling(f, &null, scope)
    }

    /// The type an operator belongs to: its class, or its extension's target.
    fn operator_owner(self, f: *Declarations::FunctionDecl) -> *Decl? {
        var *lex? = f->lexical_dc
        if lex != &null && lex->dc_kind == DeclContextKind::Extension {
            var *x  = cast<Declarations::ExtensionDecl>(unwrap!(lex->dc_owner))
            var *c? = unwrap!(x->target)->canonical
            if c == &null || c->kind != TypeKind::RecordType {
                self._ice(
                    f->range,
                    "CXXSpell: extension operator on a non-record target",
                )
            }

            return Speller::rep(cast<RecordType>(unwrap!(c))->decl)
        }

        var *dc? = f->semantic_dc
        if dc == &null || !dc->is_type_scope() {
            self._ice(f->range, "CXXSpell: operator with no owning type")
        }

        return Speller::rep(unwrap!(dc)->dc_owner)
    }

    /// `t` as C++ spells it: a keyword form's symbol, any other token's own text.
    priv fn _op_sym(self, t: Token, ctx: *ASTContext) -> string {
        var s = OperatorFacts::cxx_symbol(t.kind)
        if s.size() > 0 {
            return s
        }

        return ctx->get_spelling(t)
    }
}
