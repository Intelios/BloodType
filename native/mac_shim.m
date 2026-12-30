// The few macOS pieces Blood v0.0.25 has no API for. Each one posts to the window's event queue,
// so nothing here needs a thread or a timer.
#import <AppKit/AppKit.h>
#import <CoreServices/CoreServices.h>
#import <QuartzCore/CAMetalLayer.h>
#include <libproc.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

uint64_t blood_ui_post_event(uint64_t host, uint64_t kind, uint64_t mods, int64_t a, int64_t b);

static uint64_t g_host, g_look_kind, g_files_kind, g_leave_kind;
static FSEventStreamRef g_stream;

@interface BTLookWatcher : NSObject
@end
@implementation BTLookWatcher
- (void)observeValueForKeyPath:(NSString *)k ofObject:(id)o change:(NSDictionary *)c context:(void *)x {
    (void)k; (void)o; (void)c; (void)x;
    blood_ui_post_event(g_host, g_look_kind, 0, 0, 0);
}
- (void)mouseEntered:(NSEvent *)e { (void)e; }
- (void)mouseExited:(NSEvent *)e {
    (void)e;
    if (g_leave_kind) blood_ui_post_event(g_host, g_leave_kind, 0, 0, 0);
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
    if ([view.layer isKindOfClass:CAMetalLayer.class]) {
        CAMetalLayer *ml = (CAMetalLayer *)view.layer;
        ml.maximumDrawableCount = 2;
        ml.opaque = YES;
    }
    for (NSView *sub in view.subviews) use_two_buffers(sub);
}

void bt_shim_start(uint64_t host, uint64_t look_kind, uint64_t files_kind, uint64_t leave_kind) {
    static BTLookWatcher *watcher;
    g_host = host; g_look_kind = look_kind; g_files_kind = files_kind; g_leave_kind = leave_kind;
    if (!watcher) {
        watcher = [BTLookWatcher new];
        [NSApp addObserver:watcher forKeyPath:@"effectiveAppearance" options:0 context:NULL];
        // macOS remembers where the window was and puts it back.
        for (NSWindow *w in NSApp.windows) if (w.canBecomeMainWindow) {
            [w setFrameAutosaveName:@"main"];
            if (w.contentView) {
                use_two_buffers(w.contentView);
                NSTrackingArea *ta = [[NSTrackingArea alloc]
                    initWithRect:NSZeroRect
                         options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect)
                           owner:watcher
                        userInfo:nil];
                [w.contentView addTrackingArea:ta];
            }
            break;
        }
    }
}

static bool is_git_internal_path(const char *path) {
    if (!path) return false;
    const char *hit = strstr(path, "/.git");
    if (!hit) return false;
    const char *rest = hit + 5;
    // Allow /.git (index, config) and /.git/info (exclude) so staging or exclude edits refresh the tree.
    if (rest[0] == '\0' || (rest[0] == '/' && rest[1] == '\0')) return false;
    if (strcmp(rest, "/info") == 0 || strcmp(rest, "/info/") == 0) return false;
    return rest[0] == '/';
}

static void files_changed(ConstFSEventStreamRef s, void *x, size_t n, void *p, const FSEventStreamEventFlags *f, const FSEventStreamEventId *i) {
    (void)s; (void)x; (void)i;
    char **paths = (char **)p;
    bool relevant = (n == 0 || !paths);
    for (size_t k = 0; k < n && !relevant; k++) {
        FSEventStreamEventFlags fl = f ? f[k] : 0;
        if ((fl & (kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged)) != 0 ||
            !is_git_internal_path(paths[k])) {
            relevant = true;
        }
    }
    if (relevant) blood_ui_post_event(g_host, g_files_kind, 0, 0, 0);
}

static dispatch_queue_t bt_fs_queue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        q = dispatch_queue_create("local.bloodtype.fsevents", attr);
    });
    return q;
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
        NSString *nsPath = [NSString stringWithUTF8String:path];
        if (!nsPath) return;
        NSArray *paths = @[ nsPath ];
        // One event per 0.3 s at most, however busy the folder is.
        g_stream = FSEventStreamCreate(NULL, files_changed, NULL, (__bridge CFArrayRef)paths,
                                       kFSEventStreamEventIdSinceNow, 0.3, kFSEventStreamCreateFlagNone);
        if (!g_stream) return;
        FSEventStreamSetDispatchQueue(g_stream, bt_fs_queue());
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

