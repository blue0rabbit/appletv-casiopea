#import "BrowserRemoteInputController.h"
#import "BrowserPreferencesStore.h"

static UIImage *BrowserDefaultCursor(void) {
    static UIImage *image;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        image = [UIImage imageNamed:@"Cursor"];
    });
    return image;
}

static UIImage *BrowserPointerCursor(void) {
    static UIImage *image;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        image = [UIImage imageNamed:@"Pointer"];
    });
    return image;
}

// The hand's fingertip sits ~14pt right of its bitmap's top-left corner, while
// the arrow's tip is at the corner. When swapping images the view is shifted by
// this amount so the visual hotspot stays anchored; cursorAimPoint compensates.
static CGFloat const kBrowserPointerHotspotOffsetX = 14.0;

// Focus mode: touch-surface travel (in root view points) that counts as one
// swipe step, and how long Select must be held to open the context menu.
static CGFloat const kBrowserFocusSwipeStep = 220.0;
static NSTimeInterval const kBrowserSelectLongPressDuration = 0.6;

static NSString *BrowserPressTypeString(UIPressType type) {
    switch (type) {
        case UIPressTypeMenu: return @"Menu";
        case UIPressTypePlayPause: return @"PlayPause";
        case UIPressTypeSelect: return @"Select";
        case UIPressTypeUpArrow: return @"Up";
        case UIPressTypeDownArrow: return @"Down";
        case UIPressTypeLeftArrow: return @"Left";
        case UIPressTypeRightArrow: return @"Right";
        default: return [NSString stringWithFormat:@"Type-%ld", (long)type];
    }
}

static NSString *BrowserPressPhaseString(UIPressPhase phase) {
    switch (phase) {
        case UIPressPhaseBegan: return @"Began";
        case UIPressPhaseChanged: return @"Changed";
        case UIPressPhaseStationary: return @"Stationary";
        case UIPressPhaseEnded: return @"Ended";
        case UIPressPhaseCancelled: return @"Cancelled";
        default: return [NSString stringWithFormat:@"Phase-%ld", (long)phase];
    }
}

@interface BrowserRemoteInputController ()

@property (nonatomic, weak) id<BrowserRemoteInputControllerHost> host;
@property (nonatomic, weak) UIView *rootView;
@property (nonatomic, readwrite) UIImageView *cursorView;
@property (nonatomic, readwrite) UITapGestureRecognizer *playPauseDoubleTapRecognizer;
@property (nonatomic, readwrite, getter=isCursorModeEnabled) BOOL cursorModeEnabled;
@property (nonatomic) CGPoint lastTouchLocation;
@property (nonatomic) CFTimeInterval lastDirectSelectPressTimestamp;
@property (nonatomic) CFTimeInterval lastSelectPressTimestamp;
@property (nonatomic) BOOL awaitingSecondSelectPress;
@property (nonatomic) BOOL cursorShowingPointer;
// Set when a held Select opened the context menu: its release must not click.
@property (nonatomic) BOOL selectLongPressFired;
// Arrow buttons: single press scrolls the page, double press triggers shortcuts
// (up=tabs, left=history, down=favorites, right=new tab).
@property (nonatomic) UIPressType lastArrowPressType;
@property (nonatomic) CFTimeInterval lastArrowPressTimestamp;

// Click stabilization: pressing the clickpad wiggles the finger on the touch
// surface, dragging the cursor right before the (deferred) click lands. Freeze
// the cursor from press-began until the click resolves.
@property (nonatomic) BOOL cursorFrozenForClick;
@property (nonatomic) CFTimeInterval cursorFreezeTimestamp;
@property (nonatomic) BOOL hoverQueryInFlight;
@property (nonatomic) BOOL hoverQueryPending;

@end

@implementation BrowserRemoteInputController

