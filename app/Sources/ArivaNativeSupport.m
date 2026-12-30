#import "ArivaNativeSupport.h"
#import <Security/Security.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <errno.h>
#import <fcntl.h>
#import <mach-o/fat.h>
#import <mach-o/loader.h>
#import <objc/message.h>
#import <signal.h>
#import <sys/stat.h>
#import <unistd.h>

#ifndef F_ADDFILESIGS_RETURN
#define F_ADDFILESIGS_RETURN 97
#endif
#ifndef F_CHECK_LV
#define F_CHECK_LV 98
#endif

typedef struct __SecCodeSigner *ArivaSecCodeSignerRef;
typedef struct __SecStaticCode *ArivaSecStaticCodeRef;

typedef OSStatus (*ArivaSecCodeSignerCreateFn)(CFDictionaryRef, uint32_t, ArivaSecCodeSignerRef *);
typedef OSStatus (*ArivaSecStaticCodeCreateFn)(CFURLRef, uint32_t, CFDictionaryRef, ArivaSecStaticCodeRef *);
typedef OSStatus (*ArivaSecCodeSignerAddSignatureWithErrorsFn)(ArivaSecCodeSignerRef, ArivaSecStaticCodeRef, uint32_t, CFErrorRef *);
typedef void *(*ArivaSecTaskCreateFromSelfFn)(CFAllocatorRef);
typedef CFTypeRef (*ArivaSecTaskCopyValueForEntitlementFn)(void *, CFStringRef, CFErrorRef *);

