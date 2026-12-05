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

@interface ArivaNativeLauncher : NSObject

+ (void)relaunchArivaWithURL:(NSURL *)url
                  completion:(void (^)(BOOL success, NSString * _Nullable errorMessage))completion;

+ (void)openAppWithBundleIdentifier:(NSString *)bundleID
                                url:(nullable NSURL *)url
                         completion:(void (^)(BOOL success))completion;

@end

NS_ASSUME_NONNULL_END