- (instancetype)initWithHost:(id<BrowserRemoteInputControllerHost>)host
                    rootView:(UIView *)rootView {
    self = [super init];
    if (self) {
        _host = host;
        _rootView = rootView;
        _lastTouchLocation = CGPointMake(-1, -1);
        _cursorModeEnabled = NO;

        _cursorView = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 64, 64)];
        _cursorView.center = CGPointMake(CGRectGetMidX([UIScreen mainScreen].bounds), CGRectGetMidY([UIScreen mainScreen].bounds));
        _cursorView.image = BrowserDefaultCursor();

        _playPauseDoubleTapRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handlePlayPauseDoubleTap:)];
        _playPauseDoubleTapRecognizer.numberOfTapsRequired = 2;
        _playPauseDoubleTapRecognizer.allowedPressTypes = @[@(UIPressTypePlayPause)];
        [rootView addGestureRecognizer:_playPauseDoubleTapRecognizer];
    }
    return self;
}

- (void)setCursorModeEnabled:(BOOL)cursorModeEnabled {
    BOOL wasCursorModeEnabled = self.cursorModeEnabled;
    _cursorModeEnabled = cursorModeEnabled;
    self.lastTouchLocation = CGPointMake(-1, -1);
    [self refreshInteractionState];
    if (!wasCursorModeEnabled && cursorModeEnabled) {
        [self.host browserRemoteInputControllerPersistSession];
    }
    if (wasCursorModeEnabled != cursorModeEnabled) {
        [self.host browserRemoteInputControllerCursorModeDidChange];
    }
}

- (void)refreshInteractionState {
    // The web view never takes input directly: cursor mode clicks through the DOM
    // and focus mode drives the page's focus engine, both from these handlers.
    UIScrollView *scrollView = [self.host browserRemoteInputControllerActiveScrollView];
    BOOL topBarFocusActive = [self.host browserRemoteInputControllerTopBarFocusActive];
    scrollView.scrollEnabled = NO;
    [self.host browserRemoteInputControllerSetWebInteractionEnabled:NO];
    self.cursorView.hidden = !self.cursorModeEnabled ||
        [self.host browserRemoteInputControllerTabOverviewVisible] ||
        topBarFocusActive;
}

- (BOOL)applyManualScrollDelta:(CGPoint)delta {
    return [self applyManualScrollDelta:delta animated:NO];
}

- (BOOL)applyManualScrollDelta:(CGPoint)delta animated:(BOOL)animated {
    UIScrollView *scrollView = [self.host browserRemoteInputControllerActiveScrollView];
    if (scrollView == nil) {
        return NO;
    }

    CGPoint contentOffset = scrollView.contentOffset;
    CGFloat maxOffsetX = MAX(0.0, scrollView.contentSize.width - CGRectGetWidth(scrollView.bounds));
    CGFloat maxOffsetY = MAX(0.0, scrollView.contentSize.height - CGRectGetHeight(scrollView.bounds));
    CGFloat nextOffsetX = MIN(MAX(contentOffset.x + delta.x, 0.0), maxOffsetX);
    CGFloat nextOffsetY = MIN(MAX(contentOffset.y + delta.y, 0.0), maxOffsetY);
    CGPoint nextOffset = CGPointMake(nextOffsetX, nextOffsetY);
    [scrollView setContentOffset:nextOffset animated:animated];
    return !CGPointEqualToPoint(contentOffset, nextOffset);
}

- (void)handleGlobalSelectPressEndedNotification {
    if ([self.host browserRemoteInputControllerPresentedViewController] != nil) {
        return;
    }

    if ([self.host browserRemoteInputControllerTopBarFocusActive]) {
        return;
    }

    if ((CACurrentMediaTime() - self.lastDirectSelectPressTimestamp) < 0.15) {
        return;
    }

    if (!self.cursorModeEnabled) {
        [self.host browserRemoteInputControllerActivateFocus];
        return;
    }
    [self handleSelectPressEnded];
}

- (void)handleDeferredSelectPressAction {
    if (!self.awaitingSecondSelectPress) {
        return;
    }

    self.awaitingSecondSelectPress = NO;
    // The click resolves right below, at the frozen (aimed) position.
    self.cursorFrozenForClick = NO;
    self.lastTouchLocation = CGPointMake(-1, -1);

    if ([self.host browserRemoteInputControllerPresentedViewController] != nil) {
        return;
    }

    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        [self.host browserRemoteInputControllerHandleTabOverviewSelectionAtPoint:[self cursorAimPoint]];
        return;
    }

    [self.host browserRemoteInputControllerHandlePrimaryAction];
}

