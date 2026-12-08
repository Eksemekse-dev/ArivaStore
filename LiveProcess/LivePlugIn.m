//
//  LivePlugIn.m
//  LiveProcess
//
//  Created by Duy Tran on 3/5/25.
//

#import <dlfcn.h>
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#import <mach/mach.h>
#import "../LiveContainer/utils.h"
#import "../LiveContainer/Tweaks/Tweaks.h"
#import "../SideStoreSupport/XPCServer.h"
#import "../LiveContainer/LivePlugInSupport/PrivateXPC.h"
#import "../LiveContainer/LivePlugInSupport/LivePlugInServer.h"
#import "../LiveContainer/LCSharedUtils.h"

static int64_t LCGuestFootprintMB(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return -1;
    return (int64_t)(info.phys_footprint / 1048576);
}

extern size_t os_proc_available_memory(void);

// Experiment: map memory owned by the host and touch every page.
static void LCHandleShareMemory(xpc_object_t event, xpc_connection_t connection) {
    xpc_object_t reply = xpc_dictionary_create_reply(event);
    if (!reply) return;
    xpc_object_t shmem = xpc_dictionary_get_value(event, "shmem");
    int64_t before = LCGuestFootprintMB();
    void *region = NULL;
    size_t length = shmem ? LCXPCShmemMap(shmem, &region) : 0;
    xpc_object_t entryObject = xpc_dictionary_get_value(event, "entry");
    char detail[160] = "no shmem and no entry in message";
    if (!length && entryObject) {
        mach_port_t entry = LCXPCMachSendCopy(entryObject);
        size_t want = (size_t)xpc_dictionary_get_uint64(event, "length");
        vm_address_t address = 0;
        kern_return_t kr = -1;
        if (entry == MACH_PORT_NULL) {
            snprintf(detail, sizeof detail, "entry port missing (xpc_mach_send_copy_right %s)",
                     LCShmemSymbolPresent("xpc_mach_send_copy_right") ? "returned null" : "symbol missing");
        } else if (!want) {
            snprintf(detail, sizeof detail, "length missing");
        } else {
            kr = vm_map(mach_task_self(), &address, want, 0, VM_FLAGS_ANYWHERE, entry, 0, FALSE,
                        VM_PROT_READ | VM_PROT_WRITE, VM_PROT_READ | VM_PROT_WRITE, VM_INHERIT_NONE);
            if (kr == KERN_SUCCESS) {
                region = (void *)address;
                length = want;
            } else {
                snprintf(detail, sizeof detail, "vm_map failed kr=%d (%s)", kr, mach_error_string(kr));
            }
        }
    } else if (!length && shmem) {
        snprintf(detail, sizeof detail, "xpc_shared_memory_map returned 0");
    }
    if (!length || !region) {
        xpc_dictionary_set_string(reply, "error", detail);
    } else {
        int64_t mapped = LCGuestFootprintMB();
        volatile unsigned char sum = 0;
        for (size_t i = 0; i < length; i += 4096) sum += ((volatile unsigned char *)region)[i];
        xpc_dictionary_set_int64(reply, "before", before);
        xpc_dictionary_set_int64(reply, "mapped", mapped);
        xpc_dictionary_set_int64(reply, "after", LCGuestFootprintMB());
        xpc_dictionary_set_int64(reply, "available", (int64_t)(os_proc_available_memory() / 1048576));
    }
    xpc_connection_send_message(connection, reply);
}

static xpc_connection_t memoryChannel;

