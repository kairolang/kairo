"""lldb formatters for Kairo programs.

Load with `command script import <path>/kairo_lldb.py` (kairo-lldb does it).
Everything is registered in the type category `kairo`; `type category disable
kairo` turns it off.

Shown the Kairo way:
  T?              the value, or null
  [T], [T;]       size and elements
  {K: V}, {T}     size and entries, in insertion order
  string          the text
  (A, B)          the fields as 0, 1, ...
  ADT enums       only the active variant: Shape::Rect { w: 3, h: 4 }
  scalars         i32, u64, f64, char ... in frames whose source is a .k file
Members named __kairo* are hidden; `frame variable -R` shows raw memory.

`step` does not stop in builtin library members and backend helpers.
"""

import lldb

import kairo_types as kt

CATEGORY = "kairo"

# Below this many children a summary spells every field inline.
_INLINE_FIELDS = 8


# ---------------------------------------------------------------------------
# raw access
# ---------------------------------------------------------------------------

def _raw(v):
    """v without formatters, a reference followed to what it names."""
    if v.IsSynthetic():
        v = v.GetNonSyntheticValue()
    if v.GetType().IsReferenceType():
        v = v.Dereference()
        if v.IsSynthetic():
            v = v.GetNonSyntheticValue()
    return v


def _child(v, *names):
    for n in names:
        c = v.GetChildMemberWithName(n)
        if c.IsValid():
            return c
    return None


def _type_name(t):
    return t.GetUnqualifiedType().GetName() or ""


def _fields(t):
    t = t.GetCanonicalType()
    return [t.GetFieldAtIndex(i) for i in range(t.GetNumberOfFields())]


def _union_field(t):
    for f in _fields(t):
        if f.GetType().GetCanonicalType().GetTypeClass() == lldb.eTypeClassUnion:
            return f
    return None


def _enum_names(t):
    t = t.GetCanonicalType()
    members = t.GetEnumMembers()
    return {members.GetTypeEnumMemberAtIndex(i).GetName(): members.GetTypeEnumMemberAtIndex(i).GetValueAsUnsigned()
            for i in range(members.GetSize())}


def _is_enum(t):
    return t.GetCanonicalType().GetTypeClass() == lldb.eTypeClassEnumeration


def _word(process, addr, size):
    err = lldb.SBError()
    w = process.ReadUnsignedFromMemory(addr, size, err)
    if err.Fail():
        raise MemoryError(addr)
    return w


# ---------------------------------------------------------------------------
# ADT enums: a tag enum and a union of arms
# ---------------------------------------------------------------------------
#
# Two encodings are read:
#   tag at offset 0:   { tag: Tag, union { Circle: {radius}, Rect: {w, h} } }
#   tag in every arm:  { union { __kairo_t: {__kairo_tag}, __kairo_Rect: {__kairo_tag, w, h}, ... } }
# A unit variant (Empty) has no arm.

_TAG_NAMES = ("tag", "__kairo_tag")


def _adt_tag_type(t):
    """The tag enum type of an ADT struct type, or None."""
    for f in _fields(t):
        if f.GetName() in _TAG_NAMES and _is_enum(f.GetType()):
            return f.GetType()
    u = _union_field(t)
    if u is None:
        return None
    for arm in _fields(u.GetType()):
        for f in _fields(arm.GetType()):
            if f.GetName() in _TAG_NAMES and _is_enum(f.GetType()):
                return f.GetType()
    return None


_debugger = None  # set on import: recognizers get a type alone, and the tag enums are found by name
_enums_by_module = {}
_niche_cache = {}


def _tag_enum(name):
    """The `{tag}` enum type of the ADT record `name`, or None. lldb's FindFirstType
    cannot parse the braces, so each module's enums are listed once."""
    dbg = _debugger or lldb.debugger
    for m in dbg.GetSelectedTarget().module_iter():
        key = m.GetUUIDString() or str(m.GetFileSpec())
        table = _enums_by_module.get(key)
        if table is None:
            types = m.GetTypes(lldb.eTypeClassEnumeration)
            table = _enums_by_module[key] = {}
            for i in range(types.GetSize()):
                e = types.GetTypeAtIndex(i)
                n = e.GetName() or ""
                if n.endswith(("::{tag}", "::__kairo_Tag")):
                    table[n] = e
        for suffix in ("::{tag}", "::__kairo_Tag"):
            if name + suffix in table:
                return table[name + suffix]
    return None


