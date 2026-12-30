/// --- The Kairo Project ----------------- Interop/Clang/ClangBackend.k --- ///
///
///   The one clang CompilerInstance shared by every TU in the batch.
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
/// Owns the ONE clang CompilerInstance shared across all Kairo TUs:
/// invocation, target, FileManager, SourceManager. Kairo fids are
/// mirrored into the clang SM via ClangLocMap straight from the VFM
/// mmaps, and the per-TU diagnostic client is a ClangDiagAdapter.
///
/// \par Lifecycle
///   1. Driver constructs this in initialize() and enqueues startup() on the
///      ThreadPool (group CLANG_STARTUP_GROUP) clang's expensive setup
///      (invocation parse, TargetInfo, FileManager/SourceManager) runs
///      concurrently with Kairo lex/preprocess.
///   2. Codegen joins that group, then compiles each TU on a CompilerInstance
///      of its own (CodegenBackend::run): a copy of this invocation, a VFS
///      from codegen_vfs(), the TU's ClangDiagAdapter as the client. The
///      shared instance here is the template and the oracle's, not a TU's.
///   3. Kairo fids enter the clang SM in exactly ONE place:
///      ClangLocMap::rebind(), called from
///      KairoEmitAction::BeginSourceFileAction. It has to be there, not on a
///      pool task: FrontendAction::BeginSourceFile calls
///      SourceManager::clearIDTables() on the SM-reuse path, so any FileID
///      minted before ExecuteAction is dead by the time codegen runs.
///
///      There is no preload step: registering from a pool task after
///      preprocess, without re-registering, would make every FileID handed
///      out stale from the first ExecuteAction onward. Registering
///      per action also removes the need for tail-tracking: rebind() rebuilds
///      the whole block, so fids loaded since the last action are picked up
///      for free.
///
/// \par Threading
///   startup() is serialized on an internal mutex against itself. Codegen
///   TUs run on several pool workers at once, so nothing a TU's
///   compile touches is shared and mutable: each gets its own
///   CompilerInvocation copy, CompilerInstance (FileManager, SourceManager,
///   TargetInfo, DiagnosticsEngine), ClangLocMap and VFS overlay. What they
///   share is read-only once the fan-out starts: the invocation they copy,
///   the in-memory layer holding the PCH bytes (views, never copies) and
///   wrapper texts, filled and frozen before the first TU
///   (CodegenMounts::freeze; InMemoryFileSystem::addFile is not
///   thread-safe, its reads are, and each TU reaches it through a proxy that
///   drops the working-directory write), and the real file system.

ffi "c" import "string.h"
ffi "c++" import "llvm/Support/Allocator.h"
ffi "c++" import "llvm/Support/StringSaver.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "clang/Basic/Diagnostic.h"
ffi "c++" import "clang/Basic/DiagnosticOptions.h"
ffi "c++" import "clang/Basic/SourceManager.h"
ffi "c++" import "clang/Basic/TargetInfo.h"
ffi "c++" import "clang/Frontend/CompilerInstance.h"
ffi "c++" import "clang/Frontend/CompilerInvocation.h"
ffi "c++" import "clang/Frontend/TextDiagnosticPrinter.h"
ffi "c++" import "clang/Driver/CreateInvocationFromArgs.h"
ffi "c++" import "clang/CodeGen/CodeGenAction.h"
ffi "c++" import "clang/Lex/PreprocessorOptions.h"
ffi "c++" import "llvm/ADT/IntrusiveRefCntPtr.h"
ffi "c++" import "llvm/ADT/Twine.h"
ffi "c++" import "llvm/MC/MCSubtargetInfo.h"
ffi "c++" import "llvm/MC/TargetRegistry.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/Support/TargetSelect.h"
ffi "c++" import "llvm/Support/VirtualFileSystem.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "Native/ClangFloat128.hh"
ffi "c++" import "Native/LlvmCompat.hh" // feature_key
ffi "c++" import "Native/UnmappedFS.hh" // unmapped_real_fs
ffi "c++" import "vector"
ffi "c++" import "memory"
ffi "c++" import "string"
ffi "c++" import "llvm/ADT/SmallVector.h"

import Command::FlagTranslator::{
    ClangSpelling,
    FlagTranslator,
}
import Interop::Clang::BuiltinsSet::BuiltinsSet
import Interop::Clang::ClangInstance::{
    parse_llvm_args,
    setup_diagnostics,
    setup_target,
}
import Interop::Clang::ClangLocMap::ClangLocMap
import Interop::Clang::Subtarget::{
    feature_fixups,
    join_words,
    line_words,
    subtarget_features,
    subtarget_fuses,
}
import Location::SourceManager::SourceManager
import Native::SharedVFS::{
    shared_layer_sync_cwd,
    shared_layer_view,
}
import Support::Ascii::copy_strings
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import std
import std::c_char

/// ThreadPool group ids used by the driver for backend tasks.
/// (5 = index, 6 = parse are taken by FrontendAction::_parse.)
pub
const CLANG_STARTUP_GROUP: u8 = 9
/// The runtime's native compiles (run_native), side by side.
pub
const NATIVE_GROUP: u8 = 13

/// What a ClangBackend::_system_roots root holds.
const ROOT_CXX_LIB:  u8 = 0
const ROOT_BUILTINS: u8 = 1
const ROOT_C_LIB:    u8 = 2


pub struct ClangBackendConfig {
    pub var triple: string ///< effective target triple
    /// SYSROOT.toml's clang_triple: what clang is handed for this sysroot,
    /// so the driver does not derive it. "" (an older root, no root)
    /// falls back to FlagTranslator::clang_triple.
    pub var clang_triple: string
    pub var resource_dir: string ///< clang resource dir ("" = skip)
    pub var sysroot:      string ///< sysroot dir ("" = host headers): -isysroot
    /// Header roots a SYSROOT.toml declares (or an Apple SDK implies), already
    /// absolute. libc++ dirs are split out because they go BEFORE the clang
    /// builtin headers and are skipped for C. Both empty = the prefix model:
    /// <sysroot>/include/c++/v1 and <sysroot>/include.
    pub var cxx_include_dirs: [string]
    pub var include_dirs:     [string]
    pub var framework_dirs:   [string] ///< -iframework (Apple: System/Library/Frameworks)
    /// The host's system include dirs in the default build (TargetOptions::
    /// host_mode "floor"): -idirafter, so they are searched after every
    /// sysroot root and only supply headers the sysroot lacks.
    pub var after_dirs: [string]
    /// The include roots the user named for clang (-I, --ffi-include,
    /// --cxx-include; not --pkg-config's), when `after_dirs` is set. Not a
    /// clang word: HeaderSet::record_host_include reads them to tell a
    /// header the host alone provides from one a named root lacks.
    pub var named_roots: [string]
    /// Hermetic (--target): the C/C++ input driver line drops the dirs
    /// clang's driver takes from CPATH, C_INCLUDE_PATH and
    /// CPLUS_INCLUDE_PATH itself (ClangJobs), as Kairo's own line never
    /// adds them.
    pub var strip_env: bool = false
    /// Macros a SYSROOT.toml's cc_defines requires (-D<name>): the ones its
    /// prebuilt libc++ was compiled with, which the TU must match to link.
    pub var defines: [string]
    /// A SYSROOT.toml's extra_cflags other than -D, as clang driver words,
    /// ahead of the user's words on each C/C++ input's driver line. They
    /// stay out of the target probe: wasm32-wasi's -fwasm-exceptions there
    /// would put legacy Wasm EH into every Kairo object, which wasmtime
    /// refuses to load.
    pub var sysroot_cflags: [string]
    pub var cxx_std:        string   = "c++26"
    var     c_std:          string   = "c17" ///< -std for C inputs (--c-std)
    var     includes:       [string] ///< -include names (predefines buffer)
    pub var extra_cc1:      [string] ///< platform extras (exception model, PIC, CPU, ...)
    pub var no_stack_clash: bool     = false ///< -fno-stack-clash-protection: a runtime array's TU is not probed either
    pub var user_cc1:       [string] ///< the user's -I / -D / -U: Kairo's line and its header sets only, never the runtime's
    pub var late_cc1:       [string] ///< after user_cc1 on every line: the env macro, the runtime root, CPATH
    pub var wargs:          [string] ///< diagnostic -W/-Wno- args from user policy, injected pre-CreateFromArgs
    pub var error_limit:    u32      = 0 ///< the driver's own cap (--cmax-errors), 0 for none: a header set's parse ends past it
    pub var opt_level:      i32      = 0 ///< -O level, 0-3 (s and z are 2)
    pub var opt_size:       i32      = 0 ///< 0 none, 1 -Os, 2 -Oz
    pub var vectorize:      bool     = true ///< loop + SLP vectorizers above -O0 (-f[no-]vectorize)
    /// Where the library's files lie (ResourceLayout::library_dirs): no cc1
    /// word, read by who reports clang's warnings
    pub var library_dirs: [string]
    /// Kairo's own LLVM passes turned off (--disable-kairo-pass), by name.
    /// Not a cc1 word: CodegenBackend reads it when it registers the passes.
    pub var kairo_pass_off: [string]
    /// -g and its modifiers. Handed to the driver probe, never spelled as
    /// cc1 flags here: the driver picks CodeView or DWARF, the debugger
    /// tuning and the info kind per target (see _driver_target_args).
    pub var debug_info:    bool = false
    pub var dwarf_version: i32  = 0     ///< 0 = the target's default (MSVC: CodeView)
    pub var debug_macros:  bool = false ///< -fdebug-macro
    pub var embed_source:  bool = false ///< -gembed-source
    /// Extra words for the driver probe in _driver_target_args (--march). They
    /// go to the clang DRIVER, never to cc1: cc1 has no -march, and what the
    /// driver makes of one (-target-cpu plus a -target-feature per implied
    /// extension) is only right per architecture.
    pub var driver_words: [string]
}

