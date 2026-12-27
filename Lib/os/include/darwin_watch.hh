/* --- The Kairo Project ------------- Lib/os/include/darwin_watch.hh --- *
 *
 *   The C++ side of os::darwin::fsevents: FSEvents and the CoreFoundation
 *   calls a stream needs, loaded from their frameworks at the first use, so
 *   a program links no framework and a program that does not watch files
 *   does not parse this header. Header-only, everything in namespace os.
 *
 *   Signatures and constants from the SDK's FSEvents.h, CFBase.h, CFArray.h,
 *   CFDictionary.h, CFNumber.h and CFString.h; the run-time names are the
 *   frameworks' exported symbols.
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#if defined(__APPLE__)

#include "darwin.hh"

#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <stddef.h>
#include <stdint.h>

namespace os {

/* FSEventStreamCallback with its CoreFoundation types as plain pointers. The
 * count is a size_t, spelled as Kairo spells usize on Darwin: two function
 * types do not convert to each other, however alike their parameters */
typedef void (*fsevents_callback)(const void *stream, void *info, unsigned long long count, void *paths,
                                  const uint32_t *flags, const uint64_t *ids);

/* The entry points, each null when its framework or symbol is missing. */
struct fsevents_api {
    void *(*create)(void *alloc, fsevents_callback cb, void *context, void *paths, uint64_t since, double latency,
                    uint32_t flags);
    void (*set_queue)(void *stream, void *queue);
    unsigned char (*start)(void *stream);
    void (*stop)(void *stream);
    void (*invalidate)(void *stream);
    void (*release)(void *stream);
    void *(*string_fs)(void *alloc, const char *path);
    void *(*string_c)(void *alloc, const char *text, uint32_t encoding);
    unsigned char (*string_get_fs)(void *string, char *buffer, long max);
    void *(*array_create)(void *alloc, const void **values, long count, const void *callbacks);
    long (*array_count)(void *array);
    const void *(*array_at)(void *array, long index);
    const void *(*dict_get)(void *dict, const void *key);
    unsigned char (*number_get)(void *number, long type, void *value);
    void (*cf_release)(const void *object);
    const void *array_callbacks; /* &kCFTypeArrayCallBacks */
    void *path_key;              /* kFSEventStreamEventExtendedDataPathKey: "path" */
    void *file_id_key;           /* kFSEventStreamEventExtendedFileIDKey: "fileID" */
};

inline fsevents_api fsevents_load_now() {
    fsevents_api a = {};
    void *cs = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY | RTLD_LOCAL);
    void *cf = dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", RTLD_LAZY | RTLD_LOCAL);
    if (cs == nullptr || cf == nullptr)
        return a;
    a.create = reinterpret_cast<decltype(a.create)>(dlsym(cs, "FSEventStreamCreate"));
    a.set_queue = reinterpret_cast<decltype(a.set_queue)>(dlsym(cs, "FSEventStreamSetDispatchQueue"));
    a.start = reinterpret_cast<decltype(a.start)>(dlsym(cs, "FSEventStreamStart"));
    a.stop = reinterpret_cast<decltype(a.stop)>(dlsym(cs, "FSEventStreamStop"));
    a.invalidate = reinterpret_cast<decltype(a.invalidate)>(dlsym(cs, "FSEventStreamInvalidate"));
    a.release = reinterpret_cast<decltype(a.release)>(dlsym(cs, "FSEventStreamRelease"));
    a.string_fs = reinterpret_cast<decltype(a.string_fs)>(dlsym(cf, "CFStringCreateWithFileSystemRepresentation"));
    a.string_c = reinterpret_cast<decltype(a.string_c)>(dlsym(cf, "CFStringCreateWithCString"));
    a.string_get_fs = reinterpret_cast<decltype(a.string_get_fs)>(dlsym(cf, "CFStringGetFileSystemRepresentation"));
    a.array_create = reinterpret_cast<decltype(a.array_create)>(dlsym(cf, "CFArrayCreate"));
    a.array_count = reinterpret_cast<decltype(a.array_count)>(dlsym(cf, "CFArrayGetCount"));
    a.array_at = reinterpret_cast<decltype(a.array_at)>(dlsym(cf, "CFArrayGetValueAtIndex"));
    a.dict_get = reinterpret_cast<decltype(a.dict_get)>(dlsym(cf, "CFDictionaryGetValue"));
    a.number_get = reinterpret_cast<decltype(a.number_get)>(dlsym(cf, "CFNumberGetValue"));
    a.cf_release = reinterpret_cast<decltype(a.cf_release)>(dlsym(cf, "CFRelease"));
    a.array_callbacks = dlsym(cf, "kCFTypeArrayCallBacks");
    if (a.create == nullptr || a.set_queue == nullptr || a.start == nullptr || a.stop == nullptr ||
        a.invalidate == nullptr || a.release == nullptr || a.string_fs == nullptr || a.string_c == nullptr ||
        a.string_get_fs == nullptr || a.array_create == nullptr || a.array_count == nullptr ||
        a.array_at == nullptr || a.dict_get == nullptr || a.number_get == nullptr || a.cf_release == nullptr ||
        a.array_callbacks == nullptr) {
        a.create = nullptr;
        return a;
    }
    /* kCFStringEncodingUTF8 */
    a.path_key = a.string_c(nullptr, "path", 0x08000100);
    a.file_id_key = a.string_c(nullptr, "fileID", 0x08000100);
    return a;
}

