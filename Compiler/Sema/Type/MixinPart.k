/// --- The Kairo Project ----------------------- Sema/Type/MixinPart.k --- ///
///
/// Which mixin bases an object holds that are not part of the class they
/// were made for.
///
///   \detail
///     `class Q derives K<Q>` hands itself to its base, and `&self as *X`
///     in `K<X>` (X `derives K<X>`) takes a `*K<Q>` for a pointer into a Q.
///     So where Q, a class an argument of `K<Q>` names, derives that very
///     `K<Q>`, a `K<Q>` is PART OF Q: an object may hold one only inside
///     a Q. A class with a `K<Q>` among its bases and no Q between is one
///     that has a LOOSE part:
///
///         K<Q>                                       loose: K<Q> of Q
///         class Mid derives K<Q>; Q derives Mid      Mid: loose, Q: none
///         class <T> Rav derives K<T>; Q derives Rav<Q>
///                                                    Rav<Q>: loose (as a
///                                                    Rav<Q> and as a K<Q>)
///         class R derives Q                          none
///         class W derives K<Q>, W no Q               the class is wrong
///
///     The last is wrong in every object, so it belongs to the class (WRONG
///     parts, wrong_bases) and is left out of what its objects hold. A class
///     Q derives, as Mid, is right where a Q holds it, so each object of
///     Mid itself is asked.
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

import AST::DeclFacts::decl_in_generic_owner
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
import AST::Node::Declarations::ClassDecl
import AST::Node::Types::{
    FixedArrayType,
    NullableType,
    PointerType,
}
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Support::Tuning::DERIVES_WALK_DEPTH_MAX

/// `type_`, an instance of `base` whose argument `arg` names `whole`, a
/// class that derives it.
pub class MixinPart {
    pub var base:  *Decl ///< representative of the pattern.
    pub var arg:   u32
    pub var type_: *Type
    pub var whole: *Type

    pub fn MixinPart(self, base: *Decl, arg: u32, type_: *Type, whole: *Type) {
        self.base  = base
        self.arg   = arg
        self.type_ = type_
        self.whole = whole
    }
}

pub class MixinParts {
    priv var _tu:    TypeUtil
    priv var _subst: Substitution
    /// _parts_of of each class asked, by its canonical's address.
    priv var _memo: llvm::DenseMap<u64, [MixinPart]>

    pub fn MixinParts(self, sc: *SemaContext) {
        self._tu    = TypeUtil(sc)
        self._subst = Substitution(sc)
    }

    /// The loose parts of a value of concrete type `t`, appended to `out`:
    /// its own, or those of what it holds by value and no declaration of
    /// its own shows (an array's or a container's elements, a tuple's, a
    /// `T?`'s payload). A field is asked at its declaration.
    pub fn held_in(self, t: *Type?, out: *[MixinPart]) {
        var *c? = canon_unqual(self._tu.strip_nullables(t))
        if c == &null {
            return
        }

        if isa<FixedArrayType>(c) {
            self.held_in(cast<FixedArrayType>(unwrap!(c))->element, out)
            return
        }

        if self._tu.is_tuple(c)
            || self._tu.is_vector_like(c)
            || self._tu.is_set_like(c)
            || self._tu.is_map_like(c) {
            var args = self._tu.record_args(c)
            for var i: usize = 0; i < args.size(); ++i {
                self.held_in(args[i], out)
            }

            return
        }

        self._split(unwrap!(c), false, out)
    }

    /// The wrong parts of class type `c`, appended to `out`: none for an
    /// instance, whose class was written for other arguments too.
    pub fn wrong_bases(self, c: *Type, out: *[MixinPart]) {
        self._split(c, true, out)
    }

    /// The parts of `c` that are wrong in it, or the others.
    priv fn _split(self, c: *Type, wrong: bool, out: *[MixinPart]) {
        var ps = self._parts_of(c, 0)
        for var i: usize = 0; i < ps.size(); ++i {
            if self._wrong_in(c, &ps[i]) == wrong {
                out->push(ps[i])
            }
        }
    }

