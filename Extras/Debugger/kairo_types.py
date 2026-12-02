"""Debugger-neutral knowledge of Kairo values, shared by kairo_lldb.py and kairo_gdb.py.

Nothing here imports lldb or gdb: callers pass plain ints and bytes, so one copy
of the name rules and the builtin library's layouts serves both front ends.

Type names come in two spellings and both are recognised:
  Kairo:  i32?  [i32]  [i32;]  [i32; 3]  {string: i32}  {i32}  (string, i32)  string
  C++:    builtin::Null<int>, builtin::containers::vector::Vector<int>, ... (debug
          info from compilers that spell types the backend's way)
"""

# Kinds classify() returns.
NULLABLE = "nullable"
VECTOR = "vector"
SLICE = "slice"
ARRAY = "array"
MAP = "map"
SET = "set"
STRING = "string"
TUPLE = "tuple"

_OPEN = {"(": ")", "[": "]", "{": "}", "<": ">"}
_CLOSE = {")", "]", "}", ">"}


def split_top(s, sep):
    """Splits s at every top-level occurrence of sep (outside (), [], {}, <>).
    Returns None when the brackets do not balance. `->` is not a bracket."""
    parts, depth, start, i = [], 0, 0, 0
    n, k = len(s), len(sep)
    while i < n:
        c = s[i]
        if depth == 0 and s.startswith(sep, i):
            parts.append(s[start:i].strip())
            i += k
            start = i
            continue
        if c == "-" and s.startswith("->", i):
            i += 2
            continue
        if c in _OPEN:
            depth += 1
        elif c in _CLOSE:
            depth -= 1
            if depth < 0:
                return None
        i += 1
    if depth != 0:
        return None
    parts.append(s[start:].strip())
    return parts


def _enclosed(s, open_c, close_c):
    """The text inside s when s is exactly one open_c ... close_c group, else None."""
    if len(s) < 2 or s[0] != open_c or s[-1] != close_c:
        return None
    inner = s[1:-1]
    # the outer pair must match each other, not `(a) -> (b)`
    if split_top(inner, ",") is None:
        return None
    return inner


def _template_args(name, prefix):
    """The top-level arguments of `prefix<...>`, or None."""
    if not name.startswith(prefix + "<") or not name.endswith(">"):
        return None
    return split_top(name[len(prefix) + 1:-1], ",")


_CXX_PREFIX = "builtin::"
_CXX_KINDS = (
    ("builtin::Null", NULLABLE),
    ("builtin::containers::vector::Vector", VECTOR),
    ("builtin::containers::slice::Slice", SLICE),
    ("builtin::containers::hash_map::HashMap", MAP),
    ("builtin::containers::hash_set::HashSet", SET),
)


def strip_qualifiers(name):
    for q in ("const ", "volatile "):
        while name.startswith(q):
            name = name[len(q):]
    return name.strip()


def classify(name):
    """(kind, args) for a builtin type name, or (None, None).

    args are the spelled argument types where the name carries them:
    NULLABLE [T], VECTOR / SLICE [T], ARRAY [T, N], MAP [K, V], SET [T],
    TUPLE [T0, T1, ...], STRING []. The caller still checks the layout:
    a name alone never decides how memory is read."""
    if not name:
        return None, None
    name = strip_qualifiers(name)
    if name in ("string", "builtin::string::string"):
        return STRING, []
    if name.startswith(_CXX_PREFIX):
        for prefix, kind in _CXX_KINDS:
            args = _template_args(name, prefix)
            if args is not None:
                return kind, args
        if name.startswith("builtin::Tuple"):
            head = name.split("<", 1)[0]
            if head[len("builtin::Tuple"):].isdigit():
                args = _template_args(name, head)
                if args is not None:
                    return TUPLE, args
        return None, None
    # A fn type's result may end in `?`: `fn(i32) -> i32?` is not a nullable.
    if name.endswith("?") and split_top(name, "->") == [name]:
        inner = name[:-1].strip()
        if inner and split_top(inner, ",") == [inner]:
            return NULLABLE, [inner]
        return None, None
    inner = _enclosed(name, "[", "]")
    if inner is not None:
        parts = split_top(inner, ";")
        if parts is None or len(parts) > 2:
            return None, None
        if len(parts) == 1:
            return VECTOR, [parts[0]]
        if parts[1] == "":
            return SLICE, [parts[0]]
        if parts[1].isdigit():
            return ARRAY, [parts[0], parts[1]]
        return None, None
    inner = _enclosed(name, "{", "}")
    if inner is not None:
        kv = split_top(inner, ":")
        # `::` inside a key type (`{m::Key: i32}`) splits too; rejoin the path pieces
        if kv is not None and len(kv) > 2:
            kv = _rejoin_paths(kv)
        if kv is not None and len(kv) == 2 and kv[0] and kv[1]:
            return MAP, kv
        if kv is not None and len(kv) == 1 and kv[0]:
            return SET, kv
        return None, None
    inner = _enclosed(name, "(", ")")
    if inner is not None:
        parts = split_top(inner, ",")
        if parts and len(parts) >= 2 and all(parts):
            return TUPLE, parts
    return None, None


