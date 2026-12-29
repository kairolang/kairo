# Archive format (KaTAR)

Document identifier: KS-BLD-0001  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: KTAR  
Status: implemented (kairo 0.3.5).

## 2 Scope

### 2.1 Contents of an archive

The KaTAR format (`.ktar`) packs a directory tree into one file. The file holds the contents of the files first, then a table of paths and byte ranges, then a trailer that locates the table. The format does not store directories. The `/` separators in the paths imply them.

The format has no magic number and no version field, and it does not compress.

## 3 Requirements

### 3.1 Layout

#### 3.1.1 Order of the parts and encoding of numbers

KTAR-1 An archive has three parts, in this order and form:

```text
[data]     for each file: its bytes, then one '\n'
[table]    for each file: <namelen>'\n' <name> <offset>'\n' <length>'\n'
[trailer]  <entry_count>'\n' <table_offset>'\n'
```


KTAR-2 Every number is unsigned decimal ASCII and ends with a newline.

#### 3.1.2 Data section

KTAR-3 The data section starts at byte 0.

KTAR-4 The data section holds the bytes of each regular file as they are, followed by one `\n` separator.

KTAR-5 No table entry counts the separator that follows the bytes of a file.

KTAR-6 The data section ends at `table_offset`, which equals the sum of the lengths of the files plus 1 byte for each file.

#### 3.1.3 Table

KTAR-7 The table has one entry for each file, in the order in which the writer meets the files.

KTAR-8 Each entry holds the fields that table 2 lists in 3.1.3.

TABLE 2. Fields of a table entry

| Field | Value | Encoding |
|---|---|---|
| `namelen` | the byte length of `name` | decimal, then `\n` |
| `name` | the path of the file | `namelen` bytes of UTF-8, with no terminator |
| `offset` | the byte offset of the first byte of the file | decimal, then `\n` |
| `length` | the byte length of the contents of the file | decimal, then `\n` |

KTAR-9 The field `offset` counts from the start of the archive.

KTAR-10 The field `name` is the path of the file relative to the input folder, with `/` separators, in UTF-8.

KTAR-11 The length of a name stands before the name, so a name can contain `\n`.

#### 3.1.4 Trailer

KTAR-12 The trailer holds `entry_count` and then `table_offset`, each as a decimal line.

KTAR-13 The trailer has no fixed size, because both values are text of variable width.

KTAR-14 The reader finds the trailer by a scan back from the end of the file.

### 3.2 Reading

#### 3.2.1 Steps of reading

KTAR-15 The reader reads an archive in these steps:

a. Scan backwards from the last byte for the third `\n`. The trailer starts after it.

b. Parse `entry_count` and `table_offset`.

c. Seek to `table_offset`.

d. Parse exactly `entry_count` entries, as KTAR-16 states.

e. Check every name (see 3.2.2).

f. For each entry, do these two steps:

(1) Create the parent directories of `<output_folder>/<name>`.

(2) Copy `length` bytes from `offset`.


The last two newlines end the two lines of the trailer. The third newline ends the last entry of the table, or the last separator of the data section.

KTAR-16 The reader parses an entry in this order: the `namelen` line, `namelen` raw bytes, the `offset` line, the `length` line.

KTAR-17 A trailer or a table that does not parse is an error.

#### 3.2.2 Names

An archive is untrusted input, and the reader joins its names to the output folder.

KTAR-18 The reader takes both `/` and `\` as separators when it checks a name. When it writes a file, `\` separates only on Windows.

RATIONALE: The host that reads an archive can have a different separator from the host that wrote it.

KTAR-19 The reader refuses a name when at least one of these holds:

a. The name is empty.

b. The name contains a NUL byte.

c. The name starts with a separator, which covers absolute paths and network paths.

d. The name contains a colon, which covers drive letters and alternate data streams.

e. The name has an empty component.

f. The name has a `..` component.

g. A component other than `.` ends in a dot or a space.

h. A component is a device name that Windows reserves, with or without an extension, such as `CON` or `NUL.txt`.


KTAR-20 The reader never rewrites a name that it refuses.

KTAR-21 The reader checks every name before it writes anything, so it refuses the whole archive when it refuses one name.

KTAR-22 Before the reader creates each file, it also resolves the destination of the file on the file system.

KTAR-23 The reader refuses a destination that leaves the output folder or passes through a symbolic link.

KTAR-29 The reader refuses an archive that was cut, extended or written with a wrong offset, length or count, before it writes anything.

### 3.3 Writing

KTAR-24 The writer walks the input folder and archives every entry that is a regular file.

KTAR-25 The writer follows a symbolic link to a regular file and stores it as a file.

KTAR-26 The writer does not store directories, empty ones included, or special files.

KTAR-27 The entries stand in the order in which the file system of the host lists them.

The archive of one tree is therefore not reproducible byte for byte across machines.

### 3.4 Limitations

KTAR-28 The format stores no file metadata, such as permissions and timestamps.