- (void)handleSelectPressEnded {
    CFTimeInterval now = CACurrentMediaTime();
    if (self.awaitingSecondSelectPress && (now - self.lastSelectPressTimestamp) < 0.35) {
        self.awaitingSecondSelectPress = NO;
        self.lastSelectPressTimestamp = now;
        self.cursorFrozenForClick = NO;
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(handleDeferredSelectPressAction) object:nil];
        if (![self.host browserRemoteInputControllerTabOverviewVisible]) {
            // Double-tap on a video fullscreens it; elsewhere it switches to focus mode.
            __weak typeof(self) weakSelf = self;
            [self.host browserRemoteInputControllerFullscreenVideoAtCursorWithCompletion:^(BOOL found) {
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (strongSelf == nil || found) {
                    return;
                }
                [strongSelf setCursorModeEnabled:!strongSelf.cursorModeEnabled];
            }];
        }
        return;
    }

    self.awaitingSecondSelectPress = YES;
    self.lastSelectPressTimestamp = now;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(handleDeferredSelectPressAction) object:nil];
    [self performSelector:@selector(handleDeferredSelectPressAction) withObject:nil afterDelay:0.3];
}

- (void)handlePlayPauseDoubleTap:(UITapGestureRecognizer *)sender {
    if (sender.state != UIGestureRecognizerStateEnded) {
        return;
    }
    if ([self.host browserRemoteInputControllerTopBarFocusActive]) {
        return;
    }
    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        [self.host browserRemoteInputControllerDismissTabOverview];
        return;
    }
    [self.host browserRemoteInputControllerHandleAdvancedMenuPress];
}

- (void)handlePressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    UIPress *press = presses.anyObject;
    if (press != nil && (press.type == UIPressTypeMenu || press.type == UIPressTypePlayPause || press.type == UIPressTypeSelect)) {
        NSLog(@"[InputTrace][Root] pressesBegan type=%@ phase=%@ presented=%@",
              BrowserPressTypeString(press.type),
              BrowserPressPhaseString(press.phase),
              [self.host browserRemoteInputControllerPresentedViewController] == nil ? @"(nil)" : NSStringFromClass([[self.host browserRemoteInputControllerPresentedViewController] class]));
    }
    if (press != nil && press.type == UIPressTypeSelect &&
        [self.host browserRemoteInputControllerPresentedViewController] == nil &&
        ![self.host browserRemoteInputControllerTopBarFocusActive] &&
        ![self.host browserRemoteInputControllerTabOverviewVisible]) {
        self.selectLongPressFired = NO;
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(handleSelectLongPress) object:nil];
        [self performSelector:@selector(handleSelectLongPress) withObject:nil afterDelay:kBrowserSelectLongPressDuration];
    }
    if (press != nil && press.type == UIPressTypeSelect &&
        self.cursorModeEnabled &&
        [self.host browserRemoteInputControllerPresentedViewController] == nil &&
        ![self.host browserRemoteInputControllerTopBarFocusActive]) {
        // Anchor the cursor where the user aimed: the physical click is about to
        // drag the finger across the touch surface.
        self.cursorFrozenForClick = YES;
        self.cursorFreezeTimestamp = CACurrentMediaTime();
        NSLog(@"[InputTrace][Root] cursor frozen for click");
    }
    (void)event;
}

- (void)handleSelectLongPress {
    if ([self.host browserRemoteInputControllerPresentedViewController] != nil ||
        [self.host browserRemoteInputControllerTopBarFocusActive]) {
        return;
    }
    self.selectLongPressFired = YES;
    self.cursorFrozenForClick = NO;
    [self.host browserRemoteInputControllerShowContextMenu];
}

