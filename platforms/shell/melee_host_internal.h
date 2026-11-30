/* SPDX-License-Identifier: GPL-3.0-or-later */
/* The pieces of melee_host.c that src/pc calls in an iOS app build
 * (MELEE_SHELL). */
#ifndef MELEE_HOST_INTERNAL_H
#define MELEE_HOST_INTERNAL_H

#ifdef __cplusplus
extern "C" {
#endif

struct SDL_Window;

/* main.c, right after aurora_initialize made the window. */
void melee_host_attach(struct SDL_Window* window);
/* render_scale.c, when the game's menu changes the resolution. */
void melee_host_render_scale_changed(float scale);
/* widescreen.c, when a fight scene starts or ends. */
void melee_host_match_changed(int active);

#ifdef __cplusplus
}
#endif

#endif
