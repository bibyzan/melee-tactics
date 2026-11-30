/* SPDX-License-Identifier: GPL-3.0-or-later */
/* The Android app's half of the host layer (platforms/shell/melee_host.h),
 * through JNI: the callbacks the game makes become calls to static methods of
 * com.benrasmussen.meleetactics.MeleeNative (Kotlin), and that class's
 * external functions reach the game. The twin of the iOS app's GameHost.swift.
 *
 * The callbacks arrive on SDL's game thread, which SDL has attached to the
 * JVM; the Kotlin side moves UI work to its main thread. */
#include <jni.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "melee_host.h"
#include "pc/link.h"
#include "pc/pc.h"

static JavaVM* s_vm;
static jclass s_class;

static JNIEnv* env(void) {
    JNIEnv* e = NULL;

    if (s_vm == NULL) {
        return NULL;
    }
    if ((*s_vm)->GetEnv(s_vm, (void**)&e, JNI_VERSION_1_6) == JNI_EDETACHED) {
        (*s_vm)->AttachCurrentThread(s_vm, &e, NULL);
    }
    return e;
}

/* A Kotlin exception must not be left pending in the game thread. */
static void check(JNIEnv* e, const char* what) {
    if ((*e)->ExceptionCheck(e)) {
        pc_log_line("android: %s threw", what);
        (*e)->ExceptionDescribe(e);
        (*e)->ExceptionClear(e);
    }
}

static jmethodID method(JNIEnv* e, const char* name, const char* sig) {
    jmethodID id = (*e)->GetStaticMethodID(e, s_class, name, sig);

    if (id == NULL) {
        check(e, name);
        pc_log_line("android: MeleeNative.%s%s is missing", name, sig);
    }
    return id;
}

static jstring string(JNIEnv* e, const char* text) {
    return (*e)->NewStringUTF(e, text != NULL ? text : "");
}

static jobjectArray strings(JNIEnv* e, const char* const* list, int count) {
    jclass cls = (*e)->FindClass(e, "java/lang/String");
    jobjectArray out = (*e)->NewObjectArray(e, count, cls, NULL);
    int i;

    for (i = 0; i < count; i++) {
        jstring s = string(e, list[i]);
        (*e)->SetObjectArrayElement(e, out, i, s);
        (*e)->DeleteLocalRef(e, s);
    }
    (*e)->DeleteLocalRef(e, cls);
    return out;
}

/* A Kotlin String into a C buffer, cut at cap - 1 bytes. */
static void copy(JNIEnv* e, jstring s, char* out, int cap) {
    const char* chars;

    if (out == NULL || cap <= 0) {
        return;
    }
    out[0] = '\0';
    if (s == NULL) {
        return;
    }
    chars = (*e)->GetStringUTFChars(e, s, NULL);
    if (chars != NULL) {
        snprintf(out, (size_t)cap, "%s", chars);
        (*e)->ReleaseStringUTFChars(e, s, chars);
    }
}

/* ---- the callbacks ------------------------------------------------------ */

static void attach(void* unused) {
    JNIEnv* e = env();
    jmethodID m;

    (void)unused;
    if (e == NULL || (m = method(e, "attach", "()V")) == NULL) {
        return;
    }
    (*e)->CallStaticVoidMethod(e, s_class, m);
    check(e, "attach");
}

static int plan(int visible, const char* title, const char* sub, const char* const* labels,
                const char* const* icons, int count, int cursor) {
    JNIEnv* e = env();
    jmethodID m;
    jobjectArray rows, pics;
    jstring t, u;
    jboolean shown;

    if (e == NULL ||
        (m = method(e, "plan", "(ZLjava/lang/String;Ljava/lang/String;[Ljava/lang/String;[Ljava/lang/String;I)Z")) ==
            NULL) {
        return 0;
    }
    t = string(e, title);
    u = string(e, sub);
    rows = strings(e, labels, count);
    pics = strings(e, icons, icons != NULL ? count : 0);
    shown = (*e)->CallStaticBooleanMethod(e, s_class, m, (jboolean)(visible != 0), t, u, rows, pics, (jint)cursor);
    check(e, "plan");
    (*e)->DeleteLocalRef(e, t);
    (*e)->DeleteLocalRef(e, u);
    (*e)->DeleteLocalRef(e, rows);
    (*e)->DeleteLocalRef(e, pics);
    return shown ? 1 : 0;
}

static void fighters(int mode, int p1, int p2, const char* const* labels, int count) {
    JNIEnv* e = env();
    jmethodID m;
    jobjectArray rows;

    if (e == NULL || (m = method(e, "fighters", "(III[Ljava/lang/String;)V")) == NULL) {
        return;
    }
    rows = strings(e, labels, count);
    (*e)->CallStaticVoidMethod(e, s_class, m, (jint)mode, (jint)p1, (jint)p2, rows);
    check(e, "fighters");
    (*e)->DeleteLocalRef(e, rows);
}