/// Whether an object compiled under `inv` is written as bitcode: its cc1
/// line has -flto (FlagTranslator::codegen), so the link's LTO compiles it,
/// as clang's `-flto -c` writes it. The action is picked by the caller: a
/// native object from a line that prepares for LTO would skip the late
/// optimizations the link was meant to run.
pub fn lto_bitcode(inv: unsafe *clang::CompilerInvocation) -> bool {
    return inv->getCodeGenOpts().PrepareForLTO != 0
}

/// A copy of every field of `src`; the strings and string vectors are not
/// copyable by assignment.
pub fn copy_backend_config(const src: ClangBackendConfig) -> ClangBackendConfig {
    var c = ClangBackendConfig{}
    c.triple           = src.triple.copy()
    c.clang_triple     = src.clang_triple.copy()
    c.resource_dir     = src.resource_dir.copy()
    c.sysroot          = src.sysroot.copy()
    c.cxx_include_dirs = copy_strings(src.cxx_include_dirs)
    c.include_dirs     = copy_strings(src.include_dirs)
    c.framework_dirs   = copy_strings(src.framework_dirs)
    c.after_dirs       = copy_strings(src.after_dirs)
    c.named_roots      = copy_strings(src.named_roots)
    c.strip_env        = src.strip_env
    c.defines          = copy_strings(src.defines)
    c.sysroot_cflags   = copy_strings(src.sysroot_cflags)
    c.cxx_std          = src.cxx_std.copy()
    c.c_std            = src.c_std.copy()
    c.includes         = copy_strings(src.includes)
    c.extra_cc1        = copy_strings(src.extra_cc1)
    c.no_stack_clash   = src.no_stack_clash
    c.user_cc1         = copy_strings(src.user_cc1)
    c.late_cc1         = copy_strings(src.late_cc1)
    c.wargs            = copy_strings(src.wargs)
    c.error_limit      = src.error_limit
    c.opt_level        = src.opt_level
    c.opt_size         = src.opt_size
    c.vectorize        = src.vectorize
    c.library_dirs     = copy_strings(src.library_dirs)
    c.kairo_pass_off   = copy_strings(src.kairo_pass_off)
    c.debug_info       = src.debug_info
    c.dwarf_version    = src.dwarf_version
    c.debug_macros     = src.debug_macros
    c.embed_source     = src.embed_source
    c.driver_words     = copy_strings(src.driver_words)
    return c
}

/// Where CodegenMounts stands. Written only on the driver thread (freeze()
/// before the fan-out, release() after its join) and read by the fan-out's
/// workers in codegen_vfs; the pool's enqueue and join order those reads,
/// so a plain byte is enough.
///
///   Open      add_* collect mounts; codegen_vfs builds a layer per call
///             (the interface PCH builds run here).
///   Frozen    freeze() built the one shared layer; add_* is an ICE.
///   Released  release() dropped it, before the PCH buffers its views point
///             into are freed: any further use is an ICE, not a fresh layer
///             over those buffers.

pub enum MountState derives u8 {
    Open,
    Frozen,
    Released,
}

/// What every codegen TU's VFS holds on top of the real file system:
/// the PCH bytes phase B loads, and the wrapper headers that replay a
/// set textually. Filled on the driver thread before the fan-out and
/// read-only after it.
///
/// freeze() builds the in-memory layer once, right before the
/// fan-out, and every TU's VFS (codegen_vfs) shares it. Before the
/// freeze (the interface PCH builds run then, each adding its own PCH),
/// codegen_vfs builds a layer of its own per
/// call (a per-TU layer): InMemoryFileSystem::addFile hashes the
/// whole of each file's contents into its UniqueID, so per TU that
/// is ~50 MB of PCH hashed and every wrapper text copied, ~2% of the
/// fan-out's CPU.
///
///          Sharing it is safe because nothing writes it after the freeze:
///          add_* refuses, and the reads clang makes through it (status,
///          openFileForRead, dir_begin, getRealPath) only walk the node tree
///          and hand out views of the buffers. Its one write a TU reaches is
///          setCurrentWorkingDirectory, which OverlayFileSystem::pushOverlay
///          makes on every layer pushed: a TU therefore pushes a proxy that
///          drops it (Native/SharedVFS.k), and freeze() sets the layer's
///          working directory once, to what pushOverlay would have copied.
pub class CodegenMounts {
    pub var pch_paths:  [string]
    pub var pch_data:   [unsafe *llvm::SmallVector<c_char, 0>] ///< owned by the set / CodegenPCH
    pub var text_paths: [string]
    pub var texts:      [string]
    /// The layer every TU shares while Frozen; null otherwise.
    priv var _shared: llvm::IntrusiveRefCntPtr<llvm::vfs::InMemoryFileSystem>
    priv var _state:  MountState                                              = MountState::Open

    pub fn add_pch(self, const path: string, data: unsafe *llvm::SmallVector<c_char, 0>) {
        if self._state != MountState::Open {
            kairo::std::ice_fail("CodegenMounts::add_pch after freeze()")
        }

        for *p in self.pch_paths {
            if *p == path {
                return
            }
        }

        self.pch_paths.push(path.copy())
        self.pch_data.push(data)
    }

    pub fn add_text(self, const path: string, const text: string) {
        if self._state != MountState::Open {
            kairo::std::ice_fail("CodegenMounts::add_text after freeze()")
        }

        for *p in self.text_paths {
            if *p == path {
                return
            }
        }

        self.text_paths.push(path.copy())
        self.texts.push(text.copy())
    }

    /// Driver thread, after the last add_* and before the fan-out: the one
    /// in-memory layer every TU's VFS then shares.
    pub fn freeze(self) {
        if self._state == MountState::Frozen {
            return
        }

        if self._state == MountState::Released {
            kairo::std::ice_fail("CodegenMounts::freeze after release()")
        }

        self._shared = self.layer()
        shared_layer_sync_cwd(self._shared, llvm::vfs::getRealFileSystem())

        self._state = MountState::Frozen
    }

    /// Driver thread, after the fan-out's join: drops the shared layer, whose
    /// PCH views point into buffers the driver frees next. Idempotent.
    pub fn release(self) {
        self._shared.reset()
        self._state = MountState::Released
    }

    fn state(self) -> MountState {
        return self._state
    }

    /// The shared layer (freeze()). Any thread; read-only.
    fn shared_layer(self) -> llvm::IntrusiveRefCntPtr<llvm::vfs::InMemoryFileSystem> {
        return self._shared
    }

