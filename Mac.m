#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <IOKit/IOKitLib.h>
#include <dlfcn.h>
#include "wheel.h"

// These two macOS functions are private. Never guess the device if they disappear.
static CFTypeRef (*copyHID)(CGEventRef);
static uint64_t (*senderID)(CFTypeRef);
static CFMachPortRef tap;
static bool paused, conflict;
static unsigned long reversed;

static int number(NSDictionary *properties, NSString *key) {
    id n = properties[key];
    return [n isKindOfClass:NSNumber.class] ? [n intValue] : -1;
}

static bool matchesSender(uint64_t sender) {
    static uint64_t last;
    static bool matched;
    if (!sender) return false;
    if (last == sender) return matched;
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(sender));
    if (!service) return false;
    CFMutableDictionaryRef raw = NULL;
    kern_return_t rc = IORegistryEntryCreateCFProperties(service, &raw, NULL, 0);
    IOObjectRelease(service);
    if (rc != KERN_SUCCESS || !raw) return false;
    NSDictionary *p = CFBridgingRelease(raw);
    NSString *transport = p[@"Transport"];
    bool bt = [@"Bluetooth" isEqual:transport] || [@"Bluetooth Low Energy" isEqual:transport];
    last = sender;
    matched = wb_matches(number(p, @"VendorID"), number(p, @"ProductID"),
                         number(p, @"PrimaryUsagePage"), number(p, @"PrimaryUsage"), bt);
    return matched;
}

static bool transform(CGEventRef event) {
    // Writing DeltaAxis1 recomputes the fixed and pixel values. Snapshot all first.
    const int32_t fields[] = {kCGScrollWheelEventDeltaAxis1, kCGScrollWheelEventFixedPtDeltaAxis1,
        kCGScrollWheelEventPointDeltaAxis1, kCGScrollWheelEventAcceleratedDeltaAxis1,
        kCGScrollWheelEventRawDeltaAxis1};
    enum { n = sizeof(fields) / sizeof(*fields) };
    double values[n];
    for (size_t i = 0; i < n; ++i) {
        values[i] = CGEventGetDoubleValueField(event, fields[i]);
        if (!isfinite(values[i])) return false;
    }
    if (!wb_reverse(fields, n, values, n)) return false;
    for (size_t i = 0; i < n; ++i)
        CGEventSetDoubleValueField(event, fields[i], values[i]);
    return true;
}

static CGEventRef scroll(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *ctx) {
    if (type == kCGEventTapDisabledByTimeout) CGEventTapEnable(tap, true);
    if (type != kCGEventScrollWheel || paused || conflict) return event;
    @autoreleasepool {
        CFTypeRef hid = copyHID(event);
        if (!hid) return event;
        uint64_t sender = senderID(hid);
        CFRelease(hid);
        if (matchesSender(sender) && transform(event)) ++reversed;
    }
    return event;
}

@interface Wheelback : NSObject <NSApplicationDelegate, NSMenuDelegate>
@end

@implementation Wheelback {
    NSStatusItem *item;
    NSMenuItem *state, *toggle, *permission, *count;
    NSTimer *waiting;
}
- (void)refresh {
    if (!tap && copyHID && senderID && AXIsProcessTrusted()) {
        tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
                               CGEventMaskBit(kCGEventScrollWheel), scroll, NULL);
        if (tap) {
            CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(NULL, tap, 0);
            CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
            CFRelease(source);
            [waiting invalidate];
        }
    }
    conflict = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.lujjjh.LinearMouse"].count ||
               [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.pilotmoon.scroll-reverser"].count;
    BOOL active = tap && CGEventTapIsEnabled(tap);
    NSString *message = !copyHID || !senderID ? @"Unsupported macOS version" :
        !AXIsProcessTrusted() ? @"Allow Accessibility to start" :
        !active ? @"Scroll access unavailable — reopen app" :
        conflict ? @"Quit LinearMouse or Scroll Reverser" :
        paused ? @"Reversal paused" : @"Reversing vertical scrolling";
    state.title = message;
    permission.hidden = active;
    toggle.hidden = !active || conflict;
    toggle.title = paused ? @"Resume" : @"Pause";
    count.title = [NSString stringWithFormat:@"Wheel events reversed: %lu", reversed];
    NSString *symbol = active && !paused && !conflict ? @"computermouse.fill" : @"computermouse";
    item.button.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:@"Wheelback"];
    item.button.toolTip = [@"Wheelback: " stringByAppendingString:message];
}
- (void)menuNeedsUpdate:(NSMenu *)menu { [self refresh]; }
- (void)toggle:(id)sender { paused = !paused; [self refresh]; }
- (void)permissions:(id)sender {
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt:@YES});
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSMenu *menu = [NSMenu new];
    menu.delegate = self;
    [menu addItemWithTitle:@"Wheelback · MX Master 3S" action:NULL keyEquivalent:@""];
    state = [menu addItemWithTitle:@"Starting" action:NULL keyEquivalent:@""];
    count = [menu addItemWithTitle:@"Wheel events" action:NULL keyEquivalent:@""];
    [menu addItem:NSMenuItem.separatorItem];
    permission = [menu addItemWithTitle:@"Open Accessibility Settings…" action:@selector(permissions:) keyEquivalent:@""];
    permission.target = self;
    toggle = [menu addItemWithTitle:@"Pause" action:@selector(toggle:) keyEquivalent:@""];
    toggle.target = self;
    [menu addItemWithTitle:@"Quit Wheelback" action:@selector(terminate:) keyEquivalent:@"q"];
    item.menu = menu;
    for (NSString *name in @[NSWorkspaceDidLaunchApplicationNotification, NSWorkspaceDidTerminateApplicationNotification]) {
        [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
            usingBlock:^(NSNotification *note) { [self refresh]; }];
    }
    [self refresh];
    if (!tap && copyHID && senderID) {
        waiting = [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *timer) { [self refresh]; }];
        if (!AXIsProcessTrusted()) {
            AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt:@YES});
        }
    }
}
@end

// Exercise real CoreGraphics fields without posting events or requesting permissions.
static int selfTest(uint64_t sender) {
    if (!copyHID || !senderID || (sender && !matchesSender(sender))) return 1;
    if (matchesSender(0)) return 2;
    for (int unit = 0; unit <= 1; ++unit) {
        CGEventRef event = CGEventCreateScrollWheelEvent(NULL, unit, 2, -5, 3);
        if (!event) return 3;
        int fields[] = {11, 93, 96, 12, 94, 97};
        double before[6];
        for (int i = 0; i < 6; ++i) before[i] = CGEventGetDoubleValueField(event, fields[i]);
        if (!transform(event)) return 4;
        for (int i = 0; i < 6; ++i)
            if (CGEventGetDoubleValueField(event, fields[i]) != (i < 3 ? -before[i] : before[i])) return 5;
        CFRelease(event);
    }
    puts("CoreGraphics and Blood checks passed");
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        copyHID = dlsym(RTLD_DEFAULT, "CGEventCopyIOHIDEvent");
        senderID = dlsym(RTLD_DEFAULT, "IOHIDEventGetSenderID");
        if (argc >= 2 && !strcmp(argv[1], "--test")) return selfTest(argc > 2 ? strtoull(argv[2], NULL, 0) : 0);
        NSApplication *app = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) Wheelback *delegate = [Wheelback new];
        app.delegate = delegate;
        [app run];
        (void)delegate;
    }
    return 0;
}
