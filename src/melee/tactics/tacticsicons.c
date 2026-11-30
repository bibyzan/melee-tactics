#include "tacticsicons.h"

#include "tactics.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <dolphin/gx/GXAurora.h>
#include <melee/cm/camera.h>
#include <melee/ft/fighter.h>
#include <melee/ft/ftcoll.h>
#include <melee/ft/ftcommon.h>
#include <melee/ft/ftdata.h>
#include <melee/ft/inlines.h>
#include <melee/ft/kinds/ftCommon/forward.h>
#include <melee/ft/types.h>
#include <melee/gm/gmvs.h>
#include <melee/if/ifall.h>
#include <melee/ef/forward.h>
#include <melee/ft/ftparts.h>
#include <melee/ft/kinds/ftDonkey/forward.h>
#include <melee/it/forward.h>
#include <melee/it/item.h>
#include <melee/lb/lbvector.h>
#include <sysdolphin/baselib/cobj.h>
#include <sysdolphin/baselib/aobj.h>
#include <sysdolphin/baselib/gobj.h>
#include <sysdolphin/baselib/jobj.h>
#include <pc/move_icons.h>
#include <pc/pc.h>
#include <pc/plan_ui.h>

/* ---- the bake ----------------------------------------------------------
 * A match of the fighter against a copy of itself that is never drawn and
 * cannot be hit. Each move is entered directly (its motion state, or the
 * character's own special) and played; at a few moments from wind-up to
 * follow-through the fight is frozen and the frame snapshotted. With the
 * stage, the HUD and the other fighter left out, the frame's depth is the
 * fighter's shape and its colour the fighter: those frames become the move's
 * loop (tacticsicons.h). */

enum {
    BAKE_SETTLE = 40,    ///< at least this long for the camera to come in before posing
    BAKE_RESET = 1,      ///< frames standing between moves
    BAKE_WAIT = 30,      ///< at most this long for a move's last frames to come back
    BAKE_TIMEOUT = 90,   ///< a frame that never comes is skipped
    ANIM_FRAMES = 12,    ///< frames in a move's loop
    SHOTS = 48,          ///< frames a played move may take, its loop chosen from them
    PLAY_STEP = 2,       ///< a played move is taken every this many frames...
    PLAY_MAX = 96,       ///< ...for at most this long
};

typedef enum BakePhase {
    BP_SETTLE,
    BP_ENTER,
    BP_RUN,
    BP_FROZEN,
    BP_RESET,
    BP_DONE,
} BakePhase;

/* One frame of a move's loop: the fighter's box in the frame, its shape and
 * its colours there. */
typedef struct Sample {
    int x0, y0, w, h;
    unsigned char* mask;
    u8* rgba;
    /* Where the fighter's feet were in this frame, and how far it had
     * travelled since the move began, in frame pixels (a move that goes
     * somewhere keeps going there in its loop). */
    float fx, fy, tx, ty;
    int t;    ///< the move's frame it shows
    int glow; ///< pixels of effects (no depth, coloured) in it
    int body; ///< the fighter's own size (its outline's box, effects left out)
    int bx, by, bw, bh; ///< that box, in frame pixels
} Sample;

/* Where the fighter was when a loop frame was asked for: its feet on screen
 * (the camera's viewport), the world it had covered and screen pixels a
 * world unit there. */
typedef struct Spot {
    float sx, sy, wx, wy, unit, width, height;
    int t; ///< the move's frame
} Spot;

static struct {
    bool on;
    bool frozen;
    BakePhase phase;
    int ckind;
    int move;
    int frames;   ///< in the current phase
    int run;      ///< frames the move has played (not counting freezes)
    int sample;   ///< the next loop frame to ask for
    int times[ANIM_FRAMES];
    bool ended;   ///< a played move is over: no more frames asked for
    int ended_at; ///< the run frame it ended on
    u32 tags[SHOTS]; ///< the tag each loop frame's snapshot carries
    Spot spots[SHOTS]; ///< where the fighter was for each
    bool took[SHOTS];
    bool came[SHOTS]; ///< its snapshot came back, taken or not
    u8 retried[SHOTS]; ///< times posed again (lost, or cut off by the box)
    int cur;                ///< the loop frame posed this frame
    float at;     ///< the animation frame a move is entered on
    bool played;  ///< entered by the character's own code (a special): played, not posed
    int posed;    ///< frames into holding a pose (1: its snapshot is asked for now, 2: held a frame more)
    bool flip;    ///< facing left: the loop is mirrored to face right
    u32 serial;
    int baked;
    bool cropped; ///< snapshots cover a box, not the whole frame
} B;

static Sample samples[SHOTS];

/* The tag of the current frame's snapshots; never reset, so a bake never
 * takes another's. */
static u32 bake_tag;

bool tactics_Baking(void)
{
    return B.on;
}

bool tactics_BakeFrozen(void)
{
    return B.on && B.frozen;
}

static Fighter* bakeFighter(int port)
{
    HSD_GObj* g;

    for (g = HSD_GObjPLinkHead[HSD_GOBJ_PLINK_FIGHTER]; g != NULL; g = g->next) {
        Fighter* fp = GET_FIGHTER(g);

        if (fp->player_id == port && !fp->is_sub_fighter) {
            return fp;
        }
    }
    return NULL;
}

static void forget(int ckind);

bool tactics_BakeDraws(HSD_GObj* gobj)
{
    Fighter* fp;

    /* What the fighter makes is part of the move: its effects (a shine, a
     * Warlock Punch's flames, the particles), and its items (the blaster's
     * shots). The stage and the copy are not. */
    if (gobj->p_link == HSD_GOBJ_PLINK_ITEM || gobj->p_link == HSD_GOBJ_PLINK_EFFECT_UNK0 ||
        gobj->p_link == HSD_GOBJ_PLINK_EFFECT_UNK1)
    {
        return true;
    }
    if (gobj->p_link != HSD_GOBJ_PLINK_FIGHTER) {
        return false;
    }
    fp = GET_FIGHTER(gobj);
    return fp->player_id == 0;
}

bool tactics_BakeMutes(Fighter_GObj* gobj)
{
    return B.on;
}

void tactics_BakeBegin(int ckind)
{
    forget(ckind);
    memset(&B, 0, sizeof B);
    B.on = true;
    pc_set_turbo(true);
    B.ckind = ckind;
    B.phase = BP_SETTLE;
    B.move = -1;
    GXAuroraDepthSnapshotFullSize(true);
    GXAuroraDepthSnapshotCrop(0, 0, 0, 0);
    pc_log_line("tactics: baking move icons for ckind %d", ckind);
}

