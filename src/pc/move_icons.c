/* Storage for the move icons the tactics mode bakes (src/melee/tactics/
 * tacticsicons.c): one small SVG per character and move, in the app's own
 * data folder. They are traced from the player's disc, so they stay on the
 * device. */
#include "move_icons.h"

#include <SDL3/SDL.h>
#include <zlib.h>

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Bumped when the icons change, so older ones are baked again. */
#define ICON_DIR "move-icons-v14"

static bool iconPath(char* out, size_t cap, int ckind, int move)
{
#ifdef __EMSCRIPTEN__
    /* The page keeps /saves in IndexedDB (shell.mjs); SDL's path is not. */
    char* root = SDL_strdup("/saves/");
#else
    char* root = SDL_GetPrefPath(NULL, "melee-pc");
#endif

    if (root == NULL) {
        return false;
    }
    if (move < 0) {
        snprintf(out, cap, "%s%s/%02d", root, ICON_DIR, ckind);
    } else {
        snprintf(out, cap, "%s%s/%02d/%02d.png", root, ICON_DIR, ckind, move);
    }
    SDL_free(root);
    return true;
}

static void put32(unsigned char* p, uint32_t v)
{
    p[0] = (unsigned char) (v >> 24);
    p[1] = (unsigned char) (v >> 16);
    p[2] = (unsigned char) (v >> 8);
    p[3] = (unsigned char) v;
}

/* One PNG chunk: length, type, data, CRC of type and data. */
static bool chunk(FILE* f, const char* type, const unsigned char* data, uint32_t len)
{
    unsigned char head[8], tail[4];
    uLong crc = crc32(0L, (const Bytef*) type, 4);

    put32(head, len);
    memcpy(head + 4, type, 4);
    if (len > 0) {
        crc = crc32(crc, data, len);
    }
    put32(tail, (uint32_t) crc);
    return fwrite(head, 1, 8, f) == 8 && (len == 0 || fwrite(data, 1, len, f) == len) &&
           fwrite(tail, 1, 4, f) == 4;
}

bool pc_move_icon_write(int ckind, int move, const unsigned char* rgba, int w, int h, int key)
{
    static const unsigned char sig[8] = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n' };
    char path[1024];
    unsigned char ihdr[13];
    char text[16];
    int text_len;
    size_t raw_len = (size_t) (w * 4 + 1) * h;
    unsigned char* raw;
    unsigned char* packed;
    uLongf packed_len;
    FILE* f;
    bool ok;
    int y;

    if (w <= 0 || h <= 0 || !iconPath(path, sizeof path, ckind, -1) || !SDL_CreateDirectory(path) ||
        !iconPath(path, sizeof path, ckind, move))
    {
        return false;
    }
    /* Each row with filter 0, then deflated. */
    raw = malloc(raw_len);
    packed_len = compressBound((uLong) raw_len);
    packed = malloc(packed_len);
    if (raw == NULL || packed == NULL) {
        free(raw);
        free(packed);
        return false;
    }
    for (y = 0; y < h; y++) {
        raw[(size_t) y * (w * 4 + 1)] = 0;
        memcpy(raw + (size_t) y * (w * 4 + 1) + 1, rgba + (size_t) y * w * 4, (size_t) w * 4);
    }
    ok = compress2(packed, &packed_len, raw, (uLong) raw_len, 9) == Z_OK;
    free(raw);
    put32(ihdr, (uint32_t) w);
    put32(ihdr + 4, (uint32_t) h);
    ihdr[8] = 8;  /* bits per channel */
    ihdr[9] = 6;  /* RGBA */
    ihdr[10] = ihdr[11] = ihdr[12] = 0;
    if (!ok || (f = fopen(path, "wb")) == NULL) {
        free(packed);
        return false;
    }
    /* The loop's key frame, the one it rests on: a text chunk "key". */
    text_len = snprintf(text, sizeof text, "key%c%d", 0, key);
    ok = fwrite(sig, 1, 8, f) == 8 && chunk(f, "IHDR", ihdr, 13) &&
         chunk(f, "tEXt", (const unsigned char*) text, (uint32_t) text_len) &&
         chunk(f, "IDAT", packed, (uint32_t) packed_len) && chunk(f, "IEND", NULL, 0);
    free(packed);
    return fclose(f) == 0 && ok;
}

int pc_move_icon_key(const char* path)
{
    unsigned char head[96];
    size_t n, i;
    FILE* f = fopen(path, "rb");

    if (f == NULL) {
        return -1;
    }
    n = fread(head, 1, sizeof head, f);
    fclose(f);
    /* Right after the header: "tEXt" "key" 0 digits. */
    for (i = 8; i + 9 < n; i++) {
        if (memcmp(head + i, "tEXtkey", 8) == 0) {
            uint32_t len = ((uint32_t) head[i - 4] << 24) | ((uint32_t) head[i - 3] << 16) |
                           ((uint32_t) head[i - 2] << 8) | head[i - 1];
            int key = 0;
            size_t j;

            for (j = i + 8; j < i + 4 + len && j < n && head[j] >= '0' && head[j] <= '9'; j++) {
                key = key * 10 + (head[j] - '0');
            }
            return j > i + 8 ? key : -1;
        }
    }
    return -1;
}

bool pc_move_icon_path(int ckind, int move, char* out, size_t cap)
{
    if (!iconPath(out, cap, ckind, move)) {
        return false;
    }
    return SDL_GetPathInfo(out, NULL);
}
