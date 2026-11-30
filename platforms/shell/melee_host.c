/* SPDX-License-Identifier: GPL-3.0-or-later */
/* The phone apps' host layer (melee_host.h): the game's pick panel, fighter
 * menus and link to the other player, handed to the iOS or Android app through
 * its callbacks. This is the twin of platforms/browser/plan_web.c and
 * link_web.c; the apps' own code is the twin of touch.mjs and link.mjs. */
#include <SDL3/SDL.h>
#ifdef __APPLE__
#include <SDL3/SDL_main.h>
#endif
#include <dolphin/vi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "melee_host.h"
#include "melee_host_internal.h"
#include "monocypher.h"
#include "pc/link.h"
#include "pc/plan_ui.h"
#include "pc/render_scale.h"
#include "pc/touch.h"
#include "pc/widescreen.h"

#ifdef __APPLE__
/* src/pc/main.c's main, renamed by aurora/main.h. */
int aurora_main(int argc, char* argv[]);
#endif
/* src/melee/tactics/tacticsmode.c */
void tactics_PlanTap(int index);
void tactics_FighterTap(int slot, int ckind);
void tactics_MenuTap(int row);

static MeleeHostCallbacks s_host;
static float s_start_scale;

void MeleeCoreSetCallbacks(const MeleeHostCallbacks* callbacks) {
    s_host = *callbacks;
}

void MeleeCoreSetStartRenderScale(float scale) {
    s_start_scale = scale;
}

#ifdef __APPLE__
/* SDL's delegate calls this once the app has finished launching. The disc is
 * chosen first, then the game starts exactly as the desktop build does with a
 * disc on its command line, in Melee Tactics' menus as the page does. (On
 * Android, SDLActivity calls the game's main itself, the disc on its command
 * line, and the app sets MELEE_BOOT_SCENE.) */
static int shell_main(int argc, char* argv[]) {
    const char* disc = s_host.choose_disc ? s_host.choose_disc() : NULL;
    char* args[3] = { argc > 0 ? argv[0] : "melee", (char*)disc, NULL };

    if (disc == NULL || disc[0] == '\0') {
        return 1;
    }
    setenv("MELEE_BOOT_SCENE", "tactics", 0);
    return aurora_main(2, args);
}

int MeleeCoreRunApp(int argc, char* argv[]) {
    return SDL_RunApp(argc, argv, shell_main, NULL);
}
#endif