    /// a fresh in-memory layer holding every mount.
    ///
    /// The PCH bytes are mounted as views of the buffers this
    /// lists (they outlive every TU); the small wrapper texts are
    /// copied.
    fn layer(self) -> llvm::IntrusiveRefCntPtr<llvm::vfs::InMemoryFileSystem> {
        var mem = llvm::makeIntrusiveRefCnt<llvm::vfs::InMemoryFileSystem>()
        for var i: usize = 0; i < self.pch_paths.size(); ++i {
            var unsafe *d = self.pch_data[i]
            var buf = llvm::MemoryBuffer::getMemBuffer(
                llvm::StringRef(d->data(), d->size()),
                kairo::sref(self.pch_paths[i]),
                false,
            )

            mem->addFile(
                llvm::Twine(kairo::sref(self.pch_paths[i])),
                0,
                std::move(buf),
            )
        }

        for var i: usize = 0; i < self.text_paths.size(); ++i {
            var buf = llvm::MemoryBuffer::getMemBufferCopy(
                kairo::sref(self.texts[i]),
                llvm::Twine(kairo::sref(self.text_paths[i])),
            )

            mem->addFile(
                llvm::Twine(kairo::sref(self.text_paths[i])),
                0,
                std::move(buf),
            )
        }

        return mem
    }
}

pub class ClangBackend {
    priv var _ksm:    *SourceManager      ///< driver-owned, outlives this
    priv var _cfg:    ClangBackendConfig
    priv var _locmap: unsafe *ClangLocMap ///< freed in op finally

    /// # persistent clang state (built once in _startup_locked)

    priv var _vfs: llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem>
    /// Top layer of _vfs. Phase B does not mount here: codegen TUs read
    /// CodegenMounts' layer (codegen_vfs), filled before the fan-out.
    priv var _mem:       llvm::IntrusiveRefCntPtr<llvm::vfs::InMemoryFileSystem>
    priv var _diag_opts: clang::DiagnosticOptions ///< plain value type in 22.x
    priv var _diags0:    llvm::IntrusiveRefCntPtr<clang::DiagnosticsEngine> ///< arg-parse engine
    priv var _cinv:      cxx::std::shared_ptr<clang::CompilerInvocation>
    priv var _ci:        unsafe *clang::CompilerInstance                         = &null ///< owned; freed in op finally
    priv var _printer:   unsafe *clang::TextDiagnosticPrinter                    = &null ///< owned; engine borrows

    /// Bytes behind every argv pointer handed to clang. A bump arena, not a
    /// container of strings: argv keeps raw pointers while more are added,
    /// and a vector would move its strings (SSO bytes live inside them).
    /// StringSaver NUL-terminates, which argv needs.
    priv var _owned: llvm::BumpPtrAllocator

    priv var _target_args:  [string]         ///< see _driver_target_args
    priv var _target_known: bool     = false
    /// The driver's C++ FP defaults for this target, which probe_filter
    /// drops (Kairo's line has its own): what an ffi header region is
    /// restored to (header_fp_pragmas).
    priv var _cxx_contract:   string = ""
    priv var _cxx_math_errno: bool   = false
    /// Kairo's default contraction on this target (_decide_contract), set
    /// with _target_args.
    priv var _contract: string = "off"
    /// -target-feature words written after extra_cc1 so the backend reads
    /// the line as Sema does (_driver_target_args), set with _target_args.
    priv var _feature_fixups: [string]

    priv var _mu:      kairo::std::Mutex         ///< serializes startup against itself
    priv var _started: bool              = false
    priv var _failed:  bool              = false
    priv var _oracle:  BuiltinsSet

    /// # Construction

    pub fn ClangBackend(self, ksm: *SourceManager, const cfg: ClangBackendConfig) {
        if is_null_addr(ksm) {
            kairo::std::ice_fail(
                "ClangBackend: a valid Kairo SourceManager is required",
            )
        }

        self._ksm    = ksm
        self._cfg    = copy_backend_config(cfg)
        self._locmap = unsafe (@create ClangLocMap(ksm) as unsafe *ClangLocMap)
    }

    fn op finally (self) {
        // The oracle's own CI borrows _printer too: it goes first.
        self._oracle.release()

        // CI's engine borrows _printer (ShouldOwnClient=false everywhere):
        // release the CI and the arg-parse engine BEFORE the printer dies.
        if self._ci != &null {
            @cxx::delete self._ci
            self._ci = &null
        }

        self._diags0 = llvm::IntrusiveRefCntPtr<clang::DiagnosticsEngine>()

        if self._printer != &null {
            @cxx::delete self._printer
            self._printer = &null
        }

        if self._locmap != &null {
            @destroy unsafe (self._locmap as *ClangLocMap)
            self._locmap = &null
        }
    }

    /// # State

    /// Ready to RUN an action. Deliberately not gated on _locmap->ready():
    /// the map is bound inside the action window by rebind(), so requiring it
    /// here would be a chicken-and-egg deadlock on the very first TU.
    pub fn ready(self) -> bool {
        return self._started && !self._failed
    }

    fn failed(self) -> bool {
        return self._failed
    }

    fn ci(self) -> unsafe *clang::CompilerInstance {
        return self._ci
    }

    fn locmap(self) -> unsafe *ClangLocMap {
        return self._locmap
    }

    pub fn ksm(self) -> *SourceManager {
        return self._ksm
    }

    /// The host's system include dirs, searched after every sysroot root
    /// (ClangBackendConfig::after_dirs); empty outside the default Linux
    /// build.
    pub fn host_after_dirs(self) -> [string] {
        return copy_strings(self._cfg.after_dirs)
    }

    /// The include roots the user named (ClangBackendConfig::named_roots).
    pub fn named_include_roots(self) -> [string] {
        return copy_strings(self._cfg.named_roots)
    }

    /// The errors a header set's parse may report (ClangBackendConfig::error_limit)
    pub fn error_limit(self) -> u32 {
        return self._cfg.error_limit
    }

    /// The library's directories, for ClangDiagAdapter::lib_roots
    pub fn library_dirs(self) -> [string] {
        return copy_strings(self._cfg.library_dirs)
    }

    /// The Kairo passes --disable-kairo-pass turned off, by name.
    pub fn kairo_pass_off(self) -> [string] {
        return copy_strings(self._cfg.kairo_pass_off)
    }

    /// Kairo's per-function contraction decides this compile: the line's
    /// last -ffp-contract word is `on` (written, or none, the default) and
    /// no fast-math word is on it. A written `on` is the default's rule, so
    /// a function that cannot fuse never gets a fused constant; `off`,
    /// `fast` and fast-math decide the whole compile instead.
    pub fn contract_per_function(self) -> bool {
        var on = true
        for *a in self._cfg.extra_cc1 {
            if *a == "-ffast-math" {
                return false
            }

            if a->starts_with("-ffp-contract=") {
                on = *a == "-ffp-contract=on"
            }
        }

        return on
    }

    /// No -ffp-contract word of the user's is on the line.
    priv fn _contract_unwritten(self) -> bool {
        for *a in self._cfg.extra_cc1 {
            if a->starts_with("-ffp-contract=") {
                return false
            }
        }

        return true
    }

    /// The compile's contraction is `on` as a whole: written, or the
    /// default at a line level that fuses some type (_decide_contract).
    pub fn contract_line_on(self) -> bool {
        return !self._contract_unwritten() || self._contract == "on"
    }

    pub fn invocation(self) -> unsafe *clang::CompilerInvocation {
        return self._cinv.get()
    }

    fn vfs(self) -> llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem> {
        return self._vfs
    }

    /// the pragma lines around every ffi header region, phase A's
    /// PCH buffer and phase B's textual wrapper alike: see
    /// FlagTranslator::header_fp_pragmas.
    /// After startup() only: the probe that fills the C++ defaults runs
    /// there, under its mutex, and pool threads call this.
    pub fn header_fp_pragmas(self, open: *[string], close: *[string]) {
        // clang ignores float_control (C459W per region) on a target
        // without strict FP support unless the experimental flag forces it.
        var fc = true
        if self._ci != &null && self._ci->hasTarget() {
            fc = self._ci->getTarget().hasStrictFP() || self._ci->getLangOpts().ExpStrictFP != 0
        }

        FlagTranslator::header_fp_pragmas(
            self._cxx_contract,
            self._cxx_math_errno,
            self._contract,
            self._cfg.extra_cc1,
            fc,
            &*open,
            &*close,
        )
    }

