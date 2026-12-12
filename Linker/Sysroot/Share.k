/// --- The Kairo Project -------------------------------- Sysroot/Share.k --- ///
///
///   The shipped input tree, <install>/share/kairo/sysroot (SysRoot.md
///   section 3): registry.toml, the family recipes, glibc/VERSIONS.toml and
///   quirks.toml. The format is build/sysroot-share/FORMAT.md, the contract
///   with the maintainer-side producer; everything here reads only what that
///   file promises.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "vector"

import API::EnvNames::EnvNames
import API::FS::LinkFS
import API::SysrootManifest::{
    TomlLite,
    TomlValue,
}
import API::Text::LinkText
import Sysroot::Names::{
    SysNames,
    SysTarget,
}
import Sysroot::SysUtil::SysUtil
import std::env

/// One family recipe, families/<family>.toml. Only the keys step 3 needs
/// are read; [toml] and [validate] are the later stages' (FORMAT.md).
pub class SysRecipe {
    pub var path:         string
    pub var family:       string ///< the recipe id (musl, glibc, ...)
    pub var triple:       string ///< template of SYSROOT.toml's triple, {triple}
    pub var clang_triple: string ///< template override, "" = built in
    /// [per_arch.<var>] tables flattened: `<var>.<arch>` -> value, for
    /// {per_arch.<var>} in any template.
    pub var per_arch_keys: [string]
    pub var per_arch_vals: [string]
    pub var os_version:    string
    pub var arches:        [string] ///< empty = the built-in list
    pub var inputs:        [string] ///< templates
    pub var runtimes:      [string]
    /// Every key of the file as read, in file order: the later stages read
    /// [libc], [layout], [toml] and the rest through str() / list() /
    /// keys_of(), so a recipe key needs no field here to be usable.
    pub var raw_tables: [string]
    pub var raw_keys:   [string]
    pub var raw_vals:   [TomlValue]
    pub var error:      string

    /// A copy of every field; the strings and vectors are not copyable by
    /// assignment.
    pub fn copy(const self) -> SysRecipe {
        var o = SysRecipe()
        o.path          = self.path.copy()
        o.family        = self.family.copy()
        o.triple        = self.triple.copy()
        o.clang_triple  = self.clang_triple.copy()
        o.per_arch_keys = self.per_arch_keys.copy()
        o.per_arch_vals = self.per_arch_vals.copy()
        o.os_version    = self.os_version.copy()
        o.arches        = self.arches.copy()
        o.inputs        = self.inputs.copy()
        o.runtimes      = self.runtimes.copy()
        o.raw_tables    = self.raw_tables.copy()
        o.raw_keys      = self.raw_keys.copy()
        for const *v in self.raw_vals {
            o.raw_vals.push(v->copy())
        }

        o.error = self.error.copy()
        return o
    }

    pub fn load(self, const path: string) -> bool {
        self.path = path.copy()
        var text = ""
        if !LinkFS::read(path, &text) {
            self.error = "cannot read the file"
            return false
        }

        var toml = TomlLite(text)
        var key  = ""
        var val  = TomlValue{}
        while toml.next(&key, &val) {
            self.raw_tables.push(toml.table.copy())
            self.raw_keys.push(key.copy())
            self.raw_vals.push(val.copy())
            if LinkText::starts_with(toml.table.copy(), "per_arch.") && val.kind == 1 {
                var v = LinkText::slice(toml.table, 9, toml.table.size())
                self.per_arch_keys.push(v.copy() + "." + key)
                self.per_arch_vals.push(val.text.copy())
                continue
            }

            if !toml.table.is_empty() {
                continue
            }

            if key == "family" && val.kind == 1 {
                self.family = val.text.copy()
            } else if key == "triple" && val.kind == 1 {
                self.triple = val.text.copy()
            } else if key == "clang_triple" && val.kind == 1 {
                self.clang_triple = val.text.copy()
            } else if key == "os_version" && val.kind == 1 {
                self.os_version = val.text.copy()
            } else if key == "arches" && val.kind == 3 {
                self.arches = SysUtil::taken(&val.list)
            } else if key == "inputs" && val.kind == 3 {
                self.inputs = SysUtil::taken(&val.list)
            } else if key == "runtimes" && val.kind == 3 {
                self.runtimes = SysUtil::taken(&val.list)
            }
        }

        if !toml.error.is_empty() {
            self.error = toml.error.copy()
            return false
        }

        return true
    }