unsigned char Apple_Worldwide_Developer_Relations_Certification_Authority_G3[] = {
  0x30, 0x82, 0x04, 0x51, 0x30, 0x82, 0x03, 0x39, 0xa0, 0x03, 0x02, 0x01,
  0x02, 0x02, 0x10, 0x7c, 0xaf, 0x69, 0x0a, 0x25, 0xb7, 0x39, 0xfe, 0x7b,
  0x9b, 0x44, 0x7a, 0xc1, 0x78, 0xc5, 0xee, 0x30, 0x0d, 0x06, 0x09, 0x2a,
  0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0b, 0x05, 0x00, 0x30, 0x62,
  0x31, 0x0b, 0x30, 0x09, 0x06, 0x03, 0x55, 0x04, 0x06, 0x13, 0x02, 0x55,
  0x53, 0x31, 0x13, 0x30, 0x11, 0x06, 0x03, 0x55, 0x04, 0x0a, 0x13, 0x0a,
  0x41, 0x70, 0x70, 0x6c, 0x65, 0x20, 0x49, 0x6e, 0x63, 0x2e, 0x31, 0x26,
  0x30, 0x24, 0x06, 0x03, 0x55, 0x04, 0x0b, 0x13, 0x1d, 0x41, 0x70, 0x70,
  0x6c, 0x65, 0x20, 0x43, 0x65, 0x72, 0x74, 0x69, 0x66, 0x69, 0x63, 0x61,
  0x74, 0x69, 0x6f, 0x6e, 0x20, 0x41, 0x75, 0x74, 0x68, 0x6f, 0x72, 0x69,
  0x74, 0x79, 0x31, 0x16, 0x30, 0x14, 0x06, 0x03, 0x55, 0x04, 0x03, 0x13,
  0x0d, 0x41, 0x70, 0x70, 0x6c, 0x65, 0x20, 0x52, 0x6f, 0x6f, 0x74, 0x20,
  0x43, 0x41, 0x30, 0x1e, 0x17, 0x0d, 0x32, 0x30, 0x30, 0x32, 0x31, 0x39,
  0x31, 0x38, 0x31, 0x33, 0x34, 0x37, 0x5a, 0x17, 0x0d, 0x33, 0x30, 0x30,
  0x32, 0x32, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x5a, 0x30, 0x75,
  0x31, 0x44, 0x30, 0x42, 0x06, 0x03, 0x55, 0x04, 0x03, 0x0c, 0x3b, 0x41,
  0x70, 0x70, 0x6c, 0x65, 0x20, 0x57, 0x6f, 0x72, 0x6c, 0x64, 0x77, 0x69,
  0x64, 0x65, 0x20, 0x44, 0x65, 0x76, 0x65, 0x6c, 0x6f, 0x70, 0x65, 0x72,
  0x20, 0x52, 0x65, 0x6c, 0x61, 0x74, 0x69, 0x6f, 0x6e, 0x73, 0x20, 0x43,
  0x65, 0x72, 0x74, 0x69, 0x66, 0x69, 0x63, 0x61, 0x74, 0x69, 0x6f, 0x6e,
  0x20, 0x41, 0x75, 0x74, 0x68, 0x6f, 0x72, 0x69, 0x74, 0x79, 0x31, 0x0b,
  0x30, 0x09, 0x06, 0x03, 0x55, 0x04, 0x0b, 0x0c, 0x02, 0x47, 0x33, 0x31,
  0x13, 0x30, 0x11, 0x06, 0x03, 0x55, 0x04, 0x0a, 0x0c, 0x0a, 0x41, 0x70,
  0x70, 0x6c, 0x65, 0x20, 0x49, 0x6e, 0x63, 0x2e, 0x31, 0x0b, 0x30, 0x09,
  0x06, 0x03, 0x55, 0x04, 0x06, 0x13, 0x02, 0x55, 0x53, 0x30, 0x82, 0x01,
  0x22, 0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01,
  0x01, 0x01, 0x05, 0x00, 0x03, 0x82, 0x01, 0x0f, 0x00, 0x30, 0x82, 0x01,
  0x0a, 0x02, 0x82, 0x01, 0x01, 0x00, 0xd8, 0xf5, 0x89, 0xfc, 0xa8, 0x59,
  0x0b, 0x87, 0xc7, 0x4c, 0x91, 0x2e, 0x2d, 0x56, 0x90, 0xd3, 0x78, 0x1d,
  0xa4, 0x30, 0xe9, 0xa5, 0x48, 0xef, 0x0b, 0x43, 0xbf, 0x2d, 0x84, 0xfb,
  0x24, 0x5d, 0x45, 0x1b, 0xe5, 0xeb, 0x59, 0x36, 0x12, 0x5c, 0x54, 0x64,
  0x9e, 0x6c, 0x62, 0x2d, 0xb4, 0xc6, 0x97, 0xca, 0xcc, 0x3c, 0xf6, 0xd6,
  0x06, 0x91, 0xfc, 0xe5, 0x02, 0xa6, 0x1c, 0x6a, 0xb4, 0x79, 0xd5, 0x67,
  0xcb, 0xac, 0xe9, 0x3f, 0x07, 0x11, 0xe1, 0x84, 0xbc, 0x47, 0x1d, 0x66,
  0x8e, 0x39, 0xa2, 0xe8, 0xb4, 0x49, 0xed, 0x3a, 0xd2, 0xe1, 0x10, 0x60,
  0x7a, 0x8e, 0x93, 0x8c, 0xca, 0xc0, 0xda, 0x0c, 0xc0, 0x83, 0xd0, 0xe3,
  0xf9, 0x91, 0xd6, 0xa7, 0x8c, 0xc8, 0xc1, 0x73, 0xe2, 0xae, 0x46, 0xd1,
  0x62, 0x9d, 0x92, 0xa8, 0x90, 0x60, 0x37, 0x7d, 0x68, 0x96, 0xcd, 0x8d,
  0xe0, 0xfc, 0x9b, 0xfa, 0x78, 0xbb, 0xe3, 0x7b, 0xaf, 0x2d, 0x17, 0xdd,
  0x5b, 0xfe, 0x80, 0x59, 0x23, 0x75, 0x17, 0xb8, 0x12, 0xc1, 0xed, 0x1b,
  0xe5, 0x34, 0xce, 0xfe, 0x22, 0xb5, 0x9e, 0x49, 0xb0, 0xe5, 0x55, 0xbf,
  0x8f, 0x84, 0xa2, 0x3c, 0xa8, 0xba, 0xc5, 0x86, 0x95, 0x16, 0xe4, 0x00,
  0xc9, 0x9f, 0x03, 0xd0, 0xcc, 0xb3, 0x3a, 0x16, 0x7b, 0xd6, 0x05, 0x5c,
  0x9d, 0xeb, 0x47, 0xae, 0x0d, 0xb5, 0x2d, 0x8c, 0x0e, 0x69, 0x4d, 0x40,
  0xd0, 0x4b, 0x4c, 0x3b, 0x04, 0x9e, 0x8d, 0x21, 0xb1, 0xac, 0x2e, 0x43,
  0x54, 0x30, 0xce, 0xc1, 0x8a, 0x86, 0x94, 0x98, 0x4b, 0xdf, 0x6a, 0x0d,
  0x3f, 0xfe, 0xfb, 0x1c, 0xae, 0x97, 0x17, 0xc2, 0x78, 0x0a, 0x30, 0xe0,
  0x5f, 0x1f, 0x54, 0x3b, 0x49, 0xb7, 0x25, 0x00, 0x1a, 0x37, 0x82, 0xd2,
  0x56, 0x97, 0xa5, 0x52, 0x49, 0x7c, 0x60, 0x38, 0x9b, 0xef, 0x02, 0x03,
  0x01, 0x00, 0x01, 0xa3, 0x81, 0xef, 0x30, 0x81, 0xec, 0x30, 0x12, 0x06,
  0x03, 0x55, 0x1d, 0x13, 0x01, 0x01, 0xff, 0x04, 0x08, 0x30, 0x06, 0x01,
  0x01, 0xff, 0x02, 0x01, 0x00, 0x30, 0x1f, 0x06, 0x03, 0x55, 0x1d, 0x23,
  0x04, 0x18, 0x30, 0x16, 0x80, 0x14, 0x2b, 0xd0, 0x69, 0x47, 0x94, 0x76,
  0x09, 0xfe, 0xf4, 0x6b, 0x8d, 0x2e, 0x40, 0xa6, 0xf7, 0x47, 0x4d, 0x7f,
  0x08, 0x5e, 0x30, 0x44, 0x06, 0x08, 0x2b, 0x06, 0x01, 0x05, 0x05, 0x07,
  0x01, 0x01, 0x04, 0x38, 0x30, 0x36, 0x30, 0x34, 0x06, 0x08, 0x2b, 0x06,
  0x01, 0x05, 0x05, 0x07, 0x30, 0x01, 0x86, 0x28, 0x68, 0x74, 0x74, 0x70,
  0x3a, 0x2f, 0x2f, 0x6f, 0x63, 0x73, 0x70, 0x2e, 0x61, 0x70, 0x70, 0x6c,
  0x65, 0x2e, 0x63, 0x6f, 0x6d, 0x2f, 0x6f, 0x63, 0x73, 0x70, 0x30, 0x33,
  0x2d, 0x61, 0x70, 0x70, 0x6c, 0x65, 0x72, 0x6f, 0x6f, 0x74, 0x63, 0x61,
  0x30, 0x2e, 0x06, 0x03, 0x55, 0x1d, 0x1f, 0x04, 0x27, 0x30, 0x25, 0x30,
  0x23, 0xa0, 0x21, 0xa0, 0x1f, 0x86, 0x1d, 0x68, 0x74, 0x74, 0x70, 0x3a,
  0x2f, 0x2f, 0x63, 0x72, 0x6c, 0x2e, 0x61, 0x70, 0x70, 0x6c, 0x65, 0x2e,
  0x63, 0x6f, 0x6d, 0x2f, 0x72, 0x6f, 0x6f, 0x74, 0x2e, 0x63, 0x72, 0x6c,
  0x30, 0x1d, 0x06, 0x03, 0x55, 0x1d, 0x0e, 0x04, 0x16, 0x04, 0x14, 0x09,
  0xfe, 0xc0, 0x15, 0x90, 0xf9, 0xaf, 0x64, 0x0a, 0x92, 0x12, 0xb9, 0x26,
  0x28, 0x63, 0x0c, 0x97, 0xec, 0xa7, 0xb2, 0x30, 0x0e, 0x06, 0x03, 0x55,
  0x1d, 0x0f, 0x01, 0x01, 0xff, 0x04, 0x04, 0x03, 0x02, 0x01, 0x06, 0x30,
  0x10, 0x06, 0x0a, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x63, 0x64, 0x06, 0x02,
  0x01, 0x04, 0x02, 0x05, 0x00, 0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48,
  0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0b, 0x05, 0x00, 0x03, 0x82, 0x01, 0x01,
  0x00, 0xad, 0x65, 0x13, 0xe8, 0xf6, 0xe0, 0x81, 0x77, 0x44, 0x02, 0x47,
  0x42, 0xbe, 0x5f, 0xa5, 0x39, 0x20, 0xea, 0x62, 0xa9, 0xfd, 0xc5, 0x90,
  0xc9, 0x73, 0x13, 0xd5, 0x9e, 0x9b, 0xd0, 0xaa, 0x0f, 0x8d, 0x8d, 0xcb,
  0xed, 0x01, 0xcf, 0x6c, 0x28, 0x40, 0x5b, 0xc7, 0x55, 0x24, 0x41, 0xf8,
  0xfc, 0xcf, 0xc1, 0xb5, 0x23, 0xe9, 0xdc, 0xec, 0xf1, 0x6f, 0xca, 0x80,
  0x1d, 0x77, 0xc2, 0xc4, 0x61, 0x49, 0x25, 0x67, 0xaf, 0x0f, 0xca, 0x39,
  0x25, 0xad, 0xd3, 0xe3, 0x7a, 0xcc, 0x33, 0x28, 0x0d, 0x0e, 0x2e, 0xa1,
  0x57, 0x40, 0x73, 0xfa, 0xe6, 0x5c, 0xae, 0x06, 0x51, 0x29, 0xed, 0xe3,
  0x85, 0x0c, 0x4f, 0x61, 0xdc, 0x32, 0x16, 0x8b, 0x77, 0xd0, 0x44, 0xca,
  0x5d, 0x72, 0x03, 0x31, 0x46, 0x9c, 0xae, 0x9b, 0x40, 0x1a, 0xfa, 0xf4,
  0xe0, 0xd3, 0x3e, 0xfa, 0x2f, 0x8c, 0x66, 0x9f, 0x97, 0xc4, 0x54, 0x59,
  0xef, 0xd2, 0x48, 0xf4, 0x07, 0x99, 0x49, 0x60, 0x59, 0x19, 0xc7, 0xdd,
  0x94, 0xd1, 0xc0, 0xc1, 0x6c, 0x7f, 0x78, 0x21, 0xef, 0x0c, 0xeb, 0x3b,
  0x6c, 0x99, 0x82, 0x4b, 0x52, 0x60, 0x38, 0xb5, 0x39, 0x82, 0x6d, 0xec,
  0x52, 0x31, 0x53, 0xbe, 0x0f, 0x91, 0x4c, 0x49, 0x49, 0x74, 0x8f, 0xa6,
  0x51, 0xcb, 0x84, 0x47, 0x4e, 0x1d, 0x75, 0x27, 0x6e, 0xbd, 0xf9, 0xd2,
  0x5c, 0xf3, 0x7f, 0xc2, 0x6c, 0x0b, 0x09, 0x36, 0xe2, 0x64, 0xe4, 0xc2,
  0x37, 0x03, 0x14, 0x19, 0xd5, 0xea, 0x6a, 0x94, 0xaa, 0xa9, 0xdb, 0xfe,
  0xf6, 0x9a, 0x08, 0x67, 0x8b, 0xef, 0x2b, 0xb8, 0xaa, 0x17, 0x49, 0x83,
  0xaf, 0xcf, 0xcb, 0xbc, 0xe9, 0xcf, 0xea, 0x95, 0x71, 0xb0, 0xb4, 0x45,
  0xa2, 0xcc, 0xe5, 0x87, 0xaa, 0x0a, 0xc3, 0x41, 0x3a, 0x79, 0x5c, 0xda,
  0x50, 0x34, 0x9d, 0x95, 0x3b
};
unsigned int Apple_Worldwide_Developer_Relations_Certification_Authority_G3_len = 1109;

