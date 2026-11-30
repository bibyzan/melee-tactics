/* SPDX-License-Identifier: GPL-3.0-or-later */
#pragma once
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Opt-out flag for cameras whose projection box IS the screen rectangle and
 * whose job is to cover the whole frame (full-screen overlays). A HUD camera
 * is geometrically identical to one of these, so only intent separates them:
 * the HUD deliberately keeps its original layout and does NOT set this, while an
 * overlay that must reach both edges does.
 *
 * Bit 29 is free in HSD_CObj::flags -- 0, 1, 30 and 31 are taken, and CObjLoad
 * only ever reseeds the low bits from the disc desc, so a bit set after
 * HSD_CObjLoadDesc survives. */
#define PC_COBJ_FILL_FRAME (1u << 29)

/* For a frame taller than Melee's (mode 3): this camera's picture is placed
 * by the host's HUD position instead of with the game's picture. The HUD
 * camera (damage and stocks, ifall.c) sets it, so a phone can show the
 * percentages in their own strip at the top of its screen. Bit 28 is free for
 * the same reasons as bit 29. */
#define PC_COBJ_HUD (1u << 28)

struct HSD_CObj;
struct HSD_ImageDesc;

void pc_widescreen_set_mode(int mode);
void pc_widescreen_set_scene(bool supported);
/* Widen menus as well as fights: for a host whose menus fill its screen. */
void pc_widescreen_set_menus(bool widen);
void pc_widescreen_update(void);
float pc_widescreen_scale(void);

/* The horizontal scale setupNormalCamera actually divided this camera's
 * projection by. Anything that has to agree with the submitted matrix --
 * erase rects, projected-texture matrices, EFB copy rects -- must ask for it
 * here rather than calling pc_widescreen_scale() directly, so the fill-frame
 * opt-out stays in one place. */
float pc_widescreen_cobj_scale(struct HSD_CObj* cobj);

/* The vertical counterpart, for mode 3 in a window taller than Melee's
 * frame: the frame is this many times the original picture's height, the
 * picture placed pc_widescreen_top() of the way down and the rest of the
 * scene drawn above and below it. 1 otherwise. */
float pc_widescreen_vscale(void);
float pc_widescreen_cobj_vscale(struct HSD_CObj* cobj);

/* Where the picture starts in a taller frame, as a fraction of the frame's
 * height (0: at its top). The host sets it from its layout; it only applies
 * while pc_widescreen_vscale() > 1. */
void pc_widescreen_set_top(float fraction);
float pc_widescreen_top(void);
/* Where the HUD's strip (the damage and stocks along the bottom of Melee's
 * picture) starts in a taller frame, as a fraction of the frame's height.
 * Set by the host with pc_widescreen_set_top. */
void pc_widescreen_set_hud_top(float fraction);
/* Where this camera's picture starts: pc_widescreen_top(), or for a
 * PC_COBJ_HUD camera wherever puts its strip at the HUD position. */
float pc_widescreen_cobj_top(struct HSD_CObj* cobj);
/* The HUD has its own strip apart from the picture right now. */
bool pc_widescreen_hud_apart(void);

/* Horizontal offset for anchoring HUD elements when Wide HUD mode is active.
 * Returns 0 in Classic (4:3) mode or when widescreen is not active. */
float pc_widescreen_hud_offset(void);

/* Helper functions for anchoring HUD elements in widescreen (16:9).
 * Return original_x untouched when Wide HUD is not active or scale <= 1.0. */
float pc_widescreen_hud_player_x(int player_idx, int total_players, float original_x);
float pc_widescreen_hud_timer_x(float original_x);

/* Scale one projection edge pair about `center` -- the widening is a scale
 * about the camera's horizontal centre, not about the world origin. */
static inline void pc_widescreen_widen(float scale, float center, float* lo, float* hi) {
    *lo = center + (*lo - center) * scale;
    *hi = center + (*hi - center) * scale;
}

/* A taller frame's edges from the picture's (top above bottom, or the
 * other way round in screen rows): s times as tall, `top` of it above the
 * picture. Works for projection space and framebuffer rows alike. */
static inline void pc_widescreen_extend(float s, float top, float* first, float* last) {
    const float span = *last - *first;
    *first -= span * top * s;
    *last = *first + span * s;
}

/* Apply that to a submitted projection: the picture fills the frame's rows
 * from `top` to top + 1/s (clip y' = y/s + (1 - 1/s - 2 top) w), for
 * perspective and ortho alike. */
static inline void pc_widescreen_extend_projection(float s, float top, float p[4][4]) {
    if (s > 1.0f) {
        const float shift = 1.0f - 1.0f / s - 2.0f * top;
        for (int j = 0; j < 4; j++) {
            p[1][j] = p[1][j] / s + shift * p[3][j];
        }
    }
}

/* EFB -> texture copy of content drawn through a widened SCREEN-pass camera.
 * That camera's image sits in the centred 1/s of its viewport, so the picture
 * the game declared (idesc->width x idesc->height) is the source rect
 * contracted about `center_x` by the same factor. `center_x` is in logical
 * framebuffer pixels: the horizontal centre of the viewport that drew the
 * content. Identical to HSD_ImageDescCopyFromEFB at scale 1. */
void pc_widescreen_copy_efb(
    struct HSD_ImageDesc* idesc, int origx, int origy, float center_x, int clear);
#ifdef __cplusplus
}
#endif
