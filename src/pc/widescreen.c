/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "compat.h"
#include "widescreen.h"
#include "pc.h"
#ifdef MELEE_SHELL
#include "melee_host_internal.h"
#endif
#include <math.h>
#include <dolphin/gx/GXAurora.h>
#include <sysdolphin/baselib/cobj.h>
#include <sysdolphin/baselib/initialize.h>
#include <sysdolphin/baselib/tobj.h>

/* Widescreen is a framebuffer-shape change, not a viewport trick: Aurora sizes
 * the content framebuffer to the presented aspect and letterboxes it inside the
 * window, so logical 640x480 always maps onto the whole framebuffer with no
 * offset. Every mapping Aurora derives from that -- viewports, scissors and EFB
 * copy regions -- therefore stays consistent, and the only thing the game has to
 * do is divide the submitted horizontal projection term by the same factor. */

/* Melee renders to a 640x480 framebuffer on GameCube. Due to NTSC analog line
 * timings and sample rate (ITU-R BT.601 / SMPTE 170M), the GameCube video
 * interface has a non-square pixel aspect ratio (PAR) of 73:80 (~0.9125).
 * The effective display aspect ratio (DAR) is therefore (640/480) * (73/80)
 * = 73:60 (~1.2167, or 584x480 at 1x). Displaying Melee at 4:3 (1.3333) results
 * in an image stretched horizontally by ~9.6%. Dolphin (since 4.0-7138) and
 * Slippi emulate this hardware PAR, presenting Melee at 73:60.
 *
 * For 16:9 widescreen, the FOV scale is (16/9) / (73/60) = 320/219 (~1.4612),
 * matching the canonical Melee widescreen Gecko code / Slippi ASM. */
#define ORIGINAL_ASPECT (73.0f / 60.0f)

static int s_mode;
static bool s_supported;
/* The host widens menus too (the iOS app's tactics menus fill its screen). */
static bool s_menus;
static float s_top;
static float s_hud_top = -1.0f;

/* The HUD's strip in Melee's picture: the stock icons start about 73% of the
 * way down and the percentages end about 95% (ScInfDmg, as drawn). */
#define HUD_STRIP_TOP 0.72f

/* Modes: 0 original, 1 16:9, 2 the window's aspect where wider, 3 the
 * window's aspect either way. Mode 3 is the iOS app's in portrait: a window
 * taller than Melee's frame keeps the original picture at its top and shows
 * more of the scene below it (pc_widescreen_vscale). */
static float pc_widescreen_target(void) {
    u32 width, height;
    if (!s_mode || !(s_supported || s_menus))
        return ORIGINAL_ASPECT;
    if (s_mode == 1)
        return 16.0f / 9.0f;
    AuroraGetWindowSize(&width, &height);
    if (!width || !height)
        return ORIGINAL_ASPECT;
    if (s_mode == 3)
        return (float)width / height;
    return fmaxf(ORIGINAL_ASPECT, (float)width / height);
}

void pc_widescreen_set_mode(int mode) {
    s_mode = mode >= 0 && mode <= 3 ? mode : 0;
    AuroraSetViewportPolicy(AURORA_VIEWPORT_STRETCH);
    pc_widescreen_update();
}

void pc_widescreen_set_menus(bool widen) {
    s_menus = widen;
    pc_widescreen_update();
}

void pc_widescreen_set_scene(bool supported) {
    s_supported = supported;
    pc_widescreen_update();
#ifdef MELEE_SHELL
    /* The same test says a fight is on; the phone apps hide their controls. */
    melee_host_match_changed(supported);
#endif
}

void pc_widescreen_update(void) {
    AuroraSetPresentationAspect(pc_widescreen_target());
}

/* Derived from the framebuffer actually in use, so geometry stays consistent
 * while a requested aspect change is still working its way through. */
float pc_widescreen_scale(void) {
    u32 width, height;
    if (HSD_GetCurrentRenderPass() != HSD_RP_SCREEN)
        return 1;
    AuroraGetRenderSize(&width, &height);
    if (!width || !height)
        return 1;
    return fmaxf(1.0f, ((float)width / height) / ORIGINAL_ASPECT);
}

float pc_widescreen_cobj_scale(struct HSD_CObj* cobj) {
    if (cobj != NULL && (HSD_CObjGetFlags(cobj) & PC_COBJ_FILL_FRAME)) {
        return 1;
    }
    return pc_widescreen_scale();
}

/* The framebuffer is only taller than Melee's frame in mode 3, so this is 1
 * in every other mode. */