def _niche_arm(t):
    """(variant values, child index path to the arm) of a tagless ADT record, or None.

    A niche-filled record holds its one payload arm and no tag (a `bool` one
    also a byte over it); the variants are named by the `{tag}` enum."""
    t = t.GetCanonicalType()
    if t.GetTypeClass() not in (lldb.eTypeClassStruct, lldb.eTypeClassClass):
        return None
    key = (t.GetName(), t.GetByteSize())
    if key not in _niche_cache:
        hit = None
        fields = list(enumerate(_fields(t)))
        path = []
        if len(fields) == 1 and fields[0][1].GetType().GetCanonicalType().GetTypeClass() == lldb.eTypeClassUnion:
            path = [fields[0][0]]
            fields = [(i, f) for i, f in enumerate(_fields(fields[0][1].GetType()))
                      if f.GetName() != "__kairo_null_byte"]
        if len(fields) == 1 and fields[0][1].GetType().GetCanonicalType().GetTypeClass() == lldb.eTypeClassStruct:
            tag = _tag_enum(_type_name(t))
            if tag is not None:
                values = {n.rsplit("::", 1)[-1]: v for n, v in _enum_names(tag).items()}
                if kt.variant_name(fields[0][1].GetName() or "") in values:
                    hit = (values, path + [fields[0][0]])
        _niche_cache[key] = hit
    return _niche_cache[key]


def _arm_at(v, path):
    for i in path:
        v = _raw(v.GetChildAtIndex(i))
    return v


def _niche_index(v):
    """k when v holds the k-th pattern its type has no value for (Lib/builtin/module.k,
    __builtin_niche_of: a null pointer, a byte past false and true in a bool's
    place, a value past a plain enum's or an ADT tag's range, or the same of a
    record's first field or a tagless ADT's payload), else None."""
    t = v.GetType().GetCanonicalType()
    tc = t.GetTypeClass()
    if t.GetBasicType() == lldb.eBasicTypeBool:
        byte = v.GetData().GetUnsignedInt8(lldb.SBError(), 0)
        return byte - 2 if byte > 1 else None
    if tc == lldb.eTypeClassPointer:
        return 0 if v.GetValueAsUnsigned() == 0 else None
    if tc == lldb.eTypeClassEnumeration:
        values = _enum_names(t).values()
        return v.GetValueAsUnsigned() - len(values) if v.GetValueAsUnsigned() not in values else None
    if tc not in (lldb.eTypeClassStruct, lldb.eTypeClassClass):
        return None
    niche = _niche_arm(t)
    if niche is not None:
        values, path = niche
        inner = _niche_index(_raw(_arm_at(v, path).GetChildAtIndex(0)))
        dataless = len(values) - 1
        return inner - dataless if inner is not None and inner >= dataless else None
    tag = _child(v, *_TAG_NAMES)
    for i in range(v.GetNumChildren()):
        c = v.GetChildAtIndex(i)
        if tag is None and c.GetType().GetCanonicalType().GetTypeClass() == lldb.eTypeClassUnion:
            holder = _child(c, "__kairo_t", "t")
            tag = _child(holder, *_TAG_NAMES) if holder is not None else None
    if tag is not None:
        names = _enum_names(tag.GetType())
        return tag.GetValueAsUnsigned() - len(names) if tag.GetValueAsUnsigned() >= len(names) else None
    if v.GetNumChildren() > 0:
        return _niche_index(_raw(v.GetChildAtIndex(0)))
    return None


_adt_cache = {}


def _is_adt_type(t):
    t = t.GetCanonicalType()
    if t.GetTypeClass() not in (lldb.eTypeClassStruct, lldb.eTypeClassClass):
        return False
    key = (t.GetName(), t.GetByteSize())
    hit = _adt_cache.get(key)
    if hit is not None:
        return hit
    ok = False
    kind, _ = kt.classify(_type_name(t))
    if kind is None:
        tag = _adt_tag_type(t)
        u = _union_field(t)
        if tag is not None and u is not None:
            names = _enum_names(tag)
            arms = [kt.variant_name(f.GetName()) for f in _fields(u.GetType())]
            # every arm is a variant (bar the tag-only arm), and the tag names at least one
            ok = bool(names) and all(a in names or a == "t" for a in arms)
        ok = ok or _niche_arm(t) is not None
    _adt_cache[key] = ok
    return ok


