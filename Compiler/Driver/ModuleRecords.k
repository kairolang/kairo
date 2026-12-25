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

ffi "c++" import "Native/Shims.hh"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import API::FS::*
import Driver::CacheFormat::{
    CACHE_SCHEMA,
    INCR_SEMA_SCHEMA,
    cache_dir_name,
    incr_run_header,
}
import Driver::InputSet::{
    InputSet,
    InputsRead,
}
import Driver::ObjectCache::ObjectCache
import Resolution::ImportProbe::ImportResolver
import Sema::Incremental::Plan::PlanModule
import Support::Ascii::{
    find,
    parse_decimal,
    rfind_byte,
    split,
}
import Support::Escape::{
    json_string,
    json_string_read,
}
import Support::FileIO::AtomicFile::publish_bytes

pub class ModuleRecords {
    /// The flag is on and the run is of a shape a record can stand for.
    pub var on:           bool   = false
    pub var verify:       bool   = false ///< --incr-verify
    pub var print_status: bool   = false ///< --print-incr-status
    pub var hit:          bool   = false
    pub var status:       string = ""
    /// The check of the manifest's input lines, and their record.
    pub var inputs: InputSet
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
    /// recorded graph (`inputs.changed`, their paths), so the stored rows can say
    /// which modules they reach. Otherwise `plan_all` says why every
    /// module is re-checked: the fallbacks, one per kind of input the rows
    /// cannot see (Compiler/Spec/IncrementalSema.md#phase-3).
    pub var plan_base: bool   = false
    pub var plan_all:  string = ""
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
    pub var read:      InputsRead           ///< every file the run read
    pub var pthread:   bool         = false
    pub var diag:      string       = ""
    pub var warns:     u32          = 0

    priv var _manifest: string = ""
    /// The manifest as check() parsed it, for the refresh a touched-but-same
    /// file triggers (its new mtime goes back in, so the next hit is a stat).
    priv var _lines: [string]

    fn ModuleRecords(self) = default

    /// F_sema and the paths, for one input under `cache_dir`.
    ///
    /// ### Parameters
    /// - `words`, `host_cpu`: InputSet::setup.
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

        self.inputs.setup(
            f"{INCR_SEMA_SCHEMA}.{CACHE_SCHEMA}",
            words,
            host_cpu,
            format.copy() + (if (color) => (" color") else => " plain"),
            program,
        )

        self.dir = cache_dir.copy() + "/" + cache_dir_name() + "/mod"
        self._manifest = self.dir.copy() + "/run-" + ObjectCache::hash(
            input.copy() + "\n" + output,
        ) + ".txt"
        self.on = true
        return true
    }

    /// true when the manifest says this run's inputs are the ones
    /// the previous run read; `status` names the first difference.
    /// `resolver` is this run's, which has resolved nothing yet.
    pub fn check(self, resolver: *ImportResolver) -> bool {
        self.hit       = false
        self.plan_base = false
        self.plan_all  = "no record"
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

        // The status is the FIRST difference. The plan wants more: every Kairo
        // source that changed, and to know that nothing else moved. When
        // anything else did (an added or removed file, a header, the compiler,
        // a directory), the dependency rows say nothing about it and there is
        // no plan to make.
        var why?   = self.inputs.check(&self._lines, resolver)
        var missed = why != null
        if why != null {
            self.status = "miss: " + why
        }

        self.plan_all = self.inputs.blocked.copy()
        if !self.plan_all.is_empty() {
            return false
        }

        self.old_objects.clear()
        self.old_mods.clear()
        self.old_errors = false
        var nmods: usize = 0
        for *l in self._lines {
            var obj? = InputSet::object_of(*l)
            if obj != null {
                self.old_objects.push(obj)
            } else if l->starts_with("mod ") {
                nmods += 1
                self.old_mods.push(ModuleRecords::_read_mod_line(*l))
            } else if l->starts_with("warns ") {
                self.old_warns = (parse_decimal((*l)[6..].copy()) as u32)
            } else if l->starts_with("pthread ") {
                self.old_pthread = *l == "pthread 1"
            } else if *l == "errors 1" {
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
        if !self.inputs.touched {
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

        var m = incr_run_header() + "\n"
        for *l in self.inputs.record(const &self.read) {
            m += l->copy() + "\n"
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
}
