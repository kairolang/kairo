/// --- The Kairo Project ---------------------------- Driver/InputSet.k --- ///
///
///   What a run read, and whether it would read the same again.
///
///   record() writes the inputs of a run as lines of a manifest: the
///   fingerprint (schema, compiler version, command line, host CPU, working
///   directory, steering environment, renderer), the executable, one line per
///   file with its stat and content hash, one per directory an import resolves
///   through, and what imports found among the libraries and the pinned files.
///   check() reads such lines back in a later process, asks that process's
///   import resolver the same questions, and names the first difference.
///
///   The lines are the caller's: it keeps its own beside them and passes them
///   all, and a line of a kind this file does not write is skipped. The run
///   manifest of incremental Sema (ModuleRecords.k) is one such file.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "llvm/ADT/StringSet.h"
ffi "c++" import "Native/Shims.hh"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import API::EnvNames::EnvNames
import API::FS::*
import Driver::CacheFormat::{
    fingerprint_prefix,
    fingerprint_schema_key,
    fingerprint_version_key,
}
import Driver::ObjectCache::ObjectCache
import Native::ObjCache::objcache_file_hash
import Native::Shims::kairo_version
import Resolution::ImportProbe::ImportResolver
import Resolution::SearchRoot::read_module_pin
import Support::Ascii::{
    copy_strings,
    find,
    parse_decimal,
    split,
    utf8_next,
}
import Support::FileIO::AtomicFile::{
    file_stat,
    is_leftover_temp,
    now_ns,
}
import Support::FileIO::Path::Path
import Support::Tuning::{
    MTIME_SLACK_NS,
    NS_PER_SEC,
}
import std::env
import std::io

/// The environment variables a run can read that steer which files it finds
/// or how it renders (sysroot, SDK, include search, colour). Others are not
/// keyed (Compiler/Spec/IncrementalSema.md#phase-2, "not covered").
///
/// The whole cache-root chain (API/EnvNames.k cache_root()), not only its
/// first link: with no KAIRO_SYSROOT_CACHE and no KAIRO_CACHE_DIR, HOME
/// (or XDG_CACHE_HOME, or LOCALAPPDATA) decides which cached sysroot a
/// target without a bundled one gets, so its headers, and a run that
/// changed it was a hit replaying the other root's verdict.
fn incr_env_names() -> [string] {
    var v = Vector<string>()
    v.push(EnvNames::kairo_sysroot_share())
    v.push(EnvNames::kairo_sysroot_cache())
    v.push(EnvNames::kairo_cache_dir())
    v.push(EnvNames::xdg_cache_home())
    v.push(EnvNames::home())
    v.push(EnvNames::local_app_data())
    v.push(EnvNames::kairo_incr_test())
    v.push(EnvNames::sdkroot())
    v.push(EnvNames::developer_dir())
    v.push(EnvNames::kairo_host_root())
    v.push(EnvNames::nix_cflags_compile())
    v.push(EnvNames::pkg_config_sysroot_dir())
    v.push(EnvNames::pkg_config_libdir())
    v.push(EnvNames::cpath())
    v.push(EnvNames::c_include_path())
    v.push(EnvNames::cplus_include_path())
    v.push(EnvNames::include())
    v.push(EnvNames::lib())
    v.push(EnvNames::xwin())
    v.push(EnvNames::msvc_cache())
    v.push(EnvNames::no_color())
    v.push(EnvNames::term())
    return v
}

/// One file a run read: its path and the hash of the bytes it read ("" when
/// only the disk has them: they are hashed when the file is recorded).
pub struct SourceRead {
    pub var path: string
    pub var hash: string
}

/// Orders by path.
fn source_read_cmp(a: *const SourceRead, b: *const SourceRead) -> Ordering {
    return a->path <=> b->path
}

extend SourceRead {
    pub fn copy(const self) -> SourceRead {
        var r = SourceRead()
        r.path = self.path.copy()
        r.hash = self.hash.copy()
        return r
    }
}

