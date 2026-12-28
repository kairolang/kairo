/// --- The Kairo Project ------------------------ Codegen/Spell/CPass.k --- ///
///
///   Speller, part: how a record crosses a C call. The Microsoft C++ ABI
///   passes and returns some classes unlike the C struct of the same fields:
///
///     - A class with a constructor, a base, a const or private field, or
///       one a member of such a type gives it, is returned through a hidden
///       pointer, whatever its size.
///     - On Arm, a class of one to four floats that has a default member
///       initializer is not passed or returned in floating-point registers.
///
///   A Kairo record is often such a class, and C knows only the struct. So
///   a signature C shares names a carrier in the record's place, a plain
///   struct of the same size and alignment that C++ passes as C passes the
///   record, and the value is converted at the call (c_forward).
///
///   \par The two carriers
///     `::__kairo_chva<T, E, N>` holds N values of E, for a T made of one
///     to four floats or vectors of one type. `::__kairo_cagg<T>` holds T's
///     bytes, for any other result. Neither reads T where it is only named,
///     so a declaration may name one before T is defined.
///
///   \par One answer
///     c_carrier decides, for every declaration, definition and call. In a
///     template the record may be known to its instances alone, so there the
///     signature names `::__kairo_cr<T>` or `::__kairo_cp<T, P>`, and each
///     record says its own answer to them: in its body (c_mark), and for
///     what names it before that is complete, beside it (c_trait_spec). On
///     every target without the Microsoft C++ ABI it answers "", and the
///     text there is what it is without this file.
///
///   A record that is not trivially copied and destroyed has no carrier: no
///   C struct is that type.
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

import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::LowerTargets
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BuiltinKind,
    BuiltinType,
    LaneVectorType,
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
import AST::Node::Types::{
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    NullableType,
    TypeExpr,
}
import Codegen::Spell::Facts
import Codegen::Spell::Operators
import Codegen::Spell::Records
import Codegen::Spell::Scopes
import Codegen::Spell::Spell::Speller
import Codegen::Spell::Types
import Codegen::Spell::Types::ParamPass
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr

/// The arguments a record's body is read at: what `owner`'s generic
/// parameters and those of the records around it stand for, each written
/// over `up`'s.
class CArgs {
    pub var owner: *Decl?
    pub var of:    [*Decl?] ///< whose parameter args[i] is for.
    pub var at:    [usize]  ///< and which one of it.
    pub var args:  [*Type?]
    pub var up:    *CArgs?

    pub fn CArgs(self, up: *CArgs?) {
        self.owner = &null
        self.up    = up
    }

    pub fn bind(self, of: *Decl?, at: usize, arg: *Type?) {
        self.of.push(Speller::adt_record(of))
        self.at.push(at)
        self.args.push(arg)
    }

    /// The argument of parameter `g`; null when `g` is another record's.
    pub fn find(self, g: *GenericParamType) -> *Type? {
        var *of? = Speller::adt_record(Speller::rep(g->owner))
        for var i: usize = 0; !g->is_pack && i < self.args.size(); ++i {
            if self.of[i] == of && self.at[i] == g->param_index as usize {
                return self.args[i]
            }
        }

        return &null
    }
}

/// The floats or vectors a record is made of.
class CLeaves {
    pub var text:   string = ""    ///< the type of each, spelled.
    pub var bits:   u64    = 0     ///< the size of each.
    pub var vector: bool   = false ///< each is a vector.
    pub var count:  u64    = 0
    /// Something else is in it, or two types are.
    pub var other: bool = false
    /// A type in it that no argument decides here.
    pub var unknown: bool = false

    pub fn CLeaves(self) { }

    /// `n` of `o` follow, or with `over` lie over the same bytes. Two types
    /// of one size are one to the register rule when both are vectors or
    /// neither is.
    pub fn add(self, const o: CLeaves, n: u64, over: bool) {
        if o.other || o.unknown {
            self.other   = self.other || o.other
            self.unknown = self.unknown || o.unknown
            return
        }

        if o.count == 0 || n == 0 {
            return
        }

        if self.count == 0 {
            self.text   = o.text.copy()
            self.bits   = o.bits
            self.vector = o.vector
        } else if self.bits != o.bits || self.vector != o.vector {
            self.other = true
            return
        }

        if !over {
            self.count += o.count * n
        } else if o.count > self.count {
            self.count = o.count
        }
    }