/* The next move to bake after from: this character's moves, then the grab
 * that throws start with. TACTICS_POSE_COUNT when done. */
static int nextMove(int from)
{
    int m;

    for (m = from + 1; m < TM_COUNT; m++) {
        if (tactics_MoveAllowed(B.ckind, m)) {
            return m;
        }
    }
    return from < TACTICS_POSE_GRAB ? TACTICS_POSE_GRAB : TACTICS_POSE_COUNT;
}

static void toAir(Fighter* fp)
{
    if (fp->ground_or_air != GA_Air) {
        ftCommon_8007D5D4(fp);
        fp->cur_pos.y += 30.0f;
    }
    fp->self_vel.x = fp->self_vel.y = 0.0f;
}

/* Moves that go somewhere (rolls, a dash, a jump): played rather than posed,
 * and the fighter travels across its loop instead of being centred in each
 * frame. */
static bool travels(int move)
{
    return move == TM_ROLL_IN || move == TM_ROLL_AWAY || move == TM_BACKOFF || move == TM_JUMP ||
           move == TM_AIRDODGE || move == TM_DRIFT;
}

/* Notes where the fighter is now, for loop frame k. */
static void spot(Fighter* fp, int k)
{
    HSD_CObj* cobj = Camera_800310B8();
    Vec3 at = fp->cur_pos, up = fp->cur_pos, a, b;
    Spot* s = &B.spots[k];

    up.y += 10.0f;
    memset(s, 0, sizeof *s);
    s->t = B.played ? B.run : B.times[k];
    if (cobj == NULL || lbVector_WorldToScreen(cobj, &at, &a, 0) == NULL ||
        lbVector_WorldToScreen(cobj, &up, &b, 0) == NULL)
    {
        return;
    }
    s->sx = a.x - cobj->viewport.xmin;
    s->sy = a.y - cobj->viewport.ymin;
    s->unit = fabsf(a.y - b.y) / 10.0f;
    s->width = cobj->viewport.xmax - cobj->viewport.xmin;
    s->height = cobj->viewport.ymax - cobj->viewport.ymin;
    s->wx = fp->cur_pos.x;
    s->wy = fp->cur_pos.y;
}

/* Into a motion state on frame B.at of its animation. */
static void change(Fighter* fp, int msid)
{
    Fighter_ChangeMotionState(fp->gobj, msid, 0, B.at, 1.0f, 0.0f, NULL);
}

/* Starts move on the posing fighter; false if it has no way in. */
static bool enterMove(Fighter* fp, int move)
{
    Fighter_GObj* gobj = fp->gobj;
    int kind = fp->kind;

    switch (move) {
    case TM_JAB: change(fp, ftCo_MS_Attack11); return true;
    case TM_FTILT: change(fp, ftCo_MS_AttackS3S); return true;
    case TM_UTILT: change(fp, ftCo_MS_AttackHi3); return true;
    case TM_DTILT: change(fp, ftCo_MS_AttackLw3); return true;
    case TM_DASH_ATTACK: change(fp, ftCo_MS_AttackDash); return true;
    case TM_FSMASH: change(fp, ftCo_MS_AttackS4S); return true;
    case TM_USMASH: change(fp, ftCo_MS_AttackHi4); return true;
    case TM_DSMASH: change(fp, ftCo_MS_AttackLw4); return true;
    case TM_NAIR: toAir(fp); change(fp, ftCo_MS_AttackAirN); return true;
    case TM_FAIR: toAir(fp); change(fp, ftCo_MS_AttackAirF); return true;
    case TM_BAIR: toAir(fp); change(fp, ftCo_MS_AttackAirB); return true;
    case TM_UAIR: toAir(fp); change(fp, ftCo_MS_AttackAirHi); return true;
    case TM_DAIR: toAir(fp); change(fp, ftCo_MS_AttackAirLw); return true;
    case TM_NEUTRAL_B:
        if (ftData_SpecialN[kind] == NULL) return false;
        ftData_SpecialN[kind](gobj);
        B.played = true;
        return true;
    case TM_SIDE_B:
        if (ftData_SpecialS[kind] == NULL) return false;
        ftData_SpecialS[kind](gobj);
        B.played = true;
        return true;
    case TM_UP_B:
        if (ftData_SpecialHi[kind] == NULL) return false;
        ftData_SpecialHi[kind](gobj);
        B.played = true;
        return true;
    case TM_DOWN_B:
        if (ftData_SpecialLw[kind] == NULL) return false;
        ftData_SpecialLw[kind](gobj);
        B.played = true;
        return true;
    case TM_FTHROW:
        /* Donkey Kong's forward throw shoulders the foe first (the cargo
         * carry, which needs one): his throw from it instead. */
        change(fp, B.ckind == CKind_Donkey ? ftDk_MS_ThrowFF : ftCo_MS_ThrowF);
        return true;
    case TM_BTHROW: change(fp, ftCo_MS_ThrowB); return true;
    case TM_UTHROW: change(fp, ftCo_MS_ThrowHi); return true;
    case TM_DTHROW: change(fp, ftCo_MS_ThrowLw); return true;
    case TM_AIRDODGE: toAir(fp); change(fp, ftCo_MS_EscapeAir); return true;
    case TM_JUMP: toAir(fp); change(fp, ftCo_MS_JumpAerialF); return true;
    case TM_DRIFT: toAir(fp); change(fp, ftCo_MS_Fall); return true;
    case TM_SHIELD: change(fp, ftCo_MS_GuardOn); return true;
    case TM_BACKOFF: change(fp, ftCo_MS_Dash); return true;
    case TM_GETUP: change(fp, ftCo_MS_DownStandU); return true;
    case TM_ROLL_IN: change(fp, ftCo_MS_DownFowardU); return true;
    case TM_ROLL_AWAY: change(fp, ftCo_MS_DownBackU); return true;
    case TM_GETUP_ATTACK: change(fp, ftCo_MS_DownAttackU); return true;
    case TM_STAY_DOWN: change(fp, ftCo_MS_DownWaitU); return true;
    case TACTICS_POSE_GRAB: change(fp, ftCo_MS_Catch); return true;
    default: return false;
    }
}

/* The frame a move hits on (its startup), or a moment in for the moves
 * without a hit: the loop runs from the wind-up to past it. */
