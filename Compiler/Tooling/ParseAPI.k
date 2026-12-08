/// --- The Kairo Project --------------------------- Tooling/ParseAPI.k --- ///
///
///   Run-to-AST entry points: the compiler as a library for other tools.
///
///   The compiler's own path is CompilerInstance::execute()   a batch loop
///   over FrontendAction. Tools want something narrower: hand me a file, give
///   me back a TranslationUnit and the ASTContext to read it with. That is
///   this file.
///
///   WHY Tooling/ AND NOT Frontend/: FrontendAction and FrontendOptions are
///   the compiler's own per-file pipeline   internal machinery. This is the
///   surface OTHER programs consume (kfmt, kals, kpkg). Clang
///   splits the same way: clang/Frontend/ is the pipeline, clang/Tooling/ is
///   the library surface that clang-format and clang-tidy build on.
///
///   Free functions, not methods on CompilerInstance. Everything here drives
///   CI through its public accessors (sm/tcm/pool/global_scope/pp/imp/diag/
///   invocation), which is the same contract FrontendAction already works
///   under. CI stays a resource owner; only construction and teardown live on
///   it. Clang draws the line the same way: ASTUnit::LoadFromCommandLine is a
///   static factory, clang::ParseAST is a free function.
///
///   NAMING: the result type is ParsedUnit, deliberately NOT ASTUnit. Clang's
///   ASTUnit OWNS its ASTContext; this one owns nothing   every pointer in it
///   is borrowed from the CompilerInstance and dies with it, or earlier if
///   release() is called. Reusing clang's name would import the wrong
///   ownership contract. ParseResult was the other candidate, but Driver/
///   already has TUResult meaning a per-file COMPILE result.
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
ffi "c++" import "llvm/Support/TargetSelect.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/AddrRanges.hh"
ffi "c++" import "utility"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "vector"
ffi "c++" import "string"

import API::FS::LinkFS
import AST::Context::ASTContext::ASTContext
import AST::Context::TranslationUnit::TranslationUnit
import AST::Node::Program::Program
import Config::Frontend::FrontendActionKind
import Config::Invocation::CompilerInvocation
import Diagnostic::Consumer::DiagConsumer
import Diagnostic::Engine::DiagEngine
import Diagnostic::Registry::DiagID
import Driver::CompilerGraph
import Driver::CompilerInstance::CompilerInstance
import Driver::FrontendAction::FrontendAction
import Driver::TUStage::TUStage
import Location::SourceManager::SourceManager
import Resolution::ImportProbe::ImportResolver
import Resolution::ModulePath::ModulePath
import Sema::Incremental::Retract::instances_naming
import Support::FileIO::Path::Path
import Tooling::ToolDiagnostics::{
    ToolDiag,
    ToolDiagConsumer,
}
import std
import std::c_char
import std::io

/// what the caller needs the AST to be faithful TO.
///
/// "run the preprocessor or not" is the wrong knob, because the PP
/// does three separable jobs:
///
///            1. lex, materialize the token span, create the ASTContext + TU
///            2. consume imports/macro-defs into the TU, resolve the graph
///            3. expand macro invocations
///
///          (1) is file setup and everyone needs it. (2) and (3) are what
///          separates a compiler from a source tool: after the PP, imports
///          have MOVED out of program->items into tu->imports, and macro
///          invocations are GONE, replaced by their expansion.
pub enum ParseFidelity derives u8 {
    /// Full PP. Imports resolved into tu->imports, macros expanded. The AST
    /// compilation wants. The only mode implemented today.
    Semantic,

    /// No PP. Imports parse as ImportDecls into program->items (the parser
    /// already has that path   DeclParse::_parse_import is live), macro
    /// invocations stay unexpanded. The AST tooling wants.
    ///
    /// NOT IMPLEMENTED. Blocked on an AST representation for an unexpanded
    /// macro invocation: ExprKind has no MacroInvocationExpr (only a
    /// commented-out mention in Expressions.k marked "ambiguous"), so `foo!(x)`
    /// has nowhere to go. See Spec/ discussion   the options are a real
    /// MacroInvocationExpr, a generic VerbatimNode carrying a SourceRange, or
    /// rejecting files that use macros. That is a language decision, not an
    /// API one, so this mode reports unsupported rather than guessing.
    Verbatim,
}

pub struct ParseOptions {
    pub var fidelity: ParseFidelity = ParseFidelity::Semantic

    /// Last stage to run. Parsing is what tools want; the compiler passes
    /// Codegen. Mapped onto FrontendOptions' stop-at flags.
    pub var stop_at: TUStage = TUStage::Parsing

    /// Detach the engine's consumers for the duration of the parse and collect
    /// diagnostics into ParsedUnit::diags instead of printing them.
    ///
    /// Captured at the ENGINE, not at ctx->diag_sink: the PP reports straight
    /// to the engine and never touches the context sink, so sink-level capture
    /// would miss every unresolved-import and macro error. See
    /// Tooling/ToolDiagnostics.k.
    pub var capture_diags: bool = true

    /// Check the file as the module the driver would name it (its stem
    /// under the -I roots), not as a pathless entry: a C++ header of it
    /// (--emit-headers) needs the module path, and kals' clangd bridge
    /// asks for exactly that header. A file inside a library is always
    /// checked as its module (entry_module_path).
    pub var as_module: bool = false
}

