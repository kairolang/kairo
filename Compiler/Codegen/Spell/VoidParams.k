/// --- The Kairo Project ------------- Codegen/Spell/VoidParams.k --- ///
///
/// The one C++ spelling of a Kairo type at `void`: C++'s `void` as a
/// pointee and as the argument of a generic that only points to it, the unit
/// class where an object is held, C++ having no object of type `void`, and
/// as the argument of a generic that holds one (a value, a reference, a read
/// or a step through `*T`). A value then crosses between a generic and the
/// code around it in every position.
///
///   \par Void forms
///     One template text cannot give that spelling to an instance at `void`
///     whose generic uses T both ways: `T*` is the `void*` a `*void` is only
///     where T is `void`, and then `T v` is no object. Such a generic is
///     written again (void_form_bits) for the instances where T is the unit
///     class, every other use of T spelled `void`:
///
///       template <class T> T at(const Span<T>& s, T d);
///       template <class T> requires (__is_same(__remove_cv(T), ::__kairo_unit))
///       T at__kairo_void1(const Span<void>& s, T d);
///
///     A record's is a partial specialization, with its members' bodies
///     again. A function's has a name of its own, which a call is given where
///     its arguments are the unit (form_tag): C++ does not order two function
///     templates by their constraints when T is not deduced. An operator and
///     a constructor have no name to change and are overloads. With several
///     such parameters there is one form for each set of them at `void`.
///
///     The first text is what it is without the second, and so is the symbol
///     of every instance it serves. Which generics have one is a fact of the
///     program (InstantiationRegistry::void_uses), so every TU, the interface
///     PCH and every header agree.
///
///     A `void*` has no object and no stride, so a read through a `*T` in a
///     void form goes through T's object (void_form_object), and a step,
///     whose stride is the unit's 0, is the pointer itself.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"
ffi "c++" import "llvm/ADT/DenseMap.h"

