# Architecture overview

One page. Big picture map of what the portfolio is and how the pieces fit
together. Read this **before** the deeper architecture docs — those answer
_why_, this answers _what_.

## The 30-second model

```mermaid
flowchart LR
    visitor["Visitor"] --> astro["Astro 5 site<br/>(static, GH Pages)"]
    astro --> islands["React 19 islands<br/>(per-demo)"]
    astro --> registry[("demo-services.json<br/>(SSOT)")]
    registry --> browserProjection["demo-services.ts<br/>(validated browser projection)"]
    registry --> nodeProjection["demo-registry.mjs<br/>(validated Node projection)"]
    browserProjection --> islands
    browserProjection --> live["live-app-embed.ts<br/>(resolve + probe)"]
    nodeProjection --> orchestrator["dev-all-demos.sh<br/>(local only)"]
    nodeProjection --> scripts["Make / gallery / log relay"]
    orchestrator --> docker["Docker backends<br/>(sibling repos)"]
    live -. "iframe" .-> docker
    live -. "iframe, only after Start" .-> hosted["Hosted demo service<br/>(sleeps until started)"]
    astro --> sentry["Sentry<br/>(errors, replay, traces)"]
    docker --> sentry
    hosted --> sentry
```

**Read it as:** the static Astro site is the surface area. Each demo card
links to a page that hydrates a React island; the island either renders a
browser-only mock, iframes a Docker backend running on `localhost:<port>`, or,
on a public page, offers to wake a hosted copy of that backend.
The whole thing is observable through one Sentry org.

---

## What lives where

```text
PersonalPortfolio/
├── CONTEXT.md              Domain glossary for demo runtime boundaries
├── src/
│   ├── pages/                Astro routes
│   │   ├── index.astro         # Homepage (the section list)
│   │   ├── 404.astro / 500.astro
│   │   ├── [lang]/             # Localized routes (/es/…, /ca/…)
│   │   └── demos/<slug>.astro  # One per demo
│   ├── components/           Astro layout + Swiss-design sections
│   │   └── demos/              React islands (one per demo)
│   ├── data/                 Source of truth + validated browser projections
│   │   ├── demo-services.json  ← orchestrator, ports, backends
│   │   ├── demo-registry-contract.mjs ← shared browser/Node validation
│   │   ├── demos.json          ← homepage cards (+ .es / .ca parity)
│   │   ├── experience.json, education.json, ...
│   ├── i18n/                 Translation infrastructure
│   │   ├── ui.ts               # Pattern A — flat key/value
│   │   └── demos/              # Pattern C — per-feature TS modules
│   ├── lib/                  Shared utilities
│   │   ├── debug.ts            # Custom event bus
│   │   ├── debug-lifecycle.ts  # Idempotent adapter activation/teardown
│   │   ├── debug-bootstrap.ts  # Dynamic adapter composition
│   │   ├── debug-event.mjs     # Shared ingress normalization
│   │   ├── debug-sentry.ts     # Bus → Sentry forwarder
│   │   ├── demo-page.ts        # Shared localized route context
│   │   ├── demo-dispatch.ts    # Typed localized demo lookup
│   │   ├── filtered-collection.ts # Filter/grid DOM protocol
│   │   ├── live-app-fallback.ts # Live status → fallback visibility
│   │   ├── live-app-embed.ts   # Registry resolution + bounded probe
│   │   ├── analytics-consent.ts # Consent-first GA4; the only module that names Google
│   │   ├── analytics-consent-ui.ts # Consent panel behaviour (DOM binder)
│   │   ├── visit-counter.ts    # Cookieless GoatCounter beacon; the only module that names the counting service
│   │   └── ...                 # Per-demo algorithms (wpgma, etc.)
│   ├── config/
│   │   ├── analytics.ts        # GA4 measurement ID from PUBLIC_GA_ID (null = analytics off)
│   │   ├── visit-counter.ts    # GoatCounter site code from PUBLIC_GOATCOUNTER_CODE (null = counter off)
│   │   ├── section-ids.ts      # Section order SSOT (homepage + nav)
│   │   ├── sections.ts         # ↑ + Astro component bindings
│   │   └── site.ts             # Identity (name, URL, socials)
│   └── styles/               Global CSS + theme token blocks
├── e2e/                      Playwright specs (11 test projects)
├── scripts/                  Validated Node projections, orchestration, relay
├── public/                   Static assets (images, PDFs, mock data)
└── docs/
    ├── guides/                 # everyday-tasks, adding-a-demo, i18n, testing, analytics-and-privacy
    └── architecture/           # this file, decisions, debugging-architecture, observability
```