static NSError *arivaSecurityError(OSStatus status, NSString *operation) {
    NSString *msg = CFBridgingRelease(SecCopyErrorMessageString(status, NULL));
    NSString *desc = [NSString stringWithFormat:@"%@ (%@)", operation, msg ?: @(status)];
    return [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:@{NSLocalizedDescriptionKey: desc}];
}

static void *arivaSecurityHandle(void) {
    static void *handle = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        handle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY | RTLD_GLOBAL);
        if (!handle) {
            handle = RTLD_DEFAULT;
        }
    });
    return handle;
}

static void installAppleWWDRG3IfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSData *certData = [NSData dataWithBytesNoCopy:(void *)Apple_Worldwide_Developer_Relations_Certification_Authority_G3
                                                length:sizeof(Apple_Worldwide_Developer_Relations_Certification_Authority_G3)
                                          freeWhenDone:NO];
        SecCertificateRef cert = SecCertificateCreateWithData(NULL, (__bridge CFDataRef)certData);
        if (cert) {
            NSDictionary *query = @{
                (__bridge id)kSecClass: (__bridge id)kSecClassCertificate,
                (__bridge id)kSecValueRef: (__bridge id)cert
            };
            OSStatus status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
            if (status != errSecSuccess && status != errSecDuplicateItem) {
                NSLog(@"[ArivaSigner] WWDR G3 SecItemAdd status: %d", (int)status);
            }
            CFRelease(cert);
        }
    });
}

