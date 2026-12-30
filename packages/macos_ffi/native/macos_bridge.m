// Pluck macOS bridge: the only place that talks to Objective-C / AppKit / Carbon.
//
// Blood drives the application loop by calling pluck_pump() and draining
// pluck_poll_event(). All UI callbacks (menu items, status item, settings
// controls, shortcut recorder, Carbon hotkeys) enqueue flat C events that
// Blood consumes on the main thread.

#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <ImageIO/ImageIO.h>
#import <IOSurface/IOSurface.h>
#import <ServiceManagement/ServiceManagement.h>
#import <stdint.h>
#import <stddef.h>
#import <string.h>

// ---------------------------------------------------------------------------
// Event queue
// ---------------------------------------------------------------------------

enum {
    PLUCK_EV_NONE = 0,
    PLUCK_EV_CAPTURE_SELECTED = 1,
    PLUCK_EV_CAPTURE_FULL = 2,
    PLUCK_EV_OPEN_SETTINGS = 3,
    PLUCK_EV_QUIT = 4,
    PLUCK_EV_SETTINGS_RECORD_START = 5,
    PLUCK_EV_SETTINGS_KEY = 6,
    PLUCK_EV_SETTINGS_CANCEL = 7,
    PLUCK_EV_SETTINGS_RESET = 8,
    PLUCK_EV_SETTINGS_CLOSED = 9,
    PLUCK_EV_SETTINGS_LOGIN_ITEM = 10,
    PLUCK_EV_OVERLAY_MOUSE_DOWN = 20,
    PLUCK_EV_OVERLAY_MOUSE_DRAG = 21,
    PLUCK_EV_OVERLAY_MOUSE_UP = 22,
    PLUCK_EV_OVERLAY_MOUSE_MOVE = 23,
    PLUCK_EV_OVERLAY_SCROLL = 24,
    PLUCK_EV_OVERLAY_KEY_DOWN = 25,
};

typedef struct {
    int32_t kind;
    int32_t a;
    int64_t b;
    int64_t c;
    int64_t d;
    int64_t e;
    double x;
    double y;
    double dx;
    double dy;
    int32_t text_len;
    uint8_t text[32];
} PluckEvent;

enum {
    PLUCK_MOD_SHIFT = 1,
    PLUCK_MOD_CTRL = 2,
    PLUCK_MOD_OPT = 4,
    PLUCK_MOD_CMD = 8,
};

#define PLUCK_QUEUE_CAP 1024
static PluckEvent g_queue[PLUCK_QUEUE_CAP];
static int g_queue_head = 0;
static int g_queue_len = 0;
static BOOL g_pump_waiting = NO;    // Main thread is blocked in pluck_pump's timed wait.

// Carbon hotkey and AppKit callbacks can run inside the wait without ending it, so queueing
// an event posts a no-op NSEvent that does. This is what lets the idle wait be long.
static void pluck_wake_pump(void) {
    if (!g_pump_waiting) return;
    g_pump_waiting = NO;
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                        location:NSZeroPoint
                                   modifierFlags:0
                                       timestamp:0
                                    windowNumber:0
                                         context:nil
                                         subtype:0
                                           data1:0
                                           data2:0]
             atStart:YES];
}

static void pluck_push_event_full(int32_t kind, int32_t a, int64_t b, int64_t c, int64_t d, int64_t e,
                                  double x, double y, double dx, double dy,
                                  const char *text, size_t text_len) {
    if (g_queue_len >= PLUCK_QUEUE_CAP) {
        // Drop the oldest event rather than the newest.
        g_queue_head = (g_queue_head + 1) % PLUCK_QUEUE_CAP;
        g_queue_len -= 1;
    }
    int idx = (g_queue_head + g_queue_len) % PLUCK_QUEUE_CAP;
    PluckEvent *ev = &g_queue[idx];
    memset(ev, 0, sizeof(*ev));
    ev->kind = kind;
    ev->a = a;
    ev->b = b;
    ev->c = c;
    ev->d = d;
    ev->e = e;
    ev->x = x;
    ev->y = y;
    ev->dx = dx;
    ev->dy = dy;
    if (text != NULL && text_len > 0) {
        if (text_len > sizeof(ev->text)) text_len = sizeof(ev->text);
        memcpy(ev->text, text, text_len);
        ev->text_len = (int32_t)text_len;
    }
    g_queue_len += 1;
    pluck_wake_pump();
}

static void pluck_push_event(int32_t kind, int32_t a, int64_t b, int64_t c, int64_t d, int64_t e) {
    pluck_push_event_full(kind, a, b, c, d, e, 0.0, 0.0, 0.0, 0.0, NULL, 0);
}

int pluck_poll_event(PluckEvent *out) {
    if (out == NULL || g_queue_len <= 0) return 0;
    *out = g_queue[g_queue_head];
    g_queue_head = (g_queue_head + 1) % PLUCK_QUEUE_CAP;
    g_queue_len -= 1;
    return 1;
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

static NSString *pluck_nsstring(const uint8_t *bytes, size_t len) {
    if (bytes == NULL || len == 0) return @"";
    NSString *s = [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding];
    return s ?: @"";
}

static uint32_t pluck_mods_from_cocoa(NSEventModifierFlags flags) {
    uint32_t m = 0;
    if (flags & NSEventModifierFlagShift) m |= PLUCK_MOD_SHIFT;
    if (flags & NSEventModifierFlagControl) m |= PLUCK_MOD_CTRL;
    if (flags & NSEventModifierFlagOption) m |= PLUCK_MOD_OPT;
    if (flags & NSEventModifierFlagCommand) m |= PLUCK_MOD_CMD;
    return m;
}

static UInt32 pluck_mods_to_carbon(uint32_t mods) {
    UInt32 c = 0;
    if (mods & PLUCK_MOD_SHIFT) c |= shiftKey;
    if (mods & PLUCK_MOD_CTRL) c |= controlKey;
    if (mods & PLUCK_MOD_OPT) c |= optionKey;
    if (mods & PLUCK_MOD_CMD) c |= cmdKey;
    return c;
}

// ---------------------------------------------------------------------------
// Login item (launch at login)
// ---------------------------------------------------------------------------

enum {
    PLUCK_LOGIN_ITEM_ERROR = -1,
    PLUCK_LOGIN_ITEM_OFF = 0,
    PLUCK_LOGIN_ITEM_ON = 1,
    PLUCK_LOGIN_ITEM_NEEDS_APPROVAL = 2,
};

// macOS owns this setting (it can also be changed in System Settings), so always ask it.
static int pluck_login_item_status(void) {
    switch ([SMAppService mainAppService].status) {
        case SMAppServiceStatusEnabled: return PLUCK_LOGIN_ITEM_ON;
        case SMAppServiceStatusRequiresApproval: return PLUCK_LOGIN_ITEM_NEEDS_APPROVAL;
        default: return PLUCK_LOGIN_ITEM_OFF;
    }
}

// ---------------------------------------------------------------------------
// Shortcut recorder view (Settings window)
// ---------------------------------------------------------------------------

@interface PluckRecorderView : NSView
@property (nonatomic, assign) NSInteger slot;
@property (nonatomic, copy) NSString *shortcutText;
@property (nonatomic, assign) BOOL recording;
@end

@implementation PluckRecorderView

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)becomeFirstResponder { return YES; }

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect r = NSInsetRect(self.bounds, 1.5, 1.5);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:6.0 yRadius:6.0];

    [[NSColor controlBackgroundColor] setFill];
    [path fill];

    NSColor *border = self.recording ? [NSColor controlAccentColor] : [NSColor separatorColor];
    [border setStroke];
    path.lineWidth = self.recording ? 2.0 : 1.0;
    [path stroke];

    NSString *text;
    NSFont *font;
    NSColor *color;
    if (self.recording) {
        text = @"Press shortcut…";
        font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];
        color = [NSColor secondaryLabelColor];
    } else {
        text = (self.shortcutText.length > 0) ? self.shortcutText : @"—";
        font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
        color = [NSColor labelColor];
    }

    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = NSTextAlignmentCenter;
    ps.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: color,
        NSParagraphStyleAttributeName: ps,
    };
    NSSize sz = [text sizeWithAttributes:attrs];
    NSRect tr = NSMakeRect(6.0, (self.bounds.size.height - sz.height) / 2.0, self.bounds.size.width - 12.0, sz.height);
    [text drawInRect:tr withAttributes:attrs];
}

- (void)mouseDown:(NSEvent *)event {
    (void)event;
    if (self.recording) return;
    if (self.window) [self.window makeFirstResponder:self];
    pluck_push_event(PLUCK_EV_SETTINGS_RECORD_START, (int32_t)self.slot, 0, 0, 0, 0);
}

