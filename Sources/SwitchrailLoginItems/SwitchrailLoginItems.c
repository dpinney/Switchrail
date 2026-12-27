#include "SwitchrailLoginItems.h"
#include <CoreServices/CoreServices.h>

static CFStringRef copyFilePath(CFURLRef url) {
    CFStringRef scheme = CFURLCopyScheme(url);
    if (!scheme) return NULL;
    bool file = CFEqual(scheme, CFSTR("file"));
    CFRelease(scheme);
    return file ? CFURLCopyFileSystemPath(url, kCFURLPOSIXPathStyle) : NULL;
}

// Compatibility path for locally signed apps. Keep the non-object insertion
// sentinel inside C, and never resolve a login item interactively.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
bool SwitchrailSetSessionLoginItem(CFURLRef appURL, bool enabled) {
    CFStringRef path = copyFilePath(appURL);
    if (!path) return false;
    LSSharedFileListRef list = LSSharedFileListCreate(NULL, kLSSharedFileListSessionLoginItems, NULL);
    CFArrayRef items = list ? LSSharedFileListCopySnapshot(list, NULL) : NULL;
    bool success = items != NULL;
    bool found = false;
    const LSSharedFileListResolutionFlags flags =
        kLSSharedFileListNoUserInteraction | kLSSharedFileListDoNotMountVolumes;
    for (CFIndex i = 0, count = items ? CFArrayGetCount(items) : 0; i < count; ++i) {
        LSSharedFileListItemRef item = (LSSharedFileListItemRef)CFArrayGetValueAtIndex(items, i);
        CFURLRef url = LSSharedFileListItemCopyResolvedURL(item, flags, NULL);
        if (!url) continue;
        CFStringRef candidate = copyFilePath(url);
        CFRelease(url);
        if (!candidate) continue;
        bool matches = CFEqual(candidate, path);
        CFRelease(candidate);
        if (!matches) continue;
        found = true;
        if (enabled) break;
        if (LSSharedFileListItemRemove(list, item) != noErr) success = false;
    }
    if (success && enabled && !found) {
        LSSharedFileListItemRef item = LSSharedFileListInsertItemURL(
            list, kLSSharedFileListItemLast, NULL, NULL, appURL, NULL, NULL);
        success = item != NULL;
        if (item) CFRelease(item);
    }
    if (items) CFRelease(items);
    if (list) CFRelease(list);
    CFRelease(path);
    return success;
}
#pragma clang diagnostic pop
