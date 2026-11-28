// A CRLF source (a Windows checkout) renders as its LF copy does: a source
// line shown under a diagnostic ends before the `\r`, so the caret, the
// label and the fix-it columns are the same. The checks are those of the LF
// tests, run on CRLF copies (the header too: clang's lines are shown).

// RUN: rm -rf %t.d && python3 %S/../../crlf_copy.py %S/pretty_caret_end_of_line.k %t.d/pretty_caret_end_of_line.k
// RUN: { %kairo --error-format=pretty --no-color --type-check-only %t.d/pretty_caret_end_of_line.k 2>&1 || true; } | %FileCheck %S/pretty_caret_end_of_line.k --strict-whitespace
// RUN: python3 %S/../../crlf_copy.py %S/pretty_fixit_columns.k %t.d/pretty_fixit_columns.k
// RUN: { %kairo --error-format=pretty --no-color --type-check-only %t.d/pretty_fixit_columns.k 2>&1 || true; } | %FileCheck %S/pretty_fixit_columns.k --strict-whitespace
// RUN: python3 %S/../../crlf_copy.py %S/pretty_label_other_file.k %t.d/pretty_label_other_file.k
// RUN: python3 %S/../../crlf_copy.py %S/pretty_label_other_file.h %t.d/pretty_label_other_file.h
// RUN: { %kairo --error-format=pretty --no-color --type-check-only %t.d/pretty_label_other_file.k 2>&1 || true; } | %FileCheck %S/pretty_label_other_file.k --strict-whitespace

// FileCheck reads a CRLF line as its LF form, so the checks above cannot see
// a `\r` left in a shown source line: the rendering must hold none.
// RUN: { %kairo --error-format=pretty --no-color --type-check-only %t.d/pretty_caret_end_of_line.k 2>&1 || true; } | python3 -c "import sys; sys.exit(b'\r' in sys.stdin.buffer.read())"
// RUN: { %kairo --error-format=pretty --no-color --type-check-only %t.d/pretty_label_other_file.k 2>&1 || true; } | python3 -c "import sys; sys.exit(b'\r' in sys.stdin.buffer.read())"
