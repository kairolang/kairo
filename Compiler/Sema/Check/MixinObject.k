/// --- The Kairo Project --------------------- Sema/Check/MixinObject.k --- ///
///
/// A mixin base cast down to the class it was made for, and the objects that
/// are no part of that class.
///
///   \detail
///     In `class <X derives K<X>> K`, `&self as *X` needs no check (Cast.k,
///     rung 3b): the bound makes every X a K<X>, and this pass makes every
///     K<Q> of the program part of a Q. For a Q that derives `K<Q>`
///     (MixinPart) it is an error
///
///       in a class    `class W derives K<Q>` with W not among Q's bases:
///                     no object of W is right, so it is said once, at W
///       at an object  a value whose type is or holds a `K<Q>` outside a Q:
///                     a local, field, by-value parameter, return,
///                     temporary, element or copy (DestructibleCheck's walk)
///       at an         the same in a generic's body, where only the
///       instance      instance's arguments show it: at the instance's use,
///                     with its chain
///
///     Not an error: a chain of mixins, whatever derives Q, and a K none of
///     whose instances is cast down. The last is asked of the program, not
///     of K: the cast may be in a function or an extension of a file that
///     neither K nor the object knows. So casts and places are both the
///     registry's (MixinCast, MixinSite), and a place waits there for its
///     cast. An instance's body is walked with the file that made it live:
///     another may not see the extension an `eval if` in it asks about, and
///     both branches would be left out (untaken_branches). A program with
///     no class that names a class in a base's arguments, and no such cast,
///     walks none (has_mixins).
///
///     `X: type` is C++'s to check, and its casts are not recorded.
///
///   SC001E is the placeholder until the monthly sweep gives the error a code.
///
///   Phase: CHECKED, after PanicEffectChecking: Conformance has made this
///   TU's instances live and ClosureCaptures has said what a closure holds.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseSet.h"

import AST::Context::InstantiationRegistry::{
    InstanceEntry,
    MixinCast,
    MixinSite,
}
import AST::DeclFacts::decl_is_imported
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::Casting::isa_and_present
import AST::Node::Declarations::FunctionDecl
import AST::VisibilityFacts::decl_in_library
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Sema::Check::Conformance::ConformanceChecking
import Sema::Check::Destructible::{
    DestructibleCheck,
    MixinHeld,
}
import Sema::SemaContext::SemaContext
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::MixinPart::MixinParts
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr

pub class MixinObjectCheck {
    pub var  sc:     *SemaContext
    priv var _tu:    TypeUtil
    priv var _parts: MixinParts

    fn MixinObjectCheck(self, sc: *SemaContext) {
        self.sc     = sc
        self._tu    = TypeUtil(sc)
        self._parts = MixinParts(sc)
    }

    fn run(self) {
        var *reg = self.sc->instances
        var *tu? = self.sc->tu
        if is_null_addr(reg) || tu == &null || tu->program == &null {
            return
        }

        var held: [MixinHeld]
        DestructibleCheck(self.sc).mixin_objects(&self._parts, &held)
        self._file(&held, null, "")
        if !reg->has_mixins() {
            return
        }

        var cc = ConformanceChecking(self.sc)
        self._instances(&cc)
        var sites = reg->take_mixin_sites()
        for var i: usize = 0; i < sites.size(); ++i {
            if sites[i].told == 0 {
                self._report(&cc, &sites[i])
            }
        }

        reg->put_mixin_sites(sites)
    }

    /// The places of `held`, filed: `e` is the instance whose body they are
    /// in and `iname` its name, null and "" for this TU's own.
    priv fn _file(self, held: *[MixinHeld], e: *InstanceEntry?, const iname: string) {
        for var i: usize = 0; i < held->size(); ++i {
            var *h = &(*held)[i]
            var held_at = if (e != &null) => (f"in '{iname}', {h->what}") else => h->what.copy()
            var s = MixinSite()
            s.at    = h->at
            s.node  = h->node
            s.entry = e
            for var k: usize = 0; k < h->parts.size(); ++k {
                var *p    = &h->parts[k]
                var part  = self._tu.str(p->type_)
                var whole = self._tu.str(p->whole)
                s.bases.push(p->base)
                s.args.push(p->arg)
                s.msgs.push(
                    if (h->is_class) => (f"{held_at} derives a '{part}' that no '{whole}' contains")
                    else => f"{held_at}, and no '{whole}' contains this '{part}'",
                )

                s.parts.push(part)
                s.wholes.push(whole)
            }

            s.hint = if (h->is_class) => ("a class passes itself to such a base")
                     else => "hold the whole object, or a pointer to this part of one"
            self.sc->instances->add_mixin_site(s)
        }
    }

