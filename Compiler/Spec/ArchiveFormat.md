# Archive format (KaTAR)

KaTAR (`.ktar`) packs a directory tree into one file: the contents of the files first, then a table of paths and byte ranges, then a trailer that locates the table. Directories are not stored; they are implied by the `/` separators in the paths.

## Reading

An archive is read as follows:

A trailer or a table that does not parse is an error.

### Names

An archive is untrusted input, and its names are joined onto the output folder. Both `/` and `\` are taken as separators, since an archive may be read on a host whose separator differs from the writer's. A name is refused when:

