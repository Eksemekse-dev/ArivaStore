#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ArivaSecuritySigner : NSObject

+ (nullable NSString *)ownTeamIdentifier;

+ (BOOL)signGuestBundleAtURL:(NSURL *)bundleURL
                     p12Data:(NSData *)p12Data
                    password:(NSString *)password
                       error:(NSError * _Nullable * _Nullable)error;

+ (BOOL)verifyExecutableSignatureAtPath:(NSString *)path
                           errorMessage:(NSString * _Nullable * _Nullable)errorMessage;

@end

@interface ArivaJITStatus : NSObject

/// Czy proces ma flagę CS_DEBUGGED (warunek działania JIT).
+ (BOOL)isDebugged;

/// Czy podpis pozwala podpiąć debugger.
+ (BOOL)hasGetTaskAllow;

@end

@interface ArivaExtensionRunner : NSObject

/// Uruchamia rozszerzenie z paczki aplikacji (prywatne API NSExtension, jak w LiveContainer).
/// `reply` jest wywoływane dokładnie raz, na wątku w tle.
+ (void)runExtensionWithIdentifier:(NSString *)identifier
                          userInfo:(NSDictionary *)userInfo
                             reply:(void (^)(NSDictionary * _Nullable result, NSString * _Nullable errorMessage))reply;

@end

@interface ArivaNativeLauncher : NSObject

+ (void)relaunchArivaWithURL:(NSURL *)url
                  completion:(void (^)(BOOL success, NSString * _Nullable errorMessage))completion;

@end

NS_ASSUME_NONNULL_END