- (void)handleRecordKey:(NSEvent *)event {
    if (!self.recording) return;
    uint16_t keyCode = event.keyCode;
    if (keyCode == 53) { // Escape cancels recording.
        pluck_push_event(PLUCK_EV_SETTINGS_CANCEL, (int32_t)self.slot, (int64_t)keyCode, 0, 0, 0);
        return;
    }
    // Ignore bare modifier key presses (they arrive via flagsChanged anyway).
    if (keyCode == 54 || keyCode == 55 || keyCode == 56 || keyCode == 57 ||
        keyCode == 58 || keyCode == 59 || keyCode == 60 || keyCode == 61 || keyCode == 62) {
        return;
    }
    uint32_t mods = pluck_mods_from_cocoa(event.modifierFlags);
    pluck_push_event(PLUCK_EV_SETTINGS_KEY, (int32_t)self.slot, (int64_t)keyCode, (int64_t)mods, 0, 0);
}

- (void)keyDown:(NSEvent *)event {
    if (!self.recording) {
        [super keyDown:event];
        return;
    }
    [self handleRecordKey:event];
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (self.recording && event.type == NSEventTypeKeyDown) {
        [self handleRecordKey:event];
        return YES;
    }
    return [super performKeyEquivalent:event];
}

- (void)flagsChanged:(NSEvent *)event {
    // Swallow modifier changes while recording.
    if (!self.recording) [super flagsChanged:event];
}

@end

// ---------------------------------------------------------------------------
// Controller
// ---------------------------------------------------------------------------

static EventHotKeyRef g_selected_hotkey = NULL;
static EventHotKeyRef g_full_hotkey = NULL;
static EventHandlerRef g_hotkey_handler = NULL;
static const OSType PLUCK_HOTKEY_SIGNATURE = 'PLCK';

static OSStatus pluck_hotkey_callback(EventHandlerCallRef nextHandler, EventRef event, void *userData) {
    (void)nextHandler;
    (void)userData;
    EventHotKeyID hotKeyID;
    memset(&hotKeyID, 0, sizeof(hotKeyID));
    OSStatus err = GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID,
                                     NULL, sizeof(hotKeyID), NULL, &hotKeyID);
    if (err != noErr) return noErr;
    if (hotKeyID.signature == PLUCK_HOTKEY_SIGNATURE) {
        if (hotKeyID.id == 1) {
            pluck_push_event(PLUCK_EV_CAPTURE_SELECTED, 0, 0, 0, 0, 0);
        } else if (hotKeyID.id == 2) {
            pluck_push_event(PLUCK_EV_CAPTURE_FULL, 0, 0, 0, 0, 0);
        }
    }
    return noErr;
}

@interface PluckController : NSObject <NSWindowDelegate>
@property (nonatomic, strong) NSStatusItem *statusItem;
@property (nonatomic, strong) NSMenu *statusMenu;
@property (nonatomic, strong) NSMenuItem *captureSelectedItem;
@property (nonatomic, strong) NSMenuItem *captureFullItem;
@property (nonatomic, strong) NSWindow *settingsWindow;
@property (nonatomic, strong) PluckRecorderView *selectedRecorder;
@property (nonatomic, strong) PluckRecorderView *fullRecorder;
@property (nonatomic, strong) NSTextField *warningLabel;
@property (nonatomic, strong) NSButton *loginItemCheckbox;
@end

@implementation PluckController

- (void)install {
    [self ensureSettingsWindow];
    [self installMainMenu];
    [self installStatusItem];
    [self installHotkeyHandler];
}

- (NSMenuItem *)menuItemWithTitle:(NSString *)title action:(SEL)action key:(NSString *)key {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];
    item.target = self;
    return item;
}

- (void)installMainMenu {
    // A minimal (hidden) app menu so ⌘, and ⌘Q work while the Settings window is key.
    NSMenu *mainMenu = [[NSMenu alloc] init];
    NSMenuItem *appMenuItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:appMenuItem];

    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Pluck"];
    [appMenu addItem:[self menuItemWithTitle:@"Settings…" action:@selector(menuOpenSettings:) key:@","]];
    [appMenu addItem:[self menuItemWithTitle:@"Quit Pluck" action:@selector(menuQuit:) key:@"q"]];
    appMenuItem.submenu = appMenu;

    [NSApp setMainMenu:mainMenu];
}

- (void)installStatusItem {
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];

    NSStatusBarButton *button = self.statusItem.button;
    button.target = self;
    button.action = @selector(statusItemClicked:);
    [button sendActionOn:(NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp)];

    NSImage *image = [NSImage imageWithSystemSymbolName:@"camera.viewfinder"
                               accessibilityDescription:@"Pluck"];
    if (image != nil) {
        image.template = YES;
        button.image = image;
    } else {
        button.title = @"P";
    }
    button.imagePosition = NSImageOnly;
    button.toolTip = @"Pluck";

    self.statusMenu = [[NSMenu alloc] initWithTitle:@"Pluck"];
    self.captureSelectedItem = [self menuItemWithTitle:@"Capture Selected Area"
                                                action:@selector(menuCaptureSelected:)
                                                   key:@""];
    self.captureFullItem = [self menuItemWithTitle:@"Capture Full Area"
                                            action:@selector(menuCaptureFull:)
                                               key:@""];
    [self.statusMenu addItem:self.captureSelectedItem];
    [self.statusMenu addItem:self.captureFullItem];
    [self.statusMenu addItem:[NSMenuItem separatorItem]];
    [self.statusMenu addItem:[self menuItemWithTitle:@"Settings…"
                                              action:@selector(menuOpenSettings:)
                                                 key:@","]];
    [self.statusMenu addItem:[NSMenuItem separatorItem]];
    [self.statusMenu addItem:[self menuItemWithTitle:@"Quit Pluck"
                                              action:@selector(menuQuit:)
                                                 key:@"q"]];
}

- (void)installHotkeyHandler {
    if (g_hotkey_handler != NULL) return;
    EventTypeSpec eventType = { kEventClassKeyboard, kEventHotKeyPressed };
    InstallEventHandler(GetApplicationEventTarget(), pluck_hotkey_callback, 1,
                        &eventType, NULL, &g_hotkey_handler);
}

- (void)statusItemClicked:(id)sender {
    (void)sender;
    NSEvent *event = [NSApp currentEvent];
    BOOL rightClick = (event != nil) &&
        (event.type == NSEventTypeRightMouseUp || event.type == NSEventTypeRightMouseDown ||
         (event.type == NSEventTypeLeftMouseUp &&
          (event.modifierFlags & NSEventModifierFlagControl) != 0));
    if (rightClick) {
        [self.statusItem popUpStatusItemMenu:self.statusMenu];
    } else {
        pluck_push_event(PLUCK_EV_CAPTURE_SELECTED, 0, 0, 0, 0, 0);
    }
}

- (void)menuCaptureSelected:(id)sender {
    (void)sender;
    pluck_push_event(PLUCK_EV_CAPTURE_SELECTED, 0, 0, 0, 0, 0);
}

- (void)menuCaptureFull:(id)sender {
    (void)sender;
    pluck_push_event(PLUCK_EV_CAPTURE_FULL, 0, 0, 0, 0, 0);
}

- (void)menuOpenSettings:(id)sender {
    (void)sender;
    pluck_push_event(PLUCK_EV_OPEN_SETTINGS, 0, 0, 0, 0, 0);
}

- (void)menuQuit:(id)sender {
    (void)sender;
    pluck_push_event(PLUCK_EV_QUIT, 0, 0, 0, 0, 0);
}

- (void)settingsResetClicked:(id)sender {
    (void)sender;
    pluck_push_event(PLUCK_EV_SETTINGS_RESET, 0, 0, 0, 0, 0);
}

- (void)settingsLoginItemClicked:(id)sender {
    (void)sender;
    BOOL on = self.loginItemCheckbox.state == NSControlStateValueOn;
    pluck_push_event(PLUCK_EV_SETTINGS_LOGIN_ITEM, on ? 1 : 0, 0, 0, 0, 0);
}

- (void)refreshLoginItem {
    self.loginItemCheckbox.state = pluck_login_item_status() == PLUCK_LOGIN_ITEM_ON
        ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)windowDidBecomeKey:(NSNotification *)notification {
    if (notification.object != self.settingsWindow) return;
    // The user may be coming back from approving Pluck in System Settings.
    NSControlStateValue before = self.loginItemCheckbox.state;
    [self refreshLoginItem];
    if (before == NSControlStateValueOff && self.loginItemCheckbox.state == NSControlStateValueOn) {
        [self setWarning:@""];
    }
}

- (void)settingsDoneClicked:(id)sender {
    (void)sender;
    [self.settingsWindow close];
}

- (void)windowWillClose:(NSNotification *)notification {
    if (notification.object == self.settingsWindow) {
        pluck_push_event(PLUCK_EV_SETTINGS_CLOSED, 0, 0, 0, 0, 0);
    }
}

