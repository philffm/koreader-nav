// Ride: a bike display for Velin, the phone app of velin-nav (kindle-palmos). ride.sh asks the phone and
// runs velin-nav's own logic; this app draws the lines of PALM/Ride/model and writes what was tapped to
// PALM/Ride/request. While PALM/Ride/active exists the helper is at work.
#include <PalmOS.h>
#include <VFSMgr.h>
#include "resource.h"
#include "../kui.h"

#define BASE "/PALM/Ride"
#define MAXL 8000
#define MAXPL 6

enum { B_PLAY = 1, B_PREV, B_NEXT, B_VOLDOWN, B_VOLUP, B_ANSWER, B_DECLINE, B_REPLY, B_DISMISS, B_YES, B_NO,
  B_SETUP, B_STRAVA, B_BIKE, B_OWN, B_SHARED, B_REMEMBER, B_DONE, B_SOS, B_VOICE, B_GEAR, B_SOSCANCEL, B_SOSNOW,
  B_SOSSTOP, B_STOPYES, B_STOPNO, B_SOSDIAL, B_SOSRETRY, B_SOSCLOSE, B_PIN, B_APPS, B_PBACK, B_MORE, B_PLBACK, B_WALKAPP, B_PLACE = 100, B_TYPE = 200,
  B_GO = 300, B_PROW = 400, B_AROW = 420, B_DK = 440, B_MK = 450, B_PL = 460, B_DGO = 470, B_QBTN = 471, B_QROW = 480, B_SNIGHT = 490, B_SSTREETS, B_SPAIR, B_SBACK };

static UInt16 vol;
static char raw[MAXL], shown[MAXL], buf[MAXL];
static char use[MAXL];
static UInt32 started;
static Boolean noHelper;              // nothing wrote a model: the system is older than 0.40
// the model, pointing into buf
static const char *mode_, *title, *icon, *dist, *unit, *banner, *stale, *progress;
static const char *head[4], *detail[4], *instr[3], *cellL[4], *cellV[4], *cellA[4], *place[MAXPL], *note[2];
static UInt16 nhead, ndetail, ninstr, ncell, nplace, nnote;
static const char *media[4], *call[3], *msg[3], *confirm[4];
static Boolean hasMedia, hasCall, hasMsg, hasConfirm;
// The street map: polylines in a 402 x 186 box ("x,y,x,y,..."), the route and the streets, you and the turn
#define MAXRT 6
#define MAXSTR 48
static const char *rt[MAXRT], *st[MAXSTR];
static Boolean stMajor[MAXSTR], hasTurn;
static UInt16 nrt, nst;
static Int16 youX, youY, turnX, turnY;
// Bike docks as dots with the free docks (on the map), the suggested one with Go, places on the map,
// and the badges around the arrow when there is no map: slot, kind, distance, direction, id, free
#define MAXDK 5
#define MAXMK 3
static Int16 dkX[MAXDK], dkY[MAXDK], plX[MAXMK], plY[MAXMK];
static const char *dkFree[MAXDK], *dkId[MAXDK], *pl[MAXMK][3], *dbest[4], *mk[MAXMK][6];
static Boolean dkBest[MAXDK], hasDbest;
static UInt16 ndk, npl, nmk;
// Night mode (the phone says when it is dark; a setting overrides), the settings page, the music list
#define MAXQ 6
static const char *qrow[MAXQ][2];
static UInt16 nqrow;
static Boolean modelDark, hasQBtn, hasQueue, settingsOpen;
static char night = 'a';   // a: automatic, o: off, n: on
// The climb ahead: the route's heights (0..100), where you are, the steep stretch just ahead; a route problem the phone reports
#define MAXPF 48
static UInt8 pfH[MAXPF];
static UInt16 npf, pfDone;
static const char *climbL, *climbUp, *climbGr, *rprob;
static Boolean hasClimb;
static const char *lvl;   // all, main or off: how many streets; a tap on the map changes it
static Coord mapTop;      // where the map is on screen (0: none)
// My bike: the chip, the nearest stations (with the map apps that can walk there) and the picker
#define MAXST 3
#define MAXAPP 3
static const char *bikeChip, *bikeNote, *bapp[MAXAPP][2], *bnear[MAXST][2], *pick[4], *ptype[6][3];
static UInt16 nbapp, nbnear, nptype;
static UInt16 walkIdx;       // which map app Walk opens (Walk with)
static Boolean placesAll;    // the full list of saved places
static Boolean hasBike, hasPick, pickOpen;
// The emergency alert: its screens, and the SOS button in the bar when contacts are set up
static const char *sosPhase, *sosLeft, *sosTo, *sosNum, *sosSent;
static Boolean hasSos, sosDial, hasSosBtn, stopAsk;
// The pin's list and the app tiles, as the phone sends them
#define MAXROW 6
static const char *prow[MAXROW][3], *arow[MAXROW][2], *pempty;
static UInt16 nprow, narow;
static Boolean hasPin, hasAppsBtn, hasPanel, hasApps;
#define BAR 46   // the bar under the clock: SOS, voice, setup

