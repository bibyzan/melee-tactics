#ifndef MELEE_TACTICS_ICONS_H
#define MELEE_TACTICS_ICONS_H

/* Move icons: each fighter's moves as silhouettes traced from the game
 * itself (tacticsicons.c). Nothing from the disc ships with the app: a bake
 * match poses the player's own fighters and saves the outlines on the device.
 */

#include <stdbool.h>

#include <melee/ft/forward.h>
#include <sysdolphin/baselib/forward.h>

#include "tactics.h"

/* Poses past the moves (TM_*): the grab that starts a throw. */
enum {
    TACTICS_POSE_GRAB = TM_COUNT,
    TACTICS_POSE_COUNT,
};

/* The icons of a character's moves are on this device. */
bool tactics_IconsBaked(int ckind);

/* The silhouette of ckind doing move (a TM_* value) as SVG path data in a
 * 0..100 box, facing right; empty when it is not baked. */
const char* tactics_MoveIcon(int ckind, int move);

/* A pick's icons for the host's buttons: parts separated by \x1e, each the
 * GameCube button the step is put in with (A B Z C R X S), the stick's way
 * with it (F forward, B back, U up, D down, - none) and its SVG path; "W-"
 * for waiting. Empty when a part is not baked (show the text). */
void tactics_OptionIcon(int ckind, int a, char* out, int cap);

/* A bake match is running: poses instead of picks. */
bool tactics_Baking(void);
/* The bake has the fight frozen on a pose (gmscene.c pauses it). */
bool tactics_BakeFrozen(void);
/* Set the match up to bake ckind's moves, with port 0 posing (enterBattle). */
void tactics_BakeBegin(int ckind);
/* One frame of the bake, from the match frame. Ends the match when done. */
void tactics_BakeFrame(void);
/* Whether a gobj is drawn while baking: only the posing fighter. */
/// Whether the bake drives this fighter itself (its input is held neutral).
bool tactics_BakeMutes(Fighter_GObj* gobj);
bool tactics_BakeDraws(HSD_GObj* gobj);

#endif
