// The constants oracle fails a file whose constant differs from the macro it
// reads, and a file that does not compile fails by name: the combined compile
// of a family's files is only a speedup, the verdicts are the same.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t && mkdir -p %t/os
// RUN: cp -r %S/../../Lib/os/posix %t/os/posix && ln -s %S/../../Lib/os/include %t/os/include
// RUN: python3 %S/../../Scripts/os_gen.py oracle --family posix --target x86_64-linux-musl --libos %t/os --tmp %t/ok --kairo %kairo_bin | %FileCheck %s --check-prefix=OK
// RUN: sed 's/pub eval EPERM: i32 = EPERM!/pub eval EPERM: i32 = EPERM! + 1/' %t/os/posix/errno.k > %t/errno.k && mv %t/errno.k %t/os/posix/errno.k
// RUN: { python3 %S/../../Scripts/os_gen.py oracle --family posix --target x86_64-linux-musl --libos %t/os --tmp %t/value --kairo %kairo_bin || true; } | %FileCheck %s --check-prefix=VALUE
// RUN: echo 'pub eval BROKEN: i32 = (' >> %t/os/posix/errno.k
// RUN: { python3 %S/../../Scripts/os_gen.py oracle --family posix --target x86_64-linux-musl --libos %t/os --tmp %t/syntax --kairo %kairo_bin || true; } | %FileCheck %s --check-prefix=SYNTAX
// OK: oracle posix x86_64-linux-musl: {{[0-9]+}} constants checked, {{[0-9]+}} left out (declared, not folded), 0 files failed
// VALUE: oracle failed on x86_64-linux-musl
// VALUE: static_assert((long long)kairo::os::posix::errno::EPERM == oracle_EPERM
// VALUE: 1 files failed
// SYNTAX: errno.k: kairo failed on x86_64-linux-musl
// SYNTAX: expected expression after '('
// SYNTAX: 1 files failed
