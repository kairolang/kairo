// An archive's symbol table can leave a member out, as an ar that cannot read
// the member does, or hold offsets that lead nowhere. The handler is found all
// the same, in the members. A member whose size runs past the end of the file
// is the linker's to report.

eval if defined!(__KAIRO_CRASH_HANDLER_SET__) {
    compile_error!("crash handler found")
}

// --- lit wiring -----------------------------------------------------------
// CHECK: "crash handler found"
// NONE-NOT: handler found
// REQUIRES: clang, llvm-ar, llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'void kairo_crash_handler(void) {}' > %t.d/def.c
// RUN: echo 'void other(void) {}' > %t.d/other.c
// RUN: %clang_c --target=x86_64-linux-gnu -c %t.d/def.c -o %t.d/def.o
// RUN: %clang_c --target=x86_64-linux-gnu -c %t.d/other.c -o %t.d/other.o
// The table of part.a names other.o alone: def.o is appended without one.
// RUN: %llvm-ar rcs --format=gnu %t.d/part.a %t.d/other.o
// RUN: %llvm-ar rcS --format=gnu %t.d/rest.a %t.d/def.o
// RUN: tail -c +9 %t.d/rest.a >> %t.d/part.a
// RUN: %nm --print-armap %t.d/part.a | %FileCheck %s --check-prefix=MAP
// MAP: Archive map
// MAP-NEXT: other in other.o
// MAP-NOT: kairo_crash_handler in
// MAP: T kairo_crash_handler
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/part.a --type-check-only 2>&1 || true; } | %FileCheck %s
// The table's first four bytes, at 68, are its count of symbols.
// RUN: %llvm-ar rcs --format=gnu %t.d/def.a %t.d/def.o
// RUN: head -c 68 %t.d/def.a > %t.d/torn.a
// RUN: printf '\377\377\377\377' >> %t.d/torn.a
// RUN: tail -c +73 %t.d/def.a >> %t.d/torn.a
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/torn.a --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: %llvm-ar rcs --format=gnu %t.d/other.a %t.d/other.o
// RUN: head -c 68 %t.d/other.a > %t.d/plain.a
// RUN: printf '\377\377\377\377' >> %t.d/plain.a
// RUN: tail -c +73 %t.d/other.a >> %t.d/plain.a
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/plain.a --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
// RUN: printf '!<arch>\nold.o/          0           0     0     644     9999999999`\n' > %t.d/cut.a
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/cut.a --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
// The length of a name in the member, as its header says, runs past it too.
// RUN: printf '!<arch>\nc.o/            0           0     0     644     0         `\n#1/9000000000   0           0     0     644     9999999999`\n' > %t.d/name.a
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/name.a --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
// RUN: printf '!<thin>\nc.o/            0           0     0     644     0         `\n#1/9000000000   0           0     0     644     9999999999`\n' > %t.d/thin.a
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/thin.a --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
// A thin archive stores the symbol table and the name table in the file.
// RUN: printf '!<thin>\nc.o/            0           0     0     644     792       `\n/               0           0     0     644     9999999999`\n' > %t.d/thin_table.a
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/thin_table.a --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
// RUN: printf '!<thin>\nc.o/            0           0     0     644     792       `\n//              0           0     0     644     9999999999`\n' > %t.d/thin_names.a
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/thin_names.a --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
// RUN: printf '!<thin>\nc.o/            0           0     0     644     792       `\n/SYM64/         0           0     0     644     9999999999`\n' > %t.d/thin_table64.a
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/thin_table64.a --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