---

## Three sources of truth

The codebase is built around three SSOTs. Editing one of these is a
documented "everyday task"; editing things derived from them isn't.

| File                                                              | Drives                                                                                                                                                                                                                                                                                                                                               |
| ----------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [src/data/demo-services.json](../../src/data/demo-services.json)  | Validated browser projection, Node projection, orchestration, log relay, `LiveAppEmbed.tsx`'s iframe URLs and optional hosted live app (URL + off switch), Makefile `DEMO_PORTS`, Sentry traced-port list, and `live-demos.spec.ts`. Adding a backend means editing this and following the [adding-a-demo.md](../guides/adding-a-demo.md) checklist. |
| [src/data/demos.json](../../src/data/demos.json) (+ `.es`, `.ca`) | Homepage demo grid. Card title, description, accent colors, icon, github link. Schema is enforced by [demo-schema.ts](../../src/i18n/demo-schema.ts) (Zod).                                                                                                                                                                                          |
| [src/config/section-ids.ts](../../src/config/section-ids.ts)      | Homepage section order, navbar anchor order, scroll-spy targets. Numbered prefixes (`01`, `02`, …) auto-derived from `numbered: true` flags.                                                                                                                                                                                                         |

The [demo-registry.test.ts](../../src/__tests__/demo-registry.test.ts) and
[structural.test.ts](../../src/__tests__/structural.test.ts) suites police
consistency between these and everything that derives from them.

The registry contract also exposes pure canonical projections for orchestrated
service rows and all backend ports. Browser and Node adapters consume those
projections independently, then preserve their runtime-specific nullability and
process-facing representation.

---

## How a request flows

### Static homepage

1. `astro build` produces `dist/` — pure HTML/CSS/JS, no server.
2. GitHub Pages serves it. No Node runtime in production.
3. The locale prefix in the URL (`/`, `/es/`, `/ca/`) selects which
   translation table renders — see [i18n.md](../guides/i18n.md).

### Demo with a browser-only island

1. Visitor lands on `/demos/<slug>/`.
2. The Astro page imports the React component with `client:visible` (Astro
   only ships JS when the component scrolls into view).
3. The island runs in the browser. Pure JS, no backend.

### Demo with a live backend

1. Locally, `make dev-bare` asks the validated Node registry projection for
   service rows and starts each listed Docker compose service on its declared
   port.
2. The demo page renders `<LiveAppEmbed slug="…" />`, which resolves and
   probes the iframe URL through [live-app-embed.ts](../../src/lib/live-app-embed.ts).
3. The iframe loads `http://localhost:<port>/`. On GitHub Pages it falls
   back to `<MockBanner />` because there's no backend to embed.
4. The iframe app voluntarily emits debug events via
   [debug-iframe-emitter.ts](../../src/lib/debug-iframe-emitter.ts)
   (postMessage); the parent forwards them onto the central debug bus.

`LiveAppFallbackRegion.astro` owns the relationship between the embed and the
route-specific fallback. `LiveAppEmbed.tsx` dispatches `checking`, `online`,
or `offline` (local probe) and `idle`, `waking`, or `unavailable` (hosted) from
its own status root; the region hides the fallback only for `online`. The route
still owns the fallback's actual mock or local demo markup.

