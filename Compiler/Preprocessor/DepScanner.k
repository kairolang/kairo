/// --- The Kairo Project -------------------- Preprocessor/DepScanner.k --- ///
///
///   Builds the import DAG from the entry file, on one thread.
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

import AST::LangItems::LangAttrs
import Location::SourceManager::{
    FileID,
    SourceManager,
}
import Location::SourceRange::SourceRange
import Preprocessor::ImportPlace::resolve_import_place
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Preprocessor::StreamCursor::StreamCursor
import Preprocessor::TokenSource::TokenSource
import Resolution::ImportProbe::{
    ImportResolver,
    ModuleResolution,
}
import Resolution::ModulePath::ModulePath
import Support::FileIO::Path::Path
import Support::TimeReport::TimeRegion
import Token::IdentifierToken::IdentifierToken
import Token::TokenCacheManager::TokenCacheManager
import Token::TokenKind::TokenKind
import Token::TokenText::TokenText

// FIXME: on a big project root with many files, DepScanner makes a lot of
//        temporary allocations (178k with 280k files) which adds up to a
//        significant portion of the runtime (848ms of 2.5s total).
//
// This is mostly due to the map/set usage in DepGraph and the temporary
//     vectors/strings in scan_import. We should optimize this by using more
//     efficient data structures (e.g. flat_hash_map) and by reusing memory
//     where possible (e.g. string interning for module paths).

pub struct DepEdge {
    var from_fid:       u32
    var to_fid:         u32
    var to_module_path: ModulePath
}

/// `fids` in ascending order. A wave dispatches its files in this order, and
/// diagnostics print in the order the files were dispatched, so it cannot
/// depend on the order the set was filled in.
pub fn sorted_fids(const fids: {u32}) -> [u32] {
    var out: [u32]
    out.reserve(fids.size())
    for fid in fids {
        out.push(fid)
    }

    out.sort()
    return out
}

pub class DepGraph {
    pub var deps:                {u32: {u32}} ///< fid -> fids it depends on
    pub var rdeps:               {u32: {u32}} ///< fid -> fids that depend on it
    pub var in_degree:           {u32: i32} ///< fid -> number of deps, as scanned (WaveExecutor counts down its own copy)
    pub var mod_paths:           {u32: ModulePath} ///< fid -> its module path
    pub var all_fids:            {u32} ///< every fid in the graph
    pub var depth_exceeded_path: string            = "" ///< "" = under budget; else first file that hit --cmax-import-depth
    /// Every import cycle the scan met, one per edge that closes one: the
    /// files on it in import order, each importing the next and the last
    /// importing the first (a self-import is one file). The edge from the
    /// last back to the first is NOT in deps: see _scan_one_import.
    pub var cycles: [[u32]]
    /// Files that write `@create` / `@destroy`. The sugar lowers to
    /// alloc.k's create / destroy with no import written, so the
    /// preprocessor adds alloc.k to the graph for each of them: the scan
    /// is the one place every token of every file is seen before the walk.
    pub var alloc_sugar: {u32}
    /// Files that name `f256` / `f512` (the type keyword, a literal with
    /// the suffix, or the class name `F256` / `F512`), one set each. Their
    /// classes (num/f256_t.k, f512_t.k) and the engine under them are four
    /// large builtin files, so the root does not re-export them: the
    /// preprocessor adds them to the graph only for a program that has one
    /// of these, as alloc.k for `@create`.
    pub var f256_users: {u32}
    pub var f512_users: {u32}
    /// Files that name `f128`: num/f128_ext.k (f128's methods, whose sqrt
    /// and fma run the same engine) is added for them the same way.
    pub var f128_users: {u32}
    /// Files that name `f8e4m3` or `f8e5m2` (the keyword, or the class
    /// name `F8E4M3` / `F8E5M2`; neither has a literal suffix):
    /// std/rt/Float8.k, the two classes C++ spells them as, is added for
    /// them the same way.
    pub var f8_users: {u32}

    fn add_node(self, fid: u32, const path: ModulePath) {
        if !self.all_fids.contains(fid) {
            self.all_fids.insert(fid)
            self.deps[fid]      = HashSet<u32>()
            self.rdeps[fid]     = HashSet<u32>()
            self.in_degree[fid] = 0
            self.mod_paths[fid] = path.copy()
        }
    }

