/// --- The Kairo Project ------------------- Sema/Resolve/NameSuggest.k --- ///
///
/// "did you mean" for a lookup that failed: an undeclared name (R020E), an
/// unknown type name (R021E), a missing member (R025E), a name a selective
/// import does not find (R015E).
///
///   \detail
///     The failing site offers what it can see (scope tables, locals, the
///     import overlay, a type's members), each with its scope distance, and
///     emit() picks:
///
///       1. an exact match in a file this one reaches through its imports
///          but does not import the name from: the import fix-it;
///       2. else the best candidate by (fits the call's argument count,
///          spelling_score, scope distance): a name the file cannot see
///          gets the reason instead of "did you mean" when it beats every
///          visible one; one clear winner gets the replacing fix-it and a
///          note at its declaration; a tie lists up to three, no fix-it;
///       3. else, with nothing near by spelling, the one visible name the
///          typed name begins and is at least two thirds of (`Render` of
///          `Rendering`), as one clear winner. A second visible name it
///          begins, however long, and nothing is said.
///
///     Runs on the error path only. A candidate is kept only within the
///     spelling cap, or as one of two the typed name begins, so the list
///     stays short; the files reached through the imports are walked once
///     per pass (ReachedFiles) and then probed by name, one hash lookup
///     each.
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

import AST::Context::DeclContext::DeclContext
import AST::Context::ImportOverlay::{
    ImportOverlay,
    OverlayTarget,
}
import AST::Context::SymbolTable::{
    OverloadCell,
    SymbolTable,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_extension_pattern,
    decl_heads_type,
    decl_is_ctor,
    decl_name,
    decl_name_tok,
    decl_own_members,
    decl_pattern,
}
import AST::Mixin::Annotation::VisibilityKind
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
}
import AST::Node::Declarations::{
    ClassDecl,
    EvalBlockDecl,
    ExtensionDecl,
    FFIBlockDecl,
    FunctionDecl,
    ImportDecl,
    MacroDecl,
    TestDecl,
    VisibilityGroupDecl,
}
import AST::Node::Types::{
    NullableType,
    PointerType,
}
import AST::VisibilityFacts::{
    decl_in_library,
    default_visibility_of,
    is_operator_fn,
    not_visible_reason,
    overlay_target_decl,
    overlay_target_hidden_why,
    overlay_target_visible,
    same_module,
    tu_module_dir,
}
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::NoteText::named_declared_here
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Resolve::AccessCheck::AccessCheck
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import Support::Spelling::{
    no_spelling_match,
    quoted_alternatives,
    spelling_score,
}

/// The score of a name the typed one begins: past every spelling_score.
const BEGINNING_SCORE: usize = usize::MAX - 1

/// What the position of a failed lookup can take.
pub enum SuggestWant derives u8 {
    Value = 0, ///< an expression's head: any named declaration.
    Type,      ///< a type position: what can head a type.
    Member,    ///< after `.` or `::`: any member.
}

/// One name a failed lookup may have meant.
pub class SuggestCand {
    pub var name:  string = ""
    pub var text:  string = ""   ///< what the fix-it writes: `name`, or `self.name`.
    pub var decl:  *Decl? = null
    pub var score: usize  = 0    ///< spelling_score, or BEGINNING_SCORE
    pub var depth: usize  = 0    ///< scope distance; 0 the innermost.
    pub var fits:  bool   = true ///< takes the call's argument count.
    /// Found in a type's own table while looking up a bare name: the site
    /// decides the qualifier (`self.`, `Self::`) `text` needs.
    pub var member: bool = false
    /// Non-empty: the file cannot name it, and this says why.
    pub var hidden: string = ""

    fn SuggestCand(self) { }
}

/// The Kairo files a file reaches through its imports, transitively, other
/// than itself, the builtin library and headers: where an exact match of a
/// missing name means "import it". Walked once per pass and reused.
pub class ReachedFiles {
    priv var _built: bool               = false
    pub var  tus:    [*TranslationUnit]

