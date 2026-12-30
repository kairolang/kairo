/// --- The Kairo Project ---------------------------- Command/Command.k --- ///
///
///   The command-line parser: flag definitions, matching and suggestions,
///   and the ParsedArgs it produces.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// Command
/// =======
///
/// Usage (matches rest of compiler)
/// ---------------------------------
///   var diag    = DiagEngine();
///   var cmd     = Command(&diag);        // stack-allocated, like SourceManager
///   register_kairo_flags(&cmd);          // the ONE place to add/remove flags
///   var args    = cmd.parse(argv_vec);   // argv_vec: vec::<string> from main
///   var &args   = args;                  // pass &args to any subsystem
///
/// Adding a flag: the only file you need to touch
/// ------------------------------------------------
///   cmd.define(FlagDef::bool_  ("verbose", "v", "verbose", "verbose output",       false));
///   cmd.define(FlagDef::str_   ("output",  "o", "output",  "output file path")); // required
///   cmd.define(FlagDef::i32_b  ("opt",     "O", "",        "opt level", 0, 0, 3));
///   cmd.define(FlagDef::list_  ("include", "I", "include", "add include dir"));
///   cmd.define(FlagDef::files_ ("files",   "input source files"));
///
/// Supported flag styles
/// ---------------------
///   -f              short bool flag
///   -abc            short cluster -> -a -b -c
///   -cfoo           short non-bool with joined value
///   -Wall           long single-dash (IS_LONG_FLAG prefix char)
///   -O2             long single-dash with joined value -> "O" + "2"
///   -fsanitize=addr long single-dash with = value
///   --flag          double-dash boolean
///   --flag=value    inline value
///   --flag value    space-separated value (AwaitValue global state)
///   /flag  /Wall    Windows-style
///   --              end-of-options; everything after is a file
///   -               bare stdin sentinel; becomes a file path
///
/// Input
/// -----
///   Takes vec::<string> (libcxx::vector<string>): the shell already
///   split the command line; the driver builds this from argc/argv once.

ffi "c" import "stdlib.h"
ffi "c" import "string.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "array"
ffi "c++" import "vector"

import Command::FlagUtils::{
    FlagDef,
    FlagKind,
}
import Command::ParsedArgs::{
    InputArg,
    ParsedArgs,
}
import Diagnostic::Code::DiagCode
import Diagnostic::Engine::DiagEngine
import Diagnostic::Registry::DiagID
import Support::Ascii::{
    find,
    split,
    utf8_next,
}
import Support::Spelling::edit_distance
import std::c_char
import std::io

pub class Command {
    // compile-time long-single-dash prefix table
    //
    // When argv[i] starts with "-X" and IS_LONG_FLAG[X] is true, the parser
    // collects the entire run of characters as one flag name, then splits for
    // a joined value.  This is how -Wall, -O2, -fsanitize, -march=... work.

    priv static fn _build_long_flag_table() -> [bool] {
        var t: [bool] = [bool]::filled(256, false)

        t[('W' as u8) as usize] = true // -Wall  -Wextra  -Wno-...         (warnings)
        t[('O' as u8) as usize] = true // -O0  -O1  -O2  -O3  -Os  -Oz   (optimization)
        t[('f' as u8) as usize] = true // -funsafe  -fno-...  -fPIC  -fPIE  (feature toggles + codegen)
        t[('m' as u8) as usize] = true // -march  -mcpu  -mabi  -mtune    (machine/target)
        t[('X' as u8) as usize] = true // -Xcxx  -Xlinker  -Xassembler    (passthrough)
        t[('s' as u8) as usize] = true // -std=...                           (language standard, single-dash form)
        t[('D' as u8) as usize] = true // -DFOO  -DFOO=BAR                (macro defines)
        t[('A' as u8) as usize] = true // -Afoo                            (allow/silence diagnostic)
        t[('E' as u8) as usize] = true // -Efoo                            (promote diagnostic to error)
        t[('F' as u8) as usize] = true // -Ffoo                            (forbid diagnostic)
        t[('g' as u8) as usize] = true // -g  -g0  -gdwarf-4              (debug info, single-dash long form)
        t[('I' as u8) as usize] = true // -I./include  -I/usr/include      (include paths, inline value)
        t[('L' as u8) as usize] = true // -Lpath/to/lib                   (library search paths, inline value)
        t[('l' as u8) as usize] = true // -lssl  -lcrypto  -l static:foo  (link libraries, inline value)
        t[('Z' as u8) as usize] = true // -Zunstable-flag                  (unstable internal flags)

        return t
    }

    var is_long_flag: [bool] = _build_long_flag_table()


    enum GlobalState derives u8 {
        Normal,     ///< nothing pending
        AwaitValue, ///< last flag needs the next element as its value
        PathsOnly,  ///< bare `--` seen; everything remaining is a file
    }


    priv var _args:  [string]    ///< copy of argv for parsing (owned by Command)
    priv var _table: [FlagDef]
    priv var _diag:  *DiagEngine
    /// The flag whose current value tags every positional input (the -x
    /// language). "" = no tagging. Positional order is lost once files are a
    /// flat list, and -x applies to the inputs AFTER it, so the tag is taken
    /// at the moment each file is seen; see _push_file.
    priv var _tag_key: string
    /// Set when the tag flag is applied, cleared by the next input: still set
    /// at the end means a trailing -x that tagged nothing.
    priv var _tag_dirty: bool = false
    /// Which words of the last parse the project file leaves out, and where
    /// the parse stands: the word being read and the flag it is a value of
    priv var _dropped: [bool]
    priv var _at:      usize  = 0
    priv var _flag_at: usize  = 0
    /// The Bool flags that, when given, make the required inputs optional: a
    /// mode whose one positional is an optional path (`--init [dir]`), or a
    /// query answered from the flags alone (`--print-target-info`).
    priv var _waive_keys: [string]
    /// The heading new flags are listed under (see section()), and every
    /// heading in the order --help prints them.
    priv var _section:  string
    priv var _headings: [string]


    pub fn Command(self, argc: i32, argv: unsafe *(unsafe *c_char), diag: *DiagEngine) {
        self._diag = diag
        self._table.reserve(64) // typical CLI has ~20 flags, reserve a bit more
        self._args.reserve(argc as usize)
        for var i: i32 = 0; i < argc; ++i {
            self._args.push(
                string::from_bytes_unchecked(
                    unsafe ((argv[i] as unsafe *const u8) as *const u8),
                    strlen(argv[i]),
                ),
            )
        }
    }