    fn add_edge(self, from: u32, to: u32) {
        var out_edges = self.deps.get_or_default(from)
        if !out_edges->contains(to) {
            out_edges->insert(to)
            self.rdeps.get_or_default(to)->insert(from)
            self.in_degree[from] += 1
        }
    }

    fn roots(self) -> [u32] {
        var result: [u32]
        for fid in sorted_fids(self.all_fids) {
            if self.in_degree[fid] == 0 {
                result.push(fid)
            }
        }

        return result
    }
}

pub class DepScanner {
    priv var _sm:        *SourceManager
    priv var _tcm:       *TokenCacheManager
    priv var _resolver:  *ImportResolver
    priv var _sym_table: *PreprocessorSymbolTable
    priv var _visiting:  llvm::DenseSet<u64> ///< cycle detection; membership only, so hash order is fine (`fid as u64`: clear of the reserved keys)
    priv var _stack:     [u32] ///< _visiting in visit order: a cycle's files, read back off it
    priv var _max_depth: i32                      = 512 ///< --cmax-import-depth; 0 = unlimited
    /// What an earlier preprocess() of the batch scanned. A fid in it is
    /// followed through its recorded edges, never rescanned: a walked file's
    /// rescan resolved its imports to itself: a self-edge, which no wave
    /// clears, so nothing that imports it was ever walked.
    priv var _known: *DepGraph? = null

    fn DepScanner(self,
                  sm:               *SourceManager,
                  tcm:              *TokenCacheManager,
                  resolver:         *ImportResolver,
                  sym_table:        *PreprocessorSymbolTable,
                  max_import_depth: i32 = 512) {
        self._sm        = sm
        self._tcm       = tcm
        self._resolver  = resolver
        self._sym_table = sym_table
        self._max_depth = max_import_depth
    }

    fn set_known(self, known: *DepGraph) {
        self._known = known
    }

    /// entry point - builds the full dep graph rooted at entry_fid
    fn build_graph(self, entry_fid: u32, const entry_path: ModulePath) -> DepGraph {
        var _t = TimeRegion("DepScan")

        var graph = DepGraph()
        self.visit(entry_fid, entry_path, &graph, 0)
        return graph
    }

    /// folds an out-of-band dependency (--force-include) into the
    /// graph as if every TU implicitly imported it, at global scope.
    /// Its own import chain gets a fresh depth budget (depth 0) it
    /// does not inherit whatever depth the requesting TU is at.
    fn add_root_dependency(self, fid: u32, graph: *DepGraph) {
        self.visit(fid, ModulePath(), graph, 0)
    }

    /// folds a MODULE (named, not a file path) into the graph as a root.
    ///
    /// The prelude's path. One difference from add_root_dependency and
    /// it is the whole reason this exists: the module's CANONICAL path
    /// comes back from the resolver, so its files carry their root's
    /// leading segment. add_root_dependency passes an EMPTY
    /// ModulePath, which is right for --force-include (a bare file
    /// folded in at global scope) and wrong for a module: the
    /// lang-item fill keys on the qualified path, and an empty one
    /// would make `builtin::Vector` unaddressable.
    ///
    /// ### Returns
    /// the module's fid, or u32::MAX when it does not resolve (0 is
    /// a real fid: the first file loaded). Silent on a
    /// miss, as everything else in the scanner is: the PP walk
    /// re-resolves and owns the diagnostic.
    fn add_module_dependency(self, segments: [string], graph: *DepGraph) -> u32 {
        var dep = self.resolve_segments(segments, false, Path(), Path(), false)
        if dep.fid == u32::MAX {
            return u32::MAX
        }

        self.visit(dep.fid, dep.mod_path, graph, 0)
        return dep.fid
    }

    /// `fid`'s module path in the known graph; empty for a fid it holds only
    /// as the target of an edge (an import past the depth limit is no node).
    priv fn _known_mod_path(self, fid: u32) -> ModulePath {
        var hit = unwrap!(self._known)->mod_paths.get(fid)
        if hit != null {
            return (*hit).copy()
        }

        return ModulePath()
    }

