/// --- The Kairo Project ----------------------- Driver/CompilerCache.k --- ///
///
///   CompilerInstance, part: the toolchain caches. The runtime object
///   cache (_compile_runtime's entries, keyed by the exact cc1 line and
///   inputs) and the Kairo library (--kairo-lib: builtin, std and the
///   runtime as lazily linked objects, built once per target and options).
///   An `extend` of the class in CompilerInstance.k (Driver/module.k).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/Bitcode/BitcodeReader.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/Object/ObjectFile.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/ADT/StringExtras.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"
ffi "c++" import "string"

import API::EnvNames::cache_root
import API::FS::LinkFS
import API::Text::LinkText
import Command::FlagTranslator::{
    ClangSpelling,
    FlagTranslator,
}
import Config::LibraryRoots::{
    OS_ROOT,
    STD_ROOT,
    SYS_ROOT,
    library_roots,
}
import Config::ResourceLayout::ResourceLayout
import Diagnostic::Registry::DiagID
import Driver::CompilerInstance::CompilerInstance
import Driver::CompilerLink
import Driver::CompilerNative
import Driver::CompilerSetup
import Driver::FrontendAction::FrontendAction
import Driver::ObjectCache::{
    CacheEntryStat,
    cache_evict_to_cap,
}
import Location::SourceManager::FileID
import Native::ObjCache::{
    objcache_file_hash,
    objcache_file_identity,
}
import Resolution::ImportProbe::ImportResolver
import Resolution::ModulePath::ModulePath
import Support::Ascii::find
import Support::FileIO::AtomicFile::{
    file_stat,
    is_leftover_temp,
    lock_file_drop,
    lock_file_take,
    now_ns,
    publish_copy,
    temp_path_for,
    unique_suffix,
}
import Support::FileIO::Path::Path
import Support::Tuning::{
    CACHE_ENTRY_MAX_AGE_NS,
    CACHE_LIBRARY_MAX_BYTES,
    CACHE_PARTIAL_MAX_AGE_NS,
    PUBLISH_LOCK_STALE_NS,
    PUBLISH_LOCK_WAIT_NS,
}
import std::env

/// How _publish_kairo_lib ended.
enum LibPublish {
    Nothing, ///< nothing published; a library may still be there (another build's)
    Theirs,  ///< a valid library was already there, and is used
    Renamed, ///< this build's library was renamed into place
    Copied,  ///< this build's library was copied into place (Windows)
}

