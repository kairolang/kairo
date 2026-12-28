/// --- The Kairo Project -------------------- Driver/CompilerInstance.k --- ///
///
///   Driver Layer 2 shared resource owner and pipeline dispatcher.
///
///   This file holds the class: its fields, construction and destruction,
///   accessors, initialize() and execute(). The rest of its methods are
///   `extend CompilerInstance` blocks, one file per concern, reaching the
///   fields as `prot` (Driver/module.k makes Driver/ one module):
///     CompilerSetup.k   target/sysroot selection, backend config, invocation
///     CompilerInfo.k    --help, --version, --explain, --print-*
///     CompilerGraph.k   input order, included .k discovery, incremental API
///     CompilerNative.k  the runtime and C/C++ inputs through clang
///     CompilerCache.k   runtime object cache, the Kairo library (--kairo-lib)
///     CompilerLink.k    output planning and the link
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///
///
///   Three-layer driver map
///   ----------------------
///   Layer 1  CompilerInvocation   Strongly-typed options         (Options::*)
///   Layer 2  CompilerInstance     Shared resource hub            (this file)
///   Layer 3  FrontendAction       Per-file pipeline executor     (Driver/FrontendAction.k)
///
///   Ownership
///   ---------
///   Resources are constructed in dependency order and destroyed in reverse.
///   No resource is accessed after its destructor runs.
///
///   Constructed here:
///     ThreadPool, VirtualFileManager, DiagEngine, SourceManager,
///     TokenCacheManager, PrettyDiagConsumer, BasicDiagConsumer, Command
///
///   Constructed in execute():
///     ImportResolver - needs cwd and invocation paths; short-lived per call.
///     FrontendAction - one per input file; heap-allocated for future async dispatch.
///
///   CLI integration
///   ---------------
///   _apply_invocation() maps every invocation field that has a live subsystem
///   setter. Fields without a live subsystem are stored in the invocation for
///   when those subsystems are implemented.
///
///   Thread count
///   ------------
///   ThreadPool is constructed after CLI parsing so thread_count from invocation
///   can be applied at construction time.
///
///   Async upgrade path (FrontendAction)
///   -------------------------------------
///   Phase 1 (current): Load and lex touch shared SM/TCM and run on the driver
///   thread. Subsequent stages (preprocess -> codegen) are per-file and will be
///   dispatchable to the pool once SM/TCM are read-only from that point forward.
///   The execute() loop below is where pool enqueueing will be inserted.
///
///   Driver Layer 3 FrontendAction
///   ===============================
///
///   FrontendAction owns the compilation pipeline for a single source file.
///   CompilerInstance constructs one per input file and calls run(), which
///   advances the file through every requested stage in order:
///
///     Load -> Lex -> Preprocess -> Parse -> Sema -> Codegen
///
///   Each stage is gated by FrontendOptions. A stop-at flag (stops_at_preprocess,
///   stops_at_parse, stops_at_sema) causes run() to mark the TU Done and return
///   without running later stages. A stage returning false halts the pipeline
///   and marks the TU Failed. A fatal diagnostic additionally sets
///   BatchResult::aborted, causing execute() to skip remaining input files.
///
///   Post-stage dump flags (print_tokens, print_macros, print_imports, print_ast,
///   print_cg, print_bcir) are checked at each stage boundary and are orthogonal
///   to the stop-at flags they do not halt the pipeline.
///
///   Clang-style layer map
///   ----------------------
///     Layer 1  CompilerInvocation   Strongly-typed options     (Options::*)
///     Layer 2  CompilerInstance     Shared resource hub        (Driver::CompilerInstance)
///     Layer 3  FrontendAction       Per-file pipeline executor (this file)
///
///   Ownership
///   ----------
///     Borrows (non-owning, valid for the lifetime of CompilerInstance::execute):
///       CompilerInstance  - DiagEngine, SourceManager, TCM, ThreadPool, invocation
///       ImportResolver    - fully indexed before the first action is dispatched
///
///     Owns:
///       PreProcessor      - allocated at _preprocess(), freed by the destructor.
///                           Kept alive after preprocessing so _dump_macros() and
///                           _dump_imports() can access it.
///
///   Sync-free design
///   -----------------
///     FrontendAction contains no mutexes, atomics, or condition variables.
///
///   Async-ready path (future)
///   --------------------------
///     Phase 1 - Load and lex write to shared SM and TCM; they must run on the
///     driver thread.
///
///     Phase 2 - Preprocess through codegen read SM/TCM and own all mutable
///     state privately. Once SM/TCM are read-only from that point forward, each
///     FrontendAction can be handed to the ThreadPool after Phase 1 completes.
///     DiagEngine writes will be replaced by a per-action capture + merge step.
///

ffi "c" import "string.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "llvm/Object/ObjectFile.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/Support/Path.h"
ffi "c++" import "llvm/TargetParser/Host.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "llvm/Support/Threading.h"
ffi "c++" import "llvm/Support/xxhash.h"
ffi "c++" import "llvm/Support/Process.h"
ffi "c++" import "llvm/ADT/StringExtras.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "llvm/MC/TargetRegistry.h"
ffi "c++" import "llvm/MC/MCSubtargetInfo.h"
ffi "c++" import "llvm/Support/TargetSelect.h"
ffi "c++" import "llvm/Target/TargetMachine.h"
ffi "c++" import "llvm/Target/TargetOptions.h"
ffi "c++" import "llvm/Support/CodeGen.h"
ffi "c++" import "llvm/ADT/APFloat.h"
ffi "c++" import "llvm/ADT/IntrusiveRefCntPtr.h"
ffi "c++" import "clang/Basic/Diagnostic.h"
ffi "c++" import "clang/Basic/DiagnosticIDs.h"
ffi "c++" import "clang/Basic/DiagnosticOptions.h"
ffi "c++" import "clang/Basic/TargetInfo.h"
ffi "c++" import "clang/Basic/TargetOptions.h"
ffi "c++" import "clang/Frontend/FrontendActions.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Shims.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "vector"
ffi "c++" import "memory"
ffi "c++" import "string"
ffi "c++" import "utility"
ffi "c++" import "algorithm"
ffi "c++" import "optional"
ffi "c++" import "chrono"
ffi "c++" import "system_error"
ffi "c++" import "set"
ffi "c++" import "atomic"
ffi "c++" import "thread"

import API::EnvNames::{
    EnvNames,
    no_cache,
}
import API::FS::LinkFS
import API::Link::NamedFiles
import API::LinkABI::{
    InputFacts,
    InputNames,
}
import AST::Context::GlobalDisambigTable::GlobalDisambigTable
import AST::DeclFacts::PackSetOrder
import AST::Printer::UnsafeUses::UnsafeUses
import Command::Command::Command
import Command::FlagRegistry::register_kairo_flags
import Config::Diagnostic::renders_through_basic
import Config::Frontend::PrintUnsafe
import Config::Invocation::CompilerInvocation
import Config::LibraryRoots::library_roots
import Config::ResourceLayout::ResourceLayout
import Config::Target::TargetOptions
import Diagnostic::BasicConsumer::BasicDiagConsumer
import Diagnostic::Code::DiagCode
import Diagnostic::Diagnostic::Diagnostic
import Diagnostic::Engine::DiagEngine
import Diagnostic::PrettyConsumer::PrettyDiagConsumer
import Diagnostic::Registry::DiagID
import Driver::BatchResult::BatchResult
import Driver::CompilerCache
import Driver::CompilerGraph
import Driver::CompilerInfo
import Driver::CompilerLink
import Driver::CompilerNative
import Driver::CompilerRecovery
import Driver::CompilerSetup
import Driver::FrontendAction::FrontendAction
import Driver::InputKinds::{
    InputClass,
    InputKind,
}
import Driver::InputSet::{
    InputsRead,
    SourceRead,
}
import Driver::KairoIncludes::DriverIncludeSource
import Driver::ModuleRecords::ModuleRecords
import Driver::Progress::progress_finish
import Driver::TUResult::TUResult
import Driver::TUStage::TUStage
import Interop::Clang::BuiltinsSet::BuiltinsSet
import Interop::Clang::ClangBackend::{
    CLANG_STARTUP_GROUP,
    ClangBackend,
}
import Interop::Clang::ClangJobs::ClangJobs
import Interop::Clang::HeaderSet::{
    CODEGEN_PCH_GROUP,
    HEADER_BUILD_GROUP,
}
import Interop::Clang::HeaderSetCache::HeaderSetCache
import Lexer::LineMarks::read_line_marks
import Location::SourceLocation::SourceLocation
import Location::SourceManager::SourceManager
import Native::ObjCache::objcache_hash128_bytes
import Native::TimeReport::TimeReport
import Optimize::PassRegistry::{
    kairo_pass_known,
    kairo_pass_names,
}
import Preprocessor::Preprocessor::PreProcessor
import Preprocessor::WaveExecutor::WaveExecutor
import Resolution::ImportProbe::ImportResolver
import Resolution::ModulePath::ModulePath
import Sema::Foreign::BuiltinImport::BuiltinImport
import Sema::Foreign::ForeignInstantiate::ForeignInstantiate
import Sema::Foreign::ForeignRegistry::ForeignRegistry
import Sema::Foreign::HeaderIndex::HeaderIndex
import Sema::Incremental::Plan::{
    IncrPlan,
    PlanModule,
    incr_plan,
    incr_plan_same_graph,
    incr_plan_verify,
}
import Sema::Type::PanicSets::PanicTypeIds
import Support::ExitCodes::EXIT_FAILURE
import Support::FileIO::Path::Path
import Support::FileIO::VirtualFileManager::VirtualFileManager
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Support::TimeReport::{
    TimeRegion,
    time_set_pool_size,
}
import Sysroot::Cache::SysLock
import Threading::ThreadPool::ThreadPool
import Token::IdentifierToken::IdentifierToken
import Token::TokenCacheManager::TokenCacheManager
import std
import std::c_char
import std::io