    // ONLY FOR TESTING: production code uses Command(argc, argv, diag).
    fn Command(self, diag: *DiagEngine) {
        self._diag = diag
        self._table.reserve(64)
    }


    fn define(self, const def: FlagDef) -> unsafe *Self {
        var d = def.copy()
        if d.section.is_empty() {
            d.section = self._section.copy()
        }

        self._table.push(d)
        return unsafe &self
    }

    /// The heading every flag defined from here on is listed under in --help
    /// and --help-hidden. Headings print in the order they are first named,
    /// so the registry names them all once, up front, in the order users
    /// should meet them.
    fn section(self, const name: string) {
        self._section = name.copy()
        for *h in self._headings {
            if *h == name {
                return
            }
        }

        self._headings.push(name.copy())
    }


    fn <eval T: FlagKind> define(self, key: string, help: string) -> unsafe *Self {
        eval if !((T == FlagKind::PathList) || T == FlagKind::Feature) {
            compile_error!(r"only PathList and Feature can omit short/long/default")
        }

        eval if T == FlagKind::PathList {
            return self.define(FlagDef::files_(key, help))
        } else if T == FlagKind::Feature {
            return self.define(FlagDef::feature_(key, help))
        }

        return unsafe &self
    }

    fn <eval T: FlagKind> define(self,
                                 key:    string,
                                 short_: string,
                                 long_:  string,
                                 help:   string) -> unsafe *Self {
        eval if !((T == FlagKind::String) || T == FlagKind::Path || T == FlagKind::StringList || T == FlagKind::PathList) {
            compile_error!(r"only String, Path, and StringList can omit default")
        }

        eval if T == FlagKind::String {
            return self.define(FlagDef::str_(key, short_, long_, help))
        } else if T == FlagKind::Path {
            return self.define(FlagDef::file_(key, short_, long_, help))
        } else if T == FlagKind::StringList {
            return self.define(FlagDef::list_(key, short_, long_, help))
        }

        return unsafe &self
    }


    fn <eval T: FlagKind> define(self,
                                 key:    string,
                                 short_: string,
                                 long_:  string,
                                 help:   string,
                                 dfl:    bool) -> unsafe *Self {
        eval if !(T == FlagKind::Bool) {
            compile_error!(r"bool default requires FlagKind::Bool")
        }

        return self.define(FlagDef::bool_(key, short_, long_, help, dfl))
    }

    fn <eval T: FlagKind> define(self,
                                 key:    string,
                                 short_: string,
                                 long_:  string,
                                 help:   string,
                                 dfl:    string) -> unsafe *Self {
        eval if !(T == FlagKind::String) {
            compile_error!(r"string default requires FlagKind::String")
        }

        return self.define(FlagDef::str_d(key, short_, long_, help, dfl))
    }

    fn <eval T: FlagKind> define(self,
                                 key:    string,
                                 short_: string,
                                 long_:  string,
                                 help:   string,
                                 dfl:    i32) -> unsafe *Self {
        eval if !(T == FlagKind::I32) {
            compile_error!(r"i32 default requires FlagKind::I32")
        }

        return self.define(FlagDef::i32_(key, short_, long_, help, dfl))
    }

    fn <eval T: FlagKind> define(self,
                                 key:    string,
                                 short_: string,
                                 long_:  string,
                                 help:   string,
                                 dfl:    f64) -> unsafe *Self {
        eval if !(T == FlagKind::F64) {
            compile_error!(r"f64 default requires FlagKind::F64")
        }

        return self.define(FlagDef::f64_(key, short_, long_, help, dfl))
    }


    fn <eval T: FlagKind> define(self,
                                 key:    string,
                                 short_: string,
                                 long_:  string,
                                 help:   string,
                                 dfl:    i32,
                                 min:    i32,
                                 max:    i32) -> unsafe *Self {
        eval if !(T == FlagKind::I32) {
            compile_error!(r"i32 bounds requires FlagKind::I32")
        }

        return self.define(
            FlagDef::i32_b(key, short_, long_, help, dfl, min, max),
        )
    }

    fn <eval T: FlagKind> define(self,
                                 key:    string,
                                 short_: string,
                                 long_:  string,
                                 help:   string,
                                 dfl:    f64,
                                 min:    f64,
                                 max:    f64) -> unsafe *Self {
        eval if !(T == FlagKind::F64) {
            compile_error!(r"f64 bounds requires FlagKind::F64")
        }

        return self.define(
            FlagDef::f64_b(key, short_, long_, help, dfl, min, max),
        )
    }


    fn <eval T: FlagKind> define_cfg(self, key: string, help: string) -> unsafe *Self {
        eval if !(T == FlagKind::String) {
            compile_error!(r"only String can omit default in cfg")
        }

        return self.define(FlagDef::cfg_str_(key, help))
    }


    fn <eval T: FlagKind> define_cfg(self, key: string, help: string, dfl: bool) -> unsafe *Self {
        eval if !(T == FlagKind::Bool) {
            compile_error!(r"bool default requires FlagKind::Bool")
        }

        return self.define(FlagDef::cfg_bool_(key, help, dfl))
    }

    fn <eval T: FlagKind> define_cfg(self, key: string, help: string, dfl: string) -> unsafe *Self {
        eval if !(T == FlagKind::String) {
            compile_error!(r"string default requires FlagKind::String")
        }

        return self.define(FlagDef::cfg_str_d(key, help, dfl))
    }

    fn <eval T: FlagKind> define_cfg(self, key: string, help: string, dfl: i32) -> unsafe *Self {
        eval if !(T == FlagKind::I32) {
            compile_error!(r"i32 default requires FlagKind::I32")
        }

        return self.define(FlagDef::cfg_i32_(key, help, dfl))
    }


    fn <eval T: FlagKind> define_cfg(self,
                                     key:  string,
                                     help: string,
                                     dfl:  i32,
                                     min:  i32,
                                     max:  i32) -> unsafe *Self {
        eval if !(T == FlagKind::I32) {
            compile_error!(r"i32 bounds requires FlagKind::I32")
        }

        return self.define(FlagDef::cfg_i32_b(key, help, dfl, min, max))
    }

