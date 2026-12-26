/// --- The Kairo Project ------------------- Sema/Resolve/GenericArgs.k --- ///
///
/// Applying a written generic-argument list to a primary's
/// parameters: arity (defaults and a trailing pack counted), then
/// positional + named arguments into parameter order, defaults
/// filled, pack tail gathered.
///
///   \detail
///     The single implementation of applying an argument list. TypeResolve
///     (a type position, `var v: std::vector<i32>`), ExprTyper
///     (`std::vector<i32>()` in expression position) and ChainBinding
///     (`Foo<A>::x`) all route through it, so a defaulted template parameter
///     and a pack tail are handled identically in each.
///
///     Defaults are READ here, never resolved. A Kairo primary's default is
///     resolved in the PRIMARY's scope with its own params in frame, which
///     only TypeResolve can set up, so it demands them before calling
///     (TypeResolve::_demand). ExprTyper and ChainBinding run after T
///     has resolved every one, and a foreign primary's defaults were settled
///     by its own TU. A default still without a canonical is dependent: its
///     slot is the parameter itself, and `inst_dependent` says so.
///
///     Nothing here poisons a node. A failure returns false with the
///     diagnostic already emitted (when `report` is set); the caller poisons
///     whatever node it owns: a ChainType for T, an Expr for X.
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

import AST::ASTSupport::FrozenList
import AST::Context::DeclContext::DeclContextKind
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts::{
    decl_generic_params,
    decl_is_generic,
    decl_is_imported,
    decl_pattern,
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
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    FunctionDecl,
    GenericParamDecl,
    InterfaceDecl,
    StructDecl,
    UnionDecl,
}
import AST::Node::Types::{
    ChainType,
    FixedArrayType,
    GenericParamType,
    TupleType,
    TypeExpr,
    VectorType,
}
import Diagnostic::Code::DiagCode
import Diagnostic::NoteText::{
    declared_here,
    named_declared_here,
}
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::ValueSlot::ValueSlot
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr

pub class GenericArgs {
    pub var sc: *SemaContext = unset_ptr<SemaContext>()

    /// Emit diagnostics. Off for a caller that only probes: ChainBinding
    /// binds `Foo<A>::x` ahead of X, which types the same expression
    /// afterwards and owns any error in it.
    pub var report: bool = true

    /// Set by collect() when a slot stands in with the parameter itself: a
    /// dependent default, or (stand-in mode) a dependent argument with no
    /// canonical. The instance is then instantiation-dependent.
    pub var inst_dependent: bool = false

    fn GenericArgs(self) { }

    fn GenericArgs(self, sc: *SemaContext) {
        self.sc = sc
    }

    /// `given` arguments against `gps`. A parameter with a default is not
    /// required, and a pack takes any surplus. `nm` names `d` in the
    /// message; `site` is the argument list's range. `written`: a list was
    /// written, `<>` included, so a type with no parameters refuses it too.
    fn check_arity(self,
                   d:        *Decl,
                   const nm: string,
                   gps:      FrozenList<*GenericParamDecl>,
                   given:    usize,
                   written:  bool,
                   site:     SourceRange) -> bool {
        var total    = gps.size()
        var has_pack = false
        var required = GenericArgs::required_args(gps, &has_pack)
        if !written && given == 0 && total == 0 {
            return true
        }

        if (written || given > 0) && total == 0 {
            if self.report {
                self.sc->diag->report(
                    DiagID::R032E,
                    site.start,
                    f"'{nm}' is not generic and takes no generic arguments",
                ).first(site)->note(
                    DiagCode(DiagID::R032N),
                    d->range.start,
                    declared_here(),
                )->child_first(d->range)->emit()
            }

            return false
        }

        if given < required {
            if self.report {
                self.sc->diag->report(
                    DiagID::R032E,
                    site.start,
                    f"'{nm}' requires at least {required} generic argument(s), but {given} were given",
                ).first(site)->note(
                    DiagCode(DiagID::R032N),
                    d->range.start,
                    declared_here(),
                )->child_first(d->range)->emit()
            }

            return false
        }

        if !has_pack && given > total {
            if self.report {
                self.sc->diag->report(
                    DiagID::R032E,
                    site.start,
                    f"'{nm}' takes at most {total} generic argument(s), but {given} were given",
                ).first(site)->note(
                    DiagCode(DiagID::R032N),
                    d->range.start,
                    declared_here(),
                )->child_first(d->range)->emit()
            }

            return false
        }

        return true
    }