static BOOL isSignableMachO(NSURL *url) {
    FILE *fp = fopen(url.fileSystemRepresentation, "rb");
    if (!fp) return NO;
    struct mach_header_64 hdr;
    size_t n = fread(&hdr, 1, sizeof(hdr), fp);
    fclose(fp);
    if (n >= sizeof(uint32_t) && (hdr.magic == FAT_CIGAM || hdr.magic == FAT_MAGIC)) {
        return YES;
    }
    return n == sizeof(hdr) && hdr.magic == MH_MAGIC_64 && hdr.cputype == CPU_TYPE_ARM64;
}

static NSArray<NSURL *> *collectSignableMachOFiles(NSURL *bundleURL, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    __block NSError *enumErr = nil;
    NSDirectoryEnumerator<NSURL *> *enumerator = [fm enumeratorAtURL:bundleURL
                                        includingPropertiesForKeys:@[NSURLIsRegularFileKey]
                                                           options:NSDirectoryEnumerationSkipsHiddenFiles
                                                      errorHandler:^BOOL(NSURL * _Nonnull u, NSError * _Nonnull e) {
        enumErr = e;
        return NO;
    }];
    NSMutableArray<NSURL *> *files = [NSMutableArray array];
    for (NSURL *url in enumerator) {
        NSNumber *isFile = nil;
        if (![url getResourceValue:&isFile forKey:NSURLIsRegularFileKey error:error]) {
            return nil;
        }
        if (isFile.boolValue && isSignableMachO(url)) {
            [files addObject:url];
        }
    }
    if (enumErr) {
        if (error) *error = enumErr;
        return nil;
    }
    [files sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        NSComparisonResult depth = [@(b.pathComponents.count) compare:@(a.pathComponents.count)];
        return depth == NSOrderedSame ? [a.path compare:b.path] : depth;
    }];
    return files;
}