- (BOOL)handlePressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    (void)event;
    UIPress *press = presses.anyObject;
    if (press == nil) {
        return NO;
    }

    if (press.type == UIPressTypeSelect) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(handleSelectLongPress) object:nil];
        if (self.selectLongPressFired) {
            // The hold already opened the context menu; the release must not click.
            self.selectLongPressFired = NO;
            self.lastDirectSelectPressTimestamp = CACurrentMediaTime();
            return YES;
        }
    }

    if (press.type == UIPressTypeMenu || press.type == UIPressTypePlayPause || press.type == UIPressTypeSelect) {
        NSLog(@"[InputTrace][Root] pressesEnded type=%@ phase=%@ presented=%@ tabOverview=%@",
              BrowserPressTypeString(press.type),
              BrowserPressPhaseString(press.phase),
              [self.host browserRemoteInputControllerPresentedViewController] == nil ? @"(nil)" : NSStringFromClass([[self.host browserRemoteInputControllerPresentedViewController] class]),
              [self.host browserRemoteInputControllerTabOverviewVisible] ? @"YES" : @"NO");
    }

    if ([self.host browserRemoteInputControllerTopBarFocusActive]) {
        if (press.type == UIPressTypeMenu || press.type == UIPressTypeDownArrow) {
            [self.host browserRemoteInputControllerDeactivateTopBarFocus];
            return YES;
        }
        if (press.type == UIPressTypePlayPause) {
            return YES;
        }
        if (press.type == UIPressTypeSelect ||
            press.type == UIPressTypeLeftArrow ||
            press.type == UIPressTypeRightArrow ||
            press.type == UIPressTypeUpArrow) {
            return NO;
        }
    }

    UIViewController *presentedViewController = [self.host browserRemoteInputControllerPresentedViewController];
    if (presentedViewController != nil && ![presentedViewController isKindOfClass:[UIAlertController class]]) {
        if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
            if (press.type == UIPressTypeMenu) {
                [self.host browserRemoteInputControllerDismissTabOverview];
                return YES;
            }
            if (press.type == UIPressTypePlayPause) {
                [self.host browserRemoteInputControllerHandleTabOverviewAlternateAction];
                return YES;
            }
            return NO;
        }
        if (press.type == UIPressTypeMenu) {
            [presentedViewController dismissViewControllerAnimated:YES completion:nil];
            return YES;
        }
        return YES;
    }

    // Focus mode: Select clicks the focused element right away (no double-press
    // wait). A modal or the tab overview, which also turn cursor mode off, are
    // handled above so they're excluded here.
    if (press.type == UIPressTypeSelect &&
        presentedViewController == nil &&
        !self.cursorModeEnabled &&
        ![self.host browserRemoteInputControllerTabOverviewVisible]) {
        // Stamp the timestamp so the global select notification's dedup window
        // suppresses the duplicate handling (which would click twice).
        self.lastDirectSelectPressTimestamp = CACurrentMediaTime();
        [self.host browserRemoteInputControllerActivateFocus];
        return YES;
    }

    if (press.type == UIPressTypeSelect) {
        self.lastDirectSelectPressTimestamp = CACurrentMediaTime();
        [self handleSelectPressEnded];
        return YES;
    }

    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        if (press.type == UIPressTypeMenu || press.type == UIPressTypePlayPause) {
            [self.host browserRemoteInputControllerDismissTabOverview];
            return YES;
        }
        if (press.type == UIPressTypeSelect) {
            [self.host browserRemoteInputControllerHandleTabOverviewSelectionAtPoint:[self cursorAimPoint]];
            return YES;
        }
    }

    BOOL isArrowPress = (press.type == UIPressTypeUpArrow || press.type == UIPressTypeDownArrow ||
                         press.type == UIPressTypeLeftArrow || press.type == UIPressTypeRightArrow);
    // No scroll/shortcuts with ANY modal up (incl. alerts like Favorites/History,
    // which the earlier presented-VC block deliberately lets through): the arrows
    // must keep driving focus inside the modal.
    if (isArrowPress && presentedViewController == nil &&
        ![self.host browserRemoteInputControllerTabOverviewVisible] &&
        !self.cursorModeEnabled) {
        [self moveFocus:press.type];
        return YES;
    }
    if (isArrowPress && presentedViewController == nil &&
        ![self.host browserRemoteInputControllerTabOverviewVisible]) {
        CFTimeInterval now = CACurrentMediaTime();
        BOOL shortcutsEnabled = [[BrowserPreferencesStore new] arrowDoubleTapShortcutsEnabled];
        BOOL isDoublePress = shortcutsEnabled &&
                             (self.lastArrowPressType == press.type) &&
                             ((now - self.lastArrowPressTimestamp) <= 0.45);
        self.lastArrowPressType = press.type;
        self.lastArrowPressTimestamp = now;

        if (isDoublePress) {
            self.lastArrowPressType = (UIPressType)-1;
            self.lastArrowPressTimestamp = 0;
            // Cancel a pending single-Up top-bar focus so double-Up opens Tabs.
            [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(activateTopBarFocusDeferred) object:nil];
            switch (press.type) {
                case UIPressTypeUpArrow:
                    [self.host browserRemoteInputControllerShowTabOverview];
                    break;
                case UIPressTypeLeftArrow:
                    [self.host browserRemoteInputControllerShowHistory];
                    break;
                case UIPressTypeDownArrow:
                    [self.host browserRemoteInputControllerShowFavorites];
                    break;
                case UIPressTypeRightArrow:
                    [self.host browserRemoteInputControllerOpenNewTab];
                    break;
                default:
                    break;
            }
            return YES;
        }

        // Single press: scroll the page by half a viewport.
        UIScrollView *scrollView = [self.host browserRemoteInputControllerActiveScrollView];
        CGFloat verticalStep = scrollView != nil ? CGRectGetHeight(scrollView.bounds) * 0.5 : 400.0;
        CGFloat horizontalStep = scrollView != nil ? CGRectGetWidth(scrollView.bounds) * 0.5 : 400.0;
        switch (press.type) {
            case UIPressTypeUpArrow: {
                BOOL atTop = scrollView == nil || scrollView.contentOffset.y <= 0.0;
                if (atTop && [self.host browserRemoteInputControllerCanActivateTopBarFocus]) {
                    if (shortcutsEnabled) {
                        // Defer focusing the top bar so a quick second Up can be
                        // detected as the double-press shortcut (Tabs) instead of
                        // the first Up stealing focus into the toolbar.
                        [self performSelector:@selector(activateTopBarFocusDeferred)
                                   withObject:nil
                                   afterDelay:0.45];
                    } else {
                        [self.host browserRemoteInputControllerActivateTopBarFocus];
                    }
                } else {
                    [self applyManualScrollDelta:CGPointMake(0.0, -verticalStep) animated:YES];
                }
                break;
            }
            case UIPressTypeDownArrow:
                [self applyManualScrollDelta:CGPointMake(0.0, verticalStep) animated:YES];
                break;
            case UIPressTypeLeftArrow:
                [self applyManualScrollDelta:CGPointMake(-horizontalStep, 0.0) animated:YES];
                break;
            case UIPressTypeRightArrow:
                [self applyManualScrollDelta:CGPointMake(horizontalStep, 0.0) animated:YES];
                break;
            default:
                break;
        }
        return YES;
    }

    if (press.type == UIPressTypeMenu) {
        [self.host browserRemoteInputControllerHandleMenuPress];
        return YES;
    }
    if (press.type == UIPressTypePlayPause) {
        [self.host browserRemoteInputControllerHandlePlayPausePress];
        return YES;
    }
    return NO;
}

