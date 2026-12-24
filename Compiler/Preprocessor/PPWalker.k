/// --- The Kairo Project ---------------------- Preprocessor/PPWalker.k --- ///
///
///   PPWalker: the preprocessor walk over one file, run in wave order.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "vector"
ffi "c++" import "string"
ffi "c++" import "algorithm"

import AST::Context::ASTContext::ASTContext
import AST::Context::TranslationUnit::{
    DeferredMacroError,
    ForeignMacroState,
    ForeignMacroUse,
    TranslationUnit,
}
import AST::LangItems::{
    LangAttrs,
    LangIntrinsics,
    LangMacros,
    LowerTargets,
}
import AST::Mixin::Annotation::{
    AnnotationEntry,
    AnnotationKind,
    VisibilityKind,
}
import AST::Mixin::FFILinkage::LinkageKind
import AST::Node::Declarations::{
    ImportDecl,
    ImportItem,
    ImportKind,
    MacroDecl,
    MacroParamSpec,
}
import AST::Node::Statements::{
    FFILang,
    ffi_lang_of_literal,
    unsupported_ffi_lang_message,
}
import AST::VisibilityFacts::{
    default_visibility_of,
    module_dir_of_path,
}
import Config::Invocation::CompilerInvocation
import Config::Preprocessor::PreprocessorOptions
import Diagnostic::Code::DiagCode
import Diagnostic::Engine::DiagEngine
import Diagnostic::Registry::DiagID
import Diagnostic::Severity::DiagSeverity
import Interop::Clang::ClangBackend::ClangBackend
import Interop::Clang::HeaderSet::HeaderSet
import Interop::Clang::HeaderSetCache::HeaderSetCache
import Lexer::Immediate::{
    Immediate,
    ImmediateTable,
    next_string_segment,
}
import Lexer::Lexer::Lexer
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Macro::Sentinel::MacroSentinel
import Macro::UnknownMacro::{
    label_unknown_macro,
    unknown_macro_message,
}
import Native::TimeReport::KTimeRecord
import Parser::Shared::ImportGrammar::{
    ImportSpec,
    is_path_keyword,
    names_path_keyword,
}
import Parser::Shared::StringOperand::{
    StringOperand,
    finish_unsupported_ffi_lang,
    prefixed_range,
    refused_prefix,
    refused_prefix_fixable,
    refused_prefix_message,
    refused_suffix_message,
}
import Preprocessor::DepScanner::{
    BRANCH_DEAD,
    BRANCH_LIVE,
    BRANCH_OPEN,
    BRANCH_SEMA,
    CHAIN_TAKEN,
    CHAIN_UNCHECKED,
    COND_FALSE,
    COND_OPEN,
    COND_SEMA,
    COND_TRUE,
    DepScanner,
    branch_of_cond,
    fold_cond_or,
    target_defines,
    unchecked_eval_if_ahead,
}
import Preprocessor::FileImportIndex::FileImportIndex
import Preprocessor::MacroTable::{
    MacroEntry,
    MacroTable,
}
import Preprocessor::PreprocessorSymbolTable::{
    PreprocessorSymbolTable,
    SymbolID,
}
import Preprocessor::ScopeTracker::{
    ModuleVisibility,
    ScopeTracker,
}
import Preprocessor::StreamCursor::StreamCursor
import Preprocessor::TokenSource::{
    InvokeHop,
    TokenSource,
}
import Resolution::ImportProbe::ImportResolver
import Resolution::ModulePath::ModulePath
import Support::Ascii::{
    is_ident_char,
    is_ident_start,
}
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Support::TimeReport::{
    TimeRegion,
    TimeSampled,
    time_enabled,
    time_region,
}
import Token::IdentifierToken::IdentifierToken
import Token::Token::Token
import Token::TokenBuffer::TokenBuffer
import Token::TokenCacheManager::TokenCacheManager
import Token::TokenKind::TokenKind
import Token::TokenText::TokenText
import std
import std::io

/// A PPWalker's one read of its file (PPWalker::_phase).
pub enum WalkPhase derives u8 {
    Fresh,      ///< constructed; set_* may still configure the read.
    Collecting, ///< collect_macros(): macro definitions only, nothing emitted.
    Walking,    ///< run(): the walk proper.
    Done,       ///< the read is over; the walker is only queried and destroyed.
}

/// Splits a run of macro-argument tokens at the commas outside every `()`,
/// `[]` and `{}`. It is fed one token at a time, so a user macro's raw
/// arguments (split before expansion) and a value-position builtin's
/// expanded ones (split after it) share one rule without a copy of the run.
/// An expanded token arrives wrapped (TkMacroExpand, its origin chain in
/// `imm`); feed_as classifies it by the kind it was before the wrap, while
/// the buffers keep the wrapped token so diagnostics still read its origin.
class ArgSplitter {
    var args:    [*TokenBuffer<512>]
    var current: *TokenBuffer<512>
    var paren:   i32                 = 0
    var square:  i32                 = 0
    var brace:   i32                 = 0

    fn ArgSplitter(self) {
        self.current = @create TokenBuffer<512>()
    }

    fn feed(self, tok: Token) {
        self.feed_as(tok, tok.kind)
    }

    /// Feeds `tok`, splitting and nesting as if it were of `kind`.
    fn feed_as(self, tok: Token, kind: TokenKind) {
        if kind == TokenKind::OpLParen {
            self.paren += 1
        } else if kind == TokenKind::OpRParen {
            self.paren -= 1
        } else if kind == TokenKind::OpLSquare {
            self.square += 1
        } else if kind == TokenKind::OpRSquare {
            self.square -= 1
        } else if kind == TokenKind::OpLBrace {
            self.brace += 1
        } else if kind == TokenKind::OpRBrace {
            self.brace -= 1
        } else if kind == TokenKind::OpComma
            && self.paren == 0
            && self.square == 0
            && self.brace == 0 {
            self.args.push(self.current)
            self.current = @create TokenBuffer<512>()
            return
        }

        self.current->append(tok)
    }

    /// Every argument fed, the run after the last top-level comma included;
    /// the caller owns the buffers. `trailing_comma`: the written arguments
    /// end in `,` (`m!(1, 2,)`), so an empty run after it is no argument.
    /// Told by the caller from the raw tokens: after expansion `x, rest!(a)`
    /// also ends in a comma, and that empty run IS an argument.
    fn finish(self, trailing_comma: bool) -> [*TokenBuffer<512>] {
        if trailing_comma && self.current->size() == 0 && self.args.size() > 0 {
            @destroy self.current
            return self.args
        }

        self.args.push(self.current)
        return self.args
    }
}

const BRACE_MODULE: u8 = 0
const BRACE_BRANCH: u8 = 1
const BRACE_BLOCK:  u8 = 2
const BRACE_GROUP:  u8 = 3

/// Why a condition is undecided in the walk, for S109N: it reads more than
/// the preprocessor folds; a `defined!` that an ffi header may answer; a
/// `defined!` with no target to answer it (no clang); a `defined!` a
/// cycle's collecting read leaves to the walk.
const WHY_SEMA:   u8 = 1
const WHY_FFI:    u8 = 2
const WHY_TARGET: u8 = 3
const WHY_CYCLE:  u8 = 4

/// PPWalker::_ffi_scan: not read yet, no ffi import, one or more.
const FFI_UNREAD: u8 = 0
const FFI_NONE:   u8 = 1
const FFI_SOME:   u8 = 2

/// A branch guard is the `#if` expression under which the branch is taken,
/// as clang's preprocessor reads it: "1" always, "0" never, "" when the
/// condition has no `#if` form (a condition that is not only `defined!`,
/// `true`, `false`, `!`, `&&`, `||` and parentheses), else the expression.
priv fn guard_and(const a: string, const b: string) -> string {
    if a.is_empty() || b.is_empty() {
        return ""
    }

    if a == "0" || b == "0" {
        return "0"
    }

    if a == "1" {
        return b.copy()
    }

    if b == "1" {
        return a.copy()
    }

    return "(" + a + ") && (" + b + ")"
}

priv fn guard_not(const a: string) -> string {
    if a.is_empty() {
        return ""
    }

    if a == "1" {
        return "0"
    }

    if a == "0" {
        return "1"
    }

    return "!(" + a + ")"
}

pub class PPWalker {
    priv var _splices:          [*TokenBuffer<512>] ///< frame backing; freed in finalize
    priv var _opts:             PreprocessorOptions
    priv var _src:              *TokenSource
    priv var _imports:          *FileImportIndex
    priv var _tracker:          *ScopeTracker
    priv var _out:              *TokenBuffer<512>?
    priv var _ctx:              *ASTContext
    priv var _tu:               *TranslationUnit
    priv var _macros:           *MacroTable
    priv var _sym:              *PreprocessorSymbolTable
    priv var _sm:               *SourceManager
    priv var _tcm:              *TokenCacheManager
    priv var _diag:             *DiagEngine
    priv var _imm:              *ImmediateTable
    priv var _lexer:            *Lexer
    priv var _inv:              *CompilerInvocation?
    priv var _sink:             *TokenBuffer<512>
    priv var _unique_tag_cache: llvm::StringMap<u32> ///< probed only, never iterated
    priv var _fid:              u32                      = u32::MAX //< invalid sentinel
    priv var _expansion_count:  i32                      = 0
    /// Outermost-invocation sites whose chain already hit --cmax-macro-depth.
    /// Every deeper hop of a runaway chain trips the same limit; one R008E per
    /// chain says it, the rest are noise that buries the real error.
    priv var _depth_reported: llvm::DenseSet<u64> ///< `raw as u64`: any u32 raw location is a valid key
    /// `defined!` invocations passed through to the parser (by the name
    /// token's location), so the rescan of their own output does not take
    /// them for an invocation again.
    priv var _defined_raw:    llvm::DenseSet<u64>     ///< `raw as u64`, as _depth_reported
    priv var _unique_counter: u32                 = 0

    /// A macro a block defines (_in_block), visible to the end
    /// of that block and never in the MacroTable: no other file and no
    /// sibling block can name it.
    struct BlockMacro {
        var entry: *MacroEntry = unset_ptr<MacroEntry>()
        var depth: i32 ///< the defining block's place in _braces, from 1.
    }

    priv var _block_macros: [Self::BlockMacro] ///< innermost block last.

    /// An import a block writes (ImportDecl::block_scoped), until the `}`
    /// that closes the block stamps its block_end.
    struct BlockImport {
        var decl:  *ImportDecl           = unset_ptr<ImportDecl>()
        var depth: i32 ///< the block's place in _braces, from 1.
        var mark:  FileImportIndex::Mark ///< the macro bindings before it.
    }

    priv var _block_imports: [Self::BlockImport] ///< innermost block last.

    /// The attributes written before the import being read. The import
    /// never reaches the parser, so they go on its ImportDecl here, and the
    /// attribute check refuses them there.
    priv var _import_attrs: [AnnotationEntry]
    /// Every `{` the walk has open, outermost first: BRACE_MODULE (a module's
    /// own), BRACE_BRANCH (an `eval if` branch: its declarations are the
    /// enclosing scope's, so it is no scope for a macro either), BRACE_GROUP
    /// (an `ffi "lang" { }` or `eval { }` block, which groups declarations
    /// of the enclosing scope and is no scope for a macro for the same
    /// reason) or BRACE_BLOCK.
    priv var _braces:      [u8]
    priv var _branch_next: bool = false ///< the next `{` opens an `eval if` branch.
    priv var _group_next:  bool = false ///< the next `{` opens an `ffi` or `eval` block.
    /// The next branch's BRANCH_* and its chain's CHAIN_* bits, read when
    /// its `{` is met (_branch_next).
    priv var _next_branch: u8 = BRANCH_LIVE
    priv var _next_chain:  u8 = 0
    /// One entry per BRACE_BRANCH in _braces, innermost last: the branch's
    /// BRANCH_* in the low two bits, its chain's CHAIN_* bits above them.
    priv var _branches: [u8]
    /// The same for the branch's macros (see BRANCH_LIVE): parallel to
    /// _branches, and the next branch's, read with _next_branch.
    priv var _mbranches:    [u8]
    priv var _next_mbranch: u8   = BRANCH_LIVE
    priv var _next_mchain:  u8   = 0
    priv var _mdead_depth:  i32  = 0           ///< branches DEAD for macros the walk is inside.
    /// Of those, the dead branches of an `@unchecked eval if`: an import
    /// there is skipped whole (_handle_import). _unchecked_next: `@unchecked`
    /// was read, so the `eval if` at peek(0) is one.
    priv var _unchecked_depth: i32  = 0
    priv var _unchecked_next:  bool = false
    /// The next branch's guard and its chain's guard after it, read with
    /// _next_branch (guard_and says what a guard is).
    priv var _next_guard: string = "1"
    priv var _next_prior: string = "0"
    /// Parallel to _branches: each branch's guard, and its chain's guard for
    /// the branch after it (no earlier condition held).
    priv var _guards: [string]
    priv var _priors: [string]
    /// Parallel to _branches: the condition that leaves the branch
    /// undecided (an earlier one of its chain first), invalid when it is
    /// decided, and that condition's WHY_*. The next branch's, read with
    /// _next_branch. S109E's note points here.
    priv var _conds: [SourceRange]
    priv var _whys:  [u8]
    /// Parallel to _branches: each branch's `{` where it is spelled, in the
    /// macro body for a branch a macro made. A deferred diagnostic carries
    /// them (DeferredMacroError::branches): every token an expansion makes
    /// reads at the invocation, so its location cannot name the branch.
    priv var _branch_braces: [SourceRange]
    priv var _next_cond:     SourceRange   = SourceRange::invalid()
    priv var _next_why:      u8            = 0
    /// _cond_value's verdict on the condition it read, when undecided: the
    /// operand (a `defined!`) or the whole condition, and its WHY_*.
    priv var _cu_at:  SourceRange = SourceRange::invalid()
    priv var _cu_why: u8          = 0
    /// _cond_value reads with every rule (the macros' verdict) rather than
    /// only Kairo macros and -D names (the text's).
    priv var _cu_full: bool = true
    /// The target's clang, for its predefined macros (_target_macro). Null
    /// in tooling runs with no clang: a `defined!` of a name that is no
    /// Kairo macro then stays undecided.
    priv var _backend: *ClangBackend? = null
    /// The modules the dependency scan left out of the graph because only
    /// untaken imports reach them (PreProcessor::_left_out); null in a run
    /// with no scan.
    priv var _left_out:    *{u32}?       = null
    priv var _ffi_scan:    u8            = FFI_UNREAD ///< _file_imports_ffi's answer, once read.
    priv var _open_depth:  i32           = 0 ///< BRANCH_OPEN branches the walk is inside.
    priv var _sema_depth:  i32           = 0 ///< BRANCH_SEMA branches the walk is inside.
    priv var _skip_dead:   bool          = false ///< the `{` just emitted opened a BRANCH_DEAD branch.
    priv var _block_owned: [*MacroEntry] ///< every block macro of the walk; freed with it.

    /// ffi headers this file imports, spelled as HeaderSet::unquote does,
    /// deduped, in SOURCE ORDER: the key of the one HeaderSet _finalize
    /// requests. Order is part of the key because it is part of the meaning:
    /// a header may depend on what an earlier one declared or defined.
    priv var _ffi_headers: [string]
    /// Parallel to _ffi_headers: written `ffi "c"`. Carried into the set so
    /// the C ones are parsed, and linked, as extern "C".
    priv var _ffi_c: [u8]
    /// Parallel to _ffi_headers: the header string's span. A clang error at
    /// the set's synthesized `#include` line reports here, not at <injected>.
    priv var _ffi_locs: [SourceRange]
    /// Parallel to _ffi_headers: the `#if` expression the header is included
    /// under, "" for always. An import inside an `eval if` branch that only
    /// clang's macros decide gets the branch's guard, so the set's own
    /// preprocessor skips it where the branch is not taken: a header for
    /// another target (<emmintrin.h> on aarch64) is never read.
    priv var _ffi_guards: [string]
    /// The file's `@set_file_target` string, "" for none: its header set
    /// is parsed at that level, as the file's code is built at it.
    priv var _line: string
    /// Null in tooling runs with no clang: ffi imports then resolve to nothing.
    priv var _headers: *HeaderSetCache? = null

    /// # C macro uses (_foreign_use, decided by _finalize)

    /// The index of this walk's first entry in the TU's foreign_macro_uses.
    priv var _foreign_base: usize = 0
    /// Parallel to this walk's entries: the use is in an OPEN branch, so
    /// its R013E, if the file has no ffi import, is already filed for Sema.
    priv var _foreign_open: [bool]
    /// The deferred_macro_errors index of each of those filed R013Es.
    priv var _foreign_deferred: [usize]

    /// # Pass timing (--time-passes)
    ///
    ///   Handles resolved once in run(), null when timing is off, which is
    ///   what makes the sampled scopes below cost a single null check on the
    ///   per-token path. Counters are per-walker, hence per-file and per-thread;
    ///   a shared counter would put a contended cache line in the token loop,
    ///   which is the exact cost sampling exists to avoid.

    priv var _t_detect: unsafe *KTimeRecord = &null
    priv var _t_emit:   unsafe *KTimeRecord = &null
    /// The builtin module's scope, searched after this file's own imports
    /// (PreProcessor::_walk_one sets it on every file outside the builtin
    /// root). Unset for the builtin files and with the prelude off.
    priv var _prelude:     ModulePath
    priv var _has_prelude: bool       = false
    priv var _c_detect:    u32        = 0
    priv var _c_emit:      u32        = 0

    /// # Import cycles (PreProcessor::_prelex_cycles)

    /// Where this walker is. A walker does ONE read of its file: either
    /// collect_macros() (an import cycle's first read) or run(), never both
    /// (the collecting walker is destroyed, and the walk gets a new one told
    /// assume_macros_known()). Collecting: nothing is emitted, and only macro
    /// definitions and scope tokens are acted on. The set_* configuration
    /// belongs before the read, while the walker is Fresh: the token source
    /// takes its replay frame before the first pull.
    priv var _phase: WalkPhase = WalkPhase::Fresh
    /// This file's macros are registered already: by collect_macros() on an
    /// earlier walker (assume_macros_known), or by this one's own collect.
    /// run() steps over each definition instead of defining it again.
    priv var _macros_known: bool = false
    /// ig_err is silent: the grammar is re-read for its tokens alone, and
    /// whatever it had to say was said on the first read. Only ever turned
    /// on around one grammar call, saved before and restored after (never
    /// set then cleared), so a nested quiet read cannot unmute the outer
    /// one; the calls that sit in a block of their own restore it in a
    /// `finally`, so no exit from that block leaves the walk muted.
    priv var _quiet: bool = false

    fn PPWalker(self,
                fid:         u32,
                lexer:       *Lexer,
                ctx:         *ASTContext,
                tu:          *TranslationUnit,
                macros:      *MacroTable,
                resolver:    *ImportResolver,
                sym:         *PreprocessorSymbolTable,
                sm:          *SourceManager,
                tcm:         *TokenCacheManager,
                diag:        *DiagEngine,
                const opts:  PreprocessorOptions,
                module_base: ModulePath,
                headers:     *HeaderSetCache? = null) {
        self._fid     = fid
        self._headers = headers
        self._lexer   = lexer
        self._ctx     = ctx
        self._tu      = tu
        self._macros  = macros
        self._sym     = sym
        self._sm      = sm
        self._tcm     = tcm
        self._diag    = diag
        self._opts    = opts.copy()
        self._imm     = lexer->get_imm_tbl()
        self._out     = @create TokenBuffer<512>()
        self._src = @create TokenSource(
            lexer,
            opts.max_token_count,
            diag,
        )

        // entries already listed are an earlier walk's: _finalize decides
        // only this walk's
        self._foreign_base = tu->foreign_macro_uses.size()

        self._src->set_preserve_comments(opts.preserve_comments)
        self._src->set_file_name(sm->get_filename(fid))

        // before this file registers a macro or looks one up: `prot` is
        // checked against it on both sides
        macros->set_module_dir(
            fid,
            module_dir_of_path(sm->get_filename(fid), resolver),
        )

        self._imports = @create FileImportIndex(
            sym,
            sm,
            tcm,
            resolver,
            macros,
            diag,
            fid,
            opts,
        )

        self._tracker = @create ScopeTracker(
            sym,
            sm,
            self._imm,
            tcm,
            module_base,
        )

        self._sink = self._out
    }

    /// The backend whose target answers `defined!` of a name that is no
    /// Kairo macro, in a file with no ffi import. Set before the read.
    fn set_backend(self, be: *ClangBackend?) {
        self._backend = be
    }

    /// The compile's options, for the macros the driver gives a value with
    /// no source of their own (_driver_int).
    fn set_invocation(self, inv: *CompilerInvocation?) {
        self._inv = inv
    }

    /// This walk is of a toolchain library file (TokenSource::set_library_file).
    fn set_library_file(self, on: bool) {
        self._src->set_library_file(on)
    }

    /// This file has more tokens than the budget (TokenSource::budget_tripped).
    fn token_budget_tripped(self) -> bool {
        return self._src->budget_tripped()
    }

    /// The modules the scan left out (PreProcessor::_left_out). Set before
    /// the read.
    fn set_left_out(self, left_out: *{u32}?) {
        self._left_out = left_out
    }

