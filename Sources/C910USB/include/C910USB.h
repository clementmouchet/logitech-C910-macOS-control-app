#ifndef C910USB_H
#define C910USB_H

#include <stdint.h>

typedef struct C910Device C910Device;

enum {
    C910_RESULT_NOT_FOUND = 1,
    C910_RESULT_UNSUPPORTED = 2,
    C910_RESULT_INVALID_VALUE = 3,
    C910_RESULT_DISABLED = 4,
};

enum {
    C910_AUTO_EXPOSURE,
    C910_EXPOSURE_TIME,
    C910_EXPOSURE_PRIORITY,
    C910_GAIN,
    C910_AUTO_WHITE_BALANCE,
    C910_WHITE_BALANCE_TEMPERATURE,
    C910_AUTO_FOCUS,
    C910_FOCUS,
    C910_BRIGHTNESS,
    C910_CONTRAST,
    C910_SATURATION,
    C910_SHARPNESS,
    C910_BACKLIGHT_COMPENSATION,
    C910_POWER_LINE_FREQUENCY,
    C910_ZOOM,
    C910_PAN_TILT,
    C910_RIGHT_LIGHT,
    C910_CONTROL_COUNT,
};

enum {
    C910_VALID_CURRENT = 1 << 0,
    C910_VALID_MINIMUM = 1 << 1,
    C910_VALID_MAXIMUM = 1 << 2,
    C910_VALID_STEP = 1 << 3,
    C910_VALID_DEFAULT = 1 << 4,
};

enum {
    C910_CAPABILITY_GET = 1 << 0,
    C910_CAPABILITY_SET = 1 << 1,
    C910_CAPABILITY_AUTO_DISABLED = 1 << 2,
};

typedef struct {
    int32_t primary;
    int32_t secondary; // Tilt for the pan/tilt control.
} C910Value;

typedef struct {
    uint32_t valid;
    uint8_t capabilities; // Raw UVC GET_INFO bits.
    C910Value current;
    C910Value minimum;
    C910Value maximum;
    C910Value step; // A bitmask of supported modes for auto exposure.
    C910Value default_value;
} C910ControlInfo;

// Use each handle serially. A return value of zero indicates success.
// Other values are C910_RESULT_* or the original IOKit error code.
int32_t c910_open(C910Device **out);
uint32_t c910_location_id(C910Device *device);
void c910_close(C910Device *device);
int32_t c910_read(C910Device *device, int32_t control, C910ControlInfo *out);
int32_t c910_write(C910Device *device, int32_t control, C910Value value);

#endif