static UInt32 readFile(const char *path, char *to, UInt32 max) {
  FileRef f;
  UInt32 got = 0;
  to[0] = 0;
  if (VFSFileOpen(vol, path, vfsModeRead, &f) != errNone) return 0;
  VFSFileRead(f, max - 1, to, &got);
  VFSFileClose(f);
  to[got] = 0;
  return got;
}
static void request(const char *cmd) {
  static char all[400];
  readFile(BASE "/request", all, sizeof(all));
  if (StrLen(all) + StrLen(cmd) + 2 >= sizeof(all)) all[0] = 0;
  StrCat(all, cmd); StrCat(all, "\n");
  kWriteFile(BASE, BASE "/request", all, StrLen(all));
}
static const char *field(char **p) {   // the next |-separated field of a line
  char *s = *p, *q = s;
  while (*q && *q != '|') q++;
  if (*q) *q++ = 0;
  *p = q;
  return s;
}
static void parse(void) {
  char *p, *e;
  mode_ = "message"; title = "Connecting..."; icon = dist = unit = banner = stale = progress = "";
  nhead = ndetail = ninstr = ncell = nplace = nnote = 0;
  hasMedia = hasCall = hasMsg = hasConfirm = false;
  nrt = nst = 0; hasTurn = false; lvl = "off"; mapTop = 0; youX = 201; youY = 234;
  ndk = npl = nmk = 0; hasDbest = false; modelDark = hasQBtn = hasQueue = false; nqrow = 0; npf = 0; hasClimb = false; rprob = "";
  hasPin = hasAppsBtn = hasPanel = hasApps = false; nprow = narow = 0; pempty = "";
  hasSos = hasSosBtn = false; sosPhase = sosLeft = sosTo = sosNum = sosSent = ""; sosDial = false;
  hasBike = hasPick = false; nbapp = nbnear = nptype = 0; bikeChip = bikeNote = "";
  if (noHelper) {   // Shelf brings only this app; ride.sh comes with the system update
    title = "Needs the system update 0.40";
    detail[ndetail++] = "System > Software, then start";
    detail[ndetail++] = "Palm OS again.";
  }
  MemMove(buf, use, MAXL);
  for (p = buf; *p; p = e) {
    char *line = p;
    const char *k;
    for (e = p; *e && *e != '\n'; e++) ;
    if (*e) *e++ = 0;
    k = field(&line);
    if (!StrCompare(k, "mode")) mode_ = field(&line);
    else if (!StrCompare(k, "head") && nhead < 4) head[nhead++] = field(&line);
    else if (!StrCompare(k, "title")) title = field(&line);
    else if (!StrCompare(k, "detail") && ndetail < 4) detail[ndetail++] = field(&line);
    else if (!StrCompare(k, "icon")) icon = field(&line);
    else if (!StrCompare(k, "dist")) { dist = field(&line); unit = field(&line); }
    else if (!StrCompare(k, "instr") && ninstr < 3) instr[ninstr++] = field(&line);
    else if (!StrCompare(k, "banner")) banner = field(&line);
    else if (!StrCompare(k, "stale")) stale = field(&line);
    else if (!StrCompare(k, "progress")) progress = field(&line);
    else if (!StrCompare(k, "note") && nnote < 2) note[nnote++] = field(&line);
    else if (!StrCompare(k, "place") && nplace < MAXPL) place[nplace++] = field(&line);
    else if (!StrCompare(k, "cell") && ncell < 4) { cellL[ncell] = field(&line); cellV[ncell] = field(&line); cellA[ncell] = field(&line); ncell++; }
    else if (!StrCompare(k, "media")) { UInt16 i; for (i = 0; i < 4; i++) media[i] = field(&line); hasMedia = true; }
    else if (!StrCompare(k, "call")) { UInt16 i; for (i = 0; i < 3; i++) call[i] = field(&line); hasCall = true; }
    else if (!StrCompare(k, "msg")) { UInt16 i; for (i = 0; i < 3; i++) msg[i] = field(&line); hasMsg = true; }
    else if (!StrCompare(k, "rt") && nrt < MAXRT) rt[nrt++] = field(&line);
    else if (!StrCompare(k, "st") && nst < MAXSTR) { stMajor[nst] = field(&line)[0] == '1'; st[nst++] = field(&line); }
    else if (!StrCompare(k, "lvl")) lvl = field(&line);
    else if (!StrCompare(k, "rprob")) rprob = field(&line);
    else if (!StrCompare(k, "dark")) modelDark = field(&line)[0] == '1';
    else if (!StrCompare(k, "qbtn")) hasQBtn = true;
    else if (!StrCompare(k, "queue")) hasQueue = true;
    else if (!StrCompare(k, "qrow") && nqrow < MAXQ) { qrow[nqrow][0] = field(&line); qrow[nqrow][1] = field(&line); nqrow++; }
    else if (!StrCompare(k, "prof")) {
      const char *c;
      pfDone = StrAToI(field(&line)); npf = 0;
      for (c = field(&line); *c && npf < MAXPF; npf++) {
        pfH[npf] = (UInt8)StrAToI(c);
        while (*c && *c != ',') c++;
        if (*c == ',') c++;
      }
    }
    else if (!StrCompare(k, "climb")) { climbL = field(&line); climbUp = field(&line); climbGr = field(&line); hasClimb = true; }
    else if (!StrCompare(k, "dk") && ndk < MAXDK) { dkX[ndk] = StrAToI(field(&line)); dkY[ndk] = StrAToI(field(&line)); dkFree[ndk] = field(&line); dkBest[ndk] = field(&line)[0] == '1'; dkId[ndk] = field(&line); ndk++; }
    else if (!StrCompare(k, "pl") && npl < MAXMK) { plX[npl] = StrAToI(field(&line)); plY[npl] = StrAToI(field(&line)); pl[npl][0] = field(&line); pl[npl][1] = field(&line); pl[npl][2] = field(&line); npl++; }
    else if (!StrCompare(k, "dbest")) { UInt16 i; for (i = 0; i < 4; i++) dbest[i] = field(&line); hasDbest = true; }
    else if (!StrCompare(k, "mark") && nmk < MAXMK) { UInt16 i; for (i = 0; i < 6; i++) mk[nmk][i] = field(&line); nmk++; }
    else if (!StrCompare(k, "you")) { youX = StrAToI(field(&line)); youY = StrAToI(field(&line)); }
    else if (!StrCompare(k, "turn")) { turnX = StrAToI(field(&line)); turnY = StrAToI(field(&line)); hasTurn = true; }
    else if (!StrCompare(k, "bike")) { bikeChip = field(&line); bikeNote = field(&line); hasBike = true; }
    else if (!StrCompare(k, "bapp") && nbapp < MAXAPP) { bapp[nbapp][0] = field(&line); bapp[nbapp][1] = field(&line); nbapp++; }
    else if (!StrCompare(k, "bnear") && nbnear < MAXST) { bnear[nbnear][0] = field(&line); bnear[nbnear][1] = field(&line); nbnear++; }
    else if (!StrCompare(k, "pick")) { UInt16 i; for (i = 0; i < 4; i++) pick[i] = field(&line); hasPick = true; }
    else if (!StrCompare(k, "ptype") && nptype < 6) { UInt16 i; for (i = 0; i < 3; i++) ptype[nptype][i] = field(&line); nptype++; }
    else if (!StrCompare(k, "sosbtn")) hasSosBtn = true;
    else if (!StrCompare(k, "pin")) hasPin = true;
    else if (!StrCompare(k, "appsbtn")) hasAppsBtn = true;
    else if (!StrCompare(k, "panel")) hasPanel = true;
    else if (!StrCompare(k, "apps")) hasApps = true;
    else if (!StrCompare(k, "pempty")) pempty = field(&line);
    else if (!StrCompare(k, "prow") && nprow < MAXROW) { prow[nprow][0] = field(&line); prow[nprow][1] = field(&line); prow[nprow][2] = field(&line); nprow++; }
    else if (!StrCompare(k, "arow") && narow < MAXROW) { arow[narow][0] = field(&line); arow[narow][1] = field(&line); narow++; }
    else if (!StrCompare(k, "sos")) { sosPhase = field(&line); sosLeft = field(&line); sosTo = field(&line); sosDial = field(&line)[0] == '1'; sosNum = field(&line); sosSent = field(&line); hasSos = true; }
    else if (!StrCompare(k, "confirm")) { UInt16 i; for (i = 0; i < 4; i++) confirm[i] = field(&line); hasConfirm = true; }
  }
  if (!hasPick || StrCompare(mode_, "message")) pickOpen = false;
  if (!hasSos || StrCompare(sosPhase, "sent")) stopAsk = false;
}

