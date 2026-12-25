#include "CJynxWayland.h"
#ifdef __linux__
#include <string.h>
#include <wayland-client.h>

static uint32_t down;  // a bit for each button from FIRST
static void (*on_release)(uint32_t button);
static void (*on_move)(double x, double y);
static struct wl_surface *watched;
static bool is_on_watched;
enum { FIRST = 0x110, COUNT = 32 };

static void button(void *data, struct wl_pointer *p, uint32_t serial, uint32_t time, uint32_t code, uint32_t state) {
    if (code < FIRST || code >= FIRST + COUNT) return;
    uint32_t bit = 1u << (code - FIRST);
    if (state == WL_POINTER_BUTTON_STATE_PRESSED) {
        down |= bit;
    } else {
        down &= ~bit;
        on_release(code);
    }
}

// Version 1 of wl_pointer has only these five events.
static void enter(void *data, struct wl_pointer *p, uint32_t serial, struct wl_surface *s, wl_fixed_t x, wl_fixed_t y) {
    is_on_watched = s == watched;
    if (is_on_watched) on_move(wl_fixed_to_double(x), wl_fixed_to_double(y));
}
static void leave(void *data, struct wl_pointer *p, uint32_t serial, struct wl_surface *s) { is_on_watched = false; }
static void motion(void *data, struct wl_pointer *p, uint32_t time, wl_fixed_t x, wl_fixed_t y) {
    if (is_on_watched) on_move(wl_fixed_to_double(x), wl_fixed_to_double(y));
}
static void axis(void *data, struct wl_pointer *p, uint32_t time, uint32_t axis, wl_fixed_t value) {}
static const struct wl_pointer_listener pointer_listener = {
    .enter = enter, .leave = leave, .motion = motion, .button = button, .axis = axis};

static void capabilities(void *data, struct wl_seat *seat, uint32_t capabilities) {
    struct wl_pointer *pointer = wl_seat_get_user_data(seat);
    if (capabilities & WL_SEAT_CAPABILITY_POINTER) {
        if (pointer) return;
        pointer = wl_seat_get_pointer(seat);
        wl_pointer_add_listener(pointer, &pointer_listener, NULL);
    } else {
        if (!pointer) return;
        wl_pointer_destroy(pointer);
        pointer = NULL;
        down = 0;
    }
    wl_seat_set_user_data(seat, pointer);
}
static const struct wl_seat_listener seat_listener = {.capabilities = capabilities};

static void global(void *data, struct wl_registry *registry, uint32_t name, const char *interface, uint32_t version) {
    if (strcmp(interface, wl_seat_interface.name) != 0) return;
    struct wl_seat *seat = wl_registry_bind(registry, name, &wl_seat_interface, 1);
    wl_seat_add_listener(seat, &seat_listener, NULL);
}
static void global_remove(void *data, struct wl_registry *registry, uint32_t name) {}
static const struct wl_registry_listener registry_listener = {.global = global, .global_remove = global_remove};

bool jynx_wayland_watch_mouse(void *display, void *surface, void (*released)(uint32_t button), void (*moved)(double x, double y)) {
    on_release = released;
    on_move = moved;
    watched = surface;
    struct wl_registry *registry = wl_display_get_registry(display);
    if (!registry) return false;
    wl_registry_add_listener(registry, &registry_listener, NULL);
    wl_display_flush(display);
    return true;
}

bool jynx_wayland_is_down(uint32_t code) {
    return code >= FIRST && code < FIRST + COUNT && (down >> (code - FIRST) & 1);
}
#endif