def _adt_active(v):
    """(variant name, arm value or None) of an ADT value, or (None, None)."""
    v = _raw(v)
    t = v.GetType()
    niche = _niche_arm(t)
    if niche is not None:
        values, path = niche
        arm = _arm_at(v, path)
        k = _niche_index(_raw(arm.GetChildAtIndex(0)))
        payload = kt.variant_name(arm.GetName())
        if k is None:
            return payload, arm
        dataless = [n for n in sorted(values, key=values.get) if n != payload]
        return (dataless[k], None) if k < len(dataless) else (None, None)
    tag = _child(v, *_TAG_NAMES)
    u = None
    for i in range(v.GetNumChildren()):
        c = v.GetChildAtIndex(i)
        if c.GetType().GetCanonicalType().GetTypeClass() == lldb.eTypeClassUnion:
            u = c
            break
    if u is None:
        return None, None
    if tag is None:
        holder = _child(u, "__kairo_t", "t")
        if holder is not None:
            tag = _child(holder, *_TAG_NAMES)
    if tag is None:
        return None, None
    tv = tag.GetValueAsUnsigned()
    name = None
    for n, val in _enum_names(tag.GetType()).items():
        if val == tv:
            name = n
            break
    if name is None:
        return None, None
    arm = _child(u, name, "__kairo_" + name)
    return name, arm


def _arm_fields(arm):
    if arm is None:
        return []
    return [arm.GetChildAtIndex(i) for i in range(arm.GetNumChildren())
            if arm.GetChildAtIndex(i).GetName() not in _TAG_NAMES]


class AdtSynth:
    def __init__(self, valobj, internal_dict):
        self.v = valobj
        self.kids = []

    def update(self):
        _, arm = _adt_active(self.v)
        self.kids = _arm_fields(arm)
        return False

    def num_children(self):
        return len(self.kids)

    def get_child_index(self, name):
        for i, c in enumerate(self.kids):
            if c.GetName() == name:
                return i
        return -1

    def get_child_at_index(self, i):
        return self.kids[i] if 0 <= i < len(self.kids) else None

    def has_children(self):
        return bool(self.kids)


def adt_summary(valobj, internal_dict):
    name, arm = _adt_active(valobj)
    owner = kt.last_component(_type_name(_raw(valobj).GetType()))
    if name is None:
        return owner + "::<invalid tag>"
    head = "%s::%s" % (owner, name)
    fields = _arm_fields(arm)
    if not fields:
        return head
    idx = [kt.tuple_field_index(f.GetName()) for f in fields]
    if all(i is not None for i in idx):
        return head + "(" + ", ".join(_brief(f) for f in fields) + ")"
    return head + " { " + ", ".join("%s: %s" % (f.GetName(), _brief(f)) for f in fields) + " }"


# ---------------------------------------------------------------------------
# T?
# ---------------------------------------------------------------------------

def _nullable_payload(v):
    """The T inside a T? value, or None when it holds null."""
    v = _raw(v)
    tag = _child(v, *_TAG_NAMES)
    box = _child(v, "Value", "__kairo_Value")
    if box is None:
        for i in range(v.GetNumChildren()):
            c = v.GetChildAtIndex(i)
            if c.GetType().GetCanonicalType().GetTypeClass() == lldb.eTypeClassUnion:
                box = _child(c, "Value", "__kairo_Value")
                break
    if box is None:
        return None
    payload = _child(box, "v")
    if payload is None:
        return None
    if tag is not None:
        return payload if tag.GetValue() == "Value" else None
    return None if _niche_index(_raw(payload)) == 0 else payload


def _is_nullable_type(t):
    kind, _ = kt.classify(_type_name(t))
    if kind != kt.NULLABLE:
        return False
    t = t.GetCanonicalType()
    names = {f.GetName() for f in _fields(t)}
    if names & {"Value", "__kairo_Value"}:
        return True
    u = _union_field(t)
    return u is not None and bool({f.GetName() for f in _fields(u.GetType())} & {"Value", "__kairo_Value"})