static int link_host(const char* name, int open) {
    JNIEnv* e = env();
    jmethodID m;
    jstring n;
    jboolean ok;

    if (e == NULL || (m = method(e, "linkHost", "(Ljava/lang/String;Z)Z")) == NULL) {
        return 0;
    }
    n = string(e, name);
    ok = (*e)->CallStaticBooleanMethod(e, s_class, m, n, (jboolean)(open != 0));
    check(e, "linkHost");
    (*e)->DeleteLocalRef(e, n);
    return ok ? 1 : 0;
}

static int link_join(const char* room) {
    JNIEnv* e = env();
    jmethodID m;
    jstring r;
    jboolean ok;

    if (e == NULL || (m = method(e, "linkJoin", "(Ljava/lang/String;)Z")) == NULL) {
        return 0;
    }
    r = string(e, room);
    ok = (*e)->CallStaticBooleanMethod(e, s_class, m, r);
    check(e, "linkJoin");
    (*e)->DeleteLocalRef(e, r);
    return ok ? 1 : 0;
}

static void void_call(const char* name) {
    JNIEnv* e = env();
    jmethodID m;

    if (e == NULL || (m = method(e, name, "()V")) == NULL) {
        return;
    }
    (*e)->CallStaticVoidMethod(e, s_class, m);
    check(e, name);
}

static void link_refresh(void) {
    void_call("linkRefresh");
}

static void link_close(void) {
    void_call("linkClose");
}

/* The lobby list, room and name in turn; asked for by count then by index,
 * so the latest list is kept here between the two. */
static PcLinkLobby s_lobbies[16];
static int s_lobby_count;

static int link_lobby_count(void) {
    JNIEnv* e = env();
    jmethodID m;
    jobjectArray list;
    int n, i;

    if (e == NULL || (m = method(e, "linkLobbies", "()[Ljava/lang/String;")) == NULL) {
        return -1;
    }
    list = (jobjectArray)(*e)->CallStaticObjectMethod(e, s_class, m);
    check(e, "linkLobbies");
    if (list == NULL) {
        return -1;
    }
    n = (*e)->GetArrayLength(e, list) / 2;
    s_lobby_count = n < 16 ? n : 16;
    for (i = 0; i < s_lobby_count; i++) {
        jstring room = (jstring)(*e)->GetObjectArrayElement(e, list, i * 2);
        jstring name = (jstring)(*e)->GetObjectArrayElement(e, list, i * 2 + 1);
        copy(e, room, s_lobbies[i].room, sizeof s_lobbies[i].room);
        copy(e, name, s_lobbies[i].name, sizeof s_lobbies[i].name);
        (*e)->DeleteLocalRef(e, room);
        (*e)->DeleteLocalRef(e, name);
    }
    (*e)->DeleteLocalRef(e, list);
    return s_lobby_count;
}

static void link_lobby(int index, char* room, int room_cap, char* name, int name_cap) {
    if (index < 0 || index >= s_lobby_count) {
        return;
    }
    snprintf(room, (size_t)room_cap, "%s", s_lobbies[index].room);
    snprintf(name, (size_t)name_cap, "%s", s_lobbies[index].name);
}

static void string_call(const char* name, char* out, int cap) {
    JNIEnv* e = env();
    jmethodID m;
    jstring s;

    if (out != NULL && cap > 0) {
        out[0] = '\0';
    }
    if (e == NULL || (m = method(e, name, "()Ljava/lang/String;")) == NULL) {
        return;
    }
    s = (jstring)(*e)->CallStaticObjectMethod(e, s_class, m);
    check(e, name);
    copy(e, s, out, cap);
    if (s != NULL) {
        (*e)->DeleteLocalRef(e, s);
    }
}

static void link_room(char* out, int cap) {
    string_call("linkRoom", out, cap);
}

static void link_invite_url(char* out, int cap) {
    string_call("linkInviteUrl", out, cap);
}

static int link_take_invite(char* out, int cap) {
    string_call("linkTakeInvite", out, cap);
    return out != NULL && out[0] != '\0';
}

static int int_call(const char* name, const char* sig) {
    JNIEnv* e = env();
    jmethodID m;
    int value;

    if (e == NULL || (m = method(e, name, sig)) == NULL) {
        return 0;
    }
    value = sig[2] == 'Z' ? (*e)->CallStaticBooleanMethod(e, s_class, m) : (*e)->CallStaticIntMethod(e, s_class, m);
    check(e, name);
    return value;
}

static int link_share_invite(void) {
    return int_call("linkShareInvite", "()Z");
}

static int link_state(void) {
    return int_call("linkState", "()I");
}

static int link_is_host(void) {
    return int_call("linkIsHost", "()Z");
}

static int link_send(const void* msg, int len) {
    JNIEnv* e = env();
    jmethodID m;
    jbyteArray bytes;
    jboolean ok;

    if (e == NULL || (m = method(e, "linkSend", "([B)Z")) == NULL) {
        return 0;
    }
    bytes = (*e)->NewByteArray(e, len);
    (*e)->SetByteArrayRegion(e, bytes, 0, len, (const jbyte*)msg);
    ok = (*e)->CallStaticBooleanMethod(e, s_class, m, bytes);
    check(e, "linkSend");
    (*e)->DeleteLocalRef(e, bytes);
    return ok ? 1 : 0;
}

