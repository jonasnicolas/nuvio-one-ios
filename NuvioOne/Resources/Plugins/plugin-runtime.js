// Homeyo plugin runtime prelude (JavaScriptCore).
// Mirrors the source's PluginRuntime.kt environment for Nuvio JS scrapers:
// console, fetch (native, never throws: network errors give {ok:false,
// status:0}), AbortController, atob/btoa, URL + URLSearchParams, cheerio
// (load/$, a compact HTML parser + selector engine here instead of the
// source's Jsoup bridge), require for cheerio / crypto-js only, setTimeout,
// and the source's Array/Object/String polyfills.
// Native bridges installed by Swift before this file runs:
//   __native_log(level, message)
//   __native_fetch(url, method, headersJSON, textBody|null, base64Body|null, follow, callback(json))
//   __native_url(url, base|null) -> JSON | null
//   __native_timeout(ms, callback)
(function (g) {
  'use strict';
  g.global = g; g.window = g; g.self = g;

  // ---------------------------------------------------------- console
  function fmt(args) {
    return Array.prototype.map.call(args, function (a) {
      if (typeof a === 'string') return a;
      try { return JSON.stringify(a); } catch (e) { return String(a); }
    }).join(' ');
  }
  g.console = {
    log: function () { __native_log('log', fmt(arguments)); },
    info: function () { __native_log('info', fmt(arguments)); },
    warn: function () { __native_log('warn', fmt(arguments)); },
    error: function () { __native_log('error', fmt(arguments)); },
    debug: function () { __native_log('debug', fmt(arguments)); }
  };

  // ---------------------------------------------------------- polyfills
  if (!Array.prototype.flat) {
    Array.prototype.flat = function (depth) {
      depth = depth === undefined ? 1 : depth;
      return depth < 1 ? this.slice() : this.reduce(function (acc, v) {
        return acc.concat(Array.isArray(v) ? v.flat(depth - 1) : v);
      }, []);
    };
  }
  if (!Array.prototype.flatMap) {
    Array.prototype.flatMap = function (fn, thisArg) { return this.map(fn, thisArg).flat(1); };
  }
  if (!Object.entries) Object.entries = function (o) { return Object.keys(o).map(function (k) { return [k, o[k]]; }); };
  if (!Object.fromEntries) {
    Object.fromEntries = function (it) { var o = {}; Array.from(it).forEach(function (p) { o[p[0]] = p[1]; }); return o; };
  }
  if (!String.prototype.replaceAll) {
    String.prototype.replaceAll = function (s, r) {
      return s instanceof RegExp ? this.replace(s, r) : this.split(s).join(r);
    };
  }

  // ---------------------------------------------------------- timers
  g.setTimeout = function (fn, ms) {
    var args = Array.prototype.slice.call(arguments, 2);
    __native_timeout(Math.max(0, ms || 0), function () { fn.apply(null, args); });
    return 0;
  };
  g.clearTimeout = function () {};

  // ---------------------------------------------------------- base64
  var B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  g.btoa = function (input) {
    var str = String(input), out = '', i = 0;
    while (i < str.length) {
      var a = str.charCodeAt(i++), b = str.charCodeAt(i++), c = str.charCodeAt(i++);
      var t = (a << 16) | ((b || 0) << 8) | (c || 0);
      out += B64[(t >> 18) & 63] + B64[(t >> 12) & 63] +
        (isNaN(b) ? '=' : B64[(t >> 6) & 63]) + (isNaN(c) ? '=' : B64[t & 63]);
    }
    return out;
  };
  g.atob = function (input) {
    var str = String(input).replace(/[^A-Za-z0-9+/]/g, ''), out = '', buf = 0, bits = 0;
    for (var i = 0; i < str.length; i++) {
      buf = (buf << 6) | B64.indexOf(str[i]); bits += 6;
      if (bits >= 8) { bits -= 8; out += String.fromCharCode((buf >> bits) & 255); }
    }
    return out;
  };
  function bytesToB64(bytes) {
    var s = '';
    for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
    return g.btoa(s);
  }
  function b64ToBuffer(b64) {
    var s = g.atob(b64 || ''), bytes = new Uint8Array(s.length);
    for (var i = 0; i < s.length; i++) bytes[i] = s.charCodeAt(i);
    return bytes.buffer;
  }

  // ---------------------------------------------------------- URLSearchParams / URL
  function URLSearchParams(init) {
    this._list = [];
    if (!init) return;
    if (typeof init === 'string') {
      init.replace(/^\?/, '').split('&').forEach(function (pair) {
        if (!pair) return;
        var i = pair.indexOf('=');
        var k = i < 0 ? pair : pair.slice(0, i), v = i < 0 ? '' : pair.slice(i + 1);
        this._list.push([decode(k), decode(v)]);
      }, this);
    } else if (init instanceof URLSearchParams) {
      this._list = init._list.slice();
    } else if (Array.isArray(init)) {
      init.forEach(function (p) { this._list.push([String(p[0]), String(p[1])]); }, this);
    } else if (typeof init === 'object') {
      Object.keys(init).forEach(function (k) { this._list.push([k, String(init[k])]); }, this);
    }
  }
  function decode(s) { try { return decodeURIComponent(s.replace(/\+/g, ' ')); } catch (e) { return s; } }
  function encode(s) {
    return encodeURIComponent(s).replace(/%20/g, '+').replace(/[!'()~]/g, function (c) {
      return '%' + c.charCodeAt(0).toString(16).toUpperCase();
    });
  }
  URLSearchParams.prototype = {
    append: function (k, v) { this._list.push([String(k), String(v)]); },
    set: function (k, v) { this.delete(k); this._list.push([String(k), String(v)]); },
    get: function (k) { for (var i = 0; i < this._list.length; i++) if (this._list[i][0] === k) return this._list[i][1]; return null; },
    getAll: function (k) { return this._list.filter(function (p) { return p[0] === k; }).map(function (p) { return p[1]; }); },
    has: function (k) { return this._list.some(function (p) { return p[0] === k; }); },
    delete: function (k) { this._list = this._list.filter(function (p) { return p[0] !== k; }); },
    forEach: function (fn, thisArg) { this._list.forEach(function (p) { fn.call(thisArg, p[1], p[0], this); }, this); },
    keys: function () { return this._list.map(function (p) { return p[0]; })[Symbol.iterator](); },
    values: function () { return this._list.map(function (p) { return p[1]; })[Symbol.iterator](); },
    entries: function () { return this._list.map(function (p) { return [p[0], p[1]]; })[Symbol.iterator](); },
    toString: function () { return this._list.map(function (p) { return encode(p[0]) + '=' + encode(p[1]); }).join('&'); }
  };
  URLSearchParams.prototype[Symbol.iterator] = URLSearchParams.prototype.entries;
  g.URLSearchParams = URLSearchParams;

  function URL(url, base) {
    var parsed = __native_url(String(url), base === undefined || base === null ? null : String(base));
    if (!parsed) throw new TypeError('Invalid URL: ' + url);
    var p = JSON.parse(parsed);
    this.protocol = p.protocol; this.hostname = p.hostname; this.port = p.port;
    this.pathname = p.pathname || '/'; this.hash = p.hash || '';
    this.username = p.username || ''; this.password = p.password || '';
    this.searchParams = new URLSearchParams(p.search || '');
  }
  Object.defineProperties(URL.prototype, {
    host: { get: function () { return this.hostname + (this.port ? ':' + this.port : ''); } },
    origin: { get: function () { return this.protocol + '//' + this.host; } },
    search: {
      get: function () { var s = this.searchParams.toString(); return s ? '?' + s : ''; },
      set: function (v) { this.searchParams = new URLSearchParams(String(v)); }
    },
    href: {
      get: function () {
        var auth = this.username ? this.username + (this.password ? ':' + this.password : '') + '@' : '';
        return this.protocol + '//' + auth + this.host + this.pathname + this.search + this.hash;
      }
    }
  });
  URL.prototype.toString = function () { return this.href; };
  URL.prototype.toJSON = function () { return this.href; };
  g.URL = URL;

  // ---------------------------------------------------------- fetch
  function Headers(init) {
    this._map = {};
    if (init instanceof Headers) init.forEach(function (v, k) { this.set(k, v); }, this);
    else if (Array.isArray(init)) init.forEach(function (p) { this.set(p[0], p[1]); }, this);
    else if (init) Object.keys(init).forEach(function (k) { this.set(k, init[k]); }, this);
  }
  Headers.prototype = {
    get: function (k) { var v = this._map[String(k).toLowerCase()]; return v === undefined ? null : v; },
    set: function (k, v) { this._map[String(k).toLowerCase()] = String(v); },
    append: function (k, v) { var key = String(k).toLowerCase(); this._map[key] = this._map[key] ? this._map[key] + ', ' + v : String(v); },
    has: function (k) { return String(k).toLowerCase() in this._map; },
    delete: function (k) { delete this._map[String(k).toLowerCase()]; },
    forEach: function (fn, thisArg) { Object.keys(this._map).forEach(function (k) { fn.call(thisArg, this._map[k], k, this); }, this); },
    entries: function () { return Object.keys(this._map).map(function (k) { return [k, this._map[k]]; }, this)[Symbol.iterator](); }
  };
  g.Headers = Headers;

  function AbortSignal() { this.aborted = false; this.reason = undefined; this.onabort = null; }
  AbortSignal.prototype.addEventListener = function (type, fn) { if (type === 'abort') this.onabort = fn; };
  AbortSignal.prototype.removeEventListener = function () {};
  AbortSignal.timeout = function (ms) { var c = new AbortController(); g.setTimeout(function () { c.abort(); }, ms); return c.signal; };
  function AbortController() { this.signal = new AbortSignal(); }
  AbortController.prototype.abort = function (reason) {
    if (this.signal.aborted) return;
    this.signal.aborted = true; this.signal.reason = reason;
    if (typeof this.signal.onabort === 'function') this.signal.onabort();
  };
  g.AbortController = AbortController;
  g.AbortSignal = AbortSignal;

  function Response(r) {
    this.ok = !!r.ok; this.status = r.status || 0; this.statusText = r.statusText || '';
    this.url = r.url || ''; this.truncated = !!r.truncated; this.redirected = !!r.redirected;
    this.headers = new Headers(r.headers || {});
    this._text = r.text || ''; this._b64 = r.base64 || '';
  }
  Response.prototype = {
    text: function () { return Promise.resolve(this._text); },
    json: function () { try { return Promise.resolve(JSON.parse(this._text)); } catch (e) { return Promise.resolve(null); } },
    arrayBuffer: function () { return Promise.resolve(b64ToBuffer(this._b64)); },
    clone: function () { return this; }
  };

  g.fetch = function (input, opts) {
    opts = opts || {};
    var url = typeof input === 'string' ? input : (input && input.url) || String(input);
    var headers = {};
    var h = opts.headers || (input && input.headers);
    if (h instanceof Headers) h.forEach(function (v, k) { headers[k] = v; });
    else if (Array.isArray(h)) h.forEach(function (p) { headers[p[0]] = String(p[1]); });
    else if (h) Object.keys(h).forEach(function (k) { headers[k] = String(h[k]); });
    var text = null, b64 = null, body = opts.body;
    if (body !== undefined && body !== null) {
      if (typeof body === 'string') text = body;
      else if (body instanceof URLSearchParams) text = body.toString();
      else if (body instanceof ArrayBuffer) b64 = bytesToB64(new Uint8Array(body));
      else if (ArrayBuffer.isView(body)) b64 = bytesToB64(new Uint8Array(body.buffer, body.byteOffset, body.byteLength));
      else text = typeof body === 'object' ? JSON.stringify(body) : String(body);
    }
    var signal = opts.signal;
    return new Promise(function (resolve, reject) {
      if (signal && signal.aborted) { reject(new Error('Aborted')); return; }
      if (signal) signal.onabort = function () { reject(new Error('Aborted')); };
      __native_fetch(url, String(opts.method || 'GET').toUpperCase(), JSON.stringify(headers), text, b64,
        opts.redirect !== 'manual', function (json) {
          var r;
          try { r = JSON.parse(json); } catch (e) { r = { ok: false, status: 0 }; }
          resolve(new Response(r));
        });
    });
  };

  // ---------------------------------------------------------- cheerio (compact)
  var VOID = /^(area|base|br|col|embed|hr|img|input|link|meta|param|source|track|wbr)$/i;
  var RAW = /^(script|style|textarea|title)$/i;
  function decodeEntities(s) {
    return s.replace(/&(#x[0-9a-f]+|#\d+|amp|lt|gt|quot|apos|nbsp|#39);/gi, function (m, e) {
      var l = e.toLowerCase();
      if (l === 'amp') return '&'; if (l === 'lt') return '<'; if (l === 'gt') return '>';
      if (l === 'quot') return '"'; if (l === 'apos' || l === '#39') return "'"; if (l === 'nbsp') return ' ';
      if (l[1] === 'x') return String.fromCharCode(parseInt(l.slice(2), 16));
      return String.fromCharCode(parseInt(l.slice(1), 10));
    });
  }
  function node(type, name, parent) {
    return { type: type, name: name, attribs: {}, children: [], parent: parent, data: '' };
  }
  function parseHTML(html) {
    var root = node('root', 'root', null), cur = root, i = 0, len = html.length;
    var tagRe = /<\/?([a-zA-Z][\w:-]*)((?:\s+[^\s"'>\/=]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+))?)*)\s*(\/?)>/g;
    var attrRe = /([^\s"'>\/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?/g;
    while (i < len) {
      if (html.startsWith('<!--', i)) { var end = html.indexOf('-->', i + 4); i = end < 0 ? len : end + 3; continue; }
      if (html[i] === '<' && html[i + 1] === '!') { var e2 = html.indexOf('>', i); i = e2 < 0 ? len : e2 + 1; continue; }
      tagRe.lastIndex = i;
      var m = html[i] === '<' ? tagRe.exec(html) : null;
      if (m && m.index === i) {
        var name = m[1].toLowerCase();
        if (m[0][1] === '/') {
          for (var p = cur; p && p.type !== 'root'; p = p.parent) {
            if (p.name === name) { cur = p.parent; break; }
          }
        } else {
          var el = node('tag', name, cur);
          var a; attrRe.lastIndex = 0;
          while ((a = attrRe.exec(m[2])) !== null) {
            var v = a[2] !== undefined ? a[2] : a[3] !== undefined ? a[3] : a[4] !== undefined ? a[4] : '';
            el.attribs[a[1].toLowerCase()] = decodeEntities(v);
          }
          cur.children.push(el);
          if (RAW.test(name)) {
            var close = html.toLowerCase().indexOf('</' + name, tagRe.lastIndex);
            var inner = html.slice(tagRe.lastIndex, close < 0 ? len : close);
            if (inner) { var t = node('text', '#text', el); t.data = name === 'title' || name === 'textarea' ? decodeEntities(inner) : inner; el.children.push(t); }
            var gt = close < 0 ? len : html.indexOf('>', close);
            i = gt < 0 ? len : gt + 1;
            continue;
          }
          if (!m[3] && !VOID.test(name)) cur = el;
        }
        i = tagRe.lastIndex;
      } else {
        var next = html.indexOf('<', i + 1);
        if (next < 0) next = len;
        var text = html.slice(i, next);
        if (text) { var tn = node('text', '#text', cur); tn.data = decodeEntities(text); cur.children.push(tn); }
        i = next;
      }
    }
    return root;
  }
  function textOf(n) {
    if (n.type === 'text') return n.data;
    return n.children.map(textOf).join('');
  }
  function htmlOf(n) {
    if (n.type === 'text') return n.data;
    var inner = n.children.map(htmlOf).join('');
    if (n.type === 'root') return inner;
    var attrs = Object.keys(n.attribs).map(function (k) { return ' ' + k + '="' + n.attribs[k].replace(/"/g, '&quot;') + '"'; }).join('');
    return VOID.test(n.name) ? '<' + n.name + attrs + '>' : '<' + n.name + attrs + '>' + inner + '</' + n.name + '>';
  }
  function elements(n) { return n.children.filter(function (c) { return c.type === 'tag'; }); }
  function descendants(n, out) {
    out = out || [];
    elements(n).forEach(function (c) { out.push(c); descendants(c, out); });
    return out;
  }

  // Selector: groups ",", combinators " " and ">" "+" "~", compounds of
  // tag, #id, .class, [attr], [attr=|*=|^=|$=|~=v], :contains(), :first,
  // :last, :first-child, :last-child, :eq(n), :nth-child(n), :not(simple).
  function parseCompound(s) {
    var c = { tag: null, id: null, classes: [], attrs: [], pseudos: [] }, re = /^\s*/, m;
    var rest = s;
    var tm = /^(\*|[a-zA-Z][\w-]*)/.exec(rest);
    if (tm) { c.tag = tm[1] === '*' ? null : tm[1].toLowerCase(); rest = rest.slice(tm[0].length); }
    while (rest.length) {
      if ((m = /^#([\w-]+)/.exec(rest))) { c.id = m[1]; }
      else if ((m = /^\.([\w-]+)/.exec(rest))) { c.classes.push(m[1]); }
      else if ((m = /^\[\s*([\w:-]+)\s*(?:([*^$~|]?=)\s*(?:"([^"]*)"|'([^']*)'|([^\]\s]*)))?\s*\]/.exec(rest))) {
        c.attrs.push({ name: m[1].toLowerCase(), op: m[2] || null, value: m[3] !== undefined ? m[3] : m[4] !== undefined ? m[4] : m[5] });
      } else if ((m = /^:([\w-]+)(?:\(((?:[^()]|\([^()]*\))*)\))?/.exec(rest))) {
        c.pseudos.push({ name: m[1], arg: m[2] === undefined ? null : m[2].replace(/^["']|["']$/g, '') });
      } else break;
      rest = rest.slice(m[0].length);
    }
    return c;
  }
  function matchCompound(el, c) {
    if (el.type !== 'tag') return false;
    if (c.tag && el.name !== c.tag) return false;
    if (c.id && el.attribs.id !== c.id) return false;
    var cls = (el.attribs['class'] || '').split(/\s+/);
    for (var i = 0; i < c.classes.length; i++) if (cls.indexOf(c.classes[i]) < 0) return false;
    for (var j = 0; j < c.attrs.length; j++) {
      var a = c.attrs[j], v = el.attribs[a.name];
      if (v === undefined) return false;
      if (a.op === '=' && v !== a.value) return false;
      if (a.op === '*=' && v.indexOf(a.value) < 0) return false;
      if (a.op === '^=' && v.indexOf(a.value) !== 0) return false;
      if (a.op === '$=' && v.slice(-a.value.length) !== a.value) return false;
      if (a.op === '~=' && v.split(/\s+/).indexOf(a.value) < 0) return false;
      if (a.op === '|=' && v !== a.value && v.indexOf(a.value + '-') !== 0) return false;
    }
    for (var k = 0; k < c.pseudos.length; k++) {
      var p = c.pseudos[k], sib = el.parent ? elements(el.parent) : [el], idx = sib.indexOf(el);
      if (p.name === 'contains' && textOf(el).indexOf(p.arg) < 0) return false;
      if (p.name === 'first-child' && idx !== 0) return false;
      if (p.name === 'last-child' && idx !== sib.length - 1) return false;
      if (p.name === 'nth-child' && idx + 1 !== parseInt(p.arg, 10)) return false;
      if (p.name === 'not' && matchCompound(el, parseCompound(p.arg))) return false;
      if (p.name === 'has' && select(p.arg, [el]).length === 0) return false;
    }
    return true;
  }
  function tokenize(sel) {
    var parts = [], buf = '', depth = 0, quote = null;
    for (var i = 0; i < sel.length; i++) {
      var ch = sel[i];
      if (quote) { buf += ch; if (ch === quote) quote = null; continue; }
      if (ch === '"' || ch === "'") { quote = ch; buf += ch; continue; }
      if (ch === '(' || ch === '[') depth++;
      if (ch === ')' || ch === ']') depth--;
      if (depth === 0 && (ch === '>' || ch === '+' || ch === '~' || /\s/.test(ch))) {
        if (buf.trim()) parts.push(buf.trim());
        buf = '';
        if (ch !== ' ' && !/\s/.test(ch)) parts.push(ch);
        continue;
      }
      buf += ch;
    }
    if (buf.trim()) parts.push(buf.trim());
    // Collapse implicit descendant combinators.
    var out = [];
    parts.forEach(function (p) {
      var isComb = p === '>' || p === '+' || p === '~';
      if (!isComb && out.length && !(out[out.length - 1] === '>' || out[out.length - 1] === '+' || out[out.length - 1] === '~')) out.push(' ');
      out.push(p);
    });
    return out;
  }
  function splitGroups(sel) {
    var groups = [], buf = '', depth = 0, quote = null;
    for (var i = 0; i < sel.length; i++) {
      var ch = sel[i];
      if (quote) { buf += ch; if (ch === quote) quote = null; continue; }
      if (ch === '"' || ch === "'") quote = ch;
      if (ch === '(' || ch === '[') depth++;
      if (ch === ')' || ch === ']') depth--;
      if (ch === ',' && depth === 0) { groups.push(buf); buf = ''; continue; }
      buf += ch;
    }
    groups.push(buf);
    return groups.map(function (s) { return s.trim(); }).filter(Boolean);
  }
  function selectOne(sel, contexts) {
    var tokens = tokenize(sel), current = null;
    for (var i = 0; i < tokens.length; i += 2) {
      var comb = i === 0 ? ' ' : tokens[i - 1];
      var compound = parseCompound(tokens[i]);
      var pos = compound.pseudos.filter(function (p) { return /^(eq|first|last|gt|lt)$/.test(p.name); });
      compound.pseudos = compound.pseudos.filter(function (p) { return !/^(eq|first|last|gt|lt)$/.test(p.name); });
      var candidates = [];
      var from = current === null ? contexts : current;
      from.forEach(function (ctx) {
        var pool;
        if (comb === ' ') pool = descendants(ctx);
        else if (comb === '>') pool = elements(ctx);
        else {
          var sibs = ctx.parent ? elements(ctx.parent) : [], at = sibs.indexOf(ctx);
          pool = comb === '+' ? sibs.slice(at + 1, at + 2) : sibs.slice(at + 1);
        }
        pool.forEach(function (el) { if (candidates.indexOf(el) < 0 && matchCompound(el, compound)) candidates.push(el); });
      });
      pos.forEach(function (p) {
        var n = parseInt(p.arg, 10);
        if (p.name === 'first') candidates = candidates.slice(0, 1);
        else if (p.name === 'last') candidates = candidates.slice(-1);
        else if (p.name === 'eq') candidates = candidates.slice(n < 0 ? candidates.length + n : n).slice(0, 1);
        else if (p.name === 'gt') candidates = candidates.slice(n + 1);
        else if (p.name === 'lt') candidates = candidates.slice(0, n);
      });
      current = candidates;
    }
    return current || [];
  }
  function select(sel, contexts) {
    var out = [];
    splitGroups(String(sel).replace(/:contains\(([^"')]+)\)/g, ':contains("$1")')).forEach(function (g1) {
      selectOne(g1, contexts).forEach(function (el) { if (out.indexOf(el) < 0) out.push(el); });
    });
    return out;
  }

  function Cheerio(nodes, root) {
    this.length = nodes.length;
    for (var i = 0; i < nodes.length; i++) this[i] = nodes[i];
    this._nodes = nodes;
    this._root = root;
  }
  function wrap(nodes, root) { return new Cheerio(nodes, root); }
  Cheerio.prototype = {
    find: function (sel) { return wrap(select(sel, this._nodes), this._root); },
    each: function (fn) {
      for (var i = 0; i < this._nodes.length; i++) if (fn.call(this._nodes[i], i, this._nodes[i]) === false) break;
      return this;
    },
    map: function (fn) {
      var out = [];
      for (var i = 0; i < this._nodes.length; i++) {
        var v = fn.call(this._nodes[i], i, this._nodes[i]);
        if (v !== null && v !== undefined) out = out.concat(v);
      }
      return { get: function () { return out; }, toArray: function () { return out; }, length: out.length,
        join: function (s) { return out.join(s); } };
    },
    filter: function (fn) {
      var root = this._root;
      if (typeof fn === 'string') return wrap(this._nodes.filter(function (n) { return select(fn, n.parent ? [n.parent] : []).indexOf(n) >= 0; }), root);
      return wrap(this._nodes.filter(function (n, i) { return fn.call(n, i, n); }), root);
    },
    text: function () { return this._nodes.map(textOf).join(''); },
    html: function () { return this._nodes.length ? this._nodes[0].children.map(htmlOf).join('') : null; },
    attr: function (name) { return this._nodes.length ? this._nodes[0].attribs[String(name).toLowerCase()] : undefined; },
    val: function () { return this.attr('value'); },
    data: function (name) { return this.attr('data-' + name); },
    hasClass: function (c) { return this._nodes.some(function (n) { return (n.attribs['class'] || '').split(/\s+/).indexOf(c) >= 0; }); },
    is: function (sel) { var self = this; return this._nodes.some(function (n) { return select(sel, n.parent ? [n.parent] : []).indexOf(n) >= 0; }); },
    first: function () { return wrap(this._nodes.slice(0, 1), this._root); },
    last: function () { return wrap(this._nodes.slice(-1), this._root); },
    eq: function (i) { return wrap(this._nodes.slice(i < 0 ? this._nodes.length + i : i).slice(0, 1), this._root); },
    get: function (i) { return i === undefined ? this._nodes.slice() : this._nodes[i < 0 ? this._nodes.length + i : i]; },
    toArray: function () { return this._nodes.slice(); },
    children: function (sel) {
      var kids = []; this._nodes.forEach(function (n) { kids = kids.concat(elements(n)); });
      return wrap(sel ? kids.filter(function (k) { return matchCompound(k, parseCompound(sel)); }) : kids, this._root);
    },
    contents: function () { var all = []; this._nodes.forEach(function (n) { all = all.concat(n.children); }); return wrap(all, this._root); },
    parent: function () {
      var out = []; this._nodes.forEach(function (n) { if (n.parent && n.parent.type === 'tag' && out.indexOf(n.parent) < 0) out.push(n.parent); });
      return wrap(out, this._root);
    },
    parents: function (sel) {
      var out = [];
      this._nodes.forEach(function (n) {
        for (var p = n.parent; p && p.type === 'tag'; p = p.parent)
          if ((!sel || matchCompound(p, parseCompound(sel))) && out.indexOf(p) < 0) out.push(p);
      });
      return wrap(out, this._root);
    },
    closest: function (sel) {
      var out = [], c = parseCompound(sel);
      this._nodes.forEach(function (n) { for (var p = n; p && p.type === 'tag'; p = p.parent) if (matchCompound(p, c)) { if (out.indexOf(p) < 0) out.push(p); break; } });
      return wrap(out, this._root);
    },
    next: function () {
      var out = []; this._nodes.forEach(function (n) { var s = n.parent ? elements(n.parent) : []; var x = s[s.indexOf(n) + 1]; if (x) out.push(x); });
      return wrap(out, this._root);
    },
    prev: function () {
      var out = []; this._nodes.forEach(function (n) { var s = n.parent ? elements(n.parent) : []; var x = s[s.indexOf(n) - 1]; if (x) out.push(x); });
      return wrap(out, this._root);
    },
    siblings: function () {
      var out = []; this._nodes.forEach(function (n) { (n.parent ? elements(n.parent) : []).forEach(function (s) { if (s !== n && out.indexOf(s) < 0) out.push(s); }); });
      return wrap(out, this._root);
    },
    slice: function (a, b) { return wrap(this._nodes.slice(a, b), this._root); }
  };
  if (typeof Symbol !== 'undefined') Cheerio.prototype[Symbol.iterator] = function () { return this._nodes[Symbol.iterator](); };

  var cheerio = {
    load: function (html) {
      var root = parseHTML(String(html || ''));
      var $ = function (sel, ctx) {
        if (sel && typeof sel === 'object') {
          if (sel instanceof Cheerio) return sel;
          if (sel.type) return wrap([sel], root);
          if (Array.isArray(sel)) return wrap(sel, root);
        }
        if (typeof sel === 'string' && /^\s*</.test(sel)) return wrap(elements(parseHTML(sel)), root);
        var contexts = ctx ? (ctx instanceof Cheerio ? ctx._nodes : ctx.type ? [ctx] : [root]) : [root];
        return wrap(sel ? select(sel, contexts) : [], root);
      };
      $.html = function (x) { return x ? (x instanceof Cheerio ? x._nodes.map(htmlOf).join('') : htmlOf(x)) : htmlOf(root); };
      $.text = function () { return textOf(root); };
      $.root = function () { return wrap([root], root); };
      return $;
    }
  };
  g.cheerio = cheerio;

  // ---------------------------------------------------------- require
  g.require = function (name) {
    if (name === 'cheerio' || name === 'cheerio-without-node-native' || name === 'react-native-cheerio') return cheerio;
    if (name === 'crypto-js') return g.CryptoJS;
    throw new Error("Module '" + name + "' is not available");
  };
})(this);