/// Shared resource hub for a single compilation.
///
/// Owns all subsystems and drives `FrontendAction` execution via
/// `execute()`. Destruction releases all resources in reverse-dependency
/// order.
///
/// Built either from argv (the driver's path) or from a `CompilerInvocation`
/// the caller filled in (the tooling path). The invocation is an INPUT, not an
/// output of construction: argv parsing lives in
/// `CompilerInvocation::from_args`, and the argv constructor is a caller of
/// it. Same split as clang's CreateFromArgs / setInvocation.
pub class CompilerInstance {
    /// # Owned resources
    ///   Listed in construction order; destroyed in reverse. Each starts
    ///   null: a run that answers early (--explain, --print-dirs) never
    ///   builds the batch-scoped ones, and the destructor frees whatever is
    ///   not null.

    prot var _pool:     *ThreadPool          = unset_ptr<ThreadPool>()
    priv var _vfm:      *VirtualFileManager  = unset_ptr<VirtualFileManager>()
    prot var _diag:     *DiagEngine          = unset_ptr<DiagEngine>()
    prot var _sm:       *SourceManager       = unset_ptr<SourceManager>()
    prot var _tcm:      *TokenCacheManager   = unset_ptr<TokenCacheManager>()
    prot var _pretty:   *PrettyDiagConsumer  = unset_ptr<PrettyDiagConsumer>()
    prot var _basic:    *BasicDiagConsumer   = unset_ptr<BasicDiagConsumer>()
    prot var _cmd:      *Command?            = null
    prot var _pp:       *PreProcessor?       = null
    prot var _imp:      *ImportResolver?     = null
    prot var _g_scope:  *GlobalDisambigTable = unset_ptr<GlobalDisambigTable>()
    prot var _backend:  *ClangBackend?       = null ///< shared clang backend; owned
    priv var _headers:  *HeaderSetCache?     = null ///< phase-A C++ header parses; owned, destroyed BEFORE _backend
    priv var _hindex:   *HeaderIndex?        = null ///< header set -> Kairo TUs; owned
    priv var _freg:     *ForeignRegistry?    = null ///< USR -> imported decl, build-wide; owned
    priv var _finst:    *ForeignInstantiate? = null ///< fills instances of imported templates from clang; owned
    priv var _ptids:    unsafe *PanicTypeIds = &null ///< the Panic set order every type formation applies (Compiler/Spec/Panic.md#canonical-sets); owned.
    priv var _builtins: *BuiltinImport?      = null ///< clang builtins as foreign decls, build-wide; owned
    /// P008W message/note pairs from _discover_roots and _check_sysroot,
    /// reported by initialize() (_report_root_warnings).
    prot var _root_warnings: [string]
    prot var _link_out:      string   = "" ///< executable/library path; "" = this run does not link
    /// The link echoes lld's stderr as lld wrote it (LinkJob::verbatim_stderr):
    /// kcc's link of linker words alone, which build systems probe.
    prot var _link_verbatim: bool = false
    prot var _is_kcc:        bool = false ///< built from kcc's words
    /// The command line as given (argv, or kcc's words): incremental
    /// Sema keys the whole of it (Driver/ModuleRecords.k). Empty for an
    /// instance built from an invocation, which then never records.
    pub var incr_words: [string]
    /// Incremental Sema, phase 2: the records this run checks and writes.
    /// The FrontendAction adds its modules and object keys.
    pub var incr: ModuleRecords
    /// Every file of every header set, for inputs_read. The FrontendAction
    /// lists them when `incr` is on and for a live check, whose re-checks in
    /// place never change a header set.
    pub var header_inputs: [string]
    /// --print-unsafe's list, gathered TU by TU and printed by execute()
    pub var unsafe_uses: UnsafeUses
    /// Contexts taken out of the table and kept: those a live check
    /// replaced when it re-checked their files (detach_for_refresh), and
    /// those release() could not free because the build-wide stores may
    /// name their declarations. Kept until release_retired.
    pub var retired: [unsafe *void]
    /// The owner's word that the instance is destroyed next (LiveCheck's
    /// drop, OwnedUnit's): a release from here on frees a tree outright,
    /// because the stores that name it are read by nothing again.
    pub var  ending:   bool   = false
    prot var _obj_dir: string = ""    ///< where objects go; always set by _plan_outputs
    prot var _obj_tmp: bool   = false ///< _obj_dir is a temp dir this run owns and removes
    /// Under --cache-dir, this run's own directory inside it: runs that share
    /// the directory write modules of one name to one path there, so a file is
    /// written here and moved to its place under _obj_lock (_keep). "" without
    /// --cache-dir.
    prot var _run_dir:   string   = ""
    prot var _obj_lock:  SysLock ///< of the shared object directory: from the move to the end of the link
    prot var _obj_held:  bool     = false ///< _obj_lock is held
    prot var _kept:      [string] ///< the private names _keep moved
    priv var _stdin_dir: string   = "" ///< holds stdin.k, the staged `-x kairo -` input; removed at the end
    /// A run that does not link and has no --cache-dir leaves only the objects
    /// of the files the command line names (_plan_outputs); the others go to
    /// spill_dir(), made at first use and removed when execute ends.
    prot var _scratch_ok: bool   = false
    prot var _scratch:    string = ""
    /// A linking run whose --emit lists more than the object: the entry
    /// TUs' outputs are the user's, so they go beside the executable rather
    /// than into a temp _obj_dir (emit_beside).
    prot var _emit_beside:   bool     = false
    prot var _obj_listed:    bool     = true ///< --emit named obj itself (an _emit_beside run forces it on)
    prot var _kairo_inputs:  usize    = 0 ///< Kairo (non-native, non-linker) inputs; set by _plan_outputs
    prot var _root_files:    [string] ///< full path of each Kairo input (_claim_input_identities)
    prot var _source_inputs: usize    = 0 ///< C/C++/ObjC/IR inputs clang compiles; set by _plan_outputs
    prot var _header_inputs: usize    = 0 ///< headers clang precompiles (one .pch each); set by _plan_outputs
    /// clang's driver, run in-process, for the C/C++ inputs (made on first
    /// use: a pure-Kairo build never builds a driver).
    prot var _jobs:      *ClangJobs?           = null
    prot var _kincludes: *DriverIncludeSource? = null ///< owned; _jobs borrows it
    /// Every fid an earlier input's FrontendAction took (claim_fid). Widened
    /// to u64: u32(-1) is DenseSet<u32>'s empty key.
    priv var _claimed: llvm::DenseSet<u64>
    /// The first output of each named Kairo input, by fid: the target of its
    /// make rule (_write_make_rules)
    pub var main_outputs: {u32: string}
    /// A C/C++ input includes a .k (_discover_includes).
    prot var _includes_kairo: bool = false
    /// `--emit-headers`: every fid of every input's graph so far, in the
    /// order first met. Each input writes the headers of all of them, so the
    /// last input's are those of the whole compile: a header's text depends
    /// on what other files' headers borrow from it and on which headers
    /// include each other (FrontendAction).
    pub var header_graph: [u32]
    /// The files the link names beside its inputs: set by _name_files.
    prot var _named: NamedFiles
    /// The libraries that the files of the link ask for themselves (_facts), and
    /// whether _name_files has added them all to `_named`.
    prot var _libraries:   [string]
    prot var _files_named: bool     = false
    /// What each file of the link says (_facts), by path. The answer reads the
    /// whole file, and the driver has a question at each of several steps.
    prot var _file_facts: {string: InputFacts}
    prot var _file_names: InputNames
    /// The sysroot generator refused (or failed) for this --target
    /// (_sysroot_from_generator): the run exits 2 (3 on a failed build)
    /// rather than 1, as `ksys ensure` would (Compiler/Spec/SysRoot.md 8).
    prot var _sysroot_status: i32 = 0
    /// The Kairo library's objects for this link (_kairo_lib): lazily, after
    /// everything else (LinkJob::lazy_objects).
    prot var _lib_lazy: [string]
    /// The same objects as an archive, for a MinGW link; "" otherwise.
    prot var _lib_archive: string
    /// The bytes of the placeholder that takes fid 0 (_kairo_order).
    prot var _fid0_text:   string   = "\n"
    prot var _native_objs: [string] ///< objects from _compile_sources / _compile_runtime, in order
    // _start_runtime's work list, read by _finish_runtime (the runtime
    // compiles on the pool during Sema). Parallel vectors, one row per source.
    prot var _rt_invs:           [cxx::std::shared_ptr<clang::CompilerInvocation>]
    prot var _rt_objs:           [string]
    prot var _rt_logs:           [string]
    prot var _rt_oks:            [u8] // not vec<bool>: its bits share bytes across threads
    prot var _rt_ents:           [string] // the cache entry a compiled object is stored to; "" for none
    prot var _rt_used:           [string] // the cache entries this run fetched or stored: _rt_cache_gc keeps them
    prot var _rt_cache:          string
    prot var _rt_started:        bool                                              = false
    prot var _rt_prestart_tried: bool                                              = false
    prot var _rt_parts:          bool                                              = false // _compile_runtime_parts is compiling
    /// The parts no input is known to call, by their stems: one that does not
    /// compile is left out.
    prot var _rt_offered: [string]
    /// rt/check_fail.c is compiled to call a shared library's crash handler
    /// (_compile_library_checks).
    prot var _rt_library_checks: bool     = false
    prot var _link_inputs:       [string]         ///< .o/.a/.so given on the command line, in order
    /// Every command-line input, classified once by _plan_outputs (in
    /// command-line order, with the -x each was given under). execute() and
    /// the output rules read this; nothing re-derives a kind from a path.
    prot var _inputs: [InputKind]