    /// The raw value of `key` in `table` ("" = top level); null when
    /// the recipe has no such key.
    pub fn value(self, const table: string, const key: string) -> *TomlValue? {
        for var i: usize = 0; i < self.raw_keys.size(); ++i {
            if self.raw_tables[i] == table && self.raw_keys[i] == key {
                return &self.raw_vals[i]
            }
        }

        return &null
    }

    /// A string key, unexpanded; "" when absent or not a string.
    pub fn str(self, const table: string, const key: string) -> string {
        var *v? = self.value(table, key)
        if v == &null || v->kind != 1 {
            return ""
        }

        return v->text.copy()
    }

    /// A bool key; `dflt` when absent or not a bool.
    pub fn flag(self, const table: string, const key: string, dflt: bool) -> bool {
        var *v? = self.value(table, key)
        if v == &null || v->kind != 2 {
            return dflt
        }

        return v->flag
    }

    /// A string-array key, unexpanded; empty when absent.
    pub fn list(self, const table: string, const key: string) -> [string] {
        var *v? = self.value(table, key)
        if v == &null || v->kind != 3 {
            return []
        }

        return SysUtil::strings(v->list)
    }

    /// The keys of `table`, in file order.
    pub fn keys_of(self, const table: string) -> [string] {
        var out: [string]
        for var i: usize = 0; i < self.raw_keys.size(); ++i {
            if self.raw_tables[i] == table {
                out.push(self.raw_keys[i].copy())
            }
        }

        return out
    }

    /// `tmpl` with {per_arch.<var>}, {triple}, {arch}, {libc_version} and
    /// {os_version} filled for `t`. {triple} is the recipe's own `triple`
    /// template, itself expanded (glibc's names go through it).
    pub fn expand(self, const tmpl: string, t: *SysTarget) -> string {
        var s = tmpl.copy()
        for var i: usize = 0; i < self.per_arch_keys.size(); ++i {
            var dot = LinkText::find(self.per_arch_keys[i], ".", 0)
            var v   = LinkText::slice(self.per_arch_keys[i], 0, dot)
            var a = LinkText::slice(
                self.per_arch_keys[i],
                dot + 1,
                self.per_arch_keys[i].size(),
            )

            if a == t->arch {
                s = SysUtil::fill(s, "per_arch." + v, self.per_arch_vals[i])
            }
        }

        if !self.triple.is_empty()
            && LinkText::contains(s, "{triple}")
            && !LinkText::contains(self.triple, "{triple}") {
            s = SysUtil::fill(s, "triple", self.expand(self.triple, t))
        }

        s = SysUtil::fill(s, "arch", t->arch)
        s = SysUtil::fill(s, "libc_version", t->libc_version)
        return SysUtil::fill(s, "os_version", self.os_version)
    }

    /// The SYSROOT.toml text for `t`; "" when the recipe has no [toml].
    /// Keys in table order, `f"{key:<13} = {value}"`, templates expanded
    /// (FORMAT.md "[toml] rendering"). Here and not in the generator: the
    /// providers that compile against a libc-headers root render it too.
    pub fn render_toml(self, t: *SysTarget) -> string {
        var text = ""
        for *key in self.keys_of("toml") {
            var *v? = self.value("toml", *key)
            var val = ""
            if unwrap!(v)->kind == 2 {
                val = if (unwrap!(v)->flag) => ("true") else => "false"
            } else if unwrap!(v)->kind == 3 {
                val = "["
                for var i: usize = 0; i < unwrap!(v)->list.size(); ++i {
                    if i > 0 {
                        val += ", "
                    }

                    val += "\x22" + self.expand(unwrap!(v)->list[i], t) + "\x22"
                }

                val += "]"
            } else {
                val = "\x22" + self.expand(unwrap!(v)->text, t) + "\x22"
            }

            var k = key->copy()
            while k.size() < 13 {
                k += " "
            }

            text += k.copy() + " = " + val + "\n"
        }

        return text
    }
}

/// glibc/VERSIONS.toml.
pub class GlibcVersions {
    pub var versions: [string]
    pub var floor:    string
    pub var default_: string
    pub var error:    string

