/* Measure the current process once, immediately after opening a synthetic index.
   Compile with xcrun clang -O2 -I Sources/CNative/include Tests/open_memory.c -o build/open-memory */
#include "everything_mac_native.h"
#include <dlfcn.h>
#include <inttypes.h>
#include <mach/mach.h>
#include <stdio.h>

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "usage: %s library.dylib fixture.{db,efu}\n", argv[0]);
        return 1;
    }
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) {
        fprintf(stderr, "%s\n", dlerror());
        return 1;
    }
    __typeof__(cn_engine_open) *load = dlsym(library, "cn_engine_open");
    __typeof__(cn_buffer_free) *release = dlsym(library, "cn_buffer_free");
    __typeof__(cn_engine_close) *close_engine = dlsym(library, "cn_engine_close");
    __typeof__(cn_configure_local_folders) *configure = dlsym(library, "cn_configure_local_folders");
    if (!load || !release || !close_engine || !configure) {
        fputs("Missing Everything ABI functions\n", stderr);
        return 1;
    }

    release(configure(false));
    CNEngine *engine = NULL;
    CNBuffer reply = load(argv[2], &engine);
    int result = 0;
    mach_task_basic_info_data_t basic;
    struct task_vm_info memory;
    mach_msg_type_number_t basic_count = MACH_TASK_BASIC_INFO_COUNT;
    mach_msg_type_number_t vm_count = TASK_VM_INFO_COUNT;
    if (!engine) {
        fwrite(reply.data, 1, reply.len, stderr);
        result = 2;
    } else if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&basic, &basic_count)
            || task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&memory, &vm_count)) {
        fputs("task_info failed\n", stderr);
        result = 3;
    } else {
        printf("{\"rss_bytes\":%" PRIu64 ",\"peak_rss_bytes\":%" PRIu64
               ",\"footprint_bytes\":%" PRIu64 ",\"open\":",
               (uint64_t)basic.resident_size, (uint64_t)basic.resident_size_max,
               (uint64_t)memory.phys_footprint);
        fwrite(reply.data, 1, reply.len, stdout);
        puts("}");
    }
    release(reply);
    if (engine) close_engine(engine);
    return result;
}
