// Optional page search, installed by the macOS host. Ranges leave the document intact.
(function () {
  'use strict';
  if (window.MDreaderFind) return;
  var root = document.getElementById('content');
  if (!root) return;
  var query = '', token = '', matches = [], current = -1, frame = 0, timer = 0;
  var suspended = false, dirty = false;
  var layer = document.createElement('div');
  layer.id = 'mdreader-find-highlights';
  layer.setAttribute('aria-hidden', 'true');
  layer.style.cssText = 'position:fixed;inset:0;pointer-events:none;z-index:2147483646;overflow:hidden;';
  document.body.appendChild(layer);

  function report() {
    var bridge = window.webkit && window.webkit.messageHandlers.mdreaderNative;
    if (bridge) bridge.postMessage({
      event: 'onFindResult', id: token, count: matches.length, current: current + 1
    });
    return {count: matches.length, current: current + 1};
  }

  function paint() {
    frame = 0;
    layer.replaceChildren();
    if (suspended) return;
    var fragment = document.createDocumentFragment();
    matches.forEach(function (range, index) {
      var clip = {left: 0, top: 0, right: innerWidth, bottom: innerHeight};
      for (var parent = range.commonAncestorContainer.nodeType === Node.ELEMENT_NODE
          ? range.commonAncestorContainer : range.commonAncestorContainer.parentElement;
          parent && parent !== document.body; parent = parent.parentElement) {
        var style = getComputedStyle(parent), bounds = parent.getBoundingClientRect();
        if (/auto|scroll|hidden|clip/.test(style.overflowX)) {
          clip.left = Math.max(clip.left, bounds.left);
          clip.right = Math.min(clip.right, bounds.right);
        }
        if (/auto|scroll|hidden|clip/.test(style.overflowY)) {
          clip.top = Math.max(clip.top, bounds.top);
          clip.bottom = Math.min(clip.bottom, bounds.bottom);
        }
      }
      Array.from(range.getClientRects()).forEach(function (rect) {
        var left = Math.max(rect.left, clip.left), right = Math.min(rect.right, clip.right);
        var top = Math.max(rect.top, clip.top), bottom = Math.min(rect.bottom, clip.bottom);
        if (right <= left || bottom <= top) return;
        var box = document.createElement('div');
        box.style.cssText = 'position:absolute;border-radius:2px;pointer-events:none;';
        box.style.left = left + 'px';
        box.style.top = top + 'px';
        box.style.width = (right - left) + 'px';
        box.style.height = (bottom - top) + 'px';
        box.style.background = index === current ? 'rgba(255,140,0,.48)' : 'rgba(255,220,0,.32)';
        if (index === current) box.style.outline = '2px solid #e58a00';
        fragment.appendChild(box);
      });
    });
    layer.appendChild(fragment);
  }

  function schedulePaint() {
    if (!frame && matches.length) frame = requestAnimationFrame(paint);
  }

  function reveal() {
    if (current < 0) return;
    var range = matches[current];
    var element = range.startContainer.parentElement;
    element.scrollIntoView({block: 'nearest', inline: 'nearest', behavior: 'instant'});
    // Code blocks and table wrappers can scroll independently of the page.
    for (var parent = element; parent && parent !== root; parent = parent.parentElement) {
      if (parent.scrollWidth > parent.clientWidth) {
        var bounds = parent.getBoundingClientRect(), rect = range.getBoundingClientRect();
        if (rect.left < bounds.left || rect.right > bounds.right) {
          parent.scrollLeft += rect.left - bounds.left - parent.clientWidth / 2;
        }
      }
    }
    var rect = range.getBoundingClientRect();
    window.scrollBy({top: rect.top - innerHeight / 2 + rect.height / 2, behavior: 'instant'});
  }

  // Keep inline text together, but never join different paragraphs/table cells.
  function groups() {
    var result = [], group = null;
    function visit(node, block) {
      if (node.nodeType === Node.TEXT_NODE) {
        if (!node.data) return;
        if (!group || group.block !== block) {
          group = {block: block, text: '', nodes: []};
          result.push(group);
        }
        group.nodes.push({node: node, start: group.text.length});
        group.text += node.data;
        return;
      }
      if (node.nodeType !== Node.ELEMENT_NODE) return;
      if (node.matches('script,style,noscript,textarea,input,select,.katex-mathml,[hidden]')) return;
      var style = getComputedStyle(node);
      if (style.display === 'none' || style.visibility === 'hidden') return;
      if (node.tagName === 'BR') { group = null; return; }
      var boundary = node !== root && style.display !== 'inline' && style.display !== 'contents';
      if (boundary) { block = node; group = null; }
      Array.from(node.childNodes).forEach(function (child) { visit(child, block); });
      if (boundary) group = null;
    }
    visit(root, root);
    return result;
  }

  function rebuild(scroll) {
    dirty = false;
    var previous = current;
    matches = [];
    if (query) {
      var pattern = new RegExp(query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'giu');
      groups().forEach(function (group) {
        pattern.lastIndex = 0;
        var match;
        while ((match = pattern.exec(group.text)) !== null) {
          var start = match.index, end = start + match[0].length;
          var first = group.nodes.find(function (item) { return item.start + item.node.length > start; });
          var last = group.nodes.find(function (item) { return item.start + item.node.length >= end; });
          if (!first || !last) continue;
          var range = document.createRange();
          range.setStart(first.node, start - first.start);
          range.setEnd(last.node, end - last.start);
          if (range.getClientRects().length) matches.push(range);
        }
      });
    }
    current = matches.length ? Math.min(Math.max(previous, 0), matches.length - 1) : -1;
    if (scroll) reveal();
    paint();
    return report();
  }

  window.MDreaderFind = {
    search: function (value, id, direction) {
      clearTimeout(timer);
      token = id;
      if (value !== query) {
        query = value;
        current = -1;
        return rebuild(true);
      }
      if (dirty) rebuild(false);
      if (direction && matches.length) {
        current = (current + direction + matches.length) % matches.length;
        reveal();
      }
      paint();
      return report();
    },
    suspend: function (value) { suspended = value; paint(); },
    snapshot: function () {
      return {count: matches.length, current: current + 1,
        texts: matches.map(function (range) { return range.toString(); })};
    }
  };
  // Includes automatic reload, theme rerender, and asynchronously rendered Mermaid.
  new MutationObserver(function () {
    dirty = true;
    if (!query) return;
    clearTimeout(timer);
    timer = setTimeout(function () { rebuild(false); }, 80);
  }).observe(root, {childList: true, subtree: true, characterData: true});
  new ResizeObserver(schedulePaint).observe(root);
  window.addEventListener('resize', schedulePaint);
  document.addEventListener('scroll', schedulePaint, true);
})();
