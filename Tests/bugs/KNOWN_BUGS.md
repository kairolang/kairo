# Known defects without a regression test

## 7. `DeclContext.dc_decls` omits the members of a type body

- **Test:** none. The defect is in the tree's internal storage, and the AST dump
  works around it.
- **Symptom:** for a class, struct or union body `dc_decls` holds only nested type
  declarations, `eval` statements and visibility-group wrappers. Fields and methods
  are in the node's `fields` and `methods` lists, and an enum keeps its variants in
  `variants`. A tree walk that reads only `dc_decls` misses those members.
- **Fix direction:** either push every member to `dc_decls` in source order, or keep
  walking `fields`, `methods` and `variants` beside it.