/// one file's parse result: the fid, the context, and the TU.
///
/// fid/ctx/tu always travel together   every consumer that has a TU
/// immediately needs the ctx to resolve tokens through   so they are
/// returned together rather than making callers re-derive ctx from
/// global_scope()->get_context(fid).
///
/// **Note:** NON-OWNING. Every pointer here is borrowed: the ASTContext belongs to
/// the CI's GlobalDisambigTable, and the TU lives in that context's
/// pp_alloc. This struct owns nothing and destroying it frees nothing.
///
///       Valid until the CompilerInstance is destroyed, or until release() is
///       called on this fid   whichever comes first. After release() every
///       pointer here dangles, including anything reached through ctx or tu.
pub class ParsedUnit {
    pub var fid: u32               = u32::MAX
    pub var ctx: *ASTContext?      = null
    pub var tu:  *TranslationUnit? = null

    /// Transitive fid set the parse touched. In Semantic mode this is the
    /// entry's whole import graph; the entry is fids[0].
    pub var fids: [u32]

    pub var stage:    TUStage = TUStage::Pending
    pub var errors:   u32     = 0
    pub var warnings: u32     = 0

    /// Diagnostics raised by THIS parse, parents and notes flattened in
    /// emission order. Populated only when ParseOptions::capture_diags is set;
    /// otherwise they went to the engine's normal consumers and printed.
    pub var diags: [ToolDiag]

    /// True if there is an AST to look at. Does NOT mean it is trustworthy
    /// the parser is error-resilient and produces recovery nodes.
    pub var ok: bool = false

    /// Fids whose artifacts reparse() dropped because they (transitively)
    /// import the reparsed file. Their ASTs were derived from the bytes that
    /// just changed, so they were released rather than left dangling.
    ///
    /// THE CALLER MUST TREAT THESE AS GONE. Any cached ASTContext, TranslationUnit
    /// or node pointer for these fids is dangling after reparse() returns; an
    /// LSP holding per-file state must drop and re-request them. Empty when the
    /// reparsed file is a leaf that nothing imports   the common keystroke.
    pub var invalidated: [u32]

    /// Import edges with no live target context. Only ever set by reparse(),
    /// which does not resolve imports   non-zero means the edit added an
    /// import and this unit is only partially resolved. Zero from parse_file(),
    /// which resolves the whole graph.
    pub var added_imports: usize = 0

    fn ParsedUnit(self) = default

    /// True if the parse was clean enough to consume. Tools that REWRITE
    /// source (kfmt) must require this: formatting a recovery-node AST would
    /// silently mangle the file.
    fn clean(self) -> bool {
        return self.ok && self.errors == 0
    }

    fn program(self) -> *Program? {
        if self.tu == &null {
            return &null
        }

        return self.tu->program
    }

    /// First error, for tools that report one line and stop. Empty if none.
    fn first_error(self) -> string {
        for var i: usize = 0; i < self.diags.size(); ++i {
            if self.diags[i].is_error() {
                return self.diags[i].format()
            }
        }

        return ""
    }

    static fn failure(fid: u32, stage: TUStage) -> ParsedUnit {
        var u = ParsedUnit()
        u.fid   = fid
        u.stage = stage
        u.ok    = false
        return u
    }
}

/// Defined at the bottom of this file; OwnedUnit's teardown calls it, and a
/// class body cannot forward-reference a free function.
pub fn release_all(ci: *CompilerInstance?, from: TUStage) -> usize

/// a ParsedUnit that owns the CompilerInstance behind it.
///
/// ParsedUnit borrows everything from a CI the caller stood up. This
/// owns that CI, so ctx/tu stay valid for as long as this value lives
/// and die with it. The one-shot case: parse a file, read the AST,
/// drop it.
///
/// **Warning:** MOVE ONLY. Copying would double-destroy the instance. Everything
/// reached through unit.ctx or unit.tu dangles after this goes out
/// of scope.
pub class OwnedUnit {
    pub var  unit: ParsedUnit
    priv var _ci:  *CompilerInstance? = null

    fn OwnedUnit(self) = default

    // Move-only: a copy would destroy the same CompilerInstance twice.
    // Prefix `delete fn` and `op =` are the spellings Kairo accepts   see
    // DiagBuilder in Diagnostic/DiagBuilder.k for the same pattern.

    /// Move. The source is left holding no instance, so its destructor is a
    /// no-op   this is what lets parse_once() return by value at all. Declaring
    /// a destructor and deleting the copy suppresses the implicit move, so it
    /// has to be spelled out.
    @move fn OwnedUnit(self, other: Self) {
        self.unit = other.unit
        self._ci  = other._ci
        other._ci = &null
    }


    fn op finally (self) {
        self._release()
    }

    /// takes ownership of `ci`. It is destroyed with this value.
    ///
    /// Exists because the entry points below are free functions and
    /// cannot touch `_ci` directly. Passing a CI that something else
    /// also owns is a double-free.
    fn adopt(self, ci: *CompilerInstance) {
        if self._ci == ci {
            return
        }

        self._release()
        self._ci = ci
    }

    /// Borrowed. Valid until this OwnedUnit dies.
    fn ci(self) -> *CompilerInstance? {
        return self._ci
    }

    fn ok(self) -> bool {
        return self.unit.ok
    }

    fn clean(self) -> bool {
        return self.unit.clean()
    }

    static fn failure(stage: TUStage) -> OwnedUnit {
        var o = OwnedUnit()
        o.unit = ParsedUnit::failure(u32::MAX, stage)
        return o
    }

