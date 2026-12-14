#include "C910USB.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

enum {
    LOGITECH_VENDOR = 0x046d,
    C910_PRODUCT = 0x0821,

    USB_CONFIGURATION_DESCRIPTOR = 0x02,
    USB_INTERFACE_DESCRIPTOR = 0x04,
    USB_CLASS_VIDEO = 0x0e,
    UVC_VIDEO_CONTROL = 0x01,
    UVC_CLASS_INTERFACE_DESCRIPTOR = 0x24,
    UVC_INPUT_TERMINAL = 0x02,
    UVC_PROCESSING_UNIT = 0x05,
    UVC_EXTENSION_UNIT = 0x06,
    UVC_CAMERA_TERMINAL = 0x0201,

    UVC_INTERFACE_GET = 0xa1,
    UVC_INTERFACE_SET = 0x21,
    UVC_SET_CURRENT = 0x01,
    UVC_GET_CURRENT = 0x81,
    UVC_GET_MINIMUM = 0x82,
    UVC_GET_MAXIMUM = 0x83,
    UVC_GET_RESOLUTION = 0x84,
    UVC_GET_INFORMATION = 0x86,
    UVC_GET_DEFAULT = 0x87,
};

typedef enum {
    CAMERA_TERMINAL,
    PROCESSING_UNIT,
    VIDEO_PIPE_EXTENSION,
    ENTITY_COUNT,
} Entity;

typedef enum {
    BOOLEAN_VALUE,
    EXPOSURE_MODE,
    FLICKER_MODE,
    UNSIGNED_VALUE,
    SIGNED_VALUE,
    PAN_TILT_VALUE,
} ValueKind;

typedef struct {
    Entity entity;
    uint8_t selector;
    uint8_t descriptor_bit;
    uint8_t length;
    ValueKind kind;
    uint32_t optional_reads;
} Control;

enum {
    READ_RANGE = C910_VALID_MINIMUM | C910_VALID_MAXIMUM | C910_VALID_STEP
                 | C910_VALID_DEFAULT,
};

static const Control controls[C910_CONTROL_COUNT] = {
    [C910_AUTO_EXPOSURE] = {CAMERA_TERMINAL, 0x02, 1, 1, EXPOSURE_MODE, C910_VALID_STEP | C910_VALID_DEFAULT},
    [C910_EXPOSURE_TIME] = {CAMERA_TERMINAL, 0x04, 3, 4, UNSIGNED_VALUE, READ_RANGE},
    [C910_EXPOSURE_PRIORITY] = {CAMERA_TERMINAL, 0x03, 2, 1, BOOLEAN_VALUE, 0},
    [C910_GAIN] = {PROCESSING_UNIT, 0x04, 9, 2, UNSIGNED_VALUE, READ_RANGE},
    [C910_AUTO_WHITE_BALANCE] = {PROCESSING_UNIT, 0x0b, 12, 1, BOOLEAN_VALUE, C910_VALID_DEFAULT},
    [C910_WHITE_BALANCE_TEMPERATURE] = {PROCESSING_UNIT, 0x0a, 6, 2, UNSIGNED_VALUE, READ_RANGE},
    [C910_AUTO_FOCUS] = {CAMERA_TERMINAL, 0x08, 17, 1, BOOLEAN_VALUE, C910_VALID_DEFAULT},
    [C910_FOCUS] = {CAMERA_TERMINAL, 0x06, 5, 2, UNSIGNED_VALUE, READ_RANGE},
    [C910_BRIGHTNESS] = {PROCESSING_UNIT, 0x02, 0, 2, SIGNED_VALUE, READ_RANGE},
    [C910_CONTRAST] = {PROCESSING_UNIT, 0x03, 1, 2, UNSIGNED_VALUE, READ_RANGE},
    [C910_SATURATION] = {PROCESSING_UNIT, 0x07, 3, 2, UNSIGNED_VALUE, READ_RANGE},
    [C910_SHARPNESS] = {PROCESSING_UNIT, 0x08, 4, 2, UNSIGNED_VALUE, READ_RANGE},
    [C910_BACKLIGHT_COMPENSATION] = {PROCESSING_UNIT, 0x01, 8, 2, UNSIGNED_VALUE, READ_RANGE},
    [C910_POWER_LINE_FREQUENCY] = {PROCESSING_UNIT, 0x05, 10, 1, FLICKER_MODE, READ_RANGE},
    [C910_ZOOM] = {CAMERA_TERMINAL, 0x0b, 9, 2, UNSIGNED_VALUE, READ_RANGE},
    [C910_PAN_TILT] = {CAMERA_TERMINAL, 0x0d, 11, 8, PAN_TILT_VALUE, READ_RANGE},
    [C910_RIGHT_LIGHT] = {VIDEO_PIPE_EXTENSION, 0x04, 3, 1, BOOLEAN_VALUE, READ_RANGE},
};

