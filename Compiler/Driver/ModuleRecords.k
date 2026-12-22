/// --- The Kairo Project ----------------------- Driver/ModuleRecords.k --- ///
///
/// Incremental Sema, phase 2 (Compiler/Spec/IncrementalSema.md#phase-2):
/// per-module records and the run manifest under
/// <cache-dir>/kairo-cache-v<CACHE_SCHEMA>/mod/, and the all-or-nothing
/// hit decision that lets a run whose inputs did not change skip the
/// frontend (parse, Sema, lowering, emit, the object-key fill) and go
/// to the link with the objects the previous run wrote.
///
///   The HIT decision is the whole-input check, not M(m) over dependency
///   rows: a hit means every input the previous run read is byte-for-byte
///   the same (sources, builtin and std files, every C++ header of every
///   header set, the compiler executable), the command line, the working
///   directory, the steering environment and the diagnostic renderer are
///   the same, no directory the graph resolves through gained or lost a
///   module, and every object the link takes is still the one written. A
///   miss of any kind runs the full pipeline, as without the flag, and
///   rewrites the records. Phase 3 reads the per-module records (interface,
///   dependency rows, header hashes, object keys) that this phase only
///   stores.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/StringSet.h"
ffi "c++" import "Native/Shims.hh"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import API::EnvNames::EnvNames
import API::FS::*
import Driver::CacheFormat::{
    CACHE_SCHEMA,
    INCR_SEMA_SCHEMA,
    cache_dir_name,
    fingerprint_prefix,
    fingerprint_schema_key,
    fingerprint_version_key,
    incr_run_header,
}
import Driver::ObjectCache::ObjectCache
import Native::ObjCache::objcache_file_hash
import Native::Shims::kairo_version
import Resolution::SearchRoot::read_module_pin
import Sema::Incremental::Plan::PlanModule
import Support::Ascii::{
    find,
    parse_decimal,
    rfind_byte,
    split,
    utf8_next,
}
import Support::Escape::{
    json_string,
    json_string_read,
}
import Support::FileIO::AtomicFile::{
    file_stat,
    now_ns,
    publish_bytes,
}
import Support::FileIO::Path::Path
import Support::Tuning::MTIME_SLACK_NS
import std::env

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

/// One file the run read, for the manifest: its path and the hash of the
/// bytes it read ("" when the disk's bytes are hashed at write time).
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

pub class ModuleRecords {
    /// The flag is on and the run is of a shape a record can stand for.
    pub var on:           bool   = false
    pub var verify:       bool   = false ///< --incr-verify
    pub var paranoid:     bool   = false ///< --incr-paranoid: hash every file, trust no stat
    pub var print_status: bool   = false ///< --print-incr-status
    pub var hit:          bool   = false
    pub var status:       string = ""
    /// <cache-dir>/kairo-cache-v<CACHE_SCHEMA>/mod
    pub var dir: string = ""

    /// What the hit run replays, loaded by check().
    pub var old_diag:    string   = ""
    pub var old_warns:   u32      = 0
    pub var old_pthread: bool     = false
    pub var old_objects: [string]
    pub var old_mods:    [string]         ///< "<module>\t<O keys>\t<I(m)>", sorted
    /// What a miss leaves for the re-check plan (Sema/Incremental/Plan.k).
    /// `plan_base`: the only inputs that moved are Kairo sources of the
    /// recorded graph (`changed`, their paths), so the stored rows can say
    /// which modules they reach. Otherwise `plan_all` says why every
    /// module is re-checked: the fallbacks, one per kind of input the rows
    /// cannot see (Compiler/Spec/IncrementalSema.md#phase-3).
    pub var plan_base: bool     = false
    pub var plan_all:  string   = ""
    pub var changed:   [string]
    /// The recorded run reported an error: its records are a baseline for
    /// the plan and never a hit (an error is not replayed).
    pub var old_errors: bool = false
    /// The console consumer's buffer size and the engine's warning count
    /// when the loop started: what the loop added is what a record holds.
    pub var diag0:  usize = 0
    pub var warns0: u32   = 0

