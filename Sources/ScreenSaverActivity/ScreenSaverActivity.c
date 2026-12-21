#include "ScreenSaverActivity.h"
#include <CoreServices/CoreServices.h>

void postponeIdleScreenSaver(void) {
    // The display power assertion does not refresh the screen saver's idle clock.
    // CoreServices still exposes this call in the C SDK.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    UpdateSystemActivity(UsrActivity);
#pragma clang diagnostic pop
}
