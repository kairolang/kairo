"""gdb pretty-printers for Kairo programs.

Load with `source <path>/kairo_gdb.py` (kairo-gdb does it). The printers are
one collection, `kairo`: `info pretty-printer` lists them and
`disable pretty-printer global kairo` turns them off.

Shown the Kairo way:
  T?              the value, or null
  [T], [T;]       size and elements
  {K: V}, {T}     size and entries, in insertion order
  string          the text
  (A, B)          ("a", 1)
  ADT enums       only the active variant: Shape::Rect { w: 3, h: 4 }
Static and other members named __kairo* are hidden; `print/r` shows raw memory.

`step` does not stop in the builtin library or in backend helpers
(`info skip` lists the rules).
"""

import os
import sys

import gdb
import gdb.printing

# kairo_types.py sits beside this file; `source` does not put its directory on sys.path
_HERE = os.path.dirname(os.path.abspath(__file__))
if _HERE not in sys.path:
    sys.path.insert(0, _HERE)

import kairo_types as kt  # noqa: E402

_TAG_NAMES = ("tag", "__kairo_tag")
_BOX_NAMES = ("Value", "__kairo_Value")
_INLINE_FIELDS = 8


# ---------------------------------------------------------------------------
# type helpers
# ---------------------------------------------------------------------------

def _strip(t):
    return t.strip_typedefs().unqualified()


def _name(t):
    s = _strip(t)
    return s.tag or s.name or ""


def _is_record(t):
    return _strip(t).code in (gdb.TYPE_CODE_STRUCT,)


def _data_fields(t):
    return [f for f in _strip(t).fields() if not getattr(f, "is_base_class", False)
            and hasattr(f, "bitpos")]


def _field(v, *names):
    for f in _data_fields(v.type):
        if f.name in names:
            return v[f]
    return None


def _union_of(v):
    for f in _data_fields(v.type):
        if _strip(f.type).code == gdb.TYPE_CODE_UNION:
            return v[f]
    return None


def _union_field_type(t):
    for f in _data_fields(t):
        if _strip(f.type).code == gdb.TYPE_CODE_UNION:
            return f.type
    return None


def _enum_values(t):
    # a C++ scoped enum's enumerators come back qualified (`N::Tag::Value`)
    return {kt.last_component(f.name): f.enumval for f in _strip(t).fields()}


def _is_enum(t):
    return _strip(t).code == gdb.TYPE_CODE_ENUM


# ---------------------------------------------------------------------------
# ADT enums (same two encodings kairo_lldb.py reads)
# ---------------------------------------------------------------------------

def _adt_tag_type(t):
    for f in _data_fields(t):
        if f.name in _TAG_NAMES and _is_enum(f.type):
            return f.type
    ut = _union_field_type(t)
    if ut is None:
        return None
    for arm in _data_fields(ut):
        if _is_record(arm.type):
            for f in _data_fields(arm.type):
                if f.name in _TAG_NAMES and _is_enum(f.type):
                    return f.type
    return None


_niche_cache = {}


def _niche_arm(t):
    """(variant values, arm field names) of a tagless ADT record, or None.

    A niche-filled record holds its one payload arm and no tag (a `bool` one
    also a byte over it); the variants are named by the `{tag}` enum."""
    s = _strip(t)
    if s.code != gdb.TYPE_CODE_STRUCT:
        return None
    key = (_name(s), s.sizeof)
    if key not in _niche_cache:
        hit = None
        fields = _data_fields(s)
        path = []
        if len(fields) == 1 and _strip(fields[0].type).code == gdb.TYPE_CODE_UNION:
            path = [fields[0]]  # anonymous: reached by field, not by name
            fields = [f for f in _data_fields(fields[0].type) if f.name != "__kairo_null_byte"]
        if len(fields) == 1 and _strip(fields[0].type).code == gdb.TYPE_CODE_STRUCT:
            for suffix in ("::{tag}", "::__kairo_Tag"):
                name = _name(s) + suffix
                sym = (gdb.lookup_static_symbol(name, gdb.SYMBOL_STRUCT_DOMAIN)
                       or gdb.lookup_global_symbol(name, gdb.SYMBOL_STRUCT_DOMAIN))
                if sym is not None:
                    values = _enum_values(sym.type)
                    if kt.variant_name(fields[0].name or "") in values:
                        hit = (values, path + [fields[0]])
                    break
        _niche_cache[key] = hit
    return _niche_cache[key]