class NullableSynth:
    def __init__(self, valobj, internal_dict):
        self.v = valobj
        self.p = None

    def update(self):
        self.p = _nullable_payload(self.v)
        if self.p is not None:
            # the payload's own formatter decides its children (an ADT shows its active arm)
            sp = self.p.GetSyntheticValue()
            if sp.IsValid():
                self.p = sp
        return False

    def _n(self):
        return self.p.GetNumChildren() if self.p is not None and not _is_scalar(self.p) else 0

    def num_children(self):
        return self._n()

    def get_child_index(self, name):
        return self.p.GetIndexOfChildWithName(name) if self.p is not None else -1

    def get_child_at_index(self, i):
        return self.p.GetChildAtIndex(i) if self.p is not None else None

    def has_children(self):
        return self._n() > 0


def nullable_summary(valobj, internal_dict):
    p = _nullable_payload(valobj)
    return "null" if p is None else _brief(p)


def _is_scalar(v):
    tc = v.GetType().GetCanonicalType().GetTypeClass()
    return tc in (lldb.eTypeClassBuiltin, lldb.eTypeClassEnumeration)


# ---------------------------------------------------------------------------
# pointers held by builtin containers: *T? fields
# ---------------------------------------------------------------------------

def _pointer(v):
    """(address, pointee type) of a pointer or nullable pointer field."""
    if v is None:
        return 0, None
    v = _raw(v)
    if v.GetType().GetCanonicalType().GetTypeClass() == lldb.eTypeClassPointer:
        return v.GetValueAsUnsigned(), v.GetType().GetPointeeType()
    box = _child(v, "Value", "__kairo_Value")
    if box is None:
        for i in range(v.GetNumChildren()):
            c = v.GetChildAtIndex(i)
            if c.GetType().GetCanonicalType().GetTypeClass() == lldb.eTypeClassUnion:
                box = _child(c, "Value", "__kairo_Value")
                break
    inner = _child(box, "v") if box is not None else None
    if inner is None or inner.GetType().GetCanonicalType().GetTypeClass() != lldb.eTypeClassPointer:
        return 0, None
    return inner.GetValueAsUnsigned(), inner.GetType().GetPointeeType()


# ---------------------------------------------------------------------------
# [T] and [T;]
# ---------------------------------------------------------------------------

class SeqSynth:
    """A vector (buf, len) or slice (ptr, len): elements [0], [1], ..."""

    def __init__(self, valobj, internal_dict):
        self.v = valobj
        self.addr = 0
        self.elem = None
        self.n = 0

    def update(self):
        raw = _raw(self.v)
        self.addr, self.elem = _pointer(_child(raw, "buf", "ptr"))
        ln = _child(raw, "len")
        self.n = ln.GetValueAsUnsigned() if ln is not None else 0
        if self.elem is None or not self.addr or self.n > kt.SANE_COUNT:
            self.n = 0
        return False

    def num_children(self):
        return self.n

    def get_child_index(self, name):
        try:
            return int(name.strip("[]"))
        except ValueError:
            return -1

    def get_child_at_index(self, i):
        if not 0 <= i < self.n:
            return None
        return self.v.CreateValueFromAddress("[%d]" % i, self.addr + i * self.elem.GetByteSize(), self.elem)

    def has_children(self):
        return self.n > 0


def seq_summary(valobj, internal_dict):
    raw = _raw(valobj)
    ln = _child(raw, "len")
    if ln is None:
        return ""
    n = ln.GetValueAsUnsigned()
    return "size=%d" % n if n <= kt.SANE_COUNT else "<invalid size %d>" % n


# ---------------------------------------------------------------------------
# {K: V} and {T}
# ---------------------------------------------------------------------------

def _find_type(target, names):
    for n in names:
        t = target.FindFirstType(n)
        if t.IsValid():
            return t
    return None


def _table_entry_type(v, kind):
    """The entry type of a map or set value: the map's MapEntry<K, V>, the set's T."""
    target = v.GetTarget()
    t = _raw(v).GetType()
    name = _type_name(t)
    _, args = kt.classify(name)
    if kind == kt.SET:
        if t.GetNumberOfTemplateArguments() >= 1:
            return t.GetTemplateArgumentType(0)
        return _find_type(target, args or [])
    if args and len(args) == 2:
        et = _find_type(target, kt.map_entry_names(args[0], args[1]))
        if et is not None:
            return et
    if t.GetNumberOfTemplateArguments() >= 2:
        k = t.GetTemplateArgumentType(0).GetName()
        val = t.GetTemplateArgumentType(1).GetName()
        et = _find_type(target, kt.map_entry_names(k, val))
        if et is not None:
            return et
    # the entry accessor returns a pointer to it
    for i in range(t.GetNumberOfMemberFunctions()):
        f = t.GetMemberFunctionAtIndex(i)
        if f.GetName() == "ent":
            rt = f.GetReturnType()
            if rt.IsPointerType():
                return rt.GetPointeeType()
    return None