static int hitFrame(int move)
{
    const TacticsMoveInfo* info = move < TM_COUNT ? tactics_GetMove(B.ckind, move) : NULL;

    switch (move) {
    case TM_AIRDODGE: return 6;
    case TM_JUMP: return 8;
    case TM_DRIFT: return 6;
    case TM_SHIELD: return 4;
    case TM_BACKOFF: return 8;
    case TM_STAY_DOWN: return 6;
    case TM_GETUP:
    case TM_ROLL_IN:
    case TM_ROLL_AWAY: return 14;
    case TACTICS_POSE_GRAB: return 7;
    default: break;
    }
    if (move >= TM_FTHROW && move <= TM_DTHROW) {
        return 10;
    }
    return info != NULL && info->startup > 0 ? info->startup : 10;
}

/* How long the fighter's current animation runs, in frames: the longest of
 * its joints' (0 when it has none). */
static int animLength(Fighter* fp)
{
    FighterPartsTable* parts = DP(FighterPartsTable, ftPartsTable[fp->kind].v);
    float end = 0.0f;
    int i;

    for (i = 0; i < (int) parts->parts_num; i++) {
        HSD_JObj* joint = fp->parts[i].joint;

        if (joint != NULL && joint->aobj != NULL && joint->aobj->end_frame > end) {
            end = joint->aobj->end_frame;
        }
    }
    return (int) end;
}

/* When the loop's frames are taken: evenly over the whole move, from the
 * wind-up until it is done ([length], its animation's; 0 when unknown: as
 * long again after the hit as before it). */
static void planTimes(int move, int length)
{
    int span = length > 0 ? length : hitFrame(move) * 2 + 4, k;

    span = span < 16 ? 16 : span > 80 ? 80 : span;
    /* Up B mostly winds up first (Fox's fire, Falcon's grab): long enough to
     * see it take off, whatever its first part's length. */
    if (move == TM_UP_B && span < 64) {
        span = 64;
    }
    for (k = 0; k < ANIM_FRAMES; k++) {
        B.times[k] = 1 + k * (span - 1) / (ANIM_FRAMES - 1);
    }
}

static void standUp(Fighter* fp)
{
    if (fp->ground_or_air == GA_Air) {
        fp->cur_pos.y = 0.0f;
        ftCommon_8007D7FC(fp);
    }
    fp->self_vel.x = fp->self_vel.y = 0.0f;
    fp->cur_pos.x = 0.0f;
    B.at = 0.0f;
    change(fp, ftCo_MS_Wait);
}

static bool takeSample(Fighter* fp, Sample* out, const Spot* at);

/* What a move left behind (pills still bouncing, a turnip on the ground)
 * goes with it, out of the next move's frames. */
static void clearItems(void)
{
    HSD_GObj* gobj = HSD_GObjPLinkHead[HSD_GOBJ_PLINK_ITEM];

    while (gobj != NULL) {
        HSD_GObj* next = gobj->next;

        Item_8026A8EC(gobj);
        gobj = next;
    }
}
static void finishLoop(int count);

/* Every frame asked for has come back (readbacks lag a few frames, more on a
 * busy device). */
static bool allIn(void)
{
    int k;

    for (k = 0; k < SHOTS; k++) {
        if (B.tags[k] != 0 && !B.came[k]) {
            return false;
        }
    }
    return true;
}

/* Lost: a snapshot asked for later has come back first. Snapshots come back
 * in order, but a busy device renders one frame for two game frames, and
 * then only the second request is answered. */
static bool lost(int k)
{
    int j;

    if (B.tags[k] == 0 || B.came[k]) {
        return false;
    }
    for (j = 0; j < SHOTS; j++) {
        if (B.came[j] && B.tags[j] > B.tags[k]) {
            return true;
        }
    }
    return false;
}

/* The next loop frame to pose: one not asked for yet, else one lost, else
 * (once all are in) one that came back cut off by the box, which is
 * dropped by then; -1 when there are none. */
static int nextPose(void)
{
    int k;

    for (k = 0; k < ANIM_FRAMES; k++) {
        if (B.tags[k] == 0) {
            return k;
        }
    }
    for (k = 0; k < ANIM_FRAMES; k++) {
        if (lost(k) && B.retried[k] < 4) {
            B.retried[k]++;
            return k;
        }
    }
    if (!allIn()) {
        return -1;
    }
    for (k = 0; k < ANIM_FRAMES; k++) {
        if (B.came[k] && !B.took[k] && B.retried[k] < 4) {
            B.retried[k] = 4;
            return k;
        }
    }
    return -1;
}

/* Takes every snapshot of this move's frames that has come in, oldest
 * first. The move plays on while they are read back: each carries the tag it
 * was asked under, so it is filed under its own frame however late it
 * arrives. */
static void collect(Fighter* fp)
{
    u32 tag;
    int k;

    while ((tag = GXAuroraNextDepthSnapshot()) != 0) {
        for (k = 0; k < SHOTS; k++) {
            if (B.tags[k] == tag && !B.came[k]) {
                B.came[k] = true;
                B.took[k] = takeSample(fp, &samples[k], &B.spots[k]);
            }
        }
    }
}

/* The move's frames that came in, in order, saved as its loop. */
static void endMove(Fighter* fp)
{
    int k, count = 0;

    for (k = 0; k < SHOTS; k++) {
        if (B.took[k]) {
            if (k != count) {
                Sample t = samples[count];

                samples[count] = samples[k];
                samples[k] = t;
            }
            count++;
        }
    }
    /* A played move took more than its loop holds: as many, evenly. */
    if (count > ANIM_FRAMES) {
        for (k = 0; k < ANIM_FRAMES; k++) {
            int from = (k * (count - 1) + (ANIM_FRAMES - 1) / 2) / (ANIM_FRAMES - 1);

            if (from != k) {
                Sample t = samples[k];

                samples[k] = samples[from];
                samples[from] = t;
            }
        }
        count = ANIM_FRAMES;
    }
    if (count > 0) {
        finishLoop(count);
    } else {
        pc_log_line("tactics: bake: nothing to show for move %d", B.move);
    }
    standUp(fp);
    clearItems();
    B.phase = BP_RESET;
    B.frames = 0;
}