import AST::ASTSupport::FrozenList
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts::{
    decl_extension_of,
    decl_generic_params,
    decl_instantiated_from,
    decl_is_ctor,
    decl_is_imported,
    decl_is_instance,
    decl_spec_args,
    decl_spec_kind,
    decl_written_type,
    peel_ref,
    representative,
}
import AST::ExprFacts::callee_decl
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::LowerTargets
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_quals,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa_and_present,
}
import AST::Node::Declarations::{
    EnumDecl,
    FunctionDecl,
    SpecKind,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    MapType,
    NullableType,
    PointerType,
    SetType,
    TupleType,
    VectorType,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Codegen::Spell::Facts
import Codegen::Spell::Spell::Speller
import Codegen::Spell::Types
import Support::NullAddr::{
    is_null_addr,
    unset_ptr,
}
import Token::TokenKind::TokenKind

/// Generics, each with the index of one of its parameters.
pub struct VoidPassed {
    var of: [*Decl]
    var at: [u32]
}

/// A void form of generic `of`: its parameters `at`, as bits by index, are
/// the unit class.
pub struct VoidForm {
    var of: *Decl = unset_ptr<Decl>()
    var at: u64
}

/// What one generic uses one of its parameters as.
pub struct VoidParamUse {
    /// It holds an object of its argument.
    var object: bool = false
    /// It names `*T`.
    var points: bool = false
    /// The generics it hands T to bare, as their argument there (`G<T>`,
    /// `g<T>(...)`), whose own use decides it as well.
    var passed: VoidPassed
}

/// Reads one parameter's use over its generic's declaration, members and
/// bodies included.
pub class VoidParamScan derives RecursiveASTVisitor<VoidParamScan> {
    pub var owner: *Decl
    pub var index: u32
    pub var found: VoidParamUse

    pub fn VoidParamScan(self, owner: *Decl, index: u32) {
        self.owner = owner
        self.index = index
    }

    fn visit_decl(self, n: *Decl) -> bool {
        self.note(decl_written_type(n))
        var *f? = dyn_cast_if_present<FunctionDecl>(n)
        if f != &null {
            self.note(unwrap!(f)->return_type)
            // a body written out of line is in no member list
            if !unwrap!(f)->has_body() {
                var unsafe *def = unwrap!(f)->definition()
                if def != &null {
                    self.dispatch_decl(unsafe (def as *FunctionDecl))
                }
            }
        }

        return true
    }

    fn visit_expr(self, n: *Expr) -> bool {
        self.note(n->type_)
        if self._steps(n) {
            self.found.object = true
        }

        var *c? = dyn_cast_if_present<CallExpr>(n)
        if c != &null {
            self._instance(unwrap!(c)->instance)
            var *cd? = callee_decl(c)
            for var i: usize = 0; i < unwrap!(c)->dep_args.size(); ++i {
                self._arg(cd, unwrap!(c)->dep_args[i], i)
            }
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(n)
        if ni != &null {
            self._instance(unwrap!(ni)->value_instance)
        }

        return true
    }

    priv fn _mine(self, t: *Type?) -> bool {
        var *g? = dyn_cast_if_present<GenericParamType>(canon_unqual(t))
        return g != &null
            && unwrap!(g)->param_index == self.index
            && unwrap!(g)->owner != &null
            && representative(unwrap!(g)->owner) == self.owner
    }

    /// `p` is a `*T` of the parameter, a reference to one included.
    priv fn _points_here(self, p: *Type?) -> bool {
        if p == &null || p->canonical == &null {
            return false
        }

        var *pt? = dyn_cast_if_present<PointerType>(
            canon_unqual(peel_ref(canon_unqual(p->canonical))),
        )

        return pt != &null && self._mine(unwrap!(pt)->pointee)
    }

    /// A step through a `*T`: `p + i`, `p - q`, `p += i`, `++p`. Its
    /// stride is the size of T's object.
    priv fn _steps(self, n: *Expr) -> bool {
        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(n)
        if b != &null {
            var k = unwrap!(b)->op_token.kind
            return (k == TokenKind::OpPlus || k == TokenKind::OpMinus)
                && (self._points_here(unwrap!(b)->lhs->type_) || self._points_here(unwrap!(b)->rhs->type_))
        }

        var *a? = dyn_cast_if_present<AssignOperatorExpr>(n)
        if a != &null {
            var k = unwrap!(a)->op_token.kind
            return (k == TokenKind::OpPlusEqual || k == TokenKind::OpMinusEqual)
                && self._points_here(unwrap!(a)->lhs->type_)
        }

        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(n)
        if u != &null {
            var k = unwrap!(u)->op_token.kind
            return (k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus)
                && self._points_here(unwrap!(u)->operand->type_)
        }

        return false
    }

    priv fn _instance(self, e: *InstanceEntry?) {
        if e == &null {
            return
        }

        for var i: usize = 0; i < unwrap!(e)->args.size(); ++i {
            self._arg(unwrap!(e)->primary, unwrap!(e)->args[i], i)
        }
    }

    /// `a`, argument `i` of the generic `g`.
    priv fn _arg(self, g: *Decl?, a: *Type?, i: usize) {
        if !self._mine(a) {
            self.note(a)
            return
        }

        var *rg? = representative(g)
        if rg == &null {
            self.found.object = true
            return
        }

        self.found.passed.of.push(unwrap!(rg))
        self.found.passed.at.push(i as u32)
    }

    priv fn _list(self, const l: FrozenList<*Type>) {
        for var i: usize = 0; i < l.size(); ++i {
            self.note(l[i])
        }
    }

    /// The parameter's uses in `t`. Named other than as a pointee, it holds
    /// an object; a record argument that is the parameter itself is handed
    /// on (passed). A dependent type this does not take apart holds one: the
    /// unit class is the answer that needs nothing of the type.
    pub fn note(self, t: *Type?) {
        if t == &null {
            return
        }

        var *c? = canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )

        if c == &null {
            return
        }

        match unwrap!(c)->kind {
            case TypeKind::GenericParamType {
                self.found.object = self.found.object || self._mine(c)
            } case TypeKind::PointerType {
                var *pe? = cast<PointerType>(unwrap!(c))->pointee
                if self._mine(pe) {
                    self.found.points = true
                } else {
                    self.note(pe)
                }
            } case TypeKind::RecordType {
                var *r = cast<RecordType>(unwrap!(c))
                if r->decl != &null && decl_is_instance(r->decl) {
                    return
                }

                for var i: usize = 0; i < r->args.size(); ++i {
                    self._arg(r->decl, r->args[i], i)
                }
            } case TypeKind::NullableType {
                self.note(cast<NullableType>(unwrap!(c))->inner)
            } case TypeKind::CXXLValueRefType {
                self.note(cast<CXXLValueRefType>(unwrap!(c))->referee)
            } case TypeKind::CXXRValueRefType {
                self.note(cast<CXXRValueRefType>(unwrap!(c))->referee)
            } case TypeKind::VectorType {
                self.note(cast<VectorType>(unwrap!(c))->element)
            } case TypeKind::FixedArrayType {
                self.note(cast<FixedArrayType>(unwrap!(c))->element)
            } case TypeKind::SetType {
                self.note(cast<SetType>(unwrap!(c))->element)
            } case TypeKind::MapType {
                var *m = cast<MapType>(unwrap!(c))
                self.note(m->key)
                self.note(m->value)
            } case TypeKind::TupleType {
                self._list(cast<TupleType>(unwrap!(c))->elements)
            } case TypeKind::FunctionPointerType {
                var *f = cast<FunctionPointerType>(unwrap!(c))
                self._list(f->params)
                self.note(f->return_type)
            } case TypeKind::BuiltinType {
                return
            } default {
                self.found.object = self.found.object || unwrap!(c)->is_dependent()
            }
        }
    }
}

extend Speller {
    /// Parameter `i` of the generic `d` holds an object of its argument
    /// (VoidParamScan), or hands it to a generic whose parameter does: at
    /// `void` its argument is the unit class. False: it is only pointed to,
    /// and its argument at `void` is C++'s `void`, as is an ADT's that holds
    /// the unit itself (EnumDecl::adt_void_unit). A partial specialization's
    /// parameter is what C++ deduces it as, so it follows the primary's, which
    /// answers for every specialization. A pack and an imported template keep
    /// the unit class, and so does an extension's member, whose arguments are
    /// the extension's and then its own.
    fn void_param_holds(self, d: *Decl?, i: usize) -> bool {
        var *r?  = Speller::rep(d)
        var *en? = dyn_cast_if_present<EnumDecl>(r)
        if en != &null && unwrap!(en)->adt_void_unit {
            return false
        }

        var *p? = Speller::_partial_of(r)
        if p != &null {
            var at = Speller::_partial_arg(unwrap!(r), i)
            if at != usize::MAX {
                return self.void_param_holds(p, at)
            }
        }

        if r == &null || !Speller::_void_scanned(r, i) {
            return true
        }

        var key = Speller::_void_key(unwrap!(r), i)
        var it  = self._void_holds.find(key)
        if it != self._void_holds.end() {
            if it->second == (1 as u8) {
                self._void_cycle = true
            }

            return it->second == (3 as u8)
        }

        self._void_holds[key] = 1
        var outer = self._void_cycle
        self._void_cycle = false
        self._void_depth += 1
        var at    = self._void_use_of(unwrap!(r), i)
        var holds = self._void_uses[at].object || decl_extension_of(r) != &null
        for var j: usize = 0; !holds && j < self._void_uses[at].passed.of.size(); ++j {
            holds = self.void_param_holds(
                self._void_uses[at].passed.of[j],
                self._void_uses[at].passed.at[j] as usize,
            )
        }

        self._void_depth -= 1
        // A "no" that leaned on an answer still being worked out is the
        // fixed point only for the outermost question; inside it, it is
        // asked again.
        if !holds && self._void_cycle && self._void_depth > 0 {
            self._void_holds.erase(key)
        } else {
            self._void_holds[key] = if (holds) => (3) else => 2
        }

        self._void_cycle = self._void_cycle || outer
        return holds
    }

    /// Parameter `i` of `r` is one VoidParamScan reads.
    priv static fn _void_scanned(r: *Decl?, i: usize) -> bool {
        if i >= (64 as usize) || decl_is_imported(r) {
            return false
        }

        var gps = Speller::template_params(r)
        for var j: usize = 0; j < gps.size(); ++j {
            if gps[j]->is_pack {
                return i < j
            }
        }

        return i < gps.size()
    }

    priv static fn _void_key(r: *Decl, i: usize) -> u64 {
        return (unsafe (r as unsafe *void) as usize as u64) * (64 as u64) + (i as u64)
    }

    /// The index in _void_uses of how `r` uses its parameter `i`, scanned
    /// on first need. An index: the list grows under a caller's loop.
    priv fn _void_use_of(self, r: *Decl, i: usize) -> usize {
        var key = Speller::_void_key(r, i)
        var it  = self._void_use_at.find(key)
        if it != self._void_use_at.end() {
            return it->second as usize
        }

        // An extension member's list is the extension's parameters, then its
        // own; each is owned, and indexed, where it is declared.
        var *ext? = decl_extension_of(r)
        var n = if (ext != &null) => (decl_generic_params(ext).size()) else => (0 as usize)
        var *owner = if (i < n) => (unwrap!(Speller::rep(ext))) else => r
        var scan = VoidParamScan(owner, (if (i < n) => i else => i - n) as u32)
        if ext != &null {
            scan.note(unwrap!(ext)->target)
        }

        scan.dispatch_decl(r)
        self._void_uses.push(scan.found)
        var at = self._void_uses.size() - 1
        self._void_use_at[key] = at as u32
        var ps = self._partials_at(r, i)
        for var k: usize = 0; k < ps.of.size(); ++k {
            var pu = self._void_use_of(ps.of[k], ps.at[k] as usize)
            self._void_uses[at].object = self._void_uses[at].object || self._void_uses[pu].object
            for var j: usize = 0; j < self._void_uses[pu].passed.of.size(); ++j {
                self._void_uses[at].passed.of.push(
                    self._void_uses[pu].passed.of[j],
                )

                self._void_uses[at].passed.at.push(
                    self._void_uses[pu].passed.at[j],
                )
            }
        }

        return at
    }

    /// The primary `r` partially specializes, or null.
    priv static fn _partial_of(r: *Decl?) -> *Decl? {
        return if (decl_spec_kind(r) == SpecKind::Partial) => (Speller::rep(
                   decl_instantiated_from(r),
               ))
               else => &null
    }

    /// The argument of the primary that partial `r` matches with its bare
    /// parameter `i` (`const T` too), or usize::MAX.
    priv static fn _partial_arg(r: *Decl, i: usize) -> usize {
        var sargs = decl_spec_args(r)
        for var k: usize = 0; k < sargs.size(); ++k {
            if is_null_addr(sargs[k]) || sargs[k]->canonical == &null {
                continue
            }

            var *g? = dyn_cast_if_present<GenericParamType>(
                canon_unqual(sargs[k]->canonical),
            )

            if g != &null && Speller::rep(g->owner) == r && g->param_index as usize == i {
                return k
            }
        }

        return usize::MAX
    }

    /// The partial specializations of `r` that take its argument `i` whole,
    /// each with its parameter there.
    priv fn _partials_at(self, r: *Decl, i: usize) -> VoidPassed {
        var out: VoidPassed
        if is_null_addr(self._cg) || self._cg->instances == &null {
            return out
        }

        var unsafe *ps = unwrap!(self._cg->instances)->partials_of(r)
        for var k: usize = 0; ps != &null && k < ps->size(); ++k {
            var *p  = unwrap!(Speller::rep((*ps)[k]))
            var gps = decl_generic_params(p)
            for var j: usize = 0; j < gps.size(); ++j {
                if Speller::_partial_arg(p, j) == i {
                    out.of.push(p)
                    out.at.push(j as u32)
                }
            }
        }

        return out
    }

    /// The parameters of `d`, as bits by index, that its void forms (the file
    /// header) tell apart; 0 when it has none. A parameter is `void` somewhere
    /// in the program and holds an object, and of `d`'s one is also named as
    /// a pointee, or handed to a generic that only points to it or to a
    /// function that has a void form. Never an enum's: its niche and
    /// zero-sized forms are partial specializations under a `requires`
    /// already, which C++ cannot order against another.
    fn void_form_bits(self, d: *Decl?) -> u64 {
        self._fill_void_forms()
        var *r? = Speller::rep(d)
        if r == &null || self._void_forms.empty() {
            return 0
        }

        var it = self._void_forms.find(unwrap!(r) as usize as u64)
        return if (it != self._void_forms.end()) => it->second else => 0
    }

    /// Some generic of the program has a void form: its text names the unit
    /// class, whatever else the stream it is in does.
    fn any_void_form(self) -> bool {
        self._fill_void_forms()
        return !self._void_forms.empty()
    }

    priv fn _fill_void_forms(self) {
        if self._void_filled {
            return
        }

        self._void_filled = true
        if is_null_addr(self._cg) || self._cg->instances == &null {
            return
        }

        // Every (generic, parameter) that holds an object and is `void`
        // somewhere, closed over what each hands on.
        var use:  VoidPassed
        var bits: llvm::DenseMap<u64, u64>
        unwrap!(self._cg->instances)->void_uses(&use.of, &use.at)
        var n: usize = 0
        for var k: usize = 0; k < use.of.size(); ++k {
            var *r? = Speller::rep(use.of[k])
            var i   = use.at[k] as usize
            if r == &null || !Speller::_void_scanned(r, i) || !self.void_param_holds(r, i) {
                continue
            }

            var *slot = &bits[unwrap!(r) as usize as u64]
            var bit   = (1 as u64) << (i as u64)
            if (*slot & bit) != 0 {
                continue
            }

            *slot = *slot | bit
            use.of[n] = unwrap!(r)
            use.at[n] = i as u32
            n += 1
            var u = self._void_use_of(unwrap!(r), i)
            for var j: usize = 0; j < self._void_uses[u].passed.of.size(); ++j {
                use.of.push(self._void_uses[u].passed.of[j])
                use.at.push(self._void_uses[u].passed.at[j])
            }

            var ps = self._partials_at(unwrap!(r), i)
            for var j: usize = 0; j < ps.of.size(); ++j {
                use.of.push(ps.of[j])
                use.at.push(ps.at[j])
            }
        }

        var grew = true
        while grew {
            grew = false
            for var k: usize = 0; k < n; ++k {
                var *r  = use.of[k]
                var key = r as usize as u64
                if isa_and_present<EnumDecl>(r)
                    || self._void_forms.contains(key)
                    || !self._needs_void_form(
                        self._void_use_of(r, use.at[k] as usize),
                    ) {
                    continue
                }

                self._void_forms[key] = bits[key]
                grew                  = true
            }
        }
    }

    /// The use _void_uses[u] of a parameter at the unit class needs a void
    /// form of its generic, as far as _void_forms is filled.
    priv fn _needs_void_form(self, u: usize) -> bool {
        if self._void_uses[u].points {
            return true
        }

        for var j: usize = 0; j < self._void_uses[u].passed.of.size(); ++j {
            var *g = self._void_uses[u].passed.of[j]
            if !self.void_param_holds(
                g,
                self._void_uses[u].passed.at[j] as usize,
            )
                || (isa_and_present<FunctionDecl>(g)
                    && self._void_forms.contains(g as usize as u64)) {
                return true
            }
        }

        return false
    }

    /// `write` what is `f`'s, a member of `owner` or a function or a record of
    /// its own (each may be null), in each of its forms: the first form of
    /// every generic around and at it, then the void forms, each combination
    /// once. A form already open stays so.
    fn each_form(self, owner: *Decl?, f: *Decl?, write: fn()) {
        self._fill_void_forms()
        if self._void_forms.empty() {
            write()
            return
        }

        var ds: [*Decl]
        if owner != &null {
            ds = self.owner_chain(unwrap!(owner))
        }

        if f != &null {
            ds.push(unwrap!(Speller::rep(f)))
        }

        self._each_form_from(ds, 0, &write)
    }

    /// each_form over `ds` from `i` on, those before it chosen.
    priv fn _each_form_from(self, const ds: [*Decl], i: usize, write: *(fn())) {
        if i == ds.size() {
            (*write)()
            return
        }

        self._each_form_from(ds, i + 1, write)
        var bits = self.void_form_bits(ds[i])
        // each nonempty subset of `bits`
        for var m = bits; m != 0; m = (m - 1) & bits {
            self._void_open.push(VoidForm { of: ds[i], at: m })
            self._each_form_from(ds, i + 1, write)
            self._void_open.pop()
        }
    }

    /// The parameters of `d` that are the unit class in the void form of it
    /// that is being spelled; 0 outside one.
    fn in_void_form(self, d: *Decl?) -> u64 {
        var *r? = if (self._void_open.size() > 0) => (Speller::rep(d)) else => &null
        for var i: usize = 0; r != &null && i < self._void_open.size(); ++i {
            if self._void_open[i].of == r {
                return self._void_open[i].at
            }
        }

        return 0
    }

    /// `g` is the unit class in a void form being spelled.
    priv fn _is_open_void(self, g: *GenericParamType) -> bool {
        if g->is_pack || self._void_open.size() == 0 {
            return false
        }

        var *o? = Speller::rep(g->owner)
        for var i: usize = 0; i < self._void_open.size(); ++i {
            var *d    = self._void_open[i].of
            var *ext? = decl_extension_of(d)
            var at    = g->param_index as usize
            if ext != &null && d == o {
                at += decl_generic_params(ext).size()
            }

            if d == o || (ext != &null && Speller::rep(ext) == o) {
                return (self._void_open[i].at & ((1 as u64) << (at as u64))) != 0
            }
        }

        return false
    }

    /// `g`, as anything but an object, where it is C++'s `void`: an
    /// instance's (`subst`) unit, or a void form's. Qualified as `quals` and
    /// the argument say; "" where T is its own spelling.
    fn void_form_param(self, g: *GenericParamType, quals: u8, subst: *InstanceEntry?) -> string {
        if self.void_names_off {
            return ""
        }

        var *t? = self.subst_for(g, subst)
        if t != &null && !g->is_pack && Speller::is_unit(t) {
            return Speller::quals_prefix(quals | canon_quals(unwrap!(t)->canonical)) + "void"
        }

        return if (t == &null && self._is_open_void(g)) => (Speller::quals_prefix(
                   quals,
               ) + "void")
               else => ""
    }

    /// The object type a read through the pointer `t` needs in a void form
    /// that spells `t` `void*`; "" for every other pointer, which has it.
    fn void_form_object(self, t: *Type?) -> string {
        if self._void_open.size() == 0 || t == &null || t->canonical == &null {
            return ""
        }

        var *p? = dyn_cast_if_present<PointerType>(
            canon_unqual(peel_ref(canon_unqual(t->canonical))),
        )

        if p == &null {
            return ""
        }

        var *g? = dyn_cast_if_present<GenericParamType>(
            canon_unqual(p->pointee->canonical),
        )

        if g == &null || !self._is_open_void(unwrap!(g)) {
            return ""
        }

        return Speller::quals_prefix(canon_quals(p->pointee->canonical)) + self._gparam(
            unwrap!(g),
            &null,
        )
    }

    /// Template `d`'s requires-clause, `req`, in its void form: the
    /// instances where exactly that form's parameters are the unit class.
    fn void_form_requires(self, d: *Decl?, const req: string) -> string {
        var open = self.in_void_form(d)
        if open == 0 {
            return req.copy()
        }

        var gps  = Speller::template_params(d)
        var bits = self.void_form_bits(d)
        var c    = ""
        for var i: usize = 0; i < gps.size(); ++i {
            var bit = (1 as u64) << (i as u64)
            if (bits & bit) == 0 {
                continue
            }

            c += if (c.size() == 0) => ("") else => " && "
            c += if ((open & bit) != 0) => ("") else => "!"
            c += "__is_same(__remove_cv(" + self.tparam_name(
                gps[i],
                d,
            ) + "), " + Speller::unit_spelling() + ")"
        }

        var head = " requires "
        var s    = head.copy() + "(" + c + ")"
        return if (req.size() > 0) => (s + " && " + req[head.size()..req.size()].copy()) else => s
    }

    /// What the name of `f` ends in where the parameters `at` are the unit
    /// class: a function's void form has a name of its own (the file header).
    priv fn _form_name(self, f: *Decl?, at: u64) -> string {
        var *fd? = dyn_cast_if_present<FunctionDecl>(f)
        if at == 0
            || fd == &null
            || unwrap!(fd)->is_operator
            || decl_is_ctor(fd, self._cg->ctx) {
            return ""
        }

        return LowerTargets::void_form_suffix(at)
    }

    /// What `f`'s name ends in in the form of it that is being spelled.
    fn form_name(self, f: *Decl?) -> string {
        return self._form_name(f, self.in_void_form(f))
    }

    /// `f`'s name where it is declared or defined.
    fn decl_leaf(self, f: *Decl?) -> string {
        return self.leaf(f) + self.form_name(f)
    }

    /// What follows the name of `of` ahead of its arguments `args`
    /// (_form_name).
    priv fn _form_tag(self, const args: [*Type], of: *Decl?) -> string {
        var bits = self.void_form_bits(of)
        var at   = 0 as u64
        for var i: usize = 0; bits != 0 && i < args.size() && i < (64 as usize); ++i {
            var *g? = dyn_cast_if_present<GenericParamType>(
                canon_unqual(args[i]->canonical),
            )

            var unit = Speller::is_unit(args[i]) || (g != &null && self._is_open_void(unwrap!(g)))
            if unit {
                at = at | (bits & ((1 as u64) << (i as u64)))
            }
        }

        return self._form_name(of, at)
    }

    /// The instance `e`'s `<...>`, to follow its primary's name (args_of).
    fn instance_args(self, e: *InstanceEntry?) -> string {
        return self.args_of(unwrap!(e)->args, unwrap!(e)->primary)
    }

    /// `<...>` of `args`, arguments of the generic `of`, to follow its name:
    /// behind the rest of the name where they pick a void form of a function.
    fn args_of(self, const args: [*Type], of: *Decl?) -> string {
        return self._form_tag(args, of) + self.args_str(
            args,
            &null,
            &null,
            false,
            Speller::pack_start(of),
            of,
        )
    }
}
