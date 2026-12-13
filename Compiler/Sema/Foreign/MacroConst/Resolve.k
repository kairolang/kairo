/// --- The Kairo Project ------------ Sema/Foreign/MacroConst/Resolve.k --- ///
///
/// One file's C macro uses (`NAME!`): each written use's value, or the
/// diagnostics it reports where its literal is read (Report.k).
///
///   \detail
///     Every name the file's live uses ask for is copied out of the file's
///     header set in one hold of its lock (MacroSource), then flattened and
///     evaluated with no lock held. A name is evaluated once per file. Two
///     files of one build can read one name differently (a name's
///     definition is the newest directive in the file's own ffi closure), so
///     nothing is kept across files.
///
///     A use's verdict:
///       a value       the literal holds it, typed by its C type;
///       not a macro   R013E, the text an unknown Kairo macro gets;
///       not visible   R001E, with a note at the definition the file's
///                     headers do not reach, or naming it predefined;
///       not a value   R001E with the reason, and a note at the #define.
///     A visible macro another header redefines after the definition used
///     gets R001W, once per name the value read.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Context::TranslationUnit::{
    ForeignMacroDiag,
    ForeignMacroNote,
    ForeignMacroState,
    TranslationUnit,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    builtin_int_of,
}
import AST::Node::Casting::dyn_cast
import AST::Node::Declarations::ImportDecl
import Diagnostic::Registry::DiagID
import Interop::Clang::HeaderSet::HeaderSet
import Macro::UnknownMacro::unknown_macro_message
import Sema::Foreign::MacroConst::CEval::evaluate_macro
import Sema::Foreign::MacroConst::Lookup::{
    CIdentLookup,
    CTypeLookup,
    MacroDef,
    MacroDefKind,
}
import Sema::Foreign::MacroConst::MacroFacts::{
    CDeclVisibility,
    CDirectiveKind,
    CSite,
    MacroFact,
    MacroFacts,
    MacroVisibility,
}
import Sema::Foreign::MacroConst::MacroSource::copy_macro_facts
import Sema::Foreign::MacroConst::Outcome::{
    CEvalResult,
    MacroFailReason,
}
import Sema::SemaContext::SemaContext
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr

/// A use's value, as its literal is written: a magnitude under a sign, the
/// Kairo kind of its C type, and the C rank that keeps `long` and
/// `long long` apart where both are the one Kairo kind.
pub struct ForeignValue {
    pub var ok:    bool = false
    pub var neg:   bool = false
    pub var mag:   u64  = 0
    pub var bits:  u32  = 0
    pub var kind:  u8   = 255   ///< a BuiltinKind
    pub var rank:  u8   = 255   ///< a CRank
    pub var alias: bool = false
}

/// What one name came to in this file: shared by every use of the name.
priv struct NameVerdict {
    pub var name:  string
    pub var value: ForeignValue
    pub var diags: [ForeignMacroDiag]
}

/// Decides every Pending use of `tu`, into `out` (one ForeignValue per
/// entry of foreign_macro_uses, by index). False when the file has no use
/// to decide, so the caller skips its walk.
pub fn resolve_foreign_uses(sc: *SemaContext, tu: *TranslationUnit, out: *[ForeignValue]) -> bool {
    var *uses                  = &tu->foreign_macro_uses
    var names: [string]
    var slots: {string: usize} // name -> its place in names, so a repeat is O(1)
    for var i: usize = 0; i < uses->size(); ++i {
        var *u = uses->get(i)
        if u->state == ForeignMacroState::Pending && slots.get(u->name) == null {
            slots.insert(u->name.copy(), names.size())
            names.push(u->name.copy())
        }
    }

    if names.size() == 0 {
        return false
    }

    var facts = copy_macro_facts(
        unsafe (tu->header_set as unsafe *HeaderSet),
        _closure(tu),
        names,
        sc->ctx->sm,
    )

    var verdicts: [NameVerdict]
    for var i: usize = 0; i < names.size(); ++i {
        verdicts.push(_decide(&facts, names[i]))
    }

    out->clear()
    for var i: usize = 0; i < uses->size(); ++i {
        var *u = uses->get(i)
        var v  = ForeignValue{}
        if u->state == ForeignMacroState::Pending {
            var *nv = &verdicts[_slot(&slots, u->name)]
            v        = nv->value
            u->state = if (v.ok) => (ForeignMacroState::Resolved) else => ForeignMacroState::Failed
            u->diags.clear()
            for var k: usize = 0; k < nv->diags.size(); ++k {
                u->diags.push(_copy_diag(&nv->diags[k]))
            }
        }

        out->push(v)
    }

    return true
}