static NSError *applySecSignatureToFile(NSURL *fileURL, NSDictionary *parameters) {
    void *sec = arivaSecurityHandle();
    ArivaSecCodeSignerCreateFn signerCreate = (ArivaSecCodeSignerCreateFn)dlsym(sec, "SecCodeSignerCreate");
    ArivaSecStaticCodeCreateFn staticCreate = (ArivaSecStaticCodeCreateFn)dlsym(sec, "SecStaticCodeCreateWithPathAndAttributes");
    ArivaSecCodeSignerAddSignatureWithErrorsFn addSig = (ArivaSecCodeSignerAddSignatureWithErrorsFn)dlsym(sec, "SecCodeSignerAddSignatureWithErrors");

    if (!signerCreate || !staticCreate || !addSig) {
        return [NSError errorWithDomain:@"ArivaSecuritySigner"
                                   code:-1
                               userInfo:@{NSLocalizedDescriptionKey: @"Brak natywnych symboli SecCodeSigner w Security.framework."}];
    }

    ArivaSecCodeSignerRef signer = NULL;
    OSStatus status = signerCreate((__bridge CFDictionaryRef)parameters, 0, &signer);
    if (status != errSecSuccess || !signer) {
        return arivaSecurityError(status, @"SecCodeSignerCreate nie powiodło się");
    }

    ArivaSecStaticCodeRef code = NULL;
    status = staticCreate((__bridge CFURLRef)fileURL, 0, (__bridge CFDictionaryRef)@{}, &code);
    if (status != errSecSuccess || !code) {
        CFRelease(signer);
        return arivaSecurityError(status, @"Nie można otworzyć pliku Mach-O do podpisania");
    }

    CFErrorRef cfErr = NULL;
    status = addSig(signer, code, 0, &cfErr);
    if (status == errSecInternalComponent) {
        installAppleWWDRG3IfNeeded();
        if (cfErr) { CFRelease(cfErr); cfErr = NULL; }
        status = addSig(signer, code, 0, &cfErr);
    }

    NSError *err = CFBridgingRelease(cfErr);
    CFRelease(code);
    CFRelease(signer);
    return status == errSecSuccess ? nil : (err ?: arivaSecurityError(status, @"Błąd podpisywania pliku Mach-O"));
}

static NSError *signSingleFileAtomic(NSURL *fileURL, NSDictionary *parameters) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *tmpDir = [fileURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:
                     [@".ariva-sign-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSError *err = nil;
    if (![fm createDirectoryAtURL:tmpDir withIntermediateDirectories:NO attributes:nil error:&err]) {
        return err;
    }
    NSURL *copyURL = [tmpDir URLByAppendingPathComponent:fileURL.lastPathComponent isDirectory:NO];
    if ([fm copyItemAtURL:fileURL toURL:copyURL error:&err]) {
        err = applySecSignatureToFile(copyURL, parameters);
        if (!err && rename(copyURL.fileSystemRepresentation, fileURL.fileSystemRepresentation) != 0) {
            err = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:@{
                NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Nie można podmienić pliku %@: %s", fileURL.lastPathComponent, strerror(errno)]
            }];
        }
    }
    [fm removeItemAtURL:tmpDir error:nil];
    return err;
}

@implementation ArivaSecuritySigner