    /// Whether canonical argument `cty` is a value: a value node, or a value
    /// parameter standing in.
    pub static fn is_value(cty: *Type) -> bool {
        var *c? = canon_unqual(cty)
        if isa_and_present<TypeExpr>(c) {
            return cast<TypeExpr>(unwrap!(c))->is_value
        }

        if !isa_and_present<GenericParamType>(c) {
            return false
        }

        var *g = cast<GenericParamType>(unwrap!(c))
        var ps = decl_generic_params(g->owner)
        var ix = (g->param_index as usize)
        return g->owner != &null
            && ix < ps.size()
            && !is_null_addr(ps[ix])
            && ps[ix]->is_const_param
    }

    /// Reports `d`, named `nm` at `at`, a value where a type goes.
    pub fn not_a_type(self, const nm: string, at: SourceRange, d: *Decl) {
        var param = isa<GenericParamDecl>(d)
        var b = self.sc->diag->report(
            DiagID::R023E,
            at.start,
            if (param) => (f"'{nm}' is a value parameter and cannot be used as a type")
            else => f"'{nm}' does not name a type",
        )

        b.first(at)
        b.note(
            DiagCode(DiagID::R023N),
            d->range.start,
            if (!param) => (f"'{nm}' is declared here, but as a value, not a type")
            else => "declared as a generic value parameter here",
        )->child_first(d->range)

        b.emit()
    }

    /// Reports the first value named in `t`, a tuple or an array written
    /// where a type goes (`[M]`). False when `t` is no such type.
    pub fn value_in_type(self, t: *Type?) -> bool {
        var *tt? = dyn_cast_if_present<TupleType>(t)
        if tt != &null {
            for var i: usize = 0; i < tt->elements.size(); ++i {
                if self._value_name(tt->elements[i]) {
                    return true
                }
            }

            return false
        }

        var *v? = dyn_cast_if_present<VectorType>(t)
        var *a? = dyn_cast_if_present<FixedArrayType>(t)
        return v != &null && self._value_name(v->element)
            || a != &null && self._value_name(a->element)
    }

    priv fn _value_name(self, t: *Type?) -> bool {
        var *ct? = dyn_cast_if_present<ChainType>(t)
        if ct == &null {
            return self.value_in_type(t)
        }

        if ct->canonical == &null || ct->segments.size() == 0 || !GenericArgs::is_value(unwrap!(ct->canonical)) {
            return false
        }

        var *seg = ct->segments.get(ct->segments.size() - 1)
        if seg->resolved_decl == &null {
            return false
        }

        self.not_a_type(
            self.sc->ctx->get_spelling(seg->name->name),
            seg->range,
            unwrap!(seg->resolved_decl),
        )

        return true
    }

    /// Whether `cty` is the kind of argument `gp` takes: a value for an `eval`
    /// parameter, a type for a type parameter. Reported at `written` when not.
    /// A use's argument and a specialization's pattern argument both go
    /// through here.
    pub fn kind_fits(self,
                     primary: *Decl?,
                     gp:      *GenericParamDecl?,
                     cty:     *Type,
                     written: *Type) -> bool {
        if gp == &null || GenericArgs::is_value(cty) == gp->is_const_param {
            return true
        }

        if self.report && (gp->is_const_param || !self.value_in_type(written)) {
            var at = written->range
            var nm = self.sc->ctx->get_spelling(gp->name)
            var msg = if (gp->is_const_param) => (f"'{nm}' is a generic value parameter; it takes a compile-time value, not a type")
                      else => f"'{nm}' is a type parameter; it takes a type, not a value"
            var b = self.sc->diag->report(DiagID::R060E, at.start, msg.copy())
            b.first(at)
            b.note(
                DiagCode(DiagID::R060N),
                gp->range.start,
                named_declared_here(nm),
            )->child_first(gp->range)

            b.emit()
        }

        return false
    }