// Logitech Video Pipe v3 extension GUID in USB descriptor byte order.
static const uint8_t video_pipe_guid[] = {
    0x15, 0x02, 0xe4, 0x49, 0x34, 0xf4, 0xfe, 0x47,
    0xb1, 0x58, 0x0e, 0x88, 0x50, 0x23, 0xe5, 0x1b,
};

typedef struct {
    uint8_t unit;
    uint8_t interface_number;
} Address;

struct C910Device {
    IOUSBDeviceInterface942 **usb;
    Address addresses[C910_CONTROL_COUNT];
};

static uint32_t decode_bytes(const uint8_t *bytes, size_t length) {
    uint32_t value = 0;
    for (size_t index = 0; index < length; index++)
        value |= (uint32_t)bytes[index] << (8 * index);
    return value;
}

static int32_t decode_signed(const uint8_t *bytes, size_t length) {
    uint32_t value = decode_bytes(bytes, length);
    unsigned int bits = (unsigned int)length * 8;
    if (value & (UINT32_C(1) << (bits - 1)))
        return (int32_t)((int64_t)value - (INT64_C(1) << bits));
    return (int32_t)value;
}

static void encode_bytes(uint8_t *bytes, size_t length, int32_t value) {
    uint32_t encoded = (uint32_t)value;
    for (size_t index = 0; index < length; index++)
        bytes[index] = (uint8_t)(encoded >> (8 * index));
}

static C910Value decode_value(const uint8_t *bytes, const Control *control) {
    if (control->kind == PAN_TILT_VALUE)
        return (C910Value){decode_signed(bytes, 4), decode_signed(bytes + 4, 4)};
    if (control->kind == SIGNED_VALUE)
        return (C910Value){decode_signed(bytes, control->length), 0};
    return (C910Value){(int32_t)decode_bytes(bytes, control->length), 0};
}

static void register_entity(C910Device *device, Entity entity, uint8_t interface_number,
                            const uint8_t *descriptor, size_t bitmap_start) {
    if (bitmap_start >= descriptor[0])
        return;
    size_t size = descriptor[bitmap_start - 1];
    if (size > descriptor[0] - bitmap_start)
        return;

    const uint8_t *bitmap = descriptor + bitmap_start;
    for (size_t index = 0; index < C910_CONTROL_COUNT; index++) {
        const Control *control = &controls[index];
        uint8_t byte_index = control->descriptor_bit / 8;
        uint8_t mask = 1 << (control->descriptor_bit % 8);
        if (control->entity == entity && byte_index < size
            && (bitmap[byte_index] & mask) && device->addresses[index].unit == 0)
            device->addresses[index] = (Address){descriptor[3], interface_number};
    }
}

static void read_video_descriptor(C910Device *device, uint8_t interface_number,
                                  const uint8_t *descriptor) {
    switch (descriptor[2]) {
        case UVC_INPUT_TERMINAL:
            if (descriptor[0] >= 15 && decode_bytes(descriptor + 4, 2) == UVC_CAMERA_TERMINAL)
                register_entity(device, CAMERA_TERMINAL, interface_number, descriptor, 15);
            break;
        case UVC_PROCESSING_UNIT:
            if (descriptor[0] >= 8)
                register_entity(device, PROCESSING_UNIT, interface_number, descriptor, 8);
            break;
        case UVC_EXTENSION_UNIT:
            if (descriptor[0] >= 23
                && memcmp(descriptor + 4, video_pipe_guid, sizeof(video_pipe_guid)) == 0)
                register_entity(device, VIDEO_PIPE_EXTENSION, interface_number,
                                descriptor, 23 + descriptor[21]);
            break;
    }
}