    fn <eval T: FlagKind> define_cfg(self,
                                     key:  string,
                                     help: string,
                                     dfl:  f64,
                                     min:  f64,
                                     max:  f64) -> unsafe *Self {
        eval if !(T == FlagKind::F64) {
            compile_error!(r"f64 bounds requires FlagKind::F64")
        }

        return self.define(FlagDef::cfg_f64_b(key, help, dfl, min, max))
    }


    /// Flag the def stored under `key` as parsed-but-consumed-by-nothing. Cfg
    /// flags are stored as "c:{name}", so pass that form for them; a Feature's
    /// key is its bare feature name. An unknown key is ignored on purpose: the
    /// list lives in the registry, and a typo there must not abort the compiler.
    ///
    /// tags every positional input with the value `key` has when the
    /// input is seen, in each ParsedArgs::inputs entry's lang.
    /// clang's -x semantics: it applies to the inputs that FOLLOW it.
    fn tag_positionals_with(self, const key: string) {
        self._tag_key = key.copy()
    }

    fn inputs_optional_with(self, const key: string) {
        self._waive_keys.push(key.copy())
    }

    fn mark_unimplemented(self, const key: string) {
        for var i: usize = 0; i < self._table.size(); ++i {
            var *def = &self._table[i]
            if def->key == key {
                def->unimplemented = true
            }
        }
    }

    /// The I32 flag under `key` also takes a K or M suffix (KiB, MiB), for the
    /// flags that are byte counts (--stack-size=2M).
    fn allow_size_suffix(self, const key: string) {
        for var i: usize = 0; i < self._table.size(); ++i {
            var *def = &self._table[i]
            if def->key == key {
                def->size_suffix = true
            }
        }
    }

    /// The flag under `key` (same key forms as mark_unimplemented) says where
    /// output goes or how the run is run: project_words leaves it out
    fn mark_unchecked(self, const key: string) {
        for var i: usize = 0; i < self._table.size(); ++i {
            var *def = &self._table[i]
            if def->key == key {
                def->unchecked = true
            }
        }
    }

    /// The words of this command line that change what is checked: every word
    /// but the inputs, the flags marked unchecked (with their values) and the
    /// print and dump queries
    pub fn project_words(self) -> [string] {
        var _parsed          = self._parse_impl(self._args)
        var words:  [string]
        for var i: usize = 1; i < self._args.size(); ++i {
            if !self._dropped[i] && !self._args[i].is_empty() {
                words.push(self._args[i].copy())
            }
        }

        return words
    }

    /// Records that `def` was applied from the current word
    priv fn _note(self, def: *FlagDef) {
        if def->unchecked || def->key.starts_with("print-") || def->key.starts_with("dump-") {
            self._dropped[self._flag_at] = true
            self._dropped[self._at]      = true
        }
    }

    /// Keep the def stored under `key` (same key forms as mark_unimplemented)
    /// out of --help. It still parses: hiding is about what users are offered,
    /// and the build that relies on it must not break.
    fn mark_hidden(self, const key: string) {
        for var i: usize = 0; i < self._table.size(); ++i {
            var *def = &self._table[i]
            if def->key == key {
                def->hidden = true
            }
        }
    }

    /// One U005W per unimplemented flag the user actually set. Warning only:
    /// the flag parsed fine, it just has no effect yet.
    priv fn _warn_unimplemented(self, result: *ParsedArgs) {
        for var i: usize = 0; i < self._table.size(); ++i {
            var *def = &self._table[i]
            if !def->unimplemented || !result->is_set(def->key) {
                continue
            }

            var nm: string = ""
            if def->kind == FlagKind::Feature {
                nm = if (result->get_feature(def->key) == 1) => (f"-f{def->key}")
                     else => f"-fno-{def->key}"
            } else if def->key.size() > 2
                && def->key.data()[0] == ('c' as u8)
                && def->key.data()[1] == (':' as u8) {
                var bare = def->key[2..].copy()
                nm = f"--c{bare}"
            } else if def->long_.size() > 0 {
                nm = f"--{def->long_}"
            } else if def->short_.size() > 0 {
                nm = f"-{def->short_}"
            } else {
                nm = f"--{def->key}"
            }

            self._diag->report(
                DiagCode(DiagID::U005W),
                f"flag '{nm}' is accepted but not yet implemented; it has no effect",
            ).emit()
        }
    }

    /// linear scan by short, long, or key, which is fine for CLI-sized tables
    /// key fallback lets --opt=2 find a flag defined with long_=""
    priv fn _find(self, const name: string) -> *FlagDef? {
        for var i: usize = 0; i < self._table.size(); ++i {
            var *def = &self._table[i]
            if def->kind == FlagKind::PathList {
                continue
            }

            if def->kind == FlagKind::Feature { // handled by _find_feature
                continue
            }

            if def->short_ == name {
                return def
            }

            if def->long_ == name {
                return def
            }

            if def->long_.size() == 0 && def->key == name { // key as long fallback
                return def
            }
        }

        return &null
    }

    /// find a Feature flag by feature key (without the 'f' / 'fno-' prefix)
    priv fn _find_feature(self, const name: string) -> *FlagDef? {
        for var i: usize = 0; i < self._table.size(); ++i {
            var *def = &self._table[i]
            if def->kind != FlagKind::Feature {
                continue
            }

            if def->key == name {
                return def
            }
        }

        return &null
    }

    /// find a config flag by its bare key (without the 'c' CLI prefix)
    /// internally these are stored with key = "c:{name}"
    priv fn _find_cfg(self, const name: string) -> *FlagDef? {
        var k = f"c:{name}"
        for var i: usize = 0; i < self._table.size(); ++i {
            var *def = &self._table[i]
            if def->key == k {
                return def
            }
        }

        return &null
    }

    /// exact match, then longest-prefix split for joined values like -O2
    priv fn _find_split(self, const name: string, @inout out_value: string) -> *FlagDef? {
        var *exact? = self._find(name)
        if exact != &null {
            (out_value) = ""
            return exact
        }

        var split: i32 = (name.size() as i32) - 1
        while split >= 1 {
            // Flag keys are ASCII: a cut inside a multibyte character
            // matches none of them.
            if (name.data()[split as usize] & 0xc0) == 0x80 {
                split -= 1
                continue
            }

            var prefix = name[0..(split as usize)].copy()
            var suffix = name[split as usize..].copy()
            var *def?  = self._find(prefix)
            if def != &null && def->kind != FlagKind::Bool {
                (out_value) = suffix.copy()
                return def
            }

            split -= 1
        }

        (out_value) = ""
        return &null
    }



