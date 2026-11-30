/* SPDX-License-Identifier: GPL-3.0-or-later */
#ifndef PC_PLAN_UI_H
#define PC_PLAN_UI_H

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Melee Tactics' pick panel, mirrored for the host (icons, when not NULL, is
 * each row's move icons, tactics_OptionIcon in tacticsicons.h; an empty one
 * means show the label): on a touch screen the
 * browser page shows it as big buttons in the space beside or below the game
 * (count may be 0 while waiting), and a tap comes back through
 * tactics_PlanTap. Called whenever the panel is drawn; cheap when nothing
 * changed. True when the host shows the panel itself, so the game need not
 * draw its own over the fight. Native builds ignore it. */
bool pc_plan_ui(bool visible, const char* title, const char* sub, const char* const* labels,
                const char* const* icons, int count, int cursor);

/* The fighter menus, mirrored the same way as a grid of fighters to tap.
 * mode: 0 none, 1 both P1 and P2 (against the CPU), 2 the player's own only
 * (online), 3 the list of open lobbies (rows are their names; a tap on
 * rows[i] comes back as tactics_MenuTap(i), and tactics_MenuTap(
 * PC_MENU_TAP_CREATE) opens a lobby instead). p1 and p2 are the chosen character kinds, -1 for random. A tap
 * comes back through tactics_FighterTap. rows are the screen's other menu
 * rows, shown as buttons since the grid covers the D-pad: a tap on rows[i]
 * comes back as tactics_MenuTap(i + 1), menu row i + 1 chosen with A.
 * Native builds ignore it. */
void pc_fighter_ui(int mode, int p1, int p2, const char* const* rows, int count);

enum {
    PC_MENU_TAP_CREATE = 99,
};

/* What the menus are doing, for the host to show plainly, since the game's
 * own status line is small: a line of text and its tone, "" for nothing.
 * Busy is a wait the player can see the end of (looking for lobbies,
 * joining, waiting for the other player); called every menu frame, cheap
 * when nothing changed. Native builds ignore it. */
enum {
    PC_STATUS_NONE,
    PC_STATUS_INFO,
    PC_STATUS_BUSY,
    PC_STATUS_GOOD,
    PC_STATUS_ERROR,
};
void pc_menu_status(const char* text, int tone);

#ifdef __cplusplus
}
#endif

#endif