// ------------------------------------------------------------------ drawing
// a filled polygon, scan line by scan line (points in pairs; up to 8 of them)
static Boolean ink = true;   // false draws white, for a halo
static Int16 gs = 100;       // the turn arrow's size in percent
static void fillPoly(const Int16 *pt, UInt16 n) {
  Int16 y, y0 = pt[1], y1 = pt[1];
  UInt16 i, j, k;
  for (i = 1; i < n; i++) { if (pt[2 * i + 1] < y0) y0 = pt[2 * i + 1]; if (pt[2 * i + 1] > y1) y1 = pt[2 * i + 1]; }
  for (y = y0; y < y1; y++) {
    Int16 xs[8];
    UInt16 nx = 0;
    for (i = 0, j = n - 1; i < n; j = i++) {
      Int32 ax = pt[2 * j], ay = pt[2 * j + 1], bx = pt[2 * i], by = pt[2 * i + 1];
      if ((ay <= y) != (by <= y) && nx < 8) xs[nx++] = ax + (bx - ax) * (2 * (y - ay) + 1) / (2 * (by - ay));
    }
    for (i = 1; i < nx; i++) { Int16 v = xs[i]; for (k = i; k && xs[k - 1] > v; k--) xs[k] = xs[k - 1]; xs[k] = v; }
    for (i = 0; i + 1 < nx; i += 2) if (xs[i + 1] > xs[i]) kFill(xs[i], y, xs[i + 1] - xs[i], 1, ink);
  }
}
#define TH 11   // half the arrow's width
#define THS (TH * gs / 100)
static Int16 isqrt(Int32 v) { Int32 r = v, q = (r + 1) / 2; if (v <= 0) return 0; while (q < r) { r = q; q = (r + v / r) / 2; } return r; }
static void strokeT(Int16 x0, Int16 y0, Int16 x1, Int16 y1, Int16 th) {
  Int32 dx = x1 - x0, dy = y1 - y0, len = isqrt(dx * dx + dy * dy);
  Int16 px, py, q[8];
  if (!len) return;
  px = -dy * th / len; py = dx * th / len;
  q[0] = x0 + px; q[1] = y0 + py; q[2] = x1 + px; q[3] = y1 + py; q[4] = x1 - px; q[5] = y1 - py; q[6] = x0 - px; q[7] = y0 - py;
  fillPoly(q, 4);
}
static void stroke(Int16 x0, Int16 y0, Int16 x1, Int16 y1) { strokeT(x0, y0, x1, y1, THS < 1 ? 1 : THS); }
static void joint(Int16 x, Int16 y) {   // a round-ish knee
  Int16 t = THS, k = 4 * gs / 100, q[16] = { x - t, y - k, x - k, y - t, x + k, y - t, x + t, y - k, x + t, y + k, x + k, y + t, x - k, y + t, x - t, y + k };
  fillPoly(q, 8);
}
static void headAt(Int16 x, Int16 y, Int16 dx, Int16 dy) {   // the arrow head beyond (x, y), towards (dx, dy)
  Int32 len = isqrt((Int32)dx * dx + (Int32)dy * dy);
  Int16 ux = dx * 100 / len, uy = dy * 100 / len, q[6];
  q[0] = x + ux * 34 * gs / 10000; q[1] = y + uy * 34 * gs / 10000;
  q[2] = x - uy * 28 * gs / 10000; q[3] = y + ux * 28 * gs / 10000;
  q[4] = x + uy * 28 * gs / 10000; q[5] = y - ux * 28 * gs / 10000;
  fillPoly(q, 3);
}
// a path of n points and its head; x mirrored for the left turns
static void arrow(const Int16 *pt, UInt16 n, Int16 cx, Int16 y, Boolean mirror) {
  Int16 p[12];
  UInt16 i;
  for (i = 0; i < n; i++) { p[2 * i] = cx + (mirror ? -pt[2 * i] : pt[2 * i]) * gs / 100; p[2 * i + 1] = y + pt[2 * i + 1] * gs / 100; }
  for (i = 0; i + 1 < n; i++) stroke(p[2 * i], p[2 * i + 1], p[2 * i + 2], p[2 * i + 3]);
  for (i = 1; i + 1 < n; i++) joint(p[2 * i], p[2 * i + 1]);
  headAt(p[2 * n - 2], p[2 * n - 1], p[2 * n - 2] - p[2 * n - 4], p[2 * n - 1] - p[2 * n - 3]);
}
// the turn, 160 high from y
static void turnIcon(const char *name, Int16 cx, Int16 y) {
  static const Int16 straight[] = { 0, 156, 0, 36 }, right[] = { -40, 156, -40, 66, 40, 66 },
    slight[] = { -24, 156, -24, 92, 28, 40 }, sharp[] = { -30, 156, -30, 46, 26, 102 },
    uturn[] = { 36, 156, 36, 40, -36, 40, -36, 112 };
  Boolean left = StrStr(name, "left") != NULL;
  if (!StrCompare(name, "finish")) {   // a flag
    UInt16 i, j;
    kFill(cx - 44, y + 10, 8, 146, true);
    for (j = 0; j < 4; j++) for (i = 0; i < 5; i++) if ((i + j) % 2 == 0) kFill(cx - 36 + i * 18, y + 10 + j * 18, 18, 18, true);
    kFrame(cx - 36, y + 10, 90, 72, 2);
  } else if (!StrCompare(name, "roundabout")) {   // the way in from below, the ring, a way out
    static const Int16 ring[] = { 0, 36, 26, 26, 36, 0, 26, -26, 0, -36, -26, -26, -36, 0, -26, 26, 0, 36 };
    UInt16 i;
    for (i = 0; i < 8; i++) {
      stroke(cx + ring[2 * i], y + 70 + ring[2 * i + 1], cx + ring[2 * i + 2], y + 70 + ring[2 * i + 3]);
      joint(cx + ring[2 * i], y + 70 + ring[2 * i + 1]);
    }
    stroke(cx, y + 156, cx, y + 106);
    stroke(cx + 36, y + 70, cx + 62, y + 70);
    headAt(cx + 62, y + 70, 1, 0);
  }
  else if (StrStr(name, "uturn")) arrow(uturn, 4, cx, y, !StrCompare(name, "uturn_right"));
  else if (StrStr(name, "sharp")) arrow(sharp, 3, cx, y, left);
  else if (StrStr(name, "slight") || StrStr(name, "exit")) arrow(slight, 3, cx, y, left);
  else if (StrStr(name, "right") || left) arrow(right, 3, cx, y, left);
  else arrow(straight, 2, cx, y, false);
}

// "x,y,x,y,..." in the map box, drawn at (ox, oy); `join` puts a square at every knee
static void polyline(const char *s, Coord ox, Coord oy, Int16 half, Boolean join) {
  Int16 x0 = 0, y0 = 0, x, y;
  Boolean have = false;
  while (*s) {
    x = StrAToI(s); while (*s && *s != ',') s++; if (*s) s++;
    y = StrAToI(s); while (*s && *s != ',') s++; if (*s) s++;
    if (have) strokeT(ox + x0, oy + y0, ox + x, oy + y, half);
    if (join) kFill(ox + x - half, oy + y - half, 2 * half, 2 * half, ink);
    x0 = x; y0 = y; have = true;
  }
}
// you: an arrow pointing up, with a white edge
// a filled disc, row by row
static void disc(Coord cx, Coord cy, Coord r, Boolean black) {
  Coord dy;
  for (dy = -r; dy <= r; dy++) {
    Coord hw = 0;
    while ((hw + 1) * (hw + 1) + dy * dy <= r * r) hw++;
    kFill(cx - hw, cy + dy, 2 * hw + 1, 1, black);
  }
}
// a place kind in two or three letters (Palm has no pictures for them)
static const char *kindShort(const char *k) {
  if (!StrCompare(k, "water")) return "Wa";
  if (!StrCompare(k, "cafe")) return "Cafe";
  if (!StrCompare(k, "toilets")) return "WC";
  if (!StrCompare(k, "bakery")) return "Bak";
  if (!StrCompare(k, "pump")) return "Pump";
  if (!StrCompare(k, "shop")) return "Shop";
  if (!StrCompare(k, "station")) return "Stn";
  if (!StrCompare(k, "shelter")) return "Roof";
  if (!StrCompare(k, "parking")) return "P";
  return "Pl";
}
// the way to a place as a short mark
static const char *dirMark(const char *d) {
  Int16 v = StrAToI(d);
  if (!d[0]) return "";
  return v <= -90 ? "<" : v < 0 ? "<^" : v == 0 ? "^" : v < 90 ? "^>" : ">";
}
static void youMark(Coord x, Coord y) {
  Int16 big[8] = { x, y - 26, x + 18, y + 18, x, y + 8, x - 18, y + 18 }, small[8] = { x, y - 20, x + 13, y + 13, x, y + 6, x - 13, y + 13 };
  ink = false; fillPoly(big, 4); ink = true; fillPoly(small, 4);
}

static void wrapC(const char *s, Coord y, FontID f) {   // centred, cut to the screen
  FontID old = FntSetFont(f);
  UInt16 len = StrLen(s);
  while (len && FntCharsWidth(s, len) > W - 12) len--;
  WinDrawChars(s, len, (W - FntCharsWidth(s, len)) / 2, y);
  FntSetFont(old);
}
static void button(UInt16 id, const char *label, Coord x, Coord y, Coord w, Coord h, Boolean inv) {
  KButton *b = kAdd(id, label, x, y, w, h);
  b->inv = inv;
  kDrawButton(b, boldFont);
}
// big distance in seven segments; returns the width
static Coord digits(const char *s, Coord x, Coord y, Coord h, Boolean draw_) {
  static const UInt8 seg[10] = { 0x3f, 0x06, 0x5b, 0x4f, 0x66, 0x6d, 0x7d, 0x07, 0x7f, 0x6f };
  Coord w = h / 2, t = h / 8, x0 = x;
  for (; *s; s++) {
    if (*s >= '0' && *s <= '9') {
      UInt8 m = seg[*s - '0'];
      if (draw_) {
        if (m & 1) kFill(x + t, y, w - 2 * t, t, true);
        if (m & 2) kFill(x + w - t, y + t, t, h / 2 - t, true);
        if (m & 4) kFill(x + w - t, y + h / 2, t, h / 2 - t, true);
        if (m & 8) kFill(x + t, y + h - t, w - 2 * t, t, true);
        if (m & 16) kFill(x, y + h / 2, t, h / 2 - t, true);
        if (m & 32) kFill(x, y + t, t, h / 2 - t, true);
        if (m & 64) kFill(x + t, y + h / 2 - t / 2, w - 2 * t, t, true);
      }
      x += w + t + 2;
    } else if (*s == '.' || *s == ',') { if (draw_) kFill(x, y + h - t, t, t, true); x += 2 * t + 2; }
  }
  return x - x0;
}