/// Everything a run read (CompilerInstance::inputs_read).
pub struct InputsRead {
    pub var sources:   [SourceRead] ///< every SourceManager file
    pub var headers:   [string] ///< every header-set file path
    pub var roots:     [string] ///< the import search roots
    pub var libraries: [string] ///< the roots with their names (ImportResolver::root_names)
    pub var pin_files: [string] ///< the files outside the graph whose pin decided an import (ImportResolver::pin_files)
    pub var missing:   [string] ///< the module.k files looked for that were not there (missing_module_files)
    pub var probed:    [string] ///< the directories an import was looked for in (probed_dirs)
    pub var pinned:    [string] ///< what imports found among pinned files (pin_answers)
    pub var objects:   [string] ///< the objects the link takes
}

/// What became of a file since its stamp was taken.
pub enum FileChange derives u8 {
    Same,
    Added, ///< it was missing
    Removed,
    Edited,
}

/// One file as it was read: its stat and the hash of its bytes.
pub struct FileStamp {
    pub var mtime: u64    = 0         ///< 0: never trusted, the bytes are hashed
    pub var size:  u64    = 0
    pub var hash:  string = "missing"
}

extend FileStamp {
    /// The stamp of `path`, whose reader got bytes of the hash `read_hash`
    /// ("": the disk's bytes are hashed) at some time after `since`.
    ///
    /// A file whose mtime is not before `since` gets mtime 0, which change()
    /// never trusts: an edit made while the file was being read, or in the same
    /// clock tick as the stamp, would otherwise keep the old stat and never be
    /// seen.
    pub static fn take(const path: string, const read_hash: string, since: u64) -> FileStamp {
        var s       = FileStamp()
        var mt: u64 = 0
        var sz: u64 = 0
        if !file_stat(path, &mt, &sz) {
            return s
        }

        s.mtime = if (mt + MTIME_SLACK_NS >= since) => 0 else => mt
        s.size  = sz
        s.hash = if (read_hash.is_empty()) => (_hash_file(path)) else => read_hash.copy()
        return s
    }

    /// What became of `path` since. By its stat alone where that can be
    /// trusted, else by its bytes; `paranoid` always reads the bytes. A file
    /// with the same bytes and a new stat gets that stat, once it is old
    /// enough to trust.
    pub fn change(self, const path: string, paranoid: bool) -> FileChange {
        var mt:   u64 = 0
        var sz:   u64 = 0
        var there     = file_stat(path, &mt, &sz)
        if self.hash == "missing" {
            return if (there) => (FileChange::Added) else => FileChange::Same
        }

        if !there {
            return FileChange::Removed
        }

        if !paranoid && self.mtime != 0 && self.mtime == mt && self.size == sz {
            return FileChange::Same
        }

        if sz != self.size || _hash_file(path) != self.hash {
            return FileChange::Edited
        }

        if mt + MTIME_SLACK_NS < now_ns() {
            self.mtime = mt
        }

        return FileChange::Same
    }
}

priv fn _hash_file(const p: string) -> string {
    var h = objcache_file_hash(kairo::sref(p))
    return if (h.is_empty()) => ("missing") else => h
}

pub class InputSet {
    pub var paranoid: bool = false ///< hash every file, trust no stat

    /// What check() found, for a caller that can use a partial match.
    /// `changed`: every Kairo source that is not as it was read, unless the
    /// fingerprint differs: no file is looked at then. `blocked`: the first
    /// difference that is neither the bytes of one of them nor an object.
    pub var changed: [string]
    pub var blocked: string   = ""
    /// check() gave a line a new stat: the caller writes its lines back, and
    /// the next check of that file is a stat again.
    pub var touched: bool = false

    priv var _print: string = "" ///< the fingerprint's lines
    priv var _exe:   string = ""
    priv var _since: u64    = 0

    pub fn InputSet(self) = default

