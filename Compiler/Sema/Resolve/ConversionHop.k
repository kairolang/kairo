/// --- The Kairo Project ------------------ Sema/Resolve/ConversionHop.k --- ///
///
/// A member a type lacks, found on the type one of its `@implicit
/// op as` conversions yields.
///
///   \detail
///       class <T> Buf {
///           @implicit fn op as (const self) -> View<const T>
///           @implicit fn op as (self) -> View<T>
///       }
///       b.windows(2)      ->  (b as View<T>).windows(2)
///
///     Asked only after member lookup on the receiver's own type found
///     nothing: the type's members, its extensions' and its bases' always
///     win. The search is one hop. The name is looked up on each
///     conversion's result with the ordinary member lookup, which converts
///     nothing, so `A -> B -> C` never chains.
///
///     Which conversion:
///       1. Only a conversion whose result has a member of the name, all of
///          them functions, is a candidate. A field is not reached: the
///          conversion yields a temporary, and a place in it is no place
///          in the receiver.
///       2. A const receiver uses a `const self` conversion only.
///       3. A mutable receiver uses a `self` conversion when one is a
///          candidate, else a `const self` one. So `v.sort()` goes through
///          `-> View<T>`, and a read member only `View<const T>` has still
///          resolves.
///       4. Two candidates left in the tier that decides are an ambiguity
///          (R028E), naming both conversions.
///     The choice is by name, before the call's arguments are seen: the
///     overloads are the chosen result's alone.
///
///     A generic extension's `op as` is no candidate when its result names
///     the extension's parameters: what they are is Conversion's to bind,
///     at a site that has a target type to bind them against.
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

import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    decl_extension_of,
    decl_methods,
    scope_decls,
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
    dyn_cast,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::FunctionDecl
import AST::OperatorFacts::OperatorFacts
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::SemaContext::SemaContext
import Sema::Type::ArgumentDeduction::Deduction
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// The answer for one receiver type and one member name.
pub class ConversionHop {
    /// The conversion to apply and its result for this receiver; null when
    /// none is a candidate the receiver may use, or when two are (`other`).
    pub var conv:   *FunctionDecl? = null
    pub var target: *Type?         = null
    /// The two conversions of an ambiguity, with their results.
    pub var other:        *FunctionDecl? = null
    pub var other_target: *Type?         = null
    /// A `self` conversion whose result has the member, which the const
    /// receiver asked about cannot use.
    pub var blocked:        *FunctionDecl? = null
    pub var blocked_target: *Type?         = null
    /// Some conversion's result has the member, whatever the receiver's
    /// constness: the question is worth asking again once it is known.
    pub var any: bool = false
    /// The members of the name on `target`, in lookup order.
    pub var members: [*Decl]

    fn ConversionHop(self) { }

    pub fn ambiguous(const self) -> bool {
        return self.other != &null
    }

    /// `f` (an `op as`, or any method) takes a `const self`.
    pub static fn const_self(f: *FunctionDecl) -> bool {
        return f->is_const() || f->params.size() > 0 && f->params[0]->is_const
    }

    /// Searches the conversions of `ty`, a record's canonical with no cv,
    /// for one whose result has a member `name`. `recv_const` is the
    /// constness of the object the member is read from.
    pub static fn find(sc:         *SemaContext,
                       ml:         *MemberLookup,
                       ty:         *Type?,
                       recv_const: bool,
                       name:       DeclName) -> ConversionHop {
        var out = ConversionHop()
        if ty == &null || !isa<RecordType>(ty) {
            return out
        }

        var ops: [*Decl]
        ml->lookup(
            ty,
            DeclName::op_name(TokenKind::KwAs, TokenKind::TkUnknown),
            &ops,
        )

        var mut_ops:   [*FunctionDecl]
        var mut_tys:   [*Type]
        var const_ops: [*FunctionDecl]
        var const_tys: [*Type]
        for var i: usize = 0; i < ops.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>(ops[i])
            if f == &null || f->is_poisoned() || !OperatorFacts::is_implicit_conv(f) {
                continue
            }

            var *to? = ConversionHop::_result(sc, f, ty)
            if to == &null || to == ty {
                continue
            }

            var found: [*Decl]
            if !ml->lookup(to, name, &found) || !ConversionHop::_all_functions(&found) {
                continue
            }

            out.any = true
            if !ConversionHop::const_self(f) {
                if recv_const {
                    if out.blocked == &null {
                        out.blocked        = f
                        out.blocked_target = to
                    }

                    continue
                }

                mut_ops.push(f)
                mut_tys.push(to)
            } else {
                const_ops.push(f)
                const_tys.push(to)
            }
        }

        if mut_ops.size() > 0 {
            out._take(&mut_ops, &mut_tys)
        } else if const_ops.size() > 0 {
            out._take(&const_ops, &const_tys)
        }

