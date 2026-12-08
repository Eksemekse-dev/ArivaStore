#pragma once

#import <Foundation/Foundation.h>
#import <mach/mach.h>
#import <xpc/xpc.h>

#import <dlfcn.h>
NS_ASSUME_NONNULL_BEGIN
// The registered Mach port is a pipe rendezvous for an anonymous XPC listener.
extern mach_port_t bootstrap_port;
extern kern_return_t bootstrap_check_in(mach_port_t bootstrap, const char *name, mach_port_t *port);
extern kern_return_t bootstrap_look_up(mach_port_t bootstrap, const char *name, mach_port_t *port);
extern xpc_object_t _Nullable xpc_pipe_create_from_port(mach_port_t port, uint32_t flags) XPC_RETURNS_RETAINED;
// Pipe outputs transfer owned objects; use strong out-pointers for ARC.
extern int xpc_pipe_routine(xpc_object_t pipe, xpc_object_t message, xpc_object_t _Nullable __strong * _Nonnull reply);
extern int xpc_pipe_receive(mach_port_t port, xpc_object_t _Nullable __strong * _Nonnull message, uint64_t flags);
extern int xpc_pipe_routine_reply(xpc_object_t reply);
extern void xpc_dictionary_get_audit_token(xpc_object_t dictionary, audit_token_t *token);
// The SDK marks this libxpc entry point unavailable on iOS.
extern pid_t LCXPCConnectionGetPID(xpc_connection_t connection) __asm("_xpc_connection_get_pid");
extern void xpc_connection_kill(xpc_connection_t connection, int signal);

extern void xpc_init_services(void);
// Not linkable on iOS, so resolved at runtime (may be NULL).
static inline xpc_object_t _Nullable LCXPCShmemCreate(void *region, size_t length) {
    typedef xpc_object_t (*fn)(void *, size_t);
    fn f = (fn)dlsym(RTLD_DEFAULT, "xpc_shared_memory_create");
    return f ? f(region, length) : NULL;
}
static inline size_t LCXPCShmemMap(xpc_object_t shmem, void * _Nullable * _Nonnull region) {
    typedef size_t (*fn)(xpc_object_t, void **);
    fn f = (fn)dlsym(RTLD_DEFAULT, "xpc_shared_memory_map");
    return f ? f(shmem, region) : 0;
}
// Fallback bez xpc_shared_memory_*: obiekt pamięci Mach (memory entry) wysyłany jako prawo wysyłania.
static inline BOOL LCShmemSymbolPresent(const char *name) { return dlsym(RTLD_DEFAULT, name) != NULL; }
/// Tworzy memory entry dla [region, region+length). Zwraca MACH_PORT_NULL i ustawia *kr przy błędzie.
static inline mach_port_t LCMakeMemoryEntry(void *region, size_t length, kern_return_t *kr) {
    typedef kern_return_t (*fn)(vm_map_t, unsigned long long *, unsigned long long, vm_prot_t, mach_port_t *, mach_port_t);
    fn f = (fn)dlsym(RTLD_DEFAULT, "mach_make_memory_entry_64");
    if (!f) { *kr = -1; return MACH_PORT_NULL; }
    unsigned long long size = length;
    mach_port_t entry = MACH_PORT_NULL;
    *kr = f(mach_task_self(), &size, (unsigned long long)(uintptr_t)region, VM_PROT_READ | VM_PROT_WRITE | 0x400000 /* MAP_MEM_VM_SHARE */, &entry, MACH_PORT_NULL);
    return *kr == KERN_SUCCESS ? entry : MACH_PORT_NULL;
}
static inline xpc_object_t _Nullable LCXPCMachSend(mach_port_t port) {
    typedef xpc_object_t (*fn)(mach_port_t);
    fn f = (fn)dlsym(RTLD_DEFAULT, "xpc_mach_send_create");
    return f ? f(port) : NULL;
}
static inline mach_port_t LCXPCMachSendCopy(xpc_object_t obj) {
    typedef mach_port_t (*fn)(xpc_object_t);
    fn f = (fn)dlsym(RTLD_DEFAULT, "xpc_mach_send_copy_right");
    return f ? f(obj) : MACH_PORT_NULL;
}
extern xpc_object_t _Nullable launch_copy_extension_properties_for_pid(pid_t pid) XPC_RETURNS_RETAINED;

@interface NSXPCListenerEndpoint (LCLiveProcessEndpoint)
- (xpc_endpoint_t)_endpoint;
- (void)_setEndpoint:(xpc_endpoint_t)endpoint;
@end

NS_ASSUME_NONNULL_END

extern void launch_extension_check_in_live_4UIKit(void);