### Demo with a hosted live app

A demo whose registry entry has a `backend.hosted` block (`url` + `enabled`) can
reach a public copy of its backend, which is what a visitor to the deployed site
sees instead of the "run it locally" panel.

1. On hydration, `LiveAppEmbed.tsx` asks `resolveLiveAppHosting` whether this
   page is hosted. The rule is runtime and by hostname: a loopback page host
   (`localhost`, `127.0.0.1`, `::1`) keeps the local probe exactly as before;
   any other host, with no explicit `url` override, takes the hosted path.
   Deciding at runtime keeps one production build serving both the owner's
   local setup and the public site.
2. A switched-off or unprovisioned hosted live app (`enabled: false`) shows
   the unavailable panel with no action. Otherwise the panel offers **Start live
   app** and **nothing is requested yet**: the hosted service is asleep by
   design (a free host spins down when idle), and nothing pings it.
3. On Start, `startHostedWake` polls the service's `/health` every 3 s for up to
   120 s with a simple CORS request (no custom headers, no credentials), and
   reports `waking`. The first 2xx answer reports `online` and the same region
   swaps the panel for the iframe; the deadline reports `unavailable` with a
   retry.
4. Throughout, the route's fallback demo stays visible, and one persistent
   `role="status"` region announces the wake, its result and a timeout.

The hosted origin is deliberately **not** in `listAllowedIframeOrigins()`, whose
origins get an `X-Session-Id` header from the debug network tap (and are trusted
as debug message sources), nor in Sentry's trace-propagation targets, which add
`sentry-trace` and `baggage`. A custom request header would turn the `/health`
poll into a preflighted request against a service that is still starting.
`demo-services.test.ts` pins this.

### Filtered collections

The demos and certifications grids share one runtime protocol in
[`filtered-collection.ts`](../../src/lib/filtered-collection.ts). It discovers
declarative roots, finds controls by `data-filter-value`, resolves the grid
through the existing `aria-controls` relationship, and finds the live announcer
by `aria-live`. It owns filtering, responsive page limits, hidden state,
`aria-expanded`, and animation cancellation. The Astro callers provide semantic
root metadata and markup without repeating imperative ID/config wiring or
leaking implementation marker attributes.

---

## The debug bus and lifecycle

A single producer surface
([src/lib/debug.ts](../../src/lib/debug.ts)) every component logs into.
Consumers subscribe independently:

```text
                ┌─ DebugOverlay.tsx (in-page)
                ├─ console mirror (dev only)
debug(ns).info ─┼─ debug-sentry.ts → Sentry SDK
                └─ debug-network.ts (X-Session-Id forwarder)
```

`DebugOverlay.tsx` owns one `DebugLifecycle`. The lifecycle makes network,
iframe, Sentry, and Docker subscriptions idempotent and generation-aware,
including the case where an asynchronous Sentry import resolves after debug
mode was disabled. Docker relay parsing and rate limiting live in a focused
internal log processor; transport and visibility remain behind the same
lifecycle-facing adapter.

`debug-bootstrap.ts` is the composition boundary for the dynamically imported
adapters, so the overlay only controls the lifecycle. Iframe envelopes and
Docker/relay lines enter through the shared `debug-event.mjs` normalizer. The
normalizer supplies canonical levels, namespaces, messages, arguments, and
timestamps; origin allowlisting remains in the iframe adapter and rate
limiting remains in the backend adapter.

Iframe and backend ingress use narrow helpers from `debug-event.mjs`; the Node
relay line adapter shares the backend helper, while iframe origin checks and
backend rate limiting stay in their owning adapters. Live status dispatch uses
the same explicit event contract across the React island and Astro region.

Backend events arrive at the same Sentry org tagged with `service:<slug>`
and the same `session_id` as the browser session, so a Sentry filter
`session_id:<uuid>` reconstructs the full cross-stack trace.