    /// Whether this file has an ffi import, as the dependency scan read it
    /// (ScanRecord::imports_ffi: 1 none, 2 some, 0 not known), so
    /// _file_imports_ffi need not lex the file for it. Set before the read.
    fn set_imports_ffi(self, known: u8) {
        if known == 1 {
            self._ffi_scan = FFI_NONE
        } else if known == 2 {
            self._ffi_scan = FFI_SOME
        }
    }

    /// the prelude for macros: the file behaves as though it wrote
    /// `import builtin::*`, searched after its own imports so an explicit
    /// import, or the file's own macro, of the same name wins.
    fn set_prelude_scope(self, const scope: ModulePath) {
        eval if !defined!(NDEBUG) {
            self._check_fresh("set_prelude_scope")
        }

        self._prelude     = scope.copy()
        self._has_prelude = true
    }

    /// an import the file did not write: a prelude-shaped wildcard
    /// of `target` (an f256 / f512 class file). Called after
    /// run(), so the TU gets it where the driver's builtin prelude
    /// import also lands, after every written one. Its edge orders
    /// Sema (the class is typed first, its N binding the lang item),
    /// and it binds the class's names as the builtin root's
    /// re-export did when every program loaded it.
    ///
    /// With `qualified`, the import is of a module the file names by that
    /// full path without importing it (DepGraph::qualified): a plain one
    /// that binds no name, for the edge, and that N and T match the path
    /// against (ImportDecl::qualified_path). `extras`, the module's other
    /// files when several pin it, get an edge of the same import each, as a
    /// written import's do.
    fn add_implicit_import(self,
                           target:          u32,
                           const qualified: string = "",
                           extras:          *const [u32]? = null) {
        var rng = SourceRange::invalid()
        if !is_null_addr(self._sm) {
            var loc = self._sm->get_loc(self._fid, 0)
            rng = SourceRange(loc, loc)
        }

        var *id = ImportDecl::create(self._ctx, rng, ImportKind::Native)
        id->is_wildcard    = qualified.is_empty()
        id->qualified_path = qualified.copy()
        id->is_prelude     = true
        id->resolved_fid   = target
        id->file_seg_count = 1
        self._tu->imports.push(id)

        var others: [u32]
        if extras != &null {
            others = unwrap!(extras)->copy()
        }

        self._tu->add_import_edges(id, target, others)
    }

    // Not transferable: it owns its output, sources and tracker and is addressed by the parsers it drives; a copy would free them twice.
    @copy fn PPWalker(self, const other: Self) = delete

    fn op finally (self) {
        if self._out != &null {
            @destroy self._out
            self._out = &null
        }

        for b in self._splices {
            if !is_null_addr(b) {
                @destroy b
            }
        }

        for e in self._block_owned {
            if !is_null_addr(e) {
                @destroy e
            }
        }

        self._splices.clear()

        @destroy self._src

        @destroy self._imports

        @destroy self._tracker
    }

    /// # shared-grammar host surface (raw kinds; stream is pre-expansion)

    /// The shared grammars read this walk's stream through a StreamCursor:
    /// it reports into the walk's engine, and nothing while the walk is quiet.
    priv fn _silent_cursor(self) -> StreamCursor {
        return StreamCursor(self._src, &null)
    }

    priv fn _cursor(self) -> StreamCursor {
        var diag: *DiagEngine? = null
        if !self._quiet {
            diag = self._diag
        }

        return StreamCursor(self._src, diag)
    }

    /// An error of the walk's own grammar (ffi imports), reported as the
    /// shared grammars report theirs.
    priv fn _err(self, r: SourceRange, const msg: string, code: DiagID) {
        var cur = self._cursor()
        cur.ig_err(r, msg, code)
    }

    /// Frame 0 from tokens already lexed (TokenSource::set_replay).
    fn set_replay(self, toks: unsafe *[Token]) {
        eval if !defined!(NDEBUG) {
            self._check_fresh("set_replay")
        }

        self._src->set_replay(toks)
    }

    /// collect_macros() ran for this file on an earlier walker.
    fn assume_macros_known(self) {
        eval if !defined!(NDEBUG) {
            self._check_fresh("assume_macros_known")
        }

        self._macros_known = true
    }

    /// Debug builds: `what` configures the read, so it must come before it.
    priv fn _check_fresh(self, const what: string) {
        if self._phase != WalkPhase::Fresh {
            kairo::std::ice_fail(
                f"PPWalker::{what} after the walker started reading (phase {self._phase as u8 as u32})",
            )
        }
    }

    /// The macro DEFINITIONS of this file, registered ahead of its walk.
    ///
    /// A file sees an imported macro only once the file defining it
    /// has been walked, and the waves walk an importee first. On an
    /// import cycle there is no such order: one side of every cycle
    /// is walked before a file it imports, and its uses of that
    /// file's macros found nothing. So every file on a cycle runs
    /// this first (PreProcessor::_prelex_cycles), and the walks then
    /// see every macro of the cycle whatever their order. It acts
    /// only on what a definition needs: `macro` (and its visibility),
    /// and the `module` blocks and braces that give it its scope.
    /// Imports are stepped over, silently, so their braces are not
    /// read as scopes; a `pub import` registers its macro re-export
    /// edges (FileImportIndex::record_reexports) and nothing else.
    /// Nothing is emitted or expanded. A macro
    /// body is raw tokens, so no definition needs another file's
    /// macros to be read.
    fn collect_macros(self) {
        eval if !defined!(NDEBUG) {
            self._check_fresh("collect_macros")
        }

        self._phase = WalkPhase::Collecting
        while !self._src->at_eof() {
            var t = self._src->peek(0)
            var k = t.kind
            if k == TokenKind::TkEof {
                break
            }

            self._note_eval_if(k)
            if self._skip_dead {
                self._skip_dead = false
                self._skip_branch_body()
                continue
            }

            if k == TokenKind::KwImport {
                {
                    var cur = self._silent_cursor()
                    cur.parse_import_spec()
                }

                continue
            }

            // A block's macro is the walk's to define, where the block is.
            if k == TokenKind::KwMacro {
                if self._in_block() {
                    self._skip_macro_def()
                } else {
                    self._handle_macro_def(
                        VisibilityKind::None,
                        SourceRange::invalid(),
                    )
                }

                continue
            }

            if k == TokenKind::KwPub || k == TokenKind::KwPriv || k == TokenKind::KwProt {
                var vis =      if (k == TokenKind::KwPub) => (VisibilityKind::Public)
                          else if (k == TokenKind::KwPriv) => (VisibilityKind::Private)
                          else => VisibilityKind::Protected
                var nk = self._src->peek(1).kind
                if nk == TokenKind::KwImport {
                    self._src->next()
                    // A re-export on the cycle is needed before the walk:
                    // a file walked ahead of the one that re-exports
                    // looks up through its edge (MacroTable::find).
                    var cur  = self._silent_cursor()
                    var spec = cur.parse_import_spec()
                    if spec.ok {
                        var *id = self._build_import_decl(&spec, vis)
                        self._imports->record_reexports(
                            id,
                            *self._tracker->current_scope(),
                        )
                    }

                    continue
                }

                if nk == TokenKind::KwMacro {
                    var vr = self._src->next().range
                    if self._in_block() {
                        self._skip_macro_def()
                    } else {
                        self._handle_macro_def(vis, vr)
                    }

                    continue
                }

                if nk == TokenKind::KwModule {
                    var mv =      if (k == TokenKind::KwPub) => (ModuleVisibility::Public)
                             else if (k == TokenKind::KwPriv) => (ModuleVisibility::Private)
                             else => ModuleVisibility::Protected
                    self._src->next()
                    self._track_scope(self._src->peek(0), mv)
                    continue
                }

                self._src->next()
                continue
            }

            if self._track_scope(t, ModuleVisibility::Public) {
                continue
            }

            self._src->next()
        }

        self._phase        = WalkPhase::Done
        self._macros_known = true
    }

    /// A macro definition collect_macros() already registered, or one in a
    /// branch dead for macros: its tokens, consumed exactly as
    /// _handle_macro_def consumes them, and nothing else: no second
    /// MacroDecl, no duplicate-definition error, no diagnostic the first
    /// read already gave.
    priv fn _skip_macro_def(self) {
        var kw = self._src->next() // `macro`
        if self._src->peek(0).kind == TokenKind::OpAt {
            self._emit(kw)
            return
        }

        var cur = self._silent_cursor()
        var hdr = cur.macro_header()
        if !hdr.ok {
            self._recover_to_terminator()
            return
        }

        var builtin = self._is_builtin_name(
            TokenText::spelling(hdr.name, self._tcm),
        )

        // collect registered it unchecked: its read may see a branch
        // undecided that this walk decides.
        if !builtin {
            self._check_undecided_def(hdr.name)
        }

        if !self._src->skip_to_brace() {
            if builtin {
                self._recover_to_terminator()
            }

            return
        }

        self._src->next() // `{`
        var d: i32 = 1
        while !self._src->at_eof() && d > 0 {
            var t = self._src->next()
            if t.kind == TokenKind::OpLBrace {
                d += 1
            }

            if t.kind == TokenKind::OpRBrace {
                d -= 1
            }
        }

        if builtin {
            return
        }

        if d == 0 && self._src->peek(0).kind == TokenKind::OpSemicolon {
            self._src->next()
        }
    }

    //  The walk

    fn run(self) -> bool {
        eval if !defined!(NDEBUG) {
            self._check_fresh("run")
        }

        self._phase = WalkPhase::Walking
        finally {
            self._phase = WalkPhase::Done
        }

        // Resolved once per file, under the Walk region the wave opened. The
        // per-token scopes below check these for null before anything else, so
        // leaving them null when timing is off makes the instrumentation free.
        if time_enabled() {
            self._t_detect = time_region("Detect")
            self._t_emit   = time_region("Emit")
        }

        self._line = self._file_line()
        while !self._src->at_eof() {
            var t = self._src->peek(0)
            var k = t.kind

            if k == TokenKind::TkEof {
                break
            }

            self._note_eval_if(k)
            if self._skip_dead {
                self._skip_dead = false
                self._skip_branch_body()
                continue
            }

            if k == TokenKind::OpAt && self._import_after_attributes() {
                self._take_attributes()
                continue
            }

            if k == TokenKind::KwFfi {
                self._handle_ffi(VisibilityKind::None, SourceRange::invalid())
                continue
            }

            if k == TokenKind::KwImport {
                self._handle_import(VisibilityKind::Private)
                continue
            } // an import is priv by default

            if k == TokenKind::KwMacro {
                if self._macros_known && !self._in_block() {
                    self._skip_macro_def()
                } else {
                    self._handle_macro_def(
                        VisibilityKind::None,
                        SourceRange::invalid(),
                    )
                }

                continue
            }

            if k == TokenKind::KwPub || k == TokenKind::KwPriv || k == TokenKind::KwProt {
                var vis =      if (k == TokenKind::KwPub) => (VisibilityKind::Public)
                          else if (k == TokenKind::KwPriv) => (VisibilityKind::Private)
                          else => VisibilityKind::Protected
                var nk = self._src->peek(1).kind
                if nk == TokenKind::KwImport {
                    var kw = self._src->next() // consume visibility keyword
                    self._handle_import(vis, kw.range)
                    continue
                }

                // the keyword is the import's: emitted, it landed on the
                // next declaration of the file, since the import's own
                // tokens never reach the parser
                if self._ffi_import_at(1) {
                    var vr = self._src->next().range
                    self._handle_ffi(vis, vr)
                    continue
                }

                if nk == TokenKind::KwMacro {
                    var vr = self._src->next().range
                    if self._macros_known && !self._in_block() {
                        self._skip_macro_def()
                    } else {
                        self._handle_macro_def(vis, vr)
                    }

                    continue
                }

                if nk == TokenKind::KwModule {
                    var mv =      if (k == TokenKind::KwPub) => (ModuleVisibility::Public)
                             else if (k == TokenKind::KwPriv) => (ModuleVisibility::Private)
                             else => ModuleVisibility::Protected
                    self._emit_next() // the vis keyword is emitted, since the
                    // parser needs `pub module Foo {`
                    self._track_scope(self._src->peek(0), mv)
                    continue
                }

                self._emit_next() // plain visibility on some other decl
                continue
            }

            // scope tracking off structural tokens (module/braces)
            if self._track_scope(t, ModuleVisibility::Public) {
                continue
            }

            // invocation?
            //
            // Timed INSIDE _detect_invocation, not around this call: hoisting
            // the result out of a timing block would copy an InvocationInfo
            // (three vectors) on every token. Pessimizing the preprocessor to
            // measure the preprocessor is a bad trade.
            var inv = self._detect_invocation()
            if inv.found {
                var _tx = TimeRegion("Expand")
                self._expand(&inv)
                continue
            }

            var chain:   [InvokeHop]
            var next_tok             = self._src->next_with_origin(&chain)
            self._emit(next_tok, unsafe &chain)
        }

        {
            var _tf = TimeRegion("Finalize")
            self._finalize()
        }

        return !self._diag->has_fatal()
    }

    //  Emission single choke point + disallow backstop

    /// ### Parameters
    /// - `chain`: the token's macro-origin chain, as captured atomically by
    ///   TokenSource::next_with_origin at the moment it was pulled.
    ///   &null (the default) for tokens that are never origin-wrapped
    ///   (the poison sentinel, a proc macro's `macro`). The walk's own
    ///   passthroughs (visibility keywords, braces, `module` paths, the
    ///   `ffi "lang"` head) go through _emit_next.
    priv fn _emit(self, t: Token, chain: unsafe *[InvokeHop] = &null) {
        // Sampled, same reasoning as _detect_invocation: the single choke
        // point every token passes through.
        var _t = TimeSampled(self._t_emit, 64, &self._c_emit)
        if self._phase == WalkPhase::Collecting { // collect_macros: a read, not a walk.
            return
        }

        if self._src->in_splice() {
            if t.kind == TokenKind::KwImport || t.kind == TokenKind::KwMacro {
                // BACKSTOP (primary check is at def time). To lift the rule:
                // delete this block and route these kinds into the walk switch.
                self._diag->report(
                    DiagCode(DiagID::R012E),
                    self._src->top_invoke_loc().start,
                    "macro expansion may not produce 'import' or 'macro' declarations",
                ).first(self._src->top_invoke_loc())->emit()
                return
            }
        }

        if t.kind == TokenKind::TkUnknown && t.imm != u32::MAX {
            t = self._illegal_chars(t)
        }

        t = self._expand_fstring(t, chain)

        if chain != &null && chain->size() > 0 {
            self._wrap_origin(&t, *chain)
        }

        self._sink->append(t)
    }

    /// stamps `t` with a real macro-expansion origin: TkMacroExpand at
    /// the OUTERMOST invocation's position, `imm` pointing at a chain
    /// of MacroExpansionInfo records (one per active frame) that
    /// ASTParse::report_tok/attach_macro_expansion_chain already know
    /// how to walk back to the true definition-site identity.
    ///
    ///        No-op for a token that's already TkMacroExpand (a poison/builtin
    ///        sentinel, or one wrapped by a deeper nested expansion already:
    ///        re-wrapping would shadow the sentinel/chain it already carries).
    ///
    ///        `chain` is OUTERMOST-first (see next_with_origin). The FIRST
    ///        record built here must be the one attach_macro_expansion_chain's
    ///        walk reaches LAST (since it walks from `t.imm` outward), so this
    ///        builds outermost-to-innermost, chaining each new record's
    ///        original_kind/imm at the PREVIOUS one, and keeps the innermost
    ///        (built last) as `t`'s new imm: the walk then reports the
    ///        closest cause first and the true call site last, terminating on
    ///        the real original identity.
    ///
    ///        Applies uniformly to body-literal AND argument-substituted
    ///        tokens alike (both flow through the same splice frame by the
    ///        time _emit sees them): an argument token's reported position
    ///        moves to the invocation site rather than staying at its own
    ///        (usually adjacent) column. Accepted imprecision: distinguishing
    ///        the two would need per-token provenance threaded out of
    ///        _substitute_body, which isn't worth the complexity here.
    priv fn _wrap_origin(self, t: *Token, const chain: [InvokeHop]) {
        // a C macro marker keeps its kind: the parser finds its entry by the
        // kind and imm, and its range is already the site this file wrote
        if t->kind == TokenKind::TkMacroExpand || t->kind == TokenKind::TkForeignMacro {
            return
        }

        var cur_kind  = t->kind
        var cur_imm   = t->imm
        var def_range = t->range

        for var i: usize = 0; i < chain.size(); ++i {
            var hop = (chain)[i]

            var idx = self._imm->create<Immediate::MacroExpansionInfo>()
            var unsafe *info = self._imm->get<Immediate::MacroExpansionInfo>(
                idx,
            )

            info->invoke_range  = hop.loc
            info->def_range     = def_range
            info->original_kind = cur_kind
            info->original_imm  = cur_imm
            info->macro_name    = hop.name
            info->parent_idx    = u32::MAX

            cur_kind = TokenKind::TkMacroExpand
            cur_imm  = idx
        }

        t->kind  = TokenKind::TkMacroExpand
        t->imm   = cur_imm
        t->range = (chain)[0].loc           // outermost invocation: the token's reportable position
    }

    /// consumes the next source token and emits it with its macro
    /// origin, for the walk's own passthroughs (visibility keywords,
    /// scope-tracked braces and `module` paths, the `ffi "lang"` head).
    ///
    /// every token of a macro body reads at the invocation, these
    /// included: a `pub` or a `}` emitted unwrapped keeps its
    /// body-site range, and a `pub fn get() { ... }` from an
    /// imported macro then spans from the invoking file into the
    /// defining one, which the codegen token sink reads past the end
    /// of the invoking file's buffer (I003E).
    /// `t`, a run of characters no token holds (Lexer::lex_illegal_ascii)
    /// on its way to the parser: reported once, as S011E, and handed on as
    /// the name its imm spells, so the parser goes on as after a non-ASCII
    /// run and reports nothing more. Reported here and not by the lexer: a
    /// macro body or argument may hold the run, and only a token that
    /// reaches the parser is code.
    priv fn _illegal_chars(self, t: Token) -> Token {
        if !self._quiet {
            var text = self._ctx->get_spelling(t.range)
            var what = if (text.size() > 0
                           && text.data()[0] >= 0x20
                           && text.data()[0] < 0x7f) => (f"character '{text[0..1].copy()}'")
                       else => "character U+007F"
            var b = self._diag->report(
                DiagCode(DiagID::S011E),
                t.range.start,
                f"{what} cannot appear outside a string, a character literal or a comment",
            )

            b.first(t.range)
            b.emit()
        }

        var out = t
        out.kind = TokenKind::LitIdentifier
        return out
    }

    priv fn _emit_next(self) {
        var chain: [InvokeHop]
        var t                  = self._src->next_with_origin(&chain)
        self._emit(t, unsafe &chain)
    }

    //  Scope tracking
    //  ScopeTracker consumes from a TokenSpan today. On the stream we feed it
    //  one token at a time via a 1-token shim. The tracker only needs the
    //  current token + the ability to look at i+1 for `module Foo {`; we give
    //  it a 2-token window built from peeks. This is the one place the
    //  tracker's API forces a small adapter.