def _rejoin_paths(pieces):
    """split_top(x, ":") also cuts `a::b` into 'a', '', 'b'; glue those back."""
    out = []
    i = 0
    while i < len(pieces):
        cur = pieces[i]
        while i + 2 < len(pieces) and pieces[i + 1] == "":
            cur = cur + "::" + pieces[i + 2]
            i += 2
        out.append(cur)
        i += 1
    return out


def last_component(name):
    """`d::Shape` -> `Shape`, `m::Pair<a::B, i32>` -> `Pair<a::B, i32>`."""
    parts = split_top(name, "::")
    if not parts:
        return name
    return parts[-1]


def variant_name(member):
    """The Kairo name of an ADT arm member: `Rect`, or `__kairo_Rect` in debug info that keeps the backend names."""
    if member.startswith("__kairo_"):
        return member[len("__kairo_"):]
    return member


def is_internal_member(name):
    """Members a Kairo program never names: the backend's helpers and flags."""
    return name.startswith("__kairo")


def tuple_field_index(name):
    """`_0` / `0` -> 0; anything else None."""
    s = name[1:] if name.startswith("_") else name
    return int(s) if s.isdigit() else None


# ---------------------------------------------------------------------------
# stepping
# ---------------------------------------------------------------------------

# Functions `step` walks past, as one extended regex without anchors or outer
# group (the front ends add those). No backslashes: gdb's command line eats
# them, so brackets stand in for escapes. Builtin library members are `[i32]::push`,
# `{K: V}::insert`, `string::...`, `i32?::...`; debug info with backend names spells them
# `builtin::...` and the backend's helpers `__kairo_*`.
STEP_AVOID_FUNCTIONS = "builtin::|__kairo_|string::|[[]|[{]|[^(]*[?]::|.*::__kairo_"

# Source files `step` walks past, as globs a `*` of which stops at `/`: the
# builtin library, at any depth the tree uses.
BUILTIN_FILE_GLOBS = ["*/%s/builtin/%s" % (lib, "/".join(["*"] * depth))
                      for lib in ("lib", "Lib") for depth in (1, 2, 3)]


# ---------------------------------------------------------------------------
# base types
# ---------------------------------------------------------------------------

# Scalar types lldb shows by its own builtin names whatever DW_AT_name says; its
# front end renames them in frames whose source is a .k file. Integers are named
# by size and signedness (`long` is 64 bits on LP64 and 32 on LLP64); usize and
# isize are the same type as u64 / i64 and show as those.
INTEGER_TYPES = [
    "signed char", "unsigned char", "short", "unsigned short", "int", "unsigned int",
    "long", "unsigned long", "long long", "unsigned long long", "__int128", "unsigned __int128",
]
OTHER_SCALARS = {"float": "f32", "double": "f64", "bool": "bool", "char32_t": "char"}
# One-byte integers lldb prints as characters; a Kairo frame shows the number.
BYTE_TYPES = ["signed char", "unsigned char"]


def scalar_name(c_name, size, signed):
    """The Kairo spelling of the scalar type `c_name` of `size` bytes, or None."""
    if c_name in INTEGER_TYPES:
        return ("i%d" if signed else "u%d") % (size * 8)
    return OTHER_SCALARS.get(c_name)


