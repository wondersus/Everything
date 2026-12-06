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

#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <errno.h>
#include <fcntl.h>
#include <pwd.h>
#include <unistd.h>
#include <string.h>
#include <strings.h>

/* Keep these values in sync with configure_local_folders in lib.rs. */
enum personal_folder_status {
    PERSONAL_READY, PERSONAL_MISSING, PERSONAL_RELOCATED, PERSONAL_UNREADABLE,
};

/* Check the real account before probing the filesystem. Isolated CLI profiles
   can point HOME at an ordinary test or workspace directory. */
bool wx_is_login_home(const char *home) {
    struct passwd pwd, *entry = NULL;
    char buffer[8192];
    if (getpwuid_r(geteuid(), &pwd, buffer, sizeof(buffer), &entry) || !entry) return true;
    return !strcasecmp(home, entry->pw_dir);
}

/* Called only for the standard folders under the permitted home.
   The check uses directory attributes and a descriptor without enumerating children. */
int wx_personal_folder_status(const char *path) {
    struct stat st;
    struct statfs mount;
    if (lstat(path, &st)) return errno == ENOENT ? PERSONAL_MISSING : PERSONAL_UNREADABLE;
    if (!S_ISDIR(st.st_mode) || (st.st_flags & SF_DATALESS)) return PERSONAL_RELOCATED;
    if (statfs(path, &mount)) return PERSONAL_UNREADABLE;
    if (!(mount.f_flags & MNT_LOCAL)) return PERSONAL_RELOCATED;

    char names[8192];
    ssize_t size = listxattr(path, names, sizeof(names), XATTR_NOFOLLOW);
    if (size < 0) return PERSONAL_UNREADABLE;
    for (const char *name = names; name < names + size; name += strlen(name) + 1) {
        if (!strncasecmp(name, "com.apple.fileprovider", strlen("com.apple.fileprovider")) ||
            !strncasecmp(name, "com.apple.ubiquity", strlen("com.apple.ubiquity")) ||
            !strncasecmp(name, "com.apple.clouddocs", strlen("com.apple.clouddocs")) ||
            !strncasecmp(name, "com.apple.icloud", strlen("com.apple.icloud"))) return PERSONAL_RELOCATED;
    }
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, strlen(path), true);
    if (!url) return PERSONAL_UNREADABLE;
    CFTypeRef value = NULL;
    Boolean ok = CFURLCopyResourcePropertyForKey(url, kCFURLIsUbiquitousItemKey, &value, NULL);
    /* A successful query on an ordinary APFS directory may return no value.
       Errors, affirmative iCloud state and provider/dataless markers all fail closed. */
    bool ubiquitous = value && CFEqual(value, kCFBooleanTrue);
    if (value) CFRelease(value);
    CFRelease(url);
    if (!ok) return PERSONAL_UNREADABLE;
    if (ubiquitous) return PERSONAL_RELOCATED;
    int fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC);
    if (fd < 0) return PERSONAL_UNREADABLE;
    close(fd);
    return PERSONAL_READY;
}