    fn ReachedFiles(self) { }

    pub fn of(self, sc: *SemaContext) -> *[*TranslationUnit] {
        if self._built {
            return &self.tus
        }

        self._built = true
        var *start? = sc->tu
        if start == &null {
            return &self.tus
        }

        var seen                     = llvm::DenseSet<u64>()
        var work: [*TranslationUnit]
        work.push(unwrap!(start))
        seen.insert(unwrap!(start)->fid as u64)
        while !work.is_empty() {
            var *t = work[work.size() - 1]
            work.pop()
            for var i: usize = 0; i < t->import_edges.size(); ++i {
                var *ed = t->import_edges.get(i)
                if is_null_addr(ed) || !seen.insert(ed->target_fid as u64).second {
                    continue
                }

                var *nt? = sc->tu_of_fid(ed->target_fid)
                if nt == &null || nt->is_foreign {
                    continue
                }

                if !is_null_addr(sc->g) && sc->g->is_builtin_fid(ed->target_fid) {
                    continue
                }

                self.tus.push(unwrap!(nt))
                work.push(unwrap!(nt))
            }
        }

        return &self.tus
    }
}

pub class NameSuggester {
    pub var typed: string      = ""
    pub var want:  SuggestWant = SuggestWant::Value
    /// The arguments of the call the name is the callee of; usize::MAX when
    /// it is not a callee.
    pub var arity: usize         = usize::MAX
    pub var cands: [SuggestCand]

    /// An exact match in a file this one does not import it from.
    priv var _import_decl: *Decl?            = null
    priv var _import_tu:   *TranslationUnit? = null
    /// The candidates of BEGINNING_SCORE kept: past one, no name is meant.
    priv var _begun: usize = 0

    fn NameSuggester(self) { }

    fn NameSuggester(self, const typed: string, want: SuggestWant) {
        self.typed = typed.copy()
        self.want  = want
    }

    /// # offering

    /// `d` is a declaration this position can name.
    priv fn _kind_ok(self, d: *Decl?) -> bool {
        if d == &null || d->is_implicit || d->is_poisoned() {
            return false
        }

        if isa<ImportDecl>(d)
            || isa<MacroDecl>(d)
            || isa<TestDecl>(d)
            || isa<ExtensionDecl>(d)
            || isa<FFIBlockDecl>(d)
            || isa<VisibilityGroupDecl>(d)
            || isa<EvalBlockDecl>(d)
            || is_operator_fn(unwrap!(d)) {
            return false
        }

        if self.want == SuggestWant::Type {
            return decl_heads_type(d)
        }

        // `.` never names a constructor: the type's name does
        if self.want == SuggestWant::Member && decl_is_ctor(dyn_cast_if_present<FunctionDecl>(d)) {
            return false
        }

        return true
    }

    /// `d` takes the call's argument count: as many as it has parameters
    /// besides `self`, at least the ones with no default, any number past
    /// a pack. True for what is not a function: a type's constructors and a
    /// callable value are not counted here.
    priv fn _fits(self, d: *Decl?) -> bool {
        if self.arity == usize::MAX {
            return true
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(d)
        if f == &null {
            return true
        }

        var lo:  usize = 0
        var hi:  usize = 0
        var pack       = false
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            if p->is_pack {
                pack = true
                continue
            }

            hi += 1
            if p->default_val == &null && !p->has_default {
                lo += 1
            }
        }

        return self.arity >= lo && (pack || self.arity <= hi)
    }

    priv fn _has(self, const name: string) -> bool {
        for var i: usize = 0; i < self.cands.size(); ++i {
            if self.cands[i].name == name {
                return true
            }
        }

        return false
    }

    /// How near `name` is: its spelling_score, else BEGINNING_SCORE when the
    /// typed name begins it, else no_spelling_match(). A third beginning
    /// changes nothing, so it is not kept.
    priv fn _score(self, const name: string) -> usize {
        var sc = spelling_score(self.typed, name)
        if sc == no_spelling_match()
            && self._begun < 2
            && name.size() > self.typed.size()
            && name.starts_with(self.typed) {
            return BEGINNING_SCORE
        }

        return sc
    }

