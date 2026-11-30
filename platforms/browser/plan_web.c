/* SPDX-License-Identifier: GPL-3.0-or-later */
/* The pick panel for the page (src/pc/plan_ui.h): on a touch screen the page
 * lays big buttons over the game's own list (touch.mjs), and a tap comes back
 * through browser_plan_pick. Only a change reaches the page. */
#include <emscripten.h>
#include <stdio.h>
#include <string.h>

#include "pc/plan_ui.h"
/* src/melee/tactics/tacticsmode.c */
void tactics_PlanTap(int index);

// clang-format off
EM_JS(int, plan_web_active, (void), {
  return Module.onPlan ? 1 : 0;
});
EM_JS(void, plan_web_show, (int visible, const char* text, const char* icons, int cursor), {
  if (Module.onPlan) {
    Module.onPlan(visible ? UTF8ToString(text).split('\x1f') : null, cursor,
                  visible ? UTF8ToString(icons).split('\x1f') : null);
  }
});
// clang-format on

bool pc_plan_ui(bool visible, const char* title, const char* sub, const char* const* labels,
                const char* const* icons, int count, int cursor) {
    static char last[1024];
    static int last_cursor = -2;
    static char icon_text[48 * 1024];
    char text[1024];
    size_t len, ilen = 0;
    int i;

    /* title, sub, then the labels, separated by \x1f (a row with icons
     * marked, so a bake's new icons count as a change) */
    len = (size_t)snprintf(text, sizeof text, "%s\x1f%s", visible ? title : "", visible ? sub : "");
    for (i = 0; visible && i < count && len < sizeof text; i++) {
        bool has = icons != NULL && icons[i] != NULL && icons[i][0];

        len += (size_t)snprintf(text + len, sizeof text - len, "\x1f%s%s", labels[i], has ? "\x1d" : "");
    }
    /* Each row's icons, in row order, separated the same way. */
    icon_text[0] = '\0';
    for (i = 0; visible && i < count && ilen < sizeof icon_text; i++) {
        ilen += (size_t)snprintf(icon_text + ilen, sizeof icon_text - ilen, "%s%s", i > 0 ? "\x1f" : "",
                                 icons != NULL && icons[i] != NULL ? icons[i] : "");
    }
    if (!plan_web_active()) {
        return false;
    }
    if (strcmp(text, last) == 0 && cursor == last_cursor) {
        return true;
    }
    snprintf(last, sizeof last, "%s", text);
    last_cursor = cursor;
    plan_web_show(visible, text, icon_text, cursor);
    return true;
}

/* A tapped row: the game picks it, as if chosen and confirmed. */
EMSCRIPTEN_KEEPALIVE void browser_plan_pick(int index) {
    tactics_PlanTap(index);
}

/* What the menus are waiting on (plan_ui.h): the page shows it plainly. */
// clang-format off
EM_JS(void, status_web_show, (const char* text, int tone), {
  if (Module.onStatus) Module.onStatus(UTF8ToString(text), tone);
});
// clang-format on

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
    status_web_show(text, tone);
}

/* The fighter menus as a tap grid (touch.mjs createFighterPicker), with the
 * screen's other rows as buttons. */
void tactics_FighterTap(int slot, int ckind);
void tactics_MenuTap(int row);

// clang-format off
EM_JS(void, fighter_web_show, (int mode, int p1, int p2, const char* rows), {
  const text = UTF8ToString(rows);
  if (Module.onFighters) Module.onFighters(mode, p1, p2, text ? text.split('\x1f') : []);
});
// clang-format on

void pc_fighter_ui(int mode, int p1, int p2, const char* const* rows, int count) {
    static int last[3] = { -2, -2, -2 };
    static char last_rows[512];
    char text[512];
    size_t len = 0;
    int i;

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
    fighter_web_show(mode, p1, p2, text);
}

/* slot 0 or 1 (P1, P2 against the CPU; online, the player's own), and the
 * character kind, -1 for random. */
EMSCRIPTEN_KEEPALIVE void browser_pick_fighter(int slot, int ckind) {
    tactics_FighterTap(slot, ckind);
}

/* A menu row's button: that row, chosen with A. */
EMSCRIPTEN_KEEPALIVE void browser_menu_tap(int row) {
    tactics_MenuTap(row);
}