// the emergency screens: a black title, then everything big and few
// the end of every picture: at night the whole screen is turned around
static void endDraw(void) {
  if (night == 'n' || (night == 'a' && modelDark)) {
    RectangleType all;
    RctSetRectangle(&all, 0, 0, W, H);
    WinInvertRectangle(&all, 0);
  }
  WinScreenUnlock();
}
// settings: night mode, how many streets, the pairing; Back
static void drawSettings(void) {
  char t[48], sv[8];
  Coord y = KTITLE + 20;
  kTitle("Settings", "");
  readFile(BASE "/streets", sv, sizeof(sv));
  StrPrintF(t, "Night mode: %s", night == 'n' ? "On" : night == 'o' ? "Off" : "Auto");
  button(B_SNIGHT, t, 30, y, W - 60, 46, false); y += 58;
  StrPrintF(t, "Streets on the map: %s", sv[0] == 'a' ? "All" : sv[0] == 'm' ? "Main" : "None");
  button(B_SSTREETS, t, 30, y, W - 60, 46, false); y += 58;
  button(B_SPAIR, "Phone address and pairing code", 30, y, W - 60, 46, false); y += 58;
  wrapC("The phone is found on its hotspot by itself.", y, stdFont); y += 32;
  button(B_SBACK, "Back", 30, y, W - 60, 46, true);
}
static void drawSos(void) {
  char t[80];
  Coord y;
  if (!StrCompare(sosPhase, "countdown")) {
    Coord w = digits(sosLeft, 0, 0, 104, false);
    kTitle("Emergency alert", "");
    digits(sosLeft, (W - w) / 2, KTITLE + 26, 104, true);
    wrapC("Sending your position to", 196, stdFont);
    wrapC(sosTo, 220, largeBoldFont);
    button(B_SOSCANCEL, "CANCEL", 40, 272, W - 80, 64, true);
    button(B_SOSNOW, "Send now", 70, 350, W - 140, 44, false);
    wrapC("Your position is sent when it reaches 0.", 408, stdFont);
  } else if (!StrCompare(sosPhase, "sending")) {
    kTitle("Sending the alert", "");
    wrapC("Sending to", 120, stdFont);
    wrapC(sosTo, 148, largeBoldFont);
    StrPrintF(t, "Call %s if you need help right now.", sosNum);
    wrapC(t, 200, stdFont);
  } else if (!StrCompare(sosPhase, "sent")) {
    kTitle("Alert sent", "");
    StrPrintF(t, "%s have your position", sosTo);
    wrapC(t, 70, largeBoldFont);
    if (*sosSent) StrPrintF(t, "Sent %s. Updates every minute until you stop it.", sosSent); else StrCopy(t, "Updates every minute until you stop it.");
    wrapC(t, 120, stdFont);
    y = 286;
    if (sosDial) { StrPrintF(t, "Call %s", sosNum); button(B_SOSDIAL, t, 40, y, W - 80, 64, true); }
    button(B_SOSSTOP, "Stop sharing", 70, 362, W - 140, 44, false);
    if (stopAsk) {   // one question, in the middle: Keep is the safe answer
      kFill(30, 150, W - 60, 130, false);
      kFrame(30, 150, W - 60, 130, 3);
      kFill(30, 150, W - 60, 28, true);
      kText("Stop sharing?", 42, 153, boldFont, true);
      wrapC("They stop seeing where you are.", 192, stdFont);
      button(B_STOPYES, "Stop", 44, 226, (W - 100) / 2, 38, true);
      button(B_STOPNO, "Keep", 56 + (W - 100) / 2, 226, (W - 100) / 2, 38, false);
    }
  } else if (!StrCompare(sosPhase, "failed")) {
    kTitle("Alert not sent", "");
    wrapC("The alert did not go out.", 70, largeBoldFont);
    StrPrintF(t, "Check the signal. Call %s if you need help.", sosNum);
    wrapC(t, 110, stdFont);
    y = 190;
    if (sosDial) { StrPrintF(t, "Call %s", sosNum); button(B_SOSDIAL, t, 40, y, W - 80, 64, true); }
    button(B_SOSRETRY, "Try again", 70, 268, W - 140, 44, false);
    button(B_SOSCLOSE, "Close", 70, 324, W - 140, 44, false);
  } else {
    kTitle("No contact", "");
    wrapC("Cannot tell if it was sent.", 70, largeBoldFont);
    StrPrintF(t, "Call %s yourself if you need help.", sosNum);
    wrapC(t, 110, stdFont);
    button(B_SOSCLOSE, "Close", 70, 190, W - 140, 44, false);
  }
}
// the bar under the clock: SOS first (only with contacts set up), voice, setup (not while riding)
static void drawBar(void) {
  Coord x = 8, w, y = KTITLE + 4, sw = hasSosBtn ? 84 : 0;
  Boolean riding = !StrCompare(mode_, "nav");
  UInt16 n = 1 + (hasPin ? 1 : 0) + (!riding && hasAppsBtn ? 1 : 0) + (!riding ? 1 : 0);   // voice, and what can wait for a stop
  w = (W - 16 - sw - (hasSosBtn ? 8 : 0) - (n - 1) * 8) / n;
  if (hasSosBtn) { button(B_SOS, "SOS", x, y, sw, 36, true); x += sw + 8; }
  if (hasPin) { button(B_PIN, "Places", x, y, w, 36, hasPanel); x += w + 8; }
  button(B_VOICE, "Voice", x, y, w, 36, false); x += w + 8;
  if (!riding && hasAppsBtn) { button(B_APPS, "Apps", x, y, w, 36, hasApps); x += w + 8; }
  if (!riding) button(B_GEAR, "Setup", x, y, w, 36, false);
  kFill(0, KTITLE + BAR - 4, W, 3, true);
}

