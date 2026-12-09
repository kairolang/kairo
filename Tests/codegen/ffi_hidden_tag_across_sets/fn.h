/* The function that hides the tag, as <signal.h> declares `sigaction`, and
   the elaborated alias a shim reaches the type through. */
#pragma once
#include "tag.h"
static inline int hid(struct hid *p) { return p->a; }
using hid_t = struct ::hid;
