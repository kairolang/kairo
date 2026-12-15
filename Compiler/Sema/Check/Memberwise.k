/// --- The Kairo Project ---------------------- Sema/Check/Memberwise.k --- ///
///
/// The members `impl Eq`, `impl Hash` and `impl Ord` in a struct's head had
/// the parser write from its fields (DeclParse::_memberwise_members): which
/// of them stand.
///
///   \detail
///     A member is the parser's when its name or operator token carries the
///     range of one of the struct's `impl` edges; no written token can.
///
///     A member of the same name an `extend` of the struct writes wins: the
///     memberwise one is dropped (poisoned), silently, so no call or
///     conformance sees two.
///
///     `==`, `hash` and `<=>` must agree (a == b gives equal hashes and
///     `<=>` Equal), and a written `==` or `<=>` may read fewer fields. So
///     a memberwise member still standing beside a written `==` or `<=>` of
///     another kind, in the body or an `extend`, is SC399E at the `impl`,
///     with a note at the written one.
///
///     Every field's type must implement the edge's interface, as the
///     member calls the field's own `==`, `hash` or `<=>`. A field that
///     does not is SC398E at the field with a note at the `impl`, once per
///     field and edge, and the members of that edge lose their bodies: the
///     declaration stays, so the conformance holds and a struct holding
///     this one reports nothing more, and the body is never typed, so its
///     own error is not reported a second time. A pointer has `hash` only
///     through the conformance (its address), never as a member the body
///     can call: SC398E as well. A field whose type depends on a generic
///     parameter is left to the body, checked against the parameter's
///     bounds like any generic body.
///
///   Phase: T, after TypeResolve and before ChainBinding, which binds the
///   member steps of the bodies (a field's `hash`).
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

import AST::Context::InstantiationRegistry::ConformanceRow
import AST::DeclFacts::{
    dc_of,
    decl_is_imported,
}
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    dyn_cast,
    isa,
}
import AST::Node::Declarations::{
    FFIBlockDecl,
    FnBodyKind,
    FunctionDecl,
    InheritEdge,
    StructDecl,
}
import AST::Node::Program::TopLevelKind
import AST::OperatorFacts::OperatorFacts
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::Conformance::ConformanceChecking
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

pub class MemberwiseCheck {
    pub var  sc:  *SemaContext
    priv var _ml: MemberLookup
    priv var _tu: TypeUtil