- (void)activateTopBarFocusDeferred {
    [self.host browserRemoteInputControllerActivateTopBarFocus];
}

// Up past the top of the page reaches the browser's top bar, like a tvOS tab bar.
- (void)moveFocus:(UIPressType)direction {
    __weak typeof(self) weakSelf = self;
    [self.host browserRemoteInputControllerMoveFocus:direction completion:^(BrowserFocusMoveResult result) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf.cursorModeEnabled) {
            return;
        }
        if (result == BrowserFocusMoveResultEdge && direction == UIPressTypeUpArrow &&
            [strongSelf.host browserRemoteInputControllerCanActivateTopBarFocus]) {
            [strongSelf.host browserRemoteInputControllerActivateTopBarFocus];
        } else if (result == BrowserFocusMoveResultEmpty) {
            [strongSelf.host browserRemoteInputControllerFocusUnavailable];
        }
    }];
}

// Focus mode: every kBrowserFocusSwipeStep of travel along the dominant axis is
// one move, so a long swipe walks several items.
- (void)handleFocusSwipeToLocation:(CGPoint)location {
    if (self.lastTouchLocation.x == -1 && self.lastTouchLocation.y == -1) {
        self.lastTouchLocation = location;
        return;
    }
    CGFloat dx = location.x - self.lastTouchLocation.x;
    CGFloat dy = location.y - self.lastTouchLocation.y;
    if (MAX(fabs(dx), fabs(dy)) < kBrowserFocusSwipeStep) {
        return;
    }
    self.lastTouchLocation = location;
    UIPressType direction = fabs(dx) > fabs(dy)
        ? (dx > 0 ? UIPressTypeRightArrow : UIPressTypeLeftArrow)
        : (dy > 0 ? UIPressTypeDownArrow : UIPressTypeUpArrow);
    [self moveFocus:direction];
}