+ (nullable NSString *)ownTeamIdentifier {
    void *sec = arivaSecurityHandle();
    ArivaSecTaskCreateFromSelfFn taskFromSelf = (ArivaSecTaskCreateFromSelfFn)dlsym(sec, "SecTaskCreateFromSelf");
    ArivaSecTaskCopyValueForEntitlementFn copyEntitlement = (ArivaSecTaskCopyValueForEntitlementFn)dlsym(sec, "SecTaskCopyValueForEntitlement");
    if (taskFromSelf && copyEntitlement) {
        void *task = taskFromSelf(NULL);
        if (task) {
            CFErrorRef err = NULL;
            CFTypeRef val = copyEntitlement(task, CFSTR("com.apple.developer.team-identifier"), &err);
            if (err) CFRelease(err);
            CFRelease(task);
            if (val && CFGetTypeID(val) == CFStringGetTypeID()) {
                return CFBridgingRelease(val);
            }
            if (val) CFRelease(val);
        }
    }

    NSURL *provURL = [NSBundle.mainBundle URLForResource:@"embedded" withExtension:@"mobileprovision"];
    NSData *provData = provURL ? [NSData dataWithContentsOfURL:provURL] : nil;
    if (provData) {
        NSData *startTag = [@"<?xml" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *endTag = [@"</plist>" dataUsingEncoding:NSUTF8StringEncoding];
        NSRange startRange = [provData rangeOfData:startTag options:0 range:NSMakeRange(0, provData.length)];
        NSRange endRange = [provData rangeOfData:endTag options:0 range:NSMakeRange(0, provData.length)];
        if (startRange.location != NSNotFound && endRange.location != NSNotFound && startRange.location < endRange.location) {
            NSData *xml = [provData subdataWithRange:NSMakeRange(startRange.location, NSMaxRange(endRange) - startRange.location)];
            id plist = [NSPropertyListSerialization propertyListWithData:xml options:0 format:NULL error:nil];
            if ([plist isKindOfClass:NSDictionary.class]) {
                NSArray *teams = plist[@"TeamIdentifier"];
                if ([teams.firstObject isKindOfClass:NSString.class]) {
                    return teams.firstObject;
                }
            }
        }
    }
    return nil;
}

+ (BOOL)signGuestBundleAtURL:(NSURL *)bundleURL
                     p12Data:(NSData *)p12Data
                    password:(NSString *)password
                       error:(NSError * _Nullable * _Nullable)error {
    installAppleWWDRG3IfNeeded();

    CFArrayRef items = NULL;
    NSDictionary *importOptions = @{ (__bridge id)kSecImportExportPassphrase: password ?: @"" };
    OSStatus status = SecPKCS12Import((__bridge CFDataRef)p12Data, (__bridge CFDictionaryRef)importOptions, &items);
    if (status != errSecSuccess || !items || CFArrayGetCount(items) == 0) {
        if (error) *error = arivaSecurityError(status, @"Nie można zaimportować certyfikatu PKCS#12");
        if (items) CFRelease(items);
        return NO;
    }

    NSDictionary *firstItem = (__bridge NSDictionary *)CFArrayGetValueAtIndex(items, 0);
    SecIdentityRef identity = (__bridge SecIdentityRef)firstItem[(__bridge id)kSecImportItemIdentity];
    if (!identity) {
        CFRelease(items);
        if (error) {
            *error = [NSError errorWithDomain:@"ArivaSecuritySigner"
                                         code:errSecItemNotFound
                                     userInfo:@{NSLocalizedDescriptionKey: @"Certyfikat .p12 nie zawiera tożsamości podpisującej."}];
        }
        return NO;
    }
    CFRetain(identity);
    CFRelease(items);

    void *sec = arivaSecurityHandle();
    CFStringRef const *idKeyPtr = (CFStringRef const *)dlsym(sec, "kSecCodeSignerIdentity");
    CFStringRef const *identKeyPtr = (CFStringRef const *)dlsym(sec, "kSecCodeSignerIdentifier");
    id signerIdentityKey = idKeyPtr ? (__bridge id)(*idKeyPtr) : @"signer";
    id signerIdentifierKey = identKeyPtr ? (__bridge id)(*identKeyPtr) : @"identifier";

    NSString *hostBundleID = NSBundle.mainBundle.bundleIdentifier ?: @"dev.eksemekse.arivastore";
    NSDictionary *parameters = @{
        signerIdentityKey: CFBridgingRelease(identity),
        signerIdentifierKey: hostBundleID
    };

    NSError *enumErr = nil;
    NSArray<NSURL *> *files = collectSignableMachOFiles(bundleURL, &enumErr);
    if (!files || files.count == 0) {
        if (error) {
            *error = enumErr ?: [NSError errorWithDomain:@"ArivaSecuritySigner"
                                                    code:-2
                                                userInfo:@{NSLocalizedDescriptionKey: @"Nie znaleziono plików Mach-O do podpisania w pakiecie .app."}];
        }
        return NO;
    }

    for (NSURL *fileURL in files) {
        @autoreleasepool {
            NSError *signErr = signSingleFileAtomic(fileURL, parameters);
            if (signErr) {
                if (error) *error = signErr;
                return NO;
            }
        }
    }
    return YES;
}

+ (BOOL)verifyExecutableSignatureAtPath:(NSString *)path
                           errorMessage:(NSString * _Nullable * _Nullable)errorMessage {
    int fd = open(path.fileSystemRepresentation, O_RDONLY);
    if (fd < 0) {
        if (errorMessage) {
            *errorMessage = [NSString stringWithFormat:@"Nie można otworzyć pliku %@ (%s)", path.lastPathComponent, strerror(errno)];
        }
        return NO;
    }

    off_t sliceOffset = 0;
    struct mach_header_64 hdr;
    if (pread(fd, &hdr, sizeof(hdr), 0) != sizeof(hdr)) {
        close(fd);
        if (errorMessage) *errorMessage = @"Plik binarny jest zbyt mały lub uszkodzony.";
        return NO;
    }

    if (hdr.magic == FAT_CIGAM || hdr.magic == FAT_MAGIC) {
        struct fat_header fhdr;
        memcpy(&fhdr, &hdr, sizeof(fhdr));
        uint32_t nfat = OSSwapBigToHostInt32(fhdr.nfat_arch);
        BOOL foundArm64 = NO;
        for (uint32_t i = 0; i < nfat && i < 16; i++) {
            struct fat_arch arch;
            if (pread(fd, &arch, sizeof(arch), sizeof(struct fat_header) + i * sizeof(struct fat_arch)) != sizeof(arch)) {
                break;
            }
            if ((cpu_type_t)OSSwapBigToHostInt32(arch.cputype) == CPU_TYPE_ARM64) {
                sliceOffset = (off_t)OSSwapBigToHostInt32(arch.offset);
                if (pread(fd, &hdr, sizeof(hdr), sliceOffset) == sizeof(hdr)) {
                    foundArm64 = YES;
                }
                break;
            }
        }
        if (!foundArm64) {
            close(fd);
            if (errorMessage) *errorMessage = @"Brak architektury arm64 w pliku FAT Mach-O.";
            return NO;
        }
    }

    if (hdr.magic != MH_MAGIC_64 || hdr.cputype != CPU_TYPE_ARM64) {
        close(fd);
        if (errorMessage) *errorMessage = @"Plik nie jest 64-bitowym Mach-O arm64.";
        return NO;
    }

    uint32_t cmdsSize = hdr.sizeofcmds;
    if (cmdsSize == 0 || cmdsSize > 1024 * 1024) {
        close(fd);
        if (errorMessage) *errorMessage = @"Nieprawidłowy rozmiar nagłówka load commands.";
        return NO;
    }

    uint8_t *cmdsBuf = malloc(cmdsSize);
    if (!cmdsBuf || pread(fd, cmdsBuf, cmdsSize, sliceOffset + sizeof(struct mach_header_64)) != (ssize_t)cmdsSize) {
        free(cmdsBuf);
        close(fd);
        if (errorMessage) *errorMessage = @"Nie udało się odczytać load commands.";
        return NO;
    }

    uint32_t csOff = 0;
    uint32_t csSize = 0;
    uint32_t pos = 0;
    for (uint32_t i = 0; i < hdr.ncmds && pos + sizeof(struct load_command) <= cmdsSize; i++) {
        struct load_command *lc = (struct load_command *)(cmdsBuf + pos);
        if (lc->cmdsize < sizeof(struct load_command) || pos + lc->cmdsize > cmdsSize) break;
        if (lc->cmd == LC_CODE_SIGNATURE && lc->cmdsize >= sizeof(struct linkedit_data_command)) {
            struct linkedit_data_command *cs = (struct linkedit_data_command *)lc;
            csOff = cs->dataoff;
            csSize = cs->datasize;
            break;
        }
        pos += lc->cmdsize;
    }
    free(cmdsBuf);

    if (csOff == 0 || csSize < 16) {
        close(fd);
        if (errorMessage) *errorMessage = @"Brak sekcji LC_CODE_SIGNATURE w pliku.";
        return NO;
    }

    struct {
        uint32_t magic;
        uint32_t length;
        uint32_t count;
    } csBlobHdr;
    if (pread(fd, &csBlobHdr, sizeof(csBlobHdr), sliceOffset + csOff) != sizeof(csBlobHdr)) {
        close(fd);
        if (errorMessage) *errorMessage = @"Nie udało się odczytać nagłówka podpisu kodu.";
        return NO;
    }

    uint32_t csMagic = OSSwapBigToHostInt32(csBlobHdr.magic);
    if (csMagic != 0xfade0cc0 /* CSMAGIC_EMBEDDED_SIGNATURE */) {
        close(fd);
        if (errorMessage) {
            *errorMessage = [NSString stringWithFormat:@"Nieprawidłowy podpis Mach-O (magic=0x%08x, oczekiwano 0xfade0cc0).", csMagic];
        }
        return NO;
    }

    uint32_t blobCount = OSSwapBigToHostInt32(csBlobHdr.count);
    BOOL hasCodeDir = NO;
    BOOL hasCMS = NO;
    for (uint32_t i = 0; i < blobCount && i < 32; i++) {
        struct {
            uint32_t type;
            uint32_t offset;
        } slot;
        off_t slotOff = sliceOffset + csOff + sizeof(csBlobHdr) + i * sizeof(slot);
        if (pread(fd, &slot, sizeof(slot), slotOff) != sizeof(slot)) break;
        uint32_t slotType = OSSwapBigToHostInt32(slot.type);
        if (slotType == 0 /* CSSLOT_CODEDIRECTORY */) {
            hasCodeDir = YES;
        }
        if (slotType == 0x10000 /* CSSLOT_SIGNATURESLOT */) {
            hasCMS = YES;
        }
    }
    close(fd);

    if (!hasCodeDir || !hasCMS) {
        if (errorMessage) {
            *errorMessage = @"Podpis Mach-O nie zawiera wymaganego CodeDirectory lub certyfikatu CMS.";
        }
        return NO;
    }



    return YES;
}

@end

@implementation ArivaNativeLauncher

+ (void)relaunchArivaWithURL:(NSURL *)url
                  completion:(void (^)(BOOL success, NSString * _Nullable errorMessage))completion {
    Class workspaceCls = NSClassFromString(@"LSApplicationWorkspace");
    Class openConfigCls = NSClassFromString(@"_LSOpenConfiguration");
    SEL defaultSel = NSSelectorFromString(@"defaultWorkspace");
    SEL openCfgSel = NSSelectorFromString(@"openApplicationWithBundleIdentifier:configuration:completionHandler:");
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;

    if (!workspaceCls || !bundleID || ![workspaceCls respondsToSelector:defaultSel]) {
        completion(NO, @"Natywny launcher iOS (LSApplicationWorkspace) jest niedostępny.");
        return;
    }

    id (*getWorkspace)(Class, SEL) = (id (*)(Class, SEL))objc_msgSend;
    id workspace = getWorkspace(workspaceCls, defaultSel);
    if (!workspace || ![workspace respondsToSelector:openCfgSel]) {
        completion(NO, @"LSApplicationWorkspace nie obsługuje openApplicationWithBundleIdentifier:configuration:.");
        return;
    }

    id config = openConfigCls ? [[openConfigCls alloc] init] : nil;
    if (config && url) {
        void *fbsSym = dlsym(RTLD_DEFAULT, "FBSOpenApplicationOptionKeyPayloadURL");
        NSString *payloadKey = fbsSym ? *((__unsafe_unretained NSString **)fbsSym) : @"__PayloadURL";
        @try {
            [config setValue:@{ payloadKey: url } forKey:@"frontBoardOptions"];
        } @catch (__unused NSException *ex) {}
    }

    void (*openFn)(id, SEL, NSString *, id, void (^)(BOOL, NSError *)) =
        (void (*)(id, SEL, NSString *, id, void (^)(BOOL, NSError *)))[workspace methodForSelector:openCfgSel];

    __block BOOL finished = NO;
    void (^killAndColdBoot)(void) = ^{
        // syscall(SYS_ptrace, PT_DENY_ATTACH, 0, 0, 0) + SIGKILL (identycznie jak LiveContainer)
        __asm__ __volatile__ (
            "mov x0, #31\n"
            "mov x16, #26\n"
            "svc #0x80"
        );
        raise(SIGKILL);
    };

    // Wysyłamy wywołanie natywnego launchera (2 próby jak w LiveContainer, by SpringBoard przeładował proces).
    for (int i = 0; i < 2; i++) {
        openFn(workspace, openCfgSel, bundleID, config, ^(BOOL success, NSError * _Nullable err) {
            if (success) {
                killAndColdBoot();
            } else if (!finished) {
                finished = YES;
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(NO, err.localizedDescription ?: @"SpringBoard odrzucił ponowne uruchomienie aplikacji.");
                });
            }
        });
    }
}

