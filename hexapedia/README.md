# Hexapedia

A self-contained local crawl target used by the **Advanced Concurrency
Patterns in Elixir** training. Hexapedia pretends to be a wiki about the
Elixir ecosystem; it has an interesting link graph and a small set of
deliberately misbehaving endpoints that the training exercises are built
around.

## Quick start

```sh
mix deps.get
mix run --no-halt
```

Then browse [http://localhost:4000](http://localhost:4000).

## Site shape

- `/` lists 10 categories.
- `/category/:slug` lists the 30 articles in that category plus 2–3
  cross-links to related categories.
- `/articles/:slug` renders an article with 3–5 "See also" links
  (~30% of which cross category boundaries) and a category breadcrumb.
- ~300 articles total, fully connected via category pages.

The graph is generated once at boot from a fixed seed, so every attendee
sees the same site.

## Per-category behavior profiles

Every category has its own behavior profile. This is the whole point of
the fixture: attendees build a `gen_statem` **per category** that
adapts to what that category's endpoints are doing. Profiles are
hardcoded in `Hexapedia.Graph` and do not change at runtime.

| Category            | Profile      | Observable behavior                                                                      | Exercises                                   |
| ------------------- | ------------ | ---------------------------------------------------------------------------------------- | ------------------------------------------- |
| `OTP Concepts`      | `:slow`      | Every article sleeps a deterministic 1–3 s before responding 200.                        | timeouts in crawl workers, `gen_statem`     |
| `Deployment`        | `:flaky`     | Articles return `503` on 3 of every 10 requests (per-slug counter, deterministic).       | retry logic, `:suspended` state             |
| `Libraries`         | `:throttled` | After >5 requests to the category in a 10 s window, returns `429` + `Retry-After: 2`.    | `:throttled` state, per-domain backoff      |
| `Testing`           | `:normal`    | Disallowed in `/robots.txt` — HTTP responds 200 normally. Well-behaved crawlers skip it. | `:blocked` state, good-citizen crawling     |
| everything else     | `:normal`    | 200, no delay.                                                                           | —                                           |

The per-category rate limit applies to **both** the category listing
page (`/category/libraries`) and all of its articles
(`/articles/libraries-*`). Its window is fixed (not sliding) and keyed
off `floor(epoch_seconds / 10)`, so the counter resets cleanly on
10-second boundaries.

There is also a generous **global** rate limit of 100 req/s (same
`:atomics` primitive, 1-second window) that should not fire during
normal exercises. It exists so an attendee firing thousands of requests
in a tight loop still sees some backpressure.

`/robots.txt` is never rate-limited.

## Configuration

Everything is tuned via environment variables:

| Variable                           | Default | Purpose                                                          |
| ---------------------------------- | ------- | ---------------------------------------------------------------- |
| `HEXAPEDIA_PORT`                   | 4000    | HTTP port                                                        |
| `HEXAPEDIA_SEED`                   | 42      | Random seed for graph generation                                 |
| `HEXAPEDIA_GLOBAL_RATE_LIMIT`      | 100     | Site-wide requests/second before `429`s (generous, a safety net) |
| `HEXAPEDIA_CATEGORY_RATE_LIMIT`    | 5       | Per-category request limit within the window                     |
| `HEXAPEDIA_CATEGORY_RATE_WINDOW_S` | 10      | Per-category window size in seconds                              |
| `HEXAPEDIA_SLOW_MIN_MS`            | 1000    | Min sleep for OTP-Concepts articles                              |
| `HEXAPEDIA_SLOW_MAX_MS`            | 3000    | Max sleep for OTP-Concepts articles                              |
| `HEXAPEDIA_ERROR_RATE`             | 0.3     | Fraction of `503`s for Deployment articles                       |

Example:

```sh
HEXAPEDIA_PORT=8080 HEXAPEDIA_RATE_LIMIT=5 mix run --no-halt
```

## Determinism

- Graph topology is seeded (`HEXAPEDIA_SEED`).
- 503s are counter-driven, not random: the _Nth_ request to a given
  Deployment article always gets the same status.
- Slow-page delays are hashed from `(slug, request_count)` so a given
  request always sleeps the same amount.
- Both rate limiters use fixed windows (not sliding). The per-category
  window resets on 10-second wall-clock boundaries; the global window
  resets each second. Send exactly the limit cleanly and you will never
  see a 429; send one more in the same window and it gets throttled.

## Project layout

```
lib/hexapedia.ex                    # module doc only
lib/hexapedia/application.ex        # loads config, starts the supervision tree
lib/hexapedia/graph.ex              # seeded graph generation + ETS storage
lib/hexapedia/rate_limiter.ex       # :atomics-backed global rate limiter
lib/hexapedia/router.ex             # Plug.Router with all endpoints
lib/hexapedia/templates.ex          # inline HTML rendering
lib/hexapedia/content_generator.ex  # deterministic filler paragraphs
```

Dependencies: only [`plug`](https://hex.pm/packages/plug) and
[`bandit`](https://hex.pm/packages/bandit). No Phoenix, no database.