void tactics_BakeFrame(void)
{
    Fighter* fp = bakeFighter(0);
    Fighter* dummy = bakeFighter(1);

    if (!B.on || fp == NULL) {
        return;
    }
    B.frames++;
    /* The copy stays with the poser, so the camera frames the pose closely,
     * and cannot be hit. */
    if (dummy != NULL) {
        dummy->cur_pos.x = fp->cur_pos.x;
        ftColl_8007B760(dummy->gobj, 10);
    }
    switch (B.phase) {
    case BP_SETTLE:
        /* Posing needs the fighter standing on the stage: the match puts it
         * there after its entrance. */
        if ((B.frames >= BAKE_SETTLE && fp->ground_or_air == GA_Ground && fp->motion_id == ftCo_MS_Wait) ||
            B.frames >= 4 * BAKE_SETTLE)
        {
            B.phase = BP_ENTER;
        }
        break;
    case BP_ENTER:
        B.move = nextMove(B.move);
        if (B.move >= TACTICS_POSE_COUNT) {
            B.phase = BP_DONE;
            break;
        }
        B.frames = B.run = B.sample = 0;
        memset(B.took, 0, sizeof B.took);
        B.ended = false;
        memset(B.came, 0, sizeof B.came);
        memset(B.tags, 0, sizeof B.tags);
        memset(B.retried, 0, sizeof B.retried);
        B.played = false;
        B.posed = 0;
        B.at = 0.0f;
        {
            char note[96];

            snprintf(note, sizeof note, "Preparing %s's move icons... %d%%", tactics_FighterName(B.ckind),
                     B.move * 100 / TACTICS_POSE_COUNT);
            pc_menu_status(note, PC_STATUS_BUSY);
        }
        planTimes(B.move, 0);
        if (!enterMove(fp, B.move)) {
            pc_log_line("tactics: bake: no way into move %d", B.move);
            break;
        }
        if (travels(B.move)) {
            B.played = true;
        }
        /* Now in it, the whole move's length is known (a special plays on
         * through more than one, so its first is only a floor). */
        {
            int length = animLength(fp);

            if (length > 0 && (!B.played || length > B.times[ANIM_FRAMES - 1])) {
                planTimes(B.move, length);
            }
            pc_log_line("tactics: bake: move %d runs %d frames", B.move, length);
        }
        B.flip = fp->facing_dir < 0.0f;
        /* A played move goes where it goes (up B flies off): whole frames. */
        if (B.played && B.cropped) {
            GXAuroraDepthSnapshotCrop(0, 0, 0, 0);
            B.cropped = false;
        }
        B.phase = BP_RUN;
        break;
    case BP_RUN:
        B.run++;
        collect(fp);
        if (!B.played) {
            /* Posed: entered straight on each loop frame's animation frame
             * and held there three frames, snapshotted in the middle one: a
             * busy device draws one frame for two, and then the snapshot
             * still shows this pose. A move costs a few frames a loop frame
             * however long it runs. */
            int k;

            if (B.posed == 1) {
                enterMove(fp, B.move);
                spot(fp, B.cur);
                B.tags[B.cur] = ++bake_tag;
                B.came[B.cur] = false;
                GXAuroraRequestTaggedDepthSnapshot(bake_tag);
                B.posed = 2;
            } else if (B.posed == 2) {
                enterMove(fp, B.move);
                B.posed = 0;
            } else if ((k = nextPose()) >= 0) {
                B.cur = k;
                B.at = (float) (B.times[k] - 1);
                enterMove(fp, B.move);
                B.posed = 1;
            } else if (allIn() || B.frames >= BAKE_WAIT) {
                endMove(fp);
            }
            /* The wait for the last frames runs from the last pose. */
            if (B.posed) {
                B.frames = 0;
            }
            break;
        }
        /* Played: taken every other frame, each tagged as its own, until
         * the fighter is back to standing or falling (a drift, which only
         * falls, for a while); the loop is chosen from them after. */
        if (!B.ended) {
            bool over = B.sample > 0 && B.move != TM_DRIFT &&
                        (fp->motion_id == ftCo_MS_Wait || fp->motion_id == ftCo_MS_Fall);

            if (over || B.sample >= SHOTS || B.run > PLAY_MAX || (B.move == TM_DRIFT && B.run > 40)) {
                B.ended = true;
                B.ended_at = B.run;
            } else if ((B.run - 1) % PLAY_STEP == 0) {
                spot(fp, B.sample);
                B.tags[B.sample] = ++bake_tag;
                GXAuroraRequestTaggedDepthSnapshot(bake_tag);
                B.sample++;
            }
        }
        /* A few frames for the last ones to come back. */
        if (B.ended && (allIn() || B.run >= B.ended_at + BAKE_WAIT)) {
            endMove(fp);
        }
        break;
    case BP_FROZEN:
        break;
    case BP_RESET:
        /* A move that goes somewhere waits for the camera to come back to
         * the fighter, or it sets off from the edge of the frame. */
        if (B.frames >= (travels(nextMove(B.move)) ? 30 : BAKE_RESET)) {
            B.phase = BP_ENTER;
        }
        break;
    case BP_DONE:
        pc_log_line("tactics: baked %d move icons for ckind %d", B.baked, B.ckind);
        pc_menu_status("", PC_STATUS_NONE);
        B.on = false;
        pc_set_turbo(false);
        B.frozen = false;
        GXAuroraDepthSnapshotFullSize(false);
        GXAuroraDepthSnapshotCrop(0, 0, 0, 0);
        fn_8016CF4C(0, OUTCOME_NO_CONTEST);
        break;
    }
}

/* ---- the loop ------------------------------------------------------------
 * Each frame's fighter is every pixel nearer than the cleared background (the
 * depth snapshot), coloured from the same frame (the colour snapshot). All of
 * a move's frames share one scale and placement, so the fighter moves within
 * the loop rather than resizing; each is given a white border and the frames
 * are saved side by side as one PNG strip the hosts play on the button's
 * colour. */

enum {
    ICON_SIZE = 160,   ///< a frame's side, in pixels
    ICON_BORDER = 6,   ///< the white border's width
};

static u32* depth;
static u8* colour;
static float* hits;    ///< frame pixels landing on each icon pixel
static float* share;   ///< the fighter's share of them
static float* rgb;     ///< the mean colour of its own pixels there
static u8* strip;

/* Keeps the frozen frame's fighter; false when the frame has none (yet) or
 * the snapshot box cut it off. */
/* Where an effect may be: a box round the fighter (the stage's own
 * effects, and its backdrop, are further off). */
static struct {
    int x0, y0, x1, y1;
} near;

/* How much of frame pixel i is the move, 0-255: all of it where something
 * nearer than the background was drawn (the fighter), else, near the
 * fighter, as much as its colour differs from the background's (an effect's
 * glow, which writes no depth). */
