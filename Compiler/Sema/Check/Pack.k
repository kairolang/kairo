/// --- The Kairo Project ---------------------------- Sema/Check/Pack.k --- ///
///
/// Where a type pack, a pack parameter and a pack-expanded variant
/// may appear (Compiler/Spec/Panic.md#the-result-type, functions-parameters.mdx, enums-adt.mdx
/// "Variadic enums").
///
///   \detail
///     A type pack `...T` stands for several types, so it has no meaning on
///     its own: it is written expanded (`Box<T...>`), as the type of a pack
///     parameter (`...xs: T`), or in the payload of a pack-expanded variant
///     (`Err { e: E }...`), which is one variant per element. A pack
///     parameter `xs` likewise is several values: it is forwarded (`xs...`,
///     as a call argument) or iterated (`for x in xs`). Everything else is
///     an error here, before typing, so no later pass meets a pack in a
///     position it cannot render:
///
///       a field, variable, return or plain parameter typed by a bare pack;
///         in the body of `for x in xs` the pack `T` of `...xs: T` is the
///         type of the one argument the body runs for, so a variable there
///         may have it
///       a pack named, unexpanded, inside a type argument list (`Box<T>`)
///       a pattern over a pack (`Box<T>...`, `...xs: Box<T>`): only a bare
///         pack expands, so this one is "not yet supported"
///       a pack parameter read as a value (`var y = xs`)
///       an expansion `e...` outside a call's argument list, or of anything
///         but a pack parameter's name
///
///     And on an enum, the pack-expanded variant's own rules:
///
///       `V...` with no payload               it has nothing to expand
///       a payload that names no type pack    nothing to expand either
///       two pack-expanded variants           one pack, one expansion
///       an expanded variant that is not last the variants after it would
///                                            move with the pack's size
///       a pack in a variant with no `...`    which element would it be?
///
///     An offending enum is poisoned, so no layout or pattern is built over
///     it; any other offender is poisoned where it stands.
///
///   Errors: SC203E (a type pack where one type is needed), SC204E (a mode on a pack), SC205E (pack-expanded
///   variant rules), SC206E (a pack expansion in the wrong place), SC207E (a pack of different types),
///   SC116E (a pattern over a pack; T asks this one while it resolves an expansion or a pack parameter's type).
///   Warning: SC514W (a loop over a type pack not marked `eval`; the libraries are not reported).
///
///   Phase: CHECK, before ExprTyper: it reads only resolved names and
///   types (N and T), and typing a pack where it means nothing would only
///   produce a second, worse error.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::DeclFacts::{
    decl_generic_params,
    param_is_type_pack,
}
import AST::ExprFacts::{
    strip_parens,
    typeof_side,
}
import AST::LangItems::LangAttrs
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    EnumDecl,
    EnumVariantDecl,
    FieldDecl,
    FunctionDecl,
    GenericParamDecl,
    ParamDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    PackExpansionExpr,
    TypeOfExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Statements::RangedForStmt
import AST::Node::Types::{
    GenericParamType,
    PackExpansionType,
    VariadicPackType,
}
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::{
    RecursiveASTVisitor,
    named_call_arg_value,
}
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr

/// The first type node under a written type that names a type pack without
/// expanding it; an expansion's pattern is not looked into.
pub class BarePackFinder derives RecursiveASTVisitor<BarePackFinder> {
    pub var found: *Type? = null
    /// The packs whose `for x in xs` bodies are open around the type: each
    /// is one argument's type there.
    pub var open: [*Type]

    fn BarePackFinder(self) { }

    /// `n` is a type pack's name, not expanded.
    priv static fn _is_pack(n: *Type) -> bool {
        if is_null_addr(n) || isa<PackExpansionType>(n) || isa<VariadicPackType>(n) {
            return false
        }

        var *c? = canon_unqual(n->canonical)
        return c != &null && isa<GenericParamType>(c) && cast<GenericParamType>(c)->is_pack
    }

    fn visit_type(self, n: *Type) -> bool {
        if is_null_addr(n) || self.found != &null {
            return false
        }

        if isa<PackExpansionType>(n) || isa<VariadicPackType>(n) {
            return false
        }

        if !BarePackFinder::_is_pack(n) {
            return true
        }

        var *c = unwrap!(canon_unqual(n->canonical))
        for var i: usize = 0; i < self.open.size(); ++i {
            if self.open[i] == c {
                return true
            }
        }

        self.found = n
        self.stop  = true
        return false
    }
}

