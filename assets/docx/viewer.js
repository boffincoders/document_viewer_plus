// document_viewer_plus DOCX viewer page.
//
// Runs inside a local WebView (Android, iOS, macOS) or an iframe (web) with a
// Content-Security-Policy that blocks network access and inline scripts.
// The host talks to it with dvpCall(json) and receives JSON messages:
//   responses {id, ok, result | error}  and events {event, ...}.
// Never send document text anywhere except back to the host.
'use strict';
(function () {
  var PAGE_GAP = 16;
  // How fast ctrl+wheel (trackpad pinch) zooms, per wheel delta pixel.
  var WHEEL_ZOOM_RATE = 0.01;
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

  // ---- Preparing the document ---------------------------------------------
  // docx-preview leaves out some things Word shows. They are put into the
  // document's XML before it renders: results of fields, page numbers,
  // headers and footers that a section takes from the one before it, page
  // breaks between sections, and bullets from symbol fonts.
  var W = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
  var XML_PART = /^word\/(document|header|footer|footnotes|endnotes|numbering)\d*\.xml$/;
  // Stand for the page number and the number of pages until pages exist.
  var PAGE_MARK = '';
  var TOTAL_MARK = '';
  // Characters of the Symbol and Wingdings fonts that lists use.
  var SYMBOLS = {
    f0b7: '•', f0a7: '▪', f0a8: '□', f06e: '■', f06f: '□', f06c: '●', f071: '❑', f072: '❒',
    f075: '◆', f076: '❖', f0d8: '➢', f0e0: '→', f0e8: '➔', f0fc: '✓', f0fb: '✗', f0fe: '☑',
    f02d: '–', f0b0: '°', f0a3: '≤', f0b3: '≥', f0b4: '×', f0ae: '→'
  };

  function tags(root, name) {
    return Array.prototype.slice.call(root.getElementsByTagNameNS(W, name));
  }

  function child(node, name) {
    for (var c = node.firstElementChild; c; c = c.nextElementSibling) {
      if (c.namespaceURI === W && c.localName === name) { return c; }
    }
    return null;
  }

  function attr(node, name) {
    return node ? node.getAttributeNS(W, name) || '' : '';
  }

  function symbols(text) {
    return text.replace(/[-]/g, function (c) {
      return SYMBOLS[c.charCodeAt(0).toString(16)] || '•';
    });
  }

  // A run whose field marks and text are together is dropped as a whole, so
  // each part gets a run of its own.
  function splitFieldRuns(xml) {
    tags(xml, 'fldChar').forEach(function (mark) {
      var run = mark.parentNode;
      if (!run || run.localName !== 'r') { return; }
      var parts = Array.prototype.filter.call(run.children, function (c) {
        return c.localName !== 'rPr';
      });
      if (parts.length < 2) { return; }
      var style = child(run, 'rPr');
      parts.forEach(function (part) {
        var single = xml.createElementNS(W, 'w:r');
        if (style) { single.appendChild(style.cloneNode(true)); }
        single.appendChild(part);
        run.parentNode.insertBefore(single, run);
      });
      run.parentNode.removeChild(run);
    });
  }

  function markFor(instruction) {
    var name = instruction.trim().split(/\s+/)[0].toUpperCase();
    return name === 'PAGE' ? PAGE_MARK : name === 'NUMPAGES' ? TOTAL_MARK : '';
  }

  // Puts a mark in place of the stored result of page number fields.
  function markPageFields(xml) {
    function setText(texts, mark) {
      texts.forEach(function (t, i) { t.textContent = i === 0 ? mark : ''; });
    }
    tags(xml, 'fldSimple').forEach(function (field) {
      var mark = markFor(attr(field, 'instr'));
      if (mark) { setText(tags(field, 't'), mark); }
    });
    tags(xml, 'p').forEach(function (p) {
      var instruction = null;
      var result = null;
      tags(p, 'r').forEach(function (run) {
        var kind = attr(child(run, 'fldChar'), 'fldCharType');
        if (kind === 'begin') {
          instruction = '';
          result = null;
        } else if (kind === 'separate') {
          result = [];
        } else if (kind === 'end') {
          var mark = markFor(instruction || '');
          if (mark && result && result.length) {
            setText(result, mark);
          } else if (mark) {
            var added = xml.createElementNS(W, 'w:r');
            var style = child(run, 'rPr');
            if (style) { added.appendChild(style.cloneNode(true)); }
            var text = added.appendChild(xml.createElementNS(W, 'w:t'));
            text.textContent = mark;
            run.parentNode.insertBefore(added, run);
          }
          instruction = null;
          result = null;
        } else if (result) {
          result = result.concat(tags(run, 't'));
        } else if (instruction !== null) {
          tags(run, 'instrText').forEach(function (t) { instruction += t.textContent; });
        }
      });
    });
  }

  function fixSections(xml) {
    var sections = tags(xml, 'sectPr').filter(function (s) {
      return s.parentNode.localName === 'body' || s.parentNode.localName === 'pPr';
    });
    for (var i = 1; i < sections.length; i++) {
      var before = sections[i - 1];
      var section = sections[i];
      ['headerReference', 'footerReference'].forEach(function (name) {
        var own = {};
        tags(section, name).forEach(function (r) { own[attr(r, 'type')] = true; });
        tags(before, name).forEach(function (r) {
          if (!own[attr(r, 'type')]) { section.insertBefore(r.cloneNode(true), section.firstChild); }
        });
      });
      var paragraph = before.parentNode.parentNode;
      var hasBreak = tags(paragraph, 'br').some(function (b) { return attr(b, 'type') === 'page'; });
      if (attr(child(section, 'type'), 'val') !== 'continuous' && !hasBreak) {
        var run = paragraph.appendChild(xml.createElementNS(W, 'w:r'));
        run.appendChild(xml.createElementNS(W, 'w:br')).setAttributeNS(W, 'w:type', 'page');
      }
    }
  }

  function fixBullets(xml) {
    tags(xml, 'lvlText').forEach(function (text) {
      var value = attr(text, 'val');
      var shown = symbols(value);
      if (shown === value) { return; }
      text.setAttributeNS(W, 'w:val', shown);
      var style = child(text.parentNode, 'rPr');
      var fonts = style && child(style, 'rFonts');
      if (fonts) { style.removeChild(fonts); }
    });
  }

  function prepare(blob) {
    return JSZip.loadAsync(blob).then(function (zip) {
      var names = Object.keys(zip.files).filter(function (n) { return XML_PART.test(n); });
      return Promise.all(names.map(function (name) {
        return zip.file(name).async('string').then(function (text) {
          var xml = new DOMParser().parseFromString(text, 'application/xml');
          if (xml.getElementsByTagName('parsererror').length) { return; }
          if (/numbering/.test(name)) {
            fixBullets(xml);
          } else {
            splitFieldRuns(xml);
            markPageFields(xml);
            if (/document/.test(name)) { fixSections(xml); }
          }
          zip.file(name, new XMLSerializer().serializeToString(xml));
        });
      })).then(function () {
        return zip.generateAsync({ type: 'blob', compression: 'DEFLATE', compressionOptions: { level: 1 } });
      });
      // A document this cannot read is left to the renderer, which reports it.
    }).catch(function () { return blob; });
  }

  function numberPages() {
    var list = pages();
    Array.prototype.forEach.call(list, function (section, index) {
      var walker = document.createTreeWalker(section, NodeFilter.SHOW_TEXT);
      for (var node = walker.nextNode(); node; node = walker.nextNode()) {
        if (node.data.indexOf(PAGE_MARK) >= 0 || node.data.indexOf(TOTAL_MARK) >= 0) {
          node.data = node.data.split(PAGE_MARK).join(String(index + 1))
            .split(TOTAL_MARK).join(String(list.length));
        }
      }
    });
  }

  // Office fonts are missing on phones and most browsers. Without a fallback
  // the browser picks a serif font for all of them.
  var SERIF = /times|cambria|georgia|garamond|palatino|antiqua|bookman|century|serif|roman|song|mincho/i;
  var MONO = /courier|consolas|mono|lucida console|menlo/i;

  function withFallback(family) {
    if (!family || /sans-serif|,\s*(serif|monospace)/.test(family) || /^(var\(|inherit|initial|unset)/.test(family)) {
      return family;
    }
    if (MONO.test(family)) { return family + ', "Courier New", monospace'; }
    if (SERIF.test(family) && !/sans/i.test(family)) { return family + ', "Times New Roman", serif'; }
    return family + ', Carlito, "Helvetica Neue", Arial, Roboto, sans-serif';
  }

  // The renderer writes the text format of the default paragraph style as
  // ".docx p, p.docx_normal span", which misses the text of paragraphs that
  // name no style. :where keeps the rule as weak as the document defaults.
  var DEFAULT_TEXT = /^\.docx p, (p\.docx_\S+ span)$/;

  function fixStyles() {
    function fix(style) {
      if (!style) { return; }
      if (style.fontFamily) { style.fontFamily = withFallback(style.fontFamily); }
      for (var i = 0; i < style.length; i++) {
        if (/^--.*font/i.test(style[i])) {
          style.setProperty(style[i], withFallback(style.getPropertyValue(style[i]).trim()));
        }
      }
    }
    document.querySelectorAll('#styles style').forEach(function (element) {
      Array.prototype.forEach.call(element.sheet ? element.sheet.cssRules : [], function (rule) {
        if (rule.type !== CSSRule.STYLE_RULE) { return; }
        var match = DEFAULT_TEXT.exec(rule.selectorText);
        if (match) {
          rule.selectorText = '.docx :where(p:not([class*="docx_"])) span, ' + match[1];
        }
        fix(rule.style);
      });
    });
    document.querySelectorAll('#body [style*="font-family"]').forEach(function (element) {
      fix(element.style);
    });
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
    // A WebView that is not on screen yet reports a 0×0 viewport. Fitting
    // that yields a negative scale, which macOS WKWebView applies. Wait for
    // a real width; the resize handler fits again.
    if (!pageWidth || window.innerWidth <= 2 * PAGE_GAP) { return 1; }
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
    var rect = pages().length ? pages()[index].getBoundingClientRect() : null;
    if (rect && rect.height) {
      post({ event: 'scroll', offset: -rect.top / rect.height });
    }
    reportLayout();
  }

  window.addEventListener('scroll', function () {
    if (!scrollQueued) {
      scrollQueued = true;
      window.requestAnimationFrame(reportPage);
    }
  }, { passive: true });

  // Selected text goes to the host, which offers it to the app.
  var selectionTimer = 0;
  var SELECTION_DELAY = 150;
  document.addEventListener('selectionchange', function () {
    window.clearTimeout(selectionTimer);
    selectionTimer = window.setTimeout(function () {
      post({ event: 'selection', text: String(window.getSelection() || '') });
    }, SELECTION_DELAY);
  });

  // Pinch and trackpad zoom. The page's own zoom stays inside minZoom and
  // maxZoom; fitting a narrow screen may still use a smaller scale. One
  // finger keeps scrolling (touch-action on the page).
  var pointers = {};
  var pointerCount = 0;
  var pinchDistance = 0;
  var pinchZoom = 1;

  function clampUserZoom(value) {
    var low = minZoom > 0 ? minZoom : 0;
    var high = maxZoom < low ? low : maxZoom;
    if (value < low) { return low; }
    if (value > high) { return high; }
    return value;
  }

  // Where the widest page starts, in document pixels, at zoom z. Stacked
  // pages are centered while they fit and start at the left edge once they
  // are wider than the view; side by side, the row grows from the corner.
  function pageLeft(z) {
    if (horizontal) { return 0; }
    return Math.max(0, (document.documentElement.clientWidth - pageWidth * z) / 2);
  }

  // Zooms to value and keeps the document point under (x, y), in viewport
  // pixels, where it was, so pinching and ctrl+wheel zoom toward the
  // fingers or the pointer rather than the top-left corner. Everything in
  // the wrapper scales with zoom from the top of the document, so only the
  // centering of narrow pages needs care; element rectangles are not read,
  // because engines report them differently under CSS zoom.
  function zoomAround(value, x, y) {
    var before = zoom;
    if (!before || !pageWidth) {
      applyZoom(value);
      return;
    }
    var px = (window.scrollX + x - pageLeft(before)) / before;
    var py = (window.scrollY + y) / before;
    applyZoom(value);
    window.scrollTo(pageLeft(zoom) + px * zoom - x, py * zoom - y);
  }

  function pointerMiddle() {
    var ids = Object.keys(pointers);
    var a = pointers[ids[0]];
    var b = pointers[ids[1]];
    return { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
  }

  function pointerSpan() {
    var ids = Object.keys(pointers);
    if (ids.length < 2) { return 0; }
    var a = pointers[ids[0]];
    var b = pointers[ids[1]];
    var dx = a.x - b.x;
    var dy = a.y - b.y;
    return Math.sqrt(dx * dx + dy * dy);
  }

  document.addEventListener('pointerdown', function (event) {
    if (event.pointerType === 'mouse') { return; }
    pointers[event.pointerId] = { x: event.clientX, y: event.clientY };
    pointerCount += 1;
    if (pointerCount === 2) {
      pinchDistance = pointerSpan();
      pinchZoom = zoom;
    }
  });

  document.addEventListener('pointermove', function (event) {
    if (!pointers[event.pointerId]) { return; }
    pointers[event.pointerId] = { x: event.clientX, y: event.clientY };
    if (pointerCount < 2 || pinchDistance <= 0) { return; }
    event.preventDefault();
    fitted = false;
    var middle = pointerMiddle();
    zoomAround(
      clampUserZoom(pinchZoom * pointerSpan() / pinchDistance),
      middle.x,
      middle.y
    );
  }, { passive: false });

  function endPointer(event) {
    if (!pointers[event.pointerId]) { return; }
    delete pointers[event.pointerId];
    pointerCount -= 1;
    if (pointerCount < 2) { pinchDistance = 0; }
  }

  // With two fingers down the pinch moves the page itself; stop the
  // browser from also scrolling it, or the zoom point drifts.
  document.addEventListener('touchmove', function (event) {
    if (event.touches.length > 1) { event.preventDefault(); }
  }, { passive: false });

  document.addEventListener('pointerup', endPointer);
  document.addEventListener('pointercancel', endPointer);

  document.addEventListener('wheel', function (event) {
    if (!event.ctrlKey || !pageWidth) { return; }
    event.preventDefault();
    fitted = false;
    zoomAround(
      clampUserZoom(zoom * Math.exp(-event.deltaY * WHEEL_ZOOM_RATE)),
      event.clientX,
      event.clientY
    );
  }, { passive: false });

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
      return prepare(bytesFromChunks()).then(function (blob) {
        return docx.renderAsync(blob, body, styles, {
          inWrapper: true, breakPages: true, ignoreLastRenderedPageBreak: false,
          useBase64URL: true, renderAltChunks: false, renderChanges: false,
          renderComments: false, experimental: false, debug: false
        });
      }).then(function () {
        neutralise(body);
        numberPages();
        fixStyles();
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
      var index = Number(args.index);
      var page = pages()[index];
      if (!page) { return null; }
      scrollToPage(page);
      // Publish the requested page here. macOS WKWebView does not always
      // deliver the scroll event that reportPage listens for, so the
      // indicator would otherwise stay on the previous page.
      if (index !== currentPage) {
        currentPage = index;
        post({ event: 'page', index: index });
      }
      reportLayout();
      return null;
    },

    // Paragraphs whose style is Title or Heading 1 to 9.
    headings: function () {
      var found = [];
      Array.prototype.forEach.call(pages(), function (section, index) {
        section.querySelectorAll('article p').forEach(function (p) {
          var match = /(?:^|[\s_])heading([1-9])(?:\s|$)/i.exec(p.className);
          var title = p.textContent.trim();
          if (match && title) {
            found.push({ level: Number(match[1]), title: title, page: index });
          }
        });
      });
      return found;
    },

    setSelectable: function (args) {
      var value = args.enabled ? '' : 'none';
      document.body.style.webkitUserSelect = value;
      document.body.style.userSelect = value;
      return null;
    },

    restore: function (args) {
      if (typeof args.zoom === 'number') {
        fitted = false;
        applyZoom(args.zoom);
      }
      var page = pages()[Number(args.index)];
      if (!page) { return null; }
      scrollToPage(page);
      var rect = page.getBoundingClientRect();
      window.scrollBy(0, rect.top + Number(args.offset) * rect.height);
      reportPage();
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