    /// every spelling a user could legally type, as it would appear on the
    /// command line (prefix included)
    priv fn _spellings(self, @inout out_names: [string], @inout out_disp: [string]) {
        for var i: usize = 0; i < self._table.size(); ++i {
            var *def = &self._table[i]
            if def->kind == FlagKind::PathList {
                continue
            }

            if def->kind == FlagKind::Feature {
                out_names.push(f"f{def->key}")
                out_disp.push(f"-f{def->key}")
                out_names.push(f"fno-{def->key}")
                out_disp.push(f"-fno-{def->key}")
                continue
            }

            // config flags are stored as key = "c:{name}" and typed as --c{name}
            if def->key.size() > 2 && def->key.starts_with("c:") {
                var bare = def->key[2..].copy()
                out_names.push(f"c{bare}")
                out_disp.push(f"--c{bare}")
                continue
            }

            if def->long_.size() > 0 {
                out_names.push(def->long_.copy())
                out_disp.push(f"--{def->long_}")
            } else if def->key.size() > 0 {
                out_names.push(def->key.copy())
                out_disp.push(f"--{def->key}")
            }

            // single-letter shorts are never useful suggestions: too many
            // of them sit one edit apart from each other
            if def->short_.size() > 1 {
                out_names.push(def->short_.copy())
                out_disp.push(f"-{def->short_}")
            }
        }
    }

    /// score sentinel: "no relationship at all"
    priv fn _no_match(self) -> usize {
        return 9999
    }

    /// how close is `cand` to what the user typed? lower is better,
    /// _no_match() means "do not suggest this". three independent routes:
    ///   - prefix:  --type-check   -> --type-check-only  (truncated flag)
    ///   - words:   --typse-check  -> --type-check-only  (typo in one word)
    ///   - edits:   --sytanx-only  -> --syntax-only      (typo anywhere)
    priv fn _score(self, const name: string, const cand: string) -> usize {
        var best = self._no_match()

        // route 1: one is a prefix of the other. a truncated flag is the most
        // common "wrong flag" there is, so it outranks everything else.
        if cand.starts_with(name) {
            return 0
        }

        if name.starts_with(cand) {
            best = (1)
        }

        // route 2: word-by-word. every word the user typed must line up with
        // some word of the candidate; extra candidate words are free.
        var nw = split(name, '-' as u8, false)
        var cw = split(cand, '-' as u8, false)

        if nw.size() > 0 && cw.size() > 0 {
            var total: usize = 0
            var ok:    bool  = true

            for var i: usize = 0; i < nw.size(); ++i {
                // tolerance per word, by that word's length
                var tol: usize = 2
                if nw[i].size() <= 3 {
                    tol = 0
                } else if nw[i].size() <= 6 {
                    tol = 1
                }

                var wbest = self._no_match()
                for var j: usize = 0; j < cw.size(); ++j {
                    var d = edit_distance(nw[i], cw[j])
                    if d < wbest {
                        wbest = d
                    }
                }

                if wbest > tol {
                    ok = false
                    break
                }

                total += wbest
            }

            // +1 so an exact prefix always wins over a word-level match
            if ok && total + 1 < best {
                best = total + 1
            }
        }

        // route 3: plain edit distance over the whole name
        var limit: usize = 3
        if name.size() <= 3 {
            limit = 1
        } else if name.size() <= 7 {
            limit = 2
        }

        var d = edit_distance(name, cand)
        if d <= limit && d < best {
            best = d
        }

        return best
    }

    /// nearest known flag to an unrecognised name, or "" if nothing is close
    /// enough to be worth printing. `name` is the bare text the user typed,
    /// without its '-' / '--' / '/' prefix.
    priv fn _suggest(self, const name: string) -> string {
        if name.size() < 2 { // a one-char typo has no unique fix
            return ""
        }

        var names: [string]
        var disp:  [string]
        self._spellings(&names, &disp)

        var best:   usize = names.size()     // sentinel: nothing found
        var best_s: usize = self._no_match()

        for var i: usize = 0; i < names.size(); ++i {
            // never hand back the very spelling that was just rejected
            if names[i] == name {
                continue
            }

            var sc = self._score(name, names[i])
            if sc >= self._no_match() {
                continue
            }

            // ties go to the shorter flag, which is the less surprising guess
            if sc < best_s
                || sc == best_s && best < names.size() && names[i].size() < names[best].size() {
                best_s = sc
                best   = i
            }
        }

        if best >= names.size() {
            return ""
        }

        return disp[best].copy()
    }


    /// 0 = parsed, 1 = not an integer, 2 = integer outside the i32 range.
    /// The two failures need different messages: "expects an integer" for
    /// 99999999999 sends the user hunting for a typo that is not there.
    /// strtoll saturates at the i64 limits on overflow, which the i32 range
    /// check below also rejects, so errno is not needed.
    priv fn _parse_i32(self, const s: string, out: *i32, size_suffix: bool) -> i32 {
        // A byte count may end in K or M (--stack-size=2M).
        var body: string = s.copy()
        var mul:  i64    = 1
        if size_suffix && body.size() > 1 {
            var c = body.data()[body.size() - 1] | (0x20 as u8)
            if c == ('k' as u8) || c == ('m' as u8) {
                mul  = if (c == ('k' as u8)) => (1024) else => (1048576)
                body = body[0..body.size() - 1].copy()
            }
        }

        // `char` is a byte (unsigned char); strtoll wants plain char, so parse
        // a std::string copy and point into that.
        var raw                 = kairo::std::to_std_string(body)
        var ptr: unsafe *c_char = raw.data()

        var end: unsafe *c_char = &null
        var v:   i64            = strtoll(ptr, unsafe &end, 10)

        if end == ptr { // nothing parsed
            return 1
        }

        if ((*end) as u8) != ('\x00' as u8) { // trailing garbage
            return 1
        }

        if v > (i32::MAX as i64) || v < (i32::MIN as i64) {
            return 2
        }

        v = v * mul
        if v < (i32::MIN as i64) || v > (i32::MAX as i64) {
            return 2
        }

        *out = (v as i32)
        return 0
    }