static void draw(void) {
  RectangleType r;
  Coord y, by = H - 40;
  UInt16 i;
  char t[80];
  Coord top;   // the bar's room, or none while a call, a message or a question has the screen
  WinScreenLock(winLockCopy);
  kScreen();
  RctSetRectangle(&r, 0, 0, W, H);
  WinEraseRectangle(&r, 0);
  kClear();
  if (hasSos) { drawSos(); endDraw(); return; }
  if (settingsOpen) { drawSettings(); endDraw(); return; }
  top = (hasCall || hasMsg || hasConfirm || (pickOpen && hasPick)) ? 0 : BAR;
  { DateTimeType d;   // no title tab: the clock, and at the right what the phone says (rain, its battery)
    TimSecondsToDateTime(TimGetSeconds(), &d);
    StrPrintF(t, "%d:%02d", d.hour, d.minute);
    kText(t, 8, 3, largeBoldFont, false);
    t[0] = 0;
    for (i = 0; i < nhead; i++)   // as many as fit, in the phone's order
      if (kTextW(t, boldFont) + kTextW(head[i], boldFont) + 12 < W - 80) { if (t[0]) StrCat(t, "  "); StrCat(t, head[i]); }
    kText(t, W - 8 - kTextW(t, boldFont), 6, boldFont, false);
    kFill(0, KTITLE - 3, W, 2, true); }
  if (hasConfirm) {
    wrapC(confirm[1], 90, largeBoldFont);
    wrapC(confirm[2], 130, largeBoldFont);
    button(B_YES, "Ride there", 40, 200, W - 80, 56, true);
    button(B_NO, confirm[3], 40, 270, W - 80, 44, false);
    endDraw();
    return;
  }
  if (hasQueue && nqrow) {   // the music list pulled up: tap a song to play it
    y = KTITLE + BAR + 6;
    wrapC("Up next", y, largeBoldFont);
    y += 32;
    for (i = 0; i < nqrow; i++, y += 46) button(B_QROW + i, qrow[i][1], 30, y, W - 60, 40, false);
    button(B_QBTN, "Close", 30, y + 4, W - 60, 40, true);
    drawBar();
    endDraw();
    return;
  }
  if (hasPanel || hasApps) {   // the pin's list or the app tiles take the screen, the bar stays
    y = KTITLE + BAR + 6;
    wrapC(hasPanel ? "Nearby" : "Apps", y, largeBoldFont);
    y += 32;
    if (hasPanel && !nprow) { wrapC(pempty, y + 10, stdFont); }
    for (i = 0; hasPanel && i < nprow; i++, y += 46) {
      char r[80];
      StrPrintF(r, "%s  %s", prow[i][1], prow[i][2]);
      if (prow[i][0][0]) button(B_PROW + i, r, 30, y, W - 60, 40, false); else wrapC(r, y + 10, stdFont);
    }
    for (i = 0; hasApps && i < narow; i++, y += 46) button(B_AROW + i, arow[i][1], 30, y, W - 60, 40, false);
    button(B_PBACK, "Back to the ride", 30, H - 58, W - 60, 44, true);
    drawBar();
    endDraw();
    return;
  }
  if (!StrCompare(mode_, "nav")) {
    Boolean mapped = false;
    if (*stale) { wrapC(stale, 80 + top, largeBoldFont); y = 130 + top; }
    else if (nrt) {   // the map fills the screen; the turn sits in the bar above it
      Coord ox = (W - 402) / 2, mt = KTITLE + top + 64, w;
      UInt16 j;
      mapped = true; mapTop = mt;
      for (j = 0; j < nst; j++) polyline(st[j], ox, mt, stMajor[j] ? 2 : 1, false);
      ink = false; for (j = 0; j < nrt; j++) polyline(rt[j], ox, mt, 9, true);
      ink = true; for (j = 0; j < nrt; j++) polyline(rt[j], ox, mt, 5, true);
      if (hasTurn) { kFill(ox + turnX - 12, mt + turnY - 12, 24, 24, false); kFrame(ox + turnX - 12, mt + turnY - 12, 24, 24, 4); }
      youMark(ox + youX, mt + youY);
      for (j = 0; j < npl; j++) {   // places on the way: kind and distance in a little box
        char lb[24];
        Coord bw, bx, by2 = mt + plY[j] - 11;
        StrPrintF(lb, "%s %s", kindShort(pl[j][0]), pl[j][1]);
        bw = kTextW(lb, stdFont) + 10;
        bx = ox + plX[j] - bw / 2;
        kFill(bx, by2, bw, 22, false); kFrame(bx, by2, bw, 22, 2);
        kText(lb, bx + 5, by2 + 3, stdFont, false);
        kAdd(B_PL + j, "", bx, by2, bw, 22);
      }
      for (j = 0; j < ndk; j++) {   // stations: the number is the free docks; 0 is an empty ring; the suggested one has a ring
        Coord cx = ox + dkX[j], cy = mt + dkY[j], r = 16;
        Boolean any = StrAToI(dkFree[j]) > 0;
        if (dkBest[j]) { disc(cx, cy, r + 8, true); disc(cx, cy, r + 5, false); }
        if (any) { disc(cx, cy, r + 3, false); disc(cx, cy, r, true); }
        else { disc(cx, cy, r + 3, true); disc(cx, cy, r, false); }
        { FontID old = FntSetFont(largeBoldFont); Coord tw = FntCharsWidth(dkFree[j], StrLen(dkFree[j]));
          kText(dkFree[j], cx - tw / 2, cy - 9, largeBoldFont, any);
          FntSetFont(old); }
        kAdd(B_DK + j, "", cx - r - 6, cy - r - 6, 2 * r + 12, 2 * r + 12);
      }
      { const char *lab = !StrCompare(lvl, "off") ? "No streets" : !StrCompare(lvl, "main") ? "Main streets" : "All streets";   // a tap here changes it
        Coord lw = kTextW(lab, stdFont);
        kFill(W - lw - 12, mt + 2, lw + 8, 16, false); kText(lab, W - lw - 8, mt + 2, stdFont, false); }
      kFill(0, KTITLE - 1, W, top + 63, false);       // the bar over the top of the map
      kFill(0, mt - 2, W, 2, true);
      kFill(0, mt + 186, W, H - mt - 186, false);   // and the foot
      if (StrCompare(icon, "roundabout") && StrCompare(icon, "finish")) { gs = 30; turnIcon(icon, 36, KTITLE + top + 4); gs = 100; }
      w = digits(dist, 0, 0, 34, false);
      digits(dist, 76, KTITLE + top + 2, 34, true);
      kText(unit, 76 + w + 6, KTITLE + top + 14, largeBoldFont, false);
      if (ninstr) {   // "Turn left onto" and the street on one line, cut to the room
        char ln[80];
        UInt16 n;
        StrNCopy(ln, instr[0], sizeof(ln) - 1); ln[sizeof(ln) - 1] = 0;
        if (ninstr > 1 && StrLen(ln) + StrLen(instr[1]) + 2 < sizeof(ln)) { StrCat(ln, " "); StrCat(ln, instr[1]); }
        n = StrLen(ln);
        while (n && kTextW(ln, stdFont) > W - 84) ln[--n] = 0;
        kText(ln, 76, KTITLE + top + 40, stdFont, false);
      }
      y = H - 118;   // the numbers above the music row
    }
    else {
      Coord w;
      if (top) gs = 72;   // the bar takes room: a smaller arrow
      turnIcon(icon, W / 2, KTITLE + top + 4);
      gs = 100;
      y = KTITLE + top + (top ? 122 : 168);
      w = digits(dist, 0, 0, 56, false) + 8 + kTextW(unit, largeBoldFont);
      digits(dist, (W - w) / 2, y, 56, true);
      kText(unit, (W - w) / 2 + w - kTextW(unit, largeBoldFont), y + 56 - 24, largeBoldFont, false);
      y += 64;
    }
    for (i = 0; !mapped && i < ninstr && i < 2; i++, y += 24) wrapC(instr[i], y, largeBoldFont);
    if (!mapped && *banner) { kFill(0, y, W, 26, true); kText(banner, (W - kTextW(banner, boldFont)) / 2, y + 3, boldFont, true); y += 28; }
    if (!mapped && *progress) { Coord w = (Coord)((Int32)(W - 24) * StrAToI(progress) / 100); kFrame(10, y + 4, W - 20, 10, 2); kFill(12, y + 6, w, 6, true); y += 18; }
    if (!mapped && nmk) {   // the big arrow without the map: places and stations as three badges
      Coord cw = (W - 12) / 3;
      for (i = 0; i < nmk; i++) {
        char lb[32];
        Coord bx = 6 + i * cw;
        const char *dir = dirMark(mk[i][3]);
        if (!StrCompare(mk[i][1], "dock")) StrPrintF(lb, "%s: %s %s", mk[i][5], mk[i][2], dir);
        else StrPrintF(lb, "%s %s %s", kindShort(mk[i][1]), mk[i][2], dir);
        kFill(bx, y, cw - 4, 32, false); kFrame(bx, y, cw - 4, 32, 2);
        { Coord len = StrLen(lb); while (len > 1 && kTextW(lb, boldFont) > cw - 14) lb[--len] = 0; }
        kText(lb, bx + 5, y + 7, boldFont, false);
        kAdd(B_MK + i, "", bx, y, cw - 4, 32);
      }
      y += 38;
    }
    if (mapped && hasDbest && !hasCall && !hasMsg) {   // the suggested station: name, free docks, and Go
      char lb[64];
      Coord len;
      kFrame(6, y, W - 12, 46, 2);
      StrNCopy(lb, dbest[1], sizeof(lb) - 1); lb[sizeof(lb) - 1] = 0;
      len = StrLen(lb); while (len > 1 && kTextW(lb, boldFont) > W - 12 - 110 - 20) lb[--len] = 0;
      kText(lb, 14, y + 4, boldFont, false);
      StrPrintF(lb, "%s free, %s from goal", dbest[2], dbest[3]);
      kText(lb, 14, y + 24, stdFont, false);
      button(B_DGO, "Go", W - 12 - 90, y + 4, 90, 38, true);
      y += 50;
      ncell = 0;   // the bar takes the place of the numbers
    }
    if (!mapped && npf >= 3 && y + 40 + 56 <= by - 4) {   // the climb ahead: the route's heights, a line where you are
      Coord pw = W - 20, ph = 30, j, x0 = 10;
      for (j = 0; j < npf; j++) {
        Coord x1 = x0 + (Coord)((Int32)pw * j / (npf - 1)), hh = 2 + (Coord)((Int32)(ph - 2) * pfH[j] / 100);
        Coord wd = (Coord)((Int32)pw / (npf - 1)) + 1;
        kFill(x1, y + 4 + ph - hh, wd, hh, j * 100 / (npf - 1) >= pfDone);   // black ahead, white behind
      }
      kFill(10, y + 4 + ph, pw, 2, true);
      kFill(x0 + (Coord)((Int32)pw * pfDone / 100) - 1, y, 3, ph + 8, true);
      y += ph + 12;
      if (hasClimb) { char cl[48]; StrPrintF(cl, "Climb %s, %s m up, %s%%", climbL, climbUp, climbGr); kText(cl, 10, y, boldFont, false); y += 20; }
    }
    for (i = 0; !(mapped && (hasCall || hasMsg)) && i < ncell; i++) {   // to go, arrive, street or speed
      Coord cw = W / ncell, x = i * cw;
      kText(cellL[i], x + 8, y + 2, stdFont, false);
      if (!StrCompare(cellA[i], "strava")) button(B_STRAVA, "Start", x + 6, y + 22, cw - 12, 26, false);
      else {
        FontID old = FntSetFont(largeBoldFont);
        UInt16 len = StrLen(cellV[i]);
        while (len && FntCharsWidth(cellV[i], len) > cw - 10) len--;
        WinDrawChars(cellV[i], len, x + 8, y + 20);
        FntSetFont(old);
      }
    }
    y += 48;
    for (i = 0; i < nnote && y + 20 < H - 70; i++, y += 20) wrapC(note[i], y, stdFont);
  } else if (pickOpen && hasPick) {
    Coord half = (W - 60) / 2;
    wrapC("Which bike?", 60, largeBoldFont);
    button(B_OWN, "My bike", 30, 100, half - 4, 44, !StrCompare(pick[0], "own"));
    button(B_SHARED, pick[1][0] == '1' ? "Shared" : "Shared (none)", 30 + half + 4, 100, half - 4, 44, !StrCompare(pick[0], "shared"));
    y = 160;
    if (!StrCompare(pick[0], "own"))
      for (i = 0; i < nptype; i++)
        button(B_TYPE + i, ptype[i][1], 30 + (i % 2) * (half + 4), y + (i / 2) * 52, half - 4, 44, ptype[i][2][0] == '1');
    if (!StrCompare(pick[0], "own")) y += 3 * 52 + 8;
    if (pick[1][0] == '1' && pick[2][0]) {
      char r[60];
      StrPrintF(r, "Remember for %s: %s", pick[2], pick[3][0] == '1' ? "on" : "off");
      button(B_REMEMBER, r, 30, y, W - 60, 40, pick[3][0] == '1');
      y += 52;
    }
    button(B_DONE, "Done", 30, y + 8, W - 60, 44, false);
  } else {
    // Saved places first, then the bike chip and its stations (one row each, one Walk).
    // Without places the screen explains itself; with places it just shows them.
    Boolean havePlaces = nplace > 0;
    wrapC(title, 60 + top, largeBoldFont);
    y = 96 + top;
    if (*rprob) { wrapC(rprob, y, boldFont); y += 22; }
    if (!havePlaces) for (i = 0; i < ndetail; i++, y += 22) wrapC(detail[i], y, stdFont);
    if (placesAll && havePlaces) {
      Coord half = (W - 60) / 2;
      y = 100 + top;
      for (i = 0; i < nplace && y + 46 < H - 90; i++) {
        button(B_PLACE + i, place[i], 30 + (i % 2) * (half + 4), y, half - 4, 38, false);
        if (i % 2) y += 46;
      }
      if (nplace % 2) y += 46;
      button(B_PLBACK, "Back", 30, y + 4, W - 60, 38, true);
    } else {
      UInt16 shown = nplace, room;
      Boolean more = false;
      Coord reserve = hasBike ? 50 + (nbnear > 2 ? 2 : nbnear) * 64 + (nbapp > 1 ? 40 : 0) + (*bikeNote ? 22 : 0) : 0;
      if (havePlaces) y = 100 + top;
      room = (H - 90 - reserve - y) / 46;
      if (room < 2) room = 2;
      if (shown > room) { shown = room; more = true; }
      for (i = 0; i < shown; i++, y += 46) {
        if (more && i == shown - 1) button(B_MORE, "More places >", 30, y, W - 60, 38, false);
        else button(B_PLACE + i, place[i], 30, y, W - 60, 38, false);
      }
      if (hasBike) {
        UInt16 ap = walkIdx < nbapp ? walkIdx : 0;
        button(B_BIKE, bikeChip, 30, y + 6, W - 60, 38, false);
        y += 52;
        if (*bikeNote) { wrapC(bikeNote, y, stdFont); y += 22; }
        for (i = 0; i < nbnear && i < 2; i++, y += 64) {
          Int16 len = StrLen(bnear[i][1]);
          FontID old = FntSetFont(stdFont);
          while (len && FntCharsWidth(bnear[i][1], len) > W - 60 - 118) len--;
          WinDrawChars(bnear[i][1], len, 30, y + 8);
          FntSetFont(old);
          if (nbapp) button(B_GO + i * MAXAPP + ap, "Walk", W - 30 - 110, y, 110, 40, true);
        }
        if (nbapp > 1 && nbnear) {
          char g[40];
          StrPrintF(g, "Walk with %s >", bapp[ap][1]);
          button(B_WALKAPP, g, 30, y, W - 60, 34, false);
        }
      }
    }
  }
  if (top) drawBar();
  // the bottom: a call or a message comes before the music
  if (hasCall) {
    wrapC(call[2], by - 52, largeBoldFont);
    wrapC(call[1], by - 26, stdFont);
    if (call[0][0] == '1') { button(B_DECLINE, "Decline", 8, by, W / 2 - 12, 34, false); button(B_ANSWER, "Answer", W / 2 + 4, by, W / 2 - 12, 34, true); }
    else button(B_DECLINE, "Hang up", 8, by, W - 16, 34, true);
  } else if (hasMsg) {
    wrapC(msg[1], by - 52, boldFont);
    wrapC(msg[2], by - 28, largeFont);
    button(B_DISMISS, "Dismiss", 8, by, W / 2 - 12, 34, false);
    if (msg[0][0] == '1') button(B_REPLY, "Reply", W / 2 + 4, by, W / 2 - 12, 34, true);
  } else {
    if (hasMedia) wrapC(media[3], by - 26, stdFont);
    if (hasMedia && hasQBtn) button(B_QBTN, "List", W - 8 - 70, by - 30, 70, 26, false);
    if (hasMedia && media[0][0] == '1') {
      const char *l[5] = { media[2][0] == '1' ? "-30s" : "|<<", media[1][0] == '1' ? "Pause" : "Play",
        media[2][0] == '1' ? "+30s" : ">>|", "Vol -", "Vol +" };
      static const UInt16 id[5] = { B_PREV, B_PLAY, B_NEXT, B_VOLDOWN, B_VOLUP };
      Coord w = (W - 16 - 4 * 6) / 5;
      for (i = 0; i < 5; i++) button(id[i], l[i], 8 + i * (w + 6), by, w, 34, false);
    } else if (StrCompare(mode_, "nav")) button(B_SETUP, "Setup", 8, by, 92, 34, false);
  }
  endDraw();
}

