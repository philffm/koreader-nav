// The phone's ride screen, drawn like the e-reader's: a port of the layout in koreader/ridedisplay.koplugin/ridescreen.lua.
// Everything is placed in "stage pixels" of a Kindle screen (1072 x 1448, short side S = 1072) and written as
// calc(var(--p) * n), where --p is one stage pixel at the current window size (see index.html): the picture looks the same
// on every screen and is only scaled. Sizes in ridescreen.lua that are a fraction of the short side are used as they are.
// The numbers in the comments name the Lua function each part comes from. Taps call tap(action), see index.html.
(function (root) {
  var S = 1072, W = 1072, H = 1448;
  var LINE = 5, MARGIN = 23, ROW_H = 160, HEADER_H = 96, BTN_W = 123;
  var cv = document.createElement("canvas").getContext("2d");
  var flo = Math.floor, ceil = Math.ceil, min = Math.min, max = Math.max;

  function dims(w, h) {
    W = w; H = h; S = min(w, h);
    LINE = max(2, flo(S * 0.005)); MARGIN = flo(S * 0.022); ROW_H = flo(S * 0.15); HEADER_H = flo(S * 0.09); BTN_W = flo(S * 0.115);
  }
  dims(1072, 1448);

  function esc(t) { return String(t == null ? "" : t).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; }); }
  function P(n) { return "calc(var(--p)*" + (Math.round(n * 100) / 100) + ")"; }
  // A font size as face() in ridescreen.lua makes it: KOReader works in steps of its scale factor (300 dpi / 167), so sizes are
  // whole steps of 1.796 px; a TextWidget also has padding (2 steps) above and below its line.
  var SCALE = 300 / 167, PAD = Math.round(2 * SCALE);
  function fs(frac) { return Math.round(max(8, flo(S * frac / SCALE)) * SCALE); }
  function th(frac) { return ceil(fs(frac) * 1.362) + 2 * PAD; }   // a TextWidget's height: one line of Noto Sans plus padding
  function tw(text, size, bold) { cv.font = (bold ? "700 " : "400 ") + size + 'px "Noto Sans"'; return cv.measureText(text).width; }
  // Lines a wrapped text takes (words, the way TextBoxWidget breaks them), at a font size and width.
  function wrapLines(text, size, bold, width) {
    var n = 0;
    String(text).split("\n").forEach(function (para) {
      var cur = "", lines = 1;
      para.split(" ").forEach(function (word) {
        var tryText = cur ? cur + " " + word : word;
        if (cur && tw(tryText, size, bold) > width) { lines++; cur = word; } else cur = tryText;
      });
      n += lines;
    });
    return n;
  }

  // Text in a box of `lines` lines that ends in "…" after the last word that fits, as TextBoxWidget does; returns the lines.
  function clampWords(t, size, bold, width, lines) {
    var words = String(t).split(" "), out = [], cur = "", i;
    for (i = 0; i < words.length; i++) {
      var tryText = cur ? cur + " " + words[i] : words[i];
      if (cur && tw(tryText, size, bold) > width) {
        if (out.length === lines - 1) break;
        out.push(cur); cur = words[i];
      } else cur = tryText;
    }
    if (i < words.length) {                // out of room: the last line gets as many words as fit with the "…"
      var rest = words.slice(i), keep = cur;
      while (keep && tw(keep + "…", size, bold) > width) { var p = keep.lastIndexOf(" "); keep = p < 0 ? keep.slice(0, -1) : keep.slice(0, p); }
      cur = keep + "…";
    }
    out.push(cur);
    return out;
  }
  function boxLines(t, frac, bold, width, lines, st) {
    var size = fs(frac), l = clampWords(t, size, bold, width, lines);
    return '<div class="t tb" style="font-size:' + P(size) + ";font-weight:" + (bold ? 700 : 400) + ";width:" + P(width) + ";" + (st || "") + '">' + l.map(esc).join("<br>") + "</div>";
  }

  // ---- building blocks: all positions are in stage pixels, relative to the parent box ----
  function box(x, y, w, h, st, inner, cls, act) {
    return '<div class="a ' + (cls || "") + '" style="left:' + P(x) + ";top:" + P(y) + ";width:" + P(w) + ";height:" + P(h) + ";" + (st || "") + '"' +
      (act ? ' onclick="tap(\'' + esc(act) + '\',event)"' : "") + ">" + (inner || "") + "</div>";
  }
  function text(t, frac, bold, st, cls) {
    var box = /\btb\b/.test(cls || "");  // wrapped text (TextBoxWidget) has no padding
    return '<span class="t ' + (cls || "") + '" style="font-size:' + P(fs(frac)) + ";font-weight:" + (bold ? 700 : 400) + ";" + (box ? "" : "padding:" + P(PAD) + " 0;") + (st || "") + '">' + esc(t) + "</span>";
  }
  // A text that is cut off with "…" at a width, as TextWidget{max_width}.
  function ctext(t, frac, bold, maxw, st) { return text(t, frac, bold, "display:block;overflow:hidden;text-overflow:ellipsis;max-width:" + P(maxw) + ";" + (st || "")); }
  function ico(name, size, st) { return '<img class="i" src="/assets/icons/' + esc(name) + '.svg" alt="" style="width:' + P(size) + ";height:" + P(size) + ";" + (st || "") + '">'; }
  // A rounded card: outlined (white) or inverted (black, its content white). Card in ridescreen.lua.
  function card(x, y, w, h, r, border, invert, inner, st, act) {
    return box(x, y, w, h, "border-radius:" + P(r) + ";" + (invert ? "background:#000;color:#fff;" : "background:#fff;box-shadow:inset 0 0 0 " + P(border) + " #000;") + (st || ""),
      inner, "ctr " + (invert ? "inv" : ""), act);
  }
  function hline(y) { return box(0, y, W, LINE, "background:#000"); }
  function mid(w, h, inner, st) { return '<div class="ctr" style="width:' + P(w) + ";height:" + P(h) + ";" + (st || "") + '">' + inner + "</div>"; }

  // A pill button (ridescreen.lua RideScreen:button). `inverted` = outlined. `flipped` = inside a black card (colours swap).
  function button(label, x, y, w, h, act, inverted, flipped) {
    var m2 = flo(h * 0.08), cw = w - 2 * m2, ch = h - 2 * m2, inner = cw - 6 * LINE, sz = fs(0.045);
    var solid = !inverted, bg, fg, ring;
    if (flipped) { bg = solid ? "#fff" : "#000"; fg = solid ? "#000" : "#fff"; ring = "#fff"; } else { bg = solid ? "#000" : "#fff"; fg = solid ? "#fff" : "#000"; ring = "#000"; }
    var f = 0.045, wrap = "";
    if (tw(label, sz, true) > inner) { f = 0.036; wrap = "white-space:normal;text-align:center;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;line-height:1.3;max-width:" + P(inner) + ";"; }
    var body = text(label, f, true, wrap, wrap ? "tb" : "");
    return box(x + m2, y + m2, cw, ch, "border-radius:" + P(flo(ch / 2)) + ";background:" + bg + ";color:" + fg +
      (solid ? "" : ";box-shadow:inset 0 0 0 " + P(LINE * 2) + " " + ring), body, "ctr", act);
  }

  // ---- the stats card with the progress rider (statsCard, Rider) ----
  function riderName() { return store.get("velin_rider") || "race"; }
  function riderH(progress, profile) {
    if (profile) return flo(S * 0.12);
    return progress != null && riderName() !== "none" ? flo(S * 0.06) : 0;
  }
  function riderSvg(width, height, progress, heights) {
    var size = flo(S * 0.051), bikeW = flo(size * 48 / 34), bikeH = size, flagW = flo(size * 24 / 34), flagH = size, has = riderName() !== "none";
    if (!has) { bikeW = 0; bikeH = 0; }
    var svg = "", bikeX, bikeY, flagX, flagY;
    if (heights) {
      var n = heights.length, lo = heights[0], hi = heights[0], i;
      for (i = 1; i < n; i++) { lo = min(lo, heights[i]); hi = max(hi, heights[i]); }
      var span = max(20, hi - lo), room = height - max(bikeH, flagH) - LINE, length = width - flagW, bottom = height;
      var surface = function (px) {
        var pos = max(0, min(1, px / max(1, length - 1))) * (n - 1), i0 = min(n - 2, flo(pos));
        var v = heights[i0] + (heights[i0 + 1] - heights[i0]) * (pos - i0);
        return bottom - flo((v - lo) / span * (room - 2 * LINE)) - 2 * LINE;
      };
      var cut = flo(length * progress), fill = [], line = [];
      for (var px = 0; px < length; px += 2) { if (px < cut) fill.push(px + "," + surface(px)); else line.push(px + "," + (surface(px) + LINE / 2)); }
      if (cut > 0) svg += '<polygon points="0,' + bottom + " " + fill.join(" ") + " " + (cut - 1) + "," + bottom + '" fill="#000"/>';
      if (line.length) svg += '<polyline points="' + (cut > 0 ? (cut - 1) + "," + (surface(cut - 1) + LINE / 2) + " " : "") + line.join(" ") + '" fill="none" stroke="#000" stroke-width="' + LINE + '" stroke-linejoin="round"/>';
      if (has) {
        var left = max(0, min(length - bikeW, cut - flo(bikeW / 2))), wheel = flo(bikeW / 5);
        bikeX = left; bikeY = min(surface(left + wheel), surface(left + bikeW - wheel)) - bikeH;
      }
      flagX = width - flagW; flagY = surface(length - 1) - flagH;
    } else {
      var ground = height - LINE, len = width - flagW - bikeW - LINE * 2, at = flo(len * progress), dot = max(2, flo(LINE * 0.8));
      svg += '<rect x="0" y="' + (ground - LINE) + '" width="' + (at + flo(bikeW / 2)) + '" height="' + LINE + '" fill="#000"/>';
      var from = at + bikeW + LINE, to = width - flagW;
      if (to > from) svg += '<line x1="' + from + '" y1="' + (ground - dot / 2) + '" x2="' + to + '" y2="' + (ground - dot / 2) + '" stroke="#000" stroke-width="' + dot + '" stroke-dasharray="' + dot + " " + dot * 3 + '"/>';
      bikeX = at; bikeY = ground - LINE - bikeH; flagX = width - flagW; flagY = ground - flagH;
    }
    var out = '<svg class="a" viewBox="0 0 ' + width + " " + height + '" style="left:0;top:0;width:' + P(width) + ";height:" + P(height) + '">' + svg + "</svg>";
    if (has) out += '<img class="i a" src="/assets/icons/bike_' + riderName() + '.svg" alt="" style="left:' + P(bikeX) + ";top:" + P(bikeY) + ";width:" + P(bikeW) + ";height:" + P(bikeH) + '">';
    out += '<img class="i a" src="/assets/icons/flag.svg" alt="" style="left:' + P(flagX) + ";top:" + P(flagY) + ";width:" + P(flagW) + ";height:" + P(flagH) + '">';
    return out;
  }
  function stats(cells, y, hh, progress, profile) {
    var width = W - 2 * MARGIN, n = cells.length, cellW = flo((width - 2 * MARGIN) / n), rh = riderH(progress, profile);
    var cardH = hh - flo(MARGIN / 2), inW = cellW * n, inH = hh - MARGIN, inX = flo((width - inW) / 2), inY = flo((cardH - inH) / 2), cellH = hh - MARGIN - rh;
    var inner = "";
    cells.forEach(function (c, i) {
      var p = c._a || c, cx = inX + i * cellW, body;
      if (c.action) {
        var bh = hh - MARGIN * 2 - rh, bw = cellW - MARGIN, size = flo(bh * 0.42);
        body = box(flo((cellW - bw) / 2), flo((cellH - bh) / 2), bw, bh, "background:#000;color:#fff;border-radius:" + P(flo(S * 0.035)) + ";flex-direction:column",
          ico("media_play", size, "filter:invert(1)") + ctext(p[0], 0.028, true, bw), "ctr", c.action);
      } else {
        body = box(0, 0, cellW, cellH, "flex-direction:column", ctext(p[1] !== "" ? p[1] : "–", 0.052, true, cellW - MARGIN) + ctext(p[0], 0.028, true, cellW - MARGIN), "ctr");
      }
      inner += box(cx, inY, cellW, cellH, "", body, "");
    });
    if (rh > 0) {
      var rw = width - 4 * MARGIN;
      inner += box(inX + flo((inW - rw) / 2), inY + inH - rh, rw, rh, "", riderSvg(rw, rh, profile ? profile.done : progress, profile && profile.heights), "");
    }
    return box(MARGIN, y + flo(flo(MARGIN / 2) / 2), width, cardH, "border-radius:" + P(flo(S * 0.05)) + ";background:#fff;box-shadow:inset 0 0 0 " + P(LINE) + " #000", inner);
  }

  // ---- the map (RouteLine) ----
  var pan = { x: 0, y: 0 };  // how far the big map was dragged, in e-reader pixels
  function routeMap(path, w, h, t, withPlaces, lvl, off) {
    off = off || { x: 0, y: 0 };
    var margin = t * 3, far = 150, side = 40, pts = path.points, docks = path.docks || [];
    pts.forEach(function (p) { far = max(far, p[1]); side = max(side, Math.abs(p[0])); });
    docks.forEach(function (d) { far = max(far, min(d.y + 30, far * 1.4)); side = max(side, min(Math.abs(d.x) + 30, side * 2)); });
    var scale = min((h - 2 * margin) / far, (w / 2 - margin) / side);
    function to(px, py) { return [flo(w / 2 + px * scale + off.x), flo(h - margin - py * scale + off.y)]; }
    function poly(list) { return list.map(function (p) { var q = to(p[0], p[1]); return q[0] + "," + q[1]; }).join(" "); }
    var r = max(2, flo(t / 2)), svg = "", streets = (path.streets || []).filter(function (s) { return lvl === "all" || (lvl === "main" && s.major); });
    if (lvl === "off") streets = [];
    streets.forEach(function (st) {
      var th2 = st.major ? max(2, flo(t * 0.12)) : max(1, flo(t * 0.07));
      svg += '<polyline points="' + poly(st.points) + '" fill="none" stroke="#000" stroke-width="' + th2 + '"/>';
    });
    var halo = r + max(3, flo(t * 0.35));
    if (streets.length) svg += '<polyline points="' + poly(pts) + '" fill="none" stroke="#fff" stroke-width="' + (2 * halo) + '" stroke-linecap="round" stroke-linejoin="round"/>';
    svg += '<polyline points="' + poly(pts) + '" fill="none" stroke="#000" stroke-width="' + (2 * r + 1) + '" stroke-linecap="round" stroke-linejoin="round"/>';
    if (path.turn) {
      var tp = to(path.turn[0], path.turn[1]);
      svg += '<circle cx="' + tp[0] + '" cy="' + tp[1] + '" r="' + t + '" fill="#000"/><circle cx="' + tp[0] + '" cy="' + tp[1] + '" r="' + flo(t * 0.55) + '" fill="#fff"/>';
    }
    // The rider: an arrowhead with a white edge.
    var size = flo(t * 2.2), c0 = to(0, 0), top = c0[1] - flo(size / 2), grow = flo(t / 3);
    var head = [[0, 0], [0.7 * size, size], [0.48 * size, size], [0, 0.7 * size], [-0.48 * size, size], [-0.7 * size, size]].map(function (p) { return (c0[0] + p[0]) + "," + (top + p[1]); }).join(" ");
    svg += '<polygon points="' + head + '" fill="#fff" stroke="#fff" stroke-width="' + (2 * grow) + '" stroke-linejoin="round"/><polygon points="' + head + '" fill="#000"/>';
    var html = "", taken = [[c0[0] - flo(t * 2.4), c0[1] - flo(t * 2.4), c0[0] + flo(t * 2.4), c0[1] + flo(t * 2.4)]];
    if (withPlaces) {
      var icon = flo(t * 2.4), gap = flo(t * 0.6);
      var free = function (l, tp_, r_, bt) {
        var i, s;
        for (i = 0; i < taken.length; i++) { var b = taken[i]; if (l < b[2] && r_ > b[0] && tp_ < b[3] && bt > b[1]) return false; }
        for (i = 0; i < pts.length - 1; i++) {
          var a = to(pts[i][0], pts[i][1]), c = to(pts[i + 1][0], pts[i + 1][1]);
          for (s = 0; s <= 8; s++) {
            var sx = a[0] + (c[0] - a[0]) * s / 8, sy = a[1] + (c[1] - a[1]) * s / 8;
            if (sx > l - t && sx < r_ + t && sy > tp_ - t && sy < bt + t) return false;
          }
        }
        return true;
      };
      var rr = flo(t * 1.5);
      docks.forEach(function (d) {
        var q = to(d.x, d.y), sx = max(rr + 3, min(w - rr - 3, q[0])), sy = max(rr + 3, min(h - rr - 3, q[1])), ring = max(3, flo(t / 4));
        if (d.best) svg += '<circle cx="' + sx + '" cy="' + sy + '" r="' + (rr + 3 * ring) + '" fill="#000"/><circle cx="' + sx + '" cy="' + sy + '" r="' + (rr + 2 * ring) + '" fill="#fff"/>';
        svg += d.free > 0 ? '<circle cx="' + sx + '" cy="' + sy + '" r="' + (rr + ring) + '" fill="#fff"/><circle cx="' + sx + '" cy="' + sy + '" r="' + rr + '" fill="#000"/>'
          : '<circle cx="' + sx + '" cy="' + sy + '" r="' + (rr + ring) + '" fill="#000"/><circle cx="' + sx + '" cy="' + sy + '" r="' + rr + '" fill="#fff"/>';
        taken.push([sx - rr - 2 * ring, sy - rr - 2 * ring, sx + rr + 2 * ring, sy + rr + 2 * ring]);
        var rg = 2 * (rr + 2 * ring);
        html += box(sx - rr - 2 * ring, sy - rr - 2 * ring, rg, rg, "color:" + (d.free > 0 ? "#fff" : "#000"), text(String(d.free), 0.045, true), "ctr", d.id ? "dockask/" + d.id : "");
      });
      (path.places || []).forEach(function (pl) {
        var q = to(pl.x, pl.y), lw = tw(pl.dist, fs(0.036), true), lh = th(0.036), bw = icon + ceil(lw) + 4 * gap, bh = max(icon, lh) + 2 * gap, sd = pl.x < 0 ? -1 : 1, px = null, py;
        var tries = [[sd, 0], [-sd, 0], [sd * 2, 0], [-sd * 2, 0], [sd, -1], [sd, 1], [-sd, -1], [-sd, 1], [sd * 3, 0], [-sd * 3, 0]];
        for (var k = 0; k < tries.length; k++) {
          var cx = max(bw / 2, min(w - bw / 2, q[0] + tries[k][0] * bw)), cy = max(bh / 2, min(h - bh / 2, q[1] + tries[k][1] * bh));
          if (free(cx - bw / 2, cy - bh / 2, cx + bw / 2, cy + bh / 2)) { px = flo(cx); py = flo(cy); break; }
        }
        if (px === null) return;
        taken.push([px - bw / 2, py - bh / 2, px + bw / 2, py + bh / 2]);
        var left = px - flo(bw / 2), topY = py - flo(bh / 2), border = max(2, flo(t / 5));
        var inner = '<img class="i a" src="/assets/icons/poi_' + esc(pl.kind) + '.svg" alt="" onerror="this.style.display=\'none\'" style="left:' + P(flo(gap * 1.5)) + ";top:" + P(flo((bh - icon) / 2)) + ";width:" + P(icon) + ";height:" + P(icon) + '">' +
          box(flo(gap * 2.5) + icon, 0, ceil(lw) + 4, bh, "", text(pl.dist, 0.036, true), "ctr");
        html += box(left, topY, bw, bh, "border-radius:" + P(flo(bh / 2)) + ";background:#fff;box-shadow:inset 0 0 0 " + P(border) + " #000", inner, "", pl.id ? "placeask/" + pl.id : "");
      });
    }
    return '<svg class="a" viewBox="0 0 ' + w + " " + h + '" style="left:0;top:0;width:' + P(w) + ";height:" + P(h) + '">' + svg + "</svg>" + html;
  }
  function pathFor(m) { return m.path; }

  // ---- header (buildHeader) ----
  function header(m) {
    var h = HEADER_H, pad = flo(h * 0.4), gap = pad * 2, icon = flo(h * 0.6), out = "";
    var mic = m.can_open_apps, pin = m.places_button, tiles = m.apps_button, sos = m.sos_button, gear = m.settings_button;
    var nSq = 2 + (mic ? 1 : 0) + (pin ? 1 : 0) + (tiles ? 1 : 0) + (gear ? 1 : 0), x = W - nSq * h - LINE;
    function square(name, act, px, on) { return box(px, 0, h, h, "", ico(name, icon), "ctr", act); }
    if (tiles) {
      var side = flo(h * 0.84);
      out += box(x, 0, h, h, "", box(0, 0, 0, 0, "", "", "") + '<div class="ctr inv" style="width:' + P(side) + ";height:" + P(side) + ";background:#000;border-radius:" + P(flo(side * 0.25)) + '">' + ico("apps", flo(side * 0.66)) + "</div>", "ctr", "apps");
      x += h;
    }
    if (pin) { out += square("pin", "places", x); x += h; }
    if (mic) { out += square("mic", "assistant", x); x += h; }
    if (gear) { out += square("gear", "settings", x); x += h; }
    out += square("rotate", "rotate", W - 2 * h - LINE);
    out += box(W - h, 0, h, h, "", window.Android ? ico("close", icon) : "", "ctr", "close");
    var items = m.header || [], widths = items.map(function (it) { var w = tw(it.text, fs(0.035), !!it.low); return it.low ? w + 2 * pad : w; });
    var buttonsW = nSq * h + LINE, available = W - buttonsW - 2 * pad - (sos ? h : 0), used = 0, count = 0;
    for (var i = 0; i < widths.length; i++) { var need = widths[i] + (i > 0 ? gap : 0); if (used + need > available) break; used += need; count = i + 1; }
    var row = "";
    if (sos) {
      var sd = flo(h * 0.84);
      row += box(0, 0, h, h, "", '<div class="ctr" style="width:' + P(sd) + ";height:" + P(sd) + ";border-radius:50%;background:#fff;box-shadow:inset 0 0 0 " + P(LINE * 2) + ' #000">' + text("SOS", 0.022, true) + "</div>", "ctr", "sos");
    }
    var cx = (sos ? h : 0) + pad;
    for (i = 0; i < count; i++) {
      var it = items[i], wd = widths[i];
      if (it.low) {
        row += box(cx, flo((h - th(0.035) - 2 * flo(pad / 3)) / 2), wd, th(0.035) + 2 * flo(pad / 3), "background:#000;color:#fff;border-radius:" + P(flo(h * 0.3)), text(it.text, 0.035, true), "ctr");
      } else {
        row += box(cx, flo((h - th(0.035)) / 2), ceil(wd) + 2, th(0.035), "", text(it.text, 0.035, false));
      }
      cx += wd + gap;
    }
    return out + row;
  }

  // ---- controls (buildControls) ----
  function controls(media, y, drawerOpen) {
    var b = BTN_W, icon = flo(b * 0.6), cardW = W - 2 * MARGIN, cardH = ROW_H - MARGIN;
    var names = media && media.controls ? [media.skip ? "media_back30" : "media_prev", media.playing ? "media_pause" : "media_play", media.skip ? "media_fwd30" : "media_next", "vol_down", "vol_up"] : [];
    var acts = [media && media.skip ? "media/back30" : "media/prev", "media/toggle", media && media.skip ? "media/fwd30" : "media/next", "media/voldown", "media/volup"];
    var pad = flo(b * 0.3), textW = cardW - names.length * b - 2 * pad, inner = "";
    var handle = media && media.queue && !drawerOpen ? "▲ " : "";
    var tx = pad, th2 = cardH - 2 * LINE, body;
    if (media && media.left) {
      body = ctext(handle + media.text, 0.034, true, textW) + ctext(media.left, 0.03, false, textW);
    } else {
      body = boxLines(handle + (media ? media.text : ""), 0.034, true, textW, flo((cardH - 4 * LINE) / Math.round(1.3 * fs(0.034))));
    }
    inner += box(tx, LINE, textW, th2, "flex-direction:column;align-items:flex-start", body, "ctr");
    names.forEach(function (n, i) { inner += box(pad + textW + pad + i * b, LINE, b, th2, "", ico(n, icon), "ctr", acts[i]); });
    return card(MARGIN, y + flo((ROW_H - cardH) / 2), cardW, cardH, flo(cardH / 2), LINE, false, inner, "display:block");
  }

  // ---- call and message banners (buildCall, buildMessage) ----
  function callBanner(call, y) {
    var pad = flo(S * 0.04), btnH = flo(S * 0.13), inner = W - 2 * MARGIN - 2 * pad, titleH = th(0.04) + th(0.08), h = pad + titleH + pad + btnH + pad + MARGIN;
    var cardH = h - MARGIN, x0 = pad, top = flo((cardH - (titleH + pad + btnH)) / 2), html = "";
    html += box(x0, top, inner, th(0.04), "", text(call.title, 0.04, false), "");
    html += box(x0, top + th(0.04), inner, th(0.08), "", ctext(call.name, 0.08, true, inner), "");
    var by = top + titleH + pad;
    if (call.ringing) {
      var bw = flo(inner / 2);
      html += button("Decline", x0, by, bw, btnH, "call/decline", true, true) + button("Answer", x0 + bw, by, bw, btnH, "call/answer", false, true);
    } else html += button("Hang up", x0, by, inner, btnH, "call/decline", true, true);
    return { h: h, html: box(MARGIN, y + flo(MARGIN / 2), W - 2 * MARGIN, cardH, "background:#000;color:#fff;border-radius:" + P(flo(S * 0.06)), html) };
  }
  function messageBanner(msg, y) {  // y = top of the banner (a CenterContainer h high)
    var h = flo(S * 0.17), pad = flo(S * 0.03), bw = flo(S * 0.2), nBtn = msg.can_reply ? 2 : 1, textW = W - 2 * MARGIN - nBtn * bw - 3 * pad, bh = h - 2 * MARGIN;
    var cardW = W - 2 * MARGIN, cardH = h - MARGIN, rowW = textW + pad + nBtn * bw, x0 = flo((cardW - rowW) / 2), y0 = flo((cardH - bh) / 2), html = "";
    var tH = th(0.038) + Math.round(1.3 * fs(0.04));
    html += box(x0, y0 + flo((bh - tH) / 2), textW, tH, "", ctext(msg.from, 0.038, true, textW) +
      boxLines(msg.text, 0.04, false, textW, 1), "");
    var x = x0 + textW + pad;
    if (msg.can_reply) { html += button("Reply", x, y0, bw, bh, "message/reply", false, false); x += bw; }
    html += button("×", x, y0, bw, bh, "message/dismiss", true, false);
    return { h: h, html: card(MARGIN, y + flo(MARGIN / 2), cardW, cardH, flo(S * 0.05), LINE, false, html, "display:block") };
  }

  // ---- notes, climb, docks ----
  function notesBlock(notes, y) {
    var nh = flo(S * 0.065), html = hline(y), pad = flo(S * 0.04);
    notes.forEach(function (n, i) { html += box(0, y + LINE + i * nh, W, nh, "", ctext(n, 0.038, true, W - 2 * pad), "ctr"); });
    return { h: LINE + notes.length * nh, html: html };
  }
  function climbCard(climb, y) {
    var pad = flo(S * 0.03), h = flo(S * 0.22), width = W - 2 * MARGIN, textW = flo(width * 0.33), pw = width - textW - 4 * pad, ph = h - 3 * pad;
    var hs = climb.heights, n = hs.length, lo = hs[0], hi = hs[0], i;
    for (i = 1; i < n; i++) { lo = min(lo, hs[i]); hi = max(hi, hs[i]); }
    var span = max(20, hi - lo), pts = [];
    for (var px = 0; px < pw; px += 2) {
      var pos = px / max(1, pw - 1) * (n - 1), i0 = min(n - 2, flo(pos)), v = hs[i0] + (hs[i0 + 1] - hs[i0]) * (pos - i0);
      pts.push(px + "," + (ph - (flo((v - lo) / span * (ph - 3 * LINE)) + 2 * LINE)));
    }
    var svg = '<svg class="a" viewBox="0 0 ' + pw + " " + ph + '" style="left:0;top:0;width:' + P(pw) + ";height:" + P(ph) + '"><polygon points="0,' + ph + " " + pts.join(" ") + " " + (pw - 1) + "," + ph + '" fill="#000"/></svg>';
    var rowW = pw + pad + textW + pad, x0 = flo((width - rowW) / 2), cardH = h - flo(MARGIN / 2), tx = x0 + pw + pad;
    var tH = th(0.033) + th(0.055) + th(0.038), t0 = flo((cardH - tH) / 2);
    var inner = box(x0, flo((cardH - ph) / 2), pw, ph, "", svg) +
      box(tx, t0, textW, th(0.033), "", ctext("Climb ahead", 0.033, false, textW)) + box(tx, t0 + th(0.033), textW, th(0.055), "", ctext(climb.length, 0.055, true, textW)) +
      box(tx, t0 + th(0.033) + th(0.055), textW, th(0.038), "", ctext("+" + climb.up + " m · " + climb.grade + " %", 0.038, true, textW));
    return { h: h, html: hline(y) + card(MARGIN, y + LINE + flo((h - cardH) / 2), width, cardH, flo(S * 0.05), LINE, false, inner, "display:block") };
  }
  function dockSizes() { return [flo(S * 0.065), flo(S * 0.12)]; }
  function dockCard(docks, y, count) {
    var pad = flo(S * 0.025), sz = dockSizes(), headH = sz[0], rowH = sz[1], numW = flo(S * 0.11), goW = flo(S * 0.14), textW = W - 2 * MARGIN - numW - goW - 4 * pad;
    var html = box(0, y + 2 * LINE, W, headH, "", ctext("Bike docks at your destination · " + docks.updated, 0.036, true, W - 2 * pad), "ctr"), ry = y + 2 * LINE + headH;
    for (var i = 0; i < min(count, docks.rows.length); i++) {
      var d = docks.rows[i], cardW = W - 2 * MARGIN, cardH = rowH - LINE, cH = rowH - 3 * LINE, rowW = numW + pad + textW + pad + goW, x0 = flo((cardW - rowW) / 2);
      var inner = box(x0, flo((cardH - cH) / 2), numW, cH, "", text(String(d.free), 0.065, true), "ctr") +
        box(x0 + numW + pad, flo((cardH - cH) / 2), textW, cH, "flex-direction:column;align-items:flex-start", ctext(d.name, 0.038, true, textW) + ctext("docks free · " + d.bikes + " bikes · " + d.goal + " from goal", 0.028, false, textW), "ctr") +
        box(x0 + numW + pad + textW + pad, flo((cardH - flo(rowH * 0.66)) / 2), goW, flo(rowH * 0.66), "background:#000;color:#fff;border-radius:" + P(flo(rowH * 0.33)), text("Go", 0.042, true), "ctr");
      html += card(MARGIN, ry + flo((rowH + LINE - cardH) / 2), cardW, cardH, flo(rowH * 0.35), LINE, false, inner, "display:block", "dockask/" + d.id);
      ry += rowH + LINE;
    }
    return html;
  }
  function dockBar(d, y, hh) {
    var pad = flo(S * 0.03), goW = flo(S * 0.2), textW = W - 2 * MARGIN - goW - 3 * pad, cardH = hh - MARGIN, cardW = W - 2 * MARGIN;
    var rowW = pad + textW + pad + goW, x0 = flo((cardW - rowW) / 2), tH = cardH - 2 * LINE;
    var inner = box(x0 + pad, flo((cardH - tH) / 2), textW, tH, "flex-direction:column;align-items:flex-start", ctext(d.name, 0.037, true, textW) + ctext(d.free + " free · " + d.goal + " from goal", 0.03, false, textW), "ctr");
    inner += button("Go", x0 + pad + textW + pad, 0, goW, cardH, "dock/" + d.id, false, false);
    return card(MARGIN, y + flo(MARGIN / 2), cardW, cardH, flo(cardH / 2), LINE, false, inner, "display:block");
  }

  // ---- the arrow (RideScreen:arrow) ----
  function arrow(m, size) {
    if (m.image && /^\//.test(m.image)) {
      return '<img class="i" src="' + esc(m.image) + '" alt="" onerror="this.onerror=null;this.src=\'/assets/icons/' + esc(m.icon) + '.svg\'" style="width:' + P(size) + ";height:" + P(size) + '">';
    }
    return ico(m.icon, size);
  }
  function distance(v, u, size, unitSize) {
    return '<div class="t" style="white-space:pre;font-size:' + P(fs(size)) + ";font-weight:700;padding:" + P(PAD) + ' 0"><span>' + esc(v) + '</span><span style="font-size:' + P(fs(unitSize)) + '"> ' + esc(u) + "</span></div>";
  }
  function markCard(mk, bw, bh, x, y) {
    var icon = flo(bh * 0.42), pic;
    if (mk.kind === "dock") pic = '<div class="ctr inv" style="width:' + P(icon) + ";height:" + P(icon) + ';border-radius:50%;background:#000;color:#fff">' + text(String(mk.free), 0.05, true) + "</div>";
    else pic = ico("poi_" + mk.kind, icon);
    var top = mk.dir != null ? '<div class="ctr" style="height:' + P(icon) + '">' + pic + '<span style="width:' + P(LINE * 3) + '"></span>' + ico("dir_" + (((mk.dir % 360) + 360) % 360), flo(icon * 0.8)) + "</div>" : pic;
    var act = mk.id ? (mk.kind === "dock" ? "dockask/" : "placeask/") + mk.id : "";
    return card(x, y, bw, bh, flo(bh * 0.28), LINE, false, top + ctext(mk.dist, 0.04, true, bw - 4 * LINE), "flex-direction:column", act);
  }

  // ---- the big map view (buildMap) ----
  function buildMap(m, h, y, lvl) {
    var pad = flo(S * 0.04), topH = flo(S * 0.25), stripH = flo(S * 0.15) + riderH(m.progress), note = m.notes && m.notes[0], noteH = note ? flo(S * 0.065) : 0;
    var best = null;
    if (m.docks && m.docks.on_map && m.docks.best) m.docks.rows.forEach(function (r) { if (r.id === m.docks.best) best = r; });
    var barH = best ? flo(S * 0.12) : 0, mapH = h - topH - stripH - noteH - barH, textW = flo(W * 0.62);
    var street = m.banner || String(m.instruction).replace(/\n/g, " "), long = tw(street, fs(0.04), true) * 1.035 > textW,  // the e-reader's hinted letters run a little wider
         html = "";
    var label = long ? text(street, 0.034, true, "white-space:normal;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;width:" + P(textW), "tb")
      : text(street, 0.04, true);
    var turn = '<div style="display:flex;align-items:center">' + arrow(m, flo(topH * 0.66)) + '<span style="width:' + P(pad) + '"></span><div>' + distance(m.dist_value, m.dist_unit, long ? 0.09 : 0.112, 0.048) + label + "</div></div>";
    html += card(MARGIN, y + flo(MARGIN / 2), W - 2 * MARGIN, topH - MARGIN, flo(S * 0.06), 0, true, turn, "", "map");
    var mp = y + topH;
    // A tap on the map itself cycles the streets (the Kindle sets that in its menu); on the card it switches the view.
    var moved = pan.x !== 0 || pan.y !== 0, rb = flo(S * 0.11);
    html += box(0, mp, W, mapH, "overflow:hidden;background:#fff;touch-action:none", box(0, 0, W, mapH, "", routeMap(m.path, W, mapH, flo(S * 0.026), true, lvl, pan), "mapin"), "pan", "cycle");
    if (moved) html += box(W - rb - MARGIN, mp + mapH - rb - MARGIN, rb, rb, "border-radius:50%;background:#fff;box-shadow:inset 0 0 0 " + P(max(3, LINE)) + " #000",
      '<svg viewBox="0 0 24 24" style="width:60%;height:60%"><circle cx="12" cy="12" r="5" fill="none" stroke="#000" stroke-width="2"/><path d="M12 1v5M12 18v5M1 12h5M18 12h5" stroke="#000" stroke-width="2"/></svg>', "ctr", "recenter");
    var cy = mp + mapH;
    if (note) { html += box(0, cy, W, noteH, "", ctext(note, 0.038, true, W - 2 * pad), "ctr"); cy += noteH; }
    if (best) { html += dockBar(best, cy, barH); cy += barH; }
    html += stats(m.cells, cy, stripH, m.progress, null);
    return html;
  }

  // ---- the navigation view (buildNav) ----
  function buildNav(m, h, compact, y, lvl) {
    var landscape = W > H * 1.2, pad = flo(S * 0.04), html = "";
    var stripH = flo(S * 0.15) + riderH(m.progress, m.profile), notes = null, notesH = 0;
    if (m.notes && !compact) { notes = notesBlock(m.notes, 0); notesH = notes.h; }
    var bw = flo(S * 0.175), bh = flo(S * 0.155), marks = !compact && m.marks && m.marks.length ? m.marks : null;
    var preview = !compact && !landscape && m.path ? m.path : null, rowPlaces = marks, rowH = rowPlaces ? bh + pad : 0, climb = null;
    if (m.profile && !compact && m.profile.climb) { climb = climbCard(m.profile.climb, 0); notesH += climb.h + LINE; }
    var profile = m.profile, dockCardOn = false, dockRows = 0;
    if (m.docks && !m.docks.on_map && !m.docks.badges && !compact) {
      compact = true; preview = null; rowPlaces = null; rowH = 0; profile = null; climb = null; notes = null;
      dockRows = landscape ? 2 : 3;
      var sz = dockSizes();
      notesH = 2 * LINE + sz[0] + min(dockRows, m.docks.rows.length) * (sz[1] + LINE); dockCardOn = true;
    }
    var mainH = h - stripH - notesH - rowH, mapH = 0;
    if (preview) {
      var need = flo(S * (rowPlaces ? 0.47 : 0.62));
      mapH = min(flo(S * 0.4), mainH - need - LINE);
      if (mapH < flo(S * 0.2)) mapH = 0; else mainH -= mapH + LINE;
    }
    var side = landscape || compact || (rowPlaces && mapH > 0) || mainH < S * 0.78;
    var textW = side ? flo(W * 0.54) : W - 2 * pad - 2 * MARGIN;
    var arrowS = flo(side ? min(W * 0.28, mainH * 0.72) : min(W * 0.45, mainH - S * 0.5));
    var big = compact ? 0.15 : 0.22, small = compact ? 0.05 : 0.06;
    if (side) {
      var room0 = mainH / S - (m.banner ? 0.08 : 0);
      small = min(small, max(0.04, room0 * 0.15));
      big = min(big, max(0.09, (room0 - 2 * small * 1.4 - 0.02) / 1.4));
    }
    var distH = th(big), instH = wrapLines(m.instruction, fs(small), true, textW) * Math.round(1.3 * fs(small));
    var room = max(flo(S * small * 1.5), mainH - distH - 2 * MARGIN), clamp = "";
    if (side && instH > room) clamp = "overflow:hidden;display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:" + max(1, flo(room / Math.round(1.3 * fs(small)))) + ";";
    var instr = '<div class="t tb" style="font-size:' + P(fs(small)) + ";font-weight:700;white-space:pre-line;width:" + P(textW) + ";text-align:" + (side ? "left" : "center") + ";" + clamp + '">' + esc(m.instruction) + "</div>";
    var banner = m.banner ? '<div class="ctr" style="background:#fff;color:#000;padding:' + P(flo(pad / 2)) + '">' + text(m.banner, 0.045, true) + "</div>" : "";
    var main = side ? '<div style="display:flex;align-items:center">' + arrow(m, arrowS) + '<span style="width:' + P(pad * 2) + '"></span><div style="text-align:left">' + banner + distance(m.dist_value, m.dist_unit, big, big * 0.4) + instr + "</div></div>"
      : '<div style="display:flex;flex-direction:column;align-items:center">' + banner + (banner ? '<span style="height:' + P(pad) + '"></span>' : "") + arrow(m, arrowS) + distance(m.dist_value, m.dist_unit, big, big * 0.4) + instr + "</div>";
    // In the arrow view there may be no room for the small map: a tap on the card then brings the big map back (the e-reader has no such way).
    html += card(MARGIN, y + flo(MARGIN / 2), W - 2 * MARGIN, mainH - MARGIN, flo(S * 0.06), 0, true, main, "", root.arrowView && m.path ? "map" : "");
    var cy = y + mainH;
    if (rowPlaces) {
      var n = rowPlaces.length, tot = n * bw + (n - 1) * pad * 2, x0 = flo((W - tot) / 2), by = cy + flo((rowH - bh) / 2);
      rowPlaces.forEach(function (mk, i) { html += markCard(mk, bw, bh, x0 + i * (bw + pad * 2), by); });
      cy += rowH;
    }
    if (mapH > 0) {
      html += hline(cy) + box(0, cy + LINE, W, mapH, "overflow:hidden;cursor:pointer", routeMap(preview, W, mapH, flo(S * 0.018), false, lvl), "", "map");
      cy += LINE + mapH;
    }
    if (dockCardOn) html += dockCard(m.docks, cy, dockRows);
    else {
      if (climb) { html += shift(climb.html, cy); cy += climb.h + LINE; }
      if (notes) html += shift(notes.html, cy);
    }
    cy = y + h - stripH;
    html += stats(m.cells, cy, stripH, m.progress, profile);
    return html;
  }
  // Blocks built at y = 0 are moved down by wrapping them.
  function shift(html, y) { return '<div class="a" style="left:0;top:' + P(y) + ';width:' + P(W) + ';height:0">' + html + "</div>"; }

  // ---- no connection to the route: the dinosaur (buildStale) ----
  var DINO = ["..........#######", "..........##.#####", "..........#######.", "..........#######.", "..........####...", "#........#####...", "#.......######...", "##.....#######.#.", "###...#########..",
    "####.##########..", ".###############.", "..#############..", "...###########...", "....#########....", "......###.##.....", "......##...#.....", "......#....#.....", "......##...##...."];
  var CACTUS = ["...##...", ".#.##.#.", ".#.##.#.", ".#.##.#.", ".#.##.#.", ".###..#.", "...####.", "...##...", "...##...", "...##...", "...##...", "...##..."];
  function sprite(rows, scale) {
    var out = "";
    rows.forEach(function (row, r) { for (var c = 0; c < row.length; c++) if (row[c] === "#") out += '<rect x="' + c * scale + '" y="' + r * scale + '" width="' + scale + '" height="' + scale + '"/>'; });
    return '<svg viewBox="0 0 ' + rows[0].length * scale + " " + rows.length * scale + '" style="width:' + P(rows[0].length * scale) + ";height:" + P(rows.length * scale) + ';display:block" fill="#000">' + out + "</svg>";
  }
  function buildStale(m, h, y) {
    var stripH = flo(S * 0.15), barH = flo(S * 0.085), cardH = h - barH - stripH, html = "";
    html += box(0, y, W, barH, "background:#000;color:#fff", ctext(m.stale + " · may be out of date", 0.04, true, W - 2 * MARGIN), "ctr");
    var scale = max(2, flo(min(S * 0.22, cardH * 0.4) / DINO.length));
    var street = (m.street || "") !== "" ? m.street : m.instruction || "";
    var content = '<div style="display:flex;flex-direction:column;align-items:center"><div style="display:flex;align-items:flex-end">' + sprite(DINO, scale) + '<span style="width:' + P(scale * 2) + '"></span>' + sprite(CACTUS, scale) + "</div>" +
      '<span style="height:' + P(flo(S * 0.04)) + '"></span><div class="t tb" style="font-size:' + P(fs(0.07)) + ";font-weight:700;text-align:center;width:" + P(flo(W * 0.8)) + '">' + esc(street) + "</div></div>";
    html += card(MARGIN, y + barH + flo(MARGIN / 2), W - 2 * MARGIN, cardH - MARGIN, flo(S * 0.06), LINE * 2, false, content);
    html += stats(m.cells, y + barH + cardH, stripH, null, null);
    return html;
  }


  // ---- the ready screen and other plain messages (buildStatus) ----
  function gauge(x, y, w, hh, filled, total) {
    var gap = max(3, flo(w / 130)), seg = flo((w - (total - 1) * gap) / total), border = max(2, flo(hh / 12)), out = "";
    for (var i = 0; i < total; i++) {
      var sx = x + i * (seg + gap);
      out += box(sx, y, seg, hh, "background:#000");
      if (i >= filled) out += box(sx + border, y + border, seg - 2 * border, hh - 2 * border, "background:#fff");
    }
    return out;
  }
  // "My bike": a black pill with the bike and the name, and for a shared bike the nearest stations (two at most).
  function bikeChip(m, y, o) {
    var b = m.bike, bp = flo(S * 0.06), bgap = flo(S * 0.02), ch = flo(S * 0.12), sh = flo(S * 0.1), walkW = flo(W * 0.27), near = (b.near || []).slice(0, 2);
    var app = o.walkApp, rows = [], hTotal = ch + bgap, real = ch + bgap, noteH = 0;
    if (b.note) { noteH = th(0.036); hTotal += noteH + bgap; real += noteH + bgap; }
    // The e-reader plans each station a gap taller than it draws it, and centres what it drew in the planned room.
    near.forEach(function (st) {
      var textW = W - 2 * bp - walkW - bgap, textH = th(0.04) + th(0.032) + flo(S * 0.03), rowH = max(textH, sh);
      rows.push({ st: st, textW: textW, textH: textH, rowH: rowH, h: LINE + bgap + rowH + bgap });
      hTotal += LINE + bgap + max(textH + bgap, sh) + bgap; real += LINE + bgap + rowH + bgap;
    });
    var html = "", pillW = flo(W * 0.74), m2 = flo(ch * 0.08), pillH = ch - 2 * m2, icon = flo(ch * 0.6), cy = y;
    var label = '<div style="display:flex;align-items:center;max-width:' + P(pillW - 2 * bgap) + '">' + ico(b.icon || "bike_city", icon) + '<span style="width:' + P(bgap) + '"></span>' + ctext(b.chip, 0.045, true, pillW - ch * 2) +
      '<span style="width:' + P(bgap) + '"></span>' + text("▾", 0.045, true) + "</div>";
    html += card(flo((W - pillW) / 2), cy + m2, pillW, pillH, flo(pillH / 2), 0, true, label, "", "bike");
    cy += ch + bgap;
    // Rows are a left margin plus content, centred as a whole: so they start half a margin further right.
    var bx = flo(bp / 2) + bp, nx = flo((W - (bp + min(ceil(tw(b.note || "", fs(0.036), false)), W - 2 * bp))) / 2) + bp;
    if (b.note) { html += box(nx, cy, W - 2 * bp, noteH, "justify-content:flex-start", ctext(b.note, 0.036, false, W - 2 * bp), "ctr"); cy += noteH + bgap; }
    rows.forEach(function (r) {
      html += box(bx, cy, W - 2 * bp, max(2, LINE), "background:#000"); cy += max(2, LINE) + bgap;
      var st = r.st, total = max(1, (st.bikes || 0) + (st.free || 0)), gh = flo(S * 0.03), ty = cy + flo((r.rowH - r.textH) / 2);
      html += box(bx, ty, r.textW, th(0.04), "justify-content:flex-start", ctext(st.name || st.text, 0.04, true, r.textW), "ctr");
      html += box(bx, ty + th(0.04), r.textW, th(0.032), "justify-content:flex-start", ctext((st.bikes || 0) + " bikes · " + (st.free || 0) + " docks", 0.032, false, r.textW), "ctr");
      html += gauge(bx, ty + th(0.04) + th(0.032), r.textW, gh, flo((st.bikes || 0) / total * 12 + 0.5), 12);
      if (app) html += button("Walk", bx + r.textW + bgap, cy + flo((r.rowH - sh) / 2), walkW, sh, "bike/go/" + st.id + "/" + app.id, false, false);
      cy += r.rowH + bgap;
    });
    return { h: hTotal, real: real, html: html, ch: ch, bgap: bgap };
  }
  function buildStatus(m, h, y, o) {
    var hasPlaces = m.places && m.places.length > 0, tf = hasPlaces ? 0.07 : 0.09, html = "";
    var detailH = 0, colH = th(tf);
    if (!hasPlaces) { detailH = wrapLines(m.detail || "", fs(0.045), false, flo(W * 0.8)) * Math.round(1.3 * fs(0.045)) + 4; colH += flo(S * 0.02) + detailH; }
    var inner = function () {
      var c = text(m.title, tf, true);
      if (!hasPlaces) c += '<span style="height:' + P(flo(S * 0.02)) + '"></span><div class="t tb" style="font-size:' + P(fs(0.045)) + ';white-space:pre-line;text-align:center;width:' + P(flo(W * 0.8)) + '">' + esc(m.detail || "") + "</div>";
      return c;
    };
    if (m.summary) colH = flo(S * 0.3);   // the title (and detail) sit in a black card
    function col(y0) {
      if (m.summary) return card(MARGIN, y0, W - 2 * MARGIN, colH, flo(S * 0.06), 0, true, '<div style="display:flex;flex-direction:column;align-items:center">' + inner() + "</div>");
      var c = box(0, y0, W, th(tf), "", text(m.title, tf, true), "ctr");
      if (!hasPlaces) c += box(flo(W * 0.1), y0 + th(tf) + flo(S * 0.02), flo(W * 0.8), detailH, "", '<div class="t tb" style="font-size:' + P(fs(0.045)) + ';white-space:pre-line;text-align:center;width:100%">' + esc(m.detail || "") + "</div>", "ctr");
      return c;
    }
    var chip = m.bike ? bikeChip(m, 0, o) : null;
    if (!m.places) {
      var tot = colH + (chip ? chip.bgap + chip.real : 0), top = y + max(0, flo((h - tot) / 2));
      html += col(top);
      if (chip) html += shift(bikeChip(m, 0, o).html, top + colH + chip.bgap);
      return html;
    }
    var pad = flo(S * 0.03), gap = flo(S * 0.025), bw = flo((W - 2 * pad - gap) / 2), bh = flo(S * 0.14), titleH = colH, hintH = 0, hint = null;
    if (!m.can_open_apps) { hint = "To start routes from here, allow “opening apps” in Velin."; hintH = pad + wrapLines(hint, fs(0.035), false, W - 2 * pad) * Math.round(1.3 * fs(0.035)) + 4; }
    var n = m.places.length, rows, more = false, back = false, showAll = o.placesAll && n > 0, chipOn = chip && !showAll;
    if (showAll) { var avail = flo((h - titleH - 3 * pad - bh + gap) / (bh + gap)); rows = max(1, min(ceil(n / 2), avail)); back = true; }
    else {
      var reserve = titleH + pad + (chip ? chip.h + pad : 0) + hintH, fit = max(2, flo((h - reserve + gap) / (bh + gap)));
      rows = min(ceil(n / 2), fit); more = ceil(n / 2) > fit;
    }
    var cells = rows * 2, gridH = rows * bh + (rows - 1) * gap, total = titleH + pad + gridH + (back ? pad + bh : 0) + (chipOn ? chip.h + pad : 0) + hintH;
    var top2 = y + max(0, (chip || more) ? min(pad, flo((h - total) / 2)) : flo((h - total) / 2));
    var realAll = titleH + pad + gridH + (back ? pad + bh : 0) + (chipOn ? chip.real + pad : 0) + hintH;
    top2 += flo((total - realAll) / 2);
    html += col(top2);
    var gy = top2 + titleH + pad;
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < 2; c++) {
        var i = r * 2 + c, x = pad + c * (bw + gap);
        if (more && i + 1 === cells) html += button("More places ›", x, gy, bw, bh, "places/more", true, false);
        else if (m.places[i] !== undefined) html += button(m.places[i], x, gy, bw, bh, "route/" + i, true, false);
      }
      gy += bh + gap;
    }
    var next = gy - gap + pad;
    if (back) { html += button("Back", pad, next, W - 2 * pad, bh, "places/back", false, false); next += bh + pad; }
    if (chipOn) { html += shift(bikeChip(m, 0, o).html, next); next += chip.real + pad; }
    if (hint) html += box(pad, next, W - 2 * pad, hintH - pad, "", '<div class="t tb" style="font-size:' + P(fs(0.035)) + ';text-align:center;width:100%">' + esc(hint) + "</div>", "ctr");
    if (m.route_problem) html += box(pad, y + h - 2 * th(0.04), W - 2 * pad, 2 * th(0.04), "", ctext(m.route_problem, 0.04, true, W - 2 * pad), "ctr");
    return html;
  }

  // ---- the whole ride screen: header, body, message, controls (RideScreen:build) ----
  // Returns { html, bodyTop, bodyH, native } : when `native` is false the caller fills the body area itself.
  function layout(m, opts) {
    var y = HEADER_H + LINE, head = "", lvl = opts.level;
    head += header(m);
    var call = null;
    if (m.call) { call = callBanner(m.call, y); head += call.html; y += call.h; }
    var noBar = m.hide_media || !m.media, rowH = noBar ? 0 : ROW_H + LINE, msg = null, msgH = 0;
    if (m.message) { msg = messageBanner(m.message, H - rowH - flo(S * 0.17)); msgH = msg.h + LINE; }
    var bodyH = H - y - msgH - rowH, bodyY = y, tail = "";
    if (msg) tail += hline(H - rowH - msg.h - LINE) + msg.html;
    if (!noBar) tail += controls(m.media, H - ROW_H, !!m.drawer);
    var body = "", native = true;
    if (opts.legacy) native = false;
    else if (m.map_big && !(m.docks && !m.docks.on_map)) body = buildMap(m, bodyH, bodyY, lvl);
    else if (m.stale) body = buildStale(m, bodyH, bodyY);
    else if (m.mode !== "nav") body = buildStatus(m, bodyH, bodyY, opts);
    else body = buildNav(m, bodyH, !!m.call, bodyY, lvl);
    return { head: head, body: body, tail: tail, bodyY: bodyY, bodyH: bodyH, native: native };
  }

  root.Ride = { pan: pan, layout: layout, px: P, dims: dims, size: function () { return { w: W, h: H, s: S }; }, esc: esc };
})(window);