    priv fn _keep(self,
                  const name:   string,
                  d:            *Decl?,
                  score:        usize,
                  depth:        usize,
                  fits:         bool,
                  const hidden: string) {
        var c = SuggestCand()
        c.name   = name.copy()
        c.text   = name.copy()
        c.decl   = d
        c.score  = score
        c.depth  = depth
        c.fits   = fits
        c.hidden = hidden.copy()
        self.cands.push(c)
        if score == BEGINNING_SCORE {
            self._begun += 1
        }
    }

    /// The decls of `cell` named `name`, `depth` scopes out. The first
    /// offer of a name wins: an outer one of the same name is shadowed.
    /// Returns whether it was kept.
    pub fn offer_cell(self, const name: string, cell: *OverloadCell?, depth: usize) -> bool {
        if cell == &null || cell->size() == 0 {
            return false
        }

        var sc = self._score(name)
        if sc == no_spelling_match() || self._has(name) {
            return false
        }

        var first: *Decl? = null
        var fit:   *Decl? = null
        for var i: usize = 0; i < cell->size(); ++i {
            var *d? = cell->get(i)
            if !self._kind_ok(d) {
                continue
            }

            if first == &null {
                first = d
            }

            if fit == &null && self._fits(d) {
                fit = d
            }
        }

        if first == &null {
            return false
        }

        self._keep(
            name,
            if (fit != &null) => (fit) else => first,
            sc,
            depth,
            fit != &null,
            "",
        )

        return true
    }

    /// One decl named `name`. `hidden`: why the file cannot name it, or "".
    pub fn offer_decl(self,
                      const name:   string,
                      d:            *Decl?,
                      depth:        usize,
                      const hidden: string) -> bool {
        if !self._kind_ok(d) {
            return false
        }

        // a library's private name is never the user's to use or open up:
        // naming it is noise (u1 -> builtin's priv K1)
        if hidden.size() > 0 && decl_in_library(d) {
            return false
        }

        var sc = self._score(name)
        if sc == no_spelling_match() || self._has(name) {
            return false
        }

        // a beginning says too little to name what the file cannot see
        if sc == BEGINNING_SCORE && hidden.size() > 0 {
            return false
        }

        self._keep(name, d, sc, depth, self._fits(d), hidden)
        return true
    }

    /// Every name scope `dc`'s own table declares, spelled with the imms of
    /// the file the table belongs to. A type's table marks its candidates
    /// `member`. `from`: the file naming them, when that may be another
    /// file than the table's (a selective import); a name none of whose
    /// decls it can see is offered with R047E's reason.
    pub fn offer_table(self, dc: *DeclContext?, depth: usize, from: *TranslationUnit? = null) {
        if dc == &null || dc->dc_symbols == &null {
            return
        }

        var *tu? = NameLookup::tu_of(dc)
        if tu == &null {
            return
        }

        var *imms? = tu->ctx->get_imm_table()
        if imms == &null {
            return
        }

        var rows: [SymbolTable::Entry]
        unwrap!(dc->dc_symbols)->collect_entries(&rows)
        for var i: usize = 0; i < rows.size(); ++i {
            if !rows[i].name.is_ident() {
                continue
            }

            var nm  = imms->get_ident(rows[i].name.payload)
            var why = ""
            if from != &null && from != tu && !tu->is_foreign {
                why = self._hidden_from(rows[i].cell, tu, from)
            }

            if why.size() > 0 {
                self.offer_decl(
                    nm,
                    rows[i].cell->get(0),
                    depth,
                    f"'{nm}' " + why,
                )

                continue
            }

            var at = self.cands.size()
            if self.offer_cell(nm, rows[i].cell, depth) && dc->is_type_scope() {
                self.cands[at].member = true
            }
        }
    }

