// Basic PAYE Launcher — Native arm64 macOS AppKit / WebKit shim
// Compiled directly by Blood via package.blood (ARC enabled, Apple system frameworks only).

#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

// ---------------------------------------------------------------------------
// Helpers: string conversion & local TCP/HTTP utilities (strictly 127.0.0.1)
// ---------------------------------------------------------------------------

static NSString *ns_from_slice(const uint8_t *ptr, size_t len) {
    if (!ptr || len == 0) {
        return @"";
    }
    NSString *s = [[NSString alloc] initWithBytes:ptr length:len encoding:NSUTF8StringEncoding];
    return s ?: @"";
}

static bool is_loopback_port_available(uint16_t port) {
    if (port < 1024) {
        return false;
    }
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        return false;
    }
    int reuse = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr);

    bool ok = false;
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0) {
        if (listen(fd, 1) == 0) {
            ok = true;
        }
    }
    close(fd);
    return ok;
}

int32_t bpt_find_free_port(uint16_t preferred, uint16_t scan_start, uint16_t scan_end) {
    if (preferred >= 1024 && is_loopback_port_available(preferred)) {
        return (int32_t)preferred;
    }
    if (scan_start < 1024) {
        scan_start = 46730;
    }
    if (scan_end < scan_start) {
        scan_end = scan_start;
    }
    for (uint32_t p = scan_start; p <= (uint32_t)scan_end; p++) {
        if (p == preferred) {
            continue;
        }
        if (is_loopback_port_available((uint16_t)p)) {
            return (int32_t)p;
        }
    }
    return -1;
}

static int64_t monotonic_ms(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (int64_t)tv.tv_sec * 1000LL + (int64_t)(tv.tv_usec / 1000);
}

// Direct POSIX HTTP/1.1 GET strictly to 127.0.0.1:<port> with Host: 127.0.0.1:<port>.
// Bypasses DNS and system HTTP proxies so corporate/VPN configs never break loopback checks.
int32_t bpt_http_get(
    uint16_t port,
    const uint8_t *path_ptr,
    size_t path_len,
    uint8_t *body_ptr,
    size_t body_cap,
    uint64_t *out_len_ptr,
    size_t out_len_count,
    int32_t timeout_ms
) {
    if (out_len_ptr && out_len_count > 0) {
        out_len_ptr[0] = 0;
    }
    if (port == 0 || !path_ptr || path_len == 0 || path_len > 1024) {
        return -1;
    }
    if (timeout_ms <= 0) {
        timeout_ms = 2000;
    }

    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        return -2;
    }
    int nosig = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosig, sizeof(nosig));

    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) {
        fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    }

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr);

    int64_t deadline = monotonic_ms() + (int64_t)timeout_ms;

    int rc = connect(fd, (struct sockaddr *)&addr, sizeof(addr));
    if (rc < 0) {
        if (errno != EINPROGRESS) {
            close(fd);
            return -3;
        }
        int64_t rem = deadline - monotonic_ms();
        if (rem <= 0) {
            close(fd);
            return -4;
        }
        struct pollfd pfd;
        pfd.fd = fd;
        pfd.events = POLLOUT;
        pfd.revents = 0;
        int pr = poll(&pfd, 1, (int)rem);
        if (pr <= 0) {
            close(fd);
            return -4;
        }
        int so_err = 0;
        socklen_t so_len = sizeof(so_err);
        if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &so_err, &so_len) != 0 || so_err != 0) {
            close(fd);
            return -5;
        }
    }

    char path_buf[1025];
    memcpy(path_buf, path_ptr, path_len);
    path_buf[path_len] = '\0';

    char req[1400];
    int req_len = snprintf(
        req,
        sizeof(req),
        "GET %s HTTP/1.1\r\n"
        "Host: 127.0.0.1:%u\r\n"
        "User-Agent: BasicPAYELauncher/1.0\r\n"
        "Accept: */*\r\n"
        "Connection: close\r\n\r\n",
        path_buf,
        (unsigned)port
    );
    if (req_len <= 0 || req_len >= (int)sizeof(req)) {
        close(fd);
        return -6;
    }

    size_t sent = 0;
    while (sent < (size_t)req_len) {
        int64_t rem = deadline - monotonic_ms();
        if (rem <= 0) {
            close(fd);
            return -7;
        }
        struct pollfd pfd = { .fd = fd, .events = POLLOUT, .revents = 0 };
        if (poll(&pfd, 1, (int)rem) <= 0) {
            close(fd);
            return -7;
        }
        ssize_t n = send(fd, req + sent, (size_t)req_len - sent, 0);
        if (n < 0) {
            if (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) {
                continue;
            }
            close(fd);
            return -8;
        }
        sent += (size_t)n;
    }

    size_t raw_cap = 65536;
    uint8_t *raw = (uint8_t *)malloc(raw_cap);
    if (!raw) {
        close(fd);
        return -9;
    }
    size_t raw_len = 0;

    while (raw_len < raw_cap - 1) {
        int64_t rem = deadline - monotonic_ms();
        if (rem <= 0) {
            break;
        }
        struct pollfd pfd = { .fd = fd, .events = POLLIN, .revents = 0 };
        int pr = poll(&pfd, 1, (int)rem);
        if (pr <= 0) {
            break;
        }
        ssize_t n = recv(fd, raw + raw_len, raw_cap - 1 - raw_len, 0);
        if (n < 0) {
            if (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) {
                continue;
            }
            break;
        }
        if (n == 0) {
            break;
        }
        raw_len += (size_t)n;
    }
    close(fd);

    if (raw_len < 12) {
        free(raw);
        return -10;
    }
    raw[raw_len] = '\0';

    int status = -11;
    if (memcmp(raw, "HTTP/", 5) == 0) {
        char *sp = strchr((char *)raw, ' ');
        if (sp) {
            status = (int)strtol(sp + 1, NULL, 10);
        }
    }

    char *hdr_end = strstr((char *)raw, "\r\n\r\n");
    if (hdr_end) {
        uint8_t *bstart = (uint8_t *)(hdr_end + 4);
        size_t blen = raw_len - (size_t)(bstart - raw);
        if (body_ptr && body_cap > 0) {
            size_t to_copy = blen < body_cap ? blen : body_cap;
            if (to_copy > 0) {
                memcpy(body_ptr, bstart, to_copy);
            }
            if (out_len_ptr && out_len_count > 0) {
                out_len_ptr[0] = (uint64_t)to_copy;
            }
        }
    }

    free(raw);
    return (int32_t)status;
}