@end

extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);

@implementation ArivaJITStatus

+ (BOOL)isDebugged {
    uint32_t flags = 0;
    // 0 = CS_OPS_STATUS, 0x10000000 = CS_DEBUGGED
    if (csops(getpid(), 0, &flags, sizeof(flags)) != 0) {
        return NO;
    }
    return (flags & 0x10000000) != 0;
}

+ (BOOL)hasGetTaskAllow {
    void *sec = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW);
    ArivaSecTaskCreateFromSelfFn taskFromSelf = (ArivaSecTaskCreateFromSelfFn)dlsym(sec, "SecTaskCreateFromSelf");
    ArivaSecTaskCopyValueForEntitlementFn copyEntitlement = (ArivaSecTaskCopyValueForEntitlementFn)dlsym(sec, "SecTaskCopyValueForEntitlement");
    void *task = (taskFromSelf && copyEntitlement) ? taskFromSelf(NULL) : NULL;
    if (!task) {
        return YES; // nie da się sprawdzić, o wyniku zdecyduje StikDebug
    }
    CFTypeRef value = copyEntitlement(task, CFSTR("get-task-allow"), NULL);
    BOOL allowed = value == kCFBooleanTrue;
    if (value) CFRelease(value);
    CFRelease(task);
    return allowed;
}