    /// The fingerprint of this run. Called before the run reads its first
    /// file: a file modified after this call has no stat to trust.
    ///
    /// ### Parameters
    /// - `schema`: the version of the caller's file.
    /// - `words`: the command line as given (argv, or kcc's words), the
    ///   program's name first and not keyed, in
    ///   order: every flag that can change Sema, the emitted
    ///   objects or what is printed is in it, so the whole line
    ///   is keyed rather than a list of the flags that matter (a
    ///   false miss costs a run, a false hit a miscompile). The
    ///   observation flags of incremental Sema are left out.
    /// - `host_cpu`: what the host CPU default or a `native` spelling
    ///   resolved to (TargetOptions::resolved_cpu), the one input of the
    ///   objects and of the ffi headers' predefined macros that the
    ///   command line does not spell: the same line on another machine,
    ///   or a cache directory carried to one, must not replay.
    /// - `renderer`: how diagnostics are printed.
    /// - `program`: the macros settled for the whole program (ModuleRecords::setup).
    ///   0 from a caller that settles none.
    pub fn setup(self,
                 const schema:   string,
                 const words:    [string],
                 const host_cpu: string,
                 const renderer: string,
                 program:        u32) {
        self._since = now_ns()
        var args = ""
        for var i: usize = 1; i < words.size(); ++i {
            var w = words[i].copy()
            if w == "--incremental-sema"
                || w == "--incr-verify"
                || w == "--print-incr-status"
                || w == "--incr-paranoid"
                || w == "--time-passes"
                || w == "--print-incr-plan" {
                continue
            }

            args += w + "\n"
        }

        var envs = ""
        for *n in incr_env_names() {
            envs += n->copy() + "=" + LinkFS::env(*n) + "\n"
        }

        self._print = fingerprint_schema_key() + " " + schema + "\n"
        self._print += fingerprint_version_key() + " " + ObjectCache::clean(
            kairo_version(),
        ) + "\n"
        self._print += "f.args " + ObjectCache::hash(args) + "\n"
        self._print += "f.cpu " + ObjectCache::hash(host_cpu) + "\n"
        self._print += "f.cwd " + ObjectCache::hash(Path::cwd().path_data) + "\n"
        self._print += "f.env " + ObjectCache::hash(envs) + "\n"
        self._print += "f.diag " + renderer + "\n"
        self._print += f"f.program {program}\n"
        // The compiler is a file input like any other (stat, then content),
        // not a hash in F: hashing a debug compiler on every run would cost
        // more than the hit saves. KAIRO_INCR_TEST_EXE stands in for it in
        // the tests, which cannot swap the binary under lit.
        self._exe = LinkFS::env(EnvNames::kairo_incr_test_exe())
        if self._exe.is_empty() {
            self._exe = env::exe_path()
        }
    }

    /// The lines of what this run read, after setup().
    pub fn record(self, read: *const InputsRead) -> [string] {
        var out = split(self._print, '\n' as u8, true)
        out.push(f"t {self._since}")
        out.push(self._file_line("exe", self._exe, ""))

        // Every file the run opened, each once, by path order.
        var seen = llvm::StringSet<llvm::MallocAllocator>()
        var all  = Vector<SourceRead>()
        for const *src in read->sources {
            if src->path.is_empty() || seen.contains(kairo::sref(src->path)) {
                continue
            }

            seen.insert(kairo::sref(src->path))
            all.push(src->copy())
        }

        for const *p in read->headers {
            if p->is_empty() || seen.contains(kairo::sref(*p)) {
                continue
            }

            seen.insert(kairo::sref(*p))
            all.push(SourceRead { path: p->copy(), hash: "" })
        }

        all.sort_by(source_read_cmp)

        var dirs               = llvm::StringSet<llvm::MallocAllocator>()
        var dir_list: [string]
        for *e in all {
            out.push(self._file_line("file", e->path, e->hash))
            if e->path.ends_with(".k") {
                InputSet::_dirs_of(e->path, &read->roots, &dirs, &dir_list)
            }
        }

        var pin_files = copy_strings(read->pin_files)
        pin_files.sort()
        for const *p in pin_files {
            if !seen.contains(kairo::sref(*p)) {
                seen.insert(kairo::sref(*p))
                out.push(self._file_line("pin", *p, InputSet::_pin_hash(*p)))
            }
        }

        // A file the graph does not hold joins it by gaining a pin.
        out.push("roots " + InputSet::_list_hash(read->libraries))
        for const *answer in read->pinned {
            out.push("pinned " + *answer)
        }

        // A file added there would answer an import that another file does.
        for const *d in read->probed {
            InputSet::_add_dir(*d, &dirs, &dir_list)
        }

        dir_list.sort()
        for *d in dir_list {
            out.push("dir " + InputSet::_listing(*d) + " " + *d)
        }

        // Of a listed directory too: a module.k made there during the run is in
        // the listing already.
        var missing = copy_strings(read->missing)
        missing.sort()
        for const *p in missing {
            out.push(InputSet::_missing_line(*p))
        }

        for const *o in read->objects {
            out.push(self._file_line("obj", *o, ""))
        }

        return out
    }