    pub fn load(self, const path: string) -> bool {
        var text = ""
        if !LinkFS::read(path, &text) {
            self.error = "cannot read the file"
            return false
        }

        var toml = TomlLite(text)
        var key  = ""
        var val  = TomlValue{}
        while toml.next(&key, &val) {
            if key == "versions" && val.kind == 3 {
                self.versions = SysUtil::taken(&val.list)
            } else if key == "floor" && val.kind == 1 {
                self.floor = val.text.copy()
            } else if key == "default" && val.kind == 1 {
                self.default_ = val.text.copy()
            }
        }

        if !toml.error.is_empty() {
            self.error = toml.error.copy()
            return false
        }

        return true
    }
}

/// One `[quirk.<id>]` of quirks.toml (SysRoot.md section 6).
pub struct SysQuirk {
    pub var id:                   string
    pub var match_arch:           [string]
    pub var match_cpu:            [string] ///< SysNames::cpu_of the arch
    pub var match_family:         [string]
    pub var match_os:             [string]
    pub var match_env:            [string]
    pub var match_probe:          [string]
    pub var target_rewrite:       string
    pub var cflags_stages:        [string]
    pub var cflags_add:           [string]
    pub var cflags_add_cxx:       [string]
    pub var cmake_stages:         [string]
    pub var cmake_defs:           [string]
    pub var force_include_stages: [string]
    pub var force_include_file:   string
    pub var post_archive:         string
    pub var required_symbols:     [string]
    pub var assert_file_contains: [string]
    pub var assert_compiles:      [string]
    pub var musl_arch:            string
    /// Every key as read, `key=value` in file order: what a stage key hashes
    /// when it hashes "this quirk's effects".
    pub var effects: [string]
}

extend SysQuirk {
    pub fn copy(const self) -> SysQuirk {
        return SysQuirk {
            id:                   self.id.copy(),
            match_arch:           self.match_arch.copy(),
            match_cpu:            self.match_cpu.copy(),
            match_family:         self.match_family.copy(),
            match_os:             self.match_os.copy(),
            match_env:            self.match_env.copy(),
            match_probe:          self.match_probe.copy(),
            target_rewrite:       self.target_rewrite.copy(),
            cflags_stages:        self.cflags_stages.copy(),
            cflags_add:           self.cflags_add.copy(),
            cflags_add_cxx:       self.cflags_add_cxx.copy(),
            cmake_stages:         self.cmake_stages.copy(),
            cmake_defs:           self.cmake_defs.copy(),
            force_include_stages: self.force_include_stages.copy(),
            force_include_file:   self.force_include_file.copy(),
            post_archive:         self.post_archive.copy(),
            required_symbols:     self.required_symbols.copy(),
            assert_file_contains: self.assert_file_contains.copy(),
            assert_compiles:      self.assert_compiles.copy(),
            musl_arch:            self.musl_arch.copy(),
            effects:              self.effects.copy(),
        }
    }
}

pub class QuirkSet {
    pub var quirks: [SysQuirk]
    pub var error:  string

    /// Validates the schema as it reads: an unknown key or table is an
    /// error naming the quirk, so a typo never silently disables one.
    pub fn load(self, const path: string) -> bool {
        var text = ""
        if !LinkFS::read(path, &text) {
            self.error = f"{path}: cannot read the file"
            return false
        }

        var toml = TomlLite(text)
        var key  = ""
        var val  = TomlValue{}
        while toml.next(&key, &val) {
            if !LinkText::starts_with(toml.table.copy(), "quirk.") {
                self.error = f"{path}: key {key} outside a [quirk.<id>] table"
                return false
            }

            var id = LinkText::slice(toml.table, 6, toml.table.size())
            if self.quirks.is_empty() || self.quirks[self.quirks.size() - 1].id != id {
                var q = SysQuirk{}
                q.id = id.copy()
                self.quirks.push(q)
            }

            var *q = &self.quirks[self.quirks.size() - 1]
            if !QuirkSet::_set(q, key, &val) {
                self.error = f"{path}: quirk {id}: unknown key {key} (or wrong value type)"
                return false
            }
        }

        if !toml.error.is_empty() {
            self.error = f"{path}: {toml.error}"
            return false
        }

        return true
    }