// ---------------------------------------------------------------------------
// Missing App Alert (standalone modal before main UI starts)
// ---------------------------------------------------------------------------

int32_t bpt_show_missing_app_alert(const uint8_t *msg_ptr, size_t msg_len) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp activateIgnoringOtherApps:YES];

        NSString *detail = ns_from_slice(msg_ptr, msg_len);
        NSAlert *alert = [[NSAlert alloc] init];
        alert.alertStyle = NSAlertStyleWarning;
        alert.messageText = @"HMRC Basic PAYE Tools Not Found";
        alert.informativeText = detail.length > 0
            ? detail
            : @"Basic PAYE Launcher runs HMRC's official Basic PAYE Tools engine inside a native Apple Silicon window.\n\nPlease install HMRC Basic PAYE Tools in /Applications first, then reopen Basic PAYE Launcher.";
        [alert addButtonWithTitle:@"Download from GOV.UK"];
        [alert addButtonWithTitle:@"Quit"];

        NSModalResponse resp = [alert runModal];
        if (resp == NSAlertFirstButtonReturn) {
            NSURL *url = [NSURL URLWithString:@"https://www.gov.uk/basic-paye-tools"];
            if (url) {
                [[NSWorkspace sharedWorkspace] openURL:url];
            }
            return 1;
        }
        return 0;
    }
}

// ---------------------------------------------------------------------------
// Shared lifecycle state between Blood worker thread and AppKit main thread
// ---------------------------------------------------------------------------

static pthread_mutex_t g_state_mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_quit_cond = PTHREAD_COND_INITIALIZER;
static bool g_quit_requested = false;
static bool g_server_ready = false;
static bool g_quitting = false;
static uint16_t g_port = 46729;
static bool g_assistive_mode = false;

static bool is_local_bpt_url(NSURL *url) {
    if (!url) {
        return false;
    }
    NSString *scheme = url.scheme.lowercaseString;
    if ([scheme isEqualToString:@"about"] || [scheme isEqualToString:@"data"] || [scheme isEqualToString:@"blob"] || [scheme isEqualToString:@"javascript"]) {
        return true;
    }
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) {
        return false;
    }
    NSString *host = url.host.lowercaseString;
    return [host isEqualToString:@"127.0.0.1"];
}

// ---------------------------------------------------------------------------
// Secondary popup window controller (for target="_blank" / printable forms)
// ---------------------------------------------------------------------------

@class BPTAppDelegate;

@interface BPTPopupWindowController : NSObject <NSWindowDelegate>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, weak) BPTAppDelegate *owner;
- (instancetype)initWithConfiguration:(WKWebViewConfiguration *)config owner:(BPTAppDelegate *)owner;
@end

// ---------------------------------------------------------------------------
// Main App Delegate & Window Controller
// ---------------------------------------------------------------------------

static NSToolbarItemIdentifier const kToolbarBack = @"BPTBack";
static NSToolbarItemIdentifier const kToolbarForward = @"BPTForward";
static NSToolbarItemIdentifier const kToolbarReload = @"BPTReload";
static NSToolbarItemIdentifier const kToolbarStatus = @"BPTStatus";
static NSToolbarItemIdentifier const kToolbarPrint = @"BPTPrint";
static NSToolbarItemIdentifier const kToolbarBrowser = @"BPTBrowser";
static NSToolbarItemIdentifier const kToolbarInfo = @"BPTInfo";

@interface BPTAppDelegate : NSObject <
    NSApplicationDelegate,
    NSWindowDelegate,
    NSToolbarDelegate,
    WKNavigationDelegate,
    WKUIDelegate,
    WKDownloadDelegate
>
@property (nonatomic, strong) NSWindow *mainWindow;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) NSView *overlayView;
@property (nonatomic, strong) NSProgressIndicator *spinner;
@property (nonatomic, strong) NSTextField *statusTitleLabel;
@property (nonatomic, strong) NSTextField *statusDetailLabel;
@property (nonatomic, strong) NSButton *overlayActionButton;
@property (nonatomic, strong) NSButton *overlayQuitButton;

@property (nonatomic, strong) NSView *statusPillView;
@property (nonatomic, strong) NSView *statusDotView;
@property (nonatomic, strong) NSTextField *statusPillLabel;
@property (nonatomic, strong) NSButton *backButton;
@property (nonatomic, strong) NSButton *forwardButton;

@property (nonatomic, copy) NSString *bptVersion;
@property (nonatomic, copy) NSString *bptAppPath;
@property (nonatomic, copy) NSString *initialURLString;
@property (nonatomic, strong) NSMutableArray<BPTPopupWindowController *> *popupControllers;
@property (nonatomic, strong) NSMapTable<WKDownload *, NSURL *> *downloadDestinations;

- (void)setupUIWithVersion:(NSString *)version port:(uint16_t)port assistive:(BOOL)assistive appPath:(NSString *)appPath;
- (void)showOverlayTitle:(NSString *)title detail:(NSString *)detail spinning:(BOOL)spinning isError:(BOOL)isError;
- (void)handleServerReadyWithURL:(NSString *)urlString;
- (void)popupDidClose:(BPTPopupWindowController *)popup;
@end

static BPTAppDelegate *g_delegate = nil;

@implementation BPTPopupWindowController

- (instancetype)initWithConfiguration:(WKWebViewConfiguration *)config owner:(BPTAppDelegate *)owner {
    self = [super init];
    if (self) {
        _owner = owner;
        NSRect rect = NSMakeRect(0, 0, 1024, 760);
        _window = [[NSWindow alloc]
            initWithContentRect:rect
                      styleMask:(NSWindowStyleMaskTitled |
                                 NSWindowStyleMaskClosable |
                                 NSWindowStyleMaskMiniaturizable |
                                 NSWindowStyleMaskResizable)
                        backing:NSBackingStoreBuffered
                          defer:NO];
        _window.title = @"Basic PAYE Tools";
        _window.minSize = NSMakeSize(640, 480);
        _window.delegate = self;
        [_window center];

        _webView = [[WKWebView alloc] initWithFrame:_window.contentView.bounds configuration:config];
        _webView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _webView.navigationDelegate = owner;
        _webView.UIDelegate = owner;
        [_window.contentView addSubview:_webView];
        [_window makeKeyAndOrderFront:nil];
    }
    return self;
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    self.webView.navigationDelegate = nil;
    self.webView.UIDelegate = nil;
    [self.owner popupDidClose:self];
}