    /// Why file `from` can name none of `cell`'s decls, which `home`
    /// declares (not_visible_reason, from "is" on); "" when it can name one.
    priv fn _hidden_from(self,
                         cell: *OverloadCell?,
                         home: *TranslationUnit,
                         from: *TranslationUnit) -> string {
        if cell == &null || cell->size() == 0 {
            return ""
        }

        var *d? = cell->get(0)
        for var i: usize = 0; i < cell->size(); ++i {
            var *c? = cell->get(i)
            if c == &null {
                continue
            }

            var v = unwrap!(c)->visibility
            if v == VisibilityKind::None {
                v = default_visibility_of(c)
            }

            if v == VisibilityKind::Public || v == VisibilityKind::Internal {
                return ""
            }

            if v == VisibilityKind::Protected && same_module(home, from) {
                return ""
            }
        }

        if d == &null {
            return ""
        }

        var v = default_visibility_of(d)
        return not_visible_reason(
            unwrap!(d)->visibility,
            v == VisibilityKind::Protected || unwrap!(d)->visibility == VisibilityKind::Protected,
            !tu_module_dir(home).is_empty(),
        )
    }

    /// The names `tu`'s imports bring in. A name whose every target the file
    /// cannot see is offered with the reason (R047E's).
    pub fn offer_overlay(self, tu: *TranslationUnit?, depth: usize) {
        if tu == &null || tu->import_overlay == &null {
            return
        }

        var *imms? = tu->ctx->get_imm_table()
        if imms == &null {
            return
        }

        var rows: [ImportOverlay::Row]
        unwrap!(tu->import_overlay)->collect_rows(&rows)
        for var r: usize = 0; r < rows.size(); ++r {
            var *e = rows[r].entry
            if is_null_addr(e) {
                continue
            }

            var nm = imms->get_ident(rows[r].key)
            if self._score(nm) == no_spelling_match() {
                continue
            }

            var visible                 = false
            var hid:    *OverlayTarget? = null
            for var t: usize = 0; t < e->targets.size(); ++t {
                var *tg = &e->targets[t]
                if tg->hidden {
                    continue
                }

                if overlay_target_visible(tg, tu) {
                    visible = true
                } else if hid == &null {
                    hid = tg
                }
            }

            if visible {
                self.offer_cell(nm, &e->merged, depth)
            } else if hid != &null {
                self.offer_decl(
                    nm,
                    overlay_target_decl(hid),
                    depth,
                    f"'{nm}' " + overlay_target_hidden_why(unwrap!(hid)),
                )
            }
        }
    }

    /// The members a value or type of type `ty` has: its record's own, its
    /// pattern's, the extensions this file sees, then its bases', each a
    /// level further out. A pointer or `?` is looked through, as `.` does.
    /// A member a file other than its type's may not name is offered with
    /// SC242E's reason.
    pub fn offer_members(self, sc: *SemaContext, ml: *MemberLookup, ty: *Type?) {
        var ac = AccessCheck(sc)
        self._members_of_type(sc, ml, &ac, ty, 0)
    }