extend CompilerInstance {
    /// # The runtime object cache

    /// where _compile_runtime caches the runtime's objects:
    /// <cache root>/rt (_cache_root), shared by every link of every
    /// target and option set; "" when there is no cache root.
    prot fn _rt_cache_dir(self) -> string {
        if self._backend == &null {
            return ""
        }

        var root = CompilerInstance::_cache_root()
        if root.is_empty() {
            return ""
        }

        return root + "/rt"
    }

    /// `<path> <content hash>` for one file, or `<path> -` when it cannot
    /// be read (a file that appears later then changes the key too). The
    /// bytes, not size and mtime: a staged tree is copied with its mtimes
    /// kept, so a changed source copied over an old one can keep both.
    priv static fn _rt_stamp(const p: string) -> string {
        var h = objcache_file_hash(kairo::sref(p))
        if h.is_empty() {
            return p.copy() + " -\n"
        }

        return f"{p} {h}\n"
    }

    /// _runtime_files stamped, after the compiler (clang is linked into it,
    /// and it stages the sysroot and resource dir beside itself): the key
    /// of the runtime's cached objects.
    prot fn _rt_fingerprint(self) -> string {
        // the compiler by identity: hashing a several-hundred-MB binary on
        // every link costs more than the runtime build it guards, and a new
        // build always gets a new inode and mtime
        var exe = env::exe_path()
        var out = exe.copy() + " " + objcache_file_identity(kairo::sref(exe)) + "\n"
        for *p in self._runtime_files() {
            out += CompilerInstance::_rt_stamp(*p)
        }

        return out
    }

    /// every file a runtime object may be built from beside the compiler
    /// itself: every file directly in <runtime root>/rt (sources and the
    /// headers they share), the vendored mimalloc (_runtime_deps: a
    /// submodule bump never touches rt/mimalloc.c), the argument record,
    /// the os layer's headers and compiler-rt's.
    ///
    /// One set for all of the runtime's objects, not each one's own
    /// includes: any change rebuilds all of them, which costs only the
    /// first link after it, and no include an object reads can be left out.
    /// The object cache's key and the library's manifest both read it.
    /// Sorted per directory, so neither follows readdir.
    priv fn _runtime_files(self) -> [string] {
        var files: [string]
        var rroot           = self._runtime_root()
        if rroot.is_empty() {
            return files
        }

        var rt = Path::join_str(rroot, ResourceLayout::rt_subdir())
        for *name in LinkFS::list_dir(rt) {
            var p = rt.copy() + "/" + *name
            if LinkFS::is_file(p) {
                files.push(p)
            }
        }

        files.sort()

        for *p in self._runtime_deps() {
            files.push(p->copy())
        }

        // The argument record and the header it includes.
        var sdir = self._start_record_dir()
        if !sdir.is_empty() {
            files.push(
                Path::join_str(sdir, ResourceLayout::start_record_source()),
            )

            files.push(Path::join_str(sdir, "start_record.hh"))
        }

        // An os-layer target's runtime (UEFI, a machine with no OS) is compiled
        // from the os root's include dir too: its sources, and the headers
        // standing in for a C library, which sit in their own folder (nolibc).
        // free_start.c reaches a hosted target too (Linux under
        // --freestanding), where _os_include_dir is empty: stamp its dir or
        // an edit there links the stale object
        var os_inc = self._os_include_dir()
        if os_inc.is_empty() {
            os_inc = self._free_start_dir()
        }

        if !os_inc.is_empty() {
            var dirs: [string] = [os_inc.copy(), self._nolibc_include_dir()]
            for *dir in dirs {
                var shims = LinkFS::list_dir(*dir)
                shims.sort()
                for *name in shims {
                    files.push(dir->copy() + "/" + *name)
                }
            }
        }

        // compiler-rt's helpers, where the runtime takes them; the sources
        // stamp their dir's headers with them.
        var helpers = self._builtins_sources()
        if !helpers.is_empty() {
            var crt   = self._builtins_src_dir()
            var names = LinkFS::list_dir(crt)
            names.sort()
            for *name in names {
                if LinkText::ends_with(name->copy(), ".h")
                    || LinkText::ends_with(name->copy(), ".inc") {
                    files.push(crt.copy() + "/" + *name)
                }
            }

            for *f in helpers {
                files.push(f->copy())
            }
        }

        return files
    }

    /// copies the cache entry `entry` to `obj`; false (compile it)
    /// when there is none or it does not read as an object file.
    ///
    /// Entries are only ever renamed into place whole
    /// (_rt_cache_store), so a partial write is never seen; the
    /// parse guards against what else can damage a file in a cache
    /// directory (a full disk, a crash of the file system, a hand
    /// edit), which would otherwise fail the link instead of
    /// rebuilding the object.
    prot static fn _rt_cache_fetch(const entry: string, const obj: string) -> bool {
        if !LinkFS::is_file(entry) {
            return false
        }

        // under -O3/-O4 the runtime is built as bitcode for the LTO link: an
        // entry that is neither bitcode nor an object is a torn or foreign file
        {
            var buf = llvm::MemoryBuffer::getFile(
                llvm::Twine(kairo::sref(entry)),
                false, // IsText
                false, // RequiresNullTerminator
            )

            if buf.getError().value() != 0 {
                return false
            }

            var bytes = buf.get()->getBuffer()
            if !llvm::isBitcode(bytes.bytes_begin(), bytes.bytes_end()) {
                var o = llvm::object::ObjectFile::createObjectFile(
                    llvm::MemoryBufferRef(bytes, kairo::sref("")),
                )

                if !(o as bool) {
                    llvm::consumeError(o.takeError())
                    return false
                }
            }
        }

        // A run beside this one may be linking the `obj` that is there.
        return publish_copy(entry, obj)
    }

    /// stores the object `obj` as the cache entry `entry`: copied to
    /// a private name and renamed into place, so a parallel link reads
    /// the whole object or none; two runs that both missed write the
    /// same bytes and the last rename wins. Then the slot's older
    /// entries (`<stem>-<slot>-*.o`, other inputs) are removed.
    ///
    /// ### Returns
    /// true when the entry was written.
    prot static fn _rt_cache_store(const obj: string, const entry: string) -> bool {
        if !publish_copy(obj, entry) {
            return false
        }

        var dir  = LinkFS::parent(entry)
        var name = LinkFS::filename(entry)
        // Through the last '-': <stem>-<slot>-. A stem may itself hold
        // '-', the two hashes never do.
        var cut   = name.size()
        var found = false
        while cut > 0 {
            cut -= 1
            if name.data()[cut] == ('-' as u8) {
                found = true
                break
            }
        }

        if !found {
            return true
        }

        var prefix = name[0..cut + 1].copy()

        for *other in LinkFS::list_dir(dir) {
            if *other == name || !other->starts_with(prefix) || !other->ends_with(".o") {
                continue
            }

            // Only <prefix><hash>.o; the slot hash already separates stems
            // that share a prefix, this is belt and braces.
            var rest = (*other)[prefix.size()..].copy()

            if find(rest, "-", 0) != usize::MAX {
                continue
            }

            LinkFS::remove(dir.copy() + "/" + *other)
        }

        return true
    }

    /// removes the runtime cache's entries no store has refreshed for
    /// 30 days (a target or option set no longer used) and private
    /// copies a crashed store left (a day old); then, past
    /// CACHE_LIBRARY_MAX_BYTES, the oldest-stored entries other than
    /// `used` (what this run fetched or stored), as the object cache
    /// does (cache_evict_to_cap). Run after a store, which is
    /// rare; a hit lists nothing.
    prot static fn _rt_cache_gc(const dir: string, const used: [string]) {
        if dir.is_empty() {
            return
        }

        var now                     = now_ns()
        var kept:  [CacheEntryStat]
        var total: u64              = 0
        for *name in LinkFS::list_dir(dir) {
            var p = dir.copy() + "/" + *name
            if !LinkFS::is_file(p) {
                continue
            }

            // A publish lock left by a crashed build (lock_file_take takes
            // over such a lock for its own entry; this removes the rest).
            if name->ends_with(".lock") && !LinkFS::is_dir(p) {
                var lm: u64 = 0
                var ls: u64 = 0
                if file_stat(p, &lm, &ls) && now > lm && now - lm > PUBLISH_LOCK_STALE_NS {
                    Path::remove_file(p)
                }

                continue
            }

            var partial = is_leftover_temp(*name)
            var last    = LinkFS::mtime(p)
            var limit   = if (partial) => (CACHE_PARTIAL_MAX_AGE_NS) else => CACHE_ENTRY_MAX_AGE_NS
            if last != 0 && now > last && now - last > limit {
                LinkFS::remove(p)
                continue
            }

            if !partial {
                var pinned = false
                for var i: usize = 0; i < used.size(); ++i {
                    if used[i] == p {
                        pinned = true
                        break
                    }
                }

                var bytes = LinkFS::size(p)
                kept.push(
                    CacheEntryStat { path: p.copy(), at: last, bytes: bytes, pinned: pinned },
                )

                total += bytes
            }
        }

        cache_evict_to_cap(&kept, total, CACHE_LIBRARY_MAX_BYTES, now)
    }

    /// # The Kairo library (--kairo-lib)

    /// builtin, std and the runtime, as objects the link takes
    /// lazily (_lib_lazy): what a link of objects from separate
    /// `kcc -c` runs needs and none of those runs wrote.
    ///
    /// Cached per target and code generation options, under
    /// the toolchain's cache root (_cache_root), and rebuilt when the compiler or any source
    /// it was built from changes (the manifest records each one's
    /// mtime). Built before the inputs, in a session of its own
    /// (_compile_library), when the cache has none: the inputs meet the
    /// same state whether the library was there or not. Lazy, so the
    /// builtin and std files an input reaches keep the run's own objects,
    /// and an unused std module costs nothing
    priv fn _kairo_lib(self) -> bool {
        var dir = self._kairo_lib_dir()
        if dir.is_empty() { // no cache root: the run's own objects are all there is
            return true
        }

        if self._read_kairo_lib(dir) {
            return true
        }

        if !self._build_kairo_lib(dir) {
            self._diag->report(
                DiagID::L007E,
                f"cannot build the Kairo library in {dir}",
            ).emit()
            return false
        }

        if !self._read_kairo_lib(dir) {
            self._diag->report(
                DiagID::L007E,
                f"the Kairo library in {dir} is incomplete",
            ).emit()
            return false
        }

        return true
    }

    /// the toolchain's cache root (API/EnvNames.k), shared by the
    /// Kairo library (_kairo_lib_dir), the runtime objects
    /// (_rt_cache_dir) and the LTO cache. "" when no variable names
    /// one: nothing is cached.
    prot static fn _cache_root() -> string {
        return cache_root()
    }

    /// The library build's entry file. A module that it does not reach is
    /// missing at a link of separately compiled objects, and on a target with
    /// an operating system std's root reaches nothing of sys and not std::fs.
    /// A tree without sys, or without the os below it, is complete: its library
    /// is std alone. The conditions are the tiers of Lib/sys/TIERS: an import of
    /// a module that the target's tier loses is an error.
    /// Not sys::args: it names the argument record (start_record.hh) by weak
    /// symbols, for which no linker takes an object out of a library. A program
    /// would link and read the arguments through a null address
    priv fn _lib_entry(self) -> string {
        var *pp   = &self.invocation()->pp
        var entry = "pub import std\n"
        if !pp->registers_root(SYS_ROOT)
            || !LinkFS::is_file(pp->root_dir(SYS_ROOT) + "/handle.k")
            || !LinkFS::is_dir(pp->root_dir(OS_ROOT)) {
            return entry
        }

        entry += "import sys::handle\nimport sys::sync\nimport sys::time\n"
        entry += "eval if defined!(__unix__) || defined!(__APPLE__) || defined!(_WIN32) {\n    import sys::process\n}\n"
        if LinkFS::is_file(pp->root_dir(STD_ROOT) + "/fs.k") {
            entry += "eval if defined!(__unix__) || defined!(__APPLE__) || defined!(_WIN32) || defined!(__wasi__)\n"
            entry += "    || defined!(__UEFI__) || defined!(__kairo_env_code16__) || defined!(__i386__)\n"
            entry += "    || defined!(__x86_64__) {\n    import std::fs\n}\n"
        }

        return entry
    }

    /// The cache directory for this target and option set; "" without a root.
    priv fn _kairo_lib_dir(self) -> string {
        var root = CompilerInstance::_cache_root()
        if root.is_empty() || self._backend == &null {
            return ""
        }

        // What the objects' code depends on: the compiler, the target and
        // its ISA words, the code generation and optimization words, debug
        // info, where builtin and std are read from, and every word that
        // decides which header a library file gets or what a macro is in it:
        // the library is compiled on the line of the run that builds it. Not
        // the warnings
        var key               = env::exe_path() + "\n" + self._backend->triple()
        var *inv              = self.invocation()
        var missing: [string]
        for *w in FlagTranslator::target(inv->target, ClangSpelling::Driver) {
            key += "\n" + *w
        }

        // --march is no word of target() or codegen() (it rides the driver
        // probe), and the library's objects are compiled for it: a link for
        // the baseline CPU must not take a library built for x86-64-v3.
        // resolved_cpu is what the host CPU default or a `native` spelling
        // resolved to, features included, which no word spells.
        for *w in FlagTranslator::march_driver(inv->target) {
            key += "\n" + *w
        }

        key += "\nhost-cpu " + inv->target.resolved_cpu()

        // The user's clang words the probe compiles the library with too
        // (-fsanitize=, -fPIE, -fno-builtin).
        for *w in FlagTranslator::tu_driver_words(inv->codegen.cxx_flags, self._no_libc_calls()) {
            key += "\n" + *w
        }

        for *w in FlagTranslator::codegen(&*inv, unwrap!(self._backend)->triple(), ClangSpelling::Driver, &missing) {
            key += "\n" + *w
        }

        var osz: i32 = 0
        if inv->codegen.opt_size_z {
            osz = 2
        } else if inv->codegen.opt_size {
            osz = 1
        }

        for *w in FlagTranslator::optimization(inv->codegen.opt_level, osz, inv->codegen.f_vectorize, ClangSpelling::Driver) {
            key += "\n" + *w
        }

        key += f"\ndebug={FlagTranslator::debug_on(inv->codegen)}"
        // The library is compiled with the cc1 spelling, where the section
        // split follows the link's gc; the Driver words above never show it.
        key += f"\nsplit-sections={inv->splits_kairo_sections()}"
        // Kairo's own passes are registered with the pipeline, not spelled
        // as cc1 words, so one turned off is named here.
        for *name in inv->codegen.kairo_pass_off {
            key += "\nkairo-pass off " + *name
        }

        // No cc1 word either: the library's own `*T` reads change.
        if inv->codegen.nonnull_ptrs() {
            key += "\nnonnull-safe-pointers"
        }

        for var row: usize = 0; row < library_roots()->size(); ++row {
            key += "\n" + self.invocation()->pp.root_dir(row)
        }

        key += "\nentry " + self._lib_entry()

        // A header in a directory of the user's stands in for the one of that
        // name a library file includes. In order: the first directory that
        // has the name wins, and the last word for a macro. A relative
        // directory of CPATH's is another one in each working directory
        for *w in unwrap!(self._backend)->header_words() {
            key += "\n" + Path::absolute_if_exists(w->copy())
        }

        // A -D is a macro of every Kairo file, the library's not excepted
        var *pp = &self.invocation()->pp
        for *d in pp->defines {
            key += "\ndefine " + *d
        }

        for *f in pp->force_includes {
            key += "\nforce-include " + *f
        }

        if !pp->prelude_path.is_empty() {
            key += "\nprelude " + pp->prelude_path
        }

        // Macros the driver defines after it has read the inputs. The builtin's
        // Global is System inlined, or the kairo_global_* symbols
        // (_settle_global_allocator)
        if self.invocation()->pp.global_allocator_set {
            key += "\nglobal-allocator-set"
        }

        // The handler macros: the library calls the program's
        // handlers, or the defaults.
        if self.invocation()->pp.handlers_set != 0 {
            key += f"\nhandlers-set={self.invocation()->pp.handlers_set as u32}"
        }

        // The library's files read __KAIRO_STACK_SIZE__, and the runtime's
        // C sources get it as a -D: one library per stack size.
        var stack = self.invocation()->stack_size_macro_value()
        key += if (stack == 0) => ("\nstack-size=none") else => f"\nstack-size={stack}"

        // The os layer's runtime is linked: its own heap set-up (System over
        // StaticHeap's pages).
        if self._os_runtime() {
            key += "\nos-runtime"
        }

        // The runtime's heap object is built two ways (_start_runtime), and
        // its panic site tables.
        if self._rt_heap_keeps_libc() {
            key += "\nheaplib=libc"
        }

        if self.invocation()->linker.no_libs() {
            key += "\nno-default-libs"
        }

        // The runtime objects the library holds: --entry, --image and --no-crt
        // pick the start code, so a library made for one link may have none
        // for the next. --freestanding also changes how rt's C is compiled.
        for *src in self._runtime_sources() {
            key += "\nrt " + src->path
        }

        if self._freestanding() {
            key += "\nfreestanding"
        }

        var h   = llvm::xxh3_64bits(kairo::sref(key))
        var hex = llvm::utohexstr(h)
        return root + "/lib/" + unwrap!(self._backend)->triple() + "-" + kairo::std::from_std_string<string>(
            hex,
        )
    }

    /// The library's objects from `dir`'s manifest into _lib_lazy; false
    /// when there is none or a recorded source has changed.
    priv fn _read_kairo_lib(self, const dir: string) -> bool {
        var objs:   [string]
        var archive          = ""
        if !CompilerInstance::_check_kairo_lib(dir, &objs, &archive) {
            return false
        }

        for *o in objs {
            self._lib_lazy.push(o->copy())
        }

        self._lib_archive = archive.copy()
        // Last use, for _gc_kairo_libs.
        LinkFS::write(dir.copy() + "/used", "")
        return true
    }

    /// The objects and the archive `dir`'s manifest names, into `objs`
    /// and `archive`; false when there is no manifest, it names no object,
    /// a recorded source has changed or a named file is missing. Reads
    /// only: _build_kairo_lib asks it too, of a library another build may
    /// have just published.
    priv static fn _check_kairo_lib(const dir:      string,
                                    @inout objs:    [string],
                                    @inout archive: string) -> bool {
        var text = ""
        if !LinkFS::read(dir.copy() + "/manifest", &text) {
            return false
        }

        var start: usize = 0
        for var i: usize = 0; i <= text.size(); ++i {
            if i < text.size() && text.data()[i] != ('\n' as u8) {
                continue
            }

            var line = text[start..i].copy()
            start = i + 1
            if line.starts_with("obj ") {
                objs.push(dir.copy() + "/" + line[4..].copy())

                continue
            }

            if line.starts_with("ar ") {
                archive = dir.copy() + "/" + line[3..].copy()
                continue
            }

            if line.starts_with("src ") {
                // `src <mtime> <path>`: the path may hold spaces, the mtime not.
                var rest       = line[4..].copy()
                var sp:  usize = 0
                while sp < rest.size() && rest.data()[sp] != (' ' as u8) {
                    sp += 1
                }

                if sp >= rest.size() {
                    return false
                }

                var want = rest[0..sp].copy()
                var path = rest[sp + 1..].copy()

                if f"{LinkFS::mtime(path)}" != want {
                    return false
                }
            }
        }

        for *o in objs {
            if !LinkFS::is_file(*o) {
                return false
            }
        }

        if !archive.is_empty() && !LinkFS::is_file(archive) {
            return false
        }

        return objs.size() > 0
    }

    /// builds the library into `dir`: a virtual entry that imports
    /// std (so builtin and every std module are reached under their
    /// own module paths), and the runtime, written to a private
    /// directory and renamed into place, so parallel builds never see
    /// half a library.
    priv fn _build_kairo_lib(self, const dir: string) -> bool {
        // never another process's: one sharing this pid on another host
        // would lose its half-built tree to the remove_tree below
        var tmp = temp_path_for(dir)
        LinkFS::remove_tree(tmp)
        if !LinkFS::make_dirs(tmp) {
            return false
        }

        var saved_dir  = self._obj_dir.copy()
        var saved_run  = self._run_dir.copy()
        var saved_objs = self._native_objs.size()
        var saved_lazy = self._lib_lazy.size()
        self._obj_dir = tmp.copy()
        self._run_dir = ""
        finally {
            self._obj_dir = saved_dir.copy()
            self._run_dir = saved_run.copy()
        }

        var built = false
        finally {
            if !built {
                LinkFS::remove_tree(tmp)
            }
        }

        var objs:  [string]
        var files: [string]
        if !self._compile_library(tmp, &objs, &files) || !self._compile_runtime() {
            return false
        }

        for var i: usize = saved_objs; i < self._native_objs.size(); ++i {
            objs.push(self._native_objs[i].copy())
        }

        while self._native_objs.size() > saved_objs {
            self._native_objs.pop()
        }

        // the runtime's lazy objects (every_tier, uefi_main) are the
        // library's too: every library member is linked lazily, and tmp's
        // paths must not reach this run's link
        for var i: usize = saved_lazy; i < self._lib_lazy.size(); ++i {
            objs.push(self._lib_lazy[i].copy())
        }

        while self._lib_lazy.size() > saved_lazy {
            self._lib_lazy.pop()
        }

        var man = ""
        // A MinGW link takes the library as an archive (LinkJob::lazy_archive).
        // Normalized first: kairo's spelling (x86_64-windows-gnu) has no
        // vendor, and llvm::Triple reads its second field as one.
        var norm = llvm::Triple::normalize(kairo::sref(unwrap!(self._backend)->triple()))
        if llvm::Triple(llvm::Twine(norm)).isWindowsGNUEnvironment() {
            if !LinkFS::write_archive(tmp.copy() + "/libkairo.a", objs) {
                return false
            }

            man += "ar libkairo.a\n"
        }

        for *o in objs {
            if !o->starts_with(tmp.copy() + "/") {
                return false
            }

            man += "obj " + (*o)[tmp.size() + 1..].copy() + "\n"
        }

        man += f"src {LinkFS::mtime(env::exe_path())} {env::exe_path()}\n"
        for *p in files {
            man += f"src {LinkFS::mtime(*p)} {*p}\n"
        }

        for *p in self._runtime_files() {
            man += f"src {LinkFS::mtime(*p)} {*p}\n"
        }

        for *p in self.invocation()->pp.force_includes {
            man += f"src {LinkFS::mtime(*p)} {*p}\n"
        }

        if !LinkFS::write(tmp.copy() + "/manifest", man) {
            return false
        }

        // The check and the rename run under `<dir>.lock`, so two builds
        // that both missed publish one at a time: the second sees the
        // first's library in its check and uses it. A lock not had in time
        // (lock_file_take's bound) leaves the publish unlocked, where a
        // rename that loses the race still fails safe (below). The lock is
        // dropped before the slow parts, removing a stale tree and the gc.
        var lock = dir.copy() + ".lock"
        var locked = lock_file_take(
            lock,
            PUBLISH_LOCK_STALE_NS,
            PUBLISH_LOCK_WAIT_NS,
        )

        var aside = ""
        var how   = self._publish_kairo_lib(dir, tmp, &aside)
        if locked {
            lock_file_drop(lock)
        }

        if !aside.is_empty() {
            LinkFS::remove_tree(aside)
        }

        if how == LibPublish::Renamed {
            built = true
        }

        if how == LibPublish::Renamed || how == LibPublish::Copied {
            self._gc_kairo_libs(dir)
            return true
        }

        if how == LibPublish::Theirs {
            return true
        }

        // Another build got there first: theirs is as good as this one.
        return LinkFS::is_dir(dir)
    }

    /// Compiles builtin and std into `tmp`: the objects go to `objs`, the
    /// source files read to `files`.
    ///
    /// In a session of its own, freed before the program's files are read. A
    /// file is checked once in a session, against the C++ headers known by
    /// then: an extension whose `requires` clause asks
    /// `__builtin_is_declared` about a name none of them declares leaves the
    /// tree. The library reads few headers, so in the program's session its
    /// answers would take conversions such as `string` to `cxx::std::string`
    /// from a program that imports <string>
    priv fn _compile_library(self,
                             const tmp:    string,
                             @inout objs:  [string],
                             @inout files: [string]) -> bool {
        // A real file in the private directory: an action loads its input by
        // path, and a virtual buffer is not found that way
        var text = tmp.copy() + "/kairo-lib.k"
        if !LinkFS::write(text, self._lib_entry()) {
            return false
        }

        // clang's startup parses the --mllvm words into LLVM's options, which
        // are the process's: this session's ends before the library's begins. One
        // that failed has said why, and the library's would say it again
        var *be = unwrap!(self._backend)
        be->startup()
        if !be->ready() {
            return false
        }

        // It has the options while it lives: they move there and back
        var *lib = @create CompilerInstance(self.invocation(), true)
        lib->_take_ice_hook()
        finally {
            self._take_ice_hook()
            *self.invocation() = std::move(*lib->invocation())
            @destroy lib
        }

        lib->_link_out = self._link_out.copy()
        lib->_obj_dir  = tmp.copy()
        lib->initialize(Path::cwd())
        lib->_define_program_macros()
        var *action = @create FrontendAction(
            Path(text), // after the write: a Path stats on construction
            ModulePath(),
            &*lib->_g_scope,
            unwrap!(lib->_imp),
            lib,
        )

        finally {
            @destroy action
        }

        action->run()
        if action->result.had_fatal || lib->_diag->error_count() != 0 {
            // Only here: what is no error is the program's session to say, and
            // a run that finds the library in the cache prints none of it
            lib->flush_errors()
            return false
        }

        for *o in action->result.objects {
            objs.push(o->copy())
        }

        var n = lib->_sm->file_count()
        for var i: usize = 0; i < n; ++i {
            var p = lib->_sm->get_filename(i as FileID)
            // Virtual buffers (-D) have no file; the entry is in tmp, which
            // _publish_kairo_lib moves
            if !p.is_empty() && LinkFS::is_file(p) && !p.starts_with(tmp.copy() + "/") {
                files.push(p.copy())
            }
        }

        return true
    }

    /// Moves the library built in `tmp` into `dir`; the caller holds
    /// `dir`'s lock when it could take it.
    ///
    /// A library already there was stale when _kairo_lib read it, and is
    /// moved aside to `aside` (the caller removes it), since a rename
    /// cannot replace a full directory. It is checked again first: a
    /// parallel build that missed too may have published its fresh library
    /// during this build, and moving that one aside would pull it from
    /// under that build's own read of it. Then theirs is used and this one
    /// is dropped. If a parallel build renames its fresh one in after the
    /// check, the rename fails and theirs is used.
    priv fn _publish_kairo_lib(self,
                               const dir:    string,
                               const tmp:    string,
                               @inout aside: string) -> LibPublish {
        if LinkFS::is_dir(dir) {
            var their_objs:   [string]
            var their_archive          = ""
            if CompilerInstance::_check_kairo_lib(
                dir,
                &their_objs,
                &their_archive,
            ) {
                return LibPublish::Theirs
            }

            var old = f"{dir}.stale-{unique_suffix()}"
            if LinkFS::rename(dir, old) {
                aside = old.copy()
            }
        }

        if LinkFS::rename(tmp, dir) {
            return LibPublish::Renamed
        }

        // Windows refuses to rename a directory while any process has a file
        // in it open or mapped. A copy has no open files, so it renames into
        // place as atomically as tmp would have
        if !LinkFS::is_dir(dir) {
            var copy = f"{dir}.copy-{unique_suffix()}"
            LinkFS::remove_tree(copy)
            if LinkFS::copy_tree(tmp, copy) && LinkFS::rename(copy, dir) {
                return LibPublish::Copied
            }

            LinkFS::remove_tree(copy)
        }

        return LibPublish::Nothing
    }

    /// removes the cached libraries beside `keep` that no link has
    /// used for 30 days, and what a crashed build left (a day old);
    /// then, past CACHE_LIBRARY_MAX_BYTES, the least recently used
    /// others, a crashed build's trees included (cache_evict_to_cap).
    ///
    /// Every compiler rebuild and every option set leaves a library
    /// of its own, and nothing else removes them. Run when a library
    /// is built, which is rare; a link only touches `used`
    /// (_read_kairo_lib). `keep`, the one this run built, is never
    /// removed.
    priv fn _gc_kairo_libs(self, const keep: string) {
        var root                    = LinkFS::parent(keep)
        var now                     = now_ns()
        var kept:  [CacheEntryStat]
        var total: u64              = LinkFS::tree_size(keep)
        for *name in LinkFS::list_dir(root) {
            var p = root.copy() + "/" + *name
            if p == keep || !LinkFS::is_dir(p) {
                continue
            }

            // A publish lock left by a crashed build (lock_file_take takes
            // over such a lock for its own entry; this removes the rest).
            if name->ends_with(".lock") && !LinkFS::is_dir(p) {
                var lm: u64 = 0
                var ls: u64 = 0
                if file_stat(p, &lm, &ls) && now > lm && now - lm > PUBLISH_LOCK_STALE_NS {
                    Path::remove_file(p)
                }

                continue
            }

            var partial = is_leftover_temp(*name)

            var last = LinkFS::mtime(p.copy() + "/used")
            if last == 0 {
                last = LinkFS::mtime(p.copy() + "/manifest")
            }

            if last == 0 {
                last = LinkFS::mtime(p)
            }

            var limit = if (partial) => (CACHE_PARTIAL_MAX_AGE_NS) else => CACHE_ENTRY_MAX_AGE_NS
            if last != 0 && now > last && now - last > limit {
                LinkFS::remove_tree(p)
                continue
            }

            // A leftover tree under the age bound counts inside the cap too:
            // a `.copy-` tree is a whole library. A tree a live publish is
            // still writing is minutes old, inside CACHE_RECENT_STORE_NS,
            // which the cap never evicts.
            var bytes = LinkFS::tree_size(p)
            kept.push(
                CacheEntryStat { path: p.copy(), at: last, bytes: bytes, tree: true },
            )

            total += bytes
        }

        cache_evict_to_cap(&kept, total, CACHE_LIBRARY_MAX_BYTES, now)
    }
}