// e-ink: draw only when something worth a refresh changed. Three kinds of lines:
//  - the rest (turn, street, buttons, messages ...): drawn at once;
//  - the numbers that tick along (the distance, the progress, the cells): drawn when they moved a step (the distance
//    by 50, 20 or 10 m, the progress by 5 %) and at most every 5 seconds;
//  - the map (the dot, the route, the streets, the profile): it slides with every position, and it is the biggest part
//    of the screen, so it is redrawn at most every 12 seconds; between, the numbers are drawn over the map as it was.
#define NUMS_EVERY 5
#define MAP_EVERY 12
static char nrm[MAXL], calm[MAXL], geom[MAXL], shownNrm[MAXL], shownCalm[MAXL], shownGeom[MAXL];
static UInt32 drawnAt, geomAt;
static Boolean startsWith(const char *l, const char *const *k, UInt16 n) {
  UInt16 i;
  for (i = 0; i < n; i++) { const char *a = l, *b = k[i]; while (*b && *a == *b) { a++; b++; } if (!*b) return true; }
  return false;
}
static const char *const mapKeys[] = { "you|", "turn|", "rt|", "st|", "mark|", "climb|", "prof|", "dk|", "pl|", "dbest|" };
static const char *const numKeys[] = { "dist|", "progress|", "cell|" };
static void normalize(void) {   // nrm: the numbers (in steps) and the rest; calm: only the rest; geom: the map lines
  char *o = nrm, *c = calm, *g = geom;
  const char *p = raw;
  while (*p) {
    const char *e = p;
    UInt16 n;
    while (*e && *e != '\n') e++;
    if (*e) e++;
    n = e - p;
    if (startsWith(p, mapKeys, sizeof(mapKeys) / sizeof(mapKeys[0]))) { MemMove(g, p, n); g += n; p = e; continue; }
    if (!StrNCompare(p, "dist|", 5) && n < 40) {   // dist|350|m
      char *q; Int32 v = StrAToI(p + 5);
      for (q = (char *)p + 5; q < e && *q != '|'; q++) ;
      if (q < e && !StrNCompare(q + 1, "m\n", 2)) { Int32 st = v >= 300 ? 50 : v >= 100 ? 20 : 10; StrPrintF(o, "dist|%ld|m\n", (v + st / 2) / st * st); o += StrLen(o); p = e; continue; }
    }
    if (!StrNCompare(p, "progress|", 9) && n < 24) { StrPrintF(o, "progress|%ld\n", StrAToI(p + 9) / 5 * 5); o += StrLen(o); p = e; continue; }
    MemMove(o, p, n); o += n;
    if (!startsWith(p, numKeys, sizeof(numKeys) / sizeof(numKeys[0]))) { MemMove(c, p, n); c += n; }
    p = e;
  }
  *o = 0; *c = 0; *g = 0;
}
static void refresh(Boolean always) {
  static UInt32 minute;
  UInt32 m = TimGetSeconds() / 60, now = TimGetSeconds();
  Boolean none, freshGeom = true;
  readFile(BASE "/model", raw, MAXL);
  none = !raw[0] && now - started > 15;
  normalize();
  if (!always && m == minute && none == noHelper) {
    if (!StrCompare(raw, shown)) return;
    if (!StrCompare(calm, shownCalm)) {   // only the numbers and the map moved
      Boolean numsMoved = StrCompare(nrm, shownNrm) != 0, mapMoved = StrCompare(geom, shownGeom) != 0;
      Boolean numsDue = numsMoved && now - drawnAt >= NUMS_EVERY, mapDue = mapMoved && now - geomAt >= MAP_EVERY && now - drawnAt >= NUMS_EVERY;
      if (!numsDue && !mapDue) return;
      freshGeom = mapDue;
    }
  }
  noHelper = none;
  minute = m;
  drawnAt = now;
  MemMove(shown, raw, MAXL);
  MemMove(shownNrm, nrm, MAXL);
  MemMove(shownCalm, calm, MAXL);
  if (freshGeom) { MemMove(shownGeom, geom, MAXL); geomAt = now; }
  // what is drawn: the lines of the model, with the map lines as they were drawn last unless the map is due
  { char *o = use; const char *p = raw;
    while (*p) {
      const char *e = p;
      while (*e && *e != '\n') e++;
      if (*e) e++;
      if (!startsWith(p, mapKeys, sizeof(mapKeys) / sizeof(mapKeys[0]))) { MemMove(o, p, e - p); o += e - p; }
      p = e;
    }
    { UInt16 n = StrLen(shownGeom); MemMove(o, shownGeom, n); o += n; }
    *o = 0; }
  parse();
  draw();
}

