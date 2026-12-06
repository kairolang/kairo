// The dependency dump (Compiler/Spec/IncrementalSema.md) lists the header of
// a `pub` or `prot` ffi import in its file's surface, as `ffi:` and the
// header's name, and in the surface of every file that reaches that file:
// whether a file re-exports a header is part of what its importers read, so
// adding or dropping the `pub` re-checks them. A plain ffi import's header
// is not listed: header content is keyed whole.
import pubkos
import plainkos
import lib::protkos

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S && %kairo %s --type-check-only --dump-deps=%t.d/d.json
// RUN: %FileCheck %s --input-file=%t.d/d.json
// CHECK: {"module": "deps_surface", "path": "deps_surface.k", "surface": [{{.*}}"builtin::string::pattern", "ffi:{{[^"]*}}kos", "lib::protkos", "plainkos", "pubkos"],
// CHECK: {"module": "lib::protkos", "path": "lib/protkos.k", "surface": [{{.*}}"builtin::string::pattern", "ffi:{{[^"]*}}kos"],
// CHECK: {"module": "plainkos", "path": "plainkos.k", "surface": [{{.*}}"builtin::string::pattern"],
// CHECK: {"module": "pubkos", "path": "pubkos.k", "surface": [{{.*}}"builtin::string::pattern", "ffi:{{[^"]*}}kos"],
