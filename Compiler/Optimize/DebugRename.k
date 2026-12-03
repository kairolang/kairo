/// --- The Kairo Project ----------------------- Optimize/DebugRename.k --- ///
///
///   Kairo names in a unit's debug info: types, members, subprograms and
///   namespaces spelled as Kairo spells them, so a debugger shows `i32?`,
///   `[i32]` and `Circle::area` where the backend form has C++ names.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/IR/Module.h"

import Codegen::Debug::NameMap::rename_debug_info
import Optimize::DebugContext::DebugPassContext
import Optimize::DebugHide::DebugHide
import Optimize::DebugInfo::DebugRemap

/// Renames `m`'s debug info to Kairo spellings. Called once per module by
/// DebugNames::run, only when the module has a compile unit with debug
/// info, and in this order:
///
///   1. the hiding rules (Optimize/DebugHide.k) classify nodes by clang's
///      spellings and drop the compiler's temporaries, so a rename never
///      changes what they match. `hide` holds what they read off the
///      dropped records that the renaming still needs: the parameters that
///      tell a loop body's lambda from a closure of the source;
///   2. this function;
///   3. the compile unit's replacement (Kairo TUs) and every replacement
///      seeded in `remap`, in one DebugRemap::run.
///
/// `ctx->foreign` is a kcc host compile: the unit is C++, and only nodes
/// whose file is a .k file are renamed (DebugInfo::is_kairo_file; for a
/// variable or label, which may name no file, DebugInfo::is_kairo_local).
///
/// An operand (a name, a linkage name, a scope, an element list, template
/// parameters) is edited on the node itself. A field (flags, a tag) cannot
/// be: the new node is seeded in `remap` and replaces the old everywhere at
/// step 3. The hiding step seeds after this one, from DebugRemap::current,
/// so a node seeded here keeps this function's change. A pointer to a
/// uniqued node that referenced a replaced one is stale after step 3.
///
/// Names do not depend on the TU: one rule over the type, so a type has the
/// same name in every unit (a debugger completes a declaration in one unit
/// from the definition in another, by name).
///
/// True when it changed anything.
pub fn debug_rename(m:     unsafe *llvm::Module,
                    ctx:   *DebugPassContext,
                    remap: *DebugRemap,
                    hide:  *DebugHide) -> bool {
    if ctx->names == &null || ctx->ast == &null {
        return false
    }

    return rename_debug_info(
        m,
        unwrap!(ctx->ast),
        unwrap!(ctx->names),
        unsafe &hide->temp_param_fns,
        unsafe &hide->temp_param_names,
    )
}