/// The kfids of every header the file's ffi imports reach.
priv fn _closure(tu: *TranslationUnit) -> [u32] {
    var fids: [u32]
    for var i: usize = 0; i < tu->imports.size(); ++i {
        var **slot = tu->imports.at(i)
        if is_null_addr(slot) {
            continue
        }

        var *id? = dyn_cast<ImportDecl>(*slot)
        if id == &null || !id->has_ffi_linkage() || id->resolved_fid == 0 {
            continue
        }

        for var f: usize = 0; f < id->ffi_closure_fids.size(); ++f {
            var k = id->ffi_closure_fids[f]
            if !(k in fids) {
                fids.push(k)
            }
        }
    }

    return fids
}

priv fn _decide(facts: *MacroFacts, const name: string) -> NameVerdict {
    var r = NameVerdict{}
    r.name = name.copy()
    var *f? = facts->macro_fact(name)
    if f == null || unwrap!(f)->vis != MacroVisibility::ObjectLike {
        _not_object_like(&r, f)
        return r
    }

    // ObjectLike: flattened and evaluated from the copied facts. Each name
    // whose body the value read is collected for its redefinition warning.
    var read: [string]
    var *fp            = facts
    var *seen          = &read
    var res = evaluate_macro(
        name,
        facts->target,
        fn (n: string) |fp, seen| -> MacroDef {
            var d = fp->macro_def(n)
            if d.kind == MacroDefKind::ObjectLike && !(n in *seen) {
                seen->push(n.copy())
            }

            return d
        },
        fn (n: string) |fp| -> CIdentLookup = fp->ident(n),
        fn (n: string) |fp| -> CTypeLookup = fp->type_name(n),
    )

    if !res.ok {
        r.diags.push(_eval_failure(facts, name, &res))
        return r
    }

    var k = builtin_int_of(res.value.ty.bits as u64, res.value.ty.is_signed)
    if k == BuiltinKind::COUNT {
        var d = _not_a_value(
            name,
            f"its type '{res.value.ty.name()}' has {res.value.ty.bits} bits, a width Kairo has no integer for",
        )

        _note_at(&d, &unwrap!(f)->def, f"'{name}' is defined here")
        r.diags.push(d)
        return r
    }

    r.value.ok    = true
    r.value.neg   = res.value.v.neg
    r.value.mag   = res.value.v.mag
    r.value.bits  = res.value.ty.bits
    r.value.kind  = k as u8
    r.value.rank  = res.value.ty.rank as u8
    r.value.alias = facts->is_alias(res.value.ty.rank, res.value.ty.is_signed)
    for var i: usize = 0; i < read.size(); ++i {
        var *rf? = facts->macro_fact(read[i])
        if rf != null && unwrap!(rf)->passed.size() > 0 {
            r.diags.push(_redefined(read[i], unwrap!(rf)))
        }
    }

    return r
}