/// Łączy się z kanałem pamięci ArivaStore (jeśli działa) i obsługuje polecenia, np. udostępnianie pamięci.
void LCStartMemoryChannelClient(pid_t hostPID) {
    NSString *appGroup = LCSharedUtils.appGroupID;
    if (!appGroup.length || hostPID <= 0) return;
    NSString *service = LCMemoryChannelServiceName(appGroup, hostPID);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        for (int attempt = 0; attempt < 120; attempt++) {
            mach_port_t port = MACH_PORT_NULL;
            if (bootstrap_look_up(bootstrap_port, service.UTF8String, &port) == KERN_SUCCESS && MACH_PORT_VALID(port)) {
                xpc_object_t pipe = xpc_pipe_create_from_port(port, 0);
                mach_port_deallocate(mach_task_self(), port);
                xpc_object_t request = xpc_dictionary_create(NULL, NULL, 0);
                xpc_dictionary_set_int64(request, "cmd", LCLivePlugInCommandConnect);
                xpc_object_t reply = nil;
                if (!xpc_pipe_routine(pipe, request, &reply) && reply && xpc_get_type(reply) == XPC_TYPE_DICTIONARY) {
                    audit_token_t audit = {{0}};
                    xpc_dictionary_get_audit_token(reply, &audit);
                    xpc_object_t endpoint = xpc_dictionary_get_value(reply, "listener");
                    if ((pid_t)audit.val[5] == hostPID && endpoint && xpc_get_type(endpoint) == XPC_TYPE_ENDPOINT) {
                        dispatch_queue_t queue = dispatch_queue_create("ariva.memchannel.client", DISPATCH_QUEUE_SERIAL);
                        xpc_connection_t connection = xpc_connection_create_from_endpoint(endpoint);
                        memoryChannel = connection;
                        xpc_connection_set_target_queue(connection, queue);
                        xpc_connection_set_event_handler(connection, ^(xpc_object_t event) {
                            if (xpc_get_type(event) == XPC_TYPE_DICTIONARY &&
                                xpc_dictionary_get_int64(event, "cmd") == LCLivePlugInCommandShareMemory) {
                                LCHandleShareMemory(event, connection);
                            }
                        });
                        xpc_connection_resume(connection);
                        xpc_object_t hello = xpc_dictionary_create(NULL, NULL, 0);
                        xpc_dictionary_set_int64(hello, "cmd", LCLivePlugInCommandMemoryHello);
                        xpc_connection_send_message(connection, hello);
                        return;
                    }
                }
            }
            sleep(1);
        }
    });
}

@interface LivePlugInHandler : NSObject

@end

@implementation LivePlugInHandler
static NSDictionary *retrievedAppInfo;
static xpc_connection_t hostConnection;

+ (NSDictionary *)retrievedAppInfo {
    return retrievedAppInfo;
}

+ (void)reportLivePlugInError:(NSString *)error {
    if (!hostConnection) {
        return;
    }
    xpc_object_t message = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_int64(message, "cmd", LCLivePlugInCommandError);
    xpc_dictionary_set_string(message, "error", error.UTF8String);
    dispatch_semaphore_t delivered = dispatch_semaphore_create(0);
    xpc_connection_send_message_with_reply(hostConnection, message, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(xpc_object_t reply) {
        dispatch_semaphore_signal(delivered);
    });
    dispatch_semaphore_wait(delivered, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC));
}