@end

@implementation BPTAppDelegate

- (instancetype)init {
    self = [super init];
    if (self) {
        _popupControllers = [NSMutableArray array];
        _downloadDestinations = [NSMapTable strongToStrongObjectsMapTable];
    }
    return self;
}

- (void)popupDidClose:(BPTPopupWindowController *)popup {
    [self.popupControllers removeObject:popup];
}

- (void)setupUIWithVersion:(NSString *)version port:(uint16_t)port assistive:(BOOL)assistive appPath:(NSString *)appPath {
    self.bptVersion = version.length > 0 ? version : @"Unknown";
    self.bptAppPath = appPath.length > 0 ? appPath : @"/Applications/Basic PAYE Tools.app";
    g_port = port;
    g_assistive_mode = assistive ? true : false;

    [self buildMainMenu];
    [self buildMainWindow];
}

- (void)buildMainMenu {
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"MainMenu"];

    // 1. Application Menu
    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Basic PAYE Launcher"];
    [appMenu addItemWithTitle:@"About Basic PAYE Launcher" action:@selector(showInfoAction:) keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *hideItem = [[NSMenuItem alloc] initWithTitle:@"Hide Basic PAYE Launcher" action:@selector(hide:) keyEquivalent:@"h"];
    [appMenu addItem:hideItem];
    NSMenuItem *hideOthers = [[NSMenuItem alloc] initWithTitle:@"Hide Others" action:@selector(hideOtherApplications:) keyEquivalent:@"h"];
    hideOthers.keyEquivalentModifierMask = NSEventModifierFlagOption | NSEventModifierFlagCommand;
    [appMenu addItem:hideOthers];
    [appMenu addItemWithTitle:@"Show All" action:@selector(unhideAllApplications:) keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"Quit Basic PAYE Launcher" action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;
    [mainMenu addItem:appItem];

    // 2. File Menu
    NSMenuItem *fileItem = [[NSMenuItem alloc] init];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
    [fileMenu addItemWithTitle:@"Print…" action:@selector(printActiveWebView:) keyEquivalent:@"p"];
    [fileMenu addItemWithTitle:@"Reload Page" action:@selector(reloadAction:) keyEquivalent:@"r"];
    NSMenuItem *openBrowser = [[NSMenuItem alloc] initWithTitle:@"Open in Default Browser" action:@selector(openInBrowserAction:) keyEquivalent:@"o"];
    openBrowser.keyEquivalentModifierMask = NSEventModifierFlagShift | NSEventModifierFlagCommand;
    [fileMenu addItem:openBrowser];
    [fileMenu addItem:[NSMenuItem separatorItem]];
    [fileMenu addItemWithTitle:@"Close Window" action:@selector(performClose:) keyEquivalent:@"w"];
    fileItem.submenu = fileMenu;
    [mainMenu addItem:fileItem];

    // 3. Edit Menu (wired to First Responder for native Cmd+C/V/X/A/Z)
    NSMenuItem *editItem = [[NSMenuItem alloc] init];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    [editMenu addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
    NSMenuItem *redoItem = [[NSMenuItem alloc] initWithTitle:@"Redo" action:@selector(redo:) keyEquivalent:@"Z"];
    redoItem.keyEquivalentModifierMask = NSEventModifierFlagShift | NSEventModifierFlagCommand;
    [editMenu addItem:redoItem];
    [editMenu addItem:[NSMenuItem separatorItem]];
    [editMenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"Delete" action:@selector(delete:) keyEquivalent:@""];
    [editMenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    editItem.submenu = editMenu;
    [mainMenu addItem:editItem];

    // 4. View Menu
    NSMenuItem *viewItem = [[NSMenuItem alloc] init];
    NSMenu *viewMenu = [[NSMenu alloc] initWithTitle:@"View"];
    [viewMenu addItemWithTitle:@"Back" action:@selector(goBackAction:) keyEquivalent:@"["];
    [viewMenu addItemWithTitle:@"Forward" action:@selector(goForwardAction:) keyEquivalent:@"]"];
    [viewMenu addItem:[NSMenuItem separatorItem]];
    [viewMenu addItemWithTitle:@"Actual Size" action:@selector(zoomResetAction:) keyEquivalent:@"0"];
    [viewMenu addItemWithTitle:@"Zoom In" action:@selector(zoomInAction:) keyEquivalent:@"+"];
    [viewMenu addItemWithTitle:@"Zoom Out" action:@selector(zoomOutAction:) keyEquivalent:@"-"];
    viewItem.submenu = viewMenu;
    [mainMenu addItem:viewItem];

    // 5. Window Menu
    NSMenuItem *winItem = [[NSMenuItem alloc] init];
    NSMenu *winMenu = [[NSMenu alloc] initWithTitle:@"Window"];
    [winMenu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [winMenu addItemWithTitle:@"Zoom" action:@selector(performZoom:) keyEquivalent:@""];
    [winMenu addItem:[NSMenuItem separatorItem]];
    [winMenu addItemWithTitle:@"Bring All to Front" action:@selector(arrangeInFront:) keyEquivalent:@""];
    winItem.submenu = winMenu;
    [mainMenu addItem:winItem];

    // 6. Help Menu
    NSMenuItem *helpItem = [[NSMenuItem alloc] init];
    NSMenu *helpMenu = [[NSMenu alloc] initWithTitle:@"Help"];
    [helpMenu addItemWithTitle:@"About Basic PAYE Launcher" action:@selector(showInfoAction:) keyEquivalent:@""];
    [helpMenu addItemWithTitle:@"HMRC Basic PAYE Tools on GOV.UK" action:@selector(openGovUkAction:) keyEquivalent:@""];
    helpItem.submenu = helpMenu;
    [mainMenu addItem:helpItem];

    [NSApp setMainMenu:mainMenu];
    [NSApp setWindowsMenu:winMenu];
    [NSApp setHelpMenu:helpMenu];
}

- (void)buildMainWindow {
    NSRect contentRect = NSMakeRect(0, 0, 1240, 820);
    self.mainWindow = [[NSWindow alloc]
        initWithContentRect:contentRect
                  styleMask:(NSWindowStyleMaskTitled |
                             NSWindowStyleMaskClosable |
                             NSWindowStyleMaskMiniaturizable |
                             NSWindowStyleMaskResizable)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    self.mainWindow.title = @"Basic PAYE Tools";
    self.mainWindow.minSize = NSMakeSize(900, 600);
    self.mainWindow.delegate = self;
    if (@available(macOS 11.0, *)) {
        self.mainWindow.toolbarStyle = NSWindowToolbarStyleUnified;
    }

    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"BPTLauncherMainToolbar"];
    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    self.mainWindow.toolbar = toolbar;

    BOOL restored = [self.mainWindow setFrameUsingName:@"BPTLauncherMainWindow"];
    [self.mainWindow setFrameAutosaveName:@"BPTLauncherMainWindow"];
    if (!restored) {
        [self.mainWindow center];
    }

    NSView *root = self.mainWindow.contentView;
    root.wantsLayer = YES;

    // WebView (hidden behind splash overlay until ready)
    WKWebViewConfiguration *config = [[WKWebViewConfiguration alloc] init];
    config.preferences.javaScriptCanOpenWindowsAutomatically = YES;
    self.webView = [[WKWebView alloc] initWithFrame:root.bounds configuration:config];
    self.webView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.webView.navigationDelegate = self;
    self.webView.UIDelegate = self;
    self.webView.hidden = YES;
    [root addSubview:self.webView];

    // Splash / Status Overlay (ordinary NSView inside window — NEVER quits on click!)
    self.overlayView = [[NSView alloc] initWithFrame:root.bounds];
    self.overlayView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.overlayView.wantsLayer = YES;
    self.overlayView.layer.backgroundColor = [NSColor windowBackgroundColor].CGColor;
    [root addSubview:self.overlayView];

    NSStackView *stack = [[NSStackView alloc] init];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeCenterX;
    stack.spacing = 14.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.overlayView addSubview:stack];

    // HMRC-teal native emblem badge
    NSView *badge = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 64, 64)];
    badge.translatesAutoresizingMaskIntoConstraints = NO;
    badge.wantsLayer = YES;
    badge.layer.cornerRadius = 16.0;
    badge.layer.backgroundColor = [NSColor colorWithSRGBRed:0.0 green:0.525 blue:0.439 alpha:1.0].CGColor;
    [NSLayoutConstraint activateConstraints:@[
        [badge.widthAnchor constraintEqualToConstant:64],
        [badge.heightAnchor constraintEqualToConstant:64],
    ]];

    NSTextField *badgeText = [NSTextField labelWithString:@"PAYE"];
    badgeText.font = [NSFont systemFontOfSize:17 weight:NSFontWeightBold];
    badgeText.textColor = [NSColor whiteColor];
    badgeText.translatesAutoresizingMaskIntoConstraints = NO;
    [badge addSubview:badgeText];
    [NSLayoutConstraint activateConstraints:@[
        [badgeText.centerXAnchor constraintEqualToAnchor:badge.centerXAnchor],
        [badgeText.centerYAnchor constraintEqualToAnchor:badge.centerYAnchor],
    ]];
    [stack addArrangedSubview:badge];

    NSTextField *heading = [NSTextField labelWithString:@"Basic PAYE Tools"];
    heading.font = [NSFont systemFontOfSize:24 weight:NSFontWeightSemibold];
    heading.textColor = [NSColor labelColor];
    [stack addArrangedSubview:heading];

    self.spinner = [[NSProgressIndicator alloc] init];
    self.spinner.style = NSProgressIndicatorStyleSpinning;
    self.spinner.controlSize = NSControlSizeRegular;
    self.spinner.indeterminate = YES;
    [self.spinner sizeToFit];
    [self.spinner startAnimation:nil];
    [stack addArrangedSubview:self.spinner];

    self.statusTitleLabel = [NSTextField labelWithString:@"Starting database…"];
    self.statusTitleLabel.font = [NSFont systemFontOfSize:15 weight:NSFontWeightMedium];
    self.statusTitleLabel.textColor = [NSColor labelColor];
    self.statusTitleLabel.alignment = NSTextAlignmentCenter;
    [stack addArrangedSubview:self.statusTitleLabel];

    self.statusDetailLabel = [NSTextField wrappingLabelWithString:@"Preparing HMRC Basic PAYE Tools database"];
    self.statusDetailLabel.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];
    self.statusDetailLabel.textColor = [NSColor secondaryLabelColor];
    self.statusDetailLabel.alignment = NSTextAlignmentCenter;
    self.statusDetailLabel.preferredMaxLayoutWidth = 520;
    [stack addArrangedSubview:self.statusDetailLabel];

    NSStackView *btnRow = [[NSStackView alloc] init];
    btnRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    btnRow.spacing = 10.0;

    self.overlayActionButton = [NSButton buttonWithTitle:@"Open in Browser" target:self action:@selector(openInBrowserAction:)];
    self.overlayActionButton.bezelStyle = NSBezelStyleRounded;
    self.overlayActionButton.keyEquivalent = @"\r";
    self.overlayActionButton.hidden = YES;
    [btnRow addArrangedSubview:self.overlayActionButton];

    self.overlayQuitButton = [NSButton buttonWithTitle:@"Quit & Backup" target:self action:@selector(quitFromOverlayAction:)];
    self.overlayQuitButton.bezelStyle = NSBezelStyleRounded;
    self.overlayQuitButton.hidden = YES;
    [btnRow addArrangedSubview:self.overlayQuitButton];

    [stack addArrangedSubview:btnRow];

    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:self.overlayView.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:self.overlayView.centerYAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:560],
    ]];
}

