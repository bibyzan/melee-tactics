// SPDX-License-Identifier: GPL-3.0-or-later
// Invite links into the app. SDL's scene delegate (SDLUIKitSceneDelegate)
// owns the app's scene and turns any opened URL into a dropped file, which
// Melee Tactics has no use for. This gives SDL a subclass that first offers
// the URL to the app: an invite (meleetactics://join/ROOM, or the lobby
// server's https://.../?join=ROOM as a universal link) goes to the Swift
// link manager as a MeleeTacticsOpenURL notification; anything else goes on
// to SDL as before.
//
// The subclass is made at run time: SDL is built with hidden visibility, so
// its class is not something the app can link against, only look up.
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

NSNotificationName const MeleeTacticsOpenURLNotification = @"MeleeTacticsOpenURL";

static Class s_sdl_delegate;

// An invite for the app, or NO to leave the URL to SDL.
static BOOL offer(NSURL* url) {
    if (url == nil) {
        return NO;
    }
    BOOL invite = [url.scheme isEqualToString:@"meleetactics"];
    if (!invite) {
        for (NSURLQueryItem* item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) {
            invite = invite || [item.name isEqualToString:@"join"];
        }
    }
    if (invite) {
        [[NSNotificationCenter defaultCenter] postNotificationName:MeleeTacticsOpenURLNotification object:url];
    }
    return invite;
}

static void will_connect(id self, SEL _cmd, UIScene* scene, UISceneSession* session,
                         UISceneConnectionOptions* options) {
    for (UIOpenURLContext* context in options.URLContexts) {
        offer(context.URL);
    }
    for (NSUserActivity* activity in options.userActivities) {
        offer(activity.webpageURL);
    }
    struct objc_super super = { self, s_sdl_delegate };
    ((void (*)(struct objc_super*, SEL, UIScene*, UISceneSession*, UISceneConnectionOptions*))objc_msgSendSuper)(
        &super, _cmd, scene, session, options);
}

static void open_urls(id self, SEL _cmd, UIScene* scene, NSSet<UIOpenURLContext*>* contexts) {
    NSMutableSet<UIOpenURLContext*>* rest = [NSMutableSet set];
    for (UIOpenURLContext* context in contexts) {
        if (!offer(context.URL)) {
            [rest addObject:context];
        }
    }
    if (rest.count > 0) {
        struct objc_super super = { self, s_sdl_delegate };
        ((void (*)(struct objc_super*, SEL, UIScene*, NSSet*))objc_msgSendSuper)(&super, _cmd, scene, rest);
    }
}

static void continue_activity(id self, SEL _cmd, UIScene* scene, NSUserActivity* activity) {
    offer(activity.webpageURL);
}

// SDL's delegate is the app's delegate and its scenes' delegate both; the
// scenes it configures must be ours too (Info.plist names the class as well).
static UISceneConfiguration* scene_configuration(id self, SEL _cmd, UIApplication* app, UISceneSession* session,
                                                 UISceneConnectionOptions* options) {
    UISceneConfiguration* config = [[UISceneConfiguration alloc] initWithName:@"Default Configuration"
                                                                  sessionRole:session.role];
    config.delegateClass = [self class];
    return config;
}

static NSString* subclass_name(id self, SEL _cmd) {
    return @"MeleeTacticsSceneDelegate";
}

__attribute__((constructor)) static void install(void) {
    s_sdl_delegate = NSClassFromString(@"SDLUIKitSceneDelegate");
    if (s_sdl_delegate == nil) {
        NSLog(@"MeleeTactics: SDLUIKitSceneDelegate not found; invite links will not open the app");
        return;
    }
    Class sub = objc_allocateClassPair(s_sdl_delegate, "MeleeTacticsSceneDelegate", 0);
    class_addMethod(sub, @selector(scene:willConnectToSession:options:), (IMP)will_connect, "v@:@@@");
    class_addMethod(sub, @selector(scene:openURLContexts:), (IMP)open_urls, "v@:@@");
    class_addMethod(sub, @selector(scene:continueUserActivity:), (IMP)continue_activity, "v@:@@");
    class_addMethod(sub, @selector(application:configurationForConnectingSceneSession:options:),
                    (IMP)scene_configuration, "@@:@@@");
    objc_registerClassPair(sub);
    // SDL_RunApp asks the class for the delegate's name; answer with ours.
    Method name = class_getClassMethod(s_sdl_delegate, @selector(getSceneDelegateClassName));
    if (name != NULL) {
        method_setImplementation(name, (IMP)subclass_name);
    }
}