/// The pass. Diagnoses and poisons; rewrites nothing.
pub class PackChecking derives RecursiveASTVisitor<PackChecking> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    /// The expansion a call's argument list admits right now: the next
    /// PackExpansionExpr reached is that one, or it is misplaced.
    priv var _arg_ok: *Expr? = null
    /// Inside an enum variant's payload: its fields are judged by the enum
    /// rules, not as fields.
    priv var _in_variant: bool = false
    /// BarePackFinder::open for a variable's type.
    priv var _open: [*Type]

    fn PackChecking(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self.run(tu)
    }

    /// # types in declarations

    priv fn _bare(self, t: *Type?, one: bool = false) -> *Type? {
        if t == &null {
            return &null
        }

        var f = BarePackFinder()
        for var i: usize = 0; one && i < self._open.size(); ++i {
            f.open.push(self._open[i])
        }

        f.dispatch_type(t)
        return f.found
    }

    priv fn _pack_name(self, t: *Type) -> string {
        var *g  = cast<GenericParamType>(unwrap!(canon_unqual(t->canonical)))
        var gps = decl_generic_params(g->owner)
        if (g->param_index as usize) < gps.size() {
            return self._tu.decl_name(gps[g->param_index as usize])
        }

        return "?"
    }

    /// A bare pack in a declaration's written type `t`; `what` names the
    /// position ("a field", "a return type", ...). `one`: the position may
    /// name the type of the argument an open pack loop is on.
    priv fn _check_type(self,
                        t:          *Type?,
                        const what: string,
                        owner:      *Decl?,
                        one:        bool = false) -> bool {
        var *b? = self._bare(t, one)
        if b == &null {
            return true
        }

        var nm = self._pack_name(b)
        var d = self.sc->diag->report(
            DiagID::SC203E,
            b->range.start,
            f"'{nm}' is a type pack and stands for several types; {what} cannot have it as its type",
        )

        d.first(
            b->range,
            "a pack is written expanded, as an argument: X<" + nm + "...>",
        )

        d.emit()
        if owner != &null {
            owner->poison()
        }

        return false
    }

    /// A bare pack in a written pattern argument of specialization `owner`
    /// (`X<A, Rest>` where `Rest...` is meant): reported and `owner`
    /// poisoned, false then. T asks before it registers the pattern,
    /// where a bare pack and its expansion have one canonical.
    pub fn pattern_arg(self, t: *Type?, owner: *Decl?) -> bool {
        return self._check_type(t, "a specialization's pattern argument", owner)
    }

    /// Whether `pattern`, repeated once per element of a pack, is one the
    /// compiler expands: a bare pack (`T...`, `const T...`) or a type that
    /// names no pack. A pattern over a pack (`Box<T>...`, `[T]...`, `*T...`,
    /// a pack parameter typed `Box<T>`) is SC116E at `at`, false then:
    /// substitution splices a bare pack's elements and nothing maps a
    /// pattern over them, so an unrefused one reached CallLowering's abort or
    /// the backend without a canonical. The caller poisons what it resolves.
    pub fn expansion_ok(self, pattern: *Type?, at: SourceRange) -> bool {
        var *b? = self._bare(pattern)
        if b == &null || b == pattern {
            return true
        }

        var nm = self._pack_name(b)
        var d = self.sc->diag->report(
            DiagID::SC116E,
            at.start,
            "a pack expansion over a pattern is not yet supported",
        )

        d.first(at)
        d.note(
            DiagCode(DiagID::SC116N),
            b->range.start,
            f"the pattern repeats type pack '{nm}'; only a bare pack expands, as '{nm}...'",
        )->child_first(b->range)
        d.emit()
        return false
    }

    fn traverse_field_decl(self, n: *FieldDecl) -> *FieldDecl {
        if !is_null_addr(n) && !self._in_variant && n->type_ != &null {
            self._check_type(n->type_, "a field", n)
        }

        return RecursiveASTVisitor<PackChecking>::traverse_field_decl(self, n)
    }

    fn traverse_variable_decl(self, n: *VariableDecl) -> *VariableDecl {
        if !is_null_addr(n) && n->type_ != &null && unwrap!(n->type_)->range.is_valid() {
            self._check_type(n->type_, "a variable", n, true)
        }

        return RecursiveASTVisitor<PackChecking>::traverse_variable_decl(
            self,
            n,
        )
    }

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        if !is_null_addr(n) && !n->is_implicit {
            if n->return_type != &null {
                self._check_type(n->return_type, "a return value", n)
            }

            for var i: usize = 0; i < n->params.size(); ++i {
                var *p = n->params[i]
                if is_null_addr(p) || p->is_self || p->type_ == &null {
                    continue
                }

                if p->is_pack && p->mode != ParamMode::Value {
                    self._pack_mode(p)
                }

                // `...xs: T` is the one parameter a bare pack types;
                // `...xs: Box<T>` is a pattern over the pack, which T refuses
                // where it resolves the parameter (_pack_param_patterns).
                if p->is_pack {
                    continue
                }

                self._check_type(
                    p->type_,
                    "a parameter that is not a pack parameter",
                    p,
                )
            }
        }

        // A function declared in a loop's body is one function, not one per
        // argument.
        var held: [*Type]
        for var i: usize = 0; i < self._open.size(); ++i {
            held.push(self._open[i])
        }

        self._open.clear()
        var *out = RecursiveASTVisitor<PackChecking>::traverse_function_decl(
            self,
            n,
        )

        self._open = held
        return out
    }

    /// `@inout ...xs: T` / `@move ...xs: T`: a passing mode on a pack has no
    /// per-element meaning yet, and every layer below took the pack by value
    /// regardless: overload ranking forces ParamMode::Value on a pack tail,
    /// the marker is committed only for a non-pack parameter, MoveCheck
    /// passes pack arguments by value, so `bump(&a, &b)` deduced T = *i32
    /// and bumped the pointers. An error until the language gives the mode a
    /// meaning. No fix-it: dropping the mode is a different program
    /// (copies), not the one the author meant.
    priv fn _pack_mode(self, p: *ParamDecl) {
        var mw = if (p->mode == ParamMode::Inout) => (LangAttrs::at(
                     LangAttrs::param_inout(),
                 ))
                 else => LangAttrs::at(LangAttrs::param_move())
        var at = p->mode_range
        if !at.is_valid() {
            at = p->range
        }

        var pn = self._tu.decl_name(p)
        var d = self.sc->diag->report(
            DiagID::SC204E,
            at.start,
            f"'{mw}' on pack parameter '{pn}' is not supported yet: a passing mode on a pack has no meaning for its elements",
        )

        d.first(at, "a pack's elements are passed by value")
        d.emit()
        p->poison()
    }

    /// # variadic enums

    fn traverse_enum_decl(self, n: *EnumDecl) -> *EnumDecl {
        if !is_null_addr(n) && !n->is_poisoned() {
            self._enum_rules(n)
        }

        return RecursiveASTVisitor<PackChecking>::traverse_enum_decl(self, n)
    }

    fn traverse_enum_variant_decl(self, n: *EnumVariantDecl) -> *EnumVariantDecl {
        var saved = self._in_variant
        self._in_variant = true
        var *out = RecursiveASTVisitor<PackChecking>::traverse_enum_variant_decl(
            self,
            n,
        )

        self._in_variant = saved
        return out
    }

    priv fn _enum_rules(self, en: *EnumDecl) {
        var first: *EnumVariantDecl? = null
        var bad                      = false
        var en_nm                    = self._tu.decl_name(en)
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if is_null_addr(v) {
                continue
            }

            var vn = self._tu.decl_name(v)
            if !v->is_pack_expansion {
                // A pack in an ordinary variant: one variant, many types.
                for var j: usize = 0; j < v->payload.size(); ++j {
                    var *f = v->payload[j]
                    var *b? = if (!is_null_addr(f)) => (self._bare(f->type_)) else => &null
                    if b == &null {
                        continue
                    }

                    var nm = self._pack_name(b)
                    var d = self.sc->diag->report(
                        DiagID::SC205E,
                        b->range.start,
                        f"variant '{vn}' names the type pack '{nm}', but is one variant; add ... after it to make one variant per element of '{nm}'",
                    )

                    d.first(b->range, "a pack stands for several types")
                    var fixmsg = "expand " + vn + " over " + nm
                    d.insert(v->range.end, "...", fixmsg)
                    d.emit()
                    bad = true
                    break
                }

                continue
            }

            if v->payload.size() == 0 {
                var d = self.sc->diag->report(
                    DiagID::SC205E,
                    v->pack_range.start,
                    f"variant '{vn}' is followed by ... but has no payload, so there is nothing to expand",
                )

                d.first(
                    v->pack_range,
                    "one variant per element of a pack its payload names",
                )

                d.remove(v->pack_range, "remove the ellipsis")
                d.emit()
                bad = true
                continue
            }

            var names_pack = false
            for var j: usize = 0; j < v->payload.size(); ++j {
                var *f = v->payload[j]
                if !is_null_addr(f)
                    && f->type_ != &null
                    && unwrap!(f->type_)->canonical != &null
                    && unwrap!(unwrap!(f->type_)->canonical)->contains_unexpanded_pack() {
                    names_pack = true
                }
            }

            if !names_pack {
                var d = self.sc->diag->report(
                    DiagID::SC205E,
                    v->pack_range.start,
                    f"variant '{vn}' is followed by ..., but its payload names no type pack of '{en_nm}'",
                )

                d.first(
                    v->pack_range,
                    "this expands the variant once per element of a pack",
                )

                d.remove(v->pack_range, "remove the ellipsis")
                d.emit()
                bad = true
                continue
            }

            // The pack as a field's whole type (`e: E`): at element k the
            // field is the element. A type built from it (`*E`, `Box<E>`)
            // would need its own substitution per element in the payload's
            // C++ template and in every read; not built yet.
            var shaped = false
            for var j: usize = 0; j < v->payload.size(); ++j {
                var *f = v->payload[j]
                if is_null_addr(f) || f->type_ == &null || unwrap!(f->type_)->canonical == &null {
                    continue
                }

                if !unwrap!(unwrap!(f->type_)->canonical)->contains_unexpanded_pack() {
                    continue
                }

                var *g? = dyn_cast_if_present<GenericParamType>(
                    canon_unqual(unwrap!(f->type_)->canonical),
                )

                if g != &null && g->is_pack {
                    continue
                }

                var fnm = self._tu.decl_name(f)
                var d = self.sc->diag->report(
                    DiagID::SC116E,
                    unwrap!(f->type_)->range.start,
                    f"field '{fnm}' of pack-expanded variant '{vn}' builds a type from the pack; only the pack itself as the field's type is supported yet",
                )

                d.first(
                    unwrap!(f->type_)->range,
                    "write the pack as the whole type, as in 'e: E'",
                )

                d.emit()
                shaped = true
            }

            if shaped {
                bad = true
                continue
            }

            if first != &null {
                var fn_ = self._tu.decl_name(first)
                var d = self.sc->diag->report(
                    DiagID::SC205E,
                    v->pack_range.start,
                    f"'{en_nm}' already has a pack-expanded variant, '{fn_}'; an enum expands its pack once",
                )

                d.first(v->pack_range)
                d.note(first->pack_range.start, "the first one")->child_first(
                    first->pack_range,
                )

                d.emit()
                bad = true
                continue
            }

            first = v
            if i + 1 != en->variants.size() {
                var nx = self._tu.decl_name(en->variants[i + 1])

                var d = self.sc->diag->report(
                    DiagID::SC205E,
                    v->range.start,
                    f"pack-expanded variant '{vn}' must be the last variant of '{en_nm}'",
                )

                d.first(
                    v->range,
                    "one variant per element: its size is the pack's",
                )

                d.note(
                    en->variants[i + 1]->range.start,
                    f"'{nx}' follows it, and its tag would move with the pack",
                )->child_first(en->variants[i + 1]->range)
                d.emit()
                bad = true
            }
        }

        if bad {
            en->poison()
        }
    }

    /// # pack parameters in expressions

    fn traverse_call_expr(self, n: *CallExpr) -> *CallExpr {
        if is_null_addr(n) {
            return n
        }

        if !is_null_addr(n->callee) {
            self.dyn()->dispatch_expr(n->callee)
        }

        for var i: usize = 0; i < n->args.size(); ++i {
            var *a      = *n->args.get(i)
            var *value? = named_call_arg_value(a)
            if value != &null {
                a = value
            }

            var *saved? = self._arg_ok
            if isa<PackExpansionExpr>(a) {
                self._arg_ok = a
            }

            self.dyn()->dispatch_expr(a)
            self._arg_ok = saved
        }

        return n
    }

    fn traverse_pack_expansion_expr(self, n: *PackExpansionExpr) -> *PackExpansionExpr {
        if is_null_addr(n) {
            return n
        }

        var *here  = n
        var ok_pos = self._arg_ok == here
        self._arg_ok = &null
        var *opnd = n->operand
        var *pk? = if (!is_null_addr(opnd)) => (self._tu.type_pack_ref(opnd)) else => &null
        if !ok_pos {
            var d = self.sc->diag->report(
                DiagID::SC206E,
                n->range.start,
                "a pack expansion is written only as a call argument, where it passes each element as its own argument",
            )

            d.first(n->range)
            d.emit()
            n->poison()
            return n
        }

        if pk == &null {
            var d = self.sc->diag->report(
                DiagID::SC206E,
                n->range.start,
                "only a pack parameter can be expanded",
            )

            d.first(
                if (!is_null_addr(opnd)) => (opnd->range) else => n->range,
                "this is not a pack parameter",
            )

            d.emit()
            n->poison()
            if !is_null_addr(opnd) {
                self.dyn()->dispatch_expr(opnd)
            }

            return n
        }

        return n // the operand is the pack's own name: nothing more to check.
    }

    /// `for x in xs` over a type pack has one copy of its body per argument,
    /// made at compile time, which its header has to say.
    priv fn _warn_plain_for(self, n: *RangedForStmt, pk: *ParamDecl) {
        var nm = self._tu.param_name(pk)
        var d = self.sc->diag->report(
            DiagID::SC514W,
            n->range.start,
            f"the arguments of '{nm}' have different types, so this loop is unrolled at compile time; write 'eval for'",
        )

        d.first(SourceRange::from_bounds(n->range.start, 3 as u32))
        d.note(
            DiagCode(DiagID::SC514N),
            pk->range.start,
            "declared as a pack here",
        )->child_first(pk->range)
        d.insert(n->range.start, "eval ", "mark the loop 'eval'")
        d.emit()
    }

    fn traverse_ranged_for_stmt(self, n: *RangedForStmt) -> *RangedForStmt {
        if is_null_addr(n) {
            return n
        }

        // `for x in xs`: the pack is iterated, once per element.
        var *pk? = self._tu.type_pack_ref(n->iterable)
        if pk != &null {
            if !n->is_eval && !self.sc->in_library() {
                self._warn_plain_for(n, unwrap!(pk))
            }

            if !is_null_addr(n->body) {
                self._open.push(unwrap!(canon_unqual(unwrap!(pk->type_)->canonical)))
                self.dyn()->traverse_block(n->body)
                self._open.pop()
            }

            return n
        }

        return RecursiveASTVisitor<PackChecking>::traverse_ranged_for_stmt(
            self,
            n,
        )
    }

    /// `T == i32` outside a loop over `T`'s arguments: a pack is no one type
    /// to compare.
    fn visit_binary_operator_expr(self, n: *BinaryOperatorExpr) -> bool {
        if !self._tu.compares_types(n) {
            return true
        }

        return self._compared_side(n, n->lhs) && self._compared_side(n, n->rhs)
    }

    /// False, `n` reported and poisoned, when its side `side` names a pack
    /// that no open loop is on.
    priv fn _compared_side(self, n: *BinaryOperatorExpr, side: *Expr?) -> bool {
        var *e?  = typeof_side(side)
        var *to? = dyn_cast_if_present<TypeOfExpr>(e)
        if to != &null {
            e = strip_parens(to->operand)
        }

        var *id? = dyn_cast_if_present<NamedIdentExpr>(e)
        if id == &null {
            return true
        }

        var *gp? = dyn_cast_if_present<GenericParamDecl>(id->resolved_decl)
        if gp == &null || !gp->is_pack || gp->is_const_param || gp->owner == &null {
            return true
        }

        var *t? = self.sc->types->generic_param(
            NameLookup::representative(gp->owner),
            gp->index,
            true,
        )

        for var i: usize = 0; i < self._open.size(); ++i {
            if self._open[i] == t {
                return true
            }
        }

        var nm = self._tu.decl_name(gp)
        var d = self.sc->diag->report(
            DiagID::SC203E,
            id->range.start,
            f"'{nm}' is a type pack and stands for several types; it cannot be compared with one type",
        )

        d.first(
            id->range,
            "compare it in a loop over the pack, where it is one argument's type",
        )

        d.emit()
        n->poison()
        return false
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        var *p? = dyn_cast_if_present<ParamDecl>(n->resolved_decl)
        if !param_is_type_pack(p) {
            return true
        }

        var nm = self._tu.param_name(unwrap!(p))
        var d = self.sc->diag->report(
            DiagID::SC207E,
            n->range.start,
            f"'{nm}' is a pack of values with different types; pass it on expanded as an argument, or iterate it with a for loop",
        )

        d.first(n->range)
        d.note(unwrap!(p)->range.start, "declared as a pack here")->child_first(
            p->range,
        )

        d.emit()
        n->poison()
        return true
    }
}
