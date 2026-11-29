// Compiler/Native's headers in the Stage 1 world:
// imported with no lib-helix on any path, they must parse (no CL001E
// "include/core.hh not found") and every Kairo-facing piece must type-check
// from Kairo with Kairo's own types in it -- the shapes the self-hosted
// compiler's sources use:
//
//   llvm::SmallVector over Kairo records (TypeExport stand-ins fill them);
//   sref and Logger over a Kairo string, an f-string and a literal (the
//   native::bytes template takes any of them);
//   ice_fail, the [[noreturn]] Stage 1 entry point, behind the Kairo macro
//   the migration spells ICE_IF / ICE_FAIL as: a non-void function whose
//   last statement is ice_fail! needs no return after it;
//   the plain C++ std aliases (Mutex, MemoryOrder).
//
// Names are spelled kairo::..., not bare: Stage 1 does not wrap a Kairo file
// in namespace kairo the way Stage 0 does, so a C++ `kairo::std::X` is
// reached by its full name (the self-host migration's rewrite).

ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/SmallFunction.hh"
ffi "c++" import "llvm/ADT/SmallVector.h"

macro ice_if!(cond, msg) { if cond { kairo::std::ice_fail(msg) } }
macro ice_fail!(msg)     { kairo::std::ice_fail(msg) }

struct Node { var v: i32 }

fn stack_sum() -> i32 {
    var buf: llvm::SmallVector<Node, 2>
    buf.push_back(Node{v: 1})
    buf.push_back(Node{v: 2})
    buf.push_back(Node{v: 3})               // past the inline capacity: grows to the heap
    var sum: i32 = 0
    for var i: usize = 0; i < buf.size(); ++i { sum += buf[i].v }
    return sum
}

fn text(n: i32) -> usize {
    var s: string = "abc"
    var a = kairo::sref(s)
    var b = kairo::sref(f"n={n}")
    var c = kairo::sref("lit")
    return a.size() + b.size() + c.size()
}

fn log(n: i32) {
    kairo::Logger::info(kairo::Logger::Stage::Driver, f"n={n}")
    kairo::Logger::warn(kairo::Logger::Stage::Sema, "plain")
}

fn checked(n: i32) -> i32 {
    ice_if!(n < 0, f"negative: {n}")
    if n > 100 { return n }
    ice_fail!("unreachable")
}

fn locks() {
    var m: kairo::std::Mutex
    m.lock()
    m.unlock()
    var order = kairo::std::MemoryOrder::relaxed
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -I %S/../../../Compiler --ffi-include %S/../../../Lib/llvm-runtimes/llvm/include --ffi-include %S/../../../build/llvm/include 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// DIAG-NOT: warning
