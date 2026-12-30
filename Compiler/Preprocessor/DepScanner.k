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

import AST::LangItems::{
    LangAttrs,
    LangIntrinsics,
    LowerTargets,
}
import AST::Node::Declarations::ImportKind
import Interop::Clang::BuiltinsSet::BuiltinsSet
import Interop::Clang::ClangBackend::ClangBackend
import Lexer::Immediate::{
    Immediate,
    ImmediateTable,
    next_string_segment,
}
import Location::SourceManager::{
    FileID,
    SourceManager,
}
import Location::SourceRange::SourceRange
import Preprocessor::ImportPlace::{
    drop_importer,
    resolve_import_place,
}
import Preprocessor::MacroTable::MacroTable
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Preprocessor::StreamCursor::StreamCursor
import Preprocessor::TokenSource::TokenSource
import Resolution::ImportProbe::{
    ImportResolver,
    ModuleResolution,
}
import Resolution::ModulePath::ModulePath
import Resolution::SearchRoot::join_import_segments
import Support::Ascii::copy_strings
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import Support::StrongComponents::strong_components
import Support::TimeReport::TimeRegion
import Token::IdentifierToken::IdentifierToken
import Token::Token::Token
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

/// What the preprocessor knows of an `eval if` condition before Sema folds
/// it. A condition made of `true`, `false`, `!`, `&&`, `||`, parentheses
/// and `defined!` is the preprocessor's to decide. One that reads anything
/// else is COND_SEMA, or COND_OPEN when it also asks `defined!`, and its
/// branches are walked as plain text. A `defined!` is decided when the name
/// is a Kairo macro, and in a file with no ffi import by the target's
/// predefined macros, which is all Sema asks there; else it is COND_OPEN:
/// one of the file's headers may define the name.
pub const COND_FALSE: u8 = 0
pub const COND_TRUE:  u8 = 1
pub const COND_OPEN:  u8 = 2
pub const COND_SEMA:  u8 = 3

/// An `eval if` branch as the walk treats it: BRANCH_LIVE is walked as any
/// other text; BRANCH_OPEN is walked, and an unknown macro in it is an
/// error only if Sema keeps the branch; BRANCH_DEAD is not walked at all;
/// BRANCH_SEMA is walked as BRANCH_LIVE, but whether it is kept is Sema's
/// to decide (a condition without `defined!`). An unknown macro, an
/// ambiguous one, a `compile_error!`, `compile_warn!` or `compile_note!` in
/// an OPEN or SEMA branch is reported only if Sema keeps the branch.
///
/// A branch has one BRANCH_* for its text and one for its macros. The text's
/// is decided only by a `defined!` of a Kairo macro or a -D name: a branch
/// decided by a literal or by the target's macros keeps its statements for
/// the parser, Sema and kfmt, and Sema drops them. Its macros' is decided
/// by every rule _cond_value knows: a `macro` in a branch DEAD for macros
/// defines nothing, and one in an OPEN or SEMA one is S109E: macros expand
/// before Sema folds, so it would exist whether the branch is kept or not.
pub const BRANCH_LIVE: u8 = 0
pub const BRANCH_OPEN: u8 = 1
pub const BRANCH_DEAD: u8 = 2
pub const BRANCH_SEMA: u8 = 3

/// The else-if chain a branch belongs to, as bits: CHAIN_TAKEN when the
/// condition of this branch or an earlier one is known true (every later
/// branch is dead), CHAIN_OPEN when one of them is not known, CHAIN_SEMA
/// when one of them is COND_SEMA.
pub const CHAIN_TAKEN: u8 = 1
pub const CHAIN_OPEN:  u8 = 2
pub const CHAIN_SEMA:  u8 = 4

/// Set from the chain's first condition when the `eval if` is written
/// `@unchecked`: its dead branches' imports are neither resolved nor loaded.
/// Carried by the macros' chain only, to every later branch of it.
pub const CHAIN_UNCHECKED: u8 = 8

/// `@unchecked` at peek(0) with an `eval if` after it (line breaks between):
/// the walk and the scan both read it before the `eval if`'s own tokens.
pub fn unchecked_eval_if_ahead(src: *TokenSource, tcm: *TokenCacheManager) -> bool {
    if src->peek(0).kind != TokenKind::OpAt
        || src->peek(1).kind != TokenKind::LitIdentifier
        || TokenText::spelling(src->peek(1), tcm) != LangAttrs::unchecked() {
        return false
    }

    var at: usize = 2
    while src->peek(at).kind == TokenKind::TkNewLine {
        at += 1
    }

    return src->peek(at).kind == TokenKind::KwEval && src->peek(at + 1).kind == TokenKind::KwIf
}

/// The BRANCH_* of a branch of chain `chain` that is not known dead.
pub fn branch_of_chain(chain: u8) -> u8 {
    if (chain & CHAIN_OPEN) != 0 {
        return BRANCH_OPEN
    }

    if (chain & CHAIN_SEMA) != 0 {
        return BRANCH_SEMA
    }

    return BRANCH_LIVE
}

/// The BRANCH_* of a branch whose condition is `v` (COND_*), in a chain
/// that is `chain` so far, and the chain's bits after it into `after`. A
/// chain already taken makes every later branch dead, whatever its
/// condition.
pub fn branch_of_cond(v: u8, chain: u8, @inout after: u8) -> u8 {
    after = chain
    if (chain & CHAIN_TAKEN) != 0 || v == COND_FALSE {
        return BRANCH_DEAD
    }

    if v == COND_SEMA {
        after = chain | CHAIN_SEMA
        return branch_of_chain(after)
    }

    if v == COND_TRUE {
        after = chain | CHAIN_TAKEN
        return branch_of_chain(chain)
    }

    after = chain | CHAIN_OPEN
    return BRANCH_OPEN
}

