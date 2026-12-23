// The few macOS pieces Blood v0.0.20 has no API for. Each one posts to the window's event queue,
// so nothing here needs a thread or a timer.
#import <AppKit/AppKit.h>
#import <CoreServices/CoreServices.h>
#include <unistd.h>

uint64_t blood_ui_post_event(uint64_t host, uint64_t kind, uint64_t mods, int64_t a, int64_t b);

static uint64_t g_host, g_look_kind, g_files_kind;
static FSEventStreamRef g_stream;

@interface BTLookWatcher : NSObject
@end
@implementation BTLookWatcher
- (void)observeValueForKeyPath:(NSString *)k ofObject:(id)o change:(NSDictionary *)c context:(void *)x {
    (void)k; (void)o; (void)c; (void)x;
    blood_ui_post_event(g_host, g_look_kind, 0, 0, 0);
}
@end

int32_t bt_shim_is_dark(void) {
    NSAppearanceName best = [NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]];
    return [best isEqualToString:NSAppearanceNameDarkAqua];
}

void bt_shim_start(uint64_t host, uint64_t look_kind, uint64_t files_kind) {
    static BTLookWatcher *watcher;
    g_host = host; g_look_kind = look_kind; g_files_kind = files_kind;
    if (!watcher) {
        watcher = [BTLookWatcher new];
        [NSApp addObserver:watcher forKeyPath:@"effectiveAppearance" options:0 context:NULL];
    }
}

static void files_changed(ConstFSEventStreamRef s, void *x, size_t n, void *p, const FSEventStreamEventFlags *f, const FSEventStreamEventId *i) {
    (void)s; (void)x; (void)n; (void)p; (void)f; (void)i;
    blood_ui_post_event(g_host, g_files_kind, 0, 0, 0);
}

// Watches one folder and everything below it, replacing the last one. Empty path: stop watching.
void bt_shim_watch(const char *path) {
    if (g_stream) {
        FSEventStreamStop(g_stream);
        FSEventStreamInvalidate(g_stream);
        FSEventStreamRelease(g_stream);
        g_stream = NULL;
    }
    if (!path || !path[0]) return;
    @autoreleasepool {
        NSArray *paths = @[ @(path) ];
        // One event per 0.3 s at most, however busy the folder is.
        g_stream = FSEventStreamCreate(NULL, files_changed, NULL, (__bridge CFArrayRef)paths,
                                       kFSEventStreamEventIdSinceNow, 0.3, kFSEventStreamCreateFlagNone);
        if (!g_stream) return;
        FSEventStreamSetDispatchQueue(g_stream, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
        FSEventStreamStart(g_stream);
    }
}

// 1 when something other than the shell itself is running in the terminal behind `fd`.
int32_t bt_shim_busy(int32_t fd) {
    pid_t group = tcgetpgrp(fd);
    return group > 0 && group != getsid(group);
}
