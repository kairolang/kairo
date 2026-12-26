/// --- The Kairo Project ------------------------ Optimize/DebugNames.k --- ///
///
///   The debug-info pass: makes the debug info of a Kairo TU describe the
///   Kairo program, so a stock debugger shows Kairo frames, names and
///   types. Runs last in LLVM's pipeline (OptimizerLast), at every -O
///   level: by then every debug-info node exists, the coroutine frames
///   CoroSplit adds included, and nothing after it creates more.
///
///   A module without a compile unit that carries debug info only gets
///   the line that names its compiler (name_compiler).
///
///   Order (Optimize/DebugRename.k states the contract):
///     1. hiding (Optimize/DebugHide.k): compiler temporaries dropped,
///        helpers marked artificial, on clang's spellings;
///     2. renaming (Optimize/DebugRename.k);
///     3. line-0 lexical blocks lose their column (line_zero_blocks);
///     4. one DebugRemap walk applying every node replacement.
///
///   Registered by CodegenBackend::run for a Kairo TU and by the kcc host
///   compile of a C++ file that includes .k files; DebugPassContext says
///   which. --disable-kairo-pass=debug-names turns it off.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/BinaryFormat/Dwarf.h"
ffi "c++" import "llvm/IR/DebugInfo.h"
ffi "c++" import "llvm/IR/DebugInfoMetadata.h"
ffi "c++" import "llvm/IR/Function.h"
ffi "c++" import "llvm/IR/Metadata.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "Native/Types.hh"

import Native::Shims::kairo_version
import Optimize::DebugContext::DebugPassContext
import Optimize::DebugHide::DebugHide
import Optimize::DebugInfo::{
    DebugRemap,
    debug_units,
}
import Optimize::DebugRename::debug_rename
import Optimize::KairoPass::{
    KairoPass,
    PassPoint,
}
import Support::Ascii::string_from_ref
import Support::FileIO::Path::Path
import Support::TimeReport::TimeRegion

/// A Kairo compile unit's producer: `clang LLVM (kairo <version>)`, the
/// version --version prints (`kairo-0.3.2` there, `kairo 0.3.2` here).
/// Must start with `clang `: gdb's x86-64 prologue skip trusts the line
/// table only for an LLVM producer, and without it `step` stops before
/// the arguments are stored.
pub fn debug_producer() -> string {
    var v    = kairo_version()
    var stem = "kairo-"
    if v.starts_with(stem) {
        const tail = v[stem.size()..].copy()
        return "clang LLVM (kairo " + tail + ")"
    }

    return "clang LLVM (kairo " + v + ")"
}

/// `kairo version <release>`, without the `+dev.<date>` or `+rc.<date>` of a
/// build: every object holds the text, and two builds of one source on two
/// days are the same bytes.
fn compiler_ident() -> string {
    var v    = kairo_version()
    var from = if v.starts_with("kairo-") => 6 as usize else => 0 as usize
    var end  = from
    while end < v.size() && v.data()[end] != ('+' as u8) {
        ++end
    }

    return "kairo version " + v[from..end].copy()
}

/// Makes `m`'s llvm.ident, the `.comment` of its object, compiler_ident().
/// clang writes its own version there.
fn name_compiler(m: unsafe *llvm::Module) {
    var unsafe *ident = m->getNamedMetadata(kairo::sref(r"llvm.ident"))
    if ident == &null {
        return
    }

    var text = compiler_ident()
    var word: unsafe *llvm::Metadata = llvm::MDString::get(
        &m->getContext(),
        kairo::sref(text),
    )

    ident->clearOperands()
    ident->addOperand(
        llvm::MDNode::get(
            &m->getContext(),
            llvm::ArrayRef<unsafe *llvm::Metadata>(word),
        ),
    )
}

/// The file a Kairo compile unit names: the DIFile of its functions in the
/// same file, which has the checksum the unit's own (made from the name
/// alone, the main input being an empty buffer) lacks; the unit's own when
/// no function is in it. One node for the file keeps it one entry, with its
/// checksum, in the line table.
fn unit_file(m: unsafe *llvm::Module, cu: unsafe *llvm::DICompileUnit) -> unsafe *llvm::DIFile {
    var unsafe *own = cu->getFile()
    if own == &null {
        return own
    }

    var want = full_path(own)

    for var fit = m->begin(); fit != m->end(); ++fit {
        var unsafe *sp = fit->getSubprogram()
        if sp == &null {
            continue
        }

        var unsafe *file = sp->getFile()
        if file != &null
            && file != own
            && file->getChecksum().has_value()
            && full_path(file) == want {
            return file
        }
    }

    return own
}

/// `f`'s path: its name under its directory, unless the name is absolute.
fn full_path(f: unsafe *llvm::DIFile) -> string {
    return Path::join_str(
        string_from_ref(f->getDirectory()),
        string_from_ref(f->getFilename()),
    )
}