// ---------------------------------------------------------------------------
// NSToolbarDelegate
// ---------------------------------------------------------------------------

- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[
        kToolbarBack,
        kToolbarForward,
        kToolbarReload,
        NSToolbarFlexibleSpaceItemIdentifier,
        kToolbarStatus,
        NSToolbarFlexibleSpaceItemIdentifier,
        kToolbarPrint,
        kToolbarBrowser,
        kToolbarInfo,
    ];
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}

- (NSButton *)toolbarIconButtonWithSymbol:(NSString *)symbol fallbackTitle:(NSString *)fallback action:(SEL)action tooltip:(NSString *)tooltip {
    NSButton *btn = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 32, 26)];
    btn.bezelStyle = NSBezelStyleTexturedRounded;
    btn.target = self;
    btn.action = action;
    btn.toolTip = tooltip;
    if (@available(macOS 11.0, *)) {
        NSImage *img = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tooltip];
        if (img) {
            btn.image = img;
            btn.imagePosition = NSImageOnly;
            return btn;
        }
    }
    btn.title = fallback;
    return btn;
}

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier willBeInsertedIntoToolbar:(BOOL)flag {
    (void)toolbar;
    (void)flag;

    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
    if ([itemIdentifier isEqualToString:kToolbarBack]) {
        item.label = @"Back";
        item.paletteLabel = @"Back";
        self.backButton = [self toolbarIconButtonWithSymbol:@"chevron.left" fallbackTitle:@"<" action:@selector(goBackAction:) tooltip:@"Go Back (⌘[)"];
        self.backButton.enabled = NO;
        item.view = self.backButton;
    } else if ([itemIdentifier isEqualToString:kToolbarForward]) {
        item.label = @"Forward";
        item.paletteLabel = @"Forward";
        self.forwardButton = [self toolbarIconButtonWithSymbol:@"chevron.right" fallbackTitle:@">" action:@selector(goForwardAction:) tooltip:@"Go Forward (⌘])"];
        self.forwardButton.enabled = NO;
        item.view = self.forwardButton;
    } else if ([itemIdentifier isEqualToString:kToolbarReload]) {
        item.label = @"Reload";
        item.paletteLabel = @"Reload";
        item.view = [self toolbarIconButtonWithSymbol:@"arrow.clockwise" fallbackTitle:@"↻" action:@selector(reloadAction:) tooltip:@"Reload (⌘R)"];
    } else if ([itemIdentifier isEqualToString:kToolbarStatus]) {
        item.label = @"Status";
        item.paletteLabel = @"Status";

        NSView *pill = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
        pill.wantsLayer = YES;
        pill.layer.cornerRadius = 12.0;
        pill.layer.backgroundColor = [NSColor controlBackgroundColor].CGColor;
        pill.layer.borderWidth = 1.0;
        pill.layer.borderColor = [NSColor separatorColor].CGColor;

        NSView *dot = [[NSView alloc] initWithFrame:NSMakeRect(10, 8, 8, 8)];
        dot.wantsLayer = YES;
        dot.layer.cornerRadius = 4.0;
        dot.layer.backgroundColor = [NSColor systemOrangeColor].CGColor;
        dot.translatesAutoresizingMaskIntoConstraints = NO;
        [pill addSubview:dot];

        NSString *pillStr = [NSString stringWithFormat:@"HMRC BPT %@ • 127.0.0.1:%u", self.bptVersion, (unsigned)g_port];
        NSTextField *lbl = [NSTextField labelWithString:pillStr];
        lbl.font = [NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightMedium];
        lbl.textColor = [NSColor secondaryLabelColor];
        lbl.translatesAutoresizingMaskIntoConstraints = NO;
        [pill addSubview:lbl];

        [NSLayoutConstraint activateConstraints:@[
            [dot.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:10],
            [dot.centerYAnchor constraintEqualToAnchor:pill.centerYAnchor],
            [dot.widthAnchor constraintEqualToConstant:8],
            [dot.heightAnchor constraintEqualToConstant:8],
            [lbl.leadingAnchor constraintEqualToAnchor:dot.trailingAnchor constant:7],
            [lbl.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-10],
            [lbl.centerYAnchor constraintEqualToAnchor:pill.centerYAnchor],
            [pill.heightAnchor constraintEqualToConstant:24],
        ]];

        self.statusPillView = pill;
        self.statusDotView = dot;
        self.statusPillLabel = lbl;
        item.view = pill;
    } else if ([itemIdentifier isEqualToString:kToolbarPrint]) {
        item.label = @"Print";
        item.paletteLabel = @"Print";
        item.view = [self toolbarIconButtonWithSymbol:@"printer" fallbackTitle:@"Print" action:@selector(printActiveWebView:) tooltip:@"Print (⌘P)"];
    } else if ([itemIdentifier isEqualToString:kToolbarBrowser]) {
        item.label = @"Open in Browser";
        item.paletteLabel = @"Open in Browser";
        item.view = [self toolbarIconButtonWithSymbol:@"safari" fallbackTitle:@"Browser" action:@selector(openInBrowserAction:) tooltip:@"Open in Default Browser (⇧⌘O)"];
    } else if ([itemIdentifier isEqualToString:kToolbarInfo]) {
        item.label = @"Info";
        item.paletteLabel = @"Info";
        item.view = [self toolbarIconButtonWithSymbol:@"info.circle" fallbackTitle:@"i" action:@selector(showInfoAction:) tooltip:@"About Basic PAYE Launcher"];
    }
    return item;
}