class TableSynth:
    def __init__(self, valobj, internal_dict, kind=kt.MAP):
        self.v = valobj
        self.kind = kind
        self.entries = range(0)
        self.et = None

    def update(self):
        self.entries = range(0)
        raw = _raw(self.v)
        tbl = _child(raw, "t")
        if tbl is None:
            return False
        block, _ = _pointer(_child(tbl, "block"))
        ln = _child(tbl, "len")
        n = ln.GetValueAsUnsigned() if ln is not None else 0
        self.et = _table_entry_type(self.v, self.kind)
        if self.et is None or n > kt.SANE_COUNT:
            return False
        process = self.v.GetProcess()
        ws = self.v.GetTarget().GetAddressByteSize()
        try:
            self.entries = kt.table_entries(block, n, self.et.GetByteSize(), ws,
                                            lambda a: _word(process, a, ws)) or range(0)
        except MemoryError:
            self.entries = range(0)
        return False

    def num_children(self):
        return len(self.entries)

    def get_child_index(self, name):
        if self.kind == kt.SET:
            try:
                return int(name.strip("[]"))
            except ValueError:
                return -1
        for i in range(len(self.entries)):
            if self.get_child_at_index(i).GetName() == name:
                return i
        return -1

    def get_child_at_index(self, i):
        if not 0 <= i < len(self.entries):
            return None
        addr = self.entries[i]
        if self.kind == kt.SET:
            return self.v.CreateValueFromAddress("[%d]" % i, addr, self.et)
        ent = self.v.CreateValueFromAddress("entry", addr, self.et)
        key = _child(ent, "key")
        val = _child(ent, "value")
        if key is None or val is None:
            return ent
        return self.v.CreateValueFromAddress("[%s]" % _brief(key), val.GetLoadAddress(), val.GetType())

    def has_children(self):
        return bool(self.entries)


class SetSynth(TableSynth):
    def __init__(self, valobj, internal_dict):
        TableSynth.__init__(self, valobj, internal_dict, kt.SET)


def table_summary(valobj, internal_dict):
    tbl = _child(_raw(valobj), "t")
    ln = _child(tbl, "len") if tbl is not None else None
    if ln is None:
        return ""
    n = ln.GetValueAsUnsigned()
    return "size=%d" % n if n <= kt.SANE_COUNT else "<invalid size %d>" % n


# ---------------------------------------------------------------------------
# string
# ---------------------------------------------------------------------------

def string_summary(valobj, internal_dict):
    raw = _raw(valobj)
    meta = _child(raw, "meta")
    p = _child(raw, "p")
    if meta is None or p is None:
        return ""
    m = kt.string_meta(meta.GetValueAsUnsigned())
    if m is None:
        return "<invalid string>"
    n, _ = m
    addr, _ = _pointer(_child(p, "ro", "rw") or p)
    if not addr:
        return "<invalid string>"
    if n == 0:
        return '""'
    want = min(n, kt.STRING_SUMMARY_BYTES)
    err = lldb.SBError()
    data = valobj.GetProcess().ReadMemory(addr, want, err)
    if err.Fail() or data is None:
        return "<unreadable string>"
    return kt.quote_string(bytes(data), truncated=n > want)


class NoChildren:
    def __init__(self, valobj, internal_dict):
        pass

    def update(self):
        return False

    def num_children(self):
        return 0

    def get_child_index(self, name):
        return -1

    def get_child_at_index(self, i):
        return None

    def has_children(self):
        return False


# ---------------------------------------------------------------------------
# tuples and records with backend members
# ---------------------------------------------------------------------------