/// `cu` as a Kairo compile unit: DW_LANG_C11 (a debugger then reads the
/// unit's names and types as written, not as C++ ones; no DWARF code names
/// Kairo), `file`, and debug_producer(); every other field as `cu` has it.
fn kairo_unit(m:    unsafe *llvm::Module,
              cu:   unsafe *llvm::DICompileUnit,
              file: unsafe *llvm::DIFile) -> unsafe *llvm::DICompileUnit {
    var lang = llvm::DISourceLanguageName(
        (llvm::dwarf::DW_LANG_C11 as u32) as u16,
        cu->getSourceLanguage().getDialect(),
    )

    var producer = debug_producer()
    return llvm::DICompileUnit::getDistinct(
        &m->getContext(),
        lang,
        file,
        kairo::sref(producer),
        cu->isOptimized(),
        cu->getFlags(),
        cu->getRuntimeVersion(),
        cu->getSplitDebugFilename(),
        cu->getEmissionKind(),
        cu->getEnumTypes(),
        cu->getRetainedTypes(),
        cu->getGlobalVariables(),
        cu->getImportedEntities(),
        cu->getMacros(),
        cu->getDWOId(),
        cu->getSplitDebugInlining(),
        cu->getDebugInfoForProfiling(),
        cu->getNameTableKind(),
        cu->getRangesBaseAddress(),
        cu->getSysRoot(),
        cu->getSDK(),
    )
}

/// Seeds `remap` with every lexical block of `m` at line 0, without its
/// column: the verifier rejects a block with a column and no line. The
/// TU's helpers are all on line 0 (TokenSink::finish) and clang never reads
/// a column below 1, so every block in a helper body (the `if`s of
/// `__kairo_ix`) gets column 1. Any unit's blocks, a kcc host's included:
/// the rule is LLVM's. A block of the user's code has a line and is left
/// alone.
fn line_zero_blocks(m: unsafe *llvm::Module, remap: *DebugRemap) {
    var finder: llvm::DebugInfoFinder
    finder.processModule(*m)
    for sc in finder.scopes() {
        var unsafe *lb = llvm::dyn_cast<llvm::DILexicalBlock>(sc)
        if lb == &null || lb->getLine() != 0 || lb->getColumn() == 0 {
            continue
        }

        // Distinct like clang's own: two blocks at one place stay two.
        var unsafe *repl = llvm::DILexicalBlock::getDistinct(
            &m->getContext(),
            lb->getScope(),
            lb->getFile(),
            0,
            0,
        )

        remap->seed(lb, repl)
    }
}

/// The pass. One instance per module run (Optimize/PassRegistry.k).
pub class DebugNames impl KairoPass {
    pub fn DebugNames(self) { }

    pub static fn pass_name() -> string {
        return "debug-names"
    }

    /// Last: see the header.
    pub static fn pass_point() -> PassPoint {
        return PassPoint::OptimizerLast
    }

    /// Every level: the debug info a debugger reads is the same at -O0 and
    /// above. Without -g the run names the compiler and returns.
    pub static fn enabled(opt_level: i32, size_level: i32) -> bool {
        return true
    }

    /// Rewrites `m`'s debug info; `ctx` is a DebugPassContext or null (a
    /// Kairo TU). True when anything changed but the compiler's name, which
    /// no analysis reads.
    pub fn run(self,
               m:   unsafe *llvm::Module,
               f:   unsafe *llvm::Function,
               ctx: unsafe *void) -> bool {
        var        own  = DebugPassContext()
        var unsafe *raw = unsafe (ctx as unsafe *DebugPassContext)
        var dctx: *DebugPassContext = if raw != &null => unsafe (raw as *DebugPassContext)
                                      else => &own
        // A kcc host is C++ that clang compiles.
        if !dctx->foreign {
            name_compiler(m)
        }

        var units = debug_units(m)
        if units.size() == 0 {
            return false
        }

        // Its own row under --time-passes: it runs at every -O level with -g.
        var _t   = TimeRegion("DebugInfo")
        var hide = DebugHide()
        hide.named = dctx->names != &null && dctx->ast != &null
        var changed = hide.collect(m)
        var remap   = DebugRemap()
        if debug_rename(m, dctx, &remap, &hide) {
            changed = true
        }

        hide.seed(m, &remap)
        line_zero_blocks(m, &remap)
        // A kcc host's unit stays C++: its C++ frames are C++ ones.
        if !dctx->foreign {
            for *cu in units {
                remap.seed(*cu, kairo_unit(m, *cu, unit_file(m, *cu)))
            }
        }

        if remap.run(m) {
            changed = true
        }

        return changed
    }
}