    /// Argument `cty` as parameter `gp` of `primary` holds it: a value at
    /// the parameter's declared type (ValueSlot::fit), which is read through
    /// the arguments in `placed`, the ones before it (`<T, eval V: T>`). A
    /// type argument is `cty`. A C++ template's value argument is the
    /// integer clang keys its instance on. Null, reported at `at`, for a
    /// value the parameter cannot hold.
    pub fn slot_value(self,
                      primary: *Decl?,
                      gp:      *GenericParamDecl?,
                      cty:     *Type,
                      placed:  *[*Type],
                      at:      SourceRange) -> *Type? {
        if gp == &null || !gp->is_const_param {
            return cty
        }

        if decl_is_imported(primary) {
            var *e? = dyn_cast_if_present<TypeExpr>(canon_unqual(cty))
            var *s? = if (e != &null) => (e->scalar()) else => &null
            if s == &null {
                return cty
            }

            return s
        }

        var *vt? = gp->value_type
        var *want? = if (vt != &null) => (canon_unqual(vt->canonical)) else => &null
        var read = want != &null && want->is_dependent()
        if read {
            var sub   = Substitution(self.sc)
            var *rep? = NameLookup::representative(primary)
            for var j: usize = 0; j < placed->size(); ++j {
                sub.bind(rep, j as u32, (*placed)[j])
            }

            want = sub.substitute(want)
        }

        var slot = ValueSlot(self.sc)
        var *v?  = slot.fit(cty, want, read)
        if v == &null && self.report {
            var tu = TypeUtil(self.sc)
            var nm = self.sc->ctx->get_spelling(gp->name)
            var b = self.sc->diag->report(
                slot.diag(),
                at.start,
                GenericArgs::misfit(nm, tu.str(want), slot.why),
            )

            b.first(at)
            b.note(
                DiagCode(DiagID::R060N),
                gp->range.start,
                named_declared_here(nm),
            )->child_first(gp->range)

            slot.explain(&b)
            b.emit()
        }

        return v
    }

    /// The message for an argument that is no value of parameter `nm`'s type.
    pub static fn misfit(const nm: string, const want: string, const why: string) -> string {
        return f"'{nm}' is a value parameter of type '{want}', and this argument is {why}"
    }

    /// Index of the first pack parameter in `gps`, usize::MAX when none.
    static fn first_pack(gps: FrozenList<*GenericParamDecl>) -> usize {
        for var i: usize = 0; i < gps.size(); ++i {
            if !is_null_addr(gps[i]) && gps[i]->is_pack {
                return i
            }
        }

        return usize::MAX
    }

    /// The parameter slot the positional argument at `pos` fills: `pos`,
    /// or the first pack for every positional argument from the pack's
    /// index on. usize::MAX past the end of a list with no pack. A use's
    /// argument list and a specialization's pattern both map through here.
    static fn positional_slot(gps: FrozenList<*GenericParamDecl>, pos: usize) -> usize {
        var pack_index = GenericArgs::first_pack(gps)
        if pack_index != usize::MAX && pos >= pack_index {
            return pack_index
        }

        if pos >= gps.size() {
            return usize::MAX
        }

        return pos
    }

    /// How many of `gps` a list has to give: those with no default and no
    /// pack. `has_pack` set when one is a pack.
    static fn required_args(gps: FrozenList<*GenericParamDecl>, has_pack: *bool) -> usize {
        var required: usize = 0
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) {
                continue
            }

            if gp->is_pack {
                *has_pack = true
                continue
            }