/// The verdict for a name that is no object-like macro the file's headers
/// define: `f` is its fact, null for a name nothing defines.
priv fn _not_object_like(r: *NameVerdict, f: *MacroFact?) {
    var *name = &r->name
    var vis   = if (f != null) => (unwrap!(f)->vis) else => MacroVisibility::NotMacro
    if vis == MacroVisibility::NotMacro {
        r->diags.push(_diag(DiagID::R013E, unknown_macro_message(*name)))
        return
    }

    // the headers' own errors are reported where the file imports them; a
    // second error per use would restate them
    if vis == MacroVisibility::HeadersFailed {
        return
    }

    if vis == MacroVisibility::FunctionLike {
        var d = _not_a_value(*name, "it is a function-like macro")
        _note_at(&d, &unwrap!(f)->def, f"'{*name}' is defined here")
        r->diags.push(d)
        return
    }

    if vis == MacroVisibility::Undefined {
        var d = _diag(
            DiagID::R001E,
            f"'{*name}' is not a C macro of the headers this file imports: the last of them to mention it undefines it",
        )

        _note_at(&d, &unwrap!(f)->def, f"'{*name}' is undefined here")
        r->diags.push(d)
        return
    }

    // OutsideOnly, PredefinedOnly
    var d = _diag(
        DiagID::R001E,
        f"'{*name}' is not defined by a header this file imports",
    )

    _note_unseen(&d, *name, &unwrap!(f)->outside, "defined")
    r->diags.push(d)
}

/// R001W: `f`'s definition is the newest in the file's headers, but a
/// header the file does not import redefines (or undefines) it later.
priv fn _redefined(const name: string, f: *MacroFact) -> ForeignMacroDiag {
    var *p    = &f->passed[0]
    var undef = p->kind == CDirectiveKind::Undef
    var verb  = if (undef) => ("undefined") else => "redefined"
    var d = _diag(
        DiagID::R001W,
        f"'{name}' is {verb} in '{_file(&p->site)}', which this file does not import; using the definition in '{_file(&f->def)}'",
    )

    _note_at(&d, &p->site, f"'{name}' is {verb} here")
    _note_at(&d, &f->def, "the definition used")
    return d
}

/// R001E for an object-like macro whose body is no integer constant.
priv fn _eval_failure(facts:      *MacroFacts,
                      const name: string,
                      res:        *CEvalResult) -> ForeignMacroDiag {
    var dt = res->fail.detail.copy()
    var d  = _not_a_value(name, _reason(name, res))
    var *f = unwrap!(facts->macro_fact(name))
    _note_at(&d, &f->def, f"'{name}' is defined here")
    if res->fail.reason == MacroFailReason::FunctionLike && dt != name {
        var *inner? = facts->macro_fact(dt)
        if inner != null {
            _note_at(&d, &unwrap!(inner)->def, f"'{dt}' is defined here")
        }
    }

    // a name the body reaches that only the file's other headers define
    if res->fail.reason == MacroFailReason::UnknownName
        || res->fail.reason == MacroFailReason::Cycle {
        var *m? = facts->macro_fact(dt)
        if m != null
            && (unwrap!(m)->vis == MacroVisibility::OutsideOnly
                || unwrap!(m)->vis == MacroVisibility::PredefinedOnly) {
            _note_unseen(&d, dt, &unwrap!(m)->outside, "defined")
            return d
        }

        var *id? = facts->ident_fact(dt)
        if id != null && unwrap!(id)->value_vis == CDeclVisibility::Outside {
            _note_unseen(&d, dt, &unwrap!(id)->value_site, "declared")
        } else if id != null && unwrap!(id)->type_vis == CDeclVisibility::Outside {
            _note_unseen(&d, dt, &unwrap!(id)->type_site, "declared")
        }
    }

    return d
}