    /// # CLI state
    ///   The invocation IS the CLI state. Flag-level queries go through
    ///   _inv.args, which is empty (and answers "not asked" to everything) when
    ///   the instance was built from a hand-made invocation.

    prot var _inv: CompilerInvocation

    /// # Constructors

    /// Constructs all subsystems from `argv`.
    ///
    /// A thin delegator: every line of argv handling lives in
    /// `CompilerInvocation::from_args`, and this hands the result to the
    /// invocation constructor below. Behaviour, including `args_ok()`, comes
    /// from that parse.
    ///
    /// Construction order rationale:
    ///   - DiagEngine before consumers: consumers register into it.
    ///   - DiagEngine before parsing: CLI errors are reported into it.
    ///   - Pool before SM/TCM: they hold a pointer to it.
    ///   - SM before consumers are attached: they need it for source context.
    pub fn CompilerInstance(self, argc: i32, argv: unsafe *(unsafe *c_char)) {
        self._boot_diagnostics()

        // Kept for print_help() alone: it needs the flag table and argv[0] for
        // the USAGE line. It is never parsed; from_args below owns that, and
        // parsing here as well would double-report every flag error.
        self._cmd = @create Command(argc, argv, self._diag)
        register_kairo_flags(self._cmd)
        for var i: i32 = 0; i < argc; ++i {
            self.incr_words.push(
                string::from_bytes_unchecked(
                    unsafe ((argv[i] as unsafe *const u8) as *const u8),
                    strlen(argv[i]),
                ),
            )
        }

        var inv = CompilerInvocation::from_args(argc, argv, self._diag)

        self._adopt(&inv)
    }

    /// constructs from kairo CLI words that did not come from main's
    /// argv: kcc's translation of a clang command line (Driver/Kcc.k,
    /// FlagTranslator::from_driver). The same parser as the argv
    /// path, reporting into this instance's engine, so args_ok() and
    /// flush_errors() behave as they do for `kairo`.
    pub fn CompilerInstance(self, words: [string]) {
        self._boot_diagnostics()
        self._cmd = @create Command(0, &null, self._diag)
        register_kairo_flags(self._cmd)
        // A leading placeholder: setup() skips word 0, argv's program name.
        self.incr_words.push("kcc")
        self._is_kcc = true
        for *w in words {
            self.incr_words.push(w->copy())
        }

        var parsed = self._cmd->parse_words(words)
        var inv    = CompilerInvocation()
        if parsed.ok {
            inv = CompilerInvocation::from_args(&parsed)
        } else {
            inv.target = TargetOptions::from_args(&parsed)
            inv.args   = parsed
            inv.ok     = false
        }

        self._adopt(&inv)
    }

    /// constructs from a caller-built invocation. Reads no argv.
    ///
    /// The programmatic entry point. A tool that already knows its
    /// options fills a `CompilerInvocation` and passes it here rather
    /// than rendering the options back into flag strings for the CLI
    /// parser to re-read.
    ///
    /// \par OWNERSHIP: `inv` is COPIED.
    ///      The instance holds its own `CompilerInvocation`, so `inv` may be
    ///      a stack temporary and may be modified or destroyed the moment this
    ///      returns. Copied rather than borrowed on purpose: the invocation is
    ///      a handful of small value types with no non-copyable state, the copy
    ///      happens once per compilation, and a borrowed one with no stated
    ///      lifetime is a dangler waiting to happen. Read the live copy back
    ///      through `invocation()`; mutations to `inv` afterwards are NOT
    ///      seen.
    ///
    /// \par Diagnostics
    ///      Do not depend on argv. The engine and its consumers are stood up
    ///      here exactly as on the argv path, and `_apply_invocation()` maps
    ///      the same policy fields onto them.
    ///
    /// ### Parameters
    /// - `inv`: may be null, in which case `args_ok()` reports false and
    ///   the instance is inert: the same shape as a failed CLI
    ///   parse.
    /// - `applied`: `inv` comes out of another instance, which has applied
    ///   it: it is taken as it is.
    ///
    /// **Note:** `print_help()` is a no-op here: there is no flag table and no
    /// argv[0] to name in the USAGE line.
    pub fn CompilerInstance(self, inv: *CompilerInvocation, applied: bool = false) {
        self._boot_diagnostics()
        self._cmd = &null
        self._adopt(inv, applied)
    }

    /// Engine, file manager and the two consumers: everything needed before
    /// an invocation exists, because building one may report flag errors.
    priv fn _boot_diagnostics(self) {
        self._diag = @create DiagEngine()
        self._vfm = @create VirtualFileManager(
            self._diag,
        )

        self._pretty = @create PrettyDiagConsumer()
        self._basic  = @create BasicDiagConsumer()
        self._diag->add_consumer( // pretty is the default consumer
            self._pretty,
        )
    }

    /// Takes ownership of `inv` (by move: `*inv` is left moved-from) and
    /// stands up everything whose construction depends on it. Shared tail of
    /// both constructors.
    priv fn _adopt(self, inv: *CompilerInvocation?, applied: bool = false) {
        if inv != &null {
            *self.invocation() = std::move(*inv)
        } else {
            self.invocation()->ok = false
        }

        // Unusable invocation: leave subsystems at their defaults, exactly as
        // the CLI path has always done for a failed parse. args_ok() is what
        // the caller is expected to check before going further.
        if self.invocation()->ok && applied {
            self._apply_diag_options()
        } else if self.invocation()->ok {
            self._apply_invocation()
            if !self.kairo_pass_names_ok(
                self.invocation()->codegen.kairo_pass_off,
            ) {
                self.invocation()->ok = false
            }
        }

        var want_threads: i32 = if (self.invocation()->frontend.thread_count == 0) => (llvm::hardware_concurrency().compute_thread_count() as i32)
                                else => self.invocation()->frontend.thread_count
        // --cmax-threads is a hard cap over --threads AND the hardware default;
        // 0 means no cap. Clamping after the choice (not before) is what makes
        // it "regardless of --threads".
        var cap_threads: i32 = self.invocation()->frontend.max_threads
        if cap_threads > 0 && want_threads > cap_threads {
            want_threads = cap_threads
        }

        self._pool = @create ThreadPool(
            want_threads as usize,
        )

        time_set_pool_size(self._pool->get_thread_count() as i32)

        self._sm = @create SourceManager(
            self._pool,
            self._vfm,
            self._diag,
        )

        self._sm->set_path_remap(self.invocation()->codegen.remap_path_prefix)
        self._sm->set_line_mark_reader(read_line_marks)

        self._tcm = @create TokenCacheManager(
            self._sm,
            self._pool,
            self._diag,
        )

        self._g_scope = @create GlobalDisambigTable()
        self._basic->attach_source_manager(self._sm)

        self._pretty->attach_source_manager(self._sm)
    }

    /// # Destructor

    // Not transferable: it owns the whole compile (threads, managers, tables) and its parts point back at it; a copy would free them twice.
    @copy fn CompilerInstance(self, const other: Self) = delete

    /// Destroys all resources in reverse-construction order.
    fn op finally (self) {
        Path::remove_tree(self._stdin_dir)
        // The driver bridge borrows the backend: it goes first.
        if self._jobs != &null {
            @destroy self._jobs
            self._jobs = &null
        }

        if self._kincludes != &null {
            @destroy self._kincludes
            self._kincludes = &null
        }

        // Header sets before the backend: a build in flight is using the
        // backend's invocation and VFS, and a live set's clang instance
        // shares that VFS. Drain the group so no set is mid-parse when it
        // dies; destroying the cache releases every set.
        if self._headers != &null {
            self._pool->wait_group(HEADER_BUILD_GROUP)
            self._pool->wait_group(CODEGEN_PCH_GROUP)
            // Early-exit paths skip both Sema's drain and release_all's.
            if !is_null_addr(self._diag) {
                self._headers->drain_all(self._diag, self._sm)
            }

            @destroy self._headers
            self._headers = &null
        }

        // Borrows _hindex's target, _freg and the backend's oracle: first out.
        if self._builtins != &null {
            @destroy self._builtins
            self._builtins = &null
        }

        if self._finst != &null {
            @destroy self._finst
            self._finst = &null
        } // borrows _hindex.

        if self._ptids != &null {
            if !is_null_addr(self._g_scope) {
                self._g_scope->types()->pack_order = &null
            }

            kairo::std::destroy(self._ptids)
            self._ptids = &null
        }

        if self._hindex != &null {
            @destroy self._hindex
            self._hindex = &null
        }

        if self._freg != &null {
            @destroy self._freg
            self._freg = &null
        }

        // backend first: its ClangLocMap borrows _sm, and its clang SM holds
        // MemoryBufferRef views into _vfm's mmaps. The startup task must be
        // drained before teardown.
        if self._backend != &null {
            self._pool->wait_group(CLANG_STARTUP_GROUP)
            @destroy self._backend
            self._backend = &null
        }

        if self._cmd != &null {
            @destroy self._cmd
            self._cmd = &null
        }

        if self._pp != &null {
            @destroy self._pp
            self._pp = &null
        }

        // The trees release() and a live check kept go where the table's
        // own do: an owner that never asked (release_retired) leaks none.
        self.release_retired(false)
        if !is_null_addr(self._g_scope) {
            @destroy self._g_scope
        }

        if !is_null_addr(self._tcm) {
            @destroy self._tcm
        }

        if self._imp != &null {
            @destroy self._imp
            self._imp = &null
        }

        if !is_null_addr(self._pretty) {
            self._diag->remove_consumer(self._pretty)

            @destroy self._pretty
        }

        if !is_null_addr(self._basic) {
            self._diag->remove_consumer(self._basic)

            @destroy self._basic
        }

        if !is_null_addr(self._sm) {
            @destroy self._sm
        }

        if !is_null_addr(self._diag) {
            @destroy self._diag
        }

        if !is_null_addr(self._vfm) {
            @destroy self._vfm
        }

        if !is_null_addr(self._pool) {
            @destroy self._pool
        }
    }