    priv fn _members_of_type(self,
                             sc:    *SemaContext,
                             ml:    *MemberLookup,
                             ac:    *AccessCheck,
                             t_in:  *Type?,
                             depth: usize) {
        if t_in == &null || depth > 8 {
            return
        }

        var *t? = canon_unqual(t_in)
        if t == &null {
            return
        }

        if isa<PointerType>(t) {
            self._members_of_type(
                sc,
                ml,
                ac,
                cast<PointerType>(t)->pointee,
                depth,
            )

            return
        }

        if isa<NullableType>(t) {
            self._members_of_type(
                sc,
                ml,
                ac,
                cast<NullableType>(t)->inner,
                depth,
            )

            return
        }

        if !isa<RecordType>(t) {
            // a primitive's members are its extensions' methods
            var        own:  [*Decl]
            var unsafe *exts         = ml->extensions_of_type(t)
            if exts != &null {
                for var i: usize = 0; i < exts->size(); ++i {
                    var *e = (*exts)[i]
                    for var m: usize = 0; m < e->methods.size(); ++m {
                        own.push(e->methods[m])
                    }
                }
            }

            self._offer_members(sc, ac, &own, depth)
            return
        }

        var *d? = cast<RecordType>(t)->decl
        if d == &null {
            return
        }

        var own: [*Decl]
        decl_own_members(unwrap!(d), &own)
        var *pat? = decl_pattern(d)
        if pat != &null && pat != d {
            decl_own_members(unwrap!(pat), &own)
        }

        // an instance's extensions are its pattern's
        self._extension_methods(ml, d, &own)
        var *epat? = decl_extension_pattern(d)
        if epat != &null && epat != d {
            self._extension_methods(ml, epat, &own)
        }

        self._offer_members(sc, ac, &own, depth)
        var *cd? = dyn_cast_if_present<ClassDecl>(d)
        if cd != &null {
            for var i: usize = 0; i < cd->derives_list.size(); ++i {
                self._members_of_type(
                    sc,
                    ml,
                    ac,
                    cd->derives_list[i].base,
                    depth + 1,
                )
            }
        }
    }

    /// Each of `own`, by its own name, with SC242E's reason when this file
    /// may not name it.
    priv fn _offer_members(self, sc: *SemaContext, ac: *AccessCheck, own: *[*Decl], depth: usize) {
        for var i: usize = 0; i < own->size(); ++i {
            var *m? = (*own)[i]
            if m == &null {
                continue
            }

            self.offer_decl(
                decl_name(m),
                m,
                depth,
                ac->hidden_member_message(unwrap!(m), sc->tu),
            )
        }
    }

    /// The methods of the `extend` blocks of `d` this file sees.
    priv fn _extension_methods(self, ml: *MemberLookup, d: *Decl?, out: *[*Decl]) {
        var unsafe *exts = ml->extensions_of_decl(d)
        if exts == &null {
            return
        }

        for var i: usize = 0; i < exts->size(); ++i {
            var *e = (*exts)[i]
            for var m: usize = 0; m < e->methods.size(); ++m {
                out->push(e->methods[m])
            }
        }
    }

    /// An exact match of the typed name in a file `reached` holds, which the
    /// file may name once it imports it: `pub`, or `prot` in its module.
    pub fn offer_unimported(self, sc: *SemaContext, reached: *[*TranslationUnit]) {
        if self._import_decl != &null {
            return
        }

        for var i: usize = 0; i < reached->size(); ++i {
            var *tu = (*reached)[i]
            var *cell? = SymbolTable::lookup_foreign(
                tu->dc_symbols,
                tu->ctx->get_imm_table(),
                self.typed,
            )

            if cell == &null {
                continue
            }

            for var k: usize = 0; k < cell->size(); ++k {
                var *d? = cell->get(k)
                if !self._kind_ok(d) {
                    continue
                }

                var v = unwrap!(d)->visibility
                if v == VisibilityKind::None {
                    v = default_visibility_of(d)
                }

                if v == VisibilityKind::Private {
                    continue
                }

                if v != VisibilityKind::Public && !same_module(tu, sc->tu) {
                    continue
                }

                self._import_decl = d
                self._import_tu   = tu
                return
            }
        }
    }

    /// # choosing

    /// `cands[a]` ranks strictly before `cands[b]`.
    priv fn _before(self, a: usize, b: usize) -> bool {
        var *x = &self.cands[a]
        var *y = &self.cands[b]
        // a near spelling that does not fit the call still beats a beginning
        if (x->score == BEGINNING_SCORE) != (y->score == BEGINNING_SCORE) {
            return y->score == BEGINNING_SCORE
        }

        if x->fits != y->fits {
            return x->fits
        }

        if x->score != y->score {
            return x->score < y->score
        }

        return x->depth < y->depth
    }

    priv fn _ties(self, a: usize, b: usize) -> bool {
        return !self._before(a, b) && !self._before(b, a)
    }