    priv fn _parse_f64(self, const s: string, out: *f64) -> bool {
        var raw                 = kairo::std::to_std_string(s)
        var ptr: unsafe *c_char = raw.data()

        try {
            var end: unsafe *c_char = &null
            var v:   f64            = strtod(ptr, unsafe &end)

            if end == ptr { // nothing parsed
                return false
            }

            if ((*end) as u8) != ('\x00' as u8) { // trailing garbage
                return false
            }

            if v < -f64::MAX || v > f64::MAX {
                return false
            }

            *out = (v)
        } catch {
            return false
        }

        return true
    }


    /// how a flag is spelled in a diagnostic: `'--long'`, `'-s'`, or
    /// `'-s' / '--long'` when both exist; cfg flags are `'--c<name>'` and
    /// features `'-f<name>'`. Rendering `-{short}` unconditionally printed a
    /// bare `'-'` for every long-only flag.
    priv fn _flag_name(self, def: *FlagDef) -> string {
        if def->key.size() > 2
            && def->key.data()[0] == ('c' as u8)
            && def->key.data()[1] == (':' as u8) {
            var bare = def->key[2..].copy()
            return f"'--c{bare}'"
        }

        if def->kind == FlagKind::Feature {
            return f"'-f{def->key}'"
        }

        var has_s = def->short_.size() > 0
        var has_l = def->long_.size() > 0
        if has_s && has_l {
            return f"'-{def->short_}' / '--{def->long_}'"
        }

        if has_l {
            return f"'--{def->long_}'"
        }

        if has_s {
            return f"'-{def->short_}'"
        }

        return f"'--{def->key}'"
    }

    /// case-insensitive compare against an already-lowercase ASCII word.
    /// Works on code points so no char arithmetic is needed.
    priv fn _ieq_lower(self, const raw: string, const word: string) -> bool {
        if raw.size() != word.size() {
            return false
        }

        for var k: usize = 0; k < raw.size(); ++k {
            var c: i32 = (raw.data()[k] as i32)
            if c >= ('A' as i32) && c <= ('Z' as i32) {
                c += ('a' as i32) - ('A' as i32)
            }

            if c != (word.data()[k] as i32) {
                return false
            }
        }

        return true
    }

    /// an explicit `--flag=value` on a Bool flag. Anything outside the
    /// accepted set is an error (U003E), so `--shared=bogus` cannot read as
    /// true.
    priv fn _apply_bool_value(self, def: *FlagDef, const raw: string, result: *ParsedArgs) {
        self._note(def)
        var *cell = result->_cell(def->key)
        if self._ieq_lower(raw, "true")
            || self._ieq_lower(raw, "1")
            || self._ieq_lower(raw, "yes")
            || self._ieq_lower(raw, "on") {
            cell->set_bool(true)
            return
        }

        if self._ieq_lower(raw, "false")
            || self._ieq_lower(raw, "0")
            || self._ieq_lower(raw, "no")
            || self._ieq_lower(raw, "off") {
            cell->set_bool(false)
            return
        }

        var nm = self._flag_name(def)
        self._diag->report(
            DiagCode(DiagID::U003E),
            f"invalid value '{raw}' for flag {nm}; accepted: true, false, 1, 0, yes, no, on, off",
        ).emit()
        result->ok = false
    }

    /// `-fX=value`: a feature is a toggle pair, it takes no value.
    priv fn _reject_feature_value(self, def: *FlagDef, const raw: string, result: *ParsedArgs) {
        var nm = self._flag_name(def)
        self._diag->report(
            DiagCode(DiagID::U003E),
            f"invalid value '{raw}' for flag {nm}; a feature takes no value, use -f{def->key} or -fno-{def->key}",
        ).emit()
        result->ok = false
    }

    priv fn _apply(self, def: *FlagDef, const raw: string, result: *ParsedArgs) {
        self._note(def)
        var *cell = result->_cell(def->key)
        if !self._tag_key.is_empty() && def->key == self._tag_key {
            self._tag_dirty = true
        }

        match def->kind {
            case FlagKind::Bool {
                cell->set_bool(true)
            } case FlagKind::String,
                 FlagKind::Path {
                if def->choices.size() > 0 {
                    var found        = false
                    var set:  string = ""
                    for var c: usize = 0; c < def->choices.size(); ++c {
                        if def->choices[c] == raw {
                            found = true
                        }

                        if c > 0 {
                            set += ", "
                        }

                        set += if (def->short_.size() > 0) => (f"-{def->short_}{def->choices[c]}")
                               else => def->choices[c].copy()
                    }

                    if def->has_bare && def->short_.size() > 0 {
                        set += f", -{def->short_}"
                    }

                    if !found {
                        // A long-only flag has no `-X` spelling to name.
                        var nm = if (def->short_.size() > 0) => (f"'-{def->short_}' / '--{def->key}'")
                                 else => f"'--{def->key}'"
                        self._diag->report(
                            DiagCode(DiagID::U003E),
                            f"invalid value '{raw}' for flag {nm}; accepted: {set}",
                        ).emit()
                        result->ok = false
                        return
                    }
                }

                cell->set_string(raw)
            } case FlagKind::StringList {
                if def->choices.size() == 0 {
                    cell->push(f"{def->list_prefix}{raw}")
                    return
                }

                // A restricted list: each comma-separated item must be a
                // choice.
                var items: [string]
                var start: usize    = 0
                for var i: usize = 0; i <= raw.size(); ++i {
                    if i == raw.size() || raw.data()[i] == (',' as u8) {
                        items.push(raw[start..i].copy())
                        start = i + 1
                    }
                }

                for var k: usize = 0; k < items.size(); ++k {
                    var found        = false
                    var set:  string = ""
                    for var c: usize = 0; c < def->choices.size(); ++c {
                        if def->choices[c] == items[k] {
                            found = true
                        }

                        if c > 0 {
                            set += ", "
                        }

                        set += def->choices[c]
                    }

                    if !found {
                        self._diag->report(
                            DiagCode(DiagID::U003E),
                            f"invalid value '{items[k]}' for flag '--{def->key}'; accepted: {set}",
                        ).emit()
                        result->ok = false
                        return
                    }

                    cell->push(items[k])
                }
            } case FlagKind::I32 {
                var v:  i32 = 0
                var nm      = self._flag_name(def)
                var pst     = self._parse_i32(raw, &v, def->size_suffix)
                if pst == 1 {
                    self._diag->report(
                        DiagCode(DiagID::U003E),
                        f"flag {nm} expects an integer, got '{raw}'",
                    ).emit()
                    result->ok = false
                    return
                }

                if pst == 2 {
                    self._diag->report(
                        DiagCode(DiagID::U003E),
                        f"flag {nm} value '{raw}' is out of range for a 32-bit integer",
                    ).emit()
                    result->ok = false
                    return
                }

                if def->has_bounds && (v < def->min_i || v > def->max_i) {
                    self._diag->report(
                        DiagCode(DiagID::U003E),
                        f"flag {nm} value {v} is out of range [{def->min_i}, {def->max_i}]",
                    ).emit()
                    result->ok = false
                    return
                }

                cell->set_i32(v)
            } case FlagKind::F64 {
                var v: f64 = 0.0
                var nm     = self._flag_name(def)
                if !self._parse_f64(raw, &v) {
                    self._diag->report(
                        DiagCode(DiagID::U003E),
                        f"flag {nm} expects a number, got '{raw}'",
                    ).emit()
                    result->ok = false
                    return
                }

                if def->has_bounds && (v < def->min_f || v > def->max_f) {
                    self._diag->report(
                        DiagCode(DiagID::U003E),
                        f"flag {nm} value {v} is out of range [{def->min_f}, {def->max_f}]",
                    ).emit()
                    result->ok = false
                    return
                }

                cell->set_f64(v)
            } case FlagKind::Feature {
                // Feature is always applied via _apply_feature, not _apply.
                // This branch is a no-op safety guard.
            }
            default { }
        }
    }