    /// The quirks whose match keys all hold for `t`. `probe` holds the
    /// probe facts that are true (`int128`).
    pub fn matching(self,
                    t:            *SysTarget,
                    const os:     string,
                    const env_:   string,
                    @inout probe: [string]) -> [SysQuirk] {
        var out: [SysQuirk]
        for *q in self.quirks {
            if !q->match_arch.is_empty() && !SysUtil::contains(q->match_arch, t->arch) {
                continue
            }

            if !q->match_cpu.is_empty()
                && !SysUtil::contains(q->match_cpu, SysNames::cpu_of(t->arch)) {
                continue
            }

            if !q->match_family.is_empty() && !SysUtil::contains(q->match_family, t->recipe) {
                continue
            }

            if !q->match_os.is_empty() && !SysUtil::contains(q->match_os, os) {
                continue
            }

            if !q->match_env.is_empty() && !SysUtil::contains(q->match_env, env_) {
                continue
            }

            var probe_ok = true
            for *p in q->match_probe {
                var neg = LinkText::starts_with(p->copy(), "!")
                var fact = if (neg) => (LinkText::slice(*p, 1, p->size())) else => p->copy()
                if SysUtil::contains(probe, fact) == neg {
                    probe_ok = false
                }
            }

            if probe_ok {
                out.push(q->copy())
            }
        }

        return out
    }

    priv static fn _set(q: *SysQuirk, const key: string, @inout v: TomlValue) -> bool {
        var as_text = v.text.copy()
        if v.kind == 3 {
            var items = SysUtil::strings(v.list)
            as_text = SysUtil::joined(items, ",")
        }

        q->effects.push(key.copy() + "=" + as_text)
        if v.kind == 1 {
            if key == "target_rewrite" {
                q->target_rewrite = v.text.copy()
            } else if key == "force_include_file" {
                q->force_include_file = v.text.copy()
            } else if key == "post_archive" {
                q->post_archive = v.text.copy()
            } else if key == "musl_arch" {
                q->musl_arch = v.text.copy()
            } else {
                return false
            }

            return true
        }

        if v.kind != 3 {
            return false
        }

        if key == "match_arch" {
            q->match_arch = SysUtil::taken(&v.list)
        } else if key == "match_cpu" {
            q->match_cpu = SysUtil::taken(&v.list)
        } else if key == "match_family" {
            q->match_family = SysUtil::taken(&v.list)
        } else if key == "match_os" {
            q->match_os = SysUtil::taken(&v.list)
        } else if key == "match_env" {
            q->match_env = SysUtil::taken(&v.list)
        } else if key == "match_probe" {
            q->match_probe = SysUtil::taken(&v.list)
        } else if key == "cflags_stages" {
            q->cflags_stages = SysUtil::taken(&v.list)
        } else if key == "cflags_add" {
            q->cflags_add = SysUtil::taken(&v.list)
        } else if key == "cflags_add_cxx" {
            q->cflags_add_cxx = SysUtil::taken(&v.list)
        } else if key == "cmake_stages" {
            q->cmake_stages = SysUtil::taken(&v.list)
        } else if key == "cmake_defs" {
            q->cmake_defs = SysUtil::taken(&v.list)
        } else if key == "force_include_stages" {
            q->force_include_stages = SysUtil::taken(&v.list)
        } else if key == "required_symbols" {
            q->required_symbols = SysUtil::taken(&v.list)
        } else if key == "assert_file_contains" {
            q->assert_file_contains = SysUtil::taken(&v.list)
        } else if key == "assert_compiles" {
            q->assert_compiles = SysUtil::taken(&v.list)
        } else {
            return false
        }

        return true
    }
}

/// The share tree itself: where it is, and its registry.
pub class ShareTree {
    pub var dir:   string
    pub var error: string
    /// registry.toml [inputs], as parallel lists (input dir -> tree_sha256).
    pub var input_dirs: [string]
    pub var input_sha:  [string]
    /// registry.toml [licenses], same keys.
    pub var license_dirs: [string]
    pub var license_ids:  [string]
    /// registry.toml `schema`: "1" (inputs may hold symlinks, the hash
    /// follows them) or "2" (none on disk; links.tsv / casefold.tsv say
    /// what to recreate in a root, FORMAT.md "schema 2").
    pub var schema: string

