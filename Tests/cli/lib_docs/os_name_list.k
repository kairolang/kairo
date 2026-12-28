// An os family page names `api.txt` only when the family has one.
// This file is its own input library, under the name of an area of an os family

/// A thing
pub const THING: u8 = 1

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/Lib/os/with %t.d/Lib/os/without
// RUN: cp %s %t.d/Lib/os/with/area.k && cp %s %t.d/Lib/os/without/area.k && touch %t.d/Lib/os/with/api.txt
// RUN: python3 %S/../../../Scripts/gen_lib_docs.py --lib %t.d/Lib --docs %t.d/docs
// RUN: %FileCheck %s --check-prefix=WITH < %t.d/docs/library/os/with.mdx
// RUN: %FileCheck %s --implicit-check-not=api.txt < %t.d/docs/library/os/without.mdx
// WITH: listed in `Lib/os/with/api.txt`
// WITH: ## Source
// CHECK: ## Areas