    priv fn visit(self, fid: u32, const mod_path: ModulePath, graph: *DepGraph, depth: u32) {
        if graph->all_fids.contains(fid) {
            return
        }

        if self._visiting.contains(fid as u64) { // cycle (_scan_one_import drops its edge)
            return
        }

        if self._max_depth > 0 && (depth as i32) > self._max_depth {
            if graph->depth_exceeded_path.is_empty() {
                graph->depth_exceeded_path = self._sm->get_filename(fid)
            }

            return
        }

        if self._known != &null && self._known->all_fids.contains(fid) {
            graph->add_node(fid, self._known->mod_paths[fid])
            for dep in sorted_fids(self._known->deps[fid]) {
                self.visit(dep, self._known_mod_path(dep), graph, depth + 1)
                graph->add_edge(fid, dep)
            }

            return
        }

        graph->add_node(fid, mod_path)
        self._visiting.insert(fid as u64)
        self._stack.push(fid)
        finally {
            self._visiting.erase(fid as u64)
            self._stack.pop()
        }

        var stream = self._tcm->open_scan_stream(fid)
        if stream.lexer == &null {
            return
        }

        finally {
            self._tcm->close_scan_stream(&stream)
        }

        var src  = TokenSource(unwrap!(stream.lexer))
        var cur  = StreamCursor(&src, &null)          // scan-only: silent
        var prev = TokenKind::TkUnknown

        while !src.at_eof() {
            var k = src.peek(0).kind
            if k == TokenKind::TkEof {
                break
            }

            if k == TokenKind::KwFfi {
                self._skip_ffi_stream(&src)
                continue
            }

            // visibility prefix: DAG cares only about `<vis> import`
            if k == TokenKind::KwPub || k == TokenKind::KwPriv || k == TokenKind::KwProt {
                if src.peek(1).kind == TokenKind::KwImport {
                    src.next() // drop vis keyword
                    self._scan_one_import(&cur, fid, graph, depth)
                    continue
                }

                src.next()
                continue
            }

            if k == TokenKind::KwImport {
                self._scan_one_import(&cur, fid, graph, depth)
                continue
            }

            // An allocation attribute (`@create`, `@free`, ...,
            // `@set_scoped_allocator`): spelled as the parser matches them. A
            // macro that expands to one is not seen here (the scan does not
            // expand); such a file needs the import written.
            if k == TokenKind::OpAt && src.peek(1).kind == TokenKind::LitIdentifier {
                var an = TokenText::spelling(src.peek(1), self._tcm)
                if LangAttrs::uses_alloc_module(an) {
                    graph->alloc_sugar.insert(fid)
                }
            }

            // `f128` / `f256` / `f512`: the keyword, or a literal's suffix
            // (`1.5f256`). A hex literal whose last digits spell one
            // (`0xf256`) is a false positive, which only costs the load.
            // The class names (`F256`, `F8E4M3`, ...) count too, unless
            // they follow `::` or `.` (`Kind::F256` is some other
            // declaration's member). Like the sugar, a macro that expands
            // to one is not seen.
            if k == TokenKind::AtF256 {
                graph->f256_users.insert(fid)
            } else if k == TokenKind::AtF512 {
                graph->f512_users.insert(fid)
            } else if k == TokenKind::AtF128 {
                graph->f128_users.insert(fid)
            } else if k == TokenKind::AtF8E4M3 || k == TokenKind::AtF8E5M2 {
                graph->f8_users.insert(fid)
            } else if k == TokenKind::LitFloat || k == TokenKind::LitInt {
                var w = DepScanner::_wide_float_suffix(
                    TokenText::spelling(src.peek(0), self._tcm),
                )

                if w == 256 {
                    graph->f256_users.insert(fid)
                } else if w == 512 {
                    graph->f512_users.insert(fid)
                } else if w == 128 {
                    graph->f128_users.insert(fid)
                }
            } else if k == TokenKind::LitIdentifier
                && prev != TokenKind::OpColonColon
                && prev != TokenKind::OpDot {
                var c: u32 = 0
                var n      = src.peek(0).range.size()
                if n == 4 || n == 6 {
                    c = DepScanner::_wide_float_class(
                        TokenText::spelling(src.peek(0), self._tcm),
                    )
                }

                if c == 256 {
                    graph->f256_users.insert(fid)
                } else if c == 512 {
                    graph->f512_users.insert(fid)
                } else if c == 8 {
                    graph->f8_users.insert(fid)
                }
            }

            prev = k
            src.next() // everything else: skip
        }

        // PERF: this loop runs to EOF, so every file is FULLY tokenized here
        // and fully tokenized again by the walk: two complete lexes of the
        // same bytes, confirmed by DepScan.Lex and Walk.Lex reporting
        // identical call counts under --time-passes. The scan's tokens are
        // then discarded (open_scan_stream deliberately never touches _slots).
        //
        // Two ways out, neither taken here because both are decisions, not
        // cleanups:
        //   1. Stop at the first token that cannot begin an import. Costs
        //      nothing, but only legal if the grammar pins imports to the file
        //      prologue, which it currently does not, since PPWalker handles
        //      `import` anywhere in its main loop.
        //   2. Keep the scan's TokenBuffer + ImmediateTable and have the walk
        //      read from it instead of re-lexing. Needs the walk's macro
        //      expansion to write into a separate output buffer rather than
        //      assuming it owns the input stream.
    }