// ---------------------------------------------------------------------------
// UI State Updates (always executed on main thread)
// ---------------------------------------------------------------------------

- (void)showOverlayTitle:(NSString *)title detail:(NSString *)detail spinning:(BOOL)spinning isError:(BOOL)isError {
    self.overlayView.layer.backgroundColor = [NSColor windowBackgroundColor].CGColor;
    self.overlayView.hidden = NO;
    self.statusTitleLabel.stringValue = title ?: @"";
    self.statusTitleLabel.textColor = isError ? [NSColor systemRedColor] : [NSColor labelColor];
    self.statusDetailLabel.stringValue = detail ?: @"";

    if (spinning) {
        self.spinner.hidden = NO;
        [self.spinner startAnimation:nil];
    } else {
        [self.spinner stopAnimation:nil];
        self.spinner.hidden = YES;
    }

    self.overlayActionButton.hidden = YES;
    self.overlayQuitButton.hidden = !isError;
    if (isError) {
        self.overlayQuitButton.title = @"Quit";
        self.statusDotView.layer.backgroundColor = [NSColor systemRedColor].CGColor;
    }
}

- (void)handleServerReadyWithURL:(NSString *)urlString {
    self.initialURLString = urlString;
    self.statusDotView.layer.backgroundColor = [NSColor systemGreenColor].CGColor;

    NSURL *url = [NSURL URLWithString:urlString];
    if (g_assistive_mode) {
        if (url) {
            [[NSWorkspace sharedWorkspace] openURL:url];
        }
        [self.spinner stopAnimation:nil];
        self.spinner.hidden = YES;
        self.statusTitleLabel.stringValue = @"Running in Assistive Mode";
        self.statusTitleLabel.textColor = [NSColor labelColor];
        self.statusDetailLabel.stringValue = [NSString stringWithFormat:
            @"HMRC Basic PAYE Tools is open in your default browser at:\n%@\n\nKeep this window open while using Basic PAYE Tools. Closing or quitting will stop the server safely and run HMRC's automatic backup.",
            urlString];
        self.overlayActionButton.title = @"Open in Browser";
        self.overlayActionButton.hidden = NO;
        self.overlayQuitButton.title = @"Quit & Backup";
        self.overlayQuitButton.hidden = NO;
        self.overlayView.hidden = NO;
        self.webView.hidden = YES;
        return;
    }

    self.statusTitleLabel.stringValue = @"Ready";
    self.statusDetailLabel.stringValue = @"Loading HMRC Basic PAYE Tools…";
    if (url) {
        NSURLRequest *req = [NSURLRequest requestWithURL:url];
        [self.webView loadRequest:req];
    }
}

