/// --- The Kairo Project ------------------------- Optimize/DebugInfo.k --- ///
///
///   What the parts of the debug-info pass (Optimize/DebugNames.k) share:
///   which nodes come from Kairo source, and DebugRemap, which replaces
///   debug-info nodes that cannot be edited in place.
///
///   A node's name, linkage name, scope, element list and retained nodes
///   are operands, and an operand can be set on the node itself
///   (MDNode::replaceOperandWith; a uniqued node is re-uniqued). A compile
///   unit's language and a subprogram's or a variable's flags are fields
///   with no setter, so changing one means a new node and every reference
///   to the old one moved to it: references from distinct nodes (a
///   subprogram's unit), from uniqued ones (a variable's scope), from
///   instructions (!dbg) and from debug records. DebugRemap does that for
///   every replacement in one walk of the module, as CloneModule does, but
///   in place: distinct nodes are mutated, not copied.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "llvm/IR/DebugInfoMetadata.h"
ffi "c++" import "llvm/IR/DebugProgramInstruction.h"
ffi "c++" import "llvm/IR/Function.h"
ffi "c++" import "llvm/IR/Instruction.h"
ffi "c++" import "llvm/IR/Metadata.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "llvm/Transforms/Utils/ValueMapper.h"
ffi "c++" import "utility"
ffi "c++" import "Native/Types.hh"

/// Whether `f` is a Kairo source file: its name ends in `.k`. A node is
/// Kairo's when its file is; C++ code in the same unit (an imported
/// header's inline functions and templates) keeps its C++ shape.
pub fn is_kairo_file(f: unsafe *llvm::DIFile) -> bool {
    if f == &null {
        return false
    }

    return f->getFilename().ends_with(kairo::sref(r".k"))
}

/// Whether a local (a variable or a label) of `scope` is declared in a .k
/// file: `file` when it has one, else `scope`'s. A local clang adds itself
/// (a method's `this`, a coroutine's promise) names no file.
pub fn is_kairo_local(file: unsafe *llvm::DIFile, scope: unsafe *llvm::DIScope) -> bool {
    if file == &null && scope != &null {
        return is_kairo_file(scope->getFile())
    }

    return is_kairo_file(file)
}

/// The module's compile units with debug info to rewrite: the operands of
/// `llvm.dbg.cu` whose emission kind is not NoDebug. A Kairo TU and a kcc
/// host compile each have one.
pub fn debug_units(m: unsafe *llvm::Module) -> [unsafe *llvm::DICompileUnit] {
    var out: [unsafe *llvm::DICompileUnit]
    var unsafe *nmd = m->getNamedMetadata(kairo::sref(r"llvm.dbg.cu"))
    if nmd == &null {
        return out
    }

    for var i: u32 = 0; i < nmd->getNumOperands(); ++i {
        var unsafe *cu = llvm::dyn_cast<llvm::DICompileUnit>(nmd->getOperand(i))
        if cu != &null && !cu->isNoDebug() {
            out.push(cu)
        }
    }

    return out
}

/// Replacements of debug-info nodes, applied to a module in one walk.
/// Every reference to a seeded node, from anywhere in the module, ends up
/// on its replacement. Pointers to nodes taken before run() are stale
/// after it for any node that referenced a replaced one (a uniqued node
/// is rebuilt); distinct nodes keep their identity.
pub class DebugRemap {
    priv var _old: [unsafe *llvm::MDNode]
    priv var _new: [unsafe *llvm::MDNode]

    pub fn DebugRemap(self) { }