+ (NSString*)retrieveLaunchConfiguration {
    xpc_object_t properties = launch_copy_extension_properties_for_pid(getpid());
    pid_t expectedHostPID = (pid_t)xpc_dictionary_get_int64(properties, "XPCExtensionHostPID");

    NSString *appGroup = LCSharedUtils.appGroupID;

    NSString *service = LCLivePlugInServiceName(appGroup, expectedHostPID);
    mach_port_t port = MACH_PORT_NULL;
    kern_return_t status = bootstrap_look_up(bootstrap_port, service.UTF8String, &port);
    if (status != KERN_SUCCESS || !MACH_PORT_VALID(port)) {
        if (MACH_PORT_VALID(port)) mach_port_deallocate(mach_task_self(), port);
        return @"bootstrap_look_up failed";
    }
    xpc_object_t pipe = xpc_pipe_create_from_port(port, 0);
    // The pipe retains its own send reference.
    mach_port_deallocate(mach_task_self(), port);

    dispatch_queue_t queue = dispatch_queue_create("com.kdt.livecontainer.liveprocess.launch", DISPATCH_QUEUE_SERIAL);
//    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, LCLiveProcessLaunchTimeout * NSEC_PER_SEC);
    dispatch_time_t deadline = DISPATCH_TIME_FOREVER;
    dispatch_semaphore_t connected = dispatch_semaphore_create(0);
    __block xpc_endpoint_t listenerEndpoint;
    // A pipe routine has no timeout. Bound startup's wait and keep a late reply
    // local to this block, so it cannot revive an abandoned connection.
    dispatch_async(queue, ^{ @autoreleasepool {
        xpc_object_t request = xpc_dictionary_create(NULL, NULL, 0);
        xpc_dictionary_set_int64(request, "cmd", LCLivePlugInCommandConnect);
        xpc_object_t reply = nil;
        int error = xpc_pipe_routine(pipe, request, &reply);
        if (!error && reply && xpc_get_type(reply) == XPC_TYPE_DICTIONARY) {
            audit_token_t audit = {{0}};
            xpc_dictionary_get_audit_token(reply, &audit);
            xpc_object_t endpoint = xpc_dictionary_get_value(reply, "listener");
            if ((pid_t)audit.val[5] == expectedHostPID && endpoint && xpc_get_type(endpoint) == XPC_TYPE_ENDPOINT) {
                listenerEndpoint = endpoint;
            }
        }
        dispatch_semaphore_signal(connected);
    } });
    if (dispatch_semaphore_wait(connected, deadline) != 0 || !listenerEndpoint) {
        return @"Unable to connect to the LiveProcess bootstrap service";
    }
    xpc_connection_t connection = xpc_connection_create_from_endpoint(listenerEndpoint);

    hostConnection = connection;
    xpc_connection_set_target_queue(connection, queue);
    __block BOOL configured = NO;
    __block BOOL acceptingConfiguration = YES;
    xpc_connection_set_event_handler(connection, ^(xpc_object_t event) {
        if (xpc_get_type(event) == XPC_TYPE_ERROR) {
            
            return;
        }
        if (xpc_get_type(event) == XPC_TYPE_DICTIONARY && xpc_dictionary_get_int64(event, "cmd") == LCLivePlugInCommandShareMemory) {
            LCHandleShareMemory(event, connection);
            return;
        }
        
    });
    xpc_connection_resume(connection);
    xpc_object_t message = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_int64(message, "cmd", LCLivePlugInCommandLaunchConfiguration);
    dispatch_semaphore_t received = dispatch_semaphore_create(0);
    __block NSDictionary *configuration;
    xpc_connection_send_message_with_reply(connection, message, queue, ^(xpc_object_t reply) {
        if (!acceptingConfiguration) return;
        if (LCXPCConnectionGetPID(connection) == expectedHostPID && xpc_get_type(reply) == XPC_TYPE_DICTIONARY) {
            size_t length = 0;
            const void *bytes = xpc_dictionary_get_data(reply, "payload", &length);
            if (bytes && length) {
                NSData *data = [NSData dataWithBytes:bytes length:length];
                NSError* err;
                
                NSSet *allowedClasses = [NSSet setWithArray:@[
                    [NSDictionary class],
                    [NSArray class],
                    [NSString class],
                    [NSNumber class],
                    [NSDate class],
                    [NSData class]
                ]];
                
                NSDictionary *payload = [NSKeyedUnarchiver unarchivedObjectOfClasses:allowedClasses
                                                                            fromData:data
                                                                               error:&err];
                
                if ([payload isKindOfClass:NSDictionary.class]) {
                    configuration = payload;
                }
            }
        }
        configured = configuration != nil;
        dispatch_semaphore_signal(received);
    });
    
    if (dispatch_semaphore_wait(received, deadline) != 0) {
        dispatch_sync(queue, ^{
            acceptingConfiguration = NO;
            configured = NO;
            xpc_connection_cancel(connection);
        });
        hostConnection = nil;
        return @"Timed out retrieving LiveProcess launch parameters";
    }
    if (!configuration) {
        xpc_connection_cancel(connection);
        hostConnection = nil;
        return @"LivePlugIn configuration failed";
    }

    retrievedAppInfo = configuration;
    return nil;
}

@end

extern NSString *LCRunGuestExtension(NSDictionary *request, int argc, char *argv[], char *envp[], char *apple[]);

int LivePlugInMain(int argc, char *argv[], char *envp[], char *apple[]) {
    NSString* configError = [LivePlugInHandler retrieveLaunchConfiguration];
    if (configError) {
        [LivePlugInHandler reportLivePlugInError:configError];
        return 1;
    }

    NSDictionary *appInfo = LivePlugInHandler.retrievedAppInfo;

    configError = LCRunGuestExtension(appInfo, argc, argv, envp, apple);
    
    if(configError) {
        [LivePlugInHandler reportLivePlugInError:configError];
    }
    return 1;
}