class FieldsSynth:
    """A record's fields minus the backend's __kairo* members; tuple fields `_N` as `N`."""

    def __init__(self, valobj, internal_dict):
        self.v = valobj
        self.kids = []

    def update(self):
        raw = _raw(self.v)
        self.kids = []
        for i in range(raw.GetNumChildren()):
            c = raw.GetChildAtIndex(i)
            n = c.GetName() or ""
            if kt.is_internal_member(n):
                continue
            idx = kt.tuple_field_index(n)
            if idx is not None and n.startswith("_"):
                c = self.v.CreateValueFromAddress(str(idx), c.GetLoadAddress(), c.GetType()) \
                    if c.GetLoadAddress() != lldb.LLDB_INVALID_ADDRESS else c
            self.kids.append(c)
        return False

    def num_children(self):
        return len(self.kids)

    def get_child_index(self, name):
        for i, c in enumerate(self.kids):
            if c.GetName() == name:
                return i
        return -1

    def get_child_at_index(self, i):
        return self.kids[i] if 0 <= i < len(self.kids) else None

    def has_children(self):
        return bool(self.kids)


def tuple_summary(valobj, internal_dict):
    raw = _raw(valobj)
    parts = []
    for i in range(raw.GetNumChildren()):
        c = raw.GetChildAtIndex(i)
        if kt.tuple_field_index(c.GetName() or "") is not None:
            parts.append(_brief(c))
    return "(" + ", ".join(parts) + ")"


_hidden_cache = {}


def _has_internal_members(t):
    t = t.GetCanonicalType()
    key = (t.GetName(), t.GetByteSize())
    hit = _hidden_cache.get(key)
    if hit is None:
        hit = any(kt.is_internal_member(f.GetName() or "") for f in _fields(t))
        _hidden_cache[key] = hit
    return hit


# ---------------------------------------------------------------------------
# scalars
# ---------------------------------------------------------------------------

def _in_kairo_frame(v):
    frame = v.GetFrame()
    if not frame.IsValid():
        frame = v.GetProcess().GetSelectedThread().GetSelectedFrame()
    if not frame.IsValid():
        return False
    name = frame.GetLineEntry().GetFileSpec().GetFilename() or ""
    return name.endswith(".k")


class ScalarSynth(NoChildren):
    """Renames a scalar's type in a Kairo frame: `(i32) n = 7`."""

    def __init__(self, valobj, internal_dict):
        self.v = valobj

    def get_type_name(self):
        if not _in_kairo_frame(self.v):
            return None
        t = self.v.GetType()
        return kt.scalar_name(_type_name(t), t.GetByteSize(), bool(t.GetTypeFlags() & lldb.eTypeIsSigned))


def byte_summary(valobj, internal_dict):
    # the summary replaces the value (-v): a number in a Kairo frame, lldb's own character form elsewhere
    if not _in_kairo_frame(valobj):
        return valobj.GetValue()
    return str(valobj.GetValueAsSigned() if valobj.GetType().GetTypeFlags() & lldb.eTypeIsSigned
               else valobj.GetValueAsUnsigned())


def char_summary(valobj, internal_dict):
    cp = valobj.GetValueAsUnsigned()
    q = kt.quote_char(cp)
    # the summary replaces the value (-v), so a C++ frame gets lldb's own form back
    return q if _in_kairo_frame(valobj) else "U+%04X U%s" % (cp, q)


# ---------------------------------------------------------------------------
# inline rendering
# ---------------------------------------------------------------------------

def _brief(v, depth=1):
    s = v.GetSummary()
    if s:
        return s
    val = v.GetValue()
    if val is not None:
        if _type_name(v.GetType()) == "char32_t":
            return kt.quote_char(v.GetValueAsUnsigned())
        return val
    n = v.GetNumChildren()
    if n == 0:
        return "{}"
    if depth <= 0 or n > _INLINE_FIELDS:
        return "{...}"
    fields = [v.GetChildAtIndex(i) for i in range(n)]
    return "{ " + ", ".join("%s: %s" % (f.GetName(), _brief(f, depth - 1)) for f in fields) + " }"


# ---------------------------------------------------------------------------
# recognizers and registration
# ---------------------------------------------------------------------------

def _kind_of(t):
    kind, _ = kt.classify(_type_name(t))
    return kind


def is_nullable(t, internal_dict):
    return _is_nullable_type(t)


def is_seq(t, internal_dict):
    return _kind_of(t) in (kt.VECTOR, kt.SLICE) and \
        t.GetCanonicalType().GetTypeClass() in (lldb.eTypeClassStruct, lldb.eTypeClassClass)


def is_map(t, internal_dict):
    return _kind_of(t) == kt.MAP and t.GetCanonicalType().GetTypeClass() in (lldb.eTypeClassStruct, lldb.eTypeClassClass)