void melee_host_attach(SDL_Window* window) {
    void* ui_window = NULL;

    /* aurora's window setup allows landscape only (extern/aurora/lib/
     * window.cpp), and it treats a refused SDL_SetHint as fatal, so this
     * cannot be set before it. The app's own view controller decides the
     * orientations from here; SDL is told the same. */
    SDL_SetHint(SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight Portrait PortraitUpsideDown");
#ifdef __APPLE__
    if (window != NULL) {
        ui_window = SDL_GetPointerProperty(SDL_GetWindowProperties(window),
                                           SDL_PROP_WINDOW_UIKIT_WINDOW_POINTER, NULL);
    }
#else
    (void)window;
#endif
    if (s_host.attach) {
        s_host.attach(ui_window);
    }
}

/* After the launcher applied its own preferences (pc_menu_init), so the
 * app's settings win. Called from the first pick-panel or fighter-menu
 * update, which comes after both. */
static void apply_start_scale(void) {
    static int applied;

    if (applied) {
        return;
    }
    applied = 1;
    /* Fights follow the game view's shape (GameViewController.swift): wider
     * in landscape, where it fills the screen, and in portrait extended down
     * the screen under the controls, the original picture kept at the top.
     * Menus keep Melee's own aspect. */
    pc_widescreen_set_mode(3);
    /* The tactics menus fill the screen too, the picture at the top. */
    pc_widescreen_set_menus(true);
    if (s_start_scale >= 1.0f && s_start_scale <= 4.0f) {
        /* Through render_scale.c, so the RESOLUTION row shows it. */
        pc_set_render_scale(s_start_scale);
    }
}

void melee_host_render_scale_changed(float scale) {
    if (s_host.render_scale_changed) {
        s_host.render_scale_changed(scale);
    }
}

void melee_host_match_changed(int active) {
    static int last = -1;

    if (active != last) {
        last = active;
        if (s_host.match) {
            s_host.match(active);
        }
    }
}

void MeleeCoreSetPictureTop(float fraction) {
    pc_widescreen_set_top(fraction);
}

void MeleeCoreSetHUDTop(float fraction) {
    pc_widescreen_set_hud_top(fraction);
}

void MeleeCoreSetPad(uint16_t buttons) {
    pc_touch_set_pad(buttons, 0, 0, 0, 0, 0, 0);
}

void MeleeCorePlanTap(int index) {
    tactics_PlanTap(index);
}

void MeleeCoreFighterTap(int slot, int character_kind) {
    tactics_FighterTap(slot, character_kind);
}

void MeleeCoreMenuTap(int row) {
    tactics_MenuTap(row);
}

/* ---- the pick panel and fighter menus (plan_ui.h) ---------------------- */

bool pc_plan_ui(bool visible, const char* title, const char* sub, const char* const* labels,
                const char* const* icons, int count, int cursor) {
    static char last[1024];
    static int last_cursor = -2;
    static int last_shown;
    char text[1024];
    size_t len;
    int i;

    apply_start_scale();
    if (!s_host.plan) {
        return false;
    }
    /* Only a change goes to the app, as plan_web.c does for the page. */
    len = (size_t)snprintf(text, sizeof text, "%d\x1f%s\x1f%s", visible, visible ? title : "",
                           visible ? sub : "");
    /* A row's icons count by whether there are any: they only come with a
     * bake, and the same labels would hide that. */
    for (i = 0; visible && i < count && len < sizeof text; i++) {
        len += (size_t)snprintf(text + len, sizeof text - len, "\x1f%s%s", labels[i],
                                icons != NULL && icons[i] != NULL && icons[i][0] ? "\x1d" : "");
    }
    if (strcmp(text, last) == 0 && cursor == last_cursor) {
        return last_shown != 0;
    }
    snprintf(last, sizeof last, "%s", text);
    last_cursor = cursor;
    last_shown = s_host.plan(visible, visible ? title : "", visible ? sub : "", labels, icons,
                             visible ? count : 0, cursor);
    return last_shown != 0;
}

void pc_fighter_ui(int mode, int p1, int p2, const char* const* rows, int count) {
    static int last[3] = { -2, -2, -2 };
    static char last_rows[512];
    char text[512];
    size_t len = 0;
    int i;

    apply_start_scale();
    text[0] = '\0';
    for (i = 0; i < count && len < sizeof text; i++) {
        len += (size_t)snprintf(text + len, sizeof text - len, "%s%s", i > 0 ? "\x1f" : "", rows[i]);
    }
    if (mode == last[0] && p1 == last[1] && p2 == last[2] && strcmp(text, last_rows) == 0) {
        return;
    }
    last[0] = mode;
    last[1] = p1;
    last[2] = p2;
    snprintf(last_rows, sizeof last_rows, "%s", text);
    if (s_host.fighters) {
        s_host.fighters(mode, p1, p2, rows, count);
    }
}

void pc_menu_status(const char* text, int tone) {
    static char last[128];
    static int last_tone = -1;

    if (text == NULL) {
        text = "";
    }
    if (tone == last_tone && strcmp(text, last) == 0) {
        return;
    }
    snprintf(last, sizeof last, "%s", text);
    last_tone = tone;
    if (s_host.status) {
        s_host.status(text, tone);
    }
}

/* ---- the link (link.h) -------------------------------------------------- */

bool pc_link_available(void) {
    return s_host.link_state != NULL;
}

bool pc_link_host(const char* name, bool open) {
    return s_host.link_host && s_host.link_host(name, open ? 1 : 0) != 0;
}

const char* pc_link_invite_url(void) {
    static char url[160];

    url[0] = '\0';
    if (s_host.link_invite_url) {
        s_host.link_invite_url(url, sizeof url);
    }
    return url;
}

bool pc_link_share_invite(void) {
    return s_host.link_share_invite && s_host.link_share_invite() != 0;
}

bool pc_link_invite(char* room, int cap) {
    return s_host.link_take_invite && s_host.link_take_invite(room, cap) != 0;
}

bool pc_link_join(const char* room) {
    return s_host.link_join && s_host.link_join(room) != 0;
}

void pc_link_refresh(void) {
    if (s_host.link_refresh) {
        s_host.link_refresh();
    }
}

int pc_link_lobbies(PcLinkLobby* out, int cap) {
    int n = s_host.link_lobby_count ? s_host.link_lobby_count() : -1;
    int i;

    if (n < 0) {
        return -1;
    }
    for (i = 0; i < n && i < cap; i++) {
        s_host.link_lobby(i, out[i].room, sizeof out[i].room, out[i].name, sizeof out[i].name);
    }
    return i;
}

const char* pc_link_room(void) {
    static char room[PC_LINK_ROOM_LEN];

    room[0] = '\0';
    if (s_host.link_room) {
        s_host.link_room(room, sizeof room);
    }
    return room;
}

PcLinkState pc_link_state(void) {
    switch (s_host.link_state ? s_host.link_state() : 0) {
    case 1:
        return PC_LINK_CONNECTING;
    case 2:
        return PC_LINK_OPEN;
    case 3:
        return PC_LINK_CLOSED;
    default:
        return PC_LINK_NONE;
    }
}

bool pc_link_is_host(void) {
    return s_host.link_is_host && s_host.link_is_host() != 0;
}

bool pc_link_send(const void* msg, int len) {
    if (len <= 0 || len > PC_LINK_MAX_MESSAGE || !s_host.link_send) {
        return false;
    }
    return s_host.link_send(msg, len) != 0;
}

int pc_link_recv(void* buf, int cap) {
    int n = s_host.link_recv ? s_host.link_recv(buf, cap) : 0;
    return n > 0 ? n : 0;
}

void pc_link_close(void) {
    if (s_host.link_close) {
        s_host.link_close();
    }
}

void pc_link_hash(void* out, int out_len, const void* msg, int len) {
    crypto_blake2b(out, (size_t)out_len, msg, (size_t)len);
}

bool pc_link_random(void* out, int len) {
    arc4random_buf(out, (size_t)len);
    return true;
}
