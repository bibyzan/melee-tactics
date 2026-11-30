#ifndef PC_MOVE_ICONS_H
#define PC_MOVE_ICONS_H

#include <stdbool.h>
#include <stddef.h>

/* Save a baked move icon, w by h RGBA8 pixels, as a PNG for a character and
 * move (src/melee/tactics/tacticsicons.c). */
bool pc_move_icon_write(int ckind, int move, const unsigned char* rgba, int w, int h, int key);
/* The frame an icon's loop rests on (written with it), or -1. */
int pc_move_icon_key(const char* path);
/* Where that icon is, into out; false when it is not there. */
bool pc_move_icon_path(int ckind, int move, char* out, size_t cap);

#endif