static int cover(u32 i, u32 w, u32 bg, const u8* bgc, bool tinted)
{
    int d = 0, c, x = (int) (i % w), y = (int) (i / w);

    if (depth[i] + 64 < bg) {
        return 255;
    }
    if (tinted || x < near.x0 || x > near.x1 || y < near.y0 || y > near.y1) {
        return 0;
    }
    for (c = 0; c < 3; c++) {
        int e = abs((int) colour[i * 4 + c] - (int) bgc[c]);

        d = e > d ? e : d;
    }
    return d < 14 ? 0 : d;
}

static bool takeSample(Fighter* fp, Sample* out, const Spot* at)
{
    u32 w = 0, h = 0, cw = 0, ch = 0, fx = 0, fy = 0;
    int x, y, minx, miny, maxx, maxy;
    u32 bg;
    u8 bgc[4];
    bool tinted;

    (void) fp;
    GXAuroraDepthSnapshot(&w, &h, NULL, 0);
    if (w == 0 || h == 0 || w > 4096 || h > 4096) {
        return false;
    }
    depth = realloc(depth, sizeof(u32) * w * h);
    colour = realloc(colour, (size_t) w * h * 4);
    GXAuroraDepthSnapshot(&w, &h, depth, w * h);
    GXAuroraDepthSnapshotOrigin(&fx, &fy);
    /* Without the frame's colour (a render target it cannot read), a dark
     * silhouette in the same white border: an icon either way. */
    tinted = GXAuroraColorSnapshot(&cw, &ch, NULL, 0) == 0 || cw != w || ch != h;
    if (tinted) {
        if (B.baked == 0 && B.sample == 0) {
            pc_log_line("tactics: bake: no colour (%ux%u for %ux%u), silhouettes instead", cw, ch, w, h);
        }
    } else {
        GXAuroraColorSnapshot(&cw, &ch, colour, cw * ch * 4);
    }

    /* The background is whatever the corners hold. */
    bg = depth[0];
    memcpy(bgc, colour, 4);
    /* The fighter first (what is nearer than the background), then what it
     * made round it. */
    near.x0 = near.y0 = 1;
    near.x1 = near.y1 = 0;
    minx = (int) w;
    miny = (int) h;
    maxx = maxy = -1;
    /* Whole frames show where the fighter stands: only what is round it
     * is the fighter (a thrown egg or pill flies on, an item of its own). */
    {
        int bx0 = 0, bx1 = (int) w - 1, by0 = 0, by1 = (int) h - 1;

        if (B.played && at->width > 0.0f && at->height > 0.0f && fx == 0 && fy == 0 && at->unit > 0.0f) {
            float px = fminf((float) w / at->width, (float) h / at->height), u = at->unit * px;
            float cx = at->sx * px + ((float) w - at->width * px) * 0.5f;
            float cy = at->sy * px + ((float) h - at->height * px) * 0.5f;

            bx0 = (int) (cx - 28.0f * u);
            bx1 = (int) (cx + 28.0f * u);
            by0 = (int) (cy - 45.0f * u);
            by1 = (int) (cy + 20.0f * u);
        }
        for (y = by0 < 0 ? 0 : by0; y <= by1 && y < (int) h; y++) {
            for (x = bx0 < 0 ? 0 : bx0; x <= bx1 && x < (int) w; x++) {
                if (depth[y * w + x] + 64 < bg) {
                    minx = x < minx ? x : minx;
                    miny = y < miny ? y : miny;
                    maxx = x > maxx ? x : maxx;
                    maxy = y > maxy ? y : maxy;
                }
            }
        }
        /* Nothing there (the camera had not caught up): the whole frame. */
        if (maxx < 0 && (bx0 > 0 || by0 > 0 || bx1 < (int) w - 1 || by1 < (int) h - 1)) {
            for (y = 0; y < (int) h; y++) {
                for (x = 0; x < (int) w; x++) {
                    if (depth[y * w + x] + 64 < bg) {
                        minx = x < minx ? x : minx;
                        miny = y < miny ? y : miny;
                        maxx = x > maxx ? x : maxx;
                        maxy = y > maxy ? y : maxy;
                    }
                }
            }
        }
    }
    out->body = maxx >= 0 ? (maxx - minx + 1) * (maxy - miny + 1) : 0;
    out->bx = (int) fx + minx;
    out->by = (int) fy + miny;
    out->bw = maxx - minx + 1;
    out->bh = maxy - miny + 1;
    /* The shield's bubble is faint and wide: the loop draws its own ring. */
    if (maxx >= 0 && B.move != TM_SHIELD) {
        int reach = (maxx - minx > maxy - miny ? maxx - minx : maxy - miny) * 9 / 10;

        near.x0 = minx - reach;
        near.x1 = maxx + reach;
        near.y0 = miny - reach / 2;
        near.y1 = maxy + reach / 2;
    }
    for (y = 0; y < (int) h; y++) {
        for (x = 0; x < (int) w; x++) {
            /* Faint wisps neither size nor place it. */
            if (cover(y * w + x, w, bg, bgc, tinted) >= 96) {
                minx = x < minx ? x : minx;
                miny = y < miny ? y : miny;
                maxx = x > maxx ? x : maxx;
                maxy = y > maxy ? y : maxy;
            }
        }
    }
    if (maxx < 0) {
            /* Not drawn yet (its pipelines may still be compiling), or gone from
         * a box fitted to where it was: the next is taken whole. */
        if (B.cropped) {
            GXAuroraDepthSnapshotCrop(0, 0, 0, 0);
            B.cropped = false;
        }
        return false;
    }
    /* Snapshots cover a box round the last frame (much less to read back
     * than the whole frame); one that cuts this frame off is taken again
     * whole, and the next box is fitted to this one. */
    /* Whatever box it was taken in (several are in flight), a fighter that
     * touches its edge is cut off. */
    if (minx == 0 || miny == 0 || maxx == (int) w - 1 || maxy == (int) h - 1) {
        GXAuroraDepthSnapshotCrop(0, 0, 0, 0);
        B.cropped = false;
        return false;
    }
    if (!B.played) {
        int side = (maxx - minx > maxy - miny ? maxx - minx : maxy - miny) * 26 / 10 + 96;
        int cx = (int) fx + (minx + maxx) / 2 - side / 2, cy = (int) fy + (miny + maxy) / 2 - side / 2;

        GXAuroraDepthSnapshotCrop(cx > 0 ? cx : 0, cy > 0 ? cy : 0, side, side);
        B.cropped = true;
    }

    /* The spot in frame pixels: the viewport is the logical screen, fitted
     * into the render target (whole, for a travelling move), which may be
     * taller or wider than the game (the page round it). Only its scale
     * matters: where in the frame the game sits is the same for every frame
     * of a move. */
    {
        float px = 0.0f;

        if (at->width > 0.0f && at->height > 0.0f && fx == 0 && fy == 0) {
            px = fminf((float) w / at->width, (float) h / at->height);
        }

        out->fx = at->sx * px;
        out->fy = at->sy * px;
        out->tx = (at->wx - B.spots[0].wx) * at->unit * px;
        out->ty = -(at->wy - B.spots[0].wy) * at->unit * px;
    }
    out->t = at->t;
    out->glow = 0; /* body is set above, before the effects widen the box */
    out->x0 = (int) fx + minx;
    out->y0 = (int) fy + miny;
    out->w = maxx - minx + 1;
    out->h = maxy - miny + 1;
    out->mask = realloc(out->mask, (size_t) out->w * out->h);
    out->rgba = realloc(out->rgba, (size_t) out->w * out->h * 4);
    for (y = 0; y < out->h; y++) {
        for (x = 0; x < out->w; x++) {
            size_t src = (size_t) (y + miny) * w + (x + minx), dst = (size_t) y * out->w + x;

            int a = cover((u32) src, w, bg, bgc, tinted), c;

            out->mask[dst] = (u8) a;
            /* Effects that say the move are coloured (a shine, fire, a
             * laser); dust and smoke are grey and do not count. */
            if (a > 0 && a < 255 && !tinted) {
                const u8* c = colour + src * 4;
                int hi = c[0] > c[1] ? (c[0] > c[2] ? c[0] : c[2]) : (c[1] > c[2] ? c[1] : c[2]);
                int lo = c[0] < c[1] ? (c[0] < c[2] ? c[0] : c[2]) : (c[1] < c[2] ? c[1] : c[2]);

                out->glow += hi > 0 && (hi - lo) * 100 > hi * 35;
            }
            if (tinted) {
                out->rgba[dst * 4 + 0] = 0x2c;
                out->rgba[dst * 4 + 1] = 0x2c;
                out->rgba[dst * 4 + 2] = 0x3a;
            } else if (a == 255 || a == 0) {
                memcpy(out->rgba + dst * 4, colour + src * 4, 4);
            } else {
                /* A glow seen over the background: its own colour, at the
                 * strength it showed. */
                for (c = 0; c < 3; c++) {
                    int v = bgc[c] + ((int) colour[src * 4 + c] - bgc[c]) * 255 / a;

                    out->rgba[dst * 4 + c] = (u8) (v < 0 ? 0 : v > 255 ? 255 : v);
                }
            }
        }
    }
    return true;
}

