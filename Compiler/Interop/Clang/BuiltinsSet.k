/// --- The Kairo Project ------------------ Interop/Clang/BuiltinsSet.k --- ///
///
///   A parse-free clang instance that answers what a clang builtin is.
///
///     No ClangBackend or HeaderSet instance can answer this for a TU with no
///     ffi imports. The backend's CompilerInstance has no Preprocessor or
///     ASTContext, and the ones ExecuteAction creates are per action. A
///     HeaderSet exists only when there is a header. And neither
///     createPreprocessor nor createASTContext populates the builtin IDs:
///     FrontendAction::BeginSourceFile calls initializeBuiltins, so an
///     instance that never begins a source file has to call it itself.
///
///     The invocation is a COPY of the backend's: C++26 LangOptions are what
///     register the COR_LANG builtins (`__builtin_coro_*`), and the target is
///     what registers the target ones.
///
///   \par Threading
///     build() runs once, on whichever thread runs ClangBackend::startup, under
///     its lock. The name map is frozen after that and read from any thread.
///     ast() and builtins() have exactly one caller, BuiltinImport, which
///     serializes every call under its own lock: GetBuiltinType creates types.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"
ffi "c++" import "clang/AST/ASTContext.h"
ffi "c++" import "clang/Basic/Builtins.h"
ffi "c++" import "clang/Basic/IdentifierTable.h"
ffi "c++" import "clang/Basic/TargetInfo.h"
ffi "c++" import "clang/Frontend/CompilerInstance.h"
ffi "c++" import "clang/Frontend/CompilerInvocation.h"
ffi "c++" import "clang/Frontend/TextDiagnosticPrinter.h"
ffi "c++" import "clang/Lex/PreprocessorOptions.h"
ffi "c++" import "clang/Lex/Preprocessor.h"
ffi "c++" import "llvm/ADT/IntrusiveRefCntPtr.h"
ffi "c++" import "llvm/ADT/STLExtras.h"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "llvm/Support/VirtualFileSystem.h"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "vector"
ffi "c++" import "utility"
ffi "c++" import "memory"

import Interop::Clang::ClangInstance::{
    setup_diagnostics,
    setup_target,
}
import Support::Ascii::{
    split,
    string_from_ref,
}
import std

/// One row of BuiltinsSet's sorted list: a name viewing its _ids entry.
struct BuiltinRow {
    var name: llvm::StringRef
    var id:   u32
}

pub class BuiltinsSet {
    priv var _ci: unsafe *clang::CompilerInstance = &null
    /// name -> builtin ID. The ONE owner of the name bytes: a StringMap
    /// entry stores its key inline and never moves, so _sorted views into it
    /// instead of holding a second copy, and id_of probes with a StringRef
    /// rather than building a std::string per lookup.
    priv var _ids: llvm::StringMap<u32>
    /// The target's predefined macros (`__linux__`, `__x86_64__`) after
    /// --cxx-define / --cxx-undefine, by name: what `defined!` answers in a
    /// file with no ffi header (Compiler/Spec/Eval.md#defined).
    priv var _predef: llvm::StringMap<u32>
    /// Every builtin the target and language register, sorted by name;
    /// keys view _ids' entries.
    priv var _sorted: [BuiltinRow]
    priv var _ready:  bool         = false
    /// What build() was given, for predefined_with's instances.
    priv var _vfs:     llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem>
    priv var _printer: unsafe *clang::TextDiagnosticPrinter            = &null
    /// predefined_with's answers: feature words, and the macros defined
    /// with them, by the same index. The caller serializes every call.
    priv var _with_keys: [string]
    priv var _with_sets: [[string]]

    fn BuiltinsSet(self) { }

    // Move-only: the destructor destroys `_ci`, so a copy would destroy it twice.
    // The source is left holding no instance.
    @move fn BuiltinsSet(self, other: Self) {
        self._ci        = other._ci
        self._ids       = std::move(other._ids)
        self._predef    = std::move(other._predef)
        self._sorted    = std::move(other._sorted)
        self._ready     = other._ready
        self._vfs       = other._vfs
        self._printer   = other._printer
        self._with_keys = std::move(other._with_keys)
        self._with_sets = std::move(other._with_sets)
        other._ci       = &null
        other._ready    = false
    }

    fn op finally (self) {
        self.release()
    }

    /// Destroy the instance. Called by ClangBackend BEFORE its printer dies:
    /// this instance's engine borrows it.
    fn release(self) {
        if self._ci != &null {
            @cxx::delete self._ci
            self._ci = &null
        }

        self._ready = false
    }

    pub fn ready(self) -> bool {
        return self._ready
    }