    /// `lines`, a record() of this process, brought up to `sources`: a
    /// source with other bytes than its line says gets a new line. Every other
    /// line stays as it was recorded, since a header, a directory or a pin
    /// that moved after it was read is not what this process read.
    ///
    /// **Precondition:** the graph is the one recorded (a live check that has
    /// only re-checked in place since).
    pub fn update(self, @inout lines: [string], const sources: [SourceRead]) {
        var at = llvm::StringMap<u32>()
        for var i: usize = 0; i < sources.size(); ++i {
            at.try_emplace(kairo::sref(sources[i].path), i as u32)
        }

        for var i: usize = 0; i < lines.size(); ++i {
            if !lines[i].starts_with("file ") {
                continue
            }

            var p  = InputSet::_field_rest(lines[i], 4)
            var it = at.find(kairo::sref(p))
            if it == at.end() {
                continue
            }

            var *src = &sources[it->second as usize]
            if src->hash != InputSet::_field(lines[i], 3) {
                lines[i] = self._file_line("file", p, src->hash)
            }
        }
    }

    /// null when this run would read what the run that recorded `lines` read;
    /// else the first difference, in words. `resolver` is this run's, which has
    /// resolved nothing yet.
    pub fn check(self, @inout lines: [string], resolver: *ImportResolver) -> string? {
        self.changed.clear()
        self.touched = false
        self.blocked = self._print_change(lines)
        if !self.blocked.is_empty() {
            return self.blocked.copy()
        }

        var first = ""
        for var i: usize = 0; i < lines.size(); ++i {
            var source = lines[i].starts_with("file ") && lines[i].ends_with(".k")
            if !source && !self.blocked.is_empty() {
                continue
            }

            var why = self._line_change(&lines[i], resolver)
            if why.is_empty() {
                continue
            }

            if first.is_empty() {
                first = why.copy()
            }

            // The link's input, which no module's check reads.
            if lines[i].starts_with("obj ") {
                continue
            }

            if source {
                self.changed.push(InputSet::_field_rest(lines[i], 4))
                if why.starts_with("changed: ") {
                    continue
                }
            }

            if self.blocked.is_empty() {
                self.blocked = why
            }
        }

        if first.is_empty() {
            return null
        }

        return first
    }

    /// The path of an `obj` line, null for any other.
    pub static fn object_of(const line: string) -> string? {
        if !line.starts_with("obj ") {
            return null
        }

        return InputSet::_field_rest(line, 4)
    }

    /// Which part of the fingerprint in `lines` is not this run's; "" for
    /// none.
    priv fn _print_change(self, const lines: [string]) -> string {
        var have = ""
        for const *l in lines {
            if l->starts_with(fingerprint_prefix()) {
                have += l->copy() + "\n"
            }
        }

        if have == self._print {
            return ""
        }

        for *l in split(self._print, '\n' as u8, true) {
            if find(have, l->copy() + "\n", 0) != usize::MAX {
                continue
            }

            var part = InputSet::_field(*l, 0)
            if part == "f.args" {
                return "flags changed"
            } else if part == "f.cpu" {
                return "host CPU changed"
            } else if part == "f.env" {
                return "environment changed"
            } else if part == "f.program" {
                return "the program's handlers or global allocator changed"
            } else if part == fingerprint_version_key() {
                return "compiler changed (version)"
            }

            return part + " changed"
        }

        return "flags changed"
    }

    /// `<kind> <mtime> <size> <hash> <path>` (FileStamp).
    priv fn _file_line(self,
                       const kind:      string,
                       const p:         string,
                       const read_hash: string) -> string {
        return InputSet::_stamp_line(
            kind,
            FileStamp::take(p, read_hash, self._since),
            p,
        )
    }

