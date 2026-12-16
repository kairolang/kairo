/// --- The Kairo Project -------------------- Sema/Resolve/NameLookup.k --- ///
///
/// THE shared lookup core. NameResolution (N) and TypeResolution
/// (T) both stand on these four primitives; neither pass owns
/// private lookup logic. A component on SemaContext, not a pass.
///
///   Import direction: this file imports AST only. SemaContext imports
///   this; passes reach it via sc->lookup. It must never import
///   SemaContext or any pass (cycle rule, see SemaContext.k).
///
///   Phase: LOWER (component; used from N onward)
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
ffi "c++" import "vector"

import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::ImportOverlay::ImportOverlay
import AST::Context::SymbolTable::{
    DeclName,
    DeclNameKind,
    OverloadCell,
    SymbolTable,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts
import AST::Node::Base::Decl
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    FunctionDecl,
    ImportDecl,
    InterfaceDecl,
    ModuleDecl,
    StructDecl,
    UnionDecl,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::OperatorFacts::op_decl_name
import Lexer::Immediate::ImmediateTable
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr
import Token::Token::Token

/// One place a file names a module by its full path without importing it
/// (`std::io` of `std::io::println`), for the lint at the end of T
/// (ImportResolution::report_qualified_uses).
pub struct QualifiedUse {
    var origin: *ImportDecl? = null ///< the walk's import of the module (qualified_path)
    var at:     SourceRange         ///< the module path as written
    /// What the import's fix-it deletes to shorten this use (`std::` of
    /// `std::io`); invalid when the path is one name, or when the shorter
    /// spelling would mean something else here.
    var cut: SourceRange
}

/// One lookup's outcome: the frozen cell + where it was found.
/// Ephemeral by law (see file header).
pub class SemaLookupResult {
    pub var cell:        *OverloadCell? = null  ///< null = not found.
    pub var found_in:    *DeclContext?  = null  ///< scope that answered.
    pub var via_overlay: bool           = false ///< true if the TU import overlay answered.
    /// The overlay that answered when via_overlay: the file's, or that of
    /// an import written in a block (TranslationUnit::block_overlay_at).
    pub var overlay: *ImportOverlay? = null

    static fn not_found() -> SemaLookupResult {
        var r = SemaLookupResult{}
        return r
    }

    fn found(self) -> bool {
        return self.cell != &null && self.cell->size() > 0
    }

    /// Exactly one candidate the common case, bind directly.
    fn single(self) -> bool {
        return self.found() && unwrap!(self.cell)->is_single()
    }

    fn overloaded(self) -> bool {
        return self.found() && unwrap!(self.cell)->is_overloaded()
    }

    fn first(self) -> *Decl? {
        if !self.found() {
            return &null
        }

        return unwrap!(self.cell)->get(0)
    }
}

/// The four lookup primitives over frozen dc_symbols + overlay.
///
///        1. in_context   : one scope, no walk.
///        2. unqualified  : DC parent chain, then TU import_overlay, miss.
///        3. context_of   : *Decl -> its owned *DeclContext (or null)
///                          the step that makes qualified lookup "the AST
///                          is the trie": a child scope is reached THROUGH
///                          its decl, there is no parallel tree.
///        4. qualified_step: resolve one `::` segment through a prior
///                          segment's decl. Callers loop this; per-segment
///                          resolved_decl slots on ChainType/ChainExpr are
///                          written by the PASS, not by this component.
///
///        NOT here by design: body-local scope stacks (N(b) owns its
///        lexical stack; locals are excluded from symbol tables), member
///        lookup through extensions (needs conformance folding sema
///        builds it on qualified_step later), and ADL (own algorithm,
///        arrives with operator resolution).
pub class NameLookup {
    pub var tu: *TranslationUnit?
    /// The raw SourceLocation of the spelled name a caller is resolving, or
    /// 0. Read only to log an overlay hit for --dump-import-uses: callers
    /// holding a token set it around their lookup, and a hit with 0 is a use
    /// no source text spells (the import lint must not try to rewrite it).
    pub var use_at: u32 = 0
    /// Every qualified_head N and T matched, in the order they bound them.
    pub var qualified_uses: [QualifiedUse]

    fn NameLookup(self) { }

    /// Wire to the TU under resolution. SemaContext calls this once.
    fn init(self, tu: *TranslationUnit?) {
        self.tu = tu
    }

    /// # Primitive 1: single scope

    fn in_context(self, dc: *DeclContext, name: DeclName) -> SemaLookupResult {
        return self.in_context(dc, name, "")
    }

    /// Look one name up in ONE scope, whichever TU that scope lives in.
    ///
    /// A DeclContext's table is keyed by ITS OWN TU's imms (hard invariant
    /// #2). Probing a foreign scope with THIS TU's imm index is not a miss:
    /// it is a silent WRONG answer whenever the two interners happen to agree
    /// on an index, which for two files of a few names each they routinely
    /// do. `spelling` is the escape hatch, exactly as in
    /// MemberLookup::in_scope: for a foreign scope the name is re-interned
    /// into that TU's imm space and probed there.
    ///
    /// The no-spelling overload above stays for same-TU callers. A caller
    /// that can reach a foreign scope (anything walking `::`) must pass
    /// the spelling.
    fn in_context(self,
                  dc:             *DeclContext?,
                  name:           DeclName,
                  const spelling: string) -> SemaLookupResult {
        if dc == &null {
            return SemaLookupResult::not_found()
        }

        var *cell? = self._probe(dc, name, spelling)
        if cell == &null {
            return SemaLookupResult::not_found()
        }

        var r = SemaLookupResult{}
        r.cell     = cell
        r.found_in = dc
        return r
    }

    /// The imm-translation half of in_context. Only IDENTIFIER payloads are
    /// per-TU: operator and ctor keys are built from TokenKinds, which are
    /// stable across the build.
    priv fn _probe(self,
                   dc:             *DeclContext,
                   name:           DeclName,
                   const spelling: string) -> *OverloadCell? {
        if name.kind != DeclNameKind::Identifier {
            return dc->lookup_symbol(name)
        }

        if spelling.size() == 0 {
            return dc->lookup_symbol(name)
        }

        var *other? = NameLookup::tu_of(dc)
        if other == &null {
            return dc->lookup_symbol(name)
        }

        if other == self.tu {
            return dc->lookup_symbol(name)
        }

        if self.tu == &null {
            return dc->lookup_symbol(name)
        }

        var *ctx = self.tu->ctx
        if is_null_addr(ctx) {
            return &null
        }

        if is_null_addr(ctx->tcm) {
            return &null
        }

        var *imms? = ctx->tcm->get_imm_table_for_fid(other->fid)
        if imms == &null {
            return &null
        }

        return SymbolTable::lookup_foreign(dc->dc_symbols, imms, spelling)
    }

    /// # Primitive 2: unqualified

    /// Compiler/Spec/Pipeline.md order: this DC's table, then the DC parent chain,
    /// then import_overlay at TU level, then miss. Executable scopes have
    /// no tables (dc_symbols null), so the walk skips them for free
    /// body locals are the caller's lexical stack, checked BEFORE calling
    /// this.
    fn unqualified(self, from: *DeclContext?, name: DeclName) -> SemaLookupResult {
        // The overlay of the TU the walk STARTED in, not the pass's TU. They
        // differ when T reads a node that lives in an imported file (alias body,
        // default on a primary): `name` is keyed by THAT file's imms and only
        // that file's overlay shares the key space. Probing self.tu's overlay
        // with a foreign imm is a silent wrong answer or a false miss (#2).
        var *home? = NameLookup::tu_of(from)
        if home == &null {
            home = self.tu
        }

        // An import written in a block holding the use is the innermost
        // scope a name can come from: it shadows the file's declarations
        // and imports. Only a use a caller placed (use_at) can be in one.
        if home != &null
            && self.use_at != 0
            && name.is_ident()
            && unwrap!(home)->block_overlays.size() > 0 {
            var *bo? = unwrap!(home)->block_overlay_at(name.payload, self.use_at)
            if bo != &null {
                var r = SemaLookupResult{}
                r.cell        = unwrap!(bo)->lookup_ident(name.payload)
                r.found_in    = home
                r.via_overlay = true
                r.overlay     = bo
                return r
            }
        }

        // A function specialization names nothing by itself: a call means its
        // primary, which this file may have from an import. A scope holding
        // nothing else answers only when no outer one has the name.
        var specs               = SemaLookupResult::not_found()
        var dc:   *DeclContext? = from
        while dc != &null {
            var r = self.in_context(dc, name)
            if r.found() {
                if !NameLookup::only_fn_specs(r.cell) {
                    return r
                }

                if !specs.found() {
                    specs = r
                }
            }

            // A module is its whole ring: a name declared in an earlier
            // `module Foo { }` block is in scope in a later one, exactly as
            // if both had been written as one block. Tried only on a miss,
            // so a name this block declares still wins and the common
            // (single-block) case costs one extra isa.
            var *owner? = dc->owner_decl()
            if owner != &null && isa<ModuleDecl>(owner) {
                var scopes: [*DeclContext]
                NameLookup::module_scopes(owner, &scopes)
                for var i: usize = 0; i < scopes.size(); ++i {
                    if scopes[i] == dc {
                        continue
                    }

                    var rr = self.in_context(scopes[i], name)
                    if rr.found() && !NameLookup::only_fn_specs(rr.cell) {
                        return rr
                    }
                }
            }

            dc = dc->dc_parent
        }

        if home != &null && home->import_overlay != &null && name.is_ident() {
            var *cell? = unwrap!(home->import_overlay)->lookup_ident(name.payload)
            if cell != &null {
                if unwrap!(home->import_overlay)->uses != &null {
                    unwrap!(unwrap!(home->import_overlay)->uses)->record(
                        name.payload,
                        self.use_at,
                    )
                }

                var r = SemaLookupResult{}
                r.cell        = cell
                r.found_in    = home
                r.via_overlay = true
                r.overlay     = home->import_overlay
                return r
            }
        }

        return specs
    }

    /// Every entry of `cell` is a function specialization.
    static fn only_fn_specs(cell: *OverloadCell?) -> bool {
        if cell == &null || cell->size() == 0 {
            return false
        }

        for var i: usize = 0; i < cell->size(); ++i {
            var *d? = cell->get(i)
            if d == &null || !isa<FunctionDecl>(d) || !cast<FunctionDecl>(d)->is_specialization() {
                return false
            }
        }

        return true
    }

    /// unqualified() for an identifier met while walking a body: `imm` in
    /// the walking TU's table `imms`, from scope `from`. `ool` is the
    /// scope an out-of-line definition was written in while its body is
    /// walked and its owning scope is another TU's, else null. Only a walk
    /// that STARTS in that foreign owning chain goes through
    /// unqualified_out_of_line; one that starts in a scope of `ool`'s own
    /// TU keys correctly as it is.
    fn unqualified_in_body(self,
                           from: *DeclContext?,
                           imm:  u32,
                           ool:  *DeclContext?,
                           imms: *ImmediateTable?) -> SemaLookupResult {
        var name = DeclName::ident(imm)
        if ool == &null || from == &null {
            return self.unqualified(from, name)
        }

        if NameLookup::tu_of(from) == NameLookup::tu_of(ool) {
            return self.unqualified(from, name)
        }

        var sp = if (imms != &null) => (imms->get_ident(imm)) else => ""
        return self.unqualified_out_of_line(from, name, sp, ool)
    }

    /// unqualified() for the body of an out-of-line definition whose OWNING
    /// scope lives in another TU: `fn S::g` in a Kairo file, S imported from
    /// a header. Two halves, in C++'s order for a member body:
    ///
    ///   1. the owning chain (the class, its enclosing namespaces), probed by
    ///      `spelling`: each of those tables is keyed by the HEADER TU's imms,
    ///      and this TU's imm there is a silent wrong answer (`other()` found
    ///      S's `f`). The walk stops before the header's FILE scope and never
    ///      reads its overlay: those are that file's names, not this one's.
    ///   2. on a miss, `lexical`, the scope the definition was WRITTEN in,
    ///      through plain unqualified(), which reaches this file's own scope
    ///      and overlay. Without it a free function beside the definition was
    ///      invisible from inside it.
    fn unqualified_out_of_line(self,
                               from:           *DeclContext,
                               name:           DeclName,
                               const spelling: string,
                               lexical:        *DeclContext) -> SemaLookupResult {
        var dc: *DeclContext? = from
        while dc != &null {
            if dc->dc_kind == DeclContextKind::TranslationUnit {
                break
            }

            var r = self.in_context(dc, name, spelling)
            if r.found() {
                return r
            }

            dc = dc->dc_parent
        }

        return self.unqualified(lexical, name)
    }

    /// # Primitive 3: decl -> owned scope

    /// The TranslationUnit a scope ultimately lives in, or null.
    pub static fn tu_of(dc: *DeclContext?) -> *TranslationUnit? {
        return DeclFacts::tu_of(dc)
    }

    /// The ASTContext a decl's NAMES live in, or null when it has no scope to
    /// walk up from.
    ///
    /// Names are interned PER FILE, so spelling a decl reached through an
    /// import with the importing TU's context yields the interner's fallback
    /// text ("$FALLBACK-MISSING-INTERN$ ...") rather than the name. Anything
    /// that renders a decl (a diagnostic, a dump) has to ask the decl
    /// where its names live first.
    pub static fn ctx_of(d: *Decl?) -> *ASTContext? {
        if d == &null {
            return &null
        }

        var *dc? = NameLookup::context_of(d)
        if dc == &null {
            if d->semantic_dc != &null {
                dc = d->semantic_dc
            } else if d->lexical_dc != &null {
                dc = d->lexical_dc
            }
        }

        var *tu? = NameLookup::tu_of(dc)
        if tu == &null {
            return &null
        }

        return tu->ctx
    }

    /// The scope a decl OWNS (its body), or null for non-scope-owning
    /// decls. Type aliases return null on purpose: alias expansion is
    /// TypeResolution's job; qualified lookup through an alias must go
    /// through T's expansion, not silently through here.
    pub static fn context_of(d: *Decl?) -> *DeclContext? {
        return DeclFacts::dc_of(d)
    }

    /// The canonical link of `d`'s redecl chain, or null when `d` is not a
    /// redeclarable kind.
    ///
    /// FunctionDecl is included: its chains are linked after T, on canonical
    /// signatures, so its canonical is not necessarily itself. A caller
    /// running BEFORE R (N(b), which runs before T) still sees each function
    /// as its own canonical, because that is what the chain says at that
    /// point.
    static fn chain_canonical(d: *Decl?) -> *Decl? {
        return DeclFacts::chain_canonical(d)
    }

    /// Every scope a module DENOTES: its own, plus every other reopening
    /// in its redeclaration ring. One `module Foo { }` block is one
    /// DeclContext with one table, and a module reopened N times is N of
    /// them naming ONE entity: the same shape as a C++ namespace opened
    /// N times, and the same shape ChainBinding's multi-scope Module
    /// anchor and TypeResolve's `mods` walk already handle for the
    /// cross-TU case (Compiler/Spec/Imports.md#overlays-and-visibility). Ring order is insertion order, so
    /// the first-written block answers first.
    ///
    /// Appends nothing for a non-module, so a caller can invoke it
    /// unconditionally on any scope's owner. A scope already in `out` is
    /// not appended again: two candidates of one ring (a cell holding both
    /// reopenings) would otherwise push the ring twice.
    static fn module_scopes(d: *Decl?, @inout out: [*DeclContext]) {
        if d == &null {
            return
        }

        if !isa<ModuleDecl>(d) {
            return
        }

        // The ring's links are distinct ModuleDecls, so their scopes are
        // distinct too: with nothing in out to dedupe against, append them
        // in ring order as they come. The links copy and the pointer set
        // below were the cost for a namespace reopened by every header.
        if out.size() == 0 {
            var head = cast<ModuleDecl>(d)->first_decl()
            var cur  = head
            while true {
                var dc: *DeclContext = unsafe (cur as *ModuleDecl)
                out.push(dc)
                cur = cur->next_in_chain()
                if cur == head {
                    break
                }
            }

            return
        }

        var links: [*Decl]
        NameLookup::collect_chain(d, &links)
        // A module reopened across hundreds of files has a ring that long,
        // and the linear out scan below made one call quadratic (and the
        // per-cell-entry callers cubic). Past a small ring, dedupe against a
        // pointer set seeded from out; the append order is unchanged.
        if links.size() > 16 {
            var have = llvm::DenseSet<u64>()
            for var j: usize = 0; j < out.size(); ++j {
                have.insert(out[j] as usize as u64)
            }

            for var i: usize = 0; i < links.size(); ++i {
                var *dc? = NameLookup::context_of(links[i])
                if dc == &null {
                    continue
                }

                var k = (dc as usize as u64)
                if have.contains(k) {
                    continue
                }

                have.insert(k)
                out.push(dc)
            }

            return
        }

        for var i: usize = 0; i < links.size(); ++i {
            var *dc? = NameLookup::context_of(links[i])
            if dc == &null {
                continue
            }

            var seen = false
            for var j: usize = 0; j < out.size(); ++j {
                if out[j] == dc {
                    seen = true
                    break
                }
            }

            if !seen {
                out.push(dc)
            }
        }
    }

    /// module_scopes for a caller that expands several candidates into one
    /// `out`, with the dedupe set kept across the calls. `have` holds the
    /// scopes in `out`, and a module's scope is in `out` only together with
    /// the rest of its ring: both hold when module scopes reach `out` only
    /// through here, so a candidate whose ring head is in `have` appends
    /// nothing and is skipped unwalked.
    ///
    /// A namespace every header reopens puts each of its blocks in one
    /// cell. module_scopes rebuilds its set from `out` on every call, which
    /// for such a cell is (blocks * scopes) probes per expansion; this is
    /// one probe per candidate and one per scope. Same scopes, same order.
    static fn module_scopes_once(d:           *Decl?,
                                 @inout have: llvm::DenseSet<u64>,
                                 @inout out:  [*DeclContext]) {
        if d == &null {
            return
        }

        if !isa<ModuleDecl>(d) {
            return
        }

        var head              = cast<ModuleDecl>(d)->first_decl()
        var hdc: *DeclContext = unsafe (head as *ModuleDecl)
        if have.contains(hdc as usize as u64) {
            return
        }

        var cur = head
        while true {
            var dc: *DeclContext = unsafe (cur as *ModuleDecl)
            if have.insert(dc as usize as u64).second {
                out.push(dc)
            }

            cur = cur->next_in_chain()
            if cur == head {
                break
            }
        }
    }

    /// Every link of `d`'s redeclaration ring, in insertion order, into
    /// `out`. One element (just `d`) for a non-redeclarable kind or an
    /// unlinked decl.
    ///
    /// The ring is not the cell. A cell holds what a SCOPE declares; a ring
    /// holds what one ENTITY was declared as, and they diverge wherever an
    /// out-of-line definition is involved: `fn C::bump` is in no symbol
    /// table, so a member with one in-class declaration and two out-of-line
    /// definitions is a cell of size 1 and a ring of size 3.
    ///
    /// Ring walks go through here: a link is never null and the ring always
    /// closes on its head (Redeclarable), so a caller iterates `out` and
    /// needs no step bound of its own. Appends; `out` is not cleared.
    pub static fn collect_chain(d: *Decl?, @inout out: [*Decl]) {
        if d == &null {
            return
        }

        if isa<ClassDecl>(d) {
            NameLookup::_ring<ClassDecl>(cast<ClassDecl>(d), &out)
        } else if isa<StructDecl>(d) {
            NameLookup::_ring<StructDecl>(cast<StructDecl>(d), &out)
        } else if isa<UnionDecl>(d) {
            NameLookup::_ring<UnionDecl>(cast<UnionDecl>(d), &out)
        } else if isa<InterfaceDecl>(d) {
            NameLookup::_ring<InterfaceDecl>(cast<InterfaceDecl>(d), &out)
        } else if isa<EnumDecl>(d) {
            NameLookup::_ring<EnumDecl>(cast<EnumDecl>(d), &out)
        } else if isa<ModuleDecl>(d) {
            NameLookup::_ring<ModuleDecl>(cast<ModuleDecl>(d), &out)
        } else if isa<FunctionDecl>(d) {
            NameLookup::_ring<FunctionDecl>(cast<FunctionDecl>(d), &out)
        } else {
            out.push(d)
        }
    }

    /// Walk one typed ring from first_decl() back to the head. Bounded by
    /// the ring, which Redeclarable guarantees is circular and finite.
    // TODO(DUCK-GENERIC): T uses first_decl. Stage 0 was duck-typed; bound it or keep `: type`.
    priv static fn <T: type> _ring(d: *T, @inout out: [*Decl]) {
        var head = d->first_decl()
        var cur  = head
        while true {
            out.push(cur)
            cur = cur->next_in_chain()
            if cur == head {
                break
            }
        }
    }

    /// `fn <T> Box<T>::get` (or `fn Box<T>::get`): a segment of the
    /// out-of-line qualifier carries generic args, so the signature and
    /// body see the type parameters of the scopes it names (N and T push
    /// them as for a member written in the class) and N(a) checks the args
    /// spell them. A plain `fn Box::get` does not.
    pub static fn names_owner_params(f: *FunctionDecl?) -> bool {
        if f == &null {
            return false
        }

        var *ce? = dyn_cast_if_present<ChainExpr>(f->qualifier)
        if ce == &null {
            return false
        }

        var *head? = dyn_cast_if_present<NamedIdentExpr>(ce->base)
        if head != &null && head->generic_args.size() > 0 {
            return true
        }

        for var i: usize = 0; i < ce->steps.size(); ++i {
            var *st = ce->steps.get(i)
            if st->generic_args.size() > 0 {
                return true
            }
        }

        return false
    }

    /// Whether `d` sees the type parameters of the scopes around its home,
    /// as a member written there does. Only an out-of-line definition can
    /// fail to: `fn <T> Box<T>::get` sees Box's `T` (names_owner_params),
    /// a plain `fn Box::get` does not, since the parameters are declared
    /// again after `fn`. The walk and every out-of-order entry
    /// (scope_owners, TypeResolution::_enter_scope) ask this, so a `T` in
    /// a plain definition is R021E whatever order resolves it.
    pub static fn sees_owner_params(d: *Decl?) -> bool {
        var *f? = dyn_cast_if_present<FunctionDecl>(d)
        if f == &null || !f->is_out_of_line() {
            return true
        }

        return NameLookup::names_owner_params(f)
    }

    /// The declarations owning the scopes from `home` out to the file or
    /// module, innermost first: every type, and every function a local
    /// scope sits in (Block and Lambda scopes are passed, not stopped at).
    /// These are the generic frames a declaration homed at `home` sees.
    /// True when `home` is inside a function.
    ///
    /// An out-of-line definition's own scope parents to the file it is
    /// written in; one that sees its home's parameters (sees_owner_params)
    /// goes on from its home, so a local declaration in
    /// `fn <T> Box<T>::get` sees Box's `T` out of order as the walk does.
    pub static fn scope_owners(home: *DeclContext?, out: *[*Decl]) -> bool {
        var local = false
        var *c?   = home
        while c != &null {
            if c->is_translation_unit() || c->dc_kind == DeclContextKind::Module {
                break
            }

            var *o? = c->owner_decl()
            if c->is_type_scope() || c->is_function() {
                if o != &null {
                    out->push(unwrap!(o))
                }
            }

            if !c->is_type_scope() { // Function, Lambda, Block.
                local = true
            }

            var *of? = if (c->is_function()) => (dyn_cast_if_present<FunctionDecl>(o)) else => &null
            if of != &null
                && unwrap!(of)->is_out_of_line()
                && unwrap!(of)->semantic_dc != &null
                && NameLookup::sees_owner_params(of) {
                c = unwrap!(of)->semantic_dc
                continue
            }

            c = c->dc_parent
        }

        return local
    }

    /// The imm that `tok`, a name token of a declaration whose names live
    /// in `there`, has in `here`'s table. Names are interned per file, so
    /// a token from another file is keyed by its spelling (a probe, never
    /// interned): u32::MAX when `here` never interned that name, and then
    /// no use in `here` can spell it anyway.
    pub static fn imm_in(here: *ASTContext, there: *ASTContext?, tok: Token) -> u32 {
        if there == &null || there == here {
            return here->get_ident_imm(tok)
        }

        var *tbl? = here->get_imm_table()
        if tbl == &null {
            return u32::MAX
        }

        return unwrap!(tbl)->find_ident(unwrap!(there)->get_spelling(tok))
    }

    /// The decl that REPRESENTS the entity `d` belongs to: the chain's
    /// canonical (the definition once N(a) retargeted it), else `d` itself.
    /// THE identity every canonical type keys on. Use nothing else.
    pub static fn representative(d: *Decl?) -> *Decl? {
        return DeclFacts::representative(d)
    }

    /// Explicit/partial specialization: its own entity, never a chain link,
    /// never a RecordType::decl. M1 pairs it with its primary.
    static fn is_specialization(d: *Decl?) -> bool {
        if d == &null {
            return false
        }

        if isa<ClassDecl>(d) {
            return cast<ClassDecl>(d)->is_specialization()
        }

        if isa<StructDecl>(d) {
            return cast<StructDecl>(d)->is_specialization()
        }

        if isa<UnionDecl>(d) {
            return cast<UnionDecl>(d)->is_specialization()
        }

        if isa<FunctionDecl>(d) {
            return cast<FunctionDecl>(d)->is_specialization()
        }

        if isa<EnumDecl>(d) {
            return cast<EnumDecl>(d)->is_specialization()
        }

        if isa<InterfaceDecl>(d) {
            return cast<InterfaceDecl>(d)->is_specialization()
        }

        return false
    }

    /// The name member function `f`, written in the file of `ctx`, has in
    /// the table of `home`: the operator key for `fn op` (the `l` / `r`
    /// marker of `++` / `--` is no part of it), the constructor key when
    /// `home` is a type and `f` is named after it, else its identifier.
    /// The parser keys the table by the same rule (ASTParse::
    /// _index_symbol_decl), which is what lets an out-of-line definition
    /// find its declaration.
    ///
    /// The owner's name is compared by spelling, each side through the
    /// context its token lives in: an imported owner's name is interned in
    /// the header's TU, so the two imms are not comparable.
    static fn member_key(ctx: *ASTContext, f: *FunctionDecl, home: *DeclContext) -> DeclName {
        if f->is_operator {
            return op_decl_name(f)
        }

        var im = ctx->get_ident_imm(f->name)
        if im != u32::MAX && home->is_type_scope() {
            var *owner? = home->owner_decl()
            if owner != &null {
                var *oc? = NameLookup::ctx_of(owner)
                if oc == &null {
                    oc = ctx
                }

                if oc->get_spelling(DeclFacts::decl_name_tok(owner)) == ctx->get_spelling(
                    f->name,
                ) {
                    return DeclName::ctor()
                }
            }
        }

        return DeclName::ident(im)
    }

    /// # Primitive 4: one qualified segment

    /// Resolve `<prev>::name` where `prev` is the decl the previous
    /// segment bound to. Redecl-chain note: the definition's context is
    /// reached through whichever link the previous segment bound; N(a)
    /// links chains before N(b) binds, so canonical/most-recent choice is
    /// the caller's policy, not this primitive's.
    ///
    /// `prev` may be a C++ namespace or another TU's scope, keyed by that
    /// TU's imms: `spelling` is the segment as written so in_context can
    /// re-intern it there. Probing with this TU's imm alone found `ns::R`
    /// only when the two interners happened to agree on R's index.
    fn qualified_step(self,
                      prev:           *Decl?,
                      name:           DeclName,
                      const spelling: string) -> SemaLookupResult {
        var *dc? = NameLookup::context_of(prev)
        if dc == &null {
            return SemaLookupResult::not_found()
        }

        return self.in_context(dc, name, spelling)
    }

    /// # Primitive 5: a qualifier path

    /// `a::b::c` from `from`: the head unqualified, looked up as if used at
    /// `use_at`, each further segment a qualified_step. Every step goes
    /// through the representative the previous segment bound: a cell's
    /// first link may be a forward declaration (`class Foo;`), a scope with
    /// no members, and members live on the definition. Returns the
    /// representative of each segment that bound, in order, stopping at the
    /// first miss, so a result shorter than `imms` names the segment that
    /// missed. An imm of u32::MAX (a name this TU never interned) misses.
    /// `spellings[i]` is segment i as written (qualified_step needs it for
    /// another TU's scope). Diagnostics are the caller's.
    fn walk_qualifier(self,
                      from:            *DeclContext?,
                      const imms:      [u32],
                      const spellings: [string],
                      use_at:          u32) -> [*Decl?] {
        var out: [*Decl?]
        if imms.size() == 0 || imms[0] == u32::MAX {
            return out
        }

        var saved_at = self.use_at
        self.use_at = use_at
        var r = self.unqualified(from, DeclName::ident(imms[0]))

        self.use_at = saved_at
        if !r.found() {
            return out
        }

        var *cur? = NameLookup::representative(r.first())
        out.push(cur)
        for var i: usize = 1; i < imms.size(); ++i {
            if imms[i] == u32::MAX {
                return out
            }

            var sr = self.qualified_step(
                cur,
                DeclName::ident(imms[i]),
                spellings[i],
            )

            if !sr.found() {
                return out
            }

            cur = NameLookup::representative(sr.first())
            out.push(cur)
        }

        return out
    }
}