    /// set a Feature flag cell to enabled (1) or disabled (0)
    priv fn _apply_feature(self, def: *FlagDef, enable: bool, result: *ParsedArgs) {
        var *cell = result->_cell(def->key)
        cell->set_i32(if enable => 1 else => 0)
    }

    /// One positional input, with the tag flag's value at this point.
    priv fn _push_file(self, result: *ParsedArgs, const path: string) {
        self._dropped[self._at] = true
        var input = InputArg()
        input.path = path.copy()
        if !self._tag_key.is_empty() && result->has(self._tag_key) {
            input.lang = result->get_string(self._tag_key)
        }

        result->inputs.push(input)
        self._tag_dirty = false
    }

    priv fn _parse_impl(self, const args: [string]) -> ParsedArgs {
        var result = ParsedArgs()
        self._tag_dirty = false
        var gstate:  Self::GlobalState = Self::GlobalState::Normal
        var pending: *FlagDef?         = null

        eval if defined!(_WIN32) || defined!(_WIN64) {
            const _is_windows: bool = true
        } else {
            const _is_windows: bool = false
        }

        // seed result map with flag defaults
        for var t: usize = 0; t < self._table.size(); ++t {
            result._init(self._table[t].key, self._table[t].default_)
        }

        self._dropped = [bool]::filled(args.size(), false)

        var i: usize = 1 // skip args[0] (program name)
        while i < args.size() {
            self._at = i
            if gstate != Self::GlobalState::AwaitValue {
                self._flag_at = i
            }

            var elem = args[i].copy()
            var elen = elem.size()

            if gstate == Self::GlobalState::PathsOnly {
                self._push_file(&result, elem)
                i += 1
                continue
            }

            if gstate == Self::GlobalState::AwaitValue {
                // A dash-led element is the next flag, not this one's value: taking it
                // would swallow `-o` in `--xray -o out` and then parse the old output as
                // a source file. Bare '-' stays a legal value (stdin); a value that
                // really starts with '-' is spelled `--flag=-value`.
                if elen > 1 && elem.data()[0] == ('-' as u8) {
                    var pnm = self._flag_name(unwrap!(pending))
                    self._diag->report(
                        DiagCode(DiagID::U004E),
                        f"flag {pnm} requires a value but none was provided",
                    ).emit()
                    result.ok     = false
                    gstate        = Self::GlobalState::Normal
                    pending       = &null
                    self._flag_at = i
                    // fall through: reprocess this element as a flag
                } else {
                    self._apply(unwrap!(pending), elem, &result)
                    gstate  = Self::GlobalState::Normal
                    pending = &null
                    i += 1
                    continue
                }
            }

            if elen == 0 {
                i += 1
                continue
            }

            // On Windows `/flag` is `-flag`, every form of it, and a message
            // names it with its own `/`. `/` alone and `/-...` are no flag there.
            var slash = _is_windows && elem.data()[0] == ('/' as u8)
            if slash && elen == 1 {
                i += 1
                continue
            }

            if slash && elem.data()[1] == ('-' as u8) {
                self._diag->report(
                    DiagCode(DiagID::U003E),
                    "'/-' is not a valid flag prefix; use '-flag', '--flag', or '/flag'",
                ).emit()
                result.ok = false
                i += 1
                continue
            }

            if elem.data()[0] == ('-' as u8) || slash {
                var lead = elem[0..1].copy()
                // bare '-' -> stdin file (POSIX convention)
                if elen == 1 {
                    self._push_file(&result, "-")
                    i += 1
                    continue
                }

                if elem.data()[1] == ('-' as u8) { // '--'
                    // bare '--' -> end of options
                    if elen == 2 {
                        gstate           = Self::GlobalState::PathsOnly
                        self._dropped[i] = true
                        i += 1
                        continue
                    }

                    // '--flag' or '--flag=value'
                    var j: usize = 2
                    while j < elen && elem.data()[j] != ('=' as u8) {
                        j += 1
                    }

                    var name  = elem[2..j].copy()
                    var *def? = self._find(name)

                    // try config flag: --cmax-recursion-depth=128
                    if def == &null && name.size() > 1 && name.data()[0] == ('c' as u8) {
                        def = self._find_cfg(name[1..].copy())
                    }

                    if def == &null {
                        var hint = self._suggest(name)
                        var msg = if (hint.size() > 0) => (f"unknown flag '--{name}'; did you mean '{hint}'; run '--help' to see available options")
                                  else => f"unknown flag '--{name}'; run '--help' to see available options"
                        self._diag->report(DiagCode(DiagID::U002E), msg.copy()).emit()
                        result.ok = false
                        i += 1
                        continue
                    }

                    if j < elen { // '--flag=value'
                        if def->kind == FlagKind::Bool {
                            self._apply_bool_value(
                                def,
                                elem[j + 1..].copy(),
                                &result,
                            )
                        } else {
                            self._apply(def, elem[j + 1..].copy(), &result)
                        }
                    } else if def->kind == FlagKind::Bool {
                        self._apply(def, "", &result)
                    } else if def->value_by_eq {
                        self._apply(def, def->bare_, &result)
                    } else {
                        pending = def
                        gstate  = Self::GlobalState::AwaitValue
                    }
                } else if self.is_long_flag[elem.data()[1] as usize] { // '-Wall' / '-O2' / '-funsafe' / '-fno-unsafe'
                    var j: usize = 1
                    while j < elen && elem.data()[j] != ('=' as u8) {
                        j += 1
                    }

                    var name           = elem[1..j].copy()
                    var joined: string
                    var *def?          = self._find_split(name, &joined)

                    // try feature flag: -funsafe  -fno-unsafe
                    if def == &null && name.size() > 4 && name.starts_with("fno-") {
                        var *feat? = self._find_feature(name[4..].copy())

                        if feat != &null {
                            if j < elen {
                                self._reject_feature_value(
                                    feat,
                                    elem[j + 1..].copy(),
                                    &result,
                                )

                                i += 1
                                continue
                            }

                            self._apply_feature(feat, false, &result) // -fno-X -> disable
                            i += 1
                            continue
                        }
                    }

                    if def == &null && name.size() > 1 && name.data()[0] == ('f' as u8) {
                        var *feat? = self._find_feature(name[1..].copy())

                        if feat != &null {
                            if j < elen {
                                self._reject_feature_value(
                                    feat,
                                    elem[j + 1..].copy(),
                                    &result,
                                )

                                i += 1
                                continue
                            }

                            self._apply_feature(feat, true, &result) // -fX -> enable
                            i += 1
                            continue
                        }
                    }

                    if def == &null {
                        var hint = self._suggest(name)
                        var msg = if (hint.size() > 0) => (f"unknown flag '{lead}{name}'; did you mean '{hint}'; run '--help' to see available options")
                                  else => f"unknown flag '{lead}{name}'; run '--help' to see available options"
                        self._diag->report(DiagCode(DiagID::U002E), msg.copy()).emit()
                        result.ok = false
                        i += 1
                        continue
                    }

                    if j < elen { // explicit '=value'
                        var evalue: string = elem[j + 1..].copy()
                        if def->kind == FlagKind::Bool {
                            self._apply_bool_value(def, evalue, &result)
                        } else if joined.size() > 0
                            && (def->kind == FlagKind::String
                                || def->kind == FlagKind::StringList
                                || def->kind == FlagKind::Path) {
                            // `-DFOO=7` splits to `-D` + "FOO" and then `=7`: the pair is one
                            // value "FOO=7", not "7" overwriting the name.
                            self._apply(def, f"{joined}={evalue}", &result)
                        } else {
                            self._apply(def, evalue, &result)
                        }
                    } else if def->kind == FlagKind::Bool {
                        self._apply(def, "", &result)
                    } else if joined.size() > 0 { // joined value from prefix split, e.g. -O2
                        self._apply(def, joined, &result)
                    } else if def->has_bare { // bare '-O' means '-O1', never 'take the next argument'
                        self._apply(def, def->bare_, &result)
                    } else {
                        pending = def
                        gstate  = Self::GlobalState::AwaitValue
                    }
                } else { // short cluster: '-abc' = -a -b -c
                    var j: usize = 1
                    while j < elen {
                        var e     = utf8_next(elem, j)
                        var ch    = elem[j..e].copy()
                        var *def? = self._find(ch)

                        if def == &null {
                            self._diag->report(
                                DiagCode(DiagID::U002E),
                                f"unknown flag '{lead}{ch}'; run '--help' to see available options",
                            ).emit()
                            result.ok = false
                            j         = e
                            continue
                        }

                        if def->kind == FlagKind::Bool {
                            self._apply(def, "", &result)
                            j = e
                        } else {
                            // remaining chars are the inline value, or next element
                            if j + 1 < elen {
                                self._apply(def, elem[j + 1..].copy(), &result)
                            } else {
                                pending = def
                                gstate  = Self::GlobalState::AwaitValue
                            }

                            break
                        }
                    }
                }
            } else {
                self._push_file(&result, elem)
            }

            i += 1
        }

        // A -x after the last input changes nothing; clang warns the same way
        // (-Wunused-command-line-argument).
        if self._tag_dirty {
            var tv = result.get_string(self._tag_key)
            self._diag->report(
                DiagCode(DiagID::U025W),
                f"'-x {tv}' after the last input has no effect",
            ).emit()
        }

        // dangling AwaitValue: ran out before the value arrived
        if gstate == Self::GlobalState::AwaitValue && pending != &null {
            var pnm = self._flag_name(pending)
            self._diag->report(
                DiagCode(DiagID::U004E),
                f"flag {pnm} requires a value but none was provided",
            ).emit()
            result.ok = false
        }

        result.flags_ok = result.ok

        for var t: usize = 0; t < self._table.size(); ++t {
            var *def = &self._table[t]
            if !def->default_.is_required {
                continue
            }

            if def->kind == FlagKind::PathList {
                var waived = false
                for *k in self._waive_keys {
                    if result.get_bool(*k) {
                        waived = true
                    }
                }

                if result.inputs.size() == 0 && !waived {
                    self._diag->report(
                        DiagCode(DiagID::U028E),
                        f"no input files ({def->help})",
                    ).emit()
                    result.ok = false
                }
            } else if !result.is_set(def->key) {
                var name = if (def->long_.size() > 0) => (f"--{def->long_}")
                           else => f"-{def->short_}"
                self._diag->report(
                    DiagCode(DiagID::U028E),
                    f"required flag '{name}' was not provided",
                ).emit()
                result.ok = false
            }
        }

        return result
    }