- (void)updateNavButtons {
    self.backButton.enabled = self.webView.canGoBack;
    self.forwardButton.enabled = self.webView.canGoForward;
}

// ---------------------------------------------------------------------------
// Actions
// ---------------------------------------------------------------------------

- (WKWebView *)activeWebView {
    NSWindow *keyWin = [NSApp keyWindow];
    if (keyWin && keyWin != self.mainWindow) {
        for (BPTPopupWindowController *p in self.popupControllers) {
            if (p.window == keyWin) {
                return p.webView;
            }
        }
    }
    return self.webView;
}

- (IBAction)goBackAction:(id)sender {
    (void)sender;
    [[self activeWebView] goBack];
}

- (IBAction)goForwardAction:(id)sender {
    (void)sender;
    [[self activeWebView] goForward];
}

- (IBAction)reloadAction:(id)sender {
    (void)sender;
    WKWebView *wv = [self activeWebView];
    if (wv.URL) {
        [wv reload];
    } else if (self.initialURLString.length > 0) {
        [wv loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:self.initialURLString]]];
    }
}

- (IBAction)printActiveWebView:(id)sender {
    (void)sender;
    WKWebView *wv = [self activeWebView];
    NSWindow *targetWin = wv.window ?: self.mainWindow;
    if (!wv || wv.hidden) {
        return;
    }
    if (@available(macOS 11.0, *)) {
        NSPrintInfo *info = [[NSPrintInfo sharedPrintInfo] copy];
        info.horizontallyCentered = YES;
        info.verticallyCentered = NO;
        info.horizontalPagination = NSPrintingPaginationModeFit;
        info.verticalPagination = NSPrintingPaginationModeAutomatic;
        NSPrintOperation *op = [wv printOperationWithPrintInfo:info];
        op.showsPrintPanel = YES;
        op.showsProgressPanel = YES;
        [op runOperationModalForWindow:targetWin delegate:nil didRunSelector:NULL contextInfo:NULL];
    }
}

- (IBAction)openInBrowserAction:(id)sender {
    (void)sender;
    NSURL *url = self.webView.URL;
    if (!url && self.initialURLString.length > 0) {
        url = [NSURL URLWithString:self.initialURLString];
    }
    if (url) {
        [[NSWorkspace sharedWorkspace] openURL:url];
    }
}

- (IBAction)showInfoAction:(id)sender {
    (void)sender;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = @"Basic PAYE Launcher";
    alert.informativeText = [NSString stringWithFormat:
        @"Safe standalone launcher — drag to Trash when HMRC fixes their app.\n\n"
        @"• Never modifies HMRC Basic PAYE Tools.app\n"
        @"• Never alters ~/HMRC/payetools-rti/sqlite3.db\n"
        @"• Runs HMRC's own backend engine & automatic exit backups\n\n"
        @"HMRC App: %@\n"
        @"HMRC Version: %@\n"
        @"Local Server: http://127.0.0.1:%u",
        self.bptAppPath,
        self.bptVersion,
        (unsigned)g_port];
    [alert addButtonWithTitle:@"OK"];
    [alert beginSheetModalForWindow:self.mainWindow completionHandler:nil];
}

- (IBAction)openGovUkAction:(id)sender {
    (void)sender;
    NSURL *url = [NSURL URLWithString:@"https://www.gov.uk/basic-paye-tools"];
    if (url) {
        [[NSWorkspace sharedWorkspace] openURL:url];
    }
}

- (IBAction)quitFromOverlayAction:(id)sender {
    (void)sender;
    [NSApp terminate:nil];
}

- (IBAction)zoomInAction:(id)sender {
    (void)sender;
    WKWebView *wv = [self activeWebView];
    wv.pageZoom = MIN(wv.pageZoom + 0.1, 2.5);
}

- (IBAction)zoomOutAction:(id)sender {
    (void)sender;
    WKWebView *wv = [self activeWebView];
    wv.pageZoom = MAX(wv.pageZoom - 0.1, 0.5);
}

- (IBAction)zoomResetAction:(id)sender {
    (void)sender;
    [self activeWebView].pageZoom = 1.0;
}

// ---------------------------------------------------------------------------
// WKNavigationDelegate
// ---------------------------------------------------------------------------

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    NSURL *url = navigationAction.request.URL;
    if (url && !is_local_bpt_url(url)) {
        [[NSWorkspace sharedWorkspace] openURL:url];
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }
    if (@available(macOS 11.3, *)) {
        if (navigationAction.shouldPerformDownload) {
            decisionHandler(WKNavigationActionPolicyDownload);
            return;
        }
    }
    if (navigationAction.targetFrame == nil && url) {
        [webView loadRequest:navigationAction.request];
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }
    decisionHandler(WKNavigationActionPolicyAllow);
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationResponse:(WKNavigationResponse *)navigationResponse decisionHandler:(void (^)(WKNavigationResponsePolicy))decisionHandler {
    (void)webView;
    BOOL shouldDownload = !navigationResponse.canShowMIMEType;
    if ([navigationResponse.response isKindOfClass:[NSHTTPURLResponse class]]) {
        NSHTTPURLResponse *httpResp = (NSHTTPURLResponse *)navigationResponse.response;
        NSString *disp = [httpResp.allHeaderFields[@"Content-Disposition"] lowercaseString];
        if (disp && [disp containsString:@"attachment"]) {
            shouldDownload = YES;
        }
    }
    if (@available(macOS 11.3, *)) {
        if (shouldDownload) {
            decisionHandler(WKNavigationResponsePolicyDownload);
            return;
        }
    }
    decisionHandler(WKNavigationResponsePolicyAllow);
}

