/* --- The Kairo Project ----------------- Lib/os/include/windows.hh --- *
 *
 *   The C++ side of os::windows: the SDK headers in the one order that
 *   parses on both SDKs (the Windows SDK and mingw-w64), the sentinels and
 *   ioctl numbers that are casts or function-like macros, the extension GUIDs,
 *   the ntdll exports a user-mode header may lack, and the link dependencies.
 *   Header-only, everything in namespace os.
 *
 *   winsock2.h comes first, which keeps winsock.h (and its redefinitions)
 *   out of windows.h and out of any header of another ffi import that
 *   includes windows.h later. windows.h is parsed whole, so the same import
 *   in a user's file does not see a smaller header than the one os parsed.
 *   NOMINMAX keeps min/max from becoming macros that break any C++ header
 *   parsed after this one.
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#if defined(_WIN32)

#ifndef NOMINMAX
#define NOMINMAX
#endif

#include "common.hh"

// clang-format off
#include <winsock2.h>
#include <ws2tcpip.h>
#include <mswsock.h>
#include <windows.h>
#include <winternl.h>
#include <bcrypt.h>
#include <lm.h>
#include <synchapi.h>
// clang-format on

/* offsetof for the layout asserts; exit and the lowio calls (io.h), the CRT
 * functions os::windows binds (crt.k). */
#include <io.h>
#include <stddef.h>
#include <signal.h>
#include <stdlib.h>

/* Generated: the SDK constants NAME! cannot read on some target. */
#include "windows_values.hh"

/* kernel32 is on every link line already. The Windows SDK's linker reads
 * these from the object file (.drectve /DEFAULTLIB), so a program that uses
 * os::windows links without naming them. mingw-w64's ld and lld in its
 * mode ignore the pragma: there the program passes -lws2_32 -lsynchronization
 * -lbcrypt -lntdll itself (an unused one costs nothing). */
#if defined(_MSC_VER)
#pragma comment(lib, "ws2_32")
#pragma comment(lib, "synchronization")
#pragma comment(lib, "advapi32")
#pragma comment(lib, "bcrypt")
#pragma comment(lib, "ntdll")
#endif

/* RtlGetVersion is exported by ntdll.dll but declared only in the driver kit
 * (wdm.h, ntddk.h), which cannot be included beside windows.h. Signature
 * from the Windows driver docs, "RtlGetVersion function (wdm.h)":
 * NTSTATUS RtlGetVersion(PRTL_OSVERSIONINFOW lpVersionInformation).
 * NTSYSAPI is the SDK's dllimport spelling, the same as ntddk.h uses, so the
 * two declarations agree if both are ever seen. */
extern "C" NTSYSAPI NTSTATUS NTAPI RtlGetVersion(PRTL_OSVERSIONINFOW lpVersionInformation);

/* NtSetInformationFile is exported by ntdll.dll; mingw-w64's winternl.h
 * declares it, the Windows SDK's does not. Signature from the Windows driver
 * docs, "NtSetInformationFile function (ntifs.h)". */
#if defined(_MSC_VER)
extern "C" NTSYSAPI NTSTATUS NTAPI NtSetInformationFile(HANDLE FileHandle, PIO_STATUS_BLOCK IoStatusBlock,
                                                        PVOID FileInformation, ULONG Length,
                                                        FILE_INFORMATION_CLASS FileInformationClass);
#endif