            if gp->default_type == &null {
                required += 1
            }
        }

        return required
    }

    /// A list of `given` arguments, or none, on generic `d` (a record or an
    /// alias) leaves a parameter with no default unfilled. A construction
    /// infers the rest from its arguments (CallTyping::construction_seed);
    /// anywhere else it is R032E.
    static fn leaves_required(d: *Decl?, given: usize) -> bool {
        var gps      = decl_generic_params(NameLookup::representative(d))
        var has_pack = false
        return gps.size() > 0 && given < GenericArgs::required_args(gps, &has_pack)
    }

    /// Generic record `rep` over its own parameters, the type its body
    /// names itself by: a construction's seed with every argument left to
    /// infer.
    static fn own_pattern(sc: *SemaContext, rep: *Decl?) -> *Type? {
        var gps          = decl_generic_params(rep)
        var own: [*Type]
        for var i: usize = 0; i < gps.size(); ++i {
            own.push(unwrap!(sc->types->generic_param(rep, gps[i]->index, gps[i]->is_pack)))
        }

        return sc->types->record(rep, unsafe &own)
    }

    /// `t` is `rep`'s own parameter `i`, as `rep`'s body names it: in a
    /// construction's seed, a parameter of the record still to infer.
    static fn is_own_param(t: *Type?, rep: *Decl?, i: usize) -> bool {
        var *g? = dyn_cast_if_present<GenericParamType>(canon_unqual(t))
        return g != &null
            && g->element_of == &null
            && g->param_index == i as u32
            && NameLookup::representative(g->owner) == NameLookup::representative(
                rep,
            )
    }

    static fn is_record_decl(d: *Decl?) -> bool {
        return isa_and_present<ClassDecl>(d)
            || isa_and_present<StructDecl>(d)
            || isa_and_present<UnionDecl>(d)
    }

    /// A generic record or alias named with no list on a `::` path is read
    /// as if `<>` were written (R032E unless every parameter has a default)
    /// on any name before the last; on the last when `last_listed`, or when
    /// a name before it is an instance (`Outer<i32>::Gin(4)`, `Self::Gin(4)`
    /// in Outer): the backend cannot deduce a member template of an
    /// instance. The one exception is own_instance(). A computed value's
    /// path and an expression's path both read a name through here.
    static fn bare_path_listed(not_last: bool, last_listed: bool, in_inst: bool) -> bool {
        return not_last || last_listed || in_inst
    }

    /// What generic record `d` denotes when named with no list on a path
    /// where bare_path_listed() holds, inside a body of its own and with
    /// no instance before it (`Box::sz()` in Box, in an `extend` of Box, or
    /// in a member of either): the current instance, the type `Self`
    /// denotes there. `selfs`: what `Self` denotes in each enclosing type
    /// body. Null when none of them is `d`'s.
    static fn own_instance(d: *Decl?, const selfs: [*Type]) -> *Type? {
        var *rep? = NameLookup::representative(d)
        if !GenericArgs::is_record_decl(rep) || decl_generic_params(rep).size() == 0 {
            return &null
        }

        for var i = selfs.size(); i > 0; --i {
            var *rt? = dyn_cast_if_present<RecordType>(
                canon_unqual(selfs[i - 1]),
            )

            if rt != &null && NameLookup::representative(decl_pattern(rt->decl)) == rep {
                return selfs[i - 1]
            }
        }

        return &null
    }

    /// The default of `primary`'s parameter `gp`, the parameters before it
    /// being `out`, as a value or type `gp` takes. Null when it is not one,
    /// and with `open` set when it names a parameter not placed yet (a later
    /// one) or has no canonical.
    ///
    /// A default naming the primary's own params (`class A = allocator<T>`,
    /// `<K, V = K>`) is dependent on THEM. Every param before this one is
    /// placed, so they are substituted in: `std::vector<i32>` would be keyed
    /// as `vector<i32, allocator<T>>` and `Pair<i32>` as `Pair<i32, K>`,
    /// dependent types with no instance behind them. A FOREIGN result that is
    /// still dependent names an unplaced param. A Kairo one may be dependent
    /// through its ARGUMENTS (`Pair<U>` in a generic body is `Pair<U, U>`),
    /// which is a real answer; only an unbound param (null) is not.
    priv fn default_arg(self,
                        primary: *Decl?,
                        gp:      *GenericParamDecl,
                        out:     *[*Type],
                        open:    *bool) -> *Type? {
        var *dc?    = unwrap!(gp->default_type)->canonical
        var *c?     = NameLookup::ctx_of(primary)
        var foreign = c != &null && c != self.sc->ctx
        if dc != &null && dc->is_dependent() {
            var ded   = Deduction(self.sc, &null)
            var *rep? = NameLookup::representative(primary)
            for var j: usize = 0; j < out->size(); ++j {
                ded.bind(rep, j as u32, (*out)[j])
            }

            dc = ded.substitute(dc)
            if dc != &null && foreign && dc->is_dependent() {
                dc = &null
            }
        }

        if dc == &null {
            *open = !unwrap!(gp->default_type)->is_poisoned()
            return &null
        }

        return self.slot_value(
            primary,
            gp,
            unwrap!(dc),
            out,
            unwrap!(gp->default_type)->range,
        )
    }

    /// Binds in `ded` every parameter of record or function `rec` that no
    /// argument deduced and a default fills, as a written list that stops
    /// before it does (collect): `Vec(1)` of `class <T, A = Heap> Vec` is
    /// `Vec<i32, Heap>`.
    fn fill_defaults(self, rec: *Decl, ded: *Deduction) {
        var gps             = decl_generic_params(rec)
        var placed: [*Type]
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) || gp->is_pack {
                return
            }

            var *t?  = ded->lookup(rec, gp->index)
            var open = false
            if t == &null && gp->default_type != &null {
                t = self.default_arg(rec, gp, &placed, &open)
                if open {
                    // it names a parameter of the home (`fn <U = T> m` in
                    // `class <T> C`), which `ded` binds
                    var *h? = ded->substitute(unwrap!(gp->default_type)->canonical)
                    if h != &null {
                        t = self.slot_value(rec, gp, unwrap!(h), &placed, unwrap!(gp->default_type)->range)
                    }
                }

                ded->bind(rec, gp->index, t)
            }

            if t == &null {
                return
            }

            placed.push(unwrap!(t))
        }
    }

    /// Positional + named `gargs` into parameter order, defaults filled,
    /// pack tail gathered. Out: one canonical per NON-pack param slot, then
    /// the pack's args flat (the store keys on the whole vector; a pack of
    /// two is two entries). Named args that name nothing, or name a slot
    /// twice, are errors.
    ///
    /// `stand_in`: a dependent argument with no canonical (a raw dependent
    /// composite) takes the parameter itself instead of failing. X and
    /// ChainBinding want that, since the result is a dependent pattern either
    /// way. T does not: its null slot is a poisoned type.
    fn collect(self,
               primary:  *Decl?,
               gps:      FrozenList<*GenericParamDecl>,
               gargs:    FrozenList<ChainType::GenericArg>,
               stand_in: bool,
               out:      *[*Type]) -> bool {
        var total                                 = gps.size()
        var slots:      [*Type?]
        var written:    [*ChainType::GenericArg?]
        var filled:     [u8]
        var pack_index: usize                     = GenericArgs::first_pack(gps)
        for var i: usize = 0; i < total; ++i {
            slots.push(&null)
            written.push(&null)
            filled.push(0)
        }

        var pack_args: [*Type?]

        var pos: usize = 0
        for var i: usize = 0; i < gargs.size(); ++i {
            var *a = gargs.get(i)

            // The slot this argument lands in, before its type is read, so a
            // stand-in can name the right parameter.
            var target: usize = usize::MAX
            if a->name != &null {
                var nimm = self.sc->ctx->get_ident_imm(unwrap!(a->name)->name)
                for var j: usize = 0; j < total; ++j {
                    if !is_null_addr(gps[j]) && self.sc->ctx->get_ident_imm(gps[j]->name) == nimm {
                        target = j
                        break
                    }
                }

                if target == usize::MAX {
                    if self.report {
                        var nm = self.sc->ctx->get_spelling(unwrap!(a->name)->name)
                        self.sc->diag->report(
                            DiagID::R033E,
                            a->name_range.start,
                            f"no generic parameter named '{nm}'",
                        ).first(a->name_range)->emit()
                    }

                    return false
                }

                if filled[target] != 0 {
                    if self.report {
                        var nm = self.sc->ctx->get_spelling(unwrap!(a->name)->name)
                        self.sc->diag->report(
                            DiagID::R034E,
                            a->name_range.start,
                            f"generic argument '{nm}' specified more than once",
                        ).first(a->name_range)->emit()
                    }

                    return false
                }
            } else {
                target = GenericArgs::positional_slot(gps, pos)
                if target == usize::MAX { // arity bounded this; defensive.
                    return false
                }
            }

            var cty: *Type? = null
            if !is_null_addr(a->ty) {
                cty = a->ty->canonical
            }

            if cty == &null
                && stand_in
                && !is_null_addr(a->ty)
                && (a->ty->is_dependent() || a->ty->is_instantiation_dependent()) {
                cty = self.sc->types->generic_param(
                    primary,
                    gps[target]->index,
                    false,
                )

                self.inst_dependent = true
            }

            // A value parameter takes a value (`Buf<4>`, `Buf<N>`), a type
            // parameter a type (Compiler/Spec/Eval.md#generic-value-parameters).
            if cty != &null {
                if !self.kind_fits(primary, gps[target], cty, a->ty) {
                    return false
                }
            }

            if a->name != &null {
                slots[target]   = cty
                written[target] = a
                filled[target]  = 1
                continue
            }

            if target == pack_index {
                pack_args.push(
                    if (!is_null_addr(a->ty) && cty == a->ty->canonical) => (self.sc->pack_argument(
                        a->ty,
                    ))
                    else => cty,
                )

                continue
            }

            slots[target]   = cty
            written[target] = a
            filled[target]  = 1
            pos += 1
        }

        // defaults + emit
        for var i: usize = 0; i < total; ++i {
            var *gp = gps[i]
            if is_null_addr(gp) {
                continue
            }

            if gp->is_pack {
                for var k: usize = 0; k < pack_args.size(); ++k {
                    if pack_args[k] == &null {
                        return false
                    }

                    out->push(unwrap!(pack_args[k]))
                }

                continue
            }

            if filled[i] == 0 {
                if gp->default_type == &null { // arity said otherwise; defensive.
                    return false
                }

                var open = false
                var *dc? = self.default_arg(primary, gp, out, &open)
                if open {
                    // stand in with the param itself, instantiation-dependent
                    self.inst_dependent = true
                    dc = self.sc->types->generic_param(
                        primary,
                        gp->index,
                        false,
                    )
                }

                if dc == &null {
                    return false
                }

                out->push(unwrap!(dc))
                continue
            }

            if slots[i] == &null {
                return false
            }

            var *w = unwrap!(written[i])
            var *v? = self.slot_value(
                primary,
                gp,
                unwrap!(slots[i]),
                out,
                if (!is_null_addr(w->ty)) => (w->ty->range) else => w->name_range,
            )

            if v == &null {
                return false
            }

            // what the argument is from here on: `1.5` of an f32 parameter
            // is an f32 to every reader of the written list
            if v != slots[i] && !is_null_addr(w->ty) {
                w->ty->canonical = v
            }

            out->push(unwrap!(v))
        }

        return true
    }

    /// The arguments `gargs` give generic `d` (a record or an alias), as a
    /// path's head or `::` step writes them, pushed to `out` with `dep` set
    /// when one is dependent. Null when `d` has no generic parameters or
    /// the list does not apply to them (reported under `report`, naming
    /// `d` as `nm`), and with `errored` set when an argument is poisoned or
    /// left unresolved; else `d`'s representative.
    fn written_args(self,
                    d:        *Decl?,
                    const nm: string,
                    gargs:    *FrozenList<ChainType::GenericArg>,
                    range:    SourceRange,
                    out:      *[*Type],
                    dep:      *bool,
                    errored:  *bool) -> *Decl? {
        *dep     = false
        *errored = false
        var *canon? = NameLookup::representative(d)
        if canon == &null {
            return &null
        }

        // `Plain<i32>::f()`: a list on a record with no parameters is
        // R032E, as check_arity reports it for any other written list.
        var gps = decl_generic_params(canon)
        if gps.size() == 0 {
            if gargs->size() > 0 {
                self.check_arity(unwrap!(canon), nm, gps, gargs->size(), true, range)
            }

            return &null
        }

        for var i: usize = 0; i < gargs->size(); ++i {
            var *g = gargs->get(i)
            if is_null_addr(g->ty) || g->ty->is_poisoned() {
                *errored = true
                return &null
            }

            // T left it unresolved and undiagnosed.
            if g->ty->canonical == &null
                && !g->ty->is_dependent()
                && !g->ty->is_instantiation_dependent() {
                *errored = true
                return &null
            }
        }

        if !self.check_arity(unwrap!(canon), nm, gps, gargs->size(), true, range)
            || !self.collect(canon, gps, *gargs, true, out) {
            return &null
        }

        var is_dep = self.inst_dependent
        for var i: usize = 0; i < out->size(); ++i {
            if (*out)[i]->is_open_arg() || (*out)[i]->is_instantiation_dependent() {
                is_dep = true
            }
        }

        *dep = is_dep
        return canon
    }

    /// The record generic record `d` names with `gargs` written on it
    /// (written_args): its registry instance when every argument is
    /// concrete, else the pattern over the written arguments with `dep`
    /// set. Null for a `d` that is no class, struct or union: an alias's
    /// arguments go into its body, not onto a record of the alias.
    fn written_record(self,
                      d:        *Decl?,
                      const nm: string,
                      gargs:    *FrozenList<ChainType::GenericArg>,
                      range:    SourceRange,
                      dep:      *bool,
                      errored:  *bool) -> *Type? {
        *dep     = false
        *errored = false
        var *rd? = NameLookup::representative(d)
        if !isa_and_present<ClassDecl>(rd)
            && !isa_and_present<StructDecl>(rd)
            && !isa_and_present<UnionDecl>(rd) {
            return &null
        }

        var args: [*Type]
        var *canon? = self.written_args(
            d,
            nm,
            gargs,
            range,
            &args,
            dep,
            errored,
        )

        if canon == &null {
            return &null
        }

        if *dep {
            return self.sc->types->record(canon, unsafe &args)
        }

        var *e? = GenericArgs::instance(self.sc, canon, unsafe &args)

        var *inst? = if (e != &null) => (e->decl) else => canon
        return self.sc->types->record(inst, unsafe &args) // lookup walks inst's body: the spec's, if any.
    }

    /// `Box<i32>::zero()`, `Box<i32>::K`: the record static member `f` is
    /// named THROUGH
    /// (`recv`, the type the path before it names), when that record is a
    /// generic one's instance (or a pattern used dependently,
    /// `Box<T>::zero()`); null otherwise. The member's decl is the
    /// pattern's: an instance shell has no members of its own, so the decl
    /// alone spells `Box::zero`, a class template with no arguments, and
    /// clang rejects it. A requirement goes through its witness and an
    /// extension member is rewritten to a free call, so neither is named
    /// through a record here. `nested`: a record nested in a generic one
    /// and named through its instance (`Outer<i32>::Inner`, RecordType's
    /// outer) qualifies too, for a caller that spells the qualifier from
    /// it alone (a computed value); an ordinary call spells its path as
    /// written.
    static fn instance_qualifier(f: *Decl?, recv: *Type?, nested: bool = false) -> *Type? {
        if f == &null || recv == &null || f->semantic_dc == &null {
            return &null
        }

        if isa<FunctionDecl>(f) && cast<FunctionDecl>(unwrap!(f))->is_method() {
            return &null
        }

        var *dc? = f->semantic_dc
        if !unwrap!(dc)->is_type_scope() || unwrap!(dc)->dc_kind == DeclContextKind::Extension {
            return &null
        }

        var *owner? = unwrap!(dc)->owner_decl()
        if owner == &null || isa_and_present<InterfaceDecl>(NameLookup::representative(owner)) {
            return &null
        }

        var *r? = dyn_cast_if_present<RecordType>(canon_unqual(recv))
        if r == &null
            || r->args.size() == 0 && !decl_is_generic(r->decl) && !(nested && r->outer != &null) {
            return &null
        }

        return r
    }

    /// The registry entry for `primary` instantiated with the complete,
    /// concrete argument list `args`: the explicit or partial
    /// specialization registered for them, else the implicit instance,
    /// minted on first mention. The entry is asked for from `sc`'s file,
    /// with `primary`'s names read in the file that declares it.
    /// Null when the registry refuses the instance.
    static fn instance(sc:      *SemaContext,
                       primary: *Decl?,
                       args:    unsafe *[*Type]) -> *InstanceEntry? {
        return sc->instances->instance_for(
            primary,
            args,
            sc->ctx->fid,
            NameLookup::ctx_of(primary),
        )
    }
}
