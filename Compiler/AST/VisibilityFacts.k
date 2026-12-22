/// --- The Kairo Project ------------------------ AST/VisibilityFacts.k --- ///
///
/// Where a declaration is visible: the module a file belongs to,
/// and what a declaration with no visibility keyword is.
///
///   \detail
///     The rule (classes.mdx Visibility, modules.mdx Visibility Scopes):
///
///       priv   the declaring file.
///       prot   the declaring file's MODULE: every file under the nearest
///              directory at or above it that holds a module.k (pinned or
///              not). A file with no module.k above it has no module, and
///              its `prot` reaches what `priv` does (classes keep their
///              subclasses' reach, AccessCheck).
///       pub    everywhere.
///
///     An unmarked declaration is `priv`, or `prot` when its file is in a
///     module. Not for everything: an enum's variants, an interface's
///     requirements and module namespaces carry no visibility of their own,
///     and the members of an `extend X impl I` block serve the interface,
///     which reaches them from wherever the conformance is used.
///
///     Two files the rule does not change yet: builtin and std, which the
///     user owns and which were written for the old rule, keep it until
///     they are marked (TODO(DEFAULT-VIS)); and a build with the hidden
///     -fdefault-visibility=pub, which build.py passes for the compiler's
///     own tree, keeps it everywhere. The old rule: everything public but a
///     class's variables, which are private.
///
///     Each TU's facts are stamped once by the driver, single-threaded,
///     before Sema schedules anything (FrontendAction::_sema), because
///     parallel Sema reads another TU's facts from any worker. A TU nothing
///     stamped (tooling that drives Sema itself) is answered by recomputing,
///     never by writing.
///
///   Layer: AST. Imports AST, Support and Resolution::SearchRoot (the
///   module-root walk it shares with `import module::`).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::ImportOverlay::{
    OverlayTarget,
    OverlayVisibility,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::tu_of
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::Decl
import AST::Node::Casting::{
    dyn_cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations
import Config::ResourceLayout::ResourceLayout
import Resolution::ImportProbe::ImportResolver
import Resolution::ModulePath::cxx_segment_of
import Resolution::SearchRoot::{
    module_dir_at_or_above,
    pin_names_library,
}
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr

/// The directory of the module `file` belongs to: the nearest directory at
/// or above it that holds a `module.k`, or "" when none does. The walk is
/// Resolution's (module_dir_at_or_above), so `import module::x` anchors at
/// the same directory this answers for `prot`; through `res`'s memo when
/// there is a resolver.
pub fn module_dir_of_path(const file: string, res: *ImportResolver?) -> string {
    if file.is_empty() || file.starts_with("<") {
        return ""
    }

    var dir = Path::parent_of(Path::real_path_of(file.copy()))
    if res != &null {
        return unwrap!(res)->module_dir_of(dir)
    }

    return module_dir_at_or_above(dir)
}

/// `tu` is in one of the toolchain's libraries (builtin, std and the other
/// rows of Config/LibraryRoots.k), whose unmarked declarations keep the old
/// rule until they are marked.
priv fn _is_lib_tu(tu: *TranslationUnit?) -> bool {
    if tu == &null || is_null_addr(tu->ctx) {
        return false
    }

    // TODO(DEFAULT-VIS): drop this exemption once Lib/builtin and Lib/std
    // write `pub` on what they export (pending that change; the spec default would
    // make every string method private to its module today).
    if !is_null_addr(tu->global_scope) && tu->global_scope->is_builtin_fid(tu->fid) {
        return true
    }

    var *ci = tu->ctx->ci
    if is_null_addr(ci) || is_null_addr(tu->ctx->sm) {
        return false
    }

    // by path as well: the PP asks (macro defaults) before the driver marks
    // the builtin fids, and both answers must agree
    var file = tu->ctx->sm->get_filename(tu->fid)
    return ResourceLayout::is_library_file(ci, file)
}

/// `tu` is in one of the toolchain's libraries (a library compiles in one fixed mode
/// whatever the user passes). The stamp when the driver wrote it
/// (FrontendAction::_sema, before any Sema pass); recomputed, never
/// written, for a TU nothing stamped (tooling that drives Sema itself).
pub fn is_library_tu(tu: *TranslationUnit?) -> bool {
    if tu == &null {
        return false
    }

    if tu->vis_stamped {
        return tu->is_lib_tu
    }

    return (!tu->is_foreign) && _is_lib_tu(tu)
}

/// Records `tu`'s facts. The driver calls it for every TU of a build
/// before Sema runs; nothing else writes them.
pub fn stamp_tu_visibility(tu: *TranslationUnit?) {
    if tu == &null || is_null_addr(tu->ctx) {
        return
    }

    if tu->is_foreign {
        tu->vis_stamped = true
        return
    }

    tu->is_lib_tu = _is_lib_tu(tu)
    tu->module_dir = if (!is_null_addr(tu->ctx->sm)) => (module_dir_of_path(
                         tu->ctx->sm->get_filename(tu->fid),
                         tu->ctx->resolver,
                     ))
                     else => ""
    tu->vis_stamped = true
}

/// The file stem, as a C++ identifier, of a TU whose own `module a::b` pin
/// is its module path; "" for every other. Other files may pin the same
/// path, so what is named by module path alone (a header, an object, a
/// record, a generated name in the module's namespace) carries the stem
/// too. Two files pinning one path with one stem are R018E.
pub fn pin_stem(tu: *TranslationUnit?) -> string {
    if tu == &null
        || tu->pin_segments.size() == 0
        || is_null_addr(tu->ctx)
        || is_null_addr(tu->ctx->sm) {
        return ""
    }

    var file = tu->ctx->sm->get_filename(tu->fid)
    return if (pin_names_library(file)) => ("") else => cxx_segment_of(Path::stem_of(file))
}

/// What follows a module path in a key that must name one file: `@<stem>`
/// for a file that pins its path (pin_stem), else "".
pub fn pinned_key(tu: *TranslationUnit?) -> string {
    var stem = pin_stem(tu)
    return if (stem.is_empty()) => ("") else => "@" + stem
}

/// `tu`'s module directory, or "" when it is in no module.
pub fn tu_module_dir(tu: *TranslationUnit?) -> string {
    if tu == &null || tu->is_foreign || is_null_addr(tu->ctx) {
        return ""
    }

    if tu->vis_stamped {
        return tu->module_dir.copy()
    }

    if is_null_addr(tu->ctx->sm) {
        return ""
    }

    return module_dir_of_path(
        tu->ctx->sm->get_filename(tu->fid),
        tu->ctx->resolver,
    )
}

/// `a` and `b` are files of one module. Never true for files in no
/// module, even the same one: the caller asks only across files.
pub fn same_module(a: *TranslationUnit?, b: *TranslationUnit?) -> bool {
    if a == &null || b == &null {
        return false
    }

    return same_module_dir(tu_module_dir(a), tu_module_dir(b))
}

/// Two module directories (module_dir_of_path) name one module. "" is no
/// module, never equal to anything, itself included. The preprocessor asks
/// this for a `prot` macro before any TU is stamped.
pub fn same_module_dir(const a: string, const b: string) -> bool {
    return !a.is_empty() && a == b
}

/// `edge`, an import written in `src`, re-exports what it brings in to
/// `importer`: it is `pub`, or it is `prot` and `importer` is a file of
/// src's module (imports.mdx: a `prot import` is for the sibling files of
/// the module). Names (ImportResolution, MemberLookup) and extensions
/// (SemaContext::_build_ext_visible) ask this one rule; answering `prot`
/// without the module test let every importer of a module.k call what it
/// imported only for its own files.
pub fn reexports_to(edge: *Decl?, src: *TranslationUnit, importer: *TranslationUnit?) -> bool {
    if edge == &null {
        return false
    }

    if edge->is_public() {
        return true
    }

    return edge->is_protected() && same_module(src, importer)
}

/// Target `t` of `src`'s overlay is surface to `importer`: the import that
/// brought it re-exports there (reexports_to). Never src's `cxx`, which is
/// bound per file from all its ffi imports with the first as origin:
/// `cxx::std` exists only in a file that imports a C++ header itself.
pub fn target_reexports_to(t:        *OverlayTarget?,
                           src:      *TranslationUnit,
                           importer: *TranslationUnit?) -> bool {
    if t == &null {
        return false
    }

    if t->decl != &null && t->decl == src->cxx_module {
        return false
    }

    return reexports_to(t->origin, src, importer)
}

/// The visibility an unmarked top-level declaration of `tu` has: Public
/// under the old rule (-fdefault-visibility=pub, builtin, std, a C/C++
/// header), else Protected in a module and Private outside one.
pub fn tu_default_vis(tu: *TranslationUnit?) -> VisibilityKind {
    if tu == &null || tu->is_foreign || is_null_addr(tu->ctx) {
        return VisibilityKind::Public
    }

    var *ci = tu->ctx->ci
    // No invocation is a tool driving the AST on its own (ParseAPI): no
    // flag was given either way, and refusing nothing is the safe answer.
    if is_null_addr(ci) || ci->lang.default_vis_pub {
        return VisibilityKind::Public
    }

    if is_library_tu(tu) {
        return VisibilityKind::Public
    }

    if tu_module_dir(tu).is_empty() {
        return VisibilityKind::Private
    }

    return VisibilityKind::Protected
}

/// The decl an overlay target stands for: its own, or its cell's first.
pub fn overlay_target_decl(t: *OverlayTarget?) -> *Decl? {
    if t == &null {
        return &null
    }

    if t->decl != &null {
        return t->decl
    }

    if t->cell != &null && unwrap!(t->cell)->size() > 0 {
        return unwrap!(t->cell)->get(0)
    }

    return &null
}

/// The file an overlay target's decl lives in, or null.
pub fn overlay_target_tu(t: *OverlayTarget?) -> *TranslationUnit? {
    var *d? = overlay_target_decl(t)
    if d == &null {
        return &null
    }

    return tu_of(d->semantic_dc)
}

/// `t`, folded into `from`'s overlay, can be named from `from`: it is
/// public, or protected and declared in `from`'s module. A private one is
/// another file's, never visible. N's R047E and I's fold (an unreachable
/// target yields to a reachable one) ask this one rule.
pub fn overlay_target_visible(t: *OverlayTarget, from: *TranslationUnit?) -> bool {
    if t->vis == OverlayVisibility::Public {
        return true
    }

    return t->vis == OverlayVisibility::Protected && same_module(overlay_target_tu(t), from)
}

/// Why overlay target `t` is out of reach from a file it is not visible
/// to, from "is" on (not_visible_reason with `t`'s facts): what R047E says
/// at a use of the name, and what a near miss of it says instead of "did
/// you mean".
pub fn overlay_target_hidden_why(t: *OverlayTarget) -> string {
    var *d?     = overlay_target_decl(t)
    var written = VisibilityKind::None
    if d != &null {
        written = d->visibility
    }

    return not_visible_reason(
        written,
        t->vis == OverlayVisibility::Protected,
        !tu_module_dir(overlay_target_tu(t)).is_empty(),
    )
}

/// `d` is declared in builtin or std (is_library_tu of the file its
/// lexical scope, else its semantic one, is in).
pub fn decl_in_library(d: *Decl?) -> bool {
    if d == &null {
        return false
    }

    var *dc? = d->lexical_dc
    if dc == &null {
        dc = d->semantic_dc
    }

    return is_library_tu(tu_of(dc))
}

/// The TranslationUnit scope `dc` is in, or null (DeclFacts::tu_of).
pub fn tu_of_scope(dc: *DeclContext) -> *TranslationUnit? {
    return tu_of(dc)
}

/// What `d` is when it writes no visibility keyword, `home` being the
/// file it is relative to (a member's class's file: a generic instance's
/// members are minted wherever it is used; null for `d`'s own). A macro
/// is in no scope, so its file must be `home`.
pub fn default_visibility_of(d: *Decl?, home: *TranslationUnit? = null) -> VisibilityKind {
    if d == &null {
        return VisibilityKind::Public
    }

    // the file's default, what MacroTable::find checks
    if isa<Declarations::MacroDecl>(d) {
        return tu_default_vis(home)
    }

    var *dc? = d->semantic_dc
    if dc == &null {
        return VisibilityKind::Public
    }

    // No visibility of their own: a variant is its enum's, a requirement
    // its interface's, and a namespace or an `extend` block only groups
    // what it holds, each member answering for itself.
    if isa<Declarations::EnumVariantDecl>(d)
        || isa<Declarations::ModuleDecl>(d)
        || isa<Declarations::ExtensionDecl>(d) {
        return VisibilityKind::Public
    }

    if dc->dc_kind == DeclContextKind::Interface {
        return VisibilityKind::Public
    }

    var *owner? = dc->owner_decl()
    // A struct is its fields: what it declares is `pub` unless marked,
    // wherever the struct is (an `extend` of it answers below, by its file).
    if owner != &null && isa<Declarations::StructDecl>(owner) {
        return VisibilityKind::Public
    }

    var *tu? = if (home != &null) => (home) else => tu_of_scope(dc)
    var td   = tu_default_vis(tu)
    if dc->dc_kind == DeclContextKind::Extension {
        if td == VisibilityKind::Public {
            return VisibilityKind::Public
        }

        // An `extend X impl I` block's members implement I, and a use of
        // the conformance reaches them from any file that can name X and I.
        var *ext? = dyn_cast_if_present<Declarations::ExtensionDecl>(owner)
        if ext != &null && ext->implements.size() > 0 {
            return VisibilityKind::Public
        }

        return td
    }

    if td == VisibilityKind::Public {
        // The old rule: a class's variables are private, all else public.
        if owner != &null
            && isa<Declarations::ClassDecl>(owner)
            && (isa<Declarations::FieldDecl>(d) || isa<Declarations::VariableDecl>(d)) {
            return VisibilityKind::Private
        }

        return VisibilityKind::Public
    }

    return td
}

/// `f` is visible to C or C++ outside its own TU: an `ffi` declaration, or
/// a function no enclosing scope makes private, written or by default.
/// `internal` still reaches the module's header (another file of the
/// module includes it), so only `priv`, or a function local to another,
/// keeps it in its TU. Anything that crosses is declared by other TUs from
/// its written signature alone (a header, a declaration-only redeclaration,
/// another run's import), so a fact inferred from its body must not change
/// how it is called.
pub fn fn_crosses_tu(f: *Declarations::FunctionDecl?) -> bool {
    if f == &null {
        return false
    }

    if f->has_ffi_linkage() {
        return true
    }

    // A requirement is no C++ function: its witness thunk is, inside the
    // witness the conformance emits, and the conformer answers for itself.
    var *fdc? = f->semantic_dc
    if fdc != &null && fdc->dc_kind == DeclContextKind::Interface {
        return false
    }

    var d: *Decl = f
    while !is_null_addr(d) {
        var v = d->visibility
        if v == VisibilityKind::None {
            // A redeclaration chain says it once (AccessCheck::_effective).
            var *fd? = dyn_cast<Declarations::FunctionDecl>(d)
            if fd != &null && fd->canonical_decl() != &null {
                v = fd->canonical_decl()->visibility
            }

            if v == VisibilityKind::None && fd != &null && fd->first_decl() != &null {
                v = fd->first_decl()->visibility
            }
        }

        // Unmarked is the documented default, not `pub`: `priv` outside a
        // module, `prot` in one.
        if v == VisibilityKind::None {
            v = default_visibility_of(d)
        }

        if v == VisibilityKind::Private {
            return false
        }

        var *dc? = d->semantic_dc
        if dc == &null {
            return true
        }

        if dc->is_function() {
            return false
        }

        if dc->is_translation_unit() {
            return true
        }

        var *owner? = dc->owner_decl()
        if owner == &null {
            break
        }

        d = unwrap!(owner)
    }

    return true
}

/// `d` is an operator (`op +`, `op ==`, `op panic`, ...). What C++ sees of
/// an unmarked one stays public whatever its default: C++ reaches them
/// through probes (a `requires`, the panic helpers' `op panic` test), which
/// turn false silently on a private member instead of failing, so a C++
/// host would quietly behave unlike the Kairo program (InterfaceEmitter::
/// _cxx_vis, EmitPlan::_hidden). Kairo itself still checks the default.
pub fn is_operator_fn(d: *Decl) -> bool {
    var *f? = dyn_cast<Declarations::FunctionDecl>(d)
    return f != &null && f->is_operator
}

/// The keyword that spells `v`; None (nothing written) reads as `pub`, the
/// widest, since callers word a written keyword or a widest-case result.
pub fn visibility_word(v: VisibilityKind) -> string {
    match v {
        case VisibilityKind::Private {
            return "priv"
        } case VisibilityKind::Protected {
            return "prot"
        } case VisibilityKind::Internal {
            return "internal"
        } default {
            return "pub"
        }
    }
}

/// Why an imported name is out of reach (R047E), from "is" on: `written`
/// is its keyword as written (None for the file's default), `is_prot` the
/// visibility it ended with is `prot`, `in_module` its file has a module.k
/// above it. Names (NameResolution) and named macro imports (the
/// preprocessor) word it alike.
pub fn not_visible_reason(written: VisibilityKind, is_prot: bool, in_module: bool) -> string {
    if written == VisibilityKind::Protected {
        return if (in_module) => ("is declared protected: visible only in the files of its module")
               else => "is declared protected, and its file is in no module: visible only in its file"
    }

    if written == VisibilityKind::None {
        return if (is_prot) => ("is protected to its module: a declaration with no visibility keyword is 'prot' in a module")
               else => "is private to its file: a declaration with no visibility keyword is 'priv' when its file has no module.k above it"
    }

    return "is declared private in its module"
}