/* Loaded once; a race of two first uses is the C++ static's to settle. */
inline const fsevents_api &fsevents() {
    static const fsevents_api api = fsevents_load_now();
    return api;
}

/* A stream on `path` (its bytes, terminated) for `callback` with `info`,
 * on `queue`, started; null when it cannot be made. The latency is in
 * seconds, as FSEventStreamCreate takes it. */
inline void *fsevents_open(fsevents_callback callback, void *info, const char *path, double latency, uint32_t flags,
                           void *queue) {
    const fsevents_api &a = fsevents();
    if (a.create == nullptr)
        return nullptr;
    void *p = a.string_fs(nullptr, path);
    if (p == nullptr)
        return nullptr;
    const void *one[1] = {p};
    void *paths = a.array_create(nullptr, one, 1, a.array_callbacks);
    a.cf_release(p);
    if (paths == nullptr)
        return nullptr;
    /* FSEventStreamContext: version, info, retain, release, copyDescription */
    void *context[5] = {nullptr, info, nullptr, nullptr, nullptr};
    void *s = a.create(nullptr, callback, context, paths, 0xFFFFFFFFFFFFFFFFull, latency, flags);
    a.cf_release(paths);
    if (s == nullptr)
        return nullptr;
    a.set_queue(s, queue);
    if (!a.start(s)) {
        a.invalidate(s);
        a.release(s);
        return nullptr;
    }
    return s;
}

/* Stops, invalidates and releases a stream fsevents_open made. */
inline void fsevents_close(void *stream) {
    const fsevents_api &a = fsevents();
    a.stop(stream);
    a.invalidate(stream);
    a.release(stream);
}

/* Event `index` of a callback's `paths` (extended data): its path into
 * `buffer` (terminated) and its file id; the path's length, or -1. */
inline long fsevents_record(void *paths, size_t index, char *buffer, long capacity, uint64_t *file_id) {
    const fsevents_api &a = fsevents();
    void *d = const_cast<void *>(a.array_at(paths, static_cast<long>(index)));
    if (d == nullptr)
        return -1;
    void *s = const_cast<void *>(a.dict_get(d, a.path_key));
    if (s == nullptr || !a.string_get_fs(s, buffer, capacity))
        return -1;
    *file_id = 0;
    void *n = const_cast<void *>(a.dict_get(d, a.file_id_key));
    long long v = 0;
    /* kCFNumberSInt64Type */
    if (n != nullptr && a.number_get(n, 4, &v))
        *file_id = static_cast<uint64_t>(v);
    long len = 0;
    while (len < capacity && buffer[len] != 0)
        ++len;
    return len;
}

/* A serial queue for one watcher's streams. */
inline void *watch_queue_create() {
    return dispatch_queue_create("kairo.sys.watch", DISPATCH_QUEUE_SERIAL);
}

inline void watch_queue_nop(void *) {}

/* Returns once every block queued on `queue` before it has run. */
inline void watch_queue_drain(void *queue) {
    dispatch_sync_f(static_cast<dispatch_queue_t>(queue), nullptr, watch_queue_nop);
}

inline void watch_queue_release(void *queue) {
    dispatch_release(static_cast<dispatch_queue_t>(queue));
}

} // namespace os

#endif /* __APPLE__ */