    /// Adds the suggestion to `b`, the error for the name at `at`. True when
    /// it added anything.
    pub fn emit(self, sc: *SemaContext, b: *DiagBuilder, at: SourceRange) -> bool {
        if self._import_decl != &null {
            self._emit_import(sc, b, at)
            return true
        }

        var bv = usize::MAX
        var bh = usize::MAX
        for var i: usize = 0; i < self.cands.size(); ++i {
            if self.cands[i].hidden.size() > 0 {
                if bh == usize::MAX || self._before(i, bh) {
                    bh = i
                }
            } else if bv == usize::MAX || self._before(i, bv) {
                bv = i
            }
        }

        if bh != usize::MAX && (bv == usize::MAX || self._before(bh, bv)) {
            var *h = &self.cands[bh]
            var nt = decl_name_tok(h->decl).range
            if nt.is_valid() {
                b->note(DiagCode(DiagID::R078N), nt.start, h->hidden)->child_first(
                    nt,
                )
            } else {
                b->note(DiagCode(DiagID::R078N), at.start, h->hidden)
            }

            return true
        }

        if bv == usize::MAX {
            return false
        }

        // less than two thirds of a name is another word: `Double` does not
        // mean `DoubleEnded`
        if self.cands[bv].score == BEGINNING_SCORE
            && (self._begun > 1 || self.typed.size() * 3 < self.cands[bv].name.size() * 2) {
            return false
        }

        var tied: [string]
        var one            = bv
        for var i: usize = 0; i < self.cands.size(); ++i {
            if self.cands[i].hidden.size() == 0 && self._ties(i, bv) {
                tied.push(self.cands[i].text.copy())
                if i != bv {
                    one = usize::MAX
                }
            }
        }

        if one == usize::MAX {
            tied.sort()
            while tied.size() > 3 {
                tied.pop()
            }

            b->note(
                DiagCode(DiagID::R078N),
                at.start,
                f"did you mean {quoted_alternatives(tied)}?",
            )

            return true
        }

        var *c = &self.cands[bv]
        b->note(DiagCode(DiagID::R078N), at.start, f"did you mean '{c->text}'?")
        b->fix(at, c->text, f"replace '{self.typed}' with '{c->text}'")
        var nt = decl_name_tok(c->decl).range
        if nt.is_valid() {
            b->note(
                DiagCode(DiagID::R078N),
                nt.start,
                named_declared_here(c->name),
            )->child_first(nt)
        }

        return true
    }

    /// The import fix-it for an exact match in a file this one does not
    /// import it from, when a path is known to import it by
    /// (import_spelling); a note at the declaration either way.
    priv fn _emit_import(self, sc: *SemaContext, b: *DiagBuilder, at: SourceRange) {
        var *d     = unwrap!(self._import_decl)
        var *sm    = sc->ctx->sm
        var target = Path(sm->get_filename(d->range.start))
        var file   = target.filename()
        var nt     = decl_name_tok(d).range
        var msg    = f"'{self.typed}' is declared in '{file}'; import it to use it"
        if nt.is_valid() {
            b->note(DiagCode(DiagID::R078N), nt.start, msg)->child_first(nt)
        } else {
            b->note(DiagCode(DiagID::R078N), d->range.start, msg)
        }

        var mp = import_spelling(sc, Path(sm->get_filename(at.start)), target)
        if mp.size() > 0 && sc->tu != &null {
            insert_import_fixit(sc, b, unwrap!(sc->tu), f"import {mp}::{self.typed}")
        }
    }
}

