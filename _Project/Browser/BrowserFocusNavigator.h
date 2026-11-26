#import <UIKit/UIKit.h>

@class BrowserWebView;

NS_ASSUME_NONNULL_BEGIN

// Result of a focus move: focus moved, the page scrolled instead (no target that
// way yet), nothing further that way, the page has nothing focusable, or (media
// moves) the app should skip the playing video.
typedef NS_ENUM(NSInteger, BrowserFocusMoveResult) {
    BrowserFocusMoveResultMoved,
    BrowserFocusMoveResultScrolled,
    BrowserFocusMoveResultEdge,
    BrowserFocusMoveResultEmpty,
    BrowserFocusMoveResultSkipVideo,
};

// Bridge to FocusEngine/focus-engine.js (window.__casiopeaFocus) in the page's
// top frame. Every call is asynchronous; completions run on the main queue.
@interface BrowserFocusNavigator : NSObject

// Source of the engine, installed into every web view as a user script.
+ (nullable NSString *)engineScriptSource;

// mediaPlaying: the page's video is playing, so Left/Right skip it unless one of
// the player's menus is open (the engine decides; it may skip the video itself).
- (void)moveInDirection:(UIPressType)direction
                webView:(BrowserWebView *)webView
           mediaPlaying:(BOOL)mediaPlaying
             completion:(void (^)(BrowserFocusMoveResult result))completion;
// Focuses something when nothing is focused yet; restores the visuals otherwise.
- (void)ensureFocusInWebView:(BrowserWebView *)webView;
// Viewport (DOM) point to click for the focused element. found == NO when the
// engine handled Select itself (it focused something, entered an iframe, or
// clicked inside the iframe focus is in).
- (void)activationPointInWebView:(BrowserWebView *)webView
                      completion:(void (^)(BOOL found, CGPoint point))completion;
// Closes the page's open overlay/dialog, if any.
- (void)dismissOverlayInWebView:(BrowserWebView *)webView completion:(void (^)(BOOL dismissed))completion;
// Toggles the page's playing (or largest) video, or relays to player iframes;
// handled == NO when the page has neither.
- (void)togglePlaybackInWebView:(BrowserWebView *)webView completion:(void (^)(BOOL handled))completion;
- (void)focusedLinkInWebView:(BrowserWebView *)webView completion:(void (^)(NSString * _Nullable URLString))completion;
// Hides the focus visuals (cursor mode took over).
- (void)clearInWebView:(BrowserWebView *)webView;

@end

NS_ASSUME_NONNULL_END
