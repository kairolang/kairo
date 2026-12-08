// The os library is a root of its own, registered as std is: its identity is
// `kairo::os`, an import spells it `os`, and nothing reaches it without an
// import. --os-dir names its directory, whatever that directory is called.
//
// - --os-dir: `import os::probe` resolves in the named tree.
// - No prelude: a file that does not import it reaches `os` only by a full
//   path (`os::probe::os_root_marker()`), which loads the module.
// - The identity: a directory whose module.k pins another name is refused,
//   and the message gives the name the root is registered under.
// - --no-stdlib takes std out of the build and leaves os.
// - A file inside a copy of the library is checked against that copy, with
//   no flag, and reaches its neighbours as `os::...`.
// - A file inside a copy of std brings the os library in the directory
//   beside that copy.
// - Without the flag `os::probe` is not found in the installed os library
//   (R015E); a tree with no os library at all gets an error naming it
//   (os_root_layout.k).

import os::probe

fn main() -> i32 {
    return probe::os_root_marker()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t
// RUN: printf 'fn main() -> i32 {\n    return os::probe::os_root_marker()\n}\n' > %t/bare.k
//
// RUN: %kairo_bin --error-format=basic %s --type-check-only --os-dir=%S/inputs/os_root/lib/os 2>&1 \
// RUN:   | %FileCheck %s --allow-empty --implicit-check-not=error --implicit-check-not=warning
// RUN: %kairo_bin --error-format=basic %s --type-check-only --no-stdlib --os-dir=%S/inputs/os_root/lib/os 2>&1 \
// RUN:   | %FileCheck %s --allow-empty --implicit-check-not=error --implicit-check-not=warning
// RUN: %kairo_bin --error-format=basic %S/inputs/os_root/lib/os/inside.k --type-check-only 2>&1 \
// RUN:   | %FileCheck %s --allow-empty --implicit-check-not=error --implicit-check-not=warning
// RUN: %kairo_bin --error-format=basic %S/inputs/os_root/lib/std/beside.k --type-check-only 2>&1 \
// RUN:   | %FileCheck %s --allow-empty --implicit-check-not=error --implicit-check-not=warning
//
// RUN: %kairo_bin --error-format=basic %t/bare.k --type-check-only --os-dir=%S/inputs/os_root/lib/os 2>&1 \
// RUN:   | %FileCheck %s --allow-empty --implicit-check-not=error --implicit-check-not=warning
//
// RUN: { %kairo_bin --error-format=basic %s --type-check-only --os-dir=%S/inputs/os_root/wrong 2>&1 || true; } \
// RUN:   | %FileCheck %s --check-prefix=WRONG
// WRONG: error [R059E]: '{{.*}}wrong{{.}}module.k' pins `module os`, but this directory is registered as library 'kairo::os', and the registration wins; make the pin `module kairo::os` or remove it
//
// RUN: { %kairo_bin --error-format=basic %s --type-check-only 2>&1 || true; } \
// RUN:   | %FileCheck %s --check-prefix=NOFLAG --implicit-check-not=warning
// NOFLAG: os_root.k:19:12: error [R015E]: 'probe' is not declared in module 'os'