- (NSTextField *)makeLabel:(NSString *)text frame:(NSRect)frame font:(NSFont *)font color:(NSColor *)color {
    NSTextField *label = [NSTextField labelWithString:text];
    label.frame = frame;
    label.font = font;
    label.textColor = color;
    label.drawsBackground = NO;
    label.selectable = NO;
    return label;
}

- (void)ensureSettingsWindow {
    if (self.settingsWindow != nil) return;

    NSRect contentRect = NSMakeRect(0, 0, 440, 296);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:contentRect
                                                   styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.title = @"Pluck Settings";
    window.releasedWhenClosed = NO;
    window.delegate = self;
    [window center];

    NSView *content = window.contentView;

    NSTextField *title = [self makeLabel:@"Keyboard Shortcuts"
                                   frame:NSMakeRect(24, 254, 392, 22)
                                    font:[NSFont systemFontOfSize:15.0 weight:NSFontWeightSemibold]
                                   color:[NSColor labelColor]];
    [content addSubview:title];

    NSTextField *subtitle = [self makeLabel:@"Click a shortcut, then press a new key combination. Press Esc to cancel."
                                      frame:NSMakeRect(24, 232, 392, 16)
                                       font:[NSFont systemFontOfSize:11.0]
                                      color:[NSColor secondaryLabelColor]];
    [content addSubview:subtitle];

    NSTextField *selLabel = [self makeLabel:@"Capture Selected Area"
                                      frame:NSMakeRect(24, 186, 186, 20)
                                       font:[NSFont systemFontOfSize:13.0]
                                      color:[NSColor labelColor]];
    [content addSubview:selLabel];

    self.selectedRecorder = [[PluckRecorderView alloc] initWithFrame:NSMakeRect(220, 180, 196, 32)];
    self.selectedRecorder.slot = 1;
    self.selectedRecorder.shortcutText = @"";
    [content addSubview:self.selectedRecorder];

    NSTextField *fullLabel = [self makeLabel:@"Capture Full Area"
                                       frame:NSMakeRect(24, 146, 186, 20)
                                        font:[NSFont systemFontOfSize:13.0]
                                       color:[NSColor labelColor]];
    [content addSubview:fullLabel];

    self.fullRecorder = [[PluckRecorderView alloc] initWithFrame:NSMakeRect(220, 140, 196, 32)];
    self.fullRecorder.slot = 2;
    self.fullRecorder.shortcutText = @"";
    [content addSubview:self.fullRecorder];

    NSBox *separator = [[NSBox alloc] initWithFrame:NSMakeRect(24, 122, 392, 1)];
    separator.boxType = NSBoxSeparator;
    [content addSubview:separator];

    self.loginItemCheckbox = [NSButton checkboxWithTitle:@"Launch Pluck at login"
                                                  target:self
                                                  action:@selector(settingsLoginItemClicked:)];
    self.loginItemCheckbox.frame = NSMakeRect(24, 88, 392, 20);
    [content addSubview:self.loginItemCheckbox];

    self.warningLabel = [self makeLabel:@""
                                  frame:NSMakeRect(24, 56, 392, 18)
                                   font:[NSFont systemFontOfSize:11.0]
                                  color:[NSColor systemRedColor]];
    self.warningLabel.hidden = YES;
    [content addSubview:self.warningLabel];

    NSButton *resetButton = [NSButton buttonWithTitle:@"Reset Shortcuts"
                                               target:self
                                               action:@selector(settingsResetClicked:)];
    resetButton.frame = NSMakeRect(24, 16, 160, 30);
    resetButton.bezelStyle = NSBezelStyleRounded;
    [content addSubview:resetButton];

    NSButton *doneButton = [NSButton buttonWithTitle:@"Done"
                                              target:self
                                              action:@selector(settingsDoneClicked:)];
    doneButton.frame = NSMakeRect(332, 16, 84, 30);
    doneButton.bezelStyle = NSBezelStyleRounded;
    [content addSubview:doneButton];

    self.settingsWindow = window;
}

- (void)showSettings {
    [self ensureSettingsWindow];
    [self refreshLoginItem];
    [NSApp activateIgnoringOtherApps:YES];
    [self.settingsWindow makeKeyAndOrderFront:nil];
}

- (void)setShortcutLabels:(NSString *)selectedLabel full:(NSString *)fullLabel {
    self.selectedRecorder.shortcutText = selectedLabel;
    self.fullRecorder.shortcutText = fullLabel;
    [self.selectedRecorder setNeedsDisplay:YES];
    [self.fullRecorder setNeedsDisplay:YES];

    self.captureSelectedItem.title = [NSString stringWithFormat:@"Capture Selected Area (%@)", selectedLabel];
    self.captureFullItem.title = [NSString stringWithFormat:@"Capture Full Area (%@)", fullLabel];
}

- (void)setWarning:(NSString *)message {
    self.warningLabel.stringValue = message ?: @"";
    self.warningLabel.hidden = (message.length == 0);
}

- (void)setRecordingSlot:(NSInteger)slot {
    self.selectedRecorder.recording = (slot == 1);
    self.fullRecorder.recording = (slot == 2);
    [self.selectedRecorder setNeedsDisplay:YES];
    [self.fullRecorder setNeedsDisplay:YES];
    if (slot == 1) {
        [self.settingsWindow makeFirstResponder:self.selectedRecorder];
    } else if (slot == 2) {
        [self.settingsWindow makeFirstResponder:self.fullRecorder];
    } else if (self.settingsWindow.firstResponder == self.selectedRecorder ||
               self.settingsWindow.firstResponder == self.fullRecorder) {
        [self.settingsWindow makeFirstResponder:nil];
    }
}

- (int)registerHotkeysSelectedMods:(uint32_t)selectedMods
                      selectedKey:(uint32_t)selectedKey
                          fullMods:(uint32_t)fullMods
                           fullKey:(uint32_t)fullKey {
    if (g_selected_hotkey != NULL) {
        UnregisterEventHotKey(g_selected_hotkey);
        g_selected_hotkey = NULL;
    }
    if (g_full_hotkey != NULL) {
        UnregisterEventHotKey(g_full_hotkey);
        g_full_hotkey = NULL;
    }

    EventHotKeyID selectedID = { .signature = PLUCK_HOTKEY_SIGNATURE, .id = 1 };
    EventHotKeyID fullID = { .signature = PLUCK_HOTKEY_SIGNATURE, .id = 2 };

    OSStatus selectedErr = RegisterEventHotKey(selectedKey, pluck_mods_to_carbon(selectedMods),
                                               selectedID, GetApplicationEventTarget(), 0,
                                               &g_selected_hotkey);
    OSStatus fullErr = RegisterEventHotKey(fullKey, pluck_mods_to_carbon(fullMods),
                                           fullID, GetApplicationEventTarget(), 0,
                                           &g_full_hotkey);

    if (selectedErr != noErr) {
        if (g_selected_hotkey != NULL) {
            UnregisterEventHotKey(g_selected_hotkey);
            g_selected_hotkey = NULL;
        }
        return (int)selectedErr;
    }
    if (fullErr != noErr) {
        if (g_full_hotkey != NULL) {
            UnregisterEventHotKey(g_full_hotkey);
            g_full_hotkey = NULL;
        }
        return (int)fullErr;
    }
    return 0;
}

- (void)shutdown {
    if (g_selected_hotkey != NULL) {
        UnregisterEventHotKey(g_selected_hotkey);
        g_selected_hotkey = NULL;
    }
    if (g_full_hotkey != NULL) {
        UnregisterEventHotKey(g_full_hotkey);
        g_full_hotkey = NULL;
    }
    if (g_hotkey_handler != NULL) {
        RemoveEventHandler(g_hotkey_handler);
        g_hotkey_handler = NULL;
    }
    if (self.settingsWindow != nil) {
        self.settingsWindow.delegate = nil;
        [self.settingsWindow close];
        self.settingsWindow = nil;
    }
    if (self.statusItem != nil) {
        [[NSStatusBar systemStatusBar] removeStatusItem:self.statusItem];
        self.statusItem = nil;
    }
}

@end

static PluckController *g_controller = nil;

// ---------------------------------------------------------------------------
// Display info & ScreenCaptureKit capture
// ---------------------------------------------------------------------------

typedef struct {
    int32_t display_id;
    int32_t is_main;
    double logical_width;
    double logical_height;
    int32_t pixel_width;
    int32_t pixel_height;
    double scale;
} PluckDisplayInfo;

static NSScreen *pluck_active_screen(void) {
    NSPoint mouse = [NSEvent mouseLocation];
    for (NSScreen *screen in [NSScreen screens]) {
        if (NSPointInRect(mouse, screen.frame)) return screen;
    }
    return [NSScreen mainScreen];
}

