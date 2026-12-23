// The few macOS pieces Blood v0.0.20 has no API for. Each one posts to the window's event queue,
// so nothing here needs a thread or a timer.
#import <AppKit/AppKit.h>
#import <CoreServices/CoreServices.h>
#import <QuartzCore/CAMetalLayer.h>
#include <libproc.h>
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

// Call before opening the window. Returns 1 when macOS is in dark mode.
//
// Blood can't replace the letter when an accent is picked from the
// press-and-hold popup, so hold to repeat instead. Option+E then E still types an accent.
int32_t bt_shim_prepare(void) {
    // Has to be stored: macOS ignores a registered default here.
    [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"ApplePressAndHoldEnabled"];
    return [[NSUserDefaults.standardUserDefaults stringForKey:@"AppleInterfaceStyle"] isEqualToString:@"Dark"];
}

int32_t bt_shim_is_dark(void) {
    NSAppearanceName best = [NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]];
    return [best isEqualToString:NSAppearanceNameDarkAqua];
}

// Two window buffers instead of three. Each is 4 bytes per pixel: 28 MB on a full 3360x2100 screen.
// Goes through the views because their layers aren't joined up until the first frame.
static void use_two_buffers(NSView *view) {
    if ([view.layer isKindOfClass:CAMetalLayer.class]) ((CAMetalLayer *)view.layer).maximumDrawableCount = 2;
    for (NSView *sub in view.subviews) use_two_buffers(sub);
}

void bt_shim_start(uint64_t host, uint64_t look_kind, uint64_t files_kind) {
    static BTLookWatcher *watcher;
    g_host = host; g_look_kind = look_kind; g_files_kind = files_kind;
    if (!watcher) {
        watcher = [BTLookWatcher new];
        [NSApp addObserver:watcher forKeyPath:@"effectiveAppearance" options:0 context:NULL];
        // macOS remembers where the window was and puts it back.
        for (NSWindow *w in NSApp.windows) if (w.canBecomeMainWindow) {
            [w setFrameAutosaveName:@"main"];
            use_two_buffers(w.contentView);
            break;
        }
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

// The process started most recently by this one: the shell, right after a terminal opens.
int32_t bt_shim_newest_child(void) {
    pid_t kids[1024];
    int n = proc_listchildpids(getpid(), kids, sizeof kids);
    pid_t best = 0;
    uint64_t latest = 0;
    for (int i = 0; i < n && i < 1024; i++) {
        struct proc_bsdinfo p;
        if (proc_pidinfo(kids[i], PROC_PIDTBSDINFO, 0, &p, sizeof p) != sizeof p) continue;
        uint64_t at = p.pbi_start_tvsec * 1000000ull + p.pbi_start_tvusec;
        if (at >= latest) { latest = at; best = kids[i]; }
    }
    return best;
}

// 1 when the terminal belonging to this shell is running something other than the shell.
int32_t bt_shim_busy(int32_t shell) {
    struct proc_bsdinfo p;
    if (shell <= 0 || proc_pidinfo(shell, PROC_PIDTBSDINFO, 0, &p, sizeof p) != sizeof p) return 0;
    return p.e_tpgid != 0 && p.e_tpgid != p.pbi_pgid;
}

// Draws one icon from icons.pack into `out`, `side` by `side` pixels of straight-alpha RGBA.
// The pack is a run of "name length\n<svg>\n". It stays on disk: macOS pages in only what is read.
int32_t bt_shim_icon(const char *name, uint8_t *out, uint64_t len, uint64_t side) {
    static NSData *pack;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSBundle.mainBundle pathForResource:@"icons" ofType:@"pack"] ?: @"native/icons.pack";
        pack = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedAlways error:nil];
    });
    if (len < side * side * 4) return 0;
    const char *at = pack.bytes, *end = at + pack.length;
    size_t want = strlen(name);
    while (at < end) {
        const char *space = memchr(at, ' ', (size_t)(end - at));
        const char *line = space ? memchr(space, '\n', (size_t)(end - space)) : NULL;
        if (!line) return 0;
        size_t size = strtoul(space + 1, NULL, 10);
        if (size > (size_t)(end - line - 1)) return 0;
        if ((size_t)(space - at) == want && memcmp(at, name, want) == 0) {
            @autoreleasepool {
                NSImage *image = [[NSImage alloc] initWithData:[NSData dataWithBytes:line + 1 length:size]];
                CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                CGContextRef cg = CGBitmapContextCreate(out, side, side, 8, side * 4, srgb, kCGImageAlphaPremultipliedLast);
                CGColorSpaceRelease(srgb);
                if (!image || !cg) { CGContextRelease(cg); return 0; }
                [NSGraphicsContext saveGraphicsState];
                NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:cg flipped:NO];
                [image drawInRect:NSMakeRect(0, 0, side, side)];
                [NSGraphicsContext restoreGraphicsState];
                CGContextRelease(cg);
            }
            for (uint8_t *p = out; p < out + side * side * 4; p += 4)
                if (p[3] && p[3] != 255) for (int i = 0; i < 3; i++) p[i] = (uint8_t)MIN(255, p[i] * 255 / p[3]);
            return 1;
        }
        at = line + 1 + size + 1;
    }
    return 0;
}

// A question with one or two choices and Cancel. Returns 0 or 1 for the choice, 2 for Cancel.
int32_t bt_shim_ask(const char *title, const char *info, const char *first, const char *second) {
    @autoreleasepool {
        NSAlert *a = [NSAlert new];
        a.messageText = @(title);
        a.informativeText = @(info);
        [a addButtonWithTitle:@(first)];
        if (second[0]) [a addButtonWithTitle:@(second)].hasDestructiveAction = YES;
        [a addButtonWithTitle:@"Cancel"].keyEquivalent = @"\e";
        NSWindow *back = NSApp.keyWindow;
        NSModalResponse r = [a runModal];
        [back makeKeyWindow];
        if (r == NSAlertFirstButtonReturn) return 0;
        if (second[0] && r == NSAlertSecondButtonReturn) return 1;
        return 2;
    }
}