- (void)webView:(WKWebView *)webView navigationAction:(WKNavigationAction *)navigationAction didBecomeDownload:(WKDownload *)download API_AVAILABLE(macos(11.3)) {
    (void)webView;
    (void)navigationAction;
    download.delegate = self;
}

- (void)webView:(WKWebView *)webView navigationResponse:(WKNavigationResponse *)navigationResponse didBecomeDownload:(WKDownload *)download API_AVAILABLE(macos(11.3)) {
    (void)webView;
    (void)navigationResponse;
    download.delegate = self;
}

- (void)webView:(WKWebView *)webView didCommitNavigation:(WKNavigation *)navigation {
    (void)navigation;
    if (webView == self.webView && !g_quitting) {
        self.webView.hidden = NO;
        self.overlayView.hidden = YES;
        [self.spinner stopAnimation:nil];
    }
    [self updateNavButtons];
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    (void)navigation;
    if (webView == self.webView && !g_quitting) {
        self.webView.hidden = NO;
        self.overlayView.hidden = YES;
        [self.spinner stopAnimation:nil];
        if (webView.title.length > 0) {
            self.mainWindow.title = webView.title;
        }
    } else if (webView.title.length > 0) {
        webView.window.title = webView.title;
    }
    [self updateNavButtons];
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    (void)navigation;
    if (error.code == NSURLErrorCancelled) {
        return;
    }
    if (webView == self.webView && !g_quitting) {
        [self showOverlayTitle:@"Could not load Basic PAYE Tools"
                        detail:error.localizedDescription
                      spinning:NO
                       isError:YES];
    }
}

// ---------------------------------------------------------------------------
// WKDownloadDelegate (PDF / CSV / backup exports -> NSSavePanel in ~/Downloads)
// ---------------------------------------------------------------------------

- (void)download:(WKDownload *)download decideDestinationUsingResponse:(NSURLResponse *)response suggestedFilename:(NSString *)suggestedFilename completionHandler:(void (^)(NSURL * _Nullable))completionHandler API_AVAILABLE(macos(11.3)) {
    (void)response;
    NSString *name = suggestedFilename.length > 0 ? suggestedFilename : @"hmrc-download";
    NSURL *downloadsDir = [[NSFileManager defaultManager] URLForDirectory:NSDownloadsDirectory
                                                                 inDomain:NSUserDomainMask
                                                        appropriateForURL:nil
                                                                   create:YES
                                                                    error:nil];

    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.directoryURL = downloadsDir;
    panel.nameFieldStringValue = name;
    panel.canCreateDirectories = YES;

    [panel beginSheetModalForWindow:self.mainWindow completionHandler:^(NSModalResponse result) {
        if (result == NSModalResponseOK && panel.URL) {
            [self.downloadDestinations setObject:panel.URL forKey:download];
            completionHandler(panel.URL);
        } else {
            completionHandler(nil);
        }
    }];
}

- (void)downloadDidFinish:(WKDownload *)download API_AVAILABLE(macos(11.3)) {
    NSURL *dest = [self.downloadDestinations objectForKey:download];
    [self.downloadDestinations removeObjectForKey:download];
    if (dest) {
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[dest]];
    }
}

- (void)download:(WKDownload *)download didFailWithError:(NSError *)error resumeData:(NSData *)resumeData API_AVAILABLE(macos(11.3)) {
    (void)resumeData;
    [self.downloadDestinations removeObjectForKey:download];
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = @"Download Failed";
    alert.informativeText = error.localizedDescription ?: @"The file could not be saved.";
    [alert addButtonWithTitle:@"OK"];
    [alert beginSheetModalForWindow:self.mainWindow completionHandler:nil];
}

// ---------------------------------------------------------------------------
// WKUIDelegate (window.open / target="_blank" + JS alert/confirm/prompt)
// ---------------------------------------------------------------------------

- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration forNavigationAction:(WKNavigationAction *)navigationAction windowFeatures:(WKWindowFeatures *)windowFeatures {
    (void)webView;
    (void)windowFeatures;
    NSURL *url = navigationAction.request.URL;
    if (url && !is_local_bpt_url(url)) {
        [[NSWorkspace sharedWorkspace] openURL:url];
        return nil;
    }
    BPTPopupWindowController *popup = [[BPTPopupWindowController alloc] initWithConfiguration:configuration owner:self];
    [self.popupControllers addObject:popup];
    return popup.webView;
}

- (void)webView:(WKWebView *)webView runJavaScriptAlertPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(void))completionHandler {
    (void)frame;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Basic PAYE Tools";
    alert.informativeText = message ?: @"";
    [alert addButtonWithTitle:@"OK"];
    [alert beginSheetModalForWindow:(webView.window ?: self.mainWindow) completionHandler:^(NSModalResponse resp) {
        (void)resp;
        completionHandler();
    }];
}

- (void)webView:(WKWebView *)webView runJavaScriptConfirmPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(BOOL))completionHandler {
    (void)frame;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Basic PAYE Tools";
    alert.informativeText = message ?: @"";
    [alert addButtonWithTitle:@"OK"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:(webView.window ?: self.mainWindow) completionHandler:^(NSModalResponse resp) {
        completionHandler(resp == NSAlertFirstButtonReturn);
    }];
}

- (void)webView:(WKWebView *)webView runJavaScriptTextInputPanelWithPrompt:(NSString *)prompt defaultText:(NSString *)defaultText initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(NSString * _Nullable))completionHandler {
    (void)frame;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = prompt ?: @"Basic PAYE Tools";
    NSTextField *input = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 280, 24)];
    input.stringValue = defaultText ?: @"";
    alert.accessoryView = input;
    [alert addButtonWithTitle:@"OK"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:(webView.window ?: self.mainWindow) completionHandler:^(NSModalResponse resp) {
        if (resp == NSAlertFirstButtonReturn) {
            completionHandler(input.stringValue);
        } else {
            completionHandler(nil);
        }
    }];
}