    /// What this run collected, for write(). Filled by the FrontendAction
    /// (modules, keys, header files) and by CompilerInstance (the rest).
    pub var mod_names: [string]             ///< module path per record
    pub var mod_hash:  [string]             ///< I(m), parallel
    pub var mod_json:  [string]             ///< the record body, parallel
    pub var mod_plan:  [PlanModule]         ///< the plan record, parallel
    pub var errors:    bool         = false ///< this run reported an error
    pub var keys:      [string]             ///< "<module>\t<O(m)>" per codegen job
    pub var hdr_files: [string]             ///< every header-set file path
    pub var sources:   [SourceRead]         ///< every SourceManager file
    pub var roots:     [string]             ///< the import search roots
    pub var pins:      [string]             ///< files read for a `module a::b` pin (pin_inputs)
    pub var pin_dirs:  [string]             ///< directories listed for pins (pin_dirs)
    pub var objects:   [string]
    pub var pthread:   bool         = false
    pub var diag:      string       = ""
    pub var warns:     u32          = 0

    priv var _f_lines:  string = "" ///< F_sema's parts, one per line
    priv var _manifest: string = ""
    priv var _exe:      string = ""
    priv var _t_start:  u64    = 0
    /// The manifest as check() parsed it, for the refresh a touched-but-same
    /// file triggers (its new mtime goes back in, so the next hit is a stat).
    priv var _lines:     [string]
    priv var _refreshed: bool     = false

    fn ModuleRecords(self) = default

    /// F_sema and the paths, for one input under `cache_dir`.
    ///
    /// ### Parameters
    /// - `words`: the command line as given (argv, or kcc's words), in
    ///   order: every flag that can change Sema, the emitted
    ///   objects or what is printed is in it, so the whole line
    ///   is keyed rather than a list of the flags that matter (a
    ///   false miss costs a run, a false hit a miscompile). The
    ///   observation flags of this feature are left out.
    /// - `host_cpu`: what the host CPU default or a `native` spelling
    ///   resolved to (TargetOptions::resolved_cpu), the one input of the
    ///   objects and of the ffi headers' predefined macros that the
    ///   command line does not spell: the same line on another machine,
    ///   or a cache directory carried to one, must not replay.
    /// - `color`: the diagnostic renderer's colour decision.
    /// - `program`: the macros the driver settled for the whole program
    ///   (CompilerInstance::_settle_global_allocator), bit 0 the global
    ///   allocator's and the handlers' above it. A linked object can turn one
    ///   on, and the command line names its path only.
    pub fn setup(self,
                 const cache_dir: string,
                 const words:     [string],
                 const host_cpu:  string,
                 const input:     string,
                 const output:    string,
                 const format:    string,
                 color:           bool,
                 program:         u32) -> bool {
        self.on = false
        if cache_dir.is_empty() || words.is_empty() {
            return false
        }

        self._t_start = now_ns()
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

        var ver = kairo_version()

        self._f_lines = fingerprint_schema_key() + f" {INCR_SEMA_SCHEMA}.{CACHE_SCHEMA}\n"
        self._f_lines += fingerprint_version_key() + " " + ObjectCache::clean(
            ver,
        ) + "\n"
        self._f_lines += "f.args " + ObjectCache::hash(args) + "\n"
        self._f_lines += "f.cpu " + ObjectCache::hash(host_cpu) + "\n"
        self._f_lines += "f.cwd " + ObjectCache::hash(Path::cwd().path_data) + "\n"
        self._f_lines += "f.env " + ObjectCache::hash(envs) + "\n"
        self._f_lines += "f.diag " + format + (if (color) => (" color") else => " plain") + "\n"
        self._f_lines += f"f.program {program}\n"
        // The compiler is a file input like any other (stat, then content),
        // not a hash in F: hashing a debug compiler on every run would cost
        // more than the hit saves. KAIRO_INCR_TEST_EXE stands in for it in
        // the tests, which cannot swap the binary under lit.
        self._exe = LinkFS::env(EnvNames::kairo_incr_test_exe())
        if self._exe.is_empty() {
            self._exe = env::exe_path()
        }

        self.dir = cache_dir.copy() + "/" + cache_dir_name() + "/mod"
        self._manifest = self.dir.copy() + "/run-" + ObjectCache::hash(
            input.copy() + "\n" + output,
        ) + ".txt"
        self.on = true
        return true
    }

