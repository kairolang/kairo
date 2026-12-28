// $KAIRO_BUILD_LTO_CACHE gives the links of a toolchain build a ThinLTO cache
// of their own. Without it, and for a linker with no such words, build.py adds
// nothing.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: env KAIRO_BUILD_LTO_CACHE=/named python3 -B -c "import sys; sys.path.insert(0, '%S/../../..'); import build; [print(o, *build.lto_cache_args(o)) for o in ('linux', 'macos', 'windows')]" | %FileCheck %s --check-prefix=NAMED --match-full-lines
// RUN: env -u KAIRO_BUILD_LTO_CACHE python3 -B -c "import sys; sys.path.insert(0, '%S/../../..'); import build; print('linux', *build.lto_cache_args('linux'))" | %FileCheck %s --check-prefix=UNSET --match-full-lines
// NAMED: linux --ld-flags=--thinlto-cache-dir=/named --ld-flags=--thinlto-cache-policy=cache_size_bytes=8g
// NAMED-NEXT: macos
// NAMED-NEXT: windows
// UNSET: linux