    /// Teardown, shared by the destructor and move-assignment.
    ///
    /// release_all() BEFORE destroying the instance, not instead of it: the
    /// instance's own destructor frees the subsystems, but the per-fid
    /// artifacts hanging off GlobalDisambigTable are only reclaimed by an
    /// explicit release, and clear_retained() drops the diagnostics the engine
    /// held for this run.
    priv fn _release(self) {
        if self._ci == &null {
            return
        }

        // `ending`: the trees are freed outright, the stores die next
        self._ci->ending = true
        release_all(self._ci, TUStage::Lexing)
        self._ci->diag()->clear_retained()
        if self._ci != &null {
            @destroy self._ci
        }

        self._ci = &null
    }
}

/// loads `path` into the SourceManager and returns its fid.
///
/// Idempotent for an already-loaded path   SourceManager returns the
/// existing fid. `u32(-1)` on failure.
pub fn load(ci: *CompilerInstance?, const path: Path) -> u32 {
    if ci == &null {
        return u32::MAX
    }

    return ci->sm()->load_file(path)
}

/// maps ParseOptions::stop_at onto the invocation's frontend action.
///
/// The stage gates already exist   FrontendOptions::stops_at_parse()
/// and friends, checked by FrontendAction::run(). This just selects
/// the action kind that produces the gate the caller asked for.
pub fn _apply_stop_at(ci: *CompilerInstance, stop_at: TUStage) -> FrontendActionKind {
    var *fe = &ci->invocation()->frontend
    var old = fe->action

    if (stop_at as u8) <= (TUStage::Preprocessing as u8) {
        fe->action = FrontendActionKind::Preprocess
    } else if (stop_at as u8) <= (TUStage::Parsing as u8) {
        fe->action = FrontendActionKind::SyntaxOnly
    } else if (stop_at as u8) <= (TUStage::Sema as u8) {
        fe->action = FrontendActionKind::TypeCheckOnly
    }

    return old
}

/// runs the frontend over `path` and returns its AST.
///
/// Reuses FrontendAction rather than reimplementing the pipeline, so
/// tools get exactly the compiler's load/preprocess/parse behaviour
/// and stay correct as it evolves.
///
/// **Precondition:** CompilerInstance::initialize(cwd) must have run   it builds the
/// ImportResolver and PreProcessor this depends on.
///
/// the module path a tool checks the entry `path` under: none (a
/// pathless entry, as a program's main file is) unless `as_module`
/// asks for the driver's name, or the file lies in a library.
///
/// A library's file is the module its path names whatever the
/// caller asks, as it is to `kairo`: the builtin files, the lang
/// items and the library-only rules are found by that path, and a
/// pathless builtin file is checked as user code.
pub fn entry_module_path(ci: *CompilerInstance, const path: Path, as_module: bool) -> ModulePath {
    if as_module || unwrap!(ci->imp())->in_library(path) {
        return ci->input_module_path(path.full_path())
    }

    return ModulePath()
}

pub fn parse_file(ci: *CompilerInstance?, const path: Path, opts: ParseOptions) -> ParsedUnit {
    if ci == &null {
        return ParsedUnit::failure(u32::MAX, TUStage::Failed)
    }

    // finally bodies read it through this: the guard's narrowing of `ci` doesn't reach them
    var inst: *CompilerInstance = unwrap!(ci)

    if opts.fidelity == ParseFidelity::Verbatim {
        ci->diag()->report(
            DiagID::I008F,
            "Verbatim parse fidelity is not implemented: the AST has no node for "
            "an unexpanded macro invocation",
        ).emit()
        return ParsedUnit::failure(u32::MAX, TUStage::Failed)
    }

    if ci->imp() == &null {
        ci->diag()->report(
            DiagID::I007F,
            "parse_file: CompilerInstance::initialize(cwd) has not run",
        ).emit()
        return ParsedUnit::failure(u32::MAX, TUStage::Failed)
    }

    var err0 = ci->diag()->error_count()
    var wrn0 = ci->diag()->warn_count()

    var prev_action = _apply_stop_at(ci, opts.stop_at)
    finally {
        inst->invocation()->frontend.action = prev_action
    }

    // Swap the engine's consumers for a collector so nothing prints. Restored
    // unconditionally   a tool that leaves the driver's consumers detached
    // would silence the rest of the process.
    var *collector = @create ToolDiagConsumer(ci->sm())
    finally {
        @destroy collector
    }

    var saved: [*DiagConsumer]
    if opts.capture_diags {
        saved = ci->diag()->take_consumers()
        ci->diag()->add_consumer(collector)
    }

    finally {
        if opts.capture_diags {
            inst->diag()->restore_consumers(saved)
        }
    }

    var mp = entry_module_path(ci, path, opts.as_module)

    var *action = @create FrontendAction(
        path.copy(),
        mp,
        &*ci->global_scope(),
        unwrap!(ci->imp()),
        ci,
    )

    finally {
        @destroy action
    }

    action->run()

    var u = ParsedUnit()
    u.fid      = action->file_id()
    u.fids     = action->fids()
    u.stage    = action->stage()
    u.errors   = ci->diag()->error_count() - err0
    u.warnings = ci->diag()->warn_count() - wrn0
    if opts.capture_diags {
        u.diags = std::move(collector->diags)
    }

    if u.fid == u32::MAX {
        u.ok = false
        return u
    }

    u.ctx = ci->global_scope()->get_context(u.fid)
    if u.ctx == &null {
        u.ok = false
        return u
    }

    u.tu = u.ctx->tu
    u.ok = u.tu != &null && !ci->diag()->has_fatal()

    if u.fids.is_empty() && u.fid != u32::MAX {
        u.fids.push(u.fid)
    }

    return u
}

