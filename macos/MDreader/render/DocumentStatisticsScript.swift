enum DocumentStatisticsScript {
    static let source = #"""
    (function(){
      if (window.MDreaderStatistics) return;
      var root = document.getElementById('content');
      if (!root) return;
      var revision = null;
      var timer = null;
      var textDirty = true;

      function visibleText() {
        var cache = new WeakMap();
        function readable(element) {
          if (!element || element === root) return true;
          if (cache.has(element)) return cache.get(element);
          var style = window.getComputedStyle(element);
          var excluded = element.matches(
            'script,style,noscript,template,.katex-mathml,svg defs,[hidden]'
          );
          var visible = !excluded && style.display !== 'none' &&
            style.visibility !== 'hidden' && style.visibility !== 'collapse' &&
            readable(element.parentElement);
          cache.set(element, visible);
          return visible;
        }
        var walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
        var parts = [];
        var lastBlock = null;
        var node;
        while ((node = walker.nextNode())) {
          var parent = node.parentElement;
          if (!parent || !readable(parent)) continue;
          var block = parent.closest('p,pre,li,td,th,h1,h2,h3,h4,h5,h6,div,svg text');
          if (lastBlock && block !== lastBlock) parts.push('\n');
          parts.push(node.nodeValue || '');
          lastBlock = block;
        }
        return parts.join('');
      }

      function snapshot(includeText) {
        var body = document.body;
        var html = document.documentElement;
        var pending = Array.from(root.querySelectorAll('img')).filter(function(img){
          return !img.complete;
        }).length;
        pending += Array.from(root.querySelectorAll('.mermaid')).filter(function(diagram){
          return !diagram.childElementCount;
        }).length;
        if (document.fonts && document.fonts.status === 'loading') pending += 1;
        var value = {
          event: 'onDocumentStatistics',
          id: revision,
          documentHeight: Math.max(html.scrollHeight, body.scrollHeight, html.offsetHeight),
          viewportHeight: window.innerHeight,
          pendingResources: pending
        };
        if (includeText !== false) value.text = visibleText();
        return value;
      }

      function report() {
        timer = null;
        if (!revision) return;
        var value = snapshot(textDirty);
        textDirty = false;
        var handlers = window.webkit && window.webkit.messageHandlers;
        if (handlers && handlers.mdreaderNative) handlers.mdreaderNative.postMessage(value);
      }

      function schedule(withText) {
        if (withText) textDirty = true;
        if (!revision) return;
        if (timer) clearTimeout(timer);
        timer = setTimeout(report, 120);
      }

      window.MDreaderStatistics = {
        start: function(id){ revision = id; schedule(true); },
        refresh: function(){ schedule(false); },
        snapshot: function(){ return snapshot(true); }
      };
      new MutationObserver(function(){ schedule(true); }).observe(root, {
        subtree: true, childList: true, characterData: true,
        attributes: true, attributeFilter: ['style', 'class', 'hidden']
      });
      if (window.ResizeObserver) {
        var resize = new ResizeObserver(function(){ schedule(false); });
        resize.observe(root);
        resize.observe(document.documentElement);
      }
      window.addEventListener('resize', function(){ schedule(false); });
      root.addEventListener('load', function(){ schedule(false); }, true);
      root.addEventListener('error', function(){ schedule(false); }, true);
      if (document.fonts) {
        document.fonts.addEventListener('loadingdone', function(){ schedule(false); });
      }
    })();
    """#
}