    /// # Accessors

    pub fn diag(self) -> *DiagEngine {
        return self._diag
    }

    pub fn sm(self) -> *SourceManager {
        return self._sm
    }

    pub fn tcm(self) -> *TokenCacheManager {
        return self._tcm
    }

    fn pool(self) -> *ThreadPool {
        return self._pool
    }

    pub fn global_scope(self) -> *GlobalDisambigTable {
        return self._g_scope
    }

    pub fn invocation(self) -> *CompilerInvocation {
        return &self._inv
    }

    /// The root the import resolver registers for row `row` of
    /// library_roots(): the directory its flag or root discovery gave, as
    /// given, else <resource-dir>/<subdir> (ResourceLayout) made absolute;
    /// "" with neither.
    prot fn _library_root(self, row: usize) -> string {
        var root = ResourceLayout::root_of(&self._inv, row)
        if root.is_empty() || !self.invocation()->pp.root_dir(row).is_empty() {
            return root
        }

        return Path(root).full_path()
    }

    pub fn pp(self) -> *PreProcessor? {
        return self._pp
    }

    pub fn imp(self) -> *ImportResolver? {
        return self._imp
    }

    fn backend(self) -> *ClangBackend? {
        return self._backend
    }

    /// What clang says of the target (builtins, predefined macros); null
    /// until the backend has started, and when it failed to.
    pub fn oracle(self) -> unsafe *BuiltinsSet {
        if self._backend == &null {
            return &null
        }

        return unwrap!(self._backend)->oracle()
    }

    pub fn headers(self) -> *HeaderSetCache? {
        return self._headers
    }

    fn header_index(self) -> *HeaderIndex? {
        return self._hindex
    }

    fn foreign_instantiate(self) -> *ForeignInstantiate? {
        return self._finst
    }

    fn panic_type_ids(self) -> unsafe *PanicTypeIds {
        return self._ptids
    }

    fn foreign_registry(self) -> *ForeignRegistry? {
        return self._freg
    }

    fn builtins(self) -> *BuiltinImport? {
        return self._builtins
    }

    /// true if `fid` is a C++ header Sema/Foreign imported: a TU whose
    /// decls came from clang, with no Kairo source behind it.
    pub fn is_foreign_fid(self, fid: u32) -> bool {
        var *ctx? = self._g_scope->get_context(fid)
        if ctx == &null {
            return false
        }

        var *tu? = ctx->tu
        return tu != &null && tu->is_foreign
    }

    /// the name a Kairo TU's outputs take under the object dir when
    /// its module path is one segment (or none, by its file stem):
    /// that name, or `<stem>.k` when a C/C++ input of the build has
    /// that stem and so writes `<stem>.o` itself (_plan_outputs).
    fn kairo_object_stem(self, stem: string) -> string {
        for *k in self._inputs {
            if k->cls != InputClass::Source {
                continue
            }

            if Path::stem_of(k->path) == stem {
                return stem + ".k"
            }
        }

        return stem
    }

    /// true when a C++ or Objective-C++ input includes a .k
    /// (_discover_includes found one): the include is emitted from
    /// its analysed and lowered tree, so the Kairo inputs go through
    /// sema even when the action stops earlier for C++ (--preprocess,
    /// --syntax-only). All of them, not only the included ones: an
    /// included file may be claimed by an importer's action.
    fn kairo_feeds_includes(self) -> bool {
        return self._includes_kairo
    }

    /// true when a clang word asks for a make rule (-M, -MM, -MD, -MMD)
    fn asks_make_rule(self) -> bool {
        for *w in self.invocation()->codegen.cxx_flags {
            if w->starts_with("-M") {
                return true
            }
        }

        return false
    }

    /// true the first time `fid` is asked for: the asking action
    /// parses, checks and emits it. Inputs share their imports (every
    /// one reaches builtin), and the PP hands each action its whole
    /// graph; a fid an earlier action took is already through every
    /// stage, its tables frozen and its object written.
    fn claim_fid(self, fid: u32) -> bool {
        var k = (fid as u64)
        if self._claimed.contains(k) {
            return false
        }

        self._claimed.insert(k)
        return true
    }

    /// # CLI query helpers

    fn wants_help(self) -> bool {
        return self.invocation()->args.get_bool("help")
            || self.invocation()->args.get_bool("help-hidden")
    }

    fn wants_version(self) -> bool {
        return self.invocation()->args.get_bool("version")
    }

    fn wants_explain(self) -> bool {
        return !self.invocation()->args.get_string("explain").is_empty()
    }

    /// whether this instance's invocation is usable.
    ///
    /// On the argv path this is exactly "did the flags parse". On the
    /// invocation path there are no flags to parse, so it reports
    /// whether the supplied invocation was usable   false for a null
    /// one, or for one a caller explicitly marked not-ok.
    pub fn args_ok(self) -> bool {
        return self.invocation()->ok
    }

    /// Whether the flags themselves parsed: false for an unknown or
    /// malformed flag, true for a run only short of its inputs, which an
    /// info query does not need. The info queries gate on this.
    pub fn flags_ok(self) -> bool {
        return self.invocation()->args.flags_ok
    }

    /// The exit status of a run args_ok() rejected: 1, or the sysroot
    /// generator's own 2 (refusal) / 3 (failure).
    pub fn failure_status(self) -> i32 {
        return if (self._sysroot_status != 0) => (self._sysroot_status) else => EXIT_FAILURE
    }

    /// Whether every name in `off` (--disable-kairo-pass) names a Kairo
    /// pass; each that does not is reported, with the names there are.
    fn kairo_pass_names_ok(self, const off: [string]) -> bool {
        var ok = true
        for const *name in off {
            if !kairo_pass_known(*name) {
                self._diag->report(
                    DiagID::U003E,
                    f"unknown Kairo pass '{*name}' in --disable-kairo-pass; the passes are: {kairo_pass_names()}",
                ).emit()
                ok = false
            }
        }

        return ok
    }

    /// True when any info flag is present whose subsystem is not yet live.
    fn wants_info_query(self) -> bool {
        return self.invocation()->args.get_bool("print-targets")
            || self.invocation()->args.get_bool("print-cpus")
            || self.invocation()->args.get_bool("print-dirs")
            || self.invocation()->args.get_bool("print-clang-args")
            || self.invocation()->args.get_bool("print-jobs")
            || self.invocation()->args.get_bool("print-from-clang")
            || self.invocation()->args.get_bool("print-clang-query")
            || self.invocation()->args.get_bool("print-target-info")
            || self.invocation()->args.get_bool("print-runtimes-revision")
            || self.invocation()->args.get_bool("print-kairo-passes")
            || self.invocation()->args.get_bool("check-target-levels")
    }

    /// An ICE aborts past every flush of a run; from here on the hook prints
    /// what this instance has buffered first (Native/Types.hh, ice_abort)
    prot fn _take_ice_hook(self) {
        kairo::std::set_ice_flush_hook(
            CompilerInstance::_flush_for_ice,
            unsafe ((&self) as unsafe *void),
        )
    }

    /// The ICE hook: drain every TU's buffered sink into the engine, then
    /// render the engine's console consumer, as the end of a run would.
    /// `ci` is the CompilerInstance _take_ice_hook() registered
    priv static fn _flush_for_ice(ci: unsafe *void) {
        var unsafe *self_ = unsafe (ci as unsafe *CompilerInstance)
        if self_ == &null || is_null_addr(self_->_diag) {
            return
        }

        // The process aborts next: a pinned line would stay on the screen.
        progress_finish()
        // What the running walk's tasks reported is still in their sinks.
        WaveExecutor::drain_for_ice(self_->_diag, self_->_sm)

        if !is_null_addr(self_->_g_scope) {
            self_->_g_scope->drain_sinks_for_ice(self_->_diag)
        }

        self_->_diag->flush_consumers_for_ice()
    }

    pub fn flush_errors(self) {
        if renders_through_basic(self.invocation()->diag.error_format) {
            self._basic->finalize_to_stderr()
        } else {
            self._pretty->finalize_to_stderr()
        }
    }

    /// # Compilation pipeline

    /// One `-I` (or --macro-search-path) entry: an UNNAMED search dir, as
    /// the cwd is. A file under it is its path relative to it, unless a
    /// pinned module.k (`module foo`) above the file names a library; that
    /// pin is the only way a directory gets a name (Compiler/Spec/Imports.md#path-resolution).
    ///
    /// `-I name=dir` is the old import-root spelling and is an error that
    /// says where the name goes, not a silently missing directory literally
    /// called `name=dir`. A path that does contain `=` and exists is a path;
    /// every other spec with an `=` is the old form, whatever the part
    /// before it looks like. A `geo-lib=vendor/geometry` must not slip past
    /// a "name-shaped" test and vanish as a nonexistent directory, leaving
    /// only an R011E at the import with nothing pointing at the flag.
    priv fn _add_root(self, @inout rb: ImportResolver::Builder, const spec: string) {
        var pos = kairo::std::to_std_string(spec).find(('=' as u8) as c_char)
        if pos != usize::MAX && !Path(spec).is_directory() {
            var name = string(
                unsafe ((spec.data() as unsafe *const u8) as *const u8),
                pos,
            )

            var dir = string(
                unsafe (((spec.data() as unsafe *const u8) + pos + 1) as *const u8),
                spec.size() - pos - 1,
            )

            var name_shaped = pos > 0
            for var i: usize = 0; i < name.size(); ++i {
                var c = name.data()[i]
                var ok = c >= ('a' as u8) && c <= ('z' as u8)
                    || c >= ('A' as u8) && c <= ('Z' as u8)
                    || c >= ('0' as u8) && c <= ('9' as u8)
                    || c == ('_' as u8)
                    || c == (':' as u8)
                if !ok {
                    name_shaped = false
                    break
                }
            }

            // The shape only picks the hint: a pin to copy when the part
            // before `=` could be one, the rule alone when it could not.
            if name_shaped {
                self._diag->report(
                    DiagID::U007E,
                    f"-I {spec}: no such directory, and the name=dir form is gone; -I takes a directory only. To name the library, " + f"make `module {name}` the first line of {dir}/module.k and pass -I {dir}",
                ).emit()
            } else {
                self._diag->report(
                    DiagID::U007E,
                    f"-I {spec}: no such directory; -I takes a directory only, and the name=dir form is gone: " + "a library is named by the `module` declaration on the first line of its module.k",
                ).emit()
            }

            return
        }

        rb.add_include(
            Path(spec),
            "",
            "",
            "a -I or --macro-search-path directory",
        )
    }