static Boolean askText(const char *label, char *out, UInt16 max, const char *was) {
  UInt16 prev = WinSetCoordinateSystem(kCoordinatesStandard), area = PINGetInputAreaState(), r;
  FormType *frm = FrmInitForm(TextForm);
  FieldType *fld = FrmGetObjectPtr(frm, FrmGetObjectIndex(frm, TextField));
  MemHandle h = MemHandleNew(max);
  { char *p = MemHandleLock(h); StrNCopy(p, was, max - 1); p[max - 1] = 0; MemHandleUnlock(h); }
  FldSetTextHandle(fld, h);
  FrmCopyLabel(frm, TextLabel, label);
  FrmSetFocus(frm, FrmGetObjectIndex(frm, TextField));
  r = FrmDoDialog(frm);
  out[0] = 0;
  if (r == TextOK) { const char *s = FldGetTextPtr(fld); StrNCopy(out, s ? s : "", max - 1); out[max - 1] = 0; }
  FrmDeleteForm(frm);
  WinSetCoordinateSystem(prev);
  PINSetInputAreaState(area);
  return r == TextOK;
}
static void setup(void) {   // PALM/Ride/config: address, pairing code
  char cfg[96], host[42], code[12], *nl;
  readFile(BASE "/config", cfg, sizeof(cfg));
  host[0] = code[0] = 0;
  if ((nl = StrChr(cfg, '\n')) != NULL) {
    *nl = 0;
    StrNCopy(host, cfg, sizeof(host) - 1); host[sizeof(host) - 1] = 0;
    StrNCopy(code, nl + 1, sizeof(code) - 1); code[sizeof(code) - 1] = 0;
    if ((nl = StrChr(code, '\n')) != NULL) *nl = 0;
  }
  { char newCode[12], newHost[42];
    if (!askText("Pairing code (in Velin):", newCode, sizeof(newCode), code)) return;
    if (!askText("Phone address (empty: hotspot):", newHost, sizeof(newHost), host)) return;
    StrPrintF(cfg, "%s\n%s\n", newHost, newCode); }
  kWriteFile(BASE, BASE "/config", cfg, StrLen(cfg));
}