    fn mem_fs(self) -> unsafe *llvm::vfs::InMemoryFileSystem {
        return self._mem.get()
    }

    pub fn oracle(self) -> unsafe *BuiltinsSet {
        if !self.ready() {
            return &null
        }

        if !self._oracle.ready() {
            return &null
        }

        return unsafe &self._oracle
    }

    /// the invocation for compiling one C or C++ source file to an
    /// object, on the same target and roots as Kairo's own codegen: a
    /// FRESH one from the shared cc1 arguments rather than a copy of
    /// the backend's. run_native() compiles it.
    ///
    /// a copy carries C++ LangOptions, and a .c file must get
    /// clang's C defaults. Only the runtime (Lib/rt) is built here;
    /// the user's C/C++ inputs go through clang's driver
    /// (ClangJobs). `extra` is appended after the shared
    /// arguments: the runtime's own header roots (the vendored
    /// mimalloc's include/), which no other TU may see. The user's
    /// -I / -D / -U (user_cc1) are not on it. Driver
    /// thread only: the argv bytes come from this backend's arena
    /// and a bad argument reports through the shared arg-parse
    /// engine. Null on failure.
    ///
    ///          `key`, when not null, receives every argument but the
    ///          trailing `-o <out>`, one per line: what the object's bytes
    ///          depend on besides the files it reads, so the driver's runtime
    ///          object cache (CompilerInstance::_compile_runtime) can key on
    ///          the exact line rather than a re-derivation of it that could
    ///          miss a flag. The output path is left out because it is a
    ///          per-build temp directory and does not reach the object; so
    ///          is the working directory, unless debug info or coverage
    ///          mapping records it.
    pub fn native_invocation(self,
                             const src:   string,
                             const out:   string,
                             const xlang: string,
                             is_c:        bool,
                             debug:       bool,
                             extra:       [string],
                             key:         *string) -> cxx::std::shared_ptr<clang::CompilerInvocation> {
        var none = cxx::std::shared_ptr<clang::CompilerInvocation>()
        self.startup()
        if !self.ready() {
            return none
        }

        var argv: llvm::SmallVector<kairo::std::ConstPtr<c_char>, 64>
        // Lib/rt is C/C++ source: it keeps clang's C/C++ FP defaults.
        self._cc1_common(&argv, is_c, false, debug)
        // The runtime is the allocator (mimalloc) and every program's hot
        // path: built at -O0 with the user's code, each allocation costs
        // several times what it does at -O2. So -O2 at least; a higher
        // level or a size level the user asked for is kept. cc1 takes the
        // last -O. Debug info comes with the target words, unless `debug` is
        // false.
        if self._cfg.opt_size == 0 && self._cfg.opt_level < 2 {
            var rt_fvec: i32 = if (self._cfg.vectorize) => (1) else => 0
            for var a in FlagTranslator::optimization(2, 0, rt_fvec, ClangSpelling::CC1) {
                self._arg(&argv, a)
            }
        }

        for *a in extra {
            self._arg(&argv, (*a))
        }

        // -std only for the languages it names: IR has none, and an ObjC or
        // OpenCL standard is not a C++ one.
        if xlang == "c" || xlang == "cpp-output" {
            self._arg(&argv, f"-std={self._cfg.c_std}")
        } else if xlang == "c++" || xlang == "c++-cpp-output" {
            self._arg(&argv, f"-std={self._cfg.cxx_std}")
        }

        // The debug-info compile unit's name, as clang's driver passes it;
        // without it the unit is `<stdin>` in the source's directory.
        self._arg(&argv, "-main-file-name")
        self._arg(&argv, Path::filename_of(src))
        self._arg(&argv, "-x")
        self._arg(&argv, xlang)
        self._arg(&argv, src)
        if !is_null_addr(key) {
            // The working directory reaches the line as the debug and
            // coverage compilation dirs (clang's driver adds them always),
            // but the object only records it under debug info or coverage
            // mapping. Left out otherwise, or every directory a program is
            // linked from would hold its own copy of the runtime.
            var dbg = false
            var cov = false
            for var i: usize = 0; i < argv.size(); ++i {
                var a = string(
                    unsafe ((argv[i] as unsafe *const u8) as *const u8),
                )

                if a.starts_with("-debug-info-kind=") {
                    dbg = true
                }

                if a == "-fcoverage-mapping" {
                    cov = true
                }
            }

            for var i: usize = 0; i < argv.size(); ++i {
                var a = string(
                    unsafe ((argv[i] as unsafe *const u8) as *const u8),
                )

                if !dbg && a.starts_with("-fdebug-compilation-dir") {
                    continue
                }

                if !cov && a.starts_with("-fcoverage-compilation-dir") {
                    continue
                }

                *key += a + "\n"
            }
        }

        self._arg(&argv, "-o")
        self._arg(&argv, out)
        // The whole line under -v: nothing else shows what the runtime was
        // built with (its -O is not the user's, see above).
        var line = "cc1"
        for var i: usize = 0; i < argv.size(); ++i {
            line += " " + string(
                unsafe ((argv[i] as unsafe *const u8) as *const u8),
            )
        }

        kairo::Logger::info(kairo::Logger::Stage::Driver, line)

        var inv = cxx::std::make_shared<clang::CompilerInvocation>()
        if !clang::CompilerInvocation::CreateFromArgs(
            &*inv.get(),
            llvm::ArrayRef<unsafe *const c_char>(argv),
            &*self._diags0.get(),
        ) {
            kairo::Logger::error(
                kairo::Logger::Stage::Driver,
                f"ClangBackend: cannot build an invocation for {src}",
            )

            return none
        }

        return inv
    }

    /// runs one native_invocation() to its object. Any thread.
    ///
    /// Own CompilerInstance and own printer, writing to `log`
    /// rather than stderr, so the runtime's files compile side by
    /// side and the caller prints what they said in input order.
    /// These files have no Kairo fid, so they are reported in
    /// clang's own format. The backend's VFS is only read here: no
    /// mount happens while native compiles run.
    pub fn run_native(self,
                      inv:        cxx::std::shared_ptr<clang::CompilerInvocation>,
                      @inout log: string) -> bool {
        var text: cxx::std::string
        var ok                     = false
        {
            var os = llvm::raw_string_ostream(&text)
            var printer = clang::TextDiagnosticPrinter(
                &os,
                &inv.get()->getDiagnosticOpts(),
            )

            var unsafe *ci = @cxx::new clang::CompilerInstance(inv)
            ci->setVirtualFileSystem(self._vfs)
            ci->createDiagnostics(unsafe &printer, false)
            // clang writes its count of the errors past the printer
            ci->setVerboseOutputStream(&os)
            if ci->hasDiagnostics() {
                ci->setTarget(
                    clang::TargetInfo::CreateTargetInfo(
                        &ci->getDiagnostics(),
                        &ci->getInvocation().getTargetOpts(),
                    ),
                )

                if ci->hasTarget() {
                    if lto_bitcode(inv.get()) {
                        var act = kairo::Float128Action<clang::EmitBCAction>()
                        ok = ci->ExecuteAction(&act) && ci->getDiagnostics().getNumErrors() == 0
                    } else {
                        var act = kairo::Float128Action<clang::EmitObjAction>()
                        ok = ci->ExecuteAction(&act) && ci->getDiagnostics().getNumErrors() == 0
                    }
                }
            }

            // The engine borrows the printer: the instance goes first.
            @cxx::delete ci
            os.flush()
        }

        (log) += string(
            unsafe ((text.data() as unsafe *const u8) as *const u8),
            text.size(),
        )

        return ok
    }