- (BOOL)handleTouchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)touches;
    (void)event;
    if ([self.host browserRemoteInputControllerTopBarFocusActive]) {
        return NO;
    }
    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        return NO;
    }
    if ([self.host browserRemoteInputControllerPresentedViewController] != nil && !self.cursorModeEnabled) {
        return NO;
    }
    self.lastTouchLocation = CGPointMake(-1, -1);
    return YES;
}

- (BOOL)handleTouchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    if ([self.host browserRemoteInputControllerTopBarFocusActive]) {
        return NO;
    }
    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        return NO;
    }
    if (!self.cursorModeEnabled) {
        if ([self.host browserRemoteInputControllerPresentedViewController] != nil) {
            return NO;
        }
        UITouch *touch = touches.anyObject;
        if (touch != nil) {
            [self handleFocusSwipeToLocation:[touch locationInView:self.rootView]];
        }
        return YES;
    }

    for (UITouch *touch in touches) {
        UIScrollView *activeScrollView = [self.host browserRemoteInputControllerActiveScrollView];
        UIView *targetView = activeScrollView ?: self.rootView;
        CGPoint location = [touch locationInView:targetView];

        if (self.cursorFrozenForClick &&
            (CACurrentMediaTime() - self.cursorFreezeTimestamp) > 1.2) {
            // Safety: never leave the cursor frozen if the click never resolved.
            self.cursorFrozenForClick = NO;
        }
        if (self.cursorFrozenForClick) {
            // Swallow the click-induced wiggle; keep the baseline current so the
            // cursor doesn't jump when it unfreezes.
            self.lastTouchLocation = location;
            break;
        }

        if (self.lastTouchLocation.x == -1 && self.lastTouchLocation.y == -1) {
            self.lastTouchLocation = location;
        } else {
            [self moveCursorByDelta:CGPointMake(location.x - self.lastTouchLocation.x,
                                                location.y - self.lastTouchLocation.y)];
            self.lastTouchLocation = location;
        }

        if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
            [self updateCursorPointerState:[self.host browserRemoteInputControllerTabOverviewContainsPoint:[self cursorAimPoint]]];
            break;
        }
        if (self.cursorModeEnabled) {
            [self requestHoverStateUpdate];
        }
        break;
    }

    return YES;
}

// Hover is resolved asynchronously: a synchronous JS eval here pumps a nested run loop
// inside touch delivery, and UIKit traps when the next event re-enters sendEvent:.
// Only one query runs at a time; moves during it coalesce into a single follow-up
// at the latest cursor position.
- (void)requestHoverStateUpdate {
    if (self.hoverQueryInFlight) {
        self.hoverQueryPending = YES;
        return;
    }
    self.hoverQueryInFlight = YES;
    __weak typeof(self) weakSelf = self;
    [self.host browserRemoteInputControllerHoverStateAtCursorPoint:[self cursorAimPoint] completion:^(NSString *containsLink) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        strongSelf.hoverQueryInFlight = NO;
        if (strongSelf.hoverQueryPending) {
            strongSelf.hoverQueryPending = NO;
            [strongSelf requestHoverStateUpdate];
            return;
        }
        if (!strongSelf.cursorModeEnabled) {
            return;
        }
        if ([containsLink isEqualToString:@"true"]) {
            [strongSelf updateCursorPointerState:YES];
        } else if ([containsLink isEqualToString:@"false"]) {
            [strongSelf updateCursorPointerState:NO];
        }
        // Respuesta vacía/ambigua del WebView: conservar el cursor actual para evitar el parpadeo.
    }];
}