    /// One to four of them: the most C passes in floating-point registers.
    pub fn homogeneous(self) -> bool {
        return !self.other && !self.unknown && self.count > 0 && self.count <= 4
    }
}

extend Speller {
    /// # The rule

    /// The type a signature C shares names in the place of `t`, a parameter
    /// passed by value or with `result` a result; "" when C++ passes `t`'s
    /// own class as C passes the struct. For a result only an instance knows
    /// it is `::__kairo_cr<t>`, which each record's own answer specializes
    /// (c_trait_spec); for such a parameter see c_param_spelling.
    fn c_carrier(self,
                 t:      *Type?,
                 result: bool,
                 subst:  *InstanceEntry? = null,
                 scope:  *Decl? = null) -> string {
        if !self.ms_abi() || t == &null {
            return ""
        }

        if Speller::_c_by_instance(t) {
            if !result {
                return ""
            }

            return "::" + LowerTargets::c_result_trait() + "<" + self._type(
                t,
                subst,
                scope,
            ) + ">"
        }

        var *c?  = Speller::_c_canon(t)
        var tail = self._c_tail(c, result, unwrap!(t)->range)
        return if (tail.size() == 0) => ("")
               else => Speller::_c_named(self._type(t, subst, scope), tail)
    }

    /// How a signature C shares spells its by-value parameter `t`, `plain`
    /// in every other signature: c_carrier's answer, or where only an
    /// instance knows it `::__kairo_cp<t, plain>`.
    fn c_param_spelling(self,
                        t:           *Type?,
                        const plain: string,
                        subst:       *InstanceEntry? = null,
                        scope:       *Decl? = null) -> string {
        if self.ms_abi() && self._cg->opts.c_float_regs {
            var *g? = dyn_cast_if_present<GenericParamType>(
                Speller::_c_canon(t),
            )

            if g != &null && g->is_pack {
                return self._c_pack_spelling(unwrap!(g), plain, subst, scope)
            }

            if Speller::_c_by_instance(t) {
                return Speller::_c_param_by_trait(
                    self._type(t, subst, scope),
                    plain,
                )
            }
        }

        var cr = self.c_carrier(t, false, subst, scope)
        return if (cr.size() > 0) => (cr) else => plain.copy()
    }

    /// c_param_spelling of the pack `g`, spelled `plain`: `T...`, the one
    /// element it stands for inside an expansion, or an instance's elements.
    priv fn _c_pack_spelling(self,
                             g:           *GenericParamType,
                             const plain: string,
                             subst:       *InstanceEntry?,
                             scope:       *Decl?) -> string {
        var els: [*Type]
        if self.subst_pack(g, subst, &els) {
            var s = ""
            for var i: usize = 0; i < els.size(); ++i {
                if i > 0 {
                    s += ", "
                }

                s += self.c_param_spelling(
                    els[i],
                    self._type(els[i], &null, scope),
                    &null,
                    scope,
                )
            }

            return s
        }

        if !plain.ends_with("...") {
            return Speller::_c_param_by_trait(plain, plain)
        }

        var el = plain[0..plain.size() - 3].copy()
        return Speller::_c_param_by_trait(el, el) + "..."
    }

    priv static fn _c_param_by_trait(const t: string, const plain: string) -> string {
        return "::" + LowerTargets::c_param_trait() + "<" + t + ", " + plain + ">"
    }

    /// The specialization that gives `::__kairo_cr` and `::__kairo_cp` the
    /// answers c_carrier gives for the record `d`, an instance or one with
    /// no parameters. Its own body says the same (c_mark), but only once it
    /// is complete, and a field may name the answer before. "" for a type
    /// that is no Kairo record. The text is the C++ type's: `Box<usize>` and
    /// `Box<u64>`, one class where size_t is a u64, give the same.
    fn c_trait_spec(self, d: *Decl) -> string {
        if !isa<Declarations::ClassDecl>(d)
            && !isa<Declarations::StructDecl>(d)
            && !isa<Declarations::UnionDecl>(d)
            && !isa<Declarations::EnumDecl>(d)
            || DeclFacts::decl_is_imported(DeclFacts::decl_pattern(d))
            || Speller::_c_is_plain_enum(d) {
            return ""
        }

        var rt = RecordType()
        Speller::_c_record_of(d, &rt)
        var may_alias = self._cg->may_alias
        self._cg->may_alias = false
        self.fold_sizes     = true
        var r  = self._c_tail(&rt, true, d->range)
        var p  = self._c_tail(&rt, false, d->range)
        var ts = self._record(&rt, &null, &null)
        self.fold_sizes     = false
        self._cg->may_alias = may_alias
        var s = "template <> struct " + LowerTargets::c_trait() + "<" + ts + "> { typedef "
        s += if (r.size() > 0) => (Speller::_c_named(ts, r)) else => ts.copy()
        s += " r; template <class P> using p = "
        s += if (p.size() > 0) => (Speller::_c_named(ts, p)) else => "P"
        return s + "; };"
    }

    /// The member by which the record `d`, named `name` in its own body,
    /// gives a template c_carrier's answers (LowerTargets::c_mark); "" where
    /// C++ passes it as C does, or it is no C struct. A template sees every
    /// record this way, those global scope cannot name included.
    fn c_mark(self, d: *Decl, const name: string) -> string {
        if !self.ms_abi() {
            return ""
        }

        var *sd? = dyn_cast<Declarations::StructDecl>(d)
        if sd != &null && sd->is_adt_payload {
            return ""
        }

        var rt = RecordType()
        Speller::_c_record_of(d, &rt)
        if !Speller::_c_instance_bound(d)
            && self._c_tail(&rt, true, d->range).size() == 0
            && self._c_tail(&rt, false, d->range).size() == 0 {
            return ""
        }

        var s = "typedef void " + LowerTargets::c_mark() + "(" + name + "*"
        if self._cg->opts.c_float_regs {
            s += self._c_mark_floats(d, &rt, name)
        }

        return s + ");"
    }

    /// The floats in c_mark's member. A field typed by a parameter is
    /// written as that parameter, for the instance to say; one that no list
    /// of types tells is written as the record itself, which refuses the
    /// record where its answer is asked for.
    priv fn _c_mark_floats(self, d: *Decl, rt: *RecordType, const name: string) -> string {
        var all = CLeaves()
        self._c_leaves(rt, &null, &all, 0)
        if all.other {
            return ""
        }

        if !all.unknown {
            return if (all.homogeneous()) => (Speller::_c_times(all.text, all.count)) else => ""
        }

        var refuse = Speller::_c_times(name, 1)
        var own    = CArgs(&null)
        var *body? = self._c_body(rt, &own)
        if isa_and_present<Declarations::UnionDecl>(body)
            || DeclFacts::decl_bases(body).size() > 0 {
            return refuse
        }

        var s      = ""
        var fields = DeclFacts::decl_fields(body)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            var el = CLeaves()
            self._c_leaves(f->type_, &own, &el, 1)
            if !el.unknown {
                s += Speller::_c_times(el.text, el.count)
                continue
            }

            var *t?     = Speller::_c_canon(f->type_)
            var n:  u64 = 1
            var *a?     = dyn_cast_if_present<FixedArrayType>(t)
            if a != &null && a->has_number() {
                n = a->size_bits as u64
                t = Speller::_c_canon(a->element)
            }

            var *g? = dyn_cast_if_present<GenericParamType>(t)
            if g == &null || g->is_pack {
                return refuse
            }

            s += Speller::_c_times(self._type(t, &null, d), n)
        }

        return s
    }

    /// `, t*` for each of `n`, five at most: past four no register holds them.
    priv static fn _c_times(const t: string, n: u64) -> string {
        var s = ""
        for var i: u64 = 0; i < n && i < 5; ++i {
            s += ", " + t + "*"
        }

        return s
    }

    /// The type `d` declares, in `rt`.
    priv static fn _c_record_of(d: *Decl, rt: *RecordType) {
        rt->kind  = TypeKind::RecordType
        rt->range = d->range
        rt->decl  = d
    }

    /// The record `d` is generic, a specialization, or nested in one: what
    /// it is made of can be its instance's to say.
    priv static fn _c_instance_bound(d: *Decl?) -> bool {
        var *p? = DeclFacts::decl_pattern(d)
        return p != &null
            && (DeclFacts::decl_generic_params(p).size() > 0
                || Speller::is_record_spec(p)
                || !Speller::global_nameable(p))
    }

    /// The carrier of a record spelled `ts`, from _c_tail's answer.
    priv static fn _c_named(const ts: string, const tail: string) -> string {
        var nm = if (tail == ">") => (LowerTargets::c_bytes()) else => LowerTargets::c_floats()
        return "::" + nm + "<" + ts + tail
    }

    /// `t` is a record, or may be one, that only an instance knows.
    priv static fn _c_by_instance(t: *Type?) -> bool {
        var *c? = Speller::_c_canon(t)
        if c == &null || !c->is_dependent() && !c->is_instantiation_dependent() {
            return false
        }

        var *rt? = dyn_cast_if_present<RecordType>(c)
        if rt != &null {
            return !DeclFacts::decl_is_imported(
                DeclFacts::decl_pattern(rt->decl),
            )
        }

        var *g? = dyn_cast_if_present<GenericParamType>(c)
        return if (g != &null) => (!g->is_pack)
               else => (isa_and_present<NullableType>(c) || isa_and_present<AssocType>(c))
    }

    /// What follows the record's name in the carrier of `c`: `>` for its
    /// bytes, `, E, N>` for its floats, "" where it has none.
    priv fn _c_tail(self, c: *Type?, result: bool, at: SourceRange) -> string {
        if !isa_and_present<RecordType>(c) && !isa_and_present<NullableType>(c) {
            return ""
        }

        // an imported record is the header's own type
        var *rt? = dyn_cast_if_present<RecordType>(c)
        if rt != &null
            && (rt->decl == &null
                || DeclFacts::decl_is_imported(
                    DeclFacts::decl_pattern(rt->decl),
                )
                || Speller::_c_is_plain_enum(rt->decl)) {
            return ""
        }

        if self._c_own_copy(c, &null) {
            return ""
        }

        if self._cg->opts.c_float_regs {
            var l = CLeaves()
            self._c_leaves(c, &null, &l, 0)
            if l.unknown && !l.other && !unwrap!(c)->in_generic_owner() {
                self._ice(
                    at,
                    "CXXSpell: a record in a C signature has a field whose type no argument decides",
                )
            }

            if l.homogeneous() {
                return ", " + l.text + f", {l.count}>"
            }
        }

        // an instance's record says it in C++ (c_mark), which has the bytes
        // for each: they are right for a plain one too
        var bound = rt != &null && Speller::_c_instance_bound(rt->decl)
        return if (result && (bound || !self._c_plain(c, &null, 0))) => (">") else => ""
    }

    /// c_carrier of `f`'s parameter `p`.
    fn c_param_carrier(self,
                       f: *Declarations::FunctionDecl,
                       p: *Declarations::ParamDecl) -> string {
        if p->is_self || Speller::decl_param_pass(p, f) != ParamPass::Value {
            return ""
        }

        return self.c_carrier(p->type_, false)
    }

    /// c_carrier of `f`'s result.
    fn c_result_carrier(self, f: *Declarations::FunctionDecl) -> string {
        return self.c_carrier(Speller::_c_result(f), true)
    }

    /// `f` is an `ffi "c"` function whose signature has a carrier. It is two
    /// functions to C++: the C symbol, declared with the carriers in the
    /// namespace LowerTargets::c_ns() inside `f`'s own, and `f` itself with
    /// its Kairo types, which Kairo and C++ callers name. One calls the
    /// other (c_forward): `f` the symbol where C defines it, the symbol `f`
    /// where Kairo does.
    fn c_carried(self, f: *Declarations::FunctionDecl?) -> bool {
        if f == &null || !self.ms_abi() || !Speller::_c_shared(f) {
            return false
        }

        if self.c_result_carrier(f).size() > 0 {
            return true
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if !is_null_addr(p) && self.c_param_carrier(f, p).size() > 0 {
                return true
            }
        }

        return false
    }

    /// The linkage `f` itself is written with: c_linkage's, but none for a
    /// carried one, whose symbol is the other function.
    fn own_linkage(self, f: *Declarations::FunctionDecl?) -> string {
        return if (self.c_carried(f)) => ("") else => Speller::c_linkage(f)
    }

    /// The body of one of a carried `f`'s two functions, which calls the
    /// other, `callee`: with `to_c` that is the C symbol. Each parameter
    /// goes on as it came, moved where it is by value.
    fn c_forward(self, f: *Declarations::FunctionDecl, const callee: string, to_c: bool) -> string {
        var conv  = "::" + LowerTargets::c_cast() + "<"
        var call  = callee.copy() + "("
        var first = true
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            if !first {
                call += ", "
            }

            first = false
            var nm = self.param_name(p, Speller::fid_of(f))
            var cr = self.c_param_carrier(f, p)
            if cr.size() == 0 {
                call += "static_cast<decltype(" + nm + ")&&>(" + nm + ")"
            } else {
                call += conv.copy() + (if (to_c) => (cr)
                                       else => self._type(p->type_)) + ">(" + nm + ")"
            }
        }

        call += ")"
        var rc = self.c_result_carrier(f)
        if rc.size() == 0 {
            return "{ " + (if (f->is_noreturn) => ("") else => "return ") + call + "; }"
        }

        var r = LowerTargets::c_result()
        return "{ auto " + r + " = " + call + "; return " + conv + (if (to_c) => (self.declared_return(
                                                                        f,
                                                                    ))
                                                                    else => (rc)) + ">(" + r + "); }"
    }

    /// The C symbol of a carried `f` (c_carried), by its qualified name.
    fn c_symbol(self, f: *Declarations::FunctionDecl) -> string {
        return self.ns_qual(f, LowerTargets::c_ns())
    }

    /// The function type C calls the raw `f` by, with each record's carrier;
    /// "" where no record of `f` has one. No C function has a convention of
    /// `f`'s own.
    fn c_fn_signature(self,
                      f:     *FunctionPointerType,
                      subst: *InstanceEntry? = null,
                      scope: *Decl? = null) -> string {
        if !self.ms_abi() || !f->is_raw || f->is_unprototyped || f->call_conv != 0 {
            return ""
        }

        var s = self.fn_signature(f, subst, scope, true)
        return if (s == self.fn_signature(f, subst, scope)) => ("") else => s
    }

    /// `::__kairo_cfn<K, C>`, which takes the raw `f` between its Kairo
    /// signature K and its C one (LowerTargets::c_fn); "" where they are one.
    /// With `throws` a call through it may throw even where `f` is `noexcept`.
    fn c_fn(self, f: *FunctionPointerType, throws: bool = false) -> string {
        var c = self.c_fn_signature(f)
        if c.size() == 0 {
            return ""
        }

        var nx = if (f->is_noexcept && !throws) => (" noexcept>") else => ">"
        return "::" + LowerTargets::c_fn() + "<" + self.fn_signature(f) + ", " + c + nx
    }

    /// The check beside an `ffi "c"` function whose result is a record
    /// c_carrier leaves as it is, or "". Such a class is returned as the C
    /// struct is only while C++ finds nothing in it C has not, so a record
    /// _c_plain misjudges fails the build here instead of being returned
    /// another way than C reads it.
    fn c_plain_check(self, f: *Declarations::FunctionDecl) -> string {
        if !self.ms_abi() || !Speller::_c_shared(f) {
            return ""
        }

        var *t? = Speller::_c_result(f)
        var *c? = Speller::_c_canon(t)
        if !isa_and_present<RecordType>(c)
            || !self._c_plain(c, &null, 0)
            || Speller::_c_is_plain_enum(cast<RecordType>(unwrap!(c))->decl)
            || self.c_carrier(t, true).size() > 0 {
            return ""
        }

        var ts = self._type(t)
        return "static_assert(__is_aggregate(" + ts + ") && __is_trivially_assignable(" + ts + "&, const " + ts + "&));"
    }

    /// # What a record is made of

    /// `f` is a C symbol of its own that this program writes or declares.
    /// A header's function has the header's types, and an eval one no symbol.
    priv static fn _c_shared(f: *Declarations::FunctionDecl) -> bool {
        return Speller::c_linkage(f).size() > 0
            && !DeclFacts::decl_is_imported(f)
            && !Speller::defines_foreign(f)
            && !f->is_eval()
            && !f->is_constexpr()
    }

    priv static fn _c_result(f: *Declarations::FunctionDecl) -> *Type? {
        if f->panic_result != &null {
            return f->panic_result
        }

        return if (f->is_noreturn) => (&null) else => f->return_type
    }

    priv static fn _c_canon(t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        return canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )
    }

    /// `d` is an enum with no payload: its underlying integer.
    priv static fn _c_is_plain_enum(d: *Decl?) -> bool {
        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(
            DeclFacts::decl_pattern(d),
        )

        return en != &null && !en->is_adt
    }

    /// The declaration whose fields record `rt` has, an enum's layout record
    /// for an enum, and in `own` what its parameters are there.
    priv fn _c_body(self, rt: *RecordType, own: *CArgs) -> *Decl? {
        own->owner = self.defining_decl(rt->decl)
        self._c_bind(rt, own)
        return Speller::adt_record(own->owner)
    }

    /// The arguments of `rt` and of the records it is nested in, to `own`.
    priv fn _c_bind(self, rt: *RecordType, own: *CArgs) {
        var *body? = self.defining_decl(rt->decl)
        var *e?    = self.instance_entry(rt->decl)
        if e != &null && e->pattern != &null {
            for var i: usize = 0; i < e->pattern_args.size(); ++i {
                own->bind(body, i, e->pattern_args[i])
            }
        } else if e != &null {
            for var i: usize = 0; i < e->args.size(); ++i {
                own->bind(body, i, e->args[i])
            }
        } else {
            for var i: usize = 0; i < rt->args.size(); ++i {
                own->bind(body, i, *rt->args.get(i))
            }
        }

        var *o? = dyn_cast_if_present<RecordType>(Speller::_c_canon(rt->outer))
        if o != &null {
            self._c_bind(o, own)
        }
    }

    /// A value of `t` is copied or destroyed by code of its own: C has no
    /// such type.
    priv fn _c_own_copy(self, t: *Type?, at: *CArgs?) -> bool {
        var *c? = Speller::_c_canon(t)
        if c == &null {
            return false
        }

        match c->kind {
            case TypeKind::NullableType {
                return self._c_own_copy(cast<NullableType>(c)->inner, at)
            } case TypeKind::FixedArrayType {
                return self._c_own_copy(cast<FixedArrayType>(c)->element, at)
            } case TypeKind::GenericParamType {
                return at != &null && self._c_own_copy(at->find(cast<GenericParamType>(c)), at->up)
            } case TypeKind::FunctionPointerType {
                var *f = cast<FunctionPointerType>(c)
                return !f->is_raw && !f->is_unprototyped
            } case TypeKind::RecordType {
                0
            } default {
                return false
            }
        }

        var *rt = cast<RecordType>(c)
        var own = CArgs(at)
        self._c_body(rt, &own)
        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(own.owner)
        if en == &null {
            return DeclFacts::record_own_copy(rt->decl)
        }

        for var i: usize = 0; en->is_adt && i < en->variants.size(); ++i {
            var *v = en->variants[i]
            for var j: usize = 0; j < v->payload.size(); ++j {
                if self._c_own_copy(v->payload[j]->type_, &own) {
                    return true
                }
            }
        }

        return false
    }

    /// `t` is a class C++ returns as C returns the struct: nothing in it, at
    /// any depth, is a constructor, a base, or a const field. A class with no
    /// constructor has no private field to C++ (cxx_vis). An answer of no for
    /// one that is costs nothing: its carrier is right too.
    priv fn _c_plain(self, t: *Type?, at: *CArgs?, depth: u32) -> bool {
        var *c? = Speller::_c_canon(t)
        if c == &null || depth > 32 {
            return false
        }

        match c->kind {
            case TypeKind::PointerType, TypeKind::LaneVectorType {
                return true
            } case TypeKind::BuiltinType {
                var *b = cast<BuiltinType>(c)
                return b->lang_decl == &null || b->builtin == BuiltinKind::Byte
            } case TypeKind::FunctionPointerType {
                var *f = cast<FunctionPointerType>(c)
                return f->is_raw || f->is_unprototyped
            } case TypeKind::FixedArrayType {
                return self._c_plain(
                    cast<FixedArrayType>(c)->element,
                    at,
                    depth + 1,
                )
            } case TypeKind::GenericParamType {
                return at != &null
                    && self._c_plain(
                        at->find(cast<GenericParamType>(c)),
                        at->up,
                        depth + 1,
                    )
            } case TypeKind::RecordType {
                0
            } default {
                return false
            }
        }

        var *rt = cast<RecordType>(c)
        if Speller::_c_is_plain_enum(rt->decl) {
            return true
        }

        var own    = CArgs(at)
        var *body? = self._c_body(rt, &own)
        var *sd?   = dyn_cast_if_present<Declarations::StructDecl>(body)
        if body == &null
            || DeclFacts::decl_is_imported(body)
            || sd != &null && (sd->adt_of != &null || sd->tuple_arity > 0)
            || self.declares_ctor(body)
            || DeclFacts::record_keeps_unset(body)
            || DeclFacts::decl_bases(body).size() > 0 {
            return false
        }

        var fields = DeclFacts::decl_fields(body)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            if f->is_const() || !self._c_plain(f->type_, &own, depth + 1) {
                return false
            }
        }

        return true
    }

    /// Adds the floats and vectors `t` is made of to `out`, a base's before
    /// the fields'. A union's count is its largest member's.
    priv fn _c_leaves(self, t: *Type?, at: *CArgs?, out: *CLeaves, depth: u32) {
        if out->other {
            return
        }

        var *c? = Speller::_c_canon(t)
        if c == &null || depth > 32 {
            out->unknown = true
            return
        }

        var one = CLeaves()
        one.count = 1
        match c->kind {
            case TypeKind::NullableType {
                self._c_leaves(
                    cast<NullableType>(c)->lowered,
                    at,
                    out,
                    depth + 1,
                )

                return
            } case TypeKind::GenericParamType {
                if at == &null {
                    out->unknown = true
                } else {
                    self._c_leaves(
                        at->find(cast<GenericParamType>(c)),
                        at->up,
                        out,
                        depth + 1,
                    )
                }

                return
            } case TypeKind::FixedArrayType {
                var *a = cast<FixedArrayType>(c)
                var n  = a->size_bits as u64
                if !a->has_number() {
                    var *g? = dyn_cast_if_present<GenericParamType>(
                        Speller::_c_canon(a->extent_param),
                    )

                    var *v? = dyn_cast_if_present<TypeExpr>(
                        if (g != &null && at != &null) => (at->find(unwrap!(g))) else => (&null),
                    )

                    if v == &null || !v->is_value {
                        out->unknown = true
                        return
                    }

                    n = v->vmag as u64
                }

                var el = CLeaves()
                self._c_leaves(a->element, at, &el, depth + 1)
                out->add(el, n, false)
                return
            } case TypeKind::BuiltinType {
                var *b = cast<BuiltinType>(c)
                if b->builtin == BuiltinKind::Void || b->builtin == BuiltinKind::Never {
                    return
                }

                one.other = b->lang_decl != &null || !b->info()->is_float()
                one.text  = self._type(c)
                one.bits  = b->info()->bits as u64
                out->add(one, 1, false)
                return
            } case TypeKind::LaneVectorType {
                // a mask is a record of the vector it is stored in
                var *v = cast<LaneVectorType>(c)
                one.other  = v->width_bits() != 64 && v->width_bits() != 128
                one.text   = Speller::lane_spelling(v, true)
                one.bits   = v->width_bits() as u64
                one.vector = true
                out->add(one, 1, false)
                return
            } case TypeKind::RecordType {
                0
            } default {
                out->other = true
                return
            }
        }

        var own    = CArgs(at)
        var *body? = self._c_body(cast<RecordType>(c), &own)
        var fields = DeclFacts::decl_fields(body)
        var *lay?  = DeclFacts::decl_layout(body)
        if isa_and_present<Declarations::EnumDecl>(body)
            || DeclFacts::decl_is_imported(body)
                && fields.size() == 0
                && lay != &null
                && lay->size_bytes > 0 {
            out->other = true
            return
        }

        var all   = CLeaves()
        var bases = DeclFacts::decl_bases(body)
        for var i: usize = 0; i < bases.size(); ++i {
            self._c_leaves(bases.get(i)->base, &own, &all, depth + 1)
        }

        var over = isa_and_present<Declarations::UnionDecl>(body)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            var el = CLeaves()
            self._c_leaves(f->type_, &own, &el, depth + 1)
            all.add(el, 1, over)
        }

        out->add(all, 1, false)
    }
}