/// The fold of an `eval if` condition made of `true`, `false`, `!`, `&&`,
/// `||`, parentheses and `defined!(NAME)`, which the walk (PPWalker::
/// _cond_value) and the dependency scan (DepScanner::_branch_cond) both
/// run, each answering `defined!` its own way: `defined_of(name, call)`
/// gives COND_TRUE, COND_FALSE or COND_OPEN. `text` gets the condition's
/// `#if` form, a Kairo macro being `1` there: clang's preprocessor never
/// sees it. A token outside the grammar, or no token at all, moves `pos`
/// past the end, so the caller's "all tokens read" test fails and the
/// condition is undecided.
pub fn fold_cond_or(toks:        *[Token],
                    @inout pos:  usize,
                    @inout text: string,
                    tcm:         *TokenCacheManager,
                    defined_of:  fn(Token, SourceRange) -> u8) -> u8 {
    var v = fold_cond_and(toks, &pos, &text, tcm, defined_of)
    while pos < toks->size()
        && ((*toks)[pos].kind == TokenKind::OpPipePipe || (*toks)[pos].kind == TokenKind::KwOr) {
        pos += 1
        text.push_string(" || ")
        var r = fold_cond_and(toks, &pos, &text, tcm, defined_of)
        if v == COND_TRUE || r == COND_TRUE {
            v = COND_TRUE
        } else if v == COND_OPEN || r == COND_OPEN {
            v = COND_OPEN
        }
    }

    return v
}

pub fn fold_cond_and(toks:        *[Token],
                     @inout pos:  usize,
                     @inout text: string,
                     tcm:         *TokenCacheManager,
                     defined_of:  fn(Token, SourceRange) -> u8) -> u8 {
    var v = fold_cond_unary(toks, &pos, &text, tcm, defined_of)
    while pos < toks->size()
        && ((*toks)[pos].kind == TokenKind::OpAmpAmp || (*toks)[pos].kind == TokenKind::KwAnd) {
        pos += 1
        text.push_string(" && ")
        var r = fold_cond_unary(toks, &pos, &text, tcm, defined_of)
        if v == COND_FALSE || r == COND_FALSE {
            v = COND_FALSE
        } else if v == COND_OPEN || r == COND_OPEN {
            v = COND_OPEN
        }
    }

    return v
}

pub fn fold_cond_unary(toks:        *[Token],
                       @inout pos:  usize,
                       @inout text: string,
                       tcm:         *TokenCacheManager,
                       defined_of:  fn(Token, SourceRange) -> u8) -> u8 {
    if pos >= toks->size() {
        pos = toks->size() + 1
        return COND_OPEN
    }

    var t = (*toks)[pos]
    if t.kind == TokenKind::OpExclaim || t.kind == TokenKind::KwNot {
        pos += 1
        text.push_string("!")
        var v = fold_cond_unary(toks, &pos, &text, tcm, defined_of)
        if v == COND_OPEN {
            return COND_OPEN
        }

        return if (v == COND_TRUE) => (COND_FALSE) else => COND_TRUE
    }

    if t.kind == TokenKind::KwTrue {
        pos += 1
        text.push_string("1")
        return COND_TRUE
    }

    if t.kind == TokenKind::KwFalse {
        pos += 1
        text.push_string("0")
        return COND_FALSE
    }

    if t.kind == TokenKind::OpLParen {
        pos += 1
        text.push_string("(")
        var v = fold_cond_or(toks, &pos, &text, tcm, defined_of)
        if pos >= toks->size() || (*toks)[pos].kind != TokenKind::OpRParen {
            pos = toks->size() + 1
            return COND_OPEN
        }

        pos += 1
        text.push_string(")")
        return v
    }

    // defined ! ( NAME )
    if t.kind == TokenKind::LitIdentifier
        && pos + 4 < toks->size()
        && TokenText::spelling(t, tcm) == LangIntrinsics::defined()
        && (*toks)[pos + 1].kind == TokenKind::OpExclaim
        && (*toks)[pos + 2].kind == TokenKind::OpLParen
        && (*toks)[pos + 3].kind == TokenKind::LitIdentifier
        && (*toks)[pos + 4].kind == TokenKind::OpRParen {
        var name = (*toks)[pos + 3]
        var v    = defined_of(name, t.range | (*toks)[pos + 4].range)
        pos += 5
        if v == COND_TRUE {
            text.push_string("1")
            return COND_TRUE
        }

        if v == COND_FALSE {
            text.push_string("0")
            return COND_FALSE
        }

        text.push_string("defined(")
        text.push_string(TokenText::spelling(name, tcm))
        text.push_string(")")
        return COND_OPEN
    }

    pos = toks->size() + 1
    return COND_OPEN
}

/// `defined!(name)` as the target's predefined macros answer it, which is
/// what Sema asks in a file with no ffi import (EvalIfFolding). COND_OPEN
/// with no backend (tooling runs with no clang). Starts the backend if no
/// pool task has yet (locked, idempotent).
pub fn target_defines(be: *ClangBackend?, const name: string) -> u8 {
    if be == &null {
        return COND_OPEN
    }

    var *b = unwrap!(be)
    b->startup()
    var o: unsafe *BuiltinsSet = b->oracle()
    if o == &null {
        return COND_OPEN
    }

    return if (o->predefined(name)) => (COND_TRUE) else => COND_FALSE
}

/// A module a file names by its full path without importing it
/// (`std::io::println`): the file, and the path as written up to it.
pub struct QualifiedModule {
    var fid:        u32
    var path:       string ///< `std::io`, `self::util`
    var extra_fids: [u32]  ///< the module's other files, when several pin it (ImportPlace).
}

/// An import in an `eval if` branch the scan decided false for the walk's
/// macros, as the walk will (PPWalker::_handle_import), that lists no names:
/// the walk only resolves it (language/eval.mdx, Eval If), so its module is
/// no node of the graph for it. `names`: every `defined!` name the target
/// answered false to in the conditions around it. A Kairo macro of one of
/// them answers true in the walk, which may keep the branch (settle).
pub struct UntakenImport {
    var from_fid: u32
    var to_fid:   u32
    var mod_path: ModulePath
    var depth:    u32
    var names:    [string]
    var revived:  bool       = false ///< settle made it an edge
}

pub struct DepEdge {
    var from_fid:       u32
    var to_fid:         u32
    var to_module_path: ModulePath
}

/// ScanEvent::kind: an import the graph takes (an edge, or a cycle), an
/// UntakenImport, a `macro NAME` (DepGraph::macro_names).
const SE_IMPORT:  u8 = 0
const SE_UNTAKEN: u8 = 1
const SE_MACRO:   u8 = 2

/// One thing a file's scan did to the graph, in scan order.
pub struct ScanEvent {
    var kind:     u8         = SE_IMPORT
    var to_fid:   u32        = 0
    var mod_path: ModulePath             ///< the target's canonical path
    var names:    [string]               ///< SE_UNTAKEN: UntakenImport::names; SE_MACRO: the name
}