def _niche_index(v):
    """k when v holds the k-th pattern its type has no value for (the ones
    `__builtin_niche_of` counts, see kairo_lldb.py), else None."""
    s = _strip(v.type)
    if s.code == gdb.TYPE_CODE_PTR:
        return 0 if int(v) == 0 else None
    if s.code == gdb.TYPE_CODE_BOOL:
        return int(v) - 2 if int(v) > 1 else None
    if s.code == gdb.TYPE_CODE_ENUM:
        values = _enum_values(s).values()
        return int(v) - len(values) if int(v) not in values else None
    if s.code != gdb.TYPE_CODE_STRUCT:
        return None
    niche = _niche_arm(s)
    if niche is not None:
        values, path = niche
        for f in path:
            v = v[f]
        inner = _niche_index(v[_data_fields(v.type)[0]])
        dataless = len(values) - 1
        return inner - dataless if inner is not None and inner >= dataless else None
    tag = _field(v, *_TAG_NAMES)
    if tag is None and _union_of(v) is not None:
        holder = _field(_union_of(v), "__kairo_t", "t")
        tag = _field(holder, *_TAG_NAMES) if holder is not None else None
    if tag is not None:
        values = _enum_values(tag.type)
        return int(tag) - len(values) if int(tag) >= len(values) else None
    fields = _data_fields(s)
    if fields and not fields[0].is_base_class:
        return _niche_index(v[fields[0]])
    return None


_adt_cache = {}


def _is_adt_type(t):
    s = _strip(t)
    if s.code != gdb.TYPE_CODE_STRUCT:
        return False
    key = (_name(s), s.sizeof)
    hit = _adt_cache.get(key)
    if hit is None:
        hit = False
        if kt.classify(_name(s))[0] is None:
            tag = _adt_tag_type(s)
            ut = _union_field_type(s)
            if tag is not None and ut is not None:
                names = _enum_values(tag)
                arms = [kt.variant_name(f.name or "") for f in _data_fields(ut)]
                hit = bool(names) and all(a in names or a == "t" for a in arms)
            hit = hit or _niche_arm(s) is not None
        _adt_cache[key] = hit
    return hit


def _adt_active(v):
    niche = _niche_arm(v.type)
    if niche is not None:
        values, path = niche
        arm = v
        for f in path:
            arm = arm[f]
        k = _niche_index(arm[_data_fields(arm.type)[0]])
        payload = kt.variant_name(path[-1].name)
        if k is None:
            return payload, arm
        dataless = [n for n in sorted(values, key=values.get) if n != payload]
        return (dataless[k], None) if 0 <= k < len(dataless) else (None, None)
    u = _union_of(v)
    if u is None:
        return None, None
    tag = _field(v, *_TAG_NAMES)
    if tag is None:
        holder = _field(u, "__kairo_t", "t")
        if holder is not None:
            tag = _field(holder, *_TAG_NAMES)
    if tag is None:
        return None, None
    tv = int(tag)
    name = next((n for n, val in _enum_values(tag.type).items() if val == tv), None)
    if name is None:
        return None, None
    return name, _field(u, name, "__kairo_" + name)


def _arm_fields(arm):
    if arm is None:
        return []
    return [(f.name, arm[f]) for f in _data_fields(arm.type) if f.name not in _TAG_NAMES]


class AdtPrinter:
    def __init__(self, val):
        self.val = val

    def to_string(self):
        name, arm = _adt_active(self.val)
        owner = kt.last_component(_name(self.val.type))
        if name is None:
            return owner + "::<invalid tag>"
        head = "%s::%s" % (owner, name)
        fields = _arm_fields(arm)
        if not fields:
            return head
        if all(kt.tuple_field_index(n or "") is not None for n, _ in fields):
            return head + "(" + ", ".join(_brief(v) for _, v in fields) + ")"
        return head + " { " + ", ".join("%s: %s" % (n, _brief(v)) for n, v in fields) + " }"


# ---------------------------------------------------------------------------
# T?
# ---------------------------------------------------------------------------