    /// Every reference to `old` becomes a reference to `replacement`: a
    /// node made for this, a copy of current(old) with a field changed, so
    /// a node seeded twice keeps both changes (the later seed replaces the
    /// earlier). Its own operands may still name `old` or other seeded
    /// nodes; run() maps them before anything else.
    ///
    /// Make a replacement distinct when `old` is a member declaration of a
    /// type with an ODR identifier: such a declaration is uniqued by its
    /// scope and linkage name alone, so a uniqued copy with other fields is
    /// `old` again.
    pub fn seed(self, old: unsafe *llvm::MDNode, replacement: unsafe *llvm::MDNode) {
        for var i: usize = 0; i < self._old.size(); ++i {
            if self._old[i] == old {
                self._new[i] = replacement
                return
            }
        }

        self._old.push(old)
        self._new.push(replacement)
    }

    /// What `old` is replaced with so far: its seeded replacement, or `old`.
    pub fn current(self, old: unsafe *llvm::MDNode) -> unsafe *llvm::MDNode {
        for var i: usize = 0; i < self._old.size(); ++i {
            if self._old[i] == old {
                return self._new[i]
            }
        }

        return old
    }

    /// Whether anything was seeded.
    pub fn seeded(self) -> bool {
        return self._new.size() > 0
    }

    /// Moves every reference to a seeded node in `m` to its replacement:
    /// the named metadata, every global's and function's attachments, and
    /// every instruction's attachments and debug records. True when
    /// anything was seeded.
    pub fn run(self, m: unsafe *llvm::Module) -> bool {
        if self._new.size() == 0 {
            return false
        }

        var vm: llvm::ValueToValueMapTy
        for var i: usize = 0; i < self._new.size(); ++i {
            vm.MD()[unsafe (self._old[i] as unsafe *const llvm::Metadata)].reset(
                self._new[i],
            )
        }

        // Distinct nodes are mutated where they are (a subprogram keeps its
        // identity, and with it every function attachment that names it);
        // an instruction or argument a debug record names maps to itself.
        var bits = (llvm::RF_ReuseAndMutateDistinctMDs as u32) | (llvm::RF_IgnoreMissingLocals as u32)
        var flags  = bits as llvm::RemapFlags
        var mapper = llvm::ValueMapper(&vm, flags)
        // A replacement is not looked into when the mapper finds it as the
        // image of its old node, so each is mapped here first. A uniqued
        // one whose operands changed comes back as a new node: that one is
        // the image of the old.
        for var i: usize = 0; i < self._new.size(); ++i {
            var unsafe *got = mapper.mapMDNode(*self._new[i])
            if got != self._new[i] {
                vm.MD()[unsafe (self._old[i] as unsafe *const llvm::Metadata)].reset(
                    got,
                )
            }
        }

        for var it = m->named_metadata_begin(); it != m->named_metadata_end(); ++it {
            var unsafe *nmd = unsafe &*it
            for var k: u32 = 0; k < nmd->getNumOperands(); ++k {
                var unsafe *node = nmd->getOperand(k)
                var unsafe *got  = mapper.mapMDNode(*node)
                if got != node {
                    nmd->setOperand(k, got)
                }
            }
        }

        for var it = m->global_begin(); it != m->global_end(); ++it {
            mapper.remapGlobalObjectMetadata(&*it)
        }

        var mds: llvm::SmallVector<cxx::std::pair<u32, unsafe *llvm::MDNode>, 4>
        for var fit = m->begin(); fit != m->end(); ++fit {
            var unsafe *f = unsafe &*fit
            mapper.remapGlobalObjectMetadata(&*f)
            for var bi = f->begin(); bi != f->end(); ++bi {
                var unsafe *bb = unsafe &*bi
                for var ii = bb->begin(); ii != bb->end(); ++ii {
                    var unsafe *inst = unsafe &*ii
                    mds.clear()
                    inst->getAllMetadata(&mds)
                    for var k: usize = 0; k < mds.size(); ++k {
                        var unsafe *got = mapper.mapMDNode(*mds[k].second)
                        if got != mds[k].second {
                            inst->setMetadata(mds[k].first, got)
                        }
                    }

                    if inst->hasDbgRecords() {
                        mapper.remapDbgRecordRange(m, inst->getDbgRecordRange())
                    }
                }
            }
        }

        return true
    }
}
