# Archive format (KaTAR)

KaTAR (`.ktar`) packs a directory tree into one file: the contents of the files first, then a table of paths and byte ranges, then a trailer that locates the table. Directories are not stored; they are implied by the `/` separators in the paths.

The format has no magic number and no version field, and it does not compress.

## Layout

```text
[data]     for each file: its bytes, then one '\n'
[table]    for each file: <namelen>'\n' <name> <offset>'\n' <length>'\n'
[trailer]  <entry_count>'\n' <table_offset>'\n'
```

Every number is unsigned decimal ASCII and ends with a newline.

### Data section

The data section starts at byte 0. The bytes of each regular file are written as they are, followed by one `\n` separator that no table entry counts. The data section therefore ends at `table_offset`, which equals the sum of the lengths of the files plus one byte per file.

### Table

The table has one entry per file, in the order in which the writer met them:

| Field | Encoding |
|---|---|
| `namelen` | the byte length of `name` in decimal, then `\n` |
| `name` | `namelen` bytes of UTF-8, with no terminator |
| `offset` | the byte offset of the first byte of the file from the start of the archive, in decimal, then `\n` |
| `length` | the byte length of the contents of the file, in decimal, then `\n` |

`name` is the path of the file relative to the input folder, with `/` separators, in UTF-8. It is prefixed by its length, so a name may contain `\n`.

### Trailer

The trailer is `entry_count` and then `table_offset`, each a decimal line. Both are text of variable width, so the trailer has no fixed size: a reader finds it by scanning back from the end of the file.

## Reading

An archive is read as follows:

1. Scan backwards from the last byte for the third `\n`. The trailer starts after it: the last two newlines end the two lines of the trailer, and the third ends the last entry of the table, or the last separator of the data section.
2. Parse `entry_count` and `table_offset`.
3. Seek to `table_offset` and parse exactly `entry_count` entries: read the `namelen` line, read `namelen` raw bytes, then the `offset` and `length` lines.
4. Check every name ([Names](#names)).
5. For each entry, create the parent directories of `<output_folder>/<name>` and copy `length` bytes from `offset`.

A trailer or a table that does not parse is an error.

### Names

An archive is untrusted input, and its names are joined onto the output folder. Both `/` and `\` are taken as separators, since an archive may be read on a host whose separator differs from the writer's. A name is refused when:

- it is empty;
- it contains a NUL byte;
- it starts with a separator, which covers absolute paths and network paths;
- it starts with a drive letter and a colon;
- it has an empty component;
- it has a `..` component.

A name is refused and never rewritten. Every name is checked before anything is written, so an archive with one unsafe name is refused whole. Before each file is created, its destination is also resolved on the file system and refused if it leaves the output folder or passes through a symbolic link.

## Writing

The writer walks the input folder and archives every entry that is a regular file; a symbolic link to a regular file is followed and stored as a file. Directories, empty ones included, and special files are not stored. The order of the entries is the order in which the file system of the host lists them, so the archive of one tree is not reproducible byte for byte across machines.

## Limitations

No file metadata, such as permissions and timestamps, is stored.
