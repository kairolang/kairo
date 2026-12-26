/// --- The Kairo Project ------------------- Preprocessor/ImportPlace.k --- ///
///
///   Where an import's path leads: the one resolution rule the dependency
///   scan (DepScanner) and the PP walk (FileImportIndex) both apply, so the
///   graph reaches exactly the files the walk resolves.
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

import AST::Node::Declarations::ImportKind
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Engine::DiagEngine
import Diagnostic::Registry::DiagID
import Location::SourceManager::{
    FileID,
    SourceManager,
}
import Location::SourceRange::SourceRange
import Resolution::ImportProbe::{
    ImportResolver,
    ModuleResolution,
}
import Resolution::SearchRoot::join_import_segments
import Support::Ascii::copy_strings
import Support::FileIO::FileSystem::FileType
import Support::FileIO::Path::Path

/// The file an import path names, and how it was reached.
pub struct ImportPlace {
    var found:     bool  = false
    var fid:       u32   = u32::MAX ///< the loaded file; u32::MAX when not found (0 is a file: the first input)
    var seg_count: usize = 0 ///< leading segments that name the file; the rest name symbols in it
    /// The file's module path from its owning search root: its identity,
    /// whatever anchor the import was written with.
    var canonical: [string]
    /// A plain import only the importing file's directory answered
    /// (Compiler/Spec/Imports.md#migration); the walk reports R068E.
    var legacy_sibling: bool = false
    /// No file has the path; `fid` lies where it leads and pins another
    /// (ImportResolver::pinned_place_refusal, which the walk reports).
    var by_place: bool = false
    /// `module::` in a file with no module.k at or above it; the walk
    /// reports R069E.
    var no_module_root: bool = false
    /// The module's other files, loaded: every file that pins the path
    /// (Compiler/Spec/Imports.md#module-pinning). Each gets an import edge.
    var extra_fids: [u32]
}

/// `place` without the importing file `fid`: a file that pins a path and
/// imports it gets the module's other files, never an edge to itself.
pub fn drop_importer(place: *ImportPlace, fid: u32) {
    var keep: [u32]
    for *f in place->extra_fids {
        if *f != fid {
            keep.push(*f)
        }
    }

    if place->fid == fid && keep.size() > 0 {
        place->fid = keep.remove(0)
    }

    place->extra_fids = keep
}

/// On the report `b` of a plain import of `segs` that failed, in the directory
/// `from`: the file that pins the longest prefix of the path, and why no
/// import finds it. The first `found` segments name a file, so only a longer
/// prefix counts: the import takes the longest that is a module.
pub fn note_unfound_pin(b:          *DiagBuilder,
                        res:        *ImportResolver,
                        const segs: [string],
                        found:      usize,
                        const from: string) {
    var path = copy_strings(segs)
    while path.size() > found {
        if _note_pinned_in_checkout(b, res, path, from) || _note_claiming_file(b, res, path) {
            return
        }

        path.remove(path.size() - 1)
    }
}

/// The file that pins `segs` under one of the compiler's own libraries without
/// being a file of it. False when there is none.
priv fn _note_claiming_file(b: *DiagBuilder, res: *ImportResolver, const segs: [string]) -> bool {
    var claims = res->claiming_file(segs)
    if claims.is_empty() {
        return false
    }

    b->note(
        f"'{claims}' pins module '{join_import_segments(segs)}', but '{segs[0]}' is one of the compiler's own libraries, and only a file of that library pins a path under it",
    )

    return true
}

/// The file that pins `segs` in a checkout below a search directory, which is
/// not searched, and the -I that finds it if one does. False when there is
/// none.
priv fn _note_pinned_in_checkout(b:          *DiagBuilder,
                                 res:        *ImportResolver,
                                 const segs: [string],
                                 const from: string) -> bool {
    var hit? = res->pinned_in_checkout(segs, from)
    if hit == null {
        return false
    }

    var dir = hit.checkout[0..hit.checkout.size() - 1].copy()
    var advice = if (hit.search.is_empty()) => ("") else => f"; pass '-I {hit.search}'"
    b->note(
        f"'{hit.path}' pins module '{join_import_segments(segs)}', but it lies in '{dir}', a checkout of its own (it holds a .git), which is not searched{advice}",
    )

    return true
}

/// Resolves `segs`, written with anchor `kind` in a file whose directory
/// is `dir` (`has_dir` false for a file with none).
///
/// Each form looks in one place: the search roots (plain), `dir`
/// (`self::`) or the module root at or above `dir` (`module::`). The
/// longest prefix of `segs` that names a module wins; the segments past it
/// name symbols. A file that pins another path than the one its place
/// spells answers only when nothing else does (`by_place`). A plain import
/// no search root answers is retried in `dir` alone, after every root has
/// missed every prefix, so a root answer is never overridden by it.
///
/// With `diag`, each prefix the resolver finds ambiguous is reported at
/// `at` (R017E across two search directories, R005E for `foo.k` beside
/// `foo/module.k`) as it is met; with null, nothing is reported. Reads the
/// resolver and loads the file found; reports nothing else.
pub fn resolve_import_place(res:        *ImportResolver,
                            sm:         *SourceManager,
                            kind:       ImportKind,
                            const segs: [string],
                            const dir:  Path,
                            has_dir:    bool,
                            diag:       *DiagEngine?,
                            at:         SourceRange) -> ImportPlace {
    var out = ImportPlace()
    if segs.size() == 0 {
        return out
    }

    var in_dir = kind != ImportKind::Native
    var anchor = dir.copy()
    if kind == ImportKind::ModuleRelative {
        var mdir = if (has_dir) => (res->module_dir_of(dir.full_path())) else => ""
        if mdir.is_empty() {
            out.no_module_root = true
            return out
        }

        anchor = Path(mdir)
    } else if in_dir && !has_dir {
        return out
    }

    out = _import_place_greedy(
        res,
        sm,
        segs,
        in_dir,
        anchor,
        dir,
        has_dir,
        diag,
        at,
    )

    if (!out.found || out.by_place) && kind == ImportKind::Native && has_dir {
        var near = _import_place_greedy(
            res,
            sm,
            segs,
            true,
            dir,
            dir,
            has_dir,
            diag,
            at,
        )

        near.legacy_sibling = near.found
        if near.found && (!out.found || !near.by_place) {
            out = near
        }
    }

    return out
}

/// The longest prefix of `segs` that names a module and loads: in `dir`
/// alone (`in_dir`), else in the search roots relative to `from_dir`.
priv fn _import_place_greedy(res:            *ImportResolver,
                             sm:             *SourceManager,
                             const segs:     [string],
                             in_dir:         bool,
                             const dir:      Path,
                             const from_dir: Path,
                             has_from:       bool,
                             diag:           *DiagEngine?,
                             at:             SourceRange) -> ImportPlace {
    var out             = ImportPlace()
    var passed          = ModuleResolution{} // the longest prefix only a pinned file's place answers
    var passed_n: usize = 0
    var try_len         = segs.size()
    while try_len > 0 {
        var try_segs: [string]
        for var i: usize = 0; i < try_len; ++i {
            try_segs.push(segs[i].copy())
        }

        var rr: ModuleResolution
        if in_dir {
            rr = res->resolve_module_in(try_segs, dir)
        } else {
            rr = res->resolve_module_rel(try_segs, from_dir, has_from)
        }

        if rr.by_place {
            if !passed.found {
                passed   = rr.copy()
                passed_n = try_len
            }

            try_len -= 1
            continue
        }

        if rr.found && diag != &null {
            _report_ambiguous_place(diag, at, try_segs, rr)
        }

        if _load_place(sm, rr, try_len, &out) {
            return out
        }

        try_len -= 1
    }

    // Only now the toolchain libraries' pinned files: finding them reads the
    // library's whole tree.
    try_len = segs.size()
    while !in_dir && try_len > 0 {
        var try_segs: [string]
        for var i: usize = 0; i < try_len; ++i {
            try_segs.push(segs[i].copy())
        }

        if _load_place(sm, res->resolve_library_pin(try_segs), try_len, &out) {
            return out
        }

        try_len -= 1
    }

    out.by_place = _load_place(sm, passed, passed_n, &out)
    return out
}

/// Loads the files `rr` found into `out`, for an import whose first
/// `seg_count` segments it answers; false when there is none to load.
priv fn _load_place(sm:        *SourceManager,
                    const rr:  ModuleResolution,
                    seg_count: usize,
                    out:       *ImportPlace) -> bool {
    if !rr.found {
        return false
    }

    var fid = sm->load_file(rr.path)
    if fid == (u32::MAX as FileID) {
        return false
    }

    out->found     = true
    out->fid       = fid
    out->seg_count = seg_count
    out->canonical = copy_strings(rr.canonical)
    for const *p in rr.pin_set {
        var more = sm->load_file(Path::from_known(*p, FileType::regular_file))

        if more != (u32::MAX as FileID) && more != fid {
            out->extra_fids.push(more)
        }
    }

    return true
}

priv fn _report_ambiguous_place(diag:           *DiagEngine,
                                at:             SourceRange,
                                const try_segs: [string],
                                const rr:       ModuleResolution) {
    if rr.ambiguous && rr.cross_root {
        // Two unnamed search dirs hold one path. Qualifying cannot help: an
        // unnamed dir has no name to write. One file has to go, or be
        // pinned into a library of its own.
        diag->report(
            DiagCode(DiagID::R017E),
            at.start,
            f"ambiguous import '{join_import_segments(try_segs)}': it matches both '{rr.path.full_path()}' and '{rr.other_path.full_path()}', in two search directories; a search directory adds nothing to a module path, so no spelling tells them apart: remove or rename one, or pin one as a library with a module.k",
        ).first(at)->emit()
    }

    if rr.file_dir {
        // `foo.k` and `foo/module.k` in the one place this form looks. Each
        // would be module `foo`; the file answers so the import does not
        // cascade into "not found".
        diag->report(
            DiagCode(DiagID::R005E),
            at.start,
            f"ambiguous module '{join_import_segments(try_segs)}': both '{rr.path.full_path()}' and '{rr.dir_path.full_path()}' are that module; rename or remove one",
        ).first(at)->emit()
    }
}