/* Moves that leave the ground (and the shield, in its ring) are centred in
 * their frames; the rest stand on one line. */
static bool airborne(int move)
{
    return (move >= TM_NAIR && move <= TM_DAIR) || move == TM_AIRDODGE || move == TM_JUMP ||
           move == TM_DRIFT || move == TM_UP_B || move == TM_SHIELD;
}

/* One loop frame from a sample into frame k of the strip, at the loop's
 * scale, its top-left corner at (ox, oy) in the frame. */
static void drawFrame(const Sample* sm, int k, int count, float scale, float ox, float oy)
{
    int n = ICON_SIZE, ux = sm->x0, uy = sm->y0;

    int x, y, stride = n * count;

    memset(hits, 0, sizeof(float) * n * n);
    memset(share, 0, sizeof(float) * n * n);
    memset(rgb, 0, sizeof(float) * n * n * 3);
    /* Each icon pixel averages the frame pixels that land on it: share is the
     * fighter's part of them, colour the mean of its own pixels. Where the
     * fighter is drawn larger than it was framed, an icon pixel no frame
     * pixel lands on takes the one under its centre. */
    for (y = 0; y < sm->h; y++) {
        for (x = 0; x < sm->w; x++) {
            int sx = (int) (ox + (x + sm->x0 - ux + 0.5f) * scale);
            int sy = (int) (oy + (y + sm->y0 - uy + 0.5f) * scale), i;
            size_t s = (size_t) y * sm->w + x;

            if (sx < 0 || sy < 0 || sx >= n || sy >= n) {
                continue;
            }
            i = sy * n + (B.flip ? n - 1 - sx : sx);
            hits[i] += 1.0f;
            if (sm->mask[s]) {
                float a = sm->mask[s] / 255.0f;

                share[i] += a;
                rgb[i * 3 + 0] += sm->rgba[s * 4 + 0] * a;
                rgb[i * 3 + 1] += sm->rgba[s * 4 + 1] * a;
                rgb[i * 3 + 2] += sm->rgba[s * 4 + 2] * a;
            }
        }
    }
    for (y = 0; y < n; y++) {
        for (x = 0; x < n; x++) {
            int i = y * n + x;

            if (hits[i] > 0.0f) {
                if (share[i] > 0.0f) {
                    rgb[i * 3 + 0] /= share[i];
                    rgb[i * 3 + 1] /= share[i];
                    rgb[i * 3 + 2] /= share[i];
                }
                share[i] /= hits[i];
            } else {
                int sx = B.flip ? n - 1 - x : x;
                int fx = (int) floorf((sx + 0.5f - ox) / scale) + ux - sm->x0;
                int fy = (int) floorf((y + 0.5f - oy) / scale) + uy - sm->y0;

                if (fx >= 0 && fx < sm->w && fy >= 0 && fy < sm->h && sm->mask[fy * sm->w + fx]) {
                    const u8* c = sm->rgba + ((size_t) fy * sm->w + fx) * 4;

                    share[i] = sm->mask[fy * sm->w + fx] / 255.0f;
                    rgb[i * 3 + 0] = c[0];
                    rgb[i * 3 + 1] = c[1];
                    rgb[i * 3 + 2] = c[2];
                }
            }
        }
    }
    /* The border: white wherever the fighter is within ICON_BORDER pixels,
     * under the fighter, with a soft outer edge. */
    for (y = 0; y < n; y++) {
        for (x = 0; x < n; x++) {
            int i = y * n + x, dx, dy;
            float a = share[i], edge = 0.0f;
            u8* out = strip + ((size_t) y * stride + (size_t) k * n + x) * 4;

            for (dy = -ICON_BORDER - 1; dy <= ICON_BORDER + 1 && edge < 1.0f; dy++) {
                for (dx = -ICON_BORDER - 1; dx <= ICON_BORDER + 1; dx++) {
                    int xx = x + dx, yy = y + dy;
                    float d, e;

                    if (xx < 0 || yy < 0 || xx >= n || yy >= n || share[yy * n + xx] < 0.5f) {
                        continue;
                    }
                    d = sqrtf((float) (dx * dx + dy * dy));
                    e = d <= ICON_BORDER ? 1.0f : d >= ICON_BORDER + 1 ? 0.0f : ICON_BORDER + 1 - d;
                    edge = e > edge ? e : edge;
                }
            }
            /* What spills to the square's edge fades out there, not cut
             * off straight. */
            {
                int e = x < y ? x : y, f = n - 1 - x < n - 1 - y ? n - 1 - x : n - 1 - y;
                float fade = (float) (e < f ? e : f) / 10.0f;

                if (fade < 1.0f) {
                    a *= fade;
                    edge *= fade;
                }
            }
            out[0] = (u8) (255.0f * (1.0f - a) + rgb[i * 3 + 0] * a);
            out[1] = (u8) (255.0f * (1.0f - a) + rgb[i * 3 + 1] * a);
            out[2] = (u8) (255.0f * (1.0f - a) + rgb[i * 3 + 2] * a);
            out[3] = (u8) (255.0f * (edge > a ? edge : a));
        }
    }
    if (B.move == TM_SHIELD) {
        /* The bubble is an effect the bake leaves out: a ring of translucent
         * white round the fighter instead. */
        for (y = 0; y < n; y++) {
            for (x = 0; x < n; x++) {
                float cx = x + 0.5f - n * 0.5f, cy = y + 0.5f - n * 0.5f;
                float ring = 1.0f - fabsf(sqrtf(cx * cx + cy * cy) - n * 0.44f) / 3.0f;
                u8* out = strip + ((size_t) y * stride + (size_t) k * n + x) * 4;

                if (ring > 0.0f && out[3] < 200) {
                    float a = ring * 0.85f;

                    out[0] = out[1] = out[2] = 255;
                    out[3] = (u8) (255.0f * (a > out[3] / 255.0f ? a : out[3] / 255.0f));
                }
            }
        }
    }
}