    priv fn _track_scope(self, t: Token, vis: ModuleVisibility) -> bool {
        var k = t.kind
        if k != TokenKind::OpLBrace && k != TokenKind::OpRBrace && k != TokenKind::KwModule {
            return false
        }

        if k == TokenKind::OpLBrace {
            var kind = BRACE_BLOCK
            if self._tracker->brace_depth() + 1 == self._tracker->scope_depth() {
                kind = BRACE_MODULE
            } else if self._group_next {
                kind = BRACE_GROUP
            } else if self._branch_next {
                kind = BRACE_BRANCH
                self._branches.push(self._next_branch | (self._next_chain << 2))
                self._branch_braces.push(t.range)
                self._mbranches.push(
                    self._next_mbranch | (self._next_mchain << 2),
                )

                if self._next_mbranch == BRANCH_DEAD {
                    self._mdead_depth += 1
                    if (self._next_mchain & CHAIN_UNCHECKED) != 0 {
                        self._unchecked_depth += 1
                    }
                }

                self._guards.push(self._next_guard.copy())
                self._priors.push(self._next_prior.copy())
                self._conds.push(self._next_cond)
                self._whys.push(self._next_why)

                if self._next_branch == BRANCH_OPEN {
                    self._open_depth += 1
                } else if self._next_branch == BRANCH_SEMA {
                    self._sema_depth += 1
                }

                // A collecting read drops it too: a dead branch defines no
                // macro, so collect must not register what the walk skips.
                self._skip_dead = self._next_branch == BRANCH_DEAD
            }

            self._branch_next  = false
            self._group_next   = false
            self._next_branch  = BRANCH_LIVE
            self._next_chain   = 0
            self._next_mbranch = BRANCH_LIVE
            self._next_mchain  = 0
            self._next_guard   = "1"
            self._next_prior   = "0"
            self._next_cond    = SourceRange::invalid()
            self._next_why     = 0
            self._braces.push(kind)
        }

        self._tracker->feed_stream(self._src, vis, fn() { self._emit_next() })
        if k == TokenKind::OpRBrace {
            var was = BRACE_BLOCK
            if !self._braces.is_empty() {
                was = self._braces[self._braces.size() - 1]
                self._braces.pop()
            }

            // `} else {` and `} else if c {`, the `else` on this line or
            // a later one: the next `{` is a branch too.
            if was == BRACE_BRANCH {
                var info: u8 = 0
                if !self._branches.is_empty() {
                    info = self._branches[self._branches.size() - 1]
                    self._branches.pop()
                    self._branch_braces.pop()
                }

                var minfo: u8 = 0
                if !self._mbranches.is_empty() {
                    minfo = self._mbranches[self._mbranches.size() - 1]
                    self._mbranches.pop()
                }

                if (minfo & 3) == BRANCH_DEAD {
                    self._mdead_depth -= 1
                    if ((minfo >> 2) & CHAIN_UNCHECKED) != 0 {
                        self._unchecked_depth -= 1
                    }
                }

                var prior: string = "0"
                if !self._priors.is_empty() {
                    prior = self._priors[self._priors.size() - 1].copy()
                    self._priors.pop()
                    self._guards.pop()
                }

                var cond    = SourceRange::invalid()
                var why: u8 = 0
                if !self._conds.is_empty() {
                    cond = self._conds[self._conds.size() - 1]
                    why  = self._whys[self._whys.size() - 1]
                    self._conds.pop()
                    self._whys.pop()
                }

                if (info & 3) == BRANCH_OPEN {
                    self._open_depth -= 1
                } else if (info & 3) == BRANCH_SEMA {
                    self._sema_depth -= 1
                }

                var at: usize = 0
                while self._src->peek(at).kind == TokenKind::TkNewLine {
                    at += 1
                }

                if self._src->peek(at).kind == TokenKind::KwElse {
                    self._else_branch(
                        at,
                        info >> 2,
                        minfo >> 2,
                        prior,
                        cond,
                        why,
                    )
                }
            }

            while !self._block_macros.is_empty()
                && (self._block_macros[self._block_macros.size() - 1].depth as usize) > self._braces.size() {
                self._block_macros.pop()
            }

            while !self._block_imports.is_empty()
                && (self._block_imports[self._block_imports.size() - 1].depth as usize) > self._braces.size() {
                var *bi = &self._block_imports[self._block_imports.size() - 1]
                bi->decl->block_end = t.range
                self._imports->rewind(bi->mark)
                self._block_imports.pop()
            }
        }

        return true
    }

    /// The `else` at peek(`at`), after a branch whose chain is `chain`.
    /// Once a condition of the chain is known true for its text the rest of
    /// it is dead text, conditions included, and is dropped here; Sema then
    /// sees the chain end at the branch before. `mchain` is the chain as its
    /// macros see it. `prior` is the chain's guard for the branch after the
    /// one that closed, `cond` and `why` the condition that left the chain
    /// undecided so far (invalid when none did).
    priv fn _else_branch(self,
                         at:          usize,
                         chain:       u8,
                         mchain:      u8,
                         const prior: string,
                         cond:        SourceRange,
                         why:         u8) {
        if (chain & CHAIN_TAKEN) != 0 {
            self._drop_else_chain()
            return
        }

        self._branch_next = true
        if self._src->peek(at + 1).kind == TokenKind::KwIf {
            self._note_cond(at + 2, chain, mchain, prior, cond, why)
            return
        }

        // a plain `else` holds when no earlier condition did: true
        self._next_branch = branch_of_cond(COND_TRUE, chain, &self._next_chain)
        self._next_mbranch = branch_of_cond(
            COND_TRUE,
            mchain,
            &self._next_mchain,
        )

        self._next_guard = prior.copy()
        self._next_prior = "0"
        self._next_cond  = cond
        self._next_why   = why
    }

    /// The condition at peek(`at`) of a chain that is `chain` so far for
    /// its text and `mchain` for its macros, and whose guard is `prior`
    /// there: what its branch is, into _next_branch and _next_chain and
    /// _next_mbranch and _next_mchain, and its guards into _next_guard and
    /// _next_prior. `cond` and `why` are the chain's undecided condition so
    /// far (invalid when none), which names the branch's into _next_cond and
    /// _next_why before this condition's own does.
    priv fn _note_cond(self,
                       at:          usize,
                       chain:       u8,
                       mchain:      u8,
                       const prior: string,
                       cond:        SourceRange,
                       why:         u8) {
        // text first: the macros' read leaves _cu_at and _cu_why for S109E.
        // The guards are the text's, so an ffi import is included under the
        // same `#if` whether or not a literal decides its branch.
        var text: string = ""
        var tv           = self._cond_value(at, &text, false)
        var full: string = ""
        var v            = self._cond_value(at, &full, true)
        self._next_guard = guard_and(prior, text)
        self._next_prior = guard_and(prior, guard_not(text))
        self._next_cond  = cond
        self._next_why   = why
        if !cond.is_valid() && (v == COND_OPEN || v == COND_SEMA) {
            self._next_cond = self._cu_at
            self._next_why  = self._cu_why
        }

        self._next_branch  = branch_of_cond(tv, chain, &self._next_chain)
        self._next_mbranch = branch_of_cond(v, mchain, &self._next_mchain)
    }