    /// a codegen TU's own VFS: the real file system under the
    /// in-memory layer of `m`.
    ///
    /// Any thread. The overlay is the TU's own; the layer is the one
    /// `m` shares once frozen (CodegenMounts::freeze), pushed
    /// through a proxy that keeps pushOverlay's working-directory
    /// write off it (Native/SharedVFS.k), else a fresh one for this
    /// call.
    pub fn codegen_vfs(self, m: *CodegenMounts) -> llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem> {
        // Files are read, never mapped (Native/UnmappedFS.hh): clang holds a
        // header's buffer to the end, and a mapping would keep the file from
        // being rewritten on Windows.
        var overlay = llvm::makeIntrusiveRefCnt<llvm::vfs::OverlayFileSystem>(
            kairo::native::unmapped_real_fs(),
        )

        if m->state() == MountState::Released {
            kairo::std::ice_fail(
                "ClangBackend::codegen_vfs after CodegenMounts::release()",
            )
        }

        if m->state() == MountState::Frozen {
            overlay->pushOverlay(shared_layer_view(m->shared_layer()))
        } else {
            var mem = m->layer()
            overlay->pushOverlay(
                llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem>(mem),
            )
        }

        var fs: llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem> = llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem>(
            overlay,
        )

        return fs
    }

    fn csm(self) -> unsafe *clang::SourceManager {
        if self._ci == &null || !self._started {
            return &null
        }

        return unsafe &self._ci->getSourceManager()
    }

    /// # Startup (pool task, group CLANG_STARTUP_GROUP)

    /// All of clang's expensive one-time setup. Idempotent and mutex-guarded
    /// against itself; no other task touches clang state off-thread.
    pub fn startup(self) {
        var lock = kairo::std::LockGuard(self._mu)
        self._startup_locked()
    }

    /// # Internals

    /// The cc1 argv of the shared invocation, which every compile copies.
    /// One builder for _startup_locked and invocation_args, so what
    /// --print-clang-args shows is what runs.
    priv fn _shared_argv(self, argv: *llvm::SmallVector<kairo::std::ConstPtr<c_char>, 64>) {
        self._cc1_common(argv, false, true, true)
        self._arg(&*argv, f"-std={self._cfg.cxx_std}")

        // Placeholder input; per-TU runs replace FrontendOpts.Inputs with the
        // injected in-memory buffer before ExecuteAction.
        self._arg(&*argv, "-x")
        self._arg(&*argv, "c++")
        self._arg(&*argv, "<injected>")
    }

    /// the shared invocation's cc1 arguments, for --print-clang-args.
    ///
    /// the argv _startup_locked parses, then each configured
    /// -include, which the backend hands to the preprocessor options
    /// directly and cc1 would take as the flag. Nothing is started.
    pub fn invocation_args(self) -> [string] {
        var argv: llvm::SmallVector<kairo::std::ConstPtr<c_char>, 64>
        self._shared_argv(&argv)
        var out: [string]
        for var i: usize = 0; i < argv.size(); ++i {
            out.push(
                string::from_bytes_unchecked(
                    unsafe ((argv[i] as unsafe *const u8) as *const u8),
                    strlen(argv[i]),
                ),
            )
        }

        for *inc in self._cfg.includes {
            out.push("-include")
            out.push(inc->copy())
        }

        return out
    }

    /// The words of the shared line that decide which header a Kairo unit
    /// finds and which macros it sees: the user's directories and macros, the
    /// runtime root and what CPATH and its like name, the sysroot's roots, in
    /// the line's order
    pub fn header_words(self) -> [string] {
        var out = copy_strings(self._cfg.user_cc1)
        for *w in self._cfg.late_cc1 {
            out.push(w->copy())
        }

        for *w in self.sysroot_words(false, ClangSpelling::CC1, []) {
            out.push(w->copy())
        }

        return out
    }

    priv fn _arg(self,
                 @inout argv: llvm::SmallVector<kairo::std::ConstPtr<c_char>, 64>,
                 const s:     string) {
        argv.push_back(
            llvm::StringSaver(&self._owned).save(kairo::sref(s)).data(),
        )
    }

    /// the cc1 arguments clang's own driver derives from the triple
    /// alone: CPU, features, ABI, float ABI, char signedness,
    /// exception model, init/atexit and unwind-table defaults.
    ///
    /// cc1 has no defaults of its own for any of these, and there is
    /// no driver here: without them armhf compiled as soft-float,
    /// riscv64 as lp64, i686 without SSE2 (so no _Float16 or __bf16),
    /// and char was signed on ARM and RISC-V. Each is an ABI break
    /// against the sysroot's C libraries. So the driver is run once,
    /// for this triple, and its cc1 line is filtered to the flags
    /// that decide the target. A table here would
    /// drift from clang.
    ///
    ///          The MSVC language-mode flags (-fms-extensions,
    ///          -fms-compatibility[-version=], -fms-volatile) are taken too:
    ///          the CRT and SDK headers do not parse without them. They are
    ///          LangOpts, so Kairo's own lowered C++ parses in that mode as
    ///          well, as it would under clang-cl. -fgnuc-version comes from
    ///          the driver for the same reason: it omits it for MSVC, and a
    ///          __GNUC__ beside _MSC_VER sends those headers down GCC paths.
    ///          The probe carries -std so standard-dependent defaults
    ///          (-fdelayed-template-parsing before C++20) match the TU's,
    ///          and -g with its modifiers so the debug format is the
    ///          driver's call: CodeView on MSVC, DWARF tuned for gdb or
    ///          lldb elsewhere, standalone info kind on Darwin.
    ///          --mcpu still wins: extra_cc1 comes later and cc1 takes the
    ///          last -target-cpu.
    /// The driver's cc1 line for this target and the build's driver words.
    /// Empty when the driver gives none.
    priv fn _probe_cc1(self) -> [string] {
        var owned: llvm::BumpPtrAllocator ///< argv bytes, for this call (see _owned).
        var dargv: llvm::SmallVector<kairo::std::ConstPtr<c_char>, 8>
        var words: [string]
        words.push("clang")
        words.push("--target=" + self._clang_triple())
        words.push(f"-std={self._cfg.cxx_std}")
        for var w in FlagTranslator::isa_driver(self._clang_triple()) {
            words.push(w.copy())
        }

        for *w in self._cfg.driver_words {
            words.push(w->copy())
        }

        var macro_triple = self._clang_triple()
        var macro_info = FlagTranslator::macros_for(
            self._cfg.debug_macros,
            macro_triple,
        )

        for var w in FlagTranslator::debug_driver(self._cfg.debug_info, self._cfg.dwarf_version,
                                                      macro_info, self._cfg.embed_source) {
            words.push(w.copy())
        }

        words.push("-fsyntax-only")
        words.push("-x")
        words.push("c++")
        words.push("-")
        for *w in words {
            dargv.push_back(
                llvm::StringSaver(&owned).save(kairo::sref(*w)).data(),
            )
        }

        var cc1:  cxx::std::vector<cxx::std::string>
        var opts: clang::CreateInvocationOptions
        opts.CC1Args = unsafe &cc1
        var inv = clang::createInvocation(
            llvm::ArrayRef<unsafe *const c_char>(dargv),
            opts,
        )

        var out: [string]
        for var i: usize = 0; i < cc1.size(); ++i {
            out.push(
                string(
                    unsafe ((cc1[i].data() as unsafe *const u8) as *const u8),
                    cc1[i].size(),
                ),
            )
        }

        return out
    }

    priv fn _driver_target_args(self) -> [string] {
        if self._target_known {
            return copy_strings(self._target_args)
        }

        self._target_known = true

        var cc1 = self._probe_cc1()
        if cc1.is_empty() {
            kairo::Logger::error(
                kairo::Logger::Stage::Driver,
                f"ClangBackend: clang's driver gave no cc1 line for {self._cfg.triple} (a bad --march fails this probe); compiling without target defaults",
            )

            return copy_strings(self._target_args)
        }

        // C++'s FP defaults, before the filter drops them: an ffi header
        // region is put back to these (header_fp_pragmas).
        for var i: usize = 0; i < cc1.size(); ++i {
            var a        = cc1[i].copy()
            var contract = "-ffp-contract="
            if a.starts_with(contract) {
                self._cxx_contract = a[contract.size()..].copy()
            }

            if a == "-fmath-errno" {
                self._cxx_math_errno = true
            }
        }

        // Which of the driver's cc1 words decide the target is the
        // translator's call (FlagTranslator::probe_filter).
        var pic = FlagTranslator::names_pic(self._cfg.driver_words)
        for var a in FlagTranslator::probe_filter(cc1, pic) {
            self._target_args.push(a.copy())
        }

        // The user's feature words follow the driver's defaults on the line
        // and must win over them in the backend as they do in Sema's query
        // (feature_fixups). A line with no words of the user's is clang's
        // own and already agrees.
        var user_feats = false
        for *a in self._cfg.extra_cc1 {
            user_feats = user_feats || *a == "-target-feature"
        }

        var cpu   = ""
        var feats = ""
        if user_feats && self._line_target(&cpu, &feats) {
            self._feature_fixups = feature_fixups(
                self._clang_triple(),
                cpu,
                feats,
            )
        }

        self._contract = self._decide_contract()
        return copy_strings(self._target_args)
    }

