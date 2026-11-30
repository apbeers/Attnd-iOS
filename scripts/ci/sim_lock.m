// sim_lock.m — press the side (lock) button of a booted iPhone simulator (CI screenshots only; not part of the app).
//
// The Live Activity store screenshot is captured on the real Lock Screen. Xcode 27.x has no simctl /
// devicectl command that locks a simulator (only the Simulator app's Device > Lock menu, and XCTest's
// private pressLockButton), so this tool runs INSIDE the simulator and posts the HID event of the side
// button: a keyboard event on the consumer usage page (0x0C), usage Power (0x30), down then up, through
// an IOHIDEventSystemClient, the same way scripts/ci/duo_hinge.m posts the hinge events.
//
// This is undocumented private SPI and unverified on any given Xcode: screenshots.sh checks that the
// press took (the app writes Documents/attnd-screenshot-background once its scene left the
// foreground, and the capture must not be a black display) and otherwise uses the app's own drawing of
// the Live Activity (`live-activity-preview`), or fails with LIVE_ACTIVITY_SHOT=lock.
//
// Build (on the Mac, for the simulator):
//   xcrun -sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=17.0 -O2 -fobjc-arc \
//     -o build/sim-lock scripts/ci/sim_lock.m -framework IOKit -framework CoreFoundation \
//     -framework Foundation && codesign -f -s - build/sim-lock
// Run:
//   xcrun simctl spawn <udid> build/sim-lock [hold-milliseconds]   (one press; default 100 ms)

#import <Foundation/Foundation.h>

#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

typedef struct __IOHIDEvent *IOHIDEventRef;
typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;

// IOKit SPI (exported by the simulator runtime's IOKit).
extern IOHIDEventRef IOHIDEventCreateKeyboardEvent(CFAllocatorRef allocator, uint64_t timeStamp,
    uint32_t usagePage, uint32_t usage, Boolean down, uint32_t flags);
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreateWithType(CFAllocatorRef allocator, int type,
    CFDictionaryRef properties);
extern void IOHIDEventSystemClientDispatchEvent(IOHIDEventSystemClientRef client, IOHIDEventRef event);

enum {
    kConsumerPage = 0x0C,
    kConsumerPower = 0x30,  // the side / lock button
    kClientTypeSimple = 4,
};

static void post(IOHIDEventSystemClientRef client, Boolean down) {
    IOHIDEventRef event = IOHIDEventCreateKeyboardEvent(NULL, mach_absolute_time(), kConsumerPage, kConsumerPower, down, 0);
    if (event) {
        IOHIDEventSystemClientDispatchEvent(client, event);
        CFRelease(event);
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        int hold = argc > 1 ? atoi(argv[1]) : 100;
        if (hold < 10 || hold > 1500) hold = 100;  // a long hold would be the power-off / SOS gesture
        IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateWithType(NULL, kClientTypeSimple, NULL);
        if (!client) {
            fprintf(stderr, "sim-lock: cannot create a HID event system client\n");
            return 1;
        }
        post(client, true);
        usleep((useconds_t)hold * 1000);
        post(client, false);
        // Let the events leave before the process (and its HID client) goes away.
        usleep(20000);
        printf("sim-lock: side button pressed\n");
    }
    return 0;
}