/// parse_file for a fid already loaded into the SourceManager.
///
/// A fid is not something a caller can hold before calling   it comes
/// from load()   so this resolves back to the path and defers. The
/// SourceManager hands back the same fid for an already-loaded file,
/// so nothing is re-read.
pub fn parse_fid(ci: *CompilerInstance?, fid: u32, opts: ParseOptions) -> ParsedUnit {
    if ci == &null {
        return ParsedUnit::failure(fid, TUStage::Failed)
    }

    var name = ci->sm()->get_filename(fid)
    if name.is_empty() {
        return ParsedUnit::failure(fid, TUStage::Failed)
    }

    return parse_file(ci, Path(name), opts)
}

/// releases everything `unit` produced, from `from` onward.
///
/// Thin wrapper over CompilerInstance::release for callers holding a
/// ParsedUnit. Nothing is reclaimed until the CI dies otherwise, so a
/// tool walking a tree MUST call this per file or it holds every AST
/// it has ever parsed.
///
/// **Warning:** Invalidates unit.ctx, unit.tu, and every node reached through
/// them. Refuses while another live TU still imports this fid.
///
/// **Note:** once Sema has run in the instance, the build-wide stores
/// (canonical types, instances, conformance rows) are keyed by addresses
/// of the trees it read. A release at Parsing or below then takes the
/// file out of what a later check reads and KEEPS its tree until the
/// instance ends, with its context gone from the table whatever `from`
/// is (CompilerInstance::release): the tokens and buffers are given
/// back, the tree's memory is not. A tool that re-checks edited files
/// and wants the old trees freed uses Tooling::LiveCheck.
///
/// **Warning:** a released file's specializations and its out-of-line
/// definitions of another file's members are NOT taken back: a later
/// check in the instance still finds them. A kept file that was checked
/// against its extensions still names them (CompilerInstance::release
/// says where each lives). Only a live check refuses or widens its set
/// over these.
pub fn release(ci: *CompilerInstance?, const unit: ParsedUnit, from: TUStage) -> bool {
    if ci == &null {
        return false
    }

    if unit.fid == u32::MAX {
        return false
    }

    return ci->release(unit.fid, from)
}

/// parses in-memory source, no file on disk.
///
/// Identical to parse_file downstream   only the SourceManager entry
/// point differs (load_virtual vs load_file). `vname` is the logical
/// name diagnostics and ranges report against.
///
///          A snippet is not special: it is a fid like any other, and it goes
///          through the same pipeline as a real file, so tests exercise what the
///          compiler actually does.
///
/// **Warning:** `code` IS NOT COPIED. VirtualFileManager::register_virtual calls
/// attach_raw() on the pointer, so the SourceManager holds a VIEW.
/// `code` must outlive the returned unit   until release(), or until
/// the CompilerInstance dies.
pub fn parse_string(ci:          *CompilerInstance?,
                    const code:  string,
                    const vname: string,
                    opts:        ParseOptions) -> ParsedUnit {
    if ci == &null {
        return ParsedUnit::failure(u32::MAX, TUStage::Failed)
    }

    var unsafe *bytes = unsafe (code.data() as kairo::std::ConstPtr<u8>)
    var        fid    = ci->sm()->load_virtual(Path(vname), bytes, code.size())
    if fid == u32::MAX {
        return ParsedUnit::failure(u32::MAX, TUStage::Failed)
    }

    return parse_fid(ci, fid, opts)
}

/// stands up a CompilerInstance from `inv`, parses one file, returns both.
///
/// The one-shot entry point. parse_file() needs a caller-owned CI that
/// has already had initialize(cwd) run on it; this does that setup and
/// hands back a value that owns its own teardown.
///
///          There are deliberately no per-flag parameters here   no `includes`,
///          no `defines`. Options go in the invocation, which is the typed
///          representation of exactly that, and adding a second way to spell
///          them would mean two things to keep in sync. Include dirs:
///
///              var inv = CompilerInvocation();
///              inv.include_dirs.push_back("Compiler");
///              var o = parse_once(Path("x.k"), &inv, TUStage::Parsing);
///
/// `inv` is COPIED into the instance (see CompilerInstance(inv)), so
/// a stack temporary is fine and nothing has to outlive the call.
///
///          Diagnostics are always captured   a one-shot caller has no other
///          way to see them, since the CI is gone before it could ask. Read
///          them off `result.unit.diags`.
///
/// ### Parameters
/// - `inv`: the options for this parse. May be null   the result is a
///   failure unit.
/// - `stop_at`: last stage to run. Parsing for syntax tools, Sema if you
///   need types resolved.
pub fn parse_once(const path: Path, inv: *CompilerInvocation, stop_at: TUStage) -> OwnedUnit {
    var *ci = @create CompilerInstance(inv)

    if !ci->args_ok() {
        @destroy ci
        return OwnedUnit::failure(TUStage::Failed)
    }

    // parse_file() hard-requires this   it reports U001F and bails otherwise.
    ci->initialize(Path::cwd())

    var opts = ParseOptions{}
    opts.stop_at       = stop_at
    opts.capture_diags = true

    var o = OwnedUnit()
    o.adopt(ci) // owned from here; dtor tears it down
    o.unit = parse_file(ci, path, opts)
    return o
}