/* The frame the loop rests on between plays, the one that says the move:
 * a special's at its effect's height (the shot, the shine, the flames), an
 * attack's as it hits, a throw's at full stretch, the shield up; a move
 * that goes somewhere midway. */
static int keyFrame(int count)
{
    int move = B.move, k, best = count / 2, most = -1, target;
    bool special = move >= TM_NEUTRAL_B && move <= TM_DOWN_B;

    if (count <= 1) {
        return 0;
    }
    if (special) {
        for (k = 0; k < count; k++) {
            if (samples[k].glow > most) {
                most = samples[k].glow;
                best = k;
            }
        }
        /* Enough effect to show: else as it hits, like the rest. */
        if (most > samples[best].w * samples[best].h / 20) {
            return best;
        }
    }
    if (move == TM_SHIELD || move == TM_STAY_DOWN) {
        return count - 1;
    }
    if ((move >= TM_FTHROW && move <= TM_DTHROW) || move == TM_GETUP_ATTACK) {
        /* At full stretch: the fighter's biggest pose (not its effects'). */
        for (k = 0; k < count; k++) {
            if (samples[k].body > most) {
                most = samples[k].body;
                best = k;
            }
        }
        return best;
    }
    if (move == TM_JUMP || move == TM_AIRDODGE || move == TM_DRIFT) {
        /* At the top. */
        for (k = 0; k < count; k++) {
            if (samples[k].ty < samples[best].ty) {
                best = k;
            }
        }
        return best;
    }
    if (travels(move) || move == TM_GETUP || move == TM_ROLL_IN || move == TM_ROLL_AWAY) {
        return count / 2;
    }
    /* As it hits: just past the first active frame. */
    target = hitFrame(move) + 2;
    for (k = 0; k < count; k++) {
        if (abs(samples[k].t - target) < abs(samples[best].t - target)) {
            best = k;
        }
    }
    return best;
}

/* The move's frames at one scale (its largest frame fits the square), saved
 * side by side as its strip. */
static void finishLoop(int count)
{
    int n = ICON_SIZE, k, most = 1;
    float fit, scale, room = (float) (n - ICON_BORDER - 3);
    float left = 1e9f, right = -1e9f, top = 1e9f, bottom = -1e9f, reach = 1.0f, span;
    bool travel = travels(B.move);

    if (count <= 0) {
        return;
    }
    /* Sized and placed by the fighter's own outline, with room round it:
     * an effect or a shot that goes further spills past the edge rather
     * than shrinking the fighter. */
    for (k = 0; k < count; k++) {
        most = samples[k].bw > most ? samples[k].bw : most;
        most = samples[k].bh > most ? samples[k].bh : most;
    }
    most = most * 5 / 4;
    if (travel) {
        /* All on one canvas, each frame where the fighter had got to; a long
         * way is drawn shorter, at most half again the fighter's size. */
        for (k = 0; k < count; k++) {
            float x = samples[k].bx - samples[k].fx + samples[k].tx;
            float y = samples[k].by - samples[k].fy + samples[k].ty;

            left = fminf(left, x);
            right = fmaxf(right, x + samples[k].bw);
            top = fminf(top, y);
            bottom = fmaxf(bottom, y + samples[k].bh);
        }
        span = fmaxf(right - left, bottom - top);
        if (span > 1.5f * most) {
            reach = 0.5f * most / (span - most);
            left = top = 1e9f;
            right = bottom = -1e9f;
            for (k = 0; k < count; k++) {
                float x = samples[k].bx - samples[k].fx + samples[k].tx * reach;
                float y = samples[k].by - samples[k].fy + samples[k].ty * reach;

                left = fminf(left, x);
                right = fmaxf(right, x + samples[k].bw);
                top = fminf(top, y);
                bottom = fmaxf(bottom, y + samples[k].bh);
            }
        }
        most = (int) (fmaxf(right - left, bottom - top) * 1.15f);
    }
    fit = (float) (n - 2 * ICON_BORDER - 4) * (B.move == TM_SHIELD ? 0.68f : 1.0f);
    scale = fit / (float) most;
    hits = realloc(hits, sizeof(float) * n * n);
    share = realloc(share, sizeof(float) * n * n);
    rgb = realloc(rgb, sizeof(float) * n * n * 3);
    strip = realloc(strip, (size_t) n * n * count * 4);
    for (k = 0; k < count; k++) {
        const Sample* sm = &samples[k];
        float ox, oy;

        /* Where the fighter's box goes (bx, by: its top-left corner), then
         * the sample's own corner from there. */
        float bx, by;

        if (travel) {
            float x = sm->bx - sm->fx + sm->tx * reach, y = sm->by - sm->fy + sm->ty * reach;

            bx = n * 0.5f + (x - (left + right) * 0.5f) * scale;
            by = airborne(B.move) ? n * 0.5f + (y - (top + bottom) * 0.5f) * scale
                                  : room - (bottom - y) * scale;
        } else {
            /* Each frame on its own fighter: centred across, and on the
             * baseline (or centred) down. */
            bx = n * 0.5f - sm->bw * 0.5f * scale;
            by = airborne(B.move) ? n * 0.5f - sm->bh * 0.5f * scale : room - sm->bh * scale;
        }
        ox = bx - (sm->bx - sm->x0) * scale;
        oy = by - (sm->by - sm->y0) * scale;
        drawFrame(sm, k, count, scale, ox, oy);
    }
    if (pc_move_icon_write(B.ckind, B.move, strip, n * count, n, keyFrame(count))) {
        B.baked++;
    }
    pc_log_line("tactics: bake: move %d (%s) %d frames", B.move,
                B.move < TM_COUNT && tactics_GetMove(B.ckind, B.move) ? tactics_GetMove(B.ckind, B.move)->name
                                                                       : "grab",
                count);
}