Deep dive: [debugging-architecture.md](./debugging-architecture.md).

---

## i18n model

Three locales — `en` (default), `es`, `ca`. Three patterns coexist, each
the right tool for one kind of content:

| Pattern | Where                                   | When to use                                             |
| ------- | --------------------------------------- | ------------------------------------------------------- |
| **A**   | `locales/{locale}/ui.json`              | Short shared UI strings (button labels, ARIA, nav).     |
| **B**   | `src/data/*.json` + locale JSON triples | Structured content (experience, demos, certifications). |
| **C**   | `locales/{locale}/<slug>-*.json`        | Page/demo copy with inline HTML or `{0}` placeholders.  |

`src/i18n/demos/*.ts` files are lightweight namespace accessors; the copy lives
in `locales/`. `ui.json` is nested by topic, then flattened for dotted-key calls
like `t('nav.about')`.

The "i18n parity rule" applies to Pattern B: sibling JSON files must stay
lock-step (same length, same field set, same order). Enforced by
[content-parity.test.ts](../../src/__tests__/content-parity.test.ts). Full
walkthrough: [i18n.md](../guides/i18n.md).

---

## Theming

Two axes, linked by ownership ([ADR-0002](../adr/0002-designs-own-their-palettes.md)):

- **Design** — typography / layout flavor. Applied via
  `html[data-design="…"]` (e.g. `swiss`).
- **Theme** — palette tokens, applied via `html[data-theme="…"]`. Registered in
  [src/lib/themes.ts](../../src/lib/themes.ts). Every design owns exactly two
  palettes, a night and a day (`swiss` → `barcelona-night` / `barcelona-day`),
  so a palette is only ever offered with, and applied to, its own design.

The pure helpers in [src/lib/palettes.ts](../../src/lib/palettes.ts) define the
rule: switching design keeps night/day by snapping to the new design's palette of
the same scheme, and stored ids that are retired, foreign or unknown resolve the
same way. `window.setTheme(id)` and a `?theme=` link imply the design that owns
the palette.

Both persist in `localStorage` and are restored before paint by
[ThemeInit.astro](../../src/components/ThemeInit.astro) so there's no FOUC. The
Ctrl+K picker shows the active design's two palettes above the design grid.
Astro renders the picker labels in the page's language at build time. Both
layouts request Inter, Inter Tight and JetBrains Mono up front; the active
design's extra fonts load on restoration or selection.

## Localized demo dispatch

The localized `[lang]/demos/[demo].astro` route uses one typed eager module glob
for both lookup and static-path generation. The pure
[`demo-dispatch.ts`](../../src/lib/demo-dispatch.ts) helper extracts slugs and
builds the lookup without non-null assertions or unchecked module casts. A
missing slug receives a localized 404 page and a `404` response status; the
individual demo pages keep their route-specific markup.

---

## What's _not_ in this overview

- **Why** any of these choices were made — see
  [decisions.md](./decisions.md) for the catalogue of alternatives weighed
  and rejected.
- **How** the observability stack is operated — see
  [observability.md](./observability.md) for DSNs, dashboards, and
  per-stack snippets.
- **How** to add or change things — see [guides/](../guides/):
  [everyday-tasks.md](../guides/everyday-tasks.md),
  [adding-a-demo.md](../guides/adding-a-demo.md),
  [testing.md](../guides/testing.md).

---

## See also

- [decisions.md](./decisions.md) — full decision-rationale catalogue
- [0001-validated-demo-runtime-boundaries.md](../adr/0001-validated-demo-runtime-boundaries.md) — runtime projection and ownership decision
- [debugging-architecture.md](./debugging-architecture.md) — debug bus +
  Sentry SDK rollout
- [observability.md](./observability.md) — operational manual
- [ui-experiments.md](./ui-experiments.md) — visual / interaction explorations