    /// true when the manifest says this run's inputs are the ones
    /// the previous run read; `status` names the first difference.
    pub fn check(self) -> bool {
        self.hit       = false
        self.plan_base = false
        self.plan_all  = "no record"
        self.changed.clear()
        var text = ""
        if !LinkFS::read(self._manifest, &text) {
            self.status = "miss: no record"
            return false
        }

        // The diagnostic stream is the tail, length-prefixed: it may hold
        // any byte, a newline included.
        var at   = find(text, "\ndiag ", 0)
        var tail = ""
        if at == usize::MAX || !text.ends_with("\nend\n") {
            self.status = "miss: damaged record"
            return false
        }

        {
            var p      = at + 6
            var n: u64 = 0
            while p < text.size() && text.data()[p] != ('\n' as u8) {
                n = n * 10 + ((text.data()[p] - ('0' as u8)) as u64)
                p += 1
            }

            p += 1
            if p > text.size()
                || (n as usize) > text.size() - p
                || p + (n as usize) + 4 > text.size() {
                self.status = "miss: damaged record"
                return false
            }

            tail = text[p..p + n as usize].copy()
        }

        self._lines = split(text[0..at + 1].copy(), '\n' as u8, true)
        if self._lines.is_empty() || self._lines[0] != incr_run_header() {
            self.status = "miss: record of another schema"
            return false
        }

        // F_sema first, by part, so the reason says which part moved.
        var have_f = ""
        for *l in self._lines {
            if l->starts_with(fingerprint_prefix()) {
                have_f += l->copy() + "\n"
            }
        }

        if have_f != self._f_lines {
            var mine = split(self._f_lines, '\n' as u8, true)
            for *l in mine {
                if find(have_f, l->copy() + "\n", 0) == usize::MAX {
                    var sp = find(*l, " ", 0)
                    var part = if (sp == usize::MAX) => (l->copy()) else => (*l)[0..sp].copy()
                    if part == "f.args" {
                        self.status = "miss: flags changed"
                    } else if part == "f.cpu" {
                        self.status = "miss: host CPU changed"
                    } else if part == "f.env" {
                        self.status = "miss: environment changed"
                    } else if part == "f.program" {
                        self.status = "miss: the program's handlers or global allocator changed"
                    } else if part == fingerprint_version_key() {
                        self.status = "miss: compiler changed (version)"
                    } else {
                        self.status = "miss: " + part + " changed"
                    }

                    self.plan_all = self.status[6..].copy()

                    return false
                }
            }

            self.status   = "miss: flags changed"
            self.plan_all = "flags changed"
            return false
        }

        // The status is the FIRST difference, as it always was. A changed
        // Kairo source does not end the scan: the plan wants every one of
        // them, and to know that nothing else moved. Anything else does (an
        // added or removed file, a header, the compiler, a directory): the
        // dependency rows say nothing about it, so there is no plan to make.
        self.old_objects.clear()
        self.old_mods.clear()
        self.old_errors = false
        self.plan_all   = ""
        var nmods: usize = 0
        var missed       = false
        for var i: usize = 0; i < self._lines.size(); ++i {
            var l = self._lines[i].copy()
            if l.starts_with("file ")
                || l.starts_with("exe ")
                || l.starts_with("obj ")
                || l.starts_with("pin ") {
                var why = self._check_file(i)
                if !why.is_empty() {
                    if !missed {
                        self.status = "miss: " + why
                        missed      = true
                    }

                    var p = ModuleRecords::_field_rest(l, 4)
                    if l.starts_with("file ") && why.starts_with("changed: ") && p.ends_with(".k") {
                        self.changed.push(p)
                        continue
                    }

                    // The link's input, which no module's check reads.
                    if l.starts_with("obj ") {
                        continue
                    }

                    self.plan_all = why.copy()
                    return false
                }

                if l.starts_with("obj ") {
                    self.old_objects.push(
                        ModuleRecords::_field_rest(self._lines[i], 4),
                    )
                }
            } else if l.starts_with("dir ") {
                var h = ModuleRecords::_field(l, 1)
                var d = ModuleRecords::_field_rest(l, 2)
                if ModuleRecords::_listing(d) != h {
                    if !missed {
                        self.status = "miss: graph changed: " + d
                    }

                    self.plan_all = "graph changed: " + d
                    return false
                }
            } else if l.starts_with("mod ") {
                nmods += 1
                self.old_mods.push(ModuleRecords::_read_mod_line(l))
            } else if l.starts_with("warns ") {
                self.old_warns = (parse_decimal(l[6..].copy()) as u32)
            } else if l.starts_with("pthread ") {
                self.old_pthread = l == "pthread 1"
            } else if l == "errors 1" {
                self.old_errors = true
            }
        }

        self.plan_base = true
        if missed {
            return false
        }

        if self.old_errors {
            self.status = "miss: the recorded run had errors"
            return false
        }

        self.old_diag = tail.copy()
        self.hit      = true
        self.status   = f"hit, {nmods} modules"
        return true
    }

