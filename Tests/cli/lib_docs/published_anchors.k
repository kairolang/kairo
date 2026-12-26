// An anchor that a published release has keeps a target: a declaration that is gone stops the run
// until its row says what to write instead, and then it is a line under "Earlier names".
// This file is its own input library, under the name of a real module page.

/// Stays.
pub fn here() {}

/// Removed after the release.
pub fn gone() {}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/Lib/std && cp %s %t.d/Lib/std/io.k
// RUN: python3 %S/../../../Scripts/gen_lib_docs.py --lib %t.d/Lib --docs %t.d/docs
// RUN: mkdir -p %t.d/docs/versions/0.3.4 && cp -r %t.d/docs/library %t.d/docs/versions/0.3.4/
// RUN: python3 %S/../../../Scripts/gen_lib_docs.py --docs %t.d/docs --record-anchors
// RUN: sed -i.bak '/gone/d;/Removed after/d' %t.d/Lib/std/io.k
// RUN: { python3 %S/../../../Scripts/gen_lib_docs.py --lib %t.d/Lib --docs %t.d/docs 2>&1 || true; } | %FileCheck %s --check-prefix=LOST
// The refused run wrote nothing: the page still has the declaration.
// RUN: grep -q 'fn gone' %t.d/docs/library/std/io.mdx
// RUN: sed -i.bak 's/"name": "gone",/"name": "gone", "use": "Write here().",/' %t.d/docs/scripts/library-anchors.json
// RUN: python3 %S/../../../Scripts/gen_lib_docs.py --lib %t.d/Lib --docs %t.d/docs
// RUN: %FileCheck %s < %t.d/docs/library/std/io.mdx
// LOST: nothing written
// LOST: std/io#gone: `gone` (kairo 0.3.4) has no public declaration
// CHECK: ## Earlier names
// CHECK: <span id="gone" /> `gone`: last in [kairo 0.3.4](/docs/0.3.4/library/std/io/#gone). Write here().
