// A CRLF source (a Windows checkout) attaches doc comments as its LF copy
// does: `\r\n` is one line break, and only a blank line detaches the comment
// run above it. The checks are those of the LF tests, run on CRLF copies.

// RUN: rm -rf %t.d && python3 %S/../../crlf_copy.py %S/doc_comment_attachment.k %t.d/doc_comment_attachment.k
// RUN: { %kairo %t.d/doc_comment_attachment.k --preserve-comments --syntax-only --print-ast=tree 2>&1 || true; } | %FileCheck %S/doc_comment_attachment.k
// RUN: python3 %S/../../crlf_copy.py %S/../serialize/comments.k %t.d/comments.k
// RUN: { %kairo %t.d/comments.k --syntax-only --preserve-comments --print-ast=tree 2>/dev/null || true; } | %FileCheck %S/../serialize/comments.k