    /// parse a vec::<string> as received from main's argv
    /// args[0] is the program name and is skipped
    pub fn parse(self) -> ParsedArgs {
        if self._args.size() == 0 {
            self._diag->report(
                DiagCode(DiagID::U029E),
                "no command-line arguments were provided to Command::parse()",
            ).emit()
            var result = ParsedArgs()
            result.ok = false
            return result
        }

        var result = self._parse_impl(self._args)
        self._warn_unimplemented(&result)
        return result
    }

    /// parse words that did not come from main's argv (no program
    /// name in front): the kairo words FlagTranslator::from_driver
    /// makes of a clang command line. Same parser, same checks.
    pub fn parse_words(self, words: [const string;]) -> ParsedArgs {
        var args: [string]
        args.push("kairo")
        for const *w in words {
            args.push(w->copy())
        }

        var result = self._parse_impl(args)
        self._warn_unimplemented(&result)
        return result
    }

    /// split a space-separated string and parse (convenience for tests)
    fn parse_string(self, const cmdline: string) -> ParsedArgs {
        var args: [string]
        args.push("prog") // argv[0] placeholder

        var start: usize = 0
        for var i: usize = 0; i <= cmdline.size(); ++i {
            var at_end = i == cmdline.size()
            var is_sep = !at_end && cmdline.data()[i] == (' ' as u8)
            if at_end || is_sep {
                if i > start {
                    args.push(cmdline[start..i].copy())
                }

                start = i + 1
            }
        }

        var result = self._parse_impl(args)
        self._warn_unimplemented(&result)
        return result
    }