/* ---- lookup --------------------------------------------------------------- */

static char* icons[CKind_Playable_Count][TACTICS_POSE_COUNT];
static bool looked[CKind_Playable_Count][TACTICS_POSE_COUNT];

const char* tactics_MoveIcon(int ckind, int move)
{
    char path[1024];

    if (ckind < 0 || ckind >= CKind_Playable_Count || move < 0 || move >= TACTICS_POSE_COUNT) {
        return "";
    }
    if (!looked[ckind][move]) {
        looked[ckind][move] = true;
        if (pc_move_icon_path(ckind, move, path, sizeof path)) {
            int key = pc_move_icon_key(path);
            size_t len = strlen(path);

            /* The key frame rides with the path: "...05.png#6". */
            if (key >= 0 && len + 8 < sizeof path) {
                snprintf(path + len, sizeof path - len, "#%d", key);
            }
            icons[ckind][move] = strdup(path);
        }
    }
    return icons[ckind][move] != NULL ? icons[ckind][move] : "";
}

bool tactics_IconsBaked(int ckind)
{
    /* The grab is baked last: there, the rest are too. */
    return tactics_MoveIcon(ckind, TACTICS_POSE_GRAB)[0] != '\0';
}

/* Forgets what was looked up, so a fresh bake is read again. */
static void forget(int ckind)
{
    int m;

    for (m = 0; m < TACTICS_POSE_COUNT; m++) {
        free(icons[ckind][m]);
        icons[ckind][m] = NULL;
        looked[ckind][m] = false;
    }
}

/* The GameCube button a move is put in with, for the icon's background: A,
 * B, Z, the C-stick (C), the shoulders (R), jump (X) or the control stick
 * (S). */
static char buttonFor(int ckind, int move)
{
    const TacticsMoveInfo* info = move < TM_COUNT ? tactics_GetMove(ckind, move) : NULL;

    if (move == TACTICS_POSE_GRAB) {
        return 'Z';
    }
    if (move == TM_GETUP_ATTACK) {
        return 'A';
    }
    switch (info != NULL ? info->input : TI_GROUND) {
    case TI_SMASH: return 'C';
    case TI_SPECIAL: return 'B';
    case TI_THROW: return 'S';
    case TI_DODGE:
    case TI_SHIELD: return 'R';
    case TI_JUMP: return 'X';
    case TI_DRIFT:
    case TI_BACKOFF:
    case TI_GETUP: return 'S';
    default: return 'A';
    }
}

/* Which way the stick goes with the button, as the game's own names say it
 * ("side A", "up B"): F forward, B back, U up, D down, '-' none. The icons
 * face right, so forward is right. */
static char directionFor(int move)
{
    switch (move) {
    case TM_FTILT:
    case TM_DASH_ATTACK:
    case TM_FSMASH:
    case TM_FAIR:
    case TM_SIDE_B:
    case TM_FTHROW:
    case TM_ROLL_IN: return 'F';
    case TM_BAIR:
    case TM_BTHROW:
    case TM_AIRDODGE:
    case TM_JUMP:
    case TM_DRIFT:
    case TM_BACKOFF:
    case TM_ROLL_AWAY: return 'B';
    case TM_UTILT:
    case TM_USMASH:
    case TM_UAIR:
    case TM_UP_B:
    case TM_UTHROW:
    case TM_GETUP: return 'U';
    case TM_DTILT:
    case TM_DSMASH:
    case TM_DAIR:
    case TM_DOWN_B:
    case TM_DTHROW: return 'D';
    default: return '-';
    }
}

static int addPart(char* out, int len, int cap, int ckind, int move)
{
    const char* d = tactics_MoveIcon(ckind, move);

    if (d[0] == '\0' || len < 0) {
        return -1;
    }
    len += snprintf(out + len, cap - len, "%s%c%c%s", len > 0 ? "\x1e" : "", buttonFor(ckind, move),
                    directionFor(move), d);
    return len < cap ? len : -1;
}

void tactics_OptionIcon(int ckind, int a, char* out, int cap)
{
    int len = 0;

    out[0] = '\0';
    if (a == TM_NONE) {
        /* Waiting: the host draws its own symbol. */
        snprintf(out, cap, "W-");
        return;
    }
    /* The two-step moves show both steps. */
    if (a >= TM_FTHROW && a <= TM_DTHROW) {
        len = addPart(out, len, cap, ckind, TACTICS_POSE_GRAB);
        len = addPart(out, len, cap, ckind, a);
    } else if (a == TM_SHIELD) {
        len = addPart(out, len, cap, ckind, TM_SHIELD);
        len = addPart(out, len, cap, ckind, TACTICS_POSE_GRAB);
    } else if (a == TM_BACKOFF) {
        len = addPart(out, len, cap, ckind, TM_BACKOFF);
        len = addPart(out, len, cap, ckind, TM_DASH_ATTACK);
    } else {
        len = addPart(out, len, cap, ckind, a);
    }
    if (len < 0) {
        out[0] = '\0';
    }
}