static CGColorSpaceRef bt_srgb_space(void) {
    static CGColorSpaceRef srgb;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB); });
    return srgb;
}

typedef struct {
    const char *name;
    const char *svg;
    uint32_t name_len;
    uint32_t svg_len;
} BTIconEntry;

static int cmp_icon_entry(const void *a, const void *b) {
    const BTIconEntry *ea = (const BTIconEntry *)a;
    const BTIconEntry *eb = (const BTIconEntry *)b;
    size_t min_len = ea->name_len < eb->name_len ? ea->name_len : eb->name_len;
    int c = memcmp(ea->name, eb->name, min_len);
    if (c != 0) return c;
    return (ea->name_len > eb->name_len) - (ea->name_len < eb->name_len);
}

// Draws one icon from icons.pack into `out`, `side` by `side` pixels of straight-alpha RGBA.
// The pack is mmap'd once and indexed for O(log N) lookup; macOS pages in only touched entries.
int32_t bt_shim_icon(const char *name, uint8_t *out, uint64_t len, uint64_t side) {
    static NSData *pack;
    static BTIconEntry *index;
    static size_t index_len;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSBundle.mainBundle pathForResource:@"icons" ofType:@"pack"] ?: @"native/icons.pack";
        pack = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedAlways error:nil];
        if (!pack || !pack.bytes || pack.length == 0) return;
        const char *at = pack.bytes, *end = at + pack.length;
        size_t cap = 640, n = 0;
        BTIconEntry *arr = (BTIconEntry *)malloc(cap * sizeof(BTIconEntry));
        if (!arr) return;
        bool sorted = true;
        while (at < end) {
            const char *space = memchr(at, ' ', (size_t)(end - at));
            const char *line = space ? memchr(space, '\n', (size_t)(end - space)) : NULL;
            if (!line) break;
            size_t size = strtoul(space + 1, NULL, 10);
            if (size > (size_t)(end - line - 1)) break;
            if (n == cap) {
                cap *= 2;
                BTIconEntry *grown = (BTIconEntry *)realloc(arr, cap * sizeof(BTIconEntry));
                if (!grown) break;
                arr = grown;
            }
            arr[n].name = at;
            arr[n].name_len = (uint32_t)(space - at);
            arr[n].svg = line + 1;
            arr[n].svg_len = (uint32_t)size;
            if (n > 0 && cmp_icon_entry(&arr[n - 1], &arr[n]) > 0) sorted = false;
            n++;
            at = line + 1 + size + 1;
        }
        if (!sorted && n > 1) qsort(arr, n, sizeof(BTIconEntry), cmp_icon_entry);
        index = arr;
        index_len = n;
    });
    if (!index || index_len == 0 || !name || len < side * side * 4) return 0;
    size_t want = strlen(name);
    size_t lo = 0, hi = index_len;
    const BTIconEntry *hit = NULL;
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2;
        const BTIconEntry *e = &index[mid];
        size_t min_len = e->name_len < want ? e->name_len : want;
        int c = memcmp(e->name, name, min_len);
        if (c == 0) {
            if (e->name_len == want) { hit = e; break; }
            c = e->name_len < want ? -1 : 1;
        }
        if (c < 0) lo = mid + 1; else hi = mid;
    }
    if (!hit) return 0;
    memset(out, 0, side * side * 4);
    @autoreleasepool {
        NSData *svg = [NSData dataWithBytesNoCopy:(void *)hit->svg length:hit->svg_len freeWhenDone:NO];
        NSImage *image = [[NSImage alloc] initWithData:svg];
        CGContextRef cg = CGBitmapContextCreate(out, side, side, 8, side * 4, bt_srgb_space(), kCGImageAlphaPremultipliedLast);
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

// Draws a tinted macOS SF Symbol into `out` (`side` x `side` straight-alpha RGBA), optically
// centered by inked alpha bounds. Avoids allocating pkg/ui's 4 MiB icon atlas for chrome glyphs.
int32_t bt_shim_symbol(const char *name, uint8_t *out, uint64_t len, uint64_t side,
                       double pt_size, int32_t weight, uint32_t rgb, double scale) {
    if (!name || side == 0 || side > 64 || len < side * side * 4) return 0;
    uint8_t tmp[64 * 64 * 4];
    size_t bpr = (size_t)side * 4u;
    memset(tmp, 0, bpr * (size_t)side);
    memset(out, 0, bpr * (size_t)side);
    @autoreleasepool {
        NSImage *base = [NSImage imageWithSystemSymbolName:@(name) accessibilityDescription:nil];
        if (!base) return 0;
        NSFontWeight nw = weight == 1 ? NSFontWeightMedium
            : (weight == 2 ? NSFontWeightSemibold : (weight >= 3 ? NSFontWeightBold : NSFontWeightRegular));
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:(CGFloat)pt_size weight:nw];
        NSImage *img = [base imageWithSymbolConfiguration:cfg] ?: base;
        CGContextRef cg = CGBitmapContextCreate(tmp, (size_t)side, (size_t)side, 8, bpr, bt_srgb_space(), kCGImageAlphaPremultipliedLast);
        if (!cg) return 0;
        CGContextSetInterpolationQuality(cg, kCGInterpolationHigh);
        CGSize isz = img.size;
        CGFloat dw = (CGFloat)side, dh = (CGFloat)side, dx = 0.0, dy = 0.0;
        if (isz.width > 0.0 && isz.height > 0.0) {
            CGFloat sc = (CGFloat)fmin(((double)side * 0.92) / isz.width, ((double)side * 0.92) / isz.height);
            if (scale > 0.0 && sc > (CGFloat)scale) sc = (CGFloat)scale;
            dw = isz.width * sc;
            dh = isz.height * sc;
            dx = ((CGFloat)side - dw) * 0.5;
            dy = ((CGFloat)side - dh) * 0.5;
        }
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:cg flipped:NO];
        [img drawInRect:NSMakeRect(dx, dy, dw, dh) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
        [NSGraphicsContext restoreGraphicsState];
        CGContextRelease(cg);
    }
    int s = (int)side;
    int min_x = s, min_y = s, max_x = -1, max_y = -1;
    for (int y = 0; y < s; y++) {
        const uint8_t *row = tmp + (size_t)y * bpr;
        for (int x = 0; x < s; x++) {
            if (row[x * 4 + 3] > 8u) {
                if (x < min_x) min_x = x;
                if (x > max_x) max_x = x;
                if (y < min_y) min_y = y;
                if (y > max_y) max_y = y;
            }
        }
    }
    int ox = 0, oy = 0;
    if (max_x >= min_x && max_y >= min_y) {
        ox = ((s - (max_x - min_x + 1)) / 2) - min_x;
        oy = ((s - (max_y - min_y + 1)) / 2) - min_y;
    }
    uint8_t r = (uint8_t)((rgb >> 16) & 0xFFu);
    uint8_t g = (uint8_t)((rgb >> 8) & 0xFFu);
    uint8_t b = (uint8_t)(rgb & 0xFFu);
    for (int y = 0; y < s; y++) {
        int dy = y + oy;
        if (dy < 0 || dy >= s) continue;
        const uint8_t *src = tmp + (size_t)y * bpr;
        uint8_t *dst = out + (size_t)dy * bpr;
        for (int x = 0; x < s; x++) {
            uint8_t a = src[x * 4 + 3];
            if (!a) continue;
            int dx = x + ox;
            if (dx < 0 || dx >= s) continue;
            dst[dx * 4 + 0] = r;
            dst[dx * 4 + 1] = g;
            dst[dx * 4 + 2] = b;
            dst[dx * 4 + 3] = a;
        }
    }
    return 1;
}

// A question with one or two choices and Cancel. Returns 0 or 1 for the choice, 2 for Cancel.
int32_t bt_shim_ask(const char *title, const char *info, const char *first, const char *second) {
    @autoreleasepool {
        NSAlert *a = [NSAlert new];
        a.messageText = (title ? [NSString stringWithUTF8String:title] : nil) ?: @"";
        a.informativeText = (info ? [NSString stringWithUTF8String:info] : nil) ?: @"";
        [a addButtonWithTitle:((first ? [NSString stringWithUTF8String:first] : nil) ?: @"OK")];
        if (second && second[0]) {
            NSString *sec = [NSString stringWithUTF8String:second];
            if (sec) [a addButtonWithTitle:sec].hasDestructiveAction = YES;
        }
        [a addButtonWithTitle:@"Cancel"].keyEquivalent = @"\e";
        NSWindow *back = NSApp.keyWindow;
        NSModalResponse r = [a runModal];
        [back makeKeyWindow];
        if (r == NSAlertFirstButtonReturn) return 0;
        if (second && second[0] && r == NSAlertSecondButtonReturn) return 1;
        return 2;
    }
}