static void tap(Coord x, Coord y) {
  static const char *cmd[] = { "", "media/toggle", "media/prev", "media/next", "media/voldown", "media/volup",
    "call/answer", "call/decline", "message/reply", "message/dismiss" };
  KButton *k = kHit(x, y);
  char s[64];
  if (!k) {   // the map itself: all streets, main streets, none
    if (mapTop && y >= mapTop && y < mapTop + 186) {
      const char *next = !StrCompare(lvl, "all") ? "main\n" : !StrCompare(lvl, "main") ? "off\n" : "all\n";
      kWriteFile(BASE, BASE "/streets", next, StrLen(next));
    }
    return;
  }
  if (k->id == B_QBTN) { request("ui/queue"); }
  else if (k->id >= B_QROW && k->id < B_QROW + MAXQ) { if (k->id - B_QROW < nqrow) { StrPrintF(s, "media/queue/%s", qrow[k->id - B_QROW][0]); request(s); } }
  else if (k->id == B_SNIGHT) { night = night == 'a' ? 'n' : night == 'n' ? 'o' : 'a'; { char c[2]; c[0] = night; c[1] = '\n'; kWriteFile(BASE, BASE "/night", c, 2); } refresh(true); }
  else if (k->id == B_SSTREETS) {
    char sv[8]; const char *next;
    readFile(BASE "/streets", sv, sizeof(sv));
    next = sv[0] == 'a' ? "main\n" : sv[0] == 'm' ? "off\n" : "all\n";
    kWriteFile(BASE, BASE "/streets", next, StrLen(next)); refresh(true);
  }
  else if (k->id == B_SPAIR) { setup(); refresh(true); }
  else if (k->id == B_SBACK) { settingsOpen = false; refresh(true); }
  else if (k->id == B_DGO) { if (hasDbest) { StrPrintF(s, "dock/%s", dbest[0]); request(s); } }
  else if (k->id >= B_DK && k->id < B_DK + MAXDK) { if (k->id - B_DK < ndk) { StrPrintF(s, "ui/dockask/%s", dkId[k->id - B_DK]); request(s); } }
  else if (k->id >= B_MK && k->id < B_MK + MAXMK) {
    UInt16 n = k->id - B_MK;
    if (n < nmk && mk[n][4][0]) { StrPrintF(s, !StrCompare(mk[n][1], "dock") ? "ui/dockask/%s" : "ui/ask/%s", mk[n][4]); request(s); }
  }
  else if (k->id >= B_PL && k->id < B_PL + MAXMK) { if (k->id - B_PL < npl) { StrPrintF(s, "ui/ask/%s", pl[k->id - B_PL][2]); request(s); } }
  else if (k->id >= B_AROW) { if (k->id - B_AROW < narow) { StrPrintF(s, "app/%s", arow[k->id - B_AROW][0]); request(s); } }
  else if (k->id >= B_PROW) { if (k->id - B_PROW < nprow) { StrPrintF(s, "ui/ask/%s", prow[k->id - B_PROW][0]); request(s); } }
  else if (k->id >= B_GO) {
    UInt16 n = k->id - B_GO, st = n / MAXAPP, ap = n % MAXAPP;
    if (st < nbnear && ap < nbapp) { StrPrintF(s, "bike/go/%s/%s", bnear[st][0], bapp[ap][0]); request(s); }
  } else if (k->id >= B_TYPE) {
    if (k->id - B_TYPE < nptype) { StrPrintF(s, "bike/type/%s", ptype[k->id - B_TYPE][0]); request(s); }
  } else if (k->id == B_MORE) { placesAll = true; refresh(true); }
  else if (k->id == B_PLBACK) { placesAll = false; refresh(true); }
  else if (k->id == B_WALKAPP) { if (nbapp) walkIdx = (walkIdx + 1) % nbapp; refresh(true); }
  else if (k->id == B_BIKE) { pickOpen = true; refresh(true); }
  else if (k->id == B_DONE) { pickOpen = false; refresh(true); }
  else if (k->id == B_OWN) request("bike/kind/own");
  else if (k->id == B_SHARED) request("bike/kind/shared");
  else if (k->id == B_REMEMBER) request(pick[3][0] == '1' ? "bike/remember/off" : "bike/remember/on");
  else if (k->id >= B_PLACE) { StrPrintF(s, "route/%u", k->id - B_PLACE); request(s); }
  else if ((k->id == B_PREV || k->id == B_NEXT) && media[2][0] == '1') request(k->id == B_PREV ? "media/back30" : "media/fwd30");
  else if (k->id <= B_DISMISS) request(cmd[k->id]);
  else if (k->id == B_YES) request(confirm[0]);
  else if (k->id == B_NO) { if (!StrNCompare(confirm[0], "place/", 6)) { StrPrintF(s, "skip/%s", confirm[0] + 6); request(s); } }
  else if (k->id == B_STRAVA) request("strava");
  else if (k->id == B_SOS) request("sos/start");
  else if (k->id == B_VOICE) request("assistant");
  else if (k->id == B_PIN) request("ui/places");
  else if (k->id == B_APPS) request("ui/apps");
  else if (k->id == B_PBACK) request(hasPanel ? "ui/places" : "ui/apps");
  else if (k->id == B_GEAR) { settingsOpen = true; refresh(true); }
  else if (k->id == B_SOSCANCEL) request("sos/cancel");
  else if (k->id == B_SOSNOW) request("sos/now");
  else if (k->id == B_SOSSTOP) { stopAsk = true; refresh(true); }
  else if (k->id == B_STOPYES) { stopAsk = false; request("sos/stop"); }
  else if (k->id == B_STOPNO) { stopAsk = false; refresh(true); }
  else if (k->id == B_SOSDIAL) request("sos/dial");
  else if (k->id == B_SOSRETRY) request("sos/start");
  else if (k->id == B_SOSCLOSE) request("sos/stop");
  else if (k->id == B_SETUP) { settingsOpen = true; refresh(true); }
}

static Boolean handler(EventType *e) {
  if (e->eType == frmOpenEvent || e->eType == winDisplayChangedEvent || e->eType == frmUpdateEvent) { refresh(true); return true; }
  if (e->eType == penDownEvent && e->screenY < H) { tap(e->screenX, e->screenY); return true; }
  return false;
}

UInt32 PilotMain(UInt16 cmd, MemPtr cmdPBP, UInt16 launchFlags) {
  EventType e;
  UInt16 err;
  UInt32 it = vfsIteratorStart;
  if (cmd != sysAppLaunchCmdNormalLaunch) return 0;
  if (VFSVolumeEnumerate(&vol, &it) != errNone) return 0;
  raw[0] = shown[0] = shownNrm[0] = shownCalm[0] = shownGeom[0] = 0;
  started = TimGetSeconds();
  noHelper = false;
  VFSFileDelete(vol, BASE "/request");
  { char nv[4]; readFile(BASE "/night", nv, sizeof(nv)); if (nv[0] == 'n' || nv[0] == 'o') night = nv[0]; }
  kWriteFile(BASE, BASE "/active", "1\n", 2);
  FrmGotoForm(MainForm);
  do {
    kGetEvent(&e, SysTicksPerSecond());
    if (e.eType == nilEvent) { if (!kMenuOpen()) refresh(false); continue; }
    if (kMenuOpen()) { if (SysHandleEvent(&e) || kMenu(&e)) continue; }
    else {
      if (SysHandleEvent(&e)) continue;
      if (e.eType == menuEvent) {
        if (e.data.menu.itemID == aboutCmd) kAlert(AboutAlert); else if (e.data.menu.itemID == setupCmd) setup();
        refresh(true);
        continue;
      }
      if (MenuHandleEvent(NULL, &e, &err)) continue;
    }
    if (e.eType == frmLoadEvent) {
      FormType *frm = FrmInitForm(e.data.frmLoad.formID);
      FrmSetActiveForm(frm);
      FrmSetEventHandler(frm, handler);
      continue;
    }
    FrmDispatchEvent(&e);
  } while (e.eType != appStopEvent);
  VFSFileDelete(vol, BASE "/active");
  FrmCloseAllForms();
  return 0;
}
