// The clang words that change generated code reach the Kairo code's own
// clang line, not only the C/C++ inputs': the relocation model (-fPIE,
// -fno-pie), sanitizers, OpenMP, -fno-builtin and -fno-builtin-<name>.
// -ffreestanding reaches it as -fno-builtin: no library call is formed, and
// the headers the Kairo code includes keep their hosted half. A clang word
// that changes nothing generated (-Wshadow) stays the C/C++ inputs'. With
// none of them the line names no relocation model and no sanitizer.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-clang-args --target=x86_64-linux-gnu || true; } | %FileCheck %s --check-prefix=DEF --implicit-check-not=-pic-is-pie --implicit-check-not=-fsanitize --implicit-check-not=-fno-builtin
// DEF: -cc1
// RUN: { %kairo %s --print-clang-args --target=x86_64-linux-gnu --cxx-flags=-fsanitize=address || true; } | %FileCheck %s --check-prefix=ASAN
// ASAN: -fsanitize=address
// ASAN-SAME: -fsanitize-address-use-after-scope
// RUN: { %kairo %s --print-clang-args --target=x86_64-linux-gnu --cxx-flags=-fPIE || true; } | %FileCheck %s --check-prefix=PIE
// PIE: -mrelocation-model pic -pic-level 2 -pic-is-pie
// RUN: { %kairo %s --print-clang-args --target=x86_64-linux-gnu --cxx-flags=-fno-pie || true; } | %FileCheck %s --check-prefix=NOPIE --implicit-check-not=-pic-is-pie
// NOPIE: -mrelocation-model static
// RUN: { %kairo %s --print-clang-args --target=x86_64-linux-gnu --cxx-flags=-fopenmp || true; } | %FileCheck %s --check-prefix=OMP
// OMP: -fopenmp
// RUN: { %kairo %s --print-clang-args --target=x86_64-linux-gnu --cxx-flags=-fno-builtin-strlen || true; } | %FileCheck %s --check-prefix=NBS
// NBS: -fno-builtin-strlen
// RUN: { %kairo %s --print-clang-args --target=x86_64-linux-gnu --cxx-flags=-ffreestanding || true; } | %FileCheck %s --check-prefix=FREE --implicit-check-not=-ffreestanding
// FREE: -fno-builtin
// RUN: { %kairo %s --print-clang-args --target=x86_64-linux-gnu --cxx-flags=-Wshadow || true; } | %FileCheck %s --check-prefix=WSH --implicit-check-not=-Wshadow
// WSH: -cc1