float pc_widescreen_vscale(void) {
    u32 width, height;
    if (HSD_GetCurrentRenderPass() != HSD_RP_SCREEN)
        return 1;
    AuroraGetRenderSize(&width, &height);
    if (!width || !height)
        return 1;
    return fmaxf(1.0f, ORIGINAL_ASPECT / ((float)width / height));
}

void pc_widescreen_set_top(float fraction) {
    s_top = fraction > 0.0f && fraction < 1.0f ? fraction : 0.0f;
}

float pc_widescreen_top(void) {
    return s_top;
}

void pc_widescreen_set_hud_top(float fraction) {
    s_hud_top = fraction >= 0.0f && fraction < 1.0f ? fraction : -1.0f;
}

bool pc_widescreen_hud_apart(void) {
    return s_hud_top >= 0.0f && pc_widescreen_vscale() > 1.0f;
}

float pc_widescreen_cobj_top(struct HSD_CObj* cobj) {
    if (cobj != NULL && (HSD_CObjGetFlags(cobj) & PC_COBJ_HUD) && s_hud_top >= 0.0f) {
        /* The picture starts above the frame (a negative top) so that only
         * its strip lands in view, at the host's position. */
        return s_hud_top - HUD_STRIP_TOP / pc_widescreen_cobj_vscale(cobj);
    }
    return s_top;
}

float pc_widescreen_cobj_vscale(struct HSD_CObj* cobj) {
    if (cobj != NULL && (HSD_CObjGetFlags(cobj) & PC_COBJ_FILL_FRAME)) {
        return 1;
    }
    return pc_widescreen_vscale();
}

float pc_widescreen_hud_offset(void) {
    if (pc_get_hud_mode() != 1) {
        return 0.0f;
    }
    float scale = pc_widescreen_scale();
    if (scale <= 1.0f) {
        return 0.0f;
    }
    return (scale - 1.0f) * 320.0f;
}

/* Melee's HUD projection uses a fixed perspective camera (FOV 41.539 deg, distance 64.0)
 * where 1 logical pixel at z=0 corresponds to 0.1 * (73/80) = 0.09125 world units
 * (GameCube NTSC PAR 73:80, matching ifmagnify.c). */
#define PC_HUD_WORLD_SCALE 0.09125f

float pc_widescreen_hud_timer_x(float original_x) {
    float offset = pc_widescreen_hud_offset();
    if (offset <= 0.0f) {
        return original_x;
    }
    return original_x + offset * PC_HUD_WORLD_SCALE;
}

float pc_widescreen_hud_player_x(int player_idx, int total_players, float original_x) {
    float offset = pc_widescreen_hud_offset();
    if (offset <= 0.0f || total_players <= 1 || player_idx < 0 || player_idx >= total_players) {
        return original_x;
    }
    float t = -1.0f + 2.0f * (float)player_idx / (float)(total_players - 1);
    return original_x + t * (offset * PC_HUD_WORLD_SCALE);
}

void pc_widescreen_copy_efb(
    struct HSD_ImageDesc* idesc, int origx, int origy, float center_x, int clear) {
    float scale, vscale, left, right, top, bottom;
    u16 width, height;

    if (idesc == NULL) {
        return;
    }

    scale = pc_widescreen_scale();
    vscale = pc_widescreen_vscale();
    if (scale <= 1.0f && vscale <= 1.0f) {
        HSD_ImageDescCopyFromEFB(idesc, origx, origy, clear, true);
        return;
    }

    left = origx;
    right = origx + idesc->width;
    pc_widescreen_widen(1.0f / scale, center_x, &left, &right);
    /* Taller (mode 3): the picture sits 1/vscale of the frame tall, s_top of
     * the way down; the logical frame is 480 rows whichever shape it is. */
    top = origy;
    bottom = origy + idesc->height;
    if (vscale > 1.0f) {
        top = 480.0f * s_top + top / vscale;
        bottom = 480.0f * s_top + bottom / vscale;
    }

    /* Borrowing idesc->width/height for the call keeps src == dst, which is
     * what makes Aurora resolve the mapped rect 1:1 instead of resampling it:
     * the copy comes back at the region's true physical size with the 4:3
     * aspect the model's UVs expect. The declared size is restored
     * immediately; nothing else reads it between these lines. */
    width = idesc->width;
    height = idesc->height;
    idesc->width = (u16)lroundf(right - left);
    idesc->height = (u16)lroundf(bottom - top);
    HSD_ImageDescCopyFromEFB(idesc, (u16)lroundf(left), (u16)lroundf(top), clear, true);
    idesc->width = width;
    idesc->height = height;
}
