// The other probes clang's driver answers with no input, among them
// -print-multi-lib, -print-multi-directory and -print-runtime-dir, which
// configure scripts send their C compiler. kcc takes each as a probe, not as a
// compile with no input files.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// Darwin and Windows targets have no multilibs, so clang prints nothing there.
// RUN: %if !system-darwin && !system-windows %{ %kcc -print-multi-lib | %FileCheck %s --check-prefix=MULTI %}
// MULTI: {{^}}.;
// RUN: %if !system-darwin && !system-windows %{ %kcc -print-multi-directory | %FileCheck %s --check-prefix=DIR %}
// DIR: {{^}}.
// RUN: %kcc -print-multi-flags-experimental | %FileCheck %s --check-prefix=FLAGS
// FLAGS: --target=
// RUN: %kcc -print-targets | %FileCheck %s --check-prefix=TARGETS
// TARGETS: Registered Targets:
// RUN: %kcc -print-runtime-dir
// RUN: %kcc -print-library-module-manifest-path
// RUN: %kcc -print-diagnostic-options | %FileCheck %s --check-prefix=OPTS
// OPTS: -W
// RUN: %kcc --print-diagnostic-categories | %FileCheck %s --check-prefix=CATS
// CATS: {{^}}1,
// RUN: %kcc --autocomplete=-fsyn | %FileCheck %s --check-prefix=COMPLETE
// COMPLETE: -fsyntax-only