    /// Walks the body of every live instance not walked yet.
    priv fn _instances(self, cc: *ConformanceChecking) {
        var all: [*InstanceEntry]
        self.sc->instances->collect(&all)
        for var i: usize = 0; i < all.size(); ++i {
            var *e = all[i]
            // An explicit specialization's body is concrete: its TU's walk.
            if is_null_addr(e)
                || e->depth == 0
                || e->primary == &null
                || e->failed
                || e->is_explicit
                || e->dep_args {
                continue
            }

            if e->mixin_walks == 0 {
                if decl_is_imported(e->primary) || self._in_container(e) {
                    e->mixin_walks = u32::MAX
                    continue
                }

                var none: [*InstanceEntry]
                self._walk(cc, e, &none)
                e->mixin_walks = 1
            }

            // A member template's own arguments leave the receiver's open:
            // once more for each receiver.
            while true {
                var owners: [*InstanceEntry]
                var known:  [*InstanceEntry]
                if !self.sc->instances->owner_reach_of(
                    e,
                    (e->mixin_walks - 1) as usize,
                    &owners,
                    &known,
                ) {
                    break
                }

                self._walk(cc, e, &owners)
                e->mixin_walks += 1
            }
        }
    }

    priv fn _walk(self, cc: *ConformanceChecking, e: *InstanceEntry, owners: *[*InstanceEntry]) {
        var pattern_args: [*Type?]
        var *body?                 = cc->instance_body(e, &pattern_args)
        var d                      = Deduction(self.sc, &null)
        cc->bind_body(&d, e, body, pattern_args, false)
        for var i: usize = 0; i < owners->size(); ++i {
            var *o               = (*owners)[i]
            var oargs:  [*Type?]
            var *obody?          = cc->instance_body(o, &oargs)
            cc->bind_body(&d, o, obody, oargs, false)
        }

        var skip = llvm::DenseSet<u64>()
        cc->untaken_branches(body, &d, &skip)
        var held: [MixinHeld]
        DestructibleCheck(self.sc).instance_mixin_objects(
            body,
            &d,
            &self._parts,
            &held,
            &skip,
        )

        self._file(&held, e, cc->inst_name(e))
    }

    /// `e` is library code a builtin container's instance reached (`[T]`,
    /// `{T}`, `{K: V}`): the place that holds the container is asked for its
    /// elements (MixinParts::held_in), so the container's own fields would
    /// only say it again.
    priv fn _in_container(self, e: *InstanceEntry) -> bool {
        if !decl_in_library(e->primary) {
            return false
        }

        var at: *InstanceEntry? = e
        while at != &null {
            if at->decl != &null && !isa_and_present<FunctionDecl>(at->decl) {
                var *t? = self.sc->types->record(at->decl, unsafe &at->args)
                if self._tu.is_vector_like(t)
                    || self._tu.is_set_like(t)
                    || self._tu.is_map_like(t)
                    || self._tu.is_tuple(t) {
                    return true
                }
            }

            at = at->via
        }

        return false
    }

    /// The error at `s` for its first part a cast of the program takes for
    /// a whole; nothing when there is none.
    priv fn _report(self, cc: *ConformanceChecking, s: *MixinSite) {
        for var k: usize = 0; k < s->bases.size(); ++k {
            var c = MixinCast()
            if !self.sc->instances->mixin_cast_of(s->bases[k], s->args[k], &c) {
                continue
            }

            var *e? = s->entry
            var at  = if (e != &null) => (unwrap!(e)->use_at) else => s->at
            var b = self.sc->diag->report(
                DiagID::SC001E,
                at.start,
                s->msgs[k].copy(),
            )

            if e != &null {
                b.first(
                    at,
                    f"'{cc->inst_name(unwrap!(e))}' is instantiated here",
                )

                b.note(DiagCode(DiagID::I900N), s->at.start, s->hint)->child_first(
                    s->at,
                )
            } else {
                b.first(at, s->hint)
            }

            b.note(
                DiagCode(DiagID::I900N),
                c.at.start,
                f"'{c.from}' is cast to '{c.to}' here, which takes every '{s->parts[k]}' for part of a '{s->wholes[k]}'",
            )->child_first(c.at)

            if e != &null {
                cc->chain_notes(&b, unwrap!(e))
            }

            b.emit()
            s->told = c.node
            return
        }
    }
}