def is_set(t, internal_dict):
    return _kind_of(t) == kt.SET and t.GetCanonicalType().GetTypeClass() in (lldb.eTypeClassStruct, lldb.eTypeClassClass)


def is_string(t, internal_dict):
    if _kind_of(t) != kt.STRING:
        return False
    names = {f.GetName() for f in _fields(t)}
    return {"p", "meta"} <= names


def is_tuple(t, internal_dict):
    if _kind_of(t) != kt.TUPLE:
        return False
    fs = _fields(t)
    return bool(fs) and all(kt.tuple_field_index(f.GetName() or "") is not None for f in fs)


def is_adt(t, internal_dict):
    return _is_adt_type(t)


def is_plain_record(t, internal_dict):
    """A record with backend members to hide that no other formatter takes."""
    tc = t.GetCanonicalType().GetTypeClass()
    if tc not in (lldb.eTypeClassStruct, lldb.eTypeClassClass):
        return False
    if _kind_of(t) is not None or _is_adt_type(t):
        return False
    return _has_internal_members(t)


_MOD = __name__

# (recognizer, synthetic class, summary function). The recognizers exclude
# each other (a builtin name is never an ADT or a plain record), so the order
# lldb tries them in does not matter.
_FORMATTERS = [
    ("is_nullable", "NullableSynth", "nullable_summary"),
    ("is_string", "NoChildren", "string_summary"),
    ("is_seq", "SeqSynth", "seq_summary"),
    ("is_map", "TableSynth", "table_summary"),
    ("is_set", "SetSynth", "table_summary"),
    ("is_tuple", "FieldsSynth", "tuple_summary"),
    ("is_adt", "AdtSynth", "adt_summary"),
    ("is_plain_record", "FieldsSynth", None),
]


def _run(debugger, cmd):
    ret = lldb.SBCommandReturnObject()
    debugger.GetCommandInterpreter().HandleCommand(cmd, ret)
    return ret.Succeeded(), ret.GetError()


def __lldb_init_module(debugger, internal_dict):
    global _debugger
    _debugger = debugger
    ok = True
    for rec, synth, summ in _FORMATTERS:
        good, _ = _run(debugger, "type synthetic add -w %s -p -l %s.%s --recognizer-function %s.%s"
                       % (CATEGORY, _MOD, synth, _MOD, rec))
        ok = ok and good
        if summ:
            _run(debugger, "type summary add -w %s -p -e -F %s.%s --recognizer-function %s.%s"
                 % (CATEGORY, _MOD, summ, _MOD, rec))
    if not ok:
        # an lldb without recognizer functions: name-matched containers only
        for rx, synth, summ in (
            (r"^(.+\?|builtin::Null<.+>)$", "NullableSynth", "nullable_summary"),
            (r"^(string|builtin::string::string)$", "NoChildren", "string_summary"),
            (r"^builtin::containers::(vector::Vector|slice::Slice)<.+>$", "SeqSynth", "seq_summary"),
            (r"^builtin::containers::hash_map::HashMap<.+>$", "TableSynth", "table_summary"),
            (r"^builtin::containers::hash_set::HashSet<.+>$", "SetSynth", "table_summary"),
        ):
            _run(debugger, 'type synthetic add -w %s -p -l %s.%s -x "%s"' % (CATEGORY, _MOD, synth, rx))
            _run(debugger, 'type summary add -w %s -p -e -F %s.%s -x "%s"' % (CATEGORY, _MOD, summ, rx))
    for name in kt.INTEGER_TYPES + list(kt.OTHER_SCALARS):
        _run(debugger, 'type synthetic add -w %s -p -r -l %s.ScalarSynth "%s"' % (CATEGORY, _MOD, name))
    for name in kt.BYTE_TYPES:
        _run(debugger, 'type summary add -w %s -p -r -v -F %s.byte_summary "%s"' % (CATEGORY, _MOD, name))
    _run(debugger, 'type summary add -w %s -p -r -v -F %s.char_summary char32_t' % (CATEGORY, _MOD))
    _run(debugger, "type category enable %s" % CATEGORY)
    # std:: is lldb's own default and stays
    # settings set takes the rest of the line as is: quotes would become part of the regex
    _run(debugger, "settings set target.process.thread.step-avoid-regexp ^(std::|%s)" % kt.STEP_AVOID_FUNCTIONS)