    /// the plan record of every module the manifest names, as the
    /// recorded run wrote them; false when one is missing or damaged
    /// (then there is no plan: every module is re-checked). Read
    /// before write() replaces them.
    pub fn load_plan(self, out: *[PlanModule]) -> bool {
        out->clear()
        for *l in self.old_mods {
            var name = ModuleRecords::_row_name(*l)
            var text = ""
            if !LinkFS::read(self._plan_path(name), &text) {
                return false
            }

            var pm = PlanModule()
            if (!pm.parse(text)) || pm.name != name {
                return false
            }

            out->push(pm)
        }

        return !out->is_empty()
    }

    /// a hit whose check rehashed a touched file writes the new
    /// mtimes back, so the next hit is stat-only again.
    pub fn refresh(self) {
        if !self._refreshed {
            return
        }

        var body = ""
        for *l in self._lines {
            body += l->copy() + "\n"
        }

        publish_bytes(
            self._manifest,
            body + f"diag {self.old_diag.size()}\n" + self.old_diag + "\nend\n",
        )
    }

    /// the records of a run whose Sema ran: one per module first,
    /// then the manifest, each through a private name and a rename,
    /// so a crash leaves either the old set or the new one and never
    /// a manifest naming records that are not there. A run with an
    /// error writes them too, marked (`errors 1`): a baseline for the
    /// next run's plan, never a hit.
    pub fn write(self) -> bool {
        if !LinkFS::make_dirs(self.dir) {
            return false
        }

        var m = incr_run_header() + "\n" + self._f_lines
        m += f"t {self._t_start}\n"
        m += self._file_line("exe", self._exe, "")

        // Every file the run opened, each once, by path order.
        var seen = llvm::StringSet<llvm::MallocAllocator>()
        var all  = Vector<SourceRead>()
        for *src in self.sources {
            if src->path.is_empty() || seen.contains(kairo::sref(src->path)) {
                continue
            }

            seen.insert(kairo::sref(src->path))
            all.push(src->copy())
        }

        for *p in self.hdr_files {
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
            var p = e->path.copy()
            m += self._file_line("file", p, e->hash)
            if p.ends_with(".k") {
                self._dirs_of(p, &dirs, &dir_list)
            }
        }

        // A file the graph does not hold joins it by gaining a pin.
        for *p in self.pins {
            if !seen.contains(kairo::sref(*p)) {
                seen.insert(kairo::sref(*p))
                m += self._file_line("pin", *p, ModuleRecords::_pin_hash(*p))
            }
        }

        for *d in self.pin_dirs {
            ModuleRecords::_add_dir(*d, &dirs, &dir_list)
        }

        dir_list.sort()
        for *d in dir_list {
            m += "dir " + ModuleRecords::_listing(*d) + " " + *d + "\n"
        }

        for *o in self.objects {
            m += self._file_line("obj", *o, "")
        }

        // Per-module records: what phase 3 needs (interface, rows, header
        // and object keys). The manifest names each with I(m) and its O
        // keys, which --incr-verify compares.
        for var i: usize = 0; i < self.mod_names.size(); ++i {
            var name = self.mod_names[i].copy()
            var ks   = self._object_keys(name)

            var rec = "{\"version\": 1, \"module\": " + json_string(
                name,
            ) + ", \"objects\": " + json_string(ks) + ",\n" + self.mod_json[i] + "}\n"
            var rp = self.dir.copy() + "/" + ObjectCache::hash(name) + ".json"
            if !publish_bytes(rp, rec) {
                return false
            }

            // The same facts as the lines the plan reads, and the module's
            // own diagnostics (Sema/Incremental/Plan.k).
            if i < self.mod_plan.size()
                && !publish_bytes(
                    self._plan_path(name),
                    self.mod_plan[i].render(),
                ) {
                return false
            }
        }

        for *l in self.new_mods() {
            m += "mod " + ModuleRecords::_mod_field(*l) + "\n"
        }

        if self.errors {
            m += "errors 1\n"
        }

        m += "pthread " + (if (self.pthread) => ("1") else => "0") + "\n"
        m += f"warns {self.warns}\n"
        m += f"diag {self.diag.size()}\n" + self.diag + "\nend\n"
        return publish_bytes(self._manifest, m)
    }