    /// COND_* of the condition whose first token is peek(`at`): the
    /// tokens up to the `{` that opens its branch, read where they stand
    /// and not consumed. They are expanded and emitted as any other text
    /// afterwards, so Sema folds the same condition to the same value.
    /// `text` gets the condition's `#if` form (guard_and says what that
    /// is), "" when it has none. An undecided condition leaves _cu_at and
    /// _cu_why saying why. With `full` false only a condition that asks
    /// `defined!` of Kairo macros and -D names is decided: the branch's
    /// text (see BRANCH_LIVE).
    priv fn _cond_value(self, at: usize, @inout text: string, full: bool) -> u8 {
        text          = ""
        self._cu_at   = SourceRange::invalid()
        self._cu_why  = 0
        self._cu_full = full
        var toks: [Token]
        var paren         = 0
        var n             = at
        var asks          = false
        while true {
            if self._src->peek_leaves_frame(n) || toks.size() > 256 {
                return self._cond_unread(&toks, at, asks)
            }

            var t = self._src->peek(n)
            if t.kind == TokenKind::TkEof {
                return self._cond_unread(&toks, at, asks)
            }

            if t.kind == TokenKind::LitIdentifier
                && self._src->peek(n + 1).kind == TokenKind::OpExclaim
                && TokenText::spelling(t, self._tcm) == LangIntrinsics::defined() {
                asks = true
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

        // Without `defined!` only literals and `!`, `&&`, `||` decide
        // here, and only for macros; whatever else is read leaves the
        // condition to Sema.
        if !asks && !full {
            return self._cond_unread(&toks, at, asks)
        }

        var pos: usize = 0
        var v = fold_cond_or(
            &toks,
            &pos,
            &text,
            self._tcm,
            fn(name: Token, whole: SourceRange) -> u8 {
                return self._defined_of(name, whole)
            },
        )

        if pos != toks.size() {
            text = ""
            return self._cond_unread(&toks, at, asks)
        }

        return v
    }

    /// A condition the preprocessor does not fold (`toks`, starting at
    /// peek(`at`)): COND_OPEN when it asks `defined!`, else COND_SEMA,
    /// with the whole condition as the reason.
    priv fn _cond_unread(self, toks: *[Token], at: usize, asks: bool) -> u8 {
        self._cu_why = WHY_SEMA
        self._cu_at  = self._src->peek(at).range
        if !toks->is_empty() {
            self._cu_at = (*toks)[0].range | (*toks)[toks->size() - 1].range
        }

        return if (asks) => (COND_OPEN) else => COND_SEMA
    }

    /// `defined!(name)` (`whole` the call) as this walk answers it: true for
    /// a Kairo macro or a -D name in reach, else, reading with every rule,
    /// the target's answer (_target_macro). An undecided one is the
    /// condition's reason for S109N when it has none yet.
    priv fn _defined_of(self, name: Token, whole: SourceRange) -> u8 {
        var probe = Self::InvocationInfo()
        probe.name     = name
        probe.name_sym = self._sym->intern(TokenText::spelling(name, self._tcm))

        probe.range = name.range
        probe.found = true
        if self._names_macro(probe) {
            return COND_TRUE
        }

        var why: u8 = WHY_TARGET
        var v:   u8 = COND_OPEN
        if self._cu_full {
            v = self._target_macro(TokenText::spelling(name, self._tcm), &why)
        }

        if v == COND_OPEN && !self._cu_at.is_valid() {
            self._cu_at  = whole
            self._cu_why = why
        }

        return v
    }

    /// `defined!(name)` for a name that is no Kairo macro: clang's answer,
    /// read before the walk goes on. In a file with no ffi import Sema asks
    /// only the target's predefined macros (EvalIfFolding::_macro), so the
    /// same set decides it here. Otherwise COND_OPEN, with `why`: a header
    /// may define the name, or no clang is there to ask. A collecting read
    /// never answers false: a cycle-mate collected later may define the
    /// name, and the walk would then keep a branch collect dropped.
    priv fn _target_macro(self, const name: string, @inout why: u8) -> u8 {
        if self._file_imports_ffi() {
            why = WHY_FFI
            return COND_OPEN
        }

        why = WHY_TARGET
        var v = target_defines(self._backend, name)
        if v == COND_FALSE && self._phase != WalkPhase::Walking {
            why = WHY_CYCLE
            return COND_OPEN
        }

        return v
    }

    /// Whether this file writes an ffi import anywhere: a header below the
    /// condition still answers its `defined!`. Read once, on first use.
    priv fn _file_imports_ffi(self) -> bool {
        if self._ffi_scan == FFI_UNREAD {
            self._ffi_scan = FFI_NONE
            if DepScanner::has_ffi_import(self._tcm, self._fid) {
                self._ffi_scan = FFI_SOME
            }
        }

        return self._ffi_scan == FFI_SOME
    }

    /// The text of a dead branch, from after its `{` to before its `}`:
    /// consumed and not emitted, so nothing in it is expanded, imported or
    /// defined. A branch dead for its macros only is walked instead, and
    /// _handle_macro_def drops its `macro`s. Its imports are kept on the
    /// TU for --print-unsafe: no later stage sees the text
    priv fn _skip_branch_body(self) {
        var depth  = 0
        var is_ffi = false
        while !self._src->at_eof() {
            var t = self._src->peek(0)
            var k = t.kind
            if k == TokenKind::TkEof {
                return
            }

            if k == TokenKind::KwFfi && self._src->peek(2).kind == TokenKind::KwImport {
                self._tu->dropped_ffi.push(t.range)
                is_ffi = true
            } else if k == TokenKind::KwImport {
                if !is_ffi {
                    self._tu->dropped_imports.push(t.range)
                }

                is_ffi = false
            } else if k == TokenKind::OpLBrace {
                depth += 1
            } else if k == TokenKind::OpRBrace {
                if depth == 0 {
                    return
                }

                depth -= 1
            }

            self._src->next()
        }
    }

    /// Every `else` branch from peek(0) on, with its condition: consumed
    /// and not emitted.
    priv fn _drop_else_chain(self) {
        while true {
            var at: usize = 0
            while self._src->peek(at).kind == TokenKind::TkNewLine {
                at += 1
            }

            if self._src->peek(at).kind != TokenKind::KwElse {
                return
            }

            for var i: usize = 0; i <= at; ++i {
                self._src->next()
            }

            // The condition, if any, up to the branch's `{`.
            var paren = 0
            while !self._src->at_eof() {
                var k = self._src->peek(0).kind
                if k == TokenKind::TkEof || (k == TokenKind::OpLBrace && paren == 0) {
                    break
                }

                if k == TokenKind::OpLParen {
                    paren += 1
                } else if k == TokenKind::OpRParen {
                    paren -= 1
                }

                self._src->next()
            }

            if self._src->peek(0).kind != TokenKind::OpLBrace {
                return
            }

            self._src->next()
            self._skip_branch_body()
            if self._src->peek(0).kind == TokenKind::OpRBrace {
                self._src->next()
            }
        }
    }

    /// The place in _braces, from 1, of the innermost open `{` that scopes a
    /// macro, or 0 at module level: an `eval if` branch, an `ffi` block and
    /// an `eval` block are looked through.
    priv fn _block_depth(self) -> i32 {
        var i = self._braces.size()
        while i > 0 {
            if self._braces[i - 1] == BRACE_BRANCH || self._braces[i - 1] == BRACE_GROUP {
                i -= 1
                continue
            }

            return if (self._braces[i - 1] == BRACE_BLOCK) => (i as i32) else => 0
        }

        return 0
    }

    priv fn _in_block(self) -> bool {
        return self._block_depth() > 0
    }

    /// `eval if` at `k`: its branches' braces are no scope of their own.
    /// Nor are an `ffi "lang" { }` block's and an `eval { }` block's: their
    /// declarations belong to the enclosing scope (macros.mdx, Scoping).
    priv fn _note_eval_if(self, k: TokenKind) {
        if k == TokenKind::OpAt && unchecked_eval_if_ahead(self._src, self._tcm) {
            self._unchecked_next = true
            return
        }

        if k == TokenKind::KwEval && self._src->peek(1).kind == TokenKind::KwIf {
            var mchain: u8 = if (self._unchecked_next) => (CHAIN_UNCHECKED) else => 0
            self._unchecked_next = false
            self._branch_next    = true
            self._note_cond(2, 0, mchain, "1", SourceRange::invalid(), 0)
            return
        }

        if k == TokenKind::KwEval
            && self._src->peek(self._src->past_breaks(1)).kind == TokenKind::OpLBrace {
            self._group_next = true
            return
        }

        if k == TokenKind::KwFfi && self._src->peek(1).kind == TokenKind::LitString {
            var at: usize = 2
            while self._src->peek(at).kind == TokenKind::TkNewLine {
                at += 1
            }

            if self._src->peek(at).kind == TokenKind::OpLBrace {
                self._group_next = true
            }
        }
    }

    //  FFI

    /// The `#if` expression an ffi import at this point is included under,
    /// "" for always: the guards of the `eval if` branches around it. A
    /// branch whose condition has no `#if` form leaves the import
    /// unconditional, as Sema has not decided that branch when the set is
    /// parsed.
    priv fn _import_guard(self) -> string {
        var g: string = "1"
        for *b in self._guards {
            g = guard_and(g, *b)
            if g.is_empty() {
                return ""
            }
        }

        return if (g == "1") => ("") else => g
    }

    /// line breaks between an `ffi "lang"` at peek(at) and what it applies to
    priv fn _ffi_breaks(self, at: usize) -> usize {
        var nl: usize = 0
        while self._src->peek(at + 2 + nl).kind == TokenKind::TkNewLine {
            nl += 1
        }

        return nl
    }

    /// peek(at) starts `ffi "lang" import`, line breaks before `import`
    /// included (_handle_ffi reports and joins them)
    priv fn _ffi_import_at(self, at: usize) -> bool {
        return self._src->peek(at).kind == TokenKind::KwFfi
            && self._src->peek(at + 1).kind == TokenKind::LitString
            && self._src->peek(at + 2 + self._ffi_breaks(at)).kind == TokenKind::KwImport
    }

    /// `vis` / `vis_range`: a `pub`, `prot` or `priv` written before the
    /// `ffi`, already consumed; None for none. Only an import takes one here.
    priv fn _handle_ffi(self, vis: VisibilityKind, vis_range: SourceRange) {
        // Decide form by lookahead BEFORE emitting anything.
        //   peek0 = ffi, peek1 = "lang", peek2 = import | { | decl-lead
        var p2 = self._src->peek(2).kind

        // The language string belongs on the `ffi` line. A lone `ffi` would
        // otherwise take the NEWLINE as its language and the next line's `import
        // "h"` as its own, silently. Copied through instead, so the
        // parser reports it (S064E, "expected a language string") and the
        // next line is a statement of its own.
        if self._src->peek(1).kind != TokenKind::LitString {
            self._emit_next() // ffi
            return
        }

        // `ffi "c++"` NEWLINE `import "h"` (or a declaration): the language
        // string would stamp C++ linkage on whatever came next, so `fn main`
        // would lose its C entry, and the `import` line would get S046E.
        // Every documented form (imports.mdx, c-cpp-calling.mdx) keeps
        // `ffi "lang"` and what it applies to on one line. Reported once,
        // then read as the joined line, so nothing cascades. A `{` can only
        // open the block, so it stands on any later line.
        var nl   = self._ffi_breaks(0)
        var what = self._src->peek(2 + nl)
        if nl > 0 && what.kind != TokenKind::OpLBrace {
            var lang = self._src->peek(1)
            if !self._quiet {
                var b = self._diag->report(
                    DiagCode(DiagID::S064E),
                    lang.range.start,
                    "the declaration or import an ffi language string applies to must follow it on the same line",
                )

                b.first(lang.range)
                if what.range.is_valid() {
                    b.fix(
                        SourceRange::from_bounds(
                            lang.range.end,
                            what.range.start,
                        ),
                        " ",
                        "join the lines",
                    )
                }

                b.emit()
            }

            p2 = what.kind
        }

        if p2 == TokenKind::KwImport {
            // ffi "lang" import "hdr" (as name)? ;  -> consume + drop the tokens
            //
            // The header is clang's to parse (Interop/Clang/HeaderSet). Every
            // ffi header this file imports joins ONE ordered list, requested
            // as a set in _finalize so the parse runs on the pool while this
            // file is still being walked and parsed. Sema/Foreign indexes the
            // set into one Kairo TU per header before sema, and the driver
            // then stamps resolved_fid and the include closure onto the node
            // built here (FrontendAction::_attach_ffi_edges). Nothing about
            // the header resolves HERE: its fids do not exist until the set
            // is indexed.
            var ffi_kw   = self._src->next() // ffi
            var lang_tok = self._src->next() // "lang"
            for var i: usize = 0; i < nl; ++i {
                self._src->next() // the line break reported above
            }

            self._src->next() // import

            var header_tok = Token()
            var alias_tok  = Token()
            var has_alias  = false
            var last       = lang_tok
            var saw_header = false
            var is_angled  = false
            // One header per line, then an optional `as name` (imports.mdx,
            // c-cpp-calling.mdx). Anything else is reported, not skipped:
            // otherwise `import {"a.h", "nope.h"}` would import only "a.h" and
            // never look for the second: the first stray token is S064E and the
            // line imports nothing.
            var bad = false
            while !self._src->at_eof() {
                if self._src->peek(0).kind == TokenKind::OpSemicolon {
                    last = self._src->next()
                    break
                }

                var t = self._src->next()
                if t.kind == TokenKind::TkNewLine {
                    break
                }

                last = t
                if !saw_header && t.kind == TokenKind::LitString {
                    header_tok = t
                    saw_header = true
                    continue
                }

                // `import <sys/time.h>`: the C include spelling, which the
                // import form does not have (the header is a string). It is
                // reported with a fix-it that quotes it and then imported as
                // the quoted form, so the names the header declares do not
                // cascade into R020E.
                if !saw_header && !bad && t.kind == TokenKind::OpLess {
                    var angled = self._angled_header(t)
                    if angled.kind == TokenKind::LitString {
                        header_tok = angled
                        saw_header = true
                        is_angled  = true
                        last       = angled
                        continue
                    }

                    bad = true
                    continue
                }

                if saw_header && t.kind == TokenKind::KwAs && !has_alias {
                    if self._src->peek(0).kind == TokenKind::LitIdentifier {
                        alias_tok = self._src->next()
                        has_alias = true
                        last      = alias_tok
                    } else if !bad {
                        self._err(
                            t.range,
                            "expected a name after 'as' in ffi import",
                            DiagID::S064E,
                        )

                        bad = true
                    }

                    continue
                }

                if !bad {
                    var msg = "unexpected token in an ffi import; the form is 'ffi \"c++\" import \"header\"', optionally followed by 'as name'"
                    if t.kind == TokenKind::OpLBrace && !saw_header {
                        msg = "an ffi import takes one header, not a list; write one 'ffi \"c++\" import \"header\"' line per header"
                    }

                    self._err(t.range, msg, DiagID::S064E)
                    bad = true
                }

                // A brace list may span lines: its `}` must not reach the
                // scope tracker or the parser.
                if t.kind == TokenKind::OpLBrace {
                    var depth: usize = 1
                    while !self._src->at_eof() && depth > 0 {
                        var u = self._src->next()
                        if u.kind == TokenKind::OpLBrace {
                            depth += 1
                        } else if u.kind == TokenKind::OpRBrace {
                            depth -= 1
                        }

                        last = u
                    }
                }
            }

            // `import "a.h" "b.h"`: adjacent literals are ONE token (the
            // lexer chains them), whose spelling is the first segment's, so
            // "b.h" would never be looked for.
            if saw_header && !bad && !is_angled && self._chained_string(header_tok) {
                self._err(
                    header_tok.range,
                    "an ffi import takes one header, not a list; write one 'ffi \"c++\" import \"header\"' line per header",
                    DiagID::S064E,
                )

                bad = true
            }

            if !saw_header && !bad {
                self._err(
                    ffi_kw.range | last.range,
                    "expected a header path string after 'ffi \"...\" import'",
                    DiagID::S064E,
                )

                bad = true
            }

            if bad {
                return
            }

            // The parser never sees an import's tokens, so the language word
            // is checked here, against the parser's table. Reported, then
            // imported as C++ like the prefixes below: the header still
            // resolves, so the names it declares do not cascade.
            var lang_text = self._ffi_lang_text(lang_tok)
            var lang      = ffi_lang_of_literal(lang_text)
            if !self._quiet && lang != FFILang::C && lang != FFILang::Cpp {
                var b = self._diag->report(
                    DiagCode(DiagID::S064E),
                    lang_tok.range.start,
                    unsupported_ffi_lang_message(),
                )

                finish_unsupported_ffi_lang(
                    &b,
                    lang_tok.range,
                    lang_tok.range,
                    lang_text,
                )
            }

            // Reported, then imported as written: the header still resolves,
            // so the names it declares do not cascade.
            self._check_ffi_prefix(lang_tok, StringOperand::Tag)
            if !is_angled {
                self._check_ffi_prefix(header_tok, StringOperand::Path)
            }

            var fr = ffi_kw.range | last.range
            var *fid_node = ImportDecl::create(
                self._ctx,
                fr,
                ImportKind::Native,
            )

            fid_node->header    = header_tok
            fid_node->alias     = alias_tok
            fid_node->has_alias = has_alias
            fid_node->range     = fr
            fid_node->set_ffi_linkage(
                self._ffi_lang_kind(lang_tok),
                lang_tok,
                fr,
            )

            // `pub` / `prot` make it a re-export (Imports.md#re-exports)
            if vis != VisibilityKind::None {
                fid_node->set_visibility(vis, vis_range)
            }

            self._attach_attributes(fid_node)
            self._tu->imports.push(fid_node)

            if saw_header {
                var h = HeaderSet::unquote(self._ctx->get_spelling(header_tok))
                var guard = self._import_guard()
                var dup   = false
                for var i: usize = 0; i < self._ffi_headers.size(); ++i {
                    if self._ffi_headers[i] == h {
                        // Imported where either import's guard holds.
                        if guard.is_empty() || self._ffi_guards[i].is_empty() {
                            self._ffi_guards[i] = ""
                        } else {
                            self._ffi_guards[i] = "(" + self._ffi_guards[i] + ") || (" + guard + ")"
                        }

                        dup = true
                        break
                    }
                }

                if !dup && h.size() > 0 {
                    self._ffi_headers.push(h)
                    self._ffi_c.push(
                        (self._ffi_lang_kind(lang_tok) == LinkageKind::C) as u8,
                    )

                    self._ffi_locs.push(header_tok.range)
                    self._ffi_guards.push(guard)
                }
            }

            return
        }

        // ffi "lang" { ... }  or  ffi "lang" <decl>  -> copy through.
        // Emit ffi + lang, then let the normal walk copy the rest. The block's
        // braces balance via ordinary emission; a single decl ends at its own
        // terminator. Nothing special needed just resume.
        self._emit_next() // ffi
        self._emit_next() // lang
        for var i: usize = 0; i < nl; ++i {
            self._src->next() // reported above, or ahead of a `{`: joined
        }

        // walk resumes; `{`/decl tokens copy normally. Macro invocations INSIDE
        // an ffi block still expand. The walk does not treat the ffi-block
        // interior as special.
    }

    /// Reports `tok`, the language or the header of an `ffi ... import`
    /// line, when it carries a prefix a `what` operand does not take or a
    /// literal suffix.
    /// Reads `<path>` after `ffi "lang" import`, `open` being its `<` (already
    /// consumed), up to the `>` on the same line, and reports it. Returns a
    /// string token spelling `path` over the whole `<path>`, which the import
    /// is built from as if it were quoted; or a non-string token when there
    /// is no `>` on the line or no path, and then the line imports nothing.
    priv fn _angled_header(self, open: Token) -> Token {
        var close  = Token()
        var closed = false
        while !self._src->at_eof() {
            var k = self._src->peek(0).kind
            if k == TokenKind::TkNewLine || k == TokenKind::OpSemicolon {
                break
            }

            var u = self._src->next()
            if u.kind == TokenKind::OpGreater {
                close  = u
                closed = true
                break
            }
        }

        var path = string()
        if closed {
            path = self._sm->get_text(
                SourceRange::from_bounds(open.range.end, close.range.start),
            )
        }

        if !closed {
            self._err(
                open.range,
                "expected '>' to close the header name; an ffi import names its header as a string",
                DiagID::S064E,
            )

            return Token()
        }

        if path.is_empty() {
            self._err(
                open.range | close.range,
                "expected a header path string after 'ffi \"...\" import'",
                DiagID::S064E,
            )

            return Token()
        }

        var whole = open.range | close.range
        if !self._quiet {
            var quoted = "\"" + path + "\""
            var msg    = "an ffi import names its header as a string; write '" + quoted + "'"
            var b = self._diag->report(
                DiagCode(DiagID::S064E),
                whole.start,
                msg,
            )

            b.first(whole)
            b.fix(whole, quoted, "quote the header")
            b.emit()
        }

        if is_null_addr(self._imm) {
            return Token()
        }

        var tok = Token()
        tok.kind  = TokenKind::LitString
        tok.range = whole
        tok.imm   = self._imm->intern_string_copy(path)
        return tok
    }

    priv fn _check_ffi_prefix(self, tok: Token, what: StringOperand) {
        if self._quiet || tok.kind != TokenKind::LitString {
            return
        }

        var *tbl? = self._tcm->get_imm_table_for_token(tok)
        if tbl == &null {
            return
        }

        var unsafe *d = tbl->get<Immediate::StringData>(tok.imm)
        if d != &null && d->suffix.range.is_valid() {
            self._diag->report(
                DiagCode(DiagID::S064E),
                d->suffix.range.start,
                refused_suffix_message(what, "ffi"),
            ).first(d->suffix.range)->remove(
                d->suffix.range,
                "remove the suffix",
            )->emit()
        }

        var refused = refused_prefix(d, what)
        if refused.is_empty() {
            return
        }

        var b = self._diag->report(
            DiagCode(DiagID::S064E),
            prefixed_range(d->prefix.range, tok.range).start,
            refused_prefix_message(what, "ffi", refused),
        )

        b.first(prefixed_range(d->prefix.range, tok.range))
        if refused_prefix_fixable(d->prefix.range, refused) {
            b.remove(d->prefix.range, "remove the prefix")
        }

        b.emit()
    }

    //  Imports

    /// Whether the `@` at the cursor opens attributes that an import
    /// follows. The file-scope lines written the same way are the parser's.
    priv fn _import_after_attributes(self) -> bool {
        var at: usize = 0
        while self._src->peek(at).kind == TokenKind::OpAt {
            if self._src->peek(at + 1).kind != TokenKind::LitIdentifier {
                return false
            }

            var nm = TokenText::spelling(self._src->peek(at + 1), self._tcm)
            if nm == LangAttrs::set_file_target()
                || nm == LangAttrs::global_allocator()
                || nm == LangAttrs::line()
                || nm == LangAttrs::file() {
                return false
            }

            at += 2
            if self._src->peek(at).kind == TokenKind::OpLParen {
                var depth: i32 = 1
                at += 1
                while depth > 0 {
                    var k = self._src->peek(at).kind
                    if k == TokenKind::TkEof {
                        return false
                    }

                    if k == TokenKind::OpLParen {
                        depth += 1
                    } else if k == TokenKind::OpRParen {
                        depth -= 1
                    }

                    at += 1
                }
            }

            while self._src->peek(at).kind == TokenKind::TkNewLine {
                at += 1
            }
        }

        var k = self._src->peek(at).kind
        if k == TokenKind::KwPub || k == TokenKind::KwPriv || k == TokenKind::KwProt {
            at += 1
            k = self._src->peek(at).kind
        }

        return k == TokenKind::KwImport || self._ffi_import_at(at)
    }

    /// Consumes what _import_after_attributes found, up to the visibility
    /// or the import, into _import_attrs. No argument is kept: the attribute
    /// is refused whatever it says.
    priv fn _take_attributes(self) {
        while self._src->peek(0).kind == TokenKind::OpAt {
            var at    = self._src->next()
            var name  = self._src->next()
            var range = at.range | name.range
            if self._src->peek(0).kind == TokenKind::OpLParen {
                var depth: i32 = 0
                while !self._src->at_eof() {
                    var t = self._src->next()
                    range = range | t.range
                    if t.kind == TokenKind::OpLParen {
                        depth += 1
                    } else if t.kind == TokenKind::OpRParen {
                        depth -= 1
                    }

                    if depth == 0 {
                        break
                    }
                }
            }

            self._import_attrs.push(
                AnnotationEntry(
                    AnnotationKind::Attribute,
                    self._ctx->get_ident_imm(name),
                    range,
                ),
            )

            while self._src->peek(0).kind == TokenKind::TkNewLine {
                self._src->next()
            }
        }
    }

    /// Moves the pending attributes onto `id`.
    priv fn _attach_attributes(self, id: *ImportDecl) {
        for var i: usize = 0; i < self._import_attrs.size(); ++i {
            var *e = &self._import_attrs[i]
            id->add_annotation(e->kind, e->name, e->range)
        }

        self._import_attrs.clear()
    }

    priv fn _handle_import(self,
                           default_vis: VisibilityKind,
                           vis_range:   SourceRange = SourceRange::invalid()) {
        var _t = TimeRegion("Import")

        // visibility already consumed by caller when prefixed; default_vis
        // carries Private unless caller saw pub/prot/priv.
        var vis = default_vis

        // A block's import is seen in that block only, so nothing can
        // re-export it: `pub` / `prot` there is an error. The import still
        // resolves as private so one mistake gives one diagnostic.
        var in_block = self._in_block()
        if in_block && vis != VisibilityKind::Private {
            if !self._quiet && vis_range.is_valid() {
                self._diag->report(
                    DiagCode(DiagID::R080E),
                    vis_range.start,
                    "an import inside a block is seen only in that block, so nothing re-exports it; remove the visibility",
                ).first(vis_range)->remove(vis_range, "remove the visibility")->emit()
            }

            vis = VisibilityKind::Private
        }

        var cur  = self._cursor()
        var spec = cur.parse_import_spec() // shared grammar (consumes stmt)
        if !spec.ok {
            self._import_attrs.clear()
            self._recover_to_terminator()
            return
        }

        // A dead branch of an `@unchecked eval if`: no decl, no resolve, no
        // edge, so no name check and no load. A macro import is still read
        // (it is not "untaken" below either). The dependency scan reads the
        // branch the same way (DepScanner::_scan_one_import).
        if self._unchecked_depth > 0 && !spec.last_seg_is_macro {
            self._tu->dropped_imports.push(spec.range)
            self._import_attrs.clear()
            self._skip_semicolon()
            return
        }

        // build the ImportDecl node into the TU (authority for klib)
        var *id = self._build_import_decl(&spec, vis)
        self._attach_attributes(id)
        self._tu->imports.push(id)
        if in_block {
            id->block_scoped = true
            var bi = Self::BlockImport{}
            bi.decl  = id
            bi.depth = self._block_depth()
            bi.mark  = self._imports->mark()
            self._block_imports.push(bi)
        }

        // resolve NOW; errors HERE. record() stamps id->resolved_fid and hands
        // back the source-module fid; a resolved import becomes a TU import
        // edge in declaration order (the one writer of import_edges). ffi
        // imports never reach here, so no edge is ever synthesized for them.
        // Resolved is file_seg_count, not a non-zero fid: fid 0 is the first
        // input, which a module it imports may import back (an import cycle
        // through the entry file), and that edge must not be dropped with the rest.
        //
        // A branch dead for macros is one Sema drops too (the same target
        // decides it): an import there binds nothing (FileImportIndex::
        // record, `dead`). One that lists no names is only resolved and
        // gets no edge; the dependency scan reads the branch the same way
        // (DepScanner::_track_branch), so its module is in the graph only
        // when a live import reaches it. One that lists names keeps its
        // edge: phase I needs the module to check them.
        var target_fid = self._imports->record(
            id,
            *self._tracker->current_scope(),
            self._mdead_depth > 0,
            self._undecided(),
        )

        if id->file_seg_count > 0 && (!id->untaken || id->names_items()) {
            if self._left_out != &null && target_fid in *unwrap!(self._left_out) {
                self._diag->report(
                    DiagCode(DiagID::I003E),
                    id->range.start,
                    "this import is in a branch the dependency scan read as not taken, so its module was never loaded",
                ).first(id->range)->emit()
            }

            self._tu->add_import_edges(
                id,
                target_fid,
                self._imports->extra_fids,
            )
        }

        self._skip_semicolon()

        // NOTHING emitted import is PP-invisible in the output buffer.
    }

    /// the trailing `;` of an import, if present (grammar leaves it)
    priv fn _skip_semicolon(self) {
        if self._src->peek(0).kind == TokenKind::OpSemicolon {
            self._src->next()
        }
    }

    priv fn _build_import_decl(self, spec: *ImportSpec, vis: VisibilityKind) -> *ImportDecl {
        var *id = ImportDecl::create(self._ctx, spec->range, spec->kind)

        var segs: llvm::SmallVector<Token, 8>
        for var i: usize = 0; i < spec->segments.size(); ++i {
            segs.push_back(spec->segments[i])
        }

        id->path_segments.from_buf_pp(segs.data(), (segs.size() as usize), self._ctx)
        id->last_seg_is_macro = spec->last_seg_is_macro
        id->is_wildcard       = spec->is_wildcard

        if spec->has_items {
            var items: llvm::SmallVector<ImportItem, 8>
            for var i: usize = 0; i < spec->items.size(); ++i {
                var *s                               = &spec->items[i]
                var item                             = ImportItem{}
                var sub: llvm::SmallVector<Token, 4>
                for var j: usize = 0; j < s->sub_path.size(); ++j {
                    sub.push_back(s->sub_path[j])
                }

                item.sub_path.from_buf_pp(sub.data(), (sub.size() as usize), self._ctx)
                item.alias       = s->alias
                item.has_alias   = s->has_alias
                item.is_wildcard = s->is_wildcard
                item.is_macro    = s->is_macro
                item.range       = s->range
                items.push_back(item)
            }

            id->items.from_buf_pp(items.data(), (items.size() as usize), self._ctx)
            id->has_items = true
        }

        id->alias     = spec->alias
        id->has_alias = spec->has_alias
        id->set_visibility(vis, spec->range)
        id->range = spec->range
        return id
    }

    /// C when the parser's table (Statements::ffi_lang_of) says C, so
    /// `ffi "C"` is C here too; anything else -> Cpp. The parser owns the
    /// classification's diagnostic; the PP only needs enough to make
    /// has_ffi_linkage() true and to carry the language to codegen.
    priv fn _ffi_lang_kind(self, lang_tok: Token) -> LinkageKind {
        if self._ffi_lang(lang_tok) == FFILang::C {
            return LinkageKind::C
        }

        return LinkageKind::Cpp
    }

    /// the parser's classification (Statements::ffi_lang_of) of an ffi
    /// language string token
    priv fn _ffi_lang(self, lang_tok: Token) -> FFILang {
        return ffi_lang_of_literal(self._ffi_lang_text(lang_tok))
    }

    /// an ffi language string token's spelling, quotes kept
    priv fn _ffi_lang_text(self, lang_tok: Token) -> string {
        var        tt = TokenText::resolve(lang_tok, self._tcm)
        var unsafe *s = tt.get_text()
        return s->copy()
    }

    //  Macro definitions

    /// `vis` is the keyword written before `macro` (None when there is
    /// none), `vis_kw` its range: R047E's fix-it replaces it.
    priv fn _handle_macro_def(self, vis: VisibilityKind, vis_kw: SourceRange) {
        var _t = TimeRegion("MacroDef")

        // a branch decided false defines nothing; its other text is still
        // walked when only a literal or the target decided it
        if self._mdead_depth > 0 {
            self._skip_macro_def()
            return
        }

        var kw = self._src->next() // `macro`

        // proc macro `macro @name` copy through, not ours
        if self._src->peek(0).kind == TokenKind::OpAt {
            self._emit(kw)
            return // remaining @-macro tokens flow to output via the walk
        }

        var cur = self._cursor()
        var hdr = cur.macro_header() // shared grammar
        if !hdr.ok {
            self._recover_to_terminator()
            return
        }

        // builtin names are reserved: dispatch checks builtins before user
        // macros, so this definition could never fire. Reject loudly instead
        // of letting the builtin silently hijack every call site.
        var def_name = TokenText::spelling(hdr.name, self._tcm)
        if self._is_builtin_name(def_name) {
            self._diag->report(
                DiagCode(DiagID::R014E),
                hdr.name.range.start,
                f"macro '{def_name}!' redefines a compiler builtin; builtin names are reserved",
            ).first(hdr.name.range)->emit()

            // discard the balanced body so it doesn't leak into the output
            // stream; _recover_to_terminator stops at newlines and would
            // spill multi-line bodies.
            if self._src->skip_to_brace() {
                self._src->next() // `{`
                var d: i32 = 1
                while !self._src->at_eof() && d > 0 {
                    var t = self._src->next()
                    if t.kind == TokenKind::OpLBrace {
                        d += 1
                    }

                    if t.kind == TokenKind::OpRBrace {
                        d -= 1
                    }
                }
            } else {
                self._recover_to_terminator()
            }

            return
        }

        self._check_undecided_def(hdr.name)
        if !self._src->skip_to_brace() {
            self._diag->report(
                DiagCode(DiagID::S038E),
                hdr.name.range.start,
                "expected '{' for macro body",
            ).first(hdr.name.range)->emit()
            return
        }

        var lbrace = self._src->next().range // `{`

        var *storage         = @create TokenBuffer<512>()
        var depth:       i32 = 1
        var seen_content     = false

        while !self._src->at_eof() {
            var t = self._src->next()
            if t.kind == TokenKind::OpLBrace {
                depth += 1
            }

            if t.kind == TokenKind::OpRBrace {
                depth -= 1
                if depth == 0 {
                    break
                }
            }

            if t.kind == TokenKind::KwImport || t.kind == TokenKind::KwMacro {
                self._diag->report(
                    DiagCode(DiagID::R012E),
                    t.range.start,
                    "'import' and 'macro' are not allowed inside a token macro body",
                ).first(t.range)->emit()
            }

            if !seen_content && t.kind == TokenKind::TkNewLine { // leading trim
                continue
            }

            seen_content = true
            storage->append(t)
        }

        if depth != 0 {
            self._diag->report(
                DiagCode(DiagID::S039E),
                lbrace.start,
                "unmatched '{' in macro body",
            ).first(lbrace)->emit()
            @destroy storage
            return
        }

        // trim edge newlines
        while storage->size() > 0
            && storage->get(storage->size() - 1)->kind == TokenKind::TkNewLine {
            storage->pop_back()
        }

        var lead: usize = 0
        while lead < storage->size() && storage->get(lead)->kind == TokenKind::TkNewLine {
            lead += 1
        }

        if lead > 0 {
            var *trimmed = @create TokenBuffer<512>()
            for var i: usize = lead; i < storage->size(); ++i {
                trimmed->append(*storage->get(i))
            }

            @destroy storage
            storage = trimmed
        }

        var body_len = (storage->size() as u32)

        // params + defaults appended after body
        var specs:      llvm::SmallVector<MacroParamSpec, 4>
        var is_variadic                                      = false
        for var i: usize = 0; i < hdr.params.size(); ++i {
            var *hp = &hdr.params[i]
            var sp  = MacroParamSpec{}
            sp.name     = hp->name
            sp.variadic = hp->variadic
            if hp->variadic != 0 {
                is_variadic = true
            }

            if hp->has_default {
                sp.has_default = true
                sp.default_off = (storage->size() as u32)
                for var j: usize = 0; j < hp->default_toks.size(); ++j {
                    storage->append(hp->default_toks[j])
                }

                sp.default_len = (storage->size() as u32) - sp.default_off
            }

            specs.push_back(sp)
        }

        if self._src->peek(0).kind == TokenKind::OpSemicolon {
            self._src->next()
        }

        // node into TU
        var *decl = MacroDecl::create(self._ctx, kw.range | lbrace, hdr.name)

        decl->params_spec.from_buf_pp(specs.data(), (specs.size() as usize), self._ctx)
        decl->accepts_params = hdr.accepts_params
        decl->is_variadic    = is_variadic

        if body_len > 0 {
            decl->body_span = storage->get(0)->range | storage->get(
                (body_len as usize) - 1,
            )->range
        }

        if vis != VisibilityKind::None {
            decl->set_visibility(vis, vis_kw)
        }

        self._tu->macros.push(decl)

        var *entry = @create MacroEntry()
        entry->decl     = decl
        entry->storage  = storage
        entry->body_len = body_len
        entry->name_sym = self._sym->intern(
            TokenText::spelling(hdr.name, self._tcm),
        )

        entry->scope      = self._tracker->current_scope()->copy() // the entry keeps its own copy
        entry->source_fid = self._fid
        // unmarked: the file's default, as for any top-level declaration
        // (priv, prot under a module.k); find() reads only this field
        entry->visibility = if (vis == VisibilityKind::None) => (default_visibility_of(
                                decl,
                                self._tu,
                            ))
                            else => vis

        var fresh = true
        if self._in_block() {
            // One name, one macro, from the file's scope inward: a block's
            // macro may not take the name of one an enclosing block or the
            // enclosing module of this file defines.
            fresh = self._block_macro(entry->name_sym) == &null
                && self._macros->find_same_fid(
                    entry->scope,
                    entry->name_sym,
                    self._fid,
                ) == &null

            self._block_owned.push(entry)
            if fresh {
                var bm = Self::BlockMacro{}
                bm.entry = entry
                bm.depth = self._block_depth()
                self._block_macros.push(bm)
            }
        } else {
            fresh = self._macros->register_macro(entry)
        }

        if !fresh {
            self._diag->report(
                DiagCode(DiagID::S040E),
                hdr.name.range.start,
                f"duplicate macro '{TokenText::spelling(hdr.name, self._tcm)}!' in this scope",
            ).first(hdr.name.range)->emit()
        }

        // NOTHING emitted.
    }

    /// S109E for a `macro` named `name` when an `eval if` branch that its
    /// scope outlives is undecided here: macros expand before Sema folds that
    /// condition, so the macro would exist whether or not the branch is
    /// kept. A branch inside the block that owns the macro takes it along
    /// when dropped, so only the branches from that block outward count.
    /// The walk's verdict alone: a cycle's collecting read may see a branch
    /// undecided that its walk decides.
    priv fn _check_undecided_def(self, name: Token) {
        // under a branch dead for macros it defines nothing either way
        if self._phase != WalkPhase::Walking || self._quiet || self._mdead_depth > 0 {
            return
        }

        // _mbranches has one entry per BRACE_BRANCH of _braces, in order;
        // those below the owning block enclose the block, not the macro.
        var owner        = self._block_depth() as usize
        var first: usize = 0
        for var i: usize = 0; i < owner && i < self._braces.size(); ++i {
            if self._braces[i] == BRACE_BRANCH {
                first += 1
            }
        }

        for var i: usize = first; i < self._mbranches.size(); ++i {
            var b = self._mbranches[i] & 3
            if b != BRANCH_OPEN && b != BRANCH_SEMA {
                continue
            }

            var nm = TokenText::spelling(name, self._tcm)
            var d = self._diag->report(
                DiagCode(DiagID::S109E),
                name.range.start,
                f"macro '{nm}!' is defined in an 'eval if' branch that is decided only after macros are expanded",
            )

            d.first(name.range, "defined whether or not the branch is kept")
            if i < self._conds.size() && self._conds[i].is_valid() {
                var why = self._whys[i]
                var msg = "the preprocessor decides only `true`, `false`, `!`, `&&`, `||` and `defined!`: the rest of this condition is folded after macros are expanded"
                if why == WHY_FFI {
                    msg = "no Kairo macro has this name, and a header this file imports with ffi may define it: the condition is decided after macros are expanded"
                } else if why == WHY_TARGET || why == WHY_CYCLE {
                    msg = "no Kairo macro has this name, and the target's predefined macros are not known here: the condition is decided after macros are expanded"
                }

                d.note(DiagCode(DiagID::S109N), self._conds[i].start, msg)->child_first(
                    self._conds[i],
                )
            }

            d.emit()
            return
        }
    }

    //  Invocation detection + expansion
    //  _detect_invocation: PORT of MacroExpander::detect_invocation, retargeted
    //  to peeks on _src. Pattern unchanged: ident (:: ident)* ! ( ... )?.
    //  Critical difference: it must NOT consume until `found` is certain, then
    //  consume exactly the invocation. Because args need to be captured into a
    //  scratch buffer for pre-expansion, detection also copies the raw arg
    //  tokens (between balanced parens) into inv.arg_toks.

    struct InvocationInfo {
        var qualified:    ModulePath
        var chain:        [SymbolID]  ///< frame names live at detection
        var parent_chain: [InvokeHop] ///< full origin chain live at detection;
        ///  threaded into push_splice for
        ///  THIS invocation's own result
        ///  (see TokenSource::current_chain)
        var arg_toks:     [Token] ///< raw tokens between ( ), balanced
        var name:         Token
        var name_sym:     SymbolID    = 0
        var range:        SourceRange = SourceRange::invalid()
        var origin_site:  SourceRange = SourceRange::invalid() ///< outermost invoke loc at detection
        var is_qualified: bool        = false
        var found:        bool        = false
        var has_args:     bool        = false
    }

    /// true when the token at `n` can be a segment of a macro call's
    /// path: a name, or a path keyword the parser reads as a name
    /// (names_path_keyword), so `thread::m!()` is the macro in thread.k
    /// and not `thread ::` before a local `m!()`. The macro's own name,
    /// with `!` next, is only ever a name.
    priv inline fn _is_path_segment(self, n: usize) -> bool {
        var tok = self._src->peek(n)
        if tok.kind == TokenKind::LitIdentifier {
            return true
        }

        // hot: runs on every token, so most tokens leave before the peek
        if !is_path_keyword(tok.kind) {
            return false
        }

        var next = self._src->peek(n + 1)
        return names_path_keyword(tok.kind, tok.range, next.kind, next.range)
    }

    priv fn _detect_invocation(self) -> Self::InvocationInfo {
        // Sampled: runs on EVERY token and almost always answers no, so it is
        // both hot and a plausible bottleneck: exactly the case an unsampled
        // scope cannot measure without becoming the cost it is measuring.
        var _t = TimeSampled(self._t_detect, 64, &self._c_detect)

        var result = Self::InvocationInfo()

        result.origin_site = self._src->bottom_invoke_loc()
        self._src->snapshot_chain(&result.chain)
        self._src->current_chain(&result.parent_chain)

        if !self._is_path_segment(0) {
            return result
        }

        /// ## try to parse a path: ident (:: ident)*
        var path_toks: [Token]
        path_toks.push(self._src->peek(0))

        var n: usize = 1
        while true {
            if self._src->peek(n).kind != TokenKind::OpColonColon {
                break
            }

            if !self._is_path_segment(n + 1) {
                break
            }

            path_toks.push(self._src->peek(n + 1))
            n += 2
        }

        /// ## expect `!` after the last identifier
        if self._src->peek(n).kind != TokenKind::OpExclaim {
            return result
        }

        var bang_offset = n

        var name_tok = path_toks[path_toks.size() - 1]

        // label!/jump!/unwrap! are PARSER intrinsics, not macros: leave the
        // raw tokens in the stream untouched; the parser owns the grammar
        // (`label` `!` `(` ident `)` in StmtParse, `unwrap` `!` `(` expr `)`
        // in ExprParse, whose operand must stay an ordinary expression).
        // So are the type facts (Compiler/Spec/Eval.md#deferred-conditions): their operand is a TYPE,
        // which only the parser can tell from a value.
        // Qualified forms (`a::label!`) are NOT intrinsics and still resolve
        // as ordinary macros.
        if path_toks.size() == 1 {
            var sp = TokenText::spelling(name_tok, self._tcm)
            if sp == LangIntrinsics::label()
                || sp == LangIntrinsics::jump()
                || sp == LangIntrinsics::unwrap() {
                return result
            }

            if sp == LangIntrinsics::is_trivially_copyable()
                || sp == LangIntrinsics::is_trivially_destructible() {
                return result
            }

            // A `defined!` _builtin_defined already passed through raw.
            if sp == LangIntrinsics::defined()
                && self._defined_raw.contains(name_tok.range.start.raw() as u64) {
                return result
            }
        }

        result.found = true
        result.name  = name_tok
        result.name_sym = self._sym->intern(
            TokenText::spelling(name_tok, self._tcm),
        )

        if path_toks.size() > 1 {
            result.is_qualified = true
            result.qualified    = ModulePath()
            for var k: usize = 0; k + 1 < path_toks.size(); ++k {
                var seg = IdentifierToken()
                seg.token = &null // peeked copy, not a source-owned pointer
                seg.name = self._sym->intern(
                    TokenText::spelling(path_toks[k], self._tcm),
                )

                result.qualified.segments.push(seg)
            }
        }

        n = bang_offset + 1 // past `!`

        /// ## check for argument list `(` ... `)`
        var has_paren = self._src->peek(n).kind == TokenKind::OpLParen
        var total_consumed: usize

        if has_paren {
            result.has_args = true
            var depth:    i32 = 1
            var arg_start     = n + 1     // first token inside `(`
            var m             = arg_start
            while true {
                // Out of tokens: no invocation. Inside a splice the frame's end
                // is the end (cross-frame lookahead is refused), not TkEof.
                if self._src->peek_leaves_frame(m) {
                    result.found = false
                    return result
                }

                var t = self._src->peek(m)
                if t.kind == TokenKind::TkEof {
                    result.found = false
                    return result
                }

                if t.kind == TokenKind::OpLParen {
                    depth += 1
                }

                if t.kind == TokenKind::OpRParen {
                    depth -= 1
                    if depth == 0 {
                        break
                    }
                }

                m += 1
            }

            // m is the index of the matching `)`
            // The invocation's `( ... )` is a bracket like any other: a
            // newline in it terminates nothing, so it is not part of an
            // argument. Kept, it would reach the expansion as a statement end
            // (`check!(x` newline `> 3, ...)` would become `if (x` / `> 3)`), so a
            // call spelled over lines would parse unlike the same call on one line.
            // Inside a `{ }` of an argument (a block or
            // closure body) the newlines still separate statements.
            var braces: i32 = 0
            for var k: usize = arg_start; k < m; ++k {
                var at = self._src->peek(k)
                if at.kind == TokenKind::OpLBrace {
                    braces += 1
                }

                if at.kind == TokenKind::OpRBrace && braces > 0 {
                    braces -= 1
                }

                if at.kind == TokenKind::TkNewLine && braces == 0 {
                    continue
                }

                result.arg_toks.push(at)
            }

            total_consumed = m + 1 // past `)`
        } else {
            total_consumed = bang_offset + 1 // just past `!`
        }

        result.range = self._src->peek(0).range | self._src->peek(
            total_consumed - 1,
        ).range

        /// ## commit: consume exactly what we detected
        for var k: usize = 0; k < total_consumed; ++k {
            self._src->next()
        }

        return result
    }

    priv fn _report_expand_err(self,
                               code:         DiagID,
                               inv:          *Self::InvocationInfo,
                               const msg:    string,
                               const note:   string = "expanded from here",
                               const remark: string = "") {
        var site = self._inv_site(inv)
        if !remark.is_empty() {
            if site.start.id != inv->range.start.id {
                self._diag->report(DiagCode(code), site.start, msg.copy()).first(
                    site,
                )->note(inv->range.start, note)->child_first(inv->range)->remark(
                    remark,
                )->emit()
                return
            }

            self._diag->report(DiagCode(code), site.start, msg.copy()).first(
                site,
            )->remark(remark)->emit()

            return
        }

        if site.start.id != inv->range.start.id {
            self._diag->report(DiagCode(code), site.start, msg.copy()).first(
                site,
            )->note(inv->range.start, note)->child_first(inv->range)->emit()
            return
        }

        self._diag->report(DiagCode(code), site.start, msg.copy()).first(site)->emit()

        return
    }

    priv fn _expand(self, inv: *Self::InvocationInfo) {
        if self._opts.macro_debug {
            // --cmacro-trace-depth caps how deep the log follows nested expansion;
            // 0 (default) is unlimited, matching every other --cmax-* knob's convention.
            var depth = self._src->depth()
            var within_trace_depth = self._opts.trace_depth <= 0
                || (depth as i32) <= self._opts.trace_depth

            var nm = self._sym_name(inv->name_sym)
            if within_trace_depth
                && (self._opts.macro_debug_filter.is_empty()
                    || nm == self._opts.macro_debug_filter) {
                // Straight to stderr, not the Logger: Logger::info is gated on -v,
                // so --macro-debug would print nothing on its own. Asking for the trace by
                // name must not need a second flag.
                io::eprintln(
                    f"[macro-debug] expand '{nm}!' depth={depth} count={self._expansion_count}",
                )
            }
        }

        var *b? = self._try_builtin(inv)
        if b != &null {
            self._push_splice(
                b,
                inv->name_sym,
                inv->range,
                unsafe &inv->parent_chain,
            )

            return
        }

        var rivals: [*MacroEntry]
        var *entry?               = self._resolve_tiers(*inv, &rivals)
        if rivals.size() > 1 {
            self._report_ambiguous_macro(inv, rivals)
            self._emit_poison(inv)
            return
        }

        if entry == &null {
            var *late? = self._try_shadowable_builtin(inv)
            if late != &null {
                self._push_splice(
                    late,
                    inv->name_sym,
                    inv->range,
                    unsafe &inv->parent_chain,
                )

                return
            }

            // `import lib::getter` then `getter!`: the import named the
            // macro without its `!`. Said at the import, with the
            // `!` as the fix.
            var hint = if (!is_null_addr(self._imports)) => (self._imports->bare_macro_import(
                           inv->name_sym,
                       ))
                       else => SourceRange()
            if hint.is_valid() {
                var nm   = self._sym_name(inv->name_sym)
                var site = self._inv_site(inv)
                var b = self._diag->report(
                    DiagCode(DiagID::R013E),
                    site.start,
                    f"unknown macro '{nm}!': its import names '{nm}' without the '!'",
                )

                b.first(site)
                b.note(
                    hint.start,
                    f"'{nm}' without '!' imports a declaration; a macro is imported as '{nm}!'",
                )->child_first(hint)
                b.insert(hint.end, "!", f"import the macro '{nm}!'")
                b.emit()
                self._emit_poison(inv)
                return
            }

            // A bare `NAME!` is a C macro use if the file imports a C or C++
            // header, else an unknown macro; an `ffi import` may follow the
            // use, so only _finalize can tell which.
            if !inv->has_args && !inv->is_qualified && !is_null_addr(self._tu) {
                self._foreign_use(inv)
                return
            }

            // In a branch only Sema can decide, the name is unknown only if
            // the branch is kept: Sema reports it then.
            if self._undecided() && !is_null_addr(self._tu) {
                self._defer_to_sema(inv, DiagID::R013E, "")
                self._emit_poison(inv)
                return
            }

            var site = self._inv_site(inv)
            var b = self._diag->report(
                DiagID::R013E,
                site.start,
                unknown_macro_message(self._sym_name(inv->name_sym)),
            )

            label_unknown_macro(&b, site, inv->range)
            b.emit()
            self._emit_poison(inv)
            return
        }

        if entry->decl->accepts_params && !inv->has_args {
            self._report_expand_err(
                DiagID::R006E,
                inv,
                f"macro '{self._sym_name(inv->name_sym)}!' requires arguments; add '(...)'",
            )

            self._emit_poison(inv)
            return
        }

        if !entry->decl->accepts_params && inv->has_args {
            self._report_expand_err(
                DiagID::R007E,
                inv,
                f"macro '{self._sym_name(inv->name_sym)}!' is parameterless; remove '(...)'",
            )

            self._emit_poison(inv)
            return
        }

        if (self._src->depth() as i32) >= self._opts.max_depth {
            // Once per chain (keyed on the outermost invoke site); the poison
            // still goes out so the chain stops expanding here either way.
            var chain_key = inv->origin_site.start.raw()
            if self._depth_reported.insert(chain_key as u64).second {
                self._report_expand_err(
                    DiagID::R008E,
                    inv,
                    f"macro expansion depth limit ({self._opts.max_depth}) exceeded",
                    "expanded from here",
                    f"limit can be increased with --cmax-macro-depth=N",
                )
            }

            self._emit_poison(inv)
            return
        }

        if self._opts.max_expansions > 0 && self._expansion_count >= self._opts.max_expansions {
            self._report_expand_err(
                DiagID::R008E,
                inv,
                "macro expansion budget exhausted",
                "expanded from here",
                f"budget can be increased with --cmax-macro-expansions=N, current budget is {self._opts.max_expansions}",
            )

            self._emit_poison(inv)
            return
        }

        var cyclic = false
        for s in inv->chain {
            if s == entry->name_sym {
                cyclic = true
                break
            }
        }

        // `inv.chain` is the LIVE frame stack, and a tail-position invocation
        // outlives its parent: `ping!` ending in `pong!(x)` has its frame
        // exhausted and popped (by the depth() check above) before pong's
        // body is walked, so pong's `ping!` saw a stack without ping and the
        // pair expanded forever: each hop copying a chain one longer, so
        // the budget took minutes to trip. The origin chain captured at
        // detection keeps every ancestor, popped or not.
        if !cyclic {
            for var i: usize = 0; i < inv->parent_chain.size(); ++i {
                if inv->parent_chain[i].name == entry->name_sym {
                    cyclic = true
                    break
                }
            }
        }

        if cyclic {
            self._report_expand_err(
                DiagID::R008E,
                inv,
                f"cyclic expansion of macro '{self._sym_name(inv->name_sym)}!'",
                "recursion occurs here, in the macro body",
                "a macro cannot invoke itself; recursion is not supported in token macros",
            )

            self._emit_poison(inv)
            return
        }

        self._expansion_count += 1

        //    ARGUMENTS PRE-EXPAND IN CALLER CONTEXT (before pushing the frame)
        //    Each arg is a token run; expand invocations within it against the
        //    CURRENT chain by recursively running a nested expansion over a
        //    temporary TokenSource seeded with the arg tokens. Because the
        //    callee is NOT yet on the stack, square!(square!(x)) is legal.
        var *bound? = self._bind_and_substitute(entry, inv)
        if bound == &null {
            // the arity error is reported; poison keeps the parser from
            // adding "expected expression" where the expansion would be
            self._emit_poison(inv)
            return
        }

        //    push; the walk re-enters the spliced body next loop turn, and any
        //    nested invocations inside it are found by _detect_invocation again.
        self._push_splice(
            bound,
            entry->name_sym,
            inv->range,
            unsafe &inv->parent_chain,
        )
    }

    priv fn _push_splice(self,
                         buf:          *(TokenBuffer<512>),
                         name:         SymbolID,
                         loc:          SourceRange,
                         parent_chain: unsafe *[InvokeHop]) {
        self._splices.push(buf) // own it for the run's lifetime
        self._src->push_splice(buf, name, loc, *parent_chain)
    }

    priv fn _buf_has_invocation(self, b: *(TokenBuffer<512>)) -> bool {
        for var i: usize = 0; i + 1 < b->size(); ++i {
            if b->get(i)->kind == TokenKind::LitIdentifier
                && b->get(i + 1)->kind == TokenKind::OpExclaim {
                return true
            }
        }

        return false
    }

    priv fn _expand_buffer(self,
                           src_buf:      *(TokenBuffer<512>),
                           parent_chain: unsafe *[InvokeHop]) -> *(TokenBuffer<512>) {
        // The sink is redirected for this expansion only: restored on every
        // way out, so a nested expansion hands its caller's sink back intact.
        var *out   = @create TokenBuffer<512>()
        var *saved = self._sink
        self._sink = out
        finally {
            self._sink = saved
        }

        var d0 = self._src->depth()
        self._src->push_splice(
            src_buf,
            0,
            SourceRange::invalid(),
            *parent_chain,
        )

        while self._src->depth() > d0 {
            var t = self._src->peek(0)
            if t.kind == TokenKind::TkEof {
                break
            }

            var inv = self._detect_invocation()
            if inv.found {
                self._expand(&inv)
                continue
            }

            var chain:   [InvokeHop]
            var next_tok             = self._src->next_with_origin(&chain)
            self._emit(next_tok, unsafe &chain)
        }

        return out
    }

    priv fn _bind_and_substitute(self,
                                 e:   *MacroEntry,
                                 inv: *Self::InvocationInfo) -> *(TokenBuffer<512>)? {
        // Args pre-expand in CALLER context: the callee's frame is not on the
        // stack yet, so square!(square!(x)) is legal. Cycle detection then only
        // fires on true body-recursion (boom!).
        // Split FIRST, then expand each arg: commas produced by expansion do
        // not change the call's arity (C semantics). Value-position builtins
        // deliberately differ; see _parse_expanded_builtin_arguments.
        var args = self._parse_builtin_arguments(inv) // splits on top-level commas
        finally {
            self._free_args(args)
        }

        for var k: usize = 0; k < args.size(); ++k {
            if self._buf_has_invocation(args[k]) {
                var *ex = self._expand_buffer(
                    args[k],
                    unsafe &inv->parent_chain,
                )

                @destroy args[k]
                args[k] = ex
            }
        }

        var *params             = &e->decl->params_spec
        var required:     usize = 0
        var has_variadic        = false
        var variadic_idx: usize = 0
        for var k: usize = 0; k < params->size(); ++k {
            var *p = params->get(k)
            if p->variadic != 0 {
                has_variadic = true
                variadic_idx = k
                break
            }

            if !p->has_default {
                required += 1
            }
        }

        var non_variadic_count = if has_variadic => variadic_idx else => params->size()

        if args.size() < required {
            self._report_expand_err(
                DiagID::R006E,
                inv,
                f"macro '{self._sym_name(inv->name_sym)}!' expects at least {required} arguments, got {args.size()}",
            )

            return &null
        }

        if !has_variadic && args.size() > params->size() {
            self._report_expand_err(
                DiagID::R008E,
                inv,
                f"macro '{self._sym_name(inv->name_sym)}!' expects at most {params->size()} arguments, got {args.size()}",
            )

            return &null
        }

        // One per expansion, a handful of parameters: inline buckets, no
        // heap node per parameter. Keyed `sym as u64`, clear of the two
        // reserved keys a u32 key would take from the SymbolID range.
        var bindings = llvm::SmallDenseMap<u64, *(TokenBuffer<512>), 8>()
        for var k: usize = 0; k < non_variadic_count; ++k {
            var *p = params->get(k)
            var name_sym = self._sym->intern(
                TokenText::spelling(p->name, self._tcm),
            )

            if k < args.size() {
                bindings[name_sym as u64] = args[k]
            } else if p->has_default {
                var *dflt = @create TokenBuffer<512>()
                for var d: usize = ((p->default_off) as usize); d < ((p->default_off) as usize) + (p->default_len as usize); ++d {
                    dflt->append(*e->tokens()->get(d))
                }

                bindings[name_sym as u64] = dflt
                self._splices.push(dflt) // owner; freed in op finally (leak fix)
            }
        }

        var variadic_name:     SymbolID              = 0
        var variadic_bindings: [*(TokenBuffer<512>)]
        if has_variadic {
            var *vp = params->get(variadic_idx)
            variadic_name = self._sym->intern(
                TokenText::spelling(vp->name, self._tcm),
            )

            for var k: usize = non_variadic_count; k < args.size(); ++k {
                variadic_bindings.push(args[k])
            }
        }

        // Where a rewritten f-string from another file's body is anchored
        // (_subst_fstring): the outermost invocation, which this file wrote.
        var anchor = if (inv->origin_site.is_valid()) => (inv->origin_site) else => inv->range
        return self._substitute_body(
            e,
            &bindings,
            variadic_name,
            variadic_bindings,
            inv->range,
            anchor,
        )
    }

    /// Body substitution. Pack expansion is POSTFIX, mirroring expression- and
    /// type-level `PackExpansionExpr` (declaration is prefix `...xs`, use is
    /// postfix the same split C++ makes):
    ///
    ///   BARE SPLAT     `xs...`          -> a, b, c              (comma-joined)
    ///   PATTERN SPLAT  `( pattern )...` -> pat(a), pat(b), ...  (comma-joined)
    ///
    /// A pattern splat replicates the parenthesized token run once per pack
    /// element, substituting the pack name with that element (and ordinary
    /// parameter bindings as usual). The parentheses are grouping syntax and
    /// are NOT emitted. A `( ... )...` whose pattern does not mention the pack
    /// name is not ours: it passes through verbatim as target-language pack
    /// expansion, as does `ident...` for any non-pack identifier. Expansion is
    /// single-level: a nested `...` inside a pattern is emitted verbatim.
    ///
    /// An empty pack consumes the whole splat and emits nothing.
    priv fn _substitute_body(
        self,
        e:                       *MacroEntry,
        bindings:                *llvm::SmallDenseMap<u64, *(TokenBuffer<512>), 8>,
        variadic_name:           SymbolID,
        const variadic_bindings: [*(TokenBuffer<512>)],
        invoke_loc:              SourceRange,
        anchor:                  SourceRange,
    ) -> *(TokenBuffer<512>) {
        var *output       = @create TokenBuffer<512>()
        var i:      usize = 0
        while i < ((e->body_len) as usize) {
            var *tok = e->tokens()->get(i)

            /// ### pattern splat: `(` pattern `)` `...`
            if tok->kind == TokenKind::OpLParen && variadic_name != 0 {
                var close = self._find_matching_rparen(e, i)
                if close != 0
                    && close + 1 < (e->body_len as usize)
                    && e->tokens()->get(close + 1)->kind == TokenKind::OpEllipsis
                    && self._pattern_mentions_pack(
                        e,
                        i + 1,
                        close,
                        variadic_name,
                    ) {
                    for var k: usize = 0; k < variadic_bindings.size(); ++k {
                        if k > 0 {
                            self._append_builtin_comma(output, invoke_loc)
                        }

                        self._emit_pattern_instance(
                            output,
                            e,
                            i + 1,
                            close,
                            bindings,
                            variadic_name,
                            (variadic_bindings)[k],
                            anchor,
                        )
                    }

                    i = close + 2
                    continue
                }

                // not a pack pattern: plain parenthesized tokens, fall through
            }

            if tok->kind == TokenKind::LitIdentifier {
                var tok_name = self._sym->intern(
                    TokenText::spelling(*tok, self._tcm),
                )

                /// ### bare splat: `xs` `...`
                if tok_name == variadic_name
                    && i + 1 < (e->body_len as usize)
                    && e->tokens()->get(i + 1)->kind == TokenKind::OpEllipsis {
                    for var k: usize = 0; k < variadic_bindings.size(); ++k {
                        if k > 0 {
                            self._append_builtin_comma(output, invoke_loc)
                        }

                        var *span = (variadic_bindings)[k]
                        for var j: usize = 0; j < span->size(); ++j {
                            output->append(*span->get(j))
                        }
                    }

                    i += 2
                    continue
                }

                var bit = bindings->find(tok_name as u64)
                if bit != bindings->end() {
                    var *bound = bit->second
                    for var j: usize = 0; j < bound->size(); ++j {
                        output->append(*bound->get(j))
                    }

                    i += 1
                    continue
                }
            }

            output->append(
                self._subst_fstring(
                    *tok,
                    *bindings,
                    variadic_name,
                    &null,
                    anchor,
                ),
            )

            i += 1
        }

        return output
    }

    /// index of the `)` matching the `(` at `open`, or 0 if unbalanced
    /// (0 can never be a valid answer: the match is always past `open`).
    priv fn _find_matching_rparen(self, e: *MacroEntry, open: usize) -> usize {
        var depth: i32 = 0
        for var i: usize = open; i < ((e->body_len) as usize); ++i {
            var k = e->tokens()->get(i)->kind
            if k == TokenKind::OpLParen {
                depth += 1
            }

            if k == TokenKind::OpRParen {
                depth -= 1
                if depth == 0 {
                    return i
                }
            }
        }

        return 0
    }

    /// does the token run [lo, hi) mention the pack name?
    priv fn _pattern_mentions_pack(self,
                                   e:             *MacroEntry,
                                   lo:            usize,
                                   hi:            usize,
                                   variadic_name: SymbolID) -> bool {
        for var i: usize = lo; i < hi; ++i {
            var *t = e->tokens()->get(i)
            if t->kind != TokenKind::LitIdentifier {
                continue
            }

            if self._sym->intern(TokenText::spelling(*t, self._tcm)) == variadic_name {
                return true
            }
        }

        return false
    }

    /// emits one instance of the pattern token run [lo, hi): the pack name is
    /// replaced by `element`, ordinary parameter bindings substitute as usual,
    /// everything else is copied verbatim.
    priv fn _emit_pattern_instance(self,
                                   output:        *(TokenBuffer<512>),
                                   e:             *MacroEntry,
                                   lo:            usize,
                                   hi:            usize,
                                   bindings:      *llvm::SmallDenseMap<u64, *(TokenBuffer<512>), 8>,
                                   variadic_name: SymbolID,
                                   element:       *(TokenBuffer<512>),
                                   anchor:        SourceRange) {
        for var i: usize = lo; i < hi; ++i {
            var *tok = e->tokens()->get(i)

            if tok->kind == TokenKind::LitIdentifier {
                var tok_name = self._sym->intern(
                    TokenText::spelling(*tok, self._tcm),
                )

                if tok_name == variadic_name {
                    for var j: usize = 0; j < element->size(); ++j {
                        output->append(*element->get(j))
                    }

                    continue
                }

                var bit = bindings->find(tok_name as u64)
                if bit != bindings->end() {
                    var *bound = bit->second
                    for var j: usize = 0; j < bound->size(); ++j {
                        output->append(*bound->get(j))
                    }

                    continue
                }
            }

            output->append(
                self._subst_fstring(
                    *tok,
                    *bindings,
                    variadic_name,
                    element,
                    anchor,
                ),
            )
        }
    }

    /// # f-string holes
    ///
    ///   An f-string is ONE token: its holes are token buffers the lexer kept
    ///   on the literal's StringData, which the walk never visits. So neither
    ///   a macro's parameter written in a hole (`macro g!(x) { f"v={x}" }`)
    ///   nor an invocation in one (`f"v={m!}"`) was ever seen: the parser met
    ///   the raw `x` / `m` (R020E). Two steps, in the order the walk reaches
    ///   them. _subst_fstring rewrites a body's f-string per expansion, with
    ///   the parameters bound; _expand_fstring, at emission, runs each hole
    ///   through the walk like an argument, which expands its invocations and
    ///   gives a macro body's hole tokens their origin chain as the body's
    ///   other tokens get theirs.

    /// `tok`'s StringData when it is an f-string with holes, read from the
    /// table of the file that lexed it (`tbl` becomes that table); null
    /// otherwise. Adjacent literals join whatever their prefixes, so
    /// the holes can sit in any segment of the chain: `"a" f"{x}"` is one.
    priv fn _fstring_data(self,
                          tok:        Token,
                          @inout tbl: *ImmediateTable?) -> unsafe *Immediate::StringData {
        if tok.kind != TokenKind::LitString {
            return &null
        }

        tbl = self._tcm->get_imm_table_for_token(tok)
        if tbl == &null {
            return &null
        }

        var unsafe *d   = tbl->get<Immediate::StringData>(tok.imm)
        var unsafe *seg = d
        while seg != &null {
            if seg->exprs.size() > 0 && seg->prefix_kind.has(Immediate::TextPrefixKind::Format) {
                return d
            }

            seg = next_string_segment(tbl, seg)
        }

        return &null
    }

    /// `tok` is a string literal the lexer made from source (its range is
    /// its spelling), not one with owned text (file!, stringify!).
    priv fn _lexed_string(self, tok: Token) -> bool {
        var *tbl? = self._tcm->get_imm_table_for_token(tok)
        if tbl == &null {
            return false
        }

        var unsafe *d = tbl->get<Immediate::StringData>(tok.imm)
        return d != &null && !d->has_owned_text()
    }

    /// `tok` is a string literal with an adjacent one chained after it.
    priv fn _chained_string(self, tok: Token) -> bool {
        var *tbl? = self._tcm->get_imm_table_for_token(tok)
        if tbl == &null {
            return false
        }

        var unsafe *d = tbl->get<Immediate::StringData>(tok.imm)
        return d != &null && d->next != u32::MAX
    }

    /// A fresh slot in this file's table with `d`'s text and hole specs and
    /// no hole buffers yet: the caller pushes one per hole. Fresh, never the
    /// lexed slot written over: a body's literal is shared by every
    /// expansion, and the lexed slot frees its own buffers. Its `next` is
    /// unset; the caller links the copy of the chain.
    priv fn _fstring_slot(self, d: unsafe *Immediate::StringData) -> u32 {
        var        idx = self._imm->create<Immediate::StringData>()
        var unsafe *nd = self._imm->get<Immediate::StringData>(idx)
        nd->body        = d->body
        nd->prefix      = d->prefix
        nd->suffix      = d->suffix
        nd->prefix_kind = d->prefix_kind
        nd->owned_ptr   = d->owned_ptr
        nd->owned_len   = d->owned_len
        nd->next        = u32::MAX
        for var i: usize = 0; i < d->holes.size(); ++i {
            nd->holes.push_back(d->holes[i])
        }

        return idx
    }

    /// Every segment of `d`'s chain copied into this file's table and
    /// linked, in order; returns the first copy. The caller fills each
    /// copy's hole buffers (segs[i] is the source of copies[i]). The whole
    /// chain is copied, holes or not: a copy's `next` must index THIS table,
    /// and the source chain may live in another file's.
    priv fn _fstring_chain(self,
                           d:      unsafe *Immediate::StringData,
                           tbl:    *ImmediateTable,
                           segs:   *[unsafe *Immediate::StringData],
                           copies: *[u32]) -> u32 {
        var unsafe *seg = d
        while seg != &null {
            var idx = self._fstring_slot(seg)
            if copies->size() > 0 {
                self._imm->get<Immediate::StringData>(
                    (*copies)[copies->size() - 1],
                )->next = idx
            }

            segs->push(seg)
            copies->push(idx)
            seg = next_string_segment(tbl, seg)
        }

        return (*copies)[0]
    }

    /// `tok` from a macro body: an f-string with holes comes back as a copy
    /// whose holes have the parameters substituted (a pack's name, inside a
    /// pattern splat, by `element`); any other token unchanged. The copy
    /// lives in THIS file's table, so a literal from another file's body is
    /// re-anchored at `anchor`, the invocation this file wrote: the parser
    /// finds a string's table from where it was written (ASTContext::
    /// get_payload_table), and the copy was written here. Its hole tokens
    /// stay raw; _expand_fstring wraps them on the way out.
    priv fn _subst_fstring(self,
                           tok:            Token,
                           const bindings: llvm::SmallDenseMap<u64, *(TokenBuffer<512>), 8>,
                           variadic_name:  SymbolID,
                           element:        *(TokenBuffer<512>)?,
                           anchor:         SourceRange) -> Token {
        var        tbl: *ImmediateTable? = null
        var unsafe *d                    = self._fstring_data(tok, &tbl)
        if d == &null {
            return tok
        }

        var same_tbl                                 = tbl == self._imm
        var segs:    [unsafe *Immediate::StringData]
        var copies:  [u32]
        var idx = self._fstring_chain(d, unwrap!(tbl), &segs, &copies)
        for var s: usize = 0; s < segs.size(); ++s {
            var unsafe *sd = segs[s]
            var unsafe *nd = self._imm->get<Immediate::StringData>(copies[s])
            for var h: usize = 0; h < sd->exprs.size(); ++h {
                var *src = sd->exprs[h].0
                var rng  = sd->exprs[h].1
                var *nb  = @create TokenBuffer<16>()
                if !is_null_addr(src) {
                    for var k: usize = 0; k < src->size(); ++k {
                        var *ht = src->get(k)
                        if ht->kind == TokenKind::LitIdentifier {
                            var nm = self._sym->intern(
                                TokenText::spelling(*ht, self._tcm),
                            )

                            if element != &null && nm == variadic_name {
                                for var j: usize = 0; j < element->size(); ++j {
                                    nb->append(*element->get(j))
                                }

                                continue
                            }

                            var bit = bindings.find(nm as u64)
                            if bit != bindings.end() {
                                var *bound = bit->second
                                for var j: usize = 0; j < bound->size(); ++j {
                                    nb->append(*bound->get(j))
                                }

                                continue
                            }
                        }

                        nb->append(*ht)
                    }
                }

                nd->exprs.push_back((nb, rng))
            }
        }

        var out = tok
        out.imm = idx
        if !same_tbl && anchor.is_valid() {
            out.range = anchor
        }

        return out
    }

    /// `t`, about to be emitted with origin chain `chain`: an f-string of
    /// this file's whose holes need the walk comes back as a copy with each
    /// hole walked (_expand_buffer: invocations expanded, every token given
    /// `chain`); any other token unchanged. A hole needs it when it holds
    /// an invocation, or when the string came out of a macro body: its hole
    /// tokens are the body's, raw, and a body token another file wrote reads
    /// against that file's tables only once wrapped. A string another file
    /// lexed that no body rewrote (an argument from a macro of that file)
    /// is left to the parser (ASTContext::wrap_foreign_token).
    priv fn _expand_fstring(self, t: Token, chain: unsafe *[InvokeHop]) -> Token {
        var        tbl: *ImmediateTable? = null
        var unsafe *d                    = self._fstring_data(t, &tbl)
        if d == &null {
            return t
        }

        if tbl != self._imm {
            return t
        }

        // A hole's tokens reach the parser without passing _emit: an illegal
        // run in one is reported and handed on as a name here, once (the
        // token is a name after the first time).
        var unsafe *seg = d
        while seg != &null {
            for var h: usize = 0; h < seg->exprs.size(); ++h {
                var *src = seg->exprs[h].0
                for var k: usize = 0; !is_null_addr(src) && k < src->size(); ++k {
                    var *tk = src->get(k)
                    if tk->kind == TokenKind::TkUnknown && tk->imm != u32::MAX {
                        *tk = self._illegal_chars(*tk)
                    }
                }
            }

            seg = next_string_segment(tbl, seg)
        }

        var        from_body = chain != &null && chain->size() > 0
        var        any       = from_body
        var unsafe *scan     = d
        while scan != &null && !any {
            for var h: usize = 0; h < scan->exprs.size() && !any; ++h {
                var *src = scan->exprs[h].0
                if is_null_addr(src) {
                    continue
                }

                for var k: usize = 0; k + 1 < src->size(); ++k {
                    if src->get(k)->kind == TokenKind::LitIdentifier
                        && src->get(k + 1)->kind == TokenKind::OpExclaim {
                        any = true
                        break
                    }
                }
            }

            scan = next_string_segment(tbl, scan)
        }

        if !any {
            return t
        }

        var empty: [InvokeHop]
        var unsafe *pc = if (chain != &null) => (chain) else => unsafe &empty
        var segs:   [unsafe *Immediate::StringData]
        var copies: [u32]
        var idx = self._fstring_chain(d, unwrap!(tbl), &segs, &copies)
        for var s: usize = 0; s < segs.size(); ++s {
            var unsafe *sd = segs[s]
            for var h: usize = 0; h < sd->exprs.size(); ++h {
                var *src = sd->exprs[h].0
                var rng  = sd->exprs[h].1
                var *nb  = @create TokenBuffer<16>()
                if !is_null_addr(src) {
                    // An EOF in the run would end _expand_buffer's walk with its
                    // frame still pushed; the hole's parse needs none.
                    var *run = @create TokenBuffer<512>()
                    for var k: usize = 0; k < src->size(); ++k {
                        if src->get(k)->kind != TokenKind::TkEof {
                            run->append(*src->get(k))
                        }
                    }

                    var *ex = self._expand_buffer(run, pc)
                    for var k: usize = 0; k < ex->size(); ++k {
                        nb->append(*ex->get(k))
                    }

                    self._splices.push(run) // owned for the run, as a splice frame's tokens.
                    if !is_null_addr(ex) {
                        @destroy ex
                    }
                }

                // re-read: the walk above may have grown this table.
                self._imm->get<Immediate::StringData>(copies[s])->exprs.push_back(
                    (nb, rng),
                )
            }
        }

        var out = t
        out.imm = idx
        return out
    }

    priv fn make_int_token(self, value: u64, range: SourceRange) -> Token {
        if is_null_addr(self._imm) {
            return Token(range, TokenKind::LitInt)
        }

        return self._imm->int_token(
            range,
            value,
            0,
            32,
            FlagSet<Immediate::IntFlags, u8>(),
        )
    }

    priv fn _punct(self, k: TokenKind, range: SourceRange) -> Token {
        var tok = Token()
        tok.kind  = k
        tok.range = range
        return tok
    }

    priv fn make_ident_token(self, const name: string, range: SourceRange) -> Token {
        var tok = Token()
        tok.kind  = TokenKind::LitIdentifier
        tok.range = range
        if !is_null_addr(self._imm) {
            tok.imm = self._imm->intern_ident_copy(name)
        }

        return tok
    }

    //  Builtins

    priv fn _try_builtin(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>)? {
        // Builtins are unqualified. `foo::count!` must resolve as an ordinary
        // macro instead of being hijacked by the builtin dispatcher.
        if invoke->is_qualified {
            return &null
        }

        var name = self._sym_name(invoke->name_sym)

        // source location
        if name == LangMacros::file() {
            return self._builtin_file(invoke)
        }

        if name == LangMacros::line() {
            return self._builtin_line(invoke)
        }

        if name == LangMacros::column() {
            return self._builtin_column(invoke)
        }

        if name == LangMacros::module_path() {
            return self._builtin_module_path(invoke)
        }

        // argument manipulation
        if name == LangMacros::count() {
            return self._builtin_count(invoke)
        }

        if name == LangMacros::first() {
            return self._builtin_first(invoke)
        }

        if name == LangMacros::last() {
            return self._builtin_last(invoke)
        }

        if name == LangMacros::rest() {
            return self._builtin_rest(invoke)
        }

        if name == LangMacros::butlast() {
            return self._builtin_butlast(invoke)
        }

        // token manipulation
        if name == LangMacros::paste() {
            return self._builtin_paste(invoke)
        }

        if name == LangMacros::stringify() {
            return self._builtin_stringify(invoke)
        }

        if name == LangMacros::unstringify() {
            return self._builtin_unstringify(invoke)
        }

        // macro visibility
        if name == LangIntrinsics::defined() {
            return self._builtin_defined(invoke)
        }

        // deferred code generation
        if name == LangMacros::todo() {
            return self._builtin_crash_sentinel(
                invoke,
                MacroSentinel::Todo,
                true,
                "not yet implemented",
            )
        }

        if name == LangMacros::unreachable() {
            return self._builtin_crash_sentinel(
                invoke,
                MacroSentinel::Unreachable,
                true,
                "entered unreachable code",
            )
        }

        if name == LangMacros::unreachable_unchecked() {
            return self._builtin_crash_sentinel(
                invoke,
                MacroSentinel::UnreachableUnchecked,
                false,
                "",
            )
        }

        if name == LangMacros::unique_id() {
            return self._builtin_unique_id(invoke)
        }

        if name == LangMacros::include() {
            return self._builtin_sentinel(
                invoke,
                TokenKind::TkMacroExpand,
                MacroSentinel::Include,
            )
        }

        if name == LangMacros::embed_str() {
            return self._builtin_sentinel(
                invoke,
                TokenKind::LitString,
                MacroSentinel::EmbedStr,
            )
        }

        if name == LangMacros::embed() {
            return self._builtin_sentinel(
                invoke,
                TokenKind::TkMacroExpand,
                MacroSentinel::Embed,
            )
        }

        // diagnostics
        if name == LangMacros::compile_error() {
            return self._builtin_diag(invoke, DiagSeverity::Error)
        }

        if name == LangMacros::compile_warn() {
            return self._builtin_diag(invoke, DiagSeverity::Warning)
        }

        if name == LangMacros::compile_note() {
            return self._builtin_diag(invoke, DiagSeverity::Note)
        }

        return &null
    }

    /// A shadowable builtin (LangMacros::shadowable) at an unqualified use
    /// no macro resolved: `crash!` is `todo!`'s sentinel shape, its callee
    /// bound by lang item, so a user `crash_with` in scope never takes it.
    priv fn _try_shadowable_builtin(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>)? {
        if invoke->is_qualified {
            return &null
        }

        var name = self._sym_name(invoke->name_sym)
        if name == LangMacros::crash() {
            return self._builtin_crash_sentinel(
                invoke,
                MacroSentinel::Crash,
                true,
                "",
            )
        }

        var v = self._driver_int(name)
        if v >= 0 {
            var *out = @create TokenBuffer<512>()
            out->append(self.make_int_token(v as u64, invoke->name.range))
            return out
        }

        return &null
    }

    /// `probe` names a macro at its use, what `defined!` is true of, folded
    /// in a condition or expanded: a Kairo macro or a -D in reach, a
    /// shadowable builtin (one exists at every use with no macro of its
    /// name, as the library macro it stands for did), or a driver value.
    priv fn _names_macro(self, const probe: Self::InvocationInfo) -> bool {
        if self._resolve(probe) != &null {
            return true
        }

        var nm = self._sym_name(probe.name_sym)
        return LangMacros::shadowable(nm) || self._driver_int(nm) >= 0
    }

    /// The value of `name` where it is a macro the driver defines for every
    /// Kairo file, an integer with no source buffer of its own: the stack
    /// size (LowerTargets::stack_size_macro) where the target has one. -1
    /// otherwise. No buffer, so it takes no file id and moves no file's id.
    /// A macro of the name (a -D) resolves before this is asked, so it wins.
    priv fn _driver_int(self, const name: string) -> i64 {
        if self._inv == &null || name != LowerTargets::stack_size_macro() {
            return -1
        }

        var n = unwrap!(self._inv)->stack_size_macro_value()
        if n == 0 {
            return -1
        }

        return n as i64
    }

    /// Builtin names are reserved unqualified: a user definition would never
    /// be reachable (dispatch checks builtins first), so `_handle_macro_def`
    /// rejects the definition outright instead of silently hijacking it.
    /// Every LangMacros row is reserved through LangMacros::known, so a row
    /// added there is reserved here; `_try_builtin` dispatches the same rows.
    /// A shadowable row is not reserved: `_try_shadowable_builtin` runs it
    /// only after the user's macros.
    priv fn _is_builtin_name(self, const name: string) -> bool {
        var i: usize = 0
        while !LangMacros::known(i).is_empty() {
            if name == LangMacros::known(i) && !LangMacros::shadowable(name) {
                return true
            }

            i += 1
        }

        // defined! is a builtin with a _try_builtin entry; label!, jump! and
        // unwrap! are parser intrinsics (_detect_invocation passes them
        // through raw), reserved so a user macro of that name is never
        // unreachable at an unqualified call site.
        return name == LangIntrinsics::defined()
            || name == LangIntrinsics::label()
            || name == LangIntrinsics::jump()
            || name == LangIntrinsics::unwrap()
    }

    //  Builtin helpers

    priv fn _builtin_report(self, range: SourceRange, const message: string, code: DiagID) {
        self._diag->report(DiagCode(code), range.start, message.copy()).first(
            range,
        )->emit()
    }

    /// The walk is inside an OPEN or SEMA branch: whether it is kept is
    /// Sema's call, so what the branch alone makes an error waits for it.
    priv fn _undecided(self) -> bool {
        return self._open_depth > 0 || self._sema_depth > 0
    }

    /// `code` at `inv`, inside an `eval if` branch only Sema decides: filed
    /// for EvalIfFolding, which reports it if the branch is kept.
    priv fn _defer_to_sema(self,
                           inv:           *Self::InvocationInfo,
                           code:          DiagID,
                           const message: string,
                           const value:   string = "") {
        var late = DeferredMacroError{}
        late.site    = self._inv_site(inv)
        late.name    = inv->name.range
        late.written = inv->range
        late.code    = code as u32
        late.message = message.copy()
        late.value   = value.copy()
        for *b in self._branch_braces {
            late.branches.push(*b)
        }

        self._tu->deferred_macro_errors.push(late)
    }

    /// `NAME!` no Kairo macro table knows, bare: one entry in the TU's
    /// foreign_macro_uses per miss, and a TkForeignMacro marker whose imm is
    /// the entry's index. A Kairo macro's substitution copies the marker, so
    /// every copy is the same use. _finalize decides the entry's state.
    priv fn _foreign_use(self, inv: *Self::InvocationInfo) {
        var site  = self._inv_site(inv)
        var idx   = self._tu->foreign_macro_uses.size()
        var entry = ForeignMacroUse{}
        entry.name    = self._sym_name(inv->name_sym)
        entry.site    = site
        entry.written = inv->range
        self._tu->foreign_macro_uses.push(entry)

        // Filed now, not at _finalize: deferred_macro_errors stays in source
        // order with the compile_* diagnostics the rest of the walk files.
        var open = self._undecided()
        self._foreign_open.push(open)
        if open {
            self._foreign_deferred.push(self._tu->deferred_macro_errors.size())
            self._defer_to_sema(inv, DiagID::R013E, "")
        }

        // no chain: the marker is never origin-wrapped (_wrap_origin)
        self._emit(Token(site, TokenKind::TkForeignMacro, idx as u32))
    }

    priv fn _inv_site(self, inv: *Self::InvocationInfo) -> SourceRange {
        if inv->origin_site.is_valid() {
            return inv->origin_site
        }

        return inv->range
    }

    priv fn _emit_poison(self, inv: *Self::InvocationInfo) {
        var tok = Token()
        tok.kind  = TokenKind::TkMacroExpand
        tok.range = self._inv_site(inv)
        tok.imm   = (MacroSentinel::Poison as u32)
        self._emit(tok)
    }

    /// Splits the tokens inside `(...)` at top-level commas.
    ///
    /// `invoke.arg_toks` already excludes the outer `(` and `)`. There is no
    /// whole-file buffer and therefore no args_start/args_end arithmetic.
    /// Frees what an argument split returned (_parse_builtin_arguments,
    /// _parse_expanded_builtin_arguments). Every caller copies the tokens it
    /// needs out of the buffers and keeps none: without this each macro use
    /// leaked its argument buffers for the life of the process.
    priv fn _free_args(self, const args: [*TokenBuffer<512>]) {
        for b in args {
            if !is_null_addr(b) {
                @destroy b
            }
        }
    }

    priv fn _parse_builtin_arguments(self, invoke: *Self::InvocationInfo) -> [*TokenBuffer<512>] {
        var args: [*TokenBuffer<512>]

        if !invoke->has_args {
            return args
        }

        // `foo!()` is zero arguments, not one empty argument.
        if invoke->arg_toks.size() == 0 {
            return args
        }

        var split = ArgSplitter()
        for var i: usize = 0; i < invoke->arg_toks.size(); ++i {
            split.feed(invoke->arg_toks[i])
        }

        return split.finish(self._ends_in_comma(invoke))
    }

    /// Builtin argument pre-expansion policy (documented-asymmetric, C model):
    ///
    /// VALUE-position builtins count!, first!, last!, rest!, butlast!, paste!,
    /// unstringify! fully expand macro invocations inside their arguments
    /// before operating on them, identical to user-macro argument pre-expansion
    /// in _bind_and_substitute. This makes composition sane:
    ///     count!(rest!(a, b, c))  ->  2
    ///
    /// QUOTING/NAME-position builtins stringify!, defined!, unique_id!,
    /// diag builtins operate on RAW tokens: stringify! quotes source spelling
    /// (the `#` analog), defined! probes a macro name without invoking it,
    /// unique_id! takes a literal tag. Pre-expanding those would destroy their
    /// meaning, exactly as in C's `#`/`defined` carve-outs.
    ///
    /// NOTE: unlike C (where commas produced by expansion never act as argument
    /// separators), value-position builtins expand FIRST and split on top-level
    /// commas SECOND. rest!/butlast! return comma lists precisely so they can feed
    /// count!/first!/last!; split-before-expand would make that composition
    /// silently arity-1. User macros keep C semantics (split, then expand each
    /// arg) so expansion cannot change a call's arity.
    priv fn _parse_expanded_builtin_arguments(self,
                                              invoke: *Self::InvocationInfo) -> [*TokenBuffer<512>] {
        var args: [*TokenBuffer<512>]

        if !invoke->has_args {
            return args
        }

        if invoke->arg_toks.size() == 0 {
            return args
        }

        // 1. gather the raw argument token run
        var *run = @create TokenBuffer<512>()
        for var i: usize = 0; i < invoke->arg_toks.size(); ++i {
            run->append(invoke->arg_toks[i])
        }

        // 2. expand invocations within it, in caller context
        if self._buf_has_invocation(run) {
            var *ex = self._expand_buffer(run, unsafe &invoke->parent_chain)

            @destroy run
            run = ex
        }

        // an expansion may legitimately produce zero tokens (e.g. butlast!(x));
        // that is zero arguments, not one empty argument
        if run->size() == 0 {
            if !is_null_addr(run) {
                @destroy run
            }

            return args
        }

        // 3. split the EXPANDED stream on top-level commas. Every token a
        //    nested invocation produced is origin-wrapped by now, its comma
        //    and brackets included: split by the kind under the wrap, or a
        //    nested rest!'s result stays one argument.
        var split = ArgSplitter()
        for var i: usize = 0; i < run->size(); ++i {
            var t = *run->get(i)
            split.feed_as(t, self._unwrapped_kind(t))
        }

        if !is_null_addr(run) {
            @destroy run
        }

        return split.finish(self._ends_in_comma(invoke))
    }

    /// the written arguments end in a `,`: arg_toks holds no top-level
    /// newline and never the closing `)`, so the last token is the comma
    /// of `m!(1, 2,)` when there is one.
    priv fn _ends_in_comma(self, invoke: *Self::InvocationInfo) -> bool {
        var n = invoke->arg_toks.size()
        return n > 0 && self._unwrapped_kind(invoke->arg_toks[n - 1]) == TokenKind::OpComma
    }

    /// The kind `t` had before _wrap_origin wrapped it: its own kind for an
    /// unwrapped token, TkMacroExpand for a sentinel (poison, deferred
    /// builtins), whose imm is no chain.
    priv fn _unwrapped_kind(self, t: Token) -> TokenKind {
        var kind  = t.kind
        var imm   = t.imm
        var depth = 0
        while kind == TokenKind::TkMacroExpand
            && imm < (MacroSentinel::Threshold as u32)
            && depth < 64 {
            var unsafe *info = self._imm->get<Immediate::MacroExpansionInfo>(
                imm,
            )

            if info == &null {
                return TokenKind::TkMacroExpand
            }

            kind = info->original_kind
            imm  = info->original_imm
            depth += 1
        }

        return kind
    }

    priv fn _append_builtin_argument(self, out: *(TokenBuffer<512>), arg: *(TokenBuffer<512>)) {
        for var i: usize = 0; i < arg->size(); ++i {
            out->append(*arg->get(i))
        }
    }

    priv fn _append_builtin_comma(self, out: *(TokenBuffer<512>), range: SourceRange) {
        var comma = Token()
        comma.kind  = TokenKind::OpComma
        comma.range = range
        out->append(comma)
    }

    priv fn _builtin_token_text(self, tok: *Token) -> string {
        return TokenText::spelling(*tok, self._tcm)
    }

    //  Source-location builtins

    /// A plain string literal of `text` (no escapes read, no f-string) at `range`.
    priv fn _string_token(self, const text: string, range: SourceRange) -> Token {
        var tok = Token()
        tok.kind  = TokenKind::LitString
        tok.range = range

        if !is_null_addr(self._imm) {
            tok.imm = self._imm->intern_string_copy(text)
        }

        return tok
    }

    priv fn _builtin_file(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>) {
        var *out = @create TokenBuffer<512>()

        var filename = self._sm->program_filename(invoke->name.range.start)

        out->append(self._string_token(filename, invoke->name.range))
        return out
    }

    priv fn _builtin_line(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>) {
        var *out = @create TokenBuffer<512>()
        var loc  = self._sm->reported(invoke->name.range.start)

        out->append(self.make_int_token(loc.line as u64, invoke->name.range))

        return out
    }

    priv fn _builtin_column(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>) {
        var *out = @create TokenBuffer<512>()
        var loc  = self._sm->get_full_loc(invoke->name.range.start)

        out->append(self.make_int_token(loc.column as u64, invoke->name.range))

        return out
    }

    priv fn _builtin_module_path(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>) {
        var *out  = @create TokenBuffer<512>()
        var *path = self._tracker->current_scope()

        for var i: usize = 0; i < path->segments.size(); ++i {
            if i != 0 {
                var sep = Token()
                sep.kind  = TokenKind::OpColonColon
                sep.range = invoke->range
                out->append(sep)
            }

            var segment_name = self._sym_name(path->segments[i].name)

            out->append(self.make_ident_token(segment_name, invoke->range))
        }

        return out
    }

    //  Argument manipulation builtins

    priv fn _builtin_count(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>) {
        var *out = @create TokenBuffer<512>()

        if !invoke->has_args {
            self._builtin_report(
                invoke->range,
                "builtin 'count!' requires an argument list; use 'count!(...)'",
                DiagID::R009E,
            )

            return out
        }

        var args = self._parse_expanded_builtin_arguments(invoke)
        finally {
            self._free_args(args)
        }

        out->append(self.make_int_token(args.size() as u64, invoke->range))

        return out
    }

    priv fn _builtin_first(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>) {
        var *out = @create TokenBuffer<512>()
        var args = self._parse_expanded_builtin_arguments(invoke)
        finally {
            self._free_args(args)
        }

        if args.size() == 0 {
            self._builtin_report(
                invoke->range,
                "builtin 'first!()' requires at least one argument",
                DiagID::R009E,
            )

            return out
        }

        self._append_builtin_argument(out, args[0])
        return out
    }

    priv fn _builtin_last(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>) {
        var *out = @create TokenBuffer<512>()
        var args = self._parse_expanded_builtin_arguments(invoke)
        finally {
            self._free_args(args)
        }

        if args.size() == 0 {
            self._builtin_report(
                invoke->range,
                "builtin 'last!()' requires at least one argument",
                DiagID::R009E,
            )

            return out
        }

        self._append_builtin_argument(out, args[args.size() - 1])
        return out
    }

    priv fn _builtin_rest(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>) {
        var *out = @create TokenBuffer<512>()
        var args = self._parse_expanded_builtin_arguments(invoke)
        finally {
            self._free_args(args)
        }

        for var k: usize = 1; k < args.size(); ++k {
            if k > 1 {
                self._append_builtin_comma(out, invoke->range)
            }

            self._append_builtin_argument(out, args[k])
        }

        return out
    }

    priv fn _builtin_butlast(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>) {
        var *out = @create TokenBuffer<512>()
        var args = self._parse_expanded_builtin_arguments(invoke)
        finally {
            self._free_args(args)
        }

        if args.size() == 0 {
            return out
        }

        for var k: usize = 0; k + 1 < args.size(); ++k {
            if k > 0 {
                self._append_builtin_comma(out, invoke->range)
            }

            self._append_builtin_argument(out, args[k])
        }

        return out
    }

    /// `paste!(a, b, ...)` token paste. Joins the canonical spelling of every
    /// token in every argument and produces ONE identifier.
    ///   paste!(get_, name) -> `get_name`
    /// Non-identifier results (numbers, operators) are not yet supported: they
    /// need owned imm payloads, which StringData/IntData do not have.
    priv fn _builtin_paste(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>) {
        var *out = @create TokenBuffer<512>()
        var args = self._parse_expanded_builtin_arguments(invoke)
        finally {
            self._free_args(args)
        }

        if args.size() == 0 {
            self._builtin_report(
                invoke->range,
                "builtin 'paste!()' requires at least one argument",
                DiagID::R009E,
            )

            return out
        }

        var text = string()
        for var k: usize = 0; k < args.size(); ++k {
            var *a = args[k]
            for var i: usize = 0; i < a->size(); ++i {
                text += self._builtin_token_text(a->get(i))
            }
        }

        if !self._is_identifier_text(text) {
            self._builtin_report(
                invoke->range,
                f"builtin 'paste!()': '{text}' is not a valid identifier; paste! can only paste identifier-like tokens",
                DiagID::R009E,
            )

            return out
        }

        out->append(self.make_ident_token(text, invoke->range))
        return out
    }

    priv fn _is_identifier_text(self, const s: string) -> bool {
        if s.is_empty() {
            return false
        }

        if !is_ident_start(s.data()[0]) && s.data()[0] != ('#' as u8) {
            return false
        }

        for var i: usize = 1; i < s.size(); ++i {
            if !is_ident_char(s.data()[i]) && s.data()[i] != ('#' as u8) {
                return false
            }
        }

        return true
    }

    //  Token transformation builtins

    /// `stringify!(tokens...)`
    ///
    /// Produces an OWNED-text string literal (StringData::owned_ptr). Two text
    /// strategies:
    ///
    ///  - SOURCE-BACKED run: every token's source bytes match its canonical
    ///    spelling and offsets are monotonic, so the text is the exact source
    ///    slice, preserving whitespace/punctuation, and `body` is additionally
    ///    populated so unstringify! can re-lex it.
    ///  - SYNTHESIZED/discontiguous run (tokens from paste!, unique_id!,
    ///    spliced defaults, ...): canonical spellings joined with single
    ///    spaces. `body` stays invalid.
    priv fn _builtin_stringify(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>) {
        var *out = @create TokenBuffer<512>()

        if !invoke->has_args || invoke->arg_toks.size() == 0 {
            self._builtin_report(
                invoke->range,
                "builtin 'stringify!()' requires at least one token",
                DiagID::R009E,
            )

            return out
        }

        var *first = &invoke->arg_toks[0]
        var *last  = &invoke->arg_toks[invoke->arg_toks.size() - 1]

        // A synthesized token carries a range pointing at whatever produced it,
        // not at its own spelling; source bytes != canonical spelling exposes
        // that. Monotonicity rejects reordered/duplicated splices.
        var source_backed = first->range.start.id <= last->range.end.id
        if source_backed {
            for var i: usize = 0; i < invoke->arg_toks.size(); ++i {
                var *t = &invoke->arg_toks[i]
                if i > 0 && t->range.start.id < invoke->arg_toks[i - 1].range.end.id {
                    source_backed = false
                    break
                }

                // A lexed string literal's source bytes ARE its spelling, a
                // chain's included (its range covers every segment);
                // TokenText rebuilds only `"<head body>"`, which no prefixed
                // or joined literal matches. Only a synthesized one (owned
                // text: file!, a nested stringify!) is not source.
                if t->kind == TokenKind::LitString && self._lexed_string(*t) {
                    continue
                }

                if self._sm->get_text(t->range) != TokenText::spelling(
                    *t,
                    self._tcm,
                ) {
                    source_backed = false
                    break
                }
            }
        }

        // A prefixed string's token range starts at its quote (the prefix
        // is the StringData's own token), so the slice starts at the prefix
        // when the first argument has one, or `stringify!(r"a" y)` would lose the
        // `r`. A later argument's prefix is inside the slice anyway.
        var head = first->range.start
        if source_backed && first->kind == TokenKind::LitString && self._lexed_string(*first) {
            var        *ftbl? = self._tcm->get_imm_table_for_token(*first)
            var unsafe *fd    = unwrap!(ftbl)->get<Immediate::StringData>(first->imm)
            if fd->prefix.range.is_valid() && fd->prefix.range.start.id < head.id {
                head = fd->prefix.range.start
            }
        }

        var text = string()
        if source_backed {
            text = self._sm->get_text(
                SourceRange::from_bounds(head, last->range.end),
            )
        } else {
            for var i: usize = 0; i < invoke->arg_toks.size(); ++i {
                if i > 0 {
                    text += " "
                }

                text += self._builtin_token_text(&invoke->arg_toks[i])
            }
        }

        var tok = Token()
        tok.kind  = TokenKind::LitString
        tok.range = invoke->range
        tok.imm   = self._imm->intern_string_copy(text)

        if source_backed {
            // also range-backed: lets unstringify! re-lex without owned-text
            // lexing support
            var unsafe *data = self._imm->get<Immediate::StringData>(tok.imm)
            data->body = SourceRange::from_bounds(head, last->range.end)
        }

        out->append(tok)
        return out
    }

    priv fn _builtin_unstringify(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>) {
        var *out = @create TokenBuffer<512>()
        var args = self._parse_expanded_builtin_arguments(invoke)
        finally {
            self._free_args(args)
        }

        if args.size() != 1 || args[0]->size() != 1 {
            self._builtin_report(
                invoke->range,
                "builtin 'unstringify!()' requires exactly one string literal",
                DiagID::R009E,
            )

            return out
        }

        var *str_tok = args[0]->get(0)

        if str_tok->kind != TokenKind::LitString {
            self._builtin_report(
                str_tok->range,
                "builtin 'unstringify!()' argument must be a string literal",
                DiagID::R009E,
            )

            return out
        }

        if is_null_addr(self._lexer) {
            self._builtin_report(
                str_tok->range,
                "builtin 'unstringify!()': no lexer is available for range re-lexing",
                DiagID::R009E,
            )

            return out
        }

        var unsafe *data = self._imm->get<Immediate::StringData>(str_tok->imm)
        if data == &null {
            self._builtin_report(
                str_tok->range,
                "builtin 'unstringify!()': string literal has no backing data",
                DiagID::R009E,
            )

            return out
        }

        var body = data->body
        if body.start.id >= body.end.id {
            // no source backing: owned-only text (synthesized via stringify!
            // on synthesized tokens, or file!) cannot be re-lexed until the
            // lexer can run over table-owned bytes (load_virtual plumbing).
            if data->has_owned_text() {
                self._builtin_report(
                    str_tok->range,
                    "builtin 'unstringify!()': re-lexing a compiler-synthesized string is not supported yet",
                    DiagID::R009E,
                )
            }

            return out // empty string body, nothing to re-lex
        }

        // the string's body may live in a different file than the one this
        // preprocessor's lexer has loaded (imported macro); re-lexing would
        // read the wrong buffer's bytes.
        if self._sm->get_fid(body) != self._fid {
            self._builtin_report(
                str_tok->range,
                "builtin 'unstringify!()': string content originates in another file; cross-file re-lexing is not supported yet",
                DiagID::R009E,
            )

            return out
        }

        // SourceLocation ids are GLOBAL (file_base + offset); the lexer cursor
        // is FILE-LOCAL. Convert before slicing passing raw ids re-lexes from
        // the wrong bytes for any nonzero file base.
        var start_off = self._sm->get_offset(body.start)
        var body_len  = ((body.end.id - body.start.id) as usize)

        var *lexed = self._lexer->lex_slice<512>(
            start_off as u32,
            ((start_off + body_len) as u32)
        )

        if is_null_addr(lexed) {
            self._builtin_report(
                str_tok->range,
                "builtin 'unstringify!()': could not re-lex string content",
                DiagID::R009E,
            )

            return out
        }

        finally {
            if !is_null_addr(lexed) {
                @destroy lexed
            }
        }

        for var i: usize = 0; i < lexed->size(); ++i {
            var *tok = lexed->get(i)
            if tok->kind == TokenKind::TkEof {
                continue
            }

            if tok->kind == TokenKind::TkError {
                self._builtin_report(
                    str_tok->range,
                    "builtin 'unstringify!()': lexical error in string content",
                    DiagID::R009E,
                )

                continue
            }

            out->append(*tok)
        }

        return out
    }

    //  Macro visibility builtins

    priv fn _builtin_defined(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>) {
        var *out       = @create TokenBuffer<512>()
        var found: u64 = 0
        var args       = self._parse_builtin_arguments(invoke)
        finally {
            self._free_args(args)
        }

        if args.size() == 1 && args[0]->size() == 1 {
            var *name_tok = args[0]->get(0)

            if name_tok->kind == TokenKind::LitIdentifier {
                var raw_name = *name_tok
                var name_sym = self._sym->intern(
                    self._builtin_token_text(name_tok),
                )

                var probe = Self::InvocationInfo()
                probe.name         = *name_tok
                probe.name_sym     = name_sym
                probe.is_qualified = false
                probe.has_args     = false
                probe.range        = name_tok->range
                probe.found        = true

                if self._names_macro(probe) {
                    found = 1
                } else {
                    // Not a Kairo macro: it may be clang's (predefined, or
                    // from an ffi header), which only Sema can ask, after
                    // the headers are built. Passed on as written for the
                    // parser's DefinedExpr (Compiler/Spec/Eval.md#defined).
                    self._defined_raw.insert(
                        invoke->name.range.start.raw() as u64,
                    )

                    out->append(invoke->name)
                    out->append(
                        self._punct(TokenKind::OpExclaim, invoke->name.range),
                    )

                    out->append(
                        self._punct(TokenKind::OpLParen, invoke->name.range),
                    )

                    out->append(raw_name)
                    out->append(
                        self._punct(TokenKind::OpRParen, invoke->name.range),
                    )

                    return out
                }
            }
        }

        // A condition: `true` / `false`, not 1 / 0 (Compiler/Spec/Eval.md#defined).
        var b = Token()
        b.kind  = if (found == (1 as u64)) => (TokenKind::KwTrue) else => TokenKind::KwFalse
        b.range = invoke->name.range
        out->append(b)

        return out
    }

    //  Deferred/sentinel builtins

    /// One `TkMacroExpand` token (an `embed_str!` slot is a `LitString`)
    /// at the invocation's name, its imm the `sentinel` the parser lowers.
    priv fn _builtin_sentinel(self,
                              invoke:   *Self::InvocationInfo,
                              kind:     TokenKind,
                              sentinel: MacroSentinel) -> *(TokenBuffer<512>) {
        var *out = @create TokenBuffer<512>()

        var tok = Token()
        tok.kind  = kind
        tok.range = invoke->name.range
        tok.imm   = (sentinel as u32)

        out->append(tok)
        return out
    }

    /// `crash!`, `todo!`, `unreachable!` and `unreachable_unchecked!`: the
    /// sentinel, then `(` the invocation's raw arguments `)`, always (a bare
    /// `todo!` too), so the parser reads the sentinel as a callee and the
    /// rest as an ordinary call. The splice is rescanned, so a macro inside
    /// the message expands. `takes_message` false: any argument is R009E and
    /// none is passed on. With no message written, a non-empty
    /// `default_message` becomes `"<default_message> (file:line:col)"` of the
    /// macro name, a literal built here so the crash formats nothing at run
    /// time; an empty one passes no argument (`crash!()` prints nothing).
    priv fn _builtin_crash_sentinel(self,
                                    invoke:                *Self::InvocationInfo,
                                    sentinel:              MacroSentinel,
                                    takes_message:         bool,
                                    const default_message: string) -> *(TokenBuffer<512>) {
        var *out = self._builtin_sentinel(
            invoke,
            TokenKind::TkMacroExpand,
            sentinel,
        )

        var pass_args = invoke->arg_toks.size() > 0
        if pass_args && !takes_message {
            var nm = self._sym_name(invoke->name_sym)
            var b = self._diag->report(
                DiagCode(DiagID::R009E),
                invoke->range.start,
                f"builtin '{nm}!' takes no arguments",
            )

            b.first(invoke->range)

            // only a call written in this file: one spliced from a macro body
            // has its range in the body, where the edit would hit every use
            if !invoke->origin_site.is_valid() && !invoke->is_qualified {
                b.fix(invoke->range, f"{nm}!()", "remove the arguments")
            }

            b.emit()
            pass_args = false
        }

        out->append(self._punct(TokenKind::OpLParen, invoke->range))
        if pass_args {
            for var i: usize = 0; i < invoke->arg_toks.size(); ++i {
                out->append(invoke->arg_toks[i])
            }
        } else if takes_message && !default_message.is_empty() {
            var at = invoke->name.range
            out->append(
                self._string_token(
                    f"{default_message} ({self._sm->program_location(at.start)})",
                    at,
                ),
            )
        }

        out->append(self._punct(TokenKind::OpRParen, invoke->range))
        return out
    }

    /// `unique_id!` / `unique_id!(tag)`
    ///
    /// TokenSource must expose the serial of the currently active splice frame.
    /// A source location is not a valid substitute because the same source token
    /// can be duplicated and expanded more than once.
    priv fn _builtin_unique_id(self, invoke: *Self::InvocationInfo) -> *(TokenBuffer<512>) {
        var *out         = @create TokenBuffer<512>()
        var range        = invoke->name.range
        var tag:  string = ""

        if invoke->has_args {
            var args = self._parse_builtin_arguments(invoke)
            finally {
                self._free_args(args)
            }

            var valid = args.size() == 1
                && args[0]->size() == 1
                && args[0]->get(0)->kind == TokenKind::LitIdentifier

            if !valid {
                self._builtin_report(
                    invoke->range,
                    "builtin 'unique_id!()' takes at most one identifier tag, e.g. unique_id!(guard)",
                    DiagID::R009E,
                )

                return out
            }

            tag = self._builtin_token_text(args[0]->get(0))
        }

        var serial = self._src->current_expansion_serial()

        // Tagged inside a macro expansion: stable for this dynamic expansion
        // instance and this tag.
        if !tag.is_empty() && serial != 0 {
            var key = f"{serial}:{tag}"
            var it  = self._unique_tag_cache.find(kairo::sref(key))

            if it != self._unique_tag_cache.end() {
                var tok = Token()
                tok.kind  = TokenKind::LitIdentifier
                tok.range = range
                tok.imm   = it->second

                out->append(tok)
                return out
            }

            self._unique_counter += 1

            var tok = self.make_ident_token(
                LowerTargets::unique_ident(tag, self._fid, self._unique_counter),
                range,
            )

            self._unique_tag_cache.try_emplace(kairo::sref(key), tok.imm) // a miss above: never an overwrite
            out->append(tok)
            return out
        }

        // Untagged, or tagged at the top level: fresh on every invocation.
        self._unique_counter += 1

        out->append(
            self.make_ident_token(
                LowerTargets::unique_ident(tag, self._fid, self._unique_counter),
                range,
            ),
        )

        return out
    }

    //  Diagnostic builtins

    priv fn _builtin_diag(self,
                          invoke: *Self::InvocationInfo,
                          level:  DiagSeverity) -> *(TokenBuffer<512>) {
        var *out = @create TokenBuffer<512>()
        var args = self._parse_builtin_arguments(invoke)
        finally {
            self._free_args(args)
        }

        if args.size() == 0 {
            return out
        }

        var message = string()
        var value   = string()

        for var i: usize = 0; i < args[0]->size(); ++i {
            message += self._builtin_token_text(args[0]->get(i))
            value += TokenText::value(*args[0]->get(i), self._tcm)
        }

        var code =      if (level == DiagSeverity::Error) => (DiagID::R010E)
                   else if (level == DiagSeverity::Warning) => (DiagID::R010W)
                   else => DiagID::R010N

        // In a branch only Sema decides, the diagnostic belongs to the
        // branch: Sema reports it if the branch is kept.
        if self._undecided() && !is_null_addr(self._tu) {
            self._defer_to_sema(invoke, code, message, value)
            return out
        }

        self._report_expand_err(
            code,
            invoke,
            message,
            "diagnostic emitted from this macro body",
        )

        return out
    }

    //  Resolution

    priv fn _resolve(self, const inv: Self::InvocationInfo) -> *MacroEntry? {
        var rivals: [*MacroEntry]
        return self._resolve_tiers(inv, &rivals)
    }

    /// _resolve, and the distinct macros the wildcard tier offered when that
    /// tier answered: two or more there make the use ambiguous (R016E, at
    /// the use only), while one entity re-exported along two paths is one.
    priv fn _resolve_tiers(self,
                           const inv:     Self::InvocationInfo,
                           @inout rivals: [*MacroEntry]) -> *MacroEntry? {
        if inv.is_qualified {
            // The rule Sema uses for a qualified name (Compiler/Spec/NameResolution.md#name-resolution N,
            // T "Heads"): the HEAD is looked up in the scopes that LEXICALLY
            // enclose the use: this file's own module blocks, innermost
            // first, then the file's scope, and only then through what the
            // file imported. So the path is tried relative to each scope
            // from the current one down to the file's own module path, and
            // only for macros THIS file registered (find_same_fid): a file
            // at `a::b` with `module std { macro m!() }` registers `m` under
            // [a, b, std], and `std::m!()` there must find it, imported or
            // not. Shorter prefixes are not enclosing scopes:
            // the parent module's other files are not lexically around this
            // one, and Sema does not see their decls without an import,
            // and neither is a macro another file registered under a
            // relative path: `c::m!()` in L/b.k, which imports library `c`,
            // must expand the library's macro, not one L/module.k declares
            // in its own `module c { }` (as Sema binds `c::g()`
            // in the same file to the library). Then the path as written,
            // then an import alias.
            var *cur = self._tracker->current_scope()
            var base = self._tracker->file_base()->segments.size()
            for var k: usize = cur->segments.size(); k > 0 && k >= base; --k {
                var rel = ModulePath()
                for var j: usize = 0; j < k; ++j {
                    rel.segments.push(cur->segments[j])
                }

                for seg in inv.qualified.segments {
                    rel.segments.push(seg)
                }

                var *r? = self._macros->find_same_fid(
                    rel,
                    inv.name_sym,
                    self._fid,
                )

                if r != &null {
                    return r
                }
            }

            // exact scope
            var *e? = self._macros->find(inv.qualified, inv.name_sym, self._fid)

            if e != &null {
                return e
            }

            // alias head: module_aliases[first] + rest
            if inv.qualified.segments.size() > 0 {
                var head = inv.qualified.segments[0].name
                var ait  = self._imports->module_aliases.find(head as u64)
                if ait != self._imports->module_aliases.end() {
                    var scope = ait->second.copy()
                    for var k: usize = 1; k < inv.qualified.segments.size(); ++k {
                        scope.segments.push(inv.qualified.segments[k])
                    }

                    return self._macros->find(scope, inv.name_sym, self._fid)
                }
            }

            return &null // qualified NEVER falls back to unqualified
        }

        // unqualified: the open blocks, innermost first -> current scope
        // chain (same-fid, order irrelevant under the two-phase-free single
        // walk since defs before this point are the only ones registered)
        // -> named imports -> wildcards -> global
        var *bm? = self._block_macro(inv.name_sym)
        if bm != &null {
            return bm
        }

        var *scope = self._tracker->current_scope()
        var *e? = self._macros->find_same_fid(*scope, inv.name_sym, self._fid)

        if e != &null {
            return e
        }

        var nit = self._imports->named.find(inv.name_sym as u64)
        if nit != self._imports->named.end() {
            return nit->second
        }

        for *wscope in self._imports->wildcards {
            var *w? = self._macros->find(*wscope, inv.name_sym, self._fid)
            if w == &null {
                continue
            }

            var dup = false
            for var i: usize = 0; i < rivals.size(); ++i {
                if rivals[i] == w {
                    dup = true
                    break
                }
            }

            if !dup {
                rivals.push(unwrap!(w))
            }
        }

        if rivals.size() > 0 {
            return rivals[0]
        }

        // the prelude's own `import builtin::*`, last of the imports
        if self._has_prelude {
            var *pm? = self._macros->find(
                self._prelude,
                inv.name_sym,
                self._fid,
            )

            if pm != &null {
                return pm
            }
        }

        // global scope (empty ModulePath)
        return self._macros->find(ModulePath(), inv.name_sym, self._fid)
    }

    /// R016E at a use of a macro two wildcard imports each bring, one note
    /// R016N per macro. The imports themselves are fine: only a use picks.
    priv fn _report_ambiguous_macro(self, inv: *Self::InvocationInfo, const rivals: [*MacroEntry]) {
        var nm      = self._sym_name(inv->name_sym)
        var message = f"ambiguous import: macro '{nm}!' is brought by more than one wildcard import"
        // In a branch only Sema decides, the use is an error only if the
        // branch is kept: Sema reports it then, without the notes.
        if self._undecided() && !is_null_addr(self._tu) {
            self._defer_to_sema(inv, DiagID::R016E, message)
            return
        }

        var site = self._inv_site(inv)
        var b    = self._diag->report(DiagID::R016E, site.start, message.copy())

        b.first(site)
        for var i: usize = 0; i < rivals.size(); ++i {
            var *d = rivals[i]->decl
            b.note(
                DiagCode(DiagID::R016N),
                d->range.start,
                f"'{nm}!' could be the macro declared here",
            )->child_first(d->range)
        }

        b.emit()
    }

    /// The macro `name` of an open block, innermost first, or null.
    priv fn _block_macro(self, name: SymbolID) -> *MacroEntry? {
        var i = self._block_macros.size()
        while i > 0 {
            i -= 1
            if self._block_macros[i].entry->name_sym == name {
                return self._block_macros[i].entry
            }
        }

        return &null
    }

    priv fn _sym_name(self, id: SymbolID) -> string {
        var unsafe *p = self._sym->resolve(id)
        return if (p == &null) => ("<unknown>") else => p->copy()
    }

    priv fn _recover_to_terminator(self) {
        while !self._src->at_eof() {
            var k = self._src->peek(0).kind
            if k == TokenKind::OpSemicolon || k == TokenKind::TkNewLine {
                self._src->next()
                return
            }

            self._src->next()
        }
    }

    //  Finalize

    /// Each C macro use this walk made, once the walk knows whether the file
    /// imports a C or C++ header. With one, every entry stays Pending for
    /// Sema's resolve stage, and an undecided branch's R013E filed for it is
    /// withdrawn. With none, the name is an unknown macro: Poisoned (the
    /// parser recovers silently at the marker) and R013E, in source order,
    /// unless its undecided branch already filed the R013E for Sema.
    priv fn _decide_foreign_uses(self) {
        if self._ffi_headers.size() > 0 {
            self._withdraw_foreign_deferred()
            return
        }

        var *uses = &self._tu->foreign_macro_uses
        for var i: usize = self._foreign_base; i < uses->size(); ++i {
            var *u = uses->get(i)
            u->state = ForeignMacroState::Poisoned
            if self._foreign_open[i - self._foreign_base] {
                continue
            }

            var b = self._diag->report(
                DiagID::R013E,
                u->site.start,
                unknown_macro_message(u->name),
            )

            label_unknown_macro(&b, u->site, u->written)
            b.emit()
        }
    }

    /// Removes the R013Es _foreign_use filed for Sema (their indices in
    /// deferred_macro_errors, ascending, are _foreign_deferred) and keeps
    /// every other entry in its order, which is the order EvalIfFolding
    /// reports them in.
    priv fn _withdraw_foreign_deferred(self) {
        if self._foreign_deferred.size() == 0 {
            return
        }

        var *late       = &self._tu->deferred_macro_errors
        var w:    usize = self._foreign_deferred[0]
        var k:    usize = 0
        for var r: usize = w; r < late->size(); ++r {
            if k < self._foreign_deferred.size() && self._foreign_deferred[k] == r {
                ++k
                continue
            }

            if w != r {
                *late->get(w) = std::move(*late->get(r))
            }

            ++w
        }

        while late->size() > w {
            late->pop()
        }
    }

    /// The string of a `@set_file_target("...")` that opens the file, where
    /// only comments and blank lines precede it, read before the walk
    /// takes a token; "" when the file does not open with one. A line
    /// anywhere else is the parser's error, and its imports are read at
    /// the compile line's level.
    priv fn _file_line(self) -> string {
        var at: usize = 0
        while self._src->peek(at).kind == TokenKind::TkNewLine {
            at += 1
        }

        if self._src->peek(at).kind != TokenKind::OpAt
            || self._src->peek(at + 1).kind != TokenKind::LitIdentifier
            || TokenText::spelling(
                self._src->peek(at + 1),
                self._tcm,
            ) != LangAttrs::set_file_target()
            || self._src->peek(at + 2).kind != TokenKind::OpLParen
            || self._src->peek(at + 3).kind != TokenKind::LitString
            || self._src->peek(at + 4).kind != TokenKind::OpRParen {
            return ""
        }

        return HeaderSet::unquote(
            TokenText::spelling(self._src->peek(at + 3), self._tcm),
        )
    }

    priv fn _finalize(self) {
        // Before close_stream: the parser reads each marker's entry state,
        // and the stream is the parser's from the moment it is closed.
        self._decide_foreign_uses()

        // hand the produced buffer to the TCM as this fid's tokens.
        self._tcm->close_stream(self._fid, unwrap!(self._out))
        self._out = &null // ownership transferred to the slot
        // splice buffers stay owned here until the `op finally` runs: their tokens were
        // copied into _out via wrap/append, so freeing them post-handoff is safe.

        // One clang parse per distinct ordered header list; another file
        // importing the same headers in the same order shares the set. The
        // quoted-include directory is THIS file's, as for a .cpp beside it.
        if self._headers != &null && self._ffi_headers.size() > 0 {
            var unsafe *hs = self._headers->request(
                self._ffi_headers,
                self._ffi_c.copy(),
                self._ffi_guards,
                self._ffi_locs.copy(),
                self._sm->get_file_dir(self._fid).full_path(),
                self._line,
            )

            self._tu->header_set = unsafe (hs as unsafe *void)
        }
    }
}