/// parse_once for a caller that has an argv rather than an invocation.
///
/// Delegates: argv becomes a CompilerInvocation via
/// CompilerInvocation::from_args, and everything past that point is
/// the overload above. `argv` is read here and not retained   the
/// invocation holds owned copies   so the caller's buffers may die as
/// soon as this returns.
///
/// **Note:** from_args needs somewhere to report flag errors and there is no
/// CompilerInstance yet, so this stands up a throwaway DiagEngine with a
/// collector on it. A bad command line therefore comes back as a failure
/// unit whose `diags` hold the flag errors, rather than as silence.
pub fn parse_once(const path: Path,
                  argc:       i32,
                  argv:       unsafe *(unsafe *c_char),
                  stop_at:    TUStage) -> OwnedUnit {
    var *diag                  = @create DiagEngine()
    var no_sm: *SourceManager? = null
    var *sink                  = @create ToolDiagConsumer(no_sm) // no SM yet; flag errors carry no loc
    diag->add_consumer(sink)

    var inv      = CompilerInvocation::from_args(argc, argv, diag)
    var flag_err = std::move(sink->diags)

    diag->remove_consumer(sink)
    diag->clear_retained()
    @destroy sink
    @destroy diag

    if !inv.ok {
        var bad = OwnedUnit::failure(TUStage::Failed)
        bad.unit.diags = flag_err
        return bad
    }

    return parse_once(path, &inv, stop_at)
}

/// parse_once with the common defaults: stock options, stop after parse.
pub fn parse_once(const path: Path) -> OwnedUnit {
    var inv = CompilerInvocation()
    return parse_once(path, &inv, TUStage::Parsing)
}

/// re-reads and re-parses ONE fid. Nothing else in the graph is touched.
///
/// The edit path, and deliberately a narrow one. Given a fid that is
/// already part of a parsed graph, this:
///
///            1. releases that fid's artifacts (AST, context, tokens, imm
///               table, walked mark, macros),
///            2. re-maps its buffer from disk and rebuilds its line index,
///            3. re-lexes, re-walks it through the preprocessor ALONE,
///            4. re-indexes and re-parses it.
///
///          Every OTHER file keeps its mapping, tokens, context and AST. On a
///          148-file graph that is the difference between reparsing one file
///          and reparsing all of them.
///
/// \par What this does NOT do
///      The preprocessor pass is partial ON PURPOSE   no DepScanner, no import
///      graph, no wave executor. Consequences the caller must accept:
///
///        - An import ADDED by the edit is not resolved and its file is not
///          loaded. Names from it will not resolve. `added_imports` on the
///          result reports how many edges the file now has that are not backed
///          by a live context, so this is detectable rather than silent.
///        - An import REMOVED by the edit leaves the formerly-imported file
///          loaded and parsed. Harmless, just not reclaimed.
///        - Macros this file exports are re-registered, so importers that were
///          already parsed keep pointing at the PREVIOUS expansion. Anything
///          that depends on this file's macros must be reparsed too.
///
///      Correct for edits inside a file's own body, the common keystroke. For
///      an edit to the import block, run parse_file().
///
/// **Precondition:** `fid` must already be loaded (a previous parse_file/load).
///
/// **Precondition:** No other parse may be in flight   this re-maps a buffer other threads
/// could be reading.
///
/// ### Returns
/// a ParsedUnit for `fid` alone; `fids` holds just this fid.
pub fn reparse(ci: *CompilerInstance?, fid: u32, opts: ParseOptions) -> ParsedUnit {
    if ci == &null {
        return ParsedUnit::failure(fid, TUStage::Failed)
    }

    // finally bodies read it through this: the guard's narrowing of `ci` doesn't reach them
    var inst: *CompilerInstance = unwrap!(ci)

    if fid == u32::MAX {
        return ParsedUnit::failure(fid, TUStage::Failed)
    }

    if ci->imp() == &null {
        ci->diag()->report(
            DiagID::I007F,
            "reparse: CompilerInstance::initialize(cwd) has not run",
        ).emit()
        return ParsedUnit::failure(fid, TUStage::Failed)
    }

    // The module path is a property of the file's position in the import graph,
    // not of its bytes, so it has to survive the release   and the context that
    // holds it is about to be destroyed. Capture before invalidating. A file
    // released before this call has no context in the table: the tree the
    // release kept still says it (module_path_of).
    var mod_path = ci->module_path_of(fid)

    var err0 = ci->diag()->error_count()
    var wrn0 = ci->diag()->warn_count()

    var *collector = @create ToolDiagConsumer(ci->sm())
    finally {
        @destroy collector
    }

    var saved: [*DiagConsumer]
    if opts.capture_diags {
        saved = ci->diag()->take_consumers()
        ci->diag()->add_consumer(collector)
    }

    finally {
        if opts.capture_diags {
            inst->diag()->restore_consumers(saved)
        }
    }

    var u = ParsedUnit()
    u.fid = fid
    u.fids.push(fid)

    // Captured BEFORE invalidate, which is what releases them.
    u.invalidated = ci->transitive_importers(fid)

    // 1 + 2: drop artifacts, re-read the bytes, rebuild the line index.
    if !ci->invalidate(fid) {
        ci->diag()->report(DiagID::I009F, f"reparse: cannot re-read fid={fid}").emit()
        u.stage = TUStage::Failed
        if opts.capture_diags {
            u.diags = std::move(collector->diags)
        }

        return u
    }

    // 3: this file's own preprocess. No graph walk.
    u.stage = TUStage::Preprocessing
    if !unwrap!(ci->pp())->preprocess_one(fid, mod_path) {
        u.stage    = TUStage::Failed
        u.errors   = ci->diag()->error_count() - err0
        u.warnings = ci->diag()->warn_count() - wrn0
        if opts.capture_diags {
            u.diags = std::move(collector->diags)
        }

        return u
    }

    u.ctx = ci->global_scope()->get_context(fid)
    if u.ctx == &null {
        u.stage = TUStage::Failed
        if opts.capture_diags {
            u.diags = std::move(collector->diags)
        }

        return u
    }

    if (opts.stop_at as u8) > (TUStage::Preprocessing as u8) {
        // 4: index then parse, both single-fid, both on this thread. The batch
        // path fans these across the pool and runs an ordered diag flusher
        // behind them; with one file there is nothing to order or overlap.
        u.stage = TUStage::Parsing
        ci->parse_one(fid)
        u.ctx->diag_sink.drain_into(ci->diag(), u.ctx->sm)
    }

    u.tu            = u.ctx->tu
    u.errors        = ci->diag()->error_count() - err0
    u.warnings      = ci->diag()->warn_count() - wrn0
    u.ok            = u.tu != &null && !ci->diag()->has_fatal()
    u.added_imports = ci->unresolved_import_count(fid)
    if opts.capture_diags {
        u.diags = std::move(collector->diags)
    }

    if u.added_imports > 0 {
        kairo::Logger::warn(
            kairo::Logger::Stage::Driver,
            f"reparse: fid={fid} has {u.added_imports} import(s) with no live target; "
            "single-file reparse does not resolve imports   run parse_file() to make this unit whole",
        )
    }

    if u.stage != TUStage::Failed {
        u.stage = opts.stop_at
    }

    return u
}