def _nullable_payload(v):
    box = _field(v, *_BOX_NAMES)
    if box is None:
        u = _union_of(v)
        box = _field(u, *_BOX_NAMES) if u is not None else None
    payload = _field(box, "v") if box is not None else None
    if payload is None:
        return None
    tag = _field(v, *_TAG_NAMES)
    if tag is not None:
        vals = _enum_values(tag.type)
        return payload if "Value" in vals and int(tag) == vals["Value"] else None
    return None if _niche_index(payload) == 0 else payload


def _is_nullable_type(t):
    s = _strip(t)
    if kt.classify(_name(s))[0] != kt.NULLABLE:
        return False
    names = {f.name for f in _data_fields(s)}
    if names & set(_BOX_NAMES):
        return True
    ut = _union_field_type(s)
    return ut is not None and bool({f.name for f in _data_fields(ut)} & set(_BOX_NAMES))


class NullablePrinter:
    def __init__(self, val):
        self.val = val

    def to_string(self):
        p = _nullable_payload(self.val)
        if p is None:
            return "null"
        # a record goes back to gdb, which prints it through its own printer; gdb
        # prints nothing for a pointer value returned here, so scalars go as text
        return p if _strip(p.type).code in (gdb.TYPE_CODE_STRUCT, gdb.TYPE_CODE_UNION) else str(p)


# ---------------------------------------------------------------------------
# containers
# ---------------------------------------------------------------------------

def _pointer(v):
    """The address and pointee type held by a pointer or nullable pointer field."""
    if v is None:
        return 0, None
    s = _strip(v.type)
    if s.code == gdb.TYPE_CODE_PTR:
        return int(v), s.target()
    box = _field(v, *_BOX_NAMES)
    if box is None:
        u = _union_of(v)
        box = _field(u, *_BOX_NAMES) if u is not None else None
    inner = _field(box, "v") if box is not None else None
    if inner is None or _strip(inner.type).code != gdb.TYPE_CODE_PTR:
        return 0, None
    return int(inner), _strip(inner.type).target()


def _count(v):
    ln = _field(v, "len")
    return int(ln) if ln is not None else 0


def _size_text(n):
    return "size=%d" % n if n <= kt.SANE_COUNT else "<invalid size %d>" % n


class SeqPrinter:
    def __init__(self, val):
        self.val = val

    def to_string(self):
        return _size_text(_count(self.val))

    def display_hint(self):
        return "array"

    def children(self):
        n = _count(self.val)
        addr, elem = _pointer(_field(self.val, "buf", "ptr"))
        if elem is None or not addr or n > kt.SANE_COUNT:
            return
        p = gdb.Value(addr).cast(elem.pointer())
        for i in range(n):
            yield "[%d]" % i, p[i]


def _lookup_type(names):
    for n in names:
        for spelled in (n, "struct " + n, "class " + n):
            try:
                return gdb.lookup_type(spelled)
            except gdb.error:
                pass
    return None


def _table_entry_type(t, kind):
    s = _strip(t)
    _, args = kt.classify(_name(s))
    if kind == kt.SET:
        try:
            return s.template_argument(0)
        except (RuntimeError, gdb.error):
            return _lookup_type(args or [])
    if args and len(args) == 2:
        et = _lookup_type(kt.map_entry_names(args[0], args[1]))
        if et is not None:
            return et
    return None


class TablePrinter:
    def __init__(self, val, kind):
        self.val = val
        self.kind = kind

    def _table(self):
        return _field(self.val, "t")

    def to_string(self):
        tbl = self._table()
        return _size_text(_count(tbl)) if tbl is not None else None

    def display_hint(self):
        return "map" if self.kind == kt.MAP else "array"

    def children(self):
        tbl = self._table()
        if tbl is None:
            return
        n = _count(tbl)
        block, _ = _pointer(_field(tbl, "block"))
        et = _table_entry_type(self.val.type, self.kind)
        if et is None or n > kt.SANE_COUNT:
            return
        ws = _ptr_size()
        inferior = gdb.selected_inferior()

        def word(a):
            mem = inferior.read_memory(a, ws)
            return int.from_bytes(bytes(mem), sys.byteorder)

        try:
            addrs = kt.table_entries(block, n, et.sizeof, ws, word) or []
        except gdb.MemoryError:
            return
        ptr = et.pointer()
        for i, a in enumerate(addrs):
            e = gdb.Value(a).cast(ptr).dereference()
            if self.kind == kt.SET:
                yield "[%d]" % i, e
            else:
                yield "[%d]" % (2 * i), e["key"]
                yield "[%d]" % (2 * i + 1), e["value"]