static CGDirectDisplayID pluck_screen_display_id(NSScreen *screen) {
    NSNumber *num = screen.deviceDescription[@"NSScreenNumber"];
    return num != nil ? (CGDirectDisplayID)num.unsignedIntValue : CGMainDisplayID();
}

int pluck_active_display_info(PluckDisplayInfo *out) {
    if (out == NULL) return -1;
    NSScreen *screen = pluck_active_screen();
    if (screen == nil) return -2;
    NSSize size = screen.frame.size;
    double scale = screen.backingScaleFactor;
    out->display_id = (int32_t)pluck_screen_display_id(screen);
    out->is_main = (pluck_screen_display_id(screen) == CGMainDisplayID()) ? 1 : 0;
    out->logical_width = (double)size.width;
    out->logical_height = (double)size.height;
    out->pixel_width = (int32_t)lround((double)size.width * scale);
    out->pixel_height = (int32_t)lround((double)size.height * scale);
    out->scale = scale;
    return 0;
}

// ScreenCaptureKit's shareable-content query costs 60-150 ms; cache it in the background
// so the hotkey path only pays for the screenshot itself.
static NSObject *g_content_lock = nil;
static SCShareableContent *g_content_cache = nil;
static double g_content_cache_time = 0.0;
static BOOL g_content_fetching = NO;
static BOOL g_screenshot_warmed = NO;

static double pluck_mono_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1000000.0;
}

static NSObject *pluck_content_lock(void) {
    if (g_content_lock == nil) {
        g_content_lock = [[NSObject alloc] init];
    }
    return g_content_lock;
}

// One tiny 64x64 screenshot warms ScreenCaptureKit's screenshot pipeline after launch,
// cutting the first real capture from ~130 ms to ~50 ms.
static void pluck_warm_screenshot_with_content(SCShareableContent *content) {
    NSObject *lock = pluck_content_lock();
    @synchronized(lock) {
        if (g_screenshot_warmed || content == nil) return;
        g_screenshot_warmed = YES;
    }
    SCDisplay *target = nil;
    for (SCDisplay *d in content.displays) { target = d; break; }
    if (target == nil) return;
    SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:target excludingWindows:@[]];
    SCStreamConfiguration *tiny = [[SCStreamConfiguration alloc] init];
    tiny.width = 64;
    tiny.height = 64;
    tiny.showsCursor = NO;
    tiny.capturesAudio = NO;
    tiny.colorSpaceName = kCGColorSpaceSRGB;
    tiny.pixelFormat = kCVPixelFormatType_32BGRA;
    [SCScreenshotManager captureImageWithFilter:filter
                                  configuration:tiny
                              completionHandler:^(CGImageRef image, NSError *error) {
        (void)image;
        (void)error;
    }];
}

static void pluck_start_content_fetch(void) {
    NSObject *lock = pluck_content_lock();
    @synchronized(lock) {
        if (g_content_fetching) return;
        g_content_fetching = YES;
    }
    double started = pluck_mono_ms();
    BOOL trace = getenv("PLUCK_CAPTURE_TRACE") != NULL;
    if (trace) fprintf(stderr, "pluck-bridge: content prefetch start\n");
    [SCShareableContent getShareableContentWithCompletionHandler:^(SCShareableContent *c, NSError *e) {
        (void)e;
        @synchronized(lock) {
            g_content_fetching = NO;
            if (c != nil) {
                g_content_cache = c;
                g_content_cache_time = pluck_mono_ms();
            }
        }
        if (trace) fprintf(stderr, "pluck-bridge: content prefetch done %.1fms (displays=%lu)\n", pluck_mono_ms() - started, (unsigned long)c.displays.count);
        pluck_warm_screenshot_with_content(c);
    }];
}

static SCShareableContent *pluck_fetch_content_sync(void) {
    __block SCShareableContent *content = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [SCShareableContent getShareableContentWithCompletionHandler:^(SCShareableContent *c, NSError *e) {
        (void)e;
        content = c;
        dispatch_semaphore_signal(sem);
    }];
    if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)3 * NSEC_PER_SEC)) != 0) {
        return nil;
    }
    return content;
}

void pluck_prefetch_capture(void) {
    @autoreleasepool {
        if (!CGPreflightScreenCaptureAccess()) return;
        pluck_start_content_fetch();
    }
}

int pluck_capture_active(uint8_t *buf, size_t buf_len) {
    @autoreleasepool {
        // Intentionally do not gate on CGPreflightScreenCaptureAccess(): it can stay stale
        // after a grant changes. Let ScreenCaptureKit be the source of truth.
        NSScreen *screen = pluck_active_screen();
        if (screen == nil) return -2;
        CGDirectDisplayID displayID = pluck_screen_display_id(screen);
        double scale = screen.backingScaleFactor;
        int32_t want_w = (int32_t)lround((double)screen.frame.size.width * scale);
        int32_t want_h = (int32_t)lround((double)screen.frame.size.height * scale);
        if (want_w <= 0 || want_h <= 0) return -2;
        if (buf_len < (size_t)want_w * (size_t)want_h * 4u) return -3;

        NSObject *lock = pluck_content_lock();
        SCShareableContent *content = nil;
        double now = pluck_mono_ms();
        @synchronized(lock) {
            if (g_content_cache != nil && now - g_content_cache_time < 30000.0) {
                content = g_content_cache;
            }
        }
        BOOL used_cache = (content != nil);
        BOOL trace = getenv("PLUCK_CAPTURE_TRACE") != NULL;
        double c0 = pluck_mono_ms();
        if (trace) fprintf(stderr, "pluck-bridge: capture content %s\n", used_cache ? "HIT" : "MISS");
        if (content == nil) {
            content = pluck_fetch_content_sync();
            if (content == nil) return -5;
            @synchronized(lock) {
                g_content_cache = content;
                g_content_cache_time = pluck_mono_ms();
            }
        }

        SCDisplay *target = nil;
        for (SCDisplay *d in content.displays) {
            if (d.displayID == displayID) { target = d; break; }
        }
        if (target == nil && used_cache) {
            // Display list changed since the cache was filled: refetch once.
            content = pluck_fetch_content_sync();
            if (content == nil) return -5;
            @synchronized(lock) {
                g_content_cache = content;
                g_content_cache_time = pluck_mono_ms();
            }
            for (SCDisplay *d in content.displays) {
                if (d.displayID == displayID) { target = d; break; }
            }
        }
        if (target == nil) return -6;
        double c1 = pluck_mono_ms();

        int32_t w = (int32_t)target.width;
        int32_t h = (int32_t)target.height;
        if (w <= 0 || h <= 0) return -2;
        if (buf_len < (size_t)w * (size_t)h * 4u) return -3;

        SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:target excludingWindows:@[]];
        SCStreamConfiguration *config = [[SCStreamConfiguration alloc] init];
        config.width = (size_t)w;
        config.height = (size_t)h;
        config.showsCursor = NO;
        config.capturesAudio = NO;
        config.scalesToFit = NO;
        config.colorSpaceName = kCGColorSpaceSRGB;
        config.pixelFormat = kCVPixelFormatType_32BGRA;

        __block CGImageRef captured = NULL;
        dispatch_semaphore_t sem2 = dispatch_semaphore_create(0);
        [SCScreenshotManager captureImageWithFilter:filter
                                      configuration:config
                                  completionHandler:^(CGImageRef image, NSError *error) {
            (void)error;
            if (image != NULL) captured = CGImageRetain(image);
            dispatch_semaphore_signal(sem2);
        }];
        if (dispatch_semaphore_wait(sem2, dispatch_time(DISPATCH_TIME_NOW, (int64_t)5 * NSEC_PER_SEC)) != 0) {
            return -4;
        }
        if (captured == NULL) return -7;
        double c2 = pluck_mono_ms();

        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef ctx = CGBitmapContextCreate(buf, (size_t)w, (size_t)h, 8, (size_t)w * 4u,
                                                 cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(cs);
        if (ctx == NULL) {
            CGImageRelease(captured);
            return -8;
        }
        CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
        CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), captured);
        CGContextRelease(ctx);
        if (trace) {
            CGColorSpaceRef imgcs = CGImageGetColorSpace(captured);
            fprintf(stderr, "pluck-bridge: image bpc=%zu bpp=%zu bpr=%zu info=0x%x alpha=%d cs=%s\n",
                    CGImageGetBitsPerComponent(captured), CGImageGetBitsPerPixel(captured), CGImageGetBytesPerRow(captured),
                    CGImageGetBitmapInfo(captured), (int)CGImageGetAlphaInfo(captured),
                    imgcs ? (CGColorSpaceGetName(imgcs) ? "named" : "unnamed") : "nil");
            if (imgcs != NULL) {
                CFStringRef csn = CGColorSpaceCopyName(imgcs);
                if (csn != NULL) { fprintf(stderr, "pluck-bridge: cs name %s\n", [(__bridge NSString *)csn UTF8String]); CFRelease(csn); }
            }
        }
        CGImageRelease(captured);
        if (trace) fprintf(stderr, "pluck-bridge: content_ready=%.1fms screenshot=%.1fms convert=%.1fms\n", c1 - c0, c2 - c1, pluck_mono_ms() - c2);
        // Refresh the shareable-content cache after the screenshot so the next hotkey is warm
        // without this 60 ms fetch contending with the screenshot request.
        pluck_start_content_fetch();
        return 0;
    }
}

