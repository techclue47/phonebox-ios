// Container queries for WebKit before iOS 16 (an iPhone SE or 6s on iOS 15), which has neither @container nor the
// cq units the widgets scale with. Loaded as a classic script before the rest; does nothing where they are supported.
//
// The panel's style sheets are read again as text (WebKit drops the rules it does not know), then:
//   - every Ncqw / Ncqh / Ncqi / Ncqb / Ncqmin / Ncqmax becomes calc(N * var(--cqw)) and the like;
//   - every rule inside @container (cond) also requires an ancestor marked data-cq~="cK" (K the query's number);
//   - @supports (… cq …) is taken as true.
// Each element a sheet gives container-type gets data-cqs; a ResizeObserver writes its content size into --pcqw/--pcqh
// and the numbers of the queries it meets into data-cq. Its children read the size as --cqw/--cqh, so the container's
// own declarations still use the container above it, as they should.
// Not exact: a rule is applied when any matching container is above the element, not only the nearest one.
(function () {
  'use strict';
  try {
    if (!window.CSS || typeof CSS.supports !== 'function' || CSS.supports('font-size', '1cqw')) return;
  } catch (_) { return; }
  window.__pbCqShim = true;

  var queries = [];      // index → [{ feature, op, value }]
  var containers = [];   // { sel, type: 'size' | 'inline-size' }
  var containerSels = {};

  // --- CSS text ---------------------------------------------------------------------------------------------------

  function skipString(t, i) { // t[i] is a quote; returns the index after the closing one
    var q = t[i]; i++;
    while (i < t.length) { var c = t[i]; if (c === '\\') { i += 2; continue; } i++; if (c === q) break; }
    return i;
  }

  // Top-level statements and blocks of a sheet or block body: [{ p: prelude, b: body or null }]
  function blocks(t) {
    var out = [], i = 0, n = t.length;
    while (i < n) {
      var s = i;
      while (i < n) {
        var c = t[i];
        if (c === '"' || c === "'") { i = skipString(t, i); continue; }
        if (c === '{' || c === ';') break;
        i++;
      }
      if (i >= n) { var rest = t.slice(s).trim(); if (rest) out.push({ p: rest, b: null }); break; }
      if (t[i] === ';') { out.push({ p: t.slice(s, i).trim(), b: null }); i++; continue; }
      var p = t.slice(s, i).trim(); i++;
      var d = 1, bs = i;
      while (i < n && d > 0) {
        var ch = t[i];
        if (ch === '"' || ch === "'") { i = skipString(t, i); continue; }
        if (ch === '{') d++; else if (ch === '}') d--;
        i++;
      }
      out.push({ p: p, b: t.slice(bs, d > 0 ? i : i - 1) });
    }
    return out;
  }

  function splitSelectors(sel) {
    var out = [], depth = 0, s = 0;
    for (var i = 0; i < sel.length; i++) {
      var c = sel[i];
      if (c === '"' || c === "'") { i = skipString(sel, i) - 1; continue; }
      if (c === '(' || c === '[') depth++;
      else if (c === ')' || c === ']') depth--;
      else if (c === ',' && depth === 0) { out.push(sel.slice(s, i).trim()); s = i + 1; }
    }
    out.push(sel.slice(s).trim());
    return out.filter(Boolean);
  }

  var PSEUDO_ELEMENT = /(::?(?:before|after|placeholder|first-line|first-letter|marker|selection|backdrop|-webkit-[\w-]+)(?:\([^)]*\))?)$/i;

  // sel, but only for an element with an ancestor that meets every query in ids
  function guard(sel, ids) {
    var cond = ids.map(function (id) { return ':where([data-cq~="c' + id + '"] *)'; }).join('');
    var m = PSEUDO_ELEMENT.exec(sel);
    if (m) {
      var base = sel.slice(0, m.index);
      if (!base || /[\s>+~]$/.test(base)) base += '*';
      return base + cond + m[1];
    }
    return sel + cond;
  }

  function parseQuery(text) {
    var conds = [];
    var parts = text.replace(/^[\w-]+\s+(?=\()/, '').split(/\)\s*and\s*\(/i);
    for (var i = 0; i < parts.length; i++) {
      var m = /^\(?\s*(min-|max-)?(width|height|inline-size|block-size|aspect-ratio|orientation)\s*:\s*([^)]+?)\s*\)?$/i.exec(parts[i].trim());
      if (!m) return null; // a query we cannot read never matches
      var feature = m[2].toLowerCase(), raw = m[3].trim(), value;
      if (feature === 'inline-size') feature = 'width';
      if (feature === 'block-size') feature = 'height';
      if (feature === 'orientation') value = raw.toLowerCase();
      else if (feature === 'aspect-ratio') {
        var r = raw.split('/');
        value = parseFloat(r[0]) / (r.length > 1 ? parseFloat(r[1]) : 1);
      } else {
        var px = /^(-?[\d.]+)(px|rem|em)?$/i.exec(raw);
        if (!px) return null;
        value = parseFloat(px[1]) * (px[2] && px[2].toLowerCase() !== 'px' ? 16 : 1);
      }
      if (typeof value === 'number' && isNaN(value)) return null;
      conds.push({ feature: feature, op: (m[1] || '').toLowerCase(), value: value });
    }
    return conds;
  }

  function units(t) {
    return t.replace(/(^|[^\w.-])(-?(?:\d+\.?\d*|\.\d+))cq(min|max|w|h|i|b)\b/g, function (_, pre, n, u) {
      var v = u === 'w' || u === 'i' ? 'var(--cqw)'
        : u === 'h' || u === 'b' ? 'var(--cqh)'
        : u === 'min' ? 'min(var(--cqw), var(--cqh))' : 'max(var(--cqw), var(--cqh))';
      return pre + 'calc(' + n + ' * ' + v + ')';
    });
  }

  function noteContainer(sel, body) {
    var m = /(?:^|[;\s{])container-type\s*:\s*(size|inline-size)/i.exec(body)
      || /(?:^|[;\s{])container\s*:\s*(?:[^;/]*\/\s*)?(size|inline-size)/i.exec(body);
    if (!m) return;
    splitSelectors(sel).forEach(function (s) {
      if (PSEUDO_ELEMENT.test(s)) return;
      var key = s + '|' + m[1];
      if (containerSels[key]) return;
      containerSels[key] = true;
      containers.push({ sel: s, type: m[1].toLowerCase() });
    });
  }

  function transform(t, ids) {
    return blocks(t).map(function (r) {
      var p = r.p;
      if (r.b === null) return p ? p + ';' : '';
      if (/^@container\b/i.test(p)) {
        var conds = parseQuery(p.replace(/^@container\s*/i, ''));
        var id = queries.length;
        queries.push(conds);
        return transform(r.b, ids.concat([id]));
      }
      if (/^@supports\b/i.test(p) && /\dcq|container/i.test(p)) return transform(r.b, ids);
      if (/^@(media|supports|layer|document)\b/i.test(p)) return p + '{' + transform(r.b, ids) + '}';
      if (/^@/.test(p)) return p + '{' + r.b + '}';
      noteContainer(p, r.b);
      var sel = ids.length ? splitSelectors(p).map(function (s) { return guard(s, ids); }).join(', ') : p;
      return sel + '{' + r.b + '}';
    }).join('\n');
  }

  function convert(text) {
    return units(transform(text.replace(/\/\*[\s\S]*?\*\//g, ''), []));
  }

  // --- containers -------------------------------------------------------------------------------------------------

  var BASE = ':root{--cqw:1vw;--cqh:1vh;--pcqw:1vw;--pcqh:1vh}'
    + '[data-cqs]>*,[data-cqs]::before,[data-cqs]::after{--cqw:var(--pcqw);--cqh:var(--pcqh)}';

  var observed = typeof WeakMap === 'function' ? new WeakMap() : null;
  var ro = typeof ResizeObserver === 'function' ? new ResizeObserver(function (entries) {
    for (var i = 0; i < entries.length; i++) update(entries[i].target, entries[i].contentRect);
  }) : null;

  function meets(conds, type, w, h) {
    if (!conds) return false;
    for (var i = 0; i < conds.length; i++) {
      var c = conds[i], v;
      if (type === 'inline-size' && c.feature !== 'width') return false; // no block size to ask about
      if (c.feature === 'width') v = w;
      else if (c.feature === 'height') v = h;
      else if (c.feature === 'aspect-ratio') v = h > 0 ? w / h : 0;
      else if (c.feature === 'orientation') { if ((h >= w ? 'portrait' : 'landscape') !== c.value) return false; continue; }
      if (c.op === 'min-' ? v < c.value : c.op === 'max-' ? v > c.value : v !== c.value) return false;
    }
    return true;
  }

  function update(el, rect) {
    var type = observed && observed.get(el);
    if (!type) return;
    var w = rect.width, h = rect.height;
    el.style.setProperty('--pcqw', (w / 100) + 'px');
    if (type === 'size') el.style.setProperty('--pcqh', (h / 100) + 'px');
    var hits = [];
    for (var i = 0; i < queries.length; i++) if (meets(queries[i], type, w, h)) hits.push('c' + i);
    var v = hits.join(' ');
    if (el.getAttribute('data-cq') !== v) el.setAttribute('data-cq', v);
  }

  function track(el, type) {
    if (!observed || !ro) return;
    var had = observed.get(el);
    if (had === type || had === 'size') return;
    observed.set(el, type);
    el.setAttribute('data-cqs', type);
    if (type === 'inline-size') el.style.removeProperty('--pcqh');
    ro.observe(el);
  }

  function scan(root) {
    if (!root || root.nodeType !== 1) return;
    for (var i = 0; i < containers.length; i++) {
      var c = containers[i];
      try {
        if (root.matches(c.sel)) track(root, c.type);
        var list = root.querySelectorAll(c.sel);
        for (var j = 0; j < list.length; j++) track(list[j], c.type);
      } catch (_) { /* a selector this WebKit cannot read */ }
    }
  }

  var pending = [];
  var scheduled = false;
  function later(el) {
    pending.push(el);
    if (scheduled) return;
    scheduled = true;
    requestAnimationFrame(function () {
      scheduled = false;
      var list = pending; pending = [];
      for (var i = 0; i < list.length; i++) if (list[i].isConnected) scan(list[i]);
    });
  }

  function watch() {
    scan(document.documentElement);
    new MutationObserver(function (records) {
      for (var i = 0; i < records.length; i++) {
        var r = records[i];
        if (r.type === 'attributes') { later(r.target); continue; }
        for (var j = 0; j < r.addedNodes.length; j++) if (r.addedNodes[j].nodeType === 1) later(r.addedNodes[j]);
        for (var k = 0; k < r.removedNodes.length; k++) {
          var gone = r.removedNodes[k];
          if (gone.nodeType !== 1 || !ro) continue;
          if (gone.hasAttribute('data-cqs')) ro.unobserve(gone);
          var inner = gone.querySelectorAll('[data-cqs]');
          for (var m = 0; m < inner.length; m++) ro.unobserve(inner[m]);
        }
      }
    }).observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['class'] });
  }

  // --- style sheets -----------------------------------------------------------------------------------------------

  function addStyle(text, after) {
    var st = document.createElement('style');
    st.setAttribute('data-cq-shim', '');
    st.textContent = text;
    if (after && after.parentNode) after.parentNode.insertBefore(st, after.nextSibling);
    else (document.head || document.documentElement).appendChild(st);
    return st;
  }

  addStyle(BASE);
  window.__pbCqConvert = convert; // for checking a sheet by hand from Safari's inspector

  var SKIP_SCALE = /^(inherit|initial|unset|revert|revert-layer|xx-small|x-small|small|medium|large|x-large|xx-large|smaller|larger|-?\d*\.?\d+(em|%))$/i;
  function scaleFonts(rules) { // as appearance.js's scaleRuleList
    if (!rules) return;
    for (var i = 0; i < rules.length; i++) {
      var rule = rules[i];
      if (rule.cssRules) scaleFonts(rule.cssRules);
      var size = rule.style && rule.style.fontSize;
      if (!size || size.indexOf('--widget-font-scale') >= 0 || SKIP_SCALE.test(size.trim())) continue;
      if (rule.selectorText && /^(?:html|body|:root)(?:[\s,{[]|$)/i.test(rule.selectorText.trim())) continue;
      rule.style.setProperty('font-size', 'calc((' + size + ') * var(--widget-font-scale, 1))', rule.style.getPropertyPriority('font-size'));
    }
  }

  function loadSheets() {
    var links = Array.prototype.slice.call(document.querySelectorAll('link[rel~="stylesheet"][href]'));
    var styles = Array.prototype.slice.call(document.querySelectorAll('style:not([data-cq-shim])'));
    styles.forEach(function (st) {
      var t = st.textContent;
      if (/@container|\dcq|container-type/.test(t)) st.textContent = convert(t);
    });
    return Promise.all(links.map(function (link) {
      return fetch(link.href).then(function (res) { return res.text(); }).then(function (t) {
        if (!/@container|\dcq|container-type/.test(t)) return;
        var st = addStyle(convert(t), link);
        // appearance.js scales the font sizes of style.css and controls.css by the widget font scale, through the
        // <link> sheets this replaces: do the same here
        if (/\/(?:style|controls)\.css(?:[?#]|$)/i.test(link.href)) { try { scaleFonts(st.sheet.cssRules); } catch (_) {} }
        link.parentNode && link.parentNode.removeChild(link);
      }).catch(function (e) { console.warn('cq-shim: ' + link.href + ': ' + e); });
    }));
  }

  function start() { loadSheets().then(watch, watch); }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start);
  else start();
})();