    /// A plan record belongs to ONE manifest: another input, or the same
    /// input with another output, sharing the cache directory checks the
    /// same modules and must not replace the rows this manifest's next
    /// plan is evaluated over (it would diff against a run it never saw).
    priv fn _plan_path(self, const name: string) -> string {
        return self.dir.copy() + "/" + ObjectCache::hash(
            name.copy() + "\n" + self._manifest,
        ) + ".plan"
    }

    /// The manifest's `mod` field for `row`, one of new_mods: the module
    /// name, then the tab-separated rest as it is. A name that would break
    /// the line or be read as an escaped one (a byte below 0x20, or a
    /// leading `"`) is written as a JSON string (json_string); every other
    /// name is written as it is, so a manifest of ordinary names reads the
    /// same to every reader of this format.
    priv static fn _mod_field(const row: string) -> string {
        var name  = ModuleRecords::_row_name(row)
        var rest  = row[name.size()..].copy()
        var plain = name.is_empty() || name.data()[0] != ('"' as u8)
        for var i: usize = 0; plain && i < name.size(); ++i {
            plain = name.data()[i] >= 0x20
        }

        if plain {
            return row.copy()
        }

        return json_string(name) + rest
    }

    /// The module name of a new_mods row: what comes before its last two
    /// tab-separated fields (O keys, I(m)), neither of which holds a tab, so
    /// a name with a tab in it comes back whole.
    priv static fn _row_name(const row: string) -> string {
        var last = rfind_byte(row, '\t' as u8)
        if last == row.size() || last == 0 {
            return row.copy()
        }

        var head = row[0..last].copy()
        var keys = rfind_byte(head, '\t' as u8)
        return if (keys == head.size()) => (head) else => row[0..keys].copy()
    }

    /// The new_mods row a manifest `mod` line `l` records (_mod_field
    /// read back). A name field that is not a well-formed JSON string is
    /// kept as written: the row then names no module this run has, and the
    /// plan for it is a miss, not a wrong hit.
    priv static fn _read_mod_line(const l: string) -> string {
        var field = l[4..].copy()
        if field.is_empty() || field.data()[0] != ('"' as u8) {
            return field
        }

        var name = ""
        var end  = json_string_read(field, 0, &name)
        if end == usize::MAX {
            return field
        }

        return name.copy() + field[end..].copy()
    }

    /// the modules this run recorded, sorted: what verify compares
    /// with old_mods.
    pub fn new_mods(self) -> [string] {
        var out: [string]
        for var i: usize = 0; i < self.mod_names.size(); ++i {
            var name = self.mod_names[i].copy()
            var ks   = self._object_keys(name)

            out.push(name + "\t" + ks + "\t" + self.mod_hash[i])
        }

        out.sort()
        return out
    }

    /// `name`'s O keys, comma-joined in codegen job order; "-" for none.
    priv fn _object_keys(self, const name: string) -> string {
        var ks = ""
        // A key row is `<module>\t<key>` and a key holds no tab: the name is
        // everything before the last one, so `a` never takes `a\tb`'s keys.
        for *k in self.keys {
            var tab = rfind_byte(*k, '\t' as u8)
            if tab < k->size() && tab == name.size() && k->starts_with(name) {
                ks += (if (ks.is_empty()) => ("") else => ",") + (*k)[name.size() + 1..].copy()
            }
        }

        return if (ks.is_empty()) => ("-") else => ks
    }

