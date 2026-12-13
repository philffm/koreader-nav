# RideLink design system

One set of tokens for what the e-reader and the Android app look like, so that a new screen, a new colour scheme or a new device (Kobo, ESP32, a colour reader) changes values and not code.

`tokens.json` is the source of truth. This page explains it.

> **Status:** the tokens describe what is built today (read from `ridescreen.lua` and `MainActivity.java`). No code reads `tokens.json` yet; the migration table at the end shows where the code differs from the scale. Colour schemes other than `mono` are proposals.

## Three tiers

| Tier | What it is | Example | Who may use it |
|---|---|---|---|
| **Primitive** | A raw value with no meaning | `color.black`, `type.md` | Only semantic tokens |
| **Semantic** | A role, mapped per colour scheme | `surface.inverse`, `content.default` | Components |
| **Component** | A part of the screen, built from roles and sizes | `instruction-card.background` → `surface.inverse` | Screens |

A screen never names a colour. It names a role (`content.inverse`), and the colour scheme decides what that looks like.

## Colour schemes

**The default is black on white (`mono`).** Most e-ink readers show nothing else, and the design has to work in it first: roles are told apart by shape and weight (filled card, outlined pill, bold type), never by hue.

| Role | `mono` | `mono-night` | `color` | `app` |
|---|---|---|---|---|
| `surface.default` | `#FFFFFF` | `#000000` | `#FFFFFF` | `#FFFFFF` |
| `surface.inverse` | `#000000` | `#FFFFFF` | `#000000` | `#006A60` |
| `content.default` | `#000000` | `#FFFFFF` | `#000000` | `#000000` |
| `content.inverse` | `#FFFFFF` | `#000000` | `#FFFFFF` | `#FFFFFF` |
| `border.default` | `#000000` | `#FFFFFF` | `#000000` | `#3F4946` |
| `accent` | `#000000` | `#FFFFFF` | `#1F4E9E` | `#006A60` |
| `attention` | `#000000` | `#FFFFFF` | `#B3261E` | `#B3261E` |
| `positive` | `#000000` | `#FFFFFF` | `#2E7D32` | `#006A60` |
| `route` | `#000000` | `#FFFFFF` | `#1F4E9E` | `#006A60` |

- **`mono`**: the default.
- **`mono-night`**: KOReader's night mode with the front light. The screen is inverted, so surface and content swap.
- **`color`** *(proposal)*: for colour e-ink (Kaleido, Gallery). Text and surfaces stay black and white. Colour only carries meaning: the route line, a warning, "on time". Colour e-ink is low in saturation and slower to refresh, so use it sparingly and never as the only signal.
- **`app`**: the Android companion app, a normal screen.

**Rule:** meaning must survive in `mono`. If something is only readable because it is blue, it is not finished.

### Adding a scheme
1. Add an entry under `semantic.schemes` with a value for every role in `semantic.roles`.
2. Add any new raw colours under `primitive.color`.
3. Check the pairs below for contrast on the real device, not on a monitor.
4. Show it in the design board before it goes into the plugin.

Pairs that must stay readable: `content.default` on `surface.default`, `content.inverse` on `surface.inverse`, `border.default` on `surface.default`, and `route` on `surface.default`.

## Sizes

Sizes are **fractions of the screen's short side**, so the screen looks the same in both orientations and on any resolution. `line` is `max(2 px, 0.005 × short)`.

The pixel column is for a Kindle with a short side of 1072 px.

| Token | Fraction | px at 1072 |
|---|---|---|
| `type.2xs` | 0.028 | 30 |
| `type.xs` | 0.034 | 36 |
| `type.sm` | 0.038 | 41 |
| `type.md` | 0.045 | 48 |
| `type.lg` | 0.055 | 59 |
| `type.xl` | 0.065 | 70 |
| `type.2xl` | 0.09 | 96 |
| `type.display` | 0.12 | 129 |
| `space.hair` | 0.005 | 5 |
| `space.1` | 0.015 | 16 |
| `space.2` | 0.03 | 32 |
| `space.3` | 0.04 | 43 |
| `space.4` | 0.06 | 64 |
| `size.header` | 0.09 | 96 |
| `size.control` | 0.115 | 123 |
| `size.row` | 0.15 | 161 |
| `size.button` | 0.14 | 150 |
| `size.route-big` | 0.026 | 28 |
| `size.route-small` | 0.018 | 19 |

Radii: `sm` 0, `md` 0.05, `lg` 0.06 of the short side, `pill` half the shorter side of the box. Strokes: `hair` = 1 line, `bold` = 2 lines.

## Components

| Component | Background | Foreground | Notes |
|---|---|---|---|
| `header` | `surface.default` | `content.default` | Height `size.header`. Status pill inverted. |
| `icon-button` | – | `content.default` | Square `size.control`: the minimum touch target. |
| `instruction-card` | `surface.inverse` | `content.inverse` | Distance in `type.display`, street in `type.lg`. Always on top. |
| `stats-card` | `surface.default` | `content.default` | Outlined, `stroke.hair`. Value `type.2xl`, label `type.xs`. |
| `media-bar` | – | – | Pill, `size.row` high. |
| `button.primary` | `surface.inverse` | `content.inverse` | Pill, `size.button` high, label `type.lg`. |
| `button.secondary` | `surface.default` | `content.default` | Same, outlined with `stroke.bold`. |
| `place-chip` | `surface.default` | `content.default` | Outlined pill with icon and distance. |
| `route-line` | – | `route` | Width `size.route-big` (map) or `size.route-small` (inside the arrow view). |
| `rider` | – | `content.default` | Little bike on the progress line. |
| `confirm-card` | `surface.inverse` | `content.inverse` | "Ride there?" with two buttons. |
| `rain-note` | – | `attention` | Only colour in a colour scheme; in `mono` it stays black. |

Screenshots of every screen are in `docs/screenshots`.

## E-ink rules (from what the screens already do)

- No grey text. Lighter emphasis is white on a black pill (`low`), or a regular instead of a bold face.
- Lines are at least 2 px. Hairlines disappear on e-ink.
- Touch targets are at least `size.control` (about 123 px on a Kindle), because the rider wears gloves.
- Only the changed screen is redrawn; a full flash every 20 redraws clears ghosting.
- Never rely on colour alone, and do not animate.

## Migration: where the code differs from the scale

The code uses 18 different text sizes. The scale has 8. Nothing was changed; this is where the code would snap to.

| In the code | → Token |
|---|---|
| 0.028 | `type.2xs` |
| 0.03 | `type.2xs` |
| 0.033, 0.034, 0.035, 0.036 | `type.xs` |
| 0.038, 0.04 | `type.sm` |
| 0.042, 0.045 | `type.md` |
| 0.05, 0.052, 0.055 | `type.lg` |
| 0.065, 0.07 | `type.xl` |
| 0.08, 0.09 | `type.2xl` |
| 0.12 | `type.display` |

Spacing in the code also uses one-off fractions (0.02, 0.025, 0.035, 0.05, 0.065, 0.1 …). They would snap to `space.1`–`space.4`.

Next steps, in this order: a small `tokens.lua` the plugin reads, then the scheme setting in the menu (shown in the design board first), then the Android app.