/// releases every registered fid, dependency order handled internally.
///
/// release() refuses while another live TU still imports the fid, so
/// a caller sweeping a whole batch has to release LEAVES LAST   the
/// importers first. Rather than make every caller know the graph
/// order, CompilerInstance::release_set goes in passes until one
/// frees nothing: each pass removes the current importers and exposes
/// the next layer.
///
///          A tool walking a directory needs this. Nothing is reclaimed until
///          the CompilerInstance dies otherwise, so kfmt over a large tree
///          would hold every AST it has ever parsed.
///
/// **Note:** over files Sema has checked, at Parsing or below, each pass
/// walks the build-wide stores once to take its files out of them
/// (release): the cost is import depth x the stores' size, not one walk
/// per file. An owner that destroys the instance next sets
/// CompilerInstance::ending first and pays none of it.
///
/// ### Returns
/// the number of fids released.
pub fn release_all(ci: *CompilerInstance?, from: TUStage) -> usize {
    if ci == &null {
        return 0
    }

    return ci->release_set(ci->global_scope()->all_fids(), from)
}

/// The arena blocks of the trees in `ci`'s table, into `out`: every
/// tree, or with `kairo_only` every tree but an imported header's.
///
/// release() refuses a header's tree (its declarations are every
/// importer's), and a check gives the instance one whatever the files
/// import: the tree of the compiler's builtin names. It is in the table
/// before and after a release of everything, so it is no released tree.
priv fn _test_trees(ci: *CompilerInstance, out: *kairo::AddrRanges, kairo_only: bool) {
    out->label(kairo::std::to_std_string("a tree"))
    for var f: u32 in ci->global_scope()->all_fids() {
        if kairo_only && ci->is_foreign_fid(f) {
            continue
        }

        var *c? = ci->global_scope()->get_context(f)
        if c != &null {
            c->ranges_into(out, 0)
        }
    }

    out->seal()
}

/// How many canonical types and instances name an address in `where_`.
/// Nothing in `where_` is read.
priv fn _test_named(ci: *CompilerInstance, where_: *kairo::AddrRanges) -> usize {
    var shells = llvm::DenseSet<u64>()
    var gone   = llvm::DenseSet<u64>()
    var types = ci->global_scope()->types()->sweep(where_, &shells, &gone, true)
    return types + instances_naming(ci->global_scope(), where_)
}

/// How many blocks of `a` start inside a block of `b`: the same memory,
/// handed out twice.
priv fn _test_shared(a: *kairo::AddrRanges, b: *kairo::AddrRanges) -> usize {
    var n: usize = 0
    for var i: usize = 0; i < (a->ranges.size()); ++i {
        if b->has(unsafe ((a->ranges[i].lo) as unsafe *const void)) {
            n += 1
        }
    }

    return n
}

/// Whether every block of `trees` is a block of a tree `ci` took out of
/// its table and keeps allocated (CompilerInstance::retired): an address
/// a store still holds is then no other declaration's.
priv fn _test_kept(ci: *CompilerInstance, trees: *kairo::AddrRanges) -> bool {
    var kept = kairo::AddrRanges()
    ci->retired_ranges(&kept, &null, false)
    return _test_shared(trees, &kept) == trees->ranges.size()
}

/// The command line of Test()'s instances: `entry` over the files of
/// `dir`, with no library root (nothing here needs one, and no header is
/// read).
priv fn _test_words(const dir: string, const entry: string) -> [string] {
    var words: [string]
    words.push(entry.copy())
    words.push("-I")
    words.push(dir.copy())
    words.push("--no-builtins")
    words.push("--no-oslib")
    words.push("--no-syslib")
    words.push("--no-stdlib")
    words.push("--threads=1")
    words.push("--type-check-only")
    return words
}

