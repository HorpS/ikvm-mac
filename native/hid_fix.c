/* Balance an erroneous CFRelease in the Insyde iKVM 2.5.14 keyboard LED reader.
 * This Java VM agent changes one import in the affected library in memory.
 */
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/hid/IOHIDLib.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach/vm_prot.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

/* Only this verified vendor build has been inspected. */
static const uint8_t affected_uuid[] = {
    0x58, 0x6b, 0x32, 0xf3, 0xc7, 0x76, 0x3f, 0x63,
    0x96, 0x9c, 0x26, 0x88, 0x06, 0xf2, 0x01, 0x4b,
};

/* IOHIDDeviceGetValue -> IOHIDValueGetIntegerValue -> CFRelease. */
static const uint8_t affected_code[] = {
    0xe8, 0x83, 0xab, 0x00, 0x00, 0x89, 0x45, 0xcc, 0x31, 0xc0,
    0x3b, 0x45, 0xcc, 0x0f, 0x95, 0xc1, 0x80, 0xe1, 0x01, 0x0f,
    0xb6, 0xc1, 0x48, 0x63, 0xd0, 0x48, 0x83, 0xfa, 0x00, 0x0f,
    0x84, 0x05, 0x00, 0x00, 0x00, 0xe9, 0xef, 0x00, 0x00, 0x00,
    0xe9, 0x00, 0x00, 0x00, 0x00, 0x48, 0x8b, 0xbd, 0x78, 0xff,
    0xff, 0xff, 0xe8, 0x8b, 0xab, 0x00, 0x00, 0x89, 0xc1, 0x89,
    0x4d, 0xf0, 0x48, 0x8b, 0x85, 0x78, 0xff, 0xff, 0xff, 0x48,
    0x89, 0xc7, 0xe8, 0x1d, 0xab, 0x00, 0x00,
};
static const uint8_t affected_stub[] = {0xff, 0x25, 0x80, 0x3b, 0x00, 0x00};
static const uintptr_t code_offset = 0x1699a;
static const uintptr_t stub_offset = 0x21522;
static const uintptr_t import_offset = 0x250a8;

typedef IOReturn (*get_value_fn)(IOHIDDeviceRef, IOHIDElementRef, IOHIDValueRef *);

static IOReturn retained_get_value(IOHIDDeviceRef device, IOHIDElementRef element,
                                   IOHIDValueRef *value) {
    IOReturn result = IOHIDDeviceGetValue(device, element, value);
    if (result == kIOReturnSuccess && value && *value) {
        CFRetain(*value);
    }
    return result;
}

static void image_added(const struct mach_header *header, intptr_t slide) {
    (void)slide;
    if (header->magic != MH_MAGIC_64 || header->cputype != CPU_TYPE_X86_64) {
        return;
    }
    const struct mach_header_64 *image = (const struct mach_header_64 *)header;
    const struct load_command *command = (const struct load_command *)(image + 1);
    bool is_viewer = false;
    bool known_uuid = false;
    const struct segment_command_64 *text = NULL;
    const struct segment_command_64 *data = NULL;
    for (uint32_t i = 0; i < image->ncmds; i++) {
        switch (command->cmd) {
        case LC_ID_DYLIB: {
            const struct dylib_command *id = (const struct dylib_command *)command;
            const char *name = (const char *)id + id->dylib.name.offset;
            is_viewer = strcmp(name, "libiKVM64.jnilib") == 0;
            break;
        }
        case LC_UUID: {
            const struct uuid_command *uuid = (const struct uuid_command *)command;
            known_uuid = memcmp(uuid->uuid, affected_uuid, sizeof(affected_uuid)) == 0;
            break;
        }
        case LC_SEGMENT_64: {
            const struct segment_command_64 *segment = (const struct segment_command_64 *)command;
            if (strcmp(segment->segname, "__TEXT") == 0) text = segment;
            if (strcmp(segment->segname, "__DATA") == 0) data = segment;
            break;
        }
        }
        command = (const struct load_command *)((const char *)command + command->cmdsize);
    }
    if (!is_viewer) return;

    const uint8_t *base = (const uint8_t *)header;
    if (!known_uuid || !text || !data || text->vmaddr != 0 ||
        text->vmsize < stub_offset + sizeof(affected_stub) ||
        data->vmaddr > import_offset ||
        data->vmsize < import_offset - data->vmaddr + sizeof(get_value_fn) ||
        !(data->initprot & VM_PROT_WRITE) ||
        memcmp(base + code_offset, affected_code, sizeof(affected_code)) != 0 ||
        memcmp(base + stub_offset, affected_stub, sizeof(affected_stub)) != 0) {
        fputs("iKVM HID compatibility fix: unrecognized viewer build; skipped.\n", stderr);
        return;
    }

    /* The verified x86 stub uses this writable lazy import slot. No code bytes change. */
    get_value_fn *slot = (get_value_fn *)(base + import_offset);
    __atomic_store_n(slot, retained_get_value, __ATOMIC_RELEASE);
    fputs("iKVM HID compatibility fix applied.\n", stderr);
}

/* Java 8 calls this on startup for an -agentpath library. */
__attribute__((visibility("default")))
int Agent_OnLoad(void *vm, char *options, void *reserved) {
    (void)vm;
    (void)options;
    (void)reserved;
    _dyld_register_func_for_add_image(image_added);
    return 0;
}
