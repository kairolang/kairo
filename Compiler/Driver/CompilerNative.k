/// --- The Kairo Project ---------------------- Driver/CompilerNative.k --- ///
///
///   CompilerInstance, part: native objects. What clang compiles beside
///   the Kairo TUs: the runtime (Lib/rt), started early on the pool during
///   Sema and joined before the link, and the C/C++/ObjC/IR inputs
///   through clang's in-process driver. An `extend` of the class in
///   CompilerInstance.k (Driver/module.k).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/ADT/StringExtras.h"
ffi "c++" import "clang/Frontend/FrontendActions.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "vector"
ffi "c++" import "memory"
ffi "c++" import "system_error"

import API::FS::LinkFS
import API::Text::LinkText
import AST::LangItems::{
    HandlerKind,
    LowerTargets,
}
import Codegen::Backend::CodegenAction::{
    EmitKind,
    sema_agree_reports,
}
import Codegen::Backend::SemaAgreeReport::agree_emit
import Command::FlagTranslator::{
    ClangSpelling,
    FlagTranslator,
}
import Config::LibraryRoots::{
    BUILTIN_ROOT,
    OS_ROOT,
    library_roots,
}
import Config::Linker::LinkerOptions
import Config::ResourceLayout::ResourceLayout
import Diagnostic::Engine::DiagEngine
import Diagnostic::Registry::DiagID
import Driver::CompilerCache
import Driver::CompilerInstance::CompilerInstance
import Driver::CompilerLink
import Driver::CompilerSetup
import Driver::Dependencies::dependencies_of
import Driver::InputKinds::{
    InputClass,
    InputKind,
    classify_input,
}
import Driver::KairoIncludes::DriverIncludeSource
import Interop::Clang::ClangBackend::{
    ClangBackend,
    NATIVE_GROUP,
}
import Interop::Clang::ClangJobs::ClangJobs
import Interop::Clang::Subtarget::{
    join_words,
    subtarget_features,
}
import Location::SourceManager::SourceManager
import Native::TimeReport::TimeReport
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Support::Ascii::copy_strings
import Support::FileIO::FileSystem::FileType
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import Sysroot::Share::ShareTree
import std::env
import std::io

/// Orders by path.
fn input_kind_before(a: *const InputKind, b: *const InputKind) -> Ordering {
    return a->path <=> b->path
}