static int32_t discover_controls(C910Device *device) {
    IOUSBConfigurationDescriptorPtr configuration = NULL;
    IOReturn result = (*device->usb)->GetConfigurationDescriptorPtr(device->usb, 0, &configuration);
    if (result != kIOReturnSuccess)
        return result;
    if (configuration == NULL)
        return kIOReturnInvalid;

    const uint8_t *bytes = (const uint8_t *)configuration;
    size_t total_length = decode_bytes(bytes + 2, 2);
    if (bytes[0] < 9 || bytes[1] != USB_CONFIGURATION_DESCRIPTOR || total_length < bytes[0])
        return kIOReturnInvalid;

    bool is_video_control = false;
    uint8_t interface_number = 0;
    for (size_t offset = 0; offset < total_length;) {
        const uint8_t *descriptor = bytes + offset;
        size_t size = descriptor[0];
        if (size < 2 || size > total_length - offset)
            return kIOReturnInvalid;
        if (descriptor[1] == USB_INTERFACE_DESCRIPTOR) {
            is_video_control = size >= 9 && descriptor[3] == 0
                               && descriptor[5] == USB_CLASS_VIDEO
                               && descriptor[6] == UVC_VIDEO_CONTROL;
            if (is_video_control)
                interface_number = descriptor[2];
        } else if (is_video_control && size >= 4 && descriptor[1] == UVC_CLASS_INTERFACE_DESCRIPTOR) {
            read_video_descriptor(device, interface_number, descriptor);
        }
        offset += size;
    }

    for (size_t index = 0; index < C910_CONTROL_COUNT; index++) {
        if (device->addresses[index].unit != 0)
            return 0;
    }
    return C910_RESULT_UNSUPPORTED;
}

static int registry_number(io_service_t service, CFStringRef key) {
    CFTypeRef property = IORegistryEntryCreateCFProperty(service, key, kCFAllocatorDefault, 0);
    if (property == NULL)
        return -1;

    int value = -1;
    if (CFGetTypeID(property) == CFNumberGetTypeID())
        CFNumberGetValue((CFNumberRef)property, kCFNumberIntType, &value);
    CFRelease(property);
    return value;
}

int32_t c910_open(C910Device **out) {
    if (out == NULL)
        return C910_RESULT_INVALID_VALUE;
    *out = NULL;

    io_iterator_t services = IO_OBJECT_NULL;
    IOReturn result = IOServiceGetMatchingServices(kIOMainPortDefault,
                                                  IOServiceMatching("IOUSBHostDevice"), &services);
    if (result != kIOReturnSuccess)
        return result;

    io_service_t service;
    while ((service = IOIteratorNext(services)) != IO_OBJECT_NULL) {
        if (registry_number(service, CFSTR("idVendor")) == LOGITECH_VENDOR
            && registry_number(service, CFSTR("idProduct")) == C910_PRODUCT)
            break;
        IOObjectRelease(service);
    }
    IOObjectRelease(services);
    if (service == IO_OBJECT_NULL)
        return C910_RESULT_NOT_FOUND;

    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    result = IOCreatePlugInInterfaceForService(service, kIOUSBDeviceUserClientTypeID,
                                              kIOCFPlugInInterfaceID, &plugin, &score);
    IOObjectRelease(service);
    if (result != kIOReturnSuccess)
        return result;
    if (plugin == NULL)
        return kIOReturnNoResources;

    IOUSBDeviceInterface942 **usb = NULL;
    HRESULT status = (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID942),
                                                (LPVOID *)&usb);
    IODestroyPlugInInterface(plugin);
    if (status != S_OK || usb == NULL)
        return kIOReturnUnsupported;

    C910Device *device = calloc(1, sizeof(*device));
    if (device == NULL) {
        (*usb)->Release(usb);
        return kIOReturnNoMemory;
    }
    device->usb = usb;

    result = discover_controls(device);
    if (result != 0) {
        c910_close(device);
        return result;
    }

    *out = device;
    return 0;
}

uint32_t c910_location_id(C910Device *device) {
    UInt32 location = 0;
    if (device != NULL)
        (*device->usb)->GetLocationID(device->usb, &location);
    return location;
}

void c910_close(C910Device *device) {
    if (device == NULL)
        return;
    (*device->usb)->Release(device->usb);
    free(device);
}

static int32_t request_control(C910Device *device, int32_t id, uint8_t request,
                               uint8_t *bytes, uint16_t length) {
    Address address = device->addresses[id];
    if (address.unit == 0)
        return C910_RESULT_UNSUPPORTED;

    bool is_read = request != UVC_SET_CURRENT;
    IOUSBDevRequestTO transfer = {
        .bmRequestType = is_read ? UVC_INTERFACE_GET : UVC_INTERFACE_SET,
        .bRequest = request,
        .wValue = (uint16_t)controls[id].selector << 8,
        .wIndex = ((uint16_t)address.unit << 8) | address.interface_number,
        .wLength = length,
        .pData = bytes,
        .noDataTimeout = 250,
        .completionTimeout = 500,
    };
    // The default control pipe supports these requests without opening the
    // device exclusively or claiming the VideoStreaming interface.
    IOReturn result = (*device->usb)->DeviceRequestTO(device->usb, &transfer);
    if (result == kIOReturnSuccess && is_read && transfer.wLenDone != length)
        return kIOReturnUnderrun;
    return result;
}

