// Watches the mouse on a Wayland display, beside whatever else listens to it.
#pragma once
#include <stdbool.h>
#include <stdint.h>

/// Calls `released` with a button's Linux input code (0x110 is the left one) each time one is let
/// go, and `moved` when the pointer moves, with its place in `surface`: outside it too, during a drag.
/// `display` is a `wl_display`, and `surface` a `wl_surface`; whoever dispatches its default queue makes the calls. Call it
/// once. Returns false if it can't watch.
bool jynx_wayland_watch_mouse(void *display, void *surface, void (*released)(uint32_t button), void (*moved)(double x, double y));

/// Whether the button is down.
bool jynx_wayland_is_down(uint32_t button);