    /// The `pin` line of a file that was not there when it was looked for,
    /// whether or not it is by the time it is recorded.
    priv static fn _missing_line(const p: string) -> string {
        return InputSet::_stamp_line("pin", FileStamp(), p)
    }

    priv static fn _stamp_line(const kind: string, const s: FileStamp, const p: string) -> string {
        return kind.copy() + f" {s.mtime} {s.size} " + s.hash + " " + p
    }

    /// "" when what `line` records is unchanged, or it records no input; else
    /// the reason. A line whose file was only touched is given its new stat.
    priv fn _line_change(self, @inout line: string, resolver: *ImportResolver) -> string {
        if line.starts_with("dir ") {
            var d = InputSet::_field_rest(line, 2)
            return if (InputSet::_listing(d) == InputSet::_field(line, 1)) => ("")
                   else => "graph changed: " + d
        }

        if line.starts_with("roots ") {
            return if (line[6..] == InputSet::_list_hash(resolver->root_names())) => ("")
                   else => "graph changed: the libraries found"
        }

        if line.starts_with("pinned ") {
            var changed? = resolver->changed_pin(line[7..].copy())
            return if (changed == null) => ("") else => "pin changed: " + unwrap!(changed)
        }

        var kind = InputSet::_field(line, 0)
        if !(kind == "file" || kind == "exe" || kind == "obj" || kind == "pin") {
            return ""
        }

        var p = InputSet::_field_rest(line, 4)
        // Another executable than the one that recorded: the stored line
        // describes that one, and its stat says nothing about this one.
        if kind == "exe" && p != self._exe {
            return "compiler changed: " + self._exe
        }

        var s = FileStamp()
        s.mtime = parse_decimal(InputSet::_field(line, 1))
        s.size  = parse_decimal(InputSet::_field(line, 2))
        s.hash  = InputSet::_field(line, 3)

        // Only the pin of this file is an input.
        if kind == "pin" && s.hash != "missing" {
            var mt: u64 = 0
            var sz: u64 = 0
            var same = file_stat(p, &mt, &sz) && s.mtime != 0 && s.mtime == mt && s.size == sz
            if (same && !self.paranoid) || InputSet::_pin_hash(p) == s.hash {
                return ""
            }

            return "pin changed: " + p
        }

        var was = s.mtime
        match s.change(p, self.paranoid) {
            case FileChange::Same {
                // The same bytes under a new stat: a touch.
                if s.mtime != was {
                    line         = InputSet::_stamp_line(kind, s, p)
                    self.touched = true
                }

                return ""
            } case FileChange::Added {
                return "added: " + p
            } case FileChange::Removed {
                return (if (kind == "exe") => ("compiler changed: ") else => "removed: ") + p
            } case FileChange::Edited {
                if kind == "exe" {
                    return "compiler changed: " + p
                }

                return (if (kind == "obj") => ("object changed: ") else => "changed: ") + p
            }
        }
    }

    /// The directories whose listing can change what an import of `p`
    /// resolves to: its own, and under every search root the same relative
    /// directory and each of its parents. A module file added at any of
    /// them can shadow, collide with or (foo.k beside foo/module.k) change
    /// a resolution with no source edited.
    priv static fn _dirs_of(const p: string,
                            roots:   *const [string],
                            set:     *llvm::StringSet<llvm::MallocAllocator>,
                            list:    *[string]) {
        var own = LinkFS::parent(p)
        InputSet::_add_dir(own, set, list)
        var best = ""
        for const *r in *roots {
            if p.size() > r->size() + 1
                && p.starts_with(r->copy() + "/")
                && r->size() > best.size() {
                best = r->copy()
            }
        }

        if best.is_empty() {
            return
        }

        var rel            = p[best.size() + 1..].copy()
        var segs: [string]
        var cur            = ""
        for var i: usize = 0; i < rel.size(); ++i {
            if rel.data()[i] == ('/' as u8) {
                segs.push(cur)
                cur = ""
            } else {
                var e = utf8_next(rel, i)
                cur += rel[i..e]
                i = e - 1
            }
        }

        for const *r in *roots {
            var d = r->copy()
            InputSet::_add_dir(d, set, list)
            for *s in segs {
                d = d + "/" + *s
                InputSet::_add_dir(d, set, list)
            }
        }
    }