    /// Build once. False leaves the oracle unready, and every builtin then
    /// misses into R020E, which is what the build did without it.
    fn build(self,
             inv:     unsafe *clang::CompilerInvocation,
             vfs:     llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem>,
             printer: unsafe *clang::TextDiagnosticPrinter) -> bool {
        if self._ready {
            return true
        }

        if inv == &null {
            return false
        }

        self._vfs     = vfs
        self._printer = printer
        var copy = cxx::std::make_shared<clang::CompilerInvocation>(*inv)
        copy->getPreprocessorOpts().Includes.clear() // no main file is ever entered.

        self._ci = @cxx::new clang::CompilerInstance(copy)
        if !setup_diagnostics(self._ci, vfs, printer, false) || !setup_target(self._ci) {
            self.release()
            return false
        }

        self._ci->createFileManager()
        self._ci->createSourceManager()
        self._ci->createPreprocessor(clang::TU_Complete) // PP::Initialize -> BuiltinInfo.InitializeTarget.
        self._ci->createASTContext() // InitBuiltinTypes.

        // The step BeginSourceFile would have taken: give every supported
        // builtin's identifier its ID.
        var *pp = &self._ci->getPreprocessor()
        pp->getBuiltinInfo().initializeBuiltins(
            &pp->getIdentifierTable(),
            self._ci->getLangOpts(),
        )

        // createPreprocessor wrote the predefines buffer (`#define __linux__
        // 1` ...) but no main file is entered, so none is defined in the
        // preprocessor: read the names off the buffer instead. The buffer
        // also carries --cxx-define / --cxx-undefine as `#define` / `#undef`
        // lines, so both apply in order: the set must agree with what a
        // header set's preprocessor holds after reading the same buffer.
        for var n in BuiltinsSet::_predefined_names(pp) {
            self._predef.try_emplace(kairo::sref(n), 1 as u32)
        }

        // Read back what got an ID. Iterating the table rather than the ID
        // space keeps this independent of how a clang version shards its
        // builtin tables: only supported builtins were stamped.
        var *idt = &pp->getIdentifierTable()
        for var it = idt->begin(); it != idt->end(); ++it {
            var id = it->getValue()->getBuiltinID()
            if id == 0 {
                continue
            }

            self._ids.try_emplace(it->getKey(), id)
        }

        self._sorted.reserve(self._ids.size() as usize)
        for var e = self._ids.begin(); e != self._ids.end(); ++e {
            self._sorted.push(
                BuiltinRow { name: e->getKey(), id: e->getValue() },
            )
        }

        // Sorted: the pseudo-header BuiltinImport writes from this is then the
        // same bytes every build, whatever order the StringMap hashed into.
        // Byte order, as StringRef's `<`; names are unique, so the id never decides.
        self._sorted.sort_by(
            fn (a: *const BuiltinRow, b: *const BuiltinRow) || -> Ordering = a->name.compare(b->name) <=> 0,
        )

        self._ready = true
        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"BuiltinsSet: {self._sorted.size()} builtin(s) for this target",
        )

