// Loaded into /usr/bin/perl: since macOS 15.4 only Apple's own processes may read "Now Playing".
// Prints one JSON line per change; reads "cmd N" and "seek SECONDS" from stdin; exits when stdin closes.
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <errno.h>
#import <signal.h>
#import <stdio.h>

static void (*getInfo)(dispatch_queue_t, void (^)(CFDictionaryRef));
static void (*getPlaying)(dispatch_queue_t, void (^)(Boolean));
static void (*getClient)(dispatch_queue_t, void (^)(id));
static void (*getPID)(dispatch_queue_t, void (^)(int));
static Boolean (*sendCommand)(int, CFDictionaryRef);
static void (*setElapsed)(double);
static NSString *lastArt, *lastLine, *app;

static void emit(NSDictionary *o) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:o options:NSJSONWritingSortedKeys error:nil];
    NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    if (!s || [s isEqualToString:lastLine]) return;
    lastLine = s;
    printf("%s\n", s.UTF8String);
    fflush(stdout);
}

static void refresh(void) {
    dispatch_queue_t q = dispatch_get_main_queue();
    // A page plays in a helper process; its parent is the browser.
    if (getClient) getClient(q, ^(id c) {
        NSString *found = nil;
        for (NSString *k in @[@"parentApplicationBundleIdentifier", @"bundleIdentifier"])
            if (!found.length && [c respondsToSelector:NSSelectorFromString(k)]) found = [c valueForKey:k];
        app = [found isKindOfClass:NSString.class] ? [found copy] : nil;
    });
    getPID(q, ^(int pid) { getPlaying(q, ^(Boolean playing) { getInfo(q, ^(CFDictionaryRef raw) {
        NSDictionary *i = (__bridge NSDictionary *)raw;
        id (^v)(NSString *, Class) = ^id(NSString *k, Class c) {
            id x = i[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:k]];
            return [x isKindOfClass:c] ? x : nil;
        };
        NSString *title = v(@"Title", NSString.class);
        // A paused track stays as long as its app is open; macOS may keep reporting it after the app quits.
        BOOL gone = pid > 0 && kill(pid, 0) != 0 && errno == ESRCH;
        if (!title.length || gone) { lastArt = nil; emit(@{}); return; }
        NSMutableDictionary *o = [@{@"title": title, @"artist": v(@"Artist", NSString.class) ?: @"",
                                    @"playing": @(playing)} mutableCopy];
        NSNumber *dur = v(@"Duration", NSNumber.class), *el = v(@"ElapsedTime", NSNumber.class);
        NSNumber *rate = v(@"PlaybackRate", NSNumber.class);
        NSDate *at = v(@"Timestamp", NSDate.class);
        if (dur && isfinite(dur.doubleValue)) o[@"duration"] = dur;
        if (el && isfinite(el.doubleValue)) o[@"elapsed"] = el;
        if (rate && isfinite(rate.doubleValue)) o[@"rate"] = rate;
        if (app) o[@"app"] = app;
        id num = i[@"kMRMediaRemoteNowPlayingInfoUniqueIdentifier"];
        if (num) o[@"id"] = [num description];
        if (at) o[@"at"] = @(at.timeIntervalSince1970);
        NSData *art = v(@"ArtworkData", NSData.class);
        if (art.length && art.length < 8 << 20) {
            // Send the picture once per picture; "art" always identifies the current one.
            NSString *key = [NSString stringWithFormat:@"%lu-%lu", (unsigned long)art.length, (unsigned long)art.hash];
            o[@"art"] = key;
            if (![key isEqualToString:lastArt]) { lastArt = key; emit(@{@"art": key, @"image": [art base64EncodedStringWithOptions:0]}); }
        }
        emit(o);
    }); }); });
}

// The state settles a moment after an event or a command, so look now and a few more times.
static void refreshSoon(void) {
    static int latest;
    int mine = ++latest;
    refresh();
    for (NSNumber *ms in @[@100, @300, @700, @1500])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms.intValue * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (mine == latest) refresh();
        });
}

__attribute__((visibility("default"))) void chelka_stream(void *perl, void *cv) {
    @autoreleasepool {
        void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        void (*reg)(dispatch_queue_t) = h ? dlsym(h, "MRMediaRemoteRegisterForNowPlayingNotifications") : NULL;
        getInfo = h ? dlsym(h, "MRMediaRemoteGetNowPlayingInfo") : NULL;
        getPlaying = h ? dlsym(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") : NULL;
        getPID = h ? dlsym(h, "MRMediaRemoteGetNowPlayingApplicationPID") : NULL;
        getClient = h ? dlsym(h, "MRMediaRemoteGetNowPlayingClient") : NULL;   // optional
        sendCommand = h ? dlsym(h, "MRMediaRemoteSendCommand") : NULL;
        setElapsed = h ? dlsym(h, "MRMediaRemoteSetElapsedTime") : NULL;
        if (!reg || !getInfo || !getPlaying || !getPID || !sendCommand || !setElapsed) exit(3);
        reg(dispatch_get_main_queue());
        for (NSString *n in @[@"InfoDidChange", @"ApplicationDidChange", @"ApplicationIsPlayingDidChange"])
            [NSNotificationCenter.defaultCenter addObserverForName:[NSString stringWithFormat:@"kMRMediaRemoteNowPlaying%@Notification", n]
                object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *x) { refreshSoon(); }];
        [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *t) { refresh(); }].tolerance = 1;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            char line[128];
            while (fgets(line, sizeof line, stdin)) {
                int c; double s;
                if (sscanf(line, "cmd %d", &c) == 1) dispatch_async(dispatch_get_main_queue(), ^{
                    sendCommand(c, NULL);
                    refreshSoon();   // not every player announces the change
                });
                else if (sscanf(line, "seek %lf", &s) == 1) dispatch_async(dispatch_get_main_queue(), ^{ setElapsed(s); });
            }
            exit(0);
        });
        refresh();
        CFRunLoopRun();
    }
}
