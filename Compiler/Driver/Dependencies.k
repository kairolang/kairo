/// --- The Kairo Project ------------------------ Driver/Dependencies.k --- ///
///
///   What a build tool has to watch to know a Kairo file's output is stale.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/DenseSet.h"

import AST::Context::GlobalDisambigTable::GlobalDisambigTable
import Config::Invocation::CompilerInvocation
import Config::ResourceLayout::ResourceLayout
import Interop::Clang::ClangJobs::DependencyFile
import Interop::Clang::HeaderSet::HeaderSet
import Interop::Clang::HeaderSetCache::HeaderSetCache
import Location::SourceManager::SourceManager
import Support::NullAddr::is_null_addr

/// `fid` and every file it reaches through imports, nearest first: Kairo
/// modules, and the C++ headers of their ffi imports. A header is a system
/// one where clang counted it so, and a file of the toolchain's own libraries
/// or runtime always is. `fid` itself never is: the build named it
pub fn dependencies_of(fid:     u32,
                       scope:   *GlobalDisambigTable,
                       sm:      *SourceManager,
                       headers: *HeaderSetCache?,
                       inv:     *CompilerInvocation) -> [DependencyFile] {
    var system = llvm::DenseMap<u64, bool>() // by header fid; `as u64` keeps clear of the reserved keys
    if headers != &null {
        var sets: [unsafe *HeaderSet]
        headers->all(&sets)
        for var hs: unsafe *HeaderSet in sets {
            for *f in hs->files {
                if f->kfid != 0 {
                    system.try_emplace(f->kfid as u64, f->is_system)
                }
            }
        }
    }

    var out:  [DependencyFile]
    var seen                   = llvm::DenseSet<u64>()
    var work: [u32]
    seen.insert(fid as u64)
    work.push(fid)
    for var at: usize = 0; at < work.size(); ++at {
        var f    = work[at]
        var path = sm->get_filename(f)
        var it   = system.find(f as u64)
        var sys = it != system.end() && it->second
            || ResourceLayout::is_library_file(inv, path)
            || ResourceLayout::is_runtime_file(inv, path)
        out.push(DependencyFile { path: path, is_system: f != fid && sys })

        var *ctx? = scope->get_context(f)
        if ctx == &null || ctx->tu == &null {
            continue
        }

        var *tu = unwrap!(ctx->tu)
        for var i: usize = 0; i < tu->import_edges.size(); ++i {
            var *e = tu->import_edges.get(i)
            if is_null_addr(e) || e->target_fid == u32::MAX || e->target_fid == 0 {
                continue
            }

            if seen.insert(e->target_fid as u64).second {
                work.push(e->target_fid)
            }
        }
    }

    return out
}