    /// 256 or 512 when `sp` is `F256` / `F512`, 8 when it is `F8E4M3` /
    /// `F8E5M2`, else 0. The caller spells out only a 4- or 6-byte
    /// identifier, so the common identifier costs one length test.
    priv static fn _wide_float_class(const sp: string) -> u32 {
        if sp == "F256" {
            return 256
        }

        if sp == "F512" {
            return 512
        }

        if sp == "F8E4M3" || sp == "F8E5M2" {
            return 8
        }

        return 0
    }

    /// 128, 256 or 512 when `sp` ends in `f128` / `f256` / `f512` (either
    /// case of the `f`), else 0.
    priv static fn _wide_float_suffix(const sp: string) -> u32 {
        var n = sp.size()
        if n < 5 {
            return 0
        }

        var f = sp.data()[n - 4]
        if f != ('f' as u8) && f != ('F' as u8) {
            return 0
        }

        var a = sp.data()[n - 3]
        var b = sp.data()[n - 2]
        var c = sp.data()[n - 1]
        if a == ('2' as u8) && b == ('5' as u8) && c == ('6' as u8) {
            return 256
        }

        if a == ('5' as u8) && b == ('1' as u8) && c == ('2' as u8) {
            return 512
        }

        if a == ('1' as u8) && b == ('2' as u8) && c == ('8' as u8) {
            return 128
        }

        return 0
    }

    /// Whether `fid` writes an `ffi "lang" import` anywhere, a branch the
    /// walk drops included. A lex of its own: the walk asks before it has
    /// read the rest of the file, and a header imported below a `defined!`
    /// still answers it. True when the file cannot be read, which leaves
    /// that `defined!` undecided.
    pub static fn has_ffi_import(tcm: *TokenCacheManager, fid: u32) -> bool {
        var stream = tcm->open_scan_stream(fid)
        if stream.lexer == &null {
            return true
        }

        finally {
            tcm->close_scan_stream(&stream)
        }

        var src = TokenSource(unwrap!(stream.lexer))
        while !src.at_eof() {
            var k = src.peek(0).kind
            if k == TokenKind::TkEof {
                break
            }

            if k == TokenKind::KwFfi {
                if DepScanner::_ffi_head(&src) == TokenKind::KwImport {
                    return true
                }

                continue
            }

            src.next()
        }

        return false
    }

    /// Consumes `ffi` and its language string; the kind of what they apply
    /// to is then peek(0).
    priv static fn _ffi_head(src: *TokenSource) -> TokenKind {
        src->next() // ffi
        if src->peek(0).kind == TokenKind::LitString { // "lang"
            src->next()
            // `ffi "c++"` NEWLINE `import "h"`: S064E in the walk, which
            // reads it as one line (PPWalker::_handle_ffi); so does the scan.
            while src->peek(0).kind == TokenKind::TkNewLine {
                src->next()
            }
        }

        return src->peek(0).kind
    }

    priv fn _skip_ffi_stream(self, src: *TokenSource) {
        var k = DepScanner::_ffi_head(src)
        if k == TokenKind::KwImport {
            // ffi "lang" import "hdr" ; no fid dep, drop to terminator
            while !src->at_eof() {
                var t = src->next()
                if t.kind == TokenKind::OpSemicolon {
                    break
                }

                if t.kind == TokenKind::TkNewLine { // VERIFY: is `;` mandatory
                    break
                }

                // on ffi imports? if yes,
                // delete this line
            }

            return
        }

        if k == TokenKind::OpLBrace {
            var depth: i32 = 0
            while !src->at_eof() {
                var t = src->next()
                if t.kind == TokenKind::OpLBrace {
                    depth += 1
                }

                if t.kind == TokenKind::OpRBrace {
                    depth -= 1
                    if depth == 0 {
                        return
                    }
                }
            }

            return
        }

        // ffi "lang" <single decl> nothing here creates a dep; let the walk skip it
    }

