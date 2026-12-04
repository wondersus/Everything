#include <CoreServices/CoreServices.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>

/* Copy just the requested importer's property after the name/metadata filters ran. */
char *wx_copy_property(const char *path, const char *key) {
    CFStringRef filename = CFStringCreateWithCString(NULL, path, kCFStringEncodingUTF8);
    if (!filename) return NULL;
    MDItemRef item = MDItemCreate(NULL, filename);
    CFRelease(filename);
    if (!item) return NULL;
    CFStringRef name = CFStringCreateWithCString(NULL, key, kCFStringEncodingUTF8);
    CFTypeRef value = name ? MDItemCopyAttribute(item, name) : NULL;
    if (name) CFRelease(name);
    CFRelease(item);
    if (!value) return NULL;
    CFStringRef string = NULL;
    if (CFGetTypeID(value) == CFStringGetTypeID()) {
        string = (CFStringRef)CFRetain(value);
    } else if (CFGetTypeID(value) == CFArrayGetTypeID()) {
        CFArrayRef list = value;
        Boolean strings = true;
        for (CFIndex i = 0; i < CFArrayGetCount(list); ++i) {
            if (CFGetTypeID(CFArrayGetValueAtIndex(list, i)) != CFStringGetTypeID()) { strings = false; break; }
        }
        if (strings) string = CFStringCreateByCombiningStrings(NULL, list, CFSTR("\n"));
    } else if (CFGetTypeID(value) == CFNumberGetTypeID()) {
        string = CFStringCreateWithFormat(NULL, NULL, CFSTR("%@"), value);
    }
    CFRelease(value);
    if (!string) return NULL;
    CFIndex bytes = CFStringGetMaximumSizeForEncoding(CFStringGetLength(string), kCFStringEncodingUTF8) + 1;
    char *output = bytes > 0 ? malloc((size_t)bytes) : NULL;
    if (output && !CFStringGetCString(string, output, bytes, kCFStringEncodingUTF8)) { free(output); output = NULL; }
    CFRelease(string);
    return output;
}