static int32_t read_value(C910Device *device, int32_t id, uint8_t request, C910Value *out) {
    uint8_t bytes[8] = {0};
    int32_t result = request_control(device, id, request, bytes, controls[id].length);
    if (result == 0)
        *out = decode_value(bytes, &controls[id]);
    return result;
}

int32_t c910_read(C910Device *device, int32_t id, C910ControlInfo *out) {
    if (device == NULL || out == NULL || id < 0 || id >= C910_CONTROL_COUNT)
        return C910_RESULT_INVALID_VALUE;
    *out = (C910ControlInfo){0};

    int32_t result = request_control(device, id, UVC_GET_INFORMATION, &out->capabilities, 1);
    if (result == (int32_t)kIOUSBPipeStalled || (result == 0 && !(out->capabilities & C910_CAPABILITY_GET)))
        return C910_RESULT_UNSUPPORTED;
    if (result != 0)
        return result;

    result = read_value(device, id, UVC_GET_CURRENT, &out->current);
    if (result != 0)
        return result;
    out->valid = C910_VALID_CURRENT;

    const struct {
        uint8_t request;
        uint32_t flag;
        C910Value *destination;
    } optional[] = {
        {UVC_GET_MINIMUM, C910_VALID_MINIMUM, &out->minimum},
        {UVC_GET_MAXIMUM, C910_VALID_MAXIMUM, &out->maximum},
        {UVC_GET_RESOLUTION, C910_VALID_STEP, &out->step},
        {UVC_GET_DEFAULT, C910_VALID_DEFAULT, &out->default_value},
    };
    for (size_t index = 0; index < sizeof(optional) / sizeof(optional[0]); index++) {
        if (!(controls[id].optional_reads & optional[index].flag))
            continue;

        result = read_value(device, id, optional[index].request, optional[index].destination);
        if (result == (int32_t)kIOUSBPipeStalled || result == kIOReturnUnderrun)
            continue;
        if (result != 0)
            return result;
        out->valid |= optional[index].flag;
    }
    return 0;
}

static bool value_in_range(int32_t value, int32_t minimum, int32_t maximum, int32_t step) {
    return value >= minimum && value <= maximum
           && (step <= 0 || ((int64_t)value - minimum) % step == 0);
}

static bool value_allowed(const Control *control, const C910ControlInfo *info, C910Value value) {
    if (control->kind != PAN_TILT_VALUE && value.secondary != 0)
        return false;
    if (control->kind == BOOLEAN_VALUE)
        return value.primary == 0 || value.primary == 1;
    if (control->kind == EXPOSURE_MODE)
        return (info->valid & C910_VALID_STEP) && value.primary >= 1 && value.primary <= 8
               && !(value.primary & (value.primary - 1)) && (info->step.primary & value.primary);

    uint32_t range = C910_VALID_MINIMUM | C910_VALID_MAXIMUM;
    if ((info->valid & range) != range)
        return false;
    if (!value_in_range(value.primary, info->minimum.primary, info->maximum.primary, info->step.primary))
        return false;

    if (control->kind == PAN_TILT_VALUE)
        return value_in_range(value.secondary, info->minimum.secondary, info->maximum.secondary,
                              info->step.secondary);
    if (control->kind == SIGNED_VALUE)
        return value.primary >= INT16_MIN && value.primary <= INT16_MAX;
    if (control->kind == FLICKER_MODE)
        return value.primary >= 0 && value.primary <= 3;
    return value.primary >= 0 && (control->length == 4 || value.primary <= UINT16_MAX);
}

int32_t c910_write(C910Device *device, int32_t id, C910Value value) {
    C910ControlInfo info;
    int32_t result = c910_read(device, id, &info);
    if (result != 0)
        return result;
    if (!(info.capabilities & C910_CAPABILITY_SET))
        return C910_RESULT_UNSUPPORTED;
    if (info.capabilities & C910_CAPABILITY_AUTO_DISABLED)
        return C910_RESULT_DISABLED;

    const Control *control = &controls[id];
    if (!value_allowed(control, &info, value))
        return C910_RESULT_INVALID_VALUE;

    uint8_t bytes[8] = {0};
    if (control->kind == PAN_TILT_VALUE) {
        encode_bytes(bytes, 4, value.primary);
        encode_bytes(bytes + 4, 4, value.secondary);
    } else {
        encode_bytes(bytes, control->length, value.primary);
    }
    return request_control(device, id, UVC_SET_CURRENT, bytes, control->length);
}
