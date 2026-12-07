// document_viewer_plus DOCX viewer page.
//
// Runs inside a local WebView (Android, iOS) or an iframe (web) with a
// Content-Security-Policy that blocks network access and inline scripts.
// The host talks to it with dvpCall(json) and receives JSON messages:
//   responses {id, ok, result | error}  and events {event, ...}.
// Never send document text anywhere except back to the host.
'use strict';
(function () {
  var PAGE_GAP = 16;
  var chunks = [];
  var pageWidth = 0;
  var pageHeight = 0;
  var horizontal = false;
  var minZoom = 0;
  var maxZoom = Infinity;
  var zoom = 1;
  var fitted = true;
  var currentPage = -1;
  var scrollQueued = false;
  var trackLayout = false;
  var lastLayout = '';

  function post(message) {
    var text = JSON.stringify(message);
    if (window.DvpChannel) {
      window.DvpChannel.postMessage(text);
    } else if (window.parent !== window) {
      window.parent.postMessage(text, window.location.origin === 'null' ? '*' : window.location.origin);
    }
  }

  function errorName(error) {
    return error && error.name ? String(error.name) : 'Error';
  }

  function pages() {
    return document.querySelectorAll('#body section.docx');
  }

  function wrapper() {
    return document.querySelector('#body .docx-wrapper');
  }

  function bytesFromChunks() {
    var parts = chunks.map(function (b64) {
      var bin = atob(b64);
      var out = new Uint8Array(bin.length);
      for (var i = 0; i < bin.length; i++) { out[i] = bin.charCodeAt(i); }
      return out;
    });
    chunks = [];
    return new Blob(parts);
  }

  // Links never navigate the page. Links to web pages, email and phone
  // numbers keep their target in data-dvp-href and are reported to the host,
  // which opens them; bookmarks inside the document keep data-dvp-anchor and
  // scroll here. Every other target (javascript:, file:, ...) is dropped.
  // Embedded content and form controls are removed.
  var OPENABLE = /^(https?:\/\/[^\s]+|mailto:[^\s]+|tel:[^\s]+)$/i;

  function neutralise(root) {
    root.querySelectorAll('a[href]').forEach(function (a) {
      var href = (a.getAttribute('href') || '').trim();
      a.removeAttribute('href');
      if (href.charAt(0) === '#' && href.length > 1) {
        a.setAttribute('data-dvp-anchor', href.substring(1));
        a.classList.add('dvp-link');
      } else if (OPENABLE.test(href)) {
        a.setAttribute('data-dvp-href', href);
        a.classList.add('dvp-link');
      }
    });
    root.querySelectorAll('iframe, script, object, embed, form, input, button, textarea, select')
      .forEach(function (e) { e.remove(); });
  }

  function scrollToAnchor(name) {
    var target = document.getElementById(name) || document.getElementsByName(name)[0];
    if (target) { target.scrollIntoView({ block: 'start' }); }
  }

  document.addEventListener('click', function (event) {
    var link = event.target && event.target.closest ? event.target.closest('a.dvp-link') : null;
    if (!link) { return; }
    event.preventDefault();
    var href = link.getAttribute('data-dvp-href');
    if (href) {
      post({ event: 'link', url: href });
    } else {
      scrollToAnchor(link.getAttribute('data-dvp-anchor'));
    }
  });

  function waitForImages(root) {
    return Promise.all(Array.prototype.map.call(root.querySelectorAll('img'), function (img) {
      return img.decode ? img.decode().catch(function () {}) : Promise.resolve();
    }));
  }

  // ---- Text --------------------------------------------------------------
  // Page text is the page's text nodes in order, with a newline between
  // blocks. Search offsets from the host refer to this text, so highlighting
  // walks the same nodes.
  var BLOCK = /^(P|H[1-6]|LI|TD|TH|TR|TABLE|DIV|SECTION|ARTICLE|HEADER|FOOTER|UL|OL)$/;

  function blockOf(node) {
    var e = node.parentElement;
    while (e && !BLOCK.test(e.tagName)) { e = e.parentElement; }
    return e;
  }

  function pageMap(section) {
    var walker = document.createTreeWalker(section, NodeFilter.SHOW_TEXT);
    var segments = [];
    var text = '';
    var lastBlock = null;
    for (var node = walker.nextNode(); node; node = walker.nextNode()) {
      if (!node.data) { continue; }
      var block = blockOf(node);
      if (lastBlock && block !== lastBlock && text && text.charAt(text.length - 1) !== '\n') {
        text += '\n';
      }
      segments.push({ node: node, start: text.length });
      text += node.data;
      lastBlock = block;
    }
    return { text: text, segments: segments };
  }

  function clearHighlights() {
    document.querySelectorAll('#body mark.dvp-hit').forEach(function (mark) {
      var parent = mark.parentNode;
      while (mark.firstChild) { parent.insertBefore(mark.firstChild, mark); }
      parent.removeChild(mark);
      parent.normalize();
    });
  }

  function highlight(args) {
    clearHighlights();
    var style = document.getElementById('dvp-highlight-style');
    style.textContent =
      'mark.dvp-hit{background:' + args.color + ';color:inherit;padding:0}' +
      'mark.dvp-hit.dvp-current{background:' + args.activeColor + '}';
    var list = pages();
    var byPage = {};
    args.matches.forEach(function (m, index) {
      (byPage[m.page] = byPage[m.page] || []).push({ start: m.start, end: m.end, index: index });
    });
    Object.keys(byPage).forEach(function (key) {
      var section = list[Number(key)];
      if (!section) { return; }
      var map = pageMap(section);
      // From the end, so splitting a node keeps earlier offsets valid.
      byPage[key].sort(function (a, b) { return b.start - a.start; }).forEach(function (m) {
        for (var s = map.segments.length - 1; s >= 0; s--) {
          var seg = map.segments[s];
          var a = Math.max(m.start, seg.start) - seg.start;
          var b = Math.min(m.end, seg.start + seg.node.data.length) - seg.start;
          if (b <= a) { continue; }
          var node = seg.node;
          if (b < node.data.length) { node.splitText(b); }
          var middle = a > 0 ? node.splitText(a) : node;
          var mark = document.createElement('mark');
          mark.className = 'dvp-hit' + (m.index === args.current ? ' dvp-current' : '');
          mark.setAttribute('data-match', String(m.index));
          middle.parentNode.insertBefore(mark, middle);
          mark.appendChild(middle);
        }
      });
    });
    return null;
  }

  // ---- Layout, zoom and scrolling -----------------------------------------
  // Fits the page's width; side by side, the whole page.
  function fitScale() {
    if (!pageWidth) { return 1; }
    var scale = (window.innerWidth - 2 * PAGE_GAP) / pageWidth;
    if (horizontal && pageHeight) {
      scale = Math.min(scale, (window.innerHeight - 2 * PAGE_GAP) / pageHeight);
    }
    // The minimum applies to the user's zoom, not to fitting: on iOS the
    // first fit can run before the view has its final width.
    return Math.min(maxZoom, 1, scale);
  }

  function scrollToPage(page) {
    page.scrollIntoView(horizontal ? { block: 'start', inline: 'start' } : { block: 'start' });
  }

  // zoom is absolute: 1 shows one CSS pixel per logical pixel.
  function applyZoom(value) {
    var w = wrapper();
    if (!w) { return; }
    zoom = value;
    w.style.zoom = String(zoom);
    post({ event: 'zoom', zoom: zoom });
    reportLayout();
  }

  function pageInView() {
    var list = pages();
    var middle = (horizontal ? window.innerWidth : window.innerHeight) / 2;
    var best = 0;
    for (var i = 0; i < list.length; i++) {
      var rect = list[i].getBoundingClientRect();
      if ((horizontal ? rect.left : rect.top) <= middle) { best = i; } else { break; }
    }
    return best;
  }

  // Visible page rectangles in viewport CSS pixels (logical pixels), for
  // page overlays drawn by the host.
  function reportLayout() {
    if (!trackLayout) { return; }
    var list = pages();
    var visible = [];
    for (var i = 0; i < list.length; i++) {
      var r = list[i].getBoundingClientRect();
      if (r.bottom > 0 && r.top < window.innerHeight && r.right > 0 && r.left < window.innerWidth) {
        visible.push({ index: i, left: r.left, top: r.top, width: r.width, height: r.height });
      }
    }
    var json = JSON.stringify(visible);
    if (json !== lastLayout) {
      lastLayout = json;
      post({ event: 'layout', pages: visible });
    }
  }

  function reportPage() {
    scrollQueued = false;
    var index = pageInView();
    if (index !== currentPage) {
      currentPage = index;
      post({ event: 'page', index: index });
    }
    reportLayout();
  }

  window.addEventListener('scroll', function () {
    if (!scrollQueued) {
      scrollQueued = true;
      window.requestAnimationFrame(reportPage);
    }
  }, { passive: true });

  window.addEventListener('resize', function () {
    if (fitted) { applyZoom(fitScale()); }
    reportPage();
  });

  // ---- Calls ---------------------------------------------------------------
  var calls = {
    append: function (args) {
      chunks.push(args.data);
      return null;
    },

    render: function (args) {
      if (typeof args.minZoom === 'number') { minZoom = args.minZoom; }
      if (typeof args.maxZoom === 'number') { maxZoom = args.maxZoom; }
      var body = document.getElementById('body');
      var styles = document.getElementById('styles');
      return docx.renderAsync(bytesFromChunks(), body, styles, {
        inWrapper: true, breakPages: true, ignoreLastRenderedPageBreak: false,
        useBase64URL: true, renderAltChunks: false, renderChanges: false,
        renderComments: false, experimental: false, debug: false
      }).then(function () {
        neutralise(body);
        return Promise.all([document.fonts ? document.fonts.ready : null, waitForImages(body)]);
      }).then(function () {
        var sizes = Array.prototype.map.call(pages(), function (p) {
          return { width: p.offsetWidth, height: p.offsetHeight };
        });
        pageWidth = sizes.reduce(function (max, s) { return Math.max(max, s.width); }, 0);
        pageHeight = sizes.reduce(function (max, s) { return Math.max(max, s.height); }, 0);
        fitted = true;
        applyZoom(fitScale());
        currentPage = -1;
        reportPage();
        return { pages: sizes };
      });
    },

    text: function () {
      return Array.prototype.map.call(pages(), function (section) { return pageMap(section).text; });
    },

    highlight: highlight,

    trackLayout: function (args) {
      trackLayout = !!args.enabled;
      lastLayout = '';
      reportLayout();
      return null;
    },

    goToMatch: function (args) {
      var mark = document.querySelector('#body mark.dvp-hit[data-match="' + Number(args.index) + '"]');
      if (mark) { mark.scrollIntoView({ block: 'center', inline: 'center' }); }
      return null;
    },

    goToPage: function (args) {
      var page = pages()[args.index];
      if (page) { scrollToPage(page); }
      return null;
    },

    setDirection: function (args) {
      var anchor = pageInView();
      horizontal = !!args.horizontal;
      document.body.classList.toggle('dvp-horizontal', horizontal);
      if (fitted) { applyZoom(fitScale()); }
      var page = pages()[anchor];
      if (page) { scrollToPage(page); }
      reportPage();
      return null;
    },

    setZoom: function (args) {
      var anchor = pageInView();
      fitted = false;
      applyZoom(args.zoom);
      var page = pages()[anchor];
      if (page) { scrollToPage(page); }
      return null;
    },

    thumbnail: function (args) {
      var page = pages()[args.index];
      if (!page) { throw new RangeError('page'); }
      var rect = page.getBoundingClientRect();
      var scale = Math.min(args.maxWidth / rect.width, args.maxHeight / rect.height);
      return html2canvas(page, {
        scale: scale, backgroundColor: '#ffffff', logging: false,
        useCORS: false, allowTaint: false, imageTimeout: 0,
        windowWidth: Math.ceil(rect.width) + 64, windowHeight: Math.ceil(rect.height) + 64
      }).then(function (canvas) {
        return canvas.toDataURL('image/png').split(',')[1];
      });
    }
  };

  window.dvpCall = function (json) {
    var request = JSON.parse(json);
    var handler = calls[request.call];
    Promise.resolve().then(function () {
      if (!handler) { throw new TypeError('unknown call'); }
      return handler(request.args || {});
    }).then(function (result) {
      post({ id: request.id, ok: true, result: result === undefined ? null : result });
    }, function (error) {
      post({ id: request.id, ok: false, error: errorName(error) });
    });
  };

  // Web: the host posts the same JSON strings to this frame.
  window.addEventListener('message', function (event) {
    if (event.source === window.parent && typeof event.data === 'string' &&
        (window.location.origin === 'null' || event.origin === window.location.origin)) {
      window.dvpCall(event.data);
    }
  });

  post({ event: 'loaded' });
})();