    priv static fn _add_dir(const d: string,
                            set:     *llvm::StringSet<llvm::MallocAllocator>,
                            list:    *[string]) {
        if d.is_empty() || set->contains(kairo::sref(d)) {
            return
        }

        set->insert(kairo::sref(d))
        list->push(d.copy())
    }

    /// The hash of `d`'s module-relevant entries: every `.k` file and
    /// every directory, sorted; "missing" when there is no such directory.
    /// A run's private directory in a --cache-dir holds no module.
    /// Other files (an output binary written into the working directory)
    /// do not count, or every linking run would miss the next.
    priv static fn _listing(const d: string) -> string {
        if !LinkFS::is_dir(d) {
            return "missing"
        }

        var names: [string]
        for *n in LinkFS::list_dir(d) {
            if n->ends_with(".k") {
                names.push(n->copy())
            } else if !is_leftover_temp(*n) && LinkFS::is_dir(d.copy() + "/" + *n) {
                names.push(n->copy() + "/")
            }
        }

        names.sort()
        var s = ""
        for *n in names {
            s += n->copy() + "\n"
        }

        return ObjectCache::hash(s)
    }

    /// The hash of the module path `p` pins, "" for none.
    priv static fn _pin_hash(const p: string) -> string {
        return InputSet::_list_hash(read_module_pin(p.copy()))
    }

    priv static fn _list_hash(const items: [string]) -> string {
        var s = ""
        for const *item in items {
            s += item->copy() + "\n"
        }

        return ObjectCache::hash(s)
    }

    /// Space-separated field `k` of `l`.
    priv static fn _field(const l: string, k: usize) -> string {
        var n:     usize = 0
        var start: usize = 0
        for var i: usize = 0; i <= l.size(); ++i {
            if i == l.size() || l.data()[i] == (' ' as u8) {
                if n == k {
                    return l[start..i].copy()
                }

                n += 1
                start = i + 1
            }
        }

        return ""
    }

    /// Everything from field `k` on: a path may hold spaces.
    priv static fn _field_rest(const l: string, k: usize) -> string {
        var n: usize = 0
        for var i: usize = 0; i < l.size(); ++i {
            if n == k {
                return l[i..].copy()
            }

            if l.data()[i] == (' ' as u8) {
                n += 1
            }
        }

        return ""
    }
}