// ---------------------------------------------------------------------------
// NSWindowDelegate & NSApplicationDelegate (Safe Quit + Backup Guard)
// ---------------------------------------------------------------------------

- (BOOL)windowShouldClose:(NSWindow *)sender {
    if (sender == self.mainWindow) {
        [NSApp terminate:nil];
        return NO;
    }
    return YES;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    (void)sender;

    pthread_mutex_lock(&g_state_mutex);
    bool already_quitting = g_quitting;
    bool ready = g_server_ready;
    uint16_t port = g_port;
    pthread_mutex_unlock(&g_state_mutex);

    if (already_quitting) {
        return NSTerminateLater;
    }

    if (ready) {
        const char *path = "/system/hasOutstandingSubmissions";
        uint8_t body[64];
        uint64_t body_len = 0;
        int32_t status = bpt_http_get(
            port,
            (const uint8_t *)path,
            strlen(path),
            body,
            sizeof(body),
            &body_len,
            1,
            2500
        );
        if (status == 200 && body_len > 0) {
            NSString *val = [ns_from_slice(body, (size_t)body_len)
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([val isEqualToString:@"1"]) {
                NSAlert *alert = [[NSAlert alloc] init];
                alert.alertStyle = NSAlertStyleWarning;
                alert.messageText = @"An HMRC submission is currently in progress. Quit anyway?";
                alert.informativeText = @"Closing Basic PAYE Tools right now may interrupt an active submission to HMRC.";
                [alert addButtonWithTitle:@"Stay Open"];
                [alert addButtonWithTitle:@"Quit Anyway"];
                NSModalResponse resp = [alert runModal];
                if (resp == NSAlertFirstButtonReturn) {
                    return NSTerminateCancel;
                }
            }
        }
    }

    // Close secondary popup windows cleanly
    for (BPTPopupWindowController *p in [self.popupControllers copy]) {
        [p.window close];
    }

    // Show shutdown / backup overlay
    self.webView.hidden = YES;
    [self showOverlayTitle:(ready ? @"Backing up payroll data…" : @"Stopping Basic PAYE Tools…")
                    detail:(ready ? @"Stopping HMRC server and saving automatic backup" : @"Cleaning up background processes")
                  spinning:YES
                   isError:NO];
    self.statusDotView.layer.backgroundColor = [NSColor systemOrangeColor].CGColor;

    // Wake Blood worker to perform SIGINT shutdown + rti autobackup
    pthread_mutex_lock(&g_state_mutex);
    g_quitting = true;
    g_quit_requested = true;
    pthread_cond_broadcast(&g_quit_cond);
    pthread_mutex_unlock(&g_state_mutex);

    return NSTerminateLater;
}

@end

// ---------------------------------------------------------------------------
// Exported C FFI Entry Points called from Blood
// ---------------------------------------------------------------------------

void bpt_gui_prepare(
    const uint8_t *version_ptr,
    size_t version_len,
    uint16_t port,
    bool assistive,
    const uint8_t *app_path_ptr,
    size_t app_path_len
) {
    @autoreleasepool {
        pthread_mutex_lock(&g_state_mutex);
        g_quit_requested = false;
        g_server_ready = false;
        g_quitting = false;
        g_port = port;
        g_assistive_mode = assistive;
        pthread_mutex_unlock(&g_state_mutex);

        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];

        g_delegate = [[BPTAppDelegate alloc] init];
        [NSApp setDelegate:g_delegate];

        NSString *ver = ns_from_slice(version_ptr, version_len);
        NSString *appPath = ns_from_slice(app_path_ptr, app_path_len);
        [g_delegate setupUIWithVersion:ver port:port assistive:(assistive ? YES : NO) appPath:appPath];
    }
}

void bpt_gui_run_loop(void) {
    @autoreleasepool {
        [g_delegate.mainWindow makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
        [NSApp run];
    }
}

void bpt_gui_set_status(
    const uint8_t *title_ptr,
    size_t title_len,
    const uint8_t *detail_ptr,
    size_t detail_len
) {
    @autoreleasepool {
        NSString *title = ns_from_slice(title_ptr, title_len);
        NSString *detail = ns_from_slice(detail_ptr, detail_len);
        dispatch_async(dispatch_get_main_queue(), ^{
            [g_delegate showOverlayTitle:title detail:detail spinning:YES isError:NO];
        });
    }
}

void bpt_gui_mark_ready(const uint8_t *url_ptr, size_t url_len) {
    @autoreleasepool {
        pthread_mutex_lock(&g_state_mutex);
        g_server_ready = true;
        pthread_mutex_unlock(&g_state_mutex);

        NSString *url = ns_from_slice(url_ptr, url_len);
        dispatch_async(dispatch_get_main_queue(), ^{
            [g_delegate handleServerReadyWithURL:url];
        });
    }
}

void bpt_gui_show_error(
    const uint8_t *title_ptr,
    size_t title_len,
    const uint8_t *detail_ptr,
    size_t detail_len
) {
    @autoreleasepool {
        NSString *title = ns_from_slice(title_ptr, title_len);
        NSString *detail = ns_from_slice(detail_ptr, detail_len);
        dispatch_async(dispatch_get_main_queue(), ^{
            [g_delegate showOverlayTitle:title detail:detail spinning:NO isError:YES];
        });
    }
}

bool bpt_gui_quit_requested(void) {
    pthread_mutex_lock(&g_state_mutex);
    bool q = g_quit_requested;
    pthread_mutex_unlock(&g_state_mutex);
    return q;
}

bool bpt_gui_wait_for_quit(uint32_t timeout_ms) {
    pthread_mutex_lock(&g_state_mutex);
    if (!g_quit_requested && timeout_ms > 0) {
        struct timeval now;
        gettimeofday(&now, NULL);
        uint64_t total_us = (uint64_t)now.tv_usec + (uint64_t)timeout_ms * 1000ULL;
        struct timespec ts;
        ts.tv_sec = now.tv_sec + (time_t)(total_us / 1000000ULL);
        ts.tv_nsec = (long)((total_us % 1000000ULL) * 1000ULL);
        pthread_cond_timedwait(&g_quit_cond, &g_state_mutex, &ts);
    }
    bool q = g_quit_requested;
    pthread_mutex_unlock(&g_state_mutex);
    return q;
}

void bpt_gui_finish_quit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSApp replyToApplicationShouldTerminate:YES];
    });
}