// ---------------------------------------------------------------------------
// Fullscreen capture overlay window
// ---------------------------------------------------------------------------

@class PluckOverlayView;

// Borderless windows refuse key status by default; the overlay must receive keyDown
// for Esc, Cmd+C / Ctrl+C, Undo, and inline text editing.
@interface PluckOverlayWindow : NSWindow
@end
@implementation PluckOverlayWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }
@end

static NSWindow *g_overlay_window = nil;
static PluckOverlayView *g_overlay_view = nil;
static NSCursor *g_overlay_cursor = nil;

@interface PluckOverlayView : NSView
@property (nonatomic, strong) NSTrackingArea *hoverArea;
@end

@implementation PluckOverlayView

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)becomeFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.hoverArea != nil) [self removeTrackingArea:self.hoverArea];
    NSTrackingAreaOptions opts = NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited |
                                 NSTrackingActiveAlways | NSTrackingInVisibleRect;
    self.hoverArea = [[NSTrackingArea alloc] initWithRect:self.bounds options:opts owner:self userInfo:nil];
    [self addTrackingArea:self.hoverArea];
}

- (void)resetCursorRects {
    NSCursor *cursor = (g_overlay_cursor != nil) ? g_overlay_cursor : [NSCursor crosshairCursor];
    [self addCursorRect:self.bounds cursor:cursor];
}

- (void)pushMouse:(NSEvent *)event kind:(int32_t)kind button:(int32_t)button {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    uint32_t mods = pluck_mods_from_cocoa(event.modifierFlags);
    pluck_push_event_full(kind, button, (int64_t)event.clickCount, (int64_t)mods, 0, 0,
                          (double)p.x, (double)p.y, 0.0, 0.0, NULL, 0);
}

- (void)mouseDown:(NSEvent *)event {
    if (self.window != nil) {
        [self.window makeKeyWindow];
        [self.window makeFirstResponder:self];
    }
    [self pushMouse:event kind:PLUCK_EV_OVERLAY_MOUSE_DOWN button:0];
}
- (void)mouseDragged:(NSEvent *)event {
    [self pushMouse:event kind:PLUCK_EV_OVERLAY_MOUSE_DRAG button:0];
}
- (void)mouseUp:(NSEvent *)event {
    [self pushMouse:event kind:PLUCK_EV_OVERLAY_MOUSE_UP button:0];
}
- (void)mouseMoved:(NSEvent *)event {
    [self pushMouse:event kind:PLUCK_EV_OVERLAY_MOUSE_MOVE button:0];
}
- (void)rightMouseDown:(NSEvent *)event {
    if (self.window != nil) {
        [self.window makeKeyWindow];
        [self.window makeFirstResponder:self];
    }
    [self pushMouse:event kind:PLUCK_EV_OVERLAY_MOUSE_DOWN button:1];
}
- (void)rightMouseUp:(NSEvent *)event {
    [self pushMouse:event kind:PLUCK_EV_OVERLAY_MOUSE_UP button:1];
}

- (void)scrollWheel:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    uint32_t mods = pluck_mods_from_cocoa(event.modifierFlags);
    pluck_push_event_full(PLUCK_EV_OVERLAY_SCROLL, 0, 0, (int64_t)mods, 0, 0,
                          (double)p.x, (double)p.y,
                          (double)event.scrollingDeltaX, (double)event.scrollingDeltaY, NULL, 0);
}

- (void)keyDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    uint32_t mods = pluck_mods_from_cocoa(event.modifierFlags);
    NSString *chars = event.characters ?: @"";
    const char *utf8 = chars.UTF8String ?: "";
    size_t n = strlen(utf8);
    if (n > 31) {
        n = 31;
        while (n > 0 && (((unsigned char)utf8[n]) & 0xC0) == 0x80) n--;
    }
    pluck_push_event_full(PLUCK_EV_OVERLAY_KEY_DOWN, 0, (int64_t)event.keyCode, (int64_t)mods, 0, 0,
                          (double)p.x, (double)p.y, 0.0, 0.0, utf8, n);
}

- (void)keyUp:(NSEvent *)event { (void)event; }
- (void)flagsChanged:(NSEvent *)event { (void)event; }

@end

static void pluck_free_pixels(void *info, const void *data, size_t size) {
    (void)info;
    (void)size;
    free((void *)data);
}

// The overlay is shown from a small ring of IOSurfaces that the window server reads directly.
// Handing Core Animation a new CGImage per frame made it copy and re-upload the whole screen
// (~17 ms at 3440x1440); with surfaces only the pixels that changed are written.
#define PLUCK_SURFACE_MAX 4
#define PLUCK_DIRTY_MAX 256

typedef struct { int32_t x, y, w, h; } PluckRect;

typedef struct {
    IOSurfaceRef surface;
    uint64_t presented;             // Sequence number of its last present.
    BOOL all_dirty;                 // Needs a full copy.
    int dirty_count;                // Otherwise: regions that changed since it was last shown.
    PluckRect dirty[PLUCK_DIRTY_MAX];
} PluckSurface;

static PluckSurface g_surfaces[PLUCK_SURFACE_MAX];
static int g_surface_count = 0;
static int32_t g_surface_w = 0;
static int32_t g_surface_h = 0;
static uint64_t g_present_seq = 0;
static BOOL g_unpresented = NO;     // The frame has changes no surface has shown yet.
static double g_last_present_ms = 0.0;
static double g_frame_interval_ms = 0.0;

static void pluck_surfaces_release(void) {
    for (int i = 0; i < g_surface_count; i++) {
        CFRelease(g_surfaces[i].surface);
    }
    memset(g_surfaces, 0, sizeof(g_surfaces));
    g_surface_count = 0;
    g_unpresented = NO;
    g_last_present_ms = 0.0;
}

static PluckSurface *pluck_surface_add(void) {
    if (g_surface_count >= PLUCK_SURFACE_MAX) return NULL;
    NSDictionary *props = @{
        (id)kIOSurfaceWidth: @(g_surface_w),
        (id)kIOSurfaceHeight: @(g_surface_h),
        (id)kIOSurfaceBytesPerElement: @4,
        (id)kIOSurfacePixelFormat: @((uint32_t)kCVPixelFormatType_32BGRA),
    };
    IOSurfaceRef surface = IOSurfaceCreate((__bridge CFDictionaryRef)props);
    if (surface == NULL) return NULL;
    IOSurfaceSetValue(surface, kIOSurfaceColorSpace, kCGColorSpaceSRGB);
    PluckSurface *slot = &g_surfaces[g_surface_count++];
    slot->surface = surface;
    slot->presented = 0;
    slot->all_dirty = YES;
    slot->dirty_count = 0;
    return slot;
}

// The least recently shown surface the window server is done with. The two newest are never
// reused: the server may not have picked them up yet, so IOSurfaceIsInUse can still say no.
static PluckSurface *pluck_surface_next(void) {
    PluckSurface *best = NULL;
    for (int i = 0; i < g_surface_count; i++) {
        PluckSurface *s = &g_surfaces[i];
        if (s->presented + 2 > g_present_seq) continue;
        if (IOSurfaceIsInUse(s->surface)) continue;
        if (best == NULL || s->presented < best->presented) best = s;
    }
    return (best != NULL) ? best : pluck_surface_add();
}

static void pluck_surface_copy(PluckSurface *s, const uint8_t *pixels, PluckRect r) {
    size_t src_stride = (size_t)g_surface_w * 4u;
    size_t dst_stride = IOSurfaceGetBytesPerRow(s->surface);
    uint8_t *base = (uint8_t *)IOSurfaceGetBaseAddress(s->surface);
    for (int32_t y = r.y; y < r.y + r.h; y++) {
        const uint32_t *restrict src = (const uint32_t *)(const void *)(pixels + (size_t)y * src_stride) + r.x;
        uint32_t *restrict dst = (uint32_t *)(void *)(base + (size_t)y * dst_stride) + r.x;
        for (int32_t x = 0; x < r.w; x++) { // RGBA -> BGRA
            uint32_t v = src[x];
            dst[x] = (v & 0xFF00FF00u) | ((v >> 16) & 0xFFu) | ((v & 0xFFu) << 16);
        }
    }
}

