// gen_grammar_ebnf.py reads the grammar --grammar names, and says where the
// grammar comes from when the file is not there. --check writes nothing.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: { python3 -B %S/../../../Scripts/gen_grammar_ebnf.py --check --grammar %t.d/none.json 2>&1 || true; } | %FileCheck %s --check-prefix=MISSING
// MISSING: kairo-lsp
// MISSING-SAME: --grammar
// RUN: echo '{"rules": {"start": {"type": "STRING", "value": "x"}}}' > %t.d/grammar.json
// RUN: { python3 -B %S/../../../Scripts/gen_grammar_ebnf.py --check --grammar %t.d/grammar.json 2>&1 || true; } | %FileCheck %s --check-prefix=READ
// READ: Grammar.ebnf: OUT OF DATE