    /// The compile line's CPU and feature words, in line order: the last
    /// -target-cpu and every -target-feature of the driver probe and of
    /// extra_cc1. False under -msoft-float.
    priv fn _line_target(self, cpu: *string, feats: *string) -> bool {
        var words = copy_strings(self._target_args)
        for *a in self._cfg.extra_cc1 {
            words.push(a->copy())
        }

        for var i: usize = 0; i < words.size(); ++i {
            if words[i] == "-msoft-float" {
                return false
            }

            if i + 1 >= words.size() {
                continue
            }

            if words[i] == "-target-cpu" {
                *cpu = words[i + 1].copy()
            } else if words[i] == "-target-feature" {
                if !feats->is_empty() {
                    *feats += ","
                }

                *feats += words[i + 1].copy()
            }
        }

        return true
    }

    /// Kairo's default contraction on this target: `on` where the target
    /// has a fused multiply-add for f32 or f64, `off` elsewhere.
    ///
    /// Without the instruction LLVM lowers a contracted `llvm.fmuladd` to a
    /// multiply and an add when it runs, but constant folding evaluates it
    /// as one fused operation, so the same expression could round two ways
    /// in one program; `off` rounds every evaluation alike and leaves the
    /// pair to the optimizer. The test per architecture and type is
    /// subtarget_fuses; wasm and MIPS never fuse a scalar.
    ///
    /// The CPU and features are the compile line's own (_line_target), so
    /// --march, --mcpu and --mfeatures all count.
    priv fn _decide_contract(self) -> string {
        var cpu   = ""
        var feats = ""
        if !self._line_target(&cpu, &feats) {
            return "off"
        }

        var triple = self._clang_triple()
        var fuses = subtarget_fuses(triple, cpu, feats, false, false)
            || subtarget_fuses(triple, cpu, feats, true, false)
        return if (fuses) => ("on") else => "off"
    }

    /// the header-search model and the sysroot's required macros,
    /// in either spelling: kairo's own cc1 line (_cc1_common) and the
    /// clang driver line C/C++ inputs compile with (ClangJobs) search
    /// exactly the same roots, in the same order.
    ///
    /// ONE explicit model for every target, the host included.
    /// clang is told exactly which roots to search and never falls
    /// back to whatever the machine has: the roots are exactly
    /// --sysroot and --resource-dir, never discovered
    /// (CompilerInstance::initialize copies them), and the same
    /// layout is what every sysroot's SYSROOT.toml declares (include_dirs
    /// = include/c++/v1, include; cc_isolation = -nostdlibinc
    /// -nostdinc++).
    ///
    ///            <sysroot>/include/c++/v1   libc++
    ///            <resource>/include         clang builtins (stddef.h, intrinsics)
    ///            <sysroot>/include          libc
    ///
    ///          A root that did not resolve is left out rather than guessed;
    ///          the resolver has already logged which one and why. `is_c`
    ///          leaves libc++ off: its C-named wrappers (<stdlib.h>,
    ///          <stddef.h>) are C++ headers, and C must reach the libc and
    ///          clang builtin ones directly.
    ///
    ///          The sysroot's -D macros are here, not per TU: every compile
    ///          copies this invocation, and the header-set PCH reader rejects
    ///          a predefines mismatch.
    ///
    ///          `user`: the user's own driver words for this line (--cxx-flags).
    ///          Their -nostdinc / -nostdlibinc / -nostdinc++ turn off the
    ///          standard roots as they do under clang: -nostdinc every root
    ///          and the builtins, -nostdlibinc every root but the builtins,
    ///          -nostdinc++ libc++. kcc's own isolation words are left off
    ///          when the user's already imply them: under -nostdinc clang's
    ///          driver never reads -nostdlibinc / -nostdinc++ and warns both
    ///          unused. Empty for the cc1 line.
    pub fn sysroot_words(self, is_c: bool, sp: ClangSpelling, const user: [string]) -> [string] {
        var o:     [string]
        var cc1             = sp == ClangSpelling::CC1
        var sr              = self._cfg.sysroot.copy()
        var rd              = self._cfg.resource_dir.copy()
        var no_all          = "-nostdinc" in user
        var no_lib          = no_all || ("-nostdlibinc" in user)
        var no_cxx          = no_lib || ("-nostdinc++" in user)
        if !no_lib {
            o.push(if (cc1) => ("-nostdsysteminc") else => "-nostdlibinc")
        }

        if !no_cxx {
            o.push("-nostdinc++")
        }

        if !rd.is_empty() {
            o.push("-resource-dir")
            o.push(rd.copy())
        }

        var kinds: [u8]
        var roots       = self._system_roots(is_c, &kinds)
        for var i: usize = 0; i < roots.size(); ++i {
            var k = kinds[i]
            if (k == ROOT_CXX_LIB && no_cxx)
                || (k == ROOT_C_LIB && no_lib)
                || (k == ROOT_BUILTINS && no_all) {
                continue
            }

            o.push("-isystem")
            o.push(roots[i].copy())
        }

        // The host dirs and the SDK frameworks are system roots too.
        if !no_lib {
            for *d in self._cfg.after_dirs {
                o.push("-idirafter")
                o.push(d->copy())
            }

            // Those dirs sit beside a sysroot on purpose; clang reads any
            // /usr/include next to a --sysroot as a cross-compile accident and
            // says so under -Weverything (-Wpoison-system-directories).
            if !self._cfg.after_dirs.is_empty() {
                o.push("-Wno-poison-system-directories")
            }

            for *d in self._cfg.framework_dirs {
                o.push("-iframework")
                o.push(d->copy())
            }
        }

        if !sr.is_empty() {
            o.push("-isysroot")
            o.push(sr.copy())
        }

        // The driver also anchors its toolchain search (crt, gcc install
        // detection) on --sysroot; without it that search is the host's.
        if !cc1 && !sr.is_empty() {
            o.push(f"--sysroot={sr}")
        }

        // The driver adds the builtin directory itself, as an internal
        // system root; cc1 has to be told (builtin <stdint.h> -> uintptr_t).
        if cc1 && !rd.is_empty() {
            o.push("-internal-isystem")
            o.push(f"{rd}/include")
        }

        for *d in self._cfg.defines {
            o.push(f"-D{(*d)}")
        }

        return o
    }

    /// The roots sysroot_words passes as -isystem, in its order: libc++
    /// (left off when `is_c`), the clang builtins, the C library. `kinds`
    /// gets one entry per root: ROOT_CXX_LIB, ROOT_BUILTINS or ROOT_C_LIB.
    priv fn _system_roots(self, is_c: bool, @inout kinds: [u8]) -> [string] {
        var o: [string]
        var sr          = self._cfg.sysroot.copy()
        var rd          = self._cfg.resource_dir.copy()
        kinds.clear()
        var declared = !self._cfg.include_dirs.is_empty() || !self._cfg.cxx_include_dirs.is_empty()
        if !is_c {
            if declared {
                for *d in self._cfg.cxx_include_dirs {
                    o.push(d->copy())
                    kinds.push(ROOT_CXX_LIB)
                }
            } else if !sr.is_empty() {
                o.push(f"{sr}/include/c++/v1")
                kinds.push(ROOT_CXX_LIB)
            }
        }

        if !rd.is_empty() {
            o.push(f"{rd}/include")
            kinds.push(ROOT_BUILTINS)
        }

        if declared {
            for *d in self._cfg.include_dirs {
                o.push(d->copy())
                kinds.push(ROOT_C_LIB)
            }
        } else if !sr.is_empty() {
            o.push(f"{sr}/include")
            kinds.push(ROOT_C_LIB)
        }

        return o
    }

