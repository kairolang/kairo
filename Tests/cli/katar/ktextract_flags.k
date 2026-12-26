// ktextract answers --help and --version and exits 0; any other use but an
// archive and a folder prints the usage and exits 1.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: mkdir -p %t.d
// RUN: %kairo %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract
// RUN: { %t.d/ktextract --help; echo "exit $?"; %t.d/ktextract -h; echo "exit $?"; } | %FileCheck %s --check-prefix=HELP
// HELP: usage: ktextract <archive_file> <output_folder>
// HELP: exit: 0 ok, 1 error
// HELP-NEXT: exit 0
// HELP: usage: ktextract
// HELP: exit 0
// RUN: { %t.d/ktextract --version; echo "exit $?"; } | %FileCheck %s --check-prefix=VERSION
// VERSION: {{^[a-z]}}
// VERSION-NOT: usage
// VERSION: exit 0
// RUN: { %t.d/ktextract 2>&1; echo "exit $?"; %t.d/ktextract one 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=BAD
// BAD: usage: ktextract
// BAD: exit 1
// BAD: usage: ktextract
// BAD: exit 1

// messages go to stderr
// RUN: { %t.d/ktextract 2>/dev/null; %t.d/ktextract %t.d/none %t.d/out 2>/dev/null; echo end; } | %FileCheck %s --check-prefix=QUIET
// RUN: { %t.d/ktextract %t.d/none %t.d/out 2>&1 >/dev/null; echo "exit $?"; } | %FileCheck %s --check-prefix=NONE
// QUIET-NOT: {{.}}
// QUIET: {{^}}end
// NONE: Error: cannot open '{{.*}}none'
// NONE-NEXT: exit 1