    /// Two roots under one name make a module path mean two files. Fatal, and
    /// reported before anything is parsed. A pinned directory found later
    /// (canonical_module_path's walk up) is reported by the PP walk, with
    /// the same text (RootNameCollision::message).
    priv fn _report_root_collisions(self) {
        if self._imp == &null {
            return
        }

        var found = self._imp->take_root_collisions()
        for var i: usize = 0; i < found.size(); ++i {
            var *c = &found[i]
            // Placeholder code for the mismatch: no real code covers a
            // registration disagreeing with the pin (verified against
            // Resolution.diag.toml).
            var id = if (c->mismatch) => (DiagID::R059E) else => DiagID::R018E
            self._diag->report(DiagCode(id), c->message()).emit()
        }
    }

    /// Two inputs one module path names: `./a.k` and `inc/a.k`
    /// under `-I inc` are both module `a`, and each would write `a.o`, the
    /// second over the first. An import of that path is already R017E, but
    /// inputs are modules too and nothing imports them, so
    /// they are claimed here, every one before any is compiled. False when
    /// two collided (reported).
    priv fn _claim_input_identities(self) -> bool {
        if self._imp == &null {
            return true
        }

        for *k in self._inputs {
            if k->cls == InputClass::LinkInput
                || k->cls == InputClass::Source
                || k->cls == InputClass::Header {
                continue
            }

            var p = Path(k->path)
            self._root_files.push(p.full_path())
            self._imp->claim_identity(self._imp->input_module_path(p), p)
        }

        // Two inputs on one path, and any pin the walk up found claiming a
        // registered library's name.
        var ok = true
        for *msg in self._imp->take_late_collisions() {
            self._diag->report(DiagCode(DiagID::R018E), msg->copy()).emit()
            ok = false
        }

        return ok
    }

    /// Applies the two process-level input flags, before initialize() reads
    /// the current directory: --working-dir (every relative path in the run,
    /// source files included, resolves against it) and --input-encoding (the
    /// lexer only reads UTF-8, so any other value would be silently
    /// mis-decoded rather than honoured).
    ///
    /// ### Returns
    /// false after reporting; the caller must stop.
    fn apply_input_options(self) -> bool {
        // --no-cache is the environment form for this process, so every
        // cache site (cache_root(), the object cache, the records) and the
        // child tools (kcc's clang, kld, ksys) see one switch.
        if self.invocation()->args.get_bool("no-cache") {
            LinkFS::set_env(EnvNames::kairo_no_cache(), "1")
        }

        if no_cache() && self.invocation()->frontend.verbose {
            io::eprintln(
                "caches off: persistent caches and precompiled libraries are bypassed",
            )
        }

        var enc = self.invocation()->input_encoding.copy()
        var is_utf8 = enc.is_empty()
            || enc == "utf-8"
            || enc == "UTF-8"
            || enc == "utf8"
            || enc == "UTF8"
        if !is_utf8 {
            self._diag->report(
                DiagID::U009E,
                f"--input-encoding={enc}: only utf-8 input is supported",
            ).emit()
            return false
        }

        var wd = self.invocation()->working_dir.copy()
        if !wd.is_empty() && !Path::set_cwd(wd) {
            self._diag->report(
                DiagID::U010E,
                f"--working-dir: cannot change to '{wd}': no such directory",
            ).emit()
            return false
        }

        // initialize() and every relative path need the cwd; a removed one
        // made Path::cwd() ICE. getcwd cannot name it, the shell's PWD can.
        if Path::cwd_str().is_empty() {
            var shown = if wd.is_empty() => (LinkFS::env(EnvNames::pwd())) else => wd.copy()
            var named = if shown.is_empty() => ("") else => (f" '{shown}'")
            self._diag->report(
                DiagID::U036E,
                f"cannot read the current directory{named}: it was removed or is not accessible",
            ).emit()
            return false
        }

        return self._stage_stdin()
    }

    /// `-x kairo -`: all of standard input is the source of one module named
    /// stdin. It is written to stdin.k in a temp directory and the input is
    /// renamed to that path, so every later step sees an ordinary file whose
    /// stem is the module name; diagnostics report it as <stdin>.
    priv fn _stage_stdin(self) -> bool {
        var *inv = self.invocation()
        for var i: usize = 0; i < inv->input_files.size(); ++i {
            var lang = inv->input_lang(i)
            if inv->input_files[i] != "-" || (lang != "kairo" && lang != "k") {
                continue
            }

            if self._stdin_dir.is_empty() {
                var text: string
                var out          = self._link_output()
                self._stdin_dir = Path::make_temp_dir("kairo-stdin", out)
                if self._stdin_dir.is_empty() {
                    var tried = Path::temp_dirs_text(out)
                    self._diag->report(
                        DiagID::U001E,
                        f"cannot create a temporary directory for standard input (tried {tried})",
                    ).emit()
                    return false
                }

                if !Path::read_stdin(&text)
                    || !Path::write_file(
                        Path::join_str(self._stdin_dir, "stdin.k"),
                        text,
                    ) {
                    self._diag->report(
                        DiagID::U001E,
                        "cannot read the source from standard input",
                    ).emit()
                    return false
                }

                self.sm()->stdin_path = Path::join_str(
                    self._stdin_dir,
                    "stdin.k",
                )
            }

            inv->input_files[i] = self.sm()->stdin_path.copy()
        }

        return true
    }

    /// Makes the import resolver of the command line, and nothing else of what
    /// initialize() does: for a caller that only asks what imports would find.
    pub fn make_resolver(self, const cwd: Path) {
        var _t = TimeRegion("ImportIndex")
        var rb = ImportResolver::Builder()
        rb.cwd(cwd)
        rb.sm(self.sm())
        rb.cache_dir(CompilerInstance::_cache_root())
        for *dir in self.invocation()->include_dirs {
            self._add_root(&rb, (*dir))
        }

        for *dir in self.invocation()->macro_paths {
            self._add_root(&rb, (*dir))
        }

        // The toolchain's libraries, one named root per row of
        // library_roots(), in row order.
        //
        // builtin is registered under the NAME `builtin` so every module
        // beneath it carries that leading segment, since the lang-item
        // fill addresses decls by qualified path, and an unnamed root
        // would give them the directory's basename instead. With no
        // builtin root at all the prelude resolves to nothing and the
        // lang items stay unbound, and that is diagnosed at USE by
        // whichever pass needs one, never here.
        //
        // std is NAMED `kairo::std` and SPELLED `std`. The name is its
        // identity: `Lib/std/io.k` is `kairo::std::io` and emits into
        // `::kairo::std`, which can never collide with C++'s own `std`
        // (that one is reached through `cxx::std`). The spelling is what
        // source writes, as in `import std::io`. Every later row is
        // named and spelled the same way (`kairo::os`, `os`), and
        // nothing reaches one without writing it: there is no prelude
        // but builtin.
        //
        // A row's flag wins; otherwise <resource-dir>/<subdir>. A row
        // the flags took out (--no-stdlib and std, --no-oslib and os)
        // gets no root, and an import of it is then an ordinary
        // unresolved import.
        for var row: usize = 0; row < library_roots()->size(); ++row {
            if !self.invocation()->pp.registers_root(row) {
                continue
            }

            var dir = self._library_root(row)
            if !dir.is_empty() {
                rb.add_include(
                    Path(dir),
                    (*library_roots())[row].name,
                    (*library_roots())[row].spelling,
                    if (self.invocation()->pp.root_dir(
                        row,
                    ).is_empty()) => ("the toolchain's library directory")
                    else => "a library directory flag",
                )
            }
        }

        self._imp = rb.create_ptr(self._pool)
    }