        if out.conv != &null && out.other == &null {
            ml->lookup(out.target, name, &out.members)
        }

        return out
    }

    /// Every record of the build with an `@implicit op as` of its own, at
    /// file scope or in a module, as its Self (`Buf<T>`), in the graph's
    /// file order. An imported C++ file has none.
    pub static fn owners(sc: *SemaContext, out: *[*Type]) {
        if is_null_addr(sc->g) {
            return
        }

        var fids = sc->g->all_fids()
        for var i: usize = 0; i < fids.size(); ++i {
            var *ctx? = sc->g->get_context(fids[i])
            if ctx == &null || ctx->tu == &null || unwrap!(ctx->tu)->is_foreign {
                continue
            }

            var *tu            = unwrap!(ctx->tu)
            var decls: [*Decl]
            for var k: usize = 0; k < tu->dc_decls.size(); ++k {
                scope_decls(*tu->dc_decls.get(k), &decls)
            }

            for var k: usize = 0; k < decls.size(); ++k {
                var *self_ty? = ConversionHop::_conv_owner(decls[k])
                if self_ty != &null {
                    out->push(unwrap!(self_ty))
                }
            }
        }
    }

    /// The conversions a member call reaches `name` through when only the
    /// instance knows its receiver (a `: type` body, CallExpr::dep_ext):
    /// for each of `owners`, find's answer for a mutable receiver, then
    /// for a const one. Only a record's own conversion: the backend applies
    /// it as written, where an extension's is a static of its scope.
    pub static fn for_any_receiver(sc:     *SemaContext,
                                   ml:     *MemberLookup,
                                   owners: *[*Type],
                                   name:   DeclName,
                                   out:    *[*Decl]) {
        for var i: usize = 0; i < owners->size(); ++i {
            var muts  = ConversionHop::find(sc, ml, (*owners)[i], false, name)
            var konst = ConversionHop::find(sc, ml, (*owners)[i], true, name)
            if muts.conv != &null && !muts.ambiguous() && decl_extension_of(muts.conv) == &null {
                out->push(unwrap!(muts.conv))
            }

            if konst.conv != &null
                && konst.conv != muts.conv
                && !konst.ambiguous()
                && decl_extension_of(konst.conv) == &null {
                out->push(unwrap!(konst.conv))
            }
        }
    }

    /// `d`'s Self when it is a record that declares an `@implicit op as`
    /// itself, else null.
    priv static fn _conv_owner(d: *Decl) -> *Type? {
        var ms = decl_methods(d)
        for var i: usize = 0; i < ms.size(); ++i {
            var *f? = ms[i]
            if f != &null && !f->is_poisoned() && OperatorFacts::is_implicit_conv(f) {
                return ConversionHop::self_of(unwrap!(f))
            }
        }

        return &null
    }

    /// The record method `f` is a member of, as the Self its `self` has
    /// (`Buf<T>` in a generic one), cv dropped; null with no `self`.
    pub static fn self_of(f: *FunctionDecl) -> *Type? {
        for var j: usize = 0; j < f->params.size(); ++j {
            var *p? = f->params[j]
            if p != &null && p->is_self && p->type_ != &null {
                var *c? = canon_unqual(unwrap!(p->type_)->canonical)
                return if (isa_and_present<RecordType>(c)) => (c) else => (&null)
            }
        }

        return &null
    }

    /// The first of `ops` is the answer; a second makes it an ambiguity.
    priv fn _take(self, ops: *[*FunctionDecl], tys: *[*Type]) {
        self.conv   = (*ops)[0]
        self.target = (*tys)[0]
        if ops->size() > 1 {
            self.other        = (*ops)[1]
            self.other_target = (*tys)[1]
        }
    }

    /// What `f` yields for a source of type `ty`, cv dropped: a member's
    /// result read through the instance's arguments (`-> View<T>` on a
    /// `Buf<i32>` is `View<i32>`). Null when the result is not known here.
    priv static fn _result(sc: *SemaContext, f: *FunctionDecl, ty: *Type) -> *Type? {
        if f->return_type == &null || unwrap!(f->return_type)->canonical == &null {
            return &null
        }

        var *rt? = canon_unqual(unwrap!(f->return_type)->canonical)
        if decl_extension_of(f) != &null {
            return if (unwrap!(rt)->is_dependent()) => (&null) else => rt
        }

        var ded = Deduction(sc, &null)
        return canon_unqual(ded.member_through(ty, rt))
    }

    priv static fn _all_functions(ds: *[*Decl]) -> bool {
        for var i: usize = 0; i < ds->size(); ++i {
            if !isa<FunctionDecl>((*ds)[i]) {
                return false
            }
        }

        return ds->size() > 0
    }
}