@end

@protocol ArivaPrivateExtension <NSObject>
+ (nullable id)extensionWithIdentifier:(NSString *)identifier error:(NSError **)error;
- (void)beginExtensionRequestWithInputItems:(NSArray *)items completion:(void (^)(NSUUID *identifier))completion;
- (void)setRequestCompletionBlock:(void (^)(NSUUID *identifier, NSArray *items))block;
- (void)setRequestCancellationBlock:(void (^)(NSUUID *identifier, NSError *error))block;
- (void)setRequestInterruptionBlock:(void (^)(NSUUID *identifier))block;
@end

@implementation ArivaExtensionRunner

+ (void)runExtensionWithIdentifier:(NSString *)identifier
                          userInfo:(NSDictionary *)userInfo
                             reply:(void (^)(NSDictionary * _Nullable, NSString * _Nullable))reply {
    // Obiekt rozszerzenia musi żyć do końca żądania.
    static NSMutableSet *running;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ running = [NSMutableSet set]; });

    Class<ArivaPrivateExtension> cls = (Class<ArivaPrivateExtension>)NSClassFromString(@"NSExtension");
    NSError *error = nil;
    id<ArivaPrivateExtension> extension = [cls extensionWithIdentifier:identifier error:&error];
    if (!extension) {
        reply(nil, error.localizedDescription ?: @"iOS nie udostępnił rozszerzenia JIT.");
        return;
    }
    @synchronized (running) { [running addObject:extension]; }

    __block BOOL done = NO;
    __weak id weakExtension = extension;
    void (^finish)(NSDictionary *, NSString *) = ^(NSDictionary *result, NSString *message) {
        @synchronized (running) {
            if (done) return;
            done = YES;
            id strongExtension = weakExtension;
            if (strongExtension) [running removeObject:strongExtension];
        }
        reply(result, message);
    };

    [extension setRequestCompletionBlock:^(NSUUID *uuid, NSArray *items) {
        NSExtensionItem *item = items.firstObject;
        finish(item.userInfo, item.userInfo ? nil : @"Rozszerzenie JIT nie zwróciło wyniku.");
    }];
    [extension setRequestCancellationBlock:^(NSUUID *uuid, NSError *cancelError) {
        finish(nil, cancelError.localizedDescription ?: @"Rozszerzenie JIT anulowało żądanie.");
    }];
    [extension setRequestInterruptionBlock:^(NSUUID *uuid) {
        finish(nil, @"Rozszerzenie JIT zostało przerwane przez iOS.");
    }];

    NSExtensionItem *item = [NSExtensionItem new];
    item.userInfo = userInfo;
    [extension beginExtensionRequestWithInputItems:@[item] completion:^(NSUUID *uuid) {
        if (!uuid) finish(nil, @"Nie udało się uruchomić rozszerzenia JIT.");
    }];
}

@end