    /// --help: every flag a user is offered (an unimplemented one tagged).
    /// --help-hidden (`hidden_only`): the internal ones (mark_hidden) and the
    /// not-implemented-yet ones (mark_unimplemented), each tagged with which.
    pub fn print_help(self, hidden_only: bool = false) {
        var col: usize = 36 // column where descriptions start

        var prog = (if (self._args.size() > 0) => (self._args[0].copy()) else => "prog")

        var usage: string = f"USAGE: {prog} [options]"
        for var t: usize = 0; t < self._table.size(); ++t {
            if self._table[t].kind == FlagKind::PathList {
                usage += (if self._table[t].default_.is_required => " <files...>"
                          else => " [files...]")
                break
            }
        }

        io::println(f"{usage}")
        // One block per heading, in the order the registry named them; a
        // flag with no heading goes last. --help lists what a user can use,
        // --help-hidden what a user is not offered or cannot use yet, the
        // internal and the unimplemented ones (each tagged). Passing an
        // unimplemented flag still warns (U005W), so hiding it misleads no one.
        var order: [string] = self._headings.copy()
        order.push("")
        for *heading in order {
            var titled = false
            for var t: usize = 0; t < self._table.size(); ++t {
                var *def = &self._table[t]
                if def->kind == FlagKind::PathList
                    || def->section != *heading
                    || (def->hidden || def->unimplemented) != hidden_only {
                    continue
                }

                if !titled {
                    titled = true
                    io::println("")
                    io::println(
                        if heading->is_empty() => "Other options:" else => f"{*heading}:",
                    )
                }

                self._print_flag(def, col)
            }
        }

        for var t: usize = 0; t < self._table.size(); ++t {
            var *def = &self._table[t]
            if def->kind != FlagKind::PathList {
                continue
            }

            io::println("")
            var lhs: string = "  <files...>"
            while lhs.size() < col {
                lhs.push(' ')
            }

            io::println(
                f"{lhs}{def->help}{if def->default_.is_required => " (required)" else => " (optional)"}",
            )

            break
        }
    }

    /// One flag's line in --help: its spelling, then its description and
    /// tags, wrapped to the next line when the spelling is wider than `col`.
    priv fn _print_flag(self, def: *FlagDef, col: usize) {
        var lhs: string = "  "

        if def->kind == FlagKind::Feature {
            // -f[no-]<key>
            lhs += f"-f[no-]{def->key}"
        } else if def->key.size() > 2
            && def->key.data()[0] == ('c' as u8)
            && def->key.data()[1] == (':' as u8) {
            // config flag: --c<name>=<type>
            var name = def->key[2..].copy()
            lhs += f"--c{name}"
            match def->kind {
                case FlagKind::String {
                    lhs += "=<value>"
                } case FlagKind::Bool {
                    lhs += "=<bool>"
                } case FlagKind::I32 {
                    lhs += if def->has_bounds => (f"=<{def->min_i}-{def->max_i}>") else => "=<int>"
                } case FlagKind::F64 {
                    lhs += if def->has_bounds => (f"=<{def->min_f:.2}-{def->max_f:.2}>")
                           else => "=<float>"
                }
                default { }
            }
        } else {
            // regular flag: -s, --long <value>
            if def->short_.size() > 0 {
                lhs += f"-{def->short_}"
            }

            if def->short_.size() > 0 && def->long_.size() > 0 {
                lhs += ", "
            }

            if def->long_.size() > 0 {
                lhs += f"--{def->long_}"
            }

            match def->kind {
                case FlagKind::String,
                     FlagKind::Path {
                    lhs += " <value>"
                } case FlagKind::StringList {
                    lhs += " <value>..."
                } case FlagKind::I32 {
                    lhs += if def->has_bounds => (f" <{def->min_i}-{def->max_i}>") else => " <int>"
                } case FlagKind::F64 {
                    lhs += if def->has_bounds => (f" <{def->min_f:.2}-{def->max_f:.2}>")
                           else => " <float>"
                }
                default { }
            }
        }

        var rhs: string = def->help.copy()
        // Many help strings already state their default ("(default: X)",
        // "-O0 (default)"); appending the rendered one would print it twice.
        var help_has_default = find(def->help, "(default", 0) != usize::MAX
        if def->default_.is_required {
            rhs += " (required)"
        } else if !help_has_default {
            match def->kind {
                case FlagKind::Bool {
                    // only note if default is non-obvious (true)
                    if def->default_.as_bool() {
                        rhs += " (default: on)"
                    }
                } case FlagKind::String,
                     FlagKind::Path {
                    var dfl = def->default_.as_string()
                    if dfl.size() > 0 {
                        rhs += f" (default: {dfl})"
                    }
                } case FlagKind::I32 {
                    rhs += f" (default: {def->default_.as_i32()})"
                } case FlagKind::F64 {
                    rhs += f" (default: {def->default_.as_f64():.2})"
                }
                default { } // Feature, StringList - no default shown
            }
        }

        if def->unimplemented {
            rhs += " [not implemented]"
        }

        if def->hidden {
            rhs += " [internal]"
        }

        if lhs.size() < col {
            while lhs.size() < col {
                lhs.push(' ')
            }

            io::println(f"{lhs}{rhs}")
        } else {
            var pad: string = ""
            while pad.size() < col {
                pad.push(' ')
            }

            io::println(f"{lhs}")
            io::println(f"{pad}{rhs}")
        }
    }
}