# ---------------------------------------------------------------------------
# string
# ---------------------------------------------------------------------------
#
# Lib/builtin/string.k: two words, `p` (the bytes) and `meta`:
#   bits 0..1 state: 0 view, 1 literal, 3 heap (2 never occurs)
#   bit 2     every byte is ASCII
#   bits 3..  length in bytes
# The bytes are valid UTF-8 and need not end in NUL (a view does not).

STRING_STATE_MASK = 3
STRING_LEN_SHIFT = 3
STRING_STATES = {0: "view", 1: "literal", 3: "heap"}

# How many bytes a summary reads; longer strings end in `...`.
STRING_SUMMARY_BYTES = 1024
# A length past this is an uninitialised or freed string, not a real one.
STRING_SANE_LEN = 1 << 40


def string_meta(meta):
    """(length, state name) of a string's meta word, or None if it cannot be a string."""
    st = meta & STRING_STATE_MASK
    if st not in STRING_STATES:
        return None
    n = meta >> STRING_LEN_SHIFT
    if n > STRING_SANE_LEN:
        return None
    return n, STRING_STATES[st]


def quote_string(data, truncated=False):
    """A Kairo string literal for the UTF-8 bytes `data`."""
    text = data.decode("utf-8", errors="replace")
    out = ['"']
    for ch in text:
        out.append(_escape(ch, '"'))
    out.append('"')
    if truncated:
        out.append("...")
    return "".join(out)


def quote_char(cp):
    """A Kairo char literal for the code point cp."""
    if cp < 0 or cp > 0x10FFFF:
        return "'\\u{%x}'" % (cp & 0xFFFFFFFF)
    return "'" + _escape(chr(cp), "'") + "'"


_ESCAPES = {"\n": "\\n", "\t": "\\t", "\r": "\\r", "\0": "\\0", "\\": "\\\\"}


def _escape(ch, quote):
    if ch == quote:
        return "\\" + ch
    if ch in _ESCAPES:
        return _ESCAPES[ch]
    o = ord(ch)
    if o < 0x20 or o == 0x7F:
        return "\\x%02x" % o
    return ch


# ---------------------------------------------------------------------------
# hash table (Lib/builtin/containers/raw_table.k)
# ---------------------------------------------------------------------------
#
# A RawTable is `block` and `len`. The block starts with a header of usize
# words: cap, mask, room, ent (byte offset of entry 0 from the block), then
# seed. Entries are dense and in insertion order: entry i is at
# block + ent + i * sizeof(entry) for i < len. The index buckets between the
# header and the entries are never needed to list a table.

RT_HEADER_CAP = 0
RT_HEADER_MASK = 1
RT_HEADER_ENT = 3
RT_HEADER_WORDS = 5
# Entries a bucket adds to the capacity: cap = RT_LOAD * nbuckets, nbuckets = mask + 1.
RT_LOAD = 8


def table_entries(block, length, entry_size, word_size, read_word):
    """The addresses of a table's live entries, as a range, or None when the
    header breaks its invariants (an uninitialised or freed table).

    read_word(addr) returns the usize at addr (an exception means unreadable)."""
    if not block or entry_size <= 0:
        return None if length else range(0)
    cap = read_word(block + RT_HEADER_CAP * word_size)
    mask = read_word(block + RT_HEADER_MASK * word_size)
    ent = read_word(block + RT_HEADER_ENT * word_size)
    if cap == 0:
        # the shared empty block: a zero header
        return range(0) if length == 0 else None
    if cap != RT_LOAD * (mask + 1) or length > cap or ent < RT_HEADER_WORDS * word_size or ent > (1 << 40):
        return None
    first = block + ent
    return range(first, first + length * entry_size, entry_size)


def map_entry_names(key, value):
    """Names the entry struct of a `{key: value}` may carry in the debug info."""
    return ["MapEntry<%s, %s>" % (key, value),
            "builtin::containers::hash_map::MapEntry<%s, %s>" % (key, value)]


# A vector, slice or table with more elements than this is uninitialised
# memory: a summary says so instead of reading it.
SANE_COUNT = 1 << 32
