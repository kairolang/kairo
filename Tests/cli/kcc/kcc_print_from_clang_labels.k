// --print-from-clang: a clang-only word is not only the C/C++ compiles'. After
// clang-only come the words Kairo's own compiles take as well (kairo-tus), what
// kcc adds to its link for them (link), and the link words its link meets as
// they are (link-met). A line with none of those prints none of the three.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo --print-from-clang -- --target=x86_64-linux-gnu -fPIE -pthread -fsanitize=address -flto -fuse-ld=lld -static-libstdc++ -stdlib=libc++ -fopenmp -ffreestanding -fno-builtin a.cc | %FileCheck %s --check-prefix=REACH
// REACH:      kairo: --target=x86_64-linux-gnu a.cc
// REACH-NEXT: clang-only: -fPIE -pthread -fsanitize=address -flto=full -fuse-ld=lld -static-libstdc++ -stdlib=libc++ -fopenmp -ffreestanding -fno-builtin
// REACH-NEXT: kairo-tus: -fPIE -fsanitize=address -fopenmp -fno-builtin{{$}}
// REACH-NEXT: link: -fsanitize-address --lto=full -l pthread{{$}}
// REACH-NEXT: link-met: -fuse-ld=lld -static-libstdc++ -stdlib=libc++{{$}}

// A word the link cannot honour says why.
// RUN: %kairo --print-from-clang -- -fuse-ld=bfd a.cc | %FileCheck %s --check-prefix=REFUSED
// REFUSED:      clang-only: -fuse-ld=bfd
// REFUSED-NEXT: link: refused: -fuse-ld=bfd: {{.*}}bundled lld

// RUN: %kairo --print-from-clang -- -fno-common a.cc | %FileCheck %s --check-prefix=PLAIN
// PLAIN:      clang-only: -fno-common
// PLAIN-NOT:  {{.}}