        return true
    }

    /// The macros `pp`'s predefines buffer leaves defined, its `#define`
    /// and `#undef` lines applied in order.
    priv static fn _predefined_names(pp: *clang::Preprocessor) -> [string] {
        var out: [string]
        var pd            = pp->getPredefines()
        var all           = llvm::StringRef(pd.data(), pd.size())
        // The spellings outlive their views: sref of a temporary dangles.
        var def_s   = "#define "
        var undef_s = "#undef "
        var nl_s    = "\n"
        var stop_s  = " ("
        var def     = kairo::sref(def_s)
        var undef   = kairo::sref(undef_s)
        var nl      = kairo::sref(nl_s)
        var stop    = kairo::sref(stop_s)
        while !all.empty() {
            var pr   = all.split(nl)
            var line = pr.first
            all = pr.second
            var is_def = line.starts_with(def)
            if !is_def && !line.starts_with(undef) {
                continue
            }

            var skip = def.size()
            if !is_def {
                skip = undef.size()
            }

            var rest = line.drop_front(skip)
            var name = string_from_ref(rest.substr(0, rest.find_first_of(stop)))
            if is_def {
                if !(name in out) {
                    out.push(name)
                }

                continue
            }

            var kept: [string]
            for const *o in out {
                if *o != name {
                    kept.push(o->copy())
                }
            }

            out = kept
        }

        return out
    }

    /// Whether `name` is a predefined macro of the compile line with the
    /// feature words `extra` (`+avx2,+fma`) added: what `defined!` answers
    /// in a file whose `@set_file_target` line adds them. Each
    /// distinct `extra` makes one more parse-free instance, once. Not
    /// thread-safe: the caller serializes every call.
    pub fn predefined_with(self, const extra: string, const name: string) -> bool {
        if !self._ready {
            return false
        }

        for var i: usize = 0; i < self._with_keys.size(); ++i {
            if self._with_keys[i] == extra {
                return name in self._with_sets[i]
            }
        }

        var names: [string]
        var copy = cxx::std::make_shared<clang::CompilerInvocation>(
            self._ci->getInvocation(),
        )

        for var w in split(extra, ',' as u8, false) {
            copy->getTargetOpts().FeaturesAsWritten.push_back(
                kairo::std::to_std_string(w),
            )
        }

        var unsafe *ci = @cxx::new clang::CompilerInstance(copy)
        if setup_diagnostics(ci, self._vfs, self._printer, false) && setup_target(ci) {
            ci->createFileManager()
            ci->createSourceManager()
            ci->createPreprocessor(clang::TU_Complete)
            var *ppw = &ci->getPreprocessor()
            names = BuiltinsSet::_predefined_names(ppw)
        }

        @cxx::delete ci
        var has = name in names
        self._with_keys.push(extra.copy())
        self._with_sets.push(names)
        return has
    }

    /// Is `name` one of the target's predefined macros. Read-only; any thread.
    pub fn predefined(self, const name: string) -> bool {
        if !self._ready {
            return false
        }

        return self._predef.find(kairo::sref(name)) != self._predef.end()
    }

    /// The target the instance was made for, as the backend makes its
    /// subtarget from the compile line: the triple. Read-only; any thread.
    pub fn target_triple(self) -> string {
        if !self._ready {
            return ""
        }

        return kairo::std::from_std_string<string>(
            self._ci->getTargetOpts().Triple,
        )
    }

    /// The compile line's CPU (-target-cpu), "" when it names none.
    pub fn target_cpu(self) -> string {
        if !self._ready {
            return ""
        }

        return kairo::std::from_std_string<string>(
            self._ci->getTargetOpts().CPU,
        )
    }

    /// The compile line's feature words (`+avx2`, `-sse4.1`), comma separated.
    pub fn target_features(self) -> string {
        var out = ""
        if !self._ready {
            return out
        }

        var *fs = &self._ci->getTargetOpts().FeaturesAsWritten
        for i in 0..fs->size() {
            if !out.is_empty() {
                out += ","
            }

            out += kairo::std::from_std_string<string>((*fs)[i])
        }

        return out
    }

    /// The builtin ID `name` has here, or 0. Read-only; any thread.
    pub fn id_of(self, const name: string) -> u32 {
        if !self._ready {
            return 0
        }

        var it = self._ids.find(kairo::sref(name))
        if it == self._ids.end() {
            return 0
        }

        return it->second
    }

    /// Is builtin `id` a library function (`memcpy`, `printf`): clang's C++
    /// never declares one without its header, so a program cannot name it as
    /// a builtin. Read-only; any thread.
    pub fn is_library(self, id: u32) -> bool {
        var unsafe *bi = self.builtins()
        return bi->isPredefinedLibFunction(id) || bi->isHeaderDependentFunction(id)
    }

    /// Clang's type string of builtin `id` (`v*z`), "" for none.
    pub fn type_string(self, id: u32) -> string {
        var unsafe *bi = self.builtins()
        var        ts  = llvm::StringRef(bi->getTypeString(id)) // VERIFY(22.x)
        return string(
            unsafe ((ts.data() as unsafe *const u8) as *const u8),
            ts.size(),
        )
    }

    /// The builtins a program can write as a plain name here, as indices for
    /// name_at / id_at, in name order: every one the target and language
    /// register but the library functions, those clang type-checks per call
    /// (BuiltinImport cannot call them) and, off Windows, the `__builtin_ms_`
    /// ones. What completion offers.
    pub fn nameable(self) -> [usize] {
        var out: [usize]
        if !self._ready {
            return out
        }

        var ms  = "__builtin_ms_"
        var win = self._ci->getTarget().getTriple().isOSWindows()
        for var i: usize = 0; i < self._sorted.size(); ++i {
            var id = self._sorted[i].id
            if self.is_library(id) || self.builtins()->hasCustomTypechecking(id) {
                continue
            }

            if !win && self.name_at(i).starts_with(ms) {
                continue
            }

            out.push(i)
        }

        return out
    }

    /// The target's predefined macros, as `predefined` answers them.
    pub fn predefined_names(self) -> [string] {
        var out: [string]
        if !self._ready {
            return out
        }

        for var e = self._predef.begin(); e != self._predef.end(); ++e {
            out.push(string_from_ref(e->getKey()))
        }

        return out
    }

    pub fn count(self) -> usize {
        return self._sorted.size()
    }

    pub fn name_at(self, i: usize) -> string {
        var k = self._sorted[i].name
        return string(
            unsafe ((k.data() as unsafe *const u8) as *const u8),
            k.size(),
        )
    }

    pub fn id_at(self, i: usize) -> u32 {
        return self._sorted[i].id
    }

    /// BuiltinImport only, under its lock.
    pub fn ast(self) -> unsafe *clang::ASTContext {
        return unsafe &self._ci->getASTContext()
    }

    pub fn builtins(self) -> unsafe *clang::Builtin::Context {
        return unsafe &self._ci->getPreprocessor().getBuiltinInfo()
    }
}
