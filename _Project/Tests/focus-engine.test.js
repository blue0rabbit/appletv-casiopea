// Tests for the pure geometry of the focus engine. Run with Tests/run-focus-tests.sh.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const core = require(path.join(__dirname, '..', 'Browser', 'FocusEngine', 'focus-engine.js'));

function rect(left, top, width, height) {
  return { left, top, width, height, right: left + width, bottom: top + height };
}

// A home page like Lightflix: a nav bar, a hero button and two rows of posters.
const nav = [rect(40, 20, 80, 30), rect(140, 20, 80, 30), rect(240, 20, 80, 30)];
const hero = rect(40, 200, 160, 50);
const row1 = [0, 1, 2, 3, 4].map((i) => rect(40 + i * 220, 400, 200, 300));
const row2 = [0, 1, 2, 3, 4].map((i) => rect(40 + i * 220, 760, 200, 300));

test('right moves to the next tile in the same row', () => {
  const rects = [...row1];
  assert.equal(core.pickNeighbor(row1[1], rects.map((r, i) => (i === 1 ? null : r)), 'right'), 2);
});

test('left from the first tile finds nothing', () => {
  assert.equal(core.pickNeighbor(row1[0], row1.slice(1), 'left'), -1);
});

test('down goes to the tile below, not a nearer diagonal one', () => {
  const rects = [...row2];
  assert.equal(core.pickNeighbor(row1[2], rects, 'down'), 2);
});

test('a candidate in our column beats a closer diagonal one', () => {
  const below = rect(500, 900, 100, 50);
  const diagonal = rect(800, 620, 100, 50);
  const from = rect(500, 500, 100, 50);
  assert.equal(core.pickNeighbor(from, [diagonal, below], 'down'), 1);
});

test('up from the first row reaches the hero, then the nav', () => {
  assert.equal(core.pickNeighbor(row1[0], [hero, ...nav], 'up'), 0);
  assert.equal(core.pickNeighbor(hero, nav, 'up'), 0);
});

test('a box containing the current one is not a neighbor', () => {
  const card = rect(100, 100, 300, 300);
  const playButton = rect(200, 200, 60, 60);
  assert.equal(core.pickNeighbor(playButton, [card], 'right'), -1);
  assert.equal(core.pickNeighbor(playButton, [card], 'down'), -1);
});

test('sameRow needs half of the shorter height in common', () => {
  assert.equal(core.sameRow(row1[0], row1[4]), true);
  assert.equal(core.sameRow(row1[0], row2[0]), false);
  assert.equal(core.sameRow(rect(0, 0, 50, 100), rect(60, 60, 50, 100)), false);
  assert.equal(core.sameRow(rect(0, 0, 50, 100), rect(60, 40, 50, 100)), true);
});

test('initial focus skips site chrome and starts top-left in the viewport', () => {
  const items = [
    ...nav.map((r) => ({ rect: r, inChrome: true })),
    { rect: hero, inChrome: false },
    ...row1.map((r) => ({ rect: r, inChrome: false })),
  ];
  assert.equal(core.pickInitial(items, { width: 1920, height: 1080 }), nav.length);
});

test('initial focus ignores items scrolled out of the viewport', () => {
  const items = [
    { rect: rect(40, -500, 200, 100), inChrome: false },
    { rect: rect(300, 300, 200, 100), inChrome: false },
  ];
  assert.equal(core.pickInitial(items, { width: 1920, height: 1080 }), 1);
});

test('initial focus falls back to chrome when the page has nothing else', () => {
  const items = nav.map((r) => ({ rect: r, inChrome: true }));
  assert.equal(core.pickInitial(items, { width: 1920, height: 1080 }), 0);
});

test('after a re-render focus lands near where it was', () => {
  const items = row1.map((r) => ({ rect: r, inChrome: false }));
  assert.equal(core.pickInitial(items, { width: 1920, height: 1080 }, rect(700, 420, 200, 300)), 3);
});

test('vertical scroll keeps the focused item in the middle band', () => {
  assert.equal(core.verticalScrollDelta(rect(0, 400, 100, 200), 1000), 0);
  assert.equal(core.verticalScrollDelta(rect(0, 900, 100, 200), 1000), 550);
  assert.equal(core.verticalScrollDelta(rect(0, 50, 100, 100), 1000), -350);
});