    /// wires the batch-scoped subsystems: ImportResolver, PreProcessor,
    /// and the shared ClangBackend.
    ///
    /// Must run before execute() or any Frontend/ parse entry point;
    /// execute() asserts on it.
    pub fn initialize(self, const cwd: Path) {
        self._report_root_warnings()
        self.make_resolver(cwd)
        self._report_root_collisions()

        // Shared clang backend: kick the expensive startup (invocation parse,
        // TargetInfo, FileManager/SourceManager) onto the pool NOW so it runs
        // concurrently with lex/preprocess. Joined via CLANG_STARTUP_GROUP
        // before codegen. Kairo fids are NOT registered here: that happens in
        // ClangLocMap::rebind(), inside the codegen action window.
        //
        // Built before the PreProcessor: the PP hands every file's ffi
        // header list to the HeaderSetCache, whose builds copy this backend's
        // invocation.
        var bcfg = self._backend_config()

        self._backend = @create ClangBackend(self._sm, bcfg)

        var        *be? = self._backend
        var unsafe *rec = TimeReport::region("ClangStartup".c_str())
        self._pool->enqueue(
            kairo::SmallFunction<64>(
                fn () |be, rec| {
                    var _kt = TimeReport::Worker(rec)
                    be->startup()
                },
            ),
            CLANG_STARTUP_GROUP,
        )

        // C++ header import. Parse on the pool (HeaderSetCache), index on the
        // driver (HeaderIndex writes the SM, the TCM and the global table),
        // one USR -> decl identity for the build (ForeignRegistry).
        self._headers = @create HeaderSetCache(
            unwrap!(self._backend),
            self._pool,
            self.invocation()->frontend.shared_header_set,
        )

        self._freg = @create ForeignRegistry()
        // `T?` crosses into and out of a header as `::builtin::Null<T>`
        // (TypeExport / TypeImport): both ask the registry for the lang item.
        self._freg->well_known = self._g_scope->well_known()
        self._hindex = @create HeaderIndex(
            self._sm,
            self._tcm,
            self._diag,
            unwrap!(self._imp),
            &*self.invocation(),
            self._g_scope,
            unwrap!(self._freg),
        )

        self._finst = @create ForeignInstantiate(
            unwrap!(self._hindex),
            unwrap!(self._freg),
            self._g_scope->instances(),
        )

        self._builtins = @create BuiltinImport() // init()ed on the driver, after header indexing.

        self._pp = @create PreProcessor(
            self._sm,
            self._tcm,
            unwrap!(self._imp),
            self._pool,
            self._diag,
            self._g_scope,
            &*self.invocation(),
            self.invocation()->pp.copy(),
            self._headers,
        )

        unwrap!(self._finst)->psym = self._pp->get_symbol_table()
        // Panic<i32, B, A> IS Panic<i32, A, B> wherever a type is formed
        // (Compiler/Spec/Panic.md#canonical-sets): one stateless orderer for the build's type store
        // and registry, before any Sema pass forms one.
        self._ptids = kairo::std::create<PanicTypeIds>(
            unwrap!(self._finst)->psym,
            self._g_scope->well_known(),
            self.invocation()->lang.test_panic_id_bits,
        )

        self._ptids->size_types(
            self.invocation()->target.pointer_width,
            self.invocation()->target.usize_is_fixed,
            self.invocation()->target.isize_is_fixed,
        )

        self._g_scope->types()->pack_order = unsafe (self._ptids as unsafe *PackSetOrder)
    }

    /// Compiles all input files described by the invocation.
    ///
    /// Builds an `ImportResolver` from the search paths in the invocation,
    /// then runs a `FrontendAction` for each input file. A fatal diagnostic
    /// in any file sets `BatchResult::aborted` and skips remaining files.
    ///
    /// why this run cannot be recorded or replayed, "" when it can.
    ///
    /// A record stands for one Kairo input whose only outputs are
    /// the objects the link takes (or none, under
    /// --type-check-only): anything else the frontend writes or
    /// prints (a dump, an .s beside the link, the `kairo: wrote`
    /// lines) would be missing from a replay.
    priv fn _incr_ineligible(self, order: *[InputKind]) -> string {
        var *fe = &self.invocation()->frontend
        if self.incr_words.is_empty() {
            return "no command line"
        }

        if self.invocation()->linker.cache_dir.is_empty() {
            return "no --cache-dir"
        }

        var nk: usize = 0
        // C and C++ inputs compile after the loop, through their own
        // cache, and read nothing the loop wrote, unless one includes a
        // Kairo file (kairo_feeds_includes, below).
        for *k in (*order) {
            if k->cls == InputClass::Source || k->cls == InputClass::Header {
                continue
            }

            if k->cls != InputClass::LinkInput {
                nk += 1
                if k->discovered {
                    return "an input found through an include"
                }
            }
        }

        if nk != 1 {
            return "not exactly one Kairo input"
        }

        if self.kairo_feeds_includes() {
            return "a C++ input includes a Kairo file"
        }

        if self._obj_tmp {
            return "objects go to a temporary directory"
        }

        if self.emits_beside_link()
            || fe->emit_asm
            || fe->emit_llvm_ir
            || fe->emit_llvm_bc
            || fe->print_cg
            || fe->print_ir
            || fe->force_recompile {
            return "an output other than objects"
        }

        if fe->stops_at_preprocess() || fe->stops_at_parse() {
            return "the run stops before Sema"
        }

        if self.asks_make_rule() {
            return "a make rule lists the import graph"
        }

        for *w in self.incr_words {
            if w->starts_with("--print-incr-status") || *w == "--print-incr-plan" {
                continue
            }

            if w->starts_with("--print-") || w->starts_with("--dump-") || w->starts_with("-###") {
                return "a print or dump flag"
            }
        }

        return ""
    }

    /// sets the records up for this run and decides: true when the
    /// frontend is skipped (a hit, without --incr-verify).
    priv fn _incr_begin(self, order: *[InputKind]) -> bool {
        var *fe = &self.invocation()->frontend
        if no_cache() {
            // The flag asked for records and --no-cache for none: say so
            // when both are on the command line, drop the records either way.
            var args = &self.invocation()->args
            if args->get_bool("no-cache") && args->get_bool("incremental-sema") {
                self._diag->report(
                    DiagID::U037W,
                    "--incremental-sema ignored: --no-cache bypasses every persistent cache",
                ).emit()
            }

            return false
        }

        if LinkFS::env(EnvNames::kairo_incr_sema()) == "1" {
            fe->incremental_sema = true
        }

        if !fe->incremental_sema {
            return false
        }

        self.incr.verify          = fe->incr_verify
        self.incr.inputs.paranoid = fe->incr_paranoid
        self.incr.print_status    = fe->print_incr_status
        var format = self.invocation()->diag.format.copy()
        var basic  = renders_through_basic(self.invocation()->diag.error_format)
        var color  = false
        if !basic {
            color = self._pretty->stderr_color()
        }

        var input = ""
        for *k in (*order) {
            if k->cls != InputClass::LinkInput
                && k->cls != InputClass::Source
                && k->cls != InputClass::Header {
                input = Path(k->path).full_path()
            }
        }

        var *pp = &self.invocation()->pp
        var why = self._incr_ineligible(order)
        if why.is_empty()
            && !self.incr.setup(
                self.invocation()->linker.cache_dir,
                self.incr_words,
                self.invocation()->target.resolved_cpu(),
                input,
                self._link_out,
                format,
                color,
                ((pp->handlers_set as u32) << 1) | (pp->global_allocator_set as u32),
            ) {
            why = "no --cache-dir"
        }

        if !why.is_empty() {
            self.incr.on = false
            if self.incr.print_status {
                io::println(f"incremental: miss: not eligible ({why})")
            }

            return false
        }

        // Only what the loop delivers is recorded: a diagnostic reported
        // before it (a flag warning, the library build) is reported live on
        // a hit run too.
        self.incr.diag0 = if (basic) => (self._basic->count()) else => self._pretty->count()
        self.incr.warns0 = self._diag->warn_count()
        // A hit links the recorded objects where they are: they are checked and
        // linked under one hold of the lock.
        self._lock_objects()
        var hit = self.incr.check(unwrap!(self._imp))
        if !hit || self.incr.verify {
            self._unlock_objects()
        }

        if self.incr.print_status && !(hit && self.incr.verify) {
            io::println(f"incremental: {self.incr.status}")
        }

        return hit && !self.incr.verify
    }

    /// the recorded run's result for the input `path`: its
    /// objects, its diagnostics (as text, ahead of this run's own)
    /// and its warning count.
    priv fn _incr_replay(self, const path: string) -> TUResult {
        var tr = TUResult()
        tr.path        = Path(path).full_path()
        tr.stage       = TUStage::Done
        tr.objects     = self.incr.old_objects.copy()
        tr.ffi_pthread = self.incr.old_pthread
        tr.warn_count  = self.incr.old_warns
        if renders_through_basic(self.invocation()->diag.error_format) {
            self._basic->replay = self.incr.old_diag.copy()
        } else {
            self._pretty->replay = self.incr.old_diag.copy()
        }

        self._diag->add_replayed(self.incr.old_warns)
        self.incr.refresh()
        return tr
    }

    /// a TU's share of the diagnostics, for its record: the console
    /// consumer's count, and the text of a range of it.
    pub fn incr_diag_count(self) -> usize {
        if renders_through_basic(self.invocation()->diag.error_format) {
            return self._basic->count()
        }

        return self._pretty->count()
    }

    /// One diagnostic and its notes as the basic consumer prints them.
    pub fn incr_render(self, d: *Diagnostic) -> string {
        return self._basic->render(d)
    }

    pub fn incr_diag_text(self, a: usize, b: usize) -> string {
        if renders_through_basic(self.invocation()->diag.error_format) {
            return self._basic->render_range(a, b)
        }

        return self._pretty->render_range(a, b)
    }

