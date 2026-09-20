const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');

const rendererSource = fs.readFileSync(
  path.join(__dirname, 'render.js'),
  'utf8'
);

function heading(tagName, textContent, id = '') {
  return {
    tagName,
    textContent,
    id,
    scrollCount: 0,
    getBoundingClientRect() { return { top: 120 }; },
    scrollIntoView() { this.scrollCount += 1; }
  };
}

function loadRenderer(headings, options = {}) {
  const listeners = {};
  const extraElements = options.extraElements || [];
  const namedElements = options.namedElements || {};
  const allElements = headings.concat(extraElements);
  const outlineMessages = [];
  const historyFragments = [];
  let windowScrollCount = 0;

  const root = {
    querySelectorAll(selector) {
      if (selector === '[id]') return allElements.filter((element) => element.id);
      if (selector === 'h1, h2, h3, h4, h5, h6') return headings;
      return [];
    }
  };
  const document = {
    addEventListener(name, listener) { listeners[name] = listener; },
    getElementById(id) {
      if (id === 'content') return root;
      return allElements.find((element) => element.id === id) || null;
    },
    getElementsByName(name) { return namedElements[name] || []; },
    querySelectorAll(selector) {
      return selector.startsWith('#content h1') ? headings : [];
    }
  };
  const window = {
    location: { hash: options.hash || '' },
    history: {
      replaceState(_state, _title, fragment) { historyFragments.push(fragment); }
    },
    mdreaderNative: {
      onOutline(json) { outlineMessages.push(JSON.parse(json)); },
      onActiveHeading() {}
    },
    scrollTo() { windowScrollCount += 1; }
  };

  vm.runInNewContext(rendererSource, {
    console,
    decodeURIComponent,
    document,
    setTimeout() {},
    window
  });

  return {
    api: window.MDreader,
    historyFragments,
    listeners,
    outlineMessages,
    root,
    windowScrollCount: () => windowScrollCount
  };
}

test('generates stable GitHub-style ids while preserving explicit ids', () => {
  const headings = [
    heading('H1', '0. 结论先行'),
    heading('H1', '1. “最新 PTX”到底是哪一版'),
    heading('H1', '3. 读懂 .version、.target、sm_xx、sm_xxf 与 sm_xxa'),
    heading('H1', 'PTX 9.4：低精度与 packed 标量/向量计算'),
    heading('H2', '重复'),
    heading('H2', '重复'),
    heading('H2', 'Raw HTML heading', 'author-supplied'),
    heading('H2', ''),
    heading('H2', '')
  ];
  const renderer = loadRenderer(headings);

  renderer.api.indexHeadings(renderer.root);

  assert.deepEqual(
    headings.map((item) => item.id),
    [
      '0-结论先行',
      '1-最新-ptx到底是哪一版',
      '3-读懂-versiontargetsm_xxsm_xxf-与-sm_xxa',
      'ptx-94低精度与-packed-标量向量计算',
      '重复',
      '重复-1',
      'author-supplied',
      'section',
      'section-1'
    ]
  );
  assert.equal(renderer.outlineMessages.length, 1);
  assert.equal(renderer.outlineMessages[0][0].text, '0. 结论先行');
});

test('generated heading ids avoid ids already used by other elements', () => {
  const headings = [heading('H2', 'existing')];
  const renderer = loadRenderer(headings, {
    extraElements: [{ id: 'existing' }]
  });

  renderer.api.indexHeadings(renderer.root);

  assert.equal(headings[0].id, 'existing-1');
});

test('outline navigation uses heading DOM order without replacing ids', () => {
  const headings = [
    heading('H1', 'First', 'custom-first'),
    heading('H2', 'Second', 'custom-second')
  ];
  const renderer = loadRenderer(headings);

  renderer.api.scrollToHeading(1);

  assert.equal(headings[0].scrollCount, 0);
  assert.equal(headings[1].scrollCount, 1);
  assert.equal(headings[1].id, 'custom-second');
});

test('encoded fragment links scroll on every click and update the URL', () => {
  const target = heading('H1', '0. 结论先行');
  const renderer = loadRenderer([target]);
  renderer.api.indexHeadings(renderer.root);
  const href = '#0-%E7%BB%93%E8%AE%BA%E5%85%88%E8%A1%8C';
  const anchor = { getAttribute() { return href; } };
  let prevented = 0;
  const event = {
    target: { closest() { return anchor; } },
    preventDefault() { prevented += 1; }
  };

  renderer.listeners.click(event);
  renderer.listeners.click(event);

  assert.equal(prevented, 2);
  assert.equal(target.scrollCount, 2);
  assert.deepEqual(renderer.historyFragments, [href, href]);
});

test('fragment navigation supports named anchors and the document top', () => {
  const named = heading('A', 'Legacy anchor');
  const renderer = loadRenderer([], { namedElements: { legacy: [named] } });

  assert.equal(renderer.api.navigateToFragment('legacy'), true);
  assert.equal(named.scrollCount, 1);
  assert.equal(renderer.api.navigateToFragment(''), true);
  assert.equal(renderer.windowScrollCount(), 1);
  assert.equal(renderer.api.navigateToFragment('missing'), false);
});
