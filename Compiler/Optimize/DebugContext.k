/// --- The Kairo Project ---------------------- Optimize/DebugContext.k --- ///
///
///   What the debug-info pass (Optimize/DebugNames.k) knows about the unit
///   it runs on, handed to it through the pass context pointer
///   (Optimize/PassBridge.hh). The code that registers the pass owns it and
///   keeps it alive until the clang action whose pipeline runs the pass
///   returns: CodegenBackend::run for a Kairo TU, the host compile of a
///   C++ file that includes .k files (kcc) for a foreign unit.
///
///   A null context means a Kairo TU with nothing known beyond the module.
///   The Sema state reached from here is read-only: Sema is done before
///   codegen starts, and TUs of one build run their pipelines on several
///   threads at once.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Context::ASTContext::ASTContext
import AST::Context::InstantiationRegistry::InstantiationRegistry
import Codegen::Debug::NameMap::DebugNameIndex
import Location::SourceManager::FileID
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable

pub struct DebugPassContext {
    /// A C++ unit that includes .k files (a kcc host compile): its compile
    /// unit stays C++, and only nodes declared in a .k file are touched.
    /// False for a Kairo TU, whose compile unit becomes a Kairo one.
    pub var foreign: bool = false
    /// The TU's main .k file as clang's file table names it (the path its
    /// functions' DIFile carries), or "" for a foreign unit.
    pub var main_file: string = ""
    /// The Kairo TU's Sema state, null for a foreign unit.
    pub var ast:       *ASTContext?              = null
    pub var kfid:      FileID                    = 0
    pub var psym:      *PreprocessorSymbolTable? = null
    pub var instances: *InstantiationRegistry?   = null
    /// The build's records by their backend name (Codegen/Debug/NameMap.k),
    /// which the renaming reads; null when the build emits no debug info.
    /// With it or `ast` null nothing is renamed.
    pub var names: *DebugNameIndex? = null
    /// A foreign unit's KairoIncludeSource (Interop/Clang/KairoInclude.k),
    /// the Kairo build behind the .k files it includes; null for a Kairo
    /// TU, whose state is the fields above. Opaque here: that file imports
    /// the pass list, so this one cannot import it.
    pub var owner: unsafe *void = &null
}