static void pluck_mark_dirty(const int32_t *rects, size_t count) {
    for (int i = 0; i < g_surface_count; i++) {
        PluckSurface *s = &g_surfaces[i];
        for (size_t k = 0; k < count && !s->all_dirty; k++) {
            if (s->dirty_count >= PLUCK_DIRTY_MAX) { s->all_dirty = YES; break; }
            const int32_t *v = rects + k * 4;
            int32_t x0 = MAX(v[0], 0), y0 = MAX(v[1], 0);
            int32_t x1 = MIN(v[0] + v[2], g_surface_w), y1 = MIN(v[1] + v[3], g_surface_h);
            if (x0 >= x1 || y0 >= y1) continue;
            s->dirty[s->dirty_count++] = (PluckRect){ x0, y0, x1 - x0, y1 - y0 };
        }
    }
    if (count > 0) g_unpresented = YES;
}

// Show the frame. `rects` holds x,y,w,h for each region changed since the previous call.
// Returns 1 when every surface is still on its way to the screen: the regions are remembered,
// so the caller just calls again shortly.
static int pluck_present_pixels(const uint8_t *pixels, size_t len, int32_t width, int32_t height,
                                const int32_t *rects, size_t rect_count) {
    if (g_overlay_view == nil) return -1;
    if (width <= 0 || height <= 0) return -2;
    if (len < (size_t)width * (size_t)height * 4u) return -2;
    if (width != g_surface_w || height != g_surface_h) {
        pluck_surfaces_release();
        g_surface_w = width;
        g_surface_h = height;
    }
    pluck_mark_dirty(rects, rect_count);
    if (!g_unpresented) return 0;

    PluckSurface *s = pluck_surface_next();
    if (s == NULL) return (g_surface_count > 0) ? 1 : -3;
    if (IOSurfaceLock(s->surface, 0, NULL) != kIOReturnSuccess) return -4;
    if (s->all_dirty) {
        pluck_surface_copy(s, pixels, (PluckRect){ 0, 0, width, height });
    } else {
        for (int i = 0; i < s->dirty_count; i++) pluck_surface_copy(s, pixels, s->dirty[i]);
    }
    IOSurfaceUnlock(s->surface, 0, NULL);
    s->all_dirty = NO;
    s->dirty_count = 0;
    s->presented = ++g_present_seq;
    g_unpresented = NO;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    g_overlay_view.layer.contents = (__bridge id)s->surface;
    [CATransaction commit];
    [CATransaction flush]; // Send it now instead of at the end of the run loop turn.
    g_last_present_ms = pluck_mono_ms();
    return 0;
}

// Milliseconds until another present is worthwhile. A mouse can report far more often than the
// display refreshes; frames beyond the refresh rate would only queue up and add latency.
int pluck_overlay_frame_delay(void) {
    double left = g_last_present_ms + g_frame_interval_ms - pluck_mono_ms();
    return (left > 0.0) ? (int)ceil(left) : 0;
}

void pluck_overlay_close(void) {
    @autoreleasepool {
        if (g_overlay_window != nil) {
            [g_overlay_window orderOut:nil];
        }
        if (g_overlay_view != nil) {
            g_overlay_view.layer.contents = nil;
        }
        pluck_surfaces_release();
        g_overlay_cursor = nil;
        [[NSCursor arrowCursor] set];
    }
}

// Creates the fullscreen borderless overlay window once and keeps it hidden for reuse.
static void pluck_ensure_overlay_window(NSRect frame) {
    if (g_overlay_window == nil) {
        NSWindow *window = [[PluckOverlayWindow alloc] initWithContentRect:frame
                                                                 styleMask:NSWindowStyleMaskBorderless
                                                                   backing:NSBackingStoreBuffered
                                                                     defer:NO];
        window.level = (NSWindowLevel)NSScreenSaverWindowLevel;
        window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                    NSWindowCollectionBehaviorFullScreenAuxiliary |
                                    NSWindowCollectionBehaviorStationary |
                                    NSWindowCollectionBehaviorIgnoresCycle;
        window.opaque = YES;
        window.backgroundColor = [NSColor blackColor];
        window.hasShadow = NO;
        window.releasedWhenClosed = NO;
        window.hidesOnDeactivate = NO;
        window.acceptsMouseMovedEvents = YES;
        window.movableByWindowBackground = NO;
        // The overlay shows the screen as it already looks, so AppKit's default zoom when a
        // window appears would read as the whole screen scaling up.
        window.animationBehavior = NSWindowAnimationBehaviorNone;

        PluckOverlayView *view = [[PluckOverlayView alloc] initWithFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        view.wantsLayer = YES;
        view.layer.backgroundColor = [[NSColor blackColor] CGColor];
        view.layer.contentsGravity = kCAGravityResize;
        view.layer.magnificationFilter = kCAFilterLinear;
        view.layer.minificationFilter = kCAFilterLinear;
        view.layer.opaque = YES;
        window.contentView = view;

        g_overlay_window = window;
        g_overlay_view = view;
    }
    [g_overlay_window setFrame:frame display:YES];
    g_overlay_view.frame = NSMakeRect(0, 0, frame.size.width, frame.size.height);
}

void pluck_overlay_precreate(void) {
    @autoreleasepool {
        NSScreen *screen = [NSScreen mainScreen];
        if (screen == nil) return;
        pluck_ensure_overlay_window(screen.frame);
        [g_overlay_window orderOut:nil];
    }
}

int pluck_overlay_open(const uint8_t *pixels, size_t len, int32_t width, int32_t height,
                       double scale, int32_t full_mode) {
    @autoreleasepool {
        (void)full_mode;
        (void)scale;
        NSScreen *screen = pluck_active_screen();
        if (screen == nil) return -1;
        NSRect frame = screen.frame;

        pluck_ensure_overlay_window(frame);
        g_overlay_cursor = [NSCursor crosshairCursor];

        // Fill the window while it is still hidden, so it never appears empty (black).
        pluck_surfaces_release();
        const int32_t all[4] = { 0, 0, width, height };
        int rc = pluck_present_pixels(pixels, len, width, height, all, 1);
        if (rc != 0) return rc;

        [NSApp activateIgnoringOtherApps:YES];
        [g_overlay_window makeKeyAndOrderFront:nil];
        [g_overlay_window makeKeyWindow];
        [g_overlay_window makeFirstResponder:g_overlay_view];
        [g_overlay_cursor set];

        // One millisecond under the refresh period, so pacing never misses a refresh.
        NSInteger fps = screen.maximumFramesPerSecond;
        g_frame_interval_ms = 1000.0 / (double)(fps > 0 ? fps : 60) - 1.0;

        return 0;
    }
}

int pluck_overlay_present(const uint8_t *pixels, size_t len, int32_t width, int32_t height,
                          const int32_t *rects, size_t rects_len) {
    @autoreleasepool {
        return pluck_present_pixels(pixels, len, width, height, rects, rects_len / 4u);
    }
}

void pluck_overlay_set_cursor(int32_t kind) {
    @autoreleasepool {
        if (g_overlay_view == nil) return;
        if (kind == 1) {
            g_overlay_cursor = [NSCursor arrowCursor];
        } else if (kind == 2) {
            g_overlay_cursor = [NSCursor openHandCursor];
        } else if (kind == 3) {
            g_overlay_cursor = [NSCursor resizeUpDownCursor];
        } else if (kind == 4) {
            g_overlay_cursor = [NSCursor resizeLeftRightCursor];
        } else if (kind == 5) {
            g_overlay_cursor = [NSCursor closedHandCursor];
        } else {
            g_overlay_cursor = [NSCursor crosshairCursor];
        }
        if (g_overlay_window != nil) {
            [g_overlay_window invalidateCursorRectsForView:g_overlay_view];
        }
        [g_overlay_cursor set];
    }
}

int64_t pluck_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000LL + (int64_t)(ts.tv_nsec / 1000000LL);
}

void pluck_debug_flush(void) {
    @autoreleasepool {
        [CATransaction flush];
    }
}

int pluck_debug_overlay_visible(void) {
    return (g_overlay_window != nil && g_overlay_window.visible) ? 1 : 0;
}

int pluck_debug_overlay_is_key(void) {
    return (g_overlay_window != nil && g_overlay_window.isKeyWindow) ? 1 : 0;
}

int pluck_debug_overlay_can_become_key(void) {
    return (g_overlay_window != nil && g_overlay_window.canBecomeKeyWindow) ? 1 : 0;
}

int pluck_debug_overlay_first_responder_is_view(void) {
    return (g_overlay_window != nil && g_overlay_window.firstResponder == g_overlay_view) ? 1 : 0;
}

