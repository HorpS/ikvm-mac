/*
 * Retina fix for the KVMFuse launcher window (Java VM agent, x86_64).
 *
 * Java 8 finds a screen's backing scale by comparing [deviceDescription[@"NSScreenNumber"] pointerValue]
 * with the display ID. Current macOS returns NULL from -[NSNumber pointerValue], so no screen matches,
 * Java falls back to scale 1, and macOS stretches the window: everything looks blurry on Retina screens.
 * This agent restores the old result (the number's value) for NSNumber only, in this process only.
 */
#import <Foundation/Foundation.h>
#include <objc/runtime.h>
#include <stdint.h>

typedef struct JavaVM_ JavaVM;

static void *number_pointer_value(id self, SEL command) {
    (void)command;
    return (void *)(uintptr_t)[(NSNumber *)self unsignedLongLongValue];
}

static void install(void) {
    SEL selector = @selector(pointerValue);
    const char *types = method_getTypeEncoding(class_getInstanceMethod([NSValue class], selector));
    /* Override on NSNumber and on any concrete number class that has its own pointerValue. */
    Class classes[] = {[NSNumber class], objc_getClass("__NSCFNumber"), objc_getClass("NSConstantIntegerNumber")};
    for (size_t i = 0; i < sizeof classes / sizeof *classes; i++) {
        if (classes[i] && !class_addMethod(classes[i], selector, (IMP)number_pointer_value, types)) {
            class_replaceMethod(classes[i], selector, (IMP)number_pointer_value, types);
        }
    }
}

__attribute__((visibility("default"))) int Agent_OnLoad(JavaVM *vm, char *options, void *reserved) {
    (void)vm; (void)options; (void)reserved;
    install();
    return 0;
}
