#pragma once

#import <CoreFoundation/CoreFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#import <IOKit/hidsystem/IOHIDServiceClient.h>

typedef CFTypeRef IOAVService;

extern IOAVService IOAVServiceCreateWithService(CFAllocatorRef allocator, io_service_t service);
extern IOReturn IOAVServiceReadI2C(
    IOAVService service,
    uint32_t chipAddress,
    uint32_t offset,
    void *outputBuffer,
    uint32_t outputBufferSize
);
extern IOReturn IOAVServiceWriteI2C(
    IOAVService service,
    uint32_t chipAddress,
    uint32_t dataAddress,
    void *inputBuffer,
    uint32_t inputBufferSize
);

// Private HID API for MouseManager: settings of one mouse, and the mouse that sent an event.
typedef CFTypeRef IOHIDEventRef;
typedef void (^IOHIDServiceClientBlock)(void *target, void *context, IOHIDServiceClientRef service);
typedef void (*IOHIDPropertyChangedCallback)(void *target, void *context, CFStringRef property, CFTypeRef value);

extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern void IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef client, CFDictionaryRef matching);
extern IOHIDServiceClientRef IOHIDEventSystemClientCopyServiceForRegistryID(IOHIDEventSystemClientRef client, uint64_t registryID);
extern void IOHIDEventSystemClientRegisterDeviceMatchingBlock(
    IOHIDEventSystemClientRef client,
    IOHIDServiceClientBlock block,
    void *target,
    void *context
);
extern void IOHIDEventSystemClientRegisterPropertyChangedCallback(
    IOHIDEventSystemClientRef client,
    CFStringRef property,
    IOHIDPropertyChangedCallback callback,
    void *target,
    void *context
);
extern void IOHIDEventSystemClientScheduleWithDispatchQueue(IOHIDEventSystemClientRef client, dispatch_queue_t queue);
extern IOHIDEventRef CGEventCopyIOHIDEvent(CGEventRef event);
extern uint64_t IOHIDEventGetSenderID(IOHIDEventRef event);
extern double IOHIDEventGetFloatValue(IOHIDEventRef event, uint32_t field);
extern void IOHIDEventSetFloatValue(IOHIDEventRef event, uint32_t field, double value);