def _ptr_size():
    return gdb.lookup_type("void").pointer().sizeof


class StringPrinter:
    def __init__(self, val):
        self.val = val

    def to_string(self):
        meta = _field(self.val, "meta")
        p = _field(self.val, "p")
        if meta is None or p is None:
            return None
        m = kt.string_meta(int(meta))
        if m is None:
            return "<invalid string>"
        n, _ = m
        addr, _ = _pointer(_field(p, "ro", "rw") or p)
        if not addr:
            return "<invalid string>"
        if n == 0:
            return '""'
        want = min(n, kt.STRING_SUMMARY_BYTES)
        try:
            data = bytes(gdb.selected_inferior().read_memory(addr, want))
        except gdb.MemoryError:
            return "<unreadable string>"
        return kt.quote_string(data, truncated=n > want)


class TuplePrinter:
    def __init__(self, val):
        self.val = val

    def to_string(self):
        parts = [_brief(self.val[f]) for f in _data_fields(self.val.type)
                 if kt.tuple_field_index(f.name or "") is not None]
        return "(" + ", ".join(parts) + ")"


class RecordPrinter:
    """A record minus the backend's __kairo* members, static ones included."""

    def __init__(self, val):
        self.val = val

    def to_string(self):
        return None

    def children(self):
        for f in _strip(self.val.type).fields():
            if f.name and kt.is_internal_member(f.name):
                continue
            try:
                yield (f.name or ""), self.val[f]
            except gdb.error:
                continue  # a static member with no storage


_hidden_cache = {}


def _has_internal_members(t):
    s = _strip(t)
    key = (_name(s), s.sizeof)
    hit = _hidden_cache.get(key)
    if hit is None:
        hit = any(f.name and kt.is_internal_member(f.name) for f in s.fields())
        _hidden_cache[key] = hit
    return hit


def _brief(v, depth=1):
    """A value as one line, through the printers."""
    try:
        pp = gdb.default_visualizer(v)
        if pp is not None and not hasattr(pp, "children"):
            s = pp.to_string()
            return s if isinstance(s, str) else _brief(s, depth)
        s = _strip(v.type)
        if s.code == gdb.TYPE_CODE_STRUCT and pp is None:
            fs = [f for f in _data_fields(s) if not kt.is_internal_member(f.name or "")]
            if depth <= 0 or len(fs) > _INLINE_FIELDS:
                return "{...}"
            return "{ " + ", ".join("%s: %s" % (f.name, _brief(v[f], depth - 1)) for f in fs) + " }"
        return str(v)
    except gdb.error as e:
        return "<%s>" % e


# ---------------------------------------------------------------------------
# lookup and registration
# ---------------------------------------------------------------------------

class KairoPrinters(gdb.printing.PrettyPrinter):
    def __init__(self):
        super().__init__("kairo", [])

    def __call__(self, val):
        if not self.enabled:
            return None
        t = val.type
        s = _strip(t)
        if s.code != gdb.TYPE_CODE_STRUCT:
            return None
        kind, _ = kt.classify(_name(s))
        if kind == kt.NULLABLE:
            return NullablePrinter(val) if _is_nullable_type(s) else None
        if kind == kt.STRING:
            return StringPrinter(val) if {f.name for f in _data_fields(s)} >= {"p", "meta"} else None
        if kind in (kt.VECTOR, kt.SLICE):
            return SeqPrinter(val)
        if kind in (kt.MAP, kt.SET):
            return TablePrinter(val, kind)
        if kind == kt.TUPLE:
            return TuplePrinter(val)
        if kind is not None:
            return None
        if _is_adt_type(s):
            return AdtPrinter(val)
        if _has_internal_members(s):
            return RecordPrinter(val)
        return None


def _quiet(cmd):
    try:
        gdb.execute(cmd, to_string=True)
    except gdb.error:
        pass


def register():
    gdb.printing.register_pretty_printer(None, KairoPrinters(), replace=True)
    for g in kt.BUILTIN_FILE_GLOBS:
        _quiet("skip -gfi %s" % g)
    _quiet("skip -rfu ^(%s)" % kt.STEP_AVOID_FUNCTIONS)


register()