extend CompilerInstance {
    /// the runtime's C/C++ sources (Lib/rt), when Kairo objects were
    /// emitted, into <dir>/kairo/<stem>.o beside kairo/std.o.
    ///
    /// On the hand-built cc1 line (ClangBackend::native_invocation and run_native),
    /// not clang's driver: the runtime is Kairo's own code and is
    /// built exactly as Kairo's TUs are (int128, no finite loops,
    /// Kairo's exception model). Runtime objects never take -o.
    ///
    ///          Each object is taken from the toolchain's runtime cache
    ///          (_rt_cache_dir) when an entry for its exact cc1 line and
    ///          inputs is there, and stored into it after a compile: without
    ///          it every link rebuilt mimalloc at -O2, 1.6 s of a 2 s
    ///          trivial program. Copied in and out rather than linked from
    ///          the cache, so a link never holds a file another run may
    ///          replace or collect, and --kairo-lib's private build
    ///          directory still holds its own objects.
    ///
    /// compiles the runtime's C sources (Lib/rt) to objects, for the
    /// link: _start_runtime unless it already ran, then _finish_runtime.
    ///
    /// The runtime depends on no Kairo source, so the batch starts it
    /// as soon as the first action reaches Sema (prestart_runtime),
    /// on pool threads that the serial Sema leaves idle. A cache miss
    /// (every first link after a compiler rebuild, about 4 s of -O2
    /// compiles) then overlaps Sema instead of sitting on the critical
    /// path. The objects, logs and cache stores are the same either way.
    prot fn _compile_runtime(self) -> bool {
        if !self._rt_started {
            if !self._start_runtime(self._runtime_sources()) {
                return false
            }
        }

        return self._finish_runtime()
    }

    /// Compiles the runtime files a run takes that takes neither the whole
    /// runtime nor the Kairo library: a link with no Kairo code, or the bare
    /// flags. `objects` are the run's own, `emits` whether Kairo code is
    /// among them.
    ///
    /// The files the inputs name (_named_runtime) join lazily. One only offered
    /// is no part the link is known to need, so its failed compile is not
    /// the run's; what the link then lacks lld reports. Under the bare
    /// flags the start code and the helpers of _runtime_sources stay in the
    /// list, for a run with Kairo code and for a link of objects.
    ///
    /// Under --heaplib=kairo the heap object is linked eagerly: on ELF and
    /// wasm mimalloc's definitions of malloc, free and operator new replace
    /// the C library's (on MinGW operator new and delete only), and win even
    /// when no object of the program references malloc before the C library
    /// is searched. Where floats are soft their helpers come too, each for
    /// the link that names it: the C library's archive has the same names and
    /// reads the operands from SSE registers.
    prot fn _compile_runtime_parts(self, const objects: [string], emits: bool) -> bool {
        var offered: [string]
        var named             = self._named_runtime(objects, &offered)
        var rest              = emits || self._bare_object_link()
        var heap              = self._wants_heap_only()
        var helpers: [string]
        if self._wants_soft_helpers() || (heap && self.invocation()->soft_float()) {
            helpers = self._builtins_sources()
        }

        if named.is_empty() && offered.is_empty() && !rest && !heap && helpers.is_empty() {
            return true
        }

        var parts: [InputKind]
        for *k in self._runtime_sources() {
            var stem = Path(k->path).stem()
            if stem in named
                || stem in offered
                || (heap && stem == ResourceLayout::rt_heap_stem())
                || k->path in helpers
                || (rest && !ResourceLayout::every_tier(stem.copy())) {
                parts.push(k->copy())
            }
        }

        // no list of the bare flags has it
        if self._bare_runtime()
            && (ResourceLayout::panic_sites_stem() in named
                || ResourceLayout::panic_sites_stem() in offered) {
            self._push_every_tier(&parts, ResourceLayout::panic_sites_stem())
        }

        self._rt_parts   = true
        self._rt_offered = offered.copy()
        finally {
            self._rt_parts   = false
            self._rt_offered = []
        }

        return self._start_runtime(parts) && self._finish_runtime()
    }

    /// Puts rt/check_fail.c built to call `@handler(crash)` in the place of the
    /// link's own, for a program whose failed checks end in a shared library's
    /// handler (_checks_end_in_library). Known once the C and C++ inputs are
    /// objects, so after the runtime, and never part of a cached Kairo library.
    prot fn _compile_library_checks(self) -> bool {
        var parts: [InputKind]
        for *k in self._runtime_sources() {
            if Path(k->path).stem() == ResourceLayout::check_fail_stem() {
                parts.push(k->copy())
            }
        }

        // _run_facts tells the runtime's objects from the program's by this list
        var objs = self._rt_objs.copy()
        // it holds the other build of the file; _link writes one of _lib_lazy
        self._lib_archive       = ""
        self._rt_library_checks = true
        finally {
            self._rt_library_checks = false
        }

        if !self._start_runtime(parts) || !self._finish_runtime() {
            return false
        }

        self._rt_objs.append(objs)
        return true
    }

    /// The batch's early start (FrontendAction::_sema): only when this run
    /// will compile the runtime at all, the same test as the batch's call.
    fn prestart_runtime(self) {
        if self._rt_started || self._rt_prestart_tried {
            return
        }

        self._rt_prestart_tried = true
        // the bare flags' runtime is known after code generation
        var *fe_rt = &self.invocation()->frontend
        if self._kairo_inputs == 0
            || self._bare_runtime()
            || fe_rt->stops_before_codegen()
            || !fe_rt->emit_obj
            || self.invocation()->linker.inputs_only()
            || self._link_out.is_empty() {
            return
        }

        if !self._start_runtime(self._runtime_sources()) {
            self._rt_started = false
        }
    }

    /// Joins an early start the batch then did not use (an error stopped it
    /// before the link): the tasks write into members, so they must finish.
    priv fn _join_runtime(self) {
        if !self._rt_started {
            return
        }

        self._pool->wait_group(NATIVE_GROUP)
    }

    /// Words for the runtime's cc1 lines under -fsanitize-address: mimalloc's
    /// AddressSanitizer tracking (MI_TRACK_ASAN), which unpoisons a block's
    /// usable size when it is allocated and poisons it when freed, so a read
    /// by Kairo code past a block or after its free is reported. Only
    /// mimalloc's blocks: rt/heap.h's large blocks are mappings of their own
    /// and stay unchecked. The tracking includes <sanitizer/asan_interface.h>,
    /// which a compiler-rt install keeps in its resource directory's include/
    /// and the bundled resource directory lacks: it is looked for there, then
    /// in the resource directory holding --sanitizer-runtime-dir
    /// (<rd>/lib/<triple>, two levels down). With the header nowhere there
    /// are no words: the program still runs and C's malloc is still checked,
    /// Kairo's heap blocks are not.
    priv fn _asan_heap_words(self) -> [string] {
        var out: [string]
        if !("address" in self.invocation()->linker.sanitizers) {
            return out
        }

        var header = "sanitizer/asan_interface.h"
        var rd     = self.invocation()->target.resource_dir.copy()
        if !rd.is_empty()
            && LinkFS::is_file(
                LinkText::join(
                    LinkText::join(rd.copy(), "include"),
                    header.copy(),
                ),
            ) {
            out.push("-DMI_TRACK_ASAN=1")
            return out
        }

        var given = self.invocation()->linker.sanitizer_runtime_dir.copy()
        if given.is_empty() {
            return out
        }

        var inc = LinkText::join(
            Path::parent_of(
                Path::parent_of(LinkText::strip_slash(given.copy())),
            ),
            "include",
        )

        if !LinkFS::is_file(LinkText::join(inc.copy(), header.copy())) {
            return out
        }

        // Only that include/'s sanitizer/ goes on the line, through a link
        // in a directory of its own: the rest is another clang's builtin
        // headers, and the bundled stdatomic.h's #include_next would land on
        // that one's copy, which shares its guard and so declares nothing.
        // The cache's directory when there is one, so the cc1 line, and with
        // it the runtime cache slot, is the same every run.
        var base = self._rt_cache_dir()
        if base.is_empty() {
            base = self.spill_dir() + "/kairo"
        }

        var own  = LinkText::join(base, "asan-include")
        var at   = LinkText::join(own.copy(), "sanitizer")
        var want = LinkText::join(inc, "sanitizer")
        if LinkFS::read_link(at) != want {
            LinkFS::make_dirs(own)
            // A run beside this one may have made the same link first.
            if !LinkFS::symlink(want, at) && LinkFS::read_link(at) != want {
                return out
            }
        }

        out.push("-idirafter")
        out.push(own.copy())
        out.push("-DMI_TRACK_ASAN=1")
        return out
    }

    priv fn _start_runtime(self, const runtime: [InputKind]) -> bool {
        self._rt_invs.clear()
        self._rt_objs.clear()
        self._rt_logs.clear()
        self._rt_oks.clear()
        self._rt_ents.clear()
        self._rt_used.clear()
        self._rt_cache   = ""
        self._rt_started = true
        if runtime.size() == 0 {
            return true
        }

        if self._backend == &null {
            self._rt_started = false
            self._diag->report(
                DiagID::I958F,
                "cannot compile the runtime: no clang backend",
            ).emit()
            return false
        }

        var dir = self.spill_dir()
        var n   = runtime.size()
        // The vendored mimalloc's headers, for rt/mimalloc.c alone: rt/alloc.h
        // declares the mi_* entry points it calls itself, so neither Kairo
        // TUs nor the user's C/C++ see mimalloc's include/ (its mimalloc.h
        // would shadow a user's own copy).
        var extra: [string]
        extra.push("-I")
        extra.push(
            Path::join_str(
                self._runtime_root(),
                ResourceLayout::mimalloc_include_subdir(),
            ),
        )

        // mimalloc's malloc_usable_size(void *) aliases
        // mi_malloc_usable_size(const void *), which clang 23 reports under
        // -Wattribute-alias. The runtime compiles on a cold cache inside the
        // user's compile, so the warning would reach their output. Clang 22
        // has no such group, hence the unknown-option silencer before it.
        extra.push("-Wno-unknown-warning-option")
        extra.push("-Wno-attribute-alias")

        // _rt_heap_keeps_libc: Kairo allocations still go to mimalloc (System
        // calls its mi_* entry points), but malloc and operator new stay the
        // C and C++ libraries'. On every runtime source's line, not only the
        // heap's: one line keeps the cache slots of a run in step.
        if self._rt_heap_keeps_libc() {
            extra.push("-D" + ResourceLayout::rt_libc_heap_macro())
        }

        // The os layer supplies the runtime (UEFI, x86 with no OS): rt/alloc.h
        // and rt/mimalloc.c read the same macro the Kairo code is compiled
        // with (LowerTargets::system_static_heap_macro). Parts of the runtime
        // join a link without that layer: its scheduler is not in it, and the
        // panic site tables need no lock.
        if self._os_runtime() && !self._rt_parts {
            extra.push("-D" + LowerTargets::system_static_heap_macro())
        }

        // free_start.c on an x86 OS sets no thread register (_no_thread_register)
        if self._no_thread_register() {
            extra.push(
                f"-D{LowerTargets::reserved_prefix()}no_thread_register__=1",
            )
        }

        // A bare-metal target's runtime is the whole C environment,
        // compiler-rt's helpers included: nothing in it may turn into a call
        // of a C library function it does not define, or of the helper it
        // implements.
        if self._bare_metal() && !self._os_include_dir().is_empty() {
            extra.push("-ffreestanding")
            extra.push("-fno-builtin")
        }

        // compiler-rt's f16 conversions take a real f16: without the word
        // its encoding comes in an integer register, where no call puts it.
        extra.push("-DCOMPILER_RT_HAS_FLOAT16")

        // The stack the program is built for: the start code raises the main
        // thread's limit to it (start_hosted.cc).
        var stack_def = self._stack_size_define()
        if !stack_def.is_empty() {
            extra.push("-D" + stack_def)
        }

        // rt/stack_limit.c's cold path tests what the fit check the Kairo
        // objects inline tests: the same cap and margin, and a plain slot
        // where they declare one (--freestanding, no TLS)
        var budget = self.invocation()->stack_size_macro_value() as u64
        extra.push(
            f"-D{LowerTargets::rta_cap_macro()}={LinkerOptions::rta_cap(budget)}",
        )

        extra.push(
            f"-D{LowerTargets::rta_margin_macro()}={LinkerOptions::rta_margin(budget)}",
        )

        if self.invocation()->lang.freestanding {
            extra.push("-D" + LowerTargets::rta_plain_slot_macro())
        }

        var *ci = self.invocation()
        // clang's outline atomics call helpers of libgcc or compiler-rt, which a
        // link without the default libraries does not have
        if ci->linker.no_libs() && llvm::Triple(kairo::sref(self._effective_triple())).isAArch64() {
            extra.push("-target-feature")
            extra.push("-outline-atomics")
        }

        if LowerTargets::crash_traps(
            ci->lang.freestanding,
            ci->target.no_os(),
            ci->lang.runtime_linked,
            (ci->pp.handlers_set & ((1 as u8) << (HandlerKind::Crash as u8))) != 0,
        ) {
            extra.push("-D" + LowerTargets::crash_traps_macro())
        }

        // The handlers the runtime's C calls itself; settled before the batch
        // starts (_settle_global_allocator), and part of the cc1 line, so the
        // cache keeps the builds apart.
        for var k: u8 = 0; k < (HandlerKind::COUNT as u8); ++k {
            var m = LowerTargets::handler_rt_macro(k as HandlerKind)
            var on = (self.invocation()->pp.handlers_set & ((1 as u8) << k)) != 0
                || (self._rt_library_checks && k == (HandlerKind::Crash as u8))
            if !m.is_empty() && on {
                extra.push("-D" + m)
            }
        }

        for *w in self._asan_heap_words() {
            extra.push(w->copy())
        }

        // --verbose shows what the runtime's C is compiled with.
        var rt_words = ""
        for *w in extra {
            rt_words = rt_words + " " + *w
        }

        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"runtime compile words:{rt_words}",
        )

        // Side by side on the pool: each file is its own CompilerInstance
        // (ClangBackend::run_native) printing into its own log. The
        // invocations are built here first, because their argv bytes and
        // the arg-parse engine are the backend's; the logs, objects and
        // verdict are read back in input order, so the output is the
        // serial loop's whatever finishes first.

        var cache = self._rt_cache_dir()
        if !cache.is_empty() && !LinkFS::make_dirs(cache) {
            cache = ""
        }

        self._rt_cache = cache.copy()
        var fp = ""
        if !cache.is_empty() {
            fp = kairo::std::from_std_string<string>(
                llvm::utohexstr(
                    llvm::xxh3_64bits(kairo::sref(self._rt_fingerprint())),
                ),
            )
        }

        var force = self.invocation()->frontend.force_recompile
        var exe   = env::exe_path()
        var none  = cxx::std::shared_ptr<clang::CompilerInvocation>()

        for const *src in runtime {
            var stem = Path(src->path).stem()
            var obj  = ResourceLayout::rt_object(dir.copy(), stem.copy())
            Path::make_parent_dirs(obj)
            var key = ""
            // A link without the default libraries may have none of the lock
            // functions the site tables take on a hosted target. A -lc on it
            // is no answer: glibc before 2.34 has pthread_once in libpthread.
            var words = copy_strings(extra)
            if stem == ResourceLayout::panic_sites_stem() && ci->linker.no_libs() {
                words.push("-ffreestanding")
            }

            // The argument record links first (Mach-O runs initializers in
            // link order), so a compile unit of its own would come ahead of
            // the program's in the debug info: it is built without one.
            var inv = unwrap!(self._backend)->native_invocation(
                src->path,
                obj,
                src->type_name(),
                src->is_c_family_c(),
                stem != ResourceLayout::start_record_stem(),
                words,
                &key,
            )

            var entry = ""
            var hit   = false
            if !cache.is_empty() && inv.get() != &null {
                // <stem>-<slot>-<inputs>.o: the slot is the compiler and the
                // cc1 line, the second hash every file the object is built
                // from. A store replaces its slot's older entries, so a
                // compiler rebuild or a Lib/rt edit replaces the entry
                // rather than adding one per build.
                var slot = kairo::std::from_std_string<string>(
                    llvm::utohexstr(
                        llvm::xxh3_64bits(kairo::sref(exe.copy() + "\n" + key)),
                    ),
                )

                entry = cache.copy() + "/" + stem + "-" + slot + "-" + fp + ".o"
                if force {
                    kairo::Logger::info(
                        kairo::Logger::Stage::Driver,
                        f"runtime cache bypassed (--force-recompile): {entry}",
                    )
                } else if CompilerInstance::_rt_cache_fetch(entry, obj) {
                    kairo::Logger::info(
                        kairo::Logger::Stage::Driver,
                        f"runtime cache hit: {entry}",
                    )

                    self._rt_used.push(entry.copy())
                    hit = true
                } else {
                    kairo::Logger::info(
                        kairo::Logger::Stage::Driver,
                        f"runtime cache miss: {entry}",
                    )
                }
            }

            if hit {
                self._rt_invs.push(none)
                self._rt_ents.push("")
                self._rt_oks.push(1 as u8)
            } else {
                self._rt_invs.push(inv)
                self._rt_ents.push(entry)
                self._rt_oks.push(0 as u8)
            }

            self._rt_objs.push(obj)
            self._rt_logs.push("")
        }

        var *be? = self._backend
        var unsafe *inv_p = unsafe (unwrap!(self._rt_invs.c_ptr_mutable()) as unsafe *cxx::std::shared_ptr<clang::CompilerInvocation>)
        var unsafe *log_p = unsafe (unwrap!(self._rt_logs.c_ptr_mutable()) as unsafe *string)
        var unsafe *ok_p  = unsafe (unwrap!(self._rt_oks.c_ptr_mutable()) as unsafe *u8)
        var unsafe *rec   = TimeReport::current()
        for var i: usize = 0; i < n; ++i {
            if inv_p[i].get() == &null {
                continue
            }

            self._pool->enqueue(
                kairo::SmallFunction<64>(
                    fn () |be, inv_p, log_p, ok_p, i, rec| {
                        var _kt = TimeReport::Worker(rec)
                        if unwrap!(be)->run_native(inv_p[i], &log_p[i]) {
                            ok_p[i] = (1)
                        }
                    },
                ),
                NATIVE_GROUP,
            )
        }

        return true
    }

    /// Takes the object of the runtime file `stem` out of the lazy objects, for
    /// the one this run compiled: the link has one of each file, as
    /// _place_runtime can make any of them an object of the link, where two
    /// clash. The Kairo library's archive (_lib_archive) keeps its copy, which
    /// a linker takes for an undefined symbol alone
    priv fn _drop_library_copy(self, const stem: string) {
        var copy           = ResourceLayout::rt_object("", stem.copy())
        var kept: [string]
        for const *o in self._lib_lazy {
            if !o->ends_with(copy) {
                kept.push(o->copy())
            }
        }

        self._lib_lazy = kept
    }

    priv fn _finish_runtime(self) -> bool {
        if !self._rt_started {
            return true
        }

        self._rt_started = false
        self._pool->wait_group(NATIVE_GROUP)
        var n      = self._rt_objs.size()
        var ok     = true
        var stored = false
        // With no builtin library nothing roots the os layer's runtime
        // (_runtime_sources): each object joins the link only for a symbol
        // the program uses, so a boot sector that never crashes holds none
        // of it, and 16-bit code links no object it cannot reach.
        var lazy = self.invocation()->pp.no_builtins
        var uefi = self.invocation()->target.is_uefi()
        for var i: usize = 0; i < n; ++i {
            var stem = Path::stem_of(self._rt_objs[i])
            if self._rt_oks[i] == (0 as u8) && stem in self._rt_offered {
                kairo::Logger::info(
                    kairo::Logger::Stage::Driver,
                    f"the offered runtime file {stem} does not compile: {self._rt_logs[i]}",
                )

                continue
            }

            if !self._rt_logs[i].is_empty() {
                io::eprint(f"{self._rt_logs[i]}")
            }

            if self._rt_oks[i] == (0 as u8) {
                ok = false
                continue
            }

            if !self._rt_ents[i].is_empty() {
                if CompilerInstance::_rt_cache_store(
                    self._rt_objs[i],
                    self._rt_ents[i],
                ) {
                    stored = true
                    self._rt_used.push(self._rt_ents[i].copy())
                }
            }

            self._drop_library_copy(stem)

            // uefi_main's efi_main joins only when the program has none;
            // the rest of a UEFI runtime links whole, --freestanding too.
            // The every-tier objects join only for a symbol an object names,
            // so an image takes none it does not call.
            // Of parts only the heap is there for no symbol's sake.
            var lazy_one = stem == "uefi_main"
                || ResourceLayout::every_tier(stem.copy())
                || (self._rt_parts && stem != ResourceLayout::rt_heap_stem())
            if lazy_one || (lazy && !uefi) {
                self._lib_lazy.push(self._rt_objs[i].copy())
            } else {
                self._native_objs.push(self._rt_objs[i].copy())
            }

            kairo::Logger::info(
                kairo::Logger::Stage::Driver,
                f"emitted object {self._rt_objs[i]}",
            )
        }

        if stored {
            CompilerInstance::_rt_cache_gc(self._rt_cache, self._rt_used)
        }

        return ok
    }

    /// the clang driver words for one C/C++ input, without the
    /// action and the input/output: the backend's roots, everything
    /// FlagTranslator::to_driver spells for this invocation (ending in
    /// --cxx-flags, so those win), then the runtime root.
    priv fn _native_words(self, const k: InputKind) -> [string] {
        return self._native_words_for(unwrap!(self._backend), k)
    }

    /// _native_words against a given backend: --print-clang-args builds a
    /// throwaway one, the compile uses the build's.
    prot fn _native_words_for(self, be: *ClangBackend, const k: InputKind) -> [string] {
        var w: [string]
        var cl          = self.invocation()->codegen.clang_cl()
        // IR and already-preprocessed input search no headers: the roots would
        // only draw clang's "argument unused" warning, once per root.
        if k.needs_headers() {
            for var a in be->sysroot_words(k.is_c_family_c(), ClangSpelling::Driver, self.invocation()->codegen.cxx_flags) {
                w.push(if (cl) => (FlagTranslator::cl_word(a)) else => a.copy())
            }
        }

        // The sysroot's extra_cflags come before every word of the user's,
        // so a conflicting --cxx-flags word wins where clang takes the last.
        for var a in be->sysroot_cflags() {
            w.push(if (cl) => (FlagTranslator::cl_word(a)) else => a.copy())
        }

        // Plugins that do not exist were reported when the backend's
        // configuration was built; here they are only left out.
        var missing: [string]
        for *a in FlagTranslator::to_driver(&*self.invocation(), be->triple(), be->sysroot_clang_triple(), k.type_name(), &missing) {
            w.push(a->copy())
        }

        // `rt/fmt.h` resolves for a C/C++ input exactly as for Lib/rt, and
        // the runtime root comes AFTER the user's -I, as on the cc1 line
        // (_backend_config): a quoted include that exists under both Lib
        // and a user -I dir names the user's file in both clang lines and
        // in the `#include "x.k"` scan (clang_include_dirs). -I is not
        // last-wins, so following --cxx-flags takes nothing from them.
        if k.needs_headers() {
            var rt_root = self._runtime_root()
            if !rt_root.is_empty() {
                self._native_arg(&w, "-I")
                self._native_arg(&w, rt_root)
            }
        }

        var nolibc = self._nolibc_include_dir()
        if k.needs_headers() && !nolibc.is_empty() {
            self._native_arg(&w, "-isystem")
            self._native_arg(&w, nolibc)
        }

        return w
    }

    /// appends one of kairo's own words (the action, the input, the
    /// output) to a native line: under clang-cl through /clang:, so it is
    /// read with clang's options as the rest of kairo's words are
    /// (FlagTranslator::cl_line).
    prot fn _native_arg(self, @inout w: [string], const a: string) {
        if self.invocation()->codegen.clang_cl() {
            w.push(FlagTranslator::cl_word(a))
        } else {
            w.push(a.copy())
        }
    }

    /// the extension of an object a C/C++ input writes when -o does not
    /// name it: clang-cl's .obj under clang-cl, else .o.
    prot fn _native_obj_ext(self) -> string {
        return if (self.invocation()->codegen.clang_cl()) => (".obj") else => ".o"
    }

    /// the driver words a C++ input of this invocation compiles with
    /// (_native_words for a `.cc`), for kals' clangd bridge: clangd
    /// must parse a C++ file that includes a `.k` with kcc's roots
    /// (the sysroot's libc++, the runtime root, the -std), or the
    /// generated header's prelude meets another standard library
    /// (libstdc++ declares `__make_unsigned`, which turns off clang's
    /// builtin of that name that rt/intrinsics.h uses). Empty without
    /// a backend.
    pub fn cxx_driver_words(self) -> [string] {
        if self._backend == &null {
            return Vector<string>()
        }

        return self._native_words_for(
            self._backend,
            classify_input("input.cc", ""),
        )
    }

    /// cxx_driver_words for a C input (`.c`): the C set kcc compiles
    /// a `.c` with (C roots, C `-std`), for a C source kals' bridge
    /// lists because it reaches a `.k` through a header; the
    /// C++ set's `-std=c++..` is an error for C. Empty without a
    /// backend.
    pub fn c_driver_words(self) -> [string] {
        if self._backend == &null {
            return Vector<string>()
        }

        return self._native_words_for(
            self._backend,
            classify_input("input.c", ""),
        )
    }

    priv fn _native_jobs(self) -> *ClangJobs? {
        if self._jobs == &null {
            var exe = Path::join_str(Path::parent_of(env::exe_path()), "clang")
            self._jobs = @create ClangJobs(unwrap!(self._backend), exe)
            self._jobs->host.host_dirs   = unwrap!(self._backend)->host_after_dirs()
            self._jobs->host.named_roots = unwrap!(self._backend)->named_include_roots()
            var psym: *PreprocessorSymbolTable? = null
            if self._pp != &null {
                psym = self._pp->get_symbol_table()
            }

            self._kincludes = @create DriverIncludeSource(
                self._sm,
                self._g_scope,
                psym,
                self.headers(),
                self.invocation(),
                !self.invocation()->frontend.stops_at_parse() || self.kairo_feeds_includes(),
            )

            var *cgo = &self.invocation()->codegen
            if cgo->sema_agreement != 0 {
                unwrap!(self._kincludes)->agree_start(
                    cgo->sema_agreement_repair != 0,
                    self.invocation()->frontend.verbose,
                )
            }

            unwrap!(self._jobs)->includes = self._kincludes
        }

        return self._jobs
    }

    /// What the Sema agreement pass found in the Kairo streams the last
    /// run's C++ inputs included: I012W at the Kairo call, through the
    /// context of the Kairo file, unless the run only counts.
    priv fn _report_include_agreement(self) {
        if self._kincludes == &null {
            return
        }

        var *cgo = &self.invocation()->codegen
        var says = sema_agree_reports(
            cgo->sema_agreement,
            cgo->test_sema_agreement_quiet,
        )

        for var i: usize = 0; i < unwrap!(self._kincludes)->agree_found.size(); ++i {
            var *ctx = unwrap!(self._kincludes)->agree_ctx[i]
            if says && !is_null_addr(ctx) {
                agree_emit(ctx, unwrap!(self._kincludes)->agree_found[i])
                ctx->diag_sink.drain_into(self._diag, self._sm)
            }
        }

        unwrap!(self._kincludes)->agree_found.clear()
        unwrap!(self._kincludes)->agree_ctx.clear()
    }

    /// One driver run for one input; a failure clang did not explain itself
    /// (an external tool, an empty plan) is reported here.
    priv fn _run_native(self, const k: InputKind, @inout words: [string]) -> bool {
        var *jobs? = self._native_jobs()
        var ok     = unwrap!(jobs)->run(words)
        unwrap!(jobs)->diags.drain_into(self._diag, self._sm)

        unwrap!(jobs)->host.report(self._diag, self._sm)

        self._report_include_agreement()

        if ok {
            return true
        }

        if !unwrap!(jobs)->error.is_empty() {
            self._diag->report(
                DiagID::U011E,
                f"{k.path}: {unwrap!(jobs)->error}",
            ).emit()
        }

        return false
    }

    /// writes the make rule of each Kairo input the command line names,
    /// when a clang word asks for one (asks_make_rule). The line is the
    /// one a C++ input of that name would compile with, so clang picks the
    /// rule's file and target as it does for one
    prot fn _write_make_rules(self) -> bool {
        if self._backend == &null || !self.asks_make_rule() {
            return true
        }

        var pp     = self.invocation()->frontend.stops_at_preprocess()
        var single = self.single_object()
        var ok     = true
        for *k in self._inputs {
            if k->cls != InputClass::Kairo || k->discovered {
                continue
            }

            var fid = self._sm->find_fid(Path(k->path.copy()))
            if fid == (u32::MAX) {
                continue
            }

            var w    = self._native_words(classify_input("input.cc", ""))
            var out  = if (pp) => (single.copy()) else => ""
            var *at? = self.main_outputs.get(fid)
            if !pp && at != &null {
                out = at->copy()
            }

            self._native_arg(&w, "-Qunused-arguments")
            self._native_arg(&w, if (pp) => ("-E") else => "-c")
            self._native_arg(&w, "-x")
            self._native_arg(&w, "c++")
            self._native_arg(&w, k->path)
            if !out.is_empty() {
                self._native_arg(&w, "-o")
                self._native_arg(&w, out)
            }

            ok = unwrap!(self._native_jobs())->write_rule(
                w,
                dependencies_of(
                    fid,
                    self._g_scope,
                    self._sm,
                    self.headers(),
                    self.invocation(),
                ),
            ) && ok
        }

        return ok
    }

    /// compiles the command line's C, C++, Objective-C and IR inputs
    /// through clang's driver, for the run's action:
    ///
    ///          --preprocess       -E, to -o or stdout
    ///          --syntax-only,
    ///          --type-check-only  -fsyntax-only (C++ has no separate stage)
    ///          otherwise          each --emit kind: <dir>/<stem>.o .s .ll .bc
    ///                             (-c / -S / -S -emit-llvm / -c -emit-llvm);
    ///                             the .o files join the link.
    ///
    ///        -o names the output only when it is the build's one output.
    priv fn _compile_sources(self, const natives: [InputKind]) -> bool {
        if natives.size() == 0 {
            return true
        }

        if self._backend == &null {
            self._diag->report(
                DiagID::I958F,
                "cannot compile C/C++ sources: no clang backend",
            ).emit()
            return false
        }

        var *fe    = &self.invocation()->frontend
        var single = self.single_object()

        if fe->stops_at_preprocess() || fe->stops_at_sema() {
            var pp = fe->stops_at_preprocess()
            var ok = true
            for const *k in natives {
                // An input with no such phase is skipped with a warning, as
                // clang does (-E: input unused): IR and .i/.ii for -E, IR for
                // -fsyntax-only.
                var skip = pp && !k->needs_headers() || !pp && k->is_ir()
                if skip {
                    var what = if (pp) => ("--preprocess") else => "a check-only run"
                    self._diag->report(
                        DiagID::U012W,
                        f"{k->path}: nothing to do for this input under {what}",
                    ).emit()
                    continue
                }

                var w = self._native_words(*k)
                self._native_arg(&w, if (pp) => ("-E") else => "-fsyntax-only")
                if pp && !single.is_empty() {
                    if natives.size() != 1 {
                        self._diag->report(
                            DiagID::I959F,
                            f"-o {single} names one output, but this build preprocesses {natives.size()} inputs",
                        ).emit()
                        return false
                    }

                    self._native_arg(&w, "-o")
                    self._native_arg(&w, single)
                }

                self._native_arg(&w, "-x")
                self._native_arg(&w, k->type_name())
                self._native_arg(&w, k->path)
                ok = self._run_native(*k, &w) && ok
            }

            return ok
        }

        // What each input writes (--emit), the same kinds and extensions a
        // Kairo TU writes, one driver run each.
        var kinds: [EmitKind]
        var exts:  [string]
        if fe->emit_obj {
            kinds.push(EmitKind::Obj)
            exts.push(self._native_obj_ext())
        }

        if fe->emit_asm {
            kinds.push(EmitKind::Asm)
            exts.push(".s")
        }

        if fe->emit_llvm_ir {
            kinds.push(EmitKind::LLVMIR)
            exts.push(".ll")
        }

        if fe->emit_llvm_bc {
            kinds.push(EmitKind::LLVMBC)
            exts.push(".bc")
        }

        // A header writes one .pch whatever --emit says.
        var n_out = self.kairo_input_count() * kinds.size() + self._header_inputs
        if !single.is_empty() && n_out > 1 {
            self._diag->report(
                DiagID::I959F,
                f"-o {single} names one output, but this build emits {n_out}; use --cache-dir <dir> for them",
            ).emit()
            return false
        }

        var dir = self.object_dir()

        var ok = true
        for const *k in natives {
            if k->cls == InputClass::Header {
                // clang's own answer to a header input: a precompiled header,
                // named after the whole file (foo.h -> foo.h.pch) so foo.h
                // and foo.c never collide. Never linked.
                var pch = single.copy()
                // A linking run's object dir may be a temporary one it
                // deletes; the .pch is an output the user asked for, so it is
                // kept: --cache-dir if given, else the working directory.
                var pdir = dir.copy()
                if self._obj_tmp {
                    pdir = "."
                }

                if pch.is_empty() {
                    pch = pdir + "/" + Path(k->path).filename() + ".pch"
                }

                Path::make_parent_dirs(pch)
                var hw = self._native_words(*k)
                self._native_arg(&hw, "-c")
                self._native_arg(&hw, "-x")
                self._native_arg(&hw, k->type_name())
                self._native_arg(&hw, k->path)
                self._native_arg(&hw, "-o")
                self._native_arg(&hw, pch)
                ok = self._run_native(*k, &hw) && ok
                continue
            }

            for var i: usize = 0; i < kinds.size(); ++i {
                var out = single.copy()
                if out.is_empty() {
                    out = dir.copy() + "/" + Path(k->path).stem() + exts[i]
                }

                Path::make_parent_dirs(out)
                var w    = self._native_words(*k)
                var kind = kinds[i]
                if kind == EmitKind::Asm {
                    self._native_arg(&w, "-S")
                } else if kind == EmitKind::LLVMIR {
                    self._native_arg(&w, "-S")
                    self._native_arg(&w, "-emit-llvm")
                } else if kind == EmitKind::LLVMBC {
                    self._native_arg(&w, "-c")
                    self._native_arg(&w, "-emit-llvm")
                } else {
                    self._native_arg(&w, "-c")
                }

                self._native_arg(&w, "-x")
                self._native_arg(&w, k->type_name())
                self._native_arg(&w, k->path)
                self._native_arg(&w, "-o")
                self._native_arg(&w, out)
                var one = self._run_native(*k, &w)
                ok = one && ok
                if one && kind == EmitKind::Obj {
                    self._native_objs.push(out.copy())
                    kairo::Logger::info(
                        kairo::Logger::Stage::Driver,
                        f"emitted object {out}",
                    )
                }
            }
        }

        return ok
    }

    /// the directory the runtime is included and compiled from: the
    /// builtin root's parent (Lib/ in the tree, <prefix>/lib when
    /// installed), so `rt/fmt.h` names Lib/rt/fmt.h from anywhere. The
    /// builtin root is the one the import resolver takes (_library_root).
    /// A build that looks for no builtin root (--no-builtins) takes the os
    /// root, which sits beside it and names the same parent, for the os
    /// layer's runtime (rt/crash.h); one that looks for neither (the bare
    /// flags) and names neither takes the builtin directory root discovery
    /// would find beside the compiler (_toolchain_library_dir), so the
    /// every-tier files (rt/stack_limit.c, rt/check_fail.c) are found on an
    /// installed tree as in a source tree. "" when none.
    prot fn _runtime_root(self) -> string {
        return self._runtime_root_of(true)
    }

    /// _runtime_root; with `beside_compiler` false a build that looks for
    /// neither root keeps the <resource-dir> guess, which need not exist.
    /// The os layer's include dir (_os_include_with) is found that way: the
    /// bare flags link none of the os runtime (nolibc_rt.c), and a found
    /// include dir would let Kairo code call its memory and string
    /// functions (_no_libc_calls).
    prot fn _runtime_root_of(self, beside_compiler: bool) -> string {
        var *pp   = &self.invocation()->pp
        var broot = self._library_root(BUILTIN_ROOT)
        if !LinkFS::is_dir(broot) && !pp->searches_root(BUILTIN_ROOT) {
            broot = self._library_root(OS_ROOT)
            if beside_compiler && !LinkFS::is_dir(broot) && !pp->searches_root(OS_ROOT) {
                broot = self._toolchain_library_dir(BUILTIN_ROOT, false)
            }
        }

        if broot.is_empty() {
            return ""
        }

        // A trailing '/' would make parent_path answer "a/builtin" for
        // "a/builtin/"; strip it so both spellings name Lib/.
        return Path::parent_of(LinkText::strip_slash(broot.copy()))
    }

    /// the runtime's C/C++ sources: every one directly in
    /// <runtime root>/rt. No root, no runtime. Sorted, so object
    /// order does not follow readdir.
    ///
    /// A target whose os layer stands in for the C library (UEFI, a machine
    /// with no OS: _os_include_dir) takes the os root's runtime in its place.
    ///
    /// --freestanding takes the same runtime as the target's own build,
    /// with free_start.c's start code (_free_start_dir) in place of
    /// legacy_start.cc, virt_start.cc and x86 UEFI's uefi_start.c. On an OS
    /// whose C startup is off (--no-crt) it takes the start code alone:
    /// Lib/rt is hosted C (crash.c includes stdlib.h, mimalloc string.h)
    /// and needs the C library's startup.
    ///
    /// With no builtin library (--no-builtins) an os layer target takes the
    /// os root's runtime minus the start code and what needs the builtin
    /// library (_os_runtime): the crash family, the fault entry and the
    /// memory functions stay, so a crash keeps its default output there and
    /// HandlerCheck asks for no `@handler(crash)` (LangOptions::
    /// runtime_linked).
    ///
    /// With neither the builtin library nor the os layer in the build (the
    /// bare flags, _bare_runtime) nothing calls into a runtime but a runtime
    /// array, an index check and an `assert` with a run-time message, and
    /// none is compiled, whatever roots the command line names, except the
    /// every-tier files they call.
    ///
    /// Those (ResourceLayout::every_tier) need no C library and are compiled
    /// on every tier: a runtime array, a check and a panic are the same
    /// feature on each. The bare flags leave rt/panic_sites.c out, having no
    /// panic without the builtin library, and compile of the other two what
    /// the objects name (_compile_runtime_parts), which is known after code
    /// generation, so that tier starts no runtime early (prestart_runtime).
    /// Soft floats still take their helpers (_builtins_sources).
    prot fn _runtime_sources(self) -> [InputKind] {
        var out: [InputKind]
        var *inv             = self.invocation()
        var free             = self._freestanding()
        var inc              = self._os_include_dir()
        var tt = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self._effective_triple())),
        )

        var bare = self._bare_runtime()
        self._push_every_tier(&out, ResourceLayout::stack_limit_stem())
        self._push_every_tier(&out, ResourceLayout::check_fail_stem())
        if !bare {
            self._push_every_tier(&out, ResourceLayout::panic_sites_stem())
        }

        // An x86_64 Multiboot image enters in 32-bit code that maps memory
        // and enters long mode (ImageScript): the script's entry is in this
        // file, so every such link takes it, a --freestanding one too.
        if !inc.is_empty()
            && inv->linker.image == "multiboot2"
            && self._bare_metal()
            && tt.getArch() == llvm::Triple::x86_64 {
            out.push(classify_input(Path::join_str(inc, "multiboot64.c"), ""))
        }

        // --no-oslib takes the os layer's default handlers out of a bare
        // build, even beside an --os-dir. U031E keeps --no-builtins from
        // leaving the os layer in: with builtin in the build its runtime
        // still needs the nolibc headers and the os runtime
        // (_os_include_dir).
        if bare {
            self._push_builtins(&out)
            return out
        }

        var fs_dir = self._free_start_dir()
        if !fs_dir.is_empty() {
            out.push(classify_input(Path::join_str(fs_dir, "free_start.c"), ""))
        }

        // --freestanding with no os layer: the start code alone on an OS with
        // no C startup, nothing on a machine the os layer does not know
        // (armv7-none-eabi); Lib/rt is hosted C. An OS whose C startup
        // links takes the hosted runtime below.
        if free && inc.is_empty() && (inv->linker.no_crt || tt.getOS() == llvm::Triple::UnknownOS) {
            self._push_builtins(&out)
            return out
        }

        var uefi = inv->target.is_uefi()
        var x86  = tt.isX86()
        if uefi || self._bare_metal() {
            // Firmware or the bare machine in place of a C library: the os
            // root's runtime, and its start code when the entry is the
            // default one.
            if !inc.is_empty() {
                out.push(classify_input(Path::join_str(inc, "nolibc_rt.c"), ""))
                if uefi {
                    out.push(
                        classify_input(Path::join_str(inc, "uefi_rt.c"), ""),
                    )

                    // efi_main for a program that defines main: lazy
                    // (_finish_runtime), so a program's own efi_main keeps
                    // it out of the link
                    out.push(
                        classify_input(Path::join_str(inc, "uefi_main.c"), ""),
                    )

                    // The start code, with no --entry: it keeps the image
                    // handle and system table and installs the fault
                    // vectors before efi_main. Under --freestanding too,
                    // where on x86 free_start.c enters first and calls it
                    // for the heap and threads; with neither, x86 needs it
                    // not, its crash output needing no table.
                    var own = !inv->linker.entry_set || inv->linker.entry == "os_uefi_start"
                    if own && (!free || !x86 || self._os_runtime()) {
                        out.push(
                            classify_input(
                                Path::join_str(inc, "uefi_start.c"),
                                "",
                            ),
                        )
                    }
                } else {
                    // The BIOS's runtime and start code on x86, QEMU's virt
                    // board's on aarch64 and riscv64.
                    var stem = if (x86) => ("legacy") else => "virt"
                    out.push(
                        classify_input(
                            Path::join_str(inc, stem.copy() + "_rt.c"),
                            "",
                        ),
                    )

                    if !free && !inv->linker.entry_set && self._os_runtime() {
                        out.push(
                            classify_input(
                                Path::join_str(inc, stem + "_start.cc"),
                                "",
                            ),
                        )
                    }
                }

                if x86 {
                    out.push(
                        classify_input(Path::join_str(inc, "x86_rt.c"), ""),
                    )
                }

                // thread-local storage, the thread register and the
                // scheduler (16-bit code's too), which take the main thread's
                // block from free_start.c under --freestanding
                if self._os_runtime() {
                    out.push(
                        classify_input(Path::join_str(inc, "thread_rt.c"), ""),
                    )
                }

                self._push_builtins(&out)
            }

            // Only the builtin library calls into Lib/rt or allocates
            // through operator new.
            if inv->pp.no_builtins {
                return out
            }

            if !inc.is_empty() {
                out.push(
                    classify_input(Path::join_str(inc, "nolibc_new.cc"), ""),
                )
            }
        } else {
            self._push_builtins(&out)
        }

        var rroot = self._runtime_root()
        if rroot.is_empty() {
            return out
        }

        var root = Path::join_str(rroot, ResourceLayout::rt_subdir())
        var ec: cxx::std::error_code
        var it = llvm::sys::fs::directory_iterator(
            llvm::Twine(kairo::sref(root)),
            &ec,
            true,
        )

        var end = llvm::sys::fs::directory_iterator()

        for ; ec.value() == 0 && it != end; it.increment(&ec) {
            if Path::type_of_entry(*it) != FileType::regular_file {
                continue
            }

            var p = it->path()
            // The same classifier as a command-line input: rt holds C and
            // C++ only, and a stray header or README must not compile.
            var k = classify_input(
                string::from_bytes_unchecked(
                    unsafe ((p.data() as unsafe *const u8) as *const u8),
                    p.size(),
                ),
                "",
            )

            // pushed above, on every tier
            var stem = Path(k.path).stem()
            if ResourceLayout::every_tier(stem.copy()) {
                continue
            }

            // Of Lib/rt an os-layer target takes the formatter and f128's
            // sqrt and fma, which are plain C, and the heap: mimalloc over
            // the os layer's pages, the large block helpers and the global
            // allocator's default. The crash path is the os root's (the
            // target's own file). 16-bit code keeps StaticHeap and
            // nolibc_rt.c's defaults: its code has one 64 KiB segment, and
            // mimalloc's would take much of it.
            if !inc.is_empty() {
                var heap = stem == "mimalloc" || stem == "heap" || stem == "global_alloc"
                if !stem.starts_with("fmt_")
                    && stem != "libm_f128"
                    && (!heap || self._x86_code16()) {
                    continue
                }
            }

            if k.cls == InputClass::Source {
                out.push(k)
            }
        }

        out.sort_by(input_kind_before)

        // Records argc and argv before any global initializer can read them.
        var sdir = self._start_record_dir()
        if !sdir.is_empty() {
            out.push(
                classify_input(
                    Path::join_str(sdir, ResourceLayout::start_record_source()),
                    "",
                ),
            )
        }

        return out
    }

    /// Lib/os/include when the runtime takes the argument record
    /// (start_hosted.cc): a target with a C library entry. UEFI's entry
    /// (uefi_start.c) keeps what firmware passes, and a _bare_metal target
    /// enters through the os layer's start code. "" with no os root.
    prot fn _start_record_dir(self) -> string {
        if self.invocation()->target.is_uefi() || self._bare_metal() {
            return ""
        }

        return self._os_include_with(ResourceLayout::start_record_source())
    }

    /// <os root>/include when it holds `file`, "" otherwise.
    prot fn _os_include_with(self, const file: string) -> string {
        // --no-oslib takes the os modules out, not the C library stand-in
        // the builtin library and its runtime compile against here: with no
        // os root looked for, the one beside the runtime root
        var root = self._library_root(OS_ROOT)
        if !LinkFS::is_dir(root) && !self.invocation()->pp.searches_root(OS_ROOT) {
            var rroot = self._runtime_root_of(false)
            root = if rroot.is_empty() => ("")
                   else => (Path::join_str(
                       rroot,
                       (*library_roots())[OS_ROOT].subdir.copy(),
                   ))
        }

        if root.is_empty() {
            return ""
        }

        var inc = Path::join_str(root, "include")
        if !llvm::sys::fs::exists(
            llvm::Twine(kairo::sref(Path::join_str(inc, file.copy()))),
        ) {
            return ""
        }

        return inc
    }

    /// Lib/os/include for a target whose os layer stands in for the C
    /// library (UEFI, _bare_metal), "" for any other or with no os root: the
    /// runtime's C sources, and the directory that stands in for the C and
    /// C++ library headers the builtin library includes.
    prot fn _os_include_dir(self) -> string {
        if !self.invocation()->target.is_uefi() && !self._bare_metal() {
            return ""
        }

        return self._os_include_with("nolibc_rt.c")
    }

    /// Whether the code of this x86 build may use SSE2: by the words the C
    /// compile gets, --kernel-mode's -mno-sse first and the --mfeatures after
    /// it. Asked of the backend's CPU table, which needs no started clang:
    /// the runtime's source list is built before and after one runs.
    priv fn _bare_sse2(self) -> bool {
        var *tg = &self.invocation()->target
        var feat = if (self.invocation()->no_vector_code()) => ("-sse") else => ""
        for const *w in tg->feature_list() {
            feat = join_words(feat, *w)
        }

        var cpu = if (tg->mcpu.is_empty()) => (tg->march.copy()) else => tg->mcpu.copy()
        if cpu.is_empty() && (tg->is_uefi() || (!tg->is_x86_64 && !self._bare_metal())) {
            // clang's 32-bit default, which the table's generic CPU is below
            cpu = "pentium4"
        }

        return "sse2" in subtarget_features(self._effective_triple(), cpu, feat)
    }

    /// The compiler-rt sources the runtime compiles, by full path: the helpers
    /// a C library's toolchain brings, on a _bare_metal target, and where
    /// floats are soft on every target, since a sysroot's archive takes an f32
    /// or f64 in an SSE register. A 32-bit target with a C library and no SSE2
    /// takes f16's alone: the archive's return it in an SSE register. Any other
    /// with hard floats only with the builtin library. UEFI's archive has the
    /// integer ones and none of f16's or f128's, so it takes only those.
    prot fn _builtins_sources(self) -> [string] {
        var out:  [string]
        var names          = self._builtins_names()
        if names.is_empty() {
            return out
        }

        var crt = self._builtins_src_dir()
        if crt.is_empty() {
            return out
        }

        for *name in names {
            out.push(Path::join_str(crt, name->copy()))
        }

        return out
    }

    /// The files of _builtins_sources, by their path under compiler-rt's
    /// builtins directory; empty where this link takes none.
    prot fn _builtins_names(self) -> [string] {
        var out: [string]
        var *inv          = self.invocation()
        var soft          = inv->soft_float()
        var own           = soft || self._os_runtime()
        var sse2          = !inv->target.is_x86 || self._bare_sse2()
        if !own && (sse2 || inv->target.is_x86_64 || self._bare_metal() || inv->target.is_uefi()) {
            return out
        }

        var names: [string]
        for *name in ResourceLayout::bare_builtins_sources() {
            if soft || self._bare_metal() || "hf" in *name {
                names.push(name->copy())
            }
        }

        for *name in ResourceLayout::quad_float_sources() {
            // soft float has no f80
            if (own || "hf" in *name) && (!soft || !("xf" in *name)) {
                names.push(name->copy())
            }
        }

        for *name in names {
            if sse2
                || soft
                || !ResourceLayout::bare_builtin_needs_sse2(
                    *name,
                    inv->target.is_x86_64,
                ) {
                out.push(name->copy())
            }
        }

        if soft {
            for *name in ResourceLayout::soft_float_sources() {
                out.push(name->copy())
            }
        } else if own {
            // the rounding mode f128's arithmetic follows, read from the FPU
            out.push(Path::join_str(self._fp_mode_dir(), "fp_mode.c"))
        }

        return out
    }

    /// compiler-rt's directory of the target's own fp_mode.c, "" for the
    /// one that always rounds to nearest.
    priv fn _fp_mode_dir(self) -> string {
        var tt = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self._effective_triple())),
        )

        if tt.isX86() {
            return "i386"
        }

        if tt.isAArch64() {
            return "aarch64"
        }

        if tt.isRISCV() {
            return "riscv"
        }

        return if tt.isLoongArch() => "loongarch" else => ""
    }

    priv fn _push_builtins(self, out: *[InputKind]) {
        for *f in self._builtins_sources() {
            out->push(classify_input(f->copy(), ""))
        }
    }

    /// False, with one error, when this run links compiler-rt's helpers
    /// (_builtins_sources) and their sources are nowhere. Soft floats: the
    /// link would take a sysroot's, which read their operands from SSE
    /// registers, and the program would compute wrong values. With neither the
    /// builtin library nor the default libraries nothing stands in for a
    /// helper, so a program that needs none links and one that does has an
    /// undefined symbol. A Kairo link on a target with no C library (UEFI, a
    /// machine with no OS): no helper at all, and the builtin library's u128
    /// division and bf16 conversions would be undefined symbols.
    prot fn _check_builtins_helpers(self) -> bool {
        var *inv = self.invocation()
        var soft = inv->soft_float()
        if self._link_out.is_empty()
            || inv->frontend.stops_before_codegen()
            || inv->linker.inputs_only()
            || (inv->pp.no_builtins && inv->linker.no_libs())
            || !(soft || (self._link_has_kairo() && (self._bare_metal() || inv->target.is_uefi())))
            || self._builtins_names().is_empty()
            || !self._builtins_src_dir().is_empty() {
            return true
        }

        var looked = ""
        for *d in self._builtins_src_dirs() {
            looked += if (looked.is_empty()) => (d->copy()) else => " and " + *d
        }

        var what = ""
        if soft {
            what = f"the soft-float helpers {inv->soft_float_option()} links on {if (inv->target.is_x86_64) => ("x86-64") else => "x86"}"
        } else {
            what = f"the compiler-rt helpers a {inv->target.describe()} link takes"
        }

        var b = self._diag->report(
            DiagID::L001E,
            f"{what} cannot be built: compiler-rt's sources are missing",
        )

        b.note(f"looked in {looked}")
        b.note(
            "point KAIRO_SYSROOT_SHARE at a toolchain's share/kairo/sysroot, or put the runtimes tree (llvm-runtimes) beside the builtin library",
        )

        b.emit()
        return false
    }

    /// compiler-rt's builtins sources for _builtins_sources: the first of
    /// _builtins_src_dirs that holds them, "" when none does.
    prot fn _builtins_src_dir(self) -> string {
        for *c in self._builtins_src_dirs() {
            if LinkFS::is_file(Path::join_str(c->copy(), "int_lib.h")) {
                return c->copy()
            }
        }

        return ""
    }

    /// Where they are looked for: the runtimes tree beside the runtime root
    /// (Lib/llvm-runtimes in a source tree), then the sysroot share's
    /// (share/kairo/runtimes, or the one $KAIRO_SYSROOT_SHARE names). A share
    /// that is not there is its own path, which holds none.
    priv fn _builtins_src_dirs(self) -> [string] {
        var cands: [string]
        var rroot           = self._runtime_root()
        if !rroot.is_empty() {
            cands.push(
                Path::join_str(
                    Path::join_str(rroot, "llvm-runtimes"),
                    ResourceLayout::builtins_src_subdir(),
                ),
            )
        }

        var share = ShareTree::locate("")
        var st    = ShareTree()
        if ShareTree::present(share) && st.load(share) {
            cands.push(
                Path::join_str(
                    st.input_path("runtimes"),
                    ResourceLayout::builtins_src_subdir(),
                ),
            )
        } else {
            cands.push(share)
        }

        return cands
    }

    /// The bare flags: neither the builtin library nor the os layer in the
    /// build (_runtime_sources).
    prot fn _bare_runtime(self) -> bool {
        var *inv = self.invocation()
        return inv->pp.no_builtins && !inv->pp.searches_root(OS_ROOT)
    }

    /// A link of objects or archives alone under the bare flags: no Kairo
    /// source starts the runtime. --kairo-lib builds it into the library
    /// instead.
    prot fn _bare_object_link(self) -> bool {
        if !self._bare_runtime() || self._link_out.is_empty() || self._links_kairo_lib() {
            return false
        }

        for *k in self._inputs {
            if k->cls == InputClass::LinkInput {
                return true
            }
        }

        return false
    }

    /// Adds <runtime root>/rt/<stem>.c, nothing when the root or the file is
    /// missing (_runtime_sources).
    prot fn _push_every_tier(self, out: *[InputKind], stem: string) {
        var rroot = self._runtime_root()
        if rroot.is_empty() {
            return
        }

        var p = Path::join_str(
            Path::join_str(rroot, ResourceLayout::rt_subdir()),
            stem + ".c",
        )

        if LinkFS::is_file(p) {
            out->push(classify_input(p, ""))
        }
    }

    /// The os layer's runtime is linked whole (_runtime_sources): an
    /// _os_include_dir target with the builtin library, so not under the
    /// bare flags. Its
    /// Kairo code and the os layer's C are then compiled with
    /// __KAIRO_SYSTEM_STATIC_HEAP__: System is mimalloc over StaticHeap's
    /// pages, or StaticHeap itself in 16-bit code and on a machine too small
    /// for a mimalloc arena, and the C heap half (nolibc_rt.c, uefi_rt.c)
    /// calls it.
    prot fn _os_runtime(self) -> bool {
        return !self.invocation()->pp.no_builtins && !self._os_include_dir().is_empty()
    }

    /// Lib/os/include when a --freestanding build with no C startup (no OS,
    /// UEFI, or --no-crt) enters at the os layer's os_free_start
    /// (free_start.c), "" otherwise. The start code an OS's
    /// loader and C runtime would be: the fault vectors with no OS, the main
    /// thread's thread-local storage, the constructors, then main (efi_main
    /// on UEFI) and its status out the target's way. On a machine with no OS
    /// (_bare_metal), x86 UEFI, and Linux on the arches whose exit
    /// free_start.c has; aarch64, riscv64 and loongarch64 UEFI enter at
    /// uefi_start.c, which does the same. Not with an --entry of the
    /// program's own, nor with --no-oslib, nor in 16-bit code outside the
    /// flat layout (--image=flat, LinkerOptions::flat16)
    prot fn _free_start_dir(self) -> string {
        var *inv = self.invocation()
        if !self._freestanding() || !inv->linker.no_crt || !inv->pp.searches_root(OS_ROOT) {
            return ""
        }

        if inv->linker.entry_set && inv->linker.entry != "os_free_start" {
            return ""
        }

        // 16-bit code reaches its statics with 16-bit addresses: only the
        // flat layout puts the start code's below 64 KiB, and a boot sector's
        // 510 bytes have no room for it
        if self._x86_code16() && inv->linker.image != "flat" && !inv->linker.flat16 {
            return ""
        }

        var tt = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self._effective_triple())),
        )

        var arch = tt.getArch()
        var linux = tt.isOSLinux()
            && (tt.isX86()
                || arch == llvm::Triple::aarch64
                || arch == llvm::Triple::riscv64
                || arch == llvm::Triple::loongarch64)
        var uefi = inv->target.is_uefi() && tt.isX86()
        if !linux && !uefi && !self._bare_metal() {
            return ""
        }

        return self._os_include_with("free_start.c")
    }

    /// A --freestanding build on an x86 OS enters at os_free_start, but the
    /// thread register is the OS's to set (FS or GS base, which user mode
    /// cannot write): the start code sets none and reads no TLS template,
    /// and its C is compiled with __kairo_no_thread_register__.
    prot fn _no_thread_register(self) -> bool {
        if self._free_start_dir().is_empty() {
            return false
        }

        var tt = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self._effective_triple())),
        )

        return tt.isOSLinux() && tt.isX86()
    }

    /// The image enters at an --entry of the program's own, so the os
    /// layer's start code is not in the link: no system table, no fault
    /// vectors (uefi_start.c, free_start.c, legacy_start.cc, virt_start.cc).
    /// Only UEFI and a machine with no OS have such start code.
    prot fn _own_entry(self) -> bool {
        var *inv = self.invocation()
        return inv->linker.entry_set
            && inv->linker.entry != "os_free_start"
            && inv->linker.entry != "os_uefi_start"
            && (inv->target.is_uefi() || self._bare_metal())
    }

    /// An own-entry image whose crash default has no console: on UEFI
    /// aarch64 and loongarch64 the UART comes from the tables the start code
    /// keeps (x86 has its serial port, riscv64 the SBI console).
    prot fn _crash_silent(self) -> bool {
        var tt = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self._effective_triple())),
        )

        return self.invocation()->target.is_uefi()
            && (tt.getArch() == llvm::Triple::aarch64 || tt.getArch() == llvm::Triple::loongarch64)
    }

    /// --freestanding, as kairo or kcc (-ffreestanding) spells it.
    prot fn _freestanding(self) -> bool {
        var *inv = self.invocation()
        return inv->lang.freestanding || inv->linker.freestanding
    }

    /// The build links no C library, and the target's runtime supplies none
    /// of its memory and string functions (nolibc_rt.c does on UEFI and bare
    /// metal): Kairo code then compiles with -fno-builtin, so no call to
    /// strlen or memcpy is formed from a loop that nothing would link.
    prot fn _no_libc_calls(self) -> bool {
        return self.invocation()->linker.no_libs() && self._os_include_dir().is_empty()
    }

    /// Lib/os/include/nolibc for an _os_include_dir target, "" otherwise:
    /// the headers standing in for the C and C++ library. A folder of their
    /// own, since Lib/os/include is a -I path for the os shims, and a
    /// stdlib.h there would shadow a real C library's for every target.
    prot fn _nolibc_include_dir(self) -> string {
        var inc = self._os_include_dir()
        return if inc.is_empty() => "" else => Path::join_str(inc, "nolibc")
    }

    /// every file the runtime's sources include from the vendored
    /// mimalloc (<runtime root>/rt/mimalloc/{src,include}, recursive),
    /// for _runtime_files.
    ///
    /// rt/mimalloc.c is one line of #include into the submodule:
    /// a submodule bump changes these and never mimalloc.c, so a
    /// stamp of that file alone would keep a cached object built from
    /// the old mimalloc. Sorted, so neither the object cache's key nor
    /// the library's manifest follows readdir.
    prot fn _runtime_deps(self) -> [string] {
        var out:  [string]
        var rroot          = self._runtime_root()
        if rroot.is_empty() {
            return out
        }

        var subs: [string]
        subs.push(ResourceLayout::mimalloc_src_subdir())
        subs.push(ResourceLayout::mimalloc_include_subdir())
        for *sub in subs {
            var root                      = Path::join_str(rroot, sub->copy())
            var ec:  cxx::std::error_code
            var it = llvm::sys::fs::recursive_directory_iterator(
                llvm::Twine(kairo::sref(root)),
                &ec,
                true,
            )

            var end = llvm::sys::fs::recursive_directory_iterator()
            for ; ec.value() == 0 && it != end; it.increment(&ec) {
                if Path::type_of_entry(*it) != FileType::regular_file {
                    continue
                }

                var p = it->path()
                out.push(
                    string::from_bytes_unchecked(
                        unsafe ((p.data() as unsafe *const u8) as *const u8),
                        p.size(),
                    ),
                )
            }
        }

        out.sort()

        return out
    }

    priv static fn _parent_dir(const path: string) -> string {
        return Path::parent_of(path)
    }
}