/// ScanRecord::uses: the DepGraph sets the file is in.
const USE_ALLOC: u8 = 1
const USE_F256:  u8 = 2
const USE_F512:  u8 = 4
const USE_F128:  u8 = 8
const USE_F8:    u8 = 16

/// What a scan of one file found, so a later scan of the batch follows the
/// file without lexing it (DepScanner::set_records): reach() scans the
/// whole closure to order the inputs before preprocess() scans it again.
/// A replay redoes everything that depends on the graph around the file
/// (cycles, depth, recursion), so it is that later scan exactly, given the
/// file's tokens and the resolver's answers, which a batch does not change.
pub struct ScanRecord {
    var events: [ScanEvent]
    var paths:  [[string]]      ///< the paths _qualified_uses resolves
    var uses:   u8          = 0 ///< USE_* bits
    /// The file's ffi imports as has_ffi_import answers: 0 not known (an
    /// import the scan could not parse may hide one), 1 none, 2 some.
    var imports_ffi: u8 = 0
    /// No `defined!` of the file was answered from the macros known at
    /// the time, which a later scan may know more of: it asked none, or
    /// the file has an ffi import (every answer is COND_OPEN then).
    var replay: bool = false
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

/// `f`'s index in `files`, added at the end when it is not there yet.
priv fn _index_fid(f: u32, @inout at: {u32: usize}, @inout files: [u32]) -> usize {
    if !(f in at) {
        at[f] = files.size()
        files.push(f)
    }

    return at[f]
}

/// One import edge as a set key.
fn edge_key(from: u32, to: u32) -> u64 {
    return ((from as u64) << 32) | (to as u64)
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
    /// last back to the first is NOT in deps: see _scan_one_import. Then
    /// name_group_cycles adds one for each import of a cycle group that
    /// none of those runs through, whose last-to-first edge is that import
    /// (and is in deps).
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
    /// num/Float8.k, the two classes C++ spells them as, is added for
    /// them the same way.
    pub var f8_users: {u32}
    /// Per file, the modules it names by a full path that starts with a
    /// library's name or `self::`. Each is an edge of the graph as an import
    /// is, except one that would close a cycle: its target is already in
    /// the graph, and the walk gives the file no import of it
    /// (_qualified_uses).
    pub var qualified: {u32: [QualifiedModule]}
    /// The imports the walk will only resolve (UntakenImport), in scan
    /// order; settle() turns some back into edges.
    pub var untaken: [UntakenImport]
    /// Every name a scanned file writes after `macro`, anywhere in it: a
    /// `defined!` of one is the walk's to answer, never the target's alone.
    pub var macro_names: {string}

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

    /// The files of an import chain from `from` to `to` in the graph and
    /// `extra`'s edges, both included, or none; `from` alone when they are
    /// one file.
    fn path(self, from: u32, to: u32, const extra: {u32: [u32]}) -> [u32] {
        var out: [u32]
        if from == to {
            out.push(from)
            return out
        }

        var parent: {u32: u32}
        var seen:   {u32}
        var work:   [u32]
        work.push(from)
        seen.insert(from)
        for var i: usize = 0; i < work.size(); ++i {
            for d in self._imports_of(work[i], extra) {
                if d in seen {
                    continue
                }

                seen.insert(d)
                parent[d] = work[i]
                if d != to {
                    work.push(d)
                    continue
                }

                var back: [u32]
                for var c = to; c != from; c = parent[c] {
                    back.push(c)
                }

                out.push(from)
                for var j = back.size(); j > 0; --j {
                    out.push(back[j - 1])
                }

                return out
            }
        }

        return out
    }

    /// The files `f` imports, ascending: its deps and its `extra` edges.
    priv fn _imports_of(self, f: u32, const extra: {u32: [u32]}) -> [u32] {
        var out: {u32}
        var *ds?       = self.deps.get(f)
        if ds != &null {
            for d in *unwrap!(ds) {
                out.insert(d)
            }
        }

        var *xs? = extra.get(f)
        if xs != &null {
            for var k: usize = 0; k < xs->size(); ++k {
                out.insert((*xs)[k])
            }
        }

        return sorted_fids(out)
    }

    /// The edges of the recorded cycles (the ones not in deps).
    priv fn _cycle_edges(self) -> {u32: [u32]} {
        var out: {u32: [u32]}
        for var c: usize = 0; c < self.cycles.size(); ++c {
            var n = self.cycles[c].size()
            for var i: usize = 0; i < n; ++i {
                var a = self.cycles[c][i]
                var b = self.cycles[c][(i + 1) % n]
                out[a].push(b)
            }
        }

        return out
    }

    /// Every import inside a cycle group lies on a cycle (the group is
    /// strongly connected), but the recorded cycles run through only the
    /// imports the scan met with their target still open: a file that
    /// imports one the scan had finished closes a cycle of its own that no
    /// record names. This records one for each such import, through the
    /// shortest way back (path), so each import of a group is on a cycle
    /// that gets reported, at that import. A group of simple cycles gets
    /// none. Call it before order_cycle_groups, whose edges are not imports.
    fn name_group_cycles(self, const groups: [[u32]]) {
        var edges          = self._cycle_edges()
        var covered: {u64}
        for var c: usize = 0; c < self.cycles.size(); ++c {
            var n = self.cycles[c].size()
            for var i: usize = 0; i < n; ++i {
                covered.insert(
                    edge_key(self.cycles[c][i], self.cycles[c][(i + 1) % n]),
                )
            }
        }

        for var g: usize = 0; g < groups.size(); ++g {
            var members: {u32}
            for var i: usize = 0; i < groups[g].size(); ++i {
                members.insert(groups[g][i])
            }

            for a in sorted_fids(members) {
                for b in self._imports_of(a, edges) {
                    if !(b in members) || edge_key(a, b) in covered {
                        continue
                    }

                    // b reaches a: both are in one strongly connected group
                    var cyc = self.path(b, a, edges)
                    if cyc.size() < 2 {
                        continue
                    }

                    for var i: usize = 0; i < cyc.size(); ++i {
                        covered.insert(
                            edge_key(cyc[i], cyc[(i + 1) % cyc.size()]),
                        )
                    }

                    self.cycles.push(cyc)
                }
            }
        }
    }

    /// The strongly connected groups of the import cycles: each recorded
    /// cycle's files, plus every file that reaches them and is reached by
    /// them, over deps and the cycles' own edges (an edge that closes a
    /// cycle is not in deps). A file whose import into the cycle met a file
    /// the scan had finished closes no recorded cycle, but it is in the
    /// group all the same. Each group lists its seed cycle in import order,
    /// then the rest ascending.
    fn cycle_groups(self) -> [[u32]] {
        // Every file the cycles reach, indexed: a group lies inside it.
        var extra               = self._cycle_edges()
        var at:    {u32: usize}
        var files: [u32]
        for var c: usize = 0; c < self.cycles.size(); ++c {
            for var i: usize = 0; i < self.cycles[c].size(); ++i {
                _index_fid(self.cycles[c][i], &at, &files)
            }
        }

        var adj_at: [usize]
        var adj:    [usize]
        for var i: usize = 0; i < files.size(); ++i {
            adj_at.push(adj.size())
            var *ds? = self.deps.get(files[i])
            if ds != &null {
                for d in *unwrap!(ds) {
                    adj.push(_index_fid(d, &at, &files))
                }
            }

            var *xs? = extra.get(files[i])
            if xs != &null {
                for var k: usize = 0; k < xs->size(); ++k {
                    adj.push(_index_fid((*xs)[k], &at, &files))
                }
            }
        }

        adj_at.push(adj.size())
        var comp         = strong_components(adj_at, adj)
        var of:  [{u32}]                                  ///< component c's files, at of[c].
        for var i: usize = 0; i < files.size(); ++i {
            of.push({})
        }

        for var i: usize = 0; i < files.size(); ++i {
            of[comp[i]].insert(files[i])
        }

        var grouped: {u32}
        var out:     [[u32]]
        for var c: usize = 0; c < self.cycles.size(); ++c {
            if self.cycles[c].size() == 0 || self.cycles[c][0] in grouped {
                continue
            }

            var group: [u32]
            for var i: usize = 0; i < self.cycles[c].size(); ++i {
                var f = self.cycles[c][i]
                if !(f in grouped) {
                    grouped.insert(f)
                    group.push(f)
                }
            }

            for f in sorted_fids(of[comp[at[self.cycles[c][0]]]]) {
                if !(f in grouped) {
                    grouped.insert(f)
                    group.push(f)
                }
            }

            out.push(group)
        }

        return out
    }

    /// Every file of a cycle group after every file the group imports from
    /// outside it: an edge from each member to each such file. One import
    /// of a cycle always points against the walk order, so a member can
    /// reach a macro through a cycle-mate's import (`pub import` of a file
    /// off the cycle) that its own edges do not order before it; without
    /// these edges a wave may walk it beside that file and miss the macro.
    /// The edges close no cycle: a file outside the group that reached a
    /// member would be in the group.
    fn order_cycle_groups(self, const groups: [[u32]]) {
        for var g: usize = 0; g < groups.size(); ++g {
            var members: {u32}
            for var i: usize = 0; i < groups[g].size(); ++i {
                members.insert(groups[g][i])
            }

            var outside: {u32}
            for var i: usize = 0; i < groups[g].size(); ++i {
                var *ds? = self.deps.get(groups[g][i])
                if ds == &null {
                    continue
                }

                for d in *unwrap!(ds) {
                    if !(d in members) {
                        outside.insert(d)
                    }
                }
            }

            var to = sorted_fids(outside)
            for var i: usize = 0; i < groups[g].size(); ++i {
                for var j: usize = 0; j < to.size(); ++j {
                    self.add_edge(groups[g][i], to[j])
                }
            }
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

/// What a `{` of a file's scan opens (ScanBranches::kinds): a plain
/// block, an `eval if` branch not known dead, one dead for the walk's
/// macros, or a macro's body, whose branches are read only where the macro
/// expands, so none in it is decided here.
const SB_PLAIN: u8 = 0
const SB_LIVE:  u8 = 1
const SB_DEAD:  u8 = 2
const SB_MACRO: u8 = 3

/// The `eval if` branches open at a point of one file's scan, read as the
/// walk reads them for its macros (PPWalker::_track_scope, _else_branch):
/// an import inside a dead one is an import the walk only resolves.
struct ScanBranches {
    var fid:            u32        = 0
    var imports_ffi:    u8         = 0 ///< 0 unread, 1 no ffi import, 2 one or more
    var kinds:          [u8] ///< per open `{`, innermost last: SB_*
    var chains:         [u8] ///< parallel: a branch's chain bits after it (CHAIN_*)
    var names:          [[string]] ///< parallel: the false `defined!` names its chain read
    var dead:           i32        = 0 ///< SB_DEAD entries open
    var unchecked_dead: i32        = 0 ///< of those, the dead branches of an `@unchecked eval if`
    var unchecked_next: bool       = false ///< `@unchecked` read: the next `eval if` is one
    var in_macro:       i32        = 0 ///< SB_MACRO entries open
    var next:           u8         = SB_PLAIN ///< what the next `{` opens
    var next_chain:     u8         = 0
    var next_names:     [string]
    var macro_next:     bool       = false ///< `macro` read: the next `{` is its body
    var fold_false:     [string] ///< _scan_defined's false answers, per condition
    var asked:          bool       = false ///< _scan_defined ran
    var saw_ffi:        bool       = false ///< an `ffi "lang" import` read
    var bad_import:     bool       = false ///< an import the scan could not parse
    var rec:            ScanRecord ///< what the scan did, for set_records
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
    /// The target and the macros a `defined!` is answered from
    /// (set_target). With no backend a `defined!` of a name no macro
    /// defines stays undecided, as in the walk.
    priv var _backend: *ClangBackend? = null
    priv var _macros:  *MacroTable?   = null
    /// Each file a scan of the batch read, by fid (set_records): visit()
    /// replays one instead of lexing the file again when it can.
    priv var _records: *{u32: ScanRecord}? = null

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

    /// Where every file this scanner reads is recorded, and replayed from.
    fn set_records(self, records: *{u32: ScanRecord}) {
        self._records = records
    }

    /// What decides an `eval if` branch as the walk decides it for its
    /// macros: the target `be`, and `macros`, whose names (a -D, a file
    /// walked by an earlier input) the walk asks first.
    fn set_target(self, be: *ClangBackend?, macros: *MacroTable?) {
        self._backend = be
        self._macros  = macros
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

        var sb = ScanBranches()
        sb.fid = fid
        if self._records != &null {
            var *r? = unwrap!(self._records)->get(fid)
            if r != null && unwrap!(r)->replay {
                self._replay(fid, graph, depth)
                return
            }

            // read again for its `defined!`s; its ffi imports are known
            if r != null {
                sb.imports_ffi = unwrap!(r)->imports_ffi
            }
        }

        var stream = self._tcm->open_scan_stream(fid)
        if stream.lexer == &null {
            return
        }

        finally {
            self._tcm->close_scan_stream(&stream)
        }

        var src      = TokenSource(unwrap!(stream.lexer))
        var cur      = StreamCursor(&src, &null)            // scan-only: silent
        var prev     = TokenKind::TkUnknown
        var scan_imm = unwrap!(stream.lexer)->get_imm_tbl()

        while !src.at_eof() {
            var k = src.peek(0).kind
            if k == TokenKind::TkEof {
                break
            }

            self._track_branch(&sb, &src, graph)
            if k == TokenKind::KwFfi {
                if self._skip_ffi_stream(&src) {
                    sb.saw_ffi = true
                }

                continue
            }

            // visibility prefix: DAG cares only about `<vis> import`
            if k == TokenKind::KwPub || k == TokenKind::KwPriv || k == TokenKind::KwProt {
                if src.peek(1).kind == TokenKind::KwImport {
                    src.next() // drop vis keyword
                    self._scan_one_import(&cur, fid, graph, depth, &sb)
                    continue
                }

                src.next()
                continue
            }

            if k == TokenKind::KwImport {
                self._scan_one_import(&cur, fid, graph, depth, &sb)
                continue
            }

            // a path in a dead branch is dropped with it, before Sema
            // binds a name, so it needs no module
            if (k == TokenKind::LitIdentifier || k == TokenKind::KwSelf)
                && sb.dead == 0
                && prev != TokenKind::OpColonColon
                && prev != TokenKind::OpDot
                && src.peek(1).kind == TokenKind::OpColonColon
                && src.peek(2).kind == TokenKind::LitIdentifier {
                self._note_path(&src, &sb.rec.paths)
            }

            // An allocation attribute (`@create`, `@free`, ...,
            // `@allocator`): spelled as the parser matches them. A
            // macro that expands to one is not seen here (the scan does not
            // expand); such a file needs the import written.
            if k == TokenKind::OpAt && src.peek(1).kind == TokenKind::LitIdentifier {
                var an = TokenText::spelling(src.peek(1), self._tcm)
                if LangAttrs::uses_alloc_module(an) {
                    graph->alloc_sugar.insert(fid)
                }
            }

            // An f-string is one token whose holes are token buffers of the
            // literal's StringData: scan them for the same uses.
            if k == TokenKind::LitString {
                self._note_fstring_holes(src.peek(0), scan_imm, fid, graph)
            }

            self._note_wide_float(src.peek(0), prev, fid, graph)
            prev = k
            src.next() // everything else: skip
        }

        self._qualified_uses(fid, sb.rec.paths, graph, depth)
        if self._records == &null {
            return
        }

        if fid in graph->alloc_sugar {
            sb.rec.uses |= USE_ALLOC
        }

        if fid in graph->f256_users {
            sb.rec.uses |= USE_F256
        }

        if fid in graph->f512_users {
            sb.rec.uses |= USE_F512
        }

        if fid in graph->f128_users {
            sb.rec.uses |= USE_F128
        }

        if fid in graph->f8_users {
            sb.rec.uses |= USE_F8
        }

        // what has_ffi_import would say: the scan read every token but those
        // of an import it could not parse
        if sb.saw_ffi || sb.imports_ffi == 2 {
            sb.rec.imports_ffi = 2
        } else if sb.imports_ffi == 1 || !sb.bad_import {
            sb.rec.imports_ffi = 1
        }

        sb.rec.replay = !sb.asked || sb.rec.imports_ffi == 2
        unwrap!(self._records)->insert(fid, move(sb.rec))

        // PERF: this loop runs to EOF, so every file is FULLY tokenized here
        // and fully tokenized again by the walk: two complete lexes of the
        // same bytes. A later scan of the batch replays the record instead
        // (reach() then preprocess()), so it is one scan lex and one walk lex.
        // The scan's tokens are then discarded (open_scan_stream deliberately
        // never touches _slots). Neither way to the last one is a cleanup:
        //   1. Stop at the first token that cannot begin an import: not
        //      legal, an import may stand in any block and any `eval if`
        //      branch, and the scan must see the `defined!`s and `::` paths
        //      after it.
        //   2. Keep the scan's TokenBuffer + ImmediateTable and have the walk
        //      read from it instead of re-lexing. Needs the walk's macro
        //      expansion to write into a separate output buffer rather than
        //      assuming it owns the input stream, holds every file's tokens
        //      from the scan to its walk, and moves the lexer's diagnostics
        //      from the walk's order to the scan's.
    }

    /// visit() of a file a scan of the batch recorded (ScanRecord::replay):
    /// its imports, macro names, uses and paths, in scan order, through the
    /// code the scan runs on them. visit() has made its node.
    priv fn _replay(self, fid: u32, graph: *DepGraph, depth: u32) {
        var *recs = unwrap!(self._records)
        var n     = unwrap!(recs->get(fid))->events.size()
        for var i: usize = 0; i < n; ++i {
            // looked up per event: a file first scanned under it adds a record
            var *r   = unwrap!(recs->get(fid))
            var kind = r->events[i].kind
            var to   = r->events[i].to_fid
            var mp   = r->events[i].mod_path.copy()
            var nm   = copy_strings(r->events[i].names)
            if kind == SE_MACRO {
                graph->macro_names.insert(nm[0].copy())
            } else if kind == SE_UNTAKEN {
                self._push_untaken(fid, to, mp, depth, nm, graph)
            } else {
                self._take_import(fid, to, mp, graph, depth)
            }
        }

        var *r   = unwrap!(recs->get(fid))
        var uses = r->uses
        if (uses & USE_ALLOC) != 0 {
            graph->alloc_sugar.insert(fid)
        }

        if (uses & USE_F256) != 0 {
            graph->f256_users.insert(fid)
        }

        if (uses & USE_F512) != 0 {
            graph->f512_users.insert(fid)
        }

        if (uses & USE_F128) != 0 {
            graph->f128_users.insert(fid)
        }

        if (uses & USE_F8) != 0 {
            graph->f8_users.insert(fid)
        }

        var paths: [[string]]
        for var i: usize = 0; i < r->paths.size(); ++i {
            paths.push(copy_strings(r->paths[i]))
        }

        self._qualified_uses(fid, paths, graph, depth)
    }

    /// `f128` / `f256` / `f512` and the `f8` types named by `tok`, after a
    /// token of kind `prev`: the keyword, or a literal's suffix
    /// (`1.5f256`). A hex literal whose last digits spell one
    /// (`0xf256`) is a false positive, which only costs the load.
    /// The class names (`F256`, `F8E4M3`, ...) count too, unless
    /// they follow `::` or `.` (`Kind::F256` is some other
    /// declaration's member). Like the sugar, a macro that expands
    /// to one is not seen.
    priv fn _note_wide_float(self, tok: Token, prev: TokenKind, fid: u32, graph: *DepGraph) {
        var k = tok.kind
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
                TokenText::spelling(tok, self._tcm),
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
            var n      = tok.range.size()
            if n == 4 || n == 6 {
                c = DepScanner::_wide_float_class(
                    TokenText::spelling(tok, self._tcm),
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
    }

    /// _note_wide_float over the hole tokens of the string literal `tok`
    /// (an f-string, or any segment of an adjacent chain that is one), read
    /// from `imm`, the table of the lexer that made it. Each hole starts
    /// with no token before it.
    priv fn _note_fstring_holes(self,
                                tok:   Token,
                                imm:   *ImmediateTable,
                                fid:   u32,
                                graph: *DepGraph) {
        var unsafe *seg = imm->get<Immediate::StringData>(tok.imm)
        while seg != &null {
            for var h: usize = 0; h < seg->exprs.size(); ++h {
                var *hole = seg->exprs[h].0
                var prev  = TokenKind::TkUnknown
                for var i: usize = 0; !is_null_addr(hole) && i < hole->size(); ++i {
                    var t = *hole->get(i)
                    self._note_wide_float(t, prev, fid, graph)
                    if t.kind == TokenKind::LitString {
                        self._note_fstring_holes(t, imm, fid, graph)
                    }

                    prev = t.kind
                }
            }

            seg = next_string_segment(imm, seg)
        }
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

    /// Skips an ffi declaration or block at peek(0). True when it is, or
    /// holds, an `ffi "lang" import`, as has_ffi_import reads one.
    priv fn _skip_ffi_stream(self, src: *TokenSource) -> bool {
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

            return true
        }

        var saw = false
        if k == TokenKind::OpLBrace {
            var depth: i32 = 0
            while !src->at_eof() {
                if src->peek(0).kind == TokenKind::KwFfi {
                    saw = DepScanner::_ffi_head(src) == TokenKind::KwImport || saw
                    continue
                }

                var t = src->next()
                if t.kind == TokenKind::OpLBrace {
                    depth += 1
                }

                if t.kind == TokenKind::OpRBrace {
                    depth -= 1
                    if depth == 0 {
                        return saw
                    }
                }
            }

            return saw
        }

        // ffi "lang" <single decl> nothing here creates a dep; let the walk skip it
        return false
    }

    /// drives the shared grammar, resolves, recurses, adds the edge.
    priv fn _scan_one_import(self,
                             cur:      *StreamCursor,
                             from_fid: u32,
                             graph:    *DepGraph,
                             depth:    u32,
                             sb:       *ScanBranches) {
        var spec = cur->parse_import_spec()
        if !spec.ok {
            sb->bad_import = true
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

        // A pinned module is every file that pins its path, the importer
        // aside (FileImportIndex::_resolve): one event for each.
        drop_importer(&place, from_fid)
        var targets: [u32]
        targets.push(place.fid)
        for *f in place.extra_fids {
            targets.push(*f)
        }

        var mod_path = self.segments_to_module_path(place.canonical)

        // One the walk only resolves (FileImportIndex::record, `untaken`):
        // in a dead branch, and naming the module, its alias or all of it
        // (`m::*`) rather than names in it. No edge, and no cycle either.
        // An import in a dead branch of an `@unchecked eval if` is that of any
        // shape: the walk skips it unresolved (PPWalker::_handle_import), a Kairo
        // macro may still revive its branch (settle), so it is kept as one.
        var untaken = sb->dead > 0
            && !spec.last_seg_is_macro
            && (sb->unchecked_dead > 0 || (!spec.has_items && place.seg_count == segs.size()))
        for *to in targets {
            var ev = ScanEvent{}
            ev.to_fid   = *to
            ev.mod_path = mod_path.copy()
            if untaken {
                for var i: usize = 0; i < sb->names.size(); ++i {
                    for *n in sb->names[i] {
                        ev.names.push(n->copy())
                    }
                }

                ev.kind = SE_UNTAKEN
                self._push_untaken(
                    from_fid,
                    *to,
                    mod_path,
                    depth,
                    ev.names,
                    graph,
                )

                sb->rec.events.push(ev)
                continue
            }

            sb->rec.events.push(ev)
            self._take_import(from_fid, *to, mod_path, graph, depth)
        }
    }

    /// An untaken import of `from_fid`'s, which visit() reached at `depth`.
    priv fn _push_untaken(self,
                          from_fid:       u32,
                          to_fid:         u32,
                          const mod_path: ModulePath,
                          depth:          u32,
                          const names:    [string],
                          graph:          *DepGraph) {
        var u = UntakenImport{}
        u.from_fid = from_fid
        u.to_fid   = to_fid
        u.mod_path = mod_path.copy()
        u.depth    = depth + 1
        u.names    = copy_strings(names)
        graph->untaken.push(u)
    }

    /// An import of `from_fid`'s (visited at `depth`) that the graph takes:
    /// an edge to `to_fid`, scanned first, or the cycle it closes.
    priv fn _take_import(self,
                         from_fid:       u32,
                         to_fid:         u32,
                         const mod_path: ModulePath,
                         graph:          *DepGraph,
                         depth:          u32) {
        // A BACK edge (its target is still on the scan's stack, so this
        // import closes a cycle: `a` imports `b` imports `a`, or a file that
        // imports itself) is recorded and left out of the graph. A cycle
        // is an error (modules.mdx, Circular Dependencies), which the
        // preprocessor reports from `cycles`. The edge stays out so the
        // waves still walk every file: with it, each file on the cycle waits
        // on another, none is ever walked, and the cycle would vanish
        // from the build with exit 0: no error, and no file to point one at.
        if self._visiting.contains(to_fid as u64) {
            var cyc: [u32]
            var on         = false
            for var i: usize = 0; i < self._stack.size(); ++i {
                if self._stack[i] == to_fid {
                    on = true
                }

                if on {
                    cyc.push(self._stack[i])
                }
            }

            graph->cycles.push(cyc)
            return
        }

        self.visit(to_fid, mod_path, graph, depth + 1)
        graph->add_edge(from_fid, to_fid)
    }

    /// Follows the `eval if` branch structure at peek(0), which it never
    /// consumes: the `{` and `}` of each branch, and the condition of an
    /// `eval if`, an `else if` and a plain `else`, as the walk reads them
    /// for its macros (PPWalker::_note_eval_if, _track_scope, _else_branch).
    /// A `defined!` the scan cannot answer as the walk will leaves the
    /// branch live, so a dead one here is dead in the walk too.
    priv fn _track_branch(self, sb: *ScanBranches, src: *TokenSource, graph: *DepGraph) {
        var k = src->peek(0).kind
        if k == TokenKind::OpAt {
            if unchecked_eval_if_ahead(src, self._tcm) {
                sb->unchecked_next = true
            }

            return
        }

        if k == TokenKind::KwEval && src->peek(1).kind == TokenKind::KwIf {
            var none:  [string]
            var chain: u8       = if (sb->unchecked_next) => (CHAIN_UNCHECKED) else => 0
            sb->unchecked_next = false
            self._branch_cond(sb, src, 2, chain, none, graph)
            return
        }

        if k == TokenKind::KwMacro {
            sb->macro_next = true
            if src->peek(1).kind == TokenKind::LitIdentifier {
                var ev = ScanEvent{}
                ev.kind = SE_MACRO
                ev.names.push(TokenText::spelling(src->peek(1), self._tcm))
                graph->macro_names.insert(ev.names[0].copy())
                sb->rec.events.push(ev)
            }

            return
        }

        if k == TokenKind::OpLBrace {
            var kind = SB_PLAIN
            if sb->macro_next {
                kind = SB_MACRO
                sb->in_macro += 1
            } else if sb->next != SB_PLAIN {
                kind = if (sb->in_macro > 0) => (SB_LIVE) else => sb->next
            }

            if kind == SB_DEAD {
                sb->dead += 1
                if (sb->next_chain & CHAIN_UNCHECKED) != 0 {
                    sb->unchecked_dead += 1
                }
            }

            sb->kinds.push(kind)
            sb->chains.push(sb->next_chain)
            sb->names.push(sb->next_names.copy())
            sb->macro_next = false
            sb->next       = SB_PLAIN
            sb->next_chain = 0
            sb->next_names.clear()
            return
        }

        if k != TokenKind::OpRBrace || sb->kinds.is_empty() {
            return
        }

        var top   = sb->kinds.size() - 1
        var kind  = sb->kinds[top]
        var chain = sb->chains[top]
        var prior = sb->names[top].copy()
        sb->kinds.pop()
        sb->chains.pop()
        sb->names.pop()
        if kind == SB_DEAD {
            sb->dead -= 1
            if (chain & CHAIN_UNCHECKED) != 0 {
                sb->unchecked_dead -= 1
            }
        } else if kind == SB_MACRO {
            sb->in_macro -= 1
        }

        if kind != SB_LIVE && kind != SB_DEAD {
            return
        }

        // `} else {` and `} else if c {`, the `else` on this line or a later
        // one; peek(0) is still the `}`
        var at: usize = 1
        while src->peek(at).kind == TokenKind::TkNewLine {
            at += 1
        }

        if src->peek(at).kind != TokenKind::KwElse {
            return
        }

        if src->peek(at + 1).kind == TokenKind::KwIf {
            self._branch_cond(sb, src, at + 2, chain, prior, graph)
            return
        }

        // a plain `else` holds when no earlier condition did
        var after: u8 = 0
        sb->next = DepScanner::_sb_kind(
            branch_of_cond(COND_TRUE, chain, &after),
        )

        sb->next_chain = after
        sb->next_names = prior
    }

    /// SB_DEAD for a BRANCH_DEAD branch, else SB_LIVE.
    priv static fn _sb_kind(branch: u8) -> u8 {
        return if (branch == BRANCH_DEAD) => (SB_DEAD) else => SB_LIVE
    }

    /// The condition at peek(`at`), up to the `{` of its branch, in a chain
    /// that is `chain` so far and read `prior` false: what that `{` opens.
    /// Read where it stands, not consumed: its tokens are scanned as any
    /// other afterwards.
    priv fn _branch_cond(self,
                         sb:          *ScanBranches,
                         src:         *TokenSource,
                         at:          usize,
                         chain:       u8,
                         const prior: [string],
                         graph:       *DepGraph) {
        var toks: [Token]
        var paren         = 0
        var n             = at
        var read          = true
        while true {
            var t = src->peek(n)
            if t.kind == TokenKind::TkEof || toks.size() > 256 {
                read = false
                break
            }

            if t.kind == TokenKind::OpLBrace && paren == 0 {
                break
            }

            if t.kind == TokenKind::OpLParen {
                paren += 1
            } else if t.kind == TokenKind::OpRParen {
                paren -= 1
            }

            if t.kind != TokenKind::TkNewLine {
                toks.push(t)
            }

            n += 1
        }

        var v = COND_SEMA
        sb->fold_false.clear()
        if read {
            var text: string = ""
            var pos:  usize  = 0
            var r = fold_cond_or(
                &toks,
                &pos,
                &text,
                self._tcm,
                fn(name: Token, whole: SourceRange) -> u8 {
                    return self._scan_defined(sb, graph, name)
                },
            )

            if pos == toks.size() {
                v = r
            }
        }

        var after: u8 = 0
        sb->next       = DepScanner::_sb_kind(branch_of_cond(v, chain, &after))
        sb->next_chain = after
        sb->next_names = prior.copy()
        for *f in sb->fold_false {
            sb->next_names.push(f->copy())
        }
    }

    /// `defined!(name)` as the walk answers it for its macros, or COND_OPEN
    /// where the scan cannot know that answer: a name a Kairo macro or a -D
    /// may define (the walk asks those first), a file with an ffi import (a
    /// header may define it), no target. A false answer's name goes to
    /// `sb->fold_false`.
    priv fn _scan_defined(self, sb: *ScanBranches, graph: *DepGraph, name: Token) -> u8 {
        sb->asked = true
        var nm = TokenText::spelling(name, self._tcm)
        if self._maybe_macro(nm, graph) {
            return COND_OPEN
        }

        if sb->imports_ffi == 0 {
            sb->imports_ffi = if (DepScanner::has_ffi_import(self._tcm, sb->fid)) => (2) else => 1
        }

        if sb->imports_ffi == 2 {
            return COND_OPEN
        }

        var v = target_defines(self._backend, nm)
        if v == COND_FALSE {
            sb->fold_false.push(nm)
        }

        return v
    }

    /// A Kairo macro named `name` may be in reach of a walk: a file of the
    /// graph writes `macro name`, the table holds one (a -D, an earlier
    /// input's walk), or it is the driver's value (PPWalker::_driver_int).
    priv fn _maybe_macro(self, const name: string, graph: *DepGraph) -> bool {
        if name in graph->macro_names || name == LowerTargets::stack_size_macro() {
            return true
        }

        if self._macros == &null {
            return false
        }

        return unwrap!(self._macros)->defines_name(
            self._sym_table->intern(name.copy()),
        )
    }

    /// Makes an edge of every untaken import whose branch a Kairo macro may
    /// decide the other way: a name its conditions read false that a file
    /// of the graph defines as a macro, which the scan had not reached yet
    /// when it read the condition. Its module joins the graph as if
    /// imported there, and an edge that would close a cycle is recorded as
    /// one. Call it once the graph is whole, and again while it returns
    /// true: a module added here may define another such name.
    ///
    /// ### Returns
    /// true when it made an edge.
    fn settle(self, graph: *DepGraph) -> bool {
        var any = false
        for var i: usize = 0; i < graph->untaken.size(); ++i {
            if graph->untaken[i].revived {
                continue
            }

            var hit = false
            for *n in graph->untaken[i].names {
                if self._maybe_macro(*n, graph) {
                    hit = true
                    break
                }
            }

            if !hit {
                continue
            }

            // copied out: visit() may push to graph->untaken
            graph->untaken[i].revived = true
            any                       = true
            var from     = graph->untaken[i].from_fid
            var to       = graph->untaken[i].to_fid
            var mod_path = graph->untaken[i].mod_path.copy()
            var depth    = graph->untaken[i].depth
            self.visit(to, mod_path, graph, depth)
            var none: {u32: [u32]}
            var back               = graph->path(to, from, none)
            if back.is_empty() {
                graph->add_edge(from, to)
                continue
            }

            // `from` imports `to`, and `to` reaches back: the cycle in
            // import order from `from`, as _scan_one_import records one
            var cyc: [u32]
            cyc.push(from)
            for var j: usize = 0; j + 1 < back.size(); ++j {
                cyc.push(back[j])
            }

            graph->cycles.push(cyc)
        }

        return any
    }

    /// The path at peek(0): its head and every `:: name` after it, once
    /// per spelling. Only a head an import could resolve on its own is
    /// kept: `self`, or the name of a library root.
    priv fn _note_path(self, src: *TokenSource, @inout paths: [[string]]) {
        var head = TokenText::spelling(src->peek(0), self._tcm)
        if head != "self" && !self._resolver->has_root_spelled(head) {
            return
        }

        var segs: [string]
        segs.push(head)
        var j: usize = 1
        while src->peek(j).kind == TokenKind::OpColonColon
            && src->peek(j + 1).kind == TokenKind::LitIdentifier {
            segs.push(TokenText::spelling(src->peek(j + 1), self._tcm))
            j += 2
        }

        var key = join_import_segments(segs)
        for var i: usize = 0; i < paths.size(); ++i {
            if join_import_segments(paths[i]) == key {
                return
            }
        }

        paths.push(segs)
    }

    /// Resolves each path of `paths` as an import of it would resolve
    /// (resolve_import_place: the longest prefix that names a module), and
    /// adds the module to the graph with an edge from `fid`. Silent: a path
    /// that names no module is Sema's undeclared name. A head an import of
    /// `fid` binds still gets its edge, into a module the graph reaches
    /// anyway; Sema binds that head through the import and never counts it.
    priv fn _qualified_uses(self, fid: u32, const paths: [[string]], graph: *DepGraph, depth: u32) {
        if paths.size() == 0 {
            return
        }

        var from_dir = self._sm->get_file_dir(fid)
        var has_dir  = from_dir.full_path().size() > 0
        for var p: usize = 0; p < paths.size(); ++p {
            // `self::` anchors at the file's directory and is no segment.
            var anchored       = paths[p][0] == "self"
            var skip:    usize = 0
            var kind           = ImportKind::Native
            if anchored {
                skip = 1
                kind = ImportKind::SelfRelative
            }

            var segs: [string]
            for var i: usize = skip; i < paths[p].size(); ++i {
                segs.push(paths[p][i].copy())
            }

            if segs.size() == 0 {
                continue
            }

            var place = resolve_import_place(
                self._resolver,
                self._sm,
                kind,
                segs,
                from_dir,
                has_dir,
                &null,
                SourceRange::invalid(),
            )

            // A pinned module's file naming its own path reaches another
            // file of the module, as its import would (FileImportIndex).
            if place.found {
                drop_importer(&place, fid)
            }

            // A legacy sibling is a plain path only the file's own
            // directory answers: an import of it is an error (R068E).
            if !place.found || place.legacy_sibling || place.fid == fid {
                continue
            }

            // Closes a cycle: the target is on the scan's stack, so it is in
            // the graph already, and an edge back to it would stall the walk.
            if self._visiting.contains(place.fid as u64) {
                continue
            }

            var spelled: [string]
            for var i: usize = 0; i < place.seg_count + skip; ++i {
                spelled.push(paths[p][i].copy())
            }

            var written = join_import_segments(spelled)

            var dup   = false
            var *have = graph->qualified.get_or_default(fid)
            for var i: usize = 0; i < have->size() && !dup; ++i {
                dup = (*have)[i].path == written
            }

            if dup {
                continue
            }

            var m = QualifiedModule{}
            m.fid  = place.fid
            m.path = written
            for *f in place.extra_fids {
                if !self._visiting.contains(*f as u64) {
                    m.extra_fids.push(*f)
                }
            }

            var targets: [u32]
            targets.push(place.fid)
            for *f in m.extra_fids {
                targets.push(*f)
            }

            have->push(m)
            var mp = self.segments_to_module_path(place.canonical)
            for *to in targets {
                self.visit(*to, mp, graph, depth + 1)

                graph->add_edge(fid, *to)
            }
        }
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