/// The path that imports file `to` into file `from`: the one `to` pins, else
/// `self::a::b` when it is under `from`'s directory, else "" (then no
/// fix-it: a search-root spelling would be a guess).
pub fn import_spelling(sc: *SemaContext, const from: Path, const to: Path) -> string {
    var *res? = sc->ctx->resolver
    if res != &null {
        var pin = unwrap!(res)->pin_path(to)
        if pin.size() > 0 {
            return pin
        }
    }

    var here = Path(from.parent_path())
    var rel  = to.relative_to(here)
    if rel.is_empty() {
        return rel
    }

    var o: string = "self::"
    var n         = rel.size()
    if n > 2 && rel.data()[n - 2] == ('.' as u8) && rel.data()[n - 1] == ('k' as u8) {
        n = n - 2
    }

    // Runs between separators are copied whole: a cut at an ASCII byte
    // never splits a character.
    var run: usize = 0
    for var i: usize = 0; i < n; ++i {
        var c = rel.data()[i]
        if c == ('/' as u8) || c == ('\\' as u8) {
            o += rel[run..i]
            o += "::"
            run = i + 1
        }
    }

    o += rel[run..n]
    return o
}

/// The fix-it that adds `line` to `tu`'s file: on a new line after the
/// import that ends last in the text, or, in a file with none, after the
/// comment block it opens with. Not after the last entry of tu->imports:
/// that list is not in source order, and its tail holds the imports the
/// file did not write (the prelude's, PPWalker::add_implicit_import),
/// whose range is the file's first byte, so the insertion landed at the
/// end of line 1, inside a header comment.
pub fn insert_import_fixit(sc:         *SemaContext,
                           b:          *DiagBuilder,
                           tu:         *TranslationUnit,
                           const line: string) {
    var *sm         = sc->ctx->sm
    var fid         = tu->fid
    var best: usize = 0
    var found       = false
    for var i: usize = 0; i < tu->imports.size(); ++i {
        var *d = *tu->imports.get(i)
        if is_null_addr(d) || (!d->range.start.is_valid()) {
            continue
        }

        // a block's import sits inside a body: a new import never goes there
        var *id? = dyn_cast_if_present<ImportDecl>(d)
        if id != &null && (id->is_prelude || id->block_scoped) {
            continue
        }

        if sm->get_fid(d->range.start) != fid {
            continue
        }

        // An ImportDecl's range may stop at its keyword: take its end
        // when that is later in the same file.
        var end = sm->get_offset(d->range.start)
        if d->range.end.is_valid()
            && sm->same_file(d->range.start, d->range.end)
            && sm->get_offset(d->range.end) > end {
            end = sm->get_offset(d->range.end)
        }

        if (!found) || end > best {
            best  = end
            found = true
        }
    }

    if found {
        var at  = sm->get_loc(fid, best)
        var col = sm->get_line_col(at).column
        var bol = best + 1 - col
        var eol = sm->get_loc(
            fid,
            bol + sm->get_full_line(sm->get_loc(fid, bol)).size(),
        )

        b->insert(eol, "\n" + line, f"add \x27{line}\x27")
        return
    }

    // No import: past the comment lines the file opens with, when a
    // blank line ends them (a header); a block that runs straight into
    // a declaration is its doc comment, so the import goes above it.
    var size           = sm->get_file_size(fid)
    var off:     usize = 0
    var after:   usize = 0
    var comments       = false
    while off < size {
        var text       = sm->get_full_line(sm->get_loc(fid, off))
        var k:   usize = 0
        while k < text.size() && (text.data()[k] == (' ' as u8) || text.data()[k] == ('\t' as u8)) {
            ++k
        }

        if k + 1 < text.size()
            && text.data()[k] == ('/' as u8)
            && text.data()[k + 1] == ('/' as u8) {
            comments = true
            after    = off + text.size()
            off      = after + 1
            // A line's text stops before a CRLF's `\r` too.
            if after < size && sm->get_char_at(sm->get_loc(fid, after)) == 0x0D {
                off += 1
            }

            continue
        }

        if comments && k < text.size() && text.data()[k] != ('\r' as u8) {
            comments = false
        }

        break
    }

    if comments {
        b->insert(sm->get_loc(fid, after), "\n\n" + line, f"add \x27{line}\x27")

        return
    }

    b->insert(sm->get_loc(fid, 0), line.copy() + "\n", f"add \x27{line}\x27")
}