    fn MemberwiseCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._ml = MemberLookup(sc)
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        var *items = &unwrap!(tu->program)->items
        for var i: usize = 0; i < items->size(); ++i {
            var item = *items->get(i)
            if item.kind == TopLevelKind::Decl {
                self._walk(item.as_decl())
            }
        }
    }

    /// Declaration scopes only: a struct local to a function body has no
    /// `extend`, and its fields' errors come from typing the body.
    priv fn _walk(self, d: *Decl?) {
        if d == &null || d->is_poisoned() {
            return
        }

        var *fb? = dyn_cast<FFIBlockDecl>(d)
        if fb != &null {
            for var i: usize = 0; i < fb->body.size(); ++i {
                self._walk(fb->body[i])
            }

            return
        }

        var *sd? = dyn_cast<StructDecl>(d)
        if sd != &null && !decl_is_imported(sd) {
            self._check(unwrap!(sd))
        }

        var *dc? = dc_of(d)
        if dc == &null || isa<FunctionDecl>(d) {
            return
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            self._walk(*dc->dc_decls.get(i))
        }
    }

    priv fn _check(self, sd: *StructDecl) {
        var dropped = false
        for var e: usize = 0; e < sd->implements.size(); ++e {
            var *edge                 = sd->implements.get(e)
            var mine: [*FunctionDecl]
            for var i: usize = 0; i < sd->methods.size(); ++i {
                var *m = sd->methods[i]
                if !is_null_addr(m) && !m->is_poisoned() && _token_range(m) == edge->range {
                    if self._written_beside(sd, m) {
                        m->poison()
                        dropped = true
                    } else {
                        mine.push(m)
                    }
                }
            }

            if mine.size() == 0 || edge->base->canonical == &null {
                continue
            }

            if !self._fields_have(sd, edge, &mine) {
                for var i: usize = 0; i < mine.size(); ++i {
                    mine[i]->body_kind  = FnBodyKind::None
                    mine[i]->body_block = &null
                }
            }
        }

        self._check_agree(sd)

        if !dropped {
            return
        }

        // Out of the struct too: lowering and codegen walk its members
        // whatever lookup skips.
        var kept: [*FunctionDecl]
        for var i: usize = 0; i < sd->methods.size(); ++i {
            if !sd->methods[i]->is_poisoned() {
                kept.push(sd->methods[i])
            }
        }

        if kept.size() == 0 {
            sd->methods.from_buf(&null, 0, self.sc->ctx)
            return
        }

        sd->methods.from_buf(
            unsafe (unwrap!(kept.c_ptr_mutable()) as unsafe *(*FunctionDecl)),
            kept.size(),
            self.sc->ctx,
        )
    }

    /// An `extend` of `sd` writes a member `m` would be: an operator of the
    /// same kind, or a function of the same name.
    priv fn _written_beside(self, sd: *StructDecl, m: *FunctionDecl) -> bool {
        var k                    = OperatorFacts::single_kind(m)
        var name                 = self._tu.decl_name(m)
        var fs:  [*FunctionDecl]
        self._extension_methods(sd, &fs)
        for var j: usize = 0; j < fs.size(); ++j {
            var *f = fs[j]
            if f->is_operator != m->is_operator {
                continue
            }

            var same = if (m->is_operator) => (OperatorFacts::single_kind(f) == k)
                       else => self._tu.decl_name(f) == name
            if same {
                return true
            }
        }

        return false
    }

    /// The live methods every `extend` of `sd` writes.
    priv fn _extension_methods(self, sd: *StructDecl, @inout out: [*FunctionDecl]) {
        var        *pat? = NameLookup::representative(self._tu.pattern_of(sd))
        var unsafe *exts = self._ml.extensions_of_decl(pat)
        if exts == &null {
            return
        }

        for var i: usize = 0; i < exts->size(); ++i {
            var *x = (*exts)[i]
            for var j: usize = 0; j < x->methods.size(); ++j {
                var *f = x->methods[j]
                if !is_null_addr(f) && !f->is_poisoned() {
                    out.push(f)
                }
            }
        }
    }

    /// `m` is a member the parser wrote for one of `sd`'s `impl` edges: that
    /// edge, else null.
    priv fn _memberwise_edge(self, sd: *StructDecl, m: *FunctionDecl) -> *InheritEdge? {
        var at = _token_range(m)
        for var e: usize = 0; e < sd->implements.size(); ++e {
            var *edge = sd->implements.get(e)
            if at == edge->range {
                return edge
            }
        }

        return &null
    }

    /// SC399E for each memberwise member of `sd` still standing while `sd`
    /// writes its own `==` or `<=>`, in its body or an `extend`: the written
    /// one may read fewer fields, and a map needs `==` and `hash` to agree,
    /// a sort `<=>` and `==`.
    priv fn _check_agree(self, sd: *StructDecl) {
        var written: *FunctionDecl?  = null
        var cands:   [*FunctionDecl]
        for var i: usize = 0; i < sd->methods.size(); ++i {
            var *m = sd->methods[i]
            if !is_null_addr(m) && !m->is_poisoned() && self._memberwise_edge(sd, m) == &null {
                cands.push(m)
            }
        }

        self._extension_methods(sd, &cands)
        for var i: usize = 0; i < cands.size() && written == &null; ++i {
            var k = OperatorFacts::single_kind(cands[i])
            if cands[i]->is_operator
                && (k == TokenKind::OpEqualEqual || k == TokenKind::OpLessEqualGreater) {
                written = cands[i]
            }
        }

        if written == &null {
            return
        }

        var *w    = unwrap!(written)
        var wk    = OperatorFacts::single_kind(w)
        var wwhat = if (wk == TokenKind::OpEqualEqual) => ("'op =='") else => "'op <=>'"
        var sname = self.sc->ctx->get_spelling(sd->name)
        for var i: usize = 0; i < sd->methods.size(); ++i {
            var *m = sd->methods[i]
            if is_null_addr(m) || m->is_poisoned() {
                continue
            }

            var *edge? = self._memberwise_edge(sd, m)
            if edge == &null || (m->is_operator && OperatorFacts::single_kind(m) == wk) {
                continue
            }

            var what = "'hash'"
            if m->is_operator {
                what = if (OperatorFacts::single_kind(m) == TokenKind::OpEqualEqual) => ("'op =='")
                       else => "'op <=>'"
            }

            var iface = "the interface"
            if edge->base->canonical != &null {
                iface = self._tu.str(canon_unqual(edge->base->canonical))
            }

            var b = self.sc->diag->report(
                DiagID::SC399E,
                edge->range.start,
                f"'impl {iface}' would write {what} from every field of '{sname}', which disagrees with the {wwhat} '{sname}' writes",
            )

            b.first(edge->range)
            var wat = _token_range(w)
            if !wat.is_valid() {
                wat = w->range
            }

            b.note(
                DiagCode(DiagID::SC399N),
                wat.start,
                f"'{sname}' writes its own {wwhat} here; write {what} from the same fields it reads",
            )->child_first(wat)
            b.emit()
        }
    }

    /// Every stored field of `sd` has what the members `mine` of `edge` call on
    /// it; SC398E for each that does not. False when one did not.
    priv fn _fields_have(self,
                         sd:   *StructDecl,
                         edge: *InheritEdge,
                         mine: *[*FunctionDecl]) -> bool {
        var *iface? = canon_unqual(edge->base->canonical)
        if iface == &null {
            return true
        }

        // Named by the member a field fails: `hash` before the rest, as
        // Hash's `==` calls nothing a conforming field lacks.
        var hash = false
        var what = "'op =='"
        for var i: usize = 0; i < mine->size(); ++i {
            if !(*mine)[i]->is_operator {
                hash = true
                what = "'hash'"
            } else if !hash
                && OperatorFacts::single_kind((*mine)[i]) == TokenKind::OpLessEqualGreater {
                what = "'op <=>'"
            }
        }

        var ok = true
        var cc = ConformanceChecking(self.sc)
        for var i: usize = 0; i < sd->fields.size(); ++i {
            var *f = sd->fields[i]
            if is_null_addr(f) || f->is_static() || f->type_ == &null || unwrap!(f->type_)->canonical == &null {
                continue
            }

            var *ft? = canon_unqual(unwrap!(f->type_)->canonical)
            if ft == &null || ft->is_dependent() {
                continue
            }

            var why = ""
            if hash && self._tu.pointee(ft) != &null {
                why = f"'{self._tu.str(ft)}' is a pointer, which is hashed by its address only through 'Hash', never by a member call"
            } else {
                var *row? = cc.conforms(ft, iface)
                if row != &null && unwrap!(row)->ok {
                    continue
                }

                why = f"'{self._tu.str(ft)}' does not implement '{self._tu.str(iface)}'"
            }

            ok = false
            var fname = self.sc->ctx->get_spelling(f->name)
            var sname = self.sc->ctx->get_spelling(sd->name)
            var at    = unwrap!(f->type_)->range
            if !at.is_valid() {
                at = f->name.range
            }

            var b = self.sc->diag->report(
                DiagID::SC398E,
                at.start,
                f"field '{fname}' of '{sname}' has no {what}: {why}",
            )

            b.first(at)
            b.note(
                DiagCode(DiagID::SC398N),
                edge->range.start,
                f"'impl {self._tu.str(iface)}' asks for {what} written from every field of '{sname}'; one written for '{sname}' replaces it",
            )->child_first(edge->range)
            b.emit()
        }

        return ok
    }
}

/// The token a memberwise member's name sits on: its operator's for an
/// operator, else its name's (DeclParse::_memberwise_parse sets both to
/// the `impl` edge's range).
priv fn _token_range(m: *FunctionDecl) -> SourceRange {
    if m->is_operator {
        if m->op_token.size() == 0 {
            return SourceRange::invalid()
        }

        return m->op_token[0].range
    }

    return m->name.range
}