    /// the toolchain's own library roots: `cxx_lib` the C++ standard
    /// library's (libc++), else the C library's and the clang
    /// builtins'.
    ///
    /// A subset of _system_roots, never a -I, -idirafter or
    /// framework directory, and never a host directory: with no
    /// --sysroot (--native) the C library roots are the host's
    /// /usr/include, which holds third-party headers beside libc,
    /// so none counts. MoveCheck exempts a function with no visible
    /// body declared under one of these (Compiler/Spec/
    /// Ownership.md, "C++ bodies").
    pub fn library_roots(self, cxx_lib: bool) -> [string] {
        var kinds: [u8]
        var all             = self._system_roots(false, &kinds)
        var o:     [string]
        for var i: usize = 0; i < all.size(); ++i {
            var k = kinds[i]
            if cxx_lib && k == ROOT_CXX_LIB {
                o.push(all[i].copy())
            } else if !cxx_lib && k == ROOT_BUILTINS {
                o.push(all[i].copy())
            } else if !cxx_lib && k == ROOT_C_LIB && !self._cfg.sysroot.is_empty() {
                o.push(all[i].copy())
            }
        }

        return o
    }

    /// A TU that declares a runtime array is compiled with stack-clash
    /// probing, so a stack limit a hook got wrong faults at the guard page
    /// instead of stepping over it: on Linux and the BSDs, whose thread
    /// stacks have one. Windows probes every frame anyway; macOS maps a
    /// thread's stack whole; wasm32 and bare metal have no guard page.
    pub fn probes_runtime_arrays(self) -> bool {
        if self._cfg.no_stack_clash {
            return false
        }

        var tri = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self._cfg.triple)),
        )

        return tri.isOSLinux()
            || tri.isOSFreeBSD()
            || tri.isOSNetBSD()
            || tri.isOSOpenBSD()
            || tri.isOSDragonFly()
    }

    /// The effective target triple every compile in this build uses.
    pub fn triple(self) -> string {
        return self._cfg.triple.copy()
    }

    /// The words a file's `@set_file_target` string `text` adds to every
    /// compile of that file (Subtarget::line_words); "" for none.
    pub fn file_line_words(self, const text: string) -> string {
        return line_words(text, self._cfg.triple)
    }

    /// The features a TU compiled with the feature words `words` has that
    /// the compile line lacks, sorted: empty for a line that adds nothing
    /// (`avx2` in an `x86-64-v3` build, every line on wasm32), whose file is
    /// an ordinary TU. `base` gets the compile line's own. After startup().
    pub fn line_level_adds(self, const words: string, @inout base: [string]) -> [string] {
        var        out: [string]
        var unsafe *o            = self.oracle()
        if o == &null {
            return out
        }

        var cpu  = o->target_cpu()
        var feat = o->target_features()
        (base) = subtarget_features(self._cfg.triple, cpu, feat)
        if words.is_empty() {
            return out
        }

        for var n in subtarget_features(self._cfg.triple, cpu, join_words(feat, words)) {
            if !(n in base) {
                out.push(n.copy())
            }
        }

        return out
    }

    /// The sysroot's clang_triple, "" when its SYSROOT.toml has none.
    pub fn sysroot_clang_triple(self) -> string {
        return self._cfg.clang_triple.copy()
    }

    /// The sysroot's extra_cflags (sysroot_cflags) for a C/C++ input's
    /// driver line.
    pub fn sysroot_cflags(self) -> [string] {
        return copy_strings(self._cfg.sysroot_cflags)
    }

    /// The triple clang's words carry: the sysroot's own clang_triple when
    /// it names one, else derived from the build's triple. The sysroot's
    /// spelling still goes through FlagTranslator::clang_triple: its
    /// wasm32-unknown-wasi names the compiler-rt dir, and clang wants wasip1.
    priv fn _clang_triple(self) -> string {
        if !self._cfg.clang_triple.is_empty() {
            return FlagTranslator::clang_triple(self._cfg.clang_triple.copy())
        }

        return FlagTranslator::clang_triple(self._cfg.triple.copy())
    }

    /// Whether host env search paths are dropped from driver lines.
    fn strip_env(self) -> bool {
        return self._cfg.strip_env
    }

    /// The printer clang's own diagnostics go to (C/C++ inputs have no Kairo
    /// fid, so they are reported in clang's format). Null before startup().
    fn printer(self) -> unsafe *clang::TextDiagnosticPrinter {
        return self._printer
    }

    /// The engine clang's driver and cc1 argument parsing report through.
    fn arg_diags(self) -> unsafe *clang::DiagnosticsEngine {
        return self._diags0.get()
    }

    /// the cc1 arguments every clang compile in this build shares:
    /// target, object emission, the explicit header-search model,
    /// platform extras and the user's -W policy. The Kairo backend and
    /// native .c/.cpp compiles both start here, so they cannot drift
    /// onto different targets or roots.
    ///
    /// `is_c` leaves libc++ off the search path: its C-named
    /// wrappers (<stdlib.h>, <stddef.h>) are C++ headers, and C
    /// must reach the libc and clang builtin ones directly.
    /// `kairo`: the line Kairo's own code compiles with (and every header
    /// set, whose PCH must match it), as opposed to Lib/rt's C/C++.
    /// `debug` false leaves the debug-info words out of the target words.
    priv fn _cc1_common(self,
                        argv:    *llvm::SmallVector<kairo::std::ConstPtr<c_char>, 64>,
                        is_c:    bool,
                        kairo_v: bool,
                        debug:   bool) {
        self._arg(&*argv, "-triple")
        self._arg(&*argv, self._clang_triple())
        for var a in self._driver_target_args() {
            if !debug && FlagTranslator::is_debug_info_word(a) {
                continue
            }

            self._arg(&*argv, a)
        }

        // Kairo's i128 and f128 exist on every target. clang offers __int128
        // only at 64-bit pointer width unless told; the backend expands it
        // (and compiler-rt's tf routines need it) on 32-bit targets too.
        self._arg(&*argv, "-fforce-enable-int128")
        // C++ lets the optimizer assume a side-effect-free loop terminates
        // and delete it; Kairo makes no such promise. `loop {}` as a
        // firmware idle or a spin on a register must stay a loop.
        self._arg(&*argv, "-fno-finite-loops")
        self._arg(&*argv, "-emit-obj")

        // Header search and the sysroot's macros: the one root model,
        // shared with C/C++ inputs (sysroot_words says why it is explicit).
        var none: [string]
        for var a in self.sysroot_words(is_c, ClangSpelling::CC1, none) {
            self._arg(&*argv, a)
        }

        // Kairo's FP semantics, ahead of extra_cc1 so the user's own FP
        // flags (cc1 takes the last) still win. _driver_target_args, above,
        // has decided the contraction.
        if kairo_v {
            for var a in FlagTranslator::kairo_fp_cc1(self._contract) {
                self._arg(&*argv, a)
            }
        }

        // Devirtualization clang leaves off by default, both semantics-
        // preserving: a speculative direct call guarded by a vtable compare,
        // and vtables emitted in every TU that can see them, so more calls
        // resolve. Not -fstrict-enums (a C enum from a header may hold flag
        // combinations); -fstrict-vtable-pointers is -O4's, from
        // FlagTranslator::codegen with its reasoning. Above -O0 only, and
        // ahead of extra_cc1 so the user's -fno-... still wins.
        // --disable-kairo-pass=spec-devirt drops the speculative flag as
        // well: the Kairo pass versions sites with several targets, and
        // clang's own pass (this flag) the sites with one.
        if !is_c && (self._cfg.opt_level > 0 || self._cfg.opt_size > 0) {
            var spec_off = false
            for *n in self._cfg.kairo_pass_off {
                if *n == "spec-devirt" {
                    spec_off = true
                }
            }

            if !spec_off {
                self._arg(&*argv, "-fdevirtualize-speculatively")
            }

            self._arg(&*argv, "-fforce-emit-vtables")
        }

        // The address-significance table safe ICF needs (the linker folds
        // only what no one takes the address of; Config/Linker.k turns ICF
        // on above -O0): where clang's own driver emits it, ELF and COFF
        // minus Android, NetBSD, PS4 and VE. Harmless without ICF.
        var tri = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self._cfg.triple)),
        )

        if (tri.isOSBinFormatELF() || tri.isOSBinFormatCOFF())
            && !tri.isAndroid()
            && !tri.isOSNetBSD()
            && !tri.isPS4()
            && tri.getArch() != llvm::Triple::ve {
            self._arg(&*argv, "-faddrsig")
        }

        // Not -mconstructor-aliases, though clang's own driver passes it on
        // most targets: with it the complete constructor becomes an alias of
        // the base one, and the base-object constructor of a Kairo template
        // (Uninitialized<T> in destroy) stopped inlining; Tests/alloc/perf.k
        // and the container perf pins went from no call to one.
        for *a in self._cfg.extra_cc1 {
            self._arg(&*argv, (*a))
        }

        for *a in self._feature_fixups {
            self._arg(&*argv, "-target-feature")
            self._arg(&*argv, (*a))
        }

        // The user's -I / -D / -U are for Kairo's code and the C++ headers it
        // imports. The runtime compiles without them: a user header named
        // like a system one (sys/mman.h, linux/kernel.h) would shadow it
        // inside mimalloc, and a user -D would rewrite the runtime's code.
        if kairo_v {
            // -Wpsabi warns that a wide vector's by-value form depends on a
            // feature. In Kairo's code the lane rules already refuse every
            // such crossing or proved both sides agree, so the warning only
            // repeats a checked case in backend spelling. C/C++ inputs keep it.
            self._arg(&*argv, "-Wno-psabi")
            // Which parameter lists `main` takes is Sema's rule
            // (_check_main_shape); -Wmain would refuse a lone count again
            self._arg(&*argv, "-Wno-main")
            // a runtime array's stack storage is a byte VLA, which C++
            // calls an extension; Kairo's own rules already checked it
            self._arg(&*argv, "-Wno-vla-cxx-extension")
            // `[x; N]` of a constant is one designator for the N elements,
            // which C++ calls an extension
            self._arg(&*argv, "-Wno-c99-designator")
            for *a in self._cfg.user_cc1 {
                self._arg(&*argv, (*a))
            }
        }

        for *a in self._cfg.late_cc1 {
            self._arg(&*argv, (*a))
        }

        // Optimization level, as cc1 flags rather than CodeGenOpts fields:
        // cc1's own parsing then sets everything that hangs off the level
        // (OptimizationLevel, OptimizeSize, the inliner mode, LangOpts
        // Optimize/OptimizeSize, no optnone above -O0) in step. Here, not per
        // TU, because every compile copies this invocation: the header-set
        // PCHs (whose reader rejects an __OPTIMIZE__ mismatch), the native
        // runtime objects and every TU's codegen run alike, so builtin,
        // std and the user's code are always built at one level.
        var fvec: i32 = if (self._cfg.vectorize) => (1) else => 0
        for var a in FlagTranslator::optimization(self._cfg.opt_level, self._cfg.opt_size, fvec, ClangSpelling::CC1) {
            self._arg(&*argv, a)
        }

        // (The vectorizers come with the level: FlagTranslator::optimization
        // says why kairo asks for them at every level above -O0.)

        // User diagnostic policy for clang-sourced diagnostics: -W<grp> (enable),
        // -Wno-<grp> (silence). Resolved from Kairo C-codes to clang warning
        // groups by the driver. Injected here so clang honours them at analysis
        // time, not just post-hoc at emit. The runtime compiles inside the
        // user's build on a cold cache, and none of them is about its text
        if kairo_v {
            for *a in self._cfg.wargs {
                self._arg(&*argv, (*a))
            }
        }
    }

    /// hands the invocation's -mllvm words to LLVM's option parser.
    ///
    /// CreateFromArgs only RECORDS them in FrontendOptions::LLVMArgs;
    /// the parse is done by clang's cc1_main (ExecuteCompilerInvocation),
    /// which this backend never goes through, so without this every
    /// --mllvm (and the flags lowered to one) would be accepted and
    /// dropped. Once per process: the options are global state.
    ///
    /// ### Returns
    /// false when LLVM rejected a word; LLVM has printed why.
    priv fn _apply_llvm_args(self) -> bool {
        // Errors go to a stream and come back as false: without one LLVM calls
        // exit(1), here on a pool thread, for a mistyped --mllvm word.
        if !parse_llvm_args(
            self._cinv.get()->getFrontendOpts().LLVMArgs,
            "kairo (LLVM option parsing)",
            kairo::sref(r"kairo"),
            unsafe &llvm::errs(),
            &null,
        ) {
            kairo::Logger::error(
                kairo::Logger::Stage::Driver,
                "ClangBackend: an --mllvm word was not accepted by LLVM",
            )

            return false
        }

        return true
    }

    priv fn _startup_locked(self) {
        if self._started || self._failed {
            return
        }

        llvm::InitializeNativeTarget()
        llvm::InitializeNativeTargetAsmPrinter()

        // Files are read, never mapped (Native/UnmappedFS.hh): clang holds a
        // header's buffer to the end, and a mapping would keep the file from
        // being rewritten on Windows.
        var overlay = llvm::makeIntrusiveRefCnt<llvm::vfs::OverlayFileSystem>(
            kairo::native::unmapped_real_fs(),
        )

        self._mem = llvm::makeIntrusiveRefCnt<llvm::vfs::InMemoryFileSystem>()
        overlay->pushOverlay(
            llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem>(self._mem),
        )

        self._vfs = llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem>(overlay)
        self._printer = @cxx::new clang::TextDiagnosticPrinter(
            &llvm::errs(),
            &self._diag_opts,
        )

        // Standalone engine for cc1 arg parsing; the CI builds its own below.
        self._diags0 = clang::CompilerInstance::createDiagnostics(
            &*self._vfs.get(),
            &self._diag_opts,
            self._printer,
            false,
        )

        // cc1 argv: mirrors what `clang --target=<triple> -###` emits for the
        // configured sysroot target setup, predefines, header search all
        // come from CreateFromArgs instead of hand-set option fields.
        var argv: llvm::SmallVector<kairo::std::ConstPtr<c_char>, 64>

        self._shared_argv(&argv)

        self._cinv = cxx::std::make_shared<clang::CompilerInvocation>()

        if !clang::CompilerInvocation::CreateFromArgs(
            &*self._cinv.get(),
            llvm::ArrayRef<unsafe *const c_char>(argv),
            &*self._diags0.get(),
        ) {
            kairo::Logger::error(
                kairo::Logger::Stage::Driver,
                "ClangBackend: CompilerInvocation::CreateFromArgs failed",
            )

            self._failed = true
            return
        }

        // A rejected word fails the startup HERE, like every other failure in
        // this function: carrying on built the instance and the oracle and set
        // _started, so the backend was failed and started at once and csm()
        // answered for a backend ready() refused.
        if !self._apply_llvm_args() {
            self._failed = true
            return
        }

        // -include names travel via the predefines buffer.
        for *inc in self._cfg.includes {
            self._cinv.get()->getPreprocessorOpts().Includes.push_back(
                kairo::std::to_std_string(*inc),
            )
        }

        self._ci = @cxx::new clang::CompilerInstance(self._cinv)
        if !setup_diagnostics(self._ci, self._vfs, self._printer, false) {
            self._failed = true
            return
        }

        if !setup_target(self._ci) {
            kairo::Logger::error(
                kairo::Logger::Stage::Driver,
                f"ClangBackend: no target for triple '{self._cfg.triple}'",
            )

            self._failed = true
            return
        }

        // Persistent FileManager + SourceManager: the whole point. Header
        // ContentCaches and Kairo fid buffers load once for the batch.
        self._ci->createFileManager()
        self._ci->createSourceManager()

        // No locmap wiring here: ClangLocMap binds its SourceManager in
        // rebind(), inside the action window. Binding at startup would only
        // be meaningful if registration also happened outside the window, and
        // FileIDs registered there go stale.
        self._started = true

        // Failure is not fatal: every builtin then misses into R020E.
        if !self._oracle.build(self._cinv.get(), self._vfs, self._printer) {
            kairo::Logger::info(
                kairo::Logger::Stage::Driver,
                "ClangBackend: builtin oracle unavailable",
            )
        }

        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"ClangBackend: started (triple={self._cfg.triple})",
        )
    }
}