pub fn Test() -> i32 {
    var errors = 0
    var check = fn (what: string, ok: bool) -> i32 {
        if ok {
            return 0
        }

        io::println(f"FAIL: {what}")
        return 1
    }

    var dir = Path::make_temp_dir("kairo-input-set-test")
    if dir.is_empty() {
        io::println("FAIL: no temp dir")
        return 1
    }

    var a     = dir.copy() + "/a.k"
    var gone  = dir.copy() + "/gone.k"
    var start = now_ns()
    var later = start + 60 * NS_PER_SEC
    Path::write_file(a, "one")

    // written after `start`, so the stat says nothing: same size, other bytes
    var young = FileStamp::take(a, "", start)
    errors += check("a young file has no stat to trust", young.mtime == 0)
    errors += check(
        "the same bytes",
        young.change(a, false) == FileChange::Same,
    )

    errors += check("still too young to trust", young.mtime == 0)
    Path::write_file(a, "two")
    errors += check(
        "an edit in the same tick",
        young.change(a, false) == FileChange::Edited,
    )

    var read = FileStamp::take(a, "0123", later)
    errors += check(
        "the reader's hash is kept",
        read.hash == "0123" && read.mtime != 0,
    )

    errors += check(
        "a trusted stat is enough",
        read.change(a, false) == FileChange::Same,
    )

    errors += check(
        "paranoid reads the bytes",
        read.change(a, true) == FileChange::Edited,
    )

    var none = FileStamp::take(gone, "", start)
    errors += check(
        "a missing file stays missing",
        none.change(gone, false) == FileChange::Same,
    )

    Path::write_file(gone, "x")
    errors += check(
        "a file added",
        none.change(gone, false) == FileChange::Added,
    )

    var there = FileStamp::take(gone, "", start)
    Path::remove_file(gone)
    errors += check(
        "a file removed",
        there.change(gone, false) == FileChange::Removed,
    )

    // a manifest of one source, brought up to a buffer, then to its save
    var words: [string]
    words.push("test")
    var rb = ImportResolver::Builder()
    rb.cwd(Path(dir))
    var *resolver = rb.create_ptr()
    finally {
        @destroy resolver
    }

    var set = InputSet()
    set.setup("1", words, "cpu", "plain", 0)
    var got = InputsRead()
    got.sources.push(SourceRead { path: a.copy(), hash: "" })
    got.roots.push(dir.copy())
    got.libraries = resolver->root_names()
    var lines = set.record(const &got)
    lines.push("row of the caller")
    errors += check(
        "what was just read is unchanged",
        set.check(&lines, resolver) == null,
    )

    got.sources[0].hash = "0123"
    set.update(&lines, got.sources)
    errors += check(
        "a buffer the disk does not hold",
        set.check(&lines, resolver) != null,
    )

    errors += check(
        "it is a changed source and nothing else",
        set.changed.size() == 1 && set.blocked.is_empty(),
    )

    got.sources[0].hash = _hash_file(a)
    set.update(&lines, got.sources)
    errors += check("the buffer saved", set.check(&lines, resolver) == null)

    Path::write_file(dir.copy() + "/b.k", "")
    got.sources.push(SourceRead { path: a.copy(), hash: _hash_file(a) })
    set.update(&lines, got.sources)
    errors += check(
        "a module file added is not brought up",
        set.check(&lines, resolver) != null && !set.blocked.is_empty(),
    )

    var linked = InputSet()
    linked.setup("1", words, "cpu", "plain", 2)
    var handler? = linked.check(&lines, resolver)
    errors += check(
        "a linked object that defines a handler",
        handler != null && handler == "the program's handlers or global allocator changed",
    )

    var other = InputSet()
    words.push("-O1")
    other.setup("1", words, "cpu", "plain", 0)
    var why? = other.check(&lines, resolver)
    errors += check(
        "another command line",
        why != null && why == "flags changed",
    )

    // A live check asks for its edited files alone once the answers are
    // forgotten; what the first check asked is as much an input as before.
    resolver->resolve_module_rel(["m", "first"], Path(dir), true)
    resolver->forget_answers()
    resolver->resolve_module_rel(["m", "second"], Path(dir), true)
    got.pinned = resolver->pin_answers()
    for const *name in ["first", "second"] {
        lines = set.record(const &got)
        errors += check(
            f"no file pins m::{*name}",
            set.check(&lines, resolver) == null,
        )

        // deeper than any directory the record lists
        var pinned = dir.copy() + f"/deep/{*name}/x.k"
        Path::make_parent_dirs(pinned)
        lines = set.record(const &got)
        Path::write_file(pinned, f"module m::{*name}\n")
        resolver->forget_answers()
        why = set.check(&lines, resolver)
        errors += check(
            f"a file that pins m::{*name}",
            why != null && why == "pin changed: " + pinned,
        )

        Path::remove_file(pinned)
        resolver->forget_answers()
    }

    // A module.k above every directory listed; what the record is given to say
    // is that it was not there, whatever the disk has by then.
    var above = dir.copy() + "/up/there/module.k"
    Path::make_parent_dirs(above)
    got.missing.push(above.copy())
    lines = set.record(const &got)
    errors += check(
        "no module.k where one was looked for",
        set.check(&lines, resolver) == null,
    )

    Path::write_file(above, "module geo\n")
    why = set.check(&lines, resolver)
    errors += check(
        "a module.k made where one was looked for",
        why != null && why == "added: " + above,
    )

    lines = set.record(const &got)
    errors += check(
        "a module.k made between the look and the record",
        set.check(&lines, resolver) != null,
    )

    var beside = dir.copy() + "/module.k"
    Path::write_file(beside, "module geo\n")
    got.missing.clear()
    got.missing.push(beside.copy())
    lines = set.record(const &got)
    why   = set.check(&lines, resolver)
    errors += check(
        "a module.k made so in a listed directory",
        why != null && why == "added: " + beside,
    )

    Path::remove_tree(dir)
    return errors
}
