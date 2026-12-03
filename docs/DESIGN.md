# The design system

This app's UI is hand-set: flat surfaces, hairline dividers, one accent, monospace where machines speak. The goal is that it reads like a network tool built by someone who uses terminal apps daily — not like a generated dashboard.

## Principles

1. **Tool, not toy.** Every screen leads with state the user can act on. No marketing surfaces, no empty-state illustrations, no "Welcome to…" copy.
2. **One accent.** Amber (`#E2B341` dark / `#9A6D00` light) marks interactive elements. Green means exactly one thing: *connected*. Red means error. Nothing else gets color.
3. **Flat + hairlines.** One panel level (`FlatPanel`: surface fill + 1px hairline border, radius 12). No shadows on lists, no nested cards, no gradients anywhere, blur/glass never.
4. **Monospace where machines speak.** Addresses, ports, latencies, uptime, traffic counters, logs, config JSON — `monoStyle()` from `theme.dart`. Human language (node names, section labels) stays in the default font.
5. **Sentence case, always.** Labels say "Add subscription", not "Add Subscription 🚀". No emoji in UI copy. No exclamation marks.
6. **Dark-first, light-equal.** Dark is the default; the light theme is tuned to the same contrast ratios, not an afterthought inversion.
7. **Real density.** Node rows are 64 px (`itemExtent`), show name + address:port + latency + protocol badge. A 5,665-node list is a first-class citizen, not an edge case (virtualized ListView, throttled updates, 32-way latency pool).

## Tokens (`theme.dart`)

| Token | Dark | Light |
| --- | --- | --- |
| background | `#0F1215` | `#F6F5F2` |
| surface (panels) | `#151A1E` | `#FFFFFF` |
| elevated (chips/menus) | `#1C2227` | `#EFF0EC` |
| hairline | `#262D33` | `#E4E2DC` |
| text / muted | `#E8EAED` / `#8D979F` | `#212529` / `#6C757D` |
| accent | `#E2B341` | `#9A6D00` |
| ok / error | `#4EC98B` / `#E5645A` | `#1E7B4F` / `#B3261E` |

Spacing: 8 px base (4/8/12/16/20/24). Radii: 6 (badges), 10 (inputs/buttons), 12 (panels), 14 (dialogs). Latency bands: ≤200 ms ok, ≤600 ms accent, above → error, dead → error, untested → hairline.

A browser-rendered preview of the direction lives at [`design/mockup.html`](../design/mockup.html) — same tokens, three frames (Home, Nodes, Settings).

## The anti-"AI-generated" checklist

Before any PR that touches UI, verify every line:

- [ ] No purple/blue gradients. No gradient text. No glow.
- [ ] No glassmorphism, no frosted blur, no neon shadows.
- [ ] No emoji anywhere in UI copy (buttons, empty states, logs).
- [ ] No centered hero sections inside app screens.
- [ ] No rounded-24px "friendly" mega-radius on lists and buttons.
- [ ] No default Material blue / seed-color-derived palettes.
- [ ] No stacked chips that duplicate information already on the row.
- [ ] No placeholder stats ("Lorem", 0.0 MB). Show real state, or dash (`—`).
- [ ] No icons-without-labels on primary actions; no tooltips doing a label's job.
- [ ] Numbers are tabular/mono and right-aligned; nothing jumps when a value ticks.

## Typography

Default platform font (Roboto/SF/Segoe) — bundling custom display fonts is the fastest way to look generated. The only required addition is a monospace (bundle `RobotoMono` via the commented block in `pubspec.yaml`; `Menlo`/`DejaVu Sans Mono`/`monospace` fallbacks keep dev builds readable).

Type scale: 20/16 section titles · 15 list titles · 14 body · 12.5 secondary · 11.5 mono small · 11 uppercase section labels (letter-spacing 0.8).
