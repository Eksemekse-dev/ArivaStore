#pragma once

#import <Foundation/Foundation.h>

typedef NS_ENUM(int64_t, LCLivePlugInCommand) {
    LCLivePlugInCommandLaunchConfiguration = 1,
    LCLivePlugInCommandError = 2,
    LCLivePlugInCommandConnect = 3,
    LCLivePlugInCommandShareMemory = 4,
    LCLivePlugInCommandMemoryHello = 5,
};

static const NSTimeInterval LCLivePlugInLaunchTimeout = 30;

static inline NSString *LCLivePlugInServiceName(NSString *appGroup, pid_t hostPID) {
    return [NSString stringWithFormat:@"%@.LiveContainer.LivePlugIn-%d", appGroup, hostPID];
}

/// Osobny kanał ArivaStore ↔ aplikacja w oknie (LiveProcess), niezależny od kanału startowego powyżej.
static inline NSString *LCMemoryChannelServiceName(NSString *appGroup, pid_t hostPID) {
    return [NSString stringWithFormat:@"%@.LiveContainer.MemChannel-%d", appGroup, hostPID];
}

@interface LCLivePlugIn : NSObject
@property(nonatomic) pid_t pid;
+ (void)startServer;
/// Uruchamia serwer, do którego łączą się procesy okien (LiveProcess). Wywołaj jak najwcześniej.
+ (void)startMemoryChannel;
/// Eksperyment: udostępnia `megabytes` MB pamięci tego procesu działającej aplikacji w oknie (LiveProcess)
/// i zwraca opis wyniku (zużycie obu procesów przed i po dotknięciu pamięci przez gościa).
+ (void)shareMemoryMB:(int)megabytes completion:(void (^)(NSString *result))completion;
+ (void)resolvePendingRequests;
- (instancetype)initWithUUID:(NSUUID*)identifier configuration:(NSDictionary *)configuration;
@end