    /// the re-check set for this run's changes, from the rows the
    /// previous run stored (Sema/Incremental/Plan.k): printed under
    /// --print-incr-plan and, under --incr-verify, proven against
    /// this (full) run: every module the plan leaves out must have
    /// the interface and the diagnostics of its record.
    ///
    /// ### Returns
    /// false when that proof failed (U030E): the records are then
    /// left as they were.
    priv fn _incr_plan(self) -> bool {
        var show = self.invocation()->frontend.print_incr_plan
        if !(show || self.incr.verify) {
            return true
        }

        var _t   = TimeRegion("IncrPlan")
        var *now = &self.incr.mod_plan
        if now->is_empty() {
            if show {
                io::println(
                    "incremental: plan: none (the run stopped before Sema)",
                )
            }

            return true
        }

        var all               = self.incr.plan_all.copy()
        var old: [PlanModule]
        if all.is_empty() && !self.incr.plan_base {
            all = "no record"
        }

        if all.is_empty() && !self.incr.load_plan(&old) {
            all = "no plan records"
        }

        if all.is_empty() && !incr_plan_same_graph(&old, now) {
            all = "the set of modules changed"
        }

        // R0: the modules whose text changed. A changed file that is no
        // module of this run's graph is a graph change.
        var edited: [string]
        for var ci: usize = 0; all.is_empty() && ci < self.incr.inputs.changed.size(); ++ci {
            var found = false
            for var mi: usize = 0; mi < now->size(); ++mi {
                if (*now)[mi].path == self.incr.inputs.changed[ci] {
                    edited.push((*now)[mi].name.copy())
                    found = true
                }
            }

            if !found {
                all = "changed: " + self.incr.inputs.changed[ci] + " is no module of the graph"
            }
        }

        if !all.is_empty() {
            if show {
                io::println(
                    f"incremental: plan: re-check all {now->size()} modules ({all})",
                )
            }

            return true
        }

        var plan = IncrPlan()
        incr_plan(&old, now, &edited, &self.incr.inputs.changed, &plan)
        if show {
            io::println(
                f"incremental: plan: re-check {plan.mods.size()} of {now->size()} modules",
            )

            var lines: [string]
            for var i: usize = 0; i < plan.mods.size(); ++i {
                lines.push(plan.mods[i].copy() + ": " + plan.why[i])
            }

            lines.sort()
            for *l in lines {
                io::println(f"incremental: plan:   {*l}")
            }
        }

        if !self.incr.verify {
            return true
        }

        var first = ""
        var holes = incr_plan_verify(&old, now, &plan, &first)
        if holes == 0 {
            if show {
                io::println(
                    f"incremental: plan: verified, {now->size() - plan.mods.size()} modules as recorded",
                )
            }

            return true
        }

        if show {
            io::println(
                f"incremental: plan: verify FAILED: {first} ({holes} in all)",
            )
        }

        self._diag->report(
            DiagID::U030E,
            f"--incr-verify: the dependency rows leave a module out of the re-check set that a full run changes: {first}; the rows are incomplete",
        ).emit()
        return false
    }

    /// Every file this instance read, sources with the hash of the bytes it
    /// has, and what its imports were resolved through. No objects: they are
    /// the link's.
    pub fn inputs_read(self) -> InputsRead {
        var out = InputsRead()
        for var fid: usize = 0; fid < self._sm->file_count(); ++fid {
            var name = self._sm->get_filename(fid as u32)
            if name.is_empty() || name == "<invalid>" || name.data()[0] == ('<' as u8) {
                continue
            }

            var h    = ""
            var buf? = self._sm->get_buffer(fid as u32)
            if buf != null && buf.is_valid() {
                h = objcache_hash128_bytes(buf.data(), buf.size())
            }

            out.sources.push(SourceRead { path: name.copy(), hash: h.copy() })
        }

        out.roots     = unwrap!(self._imp)->root_dirs()
        out.libraries = unwrap!(self._imp)->root_names()
        out.pin_files = unwrap!(self._imp)->pin_files()
        out.missing   = unwrap!(self._imp)->missing_module_files()
        out.probed    = unwrap!(self._imp)->probed_dirs()
        out.pinned    = unwrap!(self._imp)->pin_answers()
        out.headers = self.header_inputs.copy()
        return out
    }

    /// after the loop of a run that did not skip: under
    /// --incr-verify compares it with the records it would have
    /// replayed; then writes them, marked when it had an error.
    priv fn _incr_end(self, result: *BatchResult, hit: bool) {
        if !self.incr.on || hit {
            return
        }

        var basic = renders_through_basic(self.invocation()->diag.error_format)
        var n1 = if (basic) => (self._basic->count()) else => self._pretty->count()
        var text = if (basic) => (self._basic->render_range(self.incr.diag0, n1))
                   else => self._pretty->render_range(self.incr.diag0, n1)
        var warns = self._diag->warn_count() - self.incr.warns0
        // in link order: a replay links these as one TU's, library_objects 0
        var objs = result->link_objects()
        var pth  = false
        var done = true
        for *tr in result->tu_results {
            if tr->ffi_pthread {
                pth = true
            }

            if tr->stage != TUStage::Done {
                done = false
            }
        }

        if self.incr.verify && self.incr.hit {
            var diff = ""
            if text != self.incr.old_diag {
                diff = "the diagnostics"
            } else if warns != self.incr.old_warns {
                diff = "the warning count"
            } else if !ModuleRecords::same_list(&objs, &self.incr.old_objects) {
                diff = "the object list"
            } else {
                var now = self.incr.new_mods()
                if now.size() != self.incr.old_mods.size() {
                    diff = "the module list"
                } else {
                    for var i: usize = 0; i < now.size(); ++i {
                        if now[i] != self.incr.old_mods[i] {
                            diff = "module " + now[i] + " (recorded " + self.incr.old_mods[i] + ")"
                            break
                        }
                    }
                }
            }

            if !diff.is_empty() {
                if self.incr.print_status {
                    io::println(f"incremental: hit, verify FAILED: {diff}")
                }

                self._diag->report(
                    DiagID::U030E,
                    f"--incr-verify: the records claim a hit, but a full run differs in {diff}; the record is unsound",
                ).emit()
                return
            }

            if self.incr.print_status {
                io::println(f"incremental: {self.incr.status}, verified")
            }
        }

        // Before the records are replaced: the plan reads the old ones.
        if !self._incr_plan() {
            return
        }

        // A run that stopped before Sema has nothing to record, and the
        // records of the last run that got there stay.
        var errs = self._diag->error_count() > 0 || !done
        if result->aborted || self.incr.mod_names.is_empty() {
            return
        }

        if errs {
            objs.clear()
        }

        self.incr.errors = errs
        var _t = TimeRegion("IncrRecords")
        self.incr.read         = self.inputs_read()
        self.incr.read.objects = objs
        self.incr.pthread      = pth
        self.incr.diag         = text.copy()
        self.incr.warns        = warns
        self.incr.write()
    }

    /// Results are collected into the returned `BatchResult`.
    fn execute(self) -> BatchResult {
        eval if !defined!(NDEBUG) {
            if !(self._imp != &null) {
                kairo::std::ice_fail(
                    r"initialize() must be called before execute()",
                )
            }
        }

        self._take_ice_hook()
        finally {
            kairo::std::clear_ice_flush_hook()
        }

        finally {
            self._remove_scratch()
        }

        var result = BatchResult()
        var t0     = cxx::std::chrono::steady_clock::now()

        finally {
            var t1 = cxx::std::chrono::steady_clock::now()
            result.elapsed_ms = (cxx::std::chrono::duration_cast<cxx::std::chrono::microseconds>(
                t1 - t0,
            ).count() as f64) / 1000.0
        }

        if self.invocation()->input_files.is_empty() {
            self._diag->report(DiagID::I004F, "no input files").emit()
            result.aborted = true
            return result
        }

        if !self._plan_outputs() {
            result.aborted = true
            return result
        }

        self._discover_includes()
        if !self._link_out.is_empty() {
            self._name_files()
        }

        // A C++ input that includes a `.k` makes this Kairo code too.
        if !self._check_supported_target(self._link_has_kairo()) {
            result.aborted = true
            return result
        }

        if !self._claim_input_identities() {
            result.aborted = true
            return result
        }

        // Before the library: its objects are cached by this bit too.
        self._settle_global_allocator()
        if !self._check_builtins_helpers() {
            result.aborted = true
            return result
        }

        // free_start.c alone (an OS under --freestanding) is start code with
        // no crash entries, and so are compiler-rt's helpers and the files
        // every tier takes
        var helpers       = self._builtins_sources()
        var rt_n:   usize = 0
        for *k in self._runtime_sources() {
            var stem = Path(k->path).stem()
            if stem != "free_start" && !ResourceLayout::every_tier(stem) && !(k->path in helpers) {
                rt_n += 1
            }
        }

        self.invocation()->lang.runtime_linked = rt_n > 0
        self.invocation()->lang.own_entry      = rt_n > 0 && self._own_entry()
        self.invocation()->lang.crash_silent = self.invocation()->lang.own_entry
            && self._crash_silent()
        var links_lib = !self._link_out.is_empty() && self._links_kairo_lib()
        var actions: usize = if links_lib => 1 else => 0
        for *k in self._inputs {
            if k->cls == InputClass::Kairo {
                actions += 1
            }
        }

        self.invocation()->lang.several_actions = actions > 1
        // -finfer-purity's marks rest on every header of the program
        // (TranslationUnit::cxx_rivals). An input is compiled before a later one's
        // are read, and what a C++ file declares ahead of a `.k` it includes is
        // never seen: such a run is one without the flag.
        if self.invocation()->lang.infer_purity == 1
            && (self.kairo_only_input_count() > 1 || self.kairo_feeds_includes()) {
            self.invocation()->lang.infer_purity = -1
        }

        if links_lib {
            if !self._kairo_lib() {
                result.aborted = true
                return result
            }
        }

        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"CompilerInstance::execute: {self.invocation()->input_files.size()} file(s)",
        )

        // Last, whatever the inputs reported: what is known of a program with
        // errors is printed too
        finally {
            if self.invocation()->frontend.print_unsafe != PrintUnsafe::Off {
                self.unsafe_uses.print(
                    self._sm,
                    self._g_scope,
                    self._tcm,
                    self.invocation()->frontend.print_unsafe,
                )

                if self._diag->error_count() > 0 {
                    self._diag->report(
                        DiagID::U001N,
                        "the program has errors, so the --print-unsafe list may be incomplete: code the checks did not reach is listed by syntax alone",
                    ).emit()
                }
            }
        }