void pluck_debug_post_mouse(int32_t kind, double x, double y, int32_t mods) {
    @autoreleasepool {
        if (g_overlay_window == nil) return;
        NSEventType type;
        if (kind == 0) type = NSEventTypeLeftMouseDown;
        else if (kind == 1) type = NSEventTypeLeftMouseDragged;
        else if (kind == 2) type = NSEventTypeLeftMouseUp;
        else return;
        NSRect frame = g_overlay_window.frame;
        NSPoint loc = NSMakePoint((CGFloat)x, frame.size.height - (CGFloat)y);
        NSEventModifierFlags flags = 0;
        if (mods & PLUCK_MOD_SHIFT) flags |= NSEventModifierFlagShift;
        if (mods & PLUCK_MOD_CTRL) flags |= NSEventModifierFlagControl;
        if (mods & PLUCK_MOD_OPT) flags |= NSEventModifierFlagOption;
        if (mods & PLUCK_MOD_CMD) flags |= NSEventModifierFlagCommand;
        NSEvent *ev = [NSEvent mouseEventWithType:type
                                         location:loc
                                    modifierFlags:flags
                                        timestamp:[[NSProcessInfo processInfo] systemUptime]
                                     windowNumber:g_overlay_window.windowNumber
                                          context:nil
                                      eventNumber:0
                                       clickCount:1
                                         pressure:(kind == 2) ? 0.0 : 1.0];
        if (ev != nil) [NSApp postEvent:ev atStart:NO];
    }
}

void pluck_debug_post_key(int32_t key_code, const uint8_t *chars, size_t len, uint32_t mods) {
    @autoreleasepool {
        NSString *s = pluck_nsstring(chars, len);
        NSEventModifierFlags flags = 0;
        if (mods & PLUCK_MOD_SHIFT) flags |= NSEventModifierFlagShift;
        if (mods & PLUCK_MOD_CTRL) flags |= NSEventModifierFlagControl;
        if (mods & PLUCK_MOD_OPT) flags |= NSEventModifierFlagOption;
        if (mods & PLUCK_MOD_CMD) flags |= NSEventModifierFlagCommand;
        unsigned short kc = (key_code < 0) ? 0 : (unsigned short)key_code;
        NSEvent *ev = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                       location:NSZeroPoint
                                  modifierFlags:flags
                                      timestamp:[[NSProcessInfo processInfo] systemUptime]
                                   windowNumber:(g_overlay_window != nil) ? g_overlay_window.windowNumber : 0
                                        context:nil
                                     characters:s
                    charactersIgnoringModifiers:s
                                      isARepeat:NO
                                        keyCode:kc];
        [NSApp postEvent:ev atStart:NO];
    }
}

// ---------------------------------------------------------------------------
// Clipboard, save panel, image encoding, HUD toast
// ---------------------------------------------------------------------------

// TIFF for apps that do not read PNG, encoded straight from the pixels rather than by decoding
// the PNG again. `pixels` only has to stay valid for the duration of the call.
static NSData *pluck_tiff_from_pixels(const uint8_t *pixels, size_t len, int32_t width, int32_t height) {
    if (pixels == NULL || width <= 0 || height <= 0) return nil;
    size_t need = (size_t)width * (size_t)height * 4u;
    if (len < need) return nil;
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, pixels, need, NULL);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate((size_t)width, (size_t)height, 8, 32, (size_t)width * 4u, cs,
                                     kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big,
                                     provider, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(cs);
    if (image == NULL) return nil;
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
                                                                  CFSTR("public.tiff"), 1, NULL);
    BOOL ok = NO;
    if (dest != NULL) {
        CGImageDestinationAddImage(dest, image, NULL);
        ok = CGImageDestinationFinalize(dest);
        CFRelease(dest);
    }
    CGImageRelease(image);
    return ok ? data : nil;
}

int pluck_clipboard_write_image(const uint8_t *png, size_t len, const uint8_t *pixels, size_t pixels_len,
                                int32_t width, int32_t height) {
    @autoreleasepool {
        if (png == NULL || len == 0) return -1;
        NSData *data = [NSData dataWithBytes:png length:len];
        if (data == nil) return -2;
        NSPasteboard *pb = [NSPasteboard generalPasteboard];
        [pb clearContents];
        BOOL ok = [pb setData:data forType:NSPasteboardTypePNG];
        NSData *tiff = pluck_tiff_from_pixels(pixels, pixels_len, width, height);
        if (tiff != nil) [pb setData:tiff forType:NSPasteboardTypeTIFF];
        return ok ? 0 : -3;
    }
}

int pluck_default_filename(uint8_t *out, size_t cap) {
    @autoreleasepool {
        NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
        fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        fmt.dateFormat = @"yyyy-MM-dd_HH-mm-ss";
        NSString *name = [NSString stringWithFormat:@"Pluck_%@.png", [fmt stringFromDate:[NSDate date]]];
        const char *utf8 = name.UTF8String;
        if (utf8 == NULL) return -1;
        size_t n = strlen(utf8);
        if (n > cap) return -2;
        memcpy(out, utf8, n);
        return (int)n;
    }
}

int pluck_save_panel(const uint8_t *hint, size_t hint_len, uint8_t *out_path, size_t out_cap) {
    @autoreleasepool {
        BOOL overlayWasVisible = (g_overlay_window != nil && g_overlay_window.visible);
        if (overlayWasVisible) [g_overlay_window orderOut:nil];
        [NSApp activateIgnoringOtherApps:YES];

        NSSavePanel *panel = [NSSavePanel savePanel];
        panel.nameFieldStringValue = pluck_nsstring(hint, hint_len);
        panel.canCreateDirectories = YES;
        panel.allowedContentTypes = @[UTTypePNG, UTTypeJPEG];
        panel.allowsOtherFileTypes = NO;
        panel.extensionHidden = NO;

        NSModalResponse response = [panel runModal];
        NSString *path = nil;
        if (response == NSModalResponseOK && panel.URL != nil) {
            path = panel.URL.path;
        }
        if (overlayWasVisible) {
            [g_overlay_window makeKeyAndOrderFront:nil];
            if (g_overlay_view != nil) [g_overlay_window makeFirstResponder:g_overlay_view];
        }
        if (path == nil) return -1;
        const char *utf8 = path.fileSystemRepresentation;
        if (utf8 == NULL) return -2;
        size_t n = strlen(utf8);
        if (n > out_cap) return -3;
        memcpy(out_path, utf8, n);
        return (int)n;
    }
}

int pluck_encode_jpeg(const uint8_t *pixels, size_t len, int32_t width, int32_t height,
                      double quality, uint8_t *out, size_t out_cap) {
    @autoreleasepool {
        if (pixels == NULL || width <= 0 || height <= 0) return -1;
        size_t need = (size_t)width * (size_t)height * 4u;
        if (len < need) return -1;
        uint8_t *copy = (uint8_t *)malloc(need);
        if (copy == NULL) return -1;
        memcpy(copy, pixels, need);
        CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, copy, need, pluck_free_pixels);
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGImageRef image = CGImageCreate((size_t)width, (size_t)height, 8, 32, (size_t)width * 4u,
                                         cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big,
                                         provider, NULL, false, kCGRenderingIntentDefault);
        CGDataProviderRelease(provider);
        CGColorSpaceRelease(cs);
        if (image == NULL) return -2;
        NSMutableData *data = [NSMutableData data];
        CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
                                                                      CFSTR("public.jpeg"), 1, NULL);
        if (dest == NULL) {
            CGImageRelease(image);
            return -3;
        }
        NSDictionary *props = @{ (id)kCGImageDestinationLossyCompressionQuality: @(quality) };
        CGImageDestinationAddImage(dest, image, (__bridge CFDictionaryRef)props);
        BOOL ok = CGImageDestinationFinalize(dest);
        CFRelease(dest);
        CGImageRelease(image);
        if (!ok) return -3;
        if (data.length > out_cap) return -10 - (int)data.length;
        memcpy(out, data.bytes, data.length);
        return (int)data.length;
    }
}

void pluck_show_toast(const uint8_t *message, size_t len) {
    @autoreleasepool {
        NSString *text = pluck_nsstring(message, len);
        if (text.length == 0) return;
        NSScreen *screen = pluck_active_screen();
        if (screen == nil) return;
        NSRect sf = screen.frame;

        NSFont *font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
        NSDictionary *attrs = @{ NSFontAttributeName: font };
        NSSize textSize = [text sizeWithAttributes:attrs];
        CGFloat w = ceil(textSize.width) + 32.0;
        CGFloat h = 36.0;
        NSRect frame = NSMakeRect(sf.origin.x + (sf.size.width - w) * 0.5,
                                  sf.origin.y + sf.size.height * 0.13, w, h);

        NSWindow *toast = [[NSWindow alloc] initWithContentRect:frame
                                                       styleMask:NSWindowStyleMaskBorderless
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        toast.level = (NSWindowLevel)(NSScreenSaverWindowLevel + 10);
        toast.opaque = NO;
        toast.backgroundColor = [NSColor clearColor];
        toast.hasShadow = YES;
        toast.releasedWhenClosed = NO;
        toast.ignoresMouseEvents = YES;
        toast.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                   NSWindowCollectionBehaviorFullScreenAuxiliary |
                                   NSWindowCollectionBehaviorStationary |
                                   NSWindowCollectionBehaviorIgnoresCycle;
        NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
        view.wantsLayer = YES;
        view.layer.backgroundColor = [[NSColor colorWithSRGBRed:24.0/255.0 green:24.0/255.0 blue:27.0/255.0 alpha:0.94] CGColor];
        view.layer.cornerRadius = 10.0;
        NSTextField *label = [NSTextField labelWithString:text];
        label.font = font;
        label.textColor = [NSColor whiteColor];
        label.alignment = NSTextAlignmentCenter;
        label.frame = NSMakeRect(0, (h - textSize.height) * 0.5, w, textSize.height);
        [view addSubview:label];
        toast.contentView = view;
        [toast orderFrontRegardless];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [toast orderOut:nil];
            [toast close];
        });
    }
}

