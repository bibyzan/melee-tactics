/* SPDX-License-Identifier: GPL-3.0-or-later */
/* The game's interface to the phone apps that host it: the Swift iOS app
 * (platforms/ios, which links the game as MeleeCore.framework) and the
 * Kotlin Android app (platforms/android, libmelee.so through JNI,
 * platforms/android/shell/melee_jni.c).
 *
 * The game is C and stays C: it is compiled with GCC for its big-endian disc
 * structs, exactly as on every other platform. What the browser page does in
 * JavaScript around it, the apps do natively: they pick the disc, draw the
 * on-screen controls, the pick buttons and the fighter grid, and carry the
 * link to the other player. The game reaches the app through the callbacks
 * below, which the app installs before the game starts; the app reaches the
 * game through the MeleeCore* functions.
 *
 * Threads: on iOS everything runs on the main thread (the game's frame loop
 * pumps the run loop that delivers UIKit's events). On Android the game runs
 * on SDL's own thread: the callbacks arrive there, and the app moves UI work
 * to its main thread; the MeleeCore* calls are safe from either.
 *
 * The callbacks mirror the browser's Module hooks (platforms/browser/*.c), so a
 * change to one host is easy to carry to the others. */
#ifndef MELEE_HOST_H
#define MELEE_HOST_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MeleeHostCallbacks {
    /* Start-up (iOS: Android passes the disc on the command line). choose_disc
     * runs before the game has a window and returns the path of a GALE01 disc
     * image, running the main run loop itself until the player has one (a
     * remembered disc returns at once). attach is called once the game's view
     * exists, with SDL's UIWindow on iOS and NULL on Android. */
    const char* (*choose_disc)(void);
    void (*attach)(void* ui_window);

    /* The pick panel (src/pc/plan_ui.h): visible, the title and subtitle, the
     * rows, each row's move icons (NULL or empty: show its label; the format
     * is tactics_OptionIcon's) and the highlighted one. Only a change is
     * passed on. Returns nonzero when the app shows it, so the game need not
     * draw its own. */
    int (*plan)(int visible, const char* title, const char* sub, const char* const* labels,
                const char* const* icons, int count, int cursor);
    /* The fighter menus (pc_fighter_ui): mode 0 none, 1 P1 and P2, 2 online. */
    void (*fighters)(int mode, int p1, int p2, const char* const* rows, int count);

    /* The link to the other player (src/pc/link.h), as the page's
     * Module.tacticsLink: a WebRTC data channel through the lobby server,
     * relayed through it when the two cannot connect directly. */
    int (*link_host)(const char* name, int open);
    int (*link_join)(const char* room);
    void (*link_refresh)(void);
    int (*link_lobby_count)(void); /* -1 until the first list arrives */
    void (*link_lobby)(int index, char* room, int room_cap, char* name, int name_cap);
    void (*link_room)(char* out, int cap);
    void (*link_invite_url)(char* out, int cap);
    int (*link_share_invite)(void);
    int (*link_take_invite)(char* out, int cap);
    int (*link_state)(void); /* 0 none, 1 connecting, 2 open, 3 closed */
    int (*link_is_host)(void);
    int (*link_send)(const void* msg, int len);
    int (*link_recv)(void* buf, int cap); /* length, 0 for none, -1 too long */
    void (*link_close)(void);

    /* The RESOLUTION row in the game's menu changed it; remember it. */
    void (*render_scale_changed)(float scale);

    /* A fight started (nonzero) or ended: a VS scene, which is every
     * tactics match. The on-screen controls are not needed during one. */
    void (*match)(int active);

    /* What the menus are waiting on (pc_menu_status): a line and its tone,
     * PC_STATUS_* in src/pc/plan_ui.h (0 none, 1 info, 2 busy, 3 good,
     * 4 error). Only a change is passed on. */
    void (*status)(const char* text, int tone);
} MeleeHostCallbacks;

/* Install the app's callbacks; call before MeleeCoreRunApp. */
void MeleeCoreSetCallbacks(const MeleeHostCallbacks* callbacks);

#ifdef __APPLE__
/* Hand the process to SDL's UIKit app delegate and run the game. Called from
 * the app's main; does not return until the app exits. */
int MeleeCoreRunApp(int argc, char* argv[]);
#endif

/* The render scale to start at (1-4, 0 for the default): Melee's 640x480
 * frame drawn at this multiple. Applied when the game's window exists. */
void MeleeCoreSetStartRenderScale(float scale);

/* Where Melee's picture starts in the game view, as a fraction of its height,
 * when a fight's view is taller than the picture (portrait): the scene is
 * drawn above and below it to fill the view. */
void MeleeCoreSetPictureTop(float fraction);
/* Where the HUD's strip (the percentages and stocks) starts in that view, as
 * a fraction of its height; negative to leave it with the picture. */
void MeleeCoreSetHUDTop(float fraction);

/* The on-screen controls: GameCube controller 1's buttons held right now, as
 * PAD_BUTTON_* bits. A press between two frames still counts. */
void MeleeCoreSetPad(uint16_t buttons);

/* A tapped pick row; a tapped fighter (slot 0 or 1, character kind, -1 for
 * random); a tapped menu row (that row chosen with A). */
void MeleeCorePlanTap(int index);
void MeleeCoreFighterTap(int slot, int character_kind);
void MeleeCoreMenuTap(int row);

/* GameCube pad bits the controls use (dolphin/pad.h). */
enum {
    MELEE_PAD_LEFT = 0x0001,
    MELEE_PAD_RIGHT = 0x0002,
    MELEE_PAD_DOWN = 0x0004,
    MELEE_PAD_UP = 0x0008,
    MELEE_PAD_A = 0x0100,
    MELEE_PAD_B = 0x0200,
    MELEE_PAD_START = 0x1000,
};

/* MeleeCoreMenuTap's row for "Create a lobby" on the lobby list
 * (PC_MENU_TAP_CREATE in src/pc/plan_ui.h). */
enum {
    MELEE_MENU_TAP_CREATE = 99,
};

#ifdef __cplusplus
}
#endif

#endif