/// Why `name`'s value is no integer constant, for the R001E message.
priv fn _reason(const name: string, res: *CEvalResult) -> string {
    var d = res->fail.detail.copy()
    match res->fail.reason {
        case MacroFailReason::FunctionLike {
            if d == name {
                return "it is a function-like macro"
            }

            return f"it expands '{d}', a function-like macro"
        } case MacroFailReason::NotAMacro {
            return f"'{d}' is not a macro"
        } case MacroFailReason::Empty {
            return "its body is empty"
        } case MacroFailReason::Syntax {
            return f"its body is not an expression: {d}"
        } case MacroFailReason::TypeAsValue {
            return f"'{d}' is a type, not a value"
        } case MacroFailReason::UnsupportedToken {
            return f"'{d}' cannot appear in a constant"
        } case MacroFailReason::UnknownName {
            return f"'{d}' is neither a macro nor an enumerator"
        } case MacroFailReason::FloatLiteral {
            return f"'{d}' is a floating constant"
        } case MacroFailReason::StringLiteral {
            return "a string literal is not an integer"
        } case MacroFailReason::BadLiteral {
            return f"its literal is not supported: {d}"
        } case MacroFailReason::CastNonInteger {
            return f"it casts to '{d}', which is not an integer type"
        } case MacroFailReason::ExpansionTooLarge {
            return f"expanding '{d}' makes more tokens than any constant needs"
        } case MacroFailReason::LiteralTooLarge {
            return f"'{d}' fits no C integer type"
        } case MacroFailReason::SignedOverflow {
            return f"a '{d}' overflows '{res->value.ty.name()}'"
        } case MacroFailReason::DivideByZero {
            if d == "%" {
                return "remainder by zero"
            }

            return "division by zero"
        } case MacroFailReason::ShiftCount {
            return f"the shift '{d}' is not within the width of '{res->value.ty.name()}' ({res->value.ty.bits} bits)"
        } case MacroFailReason::Cycle {
            return f"it expands to itself through '{d}'"
        } case MacroFailReason::BooleanValue {
            return "its value is a boolean, not an integer"
        } default {
            return "its body is not an integer constant"
        }
    }
}

priv fn _not_a_value(const name: string, const why: string) -> ForeignMacroDiag {
    return _diag(
        DiagID::R001E,
        f"'{name}' is a C macro that cannot be used as an integer constant: {why}",
    )
}

/// The note for `name`'s definition (or declaration) at `s`, which the
/// file's headers do not reach: a header it does not import, or the
/// predefines, which no `NAME!` reads.
priv fn _note_unseen(d: *ForeignMacroDiag, const name: string, s: *CSite, const verb: string) {
    if s->predefined {
        _note_at(
            d,
            s,
            f"'{name}' is a predefined or command-line macro; '{name}!' reads only macros the headers this file imports define",
        )

        return
    }

    _note_at(
        d,
        s,
        f"'{name}' is {verb} in '{_file(s)}', which this file does not import",
    )
}

priv fn _note_at(d: *ForeignMacroDiag, s: *CSite, const text: string) {
    var n = ForeignMacroNote{}
    n.at   = s->range
    n.text = text.copy()
    d->notes.push(n)
}

priv fn _diag(code: DiagID, const message: string) -> ForeignMacroDiag {
    var d = ForeignMacroDiag{}
    d.code    = code as u32
    d.message = message.copy()
    return d
}

priv fn _copy_diag(d: *ForeignMacroDiag) -> ForeignMacroDiag {
    var c = _diag(d->code as DiagID, d->message)
    for var i: usize = 0; i < d->notes.size(); ++i {
        var n = ForeignMacroNote{}
        n.at   = d->notes[i].at
        n.text = d->notes[i].text.copy()
        c.notes.push(n)
    }

    return c
}

/// A header's file name, as a message names it; the note's location gives
/// the full path.
priv fn _file(s: *CSite) -> string {
    if s->path.size() == 0 {
        return "<built-in>"
    }

    return Path(s->path).filename()
}

priv fn _slot(slots: *{string: usize}, const n: string) -> usize {
    var hit? = slots->get(n)
    if hit != null {
        const at: *const usize = hit
        return *at
    }

    return 0
}