    pub static fn same_list(a: *const [string], b: *const [string]) -> bool {
        if a->size() != b->size() {
            return false
        }

        for var i: usize = 0; i < a->size(); ++i {
            if (*a)[i] != (*b)[i] {
                return false
            }
        }

        return true
    }

    /// `<kind> <mtime> <size> <hash> <path>`. A file whose mtime is not
    /// before the run started gets mtime 0, which check() never trusts: an
    /// edit made during the run, or in the same clock tick as the record,
    /// would otherwise keep the old stat and be a hit forever.
    priv fn _file_line(self,
                       const kind:      string,
                       const p:         string,
                       const read_hash: string) -> string {
        var mt: u64 = 0
        var sz: u64 = 0
        if !file_stat(p, &mt, &sz) {
            return kind.copy() + " 0 0 missing " + p + "\n"
        }

        var h = read_hash.copy()
        if h.is_empty() {
            h = ModuleRecords::_hash_file(p)
        }

        var slack: u64 = MTIME_SLACK_NS
        if mt + slack >= self._t_start {
            mt = 0
        }

        return kind.copy() + f" {mt} {sz} " + h + " " + p + "\n"
    }

    /// "" when the file of manifest line `i` is unchanged; else the reason.
    priv fn _check_file(self, i: usize) -> string {
        var l    = self._lines[i].copy()
        var kind = ModuleRecords::_field(l, 0)
        var smt  = parse_decimal(ModuleRecords::_field(l, 1))
        var ssz  = parse_decimal(ModuleRecords::_field(l, 2))
        var sh   = ModuleRecords::_field(l, 3)
        var p    = ModuleRecords::_field_rest(l, 4)
        var what = "changed: "
        if kind == "exe" {
            what = "compiler changed: "
        } else if kind == "obj" {
            what = "object changed: "
        }

        // Another executable than the one that recorded: the stored line
        // describes that one, and its stat says nothing about this one.
        if kind == "exe" && p != self._exe {
            return "compiler changed: " + self._exe
        }

        var mt: u64 = 0
        var sz: u64 = 0
        var ok      = file_stat(p, &mt, &sz)
        if sh == "missing" {
            if ok {
                return "added: " + p
            }

            return ""
        }

        // Only the pin of this file is an input.
        if kind == "pin" && (self.paranoid || smt == 0 || smt != mt || ssz != sz) {
            return if (ModuleRecords::_pin_hash(p) == sh) => ("") else => "pin changed: " + p
        }

        if !ok {
            return (if (kind == "exe") => ("compiler changed: ") else => "removed: ") + p
        }

        if (!self.paranoid) && smt != 0 && smt == mt && ssz == sz {
            return ""
        }

        if sz != ssz {
            return what + p
        }

        if ModuleRecords::_hash_file(p) != sh {
            return what + p
        }

        // Same bytes, new stat: a touch. Written back by refresh().
        var slack: u64 = 2000000000
        if mt + slack < now_ns() && mt != smt {
            self._lines[i]  = kind + f" {mt} {sz} " + sh + " " + p
            self._refreshed = true
        }

        return ""
    }

    /// The directories whose listing can change what an import of `p`
    /// resolves to: its own, and under every search root the same relative
    /// directory and each of its parents. A module file added at any of
    /// them can shadow, collide with or (foo.k beside foo/module.k) change
    /// a resolution with no source edited.
    priv fn _dirs_of(self,
                     const p: string,
                     set:     *llvm::StringSet<llvm::MallocAllocator>,
                     list:    *[string]) {
        var own = LinkFS::parent(p)
        ModuleRecords::_add_dir(own, set, list)
        var best = ""
        for *r in self.roots {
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

        for *r in self.roots {
            var d = r->copy()
            ModuleRecords::_add_dir(d, set, list)
            for *s in segs {
                d = d + "/" + *s
                ModuleRecords::_add_dir(d, set, list)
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
            } else if LinkFS::is_dir(d.copy() + "/" + *n) {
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
        var s = ""
        for *seg in read_module_pin(p.copy()) {
            s += seg->copy() + "\n"
        }

        return ObjectCache::hash(s)
    }

    priv static fn _hash_file(const p: string) -> string {
        var h = objcache_file_hash(kairo::sref(p))

        if h.is_empty() {
            return "missing"
        }

        return h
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