        result.tu_results.reserve(self.invocation()->input_files.size())

        // No umbrella region here: every stage below (Load .. Codegen, then
        // Link) is a root of the timing tree, so a stage's row is its own
        // time and Link is not reported as part of a frontend.

        // C and C++ inputs are not Kairo TUs: they compile after every Kairo
        // file, through the same clang backend (_compile_sources, through clang's driver).
        var natives:      [InputKind]
        var kairo_inputs: usize       = 0

        // Every input is compiled even after one fails, as clang does with
        // several: each reports its own errors, and the batch fails if any
        // did. `aborted` still stops what runs AFTER the loop (natives, the
        // link).
        var prev_errors: u32 = 0
        var prev_fatals: u32 = 0
        var order            = self._kairo_order()
        // Incremental Sema, phase 2 (Driver/ModuleRecords.k): on a hit the
        // one Kairo input's action is replaced by the recorded result; every
        // stage around the loop (the library, natives, the runtime, the link)
        // runs as it always does.
        var incr_hit = self._incr_begin(&order)
        for *k in order {
            var path_str = k->path.copy()
            if k->cls == InputClass::LinkInput {
                self._link_inputs.push(path_str)
                continue
            }

            if k->cls == InputClass::Source || k->cls == InputClass::Header {
                natives.push(k->copy())
                continue
            }

            kairo_inputs += 1
            if incr_hit {
                result.tu_results.push(self._incr_replay(path_str))
                continue
            }

            var in_mp    = self._input_module_path(path_str)
            var pathless = in_mp.segments.size() == 0
            var *action = @create FrontendAction(
                Path(path_str),
                in_mp,
                self._g_scope,
                unwrap!(self._imp),
                &self,
            )

            finally {
                @destroy action
            }

            action->discovered      = k->discovered
            action->errors_at_start = prev_errors
            action->fatals_at_start = prev_fatals
            action->run()
            if pathless && !k->discovered {
                self._warn_no_header(path_str, action->file_id())
            }

            prev_errors = self._diag->error_count()
            prev_fatals = self._diag->fatal_count()

            if action->result.had_fatal {
                result.aborted = true
            }

            result.tu_results.push(move(action->result))
        }

        // The objects take their shared places before anything reads them
        // there, and the lock keeps them this run's until the link has. A C or
        // C++ input is written to its place directly: its object names its own
        // path (coverage notes, a dependency file).
        if !self._link_out.is_empty()
            || self.incr.on
            || (!natives.is_empty() && self.single_object().is_empty()) {
            self._lock_objects()
            for var i: usize = 0; i < result.tu_results.size(); ++i {
                self._keep_all(&result.tu_results[i].objects)
            }
        }

        self._incr_end(&result, incr_hit)

        // Each input may be a script (Compiler/Spec/ScriptMode.md#which-file-is-a-script) or write `fn main`,
        // and each is the program's entry: two in one link are two programs,
        // which the linker would reject as a duplicate symbol naming neither file. Only a link joins
        // them, so `-c` and --type-check-only of several scripts stay legal.
        if !self._link_out.is_empty() {
            self._reject_second_entry(result)
        }

        if !self._link_out.is_empty() {
            self._reject_second_global_allocator(result)
        }

        // C/C++ inputs follow the run's action (_compile_sources); the
        // runtime compiles to objects: whole when this run emitted Kairo
        // objects, since an --emit without obj asks for none, else the files
        // the link or, under the bare flags, the objects name.
        if !result.aborted && self._diag->error_count() == 0 {
            var _t = TimeRegion("NativeCompile")
            if !self._compile_sources(natives) || !self._write_make_rules() {
                result.aborted = true
            }

            var *fe_rt = &self.invocation()->frontend
            var emits = kairo_inputs > 0
                && !fe_rt->stops_before_codegen()
                && fe_rt->emit_obj
                && !self.invocation()->linker.inputs_only()
            if !result.aborted && emits && !self._bare_runtime() {
                if !self._compile_runtime() {
                    result.aborted = true
                }
            } else if !result.aborted && (emits || self._links_alone()) {
                if !self._compile_runtime_parts(result.link_objects(), emits) {
                    result.aborted = true
                }
            }

            if !result.aborted
                && !self._link_out.is_empty()
                && self._checks_end_in_library(result.link_objects())
                && !self._compile_library_checks() {
                result.aborted = true
            }
        }

        self._join_runtime() // an early start the batch did not get to use.

        // Every set's clang instance dies here, while _backend still lives:
        // imported decls' clang_decl point into those ASTContexts, and
        // nothing after this reads them (codegen ran inside the loop).
        // Releasing each set once its last importer passes Checked is the
        // refinement; the PCH bytes and include tree outlive the release.
        if self._headers != &null {
            self._headers->drain_all(self._diag, self._sm)

            unwrap!(self._headers)->release_all()
        }

        // The link runs after every TU and native compile, and before the
        // totals are taken, so a link error fails the batch like any other.
        if !self._link_out.is_empty() {
            if !result.aborted
                && self._diag->error_count() == 0
                && !self.invocation()->linker.prints_subset() {
                self._keep_all(&self._rt_objs)
                self._keep_all(&self._native_objs)
                self._keep_all(&self._lib_lazy)
                self._link(&result)
            }
        } else if !self._link_inputs.is_empty() {
            for *p in self._link_inputs {
                self._diag->report(
                    DiagID::L006W,
                    f"linker input {(*p)} unused: this run does not link",
                ).emit()
            }
        }

        self._end_run_dir()

        // `self._diag` is one engine shared across every TU in this batch
        // (never reset between files), so its final counts are already the
        // batch total, so summing per-TU snapshots would double count errors
        // reported before a given TU started. This is the single source of
        // truth `BatchResult::ok()` uses to decide the process exit code:
        // any error anywhere in the pipeline -> non-zero exit; warnings
        // alone -> exit 0.
        result.total_errors   = self._diag->error_count()
        result.total_warnings = self._diag->warn_count()

        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"CompilerInstance::execute: {result.summary()}",
        )

        return result
    }

    /// the module path `path` takes as an input: the one an import
    /// of it gets (ImportResolver::input_module_path), so a file is one
    /// module, one namespace and one object path whether it is
    /// compiled, imported or included, and `kcc -c lib/y.k` emits the
    /// `lib::y::f` an importer compiled in another run calls.
    /// Empty for a pathless file: one outside every
    /// search dir, or one whose path a named library owns, which
    /// keeps the pathless rules (Speller::is_entry_tu).
    /// The module path the driver gives input `path` (ParseAPI's as_module).
    pub fn input_module_path(self, const path: string) -> ModulePath {
        return self._input_module_path(path)
    }

    /// U026W for command-line input `path` (file `fid`), which has no module
    /// path: --emit-headers writes no header for it. Only for a file
    /// outside every library and search dir, the case `-I <its directory>`
    /// changes; a file whose path a named library owns stays pathless
    /// under any -I. Quiet under kals' bridge flags (the bridge asks for
    /// the headers of the files it has, never for a remedy) and after an
    /// error, when no header is written at all.
    priv fn _warn_no_header(self, const path: string, fid: u32) {
        var *fe = &self.invocation()->frontend
        if fe->emit_headers.is_empty() || fe->emit_header_lines || fe->emit_header_layout {
            return
        }

        if self._imp == &null || self._diag->has_errors() {
            return
        }

        var file = Path(path)
        if self._imp->holds_file(file) {
            return
        }

        // `<dir>/module.k` at the top of `-I <dir>` names `<dir>`, which an
        // unnamed search dir has no name for: the dir above it is the one
        // that gives the file a module path.
        var dir = Path::parent_of(file.full_path())
        if file.filename() == "module.k" {
            dir = Path::parent_of(dir)
        }

        var msg = f"--emit-headers writes no header for '{path}': it is outside every search directory; add '-I {dir}'"
        var loc = SourceLocation::invalid()
        if fid != u32::MAX && self.sm()->get_file_size(fid) > 0 {
            loc = self.sm()->get_loc(fid, 0)
        }

        if !loc.is_valid() {
            var b = self._diag->report(DiagID::U026W, msg)
            b.fix(f"pass '-I {dir}' so the file has a module path")
            b.emit()
            return
        }

        var b = self._diag->report(DiagID::U026W, loc, msg)
        b.first(self.sm()->get_range(fid, 0, 1), "this file has no module path")
        b.fix(f"pass '-I {dir}' so the file has a module path")
        b.emit()
    }

    /// File `fid` is a Kairo input of this run (TranslationUnit::root_input),
    /// whatever else imports it.
    /// True with no Kairo input at all: a C/C++ file that includes a .k
    /// (kcc) has no other file to be the program's entry. A library file
    /// is an input then only when it is the one an action compiles.
    pub fn is_root_input(self, fid: u32) -> bool {
        if self._root_files.is_empty() {
            return !ResourceLayout::is_library_file(
                self.invocation(),
                self.sm()->get_filename(fid),
            )
        }

        var p = Path(self.sm()->get_filename(fid)).full_path()
        for *r in self._root_files {
            if *r == p {
                return true
            }
        }

        return false
    }

    priv fn _input_module_path(self, const path: string) -> ModulePath {
        var mp = ModulePath()
        if self._imp == &null || self._pp == &null {
            return mp
        }

        var *sym = self._pp->get_symbol_table()
        for *seg in self._imp->input_module_path(Path(path)) {
            var ident = IdentifierToken()
            ident.name  = sym->intern(seg->copy())
            ident.token = &null
            mp.segments.push(ident)
        }

        return mp
    }
}