namespace os {

/* INVALID_HANDLE_VALUE is ((HANDLE)(LONG_PTR)-1): an integer cast to a
 * pointer, which no constant expression can hold. */
inline HANDLE invalid_handle_value() { return INVALID_HANDLE_VALUE; }

/* SOCKET is an unsigned pointer-sized integer, 8 bytes on 64-bit targets and
 * 4 on 32-bit ones, so INVALID_SOCKET's one Kairo type is the SOCKET alias,
 * read from here. SOCKET_ERROR sits beside it as the other socket sentinel. */
constexpr SOCKET invalid_socket = INVALID_SOCKET;
constexpr int socket_error = SOCKET_ERROR;

/* The winsock ioctl numbers are _IOR/_IOW/_WSAIORW expansions. ioctlsocket
 * takes a long and WSAIoctl a DWORD; the high bit is set in all three, so
 * the long ones wrap the way the C conversion does. */
constexpr long fionbio = static_cast<long>(FIONBIO);
constexpr long fionread = static_cast<long>(FIONREAD);
constexpr DWORD sio_get_extension_function_pointer = SIO_GET_EXTENSION_FUNCTION_POINTER;

/* The Windows SDK declares the IPPROTO_* values as enumerators of
 * IPPROTO (ws2def.h), mingw-w64 as macros; NAME! reads only the latter. */
constexpr int ipproto_ip = IPPROTO_IP;
constexpr int ipproto_icmp = IPPROTO_ICMP;
constexpr int ipproto_igmp = IPPROTO_IGMP;
constexpr int ipproto_tcp = IPPROTO_TCP;
constexpr int ipproto_udp = IPPROTO_UDP;
constexpr int ipproto_ipv6 = IPPROTO_IPV6;
constexpr int ipproto_icmpv6 = IPPROTO_ICMPV6;
constexpr int ipproto_raw = IPPROTO_RAW;
constexpr int ipproto_none = IPPROTO_NONE;

/* STATUS_SUCCESS is in ntstatus.h and subauth.h, neither of which parses
 * beside windows.h without the WIN32_NO_STATUS dance; its value is fixed by
 * the NTSTATUS layout (MS docs, "NTSTATUS Values"). */
constexpr NTSTATUS status_success = 0;

/* PROC_THREAD_ATTRIBUTE_HANDLE_LIST expands ProcThreadAttributeValue, a
 * function-like macro, so NAME! refuses it in both SDKs. */
constexpr DWORD_PTR proc_thread_attribute_handle_list = PROC_THREAD_ATTRIBUTE_HANDLE_LIST;

/* MAKEWORD(lo, hi), for WSAStartup's version argument. */
inline WORD makeword(BYTE lo, BYTE hi) { return MAKEWORD(lo, hi); }

/* The WSAIoctl(SIO_GET_EXTENSION_FUNCTION_POINTER) input buffers, from
 * mswsock.h's WSAID_ACCEPTEX, WSAID_CONNECTEX and WSAID_GETACCEPTEXSOCKADDRS.
 * WSAIoctl reads the buffer through a non-const pointer, so callers copy one
 * of these into a local first. */
constexpr GUID wsaid_acceptex = WSAID_ACCEPTEX;
constexpr GUID wsaid_connectex = WSAID_CONNECTEX;
constexpr GUID wsaid_getacceptexsockaddrs = WSAID_GETACCEPTEXSOCKADDRS;

/* Callbacks into Kairo. The OS calls a callback with WINAPI, which is stdcall
 * on i686 (the callee pops its arguments), and a Kairo function is cdecl, so
 * no cast of a Kairo function to an SDK callback type is correct there. Each
 * callback is a WINAPI trampoline here that calls the Kairo function in its
 * own shape (a noexcept pointer over unsigned int, which no SDK typedef
 * accepts anyway). The trampolines are used on every Windows target, so the
 * rules below are the same on all of them; where WINAPI is the platform's one
 * convention the cost is one indirect call.
 *
 * CreateThread carries the Kairo function in a caller-owned context. The two
 * handler APIs pass the OS nothing but the function, so each keeps the Kairo
 * handler in one process-wide slot: one handler per API per process. */
using thread_start_routine = unsigned int (*)(void *) noexcept;
using handler_routine = int (*)(unsigned int) noexcept;
using vectored_exception_handler = int (*)(EXCEPTION_POINTERS *) noexcept;

/* What CreateThread's trampoline calls: start(arg). os never allocates, so
 * the caller owns this and keeps it valid until the thread has returned from
 * start; nothing reads it after that. */
struct thread_start {
    thread_start_routine start;
    void *arg;
};

inline DWORD WINAPI thread_trampoline(void *ctx) {
    thread_start *t = static_cast<thread_start *>(ctx);
    return t->start(t->arg);
}

/* CopyFileExW with no progress routine: the routine's WINAPI convention
 * differs on i686, and nothing in Kairo takes it. */
inline BOOL copy_file(LPCWSTR existing, LPCWSTR new_name, LPBOOL cancel, DWORD flags) {
    return CopyFileExW(existing, new_name, nullptr, nullptr, cancel, flags);
}

inline HANDLE create_thread(LPSECURITY_ATTRIBUTES attributes, SIZE_T stack_size, thread_start *ctx, DWORD flags,
                            LPDWORD thread_id) {
    return CreateThread(attributes, stack_size, thread_trampoline, ctx, flags, thread_id);
}

/* What RegisterWaitForSingleObject's trampoline does when the object is
 * signalled: one packet to `port`, with no OVERLAPPED. The caller owns this
 * and keeps it valid until UnregisterWaitEx has returned. */
struct wait_post {
    HANDLE port;
    ULONG_PTR key;
    DWORD bytes;
};

inline VOID CALLBACK wait_post_trampoline(PVOID ctx, BOOLEAN) {
    wait_post *w = static_cast<wait_post *>(ctx);
    PostQueuedCompletionStatus(w->port, w->bytes, w->key, nullptr);
}

inline BOOL register_wait_post(PHANDLE wait, HANDLE object, wait_post *ctx) {
    return RegisterWaitForSingleObject(wait, object, wait_post_trampoline, ctx, INFINITE, WT_EXECUTEONLYONCE);
}

/* A slot the OS-facing trampoline reads on every call. The OS may call the
 * trampoline on any thread while another thread swaps the handler, hence
 * acquire/release. A trampoline that finds the slot empty (a call racing the
 * removal) answers `none`, what an absent handler means to the OS. */
template <class F> struct handler_slot {
    inline static F fn = nullptr;
    inline static bool registered = false;
    inline static void *handle = nullptr;

    static F load() { return __atomic_load_n(&fn, __ATOMIC_ACQUIRE); }
    static void store(F f) { __atomic_store_n(&fn, f, __ATOMIC_RELEASE); }

    template <class R, class A, R none> static R WINAPI trampoline(A a) {
        F f = load();
        return f ? static_cast<R>(f(a)) : none;
    }
};

using console_slot = handler_slot<handler_routine>;
using vectored_slot = handler_slot<vectored_exception_handler>;

/* The trampoline is registered with the console once, however many adds
 * there are, so the handler runs once per event; a second add replaces the
 * function. A remove with the function the slot holds unregisters the
 * trampoline, then clears the slot; with any other function it fails with
 * ERROR_INVALID_PARAMETER, as removing an unregistered handler does. A null
 * handler goes to the OS unchanged (add: ignore CTRL+C in this process). */
inline BOOL set_console_ctrl_handler(handler_routine handler, BOOL add) {
    constexpr PHANDLER_ROUTINE tramp = console_slot::trampoline<BOOL, DWORD, FALSE>;
    if (!handler) {
        return SetConsoleCtrlHandler(nullptr, add);
    }
    if (add) {
        console_slot::store(handler);
        if (__atomic_exchange_n(&console_slot::registered, true, __ATOMIC_ACQ_REL)) {
            return TRUE;
        }
        if (!SetConsoleCtrlHandler(tramp, TRUE)) {
            __atomic_store_n(&console_slot::registered, false, __ATOMIC_RELEASE);
            return FALSE;
        }
        return TRUE;
    }
    if (console_slot::load() != handler || !__atomic_load_n(&console_slot::registered, __ATOMIC_ACQUIRE)) {
        SetLastError(ERROR_INVALID_PARAMETER);
        return FALSE;
    }
    if (!SetConsoleCtrlHandler(tramp, FALSE)) {
        return FALSE;
    }
    __atomic_store_n(&console_slot::registered, false, __ATOMIC_RELEASE);
    console_slot::store(nullptr);
    return TRUE;
}

/* One registration at a time: an add while one is live returns null and
 * registers nothing, so no exception reaches the handler twice. The handle
 * an add returns is the one remove_vectored_exception_handler takes; after
 * it, the next add may register again. */
inline PVOID add_vectored_exception_handler(ULONG first, vectored_exception_handler handler) {
    constexpr PVECTORED_EXCEPTION_HANDLER tramp =
        vectored_slot::trampoline<LONG, EXCEPTION_POINTERS *, EXCEPTION_CONTINUE_SEARCH>;
    bool expected = false;
    if (!handler || !__atomic_compare_exchange_n(&vectored_slot::registered, &expected, true, false,
                                                 __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        return nullptr;
    }
    vectored_slot::store(handler);
    void *h = AddVectoredExceptionHandler(first, tramp);
    if (!h) {
        vectored_slot::store(nullptr);
        __atomic_store_n(&vectored_slot::registered, false, __ATOMIC_RELEASE);
        return nullptr;
    }
    __atomic_store_n(&vectored_slot::handle, h, __ATOMIC_RELEASE);
    return h;
}

inline ULONG remove_vectored_exception_handler(PVOID h) {
    if (!h || __atomic_load_n(&vectored_slot::handle, __ATOMIC_ACQUIRE) != h) {
        return 0;
    }
    ULONG removed = RemoveVectoredExceptionHandler(h);
    if (removed) {
        __atomic_store_n(&vectored_slot::handle, static_cast<void *>(nullptr), __ATOMIC_RELEASE);
        vectored_slot::store(nullptr);
        __atomic_store_n(&vectored_slot::registered, false, __ATOMIC_RELEASE);
    }
    return removed;
}

/* Calls out through a pointer the OS hands back. The pointer crosses into
 * Kairo as an opaque address and is called here under its SDK type, which
 * carries the convention (stdcall on i686), so these are exact on every arch. */
inline void *get_proc_address(HMODULE module, LPCSTR name) {
    return reinterpret_cast<void *>(GetProcAddress(module, name));
}

inline BOOL accept_ex(void *fn, SOCKET listen_socket, SOCKET accept_socket, PVOID output, DWORD receive_length,
                      DWORD local_address_length, DWORD remote_address_length, LPDWORD bytes_received,
                      LPOVERLAPPED overlapped) {
    return reinterpret_cast<LPFN_ACCEPTEX>(fn)(listen_socket, accept_socket, output, receive_length,
                                               local_address_length, remote_address_length, bytes_received,
                                               overlapped);
}

/* Calls a function newer than Windows 10's first release, or in a DLL a
 * program is not linked to, through the pointer GetProcAddress gave. */
inline DWORD get_temp_path2(void *fn, DWORD length, LPWSTR buffer) {
    return reinterpret_cast<DWORD(WINAPI *)(DWORD, LPWSTR)>(fn)(length, buffer);
}

inline BOOL get_user_profile_directory(void *fn, HANDLE token, LPWSTR buffer, LPDWORD size) {
    return reinterpret_cast<BOOL(WINAPI *)(HANDLE, LPWSTR, LPDWORD)>(fn)(token, buffer, size);
}

/* ReadDirectoryChangesExW (Windows 10 1709), called through the pointer
 * GetProcAddress gave: Windows 10 before 1709 and Wine lack it. `info_class`
 * is a READ_DIRECTORY_NOTIFY_INFORMATION_CLASS, an int-sized enum the SDK
 * declares only for a 1709 target. */
inline BOOL read_directory_changes_ex(void *fn, HANDLE dir, LPVOID buffer, DWORD length, BOOL subtree, DWORD filter,
                                      LPDWORD returned, LPOVERLAPPED overlapped, int info_class) {
    return reinterpret_cast<BOOL(WINAPI *)(HANDLE, LPVOID, DWORD, BOOL, DWORD, LPDWORD, LPOVERLAPPED,
                                           LPOVERLAPPED_COMPLETION_ROUTINE, int)>(fn)(
        dir, buffer, length, subtree, filter, returned, overlapped, nullptr, info_class);
}

/* The extended record of ReadDirectoryChangesExW, written out: SDKs before
 * 10.0.16299 lack the type. Layout from the Windows docs,
 * FILE_NOTIFY_EXTENDED_INFORMATION; the name follows at offset 84. */
struct file_notify_extended {
    DWORD NextEntryOffset;
    DWORD Action;
    LARGE_INTEGER CreationTime;
    LARGE_INTEGER LastModificationTime;
    LARGE_INTEGER LastChangeTime;
    LARGE_INTEGER LastAccessTime;
    LARGE_INTEGER AllocatedLength;
    LARGE_INTEGER FileSize;
    DWORD FileAttributes;
    DWORD ReparsePointTag;
    LARGE_INTEGER FileId;
    LARGE_INTEGER ParentFileId;
    DWORD FileNameLength;
    WCHAR FileName[1];
};
static_assert(offsetof(file_notify_extended, FileNameLength) == 80, "file_notify_extended name length");
static_assert(offsetof(file_notify_extended, FileName) == 84, "file_notify_extended name");
constexpr int read_directory_notify_extended_information = 2;

/* netapi32's account functions, called through the pointer GetProcAddress
 * gave, so a program is not linked to netapi32. */
inline DWORD net_user_get_info(void *fn, LPCWSTR server, LPCWSTR name, DWORD level, LPBYTE *buffer) {
    return reinterpret_cast<NET_API_STATUS(NET_API_FUNCTION *)(LPCWSTR, LPCWSTR, DWORD, LPBYTE *)>(fn)(
        server, name, level, buffer);
}

inline DWORD net_local_group_get_members(void *fn, LPCWSTR server, LPCWSTR group, DWORD level, LPBYTE *buffer,
                                         DWORD max_length, LPDWORD entries, LPDWORD total, PDWORD_PTR resume) {
    return reinterpret_cast<NET_API_STATUS(NET_API_FUNCTION *)(LPCWSTR, LPCWSTR, DWORD, LPBYTE *, DWORD, LPDWORD,
                                                             LPDWORD, PDWORD_PTR)>(fn)(
        server, group, level, buffer, max_length, entries, total, resume);
}

inline DWORD net_api_buffer_free(void *fn, void *buffer) {
    return reinterpret_cast<NET_API_STATUS(NET_API_FUNCTION *)(LPVOID)>(fn)(buffer);
}

/* A string value under HKEY_LOCAL_MACHINE, a REG_EXPAND_SZ one expanded.
 * The hive is a macro of a pointer cast, which no value of the binding can
 * be. */
inline LONG reg_get_machine_string(LPCWSTR subkey, LPCWSTR value, void *data, LPDWORD size) {
    return RegGetValueW(HKEY_LOCAL_MACHINE, subkey, value, RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ, nullptr, data, size);
}

/* ntdll's wait completion packets (Windows 8). No import library a
 * windows-gnu link has declares them, and Wine lacks them. */
inline NTSTATUS nt_create_wait_completion_packet(void *fn, PHANDLE packet, ACCESS_MASK access,
                                                 POBJECT_ATTRIBUTES attributes) {
    return reinterpret_cast<NTSTATUS(NTAPI *)(PHANDLE, ACCESS_MASK, POBJECT_ATTRIBUTES)>(fn)(packet, access,
                                                                                             attributes);
}

inline NTSTATUS nt_associate_wait_completion_packet(void *fn, HANDLE packet, HANDLE port, HANDLE target, PVOID key,
                                                    PVOID apc_context, NTSTATUS status, ULONG_PTR information,
                                                    PBOOLEAN already_signaled) {
    return reinterpret_cast<NTSTATUS(NTAPI *)(HANDLE, HANDLE, HANDLE, PVOID, PVOID, NTSTATUS, ULONG_PTR, PBOOLEAN)>(
        fn)(packet, port, target, key, apc_context, status, information, already_signaled);
}

inline NTSTATUS nt_cancel_wait_completion_packet(void *fn, HANDLE packet, BOOLEAN remove_signaled_packet) {
    return reinterpret_cast<NTSTATUS(NTAPI *)(HANDLE, BOOLEAN)>(fn)(packet, remove_signaled_packet);
}

inline BOOL connect_ex(void *fn, SOCKET s, const sockaddr *name, int name_length, PVOID send_buffer,
                       DWORD send_length, LPDWORD bytes_sent, LPOVERLAPPED overlapped) {
    return reinterpret_cast<LPFN_CONNECTEX>(fn)(s, name, name_length, send_buffer, send_length, bytes_sent,
                                                overlapped);
}

inline void get_accept_ex_sockaddrs(void *fn, PVOID output, DWORD receive_length, DWORD local_address_length,
                                    DWORD remote_address_length, sockaddr **local, LPINT local_length,
                                    sockaddr **remote, LPINT remote_length) {
    reinterpret_cast<LPFN_GETACCEPTEXSOCKADDRS>(fn)(output, receive_length, local_address_length,
                                                    remote_address_length, local, local_length, remote,
                                                    remote_length);
}

/* Layouts os::windows hands to the API by pointer, pinned so a sysroot whose
 * headers disagree with the ABI fails here, not at run time. Sizes from the
 * Win32 API docs and the x64/x86 ABI: pointers are 8 or 4 bytes, ULONG 4. */
constexpr size_t layout_ptr = sizeof(void *);
static_assert(sizeof(SOCKET) == layout_ptr, "SOCKET is pointer-sized");
static_assert(sizeof(HANDLE) == layout_ptr && sizeof(ULONG_PTR) == layout_ptr, "HANDLE, ULONG_PTR");
static_assert(sizeof(DWORD) == 4 && sizeof(LONG) == 4 && sizeof(BOOL) == 4, "LLP64 integers");
static_assert(sizeof(wchar_t) == 2, "UTF-16 wide characters");
static_assert(sizeof(OVERLAPPED) == 3 * layout_ptr + 8, "OVERLAPPED: Internal, InternalHigh, offset union, hEvent");
static_assert(offsetof(OVERLAPPED, hEvent) == 2 * layout_ptr + 8, "OVERLAPPED.hEvent");
static_assert(sizeof(OVERLAPPED_ENTRY) == 4 * layout_ptr, "OVERLAPPED_ENTRY");
static_assert(offsetof(WSABUF, buf) == layout_ptr && sizeof(WSABUF) == 2 * layout_ptr, "WSABUF: ULONG len, CHAR *buf");
static_assert(sizeof(LARGE_INTEGER) == 8 && sizeof(FILETIME) == 8, "64-bit time and offsets");
static_assert(sizeof(GUID) == 16, "GUID");
static_assert(sizeof(SOCKADDR_IN) == 16 && sizeof(SOCKADDR_IN6) == 28 && sizeof(SOCKADDR_STORAGE) == 128, "socket addresses");

} // namespace os

#endif
