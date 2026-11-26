// Casiopea focus engine: tvOS-style spatial navigation for web pages.
// Injected into every frame as a user script. The app drives the top frame's
// window.__casiopeaFocus; focus can enter an iframe (a site's video player),
// whose own engine instance then takes commands relayed by postMessage.
// The pure geometry in `core` is also loaded by Node for Tests/focus-engine.test.js.
(function (root) {
  'use strict';

  // ---- Pure geometry (no DOM) ----

  var DIRECTIONS = { up: 1, down: 1, left: 1, right: 1 };

  function centerX(r) { return r.left + r.width / 2; }
  function centerY(r) { return r.top + r.height / 2; }

  function isVertical(dir) { return dir === 'up' || dir === 'down'; }

  // Overlap length of [a1, a2] and [b1, b2].
  function overlap(a1, a2, b1, b2) {
    return Math.max(0, Math.min(a2, b2) - Math.max(a1, b1));
  }

  // Two rects sit in the same row when they share at least half of the shorter height.
  function sameRow(a, b) {
    return overlap(a.top, a.bottom, b.top, b.bottom) >= Math.min(a.height, b.height) * 0.5;
  }

  function contains(outer, inner) {
    return outer.left <= inner.left && outer.right >= inner.right &&
      outer.top <= inner.top && outer.bottom >= inner.bottom;
  }

  // Is `to` ahead of `from` in `dir`? Center beyond the center, and the leading
  // edge not behind ours (so nested/overlapping boxes don't count as neighbors).
  function isAhead(from, to, dir) {
    if (contains(to, from)) { return false; }
    switch (dir) {
      case 'right': return centerX(to) > centerX(from) + 1 && to.right > from.right;
      case 'left': return centerX(to) < centerX(from) - 1 && to.left < from.left;
      case 'down': return centerY(to) > centerY(from) + 1 && to.bottom > from.bottom;
      case 'up': return centerY(to) < centerY(from) - 1 && to.top < from.top;
    }
    return false;
  }

  // Gap along the movement axis (0 when the boxes touch or overlap).
  function primaryGap(from, to, dir) {
    switch (dir) {
      case 'right': return Math.max(0, to.left - from.right);
      case 'left': return Math.max(0, from.left - to.right);
      case 'down': return Math.max(0, to.top - from.bottom);
      case 'up': return Math.max(0, from.top - to.bottom);
    }
    return Infinity;
  }

  // Lower is better. Candidates that overlap our band on the cross axis (same
  // row/column) win over diagonal ones; then nearest gap, then best alignment.
  function score(from, to, dir) {
    var gap = primaryGap(from, to, dir);
    var crossOverlap, crossGap, alignment;
    if (isVertical(dir)) {
      crossOverlap = overlap(from.left, from.right, to.left, to.right);
      crossGap = crossOverlap > 0 ? 0 : Math.min(Math.abs(to.left - from.right), Math.abs(from.left - to.right));
      alignment = Math.abs(centerX(to) - centerX(from));
    } else {
      crossOverlap = overlap(from.top, from.bottom, to.top, to.bottom);
      crossGap = crossOverlap > 0 ? 0 : Math.min(Math.abs(to.top - from.bottom), Math.abs(from.top - to.bottom));
      alignment = Math.abs(centerY(to) - centerY(from));
    }
    var outOfBand = crossOverlap > 0 ? 0 : 100000;
    return outOfBand + gap + crossGap * 2 + alignment * 0.1;
  }

  // Index of the best candidate rect in `dir` from `from`, or -1.
  function pickNeighbor(from, rects, dir) {
    var best = -1;
    var bestScore = Infinity;
    for (var i = 0; i < rects.length; i++) {
      var r = rects[i];
      if (!r || !isAhead(from, r, dir)) { continue; }
      var s = score(from, r, dir);
      if (s < bestScore) { bestScore = s; best = i; }
    }
    return best;
  }

  // Where focus starts on a page: near `anchor` (the rect of an element that
  // disappeared) when given, else the top-left-most visible content item,
  // preferring items outside the site's header/nav.
  // items: [{ rect, inChrome }], viewport: { width, height }.
  function pickInitial(items, viewport, anchor) {
    var best = -1;
    var bestScore = Infinity;
    var i, r;
    if (anchor) {
      for (i = 0; i < items.length; i++) {
        r = items[i].rect;
        var d = Math.abs(centerX(r) - centerX(anchor)) + Math.abs(centerY(r) - centerY(anchor));
        if (d < bestScore) { bestScore = d; best = i; }
      }
      return best;
    }
    var visible = [];
    for (i = 0; i < items.length; i++) {
      r = items[i].rect;
      if (r.bottom > 0 && r.top < viewport.height && r.right > 0 && r.left < viewport.width) {
        visible.push(i);
      }
    }
    var pool = visible.length ? visible : items.map(function (_, index) { return index; });
    var content = pool.filter(function (index) { return !items[index].inChrome; });
    if (content.length) { pool = content; }
    for (i = 0; i < pool.length; i++) {
      r = items[pool[i]].rect;
      var s = Math.max(0, r.top) + Math.max(0, r.left) * 0.3;
      if (s < bestScore) { bestScore = s; best = pool[i]; }
    }
    return best;
  }

  // How far (px) to scroll the page so `rect` sits around 45% of the viewport
  // height; 0 when it is already inside the comfortable middle band.
  function verticalScrollDelta(rect, viewportHeight) {
    if (rect.top >= viewportHeight * 0.15 && rect.bottom <= viewportHeight * 0.85) {
      return 0;
    }
    return Math.round(centerY(rect) - viewportHeight * 0.45);
  }

  var core = {
    sameRow: sameRow,
    isAhead: isAhead,
    score: score,
    pickNeighbor: pickNeighbor,
    pickInitial: pickInitial,
    verticalScrollDelta: verticalScrollDelta,
  };

  if (typeof module !== 'undefined' && module.exports) {
    module.exports = core;
    return;
  }
  if (!root || !root.document || root.__casiopeaFocus) {
    return;
  }

  // ---- DOM ----

  var doc = root.document;
  var FOCUS_CLASS = '__casiopea-focused';
  var RING_ID = '__casiopea-focus-ring';
  var STYLE_ID = '__casiopea-focus-style';
  var INTERACTIVE = [
    'a[href]', 'button', 'input:not([type=hidden])', 'select', 'textarea', 'summary',
    '[role=button]', '[role=link]', '[role=tab]', '[role=menuitem]', '[role=option]',
    '[role=checkbox]', '[role=switch]', '[tabindex]:not([tabindex="-1"])', '[onclick]',
    '[contenteditable=""]', '[contenteditable=true]', 'iframe', 'video',
  ].join(',');
  var CHROME = 'header, nav, [role=navigation], [role=banner]';
  var MODAL = 'dialog[open], [aria-modal=true], [role=dialog], [role=alertdialog]';
  var CLOSE = '[aria-label*="close" i], [aria-label*="zamknij" i], [title*="close" i], ' +
    '[data-dismiss], [data-bs-dismiss], [class*="close" i]';
  var CLOSE_TEXT = /^(×|✕|✖|x|close|zamknij)$/i;
  // Open menus/popups (a player's subtitles or settings list): while one is up,
  // Left/Right move between its items instead of skipping through the video.
  var POPUP = '[role=menu], [role=listbox], [role=dialog], [aria-modal=true], dialog[open], [aria-expanded=true]';
  var MENU_ITEM = '[role=menu], [role=menuitem], [role=menuitemradio], [role=menuitemcheckbox], ' +
    '[role=listbox], [role=option], [class*=menu i], [class*=settings i], [class*=popup i], [class*=dropdown i]';
  var POINTER_SCAN_LIMIT = 4000;
  var COLLECT_TTL_MS = 400;
  var MESSAGE_KEY = '__casiopeaFocusMessage';
  var FRAME_REPLY_TIMEOUT_MS = 700;
  // Iframes big enough to be a player (Play/Pause is relayed to them).
  var PLAYER_MIN_WIDTH = 200;
  var PLAYER_MIN_HEIGHT = 150;
  var PLAYER_WAKE_INTERVAL_MS = 1000;

  var state = {
    el: null,
    lastRect: null,
    rowMemory: new WeakMap(),
    cache: null,
    cacheTime: 0,
    dirty: true,
    observer: null,
    savedStyle: null,
    ringTimer: 0,
    lastPlayerWake: 0,
  };

  function now() { return Date.now(); }

  function viewport() {
    return { width: root.innerWidth, height: root.innerHeight };
  }

  function plainRect(r) {
    return { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height };
  }

  function watchMutations() {
    if (state.observer || !root.MutationObserver) { return; }
    state.observer = new root.MutationObserver(function () { state.dirty = true; });
    state.observer.observe(doc.documentElement, { childList: true, subtree: true, attributes: true,
      attributeFilter: ['class', 'style', 'hidden', 'aria-hidden', 'open', 'disabled'] });
  }

  // ignoreOpacity: player controls fade to transparent while idle but are still there.
  function isRendered(el, style, ignoreOpacity) {
    if (style.visibility === 'hidden' || style.display === 'none' || (!ignoreOpacity && Number(style.opacity) === 0)) {
      return false;
    }
    if (el.checkVisibility && !el.checkVisibility({ opacityProperty: !ignoreOpacity, visibilityProperty: true })) {
      return false;
    }
    return true;
  }

  function largestVideo() {
    var videos = doc.getElementsByTagName('video');
    var best = null;
    var bestArea = 0;
    for (var i = 0; i < videos.length; i++) {
      var r = videos[i].getBoundingClientRect();
      if (r.width * r.height > bestArea) { bestArea = r.width * r.height; best = videos[i]; }
    }
    return best;
  }

  function dispatchPointer(el, types, x, y) {
    var init = { bubbles: true, cancelable: true, view: root, clientX: x, clientY: y, button: 0,
      pointerId: 1, pointerType: 'mouse', isPrimary: true };
    types.forEach(function (type) {
      var Ctor = type.indexOf('pointer') === 0 && root.PointerEvent ? root.PointerEvent : root.MouseEvent;
      el.dispatchEvent(new Ctor(type, init));
    });
  }

  // Players hide their controls while the mouse is idle: a mouse move over the
  // video brings them back so they can be focused. Returns the video's rect.
  function wakePlayer() {
    var video = largestVideo();
    if (!video) { return null; }
    var rect = video.getBoundingClientRect();
    if (rect.width < PLAYER_MIN_WIDTH || rect.height < PLAYER_MIN_HEIGHT) { return null; }
    var t = now();
    if (t - state.lastPlayerWake >= PLAYER_WAKE_INTERVAL_MS) {
      state.lastPlayerWake = t;
      var x = centerX(rect);
      var y = centerY(rect);
      dispatchPointer(doc.elementFromPoint(x, y) || video, ['pointermove', 'mousemove'], x, y);
    }
    return plainRect(rect);
  }

  function overlapsRect(a, b) {
    return a.left < b.right && a.right > b.left && a.top < b.bottom && a.bottom > b.top;
  }

  function isDisabled(el) {
    return el.disabled === true || el.getAttribute('aria-disabled') === 'true' ||
      !!el.closest('[aria-hidden=true], [inert]');
  }

  // Ancestor clipping: an element fully outside a non-scrollable overflow box
  // (e.g. a slide hidden by a transform carousel) can't be reached.
  function isClippedAway(el, rect, overflowCache) {
    for (var a = el.parentElement; a && a !== doc.body; a = a.parentElement) {
      var clips = overflowCache.get(a);
      if (clips === undefined) {
        var s = root.getComputedStyle(a);
        clips = s.overflowX !== 'visible' || s.overflowY !== 'visible';
        overflowCache.set(a, clips);
      }
      if (!clips) { continue; }
      var scrollableX = a.scrollWidth > a.clientWidth + 1;
      var scrollableY = a.scrollHeight > a.clientHeight + 1;
      var box = a.getBoundingClientRect();
      var outsideX = rect.right <= box.left || rect.left >= box.right;
      var outsideY = rect.bottom <= box.top || rect.top >= box.bottom;
      if ((outsideX && !scrollableX) || (outsideY && !scrollableY)) {
        return true;
      }
    }
    return false;
  }

  // The topmost open modal/overlay, if any: a dialog, or a fixed layer covering
  // most of the viewport above the page.
  function findModal(fixedLayers) {
    var vp = viewport();
    var dialogs = doc.querySelectorAll(MODAL);
    for (var i = dialogs.length - 1; i >= 0; i--) {
      var r = dialogs[i].getBoundingClientRect();
      if (r.width > 0 && r.height > 0 && isRendered(dialogs[i], root.getComputedStyle(dialogs[i]))) {
        return { el: dialogs[i], dialog: true };
      }
    }
    var best = null;
    var bestZ = -Infinity;
    for (var j = 0; j < fixedLayers.length; j++) {
      var layer = fixedLayers[j];
      var lr = layer.el.getBoundingClientRect();
      var area = Math.max(0, Math.min(lr.right, vp.width) - Math.max(lr.left, 0)) *
        Math.max(0, Math.min(lr.bottom, vp.height) - Math.max(lr.top, 0));
      if (area < vp.width * vp.height * 0.5) { continue; }
      if (layer.z >= bestZ) { bestZ = layer.z; best = layer.el; }
    }
    return best ? { el: best, dialog: false } : null;
  }

  // One pass over the page: interactive elements, plus outermost cursor:pointer
  // elements (sites that use clickable divs), plus fixed layers for modals.
  function scan() {
    var found = new Set(doc.querySelectorAll(INTERACTIVE));
    var fixedLayers = [];
    var all = doc.body ? doc.body.getElementsByTagName('*') : [];
    if (all.length <= POINTER_SCAN_LIMIT) {
      for (var i = 0; i < all.length; i++) {
        var el = all[i];
        if (el.id === RING_ID) { continue; }
        var s = root.getComputedStyle(el);
        if (s.position === 'fixed' && s.display !== 'none') {
          fixedLayers.push({ el: el, z: parseInt(s.zIndex, 10) || 0 });
        }
        if (s.cursor === 'pointer' && !found.has(el)) {
          var parent = el.parentElement;
          if (!parent || root.getComputedStyle(parent).cursor !== 'pointer') {
            found.add(el);
          }
        }
      }
    }
    return { elements: Array.from(found), modal: findModal(fixedLayers) };
  }

  function collect() {
    watchMutations();
    var t = now();
    if (state.dirty || !state.cache || t - state.cacheTime > COLLECT_TTL_MS) {
      state.cache = scan();
      state.cacheTime = t;
      state.dirty = false;
    }
    var scanned = state.cache;
    var modal = scanned.modal;
    var playerRect = wakePlayer();
    var overflowCache = new Map();
    var items = [];
    for (var i = 0; i < scanned.elements.length; i++) {
      var el = scanned.elements[i];
      if (!el.isConnected || isDisabled(el)) { continue; }
      if (modal && !modal.el.contains(el)) { continue; }
      var rect = el.getBoundingClientRect();
      if (rect.width < 6 || rect.height < 6) { continue; }
      var overPlayer = !!playerRect && overlapsRect(rect, playerRect);
      if (!isRendered(el, root.getComputedStyle(el), overPlayer)) { continue; }
      if (isClippedAway(el, rect, overflowCache)) { continue; }
      items.push({ el: el, rect: plainRect(rect) });
    }
    return dedupe(items);
  }

  // A link wrapping a tile often contains its own clickable bits of nearly the
  // same size: keep the outer one. Smaller inner targets (a play button on a
  // card) stay separate.
  function dedupe(items) {
    var keep = [];
    for (var i = 0; i < items.length; i++) {
      var inner = items[i];
      var swallowed = false;
      for (var j = 0; j < items.length; j++) {
        if (i === j) { continue; }
        var outer = items[j];
        if (outer.el.contains(inner.el)) {
          var innerArea = inner.rect.width * inner.rect.height;
          var outerArea = outer.rect.width * outer.rect.height;
          if (innerArea >= outerArea * 0.8) { swallowed = true; break; }
        }
      }
      if (!swallowed) { keep.push(inner); }
    }
    return keep;
  }

  function indexOfElement(items, el) {
    for (var i = 0; i < items.length; i++) {
      if (items[i].el === el) { return i; }
    }
    return -1;
  }

  // Nearest ancestor that holds this item plus at least one other item in the same row.
  function rowContainer(item, items) {
    var a = item.el.parentElement;
    for (var depth = 0; a && a !== doc.body && depth < 10; depth++, a = a.parentElement) {
      for (var i = 0; i < items.length; i++) {
        var other = items[i];
        if (other.el !== item.el && a.contains(other.el) && sameRow(item.rect, other.rect)) {
          return a;
        }
      }
    }
    return null;
  }

  // ---- Focus visuals ----

  function ensureStyle() {
    if (doc.getElementById(STYLE_ID)) { return; }
    var style = doc.createElement('style');
    style.id = STYLE_ID;
    style.textContent =
      '.' + FOCUS_CLASS + '{transition:scale .15s ease-out;}' +
      '#' + RING_ID + '{position:fixed;pointer-events:none;z-index:2147483647;box-sizing:border-box;' +
        'border:4px solid #fff;box-shadow:0 0 0 2px rgba(0,0,0,.45),0 12px 32px rgba(0,0,0,.55);' +
        'transition:left .15s ease-out,top .15s ease-out,width .15s ease-out,height .15s ease-out;display:none;}';
    (doc.head || doc.documentElement).appendChild(style);
  }

  function ring() {
    var el = doc.getElementById(RING_ID);
    if (!el) {
      el = doc.createElement('div');
      el.id = RING_ID;
      doc.documentElement.appendChild(el);
    }
    return el;
  }

  // Scale only when it can't be cut off: a block-ish element, not huge, with no
  // clipping ancestor too tight for the grown box. Otherwise the ring alone shows focus.
  function canScale(el, rect) {
    var vp = viewport();
    if (rect.width > vp.width * 0.6 || rect.height > vp.height * 0.6) { return false; }
    var s = root.getComputedStyle(el);
    if (s.display === 'inline' || el.tagName === 'IFRAME' || el.tagName === 'VIDEO') { return false; }
    var growX = rect.width * 0.05;
    var growY = rect.height * 0.05;
    for (var a = el.parentElement; a && a !== doc.body; a = a.parentElement) {
      var as = root.getComputedStyle(a);
      if (as.overflowX === 'visible' && as.overflowY === 'visible') { continue; }
      var box = a.getBoundingClientRect();
      if (rect.left - growX < box.left || rect.right + growX > box.right ||
          rect.top - growY < box.top || rect.bottom + growY > box.bottom) {
        return false;
      }
    }
    return true;
  }

  function unstyle() {
    var saved = state.savedStyle;
    if (saved && saved.el) {
      saved.el.classList.remove(FOCUS_CLASS);
      saved.el.style.scale = saved.scale;
      saved.el.style.zIndex = saved.zIndex;
    }
    state.savedStyle = null;
  }

  function styleFocused(el) {
    unstyle();
    ensureStyle();
    var rect = el.getBoundingClientRect();
    state.savedStyle = { el: el, scale: el.style.scale, zIndex: el.style.zIndex };
    el.classList.add(FOCUS_CLASS);
    if (canScale(el, rect)) {
      el.style.scale = '1.08';
      if (root.getComputedStyle(el).position !== 'static') {
        el.style.zIndex = '2147483000';
      }
    }
    trackRing(700);
  }

  function placeRing() {
    var r = ring();
    var el = state.el;
    if (!el || !el.isConnected) {
      r.style.display = 'none';
      return;
    }
    var rect = el.getBoundingClientRect();
    var pad = 6;
    var radius = parseFloat(root.getComputedStyle(el).borderTopLeftRadius) || 0;
    r.style.display = 'block';
    r.style.left = (rect.left - pad) + 'px';
    r.style.top = (rect.top - pad) + 'px';
    r.style.width = (rect.width + pad * 2) + 'px';
    r.style.height = (rect.height + pad * 2) + 'px';
    r.style.borderRadius = (radius + pad) + 'px';
  }

  // Follow the element while smooth scrolling/scale settle.
  function trackRing(durationMs) {
    var until = now() + durationMs;
    if (state.ringTimer) { root.cancelAnimationFrame(state.ringTimer); }
    function frame() {
      placeRing();
      state.ringTimer = now() < until ? root.requestAnimationFrame(frame) : 0;
    }
    frame();
  }

  root.addEventListener('scroll', function () { if (state.el) { placeRing(); } }, { capture: true, passive: true });
  root.addEventListener('resize', function () { if (state.el) { placeRing(); } }, { passive: true });

  // ---- Scrolling ----

  function scrollsAlong(a, vertical) {
    return vertical ? a.scrollHeight > a.clientHeight + 1 : a.scrollWidth > a.clientWidth + 1;
  }

  // Cut off by a scrolling ancestor (a carousel row, a subtitles list) along an axis.
  function hiddenInScroller(el, rect, vertical) {
    for (var a = el.parentElement; a && a !== doc.body && a !== doc.documentElement; a = a.parentElement) {
      if (!scrollsAlong(a, vertical)) { continue; }
      var box = a.getBoundingClientRect();
      if (vertical ? (rect.top < box.top || rect.bottom > box.bottom) : (rect.left < box.left || rect.right > box.right)) {
        return true;
      }
    }
    return false;
  }

  function reveal(el) {
    var rect = el.getBoundingClientRect();
    var pageV = verticalScrollDelta(rect, root.innerHeight) !== 0;
    var listV = hiddenInScroller(el, rect, true);
    var needH = rect.left < 0 || rect.right > root.innerWidth || hiddenInScroller(el, rect, false);
    if (!pageV && !listV && !needH) { return; }
    // Lists scroll just enough (like a tvOS table); the page centers its row.
    el.scrollIntoView({ behavior: 'smooth', block: pageV ? 'center' : 'nearest', inline: needH ? 'center' : 'nearest' });
  }

  // The nearest ancestor of the focused element that can still scroll toward dir.
  function scrollerToward(dir) {
    var vertical = isVertical(dir);
    var forward = dir === 'down' || dir === 'right';
    for (var a = state.el && state.el.isConnected ? state.el.parentElement : null;
         a && a !== doc.body && a !== doc.documentElement; a = a.parentElement) {
      if (!scrollsAlong(a, vertical)) { continue; }
      var style = root.getComputedStyle(a);
      var overflow = vertical ? style.overflowY : style.overflowX;
      if (overflow !== 'auto' && overflow !== 'scroll') { continue; }
      var position = vertical ? a.scrollTop : a.scrollLeft;
      var max = vertical ? a.scrollHeight - a.clientHeight : a.scrollWidth - a.clientWidth;
      if (forward ? position < max - 1 : position > 0) { return a; }
    }
    return null;
  }

  // No target in this direction: scroll the list focus is in, else the page, a
  // step (long articles, lazy rows and lists).
  function scrollToward(dir) {
    var list = scrollerToward(dir);
    var sign = dir === 'down' || dir === 'right' ? 1 : -1;
    if (list) {
      var vertical = isVertical(dir);
      var step = (vertical ? list.clientHeight : list.clientWidth) * 0.6 * sign;
      list.scrollBy({ top: vertical ? step : 0, left: vertical ? 0 : step, behavior: 'smooth' });
      return true;
    }
    if (!isVertical(dir)) { return false; }
    var scroller = doc.scrollingElement || doc.documentElement;
    var before = scroller.scrollTop;
    var max = scroller.scrollHeight - root.innerHeight;
    if ((dir === 'up' && before <= 0) || (dir === 'down' && before >= max - 1)) { return false; }
    root.scrollBy({ top: sign * root.innerHeight * 0.6, behavior: 'smooth' });
    return true;
  }

  // ---- Commands ----

  function focusItem(item, items) {
    state.el = item.el;
    state.lastRect = item.rect;
    var row = rowContainer(item, items);
    if (row) { state.rowMemory.set(row, item.el); }
    styleFocused(item.el);
    reveal(item.el);
  }

  function currentIndex(items) {
    if (!state.el || !state.el.isConnected) { return -1; }
    return indexOfElement(items, state.el);
  }

  function focusInitial(items) {
    var chromeItems = items.map(function (item) {
      return { rect: item.rect, inChrome: !!item.el.closest(CHROME) };
    });
    var anchor = state.el ? state.lastRect : null;
    var index = pickInitial(chromeItems, viewport(), anchor);
    if (index < 0) { return false; }
    focusItem(items[index], items);
    return true;
  }

  // mode "media": the app knows a video is playing. Left/Right then skip it
  // ("seek" asks the app to do it; "seeked" when done here) unless a menu is open.
  function move(dir, mode) {
    if (!DIRECTIONS[dir]) { return 'invalid'; }
    var frame = activeFrame();
    if (frame) {
      postToFrame(frame, { cmd: 'move', dir: dir, mode: mode });
      return 'moved';
    }
    if (mode === 'media' && !isVertical(dir) && !popupOpen()) {
      return seekLocal(dir === 'right' ? 10 : -10) ? 'seeked' : 'seek';
    }
    var items = collect();
    if (!items.length) {
      return scrollToward(dir) ? 'scrolled' : 'empty';
    }
    var index = currentIndex(items);
    if (index < 0) {
      return focusInitial(items) ? 'moved' : 'empty';
    }
    var from = items[index].rect;
    var rects = items.map(function (item, i) { return i === index ? null : item.rect; });
    var next = pickNeighbor(from, rects, dir);
    if (next < 0) {
      return scrollToward(dir) ? 'scrolled' : 'edge';
    }
    var target = items[next];
    // Leaving a list that still scrolls this way (items it renders only when
    // scrolled to): scroll the list first.
    var list = scrollerToward(dir);
    if (list && !list.contains(target.el)) {
      return scrollToward(dir) ? 'scrolled' : 'edge';
    }
    // Far away (long text between links): scroll toward it instead of jumping.
    if (isVertical(dir) && Math.abs(centerY(target.rect) - centerY(from)) > root.innerHeight * 0.9 && scrollToward(dir)) {
      return 'scrolled';
    }
    if (isVertical(dir)) {
      var row = rowContainer(target, items);
      var remembered = row ? state.rowMemory.get(row) : null;
      var rememberedIndex = remembered ? indexOfElement(items, remembered) : -1;
      if (rememberedIndex >= 0 && rememberedIndex !== index && sameRow(items[rememberedIndex].rect, target.rect)) {
        target = items[rememberedIndex];
      }
    }
    focusItem(target, items);
    return 'moved';
  }

  function popupOpen() {
    if (state.el && state.el.isConnected && state.el.closest(MENU_ITEM)) { return true; }
    var popups = doc.querySelectorAll(POPUP);
    for (var i = 0; i < popups.length; i++) {
      var r = popups[i].getBoundingClientRect();
      if (r.width > 0 && r.height > 0 && isRendered(popups[i], root.getComputedStyle(popups[i]), false)) {
        return true;
      }
    }
    return false;
  }

  // Skips the video playing in this document, if any.
  function seekLocal(delta) {
    var videos = doc.getElementsByTagName('video');
    for (var i = 0; i < videos.length; i++) {
      var v = videos[i];
      if (!v.paused && !v.ended) {
        var end = isFinite(v.duration) ? Math.max(0, v.duration - 0.05) : Infinity;
        v.currentTime = Math.min(Math.max(0, v.currentTime + delta), end);
        return true;
      }
    }
    return false;
  }

  // Focus something if nothing is focused yet (page load, switching from cursor mode).
  function ensure() {
    var frame = activeFrame();
    if (frame) {
      postToFrame(frame, { cmd: 'ensure' });
      return 'focused';
    }
    var items = collect();
    if (!items.length) { return 'empty'; }
    if (currentIndex(items) >= 0) {
      styleFocused(state.el);
      return 'focused';
    }
    return focusInitial(items) ? 'focused' : 'empty';
  }

  // Select. In the top frame: "x,y" for the app to click (it handles text
  // fields, videos and new-tab links); "frame" when focus entered an iframe or
  // the click went to one; "clicked" when the engine clicked a covered element
  // itself; "" when nothing was focused yet (now it is).
  function activate() {
    var frame = activeFrame();
    if (frame) {
      postToFrame(frame, { cmd: 'activate' });
      return 'frame';
    }
    var items = collect();
    if (currentIndex(items) < 0) {
      focusInitial(items);
      return '';
    }
    if (state.el.tagName === 'IFRAME' && !framesWithoutEngine.has(state.el)) {
      enterFrame(state.el);
      return 'frame';
    }
    var point = focusedPoint();
    if (!point.hit) {
      // Covered by a transparent layer: clicking that point would hit the layer.
      clickAt(state.el, point.x, point.y);
      return 'clicked';
    }
    return point.x + ',' + point.y;
  }

  // A point inside the focused element that actually hits it (overlays on a
  // tile can cover the center), in viewport CSS pixels; hit == false when every
  // probe landed on something else.
  function focusedPoint() {
    var el = state.el;
    var rect = el.getBoundingClientRect();
    var points = [[0.5, 0.5], [0.3, 0.3], [0.7, 0.3], [0.3, 0.7], [0.7, 0.7], [0.5, 0.2], [0.5, 0.8]];
    for (var i = 0; i < points.length; i++) {
      var x = rect.left + rect.width * points[i][0];
      var y = rect.top + rect.height * points[i][1];
      var hit = doc.elementFromPoint(x, y);
      if (hit && el.contains(hit)) {
        return { x: Math.round(x), y: Math.round(y), hit: true };
      }
    }
    return { x: Math.round(centerX(rect)), y: Math.round(centerY(rect)), hit: false };
  }

  function closeButton(container) {
    var buttons = container.querySelectorAll(CLOSE + ', button, [role=button]');
    for (var i = 0; i < buttons.length; i++) {
      var b = buttons[i];
      var label = (b.getAttribute('aria-label') || b.textContent || '').trim();
      if (b.matches(CLOSE) || CLOSE_TEXT.test(label)) {
        var r = b.getBoundingClientRect();
        if (r.width > 0 && r.height > 0) { return b; }
      }
    }
    return null;
  }

  function pressEscape(target) {
    ['keydown', 'keyup'].forEach(function (type) {
      target.dispatchEvent(new KeyboardEvent(type, { key: 'Escape', code: 'Escape', keyCode: 27, which: 27, bubbles: true }));
    });
  }

  // Menu/Back: close the open overlay if there is one. "dismissed" or "none".
  function back() {
    var frame = activeFrame();
    if (frame) {
      postToFrame(frame, { cmd: 'back' });
      return 'dismissed';
    }
    state.dirty = true;
    var modal = scan().modal;
    if (!modal) { return 'none'; }
    var button = closeButton(modal.el);
    if (button) {
      button.click();
    } else if (modal.dialog) {
      pressEscape(doc.activeElement || doc.body);
    } else {
      return 'none';
    }
    state.dirty = true;
    state.el = null;
    return 'dismissed';
  }

  // Play/Pause: the playing video, else the largest visible one; with none here,
  // the player iframes'. "playing", "paused", "relayed" or "none".
  function playPause() {
    var videos = doc.querySelectorAll('video');
    var target = null;
    var bestArea = 0;
    for (var i = 0; i < videos.length; i++) {
      var v = videos[i];
      if (!v.paused) { target = v; break; }
      var r = v.getBoundingClientRect();
      var area = r.width * r.height;
      if (area > bestArea) { bestArea = area; target = v; }
    }
    if (!target) {
      return relayPlayPause() ? 'relayed' : 'none';
    }
    if (target.paused) {
      var played = target.play();
      if (played && played.catch) { played.catch(function () {}); }
      return 'playing';
    }
    target.pause();
    return 'paused';
  }

  function focusedLink() {
    var link = state.el && state.el.isConnected ? state.el.closest('a[href]') : null;
    return link ? link.href : '';
  }

  // Cursor mode took over: drop the visuals (in entered frames too), keep the
  // position for later.
  function clear() {
    var frame = activeFrame();
    if (frame) {
      postToFrame(frame, { cmd: 'clear' });
      frameState.iframe = null;
      clearTimeout(frameState.timer);
    }
    hideFocus();
    return 'cleared';
  }

  // ---- Frames ----

  var frameState = { iframe: null, timer: 0 };
  // Iframes whose engine never answered (scripts blocked): plain tiles again.
  var framesWithoutEngine = new WeakSet();

  function activeFrame() {
    if (frameState.iframe && !frameState.iframe.isConnected) {
      frameState.iframe = null;
    }
    return frameState.iframe;
  }

  function postToFrame(iframe, message) {
    message[MESSAGE_KEY] = 'command';
    try {
      iframe.contentWindow.postMessage(message, '*');
      return true;
    } catch (error) {
      return false;
    }
  }

  function hideFocus() {
    unstyle();
    var r = doc.getElementById(RING_ID);
    if (r) { r.style.display = 'none'; }
  }

  function enterFrame(iframe) {
    frameState.iframe = iframe;
    hideFocus();
    postToFrame(iframe, { cmd: 'ensure' });
    clearTimeout(frameState.timer);
    frameState.timer = setTimeout(function () {
      if (frameState.iframe === iframe) {
        framesWithoutEngine.add(iframe);
        exitFrame();
      }
    }, FRAME_REPLY_TIMEOUT_MS);
  }

  // Focus comes back out onto the iframe itself.
  function exitFrame() {
    var iframe = frameState.iframe;
    frameState.iframe = null;
    clearTimeout(frameState.timer);
    if (iframe) { postToFrame(iframe, { cmd: 'clear' }); }
    if (state.el && state.el.isConnected) { styleFocused(state.el); }
  }

  function relayPlayPause() {
    var frame = activeFrame();
    var frames = frame ? [frame] : Array.prototype.filter.call(doc.querySelectorAll('iframe'), function (iframe) {
      var r = iframe.getBoundingClientRect();
      return r.width >= PLAYER_MIN_WIDTH && r.height >= PLAYER_MIN_HEIGHT;
    });
    frames.forEach(function (iframe) { postToFrame(iframe, { cmd: 'playPause' }); });
    return frames.length > 0;
  }

  // Inside a frame there's no app to click for us: dispatch the pointer and mouse
  // events a real click makes, so players listening for any of them react.
  function clickAt(el, x, y) {
    dispatchPointer(el, ['pointerover', 'mouseover', 'pointermove', 'mousemove', 'pointerdown', 'mousedown'], x, y);
    try { if (el.focus) { el.focus({ preventScroll: true }); } } catch (error) {}
    dispatchPointer(el, ['pointerup', 'mouseup', 'click'], x, y);
  }

  function clickFocused() {
    var frame = activeFrame();
    if (frame) {
      postToFrame(frame, { cmd: 'activate' });
      return 'frame';
    }
    var items = collect();
    if (currentIndex(items) < 0) {
      return focusInitial(items) ? 'focused' : 'empty';
    }
    if (state.el.tagName === 'IFRAME' && !framesWithoutEngine.has(state.el)) {
      enterFrame(state.el);
      return 'frame';
    }
    // The click goes to the focused element even when a transparent layer (often
    // an ad catcher) covers it.
    var point = focusedPoint();
    clickAt((point.hit && doc.elementFromPoint(point.x, point.y)) || state.el, point.x, point.y);
    return 'clicked';
  }

  // A frame with nothing focusable (a bare canvas player): click its middle.
  function clickCenter() {
    var x = Math.round(root.innerWidth / 2);
    var y = Math.round(root.innerHeight / 2);
    var target = doc.elementFromPoint(x, y);
    if (target) { clickAt(target, x, y); }
    return target ? 'clicked' : 'none';
  }

  function runCommand(data) {
    switch (data.cmd) {
      case 'ensure': return ensure();
      case 'move': return move(data.dir, data.mode);
      case 'activate': return clickFocused();
      case 'clickCenter': return clickCenter();
      case 'back': return back();
      case 'playPause': return playPause();
      case 'clear': return clear();
    }
    return 'invalid';
  }

  function reply(data, result) {
    var message = { cmd: data.cmd, dir: data.dir, mode: data.mode, result: result };
    message[MESSAGE_KEY] = 'reply';
    root.parent.postMessage(message, '*');
  }

  // A frame we entered reports back: out at its edges, out when Back finds
  // nothing to close inside, a click in the middle when it has nothing to focus.
  function handleReply(iframe, data) {
    if (data.cmd === 'ensure') {
      clearTimeout(frameState.timer);
      if (data.result === 'empty') {
        exitFrame();
        postToFrame(iframe, { cmd: 'clickCenter' });
      }
    } else if (data.cmd === 'move' && (data.result === 'edge' || data.result === 'empty')) {
      exitFrame();
      var result = move(data.dir, data.mode);
      if (root.parent !== root && (result === 'edge' || result === 'empty')) {
        reply(data, result);
      }
    } else if (data.cmd === 'back' && data.result === 'none') {
      exitFrame();
    }
  }

  root.addEventListener('message', function (event) {
    var data = event.data;
    if (!data || typeof data !== 'object' || !data[MESSAGE_KEY]) { return; }
    if (data[MESSAGE_KEY] === 'command') {
      if (root.parent === root || event.source !== root.parent) { return; }
      reply(data, runCommand(data));
    } else if (data[MESSAGE_KEY] === 'reply') {
      var iframe = activeFrame();
      if (iframe && event.source === iframe.contentWindow) {
        handleReply(iframe, data);
      }
    }
  });

  root.__casiopeaFocus = {
    move: move,
    ensure: ensure,
    activate: activate,
    back: back,
    playPause: playPause,
    focusedLink: focusedLink,
    clear: clear,
  };
})(typeof window !== 'undefined' ? window : undefined);