    /// `flag` (--share), else $KAIRO_SYSROOT_SHARE, else
    /// <prefix>/share/kairo/sysroot with <prefix> the dir above bin/.
    pub static fn locate(const flag: string) -> string {
        if !flag.is_empty() {
            return ShareTree::_absolute(LinkText::strip_slash(flag.copy()))
        }

        var e = LinkFS::env(EnvNames::kairo_sysroot_share())
        if !e.is_empty() {
            return ShareTree::_absolute(LinkText::strip_slash(e.copy()))
        }

        var prefix = LinkFS::parent(LinkFS::parent(env::exe_path()))
        return LinkText::join(prefix.copy(), "share/kairo/sysroot")
    }

    /// The default share tree's dir for validating a cached by-name root
    /// against (SysCache::lookup_current); "" for an SDK-staged target,
    /// which is not built from the share, and when there is no share.
    pub static fn for_cached_root(sdk: bool) -> string {
        var dir = ShareTree::locate("")
        if sdk || !ShareTree::present(dir) {
            return ""
        }

        return dir
    }

    pub static fn present(const dir: string) -> bool {
        return LinkFS::is_file(LinkText::join(dir.copy(), "registry.toml"))
    }

    pub fn load(self, const dir: string) -> bool {
        self.dir = dir.copy()
        var path = LinkText::join(dir.copy(), "registry.toml")
        var text = ""
        if !LinkFS::read(path, &text) {
            self.error = f"{path} is missing"
            return false
        }

        var toml   = TomlLite(text)
        var key    = ""
        var val    = TomlValue{}
        var schema = ""
        while toml.next(&key, &val) {
            if toml.table.is_empty() && key == "schema" {
                schema = val.text.copy()
            } else if toml.table == "inputs" && val.kind == 1 {
                self.input_dirs.push(key.copy())
                self.input_sha.push(val.text.copy())
            } else if toml.table == "licenses" && val.kind == 1 {
                self.license_dirs.push(key.copy())
                self.license_ids.push(val.text.copy())
            }
        }

        if !toml.error.is_empty() {
            self.error = f"{path}: {toml.error}"
            return false
        }

        if schema != "1" && schema != "2" {
            self.error = f"{path}: schema is \x27{schema}\x27, this ksys reads schema 1 and 2"
            return false
        }

        self.schema = schema.copy()
        return true
    }

    /// Whether tree hashes follow symlinks: schema 1's rule.
    pub fn follows_links(self) -> bool {
        return self.schema == "1"
    }

    /// The registered tree_sha256 of input dir `rel`; "" when unlisted.
    pub fn registered(self, const rel: string) -> string {
        for var i: usize = 0; i < self.input_dirs.size(); ++i {
            if self.input_dirs[i] == rel {
                return self.input_sha[i].copy()
            }
        }

        return ""
    }

    /// An input dir on disk. `runtimes` falls back to the 0.2.0 sibling
    /// share/kairo/runtimes, so the tree need not carry it twice.
    pub fn input_path(self, const rel: string) -> string {
        var p = LinkText::join(self.dir.copy(), rel.copy())
        if rel == "runtimes" && !LinkFS::is_dir(p) {
            return LinkText::join(LinkFS::parent(self.dir), "runtimes")
        }

        return p
    }

    /// `p` as an absolute path (resolved against the working directory
    /// only when it is relative). The stages hand input paths to
    /// -ffile-prefix-map, which a relative path does not match: the compiler
    /// records the headers it finds absolute, and the share's location then
    /// ends up in every object.
    priv static fn _absolute(const p: string) -> string {
        var abs = LinkText::starts_with(p.copy(), "/")
            || LinkText::starts_with(p.copy(), "\\")
            || p.size() > 2 && p.data()[1] == (':' as u8)
        return if (abs) => (p.copy()) else => LinkFS::real(p.copy())
    }

    /// runtimes/REVISION, trimmed; "" when absent.
    pub fn revision(self) -> string {
        var text = ""
        if !LinkFS::read(
            LinkText::join(self.input_path("runtimes"), "REVISION"),
            &text,
        ) {
            return ""
        }

        return LinkText::trim(text)
    }
}
