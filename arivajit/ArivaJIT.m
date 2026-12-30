// ArivaJIT: biblioteka wstrzykiwana do aplikacji instalowanych przez ArivaStore.
// Przy starcie aplikacji bez debuggera prosi ArivaStore o JIT (arivajit://jit?bundle-id=…).
// ArivaStore uruchamia wtedy aplikację od nowa, już z JIT.

#import <UIKit/UIKit.h>
#import <unistd.h>

int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);

static const uint32_t kCSDebugged = 0x10000000;
static NSString *const kLastRequest = @"ArivaJITLastRequest";

static BOOL arivaDebugged(void) {
    uint32_t flags = 0;
    return csops(getpid(), 0 /* CS_OPS_STATUS */, &flags, sizeof(flags)) == 0 && (flags & kCSDebugged) != 0;
}

static void arivaRequestJIT(void) {
    if (arivaDebugged()) return;
    // Zabezpieczenie przed pętlą, gdyby włączanie JIT się nie udało.
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (now - [defaults doubleForKey:kLastRequest] < 15) return;
    [defaults setDouble:now forKey:kLastRequest];

    NSURLComponents *link = [NSURLComponents new];
    link.scheme = @"arivajit";
    link.host = @"jit";
    link.queryItems = @[[NSURLQueryItem queryItemWithName:@"bundle-id" value:NSBundle.mainBundle.bundleIdentifier]];
    Class applicationClass = NSClassFromString(@"UIApplication");
    UIApplication *application = [applicationClass performSelector:@selector(sharedApplication)];
    [application openURL:link.URL options:@{} completionHandler:nil];
}

__attribute__((constructor)) static void arivaJITLoad(void) {
    if (arivaDebugged()) return;
    // Rozszerzenia nie mogą otwierać adresów.
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    __block id observer = [NSNotificationCenter.defaultCenter
        addObserverForName:UIApplicationDidBecomeActiveNotification
                    object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *note) {
        if (!observer) return;
        [NSNotificationCenter.defaultCenter removeObserver:observer];
        observer = nil;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
            arivaRequestJIT();
        });
    }];
}
