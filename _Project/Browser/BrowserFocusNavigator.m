#import "BrowserFocusNavigator.h"
#import "BrowserWebView.h"

static NSString *BrowserFocusDirectionName(UIPressType direction) {
    switch (direction) {
        case UIPressTypeUpArrow: return @"up";
        case UIPressTypeDownArrow: return @"down";
        case UIPressTypeLeftArrow: return @"left";
        case UIPressTypeRightArrow: return @"right";
        default: return nil;
    }
}

@implementation BrowserFocusNavigator

+ (NSString *)engineScriptSource {
    static NSString *source;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURL *URL = [NSBundle.mainBundle URLForResource:@"focus-engine" withExtension:@"js" subdirectory:@"FocusEngine"];
        source = URL != nil ? [NSString stringWithContentsOfURL:URL encoding:NSUTF8StringEncoding error:NULL] : nil;
        if (source == nil) {
            NSLog(@"[Focus] focus-engine.js missing from the bundle");
        }
    });
    return source;
}

// Calls window.__casiopeaFocus.<call>; "missing" when the engine isn't in the page
// (about:blank, error pages).
- (void)run:(NSString *)call webView:(BrowserWebView *)webView completion:(void (^)(NSString *result))completion {
    if (webView == nil) {
        completion(@"missing");
        return;
    }
    NSString *script = [NSString stringWithFormat:@"window.__casiopeaFocus ? String(window.__casiopeaFocus.%@) : 'missing'", call];
    [webView evaluateJavaScriptString:script completion:^(NSString *result) {
        completion(result ?: @"missing");
    }];
}

- (void)moveInDirection:(UIPressType)direction
                webView:(BrowserWebView *)webView
           mediaPlaying:(BOOL)mediaPlaying
             completion:(void (^)(BrowserFocusMoveResult))completion {
    NSString *name = BrowserFocusDirectionName(direction);
    if (name == nil) {
        completion(BrowserFocusMoveResultEdge);
        return;
    }
    NSString *call = [NSString stringWithFormat:@"move('%@'%@)", name, mediaPlaying ? @", 'media'" : @""];
    [self run:call webView:webView completion:^(NSString *result) {
        if ([result isEqualToString:@"moved"] || [result isEqualToString:@"seeked"]) {
            completion(BrowserFocusMoveResultMoved);
        } else if ([result isEqualToString:@"scrolled"]) {
            completion(BrowserFocusMoveResultScrolled);
        } else if ([result isEqualToString:@"edge"]) {
            completion(BrowserFocusMoveResultEdge);
        } else if ([result isEqualToString:@"seek"]) {
            completion(BrowserFocusMoveResultSkipVideo);
        } else {
            completion(BrowserFocusMoveResultEmpty);
        }
    }];
}

- (void)ensureFocusInWebView:(BrowserWebView *)webView {
    [self run:@"ensure()" webView:webView completion:^(__unused NSString *result) {}];
}

- (void)activationPointInWebView:(BrowserWebView *)webView
                      completion:(void (^)(BOOL, CGPoint))completion {
    [self run:@"activate()" webView:webView completion:^(NSString *result) {
        NSArray<NSString *> *parts = [result componentsSeparatedByString:@","];
        if (parts.count != 2) {
            completion(NO, CGPointZero);
            return;
        }
        completion(YES, CGPointMake(parts[0].doubleValue, parts[1].doubleValue));
    }];
}

- (void)dismissOverlayInWebView:(BrowserWebView *)webView completion:(void (^)(BOOL))completion {
    [self run:@"back()" webView:webView completion:^(NSString *result) {
        completion([result isEqualToString:@"dismissed"]);
    }];
}

- (void)togglePlaybackInWebView:(BrowserWebView *)webView completion:(void (^)(BOOL))completion {
    [self run:@"playPause()" webView:webView completion:^(NSString *result) {
        completion([@[@"playing", @"paused", @"relayed"] containsObject:result]);
    }];
}

- (void)focusedLinkInWebView:(BrowserWebView *)webView completion:(void (^)(NSString *))completion {
    [self run:@"focusedLink()" webView:webView completion:^(NSString *result) {
        completion(result.length > 0 && ![result isEqualToString:@"missing"] ? result : nil);
    }];
}

- (void)clearInWebView:(BrowserWebView *)webView {
    [self run:@"clear()" webView:webView completion:^(__unused NSString *result) {}];
}

@end