// ---------------------------------------------------------------------------
// Smoke-test helpers (env-gated by Blood; harmless in normal runs)
// ---------------------------------------------------------------------------

void pluck_debug_push(int32_t kind, int32_t a, int64_t b, int64_t c) {
    pluck_push_event(kind, a, b, c, 0, 0);
}

void pluck_debug_push_pointer(int32_t kind, int32_t a, int64_t b, int64_t c, double x, double y, double dx, double dy) {
    pluck_push_event_full(kind, a, b, c, 0, 0, x, y, dx, dy, NULL, 0);
}

void pluck_debug_push_text_key(int64_t key_code, int64_t mods, const uint8_t *text, size_t len) {
    pluck_push_event_full(PLUCK_EV_OVERLAY_KEY_DOWN, 0, key_code, mods, 0, 0, 0.0, 0.0, 0.0, 0.0,
                          (const char *)text, len);
}

int pluck_debug_status_item_present(void) {
    return (g_controller != nil && g_controller.statusItem != nil &&
            g_controller.statusItem.button != nil && g_controller.statusItem.button.window != nil) ? 1 : 0;
}

int pluck_debug_settings_visible(void) {
    return (g_controller != nil && g_controller.settingsWindow != nil &&
            g_controller.settingsWindow.visible) ? 1 : 0;
}

int pluck_debug_write_clipboard_png(const uint8_t *path, size_t len) {
    @autoreleasepool {
        NSData *d = [[NSPasteboard generalPasteboard] dataForType:NSPasteboardTypePNG];
        if (d == nil) return -1;
        NSString *p = pluck_nsstring(path, len);
        return [d writeToFile:p atomically:YES] ? 0 : -2;
    }
}

int pluck_debug_snapshot_settings(void) {
    @autoreleasepool {
        if (g_controller == nil || g_controller.settingsWindow == nil) return -1;
        NSView *view = g_controller.settingsWindow.contentView;
        [view layoutSubtreeIfNeeded];
        NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
        if (rep == nil) return -2;
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        if (png == nil) return -3;
        return [png writeToFile:@"/tmp/pluck_settings.png" atomically:YES] ? 0 : -4;
    }
}

int pluck_debug_clipboard_has_png(void) {
    NSData *d = [[NSPasteboard generalPasteboard] dataForType:NSPasteboardTypePNG];
    return (d != nil && d.length > 8) ? 1 : 0;
}

void pluck_debug_close_settings(void) {
    if (g_controller != nil && g_controller.settingsWindow != nil) {
        [g_controller.settingsWindow close];
    }
}

// ---------------------------------------------------------------------------
// C API exposed to Blood
// ---------------------------------------------------------------------------

int pluck_app_init(void) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        g_controller = [[PluckController alloc] init];
        [g_controller install];
        [app finishLaunching];
        pluck_ensure_overlay_window([NSScreen mainScreen].frame);
        [g_overlay_window orderOut:nil];
    }
    return 0;
}

void pluck_app_shutdown(void) {
    @autoreleasepool {
        if (g_overlay_window != nil) {
            [g_overlay_window orderOut:nil];
            g_overlay_window.contentView = nil;
            [g_overlay_window close];
            g_overlay_window = nil;
            g_overlay_view = nil;
        }
        pluck_surfaces_release();
        [g_controller shutdown];
        g_controller = nil;
    }
}

void pluck_pump(int32_t timeout_ms) {
    @autoreleasepool {
        NSDate *limit = (timeout_ms <= 0)
            ? [NSDate distantPast]
            : [NSDate dateWithTimeIntervalSinceNow:(double)timeout_ms / 1000.0];
        g_pump_waiting = timeout_ms > 0;
        NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny
                                            untilDate:limit
                                               inMode:NSDefaultRunLoopMode
                                              dequeue:YES];
        g_pump_waiting = NO;
        if (event != nil) {
            [NSApp sendEvent:event];
            while ((event = [NSApp nextEventMatchingMask:NSEventMaskAny
                                               untilDate:[NSDate distantPast]
                                                  inMode:NSDefaultRunLoopMode
                                                 dequeue:YES]) != nil) {
                [NSApp sendEvent:event];
            }
        }
        CFRunLoopRunInMode((CFStringRef)NSDefaultRunLoopMode, 0.0, false);
    }
}

int pluck_update_shortcuts(uint32_t selected_mods, uint32_t selected_key,
                           uint32_t full_mods, uint32_t full_key,
                           const uint8_t *selected_label, size_t selected_len,
                           const uint8_t *full_label, size_t full_len) {
    @autoreleasepool {
        [g_controller setShortcutLabels:pluck_nsstring(selected_label, selected_len)
                                    full:pluck_nsstring(full_label, full_len)];
        return [g_controller registerHotkeysSelectedMods:selected_mods
                                             selectedKey:selected_key
                                                fullMods:full_mods
                                                 fullKey:full_key];
    }
}

void pluck_settings_show(void) {
    @autoreleasepool {
        [g_controller showSettings];
    }
}

void pluck_settings_set_warning(const uint8_t *message, size_t len) {
    @autoreleasepool {
        [g_controller setWarning:pluck_nsstring(message, len)];
    }
}

void pluck_settings_set_recording(int32_t slot) {
    @autoreleasepool {
        [g_controller setRecordingSlot:(NSInteger)slot];
    }
}

// Returns the resulting PLUCK_LOGIN_ITEM_* status and syncs the Settings checkbox to it.
int pluck_login_item_set(int32_t enabled) {
    @autoreleasepool {
        SMAppService *service = [SMAppService mainAppService];
        int status = pluck_login_item_status();
        NSError *error = nil;
        BOOL ok = YES;
        if (enabled && status != PLUCK_LOGIN_ITEM_ON) {
            ok = [service registerAndReturnError:&error];
        } else if (!enabled && status != PLUCK_LOGIN_ITEM_OFF) {
            ok = [service unregisterAndReturnError:&error];
        }
        status = pluck_login_item_status();
        // Registering reports an error when the user has switched Pluck off in System
        // Settings; that case is "needs approval", not a failure.
        if (!ok && !(enabled && status == PLUCK_LOGIN_ITEM_NEEDS_APPROVAL)) {
            NSLog(@"pluck: login item change failed: %@", error);
            status = PLUCK_LOGIN_ITEM_ERROR;
        }
        [g_controller refreshLoginItem];
        return status;
    }
}

int pluck_login_item_can_auto_enable(void) {
    @autoreleasepool {
        NSString *path = [NSBundle mainBundle].bundlePath;
        if (![path.pathExtension isEqualToString:@"app"]) return 0;
        NSString *userApps = [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"];
        return ([path hasPrefix:@"/Applications/"] ||
                [path hasPrefix:[userApps stringByAppendingString:@"/"]]) ? 1 : 0;
    }
}

void pluck_open_login_item_settings(void) {
    [SMAppService openSystemSettingsLoginItems];
}

int pluck_permission_status(void) {
    return CGPreflightScreenCaptureAccess() ? 1 : 0;
}

int pluck_permission_request(void) {
    return CGRequestScreenCaptureAccess() ? 1 : 0;
}

void pluck_open_permission_settings(void) {
    @autoreleasepool {
        NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"];
        if (url != nil) {
            [[NSWorkspace sharedWorkspace] openURL:url];
        }
    }
}

void pluck_show_permission_guide(void) {
    @autoreleasepool {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Pluck needs Screen Recording permission";
        alert.informativeText = @"To capture your screen, allow Pluck in System Settings → Privacy & Security → Screen & System Audio Recording, then try again. If Pluck is already listed and enabled, turn its switch off and on again, then try again.";
        [alert addButtonWithTitle:@"Open System Settings"];
        [alert addButtonWithTitle:@"Not Now"];
        if ([alert runModal] == NSAlertFirstButtonReturn) {
            pluck_open_permission_settings();
        }
    }
}