static int link_recv(void* buf, int cap) {
    JNIEnv* e = env();
    jmethodID m;
    jbyteArray bytes;
    int n;

    if (e == NULL || (m = method(e, "linkRecv", "()[B")) == NULL) {
        return 0;
    }
    bytes = (jbyteArray)(*e)->CallStaticObjectMethod(e, s_class, m);
    check(e, "linkRecv");
    if (bytes == NULL) {
        return 0;
    }
    n = (*e)->GetArrayLength(e, bytes);
    if (n > cap) {
        n = -1;
    } else {
        (*e)->GetByteArrayRegion(e, bytes, 0, n, (jbyte*)buf);
    }
    (*e)->DeleteLocalRef(e, bytes);
    return n;
}

static void render_scale_changed(float scale) {
    JNIEnv* e = env();
    jmethodID m;

    if (e == NULL || (m = method(e, "renderScaleChanged", "(F)V")) == NULL) {
        return;
    }
    (*e)->CallStaticVoidMethod(e, s_class, m, (jfloat)scale);
    check(e, "renderScaleChanged");
}

static void match(int active) {
    JNIEnv* e = env();
    jmethodID m;

    if (e == NULL || (m = method(e, "match", "(Z)V")) == NULL) {
        return;
    }
    (*e)->CallStaticVoidMethod(e, s_class, m, (jboolean)(active != 0));
    check(e, "match");
}

static void status(const char* text, int tone) {
    JNIEnv* e = env();
    jmethodID m;
    jstring t;

    if (e == NULL || (m = method(e, "status", "(Ljava/lang/String;I)V")) == NULL) {
        return;
    }
    t = string(e, text);
    (*e)->CallStaticVoidMethod(e, s_class, m, t, (jint)tone);
    check(e, "status");
    (*e)->DeleteLocalRef(e, t);
}

static const MeleeHostCallbacks s_callbacks = {
    .choose_disc = NULL, /* on the command line (GameActivity.getArguments) */
    .attach = attach,
    .plan = plan,
    .fighters = fighters,
    .link_host = link_host,
    .link_join = link_join,
    .link_refresh = link_refresh,
    .link_lobby_count = link_lobby_count,
    .link_lobby = link_lobby,
    .link_room = link_room,
    .link_invite_url = link_invite_url,
    .link_share_invite = link_share_invite,
    .link_take_invite = link_take_invite,
    .link_state = link_state,
    .link_is_host = link_is_host,
    .link_send = link_send,
    .link_recv = link_recv,
    .link_close = link_close,
    .render_scale_changed = render_scale_changed,
    .match = match,
    .status = status,
};

/* ---- MeleeNative's external functions ------------------------------------ */

#define NATIVE(ret, name) JNIEXPORT ret JNICALL Java_com_benrasmussen_meleetactics_MeleeNative_##name

/* Before SDL starts the game: the callbacks, and the game's start in Melee
 * Tactics' menus at the remembered resolution. */
NATIVE(void, install)(JNIEnv* e, jclass cls, jfloat render_scale) {
    (*e)->GetJavaVM(e, &s_vm);
    if (s_class != NULL) {
        (*e)->DeleteGlobalRef(e, s_class);
    }
    s_class = (jclass)(*e)->NewGlobalRef(e, cls);
    setenv("MELEE_BOOT_SCENE", "tactics", 0);
    MeleeCoreSetStartRenderScale((float)render_scale);
    MeleeCoreSetCallbacks(&s_callbacks);
}

NATIVE(void, setEnv)(JNIEnv* e, jclass cls, jstring name, jstring value) {
    char n[128], v[512];

    (void)cls;
    copy(e, name, n, sizeof n);
    copy(e, value, v, sizeof v);
    setenv(n, v, 1);
}

NATIVE(void, setPad)(JNIEnv* e, jclass cls, jint buttons) {
    (void)e;
    (void)cls;
    MeleeCoreSetPad((uint16_t)buttons);
}

NATIVE(void, planTap)(JNIEnv* e, jclass cls, jint index) {
    (void)e;
    (void)cls;
    MeleeCorePlanTap(index);
}

NATIVE(void, fighterTap)(JNIEnv* e, jclass cls, jint slot, jint kind) {
    (void)e;
    (void)cls;
    MeleeCoreFighterTap(slot, kind);
}

NATIVE(void, menuTap)(JNIEnv* e, jclass cls, jint row) {
    (void)e;
    (void)cls;
    MeleeCoreMenuTap(row);
}

NATIVE(void, setPictureTop)(JNIEnv* e, jclass cls, jfloat fraction) {
    (void)e;
    (void)cls;
    MeleeCoreSetPictureTop(fraction);
}

NATIVE(void, setHudTop)(JNIEnv* e, jclass cls, jfloat fraction) {
    (void)e;
    (void)cls;
    MeleeCoreSetHUDTop(fraction);
}