    /// `p` is in every object of class `c` and never part of a `p.whole`:
    /// `c` is written once, and no `p.whole` derives it.
    priv fn _wrong_in(self, c: *Type, p: *MixinPart) -> bool {
        return self._tu.record_args(c).size() == 0
            && !decl_in_generic_owner(self._tu.record_decl(c))
            && !self._subst.derives_from(p->whole, c)
    }

    /// The parts of an object of class `c` that no `whole` in it contains:
    /// `c` itself, and those of its bases but for the ones a base has wrong,
    /// which that base reports.
    priv fn _parts_of(self, c: *Type, depth: u32) -> [MixinPart] {
        var out: [MixinPart]
        var *r?              = dyn_cast_if_present<RecordType>(canon_unqual(c))
        if r == &null
            || depth > DERIVES_WALK_DEPTH_MAX
            || r->is_dependent()
            || !isa_and_present<ClassDecl>(r->decl) {
            return out
        }

        var key = unwrap!(r) as usize as u64
        var it  = self._memo.find(key)
        if it != self._memo.end() {
            return it->second.copy()
        }

        // against a class among its own bases, an error of its own
        self._memo[key] = out.copy()
        var *base? = NameLookup::representative(self._tu.pattern_of(r->decl))
        for var i: usize = 0; base != &null && i < r->args.size(); ++i {
            var named: [*Type]
            MixinParts::_classes_in(r->args[i], &named)
            for var k: usize = 0; k < named.size(); ++k {
                if canon_unqual(named[k]) != canon_unqual(c)
                    && self._subst.derives_from(named[k], c) {
                    out.push(MixinPart(unwrap!(base), i as u32, c, named[k]))
                }
            }
        }

        var bases = self._subst.direct_bases(c)
        for var i: usize = 0; i < bases.size(); ++i {
            var ps = self._parts_of(bases[i], depth + 1)
            for var k: usize = 0; k < ps.size(); ++k {
                if canon_unqual(ps[k].whole) != canon_unqual(c)
                    && !self._wrong_in(bases[i], &ps[k]) {
                    out.push(ps[k])
                }
            }
        }

        self._memo[key] = out.copy()
        return out
    }

    /// Tells the registry (note_mixin) when an argument of a base of `n`
    /// names a class, as in `class Q derives K<Q>`: a MixinPart's `whole`
    /// comes from such a base, its own or one of a class it derives
    pub static fn note_class(sc: *SemaContext, n: *ClassDecl) {
        var named: [*Type]
        for var i: usize = 0; i < n->derives_list.size(); ++i {
            var *e = n->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) {
                continue
            }

            var *r? = dyn_cast_if_present<RecordType>(
                canon_unqual(e->base->canonical),
            )

            for var k: usize = 0; r != &null && k < r->args.size(); ++k {
                MixinParts::_classes_in(r->args[k], &named)
            }
        }

        if !named.is_empty() {
            sc->instances->note_mixin()
        }
    }

    /// The class types `t` names, where a cast's source may name its target
    /// (GenericBodyUse's `mentions`): `Q`, `*Q`, `Q?`, `[Q; N]`, `N<Q>`.
    priv static fn _classes_in(t: *Type?, out: *[*Type]) {
        var *c? = canon_unqual(t)
        if c == &null {
            return
        }

        if isa<PointerType>(c) {
            MixinParts::_classes_in(cast<PointerType>(unwrap!(c))->pointee, out)
        } else if isa<NullableType>(c) {
            MixinParts::_classes_in(cast<NullableType>(unwrap!(c))->inner, out)
        } else if isa<FixedArrayType>(c) {
            MixinParts::_classes_in(cast<FixedArrayType>(unwrap!(c))->element, out)
        } else if isa<RecordType>(c) {
            var *r = cast<RecordType>(unwrap!(c))
            if isa_and_present<ClassDecl>(r->decl) {
                out->push(unwrap!(c))
            }

            for var i: usize = 0; i < r->args.size(); ++i {
                MixinParts::_classes_in(r->args[i], out)
            }
        }
    }
}