    /// drives the shared grammar, resolves, recurses, adds the edge.
    priv fn _scan_one_import(self,
                             cur:      *StreamCursor,
                             from_fid: u32,
                             graph:    *DepGraph,
                             depth:    u32) {
        var spec = cur->parse_import_spec()
        if !spec.ok {
            return
        }

        // trailing `;`
        if cur->ig_kind() == TokenKind::OpSemicolon {
            cur->ig_bump()
        }

        var segs: [string]
        for var i: usize = 0; i < spec.segments.size(); ++i {
            segs.push(TokenText::spelling(spec.segments[i], self._tcm))
        }

        if segs.size() == 0 {
            return
        }

        // Which segments name the FILE: a bang on the last segment drops
        // it (the macro name) unless the import is a wildcard or braced;
        // resolve_import_place then takes the longest prefix that names a
        // module, the rest being symbols in it.
        //
        // Resolution is keyed on the IMPORTING file's directory and on the
        // form's one place, so the graph reaches the same files the PP walk
        // will: FileImportIndex::_resolve applies the same rule, the plain
        // form's migration fallback included, through resolve_import_place.
        var from_dir = self._sm->get_file_dir(from_fid)
        var has_dir  = from_dir.full_path().size() > 0

        if spec.last_seg_is_macro && !(spec.is_wildcard || spec.items.size() > 0) {
            segs.pop() // last seg is the macro name
            if segs.size() == 0 {
                return
            }
        }

        // Silent: the PP walk re-resolves through the same rule and owns
        // every diagnostic.
        var place = resolve_import_place(
            self._resolver,
            self._sm,
            spec.kind,
            segs,
            from_dir,
            has_dir,
            &null,
            SourceRange::invalid(),
        )

        if !place.found {
            return
        }

        var dep = Self::DepResult()
        dep.fid      = place.fid
        dep.mod_path = self.segments_to_module_path(place.canonical)

        // A BACK edge (its target is still on the scan's stack, so this
        // import closes a cycle: `a` imports `b` imports `a`, or a file that
        // imports itself) is recorded and left out of the graph. A cycle
        // is an error (modules.mdx, Circular Dependencies), which the
        // preprocessor reports from `cycles`. The edge stays out so the
        // waves still walk every file: with it, each file on the cycle waits
        // on another, none is ever walked, and the cycle would vanish
        // from the build with exit 0: no error, and no file to point one at.
        if self._visiting.contains(dep.fid as u64) {
            var cyc: [u32]
            var on         = false
            for var i: usize = 0; i < self._stack.size(); ++i {
                if self._stack[i] == dep.fid {
                    on = true
                }

                if on {
                    cyc.push(self._stack[i])
                }
            }

            graph->cycles.push(cyc)
            return
        }

        self.visit(dep.fid, dep.mod_path, graph, depth + 1)
        graph->add_edge(from_fid, dep.fid)
    }

    struct DepResult {
        /// u32(-1) when unresolved. Not 0: that is the first file loaded,
        /// an input a later input may import (`kairo foo.k main.k`).
        var fid: u32
        /// The resolution's CANONICAL identity (segments from the owning
        /// search root), never the written spelling. It becomes the file's
        /// ASTContext::module_base and, from there, its C++ namespace path,
        /// so it is a property of where the file lives, not of whoever
        /// imported it first.
        var mod_path: ModulePath
    }

    priv fn resolve_segments(self,
                             segments:       [string],
                             in_dir:         bool,
                             const dir:      Path,
                             const from_dir: Path,
                             has_from:       bool) -> Self::DepResult {
        var result = Self::DepResult()
        result.fid = u32::MAX

        if segments.size() == 0 {
            return result
        }

        var rr: ModuleResolution
        if in_dir {
            rr = self._resolver->resolve_module_in(segments, dir)
        } else {
            rr = self._resolver->resolve_module_rel(
                segments,
                from_dir,
                has_from,
            )
        }

        if !rr.found {
            return result
        }

        var fid = self._sm->load_file(rr.path)
        if fid != (u32::MAX as FileID) {
            result.fid      = fid
            result.mod_path = self.segments_to_module_path(rr.canonical)
        }

        return result
    }

    priv fn segments_to_module_path(self, segments: [string]) -> ModulePath {
        var path = ModulePath()
        for *seg in segments {
            var ident = IdentifierToken()
            ident.name  = self._sym_table->intern(seg->copy())
            ident.token = &null
            path.segments.push(ident)
        }

        return path
    }
}