- (void)handleTouchesEnded {
    self.lastTouchLocation = CGPointMake(-1, -1);
}

- (void)updateCursorPointerState:(BOOL)showingPointer {
    if (self.cursorShowingPointer == showingPointer && self.cursorView.image != nil) {
        return;
    }
    BOOL stateChanged = (self.cursorShowingPointer != showingPointer);
    self.cursorShowingPointer = showingPointer;
    self.cursorView.image = showingPointer ? BrowserPointerCursor() : BrowserDefaultCursor();
    if (stateChanged) {
        // Shift the view so the fingertip lands exactly where the arrow tip was
        // (and vice versa): the swap doesn't visually move the aim point.
        CGRect frame = self.cursorView.frame;
        frame.origin.x += showingPointer ? -kBrowserPointerHotspotOffsetX : kBrowserPointerHotspotOffsetX;
        self.cursorView.frame = frame;
    }
}

// Moves the cursor, keeping its origin inside the 1920x1080 screen.
- (void)moveCursorByDelta:(CGPoint)delta {
    CGRect rect = self.cursorView.frame;
    rect.origin.x = MAX(0.0, MIN(1920.0, rect.origin.x + delta.x));
    rect.origin.y = MAX(0.0, MIN(1080.0, rect.origin.y + delta.y));
    self.cursorView.frame = rect;
}

#pragma mark - Casiopea Remote trackpad

// Same gates as the Siri Remote: nothing reaches the page while the top bar has focus,
// the tab overview is up, or something (keyboard, alert, menu) is presented over it.
- (BOOL)remoteCursorInputBlocked {
    return [self.host browserRemoteInputControllerTopBarFocusActive] ||
        [self.host browserRemoteInputControllerTabOverviewVisible] ||
        [self.host browserRemoteInputControllerPresentedViewController] != nil;
}

- (void)ensureCursorModeForRemote {
    if (!self.cursorModeEnabled) {
        [self setCursorModeEnabled:YES];
    }
}

- (void)remoteMoveCursorBy:(CGPoint)delta {
    if ([self remoteCursorInputBlocked]) {
        return;
    }
    [self ensureCursorModeForRemote];
    [self moveCursorByDelta:delta];
    [self requestHoverStateUpdate];
}

- (void)remoteScrollBy:(CGPoint)delta {
    if ([self remoteCursorInputBlocked]) {
        return;
    }
    [self applyManualScrollDelta:delta];
}

- (void)remoteClick {
    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        [self.host browserRemoteInputControllerHandleTabOverviewSelectionAtPoint:[self cursorAimPoint]];
        return;
    }
    if ([self remoteCursorInputBlocked]) {
        return;
    }
    [self ensureCursorModeForRemote];
    // The panel already told click from double click: act now, without the 0.3 s wait.
    [self.host browserRemoteInputControllerHandlePrimaryAction];
}

- (void)remoteDoubleClick {
    if ([self remoteCursorInputBlocked]) {
        return;
    }
    [self ensureCursorModeForRemote];
    [self.host browserRemoteInputControllerFullscreenVideoAtCursorWithCompletion:^(__unused BOOL found) {}];
}

- (CGPoint)cursorAimPoint {
    // The logical aim point (arrow tip / hand fingertip), independent of which
    // image is showing. Use this instead of cursorView.frame.origin.
    CGPoint aimPoint = self.cursorView.frame.origin;
    if (self.cursorShowingPointer) {
        aimPoint.x += kBrowserPointerHotspotOffsetX;
    }
    return aimPoint;
}

@end