/// Test()'s first part: a graph that was only parsed. No store is keyed
/// by its trees, so a Parsing release resets the tree in place and keeps
/// nothing, and release_all returns.
priv fn _test_parsed_only(words: [string], const entry: string) -> i32 {
    var *ci   = @create CompilerInstance(words)
    var owner = OwnedUnit()
    owner.adopt(ci)
    if !ci->args_ok() {
        io::println("FAIL: the command line was refused")
        return 1
    }

    ci->initialize(Path::cwd())
    var to_parse = ParseOptions{}
    to_parse.as_module = true
    var u = parse_file(ci, Path(entry), to_parse)
    if !u.clean() {
        io::println(f"FAIL: the entry does not parse: {u.first_error()}")
        return 1
    }

    var errors = 0
    if release_all(ci, TUStage::Parsing) < 1 {
        io::println(
            "FAIL: release_all at Parsing released nothing of a parsed graph",
        )

        errors += 1
    }

    if ci->global_scope()->get_context(u.fid) == &null {
        io::println(
            "FAIL: a parsed, unchecked file lost its context to a Parsing release",
        )

        errors += 1
    }

    if !ci->retired.is_empty() {
        io::println("FAIL: a tree no store is keyed by was kept")
        errors += 1
    }

    return errors
}

/// release(), release_all() and reparse() over files Sema has checked.
///
/// The build-wide stores are keyed by declaration addresses, so what is
/// checked here is by address: after a release no instance names the
/// released tree, the released tree stays allocated (every block of it
/// is a kept tree's), no store names an address in an arena the file's
/// next parse fills, and the tree parsed next shares no arena block with
/// the released one (a block handed out again puts a new declaration on
/// a stale key). Then the same instance checks further entries against
/// the files it kept, and reports what their text says.
pub fn Test() -> i32 {
    // clang's targets, as every tool's main registers them before an
    // instance exists
    llvm::InitializeAllTargetInfos()
    llvm::InitializeAllTargets()
    llvm::InitializeAllTargetMCs()
    llvm::InitializeAllAsmParsers()
    llvm::InitializeAllAsmPrinters()

    var errors = 0
    var check = fn (what: string, ok: bool) -> i32 {
        if ok {
            return 0
        }

        io::println(f"FAIL: {what}")
        return 1
    }

    var dir = Path::make_temp_dir("kairo-release-test")
    if dir.is_empty() {
        io::println("FAIL: no temp dir")
        return 1
    }

    finally {
        Path::remove_tree(dir)
    }

    // Three entries over three shared files: a record others name as
    // Box<Point> and [Point; 2], a generic and a record of each entry's
    // own, and a conformance whose conformer is no file's.
    var gen_text = "pub class <T> Box {\n    pub var v: T\n\n    pub fn get(self) -> T {\n        return self.v\n    }\n}\n"
    var iface_text = "pub interface Named {\n    fn name_len(const self) -> i32\n}\n\npub fn <T impl Named> len_of(v: T) -> i32 {\n    return v.name_len()\n}\n"
    var rec_text = "import iface::*\n\npub struct Point {\n    pub var x: i32\n    pub var y: i32\n}\n\nextend i32 impl Named {\n    pub fn name_len(const self) -> i32 = 4\n}\n\npub fn origin(shift: i32) -> Point {\n    return Point{x: shift, y: shift}\n}\n"
    var main_text = "import gen::*\nimport iface::*\nimport rec::*\n\nstruct Local {\n    var p: Point\n}\n\nfn <T> same(v: T) -> T {\n    return v\n}\n\nfn first(const ps: [Point; 2]) -> i32 {\n    return ps[0].y\n}\n\nfn main() -> i32 {\n    var b = Box<Point>{v: origin(2)}\n    var l = Box<Local>{v: Local{p: origin(1)}}\n    var n: i32 = same(7)\n    return b.get().x + l.get().p.x + len_of(n)\n}\n"
    var other_text = "import gen::*\nimport iface::*\nimport rec::*\n\nfn <T> twice(v: T) -> T {\n    return v\n}\n\nfn other() -> i32 {\n    var b = Box<Point>{v: origin(3)}\n    return b.get().y + len_of(twice(5))\n}\n"
    // `q` is no member of Point
    var bad_text = "import rec::*\n\nfn bad() -> i32 {\n    return origin(1).q\n}\n"

    var main_path  = dir.copy() + "/main.k"
    var other_path = dir.copy() + "/other.k"
    var bad_path   = dir.copy() + "/bad.k"
    if !(LinkFS::write(dir.copy() + "/gen.k", gen_text)
        && LinkFS::write(dir.copy() + "/iface.k", iface_text)
        && LinkFS::write(dir.copy() + "/rec.k", rec_text)
        && LinkFS::write(main_path, main_text)
        && LinkFS::write(other_path, other_text)
        && LinkFS::write(bad_path, bad_text)) {
        io::println("FAIL: the files could not be written")
        return 1
    }

    errors += _test_parsed_only(_test_words(dir, main_path), main_path)

    var *ci = @create CompilerInstance(_test_words(dir, main_path))
    // the instance's end is OwnedUnit's: a release of everything, then the destroy
    var owner = OwnedUnit()
    owner.adopt(ci)
    if !ci->args_ok() {
        io::println("FAIL: the command line was refused")
        return 1
    }

    ci->initialize(Path::cwd())
    var *gs = ci->global_scope()

    // Each entry is the module the driver would name it, as the inputs of
    // one `kairo` run are.
    var to_sema = ParseOptions{}
    to_sema.stop_at   = TUStage::Sema
    to_sema.as_module = true
    var to_parse = ParseOptions{}

    var u      = parse_file(ci, Path(main_path), to_sema)
    var *uctx? = u.ctx
    if !u.clean() || uctx == &null {
        io::println(f"FAIL: the first entry does not check: {u.first_error()}")
        return 1
    }

    // 1: the first entry, released at Parsing and parsed again.
    var entry_mod = uctx->module_base.copy()
    var entry_old = kairo::AddrRanges()
    entry_old.label(kairo::std::to_std_string("the entry's checked tree"))
    uctx->ranges_into(&entry_old, 0)
    entry_old.seal()
    errors += check(
        "the check keys the stores by the entry's declarations",
        _test_named(ci, &entry_old) > 0,
    )

    errors += check(
        "a checked file nothing imports is released at Parsing",
        release(ci, u, TUStage::Parsing),
    )

    errors += check(
        "no instance names the released entry",
        instances_naming(gs, &entry_old) == 0,
    )

    errors += check(
        "the released entry's tree stays allocated",
        _test_kept(ci, &entry_old),
    )

    var table_1 = kairo::AddrRanges()
    _test_trees(ci, &table_1, false)
    errors += check(
        "the released entry's arena is not the one its next parse fills",
        _test_shared(&table_1, &entry_old) == 0,
    )

    var r      = reparse(ci, u.fid, to_parse)
    var *rctx? = r.ctx
    if !r.ok || rctx == &null {
        io::println(
            f"FAIL: the released entry does not parse again: {r.first_error()}",
        )

        return errors + 1
    }

    // The release took the entry's context out of the table, and the
    // re-parse is preprocessed under the path the kept tree has: a file
    // checked as a module does not come back as a pathless one.
    errors += check(
        "the entry is checked under a module path (-I names its directory)",
        entry_mod.segments.size() > 0,
    )

    errors += check(
        "the reparsed entry has the module path it was checked under",
        rctx->module_base == entry_mod,
    )

    var entry_new = kairo::AddrRanges()
    entry_new.label(kairo::std::to_std_string("the entry's new tree"))
    rctx->ranges_into(&entry_new, 0)
    entry_new.seal()
    errors += check(
        "the entry's new tree shares no block with the released one",
        _test_shared(&entry_new, &entry_old) == 0,
    )

    errors += check(
        "no store names an address of the entry's new, unchecked tree",
        _test_named(ci, &entry_new) == 0,
    )

    // The entry is not checked again (a file is checked once per
    // instance): it leaves the table before the next entry's check.
    release(ci, r, TUStage::Lexing)

    // 2: further entries, checked against the files the instance kept.
    var o      = parse_file(ci, Path(other_path), to_sema)
    var *octx? = o.ctx
    if !o.clean() || octx == &null {
        io::println(
            f"FAIL: a second entry does not check after the release: {o.first_error()}",
        )

        return errors + 1
    }

    var b     = parse_file(ci, Path(bad_path), to_sema)
    var first = b.first_error()
    errors += check(
        "a third entry's error is reported",
        b.errors == 1 && "no member named 'q' in 'Point'" in first,
    )

    // 3: a checked entry, reparsed in one step.
    var other_old = kairo::AddrRanges()
    other_old.label(
        kairo::std::to_std_string("the second entry's checked tree"),
    )

    octx->ranges_into(&other_old, 0)
    other_old.seal()
    errors += check(
        "the second check keys the stores by its entry's declarations",
        _test_named(ci, &other_old) > 0,
    )

    var r2      = reparse(ci, o.fid, to_parse)
    var *r2ctx? = r2.ctx
    if !r2.ok || r2ctx == &null {
        io::println(
            f"FAIL: a checked entry does not reparse: {r2.first_error()}",
        )

        return errors + 1
    }

    errors += check(
        "no instance names the reparsed entry's old tree",
        instances_naming(gs, &other_old) == 0,
    )

    errors += check(
        "the reparsed entry's old tree stays allocated",
        _test_kept(ci, &other_old),
    )

    var other_new = kairo::AddrRanges()
    other_new.label(kairo::std::to_std_string("the second entry's new tree"))
    r2ctx->ranges_into(&other_new, 0)
    other_new.seal()
    errors += check(
        "the reparsed entry's tree shares no block with its old one",
        _test_shared(&other_new, &other_old) == 0 && _test_shared(&other_new, &entry_old) == 0,
    )

    errors += check(
        "no store names an address of the reparsed, unchecked tree",
        _test_named(ci, &other_new) == 0,
    )

    // 4: everything, released at Parsing. the builtin names' tree is a
    // header's, release refuses it so its in the table before and after:
    // the released trees are the Kairo files' only (_test_trees)
    var all_old = kairo::AddrRanges()
    _test_trees(ci, &all_old, true)
    errors += check(
        "release_all releases the five Kairo files of the table",
        release_all(ci, TUStage::Parsing) == 5,
    )

    errors += check(
        "no instance names a released tree",
        instances_naming(gs, &all_old) == 0,
    )

    errors += check(
        "every released tree stays allocated",
        _test_kept(ci, &all_old),
    )

    var table_4 = kairo::AddrRanges()
    _test_trees(ci, &table_4, false)
    errors += check(
        "no released arena is one a next parse fills",
        _test_shared(&table_4, &all_old) == 0,
    )

    return errors
}
